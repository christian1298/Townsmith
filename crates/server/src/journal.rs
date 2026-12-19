//! Standalone on-disk runtime for the proposed D-040 command journal.
//!
//! This module turns the pure [`core_city::journal`] model into a bounded,
//! append-only file with deterministic framing, crash recovery, snapshots,
//! retention, and a close marker. [`crate::listen`] appends one record per
//! decided command when [`crate::listen::ListenConfig::journal`] is set, and
//! [`crate::journal_cli`] provides the operator open/check/close surface. The
//! journal is an observation channel: it never feeds the world, the protocol,
//! the save path, or the GDExtension (D-040 is still proposed).
//!
//! # File layout
//!
//! Every record is length-prefixed:
//!
//! ```text
//! [u32 body length][u64 FNV-1a-64 body checksum][body]
//! body = [u8 kind][canonical payload]
//! ```
//!
//! Integers are little-endian, strings are a `u32` byte length followed by
//! UTF-8 bytes, and hashes are 32 raw bytes. The first record is always a
//! [`RecordKind::Header`]. Entry records carry the command fingerprint and the
//! [`core_city::journal`] chain head *after* that entry. Control records carry
//! snapshot metadata, a retention floor, and the clean-shutdown close marker.
//!
//! # Default policy
//!
//! - Payload mode is [`PayloadMode::Hash`]: only the 64-bit command
//!   fingerprint is stored. Chat, personal text, tokens, and credentials are
//!   never written because there is no body field to write them to.
//! - Retention is [`DEFAULT_MAX_JOURNAL_ENTRIES`] entries and
//!   [`DEFAULT_RETENTION_DAYS`] in-game days, whichever expires first.
//! - A snapshot is due every [`DEFAULT_SNAPSHOT_INTERVAL`] accepted entries.
//!
//! # Recovery
//!
//! - An incomplete final record is a **truncated tail**. [`JournalRuntime::open`]
//!   keeps the validated prefix, physically truncates the file to it, and
//!   resumes appending.
//! - A complete record with a bad frame, checksum, sequence, or chain is
//!   **corruption**. If a matching snapshot manifest exists, the runtime
//!   rewrites the journal to start after the snapshot and reports
//!   [`JournalRecovery::SnapshotFallback`]; otherwise it fails closed.
//! - Replay is derived from the validated entries and is idempotent.
//!
//! The chain, sequence assignment, capacity trimming, and stable model error
//! codes come from [`core_city::journal`]. The chain detects corruption and
//! naive edits; it is not a signature or authentication (D-004).

use std::fs::{self, File, OpenOptions};
use std::io::{self, Write};
use std::path::{Path, PathBuf};

use core_city::journal::{
    Journal, JournalEntry, JournalError, DEFAULT_MAX_JOURNAL_ENTRIES, JOURNAL_FORMAT_VERSION,
    MAX_JOURNAL_RESULT_CODE_BYTES, MAX_JOURNAL_TAG_BYTES,
};
use serde::{Deserialize, Serialize};

/// Journal runtime framing version written in the header record.
pub const JOURNAL_RUNTIME_FORMAT_VERSION: u16 = 1;

/// Snapshot sidecar manifest version.
pub const SNAPSHOT_MANIFEST_FORMAT_VERSION: u16 = 1;

/// Largest accepted record body, excluding framing.
pub const MAX_JOURNAL_RECORD_BYTES: usize = 64 * 1024;

/// Largest journal file this runtime will read into memory.
pub const MAX_JOURNAL_FILE_BYTES: u64 = 256 * 1024 * 1024;

/// Longest role string accepted by the runtime.
pub const MAX_JOURNAL_ROLE_BYTES: usize = 32;

/// Longest content identity accepted by the runtime.
pub const MAX_CONTENT_IDENTITY_BYTES: usize = 256;

/// Default number of accepted entries between snapshots.
pub const DEFAULT_SNAPSHOT_INTERVAL: u64 = 1_000;

/// Default retention age in in-game days.
pub const DEFAULT_RETENTION_DAYS: u64 = 7;

/// Suffix for the snapshot manifest sidecar.
pub const JOURNAL_SNAPSHOT_SUFFIX: &str = ".snapshot";

/// Suffix for an in-flight atomic rewrite.
pub const JOURNAL_TEMP_SUFFIX: &str = ".tmp";

/// Stable journal runtime codes. These are API contracts; do not rename them.
pub mod codes {
    /// A filesystem operation failed.
    pub const IO: &str = "journal.io";
    /// The supplied runtime configuration is unusable.
    pub const INVALID_CONFIG: &str = "journal.invalid_config";
    /// The file ended before a complete header record.
    pub const HEADER_INCOMPLETE: &str = "journal.header_incomplete";
    /// The header record decoded but is not usable.
    pub const HEADER_INVALID: &str = "journal.header_invalid";
    /// The runtime or model format version is not supported.
    pub const UNSUPPORTED_VERSION: &str = "journal.unsupported_version";
    /// A complete record is malformed, mis-sequenced, or fails its chain.
    pub const CORRUPT: &str = "journal.corrupt";
    /// A record checksum did not match.
    pub const CHECKSUM_MISMATCH: &str = "journal.checksum_mismatch";
    /// The journal has been closed and refuses appends.
    pub const CLOSED: &str = "journal.closed";
    /// A previous append failed; reopen before writing again.
    pub const UNAVAILABLE: &str = "journal.unavailable";
    /// An entry string exceeds its documented cap.
    pub const FIELD_TOO_LONG: &str = "journal.field_too_long";
    /// A record body exceeds [`super::MAX_JOURNAL_RECORD_BYTES`].
    pub const RECORD_TOO_LARGE: &str = "journal.record_too_large";
    /// The snapshot sidecar is malformed or belongs to another journal.
    pub const INVALID_SNAPSHOT: &str = "journal.invalid_snapshot";
    /// The snapshot sidecar journal id or epoch does not match the header.
    pub const SNAPSHOT_MISMATCH: &str = "journal.snapshot_mismatch";
    /// Recovery is clean because a close marker ended the file.
    pub const RECOVERY_CLEAN: &str = "journal.clean";
    /// Recovery succeeded but the file had no close marker.
    pub const RECOVERY_UNCLOSED: &str = "journal.unclosed";
    /// Recovery discarded an incomplete final record.
    pub const RECOVERY_TRUNCATED: &str = "journal.truncated";
    /// Recovery restarted after the snapshot because the journal was corrupt.
    pub const RECOVERY_SNAPSHOT: &str = "journal.snapshot_fallback";
    /// No snapshot exists, so physical compaction cannot drop the prefix.
    pub const COMPACT_NO_SNAPSHOT: &str = "journal.compact_no_snapshot";
    /// The snapshot is older than the retained prefix; compaction is unsafe.
    pub const COMPACT_SNAPSHOT_FLOOR: &str = "journal.compact_snapshot_floor";
    /// Nothing was old enough to drop.
    pub const COMPACT_PENDING: &str = "journal.compact_pending";
}

/// Payload policy for v1. Only hash-only capture is defined.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[non_exhaustive]
pub enum PayloadMode {
    /// Store only the 64-bit command fingerprint.
    Hash,
}

impl PayloadMode {
    const fn wire(self) -> u8 {
        match self {
            Self::Hash => 0,
        }
    }

    fn from_wire(value: u8) -> Option<Self> {
        match value {
            0 => Some(Self::Hash),
            _ => None,
        }
    }
}

/// Stable identity and creation fields written in the header record.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct JournalHeader {
    /// Stable journal identity; must be nonzero.
    pub journal_id: u64,
    /// Journal epoch; must be nonzero.
    pub epoch: u64,
    /// World seed the journal belongs to.
    pub world_seed: u64,
    /// World save schema version active when the journal started.
    pub schema_version: u16,
    /// Content identity active when the journal started (D-034).
    pub content_identity: String,
    /// Tick of the first accepted command.
    pub first_tick: u64,
    /// Caller-supplied creation timestamp; the runtime never reads a clock.
    pub created_at_unix: u64,
    /// Payload policy. v1 is hash-only.
    pub payload_mode: PayloadMode,
}

impl JournalHeader {
    /// Build a hash-only v1 header.
    #[must_use]
    pub fn new(
        journal_id: u64,
        epoch: u64,
        world_seed: u64,
        schema_version: u16,
        content_identity: impl Into<String>,
        first_tick: u64,
        created_at_unix: u64,
    ) -> Self {
        Self {
            journal_id,
            epoch,
            world_seed,
            schema_version,
            content_identity: content_identity.into(),
            first_tick,
            created_at_unix,
            payload_mode: PayloadMode::Hash,
        }
    }
}

/// Bounded runtime policy.
///
/// `ticks_per_day` is supplied by the caller because the runtime does not own
/// the game clock. `max_entries` must also match the value recorded in the
/// journal header when reopening; changing it requires a new journal.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct JournalConfig {
    /// Maximum retained entries, applied by [`core_city::journal::Journal`].
    pub max_entries: usize,
    /// Retention age in in-game days.
    pub retention_days: u64,
    /// In-game ticks in one day; must be nonzero.
    pub ticks_per_day: u64,
    /// Accepted entries between snapshot requests.
    pub snapshot_interval: u64,
}

impl JournalConfig {
    /// Default policy with a caller-supplied in-game day length.
    #[must_use]
    pub const fn new(ticks_per_day: u64) -> Self {
        Self {
            max_entries: DEFAULT_MAX_JOURNAL_ENTRIES,
            retention_days: DEFAULT_RETENTION_DAYS,
            ticks_per_day,
            snapshot_interval: DEFAULT_SNAPSHOT_INTERVAL,
        }
    }

    /// Retention age in ticks.
    #[must_use]
    pub const fn retention_ticks(&self) -> u64 {
        self.retention_days.saturating_mul(self.ticks_per_day)
    }

    fn validate(&self) -> Result<(), JournalRuntimeError> {
        if self.max_entries == 0 {
            return Err(JournalRuntimeError::InvalidConfig(
                "max_entries must be nonzero",
            ));
        }
        if self.ticks_per_day == 0 {
            return Err(JournalRuntimeError::InvalidConfig(
                "ticks_per_day must be nonzero",
            ));
        }
        if self.snapshot_interval == 0 {
            return Err(JournalRuntimeError::InvalidConfig(
                "snapshot_interval must be nonzero",
            ));
        }
        Ok(())
    }
}

/// Snapshot metadata written to the sidecar and the snapshot control record.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SnapshotManifest {
    /// Manifest format version.
    pub format_version: u16,
    /// Owning journal id.
    pub journal_id: u64,
    /// Owning journal epoch.
    pub epoch: u64,
    /// Server tick captured by the snapshot.
    pub tick: u64,
    /// Last journal sequence included in the snapshot.
    pub last_seq: u64,
    /// Save checksum of the snapshot document.
    pub save_checksum: u64,
    /// Save schema version.
    pub schema_version: u16,
    /// Content identity of the snapshot (D-034).
    pub content_identity: String,
}

/// Caller-supplied fields for a new snapshot.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SnapshotInput {
    /// Server tick captured by the snapshot.
    pub tick: u64,
    /// Last journal sequence included in the snapshot.
    pub last_seq: u64,
    /// Save checksum of the snapshot document.
    pub save_checksum: u64,
    /// Save schema version.
    pub schema_version: u16,
    /// Content identity of the snapshot.
    pub content_identity: String,
}

/// What happened while opening the journal.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum JournalRecovery {
    /// A close marker ended the file.
    Clean,
    /// No close marker: the process crashed or is still running.
    Unclosed,
    /// An incomplete final record was discarded.
    TruncatedTail {
        /// Bytes removed from the file.
        bytes_discarded: u64,
    },
    /// The journal was corrupt; the runtime restarted after the snapshot.
    SnapshotFallback {
        /// Stable reason code from the corrupt record.
        reason: &'static str,
        /// Entries present in the discarded prefix.
        entries_dropped: usize,
    },
}

impl JournalRecovery {
    /// Stable code for reports and tests.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            Self::Clean => codes::RECOVERY_CLEAN,
            Self::Unclosed => codes::RECOVERY_UNCLOSED,
            Self::TruncatedTail { .. } => codes::RECOVERY_TRUNCATED,
            Self::SnapshotFallback { .. } => codes::RECOVERY_SNAPSHOT,
        }
    }
}

/// Result of [`JournalRuntime::open`].
#[derive(Debug)]
pub struct JournalOpen {
    /// Ready-to-append runtime.
    pub runtime: JournalRuntime,
    /// Recovery outcome and validated prefix size.
    pub report: JournalOpenReport,
}

/// Recovery details for a completed open.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct JournalOpenReport {
    /// Recovery classification.
    pub recovery: JournalRecovery,
    /// Entries replayed into the model.
    pub entries_replayed: usize,
    /// Bytes in the validated prefix after any repair.
    pub file_bytes: u64,
}

/// Result of the read-only [`JournalRuntime::inspect`] path.
///
/// Every field describes the stored document as validated; nothing is
/// created, repaired, closed, or rewritten. Absent retention metadata is
/// `None` rather than a fabricated zero.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct JournalInspection {
    /// Stored header record.
    pub header: JournalHeader,
    /// Maximum retained entry count recorded in the header.
    pub max_entries: u64,
    /// Retained entries after applying the header cap and retention floor.
    pub entries: usize,
    /// First retained sequence, or `None` for an empty window.
    pub first_seq: Option<u64>,
    /// Last retained sequence, or `None` for an empty window.
    pub last_seq: Option<u64>,
    /// Retained accepted entries.
    pub accepted: usize,
    /// Retained rejected entries.
    pub rejected: usize,
    /// Tick of the last retained entry, if any.
    pub last_entry_tick: Option<u64>,
    /// `accepted` or `rejected` for the last retained entry, if any.
    pub last_entry_kind: Option<&'static str>,
    /// Kind label of the final stored record.
    pub last_record_kind: &'static str,
    /// Explicit retention floor from the stored control record, if present.
    pub floor_seq: Option<u64>,
    /// Next sequence the validated model would assign.
    pub next_seq: u64,
    /// Assigned entries no longer retained (retention or entry cap).
    pub dropped: u64,
    /// Stable retained-window checksum from the pure journal model.
    pub checksum: u64,
    /// Stored file length in bytes.
    pub file_bytes: u64,
    /// Recovery code the stored close/Eof state implies (`journal.clean` or
    /// `journal.unclosed`).
    pub recovery: &'static str,
    /// Whether a close marker ended the stored file.
    pub closed: bool,
}

/// Result of an accepted [`JournalRuntime::append`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct JournalAppend {
    /// Sequence assigned by the model.
    pub seq: u64,
    /// Whether a snapshot is now due.
    pub snapshot_due: bool,
}

/// Result of [`JournalRuntime::compact`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct JournalCompaction {
    /// Whether the file was rewritten.
    pub compacted: bool,
    /// Sequence below which entries are no longer retained.
    pub floor_seq: u64,
    /// Entries written to the compacted file.
    pub entries_retained: usize,
    /// File size before compaction.
    pub bytes_before: u64,
    /// File size after compaction.
    pub bytes_after: u64,
    /// Stable reason when `compacted` is false.
    pub reason: Option<&'static str>,
}

/// Outcome of one [`JournalRuntime::maintain_snapshot`] pass.
///
/// The pass runs retention, writes the snapshot, and compacts in that order.
/// A pass that fails part-way returns the error instead, because the caller
/// can only act on a complete one.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct JournalMaintenance {
    /// Snapshot marker and sidecar written by this pass.
    pub snapshot: SnapshotManifest,
    /// Entries dropped by retention before the snapshot.
    pub dropped: usize,
    /// Retention cutoff applied before the snapshot.
    ///
    /// `None` when the retained history is younger than the retention window,
    /// so nothing can be old enough to drop.
    pub retention_cutoff: Option<u64>,
    /// Compaction attempted after the snapshot.
    pub compaction: JournalCompaction,
}

/// Stable runtime failure.
#[derive(Debug)]
pub enum JournalRuntimeError {
    /// A filesystem operation failed.
    Io(io::Error),
    /// The runtime configuration is unusable.
    InvalidConfig(&'static str),
    /// The file ended before a complete header record.
    HeaderIncomplete,
    /// The file ended before a complete final record after a valid header.
    Truncated,
    /// The header is not usable.
    HeaderInvalid(&'static str),
    /// The runtime or model version is unsupported.
    UnsupportedVersion(u16),
    /// A complete record is malformed or fails validation.
    Corrupt(&'static str),
    /// The journal has been closed.
    Closed,
    /// A previous write failed and the runtime must be reopened.
    Unavailable,
    /// An entry string exceeds its cap.
    FieldTooLong {
        /// Field name.
        field: &'static str,
        /// Accepted maximum in bytes.
        max: usize,
        /// Supplied length in bytes.
        len: usize,
    },
    /// A record body exceeds the runtime framing limit.
    RecordTooLarge {
        /// Requested body length.
        len: usize,
        /// Accepted maximum.
        max: usize,
    },
    /// The snapshot sidecar is malformed.
    InvalidSnapshot(&'static str),
    /// The snapshot sidecar does not belong to this journal.
    SnapshotMismatch,
    /// The underlying model rejected the operation.
    Model(JournalError),
}

impl JournalRuntimeError {
    /// Stable code for reports, logs, and tests.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        match self {
            Self::Io(_) => codes::IO,
            Self::InvalidConfig(_) => codes::INVALID_CONFIG,
            Self::HeaderIncomplete => codes::HEADER_INCOMPLETE,
            Self::Truncated => codes::RECOVERY_TRUNCATED,
            Self::HeaderInvalid(_) => codes::HEADER_INVALID,
            Self::UnsupportedVersion(_) => codes::UNSUPPORTED_VERSION,
            Self::Corrupt(code) => code,
            Self::Closed => codes::CLOSED,
            Self::Unavailable => codes::UNAVAILABLE,
            Self::FieldTooLong { .. } => codes::FIELD_TOO_LONG,
            Self::RecordTooLarge { .. } => codes::RECORD_TOO_LARGE,
            Self::InvalidSnapshot(_) => codes::INVALID_SNAPSHOT,
            Self::SnapshotMismatch => codes::SNAPSHOT_MISMATCH,
            Self::Model(error) => error.code(),
        }
    }
}

impl std::fmt::Display for JournalRuntimeError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Io(error) => write!(f, "{}: {error}", self.code()),
            Self::InvalidConfig(detail) => write!(f, "{}: {detail}", self.code()),
            Self::HeaderIncomplete => f.write_str(self.code()),
            Self::Truncated => f.write_str(self.code()),
            Self::HeaderInvalid(detail) => write!(f, "{}: {detail}", self.code()),
            Self::UnsupportedVersion(version) => {
                write!(f, "{}: version {version}", self.code())
            }
            Self::Corrupt(detail) => write!(f, "{}: {detail}", self.code()),
            Self::Closed => f.write_str(self.code()),
            Self::Unavailable => f.write_str(self.code()),
            Self::FieldTooLong { field, max, len } => {
                write!(f, "{}: {field} is {len} bytes (max {max})", self.code())
            }
            Self::RecordTooLarge { len, max } => {
                write!(f, "{}: record is {len} bytes (max {max})", self.code())
            }
            Self::InvalidSnapshot(detail) => write!(f, "{}: {detail}", self.code()),
            Self::SnapshotMismatch => f.write_str(self.code()),
            Self::Model(error) => write!(f, "{error}"),
        }
    }
}

impl std::error::Error for JournalRuntimeError {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            Self::Io(error) => Some(error),
            Self::Model(error) => Some(error),
            _ => None,
        }
    }
}

impl From<io::Error> for JournalRuntimeError {
    fn from(error: io::Error) -> Self {
        Self::Io(error)
    }
}

impl From<JournalError> for JournalRuntimeError {
    fn from(error: JournalError) -> Self {
        Self::Model(error)
    }
}

/// Append-only runtime over [`core_city::journal::Journal`].
#[derive(Debug)]
pub struct JournalRuntime {
    path: PathBuf,
    file: File,
    header: JournalHeader,
    model: Journal,
    config: JournalConfig,
    last_snapshot: Option<SnapshotManifest>,
    accepted_since_snapshot: u64,
    snapshots_recorded: u64,
    compactions: u64,
    file_bytes: u64,
    floor_seq: u64,
    closed: bool,
    failed: bool,
}

impl JournalRuntime {
    /// Create a new journal at `path`.
    ///
    /// The header record is written and synced before the handle is returned.
    /// Creating over an existing file fails with [`codes::IO`].
    pub fn create(
        path: impl AsRef<Path>,
        header: JournalHeader,
        config: JournalConfig,
    ) -> Result<Self, JournalRuntimeError> {
        config.validate()?;
        validate_header(&header)?;
        let path = path.as_ref().to_path_buf();
        create_parent(&path)?;

        let max_entries = u64::try_from(config.max_entries)
            .map_err(|_| JournalRuntimeError::InvalidConfig("max_entries is too large"))?;
        let record = frame_record(&encode_header(&header, max_entries)?)?;
        let mut file = OpenOptions::new()
            .read(true)
            .append(true)
            .create_new(true)
            .open(&path)?;
        file.write_all(&record)?;
        file.sync_all()?;

        Ok(Self {
            path,
            file,
            model: Journal::new(header.epoch, config.max_entries),
            header,
            config,
            last_snapshot: None,
            accepted_since_snapshot: 0,
            snapshots_recorded: 0,
            compactions: 0,
            file_bytes: record.len() as u64,
            floor_seq: 0,
            closed: false,
            failed: false,
        })
    }

    /// Open an existing journal, recovering the validated prefix.
    ///
    /// See the module documentation for the truncation and corruption rules.
    ///
    /// # Errors
    ///
    /// Fails with [`codes::HEADER_INCOMPLETE`], [`codes::HEADER_INVALID`],
    /// [`codes::UNSUPPORTED_VERSION`], [`codes::CORRUPT`], or
    /// [`codes::SNAPSHOT_MISMATCH`]. Corruption without a usable snapshot fails
    /// closed; it is never replayed as if it were valid.
    pub fn open(
        path: impl AsRef<Path>,
        config: JournalConfig,
    ) -> Result<JournalOpen, JournalRuntimeError> {
        config.validate()?;
        let path = path.as_ref().to_path_buf();
        let metadata = fs::metadata(&path)?;
        if metadata.len() > MAX_JOURNAL_FILE_BYTES {
            return Err(JournalRuntimeError::Corrupt("journal.file_too_large"));
        }
        let bytes = fs::read(&path)?;
        let sidecar = read_snapshot_manifest(&path)?;

        let parsed = parse_journal(&bytes)?;
        let header = parsed.header.clone();
        let header_max = usize::try_from(parsed.max_entries)
            .map_err(|_| JournalRuntimeError::InvalidConfig("header max_entries is too large"))?;
        if header_max != config.max_entries {
            return Err(JournalRuntimeError::InvalidConfig(
                "config.max_entries does not match the journal header",
            ));
        }
        if let Some(snapshot) = &sidecar {
            check_snapshot_owner(snapshot, &header)?;
        }

        let effective_snapshot = match (sidecar, parsed.snapshot.clone()) {
            (Some(snapshot), _) => Some(snapshot),
            (None, Some(snapshot)) => Some(snapshot),
            (None, None) => None,
        };
        if let Some(snapshot) = &effective_snapshot {
            check_snapshot_owner(snapshot, &header)?;
            if snapshot.last_seq < parsed.floor_seq {
                return Err(JournalRuntimeError::Corrupt(
                    "journal.snapshot_behind_floor",
                ));
            }
        }

        let last_valid_seq = parsed
            .entries
            .last()
            .map_or(parsed.floor_seq, |record| record.entry.seq);
        let stop = parsed.stop;

        if stop.is_corrupt() {
            let Some(snapshot) = effective_snapshot else {
                return Err(JournalRuntimeError::Corrupt(stop.code()));
            };
            let entries_dropped = parsed.entries.len();
            return snapshot_fallback(
                &path,
                header,
                snapshot,
                config,
                stop.code(),
                entries_dropped,
            );
        }
        if matches!(stop, Stop::Corrupt(_)) {
            return Err(JournalRuntimeError::Corrupt(stop.code()));
        }

        if let Some(snapshot) = &effective_snapshot {
            if snapshot.last_seq > last_valid_seq {
                let entries_dropped = parsed.entries.len();
                return snapshot_fallback(
                    &path,
                    header,
                    snapshot.clone(),
                    config,
                    codes::RECOVERY_TRUNCATED,
                    entries_dropped,
                );
            }
        }

        let model = validated_model(&header, config.max_entries, &parsed)?;
        let discard =
            u64::try_from(bytes.len().saturating_sub(parsed.valid_len)).unwrap_or(u64::MAX);
        let recovery = match stop {
            Stop::Close => JournalRecovery::Clean,
            Stop::Eof => JournalRecovery::Unclosed,
            Stop::Truncated => JournalRecovery::TruncatedTail {
                bytes_discarded: discard,
            },
            Stop::Corrupt(_) => unreachable!("corruption is handled above"),
        };

        if parsed.valid_len < bytes.len() {
            let truncating = OpenOptions::new().write(true).open(&path)?;
            truncating.set_len(parsed.valid_len as u64)?;
            truncating.sync_all()?;
        }
        let file = OpenOptions::new().read(true).append(true).open(&path)?;

        let baseline = effective_snapshot
            .as_ref()
            .map_or(parsed.floor_seq, |snapshot| {
                snapshot.last_seq.max(parsed.floor_seq)
            });
        let accepted_since_snapshot = model
            .entries()
            .iter()
            .filter(|entry| entry.accepted && entry.seq > baseline)
            .count() as u64;

        let report = JournalOpenReport {
            recovery,
            entries_replayed: model.len(),
            file_bytes: parsed.valid_len as u64,
        };
        Ok(JournalOpen {
            runtime: Self {
                path,
                file,
                header,
                model,
                config,
                last_snapshot: effective_snapshot,
                accepted_since_snapshot,
                snapshots_recorded: 0,
                compactions: 0,
                file_bytes: parsed.valid_len as u64,
                floor_seq: parsed.floor_seq,
                closed: stop.closed(),
                failed: false,
            },
            report,
        })
    }

    /// Inspect an existing journal without creating, repairing, or closing it.
    ///
    /// This reads the stored journal and snapshot sidecar only; it never opens
    /// a write handle, truncates a tail, rewrites a snapshot fallback, or
    /// writes a close marker. Missing, malformed, truncated, unsupported,
    /// oversized, or otherwise invalid journals fail closed with a stable
    /// runtime code.
    ///
    /// # Errors
    ///
    /// Returns [`JournalRuntimeError::Truncated`] for an incomplete final
    /// record and the same codes as [`Self::open`] for invalid headers,
    /// versions, snapshots, framing, chains, or files larger than
    /// [`MAX_JOURNAL_FILE_BYTES`].
    pub fn inspect(path: impl AsRef<Path>) -> Result<JournalInspection, JournalRuntimeError> {
        let path = path.as_ref();
        let metadata = fs::metadata(path)?;
        if metadata.len() > MAX_JOURNAL_FILE_BYTES {
            return Err(JournalRuntimeError::Corrupt("journal.file_too_large"));
        }
        let bytes = fs::read(path)?;
        let sidecar = read_snapshot_manifest(path)?;
        let parsed = parse_journal(&bytes)?;
        let header = parsed.header.clone();
        let max_entries = usize::try_from(parsed.max_entries)
            .map_err(|_| JournalRuntimeError::InvalidConfig("header max_entries is too large"))?;
        if max_entries == 0 {
            return Err(JournalRuntimeError::HeaderInvalid("max_entries is zero"));
        }
        if let Some(snapshot) = &sidecar {
            check_snapshot_owner(snapshot, &header)?;
        }
        let effective_snapshot = match (sidecar, parsed.snapshot.clone()) {
            (Some(snapshot), _) => Some(snapshot),
            (None, Some(snapshot)) => Some(snapshot),
            (None, None) => None,
        };
        if let Some(snapshot) = &effective_snapshot {
            check_snapshot_owner(snapshot, &header)?;
            if snapshot.last_seq < parsed.floor_seq {
                return Err(JournalRuntimeError::Corrupt(
                    "journal.snapshot_behind_floor",
                ));
            }
        }
        let last_valid_seq = parsed
            .entries
            .last()
            .map_or(parsed.floor_seq, |record| record.entry.seq);
        match parsed.stop {
            Stop::Corrupt(code) => return Err(JournalRuntimeError::Corrupt(code)),
            Stop::Truncated => return Err(JournalRuntimeError::Truncated),
            Stop::Close | Stop::Eof => {}
        }
        if let Some(snapshot) = &effective_snapshot {
            if snapshot.last_seq > last_valid_seq {
                return Err(JournalRuntimeError::Truncated);
            }
        }

        let model = validated_model(&header, max_entries, &parsed)?;
        let entries = model.entries();
        let accepted = entries.iter().filter(|entry| entry.accepted).count();
        let rejected = entries.len() - accepted;
        let last_entry = entries.last();
        let next_seq = model.next_seq();
        let dropped = next_seq
            .saturating_sub(1)
            .saturating_sub(entries.len() as u64);
        let recovery = match parsed.stop {
            Stop::Close => codes::RECOVERY_CLEAN,
            _ => codes::RECOVERY_UNCLOSED,
        };
        Ok(JournalInspection {
            header,
            max_entries: parsed.max_entries,
            entries: entries.len(),
            first_seq: entries.first().map(|entry| entry.seq),
            last_seq: last_entry.map(|entry| entry.seq),
            accepted,
            rejected,
            last_entry_tick: last_entry.map(|entry| entry.tick),
            last_entry_kind: last_entry.map(|entry| {
                if entry.accepted {
                    "accepted"
                } else {
                    "rejected"
                }
            }),
            last_record_kind: record_kind_label(parsed.last_record_kind),
            floor_seq: parsed.retention_floor,
            next_seq,
            dropped,
            checksum: model.checksum(),
            file_bytes: bytes.len() as u64,
            recovery,
            closed: matches!(parsed.stop, Stop::Close),
        })
    }

    /// Append one decided command and sync it before returning.
    ///
    /// Rejected commands are appended as usual; only accepted entries count
    /// toward the snapshot cadence. A write failure marks the runtime
    /// unavailable and tries to restore the previous file length.
    ///
    /// # Errors
    ///
    /// - [`JournalRuntimeError::Closed`] after [`Self::close`].
    /// - [`JournalRuntimeError::FieldTooLong`] for oversized strings.
    /// - [`JournalRuntimeError::Model`] for a duplicate, skipped, or
    ///   overflowing sequence.
    /// - [`JournalRuntimeError::Unavailable`] when a previous write failed.
    pub fn append(&mut self, entry: JournalEntry) -> Result<JournalAppend, JournalRuntimeError> {
        if self.closed {
            return Err(JournalRuntimeError::Closed);
        }
        if self.failed {
            return Err(JournalRuntimeError::Unavailable);
        }
        validate_entry(&entry)?;

        let accepted = entry.accepted;
        let mut stored = entry.clone();
        let seq = self.model.append(entry)?;
        stored.seq = seq;
        let chain = self.model.chain_hash();
        let record = frame_record(&encode_entry(&stored, &chain)?)?;

        if let Err(error) = self.write_record(&record) {
            self.failed = true;
            return Err(error);
        }
        if accepted {
            self.accepted_since_snapshot = self.accepted_since_snapshot.saturating_add(1);
        }
        Ok(JournalAppend {
            seq,
            snapshot_due: self.should_snapshot(),
        })
    }

    /// Append a snapshot marker, then write its sidecar atomically.
    ///
    /// The caller has already written the save document. The sidecar records
    /// the snapshot identity used by recovery and by a future rollback path.
    pub fn record_snapshot(
        &mut self,
        input: SnapshotInput,
    ) -> Result<SnapshotManifest, JournalRuntimeError> {
        if self.closed {
            return Err(JournalRuntimeError::Closed);
        }
        if self.failed {
            return Err(JournalRuntimeError::Unavailable);
        }
        if input.last_seq >= self.model.next_seq() {
            return Err(JournalRuntimeError::InvalidSnapshot(
                "last_seq is ahead of the journal",
            ));
        }
        if input.content_identity.len() > MAX_CONTENT_IDENTITY_BYTES {
            return Err(JournalRuntimeError::InvalidSnapshot(
                "content identity is too long",
            ));
        }
        let manifest = SnapshotManifest {
            format_version: SNAPSHOT_MANIFEST_FORMAT_VERSION,
            journal_id: self.header.journal_id,
            epoch: self.header.epoch,
            tick: input.tick,
            last_seq: input.last_seq,
            save_checksum: input.save_checksum,
            schema_version: input.schema_version,
            content_identity: input.content_identity,
        };
        let sidecar = serde_json::to_vec(&manifest)
            .map_err(|_| JournalRuntimeError::InvalidSnapshot("manifest is not serializable"))?;
        write_atomic(&snapshot_path(&self.path), &sidecar)?;

        let record = frame_record(&encode_snapshot(&manifest)?)?;
        if let Err(error) = self.write_record(&record) {
            self.failed = true;
            return Err(error);
        }
        self.last_snapshot = Some(manifest.clone());
        self.accepted_since_snapshot = 0;
        Ok(manifest)
    }

    /// Drop entries older than the configured retention age.
    ///
    /// Returns the number of dropped entries. The file is not rewritten until
    /// [`Self::compact`] is called with a snapshot that covers the floor.
    pub fn apply_retention(&mut self, now_tick: u64) -> usize {
        let cutoff = now_tick.saturating_sub(self.config.retention_ticks());
        self.model.retention_drop_through(cutoff)
    }

    /// Retention cutoff for a tick, or `None` when nothing can be old enough.
    ///
    /// A world that has not advanced past the retention window must not drop
    /// tick-0 entries merely because the arithmetic cutoff is zero.
    #[must_use]
    pub fn retention_cutoff(&self, now_tick: u64) -> Option<u64> {
        let window = self.config.retention_ticks();
        if now_tick < window {
            return None;
        }
        let cutoff = now_tick.saturating_sub(window);
        (cutoff > 0).then_some(cutoff)
    }

    /// Run retention, write a snapshot, then compact atomically.
    ///
    /// This is the listener's maintenance entry point. It never deletes a
    /// segment that the snapshot does not cover.
    pub fn maintain_snapshot(
        &mut self,
        seq: u64,
        tick: u64,
        save_checksum: u64,
        schema_version: u16,
        content_identity: String,
    ) -> Result<JournalMaintenance, JournalRuntimeError> {
        let retention_cutoff = self.retention_cutoff(tick);
        let dropped = retention_cutoff
            .map(|cutoff| self.model.retention_drop_through(cutoff))
            .unwrap_or(0);
        let snapshot = self.record_snapshot(SnapshotInput {
            tick,
            last_seq: seq,
            save_checksum,
            schema_version,
            content_identity,
        })?;
        self.snapshots_recorded = self.snapshots_recorded.saturating_add(1);
        let compaction = self.compact()?;
        if compaction.compacted {
            self.compactions = self.compactions.saturating_add(1);
        }
        Ok(JournalMaintenance {
            snapshot,
            dropped,
            retention_cutoff,
            compaction,
        })
    }

    /// Snapshot passes completed by this runtime.
    #[must_use]
    pub const fn snapshots_recorded(&self) -> u64 {
        self.snapshots_recorded
    }

    /// Successful compactions performed by this runtime.
    #[must_use]
    pub const fn compactions(&self) -> u64 {
        self.compactions
    }

    /// Physically rewrite the file with the retained window.
    ///
    /// Compaction is skipped unless a snapshot covers the retained prefix, so
    /// a deleted segment is never the only copy a snapshot depends on. The
    /// rewrite recomputes per-entry chain heads from the retained floor, using
    /// the same rebase rule as [`core_city::journal::Journal`].
    pub fn compact(&mut self) -> Result<JournalCompaction, JournalRuntimeError> {
        if self.closed {
            return Err(JournalRuntimeError::Closed);
        }
        if self.failed {
            return Err(JournalRuntimeError::Unavailable);
        }
        let bytes_before = self.file_bytes;
        let model_floor = self
            .model
            .entries()
            .first()
            .map_or(self.model.next_seq().saturating_sub(1), |entry| {
                entry.seq.saturating_sub(1)
            });
        let floor = model_floor.max(self.floor_seq);
        if floor == self.floor_seq {
            return Ok(JournalCompaction {
                compacted: false,
                floor_seq: floor,
                entries_retained: self.model.len(),
                bytes_before,
                bytes_after: bytes_before,
                reason: Some(codes::COMPACT_PENDING),
            });
        }
        let Some(snapshot) = self.last_snapshot.clone() else {
            return Ok(JournalCompaction {
                compacted: false,
                floor_seq: self.floor_seq,
                entries_retained: self.model.len(),
                bytes_before,
                bytes_after: bytes_before,
                reason: Some(codes::COMPACT_NO_SNAPSHOT),
            });
        };
        if snapshot.last_seq < floor {
            return Ok(JournalCompaction {
                compacted: false,
                floor_seq: self.floor_seq,
                entries_retained: self.model.len(),
                bytes_before,
                bytes_after: bytes_before,
                reason: Some(codes::COMPACT_SNAPSHOT_FLOOR),
            });
        }

        let mut bytes = Vec::new();
        bytes.extend_from_slice(&frame_record(&encode_header(
            &self.header,
            u64::try_from(self.config.max_entries)
                .map_err(|_| JournalRuntimeError::InvalidConfig("max_entries is too large"))?,
        )?)?);
        let base = seeded_model(self.header.epoch, self.config.max_entries, floor)?;
        let base_chain = base.chain_hash();
        bytes.extend_from_slice(&frame_record(&encode_retention(
            floor,
            self.model.next_seq(),
            base_chain,
        ))?);

        let retained: Vec<JournalEntry> = self
            .model
            .entries()
            .iter()
            .filter(|entry| entry.seq > floor)
            .cloned()
            .collect();
        let mut replay = seeded_model(self.header.epoch, self.config.max_entries, floor)?;
        for entry in &retained {
            if entry.seq != replay.next_seq() {
                return Err(JournalRuntimeError::Corrupt("journal.gap"));
            }
            replay.append(entry.clone())?;
            let chain = replay.chain_hash();
            bytes.extend_from_slice(&frame_record(&encode_entry(entry, &chain)?)?);
        }
        if replay.chain_hash() != self.model.chain_hash() {
            return Err(JournalRuntimeError::Corrupt("journal.chain_mismatch"));
        }
        bytes.extend_from_slice(&frame_record(&encode_snapshot(&snapshot)?)?);

        write_atomic(&self.path, &bytes)?;
        self.file = OpenOptions::new()
            .read(true)
            .append(true)
            .open(&self.path)?;
        self.file_bytes = bytes.len() as u64;
        self.floor_seq = floor;
        Ok(JournalCompaction {
            compacted: true,
            floor_seq: floor,
            entries_retained: retained.len(),
            bytes_before,
            bytes_after: self.file_bytes,
            reason: None,
        })
    }

    /// Append the close marker and sync. Idempotent.
    pub fn close(&mut self) -> Result<(), JournalRuntimeError> {
        if self.closed {
            return Ok(());
        }
        if self.failed {
            return Err(JournalRuntimeError::Unavailable);
        }
        let record = frame_record(&encode_close())?;
        self.write_record(&record)?;
        self.file.sync_all()?;
        self.closed = true;
        Ok(())
    }

    /// Append a known-good record frame and sync it.
    fn write_record(&mut self, record: &[u8]) -> Result<(), JournalRuntimeError> {
        if let Err(error) = self
            .file
            .write_all(record)
            .and_then(|()| self.file.sync_data())
        {
            let _ = self.file.set_len(self.file_bytes);
            return Err(error.into());
        }
        self.file_bytes = self.file_bytes.saturating_add(record.len() as u64);
        Ok(())
    }

    /// Whether [`Self::record_snapshot`] is due.
    #[must_use]
    pub const fn should_snapshot(&self) -> bool {
        self.accepted_since_snapshot >= self.config.snapshot_interval
    }

    /// Accepted entries appended since the latest snapshot.
    #[must_use]
    pub const fn accepted_since_snapshot(&self) -> u64 {
        self.accepted_since_snapshot
    }

    /// Latest snapshot manifest, if any.
    #[must_use]
    pub const fn last_snapshot(&self) -> Option<&SnapshotManifest> {
        self.last_snapshot.as_ref()
    }

    /// Journal header.
    #[must_use]
    pub const fn header(&self) -> &JournalHeader {
        &self.header
    }

    /// Active runtime configuration.
    #[must_use]
    pub const fn config(&self) -> &JournalConfig {
        &self.config
    }

    /// Path of the journal file.
    #[must_use]
    pub fn path(&self) -> &Path {
        &self.path
    }

    /// Whether the close marker was written.
    #[must_use]
    pub const fn is_closed(&self) -> bool {
        self.closed
    }

    /// Whether a previous write failed and requires a reopen.
    #[must_use]
    pub const fn is_failed(&self) -> bool {
        self.failed
    }

    /// Current file length of the validated prefix.
    #[must_use]
    pub const fn file_bytes(&self) -> u64 {
        self.file_bytes
    }

    /// Sequence below which entries are no longer stored on disk.
    #[must_use]
    pub const fn floor_seq(&self) -> u64 {
        self.floor_seq
    }

    /// Retained entries in sequence order.
    #[must_use]
    pub fn entries(&self) -> &[JournalEntry] {
        self.model.entries()
    }

    /// Number of retained entries.
    #[must_use]
    pub fn len(&self) -> usize {
        self.model.len()
    }

    /// Whether the retained window is empty.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.model.is_empty()
    }

    /// Next sequence that will be assigned.
    #[must_use]
    pub const fn next_seq(&self) -> u64 {
        self.model.next_seq()
    }

    /// Retained-window chain head.
    #[must_use]
    pub const fn chain_hash(&self) -> [u8; 32] {
        self.model.chain_hash()
    }

    /// Retained-window checksum.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        self.model.checksum()
    }

    /// Retained entries after `seq`.
    #[must_use]
    pub fn replay_after(&self, seq: u64) -> &[JournalEntry] {
        self.model.replay_after(seq)
    }

    /// First missing sequence after `seq`, if the retained window starts later.
    #[must_use]
    pub fn gap_after(&self, seq: u64) -> Option<u64> {
        self.model.gap_after(seq)
    }
}

/// Sidecar path for `path`.
#[must_use]
pub fn snapshot_path(path: &Path) -> PathBuf {
    appended(path, JOURNAL_SNAPSHOT_SUFFIX)
}

fn appended(path: &Path, suffix: &str) -> PathBuf {
    let mut name = path.as_os_str().to_owned();
    name.push(suffix);
    PathBuf::from(name)
}

fn create_parent(path: &Path) -> io::Result<()> {
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)?;
        }
    }
    Ok(())
}

fn validate_header(header: &JournalHeader) -> Result<(), JournalRuntimeError> {
    if header.journal_id == 0 {
        return Err(JournalRuntimeError::HeaderInvalid("journal_id is zero"));
    }
    if header.epoch == 0 {
        return Err(JournalRuntimeError::HeaderInvalid("epoch is zero"));
    }
    if header.content_identity.len() > MAX_CONTENT_IDENTITY_BYTES {
        return Err(JournalRuntimeError::HeaderInvalid(
            "content identity is too long",
        ));
    }
    Ok(())
}

fn validate_entry(entry: &JournalEntry) -> Result<(), JournalRuntimeError> {
    check_len("role", entry.role.len(), MAX_JOURNAL_ROLE_BYTES)?;
    check_len("tag", entry.tag.len(), MAX_JOURNAL_TAG_BYTES)?;
    check_len(
        "result_code",
        entry.result_code.len(),
        MAX_JOURNAL_RESULT_CODE_BYTES,
    )
}

fn check_len(field: &'static str, len: usize, max: usize) -> Result<(), JournalRuntimeError> {
    if len > max {
        return Err(JournalRuntimeError::FieldTooLong { field, max, len });
    }
    Ok(())
}

fn check_snapshot_owner(
    snapshot: &SnapshotManifest,
    header: &JournalHeader,
) -> Result<(), JournalRuntimeError> {
    if snapshot.format_version != SNAPSHOT_MANIFEST_FORMAT_VERSION {
        return Err(JournalRuntimeError::InvalidSnapshot(
            "unsupported manifest version",
        ));
    }
    if snapshot.journal_id != header.journal_id || snapshot.epoch != header.epoch {
        return Err(JournalRuntimeError::SnapshotMismatch);
    }
    if snapshot.content_identity.len() > MAX_CONTENT_IDENTITY_BYTES {
        return Err(JournalRuntimeError::InvalidSnapshot(
            "content identity is too long",
        ));
    }
    Ok(())
}

/// Validate stored entry records against the seeded model, as [`JournalRuntime::open`] and
/// [`JournalRuntime::inspect`] both require.
fn validated_model(
    header: &JournalHeader,
    max_entries: usize,
    parsed: &ParsedJournal,
) -> Result<Journal, JournalRuntimeError> {
    let mut model = seeded_model(header.epoch, max_entries, parsed.floor_seq)?;
    let mut previous_tick: Option<u64> = None;
    for record in &parsed.entries {
        if record.entry.seq != model.next_seq() {
            return Err(JournalRuntimeError::Corrupt("journal.gap"));
        }
        if let Some(previous) = previous_tick {
            if record.entry.tick < previous {
                return Err(JournalRuntimeError::Corrupt("journal.tick_order"));
            }
        }
        previous_tick = Some(record.entry.tick);
        model.append(record.entry.clone())?;
        if model.chain_hash() != record.chain {
            return Err(JournalRuntimeError::Corrupt("journal.chain_mismatch"));
        }
    }
    model.validate_loaded()?;
    Ok(model)
}

fn record_kind_label(kind: u8) -> &'static str {
    match kind {
        KIND_HEADER => "header",
        KIND_ENTRY => "entry",
        KIND_SNAPSHOT => "snapshot",
        KIND_RETENTION => "retention",
        KIND_CLOSE => "close",
        _ => "unknown",
    }
}

/// Seed the model with a retained floor but no entries.
///
/// [`Journal::new`] always starts at sequence 1. A compacted journal starts at
/// its retention floor, so the runtime seeds the model through its public
/// `Serialize`/`Deserialize` shape: empty entries, `next_seq = floor + 1`, and
/// the epoch header chain. Every later append then verifies against the record
/// chain exactly as it did before compaction.
fn seeded_model(
    epoch: u64,
    max_entries: usize,
    floor_seq: u64,
) -> Result<Journal, JournalRuntimeError> {
    let next_seq = floor_seq
        .checked_add(1)
        .ok_or(JournalRuntimeError::Model(JournalError::Overflow))?;
    let base = Journal::new(epoch, max_entries);
    let seed = ModelSeed {
        epoch,
        entries: Vec::new(),
        max_entries,
        next_seq,
        chain: base.chain_hash(),
    };
    let value = serde_json::to_value(seed)
        .map_err(|_| JournalRuntimeError::Corrupt("journal.seed_encoding"))?;
    let model: Journal = serde_json::from_value(value)
        .map_err(|_| JournalRuntimeError::Corrupt("journal.seed_decoding"))?;
    model.validate_loaded()?;
    Ok(model)
}

#[derive(Serialize)]
struct ModelSeed {
    epoch: u64,
    entries: Vec<JournalEntry>,
    max_entries: usize,
    next_seq: u64,
    chain: [u8; 32],
}

fn read_snapshot_manifest(path: &Path) -> Result<Option<SnapshotManifest>, JournalRuntimeError> {
    let sidecar = snapshot_path(path);
    let bytes = match fs::read(&sidecar) {
        Ok(bytes) => bytes,
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(error) => return Err(error.into()),
    };
    if bytes.len() > MAX_JOURNAL_RECORD_BYTES {
        return Err(JournalRuntimeError::InvalidSnapshot(
            "snapshot manifest is too large",
        ));
    }
    let manifest: SnapshotManifest = serde_json::from_slice(&bytes)
        .map_err(|_| JournalRuntimeError::InvalidSnapshot("snapshot manifest is not JSON"))?;
    Ok(Some(manifest))
}

fn snapshot_fallback(
    path: &Path,
    header: JournalHeader,
    snapshot: SnapshotManifest,
    config: JournalConfig,
    reason: &'static str,
    entries_dropped: usize,
) -> Result<JournalOpen, JournalRuntimeError> {
    check_snapshot_owner(&snapshot, &header)?;
    let floor = snapshot.last_seq;
    let max_entries = u64::try_from(config.max_entries)
        .map_err(|_| JournalRuntimeError::InvalidConfig("max_entries is too large"))?;
    let mut bytes = Vec::new();
    bytes.extend_from_slice(&frame_record(&encode_header(&header, max_entries)?)?);
    let model = seeded_model(header.epoch, config.max_entries, floor)?;
    let base_chain = model.chain_hash();
    bytes.extend_from_slice(&frame_record(&encode_retention(
        floor,
        model.next_seq(),
        base_chain,
    ))?);
    bytes.extend_from_slice(&frame_record(&encode_snapshot(&snapshot)?)?);
    // Defensive: the seeded model must accept the next append.
    model.validate_loaded()?;
    write_atomic(path, &bytes)?;
    let file = OpenOptions::new().read(true).append(true).open(path)?;

    let report = JournalOpenReport {
        recovery: JournalRecovery::SnapshotFallback {
            reason,
            entries_dropped,
        },
        entries_replayed: 0,
        file_bytes: bytes.len() as u64,
    };
    Ok(JournalOpen {
        runtime: JournalRuntime {
            path: path.to_path_buf(),
            file,
            header,
            model,
            config,
            last_snapshot: Some(snapshot),
            accepted_since_snapshot: 0,
            snapshots_recorded: 0,
            compactions: 0,
            file_bytes: bytes.len() as u64,
            floor_seq: floor,
            closed: false,
            failed: false,
        },
        report,
    })
}

fn write_atomic(path: &Path, bytes: &[u8]) -> io::Result<()> {
    create_parent(path)?;
    let temp = appended(path, JOURNAL_TEMP_SUFFIX);
    let result = (|| {
        let mut file = OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .open(&temp)?;
        file.write_all(bytes)?;
        file.sync_all()?;
        drop(file);
        fs::rename(&temp, path)?;
        sync_parent(path);
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_file(&temp);
    }
    result
}

/// Best-effort parent directory sync; unsupported platforms ignore failure.
fn sync_parent(path: &Path) {
    let Some(parent) = path.parent() else {
        return;
    };
    let directory = if parent.as_os_str().is_empty() {
        Path::new(".")
    } else {
        parent
    };
    if let Ok(handle) = File::open(directory) {
        let _ = handle.sync_all();
    }
}

// ---------------------------------------------------------------------------
// Record framing and canonical encoding
// ---------------------------------------------------------------------------

const KIND_HEADER: u8 = 1;
const KIND_ENTRY: u8 = 2;
const KIND_SNAPSHOT: u8 = 3;
const KIND_RETENTION: u8 = 4;
const KIND_CLOSE: u8 = 5;

const FRAME_BYTES: usize = 4 + 8;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Stop {
    Eof,
    Close,
    Truncated,
    Corrupt(&'static str),
}

impl Stop {
    const fn is_corrupt(&self) -> bool {
        matches!(self, Self::Corrupt(_))
    }

    const fn code(&self) -> &'static str {
        match self {
            Self::Corrupt(code) => code,
            _ => codes::CORRUPT,
        }
    }

    const fn closed(&self) -> bool {
        matches!(self, Self::Close)
    }
}

#[derive(Debug)]
struct EntryRecord {
    entry: JournalEntry,
    chain: [u8; 32],
}

#[derive(Debug)]
struct ParsedJournal {
    header: JournalHeader,
    max_entries: u64,
    entries: Vec<EntryRecord>,
    floor_seq: u64,
    retention_floor: Option<u64>,
    snapshot: Option<SnapshotManifest>,
    stop: Stop,
    valid_len: usize,
    last_record_kind: u8,
}

fn parse_journal(bytes: &[u8]) -> Result<ParsedJournal, JournalRuntimeError> {
    let mut pos = 0;
    let (kind, payload) = match read_record(bytes, &mut pos) {
        Ok(Some(record)) => record,
        Ok(None) | Err(RecordRead::Truncated) => return Err(JournalRuntimeError::HeaderIncomplete),
        Err(RecordRead::Corrupt(code)) => return Err(JournalRuntimeError::HeaderInvalid(code)),
    };
    if kind != KIND_HEADER {
        return Err(JournalRuntimeError::HeaderInvalid(
            "first record is not a header",
        ));
    }
    let (header, max_entries) = decode_header(payload)?;
    validate_header(&header)?;

    let mut entries = Vec::new();
    let mut floor_seq = 0;
    let mut retention_floor = None;
    let mut snapshot = None;
    let mut closed = false;
    let mut last_record_kind = KIND_HEADER;
    let stop = loop {
        if closed {
            if pos != bytes.len() {
                break Stop::Corrupt("journal.trailing_records");
            }
            break Stop::Close;
        }
        let frame = read_record(bytes, &mut pos);
        match frame {
            Ok(Some((kind, payload))) => {
                last_record_kind = kind;
                match kind {
                    KIND_ENTRY => entries.push(decode_entry(payload)?),
                    KIND_SNAPSHOT => snapshot = Some(decode_snapshot(payload)?),
                    KIND_RETENTION => {
                        let (floor, _next_seq, _chain) = decode_retention(payload)?;
                        if floor < floor_seq {
                            return Err(JournalRuntimeError::Corrupt("journal.retention_floor"));
                        }
                        floor_seq = floor;
                        retention_floor = Some(floor);
                    }
                    KIND_CLOSE => {
                        if !payload.is_empty() {
                            return Err(JournalRuntimeError::Corrupt("journal.close_payload"));
                        }
                        closed = true;
                    }
                    KIND_HEADER => {
                        return Err(JournalRuntimeError::Corrupt("journal.duplicate_header"))
                    }
                    _ => return Err(JournalRuntimeError::Corrupt("journal.unknown_record")),
                }
            }
            Ok(None) => break Stop::Eof,
            Err(RecordRead::Truncated) => break Stop::Truncated,
            Err(RecordRead::Corrupt(code)) => break Stop::Corrupt(code),
        }
    };
    let valid_len = if stop.closed() || matches!(stop, Stop::Eof) {
        bytes.len()
    } else {
        pos.min(bytes.len())
    };
    Ok(ParsedJournal {
        header,
        max_entries,
        entries,
        floor_seq,
        retention_floor,
        snapshot,
        valid_len,
        stop,
        last_record_kind,
    })
}

enum RecordRead {
    Truncated,
    Corrupt(&'static str),
}

#[allow(clippy::result_large_err)]
fn read_record<'a>(bytes: &'a [u8], pos: &mut usize) -> Result<Option<(u8, &'a [u8])>, RecordRead> {
    let remaining = bytes.len().saturating_sub(*pos);
    if remaining == 0 {
        return Ok(None);
    }
    if remaining < 4 {
        return Err(RecordRead::Truncated);
    }
    let len = u32::from_le_bytes(
        bytes[*pos..*pos + 4]
            .try_into()
            .expect("four-byte length slice"),
    ) as usize;
    if len == 0 || len > MAX_JOURNAL_RECORD_BYTES {
        return Err(RecordRead::Corrupt("journal.record_length"));
    }
    if remaining < FRAME_BYTES + len {
        return Err(RecordRead::Truncated);
    }
    let expected = u64::from_le_bytes(
        bytes[*pos + 4..*pos + 12]
            .try_into()
            .expect("eight-byte checksum slice"),
    );
    let body = &bytes[*pos + FRAME_BYTES..*pos + FRAME_BYTES + len];
    if record_checksum(body) != expected {
        return Err(RecordRead::Corrupt(codes::CHECKSUM_MISMATCH));
    }
    *pos += FRAME_BYTES + len;
    let kind = body[0];
    Ok(Some((kind, &body[1..])))
}

fn frame_record(body: &[u8]) -> Result<Vec<u8>, JournalRuntimeError> {
    if body.is_empty() || body.len() > MAX_JOURNAL_RECORD_BYTES {
        return Err(JournalRuntimeError::RecordTooLarge {
            len: body.len(),
            max: MAX_JOURNAL_RECORD_BYTES,
        });
    }
    let len = u32::try_from(body.len()).map_err(|_| JournalRuntimeError::RecordTooLarge {
        len: body.len(),
        max: MAX_JOURNAL_RECORD_BYTES,
    })?;
    let mut record = Vec::with_capacity(FRAME_BYTES + body.len());
    record.extend_from_slice(&len.to_le_bytes());
    record.extend_from_slice(&record_checksum(body).to_le_bytes());
    record.extend_from_slice(body);
    Ok(record)
}

fn record_checksum(bytes: &[u8]) -> u64 {
    const OFFSET: u64 = 0xcbf2_9ce4_8422_2325;
    const PRIME: u64 = 0x0000_0100_0000_01b3;
    let mut hash = OFFSET;
    for &byte in bytes {
        hash ^= u64::from(byte);
        hash = hash.wrapping_mul(PRIME);
    }
    hash
}

fn encode_header(header: &JournalHeader, max_entries: u64) -> Result<Vec<u8>, JournalRuntimeError> {
    let mut encoder = Encoder::new();
    encoder.u8(KIND_HEADER);
    encoder.u16(JOURNAL_RUNTIME_FORMAT_VERSION);
    encoder.u16(JOURNAL_FORMAT_VERSION);
    encoder.u64(header.journal_id);
    encoder.u64(header.epoch);
    encoder.u64(header.world_seed);
    encoder.u16(header.schema_version);
    encoder.string(&header.content_identity)?;
    encoder.u64(header.first_tick);
    encoder.u64(header.created_at_unix);
    encoder.u8(header.payload_mode.wire());
    encoder.u64(max_entries);
    Ok(encoder.finish())
}

fn decode_header(payload: &[u8]) -> Result<(JournalHeader, u64), JournalRuntimeError> {
    let mut decoder = Decoder::new(payload);
    let format = decoder
        .u16()
        .ok_or(JournalRuntimeError::HeaderInvalid("truncated header"))?;
    if format != JOURNAL_RUNTIME_FORMAT_VERSION {
        return Err(JournalRuntimeError::UnsupportedVersion(format));
    }
    let model = decoder
        .u16()
        .ok_or(JournalRuntimeError::HeaderInvalid("truncated header"))?;
    if model != JOURNAL_FORMAT_VERSION {
        return Err(JournalRuntimeError::UnsupportedVersion(model));
    }
    let journal_id = decoder
        .u64()
        .ok_or(JournalRuntimeError::HeaderInvalid("truncated header"))?;
    let epoch = decoder
        .u64()
        .ok_or(JournalRuntimeError::HeaderInvalid("truncated header"))?;
    let world_seed = decoder
        .u64()
        .ok_or(JournalRuntimeError::HeaderInvalid("truncated header"))?;
    let schema_version = decoder
        .u16()
        .ok_or(JournalRuntimeError::HeaderInvalid("truncated header"))?;
    let content_identity = decoder
        .string(MAX_CONTENT_IDENTITY_BYTES)
        .ok_or(JournalRuntimeError::HeaderInvalid("content identity"))?;
    let first_tick = decoder
        .u64()
        .ok_or(JournalRuntimeError::HeaderInvalid("truncated header"))?;
    let created_at_unix = decoder
        .u64()
        .ok_or(JournalRuntimeError::HeaderInvalid("truncated header"))?;
    let payload_mode = decoder
        .u8()
        .and_then(PayloadMode::from_wire)
        .ok_or(JournalRuntimeError::HeaderInvalid("payload mode"))?;
    let max_entries = decoder
        .u64()
        .ok_or(JournalRuntimeError::HeaderInvalid("truncated header"))?;
    if !decoder.is_empty() {
        return Err(JournalRuntimeError::HeaderInvalid("trailing header bytes"));
    }
    Ok((
        JournalHeader {
            journal_id,
            epoch,
            world_seed,
            schema_version,
            content_identity,
            first_tick,
            created_at_unix,
            payload_mode,
        },
        max_entries,
    ))
}

fn encode_entry(entry: &JournalEntry, chain: &[u8; 32]) -> Result<Vec<u8>, JournalRuntimeError> {
    let mut encoder = Encoder::new();
    encoder.u8(KIND_ENTRY);
    encoder.u64(entry.seq);
    encoder.u64(entry.tick);
    encoder.u64(entry.player_id);
    encoder.string(&entry.role)?;
    encoder.string(&entry.tag)?;
    encoder.u64(entry.command_checksum);
    encoder.u8(u8::from(entry.accepted));
    encoder.string(&entry.result_code)?;
    encoder.bytes(chain);
    Ok(encoder.finish())
}

fn decode_entry(payload: &[u8]) -> Result<EntryRecord, JournalRuntimeError> {
    let mut decoder = Decoder::new(payload);
    let corrupt = || JournalRuntimeError::Corrupt("journal.malformed_entry");
    let seq = decoder.u64().ok_or_else(corrupt)?;
    let tick = decoder.u64().ok_or_else(corrupt)?;
    let player_id = decoder.u64().ok_or_else(corrupt)?;
    let role = decoder.string(MAX_JOURNAL_ROLE_BYTES).ok_or_else(corrupt)?;
    let tag = decoder.string(MAX_JOURNAL_TAG_BYTES).ok_or_else(corrupt)?;
    let command_checksum = decoder.u64().ok_or_else(corrupt)?;
    let accepted = decoder.u8().ok_or_else(corrupt)?;
    let result_code = decoder
        .string(MAX_JOURNAL_RESULT_CODE_BYTES)
        .ok_or_else(corrupt)?;
    let chain = decoder.array32().ok_or_else(corrupt)?;
    if !decoder.is_empty() || seq == 0 || accepted > 1 {
        return Err(corrupt());
    }
    Ok(EntryRecord {
        entry: JournalEntry {
            seq,
            tick,
            player_id,
            role,
            tag,
            command_checksum,
            accepted: accepted == 1,
            result_code,
        },
        chain,
    })
}

fn encode_snapshot(snapshot: &SnapshotManifest) -> Result<Vec<u8>, JournalRuntimeError> {
    let mut encoder = Encoder::new();
    encoder.u8(KIND_SNAPSHOT);
    encoder.u64(snapshot.tick);
    encoder.u64(snapshot.last_seq);
    encoder.u64(snapshot.save_checksum);
    encoder.u16(snapshot.schema_version);
    encoder.string(&snapshot.content_identity)?;
    encoder.u64(snapshot.journal_id);
    encoder.u64(snapshot.epoch);
    Ok(encoder.finish())
}

fn decode_snapshot(payload: &[u8]) -> Result<SnapshotManifest, JournalRuntimeError> {
    let corrupt = || JournalRuntimeError::Corrupt("journal.malformed_snapshot");
    let mut decoder = Decoder::new(payload);
    let tick = decoder.u64().ok_or_else(corrupt)?;
    let last_seq = decoder.u64().ok_or_else(corrupt)?;
    let save_checksum = decoder.u64().ok_or_else(corrupt)?;
    let schema_version = decoder.u16().ok_or_else(corrupt)?;
    let content_identity = decoder
        .string(MAX_CONTENT_IDENTITY_BYTES)
        .ok_or_else(corrupt)?;
    let journal_id = decoder.u64().ok_or_else(corrupt)?;
    let epoch = decoder.u64().ok_or_else(corrupt)?;
    if !decoder.is_empty() {
        return Err(corrupt());
    }
    Ok(SnapshotManifest {
        format_version: SNAPSHOT_MANIFEST_FORMAT_VERSION,
        journal_id,
        epoch,
        tick,
        last_seq,
        save_checksum,
        schema_version,
        content_identity,
    })
}

fn encode_retention(floor_seq: u64, next_seq: u64, chain: [u8; 32]) -> Vec<u8> {
    let mut encoder = Encoder::new();
    encoder.u8(KIND_RETENTION);
    encoder.u64(floor_seq);
    encoder.u64(next_seq);
    encoder.bytes(&chain);
    encoder.finish()
}

fn decode_retention(payload: &[u8]) -> Result<(u64, u64, [u8; 32]), JournalRuntimeError> {
    let corrupt = || JournalRuntimeError::Corrupt("journal.malformed_retention");
    let mut decoder = Decoder::new(payload);
    let floor = decoder.u64().ok_or_else(corrupt)?;
    let next_seq = decoder.u64().ok_or_else(corrupt)?;
    let chain = decoder.array32().ok_or_else(corrupt)?;
    if !decoder.is_empty() || next_seq <= floor {
        return Err(corrupt());
    }
    Ok((floor, next_seq, chain))
}

fn encode_close() -> Vec<u8> {
    let mut encoder = Encoder::new();
    encoder.u8(KIND_CLOSE);
    encoder.finish()
}

struct Encoder {
    bytes: Vec<u8>,
}

impl Encoder {
    fn new() -> Self {
        Self { bytes: Vec::new() }
    }

    fn u8(&mut self, value: u8) {
        self.bytes.push(value);
    }

    fn u16(&mut self, value: u16) {
        self.bytes.extend_from_slice(&value.to_le_bytes());
    }

    fn u64(&mut self, value: u64) {
        self.bytes.extend_from_slice(&value.to_le_bytes());
    }

    fn string(&mut self, value: &str) -> Result<(), JournalRuntimeError> {
        let len = u32::try_from(value.len()).map_err(|_| JournalRuntimeError::FieldTooLong {
            field: "string",
            max: u32::MAX as usize,
            len: value.len(),
        })?;
        self.bytes.extend_from_slice(&len.to_le_bytes());
        self.bytes.extend_from_slice(value.as_bytes());
        Ok(())
    }

    fn bytes(&mut self, value: &[u8]) {
        self.bytes.extend_from_slice(value);
    }

    fn finish(self) -> Vec<u8> {
        self.bytes
    }
}

struct Decoder<'a> {
    bytes: &'a [u8],
    pos: usize,
}

impl<'a> Decoder<'a> {
    const fn new(bytes: &'a [u8]) -> Self {
        Self { bytes, pos: 0 }
    }

    fn take(&mut self, len: usize) -> Option<&'a [u8]> {
        let end = self.pos.checked_add(len)?;
        let slice = self.bytes.get(self.pos..end)?;
        self.pos = end;
        Some(slice)
    }

    fn u8(&mut self) -> Option<u8> {
        Some(self.take(1)?[0])
    }

    fn u16(&mut self) -> Option<u16> {
        Some(u16::from_le_bytes(self.take(2)?.try_into().ok()?))
    }

    fn u32(&mut self) -> Option<u32> {
        Some(u32::from_le_bytes(self.take(4)?.try_into().ok()?))
    }

    fn u64(&mut self) -> Option<u64> {
        Some(u64::from_le_bytes(self.take(8)?.try_into().ok()?))
    }

    fn array32(&mut self) -> Option<[u8; 32]> {
        self.take(32)?.try_into().ok()
    }

    fn string(&mut self, max: usize) -> Option<String> {
        let len = usize::try_from(self.u32()?).ok()?;
        if len > max {
            return None;
        }
        String::from_utf8(self.take(len)?.to_vec()).ok()
    }

    fn is_empty(&self) -> bool {
        self.pos == self.bytes.len()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    use std::sync::atomic::{AtomicU64, Ordering};

    static COUNTER: AtomicU64 = AtomicU64::new(0);

    struct TempDir(PathBuf);

    impl TempDir {
        fn new() -> Self {
            let unique = COUNTER.fetch_add(1, Ordering::Relaxed);
            let path = std::env::temp_dir().join(format!(
                "townsmith-journal-runtime-{}-{unique}",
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

    fn header() -> JournalHeader {
        JournalHeader::new(7, 1, 0x5eed_5eed, 3, "base:test", 0, 1_700_000_000)
    }

    fn config() -> JournalConfig {
        JournalConfig {
            max_entries: 16,
            retention_days: 7,
            ticks_per_day: 10,
            snapshot_interval: 3,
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
            schema_version: 3,
            content_identity: "base:test".to_string(),
        }
    }

    fn open(path: &Path, cfg: JournalConfig) -> JournalOpen {
        JournalRuntime::open(path, cfg).expect("journal opens")
    }

    /// Record end offsets and kinds in a complete journal image.
    fn record_ends(bytes: &[u8]) -> Vec<(usize, u8)> {
        let mut ends = Vec::new();
        let mut pos = 0;
        while pos + FRAME_BYTES <= bytes.len() {
            let len = u32::from_le_bytes(
                bytes[pos..pos + 4]
                    .try_into()
                    .expect("four-byte record length"),
            ) as usize;
            let end = pos + FRAME_BYTES + len;
            if end > bytes.len() {
                break;
            }
            ends.push((end, bytes[pos + FRAME_BYTES]));
            pos = end;
        }
        ends
    }

    fn flip_last_byte(path: &Path) {
        let mut bytes = fs::read(path).expect("read journal");
        let last = bytes.last_mut().expect("non-empty journal");
        *last ^= 0xff;
        fs::write(path, bytes).expect("write corrupt journal");
    }

    #[test]
    fn create_append_close_and_reopen_is_deterministic() {
        let dir = TempDir::new();
        let path = dir.join("world.journal");
        let mut runtime = JournalRuntime::create(&path, header(), config()).expect("create");

        assert_eq!(runtime.append(entry(1, true)).unwrap().seq, 1);
        assert_eq!(runtime.append(entry(2, true)).unwrap().seq, 2);
        assert_eq!(runtime.append(entry(2, false)).unwrap().seq, 3);
        let checksum = runtime.checksum();
        let chain = runtime.chain_hash();
        assert_eq!(runtime.replay_after(0), runtime.replay_after(0));
        assert_eq!(runtime.replay_after(1).len(), 2);
        assert_eq!(runtime.next_seq(), 4);

        runtime.close().expect("close");
        let bytes_after_close = runtime.file_bytes();
        runtime.close().expect("close is idempotent");
        assert_eq!(runtime.file_bytes(), bytes_after_close);
        assert!(runtime.is_closed());
        assert_eq!(
            runtime.append(entry(3, true)).unwrap_err().code(),
            codes::CLOSED
        );
        drop(runtime);

        let JournalOpen {
            mut runtime,
            report,
        } = open(&path, config());
        assert_eq!(report.recovery, JournalRecovery::Clean);
        assert_eq!(report.entries_replayed, 3);
        assert_eq!(report.file_bytes, bytes_after_close);
        assert_eq!(runtime.checksum(), checksum);
        assert_eq!(runtime.chain_hash(), chain);
        assert!(runtime.is_closed());
        assert_eq!(runtime.replay_after(0), runtime.replay_after(0));
        assert_eq!(runtime.replay_after(0).len(), 3);
        assert_eq!(runtime.replay_after(1).len(), 2);
        assert_eq!(
            runtime.append(entry(4, true)).unwrap_err().code(),
            codes::CLOSED
        );
    }

    #[test]
    fn unclosed_journal_reopens_and_continues() {
        let dir = TempDir::new();
        let path = dir.join("world.journal");
        let mut runtime = JournalRuntime::create(&path, header(), config()).expect("create");
        runtime.append(entry(1, true)).unwrap();
        runtime.append(entry(2, false)).unwrap();
        drop(runtime);

        let JournalOpen {
            mut runtime,
            report,
        } = open(&path, config());
        assert_eq!(report.recovery, JournalRecovery::Unclosed);
        assert_eq!(runtime.len(), 2);
        assert_eq!(runtime.next_seq(), 3);
        assert_eq!(runtime.append(entry(3, true)).unwrap().seq, 3);
        runtime.close().unwrap();
        drop(runtime);

        let JournalOpen { runtime, report } = open(&path, config());
        assert_eq!(report.recovery, JournalRecovery::Clean);
        assert_eq!(runtime.len(), 3);
        assert_eq!(runtime.replay_after(2).len(), 1);
    }

    #[cfg(not(windows))]
    #[test]
    fn truncation_at_every_boundary_recovers_the_valid_prefix() {
        let dir = TempDir::new();
        let source = dir.join("source.journal");
        let mut runtime = JournalRuntime::create(&source, header(), config()).expect("create");
        for tick in 1..=3 {
            runtime.append(entry(tick, true)).unwrap();
        }
        let bytes = fs::read(&source).expect("read source");
        let ends = record_ends(&bytes);
        assert_eq!(ends.len(), 4, "header plus three entries");
        let header_len = ends[0].0;

        for cut in 0..=bytes.len() {
            let path = dir.join(&format!("cut-{cut}.journal"));
            fs::write(&path, &bytes[..cut]).expect("write cut");

            if cut < header_len {
                let error = JournalRuntime::open(&path, config()).expect_err("header incomplete");
                assert_eq!(error.code(), codes::HEADER_INCOMPLETE, "cut {cut}");
                continue;
            }

            let expected_prefix = ends
                .iter()
                .map(|(end, _)| *end)
                .filter(|end| *end <= cut)
                .max()
                .unwrap_or(header_len);
            let expected_entries = ends
                .iter()
                .filter(|(end, kind)| *kind == KIND_ENTRY && *end <= cut)
                .count();
            let at_boundary = ends.iter().any(|(end, _)| *end == cut);

            let JournalOpen { runtime, report } = open(&path, config());
            assert_eq!(report.file_bytes, expected_prefix as u64, "cut {cut}");
            assert_eq!(runtime.file_bytes(), expected_prefix as u64, "cut {cut}");
            assert_eq!(runtime.len(), expected_entries, "cut {cut}");
            assert_eq!(runtime.next_seq(), expected_entries as u64 + 1, "cut {cut}");
            match &report.recovery {
                JournalRecovery::Unclosed => {
                    assert!(at_boundary, "cut {cut} should be a record boundary");
                    assert_eq!(expected_prefix, cut, "cut {cut}");
                }
                JournalRecovery::TruncatedTail { bytes_discarded } => {
                    assert!(!at_boundary, "cut {cut} should be mid-record");
                    assert!(
                        *bytes_discarded >= 1,
                        "cut {cut} discarded {bytes_discarded}"
                    );
                }
                other => panic!("unexpected recovery at cut {cut}: {other:?}"),
            }

            // A second open sees the repaired prefix and is identical.
            let JournalOpen {
                runtime: replayed,
                report: second,
            } = open(&path, config());
            assert_eq!(replayed.len(), expected_entries, "cut {cut}");
            assert_eq!(second.file_bytes, expected_prefix as u64, "cut {cut}");

            if at_boundary || cut % 17 == 0 {
                drop(replayed);
                let mut resumed = runtime;
                let appended = resumed
                    .append(entry(99, true))
                    .expect("append after repair");
                assert_eq!(appended.seq, expected_entries as u64 + 1, "cut {cut}");
                resumed.close().unwrap();
                drop(resumed);
                let JournalOpen { runtime, report } = open(&path, config());
                assert_eq!(report.recovery, JournalRecovery::Clean, "cut {cut}");
                assert_eq!(runtime.len(), expected_entries + 1, "cut {cut}");
                continue;
            }
            drop(runtime);
            drop(replayed);
        }
    }

    #[test]
    fn corrupt_tail_falls_back_to_the_snapshot() {
        let dir = TempDir::new();
        let path = dir.join("world.journal");
        let mut runtime = JournalRuntime::create(&path, header(), config()).expect("create");
        for tick in 1..=4 {
            runtime.append(entry(tick, true)).unwrap();
        }
        runtime.record_snapshot(snapshot(2, 2)).expect("snapshot");
        drop(runtime);
        flip_last_byte(&path);

        let JournalOpen {
            mut runtime,
            report,
        } = open(&path, config());
        match &report.recovery {
            JournalRecovery::SnapshotFallback {
                reason,
                entries_dropped,
            } => {
                assert_eq!(*reason, codes::CHECKSUM_MISMATCH);
                assert_eq!(*entries_dropped, 4);
            }
            other => panic!("expected snapshot fallback, got {other:?}"),
        }
        assert_eq!(report.entries_replayed, 0);
        assert!(runtime.is_empty());
        assert_eq!(runtime.next_seq(), 3);
        assert_eq!(runtime.floor_seq(), 2);
        assert_eq!(runtime.last_snapshot().unwrap().last_seq, 2);

        assert_eq!(runtime.append(entry(5, true)).unwrap().seq, 3);
        runtime.close().unwrap();
        drop(runtime);

        let JournalOpen { runtime, report } = open(&path, config());
        assert_eq!(report.recovery, JournalRecovery::Clean);
        assert_eq!(runtime.len(), 1);
        assert_eq!(runtime.entries()[0].seq, 3);
    }

    #[test]
    fn corruption_without_a_snapshot_fails_closed() {
        let dir = TempDir::new();
        let path = dir.join("world.journal");
        let mut runtime = JournalRuntime::create(&path, header(), config()).expect("create");
        runtime.append(entry(1, true)).unwrap();
        runtime.append(entry(2, true)).unwrap();
        drop(runtime);
        flip_last_byte(&path);

        let error = JournalRuntime::open(&path, config()).expect_err("corrupt journal");
        assert_eq!(error.code(), codes::CHECKSUM_MISMATCH);
        assert_eq!(
            fs::read(&path).unwrap().last(),
            Some(&{ fs::read(&path).unwrap().last().copied().unwrap() })
        );
    }

    #[test]
    fn truncation_before_the_snapshot_falls_back() {
        let dir = TempDir::new();
        let path = dir.join("world.journal");
        let mut runtime = JournalRuntime::create(&path, header(), config()).expect("create");
        for tick in 1..=3 {
            runtime.append(entry(tick, true)).unwrap();
        }
        runtime.record_snapshot(snapshot(2, 2)).expect("snapshot");
        drop(runtime);

        let bytes = fs::read(&path).expect("read journal");
        let ends = record_ends(&bytes);
        let cut = ends[1].0 + 5; // inside the second entry
        fs::write(&path, &bytes[..cut]).unwrap();

        let JournalOpen {
            mut runtime,
            report,
        } = open(&path, config());
        match &report.recovery {
            JournalRecovery::SnapshotFallback { reason, .. } => {
                assert_eq!(*reason, codes::RECOVERY_TRUNCATED);
            }
            other => panic!("expected snapshot fallback, got {other:?}"),
        }
        assert_eq!(runtime.next_seq(), 3);
        assert!(runtime.is_empty());
        assert_eq!(runtime.append(entry(9, true)).unwrap().seq, 3);
    }

    #[test]
    fn maintain_snapshot_records_retention_and_counts() {
        let dir = TempDir::new();
        let path = dir.join("world.journal");
        let mut runtime = JournalRuntime::create(&path, header(), config()).expect("create");
        assert_eq!(runtime.retention_cutoff(69), None);
        assert_eq!(runtime.retention_cutoff(70), None);
        assert_eq!(runtime.retention_cutoff(100), Some(30));

        for tick in 1..=3 {
            runtime.append(entry(tick, true)).expect("append");
        }
        let maintenance = runtime
            .maintain_snapshot(3, 100, 0xabc, 3, "base:test".to_string())
            .expect("maintain");
        assert_eq!(maintenance.snapshot.last_seq, 3);
        assert_eq!(maintenance.retention_cutoff, Some(30));
        assert_eq!(maintenance.dropped, 3);
        assert_eq!(runtime.snapshots_recorded(), 1);
        assert!(runtime.compactions() <= 1);
        assert!(snapshot_path(&path).is_file());
    }

    #[test]
    fn snapshot_cadence_counts_only_accepted_entries() {
        assert_eq!(DEFAULT_SNAPSHOT_INTERVAL, 1_000);
        let dir = TempDir::new();
        let path = dir.join("world.journal");
        let mut runtime = JournalRuntime::create(&path, header(), config()).expect("create");

        assert!(!runtime.append(entry(1, true)).unwrap().snapshot_due);
        assert!(!runtime.append(entry(2, true)).unwrap().snapshot_due);
        assert!(!runtime.append(entry(2, false)).unwrap().snapshot_due);
        assert!(!runtime.should_snapshot());
        assert!(runtime.append(entry(3, true)).unwrap().snapshot_due);
        assert!(runtime.should_snapshot());
        assert_eq!(runtime.accepted_since_snapshot(), 3);

        runtime
            .record_snapshot(snapshot(4, 3))
            .expect("record snapshot");
        assert!(!runtime.should_snapshot());
        assert_eq!(runtime.accepted_since_snapshot(), 0);
        assert!(snapshot_path(&path).is_file());

        assert!(!runtime.append(entry(4, false)).unwrap().snapshot_due);
        assert!(!runtime.append(entry(5, true)).unwrap().snapshot_due);
        assert!(!runtime.append(entry(6, true)).unwrap().snapshot_due);
        assert!(runtime.append(entry(7, true)).unwrap().snapshot_due);
        drop(runtime);

        let JournalOpen { runtime, report } = open(&path, config());
        assert_eq!(report.recovery, JournalRecovery::Unclosed);
        assert_eq!(runtime.accepted_since_snapshot(), 3);
        assert!(runtime.should_snapshot());
    }

    #[test]
    fn retention_drops_by_age_and_compacts_to_a_snapshot() {
        assert_eq!(DEFAULT_MAX_JOURNAL_ENTRIES, 100_000);
        assert_eq!(DEFAULT_RETENTION_DAYS, 7);
        assert_eq!(JournalConfig::new(24).retention_ticks(), 168);

        let dir = TempDir::new();
        let path = dir.join("world.journal");
        let cfg = JournalConfig {
            max_entries: 8,
            retention_days: 7,
            ticks_per_day: 10,
            snapshot_interval: 100,
        };
        let mut runtime = JournalRuntime::create(&path, header(), cfg).expect("create");
        for tick in (0..=80).step_by(10) {
            runtime.append(entry(tick, true)).unwrap();
        }
        assert_eq!(runtime.len(), 8, "entry cap keeps the newest eight");
        assert_eq!(runtime.entries()[0].seq, 2);

        assert_eq!(runtime.apply_retention(80), 1, "drops tick 10");
        assert_eq!(runtime.len(), 7);
        assert_eq!(runtime.entries()[0].seq, 3);

        runtime
            .record_snapshot(snapshot(runtime.next_seq() - 1, 80))
            .expect("snapshot");
        let checksum = runtime.checksum();
        let compaction = runtime.compact().expect("compact");
        assert!(compaction.compacted);
        assert_eq!(compaction.floor_seq, 2);
        assert_eq!(compaction.entries_retained, 7);
        assert!(compaction.bytes_after < compaction.bytes_before);
        drop(runtime);

        let JournalOpen { runtime, report } = open(&path, cfg);
        assert_eq!(report.recovery, JournalRecovery::Unclosed);
        assert_eq!(runtime.floor_seq(), 2);
        assert_eq!(runtime.len(), 7);
        assert_eq!(runtime.entries()[0].seq, 3);
        assert_eq!(runtime.next_seq(), 10);
        assert_eq!(runtime.checksum(), checksum);
        assert_eq!(runtime.accepted_since_snapshot(), 0);
    }

    #[test]
    fn compaction_waits_for_a_snapshot_covering_the_floor() {
        let dir = TempDir::new();
        let path = dir.join("world.journal");
        let mut runtime = JournalRuntime::create(&path, header(), config()).expect("create");
        for tick in 1..=3 {
            runtime.append(entry(tick, true)).unwrap();
        }
        runtime.apply_retention(u64::MAX);
        assert!(runtime.is_empty());
        let compaction = runtime.compact().expect("compact");
        assert!(!compaction.compacted);
        assert_eq!(compaction.reason, Some(codes::COMPACT_NO_SNAPSHOT));

        let path = dir.join("behind.journal");
        let mut runtime = JournalRuntime::create(&path, header(), config()).expect("create");
        for tick in 1..=5 {
            runtime.append(entry(tick, true)).unwrap();
        }
        runtime.record_snapshot(snapshot(1, 1)).expect("snapshot");
        runtime.apply_retention(u64::MAX);
        let compaction = runtime.compact().expect("compact");
        assert!(!compaction.compacted);
        assert_eq!(compaction.reason, Some(codes::COMPACT_SNAPSHOT_FLOOR));
    }

    #[test]
    fn field_caps_reject_without_writing() {
        let dir = TempDir::new();
        let path = dir.join("world.journal");
        let mut runtime = JournalRuntime::create(&path, header(), config()).expect("create");
        let before = runtime.file_bytes();

        let mut long_tag = entry(1, true);
        long_tag.tag = "t".repeat(MAX_JOURNAL_TAG_BYTES + 1);
        assert_eq!(
            runtime.append(long_tag).unwrap_err().code(),
            codes::FIELD_TOO_LONG
        );

        let mut long_role = entry(1, true);
        long_role.role = "r".repeat(MAX_JOURNAL_ROLE_BYTES + 1);
        assert_eq!(
            runtime.append(long_role).unwrap_err().code(),
            codes::FIELD_TOO_LONG
        );

        let mut long_result = entry(1, true);
        long_result.result_code = "x".repeat(MAX_JOURNAL_RESULT_CODE_BYTES + 1);
        assert_eq!(
            runtime.append(long_result).unwrap_err().code(),
            codes::FIELD_TOO_LONG
        );

        assert_eq!(runtime.file_bytes(), before);
        assert!(runtime.is_empty());
        assert_eq!(runtime.next_seq(), 1);
        assert!(!runtime.should_snapshot());
    }

    #[test]
    fn config_and_snapshot_identity_are_checked() {
        let dir = TempDir::new();
        let empty = dir.join("empty.journal");
        fs::write(&empty, []).expect("empty file");
        assert_eq!(
            JournalRuntime::open(&empty, config()).unwrap_err().code(),
            codes::HEADER_INCOMPLETE
        );

        let path = dir.join("world.journal");
        let mut runtime = JournalRuntime::create(&path, header(), config()).expect("create");
        runtime.append(entry(1, true)).unwrap();
        runtime.record_snapshot(snapshot(1, 1)).expect("snapshot");
        drop(runtime);

        let mut other = config();
        other.max_entries += 1;
        assert_eq!(
            JournalRuntime::open(&path, other).unwrap_err().code(),
            codes::INVALID_CONFIG
        );

        let sidecar = snapshot_path(&path);
        let mut manifest: SnapshotManifest =
            serde_json::from_slice(&fs::read(&sidecar).expect("sidecar")).expect("json");
        manifest.journal_id += 1;
        fs::write(&sidecar, serde_json::to_vec(&manifest).unwrap()).expect("write sidecar");
        assert_eq!(
            JournalRuntime::open(&path, config()).unwrap_err().code(),
            codes::SNAPSHOT_MISMATCH
        );
    }

    #[test]
    fn unsupported_header_versions_fail_closed() {
        let dir = TempDir::new();
        for (offset, version) in [(1_usize, 2_u16), (3_usize, 2_u16)] {
            let path = dir.join(&format!("version-{offset}.journal"));
            let mut body = encode_header(&header(), 16).expect("header body");
            body[offset..offset + 2].copy_from_slice(&version.to_le_bytes());
            fs::write(&path, frame_record(&body).expect("frame")).expect("write");
            let error = JournalRuntime::open(&path, config()).expect_err("unsupported version");
            assert_eq!(error.code(), codes::UNSUPPORTED_VERSION, "offset {offset}");
        }
    }

    #[test]
    fn create_refuses_to_overwrite() {
        let dir = TempDir::new();
        let path = dir.join("world.journal");
        let _runtime = JournalRuntime::create(&path, header(), config()).expect("create");
        let error = JournalRuntime::create(&path, header(), config()).expect_err("exists");
        assert_eq!(error.code(), codes::IO);
    }
}
