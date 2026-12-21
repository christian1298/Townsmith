//! Integration tests for the offline account-management operator modes.
//!
//! Every test drives the real `townsmith-server` binary so strict flag parsing,
//! markers, exit codes, file modes, atomic writes, and the hash-free output
//! stay pinned to the operator surface. None of these modes binds a listener or
//! loads a world.

use std::path::{Path, PathBuf};
use std::process::{Command, Output};
use std::sync::atomic::{AtomicU64, Ordering};

const PHC_A: &str = "$argon2id$v=19$m=19456,t=2,p=1$c29tZXNhbHQ$YWJjZGVmZ2hpamtsbW5vcA";
const PHC_B: &str = "$argon2id$v=19$m=19456,t=2,p=1$c29tZXNhbHQ$YWJjZGVmZ2hpamtsbW5vcQ";

struct TempDir {
    path: PathBuf,
}

impl TempDir {
    fn new(name: &str) -> Self {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        let unique = NEXT.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "townsmith-account-cli-{}-{unique}-{name}",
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

fn run_with_password(args: &[&str], password: &str) -> Output {
    Command::new(env!("CARGO_BIN_EXE_townsmith-server"))
        .args(args)
        .env("TOWNSMITH_ACCOUNT_PASSWORD", password)
        .output()
        .expect("run townsmith-server")
}

fn run_without_password(args: &[&str]) -> Output {
    Command::new(env!("CARGO_BIN_EXE_townsmith-server"))
        .args(args)
        .env_remove("TOWNSMITH_ACCOUNT_PASSWORD")
        .output()
        .expect("run townsmith-server")
}

fn stdout(output: &Output) -> String {
    String::from_utf8_lossy(&output.stdout).into_owned()
}

fn stderr(output: &Output) -> String {
    String::from_utf8_lossy(&output.stderr).into_owned()
}

fn json_stdout(output: &Output) -> serde_json::Value {
    let text = stdout(output);
    assert_eq!(
        text.lines().count(),
        1,
        "expected exactly one JSON line on stdout: {text:?}"
    );
    serde_json::from_str(text.trim()).unwrap_or_else(|error| {
        panic!("stdout must be valid JSON ({error}): {text:?}");
    })
}

fn assert_json_error(output: &Output, expected_code: &str) -> serde_json::Value {
    assert_eq!(
        output.status.code(),
        Some(2),
        "operator error must exit 2: {}",
        stderr(output)
    );
    let text = stdout(output);
    assert_eq!(
        text.lines().count(),
        1,
        "expected exactly one JSON error line: {text:?}"
    );
    assert!(
        text.starts_with(&format!(
            r#"{{"status":"error","code":"{expected_code}","error":"#
        )),
        "stable error keys and order: {text}"
    );
    let value = json_stdout(output);
    let object = value.as_object().expect("error object");
    assert_eq!(object.len(), 3, "only status/code/error: {value}");
    assert_eq!(value["status"], "error");
    assert_eq!(value["code"], expected_code);
    let error = value["error"].as_str().expect("error text");
    assert!(!error.is_empty(), "error text must not be empty");
    assert!(
        error.chars().count() <= 512,
        "error text must be bounded to 512 chars: {}",
        error.chars().count()
    );
    value
}

fn create_private(path: &Path, bytes: &[u8]) {
    std::fs::write(path, bytes).expect("write fixture");
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600));
    }
}

fn fixture_two_accounts() -> String {
    format!(
        r#"{{
  "format_version": 1,
  "accounts": [
    {{
      "account_id": "local:bbbb2222",
      "display_name": "Grace",
      "argon2id_hash": "{PHC_B}",
      "created_at": 1796000100,
      "disabled": true,
      "role": "viewer"
    }},
    {{
      "account_id": "local:aaaa1111",
      "display_name": "Ada",
      "argon2id_hash": "{PHC_A}",
      "created_at": 1796000000,
      "disabled": false,
      "role": "admin"
    }}
  ]
}}"#
    )
}

fn fixture_three_accounts() -> String {
    format!(
        r#"{{
  "format_version": 1,
  "accounts": [
    {{
      "account_id": "local:bbbb2222",
      "display_name": "Grace",
      "argon2id_hash": "{PHC_B}",
      "created_at": 1796000100,
      "disabled": true,
      "role": "viewer"
    }},
    {{
      "account_id": "local:cccc3333",
      "display_name": "Lin",
      "argon2id_hash": "{PHC_B}",
      "created_at": 1796000200,
      "disabled": false
    }},
    {{
      "account_id": "local:aaaa1111",
      "display_name": "Ada",
      "argon2id_hash": "{PHC_A}",
      "created_at": 1796000000,
      "disabled": false,
      "role": "admin"
    }}
  ]
}}"#
    )
}

fn assert_no_secrets(text: &str) {
    for secret in [
        PHC_A,
        PHC_B,
        "argon2id",
        "c29tZXNhbHQ",
        "YWJjZGVmZ2hpamtsbW5vcA",
        "YWJjZGVmZ2hpamtsbW5vcQ",
    ] {
        assert!(
            !text.contains(secret),
            "output must not leak hash/salt material {secret:?}: {text}"
        );
    }
}

fn assert_private_file(_path: &Path) {
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let mode = std::fs::metadata(_path)
            .expect("stat account file")
            .permissions()
            .mode()
            & 0o777;
        assert_eq!(mode, 0o600, "account file must stay 0600");
    }
}

fn assert_no_tmp(path: &Path) {
    let mut tmp = path.as_os_str().to_os_string();
    tmp.push(".tmp");
    assert!(
        !PathBuf::from(tmp).exists(),
        "atomic write must rename its .tmp sibling"
    );
}

#[test]
fn account_list_is_deterministic_hash_free_and_read_only() {
    let dir = TempDir::new("list");
    let path = dir.join("accounts.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    let original = fixture_three_accounts();
    create_private(&path, original.as_bytes());

    let listed = run(&["--account-list", "--accounts", path_arg]);
    assert!(listed.status.success(), "{}", stderr(&listed));
    let text = stdout(&listed);
    assert_no_secrets(&text);
    let lines: Vec<&str> = text.lines().collect();
    assert_eq!(lines.len(), 4, "three ACCOUNT rows plus summary: {text}");
    assert_eq!(
        lines[0],
        r#"ACCOUNT account_id=local:aaaa1111 name="Ada" role=admin"#
    );
    assert_eq!(
        lines[1],
        r#"ACCOUNT account_id=local:bbbb2222 name="Grace" role=viewer"#
    );
    assert_eq!(
        lines[2],
        r#"ACCOUNT account_id=local:cccc3333 name="Lin" role=mayor"#
    );
    assert_eq!(
        lines[3],
        format!(
            "SERVER_ACCOUNT_LIST status=ok accounts=3 roles=viewer:1 mayor:1 admin:1 path={path_arg}"
        )
    );
    assert!(!text.contains("SERVER_LISTEN"), "list must not bind");
    assert_eq!(
        std::fs::read_to_string(&path).expect("read fixture"),
        original,
        "list is read-only"
    );

    let json = run(&["--account-list", "--accounts", path_arg, "--json"]);
    assert!(json.status.success(), "{}", stderr(&json));
    let json_text = stdout(&json);
    assert_no_secrets(&json_text);
    let value: serde_json::Value = serde_json::from_str(&json_text).expect("valid JSON");
    assert_eq!(value["status"], "ok");
    assert_eq!(value["path"], path_arg);
    assert_eq!(value["count"], 3);
    let accounts = value["accounts"].as_array().expect("accounts array");
    assert_eq!(accounts.len(), 3);
    assert_eq!(accounts[0]["account_id"], "local:aaaa1111");
    assert_eq!(accounts[0]["name"], "Ada");
    assert_eq!(accounts[0]["role"], "admin");
    assert_eq!(accounts[1]["account_id"], "local:bbbb2222");
    assert_eq!(accounts[1]["role"], "viewer");
    assert_eq!(accounts[2]["account_id"], "local:cccc3333");
    assert_eq!(accounts[2]["role"], "mayor");
    for row in accounts {
        let object = row.as_object().expect("row object");
        assert_eq!(
            object.len(),
            3,
            "only account_id/name/role are exposed: {row}"
        );
        assert!(object.contains_key("account_id"));
        assert!(object.contains_key("name"));
        assert!(object.contains_key("role"));
    }

    let repeat = run(&["--account-list", "--accounts", path_arg, "--json"]);
    assert_eq!(json_text, stdout(&repeat), "JSON output is deterministic");
    assert_eq!(
        std::fs::read_to_string(&path).expect("read fixture"),
        original,
        "JSON list is read-only"
    );

    let empty_path = dir.join("empty.json");
    create_private(&empty_path, br#"{"format_version":1,"accounts":[]}"#);
    let empty = run(&["--account-list", "--accounts", empty_path.to_str().unwrap()]);
    assert!(empty.status.success(), "{}", stderr(&empty));
    assert_eq!(
        stdout(&empty).trim_end(),
        format!(
            "SERVER_ACCOUNT_LIST status=ok accounts=0 roles=viewer:0 mayor:0 admin:0 path={}",
            empty_path.display()
        )
    );
}

#[test]
fn account_list_missing_file_fails_closed_without_creating_it() {
    let dir = TempDir::new("list-missing");
    let path = dir.join("accounts.json");
    let path_arg = path.to_str().expect("utf-8 temp path");

    let listed = run(&["--account-list", "--accounts", path_arg]);
    assert_eq!(listed.status.code(), Some(2));
    assert!(stdout(&listed).is_empty());
    let err = stderr(&listed);
    assert!(
        err.starts_with("SERVER_ACCOUNT_LIST status=error code=account.file_unreadable "),
        "{err}"
    );
    assert!(!path.exists(), "list never creates a missing account file");
}

#[test]
fn account_remove_deletes_one_account_and_preserves_the_rest_atomically() {
    let dir = TempDir::new("remove");
    let path = dir.join("accounts.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    create_private(&path, fixture_two_accounts().as_bytes());

    let removed = run(&["--account-remove", "  ada ", "--accounts", path_arg]);
    assert!(removed.status.success(), "{}", stderr(&removed));
    let text = stdout(&removed);
    assert_no_secrets(&text);
    assert_eq!(
        text.trim_end(),
        format!(
            "SERVER_ACCOUNT_REMOVE status=ok account_id=local:aaaa1111 name=\"Ada\" accounts=1 path={path_arg}"
        )
    );
    assert_no_tmp(&path);
    assert_private_file(&path);

    let value: serde_json::Value =
        serde_json::from_str(&std::fs::read_to_string(&path).expect("read file"))
            .expect("valid JSON");
    assert_eq!(value["format_version"], 1);
    let accounts = value["accounts"].as_array().expect("accounts array");
    assert_eq!(accounts.len(), 1, "only Grace remains: {value}");
    assert_eq!(accounts[0]["account_id"], "local:bbbb2222");
    assert_eq!(accounts[0]["display_name"], "Grace");
    assert_eq!(accounts[0]["argon2id_hash"], PHC_B);
    assert_eq!(accounts[0]["created_at"], 1796000100);
    assert_eq!(accounts[0]["disabled"], true);
    assert_eq!(accounts[0]["role"], "viewer");

    // A missing account is a refusal, never a no-op write.
    let before = std::fs::read(&path).expect("read before");
    let missing = run(&["--account-remove", "Nobody", "--accounts", path_arg]);
    assert_eq!(missing.status.code(), Some(2));
    assert!(stdout(&missing).is_empty());
    let err = stderr(&missing);
    assert!(
        err.starts_with("SERVER_ACCOUNT_REMOVE status=error code=account.not_found "),
        "{err}"
    );
    assert_eq!(std::fs::read(&path).expect("read after"), before);

    // An invalid name is refused before any write.
    let invalid = run(&["--account-remove", "", "--accounts", path_arg]);
    assert_eq!(invalid.status.code(), Some(2));
    let err = stderr(&invalid);
    assert!(
        err.starts_with("SERVER_ACCOUNT_REMOVE status=error code=account.name_invalid "),
        "{err}"
    );
    assert_eq!(std::fs::read(&path).expect("read after invalid"), before);
}

#[test]
fn account_remove_json_shape_and_last_account() {
    let dir = TempDir::new("remove-json");
    let path = dir.join("accounts.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    create_private(&path, fixture_two_accounts().as_bytes());

    let removed = run(&[
        "--account-remove",
        "Grace",
        "--accounts",
        path_arg,
        "--json",
    ]);
    assert!(removed.status.success(), "{}", stderr(&removed));
    let text = stdout(&removed);
    assert_no_secrets(&text);
    let value: serde_json::Value = serde_json::from_str(&text).expect("valid JSON");
    assert_eq!(value["status"], "ok");
    assert_eq!(value["account_id"], "local:bbbb2222");
    assert_eq!(value["name"], "Grace");
    assert_eq!(value["accounts"], 1);
    assert_eq!(value["path"], path_arg);
    let object = value.as_object().expect("object");
    assert_eq!(object.len(), 5, "stable JSON keys only: {value}");

    let removed = run(&["--account-remove", "Ada", "--accounts", path_arg]);
    assert!(removed.status.success(), "{}", stderr(&removed));
    assert!(stdout(&removed).contains("accounts=0"));
    let value: serde_json::Value =
        serde_json::from_str(&std::fs::read_to_string(&path).expect("read file"))
            .expect("valid JSON");
    assert_eq!(value["format_version"], 1);
    assert_eq!(value["accounts"].as_array().expect("array").len(), 0);
}

#[test]
fn account_set_role_changes_only_the_role_and_noops_do_not_rewrite() {
    let dir = TempDir::new("role");
    let path = dir.join("accounts.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    create_private(&path, fixture_two_accounts().as_bytes());

    let changed = run(&[
        "--account-set-role",
        "Ada",
        "viewer",
        "--accounts",
        path_arg,
    ]);
    assert!(changed.status.success(), "{}", stderr(&changed));
    let text = stdout(&changed);
    assert_no_secrets(&text);
    assert_eq!(
        text.trim_end(),
        format!(
            "SERVER_ACCOUNT_ROLE status=ok account_id=local:aaaa1111 name=\"Ada\" role=viewer previous=admin changed=1 accounts=2 path={path_arg}"
        )
    );
    assert_no_tmp(&path);
    assert_private_file(&path);
    let after_change = std::fs::read_to_string(&path).expect("read file");
    let value: serde_json::Value = serde_json::from_str(&after_change).expect("valid JSON");
    assert_eq!(value["format_version"], 1);
    let accounts = value["accounts"].as_array().expect("accounts array");
    assert_eq!(accounts.len(), 2);
    let ada = accounts
        .iter()
        .find(|row| row["account_id"] == "local:aaaa1111")
        .expect("Ada remains");
    assert_eq!(ada["display_name"], "Ada");
    assert_eq!(ada["argon2id_hash"], PHC_A);
    assert_eq!(ada["created_at"], 1796000000);
    assert_eq!(ada["disabled"], false);
    assert_eq!(ada["role"], "viewer");
    let grace = accounts
        .iter()
        .find(|row| row["account_id"] == "local:bbbb2222")
        .expect("Grace remains");
    assert_eq!(grace["argon2id_hash"], PHC_B);
    assert_eq!(grace["created_at"], 1796000100);
    assert_eq!(grace["disabled"], true);
    assert_eq!(grace["role"], "viewer");

    // Setting the same role is an explicit changed=0 no-op and does not rewrite.
    let noop = run(&[
        "--account-set-role",
        "  ADA ",
        "viewer",
        "--accounts",
        path_arg,
    ]);
    assert!(noop.status.success(), "{}", stderr(&noop));
    assert!(
        stdout(&noop).contains("role=viewer previous=viewer changed=0 accounts=2 "),
        "{}",
        stdout(&noop)
    );
    assert_eq!(
        std::fs::read_to_string(&path).expect("read after noop"),
        after_change,
        "no-op must not rewrite the file"
    );
    assert_no_tmp(&path);

    let json = run(&[
        "--account-set-role",
        "Grace",
        "mayor",
        "--accounts",
        path_arg,
        "--json",
    ]);
    assert!(json.status.success(), "{}", stderr(&json));
    let text = stdout(&json);
    assert_no_secrets(&text);
    let value: serde_json::Value = serde_json::from_str(&text).expect("valid JSON");
    assert_eq!(value["status"], "ok");
    assert_eq!(value["account_id"], "local:bbbb2222");
    assert_eq!(value["name"], "Grace");
    assert_eq!(value["role"], "mayor");
    assert_eq!(value["previous"], "viewer");
    assert_eq!(value["changed"], true);
    assert_eq!(value["accounts"], 2);
    assert_eq!(value["path"], path_arg);
    assert_eq!(value.as_object().expect("object").len(), 8);
}

#[test]
fn account_set_role_rejects_bad_role_and_missing_account_without_writing() {
    let dir = TempDir::new("role-errors");
    let path = dir.join("accounts.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    let original = fixture_two_accounts();
    create_private(&path, original.as_bytes());

    for role in ["Admin", "ADMIN", " owner ", "owner", "", "1"] {
        let output = run(&["--account-set-role", "Ada", role, "--accounts", path_arg]);
        assert_eq!(output.status.code(), Some(2), "role {role:?}");
        assert!(stdout(&output).is_empty());
        let err = stderr(&output);
        assert!(
            err.starts_with("SERVER_ACCOUNT_ROLE status=error code=account.role_invalid "),
            "role {role:?}: {err}"
        );
        assert_eq!(
            std::fs::read_to_string(&path).expect("read fixture"),
            original,
            "bad role {role:?} never writes"
        );
    }

    let missing = run(&[
        "--account-set-role",
        "Nobody",
        "admin",
        "--accounts",
        path_arg,
    ]);
    assert_eq!(missing.status.code(), Some(2));
    let err = stderr(&missing);
    assert!(
        err.starts_with("SERVER_ACCOUNT_ROLE status=error code=account.not_found "),
        "{err}"
    );
    assert_eq!(
        std::fs::read_to_string(&path).expect("read fixture"),
        original
    );
}

#[test]
fn all_account_modes_fail_closed_on_malformed_hash_permissions_and_duplicates() {
    let duplicate_name = format!(
        r#"{{"format_version":1,"accounts":[{{"account_id":"local:aaaa1111","display_name":"Ada","argon2id_hash":"{PHC_A}","created_at":1}},{{"account_id":"local:bbbb2222","display_name":"ADA","argon2id_hash":"{PHC_B}","created_at":2}}]}}"#
    );
    let bad_role = format!(
        r#"{{"format_version":1,"accounts":[{{"account_id":"local:aaaa1111","display_name":"Ada","argon2id_hash":"{PHC_A}","created_at":1,"role":"Owner"}}]}}"#
    );
    let cases: [(&str, &str, &str); 4] = [
        ("malformed", "{not json", "account.file_invalid"),
        (
            "bad-hash",
            r#"{"format_version":1,"accounts":[{"account_id":"local:aaaa1111","display_name":"Ada","argon2id_hash":"not-a-phc","created_at":1}]}"#,
            "account.hash_invalid",
        ),
        ("duplicate-name", &duplicate_name, "account.duplicate"),
        ("bad-role", &bad_role, "account.role_invalid"),
    ];

    for (name, json, code) in cases {
        let dir = TempDir::new(name);
        let path = dir.join("accounts.json");
        let path_arg = path.to_str().expect("utf-8 temp path");
        create_private(&path, json.as_bytes());

        let invocations: [(&str, &str, &[&str]); 3] = [
            ("SERVER_ACCOUNT_LIST", code, &["--account-list"]),
            ("SERVER_ACCOUNT_REMOVE", code, &["--account-remove", "Ada"]),
            (
                "SERVER_ACCOUNT_ROLE",
                code,
                &["--account-set-role", "Ada", "admin"],
            ),
        ];
        for (marker, expected_code, mode_args) in invocations {
            let mut args = mode_args.to_vec();
            args.extend(["--accounts", path_arg]);
            let output = run(&args);
            assert_eq!(
                output.status.code(),
                Some(2),
                "{name} {marker}: {}",
                stderr(&output)
            );
            assert!(stdout(&output).is_empty(), "{name} {marker}");
            let err = stderr(&output);
            assert!(
                err.starts_with(&format!("{marker} status=error code={expected_code} ")),
                "{name} {marker}: {err}"
            );
            assert_eq!(
                std::fs::read_to_string(&path).expect("read fixture"),
                json,
                "{name} {marker} must not rewrite the file"
            );
        }
        assert_no_tmp(&path);
    }
}

#[cfg(unix)]
#[test]
fn all_account_modes_reject_group_or_other_readable_files() {
    use std::os::unix::fs::PermissionsExt;

    let dir = TempDir::new("permissions");
    let probe = dir.join("probe");
    std::fs::write(&probe, b"probe").expect("probe");
    std::fs::set_permissions(&probe, std::fs::Permissions::from_mode(0o644)).expect("probe mode");
    let honors = std::fs::metadata(&probe)
        .expect("stat probe")
        .permissions()
        .mode()
        & 0o777
        == 0o644;
    if !honors {
        return;
    }

    let path = dir.join("accounts.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    let original = fixture_two_accounts();
    create_private(&path, original.as_bytes());
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o644)).expect("widen mode");

    for (marker, mode_args) in [
        ("SERVER_ACCOUNT_LIST", vec!["--account-list"]),
        ("SERVER_ACCOUNT_REMOVE", vec!["--account-remove", "Ada"]),
        (
            "SERVER_ACCOUNT_ROLE",
            vec!["--account-set-role", "Ada", "viewer"],
        ),
    ] {
        let mut args = mode_args;
        args.extend(["--accounts", path_arg]);
        let output = run(&args);
        assert_eq!(output.status.code(), Some(2), "{marker}");
        let err = stderr(&output);
        assert!(
            err.starts_with(&format!(
                "{marker} status=error code=account.file_insecure "
            )),
            "{marker}: {err}"
        );
        assert_eq!(
            std::fs::read_to_string(&path).expect("read fixture"),
            original
        );
    }
}

#[test]
fn account_modes_reject_malformed_args_and_never_start_a_listener() {
    let dir = TempDir::new("args");
    let path = dir.join("accounts.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    let original = fixture_two_accounts();
    create_private(&path, original.as_bytes());

    // Missing --accounts.
    for (marker, args) in [
        ("SERVER_ACCOUNT_LIST", vec!["--account-list"]),
        ("SERVER_ACCOUNT_REMOVE", vec!["--account-remove", "Ada"]),
        (
            "SERVER_ACCOUNT_ROLE",
            vec!["--account-set-role", "Ada", "admin"],
        ),
    ] {
        let output = run(&args);
        assert_eq!(output.status.code(), Some(2), "{marker}");
        let err = stderr(&output);
        assert!(
            err.starts_with(&format!(
                "{marker} status=error code=account.path_required "
            )),
            "{marker}: {err}"
        );
    }

    // Unknown flags, equals spellings, dangling values, and a listener flag
    // are all strict usage errors: none may read the file or bind.
    let equals_accounts = format!("--accounts={path_arg}");
    let cases: [(&str, Vec<&str>, &str); 8] = [
        (
            "SERVER_ACCOUNT_LIST",
            vec!["--account-list", "--accounts", path_arg, "--bogus"],
            "account.argument_invalid",
        ),
        (
            "SERVER_ACCOUNT_LIST",
            vec!["--account-list", &equals_accounts],
            "account.argument_invalid",
        ),
        (
            "SERVER_ACCOUNT_LIST",
            vec!["--account-list", "--accounts", path_arg, "--listen", "0"],
            "account.argument_invalid",
        ),
        (
            "SERVER_ACCOUNT_REMOVE",
            vec!["--account-remove", "--accounts", path_arg],
            "account.argument_invalid",
        ),
        (
            "SERVER_ACCOUNT_REMOVE",
            vec!["--account-remove", "Ada", "--accounts", path_arg, "--bogus"],
            "account.argument_invalid",
        ),
        (
            "SERVER_ACCOUNT_REMOVE",
            vec!["--account-remove=Ada", "--accounts", path_arg],
            "account.argument_invalid",
        ),
        (
            "SERVER_ACCOUNT_ROLE",
            vec!["--account-set-role", "Ada", "--accounts", path_arg],
            "account.argument_invalid",
        ),
        (
            "SERVER_ACCOUNT_ROLE",
            vec![
                "--account-set-role",
                "Ada",
                "admin",
                "--accounts",
                path_arg,
                "--listen",
                "0",
            ],
            "account.argument_invalid",
        ),
    ];
    for (marker, args, code) in cases {
        let output = run(&args);
        assert_eq!(output.status.code(), Some(2), "{args:?}");
        let out = stdout(&output);
        assert!(!out.contains("SERVER_LISTEN"), "{args:?}: {out}");
        assert!(out.is_empty(), "{args:?}: {out}");
        let err = stderr(&output);
        assert!(
            err.starts_with(&format!("{marker} status=error code={code} ")),
            "{args:?}: {err}"
        );
    }

    // Two modes in one invocation are rejected instead of picking one.
    let conflict = run(&[
        "--account-list",
        "--account-remove",
        "Ada",
        "--accounts",
        path_arg,
    ]);
    assert_eq!(conflict.status.code(), Some(2));
    assert!(
        stderr(&conflict).contains("status=error code=account.argument_invalid "),
        "{}",
        stderr(&conflict)
    );
    assert_eq!(
        std::fs::read_to_string(&path).expect("read fixture"),
        original,
        "rejected arguments never rewrite the file"
    );
}

#[test]
fn existing_account_add_still_provisions_and_works_with_the_new_modes() {
    let dir = TempDir::new("add");
    let path = dir.join("accounts.json");
    let path_arg = path.to_str().expect("utf-8 temp path");

    let added = Command::new(env!("CARGO_BIN_EXE_townsmith-server"))
        .args(["--account-add", "Alice", "--accounts", path_arg])
        .env("TOWNSMITH_ACCOUNT_PASSWORD", "correct horse battery staple")
        .output()
        .expect("run townsmith-server");
    assert!(added.status.success(), "{}", stderr(&added));
    assert!(
        stdout(&added).starts_with("SERVER_ACCOUNT_ADD account_id=local:"),
        "{}",
        stdout(&added)
    );
    assert_private_file(&path);
    assert_no_tmp(&path);

    let listed = run(&["--account-list", "--accounts", path_arg]);
    assert!(listed.status.success(), "{}", stderr(&listed));
    let text = stdout(&listed);
    assert_no_secrets(&text);
    assert!(text.contains(r#"name="Alice" role=mayor"#), "{text}");

    let promoted = run(&[
        "--account-set-role",
        "Alice",
        "admin",
        "--accounts",
        path_arg,
    ]);
    assert!(promoted.status.success(), "{}", stderr(&promoted));
    assert!(stdout(&promoted).contains("role=admin previous=mayor changed=1 "));

    let listed = run(&["--account-list", "--accounts", path_arg]);
    assert!(listed.status.success(), "{}", stderr(&listed));
    let text = stdout(&listed);
    assert_no_secrets(&text);
    assert!(text.contains(r#"name="Alice" role=admin"#), "{text}");

    let removed = run(&["--account-remove", "Alice", "--accounts", path_arg]);
    assert!(removed.status.success(), "{}", stderr(&removed));
    assert!(stdout(&removed).contains("accounts=0"));
}

#[test]
fn account_add_default_and_explicit_mayor_match_and_omit_role() {
    let dir = TempDir::new("add-mayor");
    let default_path = dir.join("default.json");
    let explicit_path = dir.join("explicit.json");
    let default_arg = default_path.to_str().expect("utf-8 temp path");
    let explicit_arg = explicit_path.to_str().expect("utf-8 temp path");
    let password = "correct horse battery staple";

    let default = run_with_password(
        &["--account-add", "Alice", "--accounts", default_arg],
        password,
    );
    assert!(default.status.success(), "{}", stderr(&default));
    assert!(stderr(&default).is_empty());
    let explicit = run_with_password(
        &[
            "--account-add",
            "Alice",
            "--accounts",
            explicit_arg,
            "--role",
            "mayor",
        ],
        password,
    );
    assert!(explicit.status.success(), "{}", stderr(&explicit));
    assert!(stderr(&explicit).is_empty());

    let default_marker = stdout(&default);
    let explicit_marker = stdout(&explicit);
    for text in [&default_marker, &explicit_marker] {
        assert_no_secrets(text);
        assert!(!text.contains(password), "password leaked: {text}");
        assert!(!text.contains("argon2id"), "hash leaked: {text}");
        assert!(
            text.starts_with("SERVER_ACCOUNT_ADD account_id=local:"),
            "{text}"
        );
        assert!(
            text.contains(" name=Alice accounts=1 status=ok path="),
            "{text}"
        );
    }
    let default_id = default_marker
        .split_whitespace()
        .nth(1)
        .and_then(|part| part.strip_prefix("account_id="))
        .expect("default account_id");
    let explicit_id = explicit_marker
        .split_whitespace()
        .nth(1)
        .and_then(|part| part.strip_prefix("account_id="))
        .expect("explicit account_id");
    assert_eq!(default_id, explicit_id);
    assert!(default_marker
        .trim_end()
        .ends_with(&format!("path={default_arg}")));
    assert!(explicit_marker
        .trim_end()
        .ends_with(&format!("path={explicit_arg}")));
    assert_private_file(&default_path);
    assert_private_file(&explicit_path);
    assert_no_tmp(&default_path);
    assert_no_tmp(&explicit_path);

    let default_file = std::fs::read_to_string(&default_path).expect("read default");
    let explicit_file = std::fs::read_to_string(&explicit_path).expect("read explicit");
    assert!(
        !default_file.contains("\"role\""),
        "default mayor must omit the role field: {default_file}"
    );
    assert!(
        !explicit_file.contains("\"role\""),
        "explicit mayor must omit the role field: {explicit_file}"
    );
    let default_value: serde_json::Value =
        serde_json::from_str(&default_file).expect("default JSON");
    let explicit_value: serde_json::Value =
        serde_json::from_str(&explicit_file).expect("explicit JSON");
    for value in [&default_value, &explicit_value] {
        assert_eq!(value["format_version"], 1);
        let accounts = value["accounts"].as_array().expect("accounts array");
        assert_eq!(accounts.len(), 1);
        assert_eq!(accounts[0]["account_id"], default_id);
        assert_eq!(accounts[0]["display_name"], "Alice");
        assert_eq!(accounts[0]["disabled"], false);
        assert_eq!(accounts[0].as_object().expect("record").len(), 5);
        let hash = accounts[0]["argon2id_hash"].as_str().expect("hash");
        assert!(hash.starts_with("$argon2id$"), "valid PHC: {hash}");
    }
    // Salts and wall-clock created_at are intentionally fresh per invocation;
    // apart from those two varying fields the serialized files are identical,
    // confirming explicit --role mayor does not add or reorder any field.
    let normalize = |text: &str, value: &serde_json::Value| {
        let hash = value["accounts"][0]["argon2id_hash"]
            .as_str()
            .expect("hash");
        let created = value["accounts"][0]["created_at"]
            .as_u64()
            .expect("created_at");
        text.replace(hash, "<hash>")
            .replace(&created.to_string(), "<created_at>")
    };
    assert_eq!(
        normalize(&default_file, &default_value),
        normalize(&explicit_file, &explicit_value)
    );

    let listed = run(&["--account-list", "--accounts", default_arg]);
    assert!(listed.status.success(), "{}", stderr(&listed));
    assert!(stdout(&listed).contains(r#"name="Alice" role=mayor"#));
    let listed = run(&["--account-list", "--accounts", explicit_arg]);
    assert!(listed.status.success(), "{}", stderr(&listed));
    assert!(stdout(&listed).contains(r#"name="Alice" role=mayor"#));
}

#[test]
fn account_add_role_persists_viewer_and_admin_for_list_and_startup() {
    let dir = TempDir::new("add-role");
    let path = dir.join("accounts.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    let password = "viewer-admin-password";

    let alice = run_with_password(
        &["--account-add", "Alice", "--accounts", path_arg],
        password,
    );
    assert!(alice.status.success(), "{}", stderr(&alice));
    assert!(stdout(&alice).contains(" accounts=1 "));
    assert_private_file(&path);
    assert_no_tmp(&path);

    let bob = run_with_password(
        &[
            "--account-add",
            "Bob",
            "--role",
            "viewer",
            "--accounts",
            path_arg,
        ],
        password,
    );
    assert!(bob.status.success(), "{}", stderr(&bob));
    assert!(stdout(&bob).contains(" name=Bob accounts=2 status=ok "));
    assert_private_file(&path);
    assert_no_tmp(&path);

    let carol = run_with_password(
        &[
            "--account-add",
            "Carol",
            "--accounts",
            path_arg,
            "--role",
            "admin",
        ],
        password,
    );
    assert!(carol.status.success(), "{}", stderr(&carol));
    let carol_marker = stdout(&carol);
    assert!(carol_marker.contains(" name=Carol accounts=3 status=ok "));
    assert_no_secrets(&carol_marker);
    assert!(!carol_marker.contains(password));
    assert!(!carol_marker.contains("argon2id"));
    assert_private_file(&path);
    assert_no_tmp(&path);

    let file = std::fs::read_to_string(&path).expect("read accounts");
    assert!(!file.contains(password), "password never persisted");
    let value: serde_json::Value = serde_json::from_str(&file).expect("valid JSON");
    assert_eq!(value["format_version"], 1);
    let accounts = value["accounts"].as_array().expect("accounts array");
    assert_eq!(accounts.len(), 3);
    let row = |name: &str| {
        accounts
            .iter()
            .find(|row| row["display_name"] == name)
            .unwrap_or_else(|| panic!("account {name} exists"))
    };
    assert!(!row("Alice")
        .as_object()
        .expect("record")
        .contains_key("role"));
    assert_eq!(row("Bob")["role"], "viewer");
    assert_eq!(row("Carol")["role"], "admin");
    let bob_id = row("Bob")["account_id"]
        .as_str()
        .expect("bob id")
        .to_owned();
    let carol_id = row("Carol")["account_id"]
        .as_str()
        .expect("carol id")
        .to_owned();
    let alice_id = row("Alice")["account_id"]
        .as_str()
        .expect("alice id")
        .to_owned();

    let listed = run(&["--account-list", "--accounts", path_arg]);
    assert!(listed.status.success(), "{}", stderr(&listed));
    let text = stdout(&listed);
    assert_no_secrets(&text);
    assert!(text.contains(&format!(
        r#"ACCOUNT account_id={alice_id} name="Alice" role=mayor"#
    )));
    assert!(text.contains(&format!(
        r#"ACCOUNT account_id={bob_id} name="Bob" role=viewer"#
    )));
    assert!(text.contains(&format!(
        r#"ACCOUNT account_id={carol_id} name="Carol" role=admin"#
    )));
    assert!(text.contains(&format!(
        "SERVER_ACCOUNT_LIST status=ok accounts=3 roles=viewer:1 mayor:1 admin:1 path={path_arg}"
    )));
    assert_eq!(
        std::fs::read_to_string(&path).expect("read after list"),
        file,
        "list stays read-only"
    );

    let json = run(&["--account-list", "--accounts", path_arg, "--json"]);
    assert!(json.status.success(), "{}", stderr(&json));
    assert_no_secrets(&stdout(&json));
    let listed_value: serde_json::Value =
        serde_json::from_str(&stdout(&json)).expect("valid list JSON");
    assert_eq!(listed_value["status"], "ok");
    assert_eq!(listed_value["count"], 3);
    let json_row = |name: &str| {
        listed_value["accounts"]
            .as_array()
            .expect("accounts")
            .iter()
            .find(|row| row["name"] == name)
            .unwrap_or_else(|| panic!("JSON account {name} exists"))
    };
    assert_eq!(json_row("Alice")["role"], "mayor");
    assert_eq!(json_row("Bob")["role"], "viewer");
    assert_eq!(json_row("Carol")["role"], "admin");

    let startup = run(&["--accounts", path_arg]);
    assert!(startup.status.success(), "{}", stderr(&startup));
    let startup_text = stdout(&startup);
    assert_eq!(
        startup_text.trim_end(),
        "SERVER_ACCOUNTS accounts=3 roles=viewer:1 mayor:1 admin:1 status=ok"
    );
    assert!(!startup_text.contains("SERVER_LISTEN"));

    let changed = run(&["--account-set-role", "Bob", "admin", "--accounts", path_arg]);
    assert!(changed.status.success(), "{}", stderr(&changed));
    assert!(stdout(&changed).contains("role=admin previous=viewer changed=1 "));
    let startup = run(&["--accounts", path_arg]);
    assert!(startup.status.success(), "{}", stderr(&startup));
    assert_eq!(
        stdout(&startup).trim_end(),
        "SERVER_ACCOUNTS accounts=3 roles=viewer:0 mayor:1 admin:2 status=ok"
    );
}

#[test]
fn server_role_option_is_not_claimed_by_account_add() {
    // Serving's own `--role ROLE` flag predates the offline account-add option
    // and must keep working when --account-add is absent.
    let dir = TempDir::new("server-role-option");
    let path = dir.join("accounts.json");
    create_private(&path, fixture_two_accounts().as_bytes());
    let path_arg = path.to_string_lossy().into_owned();
    let output = run(&["--accounts", &path_arg, "--role", "viewer"]);
    assert_eq!(output.status.code(), Some(0), "{}", stderr(&output));
    let out = stdout(&output);
    assert!(out.starts_with("SERVER_ACCOUNTS accounts=2 "), "{out}");
    assert!(out.contains("status=ok"), "{out}");
    assert!(!out.contains("account.role_invalid"), "{out}");
    assert!(
        !stderr(&output).contains("account.argument_invalid"),
        "{}",
        stderr(&output)
    );
}

#[test]
fn account_add_role_rejections_are_strict_and_never_mutate() {
    let dir = TempDir::new("add-role-errors");
    let path = dir.join("accounts.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    let original = fixture_two_accounts();
    create_private(&path, original.as_bytes());
    let password = "strict-role-password";

    let missing_role_value = vec!["--account-add", "New", "--accounts", path_arg, "--role"];
    let duplicate_role = vec![
        "--account-add",
        "New",
        "--accounts",
        path_arg,
        "--role",
        "viewer",
        "--role",
        "admin",
    ];
    let equals_role = vec![
        "--account-add",
        "New",
        "--role=admin",
        "--accounts",
        path_arg,
    ];
    let bad_role = vec![
        "--account-add",
        "New",
        "--accounts",
        path_arg,
        "--role",
        "Admin",
    ];
    let unknown_role = vec![
        "--account-add",
        "New",
        "--accounts",
        path_arg,
        "--role",
        "owner",
    ];
    let empty_role = vec!["--account-add", "New", "--accounts", path_arg, "--role", ""];
    let padded_role = vec![
        "--account-add",
        "New",
        "--accounts",
        path_arg,
        "--role",
        " mayor",
    ];
    let unknown_flag = vec![
        "--account-add",
        "New",
        "--accounts",
        path_arg,
        "--role",
        "viewer",
        "--bogus",
    ];
    let listen_flag = vec![
        "--account-add",
        "New",
        "--accounts",
        path_arg,
        "--role",
        "viewer",
        "--listen",
        "0",
    ];
    let equals_accounts_arg = format!("--accounts={path_arg}");
    let equals_accounts = vec![
        "--account-add",
        "New",
        equals_accounts_arg.as_str(),
        "--role",
        "viewer",
    ];
    let duplicate_account_add = vec![
        "--account-add",
        "New",
        "--account-add",
        "Other",
        "--accounts",
        path_arg,
        "--role",
        "viewer",
    ];
    let cases: [(&[&str], &str); 11] = [
        (&missing_role_value, "account.argument_invalid"),
        (&duplicate_role, "account.argument_invalid"),
        (&equals_role, "account.argument_invalid"),
        (&bad_role, "account.role_invalid"),
        (&unknown_role, "account.role_invalid"),
        (&empty_role, "account.role_invalid"),
        (&padded_role, "account.role_invalid"),
        (&unknown_flag, "account.argument_invalid"),
        (&listen_flag, "account.argument_invalid"),
        (&equals_accounts, "account.argument_invalid"),
        (&duplicate_account_add, "account.argument_invalid"),
    ];
    for (args, expected_code) in cases {
        let output = run_with_password(args, password);
        assert_eq!(
            output.status.code(),
            Some(2),
            "{args:?}: {}",
            stderr(&output)
        );
        let out = stdout(&output);
        assert!(out.is_empty(), "{args:?}: unexpected stdout {out:?}");
        assert!(!out.contains("SERVER_LISTEN"));
        let err = stderr(&output);
        assert!(
            err.starts_with(&format!(
                "SERVER_ACCOUNT_ADD status=error code={expected_code} "
            )),
            "{args:?}: {err}"
        );
        assert!(!err.contains(password), "{args:?}: password leaked: {err}");
        assert!(!err.contains("argon2id"), "{args:?}: hash leaked: {err}");
        assert_eq!(
            std::fs::read_to_string(&path).expect("read fixture"),
            original,
            "rejected {args:?} must not rewrite the file"
        );
        assert_no_tmp(&path);
        assert_private_file(&path);
    }

    let missing_accounts = ["--account-add", "New", "--role", "viewer"];
    let output = run_with_password(&missing_accounts, password);
    assert_eq!(output.status.code(), Some(2));
    assert!(stdout(&output).is_empty());
    let err = stderr(&output);
    assert!(
        err.starts_with("SERVER_ACCOUNT_ADD status=error code=account.path_required "),
        "{err}"
    );

    for (args, marker) in [
        (
            vec![
                "--account-add",
                "New",
                "--accounts",
                path_arg,
                "--role",
                "viewer",
                "--account-list",
            ],
            "SERVER_ACCOUNT_LIST",
        ),
        (
            vec![
                "--account-add",
                "New",
                "--accounts",
                path_arg,
                "--role",
                "viewer",
                "--account-remove",
                "Ada",
            ],
            "SERVER_ACCOUNT_REMOVE",
        ),
    ] {
        let output = run_with_password(&args, password);
        assert_eq!(output.status.code(), Some(2), "{args:?}");
        assert!(stdout(&output).is_empty(), "{args:?}");
        let err = stderr(&output);
        assert!(
            err.starts_with(&format!(
                "{marker} status=error code=account.argument_invalid "
            )),
            "{args:?}: {err}"
        );
        assert_eq!(
            std::fs::read_to_string(&path).expect("read fixture"),
            original,
            "mixed modes {args:?} must not rewrite the file"
        );
        assert_no_tmp(&path);
    }

    // Role and flag validation run before the password variable is read.
    let output = run_without_password(&[
        "--account-add",
        "New",
        "--accounts",
        path_arg,
        "--role",
        "owner",
    ]);
    assert_eq!(output.status.code(), Some(2));
    assert!(
        stderr(&output).starts_with("SERVER_ACCOUNT_ADD status=error code=account.role_invalid ")
    );

    let output = run_without_password(&[
        "--account-add",
        "New",
        "--accounts",
        path_arg,
        "--role",
        "viewer",
    ]);
    assert_eq!(output.status.code(), Some(2));
    assert!(stderr(&output)
        .starts_with("SERVER_ACCOUNT_ADD status=error code=account.password_missing "));
    assert_eq!(
        std::fs::read_to_string(&path).expect("read fixture"),
        original
    );

    // A rejected role against a missing file creates nothing.
    let missing_path = dir.join("missing.json");
    let missing_arg = missing_path.to_str().expect("utf-8 temp path");
    let output = run_with_password(
        &[
            "--account-add",
            "New",
            "--accounts",
            missing_arg,
            "--role",
            "Owner",
        ],
        password,
    );
    assert_eq!(output.status.code(), Some(2));
    assert!(stdout(&output).is_empty());
    assert!(
        stderr(&output).starts_with("SERVER_ACCOUNT_ADD status=error code=account.role_invalid ")
    );
    assert!(
        !missing_path.exists(),
        "rejected add must not create a file"
    );
    assert_no_tmp(&missing_path);
}

#[test]
fn account_add_json_success_fields_are_stable_deterministic_and_secret_free() {
    let dir = TempDir::new("add-json");
    let path = dir.join("accounts.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    let password = "json-success-password";

    let added = run_with_password(
        &["--account-add", "Alice", "--accounts", path_arg, "--json"],
        password,
    );
    assert!(added.status.success(), "{}", stderr(&added));
    assert!(stderr(&added).is_empty(), "{}", stderr(&added));
    let text = stdout(&added);
    assert_no_secrets(&text);
    assert!(!text.contains(password), "password leaked: {text}");
    assert!(!text.contains("argon2"), "hash leaked: {text}");
    let value = json_stdout(&added);
    let object = value.as_object().expect("success object");
    assert_eq!(object.len(), 6, "stable JSON keys only: {value}");
    for key in ["status", "account_id", "name", "role", "accounts", "path"] {
        assert!(object.contains_key(key), "missing key {key}: {value}");
    }
    assert_eq!(value["status"], "ok");
    assert_eq!(value["name"], "Alice");
    assert_eq!(value["role"], "mayor");
    assert_eq!(value["accounts"], 1);
    assert_eq!(value["path"], path_arg);
    let account_id = value["account_id"].as_str().expect("account id").to_owned();
    assert!(account_id.starts_with("local:"), "{account_id}");
    let expected = format!(
        r#"{{"status":"ok","account_id":"{account_id}","name":"Alice","role":"mayor","accounts":1,"path":{}}}"#,
        serde_json::to_string(path_arg).expect("path JSON")
    );
    assert_eq!(text, format!("{expected}\n"), "compact stable key order");
    assert_private_file(&path);
    assert_no_tmp(&path);

    let file = std::fs::read_to_string(&path).expect("read accounts");
    assert!(!file.contains(password), "password never persisted");
    let file_value: serde_json::Value = serde_json::from_str(&file).expect("valid file JSON");
    let hash = file_value["accounts"][0]["argon2id_hash"]
        .as_str()
        .expect("stored hash");
    assert!(!text.contains(hash), "stored hash leaked: {text}");
    assert!(
        !file_value["accounts"][0]
            .as_object()
            .expect("record")
            .contains_key("role"),
        "default mayor keeps the role field omitted: {file}"
    );

    // The same name in a fresh file gets the same id and non-path fields;
    // `--json` works before flags too.
    let other = dir.join("other.json");
    let other_arg = other.to_str().expect("utf-8 temp path");
    let repeat = run_with_password(
        &["--json", "--account-add", "Alice", "--accounts", other_arg],
        password,
    );
    assert!(repeat.status.success(), "{}", stderr(&repeat));
    assert!(stderr(&repeat).is_empty(), "{}", stderr(&repeat));
    let repeat_text = stdout(&repeat);
    assert_no_secrets(&repeat_text);
    let repeat_value = json_stdout(&repeat);
    assert_eq!(repeat_value["account_id"], account_id);
    assert_eq!(repeat_value["role"], "mayor");
    let repeat_expected = format!(
        r#"{{"status":"ok","account_id":"{account_id}","name":"Alice","role":"mayor","accounts":1,"path":{}}}"#,
        serde_json::to_string(other_arg).expect("path JSON")
    );
    assert_eq!(repeat_text, format!("{repeat_expected}\n"));

    let bob = run_with_password(
        &[
            "--account-add",
            "Bob",
            "--accounts",
            path_arg,
            "--role",
            "viewer",
            "--json",
        ],
        password,
    );
    assert!(bob.status.success(), "{}", stderr(&bob));
    let bob_text = stdout(&bob);
    assert_no_secrets(&bob_text);
    assert!(!bob_text.contains(password));
    let bob_value = json_stdout(&bob);
    assert_eq!(bob_value["status"], "ok");
    assert_eq!(bob_value["name"], "Bob");
    assert_eq!(bob_value["role"], "viewer");
    assert_eq!(bob_value["accounts"], 2);
    assert_eq!(bob_value["path"], path_arg);

    let carol = run_with_password(
        &[
            "--account-add",
            "Carol",
            "--role",
            "admin",
            "--accounts",
            path_arg,
            "--json",
        ],
        password,
    );
    assert!(carol.status.success(), "{}", stderr(&carol));
    let carol_text = stdout(&carol);
    assert_no_secrets(&carol_text);
    let carol_value = json_stdout(&carol);
    assert_eq!(carol_value["role"], "admin");
    assert_eq!(carol_value["accounts"], 3);
    let carol_id = carol_value["account_id"].as_str().expect("carol id");
    assert_eq!(
        carol_text,
        format!(
            r#"{{"status":"ok","account_id":"{carol_id}","name":"Carol","role":"admin","accounts":3,"path":{}}}"#,
            serde_json::to_string(path_arg).expect("path JSON")
        ) + "\n"
    );
    assert_private_file(&path);
    assert_no_tmp(&path);

    let listed = run(&["--account-list", "--accounts", path_arg, "--json"]);
    assert!(listed.status.success(), "{}", stderr(&listed));
    let listed_value = json_stdout(&listed);
    assert_eq!(listed_value["count"], 3);
    let listed_role = |name: &str| {
        listed_value["accounts"]
            .as_array()
            .expect("accounts array")
            .iter()
            .find(|row| row["name"] == name)
            .unwrap_or_else(|| panic!("listed account {name} exists"))
            .get("role")
            .and_then(|role| role.as_str())
            .expect("role")
            .to_owned()
    };
    assert_eq!(listed_role("Alice"), "mayor");
    assert_eq!(listed_role("Bob"), "viewer");
    assert_eq!(listed_role("Carol"), "admin");
}

#[test]
fn account_add_json_role_defaults_and_explicit_roles_persist() {
    let dir = TempDir::new("add-json-roles");
    let password = "json-role-password";
    let cases: [(&str, Option<&str>, &str, bool); 4] = [
        ("Default", None, "mayor", false),
        ("ExplicitMayor", Some("mayor"), "mayor", false),
        ("Viewer", Some("viewer"), "viewer", true),
        ("Admin", Some("admin"), "admin", true),
    ];
    for (name, role_arg, expected_role, expects_role_field) in cases {
        let path = dir.join(&format!("{name}.json"));
        let path_arg = path.to_str().expect("utf-8 temp path");
        let mut args = vec!["--account-add", name, "--accounts", path_arg];
        if let Some(role) = role_arg {
            args.extend(["--role", role]);
        }
        args.push("--json");
        let output = run_with_password(&args, password);
        assert!(output.status.success(), "{name}: {}", stderr(&output));
        assert!(stderr(&output).is_empty(), "{name}: {}", stderr(&output));
        let text = stdout(&output);
        assert_no_secrets(&text);
        assert!(!text.contains(password), "{name}: {text}");
        let value = json_stdout(&output);
        assert_eq!(value["status"], "ok", "{name}");
        assert_eq!(value["name"], name, "{name}");
        assert_eq!(value["role"], expected_role, "{name}");
        assert_eq!(value["accounts"], 1, "{name}");
        assert_eq!(value["path"], path_arg, "{name}");
        assert_eq!(value.as_object().expect("object").len(), 6, "{name}");
        assert_private_file(&path);
        assert_no_tmp(&path);

        let file = std::fs::read_to_string(&path).expect("read accounts");
        assert!(!file.contains(password), "{name}: password persisted");
        let file_value: serde_json::Value = serde_json::from_str(&file).expect("valid file JSON");
        let record = file_value["accounts"][0].as_object().expect("record");
        if expects_role_field {
            assert_eq!(
                record.get("role").and_then(|r| r.as_str()),
                Some(expected_role)
            );
        } else {
            assert!(
                !record.contains_key("role"),
                "{name}: mayor must omit role field: {file}"
            );
        }

        let listed = run(&["--account-list", "--accounts", path_arg, "--json"]);
        assert!(listed.status.success(), "{name}: {}", stderr(&listed));
        let listed_value = json_stdout(&listed);
        assert_eq!(listed_value["accounts"][0]["role"], expected_role, "{name}");
    }

    // Invalid role spellings still exit 2 and emit bounded JSON when requested.
    let path = dir.join("bad-role.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    for role in ["Admin", "ADMIN", " mayor", "owner", ""] {
        let output = run_with_password(
            &[
                "--account-add",
                "New",
                "--accounts",
                path_arg,
                "--role",
                role,
                "--json",
            ],
            password,
        );
        let err = stderr(&output);
        assert!(
            err.starts_with("SERVER_ACCOUNT_ADD status=error code=account.role_invalid "),
            "role {role:?}: {err}"
        );
        let value = assert_json_error(&output, "account.role_invalid");
        assert!(!value["error"].as_str().expect("error").contains(password));
        assert!(!path.exists(), "role {role:?} must not create a file");
    }
}

#[test]
fn account_add_json_errors_are_bounded_and_preserve_codes() {
    let dir = TempDir::new("add-json-errors");
    let path = dir.join("accounts.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    let original = fixture_two_accounts();
    create_private(&path, original.as_bytes());
    let password = "json-error-password";

    // Missing password variable.
    let missing = run_without_password(&["--account-add", "New", "--accounts", path_arg, "--json"]);
    assert!(stderr(&missing)
        .starts_with("SERVER_ACCOUNT_ADD status=error code=account.password_missing "));
    assert_json_error(&missing, "account.password_missing");
    assert_eq!(std::fs::read_to_string(&path).expect("read"), original);

    // Duplicate logical name.
    let duplicate = run_with_password(
        &["--account-add", "Ada", "--accounts", path_arg, "--json"],
        password,
    );
    assert!(
        stderr(&duplicate).starts_with("SERVER_ACCOUNT_ADD status=error code=account.duplicate ")
    );
    assert_json_error(&duplicate, "account.duplicate");
    assert_eq!(std::fs::read_to_string(&path).expect("read"), original);

    // Corrupt existing store.
    let corrupt = dir.join("corrupt.json");
    let corrupt_arg = corrupt.to_str().expect("utf-8 temp path");
    create_private(&corrupt, b"{not json");
    let invalid = run_with_password(
        &["--account-add", "New", "--accounts", corrupt_arg, "--json"],
        password,
    );
    assert!(
        stderr(&invalid).starts_with("SERVER_ACCOUNT_ADD status=error code=account.file_invalid ")
    );
    assert_json_error(&invalid, "account.file_invalid");
    assert_eq!(
        std::fs::read_to_string(&corrupt).expect("read corrupt"),
        "{not json"
    );
    assert_no_tmp(&corrupt);

    // An oversized unexpected argument is bounded to 512 characters in JSON,
    // while the human stderr marker keeps the original text.
    let huge = "x".repeat(700);
    let bounded = run_with_password(
        &[
            "--account-add",
            "New",
            "--accounts",
            path_arg,
            "--json",
            &huge,
        ],
        password,
    );
    let bounded_err = stderr(&bounded);
    assert!(
        bounded_err.starts_with("SERVER_ACCOUNT_ADD status=error code=account.argument_invalid "),
        "{bounded_err}"
    );
    assert!(
        bounded_err.contains(&huge),
        "stderr keeps the full operator message"
    );
    let value = assert_json_error(&bounded, "account.argument_invalid");
    let error = value["error"].as_str().expect("error text");
    assert_eq!(error.chars().count(), 512, "{error}");
    assert!(error.ends_with("..."), "{error}");
    assert_eq!(std::fs::read_to_string(&path).expect("read"), original);

    // Oversized missing password-env diagnostic is bounded too.
    let huge_env = "E".repeat(700);
    let missing_env = run_with_password(
        &[
            "--account-add",
            "New",
            "--accounts",
            path_arg,
            "--account-password-env",
            &huge_env,
            "--json",
        ],
        password,
    );
    assert!(stderr(&missing_env)
        .starts_with("SERVER_ACCOUNT_ADD status=error code=account.password_missing "));
    let value = assert_json_error(&missing_env, "account.password_missing");
    let error = value["error"].as_str().expect("error text");
    assert_eq!(error.chars().count(), 512, "{error}");
    assert!(error.ends_with("..."), "{error}");
    assert_eq!(std::fs::read_to_string(&path).expect("read"), original);
    assert_no_tmp(&path);
}

#[test]
fn account_add_json_strict_flags_and_mode_isolation() {
    let dir = TempDir::new("add-json-strict");
    let path = dir.join("accounts.json");
    let path_arg = path.to_str().expect("utf-8 temp path");
    let original = fixture_two_accounts();
    create_private(&path, original.as_bytes());
    let password = "json-strict-password";
    let equals_accounts = format!("--accounts={path_arg}");

    let duplicate_json = run_with_password(
        &[
            "--account-add",
            "New",
            "--accounts",
            path_arg,
            "--json",
            "--json",
        ],
        password,
    );
    assert_json_error(&duplicate_json, "account.argument_invalid");

    let cases: [(&[&str], &str); 6] = [
        (
            &[
                "--account-add",
                "New",
                "--accounts",
                path_arg,
                "--json",
                "--bogus",
            ],
            "account.argument_invalid",
        ),
        (
            &[
                "--account-add",
                "New",
                "--accounts",
                path_arg,
                "--json",
                "--role",
            ],
            "account.argument_invalid",
        ),
        (
            &[
                "--account-add",
                "New",
                "--accounts",
                path_arg,
                "--role",
                "viewer",
                "--role",
                "admin",
                "--json",
            ],
            "account.argument_invalid",
        ),
        (
            &["--account-add", "New", &equals_accounts, "--json"],
            "account.argument_invalid",
        ),
        (
            &["--account-add=New", "--accounts", path_arg, "--json"],
            "account.argument_invalid",
        ),
        (
            &[
                "--account-add",
                "New",
                "--accounts",
                path_arg,
                "garbage",
                "--json",
            ],
            "account.argument_invalid",
        ),
    ];
    for (args, code) in cases {
        let output = run_with_password(args, password);
        let err = stderr(&output);
        assert!(
            err.starts_with(&format!("SERVER_ACCOUNT_ADD status=error code={code} ")),
            "{args:?}: {err}"
        );
        assert_json_error(&output, code);
        assert_eq!(
            std::fs::read_to_string(&path).expect("read fixture"),
            original,
            "{args:?} must not rewrite the file"
        );
        assert_no_tmp(&path);
    }

    // Invalid JSON role names keep `account.role_invalid` and still emit JSON.
    let bad_role = run_with_password(
        &[
            "--account-add",
            "New",
            "--accounts",
            path_arg,
            "--role",
            "Owner",
            "--json",
        ],
        password,
    );
    assert_json_error(&bad_role, "account.role_invalid");

    // `--json=VALUE` is rejected without a JSON object because `--json` was
    // not requested as a valid presence flag.
    for args in [
        vec!["--account-add", "New", "--accounts", path_arg, "--json=1"],
        vec!["--account-add", "New", "--accounts", path_arg, "--json="],
        vec![
            "--account-add",
            "New",
            "--accounts",
            path_arg,
            "--json=true",
        ],
    ] {
        let output = run_with_password(&args, password);
        assert_eq!(output.status.code(), Some(2), "{args:?}");
        assert!(stdout(&output).is_empty(), "{args:?}: {}", stdout(&output));
        let err = stderr(&output);
        assert!(
            err.starts_with("SERVER_ACCOUNT_ADD status=error code=account.argument_invalid "),
            "{args:?}: {err}"
        );
        assert_eq!(
            std::fs::read_to_string(&path).expect("read fixture"),
            original,
            "{args:?} must not rewrite the file"
        );
    }

    // Serving's `--role ROLE` and absence of `--account-add` are unchanged:
    // `--json` belongs only to the offline account mode that typed it.
    let serving = run(&["--accounts", path_arg, "--role", "viewer"]);
    assert_eq!(serving.status.code(), Some(0), "{}", stderr(&serving));
    let serving_text = stdout(&serving);
    assert!(
        serving_text.starts_with("SERVER_ACCOUNTS accounts=2 "),
        "{serving_text}"
    );
    assert!(
        !serving_text.contains("SERVER_ACCOUNT_ADD"),
        "{serving_text}"
    );
    assert!(!serving_text.contains("SERVER_LISTEN"), "{serving_text}");
}

#[test]
fn account_add_text_output_stays_byte_for_byte_unchanged_without_json() {
    let dir = TempDir::new("add-text-pinned");
    let default_path = dir.join("default.json");
    let role_path = dir.join("role.json");
    let explicit_path = dir.join("explicit.json");
    let default_arg = default_path.to_str().expect("utf-8 temp path");
    let role_arg = role_path.to_str().expect("utf-8 temp path");
    let explicit_arg = explicit_path.to_str().expect("utf-8 temp path");
    let password = "text-pinned-password";

    let default = run_with_password(
        &["--account-add", "Alice", "--accounts", default_arg],
        password,
    );
    assert!(default.status.success(), "{}", stderr(&default));
    assert!(stderr(&default).is_empty());
    let text = stdout(&default);
    assert_no_secrets(&text);
    assert!(!text.contains(password));
    assert!(!text.contains('{'), "text mode is not JSON: {text}");
    let fields: Vec<&str> = text.trim_end().split(' ').collect();
    assert_eq!(fields.len(), 6, "{text}");
    assert_eq!(fields[0], "SERVER_ACCOUNT_ADD");
    assert!(fields[1].starts_with("account_id=local:"), "{text}");
    assert_eq!(fields[2], "name=Alice");
    assert_eq!(fields[3], "accounts=1");
    assert_eq!(fields[4], "status=ok");
    assert_eq!(fields[5], format!("path={default_arg}"));
    assert_eq!(
        text,
        format!("{}\n", text.trim_end()),
        "single text line only"
    );
    let default_id = fields[1];

    let explicit = run_with_password(
        &[
            "--account-add",
            "Alice",
            "--accounts",
            explicit_arg,
            "--role",
            "mayor",
        ],
        password,
    );
    assert!(explicit.status.success(), "{}", stderr(&explicit));
    assert!(stderr(&explicit).is_empty());
    let explicit_text = stdout(&explicit);
    assert_eq!(
        explicit_text,
        format!(
            "SERVER_ACCOUNT_ADD {default_id} name=Alice accounts=1 status=ok path={explicit_arg}\n"
        ),
        "no --json keeps the legacy text marker exactly"
    );

    let viewer = run_with_password(
        &[
            "--account-add",
            "Bob",
            "--accounts",
            role_arg,
            "--role",
            "viewer",
        ],
        password,
    );
    assert!(viewer.status.success(), "{}", stderr(&viewer));
    let viewer_text = stdout(&viewer);
    assert_no_secrets(&viewer_text);
    assert!(
        viewer_text.starts_with("SERVER_ACCOUNT_ADD account_id=local:"),
        "{viewer_text}"
    );
    assert!(
        viewer_text.contains(" name=Bob accounts=1 status=ok "),
        "{viewer_text}"
    );
    assert!(
        viewer_text
            .trim_end()
            .ends_with(&format!("path={role_arg}")),
        "{viewer_text}"
    );
    assert!(
        viewer_text
            .trim_end()
            .split(' ')
            .all(|field| !field.starts_with("role=")),
        "text marker still omits a role field: {viewer_text}"
    );
    assert!(!viewer_text.contains("role=viewer"), "{viewer_text}");
    assert_private_file(&default_path);
    assert_private_file(&role_path);
    assert_no_tmp(&default_path);
    assert_no_tmp(&role_path);
}
