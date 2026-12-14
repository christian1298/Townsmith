//! Deterministic tourism derived from landmarks, parks, and civic attractions.
//!
//! A completed placement that the bridge classifies as an attraction is
//! recorded here as a [`TourismSite`] keyed by placement id. The bridge owns
//! that classification (blueprint name or id matching); placement records
//! themselves are unchanged, so this module never alters the placement save
//! format or its checksum.
//!
//! The derived layer is deliberately aggregate and engine-agnostic:
//!
//! - one visitor count and one daily spend for the whole city, no individual
//!   tourists, routes, or hotels;
//! - road access and painted park cells scale the count, never the wall clock
//!   or the weather, so a forecast cannot move the numbers;
//! - every float is quantized to two decimals before it leaves the module, so
//!   a report, its JSON, and its checksum are stable across runs;
//! - day variation is an integer FNV-1a hash of the world seed and the
//!   simulated day, never a clock, so the same save and day are identical on
//!   every machine.
//!
//! A store with no attractions is neutral: [`TourismStore::has_state`] is
//! false, the serialized store omits its empty attraction map, and
//! [`TourismStore::derive_state`] returns the neutral [`TourismState`] with
//! zero visitors and zero spend. The shell can therefore omit the `tourism`
//! save key and leave a base save byte-identical.
//!
//! Hotels and other lodging are not placements with a tourism flag yet. The
//! caller passes the lodging bed count to [`TourismStore::derive_state`], which
//! caps overnight stays at that capacity; a capacity of zero reports no
//! overnight stays.

use std::collections::BTreeMap;
use std::fmt;

use serde::{Deserialize, Serialize};

/// Current tourism save format.
pub const TOURISM_FORMAT_VERSION: u16 = 1;

/// Maximum tourism sites in one save.
pub const MAX_TOURISM_ATTRACTIONS: usize = 10_000;

/// Largest accepted attraction weight.
pub const MAX_ATTRACTION_WEIGHT: f32 = 100.0;

/// Largest accepted derived visitor count per game day.
pub const MAX_VISITORS_PER_DAY: f64 = 10_000_000.0;

/// Largest accepted derived daily spend.
pub const MAX_SPEND_PER_DAY: f64 = 100_000_000.0;

/// Largest accepted lodging bed count.
pub const MAX_LODGING_CAPACITY: u32 = 10_000_000;

/// Visitors one city with at least one attraction draws per day before the
/// attraction draw, road access, beauty, and day variation apply.
///
/// The base is season- and weather-neutral: tourism never reads the forecast.
pub const BASE_VISITORS_PER_DAY: f64 = 5.0;

/// Visitors one unit of landmark weight draws per day.
pub const LANDMARK_VISITORS_PER_DAY: f64 = 60.0;

/// Visitors one unit of park weight draws per day.
pub const PARK_VISITORS_PER_DAY: f64 = 20.0;

/// Visitors one unit of civic attraction weight draws per day.
pub const CIVIC_VISITORS_PER_DAY: f64 = 30.0;

/// Treasury income one visitor leaves per game day.
pub const VISITOR_SPEND_PER_DAY: f64 = 3.5;

/// Share of visitors that stay overnight when beds are available.
pub const OVERNIGHT_SHARE: f64 = 0.25;

/// Smallest road-access factor: a city with no road access keeps a quarter of
/// its draw, because a landmark can still be reached on foot.
pub const MIN_ROAD_ACCESS_FACTOR: f64 = 0.25;

/// Smallest park-coverage factor: a city with no painted park cells keeps
/// three quarters of its draw, because an attraction is still worth visiting.
pub const MIN_BEAUTY_FACTOR: f64 = 0.75;

/// Largest absolute day-to-day variation, in permille of the visitor count.
/// The factor therefore lies in `0.95..=1.05`.
pub const DAY_VARIATION_PERMILLE: u64 = 50;

/// Two-decimal scale used for every derived float.
pub const MONEY_SCALE: f64 = 100.0;

fn is_zero_f64(value: &f64) -> bool {
    *value == 0.0
}

fn is_zero_u32(value: &u32) -> bool {
    *value == 0
}

/// Quantize a finite value to two decimals.
///
/// Rounding is IEEE `f64` multiply, round, divide in a fixed order, so the
/// same input bits always produce the same output bits.
#[must_use]
pub fn quantize_2dp(value: f64) -> f64 {
    if !value.is_finite() {
        return 0.0;
    }
    (value * MONEY_SCALE).round() / MONEY_SCALE
}

/// Quantize a finite `f32` weight to two decimals.
#[must_use]
pub fn quantize_weight(weight: f32) -> f32 {
    if !weight.is_finite() {
        return 0.0;
    }
    (weight * MONEY_SCALE as f32).round() / MONEY_SCALE as f32
}

/// One kind of attraction.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TourismAttractionKind {
    /// A landmark: monument, cathedral, tower, or similar.
    Landmark,
    /// A park or other green space.
    Park,
    /// A civic attraction: museum, stadium, theatre, or similar.
    Civic,
}

impl TourismAttractionKind {
    /// Every kind, in display order.
    pub const ALL: [Self; 3] = [Self::Landmark, Self::Park, Self::Civic];

    /// Stable lowercase identifier used by the bridge and the HUD.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Landmark => "landmark",
            Self::Park => "park",
            Self::Civic => "civic",
        }
    }

    /// Parse a stable identifier.
    #[must_use]
    pub fn parse(value: &str) -> Option<Self> {
        match value.trim().to_ascii_lowercase().as_str() {
            "landmark" | "monument" => Some(Self::Landmark),
            "park" | "garden" | "green" => Some(Self::Park),
            "civic" | "museum" | "stadium" | "attraction" => Some(Self::Civic),
            _ => None,
        }
    }

    /// Visitors one unit of weight draws per game day.
    #[must_use]
    pub const fn visitors_per_day(self) -> f64 {
        match self {
            Self::Landmark => LANDMARK_VISITORS_PER_DAY,
            Self::Park => PARK_VISITORS_PER_DAY,
            Self::Civic => CIVIC_VISITORS_PER_DAY,
        }
    }
}

/// One attraction offered to [`TourismStore::add_attraction`].
///
/// This is transient caller input: the bridge maps a completed placement to a
/// kind and a weight. The id is the placement id. The struct is never
/// serialized into a placement record.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct TourismAttraction {
    /// Placement id.
    pub id: u64,
    /// Attraction kind.
    pub kind: TourismAttractionKind,
    /// Relative draw weight, `0.0..=100.0`. Quantized to two decimals on
    /// insertion.
    pub weight: f32,
}

impl TourismAttraction {
    /// An attraction with weight `1.0`.
    #[must_use]
    pub const fn new(id: u64, kind: TourismAttractionKind) -> Self {
        Self {
            id,
            kind,
            weight: 1.0,
        }
    }
}

/// Daily factors that scale the derived visitor count.
///
/// Both factors are shares in `0.0..=1.0` and are validated by
/// [`TourismStore::derive_state`]. They never affect the saved store, so a
/// report is reproducible from the store, the factors, the day, and the
/// lodging capacity alone.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct TourismInput {
    /// Share of the attraction set reachable by a road, `0.0..=1.0`.
    pub road_access: f32,
    /// Share of the built area painted as park cells, `0.0..=1.0`.
    pub park_coverage: f32,
}

impl TourismInput {
    /// A city with full road access and no painted parks.
    #[must_use]
    pub const fn neutral() -> Self {
        Self {
            road_access: 1.0,
            park_coverage: 0.0,
        }
    }

    /// Both factors at the given shares.
    #[must_use]
    pub const fn new(road_access: f32, park_coverage: f32) -> Self {
        Self {
            road_access,
            park_coverage,
        }
    }
}

/// One stored attraction.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct TourismSite {
    /// Attraction kind.
    pub kind: TourismAttractionKind,
    /// Relative draw weight, already quantized to two decimals.
    pub weight: f32,
}

/// Deterministic tourism runtime.
///
/// Attractions are keyed by placement id in a [`BTreeMap`], so every sum and
/// every checksum is independent of insertion order.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct TourismStore {
    /// Save format version.
    pub format_version: u16,
    /// World seed this store belongs to.
    pub seed: u64,
    /// Attractions keyed by placement id. Omitted while empty, so an untouched
    /// base save keeps its exact bytes.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub attractions: BTreeMap<u64, TourismSite>,
}

impl TourismStore {
    /// Create an empty tourism store for a seed.
    #[must_use]
    pub fn new(seed: u64) -> Self {
        Self {
            format_version: TOURISM_FORMAT_VERSION,
            seed,
            attractions: BTreeMap::new(),
        }
    }

    /// Whether this store carries state worth saving.
    ///
    /// A base city that never classified an attraction keeps this false, so
    /// the shell can omit the `tourism` key and leave the save bytes
    /// unchanged.
    #[must_use]
    pub fn has_state(&self) -> bool {
        !self.attractions.is_empty()
    }

    /// Attraction count.
    #[must_use]
    pub fn attraction_count(&self) -> usize {
        self.attractions.len()
    }

    /// Whether no attraction is stored.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.attractions.is_empty()
    }

    /// One stored attraction by placement id.
    #[must_use]
    pub fn attraction(&self, placement_id: u64) -> Option<&TourismSite> {
        self.attractions.get(&placement_id)
    }

    /// Add or replace an attraction.
    ///
    /// Replacing an existing id keeps the store size. The weight is quantized
    /// to two decimals before it is stored, so a save and a re-save are byte
    /// identical.
    ///
    /// # Errors
    ///
    /// Returns [`TourismError::Invalid`] for an id above `i64::MAX` or a
    /// non-finite or out-of-range weight, and
    /// [`TourismError::TooManyAttractions`] when a new id would exceed
    /// [`MAX_TOURISM_ATTRACTIONS`].
    pub fn add_attraction(&mut self, attraction: TourismAttraction) -> Result<(), TourismError> {
        if attraction.id > i64::MAX as u64 {
            return Err(TourismError::Invalid("attraction id is above i64::MAX"));
        }
        if !attraction.weight.is_finite()
            || !(0.0..=MAX_ATTRACTION_WEIGHT).contains(&attraction.weight)
        {
            return Err(TourismError::Invalid("attraction weight"));
        }
        if !self.attractions.contains_key(&attraction.id)
            && self.attractions.len() >= MAX_TOURISM_ATTRACTIONS
        {
            return Err(TourismError::TooManyAttractions(self.attractions.len()));
        }
        self.attractions.insert(
            attraction.id,
            TourismSite {
                kind: attraction.kind,
                weight: quantize_weight(attraction.weight),
            },
        );
        Ok(())
    }

    /// Remove one attraction.
    pub fn remove_attraction(&mut self, placement_id: u64) -> bool {
        self.attractions.remove(&placement_id).is_some()
    }

    /// Remove every attraction.
    pub fn clear(&mut self) {
        self.attractions.clear();
    }

    /// Derive the tourism state for one simulated day.
    ///
    /// The visitor count is
    ///
    /// ```text
    /// visitors = (BASE + sum(kind_draw * weight))
    ///          * road_factor * beauty_factor * day_factor
    /// ```
    ///
    /// where `road_factor` and `beauty_factor` are the linear interpolation
    /// from their minimum to `1.0` by the input shares, and `day_factor` is a
    /// deterministic `0.95..=1.05` hash of the seed and day. Every float in
    /// the returned state is quantized to two decimals.
    ///
    /// A store with no attractions returns [`TourismState::neutral`] without
    /// reading the inputs, which is how a base save stays neutral.
    ///
    /// Overnight stays are
    /// `min(visitors * OVERNIGHT_SHARE, lodging_capacity)`, so hotels cap the
    /// beds that can be sold and a city without lodging reports none.
    ///
    /// # Errors
    ///
    /// Returns [`TourismError::Invalid`] when a factor is not finite or outside
    /// `0.0..=1.0`, and [`TourismError::TooManyAttractions`] when the stored
    /// count exceeds the save limit.
    pub fn derive_state(
        &self,
        input: &TourismInput,
        day: u64,
        lodging_capacity: u32,
    ) -> Result<TourismState, TourismError> {
        if self.attractions.len() > MAX_TOURISM_ATTRACTIONS {
            return Err(TourismError::TooManyAttractions(self.attractions.len()));
        }
        if self.attractions.is_empty() {
            return Ok(TourismState::neutral());
        }
        if !input.road_access.is_finite() || !(0.0..=1.0).contains(&input.road_access) {
            return Err(TourismError::Invalid("road access"));
        }
        if !input.park_coverage.is_finite() || !(0.0..=1.0).contains(&input.park_coverage) {
            return Err(TourismError::Invalid("park coverage"));
        }
        if lodging_capacity > MAX_LODGING_CAPACITY {
            return Err(TourismError::Invalid("lodging capacity"));
        }

        let draw: f64 = self
            .attractions
            .values()
            .map(|site| site.kind.visitors_per_day() * f64::from(site.weight))
            .sum();
        let access = f64::from(input.road_access);
        let beauty = f64::from(input.park_coverage);
        let road_factor = MIN_ROAD_ACCESS_FACTOR + (1.0 - MIN_ROAD_ACCESS_FACTOR) * access;
        let beauty_factor = MIN_BEAUTY_FACTOR + (1.0 - MIN_BEAUTY_FACTOR) * beauty;
        let day_factor = day_variation(self.seed, day);

        let visitors =
            quantize_2dp((BASE_VISITORS_PER_DAY + draw) * road_factor * beauty_factor * day_factor)
                .clamp(0.0, MAX_VISITORS_PER_DAY);
        let beds = f64::from(lodging_capacity);
        let overnight = quantize_2dp((visitors * OVERNIGHT_SHARE).min(beds));
        let spend_per_day = quantize_2dp((visitors * VISITOR_SPEND_PER_DAY).min(MAX_SPEND_PER_DAY));

        Ok(TourismState {
            visitors,
            overnight,
            spend_per_day,
            capacity: lodging_capacity,
            attractions: u32::try_from(self.attractions.len()).unwrap_or(u32::MAX),
        })
    }

    /// Serialize as pretty JSON.
    ///
    /// # Errors
    ///
    /// Returns [`TourismError::Json`] if serialization fails.
    pub fn to_json_pretty(&self) -> Result<String, TourismError> {
        Ok(serde_json::to_string_pretty(self)?)
    }

    /// Parse and validate a tourism save.
    ///
    /// # Errors
    ///
    /// Returns [`TourismError::Json`] for malformed JSON and any validation
    /// error from [`Self::validate`].
    pub fn from_json(json: &str) -> Result<Self, TourismError> {
        let store: Self = serde_json::from_str(json)?;
        store.validate()?;
        Ok(store)
    }

    /// Validate all ranges and state invariants.
    ///
    /// # Errors
    ///
    /// Returns [`TourismError::UnsupportedVersion`] for another format
    /// version, [`TourismError::TooManyAttractions`] above the save limit, and
    /// [`TourismError::Invalid`] for a bad id or weight.
    pub fn validate(&self) -> Result<(), TourismError> {
        if self.format_version != TOURISM_FORMAT_VERSION {
            return Err(TourismError::UnsupportedVersion(self.format_version));
        }
        if self.attractions.len() > MAX_TOURISM_ATTRACTIONS {
            return Err(TourismError::TooManyAttractions(self.attractions.len()));
        }
        for (&id, site) in &self.attractions {
            if id > i64::MAX as u64 {
                return Err(TourismError::Invalid("attraction id is above i64::MAX"));
            }
            if !site.weight.is_finite() || !(0.0..=MAX_ATTRACTION_WEIGHT).contains(&site.weight) {
                return Err(TourismError::Invalid("attraction weight"));
            }
        }
        Ok(())
    }

    /// FNV-1a checksum over the compact JSON.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let json = serde_json::to_vec(self).expect("tourism always serializes");
        let mut hash = 0xcbf2_9ce4_8422_2325_u64;
        for byte in json {
            hash ^= u64::from(byte);
            hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
        }
        hash
    }
}

/// One day of derived tourism.
///
/// Every float is quantized to two decimals. Zero and empty values are
/// omitted from JSON, so a neutral state serializes as `{}`.
#[derive(Debug, Clone, Copy, PartialEq, Default, Serialize, Deserialize)]
pub struct TourismState {
    /// Visitors per game day.
    #[serde(default, skip_serializing_if = "is_zero_f64")]
    pub visitors: f64,
    /// Overnight stays per game day, capped by [`Self::capacity`].
    #[serde(default, skip_serializing_if = "is_zero_f64")]
    pub overnight: f64,
    /// Treasury income per game day.
    #[serde(default, skip_serializing_if = "is_zero_f64")]
    pub spend_per_day: f64,
    /// Lodging beds the report was derived with.
    #[serde(default, skip_serializing_if = "is_zero_u32")]
    pub capacity: u32,
    /// Attraction count the report was derived from.
    #[serde(default, skip_serializing_if = "is_zero_u32")]
    pub attractions: u32,
}

impl TourismState {
    /// No attraction, no visitors, no spend.
    #[must_use]
    pub const fn neutral() -> Self {
        Self {
            visitors: 0.0,
            overnight: 0.0,
            spend_per_day: 0.0,
            capacity: 0,
            attractions: 0,
        }
    }

    /// Whether the state carries no tourism at all.
    #[must_use]
    pub fn is_neutral(&self) -> bool {
        self.visitors == 0.0
            && self.overnight == 0.0
            && self.spend_per_day == 0.0
            && self.capacity == 0
            && self.attractions == 0
    }

    /// Validate every range.
    ///
    /// # Errors
    ///
    /// Returns [`TourismError::Invalid`] for a non-finite or out-of-range
    /// value, an overnight count above the visitor count, or an overnight
    /// count above the lodging capacity.
    pub fn validate(&self) -> Result<(), TourismError> {
        if !self.visitors.is_finite() || !(0.0..=MAX_VISITORS_PER_DAY).contains(&self.visitors) {
            return Err(TourismError::Invalid("visitors"));
        }
        if !self.spend_per_day.is_finite()
            || !(0.0..=MAX_SPEND_PER_DAY).contains(&self.spend_per_day)
        {
            return Err(TourismError::Invalid("spend per day"));
        }
        if self.capacity > MAX_LODGING_CAPACITY {
            return Err(TourismError::Invalid("lodging capacity"));
        }
        let beds = f64::from(self.capacity);
        if !self.overnight.is_finite()
            || self.overnight < 0.0
            || self.overnight > self.visitors
            || self.overnight > beds
        {
            return Err(TourismError::Invalid("overnight stays"));
        }
        if self.attractions as usize > MAX_TOURISM_ATTRACTIONS {
            return Err(TourismError::Invalid("attraction count"));
        }
        Ok(())
    }

    /// FNV-1a checksum over the compact JSON.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let json = serde_json::to_vec(self).expect("tourism state always serializes");
        let mut hash = 0xcbf2_9ce4_8422_2325_u64;
        for byte in json {
            hash ^= u64::from(byte);
            hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
        }
        hash
    }

    /// Serialize as pretty JSON.
    ///
    /// # Errors
    ///
    /// Returns [`TourismError::Json`] if serialization fails.
    pub fn to_json_pretty(&self) -> Result<String, TourismError> {
        Ok(serde_json::to_string_pretty(self)?)
    }

    /// Parse and validate a tourism state.
    ///
    /// # Errors
    ///
    /// Returns [`TourismError::Json`] for malformed JSON and
    /// [`TourismError::Invalid`] for an out-of-range value.
    pub fn from_json(json: &str) -> Result<Self, TourismError> {
        let state: Self = serde_json::from_str(json)?;
        state.validate()?;
        Ok(state)
    }
}

/// Deterministic `0.95..=1.05` day factor from the seed and day.
///
/// The hash is integer-only, so no transcendental function and no clock is
/// involved. Day `0` is still varied, because tourism is not a switch.
fn day_variation(seed: u64, day: u64) -> f64 {
    let mut hash = 0xcbf2_9ce4_8422_2325_u64 ^ seed;
    for byte in day.to_le_bytes() {
        hash ^= u64::from(byte);
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    // Mix the high bits down so consecutive days do not correlate.
    hash ^= hash >> 33;
    hash = hash.wrapping_mul(0xff51_afd7_ed55_8ccd);
    hash ^= hash >> 33;
    let spread = hash % (DAY_VARIATION_PERMILLE * 2 + 1);
    let offset = spread as f64 - DAY_VARIATION_PERMILLE as f64;
    1.0 + offset / 1000.0
}

/// Errors returned by the tourism store and report.
#[derive(Debug)]
pub enum TourismError {
    /// JSON parse or serialize error.
    Json(serde_json::Error),
    /// Unsupported save version.
    UnsupportedVersion(u16),
    /// A range or state invariant failed.
    Invalid(&'static str),
    /// Too many attractions for one save.
    TooManyAttractions(usize),
}

impl TourismError {
    /// Stable machine-readable code.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            Self::Json(_) => "tourism.json",
            Self::UnsupportedVersion(_) => "tourism.unsupported_version",
            Self::Invalid(_) => "tourism.invalid",
            Self::TooManyAttractions(_) => "tourism.too_many_attractions",
        }
    }
}

impl fmt::Display for TourismError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Json(error) => write!(formatter, "tourism JSON error: {error}"),
            Self::UnsupportedVersion(version) => {
                write!(formatter, "unsupported tourism version {version}")
            }
            Self::Invalid(message) => write!(formatter, "invalid tourism: {message}"),
            Self::TooManyAttractions(count) => write!(
                formatter,
                "tourism has {count} attractions; limit is {MAX_TOURISM_ATTRACTIONS}"
            ),
        }
    }
}

impl std::error::Error for TourismError {}

impl From<serde_json::Error> for TourismError {
    fn from(error: serde_json::Error) -> Self {
        Self::Json(error)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn store_with(attractions: &[(u64, TourismAttractionKind, f32)]) -> TourismStore {
        let mut store = TourismStore::new(2026);
        for &(id, kind, weight) in attractions {
            store
                .add_attraction(TourismAttraction { id, kind, weight })
                .expect("valid attraction");
        }
        store
    }

    fn assert_quantized(value: f64) {
        let scaled = value * MONEY_SCALE;
        assert!(
            (scaled - scaled.round()).abs() < 1.0e-9,
            "{value} is not quantized to two decimals"
        );
    }

    #[test]
    fn an_attraction_raises_the_visitor_count() {
        let empty = TourismStore::new(2026);
        let neutral_state = empty
            .derive_state(&TourismInput::neutral(), 0, 0)
            .expect("derives");
        assert_eq!(neutral_state, TourismState::neutral());

        let landmark = store_with(&[(1, TourismAttractionKind::Landmark, 1.0)]);
        let state = landmark
            .derive_state(&TourismInput::neutral(), 0, 0)
            .expect("derives");
        assert!(state.visitors > neutral_state.visitors + 40.0);
        assert_eq!(state.attractions, 1);
        assert!(state.spend_per_day > 0.0);
    }

    #[test]
    fn a_bigger_kind_draws_more_than_a_park_of_the_same_weight() {
        let park = store_with(&[(1, TourismAttractionKind::Park, 1.0)]);
        let landmark = store_with(&[(1, TourismAttractionKind::Landmark, 1.0)]);
        let input = TourismInput::neutral();
        assert!(
            landmark
                .derive_state(&input, 7, 0)
                .expect("derives")
                .visitors
                > park.derive_state(&input, 7, 0).expect("derives").visitors
        );
    }

    #[test]
    fn road_access_and_park_coverage_scale_the_count() {
        let store = store_with(&[(1, TourismAttractionKind::Landmark, 1.0)]);
        let bad_road = store
            .derive_state(&TourismInput::new(0.0, 0.0), 4, 0)
            .expect("derives");
        let good_road = store
            .derive_state(&TourismInput::new(1.0, 0.0), 4, 0)
            .expect("derives");
        assert!(bad_road.visitors < good_road.visitors);

        let bare = store
            .derive_state(&TourismInput::new(1.0, 0.0), 4, 0)
            .expect("derives");
        let green = store
            .derive_state(&TourismInput::new(1.0, 1.0), 4, 0)
            .expect("derives");
        assert!(green.visitors > bare.visitors);

        // The floors keep a roadless, parkless city from collapsing to zero.
        assert!(bad_road.visitors > 0.0);
        // Full access plus full coverage is the largest count for the day.
        let best = store
            .derive_state(&TourismInput::new(1.0, 1.0), 4, 0)
            .expect("derives");
        assert!(best.visitors >= green.visitors);
        assert!(best.visitors >= good_road.visitors);
    }

    #[test]
    fn lodging_capacity_caps_overnight_stays() {
        let store = store_with(&[(1, TourismAttractionKind::Landmark, 5.0)]);
        let input = TourismInput::neutral();
        let no_beds = store.derive_state(&input, 3, 0).expect("derives");
        assert_eq!(no_beds.overnight, 0.0);

        let few = store.derive_state(&input, 3, 10).expect("derives");
        assert_eq!(few.overnight, 10.0);
        assert_eq!(few.capacity, 10);
        assert!(few.overnight <= no_beds.visitors);

        let many = store
            .derive_state(&input, 3, MAX_LODGING_CAPACITY)
            .expect("derives");
        let expected = quantize_2dp(many.visitors * OVERNIGHT_SHARE);
        assert_eq!(many.overnight, expected);
        assert!(many.overnight > few.overnight);
    }

    #[test]
    fn every_derived_float_is_quantized_to_two_decimals() {
        let store = store_with(&[
            (1, TourismAttractionKind::Landmark, 1.7),
            (2, TourismAttractionKind::Civic, 0.33),
            (3, TourismAttractionKind::Park, 4.0),
        ]);
        let state = store
            .derive_state(&TourismInput::new(0.62, 0.41), 11, 90)
            .expect("derives");
        assert_quantized(state.visitors);
        assert_quantized(state.overnight);
        assert_quantized(state.spend_per_day);
    }

    #[test]
    fn thirty_days_are_deterministic_and_varied() {
        let store = store_with(&[(1, TourismAttractionKind::Landmark, 2.0)]);
        let input = TourismInput::new(0.8, 0.3);
        let first: Vec<TourismState> = (0..30)
            .map(|day| store.derive_state(&input, day, 40).expect("derives"))
            .collect();
        let second: Vec<TourismState> = (0..30)
            .map(|day| store.derive_state(&input, day, 40).expect("derives"))
            .collect();
        assert_eq!(first, second);

        let checksums: Vec<u64> = first.iter().map(TourismState::checksum).collect();
        assert_eq!(checksums.len(), 30);
        assert!(
            checksums.windows(2).any(|pair| pair[0] != pair[1]),
            "day variation must change at least one day"
        );

        let other_seed = {
            let mut other = store.clone();
            other.seed = 7;
            other
        };
        let other_checksums: Vec<u64> = (0..30)
            .map(|day| {
                other_seed
                    .derive_state(&input, day, 40)
                    .expect("derives")
                    .checksum()
            })
            .collect();
        assert_ne!(checksums, other_checksums);
    }

    #[test]
    fn input_order_does_not_change_the_state_or_checksum() {
        let forward = store_with(&[
            (1, TourismAttractionKind::Landmark, 1.0),
            (2, TourismAttractionKind::Park, 2.0),
            (3, TourismAttractionKind::Civic, 0.5),
        ]);
        let mut reverse = TourismStore::new(2026);
        for (id, kind, weight) in [
            (3, TourismAttractionKind::Civic, 0.5),
            (2, TourismAttractionKind::Park, 2.0),
            (1, TourismAttractionKind::Landmark, 1.0),
        ] {
            reverse
                .add_attraction(TourismAttraction { id, kind, weight })
                .expect("valid attraction");
        }
        assert_eq!(forward, reverse);
        assert_eq!(forward.checksum(), reverse.checksum());

        let input = TourismInput::new(0.5, 0.25);
        assert_eq!(
            forward.derive_state(&input, 9, 25).expect("derives"),
            reverse.derive_state(&input, 9, 25).expect("derives")
        );
    }

    #[test]
    fn json_round_trip_preserves_the_store_and_the_state() {
        let store = store_with(&[
            (1, TourismAttractionKind::Landmark, 1.234),
            (2, TourismAttractionKind::Park, 0.5),
        ]);
        let json = store.to_json_pretty().expect("json");
        let decoded = TourismStore::from_json(&json).expect("decode");
        assert_eq!(decoded, store);
        assert_eq!(decoded.checksum(), store.checksum());
        // Insertion quantizes the weight.
        assert_eq!(
            decoded.attraction(1).expect("site").weight,
            quantize_weight(1.234)
        );

        let state = derive_or_panic(&store);
        let state_json = state.to_json_pretty().expect("json");
        let decoded_state = TourismState::from_json(&state_json).expect("decode");
        assert_eq!(decoded_state, state);
        assert_eq!(decoded_state.checksum(), state.checksum());
    }

    fn derive_or_panic(store: &TourismStore) -> TourismState {
        store
            .derive_state(&TourismInput::neutral(), 12, 10)
            .expect("derives")
    }

    #[test]
    fn an_empty_store_is_neutral_and_serializes_without_attractions() {
        let store = TourismStore::new(2026);
        assert!(!store.has_state());
        assert!(store.is_empty());
        assert_eq!(
            serde_json::to_string(&store).expect("json"),
            "{\"format_version\":1,\"seed\":2026}"
        );
        assert!(!store
            .to_json_pretty()
            .expect("json")
            .contains("attractions"));
        assert_eq!(store.checksum(), TourismStore::new(2026).checksum());
        assert_eq!(
            serde_json::to_string(&TourismState::neutral()).expect("json"),
            "{}"
        );
        assert!(TourismState::neutral().is_neutral());
        assert!(TourismState::neutral().validate().is_ok());

        let json = store.to_json_pretty().expect("json");
        let decoded = TourismStore::from_json(&json).expect("decode");
        assert_eq!(decoded, store);
    }

    #[test]
    fn removing_every_attraction_restores_the_neutral_store() {
        let mut store = store_with(&[(1, TourismAttractionKind::Civic, 1.0)]);
        assert!(store.has_state());
        assert!(store.remove_attraction(1));
        assert!(!store.remove_attraction(1));
        assert!(!store.has_state());
        assert_eq!(store, TourismStore::new(2026));

        store
            .add_attraction(TourismAttraction::new(2, TourismAttractionKind::Park))
            .expect("site");
        store.clear();
        assert!(!store.has_state());
    }

    #[test]
    fn replacing_an_attraction_keeps_one_site() {
        let mut store = store_with(&[(1, TourismAttractionKind::Park, 1.0)]);
        store
            .add_attraction(TourismAttraction {
                id: 1,
                kind: TourismAttractionKind::Landmark,
                weight: 2.0,
            })
            .expect("replaces");
        assert_eq!(store.attraction_count(), 1);
        assert_eq!(
            store.attraction(1).expect("site").kind,
            TourismAttractionKind::Landmark
        );
    }

    #[test]
    fn invalid_attractions_and_factors_are_rejected() {
        let mut store = TourismStore::new(2026);
        let id = u64::MAX;
        assert!(matches!(
            store.add_attraction(TourismAttraction::new(id, TourismAttractionKind::Park)),
            Err(TourismError::Invalid(_))
        ));
        for weight in [f32::NAN, f32::INFINITY, -1.0, MAX_ATTRACTION_WEIGHT + 0.5] {
            let error = store
                .add_attraction(TourismAttraction {
                    id: 1,
                    kind: TourismAttractionKind::Park,
                    weight,
                })
                .expect_err("weight is rejected");
            assert_eq!(error.code(), "tourism.invalid");
        }
        let mut broken = TourismStore::new(2026);
        broken.format_version = TOURISM_FORMAT_VERSION + 1;
        assert!(matches!(
            broken.validate(),
            Err(TourismError::UnsupportedVersion(_))
        ));

        let valid = store_with(&[(1, TourismAttractionKind::Park, 1.0)]);
        for input in [
            TourismInput::new(f32::NAN, 0.0),
            TourismInput::new(-0.1, 0.0),
            TourismInput::new(0.0, 1.5),
        ] {
            assert!(valid.derive_state(&input, 0, 0).is_err());
        }
        assert!(valid
            .derive_state(&TourismInput::neutral(), 0, MAX_LODGING_CAPACITY + 1)
            .is_err());
    }

    #[test]
    fn too_many_attractions_are_rejected() {
        let mut store = TourismStore::new(2026);
        for id in 0..MAX_TOURISM_ATTRACTIONS as u64 {
            store
                .add_attraction(TourismAttraction::new(id, TourismAttractionKind::Park))
                .expect("within the limit");
        }
        assert_eq!(
            store
                .add_attraction(TourismAttraction::new(
                    MAX_TOURISM_ATTRACTIONS as u64,
                    TourismAttractionKind::Park
                ))
                .expect_err("limit")
                .code(),
            "tourism.too_many_attractions"
        );
    }

    #[test]
    fn invalid_states_are_rejected() {
        let mut state = TourismState::neutral();
        state.visitors = f64::NAN;
        assert!(state.validate().is_err());

        let mut state = TourismState {
            visitors: 100.0,
            overnight: 50.0,
            spend_per_day: 10.0,
            capacity: 20,
            attractions: 1,
        };
        // Overnight above the bed count.
        assert!(state.validate().is_err());
        state.overnight = 20.0;
        assert!(state.validate().is_ok());
        // Overnight above the visitor count.
        state.visitors = 10.0;
        assert!(state.validate().is_err());
        state.visitors = 100.0;
        state.spend_per_day = MAX_SPEND_PER_DAY + 1.0;
        assert!(state.validate().is_err());
    }

    #[test]
    fn kind_identifiers_parse_and_round_trip() {
        for kind in TourismAttractionKind::ALL {
            assert_eq!(TourismAttractionKind::parse(kind.as_str()), Some(kind));
            assert!(kind.visitors_per_day() > 0.0);
        }
        assert_eq!(
            TourismAttractionKind::parse(" Monument "),
            Some(TourismAttractionKind::Landmark)
        );
        assert_eq!(TourismAttractionKind::parse("hotel"), None);
    }

    #[test]
    fn errors_have_stable_codes() {
        assert_eq!(TourismError::Invalid("x").code(), "tourism.invalid");
        assert_eq!(
            TourismError::UnsupportedVersion(9).code(),
            "tourism.unsupported_version"
        );
        assert_eq!(
            TourismError::TooManyAttractions(1).code(),
            "tourism.too_many_attractions"
        );
        let json_error = TourismStore::from_json("{").expect_err("bad json");
        assert_eq!(json_error.code(), "tourism.json");
        assert!(json_error.to_string().contains("JSON"));
    }
}
