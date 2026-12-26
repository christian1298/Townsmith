//! Deterministic end-to-end smoke for the authoritative building move command.
//!
//! The smoke builds one tiny `.tsbp` fixture in a temporary content-addressed
//! library, configures a denying district policy, and drives one
//! [`crate::world::ServerWorld`] through every documented move outcome:
//! accepted relocation, idempotent repeat, overlap, policy denial, zero charge
//! with an empty treasury, unauthorized role, save, reload, and a library-free
//! post-load idempotent repeat.
//!
//! It uses no network, no wall clock, and no fixed absolute paths: both temp
//! directories live under [`std::env::temp_dir`] with a unique name and are
//! removed on drop.

use core_city::construction::ConstructionPhase;
use core_city::policy::{DistrictPolicyRequest, DistrictPolicyStore};

use crate::placement::{write_placement_fixture, PLACEMENT_SMOKE_SEED};
use crate::protocol::{ClientCommand, ServerMessage, PROTOCOL_VERSION};
use crate::world::{ClientRole, ServerWorld};

/// Outcome of [`run_move_smoke`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MoveSmokeReport {
    /// Both smoke placements were accepted.
    pub placed: bool,
    /// An open construction site refused a move with `MOVE_NOT_COMPLETED`
    /// while an exact no-op still succeeded, with no mutation.
    pub incomplete: bool,
    /// The completed-site move relocated only geometry and charged nothing.
    pub moved: bool,
    /// Moving onto another placement was rejected without mutation.
    pub overlap: bool,
    /// Moving into the denying policy was rejected without mutation.
    pub policy: bool,
    /// A near-empty treasury did not block or change the free move.
    pub funds: bool,
    /// A Viewer session was refused without mutation.
    pub unauthorized: bool,
    /// The moved state was saved without leaking a server path.
    pub save: bool,
    /// The save reloaded to the same moved state and checksum.
    pub reload: bool,
    /// Final world checksum after the reload.
    pub checksum: String,
}

/// Outcome of [`write_move_fixture`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MoveFixtureReport {
    /// Number of authoritative placements stored in the fixture save.
    pub placed: usize,
    /// Number of complete construction sites.
    pub completed: usize,
    /// Number of open (incomplete) construction sites.
    pub incomplete: usize,
    /// Deterministic placement-store checksum of the fixture save.
    pub placement_checksum: String,
    /// Deterministic world checksum of the fixture save.
    pub checksum: String,
}

/// Placement layout written by [`write_move_fixture`].
///
/// All four placements stay inside the default 96 m interest view and outside
/// the 16 m zero-view probe at `(32, 32)`. Placements 1–3 have complete
/// construction sites and placement 4 keeps its open site.
pub const MOVE_FIXTURE_PLACEMENTS: [(f64, f64, i32, bool); 4] = [
    (16.0, 16.0, 0, true),
    (16.0, 40.0, 90, true),
    (16.0, 56.0, 90, true),
    (16.0, 72.0, 0, false),
];

struct TempDir(std::path::PathBuf);

impl TempDir {
    fn new(label: &str) -> Result<Self, String> {
        static COUNTER: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
        let unique = COUNTER.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "townsmith-server-move-{label}-{}-{unique}",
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

fn move_to(placement_id: u64, x: f64, z: f64, rotation: i32) -> ClientCommand {
    ClientCommand::MoveBuilding {
        placement_id,
        x,
        z,
        rotation,
    }
}

fn rejection_code(message: &ServerMessage) -> Option<&str> {
    match message {
        ServerMessage::Reject { code, .. } => Some(code.as_str()),
        _ => None,
    }
}

fn placement_result(message: &ServerMessage) -> Option<u64> {
    match message {
        ServerMessage::PlaceBlueprintResult { placement_id, .. } => Some(*placement_id),
        _ => None,
    }
}

fn move_result(message: &ServerMessage) -> Option<(u64, u64, f64, String, String)> {
    match message {
        ServerMessage::MoveBuildingResult {
            tick,
            placement_id,
            placement_checksum,
            world_checksum,
            charge,
            placement,
            ..
        } => Some((
            *tick,
            *placement_id,
            *charge,
            format!("{placement_checksum}:{world_checksum}"),
            format!("{:?}", placement),
        )),
        _ => None,
    }
}

/// Write a deterministic dev-only save fixture with four placements: ids 1–3
/// have complete construction sites and id 4 keeps its open Survey site.
///
/// The fixture is built through the public authoritative placement commands in
/// a throwaway library and saved through the normal atomic save path. The
/// temporary library is removed before returning and no server-local path is
/// written into the save. `save_path` must be absolute. This is a development
/// smoke helper behind `--move-fixture`, not a production world generator.
///
/// # Errors
///
/// Returns a human-readable failure for a relative path, filesystem error, or
/// rejected placement/save.
pub fn write_move_fixture(save_path: &std::path::Path) -> Result<MoveFixtureReport, String> {
    if !save_path.is_absolute() {
        return Err(format!(
            "move fixture save path must be absolute, got `{}`",
            save_path.display()
        ));
    }
    if let Some(parent) = save_path.parent() {
        std::fs::create_dir_all(parent)
            .map_err(|error| format!("create fixture parent {}: {error}", parent.display()))?;
    }
    let library_dir = TempDir::new("fixture-library")?;
    let hash = write_placement_fixture(library_dir.path())?;

    let mut world = ServerWorld::with_role(PLACEMENT_SMOKE_SEED, ClientRole::Mayor);
    world
        .set_blueprint_library(library_dir.path().to_path_buf())
        .map_err(|error| format!("configure fixture library: {error}"))?;
    match world.apply(&hello()) {
        ServerMessage::Welcome { .. } => {}
        other => return Err(format!("fixture hello was rejected: {other:?}")),
    }
    let mut completed_ids = Vec::new();
    for (x, z, rotation, completed) in MOVE_FIXTURE_PLACEMENTS {
        let placed = world.apply(&ClientCommand::PlaceBlueprint {
            blueprint_hash: hash.clone(),
            x,
            z,
            rotation,
        });
        let Some(id) = placement_result(&placed) else {
            return Err(format!("fixture placement was rejected: {placed:?}"));
        };
        if completed {
            completed_ids.push(id);
        }
    }
    for id in completed_ids {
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
    world
        .save_to(save_path)
        .map_err(|error| format!("save fixture: {error}"))?;

    let sites = world.construction.as_ref();
    let completed = sites.map_or(0, |store| {
        store
            .sites
            .values()
            .filter(|site| site.is_complete())
            .count()
    });
    let incomplete = sites.map_or(0, |store| {
        store
            .sites
            .values()
            .filter(|site| !site.is_complete())
            .count()
    });
    Ok(MoveFixtureReport {
        placed: world
            .placements
            .as_ref()
            .map_or(0, |store| store.placements.len()),
        completed,
        incomplete,
        placement_checksum: format!(
            "{:016x}",
            world
                .placements
                .as_ref()
                .map_or(0, core_city::placement::PlacementStore::checksum)
        ),
        checksum: world.checksum(),
    })
}

fn move_smoke_policies() -> Result<DistrictPolicyStore, String> {
    let mut store = DistrictPolicyStore::new(PLACEMENT_SMOKE_SEED);
    store
        .create(&DistrictPolicyRequest {
            name: "No Move".to_string(),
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

/// Run the deterministic authoritative building move smoke.
///
/// # Errors
///
/// Returns a human-readable failure for the first broken expectation or
/// filesystem error. Every temporary directory is removed on the way out.
pub fn run_move_smoke() -> Result<MoveSmokeReport, String> {
    let library_dir = TempDir::new("library")?;
    let save_dir = TempDir::new("save")?;
    let hash = write_placement_fixture(library_dir.path())?;

    let mut world = ServerWorld::with_role(PLACEMENT_SMOKE_SEED, ClientRole::Mayor);
    world
        .set_blueprint_library(library_dir.path().to_path_buf())
        .map_err(|error| format!("configure library: {error}"))?;
    world
        .set_policy_registry(move_smoke_policies()?)
        .map_err(|error| format!("configure policies: {error}"))?;
    match world.apply(&hello()) {
        ServerMessage::Welcome { .. } => {}
        other => return Err(format!("hello was rejected: {other:?}")),
    }

    let first_message = world.apply(&place(&hash, [0.0, 0.0]));
    let Some(first_id) = placement_result(&first_message) else {
        return Err(format!("first placement was rejected: {first_message:?}"));
    };
    let second_message = world.apply(&place(&hash, [32.0, 0.0]));
    let Some(second_id) = placement_result(&second_message) else {
        return Err(format!("second placement was rejected: {second_message:?}"));
    };
    let placed = first_id != second_id
        && world
            .placements
            .as_ref()
            .is_some_and(|store| store.placements.len() == 2)
        && world
            .construction
            .as_ref()
            .is_some_and(|store| store.site_count() == 2);
    if !placed {
        return Err("the two smoke placements were not stored".to_string());
    }

    // Pin non-default state so the move proves the record fields survive.
    {
        let store = world.placements.as_mut().expect("placements");
        let record = store
            .placements
            .iter_mut()
            .find(|placement| placement.id == first_id)
            .expect("first record");
        record.condition = 0.6;
        record.condition_at_s = Some(120.0);
        record.upgrade_tier = 1;
    }
    // An open construction site refuses relocation with the stable code and no
    // mutation, while an exact no-op still succeeds on the same incomplete
    // record without advancing the tick.
    let incomplete_state = (
        world.checksum(),
        world.tick,
        world.economy.balance,
        world
            .placements
            .as_ref()
            .map(core_city::placement::PlacementStore::checksum),
    );
    let incomplete_message = world.apply(&move_to(first_id, 128.0, 0.0, 90));
    let incomplete_rejected = rejection_code(&incomplete_message)
        == Some(crate::protocol::codes::MOVE_NOT_COMPLETED)
        && (
            world.checksum(),
            world.tick,
            world.economy.balance,
            world
                .placements
                .as_ref()
                .map(core_city::placement::PlacementStore::checksum),
        ) == incomplete_state;
    let noop_message = world.apply(&move_to(first_id, 0.0, 0.0, 0));
    let noop_ok = match &noop_message {
        ServerMessage::MoveBuildingResult {
            tick,
            placement_id,
            charge,
            placement,
            ..
        } => {
            *tick == incomplete_state.1
                && *placement_id == first_id
                && *charge == 0.0
                && placement.center[0] == 0.0
                && placement.center[2] == 0.0
                && placement.rotation_deg == 0
        }
        _ => false,
    } && (
        world.checksum(),
        world.tick,
        world.economy.balance,
        world
            .placements
            .as_ref()
            .map(core_city::placement::PlacementStore::checksum),
    ) == incomplete_state;
    let incomplete = incomplete_rejected && noop_ok;
    if !incomplete {
        return Err(format!(
            "incomplete construction gate failed: move={incomplete_message:?} noop={noop_message:?}"
        ));
    }

    // Complete the first site so the accepted move below exercises the
    // completed-site path; the site must stay byte-for-byte untouched.
    {
        let site = world
            .construction
            .as_mut()
            .and_then(|store| store.site_mut(first_id))
            .expect("first construction site");
        site.phase = ConstructionPhase::Complete;
        site.phase_progress = 1.0;
        site.crew_required = 0;
        site.crew_assigned = 0;
        site.completed_at_s = Some(0.0);
    }

    let before_view = world
        .placements
        .as_ref()
        .and_then(|store| store.placements.iter().find(|p| p.id == first_id))
        .cloned()
        .expect("first view");
    let sites_before = world.construction.clone();
    let balance_before = world.economy.balance;
    let tick_before = world.tick;
    let checksum_before = world.checksum();
    let placement_checksum_before = world
        .placements
        .as_ref()
        .map(core_city::placement::PlacementStore::checksum)
        .unwrap_or(0);

    let moved_message = world.apply(&move_to(first_id, 128.0, 0.0, 90));
    let moved = match &moved_message {
        ServerMessage::MoveBuildingResult {
            tick,
            placement_id,
            blueprint_hash,
            placement_checksum,
            world_checksum,
            charge,
            placement,
        } => {
            *placement_id == first_id
                && *tick == tick_before + 1
                && *charge == 0.0
                && blueprint_hash == &hash
                && placement.id == first_id
                && placement.blueprint_hash == before_view.blueprint_hash
                && placement.blueprint_id == before_view.blueprint_id
                && placement.name == before_view.name
                && placement.center[0] == 128.0
                && placement.center[1] == before_view.center[1]
                && placement.center[2] == 0.0
                && placement.rotation_deg == 90
                && placement.footprint_m == [before_view.bounds_m[2], before_view.bounds_m[0]]
                && placement.bounds_m == before_view.bounds_m
                && placement.material_cost == before_view.material_cost
                && placement.resident_capacity == before_view.resident_capacity
                && placement.job_slots == before_view.job_slots
                && placement.solid_voxels == before_view.solid_voxels
                && *placement_checksum
                    == format!(
                        "{:016x}",
                        world
                            .placements
                            .as_ref()
                            .map(core_city::placement::PlacementStore::checksum)
                            .unwrap_or(0)
                    )
                && *world_checksum == world.checksum()
                && *placement_checksum != format!("{placement_checksum_before:016x}")
        }
        _ => false,
    };
    let moved = moved
        && world.economy.balance == balance_before
        && world.construction == sites_before
        && world.placement_edits.is_empty()
        && world.checksum() != checksum_before
        && world
            .placements
            .as_ref()
            .and_then(|store| store.placements.iter().find(|p| p.id == first_id))
            .is_some_and(|record| {
                record.condition == 0.6
                    && record.condition_at_s == Some(120.0)
                    && record.upgrade_tier == 1
                    && record.blueprint_path == before_view.blueprint_path
            });
    if !moved {
        return Err(format!("valid move failed invariants: {moved_message:?}"));
    }
    let tick_after_move = world.tick;
    let checksum_after_move = world.checksum();
    let balance_after_move = world.economy.balance;
    let moved_result = move_result(&moved_message);

    // Exact repeat is an idempotent success with no tick, charge, or mutation.
    let repeat = world.apply(&move_to(first_id, 128.0, 0.0, 90));
    let repeat_ok = move_result(&repeat) == moved_result
        && world.tick == tick_after_move
        && world.checksum() == checksum_after_move
        && world.economy.balance == balance_after_move;
    if !repeat_ok {
        return Err(format!("repeat move was not idempotent: {repeat:?}"));
    }

    let state_before_rejects = (
        world.checksum(),
        world.tick,
        world.economy.balance,
        world
            .placements
            .as_ref()
            .map(core_city::placement::PlacementStore::checksum),
    );
    let unknown = world.apply(&move_to(9_999, 64.0, 0.0, 0));
    let malformed = world.apply(&move_to(first_id, f64::NAN, 0.0, 0));
    let bad_rotation = world.apply(&move_to(first_id, 64.0, 0.0, 45));
    if rejection_code(&unknown) != Some(crate::protocol::codes::MOVE_UNKNOWN_PLACEMENT)
        || rejection_code(&malformed) != Some(crate::protocol::codes::PLACEMENT_OUT_OF_RANGE)
        || rejection_code(&bad_rotation) != Some(crate::protocol::codes::PLACEMENT_ROTATION_INVALID)
        || (
            world.checksum(),
            world.tick,
            world.economy.balance,
            world
                .placements
                .as_ref()
                .map(core_city::placement::PlacementStore::checksum),
        ) != state_before_rejects
    {
        return Err(format!(
            "invalid move probes failed: unknown={unknown:?} malformed={malformed:?} rotation={bad_rotation:?}"
        ));
    }

    let overlap_message = world.apply(&move_to(first_id, 32.0, 0.0, 0));
    let overlap = rejection_code(&overlap_message)
        == Some(crate::protocol::codes::PLACEMENT_OVERLAP)
        && world.checksum() == checksum_after_move
        && world.tick == tick_after_move
        && world.economy.balance == balance_after_move;
    if !overlap {
        return Err(format!("overlap rejection failed: {overlap_message:?}"));
    }

    let policy_message = world.apply(&move_to(first_id, 512.0, 0.0, 0));
    let policy = rejection_code(&policy_message)
        == Some(crate::protocol::codes::PLACEMENT_POLICY_DENIED)
        && world.checksum() == checksum_after_move
        && world.tick == tick_after_move
        && world.economy.balance == balance_after_move;
    if !policy {
        return Err(format!("policy rejection failed: {policy_message:?}"));
    }

    // A near-empty treasury still accepts and keeps the move free: charge = 0
    // and the remaining balance is untouched.
    world.economy.balance = 1.0;
    let funds_message = world.apply(&move_to(first_id, 256.0, 0.0, 0));
    let funds = match &funds_message {
        ServerMessage::MoveBuildingResult {
            placement_id,
            charge,
            placement,
            ..
        } => {
            *placement_id == first_id
                && *charge == 0.0
                && placement.center[0] == 256.0
                && placement.center[2] == 0.0
                && placement.rotation_deg == 0
                && world.economy.balance == 1.0
        }
        _ => false,
    };
    if !funds {
        return Err(format!(
            "zero-charge move with a near-empty treasury failed: {funds_message:?}"
        ));
    }

    let state_before_viewer = (
        world.checksum(),
        world.tick,
        world.economy.balance,
        world
            .placements
            .as_ref()
            .map(core_city::placement::PlacementStore::checksum),
    );
    world.set_role(ClientRole::Viewer);
    let denied = world.apply(&move_to(first_id, 320.0, 0.0, 0));
    world.set_role(ClientRole::Mayor);
    let unauthorized = rejection_code(&denied) == Some(crate::world::codes::FORBIDDEN)
        && (
            world.checksum(),
            world.tick,
            world.economy.balance,
            world
                .placements
                .as_ref()
                .map(core_city::placement::PlacementStore::checksum),
        ) == state_before_viewer;
    if !unauthorized {
        return Err(format!("unauthorized move was not refused: {denied:?}"));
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
        && !save_json.contains("\"blueprint_path\": \"/")
        && world.to_save().placements.as_ref().is_some_and(|store| {
            store.placements.len() == 2
                && store.placements.iter().any(|placement| {
                    placement.id == first_id
                        && placement.center[0] == 256.0
                        && placement.center[2] == 0.0
                        && placement.rotation_deg == 0
                        && placement.condition == 0.6
                        && placement.condition_at_s == Some(120.0)
                })
        });
    if !save {
        return Err("the save did not carry the moved placement".to_string());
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
            .and_then(|store| store.placements.iter().find(|p| p.id == first_id))
            .is_some_and(|record| {
                record.center[0] == 256.0
                    && record.center[2] == 0.0
                    && record.rotation_deg == 0
                    && record.condition == 0.6
                    && record.condition_at_s == Some(120.0)
                    && record.upgrade_tier == 1
            })
        && loaded_world
            .construction
            .as_ref()
            .is_some_and(|store| store.site_count() == 2);
    if !reload {
        return Err("the reloaded world does not match the moved save".to_string());
    }

    // A restored world has no configured package library, but moving the
    // stored record is library-free: an exact post-load repeat is idempotent.
    match loaded_world.apply(&hello()) {
        ServerMessage::Welcome { .. } => {}
        other => return Err(format!("hello after load was rejected: {other:?}")),
    }
    let loaded_checksum = loaded_world.checksum();
    let loaded_tick = loaded_world.tick;
    let post_load = loaded_world.apply(&move_to(first_id, 256.0, 0.0, 0));
    if move_result(&post_load).is_none()
        || loaded_world.checksum() != loaded_checksum
        || loaded_world.tick != loaded_tick
    {
        return Err(format!(
            "post-load idempotent move failed without a library: {post_load:?}"
        ));
    }

    Ok(MoveSmokeReport {
        placed,
        incomplete,
        moved,
        overlap,
        policy,
        funds,
        unauthorized,
        save,
        reload,
        checksum: loaded_world.checksum(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn move_smoke_is_deterministic() {
        let first = run_move_smoke().expect("first smoke");
        assert!(
            first.placed
                && first.incomplete
                && first.moved
                && first.overlap
                && first.policy
                && first.funds
                && first.unauthorized
                && first.save
                && first.reload
        );
        assert_eq!(first.checksum.len(), 16);
        assert!(first.checksum.bytes().all(|byte| byte.is_ascii_hexdigit()));
        let second = run_move_smoke().expect("second smoke");
        assert_eq!(first, second);
    }

    #[test]
    fn move_fixture_is_deterministic_and_keeps_open_site() {
        let first_dir = TempDir::new("fixture-a").expect("temp");
        let second_dir = TempDir::new("fixture-b").expect("temp");
        let first_path = first_dir.path().join("world.json");
        let second_path = second_dir.path().join("world.json");
        let first = write_move_fixture(&first_path).expect("first fixture");
        let second = write_move_fixture(&second_path).expect("second fixture");
        assert_eq!(first, second);
        assert_eq!(first.placed, 4);
        assert_eq!(first.completed, 3);
        assert_eq!(first.incomplete, 1);
        assert_eq!(first.placement_checksum.len(), 16);
        assert_eq!(first.checksum.len(), 16);
        let loaded = ServerWorld::load_from(&first_path).expect("load fixture");
        let placements = &loaded
            .world
            .placements
            .as_ref()
            .expect("placements")
            .placements;
        assert_eq!(placements.len(), 4);
        for (index, (x, z, rotation, completed)) in MOVE_FIXTURE_PLACEMENTS.iter().enumerate() {
            let record = &placements[index];
            assert_eq!(record.id, index as u64 + 1);
            assert_eq!(record.center[0], *x as f32);
            assert_eq!(record.center[2], *z as f32);
            assert_eq!(
                u16::try_from(*rotation).expect("rotation"),
                record.rotation_deg
            );
            let site = loaded
                .world
                .construction
                .as_ref()
                .and_then(|store| store.site(record.id))
                .expect("fixture site");
            assert_eq!(site.is_complete(), *completed);
        }
    }
}
