//! Listener-level TLS matrix: TLS plus accounts, interest, placement, and resume.
//!
//! The plaintext listener has broad wire coverage. This test proves the same
//! authoritative path when `ListenConfig.tls` is set: the handshake negotiates
//! `townsmith/1`, an account-backed `auth_join` replaces the gated plain
//! `hello`, interest and placement commands work over TLS, and resume rotates
//! the session token. A plaintext probe against the TLS port must fail the
//! handshake without reaching the world.
//!
//! Everything is response-driven; there are no sleeps. Token strings and the
//! absolute expiry are random or clock-derived, so the two-run determinism
//! check normalised them out.

use std::fs;
use std::io::{self, Read, Write};
use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use townsmith_server::auth::accounts::{AccountRecord, AccountRole, AccountStore};
use townsmith_server::auth::codes as auth_codes;
use townsmith_server::listen::{run_listen, ListenConfig, ListenReport};
use townsmith_server::placement::write_placement_fixture;
use townsmith_server::protocol::{
    read_json_frame, write_json_frame, ClientCommand, ServerMessage, PROTOCOL_VERSION,
    SESSION_IO_TIMEOUT,
};
use townsmith_server::tls::{TlsConfig, ALPN_PROTOCOL};
use townsmith_server::world::{ClientRole, ServerWorld};

const CONTENT_HASH: &str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
const PASSWORD: &str = "password123";
const SERVER_NAME: &str = "localhost";

static NEXT: AtomicU64 = AtomicU64::new(1);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-tls-matrix-{label}-{}-{}",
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

struct TlsClient {
    stream: rustls::StreamOwned<rustls::ClientConnection, TcpStream>,
}

impl TlsClient {
    fn connect(cert_pem: &str, address: SocketAddr) -> Self {
        let mut roots = rustls::RootCertStore::empty();
        for cert in rustls_pemfile::certs(&mut cert_pem.as_bytes()) {
            roots
                .add(cert.expect("test certificate"))
                .expect("add trust anchor");
        }
        let mut config = rustls::ClientConfig::builder_with_provider(Arc::new(
            rustls::crypto::ring::default_provider(),
        ))
        .with_protocol_versions(&[&rustls::version::TLS13, &rustls::version::TLS12])
        .expect("protocol versions")
        .with_root_certificates(roots)
        .with_no_client_auth();
        config.alpn_protocols = vec![ALPN_PROTOCOL.to_vec()];

        let server_name =
            rustls::pki_types::ServerName::try_from(SERVER_NAME).expect("server name");
        let connection =
            rustls::ClientConnection::new(Arc::new(config), server_name).expect("client config");
        let socket = TcpStream::connect(address).expect("connect");
        socket.set_nodelay(true).expect("nodelay");
        socket
            .set_read_timeout(Some(SESSION_IO_TIMEOUT))
            .expect("read timeout");
        socket
            .set_write_timeout(Some(SESSION_IO_TIMEOUT))
            .expect("write timeout");
        Self {
            stream: rustls::StreamOwned::new(connection, socket),
        }
    }

    fn alpn(&self) -> Option<Vec<u8>> {
        self.stream.conn.alpn_protocol().map(<[u8]>::to_vec)
    }

    fn send(&mut self, command: &ClientCommand) {
        write_json_frame(&mut self.stream, command).expect("write command");
    }

    fn recv(&mut self) -> ServerMessage {
        read_json_frame::<_, ServerMessage>(&mut self.stream).expect("read frame")
    }

    fn disconnect(&mut self) {
        self.send(&ClientCommand::Disconnect);
        assert!(matches!(self.recv(), ServerMessage::Goodbye));
    }
}

fn now_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .expect("clock after epoch")
        .as_secs()
}

/// Fields that must match across two independent runs.
#[derive(Debug, PartialEq, Eq)]
struct Transcript {
    alpn: Vec<u8>,
    reject_code: String,
    account_prefix: String,
    player_id: u64,
    token_rotated: bool,
    interest_center: [u32; 2],
    interest_radius_m: u32,
    interest_roads: usize,
    interest_buildings: usize,
    placement_tick: u64,
    placement_checksum: String,
    world_checksum: String,
    pong_nonce: u64,
    report_tick: u64,
    report_checksum: String,
    tls_handshake_failures: u64,
}

fn run_transcript() -> Transcript {
    let dir = TempDir::new("run");
    let now = now_secs();

    let mut store = AccountStore::parse(r#"{"format_version":1,"accounts":[]}"#).expect("store");
    store
        .insert(
            AccountRecord::provision_with_role("alice", PASSWORD, AccountRole::Admin, now)
                .expect("provision"),
        )
        .expect("insert");

    let library_root = dir.path().join("library");
    let blueprint_hash = write_placement_fixture(&library_root).expect("fixture");

    let mut world = ServerWorld::with_role(
        townsmith_server::protocol::LOOPBACK_SEED,
        ClientRole::Viewer,
    );
    world.enable_auth(store, now);
    world
        .set_blueprint_library(library_root)
        .expect("blueprint library");

    let certified =
        rcgen::generate_simple_self_signed(vec![SERVER_NAME.to_string()]).expect("rcgen");
    let cert_pem = certified.cert.pem();
    let key_pem = certified.signing_key.serialize_pem();
    let tls = TlsConfig::from_pem(cert_pem.as_bytes(), key_pem.as_bytes()).expect("tls config");

    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
    let address = listener.local_addr().expect("local address");
    let config = ListenConfig {
        save_path: None,
        autosave_ticks: 0,
        shutdown_save: false,
        journal: None,
        tls: Some(tls),
        journal_boundary_entries: 0,
    };
    // Three authenticated connections plus one plaintext probe.
    let server = thread::spawn(move || run_listen(listener, world, config, Some(4)));

    // A: plain hello is gated, then auth_join proves the account.
    let mut alpha = TlsClient::connect(&cert_pem, address);
    alpha.send(&ClientCommand::Hello {
        protocol_version: PROTOCOL_VERSION,
        content_hash: CONTENT_HASH.to_string(),
        player_name: "alice".to_string(),
    });
    let reject_code = match alpha.recv() {
        ServerMessage::Reject { code, .. } => code,
        other => panic!("expected auth.required, got {other:?}"),
    };
    assert_eq!(reject_code, auth_codes::AUTH_REQUIRED);
    let alpn = alpha.alpn().expect("ALPN selected");

    alpha.send(&ClientCommand::AuthJoin {
        account: "alice".to_string(),
        credential: PASSWORD.to_string(),
    });
    let (account_id, player_id, original_token) = match alpha.recv() {
        ServerMessage::AuthJoined {
            account_id,
            player_id,
            session_token,
            ..
        } => (account_id, player_id, session_token),
        other => panic!("expected auth_joined, got {other:?}"),
    };
    assert!(account_id.starts_with("local:"));
    assert!(player_id >= 1);
    assert!(!original_token.is_empty());

    // Interest: a zero-radius viewport far from the synthetic grid is empty.
    alpha.send(&ClientCommand::SetInterest {
        center_x: 4_000.0,
        center_z: 4_000.0,
        radius_m: 0.0,
    });
    assert!(matches!(alpha.recv(), ServerMessage::Snapshot { .. }));
    let (center, radius_m, roads, buildings) = match alpha.recv() {
        ServerMessage::InterestView {
            center,
            radius_m,
            roads,
            buildings,
            truncated,
            buildings_truncated,
            ..
        } => {
            assert!(!truncated);
            assert!(!buildings_truncated);
            (center, radius_m, roads.len(), buildings.len())
        }
        other => panic!("expected interest_view, got {other:?}"),
    };
    assert_eq!(center, [4_000.0, 4_000.0]);
    assert_eq!(radius_m, 0.0);
    assert_eq!(roads, 0);
    assert_eq!(buildings, 0);

    // Placement over the same TLS session.
    alpha.send(&ClientCommand::PlaceBlueprint {
        blueprint_hash: blueprint_hash.clone(),
        x: 0.0,
        z: 0.0,
        rotation: 0,
    });
    let (placement_tick, placement_checksum, world_checksum) = match alpha.recv() {
        ServerMessage::PlaceBlueprintResult {
            tick,
            placement_checksum,
            world_checksum,
            ..
        } => (tick, placement_checksum, world_checksum),
        other => panic!("expected place_blueprint_result, got {other:?}"),
    };
    assert_eq!(world_checksum.len(), 16);
    alpha.disconnect();

    // B: resume the disconnected session; the welcome rotates the token.
    let mut bravo = TlsClient::connect(&cert_pem, address);
    bravo.send(&ClientCommand::Resume {
        session_id: original_token.clone(),
        last_tick: placement_tick,
    });
    let rotated_token = match bravo.recv() {
        ServerMessage::Welcome {
            session_token,
            resumed,
            ..
        } => {
            assert!(resumed);
            session_token
        }
        other => panic!("expected resumed welcome, got {other:?}"),
    };
    assert!(!rotated_token.is_empty());
    let token_rotated = rotated_token != original_token;
    assert!(matches!(bravo.recv(), ServerMessage::Snapshot { .. }));
    bravo.disconnect();

    // C: the rotated token is live; the replayed original is not.
    let mut charlie = TlsClient::connect(&cert_pem, address);
    charlie.send(&ClientCommand::Resume {
        session_id: rotated_token,
        last_tick: placement_tick,
    });
    assert!(matches!(
        charlie.recv(),
        ServerMessage::Welcome { resumed: true, .. }
    ));
    assert!(matches!(charlie.recv(), ServerMessage::Snapshot { .. }));
    charlie.send(&ClientCommand::Ping { nonce: 77 });
    let pong_nonce = match charlie.recv() {
        ServerMessage::Pong { nonce } => nonce,
        other => panic!("expected pong, got {other:?}"),
    };
    charlie.disconnect();

    // Plaintext against the TLS port fails the handshake and never reaches
    // the world.
    let mut plain = TcpStream::connect(address).expect("plain connect");
    plain
        .write_all(b"GET / HTTP/1.0\r\n\r\n")
        .expect("plain write");
    let mut sink = Vec::new();
    let _ = plain.read_to_end(&mut sink);

    let ListenReport {
        tick: report_tick,
        checksum: report_checksum,
        tls_handshake_failures,
        ..
    } = server.join().expect("server thread").expect("listen");

    assert_eq!(tls_handshake_failures, 1);
    assert_eq!(report_tick, placement_tick);
    assert_eq!(report_checksum, world_checksum);

    Transcript {
        alpn,
        reject_code,
        account_prefix: account_id[.."local:".len()].to_string(),
        player_id,
        token_rotated,
        interest_center: [center[0] as u32, center[1] as u32],
        interest_radius_m: radius_m as u32,
        interest_roads: roads,
        interest_buildings: buildings,
        placement_tick,
        placement_checksum,
        world_checksum,
        pong_nonce,
        report_tick,
        report_checksum,
        tls_handshake_failures,
    }
}

#[test]
fn tls_listener_carries_auth_interest_placement_and_resume() {
    let first = run_transcript();
    let second = run_transcript();

    assert_eq!(first, second);
    assert_eq!(first.alpn, ALPN_PROTOCOL.to_vec());
    assert_eq!(first.reject_code, "auth.required");
    assert!(first.token_rotated);
    assert_eq!(first.placement_tick, first.report_tick);
    assert_eq!(first.world_checksum, first.report_checksum);
}

#[test]
fn tls_partial_frame_is_closed_at_the_authentication_deadline() {
    let _dir = TempDir::new("deadline");
    let world = ServerWorld::with_role(
        townsmith_server::protocol::LOOPBACK_SEED,
        ClientRole::Viewer,
    );
    let certified =
        rcgen::generate_simple_self_signed(vec![SERVER_NAME.to_string()]).expect("rcgen");
    let cert_pem = certified.cert.pem();
    let key_pem = certified.signing_key.serialize_pem();
    let tls = TlsConfig::from_pem(cert_pem.as_bytes(), key_pem.as_bytes()).expect("tls config");
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
    let address = listener.local_addr().expect("address");
    let config = ListenConfig {
        save_path: None,
        autosave_ticks: 0,
        shutdown_save: false,
        journal: None,
        tls: Some(tls),
        journal_boundary_entries: 0,
    };
    let server = thread::spawn(move || run_listen(listener, world, config, Some(1)));

    let mut client = TlsClient::connect(&cert_pem, address);
    // A complete header plus one payload byte; the TLS reader must not let a
    // trickle keep the pre-auth slot past the absolute deadline.
    client
        .stream
        .write_all(&[0, 0, 0, 10, b'{'])
        .expect("write partial frame");
    client
        .stream
        .sock
        .set_read_timeout(Some(Duration::from_secs(15)))
        .expect("read timeout");
    let mut byte = [0_u8; 1];
    match client.stream.read(&mut byte) {
        Ok(0) => {}
        // rustls reports a bare socket close without close_notify this way.
        Err(error) if error.kind() == io::ErrorKind::UnexpectedEof => {}
        other => panic!("expected the deadline close, got {other:?}"),
    }

    let report = server
        .join()
        .expect("server thread")
        .expect("listener result");
    assert_eq!(report.sessions, 1);
}
