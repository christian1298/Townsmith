//! Placement edit persistence matrix (docs/75 §7.3).
//!
//! Covers the `placement_edits` layer of the server save through the public
//! `ServerWorld` boundary:
//!
//! - a legacy document without the key loads and re-saves byte-identically;
//! - absent and empty (`[]`) logs are omitted on save and excluded from
//!   `world.checksum()`;
//! - a fixture built through real commands (`[1, 1, 2, 3]`) round-trips and
//!   pages identically before and after a reload;
//! - malformed records fail closed with `save.invalid_placement_edits`, and at
//!   the file boundary surface as the established `save.corrupt` wrapper;
//! - a future outer version never downgrades to a valid `.bak`;
//! - repeated load/save cycles keep the checksum stable.
//!
//! Every fixture uses [`LOOPBACK_SEED`], a process-unique temporary directory,
//! and no wall-clock reads.

use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

use core_city::placement::{PlacementRequest, PlacementStore};
use serde_json::{json, Value};

use townsmith_server::protocol::{
    ClientCommand, PlacementEditOp, ServerMessage, LOOPBACK_SEED, PROTOCOL_VERSION,
};
use townsmith_server::save::{backup_path, codes, temp_path};
use townsmith_server::world::{ClientRole, ServerWorld};

static NEXT_DIR: AtomicU64 = AtomicU64::new(0);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let unique = NEXT_DIR.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "townsmith-placement-edit-{label}-{}-{unique}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).expect("create temp dir");
        Self(path)
    }

    fn join(&self, name: &str) -> PathBuf {
        self.0.join(name)
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn hello() -> ClientCommand {
    ClientCommand::Hello {
        protocol_version: PROTOCOL_VERSION,
        content_hash: "0123456789abcdef".repeat(4),
        player_name: "mayor".to_string(),
    }
}

fn placement_request() -> PlacementRequest {
    PlacementRequest {
        blueprint_id: "townsmith:edit_house".to_string(),
        blueprint_hash: format!("blake3:{}", "ab".repeat(32)),
        blueprint_path: format!("tsbp:blake3:{}", "ab".repeat(32)),
        name: "Edit House".to_string(),
        bounds_m: [3.2, 3.2, 3.2],
        center_x: 0.0,
        center_z: 0.0,
        rotation_deg: 0,
        material_cost: 100.0,
        resident_capacity: 2,
        job_slots: 1,
        solid_voxels: 10,
        structure: None,
    }
}

/// Base world with a registered Admin session and one placement, no edits yet.
fn world_with_placement() -> (ServerWorld, u64) {
    let mut world = ServerWorld::with_role(LOOPBACK_SEED, ClientRole::Admin);
    assert!(matches!(
        world.apply(&hello()),
        ServerMessage::Welcome { .. }
    ));
    let mut placements = PlacementStore::new(LOOPBACK_SEED);
    let placement = placements
        .place(&placement_request(), |_, _| 40)
        .expect("placement record");
    world.placements = Some(placements);
    (world, placement.id)
}

fn apply_batch(
    world: &mut ServerWorld,
    placement_id: u64,
    expected_revision: u32,
    edits: &[([u16; 3], u16)],
) -> u32 {
    let ops: Vec<PlacementEditOp> = edits
        .iter()
        .map(|(pos, material)| PlacementEditOp {
            pos: *pos,
            material: *material,
        })
        .collect();
    match world.apply(&ClientCommand::EditPlacementVoxels {
        placement_id,
        expected_revision,
        edits: ops,
    }) {
        ServerMessage::PlacementEditsApplied { revision, .. } => revision,
        other => panic!("expected placement_edits_applied, got {other:?}"),
    }
}

/// World with revisions `[1, 1, 2, 3]` (three accepted batches, four deltas).
fn edited_world() -> (ServerWorld, u64) {
    let (mut world, placement_id) = world_with_placement();
    let revision = apply_batch(
        &mut world,
        placement_id,
        0,
        &[([1, 1, 1], 4), ([2, 2, 2], 5)],
    );
    assert_eq!(revision, 1);
    let revision = apply_batch(&mut world, placement_id, 1, &[([3, 3, 3], 6)]);
    assert_eq!(revision, 2);
    let revision = apply_batch(&mut world, placement_id, 2, &[([4, 4, 4], 7)]);
    assert_eq!(revision, 3);
    (world, placement_id)
}

type Page = Vec<(u32, [u16; 3], u16)>;

fn page(world: &mut ServerWorld, placement_id: u64, after_revision: u32) -> (u32, Page) {
    match world.apply(&ClientCommand::PlacementEdits {
        placement_id,
        after_revision,
    }) {
        ServerMessage::PlacementEdits {
            revision, edits, ..
        } => (
            revision,
            edits
                .into_iter()
                .map(|edit| (edit.revision, edit.pos, edit.material))
                .collect(),
        ),
        other => panic!("expected placement_edits, got {other:?}"),
    }
}

fn parse(json: &str) -> Value {
    serde_json::from_str(json).expect("json value")
}

fn render(value: &Value) -> String {
    serde_json::to_string_pretty(value).expect("json")
}

fn without_edits(value: &Value) -> String {
    let mut stripped = value.clone();
    stripped
        .as_object_mut()
        .expect("object")
        .remove("placement_edits");
    render(&stripped)
}

/// Canonical save text with the edit layer cleared, in struct field order (a
/// `serde_json::Value` round-trip would sort the keys and can never match the
/// serializer's output byte for byte).
fn absent_save_json(world: &ServerWorld) -> String {
    let mut save = world.to_save();
    save.placement_edits.clear();
    serde_json::to_string_pretty(&save).expect("absent json")
}

fn assert_no_residue(path: &Path) {
    assert!(!temp_path(path).exists(), "{} left a .tmp", path.display());
    assert!(
        !backup_path(path).exists(),
        "{} left a .bak",
        path.display()
    );
}

fn fixture_value() -> Value {
    let (world, _) = edited_world();
    parse(&world.to_save_json_pretty().expect("fixture json"))
}

#[test]
fn legacy_save_without_placement_edits_loads_and_resaves_byte_identically() {
    let dir = TempDir::new("legacy");
    let path = dir.join("world.json");
    let (world, _) = edited_world();
    let legacy = absent_save_json(&world);
    assert!(!legacy.contains("placement_edits"));

    fs::write(&path, &legacy).expect("write legacy doc");
    for cycle in 0..3 {
        let loaded = ServerWorld::load_from(&path).expect("load legacy");
        assert!(!loaded.report.recovered_from_backup, "cycle {cycle}");
        assert_eq!(loaded.world.checksum(), world.checksum(), "cycle {cycle}");
        assert_eq!(
            loaded.world.to_save_json_pretty().expect("re-save"),
            legacy,
            "cycle {cycle} must re-save byte-identically"
        );

        let report = loaded.world.save_to(&path).expect("no-op save");
        assert!(!report.backup_rotated, "cycle {cycle}");
        assert_eq!(
            fs::read_to_string(&path).expect("bytes"),
            legacy,
            "cycle {cycle} changed the file"
        );
        assert_no_residue(&path);
    }
}

#[test]
fn absent_and_empty_logs_are_omitted_on_save_and_exclude_checksum() {
    let (world, _) = edited_world();
    let canonical = world.to_save_json_pretty().expect("canonical json");
    let value = parse(&canonical);
    assert_eq!(
        value["placement_edits"][0]["revisions"],
        json!([1, 1, 2, 3])
    );

    let absent = absent_save_json(&world);
    let empty = render(&{
        let mut value = value.clone();
        value["placement_edits"] = json!([]);
        value
    });

    let loaded_absent = ServerWorld::from_save_json(&absent).expect("absent log");
    let loaded_empty = ServerWorld::from_save_json(&empty).expect("empty log array");
    for (label, loaded) in [("absent", &loaded_absent), ("empty", &loaded_empty)] {
        assert_eq!(loaded.checksum(), world.checksum(), "{label} checksum");
        let saved = loaded.to_save_json_pretty().expect("re-save");
        assert!(
            !saved.contains("placement_edits"),
            "{label} must omit the key"
        );
        assert_eq!(saved, absent, "{label} must re-save the absent bytes");
        assert!(loaded.to_save().placement_edits.is_empty(), "{label}");
    }
    assert_eq!(
        world.to_save().placement_edits[0].revisions,
        vec![1, 1, 2, 3]
    );
    assert_eq!(loaded_absent.checksum(), loaded_empty.checksum());
}

#[test]
fn fixture_round_trips_and_pages_identically_before_and_after_reload() {
    let dir = TempDir::new("roundtrip");
    let path = dir.join("world.json");
    let (mut world, placement_id) = edited_world();
    let canonical = world.to_save_json_pretty().expect("canonical json");

    let before: Vec<Page> = [0, 1, 2, 3]
        .into_iter()
        .map(|after| {
            let (revision, edits) = page(&mut world, placement_id, after);
            assert_eq!(revision, 3, "after_revision {after}");
            edits
        })
        .collect();
    assert_eq!(before[0].len(), 4);
    assert_eq!(
        before[0]
            .iter()
            .map(|(revision, _, _)| *revision)
            .collect::<Vec<_>>(),
        vec![1, 1, 2, 3]
    );
    assert_eq!(before[1].len(), 2);
    assert_eq!(before[2].len(), 1);
    assert!(before[3].is_empty());

    let report = world.save_to(&path).expect("save fixture");
    assert!(!report.backup_rotated);
    let mut loaded = ServerWorld::load_from(&path).expect("load fixture").world;
    assert_eq!(loaded.checksum(), world.checksum());
    assert_eq!(
        loaded.to_save_json_pretty().expect("re-save"),
        canonical,
        "fixture must re-save byte-identically"
    );
    assert_eq!(
        loaded.to_save().placement_edits,
        world.to_save().placement_edits
    );

    assert!(matches!(
        loaded.apply(&hello()),
        ServerMessage::Welcome { .. }
    ));
    for after in [0, 1, 2, 3] {
        let (revision, edits) = page(&mut loaded, placement_id, after);
        assert_eq!(revision, 3, "after_revision {after}");
        assert_eq!(edits, before[after as usize], "after_revision {after}");
    }

    // A no-op save after the reload keeps the canonical bytes and adds no
    // backup generation.
    let report = loaded.save_to(&path).expect("no-op save");
    assert!(!report.backup_rotated);
    assert_eq!(fs::read_to_string(&path).expect("bytes"), canonical);
    assert_no_residue(&path);
}

/// Every malformed document: parse through `from_save_json`, write it to a
/// file, and confirm the loader neither mutates it nor leaves debris.
#[test]
fn malformed_placement_edit_documents_are_rejected_at_both_boundaries() {
    let dir = TempDir::new("malformed");
    let mut cases: Vec<(&str, Value)> = Vec::new();

    let mut doc = fixture_value();
    doc["placement_edits"] = json!({ "records": [] });
    cases.push(("non_array", doc));

    let mut doc = fixture_value();
    let duplicate = doc["placement_edits"][0].clone();
    doc["placement_edits"]
        .as_array_mut()
        .expect("array")
        .push(duplicate);
    cases.push(("duplicate_ids", doc));

    let mut doc = fixture_value();
    doc["placement_edits"][0]["format_version"] = json!(0);
    cases.push(("version_0", doc));

    let mut doc = fixture_value();
    doc["placement_edits"][0]["format_version"] = json!(2);
    cases.push(("version_2", doc));

    let mut doc = fixture_value();
    doc["placement_edits"][0]["placement_id"] = json!(999);
    cases.push(("unknown_placement", doc));

    let mut doc = fixture_value();
    doc["placement_edits"][0]["blueprint_hash"] = json!(format!("blake3:{}", "cd".repeat(32)));
    cases.push(("hash_mismatch", doc));

    let mut doc = fixture_value();
    doc["placement_edits"][0]["revisions"]
        .as_array_mut()
        .expect("array")
        .pop();
    cases.push(("length_mismatch", doc));

    let mut doc = fixture_value();
    doc["placement_edits"][0]["revisions"] = json!([2, 2, 2, 3]);
    doc["placement_edits"][0]["edit_revision"] = json!(3);
    cases.push(("does_not_start_at_1", doc));

    let mut doc = fixture_value();
    doc["placement_edits"][0]["revisions"] = json!([1, 1, 3, 3]);
    doc["placement_edits"][0]["edit_revision"] = json!(3);
    cases.push(("revision_gap", doc));

    let mut doc = fixture_value();
    doc["placement_edits"][0]["revisions"] = json!([1, 2, 1, 3]);
    doc["placement_edits"][0]["edit_revision"] = json!(3);
    cases.push(("backwards", doc));

    let mut doc = fixture_value();
    doc["placement_edits"][0]["revisions"] = json!([1, 1, 2, 2]);
    doc["placement_edits"][0]["edit_revision"] = json!(3);
    cases.push(("last_revision_not_edit_revision", doc));

    for (name, doc) in cases {
        let json = render(&doc);
        let error = ServerWorld::from_save_json(&json).expect_err(name);
        assert_eq!(
            error.code(),
            codes::INVALID_PLACEMENT_EDITS,
            "{name}: {error}"
        );
        assert!(
            error.to_string().contains("invalid saved placement edits"),
            "{name}: {error}"
        );

        let path = dir.join(&format!("{name}.json"));
        fs::write(&path, &json).expect("write malformed doc");
        let error = ServerWorld::load_from(&path).expect_err(name);
        assert_eq!(error.code(), codes::CORRUPT, "{name}: {error}");
        assert!(
            error.to_string().contains("invalid saved placement edits"),
            "{name}: {error}"
        );
        assert_eq!(
            fs::read_to_string(&path).expect("bytes"),
            json,
            "{name} mutated the file"
        );
        assert_no_residue(&path);
    }
}

#[test]
fn malformed_primary_without_backup_reports_the_corrupt_wrapper() {
    let dir = TempDir::new("corrupt-wrapper");
    let path = dir.join("world.json");
    let mut doc = fixture_value();
    doc["placement_edits"][0]["blueprint_hash"] = json!(format!("blake3:{}", "cd".repeat(32)));
    let json = render(&doc);
    fs::write(&path, &json).expect("write malformed primary");

    let error = ServerWorld::load_from(&path).expect_err("malformed primary");
    assert_eq!(error.code(), codes::CORRUPT);
    let message = error.to_string();
    assert!(message.contains("is corrupt"), "{message}");
    // The stable parse error is preserved as the inner reason.
    assert!(
        message.contains("invalid saved placement edits"),
        "{message}"
    );
    assert!(!backup_path(&path).exists(), "no backup was created");
    assert!(!temp_path(&path).exists(), "no temp file was created");
    assert_eq!(fs::read_to_string(&path).expect("bytes"), json);
}

#[test]
fn future_outer_version_fails_closed_without_downgrading_to_a_valid_backup() {
    let dir = TempDir::new("future-version");
    let (world, _) = edited_world();
    let baseline = world.to_save_json_pretty().expect("baseline json");

    for version in [2, 99] {
        let mut value = parse(&baseline);
        value["format_version"] = json!(version);
        let future = render(&value);
        let path = dir.join(&format!("world-v{version}.json"));
        fs::write(&path, &future).expect("write future primary");
        fs::write(backup_path(&path), &baseline).expect("write valid backup");

        let error = ServerWorld::load_from(&path).expect_err("future version");
        assert_eq!(error.code(), codes::UNSUPPORTED_VERSION, "v{version}");
        assert_eq!(
            fs::read_to_string(&path).expect("primary"),
            future,
            "v{version} primary mutated"
        );
        assert_eq!(
            fs::read_to_string(backup_path(&path)).expect("backup"),
            baseline,
            "v{version} backup mutated"
        );
        assert!(!temp_path(&path).exists(), "v{version} left a .tmp");
    }
}

#[test]
fn checksum_is_stable_across_cycles_and_excludes_placement_edits() {
    let (world, _) = edited_world();
    let canonical = world.to_save_json_pretty().expect("canonical json");
    let mut json = canonical.clone();
    for cycle in 0..3 {
        let loaded = ServerWorld::from_save_json(&json).expect("cycle load");
        assert_eq!(loaded.checksum(), world.checksum(), "cycle {cycle}");
        let resaved = loaded.to_save_json_pretty().expect("cycle re-save");
        assert_eq!(resaved, canonical, "cycle {cycle} bytes");
        assert!(resaved.contains("placement_edits"), "cycle {cycle}");
        json = resaved;
    }

    let excluded =
        ServerWorld::from_save_json(&without_edits(&parse(&canonical))).expect("excluded load");
    assert_eq!(
        excluded.checksum(),
        world.checksum(),
        "removing placement_edits must not move the world checksum"
    );
    assert_eq!(excluded.to_save().tick, world.to_save().tick);
    assert_eq!(excluded.to_save().placements, world.to_save().placements);
}
