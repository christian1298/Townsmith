//! Scheduled city events: festivals, markets, and fairs.
//!
//! The player schedules an event on a chosen XZ cell — a park, a plaza, or any
//! other open ground — for a future game day. Each kind fixes its duration,
//! cost, daily happiness boost, attendance rate, and cooldown. This module owns
//! the calendar and the event history only: the bridge quotes the cost, charges
//! the treasury, and applies [`EventTick::happiness_delta`] to the city ledger.
//! There is no UI, no world-save composition, and no bridge call here.
//!
//! # Calendar
//!
//! `day` is the current simulated day. [`EventStore::advance`] walks one day at
//! a time, so a result is independent of how many days a caller asks for in one
//! call. Attendance for a day is `population * kind rate`, varied by a
//! seed-and-day hash in `0.9..=1.1`; nothing reads the wall clock, a file, or
//! Godot state. Happiness accumulates in whole hundredths and is converted to
//! `f32` once, so the floating-point result is reproducible and round-trips
//! through the integer counter.
//!
//! # Saves
//!
//! An empty store serializes as just `format_version` and `seed`: `day`,
//! `next_id`, and `events` are skipped while they hold their empty values.
//! [`EventStore::is_empty`] lets a future outer save skip the layer entirely,
//! which is what keeps a save without scheduled events byte-identical.
//!
//! ```
//! use core_city::events::{EventKind, EventRequest, EventStore};
//!
//! let mut events = EventStore::new(2026);
//! let request = EventRequest::new(EventKind::Market, [12.0, -4.0], 3);
//! let quote = events.quote(&request).expect("the day is free");
//! assert_eq!(quote.cost, 800.0);
//! events.schedule(&request).expect("schedule the market");
//! let tick = events.advance(5, 2_000);
//! assert_eq!(tick.day, 5);
//! assert_eq!(tick.completed.len(), 1);
//! assert!(tick.happiness_hundredths > 0);
//! ```

use std::collections::{BTreeMap, BTreeSet};
use std::error::Error;
use std::fmt;

use serde::{Deserialize, Serialize};

use crate::named::mix64;
use crate::placement::MAX_WORLD_COORD_M;

/// Current event save format.
pub const EVENTS_FORMAT_VERSION: u16 = 1;

/// Hard cap for one store, a guard against malformed input.
pub const MAX_EVENTS: usize = 4_096;

/// Last day the calendar accepts.
pub const MAX_EVENT_DAY: u32 = 3_650_000;

/// Largest number of days [`EventStore::advance`] processes in one call.
///
/// Longer requests clamp instead of failing, matching the other simulated
/// layers. A hundred years is far beyond any played session.
pub const MAX_EVENT_ADVANCE_DAYS: u32 = 36_500;

/// Most people an event can draw in one day.
pub const MAX_ATTENDANCE_PER_DAY: u64 = 5_000_000;

/// Scale used to store costs and XZ cells: hundredths.
const COST_SCALE: f64 = 100.0;
const CELL_SCALE: f32 = 100.0;

const FNV_OFFSET_BASIS: u64 = 0xcbf2_9ce4_8422_2325;
const FNV_PRIME: u64 = 0x0000_0100_0000_01b3;

/// One kind of scheduled city event.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EventKind {
    /// A multi-day celebration with the largest happiness boost.
    Festival,
    /// A short, cheap trade market.
    Market,
    /// A longer fair with a moderate boost.
    Fair,
}

impl EventKind {
    /// Every event kind, in display order.
    pub const ALL: [Self; 3] = [Self::Festival, Self::Market, Self::Fair];

    /// Stable lowercase identifier used by the bridge and the save.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Festival => "festival",
            Self::Market => "market",
            Self::Fair => "fair",
        }
    }

    /// Parse a stable identifier.
    #[must_use]
    pub fn parse(value: &str) -> Option<Self> {
        match value.trim().to_ascii_lowercase().as_str() {
            "festival" | "celebration" => Some(Self::Festival),
            "market" | "market_day" => Some(Self::Market),
            "fair" => Some(Self::Fair),
            _ => None,
        }
    }

    /// Stable ordinal used by the attendance hash.
    #[must_use]
    pub const fn index(self) -> u64 {
        match self {
            Self::Festival => 0,
            Self::Market => 1,
            Self::Fair => 2,
        }
    }

    /// How many days the event runs once it starts.
    #[must_use]
    pub const fn duration_days(self) -> u32 {
        match self {
            Self::Festival => 3,
            Self::Market => 2,
            Self::Fair => 4,
        }
    }

    /// Treasury cost quoted to the bridge, in whole currency units.
    #[must_use]
    pub const fn cost(self) -> f64 {
        match self {
            Self::Festival => 2_500.0,
            Self::Market => 800.0,
            Self::Fair => 1_500.0,
        }
    }

    /// Happiness added per active day, in hundredths.
    #[must_use]
    pub const fn happiness_hundredths_per_day(self) -> u32 {
        match self {
            Self::Festival => 15,
            Self::Market => 8,
            Self::Fair => 12,
        }
    }

    /// Happiness added per active day.
    #[must_use]
    pub fn happiness_per_day(self) -> f32 {
        self.happiness_hundredths_per_day() as f32 / 100.0
    }

    /// Expected attendees per resident per day, in millionths.
    #[must_use]
    pub const fn attendance_ppm(self) -> u32 {
        match self {
            Self::Festival => 350_000,
            Self::Market => 200_000,
            Self::Fair => 300_000,
        }
    }

    /// Days that must pass after the event ends before the same kind returns.
    #[must_use]
    pub const fn cooldown_days(self) -> u32 {
        match self {
            Self::Festival => 20,
            Self::Market => 10,
            Self::Fair => 15,
        }
    }
}

impl fmt::Display for EventKind {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(self.as_str())
    }
}

/// A player request to schedule one event.
///
/// `start_day` is inclusive: the event is active on
/// `start_day..start_day + kind.duration_days()`. The cell is quantized to
/// hundredths of a metre by [`EventRequest::new`] and again by
/// [`EventStore::schedule`], so the stored value round-trips exactly.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct EventRequest {
    /// Event kind.
    pub kind: EventKind,
    /// Chosen XZ cell in metres.
    pub cell: [f32; 2],
    /// First active day.
    pub start_day: u32,
}

impl EventRequest {
    /// Build a request with a quantized cell.
    #[must_use]
    pub fn new(kind: EventKind, cell: [f32; 2], start_day: u32) -> Self {
        Self {
            kind,
            cell: quantize_cell(cell),
            start_day,
        }
    }
}

/// What the bridge charges and when the event runs.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct EventQuote {
    /// Event kind.
    pub kind: EventKind,
    /// Treasury cost, quantized to hundredths.
    pub cost: f64,
    /// Quantized XZ cell in metres.
    pub cell: [f32; 2],
    /// First active day.
    pub start_day: u32,
    /// First day after the event.
    pub end_day: u32,
    /// Number of active days.
    pub duration_days: u32,
    /// Cooldown that applies to the next event of the same kind.
    pub cooldown_days: u32,
}

/// One scheduled event as stored in the save.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct CityEvent {
    /// Store-local identity, monotonically assigned.
    pub id: u64,
    /// Event kind.
    pub kind: EventKind,
    /// Quantized XZ cell in metres.
    pub cell: [f32; 2],
    /// First active day.
    pub start_day: u32,
    /// Active days already processed.
    #[serde(default, skip_serializing_if = "is_zero_u32")]
    pub days_elapsed: u32,
    /// People who attended so far.
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    pub attendance_total: u64,
}

impl CityEvent {
    /// First day after the event, exclusive.
    #[must_use]
    pub fn end_day(&self) -> u32 {
        self.start_day.saturating_add(self.kind.duration_days())
    }

    /// Active days left.
    #[must_use]
    pub fn remaining_days(&self) -> u32 {
        self.kind.duration_days().saturating_sub(self.days_elapsed)
    }

    /// Whether the event still has active days.
    #[must_use]
    pub fn is_active(&self) -> bool {
        self.days_elapsed < self.kind.duration_days()
    }

    /// Whether every active day has been processed.
    #[must_use]
    pub fn is_completed(&self) -> bool {
        self.days_elapsed >= self.kind.duration_days()
    }
}

/// Read-only view of one event in an [`EventTick`].
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct EventStatus {
    /// Store-local identity.
    pub id: u64,
    /// Event kind.
    pub kind: EventKind,
    /// Quantized XZ cell in metres.
    pub cell: [f32; 2],
    /// First active day.
    pub start_day: u32,
    /// First day after the event.
    pub end_day: u32,
    /// Active days processed so far.
    pub days_elapsed: u32,
    /// People who attended so far.
    pub attendance_total: u64,
}

impl EventStatus {
    /// Whether this event finished during the reported window.
    #[must_use]
    pub fn is_completed(&self) -> bool {
        self.days_elapsed >= self.kind.duration_days()
    }
}

impl From<&CityEvent> for EventStatus {
    fn from(event: &CityEvent) -> Self {
        Self {
            id: event.id,
            kind: event.kind,
            cell: event.cell,
            start_day: event.start_day,
            end_day: event.end_day(),
            days_elapsed: event.days_elapsed,
            attendance_total: event.attendance_total,
        }
    }
}

/// Result of advancing the event calendar.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct EventTick {
    /// Day after the advance.
    pub day: u32,
    /// Events touched during the window, ascending by id. An event can be both
    /// active and completed in the same window.
    pub active: Vec<EventStatus>,
    /// Events whose last active day fell inside the window, ascending by id.
    pub completed: Vec<EventStatus>,
    /// Happiness added over the window, in hundredths.
    pub happiness_hundredths: u64,
    /// [`Self::happiness_hundredths`] as a decimal boost.
    pub happiness_delta: f32,
    /// People who attended during the window.
    pub attendance: u64,
}

impl EventTick {
    /// Whether the window changed nothing: no active or completed event, no
    /// attendance, and no happiness.
    #[must_use]
    pub fn is_neutral(&self) -> bool {
        self.active.is_empty()
            && self.completed.is_empty()
            && self.attendance == 0
            && self.happiness_hundredths == 0
    }
}

/// Deterministic event calendar and history.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct EventStore {
    /// Save format version.
    pub format_version: u16,
    /// World seed this store belongs to.
    pub seed: u64,
    /// Current simulated day.
    #[serde(default, skip_serializing_if = "is_zero_u32")]
    pub day: u32,
    /// Next identity to assign.
    #[serde(default = "default_next_id", skip_serializing_if = "is_first_id")]
    pub next_id: u64,
    /// Scheduled and completed events keyed by id.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub events: BTreeMap<u64, CityEvent>,
}

impl EventStore {
    /// Create an empty calendar for a seed.
    #[must_use]
    pub fn new(seed: u64) -> Self {
        Self {
            format_version: EVENTS_FORMAT_VERSION,
            seed,
            day: 0,
            next_id: 1,
            events: BTreeMap::new(),
        }
    }

    /// Number of stored events, including completed history.
    #[must_use]
    pub fn event_count(&self) -> usize {
        self.events.len()
    }

    /// One event by id.
    #[must_use]
    pub fn event(&self, id: u64) -> Option<&CityEvent> {
        self.events.get(&id)
    }

    /// Events that have not finished yet, ascending by id.
    pub fn active_events(&self) -> impl Iterator<Item = &CityEvent> {
        self.events.values().filter(|event| event.is_active())
    }

    /// Whether the store holds no calendar state at all.
    ///
    /// A future outer save skips the layer when this returns `true`, keeping the
    /// bytes of a save without events unchanged.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.events.is_empty() && self.day == 0 && self.next_id == 1
    }

    /// Validate a request and quote its cost without changing the store.
    ///
    /// The bridge calls this before charging the treasury. A successful quote
    /// does not reserve the day; [`Self::schedule`] revalidates and can still
    /// fail if the store changed in between.
    ///
    /// # Errors
    ///
    /// Returns [`EventError::InvalidCell`], [`EventError::DuplicateDay`],
    /// [`EventError::Cooldown`], [`EventError::TooManyEvents`], or
    /// [`EventError::Invalid`].
    pub fn quote(&self, request: &EventRequest) -> Result<EventQuote, EventError> {
        let cell = self.check_request(request)?;
        Ok(EventQuote {
            kind: request.kind,
            cost: quantize_cost(request.kind.cost()),
            cell,
            start_day: request.start_day,
            end_day: request
                .start_day
                .saturating_add(request.kind.duration_days()),
            duration_days: request.kind.duration_days(),
            cooldown_days: request.kind.cooldown_days(),
        })
    }

    /// Schedule one event and return its id.
    ///
    /// This does not charge the treasury; the bridge quotes the cost with
    /// [`Self::quote`] and owns the funds. Completed events stay in the map as
    /// history so the cooldown and checksum remain meaningful.
    ///
    /// # Errors
    ///
    /// Returns the same errors as [`Self::quote`].
    pub fn schedule(&mut self, request: &EventRequest) -> Result<u64, EventError> {
        let cell = self.check_request(request)?;
        if self.next_id == u64::MAX {
            return Err(EventError::Invalid("event id space is exhausted"));
        }
        let id = self.next_id;
        self.events.insert(
            id,
            CityEvent {
                id,
                kind: request.kind,
                cell,
                start_day: request.start_day,
                days_elapsed: 0,
                attendance_total: 0,
            },
        );
        self.next_id += 1;
        Ok(id)
    }

    /// Cancel an event that has not started, returning the removed record.
    ///
    /// The bridge owns any refund. An event starting today counts as started
    /// and cannot be cancelled.
    ///
    /// # Errors
    ///
    /// Returns [`EventError::UnknownEvent`] for a missing id and
    /// [`EventError::Invalid`] for an event that already started.
    pub fn cancel(&mut self, id: u64) -> Result<CityEvent, EventError> {
        let Some(event) = self.events.get(&id) else {
            return Err(EventError::UnknownEvent(id));
        };
        if event.start_day <= self.day {
            return Err(EventError::Invalid("event has already started"));
        }
        self.events.remove(&id).ok_or(EventError::UnknownEvent(id))
    }

    /// Advance the calendar by `days` and report the events and happiness.
    ///
    /// Days are processed one at a time, so `advance(30, pop)` and thirty
    /// `advance(1, pop)` calls leave an identical store and sum the same
    /// hundredths. `days` clamps to [`MAX_EVENT_ADVANCE_DAYS`]. Population supplies
    /// attendance; a population of zero still lets events run, but they award
    /// no happiness because nobody attends.
    pub fn advance(&mut self, days: u32, population: u64) -> EventTick {
        let days = days.min(MAX_EVENT_ADVANCE_DAYS);
        let mut happiness_hundredths = 0_u64;
        let mut window_attendance = 0_u64;
        let mut active = BTreeSet::new();
        let mut completed = BTreeSet::new();

        for _ in 0..days {
            if self.day >= MAX_EVENT_DAY {
                break;
            }
            let day = self.day;
            for event in self.events.values_mut() {
                if event.start_day > day || event.is_completed() {
                    continue;
                }
                let attendance = attendance_for_day(self.seed, event.kind, day, population);
                let cap =
                    u64::from(event.kind.duration_days()).saturating_mul(MAX_ATTENDANCE_PER_DAY);
                event.attendance_total = event.attendance_total.saturating_add(attendance).min(cap);
                event.days_elapsed += 1;
                window_attendance = window_attendance.saturating_add(attendance);
                active.insert(event.id);
                if attendance > 0 {
                    happiness_hundredths = happiness_hundredths
                        .saturating_add(u64::from(event.kind.happiness_hundredths_per_day()));
                }
                if event.is_completed() {
                    completed.insert(event.id);
                }
            }
            self.day += 1;
        }

        let status = |id: &u64| self.events.get(id).map(EventStatus::from);
        let active = active.into_iter().filter_map(|id| status(&id)).collect();
        let completed = completed.into_iter().filter_map(|id| status(&id)).collect();

        EventTick {
            day: self.day,
            active,
            completed,
            happiness_hundredths,
            happiness_delta: happiness_hundredths as f32 / 100.0,
            attendance: window_attendance,
        }
    }

    /// Validate versions, ranges, ids, cells, days, and cooldowns.
    ///
    /// # Errors
    ///
    /// Returns [`EventError::UnsupportedVersion`] or a specific integrity
    /// error. A hand-edited duplicate day or cooldown violation is rejected
    /// rather than silently reordered.
    pub fn validate(&self) -> Result<(), EventError> {
        if self.format_version != EVENTS_FORMAT_VERSION {
            return Err(EventError::UnsupportedVersion(self.format_version));
        }
        if self.day > MAX_EVENT_DAY {
            return Err(EventError::Invalid("current day is beyond the calendar"));
        }
        if self.events.len() > MAX_EVENTS {
            return Err(EventError::TooManyEvents(self.events.len()));
        }
        if self.next_id == 0 {
            return Err(EventError::Invalid("next id is zero"));
        }

        let mut max_id = 0_u64;
        let mut days = BTreeSet::new();
        let mut starts: BTreeMap<EventKind, Vec<u32>> = BTreeMap::new();
        for (&id, event) in &self.events {
            if id == 0 {
                return Err(EventError::Invalid("event id is zero"));
            }
            if event.id != id {
                return Err(EventError::Invalid("event id does not match its key"));
            }
            max_id = max_id.max(id);
            if validate_cell(event.cell).is_err() {
                return Err(EventError::InvalidCell);
            }
            if event.start_day > MAX_EVENT_DAY {
                return Err(EventError::Invalid("start day is beyond the calendar"));
            }
            if event.days_elapsed > event.kind.duration_days() {
                return Err(EventError::Invalid("event has too many elapsed days"));
            }
            let cap = u64::from(event.kind.duration_days()).saturating_mul(MAX_ATTENDANCE_PER_DAY);
            if event.attendance_total > cap {
                return Err(EventError::Invalid("event attendance is out of range"));
            }
            if !days.insert(event.start_day) {
                return Err(EventError::DuplicateDay(event.start_day));
            }
            starts.entry(event.kind).or_default().push(event.start_day);
        }
        if self.next_id <= max_id {
            return Err(EventError::Invalid(
                "next id does not advance past the last event",
            ));
        }

        for (kind, mut starts) in starts {
            starts.sort_unstable();
            let ready_gap = kind.duration_days().saturating_add(kind.cooldown_days());
            for pair in starts.windows(2) {
                if pair[1] < pair[0].saturating_add(ready_gap) {
                    return Err(EventError::Invalid("event cooldown is violated"));
                }
            }
        }
        Ok(())
    }

    /// Serialize as pretty JSON.
    ///
    /// # Errors
    ///
    /// Returns [`EventError::Json`] if serialization fails.
    pub fn to_json_pretty(&self) -> Result<String, EventError> {
        Ok(serde_json::to_string_pretty(self)?)
    }

    /// Parse and validate an event layer.
    ///
    /// # Errors
    ///
    /// Returns [`EventError::Json`] for malformed JSON and any error from
    /// [`Self::validate`].
    pub fn from_json(json: &str) -> Result<Self, EventError> {
        let store: Self = serde_json::from_str(json)?;
        store.validate()?;
        Ok(store)
    }

    /// FNV-1a checksum over the compact JSON.
    ///
    /// The map ordering is deterministic, and the empty fields are skipped, so
    /// an empty store has a stable checksum and adding an event changes it.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let json = serde_json::to_vec(self).expect("events always serialize");
        let mut hash = FNV_OFFSET_BASIS;
        for byte in json {
            hash ^= u64::from(byte);
            hash = hash.wrapping_mul(FNV_PRIME);
        }
        hash
    }

    fn check_request(&self, request: &EventRequest) -> Result<[f32; 2], EventError> {
        let cell = validate_cell(quantize_cell(request.cell))?;
        if request.start_day < self.day {
            return Err(EventError::Invalid("start day is in the past"));
        }
        if request.start_day > MAX_EVENT_DAY {
            return Err(EventError::Invalid("start day is beyond the calendar"));
        }
        if self.events.len() >= MAX_EVENTS {
            return Err(EventError::TooManyEvents(self.events.len()));
        }
        if self
            .events
            .values()
            .any(|event| event.start_day == request.start_day)
        {
            return Err(EventError::DuplicateDay(request.start_day));
        }
        let latest_end = self
            .events
            .values()
            .filter(|event| event.kind == request.kind)
            .map(CityEvent::end_day)
            .max();
        if let Some(latest_end) = latest_end {
            let ready = latest_end.saturating_add(request.kind.cooldown_days());
            if request.start_day < ready {
                return Err(EventError::Cooldown {
                    kind: request.kind,
                    ready_day: ready,
                });
            }
        }
        Ok(cell)
    }
}

/// Errors returned by the event store.
#[derive(Debug)]
pub enum EventError {
    /// JSON parse or serialize error.
    Json(serde_json::Error),
    /// Unsupported save version.
    UnsupportedVersion(u16),
    /// An event id is not in the store.
    UnknownEvent(u64),
    /// Two events would start on the same day.
    DuplicateDay(u32),
    /// The chosen cell is non-finite, out of range, or not quantized.
    InvalidCell,
    /// The same kind is still cooling down.
    Cooldown {
        /// Event kind.
        kind: EventKind,
        /// First day the kind can run again.
        ready_day: u32,
    },
    /// Too many events for one save.
    TooManyEvents(usize),
    /// A range or state invariant failed.
    Invalid(&'static str),
}

impl fmt::Display for EventError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Json(error) => write!(formatter, "event JSON error: {error}"),
            Self::UnsupportedVersion(version) => {
                write!(formatter, "unsupported event version {version}")
            }
            Self::UnknownEvent(id) => write!(formatter, "unknown event {id}"),
            Self::DuplicateDay(day) => write!(formatter, "an event already starts on day {day}"),
            Self::InvalidCell => write!(
                formatter,
                "event cell is not a finite quantized coordinate within ±{MAX_WORLD_COORD_M} m"
            ),
            Self::Cooldown { kind, ready_day } => {
                write!(formatter, "{kind} is cooling down until day {ready_day}")
            }
            Self::TooManyEvents(count) => {
                write!(
                    formatter,
                    "event store has {count} events; limit is {MAX_EVENTS}"
                )
            }
            Self::Invalid(message) => write!(formatter, "invalid event state: {message}"),
        }
    }
}

impl Error for EventError {}

impl From<serde_json::Error> for EventError {
    fn from(error: serde_json::Error) -> Self {
        Self::Json(error)
    }
}

/// Attendees expected on one day, from the population and the seed.
fn attendance_for_day(seed: u64, kind: EventKind, day: u32, population: u64) -> u64 {
    if population == 0 {
        return 0;
    }
    let base = u128::from(population) * u128::from(kind.attendance_ppm()) / 1_000_000;
    let jitter = attendance_jitter_ppm(seed, kind, day);
    let scaled = base * u128::from(jitter) / 1_000_000;
    let capped = scaled.min(u128::from(MAX_ATTENDANCE_PER_DAY));
    u64::try_from(capped).unwrap_or(MAX_ATTENDANCE_PER_DAY)
}

/// Deterministic `0.9..=1.1` variation in millionths from the seed and day.
fn attendance_jitter_ppm(seed: u64, kind: EventKind, day: u32) -> u64 {
    let mixed = mix64(
        seed ^ kind.index().wrapping_mul(0x9e37_79b9_7f4a_7c15)
            ^ u64::from(day).wrapping_mul(0xbf58_476d_1ce4_e5b9),
    );
    900_000 + mixed % 200_001
}

fn quantize_cell(cell: [f32; 2]) -> [f32; 2] {
    [quantize_cell_value(cell[0]), quantize_cell_value(cell[1])]
}

fn quantize_cell_value(value: f32) -> f32 {
    (value * CELL_SCALE).round() / CELL_SCALE
}

fn quantize_cost(value: f64) -> f64 {
    (value * COST_SCALE).round() / COST_SCALE
}

/// Accept a finite, in-range cell at hundredth-of-a-metre precision only.
fn validate_cell(cell: [f32; 2]) -> Result<[f32; 2], EventError> {
    for value in cell {
        if !value.is_finite() || value.abs() > MAX_WORLD_COORD_M {
            return Err(EventError::InvalidCell);
        }
        if quantize_cell_value(value).to_bits() != value.to_bits() {
            return Err(EventError::InvalidCell);
        }
    }
    Ok(cell)
}

const fn is_zero_u32(value: &u32) -> bool {
    *value == 0
}

const fn is_zero_u64(value: &u64) -> bool {
    *value == 0
}

const fn is_first_id(value: &u64) -> bool {
    *value == 1
}

const fn default_next_id() -> u64 {
    1
}

#[cfg(test)]
mod tests {
    use super::*;

    const SEED: u64 = 2026;
    const POPULATION: u64 = 10_000;

    fn store() -> EventStore {
        EventStore::new(SEED)
    }

    fn request(kind: EventKind, day: u32, cell: [f32; 2]) -> EventRequest {
        EventRequest::new(kind, cell, day)
    }

    fn three_event_store() -> EventStore {
        let mut store = store();
        store
            .schedule(&request(EventKind::Festival, 2, [10.25, -4.5]))
            .expect("festival");
        store
            .schedule(&request(EventKind::Market, 6, [-30.0, 12.0]))
            .expect("market");
        store
            .schedule(&request(EventKind::Fair, 9, [7.0, 7.0]))
            .expect("fair");
        store
    }

    #[test]
    fn kinds_expose_their_calendar_values() {
        assert_eq!(EventKind::parse("Festival"), Some(EventKind::Festival));
        assert_eq!(EventKind::parse(" market_day "), Some(EventKind::Market));
        assert_eq!(EventKind::parse("parade"), None);
        for kind in EventKind::ALL {
            assert!(kind.duration_days() > 0);
            assert!(kind.cost() > 0.0);
            assert!(kind.cooldown_days() > 0);
            assert!(kind.happiness_hundredths_per_day() > 0);
            assert!(kind.attendance_ppm() > 0);
            assert_eq!(
                kind.happiness_per_day(),
                kind.happiness_hundredths_per_day() as f32 / 100.0
            );
        }
    }

    #[test]
    fn quote_reports_the_quantized_cost_and_cell() {
        let store = store();
        let request = request(EventKind::Festival, 4, [12.345, -0.004]);
        let quote = store.quote(&request).expect("quote");
        assert_eq!(quote.cost, 2_500.0);
        assert_eq!(quote.duration_days, 3);
        assert_eq!(quote.end_day, 7);
        assert_eq!(quote.cooldown_days, 20);
        assert!((quote.cell[0] - 12.35).abs() < 1.0e-6);
        assert!(quote.cell[1].abs() < 1.0e-6);
        assert_eq!(store.event_count(), 0);
    }

    #[test]
    fn schedule_advances_then_completes() {
        let mut store = store();
        let id = store
            .schedule(&request(EventKind::Festival, 0, [4.0, 8.0]))
            .expect("festival");
        assert_eq!(store.event_count(), 1);

        let first = store.advance(1, POPULATION);
        assert_eq!(first.day, 1);
        assert_eq!(first.active.len(), 1);
        assert!(first.completed.is_empty());
        assert_eq!(first.active[0].id, id);
        assert_eq!(first.happiness_hundredths, 15);
        assert!(first.attendance > 0);
        assert_eq!(first.happiness_delta, 0.15);

        let second = store.advance(2, POPULATION);
        assert_eq!(second.day, 3);
        assert_eq!(second.active.len(), 1);
        assert_eq!(second.completed.len(), 1);
        assert_eq!(second.completed[0].id, id);
        assert!(second.completed[0].is_completed());
        assert_eq!(second.happiness_hundredths, 30);
        assert!(second.attendance > 0);

        let event = store.event(id).expect("event");
        assert_eq!(event.days_elapsed, 3);
        assert!(event.is_completed());
        assert_eq!(event.remaining_days(), 0);
        assert_eq!(event.attendance_total, first.attendance + second.attendance);

        let after = store.advance(1, POPULATION);
        assert!(after.is_neutral());
        assert_eq!(after.day, 4);
    }

    #[test]
    fn attendance_comes_from_population_with_seed_variation() {
        let day = attendance_for_day(SEED, EventKind::Festival, 0, POPULATION);
        // 10,000 residents at 0.35 attendance is 3,500, ±10%.
        assert!((3_150..=3_850).contains(&day));
        assert_eq!(
            day,
            attendance_for_day(SEED, EventKind::Festival, 0, POPULATION)
        );
        assert_eq!(attendance_for_day(SEED, EventKind::Festival, 0, 0), 0);
        assert_ne!(
            attendance_for_day(1, EventKind::Festival, 0, POPULATION),
            attendance_for_day(2, EventKind::Festival, 0, POPULATION)
        );
        assert!(
            attendance_for_day(SEED, EventKind::Festival, 0, u64::MAX) <= MAX_ATTENDANCE_PER_DAY
        );
    }

    #[test]
    fn a_small_population_attends_nothing_and_earns_no_happiness() {
        let mut store = store();
        store
            .schedule(&request(EventKind::Market, 0, [0.0, 0.0]))
            .expect("market");
        let tick = store.advance(1, 1);
        assert_eq!(tick.active.len(), 1);
        assert_eq!(tick.attendance, 0);
        assert_eq!(tick.happiness_hundredths, 0);
        assert!(!tick.is_neutral());
    }

    #[test]
    fn cooldown_blocks_the_same_kind_only() {
        let mut store = store();
        store
            .schedule(&request(EventKind::Festival, 0, [0.0, 0.0]))
            .expect("festival");
        store.advance(3, POPULATION);

        assert!(matches!(
            store.schedule(&request(EventKind::Festival, 10, [1.0, 1.0])),
            Err(EventError::Cooldown {
                kind: EventKind::Festival,
                ready_day: 23
            })
        ));
        store
            .schedule(&request(EventKind::Market, 4, [2.0, 2.0]))
            .expect("a different kind does not share the cooldown");
        store
            .schedule(&request(EventKind::Festival, 23, [3.0, 3.0]))
            .expect("the cooldown has passed");
    }

    #[test]
    fn duplicate_days_are_rejected_across_kinds() {
        let mut store = store();
        store
            .schedule(&request(EventKind::Festival, 5, [0.0, 0.0]))
            .expect("festival");
        assert!(matches!(
            store.schedule(&request(EventKind::Market, 5, [1.0, 0.0])),
            Err(EventError::DuplicateDay(5))
        ));
    }

    #[test]
    fn cancelled_events_release_their_day_but_not_their_id() {
        let mut store = store();
        let id = store
            .schedule(&request(EventKind::Fair, 12, [0.0, 0.0]))
            .expect("fair");
        store.advance(1, POPULATION);
        let removed = store.cancel(id).expect("cancel before the start");
        assert_eq!(removed.id, id);
        assert_eq!(store.event_count(), 0);
        let next = store
            .schedule(&request(EventKind::Fair, 12, [0.0, 0.0]))
            .expect("the day is free again");
        assert_eq!(next, id + 1);
        assert!(matches!(store.cancel(id), Err(EventError::UnknownEvent(_))));
    }

    #[test]
    fn thirty_days_are_independent_of_the_advance_size() {
        let mut chunked = three_event_store();
        let mut single = three_event_store();
        let mut hundredths = 0_u64;
        for _ in 0..30 {
            hundredths += chunked.advance(1, POPULATION).happiness_hundredths;
        }
        let tick = single.advance(30, POPULATION);

        assert_eq!(chunked, single);
        assert_eq!(hundredths, tick.happiness_hundredths);
        assert_eq!(chunked.checksum(), single.checksum());
        assert_eq!(chunked.day, 30);
        assert!(chunked.events.values().all(CityEvent::is_completed));
        assert!(!tick.active.is_empty());
        assert!(tick.happiness_hundredths > 0);
    }

    #[test]
    fn a_different_seed_changes_attendance_but_not_the_calendar() {
        let mut first = three_event_store();
        let mut second = three_event_store();
        second.seed = SEED + 1;
        let first_tick = first.advance(30, POPULATION);
        let second_tick = second.advance(30, POPULATION);
        assert_ne!(first_tick.attendance, second_tick.attendance);
        assert_eq!(first_tick.day, second_tick.day);
        let calendar = |tick: &EventTick| {
            tick.active
                .iter()
                .map(|event| {
                    (
                        event.id,
                        event.kind,
                        event.start_day,
                        event.end_day,
                        event.days_elapsed,
                    )
                })
                .collect::<Vec<_>>()
        };
        assert_eq!(calendar(&first_tick), calendar(&second_tick));
    }

    #[test]
    fn no_events_is_neutral_and_keeps_old_bytes() {
        let store = store();
        let json = store.to_json_pretty().expect("json");
        assert_eq!(json, "{\n  \"format_version\": 1,\n  \"seed\": 2026\n}");
        assert_eq!(EventStore::from_json(&json).expect("decode"), store);
        assert!(store.is_empty());

        let mut advanced = store.clone();
        let tick = advanced.advance(30, POPULATION);
        assert!(tick.is_neutral());
        assert_eq!(tick.day, 30);
        assert_eq!(tick.happiness_delta, 0.0);
        let advanced_json = advanced.to_json_pretty().expect("json");
        assert_eq!(
            advanced_json,
            "{\n  \"format_version\": 1,\n  \"seed\": 2026,\n  \"day\": 30\n}"
        );
        assert_eq!(
            EventStore::from_json(&advanced_json).expect("decode"),
            advanced
        );
        assert_eq!(
            EventStore::from_json(&json).expect("decode").checksum(),
            store.checksum()
        );
    }

    #[test]
    fn schedule_round_trips_through_json_and_checksum() {
        let mut store = three_event_store();
        store.advance(10, POPULATION);
        store
            .schedule(&request(EventKind::Festival, 40, [-99.99, 0.01]))
            .expect("future festival");

        let json = store.to_json_pretty().expect("json");
        let decoded = EventStore::from_json(&json).expect("decode");
        assert_eq!(decoded, store);
        assert_eq!(decoded.checksum(), store.checksum());
        assert_eq!(decoded.to_json_pretty().expect("json"), json);
        assert!(!decoded.is_empty());

        let mut changed = decoded.clone();
        changed
            .schedule(&request(EventKind::Market, 80, [0.0, 0.0]))
            .expect("market");
        assert_ne!(changed.checksum(), decoded.checksum());
    }

    #[test]
    fn invalid_requests_are_rejected() {
        let mut store = store();
        assert!(matches!(
            store.schedule(&request(EventKind::Fair, 0, [f32::NAN, 0.0])),
            Err(EventError::InvalidCell)
        ));
        assert!(matches!(
            store.schedule(&request(EventKind::Fair, 0, [0.0, f32::INFINITY])),
            Err(EventError::InvalidCell)
        ));
        assert!(matches!(
            store.schedule(&request(EventKind::Fair, 0, [MAX_WORLD_COORD_M + 1.0, 0.0])),
            Err(EventError::InvalidCell)
        ));
        store.advance(7, POPULATION);
        assert!(matches!(
            store.schedule(&request(EventKind::Fair, 6, [0.0, 0.0])),
            Err(EventError::Invalid("start day is in the past"))
        ));
        assert!(matches!(
            store.schedule(&request(EventKind::Fair, MAX_EVENT_DAY + 1, [0.0, 0.0])),
            Err(EventError::Invalid("start day is beyond the calendar"))
        ));
        assert!(matches!(
            store.cancel(42),
            Err(EventError::UnknownEvent(42))
        ));
    }

    #[test]
    fn validation_rejects_tampered_state() {
        let mut version = store();
        version.format_version = 2;
        assert!(matches!(
            version.validate(),
            Err(EventError::UnsupportedVersion(2))
        ));
        assert!(matches!(
            EventStore::from_json(r#"{"format_version": 2, "seed": 2026}"#),
            Err(EventError::UnsupportedVersion(2))
        ));

        let mut elapsed = three_event_store();
        elapsed.events.get_mut(&1).expect("event").days_elapsed = 99;
        assert!(matches!(elapsed.validate(), Err(EventError::Invalid(_))));

        let mut duplicate = store();
        duplicate.events.insert(
            1,
            CityEvent {
                id: 1,
                kind: EventKind::Festival,
                cell: [0.0, 0.0],
                start_day: 3,
                days_elapsed: 0,
                attendance_total: 0,
            },
        );
        duplicate.events.insert(
            2,
            CityEvent {
                id: 2,
                kind: EventKind::Market,
                cell: [1.0, 0.0],
                start_day: 3,
                days_elapsed: 0,
                attendance_total: 0,
            },
        );
        duplicate.next_id = 3;
        assert!(matches!(
            duplicate.validate(),
            Err(EventError::DuplicateDay(3))
        ));

        let mut cooldown = store();
        cooldown.events.insert(
            1,
            CityEvent {
                id: 1,
                kind: EventKind::Festival,
                cell: [0.0, 0.0],
                start_day: 3,
                days_elapsed: 0,
                attendance_total: 0,
            },
        );
        cooldown.events.insert(
            2,
            CityEvent {
                id: 2,
                kind: EventKind::Festival,
                cell: [1.0, 0.0],
                start_day: 4,
                days_elapsed: 0,
                attendance_total: 0,
            },
        );
        cooldown.next_id = 3;
        assert!(matches!(cooldown.validate(), Err(EventError::Invalid(_))));

        let mut next_id = three_event_store();
        next_id.next_id = 1;
        assert!(matches!(next_id.validate(), Err(EventError::Invalid(_))));

        let mut cell = three_event_store();
        cell.events.get_mut(&1).expect("event").cell = [12.345, 0.0];
        assert!(matches!(cell.validate(), Err(EventError::InvalidCell)));
    }

    #[test]
    fn advance_clamps_to_the_calendar_limit() {
        let mut store = store();
        store.day = MAX_EVENT_DAY;
        let tick = store.advance(MAX_EVENT_ADVANCE_DAYS, POPULATION);
        assert!(tick.is_neutral());
        assert_eq!(tick.day, MAX_EVENT_DAY);
    }
}
