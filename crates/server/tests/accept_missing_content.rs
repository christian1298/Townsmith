//! D-035 server `--accept-missing-content` read-only inspection contract.
//!
//! Strict loads stay fail-closed for a missing pack (`save.content_missing`)
//! and a mismatched pack (`save.content_mismatch`). The explicit CLI opt-in
//! loads the ordinary stores read-only, retains the recorded identity, prints
//! `SERVER_CONTENT_READ_ONLY`, refuses every save with `content_read_only`,
//! and rejects content-mutating commands. Base-only and matching live-pack
//! paths keep their previous read-write behavior.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};
use std::sync::atomic::{AtomicU64, Ordering};

use townsmith_server::protocol::{ClientCommand, ServerMessage, LOOPBACK_SEED, PROTOCOL_VERSION};
use townsmith_server::save::{
    backup_path, codes, content_load_mode, temp_path, ContentIdentity, ContentLoadMode, SaveError,
};
use townsmith_server::world::{ClientRole, ServerWorld};

const SERVER: &str = env!("CARGO_BIN_EXE_townsmith-server");
const COPPER_CHECKSUM: &str =
    "blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0";

static NEXT_DIR: AtomicU64 = AtomicU64::new(0);

struct TempDir(PathBuf);

impl TempDir {
    fn new(label: &str) -> Self {
        let path = std::env::temp_dir().join(format!(
            "townsmith-accept-missing-{label}-{}-{}",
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

fn packs_dir() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../../content/mods")
}

fn identity(pack_id: &str, version: &str, checksum: &str) -> ContentIdentity {
    ContentIdentity {
        pack_id: pack_id.to_string(),
        pack_version: version.to_string(),
        documents_checksum: checksum.to_string(),
    }
}

fn copper_identity() -> ContentIdentity {
    identity("copper:age", "0.1.0", COPPER_CHECKSUM)
}

fn mismatched_identity() -> ContentIdentity {
    identity("copper:age", "0.9.9", &format!("blake3:{}", "a".repeat(64)))
}

fn saved_world(content: Option<ContentIdentity>) -> ServerWorld {
    let mut world = ServerWorld::with_role(LOOPBACK_SEED, ClientRole::Admin);
    world.apply(&ClientCommand::Hello {
        protocol_version: PROTOCOL_VERSION,
        content_hash: "0123456789abcdef".repeat(4),
        player_name: "mayor".to_string(),
    });
    world.apply(&ClientCommand::SetTax {
        resident_rate: 12,
        business_rate: 8,
    });
    world.apply(&ClientCommand::PlaceRoad {
        start: [0, 0],
        end: [8, 0],
    });
    world.content = content;
    world
}

fn write_save(dir: &TempDir, name: &str, world: &ServerWorld) -> (PathBuf, String) {
    let path = dir.join(name);
    let json = world.to_save_json_pretty().expect("save json");
    fs::write(&path, &json).expect("write save");
    (path, json)
}

fn server(args: &[&str]) -> Output {
    Command::new(SERVER)
        .args(args)
        .output()
        .expect("run townsmith-server")
}

fn stdout(output: &Output) -> String {
    String::from_utf8_lossy(&output.stdout).into_owned()
}

fn stderr(output: &Output) -> String {
    String::from_utf8_lossy(&output.stderr).into_owned()
}

#[test]
fn strict_content_load_decision_stays_fail_closed() {
    let saved = copper_identity();
    let error = content_load_mode(None, Some(&saved), false).expect_err("missing");
    assert_eq!(error.code(), codes::CONTENT_MISSING);
    assert!(matches!(error, SaveError::ContentMissing));

    let different = mismatched_identity();
    let error = content_load_mode(Some(&saved), Some(&different), false).expect_err("mismatch");
    assert_eq!(error.code(), codes::CONTENT_MISMATCH);

    let error = content_load_mode(Some(&saved), None, false).expect_err("identity missing");
    assert_eq!(error.code(), codes::CONTENT_IDENTITY_MISSING);
    assert_eq!(
        content_load_mode(None, None, false).expect("base/base"),
        ContentLoadMode::ReadWrite
    );
    assert_eq!(
        content_load_mode(Some(&saved), Some(&saved), false).expect("match"),
        ContentLoadMode::ReadWrite
    );
}

#[test]
fn accept_missing_content_loads_read_only_and_refuses_save_and_mutations() {
    let dir = TempDir::new("missing-fire");
    let world = saved_world(Some(copper_identity()));
    let (path, original) = write_save(&dir, "world.json", &world);

    // Strict load fails and leaves the file byte-identical with no residue.
    let error = ServerWorld::load_from_content_checked(&path, None, false)
        .expect_err("strict missing pack");
    assert_eq!(error.code(), codes::CONTENT_MISSING);
    assert_eq!(fs::read_to_string(&path).expect("file"), original);
    assert!(!temp_path(&path).exists());
    assert!(!backup_path(&path).exists());

    // Opt-in load opens read-only, retains the recorded identity, and resolves
    // no runtime content.
    let loaded = ServerWorld::load_from_content_checked(&path, None, true).expect("read-only load");
    let mut loaded = loaded.world;
    assert!(loaded.is_content_read_only());
    assert_eq!(loaded.content_identity(), Some(&copper_identity()));
    assert!(loaded.runtime_content().is_none());
    assert_eq!(loaded.checksum(), world.checksum());
    assert_eq!(fs::read_to_string(&path).expect("file"), original);

    // Every save is refused with the stable code and touches nothing.
    for result in [
        loaded.save_to(&path),
        loaded.save_to_rotating(&path, 3).map(|report| report.save),
        loaded.to_save_json_pretty().map(|_| unreachable!()),
    ] {
        let error = result.expect_err("read-only save");
        assert_eq!(error.code(), "content_read_only");
        assert!(matches!(error, SaveError::ContentReadOnly));
    }
    assert_eq!(fs::read_to_string(&path).expect("file"), original);
    assert!(!temp_path(&path).exists());
    assert!(!backup_path(&path).exists());

    // Content-mutating commands are refused before changing state; read-only
    // commands still answer.
    let _ = loaded.apply(&ClientCommand::Hello {
        protocol_version: PROTOCOL_VERSION,
        content_hash: "0123456789abcdef".repeat(4),
        player_name: "inspector".to_string(),
    });
    let checksum_before = loaded.checksum();
    let tick_before = loaded.tick;
    match loaded.apply(&ClientCommand::SetTax {
        resident_rate: 1,
        business_rate: 1,
    }) {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "content_read_only"),
        other => panic!("expected content_read_only rejection, got {other:?}"),
    }
    match loaded.apply(&ClientCommand::PlaceRoad {
        start: [0, 4],
        end: [8, 4],
    }) {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "content_read_only"),
        other => panic!("expected content_read_only rejection, got {other:?}"),
    }
    match loaded.apply(&ClientCommand::SetRoadWidth {
        road_id: 1,
        width_m: 12,
    }) {
        ServerMessage::Reject { code, .. } => assert_eq!(code, "content_read_only"),
        other => panic!("expected content_read_only rejection, got {other:?}"),
    }
    assert_eq!(loaded.checksum(), checksum_before);
    assert_eq!(loaded.tick, tick_before);
    let _ = loaded.apply(&ClientCommand::Ping { nonce: 9 });
    assert_eq!(loaded.checksum(), checksum_before);
}

#[test]
fn accept_missing_content_covers_mismatched_pack_and_retains_identity() {
    let dir = TempDir::new("mismatch-fire");
    let world = saved_world(Some(mismatched_identity()));
    let (path, original) = write_save(&dir, "world.json", &world);

    let error = ServerWorld::load_from_content_checked(&path, Some(&copper_identity()), false)
        .expect_err("strict mismatch");
    assert_eq!(error.code(), codes::CONTENT_MISMATCH);
    assert_eq!(fs::read_to_string(&path).expect("file"), original);

    let loaded = ServerWorld::load_from_content_checked(&path, Some(&copper_identity()), true)
        .expect("read-only mismatch");
    assert!(loaded.world.is_content_read_only());
    assert_eq!(
        loaded.world.content_identity(),
        Some(&mismatched_identity())
    );
    assert!(loaded.world.runtime_content().is_none());
    assert_eq!(fs::read_to_string(&path).expect("file"), original);
    let error = loaded.world.save_to(&path).expect_err("save refused");
    assert_eq!(error.code(), "content_read_only");
    assert_eq!(fs::read_to_string(&path).expect("file"), original);
    assert!(!backup_path(&path).exists());
}

#[test]
fn base_only_and_matching_live_pack_loads_stay_read_write() {
    let dir = TempDir::new("readwrite");

    let base = saved_world(None);
    let (base_path, base_json) = write_save(&dir, "base.json", &base);
    let loaded = ServerWorld::load_from_content_checked(&base_path, None, false).expect("base");
    assert!(!loaded.world.is_content_read_only());
    assert!(loaded.world.content_identity().is_none());
    assert_eq!(
        loaded.world.to_save_json_pretty().expect("resave"),
        base_json
    );

    let live = saved_world(Some(copper_identity()));
    let (live_path, live_json) = write_save(&dir, "live.json", &live);
    let loaded =
        ServerWorld::load_from_content_checked(&live_path, Some(&copper_identity()), false)
            .expect("matching live pack");
    assert!(!loaded.world.is_content_read_only());
    assert_eq!(loaded.world.content_identity(), Some(&copper_identity()));
    assert_eq!(
        loaded.world.to_save_json_pretty().expect("resave"),
        live_json
    );
}

#[test]
fn cli_missing_pack_strict_fails_and_flag_prints_read_only_marker() {
    let dir = TempDir::new("cli-missing");
    let world = saved_world(Some(copper_identity()));
    let (path, original) = write_save(&dir, "world.json", &world);
    let path_arg = path.to_string_lossy().into_owned();

    let strict = server(&["--load", &path_arg]);
    assert_eq!(strict.status.code(), Some(1), "stderr: {}", stderr(&strict));
    assert!(
        stderr(&strict).contains("code=save.content_missing"),
        "{}",
        stderr(&strict)
    );
    assert!(!stdout(&strict).contains("SERVER_CONTENT_READ_ONLY"));
    assert_eq!(fs::read_to_string(&path).expect("file"), original);

    let accepted = server(&["--load", &path_arg, "--accept-missing-content"]);
    assert!(
        accepted.status.success(),
        "stdout: {} stderr: {}",
        stdout(&accepted),
        stderr(&accepted)
    );
    let text = stdout(&accepted);
    let marker = text
        .lines()
        .find(|line| line.starts_with("SERVER_CONTENT_READ_ONLY "))
        .unwrap_or_else(|| panic!("missing read-only marker: {text}"));
    assert!(marker.contains("status=ok"), "{marker}");
    assert!(marker.contains("mode=read_only"), "{marker}");
    assert!(marker.contains("reason=missing"), "{marker}");
    assert!(marker.contains("pack=copper:age"), "{marker}");
    assert!(marker.contains("version=0.1.0"), "{marker}");
    assert!(marker.contains(COPPER_CHECKSUM), "{marker}");
    assert_eq!(fs::read_to_string(&path).expect("file"), original);
    assert!(!temp_path(&path).exists());
    assert!(!backup_path(&path).exists());
}

#[test]
fn cli_mismatched_pack_strict_fails_and_flag_reports_mismatch() {
    let dir = TempDir::new("cli-mismatch");
    let world = saved_world(Some(mismatched_identity()));
    let (path, original) = write_save(&dir, "world.json", &world);
    let path_arg = path.to_string_lossy().into_owned();
    let packs = packs_dir();
    let packs_arg = packs.to_string_lossy().into_owned();

    let strict = server(&[
        "--load",
        &path_arg,
        "--content-packs",
        &packs_arg,
        "--live-pack",
        "copper:age",
    ]);
    assert_eq!(strict.status.code(), Some(1), "stderr: {}", stderr(&strict));
    assert!(
        stderr(&strict).contains("code=save.content_mismatch"),
        "{}",
        stderr(&strict)
    );
    assert_eq!(fs::read_to_string(&path).expect("file"), original);

    let accepted = server(&[
        "--load",
        &path_arg,
        "--content-packs",
        &packs_arg,
        "--live-pack",
        "copper:age",
        "--accept-missing-content",
    ]);
    assert!(
        accepted.status.success(),
        "stdout: {} stderr: {}",
        stdout(&accepted),
        stderr(&accepted)
    );
    let text = stdout(&accepted);
    let marker = text
        .lines()
        .find(|line| line.starts_with("SERVER_CONTENT_READ_ONLY "))
        .unwrap_or_else(|| panic!("missing read-only marker: {text}"));
    assert!(marker.contains("reason=mismatch"), "{marker}");
    assert!(marker.contains("pack=copper:age"), "{marker}");
    assert!(marker.contains("version=0.9.9"), "{marker}");
    assert!(
        marker.contains(&format!("blake3:{}", "a".repeat(64))),
        "{marker}"
    );
    assert!(
        !text.contains("SERVER_SAVE status=error"),
        "read-only mismatch should load: {text}"
    );
    assert_eq!(fs::read_to_string(&path).expect("file"), original);
    assert!(!temp_path(&path).exists());
    assert!(!backup_path(&path).exists());
}

#[test]
fn cli_matching_live_pack_and_base_only_do_not_enter_read_only_mode() {
    let dir = TempDir::new("cli-rw");
    let packs = packs_dir();
    let packs_arg = packs.to_string_lossy().into_owned();

    let live_world = saved_world(Some(copper_identity()));
    let (live_path, _) = write_save(&dir, "live.json", &live_world);
    let live_arg = live_path.to_string_lossy().into_owned();
    let output = server(&[
        "--load",
        &live_arg,
        "--content-packs",
        &packs_arg,
        "--live-pack",
        "copper:age",
    ]);
    assert!(
        output.status.success(),
        "stdout: {} stderr: {}",
        stdout(&output),
        stderr(&output)
    );
    assert!(!stdout(&output).contains("SERVER_CONTENT_READ_ONLY"));

    let base_world = saved_world(None);
    let (base_path, base_json) = write_save(&dir, "base.json", &base_world);
    let base_arg = base_path.to_string_lossy().into_owned();
    let output = server(&["--load", &base_arg, "--accept-missing-content"]);
    assert!(
        output.status.success(),
        "stdout: {} stderr: {}",
        stdout(&output),
        stderr(&output)
    );
    assert!(!stdout(&output).contains("SERVER_CONTENT_READ_ONLY"));
    assert_eq!(fs::read_to_string(&base_path).expect("file"), base_json);
}
