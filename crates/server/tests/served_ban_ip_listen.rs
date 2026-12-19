//! Served IP ban, unban, and list commands over the wire (D-041).
//!
//! An Admin bans the loopback address with `ban_ip`: the normalized record is
//! written to the operator ban file before it takes effect, the live session is
//! evicted on its next command, a fresh join is refused with `auth.banned`, and
//! `list_bans` reports the identity and IP halves. `unban_ip` removes the
//! record, persists, and lets the account join again. A non-admin `ban_ip` is
//! rejected with `role.forbidden` before the address is even validated, and an
//! admin typo is rejected with `ban.ip_invalid` without touching the file.
//!
//! Every client is a real loopback TCP connection to the shared listener; the
//! only waiting is the blocking frame read with the session I/O timeout, so the
//! test is deterministic and has no sleeps.

use std::fs;
use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::thread;
use std::time::{SystemTime, UNIX_EPOCH};

use townsmith_server::auth::accounts::{AccountRecord, AccountRole, AccountStore};
use townsmith_server::auth::bans::BanList;
use townsmith_server::listen::{run_listen, ListenConfig};
use townsmith_server::protocol::{
    read_json_frame, write_json_frame, ClientCommand, ServerMessage, SESSION_IO_TIMEOUT,
};
use townsmith_server::world::{ClientRole, ServerWorld};

const PASSWORD: &str = "password123";
static NEXT: AtomicU64 = AtomicU64::new(1);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-served-ban-ip-{label}-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).expect("create temp dir");
        Self(path)
    }

    fn bans_path(&self) -> PathBuf {
        self.0.join("bans.json")
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn now_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .expect("clock after epoch")
        .as_secs()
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

    fn join(&mut self, account: &str) -> ServerMessage {
        self.send(&ClientCommand::AuthJoin {
            account: account.to_string(),
            credential: PASSWORD.to_string(),
        });
        self.recv()
    }
}

fn account_store(now: u64) -> AccountStore {
    let mut store = AccountStore::parse(r#"{"format_version":1,"accounts":[]}"#).expect("store");
    let admin = AccountRecord::provision_with_role("alice", PASSWORD, AccountRole::Admin, now)
        .expect("admin");
    let mayor = AccountRecord::provision_with_role("bob", PASSWORD, AccountRole::Mayor, now)
        .expect("mayor");
    store.insert(admin).expect("insert admin");
    store.insert(mayor).expect("insert mayor");
    store
}

fn listen_config() -> ListenConfig {
    ListenConfig {
        save_path: None,
        autosave_ticks: 0,
        shutdown_save: false,
        journal: None,
        tls: None,
        journal_boundary_entries: 0,
    }
}

#[test]
fn admin_ban_ip_persists_evicts_lists_and_unban_restores_join() {
    let dir = TempDir::new("served");
    let now = now_secs();
    let store = account_store(now);
    let bans = BanList::load_or_default(&dir.bans_path()).expect("ban file");

    let mut world = ServerWorld::with_role(
        townsmith_server::protocol::LOOPBACK_SEED,
        ClientRole::Viewer,
    );
    world.enable_auth(store, now);
    world.auth_mut().expect("auth").set_bans(bans);

    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
    let address = listener.local_addr().expect("local address");
    // admin, victim, blocked reconnect, allowed reconnect
    let server = thread::spawn(move || run_listen(listener, world, listen_config(), Some(4)));

    let mut admin = Client::connect(address);
    let admin_id = match admin.join("alice") {
        ServerMessage::AuthJoined { account_id, .. } => account_id,
        other => panic!("expected auth_joined, got {other:?}"),
    };
    let mut victim = Client::connect(address);
    let victim_player_id = match victim.join("bob") {
        ServerMessage::AuthJoined { player_id, .. } => player_id,
        other => panic!("expected auth_joined, got {other:?}"),
    };

    // A non-admin gets the stable permission code, not an address-validation
    // oracle, and nothing is written.
    victim.send(&ClientCommand::BanIp {
        ip: "not an address".to_string(),
        reason: None,
        duration: None,
    });
    match victim.recv() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "role.forbidden"),
        other => panic!("expected role.forbidden, got {other:?}"),
    }
    assert!(!dir.bans_path().exists());

    // An admin typo is a stable validation code and still no state change.
    admin.send(&ClientCommand::BanIp {
        ip: "203.0.113.999".to_string(),
        reason: None,
        duration: None,
    });
    match admin.recv() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "ban.ip_invalid"),
        other => panic!("expected ban.ip_invalid, got {other:?}"),
    }
    assert!(!dir.bans_path().exists());

    // The real ban normalizes an IPv4-mapped address and carries an expiry.
    admin.send(&ClientCommand::BanIp {
        ip: "::ffff:127.0.0.1".to_string(),
        reason: Some("loopback flood".to_string()),
        duration: Some("30m".to_string()),
    });
    let expires_at = match admin.recv() {
        ServerMessage::IpBanReport {
            ip,
            banned,
            changed,
            ip_bans,
            expires_at,
        } => {
            assert_eq!(ip, "127.0.0.1", "the mapped form collapses to IPv4");
            assert!(banned && changed);
            assert_eq!(ip_bans, 1);
            expires_at.expect("a duration produces an expiry")
        }
        other => panic!("expected ip_ban_report, got {other:?}"),
    };
    assert!(expires_at >= now + 60 && expires_at <= now + 3_600);

    // The file is written before the report, at 0600, and round-trips.
    let reloaded = BanList::load(&dir.bans_path()).expect("reload ban file");
    assert_eq!(reloaded.ip_len(), 1);
    assert!(reloaded.contains_ip("::ffff:127.0.0.1"));
    assert_eq!(
        reloaded
            .record_for_ip("127.0.0.1")
            .expect("reloaded IP ban")
            .created_by
            .as_deref(),
        Some(admin_id.as_str()),
        "the persisted IP ban records the acting admin account id"
    );
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        assert_eq!(
            fs::metadata(dir.bans_path())
                .expect("metadata")
                .permissions()
                .mode()
                & 0o777,
            0o600
        );
    }

    // The live session from that address is evicted on its next command.
    victim.send(&ClientCommand::Ping { nonce: 7 });
    match victim.recv() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "auth.banned"),
        other => panic!("expected auth.banned, got {other:?}"),
    }

    // A fresh join from the banned address is refused before credentials.
    let mut blocked = Client::connect(address);
    match blocked.join("bob") {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "auth.banned"),
        other => panic!("expected auth.banned, got {other:?}"),
    }
    drop(blocked);

    // A bounded list shows both halves; only stored fields are exposed.
    admin.send(&ClientCommand::ListBans);
    match admin.recv() {
        ServerMessage::BanListReport {
            bans,
            count,
            ip_bans,
            ip_count,
            truncated,
        } => {
            assert_eq!(count, 0);
            assert!(bans.is_empty());
            assert_eq!(ip_count, 1);
            assert_eq!(ip_bans.len(), 1);
            assert_eq!(ip_bans[0].ip, "127.0.0.1");
            assert_eq!(ip_bans[0].reason, "loopback flood");
            assert_eq!(ip_bans[0].expires_at, Some(expires_at));
            assert_eq!(ip_bans[0].created_by.as_deref(), Some(admin_id.as_str()));
            assert!(!truncated);
        }
        other => panic!("expected ban_list_report, got {other:?}"),
    }

    // Re-banning is idempotent: no change, same installed count.
    admin.send(&ClientCommand::BanIp {
        ip: "127.0.0.1".to_string(),
        reason: None,
        duration: None,
    });
    match admin.recv() {
        ServerMessage::IpBanReport {
            banned,
            changed,
            ip_bans,
            ..
        } => {
            assert!(banned);
            assert!(!changed);
            assert_eq!(ip_bans, 1);
        }
        other => panic!("expected ip_ban_report, got {other:?}"),
    }

    admin.send(&ClientCommand::UnbanIp {
        ip: "::ffff:127.0.0.1".to_string(),
    });
    match admin.recv() {
        ServerMessage::IpBanReport {
            ip,
            banned,
            changed,
            ip_bans,
            expires_at,
        } => {
            assert_eq!(ip, "127.0.0.1");
            assert!(!banned);
            assert!(changed);
            assert_eq!(ip_bans, 0);
            assert!(expires_at.is_none());
        }
        other => panic!("expected ip_ban_report, got {other:?}"),
    }
    assert_eq!(
        BanList::load(&dir.bans_path())
            .expect("reload after unban")
            .ip_len(),
        0
    );

    let mut allowed = Client::connect(address);
    match allowed.join("bob") {
        ServerMessage::AuthJoined { player_id, .. } => assert_eq!(player_id, victim_player_id),
        other => panic!("expected auth_joined, got {other:?}"),
    }

    drop(admin);
    drop(victim);
    drop(allowed);
    server
        .join()
        .expect("server thread")
        .expect("listener result");
}
