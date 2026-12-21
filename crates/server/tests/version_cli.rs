//! Real-binary coverage for `townsmith-server --version [--json]`.
//!
//! Pins the historical text marker, the stable-key JSON object, environment
//! overrides, strict argument errors (exit 2 with no stdout), and the
//! read-only/no-listener behavior of version mode.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};
use std::sync::atomic::{AtomicU64, Ordering};

const SERVER: &str = env!("CARGO_BIN_EXE_townsmith-server");

const OVERRIDE_KEYS: [&str; 3] = ["TOWNSMITH_VERSION", "TOWNSMITH_COMMIT", "TOWNSMITH_DIRTY"];

/// Process-unique fixture directory; removed on drop, including on panic.
struct TempDir {
    path: PathBuf,
}

impl TempDir {
    fn new(name: &str) -> Self {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        let unique = NEXT.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "townsmith-version-cli-{}-{unique}-{name}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).expect("create temp version directory");
        Self { path }
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.path);
    }
}

fn run_in(cwd: Option<&Path>, envs: &[(&str, &str)], args: &[&str]) -> Output {
    let mut command = Command::new(SERVER);
    command.args(args);
    for key in OVERRIDE_KEYS {
        command.env_remove(key);
    }
    for (key, value) in envs {
        command.env(key, value);
    }
    if let Some(cwd) = cwd {
        command.current_dir(cwd);
    }
    command.output().expect("run townsmith-server")
}

fn run(args: &[&str]) -> Output {
    run_in(None, &[], args)
}

fn stdout(output: &Output) -> String {
    String::from_utf8_lossy(&output.stdout).into_owned()
}

fn stderr(output: &Output) -> String {
    String::from_utf8_lossy(&output.stderr).into_owned()
}

#[test]
fn text_marker_is_unchanged_and_honors_environment_overrides() {
    let output = run(&["--version"]);
    assert_eq!(output.status.code(), Some(0), "stderr: {}", stderr(&output));
    assert!(stderr(&output).is_empty());
    let text = stdout(&output);
    assert_eq!(text.lines().count(), 1, "single marker line: {text:?}");
    let line = text.trim_end();
    let fields: Vec<&str> = line.split(' ').collect();
    assert_eq!(fields.len(), 5, "marker fields: {line}");
    assert_eq!(fields[0], "SERVER_VERSION");
    assert_eq!(fields[1], format!("version={}", env!("CARGO_PKG_VERSION")));
    assert!(
        fields[2].starts_with("commit=") && fields[2].len() > "commit=".len(),
        "commit field: {line}"
    );
    assert!(
        fields[3] == "dirty=0" || fields[3] == "dirty=1",
        "dirty field: {line}"
    );
    assert_eq!(fields[4], "status=ok");

    let dirty = run_in(
        None,
        &[
            ("TOWNSMITH_VERSION", "9.9.9"),
            ("TOWNSMITH_COMMIT", "abc1234"),
            ("TOWNSMITH_DIRTY", "1"),
        ],
        &["--version"],
    );
    assert_eq!(dirty.status.code(), Some(0), "stderr: {}", stderr(&dirty));
    assert!(stderr(&dirty).is_empty());
    assert_eq!(
        stdout(&dirty),
        "SERVER_VERSION version=9.9.9 commit=abc1234 dirty=1 status=ok\n"
    );

    let clean = run_in(
        None,
        &[
            ("TOWNSMITH_VERSION", "9.9.9"),
            ("TOWNSMITH_COMMIT", "abc1234"),
            ("TOWNSMITH_DIRTY", "0"),
        ],
        &["--version"],
    );
    assert_eq!(clean.status.code(), Some(0), "stderr: {}", stderr(&clean));
    assert!(stderr(&clean).is_empty());
    assert_eq!(
        stdout(&clean),
        "SERVER_VERSION version=9.9.9 commit=abc1234 dirty=0 status=ok\n"
    );
}

#[test]
fn json_output_is_deterministic_stable_key_order_and_boolean() {
    let first = run(&["--version", "--json"]);
    let second = run(&["--version", "--json"]);
    let reversed = run(&["--json", "--version"]);

    for output in [&first, &second, &reversed] {
        assert_eq!(output.status.code(), Some(0), "stderr: {}", stderr(output));
        assert!(stderr(output).is_empty(), "stderr: {}", stderr(output));
    }
    let raw = stdout(&first);
    assert_eq!(raw, stdout(&second), "repeat output must be byte-identical");
    assert_eq!(raw, stdout(&reversed), "--json order must not matter");
    assert_eq!(raw.lines().count(), 1, "single JSON line: {raw:?}");
    assert!(raw.ends_with('\n'), "line terminator: {raw:?}");

    let line = raw.trim_end();
    let prefix = format!(
        "{{\"status\":\"ok\",\"version\":\"{}\",\"commit\":\"",
        env!("CARGO_PKG_VERSION")
    );
    assert!(line.starts_with(&prefix), "JSON prefix/order: {line}");
    let (_, after_commit) = line.split_once(&prefix).expect("prefix split");
    let (commit, after_separator) = after_commit
        .split_once("\",\"dirty\":")
        .expect("commit/dirty separator");
    assert!(!commit.is_empty(), "commit must be present: {line}");
    assert!(
        after_separator == "true}" || after_separator == "false}",
        "dirty must be a JSON boolean and the final key: {line}"
    );

    let doc: serde_json::Value = serde_json::from_str(line).expect("valid JSON");
    let object = doc.as_object().expect("JSON object");
    assert_eq!(object.len(), 4, "stable keys only: {line}");
    assert_eq!(doc["status"], "ok");
    assert_eq!(doc["version"], env!("CARGO_PKG_VERSION"));
    assert_eq!(doc["commit"], commit);
    assert!(doc["dirty"].is_boolean(), "dirty boolean: {line}");

    let dirty = run_in(
        None,
        &[
            ("TOWNSMITH_VERSION", "9.9.9"),
            ("TOWNSMITH_COMMIT", "abc1234"),
            ("TOWNSMITH_DIRTY", "1"),
        ],
        &["--version", "--json"],
    );
    assert_eq!(dirty.status.code(), Some(0), "stderr: {}", stderr(&dirty));
    assert!(stderr(&dirty).is_empty());
    assert_eq!(
        stdout(&dirty),
        "{\"status\":\"ok\",\"version\":\"9.9.9\",\"commit\":\"abc1234\",\"dirty\":true}\n"
    );

    let clean = run_in(
        None,
        &[
            ("TOWNSMITH_VERSION", "9.9.9"),
            ("TOWNSMITH_COMMIT", "abc1234"),
            ("TOWNSMITH_DIRTY", "0"),
        ],
        &["--json", "--version"],
    );
    assert_eq!(clean.status.code(), Some(0), "stderr: {}", stderr(&clean));
    assert!(stderr(&clean).is_empty());
    assert_eq!(
        stdout(&clean),
        "{\"status\":\"ok\",\"version\":\"9.9.9\",\"commit\":\"abc1234\",\"dirty\":false}\n"
    );
}

#[test]
fn strict_argument_errors_exit_2_with_bounded_marker_and_no_stdout() {
    let cases: [(&[&str], &str); 11] = [
        (&["--version", "--version"], "may be given only once"),
        (
            &["--json", "--version", "--json"],
            "--json may be given only once",
        ),
        (&["--version=1"], "--version is a presence flag"),
        (
            &["--version", "--version=1"],
            "--version is a presence flag",
        ),
        (&["--version", "--json=true"], "--json is a presence flag"),
        (
            &["--version", "--unknown"],
            "unexpected argument `--unknown`",
        ),
        (
            &["--version", "--listen", "0"],
            "unexpected argument `--listen`",
        ),
        (&["--version", "--save"], "unexpected argument `--save`"),
        (
            &["--version", "extra"],
            "unexpected positional argument `extra`",
        ),
        (
            &["--version", "--json", "extra"],
            "unexpected positional argument `extra`",
        ),
        (
            &["--version", "--json", "--status"],
            "unexpected argument `--status`",
        ),
    ];

    for (args, detail) in cases {
        let output = run(args);
        assert_eq!(output.status.code(), Some(2), "args: {args:?}");
        assert!(
            stdout(&output).is_empty(),
            "args: {args:?} stdout: {}",
            stdout(&output)
        );
        let err = stderr(&output);
        assert_eq!(
            err.matches('\n').count(),
            1,
            "args: {args:?} stderr: {err:?}"
        );
        let line = err.trim_end();
        assert!(
            line.starts_with("SERVER_VERSION status=error code=version.argument_invalid error="),
            "args: {args:?} stderr: {line}"
        );
        assert!(line.contains(detail), "args: {args:?} stderr: {line}");
        assert!(!line.contains("SERVER_LISTEN"), "args: {args:?}: {line}");
    }

    // Oversized positionals are deterministically capped rather than echoed.
    let huge = "x".repeat(2048);
    let output = run(&["--version", &huge]);
    assert_eq!(output.status.code(), Some(2));
    assert!(stdout(&output).is_empty());
    let err = stderr(&output);
    assert_eq!(err.matches('\n').count(), 1, "single bounded line: {err:?}");
    let line = err.trim_end();
    let prefix = "SERVER_VERSION status=error code=version.argument_invalid error=";
    assert!(line.starts_with(prefix), "{line}");
    let detail = &line[prefix.len()..];
    assert_eq!(detail.chars().count(), 512, "detail length: {detail:?}");
    assert!(detail.ends_with("..."), "truncation marker: {detail:?}");

    let repeat = run(&["--version", &huge]);
    assert_eq!(stderr(&repeat), err, "bounded error must be deterministic");
}

#[test]
fn version_mode_never_creates_files_or_binds_a_listener() {
    let dir = TempDir::new("side-effects");
    let save_path = dir.path.join("world.json");
    let save = save_path.to_str().expect("utf-8 temp path");
    let overrides = [
        ("TOWNSMITH_VERSION", "9.9.9"),
        ("TOWNSMITH_COMMIT", "abc1234"),
        ("TOWNSMITH_DIRTY", "0"),
    ];

    let json = run_in(Some(&dir.path), &overrides, &["--version", "--json"]);
    assert_eq!(json.status.code(), Some(0), "stderr: {}", stderr(&json));
    assert_eq!(
        stdout(&json),
        "{\"status\":\"ok\",\"version\":\"9.9.9\",\"commit\":\"abc1234\",\"dirty\":false}\n"
    );
    assert_eq!(fs::read_dir(&dir.path).expect("dir").count(), 0);

    for args in [
        vec!["--version", "--save", save],
        vec!["--version", "--listen", "0"],
        vec!["--version", "--status-file", save],
        vec!["--version", "--journal-dir", save],
    ] {
        let output = run_in(Some(&dir.path), &overrides, &args);
        assert_eq!(output.status.code(), Some(2), "args: {args:?}");
        assert!(stdout(&output).is_empty(), "args: {args:?}");
        let err = stderr(&output);
        assert!(
            err.starts_with("SERVER_VERSION status=error code=version.argument_invalid error="),
            "args: {args:?} stderr: {err}"
        );
        assert!(!err.contains("SERVER_LISTEN"), "args: {args:?}: {err}");
        assert!(!save_path.exists(), "args: {args:?} wrote a sidecar");
        assert_eq!(fs::read_dir(&dir.path).expect("dir").count(), 0);
    }
}

#[test]
fn help_precedence_and_other_modes_json_flags_are_unchanged() {
    let help = run(&["--help"]);
    assert_eq!(help.status.code(), Some(0), "stderr: {}", stderr(&help));
    assert!(stderr(&help).is_empty());
    let usage = stdout(&help);
    assert!(
        usage.contains("townsmith-server --version [--json]"),
        "{usage}"
    );
    assert!(usage.contains("Build identity:"), "{usage}");
    assert!(usage.contains("code=version.argument_invalid"), "{usage}");

    let help_with_version = run(&["--help", "--version", "--json"]);
    assert_eq!(
        help_with_version.status.code(),
        Some(0),
        "stderr: {}",
        stderr(&help_with_version)
    );
    assert!(stderr(&help_with_version).is_empty());
    assert_eq!(
        stdout(&help_with_version),
        usage,
        "--help must retain precedence"
    );

    // `--json` remains available to other operator modes.
    let dir = TempDir::new("status-json");
    let missing = dir.path.join("absent.status.json");
    let status = run(&[
        "--status",
        "--json",
        "--status-file",
        missing.to_str().expect("utf-8 temp path"),
    ]);
    assert_eq!(status.status.code(), Some(1), "stderr: {}", stderr(&status));
    assert!(stderr(&status).is_empty());
    let report: serde_json::Value =
        serde_json::from_str(stdout(&status).trim()).expect("status JSON");
    assert_eq!(report["status"], "partial");
    assert_eq!(fs::read_dir(&dir.path).expect("dir").count(), 0);
}
