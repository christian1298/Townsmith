//! `townsmith-server --status` is a read-only one-shot over the heartbeat file:
//! exit 0 for a fresh snapshot, 1 for partial, 2 for usage errors, and never a
//! listener connection.

use std::path::{Path, PathBuf};
use std::process::{Command, Output};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const SERVER: &str = env!("CARGO_BIN_EXE_townsmith-server");

struct TempDir(PathBuf);

impl TempDir {
    fn new(name: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-status-cli-{}-{name}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&path);
        std::fs::create_dir_all(&path).expect("temp status directory");
        Self(path)
    }

    fn file(&self, name: &str) -> PathBuf {
        self.0.join(name)
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn run(args: &[&str]) -> Output {
    Command::new(SERVER)
        .args(args)
        .output()
        .expect("run townsmith-server")
}

fn stdout(output: &Output) -> String {
    String::from_utf8_lossy(&output.stdout).into_owned()
}

fn heartbeat_json(save_path: &str) -> String {
    let escaped = save_path.replace('\\', "\\\\").replace('"', "\\\"");
    format!(
        r#"{{"format_version":1,"version":"9.9.9","commit":"abc1234","pid":{},"started_unix":100,"updated_unix":160,"tick":23,"day":4,"clients":3,"agents":0,"cohorts":0,"population":3277,"tps":2.5,"tps_window_size":12,"tps_samples":3,"tps_avg":1.667,"tps_min":1.0,"tps_max":2.5,"save_path":"{escaped}","save_bytes":576,"last_save_unix":150}}"#,
        std::process::id()
    )
}

fn write_heartbeat(path: &Path) {
    let save = path.with_file_name("world.json");
    std::fs::write(path, heartbeat_json(&save.to_string_lossy())).expect("write heartbeat");
}

fn set_mtime(path: &Path, unix_seconds: u64) {
    let file = std::fs::File::options()
        .write(true)
        .open(path)
        .expect("open heartbeat");
    let times =
        std::fs::FileTimes::new().set_modified(UNIX_EPOCH + Duration::from_secs(unix_seconds));
    file.set_times(times).expect("set heartbeat mtime");
}

fn now_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(1, |elapsed| elapsed.as_secs().max(1))
}

#[test]
fn missing_heartbeat_is_partial_with_dashes_and_nulls() {
    let dir = TempDir::new("missing");
    let path = dir.file("absent.status.json");
    let output = run(&["--status", "--status-file", path.to_str().unwrap()]);
    assert_eq!(output.status.code(), Some(1));
    let raw = stdout(&output);
    let line = raw.trim_end();
    assert!(line.starts_with("SERVER_STATUS status=partial "), "{line}");
    assert!(line.contains(" tick=- day=- clients=- "), "{line}");
    assert!(
        line.ends_with(
            " tps=- save=- pid=- pid_alive=- tps_window_size=- tps_samples=- tps_avg=- tps_min=- tps_max=- save_footprint=unavailable save_primary_bytes=- save_backup_count=- save_backup_bytes=- save_total_bytes=- save_footprint_reason=heartbeat_unavailable save_footprint_files=0 content=- content_pack=- content_version=- content_checksum=- auth=- bans_configured=- tls_enabled=-"
        ),
        "{line}"
    );
    let json_output = run(&[
        "--status",
        "--json",
        "--status-file",
        path.to_str().unwrap(),
    ]);
    assert_eq!(json_output.status.code(), Some(1));
    let json: serde_json::Value =
        serde_json::from_str(stdout(&json_output).trim()).expect("valid json");
    assert_eq!(json["status"], "partial");
    for key in [
        "tick",
        "day",
        "clients",
        "agents",
        "cohorts",
        "population",
        "tps",
        "pid",
        "pid_alive",
        "tps_window_size",
        "tps_samples",
        "tps_avg",
        "tps_min",
        "tps_max",
        "content",
        "auth",
        "bans_configured",
        "tls_enabled",
    ] {
        assert!(json[key].is_null(), "{key} must be null");
    }
}

#[test]
fn fresh_heartbeat_is_ok_and_stale_is_partial() {
    let dir = TempDir::new("fresh");
    let path = dir.file("world.status.json");
    std::fs::write(dir.file("world.json"), vec![b' '; 576]).expect("write primary save");
    std::fs::write(dir.file("world.json.bak"), vec![b' '; 24]).expect("write backup save");
    std::fs::write(dir.file("world.json.bak.1"), vec![b' '; 10]).expect("write rotation");
    write_heartbeat(&path);

    let fresh = run(&["--status", "--status-file", path.to_str().unwrap()]);
    assert_eq!(fresh.status.code(), Some(0));
    let raw = stdout(&fresh);
    let line = raw.trim_end();
    assert!(
        line.starts_with("SERVER_STATUS status=ok "),
        "unexpected line: {line}"
    );
    assert!(line.contains(" tick=23 day=4 clients=3 agents=0 cohorts=0 population=3277 "));
    assert!(line.contains(" tps=2.5 save=world.json pid="), "{line}");
    let alive = if cfg!(target_os = "linux") {
        "true"
    } else {
        "-"
    };
    assert!(
        line.ends_with(&format!(
            " pid_alive={alive} tps_window_size=12 tps_samples=3 tps_avg=1.667 tps_min=1.000 tps_max=2.500 save_footprint=ok save_primary_bytes=576 save_backup_count=2 save_backup_bytes=34 save_total_bytes=610 save_footprint_reason=- save_footprint_files=3 content=- content_pack=- content_version=- content_checksum=- auth=- bans_configured=- tls_enabled=-"
        )),
        "{line}"
    );

    let json_output = run(&[
        "--status",
        "--json",
        "--status-file",
        path.to_str().unwrap(),
    ]);
    assert_eq!(json_output.status.code(), Some(0));
    let json: serde_json::Value =
        serde_json::from_str(stdout(&json_output).trim()).expect("valid json");
    for key in [
        "status",
        "version",
        "commit",
        "tick",
        "day",
        "clients",
        "agents",
        "cohorts",
        "population",
        "tps",
        "tps_window_size",
        "tps_samples",
        "tps_avg",
        "tps_min",
        "tps_max",
        "save",
        "uptime",
        "bytes",
        "last_save_unix",
        "pid",
        "pid_alive",
        "save_footprint",
        "content",
        "auth",
        "bans_configured",
        "tls_enabled",
    ] {
        assert!(json.get(key).is_some(), "{key} must be present");
    }
    for key in ["content", "auth", "bans_configured", "tls_enabled"] {
        assert!(json[key].is_null(), "legacy heartbeat {key} must be null");
    }
    let footprint = &json["save_footprint"];
    for key in [
        "status",
        "reason",
        "save_path",
        "directory",
        "primary_bytes",
        "backup_count",
        "backup_bytes",
        "total_bytes",
        "files",
    ] {
        assert!(
            footprint.get(key).is_some(),
            "save_footprint.{key} must be present"
        );
    }
    assert_eq!(footprint["status"], "ok");
    assert_eq!(footprint["primary_bytes"], 576);
    assert_eq!(footprint["backup_count"], 2);
    assert_eq!(footprint["backup_bytes"], 34);
    assert_eq!(footprint["total_bytes"], 610);
    assert_eq!(footprint["files"].as_array().map(Vec::len), Some(3));
    assert_eq!(json["tick"], 23);
    assert_eq!(json["bytes"], 576);
    assert_eq!(json["last_save_unix"], 150);
    assert_eq!(json["pid"], std::process::id());
    assert_eq!(json["tps_window_size"], 12);
    assert_eq!(json["tps_samples"], 3);
    assert_eq!(json["tps_avg"], 1.667);
    assert_eq!(json["tps_min"], 1.0);
    assert_eq!(json["tps_max"], 2.5);
    #[cfg(target_os = "linux")]
    assert_eq!(json["pid_alive"], true);
    #[cfg(not(target_os = "linux"))]
    assert!(json["pid_alive"].is_null());

    set_mtime(&path, now_secs().saturating_sub(60));
    let stale = run(&["--status", "--status-file", path.to_str().unwrap()]);
    assert_eq!(stale.status.code(), Some(1));
    assert!(
        stdout(&stale).starts_with("SERVER_STATUS status=partial "),
        "stale heartbeat must be partial"
    );
}

#[test]
fn heartbeat_identity_fields_report_live_content_auth_bans_and_tls() {
    let dir = TempDir::new("identity");
    let path = dir.file("world.status.json");
    let now = now_secs();
    let save = dir.file("world.json");
    std::fs::write(&save, vec![b' '; 576]).expect("write primary save");
    let escaped_save = save
        .to_string_lossy()
        .replace('\\', "\\\\")
        .replace('"', "\\\"");
    let body = format!(
        r#"{{"format_version":1,"version":"9.9.9","commit":"abc1234","pid":{},"started_unix":{},"updated_unix":{},"tick":23,"day":4,"clients":3,"agents":0,"cohorts":0,"population":3277,"tps":2.5,"tps_window_size":12,"tps_samples":3,"tps_avg":1.667,"tps_min":1.0,"tps_max":2.5,"save_path":"{escaped_save}","save_bytes":576,"last_save_unix":150,"content":{{"kind":"live","pack":"copper:age","version":"0.1.0","checksum":"blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0"}},"auth":true,"bans_configured":true,"tls_enabled":true}}"#,
        std::process::id(),
        now.saturating_sub(10),
        now
    );
    std::fs::write(&path, body).expect("write heartbeat");

    let text = run(&["--status", "--status-file", path.to_str().unwrap()]);
    assert_eq!(text.status.code(), Some(0));
    let line = stdout(&text);
    let line = line.trim_end();
    assert!(
        line.ends_with(
            " content=live content_pack=copper:age content_version=0.1.0 content_checksum=blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0 auth=true bans_configured=true tls_enabled=true"
        ),
        "{line}"
    );

    let json_output = run(&[
        "--status",
        "--json",
        "--status-file",
        path.to_str().unwrap(),
    ]);
    assert_eq!(json_output.status.code(), Some(0));
    let json: serde_json::Value =
        serde_json::from_str(stdout(&json_output).trim()).expect("valid json");
    assert_eq!(json["content"]["kind"], "live");
    assert_eq!(json["content"]["pack"], "copper:age");
    assert_eq!(json["content"]["version"], "0.1.0");
    assert_eq!(
        json["content"]["checksum"],
        "blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0"
    );
    assert_eq!(json["auth"], true);
    assert_eq!(json["bans_configured"], true);
    assert_eq!(json["tls_enabled"], true);
}

#[test]
fn usage_errors_exit_two_without_writing() {
    let dir = TempDir::new("usage");
    let path = dir.file("world.status.json");

    let equals = run(&["--status=1"]);
    assert_eq!(equals.status.code(), Some(2));

    let dangling = run(&["--status", "--status-file"]);
    assert_eq!(dangling.status.code(), Some(2));

    let prefixed = run(&["--status", "--status-file=/tmp/x.json"]);
    assert_eq!(prefixed.status.code(), Some(2));

    assert!(!path.exists(), "status never creates the heartbeat");
}
