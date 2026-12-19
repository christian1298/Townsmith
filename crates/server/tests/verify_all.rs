//! `--verify-all` read-only save-chain integrity report.
//!
//! The report walks the primary and the `.bak` / `.bak.N` rotation chain,
//! hashes every file, and reuses the loader checks. These tests build a real
//! rotation chain, corrupt the primary, and assert the degraded verdict, the
//! exit codes, and that no file is modified.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicU64, Ordering};

use core_city::economy::DAY_SECONDS;
use townsmith_server::protocol::LOOPBACK_SEED;
use townsmith_server::save::{
    backup_path, numbered_backup_path, save_chain, verify_save_chain, SaveChainStatus,
};
use townsmith_server::world::ServerWorld;

static NEXT: AtomicU64 = AtomicU64::new(1);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-verify-all-{label}-{}-{}",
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

fn run(args: &[&str]) -> (i32, String, String) {
    let output = Command::new(env!("CARGO_BIN_EXE_townsmith-server"))
        .args(args)
        .output()
        .expect("run server");
    (
        output.status.code().unwrap_or(-1),
        String::from_utf8_lossy(&output.stdout).into_owned(),
        String::from_utf8_lossy(&output.stderr).into_owned(),
    )
}

/// Three generations with a three-file window: primary, `.bak`, `.bak.1`.
fn rotation_chain(dir: &TempDir) -> PathBuf {
    let path = dir.path().join("world.json");
    let mut world = ServerWorld::new(LOOPBACK_SEED);
    for day in 0..3 {
        if day > 0 {
            world.advance_day(DAY_SECONDS);
        }
        let report = world.save_to_rotating(&path, 3).expect("rotating save");
        assert!(
            report.rotation.error.is_none(),
            "{:?}",
            report.rotation.error
        );
    }
    path
}

#[test]
fn corrupt_primary_is_degraded_and_leaves_the_chain_untouched() {
    let dir = TempDir::new("degraded");
    let path = rotation_chain(&dir);
    let chain = save_chain(&path);
    assert_eq!(
        chain
            .iter()
            .map(|(role, _)| role.as_str())
            .collect::<Vec<_>>(),
        ["primary", "backup", "backup.1"]
    );

    let before: Vec<(PathBuf, Vec<u8>, Option<std::time::SystemTime>)> = chain
        .iter()
        .map(|(_, file)| {
            (
                file.clone(),
                fs::read(file).expect("read"),
                fs::metadata(file).and_then(|m| m.modified()).ok(),
            )
        })
        .collect();

    fs::write(&path, b"corrupt primary").expect("corrupt");
    let backup_bytes = fs::read(backup_path(&path)).expect("backup");

    let report = verify_save_chain(&path);
    assert_eq!(report.status, SaveChainStatus::Degraded);
    assert_eq!(report.files, 3);
    assert_eq!(report.primary, "error");
    assert_eq!(report.newest, "world.json.bak");
    assert_eq!(report.checksum, {
        use sha2::{Digest, Sha256};
        let digest = Sha256::digest(&backup_bytes);
        digest
            .iter()
            .map(|byte| format!("{byte:02x}"))
            .collect::<String>()
    });

    // Only the primary was changed by this test; every other file, and the
    // corrupted primary itself after the report, keeps its bytes and mtime.
    for (file, bytes, modified) in &before {
        if *file == path {
            assert_eq!(fs::read(file).expect("read"), b"corrupt primary");
            continue;
        }
        assert_eq!(fs::read(file).expect("read"), *bytes, "{}", file.display());
        assert_eq!(
            fs::metadata(file).and_then(|m| m.modified()).ok(),
            *modified,
            "{}",
            file.display()
        );
    }
    assert_eq!(
        fs::read(numbered_backup_path(&path, 1)).expect("bak.1"),
        before[2].1
    );
}

#[test]
fn cli_markers_json_and_exit_codes() {
    let dir = TempDir::new("cli");
    let path = rotation_chain(&dir);
    let save = path.to_str().expect("utf8");

    let (code, stdout, stderr) = run(&["--verify-all", "--save", save]);
    assert_eq!(code, 0, "stderr: {stderr}");
    assert!(stdout.contains("SERVER_VERIFY_ALL status=ok files=3 primary=ok newest=world.json"));
    assert_eq!(stdout.matches("SERVER_VERIFY_ALL status=").count(), 1);
    assert_eq!(stdout.matches("SERVER_VERIFY_ALL_FILE ").count(), 3);

    fs::write(&path, b"corrupt").expect("corrupt");
    let (code, stdout, stderr) = run(&["--verify-all", "--save", save, "--json"]);
    assert_eq!(code, 1, "stderr: {stderr}");
    let value: serde_json::Value = serde_json::from_str(stdout.trim()).expect("json");
    assert_eq!(value["status"], "degraded");
    assert_eq!(value["files"], 3);
    assert_eq!(value["primary"], "error");
    assert_eq!(value["newest"], "world.json.bak");
    assert_eq!(value["chain"].as_array().expect("chain").len(), 3);
    assert_eq!(value["chain"][0]["role"], "primary");

    for (_, file) in save_chain(&path) {
        fs::write(file, b"corrupt").expect("corrupt all");
    }
    let (code, stdout, stderr) = run(&["--verify-all", "--save", save]);
    assert_eq!(code, 2, "stderr: {stderr}");
    assert!(stdout
        .contains("SERVER_VERIFY_ALL status=failed files=3 primary=error newest=- checksum=-"));
}

#[test]
fn usage_errors_exit_three() {
    let (code, stdout, stderr) = run(&["--verify-all"]);
    assert_eq!(code, 3);
    assert!(stdout.is_empty(), "{stdout}");
    assert!(stderr.contains("SERVER_VERIFY_ALL status=error code=verify_all.usage"));

    let (code, _, stderr) = run(&["--verify-all", "--save=world.json"]);
    assert_eq!(code, 3);
    assert!(stderr.contains("does not accept `=`"));

    let (code, _, stderr) = run(&["--verify-all", "--save", "world.json", "--nope"]);
    assert_eq!(code, 3);
    assert!(stderr.contains("unexpected argument"));
}

fn sha256_hex(bytes: &[u8]) -> String {
    use sha2::{Digest, Sha256};
    let digest = Sha256::digest(bytes);
    digest.iter().map(|byte| format!("{byte:02x}")).collect()
}

#[test]
fn json_report_is_deterministic_complete_and_read_only() {
    let dir = TempDir::new("json-ok");
    let path = rotation_chain(&dir);
    let save = path.to_str().expect("utf8");
    let files: Vec<PathBuf> = save_chain(&path)
        .into_iter()
        .map(|(_, file)| file)
        .collect();
    let before: Vec<(PathBuf, Vec<u8>, Option<std::time::SystemTime>)> = files
        .iter()
        .map(|file| {
            (
                file.clone(),
                fs::read(file).expect("read"),
                fs::metadata(file).and_then(|m| m.modified()).ok(),
            )
        })
        .collect();
    let primary_sha = sha256_hex(&fs::read(&path).expect("primary"));

    let (code, stdout, stderr) = run(&["--verify-all", "--save", save, "--json"]);
    assert_eq!(code, 0, "stderr: {stderr}");
    assert!(stderr.is_empty(), "{stderr}");
    assert_eq!(stdout.lines().count(), 1, "one JSON line: {stdout}");
    assert!(!stdout.contains("SERVER_VERIFY_ALL"), "{stdout}");
    assert!(stdout.starts_with(
        r#"{"status":"ok","files":3,"verified":3,"unverified":0,"primary":"ok","newest":"world.json","checksum":""#,
    ));
    let value: serde_json::Value = serde_json::from_str(stdout.trim()).expect("json");
    assert_eq!(value["status"], "ok");
    assert_eq!(value["files"], 3);
    assert_eq!(value["verified"], 3);
    assert_eq!(value["unverified"], 0);
    assert_eq!(value["primary"], "ok");
    assert_eq!(value["newest"], "world.json");

    let chain = value["chain"].as_array().expect("chain");
    assert_eq!(chain.len(), 3);
    assert_eq!(
        chain
            .iter()
            .map(|entry| entry["role"].as_str().expect("role"))
            .collect::<Vec<_>>(),
        ["primary", "backup", "backup.1"]
    );
    for (index, (entry, file)) in chain.iter().zip(&files).enumerate() {
        let bytes = fs::read(file).expect("read");
        assert_eq!(entry["generation"], index);
        assert_eq!(entry["path"], file.to_str().expect("utf8"));
        assert_eq!(entry["bytes"], bytes.len());
        assert_eq!(entry["sha256"], sha256_hex(&bytes));
        assert_eq!(entry["verify"], "ok");
        assert!(entry.get("error").is_none(), "{entry}");
    }
    assert_eq!(value["checksum"], primary_sha);

    let (code_again, stdout_again, stderr_again) = run(&["--verify-all", "--save", save, "--json"]);
    assert_eq!(code_again, 0, "stderr: {stderr_again}");
    assert_eq!(stdout_again, stdout, "JSON report must be deterministic");
    assert!(stderr_again.is_empty(), "{stderr_again}");

    for (file, bytes, modified) in &before {
        assert_eq!(fs::read(file).expect("read"), *bytes, "{}", file.display());
        assert_eq!(
            fs::metadata(file).and_then(|m| m.modified()).ok(),
            *modified,
            "{}",
            file.display()
        );
    }
}

#[test]
fn json_reports_corrupt_primary_with_error_code_and_bounded_message() {
    let dir = TempDir::new("json-corrupt");
    let path = rotation_chain(&dir);
    let save = path.to_str().expect("utf8");
    fs::write(&path, b"corrupt primary").expect("corrupt");
    let backup_bytes = fs::read(backup_path(&path)).expect("backup");

    let (code, stdout, stderr) = run(&["--verify-all", "--save", save, "--json"]);
    assert_eq!(code, 1, "stderr: {stderr}");
    assert!(stderr.is_empty(), "{stderr}");
    let value: serde_json::Value = serde_json::from_str(stdout.trim()).expect("json");
    assert_eq!(value["status"], "degraded");
    assert_eq!(value["files"], 3);
    assert_eq!(value["verified"], 2);
    assert_eq!(value["unverified"], 1);
    assert_eq!(value["primary"], "error");
    assert_eq!(value["newest"], "world.json.bak");
    assert_eq!(value["checksum"], sha256_hex(&backup_bytes));

    let primary = &value["chain"][0];
    assert_eq!(primary["role"], "primary");
    assert_eq!(primary["bytes"], b"corrupt primary".len());
    assert_eq!(primary["sha256"], sha256_hex(b"corrupt primary"));
    assert_eq!(primary["verify"], "save.invalid_json");
    let message = primary["error"].as_str().expect("error message");
    assert!(!message.is_empty());
    assert!(message.chars().count() <= 512, "bounded: {message}");
    assert!(value["chain"][1].get("error").is_none());
}

#[test]
fn json_handles_missing_primary_empty_chain_and_outside_files() {
    let dir = TempDir::new("json-missing");
    let path = rotation_chain(&dir);
    let save = path.to_str().expect("utf8");
    let stray = path.with_file_name("world.json.bak.11");
    fs::write(&stray, b"outside window").expect("stray");
    fs::write(path.with_file_name("world.json.bak.notes"), b"ignored").expect("notes");

    let (code, stdout, stderr) = run(&["--verify-all", "--save", save, "--json"]);
    assert_eq!(code, 0, "stderr: {stderr}");
    let value: serde_json::Value = serde_json::from_str(stdout.trim()).expect("json");
    assert_eq!(value["files"], 3, "outside numbered file is ignored");

    fs::remove_file(&path).expect("remove primary");
    let (code, stdout, stderr) = run(&["--verify-all", "--save", save, "--json"]);
    assert_eq!(code, 1, "stderr: {stderr}");
    let value: serde_json::Value = serde_json::from_str(stdout.trim()).expect("json");
    assert_eq!(value["status"], "degraded");
    assert_eq!(value["files"], 2);
    assert_eq!(value["verified"], 2);
    assert_eq!(value["unverified"], 0);
    assert_eq!(value["primary"], "error");
    assert_eq!(value["newest"], "world.json.bak");
    assert_eq!(value["chain"][0]["role"], "backup");
    assert_eq!(value["chain"][1]["role"], "backup.1");

    for (_, file) in save_chain(&path) {
        fs::remove_file(file).expect("remove backup");
    }
    let (code, stdout, stderr) = run(&["--verify-all", "--save", save, "--json"]);
    assert_eq!(code, 2, "stderr: {stderr}");
    let value: serde_json::Value = serde_json::from_str(stdout.trim()).expect("json");
    assert_eq!(value["status"], "failed");
    assert_eq!(value["files"], 0);
    assert_eq!(value["verified"], 0);
    assert_eq!(value["unverified"], 0);
    assert_eq!(value["primary"], "error");
    assert_eq!(value["newest"], "-");
    assert_eq!(value["checksum"], "-");
    assert_eq!(value["chain"].as_array().expect("chain").len(), 0);

    let (code, stdout, stderr) = run(&["--verify-all", "--save", save]);
    assert_eq!(code, 2, "stderr: {stderr}");
    assert_eq!(
        stdout,
        "SERVER_VERIFY_ALL status=failed files=0 primary=error newest=- checksum=-\n"
    );
}

#[test]
fn json_usage_errors_emit_structured_error_and_exit_three() {
    for (arguments, expected_detail) in [
        (vec!["--verify-all", "--json"], "--save PATH is required"),
        (
            vec!["--verify-all", "--json", "--save"],
            "--save requires a path",
        ),
        (
            vec!["--verify-all", "--save", "world.json", "--json", "--nope"],
            "unexpected argument",
        ),
    ] {
        let (code, stdout, stderr) = run(&arguments);
        assert_eq!(code, 3, "args: {arguments:?}");
        assert!(
            stderr.contains("SERVER_VERIFY_ALL status=error code=verify_all.usage"),
            "{stderr}"
        );
        let value: serde_json::Value = serde_json::from_str(stdout.trim()).expect("json");
        assert_eq!(value["status"], "error");
        assert_eq!(value["code"], "verify_all.usage");
        let detail = value["error"].as_str().expect("error string");
        assert!(
            detail.contains(expected_detail),
            "{detail} missing {expected_detail}"
        );
        assert!(detail.chars().count() <= 512, "bounded: {detail}");
    }

    let (code, stdout, stderr) = run(&["--verify-all", "--json", "--save"]);
    assert_eq!(code, 3);
    assert!(stdout.starts_with("{\"status\":\"error\",\"code\":\"verify_all.usage\""));
    assert!(stderr.contains("code=verify_all.usage"));
}
