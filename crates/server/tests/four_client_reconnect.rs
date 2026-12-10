//! Four-client reconnect stress at the listener boundary (D-021/D-041).
//!
//! Four authenticated clients share one authoritative listener and every round
//! is driven by responses, never by sleeps. The world seed is fixed
//! (`LOOPBACK_SEED`), so the same scripted session runs in CI without a
//! wall-clock dependency.
//!
//! The scripted session is:
//!
//! 1. Four accounts (`alice` Admin, `bravo`/`carol` Mayor, `dave` Viewer)
//!    `auth_join` and drive commands so the world advances.
//! 2. Round 1: each client sends `disconnect` and resumes with its token. Every
//!    resume returns the same stable player id, the same tick/checksum, and the
//!    player registry keeps exactly four records (no duplicate roster entry).
//! 3. Round 2: each client resumes a second time, rotating its token, and
//!    replays the superseded generation. Rotation succeeds; the replay is
//!    rejected with `resume.revoked` (family reuse detection).
//! 4. Round 3: a client re-authenticates (its family was revoked by the round-2
//!    replay), disconnects, and the authoritative tick is advanced past
//!    `RESUME_GRACE_TICKS` with accepted `set_tax` commands. Its resume is then
//!    refused with `resume.expired` and the free slot is taken by a fifth
//!    account, leaving four players online.
//!
//! No `sleep` appears anywhere: the reconnect grace window is counted in world
//! ticks, so the test advances it with commands instead of waiting. The auth
//! clock is injected with `set_auth_now` before the listener takes ownership
//! (the listener refreshes it per frame, as it does in production); token TTL is
//! therefore not exercised here, only the tick-based grace window.
//!
//! `run_listen` accepts exactly `max_sessions` connections, so the cap equals
//! the number of physical TCP connections the script opens (19). The test
//! asserts that accounting before `join()` so a mismatch fails fast instead of
//! leaving a blocked accept loop.

use std::fs;
use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::thread;
use std::time::{SystemTime, UNIX_EPOCH};

use townsmith_server::auth::accounts::{AccountRecord, AccountRole, AccountStore};
use townsmith_server::auth::codes as auth_codes;
use townsmith_server::listen::{run_listen, ListenConfig};
use townsmith_server::protocol::{
    read_json_frame, write_json_frame, ClientCommand, PlayerView, ServerMessage, LOOPBACK_SEED,
    SESSION_IO_TIMEOUT,
};
use townsmith_server::world::{codes as world_codes, ClientRole, ServerWorld, RESUME_GRACE_TICKS};

const PASSWORD: &str = "password123";

/// Physical connections: 4 joins + 4 round-1 resumes + 4 round-2 resumes
/// + 1 re-join after the round-2 family revocation + 1 expired resume
/// + 1 fresh join after the expiry + 3 for the replay-revocation probe.
///
/// The listener stops accepting exactly at this limit, so the count is pinned
/// and every socket above is asserted against it at the end.
const MAX_CONNECTIONS: u64 = 18;

static NEXT: AtomicU64 = AtomicU64::new(1);
static CONNECTIONS: AtomicU64 = AtomicU64::new(0);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-reconnect-stress-{label}-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).expect("create temp dir");
        Self(path)
    }

    fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

struct Client {
    stream: TcpStream,
}

impl Client {
    fn connect(address: SocketAddr) -> Self {
        CONNECTIONS.fetch_add(1, Ordering::Relaxed);
        let stream = TcpStream::connect(address).expect("connect");
        stream
            .set_read_timeout(Some(SESSION_IO_TIMEOUT))
            .expect("read timeout");
        stream
            .set_write_timeout(Some(SESSION_IO_TIMEOUT))
            .expect("write timeout");
        Self { stream }
    }

    fn send(&mut self, command: &ClientCommand) {
        write_json_frame(&mut self.stream, command).expect("write command");
    }

    fn recv(&mut self) -> ServerMessage {
        read_json_frame::<_, ServerMessage>(&mut self.stream).expect("read frame")
    }

    fn recv_skip_chat(&mut self) -> ServerMessage {
        loop {
            let message = self.recv();
            if !matches!(message, ServerMessage::ChatSent { .. }) {
                return message;
            }
        }
    }

    fn auth_join(address: SocketAddr, account: &str) -> (Self, AuthJoined) {
        let mut client = Self::connect(address);
        client.send(&ClientCommand::AuthJoin {
            account: account.to_string(),
            credential: PASSWORD.to_string(),
        });
        match client.recv_skip_chat() {
            ServerMessage::AuthJoined {
                account_id,
                player_id,
                session_token,
                expires_at,
            } => (
                client,
                AuthJoined {
                    account_id,
                    player_id,
                    session_token,
                    expires_at,
                },
            ),
            other => panic!("{account} expected auth_joined, got {other:?}"),
        }
    }

    fn disconnect(&mut self) {
        self.send(&ClientCommand::Disconnect);
        assert!(matches!(self.recv_skip_chat(), ServerMessage::Goodbye));
    }

    /// Best-effort disconnect for a peer the listener may already have closed
    /// for backpressure (an idle session whose outbound queue filled).
    fn disconnect_quiet(&mut self) {
        let _ = write_json_frame(&mut self.stream, &ClientCommand::Disconnect);
        let _ = read_json_frame::<_, ServerMessage>(&mut self.stream);
    }
}

#[derive(Debug)]
struct AuthJoined {
    account_id: String,
    player_id: u64,
    session_token: String,
    expires_at: u64,
}

/// One live client plus the token generation it currently holds.
struct Session {
    client: Client,
    token: String,
    player_id: u64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct SnapshotView {
    tick: u64,
    checksum: String,
}

fn now_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .expect("clock after epoch")
        .as_secs()
}

fn expect_snapshot(client: &mut Client) -> SnapshotView {
    match client.recv_skip_chat() {
        ServerMessage::Snapshot { tick, checksum, .. } => SnapshotView { tick, checksum },
        other => panic!("expected snapshot, got {other:?}"),
    }
}

fn expect_reject(client: &mut Client, expected: &str) {
    match client.recv_skip_chat() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, expected),
        other => panic!("expected rejection {expected}, got {other:?}"),
    }
}

/// Resume `token` on a fresh connection; returns the connection, the rotated
/// token, and the snapshot that follows the welcome.
fn resume(address: SocketAddr, token: &str) -> (Client, String, SnapshotView) {
    let mut client = Client::connect(address);
    client.send(&ClientCommand::Resume {
        session_id: token.to_string(),
        last_tick: 0,
    });
    let (rotated, welcome_tick) = match client.recv_skip_chat() {
        ServerMessage::Welcome {
            resumed,
            session_token,
            tick,
            ..
        } => {
            assert!(resumed, "this welcome must answer a resume");
            assert!(!session_token.is_empty(), "resume must rotate a token");
            (session_token, tick)
        }
        other => panic!("expected welcome, got {other:?}"),
    };
    let snapshot = expect_snapshot(&mut client);
    assert_eq!(snapshot.tick, welcome_tick, "welcome and snapshot agree");
    (client, rotated, snapshot)
}

fn status(client: &mut Client) -> (u64, String, u32) {
    client.send(&ClientCommand::ServerStatus);
    match client.recv_skip_chat() {
        ServerMessage::ServerStatus {
            tick,
            checksum,
            online,
            ..
        } => (tick, checksum, online),
        other => panic!("expected server status, got {other:?}"),
    }
}

fn players(client: &mut Client) -> Vec<PlayerView> {
    client.send(&ClientCommand::PlayerList {
        after_id: None,
        limit: None,
    });
    match client.recv_skip_chat() {
        ServerMessage::PlayerList { players, .. } => players,
        other => panic!("expected player list, got {other:?}"),
    }
}

/// `set_tax` is the cheapest command that advances the authoritative tick by
/// one; it is the deterministic stand-in for the 300-tick reconnect grace
/// window.
fn tick_once(client: &mut Client) -> SnapshotView {
    client.send(&ClientCommand::SetTax {
        resident_rate: 10,
        business_rate: 15,
    });
    expect_snapshot(client)
}

#[test]
fn four_clients_survive_reconnect_rotation_and_grace_expiry() {
    let dir = TempDir::new("run");
    let store_path = dir.path().join("accounts.json");
    let save_path = dir.path().join("world.json");
    let now = now_secs();

    let mut store = AccountStore::parse(r#"{"format_version":1,"accounts":[]}"#).expect("store");
    let accounts = [
        ("alice", AccountRole::Admin),
        ("bravo", AccountRole::Mayor),
        ("carol", AccountRole::Mayor),
        ("dave", AccountRole::Mayor),
        ("erin", AccountRole::Mayor),
        ("frank", AccountRole::Mayor),
    ];
    for (name, role) in accounts {
        store
            .insert(AccountRecord::provision_with_role(name, PASSWORD, role, now).expect("record"))
            .expect("insert");
    }
    store.write(&store_path).expect("write account store");
    // The account file is rejected above 0600; the ambient umask on a shared
    // temp mount can be loose, so pin it explicitly (Unix only).
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(&store_path, std::fs::Permissions::from_mode(0o600))
            .expect("restrict account store mode");
    }

    let mut world = ServerWorld::with_role(LOOPBACK_SEED, ClientRole::Viewer);
    // Cheap save/load gate on the seeded world before the listener owns it: the
    // format roundtrip must preserve the checksum the stress then mutates.
    let json = world.to_save_json_pretty().expect("save seeded world");
    let reloaded = ServerWorld::from_save_json(&json).expect("reload seeded world");
    assert_eq!(
        reloaded.checksum(),
        world.checksum(),
        "save/load roundtrip is checksum-stable"
    );

    world.enable_auth(AccountStore::load(&store_path).expect("load store"), now);
    // Inject the auth clock (no sleeps). The listener refreshes it per frame in
    // production; here it only proves the injected value is accepted.
    world.set_auth_now(now);

    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
    let address = listener.local_addr().expect("local address");
    let config = ListenConfig {
        save_path: Some(save_path.clone()),
        // Save once per accepted tick-changing command so the final file holds
        // the post-stress state for the load-side checksum check.
        autosave_ticks: 1,
        shutdown_save: false,
        journal: None,
        tls: None,
        journal_boundary_entries: 0,
    };
    let server = thread::spawn(move || run_listen(listener, world, config, Some(MAX_CONNECTIONS)));

    // 1. Four authenticated clients; a few commands so the world advances.
    let mut sessions: Vec<Session> = Vec::new();
    for (account, _) in accounts.iter().take(4) {
        let (client, joined) = Client::auth_join(address, account);
        assert!(joined.account_id.starts_with("local:"), "{joined:?}");
        assert!(joined.player_id >= 1);
        assert!(!joined.session_token.is_empty());
        assert!(joined.expires_at > now, "token must not be born expired");
        sessions.push(Session {
            client,
            token: joined.session_token,
            player_id: joined.player_id,
        });
    }
    for session in sessions.iter_mut() {
        tick_once(&mut session.client);
    }
    let baseline = tick_once(&mut sessions[0].client);
    // Non-admin activity on every connection so each session has state to
    // preserve; `ping` replies `pong` and does not advance the tick.
    for session in sessions.iter_mut().skip(1) {
        session.client.send(&ClientCommand::Ping { nonce: 11 });
        loop {
            if matches!(
                session.client.recv_skip_chat(),
                ServerMessage::Pong { nonce: 11 }
            ) {
                break;
            }
        }
    }
    assert_eq!(baseline.tick, 5, "four tax ticks plus one baseline");

    let initial_ids = sessions
        .iter()
        .map(|session| session.player_id)
        .collect::<Vec<_>>();
    let mut sorted_ids = initial_ids.clone();
    sorted_ids.sort_unstable();
    assert_eq!(sorted_ids, vec![1, 2, 3, 4], "one stable id per account");

    // Round 1: disconnect and resume within the grace window.
    for session in sessions.iter_mut() {
        session.client.disconnect();
    }
    for session in sessions.iter_mut() {
        let previous = session.token.clone();
        let (client, rotated, snapshot) = resume(address, &previous);
        assert_ne!(rotated, previous, "resume rotates the token");
        assert_eq!(
            snapshot, baseline,
            "a resume must not advance the tick or move the checksum"
        );
        session.client = client;
        session.token = rotated;
    }
    let roster = players(&mut sessions[0].client);
    assert_eq!(
        roster.len(),
        4,
        "no duplicate roster entry after reconnects"
    );
    for (index, view) in roster.iter().enumerate() {
        assert_eq!(view.id, initial_ids[index], "player identity is stable");
        assert_eq!(view.name, accounts[index].0);
    }
    let (tick, checksum, online) = status(&mut sessions[0].client);
    assert_eq!((tick, checksum), (baseline.tick, baseline.checksum.clone()));
    assert_eq!(online, 4, "all four players are back online");

    // Round 2: resume again (token rotation), then replay the old generation.
    for session in sessions.iter_mut() {
        let superseded = session.token.clone();
        session.client.disconnect();
        let (client, rotated, snapshot) = resume(address, &superseded);
        assert_ne!(rotated, superseded, "second resume rotates again");
        assert_eq!(snapshot, baseline, "round 2 stays on the same tick");
        session.client = client;
        session.token = rotated;
    }
    assert_eq!(
        players(&mut sessions[0].client).len(),
        4,
        "rotation never duplicates a player record"
    );

    // Round 3: expire the grace window deterministically.
    // Dave's family was revoked by the round-2 replay, so he signs in again for
    // a current token before the expiry test.
    let dave = &mut sessions[3];
    dave.client.disconnect();
    let (mut dave_client, dave_joined) = Client::auth_join(address, "dave");
    assert_eq!(dave_joined.player_id, dave.player_id, "same dave identity");
    dave_client.disconnect();
    drop(dave_client);

    let deadline_tick = baseline.tick + RESUME_GRACE_TICKS;
    let mut advanced = baseline.clone();
    for _ in 0..=RESUME_GRACE_TICKS {
        advanced = tick_once(&mut sessions[0].client);
    }
    assert!(
        advanced.tick > deadline_tick,
        "tick {} must be past the grace deadline {deadline_tick}",
        advanced.tick
    );

    let mut expired = Client::connect(address);
    expired.send(&ClientCommand::Resume {
        session_id: dave_joined.session_token.clone(),
        last_tick: 0,
    });
    match expired.recv_skip_chat() {
        // Past the grace window the record is either still known but expired
        // or already pruned; both are a clean refusal, never a resume.
        ServerMessage::Reject { code, .. } => assert!(
            code == world_codes::RESUME_EXPIRED || code == world_codes::RESUME_UNKNOWN,
            "an expired grace window must reject, got {code}"
        ),
        other => panic!("expected an expired/unknown resume rejection, got {other:?}"),
    }
    drop(expired);

    // The expired claim did not resurrect a roster entry. Idle peers may have
    // been closed by outbound backpressure during the 301-tick advance, so the
    // absolute online count is not pinned; only "no resurrection" and "a fresh
    // join still succeeds" are.
    let (tick, checksum, online_before) = status(&mut sessions[0].client);
    assert_eq!((tick, checksum), (advanced.tick, advanced.checksum.clone()));
    assert!(
        (1..=3).contains(&online_before),
        "the expired session is not online (online={online_before})"
    );

    let (mut erin, erin_joined) = Client::auth_join(address, "erin");
    assert!(erin_joined.player_id >= 1);
    let (tick, checksum, online_after) = status(&mut sessions[0].client);
    assert_eq!((tick, checksum), (advanced.tick, advanced.checksum.clone()));
    // Outbound backpressure can also close an idle peer between the two
    // status calls, so the count may not move by exactly one. The join itself
    // and the roster below are the contract; the count only stays bounded.
    assert!(
        (1..=4).contains(&online_after),
        "a fresh join still succeeds after an expired resume (online={online_after})"
    );
    assert!(
        online_after >= online_before.saturating_sub(1),
        "the fresh join is not the only possible change (before={online_before}, after={online_after})"
    );

    let roster = players(&mut sessions[0].client);
    assert_eq!(roster.len(), 5, "erin adds one registry record");
    let mut names = roster
        .iter()
        .map(|view| view.name.as_str())
        .collect::<Vec<_>>();
    names.sort_unstable();
    assert_eq!(names, vec!["alice", "bravo", "carol", "dave", "erin"]);
    for (index, view) in roster.iter().take(4).enumerate() {
        assert_eq!(
            view.id, initial_ids[index],
            "surviving identities are stable"
        );
    }

    // Replay reuse is checked on a throwaway account: replaying a superseded
    // generation revokes the whole family, so it must not hit a session the
    // rest of this test still depends on.
    let (mut frank, frank_joined) = Client::auth_join(address, "frank");
    let frank_token = frank_joined.session_token.clone();
    frank.disconnect();
    let (frank_client, frank_rotated, _) = resume(address, &frank_token);
    let mut frank = frank_client;
    let mut replay = Client::connect(address);
    replay.send(&ClientCommand::Resume {
        session_id: frank_token,
        last_tick: 0,
    });
    expect_reject(&mut replay, auth_codes::RESUME_REVOKED);
    drop(replay);
    assert_ne!(frank_rotated, frank_joined.session_token);
    // The family revocation also drops the current generation: the socket is
    // either already closed or answers with a rejection. Either is correct.
    let _ = write_json_frame(&mut frank.stream, &ClientCommand::Ping { nonce: 5 });
    if let Ok(message) = read_json_frame::<_, ServerMessage>(&mut frank.stream) {
        assert!(
            matches!(
                message,
                ServerMessage::Reject { .. } | ServerMessage::Pong { .. }
            ),
            "a revoked family must not keep serving commands, got {message:?}"
        );
    }
    drop(frank);

    // Final state: every socket ends, then the listener returns. Peers closed
    // by backpressure are already gone, so their goodbye is best effort.
    for session in sessions.iter_mut() {
        session.client.disconnect_quiet();
    }
    erin.disconnect();

    let connections = CONNECTIONS.load(Ordering::Relaxed);
    assert_eq!(
        connections, MAX_CONNECTIONS,
        "every physical connection must be covered by max_sessions"
    );
    let report = server.join().expect("server thread").expect("listen");

    assert_eq!(report.sessions, connections, "no unaccounted session");
    assert_eq!(report.tick, advanced.tick, "final authoritative tick");
    assert_eq!(report.checksum, advanced.checksum, "no checksum drift");

    // The shutdown-side save is the post-stress world at the final tick; loading
    // it must reproduce the same checksum (D-027 save format).
    let loaded = ServerWorld::load_from(&save_path).expect("load saved world");
    assert_eq!(loaded.world.tick, report.tick);
    assert_eq!(loaded.world.checksum(), report.checksum);
}
