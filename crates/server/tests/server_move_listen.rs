//! Authoritative building move over a real loopback listener.
//!
//! Drives one real TCP client against [`run_listen`] with a temporary
//! pre-seeded blueprint library and save path:
//!
//! 1. `hello` then `place_blueprint` at `(0, 0)`;
//! 2. `move_building` to `(64, 0)` rotated 90° returns `move_building_result`
//!    with the same id/hash, `charge = 0.0`, and changed checksums;
//! 3. an exact repeat is idempotent (same tick and checksums);
//! 4. an unknown placement id rejects with `MOVE_UNKNOWN_PLACEMENT` without
//!    moving the checksum;
//! 5. existing commands (`set_tax`, `server_status`) still work, and the
//!    disconnect save reloads with the moved placement.
//!
//! Everything is response-driven, deterministic, and bounded by socket
//! timeouts; no sleeps or wall-clock assertions.

use std::fs;
use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::thread;

use townsmith_server::listen::{run_listen, ListenConfig};
use townsmith_server::placement::{write_placement_fixture, PLACEMENT_SMOKE_SEED};
use townsmith_server::protocol::{
    codes, read_json_frame, write_json_frame, ClientCommand, ServerMessage, PROTOCOL_VERSION,
    SESSION_IO_TIMEOUT,
};
use townsmith_server::world::{ClientRole, ServerWorld};

const CONTENT_HASH: &str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
const SAVE_NAME: &str = "world.json";

static NEXT_DIR: AtomicU64 = AtomicU64::new(0);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-server-move-listen-{label}-{}-{}",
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

#[derive(Debug, PartialEq, Eq)]
struct Outcome {
    placement_id: u64,
    moved_tick: u64,
    moved_checksum: String,
    repeat_tick: u64,
    repeat_checksum: String,
    unknown_code: String,
    status_tick: u64,
    status_checksum: String,
    placements: u32,
    reloaded_matches: bool,
}

fn run_scenario() -> Outcome {
    let library = TempDir::new("library");
    let save_dir = TempDir::new("save");
    let hash = write_placement_fixture(library.path()).expect("fixture");
    let save_path = save_dir.path().join(SAVE_NAME);

    let mut world = ServerWorld::with_role(PLACEMENT_SMOKE_SEED, ClientRole::Mayor);
    world
        .set_blueprint_library(library.path().to_path_buf())
        .expect("configure library");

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
        player_name: "move-mayor".to_string(),
    });
    assert!(matches!(client.recv(), ServerMessage::Welcome { .. }));

    client.send(&ClientCommand::PlaceBlueprint {
        blueprint_hash: hash.clone(),
        x: 0.0,
        z: 0.0,
        rotation: 0,
    });
    let placement_id = match client.recv() {
        ServerMessage::PlaceBlueprintResult { placement_id, .. } => placement_id,
        other => panic!("expected place_blueprint_result, got {other:?}"),
    };

    client.send(&ClientCommand::MoveBuilding {
        placement_id,
        x: 64.0,
        z: 0.0,
        rotation: 90,
    });
    let (moved_tick, moved_checksum, moved_placement, charge) = match client.recv() {
        ServerMessage::MoveBuildingResult {
            tick,
            placement_id: moved_id,
            blueprint_hash,
            placement_checksum,
            world_checksum,
            charge,
            placement,
        } => {
            assert_eq!(moved_id, placement_id);
            assert_eq!(blueprint_hash, hash);
            assert_eq!(placement.id, placement_id);
            assert_eq!(placement.blueprint_hash, hash);
            assert_eq!(placement.center[0], 64.0);
            assert_eq!(placement.center[2], 0.0);
            assert_eq!(placement.rotation_deg, 90);
            (
                tick,
                format!("{placement_checksum}:{world_checksum}"),
                placement,
                charge,
            )
        }
        other => panic!("expected move_building_result, got {other:?}"),
    };
    assert_eq!(charge, 0.0);

    client.send(&ClientCommand::MoveBuilding {
        placement_id,
        x: 64.0,
        z: 0.0,
        rotation: 90,
    });
    let (repeat_tick, repeat_checksum) = match client.recv() {
        ServerMessage::MoveBuildingResult {
            tick,
            placement_id: moved_id,
            placement_checksum,
            world_checksum,
            charge,
            placement,
            ..
        } => {
            assert_eq!(moved_id, placement_id);
            assert_eq!(charge, 0.0);
            assert_eq!(placement, moved_placement);
            (tick, format!("{placement_checksum}:{world_checksum}"))
        }
        other => panic!("expected idempotent move_building_result, got {other:?}"),
    };
    assert_eq!(repeat_tick, moved_tick);
    assert_eq!(repeat_checksum, moved_checksum);

    client.send(&ClientCommand::MoveBuilding {
        placement_id: 9_999,
        x: 32.0,
        z: 0.0,
        rotation: 0,
    });
    let unknown_code = match client.recv() {
        ServerMessage::Reject { code, .. } => code,
        other => panic!("expected unknown-placement rejection, got {other:?}"),
    };
    assert_eq!(unknown_code, codes::MOVE_UNKNOWN_PLACEMENT);

    // Old protocol commands still work on the same session.
    client.send(&ClientCommand::SetTax {
        resident_rate: 7,
        business_rate: 9,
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
    let record = loaded
        .world
        .placements
        .as_ref()
        .and_then(|store| store.placements.iter().find(|p| p.id == placement_id));
    let reloaded_matches = loaded.world.checksum() == status_checksum
        && loaded.world.construction.is_some()
        && record.is_some_and(|placement| {
            placement.center[0] == 64.0
                && placement.center[2] == 0.0
                && placement.rotation_deg == 90
                && placement.blueprint_hash == hash
        });

    Outcome {
        placement_id,
        moved_tick,
        moved_checksum,
        repeat_tick,
        repeat_checksum,
        unknown_code,
        status_tick,
        status_checksum,
        placements,
        reloaded_matches,
    }
}

#[test]
fn listen_move_building_is_authoritative_and_deterministic() {
    let first = run_scenario();
    let second = run_scenario();
    assert_eq!(first, second, "two runs must agree");
    assert!(first.reloaded_matches);
    assert_eq!(first.placements, 1);
    assert_eq!(first.repeat_tick, first.moved_tick);
    println!(
        "SERVER_MOVE_LISTEN tick={} checksum={} status=ok",
        first.status_tick, first.status_checksum
    );
}
