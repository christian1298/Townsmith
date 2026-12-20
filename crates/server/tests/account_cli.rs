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
