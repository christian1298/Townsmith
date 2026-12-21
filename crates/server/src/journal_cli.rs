//! Operator helpers for the opt-in D-040 journal runtime.
//!
//! This module is the transport-free, CLI-shaped half of
//! `docs/82 - Journal and Rollback.md`: it turns a `--journal-dir` path into a
//! [`JournalRuntime`] and renders the stable `SERVER_JOURNAL` marker. It knows
//! nothing about argument parsing, sockets, the protocol, or the save path; the
//! binary parses `--journal-dir`/`--journal-check` and calls this module, and
//! [`crate::listen`] owns the per-command append.
//!
//! # Surface
//!
//! - [`open_or_create`] opens [`JOURNAL_FILE_NAME`] in a directory, creating
//!   the directory and the journal with a deterministic header when the file
//!   does not exist.
//! - [`check`] is the validate-only path behind `--journal-check`. It never
//!   creates a journal and never repairs or closes the stored file; validation
//!   runs against a scratch copy so a truncated tail or corrupt record is
//!   reported instead of rewritten.
//! - [`close`] writes the clean-shutdown marker once and is idempotent.
//! - [`status_marker`] and [`error_marker`] produce the single-line operator
//!   output:
//!
//!   ```text
//!   SERVER_JOURNAL status=ok entries=N next_seq=N
//!   SERVER_JOURNAL status=error code=<stable> error=<msg>
//!   ```
//!
//! # Deterministic header
//!
//! A created journal always uses epoch [`JOURNAL_CLI_EPOCH`],
//! `first_tick` [`JOURNAL_CLI_FIRST_TICK`], `created_at` [`JOURNAL_CLI_CREATED_AT`],
//! schema version [`JOURNAL_CLI_SCHEMA_VERSION`], the caller's world seed and
//! content identity, and a [`derive_journal_id`] identity computed from the
//! seed and content identity. Opening an existing journal never rewrites that
//! header: the bytes on disk are authoritative, so a later call with a
//! different seed or identity reports on the stored journal instead of
//! rebinding it.
//!
//! The journal is local operator state. It is never uploaded, fetched, or
//! shared between servers, and D-040 remains **Proposed**: nothing here is a
//! live write path, a replay feed, or a rollback command.

use std::fmt;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

use crate::journal::{
    codes, snapshot_path, JournalConfig, JournalHeader, JournalInspection, JournalOpen,
    JournalRuntime, JournalRuntimeError, PayloadMode,
};

/// File name of the journal inside a `--journal-dir` directory.
pub const JOURNAL_FILE_NAME: &str = "world.journal";

/// Epoch written into a journal created by this module.
pub const JOURNAL_CLI_EPOCH: u64 = 1;

/// `first_tick` written into a journal created by this module.
pub const JOURNAL_CLI_FIRST_TICK: u64 = 0;

/// `created_at` written into a journal created by this module.
///
/// A fixed zero keeps creation byte-deterministic; the runtime never reads a
/// clock of its own.
pub const JOURNAL_CLI_CREATED_AT: u64 = 0;

/// Schema version written into a journal created by this module.
pub const JOURNAL_CLI_SCHEMA_VERSION: u16 = 1;

/// In-game day length handed to [`JournalConfig`].
///
/// It is not stored in the journal header and only bounds retention math, so
/// changing it never invalidates an existing file.
pub const JOURNAL_CLI_TICKS_PER_DAY: u64 = 24;

/// Stable CLI codes layered over [`crate::journal::codes`].
pub mod cli_codes {
    /// The call created a new journal.
    pub const CREATED: &str = "journal.created";
    /// `--journal-check` found no journal file in the directory.
    pub const MISSING: &str = "journal.missing";
    /// A journal mode was requested without a `--journal-dir` value.
    pub const DIR_REQUIRED: &str = "journal.dir_required";
    /// A journal flag was spelled `--journal-dir=VALUE` or left dangling.
    pub const ARGUMENT_INVALID: &str = "journal.argument_invalid";
}

/// Failure from a journal CLI helper.
#[derive(Debug)]
pub enum JournalCliError {
    /// The journal runtime rejected the operation.
    Runtime(JournalRuntimeError),
    /// The directory holds no journal file.
    Missing {
        /// Path that was checked.
        path: PathBuf,
    },
    /// A filesystem operation outside the runtime failed.
    Io(io::Error),
}

impl JournalCliError {
    /// Stable code for the `SERVER_JOURNAL status=error` line.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            Self::Runtime(error) => error.code(),
            Self::Missing { .. } => cli_codes::MISSING,
            Self::Io(_) => codes::IO,
        }
    }
}

impl fmt::Display for JournalCliError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Runtime(error) => write!(f, "{error}"),
            Self::Missing { path } => write!(f, "{}: {}", cli_codes::MISSING, path.display()),
            Self::Io(error) => write!(f, "{}: {error}", codes::IO),
        }
    }
}

impl std::error::Error for JournalCliError {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            Self::Runtime(error) => Some(error),
            Self::Io(error) => Some(error),
            Self::Missing { .. } => None,
        }
    }
}

impl From<JournalRuntimeError> for JournalCliError {
    fn from(error: JournalRuntimeError) -> Self {
        Self::Runtime(error)
    }
}

impl From<io::Error> for JournalCliError {
    fn from(error: io::Error) -> Self {
        Self::Io(error)
    }
}

/// Path of the journal inside `dir`.
#[must_use]
pub fn journal_path(dir: impl AsRef<Path>) -> PathBuf {
    dir.as_ref().join(JOURNAL_FILE_NAME)
}

/// Result of [`open_or_create`].
#[derive(Debug)]
pub struct JournalCliOpen {
    /// Ready-to-append runtime.
    pub runtime: JournalRuntime,
    /// Journal file the runtime owns.
    pub path: PathBuf,
    /// Whether this call created the journal.
    pub created: bool,
    /// Stable recovery code, or [`cli_codes::CREATED`] for a new journal.
    pub recovery: &'static str,
    /// Entries replayed into the model by this open.
    pub entries_replayed: usize,
}

impl JournalCliOpen {
    /// Retained entries.
    #[must_use]
    pub fn entries(&self) -> usize {
        self.runtime.len()
    }

    /// Next sequence that will be assigned.
    #[must_use]
    pub fn next_seq(&self) -> u64 {
        self.runtime.next_seq()
    }

    /// The `SERVER_JOURNAL status=ok` marker for this journal.
    #[must_use]
    pub fn marker(&self) -> String {
        status_marker(self.runtime.len(), self.runtime.next_seq())
    }

    /// The `SERVER_JOURNAL status=ok action=open` startup line.
    ///
    /// It names the file, the retained entry count, the next sequence, whether
    /// this call created the journal, and the recovery code the runtime
    /// reported (`journal.clean`, `journal.unclosed`, `journal.truncated`,
    /// `journal.snapshot_fallback`, or `journal.created`).
    ///
    /// ```
    /// use townsmith_server::journal_cli::open_marker_for;
    ///
    /// assert_eq!(
    ///     open_marker_for("/srv/world/world.journal", 4, 5, false, "journal.clean"),
    ///     "SERVER_JOURNAL status=ok action=open path=/srv/world/world.journal \
    ///      entries=4 next_seq=5 created=0 recovery=journal.clean"
    /// );
    /// ```
    #[must_use]
    pub fn open_marker(&self) -> String {
        open_marker_for(
            &self.path,
            self.runtime.len(),
            self.runtime.next_seq(),
            self.created,
            self.recovery,
        )
    }
}

/// Report from the validate-only [`check`] path.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct JournalCheck {
    /// Journal file that was validated.
    pub path: PathBuf,
    /// Retained entries in the validated prefix.
    pub entries: usize,
    /// Next sequence the stored journal would assign.
    pub next_seq: u64,
    /// Validated prefix length in bytes.
    pub file_bytes: u64,
    /// Stable recovery code the runtime would report on open.
    pub recovery: &'static str,
}

/// Read-only summary of the stored journal document.
///
/// Every field is derived from the validated document or is `None`/`null`
/// when the document does not record it; nothing is fabricated.
#[derive(Debug, Clone, PartialEq, Eq, serde::Serialize)]
pub struct JournalSummary {
    /// Always `"ok"` for a successful summary.
    pub status: &'static str,
    /// Journal file that was inspected.
    pub path: String,
    /// Stored file length in bytes.
    pub bytes: u64,
    /// Stable journal identity from the header.
    pub journal_id: u64,
    /// Journal epoch from the header.
    pub epoch: u64,
    /// World seed from the header.
    pub world_seed: u64,
    /// World save schema version from the header.
    pub schema_version: u16,
    /// Content identity from the header (at most 256 bytes).
    pub content_identity: String,
    /// First accepted command tick recorded in the header.
    pub first_tick: u64,
    /// Caller-supplied creation timestamp from the header.
    pub created_at_unix: u64,
    /// Payload policy label; v1 is always `"hash"`.
    pub payload_mode: &'static str,
    /// Maximum retained entries recorded in the journal header.
    pub max_entries: u64,
    /// Retention age in days; `None` because v1 does not store it in the
    /// journal document.
    pub retention_days: Option<u64>,
    /// Retained entries after the header cap and retention floor.
    pub entries: usize,
    /// First retained sequence, or `None` for an empty window.
    pub first_seq: Option<u64>,
    /// Last retained sequence, or `None` for an empty window.
    pub last_seq: Option<u64>,
    /// Retained accepted entries.
    pub accepted: usize,
    /// Retained rejected entries.
    pub rejected: usize,
    /// Sequence of the last retained entry, if any.
    pub last_entry_seq: Option<u64>,
    /// Tick of the last retained entry, if any.
    pub last_entry_tick: Option<u64>,
    /// `accepted` or `rejected` for the last retained entry, if any.
    pub last_entry_kind: Option<&'static str>,
    /// Kind of the final stored record (`header`, `entry`, `snapshot`,
    /// `retention`, or `close`).
    pub last_record_kind: &'static str,
    /// Explicit retention floor from a stored retention record, or `None`
    /// when no retention record is present.
    pub floor_seq: Option<u64>,
    /// Next sequence the validated model would assign.
    pub next_seq: u64,
    /// Assigned entries no longer retained (retention or entry cap).
    pub dropped: u64,
    /// Stable retained-window checksum as 16 lowercase hex digits.
    pub checksum: String,
    /// Recovery code the stored file implies (`journal.clean` or
    /// `journal.unclosed`).
    pub recovery: &'static str,
    /// Whether a close marker ended the stored file.
    pub closed: bool,
}

impl JournalSummary {
    fn from_inspection(path: PathBuf, inspection: JournalInspection) -> Self {
        let payload_mode = match inspection.header.payload_mode {
            PayloadMode::Hash => "hash",
        };
        Self {
            status: "ok",
            path: path.display().to_string(),
            bytes: inspection.file_bytes,
            journal_id: inspection.header.journal_id,
            epoch: inspection.header.epoch,
            world_seed: inspection.header.world_seed,
            schema_version: inspection.header.schema_version,
            content_identity: inspection.header.content_identity,
            first_tick: inspection.header.first_tick,
            created_at_unix: inspection.header.created_at_unix,
            payload_mode,
            max_entries: inspection.max_entries,
            retention_days: None,
            entries: inspection.entries,
            first_seq: inspection.first_seq,
            last_seq: inspection.last_seq,
            accepted: inspection.accepted,
            rejected: inspection.rejected,
            last_entry_seq: inspection.last_seq,
            last_entry_tick: inspection.last_entry_tick,
            last_entry_kind: inspection.last_entry_kind,
            last_record_kind: inspection.last_record_kind,
            floor_seq: inspection.floor_seq,
            next_seq: inspection.next_seq,
            dropped: inspection.dropped,
            checksum: format!("{:016x}", inspection.checksum),
            recovery: inspection.recovery,
            closed: inspection.closed,
        }
    }

    /// One deterministic stable-key JSON object.
    ///
    /// # Panics
    ///
    /// Panics only if serializing this plain struct fails.
    #[must_use]
    pub fn json(&self) -> String {
        serde_json::to_string(self).expect("journal summary is serializable")
    }

    /// The single-line `SERVER_JOURNAL_SUMMARY status=ok ...` marker.
    #[must_use]
    pub fn marker(&self) -> String {
        format!(
            "SERVER_JOURNAL_SUMMARY status=ok path={} bytes={} journal_id={} epoch={} \
             world_seed={} schema_version={} content_identity={} first_tick={} \
             created_at_unix={} payload_mode={} max_entries={} retention_days={} \
             entries={} first_seq={} last_seq={} accepted={} rejected={} \
             last_entry_seq={} last_entry_tick={} last_entry_kind={} \
             last_record_kind={} floor_seq={} next_seq={} dropped={} checksum={} \
             recovery={} closed={}",
            self.path,
            self.bytes,
            self.journal_id,
            self.epoch,
            self.world_seed,
            self.schema_version,
            marker_token(&self.content_identity),
            self.first_tick,
            self.created_at_unix,
            self.payload_mode,
            self.max_entries,
            option_u64(self.retention_days),
            self.entries,
            option_u64(self.first_seq),
            option_u64(self.last_seq),
            self.accepted,
            self.rejected,
            option_u64(self.last_entry_seq),
            option_u64(self.last_entry_tick),
            self.last_entry_kind.unwrap_or("-"),
            self.last_record_kind,
            option_u64(self.floor_seq),
            self.next_seq,
            self.dropped,
            self.checksum,
            self.recovery,
            u8::from(self.closed),
        )
    }
}

/// Read-only summary of `DIR/world.journal` without creating or modifying it.
///
/// # Errors
///
/// Returns [`JournalCliError::Missing`] when no journal file exists and
/// [`JournalCliError::Runtime`] for every validation failure, including
/// `journal.header_incomplete`, `journal.header_invalid`,
/// `journal.unsupported_version`, `journal.truncated`, `journal.corrupt`,
/// `journal.checksum_mismatch`, and `journal.file_too_large`.
pub fn summarize(dir: impl AsRef<Path>) -> Result<JournalSummary, JournalCliError> {
    let path = journal_path(dir);
    if !path.is_file() {
        return Err(JournalCliError::Missing { path });
    }
    let inspection = JournalRuntime::inspect(&path)?;
    Ok(JournalSummary::from_inspection(path, inspection))
}

fn option_u64(value: Option<u64>) -> String {
    value.map_or_else(|| "-".to_string(), |value| value.to_string())
}

/// Keep a marker token bounded to one safe whitespace-free field.
fn marker_token(value: &str) -> String {
    value
        .chars()
        .map(|character| {
            if character.is_whitespace() || character.is_control() {
                '_'
            } else {
                character
            }
        })
        .collect()
}

impl JournalCheck {
    /// The `SERVER_JOURNAL status=ok` marker for this check.
    #[must_use]
    pub fn marker(&self) -> String {
        status_marker(self.entries, self.next_seq)
    }

    /// One deterministic single-line JSON object for `--journal-check --json`.
    ///
    /// Keys are emitted in a stable order: `status`, `path`, `entries`,
    /// `next_seq`, `bytes`, and `recovery`. `entries` and `next_seq` are the
    /// validated prefix the runtime would retain, `bytes` is that prefix's
    /// length, and `recovery` is the runtime's open outcome code.
    #[must_use]
    pub fn json(&self) -> String {
        #[derive(serde::Serialize)]
        struct JournalCheckJson<'a> {
            status: &'static str,
            path: &'a str,
            entries: usize,
            next_seq: u64,
            bytes: u64,
            recovery: &'a str,
        }

        let path = self.path.display().to_string();
        let payload = JournalCheckJson {
            status: "ok",
            path: &path,
            entries: self.entries,
            next_seq: self.next_seq,
            bytes: self.file_bytes,
            recovery: self.recovery,
        };
        serde_json::to_string(&payload).expect("journal check report is serializable")
    }
}

/// Derive the deterministic journal id for a world seed and content identity.
///
/// The value is an FNV-1a-64 fold over the little-endian seed and the identity
/// bytes, forced nonzero because the header validation rejects a zero id. It
/// only needs to be stable and collision-resistant enough to tell two
/// identities apart; it is not a signature.
#[must_use]
pub fn derive_journal_id(world_seed: u64, content_identity: &str) -> u64 {
    const OFFSET: u64 = 0xcbf2_9ce4_8422_2325;
    const PRIME: u64 = 0x0000_0100_0000_01b3;
    let mut hash = OFFSET;
    for byte in world_seed
        .to_le_bytes()
        .into_iter()
        .chain(content_identity.as_bytes().iter().copied())
    {
        hash ^= u64::from(byte);
        hash = hash.wrapping_mul(PRIME);
    }
    if hash == 0 {
        1
    } else {
        hash
    }
}

/// Fixed policy used by both [`open_or_create`] and [`check`].
fn config() -> JournalConfig {
    JournalConfig::new(JOURNAL_CLI_TICKS_PER_DAY)
}

/// Open the journal in `dir`, creating the directory and a deterministic
/// journal when the file does not exist.
///
/// An existing journal is opened with the normal recovery rules: a truncated
/// tail keeps the validated prefix and a corrupt file falls back to its
/// snapshot or fails closed. Its stored header wins over the supplied seed and
/// content identity; those are only used when a journal is created.
///
/// # Errors
///
/// Returns [`JournalCliError::Io`] for directory and scratch-file failures, and
/// [`JournalCliError::Runtime`] for every runtime code, including
/// `journal.header_incomplete`, `journal.corrupt`, and
/// `journal.snapshot_mismatch`.
pub fn open_or_create(
    dir: impl AsRef<Path>,
    world_seed: u64,
    content_identity: &str,
) -> Result<JournalCliOpen, JournalCliError> {
    let dir = dir.as_ref();
    fs::create_dir_all(dir)?;
    let path = journal_path(dir);
    if path.exists() {
        let JournalOpen { runtime, report } = JournalRuntime::open(&path, config())?;
        Ok(JournalCliOpen {
            runtime,
            path,
            created: false,
            recovery: report.recovery.code(),
            entries_replayed: report.entries_replayed,
        })
    } else {
        let header = JournalHeader::new(
            derive_journal_id(world_seed, content_identity),
            JOURNAL_CLI_EPOCH,
            world_seed,
            JOURNAL_CLI_SCHEMA_VERSION,
            content_identity,
            JOURNAL_CLI_FIRST_TICK,
            JOURNAL_CLI_CREATED_AT,
        );
        let runtime = JournalRuntime::create(&path, header, config())?;
        Ok(JournalCliOpen {
            runtime,
            path,
            created: true,
            recovery: cli_codes::CREATED,
            entries_replayed: 0,
        })
    }
}

/// Validate the stored journal without creating, repairing, or closing it.
///
/// The runtime's open path is the only reader, and it repairs a truncated tail
/// and rewrites a corrupt journal from its snapshot. To leave the stored file
/// byte-identical, this helper copies the journal and its snapshot sidecar into
/// a scratch directory, opens the copy, and reports what the runtime saw. The
/// scratch directory is removed before returning.
///
/// # Errors
///
/// Returns [`JournalCliError::Missing`] when the directory holds no journal,
/// [`JournalCliError::Io`] for scratch-file failures, and
/// [`JournalCliError::Runtime`] when the journal cannot be validated at all
/// (for example corruption without a usable snapshot).
pub fn check(dir: impl AsRef<Path>) -> Result<JournalCheck, JournalCliError> {
    let path = journal_path(dir);
    if !path.is_file() {
        return Err(JournalCliError::Missing { path });
    }

    let scratch = ScratchDir::create()?;
    let copy = scratch.join(JOURNAL_FILE_NAME);
    fs::copy(&path, &copy)?;
    let sidecar = snapshot_path(&path);
    if sidecar.is_file() {
        fs::copy(&sidecar, snapshot_path(&copy))?;
    }

    let JournalOpen {
        runtime, report, ..
    } = JournalRuntime::open(&copy, config())?;
    Ok(JournalCheck {
        path,
        entries: runtime.len(),
        next_seq: runtime.next_seq(),
        file_bytes: report.file_bytes,
        recovery: report.recovery.code(),
    })
}

/// Close the runtime, writing the close marker at most once.
///
/// Returns `true` when this call wrote the marker and `false` when the runtime
/// was already closed, so a repeated call neither grows the file nor fails.
///
/// # Errors
///
/// Propagates [`JournalRuntimeError::Unavailable`] after a failed append and
/// any I/O error from the marker write.
pub fn close(runtime: &mut JournalRuntime) -> Result<bool, JournalCliError> {
    let wrote_marker = !runtime.is_closed();
    runtime.close()?;
    Ok(wrote_marker)
}

/// The `SERVER_JOURNAL status=ok` line.
///
/// ```
/// use townsmith_server::journal_cli::status_marker;
///
/// assert_eq!(
///     status_marker(3, 4),
///     "SERVER_JOURNAL status=ok entries=3 next_seq=4"
/// );
/// ```
#[must_use]
pub fn status_marker(entries: usize, next_seq: u64) -> String {
    format!("SERVER_JOURNAL status=ok entries={entries} next_seq={next_seq}")
}

/// The `SERVER_JOURNAL status=ok action=open` line.
///
/// Split from [`JournalCliOpen::open_marker`] so the exact byte layout can be
/// asserted without a runtime, and so the listener and a test agree on one
/// formatter.
#[must_use]
pub fn open_marker_for(
    path: impl AsRef<Path>,
    entries: usize,
    next_seq: u64,
    created: bool,
    recovery: &str,
) -> String {
    format!(
        "SERVER_JOURNAL status=ok action=open path={} entries={entries} next_seq={next_seq} \
         created={} recovery={recovery}",
        path.as_ref().display(),
        u8::from(created)
    )
}

/// The `SERVER_JOURNAL status=error` line, flattened to one line.
///
/// ```
/// use townsmith_server::journal_cli::error_marker;
///
/// assert_eq!(
///     error_marker("journal.corrupt", "bad\nrecord"),
///     "SERVER_JOURNAL status=error code=journal.corrupt error=bad record"
/// );
/// ```
#[must_use]
pub fn error_marker(code: &str, message: &str) -> String {
    format!(
        "SERVER_JOURNAL status=error code={} error={}",
        one_line(code),
        one_line(message)
    )
}

/// The `SERVER_JOURNAL_SUMMARY status=error` line, flattened to one line.
///
/// ```
/// use townsmith_server::journal_cli::summary_error_marker;
///
/// assert_eq!(
///     summary_error_marker("journal.missing", "gone\nnow"),
///     "SERVER_JOURNAL_SUMMARY status=error code=journal.missing error=gone now"
/// );
/// ```
#[must_use]
pub fn summary_error_marker(code: &str, message: &str) -> String {
    format!(
        "SERVER_JOURNAL_SUMMARY status=error code={} error={}",
        one_line(code),
        one_line(message)
    )
}

/// Keep an operator marker on a single line.
fn one_line(value: &str) -> String {
    value.replace(['\n', '\r'], " ")
}

static SCRATCH_COUNTER: AtomicU64 = AtomicU64::new(0);

/// Scratch directory removed on drop.
struct ScratchDir(PathBuf);

impl ScratchDir {
    fn create() -> io::Result<Self> {
        let unique = SCRATCH_COUNTER.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "townsmith-journal-check-{}-{unique}",
            std::process::id()
        ));
        fs::create_dir_all(&path)?;
        Ok(Self(path))
    }

    fn join(&self, name: &str) -> PathBuf {
        self.0.join(name)
    }
}

impl Drop for ScratchDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    use core_city::journal::JournalEntry;

    use crate::journal::SnapshotInput;

    static COUNTER: AtomicU64 = AtomicU64::new(0);

    struct TempDir(PathBuf);

    impl TempDir {
        fn new() -> Self {
            let unique = COUNTER.fetch_add(1, Ordering::Relaxed);
            let path = std::env::temp_dir().join(format!(
                "townsmith-journal-cli-{}-{unique}",
                std::process::id()
            ));
            fs::create_dir_all(&path).expect("temp dir");
            Self(path)
        }

        fn join(&self, name: &str) -> PathBuf {
            self.0.join(name)
        }
    }

    impl AsRef<Path> for TempDir {
        fn as_ref(&self) -> &Path {
            &self.0
        }
    }

    impl Drop for TempDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn entry(tick: u64, accepted: bool) -> JournalEntry {
        JournalEntry::new(
            tick,
            9,
            "mayor",
            "place_blueprint",
            tick.wrapping_mul(31).wrapping_add(1),
            accepted,
            if accepted { "ok" } else { "role.forbidden" },
        )
    }

    fn snapshot(last_seq: u64, tick: u64) -> SnapshotInput {
        SnapshotInput {
            tick,
            last_seq,
            save_checksum: 0xdead_beef,
            schema_version: JOURNAL_CLI_SCHEMA_VERSION,
            content_identity: "base:test".to_string(),
        }
    }

    fn flip_last_byte(path: &Path) {
        let mut bytes = fs::read(path).expect("read journal");
        *bytes.last_mut().expect("non-empty journal") ^= 0xff;
        fs::write(path, bytes).expect("write corrupt journal");
    }

    #[test]
    fn create_open_and_replay_roundtrip() {
        let dir = TempDir::new();
        let nested = dir.join("world");
        let content = "base:test";

        let JournalCliOpen {
            mut runtime,
            path,
            created,
            recovery,
            entries_replayed,
        } = open_or_create(&nested, 0x5eed, content).expect("create");
        assert!(created);
        assert_eq!(path, journal_path(&nested));
        assert_eq!(recovery, cli_codes::CREATED);
        assert_eq!(entries_replayed, 0);

        let header = runtime.header();
        assert_eq!(header.journal_id, derive_journal_id(0x5eed, content));
        assert_ne!(header.journal_id, 0);
        assert_eq!(header.epoch, JOURNAL_CLI_EPOCH);
        assert_eq!(header.world_seed, 0x5eed);
        assert_eq!(header.schema_version, JOURNAL_CLI_SCHEMA_VERSION);
        assert_eq!(header.content_identity, content);
        assert_eq!(header.first_tick, JOURNAL_CLI_FIRST_TICK);
        assert_eq!(header.created_at_unix, JOURNAL_CLI_CREATED_AT);

        assert!(runtime.is_empty());
        assert_eq!(runtime.next_seq(), 1);
        assert_eq!(
            status_marker(0, 1),
            "SERVER_JOURNAL status=ok entries=0 next_seq=1"
        );

        assert_eq!(runtime.append(entry(1, true)).expect("append").seq, 1);
        assert_eq!(runtime.append(entry(2, false)).expect("append").seq, 2);
        let checksum = runtime.checksum();
        let chain = runtime.chain_hash();
        assert!(close(&mut runtime).expect("close"));
        assert!(!close(&mut runtime).expect("close is idempotent"));
        drop(runtime);

        let JournalCliOpen {
            runtime,
            path,
            created,
            recovery,
            entries_replayed,
        } = open_or_create(&nested, 0x5eed, content).expect("reopen");
        assert!(!created);
        assert_eq!(path, journal_path(&nested));
        assert_eq!(recovery, codes::RECOVERY_CLEAN);
        assert_eq!(entries_replayed, 2);
        assert_eq!(runtime.len(), 2);
        assert_eq!(runtime.next_seq(), 3);
        assert_eq!(runtime.checksum(), checksum);
        assert_eq!(runtime.chain_hash(), chain);
        assert_eq!(runtime.replay_after(0).len(), 2);
        assert_eq!(runtime.replay_after(1).len(), 1);
        assert_eq!(runtime.replay_after(1)[0].seq, 2);
        assert!(runtime.is_closed());

        // The stored header wins over a different supplied identity.
        let JournalCliOpen {
            runtime, recovery, ..
        } = open_or_create(&nested, 0xfeed, "base:other").expect("reopen with other identity");
        assert_eq!(recovery, codes::RECOVERY_CLEAN);
        assert_eq!(runtime.header().world_seed, 0x5eed);
        assert_eq!(runtime.header().content_identity, content);
        assert_eq!(
            runtime.header().journal_id,
            derive_journal_id(0x5eed, content)
        );
    }

    #[cfg(not(windows))]
    #[test]
    fn truncated_tail_recovers_the_valid_prefix() {
        let dir = TempDir::new();
        let path = journal_path(&dir);
        let JournalCliOpen {
            mut runtime,
            created,
            ..
        } = open_or_create(&dir, 1, "base:test").expect("create");
        assert!(created);
        runtime.append(entry(1, true)).expect("append");
        runtime.append(entry(2, true)).expect("append");
        let full_len = runtime.file_bytes();
        drop(runtime);

        let mut bytes = fs::read(&path).expect("read");
        assert_eq!(bytes.len() as u64, full_len);
        bytes.truncate(bytes.len() - 3);
        fs::write(&path, &bytes).expect("truncate");

        let JournalCliOpen {
            mut runtime,
            created,
            recovery,
            entries_replayed,
            ..
        } = open_or_create(&dir, 1, "base:test").expect("recover");
        assert!(!created);
        assert_eq!(recovery, codes::RECOVERY_TRUNCATED);
        assert_eq!(entries_replayed, 1);
        assert_eq!(runtime.len(), 1);
        assert_eq!(runtime.next_seq(), 2);

        // Check reports the same repair without touching the stored bytes.
        let stored = fs::read(&path).expect("read repaired");
        let report = check(&dir).expect("check");
        assert_eq!(report.recovery, codes::RECOVERY_UNCLOSED);
        assert_eq!(report.entries, 1);
        assert_eq!(report.next_seq, 2);
        assert_eq!(report.path, path);
        assert_eq!(fs::read(&path).expect("read after check"), stored);

        assert_eq!(runtime.append(entry(3, true)).expect("append").seq, 2);
        assert!(close(&mut runtime).expect("close"));
        drop(runtime);

        let JournalCliOpen {
            runtime, recovery, ..
        } = open_or_create(&dir, 1, "base:test").expect("reopen");
        assert_eq!(recovery, codes::RECOVERY_CLEAN);
        assert_eq!(runtime.len(), 2);
    }

    #[test]
    fn corrupt_tail_falls_back_to_the_snapshot() {
        let dir = TempDir::new();
        let path = journal_path(&dir);
        let JournalCliOpen { mut runtime, .. } =
            open_or_create(&dir, 7, "base:test").expect("create");
        runtime.append(entry(1, true)).expect("append");
        runtime.append(entry(2, true)).expect("append");
        runtime
            .record_snapshot(snapshot(1, 2))
            .expect("record snapshot");
        drop(runtime);
        flip_last_byte(&path);

        let JournalCliOpen {
            mut runtime,
            created,
            recovery,
            entries_replayed,
            ..
        } = open_or_create(&dir, 7, "base:test").expect("fallback");
        assert!(!created);
        assert_eq!(recovery, codes::RECOVERY_SNAPSHOT);
        assert_eq!(entries_replayed, 0);
        assert!(runtime.is_empty());
        assert_eq!(runtime.floor_seq(), 1);
        assert_eq!(runtime.next_seq(), 2);
        assert_eq!(runtime.last_snapshot().expect("snapshot").last_seq, 1);
        assert_eq!(runtime.append(entry(3, true)).expect("append").seq, 2);
        assert!(close(&mut runtime).expect("close"));
        drop(runtime);

        let JournalCliOpen {
            runtime, recovery, ..
        } = open_or_create(&dir, 7, "base:test").expect("reopen");
        assert_eq!(recovery, codes::RECOVERY_CLEAN);
        assert_eq!(runtime.len(), 1);
        assert_eq!(runtime.entries()[0].seq, 2);
    }

    #[test]
    fn corruption_without_a_snapshot_fails_closed() {
        let dir = TempDir::new();
        let path = journal_path(&dir);
        let JournalCliOpen { mut runtime, .. } =
            open_or_create(&dir, 5, "base:test").expect("create");
        runtime.append(entry(1, true)).expect("append");
        drop(runtime);
        flip_last_byte(&path);
        let stored = fs::read(&path).expect("read");

        let error = open_or_create(&dir, 5, "base:test").expect_err("corrupt journal");
        assert_eq!(error.code(), codes::CHECKSUM_MISMATCH);
        let error = check(&dir).expect_err("corrupt journal");
        assert_eq!(error.code(), codes::CHECKSUM_MISMATCH);
        assert_eq!(fs::read(&path).expect("read after"), stored);
    }

    #[test]
    fn check_requires_an_existing_journal_and_never_creates_one() {
        let dir = TempDir::new();
        let error = check(&dir).expect_err("missing journal");
        assert_eq!(error.code(), cli_codes::MISSING);
        assert_eq!(
            error.to_string(),
            format!("{}: {}", cli_codes::MISSING, journal_path(&dir).display())
        );
        assert!(!journal_path(&dir).exists());
        assert_eq!(
            fs::read_dir(&dir).expect("read dir").count(),
            0,
            "check must not create files"
        );

        let JournalCliOpen { mut runtime, .. } =
            open_or_create(&dir, 2, "base:test").expect("create");
        runtime.append(entry(1, true)).expect("append");
        let stored = fs::read(journal_path(&dir)).expect("read");
        drop(runtime);

        let report = check(&dir).expect("check");
        assert_eq!(report.entries, 1);
        assert_eq!(report.next_seq, 2);
        assert_eq!(report.recovery, codes::RECOVERY_UNCLOSED);
        assert_eq!(report.marker(), status_marker(1, 2));
        assert_eq!(fs::read(journal_path(&dir)).expect("read after"), stored);
    }

    #[test]
    fn markers_are_single_line_and_stable() {
        assert_eq!(
            status_marker(0, 1),
            "SERVER_JOURNAL status=ok entries=0 next_seq=1"
        );
        assert_eq!(
            status_marker(42, 43),
            "SERVER_JOURNAL status=ok entries=42 next_seq=43"
        );
        assert_eq!(
            error_marker("journal.io", "disk full"),
            "SERVER_JOURNAL status=error code=journal.io error=disk full"
        );
        assert_eq!(
            error_marker("journal.corrupt", "line one\nline two\r\nline three"),
            "SERVER_JOURNAL status=error code=journal.corrupt error=line one line two  line three"
        );

        let dir = TempDir::new();
        let JournalCliOpen { mut runtime, .. } =
            open_or_create(&dir, 3, "base:test").expect("create");
        runtime.append(entry(1, true)).expect("append");
        let error = JournalCliError::Missing {
            path: journal_path(&dir),
        };
        assert_eq!(
            error_marker(error.code(), &error.to_string()),
            format!(
                "SERVER_JOURNAL status=error code={} error={}",
                cli_codes::MISSING,
                error
            )
        );
        assert!(close(&mut runtime).expect("close"));
    }

    #[test]
    fn close_is_idempotent_and_keeps_the_file_length() {
        let dir = TempDir::new();
        let JournalCliOpen { mut runtime, .. } =
            open_or_create(&dir, 4, "base:test").expect("create");
        let before_marker = runtime.file_bytes();

        assert!(close(&mut runtime).expect("close"));
        let after_marker = runtime.file_bytes();
        assert!(after_marker > before_marker);
        assert!(!close(&mut runtime).expect("close is idempotent"));
        assert_eq!(runtime.file_bytes(), after_marker);
        assert!(runtime.is_closed());
        assert_eq!(
            fs::metadata(journal_path(&dir)).expect("metadata").len(),
            after_marker
        );
        drop(runtime);

        let JournalCliOpen {
            runtime, recovery, ..
        } = open_or_create(&dir, 4, "base:test").expect("reopen");
        assert_eq!(recovery, codes::RECOVERY_CLEAN);
        assert!(runtime.is_closed());
    }

    #[test]
    fn derived_journal_id_is_deterministic_and_nonzero() {
        let id = derive_journal_id(0x5eed, "base:test");
        assert_eq!(id, derive_journal_id(0x5eed, "base:test"));
        assert_ne!(id, derive_journal_id(0x5eed, "base:other"));
        assert_ne!(id, derive_journal_id(0xfeed, "base:test"));
        assert_ne!(id, derive_journal_id(0, "base:test"));
        assert_ne!(derive_journal_id(0, ""), 0);
    }

    #[test]
    fn summary_reports_header_only_and_mixed_entries_without_writes() {
        let dir = TempDir::new();
        let header_only = dir.join("header-only");
        let JournalCliOpen { runtime, .. } =
            open_or_create(&header_only, 0x5eed, "base:test").expect("create");
        drop(runtime);

        let path = journal_path(&header_only);
        let stored = fs::read(&path).expect("read header-only");
        let mtime = fs::metadata(&path).expect("metadata").modified().ok();
        let summary = summarize(&header_only).expect("summary header-only");
        assert_eq!(summary.status, "ok");
        assert_eq!(summary.entries, 0);
        assert_eq!(summary.first_seq, None);
        assert_eq!(summary.last_seq, None);
        assert_eq!(summary.accepted, 0);
        assert_eq!(summary.rejected, 0);
        assert_eq!(summary.last_entry_seq, None);
        assert_eq!(summary.last_entry_tick, None);
        assert_eq!(summary.last_entry_kind, None);
        assert_eq!(summary.last_record_kind, "header");
        assert_eq!(summary.floor_seq, None);
        assert_eq!(summary.next_seq, 1);
        assert_eq!(summary.dropped, 0);
        assert_eq!(summary.recovery, codes::RECOVERY_UNCLOSED);
        assert!(!summary.closed);
        assert_eq!(summary.retention_days, None);
        assert_eq!(summary.payload_mode, "hash");
        assert_eq!(
            summary.max_entries,
            u64::try_from(config().max_entries).unwrap()
        );
        assert_eq!(summary.checksum.len(), 16);
        assert_eq!(fs::read(&path).expect("read after"), stored);
        assert_eq!(
            fs::metadata(&path).expect("metadata after").modified().ok(),
            mtime
        );

        let mixed = dir.join("mixed");
        let JournalCliOpen { mut runtime, .. } =
            open_or_create(&mixed, 7, "base:test").expect("create");
        runtime.append(entry(1, true)).expect("append");
        runtime.append(entry(2, false)).expect("append");
        runtime.append(entry(2, true)).expect("append");
        runtime.close().expect("close");
        drop(runtime);

        let path = journal_path(&mixed);
        let stored = fs::read(&path).expect("read mixed");
        let summary = summarize(&mixed).expect("summary mixed");
        assert_eq!(summary.entries, 3);
        assert_eq!(summary.first_seq, Some(1));
        assert_eq!(summary.last_seq, Some(3));
        assert_eq!(summary.last_entry_seq, Some(3));
        assert_eq!(summary.accepted, 2);
        assert_eq!(summary.rejected, 1);
        assert_eq!(summary.last_entry_tick, Some(2));
        assert_eq!(summary.last_entry_kind, Some("accepted"));
        assert_eq!(summary.last_record_kind, "close");
        assert_eq!(summary.next_seq, 4);
        assert_eq!(summary.dropped, 0);
        assert_eq!(summary.recovery, codes::RECOVERY_CLEAN);
        assert!(summary.closed);
        let marker = summary.marker();
        assert!(marker.starts_with("SERVER_JOURNAL_SUMMARY status=ok "));
        assert!(marker.contains(" entries=3 first_seq=1 last_seq=3 "));
        assert_eq!(summary.json(), summarize(&mixed).expect("repeat").json());
        assert_eq!(fs::read(&path).expect("read after"), stored);
    }

    #[test]
    fn summary_reports_retention_floor_and_fails_closed_on_invalid_files() {
        let dir = TempDir::new();
        let compacted = dir.join("compacted");
        let JournalCliOpen { mut runtime, .. } =
            open_or_create(&compacted, 7, "base:test").expect("create");
        for (tick, accepted) in [(10, true), (20, true), (30, true), (300, false)] {
            runtime.append(entry(tick, accepted)).expect("append");
        }
        let maintenance = runtime
            .maintain_snapshot(4, 300, 0, JOURNAL_CLI_SCHEMA_VERSION, "base:test".into())
            .expect("maintain snapshot");
        assert!(maintenance.compaction.compacted);
        assert_eq!(maintenance.dropped, 3);
        drop(runtime);

        let path = journal_path(&compacted);
        let stored = fs::read(&path).expect("read compacted");
        let summary = summarize(&compacted).expect("summary compacted");
        assert_eq!(summary.entries, 1);
        assert_eq!(summary.first_seq, Some(4));
        assert_eq!(summary.last_seq, Some(4));
        assert_eq!(summary.accepted, 0);
        assert_eq!(summary.rejected, 1);
        assert_eq!(summary.last_entry_kind, Some("rejected"));
        assert_eq!(summary.last_record_kind, "snapshot");
        assert_eq!(summary.floor_seq, Some(3));
        assert_eq!(summary.next_seq, 5);
        assert_eq!(summary.dropped, 3);
        // Snapshot sidecar was validated but never rewritten.
        let sidecar = snapshot_path(&path);
        let sidecar_before = fs::read(&sidecar).expect("read sidecar");
        let _ = summarize(&compacted).expect("summary compacted repeat");
        assert_eq!(fs::read(&path).expect("read after"), stored);
        assert_eq!(
            fs::read(&sidecar).expect("read sidecar after"),
            sidecar_before
        );

        // Truncated tail fails closed instead of recovering the prefix.
        let truncated = dir.join("truncated");
        let JournalCliOpen { mut runtime, .. } =
            open_or_create(&truncated, 7, "base:test").expect("create");
        runtime.append(entry(1, true)).expect("append");
        drop(runtime);
        let path = journal_path(&truncated);
        let bytes = fs::read(&path).expect("read truncated");
        fs::write(&path, &bytes[..bytes.len() - 3]).expect("truncate");
        let error = summarize(&truncated).expect_err("truncated summary");
        assert_eq!(error.code(), codes::RECOVERY_TRUNCATED);

        // Corrupt tail fails closed with the stored checksum code, even with
        // a snapshot sidecar present.
        let corrupt = dir.join("corrupt");
        let JournalCliOpen { mut runtime, .. } =
            open_or_create(&corrupt, 7, "base:test").expect("create");
        runtime.append(entry(1, true)).expect("append");
        runtime.record_snapshot(snapshot(1, 1)).expect("snapshot");
        drop(runtime);
        flip_last_byte(&journal_path(&corrupt));
        let error = summarize(&corrupt).expect_err("corrupt summary");
        assert_eq!(error.code(), codes::CHECKSUM_MISMATCH);

        let empty = dir.join("empty");
        fs::create_dir_all(&empty).expect("empty dir");
        fs::write(journal_path(&empty), []).expect("empty file");
        assert_eq!(
            summarize(&empty).expect_err("empty summary").code(),
            codes::HEADER_INCOMPLETE
        );

        let missing = dir.join("missing");
        let error = summarize(&missing).expect_err("missing summary");
        assert_eq!(error.code(), cli_codes::MISSING);
        assert!(!journal_path(&missing).exists());
    }

    #[test]
    fn check_report_json_is_stable_and_read_only() {
        let dir = TempDir::new();
        let JournalCliOpen { mut runtime, .. } =
            open_or_create(&dir, 7, "base:test").expect("create");
        runtime.append(entry(1, true)).expect("append");
        runtime.append(entry(2, false)).expect("append");
        drop(runtime);
        let path = journal_path(&dir);
        let stored = fs::read(&path).expect("read journal");
        let report = check(&dir).expect("check");
        let text = report.json();
        assert_eq!(text, check(&dir).expect("check again").json());
        let doc: serde_json::Value = serde_json::from_str(&text).expect("check json");
        assert_eq!(
            doc,
            serde_json::json!({
                "status": "ok",
                "path": path.display().to_string(),
                "entries": 2,
                "next_seq": 3,
                "bytes": stored.len(),
                "recovery": codes::RECOVERY_UNCLOSED,
            })
        );
        let escaped_path =
            serde_json::to_string(&path.display().to_string()).expect("json-encode path");
        assert_eq!(
            text,
            format!(
                "{{\"status\":\"ok\",\"path\":{},\"entries\":2,\"next_seq\":3,\"bytes\":{},\"recovery\":\"{}\"}}",
                escaped_path,
                stored.len(),
                codes::RECOVERY_UNCLOSED
            )
        );
        assert_eq!(fs::read(&path).expect("read after"), stored);
    }
}
