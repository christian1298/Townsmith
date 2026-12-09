//! Committed save-compatibility goldens (docs/75 §7.4, docs/87 §5).
//!
//! `benchmarks/saves/` holds four small, deterministic documents produced by
//! the authoritative server save writer:
//!
//! | Fixture | What it pins |
//! |---|---|
//! | `v1_base_only.json` | Today's outer v1 base-only writer output: no content identity and no optional store keys. |
//! | `legacy_world_v1.json` | The original nine-field `world.json` shape (seed, tick, counts, paused, economy, roads) with no later optional key. |
//! | `v1_optional_stores.json` | One document with `players`, `settlements`, `placements`, and `construction` all populated. |
//! | `v3_content_pack.json` | Outer v3 with a top-level `content` identity (D-045). |
//!
//! Each positive fixture must load, report its pinned world checksum and
//! identity, and re-save byte-identically both in memory and through the
//! atomic file path. Two negative fixtures pin the fail-closed boundary: a
//! future outer version and malformed JSON, neither of which may partially
//! load or touch the file it was read from.
//!
//! Marker: `SAVE_GOLDEN files=4 roundtrip=4 status=ok`.
//!
//! Regenerate after an intentional schema change, then update [`GOLDENS`]
//! with the printed checksums:
//!
//! ```text
//! cargo test -p townsmith-server --test save_golden regenerate_save_goldens -- --ignored --nocapture
//! ```
//!
//! No network, no wall-clock reads, and the fixed [`LOOPBACK_SEED`].

use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

use core_city::construction::ConstructionStore;
use core_city::placement::{PlacementRequest, PlacementStore};
use core_city::player::PlayerRegistry;
use core_city::settlement::{SettlementRequest, SettlementRole, SettlementStore};

use townsmith_server::protocol::{ClientCommand, TimeAction, LOOPBACK_SEED, PROTOCOL_VERSION};
use townsmith_server::save::{
    backup_path, codes, temp_path, ContentIdentity, SaveError, SERVER_SAVE_CONTENT_FORMAT_VERSION,
};
use townsmith_server::world::{ClientRole, ServerWorld};

/// Positive fixtures in matrix order, with the identity each one must report.
struct Golden {
    file: &'static str,
    checksum: &'static str,
    content: Option<(&'static str, &'static str)>,
}

const GOLDENS: [Golden; 4] = [
    Golden {
        file: "v1_base_only.json",
        checksum: "70e25aff45867b94",
        content: None,
    },
    Golden {
        file: "legacy_world_v1.json",
        checksum: "8bb23cf5a28971dc",
        content: None,
    },
    Golden {
        file: "v1_optional_stores.json",
        checksum: "4a1acbe69dbe1504",
        content: None,
    },
    Golden {
        file: "v3_content_pack.json",
        checksum: "770851022068539f",
        content: Some(("example:copper_age", "0.1.0")),
    },
];

static NEXT_DIR: AtomicU64 = AtomicU64::new(0);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-save-golden-{label}-{}-{}",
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
fn fixture_dir() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../benchmarks/saves")
}

fn hello() -> ClientCommand {
    ClientCommand::Hello {
        protocol_version: PROTOCOL_VERSION,
        content_hash: "0123456789abcdef".repeat(4),
        player_name: "mayor".to_string(),
    }
}

/// Current outer v1 writer output with session state and no optional stores.
///
/// The player registry is explicitly reset: `Hello` registers a name, and a
/// base-only document must omit the optional `players` key.
fn base_only_world() -> ServerWorld {
    let mut world = ServerWorld::with_role(LOOPBACK_SEED, ClientRole::Admin);
    world.apply(&hello());
    world.apply(&ClientCommand::SetTax {
        resident_rate: 12,
        business_rate: 8,
    });
    world.apply(&ClientCommand::PlaceRoad {
        start: [0, 0],
        end: [8, 0],
    });
    world.apply(&ClientCommand::TimeControl {
        action: TimeAction::Pause,
    });
    world.players = PlayerRegistry::new(LOOPBACK_SEED);
    world
}

/// The original `world.json` shape: the nine fields the first server writer
/// emitted, before optional stores and placement edits existed.
fn legacy_world() -> ServerWorld {
    let mut world = ServerWorld::new(LOOPBACK_SEED);
    world.population = 4;
    world.employed = 2;
    world.buildings = 1;
    world.tick = 0;
    world.paused = false;
    world
}

fn placement_store() -> PlacementStore {
    let request = PlacementRequest {
        blueprint_id: "townsmith:golden_house".to_string(),
        blueprint_hash: format!("blake3:{}", "ab".repeat(32)),
        blueprint_path: format!("tsbp:blake3:{}", "ab".repeat(32)),
        name: "Golden House".to_string(),
        bounds_m: [3.2, 3.2, 3.2],
        center_x: 0.0,
        center_z: 0.0,
        rotation_deg: 0,
        material_cost: 100.0,
        resident_capacity: 2,
        job_slots: 1,
        solid_voxels: 10,
        structure: None,
    };
    let mut placements = PlacementStore::new(LOOPBACK_SEED);
    placements
        .place(&request, |_, _| 40)
        .expect("placement record");
    placements
}

fn construction_store() -> ConstructionStore {
    let mut construction = ConstructionStore::default();
    construction
        .add_priced_site(1, 10, 100.0)
        .expect("construction site");
    construction
}

/// Every optional store populated: two players, one owned settlement with a
/// member and tax, one placement, and one construction site.
fn optional_stores_world() -> ServerWorld {
    let mut world = ServerWorld::with_role(LOOPBACK_SEED, ClientRole::Admin);
    world.apply(&hello());
    let owner = world.player_id().expect("hello assigns a player id");
    let builder = world.players.register("builder").expect("builder").id;

    let mut settlements = SettlementStore::new(LOOPBACK_SEED);
    let settlement = settlements
        .found_for_player(
            &SettlementRequest {
                name: "Golden Settlement".to_string(),
                owner: "mayor".to_string(),
                center: [4, -4],
                radius_m: 64,
            },
            owner,
        )
        .expect("found settlement");
    settlements
        .invite(
            owner,
            settlement.id,
            builder,
            SettlementRole::Builder,
            settlement.membership_revision,
        )
        .expect("invite member");
    settlements
        .set_tax_rate(owner, settlement.id, 7)
        .expect("settlement tax");
    world.settlements = Some(settlements);
    world.placements = Some(placement_store());
    world.construction = Some(construction_store());
    world
}

fn content_identity() -> ContentIdentity {
    ContentIdentity {
        pack_id: "example:copper_age".to_string(),
        pack_version: "0.1.0".to_string(),
        documents_checksum: format!("blake3:{}", "a".repeat(64)),
    }
}

/// Outer v3 with one live pack identity (D-045).
fn content_pack_world() -> ServerWorld {
    let mut world = ServerWorld::new(LOOPBACK_SEED);
    world.tick = 6;
    world.paused = true;
    world.content = Some(content_identity());
    world
}

fn fixtures() -> Vec<(&'static str, ServerWorld)> {
    vec![
        ("v1_base_only.json", base_only_world()),
        ("legacy_world_v1.json", legacy_world()),
        ("v1_optional_stores.json", optional_stores_world()),
        ("v3_content_pack.json", content_pack_world()),
    ]
}

fn future_version_json() -> String {
    let base = base_only_world().to_save_json_pretty().expect("base json");
    let mut value: serde_json::Value = serde_json::from_str(&base).expect("value");
    value["format_version"] = 99.into();
    serde_json::to_string_pretty(&value).expect("future json")
}

fn malformed_json() -> &'static str {
    // Truncated mid-object: not JSON, and not UTF-8-invalid, so the failure is
    // the parser rather than the decode step.
    "{\n  \"format_version\": 1,\n  \"seed\": 7,\n"
}

#[test]
fn save_golden_matrix() {
    let dir = fixture_dir();
    let temp = TempDir::new("matrix");
    let mut roundtrip = 0;

    for golden in &GOLDENS {
        let path = dir.join(golden.file);
        let bytes = fs::read(&path)
            .unwrap_or_else(|error| panic!("{}: cannot read fixture: {error}", golden.file));
        let text = std::str::from_utf8(&bytes)
            .unwrap_or_else(|error| panic!("{}: not UTF-8: {error}", golden.file));

        let world = ServerWorld::from_save_json(text)
            .unwrap_or_else(|error| panic!("{}: load failed: {error}", golden.file));

        // Pinned world identity.
        assert_eq!(world.checksum(), golden.checksum, "{}", golden.file);
        match golden.content {
            None => assert!(
                world.content_identity().is_none(),
                "{} must not carry a content identity",
                golden.file
            ),
            Some((pack_id, pack_version)) => {
                let identity = world
                    .content_identity()
                    .unwrap_or_else(|| panic!("{}: missing content identity", golden.file));
                assert_eq!(identity.pack_id, pack_id, "{}", golden.file);
                assert_eq!(identity.pack_version, pack_version, "{}", golden.file);
                assert_eq!(
                    identity.documents_checksum,
                    content_identity().documents_checksum,
                    "{}",
                    golden.file
                );
            }
        }

        // In-memory re-save is byte-identical: the format promises a
        // normalized document, not a semantic equivalent.
        let resaved = world
            .to_save_json_pretty()
            .unwrap_or_else(|error| panic!("{}: re-save failed: {error}", golden.file));
        assert_eq!(resaved, text, "{} re-saves byte-identically", golden.file);

        // File path: the atomic writer emits the same bytes, the loader
        // restores the same checksum, and no `.tmp`/`.bak` is left behind.
        let out = temp.join(golden.file);
        let report = world.save_to(&out).expect("file save");
        assert!(!report.backup_rotated, "{}", golden.file);
        assert_eq!(
            fs::read(&out).expect("read back"),
            bytes,
            "{} file bytes",
            golden.file
        );
        assert!(!temp_path(&out).exists(), "{} left a .tmp", golden.file);
        assert!(!backup_path(&out).exists(), "{} left a .bak", golden.file);

        let loaded = ServerWorld::load_from(&out).expect("file load");
        assert!(!loaded.report.recovered_from_backup, "{}", golden.file);
        assert_eq!(
            loaded.report.bytes,
            bytes.len() as u64,
            "{} byte count",
            golden.file
        );
        assert_eq!(loaded.world.checksum(), golden.checksum, "{}", golden.file);

        roundtrip += 1;
    }

    assert_eq!(roundtrip, GOLDENS.len());
    println!(
        "SAVE_GOLDEN files={} roundtrip={} status=ok",
        GOLDENS.len(),
        roundtrip
    );
}

#[test]
fn save_golden_negatives_fail_closed() {
    let dir = fixture_dir();
    let temp = TempDir::new("negative");

    // Future outer version: an otherwise valid base document.
    let future = fs::read(dir.join("negative_future_version.json")).expect("future fixture");
    let future_text = std::str::from_utf8(&future).expect("utf8");
    {
        let mut value: serde_json::Value = serde_json::from_str(future_text).expect("future json");
        assert_eq!(value["format_version"], 99);
        // Only the version gate rejects it: patching the version back to 1
        // yields a loadable document, so nothing else is wrong.
        value["format_version"] = 1.into();
        ServerWorld::from_save_json(&serde_json::to_string_pretty(&value).expect("render"))
            .expect("same document at v1 loads");
    }
    let error = ServerWorld::from_save_json(future_text).expect_err("future version");
    assert_eq!(error.code(), codes::UNSUPPORTED_VERSION);
    assert!(matches!(error, SaveError::UnsupportedVersion(99)));

    // A future primary must not downgrade to a valid `.bak`, rewrite the
    // primary, or leave a `.tmp`.
    let primary = temp.join("world.json");
    fs::write(&primary, &future).expect("write future primary");
    let baseline = fs::read(dir.join("v1_base_only.json")).expect("base fixture");
    fs::write(backup_path(&primary), &baseline).expect("write v1 backup");
    let error = ServerWorld::load_from(&primary).expect_err("future file");
    assert_eq!(error.code(), codes::UNSUPPORTED_VERSION);
    assert!(matches!(error, SaveError::UnsupportedVersion(99)));
    assert_eq!(
        fs::read(&primary).expect("primary"),
        future,
        "primary untouched"
    );
    assert_eq!(
        fs::read(backup_path(&primary)).expect("backup"),
        baseline,
        "backup untouched"
    );
    assert!(!temp_path(&primary).exists(), "rejected load left a .tmp");

    // Malformed JSON: direct parsing fails with the typed JSON error; the
    // file boundary wraps it as corruption, as documented in docs/75 §7.
    let malformed = fs::read(dir.join("negative_malformed.json")).expect("malformed fixture");
    let malformed_text = std::str::from_utf8(&malformed).expect("utf8");
    let error = ServerWorld::from_save_json(malformed_text).expect_err("malformed direct");
    assert_eq!(error.code(), codes::INVALID_JSON);

    let broken = temp.join("malformed.json");
    fs::write(&broken, &malformed).expect("write malformed");
    let error = ServerWorld::load_from(&broken).expect_err("malformed file");
    assert_eq!(error.code(), codes::CORRUPT);
    assert_eq!(
        fs::read(&broken).expect("malformed"),
        malformed,
        "malformed file untouched"
    );
    assert!(!temp_path(&broken).exists());
    assert!(!backup_path(&broken).exists());
}

/// Rewrite the committed fixtures. Ignored by default; run explicitly after an
/// intentional schema change and copy the printed checksums into [`GOLDENS`].
#[test]
#[ignore = "writes benchmarks/saves; run explicitly to regenerate after a schema change"]
fn regenerate_save_goldens() {
    let dir = fixture_dir();
    fs::create_dir_all(&dir).expect("fixture dir");

    for (name, world) in fixtures() {
        let json = world.to_save_json_pretty().expect("fixture json");
        fs::write(dir.join(name), &json).expect("write fixture");
        println!(
            "SAVE_GOLDEN_FIXTURE file={name} checksum={} bytes={}",
            world.checksum(),
            json.len()
        );
    }

    let future = future_version_json();
    fs::write(dir.join("negative_future_version.json"), &future).expect("future fixture");
    let malformed = malformed_json();
    fs::write(dir.join("negative_malformed.json"), malformed).expect("malformed fixture");
    println!(
        "SAVE_GOLDEN_FIXTURE negatives=2 future_bytes={} malformed_bytes={}",
        future.len(),
        malformed.len()
    );
    assert_eq!(
        SERVER_SAVE_CONTENT_FORMAT_VERSION, 3,
        "the v3 fixture pins outer version 3"
    );
}
