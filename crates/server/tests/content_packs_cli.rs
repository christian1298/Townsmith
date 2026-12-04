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
}

#[test]
fn listen_content_packs_missing_dir_aborts_before_bind() {
    let dir = TempDir::new("listen-missing");
    let missing = dir.path.join("absent");
    let output = run(&[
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
}
