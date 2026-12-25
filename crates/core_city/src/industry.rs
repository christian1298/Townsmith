//! Primary industries: lumberjacks, farms, hunting lodges, and workshops.
//!
//! Phase 3.4 turns completed workplaces into resource producers. An industry
//! site is a placement id plus a kind; staffing comes from the household
//! runtime, produced goods go into a city stockpile, and residents eat from
//! the food stock. It is deliberately aggregate: one site per placement, no
//! individual workers, vehicles, or storage buildings yet.
//!
//! Workshop sites consume primary goods through the built-in
//! [`Recipe`](crate::recipes::Recipe) table and add processed goods to a small
//! additive stockpile. Their work scales with staffing, power, and structural
//! condition exactly like primary production, and they stall with a named
//! reason when inputs are missing or an output is full.

use std::collections::BTreeMap;
use std::fmt;

use serde::{Deserialize, Serialize};

use crate::recipes::{Good, Recipe};

/// Current industry save format.
pub const INDUSTRY_FORMAT_VERSION: u16 = 1;

/// Seconds in one game day.
pub const DAY_SECONDS: f64 = 86_400.0;

/// Maximum industry sites in one save, a guard against malformed input.
pub const MAX_INDUSTRY_SITES: usize = 10_000;

/// Maximum stockpiled units per resource.
pub const MAX_STOCK: f64 = 1_000_000_000_000.0;

/// Upper bound for one industry step.
pub const MAX_INDUSTRY_TICK_SECONDS: f64 = 86_400.0;

/// Wood produced by one lumberjack worker per game day.
pub const WOOD_PER_LUMBERJACK_WORKER_PER_DAY: f64 = 8.0;

/// Food produced by one farm worker per game day.
pub const FOOD_PER_FARM_WORKER_PER_DAY: f64 = 12.0;

/// Food produced by one hunter worker per game day.
pub const FOOD_PER_HUNTER_WORKER_PER_DAY: f64 = 6.0;

/// Hides produced by one hunter worker per game day.
pub const HIDES_PER_HUNTER_WORKER_PER_DAY: f64 = 2.0;

/// Food eaten by one resident per game day.
pub const FOOD_PER_RESIDENT_PER_DAY: f64 = 1.0;

/// One primary industry or workshop kind.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum IndustryKind {
    /// Fells trees and produces wood.
    Lumberjack,
    /// Grows crops and produces food.
    Farm,
    /// Hunts game for food and hides.
    Hunt,
    /// Processes goods through a built-in recipe.
    Workshop,
}

impl IndustryKind {
    /// Every industry kind, in display order.
    pub const ALL: [Self; 4] = [Self::Lumberjack, Self::Farm, Self::Hunt, Self::Workshop];

    /// Stable lowercase identifier.
    #[must_use]
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Lumberjack => "lumberjack",
            Self::Farm => "farm",
            Self::Hunt => "hunt",
            Self::Workshop => "workshop",
        }
    }

    /// Parse a stable identifier.
    #[must_use]
    pub fn parse(value: &str) -> Option<Self> {
        match value.trim().to_ascii_lowercase().as_str() {
            "lumberjack" | "lumberyard" | "woodcutter" => Some(Self::Lumberjack),
            "farm" | "farmer" => Some(Self::Farm),
            "hunt" | "hunter" | "hunting_lodge" => Some(Self::Hunt),
            "workshop" | "crafter" | "craft" => Some(Self::Workshop),
            _ => None,
        }
    }

    /// `(wood, food, hides)` produced by one worker per game day.
    #[must_use]
    pub fn output_per_worker_day(self) -> (f64, f64, f64) {
        match self {
            Self::Lumberjack => (WOOD_PER_LUMBERJACK_WORKER_PER_DAY, 0.0, 0.0),
            Self::Farm => (0.0, FOOD_PER_FARM_WORKER_PER_DAY, 0.0),
            Self::Hunt => (
                0.0,
                FOOD_PER_HUNTER_WORKER_PER_DAY,
                HIDES_PER_HUNTER_WORKER_PER_DAY,
            ),
            Self::Workshop => (0.0, 0.0, 0.0),
        }
    }

    /// Whether this kind runs a workshop recipe instead of primary output.
    #[must_use]
    pub const fn is_workshop(self) -> bool {
        matches!(self, Self::Workshop)
    }
}

/// A quantity of each primary resource.
#[derive(Debug, Clone, Copy, PartialEq, Default, Serialize, Deserialize)]
pub struct Stockpile {
    /// Timber available for construction and trade.
    #[serde(default)]
    pub wood: f64,
    /// Food available for residents.
    #[serde(default)]
    pub food: f64,
    /// Hides available for future crafting.
    #[serde(default)]
    pub hides: f64,
}

/// One industry site on a completed or planned placement.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct IndustrySite {
    /// Industry kind.
    pub kind: IndustryKind,
    /// Lifetime combined output from this site in mixed resource units
    /// (wood + food + hides + processed goods). Informational only.
    #[serde(default)]
    pub produced: f64,
    /// Built-in recipe id for workshop sites.
    ///
    /// Absent on old saves and primary sites, so serializing an unchanged
    /// legacy store stays byte-identical.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub recipe: Option<String>,
}

impl IndustrySite {
    /// The built-in recipe for a workshop site, if any.
    #[must_use]
    pub fn recipe(&self) -> Option<Recipe> {
        self.recipe.as_deref().and_then(Recipe::by_id)
    }
}

/// Deterministic primary-industry runtime.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct IndustryStore {
    /// Save format version.
    pub format_version: u16,
    /// World seed this store belongs to.
    pub seed: u64,
    /// Sites keyed by placement id.
    pub sites: BTreeMap<u64, IndustrySite>,
    /// Current city stockpile.
    #[serde(default)]
    pub stockpile: Stockpile,
    /// Lifetime city production.
    #[serde(default)]
    pub produced_total: Stockpile,
    /// Food satisfaction supplied to households, 0..=1.
    #[serde(default)]
    pub food_supply: f32,
    /// Processed goods from workshop recipes, keyed by stable good id.
    ///
    /// Additive and skipped when empty, so old saves stay byte-identical.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub processed: BTreeMap<String, f64>,
}

impl IndustryStore {
    /// Create an empty industry store for a seed.
    #[must_use]
    pub fn new(seed: u64) -> Self {
        Self {
            format_version: INDUSTRY_FORMAT_VERSION,
            seed,
            sites: BTreeMap::new(),
            stockpile: Stockpile::default(),
            produced_total: Stockpile::default(),
            food_supply: 0.0,
            processed: BTreeMap::new(),
        }
    }

    /// Number of industry sites.
    #[must_use]
    pub fn site_count(&self) -> usize {
        self.sites.len()
    }

    /// One site by placement id.
    #[must_use]
    pub fn site(&self, placement_id: u64) -> Option<&IndustrySite> {
        self.sites.get(&placement_id)
    }

    /// Add or replace an industry site. Replacing keeps the stockpile.
    ///
    /// A workshop site gets the default recipe; use
    /// [`Self::add_workshop_site`] to choose another built-in recipe.
    pub fn add_site(&mut self, placement_id: u64, kind: IndustryKind) -> Result<(), IndustryError> {
        let recipe = kind
            .is_workshop()
            .then(|| Recipe::default_for_workshop().id.to_string());
        self.insert_site(placement_id, kind, recipe)
    }

    /// Add or replace a workshop site with an explicit built-in recipe.
    pub fn add_workshop_site(
        &mut self,
        placement_id: u64,
        recipe_id: &str,
    ) -> Result<(), IndustryError> {
        let recipe =
            Recipe::by_id(recipe_id).ok_or(IndustryError::Invalid("unknown workshop recipe"))?;
        if !recipe.workshop {
            return Err(IndustryError::Invalid("recipe does not need a workshop"));
        }
        self.insert_site(
            placement_id,
            IndustryKind::Workshop,
            Some(recipe.id.to_string()),
        )
    }

    /// Switch a workshop site to another built-in recipe.
    pub fn set_recipe(&mut self, placement_id: u64, recipe_id: &str) -> Result<(), IndustryError> {
        let recipe =
            Recipe::by_id(recipe_id).ok_or(IndustryError::Invalid("unknown workshop recipe"))?;
        if !recipe.workshop {
            return Err(IndustryError::Invalid("recipe does not need a workshop"));
        }
        let Some(site) = self.sites.get_mut(&placement_id) else {
            return Err(IndustryError::Invalid("workshop site is missing"));
        };
        if !site.kind.is_workshop() {
            return Err(IndustryError::Invalid("site is not a workshop"));
        }
        site.recipe = Some(recipe.id.to_string());
        Ok(())
    }

    fn insert_site(
        &mut self,
        placement_id: u64,
        kind: IndustryKind,
        recipe: Option<String>,
    ) -> Result<(), IndustryError> {
        if placement_id > i64::MAX as u64 {
            return Err(IndustryError::Invalid("site id is above i64::MAX"));
        }
        if !self.sites.contains_key(&placement_id) && self.sites.len() >= MAX_INDUSTRY_SITES {
            return Err(IndustryError::TooManySites(self.sites.len()));
        }
        self.sites.insert(
            placement_id,
            IndustrySite {
                kind,
                produced: 0.0,
                recipe,
            },
        );
        Ok(())
    }

    /// Remove one site.
    pub fn remove_site(&mut self, placement_id: u64) -> bool {
        self.sites.remove(&placement_id).is_some()
    }

    /// Current amount of one good in the city stockpile.
    #[must_use]
    pub fn good(&self, good: Good) -> f64 {
        match good {
            Good::Wood => self.stockpile.wood,
            Good::Food => self.stockpile.food,
            Good::Hides => self.stockpile.hides,
            Good::Planks | Good::Clothing => self.processed.get(good.id()).copied().unwrap_or(0.0),
        }
    }

    /// Add one good, capped at [`MAX_STOCK`].
    pub fn add_good(&mut self, good: Good, amount: f64) {
        if !amount.is_finite() || amount <= 0.0 {
            return;
        }
        let next = (self.good(good) + amount).min(MAX_STOCK);
        self.set_good(good, next);
    }

    /// Remove up to `amount` of one good and return what was removed.
    pub fn take_good(&mut self, good: Good, amount: f64) -> f64 {
        if !amount.is_finite() || amount <= 0.0 {
            return 0.0;
        }
        let available = self.good(good).max(0.0);
        let taken = amount.min(available);
        self.set_good(good, (available - taken).max(0.0));
        taken
    }

    fn set_good(&mut self, good: Good, value: f64) {
        let value = if value.is_finite() {
            value.clamp(0.0, MAX_STOCK)
        } else {
            0.0
        };
        match good {
            Good::Wood => self.stockpile.wood = value,
            Good::Food => self.stockpile.food = value,
            Good::Hides => self.stockpile.hides = value,
            Good::Planks | Good::Clothing => {
                if value > 0.0 {
                    self.processed.insert(good.id().to_string(), value);
                } else {
                    self.processed.remove(good.id());
                }
            }
        }
    }

    /// Remove every site and reset stocks and production.
    pub fn clear(&mut self) {
        self.sites.clear();
        self.stockpile = Stockpile::default();
        self.produced_total = Stockpile::default();
        self.food_supply = 0.0;
        self.processed.clear();
    }

    /// Advance production and food consumption by `dt_s` seconds.
    ///
    /// `staffing` is the per-workplace worker count from the household
    /// runtime. Production happens before residents eat, so a harvest in the
    /// same tick can feed the city.
    pub fn tick(
        &mut self,
        dt_s: f64,
        staffing: &BTreeMap<u64, u32>,
        population: u64,
    ) -> IndustryTick {
        self.tick_with_power(dt_s, staffing, population, 1.0)
    }

    /// Advance production and food consumption with a power service share.
    ///
    /// `power_supply` is 0..=1. Production scales with it; residents eat at
    /// the full rate even during a power outage.
    pub fn tick_with_power(
        &mut self,
        dt_s: f64,
        staffing: &BTreeMap<u64, u32>,
        population: u64,
        power_supply: f32,
    ) -> IndustryTick {
        self.tick_with_power_and_conditions(
            dt_s,
            staffing,
            population,
            power_supply,
            &BTreeMap::new(),
        )
    }

    /// Advance production with a power share and per-site structural
    /// condition.
    ///
    /// `conditions` maps placement id to live condition (`0.0..=1.0`). Each
    /// site's production scales by [`condition_factor`](crate::repair::condition_factor):
    /// pristine or missing entries are exactly `1.0`, while wear lowers output
    /// monotonically to the quarter floor. Residents still eat at the full
    /// rate, and a missing site never fails the tick.
    ///
    /// A zero, negative, or non-finite `dt_s` is a deterministic no-op: the
    /// store keeps its stockpile, production totals, cached `food_supply`, and
    /// checksum unchanged, and the returned tick reports the cached supply.
    pub fn tick_with_power_and_conditions(
        &mut self,
        dt_s: f64,
        staffing: &BTreeMap<u64, u32>,
        population: u64,
        power_supply: f32,
        conditions: &BTreeMap<u64, f32>,
    ) -> IndustryTick {
        let power = if power_supply.is_finite() {
            power_supply.clamp(0.0, 1.0)
        } else {
            0.0
        };
        if !dt_s.is_finite() || dt_s <= 0.0 {
            return IndustryTick {
                food_supply: self.food_supply,
                power_supply: power,
                stockpile: self.stockpile,
                ..IndustryTick::default()
            };
        }
        let dt = dt_s.clamp(0.0, MAX_INDUSTRY_TICK_SECONDS);
        let days = dt / DAY_SECONDS;
        let mut wood = 0.0;
        let mut food = 0.0;
        let mut hides = 0.0;
        let mut workers = 0_u64;
        for (&id, site) in &mut self.sites {
            let staffed = staffing.get(&id).copied().unwrap_or(0).min(1_000_000);
            if staffed == 0 {
                continue;
            }
            workers += u64::from(staffed);
            let (site_wood, site_food, site_hides) = site.kind.output_per_worker_day();
            let efficiency = conditions.get(&id).map_or(1.0, |condition| {
                let factor = f64::from(crate::repair::condition_factor(*condition));
                if factor >= 1.0 {
                    1.0
                } else {
                    factor
                }
            });
            let worker_days = f64::from(staffed) * days * f64::from(power);
            let output_days = if efficiency >= 1.0 {
                worker_days
            } else {
                worker_days * efficiency
            };
            wood += site_wood * output_days;
            food += site_food * output_days;
            hides += site_hides * output_days;
            site.produced = (site.produced
                + site_wood * output_days
                + site_food * output_days
                + site_hides * output_days)
                .min(MAX_STOCK);
        }
        self.stockpile.wood = (self.stockpile.wood + wood).min(MAX_STOCK);
        self.stockpile.food = (self.stockpile.food + food).min(MAX_STOCK);
        self.stockpile.hides = (self.stockpile.hides + hides).min(MAX_STOCK);
        self.produced_total.wood = (self.produced_total.wood + wood).min(MAX_STOCK);
        self.produced_total.food = (self.produced_total.food + food).min(MAX_STOCK);
        self.produced_total.hides = (self.produced_total.hides + hides).min(MAX_STOCK);

        // Workshops run after primary production, so a harvest in the same
        // tick can feed a recipe. Site ids iterate ascending, so shared input
        // consumption is deterministic.
        let mut workshop_batches = 0.0;
        let mut workshop_produced = 0.0;
        let mut workshop_consumed = 0.0;
        let workshop_ids: Vec<u64> = self
            .sites
            .iter()
            .filter(|(_, site)| site.kind.is_workshop())
            .map(|(&id, _)| id)
            .collect();
        for id in workshop_ids {
            let staffed = staffing.get(&id).copied().unwrap_or(0).min(1_000_000);
            let Some(recipe) = self.sites.get(&id).and_then(IndustrySite::recipe) else {
                continue;
            };
            let efficiency = conditions.get(&id).map_or(1.0, |condition| {
                let factor = f64::from(crate::repair::condition_factor(*condition));
                if factor >= 1.0 {
                    1.0
                } else {
                    factor
                }
            });
            let run = self.workshop_run(recipe, staffed, days, f64::from(power), efficiency);
            if run.batches <= 0.0 {
                continue;
            }
            for input in recipe.inputs {
                self.take_good(input.good, input.amount * run.batches);
            }
            for output in recipe.outputs {
                self.add_good(output.good, output.amount * run.batches);
            }
            if let Some(site) = self.sites.get_mut(&id) {
                site.produced = (site.produced + run.produced).min(MAX_STOCK);
            }
            workshop_batches += run.batches;
            workshop_produced += run.produced;
            workshop_consumed += run.consumed;
        }

        let demand = population as f64 * FOOD_PER_RESIDENT_PER_DAY * days;
        let consumed = demand.min(self.stockpile.food).max(0.0);
        self.stockpile.food -= consumed;
        self.food_supply = if demand > 0.0 {
            (consumed / demand).clamp(0.0, 1.0) as f32
        } else if self.stockpile.food > 0.0 {
            1.0
        } else {
            0.0
        };

        IndustryTick {
            wood,
            food,
            hides,
            food_consumed: consumed,
            food_supply: self.food_supply,
            power_supply: power,
            workers,
            stockpile: self.stockpile,
            workshop_batches,
            workshop_produced,
            workshop_consumed,
        }
    }

    /// Deterministic workshop capacity and stock limits for one site.
    ///
    /// `days` is the tick length in game days, `power` and `efficiency` are
    /// `0..=1` shares. Batches are limited by worker-days, available inputs,
    /// and remaining output headroom, so a run never underflows an input or
    /// exceeds [`MAX_STOCK`] on an output.
    #[must_use]
    pub fn workshop_run(
        &self,
        recipe: Recipe,
        workers: u32,
        days: f64,
        power: f64,
        efficiency: f64,
    ) -> WorkshopRun {
        let workers = workers.min(1_000_000);
        let power = if power.is_finite() {
            power.clamp(0.0, 1.0)
        } else {
            0.0
        };
        let efficiency = if efficiency.is_finite() {
            efficiency.clamp(0.0, 1.0)
        } else {
            0.0
        };
        let days = if days.is_finite() && days > 0.0 {
            days.clamp(0.0, 1.0)
        } else {
            0.0
        };
        let capacity = if recipe.work_per_unit > 0.0 {
            f64::from(workers) * days * power * efficiency / recipe.work_per_unit
        } else {
            0.0
        };
        let mut input_batches = f64::INFINITY;
        for input in recipe.inputs {
            if input.amount <= 0.0 {
                continue;
            }
            input_batches = input_batches.min(self.good(input.good).max(0.0) / input.amount);
        }
        let mut output_batches = f64::INFINITY;
        for output in recipe.outputs {
            if output.amount <= 0.0 {
                continue;
            }
            output_batches =
                output_batches.min((MAX_STOCK - self.good(output.good)).max(0.0) / output.amount);
        }
        let batches = capacity.min(input_batches).min(output_batches).max(0.0);
        let reason = if workers == 0 {
            Some(WorkshopStall::NoWorkers)
        } else if power <= 0.0 {
            Some(WorkshopStall::NoPower)
        } else if batches <= 0.0 {
            if input_batches <= output_batches {
                Some(WorkshopStall::MissingInputs)
            } else {
                Some(WorkshopStall::OutputFull)
            }
        } else {
            None
        };
        WorkshopRun {
            recipe_id: recipe.id,
            batches,
            capacity_batches: capacity,
            input_batches,
            output_batches,
            consumed: batches * recipe.input_units(),
            produced: batches * recipe.output_units(),
            reason,
        }
    }

    /// Serialize as pretty JSON.
    pub fn to_json_pretty(&self) -> Result<String, IndustryError> {
        Ok(serde_json::to_string_pretty(self)?)
    }

    /// Parse and validate an industry save.
    pub fn from_json(json: &str) -> Result<Self, IndustryError> {
        let store: Self = serde_json::from_str(json)?;
        store.validate()?;
        Ok(store)
    }

    /// Validate all ranges and state invariants.
    pub fn validate(&self) -> Result<(), IndustryError> {
        if self.format_version != INDUSTRY_FORMAT_VERSION {
            return Err(IndustryError::UnsupportedVersion(self.format_version));
        }
        if self.sites.len() > MAX_INDUSTRY_SITES {
            return Err(IndustryError::TooManySites(self.sites.len()));
        }
        if !self.food_supply.is_finite() || !(0.0..=1.0).contains(&self.food_supply) {
            return Err(IndustryError::Invalid("food supply is out of range"));
        }
        for stock in [self.stockpile, self.produced_total] {
            for (name, value) in [
                ("wood", stock.wood),
                ("food", stock.food),
                ("hides", stock.hides),
            ] {
                if !value.is_finite() || !(0.0..=MAX_STOCK).contains(&value) {
                    return Err(IndustryError::Invalid(name));
                }
            }
        }
        for (&id, site) in &self.sites {
            if id > i64::MAX as u64 {
                return Err(IndustryError::Invalid("site id is above i64::MAX"));
            }
            if !site.produced.is_finite() || !(0.0..=MAX_STOCK).contains(&site.produced) {
                return Err(IndustryError::Invalid("site production"));
            }
            match (&site.recipe, site.kind) {
                (Some(recipe_id), IndustryKind::Workshop) => {
                    if Recipe::by_id(recipe_id).is_none() {
                        return Err(IndustryError::Invalid("unknown workshop recipe"));
                    }
                }
                (Some(_), _) => return Err(IndustryError::Invalid("recipe on non-workshop site")),
                (None, IndustryKind::Workshop) => {
                    return Err(IndustryError::Invalid("workshop recipe missing"));
                }
                (None, _) => {}
            }
        }
        if self.processed.len() > crate::recipes::MAX_PROCESSED_GOODS {
            return Err(IndustryError::Invalid("too many processed goods"));
        }
        for (good, value) in &self.processed {
            let Some(good) = Good::parse(good) else {
                return Err(IndustryError::Invalid("unknown processed good"));
            };
            if !good.is_processed() {
                return Err(IndustryError::Invalid("processed good is not processed"));
            }
            if !value.is_finite() || !(0.0..=MAX_STOCK).contains(value) {
                return Err(IndustryError::Invalid("processed stock"));
            }
        }
        Ok(())
    }

    /// FNV-1a checksum over the compact JSON.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let json = serde_json::to_vec(self).expect("industry always serializes");
        let mut hash = 0xcbf2_9ce4_8422_2325_u64;
        for byte in json {
            hash ^= u64::from(byte);
            hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
        }
        hash
    }
}

/// Result of one industry tick.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct IndustryTick {
    /// Wood produced this tick.
    pub wood: f64,
    /// Food produced this tick.
    pub food: f64,
    /// Hides produced this tick.
    pub hides: f64,
    /// Food eaten by residents this tick.
    pub food_consumed: f64,
    /// Food satisfaction supplied to households, 0..=1.
    pub food_supply: f32,
    /// Power service share used this tick, 0..=1.
    pub power_supply: f32,
    /// Staffed industry workers this tick.
    pub workers: u64,
    /// Stockpile after the tick.
    pub stockpile: Stockpile,
    /// Recipe batches completed by all workshops this tick.
    pub workshop_batches: f64,
    /// Processed goods produced by workshops this tick.
    pub workshop_produced: f64,
    /// Primary goods consumed by workshops this tick.
    pub workshop_consumed: f64,
}

/// Why a workshop could not run at full capacity.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WorkshopStall {
    /// No workers are assigned to the site.
    NoWorkers,
    /// Workers are assigned, but the utility power share is zero.
    NoPower,
    /// One or more recipe inputs are missing.
    MissingInputs,
    /// One or more recipe outputs are at [`MAX_STOCK`].
    OutputFull,
}

impl WorkshopStall {
    /// Stable lowercase code used by the bridge and tests.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::NoWorkers => "no_workers",
            Self::NoPower => "no_power",
            Self::MissingInputs => "missing_inputs",
            Self::OutputFull => "output_full",
        }
    }

    /// Localization reason code.
    #[must_use]
    pub const fn reason(self) -> &'static str {
        match self {
            Self::NoWorkers => "no_workers",
            Self::NoPower => "no_power",
            Self::MissingInputs => "missing_inputs",
            Self::OutputFull => "output_full",
        }
    }
}

/// Deterministic result of one workshop evaluation.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct WorkshopRun {
    /// Recipe id.
    pub recipe_id: &'static str,
    /// Batches that can run now.
    pub batches: f64,
    /// Batches allowed by worker-days.
    pub capacity_batches: f64,
    /// Batches allowed by available inputs.
    pub input_batches: f64,
    /// Batches allowed by remaining output headroom.
    pub output_batches: f64,
    /// Input units consumed.
    pub consumed: f64,
    /// Output units produced.
    pub produced: f64,
    /// Stall reason when nothing can run.
    pub reason: Option<WorkshopStall>,
}

/// Errors returned by the industry store.
#[derive(Debug)]
pub enum IndustryError {
    /// JSON parse/serialize error.
    Json(serde_json::Error),
    /// Unsupported save version.
    UnsupportedVersion(u16),
    /// A range or state invariant failed.
    Invalid(&'static str),
    /// Too many industry sites for one save.
    TooManySites(usize),
}

impl fmt::Display for IndustryError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Json(error) => write!(formatter, "industry JSON error: {error}"),
            Self::UnsupportedVersion(version) => {
                write!(formatter, "unsupported industry version {version}")
            }
            Self::Invalid(message) => write!(formatter, "invalid industry: {message}"),
            Self::TooManySites(count) => write!(
                formatter,
                "industry has {count} sites; limit is {MAX_INDUSTRY_SITES}"
            ),
        }
    }
}

impl std::error::Error for IndustryError {}

impl From<serde_json::Error> for IndustryError {
    fn from(error: serde_json::Error) -> Self {
        Self::Json(error)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn staffing(entries: &[(u64, u32)]) -> BTreeMap<u64, u32> {
        entries.iter().copied().collect()
    }

    #[test]
    fn new_store_is_empty() {
        let store = IndustryStore::new(2026);
        assert_eq!(store.site_count(), 0);
        assert_eq!(store.stockpile, Stockpile::default());
        assert_eq!(store.food_supply, 0.0);
    }

    #[test]
    fn each_kind_produces_its_expected_resource() {
        let mut store = IndustryStore::new(2026);
        store.add_site(1, IndustryKind::Lumberjack).expect("site");
        store.add_site(2, IndustryKind::Farm).expect("site");
        store.add_site(3, IndustryKind::Hunt).expect("site");
        let tick = store.tick(DAY_SECONDS, &staffing(&[(1, 2), (2, 3), (3, 4)]), 0);
        assert!((tick.wood - 16.0).abs() < 0.001);
        assert!((tick.food - 60.0).abs() < 0.001);
        assert!((tick.hides - 8.0).abs() < 0.001);
        assert_eq!(tick.workers, 9);
        assert!((store.stockpile.wood - 16.0).abs() < 0.001);
        assert!((store.stockpile.food - 60.0).abs() < 0.001);
        assert!((store.stockpile.hides - 8.0).abs() < 0.001);
    }

    #[test]
    fn production_scales_with_time_and_staffing() {
        let mut store = IndustryStore::new(2026);
        store.add_site(1, IndustryKind::Farm).expect("site");
        let half_day = store.tick(DAY_SECONDS / 2.0, &staffing(&[(1, 10)]), 0);
        assert!((half_day.food - 60.0).abs() < 0.001);
        let quarter_day = store.tick(DAY_SECONDS / 4.0, &staffing(&[(1, 20)]), 0);
        assert!((quarter_day.food - 60.0).abs() < 0.001);
    }

    #[test]
    fn residents_eat_and_full_supply_is_reported() {
        let mut store = IndustryStore::new(2026);
        store.add_site(1, IndustryKind::Farm).expect("site");
        let tick = store.tick(DAY_SECONDS, &staffing(&[(1, 50)]), 100);
        assert!((tick.food - 600.0).abs() < 0.001);
        assert!((tick.food_consumed - 100.0).abs() < 0.001);
        assert!((tick.food_supply - 1.0).abs() < 0.001);
        assert!((store.stockpile.food - 500.0).abs() < 0.001);
    }

    #[test]
    fn a_shortage_reports_a_partial_supply_ratio() {
        let mut store = IndustryStore::new(2026);
        store.stockpile.food = 25.0;
        let tick = store.tick(DAY_SECONDS, &BTreeMap::new(), 100);
        assert!((tick.food_consumed - 25.0).abs() < 0.001);
        assert!((tick.food_supply - 0.25).abs() < 0.001);
        assert_eq!(store.stockpile.food, 0.0);
    }

    #[test]
    fn an_empty_stock_with_no_population_reports_no_supply() {
        let mut store = IndustryStore::new(2026);
        let tick = store.tick(DAY_SECONDS, &BTreeMap::new(), 0);
        assert_eq!(tick.food_supply, 0.0);
    }

    #[test]
    fn no_population_needs_no_food() {
        let mut store = IndustryStore::new(2026);
        store.stockpile.food = 10.0;
        let tick = store.tick(DAY_SECONDS, &BTreeMap::new(), 0);
        assert_eq!(tick.food_consumed, 0.0);
        assert_eq!(tick.food_supply, 1.0);
        assert_eq!(store.stockpile.food, 10.0);
    }

    #[test]
    fn remove_and_clear_are_deterministic() {
        let mut store = IndustryStore::new(2026);
        store.add_site(1, IndustryKind::Farm).expect("site");
        store.add_site(2, IndustryKind::Hunt).expect("site");
        assert!(store.remove_site(1));
        assert!(!store.remove_site(1));
        assert_eq!(store.site_count(), 1);
        store.clear();
        assert_eq!(store.site_count(), 0);
        assert_eq!(store.stockpile, Stockpile::default());
        assert_eq!(store.food_supply, 0.0);
    }

    #[test]
    fn json_round_trip_and_checksum() {
        let mut store = IndustryStore::new(2026);
        store.add_site(1, IndustryKind::Farm).expect("site");
        store.tick(DAY_SECONDS, &staffing(&[(1, 10)]), 20);
        let json = store.to_json_pretty().expect("json");
        let decoded = IndustryStore::from_json(&json).expect("decode");
        assert_eq!(decoded, store);
        assert_eq!(decoded.checksum(), store.checksum());
    }

    #[test]
    fn power_limits_production() {
        let mut store = IndustryStore::new(2026);
        store.add_site(1, IndustryKind::Farm).expect("site");
        let staffing = staffing(&[(1, 1)]);
        let half = store.tick_with_power(DAY_SECONDS, &staffing, 0, 0.5);
        assert!((half.food - 6.0).abs() < 0.001);
        assert_eq!(half.power_supply, 0.5);
        let full = store.tick_with_power(DAY_SECONDS, &staffing, 0, 1.0);
        assert!((full.food - 12.0).abs() < 0.001);
    }

    #[test]
    fn a_power_outage_stalls_production_but_not_eating() {
        let mut store = IndustryStore::new(2026);
        store.add_site(1, IndustryKind::Farm).expect("site");
        store.stockpile.food = 10.0;
        let staffing = staffing(&[(1, 1)]);
        let tick = store.tick_with_power(DAY_SECONDS, &staffing, 2, 0.0);
        assert_eq!(tick.food, 0.0);
        assert_eq!(tick.food_consumed, 2.0);
        assert_eq!(store.stockpile.food, 8.0);
        assert_eq!(store.food_supply, 1.0);
    }

    #[test]
    fn zero_and_non_finite_ticks_preserve_cached_food_supply() {
        let mut store = IndustryStore::new(2026);
        store.add_site(1, IndustryKind::Farm).expect("site");
        store.stockpile.food = 25.0;
        let partial = store.tick(DAY_SECONDS, &BTreeMap::new(), 100);
        assert!((partial.food_supply - 0.25).abs() < 0.001);
        assert_eq!(store.food_supply, partial.food_supply);
        let before = store.clone();
        let checksum = store.checksum();
        let staffing = staffing(&[(1, 10)]);

        for dt in [0.0, -1.0, f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
            let tick = store.tick(dt, &staffing, 100);
            assert_eq!(store, before, "dt={dt} must not mutate the store");
            assert_eq!(store.checksum(), checksum, "dt={dt} must keep checksum");
            assert_eq!(tick.food_supply, 0.25, "dt={dt} keeps cached supply");
            assert_eq!(tick.food, 0.0);
            assert_eq!(tick.food_consumed, 0.0);
            assert_eq!(tick.stockpile, before.stockpile);
        }
    }

    #[test]
    fn invalid_stock_is_rejected() {
        let mut store = IndustryStore::new(2026);
        store.stockpile.wood = f64::NAN;
        assert!(store.validate().is_err());
        let mut store = IndustryStore::new(2026);
        store.food_supply = 2.0;
        assert!(store.validate().is_err());
    }

    #[test]
    fn kind_identifiers_parse_and_round_trip() {
        for kind in IndustryKind::ALL {
            assert_eq!(IndustryKind::parse(kind.as_str()), Some(kind));
        }
        assert_eq!(IndustryKind::parse(" Farmer "), Some(IndustryKind::Farm));
        assert_eq!(IndustryKind::parse("mine"), None);
    }

    #[test]
    fn pristine_or_missing_conditions_match_legacy_production() {
        let staffing = staffing(&[(1, 2), (2, 3)]);
        let mut legacy = IndustryStore::new(2026);
        legacy.add_site(1, IndustryKind::Farm).expect("site");
        legacy.add_site(2, IndustryKind::Hunt).expect("site");
        let mut conditioned = IndustryStore::new(2026);
        conditioned.add_site(1, IndustryKind::Farm).expect("site");
        conditioned.add_site(2, IndustryKind::Hunt).expect("site");
        let left = legacy.tick_with_power(DAY_SECONDS, &staffing, 0, 1.0);
        let right = conditioned.tick_with_power_and_conditions(
            DAY_SECONDS,
            &staffing,
            0,
            1.0,
            &BTreeMap::from([(1, 1.0), (2, 2.0)]),
        );
        assert_eq!(left, right);
        assert_eq!(legacy.checksum(), conditioned.checksum());
    }

    #[test]
    fn worn_industry_sites_produce_less_but_workers_still_count() {
        let staffing = staffing(&[(1, 2)]);
        let mut pristine = IndustryStore::new(2026);
        pristine.add_site(1, IndustryKind::Farm).expect("site");
        let full = pristine.tick_with_power(DAY_SECONDS, &staffing, 0, 1.0);
        let mut worn = IndustryStore::new(2026);
        worn.add_site(1, IndustryKind::Farm).expect("site");
        let half = worn.tick_with_power_and_conditions(
            DAY_SECONDS,
            &staffing,
            0,
            1.0,
            &BTreeMap::from([(1, 0.5)]),
        );
        assert!((half.food - full.food * 0.625).abs() < 1e-6);
        assert_eq!(half.workers, full.workers);
        let mut floor = IndustryStore::new(2026);
        floor.add_site(1, IndustryKind::Farm).expect("site");
        let worn_out = floor.tick_with_power_and_conditions(
            DAY_SECONDS,
            &staffing,
            0,
            1.0,
            &BTreeMap::from([(1, 0.0)]),
        );
        assert!((worn_out.food - full.food * 0.25).abs() < 1e-6);
    }

    #[test]
    fn workshop_consumes_inputs_and_produces_outputs() {
        let mut store = IndustryStore::new(2026);
        store.stockpile.wood = 100.0;
        store.add_workshop_site(1, "planks").expect("workshop site");
        let tick = store.tick(DAY_SECONDS, &staffing(&[(1, 1)]), 0);
        // One worker-day / 0.5 work per unit = 2 batches.
        assert!((tick.workshop_batches - 2.0).abs() < 1e-9);
        assert!((tick.workshop_consumed - 4.0).abs() < 1e-9);
        assert!((tick.workshop_produced - 2.0).abs() < 1e-9);
        assert!((store.stockpile.wood - 96.0).abs() < 1e-9);
        assert!((store.good(Good::Planks) - 2.0).abs() < 1e-9);
        assert!((store.sites[&1].produced - 2.0).abs() < 1e-9);
    }

    #[test]
    fn workshop_stalls_with_a_named_reason_without_inputs() {
        let mut store = IndustryStore::new(2026);
        store.add_workshop_site(1, "planks").expect("workshop site");
        let run = store.workshop_run(Recipe::PLANKS, 4, 1.0, 1.0, 1.0);
        assert_eq!(run.batches, 0.0);
        assert_eq!(run.reason, Some(WorkshopStall::MissingInputs));
        assert_eq!(
            run.reason.map(WorkshopStall::reason),
            Some("missing_inputs")
        );
        let tick = store.tick(DAY_SECONDS, &staffing(&[(1, 4)]), 0);
        assert_eq!(tick.workshop_batches, 0.0);
        assert!((store.good(Good::Planks)).abs() < 1e-9);
        assert!((store.stockpile.wood).abs() < 1e-9);
    }

    #[test]
    fn workshop_never_overflows_an_output_cap() {
        let mut store = IndustryStore::new(2026);
        store.stockpile.wood = MAX_STOCK;
        store
            .processed
            .insert("planks".to_string(), MAX_STOCK - 1.0);
        store.add_workshop_site(1, "planks").expect("workshop site");
        let run = store.workshop_run(Recipe::PLANKS, 10, 1.0, 1.0, 1.0);
        assert!((run.batches - 1.0).abs() < 1e-9);
        assert_eq!(run.reason, None);
        store.tick(DAY_SECONDS, &staffing(&[(1, 10)]), 0);
        assert_eq!(store.good(Good::Planks), MAX_STOCK);
        assert!(store.good(Good::Planks) <= MAX_STOCK);
        let full = store.workshop_run(Recipe::PLANKS, 10, 1.0, 1.0, 1.0);
        assert_eq!(full.batches, 0.0);
        assert_eq!(full.reason, Some(WorkshopStall::OutputFull));
    }

    #[test]
    fn workshop_scales_with_workers_power_and_condition() {
        let mut store = IndustryStore::new(2026);
        store.stockpile.wood = 1_000.0;
        store.add_workshop_site(1, "planks").expect("workshop site");
        let full = store.workshop_run(Recipe::PLANKS, 4, 1.0, 1.0, 1.0);
        assert!((full.batches - 8.0).abs() < 1e-9);
        let half_workers = store.workshop_run(Recipe::PLANKS, 2, 1.0, 1.0, 1.0);
        assert!((half_workers.batches - 4.0).abs() < 1e-9);
        let half_power = store.workshop_run(Recipe::PLANKS, 4, 1.0, 0.5, 1.0);
        assert!((half_power.batches - 4.0).abs() < 1e-9);
        let half_condition = store.workshop_run(Recipe::PLANKS, 4, 1.0, 1.0, 0.625);
        assert!((half_condition.batches - 5.0).abs() < 1e-9);
        let half_day = store.workshop_run(Recipe::PLANKS, 4, 0.5, 1.0, 1.0);
        assert!((half_day.batches - 4.0).abs() < 1e-9);
        let no_power = store.workshop_run(Recipe::PLANKS, 4, 1.0, 0.0, 1.0);
        assert_eq!(no_power.batches, 0.0);
        assert_eq!(no_power.reason, Some(WorkshopStall::NoPower));
        let no_workers = store.workshop_run(Recipe::PLANKS, 0, 1.0, 1.0, 1.0);
        assert_eq!(no_workers.reason, Some(WorkshopStall::NoWorkers));
    }

    #[test]
    fn workshop_ticks_are_deterministic() {
        let run = || {
            let mut store = IndustryStore::new(2026);
            store.stockpile.wood = 50.0;
            store.stockpile.hides = 20.0;
            store.add_workshop_site(1, "planks").expect("workshop site");
            store
                .add_workshop_site(2, "clothing")
                .expect("workshop site");
            let staffing = staffing(&[(1, 3), (2, 2)]);
            store.tick(DAY_SECONDS / 2.0, &staffing, 0);
            (
                store.checksum(),
                store.good(Good::Planks),
                store.good(Good::Clothing),
            )
        };
        assert_eq!(run(), run());
    }

    #[test]
    fn old_saves_without_recipe_or_processed_goods_stay_byte_identical() {
        let legacy = r#"{
  "format_version": 1,
  "seed": 2026,
  "sites": {
    "1": {
      "kind": "farm",
      "produced": 12.5
    }
  },
  "stockpile": {
    "wood": 1.0,
    "food": 2.0,
    "hides": 3.0
  },
  "produced_total": {
    "wood": 1.0,
    "food": 2.0,
    "hides": 3.0
  },
  "food_supply": 0.5
}"#;
        let store = IndustryStore::from_json(legacy).expect("legacy save");
        assert!(store.processed.is_empty());
        assert_eq!(store.sites[&1].recipe, None);
        assert_eq!(store.to_json_pretty().expect("json"), legacy);
    }

    #[test]
    fn workshop_state_validates() {
        let mut store = IndustryStore::new(2026);
        store.add_workshop_site(1, "planks").expect("workshop site");
        store.validate().expect("valid");

        let mut unknown = store.clone();
        unknown.sites.get_mut(&1).expect("site").recipe = Some("unknown".to_string());
        assert!(unknown.validate().is_err());

        let mut wrong_kind = store.clone();
        wrong_kind.sites.get_mut(&1).expect("site").kind = IndustryKind::Farm;
        assert!(wrong_kind.validate().is_err());

        let mut missing = store.clone();
        missing.sites.get_mut(&1).expect("site").recipe = None;
        assert!(missing.validate().is_err());

        let mut bad_good = store.clone();
        bad_good.processed.insert("wood".to_string(), 1.0);
        assert!(bad_good.validate().is_err());

        let mut bad_stock = store.clone();
        bad_stock
            .processed
            .insert("planks".to_string(), MAX_STOCK + 1.0);
        assert!(bad_stock.validate().is_err());
    }

    #[test]
    fn workshop_recipe_can_switch() {
        let mut store = IndustryStore::new(2026);
        store.add_workshop_site(1, "planks").expect("workshop site");
        store.set_recipe(1, "clothing").expect("switch");
        assert_eq!(store.sites[&1].recipe(), Some(Recipe::CLOTHING));
        assert!(store.set_recipe(1, "unknown").is_err());
        store.add_site(2, IndustryKind::Farm).expect("farm");
        assert!(store.set_recipe(2, "planks").is_err());
        assert!(store.add_workshop_site(3, "unknown").is_err());
    }
}
