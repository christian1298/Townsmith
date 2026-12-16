//! Pure household happiness arithmetic and diagnostic factor breakdown.
//!
//! [`Household::happiness`](crate::population::Household::happiness) is the
//! only place the simulation scores happiness:
//!
//! ```text
//! 0.5 * ((food + water + rest) / 3) + 0.3 * employment + 0.2 * commute
//! ```
//!
//! where `employment = workers / residents` and
//! `commute = 1 - clamp(commute_m / MAX_COMMUTE_M, 0, 1)` with commutes of
//! zero when the household has no workers. This module owns those constants
//! and the exact term arithmetic so the household score and this breakdown
//! cannot drift apart.
//!
//! The breakdown also reports diagnostic factors gathered from existing
//! stores (housing, utilities, civic services, sickness, crime safety, land
//! value, building condition, budget, taxes). Diagnostic factors have weight
//! and contribution `0` and are explicitly marked `exact = false`; none of
//! them enters the aggregate happiness formula yet. Closed or untracked stores
//! are reported unavailable with a stable reason instead of a fabricated zero,
//! and a city with no residents returns the fixed factor list with every
//! factor unavailable and `empty_reason = no_residents` (or `no_world`).
//!
//! The factor list is fixed and sorted by id. Contributions are signed
//! `f64` values in `0..=1` happiness units (the current weights are all
//! positive, so live contributions are non-negative); the sum of the five
//! exact contributions reconciles with the reported resident-weighted
//! happiness within [`RECONCILE_TOLERANCE`]. The tiny residual comes from f32
//! household arithmetic versus f64 aggregation and from clamping.

use std::collections::BTreeSet;

use crate::economy::DEFAULT_TAX_PER_RESIDENT_PER_DAY;
use crate::population::CityRuntime;

/// Weight of the combined food/water/rest needs term in household happiness.
pub const NEEDS_WEIGHT: f32 = 0.5;
/// Weight of the employment term in household happiness.
pub const EMPLOYMENT_WEIGHT: f32 = 0.3;
/// Weight of the commute term in household happiness.
pub const COMMUTE_WEIGHT: f32 = 0.2;
/// Weight of each individual need factor (`NEEDS_WEIGHT / 3`).
pub const NEEDS_FACTOR_WEIGHT: f32 = NEEDS_WEIGHT / 3.0;
/// Commute distance in metres at which the commute term reaches zero.
pub const MAX_COMMUTE_M: f32 = 200.0;
/// Tolerance for reconciling exact factor contributions with the reported score.
pub const RECONCILE_TOLERANCE: f32 = 1.0e-4;

/// Fixed factor list in stable ascending id order.
pub const FACTOR_IDS: [&str; 18] = [
    "budget",
    "clinic",
    "commute",
    "condition",
    "employment",
    "fire",
    "food",
    "health",
    "housing",
    "land_value",
    "police",
    "power_service",
    "rest",
    "safety",
    "school",
    "taxes",
    "water",
    "water_service",
];

/// Exact contributor factor ids in formula order.
pub const EXACT_FACTOR_IDS: [&str; 5] = ["food", "water", "rest", "employment", "commute"];

/// Diagnostic-only factor ids in stable ascending order.
pub const DIAGNOSTIC_FACTOR_IDS: [&str; 13] = [
    "budget",
    "clinic",
    "condition",
    "fire",
    "health",
    "housing",
    "land_value",
    "police",
    "power_service",
    "safety",
    "school",
    "taxes",
    "water_service",
];

/// Diagnostic status label shared with the bridge and panel.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FactorStatus {
    /// Healthy or fully covered.
    Good,
    /// Acceptable but not ideal.
    Neutral,
    /// Needs attention.
    Warn,
    /// Critical or missing.
    Bad,
    /// Store closed, untracked, or no residents.
    Unavailable,
}

impl FactorStatus {
    /// Stable lowercase status token.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Good => "good",
            Self::Neutral => "neutral",
            Self::Warn => "warn",
            Self::Bad => "bad",
            Self::Unavailable => "unavailable",
        }
    }
}

/// One unavailable reason with its stable code, i18n key, and English fallback.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FactorReason {
    /// Stable lowercase code for the bridge payload.
    pub code: &'static str,
    /// Keyed localization lookup.
    pub key: &'static str,
    /// English fallback text.
    pub fallback: &'static str,
}

impl FactorReason {
    const fn new(code: &'static str, key: &'static str, fallback: &'static str) -> Self {
        Self {
            code,
            key,
            fallback,
        }
    }
}

const REASON_NO_WORLD: FactorReason = FactorReason::new(
    "no_world",
    "base.ui.happiness.reason.no_world",
    "No city yet.",
);
const REASON_NO_RESIDENTS: FactorReason = FactorReason::new(
    "no_residents",
    "base.ui.happiness.reason.no_residents",
    "No residents yet.",
);
const REASON_NO_HOUSING: FactorReason = FactorReason::new(
    "no_housing",
    "base.ui.happiness.reason.no_housing",
    "No housing yet.",
);
const REASON_UTILITIES_CLOSED: FactorReason = FactorReason::new(
    "utilities_closed",
    "base.ui.happiness.reason.utilities_closed",
    "Utilities unavailable.",
);
const REASON_SERVICES_CLOSED: FactorReason = FactorReason::new(
    "services_closed",
    "base.ui.happiness.reason.services_closed",
    "Services unavailable.",
);
const REASON_HEALTH_CLOSED: FactorReason = FactorReason::new(
    "health_closed",
    "base.ui.happiness.reason.health_closed",
    "Health unavailable.",
);
const REASON_HEALTH_UNTRACKED: FactorReason = FactorReason::new(
    "health_untracked",
    "base.ui.happiness.reason.health_untracked",
    "Health not tracked yet.",
);
const REASON_CRIME_CLOSED: FactorReason = FactorReason::new(
    "crime_closed",
    "base.ui.happiness.reason.crime_closed",
    "Crime data unavailable.",
);
const REASON_NO_POLICE_COVERAGE: FactorReason = FactorReason::new(
    "no_police_coverage",
    "base.ui.happiness.reason.no_police_coverage",
    "No police coverage yet.",
);
const REASON_LAND_VALUES_CLOSED: FactorReason = FactorReason::new(
    "land_values_closed",
    "base.ui.happiness.reason.land_values_closed",
    "Land values not computed.",
);
const REASON_NO_LAND_VALUES: FactorReason = FactorReason::new(
    "no_land_values",
    "base.ui.happiness.reason.no_land_values",
    "No land values yet.",
);
const REASON_NO_COMPLETED_BUILDINGS: FactorReason = FactorReason::new(
    "no_completed_buildings",
    "base.ui.happiness.reason.no_completed_buildings",
    "No completed buildings yet.",
);
const REASON_TREASURY_CLOSED: FactorReason = FactorReason::new(
    "treasury_closed",
    "base.ui.happiness.reason.treasury_closed",
    "Treasury unavailable.",
);

/// Exact arithmetic terms for one household.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct HouseholdHappinessTerms {
    /// Food contribution (`NEEDS_FACTOR_WEIGHT * food`).
    pub food: f32,
    /// Water contribution (`NEEDS_FACTOR_WEIGHT * water`).
    pub water: f32,
    /// Rest contribution (`NEEDS_FACTOR_WEIGHT * rest`).
    pub rest: f32,
    /// Employment contribution (`EMPLOYMENT_WEIGHT * workers / residents`).
    pub employment: f32,
    /// Commute contribution (`COMMUTE_WEIGHT * commute_score`).
    pub commute: f32,
    /// Unweighted employment share `workers / residents`, `0..=1`.
    pub employment_share: f32,
    /// Unweighted commute score `1 - commute_m / MAX_COMMUTE_M`, `0..=1`.
    pub commute_score: f32,
    /// Household happiness, matching `Household::happiness()` exactly.
    pub total: f32,
}

impl HouseholdHappinessTerms {
    /// Sum of the five factor contributions before clamping.
    #[must_use]
    pub fn contribution_sum(self) -> f32 {
        self.food + self.water + self.rest + self.employment + self.commute
    }
}

/// Average of the three needs, shared with `Household::needs`.
#[must_use]
pub fn needs_average(food: f32, water: f32, rest: f32) -> f32 {
    (food + water + rest) / 3.0
}

/// Exact household happiness and factor terms.
///
/// The total expression keeps the original operation order so existing
/// household checksums, runner baselines, and tests stay bit-identical.
#[must_use]
pub fn household_terms(
    food: f32,
    water: f32,
    rest: f32,
    workers: u32,
    residents: u32,
    commute_m: f32,
) -> HouseholdHappinessTerms {
    if residents == 0 {
        return HouseholdHappinessTerms::default();
    }
    let needs = needs_average(food, water, rest);
    let employment_share = workers as f32 / residents as f32;
    let commute_score = if workers == 0 {
        0.0
    } else {
        1.0 - (commute_m / MAX_COMMUTE_M).clamp(0.0, 1.0)
    };
    let total = (NEEDS_WEIGHT * needs
        + EMPLOYMENT_WEIGHT * employment_share
        + COMMUTE_WEIGHT * commute_score)
        .clamp(0.0, 1.0);
    HouseholdHappinessTerms {
        food: NEEDS_FACTOR_WEIGHT * food,
        water: NEEDS_FACTOR_WEIGHT * water,
        rest: NEEDS_FACTOR_WEIGHT * rest,
        employment: EMPLOYMENT_WEIGHT * employment_share,
        commute: COMMUTE_WEIGHT * commute_score,
        employment_share,
        commute_score,
        total,
    }
}

/// Household happiness, `0..=1`. Zero when vacant.
#[must_use]
pub fn household_happiness(
    food: f32,
    water: f32,
    rest: f32,
    workers: u32,
    residents: u32,
    commute_m: f32,
) -> f32 {
    household_terms(food, water, rest, workers, residents, commute_m).total
}

/// Resident-weighted exact happiness terms across completed households.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct ExactHappiness {
    /// Residents in complete households with at least one resident.
    pub population: u64,
    /// Number of occupied completed households counted.
    pub households: usize,
    /// Resident-weighted reported happiness, `0..=1`.
    pub happiness: f64,
    /// Resident-weighted food satisfaction, `0..=1`.
    pub food: f64,
    /// Resident-weighted water satisfaction, `0..=1`.
    pub water: f64,
    /// Resident-weighted rest satisfaction, `0..=1`.
    pub rest: f64,
    /// Food contribution to happiness.
    pub food_contribution: f64,
    /// Water contribution to happiness.
    pub water_contribution: f64,
    /// Rest contribution to happiness.
    pub rest_contribution: f64,
    /// Resident-weighted employment share, `0..=1`.
    pub employment: f64,
    /// Employment contribution to happiness.
    pub employment_contribution: f64,
    /// Resident-weighted average commute in metres.
    pub commute_m: f64,
    /// Resident-weighted commute score, `0..=1`.
    pub commute_score: f64,
    /// Commute contribution to happiness.
    pub commute_contribution: f64,
}

impl ExactHappiness {
    /// Sum of the five exact factor contributions.
    #[must_use]
    pub fn contribution_sum(&self) -> f64 {
        self.food_contribution
            + self.water_contribution
            + self.rest_contribution
            + self.employment_contribution
            + self.commute_contribution
    }
}

/// Aggregate exact happiness terms for the completed households in `runtime`.
///
/// Mirrors `metrics::summarize`: only placement ids in `complete` count, and
/// vacant households are skipped. The caller supplies the same completion set
/// so the breakdown reconciles with `CitySummary::happiness`.
#[must_use]
pub fn exact_from_runtime(
    runtime: Option<&CityRuntime>,
    complete: &BTreeSet<u64>,
) -> ExactHappiness {
    let Some(runtime) = runtime else {
        return ExactHappiness::default();
    };
    let mut population = 0_u64;
    let mut households = 0_usize;
    let mut happiness = 0.0_f64;
    let mut food = 0.0_f64;
    let mut water = 0.0_f64;
    let mut rest = 0.0_f64;
    let mut food_contribution = 0.0_f64;
    let mut water_contribution = 0.0_f64;
    let mut rest_contribution = 0.0_f64;
    let mut employment = 0.0_f64;
    let mut employment_contribution = 0.0_f64;
    let mut commute_m = 0.0_f64;
    let mut commute_score = 0.0_f64;
    let mut commute_contribution = 0.0_f64;
    for (&id, household) in &runtime.households {
        if !complete.contains(&id) || household.residents == 0 {
            continue;
        }
        let terms = household.happiness_terms();
        let weight = f64::from(household.residents);
        population += u64::from(household.residents);
        households += 1;
        happiness += f64::from(terms.total) * weight;
        food += f64::from(household.food) * weight;
        water += f64::from(household.water) * weight;
        rest += f64::from(household.rest) * weight;
        food_contribution += f64::from(terms.food) * weight;
        water_contribution += f64::from(terms.water) * weight;
        rest_contribution += f64::from(terms.rest) * weight;
        employment += f64::from(terms.employment_share) * weight;
        employment_contribution += f64::from(terms.employment) * weight;
        commute_m += f64::from(household.commute_m) * weight;
        commute_score += f64::from(terms.commute_score) * weight;
        commute_contribution += f64::from(terms.commute) * weight;
    }
    if population == 0 {
        return ExactHappiness::default();
    }
    let scale = 1.0 / population as f64;
    ExactHappiness {
        population,
        households,
        happiness: happiness * scale,
        food: food * scale,
        water: water * scale,
        rest: rest * scale,
        food_contribution: food_contribution * scale,
        water_contribution: water_contribution * scale,
        rest_contribution: rest_contribution * scale,
        employment: employment * scale,
        employment_contribution: employment_contribution * scale,
        commute_m: commute_m * scale,
        commute_score: commute_score * scale,
        commute_contribution: commute_contribution * scale,
    }
}

/// Diagnostic store signals gathered by the bridge.
///
/// Every optional store is represented by an explicit open/tracked flag; a
/// closed store stays unavailable with its stable reason rather than
/// collapsing to zero.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct HappinessDiagnostics {
    /// A world placement store is open for this seed.
    pub world_open: bool,
    /// Completed housing capacity.
    pub housing_capacity: u64,
    /// Vacant housing slots.
    pub vacancies: u64,
    /// Utility store is open for this seed.
    pub utilities_open: bool,
    /// Cached water supply share, `0..=1`.
    pub water_supply: f32,
    /// Cached power supply share, `0..=1`.
    pub power_supply: f32,
    /// Civic service store is open for this seed.
    pub services_open: bool,
    /// Cached school supply share, `0..=1`.
    pub school_supply: f32,
    /// Cached clinic supply share, `0..=1`.
    pub clinic_supply: f32,
    /// Cached fire supply share, `0..=1`.
    pub fire_supply: f32,
    /// Cached police supply share, `0..=1`.
    pub police_supply: f32,
    /// Health store exists for this seed.
    pub health_open: bool,
    /// Health settlements are tracked.
    pub health_tracked: bool,
    /// Resident-weighted sick share, `0..=1`.
    pub sick_share: f32,
    /// Crime store exists for this seed.
    pub crime_open: bool,
    /// Crime store has at least one covered settlement.
    pub crime_covered: bool,
    /// Crime safety, `0..=1`.
    pub safety: f32,
    /// Land-value cache is present and valid.
    pub land_values_open: bool,
    /// Number of cached land-value entries.
    pub land_value_count: u64,
    /// Sum of cached land values.
    pub land_value_total: f64,
    /// Completed buildings provide a live condition average.
    pub condition_available: bool,
    /// Mean live condition of completed buildings, `0..=1`.
    pub average_condition: f32,
    /// Completed buildings counted in the condition average.
    pub condition_buildings: u64,
    /// Treasury is open for this seed.
    pub economy_open: bool,
    /// Treasury net cash flow per game day.
    pub daily_net: f64,
    /// Treasury bankruptcy flag.
    pub bankrupt: bool,
    /// Resident tax per game day.
    pub tax_per_resident_per_day: f64,
}

/// One fixed happiness factor in the breakdown payload.
#[derive(Debug, Clone, PartialEq)]
pub struct HappinessFactor {
    /// Stable factor id (`food`, `water_service`, ...).
    pub id: &'static str,
    /// Logical group (`needs`, `work`, `utilities`, ...).
    pub group: &'static str,
    /// True for the five exact formula contributors.
    pub exact: bool,
    /// Keyed label lookup.
    pub label_key: &'static str,
    /// English fallback label.
    pub label: &'static str,
    /// Raw value, when available.
    pub value: Option<f64>,
    /// Raw value unit (`share`, `m`, `multiplier`, `currency_per_day`).
    pub unit: &'static str,
    /// Signed weight in the aggregate formula; `0.0` for diagnostic factors.
    pub weight: f64,
    /// Signed contribution to the reported happiness score; `None` when
    /// unavailable. Always `0.0` for available diagnostic factors.
    pub contribution: Option<f64>,
    /// Status token.
    pub status: FactorStatus,
    /// Whether the raw value is backed by real derived state.
    pub available: bool,
    /// Unavailable reason, if any.
    pub reason: Option<FactorReason>,
    /// Suggested remediation key when the factor is warn or bad.
    pub remediation_key: Option<&'static str>,
    /// Suggested remediation English fallback when the factor is warn or bad.
    pub remediation: Option<&'static str>,
    /// Existing advisor code reused for this factor, when one exists.
    pub advisor_code: &'static str,
}

/// Complete breakdown result for one city snapshot.
#[derive(Debug, Clone, PartialEq)]
pub struct HappinessBreakdown {
    /// Residents exist and the exact formula is available.
    pub available: bool,
    /// No residents (or no world) so there is nothing to score.
    pub empty: bool,
    /// Reason the breakdown is empty.
    pub empty_reason: Option<FactorReason>,
    /// Fixed sorted factor list (18 entries).
    pub factors: Vec<HappinessFactor>,
    /// Id of the largest exact contributor, tie-broken by ascending id.
    pub top_driver_id: Option<&'static str>,
    /// Reported resident-weighted happiness used for reconciliation.
    pub reported_happiness: f64,
    /// Sum of the exact factor contributions.
    pub contribution_sum: f64,
    /// `reported_happiness - contribution_sum`.
    pub reconcile_delta: f64,
}

impl HappinessBreakdown {
    /// Whether the exact contributions reconcile with the reported score.
    #[must_use]
    pub fn reconcile_ok(&self) -> bool {
        self.reconcile_delta.abs() <= f64::from(RECONCILE_TOLERANCE)
    }

    /// The top exact contributing factor, if available.
    #[must_use]
    pub fn top_driver(&self) -> Option<&HappinessFactor> {
        let id = self.top_driver_id?;
        self.factors.iter().find(|factor| factor.id == id)
    }
}

fn sanitize_share(value: f32) -> f64 {
    if value.is_finite() {
        f64::from(value.clamp(0.0, 1.0))
    } else {
        0.0
    }
}

fn sanitize_non_negative(value: f64) -> f64 {
    if value.is_finite() {
        value.max(0.0)
    } else {
        0.0
    }
}

fn higher_better(value: f64, good: f64, neutral: f64, warn: f64) -> FactorStatus {
    if value >= good {
        FactorStatus::Good
    } else if value >= neutral {
        FactorStatus::Neutral
    } else if value >= warn {
        FactorStatus::Warn
    } else {
        FactorStatus::Bad
    }
}

fn lower_better(value: f64, good: f64, neutral: f64, warn: f64) -> FactorStatus {
    if value <= good {
        FactorStatus::Good
    } else if value <= neutral {
        FactorStatus::Neutral
    } else if value <= warn {
        FactorStatus::Warn
    } else {
        FactorStatus::Bad
    }
}

fn service_status(value: f64) -> FactorStatus {
    // Matches the advisor's critical (<0.25) and warning (<0.99) supplies,
    // with a neutral band at 0.75..0.99.
    higher_better(value, 0.99, 0.75, 0.25)
}

fn is_low(status: FactorStatus) -> bool {
    matches!(status, FactorStatus::Warn | FactorStatus::Bad)
}

#[allow(clippy::too_many_arguments)]
fn factor(
    id: &'static str,
    group: &'static str,
    exact: bool,
    label_key: &'static str,
    label: &'static str,
    value: Option<f64>,
    unit: &'static str,
    weight: f64,
    contribution: Option<f64>,
    status: FactorStatus,
    reason: Option<FactorReason>,
    remediation_key: Option<&'static str>,
    remediation: Option<&'static str>,
    advisor_code: &'static str,
) -> HappinessFactor {
    let available = reason.is_none() && value.is_some();
    let (remediation_key, remediation) = if available && is_low(status) {
        (remediation_key, remediation)
    } else {
        (None, None)
    };
    HappinessFactor {
        id,
        group,
        exact,
        label_key,
        label,
        value,
        unit,
        weight,
        contribution: if available { contribution } else { None },
        status: if available {
            status
        } else {
            FactorStatus::Unavailable
        },
        available,
        reason,
        remediation_key,
        remediation,
        advisor_code,
    }
}

#[allow(clippy::too_many_arguments)]
fn unavailable(
    id: &'static str,
    group: &'static str,
    exact: bool,
    label_key: &'static str,
    label: &'static str,
    unit: &'static str,
    weight: f64,
    reason: FactorReason,
    advisor_code: &'static str,
) -> HappinessFactor {
    factor(
        id,
        group,
        exact,
        label_key,
        label,
        None,
        unit,
        weight,
        None,
        FactorStatus::Unavailable,
        Some(reason),
        None,
        None,
        advisor_code,
    )
}

fn unavailable_all(reason: FactorReason) -> Vec<HappinessFactor> {
    vec![
        unavailable(
            "budget",
            "finance",
            false,
            "base.ui.happiness.factor.budget",
            "Budget",
            "currency_per_day",
            0.0,
            reason,
            "city.budget_deficit",
        ),
        unavailable(
            "clinic",
            "services",
            false,
            "base.ui.happiness.factor.clinic",
            "Clinic coverage",
            "share",
            0.0,
            reason,
            "city.clinic_shortage",
        ),
        unavailable(
            "commute",
            "work",
            true,
            "base.ui.happiness.factor.commute",
            "Commute",
            "m",
            f64::from(COMMUTE_WEIGHT),
            reason,
            "city.long_commutes",
        ),
        unavailable(
            "condition",
            "condition",
            false,
            "base.ui.happiness.factor.condition",
            "Building condition",
            "share",
            0.0,
            reason,
            "",
        ),
        unavailable(
            "employment",
            "work",
            true,
            "base.ui.happiness.factor.employment",
            "Employment",
            "share",
            f64::from(EMPLOYMENT_WEIGHT),
            reason,
            "city.unemployment",
        ),
        unavailable(
            "fire",
            "services",
            false,
            "base.ui.happiness.factor.fire",
            "Fire coverage",
            "share",
            0.0,
            reason,
            "city.fire_shortage",
        ),
        unavailable(
            "food",
            "needs",
            true,
            "base.ui.happiness.factor.food",
            "Food",
            "share",
            f64::from(NEEDS_FACTOR_WEIGHT),
            reason,
            "city.food_shortage",
        ),
        unavailable(
            "health",
            "health",
            false,
            "base.ui.happiness.factor.health",
            "Sick share",
            "share",
            0.0,
            reason,
            "city.clinic_shortage",
        ),
        unavailable(
            "housing",
            "housing",
            false,
            "base.ui.happiness.factor.housing",
            "Housing occupancy",
            "share",
            0.0,
            reason,
            "city.vacant_homes",
        ),
        unavailable(
            "land_value",
            "land",
            false,
            "base.ui.happiness.factor.land_value",
            "Land value",
            "multiplier",
            0.0,
            reason,
            "",
        ),
        unavailable(
            "police",
            "services",
            false,
            "base.ui.happiness.factor.police",
            "Police coverage",
            "share",
            0.0,
            reason,
            "city.police_shortage",
        ),
        unavailable(
            "power_service",
            "utilities",
            false,
            "base.ui.happiness.factor.power_service",
            "Power coverage",
            "share",
            0.0,
            reason,
            "city.power_shortage",
        ),
        unavailable(
            "rest",
            "needs",
            true,
            "base.ui.happiness.factor.rest",
            "Rest",
            "share",
            f64::from(NEEDS_FACTOR_WEIGHT),
            reason,
            "city.power_shortage",
        ),
        unavailable(
            "safety",
            "safety",
            false,
            "base.ui.happiness.factor.safety",
            "Crime safety",
            "share",
            0.0,
            reason,
            "city.police_shortage",
        ),
        unavailable(
            "school",
            "services",
            false,
            "base.ui.happiness.factor.school",
            "School coverage",
            "share",
            0.0,
            reason,
            "city.school_shortage",
        ),
        unavailable(
            "taxes",
            "finance",
            false,
            "base.ui.happiness.factor.taxes",
            "Resident tax",
            "currency_per_day",
            0.0,
            reason,
            "",
        ),
        unavailable(
            "water",
            "needs",
            true,
            "base.ui.happiness.factor.water",
            "Water",
            "share",
            f64::from(NEEDS_FACTOR_WEIGHT),
            reason,
            "city.water_shortage",
        ),
        unavailable(
            "water_service",
            "utilities",
            false,
            "base.ui.happiness.factor.water_service",
            "Water coverage",
            "share",
            0.0,
            reason,
            "city.water_shortage",
        ),
    ]
}

fn top_driver(factors: &[HappinessFactor]) -> Option<&'static str> {
    let mut best: Option<(&'static str, f64)> = None;
    for factor in factors {
        if !factor.available || !factor.exact {
            continue;
        }
        let value = factor.contribution.unwrap_or(0.0).abs();
        if !value.is_finite() {
            continue;
        }
        match best {
            None => best = Some((factor.id, value)),
            Some((best_id, best_value)) => {
                if value > best_value || (value == best_value && factor.id < best_id) {
                    best = Some((factor.id, value));
                }
            }
        }
    }
    best.map(|(id, _)| id)
}

/// Build the fixed-factor happiness breakdown from exact terms and diagnostics.
#[must_use]
pub fn breakdown(
    exact: &ExactHappiness,
    diagnostics: &HappinessDiagnostics,
    reported_happiness: f64,
) -> HappinessBreakdown {
    if exact.population == 0 {
        let reason = if diagnostics.world_open {
            REASON_NO_RESIDENTS
        } else {
            REASON_NO_WORLD
        };
        let factors = unavailable_all(reason);
        let contribution_sum = 0.0;
        let reconcile_delta = if reported_happiness.is_finite() {
            reported_happiness - contribution_sum
        } else {
            0.0
        };
        return HappinessBreakdown {
            available: false,
            empty: true,
            empty_reason: Some(reason),
            factors,
            top_driver_id: None,
            reported_happiness: if reported_happiness.is_finite() {
                reported_happiness
            } else {
                0.0
            },
            contribution_sum,
            reconcile_delta,
        };
    }

    let reported = if reported_happiness.is_finite() {
        reported_happiness.clamp(0.0, 1.0)
    } else {
        0.0
    };
    let mut factors = Vec::with_capacity(FACTOR_IDS.len());

    // Exact contributors. Values are resident-weighted averages; weights are
    // exactly the formula weights and contributions are the resident-weighted
    // terms from `Household::happiness_terms`.
    let food = sanitize_share(exact.food as f32);
    let food_status = higher_better(food, 0.75, 0.50, 0.25);
    factors.push(factor(
        "food",
        "needs",
        true,
        "base.ui.happiness.factor.food",
        "Food",
        Some(food),
        "share",
        f64::from(NEEDS_FACTOR_WEIGHT),
        Some(exact.food_contribution),
        food_status,
        None,
        Some("base.ui.happiness.action.food"),
        Some("Build farms or hunters"),
        "city.food_shortage",
    ));

    let water = sanitize_share(exact.water as f32);
    let water_status = higher_better(water, 0.75, 0.50, 0.25);
    factors.push(factor(
        "water",
        "needs",
        true,
        "base.ui.happiness.factor.water",
        "Water",
        Some(water),
        "share",
        f64::from(NEEDS_FACTOR_WEIGHT),
        Some(exact.water_contribution),
        water_status,
        None,
        Some("base.ui.happiness.action.water"),
        Some("Build water sites"),
        "city.water_shortage",
    ));

    let rest = sanitize_share(exact.rest as f32);
    let rest_status = higher_better(rest, 0.75, 0.50, 0.25);
    factors.push(factor(
        "rest",
        "needs",
        true,
        "base.ui.happiness.factor.rest",
        "Rest",
        Some(rest),
        "share",
        f64::from(NEEDS_FACTOR_WEIGHT),
        Some(exact.rest_contribution),
        rest_status,
        None,
        Some("base.ui.happiness.action.rest"),
        Some("Add power for rest"),
        "city.power_shortage",
    ));

    let employment = sanitize_share(exact.employment as f32);
    let employment_status = higher_better(employment, 0.90, 0.75, 0.50);
    factors.push(factor(
        "employment",
        "work",
        true,
        "base.ui.happiness.factor.employment",
        "Employment",
        Some(employment),
        "share",
        f64::from(EMPLOYMENT_WEIGHT),
        Some(exact.employment_contribution),
        employment_status,
        None,
        Some("base.ui.happiness.action.jobs"),
        Some("Add jobs or keep residents employed"),
        "city.unemployment",
    ));

    let commute_m = if exact.commute_m.is_finite() {
        exact.commute_m.max(0.0)
    } else {
        0.0
    };
    let commute_score = sanitize_share(exact.commute_score as f32);
    let commute_status = higher_better(commute_score, 0.75, 0.50, 0.25);
    factors.push(factor(
        "commute",
        "work",
        true,
        "base.ui.happiness.factor.commute",
        "Commute",
        Some(commute_m),
        "m",
        f64::from(COMMUTE_WEIGHT),
        Some(exact.commute_contribution),
        commute_status,
        None,
        Some("base.ui.happiness.action.commute"),
        Some("Place homes near jobs"),
        "city.long_commutes",
    ));

    // Diagnostic: housing occupancy / vacancies.
    if diagnostics.housing_capacity == 0 {
        factors.push(unavailable(
            "housing",
            "housing",
            false,
            "base.ui.happiness.factor.housing",
            "Housing occupancy",
            "share",
            0.0,
            REASON_NO_HOUSING,
            "city.vacant_homes",
        ));
    } else {
        let occupancy = ((exact.population as f64 / diagnostics.housing_capacity as f64)
            .clamp(0.0, 1.0))
        .max(0.0);
        let status = if diagnostics.vacancies == 0 || occupancy >= 0.95 {
            FactorStatus::Good
        } else if occupancy >= 0.75 {
            FactorStatus::Neutral
        } else if occupancy > 0.0 {
            FactorStatus::Warn
        } else {
            FactorStatus::Bad
        };
        factors.push(factor(
            "housing",
            "housing",
            false,
            "base.ui.happiness.factor.housing",
            "Housing occupancy",
            Some(occupancy),
            "share",
            0.0,
            Some(0.0),
            status,
            None,
            Some("base.ui.happiness.action.housing"),
            Some("Fill vacant homes or add jobs"),
            "city.vacant_homes",
        ));
    }

    // Diagnostic: utility coverage.
    if !diagnostics.utilities_open {
        factors.push(unavailable(
            "water_service",
            "utilities",
            false,
            "base.ui.happiness.factor.water_service",
            "Water coverage",
            "share",
            0.0,
            REASON_UTILITIES_CLOSED,
            "city.water_shortage",
        ));
        factors.push(unavailable(
            "power_service",
            "utilities",
            false,
            "base.ui.happiness.factor.power_service",
            "Power coverage",
            "share",
            0.0,
            REASON_UTILITIES_CLOSED,
            "city.power_shortage",
        ));
    } else {
        let water_supply = sanitize_share(diagnostics.water_supply);
        factors.push(factor(
            "water_service",
            "utilities",
            false,
            "base.ui.happiness.factor.water_service",
            "Water coverage",
            Some(water_supply),
            "share",
            0.0,
            Some(0.0),
            service_status(water_supply),
            None,
            Some("base.ui.happiness.action.water"),
            Some("Build water sites"),
            "city.water_shortage",
        ));
        let power_supply = sanitize_share(diagnostics.power_supply);
        factors.push(factor(
            "power_service",
            "utilities",
            false,
            "base.ui.happiness.factor.power_service",
            "Power coverage",
            Some(power_supply),
            "share",
            0.0,
            Some(0.0),
            service_status(power_supply),
            None,
            Some("base.ui.happiness.action.power"),
            Some("Build power sites"),
            "city.power_shortage",
        ));
    }

    // Diagnostic: civic service coverage.
    if !diagnostics.services_open {
        for (id, key, label, fallback_action, advisor) in [
            (
                "school",
                "base.ui.happiness.factor.school",
                "School coverage",
                ("base.ui.happiness.action.school", "Build schools"),
                "city.school_shortage",
            ),
            (
                "clinic",
                "base.ui.happiness.factor.clinic",
                "Clinic coverage",
                ("base.ui.happiness.action.clinic", "Build clinics"),
                "city.clinic_shortage",
            ),
            (
                "fire",
                "base.ui.happiness.factor.fire",
                "Fire coverage",
                ("base.ui.happiness.action.fire", "Build fire stations"),
                "city.fire_shortage",
            ),
            (
                "police",
                "base.ui.happiness.factor.police",
                "Police coverage",
                ("base.ui.happiness.action.police", "Build police stations"),
                "city.police_shortage",
            ),
        ] {
            let _ = fallback_action;
            factors.push(unavailable(
                id,
                "services",
                false,
                key,
                label,
                "share",
                0.0,
                REASON_SERVICES_CLOSED,
                advisor,
            ));
        }
    } else {
        for (id, key, label, value, action_key, action_label, advisor) in [
            (
                "school",
                "base.ui.happiness.factor.school",
                "School coverage",
                diagnostics.school_supply,
                "base.ui.happiness.action.school",
                "Build schools",
                "city.school_shortage",
            ),
            (
                "clinic",
                "base.ui.happiness.factor.clinic",
                "Clinic coverage",
                diagnostics.clinic_supply,
                "base.ui.happiness.action.clinic",
                "Build clinics",
                "city.clinic_shortage",
            ),
            (
                "fire",
                "base.ui.happiness.factor.fire",
                "Fire coverage",
                diagnostics.fire_supply,
                "base.ui.happiness.action.fire",
                "Build fire stations",
                "city.fire_shortage",
            ),
            (
                "police",
                "base.ui.happiness.factor.police",
                "Police coverage",
                diagnostics.police_supply,
                "base.ui.happiness.action.police",
                "Build police stations",
                "city.police_shortage",
            ),
        ] {
            let supply = sanitize_share(value);
            factors.push(factor(
                id,
                "services",
                false,
                key,
                label,
                Some(supply),
                "share",
                0.0,
                Some(0.0),
                service_status(supply),
                None,
                Some(action_key),
                Some(action_label),
                advisor,
            ));
        }
    }

    // Diagnostic: sickness share (lower is better).
    if !diagnostics.health_open {
        factors.push(unavailable(
            "health",
            "health",
            false,
            "base.ui.happiness.factor.health",
            "Sick share",
            "share",
            0.0,
            REASON_HEALTH_CLOSED,
            "city.clinic_shortage",
        ));
    } else if !diagnostics.health_tracked {
        factors.push(unavailable(
            "health",
            "health",
            false,
            "base.ui.happiness.factor.health",
            "Sick share",
            "share",
            0.0,
            REASON_HEALTH_UNTRACKED,
            "city.clinic_shortage",
        ));
    } else {
        let sick_share = sanitize_share(diagnostics.sick_share);
        let status = lower_better(sick_share, 0.02, 0.05, 0.10);
        factors.push(factor(
            "health",
            "health",
            false,
            "base.ui.happiness.factor.health",
            "Sick share",
            Some(sick_share),
            "share",
            0.0,
            Some(0.0),
            status,
            None,
            Some("base.ui.happiness.action.clinic"),
            Some("Build clinics"),
            "city.clinic_shortage",
        ));
    }

    // Diagnostic: crime safety.
    if !diagnostics.crime_open {
        factors.push(unavailable(
            "safety",
            "safety",
            false,
            "base.ui.happiness.factor.safety",
            "Crime safety",
            "share",
            0.0,
            REASON_CRIME_CLOSED,
            "city.police_shortage",
        ));
    } else if !diagnostics.crime_covered {
        factors.push(unavailable(
            "safety",
            "safety",
            false,
            "base.ui.happiness.factor.safety",
            "Crime safety",
            "share",
            0.0,
            REASON_NO_POLICE_COVERAGE,
            "city.police_shortage",
        ));
    } else {
        let safety = sanitize_share(diagnostics.safety);
        let status = higher_better(safety, 0.90, 0.70, 0.40);
        factors.push(factor(
            "safety",
            "safety",
            false,
            "base.ui.happiness.factor.safety",
            "Crime safety",
            Some(safety),
            "share",
            0.0,
            Some(0.0),
            status,
            None,
            Some("base.ui.happiness.action.police"),
            Some("Build police stations"),
            "city.police_shortage",
        ));
    }

    // Diagnostic: cached land value.
    if !diagnostics.land_values_open {
        factors.push(unavailable(
            "land_value",
            "land",
            false,
            "base.ui.happiness.factor.land_value",
            "Land value",
            "multiplier",
            0.0,
            REASON_LAND_VALUES_CLOSED,
            "",
        ));
    } else if diagnostics.land_value_count == 0 {
        factors.push(unavailable(
            "land_value",
            "land",
            false,
            "base.ui.happiness.factor.land_value",
            "Land value",
            "multiplier",
            0.0,
            REASON_NO_LAND_VALUES,
            "",
        ));
    } else {
        let average = sanitize_non_negative(diagnostics.land_value_total)
            / diagnostics.land_value_count as f64;
        let status = higher_better(average, 1.5, 1.0, 0.75);
        factors.push(factor(
            "land_value",
            "land",
            false,
            "base.ui.happiness.factor.land_value",
            "Land value",
            Some(average),
            "multiplier",
            0.0,
            Some(0.0),
            status,
            None,
            Some("base.ui.happiness.action.land_value"),
            Some("Add services and parks, repair"),
            "",
        ));
    }

    // Diagnostic: live building condition.
    if !diagnostics.condition_available || diagnostics.condition_buildings == 0 {
        let reason = if diagnostics.world_open {
            REASON_NO_COMPLETED_BUILDINGS
        } else {
            REASON_NO_WORLD
        };
        factors.push(unavailable(
            "condition",
            "condition",
            false,
            "base.ui.happiness.factor.condition",
            "Building condition",
            "share",
            0.0,
            reason,
            "",
        ));
    } else {
        let condition = sanitize_share(diagnostics.average_condition);
        let status = higher_better(condition, 0.75, 0.50, 0.25);
        factors.push(factor(
            "condition",
            "condition",
            false,
            "base.ui.happiness.factor.condition",
            "Building condition",
            Some(condition),
            "share",
            0.0,
            Some(0.0),
            status,
            None,
            Some("base.ui.happiness.action.repair"),
            Some("Repair damaged buildings"),
            "",
        ));
    }

    // Diagnostic: treasury cash flow.
    if !diagnostics.economy_open {
        factors.push(unavailable(
            "budget",
            "finance",
            false,
            "base.ui.happiness.factor.budget",
            "Budget",
            "currency_per_day",
            0.0,
            REASON_TREASURY_CLOSED,
            "city.budget_deficit",
        ));
        factors.push(unavailable(
            "taxes",
            "finance",
            false,
            "base.ui.happiness.factor.taxes",
            "Resident tax",
            "currency_per_day",
            0.0,
            REASON_TREASURY_CLOSED,
            "",
        ));
    } else {
        let daily_net = if diagnostics.daily_net.is_finite() {
            diagnostics.daily_net
        } else {
            0.0
        };
        let budget_status = if diagnostics.bankrupt {
            FactorStatus::Bad
        } else if daily_net > 0.0 {
            FactorStatus::Good
        } else if daily_net == 0.0 {
            FactorStatus::Neutral
        } else {
            FactorStatus::Warn
        };
        let budget_advisor = if diagnostics.bankrupt {
            "city.bankrupt"
        } else if daily_net < 0.0 {
            "city.budget_deficit"
        } else {
            ""
        };
        factors.push(factor(
            "budget",
            "finance",
            false,
            "base.ui.happiness.factor.budget",
            "Budget",
            Some(daily_net),
            "currency_per_day",
            0.0,
            Some(0.0),
            budget_status,
            None,
            Some("base.ui.happiness.action.budget"),
            Some("Review taxes and upkeep"),
            budget_advisor,
        ));
        let tax = sanitize_non_negative(diagnostics.tax_per_resident_per_day);
        let default_tax = DEFAULT_TAX_PER_RESIDENT_PER_DAY;
        let tax_status = lower_better(tax, default_tax, default_tax * 1.5, default_tax * 2.5);
        factors.push(factor(
            "taxes",
            "finance",
            false,
            "base.ui.happiness.factor.taxes",
            "Resident tax",
            Some(tax),
            "currency_per_day",
            0.0,
            Some(0.0),
            tax_status,
            None,
            Some("base.ui.happiness.action.taxes"),
            Some("Reduce taxes"),
            "",
        ));
    }

    // Stable ascending id order regardless of insertion order above.
    factors.sort_by(|left, right| left.id.cmp(right.id));
    debug_assert_eq!(factors.len(), FACTOR_IDS.len());
    let contribution_sum: f64 = factors
        .iter()
        .filter(|factor| factor.available && factor.exact)
        .filter_map(|factor| factor.contribution)
        .sum();
    let reconcile_delta = reported - contribution_sum;
    let top = top_driver(&factors);
    HappinessBreakdown {
        available: true,
        empty: false,
        empty_reason: None,
        factors,
        top_driver_id: top,
        reported_happiness: reported,
        contribution_sum,
        reconcile_delta,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::construction::ConstructionStore;
    use crate::metrics::summarize;
    use crate::placement::{Placement, PlacementStore};
    use crate::population::Household;

    fn household(
        residents: u32,
        workers: u32,
        food: f32,
        water: f32,
        rest: f32,
        commute_m: f32,
    ) -> Household {
        Household {
            capacity: residents.max(1),
            residents,
            workers,
            food,
            water,
            rest,
            commute_m,
            commute_time_s: 0.0,
            income_per_day: 0.0,
            home: [0.0, 0.0],
            workplace_id: None,
        }
    }

    fn placement(id: u64, capacity: u32) -> Placement {
        Placement {
            id,
            blueprint_id: format!("local:test_{id}"),
            blueprint_hash: "blake3:test".to_string(),
            blueprint_path: format!("/tmp/test_{id}.tsbp"),
            blueprint_ref: None,
            name: format!("Test {id}"),
            center: [0.0, 0.0, 0.0],
            rotation_deg: 0,
            footprint_m: [8.0, 8.0],
            bounds_m: [8.0, 6.0, 8.0],
            foundation_m: 0.0,
            material_cost: 1.0,
            resident_capacity: capacity,
            job_slots: 0,
            solid_voxels: 100,
            structure: None,
            condition: 1.0,
            condition_at_s: None,
            upgrade_tier: 0,
        }
    }

    #[test]
    fn household_terms_match_household_happiness_and_weights() {
        let cases = [
            (2, 2, 0.8, 0.6, 0.9, 40.0),
            (4, 1, 0.2, 0.3, 0.4, 250.0),
            (3, 0, 1.0, 1.0, 0.0, 0.0),
        ];
        for (residents, workers, food, water, rest, commute_m) in cases {
            let h = household(residents, workers, food, water, rest, commute_m);
            let terms = h.happiness_terms();
            assert_eq!(terms.total, h.happiness());
            assert_eq!(terms.food, NEEDS_FACTOR_WEIGHT * food);
            assert_eq!(terms.water, NEEDS_FACTOR_WEIGHT * water);
            assert_eq!(terms.rest, NEEDS_FACTOR_WEIGHT * rest);
            assert!((terms.contribution_sum() - terms.total).abs() < 1.0e-5);
        }
        assert_eq!(household_happiness(1.0, 1.0, 1.0, 2, 2, 0.0), 1.0);
        assert_eq!(household_happiness(1.0, 1.0, 1.0, 0, 0, 0.0), 0.0);
        assert_eq!(
            household_terms(1.0, 1.0, 1.0, 1, 1, 100.0).commute_score,
            0.5
        );
    }

    #[test]
    fn exact_breakdown_reconciles_with_metrics_happiness() {
        let mut placements = PlacementStore::new(2026);
        placements.placements.push(placement(1, 2));
        placements.placements.push(placement(2, 3));
        let mut construction = ConstructionStore::new(4, 1_000_000);
        for id in [1, 2] {
            construction.add_site(id, 100).expect("site");
            construction.sites.get_mut(&id).expect("site").phase =
                crate::construction::ConstructionPhase::Complete;
        }
        let mut runtime = CityRuntime::new(2026);
        runtime
            .households
            .insert(1, household(2, 2, 0.8, 0.2, 0.6, 30.0));
        runtime
            .households
            .insert(2, household(3, 1, 0.3, 0.1, 0.5, 180.0));
        let complete: BTreeSet<u64> = [1, 2].into_iter().collect();
        let exact = exact_from_runtime(Some(&runtime), &complete);
        let summary = summarize(&placements, &construction, &runtime, 0);
        assert_eq!(exact.population, 5);
        assert_eq!(exact.households, 2);
        assert!((exact.happiness - f64::from(summary.happiness)).abs() < 1.0e-5);

        let diagnostics = HappinessDiagnostics {
            world_open: true,
            housing_capacity: 5,
            vacancies: 0,
            utilities_open: true,
            water_supply: 0.5,
            power_supply: 0.25,
            services_open: true,
            school_supply: 1.0,
            clinic_supply: 0.5,
            fire_supply: 0.0,
            police_supply: 0.8,
            health_open: true,
            health_tracked: true,
            sick_share: 0.03,
            crime_open: true,
            crime_covered: true,
            safety: 0.95,
            land_values_open: true,
            land_value_count: 2,
            land_value_total: 2.4,
            condition_available: true,
            average_condition: 0.8,
            condition_buildings: 2,
            economy_open: true,
            daily_net: 12.0,
            bankrupt: false,
            tax_per_resident_per_day: 8.0,
        };
        let report = breakdown(&exact, &diagnostics, f64::from(summary.happiness));
        assert!(report.available);
        assert!(!report.empty);
        assert!(report.reconcile_ok());
        assert!(report.reconcile_delta.abs() < 1.0e-5);
        assert_eq!(report.factors.len(), FACTOR_IDS.len());
        let ids: Vec<&str> = report.factors.iter().map(|factor| factor.id).collect();
        assert_eq!(ids, FACTOR_IDS);
        let exact_count = report.factors.iter().filter(|factor| factor.exact).count();
        let diagnostic_count = report.factors.iter().filter(|factor| !factor.exact).count();
        assert_eq!(exact_count, 5);
        assert_eq!(diagnostic_count, 13);
        assert!(report
            .factors
            .iter()
            .filter(|f| !f.exact)
            .all(|f| f.weight == 0.0 && f.contribution == Some(0.0)));
        assert_eq!(report.top_driver_id, Some("employment"));
        let food = report.factors.iter().find(|f| f.id == "food").unwrap();
        assert!(!food.remediation_key.is_some() || food.status != FactorStatus::Good);
        let water = report.factors.iter().find(|f| f.id == "water").unwrap();
        assert_eq!(water.status, FactorStatus::Bad);
        assert_eq!(
            water.remediation_key,
            Some("base.ui.happiness.action.water")
        );
        let school = report.factors.iter().find(|f| f.id == "school").unwrap();
        assert_eq!(school.status, FactorStatus::Good);
        assert!(school.remediation_key.is_none());
    }

    #[test]
    fn empty_and_closed_stores_are_unavailable_with_reasons() {
        let no_world = breakdown(
            &ExactHappiness::default(),
            &HappinessDiagnostics::default(),
            0.0,
        );
        assert!(!no_world.available);
        assert!(no_world.empty);
        assert_eq!(no_world.empty_reason.map(|r| r.code), Some("no_world"));
        assert!(no_world
            .factors
            .iter()
            .all(|f| !f.available && f.status == FactorStatus::Unavailable));
        assert!(no_world
            .factors
            .iter()
            .all(|f| f.value.is_none() && f.contribution.is_none()));

        let mut runtime = CityRuntime::new(2026);
        runtime
            .households
            .insert(1, household(2, 1, 0.5, 0.5, 0.5, 10.0));
        let complete: BTreeSet<u64> = [1].into_iter().collect();
        let exact = exact_from_runtime(Some(&runtime), &complete);
        let diag = HappinessDiagnostics {
            world_open: true,
            housing_capacity: 2,
            vacancies: 0,
            ..HappinessDiagnostics::default()
        };
        let report = breakdown(&exact, &diag, exact.happiness);
        assert!(report.available);
        assert!(report.reconcile_ok());
        let by_id = |id: &str| report.factors.iter().find(|f| f.id == id).unwrap();
        assert_eq!(
            by_id("water_service").reason.map(|r| r.code),
            Some("utilities_closed")
        );
        assert_eq!(
            by_id("power_service").reason.map(|r| r.code),
            Some("utilities_closed")
        );
        assert_eq!(
            by_id("school").reason.map(|r| r.code),
            Some("services_closed")
        );
        assert_eq!(
            by_id("health").reason.map(|r| r.code),
            Some("health_closed")
        );
        assert_eq!(by_id("safety").reason.map(|r| r.code), Some("crime_closed"));
        assert_eq!(
            by_id("land_value").reason.map(|r| r.code),
            Some("land_values_closed")
        );
        assert_eq!(
            by_id("condition").reason.map(|r| r.code),
            Some("no_completed_buildings")
        );
        assert_eq!(
            by_id("budget").reason.map(|r| r.code),
            Some("treasury_closed")
        );
        assert!(by_id("water_service").value.is_none());
        assert_eq!(report.top_driver_id, Some("commute"));
    }

    #[test]
    fn status_thresholds_and_remediation() {
        assert_eq!(higher_better(0.75, 0.75, 0.5, 0.25), FactorStatus::Good);
        assert_eq!(higher_better(0.74, 0.75, 0.5, 0.25), FactorStatus::Neutral);
        assert_eq!(higher_better(0.5, 0.75, 0.5, 0.25), FactorStatus::Neutral);
        assert_eq!(higher_better(0.49, 0.75, 0.5, 0.25), FactorStatus::Warn);
        assert_eq!(higher_better(0.25, 0.75, 0.5, 0.25), FactorStatus::Warn);
        assert_eq!(higher_better(0.24, 0.75, 0.5, 0.25), FactorStatus::Bad);
        assert_eq!(lower_better(0.02, 0.02, 0.05, 0.10), FactorStatus::Good);
        assert_eq!(lower_better(0.051, 0.02, 0.05, 0.10), FactorStatus::Warn);
        assert_eq!(lower_better(0.11, 0.02, 0.05, 0.10), FactorStatus::Bad);
        assert_eq!(service_status(0.99), FactorStatus::Good);
        assert_eq!(service_status(0.98), FactorStatus::Neutral);
        assert_eq!(service_status(0.25), FactorStatus::Warn);
        assert_eq!(service_status(0.24), FactorStatus::Bad);
    }

    #[test]
    fn diagnostics_are_reported_and_tie_breaks_are_stable() {
        let mut runtime = CityRuntime::new(2026);
        runtime
            .households
            .insert(1, household(2, 1, 0.5, 0.5, 0.5, 60.0));
        let complete: BTreeSet<u64> = [1].into_iter().collect();
        let exact = exact_from_runtime(Some(&runtime), &complete);
        let diag = HappinessDiagnostics {
            world_open: true,
            housing_capacity: 4,
            vacancies: 2,
            utilities_open: true,
            water_supply: 0.5,
            power_supply: 0.25,
            services_open: true,
            school_supply: 1.0,
            clinic_supply: 0.99,
            fire_supply: 0.0,
            police_supply: 0.4,
            health_open: true,
            health_tracked: true,
            sick_share: 0.03,
            crime_open: true,
            crime_covered: true,
            safety: 0.75,
            land_values_open: true,
            land_value_count: 2,
            land_value_total: 1.8,
            condition_available: true,
            average_condition: 0.6,
            condition_buildings: 2,
            economy_open: true,
            daily_net: -20.0,
            bankrupt: false,
            tax_per_resident_per_day: 15.0,
        };
        let report = breakdown(&exact, &diag, exact.happiness);
        assert!(report.reconcile_ok());
        let by_id = |id: &str| report.factors.iter().find(|f| f.id == id).unwrap();
        assert_eq!(by_id("water_service").status, FactorStatus::Warn);
        assert_eq!(by_id("power_service").status, FactorStatus::Warn);
        assert_eq!(by_id("fire").status, FactorStatus::Bad);
        assert_eq!(by_id("police").status, FactorStatus::Warn);
        assert_eq!(by_id("safety").status, FactorStatus::Neutral);
        assert_eq!(by_id("land_value").value, Some(0.9));
        assert_eq!(by_id("land_value").status, FactorStatus::Warn);
        assert_eq!(by_id("condition").status, FactorStatus::Neutral);
        assert_eq!(by_id("budget").status, FactorStatus::Warn);
        assert_eq!(by_id("budget").advisor_code, "city.budget_deficit");
        assert_eq!(by_id("taxes").status, FactorStatus::Warn);
        assert_eq!(
            by_id("taxes").remediation_key,
            Some("base.ui.happiness.action.taxes")
        );
        assert_eq!(by_id("housing").status, FactorStatus::Warn);
        assert_eq!(report.top_driver_id, Some("employment"));
        let again = breakdown(&exact, &diag, exact.happiness);
        assert_eq!(report, again);
    }
}
