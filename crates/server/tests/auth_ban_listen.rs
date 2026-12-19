//! Persistent account bans (D-041).
//!
//! A ban is checked at authenticated join (after the password verifies) and on
//! token resume. Installing a ban also revokes every live token family and
//! evicts a live session on its next non-exit command. A banned account cannot
//! join and cannot rotate a token; the ban is operator configuration, never
//! client-supplied.

use std::fs;
use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::thread;
use std::time::{SystemTime, UNIX_EPOCH};

use townsmith_server::auth::accounts::{AccountRecord, AccountRole, AccountStore};
use townsmith_server::auth::bans::{BanEntry, BanList};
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
            "townsmith-auth-ban-{label}-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).expect("create temp dir");
        Self(path)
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

fn empty_bans() -> BanList {
    BanList::parse(r#"{"format_version":1,"bans":[]}"#).expect("empty ban list")
}

fn account_store(now: u64) -> (AccountStore, String, String) {
    let mut store = AccountStore::parse(r#"{"format_version":1,"accounts":[]}"#).expect("store");
    let admin = AccountRecord::provision_with_role("alice", PASSWORD, AccountRole::Admin, now)
        .expect("admin");
    let mayor = AccountRecord::provision_with_role("bob", PASSWORD, AccountRole::Mayor, now)
        .expect("mayor");
    let mayor_id = mayor.account_id.to_string();
    store.insert(admin).expect("insert admin");
    store.insert(mayor).expect("insert mayor");
    (store, mayor_id, "alice".to_string())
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

#[test]
fn banned_account_is_rejected_at_join() {
    let _dir = TempDir::new("join");
    let now = now_secs();
    let (store, mayor_id, admin_name) = account_store(now);
    let mut bans = empty_bans();
    bans.insert(BanEntry {
        account_id: townsmith_server::auth::accounts::AccountId::parse(&mayor_id)
            .expect("account id"),
        reason: "test ban".to_string(),
        created_at: now,
        expires_at: None,
        created_by: None,
    })
    .expect("ban");

    let mut world = ServerWorld::with_role(
        townsmith_server::protocol::LOOPBACK_SEED,
        ClientRole::Viewer,
    );
    world.enable_auth(store, now);
    world.auth_mut().expect("auth").set_bans(bans);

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
    let server = thread::spawn(move || run_listen(listener, world, config, Some(2)));

    let mut mayor = Client::connect(address);
    match mayor.join("bob") {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "auth.banned"),
        other => panic!("expected auth.banned, got {other:?}"),
    }

    let mut admin = Client::connect(address);
    assert!(matches!(
        admin.join(&admin_name),
        ServerMessage::AuthJoined { .. }
    ));

    drop(mayor);
    drop(admin);
    server
        .join()
        .expect("server thread")
        .expect("listener result");
}

#[test]
fn ban_revokes_tokens_and_requires_a_fresh_login() {
    let now = now_secs();
    let (store, mayor_id, _) = account_store(now);
    let mut world = ServerWorld::new(townsmith_server::protocol::LOOPBACK_SEED);
    world.enable_auth(store, now);

    let (token, account_id) = match world.apply(&ClientCommand::AuthJoin {
        account: "bob".to_string(),
        credential: PASSWORD.to_string(),
    }) {
        ServerMessage::AuthJoined {
            session_token,
            account_id,
            ..
        } => (session_token, account_id),
        other => panic!("expected auth_joined, got {other:?}"),
    };
    assert_eq!(account_id, mayor_id);
    world.apply(&ClientCommand::Disconnect);
    world.begin_connection();

    // A ban while disconnected revokes the token family, so the old token is
    // already dead before the resume reaches the banned-account check.
    let mut bans = empty_bans();
    bans.insert(BanEntry {
        account_id: townsmith_server::auth::accounts::AccountId::parse(&mayor_id)
            .expect("account id"),
        reason: "test ban".to_string(),
        created_at: now,
        expires_at: None,
        created_by: None,
    })
    .expect("ban");
    world.auth_mut().expect("auth").set_bans(bans);
    match world.apply(&ClientCommand::Resume {
        session_id: token.clone(),
        last_tick: 0,
    }) {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "resume.revoked"),
        other => panic!("expected resume.revoked, got {other:?}"),
    }
    assert!(!world.hello_accepted());

    // A fresh password login is rejected while the ban is installed.
    match world.apply(&ClientCommand::AuthJoin {
        account: "bob".to_string(),
        credential: PASSWORD.to_string(),
    }) {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "auth.banned"),
        other => panic!("expected auth.banned, got {other:?}"),
    }

    // Lifting the ban does not restore the revoked token; a new login does.
    let mut bans = world
        .auth_mut()
        .expect("auth")
        .bans()
        .cloned()
        .expect("bans");
    bans.remove(
        &townsmith_server::auth::accounts::AccountId::parse(&mayor_id).expect("account id"),
    );
    world.auth_mut().expect("auth").set_bans(bans);
    match world.apply(&ClientCommand::Resume {
        session_id: token,
        last_tick: 0,
    }) {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "resume.revoked"),
        other => panic!("expected resume.revoked, got {other:?}"),
    }
    assert!(matches!(
        world.apply(&ClientCommand::AuthJoin {
            account: "bob".to_string(),
            credential: PASSWORD.to_string(),
        }),
        ServerMessage::AuthJoined { .. }
    ));
    assert!(world.hello_accepted());
}

#[test]
fn ban_evicts_a_live_session_on_its_next_command() {
    let now = now_secs();
    let (store, mayor_id, _) = account_store(now);
    let mut world = ServerWorld::new(townsmith_server::protocol::LOOPBACK_SEED);
    world.enable_auth(store, now);
    assert!(matches!(
        world.apply(&ClientCommand::AuthJoin {
            account: "bob".to_string(),
            credential: PASSWORD.to_string(),
        }),
        ServerMessage::AuthJoined { .. }
    ));

    let mut bans = empty_bans();
    bans.insert(BanEntry {
        account_id: townsmith_server::auth::accounts::AccountId::parse(&mayor_id)
            .expect("account id"),
        reason: "test ban".to_string(),
        created_at: now,
        expires_at: None,
        created_by: None,
    })
    .expect("ban");
    world.auth_mut().expect("auth").set_bans(bans);
    assert!(!world.is_closed());

    match world.apply(&ClientCommand::Ping { nonce: 7 }) {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "auth.banned"),
        other => panic!("expected auth.banned, got {other:?}"),
    }
    assert!(world.is_closed());
    assert!(world
        .audit_state()
        .iter()
        .any(|entry| entry.tag == "ping" && entry.code == "auth.banned"));

    // A new connection on the same world is still refused at login.
    world.begin_connection();
    assert!(!world.is_closed());
    match world.apply(&ClientCommand::AuthJoin {
        account: "bob".to_string(),
        credential: PASSWORD.to_string(),
    }) {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "auth.banned"),
        other => panic!("expected auth.banned, got {other:?}"),
    }
    assert!(!world.hello_accepted());
}

#[test]
fn sweep_auth_tokens_drops_records_past_the_ttl() {
    let now = now_secs();
    let (store, _mayor_id, _) = account_store(now);
    let mut world = ServerWorld::new(townsmith_server::protocol::LOOPBACK_SEED);
    world.enable_auth(store, now);
    assert!(matches!(
        world.apply(&ClientCommand::AuthJoin {
            account: "bob".to_string(),
            credential: PASSWORD.to_string(),
        }),
        ServerMessage::AuthJoined { .. }
    ));
    assert_eq!(world.auth.as_ref().expect("auth").tokens().len(), 1);

    world.set_auth_now(now + 86_400 + 1);
    assert_eq!(world.sweep_auth_tokens(), 1);
    assert!(world.auth.as_ref().expect("auth").tokens().is_empty());
}

#[test]
fn expired_ban_no_longer_rejects_a_join() {
    let now = now_secs();
    let (store, mayor_id, _) = account_store(now);
    let mut bans = empty_bans();
    bans.insert(BanEntry {
        account_id: townsmith_server::auth::accounts::AccountId::parse(&mayor_id)
            .expect("account id"),
        reason: "temporary".to_string(),
        created_at: now.saturating_sub(120),
        expires_at: Some(now.saturating_sub(60)),
        created_by: None,
    })
    .expect("ban");

    let mut world = ServerWorld::new(townsmith_server::protocol::LOOPBACK_SEED);
    world.enable_auth(store, now);
    world.auth_mut().expect("auth").set_bans(bans);
    assert!(matches!(
        world.apply(&ClientCommand::AuthJoin {
            account: "bob".to_string(),
            credential: PASSWORD.to_string(),
        }),
        ServerMessage::AuthJoined { .. }
    ));
    assert!(world.hello_accepted());
}
