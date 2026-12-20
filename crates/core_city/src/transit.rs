//! Bus transit lines and deterministic ridership.
//!
//! A transit line is a seed-bound list of stops on the 1 m road grid plus a
//! vehicle capacity, headway, and fare. Stops snap to road cells, and the
//! store is deliberately aggregate: it does not simulate individual buses or
//! passengers, only a deterministic share of commute trips that start and end
//! near a line's stops, capped by daily line capacity.
//!
//! The transit store is neutral when it has no lines: ridership is all zero
//! and an empty store serializes to a small, stable JSON document. Adding the
//! store to a world save therefore leaves a city without buses byte-identical.

use std::collections::HashSet;
use std::error::Error;
use std::fmt;

use serde::{Deserialize, Serialize};

use crate::placement::MAX_WORLD_COORD_M;
use crate::road::{RoadSegment, RoadStore};
use crate::traffic::CommuteFlow;

/// Current transit save format version.
pub const TRANSIT_FORMAT_VERSION: u16 = 1;

/// Maximum transit lines in one save.
pub const MAX_TRANSIT_LINES: usize = 10_000;

/// Maximum stops on one line.
pub const MAX_STOPS_PER_LINE: usize = 256;

/// Minimum stops on a line.
pub const MIN_STOPS_PER_LINE: usize = 2;

/// Largest per-vehicle capacity accepted from a save.
pub const MAX_TRANSIT_VEHICLE_CAPACITY: u32 = 1_000;

/// Longest custom line name accepted from a request or save, in characters.
pub const MAX_TRANSIT_LINE_NAME_CHARS: usize = 48;

/// Shortest accepted headway between buses.
pub const MIN_TRANSIT_HEADWAY_S: u32 = 30;

/// Longest accepted headway between buses.
pub const MAX_TRANSIT_HEADWAY_S: u32 = 86_400;

/// Largest fare accepted from a save, in treasury units per rider.
pub const MAX_TRANSIT_FARE: f64 = 1_000.0;

/// Maximum walking distance from a commute endpoint to a stop, in metres.
pub const STOP_WALK_RADIUS_M: f64 = 250.0;

/// Maximum distance from a requested stop position to a road cell, in metres.
pub const STOP_SNAP_RADIUS_M: f32 = 64.0;

/// Seconds in one service day used to derive trips per day from headway.
pub const TRANSIT_SECONDS_PER_DAY: u64 = 86_400;

/// Minutes in a full service day; service-window bounds are `0..=1440`.
pub const SERVICE_MINUTES_PER_DAY: u16 = 1_440;

/// Numerator of the deterministic commuter mode share.
pub const RIDERSHIP_SHARE_NUMERATOR: u64 = 1;

/// Denominator of the deterministic commuter mode share.
pub const RIDERSHIP_SHARE_DENOMINATOR: u64 = 4;

/// Largest id representable by the GDScript bridge.
pub const MAX_TRANSIT_LINE_ID: u64 = i64::MAX as u64;

/// Largest period accepted by [`TransitStore::advance`], in game days.
pub const MAX_TRANSIT_ADVANCE_DAYS: f64 = 1_000_000.0;

/// Default single-deck bus capacity.
pub const DEFAULT_BUS_CAPACITY: u32 = 40;

/// Default bus headway in seconds (10 minutes).
pub const DEFAULT_BUS_HEADWAY_S: u32 = 600;

/// Default bus fare.
pub const DEFAULT_BUS_FARE: f64 = 2.0;

fn default_next_id() -> u64 {
    1
}

fn is_one(value: &u64) -> bool {
    *value == 1
}

/// One bus stop snapped to a road-grid cell.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
pub struct TransitStop {
    /// Road-grid cell `[x, z]` in metres.
    pub cell: [i32; 2],
}

impl TransitStop {
    /// Create a stop from an already snapped road cell.
    #[must_use]
    pub const fn new(cell: [i32; 2]) -> Self {
        Self { cell }
    }

    /// Snap a horizontal position to the nearest 1 m road-grid cell.
    ///
    /// Returns `None` when a coordinate is non-finite or outside the world
    /// range.
    #[must_use]
    pub fn snapped(position: [f32; 2]) -> Option<Self> {
        if !position[0].is_finite() || !position[1].is_finite() {
            return None;
        }
        let limit = MAX_WORLD_COORD_M;
        if position[0].abs() > limit || position[1].abs() > limit {
            return None;
        }
        Some(Self {
            cell: [position[0].round() as i32, position[1].round() as i32],
        })
    }

    /// Stop centre in metres on the horizontal plane.
    #[must_use]
    pub fn position(self) -> [f32; 2] {
        [self.cell[0] as f32, self.cell[1] as f32]
    }
}

/// One bus line: ordered stops plus service parameters.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct TransitLine {
    /// Stable id within the world.
    pub id: u64,
    /// Optional custom line name; omitted while empty so unnamed saves stay
    /// byte-identical to the pre-name schema.
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub name: String,
    /// Stops snapped to road-grid cells.
    pub stops: Vec<TransitStop>,
    /// Passenger capacity of one vehicle.
    pub vehicle_capacity: u32,
    /// Headway between vehicles in seconds.
    pub headway_s: u32,
    /// Fare per rider in treasury units.
    pub fare: f64,
    /// Optional first service minute of day (`0..=1440`); paired with
    /// [`Self::service_end_min`] and omitted while full-day service.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub service_start_min: Option<u16>,
    /// Optional last service minute of day (`0..=1440`, greater than start).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub service_end_min: Option<u16>,
}

impl TransitLine {
    /// Validated operating window as `(start_min, end_min)`, if set.
    #[must_use]
    pub fn service_window(&self) -> Option<(u16, u16)> {
        match (self.service_start_min, self.service_end_min) {
            (Some(start), Some(end)) if start < end && end <= SERVICE_MINUTES_PER_DAY => {
                Some((start, end))
            }
            _ => None,
        }
    }

    /// Operating window length in seconds, or `None` for full-day service.
    #[must_use]
    pub fn service_window_s(&self) -> Option<u64> {
        self.service_window()
            .map(|(start, end)| u64::from(end - start) * 60)
    }

    /// Seconds per service day used to derive trips per day.
    #[must_use]
    pub fn service_seconds_per_day(&self) -> u64 {
        self.service_window_s().unwrap_or(TRANSIT_SECONDS_PER_DAY)
    }

    /// Service trips per day derived from the headway and optional window.
    #[must_use]
    pub fn trips_per_day(&self) -> u64 {
        (self.service_seconds_per_day() / u64::from(self.headway_s.max(1))).max(1)
    }

    /// Daily rider capacity (`vehicle_capacity * trips_per_day`).
    #[must_use]
    pub fn daily_capacity(&self) -> u64 {
        u64::from(self.vehicle_capacity).saturating_mul(self.trips_per_day())
    }

    /// Average wait for a rider arriving uniformly between vehicles.
    #[must_use]
    pub fn average_wait_s(&self) -> f64 {
        f64::from(self.headway_s) * 0.5
    }
}

/// Request to add a line; stop positions are snapped to road cells.
#[derive(Debug, Clone, PartialEq)]
pub struct TransitLineRequest {
    /// Requested stop positions `[x, z]` in metres.
    pub stops: Vec<[f32; 2]>,
    /// Passenger capacity of one vehicle.
    pub vehicle_capacity: u32,
    /// Headway between vehicles in seconds.
    pub headway_s: u32,
    /// Fare per rider in treasury units.
    pub fare: f64,
}

impl TransitLineRequest {
    /// Create a line request.
    #[must_use]
    pub fn new(stops: Vec<[f32; 2]>, vehicle_capacity: u32, headway_s: u32, fare: f64) -> Self {
        Self {
            stops,
            vehicle_capacity,
            headway_s,
            fare,
        }
    }
}

/// Aggregate ridership for one advance period.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct TransitReport {
    /// Number of lines in the store.
    pub lines: usize,
    /// Riders carried over the period.
    pub riders: u64,
    /// Total rider capacity over the period.
    pub capacity: u64,
    /// Fare revenue collected over the period.
    pub fare_revenue: f64,
    /// Rider-weighted average wait in seconds; zero with no riders.
    pub wait_s: f64,
    /// Share of commute trips whose origin and destination are near a line's
    /// stops, in `0.0..=1.0`.
    pub coverage_share: f64,
}

/// Transit validation and persistence errors.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TransitError {
    /// JSON could not be parsed.
    InvalidJson(String),
    /// The save format version is not supported.
    UnsupportedVersion {
        /// Found version.
        version: u16,
    },
    /// The store is full.
    TooManyLines,
    /// A line has too many stops.
    TooManyStops,
    /// A line has fewer than two stops.
    TooFewStops,
    /// A stop is duplicated within a line.
    DuplicateStop,
    /// Two lines share an id.
    DuplicateId {
        /// Duplicate id.
        id: u64,
    },
    /// `next_id` is zero, above the id cap, or not greater than every id.
    InvalidNextId {
        /// Found next id.
        next_id: u64,
        /// Largest stored id, or the id cap when `next_id` itself is invalid.
        max_id: u64,
    },
    /// Id space exhausted.
    IdExhausted,
    /// No line carries the requested id.
    UnknownId {
        /// Requested id.
        id: u64,
    },
    /// Vehicle capacity is outside the allowed range.
    InvalidCapacity {
        /// Requested capacity.
        capacity: u32,
    },
    /// Headway is outside the allowed range.
    InvalidHeadway {
        /// Requested headway.
        headway_s: u32,
    },
    /// Only one of the optional service-window bounds is set.
    IncompleteServiceWindow,
    /// Service window bounds are outside `0..=1440` or start is not before end.
    InvalidServiceWindow {
        /// Requested first service minute of day.
        start_min: u16,
        /// Requested last service minute of day.
        end_min: u16,
    },
    /// Fare is non-finite or outside the allowed range.
    InvalidFare,
    /// A line name is not stored trimmed or contains a control character.
    InvalidName,
    /// A line name is longer than the allowed limit.
    NameTooLong {
        /// Maximum accepted characters.
        limit: usize,
    },
    /// A stop cell is outside the world range.
    StopOutOfRange,
    /// A requested stop position could not be snapped to a road cell.
    StopNotOnRoad {
        /// Index of the stop in the request.
        index: usize,
    },
    /// The road network belongs to a different world seed.
    SeedMismatch {
        /// Seed of this transit store.
        expected: u64,
        /// Seed of the road network.
        found: u64,
    },
    /// A loaded line is inconsistent.
    InvalidRecord {
        /// Line id.
        id: u64,
        /// Short reason.
        reason: &'static str,
    },
}

impl TransitError {
    /// Stable machine-readable code.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            Self::InvalidJson(_) => "invalid_json",
            Self::UnsupportedVersion { .. } => "unsupported_version",
            Self::TooManyLines => "too_many_lines",
            Self::TooManyStops => "too_many_stops",
            Self::TooFewStops => "too_few_stops",
            Self::DuplicateStop => "duplicate_stop",
            Self::DuplicateId { .. } => "duplicate_id",
            Self::InvalidNextId { .. } => "invalid_next_id",
            Self::IdExhausted => "id_exhausted",
            Self::UnknownId { .. } => "unknown_id",
            Self::InvalidCapacity { .. } => "invalid_capacity",
            Self::InvalidHeadway { .. } => "invalid_headway",
            Self::IncompleteServiceWindow => "incomplete_service_window",
            Self::InvalidServiceWindow { .. } => "invalid_service_window",
            Self::InvalidFare => "invalid_fare",
            Self::InvalidName => "invalid_name",
            Self::NameTooLong { .. } => "name_too_long",
            Self::StopOutOfRange => "stop_out_of_range",
            Self::StopNotOnRoad { .. } => "stop_not_on_road",
            Self::SeedMismatch { .. } => "seed_mismatch",
            Self::InvalidRecord { .. } => "invalid_record",
        }
    }
}

impl fmt::Display for TransitError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidJson(error) => write!(formatter, "invalid transit JSON: {error}"),
            Self::UnsupportedVersion { version } => {
                write!(formatter, "unsupported transit format version {version}")
            }
            Self::TooManyLines => write!(formatter, "transit line limit is {MAX_TRANSIT_LINES}"),
            Self::TooManyStops => write!(formatter, "line stop limit is {MAX_STOPS_PER_LINE}"),
            Self::TooFewStops => write!(
                formatter,
                "a line needs at least {MIN_STOPS_PER_LINE} stops"
            ),
            Self::DuplicateStop => write!(formatter, "line contains a duplicate stop"),
            Self::DuplicateId { id } => write!(formatter, "duplicate transit line id {id}"),
            Self::InvalidNextId { next_id, max_id } => write!(
                formatter,
                "next transit line id {next_id} is not greater than {max_id}"
            ),
            Self::IdExhausted => write!(formatter, "transit line id space exhausted"),
            Self::UnknownId { id } => write!(formatter, "no transit line has id {id}"),
            Self::InvalidCapacity { capacity } => write!(
                formatter,
                "vehicle capacity {capacity} is outside 1..={MAX_TRANSIT_VEHICLE_CAPACITY}"
            ),
            Self::InvalidHeadway { headway_s } => write!(
                formatter,
                "headway {headway_s} s is outside {MIN_TRANSIT_HEADWAY_S}..={MAX_TRANSIT_HEADWAY_S} s"
            ),
            Self::IncompleteServiceWindow => write!(
                formatter,
                "service start and end minutes must be set together"
            ),
            Self::InvalidServiceWindow {
                start_min,
                end_min,
            } => write!(
                formatter,
                "service window {start_min}..{end_min} must satisfy start < end <= {SERVICE_MINUTES_PER_DAY} minutes"
            ),
            Self::InvalidFare => write!(
                formatter,
                "fare must be finite and within 0..={MAX_TRANSIT_FARE}"
            ),
            Self::InvalidName => write!(
                formatter,
                "line name must be trimmed and contain no control characters"
            ),
            Self::NameTooLong { limit } => {
                write!(formatter, "line name exceeds {limit} characters")
            }
            Self::StopOutOfRange => write!(formatter, "transit stop cell is out of world range"),
            Self::StopNotOnRoad { index } => {
                write!(formatter, "stop {index} is not within {STOP_SNAP_RADIUS_M} m of a road")
            }
            Self::SeedMismatch { expected, found } => write!(
                formatter,
                "road seed {found} does not match transit seed {expected}"
            ),
            Self::InvalidRecord { id, reason } => {
                write!(formatter, "transit line {id}: {reason}")
            }
        }
    }
}

impl Error for TransitError {}

/// Bus lines plus the seed and id counter for one world.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct TransitStore {
    /// Save format version.
    pub format_version: u16,
    /// World seed this store belongs to.
    pub seed: u64,
    /// Next unused line id. Omitted while one so an empty store stays minimal.
    #[serde(default = "default_next_id", skip_serializing_if = "is_one")]
    pub next_id: u64,
    /// Lines, in id order. Omitted while empty so neutral saves are compact.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub lines: Vec<TransitLine>,
}

impl TransitStore {
    /// Create an empty store bound to a world seed.
    #[must_use]
    pub fn new(seed: u64) -> Self {
        Self {
            format_version: TRANSIT_FORMAT_VERSION,
            seed,
            next_id: 1,
            lines: Vec::new(),
        }
    }

    /// Number of lines.
    #[must_use]
    pub fn line_count(&self) -> usize {
        self.lines.len()
    }

    /// Whether the store has no lines.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.lines.is_empty()
    }

    /// One line by id.
    #[must_use]
    pub fn line(&self, id: u64) -> Option<&TransitLine> {
        self.lines.iter().find(|line| line.id == id)
    }

    /// Add a line, snapping each requested stop to the nearest road cell.
    ///
    /// The road network must belong to the same world seed as this store.
    /// Each stop position must be within [`STOP_SNAP_RADIUS_M`] of a road
    /// centreline cell.
    pub fn add(
        &mut self,
        request: &TransitLineRequest,
        roads: &RoadStore,
    ) -> Result<TransitLine, TransitError> {
        self.add_with_schedule(request, roads, None, None)
    }

    /// Add a line with an optional service window.
    ///
    /// Both window bounds must be set together or both omitted; validation is
    /// identical to [`Self::add`] plus [`validate_service_window`].
    pub fn add_with_schedule(
        &mut self,
        request: &TransitLineRequest,
        roads: &RoadStore,
        service_start_min: Option<u16>,
        service_end_min: Option<u16>,
    ) -> Result<TransitLine, TransitError> {
        if roads.seed != self.seed {
            return Err(TransitError::SeedMismatch {
                expected: self.seed,
                found: roads.seed,
            });
        }
        let mut stops = Vec::with_capacity(request.stops.len());
        for (index, position) in request.stops.iter().enumerate() {
            let stop =
                snap_to_road(*position, roads).ok_or(TransitError::StopNotOnRoad { index })?;
            stops.push(stop);
        }
        self.add_stops_with_schedule(
            stops,
            request.vehicle_capacity,
            request.headway_s,
            request.fare,
            service_start_min,
            service_end_min,
        )
    }

    /// Add a line from stop cells that are already on the road grid.
    ///
    /// This is the path for saves, tests, and callers that already hold
    /// snapped cells. It validates stops, capacity, headway, fare, and limits
    /// before assigning the next id.
    pub fn add_stops(
        &mut self,
        stops: Vec<TransitStop>,
        vehicle_capacity: u32,
        headway_s: u32,
        fare: f64,
    ) -> Result<TransitLine, TransitError> {
        self.add_stops_with_schedule(stops, vehicle_capacity, headway_s, fare, None, None)
    }

    /// Add a line from snapped stop cells with an optional service window.
    ///
    /// Every field is validated before the next id is consumed; refusals leave
    /// the store unchanged.
    pub fn add_stops_with_schedule(
        &mut self,
        stops: Vec<TransitStop>,
        vehicle_capacity: u32,
        headway_s: u32,
        fare: f64,
        service_start_min: Option<u16>,
        service_end_min: Option<u16>,
    ) -> Result<TransitLine, TransitError> {
        if self.lines.len() >= MAX_TRANSIT_LINES {
            return Err(TransitError::TooManyLines);
        }
        let candidate = TransitLine {
            id: self.next_id,
            name: String::new(),
            stops,
            vehicle_capacity,
            headway_s,
            fare,
            service_start_min,
            service_end_min,
        };
        validate_line(&candidate)?;
        if candidate.id == 0 || candidate.id > MAX_TRANSIT_LINE_ID {
            return Err(TransitError::InvalidNextId {
                next_id: candidate.id,
                max_id: MAX_TRANSIT_LINE_ID,
            });
        }
        let next_id = candidate
            .id
            .checked_add(1)
            .filter(|next| *next <= MAX_TRANSIT_LINE_ID)
            .ok_or(TransitError::IdExhausted)?;
        self.next_id = next_id;
        self.lines.push(candidate.clone());
        Ok(candidate)
    }

    /// Remove one line by id.
    pub fn remove(&mut self, id: u64) -> bool {
        let before = self.lines.len();
        self.lines.retain(|line| line.id != id);
        self.lines.len() != before
    }

    /// Rename one line by id. The name is trimmed and bounded; an empty name
    /// clears the custom label. Unknown ids and invalid names leave the store
    /// unchanged.
    pub fn rename(&mut self, id: u64, name: &str) -> Result<TransitLine, TransitError> {
        let name = sanitize_line_name(name)?;
        self.modify_line(id, |line| {
            line.name = name;
            Ok(())
        })
    }

    /// Replace one line's name and service parameters atomically.
    ///
    /// Every field is validated before the line is committed; a refusal leaves
    /// the stored line and checksum unchanged.
    pub fn update_line(
        &mut self,
        id: u64,
        name: &str,
        vehicle_capacity: u32,
        headway_s: u32,
        fare: f64,
    ) -> Result<TransitLine, TransitError> {
        let name = sanitize_line_name(name)?;
        self.modify_line(id, |line| {
            line.name = name;
            line.vehicle_capacity = vehicle_capacity;
            line.headway_s = headway_s;
            line.fare = fare;
            Ok(())
        })
    }

    /// Replace one line's name, service parameters, and optional service
    /// window atomically.
    ///
    /// Passing `(None, None)` clears the window back to full-day service; only
    /// one bound set is rejected with [`TransitError::IncompleteServiceWindow`].
    #[allow(clippy::too_many_arguments)]
    pub fn update_line_with_schedule(
        &mut self,
        id: u64,
        name: &str,
        vehicle_capacity: u32,
        headway_s: u32,
        fare: f64,
        service_start_min: Option<u16>,
        service_end_min: Option<u16>,
    ) -> Result<TransitLine, TransitError> {
        let name = sanitize_line_name(name)?;
        self.modify_line(id, |line| {
            line.name = name;
            line.vehicle_capacity = vehicle_capacity;
            line.headway_s = headway_s;
            line.fare = fare;
            line.service_start_min = service_start_min;
            line.service_end_min = service_end_min;
            Ok(())
        })
    }

    /// Set or clear one line's optional service window atomically.
    pub fn set_service_window(
        &mut self,
        id: u64,
        service_start_min: Option<u16>,
        service_end_min: Option<u16>,
    ) -> Result<TransitLine, TransitError> {
        self.modify_line(id, |line| {
            line.service_start_min = service_start_min;
            line.service_end_min = service_end_min;
            Ok(())
        })
    }

    /// Set one line's vehicle capacity, rejecting out-of-range values without
    /// mutating the store.
    pub fn set_vehicle_capacity(
        &mut self,
        id: u64,
        vehicle_capacity: u32,
    ) -> Result<TransitLine, TransitError> {
        self.modify_line(id, |line| {
            line.vehicle_capacity = vehicle_capacity;
            Ok(())
        })
    }

    /// Set one line's headway in seconds, rejecting out-of-range values without
    /// mutating the store.
    pub fn set_headway_s(&mut self, id: u64, headway_s: u32) -> Result<TransitLine, TransitError> {
        self.modify_line(id, |line| {
            line.headway_s = headway_s;
            Ok(())
        })
    }

    /// Set one line's fare per rider, rejecting non-finite or out-of-range
    /// values without mutating the store.
    pub fn set_fare(&mut self, id: u64, fare: f64) -> Result<TransitLine, TransitError> {
        self.modify_line(id, |line| {
            line.fare = fare;
            Ok(())
        })
    }

    /// Remove every line and reset the id counter.
    pub fn clear(&mut self) {
        self.lines.clear();
        self.next_id = 1;
    }

    fn modify_line<F>(&mut self, id: u64, modify: F) -> Result<TransitLine, TransitError>
    where
        F: FnOnce(&mut TransitLine) -> Result<(), TransitError>,
    {
        let index = self
            .lines
            .iter()
            .position(|line| line.id == id)
            .ok_or(TransitError::UnknownId { id })?;
        let mut candidate = self.lines[index].clone();
        modify(&mut candidate)?;
        validate_line(&candidate)?;
        self.lines[index] = candidate.clone();
        Ok(candidate)
    }

    /// Serialize as pretty JSON.
    pub fn to_json_pretty(&self) -> Result<String, TransitError> {
        serde_json::to_string_pretty(self)
            .map_err(|error| TransitError::InvalidJson(error.to_string()))
    }

    /// Parse and validate a transit save.
    pub fn from_json(json: &str) -> Result<Self, TransitError> {
        let store: Self = serde_json::from_str(json)
            .map_err(|error| TransitError::InvalidJson(error.to_string()))?;
        store.validate()?;
        Ok(store)
    }

    /// Validate all ranges, ids, and line invariants.
    pub fn validate(&self) -> Result<(), TransitError> {
        if self.format_version != TRANSIT_FORMAT_VERSION {
            return Err(TransitError::UnsupportedVersion {
                version: self.format_version,
            });
        }
        if self.next_id == 0 || self.next_id > MAX_TRANSIT_LINE_ID {
            return Err(TransitError::InvalidNextId {
                next_id: self.next_id,
                max_id: MAX_TRANSIT_LINE_ID,
            });
        }
        if self.lines.len() > MAX_TRANSIT_LINES {
            return Err(TransitError::TooManyLines);
        }
        let mut ids = HashSet::with_capacity(self.lines.len());
        let mut max_id = 0;
        for line in &self.lines {
            if !ids.insert(line.id) {
                return Err(TransitError::DuplicateId { id: line.id });
            }
            max_id = max_id.max(line.id);
        }
        if self.next_id <= max_id {
            return Err(TransitError::InvalidNextId {
                next_id: self.next_id,
                max_id,
            });
        }
        for line in &self.lines {
            if line.id == 0 || line.id > MAX_TRANSIT_LINE_ID || line.id >= self.next_id {
                return Err(TransitError::InvalidRecord {
                    id: line.id,
                    reason: "id is outside the JSON-safe next_id range",
                });
            }
            validate_line(line)?;
        }
        Ok(())
    }

    /// FNV-1a checksum over the compact JSON.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let json = serde_json::to_vec(self).expect("transit store serialization cannot fail");
        let mut hash = 0xcbf2_9ce4_8422_2325_u64;
        for byte in json {
            hash ^= u64::from(byte);
            hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
        }
        hash
    }

    /// Compute deterministic ridership for `days` of commute flows.
    ///
    /// A commute flow is covered by a line when both its origin and
    /// destination lie within [`STOP_WALK_RADIUS_M`] of one of that line's
    /// stops. A fixed deterministic share ([`RIDERSHIP_SHARE_NUMERATOR`] /
    /// [`RIDERSHIP_SHARE_DENOMINATOR`]) of covered trips is assigned to the
    /// first covering line by id that still has daily capacity, capped at
    /// `vehicle_capacity * trips_per_day * days`. The neutral store (no lines)
    /// returns an all-zero report and does not mutate the store.
    #[must_use]
    pub fn advance(&self, days: f64, commute_flows: &[CommuteFlow]) -> TransitReport {
        if self.lines.is_empty() {
            return TransitReport::default();
        }
        let days = if days.is_finite() && days > 0.0 {
            days.min(MAX_TRANSIT_ADVANCE_DAYS)
        } else {
            0.0
        };

        let order = line_order(&self.lines);
        let mut remaining: Vec<u64> = self.lines.iter().map(TransitLine::daily_capacity).collect();
        let mut daily_riders = vec![0_u64; self.lines.len()];

        let total_trips: u64 = commute_flows.iter().map(|flow| u64::from(flow.trips)).sum();
        let mut covered_trips = 0_u64;

        for flow in commute_flows {
            if flow.trips == 0 {
                continue;
            }
            let eligible: Vec<usize> = order
                .iter()
                .copied()
                .filter(|&index| line_covers(&self.lines[index], flow))
                .collect();
            if eligible.is_empty() {
                continue;
            }
            covered_trips = covered_trips.saturating_add(u64::from(flow.trips));
            let mut demand = ridership_share(flow.trips);
            for index in eligible {
                if demand == 0 {
                    break;
                }
                let take = demand.min(remaining[index]);
                daily_riders[index] = daily_riders[index].saturating_add(take);
                remaining[index] -= take;
                demand -= take;
            }
        }

        let mut riders = 0_u64;
        let mut capacity = 0_u64;
        let mut fare_revenue = 0.0_f64;
        let mut wait_weighted = 0.0_f64;
        for (index, line) in self.lines.iter().enumerate() {
            capacity = capacity.saturating_add(scale_count(line.daily_capacity(), days));
            let line_riders = scale_count(daily_riders[index], days);
            riders = riders.saturating_add(line_riders);
            fare_revenue += line_riders as f64 * line.fare;
            wait_weighted += line_riders as f64 * line.average_wait_s();
        }
        let wait_s = if riders == 0 {
            0.0
        } else {
            wait_weighted / riders as f64
        };
        let coverage_share = if total_trips == 0 {
            0.0
        } else {
            (covered_trips as f64 / total_trips as f64).clamp(0.0, 1.0)
        };

        TransitReport {
            lines: self.lines.len(),
            riders,
            capacity,
            fare_revenue,
            wait_s,
            coverage_share,
        }
    }
}

fn line_order(lines: &[TransitLine]) -> Vec<usize> {
    let mut order: Vec<usize> = (0..lines.len()).collect();
    order.sort_by_key(|&index| lines[index].id);
    order
}

fn ridership_share(trips: u32) -> u64 {
    let trips = u64::from(trips);
    (trips
        .saturating_mul(RIDERSHIP_SHARE_NUMERATOR)
        .saturating_add(RIDERSHIP_SHARE_DENOMINATOR / 2))
        / RIDERSHIP_SHARE_DENOMINATOR
}

fn line_covers(line: &TransitLine, flow: &CommuteFlow) -> bool {
    if flow
        .from
        .iter()
        .chain(flow.to.iter())
        .any(|value| !value.is_finite())
    {
        return false;
    }
    let radius_sq = STOP_WALK_RADIUS_M * STOP_WALK_RADIUS_M;
    let near = |point: [f32; 2]| {
        line.stops.iter().any(|stop| {
            let stop = stop.position();
            let dx = f64::from(point[0]) - f64::from(stop[0]);
            let dz = f64::from(point[1]) - f64::from(stop[1]);
            dx * dx + dz * dz <= radius_sq
        })
    };
    near(flow.from) && near(flow.to)
}

fn scale_count(value: u64, days: f64) -> u64 {
    let scaled = value as f64 * days;
    if !scaled.is_finite() || scaled >= u64::MAX as f64 {
        u64::MAX
    } else {
        scaled.round() as u64
    }
}

/// Trim and validate a requested line name.
///
/// Leading/trailing whitespace is removed deterministically; control
/// characters and names longer than [`MAX_TRANSIT_LINE_NAME_CHARS`] are
/// rejected. An empty name is valid and means "use the default Line N label".
pub fn sanitize_line_name(name: &str) -> Result<String, TransitError> {
    let trimmed = name.trim();
    if trimmed.chars().any(char::is_control) {
        return Err(TransitError::InvalidName);
    }
    if trimmed.chars().count() > MAX_TRANSIT_LINE_NAME_CHARS {
        return Err(TransitError::NameTooLong {
            limit: MAX_TRANSIT_LINE_NAME_CHARS,
        });
    }
    Ok(trimmed.to_string())
}

fn validate_line_name(name: &str) -> Result<(), TransitError> {
    if name != name.trim() || name.chars().any(char::is_control) {
        return Err(TransitError::InvalidName);
    }
    if name.chars().count() > MAX_TRANSIT_LINE_NAME_CHARS {
        return Err(TransitError::NameTooLong {
            limit: MAX_TRANSIT_LINE_NAME_CHARS,
        });
    }
    Ok(())
}

/// Validate optional service-window bounds.
///
/// Both bounds must be absent (full-day service) or present together with
/// `start < end <= SERVICE_MINUTES_PER_DAY` (start in `0..=1439`, end in
/// `1..=1440`).
pub fn validate_service_window(
    service_start_min: Option<u16>,
    service_end_min: Option<u16>,
) -> Result<(), TransitError> {
    match (service_start_min, service_end_min) {
        (None, None) => Ok(()),
        (Some(_), None) | (None, Some(_)) => Err(TransitError::IncompleteServiceWindow),
        (Some(start_min), Some(end_min)) => {
            if start_min >= end_min || end_min > SERVICE_MINUTES_PER_DAY {
                Err(TransitError::InvalidServiceWindow { start_min, end_min })
            } else {
                Ok(())
            }
        }
    }
}

fn validate_line(line: &TransitLine) -> Result<(), TransitError> {
    validate_line_name(&line.name)?;
    validate_service_window(line.service_start_min, line.service_end_min)?;
    if line.stops.len() < MIN_STOPS_PER_LINE {
        return Err(TransitError::TooFewStops);
    }
    if line.stops.len() > MAX_STOPS_PER_LINE {
        return Err(TransitError::TooManyStops);
    }
    if !(1..=MAX_TRANSIT_VEHICLE_CAPACITY).contains(&line.vehicle_capacity) {
        return Err(TransitError::InvalidCapacity {
            capacity: line.vehicle_capacity,
        });
    }
    if !(MIN_TRANSIT_HEADWAY_S..=MAX_TRANSIT_HEADWAY_S).contains(&line.headway_s) {
        return Err(TransitError::InvalidHeadway {
            headway_s: line.headway_s,
        });
    }
    if !line.fare.is_finite() || !(0.0..=MAX_TRANSIT_FARE).contains(&line.fare) {
        return Err(TransitError::InvalidFare);
    }
    let mut seen = HashSet::with_capacity(line.stops.len());
    let limit = MAX_WORLD_COORD_M as i64;
    for stop in &line.stops {
        if stop
            .cell
            .iter()
            .any(|value| u64::from(value.unsigned_abs()) > limit as u64)
        {
            return Err(TransitError::StopOutOfRange);
        }
        if !seen.insert(stop.cell) {
            return Err(TransitError::DuplicateStop);
        }
    }
    Ok(())
}

/// Snap a horizontal position to the nearest road centreline cell.
///
/// Searches every road segment, skipping segments whose expanded bounding box
/// cannot contain a cell within [`STOP_SNAP_RADIUS_M`]. Ties break on the
/// lexicographically smaller cell so the result is deterministic.
#[must_use]
pub fn snap_to_road(position: [f32; 2], roads: &RoadStore) -> Option<TransitStop> {
    if !position[0].is_finite() || !position[1].is_finite() {
        return None;
    }
    let px = f64::from(position[0]);
    let pz = f64::from(position[1]);
    let radius = f64::from(STOP_SNAP_RADIUS_M);
    let radius_sq = radius * radius;
    let mut best: Option<(f64, [i32; 2])> = None;

    for road in &roads.roads {
        if !road_near_point(road, px, pz, radius) {
            continue;
        }
        for cell in road_cells(road) {
            let dx = px - f64::from(cell[0]);
            let dz = pz - f64::from(cell[1]);
            let distance_sq = dx * dx + dz * dz;
            if distance_sq > radius_sq {
                continue;
            }
            match best {
                Some((best_distance, best_cell))
                    if distance_sq > best_distance
                        || (distance_sq == best_distance && cell >= best_cell) => {}
                _ => best = Some((distance_sq, cell)),
            }
        }
    }
    best.map(|(_, cell)| TransitStop::new(cell))
}

fn road_near_point(road: &RoadSegment, px: f64, pz: f64, radius: f64) -> bool {
    let min_x = f64::from(road.start[0].min(road.end[0])) - radius;
    let max_x = f64::from(road.start[0].max(road.end[0])) + radius;
    let min_z = f64::from(road.start[1].min(road.end[1])) - radius;
    let max_z = f64::from(road.start[1].max(road.end[1])) + radius;
    px >= min_x && px <= max_x && pz >= min_z && pz <= max_z
}

fn road_cells(road: &RoadSegment) -> impl Iterator<Item = [i32; 2]> + '_ {
    let dx = (road.end[0] - road.start[0]).signum();
    let dz = (road.end[1] - road.start[1]).signum();
    let length = (road.end[0] - road.start[0]).abs() + (road.end[1] - road.start[1]).abs();
    (0..=length).map(move |step| [road.start[0] + dx * step, road.start[1] + dz * step])
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::road::{RoadRequest, RoadStore};

    const SEED: u64 = 0x5EED_0000_0000_00B5;

    fn flat(_x: i64, _z: i64) -> u16 {
        40
    }

    fn road_store(seed: u64, segments: &[([i32; 2], [i32; 2])]) -> RoadStore {
        let mut roads = RoadStore::new(seed);
        for &(start, end) in segments {
            roads
                .add(
                    &RoadRequest {
                        start,
                        end,
                        width_m: 8,
                        one_way: false,
                    },
                    flat,
                )
                .expect("road adds");
        }
        roads
    }

    fn line_store(
        seed: u64,
        stops: &[[i32; 2]],
        capacity: u32,
        headway_s: u32,
        fare: f64,
    ) -> TransitStore {
        let mut store = TransitStore::new(seed);
        store
            .add_stops(
                stops.iter().map(|&cell| TransitStop::new(cell)).collect(),
                capacity,
                headway_s,
                fare,
            )
            .expect("line adds");
        store
    }

    #[test]
    fn stops_snap_to_road_cells_and_bind_seed() {
        let roads = road_store(SEED, &[([0, 0], [50, 0])]);
        let mut store = TransitStore::new(SEED);
        let line = store
            .add(
                &TransitLineRequest::new(
                    vec![[10.4, 5.2], [40.2, -5.0]],
                    DEFAULT_BUS_CAPACITY,
                    DEFAULT_BUS_HEADWAY_S,
                    DEFAULT_BUS_FARE,
                ),
                &roads,
            )
            .expect("line adds");
        assert_eq!(
            line.stops.iter().map(|stop| stop.cell).collect::<Vec<_>>(),
            vec![[10, 0], [40, 0]]
        );
        assert_eq!(line.id, 1);
        assert_eq!(store.line_count(), 1);

        // A stop far from any road is rejected.
        let mut far = TransitStore::new(SEED);
        let error = far
            .add(
                &TransitLineRequest::new(
                    vec![[10.0, 500.0], [40.0, 500.0]],
                    DEFAULT_BUS_CAPACITY,
                    DEFAULT_BUS_HEADWAY_S,
                    DEFAULT_BUS_FARE,
                ),
                &roads,
            )
            .expect_err("far stop");
        assert_eq!(error, TransitError::StopNotOnRoad { index: 0 });

        // The store is seed-bound to the road network.
        let mut other = TransitStore::new(SEED.wrapping_add(1));
        let error = other
            .add(
                &TransitLineRequest::new(
                    vec![[10.0, 0.0], [40.0, 0.0]],
                    DEFAULT_BUS_CAPACITY,
                    DEFAULT_BUS_HEADWAY_S,
                    DEFAULT_BUS_FARE,
                ),
                &roads,
            )
            .expect_err("seed mismatch");
        assert_eq!(
            error,
            TransitError::SeedMismatch {
                expected: SEED.wrapping_add(1),
                found: SEED,
            }
        );
    }

    #[test]
    fn neutral_empty_store_has_zero_ridership_and_byte_identical_save() {
        let store = TransitStore::new(SEED);
        let flows = vec![CommuteFlow::new([0.0, 0.0], [100.0, 0.0], 1_000)];
        let before = store.to_json_pretty().expect("json");
        assert!(!before.contains("lines"));
        let report = store.advance(30.0, &flows);
        assert_eq!(report, TransitReport::default());
        assert_eq!(report.lines, 0);
        assert_eq!(report.riders, 0);
        assert_eq!(report.capacity, 0);
        assert_eq!(report.fare_revenue, 0.0);
        assert_eq!(report.wait_s, 0.0);
        assert_eq!(report.coverage_share, 0.0);
        let after = store.to_json_pretty().expect("json");
        assert_eq!(before, after);
        assert_eq!(TransitStore::from_json(&before).expect("decode"), store);
        store.validate().expect("empty store valid");
    }

    #[test]
    fn capacity_caps_riders() {
        let store = line_store(SEED, &[[0, 0], [100, 0]], 40, 600, 2.0);
        let line = &store.lines[0];
        assert_eq!(line.trips_per_day(), 144);
        assert_eq!(line.daily_capacity(), 40 * 144);
        let flows = vec![CommuteFlow::new([0.0, 0.0], [100.0, 0.0], 100_000)];
        let report = store.advance(1.0, &flows);
        assert_eq!(report.riders, 5_760);
        assert_eq!(report.capacity, 5_760);
        assert!(report.riders <= report.capacity);
        // Over 30 days the daily cap scales linearly.
        let month = store.advance(30.0, &flows);
        assert_eq!(month.riders, 5_760 * 30);
        assert_eq!(month.capacity, 5_760 * 30);
    }

    #[test]
    fn coverage_share_rises_with_more_stops() {
        let flows = vec![
            CommuteFlow::new([0.0, 0.0], [1_000.0, 0.0], 400),
            CommuteFlow::new([500.0, 0.0], [500.0, 0.0], 400),
        ];
        let sparse = line_store(SEED, &[[0, 0], [1_000, 0]], 200, 300, 1.0);
        let dense = line_store(SEED, &[[0, 0], [500, 0], [1_000, 0]], 200, 300, 1.0);
        let sparse_report = sparse.advance(1.0, &flows);
        let dense_report = dense.advance(1.0, &flows);
        assert!((sparse_report.coverage_share - 0.5).abs() < 1e-9);
        assert!((dense_report.coverage_share - 1.0).abs() < 1e-9);
        assert!(dense_report.coverage_share > sparse_report.coverage_share);
    }

    #[test]
    fn fare_revenue_is_riders_times_fare() {
        let store = line_store(SEED, &[[0, 0], [100, 0]], 200, 600, 1.5);
        let flows = vec![CommuteFlow::new([0.0, 0.0], [100.0, 0.0], 400)];
        let report = store.advance(1.0, &flows);
        assert_eq!(report.riders, 100);
        assert!((report.fare_revenue - 150.0).abs() < 1e-9);
        assert!((report.wait_s - 300.0).abs() < 1e-9);
        let month = store.advance(30.0, &flows);
        assert_eq!(month.riders, 3_000);
        assert!((month.fare_revenue - 4_500.0).abs() < 1e-9);
    }

    #[test]
    fn thirty_day_advance_is_deterministic() {
        let store = line_store(SEED, &[[0, 0], [100, 0], [200, 100]], 40, 600, 2.25);
        let flows = vec![
            CommuteFlow::new([0.0, 0.0], [100.0, 0.0], 500),
            CommuteFlow::new([100.0, 0.0], [200.0, 100.0], 300),
            CommuteFlow::new([900.0, 900.0], [1_000.0, 900.0], 100),
        ];
        let first = store.advance(30.0, &flows);
        let second = store.advance(30.0, &flows);
        assert_eq!(first, second);
        assert_eq!(first.riders, store.advance(1.0, &flows).riders * 30);
        assert!((first.coverage_share - 800.0 / 900.0).abs() < 1e-9);
    }

    #[test]
    fn validate_rejects_empty_lines_and_duplicate_stops() {
        let mut store = line_store(SEED, &[[0, 0], [100, 0]], 40, 600, 2.0);
        let mut empty = store.clone();
        empty.lines[0].stops.clear();
        assert_eq!(
            empty.validate().expect_err("empty"),
            TransitError::TooFewStops
        );

        let mut duplicate = store.clone();
        duplicate.lines[0].stops = vec![TransitStop::new([5, 5]), TransitStop::new([5, 5])];
        assert_eq!(
            duplicate.validate().expect_err("duplicate"),
            TransitError::DuplicateStop
        );

        let error = store
            .add_stops(
                vec![TransitStop::new([0, 0]), TransitStop::new([0, 0])],
                40,
                600,
                2.0,
            )
            .expect_err("duplicate stops rejected on add");
        assert_eq!(error, TransitError::DuplicateStop);
        assert_eq!(store.line_count(), 1);

        let error = store
            .add_stops(vec![TransitStop::new([0, 0])], 40, 600, 2.0)
            .expect_err("single stop rejected");
        assert_eq!(error, TransitError::TooFewStops);

        assert_eq!(
            store
                .add_stops(
                    vec![TransitStop::new([0, 0]), TransitStop::new([1, 0])],
                    0,
                    600,
                    2.0
                )
                .expect_err("capacity"),
            TransitError::InvalidCapacity { capacity: 0 }
        );
        assert_eq!(
            store
                .add_stops(
                    vec![TransitStop::new([0, 0]), TransitStop::new([1, 0])],
                    40,
                    1,
                    2.0
                )
                .expect_err("headway"),
            TransitError::InvalidHeadway { headway_s: 1 }
        );
        assert_eq!(
            store
                .add_stops(
                    vec![TransitStop::new([0, 0]), TransitStop::new([1, 0])],
                    40,
                    600,
                    f64::NAN
                )
                .expect_err("fare"),
            TransitError::InvalidFare
        );

        let mut removal = store.clone();
        assert!(removal.remove(1));
        assert!(!removal.remove(1));
        assert!(removal.is_empty());
    }

    #[test]
    fn unnamed_lines_keep_legacy_json_and_old_saves_load_unchanged() {
        let store = line_store(SEED, &[[0, 0], [100, 0]], 40, 600, 2.0);
        let json = store.to_json_pretty().expect("json");
        assert!(!json.contains("\"name\""));
        assert!(!json.contains("service_start_min"));
        assert!(!json.contains("service_end_min"));
        assert_eq!(TransitStore::from_json(&json).expect("decode"), store);
        let legacy = serde_json::json!({
            "format_version": 1,
            "seed": SEED,
            "next_id": 2,
            "lines": [{
                "id": 1,
                "stops": [{"cell": [0, 0]}, {"cell": [100, 0]}],
                "vehicle_capacity": 40,
                "headway_s": 600,
                "fare": 2.0
            }]
        });
        let legacy_text = serde_json::to_string_pretty(&legacy).expect("legacy");
        let decoded = TransitStore::from_json(&legacy_text).expect("legacy decode");
        assert_eq!(decoded, store);
        assert!(decoded.lines[0].name.is_empty());
        assert_eq!(decoded.lines[0].service_start_min, None);
        assert_eq!(decoded.lines[0].service_end_min, None);
        assert_eq!(decoded.to_json_pretty().expect("reencode"), json);
        assert_eq!(decoded.checksum(), store.checksum());
        let empty = TransitStore::new(SEED);
        assert_eq!(
            empty.to_json_pretty().expect("empty json"),
            format!("{{\n  \"format_version\": 1,\n  \"seed\": {SEED}\n}}")
        );
    }

    #[test]
    fn rename_trims_bounds_and_rejects_invalid_names_without_mutation() {
        let mut store = line_store(SEED, &[[0, 0], [100, 0]], 40, 600, 2.0);
        let before = store.clone();
        let before_json = store.to_json_pretty().expect("before json");
        let before_checksum = store.checksum();
        let renamed = store.rename(1, "  Riverside Express  ").expect("rename");
        assert_eq!(renamed.name, "Riverside Express");
        assert_eq!(store.lines[0].name, "Riverside Express");
        assert_ne!(store.checksum(), before_checksum);
        let named_json = store.to_json_pretty().expect("named json");
        assert!(named_json.contains("\"name\": \"Riverside Express\""));
        let decoded = TransitStore::from_json(&named_json).expect("named decode");
        assert_eq!(decoded, store);
        assert_eq!(decoded.checksum(), store.checksum());
        // Clearing the name returns to the legacy byte-identical encoding.
        let cleared = store.rename(1, "   ").expect("clear name");
        assert!(cleared.name.is_empty());
        assert_eq!(store.to_json_pretty().expect("cleared json"), before_json);
        assert_eq!(store.checksum(), before_checksum);

        let checksum = store.checksum();
        assert_eq!(
            store.rename(1, "bad\nname").expect_err("control character"),
            TransitError::InvalidName
        );
        assert_eq!(store.checksum(), checksum);
        let long = "x".repeat(MAX_TRANSIT_LINE_NAME_CHARS + 1);
        assert_eq!(
            store.rename(1, &long).expect_err("too long"),
            TransitError::NameTooLong {
                limit: MAX_TRANSIT_LINE_NAME_CHARS
            }
        );
        assert_eq!(store.checksum(), checksum);
        assert_eq!(
            store.rename(99, "Unknown").expect_err("unknown id"),
            TransitError::UnknownId { id: 99 }
        );
        assert_eq!(store.checksum(), checksum);

        // Loaded saves may not carry untrimmed or over-long names.
        let mut tampered = before.clone();
        tampered.lines[0].name = " padded ".to_string();
        assert_eq!(
            tampered.validate().expect_err("untrimmed"),
            TransitError::InvalidName
        );
        let mut too_long = before.clone();
        too_long.lines[0].name = long;
        assert_eq!(
            too_long.validate().expect_err("too long"),
            TransitError::NameTooLong {
                limit: MAX_TRANSIT_LINE_NAME_CHARS
            }
        );
    }

    #[test]
    fn update_and_service_setters_validate_atomically() {
        let mut store = line_store(SEED, &[[0, 0], [100, 0]], 40, 600, 2.0);
        let second = store
            .add_stops(
                vec![TransitStop::new([10, 20]), TransitStop::new([110, 20])],
                55,
                300,
                2.5,
            )
            .expect("second line");
        assert!(second.name.is_empty());
        let baseline = store.clone();

        let updated = store
            .update_line(1, "  Harbor Loop ", 80, 240, 3.25)
            .expect("update line");
        assert_eq!(updated.id, 1);
        assert_eq!(updated.name, "Harbor Loop");
        assert_eq!(updated.vehicle_capacity, 80);
        assert_eq!(updated.headway_s, 240);
        assert!((updated.fare - 3.25).abs() < 1e-12);
        // Stops and the other line are untouched.
        assert_eq!(store.lines[0].stops, baseline.lines[0].stops);
        assert_eq!(store.lines[1], baseline.lines[1]);

        let after_update = store.clone();
        let after_checksum = store.checksum();
        assert_eq!(
            store
                .update_line(1, "Valid", 0, 240, 1.0)
                .expect_err("capacity"),
            TransitError::InvalidCapacity { capacity: 0 }
        );
        assert_eq!(store, after_update);
        assert_eq!(store.checksum(), after_checksum);
        assert_eq!(
            store
                .update_line(1, "Valid", 80, MIN_TRANSIT_HEADWAY_S - 1, 1.0)
                .expect_err("headway"),
            TransitError::InvalidHeadway {
                headway_s: MIN_TRANSIT_HEADWAY_S - 1
            }
        );
        assert_eq!(store, after_update);
        assert_eq!(
            store
                .update_line(1, "Valid", 80, 240, f64::INFINITY)
                .expect_err("fare"),
            TransitError::InvalidFare
        );
        assert_eq!(store, after_update);
        assert_eq!(
            store
                .update_line(1, "a\u{7}b", 80, 240, 1.0)
                .expect_err("name"),
            TransitError::InvalidName
        );
        assert_eq!(store, after_update);
        assert_eq!(
            store
                .update_line(99, "Missing", 80, 240, 1.0)
                .expect_err("unknown"),
            TransitError::UnknownId { id: 99 }
        );
        assert_eq!(store, after_update);

        // Granular setters use the same bounds and rollback discipline.
        assert_eq!(
            store
                .set_vehicle_capacity(1, MAX_TRANSIT_VEHICLE_CAPACITY + 1)
                .expect_err("capacity high"),
            TransitError::InvalidCapacity {
                capacity: MAX_TRANSIT_VEHICLE_CAPACITY + 1
            }
        );
        assert_eq!(
            store
                .set_headway_s(1, MIN_TRANSIT_HEADWAY_S - 1)
                .expect_err("headway low"),
            TransitError::InvalidHeadway {
                headway_s: MIN_TRANSIT_HEADWAY_S - 1
            }
        );
        assert_eq!(
            store
                .set_fare(1, MAX_TRANSIT_FARE + 0.5)
                .expect_err("fare high"),
            TransitError::InvalidFare
        );
        assert_eq!(store, after_update);
        assert_eq!(
            store
                .set_vehicle_capacity(1, MAX_TRANSIT_VEHICLE_CAPACITY)
                .expect("capacity max")
                .vehicle_capacity,
            MAX_TRANSIT_VEHICLE_CAPACITY
        );
        assert_eq!(
            store
                .set_headway_s(1, MIN_TRANSIT_HEADWAY_S)
                .expect("headway min")
                .headway_s,
            MIN_TRANSIT_HEADWAY_S
        );
        assert!(
            (store.set_fare(1, MAX_TRANSIT_FARE).expect("fare max").fare - MAX_TRANSIT_FARE).abs()
                < 1e-12
        );

        // Updated service values drive the existing ridership math.
        let flows = vec![CommuteFlow::new([0.0, 0.0], [100.0, 0.0], 10_000)];
        let report = store.advance(1.0, &flows);
        let line = store.line(1).expect("line 1");
        assert_eq!(line.trips_per_day(), TRANSIT_SECONDS_PER_DAY / 30);
        assert!(report.riders <= report.capacity);
        assert!(report.fare_revenue > 0.0);
    }

    #[test]
    fn json_round_trip_keeps_lines_and_checksum() {
        let mut store = line_store(SEED, &[[0, 0], [100, 0]], 40, 600, 2.0);
        let second = store
            .add_stops(
                vec![TransitStop::new([10, 20]), TransitStop::new([110, 20])],
                55,
                300,
                2.5,
            )
            .expect("second line");
        assert_eq!(second.id, 2);
        let json = store.to_json_pretty().expect("json");
        let decoded = TransitStore::from_json(&json).expect("decode");
        assert_eq!(decoded, store);
        assert_eq!(decoded.checksum(), store.checksum());

        let mut tampered = store.clone();
        tampered.next_id = 2;
        assert_eq!(
            TransitStore::from_json(&tampered.to_json_pretty().expect("json"))
                .expect_err("next id below max"),
            TransitError::InvalidNextId {
                next_id: 2,
                max_id: 2,
            }
        );
    }
    #[test]
    fn service_window_scales_trips_capacity_and_ridership() {
        let stops = || vec![TransitStop::new([0, 0]), TransitStop::new([100, 0])];
        let mut store = TransitStore::new(SEED);
        let line = store
            .add_stops_with_schedule(stops(), 40, 600, 2.0, Some(300), Some(1_380))
            .expect("windowed line");
        assert_eq!(line.service_window(), Some((300, 1_380)));
        assert_eq!(line.service_window_s(), Some(64_800));
        assert_eq!(line.service_seconds_per_day(), 64_800);
        assert_eq!(line.trips_per_day(), 108);
        assert_eq!(line.daily_capacity(), 4_320);

        let flows = vec![CommuteFlow::new([0.0, 0.0], [100.0, 0.0], 100_000)];
        let day = store.advance(1.0, &flows);
        assert_eq!(day.riders, 4_320);
        assert_eq!(day.capacity, 4_320);
        assert!((day.fare_revenue - 8_640.0).abs() < 1e-9);
        assert!((day.wait_s - 300.0).abs() < 1e-9);
        assert_eq!(day, store.advance(1.0, &flows));
        let month = store.advance(30.0, &flows);
        assert_eq!(month.riders, 4_320 * 30);
        assert_eq!(month.capacity, 4_320 * 30);
        assert!((month.fare_revenue - 8_640.0 * 30.0).abs() < 1e-9);

        let full = line_store(SEED, &[[0, 0], [100, 0]], 40, 600, 2.0);
        assert_eq!(full.lines[0].trips_per_day(), 144);
        assert_eq!(full.lines[0].daily_capacity(), 5_760);
        assert_eq!(full.advance(1.0, &flows).riders, 5_760);

        // A window shorter than one headway still schedules one daily trip.
        let mut short = TransitStore::new(SEED);
        let short_line = short
            .add_stops_with_schedule(stops(), 40, 600, 2.0, Some(0), Some(5))
            .expect("short window");
        assert_eq!(short_line.service_window_s(), Some(300));
        assert_eq!(short_line.trips_per_day(), 1);
        assert_eq!(short_line.daily_capacity(), 40);
        assert_eq!(short.advance(1.0, &flows).riders, 40);

        // Explicit full-day bounds match legacy behavior and clear byte-identically.
        let mut boundary = TransitStore::new(SEED);
        let explicit = boundary
            .add_stops_with_schedule(stops(), 40, 600, 2.0, Some(0), Some(1_440))
            .expect("full-day window");
        assert_eq!(explicit.service_window(), Some((0, 1_440)));
        assert_eq!(explicit.service_window_s(), Some(86_400));
        assert_eq!(explicit.trips_per_day(), 144);
        let explicit_json = boundary.to_json_pretty().expect("json");
        assert!(explicit_json.contains("\"service_start_min\": 0"));
        assert!(explicit_json.contains("\"service_end_min\": 1440"));
        boundary
            .set_service_window(explicit.id, None, None)
            .expect("clear window");
        assert_eq!(
            boundary.to_json_pretty().expect("cleared json"),
            full.to_json_pretty().expect("legacy json")
        );
        assert_eq!(boundary.checksum(), full.checksum());
    }

    #[test]
    fn service_window_validation_is_atomic_and_save_checked() {
        let stops = || vec![TransitStop::new([0, 0]), TransitStop::new([100, 0])];
        for (start, end, expected) in [
            (Some(600), None, TransitError::IncompleteServiceWindow),
            (None, Some(600), TransitError::IncompleteServiceWindow),
            (
                Some(600),
                Some(600),
                TransitError::InvalidServiceWindow {
                    start_min: 600,
                    end_min: 600,
                },
            ),
            (
                Some(700),
                Some(600),
                TransitError::InvalidServiceWindow {
                    start_min: 700,
                    end_min: 600,
                },
            ),
            (
                Some(0),
                Some(1_441),
                TransitError::InvalidServiceWindow {
                    start_min: 0,
                    end_min: 1_441,
                },
            ),
            (
                Some(1_440),
                Some(1_440),
                TransitError::InvalidServiceWindow {
                    start_min: 1_440,
                    end_min: 1_440,
                },
            ),
        ] {
            let mut store = TransitStore::new(SEED);
            assert_eq!(
                store
                    .add_stops_with_schedule(stops(), 40, 600, 2.0, start, end)
                    .expect_err("invalid window"),
                expected
            );
            assert!(store.is_empty());
            assert_eq!(store.next_id, 1);
        }
        assert_eq!(
            validate_service_window(Some(1_440), Some(1_440)).expect_err("order"),
            TransitError::InvalidServiceWindow {
                start_min: 1_440,
                end_min: 1_440,
            }
        );

        let mut store = line_store(SEED, &[[0, 0], [100, 0]], 40, 600, 2.0);
        let unscheduled = store.clone();
        let before_checksum = store.checksum();
        assert_eq!(
            store
                .set_service_window(1, Some(600), None)
                .expect_err("incomplete"),
            TransitError::IncompleteServiceWindow
        );
        assert_eq!(
            store
                .set_service_window(1, Some(600), Some(600))
                .expect_err("order"),
            TransitError::InvalidServiceWindow {
                start_min: 600,
                end_min: 600,
            }
        );
        assert_eq!(
            store
                .update_line_with_schedule(1, "Bad", 40, 600, 2.0, Some(0), Some(1_441))
                .expect_err("range"),
            TransitError::InvalidServiceWindow {
                start_min: 0,
                end_min: 1_441,
            }
        );
        assert_eq!(store, unscheduled);
        assert_eq!(store.checksum(), before_checksum);

        let scheduled = store
            .update_line_with_schedule(1, "Early", 40, 600, 2.0, Some(360), Some(720))
            .expect("schedule");
        assert_eq!(scheduled.service_window(), Some((360, 720)));
        assert_ne!(store.checksum(), before_checksum);
        // Existing update_line keeps the stored window while changing other fields.
        let updated = store.update_line(1, "Early", 50, 300, 2.5).expect("update");
        assert_eq!(updated.service_window(), Some((360, 720)));
        assert_eq!(updated.vehicle_capacity, 50);
        assert_eq!(updated.headway_s, 300);
        assert!((updated.fare - 2.5).abs() < 1e-9);

        // Loaded saves reject incomplete, unordered, and out-of-range windows.
        let mut incomplete = store.clone();
        incomplete.lines[0].service_start_min = Some(600);
        incomplete.lines[0].service_end_min = None;
        assert_eq!(
            incomplete.validate().expect_err("incomplete save"),
            TransitError::IncompleteServiceWindow
        );
        let mut unordered = store.clone();
        unordered.lines[0].service_start_min = Some(600);
        unordered.lines[0].service_end_min = Some(360);
        assert_eq!(
            unordered.validate().expect_err("unordered save"),
            TransitError::InvalidServiceWindow {
                start_min: 600,
                end_min: 360,
            }
        );
        let mut out_of_range = store.clone();
        out_of_range.lines[0].service_start_min = Some(0);
        out_of_range.lines[0].service_end_min = Some(1_441);
        assert_eq!(
            out_of_range.validate().expect_err("out of range save"),
            TransitError::InvalidServiceWindow {
                start_min: 0,
                end_min: 1_441,
            }
        );

        // Clearing the window returns to the legacy JSON and checksum.
        let mut cleared_baseline = line_store(SEED, &[[0, 0], [100, 0]], 40, 600, 2.0);
        cleared_baseline
            .update_line(1, "Early", 50, 300, 2.5)
            .expect("baseline update");
        store.set_service_window(1, None, None).expect("clear");
        assert_eq!(
            store.to_json_pretty().expect("cleared json"),
            cleared_baseline.to_json_pretty().expect("legacy json")
        );
        assert_eq!(store.checksum(), cleared_baseline.checksum());
    }
}
