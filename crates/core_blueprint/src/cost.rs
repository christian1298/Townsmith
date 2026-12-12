//! Pure placement material-cost estimation from a price table.
//!
//! The blueprint package keeps an authored `stats.material_cost` for base-only
//! worlds. When a live content pack defines unit prices, the authoritative
//! server recomputes the charge from the actual voxel counts instead of
//! trusting that authored number. This module is pure: it reads the loaded
//! volume and a caller-supplied price table, and never touches the filesystem
//! or a runtime registry.
//!
//! Numeric voxel material ids follow the live palette convention in
//! `core_city::pricing`: `0` is air and `index + 1` names a pack material in
//! sorted ID order.

use std::collections::BTreeMap;

use core_voxel::volume::ChunkPos;
use core_voxel::{MaterialId, AIR};

use crate::package::Blueprint;

/// One content material's unit price (abstract cost units per litre).
#[derive(Debug, Clone, PartialEq)]
pub struct MaterialPrice {
    /// Namespaced content id, for example `copper:copper_ore`.
    pub id: String,
    /// Price per litre. Must be finite and non-negative to be used.
    pub unit: f64,
}

/// Numeric palette material id to its content price.
pub type MaterialPriceTable = BTreeMap<MaterialId, MaterialPrice>;

/// One counted material and its resolved unit price.
#[derive(Debug, Clone, PartialEq)]
pub struct MaterialCostLine {
    /// Numeric voxel material id.
    pub material: MaterialId,
    /// Content id from the price table, or `material:<n>` when unpriced.
    pub id: String,
    /// Solid voxels (litres) carrying this material.
    pub count: u64,
    /// Validated unit price, or `None` when the table has no usable entry.
    pub unit: Option<f64>,
}

/// Result of [`estimate_material_cost`].
#[derive(Debug, Clone, PartialEq)]
pub struct CostEstimate {
    /// The blueprint's authored `stats.material_cost`.
    pub authored: f64,
    /// Sum of counted voxels times their unit prices.
    ///
    /// `None` when no price table was supplied, the table is empty, or any
    /// counted material has no usable price. Base-only callers pass `None` and
    /// keep using [`Self::authored`].
    pub derived: Option<f64>,
    /// One line per solid material, ordered by numeric material id.
    pub per_material: Vec<MaterialCostLine>,
}

/// Count solid voxels per numeric material id.
///
/// Only allocated chunks are visited, so an empty volume is O(chunks), and
/// air is never counted.
#[must_use]
pub fn count_blueprint_materials(blueprint: &Blueprint) -> BTreeMap<MaterialId, u64> {
    let config = blueprint.volume.config();
    let mut counts = BTreeMap::new();
    for chunk_z in 0..config.chunks_z {
        for chunk_y in 0..config.chunks_y {
            for chunk_x in 0..config.chunks_x {
                let Some(chunk) = blueprint
                    .volume
                    .chunk_at(ChunkPos::new(chunk_x, chunk_y, chunk_z))
                else {
                    continue;
                };
                for &material in chunk.as_slice() {
                    if material != AIR {
                        *counts.entry(material).or_insert(0u64) += 1;
                    }
                }
            }
        }
    }
    counts
}

/// Price a blueprint's volume through `prices`.
///
/// The function is total: malformed or missing table entries leave their line
/// unpriced and force `derived` to `None`; they never panic and never produce a
/// NaN or negative total. Callers decide whether to fall back to the authored
/// cost or reject the placement.
#[must_use]
pub fn estimate_material_cost(
    blueprint: &Blueprint,
    prices: Option<&MaterialPriceTable>,
) -> CostEstimate {
    let authored = blueprint.metadata.stats.material_cost;
    let counts = count_blueprint_materials(blueprint);
    let mut per_material = Vec::with_capacity(counts.len());
    let mut total = 0.0;
    let mut complete = prices.is_some_and(|table| !table.is_empty());

    for (material, count) in counts {
        let entry = prices.and_then(|table| table.get(&material));
        let usable = entry.filter(|price| price.unit.is_finite() && price.unit >= 0.0);
        if let Some(price) = usable {
            total += price.unit * count as f64;
        } else {
            complete = false;
        }
        per_material.push(MaterialCostLine {
            material,
            id: entry.map_or_else(|| format!("material:{material}"), |price| price.id.clone()),
            count,
            unit: usable.map(|price| price.unit),
        });
    }

    let derived = complete
        .then_some(total)
        .filter(|value| value.is_finite() && *value >= 0.0);
    CostEstimate {
        authored,
        derived,
        per_material,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::metadata::BlueprintMetadata;
    use core_voxel::volume::{VolumeConfig, VolumePos, VoxelVolume};

    fn blueprint_with(materials: &[(MaterialId, u64)], authored: f64) -> Blueprint {
        let mut volume =
            VoxelVolume::new(VolumeConfig::new(1, 1, 1).expect("config")).expect("volume");
        let mut x = 0u32;
        for &(material, count) in materials {
            for _ in 0..count {
                volume
                    .set_voxel(VolumePos::new(x, 0, 0), material)
                    .expect("voxel");
                x += 1;
            }
        }
        let mut metadata = BlueprintMetadata::new("test:house", "Test House");
        metadata.stats.material_cost = authored;
        Blueprint::new(metadata, volume)
    }

    fn table(entries: &[(MaterialId, &str, f64)]) -> MaterialPriceTable {
        entries
            .iter()
            .map(|&(material, id, unit)| {
                (
                    material,
                    MaterialPrice {
                        id: id.to_owned(),
                        unit,
                    },
                )
            })
            .collect()
    }

    #[test]
    fn counts_voxels_per_material_and_skips_air() {
        let blueprint = blueprint_with(&[(1, 3), (2, 2)], 0.0);
        let counts = count_blueprint_materials(&blueprint);
        assert_eq!(counts.get(&1), Some(&3));
        assert_eq!(counts.get(&2), Some(&2));
        assert!(!counts.contains_key(&AIR));
    }

    #[test]
    fn empty_or_absent_prices_leave_the_authored_cost_alone() {
        let blueprint = blueprint_with(&[(1, 3)], 1_000.0);
        for prices in [None, Some(&MaterialPriceTable::new())] {
            let estimate = estimate_material_cost(&blueprint, prices);
            assert_eq!(estimate.authored, 1_000.0);
            assert_eq!(estimate.derived, None);
            assert_eq!(estimate.per_material.len(), 1);
            assert_eq!(estimate.per_material[0].unit, None);
            assert_eq!(estimate.per_material[0].id, "material:1");
        }
    }

    #[test]
    fn prices_every_counted_material() {
        let blueprint = blueprint_with(&[(1, 3), (2, 2)], 1_000.0);
        let prices = table(&[
            (1, "copper:copper_ore", 0.06),
            (2, "copper:copper_ingot", 0.3),
        ]);
        let estimate = estimate_material_cost(&blueprint, Some(&prices));
        assert_eq!(estimate.authored, 1_000.0);
        let derived = estimate.derived.expect("derived");
        assert!((derived - (3.0 * 0.06 + 2.0 * 0.3)).abs() < 1e-9);
        assert_eq!(estimate.per_material[0].id, "copper:copper_ore");
        assert_eq!(estimate.per_material[0].count, 3);
        assert_eq!(estimate.per_material[1].id, "copper:copper_ingot");
    }

    #[test]
    fn a_missing_material_forces_derived_to_none() {
        let blueprint = blueprint_with(&[(1, 1), (2, 1)], 1_000.0);
        let prices = table(&[(1, "copper:copper_ore", 0.06)]);
        let estimate = estimate_material_cost(&blueprint, Some(&prices));
        assert_eq!(estimate.derived, None);
        assert_eq!(estimate.per_material[1].unit, None);
        assert_eq!(estimate.per_material[1].id, "material:2");
    }

    #[test]
    fn an_invalid_price_forces_derived_to_none() {
        for unit in [f64::NAN, f64::INFINITY, -1.0] {
            let blueprint = blueprint_with(&[(1, 1)], 1_000.0);
            let prices = table(&[(1, "copper:copper_ore", unit)]);
            let estimate = estimate_material_cost(&blueprint, Some(&prices));
            assert_eq!(estimate.derived, None, "unit {unit} must not price");
            assert_eq!(estimate.per_material[0].unit, None);
        }
    }

    #[test]
    fn zero_price_is_valid_and_derives_zero() {
        let blueprint = blueprint_with(&[(1, 4)], 1_000.0);
        let prices = table(&[(1, "copper:copper_ore", 0.0)]);
        let estimate = estimate_material_cost(&blueprint, Some(&prices));
        assert_eq!(estimate.derived, Some(0.0));
    }
}
