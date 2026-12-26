//! Authoritative batch building move over a real loopback listener.
//!
//! Loads the deterministic move fixture (placements 1–3 completed, placement 4
//! on an open site), then drives one real TCP client through:
//!
//! 1. a mixed `move_buildings` batch (two moved completed placements plus one
//!    exact no-op) returning `move_buildings_result` with one tick advance,
//!    per-entry `changed` flags, zero charge, and fresh checksums;
//! 2. an identical repeat returning `changed = false` with the same tick and
//!    checksums;
//! 3. a cross-move collision, duplicate id, out-of-range entry, and open-site
//!    move, each rejecting with its stable code and leaving the world
//!    unchanged;
//! 4. clean disconnect save and reload matching the accepted state/checksum.

use std::fs;
use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::thread;

use townsmith_server::listen::{run_listen, ListenConfig};
use townsmith_server::move_smoke::write_move_fixture;
use townsmith_server::placement::write_placement_fixture;
use townsmith_server::protocol::{
    codes, read_json_frame, write_json_frame, ClientCommand, MoveBuildingRequest, ServerMessage,
    PROTOCOL_VERSION, SESSION_IO_TIMEOUT,
};
use townsmith_server::world::{ClientRole, ServerWorld};

const CONTENT_HASH: &str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
const SAVE_NAME: &str = "world.json";

static NEXT_DIR: AtomicU64 = AtomicU64::new(0);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-server-batch-move-listen-{label}-{}-{}",
            std::process::id(),
            NEXT_DIR.fetch_add(1, Ordering::Relaxed)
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
}

fn entry(placement_id: u64, x: f64, z: f64, rotation: i32) -> MoveBuildingRequest {
    MoveBuildingRequest {
        placement_id,
        x,
        z,
        rotation,
    }
}

#[derive(Debug, PartialEq, Eq)]
struct Outcome {
    accepted_tick: u64,
    accepted_checksum: String,
    repeat_tick: u64,
    repeat_checksum: String,
    collision_code: String,
    duplicate_code: String,
    out_of_range_code: String,
    incomplete_code: String,
    refusals_unchanged: bool,
    status_tick: u64,
    status_checksum: String,
    placements: u32,
    reloaded_matches: bool,
}

fn run_scenario() -> Outcome {
    let library = TempDir::new("library");
    let save_dir = TempDir::new("save");
    let hash = write_placement_fixture(library.path()).expect("fixture");
    let fixture_path = save_dir.path().join("move-fixture.json");
    let fixture = write_move_fixture(&fixture_path).expect("move fixture");
    assert_eq!(fixture.placed, 4);
    assert_eq!(fixture.completed, 3);
    assert_eq!(fixture.incomplete, 1);
    let save_path = save_dir.path().join(SAVE_NAME);

    let mut world = ServerWorld::load_from(&fixture_path)
        .expect("load move fixture")
        .world;
    world.set_role(ClientRole::Mayor);
    world
        .set_blueprint_library(library.path().to_path_buf())
        .expect("configure library");
    let fixture_tick = world.tick;

    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
    let address = listener.local_addr().expect("address");
    let config = ListenConfig {
        save_path: Some(save_path.clone()),
        autosave_ticks: 0,
        shutdown_save: false,
        journal: None,
        tls: None,
        journal_boundary_entries: 0,
    };
    let server = thread::spawn(move || run_listen(listener, world, config, Some(1)));

    let mut client = Client::connect(address);
    client.send(&ClientCommand::Hello {
        protocol_version: PROTOCOL_VERSION,
        content_hash: CONTENT_HASH.to_string(),
        player_name: "batch-mayor".to_string(),
    });
    assert!(matches!(client.recv(), ServerMessage::Welcome { .. }));

    let mixed = ClientCommand::MoveBuildings {
        moves: vec![
            entry(1, 64.0, 0.0, 90),
            entry(2, 64.0, 24.0, 90),
            entry(3, 16.0, 56.0, 90),
        ],
    };
    client.send(&mixed);
    let (accepted_tick, accepted_checksum, accepted_placements) = match client.recv() {
        ServerMessage::MoveBuildingsResult {
            tick,
            changed,
            placement_checksum,
            world_checksum,
            charge,
            moves,
        } => {
            assert!(changed);
            assert_eq!(charge, 0.0);
            assert_eq!(moves.len(), 3);
            assert_eq!(
                moves.iter().map(|entry| entry.changed).collect::<Vec<_>>(),
                vec![true, true, false]
            );
            assert_eq!(moves[0].placement_id, 1);
            assert_eq!(moves[0].placement.blueprint_hash, hash);
            assert_eq!(moves[0].placement.center[0], 64.0);
            assert_eq!(moves[0].placement.center[2], 0.0);
            assert_eq!(moves[0].placement.rotation_deg, 90);
            assert_eq!(moves[1].placement.center[0], 64.0);
            assert_eq!(moves[1].placement.center[2], 24.0);
            assert_eq!(moves[2].placement.center[0], 16.0);
            assert_eq!(moves[2].placement.center[2], 56.0);
            assert_eq!(placement_checksum.len(), 16);
            assert_eq!(world_checksum.len(), 16);
            (
                tick,
                format!("{placement_checksum}:{world_checksum}"),
                moves.clone(),
            )
        }
        other => panic!("expected move_buildings_result, got {other:?}"),
    };
    assert_eq!(accepted_placements.len(), 3);
    assert_eq!(
        accepted_tick,
        fixture_tick + 1,
        "fixture tick plus one batch tick"
    );

    client.send(&mixed);
    let (repeat_tick, repeat_checksum) = match client.recv() {
        ServerMessage::MoveBuildingsResult {
            tick,
            changed,
            placement_checksum,
            world_checksum,
            charge,
            moves,
        } => {
            assert!(!changed);
            assert_eq!(charge, 0.0);
            assert_eq!(moves.len(), accepted_placements.len());
            for (entry, accepted) in moves.iter().zip(&accepted_placements) {
                assert!(!entry.changed);
                assert_eq!(entry.placement_id, accepted.placement_id);
                assert_eq!(entry.blueprint_hash, accepted.blueprint_hash);
                assert_eq!(entry.placement, accepted.placement);
            }
            (tick, format!("{placement_checksum}:{world_checksum}"))
        }
        other => panic!("expected idempotent move_buildings_result, got {other:?}"),
    };
    assert_eq!(repeat_tick, accepted_tick);
    assert_eq!(repeat_checksum, accepted_checksum);

    client.send(&ClientCommand::ServerStatus);
    let (before_tick, before_checksum) = match client.recv() {
        ServerMessage::ServerStatus { tick, checksum, .. } => (tick, checksum),
        other => panic!("expected server_status, got {other:?}"),
    };

    client.send(&ClientCommand::MoveBuildings {
        moves: vec![entry(1, 96.0, 0.0, 0), entry(2, 96.0, 0.0, 0)],
    });
    let collision_code = match client.recv() {
        ServerMessage::Reject { code, .. } => code,
        other => panic!("expected collision reject, got {other:?}"),
    };

    client.send(&ClientCommand::MoveBuildings {
        moves: vec![entry(1, 96.0, 0.0, 0), entry(1, 96.0, 24.0, 0)],
    });
    let duplicate_code = match client.recv() {
        ServerMessage::Reject { code, .. } => code,
        other => panic!("expected duplicate reject, got {other:?}"),
    };

    client.send(&ClientCommand::MoveBuildings {
        moves: vec![entry(1, 1_000_001.0, 0.0, 0)],
    });
    let out_of_range_code = match client.recv() {
        ServerMessage::Reject { code, .. } => code,
        other => panic!("expected out-of-range reject, got {other:?}"),
    };

    client.send(&ClientCommand::MoveBuildings {
        moves: vec![entry(1, 96.0, 0.0, 0), entry(4, 96.0, 24.0, 0)],
    });
    let incomplete_code = match client.recv() {
        ServerMessage::Reject { code, .. } => code,
        other => panic!("expected incomplete reject, got {other:?}"),
    };

    client.send(&ClientCommand::ServerStatus);
    let (after_refusal_tick, after_refusal_checksum) = match client.recv() {
        ServerMessage::ServerStatus { tick, checksum, .. } => (tick, checksum),
        other => panic!("expected server_status, got {other:?}"),
    };
    let refusals_unchanged =
        before_tick == after_refusal_tick && before_checksum == after_refusal_checksum;

    client.send(&ClientCommand::SetTax {
        resident_rate: 6,
        business_rate: 8,
    });
    assert!(matches!(client.recv(), ServerMessage::Snapshot { .. }));

    client.send(&ClientCommand::ServerStatus);
    let (status_tick, status_checksum, placements) = match client.recv() {
        ServerMessage::ServerStatus {
            tick,
            checksum,
            placements,
            ..
        } => (tick, checksum, placements),
        other => panic!("expected server_status, got {other:?}"),
    };

    client.send(&ClientCommand::Disconnect);
    assert!(matches!(client.recv(), ServerMessage::Goodbye));

    let report = server
        .join()
        .expect("listen thread panicked")
        .expect("listen returned an error");
    assert_eq!(report.sessions, 1);
    assert_eq!(report.tick, status_tick);
    assert_eq!(report.checksum, status_checksum);

    let save_json = fs::read_to_string(&save_path).expect("save exists");
    assert!(!save_json.contains(&library.path().to_string_lossy().to_string()));
    let loaded = ServerWorld::load_from(&save_path).expect("load save");
    let loaded_world = loaded.world;
    let accepted_world_checksum = accepted_checksum.split(':').nth(1).unwrap_or("");
    let record = |id: u64| {
        loaded_world
            .placements
            .as_ref()
            .and_then(|store| store.placements.iter().find(|p| p.id == id))
    };
    let reloaded_matches = loaded_world.checksum() == status_checksum
        && record(1)
            .is_some_and(|p| p.center[0] == 64.0 && p.center[2] == 0.0 && p.rotation_deg == 90)
        && record(2)
            .is_some_and(|p| p.center[0] == 64.0 && p.center[2] == 24.0 && p.rotation_deg == 90)
        && record(3)
            .is_some_and(|p| p.center[0] == 16.0 && p.center[2] == 56.0 && p.rotation_deg == 90)
        && record(4)
            .is_some_and(|p| p.center[0] == 16.0 && p.center[2] == 72.0 && p.rotation_deg == 0)
        && loaded_world
            .construction
            .as_ref()
            .and_then(|store| store.site(4))
            .is_some_and(|site| !site.is_complete())
        && loaded_world
            .construction
            .as_ref()
            .and_then(|store| store.site(1))
            .is_some_and(|site| site.is_complete())
        && !accepted_world_checksum.is_empty();

    Outcome {
        accepted_tick,
        accepted_checksum,
        repeat_tick,
        repeat_checksum,
        collision_code,
        duplicate_code,
        out_of_range_code,
        incomplete_code,
        refusals_unchanged,
        status_tick,
        status_checksum,
        placements,
        reloaded_matches,
    }
}

#[test]
fn listen_batch_move_is_authoritative_and_deterministic() {
    let first = run_scenario();
    let second = run_scenario();
    assert_eq!(first, second, "two runs must agree");
    assert!(first.reloaded_matches);
    assert!(first.refusals_unchanged);
    assert_eq!(first.collision_code, codes::PLACEMENT_OVERLAP);
    assert_eq!(first.duplicate_code, codes::MOVE_BATCH_DUPLICATE_PLACEMENT);
    assert_eq!(first.out_of_range_code, codes::PLACEMENT_OUT_OF_RANGE);
    assert_eq!(first.incomplete_code, codes::MOVE_NOT_COMPLETED);
    assert_eq!(first.placements, 4);
    assert_eq!(first.repeat_tick, first.accepted_tick);
    println!(
        "SERVER_BATCH_MOVE_LISTEN tick={} checksum={} status=ok",
        first.status_tick, first.status_checksum
    );
}
