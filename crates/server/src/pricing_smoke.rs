//! Deterministic live-pack placement pricing smoke.
//!
//! Proves the three pricing modes without a socket or wall clock:
//!
//! * base-only placement charges the blueprint's authored `stats.material_cost`;
//! * a live pack prices the same volume from `materials.json` unit prices;
//! * a forged low authored cost is overridden by the server-side derivation.
//!
//! It uses the committed `content/mods/copper-age` pack and temporary
//! content-addressed libraries, both removed on drop.

use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;

use core_blueprint::{save_tsbp_with_hash, Blueprint, BlueprintLibrary, BlueprintMetadata};
use core_city::content_docs::ContentDocuments;
use core_city::content_loader::discover_packs;
use core_city::content_merge::merge_content_documents;
use core_city::runtime_content::RuntimeContent;
use core_voxel::volume::{VolumeConfig, VolumePos, VoxelVolume};

use crate::protocol::{ClientCommand, ServerMessage, PROTOCOL_VERSION};
use crate::world::{ClientRole, ServerWorld};

/// Seed used by the deterministic pricing smoke.
pub const LIVE_PACK_PRICING_SEED: u64 = 2026;

/// Pack id whose materials define the live price table.
pub const LIVE_PACK_PRICING_PACK: &str = "copper:age";

/// Authored cost on the base and pack packages.
pub const LIVE_PACK_PRICING_BASE_COST: f64 = 1_000.0;

/// Forged authored cost used to prove the live pack overrides it.
pub const LIVE_PACK_PRICING_FORGED_COST: f64 = 0.001;

/// Volume litres used by each pricing probe.
pub const LIVE_PACK_PRICING_LITRES: u32 = 1_000;

/// Expected derived cost: litres × `copper:copper_ingot` `cost_per_litre`.
pub const LIVE_PACK_PRICING_DERIVED: f64 = 300.0;

static TEMP_COUNTER: AtomicU64 = AtomicU64::new(0);

/// Outcome of [`run_live_pack_pricing_smoke`].
#[derive(Debug, Clone, PartialEq)]
pub struct LivePackPricingReport {
    /// Base-only placement kept the authored cost.
    pub base: bool,
    /// Live-pack placement used the pack price.
    pub pack: bool,
    /// A forged low authored cost was overridden.
    pub forged: bool,
    /// The derived total matched the expected litres × unit price.
    pub derived: bool,
    /// Final live-world checksum after a save/load roundtrip.
    pub checksum: String,
}

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Result<Self, String> {
        let unique = TEMP_COUNTER.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "townsmith-live-pack-pricing-{label}-{}-{unique}",
            std::process::id()
        ));
        fs::create_dir_all(&path).map_err(|error| error.to_string())?;
        Ok(Self(path))
    }

    fn path(&self) -> &Path {
        &self.0
    }

    fn library(&self) -> PathBuf {
        self.0.join("library")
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

fn place(hash: &str, x: f64) -> ClientCommand {
    ClientCommand::PlaceBlueprint {
        blueprint_hash: hash.to_string(),
        x,
        z: 0.0,
        rotation: 0,
    }
}

fn placement_cost(message: &ServerMessage) -> Result<f64, String> {
    match message {
        ServerMessage::PlaceBlueprintResult { placement, .. } => Ok(placement.material_cost),
        other => Err(format!("placement was rejected: {other:?}")),
    }
}

/// Write a 1,000-litre package of numeric material `1` and insert it.
fn write_package(dir: &TempDir, id: &str, authored: f64) -> Result<String, String> {
    let library_root = dir.library();
    fs::create_dir_all(&library_root).map_err(|error| error.to_string())?;
    let mut volume =
        VoxelVolume::new(VolumeConfig::new(1, 1, 1).map_err(|error| error.to_string())?)
            .map_err(|error| error.to_string())?;
    let mut written = 0u32;
    'fill: for z in 0..32 {
        for y in 0..32 {
            for x in 0..32 {
                if written == LIVE_PACK_PRICING_LITRES {
                    break 'fill;
                }
                volume
                    .set_voxel(VolumePos::new(x, y, z), 1)
                    .map_err(|error| error.to_string())?;
                written += 1;
            }
        }
    }
    let mut metadata = BlueprintMetadata::new(id, "Pricing Smoke House");
    metadata.stats.material_cost = authored;
    metadata.stats.resident_capacity = 2;
    metadata.stats.job_slots = 1;
    let blueprint = Blueprint::new(metadata, volume);
    let package = dir.path().join(format!("{}.tsbp", id.replace(':', "_")));
    let hash = save_tsbp_with_hash(&package, &blueprint).map_err(|error| error.to_string())?;
    BlueprintLibrary::new(&library_root)
        .map_err(|error| error.to_string())?
        .insert_file(&package)
        .map_err(|error| error.to_string())?;
    Ok(hash)
}

fn copper_runtime() -> Result<Arc<RuntimeContent>, String> {
    let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../content/mods");
    let packs = discover_packs(&root).map_err(|error| error.to_string())?;
    let pack = packs
        .iter()
        .find(|pack| pack.id == LIVE_PACK_PRICING_PACK)
        .ok_or_else(|| format!("pack {} is not committed", LIVE_PACK_PRICING_PACK))?;
    let merged =
        merge_content_documents(std::slice::from_ref(pack)).map_err(|error| error.to_string())?;
    let runtime = RuntimeContent::build(
        &ContentDocuments::empty(),
        Some(&merged.content_documents()),
    )
    .map_err(|error| error.to_string())?;
    Ok(Arc::new(runtime))
}

fn mayor_world(dir: &TempDir) -> Result<ServerWorld, String> {
    let mut world = ServerWorld::with_role(LIVE_PACK_PRICING_SEED, ClientRole::Mayor);
    world
        .set_blueprint_library(dir.library())
        .map_err(|error| error.to_string())?;
    match world.apply(&hello()) {
        ServerMessage::Welcome { .. } => Ok(world),
        other => Err(format!("hello was rejected: {other:?}")),
    }
}

/// Run the deterministic live-pack pricing smoke.
///
/// # Errors
///
/// Returns a readable failure for the first broken expectation, a missing
/// committed pack, or a filesystem error.
pub fn run_live_pack_pricing_smoke() -> Result<LivePackPricingReport, String> {
    let base_dir = TempDir::new("base")?;
    let base_hash = write_package(
        &base_dir,
        "townsmith:pricing_base",
        LIVE_PACK_PRICING_BASE_COST,
    )?;
    let mut base_world = mayor_world(&base_dir)?;
    let base_cost = placement_cost(&base_world.apply(&place(&base_hash, 0.0)))?;
    let base_checksum = base_world.checksum();
    let base_save = base_world
        .to_save_json_pretty()
        .map_err(|error| error.to_string())?;
    let base_reload = ServerWorld::from_save_json(&base_save).map_err(|error| error.to_string())?;
    let base = (base_cost - LIVE_PACK_PRICING_BASE_COST).abs() < 1e-9
        && base_reload.checksum() == base_checksum;

    let pack_dir = TempDir::new("pack")?;
    let pack_hash = write_package(
        &pack_dir,
        "townsmith:pricing_pack",
        LIVE_PACK_PRICING_BASE_COST,
    )?;
    let forged_hash = write_package(
        &pack_dir,
        "townsmith:pricing_forged",
        LIVE_PACK_PRICING_FORGED_COST,
    )?;
    let mut pack_world = mayor_world(&pack_dir)?;
    pack_world.set_runtime_content(Some(copper_runtime()?));
    let pack_cost = placement_cost(&pack_world.apply(&place(&pack_hash, 0.0)))?;
    let forged_cost = placement_cost(&pack_world.apply(&place(&forged_hash, 16.0)))?;
    let derived = (pack_cost - LIVE_PACK_PRICING_DERIVED).abs() < 1e-9
        && (forged_cost - LIVE_PACK_PRICING_DERIVED).abs() < 1e-9;
    let pack = derived && (pack_cost - LIVE_PACK_PRICING_BASE_COST).abs() > 1e-9;
    let forged = (forged_cost - LIVE_PACK_PRICING_FORGED_COST).abs() > 1e-9 && derived;

    let checksum = pack_world.checksum();
    let pack_save = pack_world
        .to_save_json_pretty()
        .map_err(|error| error.to_string())?;
    let pack_reload = ServerWorld::from_save_json(&pack_save).map_err(|error| error.to_string())?;
    if pack_reload.checksum() != checksum {
        return Err("the live-pack save/load checksum changed".to_string());
    }

    let report = LivePackPricingReport {
        base,
        pack,
        forged,
        derived,
        checksum,
    };
    if !(report.base && report.pack && report.forged && report.derived) {
        return Err(format!("pricing expectations failed: {report:?}"));
    }
    Ok(report)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn smoke_is_deterministic() {
        let first = run_live_pack_pricing_smoke().expect("first smoke");
        let second = run_live_pack_pricing_smoke().expect("second smoke");
        assert_eq!(first, second);
        assert!(first.base && first.pack && first.forged && first.derived);
    }
}
