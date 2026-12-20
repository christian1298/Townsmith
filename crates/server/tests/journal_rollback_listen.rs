//! Listener-owned bounded journal rollback (D-040).
//!
//! These tests drive a real `run_listen` world with a crash-safe journal and a
//! boundary ring, then exercise `journal_rollback_preview` and
//! `journal_rollback_apply` over the v1 TCP protocol. The ring captures one
//! boundary per accepted journal sequence so the scripted session is short and
//! every target is unambiguous.
//!
//! The scripted session is:
//!
//! 1. `alice` completes `hello` (journal sequence 1, boundary tick 0).
//! 2. `alice` places three roads (sequences 2–4, ticks 1–3).
//! 3. A preview through sequence 2 reports boundary tick 1, a deterministic
//!    checksum, and exactly two discarded entries; the live world is untouched.
//! 4. An apply with a wrong checksum is rejected with
//!    `journal.checksum_mismatch`; the matching apply restores tick 1, pushes a
//!    snapshot to the connection, and increments the in-memory epoch.
//!
//! A second world proves the Admin gate and the `confirm` requirement with two
//! online players, and a third proves a disabled ring reports
//! `journal.unavailable`. Everything is response-driven; there are no sleeps.

use std::fs;
use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;

use townsmith_server::journal_cli;
use townsmith_server::listen::{run_listen, ListenConfig};
use townsmith_server::protocol::{
    codes, read_json_frame, write_json_frame, ClientCommand, ServerMessage, PROTOCOL_VERSION,
    SESSION_IO_TIMEOUT,
};
use townsmith_server::world::{codes as world_codes, ClientRole, ServerWorld};

const CONTENT_HASH: &str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

static NEXT: AtomicU64 = AtomicU64::new(1);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-rollback-listen-{label}-{}-{}",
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
    fn hello(address: SocketAddr, name: &str) -> Self {
        let stream = TcpStream::connect(address).expect("connect");
        stream
            .set_read_timeout(Some(SESSION_IO_TIMEOUT))
            .expect("read timeout");
        stream
            .set_write_timeout(Some(SESSION_IO_TIMEOUT))
            .expect("write timeout");
        let mut client = Self { stream };
        client.send(&ClientCommand::Hello {
            protocol_version: PROTOCOL_VERSION,
            content_hash: CONTENT_HASH.to_string(),
            player_name: name.to_string(),
        });
        match client.recv_skip_chat() {
            ServerMessage::Welcome { resumed, .. } => assert!(!resumed),
            other => panic!("{name} expected welcome, got {other:?}"),
        }
        client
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

    fn place_road(&mut self, start: [i32; 2], end: [i32; 2]) -> (u64, String) {
        self.send(&ClientCommand::PlaceRoad { start, end });
        match self.recv_skip_chat() {
            ServerMessage::Snapshot { tick, checksum, .. } => (tick, checksum),
            other => panic!("expected snapshot, got {other:?}"),
        }
    }

    fn status(&mut self) -> (u64, String, u32) {
        self.send(&ClientCommand::ServerStatus);
        match self.recv_skip_chat() {
            ServerMessage::ServerStatus {
                tick,
                checksum,
                roads,
                ..
            } => (tick, checksum, roads),
            other => panic!("expected server_status, got {other:?}"),
        }
    }

    fn disconnect(&mut self) {
        self.send(&ClientCommand::Disconnect);
        assert!(matches!(self.recv_skip_chat(), ServerMessage::Goodbye));
    }
}

fn start(
    role: ClientRole,
    journal_dir: &Path,
    boundary_entries: u64,
    max_sessions: u64,
) -> (
    SocketAddr,
    thread::JoinHandle<std::io::Result<townsmith_server::listen::ListenReport>>,
) {
    let seed = townsmith_server::protocol::LOOPBACK_SEED;
    let world = ServerWorld::with_role(seed, role);
    start_world(world, journal_dir, boundary_entries, max_sessions)
}

fn start_world(
    world: ServerWorld,
    journal_dir: &Path,
    boundary_entries: u64,
    max_sessions: u64,
) -> (
    SocketAddr,
    thread::JoinHandle<std::io::Result<townsmith_server::listen::ListenReport>>,
) {
    let seed = townsmith_server::protocol::LOOPBACK_SEED;
    let opened = journal_cli::open_or_create(journal_dir, seed, CONTENT_HASH).expect("journal");
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
    let address = listener.local_addr().expect("local address");
    let config = ListenConfig {
        save_path: None,
        autosave_ticks: 0,
        shutdown_save: false,
        journal: Some(Arc::new(Mutex::new(opened.runtime))),
        tls: None,
        journal_boundary_entries: boundary_entries,
    };
    let handle = thread::spawn(move || run_listen(listener, world, config, Some(max_sessions)));
    (address, handle)
}

fn stop(
    handle: thread::JoinHandle<std::io::Result<townsmith_server::listen::ListenReport>>,
) -> townsmith_server::listen::ListenReport {
    handle.join().expect("server thread").expect("listen")
}

#[test]
fn preview_is_read_only_and_apply_restores_the_boundary() {
    let dir = TempDir::new("apply");
    let (address, handle) = start(ClientRole::Admin, dir.path(), 1, 1);
    let mut alice = Client::hello(address, "alice");

    let (tick1, checksum1) = alice.place_road([0, 0], [4, 0]);
    let (tick2, _) = alice.place_road([0, 2], [4, 2]);
    let (tick3, checksum3) = alice.place_road([0, 4], [4, 4]);
    assert_eq!((tick1, tick2, tick3), (1, 2, 3));

    alice.send(&ClientCommand::JournalRollbackPreview { through_seq: 2 });
    let (boundary_tick, boundary_last_seq, discarded_entries, tags, preview_checksum, epoch) =
        match alice.recv_skip_chat() {
            ServerMessage::JournalRollbackPreview {
                boundary_tick,
                boundary_last_seq,
                discarded_entries,
                discarded_tags,
                checksum,
                epoch,
                ..
            } => (
                boundary_tick,
                boundary_last_seq,
                discarded_entries,
                discarded_tags,
                checksum,
                epoch,
            ),
            other => panic!("expected preview, got {other:?}"),
        };
    assert_eq!(boundary_tick, Some(1));
    assert_eq!(boundary_last_seq, 2);
    assert_eq!(discarded_entries, 2);
    assert_eq!(tags, vec!["place_road".to_string()]);
    assert_eq!(preview_checksum, checksum1);
    assert_eq!(epoch, 0);

    // A preview mutates nothing. `server_status` is itself a journaled
    // command, so it advances the discarded count by one after the preview.
    let (live_tick, live_checksum, _) = alice.status();
    assert_eq!(
        (live_tick, live_checksum.as_str()),
        (tick3, checksum3.as_str())
    );

    alice.send(&ClientCommand::JournalRollbackApply {
        through_seq: 2,
        expected_checksum: "0000000000000000".to_string(),
        confirm: false,
    });
    match alice.recv_skip_chat() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, codes::JOURNAL_CHECKSUM_MISMATCH),
        other => panic!("expected checksum rejection, got {other:?}"),
    }

    alice.send(&ClientCommand::JournalRollbackApply {
        through_seq: 2,
        expected_checksum: preview_checksum.clone(),
        confirm: false,
    });
    // The listener pushes a resync snapshot to every hello session before the
    // command response is written.
    match alice.recv_skip_chat() {
        ServerMessage::Snapshot { tick, checksum, .. } => {
            assert_eq!(tick, 1);
            assert_eq!(checksum, preview_checksum);
        }
        other => panic!("expected resync snapshot, got {other:?}"),
    }
    match alice.recv_skip_chat() {
        ServerMessage::JournalRollbackApplied {
            boundary_tick,
            boundary_last_seq,
            discarded_entries,
            checksum,
            epoch,
            ..
        } => {
            assert_eq!(boundary_tick, 1);
            assert_eq!(boundary_last_seq, 2);
            // Preview saw 2; the intervening `server_status` is journaled, so
            // the apply recomputes 3.
            assert_eq!(discarded_entries, 3);
            assert_eq!(checksum, preview_checksum);
            assert_eq!(epoch, 1);
        }
        other => panic!("expected applied, got {other:?}"),
    }

    let (restored_tick, restored_checksum, restored_roads) = alice.status();
    assert_eq!(
        (restored_tick, restored_checksum.as_str()),
        (1, preview_checksum.as_str())
    );
    assert_eq!(restored_roads, 1, "the two later roads are gone");

    // The rollback itself is audited in this session's ring.
    alice.send(&ClientCommand::AuditLog {
        tag: None,
        accepted: None,
        role: None,
        limit: None,
    });
    match alice.recv_skip_chat() {
        ServerMessage::AuditLog { entries, .. } => assert!(entries
            .iter()
            .any(|entry| entry.tag == "journal_rollback_apply")),
        other => panic!("expected audit_log, got {other:?}"),
    }

    alice.disconnect();
    let report = stop(handle);
    assert_eq!(report.tick, 1);
    assert_eq!(report.checksum, preview_checksum);
}

#[test]
fn rollback_requires_admin_and_confirmation_with_two_players() {
    let dir = TempDir::new("viewer");
    let (address, handle) = start(ClientRole::Viewer, dir.path(), 1, 1);
    let mut viewer = Client::hello(address, "viewer");
    viewer.send(&ClientCommand::JournalRollbackPreview { through_seq: 1 });
    match viewer.recv_skip_chat() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, world_codes::FORBIDDEN),
        other => panic!("expected role rejection, got {other:?}"),
    }
    viewer.disconnect();
    let _ = stop(handle);

    let dir = TempDir::new("confirm");
    let (address, handle) = start(ClientRole::Admin, dir.path(), 1, 2);
    let mut alice = Client::hello(address, "alice");
    let mut bob = Client::hello(address, "bob");
    let (_, _) = alice.place_road([0, 0], [4, 0]);

    alice.send(&ClientCommand::JournalRollbackPreview { through_seq: 1 });
    let checksum = match alice.recv_skip_chat() {
        ServerMessage::JournalRollbackPreview { checksum, .. } => checksum,
        other => panic!("expected preview, got {other:?}"),
    };

    alice.send(&ClientCommand::JournalRollbackApply {
        through_seq: 1,
        expected_checksum: checksum.clone(),
        confirm: false,
    });
    match alice.recv_skip_chat() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, codes::JOURNAL_CONFIRM_REQUIRED),
        other => panic!("expected confirm rejection, got {other:?}"),
    }

    alice.send(&ClientCommand::JournalRollbackApply {
        through_seq: 1,
        expected_checksum: checksum.clone(),
        confirm: true,
    });
    // Both sessions receive the resync snapshot; alice also gets the report.
    for client in [&mut alice, &mut bob] {
        match client.recv_skip_chat() {
            ServerMessage::Snapshot { checksum: snap, .. } => assert_eq!(snap, checksum),
            other => panic!("expected resync snapshot, got {other:?}"),
        }
    }
    match alice.recv_skip_chat() {
        ServerMessage::JournalRollbackApplied { epoch, .. } => assert_eq!(epoch, 1),
        other => panic!("expected applied, got {other:?}"),
    }

    alice.disconnect();
    bob.disconnect();
    let _ = stop(handle);
}

#[test]
fn rollback_requires_hello_before_exposing_boundary_or_admin_behavior() {
    let dir = TempDir::new("no-hello");
    let (address, handle) = start(ClientRole::Admin, dir.path(), 1, 1);
    let stream = TcpStream::connect(address).expect("connect");
    stream
        .set_read_timeout(Some(townsmith_server::protocol::SESSION_IO_TIMEOUT))
        .expect("read timeout");
    stream
        .set_write_timeout(Some(townsmith_server::protocol::SESSION_IO_TIMEOUT))
        .expect("write timeout");
    let mut unauthenticated = Client { stream };
    unauthenticated.send(&ClientCommand::JournalRollbackPreview { through_seq: 1 });
    match unauthenticated.recv_skip_chat() {
        ServerMessage::Reject { code, .. } => {
            assert_eq!(code, townsmith_server::auth::codes::AUTH_REQUIRED);
        }
        other => panic!("expected auth.required for preview, got {other:?}"),
    }
    unauthenticated.send(&ClientCommand::JournalRollbackApply {
        through_seq: 1,
        expected_checksum: "0000000000000000".to_string(),
        confirm: true,
    });
    match unauthenticated.recv_skip_chat() {
        ServerMessage::Reject { code, .. } => {
            assert_eq!(code, townsmith_server::auth::codes::AUTH_REQUIRED);
        }
        other => panic!("expected auth.required for apply, got {other:?}"),
    }
    unauthenticated.disconnect();
    let _ = stop(handle);
}

#[test]
fn rollback_is_rejected_in_a_content_read_only_world() {
    let dir = TempDir::new("read-only");
    let seed = townsmith_server::protocol::LOOPBACK_SEED;
    let mut world = ServerWorld::with_role(seed, ClientRole::Admin);
    world.set_content_read_only(true);
    let (address, handle) = start_world(world, dir.path(), 1, 1);
    let mut admin = Client::hello(address, "admin");
    admin.send(&ClientCommand::JournalRollbackPreview { through_seq: 1 });
    match admin.recv_skip_chat() {
        ServerMessage::Reject { code, .. } => {
            assert_eq!(code, codes::CONTENT_READ_ONLY);
        }
        other => panic!("expected content_read_only for preview, got {other:?}"),
    }
    admin.send(&ClientCommand::JournalRollbackApply {
        through_seq: 1,
        expected_checksum: "0000000000000000".to_string(),
        confirm: true,
    });
    match admin.recv_skip_chat() {
        ServerMessage::Reject { code, .. } => {
            assert_eq!(code, codes::CONTENT_READ_ONLY);
        }
        other => panic!("expected content_read_only for apply, got {other:?}"),
    }
    admin.disconnect();
    let _ = stop(handle);
}

#[test]
fn disabled_ring_reports_journal_unavailable() {
    let dir = TempDir::new("disabled");
    let (address, handle) = start(ClientRole::Admin, dir.path(), 0, 1);
    let mut alice = Client::hello(address, "alice");
    alice.send(&ClientCommand::JournalRollbackPreview { through_seq: 1 });
    match alice.recv_skip_chat() {
        ServerMessage::Reject { code, .. } => assert_eq!(code, codes::JOURNAL_UNAVAILABLE),
        other => panic!("expected unavailable, got {other:?}"),
    }
    alice.disconnect();
    let _ = stop(handle);
}
