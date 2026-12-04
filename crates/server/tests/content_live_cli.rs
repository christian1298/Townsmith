//! CLI contract for `--live-pack` resolution (D-045).

use std::path::PathBuf;
use std::process::Command;

fn binary() -> &'static str {
    env!("CARGO_BIN_EXE_townsmith-server")
}

fn packs_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("..")
        .join("..")
        .join("content")
        .join("mods")
}

#[test]
fn check_live_pack_prints_identity() {
    let output = Command::new(binary())
        .arg("--check-content-packs")
        .arg(packs_dir())
        .arg("--live-pack")
        .arg("copper:age")
        .output()
        .expect("run");
    assert!(
        output.status.success(),
        "stderr: {}",
        String::from_utf8_lossy(&output.stderr)
    );
    let stdout = String::from_utf8_lossy(&output.stdout);
    assert!(
        stdout.contains("SERVER_CONTENT_PACKS packs=2"),
        "missing pack marker: {stdout}"
    );
    let live = stdout
        .lines()
        .find(|line| line.starts_with("SERVER_CONTENT_LIVE "))
        .unwrap_or_else(|| panic!("missing live marker: {stdout}"));
    assert!(
        live.starts_with("SERVER_CONTENT_LIVE pack=copper:age version=0.1.0 "),
        "{live}"
    );
    assert!(live.contains("definitions=11"), "{live}");
    assert!(
        live.contains(
            "checksum=blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0"
        ),
        "{live}"
    );
    assert!(live.ends_with(" status=ok"), "{live}");
}

#[test]
fn unknown_live_pack_fails_closed() {
    let output = Command::new(binary())
        .arg("--check-content-packs")
        .arg(packs_dir())
        .arg("--live-pack")
        .arg("missing:pack")
        .output()
        .expect("run");
    assert_eq!(output.status.code(), Some(2));
    let stderr = String::from_utf8_lossy(&output.stderr);
    assert!(
        stderr.contains("SERVER_CONTENT_LIVE status=error code=content.live_pack_missing"),
        "{stderr}"
    );
}

#[test]
fn live_pack_without_packs_directory_fails_closed() {
    let output = Command::new(binary())
        .arg("--listen")
        .arg("0")
        .arg("--live-pack")
        .arg("copper:age")
        .output()
        .expect("run");
    assert_eq!(output.status.code(), Some(2));
    let stderr = String::from_utf8_lossy(&output.stderr);
    assert!(
        stderr.contains("SERVER_CONTENT_LIVE status=error code=content.packs_required"),
        "{stderr}"
    );
}
