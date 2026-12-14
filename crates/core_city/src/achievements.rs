//! Deterministic city achievements derived from city statistics.
//!
//! An achievement is a one-time record that the city reached a milestone. The
//! unlocked set stores the game day each achievement was first earned, so a
//! reload never re-awards one and the HUD can show when it happened. Achievements
//! can be tracked for the whole world and for individual settlements.
//!
//! [`evaluate`] is a pure predicate over a plain [`AchievementStats`] snapshot:
//! it has no clock, seed, RNG, or floating-point accumulation, and returns
//! achievements in the stable [`AchievementId::ALL`] order. [`AchievementState`]
//! records the first unlock day and ignores later matches.
//!
//! # Neutral saves
//!
//! The unlocked maps are omitted from JSON while empty, so an empty state
//! serializes as `{}`. Embedding that with
//! `#[serde(default, skip_serializing_if = "AchievementState::is_empty")]`
//! leaves a legacy save byte-identical until the first achievement is earned.

use std::collections::{BTreeMap, BTreeSet};
use std::error::Error;
use std::fmt;

use serde::{Deserialize, Serialize};

/// Largest game day accepted for an unlock.
pub const MAX_ACHIEVEMENT_DAY: u32 = 3_650_000;

/// Maximum settlements with achievement state in one save.
pub const MAX_ACHIEVEMENT_SETTLEMENTS: usize = 1_000;

/// Minimum workforce qualification share that earns `school_grad`.
pub const SCHOOL_GRAD_THRESHOLD: f32 = 0.75;

/// Minimum mean hygiene that earns `clean_city`.
pub const CLEAN_CITY_HYGIENE_THRESHOLD: f32 = 0.8;

const FNV_OFFSET_BASIS: u64 = 0xcbf2_9ce4_8422_2325;
const FNV_PRIME: u64 = 0x0000_0100_0000_01b3;

/// One achievement that can be unlocked.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AchievementId {
    /// The city built its first road.
    FirstRoad,
    /// The city completed its first home.
    FirstHome,
    /// The city gained its first job.
    FirstJob,
    /// The city reached 100 residents.
    Population100,
    /// The city reached 1,000 residents.
    Population1000,
    /// The city treasury ran a positive balance.
    BudgetPositive,
    /// One resident rode public transit.
    TransitRider,
    /// A fire was extinguished by the fire service.
    FireRescued,
    /// The workforce reached the qualification threshold.
    SchoolGrad,
    /// The city built its first park.
    ParkBuilt,
    /// The city built its first landmark.
    LandmarkBuilt,
    /// The city reached the hygiene threshold.
    CleanCity,
}

impl AchievementId {
    /// Every achievement, in stable evaluation and display order.
    pub const ALL: [Self; 12] = [
        Self::FirstRoad,
        Self::FirstHome,
        Self::FirstJob,
        Self::Population100,
        Self::Population1000,
        Self::BudgetPositive,
        Self::TransitRider,
        Self::FireRescued,
        Self::SchoolGrad,
        Self::ParkBuilt,
        Self::LandmarkBuilt,
        Self::CleanCity,
    ];

    /// Stable lowercase identifier used by the save and UI.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::FirstRoad => "first_road",
            Self::FirstHome => "first_home",
            Self::FirstJob => "first_job",
            Self::Population100 => "population_100",
            Self::Population1000 => "population_1000",
            Self::BudgetPositive => "budget_positive",
            Self::TransitRider => "transit_rider",
            Self::FireRescued => "fire_rescued",
            Self::SchoolGrad => "school_grad",
            Self::ParkBuilt => "park_built",
            Self::LandmarkBuilt => "landmark_built",
            Self::CleanCity => "clean_city",
        }
    }

    /// Localization key for the display name.
    #[must_use]
    pub const fn name_key(self) -> &'static str {
        match self {
            Self::FirstRoad => "base.ui.achievement.first_road",
            Self::FirstHome => "base.ui.achievement.first_home",
            Self::FirstJob => "base.ui.achievement.first_job",
            Self::Population100 => "base.ui.achievement.population_100",
            Self::Population1000 => "base.ui.achievement.population_1000",
            Self::BudgetPositive => "base.ui.achievement.budget_positive",
            Self::TransitRider => "base.ui.achievement.transit_rider",
            Self::FireRescued => "base.ui.achievement.fire_rescued",
            Self::SchoolGrad => "base.ui.achievement.school_grad",
            Self::ParkBuilt => "base.ui.achievement.park_built",
            Self::LandmarkBuilt => "base.ui.achievement.landmark_built",
            Self::CleanCity => "base.ui.achievement.clean_city",
        }
    }

    /// Parse a stable identifier.
    #[must_use]
    pub fn parse(value: &str) -> Option<Self> {
        match value.trim().to_ascii_lowercase().as_str() {
            "first_road" => Some(Self::FirstRoad),
            "first_home" => Some(Self::FirstHome),
            "first_job" => Some(Self::FirstJob),
            "population_100" => Some(Self::Population100),
            "population_1000" => Some(Self::Population1000),
            "budget_positive" => Some(Self::BudgetPositive),
            "transit_rider" => Some(Self::TransitRider),
            "fire_rescued" => Some(Self::FireRescued),
            "school_grad" => Some(Self::SchoolGrad),
            "park_built" => Some(Self::ParkBuilt),
            "landmark_built" => Some(Self::LandmarkBuilt),
            "clean_city" => Some(Self::CleanCity),
            _ => None,
        }
    }

    /// Whether `stats` meets this achievement's condition.
    #[must_use]
    fn condition(self, stats: &AchievementStats) -> bool {
        match self {
            Self::FirstRoad => stats.roads >= 1,
            Self::FirstHome => stats.homes >= 1,
            Self::FirstJob => stats.jobs >= 1,
            Self::Population100 => stats.population >= 100,
            Self::Population1000 => stats.population >= 1_000,
            Self::BudgetPositive => stats.balance.is_finite() && stats.balance > 0.0,
            Self::TransitRider => stats.transit_riders >= 1,
            Self::FireRescued => stats.fires_extinguished >= 1,
            Self::SchoolGrad => {
                stats.qualified_share.is_finite() && stats.qualified_share >= SCHOOL_GRAD_THRESHOLD
            }
            Self::ParkBuilt => stats.parks >= 1,
            Self::LandmarkBuilt => stats.landmarks >= 1,
            Self::CleanCity => {
                stats.hygiene.is_finite() && stats.hygiene >= CLEAN_CITY_HYGIENE_THRESHOLD
            }
        }
    }
}

impl fmt::Display for AchievementId {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(self.as_str())
    }
}

/// Plain city statistics used to evaluate achievements.
///
/// The default value has no roads, homes, jobs, residents, or money and
/// unlocks nothing. `tourists` is carried for future tourism achievements and
/// does not gate a v1 achievement.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct AchievementStats {
    /// Residents living in the city.
    pub population: u64,
    /// Available job slots.
    pub jobs: u64,
    /// Completed homes.
    pub homes: u64,
    /// Built road segments.
    pub roads: u64,
    /// Treasury balance.
    pub balance: f64,
    /// Tourists currently visiting.
    pub tourists: u64,
    /// Residents who rode public transit.
    pub transit_riders: u64,
    /// Fires extinguished by the fire service.
    pub fires_extinguished: u64,
    /// Mean workforce qualification share, `0.0..=1.0`.
    pub qualified_share: f32,
    /// Built parks.
    pub parks: u64,
    /// Built landmarks.
    pub landmarks: u64,
    /// Mean household hygiene, `0.0..=1.0`.
    pub hygiene: f32,
}

/// Every achievement satisfied by `stats`, in [`AchievementId::ALL`] order.
#[must_use]
pub fn evaluate(stats: &AchievementStats) -> Vec<AchievementId> {
    AchievementId::ALL
        .into_iter()
        .filter(|id| id.condition(stats))
        .collect()
}

/// Persisted achievement unlocks for a world and its settlements.
///
/// Both maps store the first game day each achievement was earned, and
/// `claimed` records world achievements the player has claimed. Empty fields
/// are omitted from JSON, so a fresh state serializes as `{}` and leaves a
/// legacy save byte-identical. Settlement ids are keyed with `0` free for an
/// unassigned scope.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct AchievementState {
    /// World-level unlocked achievements and their first unlock day.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub unlocked: BTreeMap<AchievementId, u32>,
    /// World-level achievements the player has claimed.
    #[serde(default, skip_serializing_if = "BTreeSet::is_empty")]
    pub claimed: BTreeSet<AchievementId>,
    /// Per-settlement unlocked achievements keyed by settlement id.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub settlements: BTreeMap<u64, BTreeMap<AchievementId, u32>>,
}

impl AchievementState {
    /// An empty state.
    #[must_use]
    pub fn new() -> Self {
        Self::default()
    }

    /// Whether no world or settlement achievement is unlocked.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.unlocked.is_empty() && self.claimed.is_empty() && self.settlements.is_empty()
    }

    /// Whether the world has unlocked `id`.
    #[must_use]
    pub fn is_unlocked(&self, id: AchievementId) -> bool {
        self.unlocked.contains_key(&id)
    }

    /// The world unlock day for `id`, if unlocked.
    #[must_use]
    pub fn unlocked_day(&self, id: AchievementId) -> Option<u32> {
        self.unlocked.get(&id).copied()
    }

    /// Whether `settlement_id` has unlocked `id`.
    #[must_use]
    pub fn settlement_is_unlocked(&self, settlement_id: u64, id: AchievementId) -> bool {
        self.settlements
            .get(&settlement_id)
            .is_some_and(|set| set.contains_key(&id))
    }

    /// The unlock day for `id` in `settlement_id`, if unlocked.
    #[must_use]
    pub fn settlement_unlocked_day(&self, settlement_id: u64, id: AchievementId) -> Option<u32> {
        self.settlements
            .get(&settlement_id)
            .and_then(|set| set.get(&id))
            .copied()
    }

    /// Number of world-level achievements unlocked.
    #[must_use]
    pub fn unlocked_count(&self) -> usize {
        self.unlocked.len()
    }

    /// Whether the world has claimed `id`.
    #[must_use]
    pub fn is_claimed(&self, id: AchievementId) -> bool {
        self.claimed.contains(&id)
    }

    /// Number of world-level achievements claimed.
    #[must_use]
    pub fn claimed_count(&self) -> usize {
        self.claimed.len()
    }

    /// Claim an already unlocked world achievement.
    ///
    /// Returns `true` only when `id` is unlocked and not yet claimed. Claiming
    /// a locked or already claimed achievement changes nothing.
    pub fn claim(&mut self, id: AchievementId) -> bool {
        if !self.unlocked.contains_key(&id) || self.claimed.contains(&id) {
            return false;
        }
        self.claimed.insert(id)
    }

    /// Unlock a world achievement on `day`.
    ///
    /// Returns `true` only when this call newly unlocked it. Re-unlocking keeps
    /// the original day. Days above [`MAX_ACHIEVEMENT_DAY`] are clamped.
    pub fn unlock(&mut self, id: AchievementId, day: u32) -> bool {
        record_unlock(&mut self.unlocked, id, day)
    }

    /// Unlock a settlement achievement on `day`.
    ///
    /// Returns `true` only when this call newly unlocked it. Re-unlocking keeps
    /// the original day. Days above [`MAX_ACHIEVEMENT_DAY`] are clamped.
    pub fn unlock_for_settlement(
        &mut self,
        settlement_id: u64,
        id: AchievementId,
        day: u32,
    ) -> bool {
        if !self.settlements.contains_key(&settlement_id)
            && self.settlements.len() >= MAX_ACHIEVEMENT_SETTLEMENTS
        {
            return false;
        }
        let set = self.settlements.entry(settlement_id).or_default();
        record_unlock(set, id, day)
    }

    /// Evaluate city statistics and record newly unlocked world achievements.
    ///
    /// Returns only the achievements unlocked by this call, in canonical
    /// order. Re-evaluating the same statistics is idempotent and keeps each
    /// achievement's original unlock day.
    pub fn evaluate(&mut self, stats: &AchievementStats, day: u32) -> Vec<AchievementId> {
        let day = day.min(MAX_ACHIEVEMENT_DAY);
        evaluate(stats)
            .into_iter()
            .filter(|id| record_unlock(&mut self.unlocked, *id, day))
            .collect()
    }

    /// Evaluate city statistics and record newly unlocked settlement
    /// achievements.
    ///
    /// Returns only the achievements unlocked by this call, in canonical
    /// order. Re-evaluating is idempotent and keeps the original unlock day.
    pub fn evaluate_for_settlement(
        &mut self,
        settlement_id: u64,
        stats: &AchievementStats,
        day: u32,
    ) -> Vec<AchievementId> {
        let day = day.min(MAX_ACHIEVEMENT_DAY);
        let met = evaluate(stats);
        let is_new_scope = !self.settlements.contains_key(&settlement_id);
        if is_new_scope && !met.is_empty() && self.settlements.len() >= MAX_ACHIEVEMENT_SETTLEMENTS
        {
            return Vec::new();
        }
        let set = self.settlements.entry(settlement_id).or_default();
        met.into_iter()
            .filter(|id| record_unlock(set, *id, day))
            .collect()
    }

    /// Highest unlock day across the world and every settlement.
    #[must_use]
    pub fn max_day(&self) -> Option<u32> {
        let world = self.unlocked.values().copied().max();
        let settlements = self
            .settlements
            .values()
            .filter_map(|set| set.values().copied().max())
            .max();
        world.max(settlements)
    }

    /// Remove every world and settlement achievement.
    pub fn clear(&mut self) {
        self.unlocked.clear();
        self.claimed.clear();
        self.settlements.clear();
    }

    /// Validate saved days and scope bounds.
    ///
    /// Unknown achievement ids are already rejected by serde when the state is
    /// parsed.
    ///
    /// # Errors
    ///
    /// Returns [`AchievementError::Invalid`] for an unlock day above
    /// [`MAX_ACHIEVEMENT_DAY`] or a settlement id above `i64::MAX`, and
    /// [`AchievementError::TooManySettlements`] above the save limit.
    pub fn validate(&self) -> Result<(), AchievementError> {
        if self.settlements.len() > MAX_ACHIEVEMENT_SETTLEMENTS {
            return Err(AchievementError::TooManySettlements(self.settlements.len()));
        }
        for &day in self.unlocked.values() {
            if day > MAX_ACHIEVEMENT_DAY {
                return Err(AchievementError::Invalid("achievement day is out of range"));
            }
        }
        for id in &self.claimed {
            if !self.unlocked.contains_key(id) {
                return Err(AchievementError::Invalid(
                    "claimed achievement is not unlocked",
                ));
            }
        }
        for (&settlement_id, set) in &self.settlements {
            if settlement_id > i64::MAX as u64 {
                return Err(AchievementError::Invalid(
                    "achievement settlement id is above i64::MAX",
                ));
            }
            if set.len() > AchievementId::ALL.len() {
                return Err(AchievementError::Invalid(
                    "settlement achievement set is too large",
                ));
            }
            for &day in set.values() {
                if day > MAX_ACHIEVEMENT_DAY {
                    return Err(AchievementError::Invalid("achievement day is out of range"));
                }
            }
        }
        Ok(())
    }

    /// Serialize as pretty JSON.
    ///
    /// # Errors
    ///
    /// Returns [`AchievementError::Json`] if serialization fails.
    pub fn to_json_pretty(&self) -> Result<String, AchievementError> {
        Ok(serde_json::to_string_pretty(self)?)
    }

    /// Parse and validate an achievement save.
    ///
    /// # Errors
    ///
    /// Returns [`AchievementError::Json`] for malformed JSON or an unknown
    /// achievement id, and any validation error from [`Self::validate`].
    pub fn from_json(json: &str) -> Result<Self, AchievementError> {
        let state: Self = serde_json::from_str(json)?;
        state.validate()?;
        Ok(state)
    }

    /// FNV-1a checksum over the compact JSON.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let json = serde_json::to_vec(self).expect("achievement state always serializes");
        let mut hash = FNV_OFFSET_BASIS;
        for byte in json {
            hash ^= u64::from(byte);
            hash = hash.wrapping_mul(FNV_PRIME);
        }
        hash
    }
}

fn record_unlock(set: &mut BTreeMap<AchievementId, u32>, id: AchievementId, day: u32) -> bool {
    if set.contains_key(&id) {
        return false;
    }
    set.insert(id, day.min(MAX_ACHIEVEMENT_DAY));
    true
}

/// Achievement save/validation error.
#[derive(Debug)]
pub enum AchievementError {
    /// JSON parse/serialize error.
    Json(serde_json::Error),
    /// A stored field is out of range.
    Invalid(&'static str),
    /// Too many settlements carry achievement state.
    TooManySettlements(usize),
}

impl fmt::Display for AchievementError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Json(error) => write!(formatter, "achievement JSON error: {error}"),
            Self::Invalid(message) => write!(formatter, "invalid achievements: {message}"),
            Self::TooManySettlements(count) => write!(
                formatter,
                "achievements have {count} settlements; limit is {MAX_ACHIEVEMENT_SETTLEMENTS}"
            ),
        }
    }
}

impl Error for AchievementError {}

impl From<serde_json::Error> for AchievementError {
    fn from(error: serde_json::Error) -> Self {
        Self::Json(error)
    }
}

#[cfg(test)]
mod tests {
    use std::collections::BTreeSet;

    use super::*;

    #[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
    struct SaveEnvelope {
        households: u32,
        #[serde(default, skip_serializing_if = "AchievementState::is_empty")]
        achievements: AchievementState,
    }

    fn stats_for_day(day: u32) -> AchievementStats {
        let d = u64::from(day);
        AchievementStats {
            population: d * 40,
            jobs: d,
            homes: d,
            roads: d,
            balance: if day >= 5 { 250.0 } else { -10.0 },
            tourists: d,
            transit_riders: if day >= 8 { d } else { 0 },
            fires_extinguished: if day >= 12 { 1 } else { 0 },
            qualified_share: if day >= 16 {
                SCHOOL_GRAD_THRESHOLD
            } else {
                0.25
            },
            parks: if day >= 20 { 1 } else { 0 },
            landmarks: if day >= 24 { 1 } else { 0 },
            hygiene: if day >= 28 {
                CLEAN_CITY_HYGIENE_THRESHOLD
            } else {
                0.4
            },
        }
    }

    #[test]
    fn ids_have_unique_stable_names_and_conditions() {
        let mut ids = BTreeSet::new();
        let mut keys = BTreeSet::new();
        for id in AchievementId::ALL {
            assert!(ids.insert(id.as_str()));
            assert!(keys.insert(id.name_key()));
            assert_eq!(AchievementId::parse(id.as_str()), Some(id));
            assert_eq!(id.to_string(), id.as_str());
        }
        assert_eq!(AchievementId::ALL.len(), 12);
        assert_eq!(AchievementId::parse("unknown"), None);
    }

    #[test]
    fn each_unlock_condition_matches_without_cross_unlocking() {
        let cases: [(AchievementStats, AchievementId); 12] = [
            (
                AchievementStats {
                    roads: 1,
                    ..AchievementStats::default()
                },
                AchievementId::FirstRoad,
            ),
            (
                AchievementStats {
                    homes: 1,
                    ..AchievementStats::default()
                },
                AchievementId::FirstHome,
            ),
            (
                AchievementStats {
                    jobs: 1,
                    ..AchievementStats::default()
                },
                AchievementId::FirstJob,
            ),
            (
                AchievementStats {
                    population: 100,
                    ..AchievementStats::default()
                },
                AchievementId::Population100,
            ),
            (
                AchievementStats {
                    population: 1_000,
                    ..AchievementStats::default()
                },
                AchievementId::Population1000,
            ),
            (
                AchievementStats {
                    balance: 0.01,
                    ..AchievementStats::default()
                },
                AchievementId::BudgetPositive,
            ),
            (
                AchievementStats {
                    transit_riders: 1,
                    ..AchievementStats::default()
                },
                AchievementId::TransitRider,
            ),
            (
                AchievementStats {
                    fires_extinguished: 1,
                    ..AchievementStats::default()
                },
                AchievementId::FireRescued,
            ),
            (
                AchievementStats {
                    qualified_share: SCHOOL_GRAD_THRESHOLD,
                    ..AchievementStats::default()
                },
                AchievementId::SchoolGrad,
            ),
            (
                AchievementStats {
                    parks: 1,
                    ..AchievementStats::default()
                },
                AchievementId::ParkBuilt,
            ),
            (
                AchievementStats {
                    landmarks: 1,
                    ..AchievementStats::default()
                },
                AchievementId::LandmarkBuilt,
            ),
            (
                AchievementStats {
                    hygiene: CLEAN_CITY_HYGIENE_THRESHOLD,
                    ..AchievementStats::default()
                },
                AchievementId::CleanCity,
            ),
        ];
        for (stats, expected) in cases {
            let unlocked = evaluate(&stats);
            assert!(unlocked.contains(&expected), "{expected} should unlock");
            if expected == AchievementId::Population1000 {
                assert_eq!(unlocked, vec![AchievementId::Population100, expected]);
            } else {
                assert_eq!(unlocked, vec![expected]);
            }
        }
    }

    #[test]
    fn default_and_below_threshold_stats_unlock_nothing() {
        assert!(evaluate(&AchievementStats::default()).is_empty());
        let below = AchievementStats {
            population: 99,
            balance: 0.0,
            qualified_share: SCHOOL_GRAD_THRESHOLD - 0.01,
            hygiene: CLEAN_CITY_HYGIENE_THRESHOLD - 0.01,
            ..AchievementStats::default()
        };
        assert!(evaluate(&below).is_empty());
        let bad = AchievementStats {
            balance: f64::NAN,
            qualified_share: f32::NAN,
            hygiene: f32::INFINITY,
            ..AchievementStats::default()
        };
        assert!(evaluate(&bad).is_empty());
    }

    #[test]
    fn unlock_is_one_time_and_keeps_first_day() {
        let mut state = AchievementState::new();
        assert!(state.unlock(AchievementId::FirstRoad, 3));
        assert!(!state.unlock(AchievementId::FirstRoad, 9));
        assert_eq!(state.unlocked_day(AchievementId::FirstRoad), Some(3));
        assert_eq!(state.unlocked_count(), 1);
        assert!(!state.is_empty());
    }

    #[test]
    fn evaluate_is_idempotent_and_records_new_unlocks_only() {
        let mut state = AchievementState::new();
        let stats = AchievementStats {
            roads: 4,
            homes: 2,
            ..AchievementStats::default()
        };
        assert_eq!(
            state.evaluate(&stats, 4),
            vec![AchievementId::FirstRoad, AchievementId::FirstHome]
        );
        assert_eq!(state.evaluate(&stats, 7), Vec::new());
        assert_eq!(state.unlocked_day(AchievementId::FirstRoad), Some(4));
        assert_eq!(state.evaluate(&AchievementStats::default(), 8), Vec::new());
    }

    #[test]
    fn per_settlement_state_is_independent() {
        let mut state = AchievementState::new();
        let stats = AchievementStats {
            roads: 1,
            ..AchievementStats::default()
        };
        assert_eq!(
            state.evaluate_for_settlement(7, &stats, 2),
            vec![AchievementId::FirstRoad]
        );
        assert!(!state.is_unlocked(AchievementId::FirstRoad));
        assert!(state.settlement_is_unlocked(7, AchievementId::FirstRoad));
        assert_eq!(
            state.settlement_unlocked_day(7, AchievementId::FirstRoad),
            Some(2)
        );
        assert_eq!(state.evaluate_for_settlement(7, &stats, 5), Vec::new());
        assert_eq!(
            state.evaluate_for_settlement(8, &stats, 6),
            vec![AchievementId::FirstRoad]
        );
        assert_eq!(state.max_day(), Some(6));
    }

    #[test]
    fn neutral_empty_json_and_legacy_save_are_unchanged() {
        let empty = AchievementState::new();
        assert!(empty.is_empty());
        assert_eq!(serde_json::to_string(&empty).expect("json"), "{}");
        assert_eq!(empty.max_day(), None);
        assert!(empty.validate().is_ok());

        let legacy = r#"{"households":3}"#;
        let decoded: SaveEnvelope = serde_json::from_str(legacy).expect("legacy decode");
        assert_eq!(decoded.achievements, AchievementState::new());
        assert_eq!(serde_json::to_string(&decoded).expect("encode"), legacy);
    }

    #[test]
    fn json_round_trip_preserves_state_and_checksum() {
        let mut state = AchievementState::new();
        let stats = stats_for_day(10);
        state.evaluate(&stats, 10);
        state.evaluate_for_settlement(3, &stats, 11);
        state.evaluate_for_settlement(9, &AchievementStats::default(), 12);

        let json = state.to_json_pretty().expect("json");
        let decoded = AchievementState::from_json(&json).expect("decode");
        assert_eq!(decoded, state);
        assert_eq!(decoded.checksum(), state.checksum());
        assert_eq!(decoded.max_day(), Some(11));
        for id in AchievementId::ALL {
            assert_eq!(decoded.is_unlocked(id), state.is_unlocked(id));
            assert_eq!(
                decoded.settlement_is_unlocked(3, id),
                state.settlement_is_unlocked(3, id)
            );
        }
    }

    #[test]
    fn validation_rejects_bad_day_and_unknown_ids() {
        let mut state = AchievementState::new();
        state
            .unlocked
            .insert(AchievementId::FirstRoad, MAX_ACHIEVEMENT_DAY + 1);
        assert!(matches!(
            state.validate(),
            Err(AchievementError::Invalid(_))
        ));

        let mut settlement = AchievementState::new();
        settlement.settlements.insert(
            i64::MAX as u64 + 1,
            BTreeMap::from([(AchievementId::FirstRoad, 1)]),
        );
        assert!(matches!(
            settlement.validate(),
            Err(AchievementError::Invalid(_))
        ));

        let bad_id = r#"{"unlocked":{"deleted_achievement":1}}"#;
        assert!(matches!(
            AchievementState::from_json(bad_id),
            Err(AchievementError::Json(_))
        ));
    }

    #[test]
    fn unlock_clamps_day_and_clear_resets_state() {
        let mut state = AchievementState::new();
        assert!(state.unlock(AchievementId::FirstHome, u32::MAX));
        assert_eq!(
            state.unlocked_day(AchievementId::FirstHome),
            Some(MAX_ACHIEVEMENT_DAY)
        );
        assert!(state.validate().is_ok());
        state.clear();
        assert!(state.is_empty());
        assert_eq!(state.max_day(), None);
    }

    #[test]
    fn thirty_day_evaluation_is_deterministic() {
        let mut first = AchievementState::new();
        let mut second = AchievementState::new();
        for day in 0..30 {
            let stats = stats_for_day(day);
            first.evaluate(&stats, day);
            second.evaluate(&stats, day);
        }
        assert_eq!(first, second);
        assert_eq!(first.checksum(), second.checksum());
        assert_eq!(second.checksum(), {
            let decoded =
                AchievementState::from_json(&first.to_json_pretty().expect("json")).expect("load");
            decoded.checksum()
        });
        assert_eq!(first.unlocked_count(), 12);
        assert_eq!(first.max_day(), Some(28));
        assert_eq!(first.unlocked_day(AchievementId::FirstRoad), Some(1));
        assert_eq!(first.unlocked_day(AchievementId::CleanCity), Some(28));
        let json = first.to_json_pretty().expect("json");
        assert_eq!(
            json,
            AchievementState::from_json(&json)
                .expect("reload")
                .to_json_pretty()
                .expect("reserialize")
        );
    }

    #[test]
    fn claim_requires_unlock_is_one_time_and_round_trips() {
        let mut state = AchievementState::new();
        assert!(!state.claim(AchievementId::FirstRoad));
        assert!(state.claim(AchievementId::FirstRoad) == false);
        assert!(state.unlock(AchievementId::FirstRoad, 3));
        assert!(state.claim(AchievementId::FirstRoad));
        assert!(!state.claim(AchievementId::FirstRoad));
        assert!(state.is_claimed(AchievementId::FirstRoad));
        assert!(!state.is_claimed(AchievementId::FirstHome));
        assert_eq!(state.claimed_count(), 1);
        assert!(!state.is_empty());

        let json = state.to_json_pretty().expect("json");
        assert!(json.contains("\"claimed\""));
        let decoded = AchievementState::from_json(&json).expect("decode");
        assert_eq!(decoded, state);
        assert_eq!(decoded.checksum(), state.checksum());
        assert!(decoded.is_claimed(AchievementId::FirstRoad));

        let mut claimed_only = AchievementState::new();
        claimed_only.claimed.insert(AchievementId::FirstHome);
        assert!(claimed_only.validate().is_err());

        state.clear();
        assert!(state.is_empty());
        assert_eq!(state.claimed_count(), 0);
    }

    #[test]
    fn settlement_cap_is_enforced() {
        let mut state = AchievementState::new();
        let stats = AchievementStats {
            roads: 1,
            ..AchievementStats::default()
        };
        for id in 0..MAX_ACHIEVEMENT_SETTLEMENTS as u64 {
            assert_eq!(
                state.evaluate_for_settlement(id, &stats, 1),
                vec![AchievementId::FirstRoad]
            );
        }
        assert!(state
            .evaluate_for_settlement(MAX_ACHIEVEMENT_SETTLEMENTS as u64, &stats, 2)
            .is_empty());
        assert!(!state.unlock_for_settlement(
            MAX_ACHIEVEMENT_SETTLEMENTS as u64,
            AchievementId::FirstHome,
            2
        ));
        assert!(state.validate().is_ok());
    }
}
