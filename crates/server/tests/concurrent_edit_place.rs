//! Two-client edit-while-place scenario (D-038).
//!
//! Runs the production [`run_listen`] loop on an ephemeral loopback port and
//! drives two real v1 clients (`alice`, `bravo`) through one deterministic
//! session, then repeats the whole run and compares the outcome:
//!
//! 1. `alice` locks package A, places it, and applies two voxel batches
//!    (revision `0 -> 1 -> 2`). `bravo` then reads the same placement through
//!    `interest_view` (`placement_revision == 2`) and through
//!    `placement_edits` (both deltas present).
//! 2. `alice` places package B (a second, distinct package hash) and the two
//!    clients interleave batches on their own placements. Each placement's
//!    revision advances independently (`A: 2 -> 4`, `B: 0 -> 2`).
//! 3. Two more placements of package A prove the advisory lock is keyed by
//!    package hash: while `alice` holds A's lock, `bravo`'s edit of the other
//!    A instance rejects with `blueprint.edit_locked` and moves nothing. After
//!    `alice` releases and `bravo` locks the same hash, `bravo`'s edit at the
//!    current revision succeeds.
//! 4. A never-placed `placement_id` rejects with `blueprint.edit_unknown`.
//! 5. A one-behind `expected_revision` rejects with
//!    `blueprint.revision_stale`.
//!
//! Every rejected command is bracketed by two `server_status` reads that must
//! report the same world checksum. The two identical runs must agree on the
//! final tick, checksum, revisions, and delta counts.
//!
//! # Role note
//!
//! [`run_listen`] assigns one process-wide role to every session and exposes
//! no per-session role hook, so both clients run as **Mayor**. That is also
//! what makes the lock checks observable: the `Admin` role bypasses the
//! advisory-lock gate in the executor.
//!
//! # Deliberate gaps (v1)
//!
//! There is no server demolish/remove-placement command yet, so the
//! remove-then-edit cleanup path is out of scope; the unknown-id case covers
//! the same reject-without-mutation branch instead.
//!
//! Everything is response-driven: no sleeps, no wall-clock assertions.

use std::fs;
use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::thread;

use core_blueprint::{save_tsbp_with_hash, BlueprintLibrary, BlueprintMetadata};
use core_voxel::volume::{VolumeConfig, VolumePos, VoxelVolume};

use townsmith_server::listen::{run_listen, ListenConfig};
use townsmith_server::placement::{write_placement_fixture, PLACEMENT_SMOKE_SEED};
use townsmith_server::protocol::{
    codes, read_json_frame, write_json_frame, ClientCommand, PlacementEditOp, ServerMessage,
    PROTOCOL_VERSION, SESSION_IO_TIMEOUT,
};
use townsmith_server::world::{ClientRole, ServerWorld};

const CONTENT_HASH: &str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

/// Placement centres, all inside the single interest circle.
const CENTER_A: [f64; 2] = [256.0, 0.0];
const CENTER_B: [f64; 2] = [256.0, 16.0];
const CENTER_A2: [f64; 2] = [256.0, 32.0];
const CENTER_A3: [f64; 2] = [256.0, 48.0];
const VIEW_CENTER: [f64; 2] = [256.0, 24.0];
const VIEW_RADIUS_M: f64 = 64.0;

/// Never issued by `place_blueprint` in this scenario.
const UNKNOWN_PLACEMENT_ID: u64 = 9_999;

static NEXT_DIR: AtomicU64 = AtomicU64::new(0);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-concurrent-edit-{label}-{}-{}",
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

/// Write a second, distinct package (different id, name, and volume) so its
/// content hash differs from [`write_placement_fixture`]'s.
fn write_second_fixture(root: &Path) -> String {
    let mut volume =
        VoxelVolume::new(VolumeConfig::new(2, 1, 2).expect("volume config")).expect("volume");
    volume
        .fill_box(VolumePos::new(0, 0, 0), VolumePos::new(4, 1, 4), 1)
        .expect("fill");

    let mut metadata = BlueprintMetadata::new("local:client_smoke_annex", "Client Smoke Annex");
    metadata.stats.resident_capacity = 2;
    metadata.stats.job_slots = 1;
    metadata.stats.material_cost = 1_000.0;
    metadata.structure = None;
    let blueprint = core_blueprint::Blueprint::new(metadata, volume);

    let package = root.join("client_smoke_annex.tsbp");
    let hash = save_tsbp_with_hash(&package, &blueprint).expect("save package");
    let library = BlueprintLibrary::new(root).expect("open library");
    library.insert_file(&package).expect("insert package");
    hash
}

struct Client {
    stream: TcpStream,
    name: String,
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
        let mut client = Self {
            stream,
            name: name.to_string(),
        };
        client.send(&ClientCommand::Hello {
            protocol_version: PROTOCOL_VERSION,
            content_hash: CONTENT_HASH.to_string(),
            player_name: name.to_string(),
        });
        match client.recv_skip_chat() {
            ServerMessage::Welcome { resumed, .. } => {
                assert!(!resumed, "{name} hello must not be a resume");
            }
            other => panic!("{name} expected welcome, got {other:?}"),
        }
        client
    }

    fn send(&mut self, command: &ClientCommand) {
        write_json_frame(&mut self.stream, command).expect("write command");
    }

    fn recv_skip_chat(&mut self) -> ServerMessage {
        loop {
            let message =
                read_json_frame::<_, ServerMessage>(&mut self.stream).expect("read frame");
            if !matches!(message, ServerMessage::ChatSent { .. }) {
                return message;
            }
        }
    }

    fn disconnect(&mut self) {
        self.send(&ClientCommand::Disconnect);
        assert!(
            matches!(self.recv_skip_chat(), ServerMessage::Goodbye),
            "{} expected goodbye",
            self.name
        );
    }
}

fn lock(client: &mut Client, hash: &str) {
    client.send(&ClientCommand::BlueprintLock {
        hash: hash.to_string(),
    });
    match client.recv_skip_chat() {
        ServerMessage::BlueprintLockResult { lock, .. } => assert_eq!(lock.hash, hash),
        other => panic!("expected blueprint_lock_result, got {other:?}"),
    }
}

fn unlock(client: &mut Client, hash: &str) {
    client.send(&ClientCommand::BlueprintUnlock {
        hash: hash.to_string(),
    });
    match client.recv_skip_chat() {
        ServerMessage::BlueprintUnlockResult { hash: released, .. } => {
            assert_eq!(released, hash);
        }
        other => panic!("expected blueprint_unlock_result, got {other:?}"),
    }
}

/// Place a package and return the new placement id.
fn place(client: &mut Client, hash: &str, center: [f64; 2]) -> u64 {
    client.send(&ClientCommand::PlaceBlueprint {
        blueprint_hash: hash.to_string(),
        x: center[0],
        z: center[1],
        rotation: 0,
    });
    match client.recv_skip_chat() {
        ServerMessage::PlaceBlueprintResult {
            placement_id,
            blueprint_hash,
            ..
        } => {
            assert_eq!(blueprint_hash, hash);
            placement_id
        }
        other => panic!("expected place_blueprint_result, got {other:?}"),
    }
}

fn edit(
    client: &mut Client,
    placement_id: u64,
    expected_revision: u32,
    ops: &[([u16; 3], u16)],
) -> ServerMessage {
    let edits = ops
        .iter()
        .map(|(pos, material)| PlacementEditOp {
            pos: *pos,
            material: *material,
        })
        .collect();
    client.send(&ClientCommand::EditPlacementVoxels {
        placement_id,
        expected_revision,
        edits,
    });
    client.recv_skip_chat()
}

/// Apply one batch and assert the accepted revision.
fn apply(client: &mut Client, placement_id: u64, expected: u32, op: ([u16; 3], u16)) -> u32 {
    match edit(client, placement_id, expected, &[op]) {
        ServerMessage::PlacementEditsApplied { revision, .. } => {
            assert_eq!(revision, expected + 1);
            revision
        }
        other => panic!(
            "{} expected placement_edits_applied, got {other:?}",
            client.name
        ),
    }
}

fn reject_code(message: ServerMessage) -> String {
    match message {
        ServerMessage::Reject { code, .. } => code,
        other => panic!("expected rejection, got {other:?}"),
    }
}

fn status(client: &mut Client) -> (u64, String, u32) {
    client.send(&ClientCommand::ServerStatus);
    match client.recv_skip_chat() {
        ServerMessage::ServerStatus {
            tick,
            checksum,
            placements,
            ..
        } => (tick, checksum, placements),
        other => panic!("expected server_status, got {other:?}"),
    }
}

/// Read the interest view and return the reported edit revision of one
/// placement-backed building (`None` when the id is not in the viewport).
fn interest_revision(client: &mut Client, building_id: u64) -> Option<u32> {
    client.send(&ClientCommand::SetInterest {
        center_x: VIEW_CENTER[0],
        center_z: VIEW_CENTER[1],
        radius_m: VIEW_RADIUS_M,
    });
    match client.recv_skip_chat() {
        ServerMessage::Snapshot { .. } => {}
        other => panic!("expected snapshot, got {other:?}"),
    }
    match client.recv_skip_chat() {
        ServerMessage::InterestView { buildings, .. } => buildings
            .into_iter()
            .find(|building| building.id == building_id)
            .map(|building| building.placement_revision),
        other => panic!("expected interest_view, got {other:?}"),
    }
}

fn page(client: &mut Client, placement_id: u64) -> (u32, Vec<(u32, [u16; 3], u16)>) {
    client.send(&ClientCommand::PlacementEdits {
        placement_id,
        after_revision: 0,
    });
    match client.recv_skip_chat() {
        ServerMessage::PlacementEdits {
            revision, edits, ..
        } => (
            revision,
            edits
                .into_iter()
                .map(|edit| (edit.revision, edit.pos, edit.material))
                .collect(),
        ),
        other => panic!("expected placement_edits, got {other:?}"),
    }
}

/// Key observations of one full two-client run; identical runs must produce an
/// identical value.
#[derive(Debug, PartialEq, Eq)]
struct Outcome {
    final_tick: u64,
    final_checksum: String,
    revision_a: u32,
    revision_b: u32,
    deltas_a: usize,
    deltas_b: usize,
    a3_revision: u32,
    placements: u32,
}

fn op(pos: [u16; 3], material: u16) -> ([u16; 3], u16) {
    (pos, material)
}

fn run_scenario() -> Outcome {
    let library = TempDir::new("library");
    let hash_a = write_placement_fixture(library.path()).expect("write first fixture");
    let hash_b = write_second_fixture(library.path());
    assert_ne!(hash_a, hash_b, "the two fixtures must have distinct hashes");

    let mut world = ServerWorld::with_role(PLACEMENT_SMOKE_SEED, ClientRole::Mayor);
    world
        .set_blueprint_library(library.path().to_path_buf())
        .expect("configure library");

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

    let mut alice = Client::hello(address, "alice");
    let mut bravo = Client::hello(address, "bravo");

    // 1. One placement, two batches; the peer reads both surfaces.
    lock(&mut alice, &hash_a);
    let placement_a = place(&mut alice, &hash_a, CENTER_A);
    assert_eq!(apply(&mut alice, placement_a, 0, op([5, 5, 5], 2)), 1);
    assert_eq!(apply(&mut alice, placement_a, 1, op([6, 6, 6], 3)), 2);

    assert_eq!(
        interest_revision(&mut bravo, placement_a),
        Some(2),
        "interest_view must report the accepted edit revision"
    );
    let (page_revision, deltas) = page(&mut bravo, placement_a);
    assert_eq!(page_revision, 2);
    assert_eq!(
        deltas,
        vec![(1, [5, 5, 5], 2), (2, [6, 6, 6], 3)],
        "placement_edits must carry both deltas in revision order"
    );

    // 2. A second package, then interleaved edits advance independently.
    let placement_b = place(&mut alice, &hash_b, CENTER_B);
    assert_ne!(placement_a, placement_b);
    lock(&mut bravo, &hash_b);

    assert_eq!(apply(&mut alice, placement_a, 2, op([7, 7, 7], 4)), 3);
    assert_eq!(apply(&mut bravo, placement_b, 0, op([8, 8, 8], 5)), 1);
    assert_eq!(apply(&mut alice, placement_a, 3, op([9, 9, 9], 6)), 4);
    assert_eq!(apply(&mut bravo, placement_b, 1, op([10, 10, 10], 7)), 2);

    assert_eq!(interest_revision(&mut bravo, placement_a), Some(4));
    assert_eq!(interest_revision(&mut bravo, placement_b), Some(2));

    // 3. The lock is keyed by package hash: two more instances of package A.
    let placement_a2 = place(&mut alice, &hash_a, CENTER_A2);
    let placement_a3 = place(&mut alice, &hash_a, CENTER_A3);
    assert_ne!(placement_a3, placement_a2);

    let (_, checksum_before, _) = status(&mut bravo);
    let code = reject_code(edit(&mut bravo, placement_a3, 0, &[op([11, 11, 11], 8)]));
    assert_eq!(code, codes::BLUEPRINT_EDIT_LOCKED);
    let (_, checksum_after, _) = status(&mut bravo);
    assert_eq!(
        checksum_before, checksum_after,
        "a lock-rejected edit must not change the world checksum"
    );

    unlock(&mut alice, &hash_a);
    lock(&mut bravo, &hash_a);
    assert_eq!(apply(&mut bravo, placement_a3, 0, op([11, 11, 11], 8)), 1);

    // 4. Unknown placement id: stable rejection, no mutation.
    let (_, checksum_before, _) = status(&mut alice);
    let code = reject_code(edit(
        &mut alice,
        UNKNOWN_PLACEMENT_ID,
        0,
        &[op([1, 1, 1], 2)],
    ));
    assert_eq!(code, codes::BLUEPRINT_EDIT_UNKNOWN);
    let (_, checksum_after, _) = status(&mut alice);
    assert_eq!(
        checksum_before, checksum_after,
        "an unknown-placement edit must not change the world checksum"
    );

    // 5. Stale revision: one behind the current revision of A3.
    let (current_a3, _) = page(&mut bravo, placement_a3);
    assert_eq!(current_a3, 1);
    let (_, checksum_before, _) = status(&mut bravo);
    let code = reject_code(edit(
        &mut bravo,
        placement_a3,
        current_a3 - 1,
        &[op([12, 12, 12], 9)],
    ));
    assert_eq!(code, codes::BLUEPRINT_REVISION_STALE);
    let (_, checksum_after, _) = status(&mut bravo);
    assert_eq!(
        checksum_before, checksum_after,
        "a stale-revision edit must not change the world checksum"
    );
    let (still_a3, _) = page(&mut bravo, placement_a3);
    assert_eq!(still_a3, current_a3, "a stale batch must apply nothing");

    let (revision_a, deltas_a) = page(&mut alice, placement_a);
    let (revision_b, deltas_b) = page(&mut alice, placement_b);
    assert_eq!((revision_a, revision_b), (4, 2));
    assert_eq!((deltas_a.len(), deltas_b.len()), (4, 2));

    let (final_tick, final_checksum, placements) = status(&mut alice);
    assert_eq!(placements, 4, "four placements must exist");

    bravo.disconnect();
    alice.disconnect();

    let report = server
        .join()
        .expect("listen thread panicked")
        .expect("listen returned an error");
    assert_eq!(report.sessions, 2);
    assert_eq!(report.tick, final_tick, "final report tick diverged");
    assert_eq!(
        report.checksum, final_checksum,
        "final report checksum diverged"
    );

    Outcome {
        final_tick,
        final_checksum,
        revision_a,
        revision_b,
        deltas_a: deltas_a.len(),
        deltas_b: deltas_b.len(),
        a3_revision: current_a3,
        placements,
    }
}

#[test]
fn two_clients_edit_while_place_with_independent_revisions_and_locks() {
    let first = run_scenario();
    let second = run_scenario();
    assert_eq!(
        first, second,
        "two identical runs must produce the same authoritative outcome"
    );
    assert_eq!(first.revision_a, 4);
    assert_eq!(first.revision_b, 2);
    assert_eq!(first.deltas_a, 4);
    assert_eq!(first.deltas_b, 2);
    assert_eq!(first.a3_revision, 1);
    assert_eq!(first.placements, 4);
    println!(
        "CONCURRENT_EDIT_PLACE tick={} checksum={}",
        first.final_tick, first.final_checksum
    );
}
