//! CLI-level tests for `townsmith-content definitions`.
//!
//! Every fixture is local and deterministic. The tests assert strict JSON,
//! deterministic ordering and bytes, shared-core definition parity, filters,
//! bounded output, stable error codes/exit 2, and read-only behavior.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicU64, Ordering};

use core_city::content_docs::ContentDocuments;
use core_city::content_loader::{discover_packs, ContentPack};
use core_city::content_merge::merge_content_documents;
use core_city::runtime_content::RuntimeContent;
use serde_json::{json, Value};

static NEXT_DIR: AtomicU64 = AtomicU64::new(0);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-content-definitions-{label}-{}-{}",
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

fn repo_root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
}

fn repo_path(relative: &str) -> PathBuf {
    repo_root().join(relative)
}

fn arg(path: &Path) -> &str {
    path.to_str().expect("utf8 path")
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

fn parse_json(stdout: &str) -> Value {
    serde_json::from_str(stdout.trim_end()).unwrap_or_else(|error| {
        panic!("strict JSON parse failed: {error}\nstdout={stdout:?}");
    })
}

fn runtime_for_root(root: &Path) -> RuntimeContent {
    let packs = discover_packs(root).expect("discover packs");
    let merged = merge_content_documents(&packs).expect("merge documents");
    RuntimeContent::build(
        &ContentDocuments::empty(),
        Some(&merged.content_documents()),
    )
    .expect("runtime content")
}

fn runtime_for_pack(root: &Path) -> RuntimeContent {
    let pack = ContentPack::from_dir(root).expect("pack manifest");
    let merged = merge_content_documents(std::slice::from_ref(&pack)).expect("merge documents");
    RuntimeContent::build(
        &ContentDocuments::empty(),
        Some(&merged.content_documents()),
    )
    .expect("runtime content")
}

fn runtime_for_base(root: &Path) -> RuntimeContent {
    let documents = ContentDocuments::from_pack_dir(root).expect("base documents");
    RuntimeContent::build(&documents, None).expect("base runtime")
}

fn write_pack(root: &Path, dir: &str, id: &str, version: &str) {
    let pack_dir = root.join(dir);
    fs::create_dir_all(&pack_dir).expect("pack dir");
    fs::write(
        pack_dir.join("mod.json"),
        format!(r#"{{"format_version":1,"id":"{id}","version":"{version}"}}"#),
    )
    .expect("manifest");
}

fn material_entry(id: &str) -> String {
    format!(
        r#"{{"id":"{id}","name_key":"content.material.item","category":"metal","density_kg_m3":7850,"color":[0.5,0.5,0.5],"cost_per_litre":1.0,"tags":[],"draft":false}}"#
    )
}

fn snapshot_tree(root: &Path) -> Vec<(String, Vec<u8>)> {
    fn visit(base: &Path, path: &Path, out: &mut Vec<(String, Vec<u8>)>) {
        let mut entries: Vec<_> = fs::read_dir(path)
            .expect("read dir")
            .map(|entry| entry.expect("entry").path())
            .collect();
        entries.sort();
        for entry in entries {
            if entry.is_dir() {
                visit(base, &entry, out);
            } else {
                let relative = entry
                    .strip_prefix(base)
                    .expect("relative")
                    .to_string_lossy()
                    .replace('\\', "/");
                out.push((relative, fs::read(&entry).expect("read file")));
            }
        }
    }
    let mut out = Vec::new();
    visit(root, root, &mut out);
    out
}

#[test]
fn json_full_listing_matches_shared_runtime_for_mods_root() {
    let root = repo_path("content/mods");
    let runtime = runtime_for_root(&root);
    let (code, stdout, stderr) = run_cli(&["definitions", arg(&root), "--json"]);
    assert_eq!(code, 0, "stderr: {stderr}");
    assert!(stderr.is_empty(), "{stderr}");
    assert_eq!(stdout.trim_end().lines().count(), 1, "{stdout}");
    assert!(!stdout.contains("NaN"), "{stdout}");
    assert!(!stdout.contains("Infinity"), "{stdout}");

    let value = parse_json(&stdout);
    assert_eq!(value["status"], "ok");
    assert_eq!(value["packs"], 2);
    assert_eq!(value["order"], json!(["copper:age", "example:copper_age"]));
    assert_eq!(value["definitions"], runtime.definition_counts().total());
    assert_eq!(value["definitions"], 19);
    assert_eq!(value["matched"], 19);
    assert_eq!(value["returned"], 19);
    assert_eq!(value["omitted"], 0);
    assert_eq!(value["truncated"], false);
    assert_eq!(value["limit"], 4096);
    assert_eq!(value["checksum"], runtime.documents_checksum());
    assert_eq!(
        value["checksum"],
        "blake3:e19727bb71e409a2fda51a5392d296c757e6bf8b82aab7bdb01e7e9e707f69d2"
    );
    assert_eq!(
        value["kinds"],
        json!({
            "materials": 6,
            "props": 6,
            "rooms": 4,
            "recipes": 1,
            "buildings": 1,
            "tech": 1,
        })
    );
    assert_eq!(
        value["filters"],
        json!({"kind": null, "id": null, "pack": null, "namespace": null})
    );

    let entries = value["entries"].as_array().expect("entries");
    assert_eq!(entries.len(), 19);
    let kinds_order = [
        "materials",
        "props",
        "rooms",
        "recipes",
        "buildings",
        "tech",
    ];
    let mut last = (-1i32, "");
    let mut seen = std::collections::BTreeSet::new();
    for entry in entries {
        let kind = entry["kind"].as_str().expect("kind");
        let id = entry["id"].as_str().expect("id");
        let kind_index = kinds_order
            .iter()
            .position(|candidate| candidate == &kind)
            .expect("known kind") as i32;
        let current = (kind_index, id);
        assert!(
            (last.0, last.1) <= current,
            "entries are sorted by kind then id: {last:?} then {current:?}"
        );
        last = (kind_index, id);
        assert!(seen.insert((kind.to_string(), id.to_string())));

        assert_eq!(entry["source"], "live");
        assert_eq!(
            entry["name"],
            runtime.definition_name_key(kind, id).expect("name key")
        );
        assert_eq!(
            entry["definition"],
            runtime.definition_value(kind, id).expect("definition")
        );
        let pack_id = entry["pack_id"].as_str().expect("pack id");
        assert!(
            pack_id == "copper:age" || pack_id == "example:copper_age",
            "{pack_id}"
        );
        assert_eq!(entry["pack_version"], "0.1.0");
    }
    for kind in kinds_order {
        assert!(entries.iter().any(|entry| entry["kind"] == kind), "{kind}");
    }
}

#[test]
fn base_directory_lists_base_provenance_and_empty_kinds() {
    let root = repo_path("content/base");
    let runtime = runtime_for_base(&root);

    let (code, stdout, stderr) = run_cli(&["definitions", arg(&root), "--json"]);
    assert_eq!(code, 0, "stderr: {stderr}");
    assert!(stderr.is_empty(), "{stderr}");
    let value = parse_json(&stdout);
    assert_eq!(value["status"], "ok");
    assert_eq!(value["packs"], 0);
    assert_eq!(value["order"], json!([]));
    assert_eq!(value["definitions"], runtime.definition_counts().total());
    assert_eq!(value["definitions"], 23);
    assert_eq!(value["matched"], 23);
    assert_eq!(value["returned"], 23);
    assert_eq!(value["checksum"], runtime.documents_checksum());
    assert_eq!(
        value["kinds"],
        json!({
            "materials": 8,
            "props": 8,
            "rooms": 7,
            "recipes": 0,
            "buildings": 0,
            "tech": 0,
        })
    );
    let entries = value["entries"].as_array().expect("entries");
    assert_eq!(entries.len(), 23);
    for entry in entries {
        let kind = entry["kind"].as_str().expect("kind");
        let id = entry["id"].as_str().expect("id");
        assert!(id.starts_with("base:"), "{id}");
        assert_eq!(entry["source"], "base");
        assert_eq!(entry["pack_id"], Value::Null);
        assert_eq!(entry["pack_version"], Value::Null);
        assert_eq!(
            entry["name"],
            runtime.definition_name_key(kind, id).expect("name key")
        );
        assert_eq!(
            entry["definition"],
            runtime.definition_value(kind, id).expect("definition")
        );
    }

    let (code, stdout, _) = run_cli(&["definitions", arg(&root), "--kind", "recipes", "--json"]);
    assert_eq!(code, 0);
    let value = parse_json(&stdout);
    assert_eq!(value["status"], "ok");
    assert_eq!(value["definitions"], 23);
    assert_eq!(value["matched"], 0);
    assert_eq!(value["returned"], 0);
    assert_eq!(value["entries"], json!([]));

    let (code, stdout, stderr) = run_cli(&["definitions", arg(&root)]);
    assert_eq!(code, 0, "stderr: {stderr}");
    let lines: Vec<&str> = stdout.lines().collect();
    assert_eq!(lines.len(), 24, "{stdout}");
    assert!(lines[0].starts_with("DEFINITION kind=materials id=base:brick"));
    assert!(lines[0].contains(" source=base pack=- version=- definition="));
    assert!(lines[23].starts_with(
        "CONTENT_DEFINITIONS status=ok packs=0 order= definitions=23 matched=23 returned=23 omitted=0"
    ));
}

#[test]
fn direct_pack_kind_filter_covers_all_six_kinds() {
    let root = repo_path("content/mods/copper-age");
    let runtime = runtime_for_pack(&root);
    let expected = [
        ("materials", 3),
        ("props", 3),
        ("rooms", 2),
        ("recipes", 1),
        ("buildings", 1),
        ("tech", 1),
    ];

    for (kind, count) in expected {
        let (code, stdout, stderr) =
            run_cli(&["definitions", arg(&root), "--kind", kind, "--json"]);
        assert_eq!(code, 0, "{kind}: {stderr}");
        assert!(stderr.is_empty(), "{kind}: {stderr}");
        let value = parse_json(&stdout);
        assert_eq!(value["status"], "ok", "{kind}");
        assert_eq!(value["packs"], 1, "{kind}");
        assert_eq!(value["order"], json!(["copper:age"]), "{kind}");
        assert_eq!(value["definitions"], 11, "{kind}");
        assert_eq!(value["matched"], count, "{kind}");
        assert_eq!(value["returned"], count, "{kind}");
        assert_eq!(
            value["checksum"],
            "blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0",
            "{kind}"
        );
        let entries = value["entries"].as_array().expect("entries");
        assert_eq!(entries.len() as u64, count, "{kind}");
        for entry in entries {
            assert_eq!(entry["kind"], kind);
            let id = entry["id"].as_str().expect("id");
            assert!(id.starts_with("copper:"), "{id}");
            assert_eq!(entry["source"], "live");
            assert_eq!(entry["pack_id"], "copper:age");
            assert_eq!(entry["pack_version"], "0.1.0");
            assert_eq!(
                entry["name"],
                runtime.definition_name_key(kind, id).expect("name key")
            );
            assert_eq!(
                entry["definition"],
                runtime.definition_value(kind, id).expect("definition")
            );
        }
    }

    let (code, auto, _) = run_cli(&["definitions", arg(&root), "--json"]);
    assert_eq!(code, 0);
    let (code, explicit, _) = run_cli(&["definitions", "--pack-dir", arg(&root), "--json"]);
    assert_eq!(code, 0);
    assert_eq!(auto, explicit, "auto and --pack-dir agree");
    let (code, root_auto, _) = run_cli(&["definitions", arg(&repo_path("content/mods")), "--json"]);
    assert_eq!(code, 0);
    let (code, root_explicit, _) = run_cli(&[
        "definitions",
        "--root",
        arg(&repo_path("content/mods")),
        "--json",
    ]);
    assert_eq!(code, 0);
    assert_eq!(root_auto, root_explicit, "auto and --root agree");
}

#[test]
fn id_filter_found_and_missing() {
    let root = repo_path("content/mods");
    let (code, stdout, _) = run_cli(&[
        "definitions",
        arg(&root),
        "--kind",
        "buildings",
        "--id",
        "copper:smelter_house",
        "--json",
    ]);
    assert_eq!(code, 0);
    let value = parse_json(&stdout);
    assert_eq!(value["status"], "ok");
    assert_eq!(value["definitions"], 19);
    assert_eq!(value["matched"], 1);
    assert_eq!(value["returned"], 1);
    let entries = value["entries"].as_array().expect("entries");
    assert_eq!(entries.len(), 1);
    let entry = &entries[0];
    assert_eq!(entry["kind"], "buildings");
    assert_eq!(entry["id"], "copper:smelter_house");
    assert_eq!(entry["name"], "content.building.smelter_house");
    assert_eq!(entry["source"], "live");
    assert_eq!(entry["pack_id"], "copper:age");
    assert_eq!(entry["pack_version"], "0.1.0");
    assert_eq!(
        entry["definition"],
        json!({
            "id": "copper:smelter_house",
            "name_key": "content.building.smelter_house",
            "footprint": [3, 4],
            "stories": 1,
            "rooms": ["copper:smelter_floor", "copper:ingot_store"],
            "materials": [
                {"material": "copper:copper_ingot", "quantity": 40},
                {"material": "copper:patinated_copper_roof", "quantity": 16}
            ],
        })
    );

    let (code, stdout, _) =
        run_cli(&["definitions", arg(&root), "--id", "copper:absent", "--json"]);
    assert_eq!(code, 0);
    let value = parse_json(&stdout);
    assert_eq!(value["status"], "ok");
    assert_eq!(value["matched"], 0);
    assert_eq!(value["returned"], 0);
    assert_eq!(value["entries"], json!([]));

    let (code, stdout, _) = run_cli(&["definitions", arg(&root), "--id", "copper:absent"]);
    assert_eq!(code, 0);
    assert!(!stdout.contains("DEFINITION "), "{stdout}");
    assert!(
        stdout.contains("matched=0 returned=0 omitted=0"),
        "{stdout}"
    );
}

#[test]
fn pack_and_namespace_filters_select_expected_sources() {
    let root = repo_path("content/mods");

    let (code, stdout, _) = run_cli(&[
        "definitions",
        arg(&root),
        "--pack",
        "example:copper_age",
        "--json",
    ]);
    assert_eq!(code, 0);
    let value = parse_json(&stdout);
    assert_eq!(value["matched"], 8);
    assert_eq!(value["returned"], 8);
    for entry in value["entries"].as_array().expect("entries") {
        assert_eq!(entry["pack_id"], "example:copper_age");
        assert_eq!(entry["pack_version"], "0.1.0");
        assert_eq!(entry["source"], "live");
    }

    let (code, stdout, _) = run_cli(&[
        "definitions",
        arg(&root),
        "--namespace",
        "copper",
        "--kind",
        "tech",
        "--json",
    ]);
    assert_eq!(code, 0);
    let value = parse_json(&stdout);
    assert_eq!(value["matched"], 1);
    assert_eq!(value["entries"][0]["id"], "copper:copper_smelting");

    let (code, stdout, _) = run_cli(&[
        "definitions",
        arg(&root),
        "--pack",
        "copper",
        "--kind",
        "recipes",
        "--json",
    ]);
    assert_eq!(code, 0);
    let value = parse_json(&stdout);
    assert_eq!(value["matched"], 1);
    assert_eq!(value["entries"][0]["id"], "copper:smelt_copper_ingot");

    let (code, stdout, _) = run_cli(&[
        "definitions",
        arg(&repo_path("content/base")),
        "--pack",
        "base",
        "--kind",
        "materials",
        "--json",
    ]);
    assert_eq!(code, 0);
    let value = parse_json(&stdout);
    assert_eq!(value["matched"], 8);
    assert_eq!(value["returned"], 8);
    for entry in value["entries"].as_array().expect("entries") {
        assert_eq!(entry["source"], "base");
    }

    let (code, stdout, _) = run_cli(&["definitions", arg(&root), "--pack", "ghost", "--json"]);
    assert_eq!(code, 0);
    let value = parse_json(&stdout);
    assert_eq!(value["status"], "ok");
    assert_eq!(value["matched"], 0);
    assert_eq!(value["returned"], 0);

    let example_root = repo_path("examples/mod");
    let (code, stdout, stderr) = run_cli(&["definitions", arg(&example_root), "--json"]);
    assert_eq!(code, 0, "{stderr}");
    let value = parse_json(&stdout);
    assert_eq!(value["status"], "ok");
    assert_eq!(value["packs"], 1);
    assert_eq!(value["order"], json!(["tutorial:town"]));
    assert_eq!(value["definitions"], 3);
    assert_eq!(value["matched"], 3);
    assert_eq!(value["returned"], 3);
    for entry in value["entries"].as_array().expect("entries") {
        assert_eq!(entry["pack_id"], "tutorial:town");
        assert_eq!(entry["pack_version"], "0.1.0");
        assert_eq!(entry["source"], "live");
    }
}

#[test]
fn unknown_kind_and_bad_arguments_exit_two() {
    let root = repo_path("content/mods");

    let (code, stdout, stderr) = run_cli(&["definitions", arg(&root), "--kind", "unknown"]);
    assert_eq!(code, 2);
    assert!(stdout.is_empty(), "{stdout}");
    assert!(
        stderr.contains("CONTENT_DEFINITIONS status=error code=content.definition_kind"),
        "{stderr}"
    );
    assert!(stderr.contains("unknown kind `unknown`"), "{stderr}");

    let (code, stdout, stderr) =
        run_cli(&["definitions", arg(&root), "--kind", "material", "--json"]);
    assert_eq!(code, 2);
    let value = parse_json(&stdout);
    assert_eq!(value["status"], "error");
    assert_eq!(value["code"], "content.definition_kind");
    assert!(value["message"]
        .as_str()
        .expect("message")
        .contains("materials"));
    assert!(stderr.contains("code=content.definition_kind"), "{stderr}");

    let (code, stdout, stderr) = run_cli(&["definitions", arg(&root), "--bogus"]);
    assert_eq!(code, 2);
    assert!(stdout.is_empty(), "{stdout}");
    assert!(
        stderr.contains("CONTENT_CLI status=error code=usage"),
        "{stderr}"
    );
    assert!(stderr.contains("unknown option `--bogus`"), "{stderr}");

    let (code, stdout, stderr) = run_cli(&["definitions"]);
    assert_eq!(code, 2);
    assert!(stdout.is_empty(), "{stdout}");
    assert!(stderr.contains("code=usage"), "{stderr}");
    assert!(stderr.contains("missing content directory"), "{stderr}");

    let (code, _, stderr) = run_cli(&[
        "definitions",
        arg(&root),
        "--kind",
        "materials",
        "--kind",
        "props",
    ]);
    assert_eq!(code, 2);
    assert!(stderr.contains("code=usage"), "{stderr}");
    assert!(stderr.contains("more than once"), "{stderr}");

    let (code, _, stderr) = run_cli(&["definitions", arg(&root), "--root", arg(&root)]);
    assert_eq!(code, 2);
    assert!(stderr.contains("expected 1 content path"), "{stderr}");

    let (code, stdout, stderr) = run_cli(&["definitions", "--help"]);
    assert_eq!(code, 0);
    assert!(stderr.is_empty(), "{stderr}");
    assert!(
        stdout.contains("usage: townsmith-content definitions"),
        "{stdout}"
    );
    assert!(stdout.contains("--kind KIND"), "{stdout}");
    assert!(stdout.contains("--pack-dir"), "{stdout}");
}

#[test]
fn missing_and_invalid_sources_fail_with_stable_codes() {
    let temp = TempDir::new("errors");
    let missing = temp.path().join("missing");
    let (code, stdout, stderr) = run_cli(&["definitions", arg(&missing)]);
    assert_eq!(code, 2);
    assert!(stdout.is_empty(), "{stdout}");
    assert!(
        stderr.contains("CONTENT_DEFINITIONS status=error code=content.directory_missing"),
        "{stderr}"
    );

    let (code, stdout, stderr) = run_cli(&["definitions", arg(&missing), "--json"]);
    assert_eq!(code, 2);
    let value = parse_json(&stdout);
    assert_eq!(value["status"], "error");
    assert_eq!(value["code"], "content.directory_missing");
    assert!(
        stderr.contains("code=content.directory_missing"),
        "{stderr}"
    );

    let file = temp.path().join("not-a-dir.json");
    fs::write(&file, "{}").expect("file");
    let (code, stdout, stderr) = run_cli(&["definitions", arg(&file), "--json"]);
    assert_eq!(code, 2);
    let value = parse_json(&stdout);
    assert_eq!(value["status"], "error");
    assert_eq!(value["code"], "content.not_a_directory");
    assert!(stderr.contains("code=content.not_a_directory"), "{stderr}");

    let bad_manifest_root = temp.path().join("bad-manifest");
    write_pack(&bad_manifest_root, "broken", "broken:pack", "1.0.0");
    fs::write(bad_manifest_root.join("broken").join("mod.json"), "{bad").expect("bad manifest");
    let (code, stdout, stderr) = run_cli(&["definitions", arg(&bad_manifest_root), "--json"]);
    assert_eq!(code, 2);
    let value = parse_json(&stdout);
    assert_eq!(value["code"], "content.invalid_manifest");
    assert!(stderr.contains("code=content.invalid_manifest"), "{stderr}");

    let bad_doc_root = temp.path().join("bad-doc");
    write_pack(&bad_doc_root, "broken", "broken:pack", "1.0.0");
    fs::write(bad_doc_root.join("broken").join("materials.json"), "{bad").expect("bad document");
    let (code, stdout, stderr) = run_cli(&["definitions", arg(&bad_doc_root), "--json"]);
    assert_eq!(code, 2);
    let value = parse_json(&stdout);
    assert_eq!(value["code"], "docs.invalid_json");
    assert!(stderr.contains("code=docs.invalid_json"), "{stderr}");

    let bad_ref_root = temp.path().join("bad-ref");
    write_pack(&bad_ref_root, "broken", "broken:pack", "1.0.0");
    fs::write(
        bad_ref_root.join("broken").join("recipes.json"),
        r#"{"format_version":1,"recipes":[{"id":"broken:recipe","name_key":"content.recipe.test","inputs":[{"material":"broken:missing","quantity":1}],"outputs":[{"material":"broken:missing","quantity":1}],"seconds":1}]}"#,
    )
    .expect("bad recipe reference");
    let (code, stdout, stderr) = run_cli(&["definitions", arg(&bad_ref_root), "--json"]);
    assert_eq!(code, 2);
    let value = parse_json(&stdout);
    assert_eq!(value["code"], "docs.unknown_material");
    assert!(stderr.contains("code=docs.unknown_material"), "{stderr}");
}

#[test]
fn filters_and_output_are_byte_identical_and_inputs_unchanged() {
    let temp = TempDir::new("deterministic");
    // Directory names sort opposite to pack IDs, proving output follows pack
    // IDs and definition ordering rather than filesystem order.
    write_pack(temp.path(), "z-dir", "alpha:pack", "1.0.0");
    write_pack(temp.path(), "a-dir", "beta:pack", "1.0.0");
    fs::write(
        temp.path().join("z-dir").join("materials.json"),
        format!(
            r#"{{"format_version":1,"materials":[{}]}}"#,
            material_entry("alpha:steel")
        ),
    )
    .expect("alpha materials");
    fs::write(
        temp.path().join("a-dir").join("materials.json"),
        format!(
            r#"{{"format_version":1,"materials":[{}]}}"#,
            material_entry("beta:steel")
        ),
    )
    .expect("beta materials");
    let before = snapshot_tree(temp.path());

    let (code, first, stderr) = run_cli(&["definitions", arg(temp.path()), "--json"]);
    assert_eq!(code, 0, "{stderr}");
    let (code, second, stderr) = run_cli(&["definitions", arg(temp.path()), "--json"]);
    assert_eq!(code, 0, "{stderr}");
    assert_eq!(first, second, "full JSON output is byte-identical");

    let value = parse_json(&first);
    assert_eq!(value["status"], "ok");
    assert_eq!(value["packs"], 2);
    assert_eq!(value["order"], json!(["alpha:pack", "beta:pack"]));
    let entries = value["entries"].as_array().expect("entries");
    assert_eq!(entries.len(), 2);
    assert_eq!(entries[0]["id"], "alpha:steel");
    assert_eq!(entries[0]["pack_id"], "alpha:pack");
    assert_eq!(entries[1]["id"], "beta:steel");
    assert_eq!(entries[1]["pack_id"], "beta:pack");

    let args = [
        "definitions",
        arg(temp.path()),
        "--kind",
        "materials",
        "--id",
        "beta:steel",
        "--json",
    ];
    let (_, filtered_a, _) = run_cli(&args);
    let (_, filtered_b, _) = run_cli(&args);
    assert_eq!(
        filtered_a, filtered_b,
        "filtered JSON output is byte-identical"
    );
    assert_eq!(parse_json(&filtered_a)["entries"][0]["id"], "beta:steel");

    let (_, text_a, _) = run_cli(&["definitions", arg(temp.path())]);
    let (_, text_b, _) = run_cli(&["definitions", arg(temp.path())]);
    assert_eq!(text_a, text_b, "text output is byte-identical");

    assert_eq!(
        snapshot_tree(temp.path()),
        before,
        "input tree is untouched"
    );
}

#[test]
fn output_is_bounded_and_reports_truncation() {
    let temp = TempDir::new("bounded");
    let per_pack = 2_500usize;
    for (dir, pack_id, namespace) in [
        ("alpha", "packa:content", "packa"),
        ("beta", "packb:content", "packb"),
    ] {
        write_pack(temp.path(), dir, pack_id, "1.0.0");
        let entries: Vec<String> = (0..per_pack)
            .map(|index| material_entry(&format!("{namespace}:m{index:04}")))
            .collect();
        fs::write(
            temp.path().join(dir).join("materials.json"),
            format!(
                r#"{{"format_version":1,"materials":[{}]}}"#,
                entries.join(",")
            ),
        )
        .expect("materials");
    }

    let (code, stdout, stderr) = run_cli(&["definitions", arg(temp.path()), "--json"]);
    assert_eq!(code, 0, "{stderr}");
    let value = parse_json(&stdout);
    assert_eq!(value["status"], "ok");
    assert_eq!(value["definitions"], 5_000);
    assert_eq!(value["matched"], 5_000);
    assert_eq!(value["returned"], 4_096);
    assert_eq!(value["omitted"], 904);
    assert_eq!(value["truncated"], true);
    assert_eq!(value["limit"], 4_096);
    let entries = value["entries"].as_array().expect("entries");
    assert_eq!(entries.len(), 4_096);
    assert_eq!(entries[0]["id"], "packa:m0000");
    assert_eq!(entries[2_499]["id"], "packa:m2499");
    assert_eq!(entries[4_095]["id"], "packb:m1595");
}
