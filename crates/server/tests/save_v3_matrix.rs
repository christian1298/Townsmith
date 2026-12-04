//! Outer v3 live-content identity matrix (D-045, docs/93).
//!
//! Covers the server save boundary only: v1 stays base-only and byte-identical,
//! v3 round-trips its identity, malformed or inconsistent identities fail
//! closed, and unknown versions never downgrade to `.bak` or leave a `.tmp`.

use std::fs;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};

use townsmith_server::protocol::{ClientCommand, LOOPBACK_SEED, PROTOCOL_VERSION};
use townsmith_server::save::{
    backup_path, codes, temp_path, ContentIdentity, SaveError, SERVER_SAVE_CONTENT_FORMAT_VERSION,
};
use townsmith_server::world::{ClientRole, ServerWorld};

static NEXT_DIR: AtomicU64 = AtomicU64::new(0);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-save-v3-{label}-{}-{}",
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

fn identity() -> ContentIdentity {
    ContentIdentity {
        pack_id: "example:copper_age".to_string(),
        pack_version: "0.1.0".to_string(),
        documents_checksum: format!("blake3:{}", "a".repeat(64)),
    }
}

fn base_world() -> ServerWorld {
    let mut world = ServerWorld::with_role(LOOPBACK_SEED, ClientRole::Admin);
    world.apply(&ClientCommand::Hello {
        protocol_version: PROTOCOL_VERSION,
        content_hash: "0123456789abcdef".repeat(4),
        player_name: "mayor".to_string(),
    });
    world.population = 10;
    world.employed = 5;
    world.buildings = 1;
    world
}

#[test]
fn base_only_v1_has_no_content_and_round_trips_bytes() {
    let world = base_world();
    let json = world.to_save_json_pretty().expect("json");
    assert!(json.contains("\"format_version\": 1"));
    assert!(!json.contains("\"content\""));

    let loaded = ServerWorld::from_save_json(&json).expect("load");
    assert!(loaded.content_identity().is_none());
    assert_eq!(loaded.to_save_json_pretty().expect("resave"), json);
}

#[test]
fn v3_save_round_trips_identity() {
    let mut world = base_world();
    world.content = Some(identity());
    let json = world.to_save_json_pretty().expect("json");
    assert!(json.contains(&format!(
        "\"format_version\": {SERVER_SAVE_CONTENT_FORMAT_VERSION}"
    )));
    assert!(json.contains("example:copper_age"));

    let loaded = ServerWorld::from_save_json(&json).expect("load");
    assert_eq!(loaded.content_identity(), Some(&identity()));
    assert_eq!(loaded.to_save_json_pretty().expect("resave"), json);
}

#[test]
fn v3_without_content_is_rejected() {
    let mut world = base_world();
    world.content = Some(identity());
    let mut value: serde_json::Value =
        serde_json::from_str(&world.to_save_json_pretty().expect("json")).expect("value");
    value.as_object_mut().expect("object").remove("content");

    let error = ServerWorld::from_save_json(&serde_json::to_string(&value).expect("render"))
        .expect_err("missing identity");
    assert_eq!(error.code(), codes::CONTENT_IDENTITY_MISSING);
}

#[test]
fn v1_with_content_and_malformed_identity_are_rejected() {
    let world = base_world();
    let mut value: serde_json::Value =
        serde_json::from_str(&world.to_save_json_pretty().expect("json")).expect("value");
    value["content"] = serde_json::to_value(identity()).expect("identity");
    let error = ServerWorld::from_save_json(&serde_json::to_string(&value).expect("render"))
        .expect_err("v1 content");
    assert_eq!(error.code(), codes::INVALID_CONTENT_IDENTITY);

    for checksum in ["deadbeef", "blake3:XYZ", "blake3:abc"] {
        let mut bad = identity();
        bad.documents_checksum = checksum.to_string();
        let mut world = base_world();
        world.content = Some(bad);
        let error = world.to_save_json_pretty().expect_err("bad checksum");
        assert_eq!(error.code(), codes::INVALID_CONTENT_IDENTITY, "{checksum}");
    }
}

#[test]
fn content_identity_expectation_matrix() {
    let mut world = base_world();
    // Base world, base server.
    world.validate_content_identity(None).expect("base/base");
    // Base world, live server: dropping pack content would corrupt the world.
    let error = world
        .validate_content_identity(Some(&identity()))
        .expect_err("base/live");
    assert_eq!(error.code(), codes::CONTENT_IDENTITY_MISSING);

    world.content = Some(identity());
    // Live world, base server: the save requires a pack the server lacks.
    let error = world
        .validate_content_identity(None)
        .expect_err("live/base");
    assert_eq!(error.code(), codes::CONTENT_MISSING);
    world
        .validate_content_identity(Some(&identity()))
        .expect("match");

    let mut other = identity();
    other.pack_version = "0.2.0".to_string();
    let error = world
        .validate_content_identity(Some(&other))
        .expect_err("mismatch");
    assert_eq!(error.code(), codes::CONTENT_MISMATCH);
    assert!(error.to_string().contains("0.2.0"), "{error}");
}

#[test]
fn v2_and_future_versions_fail_closed_without_side_effects() {
    let world = base_world();
    let baseline = world.to_save_json_pretty().expect("json");

    for version in [2_u16, 99] {
        let mut value: serde_json::Value = serde_json::from_str(&baseline).expect("value");
        value["format_version"] = version.into();
        value["content"] = serde_json::to_value(identity()).expect("identity");
        let document = serde_json::to_string_pretty(&value).expect("render");

        let dir = TempDir::new(&format!("v{version}"));
        let path = dir.join("world.json");
        fs::write(&path, &document).expect("write primary");
        fs::write(backup_path(&path), &baseline).expect("write backup");

        let error = ServerWorld::load_from(&path).expect_err("future version");
        assert_eq!(error.code(), codes::UNSUPPORTED_VERSION);
        assert!(matches!(error, SaveError::UnsupportedVersion(found) if found == version));
        assert_eq!(fs::read_to_string(&path).expect("primary"), document);
        assert_eq!(
            fs::read_to_string(backup_path(&path)).expect("backup"),
            baseline
        );
        assert!(!temp_path(&path).exists(), "rejected load left a .tmp");
    }
}
