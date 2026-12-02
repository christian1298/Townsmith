//! Deterministic rollback smoke over the real listener (D-040).
//!
//! [`run_rollback_smoke`] binds an ephemeral loopback port, serves one Admin
//! session with a journal and a one-entry boundary ring, and drives the full
//! preview/apply/resync flow over the v1 protocol:
//!
//! 1. `hello` completes (journal sequence 1, boundary tick 0).
//! 2. Three roads are accepted (sequences 2–4, ticks 1–3).
//! 3. A preview through sequence 2 selects the tick-1 boundary with a
//!    deterministic checksum and discards exactly two entries; the live world
//!    is unchanged.
//! 4. An apply with a wrong checksum is rejected with
//!    `journal.checksum_mismatch`.
//! 5. The matching apply restores tick 1, pushes a resync snapshot, and
//!    increments the in-memory epoch to 1.
//! 6. `server_status` reports the restored tick, one road, and the preview
//!    checksum; the Admin audit ring records `journal_rollback_apply`.
//!
//! Everything is response-driven: no sleeps, no wall clock. The temp directory
//! is `std::env::temp_dir()` based (so `TMPDIR` is honored), named from the
//! process id and a process-local counter, and removed on drop.

use std::fs;
use std::io;
use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;

use crate::journal_cli;
use crate::protocol::{
    codes, configure_stream, frame_to_io, read_json_frame, write_json_frame, ClientCommand,
    ServerMessage, LOOPBACK_SEED, PROTOCOL_VERSION, SESSION_IO_TIMEOUT,
};
use crate::world::{ClientRole, ServerWorld};

use super::{run_listen, ListenConfig};

/// Round-trip content hash accepted by the smoke's `hello`.
const CONTENT_HASH: &str = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

/// Journal sequence targeted by the preview and apply steps.
const ROLLBACK_THROUGH_SEQ: u64 = 2;

/// One process-local counter for temp directory names (no wall clock).
static NEXT: AtomicU64 = AtomicU64::new(1);

/// Observed results of one rollback smoke run.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RollbackSmokeReport {
    /// The preview selected the expected boundary, checksum, and tag.
    pub preview: bool,
    /// The preview checksum equals the tick-1 world checksum.
    pub checksum: bool,
    /// A wrong checksum was rejected with `journal.checksum_mismatch`.
    pub wrong_checksum: bool,
    /// The matching apply returned `journal_rollback_applied`.
    pub apply: bool,
    /// The world was restored to the boundary tick, roads, and checksum.
    pub restore: bool,
    /// The session audit ring recorded `journal_rollback_apply`.
    pub audit: bool,
    /// Rollback epoch after the apply.
    pub epoch: u64,
    /// Selected boundary tick.
    pub boundary_tick: u64,
    /// Selected boundary journal sequence.
    pub boundary_last_seq: u64,
    /// Exact entries discarded by the apply.
    pub discarded_entries: u64,
    /// Tick read back after the rollback.
    pub restored_tick: u64,
    /// Road count read back after the rollback.
    pub restored_roads: u32,
    /// Checksum read back after the rollback.
    pub restored_checksum: String,
}

struct TempDir(PathBuf);

impl TempDir {
    fn new() -> io::Result<Self> {
        let path = std::env::temp_dir().join(format!(
            "townsmith-rollback-smoke-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path)?;
        Ok(Self(path))
    }

    fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn fail(message: impl Into<String>) -> io::Error {
    io::Error::other(message.into())
}

fn require(condition: bool, message: impl Into<String>) -> io::Result<()> {
    if condition {
        Ok(())
    } else {
        Err(fail(message))
    }
}

fn send(stream: &mut TcpStream, command: &ClientCommand) -> io::Result<()> {
    write_json_frame(stream, command).map_err(frame_to_io)
}

/// Read the next server frame, skipping unsolicited chat pushes.
fn recv_skip_chat(stream: &mut TcpStream) -> io::Result<ServerMessage> {
    loop {
        let message = read_json_frame(stream).map_err(frame_to_io)?;
        if !matches!(message, ServerMessage::ChatSent { .. }) {
            return Ok(message);
        }
    }
}

fn place_road(stream: &mut TcpStream, start: [i32; 2], end: [i32; 2]) -> io::Result<(u64, String)> {
    send(stream, &ClientCommand::PlaceRoad { start, end })?;
    match recv_skip_chat(stream)? {
        ServerMessage::Snapshot { tick, checksum, .. } => Ok((tick, checksum)),
        other => Err(fail(format!("expected snapshot, got {other:?}"))),
    }
}

fn status(stream: &mut TcpStream) -> io::Result<(u64, String, u32)> {
    send(stream, &ClientCommand::ServerStatus)?;
    match recv_skip_chat(stream)? {
        ServerMessage::ServerStatus {
            tick,
            checksum,
            roads,
            ..
        } => Ok((tick, checksum, roads)),
        other => Err(fail(format!("expected server_status, got {other:?}"))),
    }
}

/// Exercise the real listen path over TCP loopback and report what it observed.
///
/// The server binds `127.0.0.1:0`, serves one Admin session with
/// `journal_boundary_entries = 1` and a journal in a temp directory, and exits
/// on disconnect. The temp directory is removed before returning.
pub fn run_rollback_smoke() -> io::Result<RollbackSmokeReport> {
    let directory = TempDir::new()?;
    let opened = journal_cli::open_or_create(directory.path(), LOOPBACK_SEED, CONTENT_HASH)
        .map_err(|error| io::Error::other(error.to_string()))?;

    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0))?;
    let address = listener.local_addr()?;
    let config = ListenConfig {
        save_path: None,
        autosave_ticks: 0,
        shutdown_save: false,
        journal: Some(Arc::new(Mutex::new(opened.runtime))),
        tls: None,
        journal_boundary_entries: 1,
    };
    let world = ServerWorld::with_role(LOOPBACK_SEED, ClientRole::Admin);
    let server = thread::spawn(move || run_listen(listener, world, config, Some(1)));

    let observed = run_smoke_session(address);
    let server_result = server
        .join()
        .map_err(|_| fail("rollback smoke server thread panicked"))?;
    let report = observed?;
    let run = server_result?;

    // The server's final state must be the restored boundary, not the
    // pre-rollback world.
    require(
        run.tick == report.restored_tick,
        format!(
            "server final tick {} does not match restored tick {}",
            run.tick, report.restored_tick
        ),
    )?;
    require(
        run.checksum == report.restored_checksum,
        format!(
            "server final checksum {} does not match restored checksum {}",
            run.checksum, report.restored_checksum
        ),
    )?;
    require(
        run.sessions == 1,
        format!("expected one session, server reported {}", run.sessions),
    )?;

    Ok(report)
}

fn run_smoke_session(address: SocketAddr) -> io::Result<RollbackSmokeReport> {
    let mut stream = TcpStream::connect_timeout(&address, SESSION_IO_TIMEOUT)?;
    configure_stream(&stream)?;

    send(
        &mut stream,
        &ClientCommand::Hello {
            protocol_version: PROTOCOL_VERSION,
            content_hash: CONTENT_HASH.to_string(),
            player_name: "alice".to_string(),
        },
    )?;
    match recv_skip_chat(&mut stream)? {
        ServerMessage::Welcome { resumed, .. } => require(!resumed, "expected a fresh welcome")?,
        other => return Err(fail(format!("expected welcome, got {other:?}"))),
    }

    let (tick1, checksum1) = place_road(&mut stream, [0, 0], [4, 0])?;
    let (tick2, _) = place_road(&mut stream, [0, 2], [4, 2])?;
    let (tick3, checksum3) = place_road(&mut stream, [0, 4], [4, 4])?;
    require(
        (tick1, tick2, tick3) == (1, 2, 3),
        format!("expected road ticks (1, 2, 3), got ({tick1}, {tick2}, {tick3})"),
    )?;

    send(
        &mut stream,
        &ClientCommand::JournalRollbackPreview {
            through_seq: ROLLBACK_THROUGH_SEQ,
        },
    )?;
    let (
        boundary_tick,
        boundary_last_seq,
        preview_discarded,
        tags,
        preview_checksum,
        preview_epoch,
    ) = match recv_skip_chat(&mut stream)? {
        ServerMessage::JournalRollbackPreview {
            boundary_tick,
            boundary_last_seq,
            discarded_entries,
            discarded_tags,
            checksum,
            epoch,
            ..
        } => (
            boundary_tick,
            boundary_last_seq,
            discarded_entries,
            discarded_tags,
            checksum,
            epoch,
        ),
        other => return Err(fail(format!("expected preview, got {other:?}"))),
    };
    require(
        boundary_tick == Some(tick1),
        format!("expected preview boundary tick {tick1}, got {boundary_tick:?}"),
    )?;
    require(
        boundary_last_seq == ROLLBACK_THROUGH_SEQ,
        format!(
            "expected preview boundary sequence {ROLLBACK_THROUGH_SEQ}, got {boundary_last_seq}"
        ),
    )?;
    require(
        preview_discarded == 2,
        format!("expected 2 discarded preview entries, got {preview_discarded}"),
    )?;
    require(
        tags == vec!["place_road".to_string()],
        format!("expected one place_road preview tag, got {tags:?}"),
    )?;
    require(
        preview_checksum == checksum1,
        format!("preview checksum {preview_checksum} does not match tick-1 checksum {checksum1}"),
    )?;
    require(
        preview_epoch == 0,
        format!("expected epoch 0 before apply, got {preview_epoch}"),
    )?;

    // A preview mutates nothing. `server_status` is itself journaled, so it
    // advances the discarded count by one for the later apply.
    let (live_tick, live_checksum, _) = status(&mut stream)?;
    require(
        live_tick == tick3 && live_checksum == checksum3,
        format!("preview changed the live world: tick {live_tick} checksum {live_checksum}"),
    )?;

    send(
        &mut stream,
        &ClientCommand::JournalRollbackApply {
            through_seq: ROLLBACK_THROUGH_SEQ,
            expected_checksum: "0000000000000000".to_string(),
            confirm: false,
        },
    )?;
    match recv_skip_chat(&mut stream)? {
        ServerMessage::Reject { code, .. } => require(
            code == codes::JOURNAL_CHECKSUM_MISMATCH,
            format!("expected journal.checksum_mismatch, got {code}"),
        )?,
        other => return Err(fail(format!("expected checksum rejection, got {other:?}"))),
    }

    send(
        &mut stream,
        &ClientCommand::JournalRollbackApply {
            through_seq: ROLLBACK_THROUGH_SEQ,
            expected_checksum: preview_checksum.clone(),
            confirm: false,
        },
    )?;
    // The listener pushes a resync snapshot before the command response.
    match recv_skip_chat(&mut stream)? {
        ServerMessage::Snapshot { tick, checksum, .. } => require(
            tick == tick1 && checksum == preview_checksum,
            format!(
                "expected resync snapshot at tick {tick1}, got tick {tick} checksum {checksum}"
            ),
        )?,
        other => return Err(fail(format!("expected resync snapshot, got {other:?}"))),
    }
    let (applied_tick, applied_seq, discarded_entries, applied_checksum, epoch) =
        match recv_skip_chat(&mut stream)? {
            ServerMessage::JournalRollbackApplied {
                boundary_tick,
                boundary_last_seq,
                discarded_entries,
                checksum,
                epoch,
                ..
            } => (
                boundary_tick,
                boundary_last_seq,
                discarded_entries,
                checksum,
                epoch,
            ),
            other => return Err(fail(format!("expected applied, got {other:?}"))),
        };
    require(
        applied_tick == tick1 && applied_seq == ROLLBACK_THROUGH_SEQ,
        format!("expected applied boundary tick {tick1} sequence {ROLLBACK_THROUGH_SEQ}, got {applied_tick}/{applied_seq}"),
    )?;
    // Preview saw 2; the intervening `server_status` is journaled, so the apply
    // recomputes 3.
    require(
        discarded_entries == 3,
        format!("expected 3 discarded entries at apply, got {discarded_entries}"),
    )?;
    require(
        applied_checksum == preview_checksum,
        format!("applied checksum {applied_checksum} does not match preview {preview_checksum}"),
    )?;
    require(
        epoch == 1,
        format!("expected epoch 1 after apply, got {epoch}"),
    )?;

    let (restored_tick, restored_checksum, restored_roads) = status(&mut stream)?;
    require(
        restored_tick == tick1 && restored_checksum == preview_checksum,
        format!(
            "expected restored tick {tick1} checksum {preview_checksum}, got tick {restored_tick} checksum {restored_checksum}"
        ),
    )?;
    require(
        restored_roads == 1,
        format!("expected one road after rollback, got {restored_roads}"),
    )?;

    send(
        &mut stream,
        &ClientCommand::AuditLog {
            tag: None,
            accepted: None,
            role: None,
            limit: None,
        },
    )?;
    match recv_skip_chat(&mut stream)? {
        ServerMessage::AuditLog { entries, .. } => require(
            entries
                .iter()
                .any(|entry| entry.tag == "journal_rollback_apply"),
            "audit ring is missing journal_rollback_apply",
        )?,
        other => return Err(fail(format!("expected audit_log, got {other:?}"))),
    }

    send(&mut stream, &ClientCommand::Disconnect)?;
    match recv_skip_chat(&mut stream)? {
        ServerMessage::Goodbye => {}
        other => return Err(fail(format!("expected goodbye, got {other:?}"))),
    }

    Ok(RollbackSmokeReport {
        preview: true,
        checksum: true,
        wrong_checksum: true,
        apply: true,
        restore: true,
        audit: true,
        epoch,
        boundary_tick: applied_tick,
        boundary_last_seq: applied_seq,
        discarded_entries,
        restored_tick,
        restored_roads,
        restored_checksum,
    })
}
