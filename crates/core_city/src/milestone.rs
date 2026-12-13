//! Population milestone rewards.
//!
//! A milestone is a one-time funds grant that the city earns automatically
//! when its population first reaches a threshold. The claimed set is
//! persisted with [`crate::CityRuntime`] so a reload never pays a reward
//! twice. Empty state is omitted from JSON, which keeps pre-milestone saves
//! byte-identical.

use std::collections::BTreeSet;
use std::fmt;

use serde::{Deserialize, Serialize};

/// One population milestone and its reward.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Milestone {
    /// Stable save/UI id. Never rename a shipped id.
    pub id: &'static str,
    /// Population required to earn the reward.
    pub threshold: u64,
    /// One-time treasury grant in cost units.
    pub funds: f64,
    /// Localization key for the display name.
    pub name_key: &'static str,
}

/// Every milestone, in ascending threshold order.
pub const MILESTONES: [Milestone; 6] = [
    Milestone {
        id: "pop_100",
        threshold: 100,
        funds: 500.0,
        name_key: "base.ui.milestone.pop_100",
    },
    Milestone {
        id: "pop_500",
        threshold: 500,
        funds: 2_000.0,
        name_key: "base.ui.milestone.pop_500",
    },
    Milestone {
        id: "pop_2000",
        threshold: 2_000,
        funds: 10_000.0,
        name_key: "base.ui.milestone.pop_2000",
    },
    Milestone {
        id: "pop_10000",
        threshold: 10_000,
        funds: 50_000.0,
        name_key: "base.ui.milestone.pop_10000",
    },
    Milestone {
        id: "pop_50000",
        threshold: 50_000,
        funds: 250_000.0,
        name_key: "base.ui.milestone.pop_50000",
    },
    Milestone {
        id: "pop_250000",
        threshold: 250_000,
        funds: 1_000_000.0,
        name_key: "base.ui.milestone.pop_250000",
    },
];

/// Find a milestone by its stable id.
#[must_use]
pub fn milestone(id: &str) -> Option<&'static Milestone> {
    MILESTONES.iter().find(|milestone| milestone.id == id)
}

/// Persisted one-time reward bookkeeping.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct MilestoneState {
    /// Ids already paid. Ordered for deterministic serialization.
    #[serde(default, skip_serializing_if = "BTreeSet::is_empty")]
    pub claimed: BTreeSet<String>,
}

impl MilestoneState {
    /// An empty state.
    #[must_use]
    pub fn new() -> Self {
        Self::default()
    }

    /// Whether no milestone has been paid.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.claimed.is_empty()
    }

    /// Whether `id` has already been paid.
    #[must_use]
    pub fn is_claimed(&self, id: &str) -> bool {
        self.claimed.contains(id)
    }

    /// Reject unknown ids from a corrupt or future save.
    ///
    /// A shipped id must never be removed; an unknown id means the save was
    /// authored by a build this one cannot account for, so loading it would
    /// silently drop a reward or re-pay one.
    pub fn validate(&self) -> Result<(), MilestoneError> {
        for id in &self.claimed {
            if milestone(id).is_none() {
                return Err(MilestoneError::UnknownId(id.clone()));
            }
        }
        Ok(())
    }

    /// Deterministic checksum over the claimed ids.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        const OFFSET: u64 = 0xcbf2_9ce4_8422_2325;
        const PRIME: u64 = 0x0000_0100_0000_01b3;
        let mut hash = OFFSET;
        for id in &self.claimed {
            for byte in id.as_bytes() {
                hash ^= u64::from(*byte);
                hash = hash.wrapping_mul(PRIME);
            }
            hash ^= u64::from(b'\n');
            hash = hash.wrapping_mul(PRIME);
        }
        hash
    }
}

/// One milestone that is ready to be paid.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct EligibleMilestone {
    /// The milestone definition.
    pub milestone: &'static Milestone,
}

/// Milestones the population has reached but that have not been claimed.
///
/// Ascending threshold order, so a caller that pays one at a time stays
/// deterministic even if it aborts early.
#[must_use]
pub fn newly_eligible(state: &MilestoneState, population: u64) -> Vec<&'static Milestone> {
    MILESTONES
        .iter()
        .filter(|milestone| {
            population >= milestone.threshold && !state.claimed.contains(milestone.id)
        })
        .collect()
}

/// Mark one milestone paid.
///
/// Returns `true` only when this call changed the state. Unknown ids and
/// repeats return `false`; the caller should validate ids before trusting a
/// positive result.
pub fn mark_claimed(state: &mut MilestoneState, id: &str) -> bool {
    if milestone(id).is_none() {
        return false;
    }
    state.claimed.insert(id.to_string())
}

/// Milestone save/bookkeeping error.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MilestoneError {
    /// A saved id is not in [`MILESTONES`].
    UnknownId(String),
}

impl fmt::Display for MilestoneError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::UnknownId(id) => write!(formatter, "unknown milestone id {id}"),
        }
    }
}

impl std::error::Error for MilestoneError {}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn thresholds_are_ascending_and_ids_unique() {
        let mut previous = 0;
        let mut ids = BTreeSet::new();
        for milestone in MILESTONES {
            assert!(milestone.threshold > previous);
            assert!(milestone.funds.is_finite() && milestone.funds > 0.0);
            assert!(ids.insert(milestone.id));
            previous = milestone.threshold;
        }
    }

    #[test]
    fn below_threshold_is_not_eligible() {
        let state = MilestoneState::new();
        assert!(newly_eligible(&state, 99).is_empty());
        assert_eq!(newly_eligible(&state, 100)[0].id, "pop_100");
    }

    #[test]
    fn eligibility_is_ordered_and_excludes_claimed() {
        let mut state = MilestoneState::new();
        assert!(mark_claimed(&mut state, "pop_100"));
        let eligible = newly_eligible(&state, 700);
        let ids: Vec<_> = eligible.iter().map(|milestone| milestone.id).collect();
        assert_eq!(ids, vec!["pop_500"]);
        let eligible = newly_eligible(&state, 250_000);
        let ids: Vec<_> = eligible.iter().map(|milestone| milestone.id).collect();
        assert_eq!(
            ids,
            vec![
                "pop_500",
                "pop_2000",
                "pop_10000",
                "pop_50000",
                "pop_250000"
            ]
        );
    }

    #[test]
    fn marking_is_one_time_and_rejects_unknown_ids() {
        let mut state = MilestoneState::new();
        assert!(mark_claimed(&mut state, "pop_100"));
        assert!(!mark_claimed(&mut state, "pop_100"));
        assert!(!mark_claimed(&mut state, "nope"));
        assert_eq!(state.claimed.len(), 1);
    }

    #[test]
    fn serde_omits_empty_state_and_round_trips_claims() {
        let empty = MilestoneState::new();
        assert_eq!(serde_json::to_string(&empty).expect("json"), "{}");
        assert!(empty.validate().is_ok());

        let mut claimed = MilestoneState::new();
        assert!(mark_claimed(&mut claimed, "pop_500"));
        assert!(mark_claimed(&mut claimed, "pop_100"));
        let json = serde_json::to_string(&claimed).expect("json");
        assert!(json.contains("pop_100"));
        let decoded: MilestoneState = serde_json::from_str(&json).expect("decode");
        assert_eq!(decoded, claimed);
        assert!(decoded.validate().is_ok());
    }

    #[test]
    fn unknown_claimed_id_fails_validation() {
        let mut state = MilestoneState::new();
        state.claimed.insert("deleted_milestone".to_string());
        assert_eq!(
            state.validate(),
            Err(MilestoneError::UnknownId("deleted_milestone".to_string()))
        );
    }
}
