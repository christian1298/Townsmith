//! Building material upgrades across the D-024 progression tiers.
//!
//! A completed placement starts at tier `0` (the as-built tier) and can be
//! upgraded to a higher material tier. The progression follows the readable
//! D-024 stages:
//!
//! | Tier | Material stage |
//! |---:|---|
//! | 0 | tent / shed (as built) |
//! | 1 | timber |
//! | 2 | stone |
//! | 3 | half-timber |
//! | 4 | brick |
//! | 5 | concrete |
//! | 6 | steel / glass |
//!
//! Planning is pure and funds-free: [`upgrade_plan`] never reads or mutates an
//! economy, a construction site, or a population store. It returns the cost and
//! duration for the caller to preview, charge, or schedule. Applying an upgrade
//! only changes the placement's `upgrade_tier`; the placement id, structural
//! condition and its timestamp anchor, footprint, capacities, and residents are
//! preserved.
//!
//! Construction sites are intentionally optional. The v0 core applies the tier
//! change to the completed placement record immediately and leaves any crew
//! scheduling, closure, or phased billing to the caller. [`UpgradePlan::days`]
//! is provided for a caller that chooses to model that work.
//!
//! # Save compatibility
//!
//! `Placement::upgrade_tier` defaults to `0` and is omitted while zero, so a
//! save written before upgrades existed loads as tier `0` and re-serializes
//! byte-identically.

use core_structure::StructuralSystem;
use serde::{Deserialize, Serialize};

use crate::construction::ConstructionStore;
use crate::placement::{Placement, PlacementStore};

/// Highest supported material upgrade tier.
///
/// Seven stages are indexed `0..=6`: tent/shed, timber, stone, half-timber,
/// brick, concrete, and steel/glass.
pub const MAX_UPGRADE_TIER: u8 = 6;

/// Human-readable material tier names indexed by tier id.
pub const MATERIAL_TIER_NAMES: [&str; 7] = [
    "tent/shed",
    "timber",
    "stone",
    "half-timber",
    "brick",
    "concrete",
    "steel/glass",
];

/// Upgrade price per square metre of footprint per tier step.
pub const UPGRADE_COST_PER_M2_PER_TIER: f64 = 25.0;

/// Fixed upgrade duration per tier step, in game days.
pub const UPGRADE_DAYS_PER_TIER: f64 = 1.0;

/// Additional upgrade duration per square metre per tier step, in game days.
pub const UPGRADE_DAYS_PER_M2_PER_TIER: f64 = 0.01;

/// One request to upgrade a completed placement to a higher material tier.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct UpgradeRequest {
    /// Placement to upgrade.
    pub placement_id: u64,
    /// Target material tier, `1..=MAX_UPGRADE_TIER`.
    pub target_tier: u8,
}

/// The result of planning one upgrade.
///
/// `reason` is empty when `ok` is `true` and contains the rejection message
/// otherwise. The plan is pure: no treasury is charged and no construction site
/// or placement is mutated.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct UpgradePlan {
    /// Whether the upgrade is valid and can be applied.
    pub ok: bool,
    /// Current material tier of the placement.
    pub from_tier: u8,
    /// Requested target material tier.
    pub to_tier: u8,
    /// Incremental upgrade cost; `0.0` when the plan is rejected.
    pub cost: f64,
    /// Estimated upgrade duration in game days; `0.0` when rejected.
    pub days: f64,
    /// Rejection message, or empty when the plan is valid.
    pub reason: String,
}

impl UpgradePlan {
    /// Whether the plan can be applied.
    #[must_use]
    pub const fn is_ok(&self) -> bool {
        self.ok
    }

    fn rejected(from_tier: u8, to_tier: u8, reason: impl Into<String>) -> Self {
        Self {
            ok: false,
            from_tier,
            to_tier,
            cost: 0.0,
            days: 0.0,
            reason: reason.into(),
        }
    }
}

/// Human-readable name for a material tier, or `None` outside `0..=6`.
#[must_use]
pub fn tier_name(tier: u8) -> Option<&'static str> {
    MATERIAL_TIER_NAMES.get(usize::from(tier)).copied()
}

/// Structural system whose D-024 limits a material tier unlocks.
///
/// The mapping follows the readable material ladder rather than a
/// per-blueprint override:
///
/// | Tier | Material stage | Structural system |
/// |---:|---|---|
/// | 0 | tent/shed | [`StructuralSystem::Tent`] |
/// | 1 | timber | [`StructuralSystem::TimberFrame`] |
/// | 2 | stone | [`StructuralSystem::LoadBearingStone`] |
/// | 3 | half-timber | [`StructuralSystem::HalfTimber`] |
/// | 4 | brick | [`StructuralSystem::LoadBearingBrick`] |
/// | 5 | concrete | [`StructuralSystem::ReinforcedConcrete`] |
/// | 6 | steel/glass | [`StructuralSystem::SteelFrame`] |
///
/// Tier `0` is the temporary as-built stage, so it carries the tent limits
/// even when the record was placed as a shed. `None` is returned outside
/// `0..=MAX_UPGRADE_TIER`.
#[must_use]
pub fn tier_system(tier: u8) -> Option<StructuralSystem> {
    match tier {
        0 => Some(StructuralSystem::Tent),
        1 => Some(StructuralSystem::TimberFrame),
        2 => Some(StructuralSystem::LoadBearingStone),
        3 => Some(StructuralSystem::HalfTimber),
        4 => Some(StructuralSystem::LoadBearingBrick),
        5 => Some(StructuralSystem::ReinforcedConcrete),
        6 => Some(StructuralSystem::SteelFrame),
        _ => None,
    }
}

/// Predicted maximum above-ground story count at a material tier.
///
/// Pure and funds-free, like [`upgrade_plan`]. `None` outside
/// `0..=MAX_UPGRADE_TIER`.
#[must_use]
pub fn tier_max_stories(tier: u8) -> Option<u16> {
    tier_system(tier).map(StructuralSystem::max_stories)
}

/// Predicted maximum above-ground height in metres at a material tier.
///
/// Pure and funds-free, like [`upgrade_plan`]. `None` outside
/// `0..=MAX_UPGRADE_TIER`.
#[must_use]
pub fn tier_max_height_m(tier: u8) -> Option<f32> {
    tier_system(tier).map(StructuralSystem::max_height_m)
}

/// Incremental upgrade price for moving from `from_tier` to `to_tier`.
///
/// The price is linear in footprint area and in the tier delta:
/// `UPGRADE_COST_PER_M2_PER_TIER * area_m2 * (to_tier - from_tier)`. A same or
/// lower target, an out-of-range tier, or a non-finite/non-positive area costs
/// `0.0` because no valid upgrade exists.
#[must_use]
pub fn upgrade_cost(from_tier: u8, to_tier: u8, area_m2: f64) -> f64 {
    if from_tier > MAX_UPGRADE_TIER || to_tier > MAX_UPGRADE_TIER || to_tier <= from_tier {
        return 0.0;
    }
    if !area_m2.is_finite() || area_m2 <= 0.0 {
        return 0.0;
    }
    let delta = f64::from(to_tier - from_tier);
    UPGRADE_COST_PER_M2_PER_TIER * area_m2 * delta
}

/// Estimated upgrade duration in game days.
///
/// Scales linearly with the tier delta and grows with footprint area. Invalid
/// targets return `0.0`, matching [`upgrade_cost`].
#[must_use]
pub fn upgrade_days(from_tier: u8, to_tier: u8, area_m2: f64) -> f64 {
    if from_tier > MAX_UPGRADE_TIER || to_tier > MAX_UPGRADE_TIER || to_tier <= from_tier {
        return 0.0;
    }
    if !area_m2.is_finite() || area_m2 <= 0.0 {
        return 0.0;
    }
    let delta = f64::from(to_tier - from_tier);
    delta * (UPGRADE_DAYS_PER_TIER + area_m2 * UPGRADE_DAYS_PER_M2_PER_TIER)
}

/// A source that can resolve the placement being upgraded.
///
/// Implemented for a single [`Placement`] and for a [`PlacementStore`] so the
/// same pure planner serves both a held record and a save store lookup.
pub trait UpgradeSource {
    /// Resolve the placement for `placement_id`, if the target names one.
    fn resolve_upgrade(&self, placement_id: Option<u64>) -> Option<&Placement>;
}

impl UpgradeSource for Placement {
    fn resolve_upgrade(&self, placement_id: Option<u64>) -> Option<&Placement> {
        match placement_id {
            Some(id) if id != self.id => None,
            _ => Some(self),
        }
    }
}

impl UpgradeSource for PlacementStore {
    fn resolve_upgrade(&self, placement_id: Option<u64>) -> Option<&Placement> {
        let id = placement_id?;
        self.placements.iter().find(|placement| placement.id == id)
    }
}

/// A target tier or a full [`UpgradeRequest`].
pub trait UpgradeTarget {
    /// Requested target tier.
    fn target_tier(&self) -> u8;
    /// Optional placement id when the target carries one.
    fn placement_id(&self) -> Option<u64> {
        None
    }
}

impl UpgradeTarget for u8 {
    fn target_tier(&self) -> u8 {
        *self
    }
}

impl UpgradeTarget for &u8 {
    fn target_tier(&self) -> u8 {
        **self
    }
}

impl UpgradeTarget for UpgradeRequest {
    fn target_tier(&self) -> u8 {
        self.target_tier
    }

    fn placement_id(&self) -> Option<u64> {
        Some(self.placement_id)
    }
}

impl UpgradeTarget for &UpgradeRequest {
    fn target_tier(&self) -> u8 {
        self.target_tier
    }

    fn placement_id(&self) -> Option<u64> {
        Some(self.placement_id)
    }
}

/// Plan a material upgrade for a completed placement.
///
/// `source` can be a [`Placement`] record or a [`PlacementStore`]; `target`
/// can be a target tier or an [`UpgradeRequest`]. A store source requires the
/// request's `placement_id` so unknown ids reject instead of guessing.
///
/// The plan is validated in this order:
///
/// 1. the placement resolves (an unknown id rejects);
/// 2. the stored tier is within `0..=MAX_UPGRADE_TIER`;
/// 3. the target is strictly higher than the stored tier;
/// 4. the target is at most [`MAX_UPGRADE_TIER`];
/// 5. the footprint area is finite and positive.
///
/// "Completed" is the caller's contract for a bare [`Placement`]: the record
/// has no construction status of its own. Use
/// [`PlacementStore::upgrade_plan_with`] or
/// [`PlacementStore::upgrade_plan_in`] when a construction site may still be in
/// progress. This function is pure and never touches funds, construction, or
/// population.
#[must_use]
pub fn upgrade_plan<S, T>(source: &S, target: T) -> UpgradePlan
where
    S: UpgradeSource + ?Sized,
    T: UpgradeTarget,
{
    let to_tier = target.target_tier();
    let placement = match source.resolve_upgrade(target.placement_id()) {
        Some(placement) => placement,
        None => {
            return UpgradePlan::rejected(
                0,
                to_tier,
                match target.placement_id() {
                    Some(id) => format!("unknown placement id {id}"),
                    None => "missing placement id".to_string(),
                },
            );
        }
    };
    let from_tier = placement.upgrade_tier;
    if from_tier > MAX_UPGRADE_TIER {
        return UpgradePlan::rejected(
            from_tier,
            to_tier,
            format!("placement has invalid upgrade tier {from_tier}"),
        );
    }
    if to_tier <= from_tier {
        return UpgradePlan::rejected(
            from_tier,
            to_tier,
            "target tier must be higher than the current tier",
        );
    }
    if to_tier > MAX_UPGRADE_TIER {
        return UpgradePlan::rejected(
            from_tier,
            to_tier,
            format!("target tier {to_tier} exceeds maximum tier {MAX_UPGRADE_TIER}"),
        );
    }
    let area = f64::from(placement.footprint_m[0]) * f64::from(placement.footprint_m[1]);
    if !area.is_finite() || area <= 0.0 {
        return UpgradePlan::rejected(
            from_tier,
            to_tier,
            "placement has an invalid footprint area",
        );
    }
    UpgradePlan {
        ok: true,
        from_tier,
        to_tier,
        cost: upgrade_cost(from_tier, to_tier, area),
        days: upgrade_days(from_tier, to_tier, area),
        reason: String::new(),
    }
}

/// Something that can be applied as an upgrade: a plan, a target tier, or an
/// upgrade request.
pub trait UpgradeApply {
    /// Resolve the plan for `placement`.
    fn resolve_apply(&self, placement: &Placement) -> UpgradePlan;
}

impl UpgradeApply for UpgradePlan {
    fn resolve_apply(&self, _placement: &Placement) -> UpgradePlan {
        self.clone()
    }
}

impl UpgradeApply for &UpgradePlan {
    fn resolve_apply(&self, _placement: &Placement) -> UpgradePlan {
        (*self).clone()
    }
}

impl UpgradeApply for u8 {
    fn resolve_apply(&self, placement: &Placement) -> UpgradePlan {
        upgrade_plan(placement, *self)
    }
}

impl UpgradeApply for &u8 {
    fn resolve_apply(&self, placement: &Placement) -> UpgradePlan {
        upgrade_plan(placement, **self)
    }
}

impl UpgradeApply for UpgradeRequest {
    fn resolve_apply(&self, placement: &Placement) -> UpgradePlan {
        upgrade_plan(placement, self)
    }
}

impl UpgradeApply for &UpgradeRequest {
    fn resolve_apply(&self, placement: &Placement) -> UpgradePlan {
        upgrade_plan(placement, *self)
    }
}

/// Apply an upgrade to one placement record.
///
/// Accepts either a precomputed [`UpgradePlan`] or a target tier/request, which
/// is planned first. Only `upgrade_tier` changes; the id, blueprint fields,
/// condition and its anchor, capacities, and all other metadata are preserved.
/// Returns `true` only when the plan is valid and the tier actually increased.
///
/// The full [`UpgradePlan`] (including the cost, days, or rejection reason) is
/// available with [`upgrade_placement`] or [`upgrade_plan`].
pub fn apply_upgrade<A: UpgradeApply>(placement: &mut Placement, upgrade: A) -> bool {
    let plan = upgrade.resolve_apply(placement);
    if !plan.ok || plan.from_tier != placement.upgrade_tier || plan.to_tier <= plan.from_tier {
        return false;
    }
    placement.upgrade_tier = plan.to_tier;
    true
}

/// Plan and, when valid, apply an upgrade to one placement record.
///
/// This is the plan-returning form of [`apply_upgrade`]. A rejected plan
/// leaves the placement untouched.
pub fn upgrade_placement<T: UpgradeTarget>(placement: &mut Placement, target: T) -> UpgradePlan {
    let plan = upgrade_plan(placement, target);
    if plan.ok {
        placement.upgrade_tier = plan.to_tier;
    }
    plan
}

impl Placement {
    /// Apply an upgrade to this placement; see [`apply_upgrade`].
    pub fn apply_upgrade<A: UpgradeApply>(&mut self, upgrade: A) -> bool {
        apply_upgrade(self, upgrade)
    }
}

impl PlacementStore {
    /// Plan an upgrade for one stored placement.
    ///
    /// The placement is looked up by the request's id. Unknown ids reject.
    /// This assumes the stored records are completed buildings; use
    /// [`Self::upgrade_plan_with`] or [`Self::upgrade_plan_in`] to require a
    /// completed construction site.
    #[must_use]
    pub fn upgrade_plan<T: UpgradeTarget>(&self, target: T) -> UpgradePlan {
        upgrade_plan(self, target)
    }

    /// Plan an upgrade, requiring `is_completed(id)` to accept the placement.
    ///
    /// A placement whose construction site is still in progress rejects with
    /// "placement is not complete".
    #[must_use]
    pub fn upgrade_plan_with<F, T>(&self, target: T, is_completed: F) -> UpgradePlan
    where
        F: Fn(u64) -> bool,
        T: UpgradeTarget,
    {
        let to_tier = target.target_tier();
        let placement_id = target.placement_id();
        let placement = match self.resolve_upgrade(placement_id) {
            Some(placement) => placement,
            None => {
                return UpgradePlan::rejected(
                    0,
                    to_tier,
                    match placement_id {
                        Some(id) => format!("unknown placement id {id}"),
                        None => "missing placement id".to_string(),
                    },
                );
            }
        };
        if !is_completed(placement.id) {
            return UpgradePlan::rejected(
                placement.upgrade_tier,
                to_tier,
                "placement is not complete",
            );
        }
        upgrade_plan(placement, to_tier)
    }

    /// Plan an upgrade only when the construction site is complete.
    ///
    /// A missing site or a site still under construction rejects with
    /// "placement is not complete", even if the site carries a stale completion
    /// timestamp. A legacy placement with no site is not assumed complete.
    #[must_use]
    pub fn upgrade_plan_in<T: UpgradeTarget>(
        &self,
        target: T,
        construction: &ConstructionStore,
    ) -> UpgradePlan {
        let placement_id = target.placement_id();
        let to_tier = target.target_tier();
        if let Some(placement) = self.resolve_upgrade(placement_id) {
            if !construction
                .site(placement.id)
                .is_some_and(|site| site.is_complete())
            {
                return UpgradePlan::rejected(
                    placement.upgrade_tier,
                    to_tier,
                    "placement is not complete",
                );
            }
        }
        self.upgrade_plan_with(target, |_| true)
    }

    /// Plan and apply an upgrade to a stored placement.
    ///
    /// Works with an [`UpgradeRequest`] or a target tier plus placement id.
    /// The returned plan is rejected for an unknown id or invalid tier, leaving
    /// the store untouched. On success only `upgrade_tier` changes; no
    /// construction site, economy balance, or population record is touched.
    pub fn apply_upgrade<T: UpgradeTarget + Clone>(&mut self, target: T) -> UpgradePlan {
        let plan = upgrade_plan(self, target.clone());
        if !plan.ok {
            return plan;
        }
        let Some(placement_id) = target.placement_id() else {
            return UpgradePlan::rejected(plan.from_tier, plan.to_tier, "missing placement id");
        };
        let Some(placement) = self
            .placements
            .iter_mut()
            .find(|placement| placement.id == placement_id)
        else {
            return UpgradePlan::rejected(
                plan.from_tier,
                plan.to_tier,
                format!("unknown placement id {placement_id}"),
            );
        };
        placement.upgrade_tier = plan.to_tier;
        self.invalidate_checksum_cache();
        plan
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::construction::ConstructionPhase;
    use crate::placement::{PlacementPlan, PlacementRequest};

    fn request(x: f32, z: f32) -> PlacementRequest {
        PlacementRequest {
            blueprint_id: "local:house".to_string(),
            blueprint_hash: "blake3:test".to_string(),
            blueprint_path: "/tmp/house.tsbp".to_string(),
            name: "House".to_string(),
            bounds_m: [8.0, 6.0, 6.0],
            center_x: x,
            center_z: z,
            rotation_deg: 0,
            material_cost: 100.0,
            resident_capacity: 3,
            job_slots: 0,
            solid_voxels: 100,
            structure: None,
        }
    }

    fn placement(id: u64) -> Placement {
        Placement::from_request(
            id,
            &request(128.0, 128.0),
            PlacementPlan {
                center: [128.0, 32.0, 128.0],
                rotation_deg: 0,
                footprint_m: [8.0, 6.0],
                foundation_m: 0.0,
            },
        )
    }

    fn flat(_x: i64, _z: i64) -> u16 {
        32
    }

    #[test]
    fn higher_tier_plans_are_valid_and_priced_by_area_and_delta() {
        let record = placement(1);
        let plan = upgrade_plan(&record, 2);
        assert!(plan.ok);
        assert!(plan.reason.is_empty());
        assert_eq!(plan.from_tier, 0);
        assert_eq!(plan.to_tier, 2);
        assert_eq!(plan.cost, upgrade_cost(0, 2, 48.0));
        assert!(plan.cost > 0.0);
        assert!(plan.days > 0.0);
    }

    #[test]
    fn same_and_lower_tiers_are_refused() {
        let mut record = placement(1);
        record.upgrade_tier = 3;
        for target in [3, 2, 0] {
            let plan = upgrade_plan(&record, target);
            assert!(!plan.ok, "target {target} should be refused");
            assert_eq!(plan.from_tier, 3);
            assert_eq!(plan.to_tier, target);
            assert_eq!(plan.cost, 0.0);
            assert_eq!(plan.days, 0.0);
            assert!(plan.reason.contains("higher"));
        }
        assert!(!record.apply_upgrade(3));
        assert_eq!(record.upgrade_tier, 3);
    }

    #[test]
    fn unknown_ids_are_refused_by_the_store() {
        let mut store = PlacementStore::new(2026);
        store.place(&request(128.0, 128.0), flat).expect("place");
        let plan = store.apply_upgrade(UpgradeRequest {
            placement_id: 99,
            target_tier: 1,
        });
        assert!(!plan.ok);
        assert_eq!(plan.from_tier, 0);
        assert_eq!(plan.to_tier, 1);
        assert_eq!(plan.cost, 0.0);
        assert!(plan.reason.contains("unknown placement"));
        assert_eq!(store.placements[0].upgrade_tier, 0);

        // A mismatched request against a bare placement is also unknown.
        let plan = upgrade_plan(
            &store.placements[0],
            UpgradeRequest {
                placement_id: 42,
                target_tier: 1,
            },
        );
        assert!(!plan.ok);
        assert!(plan.reason.contains("unknown placement"));
    }

    #[test]
    fn cost_is_monotonic_in_area_and_tier_delta() {
        let base = upgrade_cost(0, 1, 10.0);
        assert!(upgrade_cost(0, 1, 20.0) > base);
        assert!((upgrade_cost(0, 1, 20.0) - base * 2.0).abs() < 1e-9);
        assert!(upgrade_cost(0, 2, 10.0) > base);
        assert!((upgrade_cost(0, 2, 10.0) - base * 2.0).abs() < 1e-9);
        assert!(upgrade_cost(0, 3, 10.0) > upgrade_cost(0, 2, 10.0));
        assert_eq!(upgrade_cost(2, 2, 10.0), 0.0);
        assert_eq!(upgrade_cost(2, 1, 10.0), 0.0);
        assert_eq!(upgrade_cost(0, MAX_UPGRADE_TIER + 1, 10.0), 0.0);
        assert_eq!(upgrade_cost(0, 1, -10.0), 0.0);
        assert_eq!(upgrade_cost(0, 1, f64::NAN), 0.0);
    }

    #[test]
    fn maximum_tier_is_the_limit() {
        let mut record = placement(1);
        let last = upgrade_plan(&record, MAX_UPGRADE_TIER);
        assert!(last.ok);
        assert_eq!(last.to_tier, MAX_UPGRADE_TIER);

        record.upgrade_tier = MAX_UPGRADE_TIER;
        let over = upgrade_plan(&record, MAX_UPGRADE_TIER + 1);
        assert!(!over.ok);
        assert!(over.reason.contains("maximum"));
        let none = upgrade_plan(&record, MAX_UPGRADE_TIER);
        assert!(!none.ok);
        assert!(none.reason.contains("higher"));
    }

    #[test]
    fn apply_preserves_id_condition_age_and_residents() {
        let mut record = placement(7);
        record.condition = 0.62;
        record.condition_at_s = Some(4_000.0);
        record.resident_capacity = 5;
        record.material_cost = 100.0;
        let before = record.clone();

        assert!(record.apply_upgrade(2));
        assert_eq!(record.upgrade_tier, 2);
        assert_eq!(record.id, before.id);
        assert_eq!(record.condition, before.condition);
        assert_eq!(record.condition_at_s, before.condition_at_s);
        assert_eq!(record.resident_capacity, before.resident_capacity);
        assert_eq!(record.material_cost, before.material_cost);
        assert_eq!(record.center, before.center);
        assert_eq!(record.blueprint_hash, before.blueprint_hash);
        assert_eq!(record.blueprint_path, before.blueprint_path);
    }

    #[test]
    fn store_apply_plans_and_applies_once() {
        let mut store = PlacementStore::new(2026);
        store.place(&request(128.0, 128.0), flat).expect("place");
        store.placements[0].condition = 0.5;
        store.placements[0].condition_at_s = Some(120.0);
        let resident_capacity = store.placements[0].resident_capacity;

        let upgrade = UpgradeRequest {
            placement_id: 1,
            target_tier: 4,
        };
        let plan = store.apply_upgrade(upgrade);
        assert!(plan.ok);
        assert_eq!(plan.from_tier, 0);
        assert_eq!(plan.to_tier, 4);
        assert_eq!(store.placements[0].upgrade_tier, 4);
        assert_eq!(store.placements[0].condition, 0.5);
        assert_eq!(store.placements[0].condition_at_s, Some(120.0));
        assert_eq!(store.placements[0].resident_capacity, resident_capacity);

        // Repeating the same request now loses its recorded delta and is free.
        let repeat = store.apply_upgrade(upgrade);
        assert!(!repeat.ok);
        assert_eq!(repeat.cost, 0.0);
        assert_eq!(store.placements[0].upgrade_tier, 4);
    }

    #[test]
    fn store_plans_reject_incomplete_construction_sites() {
        let mut store = PlacementStore::new(2026);
        store.place(&request(128.0, 128.0), flat).expect("place");
        let mut construction = ConstructionStore::new(2, 1000);
        construction.add_site(1, 100).expect("site");
        let request = UpgradeRequest {
            placement_id: 1,
            target_tier: 1,
        };

        let plan = store.upgrade_plan_in(request, &construction);
        assert!(!plan.ok);
        assert_eq!(plan.reason, "placement is not complete");

        construction.sites.get_mut(&1).expect("site").phase = ConstructionPhase::Complete;
        let plan = store.upgrade_plan_in(request, &construction);
        assert!(plan.ok);

        // The closure form agrees with the construction-store form.
        let plan = store.upgrade_plan_with(request, |id| id == 1);
        assert!(plan.ok);
    }

    #[test]
    fn upgrade_plan_in_ignores_completion_stamp_on_incomplete_site() {
        let mut store = PlacementStore::new(2026);
        store.place(&request(128.0, 128.0), flat).expect("place");
        let mut construction = ConstructionStore::new(2, 1000);
        construction.add_site(1, 100).expect("site");
        {
            let site = construction.site_mut(1).expect("site");
            site.phase = ConstructionPhase::Foundation;
            site.phase_progress = 0.5;
            site.completed_at_s = Some(0.0);
        }

        let request = UpgradeRequest {
            placement_id: 1,
            target_tier: 1,
        };
        let plan = store.upgrade_plan_in(request, &construction);
        assert!(!plan.ok);
        assert_eq!(plan.reason, "placement is not complete");

        let site = construction.site_mut(1).expect("site");
        site.phase = ConstructionPhase::Complete;
        site.phase_progress = 1.0;
        let plan = store.upgrade_plan_in(request, &construction);
        assert!(plan.ok, "{}", plan.reason);
    }

    #[test]
    fn upgraded_store_round_trips_and_skips_zero_tier() {
        let mut store = PlacementStore::new(2026);
        store.place(&request(128.0, 128.0), flat).expect("place");
        store.place(&request(140.0, 128.0), flat).expect("place");

        // Untouched placements omit the field and serialize as before.
        let untouched = store.to_json_pretty().expect("json");
        assert!(!untouched.contains("upgrade_tier"));

        let plan = store.apply_upgrade(UpgradeRequest {
            placement_id: 1,
            target_tier: 3,
        });
        assert!(plan.ok);
        let json = store.to_json_pretty().expect("json");
        assert!(json.contains("\"upgrade_tier\": 3"));
        let loaded = PlacementStore::from_json(&json).expect("load");
        assert_eq!(loaded, store);
        assert_eq!(loaded.placements[0].upgrade_tier, 3);
        assert_eq!(loaded.placements[1].upgrade_tier, 0);
        assert_eq!(loaded.checksum(), store.checksum());
    }

    #[test]
    fn legacy_records_without_tier_load_at_zero_and_keep_bytes() {
        let mut store = PlacementStore::new(2026);
        store.place(&request(128.0, 128.0), flat).expect("place");
        let json = store.to_json_pretty().expect("json");
        let mut value: serde_json::Value = serde_json::from_str(&json).expect("value");
        if let Some(placements) = value
            .get_mut("placements")
            .and_then(serde_json::Value::as_array_mut)
        {
            for placement in placements {
                if let Some(object) = placement.as_object_mut() {
                    object.remove("upgrade_tier");
                }
            }
        }
        let legacy = serde_json::to_string(&value).expect("legacy json");
        let loaded = PlacementStore::from_json(&legacy).expect("load legacy");
        assert_eq!(loaded.placements[0].upgrade_tier, 0);
        assert_eq!(loaded.to_json_pretty().expect("json"), json);
    }

    #[test]
    fn loaded_records_reject_an_out_of_range_tier() {
        let mut store = PlacementStore::new(2026);
        store.place(&request(128.0, 128.0), flat).expect("place");
        store.placements[0].upgrade_tier = MAX_UPGRADE_TIER + 1;
        let error = PlacementStore::from_json(&store.to_json_pretty().expect("json"))
            .expect_err("invalid tier");
        assert_eq!(error.code(), "invalid_record");

        let mut record = placement(1);
        record.upgrade_tier = MAX_UPGRADE_TIER + 1;
        let plan = upgrade_plan(&record, MAX_UPGRADE_TIER);
        assert!(!plan.ok);
        assert!(plan.reason.contains("invalid upgrade tier"));
    }

    #[test]
    fn tier_names_cover_every_supported_tier() {
        for tier in 0..=MAX_UPGRADE_TIER {
            assert!(tier_name(tier).is_some());
        }
        assert_eq!(tier_name(0), Some("tent/shed"));
        assert_eq!(tier_name(MAX_UPGRADE_TIER), Some("steel/glass"));
        assert_eq!(tier_name(MAX_UPGRADE_TIER + 1), None);
    }

    #[test]
    fn tiers_map_to_readable_structure_limits() {
        // Every supported tier resolves and the limits never shrink upward.
        let mut previous_stories = 0;
        let mut previous_height = 0.0;
        for tier in 0..=MAX_UPGRADE_TIER {
            let system = tier_system(tier).expect("system");
            let stories = tier_max_stories(tier).expect("stories");
            let height = tier_max_height_m(tier).expect("height");
            assert_eq!(stories, system.max_stories());
            assert_eq!(height, system.max_height_m());
            assert!(stories >= previous_stories, "tier {tier} stories shrink");
            assert!(height >= previous_height, "tier {tier} height shrinks");
            previous_stories = stories;
            previous_height = height;
        }
        assert_eq!(tier_system(0), Some(StructuralSystem::Tent));
        assert_eq!(tier_system(1), Some(StructuralSystem::TimberFrame));
        assert_eq!(tier_system(2), Some(StructuralSystem::LoadBearingStone));
        assert_eq!(tier_system(6), Some(StructuralSystem::SteelFrame));

        // A tier step is a readable, non-zero gain; the top tier has no next.
        let stone_to_brick = (
            tier_max_stories(2).expect("stone"),
            tier_max_stories(4).expect("brick"),
        );
        assert!(stone_to_brick.1 > stone_to_brick.0);
        assert!(tier_max_height_m(4).expect("brick") > tier_max_height_m(2).expect("stone"));
        assert_eq!(MAX_UPGRADE_TIER, 6);

        assert_eq!(tier_system(MAX_UPGRADE_TIER + 1), None);
        assert_eq!(tier_max_stories(MAX_UPGRADE_TIER + 1), None);
        assert_eq!(tier_max_height_m(MAX_UPGRADE_TIER + 1), None);
    }

    #[test]
    fn store_apply_upgrade_invalidates_checksum_cache() {
        let mut store = PlacementStore::new(2026);
        store.place(&request(128.0, 128.0), flat).expect("place");
        let before = store.checksum();
        assert_eq!(store.checksum_cache_stats().rebuilds, 1);
        let plan = store.apply_upgrade(UpgradeRequest {
            placement_id: 1,
            target_tier: 2,
        });
        assert!(plan.ok);
        assert!(!store.checksum_cache_stats().populated);
        let after = store.checksum();
        assert_ne!(after, before);
        assert_eq!(after, store.clone().checksum());
        assert_eq!(store.checksum_cache_stats().rebuilds, 2);
    }
}
