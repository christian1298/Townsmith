//! Axis-aligned road segments on the 1 m terrain grid.
//!
//! This is the first road slice: straight, horizontal or vertical segments
//! with a width and a shared store. Curves, lanes, intersections, sidewalks,
//! utilities, and traffic are later work. Terrain heights arrive through a
//! sampler so the core stays independent of `core_world`.

use std::collections::HashSet;
use std::error::Error;
use std::fmt;

use serde::{Deserialize, Serialize};

use crate::placement::{MAX_WORLD_COORD_M, WATER_LEVEL_M};

/// Current road save format.
pub const ROAD_FORMAT_VERSION: u16 = 1;

/// Longest single segment in metres.
pub const MAX_ROAD_LENGTH_M: i32 = 512;

/// Narrowest allowed road.
pub const MIN_ROAD_WIDTH_M: u8 = 2;

/// Widest allowed road.
pub const MAX_ROAD_WIDTH_M: u8 = 24;

/// Maximum rise/fall across a segment's sampled width.
pub const MAX_ROAD_SLOPE_M: u16 = 8;

/// Hard cap for one save.
pub const MAX_ROADS: usize = 200_000;

/// Construction cost of one metre of road, in treasury units.
///
/// The bridge charges this once per committed road segment and refunds the
/// recorded amount when the segment is removed. It is deliberately
/// deterministic and independent of width: the shipped placement path is a
/// fixed 8 m road, so a per-metre rate keeps the preview cost and the single
/// placement cost identical.
pub const ROAD_COST_PER_METRE: f64 = 250.0;

/// Cost of a road of `length_m` metres.
#[must_use]
pub fn road_cost(length_m: i64) -> f64 {
    if length_m <= 0 {
        0.0
    } else {
        length_m as f64 * ROAD_COST_PER_METRE
    }
}

/// Shape of the paid difference refunded when a segment is downgraded.
pub const TIER_DOWNGRADE_REFUND_SHARE: f64 = 0.5;

/// Road surface tier.
///
/// Dirt is the legacy default. A segment at `Dirt` omits the field from save
/// JSON, so pre-tier road stores stay byte-identical. The tier controls the
/// suggested carriageway shape, travel-time and capacity multipliers, and the
/// upgrade/downgrade cost delta.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum RoadTier {
    /// Unpaved dirt track: slowest, lowest capacity, cheapest.
    #[default]
    Dirt,
    /// Paved two-lane street: baseline speed and capacity.
    Paved,
    /// Multi-lane avenue: fastest, highest capacity, most expensive.
    Avenue,
}

impl RoadTier {
    /// Every tier in ascending order.
    pub const ALL: [Self; 3] = [Self::Dirt, Self::Paved, Self::Avenue];

    /// Lowercase save code.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Dirt => "dirt",
            Self::Paved => "paved",
            Self::Avenue => "avenue",
        }
    }

    /// Whether this is the legacy default tier.
    #[must_use]
    pub const fn is_default(self) -> bool {
        matches!(self, Self::Dirt)
    }

    /// Suggested carriageway width for new segments of this tier, in metres.
    #[must_use]
    pub const fn width_m(self) -> u8 {
        match self {
            Self::Dirt => 4,
            Self::Paved => 8,
            Self::Avenue => 16,
        }
    }

    /// Number of carriageway lanes for this tier.
    #[must_use]
    pub const fn lanes(self) -> u8 {
        match self {
            Self::Dirt => 1,
            Self::Paved => 2,
            Self::Avenue => 4,
        }
    }

    /// Relative speed against a paved street.
    ///
    /// Travel time is the reciprocal of this factor; see
    /// [`Self::travel_time_multiplier`].
    #[must_use]
    pub fn speed_multiplier(self) -> f32 {
        1.0 / self.travel_time_multiplier()
    }

    /// Multiplier applied to free-flow edge travel time.
    ///
    /// Dirt is 25% slower than paved and an avenue is 25% faster.
    #[must_use]
    pub const fn travel_time_multiplier(self) -> f32 {
        match self {
            Self::Dirt => 1.25,
            Self::Paved => 1.0,
            Self::Avenue => 0.75,
        }
    }

    /// Relative daily edge capacity against a dirt track.
    #[must_use]
    pub const fn capacity_multiplier(self) -> u64 {
        match self {
            Self::Dirt => 1,
            Self::Paved => 2,
            Self::Avenue => 4,
        }
    }

    /// Relative construction cost against a dirt track.
    #[must_use]
    pub const fn cost_multiplier(self) -> f64 {
        match self {
            Self::Dirt => 1.0,
            Self::Paved => 2.0,
            Self::Avenue => 4.0,
        }
    }
}

impl fmt::Display for RoadTier {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(self.as_str())
    }
}

fn is_default_tier(tier: &RoadTier) -> bool {
    tier.is_default()
}

/// Cost of a segment of `length_m` metres at `tier`.
#[must_use]
pub fn road_tier_cost(length_m: i64, tier: RoadTier) -> f64 {
    road_cost(length_m) * tier.cost_multiplier()
}

/// Treasury delta for changing a segment of `length_m` metres from `from` to
/// `to`.
///
/// Upgrades charge the full difference and return a positive delta. Downgrades
/// refund [`TIER_DOWNGRADE_REFUND_SHARE`] of the difference and return a
/// negative delta. A no-op change returns `0.0`.
#[must_use]
pub fn road_tier_change_delta(length_m: i64, from: RoadTier, to: RoadTier) -> f64 {
    if from == to {
        return 0.0;
    }
    let old_cost = road_tier_cost(length_m, from);
    let new_cost = road_tier_cost(length_m, to);
    if new_cost >= old_cost {
        new_cost - old_cost
    } else {
        -(old_cost - new_cost) * TIER_DOWNGRADE_REFUND_SHARE
    }
}

/// Summary of one surface-tier change.
#[derive(Debug, Clone, PartialEq)]
pub struct RoadTierChange {
    /// Segment after the change.
    pub road: RoadSegment,
    /// Treasury delta: positive charges the player, negative refunds.
    pub cost_delta: f64,
}

/// Largest id representable by the GDScript bridge.
pub const MAX_ROAD_ID: u64 = i64::MAX as u64;

/// One straight road segment on the 1 m grid.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RoadSegment {
    /// Stable id within the world.
    pub id: u64,
    /// Start centreline cell `[x, z]`.
    pub start: [i32; 2],
    /// End centreline cell `[x, z]`.
    pub end: [i32; 2],
    /// Road width in metres.
    pub width_m: u8,
    /// Whether traffic may only travel from `start` to `end`.
    ///
    /// Two-way segments omit the field from save JSON, so a network that has
    /// never used one-way roads stays byte-identical to the pre-direction
    /// format.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub one_way: bool,
    /// Surface tier.
    ///
    /// Dirt segments omit the field from save JSON, so pre-tier stores stay
    /// byte-identical.
    #[serde(default, skip_serializing_if = "is_default_tier")]
    pub tier: RoadTier,
}

impl RoadSegment {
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
}

/// A request to add one segment.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RoadRequest {
    /// Start centreline cell `[x, z]`.
    pub start: [i32; 2],
    /// End centreline cell `[x, z]`.
    pub end: [i32; 2],
    /// Road width in metres.
    pub width_m: u8,
    /// Whether the requested segment is one-way from `start` to `end`.
    pub one_way: bool,
}

/// Per-cell preview of a straight road run.
///
/// `cells` and `valid` are the same length: one entry for every centreline
/// cell from `start` through `end`, inclusive. `error` is the first blocking
/// code, so a preview can grey the whole run and still colour the exact cell
/// that made it invalid. Geometry errors return empty vectors.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RoadRunPreview {
    /// Centreline cells from start through end, inclusive.
    pub cells: Vec<[i32; 2]>,
    /// Whether each matching cell passes terrain, water, and slope checks.
    pub valid: Vec<bool>,
    /// First blocking error, or `None` when every cell is valid.
    pub error: Option<RoadError>,
}

impl RoadRunPreview {
    /// Whether the whole run is clear.
    #[must_use]
    pub fn is_valid(&self) -> bool {
        self.error.is_none() && self.valid.iter().all(|valid| *valid)
    }
}

/// Road validation and persistence errors.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RoadError {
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
    /// A sampled road cell is at or below water.
    Water {
        /// Cell X.
        x: i32,
        /// Cell Z.
        z: i32,
    },
    /// Terrain rise/fall across the road exceeds the limit.
    SlopeTooSteep {
        /// Sampled rise in metres.
        rise: u16,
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
    /// Two roads share an id.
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
    /// The direction change would contradict an overlapping one-way run.
    DirectionConflict {
        /// Segment id that was not changed.
        id: u64,
    },
    /// The segment is not one-way and has no travel direction to reverse.
    NotOneWay {
        /// Requested segment id.
        id: u64,
    },
}

impl RoadError {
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
            Self::TooMany => "too_many_roads",
            Self::InvalidJson(_) => "invalid_json",
            Self::UnsupportedVersion { .. } => "unsupported_version",
            Self::DuplicateId { .. } => "duplicate_id",
            Self::InvalidRecord { .. } => "invalid_record",
            Self::InvalidNextId { .. } => "invalid_next_id",
            Self::IdExhausted => "id_exhausted",
            Self::UnknownId { .. } => "unknown_id",
            Self::DirectionConflict { .. } => "direction_conflict",
            Self::NotOneWay { .. } => "not_one_way",
        }
    }
}

impl fmt::Display for RoadError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::ZeroLength => write!(formatter, "road has zero length"),
            Self::NotAxisAligned => {
                write!(formatter, "road must be horizontal or vertical")
            }
            Self::TooLong { length } => {
                write!(
                    formatter,
                    "road is {length} m; the limit is {MAX_ROAD_LENGTH_M} m"
                )
            }
            Self::Duplicate => write!(formatter, "road duplicates an existing segment"),
            Self::Overlap => write!(formatter, "road overlaps an existing segment"),
            Self::InvalidWidth { width } => write!(
                formatter,
                "road width {width} m is outside {MIN_ROAD_WIDTH_M}..={MAX_ROAD_WIDTH_M} m"
            ),
            Self::CoordinateOutOfRange => write!(formatter, "road coordinate is out of range"),
            Self::Water { x, z } => write!(formatter, "road crosses water at ({x}, {z})"),
            Self::SlopeTooSteep { rise } => write!(
                formatter,
                "road rise {rise} m exceeds the {MAX_ROAD_SLOPE_M} m limit"
            ),
            Self::TooMany => write!(formatter, "road limit is {MAX_ROADS}"),
            Self::InvalidJson(error) => write!(formatter, "invalid road JSON: {error}"),
            Self::UnsupportedVersion { version } => {
                write!(formatter, "unsupported road format version {version}")
            }
            Self::DuplicateId { id } => write!(formatter, "duplicate road id {id}"),
            Self::InvalidRecord { id, reason } => write!(formatter, "road {id}: {reason}"),
            Self::InvalidNextId { next_id, max_id } => write!(
                formatter,
                "next road id {next_id} is not greater than {max_id}"
            ),
            Self::IdExhausted => write!(formatter, "road id space exhausted"),
            Self::UnknownId { id } => write!(formatter, "no road has id {id}"),
            Self::DirectionConflict { id } => write!(
                formatter,
                "road {id} would contradict an overlapping one-way run"
            ),
            Self::NotOneWay { id } => {
                write!(formatter, "road {id} is two-way and has no direction")
            }
        }
    }
}

impl Error for RoadError {}

/// Roads plus the seed and id counter for one world.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RoadStore {
    /// Save format version.
    pub format_version: u16,
    /// World seed these roads belong to.
    pub seed: u64,
    /// Next unused id.
    pub next_id: u64,
    /// Segments, sorted by id.
    pub roads: Vec<RoadSegment>,
}

impl RoadStore {
    /// Create an empty network.
    #[must_use]
    pub const fn new(seed: u64) -> Self {
        Self {
            format_version: ROAD_FORMAT_VERSION,
            seed,
            next_id: 1,
            roads: Vec::new(),
        }
    }

    /// Validate a request against terrain without mutating the store.
    pub fn validate(
        &self,
        request: &RoadRequest,
        height_at: impl Fn(i64, i64) -> u16,
    ) -> Result<(), RoadError> {
        validate_geometry(request)?;
        if self.roads.len() >= MAX_ROADS {
            return Err(RoadError::TooMany);
        }
        if let Some(error) = self.conflict(request) {
            return Err(error);
        }
        validate_terrain(request, height_at)
    }

    /// Reject an exact duplicate or a collinear overlap of more than one cell.
    ///
    /// Roads that only share one endpoint cell (a T-junction) are allowed, as
    /// are crossings on different axes or perpendicular lines. This mirrors
    /// the server's `place_road` conflict rule so a single placement and a
    /// dragged run return the same code.
    #[must_use]
    pub fn conflict(&self, request: &RoadRequest) -> Option<RoadError> {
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
        for road in &self.roads {
            if road.runs_along_x() != along_x {
                continue;
            }
            let (road_perpendicular, road_min, road_max) = if along_x {
                (
                    i64::from(road.start[1]),
                    i64::from(road.start[0].min(road.end[0])),
                    i64::from(road.start[0].max(road.end[0])),
                )
            } else {
                (
                    i64::from(road.start[0]),
                    i64::from(road.start[1].min(road.end[1])),
                    i64::from(road.start[1].max(road.end[1])),
                )
            };
            if road_perpendicular != perpendicular {
                continue;
            }
            if road_min == min && road_max == max {
                return Some(RoadError::Duplicate);
            }
            if road_max.min(max) > road_min.max(min) {
                return Some(RoadError::Overlap);
            }
        }
        None
    }

    /// Per-cell preview for a drag run, without mutating the store.
    ///
    /// This runs the same geometry, capacity, conflict, water, and slope rules
    /// as [`Self::validate`] but records every centreline cell so a UI can
    /// colour the run. Geometry, capacity, and conflict errors return an
    /// overall error and no cells; a terrain error marks the offending cell
    /// and keeps the remaining cells' own sample results, while `error` still
    /// reports the first code.
    #[must_use]
    pub fn preview_run(
        &self,
        request: &RoadRequest,
        height_at: impl Fn(i64, i64) -> u16,
    ) -> RoadRunPreview {
        let mut preview = RoadRunPreview {
            cells: Vec::new(),
            valid: Vec::new(),
            error: None,
        };
        if let Err(error) = validate_geometry(request) {
            preview.error = Some(error);
            return preview;
        }
        if self.roads.len() >= MAX_ROADS {
            preview.error = Some(RoadError::TooMany);
            return preview;
        }
        if let Some(error) = self.conflict(request) {
            preview.error = Some(error);
            return preview;
        }

        let dx = (request.end[0] - request.start[0]).signum();
        let dz = (request.end[1] - request.start[1]).signum();
        let length =
            (request.end[0] - request.start[0]).abs() + (request.end[1] - request.start[1]).abs();
        let perpendicular = if dx != 0 { [0, 1] } else { [1, 0] };
        let half = i32::from(request.width_m) / 2;
        for step in 0..=length {
            let x = request.start[0] + dx * step;
            let z = request.start[1] + dz * step;
            preview.cells.push([x, z]);
            let mut cell_valid = true;
            let mut min_height = u16::MAX;
            let mut max_height = 0;
            for offset in [-half, 0, half] {
                let sx = x + perpendicular[0] * offset;
                let sz = z + perpendicular[1] * offset;
                let height = height_at(i64::from(sx), i64::from(sz));
                if height <= WATER_LEVEL_M {
                    cell_valid = false;
                    if preview.error.is_none() {
                        preview.error = Some(RoadError::Water { x: sx, z: sz });
                    }
                }
                min_height = min_height.min(height);
                max_height = max_height.max(height);
            }
            if max_height - min_height > MAX_ROAD_SLOPE_M {
                cell_valid = false;
                if preview.error.is_none() {
                    preview.error = Some(RoadError::SlopeTooSteep {
                        rise: max_height - min_height,
                    });
                }
            }
            preview.valid.push(cell_valid);
        }
        preview
    }

    /// Validate and append a segment.
    pub fn add(
        &mut self,
        request: &RoadRequest,
        height_at: impl Fn(i64, i64) -> u16,
    ) -> Result<RoadSegment, RoadError> {
        self.validate(request, height_at)?;
        let id = self.next_id;
        // Assignable ids are `1..i64::MAX`. The ceiling check consumes the
        // final slot: when `next_id == MAX_ROAD_ID` no id is pushed and
        // `IdExhausted` is reported, so `i64::MAX` itself is never assigned.
        self.next_id = id
            .checked_add(1)
            .filter(|next| *next <= MAX_ROAD_ID)
            .ok_or(RoadError::IdExhausted)?;
        let segment = RoadSegment {
            id,
            start: request.start,
            end: request.end,
            width_m: request.width_m,
            one_way: request.one_way,
            tier: RoadTier::Dirt,
        };
        self.roads.push(segment.clone());
        Ok(segment)
    }

    /// Change one segment's surface tier without changing its geometry.
    ///
    /// Upgrading charges the full cost difference; downgrading refunds
    /// [`TIER_DOWNGRADE_REFUND_SHARE`] of the difference. Re-setting the same
    /// tier is accepted as a zero-cost no-op.
    ///
    /// # Errors
    ///
    /// Returns [`RoadError::UnknownId`] when no segment carries `id`.
    pub fn set_tier(&mut self, id: u64, tier: RoadTier) -> Result<RoadTierChange, RoadError> {
        let index = self
            .roads
            .iter()
            .position(|road| road.id == id)
            .ok_or(RoadError::UnknownId { id })?;
        let previous = self.roads[index].tier;
        let cost_delta = road_tier_change_delta(self.roads[index].length_m(), previous, tier);
        self.roads[index].tier = tier;
        Ok(RoadTierChange {
            road: self.roads[index].clone(),
            cost_delta,
        })
    }

    /// Change one existing segment's width in metres without moving it.
    ///
    /// The id, endpoints, direction flag, surface tier, and all other fields
    /// are preserved. Re-setting the current width is accepted as a no-op that
    /// leaves the store bytes and checksum unchanged. Widths outside
    /// [`MIN_ROAD_WIDTH_M`]`..=`[`MAX_ROAD_WIDTH_M`] are rejected before the
    /// store is touched.
    ///
    /// # Errors
    ///
    /// Returns [`RoadError::InvalidWidth`] when `width_m` is outside
    /// `2..=24`, and [`RoadError::UnknownId`] when no segment carries `id`.
    pub fn set_width(&mut self, id: u64, width_m: u8) -> Result<RoadSegment, RoadError> {
        if !(MIN_ROAD_WIDTH_M..=MAX_ROAD_WIDTH_M).contains(&width_m) {
            return Err(RoadError::InvalidWidth { width: width_m });
        }
        let index = self
            .roads
            .iter()
            .position(|road| road.id == id)
            .ok_or(RoadError::UnknownId { id })?;
        self.roads[index].width_m = width_m;
        Ok(self.roads[index].clone())
    }

    /// Set or clear one segment's direction without changing its geometry.
    ///
    /// Clearing direction is always allowed. Enabling it fails with
    /// [`RoadError::DirectionConflict`] when a collinear segment overlaps this
    /// one and already runs one-way the other way: the two pieces would claim
    /// opposite directions for the same cells. Segments that merely touch at a
    /// shared endpoint (a junction or a split run) may differ freely.
    pub fn set_one_way(&mut self, id: u64, one_way: bool) -> Result<RoadSegment, RoadError> {
        let index = self
            .roads
            .iter()
            .position(|road| road.id == id)
            .ok_or(RoadError::UnknownId { id })?;
        if one_way && self.one_way_conflict(index, &self.roads[index]) {
            return Err(RoadError::DirectionConflict { id });
        }
        self.roads[index].one_way = one_way;
        Ok(self.roads[index].clone())
    }

    /// Reverse one committed one-way segment's travel direction in place.
    ///
    /// Swaps `start` and `end` while keeping the id, width, surface tier,
    /// geometry, and recorded build charge unchanged, so cached routes keyed
    /// by the id stay addressable while the stored checksum and directed road
    /// graph both change. Fails with [`RoadError::NotOneWay`] when the segment
    /// is two-way, and with [`RoadError::DirectionConflict`] when the reversed
    /// run would contradict an overlapping one-way segment.
    pub fn reverse_one_way(&mut self, id: u64) -> Result<RoadSegment, RoadError> {
        let index = self
            .roads
            .iter()
            .position(|road| road.id == id)
            .ok_or(RoadError::UnknownId { id })?;
        if !self.roads[index].one_way {
            return Err(RoadError::NotOneWay { id });
        }
        let mut reversed = self.roads[index].clone();
        std::mem::swap(&mut reversed.start, &mut reversed.end);
        if self.one_way_conflict(index, &reversed) {
            return Err(RoadError::DirectionConflict { id });
        }
        self.roads[index] = reversed;
        Ok(self.roads[index].clone())
    }

    /// Whether `candidate` for entry `index` overlaps a collinear one-way
    /// segment running the other way.
    fn one_way_conflict(&self, index: usize, candidate: &RoadSegment) -> bool {
        let along_x = candidate.runs_along_x();
        let (line, min, max) = segment_span(candidate);
        let direction = segment_direction(candidate);
        self.roads.iter().enumerate().any(|(other_index, other)| {
            if other_index == index || !other.one_way || other.runs_along_x() != along_x {
                return false;
            }
            let (other_line, other_min, other_max) = segment_span(other);
            if other_line != line || other_max.min(max) <= other_min.max(min) {
                return false;
            }
            segment_direction(other) != direction
        })
    }

    /// Remove one segment by id.
    pub fn remove(&mut self, id: u64) -> bool {
        let before = self.roads.len();
        self.roads.retain(|road| road.id != id);
        self.roads.len() != before
    }

    /// Remove every segment and reset the id counter.
    pub fn clear(&mut self) {
        self.roads.clear();
        self.next_id = 1;
    }

    /// Every road segment whose corridor is within `gap` metres of an
    /// axis-aligned rectangle.
    ///
    /// `bounds` is `[min_x, min_z, max_x, max_z]`. Each segment is expanded
    /// by half its width (rounded up for odd widths) and then by the gap; it
    /// is a conservative frontage check, not a driveway simulation. Segments
    /// stay in the store's id order, so callers get a deterministic list.
    pub fn frontage_roads<'a>(
        &'a self,
        bounds: [i32; 4],
        gap: i32,
    ) -> impl Iterator<Item = &'a RoadSegment> + 'a {
        self.roads
            .iter()
            .filter(move |road| road_has_frontage(road, bounds, gap))
    }

    /// Whether an axis-aligned lot rectangle is within `gap` metres of a road
    /// corridor.
    ///
    /// `bounds` is `[min_x, min_z, max_x, max_z]`. The test expands each
    /// segment by half its width and then by the gap; it is a conservative
    /// frontage check, not a driveway simulation.
    #[must_use]
    pub fn has_frontage(&self, bounds: [i32; 4], gap: i32) -> bool {
        self.frontage_roads(bounds, gap).next().is_some()
    }

    /// Serialize the network as pretty JSON.
    pub fn to_json_pretty(&self) -> Result<String, RoadError> {
        serde_json::to_string_pretty(self)
            .map_err(|error| RoadError::InvalidJson(error.to_string()))
    }

    /// Parse and validate a network.
    pub fn from_json(json: &str) -> Result<Self, RoadError> {
        let store: Self = serde_json::from_str(json)
            .map_err(|error| RoadError::InvalidJson(error.to_string()))?;
        store.validate_loaded()?;
        Ok(store)
    }

    /// Validate loaded records without a terrain sampler.
    pub fn validate_loaded(&self) -> Result<(), RoadError> {
        if self.format_version != ROAD_FORMAT_VERSION {
            return Err(RoadError::UnsupportedVersion {
                version: self.format_version,
            });
        }
        if self.next_id == 0 || self.next_id > MAX_ROAD_ID {
            return Err(RoadError::InvalidNextId {
                next_id: self.next_id,
                max_id: MAX_ROAD_ID,
            });
        }
        if self.roads.len() > MAX_ROADS {
            return Err(RoadError::TooMany);
        }
        let mut ids = HashSet::with_capacity(self.roads.len());
        let mut max_id = 0;
        for road in &self.roads {
            if !ids.insert(road.id) {
                return Err(RoadError::DuplicateId { id: road.id });
            }
            max_id = max_id.max(road.id);
        }
        if self.next_id <= max_id {
            return Err(RoadError::InvalidNextId {
                next_id: self.next_id,
                max_id,
            });
        }
        for road in &self.roads {
            validate_record(road, self.next_id)?;
        }
        Ok(())
    }

    /// Stable FNV-1a checksum over the canonical JSON.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let bytes = serde_json::to_vec(self).expect("road store serialization cannot fail");
        let mut hash = 0xcbf2_9ce4_8422_2325_u64;
        for byte in bytes {
            hash ^= u64::from(byte);
            hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
        }
        hash
    }
}

/// Whether one road corridor is within `gap` metres of `bounds`.
///
/// Shared by [`RoadStore::has_frontage`] and [`RoadStore::frontage_roads`] so
/// every consumer uses the same corridor widening and inclusive edge test.
fn road_has_frontage(road: &RoadSegment, bounds: [i32; 4], gap: i32) -> bool {
    let [min_x, min_z, max_x, max_z] = bounds;
    // Round odd widths up so the corridor covers the full road.
    let half = (i32::from(road.width_m) + 1) / 2;
    let (road_min_x, road_max_x, road_min_z, road_max_z) = if road.runs_along_x() {
        (
            road.start[0].min(road.end[0]),
            road.start[0].max(road.end[0]),
            road.start[1].min(road.end[1]) - half - gap,
            road.start[1].max(road.end[1]) + half + gap,
        )
    } else {
        (
            road.start[0].min(road.end[0]) - half - gap,
            road.start[0].max(road.end[0]) + half + gap,
            road.start[1].min(road.end[1]),
            road.start[1].max(road.end[1]),
        )
    };
    road_min_x <= max_x && road_max_x >= min_x && road_min_z <= max_z && road_max_z >= min_z
}

/// `(perpendicular line, min, max)` for an axis-aligned segment.
fn segment_span(road: &RoadSegment) -> (i64, i64, i64) {
    if road.runs_along_x() {
        (
            i64::from(road.start[1]),
            i64::from(road.start[0].min(road.end[0])),
            i64::from(road.start[0].max(road.end[0])),
        )
    } else {
        (
            i64::from(road.start[0]),
            i64::from(road.start[1].min(road.end[1])),
            i64::from(road.start[1].max(road.end[1])),
        )
    }
}

/// `+1` or `-1` along the segment's running axis, from `start` to `end`.
fn segment_direction(road: &RoadSegment) -> i64 {
    let axis = if road.runs_along_x() { 0 } else { 1 };
    i64::from((road.end[axis] - road.start[axis]).signum())
}

fn validate_record(road: &RoadSegment, next_id: u64) -> Result<(), RoadError> {
    if road.id == 0 || road.id > MAX_ROAD_ID || road.id >= next_id {
        return Err(RoadError::InvalidRecord {
            id: road.id,
            reason: "id is outside the JSON-safe next_id range",
        });
    }
    let request = RoadRequest {
        start: road.start,
        end: road.end,
        width_m: road.width_m,
        one_way: false,
    };
    validate_geometry(&request).map_err(|error| RoadError::InvalidRecord {
        id: road.id,
        reason: error.code(),
    })
}

fn validate_geometry(request: &RoadRequest) -> Result<(), RoadError> {
    let limit = MAX_WORLD_COORD_M as i64;
    if request
        .start
        .iter()
        .chain(request.end.iter())
        .any(|value| u64::from(value.unsigned_abs()) > limit as u64)
    {
        return Err(RoadError::CoordinateOutOfRange);
    }
    let dx = i64::from(request.end[0]) - i64::from(request.start[0]);
    let dz = i64::from(request.end[1]) - i64::from(request.start[1]);
    if (dx == 0) == (dz == 0) {
        return Err(if dx == 0 && dz == 0 {
            RoadError::ZeroLength
        } else {
            RoadError::NotAxisAligned
        });
    }
    let length = dx.abs() + dz.abs();
    if length > i64::from(MAX_ROAD_LENGTH_M) {
        return Err(RoadError::TooLong { length });
    }
    if !(MIN_ROAD_WIDTH_M..=MAX_ROAD_WIDTH_M).contains(&request.width_m) {
        return Err(RoadError::InvalidWidth {
            width: request.width_m,
        });
    }
    Ok(())
}

fn validate_terrain(
    request: &RoadRequest,
    height_at: impl Fn(i64, i64) -> u16,
) -> Result<(), RoadError> {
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
                return Err(RoadError::Water { x, z });
            }
            min_height = min_height.min(height);
            max_height = max_height.max(height);
        }
    }
    let rise = max_height - min_height;
    if rise > MAX_ROAD_SLOPE_M {
        return Err(RoadError::SlopeTooSteep { rise });
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn flat(_x: i64, _z: i64) -> u16 {
        40
    }

    fn request(axis_x: bool) -> RoadRequest {
        if axis_x {
            RoadRequest {
                start: [100, 100],
                end: [120, 100],
                width_m: 8,
                one_way: false,
            }
        } else {
            RoadRequest {
                start: [100, 100],
                end: [100, 120],
                width_m: 8,
                one_way: false,
            }
        }
    }

    #[test]
    fn adds_axis_aligned_roads_and_tracks_ids() {
        let mut store = RoadStore::new(2026);
        let first = store.add(&request(true), flat).expect("road");
        let second = store.add(&request(false), flat).expect("road");
        assert_eq!(first.id, 1);
        assert_eq!(second.id, 2);
        assert_eq!(first.length_m(), 20);
        assert_eq!(first.center(), [110.0, 100.0]);
        assert!(first.runs_along_x());
        assert!(!second.runs_along_x());
        assert_eq!(store.roads.len(), 2);
        assert_eq!(store.next_id, 3);
    }

    #[test]
    fn rejects_bad_geometry() {
        let store = RoadStore::new(1);
        let same = RoadRequest {
            start: [0, 0],
            end: [0, 0],
            width_m: 8,
            one_way: false,
        };
        assert_eq!(
            store.validate(&same, flat).expect_err("same").code(),
            "zero_length"
        );
        let diagonal = RoadRequest {
            start: [0, 0],
            end: [1, 1],
            width_m: 8,
            one_way: false,
        };
        assert_eq!(
            store
                .validate(&diagonal, flat)
                .expect_err("diagonal")
                .code(),
            "not_axis_aligned"
        );
        let wide = RoadRequest {
            start: [0, 0],
            end: [10, 0],
            width_m: 1,
            one_way: false,
        };
        assert_eq!(
            store.validate(&wide, flat).expect_err("width").code(),
            "invalid_width"
        );
        let long = RoadRequest {
            start: [0, 0],
            end: [MAX_ROAD_LENGTH_M + 1, 0],
            width_m: 8,
            one_way: false,
        };
        assert_eq!(
            store.validate(&long, flat).expect_err("long").code(),
            "too_long"
        );
    }

    #[test]
    fn rejects_water_and_steep_edges() {
        let store = RoadStore::new(1);
        let wet = |x: i64, _z: i64| if x == 105 { 20 } else { 40 };
        assert_eq!(
            store
                .validate(&request(true), wet)
                .expect_err("water")
                .code(),
            "water"
        );
        let steep = |x: i64, _z: i64| if x >= 110 { 60 } else { 40 };
        assert_eq!(
            store
                .validate(&request(true), steep)
                .expect_err("slope")
                .code(),
            "slope_too_steep"
        );
    }

    #[test]
    fn samples_the_width_edges_as_well_as_the_centreline() {
        let store = RoadStore::new(1);
        let x_road = request(true);
        let x_edge_water = |_x: i64, z: i64| if z == 104 { 20 } else { 40 };
        assert_eq!(
            store
                .validate(&x_road, x_edge_water)
                .expect_err("x edge")
                .code(),
            "water"
        );
        let z_road = request(false);
        let z_edge_water = |x: i64, _z: i64| if x == 104 { 20 } else { 40 };
        assert_eq!(
            store
                .validate(&z_road, z_edge_water)
                .expect_err("z edge")
                .code(),
            "water"
        );
    }

    #[test]
    fn rejects_extreme_coordinates_without_overflow() {
        let store = RoadStore::new(1);
        let extreme = RoadRequest {
            start: [i32::MIN, 0],
            end: [i32::MAX, 0],
            width_m: 8,
            one_way: false,
        };
        assert_eq!(
            store.validate(&extreme, flat).expect_err("extreme").code(),
            "coordinate_out_of_range"
        );
    }

    #[test]
    fn json_round_trip_and_checksum() {
        let mut store = RoadStore::new(2026);
        store.add(&request(true), flat).expect("road");
        let json = store.to_json_pretty().expect("json");
        let decoded = RoadStore::from_json(&json).expect("decode");
        assert_eq!(decoded, store);
        assert_eq!(decoded.checksum(), store.checksum());
    }

    #[test]
    fn load_rejects_duplicate_ids_and_bad_next_id() {
        let mut store = RoadStore::new(1);
        store.add(&request(true), flat).expect("road");
        let mut duplicate = store.clone();
        duplicate.roads.push(duplicate.roads[0].clone());
        assert_eq!(
            RoadStore::from_json(&duplicate.to_json_pretty().expect("json"))
                .expect_err("duplicate")
                .code(),
            "duplicate_id"
        );
        let mut bad_next = store;
        bad_next.next_id = 1;
        assert_eq!(
            RoadStore::from_json(&bad_next.to_json_pretty().expect("json"))
                .expect_err("next")
                .code(),
            "invalid_next_id"
        );
    }

    #[test]
    fn remove_and_clear_reset_ids() {
        let mut store = RoadStore::new(1);
        store.add(&request(true), flat).expect("first");
        store.add(&request(false), flat).expect("second");
        assert!(store.remove(1));
        assert_eq!(store.roads.len(), 1);
        assert!(!store.remove(99));
        store.clear();
        assert!(store.roads.is_empty());
        assert_eq!(store.next_id, 1);
    }
    #[test]
    fn rejects_duplicates_and_collinear_overlap_but_allows_t_junctions() {
        let mut store = RoadStore::new(1);
        store.add(&request(true), flat).expect("road");
        let duplicate = RoadRequest {
            start: [100, 100],
            end: [120, 100],
            width_m: 8,
            one_way: false,
        };
        assert_eq!(
            store
                .validate(&duplicate, flat)
                .expect_err("duplicate")
                .code(),
            "duplicate"
        );
        let overlap = RoadRequest {
            start: [110, 100],
            end: [130, 100],
            width_m: 8,
            one_way: false,
        };
        assert_eq!(
            store.validate(&overlap, flat).expect_err("overlap").code(),
            "overlap"
        );
        let tee = RoadRequest {
            start: [120, 100],
            end: [120, 120],
            width_m: 8,
            one_way: false,
        };
        assert!(store.validate(&tee, flat).is_ok());
        let crossing = RoadRequest {
            start: [110, 90],
            end: [110, 110],
            width_m: 8,
            one_way: false,
        };
        assert!(store.validate(&crossing, flat).is_ok());
    }

    #[test]
    fn preview_marks_each_cell_and_keeps_the_first_error() {
        let store = RoadStore::new(1);
        let wet = |x: i64, _z: i64| if x == 105 { 20 } else { 40 };
        let preview = store.preview_run(&request(true), wet);
        assert_eq!(preview.cells.len(), 21);
        assert_eq!(preview.valid.len(), preview.cells.len());
        assert!(!preview.is_valid());
        assert_eq!(preview.error.as_ref().map(RoadError::code), Some("water"));
        assert_eq!(preview.cells[5], [105, 100]);
        assert!(!preview.valid[5]);
        assert!(preview.valid[0]);
        let clear = store.preview_run(&request(true), flat);
        assert!(clear.is_valid());
        assert_eq!(clear.error, None);
        assert!(clear.valid.iter().all(|valid| *valid));
    }

    #[test]
    fn preview_marks_a_duplicate_run_invalid_without_cells() {
        let mut store = RoadStore::new(1);
        store.add(&request(true), flat).expect("road");
        let preview = store.preview_run(&request(true), flat);
        assert!(!preview.is_valid());
        assert_eq!(
            preview.error.as_ref().map(RoadError::code),
            Some("duplicate")
        );
        assert!(preview.cells.is_empty());
    }

    #[test]
    fn road_cost_is_per_metre() {
        assert_eq!(road_cost(0), 0.0);
        assert_eq!(road_cost(20), 20.0 * ROAD_COST_PER_METRE);
        assert_eq!(road_cost(-4), 0.0);
    }

    #[test]
    fn frontage_expands_the_road_corridor_and_gap() {
        let mut store = RoadStore::new(1);
        store
            .add(
                &RoadRequest {
                    start: [0, 0],
                    end: [20, 0],
                    width_m: 8,
                    one_way: false,
                },
                |_, _| 40,
            )
            .expect("road");
        assert!(store.has_frontage([18, -2, 30, 2], 2));
        assert!(!store.has_frontage([21, -2, 30, 2], 2));
        assert!(store.has_frontage([10, 6, 20, 16], 2));
        assert!(!store.has_frontage([10, 7, 20, 16], 2));
        assert!(!store.has_frontage([21, 6, 31, 16], 2));
        let frontage_ids: Vec<u64> = store
            .frontage_roads([18, -2, 30, 2], 2)
            .map(|road| road.id)
            .collect();
        assert_eq!(frontage_ids.len(), 1);
        assert!(store.frontage_roads([21, -2, 30, 2], 2).next().is_none());
        let mut odd = RoadStore::new(1);
        odd.add(
            &RoadRequest {
                start: [0, 0],
                end: [20, 0],
                width_m: 3,
                one_way: false,
            },
            |_, _| 40,
        )
        .expect("odd road");
        assert!(odd.has_frontage([4, 2, 14, 12], 0));
    }

    #[test]
    fn two_way_saves_omit_the_direction_field() {
        let mut store = RoadStore::new(2026);
        store.add(&request(true), flat).expect("road");
        let json = store.to_json_pretty().expect("json");
        assert!(
            !json.contains("one_way"),
            "two-way save must not grow: {json}"
        );
        assert_eq!(RoadStore::from_json(&json).expect("decode"), store);
    }

    #[test]
    fn one_way_persists_and_toggles() {
        let mut store = RoadStore::new(2026);
        let mut req = request(true);
        req.one_way = true;
        let road = store.add(&req, flat).expect("road");
        assert!(road.one_way);
        let json = store.to_json_pretty().expect("json");
        assert!(json.contains("\"one_way\": true"));
        let mut decoded = RoadStore::from_json(&json).expect("decode");
        assert!(decoded.roads[0].one_way);
        assert_eq!(decoded.checksum(), store.checksum());

        let cleared = decoded.set_one_way(road.id, false).expect("clear");
        assert!(!cleared.one_way);
        let back = decoded.set_one_way(road.id, true).expect("set");
        assert!(back.one_way);
        assert_eq!(back, road);
    }

    #[test]
    fn set_one_way_reports_unknown_ids_and_conflicting_runs() {
        let mut store = RoadStore::new(1);
        store.add(&request(true), flat).expect("road");
        assert_eq!(
            store.set_one_way(99, true).expect_err("unknown").code(),
            "unknown_id"
        );
        // Overlapping runs are normally rejected, so build the conflicting
        // state directly to pin the guard.
        let mut forward = store.roads[0].clone();
        forward.id = 2;
        forward.start = [105, 100];
        forward.end = [115, 100];
        forward.one_way = true;
        let mut reverse = forward.clone();
        reverse.id = 3;
        reverse.start = [115, 100];
        reverse.end = [105, 100];
        store.roads = vec![forward, reverse];
        store.next_id = 4;
        assert_eq!(
            store.set_one_way(3, true).expect_err("conflict").code(),
            "direction_conflict"
        );
        assert!(store.set_one_way(3, false).is_ok());
    }

    #[test]
    fn reverse_one_way_swaps_endpoints_and_keeps_checksum_stable() {
        let mut store = RoadStore::new(2026);
        let mut req = request(true);
        req.one_way = true;
        let road = store.add(&req, flat).expect("road");
        let directed_checksum = store.checksum();
        assert_eq!(store.set_one_way(road.id, true).expect("no-op"), road);
        assert_eq!(store.checksum(), directed_checksum);

        let reversed = store.reverse_one_way(road.id).expect("reverse");
        assert!(reversed.one_way);
        assert_eq!(reversed.id, road.id);
        assert_eq!(reversed.start, road.end);
        assert_eq!(reversed.end, road.start);
        assert_eq!(reversed.width_m, road.width_m);
        assert_eq!(reversed.tier, road.tier);
        assert_ne!(store.checksum(), directed_checksum);

        let restored = store.reverse_one_way(road.id).expect("reverse back");
        assert_eq!(restored, road);
        assert_eq!(store.checksum(), directed_checksum);

        let two_way = store.set_one_way(road.id, false).expect("clear");
        let cleared_checksum = store.checksum();
        assert!(!two_way.one_way);
        assert_eq!(
            store.reverse_one_way(road.id).expect_err("two-way").code(),
            "not_one_way"
        );
        assert_eq!(store.checksum(), cleared_checksum);
        assert_eq!(
            store.reverse_one_way(99).expect_err("unknown").code(),
            "unknown_id"
        );
    }

    #[test]
    fn reverse_one_way_rejects_an_overlapping_opposite_run() {
        let mut store = RoadStore::new(1);
        let mut first = store.add(&request(true), flat).expect("road");
        first.id = 2;
        first.start = [105, 100];
        first.end = [115, 100];
        first.one_way = true;
        let mut second = first.clone();
        second.id = 3;
        // Overlapping runs in the same stored direction would be rejected by
        // add(), so pin the conflict guard directly. Reversing either one
        // would claim the opposite direction over the shared cells.
        store.roads = vec![first, second];
        store.next_id = 4;
        let before = store.checksum();
        assert_eq!(
            store.reverse_one_way(2).expect_err("conflict").code(),
            "direction_conflict"
        );
        assert_eq!(
            store.reverse_one_way(3).expect_err("conflict").code(),
            "direction_conflict"
        );
        assert_eq!(store.checksum(), before);
        assert!(store.set_one_way(2, false).is_ok());
        assert_ne!(store.checksum(), before);
    }

    #[test]
    fn legacy_dirt_saves_omit_the_tier_field_and_stay_byte_identical() {
        let mut store = RoadStore::new(2026);
        store.add(&request(true), flat).expect("road");
        let json = store.to_json_pretty().expect("json");
        assert!(
            !json.contains("\"tier\""),
            "dirt save must not grow a tier field: {json}"
        );
        let expected = "{\n  \"format_version\": 1,\n  \"seed\": 2026,\n  \"next_id\": 2,\n  \"roads\": [\n    {\n      \"id\": 1,\n      \"start\": [\n        100,\n        100\n      ],\n      \"end\": [\n        120,\n        100\n      ],\n      \"width_m\": 8\n    }\n  ]\n}";
        assert_eq!(json, expected);
        let decoded = RoadStore::from_json(&json).expect("decode legacy");
        assert_eq!(decoded.roads[0].tier, RoadTier::Dirt);
        assert_eq!(decoded, store);
        assert_eq!(decoded.checksum(), store.checksum());
    }

    #[test]
    fn tier_persists_and_round_trips_on_a_segment() {
        let mut store = RoadStore::new(2026);
        store.add(&request(true), flat).expect("road");
        let change = store.set_tier(1, RoadTier::Paved).expect("paved");
        assert_eq!(change.road.tier, RoadTier::Paved);
        let change = store.set_tier(1, RoadTier::Avenue).expect("avenue");
        assert_eq!(change.road.tier, RoadTier::Avenue);

        let json = store.to_json_pretty().expect("json");
        assert!(json.contains("\"tier\": \"avenue\""), "{json}");
        let decoded = RoadStore::from_json(&json).expect("decode");
        assert_eq!(decoded, store);
        assert_eq!(decoded.roads[0].tier, RoadTier::Avenue);
        assert_eq!(decoded.checksum(), store.checksum());
        assert!(decoded.validate_loaded().is_ok());
    }

    #[test]
    fn tier_properties_order_consistently() {
        let [dirt, paved, avenue] = RoadTier::ALL;
        assert!(dirt.width_m() < paved.width_m());
        assert!(paved.width_m() < avenue.width_m());
        assert!(dirt.lanes() < paved.lanes());
        assert!(paved.lanes() < avenue.lanes());
        assert!(dirt.speed_multiplier() < paved.speed_multiplier());
        assert!(paved.speed_multiplier() < avenue.speed_multiplier());
        assert!(dirt.travel_time_multiplier() > paved.travel_time_multiplier());
        assert!(paved.travel_time_multiplier() > avenue.travel_time_multiplier());
        assert_eq!(dirt.travel_time_multiplier(), 1.25);
        assert_eq!(paved.travel_time_multiplier(), 1.0);
        assert_eq!(avenue.travel_time_multiplier(), 0.75);
        assert!(dirt.capacity_multiplier() < paved.capacity_multiplier());
        assert!(paved.capacity_multiplier() < avenue.capacity_multiplier());
        assert!(road_tier_cost(20, dirt) < road_tier_cost(20, paved));
        assert!(road_tier_cost(20, paved) < road_tier_cost(20, avenue));
        assert!(dirt.is_default());
        assert!(!paved.is_default());
        assert_eq!(dirt.as_str(), "dirt");
        assert_eq!(paved.as_str(), "paved");
        assert_eq!(avenue.as_str(), "avenue");
    }

    #[test]
    fn upgrade_costs_are_monotonic_and_downgrade_refunds_a_share() {
        let mut store = RoadStore::new(2026);
        store.add(&request(true), flat).expect("20 m road");
        let dirt_cost = road_tier_cost(20, RoadTier::Dirt);
        let paved_cost = road_tier_cost(20, RoadTier::Paved);
        let avenue_cost = road_tier_cost(20, RoadTier::Avenue);
        assert!(dirt_cost < paved_cost && paved_cost < avenue_cost);

        let to_paved = store.set_tier(1, RoadTier::Paved).expect("upgrade");
        assert!((to_paved.cost_delta - (paved_cost - dirt_cost)).abs() < 1e-9);
        assert!(to_paved.cost_delta > 0.0);
        let to_avenue = store.set_tier(1, RoadTier::Avenue).expect("upgrade");
        assert!((to_avenue.cost_delta - (avenue_cost - paved_cost)).abs() < 1e-9);
        assert!(to_avenue.cost_delta > to_paved.cost_delta);

        let same = store.set_tier(1, RoadTier::Avenue).expect("no-op");
        assert_eq!(same.cost_delta, 0.0);

        let to_paved_again = store.set_tier(1, RoadTier::Paved).expect("downgrade");
        let expected_refund = -(avenue_cost - paved_cost) * TIER_DOWNGRADE_REFUND_SHARE;
        assert!((to_paved_again.cost_delta - expected_refund).abs() < 1e-9);
        assert!(to_paved_again.cost_delta < 0.0);
        assert!(to_paved_again.cost_delta.abs() < to_avenue.cost_delta);

        let to_dirt = store.set_tier(1, RoadTier::Dirt).expect("downgrade");
        assert!((to_dirt.cost_delta + (paved_cost - dirt_cost) * 0.5).abs() < 1e-9);
        assert!(to_dirt.cost_delta < 0.0);
        assert_eq!(to_dirt.road.tier, RoadTier::Dirt);
    }

    #[test]
    fn set_tier_rejects_unknown_ids_and_load_rejects_invalid_tier_json() {
        let mut store = RoadStore::new(1);
        store.add(&request(true), flat).expect("road");
        assert_eq!(
            store
                .set_tier(99, RoadTier::Paved)
                .expect_err("unknown")
                .code(),
            "unknown_id"
        );

        let json = store.to_json_pretty().expect("json");
        let invalid = json.replace(
            "\"width_m\": 8",
            "\"width_m\": 8,\n      \"tier\": \"lava\"",
        );
        assert_eq!(
            RoadStore::from_json(&invalid)
                .expect_err("invalid tier")
                .code(),
            "invalid_json"
        );
    }

    #[test]
    fn set_width_preserves_other_fields_and_round_trips_save() {
        let mut store = RoadStore::new(2026);
        let mut first_request = request(true);
        first_request.one_way = true;
        let first = store.add(&first_request, flat).expect("first road");
        let second = store.add(&request(false), flat).expect("second road");
        store.set_tier(first.id, RoadTier::Paved).expect("paved");
        let original = store.roads[0].clone();
        assert_eq!(original.tier, RoadTier::Paved);
        assert!(original.one_way);
        let checksum_before = store.checksum();
        let default_json_before = store.to_json_pretty().expect("json");

        let resized = store.set_width(first.id, 12).expect("resize");
        assert_eq!(resized.id, first.id);
        assert_eq!(resized.start, first.start);
        assert_eq!(resized.end, first.end);
        assert_eq!(resized.width_m, 12);
        assert_eq!(resized.one_way, first.one_way);
        assert_eq!(resized.tier, original.tier);
        assert_eq!(store.roads[1], second, "other segments are untouched");
        assert_eq!(store.next_id, 3, "ids keep counting from the same place");
        assert_ne!(store.checksum(), checksum_before);

        // Repeating the same width is a byte- and checksum-stable no-op.
        let repeated_json = store.to_json_pretty().expect("json");
        let repeated_checksum = store.checksum();
        assert_eq!(store.set_width(first.id, 12).expect("repeat"), resized);
        assert_eq!(store.to_json_pretty().expect("json"), repeated_json);
        assert_eq!(store.checksum(), repeated_checksum);

        let json = store.to_json_pretty().expect("json");
        assert!(json.contains("\"width_m\": 12"), "{json}");
        assert_ne!(json, default_json_before);
        let mut decoded = RoadStore::from_json(&json).expect("decode");
        assert_eq!(decoded, store);
        assert_eq!(decoded.checksum(), store.checksum());
        assert_eq!(decoded.roads[0].width_m, 12);
        assert_eq!(decoded.roads[0].tier, RoadTier::Paved);
        assert!(decoded.roads[0].one_way);

        // Restoring the original width restores the original bytes/checksum.
        assert_eq!(decoded.set_width(first.id, 8).expect("restore"), original);
        assert_eq!(decoded.checksum(), checksum_before);
        assert_eq!(decoded.to_json_pretty().expect("json"), default_json_before);
    }

    #[test]
    fn set_width_rejects_invalid_width_and_unknown_id_without_mutation() {
        let mut store = RoadStore::new(1);
        store.add(&request(true), flat).expect("road");
        let before = store.clone();
        let checksum_before = store.checksum();

        for width in [0, 1, MAX_ROAD_WIDTH_M + 1, u8::MAX] {
            let error = store
                .set_width(1, width)
                .expect_err("out-of-range width must refuse");
            assert_eq!(error.code(), "invalid_width");
            assert_eq!(error, RoadError::InvalidWidth { width });
            assert_eq!(store, before);
            assert_eq!(store.checksum(), checksum_before);
        }
        let error = store.set_width(99, 8).expect_err("unknown id");
        assert_eq!(error.code(), "unknown_id");
        assert_eq!(error, RoadError::UnknownId { id: 99 });
        // Width validation runs before the id lookup, so an invalid width
        // reports invalid_width even for a missing segment.
        assert_eq!(
            store.set_width(99, 1).expect_err("bad width first"),
            RoadError::InvalidWidth { width: 1 }
        );
        assert_eq!(store, before);
        assert_eq!(store.checksum(), checksum_before);
    }
}
