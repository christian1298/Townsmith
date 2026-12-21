//! Older-shape save migration fixture (docs/75 §7.5, docs/87 §4).
//!
//! `benchmarks/saves/migration_v1_min.json` is the current outer-v1 writer
//! output for a world with placements, construction, and players, but **no
//! `settlements` store**. That is the document a server build that predates the
//! D-019/D-033 settlement layer wrote for the same city, so it pins the
//! additive-optional-field promise in the direction that matters: an older save
//! must load into today's reader without a rewrite.
//!
//! The derivation is mechanical and checked here: the fixture's JSON value plus
//! the `settlements` value from `v1_optional_stores.json` must equal that
//! fixture's JSON value exactly, so the only difference between the two
//! documents is the one store that did not exist yet.
//!
//! What the fixture pins:
//!
//! - the absent store defaults to "no settlement layer" (`settlements` stays
//!   `None`) instead of being invented or partially populated;
//! - the stores that did exist (placements, construction, players) survive with
//!   their ids, revisions, and seeds intact;
//! - the world checksum excludes the absent store, and no `content` identity is
//!   implied by a v1 document;
//! - re-saving the migrated world is byte-identical, so a migrated city is not
//!   silently rewritten on the next autosave;
//! - unknown top-level fields stay ignored by design (only the `content`
//!   identity is strict), which is the behavior docs/87 §4 now states.
//!
//! No network, no wall-clock reads, and the fixed `LOOPBACK_SEED` come with the
//! fixtures. Marker:
//! `SAVE_MIGRATION file=migration_v1_min.json migrated=1 roundtrip=1 status=ok`.

use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

use townsmith_server::save::{backup_path, codes, temp_path, SaveError};
use townsmith_server::world::ServerWorld;

/// The older-shape document under test.
const MIGRATION_FILE: &str = "migration_v1_min.json";
/// The current-shape document the migration fixture is derived from.
const CURRENT_FILE: &str = "v1_optional_stores.json";
/// Pinned world checksum of the migrated world (settlements absent).
const MIGRATION_CHECKSUM: &str = "70a7cee6ef0af6ee";
/// Pinned checksum of the wider document, for contrast.
const CURRENT_CHECKSUM: &str = "4a1acbe69dbe1504";

static NEXT_DIR: AtomicU64 = AtomicU64::new(0);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-save-migration-{label}-{}-{}",
            std::process::id(),
            NEXT_DIR.fetch_add(1, Ordering::Relaxed)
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

/// The committed fixture directory, relative to this crate.
///
/// `TOWNSMITH_SAVE_MIGRATION_FIXTURES` overrides it with a temporary fixture
/// root. It is internal and test-only: `scripts/check_save_migration.sh
/// --self-test` uses it to exercise migrations over copies of the committed
/// saves without writing the repository.
fn fixture_dir() -> PathBuf {
    match std::env::var_os("TOWNSMITH_SAVE_MIGRATION_FIXTURES") {
        Some(dir) => PathBuf::from(dir),
        None => Path::new(env!("CARGO_MANIFEST_DIR")).join("../../benchmarks/saves"),
    }
}

fn read_fixture(name: &str) -> String {
    let path = fixture_dir().join(name);
    fs::read_to_string(&path).unwrap_or_else(|error| panic!("{name}: cannot read fixture: {error}"))
}

fn json_value(text: &str) -> serde_json::Value {
    serde_json::from_str(text).expect("fixture is JSON")
}

/// Strip the `settlements` store from the current-shape document and render the
/// result with the writer's own serializer.
fn migrate_current_document(current: &str) -> (String, ServerWorld) {
    let mut world = ServerWorld::from_save_json(current).expect("current fixture loads");
    assert!(
        world.settlements.is_some(),
        "the current fixture must carry the store that is being removed"
    );
    world.settlements = None;
    let json = world.to_save_json_pretty().expect("migrated writer output");
    (json, world)
}

#[test]
fn save_migration_older_shape_defaults_the_stripped_store() {
    let fixture = read_fixture(MIGRATION_FILE);
    let current = read_fixture(CURRENT_FILE);

    // The document really is the older shape: the newer optional store and the
    // later edit log are absent, and a v1 save carries no content identity.
    assert!(!fixture.contains("\"settlements\""), "store must be absent");
    assert!(
        !fixture.contains("\"placement_edits\""),
        "the edit log did not exist in this shape"
    );
    assert!(!fixture.contains("\"content\""), "v1 never emits content");

    // Derivation check: fixture == current document minus the one store. Value
    // equality is key-order insensitive, so this pins the payload difference.
    let fixture_value = json_value(&fixture);
    let mut current_value = json_value(&current);
    let removed = current_value
        .as_object_mut()
        .expect("object")
        .remove("settlements")
        .expect("current fixture has settlements");
    assert!(removed.is_object());
    assert_eq!(
        fixture_value, current_value,
        "{MIGRATION_FILE} must differ from {CURRENT_FILE} only by `settlements`"
    );

    let world = ServerWorld::from_save_json(&fixture).expect("older shape loads");

    // Missing store defaults to "no settlement layer" — not an empty store, and
    // not a partially reconstructed one.
    assert!(
        world.settlements.is_none(),
        "an absent settlements store must default to None"
    );

    // The stores that already existed are untouched by the migration.
    let reference = ServerWorld::from_save_json(&current).expect("current shape loads");
    assert_eq!(world.players, reference.players);
    assert_eq!(world.placements, reference.placements);
    assert_eq!(world.construction, reference.construction);
    assert_eq!(world.tick, reference.tick);
    assert_eq!(world.economy, reference.economy);
    assert_eq!(world.roads, reference.roads);

    // Identity and checksum expectations: identity-free v1, and the absence of
    // settlements moves the world checksum (the store is a checksum input when
    // it is present).
    assert!(world.content_identity().is_none());
    assert_eq!(world.checksum(), MIGRATION_CHECKSUM, "pinned checksum");
    assert_eq!(reference.checksum(), CURRENT_CHECKSUM, "wider document");
    assert_ne!(
        world.checksum(),
        reference.checksum(),
        "the settlement store is a world checksum input"
    );

    // In-memory re-save: the migrated world writes the same bytes, so an older
    // save is not rewritten with an invented empty store.
    let resaved = world.to_save_json_pretty().expect("re-save");
    assert_eq!(resaved, fixture, "re-save is byte-identical");

    // Second load is byte-stable through the atomic file path too, with no
    // `.tmp`/`.bak` residue.
    let temp = TempDir::new("roundtrip");
    let out = temp.join(MIGRATION_FILE);
    let report = world.save_to(&out).expect("file save");
    assert!(!report.backup_rotated);
    assert_eq!(fs::read(&out).expect("read back"), fixture.as_bytes());
    assert!(!temp_path(&out).exists(), "left a .tmp");
    assert!(!backup_path(&out).exists(), "left a .bak");

    let loaded = ServerWorld::load_from(&out).expect("file load");
    assert!(!loaded.report.recovered_from_backup);
    assert_eq!(loaded.report.bytes, fixture.len() as u64);
    assert_eq!(loaded.world.checksum(), MIGRATION_CHECKSUM);
    assert!(loaded.world.settlements.is_none());
    assert_eq!(
        loaded.world.to_save_json_pretty().expect("second re-save"),
        fixture,
        "second load is byte-stable"
    );

    println!("SAVE_MIGRATION file={MIGRATION_FILE} migrated=1 roundtrip=1 status=ok");
}

#[test]
fn save_migration_content_identity_rejects_unknown_fields() {
    let v3 = read_fixture("v3_content_pack.json");
    let mut value = json_value(&v3);
    let identity = value["content"].as_object_mut().expect("content object");
    identity.insert("future_pack_field".to_string(), 7.into());

    // Only the identity struct is strict. The added field sits inside
    // `content`, so the nested deny-unknown-fields rule rejects the document
    // before a world is built.
    let error = ServerWorld::from_save_json(&serde_json::to_string_pretty(&value).expect("render"))
        .expect_err("unknown content field must fail closed");
    assert_eq!(error.code(), codes::INVALID_JSON);
    assert!(matches!(error, SaveError::InvalidJson(_)));
    let message = error.to_string();
    assert!(
        message.contains("unknown field"),
        "reason must name the unknown field: {message}"
    );

    // Removing the unknown field restores the v3 document, so the rejection is
    // the unknown field and nothing else.
    value["content"]
        .as_object_mut()
        .expect("content object")
        .remove("future_pack_field");
    let restored =
        ServerWorld::from_save_json(&serde_json::to_string_pretty(&value).expect("render"))
            .expect("v3 document without the unknown field loads");
    assert_eq!(restored.checksum(), "770851022068539f");
    assert!(restored.content_identity().is_some());
}

/// Rewrite `benchmarks/saves/migration_v1_min.json` from the current-shape
/// fixture with the settlement store removed. Ignored by default; run after an
/// intentional schema change and copy the printed checksum into
/// [`MIGRATION_CHECKSUM`].
#[test]
#[ignore = "writes benchmarks/saves; run explicitly to regenerate the migration fixture"]
fn regenerate_migration_fixture() {
    let current = read_fixture(CURRENT_FILE);
    let (json, world) = migrate_current_document(&current);
    let dir = fixture_dir();
    fs::create_dir_all(&dir).expect("fixture dir");
    fs::write(dir.join(MIGRATION_FILE), &json).expect("write fixture");
    println!(
        "SAVE_MIGRATION_FIXTURE file={MIGRATION_FILE} checksum={} bytes={}",
        world.checksum(),
        json.len()
    );
}
