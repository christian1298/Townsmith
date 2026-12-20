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
        lines[0].contains("created_by=cli"),
        "CLI-created bans record the explicit CLI actor: {}",
        lines[0]
    );
    assert!(
        lines[0].contains(r#"reason="griefing \"spawn\"""#),
        "{}",
        lines[0]
    );
    assert!(
        lines[0].ends_with("expires=never"),
        "a permanent ban says so: {}",
        lines[0]
    );
    assert_eq!(
        lines[1],
        format!("SERVER_BANS status=ok bans=1 ip_bans=0 {file_line}")
    );

    // Removing the ban rewrites the file with zero entries.
    let removed = run(&["--ban-remove", "local:aaaa1111", "--bans", path_arg]);
    assert!(removed.status.success(), "{}", stderr(&removed));
    assert_eq!(
        stdout(&removed).trim_end(),
        "SERVER_BAN_REMOVE status=ok removed=1 bans=0"
    );
    let file_text = std::fs::read_to_string(&path).expect("read ban file");
    assert!(
        !file_text.contains("local:aaaa1111"),
        "the removed CLI ban is gone from the file: {file_text}"
    );

    let listed = run(&["--ban-list", "--bans", path_arg]);
    assert!(listed.status.success(), "{}", stderr(&listed));
    assert_eq!(
        stdout(&listed).trim_end(),
        format!("SERVER_BANS status=ok bans=0 ip_bans=0 {file_line}"),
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
fn ip_bans_add_list_and_remove_with_normalization() {
    let dir = TempDir::new("ip");
    let path = dir.join("bans.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    let file_line = format!("file={path_arg}");

    let added = run(&[
        "--ban-ip",
        "::ffff:203.0.113.7",
        "--bans",
        path_arg,
        "--reason",
        "connection flood",
        "--for",
        "24h",
    ]);
    assert!(added.status.success(), "{}", stderr(&added));
    let add_line = stdout(&added);
    assert!(
        add_line.starts_with("SERVER_BAN_IP status=ok ip=203.0.113.7 expires="),
        "{add_line}"
    );
    assert!(add_line.contains("ip_bans=1"), "{add_line}");

    let listed = run(&["--ban-list", path_arg]);
    assert!(listed.status.success(), "{}", stderr(&listed));
    let text = stdout(&listed);
    let lines: Vec<&str> = text.lines().collect();
    assert_eq!(lines.len(), 2, "one BAN_IP line plus one summary: {text}");
    assert!(
        lines[0].starts_with("BAN_IP ip=203.0.113.7 created_at="),
        "{}",
        lines[0]
    );
    assert!(
        lines[0].contains("created_by=cli"),
        "CLI-created IP bans record the explicit CLI actor: {}",
        lines[0]
    );
    assert!(
        lines[0].contains(r#"reason="connection flood""#),
        "{}",
        lines[0]
    );
    assert!(
        !lines[0].ends_with("expires=never"),
        "an expiring IP ban prints its timestamp: {}",
        lines[0]
    );
    assert_eq!(
        lines[1],
        format!("SERVER_BANS status=ok bans=0 ip_bans=1 {file_line}")
    );

    let removed = run(&["--ban-remove-ip", "::ffff:203.0.113.7", "--bans", path_arg]);
    assert!(removed.status.success(), "{}", stderr(&removed));
    assert_eq!(
        stdout(&removed).trim_end(),
        "SERVER_BAN_IP_REMOVE status=ok removed=1 ip_bans=0"
    );

    let again = run(&["--ban-remove-ip", "203.0.113.7", "--bans", path_arg]);
    assert!(again.status.success(), "{}", stderr(&again));
    assert_eq!(
        stdout(&again).trim_end(),
        "SERVER_BAN_IP_REMOVE status=ok removed=0 ip_bans=0"
    );
}

#[test]
fn new_duration_and_reason_flags_parse_and_reject_conflicts() {
    let dir = TempDir::new("duration");
    let path = dir.join("bans.json");
    let path_arg = path.to_str().expect("utf-8 temp path");

    let added = run(&[
        "--ban-add",
        "local:aaaa1111",
        "--bans",
        path_arg,
        "--reason",
        "short ban",
        "--for",
        "30m",
    ]);
    assert!(added.status.success(), "{}", stderr(&added));
    let listed = run(&["--ban-list", path_arg]);
    let text = stdout(&listed);
    assert!(text.contains(r#"reason="short ban""#), "{text}");
    let ban_line = text.lines().next().expect("ban line");
    assert!(!ban_line.ends_with("expires=never"), "{ban_line}");

    for args in [
        vec![
            "--ban-add",
            "local:bbbb2222",
            "--bans",
            path_arg,
            "--for",
            "30m",
            "--ban-minutes",
            "2",
        ],
        vec![
            "--ban-add",
            "local:bbbb2222",
            "--bans",
            path_arg,
            "--reason",
            "a",
            "--ban-reason",
            "b",
        ],
        vec!["--ban-ip", "not-an-ip", "--bans", path_arg],
        vec!["--ban-remove-ip", "not-an-ip", "--bans", path_arg],
        vec![
            "--ban-add",
            "local:bbbb2222",
            "--bans",
            path_arg,
            "--for",
            "30s",
        ],
    ] {
        let output = run(&args);
        assert_eq!(
            output.status.code(),
            Some(2),
            "args {args:?}: {}",
            stderr(&output)
        );
        assert!(
            stderr(&output).contains("status=error code="),
            "args {args:?}: {}",
            stderr(&output)
        );
    }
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

#[cfg(unix)]
fn create_mode(path: &Path, bytes: &[u8], mode: u32) {
    create_private(path, bytes);
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(mode)).expect("set mode");
    }
}

fn json_stdout(output: &Output) -> serde_json::Value {
    let text = stdout(output);
    serde_json::from_str(text.trim()).unwrap_or_else(|error| {
        panic!("expected one JSON object, got {text:?}: {error}");
    })
}

#[test]
fn ban_list_json_matches_text_records_order_counts_and_pruning() {
    let dir = TempDir::new("json-parity");
    let path = dir.join("bans.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    let file_line = format!("file={path_arg}");
    create_private(
        &path,
        br#"{
  "format_version": 1,
  "bans": [
    {"account_id":"local:bbbb2222","reason":"later","created_at":20,"expires_at":4000000000,"created_by":"admin"},
    {"account_id":"local:aaaa1111","reason":"old \"quoted\"","created_at":10},
    {"account_id":"local:dead","reason":"expired","created_at":1,"expires_at":2}
  ],
  "ip_bans": {
    "198.51.100.7":{"reason":"exact","created_at_unix":30,"expires_at_unix":4000000000},
    "192.0.2.0/24":{"reason":"range","created_at_unix":40,"created_by":"cli"},
    "2001:db8::/32":{"reason":"v6 range","created_at_unix":50,"expires_at_unix":4000000000,"created_by":"admin"},
    "203.0.113.9":{"reason":"dead ip","created_at_unix":1,"expires_at_unix":2}
  }
}"#,
    );

    let text = run(&["--ban-list", path_arg]);
    assert!(text.status.success(), "{}", stderr(&text));
    assert_eq!(
        stdout(&text).lines().collect::<Vec<_>>(),
        vec![
            r#"BAN account=local:aaaa1111 created_at=10 reason="old \"quoted\"" expires=never"#,
            r#"BAN account=local:bbbb2222 created_at=20 created_by=admin reason="later" expires=4000000000"#,
            r#"BAN_CIDR cidr=192.0.2.0/24 created_at=40 created_by=cli reason="range" expires=never"#,
            r#"BAN_IP ip=198.51.100.7 created_at=30 reason="exact" expires=4000000000"#,
            r#"BAN_CIDR cidr=2001:db8::/32 created_at=50 created_by=admin reason="v6 range" expires=4000000000"#,
            format!("SERVER_BANS status=ok bans=2 ip_bans=3 {file_line}").as_str(),
        ]
    );

    for args in [
        vec!["--ban-list", path_arg, "--json"],
        vec!["--ban-list", "--bans", path_arg, "--json"],
    ] {
        let listed = run(&args);
        assert!(listed.status.success(), "{args:?}: {}", stderr(&listed));
        assert_eq!(
            stdout(&listed).lines().count(),
            1,
            "JSON is one object line: {}",
            stdout(&listed)
        );
        let doc = json_stdout(&listed);
        assert_eq!(doc["status"], "ok");
        assert_eq!(doc["file"], path_arg);
        assert_eq!(doc["missing"], false);
        assert_eq!(
            doc["counts"],
            serde_json::json!({"identity": 2, "ip_exact": 1, "ip_cidr": 2})
        );
        let identity = doc["identity_bans"].as_array().expect("identity array");
        assert_eq!(identity.len(), 2, "expired identity ban pruned");
        assert_eq!(
            identity[0],
            serde_json::json!({
                "account_id": "local:aaaa1111",
                "reason": "old \"quoted\"",
                "created_at": 10,
                "expires_at": null
            }),
            "legacy record has explicit null expiry and omits created_by"
        );
        assert!(identity[0].get("created_by").is_none());
        assert_eq!(
            identity[1],
            serde_json::json!({
                "account_id": "local:bbbb2222",
                "reason": "later",
                "created_at": 20,
                "expires_at": 4000000000u64,
                "created_by": "admin"
            })
        );

        let ip_bans = doc["ip_bans"].as_array().expect("ip array");
        assert_eq!(ip_bans.len(), 3, "expired IP ban pruned");
        assert_eq!(
            ip_bans[0],
            serde_json::json!({
                "kind": "cidr",
                "address": "192.0.2.0/24",
                "reason": "range",
                "created_at": 40,
                "expires_at": null,
                "created_by": "cli"
            })
        );
        assert_eq!(
            ip_bans[1],
            serde_json::json!({
                "kind": "ip",
                "address": "198.51.100.7",
                "reason": "exact",
                "created_at": 30,
                "expires_at": 4000000000u64
            })
        );
        assert!(ip_bans[1].get("created_by").is_none());
        assert_eq!(
            ip_bans[2],
            serde_json::json!({
                "kind": "cidr",
                "address": "2001:db8::/32",
                "reason": "v6 range",
                "created_at": 50,
                "expires_at": 4000000000u64,
                "created_by": "admin"
            })
        );
    }
}

#[test]
fn ban_list_json_missing_file_is_empty_ok_and_never_creates() {
    let dir = TempDir::new("json-missing");
    let path = dir.join("bans.json");
    let path_arg = path.to_str().expect("utf-8 temp path");

    for args in [
        vec!["--ban-list", path_arg, "--json"],
        vec!["--ban-list", "--bans", path_arg, "--json"],
    ] {
        let listed = run(&args);
        assert!(listed.status.success(), "{args:?}: {}", stderr(&listed));
        assert!(stderr(&listed).is_empty(), "{}", stderr(&listed));
        let doc = json_stdout(&listed);
        assert_eq!(
            doc,
            serde_json::json!({
                "status": "ok",
                "file": path_arg,
                "missing": true,
                "counts": {"identity": 0, "ip_exact": 0, "ip_cidr": 0},
                "identity_bans": [],
                "ip_bans": []
            })
        );
        assert!(!path.exists(), "listing a missing file must not create it");
    }
}

#[test]
fn ban_list_json_corrupt_and_insecure_files_fail_closed() {
    let dir = TempDir::new("json-errors");
    let corrupt = dir.join("corrupt.json");
    let corrupt_arg = corrupt.to_str().expect("utf-8 temp path");
    create_private(&corrupt, b"not json");

    let text = run(&["--ban-list", corrupt_arg]);
    assert_eq!(text.status.code(), Some(2));
    assert!(
        stderr(&text).contains("SERVER_BANS status=error code="),
        "{}",
        stderr(&text)
    );
    assert!(stdout(&text).is_empty());

    let listed = run(&["--ban-list", corrupt_arg, "--json"]);
    assert_eq!(listed.status.code(), Some(2));
    assert!(
        stderr(&listed).contains("SERVER_BANS status=error code="),
        "{}",
        stderr(&listed)
    );
    let doc = json_stdout(&listed);
    assert_eq!(doc["status"], "error");
    let code = doc["code"].as_str().expect("error code");
    assert!(!code.is_empty(), "{doc}");
    assert!(
        doc["error"].as_str().is_some_and(|value| !value.is_empty()),
        "{doc}"
    );
    assert_eq!(
        std::fs::read(&corrupt).expect("read fixture"),
        b"not json",
        "a rejected file is never rewritten"
    );

    #[cfg(unix)]
    {
        let insecure = dir.join("insecure.json");
        let insecure_arg = insecure.to_str().expect("utf-8 temp path");
        create_mode(&insecure, br#"{"format_version":1,"bans":[]}"#, 0o644);
        let listed = run(&["--ban-list", insecure_arg, "--json"]);
        assert_eq!(listed.status.code(), Some(2));
        assert!(
            stderr(&listed).contains("SERVER_BANS status=error code=ban.file_insecure"),
            "{}",
            stderr(&listed)
        );
        let doc = json_stdout(&listed);
        assert_eq!(doc["status"], "error");
        assert_eq!(doc["code"], "ban.file_insecure");
    }
}

#[test]
fn ban_list_json_strict_arguments_reject_typos_and_conflicts() {
    let dir = TempDir::new("json-args");
    let path = dir.join("bans.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    let other = dir.join("other.json");
    let other_arg = other.to_str().expect("utf-8 temp path");

    for args in [
        vec!["--ban-list=foo"],
        vec!["--ban-list", path_arg, "--json=1"],
        vec!["--ban-list", path_arg, "--json", "--json"],
        vec!["--ban-list", path_arg, "--ban-list", path_arg],
        vec!["--ban-list", path_arg, "--bans", other_arg],
        vec!["--ban-list", path_arg, "--bans="],
        vec!["--ban-list", path_arg, "--ban-add", "local:aaaa1111"],
        vec!["--ban-list", "--bans"],
        vec!["--ban-list", path_arg, "extra"],
    ] {
        let output = run(&args);
        assert_eq!(
            output.status.code(),
            Some(2),
            "args {args:?}: {}",
            stderr(&output)
        );
        assert!(
            stderr(&output).contains("SERVER_BANS status=error code=account.argument_invalid"),
            "args {args:?}: {}",
            stderr(&output)
        );
        if args.contains(&"--json") {
            let doc = json_stdout(&output);
            assert_eq!(doc["status"], "error");
            assert_eq!(doc["code"], "account.argument_invalid");
        }
    }
    assert!(!path.exists(), "rejected arguments never create the file");
}

#[test]
fn ban_mutation_json_identity_add_remove_and_noop_match_semantics() {
    let dir = TempDir::new("mut-json-identity");
    let path = dir.join("bans.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    let missing = dir.join("missing.json");
    let missing_arg = missing.to_str().expect("utf-8 temp path");

    // Removing an absent account from a missing file is a JSON no-op that never
    // creates the file.
    let removed = run(&[
        "--ban-remove",
        "local:aaaa1111",
        "--bans",
        missing_arg,
        "--json",
    ]);
    assert!(removed.status.success(), "{}", stderr(&removed));
    assert!(stderr(&removed).is_empty(), "{}", stderr(&removed));
    assert_eq!(stdout(&removed).lines().count(), 1, "{}", stdout(&removed));
    assert_eq!(
        json_stdout(&removed),
        serde_json::json!({
            "status": "ok",
            "account_id": "local:aaaa1111",
            "removed": false,
            "bans": 0,
            "path": missing_arg
        })
    );
    assert!(
        !missing.exists(),
        "JSON remove no-op must not create the file"
    );

    // --json may appear before or after the mode and other flags.
    let added = run(&[
        "--json",
        "--ban-add",
        "local:aaaa1111",
        "--bans",
        path_arg,
        "--ban-reason",
        "griefing \"spawn\"",
        "--for",
        "never",
    ]);
    assert!(added.status.success(), "{}", stderr(&added));
    assert!(stderr(&added).is_empty(), "{}", stderr(&added));
    let add_text = stdout(&added);
    assert_eq!(add_text.lines().count(), 1, "one JSON line: {add_text}");
    assert!(
        !add_text.contains("SERVER_BAN_"),
        "JSON success must not include human markers: {add_text}"
    );
    let add_doc = json_stdout(&added);
    assert_eq!(
        add_doc,
        serde_json::json!({
            "status": "ok",
            "account_id": "local:aaaa1111",
            "expires_at": null,
            "bans": 1,
            "path": path_arg
        })
    );
    let file_text = std::fs::read_to_string(&path).expect("read ban file");
    assert!(file_text.contains("created_by"), "{file_text}");
    assert!(file_text.contains("cli"), "{file_text}");
    assert!(file_text.contains("griefing"), "{file_text}");

    let removed = run(&[
        "--bans",
        path_arg,
        "--ban-remove",
        "local:aaaa1111",
        "--json",
    ]);
    assert!(removed.status.success(), "{}", stderr(&removed));
    assert!(stderr(&removed).is_empty(), "{}", stderr(&removed));
    assert_eq!(stdout(&removed).lines().count(), 1);
    assert_eq!(
        json_stdout(&removed),
        serde_json::json!({
            "status": "ok",
            "account_id": "local:aaaa1111",
            "removed": true,
            "bans": 0,
            "path": path_arg
        })
    );
    let after_remove = std::fs::read(&path).expect("read ban file");
    assert!(
        !String::from_utf8_lossy(&after_remove).contains("local:aaaa1111"),
        "removed account is gone"
    );

    let again = run(&[
        "--ban-remove",
        "local:aaaa1111",
        "--bans",
        path_arg,
        "--json",
    ]);
    assert!(again.status.success(), "{}", stderr(&again));
    assert_eq!(
        json_stdout(&again),
        serde_json::json!({
            "status": "ok",
            "account_id": "local:aaaa1111",
            "removed": false,
            "bans": 0,
            "path": path_arg
        })
    );
    assert_eq!(
        std::fs::read(&path).expect("read ban file"),
        after_remove,
        "an absent JSON removal must not rewrite the file"
    );

    // A permanent add on the same path emits the same deterministic object
    // regardless of flag order or the human-only reason spelling.
    let readded = run(&["--ban-add", "local:aaaa1111", "--json", "--bans", path_arg]);
    assert!(readded.status.success(), "{}", stderr(&readded));
    assert_eq!(json_stdout(&readded), add_doc);
}

#[test]
fn ban_mutation_json_ip_commands_normalize_expire_and_noop() {
    let dir = TempDir::new("mut-json-ip");
    let path = dir.join("bans.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    let missing = dir.join("missing-ip.json");
    let missing_arg = missing.to_str().expect("utf-8 temp path");

    let before = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .expect("clock after epoch")
        .as_secs();
    let added = run(&[
        "--json",
        "--ban-ip",
        "::ffff:203.0.113.7",
        "--bans",
        path_arg,
        "--reason",
        "connection flood",
        "--for",
        "24h",
    ]);
    let after = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .expect("clock after epoch")
        .as_secs();
    assert!(added.status.success(), "{}", stderr(&added));
    assert!(stderr(&added).is_empty(), "{}", stderr(&added));
    assert_eq!(stdout(&added).lines().count(), 1, "{}", stdout(&added));
    assert!(
        !stdout(&added).contains("SERVER_BAN_IP"),
        "JSON success must not include human markers: {}",
        stdout(&added)
    );
    let doc = json_stdout(&added);
    assert_eq!(doc["status"], "ok");
    assert_eq!(doc["kind"], "ip");
    assert_eq!(doc["address"], "203.0.113.7");
    assert_eq!(doc["ip_bans"], 1);
    assert_eq!(doc["path"], path_arg);
    let expires = doc["expires_at"].as_u64().expect("expiring IP ban");
    assert!(
        expires >= before + 86_400 && expires <= after + 86_400,
        "expiry {expires} outside [{}, {}]",
        before + 86_400,
        after + 86_400
    );
    let file_text = std::fs::read_to_string(&path).expect("read ban file");
    assert!(file_text.contains("203.0.113.7"), "{file_text}");
    assert!(file_text.contains("created_by"), "{file_text}");
    assert!(file_text.contains("cli"), "{file_text}");

    let cidr = run(&[
        "--bans",
        path_arg,
        "--ban-ip",
        "192.0.2.0/24",
        "--for",
        "never",
        "--json",
    ]);
    assert!(cidr.status.success(), "{}", stderr(&cidr));
    assert_eq!(
        json_stdout(&cidr),
        serde_json::json!({
            "status": "ok",
            "kind": "cidr",
            "address": "192.0.2.0/24",
            "expires_at": null,
            "ip_bans": 2,
            "path": path_arg
        })
    );

    let removed = run(&[
        "--ban-remove-ip",
        "::ffff:203.0.113.7",
        "--bans",
        path_arg,
        "--json",
    ]);
    assert!(removed.status.success(), "{}", stderr(&removed));
    assert_eq!(stdout(&removed).lines().count(), 1);
    assert_eq!(
        json_stdout(&removed),
        serde_json::json!({
            "status": "ok",
            "kind": "ip",
            "address": "203.0.113.7",
            "removed": true,
            "ip_bans": 1,
            "path": path_arg
        })
    );

    let removed_range = run(&[
        "--json",
        "--ban-remove-ip",
        "192.0.2.0/24",
        "--bans",
        path_arg,
    ]);
    assert!(removed_range.status.success(), "{}", stderr(&removed_range));
    assert_eq!(
        json_stdout(&removed_range),
        serde_json::json!({
            "status": "ok",
            "kind": "cidr",
            "address": "192.0.2.0/24",
            "removed": true,
            "ip_bans": 0,
            "path": path_arg
        })
    );
    let empty_file = std::fs::read(&path).expect("read ban file");

    let again = run(&[
        "--ban-remove-ip",
        "192.0.2.0/24",
        "--bans",
        path_arg,
        "--json",
    ]);
    assert!(again.status.success(), "{}", stderr(&again));
    assert_eq!(
        json_stdout(&again),
        serde_json::json!({
            "status": "ok",
            "kind": "cidr",
            "address": "192.0.2.0/24",
            "removed": false,
            "ip_bans": 0,
            "path": path_arg
        })
    );
    assert_eq!(
        std::fs::read(&path).expect("read ban file"),
        empty_file,
        "an absent JSON range removal must not rewrite the file"
    );

    let missing_removed = run(&[
        "--ban-remove-ip",
        "198.51.100.7",
        "--bans",
        missing_arg,
        "--json",
    ]);
    assert!(
        missing_removed.status.success(),
        "{}",
        stderr(&missing_removed)
    );
    assert_eq!(
        json_stdout(&missing_removed),
        serde_json::json!({
            "status": "ok",
            "kind": "ip",
            "address": "198.51.100.7",
            "removed": false,
            "ip_bans": 0,
            "path": missing_arg
        })
    );
    assert!(!missing.exists(), "JSON no-op must not create the file");

    // Invalid address/prefix with --json reports the stable code and one
    // bounded error object, leaving the file untouched.
    let extra = run(&["--ban-ip", "not-an-ip", "--bans", path_arg, "--json"]);
    assert_eq!(extra.status.code(), Some(2));
    assert!(
        stderr(&extra).contains("SERVER_BAN_IP status=error code=ban.ip_invalid"),
        "{}",
        stderr(&extra)
    );
    let doc = json_stdout(&extra);
    assert_eq!(doc["status"], "error");
    assert_eq!(doc["code"], "ban.ip_invalid");
    assert_eq!(
        std::fs::read(&path).expect("read ban file"),
        empty_file,
        "invalid IP must not rewrite the file"
    );

    let bad_cidr = run(&[
        "--ban-remove-ip",
        "192.0.2.5/24",
        "--bans",
        path_arg,
        "--json",
    ]);
    assert_eq!(bad_cidr.status.code(), Some(2));
    assert!(
        stderr(&bad_cidr).contains("SERVER_BAN_IP_REMOVE status=error code=ban.cidr_invalid"),
        "{}",
        stderr(&bad_cidr)
    );
    let doc = json_stdout(&bad_cidr);
    assert_eq!(doc["status"], "error");
    assert_eq!(doc["code"], "ban.cidr_invalid");
    assert_eq!(std::fs::read(&path).expect("read ban file"), empty_file);
}

#[test]
fn ban_mutation_text_outputs_stay_byte_identical() {
    let dir = TempDir::new("mut-text");
    let path = dir.join("bans.json");
    let path_arg = path.to_str().expect("utf-8 temp path");

    let added = run(&["--ban-add", "local:aaaa1111", "--bans", path_arg]);
    assert!(added.status.success(), "{}", stderr(&added));
    assert!(stderr(&added).is_empty(), "{}", stderr(&added));
    assert_eq!(
        stdout(&added).trim_end(),
        format!("SERVER_BAN_ADD status=ok account=local:aaaa1111 bans=1 path={path_arg}")
    );

    let removed = run(&["--ban-remove", "local:aaaa1111", "--bans", path_arg]);
    assert!(removed.status.success(), "{}", stderr(&removed));
    assert_eq!(
        stdout(&removed).trim_end(),
        "SERVER_BAN_REMOVE status=ok removed=1 bans=0"
    );

    let added_ip = run(&[
        "--ban-ip",
        "203.0.113.7",
        "--bans",
        path_arg,
        "--for",
        "never",
    ]);
    assert!(added_ip.status.success(), "{}", stderr(&added_ip));
    assert_eq!(
        stdout(&added_ip).trim_end(),
        format!("SERVER_BAN_IP status=ok ip=203.0.113.7 expires=never ip_bans=1 path={path_arg}")
    );

    let removed_ip = run(&["--ban-remove-ip", "203.0.113.7", "--bans", path_arg]);
    assert!(removed_ip.status.success(), "{}", stderr(&removed_ip));
    assert_eq!(
        stdout(&removed_ip).trim_end(),
        "SERVER_BAN_IP_REMOVE status=ok removed=1 ip_bans=0"
    );
}

#[test]
fn ban_mutation_json_strict_arguments_reject_invalid_forms() {
    let dir = TempDir::new("mut-json-args");
    let path = dir.join("bans.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    let other = dir.join("other.json");
    let other_arg = other.to_str().expect("utf-8 temp path");

    let cases: Vec<(Vec<String>, &str)> = vec![
        (
            vec![
                "--ban-add=local:aaaa1111".into(),
                "--bans".into(),
                path_arg.into(),
                "--json".into(),
            ],
            "SERVER_BAN_ADD",
        ),
        (
            vec![
                "--ban-add".into(),
                "local:aaaa1111".into(),
                "--bans".into(),
                path_arg.into(),
                "--json".into(),
                "--json".into(),
            ],
            "SERVER_BAN_ADD",
        ),
        (
            vec![
                "--ban-add".into(),
                "local:aaaa1111".into(),
                "--bans".into(),
                path_arg.into(),
                "--bans".into(),
                other_arg.into(),
                "--json".into(),
            ],
            "SERVER_BAN_ADD",
        ),
        (
            vec![
                "--ban-add".into(),
                "local:aaaa1111".into(),
                format!("--bans={path_arg}"),
                "--json".into(),
            ],
            "SERVER_BAN_ADD",
        ),
        (
            vec![
                "--ban-add".into(),
                "local:aaaa1111".into(),
                "--bans".into(),
                path_arg.into(),
                "--reason".into(),
                "a".into(),
                "--reason".into(),
                "b".into(),
                "--json".into(),
            ],
            "SERVER_BAN_ADD",
        ),
        (
            vec![
                "--ban-add".into(),
                "local:aaaa1111".into(),
                "--bans".into(),
                path_arg.into(),
                "--for".into(),
                "30m".into(),
                "--for".into(),
                "1h".into(),
                "--json".into(),
            ],
            "SERVER_BAN_ADD",
        ),
        (
            vec![
                "--ban-add".into(),
                "local:aaaa1111".into(),
                "--ban-remove".into(),
                "local:bbbb2222".into(),
                "--bans".into(),
                path_arg.into(),
                "--json".into(),
            ],
            "SERVER_BAN_ADD",
        ),
        (
            vec![
                "--ban-remove".into(),
                "local:aaaa1111".into(),
                "--ban-ip".into(),
                "203.0.113.7".into(),
                "--bans".into(),
                path_arg.into(),
                "--json".into(),
            ],
            "SERVER_BAN_REMOVE",
        ),
        (
            vec![
                "--ban-add".into(),
                "local:aaaa1111".into(),
                "--bans".into(),
                path_arg.into(),
                "--frobnicate".into(),
                "--json".into(),
            ],
            "SERVER_BAN_ADD",
        ),
        (
            vec!["--ban-add".into(), "local:aaaa1111".into(), "--json".into()],
            "SERVER_BAN_ADD",
        ),
        (vec!["--json".into(), "--ban-add".into()], "SERVER_BAN_ADD"),
        (
            vec![
                "--ban-remove".into(),
                "local:aaaa1111".into(),
                "--bans".into(),
                path_arg.into(),
                "--reason".into(),
                "nope".into(),
                "--json".into(),
            ],
            "SERVER_BAN_REMOVE",
        ),
        (
            vec![
                "--ban-remove-ip".into(),
                "203.0.113.7".into(),
                "--bans".into(),
                path_arg.into(),
                "--for".into(),
                "30m".into(),
                "--json".into(),
            ],
            "SERVER_BAN_IP_REMOVE",
        ),
        (
            vec![
                "--ban-remove=local:aaaa1111".into(),
                "--bans".into(),
                path_arg.into(),
                "--json".into(),
            ],
            "SERVER_BAN_REMOVE",
        ),
        (
            vec![
                "--ban-ip=203.0.113.7".into(),
                "--bans".into(),
                path_arg.into(),
                "--json".into(),
            ],
            "SERVER_BAN_IP",
        ),
        (
            vec![
                "--ban-add".into(),
                "local:aaaa1111".into(),
                "--bans".into(),
                path_arg.into(),
                "--for".into(),
                "30m".into(),
                "--ban-minutes".into(),
                "2".into(),
                "--json".into(),
            ],
            "SERVER_BAN_ADD",
        ),
        (
            vec![
                "--ban-add".into(),
                "local:aaaa1111".into(),
                "--bans".into(),
                path_arg.into(),
                "--reason".into(),
                "a".into(),
                "--ban-reason".into(),
                "b".into(),
                "--json".into(),
            ],
            "SERVER_BAN_ADD",
        ),
    ];

    for (args, marker) in cases {
        let borrowed: Vec<&str> = args.iter().map(String::as_str).collect();
        let output = run(&borrowed);
        assert_eq!(
            output.status.code(),
            Some(2),
            "args {args:?}: {}",
            stderr(&output)
        );
        assert!(
            stderr(&output).contains(&format!(
                "{marker} status=error code=account.argument_invalid"
            )),
            "args {args:?}: {}",
            stderr(&output)
        );
        assert_eq!(
            stdout(&output).lines().count(),
            1,
            "args {args:?}: {}",
            stdout(&output)
        );
        let doc = json_stdout(&output);
        assert_eq!(doc["status"], "error", "args {args:?}");
        assert_eq!(doc["code"], "account.argument_invalid", "args {args:?}");
        let error = doc["error"].as_str().expect("error text");
        assert!(!error.is_empty(), "args {args:?}");
        assert!(error.chars().count() <= 512, "args {args:?}: {error}");
        assert!(!path.exists(), "args {args:?} must not create the file");
    }

    // A `--json=VALUE` spelling is rejected like ban-list, without a JSON
    // object because the presence flag was not validly requested.
    let equals_json = run(&[
        "--ban-add",
        "local:aaaa1111",
        "--bans",
        path_arg,
        "--json=1",
    ]);
    assert_eq!(equals_json.status.code(), Some(2));
    assert!(
        stderr(&equals_json).contains("SERVER_BAN_ADD status=error code=account.argument_invalid"),
        "{}",
        stderr(&equals_json)
    );
    assert!(stdout(&equals_json).is_empty(), "{}", stdout(&equals_json));

    // Invalid account ids still fail with their stable code and emit JSON.
    let bad_id = run(&["--ban-remove", "admin", "--bans", path_arg, "--json"]);
    assert_eq!(bad_id.status.code(), Some(2));
    assert!(
        stderr(&bad_id).contains("SERVER_BAN_REMOVE status=error code=account.id_invalid"),
        "{}",
        stderr(&bad_id)
    );
    let doc = json_stdout(&bad_id);
    assert_eq!(doc["status"], "error");
    assert_eq!(doc["code"], "account.id_invalid");
    assert!(!path.exists());

    // Text mode errors keep stdout empty and the existing stderr marker.
    let text_error = run(&[
        "--ban-add",
        "local:aaaa1111",
        "--bans",
        path_arg,
        "--frobnicate",
    ]);
    assert_eq!(text_error.status.code(), Some(2));
    assert!(
        stderr(&text_error).contains("SERVER_BAN_ADD status=error code=account.argument_invalid"),
        "{}",
        stderr(&text_error)
    );
    assert!(stdout(&text_error).is_empty());
    assert!(!path.exists());

    // Long/escaped error text is bounded to 512 characters and JSON-escaped.
    let long = format!("bad\"arg\n{}", "x".repeat(700));
    let bounded = run(&[
        "--ban-add",
        "local:aaaa1111",
        "--bans",
        path_arg,
        "--json",
        &long,
    ]);
    assert_eq!(bounded.status.code(), Some(2));
    let text = stdout(&bounded);
    assert_eq!(
        text.lines().count(),
        1,
        "escaped error stays one line: {text}"
    );
    let doc = json_stdout(&bounded);
    let error = doc["error"].as_str().expect("error text");
    assert_eq!(error.chars().count(), 512, "{error}");
    assert!(error.ends_with("..."), "{error}");
    assert!(error.contains("bad\"arg\n"), "{error}");
}

#[test]
fn ban_mutation_json_corrupt_insecure_and_write_errors_leave_file_unchanged() {
    let dir = TempDir::new("mut-json-errors");
    let corrupt = dir.join("corrupt.json");
    let corrupt_arg = corrupt.to_str().expect("utf-8 temp path");
    create_private(&corrupt, b"not json");

    let commands: Vec<(Vec<&str>, &str)> = vec![
        (
            vec![
                "--ban-add",
                "local:aaaa1111",
                "--bans",
                corrupt_arg,
                "--json",
            ],
            "SERVER_BAN_ADD",
        ),
        (
            vec![
                "--ban-remove",
                "local:aaaa1111",
                "--bans",
                corrupt_arg,
                "--json",
            ],
            "SERVER_BAN_REMOVE",
        ),
        (
            vec!["--ban-ip", "203.0.113.7", "--bans", corrupt_arg, "--json"],
            "SERVER_BAN_IP",
        ),
        (
            vec![
                "--ban-remove-ip",
                "203.0.113.7",
                "--bans",
                corrupt_arg,
                "--json",
            ],
            "SERVER_BAN_IP_REMOVE",
        ),
    ];
    for (args, marker) in &commands {
        let output = run(args);
        assert_eq!(output.status.code(), Some(2), "args {args:?}");
        assert!(
            stderr(&output).contains(&format!("{marker} status=error code=")),
            "args {args:?}: {}",
            stderr(&output)
        );
        assert_eq!(stdout(&output).lines().count(), 1, "args {args:?}");
        let doc = json_stdout(&output);
        assert_eq!(doc["status"], "error", "args {args:?}");
        assert!(
            doc["code"].as_str().is_some_and(|code| !code.is_empty()),
            "args {args:?}: {doc}"
        );
        assert!(
            doc["error"].as_str().is_some_and(|error| !error.is_empty()),
            "args {args:?}: {doc}"
        );
        assert_eq!(
            std::fs::read(&corrupt).expect("read corrupt fixture"),
            b"not json",
            "a rejected file is never rewritten"
        );
    }

    #[cfg(unix)]
    {
        let insecure = dir.join("insecure.json");
        let insecure_arg = insecure.to_str().expect("utf-8 temp path");
        create_mode(&insecure, br#"{"format_version":1,"bans":[]}"#, 0o644);
        for (template, marker) in [
            (
                &["--ban-add", "local:aaaa1111", "--bans", "@", "--json"],
                "SERVER_BAN_ADD",
            ),
            (
                &["--ban-remove", "local:aaaa1111", "--bans", "@", "--json"],
                "SERVER_BAN_REMOVE",
            ),
            (
                &["--ban-ip", "203.0.113.7", "--bans", "@", "--json"],
                "SERVER_BAN_IP",
            ),
            (
                &["--ban-remove-ip", "203.0.113.7", "--bans", "@", "--json"],
                "SERVER_BAN_IP_REMOVE",
            ),
        ] {
            let args: Vec<&str> = template
                .iter()
                .map(|argument| {
                    if *argument == "@" {
                        insecure_arg
                    } else {
                        *argument
                    }
                })
                .collect();
            let output = run(&args);
            assert_eq!(output.status.code(), Some(2), "args {args:?}");
            assert!(
                stderr(&output).contains(&format!("{marker} status=error code=ban.file_insecure")),
                "args {args:?}: {}",
                stderr(&output)
            );
            let doc = json_stdout(&output);
            assert_eq!(doc["status"], "error");
            assert_eq!(doc["code"], "ban.file_insecure");
            assert_eq!(
                std::fs::read(&insecure).expect("read insecure fixture"),
                br#"{"format_version":1,"bans":[]}"#,
                "an insecure file is never rewritten"
            );
        }
    }

    // A duplicate add fails with the existing file-invalid code and leaves the
    // valid file byte-identical.
    let valid = dir.join("valid.json");
    let valid_arg = valid.to_str().expect("utf-8 temp path");
    let first = run(&["--ban-add", "local:aaaa1111", "--bans", valid_arg]);
    assert!(first.status.success(), "{}", stderr(&first));
    let before = std::fs::read(&valid).expect("read valid fixture");
    let duplicate = run(&["--ban-add", "local:aaaa1111", "--bans", valid_arg, "--json"]);
    assert_eq!(duplicate.status.code(), Some(2));
    assert!(
        stderr(&duplicate).contains("SERVER_BAN_ADD status=error code=account.file_invalid"),
        "{}",
        stderr(&duplicate)
    );
    let doc = json_stdout(&duplicate);
    assert_eq!(doc["status"], "error");
    assert_eq!(doc["code"], "account.file_invalid");
    assert_eq!(
        std::fs::read(&valid).expect("read valid fixture"),
        before,
        "a duplicate add must not rewrite the file"
    );

    // A failed write emits one JSON error object and leaves no target file.
    let bad = dir.join("missing-parent").join("bans.json");
    let bad_arg = bad.to_str().expect("utf-8 temp path");
    let write_error = run(&["--ban-add", "local:aaaa1111", "--bans", bad_arg, "--json"]);
    assert_eq!(write_error.status.code(), Some(2));
    assert!(
        stderr(&write_error).contains("SERVER_BAN_ADD status=error code="),
        "{}",
        stderr(&write_error)
    );
    assert_eq!(stdout(&write_error).lines().count(), 1);
    let doc = json_stdout(&write_error);
    assert_eq!(doc["status"], "error");
    assert!(doc["code"].as_str().is_some_and(|code| !code.is_empty()));
    assert!(!bad.exists(), "a failed write leaves no target file");
}
