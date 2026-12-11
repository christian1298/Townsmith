//! CLI contract for `townsmith-content`.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicU64, Ordering};

static NEXT: AtomicU64 = AtomicU64::new(1);

struct TempDir(PathBuf);

impl TempDir {
    fn new() -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-content-cli-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).expect("temp dir");
        Self(path)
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

fn pack(root: &Path, name: &str, manifest: &str) {
    let dir = root.join(name);
    fs::create_dir_all(&dir).expect("pack dir");
    fs::write(dir.join("mod.json"), manifest).expect("manifest");
}

fn run(args: &[&str]) -> (i32, String, String) {
    let output = Command::new(env!("CARGO_BIN_EXE_townsmith-content"))
        .args(args)
        .output()
        .expect("run cli");
    (
        output.status.code().unwrap_or(-1),
        String::from_utf8_lossy(&output.stdout).into_owned(),
        String::from_utf8_lossy(&output.stderr).into_owned(),
    )
}

#[test]
fn check_and_list_a_valid_tree() {
    let dir = TempDir::new();
    pack(
        dir.path(),
        "core",
        r#"{"format_version":1,"id":"example:core","version":"1.0.0"}"#,
    );
    pack(
        dir.path(),
        "pack",
        r#"{"format_version":1,"id":"sample:pack","version":"1.0.0","requires":["example:core@1.0.0"]}"#,
    );

    let (code, stdout, _) = run(&["check", dir.path().to_str().expect("utf8")]);
    assert_eq!(code, 0);
    assert_eq!(
        stdout.trim(),
        "CONTENT_CHECK status=ok packs=2 order=example:core,sample:pack"
    );

    let (code, stdout, _) = run(&["list", dir.path().to_str().expect("utf8")]);
    assert_eq!(code, 0);
    assert!(stdout.contains("CONTENT_PACK id=example:core version=1.0.0 namespace=example"));
    assert!(stdout.contains(
        "CONTENT_PACK id=sample:pack version=1.0.0 namespace=sample requires=example:core@1.0.0"
    ));
    assert!(stdout
        .trim_end()
        .ends_with("CONTENT_LIST status=ok packs=2"));
}

#[test]
fn json_check_is_machine_readable() {
    let dir = TempDir::new();
    pack(
        dir.path(),
        "core",
        r#"{"format_version":1,"id":"example:core","version":"1.0.0"}"#,
    );
    let (code, stdout, _) = run(&["check", dir.path().to_str().expect("utf8"), "--json"]);
    assert_eq!(code, 0);
    let value: serde_json::Value = serde_json::from_str(&stdout).expect("json");
    assert_eq!(value["status"], "ok");
    assert_eq!(value["packs"], 1);
    assert_eq!(value["order"][0], "example:core");
}

#[test]
fn missing_dependency_fails_closed() {
    let dir = TempDir::new();
    pack(
        dir.path(),
        "pack",
        r#"{"format_version":1,"id":"sample:pack","version":"1.0.0","requires":["example:missing"]}"#,
    );
    let (code, stdout, _) = run(&["check", dir.path().to_str().expect("utf8"), "--json"]);
    assert_eq!(code, 2);
    let value: serde_json::Value = serde_json::from_str(&stdout).expect("json");
    assert_eq!(value["status"], "error");
    assert_eq!(value["code"], "content.dependency_missing");
}

#[test]
fn duplicate_namespace_fails_closed() {
    let dir = TempDir::new();
    pack(
        dir.path(),
        "one",
        r#"{"format_version":1,"id":"example:one","version":"1.0.0"}"#,
    );
    pack(
        dir.path(),
        "two",
        r#"{"format_version":1,"id":"example:two","version":"1.0.0"}"#,
    );
    let (code, stdout, _) = run(&["check", dir.path().to_str().expect("utf8")]);
    assert_eq!(code, 2);
    assert!(
        stdout.contains("code=content.duplicate_namespace"),
        "{stdout}"
    );
}

#[test]
fn usage_errors_exit_two() {
    let (code, _, stderr) = run(&["check"]);
    assert_eq!(code, 2);
    assert!(stderr.contains("code=usage"), "{stderr}");

    let dir = TempDir::new();
    let (code, _, stderr) = run(&["bogus", dir.path().to_str().expect("utf8")]);
    assert_eq!(code, 2);
    assert!(stderr.contains("code=usage"), "{stderr}");
}

#[test]
fn validate_real_packs_reports_counts() {
    let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../content/mods");
    let (code, stdout, _) = run(&["validate", dir.to_str().expect("utf8")]);
    assert_eq!(code, 0);
    let lines: Vec<&str> = stdout.lines().collect();
    assert_eq!(
        lines.first().copied(),
        Some("CONTENT_VALIDATE status=ok packs=2 documents=9 keys=19 order=copper:age,example:copper_age")
    );
    assert_eq!(lines.len(), 3, "{stdout}");
    assert!(
        lines[1].starts_with("PACK id=copper:age version=0.1.0 documents=6"),
        "{stdout}"
    );
    assert!(
        lines[2].starts_with("PACK id=example:copper_age version=0.1.0 documents=3"),
        "{stdout}"
    );
}

#[test]
fn validate_unknown_material_fails_closed() {
    let dir = TempDir::new();
    pack(
        dir.path(),
        "bad",
        r#"{"format_version":1,"id":"bad:pack","version":"1.0.0"}"#,
    );
    let pack_dir = dir.path().join("bad");
    fs::write(
        pack_dir.join("recipes.json"),
        r#"{"format_version":1,"recipes":[{"id":"bad:thing","name_key":"item.bad_thing","inputs":[{"material":"bad:missing","quantity":1}],"outputs":[{"material":"bad:missing","quantity":1}],"seconds":1}]}"#,
    )
    .expect("recipes");
    let (code, stdout, _) = run(&["validate", dir.path().to_str().expect("utf8")]);
    assert_eq!(code, 1);
    assert!(
        stdout.starts_with("CONTENT_VALIDATE status=error code="),
        "{stdout}"
    );
    assert!(stdout.contains("pack=bad:pack"), "{stdout}");
    assert!(stdout.contains("detail="), "{stdout}");
}

#[test]
fn validate_malformed_document_fails_closed() {
    let dir = TempDir::new();
    pack(
        dir.path(),
        "bad",
        r#"{"format_version":1,"id":"bad:pack","version":"1.0.0"}"#,
    );
    fs::write(dir.path().join("bad").join("materials.json"), "{bad").expect("materials");
    let (code, stdout, _) = run(&["validate", dir.path().to_str().expect("utf8")]);
    assert_eq!(code, 1);
    assert!(
        stdout.starts_with("CONTENT_VALIDATE status=error code=docs.invalid_json"),
        "{stdout}"
    );
}

#[test]
fn validate_json_reports_the_same_counts() {
    let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../content/mods");
    let (code, stdout, _) = run(&["validate", dir.to_str().expect("utf8"), "--json"]);
    assert_eq!(code, 0);
    let value: serde_json::Value = serde_json::from_str(stdout.trim()).expect("json");
    assert_eq!(value["status"], "ok");
    assert_eq!(value["packs"], 2);
    assert_eq!(value["documents"], 9);
    assert_eq!(value["keys"], 19);
    assert_eq!(value["order"][0], "copper:age");
    assert_eq!(value["records"][1]["id"], "example:copper_age");
}

#[test]
fn resolve_failure_is_labeled_by_command() {
    let dir = TempDir::new();
    pack(
        dir.path(),
        "bad",
        r#"{"format_version":1,"id":"bad:pack","version":"1.0.0"}"#,
    );
    fs::write(dir.path().join("bad").join("materials.json"), "{bad").expect("materials");
    let (code, stdout, _) = run(&["resolve", dir.path().to_str().expect("utf8")]);
    assert_eq!(code, 2);
    assert!(
        stdout.starts_with("CONTENT_RESOLVE status=error code=docs.invalid_json"),
        "{stdout}"
    );
}

#[test]
fn resolve_discovery_failure_is_labeled_by_command() {
    let dir = TempDir::new();
    fs::create_dir(dir.path().join("bad")).expect("pack dir");

    let (code, stdout, _) = run(&["resolve", dir.path().to_str().expect("utf8")]);
    assert_eq!(code, 2);
    assert!(
        stdout.starts_with("CONTENT_RESOLVE status=error code=content.manifest_missing"),
        "{stdout}"
    );
}

#[test]
fn resolve_prints_the_runtime_checksum() {
    let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../content/mods");
    let (code, stdout, _) = run(&["resolve", dir.to_str().expect("utf8")]);
    assert_eq!(code, 0);
    assert!(stdout.starts_with(
        "CONTENT_RESOLVE status=ok packs=2 definitions=19 materials=6 props=6 rooms=4 recipes=1 buildings=1 tech=1 checksum=blake3:"
    ));
    assert!(stdout.contains(
        "checksum=blake3:e19727bb71e409a2fda51a5392d296c757e6bf8b82aab7bdb01e7e9e707f69d2"
    ));
    assert!(stdout.ends_with('\n'));
}

#[test]
fn resolve_json_reports_counts_and_checksum() {
    let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../content/mods");
    let (code, stdout, _) = run(&["resolve", dir.to_str().expect("utf8"), "--json"]);
    assert_eq!(code, 0);
    let value: serde_json::Value = serde_json::from_str(stdout.trim()).expect("json");
    assert_eq!(value["status"], "ok");
    assert_eq!(value["packs"], 2);
    assert_eq!(value["definitions"], 19);
    assert_eq!(value["materials"], 6);
    assert_eq!(value["tech"], 1);
    assert_eq!(
        value["checksum"],
        "blake3:e19727bb71e409a2fda51a5392d296c757e6bf8b82aab7bdb01e7e9e707f69d2"
    );
}
