//! `--verify-save` offline integrity CLI.
//!
//! Verification reads the named file directly (no `.bak` fallback), runs the
//! normal loader, recomputes the world checksum, and prints one marker. It
//! never writes, so a backup can be checked before a restore.

use std::fs;
use std::path::PathBuf;
use std::process::Command;
use std::sync::atomic::{AtomicU64, Ordering};

use townsmith_server::protocol::LOOPBACK_SEED;
use townsmith_server::save::SERVER_SAVE_FORMAT_VERSION;
use townsmith_server::world::ServerWorld;

static NEXT: AtomicU64 = AtomicU64::new(1);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-verify-save-{label}-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).expect("temp dir");
        Self(path)
    }

    fn path(&self) -> &std::path::Path {
        &self.0
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn run(path: &std::path::Path) -> (i32, String, String) {
    let output = Command::new(env!("CARGO_BIN_EXE_townsmith-server"))
        .args(["--verify-save", path.to_str().expect("utf8")])
        .output()
        .expect("run server");
    (
        output.status.code().unwrap_or(-1),
        String::from_utf8_lossy(&output.stdout).into_owned(),
        String::from_utf8_lossy(&output.stderr).into_owned(),
    )
}

fn saved_world(dir: &TempDir) -> (PathBuf, ServerWorld) {
    let world = ServerWorld::new(LOOPBACK_SEED);
    let path = dir.path().join("world.json");
    world.save_to(&path).expect("save");
    (path, world)
}

#[test]
fn verifies_a_saved_world_without_writing() {
    let dir = TempDir::new("ok");
    let (path, world) = saved_world(&dir);
    let before = fs::metadata(&path).expect("metadata").modified().ok();

    let (code, stdout, stderr) = run(&path);
    assert_eq!(code, 0, "stderr: {stderr}");
    let line = stdout.trim();
    assert!(line.starts_with("SERVER_VERIFY status=ok "), "{stdout}");
    let fields: std::collections::HashMap<&str, &str> = line
        .split_whitespace()
        .filter_map(|token| token.split_once('='))
        .collect();
    assert_eq!(
        fields.get("version"),
        Some(&SERVER_SAVE_FORMAT_VERSION.to_string().as_str())
    );
    assert_eq!(fields.get("content"), Some(&"base"));
    assert_eq!(fields.get("roads"), Some(&"0"));
    assert_eq!(fields.get("tick"), Some(&"0"));
    assert_eq!(fields.get("checksum"), Some(&world.checksum().as_str()));
    assert_eq!(
        fields.get("citizens"),
        Some(&world.population.to_string().as_str())
    );
    assert_eq!(
        fields.get("buildings"),
        Some(&world.buildings.to_string().as_str())
    );

    let after = fs::metadata(&path).expect("metadata").modified().ok();
    assert_eq!(before, after, "verification must not touch the file");
}

#[test]
fn missing_file_is_reported() {
    let dir = TempDir::new("missing");
    let path = dir.path().join("nope.json");
    let (code, stdout, stderr) = run(&path);
    assert_eq!(code, 1);
    assert!(stdout.is_empty(), "{stdout}");
    assert!(stderr.contains("SERVER_VERIFY status=error"), "{stderr}");
    assert!(stderr.contains("code=save.not_found"), "{stderr}");
}

#[test]
fn truncated_file_fails_closed() {
    let dir = TempDir::new("truncated");
    let (path, _) = saved_world(&dir);
    let text = fs::read_to_string(&path).expect("read");
    fs::write(&path, &text[..text.len() / 2]).expect("truncate");
    let (code, stdout, stderr) = run(&path);
    assert_eq!(code, 1);
    assert!(stdout.is_empty(), "{stdout}");
    assert!(stderr.contains("code=save."), "{stderr}");
}

#[test]
fn future_version_is_refused() {
    let dir = TempDir::new("future");
    let (path, _) = saved_world(&dir);
    let text = fs::read_to_string(&path).expect("read");
    let mut value: serde_json::Value = serde_json::from_str(&text).expect("json");
    value["format_version"] = serde_json::json!(99);
    fs::write(&path, serde_json::to_string(&value).expect("serialize")).expect("write");
    let (code, _stdout, stderr) = run(&path);
    assert_eq!(code, 1);
    assert!(stderr.contains("code=save."), "{stderr}");
}
