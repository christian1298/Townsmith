//! Bounded journal rollback boundaries (D-040).
//!
//! A rollback restores the whole world to a validated in-memory save captured
//! at a journal sequence. The listener keeps a small ring of these boundaries so
//! an Admin can roll back without the journal replaying from genesis. The ring
//! is process state: it is never saved, and a restart starts from a fresh
//! boundary at the loaded world.

use std::collections::VecDeque;

use crate::save::ServerSave;

/// Maximum boundaries retained by one listener.
///
/// The ring is deliberately small: a boundary holds a full save document, and
/// rollback targets the newest boundary at or before a sequence, not an
/// arbitrary point in history.
pub(crate) const BOUNDARY_CAP: usize = 32;

/// One captured world state reachable by a bounded rollback.
#[derive(Debug, Clone)]
pub(crate) struct RollbackBoundary {
    /// Journal sequence of the last command included in [`Self::save`].
    pub(crate) last_seq: u64,
    /// Authoritative tick at capture time.
    pub(crate) tick: u64,
    /// Validated save document the rollback restores.
    pub(crate) save: ServerSave,
}

/// Fixed-capacity, chronological ring of rollback boundaries.
///
/// `every == 0` disables capture entirely; the ring stays empty and both
/// rollback commands report `journal.unavailable`.
#[derive(Debug)]
pub(crate) struct BoundaryRing {
    every: u64,
    boundaries: VecDeque<RollbackBoundary>,
}

impl BoundaryRing {
    /// Create a ring that captures one boundary every `every` journal
    /// sequences. `0` disables the ring.
    pub(crate) fn new(every: u64) -> Self {
        Self {
            every,
            boundaries: VecDeque::new(),
        }
    }

    /// Whether the ring captures boundaries at all.
    pub(crate) fn is_enabled(&self) -> bool {
        self.every > 0
    }

    /// Whether `seq` is a capture point. Sequence `0` is seeded separately.
    pub(crate) fn due(&self, seq: u64) -> bool {
        self.every > 0 && seq > 0 && seq.is_multiple_of(self.every)
    }

    /// Append a boundary, evicting the oldest when full.
    pub(crate) fn push(&mut self, boundary: RollbackBoundary) {
        if self.boundaries.len() == BOUNDARY_CAP {
            self.boundaries.pop_front();
        }
        self.boundaries.push_back(boundary);
    }

    /// Newest retained boundary whose `last_seq` is at or before `through_seq`.
    pub(crate) fn select(&self, through_seq: u64) -> Option<&RollbackBoundary> {
        self.boundaries
            .iter()
            .rev()
            .find(|boundary| boundary.last_seq <= through_seq)
    }

    /// Retained boundary count.
    #[cfg(test)]
    pub(crate) fn len(&self) -> usize {
        self.boundaries.len()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn boundary(last_seq: u64) -> RollbackBoundary {
        RollbackBoundary {
            last_seq,
            tick: last_seq,
            save: crate::world::ServerWorld::new(crate::protocol::LOOPBACK_SEED).to_save(),
        }
    }

    #[test]
    fn ring_selects_newest_boundary_at_or_before_sequence() {
        let mut ring = BoundaryRing::new(10);
        assert!(ring.is_enabled());
        assert!(ring.due(10));
        assert!(!ring.due(0));
        assert!(!ring.due(11));
        ring.push(boundary(0));
        ring.push(boundary(10));
        ring.push(boundary(20));
        assert_eq!(ring.select(0).map(|b| b.last_seq), Some(0));
        assert_eq!(ring.select(9).map(|b| b.last_seq), Some(0));
        assert_eq!(ring.select(25).map(|b| b.last_seq), Some(20));
    }

    #[test]
    fn ring_evicts_oldest_and_disabled_ring_never_selects() {
        let mut ring = BoundaryRing::new(1);
        for seq in 0..=(BOUNDARY_CAP as u64) {
            ring.push(boundary(seq));
        }
        assert_eq!(ring.len(), BOUNDARY_CAP);
        assert!(ring.select(0).is_none());
        assert_eq!(
            ring.select(u64::MAX).map(|b| b.last_seq),
            Some(BOUNDARY_CAP as u64)
        );

        let disabled = BoundaryRing::new(0);
        assert!(!disabled.is_enabled());
        assert!(!disabled.due(1));
        assert!(disabled.select(u64::MAX).is_none());
    }
}
