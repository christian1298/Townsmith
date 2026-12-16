//! Deterministic, read-only growth readiness for painted zone cells.
//!
//! This module is the evaluation foundation for painted-zone growth. It does
//! not spawn buildings, mutate a [`ZoneStore`](crate::zone::ZoneStore), run a
//! simulation tick, or write a save field. Given a bounded snapshot of painted
//! cells, road geometry, housing/jobs demand, and operational utility/civic
//! site coverage, [`evaluate_zone_growth`] classifies each residential,
//! commercial, and industrial cell (park cells are excluded) with a stable
//! blocker reason and a `0..=1` readiness score.
//!
//! Reasons are checked in a fixed priority order:
//! `no_road` → `no_demand` → `no_water` → `no_power` → `ready`. Service sites
//! (schools, clinics, fire, police) are optional: they only raise the score,
//! they never block growth.
//!
//! Every input is capped so one dashboard refresh stays bounded:
//! [`MAX_ZONE_GROWTH_CELLS`] evaluated cells (in `(x, z)` order),
//! [`MAX_ZONE_GROWTH_ROADS`] road segments, and [`MAX_ZONE_GROWTH_SITES`] sites
//! per layer. There is no RNG, clock, or I/O.

use crate::construction::first_construction_payment;
use crate::library::{starter, StarterCategory};
use crate::placement::footprint_for;
use crate::progression::Age;
use crate::road::RoadSegment;
use crate::zone::{cell_center_world, ZoneCell, ZoneKind, ZONE_CELL_M};

/// Maximum painted cells evaluated and listed in one readiness report.
pub const MAX_ZONE_GROWTH_CELLS: usize = 2_048;

/// Maximum road segments inspected in one readiness evaluation.
pub const MAX_ZONE_GROWTH_ROADS: usize = 2_048;

/// Maximum sites inspected per utility or civic service layer.
pub const MAX_ZONE_GROWTH_SITES: usize = 1_024;

/// Maximum distance from a zone cell edge to a road corridor for frontage.
///
/// Matches the existing lot road gap so painting and lot validation share the
/// same frontage intuition.
pub const ZONE_GROWTH_ROAD_GAP_M: i32 = crate::lot::LOT_ROAD_GAP_M;

const SCORE_ROAD: f32 = 0.40;
const SCORE_DEMAND: f32 = 0.30;
const SCORE_WATER: f32 = 0.15;
const SCORE_POWER: f32 = 0.10;
const SCORE_SERVICE: f32 = 0.05;

/// Housing and jobs gaps derived from the city summary.
///
/// Both values saturate at zero; a zero gap means that side has no demand.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct ZoneGrowthDemand {
    /// Missing housing (population above housing capacity).
    pub housing_gap: u64,
    /// Missing job slots (workers above job capacity).
    pub jobs_gap: u64,
}

/// One road segment used for zone-cell frontage and distance.
///
/// Mirrors the axis-aligned geometry of [`RoadSegment`] without carrying save
/// identity or surface tier into the pure readiness model.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ZoneGrowthRoad {
    /// Start centreline cell `[x, z]`.
    pub start: [i32; 2],
    /// End centreline cell `[x, z]`.
    pub end: [i32; 2],
    /// Road width in metres.
    pub width_m: u8,
}

impl From<&RoadSegment> for ZoneGrowthRoad {
    fn from(road: &RoadSegment) -> Self {
        Self {
            start: road.start,
            end: road.end,
            width_m: road.width_m,
        }
    }
}

/// One operational coverage site on the world XZ plane.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ZoneGrowthSite {
    /// Site centre `[x, z]` in metres.
    pub center: [f32; 2],
    /// Inclusive service radius in metres.
    pub radius_m: f32,
}

/// Stable player-facing reason code for one evaluated zone cell.
///
/// Declared in blocker priority order; [`Self::priority`] exposes the numeric
/// order explicitly.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum ZoneGrowthReason {
    /// No road corridor within [`ZONE_GROWTH_ROAD_GAP_M`] of the cell edge.
    NoRoad,
    /// The cell kind has no housing/jobs demand gap.
    NoDemand,
    /// No operational water site covers the cell centre.
    NoWater,
    /// No operational power site covers the cell centre.
    NoPower,
    /// Every blocker is clear.
    Ready,
}

impl ZoneGrowthReason {
    /// Every reason in priority order.
    pub const ALL: [Self; 5] = [
        Self::NoRoad,
        Self::NoDemand,
        Self::NoWater,
        Self::NoPower,
        Self::Ready,
    ];

    /// Stable lowercase code used by the bridge, the panel, and tests.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::NoRoad => "no_road",
            Self::NoDemand => "no_demand",
            Self::NoWater => "no_water",
            Self::NoPower => "no_power",
            Self::Ready => "ready",
        }
    }

    /// Priority order, lower is checked first.
    #[must_use]
    pub const fn priority(self) -> u8 {
        match self {
            Self::NoRoad => 0,
            Self::NoDemand => 1,
            Self::NoWater => 2,
            Self::NoPower => 3,
            Self::Ready => 4,
        }
    }
}

/// Counts of evaluated cells by reason.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct ZoneGrowthCounts {
    /// Blocked by missing road frontage.
    pub no_road: u64,
    /// Blocked by missing housing/jobs demand.
    pub no_demand: u64,
    /// Blocked by missing water coverage.
    pub no_water: u64,
    /// Blocked by missing power coverage.
    pub no_power: u64,
    /// Ready to grow.
    pub ready: u64,
}

impl ZoneGrowthCounts {
    /// Record one reason.
    pub fn increment(&mut self, reason: ZoneGrowthReason) {
        match reason {
            ZoneGrowthReason::NoRoad => self.no_road += 1,
            ZoneGrowthReason::NoDemand => self.no_demand += 1,
            ZoneGrowthReason::NoWater => self.no_water += 1,
            ZoneGrowthReason::NoPower => self.no_power += 1,
            ZoneGrowthReason::Ready => self.ready += 1,
        }
    }

    /// Count for one reason.
    #[must_use]
    pub const fn get(self, reason: ZoneGrowthReason) -> u64 {
        match reason {
            ZoneGrowthReason::NoRoad => self.no_road,
            ZoneGrowthReason::NoDemand => self.no_demand,
            ZoneGrowthReason::NoWater => self.no_water,
            ZoneGrowthReason::NoPower => self.no_power,
            ZoneGrowthReason::Ready => self.ready,
        }
    }

    /// Sum of all blocked reasons.
    #[must_use]
    pub const fn blocked(self) -> u64 {
        self.no_road + self.no_demand + self.no_water + self.no_power
    }
}

/// Growth readiness for one painted non-park cell.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ZoneGrowthCell {
    /// Snapped zone cell X coordinate.
    pub x: i32,
    /// Snapped zone cell Z coordinate.
    pub z: i32,
    /// Painted kind (never [`ZoneKind::Park`]).
    pub kind: ZoneKind,
    /// Whether every blocker is clear.
    pub ready: bool,
    /// Stable reason code, priority first.
    pub reason: ZoneGrowthReason,
    /// Nearest road-corridor edge distance in metres, or `None` with no roads.
    pub road_distance_m: Option<f32>,
    /// Whether the cell has road frontage.
    pub road_access: bool,
    /// Whether the kind has a positive demand gap.
    pub demand_ok: bool,
    /// Whether an operational water site covers the cell centre.
    pub water: bool,
    /// Whether an operational power site covers the cell centre.
    pub power: bool,
    /// Whether any operational civic service site covers the cell centre.
    pub service: bool,
    /// Bounded readiness score `0.0..=1.0`.
    pub score: f32,
}

/// Bounded input snapshot for one readiness evaluation.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct ZoneGrowthInput {
    /// Painted zone cells; park cells are ignored.
    pub cells: Vec<ZoneCell>,
    /// Road segments used for frontage and distance.
    pub roads: Vec<ZoneGrowthRoad>,
    /// Housing and jobs demand gaps.
    pub demand: ZoneGrowthDemand,
    /// Operational water sites.
    pub water_sites: Vec<ZoneGrowthSite>,
    /// Operational power sites.
    pub power_sites: Vec<ZoneGrowthSite>,
    /// Operational civic service sites.
    pub service_sites: Vec<ZoneGrowthSite>,
}

/// Deterministic readiness result for one bounded input snapshot.
#[derive(Debug, Clone, PartialEq)]
pub struct ZoneGrowthReport {
    /// Evaluated non-park cells (bounded by [`MAX_ZONE_GROWTH_CELLS`]).
    pub total: u64,
    /// Cells whose reason is `ready`.
    pub ready: u64,
    /// Cells with any blocker.
    pub blocked: u64,
    /// Per-reason totals.
    pub reasons: ZoneGrowthCounts,
    /// Evaluated cells in ascending `(x, z)` order.
    pub cells: Vec<ZoneGrowthCell>,
    /// Whether more non-park painted cells existed beyond the cap.
    pub truncated: bool,
}

/// Evaluate every painted non-park cell in `input` into a deterministic
/// readiness report.
///
/// Candidates are sorted by `(x, z, kind)` and capped at
/// [`MAX_ZONE_GROWTH_CELLS`]; `truncated` reports whether extra candidates were
/// dropped. Road and site lists are capped in input order (callers should pass
/// deterministic/id-ordered slices). The function is pure: no RNG, clock, I/O,
/// or mutation of any store.
#[must_use]
pub fn evaluate_zone_growth(input: &ZoneGrowthInput) -> ZoneGrowthReport {
    let mut candidates: Vec<ZoneCell> = input
        .cells
        .iter()
        .copied()
        .filter(|cell| cell.kind != ZoneKind::Park)
        .collect();
    candidates.sort_by(|left, right| {
        (left.x, left.z, left.kind.as_str()).cmp(&(right.x, right.z, right.kind.as_str()))
    });
    let truncated = candidates.len() > MAX_ZONE_GROWTH_CELLS;
    candidates.truncate(MAX_ZONE_GROWTH_CELLS);

    let roads = &input.roads[..input.roads.len().min(MAX_ZONE_GROWTH_ROADS)];
    let water_sites = &input.water_sites[..input.water_sites.len().min(MAX_ZONE_GROWTH_SITES)];
    let power_sites = &input.power_sites[..input.power_sites.len().min(MAX_ZONE_GROWTH_SITES)];
    let service_sites =
        &input.service_sites[..input.service_sites.len().min(MAX_ZONE_GROWTH_SITES)];

    let mut reasons = ZoneGrowthCounts::default();
    let mut cells = Vec::with_capacity(candidates.len());

    for cell in candidates {
        let point = cell_center_world(cell.x, cell.z);
        let (road_access, road_distance_m) = road_frontage(cell.x, cell.z, roads);
        let demand_ok = match cell.kind {
            ZoneKind::Residential => input.demand.housing_gap > 0,
            ZoneKind::Commercial | ZoneKind::Industrial => input.demand.jobs_gap > 0,
            ZoneKind::Park => false,
        };
        let water = covers_any(water_sites, point);
        let power = covers_any(power_sites, point);
        let service = covers_any(service_sites, point);

        let reason = if !road_access {
            ZoneGrowthReason::NoRoad
        } else if !demand_ok {
            ZoneGrowthReason::NoDemand
        } else if !water {
            ZoneGrowthReason::NoWater
        } else if !power {
            ZoneGrowthReason::NoPower
        } else {
            ZoneGrowthReason::Ready
        };
        let ready = reason == ZoneGrowthReason::Ready;
        let mut score = 0.0_f32;
        if road_access {
            score += SCORE_ROAD;
        }
        if demand_ok {
            score += SCORE_DEMAND;
        }
        if water {
            score += SCORE_WATER;
        }
        if power {
            score += SCORE_POWER;
        }
        if service {
            score += SCORE_SERVICE;
        }
        reasons.increment(reason);
        cells.push(ZoneGrowthCell {
            x: cell.x,
            z: cell.z,
            kind: cell.kind,
            ready,
            reason,
            road_distance_m,
            road_access,
            demand_ok,
            water,
            power,
            service,
            score: score.clamp(0.0, 1.0),
        });
    }

    let ready = reasons.ready;
    let blocked = reasons.blocked();
    ZoneGrowthReport {
        total: ready + blocked,
        ready,
        blocked,
        reasons,
        cells,
        truncated,
    }
}

fn road_frontage(cell_x: i32, cell_z: i32, roads: &[ZoneGrowthRoad]) -> (bool, Option<f32>) {
    if roads.is_empty() {
        return (false, None);
    }
    let cell_size = ZONE_CELL_M as i64;
    let cell_min_x = i64::from(cell_x) * cell_size;
    let cell_max_x = cell_min_x + cell_size;
    let cell_min_z = i64::from(cell_z) * cell_size;
    let cell_max_z = cell_min_z + cell_size;
    let gap_limit = i64::from(ZONE_GROWTH_ROAD_GAP_M);

    let mut access = false;
    let mut nearest = f64::INFINITY;
    for road in roads {
        let half = (i64::from(road.width_m) + 1) / 2;
        let (road_min_x, road_max_x, road_min_z, road_max_z) = if road.start[0] != road.end[0] {
            (
                i64::from(road.start[0].min(road.end[0])),
                i64::from(road.start[0].max(road.end[0])),
                i64::from(road.start[1].min(road.end[1])) - half,
                i64::from(road.start[1].max(road.end[1])) + half,
            )
        } else {
            (
                i64::from(road.start[0].min(road.end[0])) - half,
                i64::from(road.start[0].max(road.end[0])) + half,
                i64::from(road.start[1].min(road.end[1])),
                i64::from(road.start[1].max(road.end[1])),
            )
        };
        let gap_x = separation(cell_min_x, cell_max_x, road_min_x, road_max_x);
        let gap_z = separation(cell_min_z, cell_max_z, road_min_z, road_max_z);
        if gap_x <= gap_limit && gap_z <= gap_limit {
            access = true;
        }
        let distance = ((gap_x * gap_x + gap_z * gap_z) as f64).sqrt();
        if distance < nearest {
            nearest = distance;
        }
    }
    let nearest = if nearest.is_finite() {
        Some(nearest as f32)
    } else {
        None
    };
    (access, nearest)
}

fn separation(a_min: i64, a_max: i64, b_min: i64, b_max: i64) -> i64 {
    if a_max < b_min {
        b_min - a_max
    } else if b_max < a_min {
        a_min - b_max
    } else {
        0
    }
}

fn covers_any(sites: &[ZoneGrowthSite], point: [f32; 2]) -> bool {
    sites.iter().any(|site| {
        if !site.center[0].is_finite()
            || !site.center[1].is_finite()
            || !site.radius_m.is_finite()
            || site.radius_m < 0.0
        {
            return false;
        }
        let dx = f64::from(site.center[0]) - f64::from(point[0]);
        let dz = f64::from(site.center[1]) - f64::from(point[1]);
        let radius = f64::from(site.radius_m);
        dx * dx + dz * dz <= radius * radius
    })
}

/// Preferred starter blueprints for player-triggered zone growth.
///
/// Residential cells try the Cottage first and fall back to the smaller Tent
/// when the larger footprint cannot be placed. Commercial and industrial cells
/// share the Wood-age Workshop because the starter catalog has no separate
/// commercial category (its `Industry` category covers production and
/// commerce). Every entry is checked against the catalog category and the
/// current age before it is offered.
const GROWTH_STARTERS: [(&str, ZoneGrowthUse); 3] = [
    ("base:cottage", ZoneGrowthUse::Residential),
    ("base:tent", ZoneGrowthUse::Residential),
    ("base:workshop", ZoneGrowthUse::Work),
];

/// Stable rotations tried for one candidate footprint.
const ZONE_GROWTH_ROTATIONS: [u16; 4] = [0, 90, 180, 270];

/// Which painted-zone kinds one starter blueprint may grow on.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ZoneGrowthUse {
    /// Housing for a residential cell.
    Residential,
    /// Production or commerce for a commercial or industrial cell.
    Work,
}

impl ZoneGrowthUse {
    /// Stable lowercase code used by tests and docs.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Residential => "residential",
            Self::Work => "work",
        }
    }

    /// Whether this use matches one painted zone kind.
    #[must_use]
    pub const fn matches_kind(self, kind: ZoneKind) -> bool {
        match self {
            Self::Residential => matches!(kind, ZoneKind::Residential),
            Self::Work => matches!(kind, ZoneKind::Commercial | ZoneKind::Industrial),
        }
    }
}

/// One starter blueprint that can grow on matching painted zone cells.
#[derive(Debug, Clone, PartialEq)]
pub struct ZoneGrowthBlueprint {
    /// Stable starter id, for example `base:cottage`.
    pub starter_id: String,
    /// Display name copied from the catalog.
    pub blueprint_name: String,
    /// Painted kinds this blueprint may grow on.
    pub use_kind: ZoneGrowthUse,
    /// Full volume bounds in metres (`width, height, depth`) before rotation.
    pub bounds_m: [f32; 3],
    /// Catalog material cost used for the first-installment funds check.
    pub material_cost: f64,
}

/// Starter blueprints offered for growth at `age`, in deterministic preference
/// order: Cottage then Tent for residential cells, Workshop for commercial and
/// industrial cells.
///
/// An entry is skipped when the catalog no longer contains it, its category
/// does not match the use kind, or the age has not unlocked it.
#[must_use]
pub fn growth_blueprints(age: Age) -> Vec<ZoneGrowthBlueprint> {
    let mut blueprints = Vec::with_capacity(GROWTH_STARTERS.len());
    for (starter_id, use_kind) in GROWTH_STARTERS {
        let Some(building) = starter(starter_id) else {
            continue;
        };
        let category_matches = match use_kind {
            ZoneGrowthUse::Residential => building.category == StarterCategory::Residential,
            ZoneGrowthUse::Work => building.category == StarterCategory::Industry,
        };
        if !category_matches || !building.available_at(age) {
            continue;
        }
        let bounds_m = growth_bounds_m(building.footprint_m, building.stories);
        blueprints.push(ZoneGrowthBlueprint {
            starter_id: building.id.to_string(),
            blueprint_name: building.name.to_string(),
            use_kind,
            bounds_m,
            material_cost: building.material_cost,
        });
    }
    blueprints
}

fn growth_bounds_m(footprint_m: [f32; 2], stories: u16) -> [f32; 3] {
    const CHUNK_M: f32 = 3.2;
    let width = (footprint_m[0] / CHUNK_M).ceil().max(1.0) * CHUNK_M;
    let depth = (footprint_m[1] / CHUNK_M).ceil().max(1.0) * CHUNK_M;
    [width, f32::from(stories.max(1)) * CHUNK_M, depth]
}

/// Stable status of one deterministic growth query.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ZoneGrowthPlanStatus {
    /// One valid, affordable ready cell and blueprint are ready to grow.
    Ready,
    /// No painted residential, commercial, or industrial cells exist.
    NoPaintedCells,
    /// Painted cells exist but none is ready.
    NoReadyCells,
    /// No matching starter blueprint is available for a ready cell kind.
    NoBlueprint,
    /// Ready cells exist but no matching blueprint footprint validates.
    NoValidPlacement,
    /// A valid placement exists but the treasury cannot pay the installment.
    InsufficientFunds,
    /// A valid placement exists but the city is bankrupt.
    Bankrupt,
}

impl ZoneGrowthPlanStatus {
    /// Stable lowercase code used by the bridge, panel, and tests.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Ready => "ready",
            Self::NoPaintedCells => "no_painted_cells",
            Self::NoReadyCells => "no_ready_cells",
            Self::NoBlueprint => "no_blueprint",
            Self::NoValidPlacement => "no_valid_placement",
            Self::InsufficientFunds => "insufficient_funds",
            Self::Bankrupt => "bankrupt",
        }
    }

    /// Whether the query has an actionable affordable candidate.
    #[must_use]
    pub const fn can_grow(self) -> bool {
        matches!(self, Self::Ready)
    }
}

/// One deterministic growth candidate mapped from a ready zone cell.
#[derive(Debug, Clone, PartialEq)]
pub struct ZoneGrowthCandidate {
    /// Snapped zone cell X coordinate.
    pub x: i32,
    /// Snapped zone cell Z coordinate.
    pub z: i32,
    /// Painted kind the blueprint matches.
    pub kind: ZoneKind,
    /// Readiness score copied from the report.
    pub score: f32,
    /// Starter blueprint id to place.
    pub starter_id: String,
    /// Starter display name copied from the catalog.
    pub blueprint_name: String,
    /// Cell-centre world X used as the placement anchor.
    pub center_x: f32,
    /// Cell-centre world Z used as the placement anchor.
    pub center_z: f32,
    /// Deterministic rotation tried (`0` or `90`; square footprints use `0`).
    pub rotation_deg: u16,
    /// Rotated footprint in metres.
    pub footprint_m: [f32; 2],
    /// Full volume bounds in metres.
    pub bounds_m: [f32; 3],
    /// Catalog material cost.
    pub material_cost: f64,
    /// First construction installment the placement path will charge.
    pub installment_cost: f64,
}

/// Deterministic, read-only growth plan for the next ready painted cell.
#[derive(Debug, Clone, PartialEq)]
pub struct ZoneGrowthPlan {
    /// Stable status/reason code.
    pub status: ZoneGrowthPlanStatus,
    /// Painted non-park cell count from the readiness report.
    pub total: u64,
    /// Ready cell count from the readiness report.
    pub ready: u64,
    /// Blocked cell count from the readiness report.
    pub blocked: u64,
    /// Whether the readiness report truncated extra painted cells.
    pub truncated: bool,
    /// Selected candidate, present when a valid placement was found (even if
    /// the treasury cannot currently pay its first installment).
    pub candidate: Option<ZoneGrowthCandidate>,
    /// First placement failure code seen while checking ready cells, if any.
    pub placement_error: Option<String>,
}

/// Select the first growable ready cell and matching blueprint.
///
/// Ready cells are ordered by score descending, then `(x, z)` ascending (the
/// kind name is not a tiebreaker because one painted coordinate has one kind).
/// Matching blueprints keep the caller's preference order. Each blueprint tries
/// rotations `0, 90, 180, 270`, skipping rotations whose rotated footprint was
/// already attempted for that blueprint/cell. `validate` receives the blueprint,
/// snapped cell-centre world coordinates, and rotation, returning a stable
/// placement error code when invalid.
///
/// The first valid, affordable placement wins. If a valid placement is found
/// but the treasury cannot pay the first construction installment, cheaper
/// alternatives are still considered; when none is affordable the plan reports
/// `insufficient_funds` (or `bankrupt`) with that candidate attached. This
/// function is pure: it mutates no store and only calls `validate`.
#[must_use]
pub fn select_zone_growth_plan(
    report: &ZoneGrowthReport,
    blueprints: &[ZoneGrowthBlueprint],
    balance: f64,
    bankrupt: bool,
    mut validate: impl FnMut(&ZoneGrowthBlueprint, f32, f32, u16) -> Result<(), &'static str>,
) -> ZoneGrowthPlan {
    let base = |status: ZoneGrowthPlanStatus,
                candidate: Option<ZoneGrowthCandidate>,
                placement_error: Option<String>| ZoneGrowthPlan {
        status,
        total: report.total,
        ready: report.ready,
        blocked: report.blocked,
        truncated: report.truncated,
        candidate,
        placement_error,
    };

    if report.total == 0 {
        return base(ZoneGrowthPlanStatus::NoPaintedCells, None, None);
    }
    let mut ready_cells: Vec<ZoneGrowthCell> = report
        .cells
        .iter()
        .copied()
        .filter(|cell| {
            cell.ready
                && matches!(
                    cell.kind,
                    ZoneKind::Residential | ZoneKind::Commercial | ZoneKind::Industrial
                )
        })
        .collect();
    if ready_cells.is_empty() {
        return base(ZoneGrowthPlanStatus::NoReadyCells, None, None);
    }
    ready_cells.sort_by(|left, right| {
        right
            .score
            .total_cmp(&left.score)
            .then_with(|| (left.x, left.z).cmp(&(right.x, right.z)))
    });

    let mut matched_any_blueprint = false;
    let mut first_unaffordable: Option<ZoneGrowthCandidate> = None;
    let mut first_placement_error: Option<&'static str> = None;

    for cell in &ready_cells {
        let [center_x, center_z] = cell_center_world(cell.x, cell.z);
        for blueprint in blueprints
            .iter()
            .filter(|blueprint| blueprint.use_kind.matches_kind(cell.kind))
        {
            matched_any_blueprint = true;
            let mut tried_footprints: Vec<[f32; 2]> = Vec::with_capacity(2);
            for rotation_deg in ZONE_GROWTH_ROTATIONS {
                let footprint_m = footprint_for(blueprint.bounds_m, rotation_deg);
                if tried_footprints.contains(&footprint_m) {
                    continue;
                }
                tried_footprints.push(footprint_m);
                match validate(blueprint, center_x, center_z, rotation_deg) {
                    Ok(()) => {
                        let installment_cost = first_construction_payment(blueprint.material_cost);
                        let candidate = ZoneGrowthCandidate {
                            x: cell.x,
                            z: cell.z,
                            kind: cell.kind,
                            score: cell.score,
                            starter_id: blueprint.starter_id.clone(),
                            blueprint_name: blueprint.blueprint_name.clone(),
                            center_x,
                            center_z,
                            rotation_deg,
                            footprint_m,
                            bounds_m: blueprint.bounds_m,
                            material_cost: blueprint.material_cost,
                            installment_cost,
                        };
                        if bankrupt {
                            return base(ZoneGrowthPlanStatus::Bankrupt, Some(candidate), None);
                        }
                        let affordable = balance.is_finite()
                            && installment_cost.is_finite()
                            && installment_cost >= 0.0
                            && balance >= installment_cost;
                        if affordable {
                            return base(ZoneGrowthPlanStatus::Ready, Some(candidate), None);
                        }
                        if first_unaffordable.is_none() {
                            first_unaffordable = Some(candidate);
                        }
                        // Same blueprint, another rotation would carry the same
                        // price. Try a cheaper blueprint or another ready cell.
                        break;
                    }
                    Err(code) => {
                        if first_placement_error.is_none() {
                            first_placement_error = Some(code);
                        }
                    }
                }
            }
        }
    }

    if !matched_any_blueprint {
        return base(ZoneGrowthPlanStatus::NoBlueprint, None, None);
    }
    if let Some(candidate) = first_unaffordable {
        return base(
            ZoneGrowthPlanStatus::InsufficientFunds,
            Some(candidate),
            None,
        );
    }
    base(
        ZoneGrowthPlanStatus::NoValidPlacement,
        None,
        first_placement_error.map(str::to_string),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn road_along_x(start: [i32; 2], end: [i32; 2], width_m: u8) -> ZoneGrowthRoad {
        ZoneGrowthRoad {
            start,
            end,
            width_m,
        }
    }

    fn site(x: f32, z: f32, radius_m: f32) -> ZoneGrowthSite {
        ZoneGrowthSite {
            center: [x, z],
            radius_m,
        }
    }

    fn cell(x: i32, z: i32, kind: ZoneKind) -> ZoneCell {
        ZoneCell { x, z, kind }
    }

    fn ready_input() -> ZoneGrowthInput {
        ZoneGrowthInput {
            cells: vec![
                cell(0, 0, ZoneKind::Residential),
                cell(1, 0, ZoneKind::Commercial),
                cell(2, 0, ZoneKind::Industrial),
            ],
            roads: vec![road_along_x([0, 2], [16, 2], 8)],
            demand: ZoneGrowthDemand {
                housing_gap: 4,
                jobs_gap: 6,
            },
            water_sites: vec![site(8.0, 8.0, 100.0)],
            power_sites: vec![site(8.0, 8.0, 100.0)],
            service_sites: vec![site(8.0, 8.0, 100.0)],
        }
    }

    #[test]
    fn empty_input_is_empty() {
        let report = evaluate_zone_growth(&ZoneGrowthInput::default());
        assert_eq!(report.total, 0);
        assert_eq!(report.ready, 0);
        assert_eq!(report.blocked, 0);
        assert_eq!(report.reasons, ZoneGrowthCounts::default());
        assert!(report.cells.is_empty());
        assert!(!report.truncated);
    }

    #[test]
    fn park_cells_are_excluded() {
        let input = ZoneGrowthInput {
            cells: vec![
                cell(0, 0, ZoneKind::Park),
                cell(1, 0, ZoneKind::Park),
                cell(2, 0, ZoneKind::Residential),
            ],
            ..ready_input()
        };
        let report = evaluate_zone_growth(&input);
        assert_eq!(report.total, 1);
        assert_eq!(report.cells.len(), 1);
        assert_eq!(report.cells[0].kind, ZoneKind::Residential);
    }

    #[test]
    fn all_ready_cells_are_sorted_and_scored() {
        let mut input = ready_input();
        input.cells.reverse();
        let first = evaluate_zone_growth(&input);
        let second = evaluate_zone_growth(&input);
        assert_eq!(first, second, "same input yields identical report");
        assert_eq!(first.total, 3);
        assert_eq!(first.ready, 3);
        assert_eq!(first.blocked, 0);
        assert_eq!(first.reasons.ready, 3);
        assert_eq!(first.reasons.blocked(), 0);
        assert!(!first.truncated);
        let positions: Vec<(i32, i32)> = first.cells.iter().map(|item| (item.x, item.z)).collect();
        assert_eq!(positions, vec![(0, 0), (1, 0), (2, 0)]);
        for item in &first.cells {
            assert!(item.ready);
            assert_eq!(item.reason, ZoneGrowthReason::Ready);
            assert_eq!(item.reason.as_str(), "ready");
            assert!(item.road_access && item.demand_ok && item.water && item.power && item.service);
            assert!(item.road_distance_m.is_some());
            assert!(item.road_distance_m.is_some_and(|distance| distance <= 2.0));
            assert!((item.score - 1.0).abs() < 1.0e-5);
        }
    }

    #[test]
    fn reason_priority_reports_the_first_blocker() {
        // No road wins over every later blocker.
        let mut input = ready_input();
        input.cells = vec![cell(0, 0, ZoneKind::Residential)];
        input.roads.clear();
        input.demand = ZoneGrowthDemand::default();
        input.water_sites.clear();
        input.power_sites.clear();
        let report = evaluate_zone_growth(&input);
        assert_eq!(report.cells[0].reason, ZoneGrowthReason::NoRoad);
        assert_eq!(report.cells[0].reason.priority(), 0);
        assert!(report.cells[0].road_distance_m.is_none());

        // Road present, no demand wins over no water/power.
        let mut input = ready_input();
        input.cells = vec![cell(0, 0, ZoneKind::Residential)];
        input.demand = ZoneGrowthDemand {
            housing_gap: 0,
            jobs_gap: 10,
        };
        input.water_sites.clear();
        input.power_sites.clear();
        let report = evaluate_zone_growth(&input);
        assert_eq!(report.cells[0].reason, ZoneGrowthReason::NoDemand);

        // Road and demand present, missing water wins over missing power.
        let mut input = ready_input();
        input.cells = vec![cell(0, 0, ZoneKind::Commercial)];
        input.water_sites.clear();
        input.power_sites.clear();
        let report = evaluate_zone_growth(&input);
        assert_eq!(report.cells[0].reason, ZoneGrowthReason::NoWater);

        // Road, demand, water present, missing power.
        let mut input = ready_input();
        input.cells = vec![cell(0, 0, ZoneKind::Industrial)];
        input.power_sites.clear();
        let report = evaluate_zone_growth(&input);
        assert_eq!(report.cells[0].reason, ZoneGrowthReason::NoPower);

        // All blockers clear even without an optional civic service site.
        let mut input = ready_input();
        input.cells = vec![cell(0, 0, ZoneKind::Industrial)];
        input.service_sites.clear();
        let report = evaluate_zone_growth(&input);
        assert_eq!(report.cells[0].reason, ZoneGrowthReason::Ready);
        assert!(!report.cells[0].service);
        assert!((report.cells[0].score - 0.95).abs() < 1.0e-5);
    }

    #[test]
    fn residential_uses_housing_gap_and_work_uses_jobs_gap() {
        let mut input = ready_input();
        input.demand = ZoneGrowthDemand {
            housing_gap: 0,
            jobs_gap: 5,
        };
        let report = evaluate_zone_growth(&input);
        assert_eq!(
            report.cells[0].reason,
            ZoneGrowthReason::NoDemand,
            "residential has no housing gap"
        );
        assert!(report.cells[1].ready, "commercial uses jobs gap");
        assert!(report.cells[2].ready, "industrial uses jobs gap");

        input.demand = ZoneGrowthDemand {
            housing_gap: 5,
            jobs_gap: 0,
        };
        let report = evaluate_zone_growth(&input);
        assert!(report.cells[0].ready, "residential uses housing gap");
        assert_eq!(report.cells[1].reason, ZoneGrowthReason::NoDemand);
        assert_eq!(report.cells[2].reason, ZoneGrowthReason::NoDemand);
    }

    #[test]
    fn road_frontage_uses_edge_gap_and_reports_distance() {
        // Road along X at z = 20, width 8 -> corridor z 16..=24, x 0..=40.
        let road = road_along_x([0, 20], [40, 20], 8);
        // Cell (4, 2): z bounds 8..12 -> gap 4 > 2, no frontage.
        let far = ZoneGrowthInput {
            cells: vec![cell(4, 2, ZoneKind::Industrial)],
            roads: vec![road],
            demand: ZoneGrowthDemand {
                housing_gap: 0,
                jobs_gap: 1,
            },
            water_sites: vec![site(0.0, 0.0, 1000.0)],
            power_sites: vec![site(0.0, 0.0, 1000.0)],
            service_sites: Vec::new(),
        };
        let report = evaluate_zone_growth(&far);
        assert_eq!(report.cells[0].reason, ZoneGrowthReason::NoRoad);
        assert!(!report.cells[0].road_access);
        assert!(report.cells[0].road_distance_m.is_some_and(|d| d >= 3.9));

        // Cell (4, 3): z bounds 12..16 -> gap 0 (touching corridor).
        let touching = ZoneGrowthInput {
            cells: vec![cell(4, 3, ZoneKind::Industrial)],
            ..far.clone()
        };
        let report = evaluate_zone_growth(&touching);
        assert!(report.cells[0].road_access);
        assert_eq!(report.cells[0].reason, ZoneGrowthReason::Ready);
        assert_eq!(report.cells[0].road_distance_m, Some(0.0));

        // Cell (4, 2) with a 2 m gap is exactly at the frontage threshold.
        let threshold = ZoneGrowthInput {
            cells: vec![cell(4, 2, ZoneKind::Industrial)],
            roads: vec![road_along_x([0, 18], [40, 18], 8)],
            ..far.clone()
        };
        // Corridor now z 14..=22; cell z 8..12 -> gap 2.
        let report = evaluate_zone_growth(&threshold);
        assert!(report.cells[0].road_access);
        assert_eq!(report.cells[0].road_distance_m, Some(2.0));
    }

    #[test]
    fn non_finite_sites_never_cover_and_radius_zero_is_exact() {
        let mut input = ready_input();
        input.cells = vec![cell(0, 0, ZoneKind::Residential)];
        input.water_sites = vec![
            site(f32::NAN, 2.0, 100.0),
            site(2.0, 2.0, f32::INFINITY),
            site(2.0, 2.0, -1.0),
        ];
        input.power_sites = vec![site(2.0, 2.0, 0.0)];
        let report = evaluate_zone_growth(&input);
        assert_eq!(report.cells[0].reason, ZoneGrowthReason::NoWater);
        assert!(report.cells[0].power, "zero radius covers exact centre");
    }

    #[test]
    fn evaluation_is_capped_deterministically() {
        let cells: Vec<ZoneCell> = (0..(MAX_ZONE_GROWTH_CELLS + 2))
            .rev()
            .map(|index| cell(index as i32, 0, ZoneKind::Residential))
            .collect();
        let input = ZoneGrowthInput {
            cells,
            roads: Vec::new(),
            demand: ZoneGrowthDemand {
                housing_gap: 1,
                jobs_gap: 0,
            },
            water_sites: Vec::new(),
            power_sites: Vec::new(),
            service_sites: Vec::new(),
        };
        let first = evaluate_zone_growth(&input);
        let second = evaluate_zone_growth(&input);
        assert_eq!(first, second);
        assert!(first.truncated);
        assert_eq!(first.cells.len(), MAX_ZONE_GROWTH_CELLS);
        assert_eq!(first.total, MAX_ZONE_GROWTH_CELLS as u64);
        assert_eq!(first.blocked, MAX_ZONE_GROWTH_CELLS as u64);
        assert_eq!(first.reasons.no_road, MAX_ZONE_GROWTH_CELLS as u64);
        assert_eq!(first.cells[0].x, 0);
        assert_eq!(
            first.cells[first.cells.len() - 1].x,
            (MAX_ZONE_GROWTH_CELLS - 1) as i32
        );
    }

    fn growth_cell(x: i32, z: i32, kind: ZoneKind, score: f32, ready: bool) -> ZoneGrowthCell {
        ZoneGrowthCell {
            x,
            z,
            kind,
            ready,
            reason: if ready {
                ZoneGrowthReason::Ready
            } else {
                ZoneGrowthReason::NoRoad
            },
            road_distance_m: Some(0.0),
            road_access: true,
            demand_ok: true,
            water: true,
            power: true,
            service: true,
            score,
        }
    }

    fn plan_report(cells: Vec<ZoneGrowthCell>) -> ZoneGrowthReport {
        let mut reasons = ZoneGrowthCounts::default();
        for cell in &cells {
            reasons.increment(cell.reason);
        }
        let ready = reasons.ready;
        let blocked = reasons.blocked();
        ZoneGrowthReport {
            total: ready + blocked,
            ready,
            blocked,
            reasons,
            cells,
            truncated: false,
        }
    }

    fn fake_blueprint(
        starter_id: &str,
        name: &str,
        use_kind: ZoneGrowthUse,
        bounds_m: [f32; 3],
        material_cost: f64,
    ) -> ZoneGrowthBlueprint {
        ZoneGrowthBlueprint {
            starter_id: starter_id.to_string(),
            blueprint_name: name.to_string(),
            use_kind,
            bounds_m,
            material_cost,
        }
    }

    #[test]
    fn growth_blueprints_match_catalog_categories_and_ages() {
        for age in Age::ALL {
            let blueprints = growth_blueprints(age);
            let ids: Vec<&str> = blueprints
                .iter()
                .map(|item| item.starter_id.as_str())
                .collect();
            assert_eq!(ids, vec!["base:cottage", "base:tent", "base:workshop"]);
            assert_eq!(blueprints[0].use_kind, ZoneGrowthUse::Residential);
            assert_eq!(blueprints[1].use_kind, ZoneGrowthUse::Residential);
            assert_eq!(blueprints[2].use_kind, ZoneGrowthUse::Work);
            assert_eq!(blueprints[0].bounds_m, [6.4, 3.2, 6.4]);
            assert_eq!(blueprints[1].bounds_m, [3.2, 3.2, 3.2]);
            assert_eq!(blueprints[2].bounds_m, [6.4, 3.2, 6.4]);
            assert_eq!(blueprints[0].material_cost, 12_000.0);
            assert_eq!(blueprints[1].material_cost, 1_500.0);
            assert_eq!(blueprints[2].material_cost, 14_000.0);
        }
        assert_eq!(
            starter("base:cottage").map(|item| item.category),
            Some(StarterCategory::Residential)
        );
        assert_eq!(
            starter("base:tent").map(|item| item.category),
            Some(StarterCategory::Residential)
        );
        assert_eq!(
            starter("base:workshop").map(|item| item.category),
            Some(StarterCategory::Industry)
        );
        assert!(ZoneGrowthUse::Work.matches_kind(ZoneKind::Commercial));
        assert!(ZoneGrowthUse::Work.matches_kind(ZoneKind::Industrial));
        assert!(!ZoneGrowthUse::Work.matches_kind(ZoneKind::Residential));
        assert!(!ZoneGrowthUse::Residential.matches_kind(ZoneKind::Park));
    }

    #[test]
    fn plan_reports_empty_no_ready_and_no_blueprint_stably() {
        let blueprints = growth_blueprints(Age::Wood);
        let empty = plan_report(Vec::new());
        let plan =
            select_zone_growth_plan(&empty, &blueprints, 100_000.0, false, |_, _, _, _| Ok(()));
        assert_eq!(plan.status, ZoneGrowthPlanStatus::NoPaintedCells);
        assert!(!plan.status.can_grow());
        assert!(plan.candidate.is_none());

        let blocked = plan_report(vec![growth_cell(1, 2, ZoneKind::Residential, 0.4, false)]);
        let plan =
            select_zone_growth_plan(&blocked, &blueprints, 100_000.0, false, |_, _, _, _| Ok(()));
        assert_eq!(plan.status, ZoneGrowthPlanStatus::NoReadyCells);
        assert_eq!(plan.total, 1);
        assert_eq!(plan.blocked, 1);

        let ready = plan_report(vec![growth_cell(1, 2, ZoneKind::Residential, 1.0, true)]);
        let plan = select_zone_growth_plan(&ready, &[], 100_000.0, false, |_, _, _, _| Ok(()));
        assert_eq!(plan.status, ZoneGrowthPlanStatus::NoBlueprint);
        assert!(plan.candidate.is_none());
    }

    #[test]
    fn plan_orders_ready_cells_by_score_then_xz_and_maps_kinds() {
        let report = plan_report(vec![
            growth_cell(3, 1, ZoneKind::Industrial, 0.95, true),
            growth_cell(2, 4, ZoneKind::Commercial, 1.0, true),
            growth_cell(2, 1, ZoneKind::Residential, 1.0, true),
        ]);
        let blueprints = growth_blueprints(Age::Wood);
        let mut calls: Vec<(String, f32, f32, u16)> = Vec::new();
        let plan = select_zone_growth_plan(
            &report,
            &blueprints,
            100_000.0,
            false,
            |blueprint, x, z, rotation| {
                calls.push((blueprint.starter_id.clone(), x, z, rotation));
                Ok(())
            },
        );
        assert_eq!(plan.status, ZoneGrowthPlanStatus::Ready);
        let candidate = plan.candidate.expect("candidate");
        // Score 1.0 cells (2,1) and (2,4) beat 0.95; x then z picks (2, 1).
        assert_eq!((candidate.x, candidate.z), (2, 1));
        assert_eq!(candidate.kind, ZoneKind::Residential);
        assert_eq!(candidate.starter_id, "base:cottage");
        assert_eq!(candidate.blueprint_name, "Cottage");
        assert_eq!((candidate.center_x, candidate.center_z), (10.0, 6.0));
        assert_eq!(candidate.rotation_deg, 0);
        assert_eq!(candidate.footprint_m, [6.4, 6.4]);
        assert_eq!(candidate.material_cost, 12_000.0);
        assert!((candidate.installment_cost - first_construction_payment(12_000.0)).abs() < 1e-9);
        assert_eq!(calls.len(), 1, "first valid candidate stops the search");
        assert_eq!(calls[0], ("base:cottage".to_string(), 10.0, 6.0, 0));

        // Commercial and industrial ready cells both map to the Workshop.
        for kind in [ZoneKind::Commercial, ZoneKind::Industrial] {
            let report = plan_report(vec![growth_cell(4, 5, kind, 1.0, true)]);
            let plan = select_zone_growth_plan(
                &report,
                &blueprints,
                100_000.0,
                false,
                |_, _, _, _| Ok(()),
            );
            let candidate = plan.candidate.expect("work candidate");
            assert_eq!(candidate.kind, kind);
            assert_eq!(candidate.starter_id, "base:workshop");
            assert_eq!((candidate.center_x, candidate.center_z), (18.0, 22.0));
        }
    }

    #[test]
    fn plan_falls_back_to_smaller_home_and_tries_rotated_footprint() {
        let report = plan_report(vec![growth_cell(0, 0, ZoneKind::Residential, 1.0, true)]);
        let blueprints = growth_blueprints(Age::Wood);
        let plan = select_zone_growth_plan(
            &report,
            &blueprints,
            100_000.0,
            false,
            |blueprint, _, _, _| {
                if blueprint.starter_id == "base:cottage" {
                    Err("overlap")
                } else {
                    Ok(())
                }
            },
        );
        assert_eq!(plan.status, ZoneGrowthPlanStatus::Ready);
        assert_eq!(plan.candidate.expect("tent").starter_id, "base:tent");

        let rectangular = vec![fake_blueprint(
            "fake:long",
            "Long",
            ZoneGrowthUse::Residential,
            [6.4, 3.2, 3.2],
            1_000.0,
        )];
        let mut tried = Vec::new();
        let plan = select_zone_growth_plan(
            &report,
            &rectangular,
            100_000.0,
            false,
            |_, _, _, rotation| {
                tried.push(rotation);
                if rotation == 0 {
                    Err("water")
                } else {
                    Ok(())
                }
            },
        );
        assert_eq!(
            tried,
            vec![0, 90],
            "180/270 duplicate footprints are skipped"
        );
        let candidate = plan.candidate.expect("rotated candidate");
        assert_eq!(candidate.rotation_deg, 90);
        assert_eq!(candidate.footprint_m, [3.2, 6.4]);

        let plan = select_zone_growth_plan(&report, &blueprints, 100_000.0, false, |_, _, _, _| {
            Err("slope_too_steep")
        });
        assert_eq!(plan.status, ZoneGrowthPlanStatus::NoValidPlacement);
        assert_eq!(plan.placement_error.as_deref(), Some("slope_too_steep"));
        assert!(plan.candidate.is_none());
    }

    #[test]
    fn plan_refuses_unaffordable_and_bankrupt_but_prefers_affordable_fallback() {
        let report = plan_report(vec![growth_cell(0, 0, ZoneKind::Residential, 1.0, true)]);
        let blueprints = growth_blueprints(Age::Wood);
        let cottage_payment = first_construction_payment(12_000.0);
        let tent_payment = first_construction_payment(1_500.0);
        assert!(tent_payment < cottage_payment);

        let poor = select_zone_growth_plan(
            &report,
            &blueprints,
            tent_payment - 0.01,
            false,
            |_, _, _, _| Ok(()),
        );
        assert_eq!(poor.status, ZoneGrowthPlanStatus::InsufficientFunds);
        let candidate = poor.candidate.expect("unaffordable candidate");
        assert_eq!(candidate.starter_id, "base:cottage");
        assert!(candidate.installment_cost > tent_payment);

        let enough_for_tent =
            select_zone_growth_plan(&report, &blueprints, tent_payment, false, |_, _, _, _| {
                Ok(())
            });
        assert_eq!(enough_for_tent.status, ZoneGrowthPlanStatus::Ready);
        assert_eq!(
            enough_for_tent.candidate.expect("tent").starter_id,
            "base:tent"
        );

        let bankrupt =
            select_zone_growth_plan(&report, &blueprints, 100_000.0, true, |_, _, _, _| Ok(()));
        assert_eq!(bankrupt.status, ZoneGrowthPlanStatus::Bankrupt);
        assert_eq!(
            bankrupt.candidate.expect("bankrupt candidate").starter_id,
            "base:cottage"
        );

        let invalid =
            select_zone_growth_plan(&report, &blueprints, 100_000.0, false, |_, _, _, _| {
                Err("policy_construction_disabled")
            });
        assert_eq!(invalid.status, ZoneGrowthPlanStatus::NoValidPlacement);
        assert_eq!(
            invalid.placement_error.as_deref(),
            Some("policy_construction_disabled")
        );
    }
}
