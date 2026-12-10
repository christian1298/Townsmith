//! Integration tests for the offline ban operator modes.
//!
//! Every test drives the real `townsmith-server` binary so flag parsing, marker
//! format, exit codes, and the on-disk ban file stay pinned to the operator
//! surface. None of these modes needs `--accounts` or binds a listener.

use std::path::{Path, PathBuf};
use std::process::{Command, Output};
use std::sync::atomic::{AtomicU64, Ordering};

struct TempDir {
    path: PathBuf,
}

impl TempDir {
    fn new(name: &str) -> Self {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        let unique = NEXT.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "townsmith-ban-cli-{}-{unique}-{name}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&path);
        std::fs::create_dir_all(&path).expect("create temp directory");
        Self { path }
    }

    fn join(&self, name: &str) -> PathBuf {
        self.path.join(name)
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.path);
    }
}

fn run(args: &[&str]) -> Output {
    Command::new(env!("CARGO_BIN_EXE_townsmith-server"))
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

fn create_private(path: &Path, bytes: &[u8]) {
    std::fs::write(path, bytes).expect("write fixture");
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600));
    }
}

#[test]
fn add_list_remove_round_trip_is_idempotent() {
    let dir = TempDir::new("roundtrip");
    let path = dir.join("bans.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    let file_line = format!("file={path_arg}");

    // A missing file is an empty list, not an error: listing never creates it.
    let listed = run(&["--ban-list", path_arg]);
    assert!(listed.status.success(), "{}", stderr(&listed));
    assert_eq!(
        stdout(&listed).trim_end(),
        "SERVER_BANS status=ok bans=0 file=missing"
    );
    assert!(!path.exists(), "listing a missing file must not create it");

    // Add one ban through the existing operator mode.
    let added = run(&[
        "--ban-add",
        "local:aaaa1111",
        "--bans",
        path_arg,
        "--ban-reason",
        "griefing \"spawn\"",
    ]);
    assert!(added.status.success(), "{}", stderr(&added));
    assert!(
        stdout(&added).starts_with("SERVER_BAN_ADD status=ok account=local:aaaa1111 bans=1 path="),
        "{}",
        stdout(&added)
    );

    let listed = run(&["--ban-list", path_arg]);
    assert!(listed.status.success(), "{}", stderr(&listed));
    let text = stdout(&listed);
    let lines: Vec<&str> = text.lines().collect();
    assert_eq!(lines.len(), 2, "one BAN line plus one summary: {text}");
    assert!(
        lines[0].starts_with("BAN account=local:aaaa1111 created_at="),
        "{}",
        lines[0]
    );
    assert!(
        lines[0].contains(r#"reason="griefing \"spawn\"""#),
        "{}",
        lines[0]
    );
    assert!(
        lines[0].ends_with("expires_at=never"),
        "a permanent ban says so: {}",
        lines[0]
    );
    assert_eq!(
        lines[1],
        format!("SERVER_BANS status=ok bans=1 {file_line}")
    );

    // Removing the ban rewrites the file with zero entries.
    let removed = run(&["--ban-remove", "local:aaaa1111", "--bans", path_arg]);
    assert!(removed.status.success(), "{}", stderr(&removed));
    assert_eq!(
        stdout(&removed).trim_end(),
        "SERVER_BAN_REMOVE status=ok removed=1 bans=0"
    );

    let listed = run(&["--ban-list", "--bans", path_arg]);
    assert!(listed.status.success(), "{}", stderr(&listed));
    assert_eq!(
        stdout(&listed).trim_end(),
        format!("SERVER_BANS status=ok bans=0 {file_line}"),
        "a bare --ban-list reuses --bans"
    );

    // Removing an absent ban is already the requested state: idempotent, exit 0.
    let removed = run(&["--ban-remove", "local:aaaa1111", "--bans", path_arg]);
    assert!(removed.status.success(), "{}", stderr(&removed));
    assert_eq!(
        stdout(&removed).trim_end(),
        "SERVER_BAN_REMOVE status=ok removed=0 bans=0"
    );
}

#[test]
fn invalid_account_id_is_rejected_before_any_write() {
    let dir = TempDir::new("bad-id");
    let path = dir.join("bans.json");
    let path_arg = path.to_str().expect("utf-8 temp path");

    for account in ["admin", "local:", "nope:1"] {
        let removed = run(&["--ban-remove", account, "--bans", path_arg]);
        assert_eq!(removed.status.code(), Some(2), "account {account}");
        assert!(
            stderr(&removed).contains("SERVER_BAN_REMOVE status=error code="),
            "{}",
            stderr(&removed)
        );
    }
    assert!(!path.exists(), "a rejected id never creates the file");
}

#[test]
fn corrupt_ban_file_fails_closed() {
    let dir = TempDir::new("corrupt");
    let path = dir.join("bans.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    create_private(&path, b"not json");

    let listed = run(&["--ban-list", path_arg]);
    assert_eq!(listed.status.code(), Some(2));
    assert!(
        stderr(&listed).contains("SERVER_BANS status=error code="),
        "{}",
        stderr(&listed)
    );

    let removed = run(&["--ban-remove", "local:aaaa1111", "--bans", path_arg]);
    assert_eq!(removed.status.code(), Some(2));
    assert!(
        stderr(&removed).contains("SERVER_BAN_REMOVE status=error code="),
        "{}",
        stderr(&removed)
    );

    assert_eq!(
        std::fs::read(&path).expect("read fixture"),
        b"not json",
        "a rejected file is never rewritten"
    );
}
