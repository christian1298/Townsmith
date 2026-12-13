//! Monthly budget breakdown over the treasury ledger.
//!
//! This is a pure accessor: it reads one validated snapshot of the existing
//! ledger rates and city counts and returns one deterministic monthly budget.
//! It adds no save field, no checksum, and no ledger mutation, so a city with
//! no district weights or services keeps its existing treasury JSON.
//!
//! The treasury stores daily rates plus a few cumulative counters, not monthly
//! buckets. The breakdown therefore reports the current month at the live
//! rates over a fixed [`MONTH_DAYS`] game-day month. Categories the ledger
//! cannot window (construction and refunds) stay [`None`] instead of being
//! reported as a fabricated zero.

use std::cmp::Ordering;

use crate::policy::{
    DEFAULT_DISTRICT_ZONE_TAX_RATE, MAX_DISTRICT_ZONE_TAX_RATE, MIN_DISTRICT_ZONE_TAX_RATE,
};

/// Length of one budget month in game days.
pub const MONTH_DAYS: u32 = 30;

/// Largest number of contributors kept for one category.
pub const MAX_CONTRIBUTORS: usize = 3;

/// Whether a category adds to or subtracts from the treasury.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BudgetKind {
    /// Money credited to the treasury.
    Income,
    /// Money charged to the treasury.
    Expense,
}

impl BudgetKind {
    /// Stable lowercase identifier used by the bridge and the UI.
    #[must_use]
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Income => "income",
            Self::Expense => "expense",
        }
    }
}

/// One ledger category in stable display order.
///
/// Income rows come first, then expense rows. The identifiers are stable keys:
/// clients localize the label and never parse the English name.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum BudgetCategory {
    /// Resident tax on population.
    ResidentTax,
    /// Business tax on employed jobs.
    BusinessTax,
    /// D-039 settlement tax surcharge.
    SettlementTax,
    /// Reversed construction charges.
    Refunds,
    /// Gross wages paid to employed residents.
    Wages,
    /// Upkeep per completed building.
    BuildingUpkeep,
    /// Operating upkeep per utility site.
    UtilityUpkeep,
    /// Operating upkeep per civic service site, scaled by D-031 funding.
    ServiceFunding,
    /// Loan interest plus scheduled principal.
    LoanService,
    /// Construction draw-down.
    Construction,
}

impl BudgetCategory {
    /// Every category, income first, in the order the dashboard renders.
    pub const ALL: [Self; 10] = [
        Self::ResidentTax,
        Self::BusinessTax,
        Self::SettlementTax,
        Self::Refunds,
        Self::Wages,
        Self::BuildingUpkeep,
        Self::UtilityUpkeep,
        Self::ServiceFunding,
        Self::LoanService,
        Self::Construction,
    ];

    /// Stable lowercase identifier.
    #[must_use]
    pub fn as_str(self) -> &'static str {
        match self {
            Self::ResidentTax => "resident_tax",
            Self::BusinessTax => "business_tax",
            Self::SettlementTax => "settlement_tax",
            Self::Refunds => "refunds",
            Self::Wages => "wages",
            Self::BuildingUpkeep => "building_upkeep",
            Self::UtilityUpkeep => "utility_upkeep",
            Self::ServiceFunding => "service_funding",
            Self::LoanService => "loan_service",
            Self::Construction => "construction",
        }
    }

    /// Signed direction of the category.
    #[must_use]
    pub fn kind(self) -> BudgetKind {
        match self {
            Self::ResidentTax | Self::BusinessTax | Self::SettlementTax | Self::Refunds => {
                BudgetKind::Income
            }
            Self::Wages
            | Self::BuildingUpkeep
            | Self::UtilityUpkeep
            | Self::ServiceFunding
            | Self::LoanService
            | Self::Construction => BudgetKind::Expense,
        }
    }
}

/// One ranked contributor behind a category total.
///
/// `id` is the placement id, or a stable synthetic index for a loan. `label`
/// is a stable token (`water`, `school`, `loan`, ...); the client localizes
/// known tokens and falls back to the raw token for an unknown one. `amount`
/// is the contributor's share of the monthly figure in cost units.
#[derive(Debug, Clone, PartialEq)]
pub struct BudgetContributor {
    /// Placement id or stable synthetic index.
    pub id: u64,
    /// Stable label token.
    pub label: String,
    /// Monthly contribution in cost units.
    pub amount: f64,
}

impl BudgetContributor {
    /// Build one contributor.
    #[must_use]
    pub fn new(id: u64, label: impl Into<String>, amount: f64) -> Self {
        Self {
            id,
            label: label.into(),
            amount,
        }
    }
}

/// One category line.
#[derive(Debug, Clone, PartialEq)]
pub struct BudgetLine {
    /// Category identity.
    pub category: BudgetCategory,
    /// Monthly amount, or `None` when the ledger has no monthly window.
    pub amount: Option<f64>,
    /// Ranked contributors, empty when the ledger exposes no split.
    pub contributors: Vec<BudgetContributor>,
}

impl BudgetLine {
    fn new(category: BudgetCategory, amount: Option<f64>) -> Self {
        Self {
            category,
            amount,
            contributors: Vec::new(),
        }
    }
}

/// One painted-zone tax base and rate input.
///
/// Counts come from [`ZoneStore::mix`](crate::zone::ZoneStore::mix) and each
/// rate is the mean district `ZoneTaxRates` percentage for that kind (`100` is
/// neutral). The split only needs the relative business weights, so neutral
/// rates divide the business tax by painted cell count. A park-only store
/// reports zero counts and no breakdown.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ZoneTaxSplit {
    /// Residential cells.
    pub residential_cells: u64,
    /// Commercial cells.
    pub commercial_cells: u64,
    /// Industrial cells.
    pub industrial_cells: u64,
    /// Mean residential rate in percent of the base rate.
    pub residential_rate: f64,
    /// Mean commercial rate in percent of the base rate.
    pub commercial_rate: f64,
    /// Mean industrial rate in percent of the base rate.
    pub industrial_rate: f64,
}

/// Optional per-zone split of the resident and business tax totals.
///
/// The resident row is the whole resident tax (all resident income is
/// residential). The two business rows sum to the business tax. An unavailable
/// side stays [`None`] rather than a fabricated zero.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ZoneBreakdown {
    /// Monthly residential tax.
    pub residential: Option<f64>,
    /// Monthly commercial tax.
    pub commercial: Option<f64>,
    /// Monthly industrial tax.
    pub industrial: Option<f64>,
}

/// One monthly budget, signed and ranked.
#[derive(Debug, Clone, PartialEq)]
pub struct MonthlyBudget {
    /// Month length in game days.
    pub month_days: u32,
    /// One-based day inside the current month.
    pub day_of_month: u32,
    /// Simulated game days elapsed.
    pub days_elapsed: f64,
    /// Category lines in stable display order.
    pub lines: Vec<BudgetLine>,
    /// Sum of the available income lines.
    pub income_total: f64,
    /// Sum of the available expense lines.
    pub expense_total: f64,
    /// `income_total - expense_total`.
    pub total: f64,
    /// Whether every category has a monthly amount.
    pub complete: bool,
    /// Painted-zone split of the resident and business totals, when the mix
    /// has at least one home or work cell.
    pub zone_breakdown: Option<ZoneBreakdown>,
}

/// One ledger snapshot for [`monthly_budget`].
///
/// Every rate is the value the treasury would charge today. Counts are the
/// derived city counts the dashboard already reads. Optional monthly amounts
/// are for categories the caller can window exactly; `None` means "not
/// available", never zero.
#[derive(Debug, Clone, PartialEq)]
pub struct BudgetInput {
    /// Month length in game days; clamped to `1..=366`.
    pub month_days: u32,
    /// Simulated game days elapsed.
    pub days_elapsed: f64,
    /// Resident count.
    pub population: u64,
    /// Employed resident count.
    pub employed: u64,
    /// Completed building count.
    pub completed_buildings: u64,
    /// Resident tax per resident per day.
    pub tax_per_resident_per_day: f64,
    /// Business tax per employed job per day.
    pub business_tax_per_job_per_day: f64,
    /// D-030 resident tax weight.
    pub resident_tax_weight: f64,
    /// D-030 business tax weight.
    pub business_tax_weight: f64,
    /// D-039 settlement tax per day.
    pub settlement_tax_per_day: f64,
    /// Upkeep per completed building per day.
    pub upkeep_per_building_per_day: f64,
    /// Utility upkeep per day.
    pub utility_upkeep_per_day: f64,
    /// Civic service upkeep per day before the D-031 funding weight.
    pub service_upkeep_per_day: f64,
    /// D-031 service funding weight.
    pub service_funding_weight: f64,
    /// Loan interest per day.
    pub loan_interest_per_day: f64,
    /// Scheduled loan principal per day.
    pub loan_payment_per_day: f64,
    /// Monthly construction draw-down when the caller can window it.
    pub construction: Option<f64>,
    /// Monthly reversed construction charges when the caller can window them.
    pub refunds: Option<f64>,
    /// Painted-zone mix and rates for the optional resident/business split.
    pub zone_tax: Option<ZoneTaxSplit>,
}

impl Default for BudgetInput {
    fn default() -> Self {
        Self {
            month_days: MONTH_DAYS,
            days_elapsed: 0.0,
            population: 0,
            employed: 0,
            completed_buildings: 0,
            tax_per_resident_per_day: 0.0,
            business_tax_per_job_per_day: 0.0,
            resident_tax_weight: 1.0,
            business_tax_weight: 1.0,
            settlement_tax_per_day: 0.0,
            upkeep_per_building_per_day: 0.0,
            utility_upkeep_per_day: 0.0,
            service_upkeep_per_day: 0.0,
            service_funding_weight: 1.0,
            loan_interest_per_day: 0.0,
            loan_payment_per_day: 0.0,
            construction: None,
            refunds: None,
            zone_tax: None,
        }
    }
}

/// Build the monthly budget for one ledger snapshot.
#[must_use]
pub fn monthly_budget(input: &BudgetInput) -> MonthlyBudget {
    let month_days = input.month_days.clamp(1, 366);
    let month = f64::from(month_days);
    let days_elapsed = non_negative(input.days_elapsed);
    let day_of_month = (days_elapsed.floor() as u64 % u64::from(month_days)) as u32 + 1;

    let resident_tax = count(input.population)
        * non_negative(input.tax_per_resident_per_day)
        * non_negative(input.resident_tax_weight)
        * month;
    let business_tax = count(input.employed)
        * non_negative(input.business_tax_per_job_per_day)
        * non_negative(input.business_tax_weight)
        * month;
    let settlement_tax = non_negative(input.settlement_tax_per_day) * month;
    let wages = count(input.employed) * crate::population::WAGE_PER_WORKER_PER_DAY * month;
    let building_upkeep =
        count(input.completed_buildings) * non_negative(input.upkeep_per_building_per_day) * month;
    let utility_upkeep = non_negative(input.utility_upkeep_per_day) * month;
    let service_funding = non_negative(input.service_upkeep_per_day)
        * non_negative(input.service_funding_weight)
        * month;
    let loan_service = (non_negative(input.loan_interest_per_day)
        + non_negative(input.loan_payment_per_day))
        * month;

    // The zone split only redistributes the two existing aggregates; it never
    // changes their totals, so a city with no zone paint keeps the same rows.
    let zone_breakdown = zone_breakdown(input.zone_tax, resident_tax, business_tax);

    let lines = vec![
        BudgetLine::new(BudgetCategory::ResidentTax, Some(resident_tax)),
        BudgetLine::new(BudgetCategory::BusinessTax, Some(business_tax)),
        BudgetLine::new(BudgetCategory::SettlementTax, Some(settlement_tax)),
        BudgetLine::new(BudgetCategory::Refunds, optional_amount(input.refunds)),
        BudgetLine::new(BudgetCategory::Wages, Some(wages)),
        BudgetLine::new(BudgetCategory::BuildingUpkeep, Some(building_upkeep)),
        BudgetLine::new(BudgetCategory::UtilityUpkeep, Some(utility_upkeep)),
        BudgetLine::new(BudgetCategory::ServiceFunding, Some(service_funding)),
        BudgetLine::new(BudgetCategory::LoanService, Some(loan_service)),
        BudgetLine::new(
            BudgetCategory::Construction,
            optional_amount(input.construction),
        ),
    ];
    let mut income_total = 0.0;
    let mut expense_total = 0.0;
    let mut complete = true;
    for line in &lines {
        match (line.category.kind(), line.amount) {
            (BudgetKind::Income, Some(amount)) => income_total += amount,
            (BudgetKind::Expense, Some(amount)) => expense_total += amount,
            (_, None) => complete = false,
        }
    }
    MonthlyBudget {
        month_days,
        day_of_month,
        days_elapsed,
        lines,
        income_total,
        expense_total,
        total: income_total - expense_total,
        complete,
        zone_breakdown,
    }
}

/// Rank contributors by amount descending, then id ascending.
///
/// The result is truncated to `limit` (at most [`MAX_CONTRIBUTORS`]). A
/// shorter input is returned whole, so a single contributor is never padded
/// with a fabricated row.
#[must_use]
pub fn rank_contributors(
    mut contributors: Vec<BudgetContributor>,
    limit: usize,
) -> Vec<BudgetContributor> {
    contributors.sort_by(|left, right| {
        right
            .amount
            .partial_cmp(&left.amount)
            .unwrap_or(Ordering::Equal)
            .then_with(|| left.id.cmp(&right.id))
    });
    contributors.truncate(limit.min(MAX_CONTRIBUTORS));
    contributors
}

/// Split the resident and business totals across painted zone kinds.
///
/// The helper is total-preserving: `residential` equals `resident_tax` and the
/// two available business rows sum to `business_tax` (the last row takes the
/// remainder, so floating-point rounding cannot drift the total). Business
/// weights are `cells * rate`, so neutral rates fall back to the painted cell
/// mix. A mix with no home or work cells returns `None`; a mix without work
/// cells leaves both business rows unavailable.
fn zone_breakdown(
    split: Option<ZoneTaxSplit>,
    resident_tax: f64,
    business_tax: f64,
) -> Option<ZoneBreakdown> {
    let split = split?;
    if split.residential_cells + split.commercial_cells + split.industrial_cells == 0 {
        return None;
    }
    let commercial_weight = split.commercial_cells as f64 * clamp_zone_rate(split.commercial_rate);
    let industrial_weight = split.industrial_cells as f64 * clamp_zone_rate(split.industrial_rate);
    let weight_total = commercial_weight + industrial_weight;
    let (commercial, industrial) = if weight_total > 0.0 {
        let commercial_amount = business_tax * commercial_weight / weight_total;
        (
            Some(commercial_amount),
            Some(business_tax - commercial_amount),
        )
    } else {
        (None, None)
    };
    Some(ZoneBreakdown {
        residential: Some(resident_tax),
        commercial,
        industrial,
    })
}

/// Clamp one zone rate percentage into the accepted policy range.
///
/// A non-finite hand-edited rate falls back to neutral (`100`), matching the
/// policy store's load clamp rather than poisoning the split.
fn clamp_zone_rate(value: f64) -> f64 {
    if !value.is_finite() {
        return f64::from(DEFAULT_DISTRICT_ZONE_TAX_RATE);
    }
    value.clamp(
        f64::from(MIN_DISTRICT_ZONE_TAX_RATE),
        f64::from(MAX_DISTRICT_ZONE_TAX_RATE),
    )
}

fn optional_amount(value: Option<f64>) -> Option<f64> {
    value.and_then(|amount| (amount.is_finite() && amount >= 0.0).then_some(amount))
}

fn non_negative(value: f64) -> f64 {
    if value.is_finite() && value >= 0.0 {
        value
    } else {
        0.0
    }
}

fn count(value: u64) -> f64 {
    value as f64
}

#[cfg(test)]
mod tests {
    use super::*;

    fn base() -> BudgetInput {
        BudgetInput {
            month_days: 30,
            days_elapsed: 0.0,
            population: 100,
            employed: 40,
            completed_buildings: 10,
            tax_per_resident_per_day: 8.0,
            business_tax_per_job_per_day: 4.0,
            resident_tax_weight: 1.0,
            business_tax_weight: 1.0,
            settlement_tax_per_day: 1.0,
            upkeep_per_building_per_day: 5.0,
            utility_upkeep_per_day: 2.0,
            service_upkeep_per_day: 3.0,
            service_funding_weight: 1.0,
            loan_interest_per_day: 0.5,
            loan_payment_per_day: 1.5,
            construction: None,
            refunds: None,
            zone_tax: None,
        }
    }

    fn amount(budget: &MonthlyBudget, category: BudgetCategory) -> Option<f64> {
        budget
            .lines
            .iter()
            .find(|line| line.category == category)
            .and_then(|line| line.amount)
    }

    #[test]
    fn categories_have_stable_income_then_expense_order() {
        assert_eq!(BudgetCategory::ALL.len(), 10);
        for (index, category) in BudgetCategory::ALL.iter().enumerate() {
            assert_eq!(BudgetCategory::ALL[index], *category);
        }
        assert_eq!(BudgetCategory::ResidentTax.kind(), BudgetKind::Income);
        assert_eq!(BudgetCategory::Refunds.kind(), BudgetKind::Income);
        assert_eq!(BudgetCategory::Wages.kind(), BudgetKind::Expense);
        assert_eq!(BudgetCategory::Construction.kind(), BudgetKind::Expense);
        assert_eq!(BudgetCategory::ResidentTax.as_str(), "resident_tax");
        assert_eq!(BudgetCategory::LoanService.as_str(), "loan_service");
        assert_eq!(BudgetKind::Income.as_str(), "income");
    }

    #[test]
    fn monthly_amounts_use_the_live_rates_and_counts() {
        let budget = monthly_budget(&base());
        assert_eq!(amount(&budget, BudgetCategory::ResidentTax), Some(24_000.0));
        assert_eq!(amount(&budget, BudgetCategory::BusinessTax), Some(4_800.0));
        assert_eq!(amount(&budget, BudgetCategory::SettlementTax), Some(30.0));
        assert_eq!(amount(&budget, BudgetCategory::Wages), Some(24_000.0));
        assert_eq!(
            amount(&budget, BudgetCategory::BuildingUpkeep),
            Some(1_500.0)
        );
        assert_eq!(amount(&budget, BudgetCategory::UtilityUpkeep), Some(60.0));
        assert_eq!(amount(&budget, BudgetCategory::ServiceFunding), Some(90.0));
        assert_eq!(amount(&budget, BudgetCategory::LoanService), Some(60.0));
        assert_eq!(budget.income_total, 28_830.0);
        assert_eq!(budget.expense_total, 25_710.0);
        assert_eq!(budget.total, 3_120.0);
        assert!(!budget.complete);
    }

    #[test]
    fn tax_weights_scale_each_income_side_separately() {
        let mut input = base();
        input.resident_tax_weight = 1.5;
        input.business_tax_weight = 0.5;
        let budget = monthly_budget(&input);
        assert_eq!(amount(&budget, BudgetCategory::ResidentTax), Some(36_000.0));
        assert_eq!(amount(&budget, BudgetCategory::BusinessTax), Some(2_400.0));
    }

    #[test]
    fn service_weight_scales_only_service_funding() {
        let mut input = base();
        input.service_funding_weight = 2.0;
        let budget = monthly_budget(&input);
        assert_eq!(amount(&budget, BudgetCategory::ServiceFunding), Some(180.0));
        assert_eq!(amount(&budget, BudgetCategory::UtilityUpkeep), Some(60.0));
    }

    #[test]
    fn missing_categories_stay_none_and_never_enter_the_total() {
        let budget = monthly_budget(&base());
        assert_eq!(amount(&budget, BudgetCategory::Refunds), None);
        assert_eq!(amount(&budget, BudgetCategory::Construction), None);
        assert!(!budget.complete);
        // 24,000 + 4,800 + 30 + 0 refunds = 28,830.
        assert_eq!(budget.income_total, 28_830.0);
        assert_eq!(budget.total, budget.income_total - budget.expense_total);
    }

    #[test]
    fn windowed_construction_and_refunds_complete_the_budget() {
        let mut input = base();
        input.construction = Some(9_000.0);
        input.refunds = Some(250.0);
        let budget = monthly_budget(&input);
        assert!(budget.complete);
        assert_eq!(amount(&budget, BudgetCategory::Construction), Some(9_000.0));
        assert_eq!(amount(&budget, BudgetCategory::Refunds), Some(250.0));
        assert_eq!(budget.income_total, 29_080.0);
        assert_eq!(budget.expense_total, 34_710.0);
        assert_eq!(budget.total, -5_630.0);
    }

    #[test]
    fn invalid_optional_amounts_are_unavailable_not_zero() {
        let mut input = base();
        input.construction = Some(f64::NAN);
        input.refunds = Some(-1.0);
        let budget = monthly_budget(&input);
        assert_eq!(amount(&budget, BudgetCategory::Construction), None);
        assert_eq!(amount(&budget, BudgetCategory::Refunds), None);
    }

    #[test]
    fn day_of_month_is_one_based_and_wraps_on_the_month_length() {
        let mut input = base();
        input.days_elapsed = 0.0;
        assert_eq!(monthly_budget(&input).day_of_month, 1);
        input.days_elapsed = 9.75;
        let budget = monthly_budget(&input);
        assert_eq!(budget.day_of_month, 10);
        assert_eq!(budget.days_elapsed, 9.75);
        input.days_elapsed = 30.0;
        assert_eq!(monthly_budget(&input).day_of_month, 1);
        input.days_elapsed = 65.0;
        assert_eq!(monthly_budget(&input).day_of_month, 6);
    }

    #[test]
    fn invalid_and_negative_rates_are_clamped_to_zero() {
        let mut input = base();
        input.tax_per_resident_per_day = f64::INFINITY;
        input.business_tax_per_job_per_day = -4.0;
        input.upkeep_per_building_per_day = f64::NAN;
        input.utility_upkeep_per_day = -2.0;
        input.loan_interest_per_day = f64::NAN;
        input.loan_payment_per_day = f64::NAN;
        input.days_elapsed = f64::NAN;
        let budget = monthly_budget(&input);
        assert_eq!(amount(&budget, BudgetCategory::ResidentTax), Some(0.0));
        assert_eq!(amount(&budget, BudgetCategory::BusinessTax), Some(0.0));
        assert_eq!(amount(&budget, BudgetCategory::BuildingUpkeep), Some(0.0));
        assert_eq!(amount(&budget, BudgetCategory::UtilityUpkeep), Some(0.0));
        assert_eq!(amount(&budget, BudgetCategory::LoanService), Some(0.0));
        assert_eq!(budget.day_of_month, 1);
        assert_eq!(budget.days_elapsed, 0.0);
    }

    #[test]
    fn month_length_is_clamped_and_drives_the_scale() {
        let mut input = base();
        input.month_days = 0;
        let budget = monthly_budget(&input);
        assert_eq!(budget.month_days, 1);
        assert_eq!(amount(&budget, BudgetCategory::ResidentTax), Some(800.0));
        input.month_days = 10_000;
        assert_eq!(monthly_budget(&input).month_days, 366);
    }

    #[test]
    fn contributors_rank_by_amount_then_id_and_truncate() {
        let ranked = rank_contributors(
            vec![
                BudgetContributor::new(4, "water", 10.0),
                BudgetContributor::new(2, "power", 30.0),
                BudgetContributor::new(1, "school", 30.0),
                BudgetContributor::new(3, "clinic", 5.0),
            ],
            3,
        );
        assert_eq!(ranked.len(), 3);
        assert_eq!(ranked[0].id, 1);
        assert_eq!(ranked[1].id, 2);
        assert_eq!(ranked[2].id, 4);
        assert_eq!(ranked[0].label, "school");
    }

    #[test]
    fn contributor_limit_is_bounded_by_the_cap() {
        let contributors = (1..=10)
            .map(|id| BudgetContributor::new(id, "water", id as f64))
            .collect();
        assert_eq!(rank_contributors(contributors, 99).len(), MAX_CONTRIBUTORS);
        assert!(rank_contributors(Vec::new(), 3).is_empty());
    }

    fn zone_split(
        residential_cells: u64,
        commercial_cells: u64,
        industrial_cells: u64,
        commercial_rate: f64,
        industrial_rate: f64,
    ) -> ZoneTaxSplit {
        ZoneTaxSplit {
            residential_cells,
            commercial_cells,
            industrial_cells,
            residential_rate: 100.0,
            commercial_rate,
            industrial_rate,
        }
    }

    #[test]
    fn zone_rows_sum_to_the_existing_aggregate_totals() {
        let plain = monthly_budget(&base());
        let mut input = base();
        input.zone_tax = Some(zone_split(4, 2, 1, 120.0, 80.0));
        let budget = monthly_budget(&input);

        // The split is additive: the aggregate rows are unchanged.
        assert_eq!(
            amount(&budget, BudgetCategory::ResidentTax),
            amount(&plain, BudgetCategory::ResidentTax)
        );
        assert_eq!(
            amount(&budget, BudgetCategory::BusinessTax),
            amount(&plain, BudgetCategory::BusinessTax)
        );

        let zone = budget.zone_breakdown.expect("breakdown");
        let residential = zone.residential.expect("residential");
        let commercial = zone.commercial.expect("commercial");
        let industrial = zone.industrial.expect("industrial");
        assert!((residential - 24_000.0).abs() < 1.0e-9);
        assert!((commercial + industrial - 4_800.0).abs() < 1.0e-6);
        assert!((commercial - 4_800.0 * 240.0 / 320.0).abs() < 1.0e-6);
        assert!((industrial - 4_800.0 * 80.0 / 320.0).abs() < 1.0e-6);
    }

    #[test]
    fn neutral_rates_split_the_business_tax_by_painted_mix() {
        let mut input = base();
        input.zone_tax = Some(zone_split(5, 2, 1, 100.0, 100.0));
        let zone = monthly_budget(&input).zone_breakdown.expect("breakdown");
        let commercial = zone.commercial.expect("commercial");
        let industrial = zone.industrial.expect("industrial");
        // 2 commercial cells to 1 industrial cell.
        assert!((commercial - 3_200.0).abs() < 1.0e-9);
        assert!((industrial - 1_600.0).abs() < 1.0e-9);
        assert!((commercial + industrial - 4_800.0).abs() < 1.0e-9);
    }

    #[test]
    fn absent_or_park_only_mix_marks_the_breakdown_unavailable() {
        assert!(monthly_budget(&base()).zone_breakdown.is_none());

        let mut parks = base();
        parks.zone_tax = Some(zone_split(0, 0, 0, 100.0, 100.0));
        assert!(monthly_budget(&parks).zone_breakdown.is_none());
    }

    #[test]
    fn a_mix_without_work_cells_only_reports_residential() {
        let mut input = base();
        input.zone_tax = Some(zone_split(3, 0, 0, 100.0, 100.0));
        let zone = monthly_budget(&input).zone_breakdown.expect("breakdown");
        assert_eq!(zone.residential, Some(24_000.0));
        assert_eq!(zone.commercial, None);
        assert_eq!(zone.industrial, None);
    }

    #[test]
    fn zone_rates_are_clamped_and_remain_total_preserving() {
        let mut input = base();
        // Below the minimum and above the maximum clamp to 50 and 150, and a
        // non-finite rate falls back to neutral.
        input.zone_tax = Some(zone_split(1, 1, 1, 0.0, 10_000.0));
        let zone = monthly_budget(&input).zone_breakdown.expect("breakdown");
        let commercial = zone.commercial.expect("commercial");
        let industrial = zone.industrial.expect("industrial");
        assert!((commercial - 4_800.0 * 50.0 / 200.0).abs() < 1.0e-9);
        assert!((industrial - 4_800.0 * 150.0 / 200.0).abs() < 1.0e-9);
        assert!((commercial + industrial - 4_800.0).abs() < 1.0e-9);

        input.zone_tax = Some(zone_split(1, 1, 1, f64::NAN, f64::NAN));
        let zone = monthly_budget(&input).zone_breakdown.expect("breakdown");
        let commercial = zone.commercial.expect("commercial");
        let industrial = zone.industrial.expect("industrial");
        assert!((commercial - 2_400.0).abs() < 1.0e-9);
        assert!((industrial - 2_400.0).abs() < 1.0e-9);
    }
}
