//! One-shot operational status for a served world.
//!
//! A listener refreshes a small JSON heartbeat beside its save (or at
//! `TOWNSMITH_STATUS_FILE`/`--status-file`), and `townsmith-server --status`
//! reads that file. The command never binds, connects, locks, or writes: a
//! missing, stale, or corrupt heartbeat is reported as `partial` instead of
//! being fabricated.
//!
//! The heartbeat is written through `<path>.tmp` + rename, is bounded by
//! [`MAX_STATUS_BYTES`], and is refreshed every
//! [`STATUS_HEARTBEAT_INTERVAL`]. A heartbeat older than
//! [`STATUS_STALE_AFTER_SECS`] still shows its last known counters but the
//! overall status becomes `partial`.

use std::fs;
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};

use crate::save::{backup_path, numbered_backup_path, MAX_SAVE_BACKUPS};
use serde_json::{json, Value};

/// Current heartbeat document version.
///
/// Additive fields (PID liveness is derived by the reader; the TPS trend lives
/// in the heartbeat) keep version 1: old documents parse with the empty trend
/// defaults and new documents remain readable by old readers as JSON.
pub const STATUS_FORMAT_VERSION: u16 = 1;

/// Heartbeat refresh interval used by the listen loop.
pub const STATUS_HEARTBEAT_INTERVAL: Duration = Duration::from_secs(1);

/// Age after which a heartbeat is treated as stale.
pub const STATUS_STALE_AFTER_SECS: u64 = 10;

/// Number of recent measured tick-rate intervals kept for the TPS trend.
///
/// The listener refreshes its heartbeat once per [`STATUS_HEARTBEAT_INTERVAL`],
/// so this fixed ring covers the latest 12 one-second samples and never grows
/// with uptime. Old heartbeats without the trend fields default to an empty
/// window of this size.
pub const TPS_TREND_WINDOW: usize = 12;

/// Scale used to round reported TPS trend values to three decimal places.
const TPS_REPORT_SCALE: f64 = 1_000.0;

/// Default heartbeat file name when no save path is configured.
pub const DEFAULT_STATUS_FILE: &str = "townsmith-server.status.json";

/// Default heartbeat path when no save path is configured.
///
/// The system temp directory keeps a save-less dev listener from writing into
/// the checkout. Two save-less listeners on one host share this name; use
/// `--status-file PATH` when that matters.
#[must_use]
pub fn default_status_path() -> PathBuf {
    std::env::temp_dir().join(DEFAULT_STATUS_FILE)
}

/// Suffix appended to the heartbeat path for the in-flight temp file.
pub const STATUS_TEMP_SUFFIX: &str = ".tmp";

/// Maximum accepted heartbeat size. The writer refuses anything larger, and
/// the reader rejects an oversized file before buffering it completely.
pub const MAX_STATUS_BYTES: u64 = 64 * 1024;

/// Stable status codes. These are operator-facing contracts.
pub mod codes {
    /// Reading or writing the heartbeat file failed.
    pub const IO: &str = "status.io";
    /// The heartbeat is not valid JSON or has an unsupported shape/version.
    pub const INVALID: &str = "status.invalid";
    /// The serialized heartbeat exceeds [`super::MAX_STATUS_BYTES`].
    pub const TOO_LARGE: &str = "status.too_large";
}

/// A heartbeat read failure with a stable code.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StatusError {
    code: &'static str,
    message: String,
}

impl StatusError {
    fn new(code: &'static str, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }

    /// Stable `status.*` code.
    #[must_use]
    pub fn code(&self) -> &'static str {
        self.code
    }

    /// Human-readable detail.
    #[must_use]
    pub fn message(&self) -> &str {
        &self.message
    }
}

impl std::fmt::Display for StatusError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(formatter, "{}: {}", self.code, self.message)
    }
}

impl std::error::Error for StatusError {}

/// Process configuration for the listener heartbeat.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HeartbeatConfig {
    /// File the listener refreshes.
    pub path: PathBuf,
    /// Binary version recorded in the heartbeat.
    pub version: String,
    /// Short commit recorded in the heartbeat.
    pub commit: String,
}

/// Resolve the heartbeat path from an explicit override, the save path, or the
/// working-directory default, in that order.
#[must_use]
pub fn resolve_path(explicit: Option<&Path>, save_path: Option<&Path>) -> PathBuf {
    if let Some(path) = explicit {
        return path.to_path_buf();
    }
    save_path.map_or_else(default_status_path, status_path_for_save)
}

/// Heartbeat path beside a configured save: `<save>.status.json`.
#[must_use]
pub fn status_path_for_save(save_path: &Path) -> PathBuf {
    appended(save_path, ".status.json")
}

/// Round a TPS report value to three decimals deterministically.
#[must_use]
fn round_tps(value: f64) -> f64 {
    (value * TPS_REPORT_SCALE).round() / TPS_REPORT_SCALE
}

fn default_tps_window_size() -> u32 {
    TPS_TREND_WINDOW as u32
}

/// Bounded ring of recent measured tick-rate samples.
///
/// Callers ingest explicit tick deltas and elapsed durations
/// ([`TpsTrend::record_ticks`] / [`TpsTrend::record_interval`]); the type owns
/// no clock, so tests and callers can drive it deterministically. Memory is a
/// fixed [`TPS_TREND_WINDOW`] array regardless of how many samples arrive.
#[derive(Debug, Clone, PartialEq)]
pub struct TpsTrend {
    samples: [f64; TPS_TREND_WINDOW],
    next: usize,
    len: usize,
}

impl Default for TpsTrend {
    fn default() -> Self {
        Self {
            samples: [0.0; TPS_TREND_WINDOW],
            next: 0,
            len: 0,
        }
    }
}

/// Read-only summary of a bounded [`TpsTrend`].
///
/// `avg`, `min`, and `max` are `None` while the window is empty: no rate is
/// fabricated before at least one measured interval exists.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct TpsTrendSummary {
    pub window_size: u32,
    pub sample_count: u32,
    pub avg: Option<f64>,
    pub min: Option<f64>,
    pub max: Option<f64>,
}

impl TpsTrend {
    /// Fixed window capacity.
    pub const WINDOW: usize = TPS_TREND_WINDOW;

    /// Record one already-measured rate. Non-finite and negative values are
    /// ignored so a bad sample cannot poison the window.
    pub fn record_rate(&mut self, rate: f64) {
        if !rate.is_finite() || rate < 0.0 {
            return;
        }
        self.samples[self.next] = rate;
        self.next = (self.next + 1) % TPS_TREND_WINDOW;
        self.len = (self.len + 1).min(TPS_TREND_WINDOW);
    }

    /// Record one measured tick interval. Returns the measured rate, or `None`
    /// when the elapsed duration is zero (no honest rate can be derived) or
    /// non-finite.
    pub fn record_interval(&mut self, tick_delta: u64, elapsed: Duration) -> Option<f64> {
        let seconds = elapsed.as_secs_f64();
        if !seconds.is_finite() || seconds <= 0.0 {
            return None;
        }
        let rate = tick_delta as f64 / seconds;
        if !rate.is_finite() {
            return None;
        }
        self.record_rate(rate);
        Some(rate)
    }

    /// Record the interval between two authoritative tick counts, saturating a
    /// backwards or replayed tick to a zero-rate sample instead of underflowing.
    pub fn record_ticks(
        &mut self,
        previous_tick: u64,
        tick: u64,
        elapsed: Duration,
    ) -> Option<f64> {
        self.record_interval(tick.saturating_sub(previous_tick), elapsed)
    }

    /// Number of samples currently in the window.
    #[must_use]
    pub fn sample_count(&self) -> usize {
        self.len
    }

    /// True before any measured interval has been recorded.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.len == 0
    }

    /// Iterate samples oldest to newest.
    pub fn samples(&self) -> impl Iterator<Item = f64> + '_ {
        let start = if self.len == TPS_TREND_WINDOW {
            self.next
        } else {
            0
        };
        (0..self.len).map(move |offset| self.samples[(start + offset) % TPS_TREND_WINDOW])
    }

    /// Current bounded summary. Empty windows report no fabricated stats.
    #[must_use]
    pub fn summary(&self) -> TpsTrendSummary {
        let mut min = f64::INFINITY;
        let mut max = f64::NEG_INFINITY;
        let mut sum = 0.0;
        for sample in self.samples() {
            sum += sample;
            if sample < min {
                min = sample;
            }
            if sample > max {
                max = sample;
            }
        }
        let (avg, min, max) = if self.len == 0 {
            (None, None, None)
        } else {
            (
                Some(round_tps(sum / self.len as f64)),
                Some(round_tps(min)),
                Some(round_tps(max)),
            )
        };
        TpsTrendSummary {
            window_size: TPS_TREND_WINDOW as u32,
            sample_count: self.len as u32,
            avg,
            min,
            max,
        }
    }
}

/// Check whether a PID currently exists on this host.
///
/// Returns `Some(true)` when the process entry exists, `Some(false)` for zero
/// or a missing process, and `None` when the platform cannot answer safely
/// (non-Linux hosts, or an unreadable `/proc`). This reports only that a
/// process exists: it makes no identity or PID-reuse claim.
#[must_use]
pub fn pid_alive(pid: u32) -> Option<bool> {
    if pid == 0 {
        return Some(false);
    }
    #[cfg(target_os = "linux")]
    {
        // Require a working procfs before interpreting a missing entry as dead.
        if fs::metadata("/proc/self").is_err() {
            return None;
        }
        match fs::metadata(format!("/proc/{pid}")) {
            Ok(_) => Some(true),
            Err(error) if error.kind() == io::ErrorKind::NotFound => Some(false),
            Err(_) => None,
        }
    }
    #[cfg(not(target_os = "linux"))]
    {
        None
    }
}

fn appended(path: &Path, suffix: &str) -> PathBuf {
    let Some(file_name) = path.file_name() else {
        let mut raw = path.as_os_str().to_owned();
        raw.push(suffix);
        return PathBuf::from(raw);
    };
    let mut name = file_name.to_os_string();
    name.push(suffix);
    path.with_file_name(name)
}

/// Maximum path length (bytes) accepted for a save-footprint scan.
///
/// A heartbeat is bounded to [`MAX_STATUS_BYTES`], but a hostile or corrupt
/// `save_path` could still be long. Names above this limit are reported as
/// `path_too_long` instead of touching the filesystem.
pub const MAX_SAVE_FOOTPRINT_PATH_BYTES: usize = 4096;

/// Maximum file-name length (bytes) accepted before deriving backup names.
pub const MAX_SAVE_FOOTPRINT_NAME_BYTES: usize = 255;

/// Maximum per-file rows in one footprint: primary, `.bak`, and each numbered
/// rotation inside the server's [`MAX_SAVE_BACKUPS`] window.
pub const MAX_SAVE_FOOTPRINT_FILES: usize = MAX_SAVE_BACKUPS + 2;

/// Stable reasons for a footprint field that cannot be known.
pub mod footprint_reasons {
    pub const HEARTBEAT_UNAVAILABLE: &str = "heartbeat_unavailable";
    pub const SAVE_UNSET: &str = "save_unset";
    pub const PATH_TOO_LONG: &str = "path_too_long";
    pub const SAVE_NAME_UNAVAILABLE: &str = "save_name_unavailable";
    pub const DIRECTORY_MISSING: &str = "directory_missing";
    pub const DIRECTORY_UNREADABLE: &str = "directory_unreadable";
    pub const DIRECTORY_NOT_DIRECTORY: &str = "directory_not_directory";
    pub const PRIMARY_MISSING: &str = "primary_missing";
    pub const PRIMARY_SYMLINK: &str = "primary_symlink";
    pub const PRIMARY_NOT_REGULAR: &str = "primary_not_regular";
    pub const PRIMARY_UNREADABLE: &str = "primary_unreadable";
    pub const BACKUP_UNREADABLE: &str = "backup_unreadable";
}

/// Overall availability of the save-storage footprint.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SaveFootprintStatus {
    /// Primary and backup window were inspected successfully.
    Ok,
    /// Some part of the footprint is unknown (for example the primary is
    /// missing or one backup entry is unreadable).
    Partial,
    /// No save path is recorded in the heartbeat.
    Unset,
    /// The save path or its directory cannot be scanned at all.
    Unavailable,
}

impl SaveFootprintStatus {
    /// Lowercase marker/JSON spelling.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Ok => "ok",
            Self::Partial => "partial",
            Self::Unset => "unset",
            Self::Unavailable => "unavailable",
        }
    }
}

/// One filesystem entry in the bounded save footprint.
///
/// Only metadata is inspected; save contents are never opened or parsed.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct SaveFootprintFile {
    /// `primary`, `backup`, or `backup.N`.
    pub role: String,
    /// Final path component.
    pub name: String,
    /// Path as derived from the heartbeat's recorded `save_path`.
    pub path: String,
    /// Size in bytes when the entry is a regular file; `null` otherwise.
    pub bytes: Option<u64>,
    /// Stable error reason when `bytes` is `null`.
    pub error: Option<String>,
}

/// Read-only metadata summary of the primary save and its backup chain.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct SaveFootprint {
    /// Overall availability.
    pub status: String,
    /// Stable reason when the footprint is partial/unset/unavailable.
    pub reason: Option<String>,
    /// Recorded `save_path` string, matching the status display.
    pub save_path: Option<String>,
    /// Parent directory used for the scan (`"."` for a bare file name).
    pub directory: Option<String>,
    /// Primary save size in bytes; `null` when missing/unreadable.
    pub primary_bytes: Option<u64>,
    /// Number of readable backup files in the bounded window.
    pub backup_count: Option<u64>,
    /// Sum of readable backup sizes in bytes.
    pub backup_bytes: Option<u64>,
    /// Primary plus readable backups; `null` when any part is unknown.
    pub total_bytes: Option<u64>,
    /// Bounded rows sorted by name and path.
    pub files: Vec<SaveFootprintFile>,
}

impl SaveFootprint {
    fn unavailable(reason: &str, save_path: Option<String>, directory: Option<String>) -> Self {
        Self {
            status: SaveFootprintStatus::Unavailable.as_str().to_string(),
            reason: Some(reason.to_string()),
            save_path,
            directory,
            primary_bytes: None,
            backup_count: None,
            backup_bytes: None,
            total_bytes: None,
            files: Vec::new(),
        }
    }

    fn unset(reason: &str, save_path: Option<String>) -> Self {
        Self {
            status: SaveFootprintStatus::Unset.as_str().to_string(),
            reason: Some(reason.to_string()),
            save_path,
            directory: None,
            primary_bytes: None,
            backup_count: None,
            backup_bytes: None,
            total_bytes: None,
            files: Vec::new(),
        }
    }
}

enum FootprintEntry {
    File(u64),
    Missing,
    Problem(&'static str),
}

fn inspect_entry(path: &Path) -> FootprintEntry {
    match fs::symlink_metadata(path) {
        Ok(metadata) => {
            if metadata.file_type().is_symlink() {
                FootprintEntry::Problem("symlink")
            } else if !metadata.is_file() {
                FootprintEntry::Problem("not_regular")
            } else {
                FootprintEntry::File(metadata.len())
            }
        }
        Err(error) if error.kind() == io::ErrorKind::NotFound => FootprintEntry::Missing,
        Err(_) => FootprintEntry::Problem("unreadable"),
    }
}

fn sibling_directory(path: &Path) -> &Path {
    path.parent()
        .filter(|parent| !parent.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."))
}

fn footprint_file(
    path: &Path,
    role: &str,
    bytes: Option<u64>,
    error: Option<&str>,
) -> SaveFootprintFile {
    SaveFootprintFile {
        role: role.to_string(),
        name: path.file_name().map_or_else(
            || path.to_string_lossy().into_owned(),
            |name| name.to_string_lossy().into_owned(),
        ),
        path: path.to_string_lossy().into_owned(),
        bytes,
        error: error.map(str::to_string),
    }
}

fn primary_problem_reason(problem: &str) -> &'static str {
    match problem {
        "symlink" => footprint_reasons::PRIMARY_SYMLINK,
        "not_regular" => footprint_reasons::PRIMARY_NOT_REGULAR,
        _ => footprint_reasons::PRIMARY_UNREADABLE,
    }
}

/// Compute the bounded save-storage footprint for a recorded save path.
///
/// This only calls metadata APIs (never opens save files, never follows a
/// candidate symlink, and never creates or removes anything). Candidate names
/// match save rotation: the primary, `<name>.bak`, and `.bak.1` …
/// `.bak.MAX_SAVE_BACKUPS`; everything else beside them is ignored.
#[must_use]
pub fn scan_save_footprint(save_path: Option<&str>) -> SaveFootprint {
    let Some(raw) = save_path else {
        return SaveFootprint::unset(footprint_reasons::SAVE_UNSET, None);
    };
    if raw.is_empty() {
        return SaveFootprint::unset(footprint_reasons::SAVE_UNSET, None);
    }
    let raw_owned = Some(raw.to_string());
    if raw.len() > MAX_SAVE_FOOTPRINT_PATH_BYTES {
        return SaveFootprint::unavailable(footprint_reasons::PATH_TOO_LONG, raw_owned, None);
    }
    let path = Path::new(raw);
    let Some(file_name) = path.file_name() else {
        return SaveFootprint::unavailable(
            footprint_reasons::SAVE_NAME_UNAVAILABLE,
            raw_owned,
            None,
        );
    };
    if file_name.as_encoded_bytes().len() > MAX_SAVE_FOOTPRINT_NAME_BYTES {
        return SaveFootprint::unavailable(footprint_reasons::PATH_TOO_LONG, raw_owned, None);
    }
    let directory = sibling_directory(path);
    let directory_text = Some(directory.to_string_lossy().into_owned());
    match fs::metadata(directory) {
        Ok(metadata) if metadata.is_dir() => {
            // Probe directory readability without reading any file contents or
            // walking entries; an unreadable parent is reported explicitly
            // instead of turning each expected file into a permission error.
            if let Err(error) = fs::read_dir(directory) {
                let reason = if error.kind() == io::ErrorKind::NotFound {
                    footprint_reasons::DIRECTORY_MISSING
                } else {
                    footprint_reasons::DIRECTORY_UNREADABLE
                };
                return SaveFootprint::unavailable(reason, raw_owned, directory_text);
            }
        }
        Ok(_) => {
            return SaveFootprint::unavailable(
                footprint_reasons::DIRECTORY_NOT_DIRECTORY,
                raw_owned,
                directory_text,
            );
        }
        Err(error) if error.kind() == io::ErrorKind::NotFound => {
            return SaveFootprint::unavailable(
                footprint_reasons::DIRECTORY_MISSING,
                raw_owned,
                directory_text,
            );
        }
        Err(_) => {
            return SaveFootprint::unavailable(
                footprint_reasons::DIRECTORY_UNREADABLE,
                raw_owned,
                directory_text,
            );
        }
    }

    let mut files = Vec::with_capacity(MAX_SAVE_FOOTPRINT_FILES);
    let mut reason: Option<&'static str> = None;
    let mut primary_bytes = None;
    match inspect_entry(path) {
        FootprintEntry::File(bytes) => {
            primary_bytes = Some(bytes);
            files.push(footprint_file(path, "primary", Some(bytes), None));
        }
        FootprintEntry::Missing => {
            reason = Some(footprint_reasons::PRIMARY_MISSING);
        }
        FootprintEntry::Problem(problem) => {
            reason = Some(primary_problem_reason(problem));
            files.push(footprint_file(path, "primary", None, Some(problem)));
        }
    }

    let mut backup_count = 0u64;
    let mut backup_bytes = 0u64;
    let mut backups_incomplete = false;
    for index in 0..=MAX_SAVE_BACKUPS {
        let (candidate, role) = if index == 0 {
            (backup_path(path), "backup".to_string())
        } else {
            (numbered_backup_path(path, index), format!("backup.{index}"))
        };
        // The derived `.bak`/`.bak.N` name can exceed the filesystem's
        // component limit when the valid primary name is near 255 bytes. Treat
        // an unrepresentable backup candidate as absent instead of probing it
        // (which would fail with ENAMETOOLONG and fabricate a partial result).
        let derived_fits = candidate
            .file_name()
            .is_some_and(|name| name.as_encoded_bytes().len() <= MAX_SAVE_FOOTPRINT_NAME_BYTES);
        if !derived_fits {
            continue;
        }
        match inspect_entry(&candidate) {
            FootprintEntry::File(bytes) => {
                backup_count += 1;
                backup_bytes = backup_bytes.saturating_add(bytes);
                files.push(footprint_file(&candidate, &role, Some(bytes), None));
            }
            FootprintEntry::Missing => {}
            FootprintEntry::Problem(problem) => {
                backups_incomplete = true;
                if reason.is_none() {
                    reason = Some(footprint_reasons::BACKUP_UNREADABLE);
                }
                files.push(footprint_file(&candidate, &role, None, Some(problem)));
            }
        }
    }

    files.sort_by(|left, right| {
        left.name
            .cmp(&right.name)
            .then_with(|| left.path.cmp(&right.path))
            .then_with(|| left.role.cmp(&right.role))
    });
    files.truncate(MAX_SAVE_FOOTPRINT_FILES);

    let backup_count_field = if backups_incomplete {
        None
    } else {
        Some(backup_count)
    };
    let backup_bytes_field = if backups_incomplete {
        None
    } else {
        Some(backup_bytes)
    };
    let total_bytes = match (primary_bytes, backups_incomplete) {
        (Some(primary), false) => Some(primary.saturating_add(backup_bytes)),
        _ => None,
    };
    let status = match (primary_bytes, backups_incomplete) {
        (Some(_), false) if reason.is_none() => SaveFootprintStatus::Ok,
        _ => SaveFootprintStatus::Partial,
    };

    SaveFootprint {
        status: status.as_str().to_string(),
        reason: reason.map(str::to_string),
        save_path: raw_owned,
        directory: directory_text,
        primary_bytes,
        backup_count: backup_count_field,
        backup_bytes: backup_bytes_field,
        total_bytes,
        files,
    }
}

/// Read-only content identity reported by a listener heartbeat.
///
/// `kind` is `"base"` when the served world has no live content pack, `"live"`
/// when one is served, and `"read_only"` for a D-035 world opened with
/// `--accept-missing-content` while its required live pack is missing or
/// mismatched. For `"base"`, `pack`, `version`, and `checksum` stay
/// `None`/`null` rather than being fabricated. A `"live"` world reports the
/// exact pack id, version, and `blake3:<hex>` documents checksum matching the
/// `SERVER_CONTENT_LIVE` startup marker. A `"read_only"` world retains those
/// fields as the saved identity for diagnostics only; it is not served live
/// content. Fields use serde defaults so an older heartbeat without the object
/// stays readable as unknown (`None`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ContentStatus {
    /// `"base"`, `"live"`, or `"read_only"`; `None` when a partial object
    /// omits it.
    #[serde(default)]
    pub kind: Option<String>,
    /// Live pack id, e.g. `copper:age`.
    #[serde(default)]
    pub pack: Option<String>,
    /// Live pack version recorded in the content identity.
    #[serde(default)]
    pub version: Option<String>,
    /// `blake3:<64 hex>` documents checksum for the live pack.
    #[serde(default)]
    pub checksum: Option<String>,
}

/// One listener heartbeat.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Heartbeat {
    pub format_version: u16,
    pub version: String,
    pub commit: String,
    pub pid: u32,
    pub started_unix: u64,
    pub updated_unix: u64,
    pub tick: u64,
    pub day: u64,
    pub clients: u64,
    /// Active per-citizen agents. The served world has no agent layer yet, so
    /// this is the exact count of active agents: zero.
    pub agents: u64,
    /// Active cohort objects. The served world has no cohort layer yet, so this
    /// is the exact count of active cohorts: zero.
    pub cohorts: u64,
    pub population: u64,
    /// Ticks per second over the last heartbeat window.
    pub tps: f64,
    /// Capacity of the bounded recent-TPS trend window.
    #[serde(default = "default_tps_window_size")]
    pub tps_window_size: u32,
    /// Measured intervals currently held in the trend window (0..=window).
    #[serde(default)]
    pub tps_samples: u32,
    /// Average of the measured samples, rounded to three decimals; `None`
    /// while the window is empty.
    #[serde(default)]
    pub tps_avg: Option<f64>,
    /// Minimum of the measured samples, rounded to three decimals.
    #[serde(default)]
    pub tps_min: Option<f64>,
    /// Maximum of the measured samples, rounded to three decimals.
    #[serde(default)]
    pub tps_max: Option<f64>,
    pub save_path: Option<String>,
    pub save_bytes: Option<u64>,
    pub last_save_unix: Option<u64>,
    /// Recommended content identity (`base` vs `live`) of the served world.
    #[serde(default)]
    pub content: Option<ContentStatus>,
    /// Whether operator account authentication (`--accounts`) is enabled.
    #[serde(default)]
    pub auth: Option<bool>,
    /// Whether a persistent ban list (`--bans`) is configured.
    #[serde(default)]
    pub bans_configured: Option<bool>,
    /// Whether the listener serves TLS (`--tls-cert`/`--tls-key`).
    #[serde(default)]
    pub tls_enabled: Option<bool>,
}

impl Heartbeat {
    /// Write this heartbeat atomically through `<path>.tmp` + rename.
    ///
    /// The serialized document is bounded before any byte reaches disk: a
    /// document above [`MAX_STATUS_BYTES`] fails with [`codes::TOO_LARGE`].
    pub fn write_atomic(&self, path: &Path) -> Result<(), StatusError> {
        let bytes = serde_json::to_vec(self)
            .map_err(|error| StatusError::new(codes::INVALID, error.to_string()))?;
        if bytes.len() as u64 > MAX_STATUS_BYTES {
            return Err(StatusError::new(
                codes::TOO_LARGE,
                format!(
                    "heartbeat is {} bytes, cap is {MAX_STATUS_BYTES}",
                    bytes.len()
                ),
            ));
        }
        let temp = appended(path, STATUS_TEMP_SUFFIX);
        let write = || -> io::Result<()> {
            let mut file = fs::File::create(&temp)?;
            file.write_all(&bytes)?;
            file.sync_all()?;
            drop(file);
            replace_rename(&temp, path)
        };
        write().map_err(|error| {
            let _ = fs::remove_file(&temp);
            StatusError::new(codes::IO, format!("write {}: {error}", path.display()))
        })
    }

    /// Read one heartbeat with a hard size bound.
    pub fn read(path: &Path) -> Result<Self, StatusError> {
        let file = fs::File::open(path).map_err(|error| {
            StatusError::new(codes::IO, format!("read {}: {error}", path.display()))
        })?;
        let mut bytes = Vec::new();
        file.take(MAX_STATUS_BYTES + 1)
            .read_to_end(&mut bytes)
            .map_err(|error| {
                StatusError::new(codes::IO, format!("read {}: {error}", path.display()))
            })?;
        if bytes.len() as u64 > MAX_STATUS_BYTES {
            return Err(StatusError::new(
                codes::TOO_LARGE,
                format!("heartbeat exceeds {MAX_STATUS_BYTES} bytes"),
            ));
        }
        let heartbeat: Self = serde_json::from_slice(&bytes).map_err(|error| {
            StatusError::new(codes::INVALID, format!("parse {}: {error}", path.display()))
        })?;
        if heartbeat.format_version != STATUS_FORMAT_VERSION {
            return Err(StatusError::new(
                codes::INVALID,
                format!(
                    "unsupported heartbeat version {}, expected {STATUS_FORMAT_VERSION}",
                    heartbeat.format_version
                ),
            ));
        }
        Ok(heartbeat)
    }
}

/// Rename over an existing destination, retrying after a remove on platforms
/// where an existing target is not atomically replaceable.
fn replace_rename(from: &Path, to: &Path) -> io::Result<()> {
    match fs::rename(from, to) {
        Ok(()) => Ok(()),
        Err(error)
            if matches!(
                error.kind(),
                io::ErrorKind::AlreadyExists | io::ErrorKind::PermissionDenied
            ) =>
        {
            let _ = fs::remove_file(to);
            fs::rename(from, to)
        }
        Err(error) => Err(error),
    }
}

/// Overall status of one snapshot.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Status {
    /// A fresh heartbeat was read and every reported field is known.
    Ok,
    /// Some fields are unknown, or the heartbeat is stale.
    Partial,
}

impl Status {
    /// Lowercase marker value.
    #[must_use]
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Ok => "ok",
            Self::Partial => "partial",
        }
    }
}

/// Build identity reported by `--status`. It reuses the binary's existing
/// `--version` resolution.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BuildIdentity {
    pub version: String,
    pub commit: String,
}

/// One operational snapshot.
#[derive(Debug, Clone, PartialEq)]
pub struct Snapshot {
    pub status: Status,
    pub version: String,
    pub commit: String,
    pub tick: Option<u64>,
    pub day: Option<u64>,
    pub clients: Option<u64>,
    pub agents: Option<u64>,
    pub cohorts: Option<u64>,
    pub population: Option<u64>,
    pub tps: Option<f64>,
    pub tps_window_size: Option<u32>,
    pub tps_samples: Option<u32>,
    pub tps_avg: Option<f64>,
    pub tps_min: Option<f64>,
    pub tps_max: Option<f64>,
    pub save: Option<String>,
    pub save_path: Option<String>,
    pub uptime: Option<u64>,
    pub bytes: Option<u64>,
    pub last_save_unix: Option<u64>,
    pub updated_unix: Option<u64>,
    pub pid: Option<u32>,
    /// Whether the heartbeat PID still exists, checked at snapshot read time.
    /// `None` means the platform cannot answer or no heartbeat was read.
    pub pid_alive: Option<bool>,
    pub stale: bool,
    pub heartbeat_path: PathBuf,
    pub heartbeat_error: Option<String>,
    pub save_footprint: SaveFootprint,
    /// Content identity reported by the heartbeat; `None` for a missing,
    /// corrupt, or legacy heartbeat that does not carry the field.
    pub content: Option<ContentStatus>,
    /// Whether account authentication was enabled when the heartbeat was
    /// written; `None` when unknown.
    pub auth: Option<bool>,
    /// Whether a ban list was configured when the heartbeat was written.
    pub bans_configured: Option<bool>,
    /// Whether TLS was configured when the heartbeat was written.
    pub tls_enabled: Option<bool>,
}

impl Snapshot {
    fn unknown(identity: &BuildIdentity, path: &Path) -> Self {
        Self {
            status: Status::Partial,
            version: identity.version.clone(),
            commit: identity.commit.clone(),
            tick: None,
            day: None,
            clients: None,
            agents: None,
            cohorts: None,
            population: None,
            tps: None,
            tps_window_size: None,
            tps_samples: None,
            tps_avg: None,
            tps_min: None,
            tps_max: None,
            save: None,
            save_path: None,
            uptime: None,
            bytes: None,
            last_save_unix: None,
            updated_unix: None,
            pid: None,
            pid_alive: None,
            stale: false,
            heartbeat_path: path.to_path_buf(),
            heartbeat_error: None,
            save_footprint: SaveFootprint::unavailable(
                footprint_reasons::HEARTBEAT_UNAVAILABLE,
                None,
                None,
            ),
            content: None,
            auth: None,
            bans_configured: None,
            tls_enabled: None,
        }
    }

    fn fill(&mut self, heartbeat: &Heartbeat, now_unix: u64) {
        self.version = heartbeat.version.clone();
        self.commit = heartbeat.commit.clone();
        self.tick = Some(heartbeat.tick);
        self.day = Some(heartbeat.day);
        self.clients = Some(heartbeat.clients);
        self.agents = Some(heartbeat.agents);
        self.cohorts = Some(heartbeat.cohorts);
        self.population = Some(heartbeat.population);
        self.tps = Some(heartbeat.tps);
        self.tps_window_size = Some(heartbeat.tps_window_size);
        self.tps_samples = Some(heartbeat.tps_samples);
        let has_samples = heartbeat.tps_samples > 0;
        self.tps_avg = if has_samples {
            heartbeat.tps_avg.map(round_tps)
        } else {
            None
        };
        self.tps_min = if has_samples {
            heartbeat.tps_min.map(round_tps)
        } else {
            None
        };
        self.tps_max = if has_samples {
            heartbeat.tps_max.map(round_tps)
        } else {
            None
        };
        self.save_path = heartbeat.save_path.clone();
        self.save = heartbeat
            .save_path
            .as_deref()
            .and_then(|raw| Path::new(raw).file_name())
            .map(|name| name.to_string_lossy().into_owned());
        self.uptime = Some(now_unix.saturating_sub(heartbeat.started_unix));
        self.bytes = heartbeat.save_bytes;
        self.last_save_unix = heartbeat.last_save_unix;
        self.updated_unix = Some(heartbeat.updated_unix);
        self.pid = Some(heartbeat.pid);
        self.pid_alive = pid_alive(heartbeat.pid);
        self.save_footprint = scan_save_footprint(heartbeat.save_path.as_deref());
        self.content = heartbeat.content.clone();
        self.auth = heartbeat.auth;
        self.bans_configured = heartbeat.bans_configured;
        self.tls_enabled = heartbeat.tls_enabled;
    }

    /// The exact one-line text marker.
    ///
    /// Fields added after `save` are additive so consumers that parse existing
    /// key=value tokens keep working.
    #[must_use]
    pub fn marker(&self) -> String {
        let number =
            |value: Option<u64>| value.map_or_else(|| "-".to_string(), |value| value.to_string());
        let decimal = |value: Option<f64>| {
            value.map_or_else(|| "-".to_string(), |value| format!("{value:.3}"))
        };
        let tps = self
            .tps
            .map_or_else(|| "-".to_string(), |value| format!("{value:.1}"));
        let save = self.save.as_deref().unwrap_or("-");
        let pid_alive = match self.pid_alive {
            Some(true) => "true",
            Some(false) => "false",
            None => "-",
        };
        let boolean = |value: Option<bool>| match value {
            Some(true) => "true",
            Some(false) => "false",
            None => "-",
        };
        let content_kind = self
            .content
            .as_ref()
            .and_then(|content| content.kind.as_deref())
            .unwrap_or("-");
        let content_pack = self
            .content
            .as_ref()
            .and_then(|content| content.pack.as_deref())
            .unwrap_or("-");
        let content_version = self
            .content
            .as_ref()
            .and_then(|content| content.version.as_deref())
            .unwrap_or("-");
        let content_checksum = self
            .content
            .as_ref()
            .and_then(|content| content.checksum.as_deref())
            .unwrap_or("-");
        format!(
            "SERVER_STATUS status={} version={} commit={} tick={} day={} clients={} agents={} cohorts={} population={} tps={} save={} pid={} pid_alive={} tps_window_size={} tps_samples={} tps_avg={} tps_min={} tps_max={} save_footprint={} save_primary_bytes={} save_backup_count={} save_backup_bytes={} save_total_bytes={} save_footprint_reason={} save_footprint_files={} content={} content_pack={} content_version={} content_checksum={} auth={} bans_configured={} tls_enabled={}",
            self.status.as_str(),
            self.version,
            self.commit,
            number(self.tick),
            number(self.day),
            number(self.clients),
            number(self.agents),
            number(self.cohorts),
            number(self.population),
            tps,
            save,
            number(self.pid.map(u64::from)),
            pid_alive,
            number(self.tps_window_size.map(u64::from)),
            number(self.tps_samples.map(u64::from)),
            decimal(self.tps_avg),
            decimal(self.tps_min),
            decimal(self.tps_max),
            self.save_footprint.status,
            number(self.save_footprint.primary_bytes),
            number(self.save_footprint.backup_count),
            number(self.save_footprint.backup_bytes),
            number(self.save_footprint.total_bytes),
            self.save_footprint.reason.as_deref().unwrap_or("-"),
            self.save_footprint.files.len(),
            content_kind,
            content_pack,
            content_version,
            content_checksum,
            boolean(self.auth),
            boolean(self.bans_configured),
            boolean(self.tls_enabled)
        )
    }

    /// JSON form of this snapshot. Unknown fields are `null`.
    #[must_use]
    pub fn json(&self) -> Value {
        json!({
            "status": self.status.as_str(),
            "version": self.version,
            "commit": self.commit,
            "tick": self.tick,
            "day": self.day,
            "clients": self.clients,
            "agents": self.agents,
            "cohorts": self.cohorts,
            "population": self.population,
            "tps": self.tps,
            "tps_window_size": self.tps_window_size,
            "tps_samples": self.tps_samples,
            "tps_avg": self.tps_avg,
            "tps_min": self.tps_min,
            "tps_max": self.tps_max,
            "save": self.save,
            "uptime": self.uptime,
            "bytes": self.bytes,
            "last_save_unix": self.last_save_unix,
            "save_path": self.save_path,
            "updated_unix": self.updated_unix,
            "pid": self.pid,
            "pid_alive": self.pid_alive,
            "stale": self.stale,
            "heartbeat": self.heartbeat_path.to_string_lossy(),
            "heartbeat_error": self.heartbeat_error,
            "save_footprint": serde_json::to_value(&self.save_footprint).unwrap_or(Value::Null),
            "content": self.content,
            "auth": self.auth,
            "bans_configured": self.bans_configured,
            "tls_enabled": self.tls_enabled,
        })
    }
}

/// Read one snapshot without ever touching a listener or writing a file.
///
/// `now_unix` is injected so tests and callers share one clock decision. A
/// missing, unreadable, oversized, corrupt, or stale heartbeat yields
/// [`Status::Partial`]; a stale heartbeat keeps its last known counters.
#[must_use]
pub fn read_snapshot(path: &Path, identity: &BuildIdentity, now_unix: u64) -> Snapshot {
    let mut snapshot = Snapshot::unknown(identity, path);
    match Heartbeat::read(path) {
        Ok(heartbeat) => {
            snapshot.fill(&heartbeat, now_unix);
            let age = heartbeat_age_secs(path, &heartbeat, now_unix);
            snapshot.stale = age > STATUS_STALE_AFTER_SECS;
            snapshot.status = if snapshot.stale {
                Status::Partial
            } else {
                Status::Ok
            };
        }
        Err(error) => {
            snapshot.heartbeat_error = Some(format!("{}: {}", error.code(), error.message()));
        }
    }
    snapshot
}

fn heartbeat_age_secs(path: &Path, heartbeat: &Heartbeat, now_unix: u64) -> u64 {
    let modified = fs::metadata(path)
        .and_then(|metadata| metadata.modified())
        .ok()
        .and_then(|time| time.duration_since(UNIX_EPOCH).ok())
        .map_or(heartbeat.updated_unix, |age| age.as_secs());
    now_unix.saturating_sub(modified)
}

/// Current Unix time in whole seconds, never zero.
#[must_use]
pub fn clock_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(1, |elapsed| elapsed.as_secs().max(1))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::TcpListener;

    struct TempDir(PathBuf);

    impl TempDir {
        fn new(name: &str) -> Self {
            let path = std::env::temp_dir()
                .join(format!("townsmith-status-{}-{name}", std::process::id()));
            let _ = fs::remove_dir_all(&path);
            fs::create_dir_all(&path).expect("temp status directory");
            Self(path)
        }

        fn file(&self, name: &str) -> PathBuf {
            self.0.join(name)
        }
    }

    impl Drop for TempDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn heartbeat() -> Heartbeat {
        Heartbeat {
            format_version: STATUS_FORMAT_VERSION,
            version: "0.1.0".to_string(),
            commit: "abc1234".to_string(),
            pid: std::process::id(),
            started_unix: 1_796_000_000,
            updated_unix: 1_796_000_042,
            tick: 17,
            day: 3,
            clients: 2,
            agents: 0,
            cohorts: 0,
            population: 3277,
            tps: 1.5,
            tps_window_size: TPS_TREND_WINDOW as u32,
            tps_samples: 3,
            tps_avg: Some(1.667),
            tps_min: Some(1.0),
            tps_max: Some(2.5),
            save_path: Some("/srv/townsmith/world.json".to_string()),
            save_bytes: Some(576),
            last_save_unix: Some(1_796_000_040),
            content: Some(ContentStatus {
                kind: Some("base".to_string()),
                pack: None,
                version: None,
                checksum: None,
            }),
            auth: Some(false),
            bans_configured: Some(false),
            tls_enabled: Some(false),
        }
    }

    fn identity() -> BuildIdentity {
        BuildIdentity {
            version: "0.1.0".to_string(),
            commit: "abc1234".to_string(),
        }
    }

    #[test]
    fn heartbeat_write_read_round_trips_in_a_temp_dir() {
        let dir = TempDir::new("roundtrip");
        let path = dir.file("world.status.json");
        let expected = heartbeat();
        expected.write_atomic(&path).expect("write heartbeat");

        let read = Heartbeat::read(&path).expect("read heartbeat");
        assert_eq!(read, expected);
        assert!(!dir.file("world.status.json.tmp").exists(), "temp removed");
    }

    #[test]
    fn heartbeat_is_stale_by_mtime_not_document_clock() {
        let dir = TempDir::new("stale");
        let path = dir.file("world.status.json");
        let mut hb = heartbeat();
        hb.updated_unix = 1_796_000_042;
        hb.write_atomic(&path).expect("write heartbeat");

        let now = clock_secs();
        let fresh = read_snapshot(&path, &identity(), now);
        assert_eq!(fresh.status, Status::Ok);
        assert!(!fresh.stale);

        let old = now.saturating_sub(STATUS_STALE_AFTER_SECS + 5);
        set_mtime(&path, old);
        let stale = read_snapshot(&path, &identity(), now);
        assert_eq!(stale.status, Status::Partial);
        assert!(stale.stale);
        assert_eq!(stale.tick, Some(17), "last known counters remain visible");
    }

    #[test]
    fn missing_heartbeat_is_partial_and_serializes_unknowns_as_null() {
        let dir = TempDir::new("missing");
        let path = dir.file("absent.status.json");
        let snapshot = read_snapshot(&path, &identity(), 1_796_000_050);
        assert_eq!(snapshot.status, Status::Partial);
        let json = snapshot.json();
        for key in [
            "tick",
            "day",
            "clients",
            "agents",
            "cohorts",
            "population",
            "tps",
            "tps_window_size",
            "tps_samples",
            "tps_avg",
            "tps_min",
            "tps_max",
            "pid",
            "pid_alive",
            "save",
            "uptime",
            "bytes",
            "last_save_unix",
        ] {
            assert!(json[key].is_null(), "{key} must be null when unknown");
        }
        assert_eq!(json["version"], "0.1.0");
        assert_eq!(json["commit"], "abc1234");
        assert_eq!(json["status"], "partial");
        assert!(snapshot.marker().contains(" tick=- day=- clients=- "));
        assert!(snapshot.marker().ends_with(
            " tps=- save=- pid=- pid_alive=- tps_window_size=- tps_samples=- tps_avg=- tps_min=- tps_max=- save_footprint=unavailable save_primary_bytes=- save_backup_count=- save_backup_bytes=- save_total_bytes=- save_footprint_reason=heartbeat_unavailable save_footprint_files=0 content=- content_pack=- content_version=- content_checksum=- auth=- bans_configured=- tls_enabled=-"
        ));
        for key in ["content", "auth", "bans_configured", "tls_enabled"] {
            assert!(json[key].is_null(), "{key} must be null when unknown");
        }
        let footprint = &json["save_footprint"];
        assert_eq!(footprint["status"], "unavailable");
        assert_eq!(footprint["reason"], "heartbeat_unavailable");
        for key in [
            "primary_bytes",
            "backup_count",
            "backup_bytes",
            "total_bytes",
            "save_path",
            "directory",
        ] {
            assert!(footprint[key].is_null(), "footprint {key} must be null");
        }
        assert_eq!(footprint["files"], json!([]));
    }

    #[test]
    fn corrupt_and_oversized_heartbeats_are_partial() {
        let dir = TempDir::new("corrupt");
        let path = dir.file("bad.status.json");
        fs::write(&path, b"{not json").expect("write corrupt heartbeat");
        let snapshot = read_snapshot(&path, &identity(), clock_secs());
        assert_eq!(snapshot.status, Status::Partial);
        assert!(snapshot.heartbeat_error.is_some());

        let large = dir.file("large.status.json");
        fs::write(&large, vec![b' '; (MAX_STATUS_BYTES + 1) as usize]).expect("write large file");
        let error = Heartbeat::read(&large).expect_err("oversized is rejected");
        assert_eq!(error.code(), codes::TOO_LARGE);
    }

    #[test]
    fn json_schema_carries_the_marker_fields_plus_operational_extras() {
        let dir = TempDir::new("schema");
        let path = dir.file("world.status.json");
        let now = 1_796_000_048;
        fs::write(dir.file("world.json"), vec![b' '; 576]).expect("write primary save");
        let mut hb = heartbeat();
        hb.save_path = Some(dir.file("world.json").to_string_lossy().into_owned());
        hb.write_atomic(&path).expect("write heartbeat");
        let snapshot = read_snapshot(&path, &identity(), now);
        let json = snapshot.json();

        for key in [
            "status",
            "version",
            "commit",
            "tick",
            "day",
            "clients",
            "agents",
            "cohorts",
            "population",
            "tps",
            "tps_window_size",
            "tps_samples",
            "tps_avg",
            "tps_min",
            "tps_max",
            "save",
            "uptime",
            "bytes",
            "last_save_unix",
            "pid",
            "pid_alive",
        ] {
            assert!(json.get(key).is_some(), "{key} must be present");
        }
        assert_eq!(json["status"], "ok");
        assert_eq!(json["tick"], 17);
        assert_eq!(json["day"], 3);
        assert_eq!(json["clients"], 2);
        assert_eq!(json["population"], 3277);
        assert_eq!(json["tps"], 1.5);
        assert_eq!(json["tps_window_size"], TPS_TREND_WINDOW);
        assert_eq!(json["tps_samples"], 3);
        assert_eq!(json["tps_avg"], 1.667);
        assert_eq!(json["tps_min"], 1.0);
        assert_eq!(json["tps_max"], 2.5);
        assert_eq!(json["save"], "world.json");
        assert_eq!(json["uptime"], 48);
        assert_eq!(json["bytes"], 576);
        assert_eq!(json["last_save_unix"], 1_796_000_040);
        assert_eq!(json["pid"], std::process::id());
        #[cfg(target_os = "linux")]
        assert_eq!(json["pid_alive"], true);
        #[cfg(not(target_os = "linux"))]
        assert!(json["pid_alive"].is_null());

        let alive = if cfg!(target_os = "linux") {
            "true"
        } else {
            "-"
        };
        assert_eq!(
            snapshot.marker(),
            format!(
                "SERVER_STATUS status=ok version=0.1.0 commit=abc1234 tick=17 day=3 clients=2 agents=0 cohorts=0 population=3277 tps=1.5 save=world.json pid={} pid_alive={} tps_window_size=12 tps_samples=3 tps_avg=1.667 tps_min=1.000 tps_max=2.500 save_footprint=ok save_primary_bytes=576 save_backup_count=0 save_backup_bytes=0 save_total_bytes=576 save_footprint_reason=- save_footprint_files=1 content=base content_pack=- content_version=- content_checksum=- auth=false bans_configured=false tls_enabled=false",
                std::process::id(),
                alive
            )
        );
        let footprint = &json["save_footprint"];
        assert_eq!(footprint["status"], "ok");
        assert!(footprint["reason"].is_null());
        assert_eq!(footprint["primary_bytes"], 576);
        assert_eq!(footprint["backup_count"], 0);
        assert_eq!(footprint["backup_bytes"], 0);
        assert_eq!(footprint["total_bytes"], 576);
        assert_eq!(footprint["files"].as_array().map(Vec::len), Some(1));
        assert_eq!(footprint["files"][0]["role"], "primary");
    }

    #[test]
    fn legacy_heartbeat_without_trend_fields_parses_with_empty_window() {
        let dir = TempDir::new("legacy");
        let path = dir.file("legacy.status.json");
        let legacy = r#"{"format_version":1,"version":"0.1.0","commit":"abc1234","pid":42,"started_unix":100,"updated_unix":160,"tick":23,"day":4,"clients":3,"agents":0,"cohorts":0,"population":3277,"tps":2.5,"save_path":"/srv/world.json","save_bytes":576,"last_save_unix":150}"#;
        fs::write(&path, legacy).expect("write legacy heartbeat");
        let parsed = Heartbeat::read(&path).expect("legacy heartbeat parses");
        assert_eq!(parsed.tps, 2.5);
        assert_eq!(parsed.tps_window_size, TPS_TREND_WINDOW as u32);
        assert_eq!(parsed.tps_samples, 0);
        assert_eq!(parsed.tps_avg, None);
        assert_eq!(parsed.tps_min, None);
        assert_eq!(parsed.tps_max, None);
        assert_eq!(parsed.content, None);
        assert_eq!(parsed.auth, None);
        assert_eq!(parsed.bans_configured, None);
        assert_eq!(parsed.tls_enabled, None);
        let snapshot = read_snapshot(&path, &identity(), 170);
        let json = snapshot.json();
        for key in ["content", "auth", "bans_configured", "tls_enabled"] {
            assert!(json[key].is_null(), "legacy {key} must be null");
        }
        assert!(snapshot.marker().ends_with(
            " content=- content_pack=- content_version=- content_checksum=- auth=- bans_configured=- tls_enabled=-"
        ));
    }

    #[test]
    fn live_and_base_content_identity_round_trip_with_auth_and_tls_flags() {
        let dir = TempDir::new("identity");
        let path = dir.file("world.status.json");
        let mut hb = heartbeat();
        hb.content = Some(ContentStatus {
            kind: Some("live".to_string()),
            pack: Some("copper:age".to_string()),
            version: Some("0.1.0".to_string()),
            checksum: Some(
                "blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0"
                    .to_string(),
            ),
        });
        hb.auth = Some(true);
        hb.bans_configured = Some(true);
        hb.tls_enabled = Some(true);
        hb.write_atomic(&path).expect("write heartbeat");
        let snapshot = read_snapshot(&path, &identity(), 1_796_000_048);
        let json = snapshot.json();
        assert_eq!(snapshot.content, hb.content);
        assert_eq!(snapshot.auth, Some(true));
        assert_eq!(snapshot.bans_configured, Some(true));
        assert_eq!(snapshot.tls_enabled, Some(true));
        assert_eq!(json["content"]["kind"], "live");
        assert_eq!(json["content"]["pack"], "copper:age");
        assert_eq!(json["content"]["version"], "0.1.0");
        assert_eq!(
            json["content"]["checksum"],
            "blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0"
        );
        assert_eq!(json["auth"], true);
        assert_eq!(json["bans_configured"], true);
        assert_eq!(json["tls_enabled"], true);
        let marker = snapshot.marker();
        assert!(
            marker.ends_with(
                " content=live content_pack=copper:age content_version=0.1.0 content_checksum=blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0 auth=true bans_configured=true tls_enabled=true"
            ),
            "{marker}"
        );
        assert_eq!(marker, snapshot.marker(), "marker is deterministic");
        assert_eq!(json, snapshot.json(), "json is deterministic");

        hb.content = Some(ContentStatus {
            kind: Some("base".to_string()),
            pack: None,
            version: None,
            checksum: None,
        });
        hb.auth = Some(false);
        hb.bans_configured = Some(false);
        hb.tls_enabled = Some(false);
        hb.write_atomic(&path).expect("write base heartbeat");
        let base = read_snapshot(&path, &identity(), 1_796_000_048);
        let base_json = base.json();
        assert_eq!(base_json["content"]["kind"], "base");
        for key in ["pack", "version", "checksum"] {
            assert!(
                base_json["content"][key].is_null(),
                "base content {key} must be null"
            );
        }
        assert_eq!(base_json["auth"], false);
        assert_eq!(base_json["bans_configured"], false);
        assert_eq!(base_json["tls_enabled"], false);
        assert!(base.marker().ends_with(
            " content=base content_pack=- content_version=- content_checksum=- auth=false bans_configured=false tls_enabled=false"
        ));
    }

    #[test]
    fn reading_identity_fields_never_writes_files() {
        let dir = TempDir::new("read-only-identity");
        let path = dir.file("world.status.json");
        let mut hb = heartbeat();
        hb.content = Some(ContentStatus {
            kind: Some("live".to_string()),
            pack: Some("copper:age".to_string()),
            version: Some("0.1.0".to_string()),
            checksum: Some("blake3:abc".to_string()),
        });
        hb.write_atomic(&path).expect("write heartbeat");
        let before = fs::read(&path).expect("read before");
        let snapshot = read_snapshot(&path, &identity(), clock_secs());
        let after = fs::read(&path).expect("read after");
        assert_eq!(before, after, "status read must not rewrite heartbeat");
        assert!(!dir.file("world.status.json.tmp").exists());
        assert_eq!(
            snapshot.content.and_then(|c| c.kind).as_deref(),
            Some("live")
        );
    }

    #[test]
    fn pid_liveness_reports_current_and_rejects_missing_without_panic() {
        #[cfg(target_os = "linux")]
        assert_eq!(pid_alive(std::process::id()), Some(true));
        assert_eq!(pid_alive(0), Some(false));
        #[cfg(target_os = "linux")]
        assert_eq!(pid_alive(u32::MAX), Some(false));
        #[cfg(not(target_os = "linux"))]
        assert_eq!(pid_alive(u32::MAX), None);
    }

    #[test]
    fn snapshot_reports_absent_pid_as_not_alive_or_unknown() {
        let dir = TempDir::new("dead-pid");
        let path = dir.file("world.status.json");
        let mut hb = heartbeat();
        hb.pid = u32::MAX;
        hb.write_atomic(&path).expect("write heartbeat");
        let snapshot = read_snapshot(&path, &identity(), clock_secs());
        let json = snapshot.json();
        assert_eq!(json["pid"], u32::MAX);
        #[cfg(target_os = "linux")]
        {
            assert_eq!(json["pid_alive"], false);
            assert!(snapshot.marker().contains(" pid_alive=false "));
        }
        #[cfg(not(target_os = "linux"))]
        {
            assert!(json["pid_alive"].is_null());
            assert!(snapshot.marker().contains(" pid_alive=- "));
        }
    }

    #[test]
    fn tps_trend_is_empty_until_a_measured_interval_exists() {
        let mut trend = TpsTrend::default();
        let summary = trend.summary();
        assert_eq!(summary.window_size, TPS_TREND_WINDOW as u32);
        assert_eq!(summary.sample_count, 0);
        assert_eq!(summary.avg, None);
        assert_eq!(summary.min, None);
        assert_eq!(summary.max, None);
        assert!(trend.is_empty());

        assert_eq!(trend.record_interval(10, Duration::ZERO), None);
        trend.record_rate(f64::NAN);
        trend.record_rate(-1.0);
        assert!(trend.is_empty());
        assert_eq!(trend.summary().avg, None);
    }

    #[test]
    fn tps_trend_window_is_bounded_and_wraps_in_ingestion_order() {
        let mut trend = TpsTrend::default();
        for rate in 1..=15 {
            trend.record_rate(rate as f64);
        }
        assert_eq!(trend.sample_count(), TPS_TREND_WINDOW);
        let samples: Vec<f64> = trend.samples().collect();
        assert_eq!(samples.len(), TPS_TREND_WINDOW);
        assert_eq!(samples.first(), Some(&4.0), "oldest sample after wrap");
        assert_eq!(samples.last(), Some(&15.0), "newest sample");

        let summary = trend.summary();
        assert_eq!(summary.window_size, TPS_TREND_WINDOW as u32);
        assert_eq!(summary.sample_count, TPS_TREND_WINDOW as u32);
        assert_eq!(summary.avg, Some(9.5));
        assert_eq!(summary.min, Some(4.0));
        assert_eq!(summary.max, Some(15.0));
    }

    #[test]
    fn tps_trend_rounds_three_decimals_and_handles_backwards_ticks() {
        let mut trend = TpsTrend::default();
        assert_eq!(
            trend.record_interval(5, Duration::from_secs(3)),
            Some(5.0 / 3.0)
        );
        trend.record_interval(2, Duration::from_secs(1));
        trend.record_interval(2, Duration::from_secs(1));
        let summary = trend.summary();
        assert_eq!(summary.sample_count, 3);
        assert_eq!(summary.avg, Some(1.889));
        assert_eq!(summary.min, Some(1.667));
        assert_eq!(summary.max, Some(2.0));

        // A rolled-back tick cannot underflow; it is an honest zero-rate sample.
        assert_eq!(
            trend.record_ticks(100, 90, Duration::from_secs(1)),
            Some(0.0)
        );
        assert_eq!(trend.sample_count(), 4);
        assert_eq!(trend.summary().min, Some(0.0));
        assert_eq!(trend.record_ticks(0, 10, Duration::ZERO), None);
        assert_eq!(trend.sample_count(), 4);
    }

    #[test]
    fn status_path_resolution_prefers_explicit_then_save_then_default() {
        let explicit = Path::new("/tmp/explicit.status.json");
        let save = Path::new("/srv/townsmith/world.json");
        assert_eq!(
            resolve_path(Some(explicit), Some(save)),
            PathBuf::from(explicit)
        );
        assert_eq!(
            resolve_path(None, Some(save)),
            PathBuf::from("/srv/townsmith/world.json.status.json")
        );
        assert_eq!(resolve_path(None, None), default_status_path());
        assert_eq!(
            default_status_path(),
            std::env::temp_dir().join(DEFAULT_STATUS_FILE)
        );
    }

    #[test]
    fn reading_status_never_blocks_on_a_bound_listener() {
        let dir = TempDir::new("no-connect");
        let path = dir.file("world.status.json");
        heartbeat().write_atomic(&path).expect("write heartbeat");
        // Bound but never accepted: a client would block in connect/read; the
        // status path is pure file I/O and must return immediately.
        let listener = TcpListener::bind(("127.0.0.1", 0)).expect("bind listener");
        let started = std::time::Instant::now();
        let snapshot = read_snapshot(&path, &identity(), clock_secs());
        drop(listener);
        assert_eq!(snapshot.status, Status::Ok);
        assert!(
            started.elapsed() < Duration::from_secs(1),
            "status must not wait on a listener"
        );
    }

    #[test]
    fn footprint_primary_only_reports_exact_bytes_without_reading_contents() {
        let dir = TempDir::new("footprint-primary");
        let save = dir.file("world.json");
        fs::write(&save, b"not json at all").expect("write primary");
        let footprint = scan_save_footprint(Some(save.to_str().unwrap()));
        assert_eq!(footprint.status, "ok");
        assert_eq!(footprint.reason, None);
        assert_eq!(footprint.primary_bytes, Some(15));
        assert_eq!(footprint.backup_count, Some(0));
        assert_eq!(footprint.backup_bytes, Some(0));
        assert_eq!(footprint.total_bytes, Some(15));
        assert_eq!(footprint.files.len(), 1);
        assert_eq!(footprint.files[0].role, "primary");
        assert_eq!(footprint.files[0].name, "world.json");
        assert_eq!(footprint.files[0].bytes, Some(15));
        assert_eq!(footprint.files[0].error, None);
    }

    #[test]
    fn footprint_counts_bak_and_bounded_rotations_and_ignores_extras() {
        let dir = TempDir::new("footprint-rotations");
        let save = dir.file("world.json");
        fs::write(&save, vec![0u8; 10]).expect("primary");
        fs::write(dir.file("world.json.bak"), vec![0u8; 20]).expect("bak");
        fs::write(dir.file("world.json.bak.1"), vec![0u8; 30]).expect("bak.1");
        fs::write(dir.file("world.json.bak.2"), vec![0u8; 40]).expect("bak.2");
        fs::write(dir.file("world.json.bak.10"), vec![0u8; 50]).expect("bak.10");
        // Outside the rotation window or unrelated names: ignored, not errors.
        fs::write(dir.file("world.json.bak.0"), vec![0u8; 1]).expect("bak.0");
        fs::write(dir.file("world.json.bak.11"), vec![0u8; 1]).expect("bak.11");
        fs::write(dir.file("world.json.bak.x"), vec![0u8; 1]).expect("bak.x");
        fs::write(dir.file("world.json.tmp"), vec![0u8; 1]).expect("tmp");
        fs::write(dir.file("other.json"), vec![0u8; 1]).expect("other");
        fs::create_dir(dir.file("world.json.bak.dir")).expect("dir extra");

        let footprint = scan_save_footprint(Some(save.to_str().unwrap()));
        assert_eq!(footprint.status, "ok");
        assert_eq!(footprint.reason, None);
        assert_eq!(footprint.primary_bytes, Some(10));
        assert_eq!(footprint.backup_count, Some(4));
        assert_eq!(footprint.backup_bytes, Some(140));
        assert_eq!(footprint.total_bytes, Some(150));
        assert_eq!(footprint.files.len(), 5);
        let names: Vec<&str> = footprint
            .files
            .iter()
            .map(|row| row.name.as_str())
            .collect();
        assert_eq!(
            names,
            vec![
                "world.json",
                "world.json.bak",
                "world.json.bak.1",
                "world.json.bak.10",
                "world.json.bak.2",
            ],
            "rows sorted deterministically by name"
        );
        assert_eq!(footprint.files[2].role, "backup.1");
        assert_eq!(footprint.files[3].role, "backup.10");
    }

    #[test]
    fn footprint_accepts_a_maximum_length_primary_without_derived_backup_errors() {
        let dir = TempDir::new("footprint-max-name");
        let name = "s".repeat(MAX_SAVE_FOOTPRINT_NAME_BYTES);
        let save = dir.file(&name);
        fs::write(&save, b"12345").expect("max-length primary");
        let footprint = scan_save_footprint(Some(save.to_str().unwrap()));
        assert_eq!(footprint.status, "ok");
        assert_eq!(footprint.reason, None);
        assert_eq!(footprint.primary_bytes, Some(5));
        assert_eq!(footprint.backup_count, Some(0));
        assert_eq!(footprint.backup_bytes, Some(0));
        assert_eq!(footprint.total_bytes, Some(5));
        assert_eq!(footprint.files.len(), 1);
        assert_eq!(footprint.files[0].role, "primary");
        assert_eq!(footprint.files[0].bytes, Some(5));
        assert_eq!(footprint.files[0].error, None);
    }

    #[test]
    fn footprint_missing_primary_is_partial_with_nulls_and_keeps_backups() {
        let dir = TempDir::new("footprint-missing-primary");
        let save = dir.file("world.json");
        fs::write(dir.file("world.json.bak"), vec![0u8; 9]).expect("bak");
        let footprint = scan_save_footprint(Some(save.to_str().unwrap()));
        assert_eq!(footprint.status, "partial");
        assert_eq!(footprint.reason.as_deref(), Some("primary_missing"));
        assert_eq!(footprint.primary_bytes, None);
        assert_eq!(footprint.backup_count, Some(1));
        assert_eq!(footprint.backup_bytes, Some(9));
        assert_eq!(footprint.total_bytes, None);
        assert_eq!(footprint.files.len(), 1);
        assert_eq!(footprint.files[0].role, "backup");

        let empty = TempDir::new("footprint-empty-dir");
        let empty_save = empty.file("world.json");
        let footprint = scan_save_footprint(Some(empty_save.to_str().unwrap()));
        assert_eq!(footprint.status, "partial");
        assert_eq!(footprint.reason.as_deref(), Some("primary_missing"));
        assert_eq!(footprint.backup_count, Some(0));
        assert_eq!(footprint.backup_bytes, Some(0));
        assert_eq!(footprint.total_bytes, None);
        assert!(footprint.files.is_empty());
    }

    #[test]
    fn footprint_reports_missing_unreadable_and_oversized_paths_without_zeroes() {
        let dir = TempDir::new("footprint-bad-paths");
        let missing_dir_save = dir.file("absent").join("world.json");
        let missing = scan_save_footprint(Some(missing_dir_save.to_str().unwrap()));
        assert_eq!(missing.status, "unavailable");
        assert_eq!(missing.reason.as_deref(), Some("directory_missing"));
        assert_eq!(missing.primary_bytes, None);
        assert_eq!(missing.backup_count, None);
        assert_eq!(missing.backup_bytes, None);
        assert_eq!(missing.total_bytes, None);

        let not_dir = dir.file("plain-file");
        fs::write(&not_dir, b"x").expect("plain file");
        let not_dir_save = not_dir.join("world.json");
        let not_dir = scan_save_footprint(Some(not_dir_save.to_str().unwrap()));
        assert_eq!(not_dir.status, "unavailable");
        assert_eq!(not_dir.reason.as_deref(), Some("directory_not_directory"));
        assert_eq!(not_dir.total_bytes, None);

        let too_long = format!("/tmp/{}", "a".repeat(MAX_SAVE_FOOTPRINT_PATH_BYTES + 1));
        let long = scan_save_footprint(Some(&too_long));
        assert_eq!(long.status, "unavailable");
        assert_eq!(long.reason.as_deref(), Some("path_too_long"));
        assert_eq!(long.total_bytes, None);

        let long_name = dir.file(&"n".repeat(MAX_SAVE_FOOTPRINT_NAME_BYTES + 1));
        let long_name = scan_save_footprint(Some(long_name.to_str().unwrap()));
        assert_eq!(long_name.status, "unavailable");
        assert_eq!(long_name.reason.as_deref(), Some("path_too_long"));
        assert_eq!(long_name.primary_bytes, None);

        let unset = scan_save_footprint(None);
        assert_eq!(unset.status, "unset");
        assert_eq!(unset.reason.as_deref(), Some("save_unset"));
        assert_eq!(unset.backup_count, None);
        let empty = scan_save_footprint(Some(""));
        assert_eq!(empty.status, "unset");
    }

    #[cfg(unix)]
    #[test]
    fn footprint_does_not_traverse_symlink_saves() {
        use std::os::unix::fs::symlink;

        let dir = TempDir::new("footprint-symlink");
        let target = dir.file("target.json");
        fs::write(&target, vec![0u8; 33]).expect("target");
        let link = dir.file("world.json");
        symlink(&target, &link).expect("symlink");
        let footprint = scan_save_footprint(Some(link.to_str().unwrap()));
        assert_eq!(footprint.status, "partial");
        assert_eq!(footprint.reason.as_deref(), Some("primary_symlink"));
        assert_eq!(footprint.primary_bytes, None);
        assert_eq!(footprint.total_bytes, None);
        assert_eq!(footprint.files.len(), 1);
        assert_eq!(footprint.files[0].bytes, None);
        assert_eq!(footprint.files[0].error.as_deref(), Some("symlink"));
    }

    #[test]
    fn footprint_json_shape_is_stable_and_relative_paths_match_status_display() {
        let dir = TempDir::new("footprint-json");
        let save = dir.file("world.json");
        fs::write(&save, vec![0u8; 7]).expect("primary");
        let value = serde_json::to_value(scan_save_footprint(Some(save.to_str().unwrap())))
            .expect("footprint json");
        for key in [
            "status",
            "reason",
            "save_path",
            "directory",
            "primary_bytes",
            "backup_count",
            "backup_bytes",
            "total_bytes",
            "files",
        ] {
            assert!(value.get(key).is_some(), "missing footprint key {key}");
        }
        let row = &value["files"][0];
        for key in ["role", "name", "path", "bytes", "error"] {
            assert!(row.get(key).is_some(), "missing row key {key}");
        }
        assert!(row["error"].is_null());

        let relative_name = format!("townsmith-footprint-absent-{}.json", std::process::id());
        let relative = scan_save_footprint(Some(&relative_name));
        assert_eq!(relative.save_path.as_deref(), Some(relative_name.as_str()));
        assert_eq!(relative.directory.as_deref(), Some("."));
        assert_eq!(relative.status, "partial");
        assert_eq!(relative.reason.as_deref(), Some("primary_missing"));
        assert!(relative.files.is_empty());
    }

    #[test]
    fn stale_and_partial_status_keep_footprint_additive() {
        let dir = TempDir::new("footprint-stale");
        let save = dir.file("world.json");
        fs::write(&save, vec![0u8; 12]).expect("primary");
        let path = dir.file("world.status.json");
        let mut hb = heartbeat();
        hb.save_path = Some(save.to_string_lossy().into_owned());
        hb.write_atomic(&path).expect("write heartbeat");
        let now = clock_secs();
        set_mtime(&path, now.saturating_sub(STATUS_STALE_AFTER_SECS + 5));
        let snapshot = read_snapshot(&path, &identity(), now);
        assert_eq!(snapshot.status, Status::Partial);
        assert!(snapshot.stale);
        assert_eq!(snapshot.tick, Some(17));
        assert_eq!(snapshot.save_footprint.status, "ok");
        assert_eq!(snapshot.save_footprint.primary_bytes, Some(12));
        assert!(snapshot.marker().contains(
            " save_footprint=ok save_primary_bytes=12 save_backup_count=0 save_backup_bytes=0 save_total_bytes=12 save_footprint_reason=- save_footprint_files=1 content=base content_pack=- content_version=- content_checksum=- auth=false bans_configured=false tls_enabled=false"
        ));
    }

    fn set_mtime(path: &Path, unix_seconds: u64) {
        let file = fs::File::options()
            .write(true)
            .open(path)
            .expect("open heartbeat for mtime");
        let times =
            fs::FileTimes::new().set_modified(UNIX_EPOCH + Duration::from_secs(unix_seconds));
        file.set_times(times).expect("set heartbeat mtime");
    }
}
