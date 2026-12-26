//! Structural condition and repair pricing.
//!
//! A completed building starts at full condition ([`FULL_CONDITION`]) and wears
//! linearly with its simulated age: [`CONDITION_DECAY_PER_YEAR`] per 365-day
//! year, so a fifty-year-old structure reaches zero. The model is
//! engine-agnostic and clock-free; callers pass the simulated second at which
//! the structure completed and the current simulated second, exactly like
//! [`bulldoze_refund`](crate::construction::bulldoze_refund).
//!
//! Repairing a structure charges [`REPAIR_COST_FRACTION`] of its material price
//! scaled by the missing condition and restores it to [`FULL_CONDITION`].
//! Repairing a pristine structure is a free no-op, so a repeated click can
//! never bill twice.
//!
//! # Save compatibility
//!
//! The persisted fields on [`Placement`](crate::placement::Placement) default to
//! `1.0` and are skipped while pristine, so a save written before this module
//! existed loads at full condition and re-serializes byte-identically.

use crate::economy::{Economy, DAY_SECONDS};
use crate::placement::{Placement, PlacementStore};

/// Condition lost per simulated year of structure age.
pub const CONDITION_DECAY_PER_YEAR: f32 = 0.02;

/// Simulated seconds in one 365-day year, used to convert age into decay.
pub const SECONDS_PER_YEAR: f64 = 365.0 * DAY_SECONDS;

/// Repair price as a fraction of the material price at zero condition.
pub const REPAIR_COST_FRACTION: f64 = 0.25;

/// Full (pristine) condition. A structure at or above this value needs no work.
pub const FULL_CONDITION: f32 = 1.0;

/// Lowest reachable condition. A structure never inverts or goes negative.
pub const MIN_CONDITION: f32 = 0.0;

/// Lowest condition efficiency multiplier, reached at zero condition.
///
/// A completely worn structure still operates at a quarter of its output,
/// so repairs matter without a neglected building becoming a dead asset.
pub const MIN_CONDITION_FACTOR: f32 = 0.25;

/// Condition below which a completed building raises the one-shot warning.
///
/// Must match the shell's condition warning predicate; the bridge reports
/// the derived flag so the client never recomputes the threshold.
pub const CONDITION_WARNING_THRESHOLD: f32 = 0.5;

/// Clamp a condition into `0.0..=1.0`.
///
/// A non-finite value reads as [`FULL_CONDITION`]: a corrupt or hand-edited
/// record must not invent damage, the same fail-open rule
/// [`bulldoze_refund`](crate::construction::bulldoze_refund) applies to money.
#[must_use]
pub fn clamp_condition(condition: f32) -> f32 {
    if !condition.is_finite() {
        return FULL_CONDITION;
    }
    condition.clamp(MIN_CONDITION, FULL_CONDITION)
}

/// Apply `elapsed_s` seconds of linear wear to `base` condition.
///
/// Negative, zero, and non-finite elapsed times change nothing, so a paused
/// clock or a clock jump cannot age a building (D-021).
#[must_use]
pub fn decay_condition(base: f32, elapsed_s: f64) -> f32 {
    let base = clamp_condition(base);
    if !elapsed_s.is_finite() || elapsed_s <= 0.0 {
        return base;
    }
    let years = (elapsed_s / SECONDS_PER_YEAR) as f32;
    clamp_condition(base - CONDITION_DECAY_PER_YEAR * years)
}

/// Condition of a structure that completed at `completed_at_s`, read at `now_s`.
///
/// Completion is pristine; the result decays linearly and never leaves
/// `0.0..=1.0`. A non-finite timestamp reads as pristine.
#[must_use]
pub fn condition_at(completed_at_s: f64, now_s: f64) -> f32 {
    if !completed_at_s.is_finite() || !now_s.is_finite() {
        return FULL_CONDITION;
    }
    decay_condition(FULL_CONDITION, now_s - completed_at_s)
}

/// Authoritative repair price for one structure.
///
/// `material_cost * 25% * (1 - condition)`, so a pristine structure costs
/// nothing and a fully worn one costs a quarter of its material price.
/// Non-finite or negative prices are treated as zero rather than propagated.
#[must_use]
pub fn repair_cost(material_cost: f64, condition: f32) -> f64 {
    let material = if material_cost.is_finite() {
        material_cost.max(0.0)
    } else {
        0.0
    };
    let missing = f64::from(FULL_CONDITION - clamp_condition(condition));
    material * REPAIR_COST_FRACTION * missing
}

/// Effective output multiplier for a structural condition.
///
/// The band is linear across `0.25..=1.0`: `0.25 + 0.75 * clamp(condition)`.
/// A pristine structure (or a non-finite corrupt value, through
/// [`clamp_condition`]) returns exactly `1.0`, so full-condition worlds keep
/// their existing arithmetic, save bytes, and checksums. Lower condition
/// lowers the multiplier monotonically and never leaves the band.
#[must_use]
pub fn condition_factor(condition: f32) -> f32 {
    let clamped = clamp_condition(condition);
    if clamped >= FULL_CONDITION {
        return 1.0;
    }
    MIN_CONDITION_FACTOR + (1.0 - MIN_CONDITION_FACTOR) * clamped
}

/// Weighted average [`condition_factor`] over `(condition, weight)` items.
///
/// Zero weights are ignored and an empty or all-zero input returns exactly
/// `1.0` (neutral). An all-pristine input also returns exactly `1.0`; mixed
/// inputs stay inside `MIN_CONDITION_FACTOR..=1.0`.
#[must_use]
pub fn weighted_condition_factor<I>(items: I) -> f32
where
    I: IntoIterator<Item = (f32, u64)>,
{
    let mut weighted = 0.0_f64;
    let mut total = 0.0_f64;
    let mut all_full = true;
    for (condition, weight) in items {
        if weight == 0 {
            continue;
        }
        if clamp_condition(condition) < FULL_CONDITION {
            all_full = false;
        }
        let w = weight as f64;
        weighted += f64::from(condition_factor(condition)) * w;
        total += w;
    }
    if total <= 0.0 || all_full {
        return 1.0;
    }
    (weighted / total).clamp(f64::from(MIN_CONDITION_FACTOR), 1.0) as f32
}

/// Monthly tax income restored by repairing one completed building to full.
///
/// `monthly income gain = (resident_capacity * resident_tax_per_day +
/// job_slots * business_tax_per_job_per_day) * (1 - condition_factor) * 30`.
/// It is a deterministic projection from the current treasury rates: non-finite
/// or negative rates contribute zero, and a pristine condition returns `0.0`
/// exactly. Repairs do not change rates, so this is the recovered share of the
/// building's own tax contribution.
#[must_use]
pub fn monthly_income_gain(
    resident_capacity: u32,
    job_slots: u32,
    resident_tax_per_day: f64,
    business_tax_per_job_per_day: f64,
    condition: f32,
) -> f64 {
    let rate = |value: f64| {
        if value.is_finite() {
            value.max(0.0)
        } else {
            0.0
        }
    };
    let factor = f64::from(condition_factor(condition));
    let missing = (1.0 - factor).max(0.0);
    if missing == 0.0 {
        return 0.0;
    }
    let base = f64::from(resident_capacity) * rate(resident_tax_per_day)
        + f64::from(job_slots) * rate(business_tax_per_job_per_day);
    base * missing * f64::from(crate::budget::MONTH_DAYS)
}

/// Whether a condition is below the one-shot completion warning threshold.
///
/// A non-finite condition reads as pristine and never warns.
#[must_use]
pub fn condition_warning_due(condition: f32) -> bool {
    clamp_condition(condition) < CONDITION_WARNING_THRESHOLD
}

/// Serde default for a pristine condition.
#[must_use]
pub const fn full_condition() -> f32 {
    FULL_CONDITION
}

/// Result of one repair action.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct RepairOutcome {
    /// Charge the treasury should collect; `0.0` for a pristine structure.
    pub cost: f64,
    /// Condition measured before the repair.
    pub condition_before: f32,
    /// Condition after the repair; always [`FULL_CONDITION`].
    pub condition_after: f32,
    /// Whether the structure actually changed. `false` is the free no-op.
    pub applied: bool,
}

/// Skip reason code for a placement still under construction.
pub const SKIP_NOT_COMPLETE: &str = "not_complete";

/// Skip reason code for a completed placement that is already pristine.
pub const SKIP_AT_FULL_CONDITION: &str = "at_full_condition";

/// One eligible building in a batch repair plan.
#[derive(Debug, Clone, PartialEq)]
pub struct RepairAllItem {
    /// Placement id, unique within the plan.
    pub id: u64,
    /// Display name copied from the placement.
    pub name: String,
    /// Condition measured before the repair at the plan clock.
    pub condition_before: f32,
    /// Authoritative single-repair price at the plan clock.
    pub cost: f64,
}

/// Read-only deterministic plan for repairing every eligible placement.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct RepairAllPlan {
    /// Eligible damaged, completed placements in store order.
    pub items: Vec<RepairAllItem>,
    /// Sum of the eligible item costs, charged once by the batch action.
    pub total_cost: f64,
    /// Placements skipped because their construction site is not complete.
    pub skipped_not_complete: usize,
    /// Completed placements skipped because their condition is already full.
    pub skipped_at_full_condition: usize,
}

impl RepairAllPlan {
    /// Number of eligible placements.
    #[must_use]
    pub fn count(&self) -> usize {
        self.items.len()
    }

    /// Total skipped placements across every reason.
    #[must_use]
    pub fn skipped_total(&self) -> usize {
        self.skipped_not_complete + self.skipped_at_full_condition
    }

    /// Count skipped for one stable reason code.
    #[must_use]
    pub fn skip_count(&self, reason: &str) -> usize {
        match reason {
            SKIP_NOT_COMPLETE => self.skipped_not_complete,
            SKIP_AT_FULL_CONDITION => self.skipped_at_full_condition,
            _ => 0,
        }
    }
}

/// One building actually repaired by a batch action.
#[derive(Debug, Clone, PartialEq)]
pub struct RepairAllApplied {
    /// Placement id repaired exactly once.
    pub id: u64,
    /// Condition measured before the repair.
    pub condition_before: f32,
    /// Condition after the repair; always [`FULL_CONDITION`].
    pub condition_after: f32,
    /// Price charged for this building.
    pub cost: f64,
}

/// Result of an applied batch repair.
#[derive(Debug, Clone, PartialEq)]
pub struct RepairAllOutcome {
    /// Repaired buildings in store order.
    pub repaired: Vec<RepairAllApplied>,
    /// Total price charged once through the treasury.
    pub total_cost: f64,
}

/// Refusal reason for a batch repair.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RepairAllError {
    /// The plan had no eligible placements.
    ZeroEligible,
    /// The treasury could not pay the plan's total cost.
    InsufficientFunds,
    /// A planned placement changed before it could be repaired.
    StalePlan,
}

impl RepairAllError {
    /// Stable refusal code matching the single-building repair vocabulary.
    #[must_use]
    pub const fn code(self) -> &'static str {
        match self {
            Self::ZeroEligible => SKIP_AT_FULL_CONDITION,
            Self::InsufficientFunds => "insufficient_funds",
            Self::StalePlan => "stale_plan",
        }
    }
}

/// Build the deterministic batch repair plan at `now_s`.
///
/// `completion` returns `(complete, completed_at_s)` for a placement id,
/// matching the construction store contract: an absent site is complete with
/// no completion timestamp. Every placement is visited once in store order,
/// so item ids are unique by construction. An incomplete site is skipped as
/// [`SKIP_NOT_COMPLETE`]; a completed site at or above [`FULL_CONDITION`] is
/// skipped as [`SKIP_AT_FULL_CONDITION`]. The plan is read-only and never
/// mutates a placement or a treasury.
#[must_use]
pub fn plan_repair_all<F>(placements: &[Placement], mut completion: F, now_s: f64) -> RepairAllPlan
where
    F: FnMut(u64) -> (bool, Option<f64>),
{
    let mut plan = RepairAllPlan::default();
    for placement in placements {
        let (complete, completed_at_s) = completion(placement.id);
        if !complete {
            plan.skipped_not_complete += 1;
            continue;
        }
        let condition_before = placement.condition_at(completed_at_s, now_s);
        if condition_before >= FULL_CONDITION {
            plan.skipped_at_full_condition += 1;
            continue;
        }
        let cost = repair_cost(placement.material_cost, condition_before);
        plan.total_cost += cost;
        plan.items.push(RepairAllItem {
            id: placement.id,
            name: placement.name.clone(),
            condition_before,
            cost,
        });
    }
    plan
}

/// Apply a planned batch repair atomically through the treasury.
///
/// Charges `plan.total_cost` once with [`Economy::try_charge_road`], the same
/// treasury path the single-repair bridge uses, then repairs each planned
/// building with [`Placement::repair`] so condition, anchor, and repair stamp
/// match a single repair exactly. If the charge is refused, the plan is empty,
/// or any planned building is missing/changed, nothing is charged and every
/// placement remains unchanged (a partial mutation is rolled back and any
/// charge is refunded).
pub fn repair_all_with_treasury<F>(
    placements: &mut [Placement],
    plan: &RepairAllPlan,
    mut completion: F,
    now_s: f64,
    treasury: &mut Economy,
) -> Result<RepairAllOutcome, RepairAllError>
where
    F: FnMut(u64) -> (bool, Option<f64>),
{
    if plan.items.is_empty() {
        return Err(RepairAllError::ZeroEligible);
    }
    let planned_total: f64 = plan.items.iter().map(|item| item.cost).sum();
    if !plan.total_cost.is_finite() || (planned_total - plan.total_cost).abs() > 1e-6 {
        return Err(RepairAllError::StalePlan);
    }
    if !treasury.try_charge_road(plan.total_cost) {
        return Err(RepairAllError::InsufficientFunds);
    }
    let snapshot = placements.to_vec();
    let mut repaired = Vec::with_capacity(plan.items.len());
    for item in &plan.items {
        let Some(index) = placements
            .iter()
            .position(|placement| placement.id == item.id)
        else {
            placements.clone_from_slice(&snapshot);
            treasury.refund_road(plan.total_cost);
            return Err(RepairAllError::StalePlan);
        };
        let (complete, completed_at_s) = completion(item.id);
        if !complete {
            placements.clone_from_slice(&snapshot);
            treasury.refund_road(plan.total_cost);
            return Err(RepairAllError::StalePlan);
        }
        let outcome = placements[index].repair(completed_at_s, now_s);
        if !outcome.applied || (outcome.cost - item.cost).abs() > 1e-9 {
            placements.clone_from_slice(&snapshot);
            treasury.refund_road(plan.total_cost);
            return Err(RepairAllError::StalePlan);
        }
        repaired.push(RepairAllApplied {
            id: item.id,
            condition_before: outcome.condition_before,
            condition_after: outcome.condition_after,
            cost: outcome.cost,
        });
    }
    Ok(RepairAllOutcome {
        repaired,
        total_cost: plan.total_cost,
    })
}

impl PlacementStore {
    /// Batch-repair stored placements through the treasury and invalidate the
    /// derived checksum cache.
    ///
    /// Mirrors [`repair_all_with_treasury`] on the store's placement list. The
    /// method drops the cached checksum after the attempt because a successful
    /// repair changes serialized condition bytes (a failed rollback leaves the
    /// bytes unchanged, so dropping the cache is still safe). Query geometry is
    /// untouched, so the spatial indexes remain valid.
    pub fn repair_all_with_treasury<F>(
        &mut self,
        plan: &RepairAllPlan,
        completion: F,
        now_s: f64,
        treasury: &mut Economy,
    ) -> Result<RepairAllOutcome, RepairAllError>
    where
        F: FnMut(u64) -> (bool, Option<f64>),
    {
        let outcome =
            repair_all_with_treasury(&mut self.placements, plan, completion, now_s, treasury);
        self.invalidate_checksum_cache();
        outcome
    }
}

/// Whether a stored condition is pristine and can be omitted from the save.
///
/// Values at or above [`FULL_CONDITION`] are skipped so an untouched save keeps
/// the exact bytes it had before this field existed.
#[must_use]
pub fn condition_is_pristine(condition: &f32) -> bool {
    *condition >= FULL_CONDITION
}

#[cfg(test)]
mod tests {
    use super::*;

    fn years(count: f64) -> f64 {
        count * SECONDS_PER_YEAR
    }

    #[test]
    fn condition_decays_two_percent_per_year() {
        assert_eq!(condition_at(0.0, 0.0), 1.0);
        assert!((decay_condition(1.0, years(1.0)) - 0.98).abs() < 1e-6);
        assert!((decay_condition(1.0, years(10.0)) - 0.8).abs() < 1e-6);
        assert!((decay_condition(1.0, years(25.0)) - 0.5).abs() < 1e-6);
    }

    #[test]
    fn condition_decay_is_bounded_and_ignores_stale_clocks() {
        assert_eq!(decay_condition(1.0, years(50.0)), 0.0);
        assert_eq!(decay_condition(1.0, years(500.0)), 0.0);
        assert_eq!(decay_condition(0.4, -years(3.0)), 0.4);
        assert_eq!(decay_condition(0.4, f64::NAN), 0.4);
        assert_eq!(decay_condition(0.4, f64::INFINITY), 0.4);
        assert_eq!(clamp_condition(f32::NAN), 1.0);
        assert_eq!(clamp_condition(-2.0), 0.0);
        assert_eq!(clamp_condition(2.0), 1.0);
    }

    #[test]
    fn non_finite_conditions_fail_open_to_full_condition() {
        for condition in [f32::NAN, f32::INFINITY, f32::NEG_INFINITY] {
            assert_eq!(clamp_condition(condition), FULL_CONDITION);
            assert_eq!(condition_factor(condition), 1.0);
            assert_eq!(weighted_condition_factor([(condition, 1)]), 1.0);
            assert!(!condition_warning_due(condition));
            assert_eq!(monthly_income_gain(5, 10, 8.0, 4.0, condition), 0.0);
        }
        assert_eq!(clamp_condition(f32::NEG_INFINITY), 1.0);
        assert_eq!(condition_factor(f32::NEG_INFINITY), 1.0);
        assert_eq!(weighted_condition_factor([(f32::NEG_INFINITY, 1)]), 1.0);
        assert!(!condition_warning_due(f32::NEG_INFINITY));
    }

    #[test]
    fn condition_at_reads_age_from_completion() {
        assert_eq!(condition_at(1_000.0, 500.0), 1.0);
        assert_eq!(condition_at(f64::NAN, 0.0), 1.0);
        assert!((condition_at(0.0, years(10.0)) - 0.8).abs() < 1e-6);
    }

    #[test]
    fn repair_cost_scales_with_missing_condition() {
        assert_eq!(repair_cost(100.0, 1.0), 0.0);
        assert_eq!(repair_cost(100.0, 0.0), 25.0);
        assert!((repair_cost(100.0, 0.5) - 12.5).abs() < 1e-9);
        assert_eq!(repair_cost(100.0, 2.0), 0.0);
        assert_eq!(repair_cost(-100.0, 0.5), 0.0);
        assert_eq!(repair_cost(f64::NAN, 0.5), 0.0);
    }

    #[test]
    fn pristine_condition_is_skipped_in_serde() {
        assert!(condition_is_pristine(&1.0));
        assert!(condition_is_pristine(&1.5));
        assert!(!condition_is_pristine(&0.99));
        assert_eq!(full_condition(), 1.0);
    }

    fn request(x: f32, z: f32) -> crate::placement::PlacementRequest {
        crate::placement::PlacementRequest {
            blueprint_id: "local:house".to_string(),
            blueprint_hash: "blake3:test".to_string(),
            blueprint_path: "/townsmith/house.tsbp".to_string(),
            name: "House".to_string(),
            bounds_m: [6.0, 4.0, 6.0],
            center_x: x,
            center_z: z,
            rotation_deg: 0,
            material_cost: 100.0,
            resident_capacity: 2,
            job_slots: 0,
            solid_voxels: 100,
            structure: None,
        }
    }

    fn two_placements() -> Vec<Placement> {
        let mut store = crate::placement::PlacementStore::new(2026);
        let flat = |_x: i64, _z: i64| 32_u16;
        store.place(&request(100.0, 100.0), flat).expect("first");
        store.place(&request(120.0, 100.0), flat).expect("second");
        store.placements
    }

    fn aged_ten_years() -> f64 {
        years(10.0)
    }

    #[test]
    fn batch_plan_skips_incomplete_and_pristine_with_unique_ids() {
        let placements = two_placements();
        let now = aged_ten_years();
        let mut plan = plan_repair_all(&placements, |_id| (true, Some(0.0)), now);
        assert_eq!(plan.count(), 2);
        assert_eq!(plan.skipped_total(), 0);
        assert!((plan.total_cost - 10.0).abs() < 1e-4);
        let ids: std::collections::HashSet<u64> = plan.items.iter().map(|item| item.id).collect();
        assert_eq!(ids.len(), 2, "each placement appears once");
        assert_eq!(plan.items[0].id, placements[0].id);
        assert_eq!(plan.items[1].id, placements[1].id);
        assert!((plan.items[0].condition_before - 0.8).abs() < 0.01);
        assert_eq!(plan.skip_count(SKIP_NOT_COMPLETE), 0);
        assert_eq!(plan.skip_count(SKIP_AT_FULL_CONDITION), 0);

        // Second placement under construction, first pristine at the same clock.
        let skipped = plan_repair_all(
            &placements,
            |id| {
                if id == placements[0].id {
                    (true, Some(now))
                } else {
                    (false, None)
                }
            },
            now,
        );
        assert!(skipped.items.is_empty());
        assert_eq!(skipped.skipped_not_complete, 1);
        assert_eq!(skipped.skipped_at_full_condition, 1);
        assert_eq!(skipped.skip_count(SKIP_NOT_COMPLETE), 1);
        assert_eq!(skipped.skip_count(SKIP_AT_FULL_CONDITION), 1);
        assert_eq!(skipped.items.len(), 0);
        assert_eq!(skipped.total_cost, 0.0);
        // The plan is read-only and leaves the stored placements pristine.
        assert!(placements
            .iter()
            .all(|placement| placement.condition == 1.0));
        assert!(placements
            .iter()
            .all(|placement| placement.condition_at_s.is_none()));
        let _ = &mut plan;
    }

    #[test]
    fn batch_repair_charges_once_resets_anchor_and_round_trips() {
        let mut placements = two_placements();
        let now = aged_ten_years();
        let plan = plan_repair_all(&placements, |_id| (true, Some(0.0)), now);
        let mut treasury = Economy::new(2026);
        let balance_before = treasury.balance;
        let outcome = repair_all_with_treasury(
            &mut placements,
            &plan,
            |_id| (true, Some(0.0)),
            now,
            &mut treasury,
        )
        .expect("batch repair");
        assert_eq!(outcome.repaired.len(), 2);
        assert_eq!(outcome.total_cost, plan.total_cost);
        assert!((treasury.balance - (balance_before - plan.total_cost)).abs() < 1e-9);
        assert_eq!(treasury.construction_spent, 0.0);
        let applied_ids: std::collections::HashSet<u64> =
            outcome.repaired.iter().map(|entry| entry.id).collect();
        assert_eq!(applied_ids.len(), 2);
        for placement in &placements {
            assert!((placement.condition - FULL_CONDITION).abs() < f32::EPSILON);
            assert_eq!(placement.condition_at_s, Some(now));
        }

        // A second plan is empty: a pristine batch is a free no-op forever.
        let again = plan_repair_all(&placements, |_id| (true, Some(0.0)), now);
        assert_eq!(again.count(), 0);
        assert_eq!(again.skipped_at_full_condition, 2);
        let before = treasury.balance;
        let refusal = repair_all_with_treasury(
            &mut placements,
            &again,
            |_id| (true, Some(0.0)),
            now,
            &mut treasury,
        )
        .expect_err("empty plan refused");
        assert_eq!(refusal, RepairAllError::ZeroEligible);
        assert_eq!(refusal.code(), SKIP_AT_FULL_CONDITION);
        assert_eq!(treasury.balance, before);

        // The reset, its stamp, and the treasury survive save/load.
        let json = serde_json::to_string(&placements).expect("json");
        let decoded: Vec<Placement> = serde_json::from_str(&json).expect("load");
        assert_eq!(decoded, placements);
        assert!(decoded
            .iter()
            .all(|placement| placement.condition_at_s == Some(now)));
        let reloaded_plan = plan_repair_all(&decoded, |_id| (true, Some(0.0)), now);
        assert_eq!(reloaded_plan.count(), 0);
    }

    #[test]
    fn batch_repair_refuses_insufficient_funds_atomically() {
        let mut placements = two_placements();
        let now = aged_ten_years();
        let plan = plan_repair_all(&placements, |_id| (true, Some(0.0)), now);
        let mut treasury = Economy::new(2026);
        treasury.balance = 1.0;
        treasury.bankrupt = false;
        let balance_before = treasury.balance;
        let before_json = serde_json::to_string(&placements).expect("json");
        let refusal = repair_all_with_treasury(
            &mut placements,
            &plan,
            |_id| (true, Some(0.0)),
            now,
            &mut treasury,
        )
        .expect_err("insufficient funds");
        assert_eq!(refusal, RepairAllError::InsufficientFunds);
        assert_eq!(refusal.code(), "insufficient_funds");
        assert_eq!(treasury.balance, balance_before);
        assert_eq!(treasury.construction_spent, 0.0);
        assert_eq!(
            serde_json::to_string(&placements).expect("json"),
            before_json
        );
        assert!(placements
            .iter()
            .all(|placement| placement.condition == 1.0));
        assert!(placements
            .iter()
            .all(|placement| placement.condition_at_s.is_none()));

        // A plan whose second building became pristine after planning rolls
        // back the first building's mutation and the single charge.
        treasury.balance = 100.0;
        let stale_balance_before = treasury.balance;
        let _ = placements[1].repair(Some(0.0), now);
        let changed_json = serde_json::to_string(&placements).expect("json");
        let stale = repair_all_with_treasury(
            &mut placements,
            &plan,
            |_id| (true, Some(0.0)),
            now,
            &mut treasury,
        )
        .expect_err("stale plan");
        assert_eq!(stale, RepairAllError::StalePlan);
        assert_eq!(treasury.balance, stale_balance_before);
        assert_eq!(
            serde_json::to_string(&placements).expect("json"),
            changed_json,
            "the first building's repair is rolled back and the second stays as it was"
        );
        assert!(placements[0].condition_at_s.is_none());
        assert_eq!(placements[1].condition_at_s, Some(now));
    }

    #[test]
    fn condition_factor_is_linear_and_pristine_exact() {
        assert_eq!(condition_factor(1.0), 1.0);
        assert_eq!(condition_factor(2.0), 1.0);
        assert_eq!(condition_factor(f32::NAN), 1.0);
        assert_eq!(condition_factor(0.0), MIN_CONDITION_FACTOR);
        assert_eq!(condition_factor(-1.0), MIN_CONDITION_FACTOR);
        assert!((condition_factor(0.5) - 0.625).abs() < 1e-6);
        let mut previous = 0.0;
        for step in 0..=100 {
            let value = condition_factor(step as f32 / 100.0);
            assert!(value >= previous, "factor must be monotonic");
            assert!((MIN_CONDITION_FACTOR..=1.0).contains(&value));
            previous = value;
        }
    }

    #[test]
    fn weighted_condition_factor_is_exact_for_neutral_and_pristine() {
        assert_eq!(weighted_condition_factor(std::iter::empty()), 1.0);
        assert_eq!(weighted_condition_factor([(1.0, 0), (0.0, 0)]), 1.0);
        assert_eq!(
            weighted_condition_factor([(1.0, 5), (1.0, 7), (2.0, 1)]),
            1.0
        );
        let mixed = weighted_condition_factor([(1.0, 1), (0.0, 1)]);
        assert!((mixed - (1.0 + MIN_CONDITION_FACTOR) / 2.0).abs() < 1e-6);
        let worn = weighted_condition_factor([(0.0, 10)]);
        assert_eq!(worn, MIN_CONDITION_FACTOR);
    }

    #[test]
    fn monthly_income_gain_scales_with_missing_condition() {
        assert_eq!(monthly_income_gain(0, 10, 8.0, 4.0, 1.0), 0.0);
        // 10 jobs * 4/day * (1 - 0.625) * 30 = 450.
        let gain = monthly_income_gain(0, 10, 8.0, 4.0, 0.5);
        assert!((gain - 450.0).abs() < 1e-6);
        // 5 residents * 8/day * 0.375 * 30 = 450.
        let homes = monthly_income_gain(5, 0, 8.0, 4.0, 0.5);
        assert!((homes - 450.0).abs() < 1e-6);
        assert_eq!(monthly_income_gain(5, 0, f64::NAN, 4.0, 0.5), 0.0);
        assert_eq!(monthly_income_gain(5, 0, -8.0, -4.0, 0.5), 0.0);
    }

    #[test]
    fn condition_warning_due_is_below_half_and_fail_open() {
        assert!(!condition_warning_due(1.0));
        assert!(!condition_warning_due(0.5));
        assert!(condition_warning_due(0.49));
        assert!(!condition_warning_due(f32::NAN));
        assert!(condition_warning_due(-1.0));
    }

    #[test]
    fn pristine_batch_plan_keeps_old_save_bytes_identical() {
        let placements = two_placements();
        let before_json = serde_json::to_string(&placements).expect("json");
        let mut treasury = Economy::new(2026);
        let balance_before = treasury.balance;
        // An old save has no condition fields at all; the plan treats the
        // completed records as pristine and leaves the bytes untouched.
        let plan = plan_repair_all(&placements, |_id| (true, None), 0.0);
        assert!(plan.items.is_empty());
        assert_eq!(plan.skipped_at_full_condition, 2);
        assert_eq!(
            serde_json::to_string(&placements).expect("json"),
            before_json
        );
        assert!(repair_all_with_treasury(
            &mut placements.clone(),
            &plan,
            |_id| (true, None),
            0.0,
            &mut treasury,
        )
        .is_err());
        assert_eq!(treasury.balance, balance_before);
        assert_eq!(
            serde_json::to_string(&placements).expect("json"),
            before_json
        );
        assert!(!before_json.contains("condition_at_s"));
    }

    #[test]
    fn store_batch_repair_invalidates_checksum_cache() {
        let mut store = PlacementStore::new(2026);
        let flat = |_x: i64, _z: i64| 32_u16;
        store.place(&request(100.0, 100.0), flat).expect("first");
        store.place(&request(120.0, 100.0), flat).expect("second");
        store.placements[0].condition = 0.25;
        store.placements[0].condition_at_s = Some(0.0);
        store.invalidate_checksum_cache();
        let before = store.checksum();
        assert_eq!(store.checksum_cache_stats().rebuilds, 1);
        let now = aged_ten_years();
        let plan = plan_repair_all(&store.placements, |_id| (true, Some(0.0)), now);
        let mut treasury = Economy::new(2026);
        let outcome = store
            .repair_all_with_treasury(&plan, |_id| (true, Some(0.0)), now, &mut treasury)
            .expect("batch repair");
        assert_eq!(outcome.repaired.len(), 2);
        assert!(!store.checksum_cache_stats().populated);
        assert_eq!(store.query_index().len(), 2);
        let after = store.checksum();
        assert_ne!(after, before);
        assert_eq!(after, store.clone().checksum());
        assert_eq!(store.checksum_cache_stats().rebuilds, 2);
    }
}
