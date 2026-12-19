//! Costed terrain flatten and level brushes.
//!
//! A [`TerraformRequest`] names a circular 1 m brush over the terrain delta
//! grid. Planning is pure: it samples the current effective heights (generator
//! plus edits), validates bounds, water, completed placements, height limits,
//! and a slope budget, then returns the deterministic cell set, cut/fill
//! volumes, and cost. [`apply_terraform`] writes the changed heights through
//! [`DeltaStore`] and returns a [`TerraformUndo`] that restores the exact
//! previous delta records and checksum.
//!
//! Modes:
//!
//! - [`TerraformMode::Flatten`] sets every cell in the radius to
//!   `target_height_m` (rounded to the nearest metre).
//! - [`TerraformMode::Level`] blends every cell halfway toward the brush mean
//!   while preserving the exact integer height sum, so the mean does not move.
//!
//! The module is engine-agnostic and deterministic; it has no clock input.

use std::cmp::Ordering;

use core_world::{
    DeltaStore, TerrainPos, WorldChunkCoord, WorldError, WorldGenerator, MAX_HEIGHT_M,
    WATER_LEVEL_M,
};
use serde::{Deserialize, Serialize};

use crate::placement::{Placement, MAX_WORLD_COORD_M};

/// Largest radius accepted by the brush, in metres.
pub const MAX_TERRAFORM_RADIUS_M: f32 = 32.0;

/// Largest height variation (metres) accepted across or changed by one brush.
pub const MAX_TERRAFORM_SLOPE_M: f32 = 16.0;

/// Cost per cubic metre of cut plus fill.
pub const TERRAFORM_COST_PER_M3: f64 = 4.0;

/// Fraction of the distance to the mean moved by [`TerraformMode::Level`].
pub const LEVEL_BLEND: f64 = 0.5;

/// Stable rejection code: radius is zero, negative, non-finite, or too large.
pub const REASON_INVALID_RADIUS: &str = "invalid_radius";
/// Stable rejection code: center is non-finite or outside the world bounds.
pub const REASON_INVALID_CENTER: &str = "invalid_center";
/// Stable rejection code: target height is non-finite.
pub const REASON_INVALID_TARGET: &str = "invalid_target_height";
/// Stable rejection code: the brush would exceed the world height limits.
pub const REASON_HEIGHT_LIMIT: &str = "height_limit";
/// Stable rejection code: the brush touches water or targets underwater.
pub const REASON_WATER: &str = "water";
/// Stable rejection code: terrain or target change exceeds the slope budget.
pub const REASON_SLOPE_BUDGET: &str = "slope_budget";
/// Stable rejection code: a cell under a completed placement would change.
pub const REASON_PLACEMENT_BLOCKED: &str = "placement_blocked";
/// Stable rejection code: the radius contains no integer 1 m cells.
pub const REASON_NO_CELLS: &str = "no_cells";

/// How a brush reshapes the terrain.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TerraformMode {
    /// Set every cell in the radius to `target_height_m`.
    Flatten,
    /// Smooth every cell toward the brush mean without moving the mean.
    Level,
}

/// One terraform brush request.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct TerraformRequest {
    /// Brush center in world metres: `[x, z]`.
    pub center: [f32; 2],
    /// Brush radius in metres, `0 < radius_m <= MAX_TERRAFORM_RADIUS_M`.
    pub radius_m: f32,
    /// Target height for [`TerraformMode::Flatten`], in metres.
    ///
    /// Ignored by [`TerraformMode::Level`] except for a finite-value check.
    pub target_height_m: f32,
    /// Flatten or level.
    pub mode: TerraformMode,
}

/// Deterministic result of planning a brush.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct TerraformPlan {
    /// Whether the brush is valid and can be applied.
    pub ok: bool,
    /// Deterministic 1 m cell set inside the radius, sorted by `(z, x)`.
    pub cells: Vec<[i64; 2]>,
    /// Total volume removed, in cubic metres.
    pub cut_m3: f64,
    /// Total volume added, in cubic metres.
    pub fill_m3: f64,
    /// Cost proportional to `cut_m3 + fill_m3`.
    pub cost: f64,
    /// Stable rejection code when `ok` is false.
    pub reason: Option<String>,
}

/// Result of applying a brush, including the undo record when edits were made.
#[derive(Debug, Clone, PartialEq)]
pub struct TerraformResult {
    /// Plan that was validated and applied.
    pub plan: TerraformPlan,
    /// Exact inverse of the delta edits, or `None` when no cell changed.
    pub undo: Option<TerraformUndo>,
}

/// Exact inverse of one applied brush.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TerraformUndo {
    cells: Vec<UndoCell>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct UndoCell {
    pos: TerrainPos,
    previous: Option<u16>,
}

impl TerraformUndo {
    /// Number of delta cells that will be restored.
    #[must_use]
    pub fn cell_count(&self) -> usize {
        self.cells.len()
    }

    /// Restore the exact delta records and insertion order captured before
    /// [`apply_terraform`].
    ///
    /// # Errors
    ///
    /// Propagates [`WorldError::InvalidHeight`] if a stored height were somehow
    /// out of range; validated undo records never trigger it.
    pub fn undo(&self, deltas: &mut DeltaStore) -> Result<(), WorldError> {
        for cell in self.cells.iter().rev() {
            let coord = WorldChunkCoord::from_terrain_pos(cell.pos);
            let Some((local_x, local_z)) = coord.local_from_world(cell.pos) else {
                continue;
            };
            let (Ok(local_x), Ok(local_z)) = (u8::try_from(local_x), u8::try_from(local_z)) else {
                continue;
            };
            match cell.previous {
                Some(height) => deltas.set_height(coord, local_x, local_z, height)?,
                None => {
                    deltas.remove_height(coord, local_x, local_z);
                }
            }
        }
        Ok(())
    }

    /// Check that restoring this inverse cannot put terrain into an invalid
    /// state: no cell may restore to water or above the height limit, and a
    /// completed placement that was added after the brush may not change.
    ///
    /// Returns the same stable reason codes used by [`plan_terraform`].
    ///
    /// # Errors
    ///
    /// Returns [`REASON_WATER`], [`REASON_HEIGHT_LIMIT`], or
    /// [`REASON_PLACEMENT_BLOCKED`] when the previous state is no longer safe.
    pub fn validate_restore(
        &self,
        generator: &WorldGenerator,
        deltas: &DeltaStore,
        completed: &[Placement],
    ) -> Result<(), &'static str> {
        for cell in &self.cells {
            let current = deltas.height_at(generator, cell.pos);
            let previous = match cell.previous {
                Some(height) => height,
                None => generator.height_at(cell.pos),
            };
            if previous > MAX_HEIGHT_M {
                return Err(REASON_HEIGHT_LIMIT);
            }
            if previous <= WATER_LEVEL_M {
                return Err(REASON_WATER);
            }
            if current != previous && is_blocked(cell.pos, completed) {
                return Err(REASON_PLACEMENT_BLOCKED);
            }
        }
        Ok(())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct PlannedCell {
    pos: TerrainPos,
    old_height: u16,
    new_height: u16,
}

/// Plan a brush against a caller-supplied height sampler.
///
/// Heights returned by `height_at` are the effective heights (including delta
/// edits for a live world). `completed` lists placements whose footprints must
/// not receive terrain edits. The plan is deterministic for the same request
/// and sampler.
#[must_use]
pub fn plan_terraform(
    request: &TerraformRequest,
    height_at: impl Fn(i64, i64) -> u16,
    completed: &[Placement],
) -> TerraformPlan {
    match analyze(request, height_at, completed) {
        Ok((plan, _)) => plan,
        Err(reason) => rejected(reason),
    }
}

/// Plan and apply a brush to `deltas`, returning the plan and an undo record.
///
/// Rejected requests leave `deltas` untouched and return `plan.ok == false`
/// with `undo == None`. Changed cells are recorded in deterministic `(z, x)`
/// order.
///
/// # Errors
///
/// Propagates [`WorldError`] from the delta store write. Validated plans
/// never produce an invalid height, so this is a defensive boundary.
pub fn apply_terraform(
    request: &TerraformRequest,
    generator: &WorldGenerator,
    completed: &[Placement],
    deltas: &mut DeltaStore,
) -> Result<TerraformResult, WorldError> {
    let (plan, planned) = match analyze(
        request,
        |x, z| deltas.height_at(generator, TerrainPos::new(x, z)),
        completed,
    ) {
        Ok(value) => value,
        Err(reason) => {
            return Ok(TerraformResult {
                plan: rejected(reason),
                undo: None,
            });
        }
    };

    let mut undo_cells = Vec::new();
    for cell in planned {
        if cell.new_height == cell.old_height {
            continue;
        }
        let pos = cell.pos;
        let coord = WorldChunkCoord::from_terrain_pos(pos);
        let Some((local_x, local_z)) = coord.local_from_world(pos) else {
            continue;
        };
        let (Ok(local_x), Ok(local_z)) = (u8::try_from(local_x), u8::try_from(local_z)) else {
            continue;
        };
        let previous = deltas.delta_at(pos);
        deltas.set_height(coord, local_x, local_z, cell.new_height)?;
        undo_cells.push(UndoCell { pos, previous });
    }

    let undo = if undo_cells.is_empty() {
        None
    } else {
        Some(TerraformUndo { cells: undo_cells })
    };
    Ok(TerraformResult { plan, undo })
}

/// Smooth integer heights halfway toward their mean, preserving the exact sum.
///
/// Flooring each blended value and distributing the remaining integer metres
/// to the largest fractional remainders (ties broken by cell order) keeps
/// `sum(new) == sum(old)`, so the mean height is unchanged. Returns an empty
/// vector for an empty input.
#[must_use]
pub fn level_heights(old: &[u16]) -> Vec<u16> {
    let count = old.len();
    if count == 0 {
        return Vec::new();
    }
    let sum: i64 = old.iter().map(|&height| i64::from(height)).sum();
    let mean = sum as f64 / count as f64;

    let mut floors = Vec::with_capacity(count);
    let mut remainders = Vec::with_capacity(count);
    let mut floor_sum = 0i64;
    for &height in old {
        let ideal = f64::from(height) + (mean - f64::from(height)) * LEVEL_BLEND;
        let floor = ideal.floor();
        floors.push(floor as i64);
        remainders.push(ideal - floor);
        floor_sum += floor as i64;
    }

    let mut order: Vec<usize> = (0..count).collect();
    order.sort_by(|&a, &b| {
        remainders[b]
            .partial_cmp(&remainders[a])
            .unwrap_or(Ordering::Equal)
            .then_with(|| a.cmp(&b))
    });
    let mut remaining = sum - floor_sum;
    if remaining > 0 {
        for &index in &order {
            if remaining == 0 {
                break;
            }
            floors[index] += 1;
            remaining -= 1;
        }
    } else if remaining < 0 {
        for &index in order.iter().rev() {
            if remaining == 0 {
                break;
            }
            floors[index] -= 1;
            remaining += 1;
        }
    }

    floors
        .into_iter()
        .map(|height| height.clamp(1, i64::from(MAX_HEIGHT_M)) as u16)
        .collect()
}

fn analyze(
    request: &TerraformRequest,
    height_at: impl Fn(i64, i64) -> u16,
    completed: &[Placement],
) -> Result<(TerraformPlan, Vec<PlannedCell>), &'static str> {
    let target = validate_request(request)?;
    let positions = sample_cells(request)?;

    let mut old_heights = Vec::with_capacity(positions.len());
    let mut min_height = u16::MAX;
    let mut max_height = 0u16;
    for &pos in &positions {
        let height = height_at(pos.x, pos.z);
        if height > MAX_HEIGHT_M {
            return Err(REASON_HEIGHT_LIMIT);
        }
        if height <= WATER_LEVEL_M {
            return Err(REASON_WATER);
        }
        if is_blocked(pos, completed) {
            return Err(REASON_PLACEMENT_BLOCKED);
        }
        min_height = min_height.min(height);
        max_height = max_height.max(height);
        old_heights.push(height);
    }

    let new_heights: Vec<u16> = match request.mode {
        TerraformMode::Flatten => {
            let target = target.expect("flatten validates a target height");
            vec![target; old_heights.len()]
        }
        TerraformMode::Level => level_heights(&old_heights),
    };

    if new_heights.iter().any(|&height| height > MAX_HEIGHT_M) {
        return Err(REASON_HEIGHT_LIMIT);
    }
    if f64::from(max_height - min_height) > f64::from(MAX_TERRAFORM_SLOPE_M) {
        return Err(REASON_SLOPE_BUDGET);
    }
    if request.mode == TerraformMode::Flatten {
        let flatten_target = target.expect("flatten validates a target height");
        let max_change = old_heights
            .iter()
            .map(|&height| i64::from(height).abs_diff(i64::from(flatten_target)))
            .max()
            .unwrap_or(0);
        if max_change as f64 > f64::from(MAX_TERRAFORM_SLOPE_M) {
            return Err(REASON_SLOPE_BUDGET);
        }
    }

    let mut cut = 0u64;
    let mut fill = 0u64;
    let mut planned = Vec::with_capacity(positions.len());
    let mut cells = Vec::with_capacity(positions.len());
    for ((&pos, &old_height), &new_height) in positions
        .iter()
        .zip(old_heights.iter())
        .zip(new_heights.iter())
    {
        if old_height > new_height {
            cut += u64::from(old_height - new_height);
        } else {
            fill += u64::from(new_height - old_height);
        }
        planned.push(PlannedCell {
            pos,
            old_height,
            new_height,
        });
        cells.push([pos.x, pos.z]);
    }
    let cut_m3 = cut as f64;
    let fill_m3 = fill as f64;
    let cost = (cut_m3 + fill_m3) * TERRAFORM_COST_PER_M3;
    let plan = TerraformPlan {
        ok: true,
        cells,
        cut_m3,
        fill_m3,
        cost,
        reason: None,
    };
    Ok((plan, planned))
}

fn validate_request(request: &TerraformRequest) -> Result<Option<u16>, &'static str> {
    if !request.radius_m.is_finite()
        || request.radius_m <= 0.0
        || request.radius_m > MAX_TERRAFORM_RADIUS_M
    {
        return Err(REASON_INVALID_RADIUS);
    }
    if !validate_center(request) {
        return Err(REASON_INVALID_CENTER);
    }
    if !request.target_height_m.is_finite() {
        return Err(REASON_INVALID_TARGET);
    }
    if request.mode == TerraformMode::Flatten {
        let rounded = request.target_height_m.round();
        if rounded < 1.0 || rounded > f32::from(MAX_HEIGHT_M) {
            return Err(REASON_HEIGHT_LIMIT);
        }
        if rounded <= f32::from(WATER_LEVEL_M) {
            return Err(REASON_WATER);
        }
        Ok(Some(rounded as u16))
    } else {
        Ok(None)
    }
}

fn validate_center(request: &TerraformRequest) -> bool {
    let [center_x, center_z] = request.center;
    if !center_x.is_finite() || !center_z.is_finite() {
        return false;
    }
    let limit = f64::from(MAX_WORLD_COORD_M);
    let radius = f64::from(request.radius_m);
    f64::from(center_x).abs() + radius <= limit && f64::from(center_z).abs() + radius <= limit
}

fn sample_cells(request: &TerraformRequest) -> Result<Vec<TerrainPos>, &'static str> {
    let center_x = f64::from(request.center[0]);
    let center_z = f64::from(request.center[1]);
    let radius = f64::from(request.radius_m);
    let min_x = (center_x - radius).floor() as i64;
    let max_x = (center_x + radius).ceil() as i64;
    let min_z = (center_z - radius).floor() as i64;
    let max_z = (center_z + radius).ceil() as i64;
    let radius_sq = radius * radius;

    let mut cells = Vec::new();
    for z in min_z..=max_z {
        let dz = z as f64 - center_z;
        for x in min_x..=max_x {
            let dx = x as f64 - center_x;
            if dx * dx + dz * dz <= radius_sq {
                cells.push(TerrainPos::new(x, z));
            }
        }
    }
    if cells.is_empty() {
        Err(REASON_NO_CELLS)
    } else {
        Ok(cells)
    }
}

fn is_blocked(pos: TerrainPos, completed: &[Placement]) -> bool {
    completed.iter().any(|placement| {
        let min_x = (placement.center[0] - placement.footprint_m[0] * 0.5).floor() as i64;
        let max_x = (placement.center[0] + placement.footprint_m[0] * 0.5).ceil() as i64;
        let min_z = (placement.center[2] - placement.footprint_m[1] * 0.5).floor() as i64;
        let max_z = (placement.center[2] + placement.footprint_m[1] * 0.5).ceil() as i64;
        pos.x >= min_x
            && pos.x < max_x.max(min_x + 1)
            && pos.z >= min_z
            && pos.z < max_z.max(min_z + 1)
    })
}

fn rejected(reason: &'static str) -> TerraformPlan {
    TerraformPlan {
        ok: false,
        cells: Vec::new(),
        cut_m3: 0.0,
        fill_m3: 0.0,
        cost: 0.0,
        reason: Some(reason.to_owned()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::placement::{PlacementPlan, PlacementRequest};

    const FLAT: u16 = 40;

    fn request(
        center: [f32; 2],
        radius_m: f32,
        target_height_m: f32,
        mode: TerraformMode,
    ) -> TerraformRequest {
        TerraformRequest {
            center,
            radius_m,
            target_height_m,
            mode,
        }
    }

    fn flat(height: u16) -> impl Fn(i64, i64) -> u16 {
        move |_, _| height
    }

    fn completed_placement(center_x: f32, center_z: f32, footprint: [f32; 2]) -> Placement {
        let request = PlacementRequest {
            blueprint_id: "local:terraform_test".to_owned(),
            blueprint_hash:
                "blake3:abababababababababababababababababababababababababababababababab".to_owned(),
            blueprint_path: "test.tsbp".to_owned(),
            name: "Test house".to_owned(),
            bounds_m: [footprint[0], 4.0, footprint[1]],
            center_x,
            center_z,
            rotation_deg: 0,
            material_cost: 10.0,
            resident_capacity: 2,
            job_slots: 0,
            solid_voxels: 8,
            structure: None,
        };
        let plan = PlacementPlan {
            center: [center_x, f32::from(FLAT), center_z],
            rotation_deg: 0,
            footprint_m: footprint,
            foundation_m: 0.0,
        };
        Placement::from_request(1, &request, plan)
    }

    fn valid_request(generator: &WorldGenerator, mode: TerraformMode) -> TerraformRequest {
        for z in (-512..=512).step_by(16) {
            for x in (-512..=512).step_by(16) {
                let height = generator.height_at(TerrainPos::new(x, z));
                if height <= WATER_LEVEL_M + 2 || height >= MAX_HEIGHT_M - 4 {
                    continue;
                }
                let target_height_m = match mode {
                    TerraformMode::Flatten => f32::from(height) + 2.0,
                    TerraformMode::Level => 0.0,
                };
                let candidate = request([x as f32, z as f32], 4.0, target_height_m, mode);
                let plan = plan_terraform(
                    &candidate,
                    |cx, cz| generator.height_at(TerrainPos::new(cx, cz)),
                    &[],
                );
                if plan.ok {
                    return candidate;
                }
            }
        }
        panic!("no valid terraform site near origin");
    }

    #[test]
    fn cell_set_is_deterministic_and_sorted() {
        let plan = plan_terraform(
            &request([0.0, 0.0], 1.0, 41.0, TerraformMode::Flatten),
            flat(FLAT),
            &[],
        );
        assert!(plan.ok);
        assert_eq!(plan.cells, vec![[0, -1], [-1, 0], [0, 0], [1, 0], [0, 1]]);
    }

    #[test]
    fn flatten_sets_exact_heights() {
        let generator = WorldGenerator::new(2026);
        let request = valid_request(&generator, TerraformMode::Flatten);
        let target = request.target_height_m.round() as u16;
        let mut deltas = DeltaStore::new();
        let result = apply_terraform(&request, &generator, &[], &mut deltas).expect("apply");
        assert!(result.plan.ok);
        assert!(result.undo.is_some());
        assert!(!deltas.is_empty());
        for cell in &result.plan.cells {
            let pos = TerrainPos::new(cell[0], cell[1]);
            assert_eq!(deltas.height_at(&generator, pos), target);
        }
    }

    #[test]
    fn level_smooths_without_moving_the_mean() {
        let old = [30u16, 34, 38, 42, 46];
        let new = level_heights(&old);
        assert_eq!(new.len(), old.len());
        let old_sum: u32 = old.iter().map(|&height| u32::from(height)).sum();
        let new_sum: u32 = new.iter().map(|&height| u32::from(height)).sum();
        assert_eq!(new_sum, old_sum, "mean height is preserved exactly");

        let old_spread = old.iter().max().unwrap() - old.iter().min().unwrap();
        let new_spread = new.iter().max().unwrap() - new.iter().min().unwrap();
        assert!(
            new_spread < old_spread,
            "level moves every cell toward the mean"
        );
        for (before, after) in old.iter().zip(new.iter()) {
            assert!(*after >= 30 && *after <= 46);
            assert!(
                (*after as i32 - 38).abs() <= (*before as i32 - 38).abs(),
                "each cell moves toward the mean"
            );
        }
        // A flat area is unchanged.
        assert_eq!(level_heights(&[37; 9]), vec![37; 9]);
        assert!(level_heights(&[]).is_empty());
    }

    #[test]
    fn level_plan_conserves_volume_and_smooths_terrain() {
        let heights: Vec<u16> = (0..25).map(|index| 30 + (index % 11) as u16).collect();
        let plan = plan_terraform(
            &request([0.0, 0.0], 5.0, 0.0, TerraformMode::Level),
            |x, z| {
                let index = ((z + 5) * 11 + (x + 5)).rem_euclid(25) as usize;
                heights[index]
            },
            &[],
        );
        assert!(plan.ok, "{:?}", plan.reason);
        assert!(plan.cut_m3 > 0.0);
        assert_eq!(
            plan.cut_m3, plan.fill_m3,
            "level redistributes volume without adding or removing it"
        );
        assert!((plan.cost - (plan.cut_m3 + plan.fill_m3) * TERRAFORM_COST_PER_M3).abs() < 1e-9);
    }

    #[test]
    fn level_apply_preserves_mean_and_lowers_variance() {
        let generator = WorldGenerator::new(2026);
        let request = valid_request(&generator, TerraformMode::Level);
        let before: Vec<u16> = plan_terraform(
            &request,
            |x, z| generator.height_at(TerrainPos::new(x, z)),
            &[],
        )
        .cells
        .iter()
        .map(|cell| generator.height_at(TerrainPos::new(cell[0], cell[1])))
        .collect();
        let mut deltas = DeltaStore::new();
        let result = apply_terraform(&request, &generator, &[], &mut deltas).expect("apply");
        assert!(result.plan.ok);
        let after: Vec<u16> = result
            .plan
            .cells
            .iter()
            .map(|cell| deltas.height_at(&generator, TerrainPos::new(cell[0], cell[1])))
            .collect();
        let before_sum: u64 = before.iter().map(|&height| u64::from(height)).sum();
        let after_sum: u64 = after.iter().map(|&height| u64::from(height)).sum();
        assert_eq!(before_sum, after_sum);
        let variance = |values: &[u16]| {
            let mean = values.iter().map(|&v| f64::from(v)).sum::<f64>() / values.len() as f64;
            values
                .iter()
                .map(|&v| {
                    let delta = f64::from(v) - mean;
                    delta * delta
                })
                .sum::<f64>()
        };
        assert!(variance(&after) <= variance(&before));
    }

    #[test]
    fn water_is_rejected() {
        let wet = plan_terraform(
            &request([0.0, 0.0], 4.0, 40.0, TerraformMode::Flatten),
            flat(WATER_LEVEL_M),
            &[],
        );
        assert!(!wet.ok);
        assert_eq!(wet.reason.as_deref(), Some(REASON_WATER));
        assert!(wet.cells.is_empty());

        let underwater_target = plan_terraform(
            &request(
                [0.0, 0.0],
                4.0,
                f32::from(WATER_LEVEL_M),
                TerraformMode::Flatten,
            ),
            flat(FLAT),
            &[],
        );
        assert!(!underwater_target.ok);
        assert_eq!(underwater_target.reason.as_deref(), Some(REASON_WATER));
    }

    #[test]
    fn completed_placements_block_edits() {
        let block = completed_placement(0.0, 0.0, [4.0, 4.0]);
        let blocked = plan_terraform(
            &request([0.0, 0.0], 6.0, 41.0, TerraformMode::Flatten),
            flat(FLAT),
            std::slice::from_ref(&block),
        );
        assert!(!blocked.ok);
        assert_eq!(blocked.reason.as_deref(), Some(REASON_PLACEMENT_BLOCKED));
        assert!(blocked.cells.is_empty());

        let clear = plan_terraform(
            &request([30.0, 30.0], 4.0, 41.0, TerraformMode::Flatten),
            flat(FLAT),
            std::slice::from_ref(&block),
        );
        assert!(clear.ok, "{:?}", clear.reason);
    }

    #[test]
    fn cost_is_proportional_and_monotonic() {
        let small = plan_terraform(
            &request([0.0, 0.0], 4.0, 42.0, TerraformMode::Flatten),
            flat(FLAT),
            &[],
        );
        let deeper = plan_terraform(
            &request([0.0, 0.0], 4.0, 44.0, TerraformMode::Flatten),
            flat(FLAT),
            &[],
        );
        let wider = plan_terraform(
            &request([0.0, 0.0], 5.0, 42.0, TerraformMode::Flatten),
            flat(FLAT),
            &[],
        );
        assert!(small.ok);
        assert!(deeper.ok);
        assert!(wider.ok);
        assert!(small.cost > 0.0);
        assert!(deeper.cost > small.cost);
        assert!(wider.cost > small.cost);
        assert_eq!(small.cut_m3, 0.0);
        assert_eq!(small.fill_m3, small.cells.len() as f64 * 2.0);
        assert_eq!(
            small.cost,
            (small.cut_m3 + small.fill_m3) * TERRAFORM_COST_PER_M3
        );
        assert_eq!(
            deeper.cost,
            (deeper.cut_m3 + deeper.fill_m3) * TERRAFORM_COST_PER_M3
        );
        assert_eq!(
            wider.cost,
            (wider.cut_m3 + wider.fill_m3) * TERRAFORM_COST_PER_M3
        );
    }

    #[test]
    fn undo_restores_exact_deltas_and_checksum() {
        let generator = WorldGenerator::new(2026);
        let mut target_request = valid_request(&generator, TerraformMode::Flatten);
        target_request.target_height_m = target_request.target_height_m.round() + 2.0;
        let base_plan = plan_terraform(
            &target_request,
            |x, z| generator.height_at(TerrainPos::new(x, z)),
            &[],
        );
        assert!(base_plan.ok, "{:?}", base_plan.reason);
        let target = target_request.target_height_m.round() as u16;

        let mut deltas = DeltaStore::new();
        let outside = TerrainPos::new(900, 900);
        let outside_coord = WorldChunkCoord::from_terrain_pos(outside);
        let (ox, oz) = outside_coord
            .local_from_world(outside)
            .expect("outside local");
        deltas
            .set_height(outside_coord, ox as u8, oz as u8, 77)
            .expect("outside edit");

        let inside_pos = base_plan
            .cells
            .iter()
            .map(|cell| TerrainPos::new(cell[0], cell[1]))
            .find(|&pos| generator.height_at(pos) != target)
            .expect("a cell that changes");
        let inside_coord = WorldChunkCoord::from_terrain_pos(inside_pos);
        let (ix, iz) = inside_coord
            .local_from_world(inside_pos)
            .expect("inside local");
        let original_height = generator.height_at(inside_pos);
        deltas
            .set_height(inside_coord, ix as u8, iz as u8, original_height)
            .expect("redundant prior edit");
        let before = deltas.checksum();
        let before_bytes = deltas.encode();

        let result = apply_terraform(&target_request, &generator, &[], &mut deltas).expect("apply");
        assert!(result.plan.ok);
        let undo = result.undo.expect("edits were applied");
        assert!(undo.cell_count() > 0);
        assert_ne!(deltas.checksum(), before);
        assert_eq!(
            deltas.height_at(&generator, inside_pos),
            target,
            "the brush overwrote the prior edit"
        );

        undo.undo(&mut deltas).expect("undo");
        assert_eq!(deltas.checksum(), before);
        assert_eq!(deltas.encode(), before_bytes);
        assert_eq!(
            deltas.delta_at(inside_pos),
            Some(original_height),
            "prior delta is restored, not removed"
        );
        assert_eq!(deltas.delta_at(outside), Some(77));
        assert_eq!(deltas.height_at(&generator, inside_pos), original_height);
    }

    #[test]
    fn validate_restore_refuses_water_and_new_completed_placements() {
        let generator = WorldGenerator::new(2026);
        let request = valid_request(&generator, TerraformMode::Flatten);
        let mut deltas = DeltaStore::new();
        let result = apply_terraform(&request, &generator, &[], &mut deltas).expect("apply");
        let undo = result.undo.expect("undo record");
        assert!(
            undo.validate_restore(&generator, &deltas, &[]).is_ok(),
            "restoring the pre-apply state stays valid"
        );

        // A completed placement added after the apply covers a changing cell.
        let cell = result.plan.cells[0];
        let center_x = cell[0] as f32 + 0.5;
        let center_z = cell[1] as f32 + 0.5;
        let block = completed_placement(center_x, center_z, [2.0, 2.0]);
        assert_eq!(
            undo.validate_restore(&generator, &deltas, std::slice::from_ref(&block)),
            Err(REASON_PLACEMENT_BLOCKED)
        );
        // Restoring the same height under a placement (no effective change)
        // stays safe.
        let mut unchanged = TerraformUndo {
            cells: vec![UndoCell {
                pos: TerrainPos::new(cell[0], cell[1]),
                previous: Some(deltas.height_at(&generator, TerrainPos::new(cell[0], cell[1]))),
            }],
        };
        assert!(unchanged
            .validate_restore(&generator, &deltas, std::slice::from_ref(&block))
            .is_ok());

        // A corrupt inverse that would restore water is refused.
        unchanged.cells[0].previous = Some(WATER_LEVEL_M);
        assert_eq!(
            unchanged.validate_restore(&generator, &deltas, &[]),
            Err(REASON_WATER)
        );
    }

    #[test]
    fn determinism_is_independent_of_day() {
        let generator = WorldGenerator::new(2026);
        let request = valid_request(&generator, TerraformMode::Flatten);
        let expected_plan = plan_terraform(
            &request,
            |x, z| generator.height_at(TerrainPos::new(x, z)),
            &[],
        );
        assert!(expected_plan.ok);
        let mut first_checksum = None;

        // Thirty independent days/runs produce the same cell order, plan, and
        // delta checksum.
        for day in 0..30 {
            let mut deltas = DeltaStore::new();
            let result = apply_terraform(&request, &generator, &[], &mut deltas).expect("apply");
            assert_eq!(result.plan, expected_plan, "day {day}");
            let checksum = deltas.checksum();
            match first_checksum {
                Some(expected) => assert_eq!(checksum, expected, "day {day}"),
                None => first_checksum = Some(checksum),
            }
            let undo = result.undo.expect("undo record");
            undo.undo(&mut deltas).expect("undo");
            assert!(deltas.is_empty());
            assert_eq!(deltas.checksum(), DeltaStore::new().checksum());
        }
    }

    #[test]
    fn invalid_radius_center_and_height_are_rejected() {
        for radius in [
            -1.0,
            0.0,
            f32::NAN,
            f32::INFINITY,
            MAX_TERRAFORM_RADIUS_M + 0.1,
        ] {
            let plan = plan_terraform(
                &request([0.0, 0.0], radius, 41.0, TerraformMode::Flatten),
                flat(FLAT),
                &[],
            );
            assert!(!plan.ok, "radius {radius} must reject");
            assert_eq!(plan.reason.as_deref(), Some(REASON_INVALID_RADIUS));
        }
        for center in [
            [f32::NAN, 0.0],
            [0.0, f32::INFINITY],
            [MAX_WORLD_COORD_M, 0.0],
            [0.0, -MAX_WORLD_COORD_M],
        ] {
            let plan = plan_terraform(
                &request(center, 4.0, 41.0, TerraformMode::Flatten),
                flat(FLAT),
                &[],
            );
            assert!(!plan.ok, "center {center:?} must reject");
            assert_eq!(plan.reason.as_deref(), Some(REASON_INVALID_CENTER));
        }
        for height in [f32::NAN, 300.0, -1.0] {
            let plan = plan_terraform(
                &request([0.0, 0.0], 4.0, height, TerraformMode::Flatten),
                flat(FLAT),
                &[],
            );
            assert!(!plan.ok, "height {height} must reject");
            let reason = plan.reason.as_deref();
            assert!(
                reason == Some(REASON_HEIGHT_LIMIT) || reason == Some(REASON_INVALID_TARGET),
                "unexpected reason {reason:?}"
            );
        }
    }

    #[test]
    fn slope_budget_rejects_steep_terrain_and_deep_changes() {
        let steep = plan_terraform(
            &request([0.0, 0.0], 4.0, 40.0, TerraformMode::Flatten),
            |x, _z| if x >= 0 { 60 } else { 40 },
            &[],
        );
        assert!(!steep.ok);
        assert_eq!(steep.reason.as_deref(), Some(REASON_SLOPE_BUDGET));

        let deep = plan_terraform(
            &request([0.0, 0.0], 4.0, 60.0, TerraformMode::Flatten),
            flat(FLAT),
            &[],
        );
        assert!(!deep.ok);
        assert_eq!(deep.reason.as_deref(), Some(REASON_SLOPE_BUDGET));
    }

    #[test]
    fn rejected_apply_leaves_deltas_untouched() {
        let generator = WorldGenerator::new(2026);
        let mut deltas = DeltaStore::new();
        let before = deltas.checksum();
        let invalid = request([0.0, 0.0], 0.0, 41.0, TerraformMode::Flatten);
        let result = apply_terraform(&invalid, &generator, &[], &mut deltas).expect("apply");
        assert!(!result.plan.ok);
        assert_eq!(result.plan.reason.as_deref(), Some(REASON_INVALID_RADIUS));
        assert!(result.undo.is_none());
        assert!(deltas.is_empty());
        assert_eq!(deltas.checksum(), before);
    }
}
