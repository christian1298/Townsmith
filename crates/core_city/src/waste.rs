//! Deterministic household and workplace waste.
//!
//! Completed buildings generate waste every game day in proportion to the
//! residents living there and the workers assigned there. Operational landfill
//! sites collect that waste inside their radius and store it until they are
//! full; operational recycling sites divert a policy-selected share of the
//! collected stream and therefore slow how fast a landfill fills.
//!
//! Each home (a building with residents) also carries a hygiene value in
//! `0.0..=1.0`. Uncollected waste lowers it, and collection raises it again.
//! The value is a small abstract metric, not a pollution or health simulation:
//! land value and health hooks are a follow-up and only need the numbers this
//! module already reports.
//!
//! The layer is deliberately aggregate and engine-agnostic:
//!
//! - no trucks, routes, or per-citizen waste items;
//! - no wall clock, files, or Godot state;
//! - iteration and accumulation are keyed by placement id in a [`BTreeMap`],
//!   so the same consumers, days, and store always produce the same report and
//!   checksum.
//!
//! A store with no sites, no buildings, and the default policy is neutral:
//! [`WasteStore::has_state`] is false and [`WasteStore::advance`] changes
//! nothing, which lets the shell omit the `waste` save key and keep a base save
//! byte-identical.

use std::collections::BTreeMap;
use std::fmt;

use serde::{Deserialize, Serialize};

/// Current waste save format.
pub const WASTE_FORMAT_VERSION: u16 = 1;

/// Maximum waste sites (landfills plus recycling) in one save.
pub const MAX_WASTE_SITES: usize = 10_000;

/// Maximum buildings with waste state in one save.
pub const MAX_WASTE_BUILDINGS: usize = 250_000;

/// Largest site capacity accepted from a save.
pub const MAX_WASTE_CAPACITY: f64 = 1_000_000_000.0;

/// Largest service radius accepted from a save.
pub const MAX_WASTE_RADIUS_M: f32 = 10_000.0;

/// Largest number of simulated days accepted by one [`WasteStore::advance`].
pub const MAX_ADVANCE_DAYS: f32 = 365.0;

/// Default collection radius of a landfill in metres.
pub const DEFAULT_LANDFILL_RADIUS_M: f32 = 150.0;

/// Default drop-off radius of a recycling site in metres.
pub const DEFAULT_RECYCLING_RADIUS_M: f32 = 150.0;

/// Waste units one resident produces per game day.
pub const WASTE_PER_RESIDENT_PER_DAY: f64 = 1.0;

/// Waste units one worker produces per game day.
pub const WASTE_PER_WORKER_PER_DAY: f64 = 0.5;

/// Storage capacity of one default landfill, in waste units.
pub const LANDFILL_CAPACITY_PER_SITE: f64 = 10_000.0;

/// Daily diverted throughput of one default recycling site, in waste units.
pub const RECYCLING_CAPACITY_PER_SITE: f64 = 500.0;

/// Largest recycling share accepted by the policy.
pub const MAX_RECYCLING_SHARE: f32 = 0.9;

/// Hygiene points lost per game day when nothing is collected.
pub const HYGIENE_DECAY_PER_DAY: f32 = 0.1;

/// Hygiene points regained per game day when everything is collected.
pub const HYGIENE_RECOVERY_PER_DAY: f32 = 0.2;

/// Hygiene below this value counts as low in reports and the HUD.
pub const LOW_HYGIENE_THRESHOLD: f32 = 0.5;

fn is_zero_f32(value: &f32) -> bool {
    *value == 0.0
}

fn is_zero_f64(value: &f64) -> bool {
    *value == 0.0
}

fn default_hygiene() -> f32 {
    1.0
}

fn is_full_hygiene(value: &f32) -> bool {
    *value == 1.0
}

/// One waste infrastructure kind.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WasteSiteKind {
    /// Collects and stores waste until full.
    Landfill,
    /// Diverts a share of the collected stream away from the landfill.
    Recycling,
}

impl WasteSiteKind {
    /// Every site kind, in display order.
    pub const ALL: [Self; 2] = [Self::Landfill, Self::Recycling];

    /// Stable lowercase identifier.
    #[must_use]
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Landfill => "landfill",
            Self::Recycling => "recycling",
        }
    }

    /// Parse a stable identifier.
    #[must_use]
    pub fn parse(value: &str) -> Option<Self> {
        match value.trim().to_ascii_lowercase().as_str() {
            "landfill" | "dump" => Some(Self::Landfill),
            "recycling" | "recycle" => Some(Self::Recycling),
            _ => None,
        }
    }

    /// Default collection radius in metres.
    #[must_use]
    pub fn default_radius_m(self) -> f32 {
        match self {
            Self::Landfill => DEFAULT_LANDFILL_RADIUS_M,
            Self::Recycling => DEFAULT_RECYCLING_RADIUS_M,
        }
    }

    /// Default capacity: storage units for a landfill, daily throughput for a
    /// recycling site.
    #[must_use]
    pub fn default_capacity(self) -> f64 {
        match self {
            Self::Landfill => LANDFILL_CAPACITY_PER_SITE,
            Self::Recycling => RECYCLING_CAPACITY_PER_SITE,
        }
    }
}

/// One installed waste site.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct WasteSite {
    /// Site centre in metres.
    #[serde(default)]
    pub center: [f32; 3],
    /// Collection radius in metres.
    pub radius_m: f32,
    /// Landfill storage capacity, or recycling daily throughput, in waste
    /// units.
    pub capacity: f64,
    /// Stored waste. Always zero for a recycling site.
    #[serde(default, skip_serializing_if = "is_zero_f64")]
    pub fill: f64,
}

impl WasteSite {
    /// Default site for a kind.
    #[must_use]
    pub fn default_for(kind: WasteSiteKind) -> Self {
        Self {
            center: [0.0, 0.0, 0.0],
            radius_m: kind.default_radius_m(),
            capacity: kind.default_capacity(),
            fill: 0.0,
        }
    }

    /// Room left in a landfill; always zero for a recycling site.
    #[must_use]
    pub fn room(&self) -> f64 {
        (self.capacity - self.fill).max(0.0)
    }

    /// Whether a landfill is full. A recycling site has no fill and is never
    /// reported blocked.
    #[must_use]
    pub fn is_full(&self) -> bool {
        self.capacity <= 0.0 || self.fill >= self.capacity
    }
}

/// One completed building that generates waste.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct WasteConsumer {
    /// Placement id.
    pub id: u64,
    /// World position in metres.
    pub center: [f32; 2],
    /// Residents currently living here.
    pub residents: u32,
    /// Workers assigned here in the last household tick.
    pub workers: u32,
}

impl WasteConsumer {
    /// Waste units produced per game day.
    #[must_use]
    pub fn daily_generation(&self) -> f64 {
        f64::from(self.residents) * WASTE_PER_RESIDENT_PER_DAY
            + f64::from(self.workers) * WASTE_PER_WORKER_PER_DAY
    }
}

/// Per-building waste state kept across ticks.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct WasteBuilding {
    /// Residents this building reported at the last tick.
    #[serde(default)]
    pub residents: u32,
    /// Workers this building reported at the last tick.
    #[serde(default)]
    pub workers: u32,
    /// Hygiene in `0.0..=1.0`; only meaningful for a home.
    #[serde(default = "default_hygiene", skip_serializing_if = "is_full_hygiene")]
    pub hygiene: f32,
}

impl WasteBuilding {
    /// A clean building with no stored demand.
    #[must_use]
    pub fn clean() -> Self {
        Self {
            residents: 0,
            workers: 0,
            hygiene: 1.0,
        }
    }

    /// Waste units produced per game day.
    #[must_use]
    pub fn daily_generation(&self) -> f64 {
        f64::from(self.residents) * WASTE_PER_RESIDENT_PER_DAY
            + f64::from(self.workers) * WASTE_PER_WORKER_PER_DAY
    }
}

/// City-wide recycling policy.
///
/// The share is the fraction of the collected stream offered to recycling.
/// An operational recycling site caps how much can actually be diverted, so
/// the effective share is the smaller of the policy and the site throughput.
#[derive(Debug, Clone, Copy, PartialEq, Default, Serialize, Deserialize)]
pub struct WastePolicy {
    /// Share of collected waste offered to recycling, `0.0..=0.9`.
    #[serde(default, skip_serializing_if = "is_zero_f32")]
    pub recycling_share: f32,
}

impl WastePolicy {
    /// Whether the policy is the serialization default.
    #[must_use]
    pub fn is_default(&self) -> bool {
        self.recycling_share == 0.0
    }
}

/// Deterministic waste runtime.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct WasteStore {
    /// Save format version.
    pub format_version: u16,
    /// World seed this store belongs to.
    pub seed: u64,
    /// Recycling policy. Omitted from JSON at its default.
    #[serde(default, skip_serializing_if = "WastePolicy::is_default")]
    pub policy: WastePolicy,
    /// Landfills keyed by placement id.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub landfills: BTreeMap<u64, WasteSite>,
    /// Recycling sites keyed by placement id.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub recycling: BTreeMap<u64, WasteSite>,
    /// Buildings that generated waste at the last tick, keyed by placement id.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub buildings: BTreeMap<u64, WasteBuilding>,
}

impl WasteStore {
    /// Create an empty waste store for a seed.
    #[must_use]
    pub fn new(seed: u64) -> Self {
        Self {
            format_version: WASTE_FORMAT_VERSION,
            seed,
            policy: WastePolicy::default(),
            landfills: BTreeMap::new(),
            recycling: BTreeMap::new(),
            buildings: BTreeMap::new(),
        }
    }

    /// Whether this store carries state worth saving.
    ///
    /// A base city that never touched waste keeps this false, so the shell can
    /// omit the `waste` key and leave the save bytes unchanged.
    #[must_use]
    pub fn has_state(&self) -> bool {
        self.site_count() > 0 || !self.buildings.is_empty() || !self.policy.is_default()
    }

    /// Sites across both kinds.
    #[must_use]
    pub fn site_count(&self) -> usize {
        self.landfills.len() + self.recycling.len()
    }

    /// Number of sites of one kind.
    #[must_use]
    pub fn count_of(&self, kind: WasteSiteKind) -> usize {
        match kind {
            WasteSiteKind::Landfill => self.landfills.len(),
            WasteSiteKind::Recycling => self.recycling.len(),
        }
    }

    /// Sites of one kind.
    #[must_use]
    pub fn sites(&self, kind: WasteSiteKind) -> &BTreeMap<u64, WasteSite> {
        match kind {
            WasteSiteKind::Landfill => &self.landfills,
            WasteSiteKind::Recycling => &self.recycling,
        }
    }

    /// One site of a kind.
    #[must_use]
    pub fn site(&self, placement_id: u64, kind: WasteSiteKind) -> Option<&WasteSite> {
        self.sites(kind).get(&placement_id)
    }

    /// Add a site with the kind defaults.
    pub fn add_site(
        &mut self,
        placement_id: u64,
        kind: WasteSiteKind,
        center: [f32; 3],
    ) -> Result<(), WasteError> {
        self.add_site_with(
            placement_id,
            kind,
            center,
            kind.default_radius_m(),
            kind.default_capacity(),
        )
    }

    /// Add a site with an explicit radius and capacity.
    pub fn add_site_with(
        &mut self,
        placement_id: u64,
        kind: WasteSiteKind,
        center: [f32; 3],
        radius_m: f32,
        capacity: f64,
    ) -> Result<(), WasteError> {
        if placement_id > i64::MAX as u64 {
            return Err(WasteError::Invalid("site id is above i64::MAX"));
        }
        if self.site_count() >= MAX_WASTE_SITES {
            return Err(WasteError::TooManySites(self.site_count() + 1));
        }
        if center.iter().any(|value| !value.is_finite()) {
            return Err(WasteError::Invalid("site centre"));
        }
        if !radius_m.is_finite() || !(0.0..=MAX_WASTE_RADIUS_M).contains(&radius_m) {
            return Err(WasteError::Invalid("site radius"));
        }
        if !capacity.is_finite() || !(0.0..=MAX_WASTE_CAPACITY).contains(&capacity) {
            return Err(WasteError::Invalid("site capacity"));
        }
        if self.sites(kind).contains_key(&placement_id) {
            return Err(WasteError::Invalid("site id is already used"));
        }
        self.sites_mut(kind).insert(
            placement_id,
            WasteSite {
                center,
                radius_m,
                capacity,
                fill: 0.0,
            },
        );
        Ok(())
    }

    /// Remove one site of a kind.
    pub fn remove_site(&mut self, placement_id: u64, kind: WasteSiteKind) -> bool {
        self.sites_mut(kind).remove(&placement_id).is_some()
    }

    /// Remove every site on one placement.
    pub fn remove_placement(&mut self, placement_id: u64) -> bool {
        let landfill = self.landfills.remove(&placement_id).is_some();
        let recycling = self.recycling.remove(&placement_id).is_some();
        landfill || recycling
    }

    /// Set the recycling share, rejecting non-finite or out-of-range values.
    pub fn set_policy(&mut self, recycling_share: f32) -> Result<(), WasteError> {
        if !recycling_share.is_finite() || !(0.0..=MAX_RECYCLING_SHARE).contains(&recycling_share) {
            return Err(WasteError::Invalid("recycling share"));
        }
        self.policy.recycling_share = recycling_share;
        Ok(())
    }

    /// Clear every site, building, and the policy.
    pub fn clear(&mut self) {
        self.policy = WastePolicy::default();
        self.landfills.clear();
        self.recycling.clear();
        self.buildings.clear();
    }

    fn sites_mut(&mut self, kind: WasteSiteKind) -> &mut BTreeMap<u64, WasteSite> {
        match kind {
            WasteSiteKind::Landfill => &mut self.landfills,
            WasteSiteKind::Recycling => &mut self.recycling,
        }
    }

    /// Total landfill capacity.
    #[must_use]
    pub fn total_capacity(&self) -> f64 {
        self.landfills.values().map(|site| site.capacity).sum()
    }

    /// Stored waste across every landfill.
    #[must_use]
    pub fn total_fill(&self) -> f64 {
        self.landfills.values().map(|site| site.fill).sum()
    }

    /// Fill share of all landfill capacity, `0..=1`.
    #[must_use]
    pub fn fill_share(&self) -> f32 {
        let capacity = self.total_capacity();
        if capacity <= 0.0 {
            return 0.0;
        }
        (self.total_fill() / capacity).clamp(0.0, 1.0) as f32
    }

    /// Full landfill count.
    #[must_use]
    pub fn blocked_sites(&self) -> usize {
        self.landfills
            .values()
            .filter(|site| site.is_full())
            .count()
    }

    /// Diverted throughput available per game day.
    #[must_use]
    pub fn recycling_capacity(&self) -> f64 {
        self.recycling.values().map(|site| site.capacity).sum()
    }

    /// Advance the simulation by `days` and return the step report.
    ///
    /// `days` must be finite and within `0.0..=MAX_ADVANCE_DAYS`. Buildings are
    /// re-derived from `consumers`, so a building that no longer reports demand
    /// is dropped. A zero-day advance is a deterministic no-op: it leaves the
    /// buildings, stockpile, policy, save bytes, and checksum unchanged and
    /// returns a zero-step report over the current state. Reports and checksums
    /// are deterministic: consumers are aggregated by placement id, not by
    /// input order.
    pub fn advance(
        &mut self,
        consumers: &[WasteConsumer],
        days: f32,
    ) -> Result<WasteReport, WasteError> {
        if !days.is_finite() || !(0.0..=MAX_ADVANCE_DAYS).contains(&days) {
            return Err(WasteError::Invalid("advance days"));
        }
        let plan = self.plan(consumers, days);
        if days == 0.0 {
            let demands = demand_map(consumers);
            let covered_homes = self.covered_home_count(&demands);
            return Ok(self.state_report(plan, covered_homes));
        }
        let demands = demand_map(consumers);
        let mut buildings = BTreeMap::new();
        for (&id, demand) in &demands {
            let generation = demand.daily_generation();
            if generation <= 0.0 {
                continue;
            }
            let previous = self
                .buildings
                .get(&id)
                .copied()
                .unwrap_or_else(WasteBuilding::clean);
            let covered = self.is_covered(demand.center);
            let collected_share = if covered { plan.covered_share } else { 0.0 };
            buildings.insert(
                id,
                WasteBuilding {
                    residents: demand.residents,
                    workers: demand.workers,
                    hygiene: next_hygiene(previous.hygiene, collected_share, days),
                },
            );
        }
        self.buildings = buildings;
        self.distribute_fill(plan.landfilled);
        let covered_homes = self.covered_home_count(&demands);
        Ok(self.state_report(plan, covered_homes))
    }

    /// Report the current state and a one-game-day projection without changing
    /// the store.
    #[must_use]
    pub fn report(&self, consumers: &[WasteConsumer]) -> WasteReport {
        let plan = self.plan(consumers, 1.0);
        let demands = demand_map(consumers);
        let covered_homes = self.covered_home_count(&demands);
        self.state_report(plan, covered_homes)
    }

    fn state_report(&self, plan: WastePlan, covered_homes: usize) -> WasteReport {
        let mut homes = 0_usize;
        let mut low_hygiene_homes = 0_usize;
        let mut hygiene_sum = 0.0_f64;
        for building in self.buildings.values() {
            if building.residents == 0 {
                continue;
            }
            homes += 1;
            hygiene_sum += f64::from(building.hygiene);
            if building.hygiene < LOW_HYGIENE_THRESHOLD {
                low_hygiene_homes += 1;
            }
        }
        let hygiene_average = if homes == 0 {
            1.0
        } else {
            (hygiene_sum / homes as f64) as f32
        };
        WasteReport {
            generated: plan.generated,
            collected: plan.collected,
            diverted: plan.diverted,
            landfilled: plan.landfilled,
            uncollected: plan.uncollected,
            landfill_fill: self.total_fill(),
            landfill_capacity: self.total_capacity(),
            landfill_fill_share: self.fill_share(),
            recycling_capacity: self.recycling_capacity(),
            recycling_share: self.policy.recycling_share,
            hygiene_average,
            homes,
            covered_homes,
            low_hygiene_homes,
            blocked_sites: self.blocked_sites(),
        }
    }

    fn plan(&self, consumers: &[WasteConsumer], days: f32) -> WastePlan {
        let step_days = f64::from(days);
        let demands = demand_map(consumers);
        let mut generated = 0.0_f64;
        let mut covered_generation = 0.0_f64;
        for demand in demands.values() {
            let generation = demand.daily_generation() * step_days;
            generated += generation;
            if generation > 0.0 && self.is_covered(demand.center) {
                covered_generation += generation;
            }
        }
        if generated <= 0.0 {
            return WastePlan::default();
        }
        let share = f64::from(self.policy.recycling_share);
        let divert_capacity = self.recycling_capacity() * step_days;
        let diverted = (covered_generation * share).min(divert_capacity).max(0.0);
        let landfill_ask = (covered_generation - diverted).max(0.0);
        let space = self.landfills.values().map(WasteSite::room).sum::<f64>();
        let landfilled = landfill_ask.min(space).max(0.0);
        let collected = (diverted + landfilled).min(covered_generation);
        let covered_share = if covered_generation > 0.0 {
            (collected / covered_generation).clamp(0.0, 1.0)
        } else {
            0.0
        };
        WastePlan {
            generated,
            collected,
            diverted,
            landfilled,
            uncollected: (generated - collected).max(0.0),
            covered_share,
        }
    }

    fn is_covered(&self, center: [f32; 2]) -> bool {
        self.landfills
            .values()
            .any(|site| site_covers(site, center))
    }

    fn covered_home_count(&self, demands: &BTreeMap<u64, WasteDemand>) -> usize {
        demands
            .values()
            .filter(|demand| demand.residents > 0 && self.is_covered(demand.center))
            .count()
    }

    fn distribute_fill(&mut self, mut amount: f64) {
        if amount <= 0.0 {
            return;
        }
        for site in self.landfills.values_mut() {
            let take = site.room().min(amount);
            site.fill = (site.fill + take).min(site.capacity);
            amount -= take;
            if amount <= 0.0 {
                break;
            }
        }
    }

    /// Serialize as pretty JSON.
    pub fn to_json_pretty(&self) -> Result<String, WasteError> {
        Ok(serde_json::to_string_pretty(self)?)
    }

    /// Parse and validate a waste save.
    pub fn from_json(json: &str) -> Result<Self, WasteError> {
        let store: Self = serde_json::from_str(json)?;
        store.validate()?;
        Ok(store)
    }

    /// Validate all ranges and state invariants.
    pub fn validate(&self) -> Result<(), WasteError> {
        if self.format_version != WASTE_FORMAT_VERSION {
            return Err(WasteError::UnsupportedVersion(self.format_version));
        }
        if self.site_count() > MAX_WASTE_SITES {
            return Err(WasteError::TooManySites(self.site_count()));
        }
        if self.buildings.len() > MAX_WASTE_BUILDINGS {
            return Err(WasteError::TooManyBuildings(self.buildings.len()));
        }
        let share = self.policy.recycling_share;
        if !share.is_finite() || !(0.0..=MAX_RECYCLING_SHARE).contains(&share) {
            return Err(WasteError::Invalid("recycling share"));
        }
        for sites in [&self.landfills, &self.recycling] {
            for (&id, site) in sites {
                if id > i64::MAX as u64 {
                    return Err(WasteError::Invalid("site id is above i64::MAX"));
                }
                if site.center.iter().any(|value| !value.is_finite()) {
                    return Err(WasteError::Invalid("site centre"));
                }
                if !site.radius_m.is_finite()
                    || !(0.0..=MAX_WASTE_RADIUS_M).contains(&site.radius_m)
                {
                    return Err(WasteError::Invalid("site radius"));
                }
                if !site.capacity.is_finite()
                    || !(0.0..=MAX_WASTE_CAPACITY).contains(&site.capacity)
                {
                    return Err(WasteError::Invalid("site capacity"));
                }
                if !site.fill.is_finite() || site.fill < 0.0 || site.fill > site.capacity {
                    return Err(WasteError::Invalid("site fill"));
                }
            }
        }
        for &id in self.buildings.keys() {
            if id > i64::MAX as u64 {
                return Err(WasteError::Invalid("building id is above i64::MAX"));
            }
        }
        for building in self.buildings.values() {
            if !building.hygiene.is_finite() || !(0.0..=1.0).contains(&building.hygiene) {
                return Err(WasteError::Invalid("building hygiene"));
            }
        }
        Ok(())
    }

    /// FNV-1a checksum over the compact JSON.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let json = serde_json::to_vec(self).expect("waste always serializes");
        let mut hash = 0xcbf2_9ce4_8422_2325_u64;
        for byte in json {
            hash ^= u64::from(byte);
            hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
        }
        hash
    }
}

/// One aggregated consumer demand used for deterministic iteration.
#[derive(Debug, Clone, Copy)]
struct WasteDemand {
    center: [f32; 2],
    residents: u32,
    workers: u32,
}

impl WasteDemand {
    fn daily_generation(self) -> f64 {
        f64::from(self.residents) * WASTE_PER_RESIDENT_PER_DAY
            + f64::from(self.workers) * WASTE_PER_WORKER_PER_DAY
    }
}

fn demand_map(consumers: &[WasteConsumer]) -> BTreeMap<u64, WasteDemand> {
    let mut demands = BTreeMap::new();
    for consumer in consumers {
        if consumer.id > i64::MAX as u64 || consumer.center.iter().any(|value| !value.is_finite()) {
            continue;
        }
        demands.insert(
            consumer.id,
            WasteDemand {
                center: consumer.center,
                residents: consumer.residents,
                workers: consumer.workers,
            },
        );
    }
    demands
}

fn site_covers(site: &WasteSite, center: [f32; 2]) -> bool {
    let dx = f64::from(site.center[0]) - f64::from(center[0]);
    let dz = f64::from(site.center[2]) - f64::from(center[1]);
    dx * dx + dz * dz <= f64::from(site.radius_m) * f64::from(site.radius_m)
}

fn next_hygiene(current: f32, collected_share: f64, days: f32) -> f32 {
    if days <= 0.0 {
        return current;
    }
    let share = collected_share.clamp(0.0, 1.0);
    let step = if share >= 1.0 {
        f64::from(HYGIENE_RECOVERY_PER_DAY) * f64::from(days)
    } else {
        -f64::from(HYGIENE_DECAY_PER_DAY) * (1.0 - share) * f64::from(days)
    };
    (f64::from(current) + step).clamp(0.0, 1.0) as f32
}

#[derive(Debug, Clone, Copy, Default)]
struct WastePlan {
    generated: f64,
    collected: f64,
    diverted: f64,
    landfilled: f64,
    uncollected: f64,
    covered_share: f64,
}

/// Result of one waste tick or a one-day projection.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct WasteReport {
    /// Waste generated by the step; `report` projects one game day.
    pub generated: f64,
    /// Waste collected by a landfill or diverted to recycling.
    pub collected: f64,
    /// Waste diverted away from landfill.
    pub diverted: f64,
    /// Waste accepted by a landfill.
    pub landfilled: f64,
    /// Waste left where it was produced.
    pub uncollected: f64,
    /// Stored waste across every landfill.
    pub landfill_fill: f64,
    /// Total landfill capacity.
    pub landfill_capacity: f64,
    /// Fill share, `0..=1`.
    pub landfill_fill_share: f32,
    /// Recycling throughput available per game day.
    pub recycling_capacity: f64,
    /// Policy recycling share.
    pub recycling_share: f32,
    /// Mean hygiene of homes with residents, `0..=1`.
    pub hygiene_average: f32,
    /// Home count (buildings with residents).
    pub homes: usize,
    /// Homes inside a landfill radius.
    pub covered_homes: usize,
    /// Homes below [`LOW_HYGIENE_THRESHOLD`].
    pub low_hygiene_homes: usize,
    /// Landfills with no room left.
    pub blocked_sites: usize,
}

impl Default for WasteReport {
    fn default() -> Self {
        Self {
            generated: 0.0,
            collected: 0.0,
            diverted: 0.0,
            landfilled: 0.0,
            uncollected: 0.0,
            landfill_fill: 0.0,
            landfill_capacity: 0.0,
            landfill_fill_share: 0.0,
            recycling_capacity: 0.0,
            recycling_share: 0.0,
            hygiene_average: 1.0,
            homes: 0,
            covered_homes: 0,
            low_hygiene_homes: 0,
            blocked_sites: 0,
        }
    }
}

/// Errors returned by the waste store.
#[derive(Debug)]
pub enum WasteError {
    /// JSON parse/serialize error.
    Json(serde_json::Error),
    /// Unsupported save version.
    UnsupportedVersion(u16),
    /// A range or state invariant failed.
    Invalid(&'static str),
    /// Too many waste sites for one save.
    TooManySites(usize),
    /// Too many buildings with waste state for one save.
    TooManyBuildings(usize),
}

impl fmt::Display for WasteError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Json(error) => write!(formatter, "waste JSON error: {error}"),
            Self::UnsupportedVersion(version) => {
                write!(formatter, "unsupported waste version {version}")
            }
            Self::Invalid(message) => write!(formatter, "invalid waste: {message}"),
            Self::TooManySites(count) => {
                write!(
                    formatter,
                    "waste has {count} sites; limit is {MAX_WASTE_SITES}"
                )
            }
            Self::TooManyBuildings(count) => {
                write!(
                    formatter,
                    "waste has {count} buildings; limit is {MAX_WASTE_BUILDINGS}"
                )
            }
        }
    }
}

impl std::error::Error for WasteError {}

impl From<serde_json::Error> for WasteError {
    fn from(error: serde_json::Error) -> Self {
        Self::Json(error)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn consumer(id: u64, residents: u32, workers: u32, x: f32, z: f32) -> WasteConsumer {
        WasteConsumer {
            id,
            center: [x, z],
            residents,
            workers,
        }
    }

    fn covered_store(seed: u64, capacity: f64) -> WasteStore {
        let mut store = WasteStore::new(seed);
        store
            .add_site_with(1, WasteSiteKind::Landfill, [0.0, 0.0, 0.0], 500.0, capacity)
            .expect("landfill");
        store
    }

    #[test]
    fn generation_scales_with_residents_and_workers() {
        let home = consumer(1, 4, 0, 0.0, 0.0);
        assert_eq!(home.daily_generation(), 4.0);
        let workshop = consumer(2, 0, 6, 0.0, 0.0);
        assert_eq!(workshop.daily_generation(), 3.0);
        let mixed = consumer(3, 2, 2, 0.0, 0.0);
        assert_eq!(mixed.daily_generation(), 3.0);

        let mut store = covered_store(2026, 1_000.0);
        let report = store
            .advance(&[home, workshop, mixed], 2.0)
            .expect("advance");
        assert!((report.generated - 20.0).abs() < 1e-9);
        assert!((report.collected - 20.0).abs() < 1e-9);
        assert!((store.total_fill() - 20.0).abs() < 1e-9);
        assert_eq!(report.homes, 2);
    }

    #[test]
    fn landfill_fills_and_clamps_at_capacity() {
        let home = consumer(1, 1_000, 0, 0.0, 0.0);
        let mut store = covered_store(2026, 2_500.0);
        let day_one = store.advance(&[home], 1.0).expect("day one");
        assert_eq!(day_one.landfill_fill, 1_000.0);
        assert_eq!(day_one.blocked_sites, 0);
        let day_two = store.advance(&[home], 1.0).expect("day two");
        assert_eq!(day_two.landfill_fill, 2_000.0);
        let day_three = store.advance(&[home], 1.0).expect("day three");
        assert_eq!(day_three.landfilled, 500.0);
        assert!((day_three.uncollected - 500.0).abs() < 1e-9);
        assert_eq!(day_three.landfill_fill, 2_500.0);
        assert_eq!(day_three.landfill_fill_share, 1.0);
        assert_eq!(day_three.blocked_sites, 1);
        let day_four = store.advance(&[home], 1.0).expect("day four");
        assert_eq!(day_four.landfilled, 0.0);
        assert!((day_four.uncollected - 1_000.0).abs() < 1e-9);
        assert_eq!(day_four.landfill_fill, 2_500.0);
    }

    #[test]
    fn recycling_diverts_a_share_and_slows_fill() {
        let home = consumer(1, 1_000, 0, 0.0, 0.0);
        let mut store = covered_store(2026, 10_000.0);
        let no_recycling = store.advance(&[home], 1.0).expect("baseline");
        assert_eq!(no_recycling.diverted, 0.0);
        assert_eq!(no_recycling.landfilled, 1_000.0);

        let mut store = covered_store(2026, 10_000.0);
        store.policy.recycling_share = 0.5;
        store
            .add_site_with(2, WasteSiteKind::Recycling, [0.0, 0.0, 0.0], 500.0, 300.0)
            .expect("recycling");
        let report = store.advance(&[home], 1.0).expect("recycling");
        // The policy offers 500 but the site only takes 300.
        assert_eq!(report.diverted, 300.0);
        assert_eq!(report.landfilled, 700.0);
        assert_eq!(report.collected, 1_000.0);
        assert_eq!(report.landfill_fill, 700.0);
        assert!((report.landfill_fill_share - 0.07).abs() < 1e-6);
    }

    #[test]
    fn hygiene_drops_when_uncollected_and_recovers() {
        let home = consumer(1, 10, 0, 0.0, 0.0);
        let mut store = WasteStore::new(2026);
        store.advance(&[home], 4.0).expect("uncollected");
        let dirtied = store.report(&[home]);
        assert_eq!(dirtied.homes, 1);
        assert_eq!(dirtied.covered_homes, 0);
        assert!((dirtied.hygiene_average - 0.6).abs() < 1e-6);
        assert_eq!(dirtied.low_hygiene_homes, 0);
        assert_eq!(dirtied.collected, 0.0);

        // Four more uncollected days push the home under the low threshold.
        let report = store.advance(&[home], 4.0).expect("more");
        assert!((report.hygiene_average - 0.2).abs() < 1e-6);
        assert_eq!(report.low_hygiene_homes, 1);

        // Two collected days regain 0.4 and lift it back above the threshold.
        store
            .add_site(1, WasteSiteKind::Landfill, [0.0, 0.0, 0.0])
            .expect("landfill");
        store.advance(&[home], 2.0).expect("recovery");
        let recovered = store.report(&[home]);
        assert!((recovered.hygiene_average - 0.6).abs() < 1e-6);
        assert_eq!(recovered.low_hygiene_homes, 0);

        // Full collection eventually restores a clean home.
        for _ in 0..3 {
            store.advance(&[home], 1.0).expect("clean");
        }
        assert_eq!(store.report(&[home]).hygiene_average, 1.0);
    }

    #[test]
    fn a_far_home_is_not_collected() {
        let near = consumer(1, 4, 0, 10.0, 0.0);
        let far = consumer(2, 4, 0, 900.0, 0.0);
        let mut store = covered_store(2026, 10_000.0);
        let report = store.advance(&[near, far], 1.0).expect("advance");
        assert_eq!(report.homes, 2);
        assert_eq!(report.covered_homes, 1);
        assert!((report.generated - 8.0).abs() < 1e-9);
        assert!((report.collected - 4.0).abs() < 1e-9);
        assert!((report.uncollected - 4.0).abs() < 1e-9);
        let near_home = store.buildings.get(&1).expect("near");
        let far_home = store.buildings.get(&2).expect("far");
        assert_eq!(near_home.hygiene, 1.0);
        assert!((far_home.hygiene - 0.9).abs() < 1e-6);
    }

    #[test]
    fn thirty_days_are_deterministic() {
        let consumers = [
            consumer(1, 40, 0, 0.0, 0.0),
            consumer(2, 25, 10, 40.0, 10.0),
            consumer(3, 0, 30, 80.0, 0.0),
            consumer(4, 15, 0, 900.0, 0.0),
        ];
        let mut first = covered_store(2026, 1_000.0);
        first.policy.recycling_share = 0.25;
        first
            .add_site_with(2, WasteSiteKind::Recycling, [0.0, 0.0, 0.0], 500.0, 40.0)
            .expect("recycling");
        let mut second = first.clone();

        let mut total_generated = 0.0;
        for _ in 0..30 {
            let report = first.advance(&consumers, 1.0).expect("first");
            second.advance(&consumers, 1.0).expect("second");
            total_generated += report.generated;
        }
        assert_eq!(first, second);
        assert_eq!(first.checksum(), second.checksum());
        assert_eq!(first.report(&consumers), second.report(&consumers));
        // 40 + 25 + 15 residents and 10 + 30 workers per day.
        assert!((total_generated - 30.0 * 100.0).abs() < 1e-6);
        let report = first.report(&consumers);
        assert_eq!(report.blocked_sites, 1);
        assert!(report.landfill_fill_share >= 1.0);
        assert!((report.hygiene_average - 0.0).abs() < 1e-6 || report.hygiene_average < 0.5);
    }

    #[test]
    fn zero_days_advance_is_a_deterministic_noop() {
        let home = consumer(1, 4, 0, 0.0, 0.0);
        let other = consumer(2, 3, 0, 40.0, 0.0);

        // An empty store must not gain state or emit a save block.
        let mut empty = WasteStore::new(2026);
        let before = empty.clone();
        let report = empty.advance(&[home], 0.0).expect("zero-day advance");
        assert_eq!(empty, before);
        assert_eq!(empty.checksum(), before.checksum());
        assert!(!empty.has_state());
        assert_eq!(report.generated, 0.0);
        assert_eq!(report.collected, 0.0);

        // A populated store keeps its building records and checksum.
        let mut store = covered_store(2026, 1_000.0);
        store.advance(&[home], 1.0).expect("populate");
        let before = store.clone();
        let report = store.advance(&[], 0.0).expect("zero-day empty consumers");
        assert_eq!(store, before);
        assert_eq!(store.checksum(), before.checksum());
        assert!(store.buildings.contains_key(&1));
        assert_eq!(report.generated, 0.0);
        assert_eq!(report.homes, 1);

        let report = store
            .advance(&[home, other], 0.0)
            .expect("zero-day consumers");
        assert_eq!(store, before);
        assert_eq!(store.checksum(), before.checksum());
        assert_eq!(report.homes, 1);
    }

    #[test]
    fn an_empty_store_is_neutral() {
        let mut store = WasteStore::new(2026);
        let before = store.checksum();
        let report = store.advance(&[], 1.0).expect("advance");
        assert_eq!(report, WasteReport::default());
        assert_eq!(store.checksum(), before);
        assert!(!store.has_state());
        assert_eq!(report.hygiene_average, 1.0);
        assert_eq!(report.landfill_fill_share, 0.0);

        // Consumers without a site generate waste that is never collected, and
        // still no landfill is filled.
        let home = consumer(1, 5, 0, 0.0, 0.0);
        let report = store.advance(&[home], 1.0).expect("uncollected");
        assert_eq!(report.generated, 5.0);
        assert_eq!(report.collected, 0.0);
        assert_eq!(report.landfill_fill, 0.0);
        assert!(report.uncollected > 0.0);
        assert!(store.has_state());
    }

    #[test]
    fn json_round_trip_and_default_omission() {
        let empty = WasteStore::new(7);
        let json = empty.to_json_pretty().expect("serialize");
        assert!(json.contains("\"format_version\": 1"));
        assert!(!json.contains("landfills"));
        assert!(!json.contains("policy"));
        assert!(!json.contains("buildings"));

        let mut store = covered_store(7, 9_000.0);
        store.policy.recycling_share = 0.4;
        store
            .add_site(2, WasteSiteKind::Recycling, [10.0, 0.0, 10.0])
            .expect("recycling");
        store
            .advance(&[consumer(5, 20, 4, 10.0, 10.0)], 3.0)
            .expect("advance");
        let json = store.to_json_pretty().expect("serialize");
        let parsed = WasteStore::from_json(&json).expect("parse");
        assert_eq!(parsed, store);
        assert_eq!(parsed.checksum(), store.checksum());
        assert!(parsed.validate().is_ok());
    }

    #[test]
    fn validate_rejects_bad_state() {
        let mut store = covered_store(2026, 100.0);
        store.format_version = 99;
        assert!(matches!(
            store.validate(),
            Err(WasteError::UnsupportedVersion(99))
        ));

        let mut store = covered_store(2026, 100.0);
        store.policy.recycling_share = 1.0;
        assert!(store.validate().is_err());

        let mut store = covered_store(2026, 100.0);
        store.landfills.get_mut(&1).expect("site").fill = 101.0;
        assert!(store.validate().is_err());

        let mut store = covered_store(2026, 100.0);
        store.buildings.insert(
            2,
            WasteBuilding {
                residents: 1,
                workers: 0,
                hygiene: 1.5,
            },
        );
        assert!(store.validate().is_err());
    }

    #[test]
    fn policy_and_coverage_are_bounded() {
        let mut store = WasteStore::new(2026);
        assert!(store.set_policy(0.5).is_ok());
        assert!(store.set_policy(-0.1).is_err());
        assert!(store.set_policy(MAX_RECYCLING_SHARE + 0.1).is_err());
        assert!(store.set_policy(f32::NAN).is_err());

        let mut store = WasteStore::new(2026);
        assert!(store
            .add_site_with(1, WasteSiteKind::Landfill, [0.0; 3], 10.0, 0.0)
            .is_ok());
        assert!(store
            .add_site_with(1, WasteSiteKind::Landfill, [0.0; 3], 10.0, 0.0)
            .is_err());
        assert!(store
            .add_site_with(2, WasteSiteKind::Landfill, [0.0; 3], -1.0, 10.0)
            .is_err());
        assert!(store.remove_site(1, WasteSiteKind::Landfill));
        assert!(!store.remove_site(1, WasteSiteKind::Landfill));

        let home = consumer(9, 3, 0, 0.0, 0.0);
        assert!(store.advance(&[home], -1.0).is_err());
        assert!(store.advance(&[home], f32::NAN).is_err());
        assert!(store.advance(&[home], MAX_ADVANCE_DAYS + 1.0).is_err());
        assert!(store.advance(&[home], 0.0).is_ok());
    }

    #[test]
    fn site_lifecycle_and_fill_share() {
        let mut store = WasteStore::new(2026);
        store
            .add_site(1, WasteSiteKind::Landfill, [0.0, 0.0, 0.0])
            .expect("landfill");
        store
            .add_site(1, WasteSiteKind::Recycling, [0.0, 0.0, 0.0])
            .expect("recycling");
        assert_eq!(store.site_count(), 2);
        assert_eq!(store.count_of(WasteSiteKind::Landfill), 1);
        assert_eq!(store.recycling_capacity(), RECYCLING_CAPACITY_PER_SITE);
        assert!(store.remove_placement(1));
        assert_eq!(store.site_count(), 0);
        store.clear();
        assert!(!store.has_state());
    }
}
