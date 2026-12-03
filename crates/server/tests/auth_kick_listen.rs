//! Admin kick over the wire (D-041).
//!
//! An Admin kicks a Mayor: the target receives `kicked`, its socket closes, and
//! every generation of its token is revoked, so replaying the token is rejected
//! with `resume.revoked`. Non-admins are rejected, an unknown player id is
//! rejected, and the kick lands on the Admin's audit ring as `auth.kicked`.

use std::fs;
use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::thread;
use std::time::{SystemTime, UNIX_EPOCH};

use townsmith_server::auth::accounts::{AccountRecord, AccountRole, AccountStore};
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
            "townsmith-auth-kick-{label}-{}-{}",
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

    fn join(&mut self, account: &str) -> (u64, String) {
        self.send(&ClientCommand::AuthJoin {
            account: account.to_string(),
            credential: PASSWORD.to_string(),
        });
        match self.recv() {
            ServerMessage::AuthJoined {
                player_id,
                session_token,
                ..
            } => (player_id, session_token),
            other => panic!("expected auth_joined, got {other:?}"),
        }
    }
}

fn run_once() {
    let _dir = TempDir::new("run");
    let now = now_secs();
    let mut store = AccountStore::parse(r#"{"format_version":1,"accounts":[]}"#).expect("store");
    for (name, role) in [("alice", AccountRole::Admin), ("bob", AccountRole::Mayor)] {
        store
            .insert(
                AccountRecord::provision_with_role(name, PASSWORD, role, now).expect("provision"),
            )
            .expect("insert");
    }

    let mut world = ServerWorld::with_role(
        townsmith_server::protocol::LOOPBACK_SEED,
        ClientRole::Viewer,
    );
    world.enable_auth(store, now);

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
    let server = thread::spawn(move || run_listen(listener, world, config, Some(3)));

    let mut admin = Client::connect(address);
    let (_, admin_token) = admin.join("alice");
    assert!(!admin_token.is_empty());

    let mut mayor = Client::connect(address);
    let (mayor_player_id, mayor_token) = mayor.join("bob");
    assert!(mayor_player_id >= 1);

    // A Mayor cannot kick.
    mayor.send(&ClientCommand::Kick {
        player_id: 1,
        reason: None,
    });
    match mayor.recv() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "role.forbidden"),
        other => panic!("expected role.forbidden, got {other:?}"),
    }

    // An unknown target is rejected without disconnecting anyone.
    admin.send(&ClientCommand::Kick {
        player_id: 999,
        reason: None,
    });
    match admin.recv() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "auth.player_unknown"),
        other => panic!("expected auth.player_unknown, got {other:?}"),
    }

    admin.send(&ClientCommand::Kick {
        player_id: mayor_player_id,
        reason: Some("operator test".to_string()),
    });
    match admin.recv() {
        ServerMessage::KickReport {
            player_id,
            disconnected,
            reason,
        } => {
            assert_eq!(player_id, mayor_player_id);
            assert_eq!(disconnected, 1);
            assert_eq!(reason, "operator test");
        }
        other => panic!("expected kick_report, got {other:?}"),
    }
    match mayor.recv() {
        ServerMessage::Kicked { reason } => assert_eq!(reason, "operator test"),
        other => panic!("expected kicked, got {other:?}"),
    }
    drop(mayor);

    // The target's token family is revoked.
    let mut replay = Client::connect(address);
    replay.send(&ClientCommand::Resume {
        session_id: mayor_token,
        last_tick: 0,
    });
    match replay.recv() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "resume.revoked"),
        other => panic!("expected resume.revoked, got {other:?}"),
    }
    drop(replay);

    // The kick is on the Admin's audit ring as an accepted command.
    admin.send(&ClientCommand::AuditLog {
        limit: Some(8),
        tag: Some("auth_kick".to_string()),
        accepted: None,
        role: None,
    });
    match admin.recv() {
        ServerMessage::AuditLog { entries, .. } => {
            assert!(
                entries.iter().any(|entry| entry.code == "auth.kicked"),
                "expected auth.kicked audit entry, got {entries:?}"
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

#[test]
fn admin_kick_disconnects_revokes_and_audits() {
    run_once();
    run_once();
}
