//! Admin `ban`/`unban` over the wire (D-041).
//!
//! An Admin bans a Mayor: the ban is written to the operator ban file before it
//! takes effect, the live session is evicted on its next command, a fresh join
//! is refused with `auth.banned`, and the file survives a reload. `unban`
//! removes the entry, persists, and lets the account join again. A non-admin
//! `ban` is rejected with `forbidden`, and a server without `--bans` rejects
//! with `ban.file_required`.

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
            "townsmith-auth-ban-cmd-{label}-{}-{}",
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

    fn send_value(&mut self, value: &serde_json::Value) {
        write_json_frame(&mut self.stream, value).expect("write raw command");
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

fn account_store(now: u64) -> (AccountStore, String) {
    let mut store = AccountStore::parse(r#"{"format_version":1,"accounts":[]}"#).expect("store");
    let admin = AccountRecord::provision_with_role("alice", PASSWORD, AccountRole::Admin, now)
        .expect("admin");
    let mayor = AccountRecord::provision_with_role("bob", PASSWORD, AccountRole::Mayor, now)
        .expect("mayor");
    let mayor_id = mayor.account_id.to_string();
    store.insert(admin).expect("insert admin");
    store.insert(mayor).expect("insert mayor");
    (store, mayor_id)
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
fn admin_ban_persists_evicts_and_unban_restores_join() {
    let dir = TempDir::new("served");
    let now = now_secs();
    let (store, mayor_id) = account_store(now);
    let bans = BanList::load_or_default(&dir.bans_path()).expect("ban file");

    let mut world = ServerWorld::with_role(
        townsmith_server::protocol::LOOPBACK_SEED,
        ClientRole::Viewer,
    );
    world.enable_auth(store, now);
    world.auth_mut().expect("auth").set_bans(bans);

    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
    let address = listener.local_addr().expect("local address");
    let server = thread::spawn(move || run_listen(listener, world, listen_config(), Some(4)));

    let mut admin = Client::connect(address);
    let admin_id = match admin.join("alice") {
        ServerMessage::AuthJoined { account_id, .. } => account_id,
        other => panic!("expected auth_joined, got {other:?}"),
    };
    let mut mayor = Client::connect(address);
    let mayor_player_id = match mayor.join("bob") {
        ServerMessage::AuthJoined { player_id, .. } => player_id,
        other => panic!("expected auth_joined, got {other:?}"),
    };

    admin.send(&ClientCommand::Ban {
        account_id: mayor_id.clone(),
        reason: Some("griefing spray".to_string()),
        duration_minutes: None,
    });
    match admin.recv() {
        ServerMessage::BanReport {
            account_id,
            banned,
            changed,
            bans,
            ..
        } => {
            assert_eq!(account_id, mayor_id);
            assert!(banned);
            assert!(changed);
            assert_eq!(bans, 1);
        }
        other => panic!("expected ban_report, got {other:?}"),
    }

    // The file is written before the report, and it round-trips.
    let reloaded = BanList::load(&dir.bans_path()).expect("reload ban file");
    assert_eq!(reloaded.len(), 1);
    assert_eq!(
        reloaded
            .iter()
            .next()
            .expect("reloaded entry")
            .created_by
            .as_deref(),
        Some(admin_id.as_str()),
        "the persisted ban records the acting admin account id"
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

    // The live session is evicted on its next command.
    mayor.send(&ClientCommand::Ping { nonce: 3 });
    match mayor.recv() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "auth.banned"),
        other => panic!("expected auth.banned, got {other:?}"),
    }

    // A fresh join is refused while the entry is installed.
    let mut blocked = Client::connect(address);
    match blocked.join("bob") {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "auth.banned"),
        other => panic!("expected auth.banned, got {other:?}"),
    }

    // Idempotent re-ban reports no change but still the installed count.
    admin.send(&ClientCommand::Ban {
        account_id: mayor_id.clone(),
        reason: None,
        duration_minutes: None,
    });
    match admin.recv() {
        ServerMessage::BanReport {
            banned,
            changed,
            bans,
            ..
        } => {
            assert!(banned);
            assert!(!changed);
            assert_eq!(bans, 1);
        }
        other => panic!("expected ban_report, got {other:?}"),
    }

    admin.send(&ClientCommand::Unban {
        account_id: mayor_id.clone(),
    });
    match admin.recv() {
        ServerMessage::BanReport {
            banned,
            changed,
            bans,
            ..
        } => {
            assert!(!banned);
            assert!(changed);
            assert_eq!(bans, 0);
        }
        other => panic!("expected ban_report, got {other:?}"),
    }
    assert!(BanList::load(&dir.bans_path())
        .expect("reload after unban")
        .is_empty());

    let mut allowed = Client::connect(address);
    match allowed.join("bob") {
        ServerMessage::AuthJoined { player_id, .. } => assert_eq!(player_id, mayor_player_id),
        other => panic!("expected auth_joined, got {other:?}"),
    }

    drop(admin);
    drop(allowed);
    server
        .join()
        .expect("server thread")
        .expect("listener result");
}

#[test]
fn non_admin_ban_is_rejected_and_nothing_is_written() {
    let dir = TempDir::new("forbidden");
    let now = now_secs();
    let (store, mayor_id) = account_store(now);
    let bans = BanList::load_or_default(&dir.bans_path()).expect("ban file");

    let mut world = ServerWorld::with_role(
        townsmith_server::protocol::LOOPBACK_SEED,
        ClientRole::Viewer,
    );
    world.enable_auth(store, now);
    world.auth_mut().expect("auth").set_bans(bans);

    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
    let address = listener.local_addr().expect("local address");
    let server = thread::spawn(move || run_listen(listener, world, listen_config(), Some(1)));

    let mut mayor = Client::connect(address);
    assert!(matches!(
        mayor.join("bob"),
        ServerMessage::AuthJoined { .. }
    ));
    mayor.send(&ClientCommand::Ban {
        account_id: mayor_id,
        reason: None,
        duration_minutes: None,
    });
    match mayor.recv() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "role.forbidden"),
        other => panic!("expected forbidden, got {other:?}"),
    }
    assert!(!dir.bans_path().exists());

    drop(mayor);
    server
        .join()
        .expect("server thread")
        .expect("listener result");
}

#[test]
fn ban_without_a_ban_file_is_rejected() {
    let now = now_secs();
    let (store, mayor_id) = account_store(now);
    let mut world = ServerWorld::with_role(
        townsmith_server::protocol::LOOPBACK_SEED,
        ClientRole::Viewer,
    );
    world.enable_auth(store, now);

    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
    let address = listener.local_addr().expect("local address");
    let server = thread::spawn(move || run_listen(listener, world, listen_config(), Some(1)));

    let mut admin = Client::connect(address);
    assert!(matches!(
        admin.join("alice"),
        ServerMessage::AuthJoined { .. }
    ));
    admin.send(&ClientCommand::Ban {
        account_id: mayor_id,
        reason: None,
        duration_minutes: None,
    });
    match admin.recv() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "ban.file_required"),
        other => panic!("expected ban.file_required, got {other:?}"),
    }

    drop(admin);
    server
        .join()
        .expect("server thread")
        .expect("listener result");
}

#[test]
fn admin_can_list_bans_and_duration_is_reported() {
    let dir = TempDir::new("list");
    let now = now_secs();
    let (store, mayor_id) = account_store(now);
    let bans = BanList::load_or_default(&dir.bans_path()).expect("ban file");

    let mut world = ServerWorld::with_role(
        townsmith_server::protocol::LOOPBACK_SEED,
        ClientRole::Viewer,
    );
    world.enable_auth(store, now);
    world.auth_mut().expect("auth").set_bans(bans);

    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
    let address = listener.local_addr().expect("local address");
    let server = thread::spawn(move || run_listen(listener, world, listen_config(), Some(2)));

    let mut admin = Client::connect(address);
    let admin_id = match admin.join("alice") {
        ServerMessage::AuthJoined { account_id, .. } => account_id,
        other => panic!("expected auth_joined, got {other:?}"),
    };
    let mut mayor = Client::connect(address);
    assert!(matches!(
        mayor.join("bob"),
        ServerMessage::AuthJoined { .. }
    ));

    admin.send(&ClientCommand::Ban {
        account_id: mayor_id.clone(),
        reason: Some("one minute".to_string()),
        duration_minutes: Some(1),
    });
    let expires_at = match admin.recv() {
        ServerMessage::BanReport {
            expires_at,
            banned,
            changed,
            ..
        } => {
            assert!(banned && changed);
            expires_at.expect("a duration produces an expiry")
        }
        other => panic!("expected ban_report, got {other:?}"),
    };
    assert!(expires_at >= now + 60 && expires_at <= now + 120);

    admin.send(&ClientCommand::ListBans);
    match admin.recv() {
        ServerMessage::BanListReport {
            bans,
            count,
            ip_bans,
            ip_count,
            truncated,
        } => {
            assert_eq!(count, 1);
            assert_eq!(bans.len(), 1);
            assert_eq!(bans[0].account_id, mayor_id);
            assert_eq!(bans[0].reason, "one minute");
            assert_eq!(bans[0].expires_at, Some(expires_at));
            assert_eq!(bans[0].created_by.as_deref(), Some(admin_id.as_str()));
            assert!(ip_bans.is_empty());
            assert_eq!(ip_count, 0);
            assert!(!truncated);
        }
        other => panic!("expected ban_list_report, got {other:?}"),
    }

    mayor.send(&ClientCommand::ListBans);
    match mayor.recv() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "role.forbidden"),
        other => panic!("expected role.forbidden, got {other:?}"),
    }

    drop(admin);
    drop(mayor);
    server
        .join()
        .expect("server thread")
        .expect("listener result");
}

#[test]
fn ban_attribution_ignores_client_field_and_preserves_audit_entries() {
    let dir = TempDir::new("forged-created-by");
    let now = now_secs();
    let (store, mayor_id) = account_store(now);
    let bans = BanList::load_or_default(&dir.bans_path()).expect("ban file");

    let mut world = ServerWorld::with_role(
        townsmith_server::protocol::LOOPBACK_SEED,
        ClientRole::Viewer,
    );
    world.enable_auth(store, now);
    world.auth_mut().expect("auth").set_bans(bans);

    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
    let address = listener.local_addr().expect("local address");
    let server = thread::spawn(move || run_listen(listener, world, listen_config(), Some(1)));

    let mut admin = Client::connect(address);
    let admin_id = match admin.join("alice") {
        ServerMessage::AuthJoined { account_id, .. } => account_id,
        other => panic!("expected auth_joined, got {other:?}"),
    };
    admin.send_value(&serde_json::json!({
        "type": "ban",
        "account_id": mayor_id,
        "reason": "forged attribution probe",
        "created_by": "forged local:deadbeef"
    }));
    match admin.recv() {
        ServerMessage::BanReport {
            banned, changed, ..
        } => {
            assert!(banned && changed);
        }
        other => panic!("expected ban_report, got {other:?}"),
    }

    let reloaded = BanList::load(&dir.bans_path()).expect("reload ban file");
    assert_eq!(
        reloaded
            .iter()
            .next()
            .expect("reloaded entry")
            .created_by
            .as_deref(),
        Some(admin_id.as_str()),
        "a client-supplied created_by is ignored"
    );

    admin.send(&ClientCommand::AuditLog {
        limit: Some(16),
        tag: None,
        accepted: None,
        role: None,
    });
    match admin.recv() {
        ServerMessage::AuditLog { entries, .. } => {
            assert!(
                entries
                    .iter()
                    .any(|entry| entry.tag == "auth_join" && entry.code == "auth.joined"),
                "the admin join audit entry stays intact: {entries:?}"
            );
            assert!(
                entries
                    .iter()
                    .all(|entry| entry.tag != "ban" && entry.tag != "unban"),
                "ban commands add no new wire audit-ring entry: {entries:?}"
            );
        }
        other => panic!("expected audit_log, got {other:?}"),
    }

    drop(admin);
    server
        .join()
        .expect("server thread")
        .expect("listener result");
}
