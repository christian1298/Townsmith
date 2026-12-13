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

use crate::economy::DAY_SECONDS;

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

/// Clamp a condition into `0.0..=1.0`.
///
/// A non-finite value reads as [`FULL_CONDITION`]: a corrupt or hand-edited
/// record must not invent damage, the same fail-open rule
/// [`bulldoze_refund`](crate::construction::bulldoze_refund) applies to money.
#[must_use]
pub fn clamp_condition(condition: f32) -> f32 {
    if condition.is_nan() {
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
}
