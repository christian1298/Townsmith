//! Read-only resources and production overview.
//!
//! This module aggregates existing store state for the F1 dashboard without
//! running a simulation tick, mutating any store, or adding a save field. The
//! production and consumption rates reuse the same constants and per-kind
//! output formulas as [`IndustryStore::tick_with_power`](crate::IndustryStore::tick_with_power):
//! each site produces `output_per_worker_day * workers * power_supply`, and
//! residents eat `FOOD_PER_RESIDENT_PER_DAY` each per game day.
//!
//! Missing stores stay missing: a closed industry store returns `available =
//! false` rows with `None` amounts and rates rather than fabricated zeros. Per-
//! site stock is not modelled by the industry store, so the global stockpile
//! is reported once and each site carries its lifetime `produced` counter.

use std::collections::BTreeMap;

use crate::construction::ConstructionStore;
use crate::industry::{
    IndustryKind, IndustryStore, Stockpile, WorkshopStall, FOOD_PER_RESIDENT_PER_DAY, MAX_STOCK,
};
use crate::placement::PlacementStore;
use crate::population::CityRuntime;
use crate::recipes::Recipe;
use crate::waste::{WasteConsumer, WasteStore};

/// Maximum per-site rows returned in one overview.
pub const MAX_PRODUCTION_SITES: usize = 12;

/// Upper bound applied to staffing counts, matching the industry tick.
const MAX_SITE_WORKERS: u32 = 1_000_000;

/// Stockpile rate classification.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StockpileStatus {
    /// Production exceeds consumption.
    Surplus,
    /// Consumption exceeds production.
    Deficit,
    /// Production and consumption match (including both zero).
    Balanced,
    /// The source store is not open, so no values exist.
    Missing,
    /// The amount exists but daily rates are not modelled by the core.
    NotModeled,
}

impl StockpileStatus {
    /// Stable lowercase code used by the bridge and tests.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Surplus => "surplus",
            Self::Deficit => "deficit",
            Self::Balanced => "balanced",
            Self::Missing => "missing",
            Self::NotModeled => "not_modeled",
        }
    }
}

/// One global stockpile resource row.
#[derive(Debug, Clone, PartialEq)]
pub struct StockpileRow {
    /// Stable resource id (`wood`, `food`, `hides`, `materials`).
    pub id: &'static str,
    /// English fallback name.
    pub name: &'static str,
    /// Unit label code (`units` or `litres`).
    pub unit: &'static str,
    /// Whether the row has a real amount from an open store.
    pub available: bool,
    /// Whether the row is unknown because its store is closed.
    pub missing: bool,
    /// Derived stockpile trend/status.
    pub status: StockpileStatus,
    /// Stable missing/not-modelled reason code, when any.
    pub reason: Option<&'static str>,
    /// Current stock, or `None` when the store is closed.
    pub amount: Option<f64>,
    /// Expected production per game day, when rates are modelled.
    pub produced_per_day: Option<f64>,
    /// Expected consumption per game day, when rates are modelled.
    pub consumed_per_day: Option<f64>,
    /// `produced_per_day - consumed_per_day`, when rates are modelled.
    pub net_per_day: Option<f64>,
}

/// One industry site's current production status.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ProductionSiteStatus {
    /// Complete, staffed, and powered.
    Working,
    /// Placement is still under construction.
    Stalled,
    /// No workers are assigned to the site.
    NoWorkers,
    /// Workers are assigned, but the utility power share is zero.
    NoPower,
    /// The placement record is missing from the world store.
    Missing,
}

impl ProductionSiteStatus {
    /// Stable lowercase code used by the bridge and tests.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Working => "working",
            Self::Stalled => "stalled",
            Self::NoWorkers => "no_workers",
            Self::NoPower => "no_power",
            Self::Missing => "missing",
        }
    }
}

/// One per-site production row.
#[derive(Debug, Clone, PartialEq)]
pub struct ProductionSiteRow {
    /// Placement id.
    pub placement_id: u64,
    /// Placement/building display name (fallback `#id` when missing).
    pub name: String,
    /// Blueprint id, or empty when the placement is missing.
    pub blueprint_id: String,
    /// Primary industry kind.
    pub kind: IndustryKind,
    /// Assigned workers from the household runtime (0 when no runtime).
    pub workers: u32,
    /// Placement job slots, or `None` when the placement is missing.
    pub slots: Option<u32>,
    /// Building condition `0..=1` when the placement exists.
    pub condition: Option<f32>,
    /// Effective output multiplier from live condition (`0.25..=1.0`).
    /// Neutral `1.0` when the placement is missing or has no live condition.
    pub condition_factor: f32,
    /// Current status code.
    pub status: ProductionSiteStatus,
    /// Stable reason code for non-working statuses.
    pub reason: Option<&'static str>,
    /// Output per worker per day for each primary resource.
    pub output_per_worker_day: Stockpile,
    /// Output per day at current workers and power share.
    pub output_per_day: Stockpile,
    /// Sum of `output_per_day`.
    pub produced_per_day: f64,
    /// Lifetime combined production stored on the site.
    pub lifetime_produced: f64,
    /// Per-site stock; `None` because industry tracks only the city stockpile.
    pub stock: Option<f64>,
    /// Whether per-site stock is tracked (always false).
    pub stock_tracked: bool,
    /// Workshop recipe status for workshop sites.
    pub recipe: Option<RecipeSiteStatus>,
}

/// Food, water, and power supply shares exposed by the existing stores.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ProductionSupplies {
    /// Food supply share from the industry store, when open.
    pub food_supply: Option<f32>,
    /// Water supply share from the utility store, when open and finite.
    pub water_supply: Option<f32>,
    /// Power supply share from the utility store, when open and finite.
    pub power_supply: Option<f32>,
}

/// One-day waste/recycling summary when the waste store has state.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ProductionWaste {
    /// Waste generated in one game day.
    pub generated: f64,
    /// Waste collected by landfill or recycling.
    pub collected: f64,
    /// Waste diverted away from landfill.
    pub diverted: f64,
    /// Waste accepted by landfill.
    pub landfilled: f64,
    /// Waste left uncollected.
    pub uncollected: f64,
    /// Landfill fill percentage `0..=100`.
    pub landfill_fill_percent: f32,
    /// Recycling policy share `0..=1`.
    pub recycling_share: f32,
    /// Recycling throughput available per game day.
    pub recycling_capacity: f64,
    /// Full landfills.
    pub blocked_sites: usize,
}

/// One good flow in a recipe row, per day or per batch.
#[derive(Debug, Clone, PartialEq)]
pub struct RecipeFlow {
    /// Stable good id (`wood`, `hides`, `planks`, `clothing`).
    pub good: &'static str,
    /// English fallback name.
    pub name: &'static str,
    /// Units per day (site rows) or per batch (recipe definition rows).
    pub amount: f64,
}

/// Per-site workshop recipe status.
#[derive(Debug, Clone, PartialEq)]
pub struct RecipeSiteStatus {
    /// Stable recipe id.
    pub id: &'static str,
    /// English fallback recipe name.
    pub name: &'static str,
    /// Input goods consumed per day at the current staffing and power.
    pub inputs_per_day: Vec<RecipeFlow>,
    /// Output goods produced per day at the current staffing and power.
    pub outputs_per_day: Vec<RecipeFlow>,
    /// Sum of output units per day.
    pub produced_per_day: f64,
    /// Sum of input units per day.
    pub consumed_per_day: f64,
    /// Named stall reason when the site cannot run.
    pub stalled_reason: Option<&'static str>,
}

/// Aggregate status for one built-in recipe.
#[derive(Debug, Clone, PartialEq)]
pub struct RecipeStatusRow {
    /// Stable recipe id.
    pub id: &'static str,
    /// English fallback recipe name.
    pub name: &'static str,
    /// Whether the recipe needs a workshop.
    pub workshop: bool,
    /// Worker-days per batch.
    pub work_per_unit: f64,
    /// Inputs per batch.
    pub inputs: Vec<RecipeFlow>,
    /// Outputs per batch.
    pub outputs: Vec<RecipeFlow>,
    /// Workshop sites using this recipe.
    pub sites: usize,
    /// Sites running without a stall.
    pub working_sites: usize,
    /// Sites with a named stall reason.
    pub stalled_sites: usize,
    /// Output units per day across sites.
    pub produced_per_day: f64,
    /// Input units per day across sites.
    pub consumed_per_day: f64,
    /// Current stock of each output good.
    pub stock: Vec<RecipeFlow>,
    /// First stall reason in site id order, when any site is stalled.
    pub reason: Option<&'static str>,
}

/// Bounded input snapshot for one production overview.
pub struct ProductionInput<'a> {
    /// Industry store when open.
    pub industry: Option<&'a IndustryStore>,
    /// World placement store when open.
    pub placements: Option<&'a PlacementStore>,
    /// Construction store (always present in the bridge).
    pub construction: Option<&'a ConstructionStore>,
    /// Current simulated second (`economy.days_elapsed * DAY_SECONDS`).
    pub now_s: f64,
    /// Household runtime, used for staffing and population.
    pub population: Option<&'a CityRuntime>,
    /// Water supply share when the utility store is open.
    pub water_supply: Option<f32>,
    /// Power supply share when the utility store is open.
    pub power_supply: Option<f32>,
    /// Waste store and its derived consumers when open.
    pub waste: Option<(&'a WasteStore, &'a [WasteConsumer])>,
}

/// Aggregated resources and production overview.
#[derive(Debug, Clone, PartialEq)]
pub struct ProductionOverview {
    /// Whether the industry store is open.
    pub open: bool,
    /// Whether no industry sites exist (or the store is closed).
    pub empty: bool,
    /// Total industry sites across the store, including overflow.
    pub site_count: usize,
    /// Sites dropped by [`MAX_PRODUCTION_SITES`].
    pub overflow_sites: usize,
    /// All working sites.
    pub working_sites: usize,
    /// All stalled (under-construction) sites.
    pub stalled_sites: usize,
    /// All sites without assigned workers.
    pub no_worker_sites: usize,
    /// Sum of assigned workers across all sites.
    pub total_workers: u64,
    /// Sum of placement job slots across all known sites.
    pub total_slots: u64,
    /// Construction material stock in litres when the world is open.
    pub materials_stock: Option<u64>,
    /// Global stockpile rows.
    pub stockpile: Vec<StockpileRow>,
    /// Aggregate workshop recipe rows in built-in recipe order.
    pub recipes: Vec<RecipeStatusRow>,
    /// Bounded per-site rows sorted by `(placement_id, name, kind)`.
    pub sites: Vec<ProductionSiteRow>,
    /// Supply shares from existing stores.
    pub supplies: ProductionSupplies,
    /// One-day waste/recycling summary when the waste store has state.
    pub waste: Option<ProductionWaste>,
}

fn finite_share(value: Option<f32>) -> Option<f32> {
    value.filter(|share| share.is_finite())
}

fn effective_power(value: Option<f32>) -> f64 {
    value
        .filter(|share| share.is_finite())
        .map_or(0.0, |share| f64::from(share.clamp(0.0, 1.0)))
}

fn stock_from_kind(kind: IndustryKind) -> Stockpile {
    let (wood, food, hides) = kind.output_per_worker_day();
    Stockpile { wood, food, hides }
}

fn scale_stock(stock: Stockpile, factor: f64) -> Stockpile {
    let factor = if factor.is_finite() && factor > 0.0 {
        factor
    } else {
        0.0
    };
    Stockpile {
        wood: (stock.wood * factor).clamp(0.0, MAX_STOCK),
        food: (stock.food * factor).clamp(0.0, MAX_STOCK),
        hides: (stock.hides * factor).clamp(0.0, MAX_STOCK),
    }
}

fn sum_stock(stock: Stockpile) -> f64 {
    stock.wood + stock.food + stock.hides
}

fn classify_stock(produced: f64, consumed: f64) -> StockpileStatus {
    let net = produced - consumed;
    if net > 0.000_001 {
        StockpileStatus::Surplus
    } else if net < -0.000_001 {
        StockpileStatus::Deficit
    } else {
        StockpileStatus::Balanced
    }
}

fn stock_row(
    id: &'static str,
    name: &'static str,
    amount: f64,
    produced: f64,
    consumed: f64,
) -> StockpileRow {
    let produced = produced.clamp(0.0, MAX_STOCK);
    let consumed = consumed.clamp(0.0, MAX_STOCK);
    StockpileRow {
        id,
        name,
        unit: "units",
        available: true,
        missing: false,
        status: classify_stock(produced, consumed),
        reason: None,
        amount: Some(amount.clamp(0.0, MAX_STOCK)),
        produced_per_day: Some(produced),
        consumed_per_day: Some(consumed),
        net_per_day: Some(produced - consumed),
    }
}

fn missing_row(id: &'static str, name: &'static str, reason: &'static str) -> StockpileRow {
    StockpileRow {
        id,
        name,
        unit: "units",
        available: false,
        missing: true,
        status: StockpileStatus::Missing,
        reason: Some(reason),
        amount: None,
        produced_per_day: None,
        consumed_per_day: None,
        net_per_day: None,
    }
}

fn materials_row(stock: Option<u64>) -> StockpileRow {
    match stock {
        Some(amount) => StockpileRow {
            id: "materials",
            name: "Materials",
            unit: "litres",
            available: true,
            missing: false,
            status: StockpileStatus::NotModeled,
            reason: Some("rates_not_modeled"),
            amount: Some(amount as f64),
            produced_per_day: None,
            consumed_per_day: None,
            net_per_day: None,
        },
        None => StockpileRow {
            id: "materials",
            name: "Materials",
            unit: "litres",
            available: false,
            missing: true,
            status: StockpileStatus::Missing,
            reason: Some("world_closed"),
            amount: None,
            produced_per_day: None,
            consumed_per_day: None,
            net_per_day: None,
        },
    }
}

fn recipe_flows(flows: &[crate::recipes::RecipeGood], batches: f64) -> Vec<RecipeFlow> {
    let batches = if batches.is_finite() && batches > 0.0 {
        batches
    } else {
        0.0
    };
    flows
        .iter()
        .map(|flow| RecipeFlow {
            good: flow.good.id(),
            name: flow.good.name(),
            amount: (flow.amount * batches).clamp(0.0, MAX_STOCK),
        })
        .collect()
}

fn recipe_rows(store: &IndustryStore, sites: &[ProductionSiteRow]) -> Vec<RecipeStatusRow> {
    let mut rows = Vec::new();
    for recipe in Recipe::ALL {
        let matching: Vec<&RecipeSiteStatus> = sites
            .iter()
            .filter_map(|site| site.recipe.as_ref())
            .filter(|status| status.id == recipe.id)
            .collect();
        let stock: Vec<RecipeFlow> = recipe
            .outputs
            .iter()
            .map(|output| RecipeFlow {
                good: output.good.id(),
                name: output.good.name(),
                amount: store.good(output.good).clamp(0.0, MAX_STOCK),
            })
            .collect();
        if matching.is_empty() && stock.iter().all(|flow| flow.amount <= 0.0) {
            continue;
        }
        let stalled_sites = matching
            .iter()
            .filter(|status| status.stalled_reason.is_some())
            .count();
        rows.push(RecipeStatusRow {
            id: recipe.id,
            name: recipe.name,
            workshop: recipe.workshop,
            work_per_unit: recipe.work_per_unit,
            inputs: recipe_flows(recipe.inputs, 1.0),
            outputs: recipe_flows(recipe.outputs, 1.0),
            sites: matching.len(),
            working_sites: matching.len() - stalled_sites,
            stalled_sites,
            produced_per_day: matching
                .iter()
                .map(|status| status.produced_per_day)
                .sum::<f64>()
                .clamp(0.0, MAX_STOCK),
            consumed_per_day: matching
                .iter()
                .map(|status| status.consumed_per_day)
                .sum::<f64>()
                .clamp(0.0, MAX_STOCK),
            stock,
            reason: matching.iter().find_map(|status| status.stalled_reason),
        });
    }
    rows
}

/// Aggregate current store state into a deterministic production overview.
///
/// The function is pure: it only reads the borrowed stores and computes one
/// bounded overview. It never ticks, refreshes, or writes any store.
#[must_use]
pub fn production_overview(input: &ProductionInput<'_>) -> ProductionOverview {
    let power = effective_power(input.power_supply);
    let staffing = input.population.map(|runtime| &runtime.staffing);
    let population = input.population.map_or(0, CityRuntime::population);
    let materials_stock = input
        .placements
        .and(input.construction)
        .map(|construction| construction.materials_stock);
    let supplies = ProductionSupplies {
        food_supply: input.industry.map(|store| store.food_supply),
        water_supply: finite_share(input.water_supply),
        power_supply: finite_share(input.power_supply),
    };
    let waste = input.waste.and_then(|(store, consumers)| {
        if !store.has_state() {
            return None;
        }
        let report = store.report(consumers);
        Some(ProductionWaste {
            generated: report.generated,
            collected: report.collected,
            diverted: report.diverted,
            landfilled: report.landfilled,
            uncollected: report.uncollected,
            landfill_fill_percent: report.landfill_fill_share * 100.0,
            recycling_share: report.recycling_share,
            recycling_capacity: report.recycling_capacity,
            blocked_sites: report.blocked_sites,
        })
    });

    let Some(store) = input.industry else {
        return ProductionOverview {
            open: false,
            empty: true,
            site_count: 0,
            overflow_sites: 0,
            working_sites: 0,
            stalled_sites: 0,
            no_worker_sites: 0,
            total_workers: 0,
            total_slots: 0,
            materials_stock,
            stockpile: vec![
                missing_row("wood", "Wood", "industry_closed"),
                missing_row("food", "Food", "industry_closed"),
                missing_row("hides", "Hides", "industry_closed"),
                materials_row(materials_stock),
            ],
            recipes: Vec::new(),
            sites: Vec::new(),
            supplies,
            waste,
        };
    };

    let placement_by_id: BTreeMap<u64, &crate::placement::Placement> =
        input.placements.map_or_else(BTreeMap::new, |world| {
            world
                .placements
                .iter()
                .filter(|placement| store.sites.contains_key(&placement.id))
                .map(|placement| (placement.id, placement))
                .collect()
        });
    let construction = input.construction;
    let mut rows: Vec<ProductionSiteRow> = Vec::with_capacity(store.sites.len());
    let mut working_sites = 0_usize;
    let mut stalled_sites = 0_usize;
    let mut no_worker_sites = 0_usize;
    let mut total_workers = 0_u64;
    let mut total_slots = 0_u64;
    let mut produced = Stockpile::default();

    for (&id, site) in &store.sites {
        let placement = placement_by_id.get(&id).copied();
        let slots = placement.map(|placement| placement.job_slots);
        let construction_site = construction.and_then(|store| store.site(id));
        let complete = construction_site.is_none_or(|site| site.is_complete());
        let condition = placement
            .filter(|_| complete)
            .map(|placement| {
                let completed_at_s = construction_site.and_then(|site| site.completed_at_s);
                placement.condition_at(completed_at_s, input.now_s)
            })
            .filter(|value| value.is_finite())
            .map(|value| value.clamp(0.0, 1.0));
        let condition_factor = condition.map_or(1.0_f32, |condition| {
            let factor = crate::repair::condition_factor(condition);
            if factor >= 1.0 {
                1.0
            } else {
                factor
            }
        });
        let workers = staffing
            .and_then(|map| map.get(&id))
            .copied()
            .unwrap_or(0)
            .min(MAX_SITE_WORKERS);
        let status = if placement.is_none() {
            ProductionSiteStatus::Missing
        } else if !complete {
            ProductionSiteStatus::Stalled
        } else if workers == 0 {
            ProductionSiteStatus::NoWorkers
        } else if power <= 0.0 {
            ProductionSiteStatus::NoPower
        } else {
            ProductionSiteStatus::Working
        };
        let reason = match status {
            ProductionSiteStatus::Working => None,
            ProductionSiteStatus::Stalled => Some("under_construction"),
            ProductionSiteStatus::NoWorkers => Some("no_workers"),
            ProductionSiteStatus::NoPower => Some("no_power"),
            ProductionSiteStatus::Missing => Some("placement_missing"),
        };
        let output_per_worker_day = stock_from_kind(site.kind);
        let output_per_day = scale_stock(
            output_per_worker_day,
            f64::from(workers) * power * f64::from(condition_factor),
        );
        let produced_per_day = sum_stock(output_per_day);
        produced.wood = (produced.wood + output_per_day.wood).min(MAX_STOCK);
        produced.food = (produced.food + output_per_day.food).min(MAX_STOCK);
        produced.hides = (produced.hides + output_per_day.hides).min(MAX_STOCK);
        total_workers += u64::from(workers);
        total_slots += u64::from(slots.unwrap_or(0));
        match status {
            ProductionSiteStatus::Working => working_sites += 1,
            ProductionSiteStatus::Stalled => stalled_sites += 1,
            ProductionSiteStatus::NoWorkers => no_worker_sites += 1,
            ProductionSiteStatus::NoPower | ProductionSiteStatus::Missing => {}
        }
        let recipe = if site.kind.is_workshop() {
            site.recipe().map(|recipe| {
                let effective_workers = if status == ProductionSiteStatus::Working {
                    workers
                } else {
                    0
                };
                let run = store.workshop_run(
                    recipe,
                    effective_workers,
                    1.0,
                    power,
                    f64::from(condition_factor),
                );
                let stalled_reason = match status {
                    ProductionSiteStatus::Missing => Some("placement_missing"),
                    ProductionSiteStatus::Stalled => Some("under_construction"),
                    ProductionSiteStatus::NoWorkers => Some("no_workers"),
                    ProductionSiteStatus::NoPower => Some("no_power"),
                    ProductionSiteStatus::Working => run.reason.map(WorkshopStall::reason),
                };
                RecipeSiteStatus {
                    id: recipe.id,
                    name: recipe.name,
                    inputs_per_day: recipe_flows(recipe.inputs, run.batches),
                    outputs_per_day: recipe_flows(recipe.outputs, run.batches),
                    produced_per_day: run.produced.clamp(0.0, MAX_STOCK),
                    consumed_per_day: run.consumed.clamp(0.0, MAX_STOCK),
                    stalled_reason,
                }
            })
        } else {
            None
        };
        rows.push(ProductionSiteRow {
            placement_id: id,
            name: placement.map_or_else(|| format!("#{id}"), |placement| placement.name.clone()),
            blueprint_id: placement
                .map_or_else(String::new, |placement| placement.blueprint_id.clone()),
            kind: site.kind,
            workers,
            slots,
            condition,
            condition_factor,
            status,
            reason,
            output_per_worker_day,
            output_per_day,
            produced_per_day,
            lifetime_produced: site.produced.clamp(0.0, MAX_STOCK),
            stock: None,
            stock_tracked: false,
            recipe,
        });
    }

    rows.sort_by(|left, right| {
        (left.placement_id, left.name.as_str(), left.kind.as_str()).cmp(&(
            right.placement_id,
            right.name.as_str(),
            right.kind.as_str(),
        ))
    });
    let recipes = recipe_rows(store, &rows);
    let site_count = rows.len();
    let overflow_sites = site_count.saturating_sub(MAX_PRODUCTION_SITES);
    rows.truncate(MAX_PRODUCTION_SITES);

    let food_consumed = (population as f64 * FOOD_PER_RESIDENT_PER_DAY).min(MAX_STOCK);
    let stockpile = vec![
        stock_row("wood", "Wood", store.stockpile.wood, produced.wood, 0.0),
        stock_row(
            "food",
            "Food",
            store.stockpile.food,
            produced.food,
            food_consumed,
        ),
        stock_row("hides", "Hides", store.stockpile.hides, produced.hides, 0.0),
        materials_row(materials_stock),
    ];

    ProductionOverview {
        open: true,
        empty: site_count == 0,
        site_count,
        overflow_sites,
        working_sites,
        stalled_sites,
        no_worker_sites,
        total_workers,
        total_slots,
        materials_stock,
        stockpile,
        recipes,
        sites: rows,
        supplies,
        waste,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::construction::ConstructionPhase;
    use crate::placement::PlacementRequest;
    use crate::waste::{WasteSiteKind, WasteStore};

    fn placement_request(name: &str, x: f32, slots: u32) -> PlacementRequest {
        PlacementRequest {
            blueprint_id: format!("test:{name}"),
            blueprint_hash: format!("blake3:{name}"),
            blueprint_path: format!("/tmp/{name}.tsbp"),
            name: name.to_string(),
            bounds_m: [6.0, 6.0, 6.0],
            center_x: x,
            center_z: 0.0,
            rotation_deg: 0,
            material_cost: 100.0,
            resident_capacity: 0,
            job_slots: slots,
            solid_voxels: 100,
            structure: None,
        }
    }

    fn harness(
        site_kinds: &[IndustryKind],
    ) -> (
        IndustryStore,
        PlacementStore,
        ConstructionStore,
        CityRuntime,
    ) {
        let mut industry = IndustryStore::new(2026);
        let mut placements = PlacementStore::new(2026);
        let mut construction = ConstructionStore::new(4, 50_000);
        for (index, &kind) in site_kinds.iter().enumerate() {
            let request = placement_request(&format!("Site {index}"), index as f32 * 10.0, 10);
            let placement = placements.place(&request, |_, _| 40).expect("placement");
            construction
                .add_site(placement.id, 100)
                .expect("construction site");
            if let Some(site) = construction.site_mut(placement.id) {
                site.phase = ConstructionPhase::Complete;
                site.completed_at_s = Some(0.0);
            }
            industry
                .add_site(placement.id, kind)
                .expect("industry site");
        }
        let runtime = CityRuntime::new(2026);
        (industry, placements, construction, runtime)
    }

    #[test]
    fn closed_store_keeps_rows_missing_and_never_fabricates_zero() {
        let overview = production_overview(&ProductionInput {
            industry: None,
            placements: None,
            construction: None,
            now_s: 0.0,
            population: None,
            water_supply: None,
            power_supply: None,
            waste: None,
        });
        assert!(!overview.open);
        assert!(overview.empty);
        assert_eq!(overview.site_count, 0);
        assert!(overview.sites.is_empty());
        for row in &overview.stockpile {
            assert!(!row.available);
            assert!(row.missing);
            assert_eq!(row.status, StockpileStatus::Missing);
            assert!(row.amount.is_none());
            assert!(row.produced_per_day.is_none());
            assert!(row.consumed_per_day.is_none());
            assert!(row.net_per_day.is_none());
        }
        assert_eq!(overview.stockpile[0].reason, Some("industry_closed"));
        assert_eq!(overview.stockpile[3].reason, Some("world_closed"));
        assert_eq!(overview.supplies.food_supply, None);
        assert!(overview.waste.is_none());
    }

    #[test]
    fn overview_uses_the_existing_production_and_consumption_formulas() {
        let (mut industry, placements, construction, mut runtime) = harness(&[
            IndustryKind::Lumberjack,
            IndustryKind::Farm,
            IndustryKind::Hunt,
        ]);
        runtime.staffing.insert(1, 2);
        runtime.staffing.insert(2, 3);
        runtime.staffing.insert(3, 4);
        industry.stockpile.wood = 100.0;
        industry.stockpile.food = 50.0;
        industry.stockpile.hides = 10.0;
        industry.food_supply = 0.5;
        industry.sites.get_mut(&1).expect("site").produced = 80.0;
        runtime.households.insert(
            99,
            crate::Household {
                capacity: 20,
                residents: 20,
                workers: 9,
                food: 1.0,
                water: 1.0,
                rest: 1.0,
                commute_m: 0.0,
                commute_time_s: 0.0,
                income_per_day: 0.0,
                home: [0.0, 0.0],
                workplace_id: None,
            },
        );
        let overview = production_overview(&ProductionInput {
            industry: Some(&industry),
            placements: Some(&placements),
            construction: Some(&construction),
            now_s: 0.0,
            population: Some(&runtime),
            water_supply: Some(1.0),
            power_supply: Some(0.5),
            waste: None,
        });
        assert!(overview.open);
        assert!(!overview.empty);
        assert_eq!(overview.site_count, 3);
        assert_eq!(overview.working_sites, 3);
        assert_eq!(overview.overflow_sites, 0);
        assert_eq!(overview.total_workers, 9);
        assert_eq!(overview.total_slots, 30);
        assert_eq!(overview.materials_stock, Some(50_000));
        // Lumberjack 2 workers * 8 * 0.5 power = 8 wood/day.
        // Farm 3 * 12 * 0.5 = 18 food; hunt 4 * 6 * 0.5 = 12 food, 4 hides.
        let wood = overview
            .stockpile
            .iter()
            .find(|row| row.id == "wood")
            .expect("wood");
        assert_eq!(wood.amount, Some(100.0));
        assert_eq!(wood.produced_per_day, Some(8.0));
        assert_eq!(wood.consumed_per_day, Some(0.0));
        assert_eq!(wood.net_per_day, Some(8.0));
        assert_eq!(wood.status, StockpileStatus::Surplus);
        let food = overview
            .stockpile
            .iter()
            .find(|row| row.id == "food")
            .expect("food");
        assert_eq!(food.amount, Some(50.0));
        assert_eq!(food.produced_per_day, Some(30.0));
        assert_eq!(food.consumed_per_day, Some(20.0));
        assert_eq!(food.net_per_day, Some(10.0));
        assert_eq!(food.status, StockpileStatus::Surplus);
        let hides = overview
            .stockpile
            .iter()
            .find(|row| row.id == "hides")
            .expect("hides");
        assert_eq!(hides.produced_per_day, Some(4.0));
        assert_eq!(hides.status, StockpileStatus::Surplus);
        let materials = overview
            .stockpile
            .iter()
            .find(|row| row.id == "materials")
            .expect("materials");
        assert_eq!(materials.amount, Some(50_000.0));
        assert_eq!(materials.status, StockpileStatus::NotModeled);
        assert_eq!(materials.produced_per_day, None);
        let farm = overview
            .sites
            .iter()
            .find(|row| row.placement_id == 2)
            .expect("farm");
        assert_eq!(farm.kind, IndustryKind::Farm);
        assert_eq!(farm.name, "Site 1");
        assert_eq!(farm.workers, 3);
        assert_eq!(farm.slots, Some(10));
        assert_eq!(farm.output_per_worker_day.food, 12.0);
        assert_eq!(farm.output_per_day.food, 18.0);
        assert_eq!(farm.produced_per_day, 18.0);
        assert!(farm.stock.is_none());
        assert!(!farm.stock_tracked);
        assert_eq!(overview.sites[0].lifetime_produced, 80.0);
        assert_eq!(overview.supplies.food_supply, Some(0.5));
        assert_eq!(overview.supplies.water_supply, Some(1.0));
        assert_eq!(overview.supplies.power_supply, Some(0.5));
    }

    #[test]
    fn aged_and_worn_placements_report_live_condition_and_efficiency() {
        let (industry, mut placements, construction, mut runtime) = harness(&[IndustryKind::Farm]);
        runtime.staffing.insert(1, 2);
        let now_s = 10.0 * 365.0 * crate::economy::DAY_SECONDS;
        let overview = production_overview(&ProductionInput {
            industry: Some(&industry),
            placements: Some(&placements),
            construction: Some(&construction),
            now_s,
            population: Some(&runtime),
            water_supply: Some(1.0),
            power_supply: Some(1.0),
            waste: None,
        });
        let farm = overview
            .sites
            .iter()
            .find(|row| row.placement_id == 1)
            .expect("farm");
        let condition = farm.condition.expect("live condition");
        assert!(
            (condition - 0.8).abs() < 0.001,
            "age 10y => 0.8, got {condition}"
        );
        let factor = crate::repair::condition_factor(condition);
        assert!((farm.condition_factor - factor).abs() < 1e-6);
        assert!((farm.output_per_day.food - 2.0 * 12.0 * f64::from(factor)).abs() < 1e-6);

        // A stored worn condition is also read live, not passed through as 1.0.
        if let Some(placement) = placements.placements.first_mut() {
            placement.condition = 0.25;
            placement.condition_at_s = Some(now_s);
        }
        let worn = production_overview(&ProductionInput {
            industry: Some(&industry),
            placements: Some(&placements),
            construction: Some(&construction),
            now_s,
            population: Some(&runtime),
            water_supply: Some(1.0),
            power_supply: Some(1.0),
            waste: None,
        });
        let worn_farm = worn
            .sites
            .iter()
            .find(|row| row.placement_id == 1)
            .expect("farm");
        assert!((worn_farm.condition.expect("condition") - 0.25).abs() < 0.001);
        assert!((worn_farm.condition_factor - 0.4375).abs() < 0.001);
    }

    #[test]
    fn site_statuses_cover_stalled_no_workers_no_power_and_missing() {
        let (industry, mut placements, mut construction, mut runtime) = harness(&[
            IndustryKind::Lumberjack,
            IndustryKind::Farm,
            IndustryKind::Hunt,
            IndustryKind::Farm,
        ]);
        // Site 1 under construction (stalled).
        if let Some(site) = construction.site_mut(1) {
            site.phase = ConstructionPhase::Foundation;
        }
        runtime.staffing.insert(1, 2);
        // Site 2 complete with no workers.
        runtime.staffing.remove(&2);
        // Site 3 complete with workers but no power.
        runtime.staffing.insert(3, 2);
        // Site 4 has no placement record at all.
        placements.placements.retain(|placement| placement.id != 4);
        let overview = production_overview(&ProductionInput {
            industry: Some(&industry),
            placements: Some(&placements),
            construction: Some(&construction),
            now_s: 0.0,
            population: Some(&runtime),
            water_supply: Some(1.0),
            power_supply: Some(0.0),
            waste: None,
        });
        let by_id = |id: u64| {
            overview
                .sites
                .iter()
                .find(|row| row.placement_id == id)
                .expect("site")
        };
        assert_eq!(by_id(1).status, ProductionSiteStatus::Stalled);
        assert_eq!(by_id(1).reason, Some("under_construction"));
        assert_eq!(by_id(2).status, ProductionSiteStatus::NoWorkers);
        assert_eq!(by_id(2).reason, Some("no_workers"));
        assert_eq!(by_id(3).status, ProductionSiteStatus::NoPower);
        assert_eq!(by_id(3).reason, Some("no_power"));
        assert_eq!(by_id(4).status, ProductionSiteStatus::Missing);
        assert_eq!(by_id(4).reason, Some("placement_missing"));
        assert_eq!(by_id(4).name, "#4");
        assert_eq!(by_id(4).slots, None);
        assert_eq!(overview.stalled_sites, 1);
        assert_eq!(overview.no_worker_sites, 1);
        assert_eq!(overview.working_sites, 0);
        // The stalled site still contributes under the exact tick formula
        // (2 workers * 8 * 0 power = 0); production is zero with no power.
        assert_eq!(overview.stockpile[0].produced_per_day, Some(0.0));
    }

    #[test]
    fn site_rows_are_capped_in_stable_id_order_with_overflow() {
        let kinds = vec![IndustryKind::Farm; MAX_PRODUCTION_SITES + 3];
        let (industry, placements, construction, mut runtime) = harness(&kinds);
        // Give every site one worker and full power so totals cover all sites.
        for id in 1..=(MAX_PRODUCTION_SITES as u64 + 3) {
            runtime.staffing.insert(id, 1);
        }
        let overview = production_overview(&ProductionInput {
            industry: Some(&industry),
            placements: Some(&placements),
            construction: Some(&construction),
            now_s: 0.0,
            population: Some(&runtime),
            water_supply: Some(1.0),
            power_supply: Some(1.0),
            waste: None,
        });
        assert_eq!(overview.site_count, MAX_PRODUCTION_SITES + 3);
        assert_eq!(overview.sites.len(), MAX_PRODUCTION_SITES);
        assert_eq!(overview.overflow_sites, 3);
        assert_eq!(overview.sites[0].placement_id, 1);
        assert_eq!(
            overview.sites[MAX_PRODUCTION_SITES - 1].placement_id,
            MAX_PRODUCTION_SITES as u64
        );
        assert_eq!(
            overview.stockpile[1].produced_per_day,
            Some(((MAX_PRODUCTION_SITES + 3) * 12) as f64)
        );
    }

    #[test]
    fn workshop_sites_expose_recipe_status_and_aggregate() {
        fn overview(
            industry: &IndustryStore,
            placements: &PlacementStore,
            construction: &ConstructionStore,
            runtime: &CityRuntime,
        ) -> ProductionOverview {
            production_overview(&ProductionInput {
                industry: Some(industry),
                placements: Some(placements),
                construction: Some(construction),
                now_s: 0.0,
                population: Some(runtime),
                water_supply: Some(1.0),
                power_supply: Some(1.0),
                waste: None,
            })
        }

        let (mut industry, placements, construction, mut runtime) =
            harness(&[IndustryKind::Workshop]);
        industry.stockpile.wood = 100.0;
        runtime.staffing.insert(1, 2);
        let first = overview(&industry, &placements, &construction, &runtime);
        assert_eq!(first.sites.len(), 1);
        let site = &first.sites[0];
        assert_eq!(site.kind, IndustryKind::Workshop);
        assert_eq!(site.status, ProductionSiteStatus::Working);
        let recipe = site.recipe.as_ref().expect("recipe");
        assert_eq!(recipe.id, "planks");
        assert_eq!(recipe.name, "Planks");
        // 2 workers / 0.5 work per batch = 4 batches: 8 wood in, 4 planks out.
        assert!((recipe.consumed_per_day - 8.0).abs() < 1e-9);
        assert!((recipe.produced_per_day - 4.0).abs() < 1e-9);
        assert_eq!(recipe.stalled_reason, None);
        assert_eq!(recipe.inputs_per_day[0].good, "wood");
        assert_eq!(recipe.outputs_per_day[0].good, "planks");
        assert_eq!(first.recipes.len(), 1);
        let row = &first.recipes[0];
        assert_eq!(row.id, "planks");
        assert_eq!(row.sites, 1);
        assert_eq!(row.working_sites, 1);
        assert_eq!(row.stalled_sites, 0);
        assert!((row.produced_per_day - 4.0).abs() < 1e-9);
        assert!((row.consumed_per_day - 8.0).abs() < 1e-9);
        assert_eq!(row.stock[0].good, "planks");
        assert_eq!(row.reason, None);
        let again = overview(&industry, &placements, &construction, &runtime);
        assert_eq!(first.recipes, again.recipes);
        assert_eq!(first.sites, again.sites);

        industry.stockpile.wood = 0.0;
        let stalled = overview(&industry, &placements, &construction, &runtime);
        assert_eq!(
            stalled.sites[0]
                .recipe
                .as_ref()
                .expect("recipe")
                .stalled_reason,
            Some("missing_inputs")
        );
        assert_eq!(stalled.recipes[0].reason, Some("missing_inputs"));
        assert_eq!(stalled.recipes[0].stalled_sites, 1);
        assert_eq!(stalled.recipes[0].working_sites, 0);
        assert_eq!(stalled.recipes[0].produced_per_day, 0.0);
    }

    #[test]
    fn waste_summary_uses_the_existing_report_when_the_store_has_state() {
        let (industry, placements, construction, runtime) = harness(&[IndustryKind::Farm]);
        let mut waste = WasteStore::new(2026);
        waste
            .add_site(1, WasteSiteKind::Recycling, [0.0, 0.0, 0.0])
            .expect("recycling");
        let consumers = [WasteConsumer {
            id: 1,
            center: [0.0, 0.0],
            residents: 4,
            workers: 2,
        }];
        let overview = production_overview(&ProductionInput {
            industry: Some(&industry),
            placements: Some(&placements),
            construction: Some(&construction),
            now_s: 0.0,
            population: Some(&runtime),
            water_supply: Some(1.0),
            power_supply: Some(1.0),
            waste: Some((&waste, &consumers)),
        });
        let summary = overview.waste.expect("waste");
        assert!((summary.generated - 5.0).abs() < 0.001);
        assert_eq!(summary.recycling_capacity, 500.0);
        assert_eq!(summary.blocked_sites, 0);
        let empty_waste = WasteStore::new(2026);
        let none = production_overview(&ProductionInput {
            industry: Some(&industry),
            placements: Some(&placements),
            construction: Some(&construction),
            now_s: 0.0,
            population: Some(&runtime),
            water_supply: None,
            power_supply: None,
            waste: Some((&empty_waste, &consumers)),
        });
        assert!(none.waste.is_none());
        let _ = (placements, construction, runtime);
    }
}
