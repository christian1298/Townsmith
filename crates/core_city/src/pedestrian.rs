//! Pedestrian paths, shortcuts, and deterministic walking estimates.
//!
//! A [`PedestrianStore`] holds axis-aligned footpaths and shortcuts on the
//! same 1 m grid as roads. Paths are validated against water and slope with a
//! terrain-height sampler, and shortcuts must connect two public cells
//! supplied by the caller. The store is seed-bound, has a stable JSON shape,
//! and serializes an untouched store with no `paths` field so an empty store
//! stays byte-identical and neutral.
//!
//! [`PedestrianStore::report`] combines the saved road graph with footpaths
//! and shortcuts, splitting crossings and endpoints into a walking graph, and
//! runs deterministic Dijkstra over it. The walk may cut through shortcuts and
//! lot interiors; lots are not barriers to the path network. With no paths, the
//! report delegates directly to [`road_only_report`], so road-only behavior and
//! distances stay unchanged. Shortcuts whose endpoints are not public cells are
//! ignored while routing, even if a loaded save bypassed `add` validation.

use std::cmp::Reverse;
use std::collections::{BTreeMap, BTreeSet, BinaryHeap, HashSet};
use std::error::Error;
use std::fmt;

use serde::{Deserialize, Serialize};

use crate::placement::{MAX_WORLD_COORD_M, WATER_LEVEL_M};
use crate::traffic::{fnv1a_feed, RoadGraph, RoadNode, FNV_OFFSET_BASIS};

/// Current pedestrian save format.
pub const PEDESTRIAN_FORMAT_VERSION: u16 = 1;

/// Longest single path segment in metres.
pub const MAX_PATH_LENGTH_M: i32 = 512;

/// Narrowest allowed path.
pub const MIN_PATH_WIDTH_M: u8 = 1;

/// Widest allowed path.
pub const MAX_PATH_WIDTH_M: u8 = 8;

/// Maximum terrain rise/fall across one path segment's sampled width.
pub const MAX_PATH_SLOPE_M: u16 = 4;

/// Hard cap for one save.
pub const MAX_PATHS: usize = 200_000;

/// Largest id representable by the GDScript bridge.
pub const MAX_PATH_ID: u64 = i64::MAX as u64;

/// Default average walking speed in metres per second.
///
/// This is a presentation/measurement speed, not a simulation input. It is
/// applied uniformly to roads, footpaths, and shortcuts; walking time changes
/// only when the route length changes.
pub const DEFAULT_WALK_SPEED_MPS: f64 = 1.4;

const fn default_next_id() -> u64 {
    1
}

const fn is_default_next_id(value: &u64) -> bool {
    *value == 1
}

/// Convert a walk distance in metres to seconds at [`DEFAULT_WALK_SPEED_MPS`].
///
/// Negative or non-finite distances are treated as zero so reports stay
/// finite and deterministic.
#[must_use]
pub fn walk_time_seconds(walk_m: f64) -> f64 {
    if !walk_m.is_finite() || walk_m <= 0.0 {
        0.0
    } else {
        walk_m / DEFAULT_WALK_SPEED_MPS
    }
}

/// Whether a path is an ordinary public footpath or a shortcut.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PathKind {
    /// A normal public footpath.
    Footpath,
    /// A shortcut that may cut through non-road space and must join two
    /// public cells.
    Shortcut,
}

impl PathKind {
    /// Every kind in a stable order.
    pub const ALL: [Self; 2] = [Self::Footpath, Self::Shortcut];

    /// Stable lowercase name used by JSON and callers.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Footpath => "footpath",
            Self::Shortcut => "shortcut",
        }
    }

    /// Parse a stable kind name.
    #[must_use]
    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "footpath" => Some(Self::Footpath),
            "shortcut" => Some(Self::Shortcut),
            _ => None,
        }
    }
}

/// One straight axis-aligned footpath or shortcut on the 1 m grid.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PathSegment {
    /// Stable id within the world.
    pub id: u64,
    /// Start centreline cell `[x, z]`.
    pub start: [i32; 2],
    /// End centreline cell `[x, z]`.
    pub end: [i32; 2],
    /// Path width in metres.
    pub width_m: u8,
    /// Footpath or shortcut.
    pub kind: PathKind,
}

impl PathSegment {
    /// Segment length in metres. One axis is always zero.
    #[must_use]
    pub fn length_m(&self) -> i64 {
        i64::from(self.end[0] - self.start[0]).abs() + i64::from(self.end[1] - self.start[1]).abs()
    }

    /// Centre of the segment in the horizontal plane.
    #[must_use]
    pub fn center(&self) -> [f32; 2] {
        [
            (self.start[0] + self.end[0]) as f32 * 0.5,
            (self.start[1] + self.end[1]) as f32 * 0.5,
        ]
    }

    /// Whether the segment runs along X (otherwise Z).
    #[must_use]
    pub const fn runs_along_x(&self) -> bool {
        self.start[0] != self.end[0]
    }

    /// Whether this segment is a shortcut.
    #[must_use]
    pub const fn is_shortcut(&self) -> bool {
        matches!(self.kind, PathKind::Shortcut)
    }
}

/// A request to add one path segment.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PathRequest {
    /// Start centreline cell `[x, z]`.
    pub start: [i32; 2],
    /// End centreline cell `[x, z]`.
    pub end: [i32; 2],
    /// Path width in metres.
    pub width_m: u8,
    /// Footpath or shortcut.
    pub kind: PathKind,
}

/// Pedestrian path validation and persistence errors.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PedestrianError {
    /// Start and end are the same cell.
    ZeroLength,
    /// The segment is not horizontal or vertical.
    NotAxisAligned,
    /// The segment is too long for one piece.
    TooLong {
        /// Requested length.
        length: i64,
    },
    /// An identical segment already exists.
    Duplicate,
    /// A collinear segment overlaps for more than a shared endpoint.
    Overlap,
    /// Width is outside the allowed range.
    InvalidWidth {
        /// Requested width.
        width: u8,
    },
    /// A coordinate is outside the world range.
    CoordinateOutOfRange,
    /// A sampled path cell is at or below water.
    Water {
        /// Cell X.
        x: i32,
        /// Cell Z.
        z: i32,
    },
    /// Terrain rise/fall across the path exceeds the limit.
    SlopeTooSteep {
        /// Sampled rise in metres.
        rise: u16,
    },
    /// A shortcut endpoint is not a public cell.
    ShortcutNotPublic {
        /// Cell X.
        x: i32,
        /// Cell Z.
        z: i32,
    },
    /// The store is full.
    TooMany,
    /// JSON could not be parsed.
    InvalidJson(String),
    /// The save format version is not supported.
    UnsupportedVersion {
        /// Found version.
        version: u16,
    },
    /// Two paths share an id.
    DuplicateId {
        /// Duplicate id.
        id: u64,
    },
    /// A loaded record is inconsistent.
    InvalidRecord {
        /// Record id.
        id: u64,
        /// Short reason.
        reason: &'static str,
    },
    /// `next_id` is zero or not greater than every stored id.
    InvalidNextId {
        /// Found next id.
        next_id: u64,
        /// Largest stored id.
        max_id: u64,
    },
    /// Id space exhausted.
    IdExhausted,
    /// No segment carries the requested id.
    UnknownId {
        /// Requested id.
        id: u64,
    },
    /// The store belongs to another world seed.
    SeedMismatch {
        /// Seed the caller expected.
        expected: u64,
        /// Seed found in the store.
        found: u64,
    },
}

impl PedestrianError {
    /// Stable machine-readable code.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            Self::ZeroLength => "zero_length",
            Self::NotAxisAligned => "not_axis_aligned",
            Self::TooLong { .. } => "too_long",
            Self::Duplicate => "duplicate",
            Self::Overlap => "overlap",
            Self::InvalidWidth { .. } => "invalid_width",
            Self::CoordinateOutOfRange => "coordinate_out_of_range",
            Self::Water { .. } => "water",
            Self::SlopeTooSteep { .. } => "slope_too_steep",
            Self::ShortcutNotPublic { .. } => "shortcut_not_public",
            Self::TooMany => "too_many_paths",
            Self::InvalidJson(_) => "invalid_json",
            Self::UnsupportedVersion { .. } => "unsupported_version",
            Self::DuplicateId { .. } => "duplicate_id",
            Self::InvalidRecord { .. } => "invalid_record",
            Self::InvalidNextId { .. } => "invalid_next_id",
            Self::IdExhausted => "id_exhausted",
            Self::UnknownId { .. } => "unknown_id",
            Self::SeedMismatch { .. } => "seed_mismatch",
        }
    }
}

impl fmt::Display for PedestrianError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::ZeroLength => write!(formatter, "path has zero length"),
            Self::NotAxisAligned => {
                write!(formatter, "path must be horizontal or vertical")
            }
            Self::TooLong { length } => write!(
                formatter,
                "path is {length} m; the limit is {MAX_PATH_LENGTH_M} m"
            ),
            Self::Duplicate => write!(formatter, "path duplicates an existing segment"),
            Self::Overlap => write!(formatter, "path overlaps an existing segment"),
            Self::InvalidWidth { width } => write!(
                formatter,
                "path width {width} m is outside {MIN_PATH_WIDTH_M}..={MAX_PATH_WIDTH_M} m"
            ),
            Self::CoordinateOutOfRange => write!(formatter, "path coordinate is out of range"),
            Self::Water { x, z } => write!(formatter, "path crosses water at ({x}, {z})"),
            Self::SlopeTooSteep { rise } => write!(
                formatter,
                "path rise {rise} m exceeds the {MAX_PATH_SLOPE_M} m limit"
            ),
            Self::ShortcutNotPublic { x, z } => {
                write!(
                    formatter,
                    "shortcut endpoint ({x}, {z}) is not a public cell"
                )
            }
            Self::TooMany => write!(formatter, "path limit is {MAX_PATHS}"),
            Self::InvalidJson(error) => write!(formatter, "invalid pedestrian JSON: {error}"),
            Self::UnsupportedVersion { version } => {
                write!(formatter, "unsupported pedestrian format version {version}")
            }
            Self::DuplicateId { id } => write!(formatter, "duplicate path id {id}"),
            Self::InvalidRecord { id, reason } => write!(formatter, "path {id}: {reason}"),
            Self::InvalidNextId { next_id, max_id } => write!(
                formatter,
                "next path id {next_id} is not greater than {max_id}"
            ),
            Self::IdExhausted => write!(formatter, "path id space exhausted"),
            Self::UnknownId { id } => write!(formatter, "no path has id {id}"),
            Self::SeedMismatch { expected, found } => write!(
                formatter,
                "pedestrian paths use seed {found} but this world is {expected}"
            ),
        }
    }
}

impl Error for PedestrianError {}

/// Paths plus the seed and id counter for one world.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PedestrianStore {
    /// Save format version.
    pub format_version: u16,
    /// World seed these paths belong to.
    pub seed: u64,
    /// Next unused id. Omitted at its default so an empty store stays compact.
    #[serde(
        default = "default_next_id",
        skip_serializing_if = "is_default_next_id"
    )]
    pub next_id: u64,
    /// Segments, sorted by id.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub paths: Vec<PathSegment>,
}

impl PedestrianStore {
    /// Create an empty path store for a seed.
    #[must_use]
    pub const fn new(seed: u64) -> Self {
        Self {
            format_version: PEDESTRIAN_FORMAT_VERSION,
            seed,
            next_id: 1,
            paths: Vec::new(),
        }
    }

    /// Whether the store holds no path and serializes neutrally.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.paths.is_empty()
    }

    /// Alias for [`Self::is_empty`] used by neutral-behavior checks.
    #[must_use]
    pub fn is_neutral(&self) -> bool {
        self.is_empty() && self.next_id == 1
    }

    /// Whether the store belongs to `seed`.
    pub fn validate_seed(&self, seed: u64) -> Result<(), PedestrianError> {
        if self.seed != seed {
            return Err(PedestrianError::SeedMismatch {
                expected: seed,
                found: self.seed,
            });
        }
        Ok(())
    }

    /// Validate a request against terrain and public cells without mutating.
    ///
    /// Every centreline cell and width edge must be above [`WATER_LEVEL_M`],
    /// and the segment's terrain rise/fall must not exceed
    /// [`MAX_PATH_SLOPE_M`]. A shortcut's start and end cells must both satisfy
    /// `is_public`; footpaths do not require it.
    pub fn validate(
        &self,
        request: &PathRequest,
        height_at: impl Fn(i64, i64) -> u16,
        is_public: impl Fn(i32, i32) -> bool,
    ) -> Result<(), PedestrianError> {
        validate_geometry(request)?;
        if self.paths.len() >= MAX_PATHS {
            return Err(PedestrianError::TooMany);
        }
        if let Some(error) = self.conflict(request) {
            return Err(error);
        }
        if request.kind == PathKind::Shortcut {
            for point in [request.start, request.end] {
                if !is_public(point[0], point[1]) {
                    return Err(PedestrianError::ShortcutNotPublic {
                        x: point[0],
                        z: point[1],
                    });
                }
            }
        }
        validate_terrain(request, height_at)
    }

    /// Reject an exact duplicate or a collinear overlap of more than one cell.
    ///
    /// Shared endpoints (T-junctions) and perpendicular crossings are allowed.
    #[must_use]
    pub fn conflict(&self, request: &PathRequest) -> Option<PedestrianError> {
        let along_x = request.start[1] == request.end[1];
        let (perpendicular, min, max) = if along_x {
            (
                i64::from(request.start[1]),
                i64::from(request.start[0].min(request.end[0])),
                i64::from(request.start[0].max(request.end[0])),
            )
        } else {
            (
                i64::from(request.start[0]),
                i64::from(request.start[1].min(request.end[1])),
                i64::from(request.start[1].max(request.end[1])),
            )
        };
        for path in &self.paths {
            if path.runs_along_x() != along_x {
                continue;
            }
            let (path_perpendicular, path_min, path_max) = if along_x {
                (
                    i64::from(path.start[1]),
                    i64::from(path.start[0].min(path.end[0])),
                    i64::from(path.start[0].max(path.end[0])),
                )
            } else {
                (
                    i64::from(path.start[0]),
                    i64::from(path.start[1].min(path.end[1])),
                    i64::from(path.start[1].max(path.end[1])),
                )
            };
            if path_perpendicular != perpendicular {
                continue;
            }
            if path_min == min && path_max == max {
                return Some(PedestrianError::Duplicate);
            }
            if path_max.min(max) > path_min.max(min) {
                return Some(PedestrianError::Overlap);
            }
        }
        None
    }

    /// Validate and append a segment.
    pub fn add(
        &mut self,
        request: &PathRequest,
        height_at: impl Fn(i64, i64) -> u16,
        is_public: impl Fn(i32, i32) -> bool,
    ) -> Result<PathSegment, PedestrianError> {
        self.validate(request, height_at, is_public)?;
        let id = self.next_id;
        // Assignable ids are `1..i64::MAX`; the ceiling check consumes the
        // final slot so `i64::MAX` itself is never assigned.
        self.next_id = id
            .checked_add(1)
            .filter(|next| *next <= MAX_PATH_ID)
            .ok_or(PedestrianError::IdExhausted)?;
        let segment = PathSegment {
            id,
            start: request.start,
            end: request.end,
            width_m: request.width_m,
            kind: request.kind,
        };
        self.paths.push(segment.clone());
        Ok(segment)
    }

    /// Remove one segment by id.
    pub fn remove(&mut self, id: u64) -> bool {
        let before = self.paths.len();
        self.paths.retain(|path| path.id != id);
        self.paths.len() != before
    }

    /// Remove every segment and reset the id counter.
    pub fn clear(&mut self) {
        self.paths.clear();
        self.next_id = 1;
    }

    /// Serialize the paths as pretty JSON.
    pub fn to_json_pretty(&self) -> Result<String, PedestrianError> {
        serde_json::to_string_pretty(self)
            .map_err(|error| PedestrianError::InvalidJson(error.to_string()))
    }

    /// Parse and validate a path store.
    pub fn from_json(json: &str) -> Result<Self, PedestrianError> {
        let store: Self = serde_json::from_str(json)
            .map_err(|error| PedestrianError::InvalidJson(error.to_string()))?;
        store.validate_loaded()?;
        Ok(store)
    }

    /// Parse a path store and require it to belong to `seed`.
    pub fn from_json_for_seed(json: &str, seed: u64) -> Result<Self, PedestrianError> {
        let store = Self::from_json(json)?;
        store.validate_seed(seed)?;
        Ok(store)
    }

    /// Validate loaded records without terrain or public-cell samplers.
    pub fn validate_loaded(&self) -> Result<(), PedestrianError> {
        if self.format_version != PEDESTRIAN_FORMAT_VERSION {
            return Err(PedestrianError::UnsupportedVersion {
                version: self.format_version,
            });
        }
        if self.next_id == 0 || self.next_id > MAX_PATH_ID {
            return Err(PedestrianError::InvalidNextId {
                next_id: self.next_id,
                max_id: MAX_PATH_ID,
            });
        }
        if self.paths.len() > MAX_PATHS {
            return Err(PedestrianError::TooMany);
        }
        let mut ids = HashSet::with_capacity(self.paths.len());
        let mut max_id = 0;
        for path in &self.paths {
            if !ids.insert(path.id) {
                return Err(PedestrianError::DuplicateId { id: path.id });
            }
            max_id = max_id.max(path.id);
        }
        if self.next_id <= max_id {
            return Err(PedestrianError::InvalidNextId {
                next_id: self.next_id,
                max_id,
            });
        }
        for path in &self.paths {
            validate_record(path, self.next_id)?;
        }
        Ok(())
    }

    /// Stable FNV-1a checksum over the canonical JSON.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let bytes = serde_json::to_vec(self).expect("pedestrian store serialization cannot fail");
        let mut hash = FNV_OFFSET_BASIS;
        for byte in bytes {
            fnv1a_feed(&mut hash, u64::from(byte));
        }
        hash
    }

    /// Compute deterministic walking totals for origin-destination flows.
    ///
    /// Paths that cross roads or each other are split into a walking graph.
    /// Shortcuts whose endpoints are not both public under `is_public` are
    /// ignored. When the store has no usable path, this is exactly
    /// [`road_only_report`].
    #[must_use]
    pub fn report(
        &self,
        graph: &RoadGraph,
        flows: &[PedestrianFlow],
        is_public: impl Fn(i32, i32) -> bool,
    ) -> PedestrianReport {
        let usable: Vec<&PathSegment> = self
            .paths
            .iter()
            .filter(|path| match path.kind {
                PathKind::Footpath => true,
                PathKind::Shortcut => {
                    is_public(path.start[0], path.start[1]) && is_public(path.end[0], path.end[1])
                }
            })
            .collect();
        if usable.is_empty() {
            return road_only_report(graph, flows);
        }
        report_with_paths(graph, &usable, flows)
    }
}

/// One aggregate origin-destination walking flow.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PedestrianFlow {
    /// Origin point in metres, usually a home.
    pub origin: [f32; 2],
    /// Destination point in metres, usually a workplace or service.
    pub destination: [f32; 2],
    /// One-way trips carried by this pair.
    pub trips: u32,
}

impl PedestrianFlow {
    /// Create a flow.
    #[must_use]
    pub const fn new(origin: [f32; 2], destination: [f32; 2], trips: u32) -> Self {
        Self {
            origin,
            destination,
            trips,
        }
    }
}

/// Deterministic walking summary for a set of origin-destination flows.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct PedestrianReport {
    /// Total walking distance over routed trips, in metres.
    pub walk_m: f64,
    /// Total walking time over routed trips, in seconds.
    pub walk_s: f64,
    /// Routed trips.
    pub trips: u64,
    /// Share of routed trips whose chosen path used a shortcut, `0..=1`.
    pub shortcut_share: f64,
    /// Share of requested trips with a route, `0..=1`.
    ///
    /// Exactly `1.0` when no trips were requested.
    pub coverage: f64,
}

impl PedestrianReport {
    /// Mean walking distance per routed trip, or zero with no trips.
    #[must_use]
    pub fn average_walk_m(&self) -> f64 {
        if self.trips == 0 {
            0.0
        } else {
            self.walk_m / self.trips as f64
        }
    }

    /// Mean walking time per routed trip, or zero with no trips.
    #[must_use]
    pub fn average_walk_s(&self) -> f64 {
        if self.trips == 0 {
            0.0
        } else {
            self.walk_s / self.trips as f64
        }
    }

    /// Stable FNV-1a checksum over every report field.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let mut hash = FNV_OFFSET_BASIS;
        fnv1a_feed(&mut hash, self.walk_m.to_bits());
        fnv1a_feed(&mut hash, self.walk_s.to_bits());
        fnv1a_feed(&mut hash, self.trips);
        fnv1a_feed(&mut hash, self.shortcut_share.to_bits());
        fnv1a_feed(&mut hash, self.coverage.to_bits());
        hash
    }
}

/// Walking totals over the road graph alone, with no pedestrian paths.
#[must_use]
pub fn road_only_report(graph: &RoadGraph, flows: &[PedestrianFlow]) -> PedestrianReport {
    let requested = requested_trips(flows);
    let mut walk_m = 0.0_f64;
    let mut routed = 0_u64;
    for flow in flows {
        if flow.trips == 0 {
            continue;
        }
        let Some(distance_m) = graph.distance_m(flow.origin, flow.destination) else {
            continue;
        };
        if !distance_m.is_finite() || distance_m < 0.0 {
            continue;
        }
        let trips = u64::from(flow.trips);
        walk_m += f64::from(distance_m) * trips as f64;
        routed = routed.saturating_add(trips);
    }
    let coverage = coverage_of(requested, routed);
    PedestrianReport {
        walk_m,
        walk_s: walk_time_seconds(walk_m),
        trips: routed,
        shortcut_share: 0.0,
        coverage,
    }
}

fn requested_trips(flows: &[PedestrianFlow]) -> u64 {
    flows.iter().fold(0_u64, |total, flow| {
        total.saturating_add(u64::from(flow.trips))
    })
}

fn coverage_of(requested: u64, routed: u64) -> f64 {
    if requested == 0 {
        1.0
    } else {
        (routed as f64 / requested as f64).clamp(0.0, 1.0)
    }
}

/// One derived walking edge.
type WalkEdge = (RoadNode, u32, bool);

/// Combined road and pedestrian graph used by one report pass.
struct WalkGraph {
    adjacency: BTreeMap<RoadNode, Vec<WalkEdge>>,
    nodes: Vec<RoadNode>,
}

impl WalkGraph {
    fn build(graph: &RoadGraph, paths: &[&PathSegment]) -> Self {
        let mut vertices: BTreeSet<RoadNode> = graph.road_nodes().iter().copied().collect();
        for path in paths {
            vertices.insert(path.start);
            vertices.insert(path.end);
        }
        let road_arcs: Vec<(RoadNode, RoadNode, u32)> = graph.road_arcs().collect();
        for path in paths {
            for &(from, to, _) in &road_arcs {
                if let Some(point) = segment_intersection(path.start, path.end, from, to) {
                    vertices.insert(point);
                }
            }
        }
        for (index, path) in paths.iter().enumerate() {
            for other in paths.iter().skip(index + 1) {
                if let Some(point) =
                    segment_intersection(path.start, path.end, other.start, other.end)
                {
                    vertices.insert(point);
                }
            }
        }

        let mut walking = Self {
            adjacency: BTreeMap::new(),
            nodes: Vec::new(),
        };
        for &(from, to, _) in &road_arcs {
            let points = vertices_on_segment(&vertices, from, to);
            for pair in points.windows(2) {
                let length = edge_length(pair[0], pair[1]);
                if length > 0 {
                    walking.insert_arc(pair[0], pair[1], length, false);
                }
            }
        }
        for path in paths {
            let points = vertices_on_segment(&vertices, path.start, path.end);
            let shortcut = path.kind == PathKind::Shortcut;
            for pair in points.windows(2) {
                let length = edge_length(pair[0], pair[1]);
                if length > 0 {
                    walking.insert_arc(pair[0], pair[1], length, shortcut);
                    walking.insert_arc(pair[1], pair[0], length, shortcut);
                }
            }
        }
        walking.nodes = vertices.into_iter().collect();
        walking
    }

    fn insert_arc(&mut self, from: RoadNode, to: RoadNode, length: u32, shortcut: bool) {
        if from == to || length == 0 {
            return;
        }
        let neighbors = self.adjacency.entry(from).or_default();
        match neighbors.binary_search_by_key(&to, |&(node, _, _)| node) {
            Ok(index) => {
                let stored = &mut neighbors[index];
                if length < stored.1 {
                    *stored = (to, length, shortcut);
                } else if length == stored.1 {
                    // Prefer a road or footpath over a shortcut when both
                    // connect the same pair with equal length.
                    stored.2 = stored.2 && shortcut;
                }
            }
            Err(index) => neighbors.insert(index, (to, length, shortcut)),
        }
    }

    fn nearest_node(&self, point: [f32; 2]) -> Option<(RoadNode, f32)> {
        if !point.iter().all(|value| value.is_finite()) {
            return None;
        }
        let mut best: Option<(RoadNode, f32)> = None;
        for &node in &self.nodes {
            let distance = node_distance(node, point);
            if is_closer(node, distance, best) {
                best = Some((node, distance));
            }
        }
        best
    }

    /// Shortest network distance and whether at least one shortcut edge was
    /// used. Equal-distance routes prefer the route without a shortcut.
    fn shortest_route(&self, start: RoadNode, goal: RoadNode) -> Option<(u32, bool)> {
        if start == goal {
            return Some((0, false));
        }
        let mut distances: BTreeMap<RoadNode, [Option<u32>; 2]> = BTreeMap::new();
        distances.insert(start, [Some(0), None]);
        let mut heap: BinaryHeap<Reverse<(u32, bool, RoadNode)>> = BinaryHeap::new();
        heap.push(Reverse((0, false, start)));
        while let Some(Reverse((distance, used, node))) = heap.pop() {
            let current = distances
                .get(&node)
                .and_then(|slots| slots[usize::from(used)]);
            if current.is_none_or(|known| distance > known) {
                continue;
            }
            if node == goal {
                return Some((distance, used));
            }
            let Some(neighbors) = self.adjacency.get(&node) else {
                continue;
            };
            for &(next, weight, shortcut) in neighbors {
                let next_used = used || shortcut;
                let candidate = distance.saturating_add(weight);
                let slots = distances.entry(next).or_insert([None, None]);
                let slot = &mut slots[usize::from(next_used)];
                if slot.is_none_or(|known| candidate < known) {
                    *slot = Some(candidate);
                    heap.push(Reverse((candidate, next_used, next)));
                }
            }
        }
        None
    }
}

fn report_with_paths(
    graph: &RoadGraph,
    paths: &[&PathSegment],
    flows: &[PedestrianFlow],
) -> PedestrianReport {
    let requested = requested_trips(flows);
    let walking = WalkGraph::build(graph, paths);
    let mut walk_m = 0.0_f64;
    let mut routed = 0_u64;
    let mut shortcut_trips = 0_u64;

    for flow in flows {
        if flow.trips == 0 {
            continue;
        }
        if !flow
            .origin
            .iter()
            .chain(flow.destination.iter())
            .all(|value| value.is_finite())
        {
            continue;
        }
        let dx = flow.destination[0] - flow.origin[0];
        let dz = flow.destination[1] - flow.origin[1];
        let (route_m, used_shortcut) = if dx * dx + dz * dz <= 0.000_1 {
            (0.0_f32, false)
        } else {
            let Some((start, start_access)) = walking.nearest_node(flow.origin) else {
                continue;
            };
            let Some((goal, goal_access)) = walking.nearest_node(flow.destination) else {
                continue;
            };
            let Some((path_m, used_shortcut)) = walking.shortest_route(start, goal) else {
                continue;
            };
            let route_m = start_access + path_m as f32 + goal_access;
            if !route_m.is_finite() || route_m < 0.0 {
                continue;
            }
            (route_m, used_shortcut)
        };
        let trips = u64::from(flow.trips);
        walk_m += f64::from(route_m) * trips as f64;
        routed = routed.saturating_add(trips);
        if used_shortcut {
            shortcut_trips = shortcut_trips.saturating_add(trips);
        }
    }

    let shortcut_share = if routed == 0 {
        0.0
    } else {
        (shortcut_trips as f64 / routed as f64).clamp(0.0, 1.0)
    };
    PedestrianReport {
        walk_m,
        walk_s: walk_time_seconds(walk_m),
        trips: routed,
        shortcut_share,
        coverage: coverage_of(requested, routed),
    }
}

fn validate_record(path: &PathSegment, next_id: u64) -> Result<(), PedestrianError> {
    if path.id == 0 || path.id > MAX_PATH_ID || path.id >= next_id {
        return Err(PedestrianError::InvalidRecord {
            id: path.id,
            reason: "id is outside the JSON-safe next_id range",
        });
    }
    let request = PathRequest {
        start: path.start,
        end: path.end,
        width_m: path.width_m,
        kind: path.kind,
    };
    validate_geometry(&request).map_err(|error| PedestrianError::InvalidRecord {
        id: path.id,
        reason: error.code(),
    })
}

fn validate_geometry(request: &PathRequest) -> Result<(), PedestrianError> {
    let limit = MAX_WORLD_COORD_M as u64;
    if request
        .start
        .iter()
        .chain(request.end.iter())
        .any(|value| u64::from(value.unsigned_abs()) > limit)
    {
        return Err(PedestrianError::CoordinateOutOfRange);
    }
    let dx = i64::from(request.end[0]) - i64::from(request.start[0]);
    let dz = i64::from(request.end[1]) - i64::from(request.start[1]);
    if (dx == 0) == (dz == 0) {
        return Err(if dx == 0 && dz == 0 {
            PedestrianError::ZeroLength
        } else {
            PedestrianError::NotAxisAligned
        });
    }
    let length = dx.abs() + dz.abs();
    if length > i64::from(MAX_PATH_LENGTH_M) {
        return Err(PedestrianError::TooLong { length });
    }
    if !(MIN_PATH_WIDTH_M..=MAX_PATH_WIDTH_M).contains(&request.width_m) {
        return Err(PedestrianError::InvalidWidth {
            width: request.width_m,
        });
    }
    Ok(())
}

fn validate_terrain(
    request: &PathRequest,
    height_at: impl Fn(i64, i64) -> u16,
) -> Result<(), PedestrianError> {
    let dx = (request.end[0] - request.start[0]).signum();
    let dz = (request.end[1] - request.start[1]).signum();
    let length =
        (request.end[0] - request.start[0]).abs() + (request.end[1] - request.start[1]).abs();
    let perpendicular = if dx != 0 { [0, 1] } else { [1, 0] };
    let half = i32::from(request.width_m) / 2;
    let mut min_height = u16::MAX;
    let mut max_height = 0;
    for step in 0..=length {
        for offset in [-half, 0, half] {
            let x = request.start[0] + dx * step + perpendicular[0] * offset;
            let z = request.start[1] + dz * step + perpendicular[1] * offset;
            let height = height_at(i64::from(x), i64::from(z));
            if height <= WATER_LEVEL_M {
                return Err(PedestrianError::Water { x, z });
            }
            min_height = min_height.min(height);
            max_height = max_height.max(height);
        }
    }
    let rise = max_height - min_height;
    if rise > MAX_PATH_SLOPE_M {
        return Err(PedestrianError::SlopeTooSteep { rise });
    }
    Ok(())
}

fn segment_intersection(
    a_start: RoadNode,
    a_end: RoadNode,
    b_start: RoadNode,
    b_end: RoadNode,
) -> Option<RoadNode> {
    let a_horizontal = a_start[1] == a_end[1] && a_start[0] != a_end[0];
    let a_vertical = a_start[0] == a_end[0] && a_start[1] != a_end[1];
    let b_horizontal = b_start[1] == b_end[1] && b_start[0] != b_end[0];
    let b_vertical = b_start[0] == b_end[0] && b_start[1] != b_end[1];
    if (a_horizontal == a_vertical) || (b_horizontal == b_vertical) {
        return None;
    }
    if a_horizontal == b_horizontal {
        return None;
    }
    let (horizontal_start, horizontal_end, vertical_start, vertical_end) = if a_horizontal {
        (a_start, a_end, b_start, b_end)
    } else {
        (b_start, b_end, a_start, a_end)
    };
    let z = horizontal_start[1];
    let x = vertical_start[0];
    let min_x = horizontal_start[0].min(horizontal_end[0]);
    let max_x = horizontal_start[0].max(horizontal_end[0]);
    let min_z = vertical_start[1].min(vertical_end[1]);
    let max_z = vertical_start[1].max(vertical_end[1]);
    (min_x <= x && x <= max_x && min_z <= z && z <= max_z).then_some([x, z])
}

fn point_on_segment(point: RoadNode, start: RoadNode, end: RoadNode) -> bool {
    if start[1] == end[1] && point[1] == start[1] {
        let min = start[0].min(end[0]);
        let max = start[0].max(end[0]);
        point[0] >= min && point[0] <= max
    } else if start[0] == end[0] && point[0] == start[0] {
        let min = start[1].min(end[1]);
        let max = start[1].max(end[1]);
        point[1] >= min && point[1] <= max
    } else {
        false
    }
}

fn segment_distance(from: RoadNode, to: RoadNode) -> i64 {
    (i64::from(to[0]) - i64::from(from[0])).abs() + (i64::from(to[1]) - i64::from(from[1])).abs()
}

fn vertices_on_segment(
    vertices: &BTreeSet<RoadNode>,
    start: RoadNode,
    end: RoadNode,
) -> Vec<RoadNode> {
    let mut points: Vec<RoadNode> = vertices
        .iter()
        .copied()
        .filter(|&point| point_on_segment(point, start, end))
        .collect();
    points.sort_unstable_by_key(|&point| (segment_distance(start, point), point));
    points
}

fn edge_length(a: RoadNode, b: RoadNode) -> u32 {
    u32::try_from(segment_distance(a, b)).unwrap_or(u32::MAX)
}

fn node_distance(node: RoadNode, point: [f32; 2]) -> f32 {
    let dx = node[0] as f32 - point[0];
    let dz = node[1] as f32 - point[1];
    (dx * dx + dz * dz).sqrt()
}

fn is_closer(node: RoadNode, distance: f32, best: Option<(RoadNode, f32)>) -> bool {
    best.is_none_or(|(best_node, best_distance)| {
        distance < best_distance || (distance == best_distance && node < best_node)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::road::RoadSegment;

    fn flat(_x: i64, _z: i64) -> u16 {
        40
    }

    fn any_public(_x: i32, _z: i32) -> bool {
        true
    }

    fn footpath(start: [i32; 2], end: [i32; 2]) -> PathRequest {
        PathRequest {
            start,
            end,
            width_m: 2,
            kind: PathKind::Footpath,
        }
    }

    fn shortcut(start: [i32; 2], end: [i32; 2]) -> PathRequest {
        PathRequest {
            start,
            end,
            width_m: 2,
            kind: PathKind::Shortcut,
        }
    }

    fn road(id: u64, start: [i32; 2], end: [i32; 2]) -> RoadSegment {
        RoadSegment {
            id,
            start,
            end,
            width_m: 8,
            one_way: false,
            tier: crate::RoadTier::Dirt,
        }
    }

    /// U-shaped road: 0,0 -> 0,20 -> 40,20 -> 40,0 (80 m between ends).
    fn u_road_graph() -> RoadGraph {
        RoadGraph::build(&[
            road(1, [0, 0], [0, 20]),
            road(2, [0, 20], [40, 20]),
            road(3, [40, 20], [40, 0]),
        ])
        .expect("road graph")
    }

    fn endpoints_public(x: i32, z: i32) -> bool {
        (x == 0 && z == 0) || (x == 40 && z == 0)
    }

    #[test]
    fn no_paths_leave_road_only_behavior_unchanged() {
        let graph = u_road_graph();
        let flows = [PedestrianFlow::new([0.0, 0.0], [40.0, 0.0], 3)];
        let store = PedestrianStore::new(2026);
        let report = store.report(&graph, &flows, any_public);
        let road = road_only_report(&graph, &flows);
        assert_eq!(report, road);
        assert!(store.is_neutral());
        assert_eq!(report.trips, 3);
        assert!((report.walk_m - 240.0).abs() < 1e-6);
        assert!((report.average_walk_m() - 80.0).abs() < 1e-6);
        assert!((report.walk_s - 240.0 / DEFAULT_WALK_SPEED_MPS).abs() < 1e-9);
        assert_eq!(report.shortcut_share, 0.0);
        assert_eq!(report.coverage, 1.0);
    }

    #[test]
    fn footpath_and_shortcut_shorten_walk_vs_road_only() {
        let graph = u_road_graph();
        let flows = [PedestrianFlow::new([0.0, 0.0], [40.0, 0.0], 2)];
        let baseline = road_only_report(&graph, &flows);
        assert!((baseline.walk_m - 160.0).abs() < 1e-6);

        let mut footpaths = PedestrianStore::new(2026);
        footpaths
            .add(&footpath([0, 0], [40, 0]), flat, any_public)
            .expect("footpath");
        let foot = footpaths.report(&graph, &flows, any_public);
        assert!(foot.walk_m < baseline.walk_m);
        assert!(foot.walk_s < baseline.walk_s);
        assert!((foot.walk_m - 80.0).abs() < 1e-6);
        assert_eq!(foot.shortcut_share, 0.0);
        assert_eq!(foot.trips, 2);
        assert_eq!(foot.coverage, 1.0);

        let mut shortcuts = PedestrianStore::new(2026);
        shortcuts
            .add(&shortcut([0, 0], [40, 0]), flat, endpoints_public)
            .expect("shortcut");
        let fast = shortcuts.report(&graph, &flows, endpoints_public);
        assert!(fast.walk_m < baseline.walk_m);
        assert!(fast.walk_s < baseline.walk_s);
        assert!((fast.walk_m - 80.0).abs() < 1e-6);
        assert_eq!(fast.shortcut_share, 1.0);
    }

    #[test]
    fn shortcuts_must_connect_public_cells() {
        let store = PedestrianStore::new(1);
        let only_start_public = |x: i32, z: i32| x == 0 && z == 0;
        let error = store
            .validate(&shortcut([0, 0], [40, 0]), flat, only_start_public)
            .expect_err("non-public end");
        assert_eq!(error.code(), "shortcut_not_public");

        // A loaded shortcut that bypassed add validation is ignored while
        // routing when its endpoints are not both public.
        let json = r#"{
            "format_version": 1,
            "seed": 1,
            "next_id": 2,
            "paths": [{
                "id": 1,
                "start": [0, 0],
                "end": [40, 0],
                "width_m": 2,
                "kind": "shortcut"
            }]
        }"#;
        let loaded = PedestrianStore::from_json(json).expect("geometry valid");
        let graph = u_road_graph();
        let flows = [PedestrianFlow::new([0.0, 0.0], [40.0, 0.0], 1)];
        assert_eq!(
            loaded.report(&graph, &flows, only_start_public),
            road_only_report(&graph, &flows)
        );
    }

    #[test]
    fn rejects_water_and_steep_terrain() {
        let store = PedestrianStore::new(1);
        let request = footpath([0, 0], [10, 0]);
        let wet = |x: i64, _z: i64| if x == 5 { 20 } else { 40 };
        assert_eq!(
            store
                .validate(&request, wet, any_public)
                .expect_err("water")
                .code(),
            "water"
        );
        let steep = |x: i64, _z: i64| if x >= 5 { 60 } else { 40 };
        assert_eq!(
            store
                .validate(&request, steep, any_public)
                .expect_err("slope")
                .code(),
            "slope_too_steep"
        );
        let wet_edge = |_x: i64, z: i64| if z == 1 { 20 } else { 40 };
        assert_eq!(
            store
                .validate(&request, wet_edge, any_public)
                .expect_err("width edge")
                .code(),
            "water"
        );
    }

    #[test]
    fn add_remove_validate_and_checksum() {
        let mut store = PedestrianStore::new(2026);
        let first = store
            .add(&footpath([0, 0], [10, 0]), flat, any_public)
            .expect("first");
        let second = store
            .add(&shortcut([20, 20], [20, 0]), flat, any_public)
            .expect("second");
        assert_eq!(first.id, 1);
        assert_eq!(second.id, 2);
        assert_eq!(first.length_m(), 10);
        assert_eq!(first.center(), [5.0, 0.0]);
        assert!(first.runs_along_x());
        assert!(!second.runs_along_x());
        assert!(second.is_shortcut());
        assert_eq!(store.paths.len(), 2);
        assert_eq!(store.next_id, 3);

        let duplicate = footpath([20, 0], [20, 20]);
        assert_eq!(
            store
                .validate(&duplicate, flat, any_public)
                .expect_err("duplicate")
                .code(),
            "duplicate"
        );
        let overlap = footpath([20, 10], [20, 30]);
        assert_eq!(
            store
                .validate(&overlap, flat, any_public)
                .expect_err("overlap")
                .code(),
            "overlap"
        );
        let diagonal = PathRequest {
            start: [0, 0],
            end: [1, 1],
            width_m: 2,
            kind: PathKind::Footpath,
        };
        assert_eq!(
            store
                .validate(&diagonal, flat, any_public)
                .expect_err("diagonal")
                .code(),
            "not_axis_aligned"
        );
        let zero = footpath([5, 5], [5, 5]);
        assert_eq!(
            store
                .validate(&zero, flat, any_public)
                .expect_err("zero")
                .code(),
            "zero_length"
        );
        let wide = PathRequest {
            start: [30, 0],
            end: [35, 0],
            width_m: MAX_PATH_WIDTH_M + 1,
            kind: PathKind::Footpath,
        };
        assert_eq!(
            store
                .validate(&wide, flat, any_public)
                .expect_err("width")
                .code(),
            "invalid_width"
        );

        let before = store.checksum();
        assert!(store.remove(first.id));
        assert_eq!(store.paths.len(), 1);
        assert_ne!(store.checksum(), before);
        assert!(!store.remove(99));

        store.clear();
        assert!(store.is_neutral());
        assert_eq!(store.next_id, 1);
        let empty = PedestrianStore::new(2026);
        assert_eq!(store, empty);
        assert_eq!(store.checksum(), empty.checksum());
    }

    #[test]
    fn thirty_days_are_deterministic() {
        let graph = u_road_graph();
        let mut store = PedestrianStore::new(2026);
        store
            .add(&footpath([0, 0], [40, 0]), flat, any_public)
            .expect("footpath");
        let flows = [
            PedestrianFlow::new([0.0, 0.0], [40.0, 0.0], 5),
            PedestrianFlow::new([0.0, 10.0], [40.0, 10.0], 2),
            PedestrianFlow::new([f32::NAN, 0.0], [40.0, 0.0], 1),
        ];

        let mut baseline: Option<PedestrianReport> = None;
        for _ in 0..30 {
            let report = store.report(&graph, &flows, any_public);
            if let Some(first) = baseline {
                assert_eq!(report, first);
                assert_eq!(report.checksum(), first.checksum());
            } else {
                baseline = Some(report);
            }
            // Round-trip the store every day; bytes and results stay stable.
            let json = store.to_json_pretty().expect("json");
            let restored = PedestrianStore::from_json(&json).expect("restore");
            assert_eq!(restored, store);
            assert_eq!(restored.report(&graph, &flows, any_public), report);
        }
        let report = baseline.expect("baseline");
        assert_eq!(report.trips, 7);
        assert!(report.coverage < 1.0, "unreachable flow lowers coverage");
        assert_eq!(report.shortcut_share, 0.0);
    }

    #[test]
    fn round_trip_and_seed_binding() {
        let mut store = PedestrianStore::new(2026);
        store
            .add(&footpath([0, 0], [10, 0]), flat, any_public)
            .expect("footpath");
        store
            .add(&shortcut([0, 20], [20, 20]), flat, any_public)
            .expect("shortcut");
        let json = store.to_json_pretty().expect("json");
        let decoded = PedestrianStore::from_json(&json).expect("decode");
        assert_eq!(decoded, store);
        assert_eq!(decoded.checksum(), store.checksum());

        let error = PedestrianStore::from_json_for_seed(&json, 2027).expect_err("seed");
        assert_eq!(error.code(), "seed_mismatch");
        assert_eq!(
            store.validate_seed(2027).expect_err("seed").code(),
            "seed_mismatch"
        );
        assert!(store.validate_seed(2026).is_ok());

        let mut duplicate = store.clone();
        duplicate.paths.push(duplicate.paths[0].clone());
        let duplicate_json = serde_json::to_string(&duplicate).expect("json");
        assert_eq!(
            PedestrianStore::from_json(&duplicate_json)
                .expect_err("duplicate")
                .code(),
            "duplicate_id"
        );
        let mut bad_next = store;
        bad_next.next_id = 1;
        let bad_json = serde_json::to_string(&bad_next).expect("json");
        assert_eq!(
            PedestrianStore::from_json(&bad_json)
                .expect_err("next")
                .code(),
            "invalid_next_id"
        );
    }

    #[test]
    fn empty_store_is_byte_neutral() {
        let store = PedestrianStore::new(7);
        let json = serde_json::to_string(&store).expect("json");
        assert_eq!(json, r#"{"format_version":1,"seed":7}"#);
        assert!(!json.contains("paths"));
        assert!(!json.contains("next_id"));

        let restored =
            PedestrianStore::from_json(r#"{"format_version":1,"seed":7}"#).expect("legacy parse");
        assert_eq!(restored, store);
        assert_eq!(restored.checksum(), store.checksum());

        let mut touched = store.clone();
        touched
            .add(&footpath([0, 0], [10, 0]), flat, any_public)
            .expect("footpath");
        touched.clear();
        assert_eq!(serde_json::to_string(&touched).expect("json"), json);
        assert_eq!(touched.checksum(), store.checksum());
    }
}
