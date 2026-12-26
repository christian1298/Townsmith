//! Persistence for the authoritative [`ServerWorld`].
//!
//! v0 persists one world to one pretty-printed JSON file. The file contains the
//! seed, clock, static population counters, paused flag, and the serialized
//! [`Economy`] and [`RoadStore`]. Loading validates the format version, seeds,
//! counts, road records, and economy invariants before a world is constructed.
//!
//! Writes are atomic: the new document is written to `<path>.tmp`, flushed and
//! synced, then renamed over the primary. The previous valid primary is rotated
//! to `<path>.bak` first. A load that finds a corrupt primary falls back to the
//! backup and reports `recovered_from_backup`.
//!
//! [`ServerWorld::save_to_rotating`] keeps a longer rolling chain:
//! `<path>.bak`, `<path>.bak.1` … `<path>.bak.N-1`, newest first. Rotation runs
//! after the new primary is durable and shifts the existing chain down before
//! the previous primary replaces `<path>.bak`; files outside the window are
//! deleted. Load never reads a numbered backup: the chain is recovery-only.
//!
//! [`verify_save_chain`] is the read-only integrity report over that same chain
//! (`--verify-all`). It inventories the primary plus every `.bak`/`.bak.N` file
//! that exists, newest first, hashes each file, and reuses [`verify_save`] for
//! the loader checks. It never writes, renames, or deletes anything.
//!
//! The D-040 command journal is not part of a save: it is a separate,
//! operator-owned file (`docs/82 - Journal and Rollback.md`) and this module
//! neither writes nor reads it. There is no compression, remote storage,
//! multi-world support, or authentication here. Those are later milestones; see
//! `docs/12 - Technical Architecture.md` §7.

use std::fs;
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};

use core_blueprint::{ActivatedEntry, ActivationDefinition};
use core_city::construction::{ConstructionError, ConstructionStore};
use core_city::economy::{Economy, EconomyError};
use core_city::industry::{IndustryError, IndustryStore};
use core_city::manifest::{is_semver_like, is_valid_mod_id};
use core_city::placement::{PlacementError, PlacementStore};
use core_city::player::{PlayerError, PlayerRegistry};
use core_city::road::{RoadError, RoadStore};
use core_city::settlement::{SettlementError, SettlementStore};
use core_city::{PlacedBlueprintEdit, VoxelEdit};
use serde::{Deserialize, Serialize};

use crate::world::{PlacementEditLog, ServerWorld};

/// Current server save format for a base-only world.
///
/// A world without a live content pack keeps writing outer version 1
/// byte-identically. A world with a live pack writes
/// [`SERVER_SAVE_CONTENT_FORMAT_VERSION`] instead (D-045).
pub const SERVER_SAVE_FORMAT_VERSION: u16 = 1;
/// Outer server save version used when the world carries a live content
/// identity (D-045).
///
/// Outer version 2 stays the bridge/D-034 envelope and is rejected here.
pub const SERVER_SAVE_CONTENT_FORMAT_VERSION: u16 = 3;
/// Version of one persisted placement edit log record.
pub const PLACEMENT_EDIT_SAVE_VERSION: u16 = 1;
/// Version of the persisted activation-set record.
pub const ACTIVATION_SAVE_VERSION: u16 = 1;

/// One activated definition recorded in a save.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ActivationDefinitionSave {
    /// Definition kind, for example `blueprint`.
    pub kind: String,
    /// Definition id.
    pub id: String,
    /// Canonical content hash.
    pub content_hash: String,
}

/// One package in a saved activation set, dependency-first.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ActivatedPackageSave {
    /// Package id.
    pub id: String,
    /// Canonical package content hash.
    pub content_hash: String,
    /// Definitions the package contributes.
    pub definitions: Vec<ActivationDefinitionSave>,
}

/// Persisted activation set (`activate` on placement).
///
/// The field is omitted while the world has no activated package, so a
/// base-only world writes byte-identical JSON to a save written before
/// dependency activation existed.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ActivationSave {
    /// Record version; currently [`ACTIVATION_SAVE_VERSION`].
    pub format_version: u16,
    /// Activated packages in dependency-first order.
    pub packages: Vec<ActivatedPackageSave>,
}

impl ActivationSave {
    /// Build the persisted record from the world's activation set.
    #[must_use]
    pub fn from_entries(entries: &[ActivatedEntry]) -> Self {
        Self {
            format_version: ACTIVATION_SAVE_VERSION,
            packages: entries
                .iter()
                .map(|entry| ActivatedPackageSave {
                    id: entry.id.clone(),
                    content_hash: entry.content_hash.clone(),
                    definitions: entry
                        .definitions
                        .iter()
                        .map(|definition| ActivationDefinitionSave {
                            kind: definition.kind.clone(),
                            id: definition.id.clone(),
                            content_hash: definition.content_hash.clone(),
                        })
                        .collect(),
                })
                .collect(),
        }
    }

    /// Restore the world activation set, preserving the recorded order.
    #[must_use]
    pub fn into_entries(self) -> Vec<ActivatedEntry> {
        self.packages
            .into_iter()
            .map(|package| ActivatedEntry {
                id: package.id,
                content_hash: package.content_hash,
                definitions: package
                    .definitions
                    .into_iter()
                    .map(|definition| {
                        ActivationDefinition::new(
                            definition.kind,
                            definition.id,
                            definition.content_hash,
                        )
                    })
                    .collect(),
            })
            .collect()
    }

    fn validate(&self) -> Result<(), SaveError> {
        if self.format_version != ACTIVATION_SAVE_VERSION {
            return Err(SaveError::InvalidActivation(format!(
                "unsupported activation version {}",
                self.format_version
            )));
        }
        if self.packages.is_empty() {
            return Err(SaveError::InvalidActivation(
                "activation set must not be empty".to_string(),
            ));
        }
        let mut ids = std::collections::BTreeSet::new();
        for package in &self.packages {
            if package.id.trim().is_empty() || package.id.trim() != package.id {
                return Err(SaveError::InvalidActivation(
                    "activation package id must be non-empty and trimmed".to_string(),
                ));
            }
            if !ids.insert(package.id.as_str()) {
                return Err(SaveError::InvalidActivation(format!(
                    "duplicate activation package id `{}`",
                    package.id
                )));
            }
            if !is_canonical_activation_hash(&package.content_hash) {
                return Err(SaveError::InvalidActivation(format!(
                    "activation package `{}` has a malformed content hash",
                    package.id
                )));
            }
            for definition in &package.definitions {
                if definition.kind.trim().is_empty()
                    || definition.id.trim().is_empty()
                    || definition.content_hash.trim().is_empty()
                {
                    return Err(SaveError::InvalidActivation(format!(
                        "activation package `{}` has an empty definition field",
                        package.id
                    )));
                }
            }
        }
        Ok(())
    }
}

fn is_canonical_activation_hash(hash: &str) -> bool {
    let Some(hex) = hash.strip_prefix("blake3:") else {
        return false;
    };
    hex.len() == 64
        && hex
            .bytes()
            .all(|byte| byte.is_ascii_hexdigit() && !byte.is_ascii_uppercase())
}

/// Persisted voxel edit log for one placement.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PlacementEditSave {
    pub format_version: u16,
    pub placement_id: u64,
    pub blueprint_hash: String,
    pub base_revision: u32,
    pub edit_revision: u32,
    pub revisions: Vec<u32>,
    pub edits: Vec<VoxelEdit>,
}

impl PlacementEditSave {
    fn from_log(log: &PlacementEditLog) -> Self {
        let core = log.core_log();
        Self {
            format_version: PLACEMENT_EDIT_SAVE_VERSION,
            placement_id: core.placement_id,
            blueprint_hash: core.blueprint_hash.clone(),
            base_revision: core.base_revision,
            edit_revision: core.edit_revision,
            revisions: log.revisions().to_vec(),
            edits: core.edits.clone(),
        }
    }

    pub(crate) fn into_parts(self) -> (u64, PlacedBlueprintEdit, Vec<u32>) {
        (
            self.placement_id,
            PlacedBlueprintEdit {
                placement_id: self.placement_id,
                blueprint_hash: self.blueprint_hash,
                base_revision: self.base_revision,
                edit_revision: self.edit_revision,
                edits: self.edits,
            },
            self.revisions,
        )
    }

    fn validate(&self, placements: &PlacementStore) -> Result<(), String> {
        if self.format_version != PLACEMENT_EDIT_SAVE_VERSION {
            return Err(format!(
                "unsupported placement edit version {}",
                self.format_version
            ));
        }
        let Some(placement) = placements
            .placements
            .iter()
            .find(|p| p.id == self.placement_id)
        else {
            return Err(format!("placement {} does not exist", self.placement_id));
        };
        if placement.blueprint_hash != self.blueprint_hash {
            return Err(format!("placement {} hash mismatch", self.placement_id));
        }
        if self.edits.is_empty() {
            return Err("placement edit log is empty".to_string());
        }
        if self.revisions.len() != self.edits.len() {
            return Err("placement edit revisions do not match edits".to_string());
        }
        let log = PlacedBlueprintEdit {
            placement_id: self.placement_id,
            blueprint_hash: self.blueprint_hash.clone(),
            base_revision: self.base_revision,
            edit_revision: self.edit_revision,
            edits: self.edits.clone(),
        };
        log.validate_loaded().map_err(|error| error.to_string())?;
        // Every accepted batch appends one revision per delta, so a persisted
        // log always starts at 1 and never skips or goes backwards. There is
        // no compaction, so a first revision above 1 is not a valid prefix.
        for (index, revision) in self.revisions.iter().enumerate() {
            if *revision == 0 || *revision > self.edit_revision {
                return Err("placement edit revision sequence is invalid".to_string());
            }
            if index == 0 {
                if *revision != 1 {
                    return Err("placement edit revisions must start at 1".to_string());
                }
                continue;
            }
            let previous = self.revisions[index - 1];
            if *revision < previous {
                return Err("placement edit revision sequence is invalid".to_string());
            }
            if *revision != previous && *revision != previous.saturating_add(1) {
                return Err("placement edit revision sequence is invalid".to_string());
            }
        }
        if self.revisions.last().copied() != Some(self.edit_revision) {
            return Err("placement edit revisions do not end at edit_revision".to_string());
        }
        Ok(())
    }
}

/// Suffix appended to the save path for the previous valid save.
pub const SAVE_BACKUP_SUFFIX: &str = ".bak";

/// Suffix appended to the save path for the in-flight temp file.
pub const SAVE_TEMP_SUFFIX: &str = ".tmp";

/// Largest accepted rolling-backup window (`--save-rotate`).
///
/// One backup generation is one full save document, so the window is capped to
/// bound disk use: ten 256 MiB saves are 2.5 GiB beside the primary.
pub const MAX_SAVE_BACKUPS: usize = 10;

/// Maximum accepted size of one save document, in bytes.
///
/// A save is read into memory and parsed as JSON, so an unbounded read lets a
/// crafted or runaway file exhaust the server. The cap is deliberately far
/// above real saves: the 1M late-game scene recorded in `docs/68` is about
/// 174 MB, while this limit is 512 MiB. A larger file is rejected before it is
/// buffered or parsed.
pub const MAX_SAVE_BYTES: u64 = 512 * 1024 * 1024;

/// Maximum serialized size the server will write.
///
/// Reads accept up to [`MAX_SAVE_BYTES`] so a pre-existing larger document
/// still loads; new writes fail closed before touching the primary or backup.
pub const MAX_SAVE_WRITE_BYTES: u64 = 256 * 1024 * 1024;

/// Stable save error codes. These are API contracts; do not rename them.
pub mod codes {
    /// A filesystem operation failed.
    pub const IO: &str = "save.io";
    /// The document is not UTF-8 or not valid JSON/schema.
    pub const INVALID_JSON: &str = "save.invalid_json";
    /// The serialized document exceeds the write cap.
    pub const TOO_LARGE: &str = "save.too_large";
    /// The save format version is not supported.
    pub const UNSUPPORTED_VERSION: &str = "save.unsupported_version";
    /// The economy or road store seed does not match the world seed.
    pub const SEED_MISMATCH: &str = "save.seed_mismatch";
    /// Population, employment, or building counts are inconsistent.
    pub const INVALID_COUNTS: &str = "save.invalid_counts";
    /// The road store failed validation.
    pub const INVALID_ROADS: &str = "save.invalid_roads";
    /// The economy failed validation.
    pub const INVALID_ECONOMY: &str = "save.invalid_economy";
    /// The placement store failed validation.
    pub const INVALID_PLACEMENTS: &str = "save.invalid_placements";
    /// The saved activation set is malformed or inconsistent.
    pub const INVALID_ACTIVATION: &str = "save.invalid_activation";
    /// A persisted placement edit log is malformed.
    pub const INVALID_PLACEMENT_EDITS: &str = "save.invalid_placement_edits";
    /// Rollback boundary content identity does not match the live world.
    pub const JOURNAL_CONTENT_MISMATCH: &str = "journal.content_mismatch";
    /// Rollback boundary restored to an unexpected checksum.
    pub const JOURNAL_ROLLBACK_FAILED: &str = "journal.rollback_failed";
    /// The construction store failed validation.
    pub const INVALID_CONSTRUCTION: &str = "save.invalid_construction";
    /// The industry store failed validation.
    pub const INVALID_INDUSTRY: &str = "save.invalid_industry";
    /// The player registry failed validation.
    pub const INVALID_PLAYERS: &str = "save.invalid_players";
    /// The settlement store failed validation.
    pub const INVALID_SETTLEMENTS: &str = "save.invalid_settlements";
    /// The content identity fields are malformed or inconsistent with the
    /// outer version.
    pub const INVALID_CONTENT_IDENTITY: &str = "save.invalid_content_identity";
    /// A live-pack server loaded a save that carries no content identity.
    pub const CONTENT_IDENTITY_MISSING: &str = "save.content_identity_missing";
    /// A base-only server loaded a save that requires a live pack.
    pub const CONTENT_MISSING: &str = "save.content_missing";
    /// The saved live-pack identity differs from the configured pack.
    pub const CONTENT_MISMATCH: &str = "save.content_mismatch";
    /// The world was opened without its required content pack and is read-only.
    pub const CONTENT_READ_ONLY: &str = "content_read_only";
    /// Neither the primary save nor its backup exists.
    pub const NOT_FOUND: &str = "save.not_found";
    /// The primary and its backup are both unusable.
    pub const CORRUPT: &str = "save.corrupt";
}

/// Saved identity of the single live content pack (D-045, outer v3).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ContentIdentity {
    /// Namespaced pack id, e.g. `copper:age`.
    pub pack_id: String,
    /// Pack version recorded at save time.
    pub pack_version: String,
    /// `blake3:<64 lowercase hex>` over the merged, canonically ordered documents.
    pub documents_checksum: String,
}

impl ContentIdentity {
    /// Validate the id, version, and checksum shape.
    pub fn validate(&self) -> Result<(), SaveError> {
        if !is_valid_mod_id(&self.pack_id) {
            return Err(SaveError::InvalidContentIdentity(
                "pack_id is not a valid namespaced pack id".to_string(),
            ));
        }
        if !is_semver_like(&self.pack_version) {
            return Err(SaveError::InvalidContentIdentity(
                "pack_version is not semver-like".to_string(),
            ));
        }
        let Some(hex) = self.documents_checksum.strip_prefix("blake3:") else {
            return Err(SaveError::InvalidContentIdentity(
                "documents_checksum must start with blake3:".to_string(),
            ));
        };
        if hex.len() != 64
            || !hex
                .bytes()
                .all(|byte| byte.is_ascii_hexdigit() && !byte.is_ascii_uppercase())
        {
            return Err(SaveError::InvalidContentIdentity(
                "documents_checksum must be 64 lowercase hex characters".to_string(),
            ));
        }
        Ok(())
    }
}

/// Outcome of checking a save's content identity against the configured live pack.
///
/// `ReadOnlyMissing` means the save is content-bound and the server has no
/// live pack; `ReadOnlyMismatch` means the saved and configured identities
/// differ. Both are produced only by the explicit `--accept-missing-content`
/// inspection opt-in; the strict path fails closed instead.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ContentLoadMode {
    /// Base-only/base-only or exact matching live-pack identity.
    ReadWrite,
    /// Content-bound save inspected with no configured live pack.
    ReadOnlyMissing,
    /// Content-bound save inspected with a different live pack identity.
    ReadOnlyMismatch,
}

impl ContentLoadMode {
    /// Whether the loaded world must refuse saves and content mutations.
    #[must_use]
    pub const fn read_only(self) -> bool {
        matches!(self, Self::ReadOnlyMissing | Self::ReadOnlyMismatch)
    }

    /// Stable status spelling for the startup marker.
    #[must_use]
    pub const fn reason(self) -> Option<&'static str> {
        match self {
            Self::ReadWrite => None,
            Self::ReadOnlyMissing => Some("missing"),
            Self::ReadOnlyMismatch => Some("mismatch"),
        }
    }
}

/// Compare a save's recorded identity with the configured server identity.
///
/// This is the shared strict/inspection decision behind the server load path.
/// With `accept_missing_content = false` it matches
/// [`ServerSave::validate_content_identity`] exactly. With `true`, a
/// content-bound save whose pack is missing (`expected = None`) or different
/// loads read-only instead of failing closed. A live-pack server still rejects
/// a base-only save with `save.content_identity_missing`: there is no recorded
/// identity to inspect.
pub fn content_load_mode(
    expected: Option<&ContentIdentity>,
    saved: Option<&ContentIdentity>,
    accept_missing_content: bool,
) -> Result<ContentLoadMode, SaveError> {
    match (saved, expected) {
        (None, None) => Ok(ContentLoadMode::ReadWrite),
        (None, Some(_)) => Err(SaveError::ContentIdentityMissing),
        (Some(_), None) if accept_missing_content => Ok(ContentLoadMode::ReadOnlyMissing),
        (Some(_), None) => Err(SaveError::ContentMissing),
        (Some(found), Some(expected)) if found == expected => Ok(ContentLoadMode::ReadWrite),
        (Some(_), Some(_)) if accept_missing_content => Ok(ContentLoadMode::ReadOnlyMismatch),
        (Some(found), Some(expected)) => Err(SaveError::ContentMismatch {
            expected: format!("{}@{}", expected.pack_id, expected.pack_version),
            found: format!("{}@{}", found.pack_id, found.pack_version),
        }),
    }
}

/// On-disk server save, format version 1.
///
/// The struct is deliberately a plain data record: the economy and road store
/// keep their own versioned JSON shapes, so this file layer only adds the
/// session-level fields.
/// Saved identity of the single live content pack (D-045, outer v3).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ServerSave {
    /// Save format version; currently [`SERVER_SAVE_FORMAT_VERSION`].
    pub format_version: u16,
    /// Live content identity (D-045). Present only in outer v3.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub content: Option<ContentIdentity>,
    /// World seed.
    pub seed: u64,
    /// Authoritative command/tick counter.
    pub tick: u64,
    /// Static population count.
    pub population: u32,
    /// Static employed-citizen count.
    pub employed: u32,
    /// Static completed-building count.
    pub buildings: u32,
    /// Whether `advance_day` is frozen.
    pub paused: bool,
    /// Serialized treasury.
    pub economy: Economy,
    /// Serialized road network.
    pub roads: RoadStore,
    /// Authoritative blueprint placements (D-032).
    ///
    /// Omitted when the world has no placement store, so a world that never
    /// placed a blueprint writes byte-identical JSON to a pre-D-032 save.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub placements: Option<PlacementStore>,
    /// Authoritative construction sites (D-023/D-028).
    ///
    /// Omitted when the world has no construction store.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub construction: Option<ConstructionStore>,
    /// Save-local player registry (D-033).
    ///
    /// Omitted while the registry is empty, so a world without players writes
    /// byte-identical JSON to a pre-D-033 save.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub players: Option<PlayerRegistry>,
    /// Optional settlement layer (D-019/D-033).
    ///
    /// Omitted when the world has no settlement store.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub settlements: Option<SettlementStore>,
    /// Optional industry store (workshop sites and recipes).
    ///
    /// Omitted when the world has no industry store, so saves that never
    /// touch workshop recipes stay byte-identical to pre-recipe saves.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub industry: Option<IndustryStore>,
    /// Persisted placement voxel edit logs.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub placement_edits: Vec<PlacementEditSave>,
    /// Activated package set (dependency activation), dependency-first.
    ///
    /// Omitted while no package has been activated, so a base-only world keeps
    /// writing byte-identical JSON.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub activation: Option<ActivationSave>,
}

impl ServerSave {
    /// Saved live content identity, if this is an outer v3 document.
    #[must_use]
    pub fn content_identity(&self) -> Option<&ContentIdentity> {
        self.content.as_ref()
    }

    /// Check the saved identity against the pack the server expects.
    ///
    /// `expected` is `None` on a base-only server. A live-pack server rejects a
    /// save without an identity, and a base-only server rejects a v3 save,
    /// because silently dropping pack content would corrupt the world.
    pub fn validate_content_identity(
        &self,
        expected: Option<&ContentIdentity>,
    ) -> Result<(), SaveError> {
        match (self.content.as_ref(), expected) {
            (None, None) => Ok(()),
            (None, Some(_)) => Err(SaveError::ContentIdentityMissing),
            (Some(_), None) => Err(SaveError::ContentMissing),
            (Some(found), Some(expected)) if found == expected => Ok(()),
            (Some(found), Some(expected)) => Err(SaveError::ContentMismatch {
                expected: format!("{}@{}", expected.pack_id, expected.pack_version),
                found: format!("{}@{}", found.pack_id, found.pack_version),
            }),
        }
    }

    /// Validate a decoded save before it is turned back into a world.
    pub fn validate(&self) -> Result<(), SaveError> {
        if self.format_version != SERVER_SAVE_FORMAT_VERSION
            && self.format_version != SERVER_SAVE_CONTENT_FORMAT_VERSION
        {
            return Err(SaveError::UnsupportedVersion(self.format_version));
        }
        match (&self.content, self.format_version) {
            (Some(identity), version) if version == SERVER_SAVE_CONTENT_FORMAT_VERSION => {
                identity.validate()?;
            }
            (None, version) if version == SERVER_SAVE_CONTENT_FORMAT_VERSION => {
                return Err(SaveError::ContentIdentityMissing);
            }
            (Some(_), _) => {
                return Err(SaveError::InvalidContentIdentity(
                    "content identity requires outer format_version 3".to_string(),
                ));
            }
            (None, _) => {}
        }
        if self.roads.seed != self.seed {
            return Err(SaveError::SeedMismatch {
                field: "roads",
                expected: self.seed,
                found: self.roads.seed,
            });
        }
        if self.economy.seed != self.seed {
            return Err(SaveError::SeedMismatch {
                field: "economy",
                expected: self.seed,
                found: self.economy.seed,
            });
        }
        if self.population == 0 {
            return Err(SaveError::InvalidCounts("population must be at least 1"));
        }
        if self.employed > self.population {
            return Err(SaveError::InvalidCounts(
                "employed must not exceed population",
            ));
        }
        if self.buildings == 0 {
            return Err(SaveError::InvalidCounts("buildings must be at least 1"));
        }
        self.roads
            .validate_loaded()
            .map_err(SaveError::InvalidRoads)?;
        self.economy.validate().map_err(SaveError::InvalidEconomy)?;
        if let Some(placements) = &self.placements {
            if placements.seed != self.seed {
                return Err(SaveError::SeedMismatch {
                    field: "placements",
                    expected: self.seed,
                    found: placements.seed,
                });
            }
            placements
                .validate_loaded()
                .map_err(SaveError::InvalidPlacements)?;
        }
        if let Some(activation) = &self.activation {
            activation.validate()?;
        }
        if !self.placement_edits.is_empty() {
            let Some(placements) = &self.placements else {
                return Err(SaveError::InvalidPlacementEdits(
                    "placement edits require a placement store".to_string(),
                ));
            };
            let mut ids = std::collections::BTreeSet::new();
            for record in &self.placement_edits {
                if !ids.insert(record.placement_id) {
                    return Err(SaveError::InvalidPlacementEdits(
                        "duplicate placement edit id".to_string(),
                    ));
                }
                record
                    .validate(placements)
                    .map_err(SaveError::InvalidPlacementEdits)?;
            }
        }
        if let Some(construction) = &self.construction {
            construction
                .validate()
                .map_err(SaveError::InvalidConstruction)?;
        }
        if let Some(players) = &self.players {
            if players.seed != self.seed {
                return Err(SaveError::SeedMismatch {
                    field: "players",
                    expected: self.seed,
                    found: players.seed,
                });
            }
            players
                .validate_loaded()
                .map_err(SaveError::InvalidPlayers)?;
        }
        if let Some(settlements) = &self.settlements {
            if settlements.seed != self.seed {
                return Err(SaveError::SeedMismatch {
                    field: "settlements",
                    expected: self.seed,
                    found: settlements.seed,
                });
            }
            settlements
                .validate_loaded()
                .map_err(SaveError::InvalidSettlements)?;
        }
        if let Some(industry) = &self.industry {
            if industry.seed != self.seed {
                return Err(SaveError::SeedMismatch {
                    field: "industry",
                    expected: self.seed,
                    found: industry.seed,
                });
            }
            industry.validate().map_err(SaveError::InvalidIndustry)?;
        }
        Ok(())
    }
}

/// Result of a save or load operation.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SaveReport {
    /// Size of the save document in bytes.
    pub bytes: u64,
    /// Whether the previous primary was rotated to `<path>.bak`.
    pub backup_rotated: bool,
    /// Whether [`ServerWorld::load_from`] used the backup.
    pub recovered_from_backup: bool,
}

/// Outcome of the rolling-backup step of one save.
///
/// A rotation failure is reported here and never fails the save: the new
/// primary is already durable when rotation starts.
#[derive(Debug)]
pub struct SaveRotation {
    /// Configured backup window. `1` is [`ServerWorld::save_to`] behaviour.
    pub keep: usize,
    /// Number of backup files present beside the primary after the save.
    pub files: usize,
    /// First rotation error, if the chain could not be shifted completely.
    pub error: Option<io::Error>,
}

/// Result of [`ServerWorld::save_to_rotating`].
#[derive(Debug)]
pub struct RotatingSaveReport {
    /// Primary save result.
    pub save: SaveReport,
    /// Rolling-backup result.
    pub rotation: SaveRotation,
}

/// A world restored from disk.
#[derive(Debug, Clone)]
pub struct LoadedWorld {
    /// Restored world. The session starts open and without an accepted hello.
    pub world: ServerWorld,
    /// Load metadata.
    pub report: SaveReport,
}

/// A save/load failure with a stable [`Self::code`].
#[derive(Debug)]
pub enum SaveError {
    /// Filesystem error.
    Io(io::Error),
    /// The document is not UTF-8, not JSON, or does not match the schema.
    InvalidJson(String),
    /// Unsupported save format version.
    UnsupportedVersion(u16),
    /// A nested store belongs to a different seed.
    SeedMismatch {
        /// Store name (`roads` or `economy`).
        field: &'static str,
        /// World seed.
        expected: u64,
        /// Seed found in the store.
        found: u64,
    },
    /// Population, employment, or building counts are inconsistent.
    InvalidCounts(&'static str),
    /// The road store failed validation.
    InvalidRoads(RoadError),
    /// The economy failed validation.
    InvalidEconomy(EconomyError),
    /// The placement store failed validation.
    InvalidPlacements(PlacementError),
    /// The saved activation set is malformed or inconsistent.
    InvalidActivation(String),
    /// A persisted placement edit log is malformed.
    InvalidPlacementEdits(String),
    /// The saved content identity is malformed or inconsistent.
    InvalidContentIdentity(String),
    /// A v3 save has no content identity.
    ContentIdentityMissing,
    /// The save needs a live pack but the server has none configured.
    ContentMissing,
    /// The configured live pack differs from the saved identity.
    ContentMismatch { expected: String, found: String },
    /// The world was opened without its required content pack and is read-only.
    ContentReadOnly,
    /// A rollback boundary's content identity differs from the live world.
    RollbackContentMismatch,
    /// A rollback boundary restored to an unexpected checksum.
    RollbackFailed,
    /// The construction store failed validation.
    InvalidConstruction(ConstructionError),
    /// The player registry failed validation.
    InvalidPlayers(PlayerError),
    /// The settlement store failed validation.
    InvalidSettlements(SettlementError),
    /// The industry store failed validation.
    InvalidIndustry(IndustryError),
    /// The serialized document exceeds the write cap.
    TooLarge {
        /// Serialized byte length.
        bytes: u64,
        /// Configured write cap.
        limit: u64,
    },
    /// Neither the primary nor the backup exists.
    NotFound(PathBuf),
    /// The primary and its backup are both unusable.
    Corrupt {
        /// Primary path.
        path: PathBuf,
        /// Primary and backup failure details.
        reason: String,
    },
}

impl SaveError {
    /// Stable machine-readable code.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            Self::Io(_) => codes::IO,
            Self::InvalidJson(_) => codes::INVALID_JSON,
            Self::UnsupportedVersion(_) => codes::UNSUPPORTED_VERSION,
            Self::SeedMismatch { .. } => codes::SEED_MISMATCH,
            Self::InvalidCounts(_) => codes::INVALID_COUNTS,
            Self::InvalidRoads(_) => codes::INVALID_ROADS,
            Self::InvalidEconomy(_) => codes::INVALID_ECONOMY,
            Self::InvalidPlacements(_) => codes::INVALID_PLACEMENTS,
            Self::InvalidActivation(_) => codes::INVALID_ACTIVATION,
            Self::InvalidPlacementEdits(_) => codes::INVALID_PLACEMENT_EDITS,
            Self::InvalidContentIdentity(_) => codes::INVALID_CONTENT_IDENTITY,
            Self::ContentIdentityMissing => codes::CONTENT_IDENTITY_MISSING,
            Self::ContentMissing => codes::CONTENT_MISSING,
            Self::ContentMismatch { .. } => codes::CONTENT_MISMATCH,
            Self::ContentReadOnly => codes::CONTENT_READ_ONLY,
            Self::RollbackContentMismatch => codes::JOURNAL_CONTENT_MISMATCH,
            Self::RollbackFailed => codes::JOURNAL_ROLLBACK_FAILED,
            Self::InvalidConstruction(_) => codes::INVALID_CONSTRUCTION,
            Self::InvalidPlayers(_) => codes::INVALID_PLAYERS,
            Self::InvalidSettlements(_) => codes::INVALID_SETTLEMENTS,
            Self::InvalidIndustry(_) => codes::INVALID_INDUSTRY,
            Self::TooLarge { .. } => codes::TOO_LARGE,
            Self::NotFound(_) => codes::NOT_FOUND,
            Self::Corrupt { .. } => codes::CORRUPT,
        }
    }

    fn is_not_found(&self) -> bool {
        matches!(self, Self::NotFound(_))
    }
}

impl std::fmt::Display for SaveError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Io(error) => write!(formatter, "save I/O error: {error}"),
            Self::InvalidJson(message) => write!(formatter, "invalid save JSON: {message}"),
            Self::UnsupportedVersion(version) => write!(
                formatter,
                "unsupported server save format version {version}; expected 1 or {SERVER_SAVE_CONTENT_FORMAT_VERSION}"
            ),
            Self::SeedMismatch {
                field,
                expected,
                found,
            } => write!(
                formatter,
                "{field} seed {found} does not match world seed {expected}"
            ),
            Self::InvalidCounts(message) => write!(formatter, "invalid save counts: {message}"),
            Self::InvalidRoads(error) => write!(formatter, "invalid saved roads: {error}"),
            Self::InvalidEconomy(error) => write!(formatter, "invalid saved economy: {error}"),
            Self::InvalidPlacements(error) => write!(formatter, "invalid saved placements: {error}"),
            Self::InvalidActivation(reason) => {
                write!(formatter, "invalid saved activation set: {reason}")
            }
            Self::InvalidPlacementEdits(error) => write!(formatter, "invalid saved placement edits: {error}"),
            Self::InvalidContentIdentity(reason) => write!(formatter, "invalid saved content identity: {reason}"),
            Self::ContentIdentityMissing => formatter.write_str("server save v3 has no content identity"),
            Self::ContentMissing => formatter.write_str("save requires a live content pack but the server has none"),
            Self::ContentMismatch { expected, found } => write!(formatter, "live content pack {found} does not match saved identity {expected}"),
            Self::ContentReadOnly => formatter.write_str("this world was opened without its required content pack; restore the pack and load it again before saving"),
            Self::RollbackContentMismatch => {
                formatter.write_str("rollback boundary content identity does not match the live world")
            }
            Self::RollbackFailed => formatter.write_str("rollback boundary failed checksum validation"),
            Self::InvalidConstruction(error) => {
                write!(formatter, "invalid saved construction: {error}")
            }
            Self::InvalidPlayers(error) => write!(formatter, "invalid saved players: {error}"),
            Self::InvalidSettlements(error) => {
                write!(formatter, "invalid saved settlements: {error}")
            }
            Self::InvalidIndustry(error) => {
                write!(formatter, "invalid saved industry: {error}")
            }
            Self::TooLarge { bytes, limit } => {
                write!(formatter, "save is {bytes} bytes, above the {limit}-byte write cap")
            }
            Self::NotFound(path) => {
                write!(formatter, "no save or backup at {}", path.display())
            }
            Self::Corrupt { path, reason } => {
                write!(formatter, "save {} is corrupt: {reason}", path.display())
            }
        }
    }
}

impl std::error::Error for SaveError {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            Self::Io(error) => Some(error),
            Self::InvalidRoads(error) => Some(error),
            Self::InvalidEconomy(error) => Some(error),
            Self::InvalidPlacements(error) => Some(error),
            Self::InvalidPlacementEdits(_)
            | Self::RollbackContentMismatch
            | Self::RollbackFailed => None,
            Self::InvalidConstruction(error) => Some(error),
            Self::InvalidPlayers(error) => Some(error),
            Self::InvalidSettlements(error) => Some(error),
            Self::InvalidIndustry(error) => Some(error),
            _ => None,
        }
    }
}

impl From<io::Error> for SaveError {
    fn from(error: io::Error) -> Self {
        Self::Io(error)
    }
}

impl From<serde_json::Error> for SaveError {
    fn from(error: serde_json::Error) -> Self {
        Self::InvalidJson(error.to_string())
    }
}

impl ServerWorld {
    /// Saved content identity of the world, if it has a live pack.
    #[must_use]
    pub fn content_identity(&self) -> Option<&ContentIdentity> {
        self.content.as_ref()
    }

    /// Check this world's identity against the pack the server expects.
    pub fn validate_content_identity(
        &self,
        expected: Option<&ContentIdentity>,
    ) -> Result<(), SaveError> {
        self.to_save().validate_content_identity(expected)
    }

    /// Persistable record for the current state.
    #[must_use]
    pub fn to_save(&self) -> ServerSave {
        ServerSave {
            format_version: if self.content.is_some() {
                SERVER_SAVE_CONTENT_FORMAT_VERSION
            } else {
                SERVER_SAVE_FORMAT_VERSION
            },
            content: self.content.clone(),
            seed: self.seed,
            tick: self.tick,
            population: self.population,
            employed: self.employed,
            buildings: self.buildings,
            paused: self.paused,
            economy: self.economy.clone(),
            roads: self.roads.clone(),
            placements: self.placements.clone(),
            construction: self.construction.clone(),
            players: (!self.players.is_empty()).then(|| self.players.clone()),
            settlements: self.settlements.clone(),
            industry: self.industry.clone(),
            placement_edits: self
                .placement_edits
                .values()
                .filter(|log| !log.core_log().is_empty())
                .map(PlacementEditSave::from_log)
                .collect(),
            activation: (!self.activated_packages.is_empty())
                .then(|| ActivationSave::from_entries(&self.activated_packages)),
        }
    }

    /// Serialize the current state as validated pretty JSON.
    pub fn to_save_json_pretty(&self) -> Result<String, SaveError> {
        if self.content_read_only {
            return Err(SaveError::ContentReadOnly);
        }
        let save = self.to_save();
        save.validate()?;
        Ok(serde_json::to_string_pretty(&save)?)
    }

    /// Parse and validate a save document, returning a fresh session world.
    ///
    /// The loaded world has no accepted hello and is not closed, so a client
    /// must handshake again. The tick, paused flag, treasury, and roads resume
    /// exactly as saved.
    pub fn from_save_json(json: &str) -> Result<Self, SaveError> {
        let value: serde_json::Value = serde_json::from_str(json)?;
        if let Some(raw) = value.get("placement_edits") {
            if !raw.is_array() {
                return Err(SaveError::InvalidPlacementEdits(
                    "placement_edits must be an array".to_string(),
                ));
            }
        }
        let save: ServerSave = serde_json::from_value(value)?;
        save.validate()?;
        Ok(Self::restore(save))
    }

    /// Atomically save to `path`, rotating the previous valid primary to
    /// `<path>.bak`.
    ///
    /// The new document is written to `<path>.tmp`, synced, and renamed. A
    /// corrupt existing primary is not copied over a good backup.
    pub fn save_to(&self, path: impl AsRef<Path>) -> Result<SaveReport, SaveError> {
        self.save_to_with_limit(path, MAX_SAVE_WRITE_BYTES)
    }

    /// Atomically save to `path` and keep `keep` rolling backups.
    ///
    /// `keep` is the total number of backup files, newest first:
    /// `world.json.bak`, `world.json.bak.1` … `world.json.bak.(keep-1)`.
    /// `keep == 1` is exactly [`Self::save_to`]. `keep == 0` keeps no backup
    /// but still writes through `.tmp` and rename.
    ///
    /// With `keep >= 2` the new primary is made durable first, then the chain
    /// is shifted down and the oldest file outside the window is deleted, and
    /// only then does the previous primary replace `.bak`. A rotation failure
    /// is returned in [`SaveRotation::error`] and never fails the save.
    pub fn save_to_rotating(
        &self,
        path: impl AsRef<Path>,
        keep: usize,
    ) -> Result<RotatingSaveReport, SaveError> {
        if keep > MAX_SAVE_BACKUPS {
            return Err(SaveError::Io(io::Error::new(
                io::ErrorKind::InvalidInput,
                format!("backup window {keep} exceeds {MAX_SAVE_BACKUPS}"),
            )));
        }
        self.save_with_rotation(path, MAX_SAVE_WRITE_BYTES, keep)
    }

    fn save_to_with_limit(
        &self,
        path: impl AsRef<Path>,
        limit: u64,
    ) -> Result<SaveReport, SaveError> {
        self.save_with_rotation(path, limit, 1)
            .map(|report| report.save)
    }

    fn save_with_rotation(
        &self,
        path: impl AsRef<Path>,
        limit: u64,
        keep: usize,
    ) -> Result<RotatingSaveReport, SaveError> {
        let path = path.as_ref();
        let json = self.to_save_json_pretty()?;
        let bytes = json.as_bytes();
        if bytes.len() as u64 > limit {
            return Err(SaveError::TooLarge {
                bytes: bytes.len() as u64,
                limit,
            });
        }

        // Read and validate the previous primary before touching the save
        // path. One open handle is both the regular-file check and the read: a
        // replace between `is_file()` and `fs::read` cannot swap the bytes that
        // are validated and rotated. A missing or non-regular path has no
        // previous save to rotate.
        let previous = previous_primary(path, bytes)?;

        // `keep == 1` is the historical single-backup path: copy the previous
        // primary to `.bak` first, then rename the new document into place.
        if keep == 1 {
            let mut backup_rotated = false;
            if let Some(existing) = &previous {
                write_atomic(&backup_path(path), existing)?;
                backup_rotated = true;
            }
            write_atomic(path, bytes)?;
            return Ok(RotatingSaveReport {
                save: SaveReport {
                    bytes: bytes.len() as u64,
                    backup_rotated,
                    recovered_from_backup: false,
                },
                rotation: SaveRotation {
                    keep,
                    files: backup_chain(path).len(),
                    error: None,
                },
            });
        }

        // `keep == 0` and `keep >= 2` write the new primary first, so a crash
        // during rotation can never lose the new save.
        write_atomic(path, bytes)?;
        let mut rotation = SaveRotation {
            keep,
            files: 0,
            error: None,
        };
        let mut backup_rotated = false;
        if keep == 0 {
            if let Err(error) = rotate_backups(path, 0) {
                rotation.error = Some(error);
            }
        } else if let Some(existing) = &previous {
            if let Err(error) = rotate_backups(path, keep) {
                rotation.error = Some(error);
            }
            // Keep the most recent previous generation in `.bak` even when
            // the shift failed, so recovery is never worse than today.
            match write_atomic(&backup_path(path), existing) {
                Ok(()) => backup_rotated = true,
                Err(error) => {
                    if rotation.error.is_none() {
                        rotation.error = Some(io::Error::other(error.to_string()));
                    }
                }
            }
        }
        rotation.files = backup_chain(path).len();
        Ok(RotatingSaveReport {
            save: SaveReport {
                bytes: bytes.len() as u64,
                backup_rotated,
                recovered_from_backup: false,
            },
            rotation,
        })
    }

    /// Load a world from `path`, falling back to `<path>.bak` when the primary
    /// is missing or corrupt.
    ///
    /// A future save version is **not** corruption: it fails closed with
    /// [`SaveError::UnsupportedVersion`] and never downgrades to the backup,
    /// so an older server cannot silently roll a newer save back to stale
    /// data.
    pub fn load_from(path: impl AsRef<Path>) -> Result<LoadedWorld, SaveError> {
        let path = path.as_ref();
        let backup = backup_path(path);

        let primary = read_save(path);
        match primary {
            Ok((world, bytes)) => {
                return Ok(LoadedWorld {
                    world,
                    report: SaveReport {
                        bytes,
                        backup_rotated: false,
                        recovered_from_backup: false,
                    },
                });
            }
            Err(error) if error.is_not_found() && !backup.is_file() => return Err(error),
            // A future-version save is a deliberate refusal, not corruption.
            // Falling back to `.bak` would load stale state from an older
            // schema; keep the stable code and the primary untouched.
            Err(error @ SaveError::UnsupportedVersion(_)) => return Err(error),
            Err(_) => {}
        }

        let primary_error = primary.expect_err("primary load failed");
        match read_save(&backup) {
            Ok((world, bytes)) => Ok(LoadedWorld {
                world,
                report: SaveReport {
                    bytes,
                    backup_rotated: false,
                    recovered_from_backup: true,
                },
            }),
            Err(backup_error) => {
                if primary_error.is_not_found() && backup_error.is_not_found() {
                    Err(SaveError::NotFound(path.to_path_buf()))
                } else {
                    Err(SaveError::Corrupt {
                        path: path.to_path_buf(),
                        reason: format!("primary: {primary_error}; backup: {backup_error}"),
                    })
                }
            }
        }
    }
}

impl ServerWorld {
    /// Load a world and enforce the D-035/D-045 content identity contract.
    ///
    /// Without `accept_missing_content` this is strictly fail-closed on a
    /// missing or mismatched pack identity. With it, a content-bound save
    /// whose recorded pack is absent or different loads the ordinary stores
    /// read-only: the recorded identity stays on the world, no runtime content
    /// is resolved, and every later save fails with `content_read_only`.
    pub fn load_from_content_checked(
        path: impl AsRef<Path>,
        expected: Option<&ContentIdentity>,
        accept_missing_content: bool,
    ) -> Result<LoadedWorld, SaveError> {
        let path = path.as_ref();
        let backup = backup_path(path);

        let primary = read_save(path);
        match primary {
            Ok((mut world, bytes)) => {
                let mode =
                    content_load_mode(expected, world.content.as_ref(), accept_missing_content)?;
                world.content_read_only = mode.read_only();
                return Ok(LoadedWorld {
                    world,
                    report: SaveReport {
                        bytes,
                        backup_rotated: false,
                        recovered_from_backup: false,
                    },
                });
            }
            Err(error) if error.is_not_found() && !backup.is_file() => return Err(error),
            Err(error @ SaveError::UnsupportedVersion(_)) => return Err(error),
            Err(_) => {}
        }

        let primary_error = primary.expect_err("primary load failed");
        let backup = read_save(&backup);
        match backup {
            Ok((mut world, bytes)) => {
                let mode =
                    content_load_mode(expected, world.content.as_ref(), accept_missing_content)?;
                world.content_read_only = mode.read_only();
                Ok(LoadedWorld {
                    world,
                    report: SaveReport {
                        bytes,
                        backup_rotated: false,
                        recovered_from_backup: true,
                    },
                })
            }
            Err(backup_error) => {
                if primary_error.is_not_found() && backup_error.is_not_found() {
                    Err(SaveError::NotFound(path.to_path_buf()))
                } else {
                    Err(SaveError::Corrupt {
                        path: path.to_path_buf(),
                        reason: format!("primary: {primary_error}; backup: {backup_error}"),
                    })
                }
            }
        }
    }
}

/// Path of the backup for a save path.
#[must_use]
pub fn backup_path(path: &Path) -> PathBuf {
    appended(path, SAVE_BACKUP_SUFFIX)
}

/// Path of the in-flight temp file for a save path.
#[must_use]
pub fn temp_path(path: &Path) -> PathBuf {
    appended(path, SAVE_TEMP_SUFFIX)
}

fn appended(path: &Path, suffix: &str) -> PathBuf {
    // Append to the final file name and rebuild the path, so a trailing
    // separator cannot make the suffix land outside the file's directory.
    // `with_extension` is not usable here: `world.json` must become
    // `world.json.bak`, not `world.bak`.
    let Some(file_name) = path.file_name() else {
        // `/` and `..` have no final file name; keep the suffix adjacent to
        // the path itself rather than silently returning it unchanged.
        let mut name = path.as_os_str().to_owned();
        name.push(suffix);
        return PathBuf::from(name);
    };
    let mut name = file_name.to_owned();
    name.push(suffix);
    path.with_file_name(name)
}

/// Path of one numbered rolling backup, `<path>.bak.<index>`.
#[must_use]
pub fn numbered_backup_path(path: &Path, index: usize) -> PathBuf {
    appended(path, &format!("{SAVE_BACKUP_SUFFIX}.{index}"))
}

/// Every rolling backup beside `path`, newest first.
///
/// The chain is `<path>.bak`, `<path>.bak.1` … in descending save age. Missing
/// or unreadable directories yield an empty chain.
#[must_use]
pub fn backup_chain(path: &Path) -> Vec<PathBuf> {
    let mut numbered = numbered_backups(path);
    numbered.sort_by_key(|backup| backup.index);
    let mut chain: Vec<PathBuf> = numbered.into_iter().map(|backup| backup.path).collect();
    let backup = backup_path(path);
    if backup.is_file() {
        chain.insert(0, backup);
    }
    chain
}

/// Shift `<path>.bak` → `<path>.bak.1` → … down one slot and delete the file
/// outside the `keep` window.
///
/// `keep` is the total number of backups, including `<path>.bak`. `keep == 1`
/// moves nothing (today's single backup); `keep == 0` deletes every backup.
/// The caller writes the newest generation to `<path>.bak` afterwards. This
/// touches only backup files, never the primary or `.tmp`. Returns the number
/// of files moved or deleted.
pub fn rotate_backups(path: &Path, keep: usize) -> io::Result<usize> {
    if keep > MAX_SAVE_BACKUPS {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            format!("backup window {keep} exceeds {MAX_SAVE_BACKUPS}"),
        ));
    }

    let backup = backup_path(path);
    let numbered = numbered_backups(path);
    let mut touched = 0;

    if keep == 0 {
        if backup.is_file() {
            fs::remove_file(&backup)?;
            touched += 1;
        }
        for entry in numbered {
            fs::remove_file(&entry.path)?;
            touched += 1;
        }
        return Ok(touched);
    }

    // Drop files outside the window first, so the widest slot is free.
    for entry in &numbered {
        if entry.index == 0 || entry.index >= keep {
            fs::remove_file(&entry.path)?;
            touched += 1;
        }
    }

    // Shift from the oldest in-window slot down: `.bak.(keep-2)` replaces
    // `.bak.(keep-1)`, which drops the oldest generation.
    for target in (2..keep).rev() {
        let source = numbered_backup_path(path, target - 1);
        if source.is_file() {
            replace_rename(&source, &numbered_backup_path(path, target))?;
            touched += 1;
        }
    }
    if backup.is_file() {
        replace_rename(&backup, &numbered_backup_path(path, 1))?;
        touched += 1;
    }
    Ok(touched)
}

struct NumberedBackup {
    index: usize,
    path: PathBuf,
}

fn numbered_backups(path: &Path) -> Vec<NumberedBackup> {
    let Some(file_name) = path.file_name() else {
        return Vec::new();
    };
    let mut prefix = file_name.to_owned();
    prefix.push(SAVE_BACKUP_SUFFIX);
    prefix.push(".");
    let prefix = prefix.to_string_lossy().into_owned();
    let Ok(entries) = fs::read_dir(sibling_directory(path)) else {
        return Vec::new();
    };
    let mut backups = Vec::new();
    for entry in entries.flatten() {
        let name = entry.file_name();
        let name = name.to_string_lossy();
        let Some(rest) = name.strip_prefix(prefix.as_str()) else {
            continue;
        };
        if rest.is_empty() || !rest.bytes().all(|byte| byte.is_ascii_digit()) {
            continue;
        }
        let Ok(index) = rest.parse::<usize>() else {
            continue;
        };
        backups.push(NumberedBackup {
            index,
            path: entry.path(),
        });
    }
    backups
}

fn sibling_directory(path: &Path) -> &Path {
    path.parent()
        .filter(|parent| !parent.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."))
}

/// Rename over an existing file. Unix replaces the destination atomically;
/// Windows needs the destination removed first.
fn replace_rename(from: &Path, to: &Path) -> io::Result<()> {
    match fs::rename(from, to) {
        Ok(()) => Ok(()),
        Err(error)
            if error.kind() == io::ErrorKind::AlreadyExists
                || error.kind() == io::ErrorKind::PermissionDenied =>
        {
            fs::remove_file(to)?;
            fs::rename(from, to)
        }
        Err(error) => Err(error),
    }
}

/// Read and validate the previous primary. A missing, non-regular, oversized,
/// corrupt, or byte-identical file has no previous generation to keep.
fn previous_primary(path: &Path, bytes: &[u8]) -> Result<Option<Vec<u8>>, SaveError> {
    match fs::OpenOptions::new().read(true).open(path) {
        Ok(existing_file) => {
            if !existing_file.metadata()?.is_file() {
                return Ok(None);
            }
            let mut existing = Vec::new();
            existing_file
                .take(MAX_SAVE_BYTES.saturating_add(1))
                .read_to_end(&mut existing)?;
            if existing.len() as u64 <= MAX_SAVE_BYTES
                && existing != bytes
                && is_valid_save(&existing)
            {
                Ok(Some(existing))
            } else {
                Ok(None)
            }
        }
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(SaveError::Io(error)),
    }
}

fn is_valid_save(bytes: &[u8]) -> bool {
    std::str::from_utf8(bytes)
        .ok()
        .and_then(|text| ServerWorld::from_save_json(text).ok())
        .is_some()
}

fn read_save_bytes(path: &Path) -> Result<Vec<u8>, SaveError> {
    let file = match fs::File::open(path) {
        Ok(file) => file,
        Err(error) if error.kind() == io::ErrorKind::NotFound => {
            return Err(SaveError::NotFound(path.to_path_buf()));
        }
        Err(error) => return Err(SaveError::Io(error)),
    };
    let metadata = file.metadata()?;
    if metadata.len() > MAX_SAVE_BYTES {
        return Err(SaveError::InvalidJson(format!(
            "save exceeds {} MiB",
            MAX_SAVE_BYTES / (1024 * 1024)
        )));
    }
    let mut bytes = Vec::new();
    // `metadata` is only a hint: the file can grow before the read. Bound the
    // read itself as well so a growing file cannot allocate past the cap.
    file.take(MAX_SAVE_BYTES.saturating_add(1))
        .read_to_end(&mut bytes)?;
    if bytes.len() as u64 > MAX_SAVE_BYTES {
        return Err(SaveError::InvalidJson(format!(
            "save exceeds {} MiB",
            MAX_SAVE_BYTES / (1024 * 1024)
        )));
    }
    Ok(bytes)
}

fn read_save(path: &Path) -> Result<(ServerWorld, u64), SaveError> {
    let bytes = read_save_bytes(path)?;
    let text = std::str::from_utf8(&bytes).map_err(|error| {
        SaveError::InvalidJson(format!(
            "not valid UTF-8 at byte {}: {error}",
            error.valid_up_to()
        ))
    })?;
    let world = ServerWorld::from_save_json(text)?;
    Ok((world, bytes.len() as u64))
}

/// Result of [`verify_save`], a read-only integrity check.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct VerifyReport {
    /// Save format version from the document.
    pub version: u16,
    /// `base` for an outer v1/v2 save, `pack` when a content identity is present.
    pub content: &'static str,
    /// Placement records in the restored store.
    pub placements: usize,
    /// Road records.
    pub roads: usize,
    /// Static population count.
    pub citizens: u32,
    /// Static completed-building count.
    pub buildings: u32,
    /// Restored tick.
    pub tick: u64,
    /// Recomputed world checksum.
    pub checksum: String,
    /// File size in bytes.
    pub bytes: u64,
}

/// Read and decode one save document, returning the raw JSON value, the
/// restored world, and the file size in bytes.
///
/// The named file is read directly: no `.bak` fallback, so a corrupt primary
/// is reported instead of masked.
fn read_save_report(path: &Path) -> Result<(serde_json::Value, ServerWorld, u64), SaveError> {
    let bytes = read_save_bytes(path)?;
    let text = std::str::from_utf8(&bytes).map_err(|error| {
        SaveError::InvalidJson(format!(
            "not valid UTF-8 at byte {}: {error}",
            error.valid_up_to()
        ))
    })?;
    let value: serde_json::Value = serde_json::from_str(text)?;
    let world = ServerWorld::from_save_json(text)?;
    Ok((value, world, bytes.len() as u64))
}

fn content_label(value: &serde_json::Value) -> &'static str {
    if value.get("content").is_some() {
        "pack"
    } else {
        "base"
    }
}

/// Validate a save file without starting a listener or writing anything.
///
/// The file is read directly: no `.bak` fallback, so a corrupt primary is
/// reported instead of masked. Every loader check (schema, versions, stores,
/// counts) runs, and the world checksum is recomputed from the restored state.
///
/// # Errors
///
/// Returns the same [`SaveError`] values as a normal load.
pub fn verify_save(path: impl AsRef<Path>) -> Result<VerifyReport, SaveError> {
    verify_save_bytes(&read_save_bytes(path.as_ref())?)
}

/// Validate save bytes that were already read from disk.
///
/// This is the shared loader check behind [`verify_save`] and
/// [`verify_save_chain`], so chain diagnostics never duplicate the parse or
/// validation rules.
fn verify_save_bytes(bytes: &[u8]) -> Result<VerifyReport, SaveError> {
    let text = std::str::from_utf8(bytes).map_err(|error| {
        SaveError::InvalidJson(format!(
            "not valid UTF-8 at byte {}: {error}",
            error.valid_up_to()
        ))
    })?;
    let value: serde_json::Value = serde_json::from_str(text)?;
    let version = value
        .get("format_version")
        .and_then(serde_json::Value::as_u64)
        .unwrap_or(0) as u16;
    let content = if value.get("content").is_some() {
        "pack"
    } else {
        "base"
    };
    let world = ServerWorld::from_save_json(text)?;
    Ok(VerifyReport {
        version,
        content,
        placements: world
            .placements
            .as_ref()
            .map_or(0, |store| store.placements.len()),
        roads: world.roads.roads.len(),
        citizens: world.population,
        buildings: world.buildings,
        tick: world.tick,
        checksum: world.checksum(),
        bytes: bytes.len() as u64,
    })
}

/// Result of [`stats_save`], a read-only summary of a saved world.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StatsReport {
    /// Save format version from the document.
    pub version: u16,
    /// `base` for a base-only save, `pack` when a content identity is present.
    pub content: &'static str,
    /// File size in bytes.
    pub bytes: u64,
    /// Placement records in the restored store.
    pub placements: usize,
    /// Road records.
    pub roads: usize,
    /// Static completed-building count.
    pub buildings: u32,
    /// Static population count persisted with the world.
    pub population: u32,
    /// District count from the saved city state.
    ///
    /// The current server save format does not persist district state, so this
    /// is `0` for every v1/v2/v3 save. It is reported explicitly so clients and
    /// operators get a stable field instead of a missing one.
    pub districts: usize,
    /// Recomputed world checksum.
    pub checksum: String,
}

impl StatsReport {
    /// Stable one-line operator marker.
    #[must_use]
    pub fn marker(&self) -> String {
        format!(
            "SERVER_STATS status=ok version={} content={} bytes={} buildings={} roads={} placements={} population={} districts={} checksum={}",
            self.version,
            self.content,
            self.bytes,
            self.buildings,
            self.roads,
            self.placements,
            self.population,
            self.districts,
            self.checksum
        )
    }

    /// Same fields as [`Self::marker`] as a JSON object.
    #[must_use]
    pub fn json(&self) -> serde_json::Value {
        serde_json::json!({
            "status": "ok",
            "version": self.version,
            "content": self.content,
            "bytes": self.bytes,
            "buildings": self.buildings,
            "roads": self.roads,
            "placements": self.placements,
            "population": self.population,
            "districts": self.districts,
            "checksum": self.checksum,
        })
    }
}

/// Summarize a save file without starting a listener or writing anything.
///
/// Reuses the same direct read and loader checks as [`verify_save`]; no `.bak`
/// fallback, no `.tmp`, and no file rotation. Counts come from the restored
/// world: placements/roads/buildings from their stores and `population` from
/// the saved static count. The save format does not yet persist a cohort
/// simulation or district state, so `districts` and any future cohort fields
/// are `0`.
///
/// # Errors
///
/// Returns the same [`SaveError`] values as a normal load.
pub fn stats_save(path: impl AsRef<Path>) -> Result<StatsReport, SaveError> {
    let (value, world, bytes) = read_save_report(path.as_ref())?;
    let version = value
        .get("format_version")
        .and_then(serde_json::Value::as_u64)
        .unwrap_or(0) as u16;
    Ok(StatsReport {
        version,
        content: content_label(&value),
        bytes,
        placements: world
            .placements
            .as_ref()
            .map_or(0, |store| store.placements.len()),
        roads: world.roads.roads.len(),
        buildings: world.buildings,
        population: world.population,
        districts: 0,
        checksum: world.checksum(),
    })
}

/// Chain-wide verdict for [`verify_save_chain`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum SaveChainStatus {
    /// The primary save verifies.
    Ok,
    /// The primary does not verify, but at least one backup does.
    Degraded,
    /// No file in the chain verifies.
    Failed,
}

impl SaveChainStatus {
    /// Stable marker/JSON spelling.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Ok => "ok",
            Self::Degraded => "degraded",
            Self::Failed => "failed",
        }
    }

    /// Process exit code used by `--verify-all`.
    #[must_use]
    pub const fn exit_code(self) -> i32 {
        match self {
            Self::Ok => 0,
            Self::Degraded => 1,
            Self::Failed => 2,
        }
    }
}

/// One existing file in the save chain.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct SaveChainFileReport {
    /// Zero-based inventory position; `0` is the newest file present.
    pub generation: usize,
    /// `primary`, `backup`, or `backup.N`.
    pub role: String,
    /// Path as supplied to the report.
    pub path: String,
    /// Size in bytes on disk.
    pub bytes: u64,
    /// Lowercase hex SHA-256 of the file bytes, or `-` when unreadable.
    pub sha256: String,
    /// `ok`, or the stable [`SaveError::code`] for a failed file.
    pub verify: String,
    /// Human-readable failure detail. Omitted when the file verifies.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

/// Maximum characters of failure detail serialized per chain entry.
///
/// A corrupt save can contain attacker-controlled field names that the loader
/// echoes in its error text. The JSON report keeps the actionable prefix and
/// never grows with the damaged document.
const MAX_CHAIN_ERROR_CHARS: usize = 512;

/// Bound failure detail for the structured report without splitting a char.
fn bounded_error_message(message: &str) -> String {
    let mut chars = message.chars();
    let mut bounded: String = chars.by_ref().take(MAX_CHAIN_ERROR_CHARS).collect();
    if chars.next().is_some() {
        for _ in 0..3 {
            bounded.pop();
        }
        bounded.push_str("...");
    }
    bounded
}

/// Read-only integrity report over a save and its backup chain.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct SaveChainReport {
    /// Chain-wide verdict.
    pub status: SaveChainStatus,
    /// Number of existing files inventoried.
    pub files: usize,
    /// Files in the chain that verified.
    pub verified: usize,
    /// Files in the chain that did not verify.
    pub unverified: usize,
    /// `ok` when the primary verifies, else `error`.
    pub primary: String,
    /// File name of the newest verified file, or `-` when none verifies.
    pub newest: String,
    /// SHA-256 of `newest`, or `-` when none verifies.
    pub checksum: String,
    /// Existing files, newest first.
    pub chain: Vec<SaveChainFileReport>,
}

impl SaveChainReport {
    /// One stable operator marker.
    #[must_use]
    pub fn marker(&self) -> String {
        format!(
            "SERVER_VERIFY_ALL status={} files={} primary={} newest={} checksum={}",
            self.status.as_str(),
            self.files,
            self.primary,
            self.newest,
            self.checksum
        )
    }

    /// Compact single-line JSON with the marker fields, counts, and the
    /// per-file chain in discovery (newest-first) order.
    ///
    /// Key order follows the struct declaration, and `chain` follows the
    /// deterministic inventory order, so repeated runs over one unchanged
    /// directory serialize byte-identically.
    ///
    /// # Errors
    ///
    /// Serialization of this plain data record cannot fail in practice; the
    /// result is surfaced for callers that prefer not to unwrap.
    pub fn to_json(&self) -> Result<String, serde_json::Error> {
        serde_json::to_string(self)
    }
}

/// Inventory the save chain for `path`, newest first.
///
/// The rule matches `scripts/rollback_check.sh` and
/// [`ServerWorld::save_to_rotating`]: the primary (when it exists), then
/// `<path>.bak`, then `<path>.bak.1` … `<path>.bak.10`. Only regular files that
/// exist are returned, and numbered files outside the 10-generation server
/// window are ignored. This is discovery only; nothing is read or written.
#[must_use]
pub fn save_chain(path: &Path) -> Vec<(String, PathBuf)> {
    let mut files = Vec::new();
    if path.is_file() {
        files.push(("primary".to_string(), path.to_path_buf()));
    }
    for candidate in backup_chain(path) {
        if candidate == backup_path(path) {
            files.push(("backup".to_string(), candidate));
            continue;
        }
        let role = (1..=MAX_SAVE_BACKUPS)
            .find(|index| candidate == numbered_backup_path(path, *index))
            .map(|index| format!("backup.{index}"));
        if let Some(role) = role {
            files.push((role, candidate));
        }
    }
    files
}

/// Verify every existing file in the save chain without writing anything.
///
/// The primary is checked directly (never masked by a `.bak` fallback), then
/// each backup newest-first. A file that cannot be read is reported with its
/// [`SaveError::code`]; the walk continues. The final verdict is `ok` when the
/// primary verifies, `degraded` when only a backup verifies, and `failed` when
/// nothing does.
#[must_use]
pub fn verify_save_chain(path: impl AsRef<Path>) -> SaveChainReport {
    let path = path.as_ref();
    let mut chain = Vec::new();
    for (generation, (role, file)) in save_chain(path).into_iter().enumerate() {
        let (bytes, sha256, verify, error) = match read_save_bytes(&file) {
            Ok(bytes) => {
                let sha256 = sha256_hex(&bytes);
                match verify_save_bytes(&bytes) {
                    Ok(_) => (bytes.len() as u64, sha256, "ok".to_string(), None),
                    Err(error) => (
                        bytes.len() as u64,
                        sha256,
                        error.code().to_string(),
                        Some(bounded_error_message(&error.to_string())),
                    ),
                }
            }
            Err(error) => {
                let bytes = fs::metadata(&file).map_or(0, |metadata| metadata.len());
                (
                    bytes,
                    "-".to_string(),
                    error.code().to_string(),
                    Some(bounded_error_message(&error.to_string())),
                )
            }
        };
        chain.push(SaveChainFileReport {
            generation,
            role,
            path: file.to_string_lossy().into_owned(),
            bytes,
            sha256,
            verify,
            error,
        });
    }

    let primary_ok = chain
        .iter()
        .any(|entry| entry.role == "primary" && entry.verify == "ok");
    let newest = chain.iter().find(|entry| entry.verify == "ok");
    let status = if primary_ok {
        SaveChainStatus::Ok
    } else if newest.is_some() {
        SaveChainStatus::Degraded
    } else {
        SaveChainStatus::Failed
    };
    let verified = chain.iter().filter(|entry| entry.verify == "ok").count();
    SaveChainReport {
        status,
        files: chain.len(),
        verified,
        unverified: chain.len() - verified,
        primary: if primary_ok { "ok" } else { "error" }.to_string(),
        newest: newest.map_or_else(
            || "-".to_string(),
            |entry| {
                Path::new(&entry.path).file_name().map_or_else(
                    || entry.path.clone(),
                    |name| name.to_string_lossy().into_owned(),
                )
            },
        ),
        checksum: newest.map_or_else(|| "-".to_string(), |entry| entry.sha256.clone()),
        chain,
    }
}

/// Lowercase hex SHA-256 of arbitrary bytes.
fn sha256_hex(bytes: &[u8]) -> String {
    use std::fmt::Write as _;

    use sha2::{Digest, Sha256};

    let digest = Sha256::digest(bytes);
    let mut hex = String::with_capacity(64);
    for byte in digest {
        write!(&mut hex, "{byte:02x}").expect("writing to a String cannot fail");
    }
    hex
}

fn write_atomic(path: &Path, bytes: &[u8]) -> Result<(), SaveError> {
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)?;
        }
    }

    let temp = temp_path(path);
    let result = write_temp_and_rename(path, &temp, bytes);
    if result.is_err() {
        let _ = fs::remove_file(&temp);
    }
    result
}

fn write_temp_and_rename(path: &Path, temp: &Path, bytes: &[u8]) -> Result<(), SaveError> {
    {
        let mut file = fs::OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .open(temp)?;
        file.write_all(bytes)?;
        file.sync_all()?;
    }
    fs::rename(temp, path)?;
    sync_parent(path);
    Ok(())
}

/// Best-effort parent directory sync. Opening a directory is not supported on
/// every platform; a failure here does not undo the rename.
fn sync_parent(path: &Path) {
    let Some(parent) = path.parent() else {
        return;
    };
    let directory = if parent.as_os_str().is_empty() {
        Path::new(".")
    } else {
        parent
    };
    if let Ok(handle) = fs::File::open(directory) {
        let _ = handle.sync_all();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use core_blueprint::{ActivatedEntry, ActivationDefinition};
    use core_city::economy::DAY_SECONDS;
    use core_city::placement::PlacementRequest;

    use crate::protocol::{ClientCommand, ServerMessage, TimeAction, LOOPBACK_SEED};

    use std::sync::atomic::{AtomicU64, Ordering};

    static COUNTER: AtomicU64 = AtomicU64::new(0);

    /// Optional `ServerSave` stores in the order the schema freeze covers them.
    const OPTIONAL_STORES: [&str; 4] = ["placements", "construction", "players", "settlements"];

    struct TempDir(PathBuf);

    impl TempDir {
        fn new() -> Self {
            let unique = COUNTER.fetch_add(1, Ordering::Relaxed);
            let path = std::env::temp_dir().join(format!(
                "townsmith-server-save-{}-{unique}",
                std::process::id()
            ));
            fs::create_dir_all(&path).expect("temp dir");
            Self(path)
        }

        fn join(&self, name: &str) -> PathBuf {
            self.0.join(name)
        }
    }

    impl Drop for TempDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn hello() -> ClientCommand {
        ClientCommand::Hello {
            protocol_version: crate::protocol::PROTOCOL_VERSION,
            content_hash: "0123456789abcdef".repeat(4),
            player_name: "mayor".to_string(),
        }
    }

    fn played_world() -> ServerWorld {
        let mut world = ServerWorld::with_role(LOOPBACK_SEED, crate::world::ClientRole::Admin);
        world.apply(&hello());
        world.apply(&ClientCommand::SetTax {
            resident_rate: 12,
            business_rate: 8,
        });
        world.apply(&ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        });
        world.apply(&ClientCommand::TimeControl {
            action: TimeAction::Pause,
        });
        world
    }

    fn save_json(value: &serde_json::Value) -> String {
        serde_json::to_string_pretty(value).expect("json")
    }

    #[test]
    fn save_round_trip_preserves_state_and_checksum() {
        let world = played_world();
        let json = world.to_save_json_pretty().expect("json");
        let loaded = ServerWorld::from_save_json(&json).expect("load");

        assert_eq!(loaded.to_save(), world.to_save());
        assert_eq!(loaded.checksum(), world.checksum());
        assert_eq!(loaded.tick, 2);
        assert_eq!(loaded.economy.days_elapsed, 0.0);
        assert_eq!(loaded.economy.tax_per_resident_per_day, 12.0);
        assert_eq!(loaded.roads.roads.len(), 1);
        assert!(loaded.paused);
        assert_eq!(loaded.session_id(), world.session_id());
        assert!(!loaded.hello_accepted());
        assert!(!loaded.is_closed());
    }

    #[test]
    fn save_round_trip_preserves_players_and_settlements() {
        let mut world = played_world();
        let player = world.player_id().expect("hello assigns a player id");
        let mut settlements = SettlementStore::new(LOOPBACK_SEED);
        settlements
            .found_for_player(
                &core_city::settlement::SettlementRequest {
                    name: "Round Trip".to_string(),
                    owner: "mayor".to_string(),
                    center: [0, 0],
                    radius_m: 64,
                },
                player,
            )
            .expect("found settlement");
        world.settlements = Some(settlements);

        let json = world.to_save_json_pretty().expect("json");
        let loaded = ServerWorld::from_save_json(&json).expect("load");

        assert_eq!(loaded.players, world.players);
        assert_eq!(loaded.settlements, world.settlements);
        assert_eq!(loaded.checksum(), world.checksum());
    }

    #[test]
    fn empty_players_and_settlements_are_omitted_and_byte_identical() {
        let json = ServerWorld::new(LOOPBACK_SEED)
            .to_save_json_pretty()
            .expect("json");
        let value: serde_json::Value = serde_json::from_str(&json).expect("value");
        assert!(value.get("players").is_none());
        assert!(value.get("settlements").is_none());
        assert!(value.get("activation").is_none());

        let loaded = ServerWorld::from_save_json(&json).expect("load");
        assert_eq!(loaded.to_save_json_pretty().expect("re-save"), json);
    }

    #[test]
    fn activation_set_roundtrips_and_preserves_order() {
        let hash = format!("blake3:{}", "ab".repeat(32));
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        world.activated_packages = vec![
            ActivatedEntry {
                id: "dep".to_string(),
                content_hash: hash.clone(),
                definitions: vec![ActivationDefinition::blueprint("dep", hash.clone())],
            },
            ActivatedEntry {
                id: "house".to_string(),
                content_hash: hash.clone(),
                definitions: vec![ActivationDefinition::blueprint("house", hash.clone())],
            },
        ];

        let json = world.to_save_json_pretty().expect("json");
        let value: serde_json::Value = serde_json::from_str(&json).expect("value");
        assert_eq!(
            value["activation"]["format_version"],
            ACTIVATION_SAVE_VERSION
        );
        assert_eq!(value["activation"]["packages"][0]["id"], "dep");
        assert_eq!(value["activation"]["packages"][1]["id"], "house");

        let loaded = ServerWorld::from_save_json(&json).expect("load");
        assert_eq!(loaded.activated_packages, world.activated_packages);
        assert_eq!(loaded.checksum(), world.checksum());
        assert_eq!(loaded.to_save_json_pretty().expect("re-save"), json);
    }

    #[test]
    fn duplicate_activation_package_ids_are_rejected() {
        let hash = format!("blake3:{}", "ab".repeat(32));
        let mut value: serde_json::Value = serde_json::from_str(
            &ServerWorld::new(LOOPBACK_SEED)
                .to_save_json_pretty()
                .unwrap(),
        )
        .expect("value");
        value["activation"] = serde_json::json!({
            "format_version": ACTIVATION_SAVE_VERSION,
            "packages": [
                {"id": "dep", "content_hash": hash, "definitions": []},
                {"id": "dep", "content_hash": hash, "definitions": []}
            ]
        });
        let error = ServerWorld::from_save_json(&save_json(&value)).expect_err("duplicate");
        assert_eq!(error.code(), codes::INVALID_ACTIVATION);
    }

    #[test]
    fn foreign_seed_players_and_settlements_are_rejected() {
        for field in ["players", "settlements"] {
            let mut value: serde_json::Value = serde_json::from_str(
                &ServerWorld::new(LOOPBACK_SEED)
                    .to_save_json_pretty()
                    .expect("json"),
            )
            .expect("value");
            let foreign = LOOPBACK_SEED + 1;
            value[field] = match field {
                "players" => serde_json::to_value(PlayerRegistry::new(foreign)).expect("players"),
                _ => serde_json::to_value(SettlementStore::new(foreign)).expect("settlements"),
            };
            let error = ServerWorld::from_save_json(&save_json(&value)).expect_err("foreign seed");
            assert_eq!(error.code(), codes::SEED_MISMATCH, "{field}");
        }
    }

    #[test]
    fn save_json_has_the_v1_shape() {
        let json = ServerWorld::new(LOOPBACK_SEED)
            .to_save_json_pretty()
            .expect("json");
        let value: serde_json::Value = serde_json::from_str(&json).expect("value");
        assert_eq!(value["format_version"], SERVER_SAVE_FORMAT_VERSION);
        assert_eq!(value["seed"], LOOPBACK_SEED);
        assert_eq!(value["tick"], 0);
        assert!(value["economy"].is_object());
        assert!(value["roads"].is_object());
        assert!(json.contains('\n'), "save uses pretty JSON");
    }

    #[test]
    fn format_version_zero_and_two_are_rejected() {
        let mut value: serde_json::Value = serde_json::from_str(
            &ServerWorld::new(LOOPBACK_SEED)
                .to_save_json_pretty()
                .unwrap(),
        )
        .unwrap();
        // Version 2 is the next outer version (D-034); a v1 reader must not
        // guess at it.
        for version in [0u16, 2u16] {
            value["format_version"] = version.into();
            let error =
                ServerWorld::from_save_json(&save_json(&value)).expect_err("unsupported version");
            assert_eq!(
                error.code(),
                codes::UNSUPPORTED_VERSION,
                "version {version}"
            );
        }
    }

    #[test]
    fn seed_mismatches_are_rejected_for_both_stores() {
        let mut value: serde_json::Value = serde_json::from_str(
            &ServerWorld::new(LOOPBACK_SEED)
                .to_save_json_pretty()
                .unwrap(),
        )
        .unwrap();

        value["roads"]["seed"] = (LOOPBACK_SEED + 1).into();
        let error = ServerWorld::from_save_json(&save_json(&value)).expect_err("road seed");
        assert_eq!(error.code(), codes::SEED_MISMATCH);

        value["roads"]["seed"] = LOOPBACK_SEED.into();
        value["economy"]["seed"] = (LOOPBACK_SEED + 2).into();
        let error = ServerWorld::from_save_json(&save_json(&value)).expect_err("economy seed");
        assert_eq!(error.code(), codes::SEED_MISMATCH);
    }

    #[test]
    fn invalid_counts_are_rejected() {
        let mut value: serde_json::Value = serde_json::from_str(
            &ServerWorld::new(LOOPBACK_SEED)
                .to_save_json_pretty()
                .unwrap(),
        )
        .unwrap();

        value["population"] = 0.into();
        assert_eq!(
            ServerWorld::from_save_json(&save_json(&value))
                .expect_err("population")
                .code(),
            codes::INVALID_COUNTS
        );

        value["population"] = 100.into();
        value["employed"] = 101.into();
        assert_eq!(
            ServerWorld::from_save_json(&save_json(&value))
                .expect_err("employed")
                .code(),
            codes::INVALID_COUNTS
        );

        value["employed"] = 60.into();
        value["buildings"] = 0.into();
        assert_eq!(
            ServerWorld::from_save_json(&save_json(&value))
                .expect_err("buildings")
                .code(),
            codes::INVALID_COUNTS
        );
    }

    #[test]
    fn road_store_validation_runs_on_load() {
        let mut world = played_world();
        world.roads.next_id = 1;
        let json = serde_json::to_string_pretty(&world.to_save()).expect("json");
        let error = ServerWorld::from_save_json(&json).expect_err("roads");
        assert_eq!(error.code(), codes::INVALID_ROADS);
    }

    #[test]
    fn economy_validation_runs_on_load() {
        let mut world = played_world();
        world.economy.tax_per_resident_per_day = -1.0;
        let json = serde_json::to_string_pretty(&world.to_save()).expect("json");
        let error = ServerWorld::from_save_json(&json).expect_err("economy");
        assert_eq!(error.code(), codes::INVALID_ECONOMY);
    }

    #[test]
    fn invalid_json_is_rejected() {
        assert_eq!(
            ServerWorld::from_save_json("{").expect_err("json").code(),
            codes::INVALID_JSON
        );
        assert_eq!(
            ServerWorld::from_save_json(r#"{"format_version":1}"#)
                .expect_err("schema")
                .code(),
            codes::INVALID_JSON
        );
    }

    #[test]
    fn atomic_save_leaves_no_temp_and_rotates_backup() {
        let dir = TempDir::new();
        let path = dir.join("world.json");

        let mut world = ServerWorld::new(LOOPBACK_SEED);
        let first = world.save_to(&path).expect("first save");
        assert!(!first.backup_rotated);
        assert!(first.bytes > 0);
        assert!(path.is_file());
        assert!(!temp_path(&path).exists());
        assert!(!backup_path(&path).exists());

        world.advance_day(DAY_SECONDS);
        let second = world.save_to(&path).expect("second save");
        assert!(second.backup_rotated);
        assert!(!temp_path(&path).exists());
        assert!(backup_path(&path).is_file());

        let backup = ServerWorld::load_from(backup_path(&path)).expect("backup load");
        assert_eq!(backup.world.tick, 0);
    }

    /// Save one generation and return the exact bytes written to the primary.
    fn save_generation(world: &mut ServerWorld, path: &Path, keep: usize) -> Vec<u8> {
        let expected = world.to_save_json_pretty().expect("serialize").into_bytes();
        let report = world.save_to_rotating(path, keep).expect("rotating save");
        assert!(
            report.rotation.error.is_none(),
            "rotation: {:?}",
            report.rotation.error
        );
        expected
    }

    #[test]
    fn rotate_zero_keeps_no_backup() {
        let dir = TempDir::new();
        let path = dir.join("world.json");
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        save_generation(&mut world, &path, 1);
        world.advance_day(DAY_SECONDS);
        save_generation(&mut world, &path, 1);
        assert!(backup_path(&path).is_file());

        world.advance_day(DAY_SECONDS);
        let expected = save_generation(&mut world, &path, 0);
        assert_eq!(fs::read(&path).expect("primary"), expected);
        assert!(!backup_path(&path).exists());
        assert_eq!(rotate_backups(&path, 0).expect("repeat"), 0);
        assert!(backup_chain(&path).is_empty());
        assert_eq!(ServerWorld::load_from(&path).expect("load").world.tick, 2);
    }

    #[test]
    fn rotate_one_matches_the_default_single_backup() {
        let dir = TempDir::new();
        let path = dir.join("world.json");
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        let first = save_generation(&mut world, &path, 1);
        world.advance_day(DAY_SECONDS);
        let second = save_generation(&mut world, &path, 1);

        assert_eq!(fs::read(&path).expect("primary"), second);
        assert_eq!(fs::read(backup_path(&path)).expect("backup"), first);
        assert!(!numbered_backup_path(&path, 1).exists());
        assert!(!temp_path(&path).exists());
        assert_eq!(backup_chain(&path).len(), 1);
    }

    #[test]
    fn rotate_three_shifts_and_drops_the_oldest() {
        let dir = TempDir::new();
        let path = dir.join("world.json");
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        let mut generations = Vec::new();
        for day in 0..5 {
            if day > 0 {
                world.advance_day(DAY_SECONDS);
            }
            generations.push(save_generation(&mut world, &path, 3));
        }

        assert_eq!(fs::read(&path).expect("primary"), generations[4]);
        assert_eq!(fs::read(backup_path(&path)).expect(".bak"), generations[3]);
        assert_eq!(
            fs::read(numbered_backup_path(&path, 1)).expect(".bak.1"),
            generations[2]
        );
        assert_eq!(
            fs::read(numbered_backup_path(&path, 2)).expect(".bak.2"),
            generations[1]
        );
        assert!(!numbered_backup_path(&path, 3).exists());
        assert_eq!(backup_chain(&path).len(), 3);
    }

    #[test]
    fn four_saves_with_two_backups_pin_each_generation() {
        let dir = TempDir::new();
        let path = dir.join("world.json");
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        let mut generations = Vec::new();
        for day in 0..4 {
            if day > 0 {
                world.advance_day(DAY_SECONDS);
            }
            generations.push(save_generation(&mut world, &path, 2));
        }

        assert_eq!(fs::read(&path).expect("primary"), generations[3]);
        assert_eq!(fs::read(backup_path(&path)).expect(".bak"), generations[2]);
        assert_eq!(
            fs::read(numbered_backup_path(&path, 1)).expect(".bak.1"),
            generations[1]
        );
        assert!(!numbered_backup_path(&path, 2).exists());
        assert_eq!(backup_chain(&path).len(), 2);
        assert_eq!(ServerWorld::load_from(&path).expect("load").world.tick, 3);
        assert_eq!(
            ServerWorld::load_from(backup_path(&path))
                .expect("load .bak")
                .world
                .tick,
            2
        );
    }

    #[test]
    fn rotating_a_missing_backup_is_a_noop() {
        let dir = TempDir::new();
        let path = dir.join("world.json");
        assert_eq!(rotate_backups(&path, 3).expect("rotate"), 0);
        assert!(!backup_path(&path).exists());
        assert!(backup_chain(&path).is_empty());
    }

    #[test]
    fn rotation_error_does_not_delete_the_new_save() {
        let dir = TempDir::new();
        let path = dir.join("world.json");
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        save_generation(&mut world, &path, 1);
        world.advance_day(DAY_SECONDS);
        save_generation(&mut world, &path, 1);

        // A directory in an out-of-window slot cannot be removed, so the
        // rotation fails without touching the primary.
        fs::create_dir(numbered_backup_path(&path, 2)).expect("blocking directory");

        world.advance_day(DAY_SECONDS);
        let expected = world.to_save_json_pretty().expect("serialize").into_bytes();
        let report = world
            .save_to_rotating(&path, 2)
            .expect("save still succeeds");
        assert!(
            report.rotation.error.is_some(),
            "rotation reports the error"
        );
        assert_eq!(fs::read(&path).expect("primary"), expected);
        assert_eq!(ServerWorld::load_from(&path).expect("load").world.tick, 2);
    }

    #[test]
    fn corrupt_primary_recovers_the_backup() {
        let dir = TempDir::new();
        let path = dir.join("world.json");

        let mut world = ServerWorld::new(LOOPBACK_SEED);
        world.save_to(&path).expect("first save");
        world.advance_day(DAY_SECONDS);
        world.save_to(&path).expect("second save");
        assert_eq!(
            ServerWorld::load_from(&path).expect("primary").world.tick,
            1
        );

        fs::write(&path, b"{ not json").expect("corrupt primary");
        let loaded = ServerWorld::load_from(&path).expect("recover");
        assert!(loaded.report.recovered_from_backup);
        assert_eq!(loaded.world.tick, 0);
        assert!(!temp_path(&path).exists());
    }

    #[test]
    fn both_corrupt_saves_are_rejected() {
        let dir = TempDir::new();
        let path = dir.join("world.json");
        ServerWorld::new(LOOPBACK_SEED)
            .save_to(&path)
            .expect("save");
        fs::write(&path, b"{").expect("corrupt primary");
        fs::write(backup_path(&path), b"[]").expect("corrupt backup");

        let error = ServerWorld::load_from(&path).expect_err("both corrupt");
        assert_eq!(error.code(), codes::CORRUPT);
        assert!(error.to_string().contains("primary"));
    }

    #[test]
    fn missing_saves_are_rejected() {
        let dir = TempDir::new();
        let error = ServerWorld::load_from(dir.join("absent.json")).expect_err("missing");
        assert_eq!(error.code(), codes::NOT_FOUND);
    }

    #[test]
    fn oversized_save_is_rejected_before_parsing() {
        let dir = TempDir::new();
        let path = dir.join("oversized.json");
        // Sparse file: only the length is materialized. `read_save` must
        // reject it from the opened handle's metadata without parsing it.
        let file = fs::File::create(&path).expect("create sparse save");
        file.set_len(MAX_SAVE_BYTES + 1).expect("set sparse length");
        drop(file);

        let error = read_save(&path).expect_err("oversized save");
        assert_eq!(error.code(), codes::INVALID_JSON);
        assert!(
            error.to_string().contains("exceeds"),
            "the cap is reported: {error}"
        );
    }

    #[test]
    fn vanished_primary_skips_backup_rotation() {
        let dir = TempDir::new();
        let path = dir.join("world.json");
        ServerWorld::new(LOOPBACK_SEED)
            .save_to(&path)
            .expect("seed save");
        fs::remove_file(&path).expect("remove primary");

        let mut world = ServerWorld::new(LOOPBACK_SEED);
        world.advance_day(DAY_SECONDS);
        let report = world.save_to(&path).expect("save after removal");
        assert!(!report.backup_rotated);
        assert!(!backup_path(&path).exists());
        assert!(path.is_file());
    }

    #[test]
    fn directory_at_the_save_path_is_not_rotated() {
        let dir = TempDir::new();
        let path = dir.join("world.json");
        fs::create_dir(&path).expect("directory at save path");

        let error = ServerWorld::new(LOOPBACK_SEED)
            .save_to(&path)
            .expect_err("a directory is not a save");
        assert_eq!(error.code(), codes::IO);
        assert!(!backup_path(&path).exists());
        assert!(!temp_path(&path).exists());
    }

    #[test]
    fn backup_and_temp_paths_append_to_the_file_name() {
        let path = Path::new("saves/world.json");
        assert_eq!(backup_path(path), Path::new("saves/world.json.bak"));
        assert_eq!(temp_path(path), Path::new("saves/world.json.tmp"));

        let extensionless = Path::new("saves/world");
        assert_eq!(backup_path(extensionless), Path::new("saves/world.bak"));
    }

    #[test]
    fn trailing_separator_keeps_the_suffix_in_the_parent_directory() {
        let path = Path::new("saves/world.json/");
        let backup = backup_path(path);
        assert_eq!(backup, Path::new("saves/world.json.bak"));
        assert_eq!(backup.parent(), Some(Path::new("saves")));
        assert_eq!(temp_path(path), Path::new("saves/world.json.tmp"));
    }

    #[test]
    fn a_corrupt_primary_does_not_clobber_a_good_backup() {
        let dir = TempDir::new();
        let path = dir.join("world.json");

        let mut world = ServerWorld::new(LOOPBACK_SEED);
        world.save_to(&path).expect("first save");
        world.advance_day(DAY_SECONDS);
        world.save_to(&path).expect("second save");
        assert_eq!(
            ServerWorld::load_from(backup_path(&path))
                .unwrap()
                .world
                .tick,
            0
        );

        fs::write(&path, b"{").expect("corrupt primary");
        world.advance_day(DAY_SECONDS);
        let report = world.save_to(&path).expect("save over corrupt primary");
        assert!(!report.backup_rotated);

        let backup = ServerWorld::load_from(backup_path(&path)).expect("backup");
        assert_eq!(backup.world.tick, 0);
        assert_eq!(
            ServerWorld::load_from(&path).expect("primary").world.tick,
            2
        );
    }

    #[test]
    fn write_cap_fails_before_touching_primary_or_backup() {
        let dir = TempDir::new();
        let path = dir.join("world.json");
        let world = played_world();
        world.save_to(&path).expect("save");
        let primary = fs::read(&path).expect("primary");
        let backup = backup_path(&path);
        assert!(!backup.exists());

        let error = world.save_to_with_limit(&path, 8).expect_err("cap");
        assert_eq!(error.code(), codes::TOO_LARGE);
        assert_eq!(fs::read(&path).expect("primary after"), primary);
        assert!(!backup.exists());
        assert!(!dir.join("world.json.tmp").exists());

        world.save_to(&path).expect("normal save still works");
    }

    #[test]
    fn save_after_commands_then_load_resumes_the_tick() {
        let dir = TempDir::new();
        let path = dir.join("world.json");
        let world = played_world();
        world.save_to(&path).expect("save");

        let mut loaded = ServerWorld::load_from(&path).expect("load").world;
        assert_eq!(loaded.tick, 2);
        assert!(matches!(
            loaded.apply(&hello()),
            ServerMessage::Welcome { tick: 2, .. }
        ));
        let snapshot = loaded.apply(&ClientCommand::SetTax {
            resident_rate: 20,
            business_rate: 5,
        });
        match snapshot {
            ServerMessage::Snapshot {
                tick,
                population,
                balance,
                checksum,
                ..
            } => {
                assert_eq!(tick, 3);
                assert_eq!(population, world.population);
                assert_eq!(balance, world.balance_units());
                assert_eq!(checksum, loaded.checksum());
                assert_eq!(checksum.len(), 16);
            }
            other => panic!("expected snapshot, got {other:?}"),
        }
        assert_eq!(loaded.roads.roads.len(), 1);
        assert_eq!(loaded.economy.tax_per_resident_per_day, 20.0);
    }

    #[test]
    fn paused_state_round_trips() {
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        world.paused = true;
        let json = world.to_save_json_pretty().expect("json");
        let loaded = ServerWorld::from_save_json(&json).expect("load");
        assert!(loaded.paused);
        assert_eq!(loaded.checksum(), world.checksum());
        match loaded.snapshot() {
            ServerMessage::Snapshot { paused, .. } => assert!(paused),
            other => panic!("expected snapshot, got {other:?}"),
        }
    }

    fn placement_and_site_stores() -> (PlacementStore, ConstructionStore) {
        let hash = format!("blake3:{}", "ab".repeat(32));
        let request = PlacementRequest {
            blueprint_id: "townsmith:save_house".to_string(),
            blueprint_hash: hash.clone(),
            blueprint_path: format!("tsbp:blake3:{}", "ab".repeat(32)),
            name: "Save House".to_string(),
            bounds_m: [3.2, 3.2, 3.2],
            center_x: 0.0,
            center_z: 0.0,
            rotation_deg: 0,
            material_cost: 100.0,
            resident_capacity: 2,
            job_slots: 1,
            solid_voxels: 10,
            structure: None,
        };
        let mut placements = PlacementStore::new(LOOPBACK_SEED);
        placements
            .place(&request, |_, _| 40)
            .expect("placement record");
        let mut construction = ConstructionStore::default();
        construction
            .add_priced_site(1, 10, 100.0)
            .expect("construction site");
        (placements, construction)
    }

    fn world_with_placement_and_site() -> ServerWorld {
        let (placements, construction) = placement_and_site_stores();
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        world.placements = Some(placements);
        world.construction = Some(construction);
        world
    }

    /// Every optional store populated: registered player, owned settlement,
    /// placement, and construction site.
    fn world_with_all_optional_stores() -> ServerWorld {
        let mut world = played_world();
        let player = world.player_id().expect("hello assigns a player id");
        let mut settlements = SettlementStore::new(LOOPBACK_SEED);
        settlements
            .found_for_player(
                &core_city::settlement::SettlementRequest {
                    name: "Combined".to_string(),
                    owner: "mayor".to_string(),
                    center: [4, -4],
                    radius_m: 64,
                },
                player,
            )
            .expect("found settlement");
        world.settlements = Some(settlements);

        let (placements, construction) = placement_and_site_stores();
        world.placements = Some(placements);
        world.construction = Some(construction);
        world
    }

    #[test]
    fn save_omits_placement_stores_when_absent() {
        let json = ServerWorld::new(LOOPBACK_SEED)
            .to_save_json_pretty()
            .expect("json");
        assert!(!json.contains("\"placements\""));
        assert!(!json.contains("\"construction\""));
        let loaded = ServerWorld::from_save_json(&json).expect("load");
        assert!(loaded.placements.is_none());
        assert!(loaded.construction.is_none());
        assert!(loaded.blueprint_library.is_none());
        assert!(loaded.policies.is_none());
    }

    #[test]
    fn placement_and_construction_round_trip() {
        let world = world_with_placement_and_site();
        let json = world.to_save_json_pretty().expect("json");
        let value: serde_json::Value = serde_json::from_str(&json).expect("value");
        assert!(value["placements"].is_object());
        assert!(value["construction"].is_object());
        assert!(!json.contains("/tmp"));
        assert!(!json.contains("/media"));
        let stored = value["placements"]["placements"][0]["blueprint_path"]
            .as_str()
            .expect("stored reference");
        assert!(stored.starts_with("tsbp:blake3:"));
        assert!(!stored.contains('/'));

        let loaded = ServerWorld::from_save_json(&json).expect("load");
        assert_eq!(loaded.checksum(), world.checksum());
        assert_eq!(loaded.placements, world.placements);
        assert_eq!(loaded.construction, world.construction);
        assert!(loaded.blueprint_library.is_none());
        assert!(loaded.policies.is_none());
    }

    #[test]
    fn placement_and_construction_file_round_trip() {
        let dir = TempDir::new();
        let path = dir.join("world.json");
        let world = world_with_placement_and_site();
        world.save_to(&path).expect("save");
        let loaded = ServerWorld::load_from(&path).expect("load");
        assert_eq!(loaded.world.checksum(), world.checksum());
        assert_eq!(
            loaded
                .world
                .placements
                .as_ref()
                .map(|store| store.placements.len()),
            Some(1)
        );
        assert_eq!(
            loaded
                .world
                .construction
                .as_ref()
                .map(|store| store.site_count()),
            Some(1)
        );
    }

    #[test]
    fn placement_seed_mismatch_is_rejected() {
        let mut value: serde_json::Value = serde_json::from_str(
            &world_with_placement_and_site()
                .to_save_json_pretty()
                .unwrap(),
        )
        .unwrap();
        value["placements"]["seed"] = (LOOPBACK_SEED + 1).into();
        let error = ServerWorld::from_save_json(&save_json(&value)).expect_err("placement seed");
        assert_eq!(error.code(), codes::SEED_MISMATCH);
    }

    #[test]
    fn invalid_placement_store_is_rejected() {
        let mut value: serde_json::Value = serde_json::from_str(
            &world_with_placement_and_site()
                .to_save_json_pretty()
                .unwrap(),
        )
        .unwrap();
        value["placements"]["next_id"] = 1.into();
        let error = ServerWorld::from_save_json(&save_json(&value)).expect_err("placement store");
        assert_eq!(error.code(), codes::INVALID_PLACEMENTS);
    }

    #[test]
    fn invalid_construction_store_is_rejected() {
        let mut value: serde_json::Value = serde_json::from_str(
            &world_with_placement_and_site()
                .to_save_json_pretty()
                .unwrap(),
        )
        .unwrap();
        value["construction"]["crew_capacity"] = 65.into();
        let error =
            ServerWorld::from_save_json(&save_json(&value)).expect_err("construction store");
        assert_eq!(error.code(), codes::INVALID_CONSTRUCTION);
    }

    #[test]
    fn legacy_v1_json_without_optional_stores_loads_and_resaves_identically() {
        let source = played_world();
        let mut legacy = source.to_save();
        legacy.players = None;
        legacy.settlements = None;
        legacy.placements = None;
        legacy.construction = None;
        let legacy_json = serde_json::to_string_pretty(&legacy).expect("legacy json");
        let value: serde_json::Value = serde_json::from_str(&legacy_json).expect("value");
        for field in OPTIONAL_STORES {
            assert!(value.get(field).is_none(), "{field} must be absent");
        }

        let loaded = ServerWorld::from_save_json(&legacy_json).expect("legacy load");
        assert!(loaded.players.is_empty());
        assert!(loaded.settlements.is_none());
        assert!(loaded.placements.is_none());
        assert!(loaded.construction.is_none());
        assert_eq!(loaded.checksum(), source.checksum());
        assert_eq!(loaded.to_save_json_pretty().expect("re-save"), legacy_json);
    }

    #[test]
    fn optional_stores_are_omitted_when_absent_and_present_when_populated() {
        let empty_json = ServerWorld::new(LOOPBACK_SEED)
            .to_save_json_pretty()
            .expect("empty json");
        let empty: serde_json::Value = serde_json::from_str(&empty_json).expect("value");
        for field in OPTIONAL_STORES {
            assert!(empty.get(field).is_none(), "{field} must be omitted");
        }

        // An explicitly empty player registry is still omitted: the rule is
        // "no players", not "no registry object".
        let mut no_players = ServerWorld::new(LOOPBACK_SEED);
        no_players.players = PlayerRegistry::new(LOOPBACK_SEED);
        let no_players_json = no_players.to_save_json_pretty().expect("json");
        let no_players_value: serde_json::Value =
            serde_json::from_str(&no_players_json).expect("value");
        assert!(no_players_value.get("players").is_none());

        let populated_json = world_with_all_optional_stores()
            .to_save_json_pretty()
            .expect("populated json");
        let populated: serde_json::Value = serde_json::from_str(&populated_json).expect("value");
        for field in OPTIONAL_STORES {
            assert!(populated.get(field).is_some(), "{field} must be present");
            assert!(!populated[field].is_null(), "{field} must not be null");
        }
    }

    #[test]
    fn combined_save_round_trips_every_optional_store() {
        let world = world_with_all_optional_stores();
        let json = world.to_save_json_pretty().expect("json");
        let loaded = ServerWorld::from_save_json(&json).expect("load");

        assert_eq!(loaded.players, world.players);
        assert_eq!(loaded.settlements, world.settlements);
        assert_eq!(loaded.placements, world.placements);
        assert_eq!(loaded.construction, world.construction);
        assert_eq!(loaded.to_save(), world.to_save());
        assert_eq!(loaded.checksum(), world.checksum());
    }

    #[test]
    fn foreign_seed_in_each_optional_store_is_rejected() {
        let foreign = LOOPBACK_SEED + 1;
        // Construction carries no seed; it is validated structurally instead.
        let stores = [
            (
                "placements",
                serde_json::to_value(PlacementStore::new(foreign)).expect("placements"),
            ),
            (
                "players",
                serde_json::to_value(PlayerRegistry::new(foreign)).expect("players"),
            ),
            (
                "settlements",
                serde_json::to_value(SettlementStore::new(foreign)).expect("settlements"),
            ),
        ];
        let base = ServerWorld::new(LOOPBACK_SEED)
            .to_save_json_pretty()
            .expect("json");
        for (field, store) in stores {
            let mut value: serde_json::Value = serde_json::from_str(&base).expect("value");
            value[field] = store;
            let error = ServerWorld::from_save_json(&save_json(&value)).expect_err(field);
            assert_eq!(error.code(), codes::SEED_MISMATCH, "{field}");
        }
    }

    #[test]
    fn malformed_players_and_settlements_are_rejected() {
        let base = ServerWorld::new(LOOPBACK_SEED)
            .to_save_json_pretty()
            .expect("json");
        let stores = [
            (
                "players",
                codes::INVALID_PLAYERS,
                serde_json::to_value(PlayerRegistry::new(LOOPBACK_SEED)).expect("players"),
            ),
            (
                "settlements",
                codes::INVALID_SETTLEMENTS,
                serde_json::to_value(SettlementStore::new(LOOPBACK_SEED)).expect("settlements"),
            ),
        ];
        for (field, code, mut store) in stores {
            // An empty registry/store with next_id 0 breaks the id invariant.
            store["next_id"] = 0.into();
            let mut value: serde_json::Value = serde_json::from_str(&base).expect("value");
            value[field] = store;
            let error = ServerWorld::from_save_json(&save_json(&value)).expect_err(field);
            assert_eq!(error.code(), code, "{field}");
        }
    }

    #[test]
    fn unknown_top_level_fields_are_ignored_and_not_resaved() {
        let world = world_with_all_optional_stores();
        let json = world.to_save_json_pretty().expect("json");
        let mut value: serde_json::Value = serde_json::from_str(&json).expect("value");
        value["future_layer"] = serde_json::json!({ "format_version": 99, "records": [1, 2, 3] });
        value["future_scalar"] = 7.into();

        let loaded = ServerWorld::from_save_json(&save_json(&value)).expect("forward compatible");
        assert_eq!(loaded.to_save(), world.to_save());
        assert_eq!(loaded.checksum(), world.checksum());

        let resaved = loaded.to_save_json_pretty().expect("re-save");
        assert_eq!(resaved, json, "unknown fields must not survive a re-save");
        let resaved_value: serde_json::Value = serde_json::from_str(&resaved).expect("value");
        assert!(resaved_value.get("future_layer").is_none());
        assert!(resaved_value.get("future_scalar").is_none());
    }

    #[test]
    fn empty_world_has_no_optional_keys_and_a_stable_checksum() {
        let json = ServerWorld::new(LOOPBACK_SEED)
            .to_save_json_pretty()
            .expect("json");
        let value: serde_json::Value = serde_json::from_str(&json).expect("value");
        for field in OPTIONAL_STORES {
            assert!(value.get(field).is_none(), "{field} must be omitted");
        }

        let first = ServerWorld::from_save_json(&json).expect("first load");
        let resaved = first.to_save_json_pretty().expect("re-save");
        let second = ServerWorld::from_save_json(&resaved).expect("second load");

        assert_eq!(resaved, json);
        assert_eq!(first.checksum(), second.checksum());
        assert_eq!(first.to_save(), second.to_save());
    }

    #[test]
    fn sha256_hex_matches_the_standard_vector() {
        assert_eq!(
            sha256_hex(b""),
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        );
        assert_eq!(
            sha256_hex(b"abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
    }

    /// Build a five-generation save history and keep three backups.
    fn rotated_chain(label: &str) -> (TempDir, PathBuf) {
        let dir = TempDir::new();
        let path = dir.join(label);
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        for day in 0..5 {
            if day > 0 {
                world.advance_day(DAY_SECONDS);
            }
            save_generation(&mut world, &path, 3);
        }
        (dir, path)
    }

    #[test]
    fn save_chain_is_newest_first_and_ignores_outside_files() {
        let (_dir, path) = rotated_chain("world.json");
        fs::write(path.with_file_name("world.json.bak.notes"), b"not a save").expect("stray");
        fs::write(path.with_file_name("world.json.bak.11"), b"outside window").expect("outside");

        let chain = save_chain(&path);
        let roles: Vec<&str> = chain.iter().map(|(role, _)| role.as_str()).collect();
        assert_eq!(roles, ["primary", "backup", "backup.1", "backup.2"]);
        assert_eq!(chain[0].1, path);
        assert_eq!(chain[1].1, backup_path(&path));
        assert_eq!(chain[2].1, numbered_backup_path(&path, 1));
        assert_eq!(chain[3].1, numbered_backup_path(&path, 2));
    }

    #[test]
    fn verify_chain_reports_ok_and_degrades_to_a_backup() {
        let (_dir, path) = rotated_chain("world.json");
        let primary_bytes = fs::read(&path).expect("primary");

        let report = verify_save_chain(&path);
        assert_eq!(report.status, SaveChainStatus::Ok);
        assert_eq!(report.status.as_str(), "ok");
        assert_eq!(report.status.exit_code(), 0);
        assert_eq!(report.files, 4);
        assert_eq!(report.primary, "ok");
        assert_eq!(report.newest, "world.json");
        assert_eq!(report.checksum, sha256_hex(&primary_bytes));
        assert!(report.chain.iter().all(|entry| entry.verify == "ok"));
        assert_eq!(fs::read(&path).expect("primary after"), primary_bytes);

        // Corrupt the primary: the newest verified file becomes `.bak`.
        fs::write(&path, b"{not json").expect("corrupt primary");
        let backup_bytes = fs::read(backup_path(&path)).expect("backup");
        let report = verify_save_chain(&path);
        assert_eq!(report.status, SaveChainStatus::Degraded);
        assert_eq!(report.status.exit_code(), 1);
        assert_eq!(report.files, 4);
        assert_eq!(report.primary, "error");
        assert_eq!(report.newest, "world.json.bak");
        assert_eq!(report.checksum, sha256_hex(&backup_bytes));
        assert_eq!(
            report.chain[0].verify,
            codes::INVALID_JSON,
            "{:?}",
            report.chain[0].error
        );
        assert_eq!(report.chain[1].verify, "ok");
    }

    #[test]
    fn verify_chain_fails_when_nothing_verifies() {
        let (_dir, path) = rotated_chain("world.json");
        for candidate in save_chain(&path) {
            fs::write(candidate.1, b"corrupt").expect("corrupt");
        }

        let report = verify_save_chain(&path);
        assert_eq!(report.status, SaveChainStatus::Failed);
        assert_eq!(report.status.exit_code(), 2);
        assert_eq!(report.files, 4);
        assert_eq!(report.primary, "error");
        assert_eq!(report.newest, "-");
        assert_eq!(report.checksum, "-");
        assert!(report.chain.iter().all(|entry| entry.verify != "ok"));
    }

    #[test]
    fn missing_primary_is_degraded_and_an_empty_chain_fails() {
        let (_dir, path) = rotated_chain("world.json");
        fs::remove_file(&path).expect("remove primary");

        let report = verify_save_chain(&path);
        assert_eq!(report.status, SaveChainStatus::Degraded);
        assert_eq!(report.files, 3);
        assert_eq!(report.primary, "error");
        assert_eq!(report.newest, "world.json.bak");
        assert_eq!(report.chain[0].role, "backup");

        let (_empty_dir, empty_path) = rotated_chain("empty.json");
        for candidate in save_chain(&empty_path) {
            fs::remove_file(candidate.1).expect("remove");
        }
        let report = verify_save_chain(&empty_path);
        assert_eq!(report.status, SaveChainStatus::Failed);
        assert_eq!(report.files, 0);
        assert_eq!(report.newest, "-");
        assert!(report.chain.is_empty());
    }

    #[test]
    fn chain_json_has_the_marker_fields_and_per_file_array() {
        let (_dir, path) = rotated_chain("world.json");
        fs::write(&path, b"corrupt").expect("corrupt");
        let report = verify_save_chain(&path);

        let value: serde_json::Value =
            serde_json::from_str(&report.to_json().expect("json")).expect("value");
        assert_eq!(value["status"], "degraded");
        assert_eq!(value["files"], 4);
        assert_eq!(value["verified"], 3);
        assert_eq!(value["unverified"], 1);
        assert_eq!(value["primary"], "error");
        assert_eq!(value["newest"], "world.json.bak");
        assert_eq!(value["checksum"], report.checksum);
        let json = report.to_json().expect("json");
        assert_eq!(json, report.to_json().expect("stable json"));
        assert!(
            json.starts_with(&format!(
                r#"{{"status":"degraded","files":4,"verified":3,"unverified":1,"primary":"error","newest":"world.json.bak","checksum":"{}","chain":["#,
                report.checksum
            )),
            "stable key order: {json}"
        );

        let chain = value["chain"].as_array().expect("chain array");
        assert_eq!(chain.len(), 4);
        assert_eq!(chain[0]["generation"], 0);
        assert_eq!(chain[0]["role"], "primary");
        assert_eq!(chain[0]["verify"], codes::INVALID_JSON);
        assert!(chain[0]["error"].is_string());
        assert_eq!(chain[1]["generation"], 1);
        assert_eq!(chain[1]["role"], "backup");
        assert_eq!(chain[1]["verify"], "ok");
        assert!(chain[1].get("error").is_none());
        for entry in chain {
            assert!(entry["path"].is_string());
            assert!(entry["bytes"].is_u64());
            assert!(entry["sha256"].is_string());
        }
        assert_eq!(report.marker(), format!(
            "SERVER_VERIFY_ALL status=degraded files=4 primary=error newest=world.json.bak checksum={}",
            report.checksum
        ));
    }

    #[test]
    fn chain_json_bounds_failure_detail_without_splitting_chars() {
        assert_eq!(bounded_error_message("short"), "short");
        let exact = "é".repeat(MAX_CHAIN_ERROR_CHARS);
        assert_eq!(bounded_error_message(&exact), exact);
        let long = "a".repeat(MAX_CHAIN_ERROR_CHARS + 50);
        let bounded = bounded_error_message(&long);
        assert_eq!(bounded.chars().count(), MAX_CHAIN_ERROR_CHARS);
        assert!(bounded.ends_with("..."));
        let wide = "é".repeat(MAX_CHAIN_ERROR_CHARS + 1);
        let bounded = bounded_error_message(&wide);
        assert_eq!(bounded.chars().count(), MAX_CHAIN_ERROR_CHARS);
        assert!(bounded.ends_with("..."));
    }

    #[test]
    fn verify_chain_caps_oversized_primary_and_degrades_to_backup() {
        let (_dir, path) = rotated_chain("world.json");
        let file = fs::OpenOptions::new()
            .write(true)
            .truncate(true)
            .open(&path)
            .expect("open primary");
        file.set_len(MAX_SAVE_BYTES + 1).expect("sparse oversized");
        drop(file);

        let report = verify_save_chain(&path);
        assert_eq!(report.status, SaveChainStatus::Degraded);
        assert_eq!(report.files, 4);
        assert_eq!(report.verified, 3);
        assert_eq!(report.unverified, 1);
        assert_eq!(report.primary, "error");
        assert_eq!(report.chain[0].bytes, MAX_SAVE_BYTES + 1);
        assert_eq!(report.chain[0].sha256, "-");
        assert_eq!(report.chain[0].verify, codes::INVALID_JSON);
        assert!(report.chain[0]
            .error
            .as_deref()
            .expect("error detail")
            .contains("exceeds"));
        assert_eq!(report.chain[1].verify, "ok");
    }
}
