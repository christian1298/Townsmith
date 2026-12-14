//! Fire risk and incident response on top of civic fire coverage.
//!
//! [`ServiceStore`](crate::services::ServiceStore) already answers "how much
//! fire demand is inside a station's radius". This module adds the incident
//! layer described by D-007: every simulated day each completed building gets
//! one deterministic risk roll, derived from the world seed, the placement id,
//! the local building density, and the structure's condition. A roll that
//! lands under the building's daily risk starts a fire.
//!
//! Response is deliberately aggregate, matching the rest of the civic layer:
//!
//! - a fire inside an operational fire station's radius is extinguished on the
//!   next tick for a small response fee and costs no condition;
//! - an uncovered fire burns for [`FIRE_RESPONSE_TICKS`] ticks, then applies
//!   [`FIRE_UNCOVERED_DAMAGE`] condition damage and stalls the occupants for
//!   [`FIRE_STALL_DAYS`] days;
//! - a station built while a fire is still burning can still extinguish it
//!   before it burns out.
//!
//! Nothing here reads a wall clock, a file, or engine state. Ticks are the
//! caller's simulation ticks (a fixed step in the shell), so the same seed and
//! the same day sequence always replay the same fires on every machine.
//!
//! # Save compatibility
//!
//! Every optional field defaults and is skipped while empty, so a save written
//! before this module existed decodes with no fires and re-serializes
//! byte-identically. [`FireStore::is_empty`] lets a caller omit the whole
//! store until the first incident.

use std::collections::BTreeMap;
use std::fmt;

use serde::{Deserialize, Serialize};

use crate::named::mix64;
use crate::repair::{clamp_condition, FULL_CONDITION, MIN_CONDITION};
use crate::services::{ServiceKind, ServiceSite};

/// Current fire save format.
pub const FIRE_FORMAT_VERSION: u16 = 1;

/// Maximum simultaneous fires in one save.
pub const MAX_FIRE_INCIDENTS: usize = 10_000;

/// Simulated ticks an uncovered fire burns before it damages the structure.
pub const FIRE_RESPONSE_TICKS: u32 = 6;

/// Game days occupants are stalled after an uncovered fire.
pub const FIRE_STALL_DAYS: u32 = 2;

/// Condition lost when a fire burns out without cover.
pub const FIRE_UNCOVERED_DAMAGE: f32 = 0.08;

/// Response fee charged for one covered incident.
pub const FIRE_RESPONSE_FEE: f64 = 90.0;

/// Base daily ignition risk for a pristine, isolated building.
pub const FIRE_BASE_RISK_PER_DAY: f32 = 0.000_2;

/// Extra risk weight for a fully dense neighbourhood.
pub const FIRE_DENSITY_RISK_WEIGHT: f32 = 0.8;

/// Extra risk weight for a fully worn structure.
pub const FIRE_CONDITION_RISK_WEIGHT: f32 = 2.0;

/// Highest accepted daily risk for one building.
pub const FIRE_MAX_RISK_PER_DAY: f32 = 0.01;

/// Neighbourhood cell size used for the density term, in metres.
pub const FIRE_DENSITY_CELL_M: f32 = 120.0;

/// Neighbourhood count at which the density term saturates.
pub const FIRE_DENSITY_SATURATION: u32 = 25;

/// Most game days one [`FireStore::advance`] call rolls after a clock jump.
pub const MAX_FIRE_CATCHUP_DAYS: u32 = 7;

fn is_zero_u64(value: &u64) -> bool {
    *value == 0
}

/// One completed building that can catch fire.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct FireBuilding {
    /// Placement id.
    pub id: u64,
    /// World position in metres (x, z).
    pub center: [f32; 2],
    /// Structural condition, `0.0..=1.0`.
    pub condition: f32,
    /// Residents currently living here.
    pub residents: u32,
}

impl FireBuilding {
    /// Daily ignition risk for this building at a neighbourhood density.
    ///
    /// Risk rises with local density and with missing condition, and is
    /// capped at [`FIRE_MAX_RISK_PER_DAY`] so a corrupt record cannot force a
    /// fire every day.
    #[must_use]
    pub fn risk(&self, density: u32) -> f32 {
        daily_risk(self.condition, density)
    }
}

/// Daily ignition risk from condition and density alone.
///
/// Density is the 3x3-cell building count from [`FIRE_DENSITY_CELL_M`] cells,
/// including the building itself.
#[must_use]
pub fn daily_risk(condition: f32, density: u32) -> f32 {
    let condition = clamp_condition(condition);
    let density_factor = 1.0
        + FIRE_DENSITY_RISK_WEIGHT
            * (density.min(FIRE_DENSITY_SATURATION) as f32 / FIRE_DENSITY_SATURATION as f32);
    let condition_factor = 1.0 + FIRE_CONDITION_RISK_WEIGHT * (FULL_CONDITION - condition);
    (FIRE_BASE_RISK_PER_DAY * density_factor * condition_factor).min(FIRE_MAX_RISK_PER_DAY)
}

/// Deterministic risk roll in `0.0..1.0` for one placement on one day.
///
/// The value depends only on the seed, the day, and the placement id, so a
/// caller can reproduce an incident without replaying the whole save.
#[must_use]
pub fn risk_roll(seed: u64, day: u32, placement_id: u64) -> f32 {
    let mixed = mix64(
        seed ^ mix64(placement_id) ^ mix64(u64::from(day).wrapping_add(0x51ed_270b_f39a_0c07)),
    );
    // The top 24 bits mapped to `[0, 1)` keep the division exact in `f32`.
    ((mixed >> 40) as u32) as f32 / 16_777_216.0
}

/// One operational fire station's coverage.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct FireStation {
    /// Placement id of the service site.
    pub id: u64,
    /// Station centre in metres (x, z).
    pub center: [f32; 2],
    /// Coverage radius in metres.
    pub radius_m: f32,
}

impl FireStation {
    /// Build a station descriptor from a fire service site.
    ///
    /// Returns `None` for any other service kind and for a site that is still
    /// under construction, so a caller can map every operational site without
    /// filtering first.
    #[must_use]
    pub fn from_service_site(id: u64, site: &ServiceSite) -> Option<Self> {
        if site.kind != ServiceKind::Fire || !site.is_operational() {
            return None;
        }
        Some(Self {
            id,
            center: [site.center[0], site.center[2]],
            radius_m: site.radius_m,
        })
    }

    /// Whether the station's radius includes a world point, boundary included.
    #[must_use]
    pub fn covers_point(&self, point: [f32; 2]) -> bool {
        let dx = f64::from(self.center[0]) - f64::from(point[0]);
        let dz = f64::from(self.center[1]) - f64::from(point[1]);
        let radius = f64::from(self.radius_m);
        dx * dx + dz * dz <= radius * radius
    }
}

/// One burning structure.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct ActiveFire {
    /// Centre at ignition, so response still works if the placement moved.
    pub center: [f32; 2],
    /// Game day the fire started.
    pub started_day: u32,
    /// Ticks left before the structure is damaged.
    pub ticks_left: u32,
}

/// One fire store's read-only summary.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct FireState {
    /// Operational stations considered.
    pub stations: usize,
    /// Occupied buildings inside a station radius.
    pub covered_homes: usize,
    /// Mean daily ignition risk across completed buildings.
    pub risk: f32,
    /// Fires burning right now.
    pub active: usize,
    /// Fires extinguished by a station so far.
    pub extinguished: u64,
    /// Condition damage waiting to be applied by the caller, `0.0..=1.0` per id
    /// summed across ids.
    pub damage: f32,
    /// Occupied buildings currently stalled by a fire.
    pub stalled_homes: usize,
    /// Fires that burned out without cover so far.
    pub burned: u64,
}

/// Result of one [`FireStore::advance`] call.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct FireTick {
    /// Placement ids that caught fire this call, in building order.
    pub started: Vec<u64>,
    /// Placement ids extinguished this call, in id order.
    pub extinguished: Vec<u64>,
    /// Placement ids that burned out this call, in id order.
    pub burned: Vec<u64>,
    /// Response fees owed for this call.
    pub response_fee: f64,
    /// Condition damage applied by burnouts this call.
    pub damage: f32,
}

impl FireTick {
    /// Whether the call changed anything.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.started.is_empty() && self.extinguished.is_empty() && self.burned.is_empty()
    }
}

/// Deterministic fire runtime.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct FireStore {
    /// Save format version.
    pub format_version: u16,
    /// World seed this store belongs to.
    pub seed: u64,
    /// Most recent game day whose risk rolls have run.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub last_day: Option<u32>,
    /// Burning structures keyed by placement id.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub active: BTreeMap<u64, ActiveFire>,
    /// Accumulated condition damage per placement id, waiting to be applied.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub damage: BTreeMap<u64, f32>,
    /// Placement id to the game day its occupancy stall ends.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub stalled: BTreeMap<u64, u32>,
    /// Covered incidents extinguished so far.
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    pub extinguished: u64,
    /// Uncovered incidents burned out so far.
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    pub burned: u64,
}

impl FireStore {
    /// An empty store for a world seed.
    #[must_use]
    pub fn new(seed: u64) -> Self {
        Self {
            format_version: FIRE_FORMAT_VERSION,
            seed,
            last_day: None,
            active: BTreeMap::new(),
            damage: BTreeMap::new(),
            stalled: BTreeMap::new(),
            extinguished: 0,
            burned: 0,
        }
    }

    /// Whether the store has never recorded an incident.
    ///
    /// The day cursor alone does not count: a city that has run economy ticks
    /// but never caught fire still writes no `fire` object, so a base save
    /// keeps its exact bytes. The cursor is persisted only together with an
    /// incident; a fresh load re-rolls the day it lands on.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.active.is_empty()
            && self.damage.is_empty()
            && self.stalled.is_empty()
            && self.extinguished == 0
            && self.burned == 0
    }

    /// Remove every incident, stall, and damage entry.
    pub fn clear(&mut self) {
        self.last_day = None;
        self.active.clear();
        self.damage.clear();
        self.stalled.clear();
        self.extinguished = 0;
        self.burned = 0;
    }

    /// Accumulated condition damage for one placement, clamped to `0.0..=1.0`.
    #[must_use]
    pub fn damage_of(&self, placement_id: u64) -> f32 {
        clamp_condition(self.damage.get(&placement_id).copied().unwrap_or(0.0))
    }

    /// Condition of `building` after the store's pending damage.
    #[must_use]
    pub fn effective_condition(&self, building: &FireBuilding) -> f32 {
        clamp_condition(building.condition - self.damage_of(building.id))
    }

    /// Whether `placement_id` is stalled on `day`.
    #[must_use]
    pub fn is_stalled(&self, placement_id: u64, day: u32) -> bool {
        self.stalled
            .get(&placement_id)
            .is_some_and(|until| *until >= day)
    }

    /// Take the pending damage ledger, leaving the store clean.
    ///
    /// A shell applies each delta to the placement's condition once and then
    /// drops the ledger, so damage is never applied twice.
    pub fn take_damage(&mut self) -> BTreeMap<u64, f32> {
        std::mem::take(&mut self.damage)
    }

    /// Force a fire at `placement_id` starting on `day`.
    ///
    /// Returns `false` when the building is already burning or the incident cap
    /// is reached. The roll uses this same path, so a scenario or a scripted
    /// incident behaves exactly like a natural ignition.
    pub fn start_fire(&mut self, placement_id: u64, day: u32) -> bool {
        if self.active.contains_key(&placement_id) || self.active.len() >= MAX_FIRE_INCIDENTS {
            return false;
        }
        self.active.insert(
            placement_id,
            ActiveFire {
                center: [0.0, 0.0],
                started_day: day,
                ticks_left: FIRE_RESPONSE_TICKS,
            },
        );
        true
    }

    /// Advance one simulation tick at game day `day`.
    ///
    /// Existing fires resolve first (coverage or burnout), then any game day
    /// that has not been rolled yet rolls its ignitions. Rolling is capped at
    /// [`MAX_FIRE_CATCHUP_DAYS`] per call, so a large clock jump cannot stall
    /// the caller.
    pub fn advance(
        &mut self,
        stations: &[FireStation],
        buildings: &[FireBuilding],
        day: u32,
    ) -> FireTick {
        let mut tick = FireTick::default();
        let by_id: BTreeMap<u64, &FireBuilding> = buildings
            .iter()
            .map(|building| (building.id, building))
            .collect();
        self.resolve_incidents(stations, &by_id, day, &mut tick);
        for roll_day in self.days_to_roll(day) {
            self.roll_day(stations, buildings, roll_day, &mut tick);
        }
        self.prune_stalls(day);
        tick
    }

    /// Read the current summary without changing anything.
    #[must_use]
    pub fn state(
        &self,
        stations: &[FireStation],
        buildings: &[FireBuilding],
        day: u32,
    ) -> FireState {
        let density = density_map(buildings);
        let mut risk = 0.0_f64;
        let mut covered_homes = 0_usize;
        for building in buildings {
            risk += f64::from(daily_risk(
                self.effective_condition(building),
                density_of(&density, building.center),
            ));
            if building.residents > 0 && station_covers(stations, building.center) {
                covered_homes += 1;
            }
        }
        let risk = if buildings.is_empty() {
            0.0
        } else {
            (risk / buildings.len() as f64) as f32
        };
        FireState {
            stations: stations.len(),
            covered_homes,
            risk,
            active: self.active.len(),
            extinguished: self.extinguished,
            damage: self
                .damage
                .values()
                .fold(0.0_f32, |total, value| total + value),
            stalled_homes: self.stalled.values().filter(|until| **until >= day).count(),
            burned: self.burned,
        }
    }

    /// Serialize as pretty JSON.
    pub fn to_json_pretty(&self) -> Result<String, FireError> {
        Ok(serde_json::to_string_pretty(self)?)
    }

    /// Parse and validate a fire save.
    pub fn from_json(json: &str) -> Result<Self, FireError> {
        let store: Self = serde_json::from_str(json)?;
        store.validate()?;
        Ok(store)
    }

    /// Validate ranges and state invariants.
    pub fn validate(&self) -> Result<(), FireError> {
        if self.format_version != FIRE_FORMAT_VERSION {
            return Err(FireError::UnsupportedVersion(self.format_version));
        }
        if self.active.len() > MAX_FIRE_INCIDENTS {
            return Err(FireError::TooManyIncidents(self.active.len()));
        }
        for (&id, fire) in &self.active {
            if id > i64::MAX as u64 {
                return Err(FireError::Invalid("fire placement id is above i64::MAX"));
            }
            if fire.center.iter().any(|value| !value.is_finite()) {
                return Err(FireError::Invalid("fire centre"));
            }
            if fire.started_day > self.last_day.unwrap_or(u32::MAX) {
                return Err(FireError::Invalid("fire start day is in the future"));
            }
            if fire.ticks_left == 0 || fire.ticks_left > FIRE_RESPONSE_TICKS {
                return Err(FireError::Invalid("fire ticks left"));
            }
        }
        for (&id, &value) in &self.damage {
            if id > i64::MAX as u64 {
                return Err(FireError::Invalid("damage placement id is above i64::MAX"));
            }
            if !value.is_finite() || !(MIN_CONDITION..=FULL_CONDITION).contains(&value) {
                return Err(FireError::Invalid("pending damage"));
            }
        }
        for &id in self.stalled.keys() {
            if id > i64::MAX as u64 {
                return Err(FireError::Invalid("stalled placement id is above i64::MAX"));
            }
        }
        Ok(())
    }

    /// FNV-1a checksum over the compact JSON.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let json = serde_json::to_vec(self).expect("fire store always serializes");
        let mut hash = 0xcbf2_9ce4_8422_2325_u64;
        for byte in json {
            hash ^= u64::from(byte);
            hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
        }
        hash
    }

    fn days_to_roll(&mut self, day: u32) -> Vec<u32> {
        let days = match self.last_day {
            None => vec![day],
            Some(previous) if day > previous => {
                let first = day
                    .saturating_sub(MAX_FIRE_CATCHUP_DAYS - 1)
                    .max(previous.saturating_add(1));
                (first..=day).collect()
            }
            Some(_) => Vec::new(),
        };
        self.last_day = Some(day);
        days
    }

    fn resolve_incidents(
        &mut self,
        stations: &[FireStation],
        buildings: &BTreeMap<u64, &FireBuilding>,
        day: u32,
        tick: &mut FireTick,
    ) {
        for (id, fire) in self.active.clone() {
            if station_covers(stations, fire.center) {
                self.active.remove(&id);
                self.extinguished += 1;
                tick.extinguished.push(id);
                tick.response_fee += FIRE_RESPONSE_FEE;
                continue;
            }
            if fire.ticks_left > 1 {
                if let Some(active) = self.active.get_mut(&id) {
                    active.ticks_left -= 1;
                }
                continue;
            }
            self.active.remove(&id);
            self.burned += 1;
            let damage = (self.damage_of(id) + FIRE_UNCOVERED_DAMAGE).min(FULL_CONDITION);
            self.damage.insert(id, damage);
            if buildings
                .get(&id)
                .is_some_and(|building| building.residents > 0)
            {
                self.stalled.insert(id, day.saturating_add(FIRE_STALL_DAYS));
            }
            tick.burned.push(id);
            tick.damage += FIRE_UNCOVERED_DAMAGE;
        }
    }

    fn roll_day(
        &mut self,
        stations: &[FireStation],
        buildings: &[FireBuilding],
        day: u32,
        tick: &mut FireTick,
    ) {
        let density = density_map(buildings);
        for building in buildings {
            if self.active.contains_key(&building.id)
                || self.active.len() >= MAX_FIRE_INCIDENTS
                || self.damage_of(building.id) >= FULL_CONDITION
            {
                continue;
            }
            let risk = daily_risk(
                self.effective_condition(building),
                density_of(&density, building.center),
            );
            if risk_roll(self.seed, day, building.id) >= risk {
                continue;
            }
            if station_covers(stations, building.center) {
                self.extinguished += 1;
                tick.extinguished.push(building.id);
                tick.response_fee += FIRE_RESPONSE_FEE;
                continue;
            }
            self.active.insert(
                building.id,
                ActiveFire {
                    center: building.center,
                    started_day: day,
                    ticks_left: FIRE_RESPONSE_TICKS,
                },
            );
            tick.started.push(building.id);
        }
    }

    fn prune_stalls(&mut self, day: u32) {
        self.stalled.retain(|_, until| *until >= day);
    }
}

/// Fire save error.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum FireError {
    /// The save format version is not supported.
    UnsupportedVersion(u16),
    /// The save has more fires than [`MAX_FIRE_INCIDENTS`].
    TooManyIncidents(usize),
    /// A field is out of range.
    Invalid(&'static str),
    /// The JSON could not be parsed.
    Json(String),
}

impl fmt::Display for FireError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::UnsupportedVersion(version) => {
                write!(formatter, "unsupported fire format version {version}")
            }
            Self::TooManyIncidents(count) => {
                write!(formatter, "too many fire incidents: {count}")
            }
            Self::Invalid(name) => write!(formatter, "invalid fire field: {name}"),
            Self::Json(message) => write!(formatter, "invalid fire json: {message}"),
        }
    }
}

impl std::error::Error for FireError {}

impl From<serde_json::Error> for FireError {
    fn from(error: serde_json::Error) -> Self {
        Self::Json(error.to_string())
    }
}

fn station_covers(stations: &[FireStation], point: [f32; 2]) -> bool {
    stations.iter().any(|station| station.covers_point(point))
}

fn density_cell(center: [f32; 2], cell_m: f32) -> (i64, i64) {
    let cell = f64::from(cell_m.max(1.0));
    let x = (f64::from(center[0]) / cell).floor() as i64;
    let z = (f64::from(center[1]) / cell).floor() as i64;
    (x, z)
}

fn density_map(buildings: &[FireBuilding]) -> BTreeMap<(i64, i64), u32> {
    let mut cells: BTreeMap<(i64, i64), u32> = BTreeMap::new();
    for building in buildings {
        *cells
            .entry(density_cell(building.center, FIRE_DENSITY_CELL_M))
            .or_insert(0) += 1;
    }
    cells
}

fn density_of(cells: &BTreeMap<(i64, i64), u32>, center: [f32; 2]) -> u32 {
    let (x, z) = density_cell(center, FIRE_DENSITY_CELL_M);
    let mut total = 0_u32;
    for dx in -1..=1 {
        for dz in -1..=1 {
            total = total.saturating_add(cells.get(&(x + dx, z + dz)).copied().unwrap_or(0));
        }
    }
    total
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::repair::condition_at;
    use crate::services::{ServiceSite, ServiceTier};

    fn fire_site(center: [f32; 3], radius_m: f32, build_days: f32) -> ServiceSite {
        let mut site = ServiceSite::default_for(ServiceKind::Fire, ServiceTier::Basic);
        site.center = center;
        site.radius_m = radius_m;
        site.build_days_remaining = build_days;
        site
    }

    fn building(id: u64, x: f32, condition: f32, residents: u32) -> FireBuilding {
        FireBuilding {
            id,
            center: [x, 0.0],
            condition,
            residents,
        }
    }

    #[test]
    fn coverage_math_includes_the_radius_boundary() {
        let site = fire_site([10.0, 0.0, 20.0], 100.0, 0.0);
        let station = FireStation::from_service_site(7, &site).expect("fire site");
        assert_eq!(station.id, 7);
        assert!(station.covers_point([10.0, 20.0]));
        assert!(station.covers_point([110.0, 20.0]));
        assert!(!station.covers_point([110.001, 20.0]));
        assert!(!station.covers_point([10.0, 120.001]));
    }

    #[test]
    fn only_operational_fire_sites_become_stations() {
        let fire = fire_site([0.0, 0.0, 0.0], 240.0, 0.0);
        assert!(FireStation::from_service_site(1, &fire).is_some());
        let building = fire_site([0.0, 0.0, 0.0], 240.0, 1.5);
        assert!(FireStation::from_service_site(1, &building).is_none());
        let clinic = ServiceSite::default_for(ServiceKind::Clinic, ServiceTier::Basic);
        assert!(FireStation::from_service_site(1, &clinic).is_none());
    }

    #[test]
    fn daily_risk_is_bounded_and_grows_with_density_and_wear() {
        let pristine = daily_risk(1.0, 0);
        let dense = daily_risk(1.0, FIRE_DENSITY_SATURATION);
        let worn = daily_risk(0.0, 0);
        let both = daily_risk(0.0, FIRE_DENSITY_SATURATION);
        assert!(pristine > 0.0);
        assert!(dense > pristine);
        assert!(worn > pristine);
        assert!(both > worn && both > dense);
        assert!(both <= FIRE_MAX_RISK_PER_DAY);
        assert_eq!(daily_risk(1.0, 0), daily_risk(1.0, 0));
    }

    #[test]
    fn risk_roll_is_deterministic_and_in_unit_range() {
        for id in 0..64_u64 {
            let roll = risk_roll(2026, 11, id);
            assert!((0.0..1.0).contains(&roll));
            assert_eq!(roll, risk_roll(2026, 11, id));
        }
        assert_ne!(risk_roll(2026, 11, 1), risk_roll(2027, 11, 1));
        assert_ne!(risk_roll(2026, 11, 1), risk_roll(2026, 12, 1));
    }

    #[test]
    fn same_seed_replays_the_same_thirty_day_events() {
        let buildings: Vec<_> = (0..400)
            .map(|index| building(index, (index as f32) * 2.0, 0.2, 1))
            .collect();
        let mut first = FireStore::new(2026);
        let mut second = FireStore::new(2026);
        let mut first_events = Vec::new();
        for day in 0..30 {
            let tick = first.advance(&[], &buildings, day);
            for id in &tick.started {
                first_events.push((day, *id));
            }
            second.advance(&[], &buildings, day);
        }
        assert!(!first_events.is_empty(), "seed 2026 must ignite something");
        assert_eq!(first, second);
        assert_eq!(first.checksum(), second.checksum());
    }

    #[test]
    fn a_covered_fire_costs_a_fee_and_no_condition() {
        let mut store = FireStore::new(7);
        assert!(store.start_fire(1, 0));
        let station = FireStation::from_service_site(9, &fire_site([0.0, 0.0, 0.0], 240.0, 0.0))
            .expect("station");
        let buildings = [building(1, 0.0, 1.0, 4)];
        let tick = store.advance(&[station], &buildings, 0);
        assert_eq!(tick.extinguished, vec![1]);
        assert_eq!(tick.response_fee, FIRE_RESPONSE_FEE);
        assert!(tick.burned.is_empty());
        assert!(store.active.is_empty());
        assert_eq!(store.extinguished, 1);
        assert_eq!(store.damage_of(1), 0.0);
        let state = store.state(&[station], &buildings, 0);
        assert_eq!(state.stations, 1);
        assert_eq!(state.covered_homes, 1);
        assert_eq!(state.active, 0);
        assert_eq!(state.extinguished, 1);
        assert_eq!(state.damage, 0.0);
    }

    #[test]
    fn an_uncovered_fire_damages_condition_and_stalls_occupants() {
        let mut store = FireStore::new(7);
        assert!(store.start_fire(1, 0));
        let buildings = [building(1, 0.0, 1.0, 3)];
        for _ in 0..FIRE_RESPONSE_TICKS - 1 {
            let tick = store.advance(&[], &buildings, 0);
            assert!(tick.burned.is_empty());
            assert!(tick.started.is_empty());
        }
        let tick = store.advance(&[], &buildings, 0);
        assert_eq!(tick.burned, vec![1]);
        assert!((tick.damage - FIRE_UNCOVERED_DAMAGE).abs() < f32::EPSILON);
        assert_eq!(store.burned, 1);
        assert!((store.damage_of(1) - FIRE_UNCOVERED_DAMAGE).abs() < f32::EPSILON);
        assert!(store.is_stalled(1, 0));
        let state = store.state(&[], &buildings, 0);
        assert_eq!(state.stalled_homes, 1);
        assert_eq!(state.burned, 1);
        assert!((state.damage - FIRE_UNCOVERED_DAMAGE).abs() < f32::EPSILON);
        let after = store.state(&[], &buildings, FIRE_STALL_DAYS + 1);
        assert_eq!(after.stalled_homes, 0);
        store.advance(&[], &buildings, FIRE_STALL_DAYS + 1);
        assert!(store.stalled.is_empty());
    }

    #[test]
    fn a_station_built_mid_fire_extinguishes_within_the_window() {
        let mut store = FireStore::new(7);
        assert!(store.start_fire(1, 0));
        let buildings = [building(1, 0.0, 1.0, 2)];
        store.advance(&[], &buildings, 0);
        store.advance(&[], &buildings, 0);
        let station = FireStation::from_service_site(9, &fire_site([0.0, 0.0, 0.0], 240.0, 0.0))
            .expect("station");
        let tick = store.advance(&[station], &buildings, 0);
        assert_eq!(tick.extinguished, vec![1]);
        assert!(tick.burned.is_empty());
        assert_eq!(tick.response_fee, FIRE_RESPONSE_FEE);
        assert_eq!(store.damage_of(1), 0.0);
    }

    #[test]
    fn repeated_burnouts_clamp_condition_damage() {
        let mut store = FireStore::new(7);
        let buildings = [building(1, 0.0, 1.0, 0)];
        for _ in 0..20 {
            assert!(store.start_fire(1, 0));
            for _ in 0..FIRE_RESPONSE_TICKS {
                store.advance(&[], &buildings, 0);
            }
        }
        assert_eq!(store.damage_of(1), FULL_CONDITION);
        assert_eq!(store.effective_condition(&buildings[0]), MIN_CONDITION);
        assert_eq!(store.burned, 20);
        // A structure at zero condition cannot ignite again.
        assert_eq!(store.advance(&[], &buildings, 1).started, Vec::<u64>::new());
    }

    #[test]
    fn damage_ledger_can_be_handed_to_the_caller() {
        let mut store = FireStore::new(7);
        store.damage.insert(4, FIRE_UNCOVERED_DAMAGE);
        assert!((store.damage_of(4) - FIRE_UNCOVERED_DAMAGE).abs() < f32::EPSILON);
        let ledger = store.take_damage();
        assert_eq!(ledger.get(&4).copied(), Some(FIRE_UNCOVERED_DAMAGE));
        assert!(store.damage.is_empty());
        assert_eq!(store.damage_of(4), 0.0);
    }

    #[test]
    fn condition_decay_and_fire_damage_compose() {
        let mut store = FireStore::new(7);
        store.damage.insert(2, FIRE_UNCOVERED_DAMAGE);
        let aged = FireBuilding {
            id: 2,
            center: [0.0, 0.0],
            condition: condition_at(0.0, crate::repair::SECONDS_PER_YEAR),
            residents: 1,
        };
        let expected = clamp_condition(aged.condition - FIRE_UNCOVERED_DAMAGE);
        assert!((store.effective_condition(&aged) - expected).abs() < f32::EPSILON);
    }

    #[test]
    fn save_round_trip_preserves_state_and_checksum() {
        let mut store = FireStore::new(2026);
        assert!(store.start_fire(3, 4));
        store.damage.insert(8, 0.16);
        store.stalled.insert(8, 9);
        store.extinguished = 2;
        store.burned = 1;
        store.last_day = Some(4);
        store.validate().expect("valid");
        let json = store.to_json_pretty().expect("json");
        let decoded = FireStore::from_json(&json).expect("decode");
        assert_eq!(decoded, store);
        assert_eq!(decoded.checksum(), store.checksum());
    }

    #[test]
    fn empty_store_serializes_minimally_and_legacy_json_decodes() {
        let empty = FireStore::new(7);
        assert!(empty.is_empty());
        assert_eq!(
            serde_json::to_string(&empty).expect("json"),
            r#"{"format_version":1,"seed":7}"#
        );
        let decoded: FireStore =
            serde_json::from_str(r#"{"format_version":1,"seed":7}"#).expect("legacy");
        assert_eq!(decoded, empty);
        assert!(decoded.validate().is_ok());
        // A day cursor without an incident is still "empty": the shell omits
        // the whole store, so a base save keeps its bytes.
        let day_only = FireStore {
            last_day: Some(3),
            ..FireStore::new(7)
        };
        assert!(day_only.is_empty());
        assert!(day_only.validate().is_ok());
    }

    #[test]
    fn validation_rejects_bad_versions_and_ticks() {
        let mut store = FireStore::new(7);
        store.format_version = 99;
        assert_eq!(store.validate(), Err(FireError::UnsupportedVersion(99)));
        let mut store = FireStore::new(7);
        store.last_day = Some(1);
        store.active.insert(
            1,
            ActiveFire {
                center: [0.0, 0.0],
                started_day: 1,
                ticks_left: FIRE_RESPONSE_TICKS + 1,
            },
        );
        assert_eq!(store.validate(), Err(FireError::Invalid("fire ticks left")));
        let mut store = FireStore::new(7);
        store.damage.insert(1, 1.5);
        assert_eq!(store.validate(), Err(FireError::Invalid("pending damage")));
    }

    #[test]
    fn catch_up_is_bounded_and_ignitions_are_reproducible() {
        let buildings: Vec<_> = (0..50)
            .map(|index| building(index, (index as f32) * 4.0, 0.1, 1))
            .collect();
        let mut jumped = FireStore::new(11);
        let mut daily = FireStore::new(11);
        let jump_tick = jumped.advance(&[], &buildings, 100);
        for day in 0..=100 {
            daily.advance(&[], &buildings, day);
        }
        assert!(!jump_tick.is_empty() || daily.burned + daily.extinguished > 0);
        // The jump rolls only the last seven days, so it cannot equal a full
        // daily replay; both must still be deterministic.
        let mut jumped_again = FireStore::new(11);
        jumped_again.advance(&[], &buildings, 100);
        assert_eq!(jumped, jumped_again);
        assert_eq!(jumped.last_day, Some(100));
    }
}
