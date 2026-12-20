//! Read-only road-access diagnostics for placed buildings and roads.
//!
//! The classifier is a pure projection over saved placements, the road store,
//! and the derived traffic graph. It never mutates a store, save, treasury, or
//! route cache. Every building is classified with the same frontage rule lots,
//! zone growth, and tourism use: [`RoadStore::frontage_roads`] with
//! [`LOT_ROAD_GAP_M`] and the footprint bounds from
//! [`Placement::frontage_bounds`].
//!
//! Classes:
//! - `connected`: at least one frontage road belongs to the main graph
//!   component (the component with the most nodes; ties resolve to the
//!   component with the lexicographically smallest node);
//! - `isolated_road`: frontage exists, but every frontage road is on another
//!   structural component;
//! - `no_road`: no road corridor is within the standard frontage gap.
//!
//! Components are structural (one-way arcs still connect their endpoints),
//! matching [`RoadGraph::stats`]. Buildings and road rows are reported in
//! ascending id order. Counts cover every placement and segment; the row lists
//! are bounded so a 250k-building city cannot make one overlay refresh allocate
//! an unbounded payload.

use std::collections::BTreeMap;

use crate::lot::LOT_ROAD_GAP_M;
use crate::placement::Placement;
use crate::road::{RoadSegment, RoadStore};
use crate::traffic::{fnv1a_feed, RoadGraph, RoadNode, FNV_OFFSET_BASIS};

/// Maximum building rows returned for overlay drawing.
pub const MAX_ROAD_ACCESS_BUILDING_ROWS: usize = 4_096;

/// Maximum road rows returned for overlay drawing.
pub const MAX_ROAD_ACCESS_ROAD_ROWS: usize = 2_048;

/// Classification of one placed building's road access.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum RoadAccessClass {
    /// Frontage on a road in the main connected component.
    Connected,
    /// No road corridor within [`LOT_ROAD_GAP_M`] of the footprint.
    NoRoad,
    /// Frontage only on a road component detached from the main network.
    IsolatedRoad,
}

impl RoadAccessClass {
    /// Every class in legend order.
    pub const ALL: [Self; 3] = [Self::Connected, Self::NoRoad, Self::IsolatedRoad];

    /// Stable lowercase code used by the bridge, UI, and tests.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Connected => "connected",
            Self::NoRoad => "no_road",
            Self::IsolatedRoad => "isolated_road",
        }
    }
}

/// One classified placement row.
#[derive(Debug, Clone, PartialEq)]
pub struct RoadAccessBuilding {
    /// Placement id.
    pub id: u64,
    /// Placement centre `[x, z]` in metres.
    pub center: [f32; 2],
    /// Road-access class.
    pub class: RoadAccessClass,
    /// First frontage road id (main for `connected`, detached for
    /// `isolated_road`, `None` for `no_road`).
    pub road_id: Option<u64>,
}

/// One road segment row with its component classification.
#[derive(Debug, Clone, PartialEq)]
pub struct RoadAccessRoad {
    /// Road segment id.
    pub id: u64,
    /// Segment start cell `[x, z]`.
    pub start: [i32; 2],
    /// Segment end cell `[x, z]`.
    pub end: [i32; 2],
    /// Segment width in metres.
    pub width_m: u8,
    /// Whether the segment's component is the main component.
    pub main: bool,
}

/// Complete read-only road-access classification report.
#[derive(Debug, Clone, PartialEq)]
pub struct RoadAccessReport {
    /// Whether a road store is open (even when it has no segments).
    pub open: bool,
    /// Whether the road store has at least one segment.
    pub has_roads: bool,
    /// Structural graph components.
    pub components: usize,
    /// Nodes in the main component (zero with no usable roads).
    pub main_nodes: usize,
    /// Total road segments in the store.
    pub road_count: usize,
    /// Road segments on the main component.
    pub main_roads: usize,
    /// Road segments detached from the main component; zero with no usable
    /// graph.
    pub isolated_roads: usize,
    /// Total placements classified.
    pub building_count: usize,
    /// Placements with main-network frontage.
    pub connected: usize,
    /// Placements with no road frontage.
    pub no_road: usize,
    /// Placements with frontage only on detached components.
    pub isolated: usize,
    /// Bounded road rows in ascending id order.
    pub roads: Vec<RoadAccessRoad>,
    /// Bounded building rows in ascending id order.
    pub buildings: Vec<RoadAccessBuilding>,
    /// Lowest-id building that is not connected, when one exists.
    pub first_issue: Option<RoadAccessBuilding>,
    /// Whether either row list was truncated by its cap.
    pub truncated: bool,
    /// Deterministic FNV-1a checksum over the whole classification.
    pub checksum: u64,
}

/// Classify every placement and road segment against the derived graph.
///
/// `roads` is `None` when no road store is open. `graph` must be built from
/// `roads` when present; a missing/empty graph is treated as "no usable road"
/// so every building honestly classifies as [`RoadAccessClass::NoRoad`].
#[must_use]
pub fn classify_road_access(
    placements: &[Placement],
    roads: Option<&RoadStore>,
    graph: &RoadGraph,
) -> RoadAccessReport {
    let components = graph.components();
    let mut main_index = None;
    let mut main_nodes = 0_usize;
    // Components are ordered by their smallest node, so keeping the first
    // maximum resolves equal-size ties deterministically.
    for (index, component) in components.iter().enumerate() {
        if component.len() > main_nodes {
            main_nodes = component.len();
            main_index = Some(index);
        }
    }

    let mut component_by_node: BTreeMap<RoadNode, usize> = BTreeMap::new();
    for (index, component) in components.iter().enumerate() {
        for &node in component {
            component_by_node.insert(node, index);
        }
    }

    let road_list: &[RoadSegment] = roads.map_or(&[], |store| store.roads.as_slice());
    let has_roads = !road_list.is_empty();
    let mut sorted_roads: Vec<&RoadSegment> = road_list.iter().collect();
    sorted_roads.sort_by_key(|road| road.id);

    let mut road_components: BTreeMap<u64, Option<usize>> = BTreeMap::new();
    let mut road_rows = Vec::new();
    let mut main_roads = 0_usize;
    let mut isolated_roads = 0_usize;
    let mut truncated = false;

    let mut hash = FNV_OFFSET_BASIS;
    fnv1a_feed(&mut hash, u64::from(roads.is_some()));
    fnv1a_feed(&mut hash, u64::from(has_roads));
    fnv1a_feed(&mut hash, components.len() as u64);
    fnv1a_feed(&mut hash, main_nodes as u64);

    for road in &sorted_roads {
        let component = component_by_node
            .get(&road.start)
            .copied()
            .or_else(|| component_by_node.get(&road.end).copied());
        let main = main_index.is_some() && component == main_index;
        if main {
            main_roads += 1;
        } else if main_index.is_some() {
            // Detached is meaningful only relative to an existing main graph.
            isolated_roads += 1;
        }
        road_components.insert(road.id, component);
        fnv1a_feed(&mut hash, road.id);
        fnv1a_feed(&mut hash, road.start[0] as i64 as u64);
        fnv1a_feed(&mut hash, road.start[1] as i64 as u64);
        fnv1a_feed(&mut hash, road.end[0] as i64 as u64);
        fnv1a_feed(&mut hash, road.end[1] as i64 as u64);
        fnv1a_feed(&mut hash, u64::from(road.width_m));
        fnv1a_feed(&mut hash, u64::from(main));
        if road_rows.len() < MAX_ROAD_ACCESS_ROAD_ROWS {
            road_rows.push(RoadAccessRoad {
                id: road.id,
                start: road.start,
                end: road.end,
                width_m: road.width_m,
                main,
            });
        } else {
            truncated = true;
        }
    }

    let mut sorted_placements: Vec<&Placement> = placements.iter().collect();
    sorted_placements.sort_by_key(|placement| placement.id);

    let mut connected = 0_usize;
    let mut no_road = 0_usize;
    let mut isolated = 0_usize;
    let mut building_rows = Vec::new();
    let mut first_issue = None;
    fnv1a_feed(&mut hash, sorted_placements.len() as u64);

    for placement in &sorted_placements {
        let (class, road_id) =
            classify_placement(placement, roads, &road_components, main_index, has_roads);
        match class {
            RoadAccessClass::Connected => connected += 1,
            RoadAccessClass::NoRoad => no_road += 1,
            RoadAccessClass::IsolatedRoad => isolated += 1,
        }
        let row = RoadAccessBuilding {
            id: placement.id,
            center: [placement.center[0], placement.center[2]],
            class,
            road_id,
        };
        if class != RoadAccessClass::Connected && first_issue.is_none() {
            first_issue = Some(row.clone());
        }
        fnv1a_feed(&mut hash, row.id);
        fnv1a_feed(&mut hash, u64::from(row.center[0].to_bits()));
        fnv1a_feed(&mut hash, u64::from(row.center[1].to_bits()));
        fnv1a_feed(&mut hash, class_code(class));
        fnv1a_feed(&mut hash, row.road_id.unwrap_or(u64::MAX));
        if building_rows.len() < MAX_ROAD_ACCESS_BUILDING_ROWS {
            building_rows.push(row);
        } else {
            truncated = true;
        }
    }

    fn finalize_hash(hash: &mut u64, value: u64) {
        fnv1a_feed(hash, value);
    }
    finalize_hash(&mut hash, connected as u64);
    finalize_hash(&mut hash, no_road as u64);
    finalize_hash(&mut hash, isolated as u64);
    finalize_hash(&mut hash, main_roads as u64);
    finalize_hash(&mut hash, isolated_roads as u64);
    finalize_hash(&mut hash, u64::from(truncated));

    RoadAccessReport {
        open: roads.is_some(),
        has_roads,
        components: components.len(),
        main_nodes,
        road_count: road_list.len(),
        main_roads,
        isolated_roads,
        building_count: sorted_placements.len(),
        connected,
        no_road,
        isolated,
        roads: road_rows,
        buildings: building_rows,
        first_issue,
        truncated,
        checksum: hash,
    }
}

fn class_code(class: RoadAccessClass) -> u64 {
    match class {
        RoadAccessClass::Connected => 1,
        RoadAccessClass::NoRoad => 2,
        RoadAccessClass::IsolatedRoad => 3,
    }
}

fn classify_placement(
    placement: &Placement,
    roads: Option<&RoadStore>,
    road_components: &BTreeMap<u64, Option<usize>>,
    main_index: Option<usize>,
    has_roads: bool,
) -> (RoadAccessClass, Option<u64>) {
    let Some(store) = roads.filter(|_| has_roads) else {
        return (RoadAccessClass::NoRoad, None);
    };
    if main_index.is_none() {
        return (RoadAccessClass::NoRoad, None);
    }
    let bounds = placement.frontage_bounds();
    let mut detached: Option<u64> = None;
    for road in store.frontage_roads(bounds, LOT_ROAD_GAP_M) {
        let main =
            main_index.is_some() && road_components.get(&road.id).copied().flatten() == main_index;
        if main {
            return (RoadAccessClass::Connected, Some(road.id));
        }
        if detached.is_none() {
            detached = Some(road.id);
        }
    }
    match detached {
        Some(id) => (RoadAccessClass::IsolatedRoad, Some(id)),
        None => (RoadAccessClass::NoRoad, None),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::placement::Placement;
    use crate::road::{RoadSegment, RoadStore};

    fn road(id: u64, start: [i32; 2], end: [i32; 2], width_m: u8) -> RoadSegment {
        RoadSegment {
            id,
            start,
            end,
            width_m,
            one_way: false,
            tier: crate::road::RoadTier::Dirt,
        }
    }

    fn placement(id: u64, x: f32, z: f32) -> Placement {
        Placement {
            id,
            blueprint_id: "base:cottage".to_string(),
            blueprint_hash: "blake3:test".to_string(),
            blueprint_path: "/tmp/cottage.tsbp".to_string(),
            blueprint_ref: None,
            name: "Cottage".to_string(),
            center: [x, 10.0, z],
            rotation_deg: 0,
            footprint_m: [8.0, 8.0],
            bounds_m: [8.0, 4.0, 8.0],
            foundation_m: 0.0,
            material_cost: 100.0,
            resident_capacity: 1,
            job_slots: 0,
            solid_voxels: 10,
            structure: None,
            condition: 1.0,
            condition_at_s: None,
            upgrade_tier: 0,
        }
    }

    fn store_with_roads(roads: Vec<RoadSegment>) -> RoadStore {
        let mut store = RoadStore::new(2026);
        store.format_version = crate::road::ROAD_FORMAT_VERSION;
        store.roads = roads;
        store.next_id = store.roads.iter().map(|road| road.id).max().unwrap_or(0) + 1;
        store
    }

    #[test]
    fn empty_city_and_no_road_store_are_honest() {
        let graph = RoadGraph::default();
        let report = classify_road_access(&[], None, &graph);
        assert!(!report.open);
        assert!(!report.has_roads);
        assert_eq!(report.components, 0);
        assert_eq!(report.building_count, 0);
        assert!(report.first_issue.is_none());
        assert!(!report.truncated);

        let empty_roads = store_with_roads(Vec::new());
        let report = classify_road_access(&[], Some(&empty_roads), &graph);
        assert!(report.open);
        assert!(!report.has_roads);
        assert_eq!(report.road_count, 0);
        assert_eq!(report.connected + report.no_road + report.isolated, 0);
    }

    #[test]
    fn classify_road_access_with_empty_graph_marks_frontage_buildings_no_road() {
        let roads = store_with_roads(vec![road(1, [0, 0], [20, 0], 8)]);
        let placement = placement(1, 10.0, -8.0);
        assert!(roads.has_frontage(placement.frontage_bounds(), LOT_ROAD_GAP_M));

        let report = classify_road_access(&[placement], Some(&roads), &RoadGraph::default());
        assert!(report.open);
        assert!(report.has_roads);
        assert_eq!(report.components, 0);
        assert_eq!(report.main_nodes, 0);
        assert_eq!(report.road_count, 1);
        assert_eq!(report.main_roads, 0);
        assert_eq!(report.isolated_roads, 0);
        assert_eq!(report.building_count, 1);
        assert_eq!(report.connected, 0);
        assert_eq!(report.no_road, 1);
        assert_eq!(report.isolated, 0);
        assert_eq!(report.buildings[0].class, RoadAccessClass::NoRoad);
        assert_eq!(report.buildings[0].road_id, None);
        assert!(!report.roads[0].main);
        assert_eq!(report.first_issue.as_ref().map(|row| row.id), Some(1));
    }

    #[test]
    fn classifies_connected_no_road_and_isolated_road() {
        let roads = store_with_roads(vec![
            road(1, [0, 0], [40, 0], 8),
            road(2, [0, 30], [12, 30], 8),
        ]);
        let graph = RoadGraph::build(&roads.roads).expect("graph");
        assert_eq!(graph.components().len(), 2);
        let placements = vec![
            placement(3, 8.0, 30.0),   // detached road frontage
            placement(2, 20.0, -20.0), // no frontage
            placement(1, 20.0, -8.0),  // main road frontage
        ];
        let report = classify_road_access(&placements, Some(&roads), &graph);
        assert!(report.open);
        assert!(report.has_roads);
        assert_eq!(report.components, 2);
        assert_eq!(report.road_count, 2);
        assert_eq!(report.main_roads, 1);
        assert_eq!(report.isolated_roads, 1);
        assert_eq!(report.building_count, 3);
        assert_eq!(report.connected, 1);
        assert_eq!(report.no_road, 1);
        assert_eq!(report.isolated, 1);
        assert_eq!(report.buildings.len(), 3);
        // Rows are id-sorted even when input order differs.
        assert_eq!(
            report
                .buildings
                .iter()
                .map(|row| row.id)
                .collect::<Vec<_>>(),
            vec![1, 2, 3]
        );
        assert_eq!(report.buildings[0].class, RoadAccessClass::Connected);
        assert_eq!(report.buildings[0].road_id, Some(1));
        assert_eq!(report.buildings[1].class, RoadAccessClass::NoRoad);
        assert_eq!(report.buildings[1].road_id, None);
        assert_eq!(report.buildings[2].class, RoadAccessClass::IsolatedRoad);
        assert_eq!(report.buildings[2].road_id, Some(2));
        assert_eq!(report.first_issue.as_ref().map(|row| row.id), Some(2));
        assert!(report.roads[0].main);
        assert!(!report.roads[1].main);
        assert_eq!(
            report.checksum,
            classify_road_access(
                &[
                    placements[2].clone(),
                    placements[0].clone(),
                    placements[1].clone()
                ],
                Some(&roads),
                &graph,
            )
            .checksum
        );
    }

    #[test]
    fn frontage_on_main_and_detached_road_prefers_connected() {
        // Two disconnected parallel roads 8 m apart: their 2 m gaps overlap
        // between them, so a building at z=5 touches both corridors.
        let roads = store_with_roads(vec![
            road(1, [0, 0], [40, 0], 4),
            road(2, [0, 8], [12, 8], 4),
        ]);
        let graph = RoadGraph::build(&roads.roads).expect("graph");
        let buildings = vec![placement(1, 8.0, 4.0)];
        assert!(roads.has_frontage(buildings[0].frontage_bounds(), LOT_ROAD_GAP_M));
        let report = classify_road_access(&buildings, Some(&roads), &graph);
        assert_eq!(report.connected, 1);
        assert_eq!(report.isolated, 0);
        assert_eq!(report.buildings[0].road_id, Some(1));
    }

    #[test]
    fn no_road_store_marks_every_building_no_road() {
        let buildings = vec![placement(1, 8.0, -8.0), placement(2, 100.0, 100.0)];
        let report = classify_road_access(&buildings, None, &RoadGraph::default());
        assert!(!report.open);
        assert!(!report.has_roads);
        assert_eq!(report.building_count, 2);
        assert_eq!(report.connected, 0);
        assert_eq!(report.no_road, 2);
        assert_eq!(report.isolated, 0);
        assert_eq!(report.first_issue.as_ref().map(|row| row.id), Some(1));
    }

    #[test]
    fn class_matches_road_store_frontage_boundary() {
        let roads = store_with_roads(vec![road(1, [0, 0], [20, 0], 8)]);
        let graph = RoadGraph::build(&roads.roads).expect("graph");
        // Corridor reaches z = 4 + 2 = 6; footprint edge at 6 touches, 7 misses.
        let touching = placement(1, 10.0, 10.0); // bounds z 6..14
        let missing = placement(2, 10.0, 11.0); // bounds z 7..15
        assert!(roads.has_frontage(touching.frontage_bounds(), LOT_ROAD_GAP_M));
        assert!(!roads.has_frontage(missing.frontage_bounds(), LOT_ROAD_GAP_M));
        let report = classify_road_access(&[touching, missing], Some(&roads), &graph);
        assert_eq!(report.connected, 1);
        assert_eq!(report.no_road, 1);
    }

    #[test]
    fn one_way_graph_stays_structurally_connected() {
        let mut directed = road(1, [0, 0], [20, 0], 8);
        directed.one_way = true;
        let roads = store_with_roads(vec![directed]);
        let graph = RoadGraph::build(&roads.roads).expect("graph");
        assert_eq!(graph.components().len(), 1);
        let report = classify_road_access(&[placement(1, 10.0, -8.0)], Some(&roads), &graph);
        assert_eq!(report.main_roads, 1);
        assert_eq!(report.isolated_roads, 0);
        assert_eq!(report.connected, 1);
    }
}
