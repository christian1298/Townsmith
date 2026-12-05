//! Pre-auth connection budgets (docs/83 §4.5).
//!
//! A listener admits at most 16 unauthenticated sockets per peer IP and 256
//! process-wide. The slot is released when the connection authenticates, not
//! merely when it sends a command, so a legitimate long-lived session does not
//! consume a pre-auth budget forever.

use std::io::{Read, Write};
use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::thread;
use std::time::Duration;

use townsmith_server::listen::{run_listen, ListenConfig};
use townsmith_server::protocol::{
    read_json_frame, write_json_frame, ClientCommand, ServerMessage, LOOPBACK_SEED,
    PROTOCOL_VERSION, SESSION_IO_TIMEOUT,
};
use townsmith_server::world::{ClientRole, ServerWorld};

const CONTENT_HASH: &str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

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

    fn probe(&mut self) {
        // A pre-hello command that is answered without authenticating: this
        // proves the session thread is running and the slot is held.
        self.send(&ClientCommand::SetTax {
            resident_rate: 1,
            business_rate: 1,
        });
        match self.recv() {
            ServerMessage::Reject { code, .. } => assert_eq!(code, "not_hello"),
            other => panic!("expected a pre-hello rejection, got {other:?}"),
        }
    }
}

#[test]
fn unauthenticated_connections_are_capped_and_auth_releases_a_slot() {
    let world = ServerWorld::with_role(LOOPBACK_SEED, ClientRole::Mayor);
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
    let address = listener.local_addr().expect("address");
    let config = ListenConfig {
        save_path: None,
        autosave_ticks: 0,
        shutdown_save: false,
        journal: None,
        tls: None,
        journal_boundary_entries: 0,
    };
    // Sixteen unauthenticated sockets, one rejected socket, then one admitted
    // socket after a slot is released: seventeen sessions exactly.
    let server = thread::spawn(move || run_listen(listener, world, config, Some(17)));

    let mut unauthenticated = Vec::with_capacity(16);
    for _ in 0..16 {
        let mut client = Client::connect(address);
        client.probe();
        unauthenticated.push(client);
    }

    let mut rejected = Client::connect(address);
    // Send first, as a real client does, so the server's half-close/drain path
    // is exercised instead of a quiet socket that never wrote anything.
    rejected.send(&ClientCommand::Hello {
        protocol_version: PROTOCOL_VERSION,
        content_hash: CONTENT_HASH.to_string(),
        player_name: "rejected".to_string(),
    });
    match rejected.recv() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "auth.rate_limited"),
        other => panic!("expected auth.rate_limited, got {other:?}"),
    }

    // Authenticate one of the sixteen. Its pre-auth slot is released as soon
    // as `hello` is accepted, even though the session stays open.
    let mut authenticated = unauthenticated.remove(0);
    authenticated.send(&ClientCommand::Hello {
        protocol_version: PROTOCOL_VERSION,
        content_hash: CONTENT_HASH.to_string(),
        player_name: "alice".to_string(),
    });
    assert!(matches!(
        authenticated.recv(),
        ServerMessage::Welcome { .. }
    ));

    let mut admitted = Client::connect(address);
    admitted.probe();

    drop(unauthenticated);
    drop(authenticated);
    drop(admitted);
    drop(rejected);

    let report = server
        .join()
        .expect("server thread")
        .expect("listener result");
    assert_eq!(report.sessions, 17, "the rejected socket is not a session");
}

#[test]
fn a_partial_frame_is_closed_at_the_authentication_deadline() {
    let world = ServerWorld::with_role(LOOPBACK_SEED, ClientRole::Mayor);
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
    let address = listener.local_addr().expect("address");
    let config = ListenConfig {
        save_path: None,
        autosave_ticks: 0,
        shutdown_save: false,
        journal: None,
        tls: None,
        journal_boundary_entries: 0,
    };
    let server = thread::spawn(move || run_listen(listener, world, config, Some(1)));

    let mut client = Client::connect(address);
    // A complete length header plus one payload byte: a partial frame with no
    // completed command. Without an absolute deadline this socket could hold
    // a pre-auth slot forever by trickling one byte at a time.
    client
        .stream
        .write_all(&[0, 0, 0, 10, b'{'])
        .expect("write partial frame");
    client
        .stream
        .set_read_timeout(Some(Duration::from_secs(15)))
        .expect("read timeout");
    let mut byte = [0_u8; 1];
    let count = client
        .stream
        .read(&mut byte)
        .expect("server closes the deadline socket");
    assert_eq!(count, 0, "the server closed without a frame");

    let report = server
        .join()
        .expect("server thread")
        .expect("listener result");
    assert_eq!(report.sessions, 1);
}
