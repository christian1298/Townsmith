//! Deterministic land value and monthly rent.
//!
//! Land value is a multiplier-style score in `0.0..=3.0` where `1.0` is the
//! neutral, unserviced but pristine baseline. Existing city signals raise it:
//! school, clinic, fire, police, water, and power coverage, park zone share,
//! crime safety, and building condition. Industrial proximity and road noise
//! lower it. Every input is normalized to `0.0..=1.0`, so malformed values can
//! never push the score outside its bounds.
//!
//! The city formula is followed by one optional final policy multiplier:
//! [`apply_land_value_penalty`] / [`land_value_with_penalty`] multiply the
//! clamped core score by a finite factor clamped to `0.0..=1.0`, then clamp the
//! product back into `0.0..=3.0`. A neutral penalty of `1.0` returns the core
//! score unchanged. Tracked per-settlement crime states feed this policy
//! through `CrimeState::land_value_penalty()`; a settlement without a tracked
//! crime state stays neutral. The bridge derives the penalty from the live
//! optional crime store, so the land-value save schema stays v1 and entries
//! without a tracked crime state remain byte-identical.
//!
//! [`monthly_rent`] converts an area, a land value, and a [`RentKind`] into a
//! monthly rent. Business rent per square metre is higher than residential
//! rent, and both scale linearly with area and land value.
//!
//! [`LandValueStore`] is an optional per-placement cache of the last computed
//! value and rent. It is seed-bound and advances deterministically; like
//! [`ZoneStore`](crate::zone::ZoneStore), an empty store adds nothing to a
//! world save, so saves without cached land values stay byte-identical. A final
//! penalty is an external derived overlay ([`LandValueStore::penalized_value_at`]
//! and [`LandValueStore::penalized_rent_at`]): [`LandValueStore::advance`]
//! refreshes the stored core assessment from its cached inputs (including any
//! tracked `crime_safety` input) and never drops the derived penalty.

use std::collections::BTreeMap;
use std::error::Error;
use std::fmt;

use serde::{Deserialize, Serialize};

use crate::repair::clamp_condition;
use crate::services::ServiceReport;
use crate::traffic::{fnv1a_feed, FNV_OFFSET_BASIS};
use crate::utilities::UtilityReport;
use crate::zone::ZoneMix;

/// Current land-value save format.
pub const LAND_VALUE_FORMAT_VERSION: u16 = 1;

/// Neutral land value multiplier.
pub const NEUTRAL_LAND_VALUE: f32 = 1.0;

/// Lowest land value multiplier.
pub const MIN_LAND_VALUE: f32 = 0.0;

/// Highest land value multiplier.
pub const MAX_LAND_VALUE: f32 = 3.0;

/// Maximum cached placements in one save.
pub const MAX_LAND_VALUE_ENTRIES: usize = 1_000_000;

/// Largest accepted placement area in square metres.
pub const MAX_AREA_M2: f32 = 1_000_000.0;

/// Largest accepted `advance` span in game days.
pub const MAX_ADVANCE_DAYS: f64 = 365_000.0;

/// Monthly residential rent per square metre at land value `1.0`.
pub const RESIDENTIAL_RENT_PER_M2_MONTH: f64 = 12.0;

/// Monthly business rent per square metre at land value `1.0`.
pub const BUSINESS_RENT_PER_M2_MONTH: f64 = 20.0;

const SCHOOL_WEIGHT: f32 = 0.25;
const CLINIC_WEIGHT: f32 = 0.25;
const FIRE_WEIGHT: f32 = 0.20;
const POLICE_WEIGHT: f32 = 0.20;
const WATER_WEIGHT: f32 = 0.20;
const POWER_WEIGHT: f32 = 0.20;
const PARK_WEIGHT: f32 = 0.30;
const CRIME_SAFETY_WEIGHT: f32 = 0.40;
const INDUSTRY_NOISE_WEIGHT: f32 = 0.60;
const ROAD_NOISE_WEIGHT: f32 = 0.40;
const CONDITION_PENALTY_WEIGHT: f32 = 0.50;

fn is_zero_f64(value: &f64) -> bool {
    *value == 0.0
}

fn default_condition() -> f32 {
    1.0
}

fn unit(value: f32, fallback: f32) -> f32 {
    if value.is_finite() {
        value.clamp(0.0, 1.0)
    } else {
        fallback
    }
}

/// Existing city signals that feed one land-value assessment.
///
/// Coverage fields and shares are normalized to `0.0..=1.0`. The neutral
/// value ([`Self::default`]) has no coverage, parks, safety, or noise and a
/// pristine (`1.0`) building condition, which scores exactly
/// [`NEUTRAL_LAND_VALUE`].
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct LandValueInput {
    /// Share of demand inside a school radius, `0.0..=1.0`.
    #[serde(default)]
    pub school_coverage: f32,
    /// Share of demand inside a clinic radius, `0.0..=1.0`.
    #[serde(default)]
    pub clinic_coverage: f32,
    /// Share of demand inside a fire radius, `0.0..=1.0`.
    #[serde(default)]
    pub fire_coverage: f32,
    /// Share of demand inside a police radius, `0.0..=1.0`.
    #[serde(default)]
    pub police_coverage: f32,
    /// Share of demand inside a water radius, `0.0..=1.0`.
    #[serde(default)]
    pub water_coverage: f32,
    /// Share of demand inside a power radius, `0.0..=1.0`.
    #[serde(default)]
    pub power_coverage: f32,
    /// Park zone share around the placement, `0.0..=1.0`.
    #[serde(default)]
    pub park_share: f32,
    /// Crime safety, `0.0..=1.0`; higher is safer.
    #[serde(default)]
    pub crime_safety: f32,
    /// Industrial proximity as noise, `0.0..=1.0`; higher is worse.
    #[serde(default)]
    pub industry_proximity: f32,
    /// Road proximity as noise, `0.0..=1.0`; higher is worse.
    #[serde(default)]
    pub road_noise: f32,
    /// Building condition, `0.0..=1.0`; pristine is `1.0`.
    #[serde(default = "default_condition")]
    pub condition: f32,
}

impl Default for LandValueInput {
    fn default() -> Self {
        Self::NEUTRAL
    }
}

impl LandValueInput {
    /// Neutral inputs: no coverage, parks, safety, or noise, pristine condition.
    pub const NEUTRAL: Self = Self {
        school_coverage: 0.0,
        clinic_coverage: 0.0,
        fire_coverage: 0.0,
        police_coverage: 0.0,
        water_coverage: 0.0,
        power_coverage: 0.0,
        park_share: 0.0,
        crime_safety: 0.0,
        industry_proximity: 0.0,
        road_noise: 0.0,
        condition: 1.0,
    };

    /// Build inputs from existing service, utility, and zone signals.
    ///
    /// Service and utility coverage come from the last refresh reports. Park
    /// share is `park / total` from `zones`; an empty mix reports `0.0`.
    #[must_use]
    pub fn from_reports(
        services: &ServiceReport,
        utilities: &UtilityReport,
        zones: ZoneMix,
        crime_safety: f32,
        industry_proximity: f32,
        road_noise: f32,
        condition: f32,
    ) -> Self {
        let total = zones.total();
        let park_share = if total == 0 {
            0.0
        } else {
            (zones.park as f64 / total as f64) as f32
        };
        Self {
            school_coverage: services.school_coverage,
            clinic_coverage: services.clinic_coverage,
            fire_coverage: services.fire_coverage,
            police_coverage: services.police_coverage,
            water_coverage: utilities.water_coverage,
            power_coverage: utilities.power_coverage,
            park_share,
            crime_safety,
            industry_proximity,
            road_noise,
            condition,
        }
    }

    /// Clamp every signal into its documented range.
    ///
    /// Non-finite coverage, shares, safety, and noise read as `0.0`. A
    /// non-finite condition reads as pristine (`1.0`), matching
    /// [`clamp_condition`].
    #[must_use]
    pub fn sanitized(self) -> Self {
        Self {
            school_coverage: unit(self.school_coverage, 0.0),
            clinic_coverage: unit(self.clinic_coverage, 0.0),
            fire_coverage: unit(self.fire_coverage, 0.0),
            police_coverage: unit(self.police_coverage, 0.0),
            water_coverage: unit(self.water_coverage, 0.0),
            power_coverage: unit(self.power_coverage, 0.0),
            park_share: unit(self.park_share, 0.0),
            crime_safety: unit(self.crime_safety, 0.0),
            industry_proximity: unit(self.industry_proximity, 0.0),
            road_noise: unit(self.road_noise, 0.0),
            condition: clamp_condition(self.condition),
        }
    }
}

/// Clamp a land value into `0.0..=3.0`.
///
/// A `NaN` reads as [`NEUTRAL_LAND_VALUE`], so a corrupt cache cannot invent a
/// distorted price.
#[must_use]
pub fn clamp_land_value(value: f32) -> f32 {
    if value.is_nan() {
        NEUTRAL_LAND_VALUE
    } else {
        value.clamp(MIN_LAND_VALUE, MAX_LAND_VALUE)
    }
}

/// Land value multiplier in `0.0..=3.0` for one set of city signals.
///
/// The neutral input scores exactly `1.0`. Coverage, park share, crime safety,
/// and condition raise the score monotonically; industrial proximity and road
/// noise lower it. Inputs are clamped to `0.0..=1.0` before scoring, so the
/// result is bounded even for malformed data.
#[must_use]
pub fn land_value(input: &LandValueInput) -> f32 {
    let input = input.sanitized();
    let raw = NEUTRAL_LAND_VALUE
        + SCHOOL_WEIGHT * input.school_coverage
        + CLINIC_WEIGHT * input.clinic_coverage
        + FIRE_WEIGHT * input.fire_coverage
        + POLICE_WEIGHT * input.police_coverage
        + WATER_WEIGHT * input.water_coverage
        + POWER_WEIGHT * input.power_coverage
        + PARK_WEIGHT * input.park_share
        + CRIME_SAFETY_WEIGHT * input.crime_safety
        - INDUSTRY_NOISE_WEIGHT * input.industry_proximity
        - ROAD_NOISE_WEIGHT * input.road_noise
        - CONDITION_PENALTY_WEIGHT * (1.0 - input.condition);
    if !raw.is_finite() {
        return NEUTRAL_LAND_VALUE;
    }
    raw.clamp(MIN_LAND_VALUE, MAX_LAND_VALUE)
}

/// Clamp a land-value penalty multiplier into `0.0..=1.0`.
///
/// A non-finite penalty reads as the neutral `1.0`, so a corrupt or missing
/// policy source never lowers or boosts a score.
fn normalize_land_value_penalty(penalty: f64) -> f64 {
    if penalty.is_finite() {
        penalty.clamp(0.0, 1.0)
    } else {
        1.0
    }
}

/// Apply a final policy multiplier to a base land-value score.
///
/// The base value is clamped through [`clamp_land_value`]; non-finite penalties
/// read as neutral `1.0`, finite penalties are clamped to `0.0..=1.0`, and the
/// product is clamped back into `0.0..=3.0`. A neutral penalty returns the
/// clamped base score exactly, so existing no-policy values keep their bits.
#[must_use]
pub fn apply_land_value_penalty(value: f32, penalty: f64) -> f32 {
    let base = clamp_land_value(value);
    let penalty = normalize_land_value_penalty(penalty);
    if penalty == 1.0 {
        return base;
    }
    let factor = penalty as f32;
    if factor == 1.0 {
        return base;
    }
    clamp_land_value(base * factor)
}

/// Core land-value score with the final policy multiplier applied.
#[must_use]
pub fn land_value_with_penalty(input: &LandValueInput, penalty: f64) -> f32 {
    apply_land_value_penalty(land_value(input), penalty)
}

/// Rent use class.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RentKind {
    /// Housing.
    Residential,
    /// Shops, offices, and other business premises.
    Business,
}

impl RentKind {
    /// Every rent kind in display order.
    pub const ALL: [Self; 2] = [Self::Residential, Self::Business];

    /// Stable lowercase identifier.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Residential => "residential",
            Self::Business => "business",
        }
    }

    /// Parse a stable identifier.
    #[must_use]
    pub fn parse(value: &str) -> Option<Self> {
        match value.trim().to_ascii_lowercase().as_str() {
            "residential" | "housing" | "home" => Some(Self::Residential),
            "business" | "commercial" | "shop" | "office" => Some(Self::Business),
            _ => None,
        }
    }

    /// Monthly rent per square metre at land value `1.0`.
    #[must_use]
    pub const fn base_rent_per_m2_month(self) -> f64 {
        match self {
            Self::Residential => RESIDENTIAL_RENT_PER_M2_MONTH,
            Self::Business => BUSINESS_RENT_PER_M2_MONTH,
        }
    }
}

impl fmt::Display for RentKind {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(self.as_str())
    }
}

/// Monthly rent for an area, land value, and rent kind.
///
/// `area_m2 * clamp_land_value(value) * kind_per_m2_rate`. Area is clamped to
/// `0.0..=MAX_AREA_M2`; a non-finite area or a non-finite value yields `0.0`.
/// A `NaN` value reads as neutral through [`clamp_land_value`].
#[must_use]
pub fn monthly_rent(area_m2: f32, value: f32, kind: RentKind) -> f64 {
    if !area_m2.is_finite() || !value.is_finite() {
        return 0.0;
    }
    let area = f64::from(area_m2.clamp(0.0, MAX_AREA_M2));
    let land = f64::from(clamp_land_value(value));
    area * land * kind.base_rent_per_m2_month()
}

/// Cached land value and rent for one placement.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct LandValueEntry {
    /// Placement area in square metres.
    pub area_m2: f32,
    /// Rent use class.
    pub kind: RentKind,
    /// Signals used for the cached assessment.
    pub input: LandValueInput,
    /// Cached land value multiplier, `0.0..=3.0`.
    pub value: f32,
    /// Cached monthly rent.
    pub rent: f64,
}

/// Canonical per-save representation.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
struct LandValueSaveEntry {
    placement_id: u64,
    area_m2: f32,
    kind: RentKind,
    input: LandValueInput,
    value: f32,
    rent: f64,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
struct LandValueSave {
    format_version: u16,
    seed: u64,
    #[serde(default, skip_serializing_if = "is_zero_f64")]
    elapsed_days: f64,
    entries: Vec<LandValueSaveEntry>,
}

/// A land-value cache or save failure.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LandValueError {
    /// A placement id is above `i64::MAX`, outside the JSON-safe range.
    InvalidPlacementId(u64),
    /// An area, input, cached value, or cached rent is outside its range.
    Invalid(&'static str),
    /// The store already holds [`MAX_LAND_VALUE_ENTRIES`] placements.
    TooMany(usize),
    /// A loaded save repeats one placement id.
    DuplicatePlacement(u64),
    /// A loaded save has an unknown format version.
    UnsupportedVersion(u16),
    /// The cache belongs to another world seed.
    SeedMismatch {
        /// Seed the caller expects.
        expected: u64,
        /// Seed found in the object.
        found: u64,
    },
    /// The JSON could not be parsed or the envelope is not an object.
    InvalidJson(String),
}

impl LandValueError {
    /// Stable machine-readable code for the bridge and smoke output.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            Self::InvalidPlacementId(_) => "land_value_invalid_placement_id",
            Self::Invalid(_) => "land_value_invalid",
            Self::TooMany(_) => "land_value_too_many",
            Self::DuplicatePlacement(_) => "land_value_duplicate_placement",
            Self::UnsupportedVersion(_) => "land_value_unsupported_version",
            Self::SeedMismatch { .. } => "seed_mismatch",
            Self::InvalidJson(_) => "invalid_land_values",
        }
    }
}

impl fmt::Display for LandValueError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidPlacementId(id) => {
                write!(formatter, "placement id {id} is above i64::MAX")
            }
            Self::Invalid(field) => write!(formatter, "invalid land-value field: {field}"),
            Self::TooMany(count) => write!(
                formatter,
                "land-value store limit of {MAX_LAND_VALUE_ENTRIES} entries exceeded ({count})"
            ),
            Self::DuplicatePlacement(id) => {
                write!(formatter, "land-value save repeats placement id {id}")
            }
            Self::UnsupportedVersion(version) => {
                write!(formatter, "unsupported land-value format version {version}")
            }
            Self::SeedMismatch { expected, found } => write!(
                formatter,
                "land values belong to seed {found}, expected {expected}"
            ),
            Self::InvalidJson(message) => write!(formatter, "invalid land values: {message}"),
        }
    }
}

impl Error for LandValueError {}

impl From<serde_json::Error> for LandValueError {
    fn from(error: serde_json::Error) -> Self {
        Self::InvalidJson(error.to_string())
    }
}

/// Per-placement cached land values and rents for one world seed.
#[derive(Debug, Clone, PartialEq)]
pub struct LandValueStore {
    /// Save format version.
    pub format_version: u16,
    /// World seed this cache belongs to.
    pub seed: u64,
    entries: BTreeMap<u64, LandValueEntry>,
    elapsed_days: f64,
}

impl LandValueStore {
    /// Create an empty cache for one world seed.
    #[must_use]
    pub const fn new(seed: u64) -> Self {
        Self {
            format_version: LAND_VALUE_FORMAT_VERSION,
            seed,
            entries: BTreeMap::new(),
            elapsed_days: 0.0,
        }
    }

    /// Number of cached placements.
    #[must_use]
    pub fn count(&self) -> usize {
        self.entries.len()
    }

    /// Whether no placement is cached.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    /// Simulated days accumulated through [`Self::advance`].
    #[must_use]
    pub const fn elapsed_days(&self) -> f64 {
        self.elapsed_days
    }

    /// Cached entry for one placement.
    #[must_use]
    pub fn entry(&self, placement_id: u64) -> Option<&LandValueEntry> {
        self.entries.get(&placement_id)
    }

    /// Cached land value for one placement.
    #[must_use]
    pub fn value_at(&self, placement_id: u64) -> Option<f32> {
        self.entries.get(&placement_id).map(|entry| entry.value)
    }

    /// Cached monthly rent for one placement.
    #[must_use]
    pub fn rent_at(&self, placement_id: u64) -> Option<f64> {
        self.entries.get(&placement_id).map(|entry| entry.rent)
    }

    /// Derived land value for one cached placement after a final policy
    /// multiplier.
    ///
    /// This is an additive read-only derivation: the stored entry and save
    /// schema are untouched. A neutral penalty returns the stored value
    /// exactly; non-finite penalties read as `1.0` and finite penalties are
    /// clamped through [`apply_land_value_penalty`].
    #[must_use]
    pub fn penalized_value_at(&self, placement_id: u64, penalty: f64) -> Option<f32> {
        self.entries.get(&placement_id).map(|entry| {
            if normalize_land_value_penalty(penalty) == 1.0 {
                entry.value
            } else {
                apply_land_value_penalty(entry.value, penalty)
            }
        })
    }

    /// Derived monthly rent for one cached placement after a final policy
    /// multiplier, using the shared [`monthly_rent`] rate table.
    #[must_use]
    pub fn penalized_rent_at(&self, placement_id: u64, penalty: f64) -> Option<f64> {
        self.entries.get(&placement_id).map(|entry| {
            if normalize_land_value_penalty(penalty) == 1.0 {
                entry.rent
            } else {
                let value = apply_land_value_penalty(entry.value, penalty);
                monthly_rent(entry.area_m2, value, entry.kind)
            }
        })
    }

    /// Iterate cached entries in placement-id order.
    pub fn iter(&self) -> impl Iterator<Item = (u64, &LandValueEntry)> {
        self.entries.iter().map(|(&id, entry)| (id, entry))
    }

    /// Compute and cache one placement's value and rent.
    ///
    /// Replacing an existing placement keeps its id and refreshes the cache.
    /// The area must be finite and within `0.0..=MAX_AREA_M2`; signals are
    /// clamped through [`LandValueInput::sanitized`].
    pub fn set_placement(
        &mut self,
        placement_id: u64,
        area_m2: f32,
        kind: RentKind,
        input: &LandValueInput,
    ) -> Result<(), LandValueError> {
        if placement_id > i64::MAX as u64 {
            return Err(LandValueError::InvalidPlacementId(placement_id));
        }
        if !area_m2.is_finite() || !(0.0..=MAX_AREA_M2).contains(&area_m2) {
            return Err(LandValueError::Invalid("area_m2"));
        }
        if !self.entries.contains_key(&placement_id) && self.entries.len() >= MAX_LAND_VALUE_ENTRIES
        {
            return Err(LandValueError::TooMany(self.entries.len()));
        }
        let input = input.sanitized();
        let value = land_value(&input);
        let rent = monthly_rent(area_m2, value, kind);
        self.entries.insert(
            placement_id,
            LandValueEntry {
                area_m2,
                kind,
                input,
                value,
                rent,
            },
        );
        Ok(())
    }

    /// Replace the signals for an existing placement and recompute its cache.
    ///
    /// Returns `false` when the placement is not cached.
    pub fn set_input(&mut self, placement_id: u64, input: &LandValueInput) -> bool {
        let Some(entry) = self.entries.get_mut(&placement_id) else {
            return false;
        };
        entry.input = input.sanitized();
        entry.value = land_value(&entry.input);
        entry.rent = monthly_rent(entry.area_m2, entry.value, entry.kind);
        true
    }

    /// Remove one cached placement.
    pub fn remove_placement(&mut self, placement_id: u64) -> bool {
        self.entries.remove(&placement_id).is_some()
    }

    /// Remove every cached placement and reset the elapsed clock.
    pub fn clear(&mut self) {
        self.entries.clear();
        self.elapsed_days = 0.0;
    }

    /// Advance the cache clock by `days` and refresh every cached assessment.
    ///
    /// Negative, zero, and non-finite spans are no-ops. Spans above
    /// [`MAX_ADVANCE_DAYS`] are capped. Entries are recomputed in placement-id
    /// order from their cached inputs, so two runs with the same seed and
    /// inputs produce identical values, rents, JSON, and checksums.
    ///
    /// A tracked `crime_safety` stored in `input` is preserved by the refresh.
    /// Final policy penalties (for example a settlement's crime land-value
    /// multiplier) are derived read-only through
    /// [`Self::penalized_value_at`]/[`Self::penalized_rent_at`], so advancing
    /// never silently drops or persists them.
    pub fn advance(&mut self, days: f64) {
        if !days.is_finite() || days <= 0.0 {
            return;
        }
        self.elapsed_days = (self.elapsed_days + days).min(MAX_ADVANCE_DAYS);
        for entry in self.entries.values_mut() {
            entry.input = entry.input.sanitized();
            entry.value = land_value(&entry.input);
            entry.rent = monthly_rent(entry.area_m2, entry.value, entry.kind);
        }
    }

    fn save_shape(&self) -> LandValueSave {
        LandValueSave {
            format_version: self.format_version,
            seed: self.seed,
            elapsed_days: self.elapsed_days,
            entries: self
                .entries
                .iter()
                .map(|(&placement_id, entry)| LandValueSaveEntry {
                    placement_id,
                    area_m2: entry.area_m2,
                    kind: entry.kind,
                    input: entry.input,
                    value: entry.value,
                    rent: entry.rent,
                })
                .collect(),
        }
    }

    /// Canonical pretty JSON for this store.
    pub fn to_json_pretty(&self) -> Result<String, LandValueError> {
        serde_json::to_string_pretty(&self.save_shape()).map_err(LandValueError::from)
    }

    /// Parse and validate a store from its own canonical JSON.
    pub fn from_json(json: &str) -> Result<Self, LandValueError> {
        let save: LandValueSave = serde_json::from_str(json)?;
        Self::from_save(save)
    }

    fn from_save(save: LandValueSave) -> Result<Self, LandValueError> {
        if save.format_version != LAND_VALUE_FORMAT_VERSION {
            return Err(LandValueError::UnsupportedVersion(save.format_version));
        }
        if save.entries.len() > MAX_LAND_VALUE_ENTRIES {
            return Err(LandValueError::TooMany(save.entries.len()));
        }
        if !save.elapsed_days.is_finite() || !(0.0..=MAX_ADVANCE_DAYS).contains(&save.elapsed_days)
        {
            return Err(LandValueError::Invalid("elapsed_days"));
        }
        let mut entries = BTreeMap::new();
        for saved in save.entries {
            validate_saved_entry(&saved)?;
            if entries
                .insert(saved.placement_id, entry_from_saved(&saved))
                .is_some()
            {
                return Err(LandValueError::DuplicatePlacement(saved.placement_id));
            }
        }
        Ok(Self {
            format_version: save.format_version,
            seed: save.seed,
            entries,
            elapsed_days: save.elapsed_days,
        })
    }

    /// Validate all ranges and invariants without a world envelope.
    pub fn validate(&self) -> Result<(), LandValueError> {
        if self.format_version != LAND_VALUE_FORMAT_VERSION {
            return Err(LandValueError::UnsupportedVersion(self.format_version));
        }
        if self.entries.len() > MAX_LAND_VALUE_ENTRIES {
            return Err(LandValueError::TooMany(self.entries.len()));
        }
        if !self.elapsed_days.is_finite() || !(0.0..=MAX_ADVANCE_DAYS).contains(&self.elapsed_days)
        {
            return Err(LandValueError::Invalid("elapsed_days"));
        }
        for (&placement_id, entry) in &self.entries {
            if placement_id > i64::MAX as u64 {
                return Err(LandValueError::InvalidPlacementId(placement_id));
            }
            validate_entry(entry)?;
        }
        Ok(())
    }

    /// Stable FNV-1a checksum over the canonical JSON.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let bytes = serde_json::to_vec(&self.save_shape())
            .expect("land value store serialization cannot fail");
        let mut hash = FNV_OFFSET_BASIS;
        for byte in bytes {
            fnv1a_feed(&mut hash, u64::from(byte));
        }
        hash
    }

    /// Add the optional `land_values` object to one already-parsed world save.
    ///
    /// - An empty store returns `json` unchanged, so a world without a
    ///   land-value cache keeps byte-identical JSON and checksums.
    /// - A store for another seed, an invalid store, a non-object envelope,
    ///   or a serialization failure is rejected without writing.
    pub fn attach_to_world_save(&self, json: &str, seed: u64) -> Result<String, LandValueError> {
        if self.seed != seed {
            return Err(LandValueError::SeedMismatch {
                expected: seed,
                found: self.seed,
            });
        }
        self.validate()?;
        if self.entries.is_empty() {
            return Ok(json.to_string());
        }
        let mut value: serde_json::Value = serde_json::from_str(json)?;
        if !value.is_object() {
            return Err(LandValueError::InvalidJson(
                "the world save is not a JSON object".to_string(),
            ));
        }
        value["land_values"] = serde_json::to_value(self.save_shape())?;
        Ok(serde_json::to_string_pretty(&value)?)
    }

    /// Read the optional `land_values` object from a world save.
    ///
    /// A save without the object loads as `None`. A malformed or invalid
    /// object, or one for another world seed, is rejected so a failed load
    /// never installs a partial cache.
    pub fn from_world_save(json: &str, expected_seed: u64) -> Result<Option<Self>, LandValueError> {
        let value: serde_json::Value = serde_json::from_str(json)?;
        if !value.is_object() {
            return Err(LandValueError::InvalidJson(
                "the world save is not a JSON object".to_string(),
            ));
        }
        let Some(raw) = value.get("land_values") else {
            return Ok(None);
        };
        let save: LandValueSave = serde_json::from_value(raw.clone())?;
        let store = Self::from_save(save)?;
        if store.seed != expected_seed {
            return Err(LandValueError::SeedMismatch {
                expected: expected_seed,
                found: store.seed,
            });
        }
        Ok(Some(store))
    }
}

fn input_is_valid(input: &LandValueInput) -> bool {
    for value in [
        input.school_coverage,
        input.clinic_coverage,
        input.fire_coverage,
        input.police_coverage,
        input.water_coverage,
        input.power_coverage,
        input.park_share,
        input.crime_safety,
        input.industry_proximity,
        input.road_noise,
        input.condition,
    ] {
        if !value.is_finite() || !(0.0..=1.0).contains(&value) {
            return false;
        }
    }
    true
}

fn validate_entry(entry: &LandValueEntry) -> Result<(), LandValueError> {
    if !entry.area_m2.is_finite() || !(0.0..=MAX_AREA_M2).contains(&entry.area_m2) {
        return Err(LandValueError::Invalid("area_m2"));
    }
    if !input_is_valid(&entry.input) {
        return Err(LandValueError::Invalid("input"));
    }
    if !entry.value.is_finite() || !(MIN_LAND_VALUE..=MAX_LAND_VALUE).contains(&entry.value) {
        return Err(LandValueError::Invalid("value"));
    }
    if !entry.rent.is_finite() || entry.rent < 0.0 {
        return Err(LandValueError::Invalid("rent"));
    }
    Ok(())
}

fn validate_saved_entry(entry: &LandValueSaveEntry) -> Result<(), LandValueError> {
    if entry.placement_id > i64::MAX as u64 {
        return Err(LandValueError::InvalidPlacementId(entry.placement_id));
    }
    validate_entry(&LandValueEntry {
        area_m2: entry.area_m2,
        kind: entry.kind,
        input: entry.input,
        value: entry.value,
        rent: entry.rent,
    })
}

fn entry_from_saved(saved: &LandValueSaveEntry) -> LandValueEntry {
    LandValueEntry {
        area_m2: saved.area_m2,
        kind: saved.kind,
        input: saved.input,
        value: saved.value,
        rent: saved.rent,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::services::ServiceKind;
    use crate::utilities::UtilityKind;
    use crate::zone::ZoneKind;

    type SignalSetter = fn(&mut LandValueInput, f32);

    fn sample_input() -> LandValueInput {
        LandValueInput {
            school_coverage: 0.8,
            clinic_coverage: 0.7,
            fire_coverage: 0.6,
            police_coverage: 0.9,
            water_coverage: 1.0,
            power_coverage: 0.9,
            park_share: 0.25,
            crime_safety: 0.8,
            industry_proximity: 0.1,
            road_noise: 0.2,
            condition: 0.9,
        }
    }

    fn store_with_placements() -> LandValueStore {
        let mut store = LandValueStore::new(2026);
        store
            .set_placement(7, 80.0, RentKind::Residential, &sample_input())
            .expect("residential placement");
        let mut business = sample_input();
        business.school_coverage = 0.4;
        business.industry_proximity = 0.3;
        store
            .set_placement(3, 120.0, RentKind::Business, &business)
            .expect("business placement");
        store
    }

    #[test]
    fn neutral_inputs_score_exactly_one() {
        assert_eq!(land_value(&LandValueInput::default()), 1.0);
        assert_eq!(land_value(&LandValueInput::NEUTRAL), 1.0);
    }

    #[test]
    fn each_positive_signal_moves_value_monotonically() {
        let cases: [(SignalSetter, &str); 8] = [
            (|i, v| i.school_coverage = v, "school"),
            (|i, v| i.clinic_coverage = v, "clinic"),
            (|i, v| i.fire_coverage = v, "fire"),
            (|i, v| i.police_coverage = v, "police"),
            (|i, v| i.water_coverage = v, "water"),
            (|i, v| i.power_coverage = v, "power"),
            (|i, v| i.park_share = v, "park"),
            (|i, v| i.crime_safety = v, "safety"),
        ];
        for (set, name) in cases {
            let mut low = LandValueInput::NEUTRAL;
            set(&mut low, 0.0);
            let mut mid = LandValueInput::NEUTRAL;
            set(&mut mid, 0.5);
            let mut high = LandValueInput::NEUTRAL;
            set(&mut high, 1.0);
            let low_value = land_value(&low);
            let mid_value = land_value(&mid);
            let high_value = land_value(&high);
            assert!(
                low_value < mid_value && mid_value < high_value,
                "{name}: expected monotonic rise, got {low_value}, {mid_value}, {high_value}"
            );
        }

        let mut worn = LandValueInput::NEUTRAL;
        worn.condition = 0.0;
        let mut half = LandValueInput::NEUTRAL;
        half.condition = 0.5;
        let pristine = LandValueInput::NEUTRAL;
        let worn_value = land_value(&worn);
        let half_value = land_value(&half);
        let pristine_value = land_value(&pristine);
        assert!(
            worn_value < half_value && half_value < pristine_value,
            "condition: expected monotonic rise, got {worn_value}, {half_value}, {pristine_value}"
        );
    }

    #[test]
    fn each_negative_signal_lowers_value_monotonically() {
        let cases: [(SignalSetter, &str); 2] = [
            (|i, v| i.industry_proximity = v, "industry"),
            (|i, v| i.road_noise = v, "road noise"),
        ];
        for (set, name) in cases {
            let mut low = LandValueInput::NEUTRAL;
            set(&mut low, 0.0);
            let mut mid = LandValueInput::NEUTRAL;
            set(&mut mid, 0.5);
            let mut high = LandValueInput::NEUTRAL;
            set(&mut high, 1.0);
            let low_value = land_value(&low);
            let mid_value = land_value(&mid);
            let high_value = land_value(&high);
            assert!(
                low_value > mid_value && mid_value > high_value,
                "{name}: expected monotonic fall, got {low_value}, {mid_value}, {high_value}"
            );
        }
    }

    #[test]
    fn parks_and_coverage_raise_while_industry_and_noise_lower() {
        let mut covered = LandValueInput::NEUTRAL;
        covered.school_coverage = 1.0;
        covered.clinic_coverage = 1.0;
        covered.fire_coverage = 1.0;
        covered.police_coverage = 1.0;
        covered.water_coverage = 1.0;
        covered.power_coverage = 1.0;
        covered.park_share = 1.0;
        covered.crime_safety = 1.0;
        assert_eq!(land_value(&covered), MAX_LAND_VALUE);

        let mut park = LandValueInput::NEUTRAL;
        park.park_share = 0.5;
        assert!(land_value(&park) > NEUTRAL_LAND_VALUE);

        let mut industrial = LandValueInput::NEUTRAL;
        industrial.industry_proximity = 1.0;
        assert!(land_value(&industrial) < NEUTRAL_LAND_VALUE);

        let mut noisy = LandValueInput::NEUTRAL;
        noisy.road_noise = 1.0;
        assert!(land_value(&noisy) < NEUTRAL_LAND_VALUE);
    }

    #[test]
    fn reports_and_zone_mix_feed_the_input() {
        let services = ServiceReport {
            school_coverage: 1.0,
            clinic_coverage: 0.5,
            fire_coverage: 0.25,
            police_coverage: 0.75,
            ..Default::default()
        };
        let utilities = UtilityReport {
            water_coverage: 0.6,
            power_coverage: 0.4,
            ..Default::default()
        };
        let mix = ZoneMix {
            residential: 1,
            commercial: 1,
            industrial: 1,
            park: 1,
        };
        let input = LandValueInput::from_reports(&services, &utilities, mix, 0.5, 0.25, 0.75, 0.5);
        assert_eq!(input.school_coverage, 1.0);
        assert_eq!(input.clinic_coverage, 0.5);
        assert_eq!(input.fire_coverage, 0.25);
        assert_eq!(input.police_coverage, 0.75);
        assert_eq!(input.water_coverage, 0.6);
        assert_eq!(input.power_coverage, 0.4);
        assert!((input.park_share - 0.25).abs() < 1e-6);
        assert_eq!(input.condition, 0.5);

        let empty = LandValueInput::from_reports(
            &ServiceReport::default(),
            &UtilityReport::default(),
            ZoneMix::default(),
            0.0,
            0.0,
            0.0,
            1.0,
        );
        assert_eq!(empty, LandValueInput::NEUTRAL);

        // Existing zone kinds keep their stable names and maps.
        assert_eq!(ZoneKind::Park.as_str(), "park");
        assert_eq!(ServiceKind::School.as_str(), "school");
        assert_eq!(UtilityKind::Water.as_str(), "water");
    }

    #[test]
    fn rent_scales_with_area_value_and_kind() {
        let residential_small = monthly_rent(50.0, 1.0, RentKind::Residential);
        let residential_large = monthly_rent(100.0, 1.0, RentKind::Residential);
        assert_eq!(residential_small, 600.0);
        assert_eq!(residential_large, 1200.0);
        assert!((residential_large - residential_small * 2.0).abs() < 1e-9);

        let business_small = monthly_rent(50.0, 1.0, RentKind::Business);
        assert_eq!(business_small, 1000.0);
        assert!(business_small > residential_small);

        let high_value = monthly_rent(50.0, 2.0, RentKind::Residential);
        assert_eq!(high_value, residential_small * 2.0);
        assert_eq!(monthly_rent(0.0, 1.0, RentKind::Residential), 0.0);
    }

    #[test]
    fn clamping_bounds_values_rent_and_bad_inputs() {
        let mut wild = LandValueInput {
            school_coverage: 9.0,
            clinic_coverage: 9.0,
            fire_coverage: 9.0,
            police_coverage: 9.0,
            water_coverage: 9.0,
            power_coverage: 9.0,
            park_share: 9.0,
            crime_safety: 9.0,
            industry_proximity: -9.0,
            road_noise: -9.0,
            condition: 9.0,
        };
        assert_eq!(land_value(&wild), MAX_LAND_VALUE);

        let mut worst = LandValueInput::NEUTRAL;
        worst.industry_proximity = 1.0;
        worst.road_noise = 1.0;
        worst.condition = 0.0;
        assert_eq!(land_value(&worst), MIN_LAND_VALUE);

        wild.school_coverage = f32::NAN;
        wild.condition = f32::NAN;
        let sanitized = wild.sanitized();
        assert_eq!(sanitized.school_coverage, 0.0);
        assert_eq!(sanitized.condition, 1.0);
        assert!(land_value(&wild) <= MAX_LAND_VALUE);
        assert!(land_value(&wild) >= MIN_LAND_VALUE);

        assert_eq!(clamp_land_value(f32::NAN), NEUTRAL_LAND_VALUE);
        assert_eq!(clamp_land_value(-5.0), MIN_LAND_VALUE);
        assert_eq!(clamp_land_value(5.0), MAX_LAND_VALUE);

        assert_eq!(monthly_rent(-10.0, 1.0, RentKind::Residential), 0.0);
        assert_eq!(monthly_rent(f32::NAN, 1.0, RentKind::Residential), 0.0);
        assert_eq!(monthly_rent(10.0, f32::NAN, RentKind::Residential), 0.0);
        assert_eq!(monthly_rent(f32::INFINITY, 1.0, RentKind::Residential), 0.0);
        assert_eq!(
            monthly_rent(MAX_AREA_M2 * 2.0, 9.0, RentKind::Business),
            f64::from(MAX_AREA_M2) * f64::from(MAX_LAND_VALUE) * BUSINESS_RENT_PER_M2_MONTH
        );
        // The clamp helper treats NaN as neutral; rent rejects it as non-finite.
        assert_eq!(clamp_land_value(f32::NAN), 1.0);
    }

    #[test]
    fn thirty_day_advance_is_deterministic() {
        let mut daily = store_with_placements();
        let mut once = store_with_placements();
        for _ in 0..30 {
            daily.advance(1.0);
        }
        once.advance(30.0);
        assert_eq!(daily, once);
        assert_eq!(daily.checksum(), once.checksum());
        assert_eq!(daily.elapsed_days(), 30.0);

        let mut replay = store_with_placements();
        replay.advance(30.0);
        assert_eq!(daily.to_json_pretty(), replay.to_json_pretty());

        // Stale clocks are ignored and large spans are capped.
        let before = daily.checksum();
        daily.advance(-1.0);
        daily.advance(0.0);
        daily.advance(f64::NAN);
        daily.advance(f64::INFINITY);
        assert_eq!(daily.elapsed_days(), 30.0);
        assert_eq!(daily.checksum(), before);
        daily.advance(MAX_ADVANCE_DAYS * 2.0);
        assert_eq!(daily.elapsed_days(), MAX_ADVANCE_DAYS);
    }

    #[test]
    fn cached_values_and_rents_refresh_on_input_change() {
        let mut store = store_with_placements();
        let original = *store.entry(7).expect("entry");
        assert_eq!(store.value_at(7), Some(land_value(&sample_input())));
        assert_eq!(
            store.rent_at(7),
            Some(monthly_rent(80.0, original.value, RentKind::Residential))
        );

        let mut improved = sample_input();
        improved.school_coverage = 1.0;
        improved.condition = 1.0;
        assert!(store.set_input(7, &improved));
        let updated = store.entry(7).expect("entry");
        assert!(updated.value > original.value);
        assert!(updated.rent > original.rent);
        assert!(!store.set_input(999, &improved));
        assert_eq!(store.count(), 2);
        assert!(store.remove_placement(3));
        assert!(!store.remove_placement(3));
        store.clear();
        assert!(store.is_empty());
        assert_eq!(store.elapsed_days(), 0.0);
    }

    #[test]
    fn neutral_save_bytes_are_unchanged() {
        let world = r#"{"format_version":1,"seed":2026,"placements":[]}"#;
        let empty = LandValueStore::new(2026);
        assert_eq!(
            empty.attach_to_world_save(world, 2026).expect("attach"),
            world
        );
        assert_eq!(LandValueStore::from_world_save(world, 2026), Ok(None));

        let mut cleared = store_with_placements();
        cleared.clear();
        assert!(cleared.is_empty());
        assert_eq!(
            cleared.attach_to_world_save(world, 2026).expect("attach"),
            world
        );

        // Advancing an empty cache still adds no object.
        let mut advanced = LandValueStore::new(2026);
        advanced.advance(30.0);
        assert_eq!(
            advanced.attach_to_world_save(world, 2026).expect("attach"),
            world
        );
    }

    #[test]
    fn save_round_trip_preserves_entries_and_checksum() {
        let store = store_with_placements();
        let json = store.to_json_pretty().expect("json");
        let loaded = LandValueStore::from_json(&json).expect("load");
        assert_eq!(loaded, store);
        assert_eq!(loaded.checksum(), store.checksum());

        let world = r#"{"format_version":1,"seed":2026,"placements":[]}"#;
        let attached = store.attach_to_world_save(world, 2026).expect("attach");
        assert!(attached.contains("\"land_values\""));
        let restored = LandValueStore::from_world_save(&attached, 2026)
            .expect("read")
            .expect("present");
        assert_eq!(restored, store);
        assert_eq!(restored.checksum(), store.checksum());

        // Placement-id order is canonical regardless of insertion order.
        let mut reversed = LandValueStore::new(2026);
        reversed
            .set_placement(3, 120.0, RentKind::Business, &{
                let mut business = sample_input();
                business.school_coverage = 0.4;
                business.industry_proximity = 0.3;
                business
            })
            .expect("business");
        reversed
            .set_placement(7, 80.0, RentKind::Residential, &sample_input())
            .expect("residential");
        assert_eq!(reversed.checksum(), store.checksum());
    }

    #[test]
    fn rejects_foreign_seed_malformed_json_and_bad_records() {
        let store = store_with_placements();
        let world = r#"{"format_version":1,"seed":2027,"placements":[]}"#;
        let error = store
            .attach_to_world_save(world, 2027)
            .expect_err("seed mismatch");
        assert_eq!(error.code(), "seed_mismatch");

        let attached = store.attach_to_world_save(world, 2026).expect("attach");
        assert_eq!(
            LandValueStore::from_world_save(&attached, 2027)
                .expect_err("seed mismatch")
                .code(),
            "seed_mismatch"
        );

        let mut value: serde_json::Value = serde_json::from_str(&attached).expect("value");
        value["land_values"]["entries"][0]["value"] = serde_json::json!(9.0);
        let bad =
            LandValueStore::from_world_save(&value.to_string(), 2026).expect_err("out of range");
        assert_eq!(bad.code(), "land_value_invalid");

        let mut duplicate: serde_json::Value =
            serde_json::from_str(&store.to_json_pretty().expect("json")).expect("value");
        let first = duplicate["entries"][0].clone();
        duplicate["entries"][1] = first;
        assert_eq!(
            LandValueStore::from_json(&duplicate.to_string())
                .expect_err("duplicate")
                .code(),
            "land_value_duplicate_placement"
        );

        assert!(LandValueStore::from_json("{}").is_err());
        assert!(LandValueStore::from_world_save("[]", 2026).is_err());

        let mut bad_area = store.clone();
        assert_eq!(
            bad_area
                .set_placement(11, f32::NAN, RentKind::Residential, &sample_input())
                .expect_err("bad area")
                .code(),
            "land_value_invalid"
        );
        assert_eq!(
            bad_area
                .set_placement(
                    i64::MAX as u64 + 1,
                    10.0,
                    RentKind::Residential,
                    &sample_input()
                )
                .expect_err("bad id")
                .code(),
            "land_value_invalid_placement_id"
        );
    }

    #[test]
    fn rent_kind_names_round_trip() {
        for kind in RentKind::ALL {
            let encoded = serde_json::to_string(&kind).expect("kind");
            assert!(encoded.contains(kind.as_str()));
            assert_eq!(RentKind::parse(kind.as_str()), Some(kind));
        }
        assert_eq!(RentKind::parse("commercial"), Some(RentKind::Business));
        assert_eq!(RentKind::parse("unknown"), None);
    }

    #[test]
    fn penalty_is_a_final_clamped_multiplier() {
        let mut input = sample_input();
        input.crime_safety = 0.6;
        let base = land_value(&input);
        assert_eq!(land_value(&input), base);
        assert_eq!(apply_land_value_penalty(base, 1.0), base);
        assert_eq!(land_value_with_penalty(&input, 1.0), base);
        assert_eq!(
            apply_land_value_penalty(base, f64::NAN),
            base,
            "non-finite penalty is neutral"
        );
        assert_eq!(apply_land_value_penalty(base, 2.0), base);
        assert_eq!(apply_land_value_penalty(base, -1.0), 0.0);
        let penalized = land_value_with_penalty(&input, 0.8);
        assert!(penalized < base);
        assert!((MIN_LAND_VALUE..=MAX_LAND_VALUE).contains(&penalized));
        assert_eq!(
            penalized.to_bits(),
            apply_land_value_penalty(base, 0.8).to_bits()
        );
        assert_eq!(
            apply_land_value_penalty(MAX_LAND_VALUE, 0.0),
            MIN_LAND_VALUE
        );
    }

    #[test]
    fn store_penalty_derivation_is_additive_and_survives_advance() {
        let mut store = store_with_placements();
        let before_json = store.to_json_pretty().expect("json");
        let entry = *store.entry(7).expect("entry");
        assert_eq!(store.penalized_value_at(7, 1.0), Some(entry.value));
        assert_eq!(store.penalized_rent_at(7, 1.0), Some(entry.rent));
        assert_eq!(store.penalized_value_at(99, 0.5), None);
        assert_eq!(store.penalized_rent_at(99, 0.5), None);

        let derived_value = store.penalized_value_at(7, 0.8).expect("derived");
        assert!(derived_value < entry.value);
        assert_eq!(
            derived_value.to_bits(),
            apply_land_value_penalty(entry.value, 0.8).to_bits()
        );
        let derived_rent = store.penalized_rent_at(7, 0.8).expect("derived rent");
        assert_eq!(
            derived_rent.to_bits(),
            monthly_rent(entry.area_m2, derived_value, entry.kind).to_bits()
        );
        assert!(derived_rent < entry.rent, "penalty lowers monthly rent too");

        // Neutral derivation is a no-op: no stored field or save byte changes.
        assert_eq!(store.to_json_pretty().expect("json"), before_json);
        // Advancing refreshes from cached inputs (preserving tracked safety)
        // while the external penalty remains derivable and unchanged.
        store.advance(30.0);
        let advanced = *store.entry(7).expect("entry");
        assert_eq!(advanced.input, entry.input);
        assert_eq!(advanced.value.to_bits(), entry.value.to_bits());
        assert_eq!(advanced.rent.to_bits(), entry.rent.to_bits());
        assert_eq!(
            store
                .penalized_value_at(7, 0.8)
                .expect("derived after advance")
                .to_bits(),
            derived_value.to_bits()
        );
        assert_eq!(
            store
                .penalized_rent_at(7, 0.8)
                .expect("derived rent after advance")
                .to_bits(),
            derived_rent.to_bits()
        );

        // Save schema v1 is untouched: a reload keeps the base entry and the
        // same derived value/rent when the same policy is supplied.
        let loaded =
            LandValueStore::from_json(&store.to_json_pretty().expect("json")).expect("roundtrip");
        assert_eq!(loaded, store);
        assert_eq!(loaded.checksum(), store.checksum());
        assert_eq!(loaded.penalized_value_at(7, 0.8), Some(derived_value));
        assert_eq!(loaded.penalized_rent_at(7, 0.8), Some(derived_rent));
    }
}
