//! CLI contract for `townsmith-content`.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicU64, Ordering};

use core_city::content_docs::ContentDocuments;
use core_city::content_loader::{discover_packs, resolve_load_order};
use core_city::content_merge::merge_content_documents;
use core_city::content_validate::validate_content_tree;
use core_city::runtime_content::{DefinitionCounts, RuntimeContent};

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

    // The shared validator the runtime uses fails the same way.
    let packs = discover_packs(dir.path()).expect("packs");
    let error = validate_content_tree(&packs).expect_err("bad pack fails closed");
    assert_eq!(error.code, "docs.unknown_material");
    assert_eq!(error.pack, "bad:pack");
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

/// The runtime view of a pack tree, built the way the server and Godot bridge
/// load it: discover, resolve order, merge documents, then build
/// [`RuntimeContent`] over an empty base.
struct RuntimeRegistry {
    packs: usize,
    order: Vec<String>,
    counts: DefinitionCounts,
    ids: Vec<String>,
    checksum: String,
}

fn runtime_registry(root: &Path) -> RuntimeRegistry {
    let packs = discover_packs(root).expect("discover");
    let order = resolve_load_order(&packs).expect("load order");
    let merged = merge_content_documents(&packs).expect("merge");
    let runtime = RuntimeContent::build(
        &ContentDocuments::empty(),
        Some(&merged.content_documents()),
    )
    .expect("runtime content");
    RuntimeRegistry {
        packs: packs.len(),
        order,
        counts: runtime.definition_counts(),
        ids: runtime.definition_ids(),
        checksum: runtime.documents_checksum(),
    }
}

#[test]
fn parity_matches_the_runtime_registry() {
    for relative in ["../../content/mods", "../../examples/mod"] {
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join(relative);
        let (code, stdout, stderr) = run(&["validate", root.to_str().expect("utf8"), "--json"]);
        assert_eq!(code, 0, "{relative}: {stdout}{stderr}");
        let value: serde_json::Value = serde_json::from_str(stdout.trim()).expect("json");
        let runtime = runtime_registry(&root);

        assert_eq!(value["status"], "ok", "{relative}");
        assert_eq!(value["packs"], runtime.packs, "{relative}");
        assert_eq!(
            value["order"],
            serde_json::json!(runtime.order),
            "{relative}"
        );
        assert_eq!(
            value["keys"],
            runtime.counts.total(),
            "{relative}: merged keys"
        );

        let registry = &value["registry"];
        assert_eq!(registry["packs"], runtime.packs, "{relative}");
        assert_eq!(
            registry["documents"],
            runtime.counts.total(),
            "{relative}: registry documents"
        );
        assert_eq!(
            registry["ids"],
            serde_json::json!(runtime.ids),
            "{relative}: namespaced id set"
        );
        assert_eq!(
            registry["checksum"], runtime.checksum,
            "{relative}: checksum"
        );

        // Document counts per kind, both merged and per pack.
        let kinds = &registry["kinds"];
        assert_eq!(kinds["materials"], runtime.counts.materials, "{relative}");
        assert_eq!(kinds["props"], runtime.counts.props, "{relative}");
        assert_eq!(kinds["rooms"], runtime.counts.rooms, "{relative}");
        assert_eq!(kinds["recipes"], runtime.counts.recipes, "{relative}");
        assert_eq!(kinds["buildings"], runtime.counts.buildings, "{relative}");
        assert_eq!(kinds["tech"], runtime.counts.tech, "{relative}");

        let records = value["records"].as_array().expect("records");
        let document_total: usize = records
            .iter()
            .map(|record| record["documents"].as_u64().expect("documents") as usize)
            .sum();
        assert_eq!(
            value["documents"], document_total,
            "{relative}: per-pack documents add up"
        );
    }
}
