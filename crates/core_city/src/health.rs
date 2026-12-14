//! Per-settlement sickness and clinic recovery.
//!
//! Phase 6 adds a small health layer on top of civic services. A settlement
//! records how many of its residents are ill, how healthy it is, and how many
//! workers are absent because of sickness. Clinic coverage lowers the illness
//! share; an uncovered settlement rises toward the uncovered share. A covered
//! settlement's health stat recovers, and an uncovered one decays.
//!
//! This is deliberately aggregate: one record per settlement, not one patient
//! record per citizen. Clinics, tiers, and capacity stay in
//! [`crate::services`]; this module only consumes the coverage share the caller
//! already resolved for each consumer.
//!
//! # Neutral saves
//!
//! A store is neutral while it has no elapsed days and no settlement records.
//! Advancing a neutral store is a no-op unless a clinic covers at least one
//! consumer: a world that never built healthcare keeps every legacy byte, so an
//! old save re-serializes identically when the health store is embedded with
//! `#[serde(default, skip_serializing_if = "HealthStore::is_neutral")]`.
//!
//! Every [`SettlementHealth`] field is also omitted at its neutral value, and
//! the settlement map itself is omitted while empty. A loaded legacy save
//! therefore stays byte-identical until the model actually records something.
//!
//! # Determinism
//!
//! The daily outbreak multiplier is an integer hash of the world seed, the
//! settlement id, and the simulated day. There is no clock, no RNG state, and no
//! transcendental math: the same seed and the same advance sequence produce
//! bit-identical states on every machine. Consumers are grouped in a canonical
//! `(settlement, id)` order before any `f64` accumulation, so input order does
//! not change the result.

use std::collections::BTreeMap;
use std::error::Error;
use std::fmt;

use serde::{Deserialize, Serialize};

use crate::named::mix64;

/// Current health save format.
pub const HEALTH_FORMAT_VERSION: u16 = 1;

/// Maximum settlements with recorded health in one save.
pub const MAX_HEALTH_SETTLEMENTS: usize = 1_000;

/// Largest accepted one-step advance, in game days.
pub const MAX_ADVANCE_DAYS: f64 = 3_650.0;

/// Largest accepted accumulated simulated time, in game days.
pub const MAX_ELAPSED_DAYS: f64 = 1_000_000.0;

/// Settlement id used for consumers outside every settlement.
///
/// Real settlement ids start at `1`, so `0` is the deterministic bucket for
/// unassigned buildings.
pub const UNASSIGNED_SETTLEMENT: u64 = 0;

/// Sick share of residents with no clinic coverage.
pub const UNCOVERED_SICK_SHARE: f64 = 0.06;

/// Sick share of residents with full clinic coverage.
pub const COVERED_SICK_SHARE: f64 = 0.01;

/// Share of the gap to the daily target that closes per game day.
pub const SICKNESS_RESPONSE_PER_DAY: f64 = 0.25;

/// Health regained per game day at full clinic coverage.
pub const HEALTH_RECOVERY_PER_DAY: f64 = 0.02;

/// Health lost per game day without clinic coverage.
pub const HEALTH_DECAY_PER_DAY: f64 = 0.01;

/// Smallest daily outbreak multiplier.
pub const MIN_OUTBREAK_FACTOR: f64 = 0.75;

/// Largest daily outbreak multiplier.
pub const MAX_OUTBREAK_FACTOR: f64 = 1.25;

/// Precision kept for a stored coverage share.
///
/// Quantizing keeps every saved float short enough that a JSON round-trip is
/// exact without enabling `serde_json`'s slower `float_roundtrip` parser.
const COVERAGE_SCALE: f64 = 10_000.0;

/// Precision kept for a stored health stat.
const HEALTH_SCALE: f64 = 1_000_000.0;

/// Precision kept for a stored sick-resident count.
const SICK_SCALE: f64 = 1_000_000.0;

/// Round a value to `scale` fractional steps.
///
/// The sickness model never needs more precision than the save reports, and a
/// short decimal keeps the serialized value bit-stable on load.
fn quantize(value: f64, scale: f64) -> f64 {
    (value * scale).round() / scale
}

fn is_zero_f64(value: &f64) -> bool {
    *value == 0.0
}

fn is_zero_u64(value: &u64) -> bool {
    *value == 0
}

fn is_full_health(value: &f64) -> bool {
    *value == 1.0
}

fn full_health() -> f64 {
    1.0
}

/// One completed building that consumes healthcare.
///
/// `id` is the stable placement id, used for both callbacks in
/// [`HealthStore::advance`]. `residents` and `workers` are the aggregate values
/// from the last household tick.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct HealthConsumer {
    /// Placement id.
    pub id: u64,
    /// Residents currently living here.
    pub residents: u32,
    /// Workers assigned here in the last household tick.
    pub workers: u32,
}

impl HealthConsumer {
    /// A consumer with residents and workers.
    #[must_use]
    pub const fn new(id: u64, residents: u32, workers: u32) -> Self {
        Self {
            id,
            residents,
            workers,
        }
    }
}

/// Persisted sickness and health for one settlement.
///
/// Every field is omitted from JSON at its neutral value: `covered`, `residents`,
/// `workers`, `sick`, and `absent_workers` at `0`, and `health` at `1.0`. The
/// default therefore serializes as `{}`, and a save that never recorded health
/// data stays byte-identical.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct SettlementHealth {
    /// Clinic coverage share, `0.0..=1.0`.
    #[serde(default, skip_serializing_if = "is_zero_f64")]
    pub covered: f64,
    /// Residents counted in the last advance.
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    pub residents: u64,
    /// Workers counted in the last advance.
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    pub workers: u64,
    /// Sick residents counted in the last advance.
    #[serde(default, skip_serializing_if = "is_zero_f64")]
    pub sick: f64,
    /// Health stat, `0.0..=1.0`; `1.0` is full health.
    #[serde(default = "full_health", skip_serializing_if = "is_full_health")]
    pub health: f64,
    /// Workers absent from work because they are sick.
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    pub absent_workers: u64,
}

impl SettlementHealth {
    /// No sickness, full health, and no recorded population.
    pub const NEUTRAL: Self = Self {
        covered: 0.0,
        residents: 0,
        workers: 0,
        sick: 0.0,
        health: 1.0,
        absent_workers: 0,
    };

    /// Whether every field is still at its neutral value.
    #[must_use]
    pub fn is_neutral(&self) -> bool {
        self.covered == 0.0
            && self.residents == 0
            && self.workers == 0
            && self.sick == 0.0
            && self.health == 1.0
            && self.absent_workers == 0
    }

    /// Illness share of residents, `0.0..=1.0`; `0.0` with no residents.
    #[must_use]
    pub fn illness_rate(&self) -> f64 {
        if self.residents == 0 {
            0.0
        } else {
            (self.sick / self.residents as f64).clamp(0.0, 1.0)
        }
    }

    /// Public report for this settlement.
    #[must_use]
    pub fn state(&self) -> HealthState {
        HealthState {
            covered: self.covered,
            sick: self.sick,
            sick_share: self.illness_rate(),
            health: self.health,
            absent_workers: self.absent_workers,
        }
    }
}

impl Default for SettlementHealth {
    fn default() -> Self {
        Self::NEUTRAL
    }
}

/// Public health report for one settlement.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct HealthState {
    /// Clinic coverage share, `0.0..=1.0`.
    pub covered: f64,
    /// Sick residents.
    pub sick: f64,
    /// Sick share of residents, `0.0..=1.0`.
    pub sick_share: f64,
    /// Health stat, `0.0..=1.0`.
    pub health: f64,
    /// Workers absent from work because they are sick.
    pub absent_workers: u64,
}

impl HealthState {
    /// Neutral state: no coverage, no sickness, full health.
    pub const NEUTRAL: Self = Self {
        covered: 0.0,
        sick: 0.0,
        sick_share: 0.0,
        health: 1.0,
        absent_workers: 0,
    };
}

impl Default for HealthState {
    fn default() -> Self {
        Self::NEUTRAL
    }
}

/// One full pass of the sickness model.
#[derive(Debug, Clone, PartialEq)]
pub struct HealthReport {
    /// Whether the model ran; `false` for a neutral no-op.
    pub active: bool,
    /// Per-settlement states, in settlement-id order.
    pub states: BTreeMap<u64, HealthState>,
    /// Total residents counted.
    pub residents: u64,
    /// Total sick residents.
    pub sick: f64,
    /// Sick share of residents, `0.0..=1.0`.
    pub sick_share: f64,
    /// Resident-weighted mean health; `1.0` with no residents.
    pub health: f64,
    /// Total absent workers.
    pub absent_workers: u64,
}

impl HealthReport {
    /// A neutral report: the model did not run and nothing was recorded.
    #[must_use]
    pub const fn neutral() -> Self {
        Self {
            active: false,
            states: BTreeMap::new(),
            residents: 0,
            sick: 0.0,
            sick_share: 0.0,
            health: 1.0,
            absent_workers: 0,
        }
    }
}

impl Default for HealthReport {
    fn default() -> Self {
        Self::neutral()
    }
}

/// Deterministic per-settlement sickness runtime.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct HealthStore {
    /// Save format version.
    pub format_version: u16,
    /// World seed this store belongs to.
    pub seed: u64,
    /// Simulated game days advanced while the model was active.
    ///
    /// Omitted from JSON while zero, so an untouched store keeps its bytes.
    #[serde(default, skip_serializing_if = "is_zero_f64")]
    pub elapsed_days: f64,
    /// Recorded settlement health, keyed by settlement id; `0` is unassigned.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub settlements: BTreeMap<u64, SettlementHealth>,
}

impl HealthStore {
    /// Create an empty store for a seed.
    #[must_use]
    pub fn new(seed: u64) -> Self {
        Self {
            format_version: HEALTH_FORMAT_VERSION,
            seed,
            elapsed_days: 0.0,
            settlements: BTreeMap::new(),
        }
    }

    /// Whether the store has no elapsed days and no settlement records.
    ///
    /// A neutral store contributes no fields to a parent save; embed it with
    /// `#[serde(default, skip_serializing_if = "HealthStore::is_neutral")]`.
    #[must_use]
    pub fn is_neutral(&self) -> bool {
        self.elapsed_days == 0.0 && self.settlements.is_empty()
    }

    /// Recorded state for one settlement.
    #[must_use]
    pub fn settlement(&self, settlement: u64) -> Option<&SettlementHealth> {
        self.settlements.get(&settlement)
    }

    /// Recorded state for one settlement, mutable.
    ///
    /// This is the repair/test seam: normal updates go through [`Self::advance`].
    #[must_use]
    pub fn settlement_mut(&mut self, settlement: u64) -> Option<&mut SettlementHealth> {
        self.settlements.get_mut(&settlement)
    }

    /// Public state for one settlement; neutral when none is recorded.
    #[must_use]
    pub fn state(&self, settlement: u64) -> HealthState {
        self.settlements
            .get(&settlement)
            .map_or(HealthState::NEUTRAL, SettlementHealth::state)
    }

    /// Every recorded settlement state, in settlement-id order.
    #[must_use]
    pub fn states(&self) -> BTreeMap<u64, HealthState> {
        self.settlements
            .iter()
            .map(|(&id, health)| (id, health.state()))
            .collect()
    }

    /// Aggregate report over every recorded settlement.
    #[must_use]
    pub fn report(&self) -> HealthReport {
        let mut states = BTreeMap::new();
        let mut residents = 0_u64;
        let mut sick = 0.0_f64;
        let mut health_sum = 0.0_f64;
        let mut absent_workers = 0_u64;
        for (&id, entry) in &self.settlements {
            let state = entry.state();
            states.insert(id, state);
            residents = residents.saturating_add(entry.residents);
            sick += state.sick;
            health_sum += state.health * entry.residents as f64;
            absent_workers = absent_workers.saturating_add(state.absent_workers);
        }
        let health = if residents == 0 {
            1.0
        } else {
            health_sum / residents as f64
        };
        HealthReport {
            active: !self.is_neutral(),
            states,
            residents,
            sick,
            sick_share: if residents == 0 {
                0.0
            } else {
                sick / residents as f64
            },
            health,
            absent_workers,
        }
    }

    /// Advance the sickness model by `days` game days.
    ///
    /// Each consumer is attributed with `settlement_of(id)`; a `None` lands in
    /// [`UNASSIGNED_SETTLEMENT`]. `clinic_coverage(id)` returns that consumer's
    /// clinic coverage share, `0.0..=1.0`.
    ///
    /// For every settlement with consumers, the illness share moves
    /// [`SICKNESS_RESPONSE_PER_DAY`] of the way toward a daily target: the
    /// uncovered share at zero coverage, the covered share at full coverage,
    /// multiplied by a deterministic outbreak factor from the seed, settlement,
    /// and day. Health recovers [`HEALTH_RECOVERY_PER_DAY`] at full coverage and
    /// decays [`HEALTH_DECAY_PER_DAY`] without it. Sick workers are reported
    /// absent so another system can pause their output.
    ///
    /// A neutral store with no clinic coverage anywhere is left untouched and
    /// reports [`HealthReport::neutral`]. A zero-day advance is also a no-op.
    ///
    /// # Errors
    ///
    /// [`HealthError::Invalid`] when `days` is not finite or outside
    /// `0.0..=MAX_ADVANCE_DAYS`, when a coverage is not finite or outside
    /// `0.0..=1.0`, or when a settlement id is above `i64::MAX`.
    /// [`HealthError::TooManySettlements`] when a new settlement would exceed
    /// [`MAX_HEALTH_SETTLEMENTS`].
    ///
    /// # Examples
    ///
    /// ```
    /// use core_city::health::{HealthConsumer, HealthStore};
    ///
    /// let consumers = [HealthConsumer::new(1, 100, 50)];
    /// let mut store = HealthStore::new(2026);
    /// let report = store
    ///     .advance(1.0, &consumers, |_| 1.0, |_| Some(1))
    ///     .expect("advance");
    ///
    /// assert!(report.active);
    /// assert!(store.state(1).sick > 0.0);
    /// assert_eq!(store.state(1).absent_workers, 0);
    /// ```
    pub fn advance<C, S>(
        &mut self,
        days: f64,
        consumers: &[HealthConsumer],
        clinic_coverage: C,
        settlement_of: S,
    ) -> Result<HealthReport, HealthError>
    where
        C: Fn(u64) -> f64,
        S: Fn(u64) -> Option<u64>,
    {
        if !days.is_finite() || !(0.0..=MAX_ADVANCE_DAYS).contains(&days) {
            return Err(HealthError::Invalid("advance days"));
        }

        let mut contributions = Vec::with_capacity(consumers.len());
        for consumer in consumers {
            let coverage = clinic_coverage(consumer.id);
            if !coverage.is_finite() || !(0.0..=1.0).contains(&coverage) {
                return Err(HealthError::Invalid("clinic coverage"));
            }
            let settlement = settlement_of(consumer.id).unwrap_or(UNASSIGNED_SETTLEMENT);
            if settlement > i64::MAX as u64 {
                return Err(HealthError::Invalid("settlement id is above i64::MAX"));
            }
            contributions.push(Contribution {
                settlement,
                id: consumer.id,
                residents: consumer.residents,
                workers: consumer.workers,
                coverage,
            });
        }

        // Canonical order before any float accumulation. The full key makes
        // duplicate ids deterministic too.
        contributions.sort_unstable_by_key(|entry| {
            (
                entry.settlement,
                entry.id,
                entry.residents,
                entry.workers,
                entry.coverage.to_bits(),
            )
        });

        if days == 0.0 {
            return Ok(self.report());
        }

        let covered_anywhere = contributions.iter().any(|entry| entry.coverage > 0.0)
            || self.settlements.values().any(|entry| entry.covered > 0.0);
        if !covered_anywhere && self.is_neutral() {
            return Ok(HealthReport::neutral());
        }

        self.elapsed_days = (self.elapsed_days + days).min(MAX_ELAPSED_DAYS);
        let day = self.elapsed_days.floor() as u64;

        let response = (SICKNESS_RESPONSE_PER_DAY * days).clamp(0.0, 1.0);
        let mut start = 0;
        while start < contributions.len() {
            let settlement = contributions[start].settlement;
            let mut end = start;
            let mut residents = 0_u64;
            let mut workers = 0_u64;
            let mut coverage_weight = 0.0_f64;
            while end < contributions.len() && contributions[end].settlement == settlement {
                let entry = &contributions[end];
                residents = residents.saturating_add(u64::from(entry.residents));
                workers = workers.saturating_add(u64::from(entry.workers));
                coverage_weight += f64::from(entry.residents) * entry.coverage;
                end += 1;
            }
            start = end;

            if residents == 0 && workers == 0 {
                continue;
            }
            if !self.settlements.contains_key(&settlement)
                && self.settlements.len() >= MAX_HEALTH_SETTLEMENTS
            {
                return Err(HealthError::TooManySettlements(self.settlements.len()));
            }

            let covered = if residents == 0 {
                0.0
            } else {
                quantize(
                    (coverage_weight / residents as f64).clamp(0.0, 1.0),
                    COVERAGE_SCALE,
                )
            };
            let entry = self
                .settlements
                .entry(settlement)
                .or_insert(SettlementHealth::NEUTRAL);
            let previous_rate = entry.illness_rate();
            entry.covered = covered;
            entry.residents = residents;
            entry.workers = workers;

            let outbreak = outbreak_factor(self.seed, settlement, day);
            let target = (COVERED_SICK_SHARE
                + (UNCOVERED_SICK_SHARE - COVERED_SICK_SHARE) * (1.0 - covered))
                * outbreak;
            let rate = (previous_rate + (target - previous_rate) * response).clamp(0.0, 1.0);
            entry.sick = quantize(rate * residents as f64, SICK_SCALE);
            entry.absent_workers = ((rate * workers as f64).round() as u64).min(workers);

            if residents > 0 {
                let health_delta = if covered > 0.0 {
                    HEALTH_RECOVERY_PER_DAY * covered * days
                } else {
                    -(HEALTH_DECAY_PER_DAY * days)
                };
                entry.health =
                    quantize((entry.health + health_delta).clamp(0.0, 1.0), HEALTH_SCALE);
            }
        }

        Ok(self.report())
    }

    /// Serialize as pretty JSON.
    pub fn to_json_pretty(&self) -> Result<String, HealthError> {
        Ok(serde_json::to_string_pretty(self)?)
    }

    /// Parse and validate a health save.
    pub fn from_json(json: &str) -> Result<Self, HealthError> {
        let store: Self = serde_json::from_str(json)?;
        store.validate()?;
        Ok(store)
    }

    /// Validate every range and state invariant.
    ///
    /// # Errors
    ///
    /// [`HealthError::UnsupportedVersion`] for a foreign format version,
    /// [`HealthError::TooManySettlements`] above the cap, and
    /// [`HealthError::Invalid`] for a non-finite or out-of-range value.
    pub fn validate(&self) -> Result<(), HealthError> {
        if self.format_version != HEALTH_FORMAT_VERSION {
            return Err(HealthError::UnsupportedVersion(self.format_version));
        }
        if !self.elapsed_days.is_finite() || !(0.0..=MAX_ELAPSED_DAYS).contains(&self.elapsed_days)
        {
            return Err(HealthError::Invalid("elapsed days"));
        }
        if self.settlements.len() > MAX_HEALTH_SETTLEMENTS {
            return Err(HealthError::TooManySettlements(self.settlements.len()));
        }
        for (&id, entry) in &self.settlements {
            if id > i64::MAX as u64 {
                return Err(HealthError::Invalid("settlement id is above i64::MAX"));
            }
            if !entry.covered.is_finite() || !(0.0..=1.0).contains(&entry.covered) {
                return Err(HealthError::Invalid("settlement coverage"));
            }
            if !entry.health.is_finite() || !(0.0..=1.0).contains(&entry.health) {
                return Err(HealthError::Invalid("settlement health"));
            }
            if !entry.sick.is_finite() || entry.sick < 0.0 || entry.sick > entry.residents as f64 {
                return Err(HealthError::Invalid("settlement sick residents"));
            }
            if entry.absent_workers > entry.workers {
                return Err(HealthError::Invalid("settlement absent workers"));
            }
        }
        Ok(())
    }

    /// FNV-1a checksum over the compact JSON.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let json = serde_json::to_vec(self).expect("health always serializes");
        let mut hash = 0xcbf2_9ce4_8422_2325_u64;
        for byte in json {
            hash ^= u64::from(byte);
            hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
        }
        hash
    }
}

impl Default for HealthStore {
    fn default() -> Self {
        Self::new(0)
    }
}

#[derive(Debug, Clone, Copy)]
struct Contribution {
    settlement: u64,
    id: u64,
    residents: u32,
    workers: u32,
    coverage: f64,
}

/// Deterministic daily outbreak multiplier for one settlement and day.
///
/// The result is within `MIN_OUTBREAK_FACTOR..=MAX_OUTBREAK_FACTOR` and uses
/// only integer arithmetic plus one division, so it is identical on every
/// platform.
fn outbreak_factor(seed: u64, settlement: u64, day: u64) -> f64 {
    let hash = mix64(
        seed ^ settlement.wrapping_mul(0x9e37_79b9_7f4a_7c15)
            ^ day.wrapping_mul(0xd1b5_4a32_d192_ed03),
    );
    let roll = (hash % 1001) as f64 / 1000.0;
    MIN_OUTBREAK_FACTOR + (MAX_OUTBREAK_FACTOR - MIN_OUTBREAK_FACTOR) * roll
}

/// Errors returned by the health store.
#[derive(Debug)]
pub enum HealthError {
    /// JSON parse/serialize error.
    Json(serde_json::Error),
    /// Unsupported save version.
    UnsupportedVersion(u16),
    /// A range or state invariant failed.
    Invalid(&'static str),
    /// Too many recorded settlements for one save.
    TooManySettlements(usize),
}

impl fmt::Display for HealthError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Json(error) => write!(formatter, "health JSON error: {error}"),
            Self::UnsupportedVersion(version) => {
                write!(formatter, "unsupported health version {version}")
            }
            Self::Invalid(message) => write!(formatter, "invalid health: {message}"),
            Self::TooManySettlements(count) => write!(
                formatter,
                "health has {count} settlements; limit is {MAX_HEALTH_SETTLEMENTS}"
            ),
        }
    }
}

impl Error for HealthError {}

impl From<serde_json::Error> for HealthError {
    fn from(error: serde_json::Error) -> Self {
        Self::Json(error)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SEED: u64 = 2026;

    fn consumer(id: u64, residents: u32, workers: u32) -> HealthConsumer {
        HealthConsumer::new(id, residents, workers)
    }

    fn advance_days<C, S>(
        store: &mut HealthStore,
        days: u32,
        consumers: &[HealthConsumer],
        coverage: C,
        settlement: S,
    ) where
        C: Fn(u64) -> f64,
        S: Fn(u64) -> Option<u64>,
    {
        for _ in 0..days {
            store
                .advance(1.0, consumers, &coverage, &settlement)
                .expect("advance");
        }
    }

    #[test]
    fn a_fresh_store_is_neutral() {
        let store = HealthStore::new(SEED);
        assert!(store.is_neutral());
        assert_eq!(store.state(1), HealthState::NEUTRAL);
        assert!(store.states().is_empty());
        assert_eq!(
            serde_json::to_string(&store).expect("json"),
            r#"{"format_version":1,"seed":2026}"#
        );
    }

    #[test]
    fn no_clinic_is_a_neutral_no_op() {
        let consumers = [
            consumer(10, 120, 60),
            consumer(11, 40, 10),
            consumer(12, 0, 5),
        ];
        let mut store = HealthStore::new(SEED);
        let report = store
            .advance(30.0, &consumers, |_| 0.0, |_| Some(1))
            .expect("advance");

        assert_eq!(report, HealthReport::neutral());
        assert!(store.is_neutral());
        assert_eq!(store.elapsed_days, 0.0);
        assert!(store.settlements.is_empty());
        assert_eq!(store.state(1), HealthState::NEUTRAL);
        // A legacy parent save stays byte-identical.
        assert_eq!(
            serde_json::to_string(&store).expect("json"),
            r#"{"format_version":1,"seed":2026}"#
        );
    }

    #[test]
    fn coverage_lowers_sickness_and_absence() {
        // Settlement 1 is fully covered, settlement 2 has no coverage. The
        // covered clinic activates the model, so the uncovered settlement
        // rises instead of staying neutral.
        let consumers = [consumer(10, 100, 50), consumer(20, 100, 50)];
        let mut covered = HealthStore::new(SEED);
        let mut uncovered = HealthStore::new(SEED);
        advance_days(
            &mut covered,
            30,
            &consumers,
            |id| if id == 10 { 1.0 } else { 0.0 },
            |id| Some(if id == 10 { 1 } else { 2 }),
        );
        advance_days(
            &mut uncovered,
            30,
            &consumers,
            |_| 0.0,
            |id| Some(if id == 10 { 1 } else { 2 }),
        );

        let covered_state = covered.state(1);
        let uncovered_state = covered.state(2);
        assert!(covered_state.covered > 0.99);
        assert_eq!(uncovered_state.covered, 0.0);
        assert!(covered_state.sick < uncovered_state.sick);
        assert!(covered_state.sick_share < uncovered_state.sick_share);
        assert!(covered_state.sick_share < COVERED_SICK_SHARE * MAX_OUTBREAK_FACTOR);
        assert!(uncovered_state.sick_share > COVERED_SICK_SHARE * MAX_OUTBREAK_FACTOR);
        // Sickness drives absence.
        assert!(covered_state.absent_workers < uncovered_state.absent_workers);
        // Health recovers under coverage and decays without it.
        assert!(covered_state.health > uncovered_state.health);
        assert!(uncovered_state.health < 1.0);

        // The same covered/uncovered ordering holds over a single 30-day step.
        let mut bulk = HealthStore::new(SEED);
        let report = bulk
            .advance(
                30.0,
                &consumers,
                |id| if id == 10 { 1.0 } else { 0.0 },
                |id| Some(if id == 10 { 1 } else { 2 }),
            )
            .expect("advance");
        assert!(report.active);
        assert!(report.states[&1].sick < report.states[&2].sick);
    }

    #[test]
    fn health_recovers_under_coverage_and_decays_without() {
        let consumers = [consumer(10, 100, 40)];
        let seeded = SettlementHealth {
            covered: 0.0,
            residents: 100,
            workers: 40,
            sick: 4.0,
            health: 0.5,
            absent_workers: 2,
        };

        let mut recovering = HealthStore::new(SEED);
        recovering.settlements.insert(1, seeded);
        advance_days(&mut recovering, 10, &consumers, |_| 1.0, |_| Some(1));
        let recovered = recovering.state(1);
        assert!(recovered.health > 0.5);
        assert!((recovered.health - 0.7).abs() < 1e-9);

        let mut decaying = HealthStore::new(SEED);
        decaying.settlements.insert(1, seeded);
        advance_days(&mut decaying, 10, &consumers, |_| 0.0, |_| Some(1));
        let decayed = decaying.state(1);
        assert!(decayed.health < 0.5);
        assert!((decayed.health - 0.4).abs() < 1e-9);
        // Without coverage the illness share rises, not falls.
        assert!(decayed.sick_share > seeded.illness_rate());
    }

    #[test]
    fn a_zero_day_advance_is_a_no_op() {
        let consumers = [consumer(10, 100, 40)];
        let mut store = HealthStore::new(SEED);
        let report = store
            .advance(0.0, &consumers, |_| 1.0, |_| Some(1))
            .expect("advance");
        assert!(!report.active);
        assert!(store.is_neutral());
        assert_eq!(store.report(), HealthReport::neutral());
    }

    #[test]
    fn advance_is_deterministic_over_30_days() {
        let consumers = [
            consumer(10, 80, 30),
            consumer(11, 40, 12),
            consumer(20, 120, 70),
        ];
        let run = || {
            let mut store = HealthStore::new(11);
            for _ in 0..30 {
                store
                    .advance(
                        1.0,
                        &consumers,
                        |id| if id < 20 { 0.75 } else { 0.1 },
                        |id| Some(if id < 20 { 1 } else { 2 }),
                    )
                    .expect("advance");
            }
            store
        };
        let first = run();
        let second = run();
        assert_eq!(first, second);
        assert_eq!(first.states(), second.states());
        assert_eq!(first.checksum(), second.checksum());

        // A different seed changes the outbreak factors, so the same advance
        // sequence lands on different states.
        let mut other = HealthStore::new(12);
        for _ in 0..30 {
            other
                .advance(
                    1.0,
                    &consumers,
                    |id| if id < 20 { 0.75 } else { 0.1 },
                    |id| Some(if id < 20 { 1 } else { 2 }),
                )
                .expect("advance");
        }
        assert_ne!(first.states(), other.states());
    }

    #[test]
    fn outbreak_factors_are_pinned_and_bounded() {
        assert!((outbreak_factor(SEED, 1, 1) - 1.1865).abs() < 1e-9);
        assert!((outbreak_factor(SEED, 1, 30) - 0.9705).abs() < 1e-9);
        assert!((outbreak_factor(SEED, 2, 1) - 1.202).abs() < 1e-9);
        assert!((outbreak_factor(SEED, 0, 1) - 0.9055).abs() < 1e-9);
        for seed in [0, 1, 7, SEED] {
            for settlement in [0, 1, 2, 99] {
                for day in [0, 1, 29, 30, 365] {
                    let factor = outbreak_factor(seed, settlement, day);
                    assert!((MIN_OUTBREAK_FACTOR..=MAX_OUTBREAK_FACTOR).contains(&factor));
                }
            }
        }
    }

    #[test]
    fn json_round_trip_and_checksum() {
        let consumers = [consumer(10, 100, 50), consumer(20, 60, 20)];
        let mut store = HealthStore::new(SEED);
        advance_days(
            &mut store,
            30,
            &consumers,
            |id| if id == 10 { 1.0 } else { 0.25 },
            |id| Some(if id == 10 { 1 } else { 2 }),
        );
        assert!(!store.is_neutral());

        let json = store.to_json_pretty().expect("json");
        let decoded = HealthStore::from_json(&json).expect("decode");
        assert_eq!(decoded, store);
        assert_eq!(decoded.checksum(), store.checksum());
        assert_eq!(decoded.states(), store.states());
    }

    #[test]
    fn legacy_parent_saves_stay_byte_identical() {
        #[derive(Debug, Serialize, Deserialize)]
        struct ParentSave {
            format_version: u16,
            seed: u64,
            #[serde(default, skip_serializing_if = "HealthStore::is_neutral")]
            health: HealthStore,
        }

        const LEGACY: &str = "{\n  \"format_version\": 1,\n  \"seed\": 2026\n}";
        let decoded: ParentSave = serde_json::from_str(LEGACY).expect("legacy decode");
        assert!(decoded.health.is_neutral());
        assert_eq!(
            serde_json::to_string_pretty(&decoded).expect("json"),
            LEGACY
        );

        // Advancing with no clinic keeps the parent save neutral and identical.
        let consumers = [consumer(10, 100, 50)];
        let mut unchanged = decoded.health;
        unchanged
            .advance(30.0, &consumers, |_| 0.0, |_| Some(1))
            .expect("advance");
        let unchanged = ParentSave {
            format_version: 1,
            seed: 2026,
            health: unchanged,
        };
        assert_eq!(
            serde_json::to_string_pretty(&unchanged).expect("json"),
            LEGACY
        );

        // Once a clinic covers someone, the health block is written.
        let mut active = HealthStore::new(SEED);
        active
            .advance(1.0, &consumers, |_| 1.0, |_| Some(1))
            .expect("advance");
        let active = ParentSave {
            format_version: 1,
            seed: 2026,
            health: active,
        };
        let json = serde_json::to_string_pretty(&active).expect("json");
        assert!(json.contains("\"health\""));
        assert!(json.contains("\"settlements\""));
    }

    #[test]
    fn unassigned_consumers_use_the_zero_bucket() {
        let consumers = [consumer(10, 50, 20)];
        let mut store = HealthStore::new(SEED);
        store
            .advance(1.0, &consumers, |_| 1.0, |_| None)
            .expect("advance");
        assert!(store.state(UNASSIGNED_SETTLEMENT).sick > 0.0);
        assert_eq!(store.settlement(1), None);
    }

    #[test]
    fn validate_rejects_out_of_range_state() {
        let mut store = HealthStore::new(SEED);
        store.settlements.insert(
            1,
            SettlementHealth {
                covered: 0.5,
                residents: 10,
                workers: 5,
                sick: 1.0,
                health: 0.9,
                absent_workers: 1,
            },
        );
        store.validate().expect("valid");

        for mutate in [
            |entry: &mut SettlementHealth| entry.covered = 1.5,
            |entry: &mut SettlementHealth| entry.health = -0.1,
            |entry: &mut SettlementHealth| entry.sick = 11.0,
            |entry: &mut SettlementHealth| entry.absent_workers = 6,
            |entry: &mut SettlementHealth| entry.sick = f64::NAN,
        ] {
            let mut broken = store.clone();
            mutate(broken.settlements.get_mut(&1).expect("entry"));
            assert!(broken.validate().is_err());
        }

        let mut foreign = store.clone();
        foreign.format_version = HEALTH_FORMAT_VERSION + 1;
        assert!(matches!(
            foreign.validate(),
            Err(HealthError::UnsupportedVersion(_))
        ));
        let json = serde_json::to_string(&foreign).expect("json");
        assert!(matches!(
            HealthStore::from_json(&json),
            Err(HealthError::UnsupportedVersion(_))
        ));
    }

    #[test]
    fn validate_rejects_too_many_settlements() {
        let mut store = HealthStore::new(SEED);
        for id in 1..=(MAX_HEALTH_SETTLEMENTS as u64 + 1) {
            store.settlements.insert(id, SettlementHealth::NEUTRAL);
        }
        assert!(matches!(
            store.validate(),
            Err(HealthError::TooManySettlements(_))
        ));

        let consumers = [consumer(1, 10, 1)];
        let mut advancing = HealthStore::new(SEED);
        advancing.settlements = store.settlements.clone();
        let error = advancing
            .advance(1.0, &consumers, |_| 1.0, |_| Some(10_000))
            .expect_err("settlement cap");
        assert!(matches!(error, HealthError::TooManySettlements(_)));
    }

    #[test]
    fn advance_rejects_invalid_input() {
        let consumers = [consumer(10, 10, 1)];
        for days in [-1.0, f64::NAN, f64::INFINITY, MAX_ADVANCE_DAYS + 1.0] {
            let mut store = HealthStore::new(SEED);
            assert!(store
                .advance(days, &consumers, |_| 1.0, |_| Some(1))
                .is_err());
            assert!(store.is_neutral());
        }
        for coverage in [-0.1, 1.1, f64::NAN, f64::INFINITY] {
            let mut store = HealthStore::new(SEED);
            assert!(store
                .advance(1.0, &consumers, |_| coverage, |_| Some(1))
                .is_err());
            assert!(store.is_neutral());
        }
        let mut store = HealthStore::new(SEED);
        assert!(store
            .advance(1.0, &consumers, |_| 1.0, |_| Some(i64::MAX as u64 + 1))
            .is_err());
    }

    #[test]
    fn neutral_fields_are_omitted_from_json() {
        let mut store = HealthStore::new(SEED);
        store.elapsed_days = 12.0;
        store.settlements.insert(1, SettlementHealth::NEUTRAL);
        let json = serde_json::to_string(&store).expect("json");
        assert_eq!(
            json,
            r#"{"format_version":1,"seed":2026,"elapsed_days":12.0,"settlements":{"1":{}}}"#
        );
        let decoded = HealthStore::from_json(&json).expect("decode");
        assert_eq!(decoded, store);
    }

    #[test]
    fn input_order_does_not_change_the_result() {
        let consumers = [
            consumer(10, 100, 50),
            consumer(20, 60, 20),
            consumer(30, 30, 30),
        ];
        let advance = |consumers: &[HealthConsumer]| {
            let mut store = HealthStore::new(SEED);
            for _ in 0..15 {
                store
                    .advance(
                        1.0,
                        consumers,
                        |id| if id == 20 { 0.5 } else { 0.0 },
                        |id| Some(if id == 10 { 1 } else { 2 }),
                    )
                    .expect("advance");
            }
            store
        };
        let forward = advance(&consumers);
        let reversed = advance(&consumers.iter().rev().copied().collect::<Vec<_>>());
        assert_eq!(forward, reversed);
        assert_eq!(forward.states(), reversed.states());
    }
}
