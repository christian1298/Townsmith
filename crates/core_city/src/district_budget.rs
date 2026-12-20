//! Read-only district/settlement budget breakdown for the city dashboard.
//!
//! This module groups the existing citywide ledger inputs by named district
//! policy (smallest containing id first) and falls back to the owning settlement
//! (nearest containing settlement, lower id on a tie) where no policy covers a
//! location. Everything outside both named layers lands in one explicit
//! `Outside` bucket so the grouped rows still sum to the citywide ledger.
//!
//! The arithmetic reuses [`monthly_budget`](crate::budget::monthly_budget) for
//! every row and for the citywide reference, so it follows the same fixed
//! [`MONTH_DAYS`](crate::budget::MONTH_DAYS) month, neutral D-030/D-031 weights
//! and unrounded `f64` rules as `budget_breakdown(seed)`. It never reads or
//! writes a save, never mutates a store, and changes no checksum. Construction
//! and refunds stay unavailable (the ledger has no monthly window), and loan
//! service stays a citywide cost that is not attributed to a district.

use std::collections::{BTreeMap, BTreeSet};

use crate::budget::{monthly_budget, BudgetCategory, BudgetInput, BudgetLine};
use crate::construction::ConstructionStore;
use crate::placement::PlacementStore;
use crate::policy::DistrictPolicyStore;
use crate::population::CityRuntime;
use crate::services::ServiceStore;
use crate::settlement::SettlementStore;
use crate::utilities::{UtilityKind, UtilityStore};
use crate::zone::{cell_center_world, ZoneKind, ZoneMix, ZoneStore};

/// Stable name used by the unassigned bucket in the bridge payload.
pub const OUTSIDE_DISTRICTS_NAME: &str = "Outside districts";

/// Which named layer owns one budget group.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum DistrictBudgetKind {
    /// A district-policy circle, keyed by policy id.
    District,
    /// A settlement fallback circle, keyed by settlement id.
    Settlement,
    /// Everything outside every policy circle and every settlement.
    Outside,
}

impl DistrictBudgetKind {
    /// Stable lowercase token used by the bridge and the panel.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::District => "district",
            Self::Settlement => "settlement",
            Self::Outside => "outside",
        }
    }
}

/// Deterministic group key ordered districts first, then settlements, then the
/// single outside bucket.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum DistrictBudgetGroup {
    /// Named district policy.
    District(u64),
    /// Named settlement fallback.
    Settlement(u64),
    /// Unassigned bucket.
    Outside,
}

impl DistrictBudgetGroup {
    /// Group kind.
    #[must_use]
    pub const fn kind(self) -> DistrictBudgetKind {
        match self {
            Self::District(_) => DistrictBudgetKind::District,
            Self::Settlement(_) => DistrictBudgetKind::Settlement,
            Self::Outside => DistrictBudgetKind::Outside,
        }
    }

    /// Policy or settlement id, or zero for the outside bucket.
    #[must_use]
    pub const fn id(self) -> u64 {
        match self {
            Self::District(id) | Self::Settlement(id) => id,
            Self::Outside => 0,
        }
    }
}

/// Live ledger rates for one read-only monthly projection.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct DistrictBudgetRates {
    /// Month length in game days.
    pub month_days: u32,
    /// Simulated game days elapsed.
    pub days_elapsed: f64,
    /// Resident tax per resident per day.
    pub tax_per_resident_per_day: f64,
    /// Business tax per employed job per day.
    pub business_tax_per_job_per_day: f64,
    /// D-039 aggregate settlement surcharge per day from the treasury.
    pub settlement_tax_per_day: f64,
    /// Upkeep per completed building per day.
    pub upkeep_per_building_per_day: f64,
}

/// How the existing citywide settlement surcharge is attributed to rows.
///
/// The bridge computes the two shares from the existing settlement-tax basis
/// and the treasury's stored daily surcharge; this module only places the home
/// and workplace shares on the group containing those owning settlement
/// centres (or the outside bucket when no owned site exists).
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct SettlementTaxAllocation {
    /// Owned settlement used for the D-039 home site.
    pub home_settlement: Option<u64>,
    /// Owned settlement used for the D-039 workplace site.
    pub work_settlement: Option<u64>,
    /// Monthly surcharge share per day attributed to the home settlement.
    pub home_per_day: f64,
    /// Monthly surcharge share per day attributed to the workplace settlement.
    pub work_per_day: f64,
}

/// One monthly amount set shared by a row, the row rollup, and the city
/// reference. Mirrors [`crate::budget::MonthlyBudget`] fields for the
/// attributable ledger lines.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct DistrictBudgetAmounts {
    /// Monthly resident tax.
    pub resident_tax: f64,
    /// Monthly business tax.
    pub business_tax: f64,
    /// Monthly D-039 settlement surcharge.
    pub settlement_tax: f64,
    /// Monthly gross wages.
    pub wages: f64,
    /// Monthly upkeep per completed building.
    pub building_upkeep: f64,
    /// Monthly utility upkeep (operational sites only).
    pub utility_upkeep: f64,
    /// Monthly raw civic service upkeep (neutral D-031 weight).
    pub service_funding: f64,
    /// `resident_tax + business_tax + settlement_tax`.
    pub income_total: f64,
    /// `wages + building_upkeep + utility_upkeep + service_funding`.
    pub expense_total: f64,
    /// `income_total - expense_total` (citywide loan service excluded).
    pub net_contribution: f64,
}

/// One district or settlement budget row.
#[derive(Debug, Clone, PartialEq)]
pub struct DistrictBudgetRow {
    /// Group kind.
    pub kind: DistrictBudgetKind,
    /// Policy/settlement id, or zero for the outside bucket.
    pub id: u64,
    /// Policy or settlement name verbatim; the outside bucket uses a stable
    /// English token that the panel localizes.
    pub name: String,
    /// Every placement whose centre resolves to this group.
    pub placement_count: u64,
    /// Completed placements in this group.
    pub completed_buildings: u64,
    /// Residents living in completed homes in this group.
    pub population: u64,
    /// Employed workers attributed to completed workplaces in this group.
    pub employed: u64,
    /// Painted cells attributed to this group by cell centre.
    pub zones: ZoneMix,
    /// Operational utility sites in this group.
    pub utility_sites: u64,
    /// Operational civic service sites in this group.
    pub service_sites: u64,
    /// Stored policy funding percent, or the mean resolved site funding percent
    /// for a settlement/outside row with at least one operational service site.
    pub service_funding_percent: Option<u16>,
    /// Raw utility upkeep per day for this group.
    pub utility_upkeep_per_day: f64,
    /// Raw civic service upkeep per day for this group.
    pub service_upkeep_per_day: f64,
    /// Allocated D-039 settlement surcharge per day for this group.
    pub settlement_tax_per_day: f64,
    /// Monthly amounts, or `None` when the treasury is closed.
    pub amounts: Option<DistrictBudgetAmounts>,
}

/// Full deterministic result for one row snapshot.
#[derive(Debug, Clone, PartialEq)]
pub struct DistrictBudgetReport {
    /// Month length used by the monthly projection, clamped to `1..=366`
    /// exactly as [`monthly_budget`] clamps it.
    pub month_days: u32,
    /// One row per named/district group plus the outside bucket when present.
    pub rows: Vec<DistrictBudgetRow>,
    /// Rollup of every row's amounts, or `None` when the treasury is closed.
    pub totals: Option<DistrictBudgetAmounts>,
    /// Citywide attributable reference computed through the same
    /// [`monthly_budget`] call, or `None` when the treasury is closed.
    pub city: Option<DistrictBudgetAmounts>,
    /// Whether row amounts match the citywide attributable lines within the
    /// documented floating-point tolerance.
    pub reconciles: bool,
}

/// One snapshot of the stores used by [`district_budget`].
pub struct DistrictBudgetInput<'a> {
    /// World seed; stores from another seed are ignored as neutral.
    pub seed: u64,
    /// Live ledger rates, or `None` when no treasury is open.
    pub rates: Option<DistrictBudgetRates>,
    /// World placements.
    pub placements: Option<&'a PlacementStore>,
    /// Construction sites and completion state.
    pub construction: &'a ConstructionStore,
    /// Household runtime.
    pub population: Option<&'a CityRuntime>,
    /// District policy registry.
    pub policies: Option<&'a DistrictPolicyStore>,
    /// Settlement layer.
    pub settlements: Option<&'a SettlementStore>,
    /// Painted zoning cells.
    pub zones: Option<&'a ZoneStore>,
    /// Utility sites.
    pub utilities: Option<&'a UtilityStore>,
    /// Civic service sites.
    pub services: Option<&'a ServiceStore>,
    /// Attribution for the existing citywide settlement surcharge.
    pub settlement_allocation: SettlementTaxAllocation,
}

#[derive(Debug, Clone, Default)]
struct GroupAccum {
    assigned: bool,
    placement_count: u64,
    completed_buildings: u64,
    population: u64,
    employed: u64,
    zones: ZoneMix,
    utility_sites: u64,
    service_sites: u64,
    utility_upkeep_per_day: f64,
    service_upkeep_per_day: f64,
    service_funding_sum: f64,
    settlement_tax_per_day: f64,
}

fn group_at(
    point: [f32; 2],
    settlement_cell: (i32, i32),
    policies: Option<&DistrictPolicyStore>,
    settlements: Option<&SettlementStore>,
) -> DistrictBudgetGroup {
    if let Some(policy) = policies.and_then(|store| store.policy_at(point)) {
        return DistrictBudgetGroup::District(policy.id);
    }
    if let Some(settlement) =
        settlements.and_then(|store| store.owner_at(settlement_cell.0, settlement_cell.1))
    {
        return DistrictBudgetGroup::Settlement(settlement.id);
    }
    DistrictBudgetGroup::Outside
}

fn add_zone(mix: &mut ZoneMix, kind: ZoneKind) {
    match kind {
        ZoneKind::Residential => mix.residential += 1,
        ZoneKind::Commercial => mix.commercial += 1,
        ZoneKind::Industrial => mix.industrial += 1,
        ZoneKind::Park => mix.park += 1,
    }
}

fn funding_percent(percent: f64) -> Option<u16> {
    if !percent.is_finite() || percent < 0.0 {
        return None;
    }
    Some(percent.round().clamp(0.0, f64::from(u16::MAX)) as u16)
}

/// Deterministic integer apportionment: split `total` across `weights` so the
/// integer parts sum to `total`, with the remainder ordered by fractional part
/// descending and then group key ascending.
fn apportion(
    total: u64,
    weights: &BTreeMap<DistrictBudgetGroup, u64>,
) -> BTreeMap<DistrictBudgetGroup, u64> {
    let mut result = BTreeMap::new();
    if total == 0 || weights.is_empty() {
        return result;
    }
    let total_weight: u128 = weights.values().map(|&value| u128::from(value)).sum();
    if total_weight == 0 {
        return result;
    }
    let total = u128::from(total);
    let mut remainder = total;
    let mut leftovers: Vec<(u128, DistrictBudgetGroup)> = Vec::new();
    for (&key, &weight) in weights {
        if weight == 0 {
            continue;
        }
        let numerator = total * u128::from(weight);
        let base = numerator / total_weight;
        let rem = numerator % total_weight;
        result.insert(key, base as u64);
        remainder = remainder.saturating_sub(base);
        leftovers.push((rem, key));
    }
    leftovers.sort_by(|left, right| right.0.cmp(&left.0).then_with(|| left.1.cmp(&right.1)));
    for (_, key) in leftovers.into_iter().take(remainder as usize) {
        if let Some(value) = result.get_mut(&key) {
            *value += 1;
        }
    }
    result
}

fn line_amount(lines: &[BudgetLine], category: BudgetCategory) -> f64 {
    lines
        .iter()
        .find(|line| line.category == category)
        .and_then(|line| line.amount)
        .unwrap_or(0.0)
}

fn amounts_from_budget(budget: &crate::budget::MonthlyBudget) -> DistrictBudgetAmounts {
    let resident_tax = line_amount(&budget.lines, BudgetCategory::ResidentTax);
    let business_tax = line_amount(&budget.lines, BudgetCategory::BusinessTax);
    let settlement_tax = line_amount(&budget.lines, BudgetCategory::SettlementTax);
    let wages = line_amount(&budget.lines, BudgetCategory::Wages);
    let building_upkeep = line_amount(&budget.lines, BudgetCategory::BuildingUpkeep);
    let utility_upkeep = line_amount(&budget.lines, BudgetCategory::UtilityUpkeep);
    let service_funding = line_amount(&budget.lines, BudgetCategory::ServiceFunding);
    let income_total = resident_tax + business_tax + settlement_tax;
    let expense_total = wages + building_upkeep + utility_upkeep + service_funding;
    DistrictBudgetAmounts {
        resident_tax,
        business_tax,
        settlement_tax,
        wages,
        building_upkeep,
        utility_upkeep,
        service_funding,
        income_total,
        expense_total,
        net_contribution: income_total - expense_total,
    }
}

fn add_amounts(target: &mut DistrictBudgetAmounts, source: &DistrictBudgetAmounts) {
    target.resident_tax += source.resident_tax;
    target.business_tax += source.business_tax;
    target.settlement_tax += source.settlement_tax;
    target.wages += source.wages;
    target.building_upkeep += source.building_upkeep;
    target.utility_upkeep += source.utility_upkeep;
    target.service_funding += source.service_funding;
    target.income_total += source.income_total;
    target.expense_total += source.expense_total;
    target.net_contribution += source.net_contribution;
}

fn approx_equal(left: f64, right: f64) -> bool {
    if !left.is_finite() || !right.is_finite() {
        return false;
    }
    let scale = left.abs().max(right.abs()).max(1.0);
    (left - right).abs() <= 1.0e-6 * scale
}

fn amounts_reconcile(left: &DistrictBudgetAmounts, right: &DistrictBudgetAmounts) -> bool {
    approx_equal(left.resident_tax, right.resident_tax)
        && approx_equal(left.business_tax, right.business_tax)
        && approx_equal(left.settlement_tax, right.settlement_tax)
        && approx_equal(left.wages, right.wages)
        && approx_equal(left.building_upkeep, right.building_upkeep)
        && approx_equal(left.utility_upkeep, right.utility_upkeep)
        && approx_equal(left.service_funding, right.service_funding)
        && approx_equal(left.income_total, right.income_total)
        && approx_equal(left.expense_total, right.expense_total)
        && approx_equal(left.net_contribution, right.net_contribution)
}

/// Build the deterministic district/settlement budget report.
///
/// Reads the supplied stores and never mutates them. The outside bucket is
/// emitted only when at least one placement, cell, resident, worker, utility
/// site, service site, or settlement allocation lands outside every named
/// policy and settlement. Settlement fallback rows are emitted only when they
/// receive at least one item; every district policy row is always listed.
#[must_use]
pub fn district_budget(input: &DistrictBudgetInput<'_>) -> DistrictBudgetReport {
    let seed = input.seed;
    let placements = input.placements.filter(|store| store.seed == seed);
    let population = input.population.filter(|runtime| runtime.seed == seed);
    let policies = input.policies.filter(|store| store.seed == seed);
    let settlements = input.settlements.filter(|store| store.seed == seed);
    let zones = input.zones.filter(|store| store.seed == seed);
    let utilities = input.utilities.filter(|store| store.seed == seed);
    let services = input.services.filter(|store| store.seed == seed);

    let complete: BTreeSet<u64> = input
        .construction
        .sites
        .iter()
        .filter(|(_, site)| site.is_complete())
        .map(|(id, _)| *id)
        .collect();

    let mut groups: BTreeMap<DistrictBudgetGroup, GroupAccum> = BTreeMap::new();
    if let Some(policies) = policies {
        for policy in policies.list() {
            groups.insert(
                DistrictBudgetGroup::District(policy.id),
                GroupAccum::default(),
            );
        }
    }

    let mut placement_groups: BTreeMap<u64, DistrictBudgetGroup> = BTreeMap::new();
    let mut completed_buildings = 0_u64;
    let mut total_jobs = 0_u64;
    let mut workplace_slots: BTreeMap<DistrictBudgetGroup, u64> = BTreeMap::new();
    if let Some(placements) = placements {
        for placement in &placements.placements {
            let point = [placement.center[0], placement.center[2]];
            let group = group_at(
                point,
                (point[0].round() as i32, point[1].round() as i32),
                policies,
                settlements,
            );
            placement_groups.insert(placement.id, group);
            let entry = groups.entry(group).or_default();
            entry.assigned = true;
            entry.placement_count += 1;
            if complete.contains(&placement.id) {
                entry.completed_buildings += 1;
                completed_buildings += 1;
                let jobs = u64::from(placement.job_slots);
                total_jobs += jobs;
                if jobs > 0 {
                    *workplace_slots.entry(group).or_insert(0) += jobs;
                }
            }
        }
    }

    let mut total_population = 0_u64;
    let mut total_workers = 0_u64;
    let mut raw_staffing: BTreeMap<DistrictBudgetGroup, u64> = BTreeMap::new();
    if let Some(runtime) = population {
        for (&id, household) in &runtime.households {
            if !complete.contains(&id) {
                continue;
            }
            let residents = u64::from(household.residents);
            if residents == 0 {
                continue;
            }
            total_population += residents;
            total_workers += u64::from(household.workers);
            let group = placement_groups
                .get(&id)
                .copied()
                .unwrap_or(DistrictBudgetGroup::Outside);
            let entry = groups.entry(group).or_default();
            entry.assigned = true;
            entry.population += residents;
        }
        for (&workplace_id, &staffed) in &runtime.staffing {
            if staffed == 0 {
                continue;
            }
            let group = placement_groups
                .get(&workplace_id)
                .copied()
                .unwrap_or(DistrictBudgetGroup::Outside);
            *raw_staffing.entry(group).or_insert(0) += u64::from(staffed);
        }
    }
    let city_employed = total_workers.min(total_jobs);
    let raw_staff_total: u64 = raw_staffing.values().copied().sum();
    let employed_by_group = if raw_staff_total == city_employed {
        raw_staffing
    } else if raw_staff_total > 0 {
        apportion(city_employed, &raw_staffing)
    } else if !workplace_slots.is_empty() {
        apportion(city_employed, &workplace_slots)
    } else if city_employed > 0 {
        let mut fallback = BTreeMap::new();
        fallback.insert(DistrictBudgetGroup::Outside, city_employed);
        fallback
    } else {
        BTreeMap::new()
    };
    for (group, employed) in employed_by_group {
        if employed == 0 {
            continue;
        }
        let entry = groups.entry(group).or_default();
        entry.assigned = true;
        entry.employed += employed;
    }

    if let Some(zones) = zones {
        for (x, z, kind) in zones.iter_cells() {
            let point = cell_center_world(x, z);
            let group = group_at(
                point,
                (point[0].round() as i32, point[1].round() as i32),
                policies,
                settlements,
            );
            let entry = groups.entry(group).or_default();
            entry.assigned = true;
            add_zone(&mut entry.zones, kind);
        }
    }

    let mut total_utility_upkeep = 0.0_f64;
    if let Some(utilities) = utilities {
        for kind in [UtilityKind::Water, UtilityKind::Power] {
            for site in utilities.sites(kind).values() {
                if !site.is_operational() {
                    continue;
                }
                let point = [site.center[0], site.center[2]];
                let group = group_at(
                    point,
                    (point[0].round() as i32, point[1].round() as i32),
                    policies,
                    settlements,
                );
                let entry = groups.entry(group).or_default();
                entry.assigned = true;
                entry.utility_sites += 1;
                entry.utility_upkeep_per_day += kind.upkeep_per_day();
                total_utility_upkeep += kind.upkeep_per_day();
            }
        }
    }

    let mut total_service_upkeep = 0.0_f64;
    if let Some(services) = services {
        for site in services.sites.values() {
            if !site.is_operational() {
                continue;
            }
            let point = [site.center[0], site.center[2]];
            let group = group_at(
                point,
                (point[0].round() as i32, point[1].round() as i32),
                policies,
                settlements,
            );
            let funding = policies
                .and_then(|policies| policies.policy_at(point))
                .map_or(1.0, |policy| f64::from(policy.service_funding));
            let entry = groups.entry(group).or_default();
            entry.assigned = true;
            entry.service_sites += 1;
            entry.service_upkeep_per_day += site.upkeep_per_day();
            entry.service_funding_sum += funding;
            total_service_upkeep += site.upkeep_per_day();
        }
    }

    if input.rates.is_some() {
        let allocation = input.settlement_allocation;
        for (settlement_id, amount) in [
            (allocation.home_settlement, allocation.home_per_day),
            (allocation.work_settlement, allocation.work_per_day),
        ] {
            if !amount.is_finite() || amount <= 0.0 {
                continue;
            }
            let group = match settlement_id.and_then(|id| settlements.and_then(|s| s.get(id))) {
                Some(settlement) => group_at(
                    [settlement.center[0] as f32, settlement.center[1] as f32],
                    (settlement.center[0], settlement.center[1]),
                    policies,
                    settlements,
                ),
                None => DistrictBudgetGroup::Outside,
            };
            let entry = groups.entry(group).or_default();
            entry.assigned = true;
            entry.settlement_tax_per_day += amount;
        }
    }

    let mut rows = Vec::new();
    for (group, entry) in &groups {
        if group.kind() != DistrictBudgetKind::District && !entry.assigned {
            continue;
        }
        let (name, funding_percent) = match group {
            DistrictBudgetGroup::District(id) => {
                let policy = policies.and_then(|store| store.get(*id));
                let name = policy.map_or(String::new(), |policy| policy.name.clone());
                let percent = policy.map(|policy| policy.service_funding_percent());
                (name, percent)
            }
            DistrictBudgetGroup::Settlement(id) => {
                let name = settlements
                    .and_then(|store| store.get(*id))
                    .map_or(String::new(), |settlement| settlement.name.clone());
                let percent = if entry.service_sites > 0 {
                    funding_percent(entry.service_funding_sum / entry.service_sites as f64 * 100.0)
                } else {
                    None
                };
                (name, percent)
            }
            DistrictBudgetGroup::Outside => {
                let percent = if entry.service_sites > 0 {
                    funding_percent(entry.service_funding_sum / entry.service_sites as f64 * 100.0)
                } else {
                    None
                };
                (OUTSIDE_DISTRICTS_NAME.to_string(), percent)
            }
        };
        let amounts = input.rates.map(|rates| {
            let budget_input = BudgetInput {
                month_days: rates.month_days,
                days_elapsed: rates.days_elapsed,
                population: entry.population,
                employed: entry.employed,
                completed_buildings: entry.completed_buildings,
                tax_per_resident_per_day: rates.tax_per_resident_per_day,
                business_tax_per_job_per_day: rates.business_tax_per_job_per_day,
                resident_tax_weight: 1.0,
                business_tax_weight: 1.0,
                settlement_tax_per_day: entry.settlement_tax_per_day,
                upkeep_per_building_per_day: rates.upkeep_per_building_per_day,
                utility_upkeep_per_day: entry.utility_upkeep_per_day,
                service_upkeep_per_day: entry.service_upkeep_per_day,
                service_funding_weight: 1.0,
                loan_interest_per_day: 0.0,
                loan_payment_per_day: 0.0,
                construction: None,
                refunds: None,
                zone_tax: None,
            };
            amounts_from_budget(&monthly_budget(&budget_input))
        });
        rows.push(DistrictBudgetRow {
            kind: group.kind(),
            id: group.id(),
            name,
            placement_count: entry.placement_count,
            completed_buildings: entry.completed_buildings,
            population: entry.population,
            employed: entry.employed,
            zones: entry.zones,
            utility_sites: entry.utility_sites,
            service_sites: entry.service_sites,
            service_funding_percent: funding_percent,
            utility_upkeep_per_day: entry.utility_upkeep_per_day,
            service_upkeep_per_day: entry.service_upkeep_per_day,
            settlement_tax_per_day: entry.settlement_tax_per_day,
            amounts,
        });
    }

    let (totals, city, reconciles, month_days) = match input.rates {
        None => (None, None, false, crate::budget::MONTH_DAYS),
        Some(rates) => {
            let mut totals = DistrictBudgetAmounts::default();
            for row in &rows {
                if let Some(amounts) = &row.amounts {
                    add_amounts(&mut totals, amounts);
                }
            }
            let city_input = BudgetInput {
                month_days: rates.month_days,
                days_elapsed: rates.days_elapsed,
                population: total_population,
                employed: city_employed,
                completed_buildings,
                tax_per_resident_per_day: rates.tax_per_resident_per_day,
                business_tax_per_job_per_day: rates.business_tax_per_job_per_day,
                resident_tax_weight: 1.0,
                business_tax_weight: 1.0,
                settlement_tax_per_day: rates.settlement_tax_per_day,
                upkeep_per_building_per_day: rates.upkeep_per_building_per_day,
                utility_upkeep_per_day: total_utility_upkeep,
                service_upkeep_per_day: total_service_upkeep,
                service_funding_weight: 1.0,
                loan_interest_per_day: 0.0,
                loan_payment_per_day: 0.0,
                construction: None,
                refunds: None,
                zone_tax: None,
            };
            let city = amounts_from_budget(&monthly_budget(&city_input));
            let reconciles = amounts_reconcile(&totals, &city);
            (
                Some(totals),
                Some(city),
                reconciles,
                rates.month_days.clamp(1, 366),
            )
        }
    };

    DistrictBudgetReport {
        month_days,
        rows,
        totals,
        city,
        reconciles,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::construction::{ConstructionPhase, ConstructionStore};
    use crate::placement::{Placement, PlacementStore};
    use crate::policy::{DistrictPolicyRequest, DistrictPolicyStore};
    use crate::population::Household;
    use crate::services::{ServiceKind, ServiceSite, ServiceStore, ServiceTier};
    use crate::settlement::{SettlementRequest, SettlementStore};
    use crate::utilities::UtilityStore;
    use crate::zone::ZoneStore;

    const SEED: u64 = 2026;

    fn placement(id: u64, x: f32, z: f32, residents: u32, jobs: u32) -> Placement {
        Placement {
            id,
            blueprint_id: format!("local:test_{id}"),
            blueprint_hash: "blake3:test".to_string(),
            blueprint_path: format!("/tmp/test_{id}.tsbp"),
            blueprint_ref: None,
            name: format!("Test {id}"),
            center: [x, 0.0, z],
            rotation_deg: 0,
            footprint_m: [8.0, 8.0],
            bounds_m: [8.0, 6.0, 8.0],
            foundation_m: 0.0,
            material_cost: 1.0,
            resident_capacity: residents,
            job_slots: jobs,
            solid_voxels: 100,
            structure: None,
            condition: 1.0,
            condition_at_s: None,
            upgrade_tier: 0,
        }
    }

    fn complete(construction: &mut ConstructionStore, id: u64) {
        construction.add_site(id, 100).expect("site");
        construction.sites.get_mut(&id).expect("site").phase = ConstructionPhase::Complete;
    }

    fn household(residents: u32, workers: u32) -> Household {
        Household {
            capacity: residents.max(1),
            residents,
            workers,
            food: 1.0,
            water: 1.0,
            rest: 1.0,
            commute_m: 0.0,
            commute_time_s: 0.0,
            income_per_day: 0.0,
            home: [0.0, 0.0],
            workplace_id: None,
        }
    }

    fn policy(
        store: &mut DistrictPolicyStore,
        name: &str,
        x: f32,
        z: f32,
        radius: f32,
        tax: f32,
        funding: f32,
    ) -> u64 {
        store
            .create(&DistrictPolicyRequest {
                name: name.to_string(),
                center: [x, z],
                radius_m: radius,
                tax_multiplier: tax,
                service_funding: funding,
                construction_allowed: true,
                blueprint_allowlist: BTreeSet::new(),
            })
            .expect("policy")
            .id
    }

    fn settlement(store: &mut SettlementStore, name: &str, x: i32, z: i32, radius: u32) -> u64 {
        store
            .found(&SettlementRequest {
                name: name.to_string(),
                owner: "player".to_string(),
                center: [x, z],
                radius_m: radius,
            })
            .expect("settlement")
            .id
    }

    fn rates() -> DistrictBudgetRates {
        DistrictBudgetRates {
            month_days: 30,
            days_elapsed: 4.5,
            tax_per_resident_per_day: 8.0,
            business_tax_per_job_per_day: 4.0,
            settlement_tax_per_day: 0.0,
            upkeep_per_building_per_day: 5.0,
        }
    }

    fn empty_construction() -> ConstructionStore {
        ConstructionStore::new(4, 1_000_000)
    }

    #[test]
    fn empty_world_has_no_rows() {
        let construction = empty_construction();
        let report = district_budget(&DistrictBudgetInput {
            seed: SEED,
            rates: Some(rates()),
            placements: None,
            construction: &construction,
            population: None,
            policies: None,
            settlements: None,
            zones: None,
            utilities: None,
            services: None,
            settlement_allocation: SettlementTaxAllocation::default(),
        });
        assert!(report.rows.is_empty());
        assert_eq!(report.totals, Some(DistrictBudgetAmounts::default()));
        assert!(report.reconciles);
    }

    #[test]
    fn closed_treasury_keeps_counts_but_omits_amounts() {
        let mut placements = PlacementStore::new(SEED);
        placements.placements.push(placement(1, 0.0, 0.0, 2, 0));
        let mut construction = empty_construction();
        complete(&mut construction, 1);
        let mut policies = DistrictPolicyStore::new(SEED);
        policy(&mut policies, "Alpha", 0.0, 0.0, 64.0, 1.5, 1.2);
        let report = district_budget(&DistrictBudgetInput {
            seed: SEED,
            rates: None,
            placements: Some(&placements),
            construction: &construction,
            population: None,
            policies: Some(&policies),
            settlements: None,
            zones: None,
            utilities: None,
            services: None,
            settlement_allocation: SettlementTaxAllocation::default(),
        });
        assert_eq!(report.rows.len(), 1);
        let row = &report.rows[0];
        assert_eq!(row.name, "Alpha");
        assert_eq!(row.placement_count, 1);
        assert_eq!(row.completed_buildings, 1);
        assert_eq!(row.service_funding_percent, Some(120));
        assert!(row.amounts.is_none());
        assert!(report.totals.is_none());
        assert!(!report.reconciles);
    }

    #[test]
    fn month_days_reports_the_clamped_month_used_by_amounts() {
        let mut placements = PlacementStore::new(SEED);
        placements.placements.push(placement(1, 0.0, 0.0, 2, 0));
        let mut construction = empty_construction();
        complete(&mut construction, 1);
        let mut runtime = CityRuntime::new(SEED);
        runtime.households.insert(1, household(2, 0));

        for (input_days, expected_days, expected_tax) in [
            (0_u32, 1_u32, 2.0 * 8.0 * 1.0),
            (1, 1, 2.0 * 8.0 * 1.0),
            (366, 366, 2.0 * 8.0 * 366.0),
            (1_000, 366, 2.0 * 8.0 * 366.0),
        ] {
            let mut rates = rates();
            rates.month_days = input_days;
            let report = district_budget(&DistrictBudgetInput {
                seed: SEED,
                rates: Some(rates),
                placements: Some(&placements),
                construction: &construction,
                population: Some(&runtime),
                policies: None,
                settlements: None,
                zones: None,
                utilities: None,
                services: None,
                settlement_allocation: SettlementTaxAllocation::default(),
            });
            assert_eq!(report.month_days, expected_days, "input={input_days}");
            let totals = report.totals.expect("totals");
            assert!(
                (totals.resident_tax - expected_tax).abs() < 1e-9,
                "input={input_days} resident_tax={}",
                totals.resident_tax
            );
        }
    }

    #[test]
    fn grouping_prefers_district_then_settlement_then_outside() {
        let mut placements = PlacementStore::new(SEED);
        placements.placements.push(placement(1, 0.0, 0.0, 2, 0)); // district Alpha
        placements.placements.push(placement(2, 200.0, 0.0, 2, 0)); // settlement Beta
        placements.placements.push(placement(3, 600.0, 0.0, 2, 0)); // outside
        let mut construction = empty_construction();
        for id in [1, 2, 3] {
            complete(&mut construction, id);
        }
        let mut policies = DistrictPolicyStore::new(SEED);
        policy(&mut policies, "Alpha", 0.0, 0.0, 50.0, 1.0, 1.0);
        let mut settlements = SettlementStore::new(SEED);
        let beta = settlement(&mut settlements, "Beta", 200, 0, 100);
        // Alpha also lies inside Beta: policy wins at its centre.
        settlement(&mut settlements, "Alpha Town", 0, 0, 100);
        let mut zones = ZoneStore::new(SEED);
        zones
            .paint(&[[0, 0], [1, 0]], ZoneKind::Residential)
            .expect("paint");
        zones
            .paint(&[[50, 0]], ZoneKind::Commercial)
            .expect("paint");
        let mut runtime = CityRuntime::new(SEED);
        runtime.households.insert(1, household(2, 0));
        runtime.households.insert(2, household(2, 0));
        runtime.households.insert(3, household(2, 0));
        let report = district_budget(&DistrictBudgetInput {
            seed: SEED,
            rates: Some(rates()),
            placements: Some(&placements),
            construction: &construction,
            population: Some(&runtime),
            policies: Some(&policies),
            settlements: Some(&settlements),
            zones: Some(&zones),
            utilities: None,
            services: None,
            settlement_allocation: SettlementTaxAllocation::default(),
        });
        assert_eq!(report.rows.len(), 3);
        assert_eq!(report.rows[0].kind, DistrictBudgetKind::District);
        assert_eq!(report.rows[0].name, "Alpha");
        assert_eq!(report.rows[0].population, 2);
        assert_eq!(report.rows[0].zones.residential, 2);
        assert_eq!(report.rows[1].kind, DistrictBudgetKind::Settlement);
        assert_eq!(report.rows[1].id, beta);
        assert_eq!(report.rows[1].population, 2);
        assert_eq!(report.rows[1].zones.commercial, 1);
        assert_eq!(report.rows[2].kind, DistrictBudgetKind::Outside);
        assert_eq!(report.rows[2].population, 2);
        assert!(report.reconciles);
        let totals = report.totals.expect("totals");
        assert_eq!(totals.resident_tax, 6.0 * 8.0 * 30.0);
        assert_eq!(totals.building_upkeep, 3.0 * 5.0 * 30.0);
        assert_eq!(
            totals.net_contribution,
            totals.resident_tax - totals.building_upkeep
        );
    }

    #[test]
    fn rows_reconcile_tax_wages_and_upkeep_with_city_budget() {
        let mut placements = PlacementStore::new(SEED);
        placements.placements.push(placement(1, 0.0, 0.0, 3, 0));
        placements.placements.push(placement(2, 10.0, 0.0, 0, 4));
        let mut construction = empty_construction();
        complete(&mut construction, 1);
        complete(&mut construction, 2);
        let mut policies = DistrictPolicyStore::new(SEED);
        policy(&mut policies, "Core", 0.0, 0.0, 64.0, 1.5, 1.25);
        let mut runtime = CityRuntime::new(SEED);
        runtime.households.insert(1, household(3, 2));
        runtime.staffing.insert(2, 2);
        let mut utilities = UtilityStore::new(SEED);
        utilities
            .add_site(2, UtilityKind::Water, [10.0, 0.0, 0.0])
            .expect("utility");
        let mut services = ServiceStore::new(SEED);
        let mut site = ServiceSite::default_for(ServiceKind::School, ServiceTier::Basic);
        site.center = [10.0, 0.0, 0.0];
        services.sites.insert(2, site);
        let report = district_budget(&DistrictBudgetInput {
            seed: SEED,
            rates: Some(rates()),
            placements: Some(&placements),
            construction: &construction,
            population: Some(&runtime),
            policies: Some(&policies),
            settlements: None,
            zones: None,
            utilities: Some(&utilities),
            services: Some(&services),
            settlement_allocation: SettlementTaxAllocation::default(),
        });
        assert!(report.reconciles);
        assert_eq!(report.rows.len(), 1);
        let row = &report.rows[0];
        assert_eq!(row.service_funding_percent, Some(125));
        let amounts = row.amounts.expect("amounts");
        assert_eq!(amounts.resident_tax, 3.0 * 8.0 * 30.0);
        assert_eq!(amounts.business_tax, 2.0 * 4.0 * 30.0);
        assert_eq!(amounts.wages, 2.0 * 20.0 * 30.0);
        assert_eq!(amounts.building_upkeep, 2.0 * 5.0 * 30.0);
        assert_eq!(
            amounts.utility_upkeep,
            UtilityKind::Water.upkeep_per_day() * 30.0
        );
        assert_eq!(
            amounts.service_funding,
            ServiceSite::default_for(ServiceKind::School, ServiceTier::Basic).upkeep_per_day()
                * 30.0
        );
        assert_eq!(report.city, report.totals);
    }

    #[test]
    fn settlement_surcharge_lands_on_the_owning_group_and_reconciles() {
        let mut placements = PlacementStore::new(SEED);
        placements.placements.push(placement(1, 0.0, 0.0, 2, 0));
        let mut construction = empty_construction();
        complete(&mut construction, 1);
        let mut settlements = SettlementStore::new(SEED);
        let home = settlement(&mut settlements, "Home", 0, 0, 100);
        let mut rates = rates();
        rates.settlement_tax_per_day = 12.0;
        let report = district_budget(&DistrictBudgetInput {
            seed: SEED,
            rates: Some(rates),
            placements: Some(&placements),
            construction: &construction,
            population: None,
            policies: None,
            settlements: Some(&settlements),
            zones: None,
            utilities: None,
            services: None,
            settlement_allocation: SettlementTaxAllocation {
                home_settlement: Some(home),
                work_settlement: Some(home),
                home_per_day: 9.0,
                work_per_day: 3.0,
            },
        });
        assert!(report.reconciles);
        assert_eq!(report.rows.len(), 1);
        assert_eq!(report.rows[0].kind, DistrictBudgetKind::Settlement);
        assert!((report.rows[0].settlement_tax_per_day - 12.0).abs() < 1e-9);
        let amounts = report.rows[0].amounts.expect("amounts");
        assert!((amounts.settlement_tax - 360.0).abs() < 1e-9);
    }

    #[test]
    fn funding_percent_is_policy_value_or_site_mean() {
        let mut placements = PlacementStore::new(SEED);
        placements.placements.push(placement(1, 0.0, 0.0, 0, 2));
        placements.placements.push(placement(2, 200.0, 0.0, 0, 2));
        let mut construction = empty_construction();
        complete(&mut construction, 1);
        complete(&mut construction, 2);
        let mut policies = DistrictPolicyStore::new(SEED);
        policy(&mut policies, "Funded", 0.0, 0.0, 64.0, 1.0, 1.4);
        let mut services = ServiceStore::new(SEED);
        let mut site = ServiceSite::default_for(ServiceKind::Clinic, ServiceTier::Basic);
        site.center = [0.0, 0.0, 0.0];
        services.sites.insert(1, site);
        let mut outside = ServiceSite::default_for(ServiceKind::Fire, ServiceTier::Basic);
        outside.center = [200.0, 0.0, 0.0];
        services.sites.insert(2, outside);
        let report = district_budget(&DistrictBudgetInput {
            seed: SEED,
            rates: Some(rates()),
            placements: Some(&placements),
            construction: &construction,
            population: None,
            policies: Some(&policies),
            settlements: None,
            zones: None,
            utilities: None,
            services: Some(&services),
            settlement_allocation: SettlementTaxAllocation::default(),
        });
        assert_eq!(report.rows[0].service_funding_percent, Some(140));
        assert_eq!(report.rows[1].kind, DistrictBudgetKind::Outside);
        assert_eq!(report.rows[1].service_funding_percent, Some(100));
        assert_eq!(report.rows[0].service_sites, 1);
        assert_eq!(report.rows[1].service_sites, 1);
    }

    #[test]
    fn foreign_seed_stores_are_neutral() {
        let mut placements = PlacementStore::new(SEED);
        placements.placements.push(placement(1, 0.0, 0.0, 2, 0));
        let mut construction = empty_construction();
        complete(&mut construction, 1);
        let mut policies = DistrictPolicyStore::new(SEED + 1);
        policy(&mut policies, "Foreign", 0.0, 0.0, 64.0, 1.0, 1.0);
        let mut runtime = CityRuntime::new(SEED + 1);
        runtime.households.insert(1, household(2, 0));
        let report = district_budget(&DistrictBudgetInput {
            seed: SEED,
            rates: Some(rates()),
            placements: Some(&placements),
            construction: &construction,
            population: Some(&runtime),
            policies: Some(&policies),
            settlements: None,
            zones: None,
            utilities: None,
            services: None,
            settlement_allocation: SettlementTaxAllocation::default(),
        });
        assert_eq!(report.rows.len(), 1);
        assert_eq!(report.rows[0].kind, DistrictBudgetKind::Outside);
        assert_eq!(report.rows[0].population, 0);
        assert!(report.reconciles);
    }

    #[test]
    fn employment_reconciles_when_staffing_is_missing() {
        let mut placements = PlacementStore::new(SEED);
        placements.placements.push(placement(1, 0.0, 0.0, 3, 0));
        placements.placements.push(placement(2, 10.0, 0.0, 0, 4));
        let mut construction = empty_construction();
        complete(&mut construction, 1);
        complete(&mut construction, 2);
        let mut runtime = CityRuntime::new(SEED);
        runtime.households.insert(1, household(3, 3));
        // No staffing map: fall back to completed workplace slots.
        let report = district_budget(&DistrictBudgetInput {
            seed: SEED,
            rates: Some(rates()),
            placements: Some(&placements),
            construction: &construction,
            population: Some(&runtime),
            policies: None,
            settlements: None,
            zones: None,
            utilities: None,
            services: None,
            settlement_allocation: SettlementTaxAllocation::default(),
        });
        assert!(report.reconciles);
        let employed: u64 = report.rows.iter().map(|row| row.employed).sum();
        assert_eq!(employed, 3);
    }

    #[test]
    fn apportion_is_exact_and_deterministic() {
        let mut weights = BTreeMap::new();
        weights.insert(DistrictBudgetGroup::District(1), 1);
        weights.insert(DistrictBudgetGroup::District(2), 2);
        let split = apportion(10, &weights);
        assert_eq!(split.get(&DistrictBudgetGroup::District(1)), Some(&3));
        assert_eq!(split.get(&DistrictBudgetGroup::District(2)), Some(&7));
        assert_eq!(split.values().sum::<u64>(), 10);
        assert!(apportion(5, &BTreeMap::new()).is_empty());
    }
}
