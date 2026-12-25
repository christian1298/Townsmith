//! Deterministic live-pack placed-building save/load roundtrip smoke.
//!
//! Places one blueprint whose material cost is derived from the committed
//! `copper:age` pack, saves it through the real atomic save path with outer
//! save v3 content identity, reloads it into a fresh world with the same live
//! pack, and verifies that the placement record, construction site, treasury,
//! checksums, identity, and save bytes all survive byte-for-byte.
//!
//! It also verifies fail-closed behavior without the pack, the explicit
//! read-only inspection path, and the base-save / other-pack mismatch codes.
//! The temporary package library and saves live under [`std::env::temp_dir`]
//! and are removed on drop; there is no network, wall clock, or fixed path.

use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;

use core_blueprint::{save_tsbp_with_hash, Blueprint, BlueprintLibrary, BlueprintMetadata};
use core_city::construction::first_construction_payment;
use core_city::content_docs::ContentDocuments;
use core_city::content_loader::discover_packs;
use core_city::content_merge::merge_content_documents;
use core_city::economy::STARTING_BALANCE;
use core_city::runtime_content::RuntimeContent;
use core_voxel::volume::{VolumeConfig, VolumePos, VoxelVolume};

use crate::protocol::{ClientCommand, ServerMessage, PROTOCOL_VERSION};
use crate::save::{backup_path, codes, temp_path, ContentIdentity};
use crate::world::{placement_view, ClientRole, ServerWorld};

/// Seed used by the deterministic live-pack roundtrip smoke.
pub const LIVE_ROUNDTRIP_SEED: u64 = 2026;

/// Pack id whose material prices drive the placed building's derived cost.
pub const LIVE_ROUNDTRIP_PACK: &str = "copper:age";

/// Authored material cost on the placed package.
pub const LIVE_ROUNDTRIP_AUTHORED_COST: f64 = 1_000.0;

/// Volume litres carried by the placed package.
pub const LIVE_ROUNDTRIP_LITRES: u32 = 1_000;

/// Expected live-derived material cost: litres × the pack's `copper_ingot`
/// `cost_per_litre` (`0.3`).
pub const LIVE_ROUNDTRIP_DERIVED_COST: f64 = 300.0;

/// Expected Survey (first) construction installment for the derived cost.
pub const LIVE_ROUNDTRIP_FIRST_INSTALLMENT: f64 = 9.0;

static TEMP_COUNTER: AtomicU64 = AtomicU64::new(0);

/// Outcome of [`run_live_pack_roundtrip_smoke`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LivePackRoundtripReport {
    /// The live-priced placement was accepted and stored.
    pub placed: bool,
    /// The stored placement and response use the live-derived material cost.
    pub cost: bool,
    /// The construction site carries the total price and first installment.
    pub site: bool,
    /// The treasury charge matches the first installment before and after load.
    pub treasury: bool,
    /// The atomic save produced a v3 file with content identity and no residue.
    pub save: bool,
    /// The same-pack reload reproduces save bytes, checksums, and world state.
    pub reload: bool,
    /// The placement record, response view, and placement checksum survive.
    pub placement: bool,
    /// The outer v3 content identity survives and matches the live pack.
    pub identity: bool,
    /// Loading without the live pack fails closed with `save.content_missing`.
    pub missing: bool,
    /// The explicit read-only path refuses saves and mutations without changes.
    pub readonly: bool,
    /// A different pack identity fails closed with `save.content_mismatch`.
    pub mismatch: bool,
    /// A base-only save is rejected on a live server and still round-trips.
    pub base: bool,
    /// World checksum after reload (16 lowercase hex digits).
    pub checksum: String,
    /// `blake3:<64 hex>` documents checksum recorded in the save identity.
    pub content_checksum: String,
}

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Result<Self, String> {
        let unique = TEMP_COUNTER.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "townsmith-live-roundtrip-{label}-{}-{unique}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&path);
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

fn place(hash: &str) -> ClientCommand {
    ClientCommand::PlaceBlueprint {
        blueprint_hash: hash.to_string(),
        x: 16.0,
        z: 0.0,
        rotation: 90,
    }
}

/// Load the committed `copper:age` pack and its outer-v3 content identity.
fn copper_runtime_and_identity() -> Result<(Arc<RuntimeContent>, ContentIdentity), String> {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../content/mods");
    let packs = discover_packs(&root).map_err(|error| error.to_string())?;
    let pack = packs
        .iter()
        .find(|pack| pack.id == LIVE_ROUNDTRIP_PACK)
        .ok_or_else(|| format!("pack {} is not committed", LIVE_ROUNDTRIP_PACK))?;
    let merged =
        merge_content_documents(std::slice::from_ref(pack)).map_err(|error| error.to_string())?;
    let runtime = RuntimeContent::build(
        &ContentDocuments::empty(),
        Some(&merged.content_documents()),
    )
    .map_err(|error| error.to_string())?;
    let identity = ContentIdentity {
        pack_id: pack.id.clone(),
        pack_version: pack.version.clone(),
        documents_checksum: runtime.documents_checksum(),
    };
    Ok((Arc::new(runtime), identity))
}

/// Write and insert a 1,000-litre package priced by the live material table.
fn write_roundtrip_package(dir: &TempDir) -> Result<String, String> {
    let library_root = dir.path().join("library");
    fs::create_dir_all(&library_root).map_err(|error| error.to_string())?;
    let mut volume =
        VoxelVolume::new(VolumeConfig::new(1, 1, 1).map_err(|error| error.to_string())?)
            .map_err(|error| error.to_string())?;
    let mut written = 0u32;
    'fill: for z in 0..32 {
        for y in 0..32 {
            for x in 0..32 {
                if written == LIVE_ROUNDTRIP_LITRES {
                    break 'fill;
                }
                volume
                    .set_voxel(VolumePos::new(x, y, z), 1)
                    .map_err(|error| error.to_string())?;
                written += 1;
            }
        }
    }
    let mut metadata = BlueprintMetadata::new("townsmith:live_roundtrip_house", "Roundtrip House");
    metadata.stats.material_cost = LIVE_ROUNDTRIP_AUTHORED_COST;
    metadata.stats.resident_capacity = 2;
    metadata.stats.job_slots = 1;
    let blueprint = Blueprint::new(metadata, volume);
    let package = dir.path().join("live_roundtrip_house.tsbp");
    let hash = save_tsbp_with_hash(&package, &blueprint).map_err(|error| error.to_string())?;
    BlueprintLibrary::new(&library_root)
        .map_err(|error| error.to_string())?
        .insert_file(&package)
        .map_err(|error| error.to_string())?;
    Ok(hash)
}

fn live_world(
    library: PathBuf,
    runtime: Arc<RuntimeContent>,
    identity: ContentIdentity,
) -> Result<ServerWorld, String> {
    let mut world = ServerWorld::with_role(LIVE_ROUNDTRIP_SEED, ClientRole::Mayor);
    world
        .set_blueprint_library(library)
        .map_err(|error| error.to_string())?;
    world.set_runtime_content(Some(runtime));
    world.content = Some(identity);
    match world.apply(&hello()) {
        ServerMessage::Welcome { .. } => Ok(world),
        other => Err(format!("hello was rejected: {other:?}")),
    }
}

/// Run the deterministic live-pack placed-building save/load roundtrip smoke.
///
/// # Errors
///
/// Returns a readable failure for the first broken expectation, a missing
/// committed pack, or a filesystem error. Every temporary directory is removed
/// on the way out.
pub fn run_live_pack_roundtrip_smoke() -> Result<LivePackRoundtripReport, String> {
    let dir = TempDir::new("smoke")?;
    let (runtime, identity) = copper_runtime_and_identity()?;
    let hash = write_roundtrip_package(&dir)?;
    let save_path = dir.path().join("world.json");

    let mut world = live_world(
        dir.path().join("library"),
        Arc::clone(&runtime),
        identity.clone(),
    )?;
    let message = world.apply(&place(&hash));
    let (tick_after_place, placement_id, placement_checksum_before, world_checksum_before, view) =
        match message {
            ServerMessage::PlaceBlueprintResult {
                tick,
                placement_id,
                placement_checksum,
                world_checksum,
                placement,
                ..
            } => (
                tick,
                placement_id,
                placement_checksum,
                world_checksum,
                placement,
            ),
            other => return Err(format!("placement was rejected: {other:?}")),
        };
    let record_before = world
        .placements
        .as_ref()
        .and_then(|store| {
            store
                .placements
                .iter()
                .find(|placement| placement.id == placement_id)
        })
        .cloned()
        .ok_or_else(|| "the accepted placement was not stored".to_string())?;
    let site_before = world
        .construction
        .as_ref()
        .and_then(|store| store.sites.get(&placement_id))
        .cloned()
        .ok_or_else(|| "the accepted placement did not create a construction site".to_string())?;
    let economy_before = world.economy.clone();
    let balance_before = world.economy.balance;
    let placement_store_checksum_before = format!(
        "{:016x}",
        world
            .placements
            .as_ref()
            .map_or(0, core_city::placement::PlacementStore::checksum)
    );
    let expected_installment = first_construction_payment(LIVE_ROUNDTRIP_DERIVED_COST);

    let placed = view.id == placement_id
        && record_before.id == placement_id
        && record_before.blueprint_hash == hash
        && view.center[0] == 16.0
        && view.center[2] == 0.0
        && view.rotation_deg == 90
        && world
            .placements
            .as_ref()
            .is_some_and(|store| store.placements.len() == 1)
        && world
            .construction
            .as_ref()
            .is_some_and(|store| store.site_count() == 1)
        && tick_after_place == 1
        && placement_store_checksum_before == placement_checksum_before
        && world_checksum_before == world.checksum();
    let cost = (view.material_cost - LIVE_ROUNDTRIP_DERIVED_COST).abs() < 1e-9
        && (record_before.material_cost - LIVE_ROUNDTRIP_DERIVED_COST).abs() < 1e-9
        && (view.material_cost - LIVE_ROUNDTRIP_AUTHORED_COST).abs() > 1e-9
        && record_before.solid_voxels == u64::from(LIVE_ROUNDTRIP_LITRES);
    let site = (site_before.cost_total - LIVE_ROUNDTRIP_DERIVED_COST).abs() < 1e-9
        && (site_before.cost_paid - expected_installment).abs() < 1e-9
        && (expected_installment - LIVE_ROUNDTRIP_FIRST_INSTALLMENT).abs() < 1e-9
        && site_before.materials_required == u64::from(LIVE_ROUNDTRIP_LITRES);
    let treasury_before = (balance_before - (STARTING_BALANCE - expected_installment)).abs() < 1e-9;
    let identity_before = world.content_identity() == Some(&identity)
        && identity.pack_id == LIVE_ROUNDTRIP_PACK
        && identity.pack_version == "0.1.0"
        && identity.documents_checksum == runtime.documents_checksum()
        && identity.documents_checksum.starts_with("blake3:")
        && identity.documents_checksum.len() == 71;

    let save_report = world
        .save_to(&save_path)
        .map_err(|error| format!("atomic save failed: {} ({error})", error.code()))?;
    let saved_bytes = fs::read(&save_path).map_err(|error| error.to_string())?;
    let save_json = String::from_utf8(saved_bytes.clone())
        .map_err(|error| format!("save file is not UTF-8: {error}"))?;
    let save = save_report.bytes == saved_bytes.len() as u64
        && !save_report.backup_rotated
        && !save_report.recovered_from_backup
        && !temp_path(&save_path).exists()
        && !backup_path(&save_path).exists()
        && save_json.contains("\"format_version\": 3")
        && save_json.contains("\"content\"")
        && save_json.contains(&identity.pack_id)
        && save_json.contains(&identity.documents_checksum)
        && save_json.contains("\"material_cost\": 300.0")
        && save_json.contains("\"cost_total\": 300.0")
        && save_json.contains("\"cost_paid\": 9.0");

    let loaded = ServerWorld::load_from_content_checked(&save_path, Some(&identity), false)
        .map_err(|error| format!("matching live-pack load failed: {} ({error})", error.code()))?;
    let load_report_ok = loaded.report.bytes == saved_bytes.len() as u64
        && !loaded.report.backup_rotated
        && !loaded.report.recovered_from_backup;
    let mut reloaded = loaded.world;
    let runtime_absent_after_load = reloaded.runtime_content().is_none();
    let checksum_before_install = reloaded.checksum();
    reloaded.set_runtime_content(Some(runtime));
    let resave_json = reloaded
        .to_save_json_pretty()
        .map_err(|error| format!("resave failed: {} ({error})", error.code()))?;
    let reloaded_record = reloaded
        .placements
        .as_ref()
        .and_then(|store| {
            store
                .placements
                .iter()
                .find(|placement| placement.id == placement_id)
        })
        .cloned();
    let reloaded_site = reloaded
        .construction
        .as_ref()
        .and_then(|store| store.sites.get(&placement_id))
        .cloned();
    let reloaded_view = reloaded_record.as_ref().map(placement_view);
    let reloaded_placement_checksum = format!(
        "{:016x}",
        reloaded
            .placements
            .as_ref()
            .map_or(0, core_city::placement::PlacementStore::checksum)
    );
    let reloaded_checksum = reloaded.checksum();
    let reload = load_report_ok
        && runtime_absent_after_load
        && checksum_before_install == world_checksum_before
        && reloaded_checksum == world_checksum_before
        && !reloaded.is_content_read_only()
        && resave_json == save_json
        && reloaded.economy == economy_before
        && reloaded_site.is_some();
    let placement = reloaded_record.as_ref() == Some(&record_before)
        && reloaded_view.as_ref() == Some(&view)
        && reloaded_placement_checksum == placement_checksum_before
        && reloaded_record.as_ref().is_some_and(|record| {
            record.id == placement_id
                && record.blueprint_hash == hash
                && record.rotation_deg == 90
                && (record.material_cost - LIVE_ROUNDTRIP_DERIVED_COST).abs() < 1e-9
        })
        && reloaded_site.as_ref() == Some(&site_before);
    let treasury = treasury_before
        && reloaded.economy == economy_before
        && (reloaded.economy.balance - balance_before).abs() < 1e-9
        && (reloaded.economy.balance - (STARTING_BALANCE - expected_installment)).abs() < 1e-9;
    let identity_ok = identity_before && reloaded.content_identity() == Some(&identity);

    let saved_bytes_unchanged = || {
        fs::read(&save_path)
            .map(|bytes| bytes == saved_bytes)
            .unwrap_or(false)
    };
    let no_save_residue = || !temp_path(&save_path).exists() && !backup_path(&save_path).exists();

    // Strict base-only load without the live pack fails closed.
    let missing_error = ServerWorld::load_from_content_checked(&save_path, None, false).err();
    let missing = missing_error
        .as_ref()
        .is_some_and(|error| error.code() == codes::CONTENT_MISSING)
        && saved_bytes_unchanged()
        && no_save_residue();

    // Explicit inspection opt-in loads read-only and refuses every mutation.
    let readonly = match ServerWorld::load_from_content_checked(&save_path, None, true) {
        Ok(loaded) => {
            let mut inspection = loaded.world;
            let retained_identity = inspection.content_identity() == Some(&identity);
            let read_only_flag = inspection.is_content_read_only();
            let no_runtime = inspection.runtime_content().is_none();
            let checksum_matches = inspection.checksum() == world_checksum_before;
            let _ = inspection.apply(&hello());
            let tick_before = inspection.tick;
            let placements_before = inspection
                .placements
                .as_ref()
                .map(core_city::placement::PlacementStore::checksum)
                .unwrap_or(0);
            let placement_rejected = matches!(
                inspection.apply(&place(&hash)),
                ServerMessage::Reject { code, .. } if code == crate::protocol::codes::CONTENT_READ_ONLY
            );
            let tax_rejected = matches!(
                inspection.apply(&ClientCommand::SetTax {
                    resident_rate: 1,
                    business_rate: 1,
                }),
                ServerMessage::Reject { code, .. } if code == crate::protocol::codes::CONTENT_READ_ONLY
            );
            let save_refused = inspection
                .to_save_json_pretty()
                .err()
                .is_some_and(|error| error.code() == codes::CONTENT_READ_ONLY)
                && inspection
                    .save_to(&save_path)
                    .err()
                    .is_some_and(|error| error.code() == codes::CONTENT_READ_ONLY)
                && inspection
                    .save_to_rotating(&save_path, 3)
                    .err()
                    .is_some_and(|error| error.code() == codes::CONTENT_READ_ONLY);
            let unchanged = inspection.tick == tick_before
                && inspection.checksum() == world_checksum_before
                && inspection
                    .placements
                    .as_ref()
                    .map(core_city::placement::PlacementStore::checksum)
                    .unwrap_or(0)
                    == placements_before
                && saved_bytes_unchanged()
                && no_save_residue();
            retained_identity
                && read_only_flag
                && no_runtime
                && checksum_matches
                && placement_rejected
                && tax_rejected
                && save_refused
                && unchanged
        }
        Err(_) => false,
    };

    // Another live pack identity mismatches; the read-only mismatch path also
    // retains the saved identity without installing different runtime content.
    let other_identity = ContentIdentity {
        pack_id: "example:copper_age".to_string(),
        pack_version: "0.1.0".to_string(),
        documents_checksum: format!("blake3:{}", "a".repeat(64)),
    };
    let mismatch_error =
        ServerWorld::load_from_content_checked(&save_path, Some(&other_identity), false).err();
    let mismatch_ro =
        ServerWorld::load_from_content_checked(&save_path, Some(&other_identity), true)
            .ok()
            .is_some_and(|loaded| {
                loaded.world.is_content_read_only()
                    && loaded.world.content_identity() == Some(&identity)
                    && loaded.world.runtime_content().is_none()
            });
    let mismatch = mismatch_error
        .as_ref()
        .is_some_and(|error| error.code() == codes::CONTENT_MISMATCH)
        && mismatch_ro
        && saved_bytes_unchanged()
        && no_save_residue();

    // A base-only save is rejected by a live server and still loads cleanly on
    // a base-only server with byte-identical resave output.
    let base_path = dir.path().join("base.json");
    let mut base_world = ServerWorld::with_role(LIVE_ROUNDTRIP_SEED, ClientRole::Mayor);
    let base_hello = matches!(base_world.apply(&hello()), ServerMessage::Welcome { .. });
    let base_save = base_world
        .save_to(&base_path)
        .map_err(|error| format!("base save failed: {} ({error})", error.code()))?;
    let base_bytes = fs::read(&base_path).map_err(|error| error.to_string())?;
    let base_json = String::from_utf8(base_bytes.clone())
        .map_err(|error| format!("base save is not UTF-8: {error}"))?;
    let base_rejected_on_live =
        ServerWorld::load_from_content_checked(&base_path, Some(&identity), false)
            .err()
            .is_some_and(|error| error.code() == codes::CONTENT_IDENTITY_MISSING);
    let base_reload_ok = ServerWorld::load_from_content_checked(&base_path, None, false)
        .ok()
        .is_some_and(|loaded| {
            loaded.world.content_identity().is_none()
                && !loaded.world.is_content_read_only()
                && loaded
                    .world
                    .to_save_json_pretty()
                    .is_ok_and(|json| json == base_json)
        });
    let base = base_hello
        && base_save.bytes == base_bytes.len() as u64
        && !base_save.backup_rotated
        && !base_save.recovered_from_backup
        && base_json.contains("\"format_version\": 1")
        && !base_json.contains("\"content\"")
        && base_rejected_on_live
        && base_reload_ok
        && fs::read(&base_path)
            .map(|bytes| bytes == base_bytes)
            .unwrap_or(false)
        && !temp_path(&base_path).exists()
        && !backup_path(&base_path).exists();

    let report = LivePackRoundtripReport {
        placed,
        cost,
        site,
        treasury,
        save,
        reload,
        placement,
        identity: identity_ok,
        missing,
        readonly,
        mismatch,
        base,
        checksum: reloaded_checksum,
        content_checksum: identity.documents_checksum,
    };
    if !(report.placed
        && report.cost
        && report.site
        && report.treasury
        && report.save
        && report.reload
        && report.placement
        && report.identity
        && report.missing
        && report.readonly
        && report.mismatch
        && report.base)
    {
        return Err(format!("roundtrip expectations failed: {report:?}"));
    }
    Ok(report)
}
