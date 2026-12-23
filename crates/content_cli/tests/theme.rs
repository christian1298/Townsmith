//! CLI-level tests for `townsmith-content theme` (docs/06 §6.5).
//!
//! Every fixture is local and deterministic. The tests assert exit codes,
//! stable `THEME_CHECK` markers, the JSON success/error shape, pack-relative
//! document paths, and that the Rust rules reject exactly what the Godot
//! runtime fixtures reject.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicU64, Ordering};

use serde_json::Value;

static NEXT_DIR: AtomicU64 = AtomicU64::new(0);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-content-theme-cli-{label}-{}-{}",
            std::process::id(),
            NEXT_DIR.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).expect("create temp dir");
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
    let output = Command::new(env!("CARGO_BIN_EXE_townsmith-content"))
        .args(args)
        .output()
        .expect("run townsmith-content");
    (
        output.status.code().unwrap_or(-1),
        String::from_utf8_lossy(&output.stdout).into_owned(),
        String::from_utf8_lossy(&output.stderr).into_owned(),
    )
}

/// Write one resource pack with an optional `ui/theme` override.
fn pack(root: &Path, dir: &str, id: &str, document: Option<&str>) {
    let pack_dir = root.join(dir);
    fs::create_dir_all(&pack_dir).expect("pack dir");
    let overrides = match document {
        Some(relative) => format!(r##"{{"ui/theme":"{relative}"}}"##),
        None => r#"{"ui/icon":"icon.txt"}"#.to_string(),
    };
    let manifest = format!(
        r#"{{"format_version":1,"id":"{id}","version":"1.0.0","namespace":"theme","name":"Theme {id}","overrides":{overrides}}}"#
    );
    fs::write(pack_dir.join("resource_pack.json"), manifest).expect("manifest");
    if document.is_none() {
        fs::write(pack_dir.join("icon.txt"), "icon").expect("icon");
    }
}

fn write_document(root: &Path, dir: &str, contents: &str) {
    fs::write(root.join(dir).join("ui_theme.json"), contents).expect("theme document");
}

fn root_arg(root: &Path) -> &str {
    root.to_str().expect("utf8 path")
}

#[test]
fn validates_a_pack_tree_in_text_and_json() {
    let dir = TempDir::new("valid");
    pack(dir.path(), "alpha", "theme:alpha", Some("ui_theme.json"));
    write_document(
        dir.path(),
        "alpha",
        r##"{"format_version":1,"colors":{"accent":"#d0662b","surface":"#1a2230","border":"#4a5a6a"}}"##,
    );
    pack(dir.path(), "zeta", "theme:zeta", Some("theme/zeta.json"));
    fs::create_dir_all(dir.path().join("zeta/theme")).expect("nested dir");
    fs::write(
        dir.path().join("zeta/theme/zeta.json"),
        r##"{"format_version":1,"colors":{"accent_hover":[0.29,0.87,0.5]}}"##,
    )
    .expect("zeta document");

    let (code, stdout, stderr) = run(&["theme", root_arg(dir.path())]);
    assert_eq!(code, 0, "{stdout}{stderr}");
    assert_eq!(
        stdout.trim(),
        "THEME_CHECK status=ok packs=2 documents=2 tokens=4"
    );

    let (code, stdout, _) = run(&["theme", root_arg(dir.path()), "--json"]);
    assert_eq!(code, 0);
    let value: Value = serde_json::from_str(stdout.trim()).expect("json");
    assert_eq!(value["status"], "ok");
    assert_eq!(value["packs"], 2);
    assert_eq!(value["documents"], 2);
    assert_eq!(value["tokens"], 4);
    let records = value["records"].as_array().expect("records");
    assert_eq!(records.len(), 2);
    assert_eq!(records[0]["pack"], "theme:alpha");
    assert_eq!(records[0]["document"], "ui_theme.json");
    assert_eq!(records[0]["tokens"], 3);
    assert_eq!(
        records[0]["names"],
        serde_json::json!(["accent", "border", "surface"])
    );
    assert_eq!(records[1]["pack"], "theme:zeta");
    assert_eq!(records[1]["document"], "theme/zeta.json");
    assert_eq!(records[1]["names"], serde_json::json!(["accent_hover"]));
}

#[test]
fn every_invalid_document_fails_closed_with_the_runtime_code() {
    let cases = [
        (
            "unknown",
            r##"{"format_version":1,"colors":{"accent":"#d0662b","glow":"#ffffff"}}"##,
            "unknown token glow",
        ),
        (
            "hex",
            r##"{"format_version":1,"colors":{"accent":"#d0662g"}}"##,
            "accent must be a #RRGGBB hex color",
        ),
        (
            "type",
            r##"{"format_version":1,"colors":{"accent":42}}"##,
            "accent must be a hex string or an array of numbers",
        ),
        (
            "range",
            r##"{"format_version":1,"colors":{"surface":[0.1,1.5,0.2]}}"##,
            "surface color components must be within 0..1",
        ),
    ];
    for (label, document, message) in cases {
        let dir = TempDir::new(label);
        pack(dir.path(), "bad", "theme:bad", Some("ui_theme.json"));
        write_document(dir.path(), "bad", document);

        let (code, stdout, _) = run(&["theme", root_arg(dir.path())]);
        assert_eq!(code, 1, "{label}: {stdout}");
        assert_eq!(
            stdout.trim(),
            format!(
                "THEME_CHECK status=error code=pack_theme.invalid pack=theme:bad document=ui_theme.json message={message}"
            ),
            "{label}"
        );
    }
}

#[test]
fn json_error_shape_names_the_pack_and_document() {
    let dir = TempDir::new("json-error");
    pack(dir.path(), "bad", "theme:bad", Some("ui/theme.json"));
    fs::create_dir_all(dir.path().join("bad/ui")).expect("nested dir");
    fs::write(
        dir.path().join("bad/ui/theme.json"),
        r##"{"format_version":1,"colors":{"accent":"nope"}}"##,
    )
    .expect("document");

    let (code, stdout, _) = run(&["theme", root_arg(dir.path()), "--json"]);
    assert_eq!(code, 1);
    let value: Value = serde_json::from_str(stdout.trim()).expect("json");
    assert_eq!(value["status"], "error");
    assert_eq!(value["code"], "pack_theme.invalid");
    assert_eq!(value["pack"], "theme:bad");
    assert_eq!(value["document"], "ui/theme.json");
    assert_eq!(value["message"], "accent must be a #RRGGBB hex color");
    assert!(value["message"].as_str().expect("message").chars().count() <= 200);
}

#[test]
fn missing_theme_document_is_a_resource_pack_error() {
    let dir = TempDir::new("missing");
    pack(dir.path(), "bad", "theme:bad", Some("ui_theme.json"));

    let (code, stdout, _) = run(&["theme", root_arg(dir.path())]);
    assert_eq!(code, 2, "{stdout}");
    assert!(
        stdout.starts_with("THEME_CHECK status=error code=resource.asset_missing"),
        "{stdout}"
    );

    let (code, stdout, _) = run(&["theme", root_arg(dir.path()), "--json"]);
    assert_eq!(code, 2);
    let value: Value = serde_json::from_str(stdout.trim()).expect("json");
    assert_eq!(value["status"], "error");
    assert_eq!(value["code"], "resource.asset_missing");
    assert!(value["message"]
        .as_str()
        .expect("message")
        .contains("ui_theme.json"));
}

#[test]
fn packs_without_a_theme_are_skipped() {
    let dir = TempDir::new("skip");
    pack(dir.path(), "icons", "theme:icons", None);

    let (code, stdout, _) = run(&["theme", root_arg(dir.path()), "--json"]);
    assert_eq!(code, 0);
    let value: Value = serde_json::from_str(stdout.trim()).expect("json");
    assert_eq!(value["status"], "ok");
    assert_eq!(value["packs"], 1);
    assert_eq!(value["documents"], 0);
    assert_eq!(value["tokens"], 0);
    assert_eq!(value["records"], serde_json::json!([]));
}

#[test]
fn invalid_resource_manifest_fails_closed() {
    let dir = TempDir::new("manifest");
    fs::create_dir_all(dir.path().join("bad")).expect("pack dir");
    fs::write(dir.path().join("bad/resource_pack.json"), "{bad").expect("manifest");

    let (code, stdout, _) = run(&["theme", root_arg(dir.path())]);
    assert_eq!(code, 2);
    assert!(
        stdout.starts_with("THEME_CHECK status=error code=resource.invalid_manifest"),
        "{stdout}"
    );
}

#[test]
fn real_godot_theme_fixtures_reject_the_same_pack() {
    // The runtime smoke fixtures under godot/tests/resource_packs/pack_theme are
    // the reference for the GDScript rules; the first invalid pack in ID order
    // is theme:bad_hex.
    let root =
        Path::new(env!("CARGO_MANIFEST_DIR")).join("../../godot/tests/resource_packs/pack_theme");
    let (code, stdout, _) = run(&["theme", root.to_str().expect("utf8"), "--json"]);
    assert_eq!(code, 1, "{stdout}");
    let value: Value = serde_json::from_str(stdout.trim()).expect("json");
    assert_eq!(value["status"], "error");
    assert_eq!(value["code"], "pack_theme.invalid");
    assert_eq!(value["pack"], "theme:bad_hex");
    assert_eq!(value["document"], "ui_theme.json");
    assert_eq!(value["message"], "accent must be a #RRGGBB hex color");
}

#[test]
fn output_is_deterministic() {
    let dir = TempDir::new("deterministic");
    pack(dir.path(), "alpha", "theme:alpha", Some("ui_theme.json"));
    write_document(
        dir.path(),
        "alpha",
        r##"{"format_version":1,"colors":{"accent":"#d0662b"}}"##,
    );
    let first = run(&["theme", root_arg(dir.path()), "--json"]);
    let second = run(&["theme", root_arg(dir.path()), "--json"]);
    assert_eq!(first.0, second.0);
    assert_eq!(first.1, second.1);
}

#[test]
fn usage_errors_exit_two() {
    let (code, _, stderr) = run(&["theme"]);
    assert_eq!(code, 2);
    assert!(stderr.contains("code=usage"), "{stderr}");

    let (code, _, stderr) = run(&["theme", "--bogus"]);
    assert_eq!(code, 2);
    assert!(stderr.contains("code=usage"), "{stderr}");

    let dir = TempDir::new("usage");
    let (code, _, stderr) = run(&["theme", root_arg(dir.path()), root_arg(dir.path())]);
    assert_eq!(code, 2);
    assert!(stderr.contains("code=usage"), "{stderr}");
}
