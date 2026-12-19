//! CLI-level tests for `townsmith-content save diff`.
//!
//! Every fixture is local and deterministic. The tests assert process exit
//! codes, stable `SAVE_DIFF` markers and JSON fields, bounded output, and that
//! comparing never modifies either input or creates files beside them.

use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicU64, Ordering};

use serde_json::{json, Value};
use townsmith_server::save::MAX_SAVE_BYTES;

static NEXT_DIR: AtomicU64 = AtomicU64::new(0);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-content-diff-{label}-{}-{}",
            std::process::id(),
            NEXT_DIR.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).expect("create temp dir");
        Self(path)
    }

    fn join(&self, name: &str) -> PathBuf {
        self.0.join(name)
    }

    fn write(&self, name: &str, contents: &str) -> PathBuf {
        let path = self.join(name);
        fs::write(&path, contents).expect("write fixture");
        path
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn repo_root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
}

fn fixture(name: &str) -> String {
    fs::read_to_string(repo_root().join("benchmarks/saves").join(name))
        .unwrap_or_else(|error| panic!("{name}: {error}"))
}

fn run_cli(args: &[&str]) -> (i32, String, String) {
    let output = Command::new(env!("CARGO_BIN_EXE_townsmith-content"))
        .args(args)
        .output()
        .expect("run townsmith-content");
    (
        output.status.code().expect("exit code"),
        String::from_utf8_lossy(&output.stdout).into_owned(),
        String::from_utf8_lossy(&output.stderr).into_owned(),
    )
}

fn dir_entries(dir: &Path) -> Vec<String> {
    let mut names: Vec<String> = fs::read_dir(dir)
        .expect("read dir")
        .map(|entry| {
            entry
                .expect("entry")
                .file_name()
                .to_string_lossy()
                .into_owned()
        })
        .collect();
    names.sort();
    names
}

#[test]
fn cli_diff_identical_saves_reports_no_changes_and_keeps_files() {
    let dir = TempDir::new("identical");
    let save = dir.write("base.json", &fixture("v1_base_only.json"));
    let original = fs::read(&save).expect("save bytes");
    let entries_before = dir_entries(&dir.0);
    let save_str = save.to_str().expect("path");

    let (code, stdout, stderr) = run_cli(&["save", "diff", save_str, save_str, "--json"]);
    assert_eq!(code, 0, "stderr: {stderr}");
    assert!(stderr.is_empty(), "{stderr}");
    let value: Value = serde_json::from_str(&stdout).expect("diff JSON");
    assert_eq!(value["status"], "ok");
    assert_eq!(value["changed"], false);
    assert_eq!(value["format_version_changed"], false);
    assert_eq!(value["tick_changed"], false);
    assert_eq!(value["population_changed"], false);
    assert_eq!(value["checksum_changed"], false);
    assert_eq!(value["content_changed"], false);
    assert_eq!(value["stores_changed"], 0);
    assert_eq!(value["total_changes"], 0);
    assert_eq!(value["changes_truncated"], false);
    assert_eq!(value["changes"], json!([]));
    assert_eq!(value["a"]["format_version"], 1);
    assert_eq!(value["b"]["format_version"], 1);
    assert_eq!(value["a"]["file"], save_str);
    assert_eq!(value["b"]["file"], save_str);
    let stores = value["stores"].as_array().expect("stores array");
    assert_eq!(stores.len(), 8);
    assert!(stores.iter().all(|store| store["changed"] == false));

    let (code2, stdout2, stderr2) = run_cli(&["save", "diff", save_str, save_str, "--json"]);
    assert_eq!(code2, 0, "stderr: {stderr2}");
    assert_eq!(stdout2, stdout, "JSON output is byte-identical across runs");

    let (code, stdout, stderr) = run_cli(&["save", "diff", save_str, save_str]);
    assert_eq!(code, 0, "stderr: {stderr}");
    assert!(stderr.is_empty(), "{stderr}");
    assert_eq!(stdout.lines().count(), 1, "{stdout}");
    assert!(stdout.starts_with("SAVE_DIFF a="), "{stdout}");
    assert!(stdout.contains("changed=0"), "{stdout}");
    assert!(
        stdout.contains("stores_changed=0 changes=0 truncated=0"),
        "{stdout}"
    );
    assert!(stdout.ends_with("status=ok\n"), "{stdout}");

    assert_eq!(fs::read(&save).expect("save bytes after"), original);
    assert_eq!(dir_entries(&dir.0), entries_before);
}

#[test]
fn cli_diff_reports_different_stores_values_and_counts() {
    let dir = TempDir::new("different");
    let a = dir.write("a.json", &fixture("v1_base_only.json"));
    let b = dir.write("b.json", &fixture("v1_optional_stores.json"));
    let bytes_a = fs::read(&a).expect("a bytes");
    let bytes_b = fs::read(&b).expect("b bytes");
    let entries_before = dir_entries(&dir.0);
    let a_str = a.to_str().expect("path");
    let b_str = b.to_str().expect("path");

    let (code, stdout, stderr) = run_cli(&["save", "diff", a_str, b_str, "--json"]);
    assert_eq!(code, 0, "differences are a successful comparison: {stderr}");
    assert!(stderr.is_empty(), "{stderr}");
    let value: Value = serde_json::from_str(&stdout).expect("diff JSON");
    assert_eq!(value["status"], "ok");
    assert_eq!(value["changed"], true);
    assert_eq!(value["format_version_changed"], false);
    assert_eq!(value["tick_changed"], true);
    assert_eq!(value["content_changed"], false);
    assert_eq!(value["checksum_changed"], true);
    assert!(value["stores_changed"].as_u64().expect("stores_changed") >= 4);

    let stores = value["stores"].as_array().expect("stores array");
    let placements = stores
        .iter()
        .find(|store| store["name"] == "placements")
        .expect("placements store");
    assert_eq!(placements["changed"], true);
    assert_eq!(placements["presence_changed"], true);
    assert_eq!(placements["count_changed"], true);
    assert_eq!(placements["a"]["present"], false);
    assert_eq!(placements["b"]["present"], true);
    assert_eq!(placements["b"]["count"], 1);

    let economy = stores
        .iter()
        .find(|store| store["name"] == "economy")
        .expect("economy store");
    assert_eq!(economy["changed"], true, "store values differ");
    assert_eq!(economy["count_changed"], false);

    let changes = value["changes"].as_array().expect("changes array");
    let total = value["total_changes"].as_u64().expect("total_changes") as usize;
    assert!(!changes.is_empty());
    assert!(changes.len() <= 64, "bounded change list");
    assert_eq!(total, changes.len());
    assert_eq!(value["changes_truncated"], false);
    assert!(changes.iter().any(|change| change["path"]
        .as_str()
        .is_some_and(|path| path.starts_with("placements"))));
    assert!(changes
        .iter()
        .all(|change| ["added", "removed", "changed"]
            .contains(&change["kind"].as_str().unwrap_or(""))));

    let (_, stdout_again, _) = run_cli(&["save", "diff", a_str, b_str, "--json"]);
    assert_eq!(stdout_again, stdout, "JSON output is deterministic");

    let (code, stdout, stderr) = run_cli(&["save", "diff", a_str, b_str]);
    assert_eq!(code, 0, "stderr: {stderr}");
    let lines: Vec<&str> = stdout.lines().collect();
    assert!(lines[0].starts_with("SAVE_DIFF a="), "{stdout}");
    assert!(lines[0].contains("changed=1"), "{stdout}");
    assert!(lines[0].ends_with("status=ok"), "{stdout}");
    assert!(
        stdout
            .contains("SAVE_DIFF_STORE name=placements present=0->1 version=none->1 count=none->1"),
        "{stdout}"
    );
    assert!(stdout.contains("SAVE_DIFF_CHANGE path="), "{stdout}");
    assert!(
        lines.len() <= 1 + 8 + 64 + 1,
        "bounded text output: {}",
        lines.len()
    );

    assert_eq!(fs::read(&a).expect("a bytes after"), bytes_a);
    assert_eq!(fs::read(&b).expect("b bytes after"), bytes_b);
    assert_eq!(dir_entries(&dir.0), entries_before);
}

#[test]
fn cli_diff_handles_mixed_versions_and_content_identity() {
    let dir = TempDir::new("mixed");
    let v1 = dir.join("v1.json");
    fs::write(&v1, fixture("v1_base_only.json")).expect("write v1");
    let v3 = dir.join("v3.json");
    fs::write(&v3, fixture("v3_content_pack.json")).expect("write v3");
    let v1_str = v1.to_str().expect("path");
    let v3_str = v3.to_str().expect("path");

    let (code, stdout, stderr) = run_cli(&["save", "diff", v1_str, v3_str, "--json"]);
    assert_eq!(code, 0, "stderr: {stderr}");
    assert!(stderr.is_empty(), "{stderr}");
    let value: Value = serde_json::from_str(&stdout).expect("diff JSON");
    assert_eq!(value["status"], "ok");
    assert_eq!(value["changed"], true);
    assert_eq!(value["format_version_changed"], true);
    assert_eq!(value["a"]["format_version"], 1);
    assert_eq!(value["b"]["format_version"], 3);
    assert_eq!(value["a"]["content"], Value::Null);
    assert_eq!(value["b"]["content"]["pack_id"], "example:copper_age");
    assert_eq!(value["b"]["content"]["pack_version"], "0.1.0");
    assert_eq!(value["content_changed"], true);
    assert_eq!(value["a"]["blocked"], Value::Null);
    assert_eq!(value["b"]["blocked"], Value::Null);

    // A v2 envelope and a future version are described safely rather than
    // loaded: blocked is reported and no checksum is fabricated.
    let v2 = dir.write("v2.json", r#"{"format_version": 2, "tick": 1}"#);
    let (code, stdout, stderr) =
        run_cli(&["save", "diff", v1_str, v2.to_str().expect("path"), "--json"]);
    assert_eq!(code, 0, "stderr: {stderr}");
    let value: Value = serde_json::from_str(&stdout).expect("diff JSON");
    assert_eq!(value["status"], "ok");
    assert_eq!(value["b"]["format_version"], 2);
    assert_eq!(value["b"]["blocked"]["code"], "save.unsupported_version");
    assert_eq!(value["b"]["checksum"], Value::Null);
    assert_eq!(value["format_version_changed"], true);

    let future = dir.write("future.json", &fixture("negative_future_version.json"));
    let (code, stdout, stderr) = run_cli(&[
        "save",
        "diff",
        v1_str,
        future.to_str().expect("path"),
        "--json",
    ]);
    assert_eq!(code, 0, "stderr: {stderr}");
    let value: Value = serde_json::from_str(&stdout).expect("diff JSON");
    assert_eq!(value["b"]["format_version"], 99);
    assert_eq!(value["b"]["blocked"]["code"], "save.unsupported_version");
    assert_eq!(value["b"]["checksum"], Value::Null);
}

#[test]
fn cli_diff_fails_closed_on_malformed_missing_and_oversized_inputs() {
    let dir = TempDir::new("errors");
    let good = dir.write("good.json", &fixture("v1_base_only.json"));
    let good_str = good.to_str().expect("path");

    let malformed = dir.write("broken.json", "{\"format_version\": 1,");
    let malformed_bytes = fs::read(&malformed).expect("malformed bytes");
    let (code, stdout, stderr) = run_cli(&[
        "save",
        "diff",
        good_str,
        malformed.to_str().expect("path"),
        "--json",
    ]);
    assert_eq!(code, 1);
    assert!(stderr.is_empty(), "{stderr}");
    let value: Value = serde_json::from_str(&stdout).expect("error JSON");
    assert_eq!(value["status"], "error");
    assert_eq!(value["code"], "save.invalid_json");
    assert_eq!(
        fs::read(&malformed).expect("malformed bytes after"),
        malformed_bytes
    );

    let (code, stdout, _) = run_cli(&["save", "diff", good_str, malformed.to_str().expect("path")]);
    assert_eq!(code, 1);
    assert!(
        stdout.starts_with("SAVE_DIFF status=error code=save.invalid_json message="),
        "{stdout}"
    );

    let missing = dir.join("missing.json");
    let (code, stdout, _) = run_cli(&[
        "save",
        "diff",
        good_str,
        missing.to_str().expect("path"),
        "--json",
    ]);
    assert_eq!(code, 1);
    let value: Value = serde_json::from_str(&stdout).expect("error JSON");
    assert_eq!(value["status"], "error");
    assert_eq!(value["code"], "save.io");

    let oversized = dir.join("huge.json");
    let mut file = fs::File::create(&oversized).expect("create oversized");
    file.set_len(MAX_SAVE_BYTES + 1).expect("sparse length");
    file.flush().expect("flush oversized");
    drop(file);
    let (code, stdout, stderr) = run_cli(&[
        "save",
        "diff",
        good_str,
        oversized.to_str().expect("path"),
        "--json",
    ]);
    assert_eq!(code, 1, "stderr: {stderr}");
    let value: Value = serde_json::from_str(&stdout).expect("error JSON");
    assert_eq!(value["status"], "error");
    assert_eq!(value["code"], "save.too_large");
}

#[test]
fn cli_diff_usage_errors_exit_two() {
    let dir = TempDir::new("usage");
    let save = dir.write("save.json", &fixture("v1_base_only.json"));
    let save_str = save.to_str().expect("path");
    let other = dir.write("other.json", &fixture("v1_base_only.json"));
    let other_str = other.to_str().expect("path");

    for args in [
        vec!["save", "diff"],
        vec!["save", "diff", save_str],
        vec!["save", "diff", save_str, other_str, "extra.json"],
        vec!["save", "diff", save_str, other_str, "--bogus"],
    ] {
        let (code, _stdout, stderr) = run_cli(&args);
        assert_eq!(code, 2, "{args:?}");
        assert!(
            stderr.contains("CONTENT_CLI status=error code=usage"),
            "{stderr}"
        );
        assert!(
            stderr.contains("save diff <save-a> <save-b> [--json]"),
            "{stderr}"
        );
    }
}
