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

use std::fs::{self, OpenOptions};
use std::io::{self, Write};
use std::path::{Path, PathBuf};

use serde_json::Value;
use townsmith_server::save::{
    codes, SERVER_SAVE_CONTENT_FORMAT_VERSION, SERVER_SAVE_FORMAT_VERSION,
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

/// Inspect a save document already read into memory.
///
/// Only unreadable struct fields are an error. A document this build refuses
/// to load still produces a report with [`SaveInspection::blocked`] set.
pub fn inspect_json(text: &str) -> Result<SaveInspection, SaveCliError> {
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
        return Ok(inspection);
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
    Ok(inspection)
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

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use std::sync::atomic::{AtomicU64, Ordering};

    const MIGRATION_FILE: &str = "migration_v1_min.json";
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
}
