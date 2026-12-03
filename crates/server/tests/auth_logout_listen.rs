//! Authenticated logout over the wire (D-041).
//!
//! A logged-in client sends `logout`, receives `goodbye`, and the listener
//! closes the connection. Every generation of the session token is revoked, so
//! a reconnect that replays the token is rejected with `resume.revoked`. No
//! resume window opens.
//!
//! The scenario runs twice from a fresh world and must produce the same
//! outcome; tokens are random and are not compared.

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
            "townsmith-auth-logout-{label}-{}-{}",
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
}

fn run_once() -> (String, String, bool) {
    let _dir = TempDir::new("run");
    let now = now_secs();
    let mut store = AccountStore::parse(r#"{"format_version":1,"accounts":[]}"#).expect("store");
    store
        .insert(
            AccountRecord::provision_with_role("alice", PASSWORD, AccountRole::Mayor, now)
                .expect("provision"),
        )
        .expect("insert");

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
    let server = thread::spawn(move || run_listen(listener, world, config, Some(2)));

    let mut client = Client::connect(address);
    client.send(&ClientCommand::AuthJoin {
        account: "alice".to_string(),
        credential: PASSWORD.to_string(),
    });
    let token = match client.recv() {
        ServerMessage::AuthJoined { session_token, .. } => session_token,
        other => panic!("expected auth_joined, got {other:?}"),
    };
    assert!(!token.is_empty());

    client.send(&ClientCommand::Logout);
    assert!(matches!(client.recv(), ServerMessage::Goodbye));
    drop(client);

    // Replay the revoked token on a fresh connection.
    let mut replay = Client::connect(address);
    replay.send(&ClientCommand::Resume {
        session_id: token.clone(),
        last_tick: 0,
    });
    let reject = match replay.recv() {
        ServerMessage::Reject { code, .. } => code,
        other => panic!("expected resume.revoked, got {other:?}"),
    };
    drop(replay);

    server
        .join()
        .expect("server thread")
        .expect("listener result");

    (token, reject, true)
}

#[test]
fn logout_revokes_the_token_and_rejects_resume() {
    let (first_token, first_code, _) = run_once();
    let (second_token, second_code, _) = run_once();

    assert_eq!(first_code, "resume.revoked");
    assert_eq!(second_code, "resume.revoked");
    // Tokens are random; only their presence is structural.
    assert!(!first_token.is_empty());
    assert!(!second_token.is_empty());
}
