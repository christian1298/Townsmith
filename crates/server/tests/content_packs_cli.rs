//! Integration tests for the non-binding content-pack startup check.
//!
//! Every test drives the real `townsmith-server` binary so flag parsing,
//! marker format, and exit codes stay pinned to the operator surface.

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
            "townsmith-content-packs-{}-{unique}-{name}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&path);
        self::create_dir(&path);
        Self { path }
    }
}

fn create_dir(path: &Path) {
    std::fs::create_dir_all(path).expect("create temp directory");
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

/// Run the server with a wall-clock guard.
///
/// The passing path exits immediately, so the deadline is only a safety net: a
/// regression that binds and waits for a session would otherwise hang CI.
fn run_with_timeout(args: &[&str]) -> Output {
    use std::io::Read as _;
    use std::process::Stdio;
    use std::time::{Duration, Instant};

    let mut child = Command::new(env!("CARGO_BIN_EXE_townsmith-server"))
        .args(args)
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("spawn townsmith-server");
    let deadline = Instant::now() + Duration::from_secs(10);
    loop {
        if child.try_wait().expect("poll townsmith-server").is_some() {
            break;
        }
        if Instant::now() >= deadline {
            let _ = child.kill();
            let _ = child.wait();
            panic!("townsmith-server did not exit within 10s: {args:?}");
        }
        std::thread::sleep(Duration::from_millis(20));
    }
    let mut stdout = String::new();
    let mut stderr = String::new();
    child
        .stdout
        .take()
        .expect("piped stdout")
        .read_to_string(&mut stdout)
        .expect("read stdout");
    child
        .stderr
        .take()
        .expect("piped stderr")
        .read_to_string(&mut stderr)
        .expect("read stderr");
    Output {
        status: child.wait().expect("wait townsmith-server"),
        stdout: stdout.into_bytes(),
        stderr: stderr.into_bytes(),
    }
}

fn content_mods() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../content/mods")
}

#[test]
fn check_content_packs_reports_merged_documents() {
    let dir = content_mods();
    let output = run(&["--check-content-packs", &dir.to_string_lossy()]);
    assert!(output.status.success(), "stderr: {}", stderr(&output));
    let text = stdout(&output);
    let line = "SERVER_CONTENT_PACKS packs=2 materials=6 props=6 rooms=4 recipes=1 \
                buildings=1 tech=1 order=copper:age,example:copper_age status=ok";
    assert_eq!(
        text.lines()
            .filter(|line| line.starts_with("SERVER_CONTENT_PACKS"))
            .count(),
        1,
        "expected exactly one marker, got: {text}"
    );
    assert!(text.contains(line), "missing marker {line:?} in {text:?}");
}

#[test]
fn check_content_packs_missing_dir_fails_closed() {
    let dir = TempDir::new("missing");
    let missing = dir.path.join("absent");
    let output = run(&["--check-content-packs", &missing.to_string_lossy()]);
    assert_eq!(output.status.code(), Some(2));
    let text = stderr(&output);
    assert!(
        text.contains("SERVER_CONTENT_PACKS status=error code=content.directory_missing"),
        "unexpected error: {text}"
    );
    assert!(stdout(&output).is_empty());
}

#[test]
fn check_content_packs_bad_document_fails_closed() {
    let root = TempDir::new("bad-doc");
    let pack = root.path.join("bad");
    create_dir(&pack);
    std::fs::write(
        pack.join("mod.json"),
        r#"{"format_version":1,"id":"bad:pack","version":"0.1.0","namespace":"bad"}"#,
    )
    .expect("write mod.json");
    std::fs::write(pack.join("materials.json"), b"{not json").expect("write materials");

    let output = run(&["--check-content-packs", &root.path.to_string_lossy()]);
    assert_eq!(output.status.code(), Some(2));
    let text = stderr(&output);
    assert!(
        text.contains("SERVER_CONTENT_PACKS status=error code=docs.invalid_json"),
        "unexpected error: {text}"
    );
    assert!(stdout(&output).is_empty());
}

/// A pack whose recipe names a material the merged set never defines.
///
/// This mirrors
/// `crates/content_cli/tests/cli.rs::validate_unknown_material_fails_closed`,
/// which pins `townsmith-content validate` rejecting it with exit code 2 and
/// `code=docs.unknown_material` (the fixture manifest is semantically
/// equivalent, not byte-identical).
fn write_unknown_material_pack(root: &Path) {
    let pack = root.join("bad");
    create_dir(&pack);
    std::fs::write(
        pack.join("mod.json"),
        r#"{"format_version":1,"id":"bad:pack","version":"0.1.0","namespace":"bad"}"#,
    )
    .expect("write mod.json");
    std::fs::write(
        pack.join("recipes.json"),
        r#"{"format_version":1,"recipes":[{"id":"bad:thing","name_key":"item.bad_thing","inputs":[{"material":"bad:missing","quantity":1}],"outputs":[{"material":"bad:missing","quantity":1}],"seconds":1}]}"#,
    )
    .expect("write recipes.json");
}

#[test]
fn check_content_packs_unknown_material_fails_closed() {
    let root = TempDir::new("unknown-material");
    write_unknown_material_pack(&root.path);

    let output = run(&["--check-content-packs", &root.path.to_string_lossy()]);
    assert_eq!(output.status.code(), Some(2), "stderr: {}", stderr(&output));
    let text = stderr(&output);
    assert!(
        text.contains("SERVER_CONTENT_PACKS status=error code=docs.unknown_material"),
        "unexpected error: {text}"
    );
    assert!(stdout(&output).is_empty());
}

#[test]
fn listen_content_packs_unknown_material_aborts_before_bind() {
    let root = TempDir::new("listen-unknown-material");
    write_unknown_material_pack(&root.path);

    let output = run_with_timeout(&[
        "--content-packs",
        &root.path.to_string_lossy(),
        "--listen",
        "0",
        "--once",
    ]);
    assert_eq!(output.status.code(), Some(2), "stderr: {}", stderr(&output));
    let text = stderr(&output);
    assert!(
        text.contains("SERVER_CONTENT_PACKS status=error code=docs.unknown_material"),
        "unexpected error: {text}"
    );
    assert!(stdout(&output).is_empty());
}

#[test]
fn listen_content_packs_missing_dir_aborts_before_bind() {
    let dir = TempDir::new("listen-missing");
    let missing = dir.path.join("absent");
    let output = run_with_timeout(&[
        "--content-packs",
        &missing.to_string_lossy(),
        "--listen",
        "0",
        "--once",
    ]);
    assert_eq!(output.status.code(), Some(2));
    let text = stderr(&output);
    assert!(
        text.contains("SERVER_CONTENT_PACKS status=error code=content.directory_missing"),
        "unexpected error: {text}"
    );
    assert!(stdout(&output).is_empty());
}

#[test]
fn check_content_packs_json_reports_merged_report_deterministically() {
    let dir = content_mods();
    let args = ["--check-content-packs", &dir.to_string_lossy(), "--json"];
    let first = run(&args);
    let second = run(&args);
    assert!(first.status.success(), "stderr: {}", stderr(&first));
    assert!(stderr(&first).is_empty(), "{}", stderr(&first));
    assert_eq!(
        first.stdout, second.stdout,
        "JSON output must be deterministic"
    );
    let text = stdout(&first);
    assert_eq!(text.lines().count(), 1, "{text}");
    let value: serde_json::Value = serde_json::from_str(text.trim()).expect("json");
    assert_eq!(value["status"], "ok");
    assert_eq!(value["packs"], 2);
    assert_eq!(value["materials"], 6);
    assert_eq!(value["props"], 6);
    assert_eq!(value["rooms"], 4);
    assert_eq!(value["recipes"], 1);
    assert_eq!(value["buildings"], 1);
    assert_eq!(value["tech"], 1);
    assert_eq!(
        value["order"],
        serde_json::json!(["copper:age", "example:copper_age"])
    );
    assert!(value.get("live").is_none(), "{text}");
    assert!(!text.contains("SERVER_CONTENT_PACKS"), "{text}");
}

#[test]
fn check_content_packs_json_includes_optional_live_identity() {
    let dir = content_mods();
    let output = run(&[
        "--check-content-packs",
        &dir.to_string_lossy(),
        "--live-pack",
        "copper:age",
        "--json",
    ]);
    assert!(output.status.success(), "stderr: {}", stderr(&output));
    let text = stdout(&output);
    assert_eq!(text.lines().count(), 1, "{text}");
    let value: serde_json::Value = serde_json::from_str(text.trim()).expect("json");
    assert_eq!(value["status"], "ok");
    let live = &value["live"];
    assert_eq!(live["pack"], "copper:age");
    assert!(live["version"].as_str().is_some_and(|v| !v.is_empty()));
    assert!(live["definitions"].as_u64().is_some_and(|d| d > 0));
    assert!(live["checksum"]
        .as_str()
        .is_some_and(|c| c.starts_with("blake3:")));
}

#[test]
fn check_content_packs_json_errors_and_usage_are_structured() {
    let root = TempDir::new("json-bad");
    let missing = root.path.join("absent");
    let output = run(&[
        "--check-content-packs",
        &missing.to_string_lossy(),
        "--json",
    ]);
    assert_eq!(output.status.code(), Some(2));
    let text = stdout(&output);
    assert_eq!(text.lines().count(), 1, "{text}");
    let value: serde_json::Value = serde_json::from_str(text.trim()).expect("json");
    assert_eq!(value["status"], "error");
    assert_eq!(value["code"], "content.directory_missing");
    assert!(value["message"].as_str().is_some_and(|m| !m.is_empty()));
    assert!(stderr(&output).contains("SERVER_CONTENT_PACKS status=error"));

    let usage = run(&["--check-content-packs", "--json"]);
    assert_eq!(usage.status.code(), Some(2));
    let value: serde_json::Value = serde_json::from_str(stdout(&usage).trim()).expect("json");
    assert_eq!(value["code"], "content.packs_required");
    assert!(stderr(&usage).contains("code=content.packs_required"));

    let bad_live = run(&[
        "--check-content-packs",
        &content_mods().to_string_lossy(),
        "--live-pack",
        "missing:pack",
        "--json",
    ]);
    assert_eq!(bad_live.status.code(), Some(2));
    let value: serde_json::Value = serde_json::from_str(stdout(&bad_live).trim()).expect("json");
    assert_eq!(value["code"], "content.live_pack_missing");
}
