//! Painted zoning cells on the world XZ plane.
//!
//! A zone cell is a 4 m square of intent: residential, commercial, industrial,
//! or park. Cells are painted and erased by the shell and stored per cell in
//! the world save. They are deliberately separate from [`crate::lot::Zone`]:
//! a lot is a buildable parcel, while a zone cell is the player's ground-plane
//! zoning paint.
//!
//! The store is the source of truth for a district's home/work mix. The
//! treasury consumes it through [`zone_tax_multipliers`] (D-030/D-050): each
//! cell resolves the smallest containing district policy, then residential
//! cells weight the resident side and commercial plus industrial cells weight
//! the business side. Park cells are neutral. A store with no home or work
//! cells returns `None`, so the bridge falls back to its completed-home and
//! workplace weighting.
//!
//! # Persistence
//!
//! [`ZoneStore::attach_to_world_save`] adds one optional `zones` object only
//! when the store is non-empty. A world without zones therefore keeps its
//! previous JSON bytes and checksums. The object is `{ format_version, seed,
//! cells }` with cells sorted by `(x, z)`; the FNV-1a checksum is computed over
//! that canonical JSON.

use std::collections::{BTreeMap, BTreeSet};
use std::error::Error;
use std::fmt;

use serde::{Deserialize, Serialize};

use crate::placement::MAX_WORLD_COORD_M;
use crate::policy::DistrictPolicyStore;
use crate::settlement::SettlementStore;
use crate::traffic::{fnv1a_feed, FNV_OFFSET_BASIS};

/// Current zone save format.
pub const ZONE_FORMAT_VERSION: u16 = 1;

/// Edge length of one painted zone cell in metres.
///
/// The 4 m cell is coarser than the 1 m terrain grid so a drag paints a
/// readable parcel instead of hundreds of individual metres.
pub const ZONE_CELL_M: f32 = 4.0;

/// Largest cell coordinate representable inside the world bounds.
pub const MAX_ZONE_CELL_COORD: i32 = (MAX_WORLD_COORD_M / ZONE_CELL_M) as i32;

/// Hard cap for one zone store.
pub const MAX_ZONE_CELLS: usize = 1_000_000;

/// One painted zoning class.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ZoneKind {
    /// Housing.
    Residential,
    /// Shops, offices, and services.
    Commercial,
    /// Workshops, warehouses, and industry.
    Industrial,
    /// Public green space. Neutral for the D-050 home/work mix.
    Park,
}

impl ZoneKind {
    /// Every kind in the stable UI order.
    pub const ALL: [Self; 4] = [
        Self::Residential,
        Self::Commercial,
        Self::Industrial,
        Self::Park,
    ];

    /// Stable lowercase name used by JSON, the bridge, the legend, and docs.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Residential => "residential",
            Self::Commercial => "commercial",
            Self::Industrial => "industrial",
            Self::Park => "park",
        }
    }

    /// Parse a bridge/doc string.
    #[must_use]
    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "residential" => Some(Self::Residential),
            "commercial" => Some(Self::Commercial),
            "industrial" => Some(Self::Industrial),
            "park" => Some(Self::Park),
            _ => None,
        }
    }

    /// Whether the kind contributes to the district home (resident) side.
    #[must_use]
    pub const fn is_home(self) -> bool {
        matches!(self, Self::Residential)
    }

    /// Whether the kind contributes to the district work (business) side.
    #[must_use]
    pub const fn is_work(self) -> bool {
        matches!(self, Self::Commercial | Self::Industrial)
    }
}

/// One saved zone cell.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct ZoneCell {
    /// Cell coordinate on the world X axis. World centre is
    /// `(x + 0.5) * ZONE_CELL_M`.
    pub x: i32,
    /// Cell coordinate on the world Z axis.
    pub z: i32,
    /// Painted kind.
    pub kind: ZoneKind,
}

/// Counts of painted cells by kind.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct ZoneMix {
    /// Residential cells.
    pub residential: u64,
    /// Commercial cells.
    pub commercial: u64,
    /// Industrial cells.
    pub industrial: u64,
    /// Park cells (neutral for home/work shares).
    pub park: u64,
}

impl ZoneMix {
    /// Total painted cells of every kind.
    #[must_use]
    pub const fn total(self) -> u64 {
        self.residential + self.commercial + self.industrial + self.park
    }

    /// Cells that weight the resident tax side.
    #[must_use]
    pub const fn home_cells(self) -> u64 {
        self.residential
    }

    /// Cells that weight the business tax side.
    #[must_use]
    pub const fn work_cells(self) -> u64 {
        self.commercial + self.industrial
    }

    /// Home share of the non-park cells, `0..=1`.
    ///
    /// A mix with no home or work cells reports `0.0`.
    #[must_use]
    pub fn home_share(self) -> f64 {
        let denominator = self.home_cells() + self.work_cells();
        if denominator == 0 {
            0.0
        } else {
            self.home_cells() as f64 / denominator as f64
        }
    }

    /// Work share of the non-park cells, `0..=1`.
    ///
    /// A mix with no home or work cells reports `0.0`.
    #[must_use]
    pub fn work_share(self) -> f64 {
        let denominator = self.home_cells() + self.work_cells();
        if denominator == 0 {
            0.0
        } else {
            self.work_cells() as f64 / denominator as f64
        }
    }
}

/// A zoning paint or persistence failure.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ZoneError {
    /// A cell coordinate is outside ±[`MAX_ZONE_CELL_COORD`].
    CoordinateOutOfRange {
        /// Cell coordinate.
        x: i32,
        /// Cell coordinate.
        z: i32,
    },
    /// The store already holds [`MAX_ZONE_CELLS`] cells.
    TooMany,
    /// A loaded save repeats one cell coordinate.
    DuplicateCell {
        /// Cell coordinate.
        x: i32,
        /// Cell coordinate.
        z: i32,
    },
    /// A loaded save has an unknown format version.
    UnsupportedVersion {
        /// Rejected version.
        version: u16,
    },
    /// The zones belong to another world seed.
    SeedMismatch {
        /// Seed the caller expects.
        expected: u64,
        /// Seed found in the object.
        found: u64,
    },
    /// The JSON could not be parsed or the envelope is not an object.
    InvalidJson(String),
}

impl ZoneError {
    /// Stable machine-readable code for the bridge and smoke output.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            Self::CoordinateOutOfRange { .. } => "zone_coordinate_out_of_range",
            Self::TooMany => "zone_too_many",
            Self::DuplicateCell { .. } => "zone_duplicate_cell",
            Self::UnsupportedVersion { .. } => "zone_unsupported_version",
            Self::SeedMismatch { .. } => "seed_mismatch",
            Self::InvalidJson(_) => "invalid_zones",
        }
    }
}

impl fmt::Display for ZoneError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::CoordinateOutOfRange { x, z } => write!(
                formatter,
                "zone cell ({x}, {z}) is outside ±{MAX_ZONE_CELL_COORD}"
            ),
            Self::TooMany => write!(
                formatter,
                "zone store limit of {MAX_ZONE_CELLS} cells reached"
            ),
            Self::DuplicateCell { x, z } => {
                write!(formatter, "duplicate zone cell ({x}, {z})")
            }
            Self::UnsupportedVersion { version } => {
                write!(formatter, "unsupported zone format version {version}")
            }
            Self::SeedMismatch { expected, found } => {
                write!(
                    formatter,
                    "zones use seed {found} but this world is {expected}"
                )
            }
            Self::InvalidJson(message) => write!(formatter, "invalid zone JSON: {message}"),
        }
    }
}

impl Error for ZoneError {}

/// Canonical save shape. The in-memory map is flattened in `(x, z)` order.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
struct ZoneSave {
    format_version: u16,
    seed: u64,
    cells: Vec<ZoneCell>,
}

/// Painted zone cells for one world.
///
/// The map is keyed by `(x, z)` and iterates in coordinate order, so every
/// serialization and checksum is deterministic.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ZoneStore {
    /// Save format version.
    pub format_version: u16,
    /// World seed these cells belong to.
    pub seed: u64,
    cells: BTreeMap<(i32, i32), ZoneKind>,
}

impl ZoneStore {
    /// Create an empty store for one world seed.
    #[must_use]
    pub const fn new(seed: u64) -> Self {
        Self {
            format_version: ZONE_FORMAT_VERSION,
            seed,
            cells: BTreeMap::new(),
        }
    }

    /// Number of painted cells.
    #[must_use]
    pub fn count(&self) -> usize {
        self.cells.len()
    }

    /// Whether no cells are painted.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.cells.is_empty()
    }

    /// Painted kind at one cell.
    #[must_use]
    pub fn kind_at(&self, x: i32, z: i32) -> Option<ZoneKind> {
        self.cells.get(&(x, z)).copied()
    }

    /// Iterate every painted cell in `(x, z)` order.
    pub fn iter_cells(&self) -> impl Iterator<Item = (i32, i32, ZoneKind)> + '_ {
        self.cells.iter().map(|(&(x, z), &kind)| (x, z, kind))
    }

    /// Counts by kind.
    #[must_use]
    pub fn mix(&self) -> ZoneMix {
        let mut mix = ZoneMix::default();
        for kind in self.cells.values() {
            match kind {
                ZoneKind::Residential => mix.residential += 1,
                ZoneKind::Commercial => mix.commercial += 1,
                ZoneKind::Industrial => mix.industrial += 1,
                ZoneKind::Park => mix.park += 1,
            }
        }
        mix
    }

    /// Counts inside one inclusive circle on the world XZ plane.
    ///
    /// A non-finite centre or radius, or a radius above
    /// [`MAX_WORLD_COORD_M`], returns [`ZoneMix::default`].
    #[must_use]
    pub fn mix_in_circle(&self, center: [f32; 2], radius_m: f32) -> ZoneMix {
        if !center.iter().all(|value| value.is_finite())
            || !radius_m.is_finite()
            || !(0.0..=MAX_WORLD_COORD_M).contains(&radius_m)
        {
            return ZoneMix::default();
        }
        let radius = f64::from(radius_m);
        let radius_sq = radius * radius;
        let mut mix = ZoneMix::default();
        for (&(x, z), &kind) in &self.cells {
            let [cx, cz] = cell_center_world(x, z);
            let dx = f64::from(cx) - f64::from(center[0]);
            let dz = f64::from(cz) - f64::from(center[1]);
            if dx * dx + dz * dz > radius_sq {
                continue;
            }
            match kind {
                ZoneKind::Residential => mix.residential += 1,
                ZoneKind::Commercial => mix.commercial += 1,
                ZoneKind::Industrial => mix.industrial += 1,
                ZoneKind::Park => mix.park += 1,
            }
        }
        mix
    }

    /// Paint every listed cell with `kind`.
    ///
    /// Duplicate input cells collapse to one. Every coordinate is validated
    /// before the first write, so a rejected batch changes nothing. Returns
    /// the number of unique cells applied.
    pub fn paint(&mut self, cells: &[[i32; 2]], kind: ZoneKind) -> Result<usize, ZoneError> {
        let unique: BTreeSet<(i32, i32)> = cells.iter().map(|[x, z]| (*x, *z)).collect();
        for &(x, z) in &unique {
            validate_cell(x, z)?;
        }
        let additions = unique
            .iter()
            .filter(|cell| !self.cells.contains_key(cell))
            .count();
        if self.cells.len() + additions > MAX_ZONE_CELLS {
            return Err(ZoneError::TooMany);
        }
        for (x, z) in &unique {
            self.cells.insert((*x, *z), kind);
        }
        Ok(unique.len())
    }

    /// Erase every listed cell.
    ///
    /// Every coordinate is validated before the first removal. Cells that
    /// were not painted are ignored. Returns the number of cells removed.
    pub fn erase(&mut self, cells: &[[i32; 2]]) -> Result<usize, ZoneError> {
        for &[x, z] in cells {
            validate_cell(x, z)?;
        }
        let mut removed = 0;
        for &[x, z] in cells {
            if self.cells.remove(&(x, z)).is_some() {
                removed += 1;
            }
        }
        Ok(removed)
    }

    /// Remove every cell and keep the seed.
    pub fn clear(&mut self) {
        self.cells.clear();
    }

    /// Canonical pretty JSON for this store.
    pub fn to_json_pretty(&self) -> Result<String, ZoneError> {
        serde_json::to_string_pretty(&self.save_shape())
            .map_err(|error| ZoneError::InvalidJson(error.to_string()))
    }

    fn save_shape(&self) -> ZoneSave {
        ZoneSave {
            format_version: self.format_version,
            seed: self.seed,
            cells: self
                .cells
                .iter()
                .map(|(&(x, z), &kind)| ZoneCell { x, z, kind })
                .collect(),
        }
    }

    /// Parse and validate a store from its own canonical JSON.
    pub fn from_json(json: &str) -> Result<Self, ZoneError> {
        let save: ZoneSave = serde_json::from_str(json)
            .map_err(|error| ZoneError::InvalidJson(error.to_string()))?;
        Self::from_save(save)
    }

    fn from_save(save: ZoneSave) -> Result<Self, ZoneError> {
        if save.format_version != ZONE_FORMAT_VERSION {
            return Err(ZoneError::UnsupportedVersion {
                version: save.format_version,
            });
        }
        if save.cells.len() > MAX_ZONE_CELLS {
            return Err(ZoneError::TooMany);
        }
        let mut cells = BTreeMap::new();
        for cell in save.cells {
            validate_cell(cell.x, cell.z)?;
            if cells.insert((cell.x, cell.z), cell.kind).is_some() {
                return Err(ZoneError::DuplicateCell {
                    x: cell.x,
                    z: cell.z,
                });
            }
        }
        Ok(Self {
            format_version: save.format_version,
            seed: save.seed,
            cells,
        })
    }

    /// Validate the store without a world envelope.
    pub fn validate(&self) -> Result<(), ZoneError> {
        if self.format_version != ZONE_FORMAT_VERSION {
            return Err(ZoneError::UnsupportedVersion {
                version: self.format_version,
            });
        }
        if self.cells.len() > MAX_ZONE_CELLS {
            return Err(ZoneError::TooMany);
        }
        for &(x, z) in self.cells.keys() {
            validate_cell(x, z)?;
        }
        Ok(())
    }

    /// Stable FNV-1a checksum over the canonical JSON.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let bytes =
            serde_json::to_vec(&self.save_shape()).expect("zone store serialization cannot fail");
        let mut hash = FNV_OFFSET_BASIS;
        for byte in bytes {
            fnv1a_feed(&mut hash, u64::from(byte));
        }
        hash
    }

    /// Add the optional `zones` object to one already-parsed world save.
    ///
    /// - An empty store returns `json` unchanged, so a world without zones
    ///   keeps byte-identical JSON and checksums.
    /// - A store for another seed, an invalid store, a non-object envelope,
    ///   or a serialization failure is rejected without writing.
    pub fn attach_to_world_save(&self, json: &str, seed: u64) -> Result<String, ZoneError> {
        if self.seed != seed {
            return Err(ZoneError::SeedMismatch {
                expected: seed,
                found: self.seed,
            });
        }
        self.validate()?;
        if self.cells.is_empty() {
            return Ok(json.to_string());
        }
        let mut value: serde_json::Value = serde_json::from_str(json)
            .map_err(|error| ZoneError::InvalidJson(error.to_string()))?;
        if !value.is_object() {
            return Err(ZoneError::InvalidJson(
                "the world save is not a JSON object".to_string(),
            ));
        }
        value["zones"] = serde_json::to_value(self.save_shape())
            .map_err(|error| ZoneError::InvalidJson(error.to_string()))?;
        serde_json::to_string_pretty(&value)
            .map_err(|error| ZoneError::InvalidJson(error.to_string()))
    }

    /// Read the optional `zones` object from a world save.
    ///
    /// A save without the object loads as `None`. A malformed or invalid
    /// object, or one for another world seed, is rejected so a failed load
    /// never installs a partial store.
    pub fn from_world_save(json: &str, expected_seed: u64) -> Result<Option<Self>, ZoneError> {
        let value: serde_json::Value = serde_json::from_str(json)
            .map_err(|error| ZoneError::InvalidJson(error.to_string()))?;
        if !value.is_object() {
            return Err(ZoneError::InvalidJson(
                "the world save is not a JSON object".to_string(),
            ));
        }
        let Some(raw) = value.get("zones") else {
            return Ok(None);
        };
        let save: ZoneSave = serde_json::from_value(raw.clone())
            .map_err(|error| ZoneError::InvalidJson(error.to_string()))?;
        let store = Self::from_save(save)?;
        if store.seed != expected_seed {
            return Err(ZoneError::SeedMismatch {
                expected: expected_seed,
                found: store.seed,
            });
        }
        Ok(Some(store))
    }
}

/// Painted-zone counts attributed to one settlement.
///
/// Produced by [`zone_mix_by_settlement`]; the settlement id always refers to
/// a record in the [`SettlementStore`] used for the query.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SettlementZoneMix {
    /// Owning settlement id.
    pub settlement_id: u64,
    /// Painted cells attributed to the settlement by cell centre.
    pub mix: ZoneMix,
}

/// Attribute every painted zone cell to a settlement and return per-settlement
/// mixes in ascending settlement id order.
///
/// One entry is emitted for every settlement in `settlements`, including a
/// settlement with no attributed cells (its mix is [`ZoneMix::default`]). Each
/// cell is attributed through its world-space centre rounded to the nearest
/// whole metre and resolved with [`SettlementStore::owner_at`]: nearest
/// containing settlement, lower id on an exact tie. Cells outside every
/// settlement are omitted here and remain part of [`ZoneStore::mix`]. This
/// function is read-only and allocates no save state.
#[must_use]
pub fn zone_mix_by_settlement(
    zones: &ZoneStore,
    settlements: &SettlementStore,
) -> Vec<SettlementZoneMix> {
    let mut mixes: BTreeMap<u64, ZoneMix> = settlements
        .settlements()
        .iter()
        .map(|settlement| (settlement.id, ZoneMix::default()))
        .collect();
    for (&(x, z), &kind) in &zones.cells {
        let [cx, cz] = cell_center_world(x, z);
        let Some(settlement) = settlements.owner_at(cx.round() as i32, cz.round() as i32) else {
            continue;
        };
        if let Some(mix) = mixes.get_mut(&settlement.id) {
            add_cell(mix, kind);
        }
    }
    mixes
        .into_iter()
        .map(|(settlement_id, mix)| SettlementZoneMix { settlement_id, mix })
        .collect()
}

fn add_cell(mix: &mut ZoneMix, kind: ZoneKind) {
    match kind {
        ZoneKind::Residential => mix.residential += 1,
        ZoneKind::Commercial => mix.commercial += 1,
        ZoneKind::Industrial => mix.industrial += 1,
        ZoneKind::Park => mix.park += 1,
    }
}

/// World-space centre of one zone cell.
#[must_use]
pub fn cell_center_world(x: i32, z: i32) -> [f32; 2] {
    [
        (x as f32 + 0.5) * ZONE_CELL_M,
        (z as f32 + 0.5) * ZONE_CELL_M,
    ]
}

/// Cell coordinate containing a world XZ point.
///
/// Non-finite points return `None`.
#[must_use]
pub fn cell_at_world(point: [f32; 2]) -> Option<[i32; 2]> {
    if !point.iter().all(|value| value.is_finite()) {
        return None;
    }
    let x = (point[0] / ZONE_CELL_M).floor();
    let z = (point[1] / ZONE_CELL_M).floor();
    if x < i32::MIN as f32 || x > i32::MAX as f32 || z < i32::MIN as f32 || z > i32::MAX as f32 {
        return None;
    }
    Some([x as i32, z as i32])
}

fn validate_cell(x: i32, z: i32) -> Result<(), ZoneError> {
    if x.unsigned_abs() > MAX_ZONE_CELL_COORD as u32
        || z.unsigned_abs() > MAX_ZONE_CELL_COORD as u32
    {
        return Err(ZoneError::CoordinateOutOfRange { x, z });
    }
    Ok(())
}

/// District tax multipliers weighted by painted zone cells (D-030/D-050).
///
/// Each painted cell resolves the smallest containing policy through
/// [`DistrictPolicyStore::policy_at`], exactly like the existing effect layer,
/// and applies that policy's effective per-zone rate for the side the cell
/// weights:
/// [`crate::policy::DistrictPolicy::resident_tax_multiplier`] or
/// [`crate::policy::DistrictPolicy::business_tax_multiplier`]. A cell outside every circle
/// contributes the neutral multiplier `1.0`, so a zone-painted city never
/// loses the "outside has no district tax" rule.
///
/// - Residential cells weight the resident side.
/// - Commercial and industrial cells weight the business side.
/// - Park cells are neutral and contribute to neither side.
///
/// Returns `None` when the store has no home or work cells (an empty store, or
/// parks only). A side with no cells stays neutral `1.0` while the other side
/// keeps its weighted value. Results are unrounded.
#[must_use]
pub fn zone_tax_multipliers(
    zones: &ZoneStore,
    policies: &DistrictPolicyStore,
) -> Option<(f64, f64)> {
    let mut home_cells = 0_u64;
    let mut work_cells = 0_u64;
    let mut home_sum = 0.0_f64;
    let mut work_sum = 0.0_f64;
    for (&(x, z), &kind) in &zones.cells {
        if !kind.is_home() && !kind.is_work() {
            continue;
        }
        let [cx, cz] = cell_center_world(x, z);
        let is_home = kind.is_home();
        let multiplier = policies.policy_at([cx, cz]).map_or(1.0, |policy| {
            let multiplier = if is_home {
                policy.resident_tax_multiplier()
            } else {
                policy.business_tax_multiplier()
            };
            f64::from(multiplier)
        });
        if is_home {
            home_cells += 1;
            home_sum += multiplier;
        } else {
            work_cells += 1;
            work_sum += multiplier;
        }
    }
    if home_cells == 0 && work_cells == 0 {
        return None;
    }
    let resident = if home_cells == 0 {
        1.0
    } else {
        home_sum / home_cells as f64
    };
    let business = if work_cells == 0 {
        1.0
    } else {
        work_sum / work_cells as f64
    };
    Some((resident, business))
}

#[cfg(test)]
mod tests {
    use std::collections::BTreeSet;

    use super::*;
    use crate::economy::{Economy, InfrastructureCosts, PolicyTaxWeights, DAY_SECONDS};
    use crate::policy::{DistrictPolicyRequest, DistrictPolicyStore, ZoneTaxRates};

    fn policy_request(
        name: &str,
        x: f32,
        z: f32,
        radius_m: f32,
        tax: f32,
    ) -> DistrictPolicyRequest {
        DistrictPolicyRequest {
            name: name.to_string(),
            center: [x, z],
            radius_m,
            tax_multiplier: tax,
            service_funding: 1.0,
            construction_allowed: true,
            blueprint_allowlist: BTreeSet::new(),
        }
    }

    fn store_with_cells() -> ZoneStore {
        let mut store = ZoneStore::new(2026);
        store
            .paint(&[[0, 0], [1, 0], [2, 0], [3, 0]], ZoneKind::Residential)
            .expect("paint residential");
        store
            .paint(&[[0, 1], [1, 1]], ZoneKind::Commercial)
            .expect("paint commercial");
        store
            .paint(&[[0, 2]], ZoneKind::Industrial)
            .expect("paint industrial");
        store.paint(&[[0, 3]], ZoneKind::Park).expect("paint park");
        store
    }

    #[test]
    fn paint_and_erase_are_deterministic() {
        let mut first = ZoneStore::new(2026);
        let cells = [[0, 0], [1, 0], [2, 0], [1, 0]];
        assert_eq!(first.paint(&cells, ZoneKind::Residential), Ok(3));
        assert_eq!(first.count(), 3);
        assert_eq!(first.kind_at(1, 0), Some(ZoneKind::Residential));

        let mut second = ZoneStore::new(2026);
        second
            .paint(&[[2, 0], [0, 0], [1, 0]], ZoneKind::Residential)
            .expect("paint");
        assert_eq!(first, second);
        assert_eq!(first.checksum(), second.checksum());

        assert_eq!(first.erase(&[[1, 0], [9, 9]]), Ok(1));
        assert_eq!(first.count(), 2);
        assert_eq!(first.kind_at(1, 0), None);

        // Repainting the same cells is idempotent.
        let before = first.clone();
        first
            .paint(&[[0, 0], [2, 0]], ZoneKind::Residential)
            .expect("repaint");
        assert_eq!(first, before);
    }

    #[test]
    fn paint_rejects_bad_coordinates_atomically() {
        let mut store = ZoneStore::new(2026);
        let error = store
            .paint(
                &[[0, 0], [MAX_ZONE_CELL_COORD + 1, 0]],
                ZoneKind::Residential,
            )
            .expect_err("out of range");
        assert_eq!(error.code(), "zone_coordinate_out_of_range");
        assert!(store.is_empty());

        let error = store
            .erase(&[[MAX_ZONE_CELL_COORD + 1, 0]])
            .expect_err("out of range");
        assert_eq!(error.code(), "zone_coordinate_out_of_range");
    }

    #[test]
    fn save_load_roundtrip_preserves_cells_and_checksum() {
        let store = store_with_cells();
        let json = store.to_json_pretty().expect("json");
        let loaded = ZoneStore::from_json(&json).expect("load");
        assert_eq!(loaded, store);
        assert_eq!(loaded.checksum(), store.checksum());

        let world = r#"{"format_version":1,"seed":2026,"placements":[]}"#;
        let attached = store.attach_to_world_save(world, 2026).expect("attach");
        let restored = ZoneStore::from_world_save(&attached, 2026)
            .expect("read")
            .expect("present");
        assert_eq!(restored, store);
    }

    #[test]
    fn an_empty_store_keeps_the_world_save_byte_identical() {
        let world = r#"{"format_version":1,"seed":2026,"placements":[]}"#;
        let empty = ZoneStore::new(2026);
        assert_eq!(
            empty.attach_to_world_save(world, 2026).expect("attach"),
            world
        );
        assert_eq!(ZoneStore::from_world_save(world, 2026), Ok(None));

        let mut painted = store_with_cells();
        painted.clear();
        assert_eq!(
            painted.attach_to_world_save(world, 2026).expect("attach"),
            world
        );
    }

    #[test]
    fn save_rejects_a_foreign_seed_and_malformed_json() {
        let store = store_with_cells();
        let error = store
            .attach_to_world_save(r#"{"format_version":1,"seed":2027}"#, 2027)
            .expect_err("seed mismatch");
        assert_eq!(error.code(), "seed_mismatch");

        let world = r#"{"format_version":1,"seed":2026}"#;
        let attached = store.attach_to_world_save(world, 2026).expect("attach");
        let error = ZoneStore::from_world_save(&attached, 2027).expect_err("seed mismatch");
        assert_eq!(error.code(), "seed_mismatch");

        let error = ZoneStore::from_world_save("[]", 2026).expect_err("not an object");
        assert_eq!(error.code(), "invalid_zones");
        let error = ZoneStore::from_world_save("{", 2026).expect_err("bad json");
        assert_eq!(error.code(), "invalid_zones");
    }

    #[test]
    fn mix_is_derived_from_painted_cells() {
        let store = store_with_cells();
        let mix = store.mix();
        assert_eq!(mix.residential, 4);
        assert_eq!(mix.commercial, 2);
        assert_eq!(mix.industrial, 1);
        assert_eq!(mix.park, 1);
        assert_eq!(mix.home_cells(), 4);
        assert_eq!(mix.work_cells(), 3);
        assert_eq!(mix.total(), 8);
        assert!((mix.home_share() - 4.0 / 7.0).abs() < 1.0e-9);
        assert!((mix.work_share() - 3.0 / 7.0).abs() < 1.0e-9);

        // Cell (0, 0) is centred at (2, 2). A radius of 2 includes it alone.
        let circle = store.mix_in_circle([2.0, 2.0], 2.0);
        assert_eq!(circle.residential, 1);
        assert_eq!(circle.total(), 1);
    }

    #[test]
    fn zone_tax_multipliers_follow_the_smallest_containing_policy() {
        let mut policies = DistrictPolicyStore::new(2026);
        // Cells (0..3, 0) are centred at x = 2, 6, 10, 14 and z = 2.
        policies
            .create(&policy_request("Outer", 8.0, 2.0, 64.0, 2.0))
            .expect("outer");
        policies
            .create(&policy_request("Inner", 14.0, 2.0, 16.0, 0.5))
            .expect("inner");

        let mut zones = ZoneStore::new(2026);
        zones
            .paint(&[[0, 0], [1, 0], [2, 0], [3, 0]], ZoneKind::Residential)
            .expect("homes");
        // Work cells at (10..11, 10) sit inside the outer policy only.
        zones
            .paint(&[[10, 10], [11, 10]], ZoneKind::Commercial)
            .expect("work");

        // The outer policy is id 1, so every shared home cell resolves to its
        // multiplier even where the inner circle also contains the cell.
        let (resident, business) = zone_tax_multipliers(&zones, &policies).expect("weights");
        assert!((resident - 2.0).abs() < 1.0e-9);
        assert!((business - 2.0).abs() < 1.0e-9);

        // Removing the outer policy lets the inner multiplier apply: every
        // home cell is inside the inner circle, while both work cells are
        // outside every remaining circle and stay neutral.
        assert!(policies.remove(1));
        let (resident, business) = zone_tax_multipliers(&zones, &policies).expect("weights");
        assert!((resident - 0.5).abs() < 1.0e-9);
        assert!((business - 1.0).abs() < 1.0e-9);
    }

    #[test]
    fn zone_tax_multipliers_apply_district_zone_rates_to_painted_cells() {
        let mut policies = DistrictPolicyStore::new(2026);
        let policy = policies
            .create(&policy_request("Rates", 8.0, 2.0, 64.0, 1.0))
            .expect("policy");
        policies
            .set_zone_tax_rates(
                policy.id,
                ZoneTaxRates {
                    residential: 150,
                    commercial: 150,
                    industrial: 150,
                },
            )
            .expect("zone rates");

        let mut zones = ZoneStore::new(2026);
        zones.paint(&[[0, 0]], ZoneKind::Residential).expect("home");
        zones.paint(&[[1, 0]], ZoneKind::Commercial).expect("work");
        zones.paint(&[[2, 0]], ZoneKind::Industrial).expect("work");

        let (resident, business) = zone_tax_multipliers(&zones, &policies).expect("weights");
        assert!((resident - 1.5).abs() < 1.0e-9);
        assert!((business - 1.5).abs() < 1.0e-9);

        let weights = PolicyTaxWeights::new(resident, business).expect("valid weights");
        let costs = InfrastructureCosts::new(0.0, 0.0).expect("costs");
        let mut neutral = Economy::new(2026);
        let baseline =
            neutral.tick_with_policy_taxes(DAY_SECONDS, 100, 50, 0, costs, PolicyTaxWeights::ONE);
        let mut weighted = Economy::new(2026);
        let tick = weighted.tick_with_policy_taxes(DAY_SECONDS, 100, 50, 0, costs, weights);
        assert!((tick.income - baseline.income * 1.5).abs() < 1.0e-9);
    }

    #[test]
    fn parks_only_and_empty_stores_have_no_zone_weight() {
        let policies = DistrictPolicyStore::new(2026);
        assert_eq!(zone_tax_multipliers(&ZoneStore::new(2026), &policies), None);

        let mut parks = ZoneStore::new(2026);
        parks
            .paint(&[[0, 0], [1, 0]], ZoneKind::Park)
            .expect("parks");
        assert_eq!(zone_tax_multipliers(&parks, &policies), None);
    }

    #[test]
    fn zone_weights_scale_the_existing_treasury_expression() {
        let mut policies = DistrictPolicyStore::new(2026);
        policies
            .create(&policy_request("Homes", 2.0, 2.0, 16.0, 2.0))
            .expect("homes");
        policies
            .create(&policy_request("Work", 100.0, 2.0, 16.0, 0.5))
            .expect("work");

        let mut zones = ZoneStore::new(2026);
        zones.paint(&[[0, 0]], ZoneKind::Residential).expect("home");
        zones.paint(&[[24, 0]], ZoneKind::Commercial).expect("work");

        let (resident, business) = zone_tax_multipliers(&zones, &policies).expect("weights");
        let weights = PolicyTaxWeights::new(resident, business).expect("valid weights");
        let costs = InfrastructureCosts::new(0.0, 0.0).expect("costs");

        let mut neutral = Economy::new(2026);
        let base =
            neutral.tick_with_policy_taxes(DAY_SECONDS, 100, 50, 0, costs, PolicyTaxWeights::ONE);
        assert!((base.income - 1000.0).abs() < 1.0e-9);

        let mut weighted = Economy::new(2026);
        let tick = weighted.tick_with_policy_taxes(DAY_SECONDS, 100, 50, 0, costs, weights);
        // 100 residents * 8 * 2.0 + 50 jobs * 4 * 0.5.
        assert!((tick.income - 1700.0).abs() < 1.0e-9);
    }

    #[test]
    fn cell_helpers_are_deterministic() {
        assert_eq!(cell_center_world(0, 0), [2.0, 2.0]);
        assert_eq!(cell_center_world(-1, -1), [-2.0, -2.0]);
        assert_eq!(cell_at_world([0.0, 0.0]), Some([0, 0]));
        assert_eq!(cell_at_world([-0.01, 3.99]), Some([-1, 0]));
        assert_eq!(cell_at_world([4.0, 4.0]), Some([1, 1]));
        assert_eq!(cell_at_world([f32::NAN, 0.0]), None);
    }

    #[test]
    fn zone_mix_by_settlement_uses_cell_centre_owner_at() {
        use crate::settlement::SettlementRequest;

        fn request(name: &str, x: i32, z: i32, radius: u32) -> SettlementRequest {
            SettlementRequest {
                name: name.to_string(),
                owner: "player".to_string(),
                center: [x, z],
                radius_m: radius,
            }
        }

        let mut settlements = SettlementStore::new(2026);
        // Settlement 1 covers the cells near the origin, settlement 2 the
        // cells 60-80 m to the east, and settlement 3 has no painted cells.
        settlements
            .found(&request("Alpha", 10, 10, 16))
            .expect("alpha");
        settlements
            .found(&request("Beta", 90, 10, 16))
            .expect("beta");
        settlements
            .found(&request("Gamma", -200, -200, 16))
            .expect("gamma");

        let mut zones = ZoneStore::new(2026);
        // Cells (0..3, 0) are centred at x = 2, 6, 10, 14 and z = 2: all
        // inside Alpha. Cells near x = 20..25 are inside Beta.
        zones
            .paint(&[[0, 0], [1, 0], [2, 0], [3, 0]], ZoneKind::Residential)
            .expect("alpha homes");
        zones
            .paint(&[[0, 1], [1, 1]], ZoneKind::Commercial)
            .expect("alpha shops");
        zones.paint(&[[0, 2]], ZoneKind::Park).expect("alpha park");
        zones
            .paint(&[[20, 0], [21, 0], [22, 0]], ZoneKind::Industrial)
            .expect("beta industry");
        zones
            .paint(&[[23, 0]], ZoneKind::Residential)
            .expect("beta home");
        zones.paint(&[[20, 1]], ZoneKind::Park).expect("beta park");
        // Far outside every settlement: counted city-wide, attributed nowhere.
        zones
            .paint(&[[100, 100]], ZoneKind::Residential)
            .expect("wild");

        let mixes = zone_mix_by_settlement(&zones, &settlements);
        assert_eq!(mixes.len(), 3);
        assert_eq!(mixes[0].settlement_id, 1);
        assert_eq!(
            mixes[0].mix,
            ZoneMix {
                residential: 4,
                commercial: 2,
                industrial: 0,
                park: 1,
            }
        );
        assert_eq!(mixes[1].settlement_id, 2);
        assert_eq!(
            mixes[1].mix,
            ZoneMix {
                residential: 1,
                commercial: 0,
                industrial: 3,
                park: 1,
            }
        );
        assert_eq!(mixes[2].settlement_id, 3);
        assert_eq!(mixes[2].mix, ZoneMix::default());

        let attributed: u64 = mixes.iter().map(|entry| entry.mix.total()).sum();
        assert_eq!(attributed, 12);
        assert_eq!(zones.mix().total(), 13);
        assert_eq!(zones.mix().residential, 6);
    }
}
