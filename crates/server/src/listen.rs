//! Listen mode: accept protocol v0 sessions for one authoritative world and
//! optionally persist it.
//!
//! Connections run concurrently against one shared world. Each accepted socket
//! gets its own reader thread, writer thread, and bounded outbound queue; the
//! shared world is serialized per command under a mutex. An accepted `chat`
//! command is pushed as the existing `chat_sent` frame to every other live
//! session that completed `hello`; `chat_since` remains the reconnect
//! catch-up path.
//!
//! When a save path is configured, the world is saved on every non-empty
//! session end (disconnect, EOF, an idle timeout, or a failed response write)
//! and optionally every `autosave_ticks` accepted tick changes. A session that
//! read no command frame (a port probe or cancelled connect) writes no save.
//!
//! When a [`ListenConfig::journal`] is supplied, every decoded command is
//! appended to it after the shared world lock is released and before its
//! responses are queued, and the run **closes** it exactly once with the
//! clean-shutdown marker. Decode failures never reach the world, so they are
//! not journaled. An append failure is reported as
//! `SERVER_JOURNAL status=error action=append code=<code>` and never changes
//! the response, session, or save path (D-040 is proposed: the journal is an
//! observation channel, not a source of authority).
//!
//! When a [`ListenConfig::tls`] is supplied the same sessions are served over
//! TLS (docs/83). The handshake runs on the session thread before a connection
//! id is issued, so a failed handshake closes only that socket and never
//! reaches the world, the registry, or the save path. The default —
//! `tls: None` — is the unchanged plaintext listener.

use std::collections::BTreeMap;
use std::io;
use std::io::Read;
#[cfg(test)]
use std::io::Write;
use std::net::{IpAddr, Ipv4Addr, Shutdown, SocketAddr, TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard};
use std::thread;
use std::time::{Duration, Instant};

use core_city::journal::JournalEntry;
use core_city::player::PlayerId;

use crate::journal::{codes as journal_codes, JournalRuntime, JournalRuntimeError};
use crate::protocol::{
    codes, configure_stream, decode_client_command, read_frame, read_json_frame, write_json_frame,
    ClientCommand, FrameError, ServerMessage, LOOPBACK_SEED, PROTOCOL_VERSION, SESSION_IO_TIMEOUT,
};
use crate::save::{codes as save_codes, temp_path, SaveReport};
use crate::status::{
    ContentStatus, Heartbeat, HeartbeatConfig, TpsTrend, STATUS_FORMAT_VERSION,
    STATUS_HEARTBEAT_INTERVAL,
};
use crate::tls::TlsConfig;
use crate::world::{canonical_command_checksum, ClientRole, CommandDecision, ServerWorld};

// Bounded per-connection outbound queue drained by the session writer thread.
mod outbound;

// TLS session loop (docs/83). Plaintext sessions never enter this module.
mod tls_session;

// Bounded journal rollback boundaries (D-040).
mod rollback;

// Deterministic rollback smoke shared by the binary and integration tests.
mod rollback_smoke;

pub use rollback_smoke::{run_rollback_smoke, RollbackSmokeReport};

use rollback::{BoundaryRing, RollbackBoundary};

use outbound::{drain, OutboundError, OutboundQueue};

/// Concurrent unauthenticated connections allowed from one peer IP.
const PRE_AUTH_PER_IP: usize = 16;
/// Concurrent unauthenticated connections allowed across the process.
const PRE_AUTH_GLOBAL: usize = 256;
/// Absolute time an accepted connection may remain unauthenticated.
const PRE_AUTH_DEADLINE: Duration = Duration::from_secs(10);
/// Failed TLS handshakes or authentication attempts allowed per peer IP in one
/// window (Q-132).
const IP_ATTEMPT_LIMIT: u32 = 10;
/// Window over which failed attempts count toward the per-IP budget.
const IP_ATTEMPT_WINDOW: Duration = Duration::from_secs(60);
/// Maximum peer IPs tracked by the failed-attempt budget.
const IP_ATTEMPT_TRACKER_CAPACITY: usize = 4_096;
/// Stable pre-auth rejection message for the concurrent connection cap.
const PRE_AUTH_CAP_MESSAGE: &str = "too many unauthenticated connections; retry later";
/// Stable pre-auth rejection message for the per-IP attempt budget.
const RATE_LIMITED_MESSAGE: &str = "too many failed authentication attempts; retry later";

/// Options for one listen run.
#[derive(Debug, Clone, Default)]
pub struct ListenConfig {
    /// Save path. `None` keeps the world in memory only.
    pub save_path: Option<PathBuf>,
    /// Save after this many accepted tick changes. `0` disables periodic saves.
    pub autosave_ticks: u64,
    /// Install a one-shot SIGINT/SIGTERM handler that saves and exits.
    ///
    /// Defaults to `false`. The binary enables it when `--save` is configured;
    /// tests and library callers keep it off so no process-global signal handler
    /// is installed.
    pub shutdown_save: bool,
    /// Optional crash-safe journal (D-040, proposed) shared with the listener.
    ///
    /// `None` — the default — means the listener never touches a journal and
    /// responses, saves, and session accounting are byte-identical to a run
    /// without one. When set, every decoded command is appended once the world
    /// lock is released and before its responses are queued, and the listener
    /// closes it exactly once with the clean-shutdown marker: after the accept
    /// loop returns, and from the shutdown-save handler. The handle is shared,
    /// so the caller keeps ownership and can inspect or reopen the journal
    /// after the run.
    pub journal: Option<Arc<Mutex<JournalRuntime>>>,
    /// Optional TLS server configuration (docs/83).
    ///
    /// `None` — the default — is the plaintext listener, byte for byte. `Some`
    /// serves every accepted connection over TLS: the handshake completes
    /// before a connection id is issued, so a plaintext client or a failed
    /// handshake is closed without touching the world. There is no mixed mode
    /// and no per-connection downgrade.
    pub tls: Option<TlsConfig>,
    /// Capture one bounded journal rollback boundary every this many journal
    /// sequences (D-040).
    ///
    /// `0` — the default — disables the boundary ring, so both
    /// `journal_rollback_preview` and `journal_rollback_apply` report
    /// `journal.unavailable` and the listener behaves exactly as before. A
    /// journal is required for capture; without one the ring stays empty.
    /// Capturing holds the world lock for one `to_save()`.
    pub journal_boundary_entries: u64,
}

/// Summary of one listen run.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ListenReport {
    /// TCP connections accepted.
    ///
    /// A TLS connection whose handshake failed is counted here (it was
    /// accepted) and in [`Self::tls_handshake_failures`].
    pub sessions: u64,
    /// Command frames read.
    pub commands: u64,
    /// Successful writes to the save path.
    pub saves: u64,
    /// Final authoritative tick.
    pub tick: u64,
    /// Final world checksum.
    pub checksum: String,
    /// TLS handshakes that failed and closed without a session.
    ///
    /// Always `0` for a plaintext listener.
    pub tls_handshake_failures: u64,
}

/// Accept concurrent sessions until `max_sessions` is reached.
///
/// The caller owns the bound listener so it can print the real address (useful
/// with port `0`). `max_sessions = None` serves until the process is stopped.
/// Every accepted socket gets a process-local connection id from
/// [`ServerWorld::open_connection`] and runs on its own session thread.
///
/// A session-level failure (socket configuration, a write to a peer that went
/// away, or a framing error) ends **only that session**; the accept loop keeps
/// serving. A save failure ends the loop with an error after active sessions
/// have drained; the previous save and its backup remain on disk.
pub fn run_listen(
    listener: TcpListener,
    world: ServerWorld,
    config: ListenConfig,
    max_sessions: Option<u64>,
) -> io::Result<ListenReport> {
    run_listen_with_heartbeat(listener, world, config, max_sessions, None)
}

/// Serve like [`run_listen`] and, when `heartbeat` is `Some`, refresh the
/// operational status file from a background thread (docs/104).
///
/// The heartbeat is process observation only: it is not a save and never
/// affects the world, protocol, responses, or checksum. `None` is byte-for-byte
/// the historical listener, which keeps library callers and tests unchanged.
pub fn run_listen_with_heartbeat(
    listener: TcpListener,
    world: ServerWorld,
    config: ListenConfig,
    max_sessions: Option<u64>,
    heartbeat: Option<HeartbeatConfig>,
) -> io::Result<ListenReport> {
    let last_saved_tick = world.tick;
    let mut boundaries = BoundaryRing::new(config.journal_boundary_entries);
    if boundaries.is_enabled() {
        boundaries.push(RollbackBoundary {
            last_seq: 0,
            tick: world.tick,
            save: world.to_save(),
        });
    }
    let shared = Arc::new(SharedServer {
        world: Mutex::new(world),
        registry: Mutex::new(SessionRegistry::default()),
        save: Mutex::new(SaveState {
            last_saved_tick,
            saves: 0,
        }),
        config,
        boundaries: Mutex::new(boundaries),
        tls_handshake_failures: Mutex::new(0),
        pre_auth: Arc::new(Mutex::new(PreAuthCaps::default())),
        ip_attempts: Mutex::new(IpAttemptBudget::default()),
    });

    if shared.config.shutdown_save {
        install_shutdown_save(Arc::clone(&shared));
    }

    // Optional operational heartbeat. It samples the shared world and the
    // durable save metadata, and stops before the journal closes so a clean
    // shutdown leaves the last snapshot readable.
    let heartbeat = start_heartbeat(Arc::clone(&shared), heartbeat);

    let result = accept_sessions(&listener, &shared, max_sessions);
    stop_heartbeat(heartbeat);
    // The configured journal is closed once for the whole run, whether the
    // accept loop returned a report or failed. A close failure never masks the
    // failure that ended the run.
    let reason = if result.is_ok() { "shutdown" } else { "error" };
    let closed = close_journal(&shared, reason);
    match (result, closed) {
        (Ok(report), Ok(_)) => Ok(report),
        (Ok(_), Err(error)) => Err(io::Error::other(format!(
            "journal close failed: {}: {error}",
            error.code()
        ))),
        (Err(error), _) => Err(error),
    }
}

/// One running heartbeat thread and its stop flag.
struct HeartbeatHandle {
    stop: Arc<std::sync::atomic::AtomicBool>,
    thread: thread::JoinHandle<()>,
}

/// Start the optional heartbeat thread for this listener.
///
/// `None` when no heartbeat is configured or the thread cannot be spawned. The
/// thread writes immediately on start, so a status read shortly after
/// `SERVER_LISTEN` sees a fresh file.
fn start_heartbeat(
    shared: Arc<SharedServer>,
    config: Option<HeartbeatConfig>,
) -> Option<HeartbeatHandle> {
    let config = config?;
    let path = config.path.clone();
    let stop = Arc::new(std::sync::atomic::AtomicBool::new(false));
    let thread_stop = Arc::clone(&stop);
    let thread_shared = Arc::clone(&shared);
    let thread = thread::Builder::new()
        .name("townsmith-status".to_string())
        .spawn(move || heartbeat_loop(&thread_shared, &config, &thread_stop));
    match thread {
        Ok(thread) => Some(HeartbeatHandle { stop, thread }),
        Err(error) => {
            eprintln!(
                "SERVER_STATUS status=error action=start path={} code={} error={error}",
                path.display(),
                crate::status::codes::IO
            );
            None
        }
    }
}

/// Stop the heartbeat thread and wait for its final write.
fn stop_heartbeat(handle: Option<HeartbeatHandle>) {
    let Some(handle) = handle else {
        return;
    };
    handle.stop.store(true, std::sync::atomic::Ordering::SeqCst);
    handle.thread.thread().unpark();
    let _ = handle.thread.join();
}

/// Refresh the heartbeat once per [`STATUS_HEARTBEAT_INTERVAL`].
///
/// The tick rate is measured from the previous sample, never taken from a
/// configured target. The first sample reports `0.0` because no window has
/// elapsed yet. A write failure is reported once per distinct error and does
/// not stop the listener.
fn heartbeat_loop(
    shared: &Arc<SharedServer>,
    config: &HeartbeatConfig,
    stop: &std::sync::atomic::AtomicBool,
) {
    let started_unix = clock_secs();
    let mut previous: Option<(u64, Instant)> = None;
    let mut trend = TpsTrend::default();
    let mut last_error: Option<String> = None;
    loop {
        let sample = heartbeat_sample(shared, config, started_unix, &mut previous, &mut trend);
        if let Some(heartbeat) = sample {
            match heartbeat.write_atomic(&config.path) {
                Ok(()) => last_error = None,
                Err(error) => {
                    let text = format!("{}: {}", error.code(), error.message());
                    if last_error.as_deref() != Some(text.as_str()) {
                        eprintln!(
                            "SERVER_STATUS status=error action=write path={} code={} error={}",
                            config.path.display(),
                            error.code(),
                            error.message()
                        );
                    }
                    last_error = Some(text);
                }
            }
        }
        if stop.load(std::sync::atomic::Ordering::SeqCst) {
            break;
        }
        thread::park_timeout(STATUS_HEARTBEAT_INTERVAL);
        if stop.load(std::sync::atomic::Ordering::SeqCst) {
            break;
        }
    }
}

/// Build one heartbeat from the shared world and save bookkeeping.
fn heartbeat_sample(
    shared: &Arc<SharedServer>,
    config: &HeartbeatConfig,
    started_unix: u64,
    previous: &mut Option<(u64, Instant)>,
    trend: &mut TpsTrend,
) -> Option<Heartbeat> {
    let world = match shared.lock_world() {
        Ok(world) => world,
        Err(_) => return None,
    };
    let tick = world.tick;
    let days = world.economy.days_elapsed;
    let day = if days.is_finite() && days > 0.0 {
        days.floor() as u64
    } else {
        0
    };
    let clients = world.online_player_count() as u64;
    let population = u64::from(world.population);
    // Content and auth identity are read from the in-memory served world and
    // listener configuration only: no save is opened, no secret leaves the
    // process, and a base-only world reports `base` with null pack fields. A
    // D-035 read-only world retains its saved identity for diagnostics but is
    // reported as `read_only`, never as served `live` content.
    let content = Some(if world.content_read_only {
        match world.content.as_ref() {
            Some(identity) => ContentStatus {
                kind: Some("read_only".to_string()),
                pack: Some(identity.pack_id.clone()),
                version: Some(identity.pack_version.clone()),
                checksum: Some(identity.documents_checksum.clone()),
            },
            None => ContentStatus {
                kind: Some("read_only".to_string()),
                pack: None,
                version: None,
                checksum: None,
            },
        }
    } else {
        match world.content.as_ref() {
            Some(identity) => ContentStatus {
                kind: Some("live".to_string()),
                pack: Some(identity.pack_id.clone()),
                version: Some(identity.pack_version.clone()),
                checksum: Some(identity.documents_checksum.clone()),
            },
            None => ContentStatus {
                kind: Some("base".to_string()),
                pack: None,
                version: None,
                checksum: None,
            },
        }
    });
    let auth_enabled = Some(world.auth.is_some());
    let bans_configured = Some(
        world
            .auth
            .as_ref()
            .and_then(crate::auth::AuthState::bans)
            .is_some(),
    );
    drop(world);
    let tls_enabled = Some(shared.config.tls.is_some());

    // The save is not held open: size and mtime are read from the durable
    // primary, so an operator-side copy or rotation is reflected honestly.
    let save_file = shared.config.save_path.clone();
    let save_path = save_file
        .as_deref()
        .map(|path| path.to_string_lossy().into_owned());
    let (save_bytes, last_save_unix) = save_file
        .as_deref()
        .and_then(|path| std::fs::metadata(path).ok())
        .map_or((None, None), |metadata| {
            let modified = metadata
                .modified()
                .ok()
                .and_then(|time| time.duration_since(std::time::UNIX_EPOCH).ok())
                .map(|age| age.as_secs());
            (Some(metadata.len()), modified)
        });

    let now = Instant::now();
    let tps = match *previous {
        None => 0.0,
        Some((previous_tick, previous_instant)) => {
            let elapsed = now.duration_since(previous_instant);
            trend
                .record_ticks(previous_tick, tick, elapsed)
                .unwrap_or(0.0)
        }
    };
    *previous = Some((tick, now));
    let trend_summary = trend.summary();

    Some(Heartbeat {
        format_version: STATUS_FORMAT_VERSION,
        version: config.version.clone(),
        commit: config.commit.clone(),
        pid: std::process::id(),
        started_unix,
        updated_unix: clock_secs(),
        tick,
        day,
        clients,
        // The served world has no per-agent or per-cohort layer yet; zero is
        // the exact active count, not an estimate.
        agents: 0,
        cohorts: 0,
        population,
        tps,
        tps_window_size: trend_summary.window_size,
        tps_samples: trend_summary.sample_count,
        tps_avg: trend_summary.avg,
        tps_min: trend_summary.min,
        tps_max: trend_summary.max,
        save_path,
        save_bytes,
        last_save_unix,
        content,
        auth: auth_enabled,
        bans_configured,
        tls_enabled,
    })
}

/// Refuse a connection before it receives a world connection id.
///
/// A plaintext peer gets one protocol rejection so a client can report the
/// cause; a TLS peer is closed without a handshake, because sending plaintext
/// JSON into a TLS socket would be a protocol error. Either way the pre-auth
/// slot is released when the local permit drops.
fn reject_pre_auth(mut stream: TcpStream, tls: bool, message: &str) {
    if !tls {
        let _ = configure_stream(&stream);
        let rejection = ServerMessage::Reject {
            code: crate::auth::codes::AUTH_RATE_LIMITED.to_string(),
            message: message.to_string(),
        };
        if write_json_frame(&mut stream, &rejection).is_ok() {
            // Half-close and drain whatever the client already sent so the
            // close does not turn into an RST that discards the rejection.
            // Nonblocking: the accept loop must never wait on a rejected peer.
            let _ = stream.shutdown(Shutdown::Write);
            let _ = stream.set_nonblocking(true);
            let mut sink = [0_u8; 1024];
            let _ = stream.read(&mut sink);
        }
    }
    let _ = stream.shutdown(Shutdown::Both);
}

/// Accept concurrent sessions until `max_sessions` is reached.
///
/// Split from [`run_listen`] so every early `?` still runs the one journal
/// close for the whole run.
fn accept_sessions(
    listener: &TcpListener,
    shared: &Arc<SharedServer>,
    max_sessions: Option<u64>,
) -> io::Result<ListenReport> {
    let mut sessions = 0u64;
    let mut commands = 0u64;
    let mut handles: Vec<thread::JoinHandle<io::Result<u64>>> = Vec::new();
    let mut failure: Option<io::Error> = None;

    loop {
        if max_sessions.is_some_and(|limit| sessions >= limit) || failure.is_some() {
            break;
        }
        let (stream, peer) = listener.accept()?;
        let permit = match shared.acquire_pre_auth(peer.ip()) {
            Ok(permit) => permit,
            Err(message) => {
                reject_pre_auth(stream, shared.config.tls.is_some(), message);
                continue;
            }
        };

        // TLS sessions hand the accepted socket to their own thread and
        // complete the handshake there, so a plaintext peer or a bad
        // certificate never delays the accept loop and never reaches the
        // world. Only the dup used for shutdown is taken here.
        if let Some(tls) = shared.config.tls.clone() {
            let shutdown_stream = match stream.try_clone() {
                Ok(stream) => stream,
                Err(error) => {
                    eprintln!(
                        "SERVER_SESSION status=end reason=shutdown_clone_error code={} message={}",
                        codes::FRAME_IO,
                        error
                    );
                    continue;
                }
            };
            // Counted on accept, not after the handshake: the report answers
            // "how many TCP connections were served", and a failed handshake
            // is counted again in `tls_handshake_failures`.
            sessions += 1;
            let shared = Arc::clone(shared);
            handles.push(thread::spawn(move || {
                tls_session::serve(stream, shutdown_stream, &tls, &shared, permit)
            }));
            reap_finished(&mut handles, &mut commands, &mut failure);
            continue;
        }

        if let Err(error) = configure_stream(&stream) {
            eprintln!("SERVER_LISTEN status=error phase=configure error={error}");
            continue;
        }
        let writer_stream = match stream.try_clone() {
            Ok(stream) => stream,
            Err(error) => {
                eprintln!(
                    "SERVER_SESSION status=end reason=writer_clone_error code={} message={}",
                    codes::FRAME_IO,
                    error
                );
                continue;
            }
        };
        let broadcast_stream = match stream.try_clone() {
            Ok(stream) => stream,
            Err(error) => {
                eprintln!(
                    "SERVER_SESSION status=end reason=push_clone_error code={} message={}",
                    codes::FRAME_IO,
                    error
                );
                continue;
            }
        };

        sessions += 1;
        let (connection_id, queue) = {
            let mut world = shared.lock_world()?;
            let connection_id = world.open_connection();
            world.set_session_ip(connection_id, peer.ip());
            let queue = Arc::new(
                OutboundQueue::new(outbound::DEFAULT_CAPACITY)
                    .expect("default capacity is non-zero"),
            );
            (connection_id, queue)
        };
        shared
            .registry
            .lock()
            .map_err(|_| io::Error::other("listen registry mutex poisoned"))?
            .register(connection_id, Arc::clone(&queue), broadcast_stream);

        let shared = Arc::clone(shared);
        handles.push(thread::spawn(move || {
            serve_connection(stream, writer_stream, &shared, connection_id, queue, permit)
        }));
        reap_finished(&mut handles, &mut commands, &mut failure);
    }

    for handle in handles {
        match handle.join() {
            Ok(Ok(session_commands)) => {
                commands = commands.saturating_add(session_commands);
            }
            Ok(Err(error)) => {
                if failure.is_none() {
                    failure = Some(error);
                }
            }
            Err(_) => {
                if failure.is_none() {
                    failure = Some(io::Error::other("listen session thread panicked"));
                }
            }
        }
    }
    if let Some(error) = failure {
        return Err(error);
    }

    let save = shared
        .save
        .lock()
        .map_err(|_| io::Error::other("listen save mutex poisoned"))?;
    let world = shared.lock_world()?;
    Ok(ListenReport {
        sessions,
        commands,
        saves: save.saves,
        tick: world.tick,
        checksum: world.checksum(),
        tls_handshake_failures: shared.handshake_failures(),
    })
}

/// Concurrent unauthenticated connection budgets.
///
/// A slot is taken when a TCP connection is accepted and released as soon as
/// that connection completes `hello`/`auth_join`/`resume` or ends. The cap is
/// therefore on sockets that have not authenticated, not on total sessions.
#[derive(Debug, Default)]
struct PreAuthCaps {
    total: usize,
    by_ip: BTreeMap<IpAddr, usize>,
}

impl PreAuthCaps {
    fn try_acquire(&mut self, ip: IpAddr) -> bool {
        let count = self.by_ip.get(&ip).copied().unwrap_or(0);
        if self.total >= PRE_AUTH_GLOBAL || count >= PRE_AUTH_PER_IP {
            return false;
        }
        self.total = self.total.saturating_add(1);
        *self.by_ip.entry(ip).or_insert(0) += 1;
        true
    }

    fn release(&mut self, ip: IpAddr) {
        self.total = self.total.saturating_sub(1);
        if let Some(count) = self.by_ip.get_mut(&ip) {
            *count = count.saturating_sub(1);
            if *count == 0 {
                self.by_ip.remove(&ip);
            }
        }
    }
}

/// One peer IP's failed-handshake/auth state within the current window.
#[derive(Debug, Clone, Copy)]
struct IpAttemptState {
    window_start: Instant,
    failures: u32,
}

/// Bounded per-IP failed-handshake/auth-attempt budget (Q-132).
///
/// Each failed TLS handshake or rejected pre-auth auth attempt increments the
/// canonical IP's count. After [`IP_ATTEMPT_LIMIT`] failures the IP is refused
/// with `auth.rate_limited` until [`IP_ATTEMPT_WINDOW`] elapses from the first
/// failure of that burst. Entries are pruned on lookup and when the map is at
/// capacity; active blocked entries are never evicted to make room.
#[derive(Debug)]
struct IpAttemptBudget {
    limit: u32,
    window: Duration,
    capacity: usize,
    entries: BTreeMap<IpAddr, IpAttemptState>,
}

impl Default for IpAttemptBudget {
    fn default() -> Self {
        Self::with_limits(
            IP_ATTEMPT_LIMIT,
            IP_ATTEMPT_WINDOW,
            IP_ATTEMPT_TRACKER_CAPACITY,
        )
    }
}

impl IpAttemptBudget {
    fn with_limits(limit: u32, window: Duration, capacity: usize) -> Self {
        Self {
            limit,
            window,
            capacity,
            entries: BTreeMap::new(),
        }
    }

    fn expired(state: &IpAttemptState, now: Instant, window: Duration) -> bool {
        now.saturating_duration_since(state.window_start) >= window
    }

    /// Whether this IP still has attempt budget at `now`.
    ///
    /// An expired record is dropped on lookup, so the next failure starts a
    /// fresh window.
    fn allows(&mut self, ip: IpAddr, now: Instant) -> bool {
        let ip = canonical_ip(ip);
        let Some(state) = self.entries.get(&ip) else {
            return true;
        };
        if Self::expired(state, now, self.window) {
            self.entries.remove(&ip);
            return true;
        }
        state.failures < self.limit
    }

    /// Charge one failed handshake/auth attempt for `ip` at `now`.
    fn charge(&mut self, ip: IpAddr, now: Instant) {
        let ip = canonical_ip(ip);
        if let Some(state) = self.entries.get_mut(&ip) {
            if Self::expired(state, now, self.window) {
                *state = IpAttemptState {
                    window_start: now,
                    failures: 0,
                };
            }
            state.failures = state.failures.saturating_add(1);
            return;
        }
        if self.entries.len() >= self.capacity {
            self.entries
                .retain(|_, state| !Self::expired(state, now, self.window));
        }
        if self.entries.len() >= self.capacity {
            // Evict only an unblocked entry; if every slot is an active block,
            // leave the new IP untracked rather than weaken an active budget.
            let oldest = self
                .entries
                .iter()
                .filter(|(_, state)| state.failures < self.limit)
                .min_by_key(|(ip, state)| (state.window_start, **ip))
                .map(|(ip, _)| *ip);
            let Some(oldest) = oldest else {
                return;
            };
            self.entries.remove(&oldest);
        }
        self.entries.insert(
            ip,
            IpAttemptState {
                window_start: now,
                failures: 1,
            },
        );
    }

    #[cfg(test)]
    fn len(&self) -> usize {
        self.entries.len()
    }

    #[cfg(test)]
    fn failures(&self, ip: IpAddr) -> u32 {
        let ip = canonical_ip(ip);
        self.entries.get(&ip).map_or(0, |state| state.failures)
    }
}

/// One held pre-auth slot. Dropping the permit releases it; authentication
/// releases it early without ending the session.
struct PreAuthPermit {
    caps: Arc<Mutex<PreAuthCaps>>,
    ip: IpAddr,
    accepted: Instant,
    released: bool,
}

impl PreAuthPermit {
    /// Canonical peer IP for this connection.
    fn ip(&self) -> IpAddr {
        self.ip
    }

    /// Whether the permit still holds an unauthenticated pre-auth slot.
    fn held(&self) -> bool {
        !self.released
    }

    fn release(&mut self) {
        if self.released {
            return;
        }
        self.released = true;
        if let Ok(mut caps) = self.caps.lock() {
            caps.release(self.ip);
        }
    }

    /// Absolute deadline while the connection is still unauthenticated.
    fn deadline(&self) -> Option<Instant> {
        if self.released {
            None
        } else {
            Some(self.accepted + PRE_AUTH_DEADLINE)
        }
    }

    /// Whether the connection has used its whole pre-auth window.
    fn expired(&self) -> bool {
        self.deadline()
            .is_some_and(|deadline| Instant::now() >= deadline)
    }

    /// A permit that is not attached to a listener budget, for tests that
    /// drive [`serve_connection`] directly.
    #[cfg(test)]
    fn detached() -> Self {
        Self {
            caps: Arc::new(Mutex::new(PreAuthCaps::default())),
            ip: IpAddr::V4(Ipv4Addr::LOCALHOST),
            accepted: Instant::now(),
            released: false,
        }
    }

    #[cfg(test)]
    fn aged(seconds: u64) -> Self {
        let mut permit = Self::detached();
        permit.accepted = Instant::now() - Duration::from_secs(seconds);
        permit
    }
}

impl Drop for PreAuthPermit {
    fn drop(&mut self) {
        self.release();
    }
}

/// Fold IPv4-mapped IPv6 addresses back to IPv4 so one peer cannot double its
/// budget by mixing address families.
fn canonical_ip(ip: IpAddr) -> IpAddr {
    match ip {
        IpAddr::V6(v6) => v6.to_ipv4_mapped().map_or(IpAddr::V6(v6), IpAddr::V4),
        other => other,
    }
}

/// World, session registry, and save bookkeeping shared by every connection.
struct SharedServer {
    world: Mutex<ServerWorld>,
    registry: Mutex<SessionRegistry>,
    save: Mutex<SaveState>,
    config: ListenConfig,
    /// Bounded rollback boundaries captured from accepted journal sequences.
    boundaries: Mutex<BoundaryRing>,
    /// TLS handshakes that failed before a connection id was issued.
    ///
    /// Written by the TLS session thread and read once by the accept loop when
    /// it builds [`ListenReport`]; plaintext listeners never touch it.
    tls_handshake_failures: Mutex<u64>,
    /// Unauthenticated connection budgets shared by every accept path.
    pre_auth: Arc<Mutex<PreAuthCaps>>,
    /// Per-IP failed-handshake/auth-attempt budget (Q-132).
    ip_attempts: Mutex<IpAttemptBudget>,
}

impl SharedServer {
    fn lock_world(&self) -> io::Result<MutexGuard<'_, ServerWorld>> {
        self.world
            .lock()
            .map_err(|_| io::Error::other("listen world mutex poisoned"))
    }

    /// Count one failed TLS handshake.
    ///
    /// A handshake failure is not a session: no connection id was issued, the
    /// world was not touched, and no save is written. The counter is the only
    /// trace the run keeps, so an operator can tell a plaintext client hitting
    /// a TLS port from an idle port.
    fn record_handshake_failure(&self) -> u64 {
        let mut failures = self
            .tls_handshake_failures
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner);
        *failures = failures.saturating_add(1);
        *failures
    }

    /// Take one pre-auth connection slot, or a rejection message when a budget
    /// is spent.
    fn acquire_pre_auth(&self, ip: IpAddr) -> Result<PreAuthPermit, &'static str> {
        self.acquire_pre_auth_at(ip, Instant::now())
    }

    /// Take one pre-auth slot at an explicit clock instant (deterministic in
    /// tests). The per-IP attempt budget is checked before the existing
    /// concurrent caps, and both remain enforced.
    fn acquire_pre_auth_at(&self, ip: IpAddr, now: Instant) -> Result<PreAuthPermit, &'static str> {
        let ip = canonical_ip(ip);
        {
            let mut budget = self.ip_attempts.lock().map_err(|_| RATE_LIMITED_MESSAGE)?;
            if !budget.allows(ip, now) {
                return Err(RATE_LIMITED_MESSAGE);
            }
        }
        let mut caps = self.pre_auth.lock().map_err(|_| PRE_AUTH_CAP_MESSAGE)?;
        if !caps.try_acquire(ip) {
            return Err(PRE_AUTH_CAP_MESSAGE);
        }
        drop(caps);
        Ok(PreAuthPermit {
            caps: Arc::clone(&self.pre_auth),
            ip,
            accepted: now,
            released: false,
        })
    }

    /// Whether the per-IP failed-attempt budget refuses `ip` at `now`.
    fn attempt_limited_at(&self, ip: IpAddr, now: Instant) -> bool {
        match self.ip_attempts.lock() {
            Ok(mut budget) => !budget.allows(ip, now),
            // A poisoned budget mutex fails closed.
            Err(_) => true,
        }
    }

    /// Whether the per-IP failed-attempt budget refuses `ip` now.
    fn attempt_limited(&self, ip: IpAddr) -> bool {
        self.attempt_limited_at(ip, Instant::now())
    }

    /// Charge one failed TLS handshake/auth attempt at `now`.
    fn record_attempt_failure_at(&self, ip: IpAddr, now: Instant) {
        if let Ok(mut budget) = self.ip_attempts.lock() {
            budget.charge(ip, now);
        }
    }

    /// Charge one failed TLS handshake/auth attempt now.
    fn record_attempt_failure(&self, ip: IpAddr) {
        self.record_attempt_failure_at(ip, Instant::now());
    }

    /// Handshake failures recorded so far.
    fn handshake_failures(&self) -> u64 {
        *self
            .tls_handshake_failures
            .lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
    }

    /// Decode and decide one frame, journal it, and publish the hello state.
    ///
    /// The shared world lock is released before the journal append and before
    /// any response is encoded, so both the plaintext and the TLS session loop
    /// observe the same order. A poisoned world or registry mutex is a fatal
    /// session error; a malformed frame is not — it produces a rejection
    /// response and leaves the world untouched.
    fn apply_frame(&self, connection_id: u64, payload: &[u8]) -> io::Result<Step> {
        // The decoded command and the decision it produced, if it reached the
        // world. Kept out of the world guard so the journal append happens
        // after the lock is released and before any response is written.
        let mut decided: Option<(ClientCommand, CommandDecision, u64)> = None;
        let mut hello: Option<bool> = None;

        let mut step = match decode_client_command(payload) {
            // D-040 rollback is listener state, not a world command: it is
            // intercepted before the world evaluator and never journaled.
            Ok(
                command @ (ClientCommand::JournalRollbackPreview { .. }
                | ClientCommand::JournalRollbackApply { .. }),
            ) => {
                return self.handle_rollback(connection_id, &command);
            }
            // D-041 kick is also listener state: it closes sockets and revokes
            // tokens, so it never reaches the world evaluator or the journal.
            Ok(command @ ClientCommand::Kick { .. }) => {
                return self.handle_kick(connection_id, &command);
            }
            // D-041 ban/unban are listener state too: they persist a sidecar
            // file and revoke tokens, so they never reach the world evaluator
            // or the journal. IP ban/unban use the same file.
            Ok(command @ (ClientCommand::Ban { .. } | ClientCommand::Unban { .. })) => {
                return self.handle_ban(connection_id, &command);
            }
            Ok(command @ (ClientCommand::BanIp { .. } | ClientCommand::UnbanIp { .. })) => {
                return self.handle_ban_ip(connection_id, &command);
            }
            Ok(ClientCommand::ListBans) => {
                return self.handle_list_bans(connection_id);
            }
            Ok(command) => {
                let mut world = self.lock_world()?;
                // D-041: tokens expire against the real clock; tests inject a
                // fixed `now_secs` through `enable_auth` and never reach here.
                world.set_auth_now(clock_secs());
                world.sweep_auth_tokens();
                let tick_before = world.tick;
                let (responses, decision) = world.apply_session_decided(connection_id, &command);
                let step = Step {
                    responses,
                    closed: world.is_closed(),
                    advanced: world.tick > tick_before,
                    authenticated: world.hello_accepted(),
                    failed_attempt: false,
                };
                hello = Some(world.hello_accepted());
                let checksum_units = world.checksum_units();
                decided = Some((command, decision, checksum_units));
                step
            }
            Err(rejection) => Step {
                responses: vec![rejection.into_message()],
                closed: false,
                advanced: false,
                authenticated: false,
                failed_attempt: false,
            },
        };

        step.failed_attempt = decided.as_ref().is_some_and(|(command, decision, _)| {
            !step.authenticated && is_failed_handshake_attempt(command, decision.code)
        });

        if let Some((command, decision, checksum_units)) = decided {
            if let Some(seq) = append_journal(self, &command, decision, checksum_units) {
                self.capture_boundary(seq);
            }
        }

        if let Some(hello) = hello {
            match self.registry.lock() {
                Ok(mut registry) => registry.set_hello(connection_id, hello),
                Err(_) => {
                    eprintln!(
                        "SERVER_SESSION status=end reason=registry_poisoned connection={connection_id}"
                    );
                    return Err(io::Error::other("listen registry mutex poisoned"));
                }
            }
        }

        Ok(step)
    }

    /// Capture a rollback boundary when `seq` is a configured capture point.
    ///
    /// The world lock is taken after the journal append and released before any
    /// response is queued. Under concurrent sessions a later command may land
    /// between the append and the capture, so the captured state is at-or-after
    /// its sequence label; the preview checksum, not the label, is what an
    /// apply must match.
    fn capture_boundary(&self, seq: u64) {
        let due = match self.boundaries.lock() {
            Ok(ring) => ring.due(seq),
            Err(_) => return,
        };
        if !due {
            return;
        }
        let (save, tick) = match self.lock_world() {
            Ok(world) => (world.to_save(), world.tick),
            Err(_) => return,
        };
        if let Ok(mut ring) = self.boundaries.lock() {
            ring.push(RollbackBoundary {
                last_seq: seq,
                tick,
                save,
            });
        }
    }

    /// Preview or apply a bounded Admin rollback (D-040).
    ///
    /// Both commands are Admin-only, read the boundary ring instead of the
    /// world evaluator, and never advance the tick or append a journal entry.
    /// A successful apply restores the boundary save, transplants live session
    /// and process state, increments the in-memory epoch, and pushes a fresh
    /// snapshot to every hello-complete connection.
    fn handle_rollback(&self, connection_id: u64, command: &ClientCommand) -> io::Result<Step> {
        let (through_seq, expected_checksum, confirm, preview) = match command {
            ClientCommand::JournalRollbackPreview { through_seq } => {
                (*through_seq, "", false, true)
            }
            ClientCommand::JournalRollbackApply {
                through_seq,
                expected_checksum,
                confirm,
            } => (*through_seq, expected_checksum.as_str(), *confirm, false),
            _ => unreachable!("caller only routes rollback commands"),
        };

        let mut world = self.lock_world()?;
        if !world.session_hello(connection_id) {
            return Ok(reject_step(
                crate::auth::codes::AUTH_REQUIRED,
                "journal rollback requires an authenticated session",
            ));
        }
        if world.session_role(connection_id) != ClientRole::Admin {
            return Ok(reject_step(
                crate::world::codes::FORBIDDEN,
                "journal rollback requires the admin role",
            ));
        }
        if world.is_content_read_only() {
            return Ok(reject_step(
                crate::protocol::codes::CONTENT_READ_ONLY,
                "this world was opened without its required content pack; restore the pack and load it again before rolling back",
            ));
        }

        let selected = match self.boundaries.lock() {
            Ok(ring) => {
                if ring.is_enabled() {
                    ring.select(through_seq).cloned()
                } else {
                    return Ok(reject_step(
                        codes::JOURNAL_UNAVAILABLE,
                        "this server has no journal boundary ring",
                    ));
                }
            }
            Err(_) => {
                return Ok(reject_step(
                    crate::protocol::codes::JOURNAL_UNAVAILABLE,
                    "the journal boundary ring is poisoned",
                ))
            }
        };
        let Some(boundary) = selected else {
            return Ok(reject_step(
                codes::JOURNAL_BOUNDARY_MISSING,
                format!("no retained boundary at or before sequence {through_seq}"),
            ));
        };

        let (discarded_entries, discarded_tags) = self.rollback_journal_report(boundary.last_seq);
        let checksum = match ServerWorld::rollback_preview_checksum(&boundary.save) {
            Ok(checksum) => checksum,
            Err(error) => return Ok(reject_step(error.code(), error.to_string())),
        };

        if preview {
            let epoch = world.rollback_epoch();
            return Ok(Step {
                responses: vec![ServerMessage::JournalRollbackPreview {
                    through_seq,
                    boundary_tick: Some(boundary.tick),
                    boundary_last_seq: boundary.last_seq,
                    discarded_entries,
                    discarded_tags,
                    checksum,
                    epoch,
                }],
                closed: false,
                advanced: false,
                authenticated: false,
                failed_attempt: false,
            });
        }

        if expected_checksum != checksum {
            return Ok(reject_step(
                codes::JOURNAL_CHECKSUM_MISMATCH,
                "expected_checksum does not match the selected boundary",
            ));
        }
        if !confirm && world.online_player_count() > 1 {
            return Ok(reject_step(
                codes::JOURNAL_CONFIRM_REQUIRED,
                "more than one player is online; resend with confirm",
            ));
        }

        let content_hash = world.content_hash().map(str::to_owned);
        let applied_checksum =
            match world.apply_rollback_save(boundary.save.clone(), content_hash.as_deref()) {
                Ok(checksum) => checksum,
                Err(error) => return Ok(reject_step(error.code(), error.to_string())),
            };
        let epoch = world.rollback_epoch();
        let snapshot = world.snapshot();
        drop(world);

        self.broadcast_snapshot(&snapshot);
        Ok(Step {
            responses: vec![ServerMessage::JournalRollbackApplied {
                through_seq,
                boundary_tick: boundary.tick,
                boundary_last_seq: boundary.last_seq,
                discarded_entries,
                checksum: applied_checksum,
                epoch,
            }],
            closed: false,
            advanced: false,
            authenticated: false,
            failed_attempt: false,
        })
    }

    /// Disconnect another player and revoke their token family (D-041).
    ///
    /// Admin-only listener state: the command is intercepted before the world
    /// evaluator and never journaled. The target receives `kicked`, its
    /// outbound queue is closed, and its socket read half is shut down so the
    /// writer can still flush the frame. No resume window opens.
    fn handle_kick(&self, connection_id: u64, command: &ClientCommand) -> io::Result<Step> {
        let (raw_player_id, reason) = match command {
            ClientCommand::Kick { player_id, reason } => (
                *player_id,
                reason
                    .clone()
                    .unwrap_or_else(|| "kicked by an operator".to_string()),
            ),
            _ => unreachable!("caller only routes kick"),
        };
        let Ok(player_id) = PlayerId::new(raw_player_id) else {
            return Ok(reject_step(
                crate::auth::codes::PLAYER_UNKNOWN,
                format!("player id {raw_player_id} is not a valid identity"),
            ));
        };

        let mut world = self.lock_world()?;
        if !world.session_hello(connection_id) {
            return Ok(reject_step(
                crate::auth::codes::AUTH_REQUIRED,
                "kick requires an authenticated session",
            ));
        }
        if world.session_role(connection_id) != ClientRole::Admin {
            return Ok(reject_step(
                crate::world::codes::FORBIDDEN,
                "kick requires the admin role",
            ));
        }
        let kicked = match world.kick_player(connection_id, player_id, &reason) {
            Ok(kicked) => kicked,
            Err(code) => return Ok(reject_step(code, "no live session for that player")),
        };
        drop(world);

        let frame = match EncodedFrame::encode(&ServerMessage::Kicked {
            reason: reason.clone(),
        }) {
            Ok(frame) => frame,
            Err(error) => {
                eprintln!(
                    "SERVER_KICK status=error action=encode code={}",
                    error.code()
                );
                return Ok(reject_step(
                    crate::world::codes::FORBIDDEN,
                    "the kicked frame could not be encoded",
                ));
            }
        };
        match self.registry.lock() {
            Ok(mut registry) => {
                for id in &kicked {
                    if let Some(entry) = registry.sessions.get(id) {
                        let _ = entry.queue.push(frame.bytes.clone());
                        entry.queue.close();
                        // Read half only: the writer still flushes `kicked`.
                        let _ = entry.stream.shutdown(Shutdown::Read);
                    }
                    registry.remove(*id);
                }
            }
            Err(_) => eprintln!("SERVER_KICK status=drop code=registry.poisoned"),
        }
        Ok(Step {
            responses: vec![ServerMessage::KickReport {
                player_id: player_id.get(),
                disconnected: kicked.len() as u32,
                reason,
            }],
            closed: false,
            advanced: false,
            authenticated: false,
            failed_attempt: false,
        })
    }

    /// Ban or unban one account (D-041).
    ///
    /// Admin-only listener state: the ban file is persisted first, then the
    /// installed list is replaced so only a durable ban takes effect. The ban
    /// is account-keyed, never display-name keyed. A live session is evicted
    /// on its next command when the executor rejects the banned account.
    fn handle_ban(&self, connection_id: u64, command: &ClientCommand) -> io::Result<Step> {
        let (raw_account, reason, banning, duration_minutes) = match command {
            ClientCommand::Ban {
                account_id,
                reason,
                duration_minutes,
            } => (account_id.clone(), reason.clone(), true, *duration_minutes),
            ClientCommand::Unban { account_id } => (account_id.clone(), None, false, None),
            _ => unreachable!("caller only routes ban/unban"),
        };
        if duration_minutes.is_some_and(|minutes| !(1..=525_600).contains(&minutes)) {
            return Ok(reject_step(
                crate::auth::codes::BAN_REASON_INVALID,
                "ban duration must be 1-525600 minutes",
            ));
        }
        let account_id = match crate::auth::accounts::AccountId::parse(&raw_account) {
            Ok(account_id) => account_id,
            Err(error) => return Ok(reject_step(error.code(), error.message())),
        };

        let mut world = self.lock_world()?;
        if !world.session_hello(connection_id) {
            return Ok(reject_step(
                crate::auth::codes::AUTH_REQUIRED,
                "ban requires an authenticated session",
            ));
        }
        if world.session_role(connection_id) != ClientRole::Admin {
            return Ok(reject_step(
                crate::world::codes::FORBIDDEN,
                "ban requires the admin role",
            ));
        }
        let actor = world.session_account_id(connection_id).map_or_else(
            || crate::auth::bans::ADMIN_CREATED_BY.to_string(),
            |id| id.to_string(),
        );
        let Some(auth) = world.auth_mut() else {
            return Ok(reject_step(
                crate::auth::codes::BAN_FILE_REQUIRED,
                "ban requires an operator ban file (--bans PATH)",
            ));
        };
        let Some(path) = auth
            .bans()
            .and_then(|list| list.path().map(std::path::Path::to_path_buf))
        else {
            return Ok(reject_step(
                crate::auth::codes::BAN_FILE_REQUIRED,
                "ban requires an operator ban file (--bans PATH)",
            ));
        };

        let mut list = auth.bans().cloned().unwrap_or_default();
        let now = clock_secs();
        let changed = if banning {
            let reason_text = reason
                .unwrap_or_else(|| "banned by an operator".to_string())
                .trim()
                .to_string();
            if reason_text.is_empty()
                || reason_text.chars().count() > crate::auth::bans::MAX_REASON_CHARS
            {
                return Ok(reject_step(
                    crate::auth::codes::BAN_REASON_INVALID,
                    "ban reason must be 1-200 characters",
                ));
            }
            if list.contains(&account_id) {
                false
            } else {
                let entry = crate::auth::bans::BanEntry {
                    account_id: account_id.clone(),
                    reason: reason_text,
                    created_at: now,
                    expires_at: duration_minutes.map(|minutes| now + u64::from(minutes) * 60),
                    created_by: Some(actor.clone()),
                };
                if let Err(error) = list.insert_at(entry, now) {
                    return Ok(reject_step(error.code(), error.message()));
                }
                true
            }
        } else {
            list.remove(&account_id)
        };

        if changed {
            if let Err(error) = list.save_at(&path, now) {
                return Ok(reject_step(error.code(), error.message()));
            }
            let banned = list.len() as u32;
            let expires_at = list
                .iter()
                .find(|entry| entry.account_id == account_id)
                .and_then(|entry| entry.expires_at);
            auth.set_bans(list);
            drop(world);
            return Ok(Step {
                responses: vec![ServerMessage::BanReport {
                    account_id: raw_account,
                    banned: banning,
                    changed: true,
                    bans: banned,
                    expires_at,
                }],
                closed: false,
                advanced: false,
                authenticated: false,
                failed_attempt: false,
            });
        }

        let banned = auth.bans().map_or(0, |installed| installed.len()) as u32;
        let expires_at = auth.bans().and_then(|installed| {
            installed
                .iter()
                .find(|entry| entry.account_id == account_id)
                .and_then(|entry| entry.expires_at)
        });
        drop(world);
        Ok(Step {
            responses: vec![ServerMessage::BanReport {
                account_id: raw_account,
                banned: banning,
                changed: false,
                bans: banned,
                expires_at,
            }],
            closed: false,
            advanced: false,
            authenticated: false,
            failed_attempt: false,
        })
    }

    /// Ban or unban one peer address (D-041).
    ///
    /// The listener half of the offline `--ban-ip`/`--ban-remove-ip` options:
    /// same normalization, same `0600` atomic sidecar, and the same expiry
    /// pruning before a write. The file is persisted first, then the installed
    /// list is replaced so only a durable ban takes effect. A live session from
    /// that address is evicted on its next non-exit command by the world's
    /// pre-auth IP check, matching the identity ban path.
    ///
    /// Permission is decided before the address is validated, so a non-admin
    /// always sees `role.forbidden` and never gets an address-validation oracle.
    fn handle_ban_ip(&self, connection_id: u64, command: &ClientCommand) -> io::Result<Step> {
        let (raw_ip, reason, banning, duration) = match command {
            ClientCommand::BanIp {
                ip,
                reason,
                duration,
            } => (ip.clone(), reason.clone(), true, duration.clone()),
            ClientCommand::UnbanIp { ip } => (ip.clone(), None, false, None),
            _ => unreachable!("caller only routes ban_ip/unban_ip"),
        };

        let mut world = self.lock_world()?;
        if !world.session_hello(connection_id) {
            return Ok(reject_step(
                crate::auth::codes::AUTH_REQUIRED,
                "ban_ip requires an authenticated session",
            ));
        }
        if world.session_role(connection_id) != ClientRole::Admin {
            return Ok(reject_step(
                crate::world::codes::FORBIDDEN,
                "ban_ip requires the admin role",
            ));
        }
        let actor = world.session_account_id(connection_id).map_or_else(
            || crate::auth::bans::ADMIN_CREATED_BY.to_string(),
            |id| id.to_string(),
        );
        let Some(auth) = world.auth_mut() else {
            return Ok(reject_step(
                crate::auth::codes::BAN_FILE_REQUIRED,
                "ban_ip requires an operator ban file (--bans PATH)",
            ));
        };
        let Some(path) = auth
            .bans()
            .and_then(|list| list.path().map(std::path::Path::to_path_buf))
        else {
            return Ok(reject_step(
                crate::auth::codes::BAN_FILE_REQUIRED,
                "ban_ip requires an operator ban file (--bans PATH)",
            ));
        };

        let ip = match crate::auth::bans::normalize_ip(&raw_ip) {
            Ok(ip) => ip,
            Err(error) => return Ok(reject_step(error.code(), error.message())),
        };

        let mut list = auth.bans().cloned().unwrap_or_default();
        let now = clock_secs();
        let pruned = list.prune_expired(now);
        let (expires_at, reason_text) = if banning {
            let raw_duration = duration.as_deref().unwrap_or("never");
            let expires_at = match crate::auth::bans::parse_ban_duration(raw_duration, now) {
                Ok(expires_at) => expires_at,
                Err(error) => return Ok(reject_step(error.code(), error.message())),
            };
            let reason_text = reason
                .unwrap_or_else(|| "banned by an operator".to_string())
                .trim()
                .to_string();
            if reason_text.is_empty()
                || reason_text.chars().count() > crate::auth::bans::MAX_REASON_CHARS
            {
                return Ok(reject_step(
                    crate::auth::codes::BAN_REASON_INVALID,
                    "ban reason must be 1-200 characters",
                ));
            }
            (expires_at, Some(reason_text))
        } else {
            (None, None)
        };

        let (changed, installed_expiry) = if banning {
            if list.contains_ip(&ip) {
                (
                    false,
                    list.record_for_ip(&ip)
                        .and_then(|record| record.expires_at_unix),
                )
            } else {
                match list.insert_ip_at(
                    &ip,
                    crate::auth::bans::IpBanRecord {
                        reason: reason_text.unwrap_or_else(|| "banned by an operator".to_string()),
                        created_at_unix: now,
                        expires_at_unix: expires_at,
                        created_by: Some(actor.clone()),
                    },
                    now,
                ) {
                    Ok(_) => (true, expires_at),
                    Err(error) => return Ok(reject_step(error.code(), error.message())),
                }
            }
        } else if list.remove_ip(&ip) {
            (true, None)
        } else {
            (false, None)
        };

        if changed || !pruned.is_empty() {
            if let Err(error) = list.save_at(&path, now) {
                return Ok(reject_step(error.code(), error.message()));
            }
            auth.set_bans(list);
        }
        let ip_bans = auth.bans().map_or(0, |installed| installed.ip_len()) as u32;
        drop(world);
        Ok(Step {
            responses: vec![ServerMessage::IpBanReport {
                ip,
                banned: banning,
                changed,
                ip_bans,
                expires_at: installed_expiry,
            }],
            closed: false,
            advanced: false,
            authenticated: false,
            failed_attempt: false,
        })
    }

    /// List installed bans (Admin only), pruning expired entries first.
    ///
    /// Read-only apart from expiry pruning: when a prune removes anything the
    /// shortened list is persisted before it is reported, so the file and the
    /// live registry stay in step. The page is bounded by
    /// [`crate::auth::bans::BAN_LIST_PAGE_SIZE`]: identity bans first, then IP
    /// bans, each in stable key order.
    fn handle_list_bans(&self, connection_id: u64) -> io::Result<Step> {
        let mut world = self.lock_world()?;
        if !world.session_hello(connection_id) {
            return Ok(reject_step(
                crate::auth::codes::AUTH_REQUIRED,
                "list_bans requires an authenticated session",
            ));
        }
        if world.session_role(connection_id) != ClientRole::Admin {
            return Ok(reject_step(
                crate::world::codes::FORBIDDEN,
                "list_bans requires the admin role",
            ));
        }
        let Some(auth) = world.auth_mut() else {
            return Ok(reject_step(
                crate::auth::codes::BAN_FILE_REQUIRED,
                "list_bans requires an operator ban file (--bans PATH)",
            ));
        };
        let mut list = auth.bans().cloned().unwrap_or_default();
        let now = clock_secs();
        let removed = list.prune_expired(now);
        if !removed.is_empty() {
            if let Some(path) = list.path().map(std::path::Path::to_path_buf) {
                if let Err(error) = list.save_at(&path, now) {
                    return Ok(reject_step(error.code(), error.message()));
                }
            }
            auth.set_bans(list);
        }

        let installed = auth.bans().cloned().unwrap_or_default();
        let page = installed.page(crate::auth::bans::BAN_LIST_PAGE_SIZE);
        let bans: Vec<crate::protocol::BanListEntry> = page
            .entries
            .into_iter()
            .map(|entry| crate::protocol::BanListEntry {
                account_id: entry.account_id.to_string(),
                reason: entry.reason,
                created_at: entry.created_at,
                expires_at: entry.expires_at,
                created_by: entry.created_by,
            })
            .collect();
        let ip_bans: Vec<crate::protocol::IpBanListEntry> = page
            .ip_entries
            .into_iter()
            .map(|(ip, record)| crate::protocol::IpBanListEntry {
                ip,
                reason: record.reason,
                created_at: record.created_at_unix,
                expires_at: record.expires_at_unix,
                created_by: record.created_by,
            })
            .collect();
        let count = bans.len() as u32;
        let ip_count = ip_bans.len() as u32;
        drop(world);
        Ok(Step {
            responses: vec![ServerMessage::BanListReport {
                bans,
                count,
                ip_bans,
                ip_count,
                truncated: page.truncated,
            }],
            closed: false,
            advanced: false,
            authenticated: false,
            failed_attempt: false,
        })
    }

    /// Exact discarded count and bounded distinct tags after `last_seq`.
    fn rollback_journal_report(&self, last_seq: u64) -> (u64, Vec<String>) {
        let Some(journal) = self.config.journal.as_ref() else {
            return (0, Vec::new());
        };
        let Ok(runtime) = journal.lock() else {
            return (0, Vec::new());
        };
        let discarded = runtime
            .next_seq()
            .saturating_sub(1)
            .saturating_sub(last_seq);
        let mut tags: Vec<String> = Vec::new();
        for entry in runtime.entries() {
            if entry.seq <= last_seq || tags.contains(&entry.tag) {
                continue;
            }
            if tags.len() == crate::protocol::JOURNAL_ROLLBACK_TAG_CAP {
                break;
            }
            tags.push(entry.tag.clone());
        }
        (discarded, tags)
    }

    /// Push one encoded snapshot to every hello-complete connection.
    fn broadcast_snapshot(&self, snapshot: &ServerMessage) {
        let frame = match EncodedFrame::encode(snapshot) {
            Ok(frame) => frame,
            Err(error) => {
                eprintln!(
                    "SERVER_ROLLBACK status=error action=snapshot code={}",
                    error.code()
                );
                return;
            }
        };
        match self.registry.lock() {
            Ok(mut registry) => registry.broadcast_all(&frame.bytes),
            Err(_) => {
                eprintln!("SERVER_ROLLBACK status=drop code=registry.poisoned");
            }
        }
    }

    /// Push one encoded chat frame to every other hello-complete connection.
    ///
    /// A poisoned registry drops the push instead of ending the sender: chat is
    /// the one response whose fan-out failure must not take a session down.
    fn broadcast_chat(&self, sender: u64, frame: &[u8]) {
        match self.registry.lock() {
            Ok(mut registry) => registry.broadcast_chat(sender, frame),
            Err(_) => {
                eprintln!("SERVER_CHAT status=drop sender={sender} code=registry.poisoned");
            }
        }
    }
}

/// Save path state shared by concurrent sessions.
struct SaveState {
    last_saved_tick: u64,
    saves: u64,
}

/// One live connection that can receive a pushed `chat_sent`.
struct LiveSession {
    queue: Arc<OutboundQueue>,
    stream: TcpStream,
    /// Set once this connection's `hello`/`resume` was accepted.
    hello: bool,
}

/// Live connections for one world, ordered by connection id.
///
/// The registry belongs to a single [`SharedServer`], so every entry is on the
/// same world. Parked sessions (disconnected or resumable) and connections that
/// have not completed `hello` are never eligible for a push.
#[derive(Default)]
struct SessionRegistry {
    sessions: BTreeMap<u64, LiveSession>,
}

impl SessionRegistry {
    fn register(&mut self, connection_id: u64, queue: Arc<OutboundQueue>, stream: TcpStream) {
        self.sessions.insert(
            connection_id,
            LiveSession {
                queue,
                stream,
                hello: false,
            },
        );
    }

    fn set_hello(&mut self, connection_id: u64, hello: bool) {
        if let Some(entry) = self.sessions.get_mut(&connection_id) {
            entry.hello = hello;
        }
    }

    fn remove(&mut self, connection_id: u64) {
        self.sessions.remove(&connection_id);
    }

    /// Push one encoded frame to every other hello-complete connection in
    /// ascending connection-id order.
    ///
    /// A rejected push closes that recipient only: the queue is closed and the
    /// socket is shut down through the same path a writer error uses, which
    /// wakes the recipient reader and ends its session. The sender and the
    /// accepted chat entry are untouched.
    fn broadcast_chat(&mut self, sender: u64, frame: &[u8]) {
        let mut closed = Vec::new();
        for (connection_id, entry) in &self.sessions {
            if *connection_id == sender || !entry.hello {
                continue;
            }
            if let Err(error) = entry.queue.push(frame.to_vec()) {
                eprintln!(
                    "SERVER_CHAT status=drop sender={sender} recipient={connection_id} code={} message={error}",
                    error.code()
                );
                entry.queue.close();
                let _ = entry.stream.shutdown(Shutdown::Both);
                closed.push(*connection_id);
            }
        }
        for connection_id in closed {
            self.sessions.remove(&connection_id);
        }
    }

    /// Push one encoded frame to every hello-complete connection, including the
    /// sender. Used by the post-rollback resync snapshot.
    fn broadcast_all(&mut self, frame: &[u8]) {
        let mut closed = Vec::new();
        for (connection_id, entry) in &self.sessions {
            if !entry.hello {
                continue;
            }
            if let Err(error) = entry.queue.push(frame.to_vec()) {
                eprintln!(
                    "SERVER_ROLLBACK status=drop recipient={connection_id} code={} message={error}",
                    error.code()
                );
                entry.queue.close();
                let _ = entry.stream.shutdown(Shutdown::Both);
                closed.push(*connection_id);
            }
        }
        for connection_id in closed {
            self.sessions.remove(&connection_id);
        }
    }
}

/// What one decoded command produced for the shared world.
///
/// Both session loops — plaintext and TLS — consume the same shape, so the
/// command decision and its journal record exist once.
struct Step {
    responses: Vec<ServerMessage>,
    closed: bool,
    /// `true` when the command advanced the authoritative tick.
    advanced: bool,
    /// `true` when this connection has completed `hello`/`auth_join`/`resume`.
    /// The listener uses it to release the pre-auth connection slot.
    authenticated: bool,
    /// `true` when a pre-auth handshake/auth command was rejected; the
    /// listener charges this against the peer IP's attempt budget.
    failed_attempt: bool,
}

/// Whether a rejected pre-auth command counts against the per-IP attempt
/// budget.
///
/// A valid `hello` on an auth-enabled server returns `auth.required` as the
/// normal transition to `auth_join`, so it is not a failure. Every rejected
/// `auth_join` or `resume`, and any other rejected `hello` handshake, counts.
fn is_failed_handshake_attempt(command: &ClientCommand, code: &str) -> bool {
    match command {
        ClientCommand::AuthJoin { .. } | ClientCommand::Resume { .. } => true,
        ClientCommand::Hello { .. } => code != crate::auth::codes::AUTH_REQUIRED,
        _ => false,
    }
}

/// One response encoded to the exact bytes the transport writes.
///
/// Encoding happens once per response: the same bytes go to this connection's
/// queue and, for `chat_sent`, to every other live session. Re-encoding per
/// recipient could reorder or diverge from the frame the sender received.
struct EncodedFrame {
    /// Length-prefixed JSON frame.
    bytes: Vec<u8>,
    /// `true` when every other hello-complete session receives this frame.
    broadcast: bool,
}

impl EncodedFrame {
    fn encode(response: &ServerMessage) -> Result<Self, FrameError> {
        let mut bytes = Vec::new();
        write_json_frame(&mut bytes, response)?;
        Ok(Self {
            bytes,
            broadcast: matches!(response, ServerMessage::ChatSent { .. }),
        })
    }
}

/// Encode a step's responses once, queue them for this connection, and fan out
/// chat pushes.
///
/// A rejected push means the queue is full or closed, which ends this session
/// through the documented backpressure path. Later responses are not encoded.
fn deliver(
    shared: &SharedServer,
    connection_id: u64,
    step: &Step,
    queue: &OutboundQueue,
) -> Result<(), FrameSinkError> {
    for response in &step.responses {
        let encoded = EncodedFrame::encode(response).map_err(FrameSinkError::Write)?;
        queue
            .push(encoded.bytes.clone())
            .map_err(FrameSinkError::Outbound)?;
        if encoded.broadcast {
            shared.broadcast_chat(connection_id, &encoded.bytes);
        }
    }
    Ok(())
}

/// Serve one connection with a dedicated writer thread.
///
/// The reader keeps the accepted `TcpStream`; the writer owns a clone, so a
/// blocking write cannot stall command decoding. Responses are encoded once and
/// handed to a bounded [`OutboundQueue`] in the executor's order. The reader is
/// the only producer for its queue, and the writer is the only thread that
/// writes the socket.
///
/// Lifecycle:
///
/// - The writer drains until the queue is closed and empty, then flushes and
///   exits.
/// - When the reader ends (EOF, `disconnect`, a fault, or a save failure) it
///   leaves the registry, closes the queue, so the writer flushes the accepted
///   backlog and exits before the session is reported as done.
/// - A writer error closes the queue and shuts down the socket, which wakes the
///   reader out of `read_frame`; the error ends only this session.
/// - A full or closed queue means the peer is not draining or the writer is
///   gone. The reader stops accepting commands, the queue is closed, and the
///   socket is shut down. The rejected frame is reported with the
///   `outbound.backpressure` / `outbound.closed` code instead of being dropped
///   silently; frames already accepted are written unless the peer is gone.
/// - A chat push that cannot be queued for a recipient closes only that
///   recipient, never the sender.
///
/// A stream reader that shortens each read to the remaining pre-auth budget.
///
/// `read_frame` loops on every successful read, so a per-read socket timeout
/// alone lets a one-byte-per-tick slowloris stay inside one frame forever.
/// This wrapper checks the absolute deadline before every read and sets the
/// socket timeout to the remaining time.
struct DeadlineReader<'a> {
    stream: &'a mut TcpStream,
    deadline: Instant,
}

impl Read for DeadlineReader<'_> {
    fn read(&mut self, buffer: &mut [u8]) -> io::Result<usize> {
        let remaining = self.deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            return Err(io::Error::new(
                io::ErrorKind::TimedOut,
                "pre-auth deadline expired",
            ));
        }
        self.stream
            .set_read_timeout(Some(remaining.min(SESSION_IO_TIMEOUT)))?;
        self.stream.read(buffer)
    }
}

fn serve_connection(
    mut reader: TcpStream,
    writer_stream: TcpStream,
    shared: &Arc<SharedServer>,
    connection_id: u64,
    queue: Arc<OutboundQueue>,
    mut permit: PreAuthPermit,
) -> io::Result<u64> {
    let writer_queue = Arc::clone(&queue);
    let writer = thread::spawn(move || {
        let mut writer = writer_stream;
        let result = drain(&mut writer, &writer_queue);
        if result.is_err() {
            // The reader may be blocked in `read_frame`; shutting down the
            // shared socket makes that read return and ends the session.
            let _ = writer.shutdown(Shutdown::Both);
        }
        writer_queue.close();
        result
    });

    let mut session_commands = 0u64;
    let mut outbound: Option<OutboundError> = None;
    let mut fatal: Option<io::Error> = None;

    loop {
        if permit.expired() {
            break;
        }
        let frame = match permit.deadline() {
            Some(deadline) => read_frame(&mut DeadlineReader {
                stream: &mut reader,
                deadline,
            }),
            None => read_frame(&mut reader),
        };
        let payload = match frame {
            Ok(payload) => payload,
            // A clean EOF at the frame boundary: the client closed without
            // `disconnect`.
            Err(FrameError::Truncated { actual: 0, .. }) => break,
            Err(FrameError::Io(error)) if session_ended(&error) => break,
            Err(error) => {
                eprintln!(
                    "SERVER_PROTOCOL status=error code={} message={}",
                    error.code(),
                    error.message()
                );
                break;
            }
        };
        session_commands += 1;

        if permit.held() && shared.attempt_limited(permit.ip()) {
            let step = rate_limited_step();
            let _ = deliver(shared, connection_id, &step, &queue);
            break;
        }

        let step = match shared.apply_frame(connection_id, &payload) {
            Ok(step) => step,
            Err(error) => {
                fatal = Some(error);
                break;
            }
        };
        if step.failed_attempt {
            shared.record_attempt_failure(permit.ip());
        }
        if step.authenticated {
            permit.release();
            // DeadlineReader may have shortened the socket timeout; restore
            // the normal authenticated-session budget.
            let _ = reader.set_read_timeout(Some(SESSION_IO_TIMEOUT));
        }

        if let Err(error) = deliver(shared, connection_id, &step, &queue) {
            outbound = match &error {
                FrameSinkError::Outbound(error) => Some(*error),
                FrameSinkError::Write(_) => None,
            };
            eprintln!(
                "SERVER_SESSION status=end reason={} code={} message={}",
                if outbound.is_some() {
                    "outbound_error"
                } else {
                    "write_error"
                },
                error.code(),
                error.message()
            );
            break;
        }

        if step.closed {
            break;
        }

        if step.advanced {
            if let Err(error) = autosave_world(shared) {
                fatal = Some(error);
                break;
            }
        }
    }

    if permit.expired() {
        shared.record_attempt_failure(permit.ip());
    }

    // No new chat pushes reach this connection once it leaves the registry.
    if let Ok(mut registry) = shared.registry.lock() {
        registry.remove(connection_id);
    }
    // No more responses can be produced, whatever ended the session.
    queue.close();

    if outbound.is_some() || fatal.is_some() {
        // Do not wait indefinitely for a peer that is not reading: stop both
        // directions. Frames already queued may be lost here, which is exactly
        // the documented backpressure close path.
        let _ = reader.shutdown(Shutdown::Both);
    }

    match writer.join() {
        Ok(Ok(())) => {}
        Ok(Err(error)) => {
            eprintln!(
                "SERVER_SESSION status=end reason=write_error code={} message={}",
                codes::FRAME_IO,
                error
            );
        }
        Err(_) => {
            eprintln!(
                "SERVER_SESSION status=end reason=writer_panic message=outbound writer thread panicked"
            );
        }
    }

    match shared.lock_world() {
        Ok(mut world) => world.close_connection(connection_id),
        Err(error) => {
            if fatal.is_none() {
                fatal = Some(error);
            }
        }
    }

    // A port probe (or any connect with no command frame) has nothing to
    // persist. Saving it would rotate the backup and rewrite an identical file
    // for every health check.
    if session_commands > 0 && fatal.is_none() {
        if let Err(error) = save_world(shared, "disconnect") {
            fatal = Some(error);
        }
    }

    if let Some(error) = fatal {
        return Err(error);
    }
    Ok(session_commands)
}

/// Reap finished session threads without blocking the accept loop.
fn reap_finished(
    handles: &mut Vec<thread::JoinHandle<io::Result<u64>>>,
    commands: &mut u64,
    failure: &mut Option<io::Error>,
) {
    let mut index = 0;
    while index < handles.len() {
        if !handles[index].is_finished() {
            index += 1;
            continue;
        }
        let handle = handles.swap_remove(index);
        match handle.join() {
            Ok(Ok(session_commands)) => {
                *commands = commands.saturating_add(session_commands);
            }
            Ok(Err(error)) => {
                if failure.is_none() {
                    *failure = Some(error);
                }
            }
            Err(_) => {
                if failure.is_none() {
                    *failure = Some(io::Error::other("listen session thread panicked"));
                }
            }
        }
    }
}

/// Persist the shared world for a completed non-empty session.
fn save_world(shared: &SharedServer, reason: &str) -> io::Result<()> {
    let Some(path) = shared.config.save_path.as_deref() else {
        return Ok(());
    };
    let mut save = shared
        .save
        .lock()
        .map_err(|_| io::Error::other("listen save mutex poisoned"))?;
    let world = shared.lock_world()?;
    persist(&world, path, reason)?;
    save.last_saved_tick = world.tick;
    save.saves = save.saves.saturating_add(1);
    Ok(())
}

/// Save path and tick written by a shutdown save.
#[derive(Debug, Clone, PartialEq, Eq)]
struct ShutdownSaveReport {
    /// File that received the atomic save.
    path: PathBuf,
    /// Authoritative tick written to that file.
    tick: u64,
}

/// Save the shared world from a shutdown handler and report what was written.
///
/// This is the same atomic save and lock order as [`save_world`], without any
/// signal handling, so it is directly testable. The handler may wait for an
/// in-flight save; both paths take the save mutex before the world mutex.
fn save_on_shutdown(
    shared: &SharedServer,
    reason: &str,
) -> Result<ShutdownSaveReport, PersistError> {
    let Some(path) = shared.config.save_path.clone() else {
        return Err(PersistError {
            code: save_codes::IO,
            message: "no save path configured".to_string(),
        });
    };
    let mut save = shared.save.lock().map_err(|_| PersistError {
        code: save_codes::IO,
        message: "listen save mutex poisoned".to_string(),
    })?;
    let world = shared.lock_world().map_err(|error| PersistError {
        code: save_codes::IO,
        message: error.to_string(),
    })?;
    persist(&world, &path, reason)?;
    save.last_saved_tick = world.tick;
    save.saves = save.saves.saturating_add(1);
    Ok(ShutdownSaveReport {
        path,
        tick: world.tick,
    })
}

/// Install the one-shot SIGINT/SIGTERM save-and-exit handler.
///
/// The closure runs on the `ctrlc` signal thread, not in an async-signal
/// context, so it can take the existing mutexes. A handler that cannot be
/// installed leaves the server running without shutdown-save protection.
///
/// The configured journal is closed after the save and before the process
/// exits, so a clean stop always leaves a close marker behind. A journal close
/// failure is reported but does not change the exit code, which follows the
/// save: the marker is a recovery aid, not a second world state.
fn install_shutdown_save(shared: Arc<SharedServer>) {
    let handler = move || {
        let code = match save_on_shutdown(&shared, "shutdown") {
            Ok(report) => {
                eprintln!(
                    "SERVER_SHUTDOWN save=ok path={} tick={}",
                    report.path.display(),
                    report.tick
                );
                0
            }
            Err(error) => {
                eprintln!(
                    "SERVER_SHUTDOWN save=error code={} error={error}",
                    error.code
                );
                1
            }
        };
        let _ = close_journal(&shared, "shutdown");
        std::process::exit(code);
    };
    match ctrlc::try_set_handler(handler) {
        Ok(()) => eprintln!("SERVER_SHUTDOWN install=ready"),
        Err(error) => eprintln!("SERVER_SHUTDOWN install=unavailable error={error}"),
    }
}

/// Why the configured journal could not be closed.
#[derive(Debug)]
enum JournalCloseError {
    /// Another thread panicked while holding the journal mutex.
    Poisoned,
    /// The runtime refused the close marker.
    Runtime(JournalRuntimeError),
}

impl JournalCloseError {
    /// Stable code for the `SERVER_JOURNAL` marker.
    const fn code(&self) -> &'static str {
        match self {
            Self::Poisoned => journal_codes::IO,
            Self::Runtime(error) => error.code(),
        }
    }
}

impl std::fmt::Display for JournalCloseError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Poisoned => formatter.write_str("journal mutex poisoned"),
            Self::Runtime(error) => write!(formatter, "{error}"),
        }
    }
}

/// Close the configured journal exactly once.
///
/// Returns `Ok(true)` when this call appended the close marker, `Ok(false)`
/// when no journal is configured or it was already closed, and an error when
/// the marker could not be written. The closed check and the append both run
/// under the journal mutex, so concurrent callers — the accept loop returning
/// while a shutdown handler runs — cannot append two markers. A runtime that is
/// already closed is left byte-identical, so a double close cannot panic or
/// grow the file.
fn close_journal(shared: &SharedServer, reason: &str) -> Result<bool, JournalCloseError> {
    let Some(journal) = shared.config.journal.as_ref() else {
        return Ok(false);
    };
    let mut runtime = journal.lock().map_err(|_| JournalCloseError::Poisoned)?;
    if runtime.is_closed() {
        return Ok(false);
    }
    match runtime.close() {
        Ok(()) => {
            println!(
                "SERVER_JOURNAL status=ok action=close reason={reason} path={} entries={} next_seq={} bytes={} snapshots={} compactions={}",
                runtime.path().display(),
                runtime.len(),
                runtime.next_seq(),
                runtime.file_bytes(),
                runtime.snapshots_recorded(),
                runtime.compactions()
            );
            Ok(true)
        }
        Err(error) => Err(JournalCloseError::Runtime(error)),
    }
}

/// Append one decided command to the configured journal.
///
/// The caller has already released the world lock and has not queued a
/// response yet, so the journal cannot deadlock on the world and cannot reorder
/// a frame ahead of its own record. Entry sequence order follows the shared
/// world lock's hand-off order, which is the same order in which commands were
/// decided; separate connections therefore interleave in decision order, not in
/// arrival order.
///
/// This is observation only. A failed append prints the stable
/// `SERVER_JOURNAL status=error action=append code=<code>` line and returns
/// without touching the response, the session, or the save path. A poisoned
/// mutex is reported the same way; the runtime itself marks a failed write and
/// refuses later appends until it is reopened.
fn append_journal(
    shared: &SharedServer,
    command: &ClientCommand,
    decision: CommandDecision,
    checksum_units: u64,
) -> Option<u64> {
    let journal = shared.config.journal.as_ref()?;
    let entry = JournalEntry::new(
        decision.tick,
        decision.player_id,
        decision.role.as_str(),
        decision.tag,
        canonical_command_checksum(command),
        decision.accepted,
        decision.code,
    );
    let result = match journal.lock() {
        Ok(mut runtime) => match runtime.append(entry) {
            Ok(appended) => {
                if appended.snapshot_due {
                    let header = runtime.header().clone();
                    if let Err(error) = runtime.maintain_snapshot(
                        appended.seq,
                        decision.tick,
                        checksum_units,
                        header.schema_version,
                        header.content_identity,
                    ) {
                        eprintln!(
                            "SERVER_JOURNAL status=error action=snapshot code={}",
                            error.code()
                        );
                    }
                }
                Ok(appended.seq)
            }
            Err(error) => Err(error),
        },
        Err(_) => Err(JournalRuntimeError::Unavailable),
    };
    match result {
        Ok(seq) => Some(seq),
        Err(error) => {
            eprintln!(
                "SERVER_JOURNAL status=error action=append code={}",
                error.code()
            );
            None
        }
    }
}

/// One-frame `auth.rate_limited` rejection that closes the pre-auth session.
fn rate_limited_step() -> Step {
    Step {
        responses: vec![ServerMessage::Reject {
            code: crate::auth::codes::AUTH_RATE_LIMITED.to_string(),
            message: RATE_LIMITED_MESSAGE.to_string(),
        }],
        closed: true,
        advanced: false,
        authenticated: false,
        failed_attempt: false,
    }
}

/// Build a one-frame rejection step for the listener-owned rollback path.
fn reject_step(code: &'static str, message: impl Into<String>) -> Step {
    Step {
        responses: vec![ServerMessage::Reject {
            code: code.to_string(),
            message: message.into(),
        }],
        closed: false,
        advanced: false,
        authenticated: false,
        failed_attempt: false,
    }
}

/// Run the configured periodic save when enough accepted ticks have elapsed.
fn autosave_world(shared: &SharedServer) -> io::Result<()> {
    if shared.config.autosave_ticks == 0 {
        return Ok(());
    }
    let Some(path) = shared.config.save_path.as_deref() else {
        return Ok(());
    };
    let mut save = shared
        .save
        .lock()
        .map_err(|_| io::Error::other("listen save mutex poisoned"))?;
    let world = shared.lock_world()?;
    if world.tick.saturating_sub(save.last_saved_tick) >= shared.config.autosave_ticks {
        persist(&world, path, "ticks")?;
        save.last_saved_tick = world.tick;
        save.saves = save.saves.saturating_add(1);
    }
    Ok(())
}

/// Why one response frame was not handed to the transport.
#[derive(Debug)]
enum FrameSinkError {
    /// The frame could not be encoded or written.
    Write(FrameError),
    /// The bounded queue rejected the frame.
    Outbound(OutboundError),
}

impl FrameSinkError {
    fn code(&self) -> &'static str {
        match self {
            Self::Write(error) => error.code(),
            Self::Outbound(error) => error.code(),
        }
    }

    fn message(&self) -> String {
        match self {
            Self::Write(error) => error.message(),
            Self::Outbound(error) => error.to_string(),
        }
    }
}

/// What one read/execute/write pass produced.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[cfg(test)]
struct ServeOutcome {
    /// Command frames read.
    commands: u64,
    /// Set when the queue rejected a response, which ends the session.
    outbound: Option<OutboundError>,
}

/// Read and answer command frames until the peer leaves or the session closes.
///
/// Returns the number of command frames read. The only `Err` is a save failure:
/// a read error ends the session quietly and a response-write or queue error
/// ends it too, without taking down the accept loop.
/// Server clock in seconds for token expiry, never zero.
///
/// The listener loop is the only wall-clock boundary: the world itself stores
/// an injected clock so unit tests stay deterministic.
fn clock_secs() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(1, |elapsed| elapsed.as_secs().max(1))
}

#[cfg(test)]
fn serve_frames<R, F>(
    reader: &mut R,
    mut send: F,
    world: &mut ServerWorld,
    config: &ListenConfig,
    last_saved_tick: &mut u64,
    saves: &mut u64,
) -> io::Result<ServeOutcome>
where
    R: Read,
    F: FnMut(&ServerMessage) -> Result<(), FrameSinkError>,
{
    let mut session_commands = 0u64;
    loop {
        let payload = match read_frame(&mut *reader) {
            Ok(payload) => payload,
            // A clean EOF at the frame boundary: the client closed without
            // `disconnect`.
            Err(FrameError::Truncated { actual: 0, .. }) => {
                return Ok(ServeOutcome {
                    commands: session_commands,
                    outbound: None,
                });
            }
            Err(FrameError::Io(error)) if session_ended(&error) => {
                return Ok(ServeOutcome {
                    commands: session_commands,
                    outbound: None,
                });
            }
            Err(error) => {
                eprintln!(
                    "SERVER_PROTOCOL status=error code={} message={}",
                    error.code(),
                    error.message()
                );
                return Ok(ServeOutcome {
                    commands: session_commands,
                    outbound: None,
                });
            }
        };
        session_commands += 1;

        world.set_auth_now(clock_secs());
        world.sweep_auth_tokens();
        let tick_before = world.tick;
        let responses = match decode_client_command(&payload) {
            Ok(command) => world.apply_all(&command),
            Err(rejection) => vec![rejection.into_message()],
        };
        for response in &responses {
            if let Err(error) = send(response) {
                let outbound = match &error {
                    FrameSinkError::Outbound(error) => Some(*error),
                    FrameSinkError::Write(_) => None,
                };
                eprintln!(
                    "SERVER_SESSION status=end reason={} code={} message={}",
                    if outbound.is_some() {
                        "outbound_error"
                    } else {
                        "write_error"
                    },
                    error.code(),
                    error.message()
                );
                return Ok(ServeOutcome {
                    commands: session_commands,
                    outbound,
                });
            }
        }

        if world.is_closed() {
            return Ok(ServeOutcome {
                commands: session_commands,
                outbound: None,
            });
        }

        if config.autosave_ticks > 0
            && world.tick > tick_before
            && world.tick.saturating_sub(*last_saved_tick) >= config.autosave_ticks
        {
            if let Some(path) = &config.save_path {
                persist(world, path, "ticks")?;
                *last_saved_tick = world.tick;
                *saves += 1;
            }
        }
    }
}

/// Inline adapter used by the fault harness: writes each response frame
/// directly to `writer`.
#[cfg(test)]
fn serve_io<R: Read, W: Write>(
    reader: &mut R,
    writer: &mut W,
    world: &mut ServerWorld,
    config: &ListenConfig,
    last_saved_tick: &mut u64,
    saves: &mut u64,
) -> io::Result<u64> {
    let send = |response: &ServerMessage| {
        write_json_frame(&mut *writer, response).map_err(FrameSinkError::Write)
    };
    let outcome = serve_frames(reader, send, world, config, last_saved_tick, saves)?;
    Ok(outcome.commands)
}

/// Listen-path adapter: encodes each response once and queues the exact bytes
/// the writer will put on the socket.
#[cfg(test)]
fn serve_io_outbound<R: Read>(
    reader: &mut R,
    queue: &OutboundQueue,
    world: &mut ServerWorld,
    config: &ListenConfig,
    last_saved_tick: &mut u64,
    saves: &mut u64,
) -> io::Result<ServeOutcome> {
    let send = |response: &ServerMessage| {
        let mut frame = Vec::new();
        write_json_frame(&mut frame, response).map_err(FrameSinkError::Write)?;
        queue.push(frame).map_err(FrameSinkError::Outbound)
    };
    serve_frames(reader, send, world, config, last_saved_tick, saves)
}

fn session_ended(error: &io::Error) -> bool {
    matches!(
        error.kind(),
        io::ErrorKind::UnexpectedEof
            | io::ErrorKind::ConnectionReset
            | io::ErrorKind::ConnectionAborted
            | io::ErrorKind::BrokenPipe
            | io::ErrorKind::WouldBlock
            | io::ErrorKind::TimedOut
    )
}

/// A failed save with its stable save error code preserved.
#[derive(Debug)]
struct PersistError {
    code: &'static str,
    message: String,
}

impl std::fmt::Display for PersistError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str(&self.message)
    }
}

impl std::error::Error for PersistError {}

impl From<PersistError> for io::Error {
    fn from(error: PersistError) -> Self {
        io::Error::other(format!("{}: {}", error.code, error.message))
    }
}

fn persist(world: &ServerWorld, path: &Path, reason: &str) -> Result<SaveReport, PersistError> {
    let saved = match world.save_rotate() {
        None => world.save_to(path).map(|report| (report, None)),
        Some(keep) => world
            .save_to_rotating(path, keep)
            .map(|rotated| (rotated.save, Some(rotated.rotation))),
    };
    let (report, rotation) = match saved {
        Ok(saved) => saved,
        Err(error) => {
            let failure = PersistError {
                code: error.code(),
                message: error.to_string(),
            };
            eprintln!(
                "SERVER_SAVE status=error action=save reason={reason} path={} code={} error={}",
                path.display(),
                failure.code,
                failure.message
            );
            return Err(failure);
        }
    };
    println!(
        "SERVER_SAVE status=ok action=save reason={reason} path={} bytes={} tick={} checksum={} backup_rotated={}",
        path.display(),
        report.bytes,
        world.tick,
        world.checksum(),
        report.backup_rotated
    );
    if let Some(rotation) = rotation {
        match rotation.error {
            Some(error) => println!(
                "SERVER_SAVE_ROTATE status=error keep={} files={} error={error}",
                rotation.keep, rotation.files
            ),
            None => println!(
                "SERVER_SAVE_ROTATE status=ok keep={} files={}",
                rotation.keep, rotation.files
            ),
        }
    }
    Ok(report)
}

/// Report from the in-process listen/save loopback smoke.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SaveSmokeReport {
    /// Final save file size.
    pub bytes: u64,
    /// Tick restored from disk.
    pub tick: u64,
    /// Checksum restored from disk.
    pub checksum: String,
    /// Backing file used by the smoke (already removed).
    pub path: PathBuf,
}

/// Exercise the real listen path over TCP loopback and then reload the file.
///
/// The server binds `127.0.0.1:0`, accepts one session, applies
/// hello → set_tax → place_road → disconnect, saves on disconnect, and exits.
/// The client then loads the save and requires the same tick and checksum. The
/// temp directory is removed before returning.
pub fn run_save_load_smoke() -> io::Result<SaveSmokeReport> {
    let directory =
        std::env::temp_dir().join(format!("townsmith-save-loopback-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&directory);
    std::fs::create_dir_all(&directory)?;
    let path = directory.join("world.json");

    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0))?;
    let address = listener.local_addr()?;
    let config = ListenConfig {
        save_path: Some(path.clone()),
        autosave_ticks: 0,
        shutdown_save: false,
        journal: None,
        tls: None,
        journal_boundary_entries: 0,
    };

    let server = thread::spawn(move || {
        run_listen(listener, ServerWorld::new(LOOPBACK_SEED), config, Some(1))
    });
    let client_result = run_smoke_client(address);
    let server_result = server
        .join()
        .map_err(|_| io::Error::other("listen save smoke server thread panicked"))?;

    client_result?;
    let report = server_result?;

    let loaded =
        ServerWorld::load_from(&path).map_err(|error| io::Error::other(error.to_string()))?;
    if loaded.world.tick != report.tick || loaded.world.checksum() != report.checksum {
        return Err(io::Error::other(format!(
            "save smoke mismatch: server tick={} checksum={}, disk tick={} checksum={}",
            report.tick,
            report.checksum,
            loaded.world.tick,
            loaded.world.checksum()
        )));
    }
    if temp_path(&path).exists() {
        return Err(io::Error::other("save smoke left a .tmp file"));
    }

    let bytes = loaded.report.bytes;
    let checksum = loaded.world.checksum();
    let tick = loaded.world.tick;
    std::fs::remove_dir_all(&directory)?;
    Ok(SaveSmokeReport {
        bytes,
        tick,
        checksum,
        path,
    })
}

fn run_smoke_client(address: SocketAddr) -> io::Result<()> {
    let mut stream = TcpStream::connect_timeout(&address, SESSION_IO_TIMEOUT)?;
    configure_stream(&stream)?;

    let mut reference = ServerWorld::new(LOOPBACK_SEED);
    let commands = [
        ClientCommand::Hello {
            protocol_version: PROTOCOL_VERSION,
            content_hash: "0123456789abcdef".repeat(4),
            player_name: "save-smoke".to_string(),
        },
        ClientCommand::SetTax {
            resident_rate: 12,
            business_rate: 8,
        },
        ClientCommand::PlaceRoad {
            start: [0, 0],
            end: [8, 0],
        },
        ClientCommand::Disconnect,
    ];

    for command in commands {
        let expected = reference.apply(&command);
        write_json_frame(&mut stream, &command)
            .map_err(|error| io::Error::other(error.to_string()))?;
        let actual: ServerMessage =
            read_json_frame(&mut stream).map_err(|error| io::Error::other(error.to_string()))?;
        if actual != expected {
            return Err(io::Error::other(format!(
                "save smoke mismatch for `{}`: expected {expected:?}, received {actual:?}",
                command.tag()
            )));
        }
    }

    Ok(())
}

#[cfg(test)]
mod network_faults;

#[cfg(test)]
mod stress;

#[cfg(test)]
mod lock_smoke;

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::sync::atomic::{AtomicU64, Ordering};

    static COUNTER: AtomicU64 = AtomicU64::new(0);

    #[test]
    fn deadline_reader_stops_a_partial_frame() {
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
        let address = listener.local_addr().expect("address");
        let mut client = TcpStream::connect(address).expect("connect");
        let (mut server, _) = listener.accept().expect("accept");
        client.write_all(&[0, 0]).expect("partial header");
        let deadline = Instant::now() + Duration::from_millis(100);
        let mut reader = DeadlineReader {
            stream: &mut server,
            deadline,
        };
        let started = Instant::now();
        let error = read_frame(&mut reader).expect_err("partial frame must time out");
        assert!(
            matches!(
                error,
                FrameError::Io(ref error)
                    if matches!(
                        error.kind(),
                        io::ErrorKind::TimedOut | io::ErrorKind::WouldBlock
                    )
            ),
            "unexpected frame error: {error:?}"
        );
        assert!(started.elapsed() < Duration::from_secs(1));
    }

    #[test]
    fn pre_auth_permit_expires_and_release_is_idempotent() {
        let permit = PreAuthPermit::aged(11);
        assert!(permit.expired(), "a silent socket past the deadline is cut");
        let mut released = PreAuthPermit::detached();
        assert!(!released.expired());
        released.release();
        released.release();
        assert!(!released.expired(), "an authenticated session is not cut");
    }

    #[test]
    fn canonical_ip_folds_ipv4_mapped_ipv6() {
        let mapped = "::ffff:127.0.0.1".parse().expect("mapped address");
        assert_eq!(
            canonical_ip(mapped),
            IpAddr::V4(Ipv4Addr::new(127, 0, 0, 1))
        );
        let native = "2001:db8::1".parse().expect("native address");
        assert_eq!(canonical_ip(native), native);
    }

    #[test]
    fn pre_auth_caps_enforce_per_ip_and_global_limits() {
        let mut caps = PreAuthCaps::default();
        let peer = IpAddr::V4(Ipv4Addr::new(127, 0, 0, 1));
        for _ in 0..PRE_AUTH_PER_IP {
            assert!(caps.try_acquire(peer));
        }
        assert!(!caps.try_acquire(peer), "per-IP cap");
        caps.release(peer);
        assert_eq!(caps.total, PRE_AUTH_PER_IP - 1, "release drops the total");
        assert!(caps.try_acquire(peer), "a released slot is reusable");
        assert_eq!(caps.total, PRE_AUTH_PER_IP, "reacquire restores the total");

        let mut caps = PreAuthCaps::default();
        for index in 0..PRE_AUTH_GLOBAL / PRE_AUTH_PER_IP {
            let ip = IpAddr::V4(Ipv4Addr::new(10, 0, 0, u8::try_from(index).expect("octet")));
            for _ in 0..PRE_AUTH_PER_IP {
                assert!(caps.try_acquire(ip));
            }
        }
        assert!(
            !caps.try_acquire(IpAddr::V4(Ipv4Addr::new(10, 0, 1, 0))),
            "global cap"
        );
        caps.release(IpAddr::V4(Ipv4Addr::new(10, 0, 0, 0)));
        assert_eq!(caps.total, PRE_AUTH_GLOBAL - 1, "global release");
        assert!(
            caps.try_acquire(IpAddr::V4(Ipv4Addr::new(10, 0, 1, 0))),
            "a global slot released by one IP is reusable by another"
        );
    }

    #[test]
    fn ip_attempt_budget_refuses_after_limit_and_recovers_after_window() {
        let start = Instant::now();
        let peer = IpAddr::V4(Ipv4Addr::new(127, 0, 0, 1));
        let mut budget = IpAttemptBudget::default();
        for _ in 0..IP_ATTEMPT_LIMIT {
            assert!(budget.allows(peer, start));
            budget.charge(peer, start);
        }
        assert!(!budget.allows(peer, start), "refused after the budget");
        assert!(
            !budget.allows(peer, start + IP_ATTEMPT_WINDOW - Duration::from_millis(1)),
            "still refused before the window closes"
        );
        assert_eq!(budget.failures(peer), IP_ATTEMPT_LIMIT);
        assert!(
            budget.allows(peer, start + IP_ATTEMPT_WINDOW),
            "window expiry restores the budget"
        );
        assert_eq!(budget.len(), 0, "the expired entry was cleaned up");
        assert!(budget.allows(peer, start + IP_ATTEMPT_WINDOW));
        budget.charge(peer, start + IP_ATTEMPT_WINDOW);
        assert_eq!(budget.failures(peer), 1, "recovery starts a fresh window");
    }

    #[test]
    fn ip_attempt_budget_isolates_other_ips() {
        let start = Instant::now();
        let peer = IpAddr::V4(Ipv4Addr::new(127, 0, 0, 1));
        let other = IpAddr::V4(Ipv4Addr::new(127, 0, 0, 2));
        let mut budget = IpAttemptBudget::default();
        for _ in 0..IP_ATTEMPT_LIMIT {
            budget.charge(peer, start);
        }
        assert!(!budget.allows(peer, start));
        assert!(budget.allows(other, start), "another IP keeps its budget");
        budget.charge(other, start);
        assert!(budget.allows(other, start));
        assert_eq!(budget.failures(other), 1);
    }

    #[test]
    fn ip_attempt_budget_canonicalizes_ipv4_mapped_ipv6() {
        let start = Instant::now();
        let v4 = IpAddr::V4(Ipv4Addr::new(127, 0, 0, 1));
        let mapped: IpAddr = "::ffff:127.0.0.1".parse().expect("mapped address");
        let mut budget = IpAttemptBudget::default();
        for _ in 0..IP_ATTEMPT_LIMIT {
            budget.charge(mapped, start);
        }
        assert!(
            !budget.allows(v4, start),
            "mapped and IPv4 share one budget"
        );
        assert_eq!(budget.failures(v4), IP_ATTEMPT_LIMIT);

        let mut reverse = IpAttemptBudget::default();
        reverse.charge(v4, start);
        assert_eq!(reverse.failures(mapped), 1);
    }

    #[test]
    fn ip_attempt_budget_is_bounded_and_cleans_expired_entries() {
        let start = Instant::now();
        let window = Duration::from_secs(60);
        let mut budget = IpAttemptBudget::with_limits(2, window, 2);
        let first = IpAddr::V4(Ipv4Addr::new(10, 0, 0, 1));
        let second = IpAddr::V4(Ipv4Addr::new(10, 0, 0, 2));
        let third = IpAddr::V4(Ipv4Addr::new(10, 0, 0, 3));
        let fourth = IpAddr::V4(Ipv4Addr::new(10, 0, 0, 4));
        budget.charge(first, start);
        budget.charge(second, start);
        assert_eq!(budget.len(), 2);
        budget.charge(third, start);
        assert_eq!(budget.len(), 2, "capacity is enforced");
        assert_eq!(budget.failures(first), 0, "oldest unblocked entry evicted");
        assert_eq!(budget.failures(second), 1);
        assert_eq!(budget.failures(third), 1);

        let later = start + window;
        budget.charge(fourth, later);
        assert_eq!(budget.len(), 1, "expired entries are pruned on insertion");
        assert_eq!(budget.failures(fourth), 1);

        let mut blocked = IpAttemptBudget::with_limits(1, window, 1);
        blocked.charge(first, start);
        blocked.charge(second, start);
        assert_eq!(blocked.len(), 1, "active blocked entry is not evicted");
        assert!(!blocked.allows(first, start));
        assert_eq!(blocked.failures(second), 0);
    }

    #[test]
    fn normal_hello_transition_is_not_a_failed_handshake() {
        let hello = ClientCommand::Hello {
            protocol_version: PROTOCOL_VERSION,
            content_hash: "0123456789abcdef".repeat(4),
            player_name: "tester".to_string(),
        };
        let join = ClientCommand::AuthJoin {
            account: "alice".to_string(),
            credential: "bad".to_string(),
        };
        let resume = ClientCommand::Resume {
            session_id: "token".to_string(),
            last_tick: 0,
        };
        let probe = ClientCommand::SetTax {
            resident_rate: 1,
            business_rate: 1,
        };
        assert!(
            !is_failed_handshake_attempt(&hello, crate::auth::codes::AUTH_REQUIRED),
            "the normal auth_required transition is not charged"
        );
        assert!(is_failed_handshake_attempt(
            &join,
            crate::auth::codes::AUTH_INVALID
        ));
        assert!(is_failed_handshake_attempt(
            &resume,
            crate::auth::codes::RESUME_REVOKED
        ));
        assert!(!is_failed_handshake_attempt(
            &probe,
            crate::world::codes::NOT_HELLO
        ));
    }

    #[test]
    fn shared_pre_auth_checks_attempt_budget_before_caps() {
        let shared = SharedServer {
            world: Mutex::new(ServerWorld::new(LOOPBACK_SEED)),
            registry: Mutex::new(SessionRegistry::default()),
            save: Mutex::new(SaveState {
                last_saved_tick: 0,
                saves: 0,
            }),
            config: ListenConfig::default(),
            boundaries: Mutex::new(BoundaryRing::new(0)),
            tls_handshake_failures: Mutex::new(0),
            pre_auth: Arc::new(Mutex::new(PreAuthCaps::default())),
            ip_attempts: Mutex::new(IpAttemptBudget::default()),
        };
        let start = Instant::now();
        let peer = IpAddr::V4(Ipv4Addr::new(127, 0, 0, 1));
        let other = IpAddr::V4(Ipv4Addr::new(127, 0, 0, 2));
        for _ in 0..IP_ATTEMPT_LIMIT {
            shared.record_attempt_failure_at(peer, start);
        }
        assert_eq!(
            shared.acquire_pre_auth_at(peer, start).err(),
            Some(RATE_LIMITED_MESSAGE)
        );
        let permit = shared
            .acquire_pre_auth_at(other, start)
            .expect("other IP is unaffected");
        drop(permit);
        assert!(
            shared
                .acquire_pre_auth_at(peer, start + IP_ATTEMPT_WINDOW)
                .is_ok(),
            "window recovery admits the IP again"
        );
    }

    fn temp_dir() -> PathBuf {
        let unique = COUNTER.fetch_add(1, Ordering::Relaxed);
        let path =
            std::env::temp_dir().join(format!("townsmith-listen-{}-{unique}", std::process::id()));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).expect("temp dir");
        path
    }

    fn client_exchange(
        address: SocketAddr,
        commands: &[ClientCommand],
    ) -> io::Result<Vec<ServerMessage>> {
        let mut stream = TcpStream::connect_timeout(&address, SESSION_IO_TIMEOUT)?;
        configure_stream(&stream)?;
        let mut responses = Vec::with_capacity(commands.len());
        for command in commands {
            write_json_frame(&mut stream, command)
                .map_err(|error| io::Error::other(error.to_string()))?;
            responses.push(
                read_json_frame(&mut stream)
                    .map_err(|error| io::Error::other(error.to_string()))?,
            );
        }
        Ok(responses)
    }

    fn hello() -> ClientCommand {
        ClientCommand::Hello {
            protocol_version: PROTOCOL_VERSION,
            content_hash: "0123456789abcdef".repeat(4),
            player_name: "tester".to_string(),
        }
    }

    #[test]
    fn shutdown_save_writes_the_current_tick_without_a_signal() {
        let directory = temp_dir();
        let path = directory.join("shutdown.json");
        let mut world = ServerWorld::new(LOOPBACK_SEED);
        world.tick = 7;
        let expected = world.checksum();
        let shared = SharedServer {
            world: Mutex::new(world),
            registry: Mutex::new(SessionRegistry::default()),
            save: Mutex::new(SaveState {
                last_saved_tick: 0,
                saves: 0,
            }),
            config: ListenConfig {
                save_path: Some(path.clone()),
                autosave_ticks: 0,
                shutdown_save: true,
                journal: None,
                tls: None,
                journal_boundary_entries: 0,
            },
            boundaries: Mutex::new(BoundaryRing::new(0)),
            tls_handshake_failures: Mutex::new(0),
            pre_auth: Arc::new(Mutex::new(PreAuthCaps::default())),
            ip_attempts: Mutex::new(IpAttemptBudget::default()),
        };

        let report = save_on_shutdown(&shared, "shutdown").expect("shutdown save");
        assert_eq!(report.path, path);
        assert_eq!(report.tick, 7);
        assert_eq!(shared.save.lock().expect("save").saves, 1);
        assert!(
            !crate::save::temp_path(&path).exists(),
            "atomic temp removed"
        );
        let loaded = ServerWorld::load_from(&path).expect("load");
        assert_eq!(loaded.world.tick, 7);
        assert_eq!(loaded.world.checksum(), expected);
    }

    #[test]
    fn disconnect_saves_and_reload_resumes_the_tick() {
        let directory = temp_dir();
        let path = directory.join("world.json");
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
        let address = listener.local_addr().expect("address");
        let config = ListenConfig {
            save_path: Some(path.clone()),
            autosave_ticks: 0,
            shutdown_save: false,
            journal: None,
            tls: None,
            journal_boundary_entries: 0,
        };

        let server = thread::spawn(move || {
            run_listen(listener, ServerWorld::new(LOOPBACK_SEED), config, Some(1))
        });

        let responses = client_exchange(
            address,
            &[
                hello(),
                ClientCommand::SetTax {
                    resident_rate: 12,
                    business_rate: 8,
                },
                ClientCommand::PlaceRoad {
                    start: [0, 0],
                    end: [8, 0],
                },
                ClientCommand::Disconnect,
            ],
        )
        .expect("exchange");
        assert!(matches!(
            responses[0],
            ServerMessage::Welcome { tick: 0, .. }
        ));
        assert!(matches!(
            responses[1],
            ServerMessage::Snapshot { tick: 1, .. }
        ));
        assert!(matches!(
            responses[2],
            ServerMessage::Snapshot { tick: 2, .. }
        ));
        assert_eq!(responses[3], ServerMessage::Goodbye);

        let report = server.join().expect("server thread").expect("listen");
        assert_eq!(report.sessions, 1);
        assert_eq!(report.commands, 4);
        assert_eq!(report.saves, 1);
        assert_eq!(report.tick, 2);

        let loaded = ServerWorld::load_from(&path).expect("load");
        assert_eq!(loaded.world.tick, 2);
        assert_eq!(loaded.world.checksum(), report.checksum);
        assert_eq!(loaded.world.roads.roads.len(), 1);
        assert!(!temp_path(&path).exists());
        fs::remove_dir_all(&directory).expect("cleanup");
    }

    #[test]
    fn autosave_writes_once_per_configured_tick_window() {
        let directory = temp_dir();
        let path = directory.join("world.json");
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
        let address = listener.local_addr().expect("address");
        let config = ListenConfig {
            save_path: Some(path.clone()),
            autosave_ticks: 1,
            shutdown_save: false,
            journal: None,
            tls: None,
            journal_boundary_entries: 0,
        };

        let server = thread::spawn(move || {
            run_listen(listener, ServerWorld::new(LOOPBACK_SEED), config, Some(1))
        });

        // Only `set_tax` changes the tick; `ping` does not trigger an autosave.
        client_exchange(
            address,
            &[
                hello(),
                ClientCommand::SetTax {
                    resident_rate: 12,
                    business_rate: 8,
                },
                ClientCommand::Ping { nonce: 3 },
                ClientCommand::Disconnect,
            ],
        )
        .expect("exchange");

        let report = server.join().expect("server thread").expect("listen");
        assert_eq!(
            report.saves, 2,
            "one periodic save plus the disconnect save"
        );
        assert_eq!(report.tick, 1);
        assert!(path.is_file());
        fs::remove_dir_all(&directory).expect("cleanup");
    }

    #[test]
    fn sessions_cap_serves_a_reconnect_on_the_same_world() {
        use crate::world::ClientRole;

        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
        let address = listener.local_addr().expect("address");
        let config = ListenConfig::default();

        let server = thread::spawn(move || {
            run_listen(
                listener,
                ServerWorld::with_role(LOOPBACK_SEED, ClientRole::Mayor),
                config,
                Some(2),
            )
        });

        let first = client_exchange(
            address,
            &[
                hello(),
                ClientCommand::PlaceRoad {
                    start: [0, 0],
                    end: [8, 0],
                },
                ClientCommand::Disconnect,
            ],
        )
        .expect("first session");
        let token = match &first[0] {
            ServerMessage::Welcome {
                session_token,
                tick: 0,
                resumed: false,
                ..
            } => session_token.clone(),
            other => panic!("expected a fresh welcome, got {other:?}"),
        };
        assert!(matches!(first[1], ServerMessage::Snapshot { tick: 1, .. }));
        assert_eq!(first[2], ServerMessage::Goodbye);

        // The resume window left by `disconnect` is process-local and survives
        // into the next accepted connection.
        let mut second = TcpStream::connect_timeout(&address, SESSION_IO_TIMEOUT).expect("connect");
        configure_stream(&second).expect("configure");
        write_json_frame(
            &mut second,
            &ClientCommand::Resume {
                session_id: token.clone(),
                last_tick: 1,
            },
        )
        .expect("resume");
        let resumed: ServerMessage = read_json_frame(&mut second).expect("resume welcome");
        match &resumed {
            ServerMessage::Welcome {
                session_token,
                resumed: true,
                tick: 1,
                ..
            } => assert_eq!(session_token, &token),
            other => panic!("expected a resumed welcome, got {other:?}"),
        }
        let snapshot: ServerMessage = read_json_frame(&mut second).expect("resume snapshot");
        assert!(matches!(snapshot, ServerMessage::Snapshot { tick: 1, .. }));

        write_json_frame(&mut second, &ClientCommand::Ping { nonce: 7 }).expect("ping");
        let pong: ServerMessage = read_json_frame(&mut second).expect("pong");
        assert_eq!(pong, ServerMessage::Pong { nonce: 7 });

        write_json_frame(&mut second, &ClientCommand::Disconnect).expect("disconnect");
        let goodbye: ServerMessage = read_json_frame(&mut second).expect("goodbye");
        assert_eq!(goodbye, ServerMessage::Goodbye);

        let report = server.join().expect("server thread").expect("listen");
        assert_eq!(report.sessions, 2);
        // Both the fresh session (hello/place_road/disconnect) and the resumed
        // session (resume/ping/disconnect) contribute three frames.
        assert_eq!(report.commands, 6);
        assert_eq!(report.tick, 1);
        assert!(report.saves == 0);
    }

    #[test]
    fn writer_thread_preserves_multi_frame_order_over_tcp() {
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
        let address = listener.local_addr().expect("address");
        let server = thread::spawn(move || {
            run_listen(
                listener,
                ServerWorld::new(LOOPBACK_SEED),
                ListenConfig::default(),
                Some(1),
            )
        });

        let mut stream = TcpStream::connect_timeout(&address, SESSION_IO_TIMEOUT).expect("connect");
        configure_stream(&stream).expect("configure");

        // Coalesce four commands into one client write. The server must answer
        // them in the same order through the queue and writer thread.
        let mut encoded = Vec::new();
        write_json_frame(&mut encoded, &hello()).expect("hello");
        for nonce in [1, 2, 3] {
            write_json_frame(&mut encoded, &ClientCommand::Ping { nonce }).expect("ping");
        }
        stream.write_all(&encoded).expect("coalesced commands");
        stream.flush().expect("flush commands");

        let welcome: ServerMessage = read_json_frame(&mut stream).expect("welcome");
        assert!(matches!(welcome, ServerMessage::Welcome { tick: 0, .. }));
        for nonce in [1, 2, 3] {
            let pong: ServerMessage = read_json_frame(&mut stream).expect("pong");
            assert_eq!(pong, ServerMessage::Pong { nonce });
        }

        write_json_frame(&mut stream, &ClientCommand::Disconnect).expect("disconnect");
        let goodbye: ServerMessage = read_json_frame(&mut stream).expect("goodbye");
        assert_eq!(goodbye, ServerMessage::Goodbye);

        let report = server.join().expect("server thread").expect("listen");
        assert_eq!(report.sessions, 1);
        assert_eq!(report.commands, 5);
        assert_eq!(report.tick, 0);
    }

    #[test]
    fn reader_eof_shuts_the_outbound_writer_down() {
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
        let address = listener.local_addr().expect("address");
        let server = thread::spawn(move || {
            run_listen(
                listener,
                ServerWorld::new(LOOPBACK_SEED),
                ListenConfig::default(),
                Some(1),
            )
        });

        let mut stream = TcpStream::connect_timeout(&address, SESSION_IO_TIMEOUT).expect("connect");
        configure_stream(&stream).expect("configure");
        write_json_frame(&mut stream, &hello()).expect("hello");
        let welcome: ServerMessage = read_json_frame(&mut stream).expect("welcome");
        assert!(matches!(welcome, ServerMessage::Welcome { .. }));

        // Dropping the client sends EOF. The server closes the queue, joins the
        // writer, and returns from `run_listen`; a leaked writer thread would
        // hang this test instead.
        drop(stream);

        let report = server.join().expect("server thread").expect("listen");
        assert_eq!(report.sessions, 1);
        assert_eq!(report.commands, 1);
        assert_eq!(report.saves, 0);
    }

    #[test]
    fn save_load_smoke_is_deterministic() {
        let first = run_save_load_smoke().expect("first smoke");
        let second = run_save_load_smoke().expect("second smoke");
        assert_eq!(first.bytes, second.bytes);
        assert_eq!(first.tick, 2);
        assert_eq!(first.checksum, second.checksum);
        assert_eq!(first.path, second.path);
        assert_eq!(first.checksum.len(), 16);
    }
    fn hello_named(name: &str) -> ClientCommand {
        ClientCommand::Hello {
            protocol_version: PROTOCOL_VERSION,
            content_hash: "0123456789abcdef".repeat(4),
            player_name: name.to_string(),
        }
    }

    fn connect_client(address: SocketAddr) -> io::Result<TcpStream> {
        let stream = TcpStream::connect_timeout(&address, SESSION_IO_TIMEOUT)?;
        configure_stream(&stream)?;
        Ok(stream)
    }

    fn exchange_one(stream: &mut TcpStream, command: &ClientCommand) -> io::Result<ServerMessage> {
        write_json_frame(stream, command).map_err(|error| io::Error::other(error.to_string()))?;
        read_json_frame(stream).map_err(|error| io::Error::other(error.to_string()))
    }

    #[test]
    fn chat_is_pushed_to_the_other_live_session_once() {
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
        let address = listener.local_addr().expect("address");
        let server = thread::spawn(move || {
            run_listen(
                listener,
                ServerWorld::new(LOOPBACK_SEED),
                ListenConfig::default(),
                Some(2),
            )
        });

        let mut alice = connect_client(address).expect("alice");
        assert!(matches!(
            exchange_one(&mut alice, &hello_named("alice")).expect("alice hello"),
            ServerMessage::Welcome { .. }
        ));
        let mut bob = connect_client(address).expect("bob");
        assert!(matches!(
            exchange_one(&mut bob, &hello_named("bob")).expect("bob hello"),
            ServerMessage::Welcome { .. }
        ));

        let alice_chat = exchange_one(
            &mut alice,
            &ClientCommand::Chat {
                text: "hello".to_string(),
            },
        )
        .expect("alice chat");
        let alice_entry = match alice_chat {
            ServerMessage::ChatSent { entry, .. } => entry,
            other => panic!("expected alice chat_sent, got {other:?}"),
        };
        let bob_chat = read_json_frame::<_, ServerMessage>(&mut bob)
            .map_err(|error| io::Error::other(format!("bob push: {error}")))
            .expect("bob push");
        let bob_entry = match bob_chat {
            ServerMessage::ChatSent { entry, .. } => entry,
            other => panic!("expected bob chat_sent, got {other:?}"),
        };
        assert_eq!(alice_entry.seq, bob_entry.seq);
        assert_eq!(alice_entry.text, "hello");
        assert_eq!(bob_entry.text, "hello");
        assert_eq!(alice_entry.player_id, bob_entry.player_id);

        assert_eq!(
            exchange_one(&mut alice, &ClientCommand::Disconnect).expect("alice goodbye"),
            ServerMessage::Goodbye
        );
        assert_eq!(
            exchange_one(&mut bob, &ClientCommand::Disconnect).expect("bob goodbye"),
            ServerMessage::Goodbye
        );
        let report = server.join().expect("server thread").expect("listen");
        assert_eq!(report.sessions, 2);
        assert_eq!(report.commands, 5);
    }
}
