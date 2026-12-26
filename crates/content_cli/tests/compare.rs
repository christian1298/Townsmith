//! CLI-level tests for `townsmith-content compare`.
//!
//! Every fixture is local and deterministic. The tests assert strict JSON,
//! deterministic ordering/bytes, shared-runtime checksum identity, explicit and
//! auto-detected sources, nested authored-field diffs, stable error codes/exit
//! 2, bounded output/escaping, read-only behavior, and no success path leaks.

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
            "townsmith-content-compare-{label}-{}-{}",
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
    assert_eq!(stdout.matches('\n').count(), 1, "one line: {stdout:?}");
    assert!(stdout.ends_with('\n'), "trailing newline: {stdout:?}");
    assert!(!stdout.contains("NaN"), "{stdout}");
    assert!(!stdout.contains("Infinity"), "{stdout}");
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

fn write_json(path: &Path, value: &Value) {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).expect("parent dir");
    }
    fs::write(path, serde_json::to_string(value).expect("json")).expect("write json");
}

fn write_pack_dir(root: &Path, dir: &str, id: &str, version: &str) -> PathBuf {
    let pack_dir = root.join(dir);
    write_json(
        &pack_dir.join("mod.json"),
        &json!({"format_version": 1, "id": id, "version": version}),
    );
    pack_dir
}

fn material(
    id: &str,
    name_key: &str,
    cost_per_litre: f64,
    color: [f64; 3],
    tags: &[&str],
) -> Value {
    json!({
        "id": id,
        "name_key": name_key,
        "category": "metal",
        "density_kg_m3": 7850,
        "color": color,
        "cost_per_litre": cost_per_litre,
        "tags": tags,
        "draft": false,
    })
}

fn room(id: &str) -> Value {
    json!({
        "id": id,
        "name_key": "content.room.test",
        "category": "living",
        "min_area_m2": 9,
        "required_tags": ["bed"],
        "draft": false,
    })
}

fn prop(id: &str) -> Value {
    json!({
        "id": id,
        "name_key": "content.prop.test",
        "footprint_m": [1.6, 2.0],
        "height_m": 0.6,
        "cost": 10,
        "allowed_rooms": ["compare:room"],
        "tags": ["sleep"],
        "draft": false,
    })
}

fn recipe(id: &str, steel_quantity: u32) -> Value {
    json!({
        "id": id,
        "name_key": "content.recipe.test",
        "inputs": [{"material": "compare:steel", "quantity": steel_quantity}],
        "outputs": [{"material": "compare:wood", "quantity": 1}],
        "seconds": 10,
    })
}

fn building(id: &str, steel_quantity: u32) -> Value {
    json!({
        "id": id,
        "name_key": "content.building.test",
        "footprint": [2, 2],
        "stories": 1,
        "rooms": ["compare:room"],
        "materials": [{"material": "compare:steel", "quantity": steel_quantity}],
    })
}

fn tech(id: &str) -> Value {
    json!({
        "id": id,
        "name_key": "content.tech.test",
        "cost": 100,
        "requires": [],
        "unlocks": ["compare:shed"],
    })
}

/// Two root fixtures: B adds two materials, removes one, and changes a
/// material (nested color/tags), a recipe input quantity, and a building
/// material quantity.
fn write_compare_fixtures(root_a: &Path, root_b: &Path) {
    let pack_a = write_pack_dir(root_a, "pack", "compare:pack", "1.0.0");
    let pack_b = write_pack_dir(root_b, "pack", "compare:pack", "1.0.0");

    write_json(
        &pack_a.join("materials.json"),
        &json!({
            "format_version": 1,
            "materials": [
                material("compare:steel", "content.material.steel", 1.0, [0.5, 0.5, 0.5], &["a", "b"]),
                material("compare:wood", "content.material.wood", 0.5, [0.6, 0.4, 0.2], &[]),
                material("compare:extra", "content.material.extra", 0.2, [0.1, 0.1, 0.1], &[]),
            ],
        }),
    );
    let long_tags: Vec<String> = (0..40).map(|index| format!("tag{index:03}")).collect();
    let long_tag_refs: Vec<&str> = long_tags.iter().map(String::as_str).collect();
    write_json(
        &pack_b.join("materials.json"),
        &json!({
            "format_version": 1,
            "materials": [
                material("compare:steel", "content.material.steel", 1.25, [0.5, 0.5, 0.6], &["a", "b", "c"]),
                material("compare:wood", "content.material.wood", 0.5, [0.6, 0.4, 0.2], &[]),
                material("compare:new", "content.material.new", 0.3, [0.2, 0.3, 0.4], &[]),
                material("compare:array", "content.material.array", 0.4, [0.4, 0.4, 0.4], &long_tag_refs),
            ],
        }),
    );
    for pack in [&pack_a, &pack_b] {
        write_json(
            &pack.join("rooms.json"),
            &json!({"format_version": 1, "rooms": [room("compare:room")]}),
        );
        write_json(
            &pack.join("props.json"),
            &json!({"format_version": 1, "props": [prop("compare:bench")]}),
        );
        write_json(
            &pack.join("tech.json"),
            &json!({"format_version": 1, "tech": [tech("compare:tech")]}),
        );
    }
    write_json(
        &pack_a.join("recipes.json"),
        &json!({"format_version": 1, "recipes": [recipe("compare:make", 2)]}),
    );
    write_json(
        &pack_b.join("recipes.json"),
        &json!({"format_version": 1, "recipes": [recipe("compare:make", 3)]}),
    );
    write_json(
        &pack_a.join("buildings.json"),
        &json!({"format_version": 1, "buildings": [building("compare:shed", 4)]}),
    );
    write_json(
        &pack_b.join("buildings.json"),
        &json!({"format_version": 1, "buildings": [building("compare:shed", 5)]}),
    );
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
fn identical_sources_match_shared_runtime_and_explicit_flags() {
    let root = repo_path("content/mods");
    let runtime = runtime_for_root(&root);
    let (code, stdout, stderr) = run_cli(&["compare", arg(&root), arg(&root), "--json"]);
    assert_eq!(code, 0, "stderr: {stderr}");
    assert!(stderr.is_empty(), "{stderr}");
    let value = parse_json(&stdout);
    assert_eq!(value["status"], "ok");
    assert_eq!(value["identical"], true);
    assert_eq!(value["added"], 0);
    assert_eq!(value["removed"], 0);
    assert_eq!(value["changed"], 0);
    assert_eq!(value["total_changes"], 0);
    assert_eq!(value["listed"], 0);
    assert_eq!(value["omitted"], 0);
    assert_eq!(value["truncated"], false);
    assert_eq!(value["limit"], 256);
    assert_eq!(value["field_diffs"], 0);
    assert_eq!(value["field_diffs_listed"], 0);
    assert_eq!(value["field_diffs_truncated"], false);
    assert_eq!(value["entries"], json!([]));
    for side in ["a", "b"] {
        let report = &value[side];
        assert_eq!(report["source"], "root");
        assert_eq!(report["packs"], 2);
        assert_eq!(report["order"], json!(["copper:age", "example:copper_age"]));
        assert_eq!(
            report["pack_identities"],
            json!([
                {"id": "copper:age", "version": "0.1.0", "namespace": "copper"},
                {"id": "example:copper_age", "version": "0.1.0", "namespace": "example"},
            ])
        );
        assert_eq!(report["definitions"], 19);
        assert_eq!(
            report["kinds"],
            json!({
                "materials": 6,
                "props": 6,
                "rooms": 4,
                "recipes": 1,
                "buildings": 1,
                "tech": 1,
            })
        );
        assert_eq!(report["checksum"], runtime.documents_checksum());
        assert_eq!(
            report["checksum"],
            "blake3:e19727bb71e409a2fda51a5392d296c757e6bf8b82aab7bdb01e7e9e707f69d2"
        );
    }

    let (code, second, _) = run_cli(&["compare", arg(&root), arg(&root), "--json"]);
    assert_eq!(code, 0);
    assert_eq!(stdout, second, "JSON output is byte-identical");
    let (code, explicit, _) = run_cli(&[
        "compare",
        "--a-root",
        arg(&root),
        "--b-root",
        arg(&root),
        "--json",
    ]);
    assert_eq!(code, 0);
    assert_eq!(stdout, explicit, "auto and explicit root agree");

    let (code, text_a, _) = run_cli(&["compare", arg(&root), arg(&root)]);
    assert_eq!(code, 0);
    let (code, text_b, _) = run_cli(&["compare", arg(&root), arg(&root)]);
    assert_eq!(code, 0);
    assert_eq!(text_a, text_b, "text output is byte-identical");
    assert!(
        text_a
            .contains("CONTENT_COMPARE status=ok a_source=root b_source=root a_packs=2 b_packs=2"),
        "{text_a}"
    );
    assert!(text_a.contains("added=0 removed=0 changed=0"), "{text_a}");
    assert!(text_a.contains("identical=1"), "{text_a}");
    assert!(
        text_a.contains(
            "CONTENT_COMPARE_IDENTITY side=a id=copper:age version=0.1.0 namespace=copper"
        ),
        "{text_a}"
    );

    let direct = repo_path("content/mods/copper-age");
    let direct_runtime = runtime_for_pack(&direct);
    let (code, auto, _) = run_cli(&["compare", arg(&direct), arg(&direct), "--json"]);
    assert_eq!(code, 0);
    let (code, explicit, _) = run_cli(&[
        "compare",
        "--a-pack-dir",
        arg(&direct),
        "--b-pack-dir",
        arg(&direct),
        "--json",
    ]);
    assert_eq!(code, 0);
    assert_eq!(auto, explicit, "auto and explicit pack-dir agree");
    let value = parse_json(&auto);
    assert_eq!(value["a"]["source"], "pack");
    assert_eq!(value["a"]["packs"], 1);
    assert_eq!(value["a"]["order"], json!(["copper:age"]));
    assert_eq!(
        value["a"]["pack_identities"],
        json!([{"id": "copper:age", "version": "0.1.0", "namespace": "copper"}])
    );
    assert_eq!(value["a"]["definitions"], 11);
    assert_eq!(value["a"]["checksum"], direct_runtime.documents_checksum());

    let base = repo_path("content/base");
    let base_runtime = runtime_for_base(&base);
    let (code, base_json, stderr) = run_cli(&[
        "compare",
        "--a-base",
        arg(&base),
        "--b-base",
        arg(&base),
        "--json",
    ]);
    assert_eq!(code, 0, "{stderr}");
    let value = parse_json(&base_json);
    assert_eq!(value["a"]["source"], "base");
    assert_eq!(value["a"]["packs"], 0);
    assert_eq!(value["a"]["order"], json!([]));
    assert_eq!(value["a"]["pack_identities"], json!([]));
    assert_eq!(value["a"]["definitions"], 23);
    assert_eq!(
        value["a"]["kinds"],
        json!({
            "materials": 8,
            "props": 8,
            "rooms": 7,
            "recipes": 0,
            "buildings": 0,
            "tech": 0,
        })
    );
    assert_eq!(value["a"]["checksum"], base_runtime.documents_checksum());
    assert_eq!(value["identical"], true);
}

#[test]
fn added_removed_changed_entries_have_deterministic_nested_diffs() {
    let temp = TempDir::new("diff");
    let root_a = temp.path().join("a");
    let root_b = temp.path().join("b");
    write_compare_fixtures(&root_a, &root_b);

    let (code, stdout, stderr) = run_cli(&["compare", arg(&root_a), arg(&root_b), "--json"]);
    assert_eq!(code, 0, "{stderr}");
    assert!(stderr.is_empty(), "{stderr}");
    let value = parse_json(&stdout);
    assert_eq!(value["status"], "ok");
    assert_eq!(value["identical"], false);
    assert_eq!(value["added"], 2);
    assert_eq!(value["removed"], 1);
    assert_eq!(value["changed"], 3);
    assert_eq!(value["total_changes"], 6);
    assert_eq!(value["listed"], 6);
    assert_eq!(value["omitted"], 0);
    assert_eq!(value["truncated"], false);
    assert_eq!(value["field_diffs"], 5);
    assert_eq!(value["field_diffs_listed"], 5);
    assert_eq!(value["field_diffs_truncated"], false);
    assert_eq!(value["a"]["source"], "root");
    assert_eq!(value["a"]["packs"], 1);
    assert_eq!(value["a"]["order"], json!(["compare:pack"]));
    assert_eq!(
        value["a"]["pack_identities"],
        json!([{"id": "compare:pack", "version": "1.0.0", "namespace": "compare"}])
    );
    assert_eq!(value["a"]["definitions"], 8);
    assert_eq!(value["b"]["definitions"], 9);
    assert_ne!(value["a"]["checksum"], value["b"]["checksum"]);

    let entries = value["entries"].as_array().expect("entries");
    assert_eq!(entries.len(), 6);
    let order: Vec<(&str, &str, &str)> = entries
        .iter()
        .map(|entry| {
            (
                entry["kind"].as_str().expect("kind"),
                entry["id"].as_str().expect("id"),
                entry["change"].as_str().expect("change"),
            )
        })
        .collect();
    assert_eq!(
        order,
        vec![
            ("materials", "compare:array", "added"),
            ("materials", "compare:extra", "removed"),
            ("materials", "compare:new", "added"),
            ("materials", "compare:steel", "changed"),
            ("recipes", "compare:make", "changed"),
            ("buildings", "compare:shed", "changed"),
        ]
    );

    let array_entry = &entries[0];
    assert_eq!(array_entry["pack_id"], "compare:pack");
    assert_eq!(array_entry["pack_version"], "1.0.0");
    assert_eq!(array_entry["name"], "content.material.array");
    let tags = array_entry["definition"]["tags"].as_array().expect("tags");
    assert_eq!(tags.len(), 33, "32 items plus an omitted marker");
    assert!(tags[32].as_str().expect("marker").contains("8 omitted"));
    let new_entry = &entries[2];
    assert_eq!(new_entry["definition"]["id"], "compare:new");
    assert_eq!(new_entry["definition"]["cost_per_litre"], 0.3);
    let removed = &entries[1];
    assert_eq!(removed["pack_id"], "compare:pack");
    assert_eq!(removed["definition"]["id"], "compare:extra");

    let steel = &entries[3];
    assert_eq!(steel["a"]["pack_id"], "compare:pack");
    assert_eq!(steel["b"]["pack_id"], "compare:pack");
    assert_eq!(steel["a"]["name"], "content.material.steel");
    assert_eq!(steel["b"]["name"], "content.material.steel");
    let diffs = steel["field_diffs"].as_array().expect("field diffs");
    let diff_paths: Vec<(&str, &str)> = diffs
        .iter()
        .map(|diff| {
            (
                diff["path"].as_str().expect("path"),
                diff["operation"].as_str().expect("operation"),
            )
        })
        .collect();
    assert_eq!(
        diff_paths,
        vec![
            ("color[2]", "changed"),
            ("cost_per_litre", "changed"),
            ("tags[2]", "added"),
        ]
    );
    assert_eq!(diffs[0]["before"], json!(0.5));
    assert_eq!(diffs[0]["after"], json!(0.6));
    assert_eq!(diffs[1]["before"], json!(1.0));
    assert_eq!(diffs[1]["after"], json!(1.25));
    assert_eq!(diffs[2]["before"], Value::Null);
    assert_eq!(diffs[2]["after"], json!("c"));
    assert_eq!(steel["field_diffs_total"], 3);
    assert_eq!(steel["field_diffs_truncated"], false);

    let recipe_entry = &entries[4];
    assert_eq!(
        recipe_entry["field_diffs"],
        json!([{
            "path": "inputs[0].quantity",
            "operation": "changed",
            "before": 2,
            "after": 3,
        }])
    );
    let building_entry = &entries[5];
    assert_eq!(
        building_entry["field_diffs"],
        json!([{
            "path": "materials[0].quantity",
            "operation": "changed",
            "before": 4,
            "after": 5,
        }])
    );

    // Reverse comparison swaps added/removed and before/after.
    let (code, reverse_stdout, stderr) =
        run_cli(&["compare", arg(&root_b), arg(&root_a), "--json"]);
    assert_eq!(code, 0, "{stderr}");
    let reverse = parse_json(&reverse_stdout);
    assert_eq!(reverse["added"], 1);
    assert_eq!(reverse["removed"], 2);
    assert_eq!(reverse["changed"], 3);
    assert_eq!(reverse["field_diffs"], 5);
    let reverse_entries = reverse["entries"].as_array().expect("entries");
    let reverse_steel = reverse_entries
        .iter()
        .find(|entry| entry["id"] == "compare:steel")
        .expect("steel changed");
    let reverse_diffs = reverse_steel["field_diffs"].as_array().expect("diffs");
    assert_eq!(reverse_diffs[1]["path"], "cost_per_litre");
    assert_eq!(reverse_diffs[1]["before"], json!(1.25));
    assert_eq!(reverse_diffs[1]["after"], json!(1.0));
    assert_eq!(reverse_diffs[2]["operation"], "removed");
    assert_eq!(reverse_diffs[2]["before"], json!("c"));
    assert_eq!(reverse_diffs[2]["after"], Value::Null);

    let (code, text_a, stderr) = run_cli(&["compare", arg(&root_a), arg(&root_b)]);
    assert_eq!(code, 0, "{stderr}");
    let (code, text_b, _) = run_cli(&["compare", arg(&root_a), arg(&root_b)]);
    assert_eq!(code, 0);
    assert_eq!(text_a, text_b, "text output is byte-identical");
    assert!(
        text_a.contains("CONTENT_COMPARE_ADDED kind=materials id=compare:new"),
        "{text_a}"
    );
    assert!(
        text_a.contains("CONTENT_COMPARE_REMOVED kind=materials id=compare:extra"),
        "{text_a}"
    );
    assert!(
        text_a.contains(
            "CONTENT_COMPARE_CHANGED kind=materials id=compare:steel fields=3 total=3 truncated=0"
        ),
        "{text_a}"
    );
    assert!(text_a.contains("CONTENT_COMPARE_FIELD kind=materials id=compare:steel path=cost_per_litre op=changed before=1.0 after=1.25"), "{text_a}");
    assert!(
        text_a.contains("path=inputs[0].quantity op=changed before=2 after=3"),
        "{text_a}"
    );
    assert!(
        text_a.contains("path=materials[0].quantity op=changed before=4 after=5"),
        "{text_a}"
    );
    assert!(
        text_a.contains("added=2 removed=1 changed=3 total_changes=6"),
        "{text_a}"
    );
    assert!(text_a.contains("identical=0"), "{text_a}");

    let temp_path = temp.path().to_string_lossy().into_owned();
    assert!(
        !stdout.contains(&temp_path),
        "JSON leaks input path: {stdout}"
    );
    assert!(
        !text_a.contains(&temp_path),
        "text leaks input path: {text_a}"
    );
}

#[test]
fn invalid_arguments_and_sources_exit_two_with_stable_codes() {
    let (code, stdout, stderr) = run_cli(&["compare"]);
    assert_eq!(code, 2);
    assert!(stdout.is_empty(), "{stdout}");
    assert!(
        stderr.contains("CONTENT_CLI status=error code=usage"),
        "{stderr}"
    );
    assert!(stderr.contains("missing content source for a"), "{stderr}");

    let (code, stdout, stderr) = run_cli(&["compare", "only-one"]);
    assert_eq!(code, 2);
    assert!(stdout.is_empty(), "{stdout}");
    assert!(stderr.contains("code=usage"), "{stderr}");
    assert!(stderr.contains("missing content source for b"), "{stderr}");

    let (code, stdout, stderr) = run_cli(&["compare", "a", "b", "--bogus"]);
    assert_eq!(code, 2);
    assert!(stdout.is_empty(), "{stdout}");
    assert!(stderr.contains("unknown option `--bogus`"), "{stderr}");

    let (code, stdout, stderr) = run_cli(&["compare", "a", "b", "c"]);
    assert_eq!(code, 2);
    assert!(stdout.is_empty(), "{stdout}");
    assert!(stderr.contains("expected 2 content sources"), "{stderr}");

    let (code, _, stderr) = run_cli(&["compare", "--a-root", "a", "--a-pack-dir", "b", "--b", "c"]);
    assert_eq!(code, 2);
    assert!(stderr.contains("specified more than once"), "{stderr}");

    let (code, stdout, stderr) = run_cli(&["compare", "--help"]);
    assert_eq!(code, 0);
    assert!(stderr.is_empty(), "{stderr}");
    assert!(
        stdout.contains("usage: townsmith-content compare"),
        "{stdout}"
    );
    assert!(stdout.contains("--a-pack-dir"), "{stdout}");
    assert!(stdout.contains("--b-base"), "{stdout}");

    let temp = TempDir::new("errors");
    let missing = temp.path().join("missing");
    let (code, stdout, stderr) = run_cli(&[
        "compare",
        arg(&missing),
        arg(&repo_path("content/mods")),
        "--json",
    ]);
    assert_eq!(code, 2);
    let value = parse_json(&stdout);
    assert_eq!(value["status"], "error");
    assert_eq!(value["code"], "content.directory_missing");
    assert!(value["message"]
        .as_str()
        .expect("message")
        .starts_with("source a:"));
    assert!(
        stderr.contains("CONTENT_COMPARE status=error code=content.directory_missing"),
        "{stderr}"
    );

    let file = temp.path().join("file.json");
    fs::write(&file, "{}").expect("file");
    let base = repo_path("content/base");
    let (code, stdout, stderr) = run_cli(&["compare", arg(&base), arg(&file), "--json"]);
    assert_eq!(code, 2);
    let value = parse_json(&stdout);
    assert_eq!(value["code"], "content.not_a_directory");
    assert!(value["message"]
        .as_str()
        .expect("message")
        .starts_with("source b:"));
    assert!(stderr.contains("code=content.not_a_directory"), "{stderr}");

    let bad_manifest = temp.path().join("bad-manifest");
    write_pack_dir(&bad_manifest, "broken", "broken:pack", "1.0.0");
    fs::write(bad_manifest.join("broken").join("mod.json"), "{bad").expect("bad manifest");
    let (code, stdout, _) = run_cli(&[
        "compare",
        arg(&bad_manifest),
        arg(&repo_path("content/base")),
        "--json",
    ]);
    assert_eq!(code, 2);
    assert_eq!(parse_json(&stdout)["code"], "content.invalid_manifest");

    let bad_doc = temp.path().join("bad-doc");
    let bad_doc_pack = write_pack_dir(&bad_doc, "broken", "broken:pack", "1.0.0");
    fs::write(bad_doc_pack.join("materials.json"), "{bad").expect("bad document");
    let (code, stdout, _) = run_cli(&[
        "compare",
        arg(&repo_path("content/base")),
        arg(&bad_doc),
        "--json",
    ]);
    assert_eq!(code, 2);
    assert_eq!(parse_json(&stdout)["code"], "docs.invalid_json");

    let bad_ref = temp.path().join("bad-ref");
    let bad_ref_pack = write_pack_dir(&bad_ref, "broken", "broken:pack", "1.0.0");
    write_json(
        &bad_ref_pack.join("recipes.json"),
        &json!({
            "format_version": 1,
            "recipes": [{
                "id": "broken:recipe",
                "name_key": "content.recipe.test",
                "inputs": [{"material": "broken:missing", "quantity": 1}],
                "outputs": [{"material": "broken:missing", "quantity": 1}],
                "seconds": 1,
            }],
        }),
    );
    let (code, stdout, stderr) = run_cli(&[
        "compare",
        arg(&bad_ref),
        arg(&repo_path("content/base")),
        "--json",
    ]);
    assert_eq!(code, 2);
    assert_eq!(parse_json(&stdout)["code"], "docs.unknown_material");
    assert!(stderr.contains("code=docs.unknown_material"), "{stderr}");
}

#[test]
fn bounded_json_and_escaping_cover_counts_strings_and_arrays() {
    let temp = TempDir::new("bounds");

    // Long authored strings, control characters, and truncated field values.
    let root_a = temp.path().join("long-a");
    let root_b = temp.path().join("long-b");
    let pack_a = write_pack_dir(&root_a, "pack", "bound:pack", "1.0.0");
    let pack_b = write_pack_dir(&root_b, "pack", "bound:pack", "1.0.0");
    let long_a = "a".repeat(500);
    let long_b = "b".repeat(500);
    let control_name_a = "content.material.line1\nline2\t\"q\"\\end";
    write_json(
        &pack_a.join("materials.json"),
        &json!({
            "format_version": 1,
            "materials": [material(
                "bound:000_long",
                control_name_a,
                1.0,
                [0.5, 0.5, 0.5],
                &[long_a.as_str()],
            )],
        }),
    );
    write_json(
        &pack_b.join("materials.json"),
        &json!({
            "format_version": 1,
            "materials": [material(
                "bound:000_long",
                "content.material.other",
                1.5,
                [0.5, 0.5, 0.5],
                &[long_b.as_str()],
            )],
        }),
    );
    let (code, stdout, stderr) = run_cli(&["compare", arg(&root_a), arg(&root_b), "--json"]);
    assert_eq!(code, 0, "{stderr}");
    let value = parse_json(&stdout);
    assert_eq!(value["changed"], 1);
    let entry = &value["entries"][0];
    assert_eq!(entry["id"], "bound:000_long");
    let diffs = entry["field_diffs"].as_array().expect("diffs");
    assert_eq!(diffs.len(), 3);
    let name_diff = diffs
        .iter()
        .find(|diff| diff["path"] == "name_key")
        .expect("name diff");
    assert_eq!(name_diff["before"], json!(control_name_a));
    assert_eq!(name_diff["after"], json!("content.material.other"));
    let tag_diff = diffs
        .iter()
        .find(|diff| diff["path"] == "tags[0]")
        .expect("tag diff");
    let before_tag = tag_diff["before"].as_str().expect("before string");
    let after_tag = tag_diff["after"].as_str().expect("after string");
    assert!(before_tag.chars().count() <= 160, "{before_tag}");
    assert!(before_tag.ends_with("..."), "{before_tag}");
    assert!(after_tag.chars().count() <= 160, "{after_tag}");
    assert!(after_tag.ends_with("..."), "{after_tag}");
    assert_eq!(
        value["field_diffs_limit_per_entry"], 32,
        "field diff bound advertised"
    );

    let (code, text, stderr) = run_cli(&["compare", arg(&root_a), arg(&root_b)]);
    assert_eq!(code, 0, "{stderr}");
    let lines: Vec<&str> = text.lines().collect();
    assert_eq!(lines.len(), 9, "{text}");
    assert!(
        lines.iter().all(
            |line| line.starts_with("CONTENT_COMPARE_") || line.starts_with("CONTENT_COMPARE ")
        ),
        "bad lines: {lines:?}"
    );
    assert!(
        text.contains("CONTENT_COMPARE_FIELD kind=materials id=bound:000_long path=name_key"),
        "{text}"
    );
    assert!(
        text.contains("\\n"),
        "control characters escaped in text: {text}"
    );
    assert!(!text.contains('\u{1b}'), "no raw escapes: {text}");

    // Per-entry field-diff truncation.
    let fields_a = temp.path().join("fields-a");
    let fields_b = temp.path().join("fields-b");
    let pack_fa = write_pack_dir(&fields_a, "pack", "fields:pack", "1.0.0");
    let pack_fb = write_pack_dir(&fields_b, "pack", "fields:pack", "1.0.0");
    let tags_a: Vec<String> = (0..50).map(|index| format!("before_{index:02}")).collect();
    let tags_b: Vec<String> = (0..51).map(|index| format!("after_{index:02}")).collect();
    let refs_a: Vec<&str> = tags_a.iter().map(String::as_str).collect();
    let refs_b: Vec<&str> = tags_b.iter().map(String::as_str).collect();
    write_json(
        &pack_fa.join("materials.json"),
        &json!({
            "format_version": 1,
            "materials": [material("fields:one", "content.material.one", 1.0, [0.5, 0.5, 0.5], &refs_a)],
        }),
    );
    write_json(
        &pack_fb.join("materials.json"),
        &json!({
            "format_version": 1,
            "materials": [material("fields:one", "content.material.one", 1.0, [0.5, 0.5, 0.5], &refs_b)],
        }),
    );
    let (code, stdout, stderr) = run_cli(&["compare", arg(&fields_a), arg(&fields_b), "--json"]);
    assert_eq!(code, 0, "{stderr}");
    let value = parse_json(&stdout);
    assert_eq!(value["changed"], 1);
    assert_eq!(value["field_diffs"], 51);
    assert_eq!(value["field_diffs_listed"], 32);
    assert_eq!(value["field_diffs_truncated"], true);
    let entry = &value["entries"][0];
    assert_eq!(entry["field_diffs"].as_array().expect("diffs").len(), 32);
    assert_eq!(entry["field_diffs_total"], 51);
    assert_eq!(entry["field_diffs_truncated"], true);

    // Entry-list truncation and reported totals/omitted counts.
    let many_a = temp.path().join("many-a");
    let many_b = temp.path().join("many-b");
    let pack_ma = write_pack_dir(&many_a, "pack", "many:pack", "1.0.0");
    let pack_mb = write_pack_dir(&many_b, "pack", "many:pack", "1.0.0");
    let removed: Vec<Value> = (0..300)
        .map(|index| {
            material(
                &format!("many:r{index:03}"),
                "content.material.item",
                1.0,
                [0.5, 0.5, 0.5],
                &[],
            )
        })
        .collect();
    let added: Vec<Value> = (0..300)
        .map(|index| {
            material(
                &format!("many:a{index:03}"),
                "content.material.item",
                1.0,
                [0.5, 0.5, 0.5],
                &[],
            )
        })
        .collect();
    write_json(
        &pack_ma.join("materials.json"),
        &json!({"format_version": 1, "materials": removed}),
    );
    write_json(
        &pack_mb.join("materials.json"),
        &json!({"format_version": 1, "materials": added}),
    );
    let (code, stdout, stderr) = run_cli(&["compare", arg(&many_a), arg(&many_b), "--json"]);
    assert_eq!(code, 0, "{stderr}");
    let value = parse_json(&stdout);
    assert_eq!(value["added"], 300);
    assert_eq!(value["removed"], 300);
    assert_eq!(value["total_changes"], 600);
    assert_eq!(value["listed"], 256);
    assert_eq!(value["omitted"], 344);
    assert_eq!(value["truncated"], true);
    assert_eq!(value["limit"], 256);
    let entries = value["entries"].as_array().expect("entries");
    assert_eq!(entries.len(), 256);
    assert_eq!(entries[0]["id"], "many:a000");
    assert_eq!(entries[255]["id"], "many:a255");
    assert!(entries.iter().all(|entry| entry["change"] == "added"));
}

#[test]
fn compare_is_read_only_and_success_output_has_no_input_paths() {
    let temp = TempDir::new("readonly");
    let root_a = temp.path().join("a");
    let root_b = temp.path().join("b");
    write_compare_fixtures(&root_a, &root_b);
    let before = snapshot_tree(temp.path());
    let temp_path = temp.path().to_string_lossy().into_owned();

    let (code, json_out, stderr) = run_cli(&["compare", arg(&root_a), arg(&root_b), "--json"]);
    assert_eq!(code, 0, "{stderr}");
    assert!(stderr.is_empty(), "{stderr}");
    assert!(
        !json_out.contains(&temp_path),
        "JSON success output leaks a path: {json_out}"
    );
    parse_json(&json_out);

    let (code, text_out, stderr) = run_cli(&["compare", arg(&root_a), arg(&root_b)]);
    assert_eq!(code, 0, "{stderr}");
    assert!(stderr.is_empty(), "{stderr}");
    assert!(
        !text_out.contains(&temp_path),
        "text success output leaks a path: {text_out}"
    );

    // The same command repeated is byte-identical and does not create files.
    let (code, json_again, _) = run_cli(&["compare", arg(&root_a), arg(&root_b), "--json"]);
    assert_eq!(code, 0);
    assert_eq!(json_out, json_again);
    assert_eq!(
        snapshot_tree(temp.path()),
        before,
        "input tree is untouched and no files were created"
    );
}
