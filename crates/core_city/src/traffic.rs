//! Derived road graph and road-distance commute support.
//!
//! Roads are saved as straight, axis-aligned segments. This module turns them
//! into a graph at segment endpoints, T-junctions, and crossings so the city
//! can measure travel along the network instead of straight-line distance. It
//! is derived state: nothing here is persisted or rendered.
//!
//! The graph is deliberately small and deterministic. It splits every segment
//! at crossings and endpoints, deduplicates shared edges, and runs Dijkstra
//! with integer metre weights. Nearest-node lookups use a uniform 32 m grid
//! built with the graph, so point queries do not scan every node. The grid is
//! derived state too: it is never persisted, and the linear scan remains the
//! reference for correctness (and the fallback for queries outside its
//! bounds).

use std::cmp::Reverse;
use std::collections::{BTreeMap, BTreeSet, BinaryHeap, VecDeque};
use std::ops::Bound::{Excluded, Unbounded};

use crate::placement::MAX_WORLD_COORD_M;
use crate::road::{RoadSegment, RoadTier, MAX_ROAD_WIDTH_M, MIN_ROAD_WIDTH_M};

/// Maximum road segments accepted by one traffic graph.
pub const MAX_TRAFFIC_ROADS: usize = 10_000;

/// Default average travel speed for commute time estimates, in metres per
/// second (8.0 m/s = 28.8 km/h).
///
/// This is one flat city-traffic speed, not a per-road or congested speed.
/// It converts the measured road distance into a measurement-layer travel
/// time; it does not feed job assignment.
pub const DEFAULT_TRAVEL_SPEED_MPS: f32 = 8.0;

/// Convert a distance in metres to travel time in seconds at a fixed speed.
///
/// This is a pure helper for the measurement layer. It performs no pathfinding
/// and does not model congestion, signals, or acceleration.
///
/// # Returns
///
/// `None` when `distance_m` or `speed_mps` is not finite, when `distance_m` is
/// negative, or when `speed_mps` is zero or negative. A zero distance at a
/// positive speed returns `Some(0.0)`.
#[must_use]
pub fn travel_time_seconds(distance_m: f32, speed_mps: f32) -> Option<f32> {
    if !distance_m.is_finite() || !speed_mps.is_finite() {
        return None;
    }
    if distance_m < 0.0 || speed_mps <= 0.0 {
        return None;
    }
    let seconds = distance_m / speed_mps;
    seconds.is_finite().then_some(seconds.max(0.0))
}

/// Convert a free-flow travel time into a congested travel time.
///
/// `factor` is an edge or report multiplier from the congestion model, where
/// `1.0` is free flow. A factor of exactly `1.0` returns the same value as
/// [`travel_time_seconds`] bit-for-bit, so enabling congestion does not change
/// the baseline measurement when nothing is loaded.
///
/// # Returns
///
/// `None` when `factor` is non-finite or below `1.0`, in addition to every
/// rejection rule of [`travel_time_seconds`]. A finite product that overflows
/// to infinity is also rejected.
///
/// Congestion here is a measurement layer: it does not feed job allocation,
/// routing weights, or the happiness formula.
#[must_use]
pub fn travel_time_seconds_congested(distance_m: f32, speed_mps: f32, factor: f32) -> Option<f32> {
    if !factor.is_finite() || factor < 1.0 {
        return None;
    }
    let seconds = travel_time_seconds(distance_m, speed_mps)? * factor;
    seconds.is_finite().then_some(seconds)
}

/// Maximum commute flows accepted by one congestion report.
///
/// Flows past this cap, or past the caller's `max_flows`, are counted in
/// [`CongestionReport::skipped_flows`] and never routed.
pub const MAX_CONGESTION_FLOWS: usize = 4_096;

/// Maximum distinct road edges one congestion report may touch.
///
/// The graph node cap already bounds a planar road graph below this value; the
/// check is a defensive work bound so a report can never grow an unbounded
/// load map. Exceeding it returns [`TrafficError::TooManyCongestionEdges`].
pub const MAX_CONGESTION_EDGES: usize = 65_536;

/// Base daily capacity of one road-graph edge, in one-way commute trips.
///
/// This is the capacity of a dirt-tier link at the default 8 m width. Paved and
/// avenue edges scale it by [`RoadTier::capacity_multiplier`], and wider or
/// narrower edges scale it through [`edge_daily_capacity_width`]. It is a
/// diagnostic constant for the `1 + load / capacity` factor, not an economic or
/// routing input.
pub const DEFAULT_EDGE_DAILY_CAPACITY: u64 = 1_000;

/// Default edge width used as the capacity scaling baseline, in metres.
pub const DEFAULT_EDGE_WIDTH_M: u8 = 8;

/// Daily capacity of one road-graph edge at `tier` and the default 8 m width.
///
/// This stays exact for every existing default-width segment; use
/// [`edge_daily_capacity_width`] when a saved road width is available.
#[must_use]
pub const fn edge_daily_capacity(tier: RoadTier) -> u64 {
    DEFAULT_EDGE_DAILY_CAPACITY * tier.capacity_multiplier()
}

/// Daily capacity of one road-graph edge at `tier` and `width_m`.
///
/// Capacity scales linearly with road width relative to the 8 m default and
/// clamps the width to the road-store range ([`MIN_ROAD_WIDTH_M`]..=
/// [`MAX_ROAD_WIDTH_M`], 0.25×..=3× the default). An 8 m edge returns the exact
/// [`edge_daily_capacity`] value, so default-width fixtures, saves, and
/// congestion reports stay bit-identical.
#[must_use]
pub const fn edge_daily_capacity_width(tier: RoadTier, width_m: u8) -> u64 {
    let width = if width_m < MIN_ROAD_WIDTH_M {
        MIN_ROAD_WIDTH_M
    } else if width_m > MAX_ROAD_WIDTH_M {
        MAX_ROAD_WIDTH_M
    } else {
        width_m
    };
    edge_daily_capacity(tier) * width as u64 / DEFAULT_EDGE_WIDTH_M as u64
}

/// Largest trip count one [`CommuteFlow`] can charge to the graph.
///
/// Larger counts saturate here so loads and factors stay in a bounded range.
pub const MAX_CONGESTION_TRIPS_PER_FLOW: u32 = 1_000_000;

/// Upper bound for one edge congestion factor.
///
/// A link at or beyond three times its daily capacity reports this ceiling
/// rather than growing without limit.
pub const MAX_CONGESTION_FACTOR: f32 = 4.0;

/// Highest-load edges retained by a [`CongestionReport`].
pub const CONGESTION_TOP_EDGES: usize = 8;

/// Default iteration count for congestion-aware assignment.
///
/// Each iteration re-routes every accepted flow against the edge loads from
/// the other flows' current routes, so a few passes are enough for parallel
/// routes to settle into a deterministic split.
pub const DEFAULT_CONGESTION_ITERATIONS: usize = 4;

/// Upper bound for congestion-aware assignment iterations.
///
/// Requests above this are clamped deterministically so one report stays a
/// bounded amount of work.
pub const MAX_CONGESTION_ITERATIONS: usize = 16;

/// Fixed-point scale for congestion-aware edge costs.
///
/// One free-flow unit is scaled by this factor before applying the congestion
/// multiplier, keeping [`route_points_with_weight`] integer-only and avoiding
/// non-finite floating-point comparisons. A factor of exactly `1.0` yields
/// `CONGESTION_COST_SCALE` and leaves the free-flow edge ordering unchanged.
const CONGESTION_COST_SCALE: u64 = 1_000_000;

/// Maximum graph nodes accepted by one traffic graph.
pub const MAX_TRAFFIC_NODES: usize = 20_000;

/// Edge length of one nearest-node index cell, in metres.
///
/// Nodes sit on the 1 m road grid; intersections and endpoints are typically
/// 8–32 m apart and one segment may be up to 512 m long. A 32 m cell holds a
/// handful of nodes per occupied bucket, so a lookup usually resolves in one
/// or two rings while construction stays linear in the node count (one bucket
/// per occupied cell, no pairwise work).
const NEAREST_CELL_M: i32 = 32;

/// Ring cap for the indexed nearest-node search.
///
/// The search normally stops as soon as an arithmetic bound proves that
/// unvisited cells cannot hold a closer or equal node. This cap is a safety
/// valve for pathological graphs (for example two nodes kilometres apart):
/// after it, the exact linear scan runs. 64 rings cover 2,048 m around the
/// query cell.
const NEAREST_MAX_RINGS: i32 = 64;

/// Relative slack for the nearest-node termination proof.
///
/// The index and the linear reference share one `f32` distance expression, so
/// equality must be evaluated on identical values. The bound absorbs `f32`
/// coordinate conversion, subtraction, square, and square-root rounding, whose
/// error is `O((|coordinate| + distance) × 2^-24)`; `1e-5` is a conservative
/// multiple and at most costs an extra ring.
const NEAREST_BOUND_SLACK: f64 = 1e-5;

/// Absolute floor for the termination slack, in metres.
const NEAREST_BOUND_FLOOR_M: f64 = 1e-3;

/// FNV-1a 64-bit offset basis used by graph, field, and route checksums.
pub(crate) const FNV_OFFSET_BASIS: u64 = 0xcbf2_9ce4_8422_2325;

/// FNV-1a 64-bit prime.
const FNV_PRIME: u64 = 0x0000_0100_0000_01b3;

/// Golden-ratio odd multiplier used to mix graph edit counts into versions.
const GRAPH_VERSION_GOLDEN: u64 = 0x9e37_79b9_7f4a_7c15;

pub(crate) fn fnv1a_feed(hash: &mut u64, value: u64) {
    *hash ^= value;
    *hash = hash.wrapping_mul(FNV_PRIME);
}

/// SplitMix64 finalizer: cheap avalanche for version tokens.
const fn mix64(mut value: u64) -> u64 {
    value = value.wrapping_add(GRAPH_VERSION_GOLDEN);
    value = (value ^ (value >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    value = (value ^ (value >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    value ^ (value >> 31)
}

/// One planar graph node on the 1 m road grid.
pub type RoadNode = [i32; 2];

/// Derived road graph statistics.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct TrafficStats {
    /// Road segments that contributed an edge.
    pub roads: usize,
    /// Unique graph nodes.
    pub nodes: usize,
    /// Unique undirected edges.
    pub edges: usize,
    /// Connected components with at least one node.
    pub components: usize,
    /// Sum of every undirected edge length in metres.
    pub total_length_m: f32,
}

impl TrafficStats {
    /// Whether every node belongs to one connected component.
    #[must_use]
    pub const fn connected(&self) -> bool {
        self.nodes == 0 || self.components == 1
    }
}

/// One aggregated commute pair presented to the congestion model.
///
/// `trips` is the number of one-way commute journeys per day carried by this
/// pair. The model treats a flow as a group, not as one agent, so a workplace
/// with 200 commuters from the same neighbourhood is one flow with
/// `trips = 200`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CommuteFlow {
    /// Home or origin point in metres.
    pub from: [f32; 2],
    /// Workplace or destination point in metres.
    pub to: [f32; 2],
    /// One-way commute trips per day.
    pub trips: u32,
}

impl CommuteFlow {
    /// Create a commute flow.
    #[must_use]
    pub const fn new(from: [f32; 2], to: [f32; 2], trips: u32) -> Self {
        Self { from, to, trips }
    }
}

/// One loaded road edge in a [`CongestionReport`].
///
/// `from` and `to` are stored in canonical order (`from < to`), so a route in
/// either direction charges the same undirected edge. `factor` is
/// `1 + load / capacity`, clamped to [`MAX_CONGESTION_FACTOR`].
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CongestionEdge {
    /// Lower graph node of the undirected edge.
    pub from: RoadNode,
    /// Upper graph node of the undirected edge.
    pub to: RoadNode,
    /// Edge length in integer metres.
    pub length_m: u32,
    /// Surface tier of the edge.
    pub tier: RoadTier,
    /// Road width carried by the edge in metres (8 m when unset).
    pub width_m: u8,
    /// One-way commute trips routed through this edge per day.
    pub load: u64,
    /// Daily capacity used for the factor.
    pub capacity: u64,
    /// Congestion multiplier for this edge, `1.0..=MAX_CONGESTION_FACTOR`.
    pub factor: f32,
}

impl CongestionEdge {
    /// Surface travel-time multiplier for this edge.
    #[must_use]
    pub const fn travel_time_multiplier(&self) -> f32 {
        self.tier.travel_time_multiplier()
    }
}

/// Deterministic edge-load summary for a batch of commute flows.
///
/// The report is derived diagnostic state. It does not change routing, job
/// assignment, travel-time storage, or save data. Its checksum is stable for
/// the same graph and the same multiset of accepted flows: input order and
/// flow direction do not matter, because loads are undirected and reports
/// iterate a sorted edge map.
#[derive(Debug, Clone, PartialEq)]
pub struct CongestionReport {
    /// Input flows that were routed and charged to the graph.
    pub routed_flows: usize,
    /// Input flows skipped for the cap, invalid coordinates, zero trips, or no
    /// road path. `routed_flows + skipped_flows` equals the input length.
    pub skipped_flows: usize,
    /// Sum of routed trips after the per-flow saturation clamp.
    pub total_trips: u64,
    /// Sum of routed polyline lengths in metres (walking legs included, not
    /// multiplied by trips).
    pub total_route_length_m: f64,
    /// Distinct road edges touched by at least one accepted route.
    pub edges: usize,
    /// Load-weighted mean edge factor: the factor an average trip encounters.
    /// `1.0` when no edge was touched.
    pub average_factor: f32,
    /// Highest edge factor, `1.0` when no edge was touched.
    pub peak_factor: f32,
    /// Highest edge load, zero when no edge was touched.
    pub peak_load: u64,
    /// Highest-load edge, if any.
    pub peak_edge: Option<CongestionEdge>,
    /// Edges whose load exceeds their own daily capacity (factor above `2.0`).
    pub overloaded_edges: usize,
    /// Up to [`CONGESTION_TOP_EDGES`] highest-load edges, ranked by load
    /// descending and then canonical node order.
    pub top_edges: Vec<CongestionEdge>,
    /// Every touched edge, in canonical undirected node order (`from < to`).
    ///
    /// The list is deterministic and complete, not a top-N excerpt, so a
    /// renderer or HUD can place one marker per loaded road without guessing.
    /// It is empty when no route touched an edge.
    pub all_edges: Vec<CongestionEdge>,
    checksum: u64,
}

impl CongestionReport {
    /// FNV-1a checksum over the report counters and every touched edge.
    ///
    /// Covers all edges, not only [`Self::top_edges`], plus routed/skipped/trip
    /// counts and total route length. It is the benchmark's determinism check.
    #[must_use]
    pub const fn checksum(&self) -> u64 {
        self.checksum
    }

    /// Whether the report touched no road edge.
    #[must_use]
    pub const fn is_empty(&self) -> bool {
        self.edges == 0
    }

    /// Congested travel time for `distance_m` at the report's average factor.
    ///
    /// Applies [`Self::average_factor`] through
    /// [`travel_time_seconds_congested`]. A report with no loaded edge has an
    /// average factor of `1.0`, so this equals [`travel_time_seconds`].
    #[must_use]
    pub fn travel_time_seconds(&self, distance_m: f32, speed_mps: f32) -> Option<f32> {
        travel_time_seconds_congested(distance_m, speed_mps, self.average_factor)
    }
}

fn congestion_factor(load: u64, capacity: u64) -> f32 {
    let ratio = load as f64 / capacity.max(1) as f64;
    (1.0 + ratio).min(f64::from(MAX_CONGESTION_FACTOR)) as f32
}

/// Integer fixed-point congestion factor for pathfinding, bounded to
/// `1.0..=MAX_CONGESTION_FACTOR` and never non-finite.
fn congestion_factor_units(load: u64, capacity: u64) -> u64 {
    let factor = congestion_factor(load, capacity);
    let factor = if factor.is_finite() {
        factor.clamp(1.0, MAX_CONGESTION_FACTOR)
    } else {
        MAX_CONGESTION_FACTOR
    };
    let lower = CONGESTION_COST_SCALE;
    let upper = (f64::from(MAX_CONGESTION_FACTOR) * CONGESTION_COST_SCALE as f64) as u64;
    (f64::from(factor) * CONGESTION_COST_SCALE as f64)
        .round()
        .clamp(lower as f64, upper as f64) as u64
}

/// Rank order for [`CongestionEdge`] lists: load descending, then canonical
/// node order ascending. Both keys are deterministic, so ties never depend on
/// map iteration or insertion order.
fn congestion_edge_order(left: &CongestionEdge, right: &CongestionEdge) -> std::cmp::Ordering {
    right
        .load
        .cmp(&left.load)
        .then_with(|| (left.from, left.to).cmp(&(right.from, right.to)))
}

fn congestion_edge_before(left: &CongestionEdge, right: &CongestionEdge) -> bool {
    congestion_edge_order(left, right).is_lt()
}

/// Interpret one polyline point as a graph node when it is an exact integer
/// coordinate. Walking legs from an off-network endpoint to its nearest node
/// fail this test and are excluded from edge load.
fn point_as_road_node(point: [f32; 2]) -> Option<RoadNode> {
    if !point.iter().all(|value| value.is_finite()) {
        return None;
    }
    let x = f64::from(point[0]);
    let z = f64::from(point[1]);
    let max = f64::from(i32::MAX);
    let min = f64::from(i32::MIN);
    if x.fract() != 0.0 || z.fract() != 0.0 || x < min || x > max || z < min || z > max {
        return None;
    }
    Some([x as i32, z as i32])
}

fn polyline_length_m(points: &[[f32; 2]]) -> f64 {
    points
        .windows(2)
        .map(|pair| {
            let dx = f64::from(pair[1][0]) - f64::from(pair[0][0]);
            let dz = f64::from(pair[1][1]) - f64::from(pair[0][1]);
            (dx * dx + dz * dz).sqrt()
        })
        .sum()
}

/// One flow's assigned route inside congestion-aware assignment.
#[derive(Debug, Clone, PartialEq)]
struct AssignedRoute {
    /// Canonical undirected road edges traversed by the route.
    edges: Vec<[RoadNode; 2]>,
    /// Full polyline length in metres, including walking legs.
    length_m: f64,
}

fn normalized_flow_point(point: [f32; 2]) -> [f32; 2] {
    let normalize = |value: f32| if value == 0.0 { 0.0 } else { value };
    [normalize(point[0]), normalize(point[1])]
}

fn flow_point_order(left: [f32; 2], right: [f32; 2]) -> std::cmp::Ordering {
    left[0]
        .total_cmp(&right[0])
        .then_with(|| left[1].total_cmp(&right[1]))
}

/// Canonical sort key for accepted flows.
///
/// The undirected endpoint pair sorts first so reversing every flow on a
/// two-way graph preserves the assignment order; the direction then breaks
/// ties totally, so input permutation can never affect the result.
fn flow_sort_key(flow: &CommuteFlow) -> ([f32; 2], [f32; 2], u32, [f32; 2], [f32; 2]) {
    let from = normalized_flow_point(flow.from);
    let to = normalized_flow_point(flow.to);
    let (low, high) = if flow_point_order(from, to).is_le() {
        (from, to)
    } else {
        (to, from)
    };
    (low, high, flow.trips, from, to)
}

fn compare_flow_order(left: &CommuteFlow, right: &CommuteFlow) -> std::cmp::Ordering {
    let left_key = flow_sort_key(left);
    let right_key = flow_sort_key(right);
    flow_point_order(left_key.0, right_key.0)
        .then_with(|| flow_point_order(left_key.1, right_key.1))
        .then_with(|| left_key.2.cmp(&right_key.2))
        .then_with(|| flow_point_order(left_key.3, right_key.3))
        .then_with(|| flow_point_order(left_key.4, right_key.4))
}

fn charge_congestion_edges(
    edges: &[[RoadNode; 2]],
    trips: u64,
    loads: &mut BTreeMap<[RoadNode; 2], u64>,
    max_edges: usize,
) -> Result<(), TrafficError> {
    for &key in edges {
        match loads.get_mut(&key) {
            Some(load) => *load = load.saturating_add(trips),
            None => {
                if loads.len() >= max_edges {
                    return Err(TrafficError::TooManyCongestionEdges(
                        loads.len().saturating_add(1),
                    ));
                }
                loads.insert(key, trips);
            }
        }
    }
    Ok(())
}

fn uncharge_congestion_edges(
    edges: &[[RoadNode; 2]],
    trips: u64,
    loads: &mut BTreeMap<[RoadNode; 2], u64>,
) {
    for &key in edges {
        let remove = if let Some(load) = loads.get_mut(&key) {
            *load = load.saturating_sub(trips);
            *load == 0
        } else {
            false
        };
        if remove {
            loads.remove(&key);
        }
    }
}

fn build_congestion_report(
    loads: &BTreeMap<[RoadNode; 2], u64>,
    edge_tiers: &BTreeMap<[RoadNode; 2], RoadTier>,
    edge_widths: &BTreeMap<[RoadNode; 2], u8>,
    routed_flows: usize,
    skipped_flows: usize,
    total_trips: u64,
    total_route_length_m: f64,
) -> CongestionReport {
    let mut hash = FNV_OFFSET_BASIS;
    fnv1a_feed(&mut hash, DEFAULT_EDGE_DAILY_CAPACITY);
    fnv1a_feed(&mut hash, u64::from(MAX_CONGESTION_FACTOR.to_bits()));
    fnv1a_feed(&mut hash, routed_flows as u64);
    fnv1a_feed(&mut hash, skipped_flows as u64);
    fnv1a_feed(&mut hash, total_trips);
    fnv1a_feed(&mut hash, total_route_length_m.to_bits());
    fnv1a_feed(&mut hash, loads.len() as u64);

    let mut top_edges: Vec<CongestionEdge> = Vec::with_capacity(CONGESTION_TOP_EDGES);
    let mut all_edges: Vec<CongestionEdge> = Vec::with_capacity(loads.len());
    let mut peak_edge: Option<CongestionEdge> = None;
    let mut overloaded_edges = 0_usize;
    let mut factor_weighted_sum = 0_f64;
    let mut load_weight = 0_u64;

    for (&[from, to], &load) in loads {
        let tier = edge_tiers
            .get(&[from, to])
            .copied()
            .unwrap_or(RoadTier::Dirt);
        let width_m = edge_widths
            .get(&[from, to])
            .copied()
            .unwrap_or(DEFAULT_EDGE_WIDTH_M);
        let capacity = edge_daily_capacity_width(tier, width_m);
        let edge = CongestionEdge {
            from,
            to,
            length_m: edge_length(from, to),
            tier,
            width_m,
            load,
            capacity,
            factor: congestion_factor(load, capacity),
        };
        // `loads` is a BTreeMap keyed by canonical `[from, to]`, so pushing in
        // iteration order already yields the required deterministic order.
        all_edges.push(edge);
        fnv1a_feed(&mut hash, from[0] as u32 as u64);
        fnv1a_feed(&mut hash, from[1] as u32 as u64);
        fnv1a_feed(&mut hash, to[0] as u32 as u64);
        fnv1a_feed(&mut hash, to[1] as u32 as u64);
        fnv1a_feed(&mut hash, u64::from(edge.length_m));
        fnv1a_feed(&mut hash, load);
        fnv1a_feed(&mut hash, u64::from(edge.factor.to_bits()));
        if !tier.is_default() {
            // Keep legacy dirt-only report checksums byte-identical.
            fnv1a_feed(&mut hash, u64::from(tier.as_str().len() as u32));
            for byte in tier.as_str().bytes() {
                fnv1a_feed(&mut hash, u64::from(byte));
            }
        }
        if width_m != DEFAULT_EDGE_WIDTH_M {
            // Keep default 8 m report checksums byte-identical.
            fnv1a_feed(&mut hash, u64::from(width_m));
        }

        if load > capacity {
            overloaded_edges += 1;
        }
        factor_weighted_sum += f64::from(edge.factor) * load as f64;
        load_weight = load_weight.saturating_add(load);
        if peak_edge
            .as_ref()
            .is_none_or(|current| congestion_edge_before(&edge, current))
        {
            peak_edge = Some(edge);
        }
        top_edges.push(edge);
        top_edges.sort_by(congestion_edge_order);
        if top_edges.len() > CONGESTION_TOP_EDGES {
            top_edges.truncate(CONGESTION_TOP_EDGES);
        }
    }

    let average_factor = if load_weight == 0 {
        1.0
    } else {
        (factor_weighted_sum / load_weight as f64) as f32
    };

    CongestionReport {
        routed_flows,
        skipped_flows,
        total_trips,
        total_route_length_m,
        edges: loads.len(),
        average_factor,
        peak_factor: peak_edge.map_or(1.0, |edge| edge.factor),
        peak_load: peak_edge.map_or(0, |edge| edge.load),
        peak_edge,
        overloaded_edges,
        top_edges,
        all_edges,
        checksum: hash,
    }
}

/// Errors returned while building or extending a traffic graph.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TrafficError {
    /// Too many road segments for one graph.
    TooManyRoads(usize),
    /// Too many split nodes for one graph.
    TooManyNodes(usize),
    /// A segment cannot be appended to the graph.
    ///
    /// `reason` is one of `zero_length`, `not_axis_aligned`, or
    /// `coordinate_out_of_range`. [`RoadGraph::build`] stays lenient and skips
    /// such records; [`RoadGraph::add_segment`] rejects them so a partially
    /// inserted segment can never corrupt the derived graph.
    InvalidSegment {
        /// Segment id.
        id: u64,
        /// Short machine-readable reason.
        reason: &'static str,
    },
    /// A segment reuses an existing id with different geometry.
    ///
    /// Re-adding the exact same segment is a no-op instead.
    DuplicateRoadId(u64),
    /// One congestion report would touch too many distinct edges.
    ///
    /// The count is the number of edges that would have been loaded. The cap
    /// is [`MAX_CONGESTION_EDGES`].
    TooManyCongestionEdges(usize),
}

impl std::fmt::Display for TrafficError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::TooManyRoads(count) => {
                write!(
                    formatter,
                    "traffic graph has {count} roads; limit is {MAX_TRAFFIC_ROADS}"
                )
            }
            Self::TooManyNodes(count) => {
                write!(
                    formatter,
                    "traffic graph has {count} nodes; limit is {MAX_TRAFFIC_NODES}"
                )
            }
            Self::InvalidSegment { id, reason } => {
                write!(formatter, "road {id} cannot be appended: {reason}")
            }
            Self::DuplicateRoadId(id) => {
                write!(formatter, "road id {id} is already in the traffic graph")
            }
            Self::TooManyCongestionEdges(count) => {
                write!(
                    formatter,
                    "congestion would touch {count} edges; limit is {MAX_CONGESTION_EDGES}"
                )
            }
        }
    }
}

impl std::error::Error for TrafficError {}

/// Uniform grid over graph nodes used by [`RoadGraph::nearest_node`].
///
/// Cells are keyed by floor-divided world coordinates, so negative positions
/// bucket consistently. Only occupied cells are stored: the index costs one
/// entry per occupied cell, never a dense rectangle over the world. Node lists
/// inherit the lexicographic order of the graph's node list, which keeps scans
/// deterministic.
#[derive(Debug, Clone, PartialEq, Default)]
struct NodeGrid {
    cells: BTreeMap<(i32, i32), Vec<RoadNode>>,
    min_cell: [i32; 2],
    max_cell: [i32; 2],
    max_abs_coord: f64,
}

impl NodeGrid {
    /// Add one node to its cell, keeping bucket order lexicographic.
    ///
    /// This is the incremental twin of [`Self::build`]: the same node set
    /// produces the same cells, bounds, and `max_abs_coord` regardless of
    /// insertion order.
    fn insert(&mut self, node: RoadNode) {
        let cell = [node_cell(node[0]), node_cell(node[1])];
        if self.cells.is_empty() {
            self.min_cell = cell;
            self.max_cell = cell;
        } else {
            self.min_cell[0] = self.min_cell[0].min(cell[0]);
            self.min_cell[1] = self.min_cell[1].min(cell[1]);
            self.max_cell[0] = self.max_cell[0].max(cell[0]);
            self.max_cell[1] = self.max_cell[1].max(cell[1]);
        }
        let cell_nodes = self.cells.entry((cell[0], cell[1])).or_default();
        let index = cell_nodes.partition_point(|&existing| existing < node);
        cell_nodes.insert(index, node);
        self.max_abs_coord = self
            .max_abs_coord
            .max(f64::from(node[0].unsigned_abs()))
            .max(f64::from(node[1].unsigned_abs()));
    }

    fn is_empty(&self) -> bool {
        self.cells.is_empty()
    }

    /// Whether a query cell is close enough to the node bounds to search.
    ///
    /// One cell of margin lets points just off the network use the index.
    /// Anything farther falls back to the linear scan instead of expanding
    /// rings across empty space.
    fn contains_query_cell(&self, cell: [i32; 2]) -> bool {
        cell[0] >= self.min_cell[0].saturating_sub(1)
            && cell[0] <= self.max_cell[0].saturating_add(1)
            && cell[1] >= self.min_cell[1].saturating_sub(1)
            && cell[1] <= self.max_cell[1].saturating_add(1)
    }
}

fn node_cell(value: i32) -> i32 {
    value.div_euclid(NEAREST_CELL_M)
}

/// Manhattan length of an axis-aligned graph edge.
fn edge_length(a: RoadNode, b: RoadNode) -> u32 {
    u32::try_from(
        (i64::from(b[0]) - i64::from(a[0])).unsigned_abs()
            + (i64::from(b[1]) - i64::from(a[1])).unsigned_abs(),
    )
    .unwrap_or(u32::MAX)
}

fn query_cell(value: f32) -> i32 {
    (f64::from(value) / f64::from(NEAREST_CELL_M)).floor() as i32
}

/// `+1` or `-1` along a segment's running axis, from `start` to `end`.
fn segment_direction(road: &RoadSegment) -> i64 {
    let axis = if road.start[1] == road.end[1] { 0 } else { 1 };
    i64::from((road.end[axis] - road.start[axis]).signum())
}

/// Insert `to` into one adjacency list, keeping it sorted and deduplicated.
///
/// Returns whether the arc was new. An existing arc keeps the shorter length,
/// matching the former undirected insert rule.
fn canonical_edge(a: RoadNode, b: RoadNode) -> [RoadNode; 2] {
    if a <= b {
        [a, b]
    } else {
        [b, a]
    }
}

fn travel_time_quarter_units(tier: RoadTier) -> u64 {
    match tier {
        RoadTier::Dirt => 5,
        RoadTier::Paved => 4,
        RoadTier::Avenue => 3,
    }
}

fn insert_neighbor(
    map: &mut BTreeMap<RoadNode, Vec<(RoadNode, u32)>>,
    from: RoadNode,
    to: RoadNode,
    length: u32,
) -> bool {
    let neighbors = map.entry(from).or_default();
    match neighbors.binary_search_by_key(&to, |&(node, _)| node) {
        Ok(index) => {
            neighbors[index].1 = neighbors[index].1.min(length);
            false
        }
        Err(index) => {
            neighbors.insert(index, (to, length));
            true
        }
    }
}

/// Straight-line distance from `point` to `node`, in the exact `f32`
/// expression used by the linear reference scan.
fn node_distance(node: RoadNode, point: [f32; 2]) -> f32 {
    let dx = node[0] as f32 - point[0];
    let dz = node[1] as f32 - point[1];
    (dx * dx + dz * dz).sqrt()
}

/// Whether `(node, distance)` beats the current best.
///
/// Equal distances prefer the lexicographically smallest node. This is the
/// single tie-break rule shared by the indexed search and the linear
/// reference, so both return the same node and the same `f32` distance.
fn closer(node: RoadNode, distance: f32, best: Option<(RoadNode, f32)>) -> bool {
    best.is_none_or(|(best_node, best_distance)| {
        distance < best_distance || (distance == best_distance && node < best_node)
    })
}

/// Whether every point outside the visited cell rectangle is farther than
/// `best_distance`, allowing for `f32` rounding in the distance expression.
///
/// The query is inside the rectangle because it sits in the centre cell. The
/// nearest point outside is therefore on one of the four rectangle edges, and
/// the smallest edge distance is a lower bound for every unvisited cell.
fn ring_proves_nearest(
    min_cell: [i32; 2],
    max_cell: [i32; 2],
    point: [f32; 2],
    best_distance: f32,
    max_abs_coord: f64,
) -> bool {
    let cell = f64::from(NEAREST_CELL_M);
    let min_x = f64::from(min_cell[0]) * cell;
    let max_x = f64::from(max_cell[0].saturating_add(1)) * cell;
    let min_z = f64::from(min_cell[1]) * cell;
    let max_z = f64::from(max_cell[1].saturating_add(1)) * cell;
    let x = f64::from(point[0]);
    let z = f64::from(point[1]);
    let outside = (x - min_x).min(max_x - x).min(z - min_z).min(max_z - z);
    let distance = f64::from(best_distance);
    let coordinate = max_abs_coord.max(x.abs()).max(z.abs());
    let slack = (coordinate + distance).mul_add(NEAREST_BOUND_SLACK, NEAREST_BOUND_FLOOR_M);
    outside > distance + slack
}

/// A derived graph over the saved road network.
///
/// The graph is normally built once with [`Self::build`]. When roads are only
/// appended, [`Self::add_segment`] updates the adjacency, node list, nearest
/// node index, and road count in place instead of rebuilding. Removing or
/// changing a road still requires a full rebuild.
///
/// Every graph carries a cheap [`Self::change_version`] token that identifies
/// its current contents and edit lineage. Caches keyed by graph content (for
/// example [`FlowFieldCache`]) use it to reject fields built from another
/// graph.
#[derive(Debug, Clone, PartialEq)]
pub struct RoadGraph {
    /// Forward arcs: an entry `a -> (b, length)` allows travel `a -> b`.
    ///
    /// Two-way roads insert both directions, exactly as the undirected graph
    /// did before one-way support, so two-way checksums and routes are
    /// unchanged. One-way roads insert only their forward arc.
    adjacency: BTreeMap<RoadNode, Vec<(RoadNode, u32)>>,
    /// Reverse arcs: `b -> (a, length)` for every forward arc `a -> b`.
    ///
    /// This is derived state used by flow fields, which travel backwards from
    /// a goal. It holds the same contents as `adjacency` for a two-way graph.
    reverse_adjacency: BTreeMap<RoadNode, Vec<(RoadNode, u32)>>,
    nodes: Vec<RoadNode>,
    grid: NodeGrid,
    /// Accepted segments keyed by id, used to detect duplicate appends.
    roads: BTreeMap<u64, RoadSegment>,
    /// Non-dirt edge tiers keyed by canonical undirected endpoints.
    ///
    /// Dirt edges keep no entry, so legacy dirt-only graphs retain their
    /// original checksum and memory shape.
    edge_tiers: BTreeMap<[RoadNode; 2], RoadTier>,
    /// Non-default edge widths keyed by canonical undirected endpoints.
    ///
    /// Default 8 m edges keep no entry, so default-width graphs retain their
    /// original checksum and memory shape.
    edge_widths: BTreeMap<[RoadNode; 2], u8>,
    /// Graph nodes keyed by row (`z`) for constant-time split-point scans.
    row_nodes: BTreeMap<i32, BTreeSet<i32>>,
    /// Graph nodes keyed by column (`x`) for constant-time split-point scans.
    column_nodes: BTreeMap<i32, BTreeSet<i32>>,
    road_count: usize,
    /// Content checksum captured when the graph was built.
    base_version: u64,
    /// Structural appends applied since the base build.
    edit_count: u64,
}

impl Default for RoadGraph {
    fn default() -> Self {
        Self {
            adjacency: BTreeMap::new(),
            reverse_adjacency: BTreeMap::new(),
            nodes: Vec::new(),
            grid: NodeGrid::default(),
            roads: BTreeMap::new(),
            edge_tiers: BTreeMap::new(),
            edge_widths: BTreeMap::new(),
            row_nodes: BTreeMap::new(),
            column_nodes: BTreeMap::new(),
            road_count: 0,
            // The checksum of an empty graph is the FNV offset basis.
            base_version: FNV_OFFSET_BASIS,
            edit_count: 0,
        }
    }
}

/// One destination's shortest-path field over the road graph.
///
/// The field stores integer path distance from every reachable node to the
/// goal. Callers reuse it for many homes or agents heading to the same
/// workplace instead of running Dijkstra per pair.
#[derive(Debug, Clone, PartialEq)]
pub struct FlowField {
    goal_point: [f32; 2],
    goal_node: RoadNode,
    goal_access_m: f32,
    distances: BTreeMap<RoadNode, u32>,
}

impl FlowField {
    /// Goal point this field was built for.
    #[must_use]
    pub const fn goal(&self) -> [f32; 2] {
        self.goal_point
    }

    /// Goal graph node.
    #[must_use]
    pub const fn goal_node(&self) -> RoadNode {
        self.goal_node
    }

    /// Number of reachable graph nodes.
    #[must_use]
    pub fn reachable_nodes(&self) -> usize {
        self.distances.len()
    }

    /// FNV-1a checksum over the goal and every reachable distance.
    ///
    /// Two fields built for the same goal on the same graph have the same
    /// checksum. The benchmark uses this to prove that cached reuse returns
    /// exactly the field the graph would have built.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let mut hash = FNV_OFFSET_BASIS;
        fnv1a_feed(&mut hash, u64::from(self.goal_point[0].to_bits()));
        fnv1a_feed(&mut hash, u64::from(self.goal_point[1].to_bits()));
        fnv1a_feed(&mut hash, self.goal_node[0] as u32 as u64);
        fnv1a_feed(&mut hash, self.goal_node[1] as u32 as u64);
        fnv1a_feed(&mut hash, u64::from(self.goal_access_m.to_bits()));
        fnv1a_feed(&mut hash, self.distances.len() as u64);
        for (&node, &distance) in &self.distances {
            fnv1a_feed(&mut hash, node[0] as u32 as u64);
            fnv1a_feed(&mut hash, node[1] as u32 as u64);
            fnv1a_feed(&mut hash, u64::from(distance));
        }
        hash
    }
}

/// Bounded reuse cache for flow fields keyed by exact goal point.
///
/// The commute tick builds one field per workplace. When callers revisit a
/// goal, or several destinations snap to the same point, this helper returns
/// the existing field instead of running Dijkstra again. Eviction is FIFO and
/// deterministic: insertion order decides, never hashing or wall time.
///
/// Every entry stores the [`RoadGraph::change_version`] it was built from.
/// [`Self::get_or_build`] returns a field only when that token still matches
/// the graph it is given; on a mismatch it rebuilds the field in place instead
/// of returning stale distances. Calling [`Self::invalidate`] after a road
/// change also works, but is optional: a cache entry from an older graph can
/// never leak out of the safe lookup path.
///
/// [`Self::get`] is a raw lookup that ignores the graph binding. Prefer
/// [`Self::get_for`] or [`Self::get_or_build`] when a road edit may have
/// happened since the field was built.
#[derive(Debug, Clone)]
pub struct FlowFieldCache {
    fields: BTreeMap<[u32; 2], CachedField>,
    order: VecDeque<[u32; 2]>,
    capacity: usize,
    hits: u64,
    misses: u64,
    rebuilds: u64,
}

/// One cached field plus the graph identity token that produced it.
#[derive(Debug, Clone)]
struct CachedField {
    field: FlowField,
    graph_version: u64,
}

impl Default for FlowFieldCache {
    fn default() -> Self {
        Self::new(64)
    }
}

impl FlowFieldCache {
    /// Create a cache holding at most `capacity` fields.
    ///
    /// A capacity of zero is clamped to one so every successful build can be
    /// returned by reference.
    #[must_use]
    pub fn new(capacity: usize) -> Self {
        Self {
            fields: BTreeMap::new(),
            order: VecDeque::new(),
            capacity: capacity.max(1),
            hits: 0,
            misses: 0,
            rebuilds: 0,
        }
    }

    /// Return a cached field for an exact goal point, if present.
    ///
    /// This is a raw lookup: it does not compare the stored graph version with
    /// any graph. Use [`Self::get_for`] or [`Self::get_or_build`] when the road
    /// network may have changed since the field was built.
    #[must_use]
    pub fn get(&self, goal: [f32; 2]) -> Option<&FlowField> {
        self.fields
            .get(&cache_key(goal))
            .map(|cached| &cached.field)
    }

    /// Return a cached field only when it was built from this exact graph
    /// version.
    ///
    /// Does not count a hit or miss and never rebuilds. This is the read-only
    /// companion to [`Self::get_or_build`].
    #[must_use]
    pub fn get_for(&self, graph: &RoadGraph, goal: [f32; 2]) -> Option<&FlowField> {
        let cached = self.fields.get(&cache_key(goal))?;
        (cached.graph_version == graph.change_version()).then_some(&cached.field)
    }

    /// Return the field for `goal`, building or rebuilding it when needed.
    ///
    /// A cached entry is reused only when its stored graph version matches
    /// `graph`. A mismatch counts as a miss and a [`Self::rebuilds`] event,
    /// then the field is rebuilt from `graph` and replaces the stale entry in
    /// place (its FIFO position is unchanged).
    ///
    /// Returns `None` when the goal is not finite or the graph has no node for
    /// it; the miss is still counted. If a stale entry cannot be rebuilt, it is
    /// dropped so no raw [`Self::get`] can return it later. When the cache is
    /// full, the oldest inserted field is evicted first.
    pub fn get_or_build(&mut self, graph: &RoadGraph, goal: [f32; 2]) -> Option<&FlowField> {
        let key = cache_key(goal);
        let graph_version = graph.change_version();
        match self.fields.get(&key).map(|cached| cached.graph_version) {
            Some(cached_version) if cached_version == graph_version => {
                self.hits += 1;
                return self.fields.get(&key).map(|cached| &cached.field);
            }
            Some(_) => {
                self.misses += 1;
                self.rebuilds += 1;
                let Some(field) = graph.flow_to(goal) else {
                    self.fields.remove(&key);
                    self.order.retain(|queued| *queued != key);
                    return None;
                };
                let cached = self
                    .fields
                    .get_mut(&key)
                    .expect("stale cache entry was just read");
                cached.field = field;
                cached.graph_version = graph_version;
                return self.fields.get(&key).map(|cached| &cached.field);
            }
            None => {}
        }
        self.misses += 1;
        let field = graph.flow_to(goal)?;
        if self.fields.len() >= self.capacity {
            if let Some(oldest) = self.order.pop_front() {
                self.fields.remove(&oldest);
            }
        }
        self.order.push_back(key);
        self.fields.insert(
            key,
            CachedField {
                field,
                graph_version,
            },
        );
        self.fields.get(&key).map(|cached| &cached.field)
    }

    /// Number of cached fields.
    #[must_use]
    pub fn len(&self) -> usize {
        self.fields.len()
    }

    /// Whether the cache holds no field.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.fields.is_empty()
    }

    /// Maximum number of cached fields.
    #[must_use]
    pub const fn capacity(&self) -> usize {
        self.capacity
    }

    /// Grow the cache to hold at least `capacity` fields.
    ///
    /// Grow-only: a smaller request is ignored, so raising the bound never
    /// evicts an entry and existing fields keep their FIFO positions. The
    /// eviction rule itself is unchanged; once the new bound is reached the
    /// oldest insertion is still the one dropped. A zero request leaves the
    /// current bound (always at least one) untouched.
    ///
    /// The city loop calls this once per tick with the number of workplaces so
    /// a late-game roster larger than the initial estimate does not churn
    /// through the FIFO cap.
    pub fn ensure_capacity(&mut self, capacity: usize) {
        self.capacity = self.capacity.max(capacity.max(1));
    }

    /// Lookup hits since creation.
    #[must_use]
    pub const fn hits(&self) -> u64 {
        self.hits
    }

    /// Lookups that built a field, including invalid goals and stale rebuilds.
    #[must_use]
    pub const fn misses(&self) -> u64 {
        self.misses
    }

    /// Fields rebuilt in place because the graph version changed.
    ///
    /// A stale entry counts once here and once in [`Self::misses`]. Replacing
    /// a missing entry and rebuilding after [`Self::invalidate`] do not count.
    #[must_use]
    pub const fn rebuilds(&self) -> u64 {
        self.rebuilds
    }

    /// Drop every cached field. Hit, miss, and rebuild counters are cumulative
    /// for the lifetime of the cache.
    ///
    /// Call after a full graph rebuild for an immediate release; it is not
    /// required for correctness, because entries carry their graph version.
    pub fn invalidate(&mut self) {
        self.fields.clear();
        self.order.clear();
    }

    /// Drop every cached field, keeping cumulative counters.
    ///
    /// Alias for [`Self::invalidate`], retained for existing callers.
    pub fn clear(&mut self) {
        self.invalidate();
    }
}

fn cache_key(goal: [f32; 2]) -> [u32; 2] {
    // Canonicalize ±0.0 so equal coordinates share one entry.
    let bits = |value: f32| {
        if value == 0.0 {
            0.0_f32.to_bits()
        } else {
            value.to_bits()
        }
    };
    [bits(goal[0]), bits(goal[1])]
}

impl RoadGraph {
    /// Build a graph from saved road segments.
    ///
    /// Segments are split at every crossing, T-junction, and shared endpoint.
    /// Zero-length or non-axis-aligned records are ignored; saved roads are
    /// validated before they reach this point.
    pub fn build(roads: &[RoadSegment]) -> Result<Self, TrafficError> {
        if roads.len() > MAX_TRAFFIC_ROADS {
            return Err(TrafficError::TooManyRoads(roads.len()));
        }

        // Sorted row/column indexes over segment endpoints and occupied
        // perpendicular lines. These mirror the graph's `row_nodes` /
        // `column_nodes` tables: a segment scans only its own line's nodes and
        // the occupied perpendicular lines in range, never every integer metre.
        let mut vertical_by_x: BTreeMap<i32, Vec<&RoadSegment>> = BTreeMap::new();
        let mut horizontal_by_z: BTreeMap<i32, Vec<&RoadSegment>> = BTreeMap::new();
        let mut row_endpoints: BTreeMap<i32, BTreeSet<i32>> = BTreeMap::new();
        let mut column_endpoints: BTreeMap<i32, BTreeSet<i32>> = BTreeMap::new();
        let mut vertical_columns: BTreeSet<i32> = BTreeSet::new();
        let mut horizontal_rows: BTreeSet<i32> = BTreeSet::new();

        for road in roads {
            let start = road.start;
            let end = road.end;
            let horizontal = start[1] == end[1];
            let vertical = start[0] == end[0];
            // Lenient build: zero-length and non-axis-aligned records are
            // skipped rather than rejected.
            if horizontal == vertical {
                continue;
            }
            row_endpoints.entry(start[1]).or_default().insert(start[0]);
            row_endpoints.entry(end[1]).or_default().insert(end[0]);
            column_endpoints
                .entry(start[0])
                .or_default()
                .insert(start[1]);
            column_endpoints.entry(end[0]).or_default().insert(end[1]);
            if horizontal {
                horizontal_by_z.entry(start[1]).or_default().push(road);
                horizontal_rows.insert(start[1]);
            } else {
                vertical_by_x.entry(start[0]).or_default().push(road);
                vertical_columns.insert(start[0]);
            }
        }

        let mut graph = Self::default();

        for road in roads {
            let start = road.start;
            let end = road.end;
            let horizontal = start[1] == end[1];
            let vertical = start[0] == end[0];
            if horizontal == vertical {
                continue;
            }
            graph.road_count += 1;
            // Duplicate ids keep the last geometry, matching the former
            // two-pass build. `add_segment` rejects conflicts instead.
            graph.roads.insert(road.id, road.clone());

            let mut points = vec![start, end];
            if horizontal {
                let z = start[1];
                let min_x = start[0].min(end[0]);
                let max_x = start[0].max(end[0]);
                if let Some(xs) = row_endpoints.get(&z) {
                    points.extend(xs.range(min_x..=max_x).map(|&x| [x, z]));
                }
                for &x in vertical_columns.range(min_x..=max_x) {
                    let crossing = vertical_by_x.get(&x).is_some_and(|verticals| {
                        verticals.iter().any(|candidate| {
                            z >= candidate.start[1].min(candidate.end[1])
                                && z <= candidate.start[1].max(candidate.end[1])
                        })
                    });
                    if crossing {
                        points.push([x, z]);
                    }
                }
            } else {
                let x = start[0];
                let min_z = start[1].min(end[1]);
                let max_z = start[1].max(end[1]);
                if let Some(zs) = column_endpoints.get(&x) {
                    points.extend(zs.range(min_z..=max_z).map(|&z| [x, z]));
                }
                for &z in horizontal_rows.range(min_z..=max_z) {
                    let crossing = horizontal_by_z.get(&z).is_some_and(|horizontals| {
                        horizontals.iter().any(|candidate| {
                            x >= candidate.start[0].min(candidate.end[0])
                                && x <= candidate.start[0].max(candidate.end[0])
                        })
                    });
                    if crossing {
                        points.push([x, z]);
                    }
                }
            }

            // Every collinear endpoint and perpendicular crossing is already
            // in the point set, so connecting consecutive points never creates
            // an edge that spans a node and needs splitting.
            points.sort_unstable_by(|left, right| {
                left[0].cmp(&right[0]).then(left[1].cmp(&right[1]))
            });
            points.dedup();
            let direction = road.one_way.then(|| segment_direction(road));
            graph.connect_points(&points, direction, road.tier, road.width_m);
        }

        if graph.adjacency.len() > MAX_TRAFFIC_NODES {
            return Err(TrafficError::TooManyNodes(graph.adjacency.len()));
        }
        graph.base_version = graph.checksum();
        Ok(graph)
    }

    /// Append one saved road segment to an already-built graph.
    ///
    /// The split points are recomputed against the current node index: the new
    /// segment is divided at every existing graph node on its line, at every
    /// perpendicular crossing, and at its own endpoints. Existing edges that
    /// contain a new point are split, so the result is identical (checksum,
    /// nearest-node choice, and routes) to a fresh [`Self::build`] over the
    /// previous segments followed by this one.
    ///
    /// Returns `Ok(true)` when at least one new node or edge was inserted. An
    /// exact duplicate id/geometry, or a segment whose geometry is already
    /// fully covered by the graph, is accepted as a no-op and returns
    /// `Ok(false)`; the record still counts toward [`MAX_TRAFFIC_ROADS`], which
    /// mirrors `build`'s segment count.
    ///
    /// Only appends are incremental. Removing a road, changing its geometry,
    /// or re-adding an existing id with different coordinates needs a full
    /// rebuild. Re-adding an existing id with the same geometry but a different
    /// direction, surface tier, or width also rebuilds in place so edge
    /// metadata stays exact and [`Self::change_version`] advances. An append
    /// that inserts no node or edge (a duplicate id and geometry, or already
    /// covered geometry) is a no-op and leaves [`Self::change_version`]
    /// unchanged.
    ///
    /// # Errors
    ///
    /// Returns [`TrafficError::InvalidSegment`] for a zero-length,
    /// non-axis-aligned, or out-of-world segment,
    /// [`TrafficError::DuplicateRoadId`] when the id exists with different
    /// geometry, and the cap errors when the graph would exceed
    /// [`MAX_TRAFFIC_ROADS`] or [`MAX_TRAFFIC_NODES`]. Every error leaves the
    /// graph unchanged.
    pub fn add_segment(&mut self, road: &RoadSegment) -> Result<bool, TrafficError> {
        Self::validate_appended_segment(road)?;
        if let Some(existing) = self.roads.get(&road.id) {
            if existing == road {
                return Ok(false);
            }
            let metadata_change = existing.start == road.start
                && existing.end == road.end
                && (existing.one_way != road.one_way
                    || existing.tier != road.tier
                    || existing.width_m != road.width_m);
            if metadata_change {
                // A direction flip or tier/width change alters existing arcs or
                // edge metadata, which an append cannot express. Rebuilding
                // from the recorded list keeps the graph exact and advances
                // `change_version` for caches.
                let mut roads: Vec<RoadSegment> = self.roads.values().cloned().collect();
                let entry = roads
                    .iter_mut()
                    .find(|candidate| candidate.id == road.id)
                    .expect("existing road id");
                *entry = road.clone();
                *self = Self::build(&roads)?;
                return Ok(true);
            }
            return Err(TrafficError::DuplicateRoadId(road.id));
        }
        if self.road_count >= MAX_TRAFFIC_ROADS {
            return Err(TrafficError::TooManyRoads(self.road_count + 1));
        }

        let points = self.append_split_points(road);
        let new_nodes = points
            .iter()
            .filter(|&&node| !self.adjacency.contains_key(&node))
            .count();
        let resulting_nodes = self.adjacency.len().saturating_add(new_nodes);
        if resulting_nodes > MAX_TRAFFIC_NODES {
            return Err(TrafficError::TooManyNodes(resulting_nodes));
        }

        for &point in &points {
            self.split_at(point);
        }
        let direction = road.one_way.then(|| segment_direction(road));
        let changed = self.connect_points(&points, direction, road.tier, road.width_m);
        self.roads.insert(road.id, road.clone());
        self.road_count += 1;
        if changed {
            self.edit_count = self.edit_count.wrapping_add(1);
        }
        Ok(changed)
    }

    /// Append many saved segments, stopping at the first error.
    ///
    /// Returns the number of segments that inserted at least one new node or
    /// edge. Additions before the error remain applied; callers that need
    /// all-or-nothing behavior should rebuild with [`Self::build`], clone the
    /// graph, or validate first. The caps are enforced on every append.
    ///
    /// # Errors
    ///
    /// Returns the first [`TrafficError`] from [`Self::add_segment`].
    pub fn extend_segments(&mut self, roads: &[RoadSegment]) -> Result<usize, TrafficError> {
        let mut added = 0;
        for road in roads {
            if self.add_segment(road)? {
                added += 1;
            }
        }
        Ok(added)
    }

    fn validate_appended_segment(road: &RoadSegment) -> Result<(), TrafficError> {
        let limit = MAX_WORLD_COORD_M as i64;
        if road
            .start
            .iter()
            .chain(road.end.iter())
            .any(|value| i64::from(*value).abs() > limit)
        {
            return Err(TrafficError::InvalidSegment {
                id: road.id,
                reason: "coordinate_out_of_range",
            });
        }
        let dx = i64::from(road.end[0]) - i64::from(road.start[0]);
        let dz = i64::from(road.end[1]) - i64::from(road.start[1]);
        if dx == 0 && dz == 0 {
            return Err(TrafficError::InvalidSegment {
                id: road.id,
                reason: "zero_length",
            });
        }
        if dx != 0 && dz != 0 {
            return Err(TrafficError::InvalidSegment {
                id: road.id,
                reason: "not_axis_aligned",
            });
        }
        Ok(())
    }

    /// Split points for a segment appended to this graph.
    ///
    /// Every existing graph node on the segment's line is a split point, as is
    /// every perpendicular edge crossing it. That matches `build`, where the
    /// global endpoint and crossing tables already contain those points.
    fn append_split_points(&self, road: &RoadSegment) -> Vec<RoadNode> {
        let mut points = Vec::new();
        points.push(road.start);
        points.push(road.end);
        if road.start[1] == road.end[1] {
            let z = road.start[1];
            let min_x = road.start[0].min(road.end[0]);
            let max_x = road.start[0].max(road.end[0]);
            if let Some(xs) = self.row_nodes.get(&z) {
                points.extend(xs.range(min_x..=max_x).map(|&x| [x, z]));
            }
            for (&x, zs) in self.column_nodes.range(min_x..=max_x) {
                let Some(&lower) = zs.range(..z).next_back() else {
                    continue;
                };
                let Some(&upper) = zs.range((Excluded(z), Unbounded)).next() else {
                    continue;
                };
                if self.has_any_edge([x, lower], [x, upper]) {
                    points.push([x, z]);
                }
            }
        } else {
            let x = road.start[0];
            let min_z = road.start[1].min(road.end[1]);
            let max_z = road.start[1].max(road.end[1]);
            if let Some(zs) = self.column_nodes.get(&x) {
                points.extend(zs.range(min_z..=max_z).map(|&z| [x, z]));
            }
            for (&z, xs) in self.row_nodes.range(min_z..=max_z) {
                let Some(&lower) = xs.range(..x).next_back() else {
                    continue;
                };
                let Some(&upper) = xs.range((Excluded(x), Unbounded)).next() else {
                    continue;
                };
                if self.has_any_edge([lower, z], [upper, z]) {
                    points.push([x, z]);
                }
            }
        }
        points.sort_unstable_by(|left, right| left[0].cmp(&right[0]).then(left[1].cmp(&right[1])));
        points.dedup();
        points
    }

    /// Whether travel from `a` to `b` is allowed.
    fn has_edge(&self, a: RoadNode, b: RoadNode) -> bool {
        self.adjacency.get(&a).is_some_and(|neighbors| {
            neighbors
                .binary_search_by_key(&b, |&(node, _)| node)
                .is_ok()
        })
    }

    /// Whether an edge exists between `a` and `b` in either direction.
    ///
    /// Splitting and crossing detection are structural: a one-way road still
    /// crosses a perpendicular road even when the arc runs the other way.
    fn has_any_edge(&self, a: RoadNode, b: RoadNode) -> bool {
        self.has_edge(a, b) || self.has_edge(b, a)
    }

    /// Split every existing horizontal or vertical edge that contains `point`.
    fn split_at(&mut self, point: RoadNode) {
        if let Some((lower, upper)) = self.edge_containing(point, true) {
            self.split_edge(lower, upper, point);
        }
        if let Some((lower, upper)) = self.edge_containing(point, false) {
            self.split_edge(lower, upper, point);
        }
    }

    /// The existing edge on `point`'s row or column that strictly contains it.
    fn edge_containing(&self, point: RoadNode, horizontal: bool) -> Option<(RoadNode, RoadNode)> {
        let (line, coordinate) = if horizontal {
            (point[1], point[0])
        } else {
            (point[0], point[1])
        };
        let coordinates = if horizontal {
            self.row_nodes.get(&line)?
        } else {
            self.column_nodes.get(&line)?
        };
        let lower = *coordinates.range(..coordinate).next_back()?;
        let upper = *coordinates
            .range((Excluded(coordinate), Unbounded))
            .next()?;
        let (a, b) = if horizontal {
            ([lower, line], [upper, line])
        } else {
            ([line, lower], [line, upper])
        };
        self.has_any_edge(a, b).then_some((a, b))
    }

    /// Split one edge at `point`, preserving its direction.
    ///
    /// `lower` and `upper` are the graph's canonical endpoints, but either
    /// direction (or both) may be present. Removing both arcs and re-adding
    /// them undirected would silently turn a one-way road two-way, so each
    /// present arc is split along its own orientation.
    fn split_edge(&mut self, lower: RoadNode, upper: RoadNode, point: RoadNode) {
        let key = canonical_edge(lower, upper);
        let tier = self.edge_tier_or_dirt(lower, upper);
        let width_m = self.edge_width_or_default(lower, upper);
        let forward = self.has_edge(lower, upper);
        let reverse = self.has_edge(upper, lower);
        self.edge_tiers.remove(&key);
        self.edge_widths.remove(&key);
        if forward {
            self.remove_arc(lower, upper);
            self.insert_arc(lower, point, tier, width_m);
            self.insert_arc(point, upper, tier, width_m);
        }
        if reverse {
            self.remove_arc(upper, lower);
            self.insert_arc(upper, point, tier, width_m);
            self.insert_arc(point, lower, tier, width_m);
        }
    }

    /// Remove one directed arc.
    fn remove_arc(&mut self, a: RoadNode, b: RoadNode) {
        if let Some(neighbors) = self.adjacency.get_mut(&a) {
            if let Ok(index) = neighbors.binary_search_by_key(&b, |&(node, _)| node) {
                neighbors.remove(index);
            }
        }
        if let Some(neighbors) = self.reverse_adjacency.get_mut(&b) {
            if let Ok(index) = neighbors.binary_search_by_key(&a, |&(node, _)| node) {
                neighbors.remove(index);
            }
        }
    }

    /// Add both directions of an undirected edge.
    ///
    /// Returns whether any arc was new. The length is fixed by the endpoint
    /// geometry, so an existing duplicate keeps its value.
    fn insert_edge(&mut self, a: RoadNode, b: RoadNode, tier: RoadTier, width_m: u8) -> bool {
        let forward = self.insert_arc(a, b, tier, width_m);
        let reverse = self.insert_arc(b, a, tier, width_m);
        forward || reverse
    }

    /// Add one directed arc, keeping neighbor lists sorted by node.
    ///
    /// The arc lives in `adjacency` at its tail and in `reverse_adjacency` at
    /// its head. Returns whether the arc was new or its tier/width metadata
    /// changed.
    fn insert_arc(&mut self, a: RoadNode, b: RoadNode, tier: RoadTier, width_m: u8) -> bool {
        self.ensure_node(a);
        self.ensure_node(b);
        let length = edge_length(a, b);
        let key = canonical_edge(a, b);
        let inserted = insert_neighbor(&mut self.adjacency, a, b, length);
        insert_neighbor(&mut self.reverse_adjacency, b, a, length);
        let tier_changed = if tier.is_default() {
            self.edge_tiers.remove(&key).is_some()
        } else if self.edge_tiers.get(&key) == Some(&tier) {
            false
        } else {
            self.edge_tiers.insert(key, tier);
            true
        };
        let width_changed = if width_m == DEFAULT_EDGE_WIDTH_M {
            self.edge_widths.remove(&key).is_some()
        } else if self.edge_widths.get(&key) == Some(&width_m) {
            false
        } else {
            self.edge_widths.insert(key, width_m);
            true
        };
        inserted || tier_changed || width_changed
    }

    /// Ensure a node exists in the adjacency, sorted node list, grid, and
    /// row/column indexes.
    fn ensure_node(&mut self, node: RoadNode) -> bool {
        if self.adjacency.contains_key(&node) {
            return false;
        }
        self.adjacency.insert(node, Vec::new());
        let index = self.nodes.partition_point(|&existing| existing < node);
        self.nodes.insert(index, node);
        self.grid.insert(node);
        self.row_nodes.entry(node[1]).or_default().insert(node[0]);
        self.column_nodes
            .entry(node[0])
            .or_default()
            .insert(node[1]);
        true
    }

    /// Insert consecutive edges along one segment's sorted split points.
    ///
    /// Returns whether any node or edge was new. `build` and `add_segment`
    /// share this step, which is what keeps an appended graph identical to a
    /// fresh build.
    fn connect_points(
        &mut self,
        points: &[RoadNode],
        direction: Option<i64>,
        tier: RoadTier,
        width_m: u8,
    ) -> bool {
        let Some(&first) = points.first() else {
            return false;
        };
        let mut changed = self.ensure_node(first);
        for pair in points.windows(2) {
            changed |= match direction {
                // `points` is sorted ascending along the running axis, so a
                // positive direction runs low to high and a negative one runs
                // high to low.
                Some(value) if value >= 0 => self.insert_arc(pair[0], pair[1], tier, width_m),
                Some(_) => self.insert_arc(pair[1], pair[0], tier, width_m),
                None => self.insert_edge(pair[0], pair[1], tier, width_m),
            };
        }
        changed
    }

    /// Surface tier of the edge between `a` and `b`, if that edge exists.
    ///
    /// Edges default to [`RoadTier::Dirt`] when no non-default tier is stored.
    #[must_use]
    pub fn edge_tier(&self, a: RoadNode, b: RoadNode) -> Option<RoadTier> {
        self.has_any_edge(a, b)
            .then_some(self.edge_tier_or_dirt(a, b))
    }

    fn edge_tier_or_dirt(&self, a: RoadNode, b: RoadNode) -> RoadTier {
        self.edge_tiers
            .get(&canonical_edge(a, b))
            .copied()
            .unwrap_or(RoadTier::Dirt)
    }

    /// Road width of the edge between `a` and `b`, if that edge exists.
    ///
    /// Edges default to [`DEFAULT_EDGE_WIDTH_M`] (8 m) when no non-default
    /// width is stored.
    #[must_use]
    pub fn edge_width_m(&self, a: RoadNode, b: RoadNode) -> Option<u8> {
        self.has_any_edge(a, b)
            .then_some(self.edge_width_or_default(a, b))
    }

    fn edge_width_or_default(&self, a: RoadNode, b: RoadNode) -> u8 {
        self.edge_widths
            .get(&canonical_edge(a, b))
            .copied()
            .unwrap_or(DEFAULT_EDGE_WIDTH_M)
    }

    /// Derived graph statistics.
    ///
    /// Components and edge counts stay *structural*: a one-way road still
    /// connects its endpoints for stats, because callers use these numbers to
    /// describe the built network. Route reachability is directional and is
    /// answered by [`Self::distance_m`] and [`Self::flow_to`] instead.
    #[must_use]
    pub fn stats(&self) -> TrafficStats {
        let mut components = 0_usize;
        let mut seen: BTreeSet<RoadNode> = BTreeSet::new();
        for &start in &self.nodes {
            if !seen.insert(start) {
                continue;
            }
            components += 1;
            let mut stack = vec![start];
            while let Some(node) = stack.pop() {
                for neighbors in [self.adjacency.get(&node), self.reverse_adjacency.get(&node)]
                    .into_iter()
                    .flatten()
                {
                    for &(next, _) in neighbors {
                        if seen.insert(next) {
                            stack.push(next);
                        }
                    }
                }
            }
        }
        // One canonical entry per undirected pair, with the shorter of any
        // recorded arc lengths. A one-way arc appears in only one adjacency
        // list, so a plain division by two would undercount it.
        let mut edges: BTreeMap<[RoadNode; 2], u32> = BTreeMap::new();
        for (&from, neighbors) in &self.adjacency {
            for &(to, length) in neighbors {
                let key = if from < to { [from, to] } else { [to, from] };
                edges
                    .entry(key)
                    .and_modify(|known| *known = (*known).min(length))
                    .or_insert(length);
            }
        }
        let total_length: u64 = edges.values().map(|length| u64::from(*length)).sum();
        TrafficStats {
            roads: self.road_count,
            nodes: self.nodes.len(),
            edges: edges.len(),
            components,
            total_length_m: total_length as f32,
        }
    }

    /// Structural connected components, each a sorted node list.
    ///
    /// One-way arcs still connect their endpoints for this structural view,
    /// matching [`TrafficStats::components`]; route reachability remains
    /// directional. Components are ordered by their smallest node (which is
    /// also their first stored node), so the result is deterministic for a
    /// given graph content. This is derived read-only data for diagnostics
    /// such as the road-access overlay.
    #[must_use]
    pub fn components(&self) -> Vec<Vec<RoadNode>> {
        let mut seen: BTreeSet<RoadNode> = BTreeSet::new();
        let mut components = Vec::new();
        for &start in &self.nodes {
            if !seen.insert(start) {
                continue;
            }
            let mut component = Vec::new();
            let mut stack = vec![start];
            while let Some(node) = stack.pop() {
                component.push(node);
                for neighbors in [self.adjacency.get(&node), self.reverse_adjacency.get(&node)]
                    .into_iter()
                    .flatten()
                {
                    for &(next, _) in neighbors {
                        if seen.insert(next) {
                            stack.push(next);
                        }
                    }
                }
            }
            component.sort_unstable();
            components.push(component);
        }
        components
    }

    /// Whether the graph has no usable road.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.nodes.is_empty()
    }

    /// Sorted road-graph nodes for derived networks that extend the road graph.
    pub(crate) fn road_nodes(&self) -> &[RoadNode] {
        &self.nodes
    }

    /// Directed road arcs as `(from, to, length_m)` for derived walking graphs.
    ///
    /// The order is deterministic: nodes ascending, then each sorted neighbor
    /// list. One-way roads yield only their forward arc.
    pub(crate) fn road_arcs(&self) -> impl Iterator<Item = (RoadNode, RoadNode, u32)> + '_ {
        self.adjacency.iter().flat_map(|(&from, neighbors)| {
            neighbors
                .iter()
                .map(move |&(to, length)| (from, to, length))
        })
    }

    /// Distance along the road network between two world points.
    ///
    /// Each point walks to its nearest graph node, then follows the shortest
    /// path. Returns `None` when the points snap to different components.
    /// Coincident points return zero without a walk. Points off the network
    /// still work; the walking legs are included in the result.
    #[must_use]
    pub fn distance_m(&self, from: [f32; 2], to: [f32; 2]) -> Option<f32> {
        if !from.iter().chain(to.iter()).all(|value| value.is_finite()) {
            return None;
        }
        let dx = to[0] - from[0];
        let dz = to[1] - from[1];
        if dx * dx + dz * dz <= 0.000_1 {
            return Some(0.0);
        }
        let (start, start_access) = self.nearest_node(from)?;
        let (goal, goal_access) = self.nearest_node(to)?;
        let path = self.shortest_path(start, goal)?;
        Some(start_access + path as f32 + goal_access)
    }

    /// Free-flow travel time along the fastest tier-weighted route.
    ///
    /// Edge travel time is scaled by [`RoadTier::travel_time_multiplier`], so
    /// an avenue route can win over a shorter dirt route. Access legs from the
    /// endpoints to their nearest graph nodes are included at the same speed.
    /// One-way direction rules match [`Self::distance_m`].
    ///
    /// Returns `None` for non-finite points, a non-positive or non-finite
    /// speed, disconnected nodes, or a non-finite result.
    #[must_use]
    pub fn travel_time_seconds(&self, from: [f32; 2], to: [f32; 2], speed_mps: f32) -> Option<f32> {
        if !from.iter().chain(to.iter()).all(|value| value.is_finite())
            || !speed_mps.is_finite()
            || speed_mps <= 0.0
        {
            return None;
        }
        let dx = to[0] - from[0];
        let dz = to[1] - from[1];
        if dx * dx + dz * dz <= 0.000_1 {
            return travel_time_seconds(0.0, speed_mps);
        }
        let (start, start_access) = self.nearest_node(from)?;
        let (goal, goal_access) = self.nearest_node(to)?;
        let units = self.shortest_travel_time_units(start, goal)?;
        let metres = f64::from(start_access) + units as f64 / 4.0 + f64::from(goal_access);
        if !metres.is_finite() || metres < 0.0 || metres > f64::from(f32::MAX) {
            return None;
        }
        travel_time_seconds(metres as f32, speed_mps)
    }

    /// Polyline from `from` to `to` along the road network.
    ///
    /// Each endpoint walks straight to its nearest graph node; the result is
    /// `from`, the node path in travel order, then `to`. Consecutive duplicate
    /// points are dropped. Coincident endpoints return a two-point degenerate
    /// polyline `[from, to]`, matching [`Self::distance_m`], even when the
    /// graph is empty.
    ///
    /// Distances use the same integer metre weights as [`Self::distance_m`].
    /// Equal-length alternatives resolve to the lexicographically smallest
    /// predecessor node, so repeated builds return the same polyline. Returns
    /// `None` when an endpoint is non-finite, the graph has no nodes, or the
    /// snapped nodes are disconnected.
    #[must_use]
    pub fn route_points(&self, from: [f32; 2], to: [f32; 2]) -> Option<Vec<[f32; 2]>> {
        if !from.iter().chain(to.iter()).all(|value| value.is_finite()) {
            return None;
        }
        let dx = to[0] - from[0];
        let dz = to[1] - from[1];
        if dx * dx + dz * dz <= 0.000_1 {
            return Some(vec![from, to]);
        }
        let (start, _) = self.nearest_node(from)?;
        let (goal, _) = self.nearest_node(to)?;
        let (_, nodes) = self.path_nodes(start, goal)?;

        let mut points = Vec::with_capacity(nodes.len() + 2);
        push_unique_point(&mut points, from);
        for node in nodes {
            push_unique_point(&mut points, [node[0] as f32, node[1] as f32]);
        }
        push_unique_point(&mut points, to);
        Some(points)
    }

    /// Polyline from `from` to `to` minimizing caller-supplied edge weights.
    ///
    /// This is the edge-weight shortest-path helper behind congestion-aware
    /// routing. `edge_weight(from, to, length_m)` is called for each directed
    /// arc the search examines; it should be pure and deterministic, and a
    /// returned weight of `0` is clamped to `1` so every edge has positive
    /// cost. Weights saturate on addition and never use floating-point
    /// ordering inside the search.
    ///
    /// Endpoint snapping, walking legs, degenerate coincident results, invalid
    /// input rejection, and deterministic equal-weight tie-breaking match
    /// [`Self::route_points`]: the lexicographically smallest predecessor node
    /// wins. One-way arcs are honored because only legal directed adjacency is
    /// relaxed.
    #[must_use]
    pub fn route_points_with_weight<F>(
        &self,
        from: [f32; 2],
        to: [f32; 2],
        mut edge_weight: F,
    ) -> Option<Vec<[f32; 2]>>
    where
        F: FnMut(RoadNode, RoadNode, u32) -> u64,
    {
        if !from.iter().chain(to.iter()).all(|value| value.is_finite()) {
            return None;
        }
        let dx = to[0] - from[0];
        let dz = to[1] - from[1];
        if dx * dx + dz * dz <= 0.000_1 {
            return Some(vec![from, to]);
        }
        let (start, _) = self.nearest_node(from)?;
        let (goal, _) = self.nearest_node(to)?;
        let nodes = self.path_nodes_with_weight(start, goal, &mut edge_weight)?;

        let mut points = Vec::with_capacity(nodes.len() + 2);
        push_unique_point(&mut points, from);
        for node in nodes {
            push_unique_point(&mut points, [node[0] as f32, node[1] as f32]);
        }
        push_unique_point(&mut points, to);
        Some(points)
    }

    /// Fixed-point cost of one directed edge under a given load.
    ///
    /// The cost is free-flow travel time in quarter-metre units (edge length
    /// scaled by [`RoadTier::travel_time_multiplier`]) multiplied by the
    /// bounded [`congestion_factor`] for `load` and the edge's width/tier
    /// capacity, all scaled by `1_000_000` so pathfinding can stay integer.
    /// Returns `None` when the directed arc `from -> to` does not exist, so a
    /// one-way reverse arc is rejected. Loads above capacity saturate at
    /// [`MAX_CONGESTION_FACTOR`] and the result stays finite.
    #[must_use]
    pub fn congestion_edge_cost_units(
        &self,
        from: RoadNode,
        to: RoadNode,
        load: u64,
    ) -> Option<u64> {
        let neighbors = self.adjacency.get(&from)?;
        let index = neighbors
            .binary_search_by_key(&to, |&(node, _)| node)
            .ok()?;
        let (_, length) = neighbors[index];
        Some(self.congestion_route_weight(from, to, length, load))
    }

    fn congestion_route_weight(
        &self,
        from: RoadNode,
        to: RoadNode,
        length_m: u32,
        load: u64,
    ) -> u64 {
        let tier = self.edge_tier_or_dirt(from, to);
        let width_m = self.edge_width_or_default(from, to);
        let capacity = edge_daily_capacity_width(tier, width_m);
        let free_flow_units = u64::from(length_m).saturating_mul(travel_time_quarter_units(tier));
        free_flow_units.saturating_mul(congestion_factor_units(load, capacity))
    }

    /// Aggregate commute routes into an undirected edge-load report.
    ///
    /// Every accepted flow is routed with [`Self::route_points`] and its trips
    /// are added to every graph edge on the polyline. Load is undirected, so a
    /// flow from A to B and one from B to A charge the same edges. Walking legs
    /// at off-network endpoints contribute to
    /// [`CongestionReport::total_route_length_m`] but not to edge load,
    /// because they are access, not road capacity.
    ///
    /// At most `max_flows.min(MAX_CONGESTION_FLOWS)` input flows are routed.
    /// Every other input flow is counted in
    /// [`CongestionReport::skipped_flows`], as are flows with a non-finite
    /// endpoint, zero trips, or no road path. A trip count above
    /// [`MAX_CONGESTION_TRIPS_PER_FLOW`] saturates. The report is deterministic:
    /// input order and flow direction do not change its loads or checksum.
    ///
    /// This is a diagnostic model over the derived graph. It does not feed job
    /// allocation, route choice, stored travel time, or save data.
    ///
    /// # Errors
    ///
    /// Returns [`TrafficError::TooManyCongestionEdges`] when the accepted
    /// routes touch more than [`MAX_CONGESTION_EDGES`] distinct edges.
    pub fn congestion(
        &self,
        flows: &[CommuteFlow],
        max_flows: usize,
    ) -> Result<CongestionReport, TrafficError> {
        self.congestion_with_edge_cap(flows, max_flows, MAX_CONGESTION_EDGES)
    }

    fn congestion_with_edge_cap(
        &self,
        flows: &[CommuteFlow],
        max_flows: usize,
        max_edges: usize,
    ) -> Result<CongestionReport, TrafficError> {
        let flow_limit = max_flows.min(MAX_CONGESTION_FLOWS);
        let mut loads: BTreeMap<[RoadNode; 2], u64> = BTreeMap::new();
        let mut route_lengths: Vec<f64> = Vec::new();
        let mut routed_flows = 0_usize;
        let mut total_trips = 0_u64;

        for flow in flows.iter().take(flow_limit) {
            if flow.trips == 0
                || !flow
                    .from
                    .iter()
                    .chain(flow.to.iter())
                    .all(|value| value.is_finite())
            {
                continue;
            }
            let Some(points) = self.route_points(flow.from, flow.to) else {
                continue;
            };
            let trips = u64::from(flow.trips.min(MAX_CONGESTION_TRIPS_PER_FLOW));
            self.accumulate_congestion_route(&points, trips, &mut loads, max_edges)?;
            routed_flows += 1;
            total_trips = total_trips.saturating_add(trips);
            route_lengths.push(polyline_length_m(&points));
        }

        // Sorting makes the total independent of input order even when the
        // f64 sum rounds, so the checksum is a pure function of the flow
        // multiset.
        route_lengths.sort_by(f64::total_cmp);
        let total_route_length_m = route_lengths.into_iter().sum();
        Ok(build_congestion_report(
            &loads,
            &self.edge_tiers,
            &self.edge_widths,
            routed_flows,
            flows.len().saturating_sub(routed_flows),
            total_trips,
            total_route_length_m,
        ))
    }

    fn accumulate_congestion_route(
        &self,
        points: &[[f32; 2]],
        trips: u64,
        loads: &mut BTreeMap<[RoadNode; 2], u64>,
        max_edges: usize,
    ) -> Result<(), TrafficError> {
        for pair in points.windows(2) {
            let (Some(from), Some(to)) = (point_as_road_node(pair[0]), point_as_road_node(pair[1]))
            else {
                continue;
            };
            if from == to || !self.has_edge(from, to) {
                continue;
            }
            let key = if from < to { [from, to] } else { [to, from] };
            match loads.get_mut(&key) {
                Some(load) => *load = load.saturating_add(trips),
                None => {
                    if loads.len() >= max_edges {
                        return Err(TrafficError::TooManyCongestionEdges(
                            loads.len().saturating_add(1),
                        ));
                    }
                    loads.insert(key, trips);
                }
            }
        }
        Ok(())
    }

    /// Aggregate commute routes with deterministic congestion-aware assignment.
    ///
    /// Same accepted-flow rules, caps, saturation, walking-leg handling, and
    /// [`CongestionReport`] shape as [`Self::congestion`], but each flow is
    /// routed over edge weights that combine tier/width free-flow travel time
    /// with the bounded congestion factor (`1 + load/capacity`, capped at
    /// [`MAX_CONGESTION_FACTOR`]) from the other flows' current routes. The
    /// default runs [`DEFAULT_CONGESTION_ITERATIONS`] passes.
    ///
    /// # Errors
    ///
    /// Returns [`TrafficError::TooManyCongestionEdges`] when the accepted
    /// routes touch more than [`MAX_CONGESTION_EDGES`] distinct edges.
    pub fn congestion_aware(
        &self,
        flows: &[CommuteFlow],
        max_flows: usize,
    ) -> Result<CongestionReport, TrafficError> {
        self.congestion_with_routing(flows, max_flows, DEFAULT_CONGESTION_ITERATIONS)
    }

    /// Congestion-aware assignment with an explicit iteration bound.
    ///
    /// Each iteration visits accepted flows in a canonical undirected-endpoint
    /// order and re-routes one flow at a time, removing its previous route
    /// load, choosing the cheapest route under the other flows' current loads,
    /// and charging the new route immediately. Flows that share a short and a
    /// longer parallel route therefore shift deterministically onto the longer
    /// route as the short edge saturates, while every final load and factor is
    /// the sum of the routes actually assigned in the report. Iteration
    /// `0` is treated as `1`; values above [`MAX_CONGESTION_ITERATIONS`] are
    /// clamped, and the loop stops early when an iteration changes no route
    /// (a deterministic fixed-point convergence bound, no wall clock or
    /// randomness).
    ///
    /// One-way direction, width/tier capacity, trip saturation, invalid or
    /// unreachable flow skipping, and walking legs match [`Self::congestion`].
    /// On a default all-dirt single-route network the report is identical to
    /// [`Self::congestion`].
    ///
    /// # Errors
    ///
    /// Returns [`TrafficError::TooManyCongestionEdges`] when the accepted
    /// routes touch more than [`MAX_CONGESTION_EDGES`] distinct edges.
    pub fn congestion_with_routing(
        &self,
        flows: &[CommuteFlow],
        max_flows: usize,
        iterations: usize,
    ) -> Result<CongestionReport, TrafficError> {
        self.congestion_with_routing_and_edge_cap(
            flows,
            max_flows,
            iterations,
            MAX_CONGESTION_EDGES,
        )
    }

    fn congestion_with_routing_and_edge_cap(
        &self,
        flows: &[CommuteFlow],
        max_flows: usize,
        iterations: usize,
        max_edges: usize,
    ) -> Result<CongestionReport, TrafficError> {
        let flow_limit = max_flows.min(MAX_CONGESTION_FLOWS);
        let iteration_limit = iterations.clamp(1, MAX_CONGESTION_ITERATIONS);
        let mut accepted: Vec<&CommuteFlow> = flows
            .iter()
            .take(flow_limit)
            .filter(|flow| {
                flow.trips != 0
                    && flow
                        .from
                        .iter()
                        .chain(flow.to.iter())
                        .all(|value| value.is_finite())
            })
            .collect();
        accepted.sort_by(|left, right| compare_flow_order(left, right));
        let trips: Vec<u64> = accepted
            .iter()
            .map(|flow| u64::from(flow.trips.min(MAX_CONGESTION_TRIPS_PER_FLOW)))
            .collect();
        let mut states: Vec<Option<AssignedRoute>> = vec![None; accepted.len()];
        let mut unreachable = vec![false; accepted.len()];
        let mut loads: BTreeMap<[RoadNode; 2], u64> = BTreeMap::new();

        for iteration in 0..iteration_limit {
            let mut changed = false;
            for index in 0..accepted.len() {
                if unreachable[index] {
                    continue;
                }
                let flow = accepted[index];
                let old = states[index].take();
                if let Some(route) = old.as_ref() {
                    uncharge_congestion_edges(&route.edges, trips[index], &mut loads);
                }
                let points = self.route_points_with_weight(
                    flow.from,
                    flow.to,
                    |from_node, to_node, length| {
                        let key = canonical_edge(from_node, to_node);
                        let load = loads.get(&key).copied().unwrap_or(0);
                        self.congestion_route_weight(from_node, to_node, length, load)
                    },
                );
                let Some(points) = points else {
                    if let Some(route) = old {
                        charge_congestion_edges(&route.edges, trips[index], &mut loads, max_edges)?;
                        states[index] = Some(route);
                    } else {
                        unreachable[index] = true;
                    }
                    continue;
                };
                let edges = self.congestion_route_edges(&points);
                charge_congestion_edges(&edges, trips[index], &mut loads, max_edges)?;
                let length_m = polyline_length_m(&points);
                if old.as_ref().is_none_or(|route| route.edges != edges) {
                    changed = true;
                }
                states[index] = Some(AssignedRoute { edges, length_m });
            }
            if iteration > 0 && !changed {
                break;
            }
        }

        let mut routed_flows = 0_usize;
        let mut total_trips = 0_u64;
        let mut route_lengths: Vec<f64> = Vec::new();
        for (index, state) in states.iter().enumerate() {
            if let Some(route) = state {
                routed_flows += 1;
                total_trips = total_trips.saturating_add(trips[index]);
                route_lengths.push(route.length_m);
            }
        }
        route_lengths.sort_by(f64::total_cmp);
        let total_route_length_m = route_lengths.into_iter().sum();
        Ok(build_congestion_report(
            &loads,
            &self.edge_tiers,
            &self.edge_widths,
            routed_flows,
            flows.len().saturating_sub(routed_flows),
            total_trips,
            total_route_length_m,
        ))
    }

    fn congestion_route_edges(&self, points: &[[f32; 2]]) -> Vec<[RoadNode; 2]> {
        let mut edges = Vec::new();
        for pair in points.windows(2) {
            let (Some(from), Some(to)) = (point_as_road_node(pair[0]), point_as_road_node(pair[1]))
            else {
                continue;
            };
            if from == to || !self.has_edge(from, to) {
                continue;
            }
            edges.push(canonical_edge(from, to));
        }
        edges
    }

    /// Build a flow field from the goal to every node that can reach it.
    ///
    /// This is the shared-destination primitive: one Dijkstra per workplace,
    /// school, or service instead of one per home/workplace pair. The search
    /// runs over incoming arcs, so a node appears only when travel *towards*
    /// the goal is legal. A one-way road therefore contributes its upstream
    /// side but not its downstream side.
    #[must_use]
    pub fn flow_to(&self, goal: [f32; 2]) -> Option<FlowField> {
        if !goal.iter().all(|value| value.is_finite()) {
            return None;
        }
        let (goal_node, goal_access_m) = self.nearest_node(goal)?;
        let mut distances: BTreeMap<RoadNode, u32> = BTreeMap::new();
        distances.insert(goal_node, 0);
        let mut heap: BinaryHeap<Reverse<(u32, RoadNode)>> = BinaryHeap::new();
        heap.push(Reverse((0, goal_node)));
        while let Some(Reverse((distance, node))) = heap.pop() {
            if distances.get(&node).is_some_and(|&known| distance > known) {
                continue;
            }
            let Some(neighbors) = self.reverse_adjacency.get(&node) else {
                continue;
            };
            for &(next, weight) in neighbors {
                let candidate = distance.saturating_add(weight);
                let known = distances.get(&next).copied();
                if known.is_none_or(|value| candidate < value) {
                    distances.insert(next, candidate);
                    heap.push(Reverse((candidate, next)));
                }
            }
        }
        Some(FlowField {
            goal_point: goal,
            goal_node,
            goal_access_m,
            distances,
        })
    }

    /// Distance from a point to a flow field goal.
    ///
    /// Returns `None` when the point snaps to an unreachable component.
    #[must_use]
    pub fn flow_distance_m(&self, from: [f32; 2], field: &FlowField) -> Option<f32> {
        if !from.iter().all(|value| value.is_finite()) {
            return None;
        }
        let dx = field.goal_point[0] - from[0];
        let dz = field.goal_point[1] - from[1];
        if dx * dx + dz * dz <= 0.000_1 {
            return Some(0.0);
        }
        let (start, start_access) = self.nearest_node(from)?;
        let path = *field.distances.get(&start)?;
        Some(start_access + path as f32 + field.goal_access_m)
    }

    /// Straight-line distance between two points, used as a fallback.
    #[must_use]
    pub fn straight_line_m(from: [f32; 2], to: [f32; 2]) -> f32 {
        let dx = to[0] - from[0];
        let dz = to[1] - from[1];
        (dx * dx + dz * dz).sqrt()
    }

    /// FNV-1a checksum over the derived graph.
    ///
    /// This is the stable content fingerprint used by saves, tests, and the
    /// bridge. It is not the cache identity token: use
    /// [`Self::change_version`] for invalidating derived caches.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let mut hash = FNV_OFFSET_BASIS;
        for &node in &self.nodes {
            fnv1a_feed(&mut hash, node[0] as u32 as u64);
            fnv1a_feed(&mut hash, node[1] as u32 as u64);
            if let Some(neighbors) = self.adjacency.get(&node) {
                for &(next, length) in neighbors {
                    fnv1a_feed(&mut hash, next[0] as u32 as u64);
                    fnv1a_feed(&mut hash, next[1] as u32 as u64);
                    fnv1a_feed(&mut hash, u64::from(length));
                }
            }
        }
        for (edge, tier) in &self.edge_tiers {
            fnv1a_feed(&mut hash, edge[0][0] as u32 as u64);
            fnv1a_feed(&mut hash, edge[0][1] as u32 as u64);
            fnv1a_feed(&mut hash, edge[1][0] as u32 as u64);
            fnv1a_feed(&mut hash, edge[1][1] as u32 as u64);
            for byte in tier.as_str().bytes() {
                fnv1a_feed(&mut hash, u64::from(byte));
            }
        }
        for (edge, &width_m) in &self.edge_widths {
            fnv1a_feed(&mut hash, edge[0][0] as u32 as u64);
            fnv1a_feed(&mut hash, edge[0][1] as u32 as u64);
            fnv1a_feed(&mut hash, edge[1][0] as u32 as u64);
            fnv1a_feed(&mut hash, edge[1][1] as u32 as u64);
            fnv1a_feed(&mut hash, u64::from(width_m));
        }
        hash
    }

    /// Cheap identity token for the graph's current contents and edit lineage.
    ///
    /// Two graphs built from the same segment list start with the same token.
    /// A structural [`Self::add_segment`] advances the token; a no-op append
    /// leaves it unchanged. The token is derived from the build-time content
    /// checksum and a local edit count, so it is deterministic for a given
    /// construction sequence and needs no I/O or graph scan to read.
    ///
    /// A full rebuild of an appended graph produces a *different* token even
    /// when the content matches (the edit count restarts). That is
    /// conservative: caches keyed on this token rebuild once instead of
    /// risking a stale field, then settle again. Do not use the token as a
    /// save-format checksum; [`Self::checksum`] is the stable content hash.
    #[must_use]
    pub const fn change_version(&self) -> u64 {
        mix64(self.base_version ^ self.edit_count.wrapping_mul(GRAPH_VERSION_GOLDEN))
    }

    /// Nearest graph node to a world point and the straight-line distance to
    /// it, in metres.
    ///
    /// The lookup uses the uniform node grid built with the graph. It expands
    /// cell rings around the query until an arithmetic bound proves that no
    /// unvisited cell can contain a closer node, then returns. Equal distances
    /// resolve to the lexicographically smallest node, exactly matching
    /// [`Self::nearest_node_linear`]. Non-finite points, an empty graph, points
    /// more than one cell outside the node bounds, and pathological sparse
    /// graphs fall back to the exact linear scan.
    #[must_use]
    pub fn nearest_node(&self, point: [f32; 2]) -> Option<(RoadNode, f32)> {
        if !point.iter().all(|value| value.is_finite())
            || self.grid.is_empty()
            || !self
                .grid
                .contains_query_cell([query_cell(point[0]), query_cell(point[1])])
        {
            return self.nearest_node_linear(point);
        }

        let cell = [query_cell(point[0]), query_cell(point[1])];
        let mut best: Option<(RoadNode, f32)> = None;
        for ring in 0..=NEAREST_MAX_RINGS {
            let min_x = cell[0].saturating_sub(ring);
            let max_x = cell[0].saturating_add(ring);
            let min_z = cell[1].saturating_sub(ring);
            let max_z = cell[1].saturating_add(ring);
            if ring == 0 {
                self.scan_cell((cell[0], cell[1]), point, &mut best);
            } else {
                for x in min_x..=max_x {
                    self.scan_cell((x, min_z), point, &mut best);
                    self.scan_cell((x, max_z), point, &mut best);
                }
                for z in min_z.saturating_add(1)..max_z {
                    self.scan_cell((min_x, z), point, &mut best);
                    self.scan_cell((max_x, z), point, &mut best);
                }
            }
            let Some((_, best_distance)) = best else {
                continue;
            };
            if ring_proves_nearest(
                [min_x, min_z],
                [max_x, max_z],
                point,
                best_distance,
                self.grid.max_abs_coord,
            ) {
                return best;
            }
        }
        self.nearest_node_linear(point)
    }

    /// Exact linear nearest-node scan, retained as the reference.
    ///
    /// This scans every node and uses the same distance expression and
    /// tie-break as the indexed path. Tests and the traffic microbenchmark use
    /// it to prove the index returns identical nodes and distances.
    #[must_use]
    pub fn nearest_node_linear(&self, point: [f32; 2]) -> Option<(RoadNode, f32)> {
        let mut best: Option<(RoadNode, f32)> = None;
        for &node in &self.nodes {
            let distance = node_distance(node, point);
            if closer(node, distance, best) {
                best = Some((node, distance));
            }
        }
        best
    }

    fn scan_cell(&self, cell: (i32, i32), point: [f32; 2], best: &mut Option<(RoadNode, f32)>) {
        let Some(nodes) = self.grid.cells.get(&cell) else {
            return;
        };
        for &node in nodes {
            let distance = node_distance(node, point);
            if closer(node, distance, *best) {
                *best = Some((node, distance));
            }
        }
    }

    fn shortest_path(&self, start: RoadNode, goal: RoadNode) -> Option<u32> {
        if start == goal {
            return Some(0);
        }
        let mut distances: BTreeMap<RoadNode, u32> = BTreeMap::new();
        distances.insert(start, 0);
        let mut heap: BinaryHeap<Reverse<(u32, RoadNode)>> = BinaryHeap::new();
        heap.push(Reverse((0, start)));
        while let Some(Reverse((distance, node))) = heap.pop() {
            if node == goal {
                return Some(distance);
            }
            if distances.get(&node).is_some_and(|&known| distance > known) {
                continue;
            }
            let Some(neighbors) = self.adjacency.get(&node) else {
                continue;
            };
            for &(next, weight) in neighbors {
                let candidate = distance.saturating_add(weight);
                let known = distances.get(&next).copied();
                if known.is_none_or(|value| candidate < value) {
                    distances.insert(next, candidate);
                    heap.push(Reverse((candidate, next)));
                }
            }
        }
        None
    }

    /// Tier-weighted shortest path in quarter-metre travel-time units.
    fn shortest_travel_time_units(&self, start: RoadNode, goal: RoadNode) -> Option<u64> {
        if start == goal {
            return Some(0);
        }
        let mut distances: BTreeMap<RoadNode, u64> = BTreeMap::new();
        distances.insert(start, 0);
        let mut heap: BinaryHeap<Reverse<(u64, RoadNode)>> = BinaryHeap::new();
        heap.push(Reverse((0, start)));
        while let Some(Reverse((distance, node))) = heap.pop() {
            if node == goal {
                return Some(distance);
            }
            if distances.get(&node).is_some_and(|&known| distance > known) {
                continue;
            }
            let Some(neighbors) = self.adjacency.get(&node) else {
                continue;
            };
            for &(next, length) in neighbors {
                let tier = self.edge_tier_or_dirt(node, next);
                let weight = u64::from(length) * travel_time_quarter_units(tier);
                let candidate = distance.saturating_add(weight);
                let known = distances.get(&next).copied();
                if known.is_none_or(|value| candidate < value) {
                    distances.insert(next, candidate);
                    heap.push(Reverse((candidate, next)));
                }
            }
        }
        None
    }

    /// Shortest-path node sequence from `start` to `goal`.
    ///
    /// Runs the full Dijkstra pass instead of stopping at the goal so equal
    /// distance alternatives are still comparable. An equal-length candidate
    /// replaces the predecessor only when its node sorts lower, which makes
    /// the reconstructed path independent of heap insertion order.
    fn path_nodes(&self, start: RoadNode, goal: RoadNode) -> Option<(u32, Vec<RoadNode>)> {
        if start == goal {
            return Some((0, vec![start]));
        }
        let mut distances: BTreeMap<RoadNode, u32> = BTreeMap::new();
        let mut previous: BTreeMap<RoadNode, RoadNode> = BTreeMap::new();
        distances.insert(start, 0);
        let mut heap: BinaryHeap<Reverse<(u32, RoadNode)>> = BinaryHeap::new();
        heap.push(Reverse((0, start)));
        while let Some(Reverse((distance, node))) = heap.pop() {
            if distances.get(&node).is_some_and(|&known| distance > known) {
                continue;
            }
            let Some(neighbors) = self.adjacency.get(&node) else {
                continue;
            };
            for &(next, weight) in neighbors {
                let candidate = distance.saturating_add(weight);
                let known = distances.get(&next).copied();
                let shorter = known.is_none_or(|value| candidate < value);
                let tie =
                    known == Some(candidate) && previous.get(&next).is_none_or(|&pred| node < pred);
                if shorter || tie {
                    distances.insert(next, candidate);
                    previous.insert(next, node);
                    heap.push(Reverse((candidate, next)));
                }
            }
        }

        let total = *distances.get(&goal)?;
        let mut path = vec![goal];
        let mut cursor = goal;
        while cursor != start {
            cursor = *previous.get(&cursor)?;
            path.push(cursor);
        }
        path.reverse();
        Some((total, path))
    }

    /// Weighted shortest-path node sequence with the same deterministic
    /// predecessor tie-break as [`Self::path_nodes`].
    fn path_nodes_with_weight<F>(
        &self,
        start: RoadNode,
        goal: RoadNode,
        edge_weight: &mut F,
    ) -> Option<Vec<RoadNode>>
    where
        F: FnMut(RoadNode, RoadNode, u32) -> u64,
    {
        if start == goal {
            return Some(vec![start]);
        }
        let mut distances: BTreeMap<RoadNode, u64> = BTreeMap::new();
        let mut previous: BTreeMap<RoadNode, RoadNode> = BTreeMap::new();
        distances.insert(start, 0);
        let mut heap: BinaryHeap<Reverse<(u64, RoadNode)>> = BinaryHeap::new();
        heap.push(Reverse((0, start)));
        while let Some(Reverse((distance, node))) = heap.pop() {
            if distances.get(&node).is_some_and(|&known| distance > known) {
                continue;
            }
            let Some(neighbors) = self.adjacency.get(&node) else {
                continue;
            };
            for &(next, length) in neighbors {
                let weight = edge_weight(node, next, length).max(1);
                let candidate = distance.saturating_add(weight);
                let known = distances.get(&next).copied();
                let shorter = known.is_none_or(|value| candidate < value);
                let tie =
                    known == Some(candidate) && previous.get(&next).is_none_or(|&pred| node < pred);
                if shorter || tie {
                    distances.insert(next, candidate);
                    previous.insert(next, node);
                    heap.push(Reverse((candidate, next)));
                }
            }
        }
        if !distances.contains_key(&goal) {
            return None;
        }
        let mut path = vec![goal];
        let mut cursor = goal;
        while cursor != start {
            cursor = *previous.get(&cursor)?;
            path.push(cursor);
        }
        path.reverse();
        Some(path)
    }
}

fn push_unique_point(points: &mut Vec<[f32; 2]>, point: [f32; 2]) {
    if points.last() != Some(&point) {
        points.push(point);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn road(id: u64, start: [i32; 2], end: [i32; 2]) -> RoadSegment {
        RoadSegment {
            id,
            start,
            end,
            width_m: 8,
            one_way: false,
            tier: RoadTier::Dirt,
        }
    }

    #[test]
    fn an_empty_network_has_no_paths() {
        let graph = RoadGraph::build(&[]).expect("build");
        assert!(graph.is_empty());
        assert_eq!(graph.stats(), TrafficStats::default());
        assert_eq!(graph.distance_m([0.0, 0.0], [10.0, 0.0]), None);
        assert_eq!(graph.checksum(), RoadGraph::default().checksum());
    }

    #[test]
    fn a_single_segment_connects_its_endpoints() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [20, 0])]).expect("build");
        let stats = graph.stats();
        assert_eq!(stats.roads, 1);
        assert_eq!(stats.nodes, 2);
        assert_eq!(stats.edges, 1);
        assert_eq!(stats.components, 1);
        assert!((stats.total_length_m - 20.0).abs() < 0.001);
        assert!(stats.connected());
        assert!((graph.distance_m([0.0, 0.0], [20.0, 0.0]).expect("path") - 20.0).abs() < 0.001);
        assert_eq!(graph.distance_m([5.0, 0.0], [5.0, 0.0]), Some(0.0));
    }

    #[test]
    fn an_l_shaped_network_routes_around_the_corner() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [10, 0]), road(2, [10, 0], [10, 10])])
            .expect("build");
        let distance = graph.distance_m([0.0, 0.0], [10.0, 10.0]).expect("path");
        assert!((distance - 20.0).abs() < 0.001);
        assert!(graph.distance_m([0.0, 0.0], [10.0, 10.0]).expect("path") < 21.0);
    }

    #[test]
    fn crossing_segments_split_at_the_intersection() {
        let graph = RoadGraph::build(&[road(1, [0, 5], [20, 5]), road(2, [10, 0], [10, 20])])
            .expect("build");
        let stats = graph.stats();
        assert_eq!(stats.nodes, 5);
        assert_eq!(stats.edges, 4);
        assert_eq!(stats.components, 1);
        assert!((graph.distance_m([0.0, 5.0], [10.0, 20.0]).expect("path") - 25.0).abs() < 0.001);
    }

    #[test]
    fn a_t_junction_endpoint_splits_the_through_road() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [20, 0]), road(2, [10, 0], [10, 10])])
            .expect("build");
        let stats = graph.stats();
        assert_eq!(stats.nodes, 4);
        assert_eq!(stats.edges, 3);
        assert!((graph.distance_m([0.0, 0.0], [10.0, 10.0]).expect("path") - 20.0).abs() < 0.001);
    }

    #[test]
    fn disconnected_components_have_no_path() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [10, 0]), road(2, [50, 50], [60, 50])])
            .expect("build");
        let stats = graph.stats();
        assert_eq!(stats.components, 2);
        assert!(!stats.connected());
        assert_eq!(graph.distance_m([0.0, 0.0], [50.0, 50.0]), None);
    }

    #[test]
    fn off_network_points_include_walking_legs() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [20, 0])]).expect("build");
        let distance = graph.distance_m([-3.0, 4.0], [23.0, 4.0]).expect("path");
        assert!((distance - 30.0).abs() < 0.001);
    }

    #[test]
    fn route_points_follow_a_straight_segment() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [20, 0])]).expect("build");
        let points = graph.route_points([0.0, 0.0], [20.0, 0.0]).expect("route");
        assert_eq!(points, vec![[0.0, 0.0], [20.0, 0.0]]);
    }

    #[test]
    fn route_points_turn_at_an_l_corner() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [10, 0]), road(2, [10, 0], [10, 10])])
            .expect("build");
        let points = graph.route_points([0.0, 0.0], [10.0, 10.0]).expect("route");
        assert_eq!(points, vec![[0.0, 0.0], [10.0, 0.0], [10.0, 10.0]]);
    }

    #[test]
    fn route_points_include_both_walking_legs() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [20, 0])]).expect("build");
        let points = graph.route_points([-3.0, 4.0], [23.0, 4.0]).expect("route");
        assert_eq!(
            points,
            vec![[-3.0, 4.0], [0.0, 0.0], [20.0, 0.0], [23.0, 4.0]]
        );
        let length: f32 = points
            .windows(2)
            .map(|pair| {
                let dx = pair[1][0] - pair[0][0];
                let dz = pair[1][1] - pair[0][1];
                (dx * dx + dz * dz).sqrt()
            })
            .sum();
        assert!((length - 30.0).abs() < 0.001);
    }

    #[test]
    fn route_points_reject_invalid_or_disconnected_pairs() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [10, 0]), road(2, [50, 50], [60, 50])])
            .expect("build");
        assert_eq!(graph.route_points([0.0, 0.0], [50.0, 50.0]), None);
        assert_eq!(graph.route_points([f32::NAN, 0.0], [0.0, 0.0]), None);
        assert_eq!(
            RoadGraph::build(&[])
                .expect("build")
                .route_points([0.0, 0.0], [10.0, 0.0]),
            None
        );
        assert_eq!(
            RoadGraph::build(&[])
                .expect("build")
                .route_points([5.0, 5.0], [5.0, 5.0]),
            Some(vec![[5.0, 5.0], [5.0, 5.0]])
        );
    }

    #[test]
    fn route_points_break_equal_length_ties_deterministically() {
        let roads = [
            road(1, [0, 0], [10, 0]),
            road(2, [10, 0], [10, 10]),
            road(3, [0, 0], [0, 10]),
            road(4, [0, 10], [10, 10]),
        ];
        let first = RoadGraph::build(&roads).expect("build");
        let second = RoadGraph::build(&roads).expect("build");
        let expected = vec![[0.0, 0.0], [0.0, 10.0], [10.0, 10.0]];
        assert_eq!(
            first.route_points([0.0, 0.0], [10.0, 10.0]),
            Some(expected.clone())
        );
        assert_eq!(
            second.route_points([0.0, 0.0], [10.0, 10.0]),
            Some(expected)
        );
    }

    #[test]
    fn duplicate_and_overlapping_edges_are_deduplicated() {
        let graph = RoadGraph::build(&[
            road(1, [0, 0], [10, 0]),
            road(2, [0, 0], [10, 0]),
            road(3, [5, 0], [15, 0]),
        ])
        .expect("build");
        let stats = graph.stats();
        assert_eq!(stats.nodes, 4);
        assert_eq!(stats.edges, 3);
        assert!((stats.total_length_m - 15.0).abs() < 0.001);
        let distance = graph.distance_m([0.0, 0.0], [15.0, 0.0]).expect("path");
        assert!((distance - 15.0).abs() < 0.001);
    }

    #[test]
    fn non_finite_or_unjointed_points_are_rejected() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [10, 0])]).expect("build");
        assert_eq!(graph.distance_m([f32::NAN, 0.0], [0.0, 0.0]), None);
        assert_eq!(
            RoadGraph::build(&[road(1, [0, 0], [0, 0])])
                .expect("build")
                .distance_m([0.0, 0.0], [1.0, 0.0]),
            None
        );
    }

    #[test]
    fn a_flow_field_answers_many_origins() {
        let graph = RoadGraph::build(&[
            road(1, [0, 0], [10, 0]),
            road(2, [10, 0], [10, 10]),
            road(3, [50, 50], [60, 50]),
        ])
        .expect("build");
        let field = graph.flow_to([10.0, 10.0]).expect("field");
        assert_eq!(field.reachable_nodes(), 3);
        assert!(
            (graph.flow_distance_m([0.0, 0.0], &field).expect("distance") - 20.0).abs() < 0.001
        );
        assert!(
            (graph
                .flow_distance_m([10.0, 0.0], &field)
                .expect("distance")
                - 10.0)
                .abs()
                < 0.001
        );
        assert_eq!(graph.flow_distance_m([10.0, 10.0], &field), Some(0.0));

        assert_eq!(graph.flow_distance_m([50.0, 50.0], &field), None);
        assert!(graph.flow_to([50.0, 50.0]).is_some());
    }

    #[test]
    fn a_flow_field_cache_reuses_repeated_goals() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [10, 0]), road(2, [10, 0], [10, 10])])
            .expect("build");
        let goal = [10.0, 10.0];
        let direct = graph.flow_to(goal).expect("field");

        let mut cache = FlowFieldCache::new(4);
        let first = cache
            .get_or_build(&graph, goal)
            .expect("cached field")
            .checksum();
        let second = cache
            .get_or_build(&graph, goal)
            .expect("cached field")
            .checksum();
        assert_eq!(first, direct.checksum());
        assert_eq!(second, first);
        assert_eq!(cache.len(), 1);
        assert_eq!(cache.capacity(), 4);
        assert_eq!(cache.hits(), 1);
        assert_eq!(cache.misses(), 1);
        assert_eq!(cache.rebuilds(), 0);
        assert!(cache.get(goal).is_some());
        assert!(cache.get_for(&graph, goal).is_some());

        cache.clear();
        assert!(cache.is_empty());
        assert!(cache.get(goal).is_none());
        assert_eq!(cache.hits(), 1);
        assert_eq!(cache.rebuilds(), 0);
    }

    #[test]
    fn a_full_flow_field_cache_evicts_the_oldest_goal() {
        let graph = RoadGraph::build(&[
            road(1, [0, 0], [10, 0]),
            road(2, [10, 0], [10, 10]),
            road(3, [10, 10], [0, 10]),
        ])
        .expect("build");
        let goals = [[0.0, 0.0], [10.0, 0.0], [10.0, 10.0]];
        let mut cache = FlowFieldCache::new(2);
        for goal in goals {
            assert!(cache.get_or_build(&graph, goal).is_some());
        }
        assert_eq!(cache.len(), 2);
        assert_eq!(cache.misses(), 3);
        assert_eq!(cache.hits(), 0);
        assert!(cache.get(goals[0]).is_none());
        assert!(cache.get(goals[1]).is_some());
        assert!(cache.get(goals[2]).is_some());

        assert!(cache.get_or_build(&graph, goals[0]).is_some());
        assert_eq!(cache.hits(), 0);
        assert_eq!(cache.misses(), 4);
        assert!(cache.get(goals[0]).is_some());
        assert!(cache.get(goals[1]).is_none());
        assert!(cache.get(goals[2]).is_some());
    }

    #[test]
    fn ensure_capacity_only_grows_and_never_evicts() {
        let graph = RoadGraph::build(&[
            road(1, [0, 0], [10, 0]),
            road(2, [10, 0], [10, 10]),
            road(3, [10, 10], [0, 10]),
        ])
        .expect("build");
        let goals = [[0.0, 0.0], [10.0, 0.0], [10.0, 10.0]];
        let mut cache = FlowFieldCache::new(2);
        assert!(cache.get_or_build(&graph, goals[0]).is_some());
        assert!(cache.get_or_build(&graph, goals[1]).is_some());
        assert_eq!(cache.capacity(), 2);

        // Growing keeps both existing fields in place.
        cache.ensure_capacity(8);
        assert_eq!(cache.capacity(), 8);
        assert_eq!(cache.len(), 2);
        assert!(cache.get_for(&graph, goals[0]).is_some());
        assert!(cache.get_for(&graph, goals[1]).is_some());

        // A third goal now fits instead of evicting the oldest.
        assert!(cache.get_or_build(&graph, goals[2]).is_some());
        assert_eq!(cache.len(), 3);
        assert!(cache.get(goals[0]).is_some());

        // Shrinking is ignored, and zero leaves the bound at one or more.
        cache.ensure_capacity(1);
        assert_eq!(cache.capacity(), 8);
        cache.ensure_capacity(0);
        assert_eq!(cache.capacity(), 8);
        let mut empty = FlowFieldCache::new(1);
        empty.ensure_capacity(0);
        assert_eq!(empty.capacity(), 1);
    }

    #[test]
    fn a_flow_field_cache_does_not_store_invalid_goals() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [10, 0])]).expect("build");
        let mut cache = FlowFieldCache::new(2);
        assert!(cache.get_or_build(&graph, [f32::NAN, 0.0]).is_none());
        assert!(cache.get_or_build(&graph, [0.0, f32::INFINITY]).is_none());
        assert!(cache.is_empty());
        assert_eq!(cache.misses(), 2);
        assert_eq!(cache.hits(), 0);
        assert!(cache.get([f32::NAN, 0.0]).is_none());
    }

    #[test]
    fn flow_field_checksums_are_stable_and_goal_specific() {
        let roads = [road(1, [0, 0], [10, 0]), road(2, [10, 0], [10, 10])];
        let first = RoadGraph::build(&roads).expect("build");
        let second = RoadGraph::build(&roads).expect("build");
        let from_corner = first.flow_to([10.0, 10.0]).expect("field");
        let rebuilt = second.flow_to([10.0, 10.0]).expect("field");
        let from_origin = first.flow_to([0.0, 0.0]).expect("field");
        assert_eq!(from_corner.checksum(), rebuilt.checksum());
        assert_ne!(from_corner.checksum(), from_origin.checksum());
    }

    #[test]
    fn graph_change_version_is_stable_and_tracks_appends() {
        let roads = [road(1, [0, 0], [10, 0]), road(2, [10, 0], [10, 10])];
        let mut graph = RoadGraph::build(&roads).expect("build");
        let identical = RoadGraph::build(&roads).expect("build");
        assert_eq!(graph.change_version(), identical.change_version());
        assert_eq!(graph.change_version(), graph.clone().change_version());
        let base = graph.change_version();

        // Duplicate geometry under a new id adds a road record but no graph
        // structure, so the version must not move.
        assert!(!graph
            .add_segment(&road(3, [0, 0], [10, 0]))
            .expect("duplicate"));
        assert_eq!(graph.change_version(), base);

        assert!(graph
            .add_segment(&road(4, [10, 10], [10, 20]))
            .expect("append"));
        assert_ne!(graph.change_version(), base);

        // A fresh build has the same content checksum but a new lineage
        // token: the cache rebuilds once instead of trusting an equal-looking
        // graph. That is the conservative half of the contract.
        let rebuilt = RoadGraph::build(&[
            road(1, [0, 0], [10, 0]),
            road(2, [10, 0], [10, 10]),
            road(3, [0, 0], [10, 0]),
            road(4, [10, 10], [10, 20]),
        ])
        .expect("build");
        assert_eq!(graph.checksum(), rebuilt.checksum());
        assert_ne!(graph.change_version(), rebuilt.change_version());
    }

    #[test]
    fn adding_a_road_rebuilds_the_cached_field() {
        let roads = [
            road(1, [0, 0], [64, 0]),
            road(2, [64, 0], [64, 64]),
            road(3, [128, 0], [192, 0]),
        ];
        let mut graph = RoadGraph::build(&roads).expect("build");
        let goal = [64.0, 64.0];
        let mut cache = FlowFieldCache::new(4);

        let base_field = cache.get_or_build(&graph, goal).expect("base field");
        let base_checksum = base_field.checksum();
        assert_eq!(base_field.reachable_nodes(), 3);
        assert_eq!(cache.len(), 1);
        assert_eq!(cache.misses(), 1);
        assert_eq!(cache.hits(), 0);
        assert_eq!(cache.rebuilds(), 0);
        assert!(cache.get_for(&graph, goal).is_some());

        // Connect the disconnected component. The goal can now reach the
        // added road's endpoints, so the old field is provably stale.
        assert!(graph
            .add_segment(&road(4, [64, 0], [128, 0]))
            .expect("append"));
        assert!(cache.get_for(&graph, goal).is_none());
        let expected_field = graph.flow_to(goal).expect("fresh field");
        let expected = expected_field.checksum();
        assert_eq!(expected_field.reachable_nodes(), 5);
        assert_ne!(expected, base_checksum);

        let rebuilt = cache
            .get_or_build(&graph, goal)
            .expect("rebuilt field")
            .checksum();
        assert_eq!(rebuilt, expected);
        assert_eq!(cache.len(), 1, "stale entry is replaced in place");
        assert_eq!(cache.misses(), 2);
        assert_eq!(cache.hits(), 0);
        assert_eq!(cache.rebuilds(), 1);
        assert_eq!(cache.get(goal).expect("raw entry").checksum(), expected);

        // The rebuilt entry is current: a second query is a plain hit.
        assert_eq!(
            cache
                .get_or_build(&graph, goal)
                .expect("cached field")
                .checksum(),
            expected
        );
        assert_eq!(cache.hits(), 1);
        assert_eq!(cache.rebuilds(), 1);
    }

    #[test]
    fn a_different_graph_with_the_same_goal_rebuilds() {
        let first = RoadGraph::build(&[road(1, [0, 0], [10, 0])]).expect("build");
        let second = RoadGraph::build(&[road(1, [0, 0], [10, 0]), road(2, [10, 0], [10, 10])])
            .expect("build");
        let goal = [10.0, 0.0];
        let mut cache = FlowFieldCache::new(2);

        let first_checksum = cache
            .get_or_build(&first, goal)
            .expect("first field")
            .checksum();
        assert_eq!(
            first_checksum,
            first.flow_to(goal).expect("fresh first").checksum()
        );

        let second_checksum = cache
            .get_or_build(&second, goal)
            .expect("second field")
            .checksum();
        assert_eq!(
            second_checksum,
            second.flow_to(goal).expect("fresh second").checksum()
        );
        assert_ne!(second_checksum, first_checksum);
        assert_eq!(cache.hits(), 0);
        assert_eq!(cache.misses(), 2);
        assert_eq!(cache.rebuilds(), 1);

        // Raw `get` returns the current entry; `get_for` refuses the old
        // graph's version.
        assert!(cache.get(goal).is_some());
        assert!(cache.get_for(&second, goal).is_some());
        assert!(cache.get_for(&first, goal).is_none());
    }

    #[test]
    fn invalidate_drops_fields_and_keeps_counters() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [10, 0])]).expect("build");
        let goal = [10.0, 0.0];
        let mut cache = FlowFieldCache::new(2);
        assert!(cache.get_or_build(&graph, goal).is_some());
        assert!(cache.get_or_build(&graph, goal).is_some());
        assert_eq!(cache.hits(), 1);
        assert_eq!(cache.misses(), 1);
        assert_eq!(cache.rebuilds(), 0);

        cache.invalidate();
        assert!(cache.is_empty());
        assert_eq!(cache.len(), 0);
        assert!(cache.get(goal).is_none());
        assert!(cache.get_for(&graph, goal).is_none());
        assert_eq!(cache.hits(), 1);
        assert_eq!(cache.misses(), 1);
        assert_eq!(cache.rebuilds(), 0);
        assert_eq!(cache.capacity(), 2);

        // After invalidation the next lookup is a fresh build, not a rebuild.
        assert!(cache.get_or_build(&graph, goal).is_some());
        assert_eq!(cache.misses(), 2);
        assert_eq!(cache.rebuilds(), 0);
    }

    #[test]
    fn a_rebuild_that_cannot_build_drops_the_stale_entry() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [10, 0])]).expect("build");
        let empty = RoadGraph::build(&[]).expect("build");
        let goal = [10.0, 0.0];
        let mut cache = FlowFieldCache::new(2);
        assert!(cache.get_or_build(&graph, goal).is_some());

        assert!(cache.get_or_build(&empty, goal).is_none());
        assert_eq!(cache.misses(), 2);
        assert_eq!(cache.rebuilds(), 1);
        assert!(cache.is_empty());
        assert!(cache.get(goal).is_none());
    }

    #[test]
    fn flow_cache_versions_and_counters_are_deterministic() {
        fn run() -> (u64, u64, u64, u64, Vec<u64>) {
            let roads = [
                road(1, [0, 0], [10, 0]),
                road(2, [10, 0], [10, 10]),
                road(3, [0, 0], [0, 10]),
                road(4, [0, 10], [10, 10]),
            ];
            let mut graph = RoadGraph::build(&roads).expect("build");
            let goals = [[10.0, 0.0], [10.0, 10.0], [0.0, 10.0]];
            let mut cache = FlowFieldCache::new(4);
            let mut checksums = Vec::new();
            for goal in goals {
                checksums.push(
                    cache
                        .get_or_build(&graph, goal)
                        .expect("cached field")
                        .checksum(),
                );
            }
            assert!(graph
                .add_segment(&road(5, [10, 0], [20, 0]))
                .expect("append"));
            for goal in goals {
                checksums.push(
                    cache
                        .get_or_build(&graph, goal)
                        .expect("rebuilt field")
                        .checksum(),
                );
            }
            (
                graph.change_version(),
                cache.hits(),
                cache.misses(),
                cache.rebuilds(),
                checksums,
            )
        }

        let first = run();
        let second = run();
        assert_eq!(first, second);
        assert_eq!(first.1, 0, "every goal is rebuilt after the append");
        assert_eq!(first.2, 6);
        assert_eq!(first.3, 3);
    }

    #[test]
    fn travel_time_is_distance_over_speed() {
        assert_eq!(
            travel_time_seconds(0.0, DEFAULT_TRAVEL_SPEED_MPS),
            Some(0.0)
        );
        assert_eq!(
            travel_time_seconds(80.0, DEFAULT_TRAVEL_SPEED_MPS),
            Some(10.0)
        );
        let default = travel_time_seconds(136.4, DEFAULT_TRAVEL_SPEED_MPS).expect("time");
        assert!((default - 17.05).abs() < 0.001);
        let custom = travel_time_seconds(100.0, 4.0).expect("time");
        assert!((custom - 25.0).abs() < 0.001);
        // Negative zero distance is non-negative and canonicalizes to zero.
        assert_eq!(travel_time_seconds(-0.0, 8.0), Some(0.0));
    }

    #[test]
    fn invalid_travel_time_inputs_are_rejected() {
        assert_eq!(travel_time_seconds(-1.0, 8.0), None);
        assert_eq!(travel_time_seconds(f32::NAN, 8.0), None);
        assert_eq!(travel_time_seconds(f32::INFINITY, 8.0), None);
        assert_eq!(travel_time_seconds(f32::NEG_INFINITY, 8.0), None);
        assert_eq!(travel_time_seconds(10.0, 0.0), None);
        assert_eq!(travel_time_seconds(10.0, -8.0), None);
        assert_eq!(travel_time_seconds(10.0, f32::NAN), None);
        assert_eq!(travel_time_seconds(10.0, f32::INFINITY), None);
        // A finite result that overflows to infinity is rejected.
        assert_eq!(
            travel_time_seconds(f32::MAX, f32::MIN_POSITIVE),
            None,
            "overflow must not produce an infinite travel time"
        );
    }

    #[test]
    fn congested_travel_time_preserves_factor_one() {
        assert_eq!(
            travel_time_seconds_congested(136.4, DEFAULT_TRAVEL_SPEED_MPS, 1.0),
            travel_time_seconds(136.4, DEFAULT_TRAVEL_SPEED_MPS)
        );
        assert_eq!(
            travel_time_seconds_congested(0.0, DEFAULT_TRAVEL_SPEED_MPS, 1.0),
            Some(0.0)
        );
        assert_eq!(travel_time_seconds_congested(80.0, 8.0, 2.0), Some(20.0));
        assert_eq!(
            travel_time_seconds_congested(10.0, 8.0, 0.5),
            None,
            "congestion must not speed traffic up"
        );
        assert_eq!(travel_time_seconds_congested(10.0, 8.0, f32::NAN), None);
        assert_eq!(
            travel_time_seconds_congested(10.0, 8.0, f32::INFINITY),
            None
        );
        assert_eq!(travel_time_seconds_congested(-1.0, 8.0, 1.5), None);
        assert_eq!(
            travel_time_seconds_congested(f32::MAX, f32::MIN_POSITIVE, 4.0),
            None,
            "overflow must not produce an infinite congested time"
        );
    }

    #[test]
    fn an_empty_congestion_report_is_free_flow() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [20, 0])]).expect("build");
        let report = graph.congestion(&[], 16).expect("report");
        assert_eq!(report.routed_flows, 0);
        assert_eq!(report.skipped_flows, 0);
        assert_eq!(report.total_trips, 0);
        assert_eq!(report.total_route_length_m, 0.0);
        assert_eq!(report.edges, 0);
        assert_eq!(report.average_factor, 1.0);
        assert_eq!(report.peak_factor, 1.0);
        assert_eq!(report.peak_load, 0);
        assert_eq!(report.peak_edge, None);
        assert_eq!(report.overloaded_edges, 0);
        assert!(report.top_edges.is_empty());
        assert!(report.all_edges.is_empty());
        assert!(report.is_empty());
        assert_eq!(
            report.travel_time_seconds(80.0, DEFAULT_TRAVEL_SPEED_MPS),
            travel_time_seconds(80.0, DEFAULT_TRAVEL_SPEED_MPS)
        );

        let again = graph.congestion(&[], 16).expect("report");
        assert_eq!(report.checksum(), again.checksum());
        let wide = graph.congestion(&[], usize::MAX).expect("report");
        assert_eq!(report.checksum(), wide.checksum());
    }

    #[test]
    fn one_flow_loads_its_route() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [20, 0])]).expect("build");
        let flows = [CommuteFlow::new([0.0, 0.0], [20.0, 0.0], 10)];
        let report = graph.congestion(&flows, 8).expect("report");

        assert_eq!(report.routed_flows, 1);
        assert_eq!(report.skipped_flows, 0);
        assert_eq!(report.total_trips, 10);
        assert!((report.total_route_length_m - 20.0).abs() < 0.001);
        assert_eq!(report.edges, 1);
        assert_eq!(report.peak_load, 10);
        let peak = report.peak_edge.expect("peak edge");
        assert_eq!(peak.from, [0, 0]);
        assert_eq!(peak.to, [20, 0]);
        assert_eq!(peak.length_m, 20);
        assert_eq!(peak.capacity, DEFAULT_EDGE_DAILY_CAPACITY);
        assert!((peak.factor - 1.01).abs() < 0.000_1);
        assert!((report.average_factor - 1.01).abs() < 0.000_1);
        assert_eq!(report.top_edges, vec![peak]);
        assert_eq!(report.all_edges, vec![peak]);
        assert_eq!(report.overloaded_edges, 0);
        let flat = travel_time_seconds(20.0, DEFAULT_TRAVEL_SPEED_MPS).expect("flat time");
        let congested = report
            .travel_time_seconds(20.0, DEFAULT_TRAVEL_SPEED_MPS)
            .expect("congested time");
        assert!((congested - flat * 1.01).abs() < 0.000_1);
    }

    #[test]
    fn a_shared_corridor_doubles_edge_load() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [20, 0])]).expect("build");
        let single = [CommuteFlow::new([0.0, 0.0], [20.0, 0.0], 5)];
        let shared = [
            CommuteFlow::new([0.0, 0.0], [20.0, 0.0], 5),
            CommuteFlow::new([0.0, 0.0], [20.0, 0.0], 5),
        ];
        let one = graph.congestion(&single, 8).expect("one flow");
        let two = graph.congestion(&shared, 8).expect("two flows");
        assert_eq!(one.edges, 1);
        assert_eq!(one.peak_load, 5);
        assert_eq!(two.edges, 1);
        assert_eq!(two.peak_load, 10);
        assert_eq!(two.total_trips, 10);
        assert!((two.total_route_length_m - 40.0).abs() < 0.001);
        assert!((two.peak_factor - 1.01).abs() < 0.000_1);
        assert!((two.average_factor - 1.01).abs() < 0.000_1);
    }

    #[test]
    fn walking_legs_add_length_but_not_edge_load() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [20, 0])]).expect("build");
        let flows = [CommuteFlow::new([-3.0, 4.0], [23.0, 4.0], 5)];
        let report = graph.congestion(&flows, 4).expect("report");
        assert_eq!(report.routed_flows, 1);
        assert_eq!(report.edges, 1);
        assert_eq!(report.peak_load, 5);
        assert!((report.total_route_length_m - 30.0).abs() < 0.001);
    }

    #[test]
    fn disconnected_and_invalid_flows_are_skipped() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [10, 0]), road(2, [50, 50], [60, 50])])
            .expect("build");
        let flows = [
            CommuteFlow::new([0.0, 0.0], [10.0, 0.0], 2),
            CommuteFlow::new([0.0, 0.0], [50.0, 50.0], 3),
            CommuteFlow::new([f32::NAN, 0.0], [0.0, 0.0], 1),
            CommuteFlow::new([0.0, 0.0], [10.0, 0.0], 0),
            CommuteFlow::new([0.0, f32::INFINITY], [10.0, 0.0], 1),
        ];
        let report = graph.congestion(&flows, 8).expect("report");
        assert_eq!(report.routed_flows, 1);
        assert_eq!(report.skipped_flows, 4);
        assert_eq!(report.total_trips, 2);
        assert_eq!(report.edges, 1);
        assert_eq!(report.peak_load, 2);
    }

    #[test]
    fn the_congestion_factor_is_capped() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [20, 0])]).expect("build");
        let flows = [CommuteFlow::new([0.0, 0.0], [20.0, 0.0], 5_000)];
        let report = graph.congestion(&flows, 4).expect("report");
        assert_eq!(report.peak_load, 5_000);
        assert_eq!(report.peak_factor, MAX_CONGESTION_FACTOR);
        assert_eq!(report.average_factor, MAX_CONGESTION_FACTOR);
        assert_eq!(report.overloaded_edges, 1);
        assert_eq!(
            report.travel_time_seconds(20.0, DEFAULT_TRAVEL_SPEED_MPS),
            Some(10.0)
        );

        let saturated = [CommuteFlow::new(
            [0.0, 0.0],
            [20.0, 0.0],
            MAX_CONGESTION_TRIPS_PER_FLOW.saturating_add(1),
        )];
        let report = graph.congestion(&saturated, 4).expect("report");
        assert_eq!(report.total_trips, u64::from(MAX_CONGESTION_TRIPS_PER_FLOW));
        assert_eq!(report.peak_factor, MAX_CONGESTION_FACTOR);
    }

    #[test]
    fn the_flow_cap_limits_routed_flows() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [20, 0])]).expect("build");
        let flows = [
            CommuteFlow::new([0.0, 0.0], [20.0, 0.0], 1),
            CommuteFlow::new([0.0, 0.0], [20.0, 0.0], 1),
            CommuteFlow::new([0.0, 0.0], [20.0, 0.0], 1),
        ];
        let capped = graph.congestion(&flows, 2).expect("report");
        assert_eq!(capped.routed_flows, 2);
        assert_eq!(capped.skipped_flows, 1);
        assert_eq!(capped.total_trips, 2);

        let none = graph.congestion(&flows, 0).expect("report");
        assert_eq!(none.routed_flows, 0);
        assert_eq!(none.skipped_flows, 3);
        assert!(none.is_empty());

        let all = graph
            .congestion(&flows, MAX_CONGESTION_FLOWS + 1)
            .expect("report");
        assert_eq!(all.routed_flows, 3);
        assert_eq!(all.skipped_flows, 0);
    }

    #[test]
    fn congestion_is_order_and_direction_independent() {
        let roads = grid_roads(4, 10, [0, 0]);
        let flows = [
            CommuteFlow::new([0.0, 0.0], [30.0, 30.0], 7),
            CommuteFlow::new([30.0, 0.0], [0.0, 30.0], 3),
            CommuteFlow::new([10.0, 10.0], [20.0, 20.0], 2),
        ];
        let reversed = [
            CommuteFlow::new(flows[2].to, flows[2].from, flows[2].trips),
            CommuteFlow::new(flows[1].to, flows[1].from, flows[1].trips),
            CommuteFlow::new(flows[0].to, flows[0].from, flows[0].trips),
        ];
        let first = RoadGraph::build(&roads).expect("build");
        let second = RoadGraph::build(&roads).expect("build");
        let forward = first.congestion(&flows, 8).expect("report");
        let backward = second.congestion(&reversed, 8).expect("report");

        assert_eq!(forward, backward);
        assert_eq!(forward.checksum(), backward.checksum());
        assert_eq!(forward.top_edges, backward.top_edges);
        assert_eq!(forward.total_route_length_m, backward.total_route_length_m);
        assert!(forward.edges > 0);
    }

    #[test]
    fn all_edges_contains_every_loaded_edge_in_canonical_order() {
        let roads = grid_roads(6, 10, [0, 0]);
        let graph = RoadGraph::build(&roads).expect("build");
        let flows = [CommuteFlow::new([0.0, 0.0], [50.0, 50.0], 9)];
        let report = graph.congestion(&flows, 8).expect("report");

        assert!(report.edges > CONGESTION_TOP_EDGES);
        assert_eq!(report.all_edges.len(), report.edges);
        assert_eq!(report.top_edges.len(), CONGESTION_TOP_EDGES);
        assert!(report.all_edges.iter().all(|edge| edge.from < edge.to));
        assert!(report
            .all_edges
            .windows(2)
            .all(|pair| (pair[0].from, pair[0].to) <= (pair[1].from, pair[1].to)));
        // One flow charges every edge on its route the same nine trips.
        assert_eq!(
            report.all_edges.iter().map(|edge| edge.load).sum::<u64>(),
            9 * report.edges as u64
        );
    }

    #[test]
    fn the_congestion_edge_cap_is_a_work_bound() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [20, 0])]).expect("build");
        let flows = [CommuteFlow::new([0.0, 0.0], [20.0, 0.0], 1)];
        assert!(matches!(
            graph.congestion_with_edge_cap(&flows, 4, 0),
            Err(TrafficError::TooManyCongestionEdges(1))
        ));
        let report = graph
            .congestion_with_edge_cap(&flows, 4, 1)
            .expect("report");
        assert_eq!(report.edges, 1);
    }

    #[test]
    fn checksum_is_stable_and_changes_with_geometry() {
        let first = RoadGraph::build(&[road(1, [0, 0], [10, 0])]).expect("build");
        let second = RoadGraph::build(&[road(1, [0, 0], [10, 0])]).expect("build");
        let third = RoadGraph::build(&[road(1, [0, 0], [12, 0])]).expect("build");
        assert_eq!(first.checksum(), second.checksum());
        assert_ne!(first.checksum(), third.checksum());
    }

    fn grid_roads(size: usize, spacing: i32, origin: [i32; 2]) -> Vec<RoadSegment> {
        assert!(size >= 2);
        let extent = (size as i32 - 1) * spacing;
        let mut roads = Vec::with_capacity(size * 2);
        let mut id = 1_u64;
        for index in 0..size {
            let offset = index as i32 * spacing;
            roads.push(road(
                id,
                [origin[0], origin[1] + offset],
                [origin[0] + extent, origin[1] + offset],
            ));
            id += 1;
            roads.push(road(
                id,
                [origin[0] + offset, origin[1]],
                [origin[0] + offset, origin[1] + extent],
            ));
            id += 1;
        }
        roads
    }

    fn next_test_coord(seed: &mut u64, min: i32, max: i32) -> f32 {
        *seed = seed
            .wrapping_mul(6_364_136_223_846_793_005)
            .wrapping_add(1_442_695_040_888_963_407);
        let quarter_steps = u64::try_from((max - min) * 4).expect("range");
        min as f32 + ((*seed >> 33) % (quarter_steps + 1)) as f32 * 0.25
    }

    fn assert_matches_linear(graph: &RoadGraph, points: &[[f32; 2]]) {
        for &point in points {
            assert_eq!(
                graph.nearest_node(point),
                graph.nearest_node_linear(point),
                "indexed lookup disagreed at {point:?}"
            );
        }
    }

    #[test]
    fn indexed_nearest_matches_linear_for_every_node_and_nearby_point() {
        let graph = RoadGraph::build(&grid_roads(12, 16, [-96, -96])).expect("build");
        let mut points = Vec::with_capacity(graph.nodes.len() * 7);
        for &node in &graph.nodes {
            let x = node[0] as f32;
            let z = node[1] as f32;
            points.push([x, z]);
            points.push([x + 0.5, z]);
            points.push([x, z + 0.5]);
            points.push([x - 3.25, z + 7.5]);
            points.push([x + 8.5, z + 8.5]);
        }
        assert_matches_linear(&graph, &points);
    }

    #[test]
    fn indexed_nearest_matches_linear_at_road_midpoints() {
        let graph = RoadGraph::build(&grid_roads(16, 16, [0, 0])).expect("build");
        let mut points = Vec::with_capacity(graph.nodes.len() * 3);
        for &node in &graph.nodes {
            let x = node[0] as f32;
            let z = node[1] as f32;
            points.push([x + 8.0, z]);
            points.push([x, z + 8.0]);
            points.push([x + 8.0, z + 8.0]);
        }
        assert_matches_linear(&graph, &points);
    }

    #[test]
    fn indexed_nearest_matches_linear_across_and_outside_the_bounds() {
        let graph = RoadGraph::build(&grid_roads(20, 24, [-240, -240])).expect("build");
        let mut seed = 0x9e37_79b9_7f4a_7c15_u64;
        let mut points = Vec::with_capacity(2_000);
        for _ in 0..2_000 {
            points.push([
                next_test_coord(&mut seed, -480, 480),
                next_test_coord(&mut seed, -480, 480),
            ]);
        }
        assert_matches_linear(&graph, &points);
    }

    #[test]
    fn far_away_queries_fall_back_to_the_linear_scan() {
        let graph = RoadGraph::build(&grid_roads(8, 16, [0, 0])).expect("build");
        // The grid ends at 112 m. One cell beyond still uses the index; two
        // cells beyond and every distant point use the exact linear scan.
        assert_matches_linear(
            &graph,
            &[
                [144.0, 0.0],
                [144.0, 144.0],
                [160.0, 0.0],
                [1_000_000.0, -1_000_000.0],
                [-1_000_000.0, 1_000_000.0],
                [1.0e9, 1.0e9],
                [-3.0e8, 0.0],
                [0.0, 5.0e8],
            ],
        );
    }

    #[test]
    fn an_empty_graph_has_no_nearest_node() {
        let graph = RoadGraph::build(&[]).expect("build");
        assert_eq!(graph.nearest_node([0.0, 0.0]), None);
        assert_eq!(graph.nearest_node_linear([0.0, 0.0]), None);
        assert_eq!(graph.nearest_node([f32::NAN, 0.0]), None);
    }

    #[test]
    fn equal_distance_ties_keep_the_stable_node_choice() {
        let plus = RoadGraph::build(&[
            road(1, [-10, 0], [-20, 0]),
            road(2, [10, 0], [20, 0]),
            road(3, [0, -10], [0, -20]),
            road(4, [0, 10], [0, 20]),
        ])
        .expect("build");
        let indexed_result = plus.nearest_node([0.0, 0.0]);
        assert_eq!(indexed_result, plus.nearest_node_linear([0.0, 0.0]));
        let indexed = indexed_result.expect("nearest");
        // Four nodes are exactly 10 m away; the lexicographically smallest wins.
        assert_eq!(indexed, ([-10, 0], 10.0));

        let square = RoadGraph::build(&[
            road(11, [0, 0], [10, 0]),
            road(12, [10, 0], [10, 10]),
            road(13, [10, 10], [0, 10]),
            road(14, [0, 10], [0, 0]),
        ])
        .expect("build");
        let indexed_result = square.nearest_node([5.0, 5.0]);
        assert_eq!(indexed_result, square.nearest_node_linear([5.0, 5.0]));
        assert_eq!(indexed_result.expect("nearest").0, [0, 0]);
    }

    #[test]
    fn sparse_graphs_fall_back_after_the_ring_cap() {
        let graph = RoadGraph::build(&[
            road(1, [0, 0], [10, 0]),
            road(2, [10_000, 10_000], [10_010, 10_000]),
        ])
        .expect("build");
        assert_matches_linear(
            &graph,
            &[
                [0.0, 0.0],
                [9_900.0, 9_900.0],
                [5_000.0, 5_000.0],
                [5_000.0, 5.0],
            ],
        );
    }

    #[test]
    fn non_finite_queries_use_the_linear_reference() {
        let graph = RoadGraph::build(&grid_roads(4, 16, [0, 0])).expect("build");
        for point in [
            [f32::NAN, 0.0],
            [0.0, f32::NAN],
            [f32::INFINITY, f32::INFINITY],
            [f32::NEG_INFINITY, 0.0],
        ] {
            let indexed = graph.nearest_node(point);
            let linear = graph.nearest_node_linear(point);
            match (indexed, linear) {
                (Some((indexed_node, indexed_distance)), Some((linear_node, linear_distance))) => {
                    assert_eq!(indexed_node, linear_node);
                    assert_eq!(indexed_distance.to_bits(), linear_distance.to_bits());
                }
                (None, None) => {}
                other => panic!("indexed and linear disagreed at {point:?}: {other:?}"),
            }
        }
    }

    #[test]
    fn indexed_nearest_matches_linear_on_a_large_grid() {
        let graph = RoadGraph::build(&grid_roads(64, 16, [0, 0])).expect("build");
        assert_eq!(graph.nodes.len(), 4_096);
        let mut points = Vec::with_capacity(graph.nodes.len() * 2 + 256);
        for &node in &graph.nodes {
            points.push([node[0] as f32, node[1] as f32]);
            points.push([node[0] as f32 + 8.0, node[1] as f32 + 3.5]);
        }
        let mut seed = 0x2545_f491_4f6c_dd1d_u64;
        for _ in 0..256 {
            points.push([
                next_test_coord(&mut seed, -32, 1_040),
                next_test_coord(&mut seed, -32, 1_040),
            ]);
        }
        assert_matches_linear(&graph, &points);
    }

    /// Assert that an appended graph is indistinguishable from a fresh build:
    /// checksum, statistics, node list, every nearest-node lookup, and every
    /// ordered node-pair route and distance.
    fn assert_equivalent(incremental: &RoadGraph, fresh: &RoadGraph) {
        assert_eq!(incremental.checksum(), fresh.checksum(), "checksum");
        assert_eq!(incremental.stats(), fresh.stats(), "stats");
        assert_eq!(incremental.nodes, fresh.nodes, "nodes");
        for &node in &fresh.nodes {
            let point = [node[0] as f32, node[1] as f32];
            assert_eq!(
                incremental.nearest_node(point),
                fresh.nearest_node(point),
                "nearest at {point:?}"
            );
            assert_eq!(
                incremental.nearest_node_linear(point),
                fresh.nearest_node_linear(point),
                "linear nearest at {point:?}"
            );
        }
        for &from_node in &fresh.nodes {
            for &to_node in &fresh.nodes {
                let from = [from_node[0] as f32, from_node[1] as f32];
                let to = [to_node[0] as f32, to_node[1] as f32];
                assert_eq!(
                    incremental.distance_m(from, to).map(f32::to_bits),
                    fresh.distance_m(from, to).map(f32::to_bits),
                    "distance {from:?} -> {to:?}"
                );
                assert_eq!(
                    incremental.route_points(from, to),
                    fresh.route_points(from, to),
                    "route {from:?} -> {to:?}"
                );
            }
        }
    }

    #[test]
    fn appending_one_segment_to_an_empty_graph_matches_build() {
        let segment = road(7, [0, 0], [20, 0]);
        let mut graph = RoadGraph::build(&[]).expect("build");
        assert!(graph.add_segment(&segment).expect("append"));
        let fresh = RoadGraph::build(&[segment]).expect("build");
        assert_equivalent(&graph, &fresh);
        assert_eq!(graph.stats().roads, 1);
    }

    /// Former two-pass build with a per-metre crossing probe, retained as the
    /// equivalence reference for the indexed build.
    fn legacy_build(roads: &[RoadSegment]) -> RoadGraph {
        let mut vertical_by_x: BTreeMap<i32, Vec<&RoadSegment>> = BTreeMap::new();
        let mut horizontal_by_z: BTreeMap<i32, Vec<&RoadSegment>> = BTreeMap::new();
        let mut endpoints_by_z: BTreeMap<i32, Vec<i32>> = BTreeMap::new();
        let mut endpoints_by_x: BTreeMap<i32, Vec<i32>> = BTreeMap::new();

        for road in roads {
            let start = road.start;
            let end = road.end;
            let horizontal = start[1] == end[1];
            let vertical = start[0] == end[0];
            if horizontal == vertical {
                continue;
            }
            endpoints_by_z.entry(start[1]).or_default().push(start[0]);
            endpoints_by_z.entry(end[1]).or_default().push(end[0]);
            endpoints_by_x.entry(start[0]).or_default().push(start[1]);
            endpoints_by_x.entry(end[0]).or_default().push(end[1]);
            if horizontal {
                horizontal_by_z.entry(start[1]).or_default().push(road);
            } else {
                vertical_by_x.entry(start[0]).or_default().push(road);
            }
        }

        let mut graph = RoadGraph::default();
        for road in roads {
            let start = road.start;
            let end = road.end;
            let horizontal = start[1] == end[1];
            let vertical = start[0] == end[0];
            if horizontal == vertical {
                continue;
            }
            graph.road_count += 1;
            graph.roads.insert(road.id, road.clone());

            let mut points = vec![start, end];
            if horizontal {
                let z = start[1];
                if let Some(xs) = endpoints_by_z.get(&z) {
                    for &x in xs {
                        if x >= start[0].min(end[0]) && x <= start[0].max(end[0]) {
                            points.push([x, z]);
                        }
                    }
                }
                for x in start[0].min(end[0])..=start[0].max(end[0]) {
                    if let Some(verticals) = vertical_by_x.get(&x) {
                        for candidate in verticals {
                            let min_z = candidate.start[1].min(candidate.end[1]);
                            let max_z = candidate.start[1].max(candidate.end[1]);
                            if z >= min_z && z <= max_z {
                                points.push([x, z]);
                            }
                        }
                    }
                }
            } else {
                let x = start[0];
                if let Some(zs) = endpoints_by_x.get(&x) {
                    for &z in zs {
                        if z >= start[1].min(end[1]) && z <= start[1].max(end[1]) {
                            points.push([x, z]);
                        }
                    }
                }
                for z in start[1].min(end[1])..=start[1].max(end[1]) {
                    if let Some(horizontals) = horizontal_by_z.get(&z) {
                        for candidate in horizontals {
                            let min_x = candidate.start[0].min(candidate.end[0]);
                            let max_x = candidate.start[0].max(candidate.end[0]);
                            if x >= min_x && x <= max_x {
                                points.push([x, z]);
                            }
                        }
                    }
                }
            }

            points.sort_unstable_by(|left, right| {
                left[0].cmp(&right[0]).then(left[1].cmp(&right[1]))
            });
            points.dedup();
            graph.connect_points(&points, None, RoadTier::Dirt, DEFAULT_EDGE_WIDTH_M);
        }
        graph.base_version = graph.checksum();
        graph
    }

    #[test]
    fn indexed_build_matches_the_legacy_per_metre_build() {
        let collisions = vec![
            road(1, [0, 0], [20, 0]),
            road(2, [5, 0], [15, 0]),
            road(3, [10, 0], [10, 10]),
            road(4, [0, 5], [20, 5]),
            road(5, [10, 5], [10, 15]),
            road(6, [20, 0], [20, 20]),
            road(7, [-10, 10], [30, 10]),
            // Lenient skips and a duplicate id must behave the same.
            road(8, [3, 3], [3, 3]),
            road(9, [30, 30], [40, 44]),
            road(3, [20, 20], [20, 30]),
        ];
        let mut random = Vec::new();
        let mut seed = 0x5eed_1234_9876_abcd_u64;
        for id in 1..=48 {
            let x = next_test_coord(&mut seed, -64, 64) as i32;
            let z = next_test_coord(&mut seed, -64, 64) as i32;
            let length = 4 + (seed >> 40) as i32 % 24;
            if seed & 1 == 0 {
                random.push(road(id, [x, z], [x + length, z]));
            } else {
                random.push(road(id, [x, z], [x, z + length]));
            }
        }
        let fixtures = [
            Vec::new(),
            grid_roads(6, 16, [-40, -40]),
            collisions,
            random,
        ];
        for (index, roads) in fixtures.iter().enumerate() {
            let graph = RoadGraph::build(roads).expect("indexed build");
            let legacy = legacy_build(roads);
            assert_eq!(
                graph.checksum(),
                legacy.checksum(),
                "checksum differs for fixture {index}"
            );
            assert_equivalent(&graph, &legacy);
        }
    }

    #[test]
    fn sixty_four_grid_build_is_golden() {
        let graph = RoadGraph::build(&grid_roads(64, 16, [0, 0])).expect("build");
        let stats = graph.stats();
        assert_eq!(stats.roads, 128);
        assert_eq!(stats.nodes, 4_096);
        assert_eq!(stats.edges, 8_064);
        assert_eq!(stats.components, 1);
        assert_eq!(stats.total_length_m, 129_024.0);
        // The benchmark's graph fingerprint, pinned before the build rewrite.
        assert_eq!(graph.checksum(), 0x4ba1_7cb8_87e8_d9c5);
        assert_eq!(graph.nearest_node([0.0, 0.0]), Some(([0, 0], 0.0)));
        assert_eq!(
            graph.distance_m([0.0, 0.0], [1_008.0, 1_008.0]),
            Some(2_016.0)
        );
    }

    #[test]
    fn appending_a_grid_matches_a_fresh_build() {
        let roads = grid_roads(6, 16, [-40, -40]);
        let mut incremental = RoadGraph::build(&[]).expect("build");
        for (index, segment) in roads.iter().enumerate() {
            assert!(
                incremental.add_segment(segment).expect("append"),
                "segment {index} should be new"
            );
        }
        let fresh = RoadGraph::build(&roads).expect("build");
        assert_equivalent(&incremental, &fresh);
        assert_eq!(incremental.stats().components, 1);
    }

    #[test]
    fn appending_collinear_and_crossing_segments_matches_build() {
        let roads = [
            road(1, [0, 0], [20, 0]),
            road(2, [5, 0], [15, 0]),
            road(3, [10, 0], [10, 10]),
            road(4, [0, 5], [20, 5]),
            road(5, [10, 5], [10, 15]),
            road(6, [20, 0], [20, 20]),
            road(7, [-10, 10], [30, 10]),
        ];
        let mut incremental = RoadGraph::build(&[]).expect("build");
        for (index, segment) in roads.iter().enumerate() {
            incremental.add_segment(segment).expect("append");
            let fresh = RoadGraph::build(&roads[..=index]).expect("build");
            assert_equivalent(&incremental, &fresh);
        }
    }

    #[test]
    fn duplicate_appends_are_no_ops() {
        let first = road(1, [0, 0], [10, 0]);
        let mut graph = RoadGraph::build(&[]).expect("build");
        assert!(graph.add_segment(&first).expect("append"));
        let checksum = graph.checksum();
        let stats = graph.stats();

        // Exact id and geometry: no graph change and no extra record.
        assert!(!graph.add_segment(&first).expect("duplicate"));
        assert_eq!(graph.checksum(), checksum);
        assert_eq!(graph.stats(), stats);

        // Same geometry under a new id: the graph is unchanged, but the
        // record counts exactly as `build` would count it.
        let duplicate_geometry = road(2, [0, 0], [10, 0]);
        assert!(!graph.add_segment(&duplicate_geometry).expect("duplicate"));
        assert_eq!(graph.checksum(), checksum);
        assert_eq!(graph.stats().roads, 2);

        let fresh = RoadGraph::build(&[first, duplicate_geometry]).expect("build");
        assert_eq!(graph.checksum(), fresh.checksum());
        assert_eq!(graph.stats(), fresh.stats());
    }

    #[test]
    fn invalid_appends_leave_the_graph_unchanged() {
        let mut graph = RoadGraph::build(&[road(1, [0, 0], [10, 0]), road(2, [10, 0], [10, 10])])
            .expect("build");
        let before = graph.clone();
        for (segment, reason) in [
            (road(99, [0, 0], [0, 0]), "zero_length"),
            (road(99, [0, 0], [5, 5]), "not_axis_aligned"),
            (
                road(99, [1_000_001, 0], [1_000_010, 0]),
                "coordinate_out_of_range",
            ),
            (
                road(99, [-1_000_001, 0], [-1_000_010, 0]),
                "coordinate_out_of_range",
            ),
        ] {
            assert_eq!(
                graph.add_segment(&segment),
                Err(TrafficError::InvalidSegment { id: 99, reason }),
                "segment {segment:?}"
            );
            assert_eq!(graph, before, "graph changed after rejecting {segment:?}");
        }

        let conflicting_id = road(1, [0, 0], [5, 0]);
        assert_eq!(
            graph.add_segment(&conflicting_id),
            Err(TrafficError::DuplicateRoadId(1))
        );
        assert_eq!(graph, before);
    }

    #[test]
    fn appending_respects_the_road_cap() {
        let mut graph = RoadGraph::build(&[]).expect("build");
        // Poke the private counter instead of appending 10,000 roads.
        graph.road_count = MAX_TRAFFIC_ROADS;
        assert_eq!(
            graph.add_segment(&road(1, [0, 0], [10, 0])),
            Err(TrafficError::TooManyRoads(MAX_TRAFFIC_ROADS + 1))
        );
        assert!(graph.is_empty());
        assert_eq!(graph.stats().roads, MAX_TRAFFIC_ROADS);
    }

    #[test]
    fn appending_respects_the_node_cap() {
        let mut graph = RoadGraph::build(&[road(1, [0, 0], [10, 0])]).expect("build");
        for index in 0..MAX_TRAFFIC_NODES {
            graph
                .adjacency
                .insert([1_000 + index as i32, 0], Vec::new());
        }
        let node_count = graph.adjacency.len();
        assert_eq!(
            graph.add_segment(&road(2, [0, 0], [10, 0])),
            Err(TrafficError::TooManyNodes(MAX_TRAFFIC_NODES + 2))
        );
        assert_eq!(graph.adjacency.len(), node_count);
        assert_eq!(graph.stats().roads, 1);
    }

    #[test]
    fn appending_a_segment_connects_two_components() {
        let first = road(1, [0, 0], [10, 0]);
        let second = road(2, [20, 0], [30, 0]);
        let mut graph = RoadGraph::build(&[first.clone(), second.clone()]).expect("build");
        assert_eq!(graph.stats().components, 2);
        assert_eq!(graph.distance_m([0.0, 0.0], [30.0, 0.0]), None);

        let bridge = road(3, [10, 0], [20, 0]);
        assert!(graph.add_segment(&bridge).expect("append"));
        assert_eq!(graph.stats().components, 1);
        assert!((graph.distance_m([0.0, 0.0], [30.0, 0.0]).expect("path") - 30.0).abs() < 0.001);
        assert_equivalent(
            &graph,
            &RoadGraph::build(&[first, second, bridge]).expect("build"),
        );
    }

    #[test]
    fn extend_segments_counts_new_geometry_and_stops_on_error() {
        let first = road(1, [0, 0], [10, 0]);
        let second = road(2, [10, 0], [10, 10]);
        let mut graph = RoadGraph::build(&[]).expect("build");
        let result =
            graph.extend_segments(&[first.clone(), road(3, [0, 0], [0, 0]), second.clone()]);
        assert_eq!(
            result,
            Err(TrafficError::InvalidSegment {
                id: 3,
                reason: "zero_length"
            })
        );
        // The first segment landed; the invalid segment stopped the batch.
        assert_eq!(graph.stats().roads, 1);
        assert_eq!(
            graph.checksum(),
            RoadGraph::build(std::slice::from_ref(&first))
                .expect("build")
                .checksum()
        );
        assert!(graph.add_segment(&second).expect("append"));
        assert_eq!(
            graph.checksum(),
            RoadGraph::build(&[first, second])
                .expect("build")
                .checksum()
        );
    }

    #[test]
    fn extend_segments_does_not_count_already_covered_geometry() {
        let first = road(1, [0, 0], [10, 0]);
        let covered = road(2, [2, 0], [8, 0]);
        let mut graph = RoadGraph::build(&[]).expect("build");
        assert_eq!(
            graph
                .extend_segments(&[first.clone(), covered.clone()])
                .expect("extend"),
            1
        );
        assert_eq!(graph.stats().roads, 2);
        assert_eq!(
            graph.checksum(),
            RoadGraph::build(&[first, covered])
                .expect("build")
                .checksum()
        );
    }

    fn one_way_road(id: u64, start: [i32; 2], end: [i32; 2]) -> RoadSegment {
        let mut segment = road(id, start, end);
        segment.one_way = true;
        segment
    }

    #[test]
    fn one_way_blocks_reverse_travel_and_reverse_routes() {
        let graph = RoadGraph::build(&[one_way_road(1, [0, 0], [20, 0])]).expect("build");
        // Structurally the road still connects both ends for stats.
        assert_eq!(graph.stats().edges, 1);
        assert_eq!(graph.stats().components, 1);
        assert!((graph.distance_m([0.0, 0.0], [20.0, 0.0]).expect("forward") - 20.0).abs() < 0.001);
        assert_eq!(graph.distance_m([20.0, 0.0], [0.0, 0.0]), None);
        assert_eq!(graph.route_points([20.0, 0.0], [0.0, 0.0]), None);
        assert_eq!(
            graph.route_points([0.0, 0.0], [20.0, 0.0]),
            Some(vec![[0.0, 0.0], [20.0, 0.0]])
        );
    }

    #[test]
    fn one_way_flow_fields_reach_only_upstream_cells() {
        let graph = RoadGraph::build(&[one_way_road(1, [0, 0], [20, 0])]).expect("build");
        // Goal at the downstream end: the upstream node can still reach it.
        let downstream = graph.flow_to([20.0, 0.0]).expect("field");
        assert_eq!(downstream.reachable_nodes(), 2);
        assert!(
            (graph
                .flow_distance_m([0.0, 0.0], &downstream)
                .expect("reach")
                - 20.0)
                .abs()
                < 0.001
        );
        // Goal at the upstream end: the downstream node cannot travel back.
        let upstream = graph.flow_to([0.0, 0.0]).expect("field");
        assert_eq!(upstream.reachable_nodes(), 1);
        assert_eq!(graph.flow_distance_m([20.0, 0.0], &upstream), None);
        assert_eq!(graph.flow_distance_m([0.0, 0.0], &upstream), Some(0.0));
    }

    #[test]
    fn direction_flip_rebuilds_a_cached_flow_field() {
        let forward = one_way_road(1, [0, 0], [20, 0]);
        let mut reversed = forward.clone();
        reversed.start = forward.end;
        reversed.end = forward.start;
        let graph_forward = RoadGraph::build(std::slice::from_ref(&forward)).expect("forward");
        let graph_reverse = RoadGraph::build(std::slice::from_ref(&reversed)).expect("reverse");
        assert_ne!(graph_forward.checksum(), graph_reverse.checksum());
        assert_ne!(
            graph_forward.change_version(),
            graph_reverse.change_version()
        );

        let goal = [20.0, 0.0];
        let mut cache = FlowFieldCache::new(2);
        let base = cache
            .get_or_build(&graph_forward, goal)
            .expect("base field");
        assert_eq!(base.reachable_nodes(), 2);
        let base_checksum = base.checksum();
        assert_eq!(cache.misses(), 1);
        assert_eq!(cache.rebuilds(), 0);
        assert!(cache.get_for(&graph_forward, goal).is_some());

        // Reversing the one-way direction changes the directed graph version,
        // so the cached field is refused and rebuilt for the reversed road.
        assert!(cache.get_for(&graph_reverse, goal).is_none());
        let rebuilt = cache
            .get_or_build(&graph_reverse, goal)
            .expect("rebuilt field");
        assert_eq!(rebuilt.reachable_nodes(), 1);
        assert_eq!(
            rebuilt.checksum(),
            graph_reverse.flow_to(goal).expect("fresh").checksum()
        );
        assert_ne!(rebuilt.checksum(), base_checksum);
        assert_eq!(cache.misses(), 2);
        assert_eq!(cache.rebuilds(), 1);

        // Flipping back restores the original field content, with another
        // rebuild counted because the graph version changed again.
        assert!(cache.get_for(&graph_forward, goal).is_none());
        let restored = cache
            .get_or_build(&graph_forward, goal)
            .expect("restored field");
        assert_eq!(restored.reachable_nodes(), 2);
        assert_eq!(restored.checksum(), base_checksum);
        assert_eq!(cache.misses(), 3);
        assert_eq!(cache.rebuilds(), 2);
    }

    #[test]
    fn two_way_graphs_match_the_undirected_baseline() {
        let roads = [
            road(1, [0, 0], [10, 0]),
            road(2, [10, 0], [10, 10]),
            road(3, [10, 10], [0, 10]),
        ];
        let graph = RoadGraph::build(&roads).expect("build");
        let subset = RoadGraph::build(&roads[..2]).expect("build");
        assert_ne!(graph.checksum(), subset.checksum());
        // Rebuilding the same two-way input is stable and identical to the
        // pre-direction graph shape: both arc directions exist.
        assert_eq!(
            graph.checksum(),
            RoadGraph::build(&roads).expect("build").checksum()
        );
        assert_eq!(graph.stats().edges, 3);
        assert!((graph.distance_m([0.0, 0.0], [0.0, 10.0]).expect("path") - 30.0).abs() < 0.001);
        assert!((graph.distance_m([0.0, 10.0], [0.0, 0.0]).expect("path") - 30.0).abs() < 0.001);
    }

    #[test]
    fn direction_only_append_updates_without_duplicating() {
        let plain = road(1, [0, 0], [20, 0]);
        let mut graph = RoadGraph::build(std::slice::from_ref(&plain)).expect("build");
        let before = graph.stats();
        let mut directed = plain.clone();
        directed.one_way = true;
        assert!(graph.add_segment(&directed).expect("direction update"));
        // The graph now matches a fresh build from the directed segment, with
        // no extra node or edge.
        assert_eq!(
            graph.checksum(),
            RoadGraph::build(std::slice::from_ref(&directed))
                .expect("build")
                .checksum()
        );
        assert_eq!(graph.stats().edges, before.edges);
        assert_eq!(graph.stats().nodes, before.nodes);
        assert_eq!(graph.distance_m([20.0, 0.0], [0.0, 0.0]), None);
        // Re-appending the same directed segment is a no-op.
        assert!(!graph.add_segment(&directed).expect("no-op"));
    }

    fn tiered_road(id: u64, start: [i32; 2], end: [i32; 2], tier: RoadTier) -> RoadSegment {
        let mut segment = road(id, start, end);
        segment.tier = tier;
        segment
    }

    #[test]
    fn tier_travel_time_orders_dirt_paved_avenue() {
        let expected = [
            (RoadTier::Dirt, 20.0 * 1.25 / 8.0),
            (RoadTier::Paved, 20.0 / 8.0),
            (RoadTier::Avenue, 20.0 * 0.75 / 8.0),
        ];
        let mut times = Vec::new();
        for (tier, expected_seconds) in expected {
            let segment = tiered_road(1, [0, 0], [20, 0], tier);
            let graph = RoadGraph::build(std::slice::from_ref(&segment)).expect("build");
            assert_eq!(graph.edge_tier([0, 0], [20, 0]), Some(tier));
            // Distance stays in metres regardless of surface tier.
            assert!(
                (graph.distance_m([0.0, 0.0], [20.0, 0.0]).expect("distance") - 20.0).abs() < 1e-3
            );
            let seconds = graph
                .travel_time_seconds([0.0, 0.0], [20.0, 0.0], DEFAULT_TRAVEL_SPEED_MPS)
                .expect("travel time");
            assert!(
                (seconds - expected_seconds).abs() < 1e-4,
                "{tier}: {seconds} vs {expected_seconds}"
            );
            times.push(seconds);
        }
        assert!(times[0] > times[1]);
        assert!(times[1] > times[2]);
    }

    #[test]
    fn tier_capacity_and_congestion_ordering() {
        let flows = [CommuteFlow::new([0.0, 0.0], [20.0, 0.0], 400)];
        let mut capacities = Vec::new();
        let mut factors = Vec::new();
        for tier in RoadTier::ALL {
            let graph = RoadGraph::build(&[tiered_road(1, [0, 0], [20, 0], tier)]).expect("build");
            let report = graph.congestion(&flows, 8).expect("report");
            let edge = report.peak_edge.expect("peak edge");
            assert_eq!(edge.tier, tier);
            assert_eq!(edge.capacity, edge_daily_capacity(tier));
            assert_eq!(edge.travel_time_multiplier(), tier.travel_time_multiplier());
            capacities.push(edge.capacity);
            factors.push(edge.factor);
        }
        assert_eq!(
            capacities,
            [
                DEFAULT_EDGE_DAILY_CAPACITY,
                DEFAULT_EDGE_DAILY_CAPACITY * 2,
                DEFAULT_EDGE_DAILY_CAPACITY * 4,
            ]
        );
        assert!(capacities[0] < capacities[1]);
        assert!(capacities[1] < capacities[2]);
        assert!(factors[0] > factors[1]);
        assert!(factors[1] > factors[2]);
        assert!((factors[0] - 1.4).abs() < 1e-4);
        assert!((factors[1] - 1.2).abs() < 1e-4);
        assert!((factors[2] - 1.1).abs() < 1e-4);

        // A load beyond dirt capacity overloads only the dirt edge.
        let heavy = [CommuteFlow::new([0.0, 0.0], [20.0, 0.0], 1_500)];
        for (tier, expected_overloaded) in [
            (RoadTier::Dirt, 1),
            (RoadTier::Paved, 0),
            (RoadTier::Avenue, 0),
        ] {
            let graph = RoadGraph::build(&[tiered_road(1, [0, 0], [20, 0], tier)]).expect("build");
            let report = graph.congestion(&heavy, 8).expect("report");
            assert_eq!(report.overloaded_edges, expected_overloaded, "{tier}");
        }
    }

    fn width_road(id: u64, start: [i32; 2], end: [i32; 2], width_m: u8) -> RoadSegment {
        let mut segment = road(id, start, end);
        segment.width_m = width_m;
        segment
    }

    #[test]
    fn width_scaled_capacity_scales_from_the_eight_metre_default() {
        assert_eq!(DEFAULT_EDGE_WIDTH_M, 8);
        for tier in RoadTier::ALL {
            let base = edge_daily_capacity(tier);
            assert_eq!(edge_daily_capacity_width(tier, 8), base);
            assert_eq!(edge_daily_capacity_width(tier, 16), base * 2);
            assert_eq!(edge_daily_capacity_width(tier, 4), base / 2);
            assert_eq!(edge_daily_capacity_width(tier, 2), base / 4);
            assert_eq!(edge_daily_capacity_width(tier, 24), base * 3);
            // Widths outside the road-store range clamp to its narrowest and
            // widest values instead of producing zero or unbounded capacity.
            assert_eq!(
                edge_daily_capacity_width(tier, 0),
                edge_daily_capacity_width(tier, MIN_ROAD_WIDTH_M)
            );
            assert_eq!(
                edge_daily_capacity_width(tier, u8::MAX),
                edge_daily_capacity_width(tier, MAX_ROAD_WIDTH_M)
            );
            assert!(edge_daily_capacity_width(tier, 16) > edge_daily_capacity_width(tier, 8));
            assert!(edge_daily_capacity_width(tier, 4) < edge_daily_capacity_width(tier, 8));
        }
    }

    #[test]
    fn edge_width_scales_congestion_capacity_and_reduces_factor() {
        let flows = [CommuteFlow::new([0.0, 0.0], [20.0, 0.0], 400)];
        let mut factors = Vec::new();
        let mut checksums = Vec::new();
        for (width, expected_capacity, expected_factor) in
            [(8_u8, 1_000_u64, 1.4_f32), (16, 2_000, 1.2), (4, 500, 1.8)]
        {
            let segment = width_road(1, [0, 0], [20, 0], width);
            let graph = RoadGraph::build(std::slice::from_ref(&segment)).expect("build");
            assert_eq!(graph.edge_width_m([0, 0], [20, 0]), Some(width));
            assert_eq!(graph.edge_width_m([0, 0], [0, 20]), None);
            if width == 8 {
                // Default width stays out of the metadata map so legacy graphs
                // retain their checksum and memory shape.
                assert!(graph.edge_widths.is_empty());
            }
            let report = graph.congestion(&flows, 8).expect("report");
            let edge = report.peak_edge.expect("peak edge");
            assert_eq!(edge.width_m, width);
            assert_eq!(edge.tier, RoadTier::Dirt);
            assert_eq!(edge.capacity, expected_capacity);
            assert_eq!(
                edge.capacity,
                edge_daily_capacity_width(RoadTier::Dirt, width)
            );
            assert!(
                (edge.factor - expected_factor).abs() < 0.000_1,
                "{width} m: {} vs {expected_factor}",
                edge.factor
            );
            assert_eq!(report.overloaded_edges, 0);
            factors.push(edge.factor);
            checksums.push(report.checksum());
        }
        // 4 m > 8 m > 16 m in congestion factor; wider edges carry more capacity.
        assert!(factors[2] > factors[0]);
        assert!(factors[0] > factors[1]);
        assert_ne!(checksums[0], checksums[1]);
        assert_ne!(checksums[0], checksums[2]);
    }

    #[test]
    fn graph_checksum_and_stats_ignore_default_width_metadata() {
        let default = width_road(1, [0, 0], [20, 0], 8);
        let graph = RoadGraph::build(std::slice::from_ref(&default)).expect("build");
        assert!(graph.edge_widths.is_empty());
        assert_eq!(graph.stats().nodes, 2);
        assert_eq!(graph.stats().edges, 1);
        assert_eq!(graph.stats().total_length_m, 20.0);

        let wide = width_road(1, [0, 0], [20, 0], 16);
        let wide_graph = RoadGraph::build(std::slice::from_ref(&wide)).expect("build");
        // Geometry/stats are unchanged; width is additive graph metadata.
        assert_eq!(wide_graph.stats(), graph.stats());
        assert_ne!(wide_graph.checksum(), graph.checksum());
    }

    #[test]
    fn split_edges_and_one_way_preserve_width() {
        let mut directed = width_road(1, [0, 0], [20, 0], 16);
        directed.one_way = true;
        let crossing = road(2, [10, -10], [10, 10]);
        let graph = RoadGraph::build(&[directed, crossing]).expect("build");
        assert_eq!(graph.edge_width_m([0, 0], [10, 0]), Some(16));
        assert_eq!(graph.edge_width_m([10, 0], [20, 0]), Some(16));
        assert_eq!(graph.edge_width_m([10, 0], [10, 10]), Some(8));
        assert_eq!(graph.edge_tier([0, 0], [10, 0]), Some(RoadTier::Dirt));
        assert_eq!(graph.distance_m([20.0, 0.0], [0.0, 0.0]), None);

        let flows = [CommuteFlow::new([0.0, 0.0], [20.0, 0.0], 400)];
        let report = graph.congestion(&flows, 8).expect("report");
        assert_eq!(report.edges, 2);
        for edge in &report.all_edges {
            if edge.from[1] == 0 && edge.to[1] == 0 {
                assert_eq!(edge.width_m, 16);
                assert_eq!(edge.capacity, edge_daily_capacity_width(RoadTier::Dirt, 16));
                assert!((edge.factor - 1.2).abs() < 0.000_1);
            }
        }
    }

    #[test]
    fn width_change_append_rebuilds_and_updates_congestion() {
        let narrow = width_road(1, [0, 0], [20, 0], 4);
        let mut graph = RoadGraph::build(std::slice::from_ref(&narrow)).expect("build");
        let flows = [CommuteFlow::new([0.0, 0.0], [20.0, 0.0], 400)];
        assert_eq!(
            graph
                .congestion(&flows, 8)
                .expect("report")
                .peak_edge
                .expect("edge")
                .capacity,
            500
        );

        let wide = width_road(1, [0, 0], [20, 0], 16);
        assert!(graph.add_segment(&wide).expect("width update"));
        assert_eq!(graph.edge_width_m([0, 0], [20, 0]), Some(16));
        assert_eq!(
            graph.checksum(),
            RoadGraph::build(std::slice::from_ref(&wide))
                .expect("fresh")
                .checksum()
        );
        let report = graph.congestion(&flows, 8).expect("report");
        let edge = report.peak_edge.expect("edge");
        assert_eq!(edge.width_m, 16);
        assert_eq!(edge.capacity, 2_000);
        assert!((edge.factor - 1.2).abs() < 0.000_1);

        // Returning to the default 8 m width clears the override again.
        let default = width_road(1, [0, 0], [20, 0], 8);
        assert!(graph.add_segment(&default).expect("default width update"));
        assert_eq!(graph.edge_width_m([0, 0], [20, 0]), Some(8));
        assert!(graph.edge_widths.is_empty());
        assert_eq!(
            graph.checksum(),
            RoadGraph::build(std::slice::from_ref(&default))
                .expect("fresh default")
                .checksum()
        );
    }

    #[test]
    fn tiered_route_choice_prefers_the_faster_surface() {
        let roads = [
            tiered_road(1, [0, 0], [40, 0], RoadTier::Dirt),
            tiered_road(2, [0, 0], [0, 10], RoadTier::Avenue),
            tiered_road(3, [0, 10], [40, 10], RoadTier::Avenue),
            tiered_road(4, [40, 10], [40, 0], RoadTier::Avenue),
        ];
        let graph = RoadGraph::build(&roads).expect("build");
        // The dirt road is the shortest distance (40 m) ...
        assert!((graph.distance_m([0.0, 0.0], [40.0, 0.0]).expect("distance") - 40.0).abs() < 1e-3);
        // ... but the 60 m avenue detour is faster: 60 * 0.75 = 45 m equivalent.
        let seconds = graph
            .travel_time_seconds([0.0, 0.0], [40.0, 0.0], 8.0)
            .expect("travel time");
        assert!((seconds - 45.0 / 8.0).abs() < 1e-4, "{seconds}");
        // Invalid speed and disconnected points are rejected.
        assert_eq!(
            graph.travel_time_seconds([0.0, 0.0], [40.0, 0.0], 0.0),
            None
        );
        assert_eq!(
            graph.travel_time_seconds([0.0, 0.0], [f32::NAN, 0.0], 8.0),
            None
        );
    }

    #[test]
    fn tiered_one_way_and_split_edges_preserve_tier() {
        let mut directed = tiered_road(1, [0, 0], [20, 0], RoadTier::Avenue);
        directed.one_way = true;
        let crossing = road(2, [10, -10], [10, 10]);
        let graph = RoadGraph::build(&[directed, crossing]).expect("build");
        assert_eq!(graph.edge_tier([0, 0], [10, 0]), Some(RoadTier::Avenue));
        assert_eq!(graph.edge_tier([10, 0], [20, 0]), Some(RoadTier::Avenue));
        assert_eq!(graph.edge_tier([10, 0], [10, 10]), Some(RoadTier::Dirt));
        assert!(graph.distance_m([0.0, 0.0], [20.0, 0.0]).is_some());
        assert_eq!(graph.distance_m([20.0, 0.0], [0.0, 0.0]), None);
        let seconds = graph
            .travel_time_seconds([0.0, 0.0], [20.0, 0.0], DEFAULT_TRAVEL_SPEED_MPS)
            .expect("travel time");
        assert!((seconds - 20.0 * 0.75 / DEFAULT_TRAVEL_SPEED_MPS).abs() < 1e-4);
    }

    #[test]
    fn tier_change_append_rebuilds_and_updates_graph_travel_time() {
        let plain = road(1, [0, 0], [20, 0]);
        let mut graph = RoadGraph::build(std::slice::from_ref(&plain)).expect("build");
        let dirt_time = graph
            .travel_time_seconds([0.0, 0.0], [20.0, 0.0], DEFAULT_TRAVEL_SPEED_MPS)
            .expect("dirt time");
        let paved = tiered_road(1, [0, 0], [20, 0], RoadTier::Paved);
        assert!(graph.add_segment(&paved).expect("tier update"));
        assert_eq!(graph.edge_tier([0, 0], [20, 0]), Some(RoadTier::Paved));
        let paved_time = graph
            .travel_time_seconds([0.0, 0.0], [20.0, 0.0], DEFAULT_TRAVEL_SPEED_MPS)
            .expect("paved time");
        assert!(paved_time < dirt_time);
        assert_eq!(
            graph.checksum(),
            RoadGraph::build(std::slice::from_ref(&paved))
                .expect("fresh")
                .checksum()
        );
    }

    fn parallel_routes(short_width: u8, long_width: u8) -> Vec<RoadSegment> {
        vec![
            width_road(1, [0, 0], [40, 0], short_width),
            width_road(2, [0, 0], [0, 10], long_width),
            width_road(3, [0, 10], [40, 10], long_width),
            width_road(4, [40, 10], [40, 0], long_width),
        ]
    }

    fn shared_parallel_flows(count: usize, trips: u32) -> Vec<CommuteFlow> {
        (0..count)
            .map(|_| CommuteFlow::new([0.0, 0.0], [40.0, 0.0], trips))
            .collect()
    }

    fn report_edge_load(report: &CongestionReport, from: RoadNode, to: RoadNode) -> u64 {
        let key = canonical_edge(from, to);
        report
            .all_edges
            .iter()
            .find(|edge| [edge.from, edge.to] == key)
            .map_or(0, |edge| edge.load)
    }

    #[test]
    fn congestion_aware_matches_v0_on_free_flow_tree() {
        let roads = [
            road(1, [0, 0], [20, 0]),
            road(2, [20, 0], [20, 10]),
            road(3, [20, 0], [40, 0]),
            road(4, [50, 50], [60, 50]),
        ];
        let graph = RoadGraph::build(&roads).expect("build");
        let flows = [
            CommuteFlow::new([0.0, 0.0], [40.0, 0.0], 3),
            CommuteFlow::new([-2.0, 4.0], [25.0, 15.0], 5),
            CommuteFlow::new([0.0, 0.0], [50.0, 50.0], 4),
            CommuteFlow::new([0.0, 0.0], [40.0, 0.0], 0),
            CommuteFlow::new([f32::NAN, 0.0], [0.0, 0.0], 2),
        ];
        let v0 = graph.congestion(&flows, 4).expect("v0 report");
        let aware = graph.congestion_aware(&flows, 4).expect("aware report");
        assert_eq!(aware, v0);
        assert_eq!(aware.checksum(), v0.checksum());
        assert_eq!(aware.routed_flows, 2);
        assert_eq!(aware.skipped_flows, 3);

        let empty_v0 = graph.congestion(&[], 4).expect("empty v0");
        let empty_aware = graph.congestion_aware(&[], 4).expect("empty aware");
        assert_eq!(empty_aware, empty_v0);
        assert_eq!(empty_aware.checksum(), empty_v0.checksum());
    }

    #[test]
    fn congestion_aware_shifts_flows_off_a_saturated_short_route() {
        let graph = RoadGraph::build(&parallel_routes(8, 8)).expect("build");
        let flows = shared_parallel_flows(10, 150);
        let v0 = graph.congestion(&flows, 16).expect("v0 report");
        assert_eq!(v0.edges, 1);
        assert_eq!(report_edge_load(&v0, [0, 0], [40, 0]), 1_500);
        assert_eq!(report_edge_load(&v0, [0, 10], [40, 10]), 0);

        let aware = graph.congestion_aware(&flows, 16).expect("aware report");
        assert_eq!(aware.routed_flows, 10);
        assert_eq!(aware.total_trips, 1_500);
        let short_load = report_edge_load(&aware, [0, 0], [40, 0]);
        let long_load = report_edge_load(&aware, [0, 10], [40, 10]);
        assert!(long_load > 0, "some flows must shift to the longer route");
        assert!(
            short_load > 0,
            "the short route keeps flow below saturation"
        );
        assert_eq!(short_load + long_load, 1_500);
        assert!(short_load > long_load);
        assert_eq!(report_edge_load(&aware, [0, 0], [0, 10]), long_load);
        assert_eq!(report_edge_load(&aware, [40, 10], [40, 0]), long_load);
        assert_eq!(aware.edges, 4);
        // Final report loads and factors match the charged routes.
        let short_edge = aware
            .all_edges
            .iter()
            .find(|edge| [edge.from, edge.to] == [[0, 0], [40, 0]])
            .expect("short edge");
        assert_eq!(short_edge.load, short_load);
        assert!(
            (short_edge.factor - (1.0 + short_load as f32 / 1_000.0)).abs() < 1e-4,
            "factor must reflect final assigned load"
        );
    }

    #[test]
    fn wider_short_route_keeps_more_flow_than_narrow_short_route() {
        let flows = shared_parallel_flows(10, 150);
        let narrow = RoadGraph::build(&parallel_routes(8, 8)).expect("narrow build");
        let wide = RoadGraph::build(&parallel_routes(16, 8)).expect("wide build");
        let narrow_report = narrow
            .congestion_with_routing(&flows, 16, 8)
            .expect("narrow report");
        let wide_report = wide
            .congestion_with_routing(&flows, 16, 8)
            .expect("wide report");
        let narrow_short = report_edge_load(&narrow_report, [0, 0], [40, 0]);
        let wide_short = report_edge_load(&wide_report, [0, 0], [40, 0]);
        let narrow_long = report_edge_load(&narrow_report, [0, 10], [40, 10]);
        let wide_long = report_edge_load(&wide_report, [0, 10], [40, 10]);
        assert!(narrow_short > 0 && wide_short > 0);
        assert!(narrow_long > 0 && wide_long > 0);
        assert_eq!(narrow_short + narrow_long, 1_500);
        assert_eq!(wide_short + wide_long, 1_500);
        assert!(
            wide_short > narrow_short,
            "the wider short road has more capacity: {wide_short} vs {narrow_short}"
        );
        assert!(
            wide_long < narrow_long,
            "the wider short road diverts fewer trips: {wide_long} vs {narrow_long}"
        );
        let wide_edge = wide_report
            .all_edges
            .iter()
            .find(|edge| [edge.from, edge.to] == [[0, 0], [40, 0]])
            .expect("wide short edge");
        assert_eq!(wide_edge.capacity, 2_000);
    }

    #[test]
    fn congestion_aware_is_permutation_and_direction_independent() {
        let graph = RoadGraph::build(&grid_roads(4, 10, [0, 0])).expect("build");
        let flows = [
            CommuteFlow::new([0.0, 0.0], [30.0, 30.0], 400),
            CommuteFlow::new([30.0, 0.0], [0.0, 30.0], 350),
            CommuteFlow::new([10.0, 10.0], [20.0, 20.0], 300),
            CommuteFlow::new([0.0, 30.0], [30.0, 0.0], 250),
            CommuteFlow::new([20.0, 0.0], [10.0, 30.0], 200),
        ];
        let forward = graph
            .congestion_with_routing(&flows, 16, 4)
            .expect("forward");
        let permuted_flows = [flows[4], flows[1], flows[3], flows[0], flows[2]];
        let permuted = graph
            .congestion_with_routing(&permuted_flows, 16, 4)
            .expect("permuted");
        assert_eq!(forward, permuted);
        assert_eq!(forward.checksum(), permuted.checksum());

        let reversed_flows: Vec<CommuteFlow> = flows
            .iter()
            .rev()
            .map(|flow| CommuteFlow::new(flow.to, flow.from, flow.trips))
            .collect();
        let reversed = graph
            .congestion_with_routing(&reversed_flows, 16, 4)
            .expect("reversed");
        assert_eq!(forward, reversed);
        assert_eq!(forward.checksum(), reversed.checksum());
        assert!(forward.edges > 0);
    }

    #[test]
    fn weighted_route_helper_ties_and_zero_weights_are_deterministic() {
        let roads = [
            road(1, [0, 0], [10, 0]),
            road(2, [10, 0], [10, 10]),
            road(3, [0, 0], [0, 10]),
            road(4, [0, 10], [10, 10]),
        ];
        let first = RoadGraph::build(&roads).expect("build");
        let mut reversed_roads = roads.to_vec();
        reversed_roads.reverse();
        let second = RoadGraph::build(&reversed_roads).expect("build");
        let expected = vec![[0.0, 0.0], [0.0, 10.0], [10.0, 10.0]];
        assert_eq!(
            first.route_points_with_weight([0.0, 0.0], [10.0, 10.0], |_, _, length| {
                u64::from(length)
            }),
            Some(expected.clone())
        );
        assert_eq!(
            second.route_points_with_weight([0.0, 0.0], [10.0, 10.0], |_, _, length| {
                u64::from(length)
            }),
            Some(expected)
        );
        // Zero weights clamp to one and still terminate with a deterministic path.
        assert_eq!(
            first.route_points_with_weight([0.0, 0.0], [10.0, 10.0], |_, _, _| 0),
            Some(vec![[0.0, 0.0], [0.0, 10.0], [10.0, 10.0]])
        );
        assert_eq!(
            first.route_points_with_weight([f32::NAN, 0.0], [0.0, 0.0], |_, _, _| 1),
            None
        );
        assert_eq!(
            RoadGraph::build(&[])
                .expect("empty")
                .route_points_with_weight([5.0, 5.0], [5.0, 5.0], |_, _, _| 1),
            Some(vec![[5.0, 5.0], [5.0, 5.0]])
        );

        // A custom weight can prefer the longer geometric route.
        let graph = RoadGraph::build(&parallel_routes(8, 8)).expect("parallel");
        let points = graph
            .route_points_with_weight([0.0, 0.0], [40.0, 0.0], |from, to, length| {
                if from == [0, 0] && to == [40, 0] {
                    1_000
                } else {
                    u64::from(length)
                }
            })
            .expect("weighted route");
        assert!(points.contains(&[0.0, 10.0]));
        assert!(points.contains(&[40.0, 10.0]));
    }

    #[test]
    fn congestion_aware_honors_one_way_direction() {
        let mut direct = road(1, [0, 0], [40, 0]);
        direct.one_way = true;
        let roads = [
            direct.clone(),
            road(2, [0, 0], [0, 10]),
            road(3, [0, 10], [40, 10]),
            road(4, [40, 10], [40, 0]),
        ];
        let graph = RoadGraph::build(&roads).expect("build");
        let flows = [
            CommuteFlow::new([0.0, 0.0], [40.0, 0.0], 100),
            CommuteFlow::new([40.0, 0.0], [0.0, 0.0], 20),
        ];
        let report = graph.congestion_aware(&flows, 8).expect("report");
        assert_eq!(report.routed_flows, 2);
        assert_eq!(report.skipped_flows, 0);
        assert_eq!(report_edge_load(&report, [0, 0], [40, 0]), 100);
        assert_eq!(report_edge_load(&report, [0, 0], [0, 10]), 20);
        assert_eq!(report_edge_load(&report, [40, 10], [40, 0]), 20);
        assert!(graph
            .congestion_edge_cost_units([0, 0], [40, 0], 0)
            .is_some());
        assert_eq!(graph.congestion_edge_cost_units([40, 0], [0, 0], 0), None);
        let reverse_points = graph
            .route_points_with_weight([40.0, 0.0], [0.0, 0.0], |_, _, length| u64::from(length))
            .expect("reverse detour");
        assert!(reverse_points.contains(&[40.0, 10.0]));
        assert!(reverse_points.contains(&[0.0, 10.0]));

        // With only the one-way direct road, the reverse commute is skipped.
        let one_way = RoadGraph::build(std::slice::from_ref(&direct)).expect("one-way build");
        let reverse_only = [CommuteFlow::new([40.0, 0.0], [0.0, 0.0], 20)];
        let skipped = one_way
            .congestion_aware(&reverse_only, 8)
            .expect("skipped report");
        assert_eq!(skipped.routed_flows, 0);
        assert_eq!(skipped.skipped_flows, 1);
        assert!(skipped.is_empty());
    }

    #[test]
    fn congestion_aware_uses_tier_weighted_free_flow() {
        let roads = [
            tiered_road(1, [0, 0], [40, 0], RoadTier::Dirt),
            tiered_road(2, [0, 0], [0, 10], RoadTier::Avenue),
            tiered_road(3, [0, 10], [40, 10], RoadTier::Avenue),
            tiered_road(4, [40, 10], [40, 0], RoadTier::Avenue),
        ];
        let graph = RoadGraph::build(&roads).expect("build");
        let flows = [CommuteFlow::new([0.0, 0.0], [40.0, 0.0], 10)];
        let v0 = graph.congestion(&flows, 8).expect("v0");
        assert_eq!(v0.edges, 1);
        assert_eq!(report_edge_load(&v0, [0, 0], [40, 0]), 10);
        let aware = graph.congestion_aware(&flows, 8).expect("aware");
        assert_eq!(aware.edges, 3);
        assert_eq!(report_edge_load(&aware, [0, 0], [40, 0]), 0);
        assert!(aware
            .all_edges
            .iter()
            .all(|edge| edge.tier == RoadTier::Avenue));
    }

    #[test]
    fn congestion_aware_walking_legs_add_length_but_not_edge_load() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [20, 0])]).expect("build");
        let flows = [CommuteFlow::new([-3.0, 4.0], [23.0, 4.0], 5)];
        let report = graph.congestion_aware(&flows, 4).expect("report");
        assert_eq!(report.routed_flows, 1);
        assert_eq!(report.edges, 1);
        assert_eq!(report.peak_load, 5);
        assert!((report.total_route_length_m - 30.0).abs() < 0.001);
        assert_eq!(
            report.checksum(),
            graph.congestion(&flows, 4).expect("v0").checksum()
        );
    }

    #[test]
    fn congestion_aware_caps_flows_trips_and_iterations() {
        let graph = RoadGraph::build(&parallel_routes(8, 8)).expect("build");
        let flows = shared_parallel_flows(3, 100);
        let all = graph.congestion_aware(&flows, 8).expect("all");
        assert_eq!(all.routed_flows, 3);
        assert_eq!(all.skipped_flows, 0);
        let capped = graph.congestion_aware(&flows, 2).expect("capped");
        assert_eq!(capped.routed_flows, 2);
        assert_eq!(capped.skipped_flows, 1);
        assert_eq!(capped.total_trips, 200);
        let none = graph.congestion_aware(&flows, 0).expect("none");
        assert!(none.is_empty());
        assert_eq!(none.skipped_flows, 3);

        let zero_iterations = graph
            .congestion_with_routing(&flows, 8, 0)
            .expect("zero iterations");
        let one_iteration = graph
            .congestion_with_routing(&flows, 8, 1)
            .expect("one iteration");
        assert_eq!(zero_iterations, one_iteration);
        let clamped_max = graph
            .congestion_with_routing(&flows, 8, MAX_CONGESTION_ITERATIONS)
            .expect("max iterations");
        let huge = graph
            .congestion_with_routing(&flows, 8, usize::MAX)
            .expect("huge iterations");
        assert_eq!(huge, clamped_max);
        assert_eq!(
            huge.checksum(),
            graph
                .congestion_with_routing(&flows, 8, MAX_CONGESTION_ITERATIONS)
                .expect("repeat")
                .checksum()
        );
        assert_eq!(
            graph
                .congestion_aware(&flows, 8)
                .expect("default")
                .checksum(),
            graph
                .congestion_with_routing(&flows, 8, DEFAULT_CONGESTION_ITERATIONS)
                .expect("explicit default")
                .checksum()
        );

        let single = RoadGraph::build(&[width_road(1, [0, 0], [40, 0], 8)]).expect("single");
        let saturated = [CommuteFlow::new(
            [0.0, 0.0],
            [40.0, 0.0],
            MAX_CONGESTION_TRIPS_PER_FLOW.saturating_add(100),
        )];
        let report = single.congestion_aware(&saturated, 4).expect("saturated");
        assert_eq!(report.total_trips, u64::from(MAX_CONGESTION_TRIPS_PER_FLOW));
        assert_eq!(report.peak_factor, MAX_CONGESTION_FACTOR);
        assert_eq!(report.overloaded_edges, 1);
        assert_eq!(
            report.travel_time_seconds(40.0, DEFAULT_TRAVEL_SPEED_MPS),
            Some(20.0)
        );
        let free_cost = single
            .congestion_edge_cost_units([0, 0], [40, 0], 0)
            .expect("free cost");
        let max_cost = single
            .congestion_edge_cost_units([0, 0], [40, 0], u64::MAX)
            .expect("max cost");
        assert_eq!(free_cost, 40 * 5 * CONGESTION_COST_SCALE);
        assert_eq!(
            max_cost,
            free_cost.saturating_mul(u64::from(MAX_CONGESTION_FACTOR as u32))
        );
    }

    #[test]
    fn congestion_aware_edge_cap_is_a_work_bound() {
        let graph = RoadGraph::build(&[road(1, [0, 0], [20, 0])]).expect("build");
        let flows = [CommuteFlow::new([0.0, 0.0], [20.0, 0.0], 1)];
        assert!(matches!(
            graph.congestion_with_routing_and_edge_cap(&flows, 4, 4, 0),
            Err(TrafficError::TooManyCongestionEdges(1))
        ));
        let report = graph
            .congestion_with_routing_and_edge_cap(&flows, 4, 4, 1)
            .expect("report");
        assert_eq!(report.edges, 1);
    }
}
