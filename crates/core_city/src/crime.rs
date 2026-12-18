//! Crime and police coverage.
//!
//! Crime is modeled as an aggregate per settlement. A settlement's pressure
//! rises with the population density of its completed consumers and with an
//! unemployment proxy (residents without a workplace), and falls with the
//! police coverage the caller supplies. [`CrimeState::rate`] relaxes toward the
//! pressure target over [`CRIME_RATE_ADJUST_DAYS`]; [`CrimeState::safety`]
//! follows the rate more slowly over [`CRIME_SAFETY_ADJUST_DAYS`], so safety
//! recovers after coverage improves.
//!
//! # Neutral behavior
//!
//! When no police site exists for a settlement, its coverage is `0`. The store
//! then does not create a key and does not touch an existing one: an empty
//! store adds no `settlements` field to the JSON and advances no `day`. This
//! keeps saves without police byte-identical to older saves. The effect
//! helpers [`CrimeState::tax_penalty`] and
//! [`CrimeState::land_value_penalty`] return exactly `1.0` in the same neutral
//! case.
//!
//! # Determinism
//!
//! The model uses only fixed-order `f64` arithmetic and an integer hash over
//! the world seed, settlement id, and day. There is no wall clock, RNG, or
//! transcendental function. Consumers are grouped in ascending settlement id
//! and the per-settlement totals are integers, so the result does not depend on
//! consumer input order.
//!
//! # Status
//!
//! The local bridge wires the aggregate state, crime ticks, and the read-only
//! per-settlement breakdown; the economy tick and authoritative server are not
//! wired yet. The effect helpers are exposed for that later integration.

use std::collections::{BTreeMap, BTreeSet};
use std::error::Error;
use std::fmt;

use serde::{Deserialize, Serialize};

use crate::services::{ServiceConsumer, ServiceKind, ServiceSite};

/// Current crime save format.
pub const CRIME_FORMAT_VERSION: u16 = 1;

/// Maximum settlements tracked in one save.
pub const MAX_CRIME_SETTLEMENTS: usize = 100_000;

/// Maximum rows in one read-only per-settlement breakdown.
///
/// Matches the settlement store cap; larger synthetic stores truncate
/// deterministically after sorting by ascending id.
pub const MAX_CRIME_BREAKDOWN_ROWS: usize = 1_000;

/// Largest accepted cumulative incident count.
pub const MAX_CRIME_INCIDENTS: u64 = 1_000_000_000_000;

/// Largest accepted elapsed day count.
pub const MAX_CRIME_DAYS: u64 = 1_000_000_000;

/// Largest single `advance` step, in game days.
pub const MAX_CRIME_ADVANCE_DAYS: f32 = 3_650.0;

/// Population per consumer site treated as full density pressure.
pub const CRIME_DENSITY_REFERENCE: f64 = 200.0;

/// Crime rate target at maximum density, maximum unemployment, no coverage.
pub const CRIME_BASE_RATE: f64 = 0.5;

/// Lowest density multiplier, at zero measured density.
pub const CRIME_DENSITY_FLOOR: f64 = 0.5;

/// Lowest unemployment multiplier, at full employment.
pub const CRIME_UNEMPLOYMENT_FLOOR: f64 = 0.5;

/// Share of the pressure target removed by full police coverage.
pub const CRIME_COVERAGE_REDUCTION: f64 = 0.9;

/// Game days for the crime rate to close about 63% of its target gap.
///
/// The implementation is linear per step rather than exponential; this is the
/// nominal time constant used to derive the step size.
pub const CRIME_RATE_ADJUST_DAYS: f64 = 10.0;

/// Game days for safety to close about 63% of its target gap.
pub const CRIME_SAFETY_ADJUST_DAYS: f64 = 20.0;

/// Rate-to-safety penalty: safety target is `1 - rate * this`.
pub const CRIME_SAFETY_RATE_PENALTY: f64 = 2.0;

/// Expected incidents per person per game day at crime rate `1.0`.
pub const CRIME_INCIDENTS_PER_PERSON_PER_DAY: f64 = 0.003;

/// Tax-income penalty per unit of crime rate.
///
/// [`CrimeState::tax_penalty`] is `1 - rate * this`, clamped to `0..=1`.
pub const CRIME_TAX_PENALTY_RATE: f64 = 0.1;

/// Land-value penalty per unit of crime rate.
///
/// [`CrimeState::land_value_penalty`] is `1 - rate * this`, clamped to
/// `0..=1`.
pub const CRIME_LAND_VALUE_PENALTY_RATE: f64 = 0.25;

const fn is_zero_u64(value: &u64) -> bool {
    *value == 0
}

fn quantize(value: f64) -> f64 {
    (value * 1_000_000.0).round() / 1_000_000.0
}

fn clamp_unit(value: f64) -> f64 {
    if value.is_nan() {
        0.0
    } else {
        value.clamp(0.0, 1.0)
    }
}

/// One settlement's persisted crime state.
///
/// A stored state is always covered: [`CrimeStore::advance`] only inserts an
/// entry when police coverage is positive. [`Self::neutral`] describes the
/// absence of a state and is what the getters return conceptually through
/// [`CrimeStore::tax_penalty`] and [`CrimeStore::land_value_penalty`].
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct CrimeState {
    /// Whether policing is active. Stored states are `true`.
    pub covered: bool,
    /// Crime rate, `0..=1`.
    pub rate: f64,
    /// Safety stat, `0..=1`; higher is safer.
    pub safety: f64,
    /// Cumulative incidents since the settlement was first covered.
    pub incidents: u64,
}

impl CrimeState {
    /// The neutral state used when no police site exists.
    #[must_use]
    pub const fn neutral() -> Self {
        Self {
            covered: false,
            rate: 0.0,
            safety: 1.0,
            incidents: 0,
        }
    }

    /// Multiplier applied to tax income, `1 - 0.1 * rate`.
    ///
    /// Exactly `1.0` when the settlement is not covered, so a world without
    /// police keeps its original tax totals.
    #[must_use]
    pub fn tax_penalty(&self) -> f64 {
        if !self.covered {
            return 1.0;
        }
        clamp_unit(1.0 - self.rate * CRIME_TAX_PENALTY_RATE)
    }

    /// Multiplier applied to land value, `1 - 0.25 * rate`.
    ///
    /// Exactly `1.0` when the settlement is not covered.
    #[must_use]
    pub fn land_value_penalty(&self) -> f64 {
        if !self.covered {
            return 1.0;
        }
        clamp_unit(1.0 - self.rate * CRIME_LAND_VALUE_PENALTY_RATE)
    }
}

/// Read-only per-settlement police coverage derived from completed consumers
/// and operational police sites.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct SettlementPoliceCoverage {
    /// Settlement id.
    pub settlement_id: u64,
    /// Demand-weighted coverage share, `0..=1`.
    pub coverage: f32,
    /// Total civic demand of completed consumers in the settlement.
    pub demand: f64,
    /// Civic demand inside at least one operational police site radius.
    pub covered_demand: f64,
    /// Completed consumers with positive civic demand.
    pub consumers: u64,
    /// Completed consumers with positive demand covered by police.
    pub covered_consumers: u64,
    /// Residents plus workers in positive-demand consumers.
    pub population: u64,
    /// Residents plus workers in covered positive-demand consumers.
    pub served_population: u64,
    /// Operational police sites covering at least one consumer here.
    pub police_sites: u64,
}

impl SettlementPoliceCoverage {
    /// Whole-percent coverage, rounded half away from zero and clamped.
    #[must_use]
    pub fn coverage_percent(&self) -> u8 {
        if !self.coverage.is_finite() {
            return 0;
        }
        let clamped = self.coverage.clamp(0.0, 1.0);
        let percent = (f64::from(clamped) * 100.0).round();
        if percent <= 0.0 {
            0
        } else if percent >= 100.0 {
            100
        } else {
            percent as u8
        }
    }
}

/// Aggregate police coverage per settlement without mutating any store.
///
/// Uses the same civic demand (`residents + 0.5 * workers`), squared-radius
/// site geometry, and settlement callback as [`CrimeStore::advance`]. Only
/// operational police sites count; non-police, under-construction, zero-demand
/// consumers, and unattributed consumers contribute nothing. Results are keyed
/// in ascending settlement id, so input order does not change the totals.
#[must_use]
pub fn settlement_police_coverage<S>(
    consumers: &[ServiceConsumer],
    police_sites: &[&ServiceSite],
    settlement_of: S,
) -> BTreeMap<u64, SettlementPoliceCoverage>
where
    S: Fn(&ServiceConsumer) -> Option<u64>,
{
    struct Accum {
        row: SettlementPoliceCoverage,
        sites: BTreeSet<usize>,
    }

    let mut rows: BTreeMap<u64, Accum> = BTreeMap::new();
    for consumer in consumers {
        let Some(settlement) = settlement_of(consumer) else {
            continue;
        };
        let demand = consumer.civic_demand();
        if !demand.is_finite() || demand <= 0.0 {
            continue;
        }
        let population = u64::from(consumer.residents).saturating_add(u64::from(consumer.workers));
        let entry = rows.entry(settlement).or_insert_with(|| Accum {
            row: SettlementPoliceCoverage {
                settlement_id: settlement,
                ..SettlementPoliceCoverage::default()
            },
            sites: BTreeSet::new(),
        });
        entry.row.demand += demand;
        entry.row.consumers = entry.row.consumers.saturating_add(1);
        entry.row.population = entry.row.population.saturating_add(population);

        let mut covered = false;
        for (index, site) in police_sites.iter().enumerate() {
            if site.kind != ServiceKind::Police || !site.is_operational() {
                continue;
            }
            let dx = f64::from(site.center[0]) - f64::from(consumer.center[0]);
            let dz = f64::from(site.center[2]) - f64::from(consumer.center[1]);
            let radius = f64::from(site.radius_m);
            if dx * dx + dz * dz <= radius * radius {
                covered = true;
                entry.sites.insert(index);
            }
        }
        if covered {
            entry.row.covered_demand += demand;
            entry.row.covered_consumers = entry.row.covered_consumers.saturating_add(1);
            entry.row.served_population = entry.row.served_population.saturating_add(population);
        }
    }

    rows.into_iter()
        .map(|(id, mut accum)| {
            accum.row.police_sites = accum.sites.len() as u64;
            accum.row.coverage = if accum.row.demand > 0.0 {
                (accum.row.covered_demand / accum.row.demand).clamp(0.0, 1.0) as f32
            } else {
                0.0
            };
            (id, accum.row)
        })
        .collect()
}

/// Per-settlement consumer totals used to derive pressure.
#[derive(Debug, Clone, Copy, Default)]
struct Pressure {
    residents: u64,
    workers: u64,
    sites: u64,
}

/// Deterministic crime runtime, one state per settlement.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct CrimeStore {
    /// Save format version.
    pub format_version: u16,
    /// World seed this store belongs to.
    pub seed: u64,
    /// Whole game days advanced with at least one covered settlement.
    ///
    /// Omitted from JSON while zero so an untouched store keeps its bytes.
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    pub day: u64,
    /// Crime state keyed by settlement id.
    ///
    /// Omitted from JSON while empty; a world without police writes no crime
    /// object at all.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub settlements: BTreeMap<u64, CrimeState>,
}

impl CrimeStore {
    /// Create an empty store for a seed.
    #[must_use]
    pub fn new(seed: u64) -> Self {
        Self {
            format_version: CRIME_FORMAT_VERSION,
            seed,
            day: 0,
            settlements: BTreeMap::new(),
        }
    }

    /// State for one settlement, if it is covered.
    #[must_use]
    pub fn settlement(&self, settlement: u64) -> Option<&CrimeState> {
        self.settlements.get(&settlement)
    }

    /// State for one settlement, mutable.
    #[must_use]
    pub fn settlement_mut(&mut self, settlement: u64) -> Option<&mut CrimeState> {
        self.settlements.get_mut(&settlement)
    }

    /// Whether the store has no covered settlement.
    #[must_use]
    pub fn is_neutral(&self) -> bool {
        self.settlements.is_empty()
    }

    /// Remove every state and reset the day counter; the seed stays.
    pub fn clear(&mut self) {
        self.settlements.clear();
        self.day = 0;
    }

    /// Tax-income multiplier for one settlement.
    ///
    /// Exactly `1.0` when the settlement has no state.
    #[must_use]
    pub fn tax_penalty(&self, settlement: u64) -> f64 {
        self.settlement(settlement)
            .map_or(1.0, CrimeState::tax_penalty)
    }

    /// Land-value multiplier for one settlement.
    ///
    /// Exactly `1.0` when the settlement has no state.
    #[must_use]
    pub fn land_value_penalty(&self, settlement: u64) -> f64 {
        self.settlement(settlement)
            .map_or(1.0, CrimeState::land_value_penalty)
    }

    /// Advance crime by `days` game days.
    ///
    /// Consumers are attributed to a settlement with `settlement_of`; a
    /// consumer outside every settlement contributes nothing. `police_coverage`
    /// maps a settlement id to coverage in `0..=1`. A settlement with zero,
    /// negative, or `NaN` coverage is neutral: it gets no key and an existing
    /// key is left untouched, so removing police freezes crime rather than
    /// resetting it.
    ///
    /// `days` is clamped to `0..=MAX_CRIME_ADVANCE_DAYS`; non-finite values
    /// advance nothing (`NaN`, negative) or the maximum (`+infinity`). The
    /// method uses no wall clock.
    pub fn advance<C, S>(
        &mut self,
        days: f32,
        consumers: &[ServiceConsumer],
        police_coverage: C,
        settlement_of: S,
    ) where
        C: Fn(u64) -> f32,
        S: Fn(&ServiceConsumer) -> Option<u64>,
    {
        let days = if days.is_nan() {
            0.0
        } else {
            days.clamp(0.0, MAX_CRIME_ADVANCE_DAYS)
        };
        if days <= 0.0 {
            return;
        }

        let mut groups: BTreeMap<u64, Pressure> = BTreeMap::new();
        for consumer in consumers {
            let Some(settlement) = settlement_of(consumer) else {
                continue;
            };
            let pressure = groups.entry(settlement).or_default();
            pressure.residents = pressure
                .residents
                .saturating_add(u64::from(consumer.residents));
            pressure.workers = pressure.workers.saturating_add(u64::from(consumer.workers));
            pressure.sites = pressure.sites.saturating_add(1);
        }

        let mut advanced = false;
        for (&settlement, pressure) in &groups {
            let coverage = police_coverage(settlement);
            let coverage = if coverage.is_nan() {
                0.0
            } else {
                coverage.clamp(0.0, 1.0)
            };
            if coverage <= 0.0 {
                continue;
            }
            advanced = true;

            let target = target_rate(pressure, f64::from(coverage));
            let population = pressure.residents.saturating_add(pressure.workers).max(1);
            let jitter = incident_jitter(self.seed, settlement, self.day);

            let state = self
                .settlements
                .entry(settlement)
                .or_insert_with(CrimeState::neutral);
            state.covered = true;

            let rate_step = (f64::from(days) / CRIME_RATE_ADJUST_DAYS).clamp(0.0, 1.0);
            state.rate += (target - state.rate) * rate_step;
            state.rate = quantize(clamp_unit(state.rate));

            let safety_target = clamp_unit(1.0 - state.rate * CRIME_SAFETY_RATE_PENALTY);
            let safety_step = (f64::from(days) / CRIME_SAFETY_ADJUST_DAYS).clamp(0.0, 1.0);
            state.safety += (safety_target - state.safety) * safety_step;
            state.safety = quantize(clamp_unit(state.safety));

            let expected = state.rate
                * population as f64
                * CRIME_INCIDENTS_PER_PERSON_PER_DAY
                * f64::from(days)
                * jitter;
            let incidents = expected.round().max(0.0) as u64;
            state.incidents = state
                .incidents
                .saturating_add(incidents)
                .min(MAX_CRIME_INCIDENTS);
        }

        if advanced {
            self.day = self.day.saturating_add(days as u64).min(MAX_CRIME_DAYS);
        }
    }

    /// Serialize as pretty JSON.
    pub fn to_json_pretty(&self) -> Result<String, CrimeError> {
        Ok(serde_json::to_string_pretty(self)?)
    }

    /// Parse and validate a crime save.
    pub fn from_json(json: &str) -> Result<Self, CrimeError> {
        let store: Self = serde_json::from_str(json)?;
        store.validate()?;
        Ok(store)
    }

    /// Validate all ranges and state invariants.
    pub fn validate(&self) -> Result<(), CrimeError> {
        if self.format_version != CRIME_FORMAT_VERSION {
            return Err(CrimeError::UnsupportedVersion(self.format_version));
        }
        if self.settlements.len() > MAX_CRIME_SETTLEMENTS {
            return Err(CrimeError::TooManySettlements(self.settlements.len()));
        }
        if self.day > MAX_CRIME_DAYS {
            return Err(CrimeError::Invalid("day"));
        }
        for (&id, state) in &self.settlements {
            if id > i64::MAX as u64 {
                return Err(CrimeError::Invalid("settlement id is above i64::MAX"));
            }
            if !state.covered {
                return Err(CrimeError::Invalid("state is not covered"));
            }
            if !state.rate.is_finite() || !(0.0..=1.0).contains(&state.rate) {
                return Err(CrimeError::Invalid("crime rate"));
            }
            if !state.safety.is_finite() || !(0.0..=1.0).contains(&state.safety) {
                return Err(CrimeError::Invalid("safety"));
            }
            if state.incidents > MAX_CRIME_INCIDENTS {
                return Err(CrimeError::Invalid("incidents"));
            }
        }
        Ok(())
    }

    /// FNV-1a checksum over the compact JSON.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let json = serde_json::to_vec(self).expect("crime always serializes");
        let mut hash = 0xcbf2_9ce4_8422_2325_u64;
        for byte in json {
            hash ^= u64::from(byte);
            hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
        }
        hash
    }
}

/// Crime rate target from density, unemployment, and coverage.
fn target_rate(pressure: &Pressure, coverage: f64) -> f64 {
    let population = pressure.residents.saturating_add(pressure.workers).max(1) as f64;
    let sites = pressure.sites.max(1) as f64;
    let density = population / sites;
    let density_pressure = (density / CRIME_DENSITY_REFERENCE).clamp(0.0, 1.0);

    let unemployment = if pressure.residents == 0 {
        0.0
    } else {
        let idle = pressure.residents.saturating_sub(pressure.workers);
        (idle as f64 / pressure.residents as f64).clamp(0.0, 1.0)
    };

    let density_factor = CRIME_DENSITY_FLOOR + (1.0 - CRIME_DENSITY_FLOOR) * density_pressure;
    let unemployment_factor =
        CRIME_UNEMPLOYMENT_FLOOR + (1.0 - CRIME_UNEMPLOYMENT_FLOOR) * unemployment;
    let coverage_factor = 1.0 - CRIME_COVERAGE_REDUCTION * coverage;

    clamp_unit(CRIME_BASE_RATE * density_factor * unemployment_factor * coverage_factor)
}

/// SplitMix-style finalizer for deterministic incident jitter.
const fn mix(mut value: u64) -> u64 {
    value ^= value >> 30;
    value = value.wrapping_mul(0xbf58_476d_1ce4_e5b9);
    value ^= value >> 27;
    value = value.wrapping_mul(0x94d0_49bb_1331_11eb);
    value ^= value >> 31;
    value
}

/// Incident multiplier in `0.5..1.5` from seed, settlement, and day.
fn incident_jitter(seed: u64, settlement: u64, day: u64) -> f64 {
    let hash = mix(seed ^ mix(settlement ^ mix(day)));
    let unit = (hash >> 11) as f64 / (1_u64 << 53) as f64;
    0.5 + unit
}

/// Errors from crime validation and serialization.
#[derive(Debug)]
pub enum CrimeError {
    /// JSON parse/serialize error.
    Json(serde_json::Error),
    /// Unsupported save version.
    UnsupportedVersion(u16),
    /// A range or state invariant failed.
    Invalid(&'static str),
    /// Too many settlements for one save.
    TooManySettlements(usize),
}

impl fmt::Display for CrimeError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Json(error) => write!(formatter, "crime JSON error: {error}"),
            Self::UnsupportedVersion(version) => {
                write!(formatter, "unsupported crime version {version}")
            }
            Self::Invalid(message) => write!(formatter, "invalid crime: {message}"),
            Self::TooManySettlements(count) => {
                write!(
                    formatter,
                    "crime has {count} settlements; limit is {MAX_CRIME_SETTLEMENTS}"
                )
            }
        }
    }
}

impl Error for CrimeError {}

impl From<serde_json::Error> for CrimeError {
    fn from(error: serde_json::Error) -> Self {
        Self::Json(error)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn consumer(id: u64, residents: u32, workers: u32) -> ServiceConsumer {
        ServiceConsumer {
            id,
            center: [0.0, 0.0],
            residents,
            workers,
        }
    }

    fn covered(_: u64) -> f32 {
        1.0
    }

    fn uncovered(_: u64) -> f32 {
        0.0
    }

    fn same_settlement(_: &ServiceConsumer) -> Option<u64> {
        Some(1)
    }

    fn dense_consumers() -> Vec<ServiceConsumer> {
        vec![
            consumer(1, 200, 100),
            consumer(2, 200, 100),
            consumer(3, 200, 100),
        ]
    }

    #[test]
    fn full_coverage_lowers_crime_and_raises_safety() {
        let consumers = dense_consumers();
        let mut weak = CrimeStore::new(2026);
        let mut strong = CrimeStore::new(2026);
        for _ in 0..30 {
            weak.advance(1.0, &consumers, |_| 0.2, same_settlement);
            strong.advance(1.0, &consumers, covered, same_settlement);
        }

        let weak = *weak.settlement(1).expect("covered");
        let strong = *strong.settlement(1).expect("covered");
        assert!(strong.rate < weak.rate);
        assert!(strong.safety > weak.safety);
        assert!(strong.incidents < weak.incidents);
        assert!(strong.tax_penalty() > weak.tax_penalty());
        assert!(strong.land_value_penalty() > weak.land_value_penalty());
    }

    #[test]
    fn no_police_stays_neutral_and_byte_identical() {
        let consumers = dense_consumers();
        let mut store = CrimeStore::new(7);
        let before = store.to_json_pretty().expect("json");

        for _ in 0..30 {
            store.advance(1.0, &consumers, uncovered, same_settlement);
        }

        assert!(store.is_neutral());
        assert_eq!(store.day, 0);
        assert_eq!(store.settlement(1), None);
        assert_eq!(store.to_json_pretty().expect("json"), before);
        assert_eq!(store.tax_penalty(1), 1.0);
        assert_eq!(store.land_value_penalty(1), 1.0);
        assert_eq!(CrimeState::neutral().tax_penalty(), 1.0);
        assert_eq!(CrimeState::neutral().land_value_penalty(), 1.0);
    }

    #[test]
    fn safety_recovers_after_coverage_improves() {
        let consumers = dense_consumers();
        let mut store = CrimeStore::new(11);
        for _ in 0..20 {
            store.advance(1.0, &consumers, |_| 0.1, same_settlement);
        }
        let stressed = *store.settlement(1).expect("covered");
        assert!(stressed.rate > 0.2);
        assert!(stressed.safety < 0.85);

        for _ in 0..30 {
            store.advance(1.0, &consumers, covered, same_settlement);
        }
        let recovered = *store.settlement(1).expect("covered");
        assert!(recovered.rate < stressed.rate);
        assert!(recovered.safety > stressed.safety);
        assert!(recovered.safety > 0.7);
    }

    #[test]
    fn dense_settlements_have_more_crime_than_sparse_ones() {
        let consumers = vec![
            consumer(1, 10, 0),
            consumer(2, 100, 0),
            consumer(3, 100, 0),
            consumer(4, 100, 0),
            consumer(5, 100, 0),
            consumer(6, 100, 0),
        ];
        let settlement_of = |consumer: &ServiceConsumer| {
            if consumer.id == 1 {
                Some(1)
            } else {
                Some(2)
            }
        };
        let mut store = CrimeStore::new(2026);
        for _ in 0..30 {
            store.advance(1.0, &consumers, covered, settlement_of);
        }

        let sparse = *store.settlement(1).expect("sparse");
        let dense = *store.settlement(2).expect("dense");
        assert!(dense.rate > sparse.rate);
        assert!(dense.safety < sparse.safety);
    }

    #[test]
    fn thirty_days_are_deterministic_for_seed_and_day() {
        fn run(seed: u64) -> CrimeStore {
            let consumers = dense_consumers();
            let mut store = CrimeStore::new(seed);
            for _ in 0..30 {
                store.advance(1.0, &consumers, |_| 0.6, same_settlement);
            }
            store
        }

        let first = run(9);
        let second = run(9);
        assert_eq!(first, second);
        assert_eq!(first.checksum(), second.checksum());
        assert_eq!(first.day, 30);
        assert_eq!(first.settlements.keys().next().copied(), Some(1));
        assert_ne!(first.checksum(), run(10).checksum());
    }

    #[test]
    fn round_trip_and_checksum_are_stable() {
        let consumers = dense_consumers();
        let mut store = CrimeStore::new(42);
        for _ in 0..30 {
            store.advance(1.0, &consumers, |_| 0.5, same_settlement);
        }

        let json = store.to_json_pretty().expect("json");
        let restored = CrimeStore::from_json(&json).expect("restore");
        assert_eq!(restored, store);
        assert_eq!(restored.checksum(), store.checksum());

        let mut changed = restored;
        changed.settlement_mut(1).expect("covered").rate = 0.123;
        assert_ne!(changed.checksum(), store.checksum());
    }

    #[test]
    fn empty_store_keeps_legacy_bytes() {
        let store = CrimeStore::new(7);
        let json = serde_json::to_string(&store).expect("json");
        assert_eq!(json, r#"{"format_version":1,"seed":7}"#);
        assert!(!json.contains("settlements"));
        assert!(!json.contains("\"day\""));

        let restored =
            CrimeStore::from_json(r#"{"format_version":1,"seed":7}"#).expect("legacy parse");
        assert_eq!(restored, store);
        assert_eq!(restored.checksum(), store.checksum());
    }

    #[test]
    fn extra_fields_are_ignored_on_load() {
        let json = r#"{"format_version":1,"seed":3,"day":4,"settlements":{"1":{"covered":true,"rate":0.25,"safety":0.5,"incidents":6}},"future":true}"#;
        let store = CrimeStore::from_json(json).expect("parse");
        let state = *store.settlement(1).expect("covered");
        assert_eq!(store.day, 4);
        assert!((state.rate - 0.25).abs() < f64::EPSILON);
        assert_eq!(state.incidents, 6);
    }

    #[test]
    fn malformed_state_is_rejected() {
        let mut store = CrimeStore::new(1);
        store.settlements.insert(
            1,
            CrimeState {
                covered: true,
                rate: 1.5,
                safety: 0.5,
                incidents: 0,
            },
        );
        assert!(matches!(
            store.validate(),
            Err(CrimeError::Invalid("crime rate"))
        ));

        store.settlements.insert(
            1,
            CrimeState {
                covered: true,
                rate: 0.1,
                safety: f64::NAN,
                incidents: 0,
            },
        );
        assert!(matches!(
            store.validate(),
            Err(CrimeError::Invalid("safety"))
        ));

        store.settlements.insert(
            1,
            CrimeState {
                covered: false,
                rate: 0.1,
                safety: 0.5,
                incidents: 0,
            },
        );
        assert!(matches!(
            store.validate(),
            Err(CrimeError::Invalid("state is not covered"))
        ));

        store.settlements.clear();
        store.format_version = 2;
        assert!(matches!(
            store.validate(),
            Err(CrimeError::UnsupportedVersion(2))
        ));
    }

    #[test]
    fn advance_clamps_pathological_inputs() {
        let consumers = vec![consumer(1, u32::MAX, u32::MAX), consumer(2, u32::MAX, 0)];
        let mut store = CrimeStore::new(5);

        store.advance(f32::NAN, &consumers, covered, same_settlement);
        assert!(store.is_neutral());
        store.advance(-10.0, &consumers, covered, same_settlement);
        assert!(store.is_neutral());
        store.advance(f32::INFINITY, &consumers, |_| f32::NAN, same_settlement);
        assert!(store.is_neutral());
        store.advance(0.0, &consumers, covered, same_settlement);
        assert!(store.is_neutral());

        store.advance(
            f32::INFINITY,
            &consumers,
            |_| f32::INFINITY,
            same_settlement,
        );
        let state = *store.settlement(1).expect("covered");
        assert!(state.rate.is_finite());
        assert!((0.0..=1.0).contains(&state.rate));
        assert!(state.safety.is_finite());
        assert!((0.0..=1.0).contains(&state.safety));
        assert!(state.incidents <= MAX_CRIME_INCIDENTS);
        assert!(store.day <= MAX_CRIME_DAYS);
        store.validate().expect("valid");
    }

    #[test]
    fn clear_restores_neutral_bytes() {
        let consumers = dense_consumers();
        let mut store = CrimeStore::new(8);
        for _ in 0..5 {
            store.advance(1.0, &consumers, covered, same_settlement);
        }
        assert!(!store.is_neutral());
        store.clear();
        assert!(store.is_neutral());
        assert_eq!(
            serde_json::to_string(&store).expect("json"),
            r#"{"format_version":1,"seed":8}"#
        );
    }

    #[test]
    fn consumers_without_a_settlement_do_not_advance() {
        let consumers = dense_consumers();
        let mut store = CrimeStore::new(3);
        store.advance(30.0, &consumers, covered, |_| None);
        assert!(store.is_neutral());
        assert_eq!(store.day, 0);
    }

    fn site(kind: ServiceKind, center: [f32; 3]) -> ServiceSite {
        let mut site = ServiceSite::default_for(kind, crate::ServiceTier::Basic);
        site.center = center;
        site
    }

    #[test]
    fn police_coverage_aggregates_by_settlement_and_sorts_ids() {
        let consumers = vec![
            ServiceConsumer {
                id: 1,
                center: [0.0, 0.0],
                residents: 100,
                workers: 50,
            },
            ServiceConsumer {
                id: 2,
                center: [600.0, 0.0],
                residents: 100,
                workers: 50,
            },
            ServiceConsumer {
                id: 3,
                center: [500.0, 0.0],
                residents: 40,
                workers: 20,
            },
            ServiceConsumer {
                id: 4,
                center: [500.0, 0.0],
                residents: 0,
                workers: 0,
            },
            ServiceConsumer {
                id: 5,
                center: [0.0, 0.0],
                residents: 999,
                workers: 999,
            },
        ];
        let police = site(ServiceKind::Police, [0.0, 0.0, 0.0]);
        let school = site(ServiceKind::School, [0.0, 0.0, 0.0]);
        let mut building = site(ServiceKind::Police, [500.0, 0.0, 0.0]);
        building.build_days_remaining = 2.0;
        let sites = [&police, &school, &building];
        let rows = settlement_police_coverage(&consumers, &sites, |consumer| match consumer.id {
            1 | 2 | 4 => Some(1),
            3 => Some(2),
            _ => None,
        });
        assert_eq!(rows.keys().copied().collect::<Vec<_>>(), vec![1, 2]);

        let first = rows.get(&1).expect("settlement 1");
        assert_eq!(first.settlement_id, 1);
        assert_eq!(first.consumers, 2);
        assert_eq!(first.covered_consumers, 1);
        assert_eq!(first.population, 300);
        assert_eq!(first.served_population, 150);
        assert_eq!(first.police_sites, 1);
        assert!((first.coverage - 0.5).abs() < f32::EPSILON);
        assert_eq!(first.coverage_percent(), 50);
        assert!((first.demand - 250.0).abs() < 1e-9);
        assert!((first.covered_demand - 125.0).abs() < 1e-9);

        let second = rows.get(&2).expect("settlement 2");
        assert_eq!(second.consumers, 1);
        assert_eq!(second.covered_consumers, 0);
        assert_eq!(second.population, 60);
        assert_eq!(second.served_population, 0);
        assert_eq!(second.police_sites, 0);
        assert_eq!(second.coverage, 0.0);
        assert_eq!(second.coverage_percent(), 0);
    }

    #[test]
    fn police_coverage_rounds_percent_and_handles_zero_demand() {
        let consumers = vec![
            ServiceConsumer {
                id: 1,
                center: [0.0, 0.0],
                residents: 10,
                workers: 0,
            },
            ServiceConsumer {
                id: 2,
                center: [500.0, 0.0],
                residents: 10,
                workers: 0,
            },
            ServiceConsumer {
                id: 3,
                center: [500.0, 0.0],
                residents: 10,
                workers: 0,
            },
        ];
        let police = site(ServiceKind::Police, [0.0, 0.0, 0.0]);
        let single = settlement_police_coverage(&consumers, &[&police], |_| Some(1));
        let row = single.get(&1).expect("row");
        assert!((row.coverage - (1.0 / 3.0) as f32).abs() < 1e-6);
        assert_eq!(row.coverage_percent(), 33);
        let double = settlement_police_coverage(
            &[
                consumers[0].to_owned(),
                ServiceConsumer {
                    id: 2,
                    center: [4.0, 0.0],
                    residents: 10,
                    workers: 0,
                },
                consumers[2].to_owned(),
            ],
            &[&police],
            |_| Some(1),
        );
        assert_eq!(double.get(&1).expect("row").coverage_percent(), 67);

        let empty = vec![ServiceConsumer {
            id: 7,
            center: [0.0, 0.0],
            residents: 0,
            workers: 0,
        }];
        let none = settlement_police_coverage(&empty, &[&police], |_| Some(1));
        assert!(none.is_empty());
        let no_site = settlement_police_coverage(&consumers, &[], |_| Some(1));
        let row = no_site.get(&1).expect("row");
        assert_eq!(row.coverage, 0.0);
        assert_eq!(row.coverage_percent(), 0);
        assert_eq!(row.police_sites, 0);

        let mut zero = SettlementPoliceCoverage::default();
        assert_eq!(zero.coverage_percent(), 0);
        zero.coverage = f32::NAN;
        assert_eq!(zero.coverage_percent(), 0);
        zero.coverage = 4.0;
        assert_eq!(zero.coverage_percent(), 100);
    }
}
