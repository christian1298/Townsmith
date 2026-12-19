//! Per-IP failed-handshake/auth attempt budget (Q-132).
//!
//! Nine failed `auth_join` attempts followed by a successful login still leave
//! the IP eligible for its tenth failure, proving success is not charged. The
//! next pre-auth frame after the tenth failure is rejected with
//! `auth.rate_limited`, while the already-authenticated session keeps working.
//! The scenario is response-driven: no sleeps or wall-clock timing.

use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::thread;
use std::time::{SystemTime, UNIX_EPOCH};

use townsmith_server::auth::accounts::{AccountRecord, AccountRole, AccountStore};
use townsmith_server::listen::{run_listen, ListenConfig};
use townsmith_server::protocol::{
    read_json_frame, write_json_frame, ClientCommand, ServerMessage, SESSION_IO_TIMEOUT,
};
use townsmith_server::world::{ClientRole, ServerWorld};

const PASSWORD: &str = "password123";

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

    fn auth_join(&mut self, account: &str, credential: &str) -> ServerMessage {
        self.send(&ClientCommand::AuthJoin {
            account: account.to_string(),
            credential: credential.to_string(),
        });
        self.recv()
    }
}

#[test]
fn failed_auth_attempts_exhaust_the_ip_budget_without_charging_success() {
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

    // Five failures arm the existing per-name cooldown; the next four rejected
    // attempts still count toward the per-IP budget. Nine failures total.
    let mut first = Client::connect(address);
    for _ in 0..5 {
        match first.auth_join("nobody", "wrong-password") {
            ServerMessage::Reject { code, .. } => assert_eq!(code, "auth.invalid"),
            other => panic!("expected auth.invalid, got {other:?}"),
        }
    }
    for _ in 0..4 {
        match first.auth_join("nobody", "wrong-password") {
            ServerMessage::Reject { code, .. } => assert_eq!(code, "auth.rate_limited"),
            other => panic!("expected per-name auth.rate_limited, got {other:?}"),
        }
    }

    // A successful login must not consume the remaining attempt.
    match first.auth_join("alice", PASSWORD) {
        ServerMessage::AuthJoined { .. } => {}
        other => panic!("expected auth_joined, got {other:?}"),
    }

    // The tenth failure consumes the last budget slot; the next pre-auth frame
    // on the same connection fails closed.
    let mut second = Client::connect(address);
    match second.auth_join("nobody-ten", "wrong-password") {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "auth.invalid"),
        other => panic!("expected auth.invalid, got {other:?}"),
    }
    match second.auth_join("nobody-eleven", "wrong-password") {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "auth.rate_limited"),
        other => panic!("expected auth.rate_limited, got {other:?}"),
    }
    drop(second);

    // The already-authenticated session from the same IP is not penalized by
    // the exhausted budget.
    first.send(&ClientCommand::Ping { nonce: 7 });
    match first.recv() {
        ServerMessage::Pong { nonce } => assert_eq!(nonce, 7),
        other => panic!("expected pong, got {other:?}"),
    }
    drop(first);

    let report = server
        .join()
        .expect("server thread")
        .expect("listener result");
    assert_eq!(report.sessions, 2, "both accepted connections were served");
}
