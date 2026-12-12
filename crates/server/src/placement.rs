//! Deterministic end-to-end smoke for authoritative blueprint placement.
//!
//! The smoke builds a tiny valid `.tsbp`, inserts it into a temporary
//! content-addressed library, configures a same-seed district policy registry,
//! and drives one [`crate::world::ServerWorld`] through every v1 outcome:
//! accepted placement, idempotent duplicate, policy denial, overlap,
//! insufficient funds, save, and load.
//!
//! It uses no network, no wall clock, and no fixed absolute paths: both temp
//! directories live under [`std::env::temp_dir`] with a unique name and are
//! removed on drop.

use std::collections::BTreeSet;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

use core_blueprint::{save_tsbp_with_hash, BlueprintLibrary, BlueprintMetadata, Dependencies};
use core_city::policy::{DistrictPolicyRequest, DistrictPolicyStore};
use core_voxel::volume::{VolumeConfig, VolumePos, VoxelVolume};

use crate::protocol::{ClientCommand, ServerMessage, PROTOCOL_VERSION};
use crate::world::{ClientRole, ServerWorld};

/// Seed used by the deterministic placement smoke.
pub const PLACEMENT_SMOKE_SEED: u64 = 2026;

/// Blueprint id used by the deterministic placement smoke.
pub const PLACEMENT_SMOKE_BLUEPRINT_ID: &str = "local:server_smoke_house";

/// Blueprint material cost used by the deterministic placement smoke.
pub const PLACEMENT_SMOKE_COST: f64 = 1_000.0;

/// Blueprint id used by the 3D client placement fixture.
pub const CLIENT_FIXTURE_BLUEPRINT_ID: &str = "local:client_smoke_house";

/// Blueprint material cost used by the 3D client placement fixture.
pub const CLIENT_FIXTURE_COST: f64 = 1_000.0;

/// Centre of the accepted smoke placement.
pub const PLACEMENT_SMOKE_CENTER: [f64; 2] = [0.0, 0.0];

/// Centre inside the denying smoke policy.
pub const PLACEMENT_SMOKE_DENIED_CENTER: [f64; 2] = [256.0, 0.0];

/// Centre that overlaps the accepted smoke placement.
pub const PLACEMENT_SMOKE_OVERLAP_CENTER: [f64; 2] = [5.0, 0.0];

/// Centre used by the insufficient-funds check; clear of the first placement.
pub const PLACEMENT_SMOKE_FUNDS_CENTER: [f64; 2] = [64.0, 0.0];

static TEMP_COUNTER: AtomicU64 = AtomicU64::new(0);

/// Outcome of [`run_placement_smoke`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlacementSmokeReport {
    /// One accepted authoritative placement.
    pub placed: bool,
    /// Repeating the request returned the same id without a charge.
    pub duplicate: bool,
    /// The denying policy blocked a placement without mutating state.
    pub policy: bool,
    /// An unaffordable installment was rejected without mutating state.
    pub funds: bool,
    /// An overlapping footprint was rejected without mutating state.
    pub overlap: bool,
    /// The world saved with a placement and construction site.
    pub save: bool,
    /// The save reloaded with the same checksum and stores.
    pub reload: bool,
    /// Final world checksum after the reload.
    pub checksum: String,
}

/// Outcome of [`run_dep_activation_smoke`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DepActivationSmokeReport {
    /// Dependencies activate before the requested package, deterministically.
    pub order: bool,
    /// A dependency cycle is refused.
    pub cycle: bool,
    /// A refused activation leaves funds, placements, and definitions alone.
    pub atomic: bool,
    /// The activation set survives save/load and changes the checksum.
    pub persist: bool,
    /// A base-only world still omits the activation field.
    pub base: bool,
    /// A missing recorded package fails closed with `activate.missing`.
    pub missing: bool,
    /// Activation order recorded by the accepted placement.
    pub order_ids: Vec<String>,
}

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Result<Self, String> {
        let unique = TEMP_COUNTER.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "townsmith-server-placement-{label}-{}-{unique}",
            std::process::id()
        ));
        fs::create_dir_all(&path).map_err(|error| error.to_string())?;
        Ok(Self(path))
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

fn rejection_code(message: &ServerMessage) -> Option<&str> {
    match message {
        ServerMessage::Reject { code, .. } => Some(code.as_str()),
        _ => None,
    }
}

fn placement_result(message: &ServerMessage) -> Option<(u64, String)> {
    match message {
        ServerMessage::PlaceBlueprintResult {
            placement_id,
            world_checksum,
            ..
        } => Some((*placement_id, world_checksum.clone())),
        _ => None,
    }
}

/// Write the 3D client placement fixture into `root` and return its canonical
/// `blake3:<hex>` content hash.
///
/// The fixture is a deliberately visible 32 × 16 × 32-voxel solid in a
/// 32 × 32 × 32-voxel volume (3.2 m bounds): a remote client renders its
/// authoritative footprint and bounds instead of a single-voxel speck. It has
/// id [`CLIENT_FIXTURE_BLUEPRINT_ID`], material cost [`CLIENT_FIXTURE_COST`],
/// capacity 2, one job slot, and no declared structure, so it is not age-gated.
///
/// `root` must be an absolute directory. The directory is created when
/// missing, the package is written beside the library shard, and the validated
/// bytes are inserted under their content hash. A repeat is a no-op and
/// returns the same hash.
///
/// # Errors
///
/// Returns a human-readable message for a relative root, a filesystem error, a
/// failed package save, or a rejected library insert.
pub fn write_placement_fixture(root: &Path) -> Result<String, String> {
    if !root.is_absolute() {
        return Err(format!(
            "fixture root must be an absolute path, got `{}`",
            root.display()
        ));
    }
    fs::create_dir_all(root)
        .map_err(|error| format!("create fixture root {}: {error}", root.display()))?;

    let mut volume = VoxelVolume::new(
        VolumeConfig::new(1, 1, 1).map_err(|error| format!("volume config: {error}"))?,
    )
    .map_err(|error| format!("volume: {error}"))?;
    volume
        .fill_box(VolumePos::new(0, 0, 0), VolumePos::new(32, 16, 32), 1)
        .map_err(|error| format!("fill: {error}"))?;

    let mut metadata = BlueprintMetadata::new(CLIENT_FIXTURE_BLUEPRINT_ID, "Client Smoke House");
    metadata.stats.resident_capacity = 2;
    metadata.stats.job_slots = 1;
    metadata.stats.material_cost = CLIENT_FIXTURE_COST;
    metadata.structure = None;
    let blueprint = core_blueprint::Blueprint::new(metadata, volume);

    let package = root.join("client_smoke_house.tsbp");
    let hash = save_tsbp_with_hash(&package, &blueprint)
        .map_err(|error| format!("save package: {error}"))?;
    let library = BlueprintLibrary::new(root).map_err(|error| format!("open library: {error}"))?;
    library
        .insert_file(&package)
        .map_err(|error| format!("insert package: {error}"))?;
    Ok(hash)
}

/// Write the tiny smoke package and insert it into `library_root`.
fn seed_library(library_root: &Path) -> Result<String, String> {
    let mut volume = VoxelVolume::new(
        VolumeConfig::new(2, 1, 2).map_err(|error| format!("volume config: {error}"))?,
    )
    .map_err(|error| format!("volume: {error}"))?;
    volume
        .fill_box(VolumePos::new(0, 0, 0), VolumePos::new(4, 1, 4), 1)
        .map_err(|error| format!("fill: {error}"))?;

    let mut metadata = BlueprintMetadata::new(PLACEMENT_SMOKE_BLUEPRINT_ID, "Server Smoke House");
    metadata.stats.resident_capacity = 2;
    metadata.stats.job_slots = 1;
    metadata.stats.material_cost = PLACEMENT_SMOKE_COST;
    let blueprint = core_blueprint::Blueprint::new(metadata, volume);

    let package = library_root.join("server_smoke_house.tsbp");
    let hash = save_tsbp_with_hash(&package, &blueprint)
        .map_err(|error| format!("save package: {error}"))?;
    let library =
        BlueprintLibrary::new(library_root).map_err(|error| format!("open library: {error}"))?;
    library
        .insert_file(&package)
        .map_err(|error| format!("insert package: {error}"))?;
    Ok(hash)
}

/// Write one tiny dependency package and insert it into `library_root`.
fn seed_dependency_package(
    library_root: &Path,
    file_name: &str,
    id: &str,
    dependencies: Dependencies,
    material_cost: f64,
    active_ids: &[&str],
) -> Result<String, String> {
    let mut volume = VoxelVolume::new(
        VolumeConfig::new(1, 1, 1).map_err(|error| format!("volume config: {error}"))?,
    )
    .map_err(|error| format!("volume: {error}"))?;
    volume
        .fill_box(VolumePos::new(0, 0, 0), VolumePos::new(32, 16, 32), 1)
        .map_err(|error| format!("fill: {error}"))?;

    let mut metadata = BlueprintMetadata::new(id, format!("Activation {id}"));
    metadata.stats.resident_capacity = 1;
    metadata.stats.material_cost = material_cost;
    metadata.dependencies = dependencies;
    let blueprint = core_blueprint::Blueprint::new(metadata, volume);

    let package = library_root.join(file_name);
    let hash = save_tsbp_with_hash(&package, &blueprint)
        .map_err(|error| format!("save package: {error}"))?;
    let library =
        BlueprintLibrary::new(library_root).map_err(|error| format!("open library: {error}"))?;
    library
        .insert_file_with_dependencies(&package, active_ids)
        .map_err(|error| format!("insert package: {error}"))?;
    Ok(hash)
}

fn smoke_policies() -> Result<DistrictPolicyStore, String> {
    let mut store = DistrictPolicyStore::new(PLACEMENT_SMOKE_SEED);
    let mut allowed = DistrictPolicyRequest {
        name: "Central".to_string(),
        center: [0.0, 0.0],
        radius_m: 128.0,
        tax_multiplier: 1.0,
        service_funding: 1.0,
        construction_allowed: true,
        blueprint_allowlist: BTreeSet::new(),
    };
    allowed
        .blueprint_allowlist
        .insert(PLACEMENT_SMOKE_BLUEPRINT_ID.to_string());
    store
        .create(&allowed)
        .map_err(|error| format!("create allow policy: {error}"))?;

    let denied = DistrictPolicyRequest {
        name: "No Build".to_string(),
        center: [
            PLACEMENT_SMOKE_DENIED_CENTER[0] as f32,
            PLACEMENT_SMOKE_DENIED_CENTER[1] as f32,
        ],
        radius_m: 64.0,
        tax_multiplier: 1.0,
        service_funding: 1.0,
        construction_allowed: false,
        blueprint_allowlist: BTreeSet::new(),
    };
    store
        .create(&denied)
        .map_err(|error| format!("create deny policy: {error}"))?;
    Ok(store)
}

/// Run the deterministic authoritative placement smoke.
///
/// # Errors
///
/// Returns a human-readable failure for the first broken expectation or
/// filesystem error. Every temporary directory is removed on the way out.
pub fn run_placement_smoke() -> Result<PlacementSmokeReport, String> {
    let library_dir = TempDir::new("library")?;
    let save_dir = TempDir::new("save")?;
    let hash = seed_library(library_dir.path())?;

    let mut world = ServerWorld::with_role(PLACEMENT_SMOKE_SEED, ClientRole::Mayor);
    world
        .set_blueprint_library(library_dir.path().to_path_buf())
        .map_err(|error| format!("configure library: {error}"))?;
    world
        .set_policy_registry(smoke_policies()?)
        .map_err(|error| format!("configure policies: {error}"))?;
    match world.apply(&hello()) {
        ServerMessage::Welcome { .. } => {}
        other => return Err(format!("hello was rejected: {other:?}")),
    }

    let baseline_checksum = world.checksum();
    let first = world.apply(&place(&hash, PLACEMENT_SMOKE_CENTER));
    let Some((placement_id, _)) = placement_result(&first) else {
        return Err(format!("first placement was rejected: {first:?}"));
    };
    let after_first = world.checksum();
    if after_first == baseline_checksum {
        return Err("an accepted placement did not move the world checksum".to_string());
    }
    let balance_after_first = world.economy.balance;
    let tick_after_first = world.tick;
    let placed = world
        .placements
        .as_ref()
        .is_some_and(|store| store.placements.len() == 1);
    let site_created = world
        .construction
        .as_ref()
        .is_some_and(|store| store.site(placement_id).is_some());
    if !placed || !site_created {
        return Err("the accepted placement did not store a record and site".to_string());
    }

    let duplicate = world.apply(&place(&hash, PLACEMENT_SMOKE_CENTER));
    let duplicate = match placement_result(&duplicate) {
        Some((duplicate_id, duplicate_checksum)) => {
            duplicate_id == placement_id
                && duplicate_checksum == after_first
                && world.economy.balance == balance_after_first
                && world.tick == tick_after_first
                && world
                    .placements
                    .as_ref()
                    .is_some_and(|store| store.placements.len() == 1)
        }
        None => false,
    };
    if !duplicate {
        return Err("repeating the placement was not a no-op".to_string());
    }

    let denied = world.apply(&place(&hash, PLACEMENT_SMOKE_DENIED_CENTER));
    let policy = rejection_code(&denied) == Some("PLACEMENT_POLICY_DENIED")
        && world.checksum() == after_first;
    if !policy {
        return Err(format!("policy denial failed: {denied:?}"));
    }

    let overlap = world.apply(&place(&hash, PLACEMENT_SMOKE_OVERLAP_CENTER));
    let overlap =
        rejection_code(&overlap) == Some("PLACEMENT_OVERLAP") && world.checksum() == after_first;
    if !overlap {
        return Err(format!("overlap rejection failed: {overlap:?}"));
    }

    world.economy.balance = 1.0;
    let funds_rejection = world.apply(&place(&hash, PLACEMENT_SMOKE_FUNDS_CENTER));
    let funds_rejected = rejection_code(&funds_rejection) == Some("PLACEMENT_INSUFFICIENT_FUNDS");
    world.economy.balance = balance_after_first;
    let funds = funds_rejected && world.checksum() == after_first;
    if !funds {
        return Err(format!(
            "insufficient-funds rejection failed: {funds_rejection:?}"
        ));
    }
    if world.checksum() != after_first {
        return Err("the funds probe left the world mutated".to_string());
    }

    let save_path = save_dir.path().join("world.json");
    world
        .save_to(&save_path)
        .map_err(|error| format!("save: {error}"))?;
    let save_json =
        std::fs::read_to_string(&save_path).map_err(|error| format!("read save: {error}"))?;
    let library_root = library_dir.path().to_string_lossy().to_string();
    if save_json.contains(&library_root)
        || save_json.contains("/tmp")
        || save_json.contains("/media")
        || save_json.contains("\"blueprint_path\": \"/")
    {
        return Err("the server save leaked a filesystem path".to_string());
    }
    let save = save_path.is_file()
        && world
            .to_save()
            .placements
            .as_ref()
            .is_some_and(|store| store.placements.len() == 1)
        && world
            .to_save()
            .construction
            .as_ref()
            .is_some_and(|store| store.site_count() == 1);
    if !save {
        return Err("the save did not carry the placement and site".to_string());
    }

    let loaded = ServerWorld::load_from(&save_path).map_err(|error| format!("load: {error}"))?;
    let mut loaded_world = loaded.world;
    let reload = loaded_world.checksum() == after_first
        && loaded_world
            .placements
            .as_ref()
            .is_some_and(|store| store.placements.len() == 1)
        && loaded_world
            .construction
            .as_ref()
            .is_some_and(|store| store.site_count() == 1)
        && loaded_world.blueprint_library.is_none()
        && loaded_world.policies.is_none();
    if !reload {
        return Err("the reloaded world does not match the saved state".to_string());
    }

    // A restored world has no process configuration: placement must reject
    // until the operator reconfigures the library.
    match loaded_world.apply(&hello()) {
        ServerMessage::Welcome { .. } => {}
        other => return Err(format!("hello after load was rejected: {other:?}")),
    }
    let unavailable = loaded_world.apply(&place(&hash, PLACEMENT_SMOKE_CENTER));
    if rejection_code(&unavailable) != Some("PLACEMENT_LIBRARY_UNAVAILABLE") {
        return Err(format!(
            "a restored world without a library accepted placement: {unavailable:?}"
        ));
    }
    loaded_world
        .set_blueprint_library(library_dir.path().to_path_buf())
        .map_err(|error| format!("reconfigure library: {error}"))?;
    let reconfigured = loaded_world.apply(&place(&hash, PLACEMENT_SMOKE_CENTER));
    if placement_result(&reconfigured).is_none_or(|(id, _)| id != placement_id) {
        return Err(format!(
            "the reloaded world lost idempotent placement: {reconfigured:?}"
        ));
    }

    let checksum = loaded_world.checksum();
    Ok(PlacementSmokeReport {
        placed,
        duplicate,
        policy,
        funds,
        overlap,
        save,
        reload,
        checksum,
    })
}

/// Run the deterministic dependency-activation smoke.
///
/// The smoke writes one dependency package, one package that declares it, and
/// a two-package cycle into a temporary content-addressed library. It drives
/// the authoritative placement path through accepted activation, cycle
/// refusal without mutation, save/load persistence, a base-only save, and a
/// library that is missing a recorded activation package.
///
/// # Errors
///
/// Returns a human-readable failure for the first broken expectation or
/// filesystem error. Every temporary directory is removed on the way out.
pub fn run_dep_activation_smoke() -> Result<DepActivationSmokeReport, String> {
    let library_dir = TempDir::new("dep-library")?;
    let empty_library_dir = TempDir::new("dep-empty-library")?;
    let save_dir = TempDir::new("dep-save")?;
    let base_save_dir = TempDir::new("dep-base-save")?;

    const DEP_ID: &str = "activation_dep";
    const HOUSE_ID: &str = "activation_house";
    const CYCLE_A_ID: &str = "activation_cyclea";
    const CYCLE_B_ID: &str = "activation_cycleb";

    let mut only_dep = Dependencies::default();
    only_dep.mods.push(DEP_ID.to_string());
    let mut cycle_a = Dependencies::default();
    cycle_a.mods.push(CYCLE_B_ID.to_string());
    let mut cycle_b = Dependencies::default();
    cycle_b.mods.push(CYCLE_A_ID.to_string());

    let active_ids = [DEP_ID, HOUSE_ID, CYCLE_A_ID, CYCLE_B_ID];
    let _ = seed_dependency_package(
        library_dir.path(),
        "activation_dep.tsbp",
        DEP_ID,
        Dependencies::default(),
        100.0,
        &active_ids,
    )?;
    let house_hash = seed_dependency_package(
        library_dir.path(),
        "activation_house.tsbp",
        HOUSE_ID,
        only_dep,
        100.0,
        &active_ids,
    )?;
    let cycle_a_hash = seed_dependency_package(
        library_dir.path(),
        "activation_cycle_a.tsbp",
        CYCLE_A_ID,
        cycle_a,
        100.0,
        &active_ids,
    )?;
    let _ = seed_dependency_package(
        library_dir.path(),
        "activation_cycle_b.tsbp",
        CYCLE_B_ID,
        cycle_b,
        100.0,
        &active_ids,
    )?;

    let mut world = ServerWorld::with_role(PLACEMENT_SMOKE_SEED, ClientRole::Mayor);
    world
        .set_blueprint_library(library_dir.path().to_path_buf())
        .map_err(|error| format!("configure library: {error}"))?;
    match world.apply(&hello()) {
        ServerMessage::Welcome { .. } => {}
        other => return Err(format!("hello was rejected: {other:?}")),
    }

    let placed = world.apply(&place(&house_hash, [0.0, 0.0]));
    if placement_result(&placed).is_none() {
        return Err(format!("dependent placement was rejected: {placed:?}"));
    }
    let order_ids: Vec<String> = world
        .activated_packages
        .iter()
        .map(|entry| entry.id.clone())
        .collect();
    let order = order_ids == vec![DEP_ID.to_string(), HOUSE_ID.to_string()]
        && world.active_content_ids.iter().any(|id| id == DEP_ID)
        && world.active_content_ids.iter().any(|id| id == HOUSE_ID);
    if !order {
        return Err(format!(
            "activation order was not dependency-first: {order_ids:?}"
        ));
    }

    let funds_before = world.economy.balance;
    let tick_before = world.tick;
    let checksum_before = world.checksum();
    let placements_before = world
        .placements
        .as_ref()
        .map_or(0, |store| store.placements.len());
    let activation_before = world.activated_packages.clone();

    let cycle = world.apply(&place(&cycle_a_hash, [64.0, 0.0]));
    let refused =
        rejection_code(&cycle) == Some(crate::protocol::codes::PLACEMENT_ACTIVATION_BLOCKED);
    let atomic = refused
        && world.economy.balance == funds_before
        && world.tick == tick_before
        && world.checksum() == checksum_before
        && world
            .placements
            .as_ref()
            .map_or(0, |store| store.placements.len())
            == placements_before
        && world.activated_packages == activation_before;
    if !atomic {
        return Err(format!(
            "cyclic activation was not refused atomically: {cycle:?}"
        ));
    }

    let save_path = save_dir.path().join("world.json");
    world
        .save_to(&save_path)
        .map_err(|error| format!("save: {error}"))?;
    let save_json =
        std::fs::read_to_string(&save_path).map_err(|error| format!("read save: {error}"))?;
    let loaded = ServerWorld::load_from(&save_path).map_err(|error| format!("load: {error}"))?;
    let loaded_world = loaded.world;
    let persist = loaded_world.activated_packages == activation_before
        && loaded_world.checksum() == checksum_before
        && save_json.contains("\"activation\"")
        && save_json.contains("activation_dep");
    if !persist {
        return Err("the activation set did not survive save/load".to_string());
    }

    let base_path = base_save_dir.path().join("world.json");
    let base_world = ServerWorld::with_role(PLACEMENT_SMOKE_SEED, ClientRole::Mayor);
    base_world
        .save_to(&base_path)
        .map_err(|error| format!("base save: {error}"))?;
    let base_json =
        std::fs::read_to_string(&base_path).map_err(|error| format!("read base save: {error}"))?;
    let base =
        !base_json.contains("\"activation\"") && !base_json.contains("\"activated_packages\"");
    if !base {
        return Err("a base-only save carried an activation field".to_string());
    }

    let mut loaded_world = loaded_world;
    let missing_error = loaded_world
        .set_blueprint_library(empty_library_dir.path().to_path_buf())
        .expect_err("missing activation package must fail closed");
    let missing = missing_error.code() == "activate.missing"
        && missing_error.to_string().contains(DEP_ID)
        && loaded_world.blueprint_library.is_none();
    if !missing {
        return Err(format!(
            "missing activation package did not fail closed: {missing_error}"
        ));
    }
    loaded_world
        .set_blueprint_library(library_dir.path().to_path_buf())
        .map_err(|error| format!("reconfigure library: {error}"))?;

    Ok(DepActivationSmokeReport {
        order,
        cycle: refused,
        atomic,
        persist,
        base,
        missing,
        order_ids,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn placement_smoke_is_deterministic() {
        let first = run_placement_smoke().expect("first smoke");
        assert!(first.placed && first.duplicate && first.policy);
        assert!(first.funds && first.overlap && first.save && first.reload);
        assert_eq!(first.checksum.len(), 16);
        assert!(first.checksum.bytes().all(|byte| byte.is_ascii_hexdigit()));
        let second = run_placement_smoke().expect("second smoke");
        // The record stores a content-addressed reference, so two runs in
        // different temp library roots report the identical checksum.
        assert_eq!(first, second);
    }

    #[test]
    fn dep_activation_smoke_is_deterministic() {
        let first = run_dep_activation_smoke().expect("first smoke");
        assert!(first.order && first.cycle && first.atomic);
        assert!(first.persist && first.base && first.missing);
        assert_eq!(
            first.order_ids,
            vec!["activation_dep".to_string(), "activation_house".to_string()]
        );
        let second = run_dep_activation_smoke().expect("second smoke");
        assert_eq!(first, second);
    }

    #[test]
    fn client_placement_fixture_is_deterministic_and_valid() {
        let first_dir = TempDir::new("client-fixture-a").expect("first temp dir");
        let second_dir = TempDir::new("client-fixture-b").expect("second temp dir");
        let first = write_placement_fixture(first_dir.path()).expect("first fixture");
        let second = write_placement_fixture(second_dir.path()).expect("second fixture");
        assert_eq!(first, second);
        assert!(first.starts_with("blake3:"));
        let hex = first.strip_prefix("blake3:").expect("canonical prefix");
        assert_eq!(hex.len(), 64);
        assert!(hex
            .bytes()
            .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte)));

        let library = BlueprintLibrary::new(first_dir.path()).expect("open library");
        let path = library.resolve(&first).expect("fixture is stored");
        let blueprint = core_blueprint::load_tsbp(&path).expect("load fixture");
        assert_eq!(blueprint.metadata.id, CLIENT_FIXTURE_BLUEPRINT_ID);
        assert_eq!(blueprint.metadata.content_hash, first);
        assert_eq!(blueprint.metadata.stats.resident_capacity, 2);
        assert_eq!(blueprint.metadata.stats.job_slots, 1);
        assert_eq!(blueprint.metadata.stats.material_cost, CLIENT_FIXTURE_COST);
        assert!(blueprint.metadata.structure.is_none());
        assert_eq!(blueprint.metadata.bounds_m, [3.2, 3.2, 3.2]);
        assert_eq!(blueprint.metadata.solid_voxels, 32 * 16 * 32);
    }
}
