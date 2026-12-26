//! Deterministic end-to-end smoke for the authoritative batch building move
//! command (`move_buildings`).
//!
//! The smoke builds one tiny `.tsbp` fixture in a temporary content-addressed
//! library, configures a denying district policy, and drives one
//! [`crate::world::ServerWorld`] through the documented batch-move outcomes:
//! accepted mixed batch (changed + no-op entries), exact idempotent repeat,
//! cross-move collision rollback, duplicate/limit/empty/validation refusals,
//! incomplete construction gate with no-op success, live lock, policy, role,
//! read-only freeze, zero charge, and save/reload. It uses no network, no wall
//! clock, and no fixed absolute paths.

use core_city::construction::ConstructionPhase;
use core_city::policy::{DistrictPolicyRequest, DistrictPolicyStore};

use crate::placement::{write_placement_fixture, PLACEMENT_SMOKE_SEED};
use crate::protocol::{codes, ClientCommand, MoveBuildingRequest, ServerMessage, PROTOCOL_VERSION};
use crate::world::{BlueprintLock, ClientRole, ServerWorld};

/// Outcome of [`run_batch_move_smoke`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BatchMoveSmokeReport {
    /// Five completed/open fixture placements were stored.
    pub placed: bool,
    /// A mixed batch of two moves and one exact no-op was accepted with one tick.
    pub mixed: bool,
    /// A colliding cross-move batch rolled back with no state change.
    pub rollback: bool,
    /// A duplicate placement id in one batch was refused.
    pub duplicate: bool,
    /// A batch above the 64-entry cap was refused.
    pub limit: bool,
    /// An empty batch was refused.
    pub empty: bool,
    /// An open construction site refused a changed move while exact no-op passed.
    pub incomplete: bool,
    /// Another player's live blueprint lock refused the batch.
    pub lock: bool,
    /// Destination district policy refused the batch.
    pub policy: bool,
    /// Content-read-only freeze refused the batch.
    pub readonly: bool,
    /// A Viewer role refused the batch.
    pub unauthorized: bool,
    /// Repeating the accepted batch was an all-no-op success with same tick/checksums.
    pub idempotent: bool,
    /// The moved state saved without leaking the library path.
    pub save: bool,
    /// The save reloaded to the same state and checksum.
    pub reload: bool,
    /// Final world checksum after reload.
    pub checksum: String,
}

struct TempDir(std::path::PathBuf);

impl TempDir {
    fn new(label: &str) -> Result<Self, String> {
        static COUNTER: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
        let unique = COUNTER.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "townsmith-server-batch-move-{label}-{}-{unique}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&path);
        std::fs::create_dir_all(&path).map_err(|error| error.to_string())?;
        Ok(Self(path))
    }

    fn path(&self) -> &std::path::Path {
        &self.0
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn hello() -> ClientCommand {
    ClientCommand::Hello {
        protocol_version: PROTOCOL_VERSION,
        content_hash: "0123456789abcdef".repeat(4),
        player_name: "mayor".to_string(),
    }
}

fn place(hash: &str, center: [f64; 2]) -> ClientCommand {
    ClientCommand::PlaceBlueprint {
        blueprint_hash: hash.to_string(),
        x: center[0],
        z: center[1],
        rotation: 0,
    }
}

fn batch_request(id: u64, x: f64, z: f64, rotation: i32) -> MoveBuildingRequest {
    MoveBuildingRequest {
        placement_id: id,
        x,
        z,
        rotation,
    }
}

fn batch(moves: Vec<MoveBuildingRequest>) -> ClientCommand {
    ClientCommand::MoveBuildings { moves }
}

fn rejection_code(message: &ServerMessage) -> Option<&str> {
    match message {
        ServerMessage::Reject { code, .. } => Some(code.as_str()),
        _ => None,
    }
}

fn placement_result_id(message: &ServerMessage) -> Option<u64> {
    match message {
        ServerMessage::PlaceBlueprintResult { placement_id, .. } => Some(*placement_id),
        _ => None,
    }
}

fn batch_state(world: &ServerWorld) -> (String, u64, i64, u64, usize) {
    (
        world.checksum(),
        world.tick,
        world.balance_units(),
        world
            .placements
            .as_ref()
            .map_or(0, core_city::placement::PlacementStore::checksum),
        world
            .construction
            .as_ref()
            .map_or(0, core_city::construction::ConstructionStore::site_count),
    )
}

fn batch_smoke_policies() -> Result<DistrictPolicyStore, String> {
    let mut store = DistrictPolicyStore::new(PLACEMENT_SMOKE_SEED);
    store
        .create(&DistrictPolicyRequest {
            name: "No Batch Move".to_string(),
            center: [512.0, 0.0],
            radius_m: 64.0,
            tax_multiplier: 1.0,
            service_funding: 1.0,
            construction_allowed: false,
            blueprint_allowlist: std::collections::BTreeSet::new(),
        })
        .map_err(|error| format!("create deny policy: {error}"))?;
    Ok(store)
}

/// Run the deterministic authoritative batch building move smoke.
///
/// # Errors
///
/// Returns a human-readable failure for the first broken expectation or
/// filesystem error. Every temporary directory is removed on the way out.
pub fn run_batch_move_smoke() -> Result<BatchMoveSmokeReport, String> {
    let library_dir = TempDir::new("library")?;
    let save_dir = TempDir::new("save")?;
    let hash = write_placement_fixture(library_dir.path())?;

    let mut world = ServerWorld::with_role(PLACEMENT_SMOKE_SEED, ClientRole::Mayor);
    world
        .set_blueprint_library(library_dir.path().to_path_buf())
        .map_err(|error| format!("configure library: {error}"))?;
    world
        .set_policy_registry(batch_smoke_policies()?)
        .map_err(|error| format!("configure policies: {error}"))?;
    match world.apply(&hello()) {
        ServerMessage::Welcome { .. } => {}
        other => return Err(format!("hello was rejected: {other:?}")),
    }

    let mut ids = Vec::new();
    for x in [0.0, 16.0, 32.0, 48.0, 64.0] {
        let message = world.apply(&place(&hash, [x, 0.0]));
        let Some(id) = placement_result_id(&message) else {
            return Err(format!("fixture placement was rejected: {message:?}"));
        };
        ids.push(id);
    }
    let [id1, id2, id3, id4, id5] = [ids[0], ids[1], ids[2], ids[3], ids[4]];
    let placed = world
        .placements
        .as_ref()
        .is_some_and(|store| store.placements.len() == 5)
        && world
            .construction
            .as_ref()
            .is_some_and(|store| store.site_count() == 5);
    if !placed {
        return Err("the five smoke placements were not stored".to_string());
    }
    for id in [id1, id2, id3, id5] {
        let site = world
            .construction
            .as_mut()
            .and_then(|store| store.site_mut(id))
            .ok_or_else(|| format!("fixture placement {id} has no construction site"))?;
        site.phase = ConstructionPhase::Complete;
        site.phase_progress = 1.0;
        site.crew_required = 0;
        site.crew_assigned = 0;
        site.completed_at_s = Some(0.0);
    }
    {
        let store = world.placements.as_mut().expect("placements");
        let record = store
            .placements
            .iter_mut()
            .find(|placement| placement.id == id1)
            .expect("first record");
        record.condition = 0.6;
        record.condition_at_s = Some(120.0);
        record.upgrade_tier = 1;
    }

    let sites_before = world.construction.clone();
    let balance_before = world.economy.balance;
    let tick_before = world.tick;
    let audit_before = world.audit_len();
    let batch_moves = vec![
        batch_request(id1, 0.0, 64.0, 90),
        batch_request(id2, 16.0, 64.0, 0),
        batch_request(id5, 64.0, 0.0, 0),
    ];
    let command = batch(batch_moves.clone());
    let mixed_message = world.apply(&command);
    let mixed = match &mixed_message {
        ServerMessage::MoveBuildingsResult {
            tick,
            changed,
            placement_checksum,
            world_checksum,
            charge,
            moves,
        } => {
            *tick == tick_before + 1
                && *changed
                && *charge == 0.0
                && moves.len() == 3
                && moves.iter().map(|entry| entry.changed).collect::<Vec<_>>()
                    == vec![true, true, false]
                && moves[0].placement.center[0] == 0.0
                && moves[0].placement.center[2] == 64.0
                && moves[0].placement.rotation_deg == 90
                && moves[1].placement.center[0] == 16.0
                && moves[1].placement.center[2] == 64.0
                && moves[1].placement.rotation_deg == 0
                && moves[2].placement_id == id5
                && moves[2].placement.center[0] == 64.0
                && moves[2].placement.center[2] == 0.0
                && *placement_checksum
                    == format!(
                        "{:016x}",
                        world
                            .placements
                            .as_ref()
                            .map_or(0, core_city::placement::PlacementStore::checksum)
                    )
                && *world_checksum == world.checksum()
                && world.economy.balance == balance_before
                && world.construction == sites_before
                && world.placement_edits.is_empty()
                && world.audit_len() == audit_before + 1
                && world
                    .audit_state()
                    .last()
                    .is_some_and(|entry| entry.tag == "move_buildings" && entry.code == "ok")
                && world
                    .placements
                    .as_ref()
                    .and_then(|store| store.placements.iter().find(|p| p.id == id1))
                    .is_some_and(|record| {
                        record.condition == 0.6 && record.condition_at_s == Some(120.0)
                    })
        }
        _ => false,
    };
    if !mixed {
        return Err(format!(
            "mixed batch move failed invariants: {mixed_message:?}"
        ));
    }
    let tick_after_mixed = world.tick;
    let checksum_after_mixed = world.checksum();
    let placement_checksum_after_mixed = world
        .placements
        .as_ref()
        .map(core_city::placement::PlacementStore::checksum)
        .unwrap_or(0);

    // Repeating the same batch is an all-no-op success: same tick/checksums.
    let noop_message = world.apply(&command);
    let idempotent = match &noop_message {
        ServerMessage::MoveBuildingsResult {
            tick,
            changed,
            placement_checksum,
            world_checksum,
            charge,
            moves,
        } => {
            !*changed
                && *tick == tick_after_mixed
                && *charge == 0.0
                && *placement_checksum == format!("{placement_checksum_after_mixed:016x}")
                && *world_checksum == checksum_after_mixed
                && world.tick == tick_after_mixed
                && world.checksum() == checksum_after_mixed
                && moves.len() == 3
                && moves.iter().all(|entry| !entry.changed)
        }
        _ => false,
    };
    if !idempotent {
        return Err(format!("batch repeat was not idempotent: {noop_message:?}"));
    }

    let state = batch_state(&world);
    let collision = world.apply(&batch(vec![
        batch_request(id1, 0.0, 128.0, 0),
        batch_request(id2, 0.0, 128.0, 0),
    ]));
    let rollback = rejection_code(&collision) == Some(codes::PLACEMENT_OVERLAP)
        && batch_state(&world) == state
        && world
            .placements
            .as_ref()
            .and_then(|store| store.placements.iter().find(|p| p.id == id1))
            .is_some_and(|record| record.center[0] == 0.0 && record.center[2] == 64.0)
        && world
            .placements
            .as_ref()
            .and_then(|store| store.placements.iter().find(|p| p.id == id2))
            .is_some_and(|record| record.center[0] == 16.0 && record.center[2] == 64.0);
    if !rollback {
        return Err(format!(
            "cross-move collision did not roll back: {collision:?}"
        ));
    }

    let duplicate = world.apply(&batch(vec![
        batch_request(id1, 0.0, 128.0, 0),
        batch_request(id1, 0.0, 144.0, 0),
    ]));
    let duplicate = rejection_code(&duplicate) == Some(codes::MOVE_BATCH_DUPLICATE_PLACEMENT)
        && batch_state(&world) == state;
    if !duplicate {
        return Err("duplicate placement id did not reject atomically".to_string());
    }

    let too_many: Vec<MoveBuildingRequest> = (1..=65u64)
        .map(|id| batch_request(id, id as f64 * 16.0, 0.0, 0))
        .collect();
    let limit_message = world.apply(&batch(too_many));
    let limit = rejection_code(&limit_message) == Some(codes::MOVE_BATCH_TOO_LARGE)
        && batch_state(&world) == state;
    if !limit {
        return Err(format!("batch cap refusal failed: {limit_message:?}"));
    }

    let empty_message = world.apply(&batch(Vec::new()));
    let empty = rejection_code(&empty_message) == Some(codes::MOVE_BATCH_EMPTY)
        && batch_state(&world) == state;
    if !empty {
        return Err(format!("empty batch refusal failed: {empty_message:?}"));
    }

    let incomplete_message = world.apply(&batch(vec![
        batch_request(id1, 0.0, 128.0, 0),
        batch_request(id4, 48.0, 64.0, 0),
    ]));
    let incomplete_rejected = rejection_code(&incomplete_message)
        == Some(codes::MOVE_NOT_COMPLETED)
        && batch_state(&world) == state;
    let incomplete_noop = world.apply(&batch(vec![batch_request(id4, 48.0, 0.0, 0)]));
    let incomplete_noop_ok = match &incomplete_noop {
        ServerMessage::MoveBuildingsResult {
            tick,
            changed,
            charge,
            moves,
            ..
        } => {
            !*changed
                && *tick == state.1
                && *charge == 0.0
                && moves.len() == 1
                && !moves[0].changed
                && batch_state(&world) == state
        }
        _ => false,
    };
    let incomplete = incomplete_rejected && incomplete_noop_ok;
    if !incomplete {
        return Err(format!(
            "incomplete gate failed: move={incomplete_message:?} noop={incomplete_noop:?}"
        ));
    }

    world.blueprint_locks.insert(
        hash.clone(),
        BlueprintLock {
            hash: hash.clone(),
            player_id: 9_999,
            player: "other".to_string(),
            tick: world.tick,
            expires_tick: world.tick + 1_000,
        },
    );
    let lock_message = world.apply(&batch(vec![
        batch_request(id1, 0.0, 128.0, 0),
        batch_request(id3, 32.0, 128.0, 0),
    ]));
    world.blueprint_locks.clear();
    let lock = rejection_code(&lock_message) == Some(codes::BLUEPRINT_LOCKED)
        && batch_state(&world) == state;
    if !lock {
        return Err(format!("live lock refusal failed: {lock_message:?}"));
    }

    let policy_message = world.apply(&batch(vec![batch_request(id1, 512.0, 0.0, 0)]));
    let policy = rejection_code(&policy_message) == Some(codes::PLACEMENT_POLICY_DENIED)
        && batch_state(&world) == state;
    if !policy {
        return Err(format!("policy refusal failed: {policy_message:?}"));
    }

    world.set_content_read_only(true);
    let readonly_message = world.apply(&batch(vec![batch_request(id1, 0.0, 128.0, 0)]));
    world.set_content_read_only(false);
    let readonly = rejection_code(&readonly_message) == Some(codes::CONTENT_READ_ONLY)
        && batch_state(&world) == state;
    if !readonly {
        return Err(format!("read-only refusal failed: {readonly_message:?}"));
    }

    world.set_role(ClientRole::Viewer);
    let denied_message = world.apply(&batch(vec![batch_request(id1, 0.0, 128.0, 0)]));
    world.set_role(ClientRole::Mayor);
    let unauthorized = rejection_code(&denied_message) == Some(crate::world::codes::FORBIDDEN)
        && batch_state(&world) == state;
    if !unauthorized {
        return Err(format!("role refusal failed: {denied_message:?}"));
    }

    let save_path = save_dir.path().join("world.json");
    world
        .save_to(&save_path)
        .map_err(|error| format!("save: {error}"))?;
    let save_json =
        std::fs::read_to_string(&save_path).map_err(|error| format!("read save: {error}"))?;
    let library_root = library_dir.path().to_string_lossy().to_string();
    let save = save_path.is_file()
        && !save_json.contains(&library_root)
        && world.to_save().placements.as_ref().is_some_and(|store| {
            store.placements.len() == 5
                && store.placements.iter().any(|placement| {
                    placement.id == id1
                        && placement.center[0] == 0.0
                        && placement.center[2] == 64.0
                        && placement.rotation_deg == 90
                        && placement.condition == 0.6
                        && placement.condition_at_s == Some(120.0)
                })
        });
    if !save {
        return Err("the save did not carry the batch-moved placements".to_string());
    }

    let loaded = ServerWorld::load_from(&save_path).map_err(|error| format!("load: {error}"))?;
    let mut loaded_world = loaded.world;
    let reload = loaded_world.checksum() == world.checksum()
        && loaded_world.placements == world.placements
        && loaded_world.construction == world.construction
        && loaded_world.economy == world.economy
        && loaded_world
            .placements
            .as_ref()
            .and_then(|store| store.placements.iter().find(|p| p.id == id1))
            .is_some_and(|record| {
                record.center[0] == 0.0
                    && record.center[2] == 64.0
                    && record.rotation_deg == 90
                    && record.condition == 0.6
                    && record.condition_at_s == Some(120.0)
                    && record.upgrade_tier == 1
            });
    if !reload {
        return Err("the reloaded world does not match the batch-moved save".to_string());
    }
    match loaded_world.apply(&hello()) {
        ServerMessage::Welcome { .. } => {}
        other => return Err(format!("hello after load was rejected: {other:?}")),
    }
    let loaded_checksum = loaded_world.checksum();
    let loaded_tick = loaded_world.tick;
    let post_load = loaded_world.apply(&batch(batch_moves));
    let post_load_ok = matches!(
        post_load,
        ServerMessage::MoveBuildingsResult { changed: false, .. }
    ) && loaded_world.checksum() == loaded_checksum
        && loaded_world.tick == loaded_tick;
    if !post_load_ok {
        return Err(format!(
            "post-load idempotent batch failed without a library: {post_load:?}"
        ));
    }

    Ok(BatchMoveSmokeReport {
        placed,
        mixed,
        rollback,
        duplicate,
        limit,
        empty,
        incomplete,
        lock,
        policy,
        readonly,
        unauthorized,
        idempotent,
        save,
        reload,
        checksum: loaded_world.checksum(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn batch_move_smoke_is_deterministic() {
        let first = run_batch_move_smoke().expect("first smoke");
        assert!(
            first.placed
                && first.mixed
                && first.rollback
                && first.duplicate
                && first.limit
                && first.empty
                && first.incomplete
                && first.lock
                && first.policy
                && first.readonly
                && first.unauthorized
                && first.idempotent
                && first.save
                && first.reload
        );
        assert_eq!(first.checksum.len(), 16);
        assert!(first.checksum.bytes().all(|byte| byte.is_ascii_hexdigit()));
        let second = run_batch_move_smoke().expect("second smoke");
        assert_eq!(first, second);
    }
}
