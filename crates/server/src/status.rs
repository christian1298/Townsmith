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
        format!(
            "SERVER_STATUS status={} version={} commit={} tick={} day={} clients={} agents={} cohorts={} population={} tps={} save={} pid={} pid_alive={} tps_window_size={} tps_samples={} tps_avg={} tps_min={} tps_max={}",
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
            decimal(self.tps_max)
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
        assert!(snapshot
            .marker()
            .ends_with(" tps=- save=- pid=- pid_alive=- tps_window_size=- tps_samples=- tps_avg=- tps_min=- tps_max=-"));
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
        heartbeat().write_atomic(&path).expect("write heartbeat");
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
                "SERVER_STATUS status=ok version=0.1.0 commit=abc1234 tick=17 day=3 clients=2 agents=0 cohorts=0 population=3277 tps=1.5 save=world.json pid={} pid_alive={} tps_window_size=12 tps_samples=3 tps_avg=1.667 tps_min=1.000 tps_max=2.500",
                std::process::id(),
                alive
            )
        );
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
