//! Four-player account-role harness (D-041).
//!
//! The older `four_player_exit` harness runs every session as one
//! process-wide dev role. This test closes that gap over the wire: four real
//! TCP clients authenticate as four provisioned accounts (Admin, two Mayors,
//! Viewer) against one authoritative listener, and the server enforces each
//! account's role per connection.
//!
//! The scripted session is:
//!
//! 1. Four clients `auth_join` with distinct accounts; each receives a
//!    `local:` account id, a distinct stable `player_id`, a non-empty session
//!    token, and a future absolute expiry.
//! 2. A fifth client sends plain `hello` and is rejected with `auth.required`.
//! 3. Admin `time_control` pause is accepted; Mayor `time_control` is rejected
//!    with `role.forbidden` (the role is per connection, not per process).
//! 4. Admin disconnects and a fresh connection resumes with the original token;
//!    the welcome carries a rotated token.
//! 5. A seventh connection replays the original token and is rejected with
//!    `resume.revoked`, proving rotation invalidates the previous generation.
//!
//! Everything is response-driven; there are no sleeps. Tokens use the real
//! clock because the listener refreshes the auth clock per frame.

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
    read_json_frame, write_json_frame, ClientCommand, ServerMessage, TimeAction, PROTOCOL_VERSION,
    SESSION_IO_TIMEOUT,
};
use townsmith_server::world::{codes as world_codes, ClientRole, ServerWorld};

const CONTENT_HASH: &str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
const PASSWORD: &str = "password123";

static NEXT: AtomicU64 = AtomicU64::new(1);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-four-player-auth-{label}-{}-{}",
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
}

#[derive(Debug)]
struct AuthJoined {
    account_id: String,
    player_id: u64,
    session_token: String,
    expires_at: u64,
}

fn now_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .expect("clock after epoch")
        .as_secs()
}

#[test]
fn four_accounts_hold_distinct_roles_over_one_listener() {
    let dir = TempDir::new("roles");
    let store_path = dir.path().join("accounts.json");
    let now = now_secs();

    let mut store = AccountStore::parse(r#"{"format_version":1,"accounts":[]}"#).expect("store");
    for (name, role) in [
        ("alice", AccountRole::Admin),
        ("bravo", AccountRole::Mayor),
        ("carol", AccountRole::Mayor),
        ("dave", AccountRole::Viewer),
    ] {
        store
            .insert(AccountRecord::provision_with_role(name, PASSWORD, role, now).expect("record"))
            .expect("insert");
    }
    store.write(&store_path).expect("write account store");

    let mut world = ServerWorld::with_role(
        townsmith_server::protocol::LOOPBACK_SEED,
        ClientRole::Viewer,
    );
    world.enable_auth(AccountStore::load(&store_path).expect("load store"), now);

    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
    let address = listener.local_addr().expect("local address");
    let config = ListenConfig {
        save_path: None,
        autosave_ticks: 0,
        shutdown_save: false,
        journal: None,
        tls: None,
        journal_boundary_entries: 0,
    };
    let server = thread::spawn(move || run_listen(listener, world, config, Some(7)));

    // 1. Four accounts, four distinct stable identities.
    let (mut alice, alice_auth) = Client::auth_join(address, "alice");
    let (mut bravo, bravo_auth) = Client::auth_join(address, "bravo");
    let (mut carol, carol_auth) = Client::auth_join(address, "carol");
    let (mut dave, dave_auth) = Client::auth_join(address, "dave");
    let joins = [&alice_auth, &bravo_auth, &carol_auth, &dave_auth];
    for join in joins {
        assert!(join.account_id.starts_with("local:"), "{join:?}");
        assert!(join.player_id >= 1);
        assert!(!join.session_token.is_empty());
        assert!(join.expires_at > now, "token must not be born expired");
    }
    let mut ids = joins.iter().map(|join| join.player_id).collect::<Vec<_>>();
    ids.sort_unstable();
    ids.dedup();
    assert_eq!(ids.len(), 4, "player ids must be distinct");

    // 2. Plain hello stays closed while accounts are enabled.
    let mut intruder = Client::connect(address);
    intruder.send(&ClientCommand::Hello {
        protocol_version: PROTOCOL_VERSION,
        content_hash: CONTENT_HASH.to_string(),
        player_name: "intruder".to_string(),
    });
    match intruder.recv_skip_chat() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, auth_codes::AUTH_REQUIRED),
        other => panic!("expected auth requirement, got {other:?}"),
    }
    intruder.disconnect();

    // 3. Per-connection roles: Admin pauses, Mayor is refused.
    alice.send(&ClientCommand::TimeControl {
        action: TimeAction::Pause,
    });
    assert!(
        matches!(alice.recv_skip_chat(), ServerMessage::Snapshot { .. }),
        "admin pause must be accepted"
    );
    bravo.send(&ClientCommand::TimeControl {
        action: TimeAction::Pause,
    });
    match bravo.recv_skip_chat() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, world_codes::FORBIDDEN),
        other => panic!("expected role rejection, got {other:?}"),
    }

    // 4. Resume rotates the token on a fresh connection.
    alice.disconnect();
    let mut resumed = Client::connect(address);
    resumed.send(&ClientCommand::Resume {
        session_id: alice_auth.session_token.clone(),
        last_tick: 0,
    });
    let rotated = match resumed.recv_skip_chat() {
        ServerMessage::Welcome {
            resumed,
            session_token,
            ..
        } => {
            assert!(resumed, "this welcome must answer a resume");
            session_token
        }
        other => panic!("expected welcome, got {other:?}"),
    };
    assert!(!rotated.is_empty());
    assert_ne!(rotated, alice_auth.session_token);
    assert!(
        matches!(resumed.recv_skip_chat(), ServerMessage::Snapshot { .. }),
        "resume is followed by a snapshot"
    );

    // 5. Replaying the pre-rotation token is rejected and revokes the family.
    let mut replay = Client::connect(address);
    replay.send(&ClientCommand::Resume {
        session_id: alice_auth.session_token.clone(),
        last_tick: 0,
    });
    match replay.recv_skip_chat() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, auth_codes::RESUME_REVOKED),
        other => panic!("expected revoked replay, got {other:?}"),
    }

    replay.disconnect();
    resumed.disconnect();
    bravo.disconnect();
    carol.disconnect();
    dave.disconnect();
    server.join().expect("server thread").expect("listen");
}
