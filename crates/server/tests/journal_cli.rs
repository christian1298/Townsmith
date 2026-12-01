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
use townsmith_server::journal_cli::{journal_path, open_or_create};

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
