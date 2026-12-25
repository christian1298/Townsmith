//! Deterministic in-memory spatial index for read-only placement queries.
//!
//! The index maps each placement centre to one uniform XZ grid cell
//! ([`PLACEMENT_QUERY_CELL_M`] metres square). Near-radius and bounded compact
//! queries scan only the cells intersecting their query rectangle instead of
//! the whole store, while producing exactly the same selections, ordering,
//! counts, and boundary behaviour as the linear reference planners in this
//! module.
//!
//! The index is derived state. [`PlacementStore`](crate::placement::PlacementStore)
//! keeps it in a lazy, non-serialized cache excluded from saves, checksums,
//! and equality.

use std::collections::HashMap;

use crate::placement::Placement;

/// Edge length of one query-index cell in metres.
pub const PLACEMENT_QUERY_CELL_M: f64 = 32.0;

/// Inclusive world-XZ rectangle for bounded compact placement queries.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PlacementQueryBounds {
    /// Minimum world X (metres), inclusive.
    pub min_x: f64,
    /// Minimum world Z (metres), inclusive.
    pub min_z: f64,
    /// Maximum world X (metres), inclusive.
    pub max_x: f64,
    /// Maximum world Z (metres), inclusive.
    pub max_z: f64,
}

impl PlacementQueryBounds {
    /// Build bounds from the bridge's `[min_x, min_z, max_x, max_z]` order.
    #[must_use]
    pub const fn from_array(values: [f64; 4]) -> Self {
        Self {
            min_x: values[0],
            min_z: values[1],
            max_x: values[2],
            max_z: values[3],
        }
    }

    /// Bounds in the bridge's `[min_x, min_z, max_x, max_z]` order.
    #[must_use]
    pub const fn as_array(self) -> [f64; 4] {
        [self.min_x, self.min_z, self.max_x, self.max_z]
    }

    /// Whether a placement centre lies inside the inclusive rectangle.
    ///
    /// Non-finite centres never match, matching the bridge bounds predicate.
    #[must_use]
    pub fn contains(self, center: [f32; 3]) -> bool {
        let x = f64::from(center[0]);
        let z = f64::from(center[2]);
        x.is_finite()
            && z.is_finite()
            && x >= self.min_x
            && x <= self.max_x
            && z >= self.min_z
            && z <= self.max_z
    }
}

/// Deterministic result of a near-radius placement query.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlacementNearPlan {
    /// Total placements in the store.
    pub total: usize,
    /// Placements inside the radius before the cap.
    pub matched_count: usize,
    /// Store indices of the selected placements, nearest first then id.
    pub selected_indices: Vec<usize>,
    /// Effective clamped limit.
    pub limit: usize,
    /// Index entries tested by the exact distance predicate.
    pub candidates_scanned: usize,
    /// Populated grid cells visited by the query.
    pub cells_visited: usize,
}

impl PlacementNearPlan {
    /// Whether more placements matched than the cap returned.
    #[must_use]
    pub fn is_truncated(&self) -> bool {
        self.matched_count > self.selected_indices.len()
    }

    /// Placements outside the query radius.
    #[must_use]
    pub fn culled_count(&self) -> usize {
        self.total - self.matched_count
    }
}

/// Deterministic result of a compact placement query.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlacementCompactPlan {
    /// Placements matching the bounds before the cap.
    pub matched_count: usize,
    /// Store indices of the selected placements in store order.
    pub selected_indices: Vec<usize>,
    /// Effective clamped limit.
    pub limit: usize,
    /// Index entries tested by the exact bounds predicate (or every store
    /// record for the linear reference).
    pub candidates_scanned: usize,
    /// Populated grid cells visited by the query.
    pub cells_visited: usize,
}

#[derive(Debug, Clone, Copy)]
struct QueryEntry {
    store_index: usize,
    id: u64,
    center_x: f32,
    center_z: f32,
}

#[derive(Debug, Clone, Default)]
struct QueryStats {
    candidates_scanned: usize,
    cells_visited: usize,
}

/// Uniform XZ grid over placement centres.
#[derive(Debug, Clone, Default)]
pub struct PlacementQueryIndex {
    cells: HashMap<(i64, i64), Vec<QueryEntry>>,
    entries: usize,
}

impl PlacementQueryIndex {
    /// Create an empty index.
    #[must_use]
    pub fn new() -> Self {
        Self::default()
    }

    /// Build an index mirroring `placements` in store order.
    #[must_use]
    pub fn rebuild(placements: &[Placement]) -> Self {
        let mut index = Self::new();
        for (store_index, placement) in placements.iter().enumerate() {
            index.insert(store_index, placement);
        }
        index
    }

    /// Number of indexed placement entries.
    #[must_use]
    pub fn len(&self) -> usize {
        self.entries
    }

    /// Whether the index holds no entries.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.entries == 0
    }

    /// Add one placement at `store_index`.
    ///
    /// Centres with a non-finite X or Z never match a near radius or bounded
    /// rectangle, so they are not indexed. They remain in the store and are
    /// still counted by an unbounded compact query.
    pub fn insert(&mut self, store_index: usize, placement: &Placement) {
        if !placement.center[0].is_finite() || !placement.center[2].is_finite() {
            return;
        }
        let cell = entry_cell(placement.center[0], placement.center[2]);
        self.cells.entry(cell).or_default().push(QueryEntry {
            store_index,
            id: placement.id,
            center_x: placement.center[0],
            center_z: placement.center[2],
        });
        self.entries += 1;
    }

    /// Move one indexed entry after a relocation that keeps its store slot.
    pub fn update(&mut self, store_index: usize, previous: &Placement, current: &Placement) {
        let previous_indexed = previous.center[0].is_finite() && previous.center[2].is_finite();
        let current_indexed = current.center[0].is_finite() && current.center[2].is_finite();
        if previous_indexed {
            let cell = entry_cell(previous.center[0], previous.center[2]);
            if let Some(entries) = self.cells.get_mut(&cell) {
                let before = entries.len();
                entries.retain(|entry| entry.store_index != store_index);
                self.entries = self.entries.saturating_sub(before - entries.len());
                if entries.is_empty() {
                    self.cells.remove(&cell);
                }
            }
        }
        if current_indexed {
            let cell = entry_cell(current.center[0], current.center[2]);
            let id = current.id;
            self.cells.entry(cell).or_default().push(QueryEntry {
                store_index,
                id,
                center_x: current.center[0],
                center_z: current.center[2],
            });
            self.entries += 1;
        }
    }

    /// Plan a near-radius query matching [`plan_near_linear`] exactly.
    ///
    /// Only cells intersecting the query circle's XZ bounding box are
    /// inspected. Matches sort nearest first, then placement id ascending,
    /// then store position (the stable-sort tie-break of the linear oracle).
    #[must_use]
    pub fn plan_near(
        &self,
        total: usize,
        center: [f32; 3],
        radius_m: f64,
        limit: usize,
    ) -> PlacementNearPlan {
        let center_x = f64::from(center[0]);
        let center_z = f64::from(center[2]);
        let radius_sq = radius_m * radius_m;
        let mut matched: Vec<(usize, f64, u64)> = Vec::new();
        let mut stats = QueryStats::default();
        if center_x.is_finite() && center_z.is_finite() && radius_m.is_finite() && radius_m >= 0.0 {
            let min_x = center_x - radius_m;
            let max_x = center_x + radius_m;
            let min_z = center_z - radius_m;
            let max_z = center_z + radius_m;
            let min_cx = cell_coord(min_x);
            let max_cx = cell_coord(max_x);
            let min_cz = cell_coord(min_z);
            let max_cz = cell_coord(max_z);
            self.visit_rect(min_cx, max_cx, min_cz, max_cz, &mut stats, |entry| {
                let dx = f64::from(entry.center_x) - center_x;
                let dz = f64::from(entry.center_z) - center_z;
                let distance_sq = dx * dx + dz * dz;
                if distance_sq.is_finite() && distance_sq <= radius_sq {
                    matched.push((entry.store_index, distance_sq, entry.id));
                }
            });
        }
        matched.sort_by(|left, right| {
            left.1
                .total_cmp(&right.1)
                .then_with(|| left.2.cmp(&right.2))
                .then_with(|| left.0.cmp(&right.0))
        });
        let matched_count = matched.len();
        let selected_indices = matched
            .into_iter()
            .take(limit)
            .map(|(store_index, _, _)| store_index)
            .collect();
        PlacementNearPlan {
            total,
            matched_count,
            selected_indices,
            limit,
            candidates_scanned: stats.candidates_scanned,
            cells_visited: stats.cells_visited,
        }
    }

    /// Plan a compact query matching [`plan_compact_linear`] exactly.
    ///
    /// An unbounded query needs no cell scan: every store record matches, so
    /// it selects the first `limit` store positions directly. A bounded query
    /// inspects only cells intersecting the inclusive bounds rectangle and
    /// sorts the matches by store position to preserve insertion order.
    #[must_use]
    pub fn plan_compact(
        &self,
        total: usize,
        bounds: Option<PlacementQueryBounds>,
        limit: usize,
    ) -> PlacementCompactPlan {
        let Some(bounds) = bounds else {
            return PlacementCompactPlan {
                matched_count: total,
                selected_indices: (0..limit.min(total)).collect(),
                limit,
                candidates_scanned: 0,
                cells_visited: 0,
            };
        };
        let mut selected_candidates: Vec<usize> = Vec::new();
        let mut stats = QueryStats::default();
        let min_cx = cell_coord(bounds.min_x);
        let max_cx = cell_coord(bounds.max_x);
        let min_cz = cell_coord(bounds.min_z);
        let max_cz = cell_coord(bounds.max_z);
        self.visit_rect(min_cx, max_cx, min_cz, max_cz, &mut stats, |entry| {
            if bounds.contains([entry.center_x, 0.0, entry.center_z]) {
                selected_candidates.push(entry.store_index);
            }
        });
        let matched_count = selected_candidates.len();
        selected_candidates.sort_unstable();
        let selected_indices = selected_candidates.into_iter().take(limit).collect();
        PlacementCompactPlan {
            matched_count,
            selected_indices,
            limit,
            candidates_scanned: stats.candidates_scanned,
            cells_visited: stats.cells_visited,
        }
    }

    fn visit_rect(
        &self,
        min_cx: i64,
        max_cx: i64,
        min_cz: i64,
        max_cz: i64,
        stats: &mut QueryStats,
        mut visit: impl FnMut(&QueryEntry),
    ) {
        if min_cx > max_cx || min_cz > max_cz {
            return;
        }
        let span_x = (i128::from(max_cx) - i128::from(min_cx) + 1) as u128;
        let span_z = (i128::from(max_cz) - i128::from(min_cz) + 1) as u128;
        let area = span_x.saturating_mul(span_z);
        if area <= (self.cells.len() as u128).saturating_add(1) {
            for cell_x in min_cx..=max_cx {
                for cell_z in min_cz..=max_cz {
                    if let Some(entries) = self.cells.get(&(cell_x, cell_z)) {
                        stats.cells_visited += 1;
                        for entry in entries {
                            stats.candidates_scanned += 1;
                            visit(entry);
                        }
                    }
                }
            }
        } else {
            for (&(cell_x, cell_z), entries) in &self.cells {
                if cell_x >= min_cx && cell_x <= max_cx && cell_z >= min_cz && cell_z <= max_cz {
                    stats.cells_visited += 1;
                    for entry in entries {
                        stats.candidates_scanned += 1;
                        visit(entry);
                    }
                }
            }
        }
    }
}

fn cell_coord(value: f64) -> i64 {
    (value / PLACEMENT_QUERY_CELL_M).floor() as i64
}

fn entry_cell(center_x: f32, center_z: f32) -> (i64, i64) {
    (
        cell_coord(f64::from(center_x)),
        cell_coord(f64::from(center_z)),
    )
}

/// Linear reference for [`PlacementQueryIndex::plan_near`].
///
/// Scans every placement in store order and uses the exact squared XZ radius
/// predicate (`<=`, boundary included). `candidates_scanned` is the full store
/// length and `cells_visited` is zero.
#[must_use]
pub fn plan_near_linear(
    placements: &[Placement],
    center: [f32; 3],
    radius_m: f64,
    limit: usize,
) -> PlacementNearPlan {
    let radius_sq = radius_m * radius_m;
    let mut matched: Vec<(usize, f64, u64)> = Vec::new();
    for (store_index, placement) in placements.iter().enumerate() {
        let dx = f64::from(placement.center[0]) - f64::from(center[0]);
        let dz = f64::from(placement.center[2]) - f64::from(center[2]);
        let distance_sq = dx * dx + dz * dz;
        if distance_sq.is_finite() && distance_sq <= radius_sq {
            matched.push((store_index, distance_sq, placement.id));
        }
    }
    matched.sort_by(|left, right| {
        left.1
            .total_cmp(&right.1)
            .then_with(|| left.2.cmp(&right.2))
            .then_with(|| left.0.cmp(&right.0))
    });
    let matched_count = matched.len();
    let selected_indices = matched
        .into_iter()
        .take(limit)
        .map(|(store_index, _, _)| store_index)
        .collect();
    PlacementNearPlan {
        total: placements.len(),
        matched_count,
        selected_indices,
        limit,
        candidates_scanned: placements.len(),
        cells_visited: 0,
    }
}

/// Linear reference for [`PlacementQueryIndex::plan_compact`].
///
/// Scans every placement in store order; `candidates_scanned` is the full
/// store length and `cells_visited` is zero.
#[must_use]
pub fn plan_compact_linear(
    placements: &[Placement],
    bounds: Option<PlacementQueryBounds>,
    limit: usize,
) -> PlacementCompactPlan {
    let mut matched_count = 0usize;
    let mut selected_indices = Vec::with_capacity(limit.min(placements.len()));
    for (store_index, placement) in placements.iter().enumerate() {
        if bounds.is_none_or(|bounds| bounds.contains(placement.center)) {
            matched_count += 1;
            if selected_indices.len() < limit {
                selected_indices.push(store_index);
            }
        }
    }
    PlacementCompactPlan {
        matched_count,
        selected_indices,
        limit,
        candidates_scanned: placements.len(),
        cells_visited: 0,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::placement::{PlacementRequest, PlacementStore};

    fn request(index: usize, x: f32, z: f32) -> PlacementRequest {
        PlacementRequest {
            blueprint_id: format!("base:query-{index}"),
            blueprint_hash: format!("blake3:query-{index}"),
            blueprint_path: format!("/tmp/query_{index}.tsbp"),
            name: format!("Query {index}"),
            bounds_m: [2.0, 6.0, 2.0],
            center_x: x,
            center_z: z,
            rotation_deg: 0,
            material_cost: 100.0,
            resident_capacity: 2,
            job_slots: 0,
            solid_voxels: 100,
            structure: None,
        }
    }

    fn push_placement(store: &mut PlacementStore, index: usize, x: f32, z: f32) -> u64 {
        let id = store.next_id;
        store.next_id += 1;
        store.placements.push(Placement {
            id,
            blueprint_id: format!("base:query-{index}"),
            blueprint_hash: format!("blake3:query-{index}"),
            blueprint_path: format!("/tmp/query_{index}.tsbp"),
            blueprint_ref: None,
            name: format!("Query {index}"),
            center: [x, 40.0, z],
            rotation_deg: 0,
            footprint_m: [2.0, 2.0],
            bounds_m: [2.0, 6.0, 2.0],
            foundation_m: 0.0,
            material_cost: 100.0,
            resident_capacity: 2,
            job_slots: 0,
            solid_voxels: 100,
            structure: None,
            condition: crate::repair::FULL_CONDITION,
            condition_at_s: None,
            upgrade_tier: 0,
        });
        id
    }

    fn store_with(points: &[(f32, f32)]) -> PlacementStore {
        let mut store = PlacementStore::new(2026);
        for (index, &(x, z)) in points.iter().enumerate() {
            push_placement(&mut store, index, x, z);
        }
        store.invalidate_query_index();
        store
    }

    fn cluster_store() -> PlacementStore {
        let mut points = Vec::new();
        // Dense grid spanning several 32 m cells, including negative coords.
        for cell_x in -3_i32..=4 {
            for cell_z in -2_i32..=3 {
                for offset in [0.0_f32, 4.0, 15.75, 31.5] {
                    points.push((
                        cell_x as f32 * 32.0 + offset,
                        cell_z as f32 * 32.0 + offset * 0.5,
                    ));
                }
            }
        }
        // Exact boundaries, duplicate coordinates, far outliers.
        points.extend([
            (0.0, 0.0),
            (3.0, 4.0),
            (-3.0, 4.0),
            (32.0, 0.0),
            (0.0, 32.0),
            (-32.0, 0.0),
            (0.0, -32.0),
            (0.0, 0.0),
            (10_000.0, 10_000.0),
            (-9_999.0, 8_888.0),
        ]);
        let mut store = store_with(&points);
        // A non-finite centre stays in the store but must never match.
        let template = store.placements[0].clone();
        let mut nan = template.clone();
        nan.id = store.next_id;
        nan.center = [f32::NAN, 40.0, 0.0];
        store.placements.push(nan);
        store.next_id += 1;
        let mut infinite = template;
        infinite.id = store.next_id;
        infinite.center = [0.0, 40.0, f32::INFINITY];
        store.placements.push(infinite);
        store.next_id += 1;
        store.invalidate_query_index();
        store
    }

    fn assert_near_parity(store: &PlacementStore, center: [f32; 3], radius: f64, limit: usize) {
        let index = store.query_index();
        let indexed = index.plan_near(store.placements.len(), center, radius, limit);
        let linear = plan_near_linear(&store.placements, center, radius, limit);
        assert_eq!(
            indexed.total, linear.total,
            "total differs for {center:?} r={radius} limit={limit}"
        );
        assert_eq!(
            indexed.matched_count, linear.matched_count,
            "matched differs for {center:?} r={radius} limit={limit}"
        );
        assert_eq!(
            indexed.selected_indices, linear.selected_indices,
            "selection differs for {center:?} r={radius} limit={limit}"
        );
        assert_eq!(indexed.limit, linear.limit);
        assert_eq!(indexed.is_truncated(), linear.is_truncated());
        assert_eq!(indexed.culled_count(), linear.culled_count());
        assert!(indexed.candidates_scanned <= store.placements.len());
        // Repeated calls are deterministic.
        assert_eq!(
            indexed,
            index.plan_near(store.placements.len(), center, radius, limit)
        );
    }

    fn assert_compact_parity(
        store: &PlacementStore,
        bounds: Option<PlacementQueryBounds>,
        limit: usize,
    ) {
        let index = store.query_index();
        let indexed = index.plan_compact(store.placements.len(), bounds, limit);
        let linear = plan_compact_linear(&store.placements, bounds, limit);
        assert_eq!(
            indexed.matched_count, linear.matched_count,
            "compact matched differs for {bounds:?} limit={limit}"
        );
        assert_eq!(
            indexed.selected_indices, linear.selected_indices,
            "compact selection differs for {bounds:?} limit={limit}"
        );
        assert_eq!(indexed.limit, linear.limit);
        assert!(indexed.candidates_scanned <= store.placements.len());
        assert_eq!(
            indexed,
            index.plan_compact(store.placements.len(), bounds, limit)
        );
    }

    #[test]
    fn near_index_matches_linear_oracle_across_cases() {
        let store = cluster_store();
        let centers = [
            [0.0, 0.0, 0.0],
            [0.0, 123.0, 0.0],
            [3.0, -9.0, 4.0],
            [31.9, 40.0, -15.5],
            [-64.0, 0.0, 48.0],
            [10_000.0, 0.0, 10_000.0],
        ];
        let radii = [0.0, 0.5, 5.0, 10.0, 31.999, 32.0, 32.001, 64.0, 240.0];
        let limits = [0, 1, 2, 7, 256, 100_000];
        for center in centers {
            for radius in radii {
                for limit in limits {
                    assert_near_parity(&store, center, radius, limit);
                }
            }
        }
        // Exact squared-distance boundary (3,4,5 triangle) includes both ends.
        let boundary = plan_near_linear(&store.placements, [0.0, 0.0, 0.0], 5.0, 1000);
        assert!(boundary.selected_indices.len() >= 2);
        assert_near_parity(&store, [-3.0, 0.0, 4.0], 5.0, 1000);
        // A huge radius saturates the cell range but still matches the oracle.
        assert_near_parity(&store, [0.0, 0.0, 0.0], 1_000_000.0, 1000);
        assert_near_parity(&store, [0.0, 0.0, 0.0], f64::MAX, 1000);
        assert_near_parity(&store, [0.0, 0.0, 0.0], 100.0, 1000);
    }

    #[test]
    fn near_index_candidates_are_bounded_to_radius_cells() {
        let mut points = Vec::new();
        for index in 0..4_096 {
            let x = (index % 64) as f32 * 16.0;
            let z = (index / 64) as f32 * 16.0;
            points.push((x, z));
        }
        let store = store_with(&points);
        let index = store.query_index();
        let plan = index.plan_near(store.placements.len(), [512.0, 0.0, 512.0], 32.0, 256);
        let linear = plan_near_linear(&store.placements, [512.0, 0.0, 512.0], 32.0, 256);
        assert_eq!(plan.selected_indices, linear.selected_indices);
        assert_eq!(plan.matched_count, linear.matched_count);
        assert_eq!(linear.candidates_scanned, 4_096);
        assert!(
            plan.candidates_scanned < 64,
            "radius query scanned {} candidates out of {}",
            plan.candidates_scanned,
            store.placements.len()
        );
        assert!(
            plan.cells_visited >= 1 && plan.cells_visited < 16,
            "unexpected visited cells {}",
            plan.cells_visited
        );
        // A cluster far from the query scans no placements at all.
        let empty = index.plan_near(store.placements.len(), [90_000.0, 0.0, 90_000.0], 16.0, 256);
        assert_eq!(empty.matched_count, 0);
        assert_eq!(empty.selected_indices, Vec::<usize>::new());
        assert_eq!(empty.candidates_scanned, 0);
        assert_eq!(empty.cells_visited, 0);
        assert_eq!(
            empty.selected_indices,
            plan_near_linear(&store.placements, [90_000.0, 0.0, 90_000.0], 16.0, 256)
                .selected_indices
        );
    }

    #[test]
    fn compact_index_matches_linear_oracle_across_cases() {
        let store = cluster_store();
        let bounds = [
            None,
            Some(PlacementQueryBounds::from_array([0.0, 0.0, 0.0, 0.0])),
            Some(PlacementQueryBounds::from_array([0.0, 0.0, 32.0, 32.0])),
            Some(PlacementQueryBounds::from_array([32.0, 0.0, 32.0, 0.0])),
            Some(PlacementQueryBounds::from_array([-32.0, -32.0, 0.0, 0.0])),
            Some(PlacementQueryBounds::from_array([
                31.999, -0.001, 64.0, 63.999,
            ])),
            Some(PlacementQueryBounds::from_array([
                -100.0, -100.0, 100.0, 100.0,
            ])),
            Some(PlacementQueryBounds::from_array([
                500.0, 500.0, 600.0, 600.0,
            ])),
            Some(PlacementQueryBounds::from_array([
                10_000.0, 10_000.0, 10_000.0, 10_000.0,
            ])),
            // Inverted bounds match nothing.
            Some(PlacementQueryBounds::from_array([10.0, 0.0, 0.0, 10.0])),
            Some(PlacementQueryBounds::from_array([
                -1.0e30, -1.0e30, 1.0e30, 1.0e30,
            ])),
        ];
        let limits = [0, 1, 2, 9, 4096, 100_000];
        for bounds in bounds {
            for limit in limits {
                assert_compact_parity(&store, bounds, limit);
            }
        }
    }

    #[test]
    fn compact_index_candidates_are_bounded_and_keep_store_order() {
        let mut points = Vec::new();
        for index in 0..4_096 {
            let x = (index % 64) as f32 * 16.0;
            let z = (index / 64) as f32 * 16.0;
            points.push((x, z));
        }
        let store = store_with(&points);
        let index = store.query_index();
        let bounds = PlacementQueryBounds::from_array([500.0, 500.0, 560.0, 560.0]);
        let plan = index.plan_compact(store.placements.len(), Some(bounds), 4);
        let linear = plan_compact_linear(&store.placements, Some(bounds), 4);
        assert_eq!(plan.selected_indices, linear.selected_indices);
        assert_eq!(plan.matched_count, linear.matched_count);
        assert!(plan.matched_count > 4);
        assert!(plan.limit == 4 && plan.selected_indices.len() == 4);
        assert_eq!(linear.candidates_scanned, 4_096);
        assert!(
            plan.candidates_scanned < 128,
            "bounded query scanned {} candidates out of {}",
            plan.candidates_scanned,
            store.placements.len()
        );
        assert!(
            plan.cells_visited <= 9,
            "unexpected visited cells {}",
            plan.cells_visited
        );
        // Selected indices are ascending store positions even when the index
        // tiles are visited in a different order.
        assert!(plan
            .selected_indices
            .windows(2)
            .all(|pair| pair[0] < pair[1]));
        // Unbounded compact needs no scan at all and still respects the cap.
        let unbounded = index.plan_compact(store.placements.len(), None, 5);
        assert_eq!(unbounded.matched_count, 4_096);
        assert_eq!(unbounded.selected_indices, vec![0, 1, 2, 3, 4]);
        assert_eq!(unbounded.candidates_scanned, 0);
        assert_eq!(unbounded.cells_visited, 0);
        // Empty bounds match nothing but still report a deterministic scan.
        let empty = index.plan_compact(
            store.placements.len(),
            Some(PlacementQueryBounds::from_array([
                -9_000.0, -9_000.0, -8_900.0, -8_900.0,
            ])),
            10,
        );
        assert_eq!(empty.matched_count, 0);
        assert_eq!(empty.candidates_scanned, 0);
        assert_eq!(empty.cells_visited, 0);
    }

    #[test]
    fn index_tracks_store_mutations_and_direct_store_edits() {
        let mut store = store_with(&[(0.0, 0.0), (40.0, 0.0), (80.0, 0.0)]);
        let center = [0.0, 0.0, 0.0];
        let near = |store: &PlacementStore, center: [f32; 3], radius: f64| {
            store
                .query_index()
                .plan_near(store.placements.len(), center, radius, 100)
        };
        // Warm the cache, then append through the store API.
        assert_eq!(near(&store, center, 50.0).matched_count, 2);
        let fourth = store
            .place(&request(99, 10.0, 0.0), |_, _| 40)
            .expect("fourth");
        let after_place = near(&store, center, 50.0);
        assert_eq!(after_place.matched_count, 3);
        let linear_after_place = plan_near_linear(&store.placements, center, 50.0, 100);
        assert_eq!(
            after_place.selected_indices,
            linear_after_place.selected_indices
        );
        assert_eq!(after_place.matched_count, linear_after_place.matched_count);

        // Relocate in place: old centre no longer matches, new centre does.
        let moved = request(99, 25.0, 0.0);
        store.relocate(fourth.id, &moved, |_, _| 40).expect("move");
        let after_move = near(&store, [25.0, 0.0, 0.0], 1.0);
        assert_eq!(
            after_move
                .selected_indices
                .iter()
                .map(|&index| store.placements[index].id)
                .collect::<Vec<_>>(),
            vec![fourth.id]
        );
        assert_eq!(
            after_move.matched_count,
            plan_near_linear(&store.placements, [25.0, 0.0, 0.0], 1.0, 100).matched_count
        );

        // Remove through the store API: cached index drops the record and
        // positional indices stay aligned with the retained vector order.
        assert!(store.remove(fourth.id));
        let after_remove = near(&store, [25.0, 0.0, 0.0], 50.0);
        assert_eq!(after_remove.matched_count, 2);
        assert_eq!(
            after_remove.selected_indices,
            plan_near_linear(&store.placements, [25.0, 0.0, 0.0], 50.0, 100).selected_indices
        );

        // Direct vector edits are supported through invalidate/rebuild.
        store.placements.reverse();
        store.invalidate_query_index();
        let reversed = near(&store, [25.0, 0.0, 0.0], 50.0);
        assert_eq!(
            reversed.selected_indices,
            plan_near_linear(&store.placements, [25.0, 0.0, 0.0], 50.0, 100).selected_indices
        );
        store.placements[0].center = [22.0, 40.0, 0.0];
        store.rebuild_query_index();
        let direct = near(&store, [22.0, 0.0, 0.0], 1.0);
        assert_eq!(
            direct.selected_indices,
            plan_near_linear(&store.placements, [22.0, 0.0, 0.0], 1.0, 100).selected_indices
        );

        // Clear drops everything and remains indexable for later placements.
        store.clear();
        assert_eq!(near(&store, center, 1_000.0).matched_count, 0);
        store
            .place(&request(120, 5.0, 5.0), |_, _| 40)
            .expect("post-clear");
        assert_eq!(near(&store, [5.0, 0.0, 5.0], 1.0).matched_count, 1);
    }

    #[test]
    fn query_index_is_excluded_from_saves_checksum_and_equality() {
        let store = store_with(&[(0.0, 0.0), (40.0, 0.0), (-12.0, 33.0)]);
        let json_before = store.to_json_pretty().expect("json before");
        let checksum_before = store.checksum();
        // Populate the lazy index.
        let _ = store.query_index();
        assert_eq!(store.query_index().len(), 3);
        assert_eq!(store.to_json_pretty().expect("json after"), json_before);
        assert_eq!(store.checksum(), checksum_before);

        let unindexed = PlacementStore::from_json(&json_before).expect("load");
        assert_eq!(store, unindexed);
        let _ = unindexed.query_index();
        assert_eq!(store, unindexed);
        let reloaded = PlacementStore::from_json(&store.to_json_pretty().expect("reload json"))
            .expect("reload");
        assert_eq!(reloaded, store);
        assert_eq!(reloaded.checksum(), checksum_before);
        // A cloned store carries an equivalent index.
        let cloned = store.clone();
        assert_eq!(
            cloned
                .query_index()
                .plan_near(cloned.placements.len(), [0.0, 0.0, 0.0], 50.0, 10),
            store
                .query_index()
                .plan_near(store.placements.len(), [0.0, 0.0, 0.0], 50.0, 10)
        );
    }
}
