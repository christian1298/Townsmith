//! Real-binary coverage for `--journal-dir` and `--journal-check`.
//!
//! These tests pin the operator-facing journal surface from
//! `docs/82 - Journal and Rollback.md`: stable markers, exit codes, the
//! validate-only path that never touches the stored bytes, and the startup
//! order that opens (and can reject) the journal **before** the listener
//! binds. D-040 remains Proposed; nothing here is a live write path.

use std::fs;
use std::io::{BufRead, BufReader, Read};
use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::process::{Command, ExitStatus, Output, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::mpsc;
use std::thread;
use std::time::{Duration, Instant};

use core_city::journal::JournalEntry;
use townsmith_server::journal::MAX_JOURNAL_FILE_BYTES;
use townsmith_server::journal_cli::{derive_journal_id, journal_path, open_or_create};

/// The binary under test, built by Cargo for this integration test.
const SERVER: &str = env!("CARGO_BIN_EXE_townsmith-server");

/// Process-unique fixture directory; removed on drop, including on panic.
struct TempDir {
    path: PathBuf,
}

impl TempDir {
    fn new(name: &str) -> Self {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        let unique = NEXT.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "townsmith-journal-cli-{}-{unique}-{name}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).expect("create temp journal directory");
        Self { path }
    }

    fn str(&self) -> &str {
        self.path.to_str().expect("utf-8 temp path")
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.path);
    }
}

fn server(args: &[&str]) -> Output {
    Command::new(SERVER)
        .args(args)
        .output()
        .expect("run townsmith-server")
}

fn stdout(output: &Output) -> String {
    String::from_utf8_lossy(&output.stdout).into_owned()
}

fn stderr(output: &Output) -> String {
    String::from_utf8_lossy(&output.stderr).into_owned()
}

/// Whether any stdout line starts with `marker`.
fn has_line(text: &str, marker: &str) -> bool {
    text.lines().any(|line| line.starts_with(marker))
}

/// Create `world.journal` in `dir` with a deterministic header and `entries`
/// accepted records, leaving it unclosed.
fn create_journal(dir: &Path, entries: u64) {
    let opened = open_or_create(dir, 7, "base").expect("create journal");
    let mut runtime = opened.runtime;
    for tick in 1..=entries {
        runtime
            .append(JournalEntry::new(
                tick,
                9,
                "mayor",
                "place_blueprint",
                tick.wrapping_mul(31).wrapping_add(1),
                true,
                "ok",
            ))
            .expect("append entry");
    }
    drop(runtime);
}

/// Flip the last byte so the stored checksum no longer matches.
fn corrupt_last_byte(dir: &Path) {
    let path = journal_path(dir);
    let mut bytes = fs::read(&path).expect("read journal");
    *bytes.last_mut().expect("non-empty journal") ^= 0xff;
    fs::write(&path, bytes).expect("write corrupt journal");
}

/// One `--listen` run that was ended by a single zero-byte session.
struct ListenRun {
    lines: Vec<String>,
    stderr: String,
    status: ExitStatus,
}

/// Spawn `--listen 0 --once`, wait for the startup line, connect and drop a
/// client (a clean EOF at the frame boundary counts as one session), and
/// collect the child's output and exit status.
///
/// A wall-clock deadline guards a hung child; the run itself is otherwise
/// event-driven. Nothing sleeps on a shared clock.
fn run_once_listen(args: &[&str]) -> ListenRun {
    let mut child = Command::new(SERVER)
        .args(args)
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("spawn townsmith-server");
    let child_stdout = child.stdout.take().expect("piped stdout");
    let child_stderr = child.stderr.take().expect("piped stderr");

    let (sender, receiver) = mpsc::channel::<String>();
    let stdout_reader = thread::spawn(move || {
        let mut lines = Vec::new();
        for line in BufReader::new(child_stdout).lines() {
            let Ok(line) = line else { break };
            lines.push(line.clone());
            if sender.send(line).is_err() {
                // Keep draining to EOF so the child is never blocked, but stop
                // feeding a receiver that already has what it needs.
            }
        }
        lines
    });
    let stderr_reader = thread::spawn(move || {
        let mut text = String::new();
        let _ = BufReader::new(child_stderr).read_to_string(&mut text);
        text
    });

    let deadline = Instant::now() + Duration::from_secs(20);
    let mut port = None;
    while Instant::now() < deadline {
        match receiver.recv_timeout(Duration::from_millis(50)) {
            Ok(line) => {
                if let Some(rest) = line.strip_prefix("SERVER_LISTEN status=ok address=") {
                    let address: SocketAddr = rest
                        .split_whitespace()
                        .next()
                        .expect("address token")
                        .parse()
                        .expect("listen address");
                    port = Some(address.port());
                    break;
                }
            }
            Err(mpsc::RecvTimeoutError::Timeout) => {}
            Err(mpsc::RecvTimeoutError::Disconnected) => break,
        }
    }
    let port = port.expect("SERVER_LISTEN startup line");
    drop(TcpStream::connect((Ipv4Addr::LOCALHOST, port)).expect("connect client"));

    let status = loop {
        match child.try_wait().expect("try_wait") {
            Some(status) => break status,
            None if Instant::now() < deadline => thread::sleep(Duration::from_millis(10)),
            None => {
                let _ = child.kill();
                let _ = child.wait();
                panic!("server did not exit after one session");
            }
        }
    };
    let lines = stdout_reader.join().expect("stdout reader");
    let stderr = stderr_reader.join().expect("stderr reader");
    ListenRun {
        lines,
        stderr,
        status,
    }
}

#[test]
fn missing_journal_exits_2_with_journal_missing() {
    let dir = TempDir::new("missing");
    let output = server(&["--journal-check", "--journal-dir", dir.str()]);

    assert_eq!(output.status.code(), Some(2));
    assert!(
        !stdout(&output).contains("SERVER_JOURNAL status=ok"),
        "a missing journal must not report ok: {}",
        stdout(&output)
    );
    assert!(
        stderr(&output).contains("SERVER_JOURNAL status=error code=journal.missing error="),
        "stderr: {}",
        stderr(&output)
    );
    assert!(
        !journal_path(&dir.path).exists(),
        "check must never create a journal"
    );
}

#[test]
fn check_reports_entries_and_leaves_the_stored_bytes_unchanged() {
    let dir = TempDir::new("valid");
    create_journal(&dir.path, 2);
    let stored = fs::read(journal_path(&dir.path)).expect("read journal");

    let output = server(&["--journal-check", "--journal-dir", dir.str()]);

    assert_eq!(output.status.code(), Some(0), "stderr: {}", stderr(&output));
    assert_eq!(
        stdout(&output).trim(),
        "SERVER_JOURNAL status=ok entries=2 next_seq=3"
    );
    assert_eq!(
        fs::read(journal_path(&dir.path)).expect("read journal after check"),
        stored,
        "the validate-only path must not rewrite the journal"
    );
}

#[test]
fn corrupt_journal_exits_2_with_checksum_mismatch() {
    let dir = TempDir::new("corrupt");
    create_journal(&dir.path, 1);
    corrupt_last_byte(&dir.path);
    let stored = fs::read(journal_path(&dir.path)).expect("read corrupt journal");

    let output = server(&["--journal-check", "--journal-dir", dir.str()]);

    assert_eq!(output.status.code(), Some(2));
    assert!(
        stderr(&output)
            .contains("SERVER_JOURNAL status=error code=journal.checksum_mismatch error="),
        "stderr: {}",
        stderr(&output)
    );
    assert_eq!(
        fs::read(journal_path(&dir.path)).expect("read journal after check"),
        stored,
        "a corrupt journal is reported, never repaired in place"
    );
}

#[test]
fn open_line_precedes_the_listen_line() {
    let dir = TempDir::new("open-order");
    let args = ["--listen", "0", "--journal-dir", dir.str(), "--once"];

    let (lines, _stderr) = run_until_line(&args, "SERVER_LISTEN");

    let open_index = lines
        .iter()
        .position(|line| line.starts_with("SERVER_JOURNAL status=ok action=open "))
        .unwrap_or_else(|| panic!("no journal open line in {lines:?}"));
    let listen_index = lines
        .iter()
        .position(|line| line.starts_with("SERVER_LISTEN"))
        .expect("listen line");
    assert!(
        open_index < listen_index,
        "journal open must precede the listener: {lines:?}"
    );

    let open = &lines[open_index];
    assert!(
        open.contains(&format!("path={}", journal_path(&dir.path).display())),
        "open line: {open}"
    );
    assert!(open.contains("entries=0 next_seq=1"), "open line: {open}");
    assert!(open.contains("created=1"), "open line: {open}");
    assert!(
        open.contains("recovery=journal.created"),
        "open line: {open}"
    );
    assert!(
        journal_path(&dir.path).is_file(),
        "the run created exactly one journal"
    );
}

#[test]
fn corrupt_journal_with_an_occupied_port_exits_2_without_binding() {
    let dir = TempDir::new("corrupt-port");
    create_journal(&dir.path, 1);
    corrupt_last_byte(&dir.path);
    let occupied = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("occupy a port");
    let port = occupied.local_addr().expect("occupied address").port();

    let output = server(&["--listen", &port.to_string(), "--journal-dir", dir.str()]);

    assert_eq!(output.status.code(), Some(2));
    assert!(
        !has_line(&stdout(&output), "SERVER_LISTEN"),
        "a rejected journal must not reach the listener: {}",
        stdout(&output)
    );
    assert!(
        stderr(&output)
            .contains("SERVER_JOURNAL status=error code=journal.checksum_mismatch error="),
        "stderr: {}",
        stderr(&output)
    );
    // The port is still ours: the server never tried to take it.
    drop(occupied);
}

#[test]
fn once_closes_the_journal_and_check_reports_an_empty_one() {
    let dir = TempDir::new("once-close");
    let run = run_once_listen(&["--listen", "0", "--journal-dir", dir.str(), "--once"]);

    assert_eq!(run.status.code(), Some(0), "stderr: {}", run.stderr);
    assert!(
        run.lines
            .iter()
            .any(|line| line.starts_with("SERVER_JOURNAL status=ok action=open ")),
        "missing open line: {:?}",
        run.lines
    );

    let output = server(&["--journal-check", "--journal-dir", dir.str()]);
    let checked = fs::read(journal_path(&dir.path)).expect("read closed journal");

    assert_eq!(output.status.code(), Some(0), "stderr: {}", stderr(&output));
    assert_eq!(
        stdout(&output).trim(),
        "SERVER_JOURNAL status=ok entries=0 next_seq=1"
    );
    assert!(!checked.is_empty());
}

#[test]
fn absent_journal_flag_keeps_the_startup_lines_unchanged() {
    let (lines, _stderr) = run_until_line(&["--listen", "0", "--once"], "SERVER_LISTEN");

    assert!(
        lines.iter().all(|line| !line.starts_with("SERVER_JOURNAL")),
        "no journal line without --journal-dir: {lines:?}"
    );
    assert!(
        lines
            .iter()
            .any(|line| line.starts_with("SERVER_CONTENT status=ok ids=")),
        "content line still printed: {lines:?}"
    );
    assert!(
        lines
            .iter()
            .any(|line| line.starts_with("SERVER_LOCKS retention=")),
        "lock line still printed: {lines:?}"
    );
}

#[test]
fn malformed_journal_flags_exit_2_with_argument_invalid() {
    let dir = TempDir::new("malformed");

    for args in [
        vec!["--journal-check", "--journal-dir"],
        vec!["--journal-check", "--journal-dir=/tmp/example"],
    ] {
        let output = server(&args);
        assert_eq!(output.status.code(), Some(2), "args: {args:?}");
        assert!(
            stderr(&output).contains("SERVER_JOURNAL status=error code=journal.argument_invalid"),
            "args: {args:?} stderr: {}",
            stderr(&output)
        );
    }

    // A mode without a directory is a different, stable code.
    let output = server(&["--journal-check"]);
    assert_eq!(output.status.code(), Some(2));
    assert!(
        stderr(&output).contains("SERVER_JOURNAL status=error code=journal.dir_required"),
        "stderr: {}",
        stderr(&output)
    );
    assert!(!journal_path(&dir.path).exists());
}

/// Create `world.journal` with explicit accepted/rejected entries.
fn create_mixed_journal(dir: &Path, entries: &[(u64, bool)]) {
    let opened = open_or_create(dir, 7, "base").expect("create journal");
    let mut runtime = opened.runtime;
    for (index, (tick, accepted)) in entries.iter().enumerate() {
        runtime
            .append(JournalEntry::new(
                *tick,
                u64::try_from(index + 1).unwrap(),
                "mayor",
                "place_blueprint",
                tick.wrapping_mul(31).wrapping_add(1),
                *accepted,
                if *accepted { "ok" } else { "role.forbidden" },
            ))
            .expect("append entry");
    }
    runtime.close().expect("close journal");
}

fn fnv1a(bytes: &[u8]) -> u64 {
    const OFFSET: u64 = 0xcbf2_9ce4_8422_2325;
    const PRIME: u64 = 0x0000_0100_0000_01b3;
    let mut hash = OFFSET;
    for &byte in bytes {
        hash ^= u64::from(byte);
        hash = hash.wrapping_mul(PRIME);
    }
    hash
}

/// Mutate the header runtime format field and reframe its checksum so the
/// failure is `journal.unsupported_version`, not `journal.checksum_mismatch`.
fn make_future_version(dir: &Path) {
    let path = journal_path(dir);
    let mut bytes = fs::read(&path).expect("read journal");
    let body_len = u32::from_le_bytes(bytes[0..4].try_into().unwrap()) as usize;
    let body = 12..12 + body_len;
    bytes[body.start + 1..body.start + 3].copy_from_slice(&2_u16.to_le_bytes());
    let checksum = fnv1a(&bytes[body.clone()]);
    bytes[4..12].copy_from_slice(&checksum.to_le_bytes());
    fs::write(&path, bytes).expect("write future version");
}

/// Names, bytes, and mtimes of every entry in a directory.
fn dir_snapshot(dir: &Path) -> Vec<(String, Vec<u8>, Option<std::time::SystemTime>)> {
    let mut rows: Vec<_> = fs::read_dir(dir)
        .expect("read dir")
        .map(|entry| {
            let entry = entry.expect("dir entry");
            let name = entry.file_name().to_string_lossy().into_owned();
            let path = entry.path();
            let bytes = fs::read(&path).expect("read file");
            let modified = fs::metadata(&path).expect("metadata").modified().ok();
            (name, bytes, modified)
        })
        .collect();
    rows.sort_by(|a, b| a.0.cmp(&b.0));
    rows
}

#[test]
fn summary_missing_journal_exits_2_without_creating_files() {
    let dir = TempDir::new("summary-missing");
    let output = server(&["--journal-summary", "--journal-dir", dir.str()]);

    assert_eq!(output.status.code(), Some(2));
    assert!(stdout(&output).is_empty(), "stdout: {}", stdout(&output));
    assert!(
        stderr(&output).contains("SERVER_JOURNAL_SUMMARY status=error code=journal.missing error="),
        "stderr: {}",
        stderr(&output)
    );
    assert!(!journal_path(&dir.path).exists());
    assert_eq!(fs::read_dir(&dir.path).expect("dir").count(), 0);
}

#[test]
fn summary_header_only_is_deterministic_json_and_read_only() {
    let dir = TempDir::new("summary-header");
    let opened = open_or_create(&dir.path, 0x5eed, "base:test").expect("create journal");
    drop(opened.runtime);
    let before = dir_snapshot(&dir.path);

    let human = server(&["--journal-summary", "--journal-dir", dir.str()]);
    assert_eq!(human.status.code(), Some(0), "stderr: {}", stderr(&human));
    assert!(stderr(&human).is_empty());
    let marker = stdout(&human);
    let marker = marker.trim_end();
    assert_eq!(marker.lines().count(), 1, "marker: {marker}");
    assert!(
        marker.starts_with("SERVER_JOURNAL_SUMMARY status=ok path="),
        "marker: {marker}"
    );
    assert!(marker.contains(" entries=0 "), "marker: {marker}");
    assert!(
        marker.contains(" first_seq=- last_seq=- "),
        "marker: {marker}"
    );
    assert!(
        marker.contains(" accepted=0 rejected=0 "),
        "marker: {marker}"
    );
    assert!(
        marker.contains(" floor_seq=- next_seq=1 dropped=0 "),
        "marker: {marker}"
    );
    assert!(
        marker.contains(" content_identity=base:test "),
        "marker: {marker}"
    );
    assert!(
        marker.contains(" recovery=journal.unclosed closed=0"),
        "marker: {marker}"
    );

    let repeat = server(&["--journal-summary", "--journal-dir", dir.str(), "--json"]);
    assert_eq!(repeat.status.code(), Some(0), "stderr: {}", stderr(&repeat));
    let json_a = stdout(&repeat);
    assert_eq!(json_a.trim().lines().count(), 1, "json: {json_a}");
    let json_b = stdout(&server(&[
        "--journal-summary",
        "--journal-dir",
        dir.str(),
        "--json",
    ]));
    assert_eq!(json_a, json_b, "JSON summary must be byte-identical");
    let doc: serde_json::Value = serde_json::from_str(json_a.trim()).expect("json");
    assert_eq!(doc["status"], "ok");
    assert_eq!(doc["entries"], 0);
    assert_eq!(doc["first_seq"], serde_json::Value::Null);
    assert_eq!(doc["last_seq"], serde_json::Value::Null);
    assert_eq!(doc["accepted"], 0);
    assert_eq!(doc["rejected"], 0);
    assert_eq!(doc["last_entry_kind"], serde_json::Value::Null);
    assert_eq!(doc["last_record_kind"], "header");
    assert_eq!(doc["floor_seq"], serde_json::Value::Null);
    assert_eq!(doc["retention_days"], serde_json::Value::Null);
    assert_eq!(doc["next_seq"], 1);
    assert_eq!(doc["dropped"], 0);
    assert_eq!(doc["closed"], false);
    assert_eq!(doc["recovery"], "journal.unclosed");
    assert_eq!(doc["max_entries"], 100_000);
    assert_eq!(doc["payload_mode"], "hash");
    assert_eq!(doc["content_identity"], "base:test");
    assert_eq!(doc["schema_version"], 1);
    let checksum = doc["checksum"].as_str().expect("checksum string");
    assert_eq!(checksum.len(), 16);
    // Stable key order: status first, path second, and no stdout extra text.
    assert!(json_a.starts_with(r#"{"status":"ok","path":"#), "{json_a}");
    assert_eq!(dir_snapshot(&dir.path), before, "summary modified a file");
}

#[test]
fn summary_reports_mixed_entries_and_leaves_check_unchanged() {
    let dir = TempDir::new("summary-mixed");
    create_mixed_journal(&dir.path, &[(1, true), (2, false), (3, true)]);
    let before = dir_snapshot(&dir.path);

    let human = server(&["--journal-summary", "--journal-dir", dir.str()]);
    assert_eq!(human.status.code(), Some(0), "stderr: {}", stderr(&human));
    let marker = stdout(&human);
    assert!(marker.contains(" journal_id="), "marker: {marker}");
    assert!(
        marker.contains(" epoch=1 world_seed=7 schema_version=1 "),
        "marker: {marker}"
    );
    assert!(
        marker.contains(" entries=3 first_seq=1 last_seq=3 "),
        "marker: {marker}"
    );
    assert!(
        marker.contains(" accepted=2 rejected=1 "),
        "marker: {marker}"
    );
    assert!(
        marker.contains(" last_entry_seq=3 last_entry_tick=3 last_entry_kind=accepted "),
        "marker: {marker}"
    );
    assert!(
        marker.contains(" last_record_kind=close floor_seq=- next_seq=4 dropped=0 "),
        "marker: {marker}"
    );
    assert!(
        marker.contains(" recovery=journal.clean closed=1"),
        "marker: {marker}"
    );

    let json = server(&["--journal-summary", "--journal-dir", dir.str(), "--json"]);
    assert_eq!(json.status.code(), Some(0), "stderr: {}", stderr(&json));
    let doc: serde_json::Value = serde_json::from_str(stdout(&json).trim()).expect("summary json");
    assert_eq!(doc["entries"], 3);
    assert_eq!(doc["first_seq"], 1);
    assert_eq!(doc["last_seq"], 3);
    assert_eq!(doc["accepted"], 2);
    assert_eq!(doc["rejected"], 1);
    assert_eq!(doc["last_entry_seq"], 3);
    assert_eq!(doc["last_entry_tick"], 3);
    assert_eq!(doc["last_entry_kind"], "accepted");
    assert_eq!(doc["last_record_kind"], "close");
    assert_eq!(doc["recovery"], "journal.clean");
    assert_eq!(doc["closed"], true);
    assert_eq!(doc["journal_id"], derive_journal_id(7, "base"));
    assert_eq!(dir_snapshot(&dir.path), before, "summary modified a file");

    // Existing --journal-check output and read-only behavior are unchanged.
    let check = server(&["--journal-check", "--journal-dir", dir.str()]);
    assert_eq!(check.status.code(), Some(0), "stderr: {}", stderr(&check));
    assert_eq!(
        stdout(&check).trim(),
        "SERVER_JOURNAL status=ok entries=3 next_seq=4"
    );
    assert_eq!(dir_snapshot(&dir.path), before, "check modified a file");
}

#[test]
fn summary_reports_retention_floor_and_entries_dropped() {
    let dir = TempDir::new("summary-retention");
    let opened = open_or_create(&dir.path, 7, "base").expect("create journal");
    let mut runtime = opened.runtime;
    for (tick, accepted) in [(10, true), (20, true), (30, true), (300, false)] {
        runtime
            .append(JournalEntry::new(
                tick,
                tick,
                "mayor",
                "place_blueprint",
                tick.wrapping_mul(31).wrapping_add(1),
                accepted,
                if accepted { "ok" } else { "role.forbidden" },
            ))
            .expect("append entry");
    }
    let maintenance = runtime
        .maintain_snapshot(4, 300, 0, 1, "base".to_string())
        .expect("maintain snapshot");
    assert!(maintenance.compaction.compacted);
    drop(runtime);
    let before = dir_snapshot(&dir.path);

    let output = server(&["--journal-summary", "--journal-dir", dir.str(), "--json"]);
    assert_eq!(output.status.code(), Some(0), "stderr: {}", stderr(&output));
    let doc: serde_json::Value =
        serde_json::from_str(stdout(&output).trim()).expect("summary json");
    assert_eq!(doc["entries"], 1);
    assert_eq!(doc["first_seq"], 4);
    assert_eq!(doc["last_seq"], 4);
    assert_eq!(doc["accepted"], 0);
    assert_eq!(doc["rejected"], 1);
    assert_eq!(doc["last_entry_tick"], 300);
    assert_eq!(doc["last_entry_kind"], "rejected");
    assert_eq!(doc["last_record_kind"], "snapshot");
    assert_eq!(doc["floor_seq"], 3);
    assert_eq!(doc["next_seq"], 5);
    assert_eq!(doc["dropped"], 3);
    assert_eq!(
        dir_snapshot(&dir.path),
        before,
        "summary modified journal/sidecar"
    );

    let human = server(&["--journal-summary", "--journal-dir", dir.str()]);
    assert_eq!(human.status.code(), Some(0));
    let marker = stdout(&human);
    assert!(
        marker.contains(" entries=1 first_seq=4 last_seq=4 "),
        "marker: {marker}"
    );
    assert!(
        marker.contains(" floor_seq=3 next_seq=5 dropped=3 "),
        "marker: {marker}"
    );
    assert!(
        marker.contains(" last_record_kind=snapshot "),
        "marker: {marker}"
    );
}

#[test]
fn summary_fails_closed_on_corrupt_truncated_future_oversized_and_malformed() {
    // Corrupt tail with and without a snapshot sidecar fails with checksum.
    let corrupt = TempDir::new("summary-corrupt");
    create_mixed_journal(&corrupt.path, &[(1, true)]);
    corrupt_last_byte(&corrupt.path);
    let corrupt_bytes = fs::read(journal_path(&corrupt.path)).expect("read corrupt");
    let output = server(&["--journal-summary", "--journal-dir", corrupt.str()]);
    assert_eq!(output.status.code(), Some(2), "stdout: {}", stdout(&output));
    assert!(stdout(&output).is_empty());
    assert!(
        stderr(&output)
            .contains("SERVER_JOURNAL_SUMMARY status=error code=journal.checksum_mismatch"),
        "stderr: {}",
        stderr(&output)
    );
    assert_eq!(
        fs::read(journal_path(&corrupt.path)).expect("read after"),
        corrupt_bytes
    );

    // Truncated tail fails closed; --journal-check still reports the prefix.
    let truncated = TempDir::new("summary-truncated");
    create_mixed_journal(&truncated.path, &[(1, true), (2, true)]);
    let path = journal_path(&truncated.path);
    let bytes = fs::read(&path).expect("read");
    let cut = bytes.len() - 3;
    fs::write(&path, &bytes[..cut]).expect("truncate");
    let truncated_bytes = fs::read(&path).expect("read truncated");
    let output = server(&[
        "--journal-summary",
        "--journal-dir",
        truncated.str(),
        "--json",
    ]);
    assert_eq!(output.status.code(), Some(2));
    assert!(
        stdout(&output).is_empty(),
        "--json error keeps stdout empty"
    );
    assert!(
        stderr(&output).contains("SERVER_JOURNAL_SUMMARY status=error code=journal.truncated"),
        "stderr: {}",
        stderr(&output)
    );
    assert_eq!(fs::read(&path).expect("read after"), truncated_bytes);
    let check = server(&["--journal-check", "--journal-dir", truncated.str()]);
    assert_eq!(check.status.code(), Some(0), "stderr: {}", stderr(&check));
    assert!(
        stdout(&check).starts_with("SERVER_JOURNAL status=ok entries="),
        "check: {}",
        stdout(&check)
    );
    assert_eq!(fs::read(&path).expect("read after check"), truncated_bytes);

    // Future runtime format version with valid frame checksum.
    let future = TempDir::new("summary-future");
    let opened = open_or_create(&future.path, 7, "base").expect("create");
    drop(opened.runtime);
    make_future_version(&future.path);
    let output = server(&["--journal-summary", "--journal-dir", future.str()]);
    assert_eq!(output.status.code(), Some(2));
    assert!(stdout(&output).is_empty());
    assert!(
        stderr(&output)
            .contains("SERVER_JOURNAL_SUMMARY status=error code=journal.unsupported_version"),
        "stderr: {}",
        stderr(&output)
    );

    // Oversized file is rejected from metadata without reading or changing it.
    let oversized = TempDir::new("summary-oversized");
    let path = journal_path(&oversized.path);
    let file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&path)
        .expect("create oversized");
    file.set_len(MAX_JOURNAL_FILE_BYTES + 1)
        .expect("set length");
    drop(file);
    let before_len = fs::metadata(&path).expect("metadata").len();
    let output = server(&["--journal-summary", "--journal-dir", oversized.str()]);
    assert_eq!(output.status.code(), Some(2));
    assert!(
        stderr(&output).contains("SERVER_JOURNAL_SUMMARY status=error code=journal.file_too_large"),
        "stderr: {}",
        stderr(&output)
    );
    assert_eq!(
        fs::metadata(&path).expect("metadata after").len(),
        before_len
    );

    // Empty and malformed files fail closed with stable codes.
    let empty = TempDir::new("summary-empty");
    fs::write(journal_path(&empty.path), []).expect("empty");
    let output = server(&["--journal-summary", "--journal-dir", empty.str()]);
    assert_eq!(output.status.code(), Some(2));
    assert!(
        stderr(&output)
            .contains("SERVER_JOURNAL_SUMMARY status=error code=journal.header_incomplete"),
        "stderr: {}",
        stderr(&output)
    );

    let malformed = TempDir::new("summary-malformed");
    fs::write(journal_path(&malformed.path), b"garbage header bytes").expect("malformed");
    let output = server(&["--journal-summary", "--journal-dir", malformed.str()]);
    assert_eq!(output.status.code(), Some(2));
    assert!(
        stderr(&output).contains("SERVER_JOURNAL_SUMMARY status=error code=journal.header_invalid"),
        "stderr: {}",
        stderr(&output)
    );
}

#[test]
fn summary_usage_errors_exit_2_and_never_create_a_journal() {
    let dir = TempDir::new("summary-usage");

    for (args, code) in [
        (vec!["--journal-summary"], "journal.dir_required"),
        (
            vec!["--journal-summary", "--journal-dir"],
            "journal.argument_invalid",
        ),
        (
            vec!["--journal-summary", "--journal-dir=/tmp/example"],
            "journal.argument_invalid",
        ),
    ] {
        let output = server(&args);
        assert_eq!(output.status.code(), Some(2), "args: {args:?}");
        assert!(stdout(&output).is_empty(), "args: {args:?}");
        assert!(
            stderr(&output).contains(&format!(
                "SERVER_JOURNAL_SUMMARY status=error code={code} error="
            )),
            "args: {args:?} stderr: {}",
            stderr(&output)
        );
    }
    assert_eq!(fs::read_dir(&dir.path).expect("dir").count(), 0);
}

/// Read stdout lines until `marker` appears, the child exits, or the deadline
/// passes. The child is always killed and reaped.
fn run_until_line(args: &[&str], marker: &str) -> (Vec<String>, String) {
    let mut child = Command::new(SERVER)
        .args(args)
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("spawn townsmith-server");
    let child_stdout = child.stdout.take().expect("piped stdout");
    let child_stderr = child.stderr.take().expect("piped stderr");

    let (sender, receiver) = mpsc::channel();
    let stdout_reader = thread::spawn(move || {
        for line in BufReader::new(child_stdout).lines() {
            let Ok(line) = line else { break };
            if sender.send(line).is_err() {
                break;
            }
        }
    });
    let stderr_reader = thread::spawn(move || {
        let mut text = String::new();
        let _ = BufReader::new(child_stderr).read_to_string(&mut text);
        text
    });

    let deadline = Instant::now() + Duration::from_secs(20);
    let mut lines = Vec::new();
    while Instant::now() < deadline {
        match receiver.recv_timeout(Duration::from_millis(50)) {
            Ok(line) => {
                lines.push(line);
                if lines.last().is_some_and(|line| line.starts_with(marker)) {
                    break;
                }
            }
            Err(mpsc::RecvTimeoutError::Timeout) => {}
            Err(mpsc::RecvTimeoutError::Disconnected) => break,
        }
    }

    let _ = child.kill();
    let _ = child.wait();
    let _ = stdout_reader.join();
    let stderr = stderr_reader.join().unwrap_or_default();
    (lines, stderr)
}

#[test]
fn check_json_success_is_deterministic_read_only_and_text_is_unchanged() {
    let dir = TempDir::new("check-json-ok");
    create_journal(&dir.path, 2);
    let path = journal_path(&dir.path);
    let stored = fs::read(&path).expect("read journal");
    let before = dir_snapshot(&dir.path);

    let output = server(&["--journal-check", "--journal-dir", dir.str(), "--json"]);
    assert_eq!(output.status.code(), Some(0), "stderr: {}", stderr(&output));
    assert!(stderr(&output).is_empty(), "stderr: {}", stderr(&output));
    let text = stdout(&output);
    assert_eq!(text.lines().count(), 1, "one JSON line: {text}");
    assert!(text.starts_with(r#"{"status":"ok","path":"#), "{text}");
    let doc: serde_json::Value = serde_json::from_str(text.trim()).expect("check json");
    assert_eq!(
        doc,
        serde_json::json!({
            "status": "ok",
            "path": path.to_str().expect("utf-8 journal path"),
            "entries": 2,
            "next_seq": 3,
            "bytes": stored.len(),
            "recovery": "journal.unclosed",
        })
    );

    // Flag order is free, and repeated runs are byte-identical.
    let repeat = server(&["--json", "--journal-check", "--journal-dir", dir.str()]);
    assert_eq!(repeat.status.code(), Some(0), "stderr: {}", stderr(&repeat));
    assert_eq!(stdout(&repeat), text, "JSON output must be byte-identical");
    assert_eq!(
        dir_snapshot(&dir.path),
        before,
        "check --json modified files"
    );
    assert_eq!(fs::read(&path).expect("read after check"), stored);

    // Without --json the historical marker is byte-for-byte unchanged.
    let text_mode = server(&["--journal-check", "--journal-dir", dir.str()]);
    assert_eq!(
        text_mode.status.code(),
        Some(0),
        "stderr: {}",
        stderr(&text_mode)
    );
    assert_eq!(
        stdout(&text_mode),
        "SERVER_JOURNAL status=ok entries=2 next_seq=3\n"
    );
    assert!(stderr(&text_mode).is_empty());
    assert_eq!(dir_snapshot(&dir.path), before, "text check modified files");
}

#[test]
fn check_json_missing_and_corrupt_errors_are_structured_read_only_and_bounded() {
    // Missing journal: structured JSON error on stdout, historical marker on
    // stderr, exit 2, and no file or directory entry created.
    let missing = TempDir::new("check-json-missing");
    let before = dir_snapshot(&missing.path);
    let output = server(&["--journal-check", "--journal-dir", missing.str(), "--json"]);
    assert_eq!(output.status.code(), Some(2));
    assert!(
        stderr(&output).contains("SERVER_JOURNAL status=error code=journal.missing error="),
        "stderr: {}",
        stderr(&output)
    );
    let text = stdout(&output);
    assert_eq!(text.lines().count(), 1, "one JSON line: {text}");
    let doc: serde_json::Value = serde_json::from_str(text.trim()).expect("missing json");
    assert_eq!(
        doc,
        serde_json::json!({
            "status": "error",
            "code": "journal.missing",
            "error": format!(
                "journal.missing: {}",
                journal_path(&missing.path).display()
            ),
        })
    );
    assert_eq!(dir_snapshot(&missing.path), before);
    assert!(!journal_path(&missing.path).exists());

    // Corrupt journal: structured checksum error, bytes untouched.
    let corrupt = TempDir::new("check-json-corrupt");
    create_journal(&corrupt.path, 1);
    corrupt_last_byte(&corrupt.path);
    let before = dir_snapshot(&corrupt.path);
    let stored = fs::read(journal_path(&corrupt.path)).expect("read corrupt");
    let output = server(&["--journal-check", "--journal-dir", corrupt.str(), "--json"]);
    assert_eq!(output.status.code(), Some(2));
    assert!(
        stderr(&output)
            .contains("SERVER_JOURNAL status=error code=journal.checksum_mismatch error="),
        "stderr: {}",
        stderr(&output)
    );
    let text = stdout(&output);
    assert_eq!(text.lines().count(), 1, "one JSON line: {text}");
    let doc: serde_json::Value = serde_json::from_str(text.trim()).expect("corrupt json");
    assert_eq!(doc["status"], "error");
    assert_eq!(doc["code"], "journal.checksum_mismatch");
    assert!(doc["error"]
        .as_str()
        .is_some_and(|error| error.starts_with("journal.checksum_mismatch: ")));
    assert_eq!(dir_snapshot(&corrupt.path), before);
    assert_eq!(
        fs::read(journal_path(&corrupt.path)).expect("read after"),
        stored
    );

    // Long failure detail is bounded to 512 characters in JSON only.
    let base = TempDir::new("check-json-long");
    let long_segment = "x".repeat(120);
    let long_dir = format!(
        "{}/{}/{}/{}/{}/{}",
        base.str(),
        long_segment,
        long_segment,
        long_segment,
        long_segment,
        long_segment
    );
    let output = server(&["--journal-check", "--journal-dir", &long_dir, "--json"]);
    assert_eq!(output.status.code(), Some(2));
    assert!(
        stderr(&output)
            .matches("SERVER_JOURNAL status=error code=journal.missing error=")
            .count()
            == 1,
        "stderr: {}",
        stderr(&output)
    );
    let text = stdout(&output);
    assert_eq!(text.lines().count(), 1, "one JSON line");
    let doc: serde_json::Value = serde_json::from_str(text.trim()).expect("bounded json");
    assert_eq!(doc["status"], "error");
    assert_eq!(doc["code"], "journal.missing");
    let error = doc["error"].as_str().expect("error string");
    assert!(error.chars().count() <= 512, "{}", error.chars().count());
    assert_eq!(error.chars().count(), 512);
    assert!(error.ends_with("..."), "{error}");
    assert!(!Path::new(&long_dir).exists());
}

#[test]
fn check_json_strict_flags_reject_equals_duplicates_unknown_and_positionals() {
    let dir = TempDir::new("check-json-flags");
    create_journal(&dir.path, 1);
    let before = dir_snapshot(&dir.path);
    let other = TempDir::new("check-json-flags-other");

    // Without an exact --json, strict failures keep stdout empty and only the
    // historical stderr marker.
    for args in [
        vec!["--journal-check", "--journal-dir", dir.str(), "--json=1"],
        vec!["--journal-check", "--journal-dir", dir.str(), "--bogus"],
        vec![
            "--journal-check",
            "--journal-dir",
            dir.str(),
            "--listen",
            "0",
        ],
        vec!["--journal-check", "--journal-dir", dir.str(), "extra"],
        vec![
            "--journal-check",
            "--journal-dir",
            dir.str(),
            "--journal-dir",
            other.str(),
        ],
        vec![
            "--journal-check",
            "--journal-check",
            "--journal-dir",
            dir.str(),
        ],
        vec!["--journal-check=1", "--journal-dir", dir.str()],
        vec!["--journal-check", "--journal-dir=/tmp/example"],
    ] {
        let output = server(&args);
        assert_eq!(output.status.code(), Some(2), "args: {args:?}");
        assert!(
            stdout(&output).is_empty(),
            "args: {args:?} stdout: {}",
            stdout(&output)
        );
        assert!(
            stderr(&output)
                .contains("SERVER_JOURNAL status=error code=journal.argument_invalid error="),
            "args: {args:?} stderr: {}",
            stderr(&output)
        );
    }

    // With an exact --json, strict failures also emit one structured error
    // object on stdout; duplicate --json, dangling values, unknown flags, and
    // positionals are rejected without inspecting or touching the journal.
    for (args, code) in [
        (
            vec![
                "--journal-check",
                "--journal-dir",
                dir.str(),
                "--json",
                "--json",
            ],
            "journal.argument_invalid",
        ),
        (
            vec!["--journal-check", "--journal-dir", "--json"],
            "journal.argument_invalid",
        ),
        (vec!["--journal-check", "--json"], "journal.dir_required"),
        (
            vec![
                "--journal-check",
                "--json",
                "--journal-dir",
                dir.str(),
                "extra",
            ],
            "journal.argument_invalid",
        ),
        (
            vec![
                "--journal-check",
                "--json",
                "--journal-dir",
                dir.str(),
                "--unknown",
            ],
            "journal.argument_invalid",
        ),
    ] {
        let output = server(&args);
        assert_eq!(output.status.code(), Some(2), "args: {args:?}");
        let text = stdout(&output);
        assert_eq!(text.lines().count(), 1, "args: {args:?} stdout: {text}");
        let doc: serde_json::Value = serde_json::from_str(text.trim()).expect("error json");
        assert_eq!(doc["status"], "error", "args: {args:?}");
        assert_eq!(doc["code"], code, "args: {args:?}");
        let error = doc["error"].as_str().expect("error text");
        assert!(!error.is_empty(), "args: {args:?}");
        assert!(error.chars().count() <= 512, "args: {args:?}: {error}");
        assert!(
            stderr(&output).contains(&format!("SERVER_JOURNAL status=error code={code} error=")),
            "args: {args:?} stderr: {}",
            stderr(&output)
        );
    }
    assert_eq!(
        dir_snapshot(&dir.path),
        before,
        "strict flags touched files"
    );
    assert_eq!(fs::read_dir(&other.path).expect("dir").count(), 0);
}
