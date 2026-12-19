//! Offline world-save inspection and migration.
//!
//! `townsmith-content save inspect` reads the outer document as raw JSON so it
//! can still describe a save this build refuses to load (a future outer
//! version, or an older build's shape). `save migrate` goes through
//! [`ServerWorld::from_save_json`] and [`ServerWorld::to_save_json_pretty`],
//! which is the same loader/writer pair the dedicated server uses: a migration
//! is therefore exactly the load normalization the server already applies, not
//! a second implementation of it.
//!
//! A migration never rewrites its input. The output path must be new
//! (`create_new`) and must not resolve to the input file, so a failed or
//! interrupted run can only leave a partial *new* file, and the source save is
//! untouched.
//!
//! Stable codes reuse [`townsmith_server::save::codes`] for every loader
//! failure. The two filesystem preconditions that the server never sees have
//! their own codes:
//!
//! | Code | Meaning |
//! |---|---|
//! | `save.same_path` | the output path resolves to the input file |
//! | `save.exists` | the output path already exists |
//!
//! Inspect output is descriptive: `blocked` carries the first refusal code
//! (`save.unsupported_version` for an outer version newer than this build), and
//! `migration_needed` is true only when the current writer would change the
//! document's bytes.
//!
//! `save inspect --content-dir DIR` additionally validates the save's recorded
//! live content identity against one on-disk pack directory (a `mod.json` /
//! `*.mod.json` directory) or a directory containing pack directories (the
//! `--content-packs` layout). It reuses the same manifest, document merge, and
//! `RuntimeContent` checksum path as the server. The check reports `ok`,
//! `missing`, or `mismatch`; `missing`/`mismatch` exit 1 after printing the
//! report. Inspect never writes the save.
//!
//! `save diff` compares two existing saves read-only, reusing the same raw
//! inspection and structural JSON diff helpers. Both inputs are bounded by the
//! server read cap (`save.too_large` beyond it); neither file is modified or
//! created, and the reported change list is capped at [`MAX_DIFF_ENTRIES`].

use std::fs::{self, OpenOptions};
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};

use core_city::content_docs::ContentDocuments;
use core_city::content_loader::{discover_packs, ContentPack, LoadError};
use core_city::content_merge::merge_content_documents;
use core_city::runtime_content::RuntimeContent;
use serde_json::Value;
use townsmith_server::save::{
    codes, ContentIdentity, MAX_SAVE_BYTES, SERVER_SAVE_CONTENT_FORMAT_VERSION,
    SERVER_SAVE_FORMAT_VERSION,
};
use townsmith_server::world::ServerWorld;

/// The output path is the input file.
pub const SAME_PATH: &str = "save.same_path";
/// The output path already exists; this tool never overwrites a save.
pub const EXISTS: &str = "save.exists";

/// Outer versions this build reads and writes.
const SUPPORTED_VERSIONS: [u64; 2] = [
    SERVER_SAVE_FORMAT_VERSION as u64,
    SERVER_SAVE_CONTENT_FORMAT_VERSION as u64,
];

/// Count key for each known object store, in the order inspect prints them.
const STORES: [(&str, &str); 7] = [
    ("economy", "loans"),
    ("roads", "roads"),
    ("placements", "placements"),
    ("construction", "sites"),
    ("players", "players"),
    ("settlements", "settlements"),
    ("activation", "packages"),
];

/// A CLI-level save failure with a stable machine-readable [`Self::code`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SaveCliError {
    /// Stable code, either a [`codes`] constant or [`SAME_PATH`]/[`EXISTS`].
    pub code: &'static str,
    /// Human-readable detail; never contains file contents.
    pub message: String,
}

impl SaveCliError {
    fn new(code: &'static str, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }

    fn io(path: &Path, error: &io::Error) -> Self {
        Self::new(codes::IO, format!("{}: {error}", path.display()))
    }
}

/// Saved live-content identity, as raw strings.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct ContentSummary {
    /// Namespaced pack id, when the field is a string.
    pub pack_id: Option<String>,
    /// Recorded pack version, when the field is a string.
    pub pack_version: Option<String>,
    /// `blake3:<64 hex>` documents checksum, when the field is a string.
    pub documents_checksum: Option<String>,
}

impl ContentSummary {
    fn from_value(value: &Value) -> Self {
        Self {
            pack_id: value
                .get("pack_id")
                .and_then(Value::as_str)
                .map(str::to_string),
            pack_version: value
                .get("pack_version")
                .and_then(Value::as_str)
                .map(str::to_string),
            documents_checksum: value
                .get("documents_checksum")
                .and_then(Value::as_str)
                .map(str::to_string),
        }
    }
}

/// Result of validating a save's live content identity against `--content-dir`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ContentCheckStatus {
    /// The saved and on-disk live content identities agree (or both are base-only).
    Ok,
    /// A required directory, manifest, or pack is absent.
    Missing,
    /// The directory, manifest, pack id, version, checksum, or saved identity differs or is invalid.
    Mismatch,
}

impl ContentCheckStatus {
    /// Stable lowercase status used by CLI text and JSON output.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Ok => "ok",
            Self::Missing => "missing",
            Self::Mismatch => "mismatch",
        }
    }
}

/// One validation of a save's saved content identity against an on-disk directory.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ContentCheck {
    /// Overall outcome.
    pub status: ContentCheckStatus,
    /// Stable semantic reason, for example `matched`, `pack_missing`, or `checksum_mismatch`.
    pub reason: &'static str,
    /// Existing stable code for the underlying loader/document/save failure, when one applies.
    pub code: Option<&'static str>,
    /// Directory supplied with `--content-dir`.
    pub content_dir: PathBuf,
    /// Saved v3 identity, when it parsed and validated.
    pub saved: Option<ContentIdentity>,
    /// Identity resolved from the selected on-disk pack, when it could be computed.
    pub resolved: Option<ContentIdentity>,
    /// Human-readable single-line diagnostic, when useful.
    pub detail: Option<String>,
}

impl ContentCheck {
    /// Whether validation passed.
    #[must_use]
    pub fn is_ok(&self) -> bool {
        self.status == ContentCheckStatus::Ok
    }

    fn new(status: ContentCheckStatus, reason: &'static str, content_dir: &Path) -> Self {
        Self {
            status,
            reason,
            code: None,
            content_dir: content_dir.to_path_buf(),
            saved: None,
            resolved: None,
            detail: None,
        }
    }

    fn with_code(mut self, code: &'static str) -> Self {
        self.code = Some(code);
        self
    }

    fn with_saved(mut self, saved: Option<&ContentIdentity>) -> Self {
        self.saved = saved.cloned();
        self
    }

    fn with_resolved(mut self, resolved: ContentIdentity) -> Self {
        self.resolved = Some(resolved);
        self
    }

    fn with_detail(mut self, detail: impl Into<String>) -> Self {
        self.detail = Some(single_line(&detail.into()));
        self
    }
}

/// Presence, version, and record count of one nested store.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StoreInspection {
    /// Top-level key, for example `placements` or `placement_edits`.
    pub name: &'static str,
    /// Whether the key is present in the document.
    pub present: bool,
    /// The store's own `format_version`, when it is an integer.
    pub format_version: Option<u64>,
    /// Records in the store, when the shape is known.
    pub count: Option<usize>,
}

/// A refusal that blocks migration.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Blocked {
    /// Stable refusal code.
    pub code: &'static str,
    /// Why the document cannot be migrated by this build.
    pub message: String,
}

/// What `save inspect` learned about one document.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SaveInspection {
    /// File inspected, when the input came from disk.
    pub path: Option<PathBuf>,
    /// Size of the input document in bytes.
    pub bytes: u64,
    /// Outer `format_version`, if it is a non-negative integer.
    pub format_version: Option<u64>,
    /// World seed.
    pub seed: Option<u64>,
    /// Authoritative command/tick counter.
    pub tick: Option<u64>,
    /// Static population count.
    pub population: Option<u64>,
    /// Static employed-citizen count.
    pub employed: Option<u64>,
    /// Static completed-building count.
    pub buildings: Option<u64>,
    /// Whether `advance_day` is frozen.
    pub paused: Option<bool>,
    /// Live content identity, when the document carries one.
    pub content: Option<ContentSummary>,
    /// Nested stores in a fixed order.
    pub stores: Vec<StoreInspection>,
    /// Whether the current writer would change the document's bytes.
    pub migration_needed: bool,
    /// First refusal, when this build cannot migrate the document.
    pub blocked: Option<Blocked>,
    /// World checksum of the loaded save, when it loads.
    pub checksum: Option<String>,
}

/// Outcome of one `save migrate` run.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MigrationReport {
    /// Source document, never written.
    pub input: PathBuf,
    /// New document written by the run.
    pub output: PathBuf,
    /// Outer version read from the source.
    pub before_version: u64,
    /// Outer version written to the output.
    pub after_version: u64,
    /// World checksum before normalization.
    pub before_checksum: String,
    /// World checksum after normalization.
    pub after_checksum: String,
    /// Source size in bytes.
    pub bytes_in: u64,
    /// Output size in bytes.
    pub bytes_out: u64,
    /// JSON paths that differ between source and output, in document order.
    pub changes: Vec<DiffEntry>,
}

impl MigrationReport {
    /// Whether the migration changed any value.
    #[must_use]
    pub fn changed(&self) -> bool {
        !self.changes.is_empty()
    }

    /// Distinct top-level keys that differ, in document order.
    #[must_use]
    pub fn top_level_keys(&self) -> Vec<String> {
        let mut keys: Vec<String> = Vec::new();
        for change in &self.changes {
            let key = top_level_key(&change.path);
            if !keys.contains(&key) {
                keys.push(key);
            }
        }
        keys
    }

    /// Checksums agree, so migration did not move gameplay state.
    #[must_use]
    pub fn checksum_preserved(&self) -> bool {
        self.before_checksum == self.after_checksum
    }
}

/// One structural difference between two JSON values.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DiffEntry {
    /// Dotted/indexed path, for example `economy.loans` or `placements[0].id`.
    pub path: String,
    /// What happened at that path.
    pub kind: DiffKind,
}

/// Kind of difference at one path.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DiffKind {
    /// Present only in the output.
    Added,
    /// Present only in the input.
    Removed,
    /// Present in both with different values.
    Changed,
}

impl DiffKind {
    /// Lowercase keyword used by the CLI output.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Added => "added",
            Self::Removed => "removed",
            Self::Changed => "changed",
        }
    }
}

/// Maximum structural differences carried by one save diff report.
///
/// Output is intentionally bounded: a large or highly divergent save still
/// prints a compact summary with the exact total count and a `truncated` flag.
pub const MAX_DIFF_ENTRIES: usize = 64;

/// Maximum characters kept for one reported diff path.
const MAX_DIFF_PATH_CHARS: usize = 256;

/// One structural difference collection bounded to a caller-supplied limit.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BoundedDiff {
    /// First `limit` differences in document order.
    pub entries: Vec<DiffEntry>,
    /// Total differences found, including those past the limit.
    pub total: usize,
}

/// Comparison of one top-level store section between two saves.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StoreDiff {
    /// Top-level key, for example `placements` or `placement_edits`.
    pub name: &'static str,
    /// Store inspection from save A.
    pub a: StoreInspection,
    /// Store inspection from save B.
    pub b: StoreInspection,
    /// Whether the section key exists on one side only.
    pub presence_changed: bool,
    /// Whether the store's own `format_version` differs.
    pub version_changed: bool,
    /// Whether the record count differs (including known vs unknown).
    pub count_changed: bool,
    /// Whether presence, version, count, or any raw value in the section differs.
    pub changed: bool,
}

/// Deterministic, bounded comparison of two save documents.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SaveDiffReport {
    /// First input path, never modified.
    pub input_a: PathBuf,
    /// Second input path, never modified.
    pub input_b: PathBuf,
    /// Inspection of save A.
    pub a: SaveInspection,
    /// Inspection of save B.
    pub b: SaveInspection,
    /// Outer `format_version` differs.
    pub format_version_changed: bool,
    /// Tick differs.
    pub tick_changed: bool,
    /// Static population differs.
    pub population_changed: bool,
    /// Recomputed world checksum differs (or is known on one side only).
    pub checksum_changed: bool,
    /// Live content identity differs (including base-only vs content-bound).
    pub content_changed: bool,
    /// One entry per known store, in inspect order.
    pub store_diffs: Vec<StoreDiff>,
    /// Number of stores with [`StoreDiff::changed`] set.
    pub stores_changed: usize,
    /// Whether any semantic difference was found.
    pub changed: bool,
    /// First [`MAX_DIFF_ENTRIES`] raw JSON differences, in document order.
    pub changes: Vec<DiffEntry>,
    /// Total raw JSON differences found, including truncated entries.
    pub total_changes: usize,
    /// Whether [`Self::changes`] omits entries present in [`Self::total_changes`].
    pub changes_truncated: bool,
}

/// Inspect a save document already read into memory.
///
/// Only unreadable struct fields are an error. A document this build refuses
/// to load still produces a report with [`SaveInspection::blocked`] set.
pub fn inspect_json(text: &str) -> Result<SaveInspection, SaveCliError> {
    parse_save(text).map(|(_, inspection)| inspection)
}

/// Parse one save document once, returning both the raw JSON tree (for a
/// structural diff) and the inspection summary.
fn parse_save(text: &str) -> Result<(Value, SaveInspection), SaveCliError> {
    let value: Value = serde_json::from_str(text)
        .map_err(|error| SaveCliError::new(codes::INVALID_JSON, error.to_string()))?;
    let object = value
        .as_object()
        .ok_or_else(|| SaveCliError::new(codes::INVALID_JSON, "top level is not an object"))?;

    let format_version = version_of(&value)?;
    let mut inspection = SaveInspection {
        path: None,
        bytes: text.len() as u64,
        format_version: Some(format_version),
        seed: object.get("seed").and_then(Value::as_u64),
        tick: object.get("tick").and_then(Value::as_u64),
        population: object.get("population").and_then(Value::as_u64),
        employed: object.get("employed").and_then(Value::as_u64),
        buildings: object.get("buildings").and_then(Value::as_u64),
        paused: object.get("paused").and_then(Value::as_bool),
        content: object.get("content").map(ContentSummary::from_value),
        stores: inspect_stores(object),
        migration_needed: false,
        blocked: None,
        checksum: None,
    };

    if !SUPPORTED_VERSIONS.contains(&format_version) {
        inspection.blocked = Some(Blocked {
            code: codes::UNSUPPORTED_VERSION,
            message: unsupported_message(format_version),
        });
        return Ok((value, inspection));
    }

    // The loader is the authority on whether this document is migratable. Its
    // failure (a malformed store, a seed mismatch, a content identity that
    // disagrees with the outer version) is reported, not raised: inspect must
    // describe a document it refuses.
    match ServerWorld::from_save_json(text) {
        Ok(world) => {
            inspection.checksum = Some(world.checksum());
            match world.to_save_json_pretty() {
                Ok(normalized) => inspection.migration_needed = normalized != text,
                Err(error) => {
                    inspection.blocked = Some(Blocked {
                        code: error.code(),
                        message: error.to_string(),
                    });
                }
            }
        }
        Err(error) => {
            inspection.blocked = Some(Blocked {
                code: error.code(),
                message: error.to_string(),
            });
        }
    }
    Ok((value, inspection))
}

/// Inspect a save file.
pub fn inspect_path(path: &Path) -> Result<SaveInspection, SaveCliError> {
    let bytes = fs::read(path).map_err(|error| SaveCliError::io(path, &error))?;
    let text = std::str::from_utf8(&bytes)
        .map_err(|error| SaveCliError::new(codes::INVALID_JSON, error.to_string()))?;
    let mut inspection = inspect_json(text)?;
    inspection.path = Some(path.to_path_buf());
    inspection.bytes = bytes.len() as u64;
    Ok(inspection)
}

/// Validate a save's recorded live content identity against an on-disk content directory.
///
/// The directory may be one pack directory (`mod.json` or exactly one
/// `*.mod.json` at its root) or a directory of pack directories in the
/// `--content-packs` layout. Discovery, manifest validation, document merging,
/// and the canonical `blake3` checksum all use the same core helpers as the
/// server; nothing is downloaded, executed, or written.
#[must_use]
pub fn check_content_dir(inspection: &SaveInspection, content_dir: &Path) -> ContentCheck {
    match saved_identity(inspection) {
        SavedIdentity::Invalid => ContentCheck::new(
            ContentCheckStatus::Mismatch,
            "invalid_saved_identity",
            content_dir,
        )
        .with_code(codes::INVALID_CONTENT_IDENTITY)
        .with_detail("saved content identity is missing, malformed, or not on outer v3"),
        SavedIdentity::BaseOnly => {
            let resolved = match resolve_content_dir(content_dir) {
                Ok(resolved) => resolved,
                Err(error) => return load_failure(&error, content_dir, None),
            };
            if resolved.packs.is_empty() {
                return ContentCheck::new(ContentCheckStatus::Ok, "base_only", content_dir);
            }
            let mut ids: Vec<&str> = resolved.packs.iter().map(|pack| pack.id.as_str()).collect();
            ids.sort_unstable();
            ContentCheck::new(
                ContentCheckStatus::Mismatch,
                "base_only_with_pack",
                content_dir,
            )
            .with_code(codes::CONTENT_MISMATCH)
            .with_detail(format!(
                "save is base-only but content directory provides {}",
                ids.join(",")
            ))
        }
        SavedIdentity::Identity(saved) => check_saved_identity(&saved, content_dir),
    }
}

fn check_saved_identity(saved: &ContentIdentity, content_dir: &Path) -> ContentCheck {
    let resolved_dir = match resolve_content_dir(content_dir) {
        Ok(resolved) => resolved,
        Err(error) => return load_failure(&error, content_dir, Some(saved)),
    };
    let selected = if resolved_dir.direct_single {
        match resolved_dir.packs.first() {
            Some(pack) => pack,
            None => {
                return ContentCheck::new(ContentCheckStatus::Missing, "pack_missing", content_dir)
                    .with_code(codes::CONTENT_MISSING)
                    .with_saved(Some(saved))
            }
        }
    } else {
        let matches: Vec<&ContentPack> = resolved_dir
            .packs
            .iter()
            .filter(|pack| pack.id == saved.pack_id)
            .collect();
        match matches.as_slice() {
            [pack] => *pack,
            [_, _, ..] => {
                return ContentCheck::new(
                    ContentCheckStatus::Mismatch,
                    "ambiguous_pack",
                    content_dir,
                )
                .with_code("content.duplicate_id")
                .with_saved(Some(saved))
                .with_detail(format!(
                    "multiple packs declare id `{}` in content directory",
                    saved.pack_id
                ))
            }
            [] => match resolved_dir.packs.as_slice() {
                [pack] => pack,
                [] => {
                    return ContentCheck::new(
                        ContentCheckStatus::Missing,
                        "pack_missing",
                        content_dir,
                    )
                    .with_code(codes::CONTENT_MISSING)
                    .with_saved(Some(saved))
                    .with_detail(format!("content directory has no pack `{}`", saved.pack_id))
                }
                packs => {
                    let mut ids: Vec<&str> = packs.iter().map(|pack| pack.id.as_str()).collect();
                    ids.sort_unstable();
                    return ContentCheck::new(
                        ContentCheckStatus::Missing,
                        "pack_missing",
                        content_dir,
                    )
                    .with_code(codes::CONTENT_MISSING)
                    .with_saved(Some(saved))
                    .with_detail(format!(
                        "content directory has no pack `{}`; found {}",
                        saved.pack_id,
                        ids.join(",")
                    ));
                }
            },
        }
    };

    let resolved = match resolve_pack_identity(selected) {
        Ok(identity) => identity,
        Err(error) => {
            return ContentCheck::new(ContentCheckStatus::Mismatch, "invalid_content", content_dir)
                .with_code(error.code)
                .with_saved(Some(saved))
                .with_detail(error.detail)
        }
    };

    if resolved.pack_id != saved.pack_id {
        return ContentCheck::new(ContentCheckStatus::Mismatch, "id_mismatch", content_dir)
            .with_code(codes::CONTENT_MISMATCH)
            .with_saved(Some(saved))
            .with_resolved(resolved)
            .with_detail(format!(
                "save requires pack `{}` but content directory resolves `{}`",
                saved.pack_id, selected.id
            ));
    }
    if resolved.pack_version != saved.pack_version {
        return ContentCheck::new(
            ContentCheckStatus::Mismatch,
            "version_mismatch",
            content_dir,
        )
        .with_code(codes::CONTENT_MISMATCH)
        .with_saved(Some(saved))
        .with_resolved(resolved)
        .with_detail(format!(
            "save requires version {} but content directory has version {}",
            saved.pack_version, selected.version
        ));
    }
    if resolved.documents_checksum != saved.documents_checksum {
        let found_checksum = resolved.documents_checksum.clone();
        ContentCheck::new(
            ContentCheckStatus::Mismatch,
            "checksum_mismatch",
            content_dir,
        )
        .with_code(codes::CONTENT_MISMATCH)
        .with_saved(Some(saved))
        .with_resolved(resolved)
        .with_detail(format!(
            "save requires {} but content directory resolves {found_checksum}",
            saved.documents_checksum
        ))
    } else {
        ContentCheck::new(ContentCheckStatus::Ok, "matched", content_dir)
            .with_saved(Some(saved))
            .with_resolved(resolved)
    }
}

enum SavedIdentity {
    BaseOnly,
    Identity(ContentIdentity),
    Invalid,
}

fn saved_identity(inspection: &SaveInspection) -> SavedIdentity {
    let Some(summary) = &inspection.content else {
        return if inspection.format_version == Some(3) {
            SavedIdentity::Invalid
        } else {
            SavedIdentity::BaseOnly
        };
    };
    if inspection.format_version != Some(3) {
        return SavedIdentity::Invalid;
    }
    let (Some(pack_id), Some(pack_version), Some(documents_checksum)) = (
        summary.pack_id.clone(),
        summary.pack_version.clone(),
        summary.documents_checksum.clone(),
    ) else {
        return SavedIdentity::Invalid;
    };
    let identity = ContentIdentity {
        pack_id,
        pack_version,
        documents_checksum,
    };
    if identity.validate().is_err() {
        return SavedIdentity::Invalid;
    }
    SavedIdentity::Identity(identity)
}

struct DirResolution {
    packs: Vec<ContentPack>,
    direct_single: bool,
}

fn resolve_content_dir(dir: &Path) -> Result<DirResolution, LoadError> {
    let metadata = fs::metadata(dir).map_err(|source| {
        if source.kind() == io::ErrorKind::NotFound {
            LoadError::DirectoryMissing {
                path: dir.to_path_buf(),
            }
        } else {
            LoadError::Io {
                path: dir.to_path_buf(),
                source,
            }
        }
    })?;
    if !metadata.is_dir() {
        return Err(LoadError::NotADirectory {
            path: dir.to_path_buf(),
        });
    }
    match fs::metadata(dir.join("mod.json")) {
        Ok(_) => {
            return ContentPack::from_dir(dir).map(|pack| DirResolution {
                packs: vec![pack],
                direct_single: true,
            });
        }
        Err(error) if error.kind() == io::ErrorKind::NotFound => {}
        Err(source) => {
            return Err(LoadError::Io {
                path: dir.join("mod.json"),
                source,
            });
        }
    }
    if has_pack_child_dir(dir)? {
        return discover_packs(dir).map(|packs| DirResolution {
            packs,
            direct_single: false,
        });
    }
    match ContentPack::from_dir(dir) {
        Ok(pack) => Ok(DirResolution {
            packs: vec![pack],
            direct_single: true,
        }),
        Err(LoadError::ManifestMissing { .. }) => discover_packs(dir).map(|packs| DirResolution {
            packs,
            direct_single: false,
        }),
        Err(error) => Err(error),
    }
}

fn has_pack_child_dir(dir: &Path) -> Result<bool, LoadError> {
    let entries = fs::read_dir(dir).map_err(|source| LoadError::Io {
        path: dir.to_path_buf(),
        source,
    })?;
    let mut children = Vec::new();
    for entry in entries {
        let entry = entry.map_err(|source| LoadError::Io {
            path: dir.to_path_buf(),
            source,
        })?;
        let path = entry.path();
        let metadata = fs::metadata(&path).map_err(|source| LoadError::Io {
            path: path.clone(),
            source,
        })?;
        if metadata.is_dir() {
            children.push(path);
        }
    }
    children.sort();
    for child in children {
        if dir_has_manifest(&child).map_err(|source| LoadError::Io {
            path: child.clone(),
            source,
        })? {
            return Ok(true);
        }
    }
    Ok(false)
}

fn dir_has_manifest(dir: &Path) -> io::Result<bool> {
    match fs::metadata(dir.join("mod.json")) {
        Ok(metadata) => return Ok(metadata.is_file()),
        Err(error) if error.kind() == io::ErrorKind::NotFound => {}
        Err(error) => return Err(error),
    }
    let entries = fs::read_dir(dir)?;
    for entry in entries {
        let entry = entry?;
        let path = entry.path();
        let is_named = path
            .file_name()
            .and_then(|name| name.to_str())
            .is_some_and(|name| name.ends_with(".mod.json"));
        if is_named && path.is_file() {
            return Ok(true);
        }
    }
    Ok(false)
}

fn load_failure(
    error: &LoadError,
    content_dir: &Path,
    saved: Option<&ContentIdentity>,
) -> ContentCheck {
    let status = match error {
        LoadError::DirectoryMissing { .. } | LoadError::ManifestMissing { .. } => {
            ContentCheckStatus::Missing
        }
        _ => ContentCheckStatus::Mismatch,
    };
    let reason = match error {
        LoadError::Io { .. } => "content_unreadable",
        LoadError::DirectoryMissing { .. } => "content_dir_missing",
        LoadError::NotADirectory { .. } => "content_dir_not_directory",
        LoadError::ManifestMissing { .. } => "manifest_missing",
        LoadError::AmbiguousManifest { .. } => "ambiguous_manifest",
        LoadError::NotAFile { .. } => "manifest_not_file",
        LoadError::NotUtf8 { .. } => "manifest_not_utf8",
        LoadError::FileTooLarge { .. } => "manifest_too_large",
        LoadError::InvalidManifest { .. } => "invalid_manifest",
        LoadError::DuplicateId { .. } | LoadError::DuplicateNamespace { .. } => "ambiguous_pack",
        LoadError::DependencyMissing { .. }
        | LoadError::DependencyVersion { .. }
        | LoadError::DependencyCycle { .. } => "invalid_manifest",
    };
    ContentCheck::new(status, reason, content_dir)
        .with_code(error.code())
        .with_saved(saved)
        .with_detail(error.to_string())
}

struct PackIdentityError {
    code: &'static str,
    detail: String,
}

fn resolve_pack_identity(pack: &ContentPack) -> Result<ContentIdentity, PackIdentityError> {
    let documents =
        merge_content_documents(std::slice::from_ref(pack)).map_err(|error| PackIdentityError {
            code: error.code(),
            detail: error.to_string(),
        })?;
    let base = ContentDocuments::empty();
    let runtime =
        RuntimeContent::build(&base, Some(&documents.content_documents())).map_err(|error| {
            PackIdentityError {
                code: error.code(),
                detail: error.to_string(),
            }
        })?;
    Ok(ContentIdentity {
        pack_id: pack.id.clone(),
        pack_version: pack.version.clone(),
        documents_checksum: runtime.documents_checksum(),
    })
}

fn single_line(detail: &str) -> String {
    detail.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Migrate `input` to a new `output` file and report what changed.
///
/// Refuses an output that resolves to the input, an output that already
/// exists, and any outer version outside [`SUPPORTED_VERSIONS`]. The file is
/// created exclusively, so a concurrent writer cannot be overwritten.
pub fn migrate_paths(input: &Path, output: &Path) -> Result<MigrationReport, SaveCliError> {
    let text = fs::read(input).map_err(|error| SaveCliError::io(input, &error))?;
    let text = String::from_utf8(text)
        .map_err(|error| SaveCliError::new(codes::INVALID_JSON, error.to_string()))?;
    let value: Value = serde_json::from_str(&text)
        .map_err(|error| SaveCliError::new(codes::INVALID_JSON, error.to_string()))?;
    let before_version = version_of(&value)?;
    if !SUPPORTED_VERSIONS.contains(&before_version) {
        return Err(SaveCliError::new(
            codes::UNSUPPORTED_VERSION,
            unsupported_message(before_version),
        ));
    }

    ensure_new_output(input, output)?;

    let world = ServerWorld::from_save_json(&text)
        .map_err(|error| SaveCliError::new(error.code(), error.to_string()))?;
    let before_checksum = world.checksum();
    let normalized = world
        .to_save_json_pretty()
        .map_err(|error| SaveCliError::new(error.code(), error.to_string()))?;
    let after_value: Value = serde_json::from_str(&normalized)
        .map_err(|error| SaveCliError::new(codes::INVALID_JSON, error.to_string()))?;
    let after_version = version_of(&after_value)?;

    let bytes = write_new(output, normalized.as_bytes())?;
    Ok(MigrationReport {
        input: input.to_path_buf(),
        output: output.to_path_buf(),
        before_version,
        after_version,
        before_checksum,
        after_checksum: world.checksum(),
        bytes_in: text.len() as u64,
        bytes_out: bytes,
        changes: diff_paths(&value, &after_value),
    })
}

fn inspect_stores(object: &serde_json::Map<String, Value>) -> Vec<StoreInspection> {
    let mut stores: Vec<StoreInspection> = STORES
        .iter()
        .map(|(name, count_key)| {
            let store = object.get(*name);
            StoreInspection {
                name,
                present: store.is_some(),
                format_version: store
                    .and_then(|store| store.get("format_version"))
                    .and_then(Value::as_u64),
                count: store.and_then(|store| {
                    store.get(*count_key).and_then(|records| match records {
                        Value::Array(records) => Some(records.len()),
                        Value::Object(records) => Some(records.len()),
                        _ => None,
                    })
                }),
            }
        })
        .collect();

    // The placement edit log is a top-level array whose records carry their own
    // `version`; it has no enclosing store object.
    let edits = object.get("placement_edits");
    let edit_records = edits.and_then(Value::as_array);
    stores.push(StoreInspection {
        name: "placement_edits",
        present: edits.is_some(),
        format_version: edit_records.and_then(|records| {
            let mut versions = records
                .iter()
                .filter_map(|record| record.get("version").and_then(Value::as_u64));
            let first = versions.next()?;
            versions.all(|version| version == first).then_some(first)
        }),
        count: edit_records.map(Vec::len),
    });
    stores
}

fn version_of(value: &Value) -> Result<u64, SaveCliError> {
    value
        .get("format_version")
        .and_then(Value::as_u64)
        .ok_or_else(|| {
            SaveCliError::new(
                codes::INVALID_JSON,
                "format_version must be a non-negative integer",
            )
        })
}

fn unsupported_message(version: u64) -> String {
    let mut message = format!(
        "unsupported server save format_version {version}; this tool migrates {} and {}",
        SUPPORTED_VERSIONS[0], SUPPORTED_VERSIONS[1]
    );
    if version == 2 {
        message.push_str("; outer v2 is the bridge content envelope and is not a server save");
    } else if version > SUPPORTED_VERSIONS[1] {
        message.push_str("; this save was written by a newer build and is never downgraded");
    }
    message
}

fn ensure_new_output(input: &Path, output: &Path) -> Result<(), SaveCliError> {
    if same_file(input, output) {
        return Err(SaveCliError::new(
            SAME_PATH,
            format!(
                "output {} resolves to the input save; migration never rewrites in place",
                output.display()
            ),
        ));
    }
    match fs::symlink_metadata(output) {
        Ok(_) => Err(SaveCliError::new(
            EXISTS,
            format!(
                "output {} already exists; choose a new path",
                output.display()
            ),
        )),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(()),
        Err(error) => Err(SaveCliError::io(output, &error)),
    }
}

fn same_file(input: &Path, output: &Path) -> bool {
    let Some(input) = input.canonicalize().ok() else {
        return false;
    };
    let output = match output.canonicalize() {
        Ok(path) => path,
        Err(_) => {
            let Some(parent) = output.parent() else {
                return false;
            };
            let Some(name) = output.file_name() else {
                return false;
            };
            match parent.canonicalize() {
                Ok(parent) => parent.join(name),
                Err(_) => return false,
            }
        }
    };
    input == output
}

fn write_new(path: &Path, bytes: &[u8]) -> Result<u64, SaveCliError> {
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(path)
        .map_err(|error| {
            let code = if error.kind() == io::ErrorKind::AlreadyExists {
                EXISTS
            } else {
                codes::IO
            };
            SaveCliError::new(code, format!("{}: {error}", path.display()))
        })?;
    if let Err(error) = file.write_all(bytes).and_then(|()| file.sync_all()) {
        drop(file);
        let _ = fs::remove_file(path);
        return Err(SaveCliError::io(path, &error));
    }
    Ok(bytes.len() as u64)
}

/// Structural difference between two JSON values, in document order.
#[must_use]
pub fn diff_paths(before: &Value, after: &Value) -> Vec<DiffEntry> {
    let mut entries = Vec::new();
    diff_into("", before, after, &mut entries);
    entries
}

fn diff_into(prefix: &str, before: &Value, after: &Value, entries: &mut Vec<DiffEntry>) {
    match (before, after) {
        (Value::Object(before), Value::Object(after)) => {
            for (key, before) in before {
                match after.get(key) {
                    Some(after) => diff_into(&child(prefix, key), before, after, entries),
                    None => entries.push(DiffEntry {
                        path: child(prefix, key),
                        kind: DiffKind::Removed,
                    }),
                }
            }
            for key in after.keys() {
                if !before.contains_key(key) {
                    entries.push(DiffEntry {
                        path: child(prefix, key),
                        kind: DiffKind::Added,
                    });
                }
            }
        }
        (Value::Array(before), Value::Array(after)) if before.len() == after.len() => {
            for (index, (before, after)) in before.iter().zip(after).enumerate() {
                diff_into(&format!("{prefix}[{index}]"), before, after, entries);
            }
        }
        (before, after) if before != after => entries.push(DiffEntry {
            path: prefix.to_string(),
            kind: DiffKind::Changed,
        }),
        _ => {}
    }
}

fn child(prefix: &str, key: &str) -> String {
    if prefix.is_empty() {
        key.to_string()
    } else {
        format!("{prefix}.{key}")
    }
}

fn top_level_key(path: &str) -> String {
    path.split(['.', '['])
        .next()
        .unwrap_or_default()
        .to_string()
}

/// Structural difference between two JSON values, bounded to `limit` entries.
///
/// Differences are reported in the same document order as [`diff_paths`];
/// `total` still counts every difference so a caller can say how much was
/// truncated. Path strings are capped at [`MAX_DIFF_PATH_CHARS`] characters so
/// a document with huge keys cannot inflate the report.
#[must_use]
pub fn diff_paths_bounded(before: &Value, after: &Value, limit: usize) -> BoundedDiff {
    let mut diff = BoundedDiff {
        entries: Vec::new(),
        total: 0,
    };
    diff_into_bounded("", before, after, limit, &mut diff);
    diff
}

fn diff_into_bounded(
    prefix: &str,
    before: &Value,
    after: &Value,
    limit: usize,
    diff: &mut BoundedDiff,
) {
    match (before, after) {
        (Value::Object(before), Value::Object(after)) => {
            for (key, before) in before {
                match after.get(key) {
                    Some(after) => {
                        diff_into_bounded(&child_limited(prefix, key), before, after, limit, diff);
                    }
                    None => {
                        push_bounded(&child_limited(prefix, key), DiffKind::Removed, limit, diff)
                    }
                }
            }
            for key in after.keys() {
                if !before.contains_key(key) {
                    push_bounded(&child_limited(prefix, key), DiffKind::Added, limit, diff);
                }
            }
        }
        (Value::Array(before), Value::Array(after)) if before.len() == after.len() => {
            for (index, (before, after)) in before.iter().zip(after).enumerate() {
                diff_into_bounded(
                    &array_child_limited(prefix, index),
                    before,
                    after,
                    limit,
                    diff,
                );
            }
        }
        (before, after) if before != after => {
            push_bounded(prefix, DiffKind::Changed, limit, diff);
        }
        _ => {}
    }
}

fn push_bounded(path: &str, kind: DiffKind, limit: usize, diff: &mut BoundedDiff) {
    diff.total = diff.total.saturating_add(1);
    if diff.entries.len() < limit {
        diff.entries.push(DiffEntry {
            path: truncate_path(path),
            kind,
        });
    }
}

fn truncate_path(path: &str) -> String {
    if path.chars().count() <= MAX_DIFF_PATH_CHARS {
        return path.to_string();
    }
    path.chars().take(MAX_DIFF_PATH_CHARS).collect()
}

fn append_limited(out: &mut String, text: &str) {
    let used = out.chars().count();
    let remaining = MAX_DIFF_PATH_CHARS.saturating_sub(used);
    if remaining == 0 {
        return;
    }
    out.extend(text.chars().take(remaining));
}

fn child_limited(prefix: &str, key: &str) -> String {
    let mut path = String::new();
    append_limited(&mut path, prefix);
    if !prefix.is_empty() {
        append_limited(&mut path, ".");
    }
    append_limited(&mut path, key);
    path
}

fn array_child_limited(prefix: &str, index: usize) -> String {
    let mut path = String::new();
    append_limited(&mut path, prefix);
    append_limited(&mut path, &format!("[{index}]"));
    path
}

fn read_bounded_save(path: &Path) -> Result<String, SaveCliError> {
    let file = fs::File::open(path).map_err(|error| SaveCliError::io(path, &error))?;
    let metadata = file
        .metadata()
        .map_err(|error| SaveCliError::io(path, &error))?;
    let too_large = || {
        SaveCliError::new(
            codes::TOO_LARGE,
            format!(
                "{}: save exceeds {} MiB",
                path.display(),
                MAX_SAVE_BYTES / (1024 * 1024)
            ),
        )
    };
    if metadata.len() > MAX_SAVE_BYTES {
        return Err(too_large());
    }
    let mut bytes = Vec::new();
    let mut limited = file.take(MAX_SAVE_BYTES.saturating_add(1));
    limited
        .read_to_end(&mut bytes)
        .map_err(|error| SaveCliError::io(path, &error))?;
    if bytes.len() as u64 > MAX_SAVE_BYTES {
        return Err(too_large());
    }
    String::from_utf8(bytes)
        .map_err(|error| SaveCliError::new(codes::INVALID_JSON, error.to_string()))
}

fn parse_save_path(path: &Path, text: &str) -> Result<(Value, SaveInspection), SaveCliError> {
    let (value, mut inspection) = parse_save(text)?;
    inspection.path = Some(path.to_path_buf());
    inspection.bytes = text.len() as u64;
    Ok((value, inspection))
}

/// Compare two existing save files read-only.
///
/// Both inputs are bounded by [`MAX_SAVE_BYTES`] and parsed once through the
/// same inspection helper as `save inspect`. Missing, unreadable, malformed,
/// and oversized inputs fail with their stable [`codes`] error. Neither file is
/// rewritten, and no output file is created.
pub fn diff_save_paths(a: &Path, b: &Path) -> Result<SaveDiffReport, SaveCliError> {
    let text_a = read_bounded_save(a)?;
    let (value_a, inspection_a) = parse_save_path(a, &text_a)?;
    let text_b = read_bounded_save(b)?;
    let (value_b, inspection_b) = parse_save_path(b, &text_b)?;

    let store_diffs: Vec<StoreDiff> = inspection_a
        .stores
        .iter()
        .filter_map(|a_store| {
            let b_store = inspection_b
                .stores
                .iter()
                .find(|store| store.name == a_store.name)?;
            let presence_changed = a_store.present != b_store.present;
            let version_changed = a_store.format_version != b_store.format_version;
            let count_changed = a_store.count != b_store.count;
            let value_changed = value_a.get(a_store.name) != value_b.get(b_store.name);
            Some(StoreDiff {
                name: a_store.name,
                a: a_store.clone(),
                b: b_store.clone(),
                presence_changed,
                version_changed,
                count_changed,
                changed: presence_changed || version_changed || count_changed || value_changed,
            })
        })
        .collect();
    let stores_changed = store_diffs.iter().filter(|store| store.changed).count();

    let format_version_changed = inspection_a.format_version != inspection_b.format_version;
    let tick_changed = inspection_a.tick != inspection_b.tick;
    let population_changed = inspection_a.population != inspection_b.population;
    let checksum_changed = inspection_a.checksum != inspection_b.checksum;
    let content_changed = inspection_a.content != inspection_b.content;
    let blocked_changed = inspection_a.blocked.as_ref().map(|blocked| blocked.code)
        != inspection_b.blocked.as_ref().map(|blocked| blocked.code);

    let bounded = diff_paths_bounded(&value_a, &value_b, MAX_DIFF_ENTRIES);
    let total_changes = bounded.total;
    let changes_truncated = total_changes > bounded.entries.len();
    let changed = format_version_changed
        || tick_changed
        || population_changed
        || checksum_changed
        || content_changed
        || blocked_changed
        || stores_changed > 0
        || total_changes > 0;

    Ok(SaveDiffReport {
        input_a: a.to_path_buf(),
        input_b: b.to_path_buf(),
        a: inspection_a,
        b: inspection_b,
        format_version_changed,
        tick_changed,
        population_changed,
        checksum_changed,
        content_changed,
        store_diffs,
        stores_changed,
        changed,
        changes: bounded.entries,
        total_changes,
        changes_truncated,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use std::sync::atomic::{AtomicU64, Ordering};

    const MIGRATION_FILE: &str = "migration_v1_min.json";
    const BASE_ONLY_FILE: &str = "v1_base_only.json";
    const OPTIONAL_STORES_FILE: &str = "v1_optional_stores.json";
    const V3_FILE: &str = "v3_content_pack.json";
    const FUTURE_FILE: &str = "negative_future_version.json";
    const MIGRATION_CHECKSUM: &str = "70a7cee6ef0af6ee";

    static NEXT_DIR: AtomicU64 = AtomicU64::new(0);

    struct TempDir(PathBuf);

    impl TempDir {
        fn new(label: &str) -> Self {
            let path = std::env::temp_dir().join(format!(
                "townsmith-content-save-{label}-{}-{}",
                std::process::id(),
                NEXT_DIR.fetch_add(1, Ordering::Relaxed)
            ));
            let _ = fs::remove_dir_all(&path);
            fs::create_dir_all(&path).expect("create temp dir");
            Self(path)
        }

        fn join(&self, name: &str) -> PathBuf {
            self.0.join(name)
        }

        fn write(&self, name: &str, contents: &str) -> PathBuf {
            let path = self.join(name);
            fs::write(&path, contents).expect("write temp fixture");
            path
        }
    }

    impl Drop for TempDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn fixture_dir() -> PathBuf {
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../benchmarks/saves")
    }

    fn fixture(name: &str) -> String {
        let path = fixture_dir().join(name);
        fs::read_to_string(&path).unwrap_or_else(|error| panic!("{name}: {error}"))
    }

    fn mutation_fixture() -> serde_json::Value {
        let mut value: Value =
            serde_json::from_str(&fixture(MIGRATION_FILE)).expect("fixture is JSON");
        value["economy"]
            .as_object_mut()
            .expect("economy object")
            .remove("loans")
            .expect("fixture has loans");
        value
    }

    fn read_json(path: &Path) -> Value {
        serde_json::from_slice(&fs::read(path).expect("read output")).expect("output is JSON")
    }

    #[test]
    fn inspect_reports_the_v1_migration_fixture() {
        let inspection = inspect_path(&fixture_dir().join(MIGRATION_FILE)).expect("inspect");
        assert_eq!(inspection.format_version, Some(1));
        assert_eq!(inspection.seed, Some(6_075_170_416_262_728_020));
        assert_eq!(inspection.tick, Some(0));
        assert_eq!(inspection.population, Some(3277));
        assert_eq!(inspection.employed, Some(1966));
        assert_eq!(inspection.buildings, Some(131));
        assert_eq!(inspection.paused, Some(false));
        assert!(inspection.content.is_none());
        assert!(inspection.blocked.is_none());
        assert!(inspection.path.is_some());
        assert_eq!(
            inspection.checksum.as_deref(),
            Some(MIGRATION_CHECKSUM),
            "checksum of the older-shape fixture"
        );
        assert!(
            !inspection.migration_needed,
            "today's writer re-saves this fixture byte-identically"
        );

        let store = |name: &str| {
            inspection
                .stores
                .iter()
                .find(|store| store.name == name)
                .unwrap_or_else(|| panic!("store {name} reported"))
        };
        assert!(store("economy").present);
        assert_eq!(store("economy").format_version, Some(1));
        assert_eq!(store("roads").format_version, Some(1));
        assert_eq!(store("roads").count, Some(0));
        assert_eq!(store("placements").format_version, Some(1));
        assert_eq!(store("placements").count, Some(1));
        assert_eq!(store("construction").format_version, Some(1));
        assert_eq!(store("construction").count, Some(1));
        assert_eq!(store("players").format_version, Some(1));
        assert_eq!(store("players").count, Some(2));
        assert!(!store("settlements").present);
        assert!(!store("activation").present);
        assert!(!store("placement_edits").present);
    }

    #[test]
    fn inspect_reports_a_v3_content_identity() {
        let inspection = inspect_path(&fixture_dir().join(V3_FILE)).expect("inspect v3 fixture");
        assert_eq!(inspection.format_version, Some(3));
        let content = inspection.content.expect("content identity");
        assert_eq!(content.pack_id.as_deref(), Some("example:copper_age"));
        assert_eq!(content.pack_version.as_deref(), Some("0.1.0"));
        assert_eq!(
            content.documents_checksum.as_deref(),
            Some("blake3:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")
        );
        assert!(inspection.blocked.is_none());
        assert!(!inspection.migration_needed);
    }

    #[test]
    fn inspect_reports_optional_store_versions_and_counts() {
        let inspection = inspect_path(&fixture_dir().join(OPTIONAL_STORES_FILE)).expect("inspect");
        let store = |name: &str| {
            inspection
                .stores
                .iter()
                .find(|store| store.name == name)
                .unwrap_or_else(|| panic!("store {name} reported"))
        };
        assert_eq!(store("settlements").format_version, Some(2));
        assert_eq!(store("settlements").count, Some(1));
        assert_eq!(store("players").count, Some(2));
    }

    #[test]
    fn inspect_marks_a_future_version_blocked() {
        let inspection = inspect_path(&fixture_dir().join(FUTURE_FILE)).expect("inspect");
        assert_eq!(inspection.format_version, Some(99));
        let blocked = inspection.blocked.expect("future version is blocked");
        assert_eq!(blocked.code, codes::UNSUPPORTED_VERSION);
        assert!(blocked.message.contains("99"), "{}", blocked.message);
        assert!(!inspection.migration_needed);
        assert!(
            inspection.checksum.is_none(),
            "a blocked save is not loaded"
        );
    }

    #[test]
    fn inspect_reports_a_malformed_document() {
        let dir = TempDir::new("malformed");
        let path = dir.write("broken.json", "{\"format_version\": 1,");
        let error = inspect_path(&path).expect_err("truncated JSON");
        assert_eq!(error.code, codes::INVALID_JSON);
    }

    #[test]
    fn migrate_current_v1_is_byte_identical() {
        let dir = TempDir::new("identical");
        let input = fixture_dir().join(MIGRATION_FILE);
        let output = dir.join("out.json");
        let report = migrate_paths(&input, &output).expect("migrate");

        assert_eq!(report.before_version, 1);
        assert_eq!(report.after_version, 1);
        assert_eq!(report.before_checksum, MIGRATION_CHECKSUM);
        assert!(report.checksum_preserved());
        assert!(report.changes.is_empty(), "{:?}", report.changes);
        assert!(!report.changed());
        assert_eq!(
            fs::read(&output).expect("output"),
            fixture(MIGRATION_FILE).as_bytes(),
            "the current writer normalizes to the same bytes"
        );
        assert_eq!(
            fs::read(&input).expect("input"),
            fixture(MIGRATION_FILE).as_bytes(),
            "the input is never rewritten"
        );
    }

    #[test]
    fn migrate_adds_only_the_missing_default() {
        let dir = TempDir::new("defaults");
        let input = dir.write(
            "old.json",
            &serde_json::to_string_pretty(&mutation_fixture()).expect("render"),
        );
        let output = dir.join("new.json");
        let report = migrate_paths(&input, &output).expect("migrate");

        assert_eq!(
            report.changes,
            vec![DiffEntry {
                path: "economy.loans".to_string(),
                kind: DiffKind::Added,
            }],
            "only the absent default is filled in"
        );
        assert_eq!(report.top_level_keys(), vec!["economy".to_string()]);
        assert!(
            report.checksum_preserved(),
            "defaulting an empty loan list is checksum-neutral"
        );
        assert_eq!(
            read_json(&output)["economy"]["loans"],
            json!([]),
            "the defaulted field is written back"
        );

        // Placement ids, hashes, and the pinned fixture payload survive.
        let before = mutation_fixture();
        let after = read_json(&output);
        assert_eq!(after["placements"], before["placements"]);
        assert_eq!(after["roads"], before["roads"]);
        assert_eq!(after["construction"], before["construction"]);
        assert_eq!(after["players"], before["players"]);
    }

    #[test]
    fn migrate_refuses_a_future_version() {
        let dir = TempDir::new("future");
        let output = dir.join("out.json");
        let error =
            migrate_paths(&fixture_dir().join(FUTURE_FILE), &output).expect_err("v99 is refused");
        assert_eq!(error.code, codes::UNSUPPORTED_VERSION);
        assert!(
            !output.exists(),
            "a refused migration writes no output file"
        );
    }

    #[test]
    fn migrate_refuses_in_place_and_existing_outputs() {
        let dir = TempDir::new("guards");
        let input = fixture_dir().join(MIGRATION_FILE);
        let original = fs::read(&input).expect("input bytes");

        let error = migrate_paths(&input, &input).expect_err("in place is refused");
        assert_eq!(error.code, SAME_PATH);
        assert_eq!(
            fs::read(&input).expect("input bytes after refusal"),
            original,
            "an in-place refusal leaves the save untouched"
        );

        let existing = dir.write("taken.json", "sentinel");
        let error = migrate_paths(&input, &existing).expect_err("existing output");
        assert_eq!(error.code, EXISTS);
        assert_eq!(
            fs::read_to_string(&existing).expect("existing output"),
            "sentinel",
            "an existing file is never overwritten"
        );
    }

    #[test]
    fn migrate_is_idempotent_and_deterministic() {
        let dir = TempDir::new("idempotent");
        let input = fixture_dir().join(OPTIONAL_STORES_FILE);
        let first = dir.join("first.json");
        let second = dir.join("second.json");
        let repeat = dir.join("repeat.json");

        let first_report = migrate_paths(&input, &first).expect("first migration");
        let second_report = migrate_paths(&first, &second).expect("second migration");
        migrate_paths(&input, &repeat).expect("repeat migration");

        assert!(first_report.checksum_preserved());
        assert!(second_report.changes.is_empty(), "second pass is a no-op");
        assert_eq!(second_report.before_version, second_report.after_version);
        assert_eq!(
            fs::read(&first).expect("first"),
            fs::read(&second).expect("second"),
            "a migrated save is a fixed point"
        );
        assert_eq!(
            fs::read(&first).expect("first"),
            fs::read(&repeat).expect("repeat"),
            "two runs over the same input are byte-identical"
        );

        let before: Value = serde_json::from_str(&fixture(OPTIONAL_STORES_FILE)).expect("fixture");
        let after: Value = serde_json::from_slice(&fs::read(&first).expect("first")).expect("json");
        assert_eq!(
            after["placements"]["placements"][0]["id"],
            before["placements"]["placements"][0]["id"]
        );
        assert_eq!(after["roads"], before["roads"]);
    }

    #[test]
    fn diff_paths_names_nested_additions_and_changes() {
        let before = json!({"a": {"b": 1, "c": [1, 2]}, "d": true});
        let after = json!({"a": {"b": 2, "c": [1, 3], "e": null}, "f": 0});
        assert_eq!(
            diff_paths(&before, &after),
            vec![
                DiffEntry {
                    path: "a.b".to_string(),
                    kind: DiffKind::Changed,
                },
                DiffEntry {
                    path: "a.c[1]".to_string(),
                    kind: DiffKind::Changed,
                },
                DiffEntry {
                    path: "a.e".to_string(),
                    kind: DiffKind::Added,
                },
                DiffEntry {
                    path: "d".to_string(),
                    kind: DiffKind::Removed,
                },
                DiffEntry {
                    path: "f".to_string(),
                    kind: DiffKind::Added,
                },
            ]
        );
        assert_eq!(top_level_key("a.c[1]"), "a");
        assert_eq!(top_level_key("f"), "f");
    }

    const COPPER_ID: &str = "copper:age";
    const COPPER_CHECKSUM: &str =
        "blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0";
    const EXAMPLE_ID: &str = "example:copper_age";
    const EXAMPLE_CHECKSUM: &str =
        "blake3:7a90cfe7637363e84d84981394e36e75aba0f12cd30637c0d86f1e5d6181602c";

    fn content_dir() -> PathBuf {
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../content/mods")
    }

    fn copper_pack_dir() -> PathBuf {
        content_dir().join("copper-age")
    }

    fn identity(pack_id: &str, pack_version: &str, checksum: &str) -> ContentIdentity {
        ContentIdentity {
            pack_id: pack_id.to_string(),
            pack_version: pack_version.to_string(),
            documents_checksum: checksum.to_string(),
        }
    }

    fn copper_identity() -> ContentIdentity {
        identity(COPPER_ID, "0.1.0", COPPER_CHECKSUM)
    }

    fn v3_inspection(identity: &ContentIdentity) -> SaveInspection {
        let mut value: Value = serde_json::from_str(&fixture(V3_FILE)).expect("v3 fixture");
        value["content"] = json!({
            "pack_id": identity.pack_id,
            "pack_version": identity.pack_version,
            "documents_checksum": identity.documents_checksum,
        });
        inspect_json(&serde_json::to_string(&value).expect("render v3")).expect("inspect v3")
    }

    fn base_only_inspection() -> SaveInspection {
        inspect_path(&fixture_dir().join("v1_base_only.json")).expect("inspect v1")
    }

    fn copy_tree(source: &Path, target: &Path) {
        fs::create_dir_all(target).expect("create target");
        let mut entries: Vec<_> = fs::read_dir(source)
            .expect("read source")
            .map(|entry| entry.expect("entry").path())
            .collect();
        entries.sort();
        for path in entries {
            let destination = target.join(path.file_name().expect("file name"));
            if path.is_dir() {
                copy_tree(&path, &destination);
            } else {
                fs::copy(&path, &destination).expect("copy file");
            }
        }
    }

    fn temp_pack(dir: &TempDir, name: &str) -> PathBuf {
        let target = dir.join(name);
        copy_tree(&copper_pack_dir(), &target);
        target
    }

    #[test]
    fn content_check_matches_a_resolved_pack_in_single_or_container_layout() {
        let inspection = v3_inspection(&copper_identity());

        for dir in [copper_pack_dir(), content_dir()] {
            let check = check_content_dir(&inspection, &dir);
            assert_eq!(check.status, ContentCheckStatus::Ok, "{check:?}");
            assert_eq!(check.reason, "matched");
            assert_eq!(check.code, None);
            assert_eq!(check.saved.as_ref(), Some(&copper_identity()));
            assert_eq!(check.resolved.as_ref(), Some(&copper_identity()));
            assert_eq!(check.content_dir, dir);
        }

        let example = v3_inspection(&identity(EXAMPLE_ID, "0.1.0", EXAMPLE_CHECKSUM));
        let check = check_content_dir(&example, &content_dir());
        assert_eq!(check.status, ContentCheckStatus::Ok, "{check:?}");
        assert_eq!(check.reason, "matched");
        assert_eq!(
            check.resolved,
            Some(identity(EXAMPLE_ID, "0.1.0", EXAMPLE_CHECKSUM))
        );
    }

    #[test]
    fn content_check_rejects_version_checksum_and_id_drift() {
        let pack = copper_pack_dir();

        let check = check_content_dir(
            &v3_inspection(&identity(COPPER_ID, "0.2.0", COPPER_CHECKSUM)),
            &pack,
        );
        assert_eq!(check.status, ContentCheckStatus::Mismatch);
        assert_eq!(check.reason, "version_mismatch");
        assert_eq!(check.code, Some(codes::CONTENT_MISMATCH));
        assert_eq!(check.resolved.as_ref(), Some(&copper_identity()));
        assert!(check.detail.expect("detail").contains("0.2.0"));

        let fake = format!("blake3:{}", "a".repeat(64));
        let check = check_content_dir(&v3_inspection(&identity(COPPER_ID, "0.1.0", &fake)), &pack);
        assert_eq!(check.status, ContentCheckStatus::Mismatch);
        assert_eq!(check.reason, "checksum_mismatch");
        assert_eq!(check.code, Some(codes::CONTENT_MISMATCH));
        assert_eq!(check.resolved.as_ref(), Some(&copper_identity()));

        let check = check_content_dir(
            &v3_inspection(&identity("other:pack", "0.1.0", COPPER_CHECKSUM)),
            &pack,
        );
        assert_eq!(check.status, ContentCheckStatus::Mismatch);
        assert_eq!(check.reason, "id_mismatch");
        assert_eq!(check.code, Some(codes::CONTENT_MISMATCH));
        assert_eq!(check.resolved.as_ref(), Some(&copper_identity()));

        let check = check_content_dir(
            &v3_inspection(&identity("ghost:pack", "0.1.0", COPPER_CHECKSUM)),
            &content_dir(),
        );
        assert_eq!(check.status, ContentCheckStatus::Missing);
        assert_eq!(check.reason, "pack_missing");
        assert_eq!(check.code, Some(codes::CONTENT_MISSING));
        assert!(check.resolved.is_none());
        assert!(check
            .detail
            .expect("detail")
            .contains("copper:age,example:copper_age"));
    }

    #[test]
    fn content_check_reports_missing_directory_manifest_and_pack() {
        let dir = TempDir::new("content-missing");
        let inspection = v3_inspection(&copper_identity());

        let check = check_content_dir(&inspection, &dir.join("absent"));
        assert_eq!(check.status, ContentCheckStatus::Missing);
        assert_eq!(check.reason, "content_dir_missing");
        assert_eq!(check.code, Some("content.directory_missing"));
        assert_eq!(check.saved.as_ref(), Some(&copper_identity()));

        let file = dir.write("not-a-dir", "not a directory");
        let check = check_content_dir(&inspection, &file);
        assert_eq!(check.status, ContentCheckStatus::Mismatch);
        assert_eq!(check.reason, "content_dir_not_directory");
        assert_eq!(check.code, Some("content.not_a_directory"));

        let empty = dir.join("empty");
        fs::create_dir_all(&empty).expect("empty dir");
        let check = check_content_dir(&inspection, &empty);
        assert_eq!(check.status, ContentCheckStatus::Missing);
        assert_eq!(check.reason, "pack_missing");
        assert_eq!(check.code, Some(codes::CONTENT_MISSING));

        let base_only = base_only_inspection();
        let check = check_content_dir(&base_only, &empty);
        assert_eq!(check.status, ContentCheckStatus::Ok);
        assert_eq!(check.reason, "base_only");
        assert_eq!(check.code, None);
        assert!(check.saved.is_none());
        assert!(check.resolved.is_none());

        let container = dir.join("container");
        fs::create_dir_all(container.join("child-without-manifest")).expect("container");
        let check = check_content_dir(&inspection, &container);
        assert_eq!(check.status, ContentCheckStatus::Missing);
        assert_eq!(check.reason, "manifest_missing");
        assert_eq!(check.code, Some("content.manifest_missing"));
    }

    #[test]
    fn content_check_reports_base_only_save_against_provided_pack() {
        let base_only = base_only_inspection();
        let check = check_content_dir(&base_only, &content_dir());
        assert_eq!(check.status, ContentCheckStatus::Mismatch);
        assert_eq!(check.reason, "base_only_with_pack");
        assert_eq!(check.code, Some(codes::CONTENT_MISMATCH));
        assert_eq!(check.saved, None);
        assert_eq!(check.resolved, None);
        let detail = check.detail.expect("detail");
        assert!(detail.contains("copper:age,example:copper_age"), "{detail}");

        let check = check_content_dir(&base_only, &copper_pack_dir());
        assert_eq!(check.status, ContentCheckStatus::Mismatch);
        assert_eq!(check.reason, "base_only_with_pack");
    }

    #[test]
    fn content_check_handles_malformed_ambiguous_and_invalid_content() {
        let dir = TempDir::new("content-errors");
        let inspection = v3_inspection(&copper_identity());

        let malformed = temp_pack(&dir, "malformed");
        fs::write(malformed.join("mod.json"), "{\"format_version\": 1,").expect("write");
        let check = check_content_dir(&inspection, &malformed);
        assert_eq!(check.status, ContentCheckStatus::Mismatch);
        assert_eq!(check.reason, "invalid_manifest");
        assert_eq!(check.code, Some("content.invalid_manifest"));

        let not_utf8 = temp_pack(&dir, "not-utf8");
        fs::write(not_utf8.join("mod.json"), [0xff, 0xfe, 0xfd]).expect("write");
        let check = check_content_dir(&inspection, &not_utf8);
        assert_eq!(check.status, ContentCheckStatus::Mismatch);
        assert_eq!(check.reason, "manifest_not_utf8");
        assert_eq!(check.code, Some("content.not_utf8"));

        let ambiguous = dir.join("ambiguous");
        fs::create_dir_all(&ambiguous).expect("ambiguous dir");
        let manifest = fs::read_to_string(copper_pack_dir().join("mod.json")).expect("manifest");
        fs::write(ambiguous.join("a.mod.json"), &manifest).expect("write a");
        fs::write(ambiguous.join("b.mod.json"), &manifest).expect("write b");
        let check = check_content_dir(&inspection, &ambiguous);
        assert_eq!(check.status, ContentCheckStatus::Mismatch);
        assert_eq!(check.reason, "ambiguous_manifest");
        assert_eq!(check.code, Some("content.ambiguous_manifest"));

        let duplicates = dir.join("duplicates");
        copy_tree(&copper_pack_dir(), &duplicates.join("first"));
        copy_tree(&copper_pack_dir(), &duplicates.join("second"));
        let check = check_content_dir(&inspection, &duplicates);
        assert_eq!(check.status, ContentCheckStatus::Mismatch);
        assert_eq!(check.reason, "ambiguous_pack");
        assert_eq!(check.code, Some("content.duplicate_id"));

        let bad_doc = temp_pack(&dir, "bad-doc");
        fs::write(bad_doc.join("materials.json"), "{\"format_version\": 1,")
            .expect("write bad doc");
        let check = check_content_dir(&inspection, &bad_doc);
        assert_eq!(check.status, ContentCheckStatus::Mismatch);
        assert_eq!(check.reason, "invalid_content");
        assert_eq!(check.code, Some("docs.invalid_json"));

        let changed_doc = temp_pack(&dir, "changed-doc");
        let path = changed_doc.join("materials.json");
        let mut materials: Value =
            serde_json::from_str(&fs::read_to_string(&path).expect("materials"))
                .expect("materials json");
        materials["materials"][0]["cost_per_litre"] = json!(0.07);
        fs::write(&path, serde_json::to_string(&materials).expect("render"))
            .expect("write changed materials");
        let check = check_content_dir(&inspection, &changed_doc);
        assert_eq!(check.status, ContentCheckStatus::Mismatch);
        assert_eq!(check.reason, "checksum_mismatch");
        assert_eq!(check.code, Some(codes::CONTENT_MISMATCH));
        assert!(check.resolved.is_some());

        let missing_doc = temp_pack(&dir, "missing-doc");
        fs::remove_file(missing_doc.join("tech.json")).expect("remove tech");
        let check = check_content_dir(&inspection, &missing_doc);
        assert_eq!(check.status, ContentCheckStatus::Mismatch);
        assert_eq!(check.reason, "checksum_mismatch");
        assert_eq!(check.code, Some(codes::CONTENT_MISMATCH));
    }

    #[test]
    fn content_check_rejects_malformed_saved_identity_and_accepts_unicode_paths() {
        let dir = TempDir::new("content-üñïçødé-路径");
        let pack = dir.join("päck-内容");
        copy_tree(&copper_pack_dir(), &pack);
        let inspection = v3_inspection(&copper_identity());
        let check = check_content_dir(&inspection, &pack);
        assert_eq!(check.status, ContentCheckStatus::Ok, "{check:?}");
        assert_eq!(check.reason, "matched");

        let mut value: Value = serde_json::from_str(&fixture(V3_FILE)).expect("v3 fixture");
        value["content"]["documents_checksum"] = json!("blake3:nope");
        let text = serde_json::to_string(&value).expect("render");
        let malformed = inspect_json(&text).expect("inspect malformed identity");
        assert!(malformed.blocked.is_some());
        let check = check_content_dir(&malformed, &pack);
        assert_eq!(check.status, ContentCheckStatus::Mismatch);
        assert_eq!(check.reason, "invalid_saved_identity");
        assert_eq!(check.code, Some(codes::INVALID_CONTENT_IDENTITY));

        let mut missing: Value = serde_json::from_str(&fixture(V3_FILE)).expect("v3 fixture");
        missing.as_object_mut().expect("object").remove("content");
        let text = serde_json::to_string(&missing).expect("render");
        let missing = inspect_json(&text).expect("inspect missing identity");
        let check = check_content_dir(&missing, &pack);
        assert_eq!(check.status, ContentCheckStatus::Mismatch);
        assert_eq!(check.reason, "invalid_saved_identity");
        assert_eq!(check.code, Some(codes::INVALID_CONTENT_IDENTITY));
    }

    #[test]
    fn diff_identical_saves_reports_no_changes() {
        let path = fixture_dir().join(BASE_ONLY_FILE);
        let report = diff_save_paths(&path, &path).expect("diff");
        assert!(!report.changed);
        assert!(!report.format_version_changed);
        assert!(!report.tick_changed);
        assert!(!report.population_changed);
        assert!(!report.checksum_changed);
        assert!(!report.content_changed);
        assert_eq!(report.stores_changed, 0);
        assert_eq!(report.store_diffs.len(), 8);
        assert!(report.store_diffs.iter().all(|store| !store.changed));
        assert_eq!(report.total_changes, 0);
        assert!(report.changes.is_empty());
        assert!(!report.changes_truncated);
        assert_eq!(report.a.checksum, report.b.checksum);
        assert!(report.a.blocked.is_none());
    }

    #[test]
    fn diff_reports_store_presence_counts_and_values() {
        let report = diff_save_paths(
            &fixture_dir().join(BASE_ONLY_FILE),
            &fixture_dir().join(OPTIONAL_STORES_FILE),
        )
        .expect("diff");
        assert!(report.changed);
        assert!(
            report.tick_changed,
            "base fixture tick 2 vs optional tick 0"
        );
        assert!(!report.format_version_changed);
        assert!(!report.content_changed);
        assert!(report.stores_changed >= 4);

        let store = |name: &str| {
            report
                .store_diffs
                .iter()
                .find(|store| store.name == name)
                .unwrap_or_else(|| panic!("store {name} reported"))
        };
        let placements = store("placements");
        assert!(placements.changed);
        assert!(placements.presence_changed);
        assert!(placements.count_changed);
        assert!(!placements.a.present);
        assert_eq!(placements.b.count, Some(1));

        let settlements = store("settlements");
        assert!(settlements.changed);
        assert_eq!(settlements.b.format_version, Some(2));
        assert_eq!(settlements.b.count, Some(1));

        let economy = store("economy");
        assert!(
            economy.changed,
            "raw values differ even though count matches"
        );
        assert!(!economy.count_changed);
        assert_eq!(economy.a.count, Some(0));
        assert_eq!(economy.b.count, Some(0));

        assert!(report.total_changes > 0);
        assert_eq!(report.total_changes, report.changes.len());
        assert!(!report.changes_truncated);
        assert!(
            report
                .changes
                .iter()
                .any(|change| change.path.starts_with("placements")),
            "{:?}",
            report.changes
        );
    }

    #[test]
    fn diff_handles_mixed_v1_v3_and_unsupported_versions() {
        let report = diff_save_paths(
            &fixture_dir().join(BASE_ONLY_FILE),
            &fixture_dir().join(V3_FILE),
        )
        .expect("diff v1/v3");
        assert!(report.changed);
        assert_eq!(report.a.format_version, Some(1));
        assert_eq!(report.b.format_version, Some(3));
        assert!(report.format_version_changed);
        assert!(report.content_changed);
        assert!(report.a.content.is_none());
        assert_eq!(
            report
                .b
                .content
                .as_ref()
                .and_then(|content| content.pack_id.as_deref()),
            Some("example:copper_age")
        );
        assert!(report.checksum_changed);
        assert!(report.b.blocked.is_none());

        let future = diff_save_paths(
            &fixture_dir().join(BASE_ONLY_FILE),
            &fixture_dir().join(FUTURE_FILE),
        )
        .expect("diff v1/v99");
        assert_eq!(future.b.format_version, Some(99));
        assert_eq!(
            future.b.blocked.as_ref().map(|blocked| blocked.code),
            Some(codes::UNSUPPORTED_VERSION)
        );
        assert!(future.b.checksum.is_none());
        assert!(future.format_version_changed);

        let dir = TempDir::new("diff-v2");
        let v2 = dir.write("v2.json", r#"{"format_version": 2, "tick": 1}"#);
        let mixed = diff_save_paths(&fixture_dir().join(BASE_ONLY_FILE), &v2).expect("diff v1/v2");
        assert_eq!(mixed.b.format_version, Some(2));
        assert_eq!(
            mixed.b.blocked.as_ref().map(|blocked| blocked.code),
            Some(codes::UNSUPPORTED_VERSION)
        );
        assert!(mixed.b.checksum.is_none());
        assert!(mixed.format_version_changed);
        assert!(!mixed.content_changed);
    }

    #[test]
    fn diff_paths_bounded_caps_entries_total_and_path_size() {
        let mut after = serde_json::Map::new();
        for index in 0..(MAX_DIFF_ENTRIES + 10) {
            after.insert(format!("k{index:03}"), json!(index));
        }
        let bounded = diff_paths_bounded(&json!({}), &Value::Object(after), MAX_DIFF_ENTRIES);
        assert_eq!(bounded.entries.len(), MAX_DIFF_ENTRIES);
        assert_eq!(bounded.total, MAX_DIFF_ENTRIES + 10);
        assert!(bounded
            .entries
            .iter()
            .all(|entry| entry.kind == DiffKind::Added));

        let long_key = "x".repeat(MAX_DIFF_PATH_CHARS * 2);
        let mut before = serde_json::Map::new();
        before.insert("a".to_string(), json!(1));
        let mut after = before.clone();
        after.insert(long_key, json!(2));
        let bounded = diff_paths_bounded(&Value::Object(before), &Value::Object(after), 4);
        assert_eq!(bounded.total, 1);
        assert_eq!(bounded.entries.len(), 1);
        assert_eq!(bounded.entries[0].path.chars().count(), MAX_DIFF_PATH_CHARS);
    }

    #[test]
    fn diff_fails_closed_on_missing_malformed_and_oversized_inputs() {
        let dir = TempDir::new("diff-errors");
        let good = fixture_dir().join(BASE_ONLY_FILE);

        let missing = dir.join("missing.json");
        let error = diff_save_paths(&good, &missing).expect_err("missing input");
        assert_eq!(error.code, codes::IO);

        let malformed = dir.write("broken.json", "{\"format_version\": 1,");
        let error = diff_save_paths(&good, &malformed).expect_err("malformed input");
        assert_eq!(error.code, codes::INVALID_JSON);

        let array = dir.write("array.json", "[]");
        let error = diff_save_paths(&good, &array).expect_err("non-object input");
        assert_eq!(error.code, codes::INVALID_JSON);

        let non_utf8 = dir.join("bytes.json");
        fs::write(&non_utf8, [0xff, 0xfe, 0xfd]).expect("write non-utf8");
        let error = diff_save_paths(&good, &non_utf8).expect_err("non-utf8 input");
        assert_eq!(error.code, codes::INVALID_JSON);

        let oversized = dir.join("huge.json");
        let file = OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .open(&oversized)
            .expect("create oversized");
        file.set_len(MAX_SAVE_BYTES + 1).expect("sparse length");
        drop(file);
        let error = diff_save_paths(&good, &oversized).expect_err("oversized input");
        assert_eq!(error.code, codes::TOO_LARGE);
    }

    #[test]
    fn diff_is_read_only_deterministic_and_bounded() {
        let dir = TempDir::new("diff-read-only");
        let a = dir.write("a.json", &fixture(BASE_ONLY_FILE));
        let b = dir.write("b.json", &fixture(OPTIONAL_STORES_FILE));
        let bytes_a = fs::read(&a).expect("a bytes");
        let bytes_b = fs::read(&b).expect("b bytes");

        let first = diff_save_paths(&a, &b).expect("first diff");
        let second = diff_save_paths(&a, &b).expect("second diff");
        assert_eq!(first, second);
        assert_eq!(fs::read(&a).expect("a bytes after"), bytes_a);
        assert_eq!(fs::read(&b).expect("b bytes after"), bytes_b);

        let mut names: Vec<String> = fs::read_dir(&dir.0)
            .expect("read dir")
            .map(|entry| {
                entry
                    .expect("entry")
                    .file_name()
                    .to_string_lossy()
                    .into_owned()
            })
            .collect();
        names.sort();
        assert_eq!(names, vec!["a.json".to_string(), "b.json".to_string()]);
    }
}
