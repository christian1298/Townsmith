//! CLI-level tests for `townsmith-content save inspect --content-dir`.
//!
//! Every fixture is local and deterministic. The tests assert process exit
//! codes, stable `SAVE_CONTENT`/JSON fields, and that inspecting never modifies
//! the save or leaves temporary files beside it.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicU64, Ordering};

use serde_json::{json, Value};

const COPPER_ID: &str = "copper:age";
const COPPER_VERSION: &str = "0.1.0";
const COPPER_CHECKSUM: &str =
    "blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0";

static NEXT_DIR: AtomicU64 = AtomicU64::new(0);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-content-inspect-{label}-{}-{}",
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

fn content_mods() -> PathBuf {
    repo_root().join("content/mods")
}

fn copper_pack() -> PathBuf {
    content_mods().join("copper-age")
}

fn fixture(name: &str) -> String {
    fs::read_to_string(repo_root().join("benchmarks/saves").join(name))
        .unwrap_or_else(|error| panic!("{name}: {error}"))
}

fn v3_save(id: &str, version: &str, checksum: &str) -> String {
    let mut value: Value =
        serde_json::from_str(&fixture("v3_content_pack.json")).expect("v3 fixture is JSON");
    value["content"] = json!({
        "pack_id": id,
        "pack_version": version,
        "documents_checksum": checksum,
    });
    serde_json::to_string(&value).expect("render v3 save")
}

fn copy_tree(source: &Path, target: &Path) {
    fs::create_dir_all(target).expect("create target");
    let mut entries: Vec<_> = fs::read_dir(source)
        .expect("read source")
        .map(|entry| entry.expect("entry").path())
        .collect();
    entries.sort();
    for path in entries {
        let destination = target.join(path.file_name().expect("file name"));
        if path.is_dir() {
            copy_tree(&path, &destination);
        } else {
            fs::copy(&path, &destination).expect("copy file");
        }
    }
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
fn cli_inspect_ok_missing_and_mismatch_exit_and_json() {
    let dir = TempDir::new("cli-ok");
    let save_dir = dir.join("saves");
    fs::create_dir_all(&save_dir).expect("save dir");
    let ok_path = save_dir.join("copper.json");
    let ok_text = v3_save(COPPER_ID, COPPER_VERSION, COPPER_CHECKSUM);
    fs::write(&ok_path, &ok_text).expect("write ok save");
    let entries_before = dir_entries(&save_dir);

    let (code, stdout, stderr) = run_cli(&[
        "save",
        "inspect",
        ok_path.to_str().expect("path"),
        "--content-dir",
        content_mods().to_str().expect("path"),
        "--json",
    ]);
    assert_eq!(code, 0, "stderr: {stderr}");
    assert!(stderr.is_empty(), "{stderr}");
    let value: Value = serde_json::from_str(&stdout).expect("inspect JSON");
    assert_eq!(value["status"], "ok");
    assert_eq!(value["content_check"]["status"], "ok");
    assert_eq!(value["content_check"]["reason"], "matched");
    assert_eq!(value["content_check"]["code"], Value::Null);
    assert_eq!(value["content_check"]["resolved"]["pack_id"], COPPER_ID);
    assert_eq!(
        value["content_check"]["resolved"]["documents_checksum"],
        COPPER_CHECKSUM
    );
    assert_eq!(fs::read_to_string(&ok_path).expect("save"), ok_text);
    assert_eq!(dir_entries(&save_dir), entries_before);

    let (code, stdout, stderr) = run_cli(&[
        "save",
        "inspect",
        ok_path.to_str().expect("path"),
        "--content-dir",
        copper_pack().to_str().expect("path"),
    ]);
    assert_eq!(code, 0, "stderr: {stderr}");
    assert!(stdout.contains("SAVE_CONTENT status=ok reason=matched code=- dir="));
    assert!(stdout.contains(&format!("resolved_pack_id={COPPER_ID}")));
    assert!(stdout.contains(&format!("resolved_checksum={COPPER_CHECKSUM}")));
    assert_eq!(fs::read_to_string(&ok_path).expect("save"), ok_text);

    let mismatch_path = save_dir.join("version.json");
    let mismatch_text = v3_save(COPPER_ID, "0.2.0", COPPER_CHECKSUM);
    fs::write(&mismatch_path, &mismatch_text).expect("write mismatch save");
    let (code, stdout, stderr) = run_cli(&[
        "save",
        "inspect",
        mismatch_path.to_str().expect("path"),
        "--content-dir",
        content_mods().to_str().expect("path"),
        "--json",
    ]);
    assert_eq!(code, 1, "mismatch is a validation failure");
    assert!(stderr.is_empty(), "{stderr}");
    let value: Value = serde_json::from_str(&stdout).expect("inspect JSON");
    assert_eq!(value["status"], "ok");
    assert_eq!(value["content_check"]["status"], "mismatch");
    assert_eq!(value["content_check"]["reason"], "version_mismatch");
    assert_eq!(value["content_check"]["code"], "save.content_mismatch");
    assert_eq!(value["content_check"]["saved"]["pack_version"], "0.2.0");
    assert_eq!(value["content_check"]["resolved"]["pack_version"], "0.1.0");
    assert_eq!(
        fs::read_to_string(&mismatch_path).expect("save"),
        mismatch_text
    );

    let (code, stdout, stderr) = run_cli(&[
        "save",
        "inspect",
        ok_path.to_str().expect("path"),
        "--content-dir",
        dir.join("missing-dir").to_str().expect("path"),
        "--json",
    ]);
    assert_eq!(code, 1);
    assert!(stderr.is_empty(), "{stderr}");
    let value: Value = serde_json::from_str(&stdout).expect("inspect JSON");
    assert_eq!(value["content_check"]["status"], "missing");
    assert_eq!(value["content_check"]["reason"], "content_dir_missing");
    assert_eq!(value["content_check"]["code"], "content.directory_missing");

    let (code, stdout, _) = run_cli(&[
        "save",
        "inspect",
        mismatch_path.to_str().expect("path"),
        "--content-dir",
        content_mods().to_str().expect("path"),
    ]);
    assert_eq!(code, 1);
    assert!(stdout.contains("SAVE_CONTENT status=mismatch reason=version_mismatch"));
    assert!(stdout
        .contains("detail=save requires version 0.2.0 but content directory has version 0.1.0"));
    assert_eq!(
        fs::read_to_string(&mismatch_path).expect("save"),
        mismatch_text
    );
}

#[test]
fn cli_inspect_base_only_against_provided_pack_is_mismatch() {
    let dir = TempDir::new("cli-base");
    let save = dir.write("base.json", &fixture("v1_base_only.json"));
    let original = fs::read(&save).expect("save bytes");
    let (code, stdout, stderr) = run_cli(&[
        "save",
        "inspect",
        save.to_str().expect("path"),
        &format!("--content-dir={}", content_mods().display()),
        "--json",
    ]);
    assert_eq!(code, 1, "stderr: {stderr}");
    let value: Value = serde_json::from_str(&stdout).expect("inspect JSON");
    assert_eq!(value["content_check"]["status"], "mismatch");
    assert_eq!(value["content_check"]["reason"], "base_only_with_pack");
    assert_eq!(value["content_check"]["code"], "save.content_mismatch");
    assert_eq!(fs::read(&save).expect("save bytes"), original);
}

#[test]
fn cli_inspect_handles_malformed_manifest_without_panic() {
    let dir = TempDir::new("cli-bad-manifest");
    let save = dir.write(
        "copper.json",
        &v3_save(COPPER_ID, COPPER_VERSION, COPPER_CHECKSUM),
    );
    let pack = dir.join("broken-pack");
    fs::create_dir_all(&pack).expect("pack dir");
    fs::write(pack.join("mod.json"), "{\"format_version\": 1,").expect("manifest");

    let (code, stdout, stderr) = run_cli(&[
        "save",
        "inspect",
        save.to_str().expect("path"),
        "--content-dir",
        pack.to_str().expect("path"),
        "--json",
    ]);
    assert_eq!(code, 1);
    assert!(stderr.is_empty(), "no panic or stack trace: {stderr}");
    let value: Value = serde_json::from_str(&stdout).expect("inspect JSON");
    assert_eq!(value["content_check"]["status"], "mismatch");
    assert_eq!(value["content_check"]["reason"], "invalid_manifest");
    assert_eq!(value["content_check"]["code"], "content.invalid_manifest");
}

#[test]
fn cli_inspect_unicode_content_dir_works_and_is_read_only() {
    let dir = TempDir::new("cli-üñïçødé-路径");
    let save = dir.write(
        "säve.json",
        &v3_save(COPPER_ID, COPPER_VERSION, COPPER_CHECKSUM),
    );
    let pack = dir.join("päck-内容");
    copy_tree(&copper_pack(), &pack);
    let original = fs::read(&save).expect("save bytes");
    let entries_before = dir_entries(&dir.0);

    let (code, stdout, stderr) = run_cli(&[
        "save",
        "inspect",
        save.to_str().expect("path"),
        "--content-dir",
        pack.to_str().expect("path"),
        "--json",
    ]);
    assert_eq!(code, 0, "stderr: {stderr}");
    let value: Value = serde_json::from_str(&stdout).expect("inspect JSON");
    assert_eq!(value["content_check"]["status"], "ok");
    assert_eq!(value["content_check"]["reason"], "matched");
    assert_eq!(
        value["content_check"]["content_dir"],
        pack.display().to_string()
    );
    assert_eq!(fs::read(&save).expect("save bytes"), original);
    assert_eq!(dir_entries(&dir.0), entries_before);
}

#[test]
fn cli_inspect_without_content_dir_preserves_existing_output() {
    let save = repo_root().join("benchmarks/saves/v3_content_pack.json");
    let original = fs::read(&save).expect("fixture bytes");

    let (code, stdout, stderr) =
        run_cli(&["save", "inspect", save.to_str().expect("path"), "--json"]);
    assert_eq!(code, 0, "stderr: {stderr}");
    assert!(stderr.is_empty(), "{stderr}");
    let value: Value = serde_json::from_str(&stdout).expect("inspect JSON");
    assert_eq!(value["status"], "ok");
    assert!(
        value.get("content_check").is_none(),
        "the flag adds no field when absent"
    );

    let (code, stdout, stderr) = run_cli(&["save", "inspect", save.to_str().expect("path")]);
    assert_eq!(code, 0, "stderr: {stderr}");
    assert!(stderr.is_empty(), "{stderr}");
    assert!(!stdout.contains("SAVE_CONTENT"));
    assert_eq!(stdout.lines().count(), 11);
    assert!(stdout.contains("SAVE_INSPECT checksum="));
    assert!(stdout.ends_with("status=ok\n"));
    assert_eq!(fs::read(&save).expect("fixture bytes"), original);
}

#[test]
fn cli_inspect_content_dir_usage_errors_exit_two() {
    let save = repo_root().join("benchmarks/saves/v3_content_pack.json");
    let save_str = save.to_str().expect("path");
    for args in [
        vec!["save", "inspect", save_str, "--content-dir"],
        vec!["save", "inspect", save_str, "--content-dir="],
        vec![
            "save",
            "inspect",
            save_str,
            "--content-dir",
            "content/mods",
            "--content-dir",
            "content/mods",
        ],
        vec![
            "save",
            "inspect",
            save_str,
            "--content-dir",
            "content/mods",
            "--bogus",
        ],
    ] {
        let (code, _stdout, stderr) = run_cli(&args);
        assert_eq!(code, 2, "{args:?}");
        assert!(stderr.contains("CONTENT_CLI status=error code=usage"));
        assert!(stderr.contains("--content-dir DIR"));
    }
}
