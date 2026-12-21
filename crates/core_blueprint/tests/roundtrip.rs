use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};

use core_blueprint::{
    compute_hash, encode_voxels, load_tsbp, load_tsbp_with_dependencies,
    load_tsbp_with_dependency_issues, load_tsbp_with_dependency_provider,
    load_tsbp_with_dependency_provider_issues, save_tsbp, save_tsbp_with_hash, Blueprint,
    BlueprintError, BlueprintMetadata, BlueprintStats, DependencyIssue, DependencyKind,
    DependencyReason, StructuralSystem, StructureSpec, FORMAT_VERSION,
};
use core_voxel::volume::{VolumeConfig, VolumePos, VoxelVolume};

fn temp_dir(name: &str) -> PathBuf {
    let stamp = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |duration| duration.as_nanos());
    let path = std::env::temp_dir().join(format!(
        "townsmith-blueprint-{name}-{}-{stamp}",
        std::process::id()
    ));
    fs::create_dir_all(&path).expect("temp dir");
    path
}

fn test_volume() -> VoxelVolume {
    let mut volume = VoxelVolume::new(VolumeConfig::new(2, 1, 2).unwrap()).unwrap();
    volume
        .fill_box(VolumePos::new(0, 0, 0), VolumePos::new(4, 1, 4), 1)
        .unwrap();
    volume.set_voxel(VolumePos::new(33, 0, 35), 2).unwrap();
    volume
}

fn test_blueprint() -> Blueprint {
    let volume = test_volume();
    let mut metadata = BlueprintMetadata::new("local:test", "Test House");
    metadata.tags.push("test".to_string());
    Blueprint::new(metadata, volume)
}

fn write_zip(path: &Path, entries: &[(&str, &[u8])]) {
    let file = fs::File::create(path).expect("zip file");
    let mut zip = zip::ZipWriter::new(file);
    let options = zip::write::SimpleFileOptions::default()
        .compression_method(zip::CompressionMethod::Stored)
        .unix_permissions(0o644);
    for (name, data) in entries {
        zip.start_file(*name, options).unwrap();
        zip.write_all(data).unwrap();
    }
    zip.finish().unwrap();
}

#[test]
fn roundtrip_preserves_volume_and_hash() {
    let dir = temp_dir("roundtrip");
    let path = dir.join("test.tsbp");
    let blueprint = test_blueprint();
    save_tsbp(&path, &blueprint).expect("save");
    let loaded = load_tsbp(&path).expect("load");

    assert_eq!(loaded.volume, blueprint.volume);
    assert_eq!(loaded.metadata.id, "local:test");
    assert_eq!(loaded.metadata.format_version, FORMAT_VERSION);
    assert_eq!(loaded.metadata.solid_voxels, 17);
    assert!(loaded.metadata.content_hash.starts_with("blake3:"));
    assert!(!dir.join(".test.tsbp.tmp").exists());

    let leftovers: Vec<_> = fs::read_dir(&dir)
        .unwrap()
        .filter_map(Result::ok)
        .filter(|entry| entry.file_name().to_string_lossy().ends_with(".tmp"))
        .collect();
    assert!(leftovers.is_empty());
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn save_with_hash_returns_the_file_hash() {
    let dir = temp_dir("save-hash");
    let path = dir.join("hash.tsbp");
    let blueprint = test_blueprint();
    let returned = save_tsbp_with_hash(&path, &blueprint).expect("save");
    let loaded = load_tsbp(&path).expect("load");

    assert_eq!(returned, loaded.metadata.content_hash);
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn empty_volume_roundtrips() {
    let dir = temp_dir("empty");
    let path = dir.join("empty.tsbp");
    let volume = VoxelVolume::new(VolumeConfig::new(1, 1, 1).unwrap()).unwrap();
    let blueprint = Blueprint::new(BlueprintMetadata::new("local:empty", "Empty"), volume);
    save_tsbp(&path, &blueprint).expect("save");
    let loaded = load_tsbp(&path).expect("load");
    assert_eq!(loaded.volume.solid_count(), 0);
    assert_eq!(loaded.metadata.solid_voxels, 0);
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn sparse_large_volume_roundtrips() {
    let dir = temp_dir("large-sparse");
    let path = dir.join("large.tsbp");
    let config = VolumeConfig::new(16, 8, 16).expect("512 x 256 x 512");
    let mut volume = VoxelVolume::new(config).expect("volume");
    volume.set_voxel(VolumePos::new(0, 0, 0), 1).unwrap();
    volume.set_voxel(VolumePos::new(511, 255, 511), 5).unwrap();
    let blueprint = Blueprint::new(
        BlueprintMetadata::new("local:large", "Large Sparse"),
        volume,
    );
    let hash = save_tsbp_with_hash(&path, &blueprint).expect("save");

    // Two occupied chunks out of 2,048 slots: the package stays tiny.
    let bytes = fs::metadata(&path).expect("package metadata").len();
    assert!(bytes < 64 * 1024, "sparse package is {bytes} bytes");

    let loaded = load_tsbp(&path).expect("load");
    assert_eq!(loaded.volume.config().chunks(), [16, 8, 16]);
    assert_eq!(loaded.volume.config().voxels(), [512, 256, 512]);
    assert_eq!(loaded.volume.chunks_allocated(), 2);
    assert_eq!(loaded.volume.get_voxel(VolumePos::new(0, 0, 0)), Ok(1));
    assert_eq!(
        loaded.volume.get_voxel(VolumePos::new(511, 255, 511)),
        Ok(5)
    );
    assert_eq!(loaded.metadata.content_hash, hash);
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn hash_is_stable_and_depends_on_voxels() {
    let blueprint = test_blueprint();
    let voxels = encode_voxels(&blueprint.volume).unwrap();
    let first = compute_hash(&blueprint.metadata, &voxels).unwrap();
    let second = compute_hash(&blueprint.metadata, &voxels).unwrap();
    assert_eq!(first, second);

    let mut changed = blueprint.volume.clone();
    changed.set_voxel(VolumePos::new(0, 0, 0), 3).unwrap();
    let changed_voxels = encode_voxels(&changed).unwrap();
    assert_ne!(
        first,
        compute_hash(&blueprint.metadata, &changed_voxels).unwrap()
    );
}

#[test]
fn rejects_non_finite_metadata_on_save() {
    let dir = temp_dir("nan");
    let path = dir.join("nan.tsbp");
    let mut blueprint = test_blueprint();
    blueprint.metadata.props.push(core_blueprint::PropRecord {
        id: "base:bad".to_string(),
        position: [f32::NAN, 0.0, 0.0],
        rotation: 0.0,
        door: None,
    });
    assert!(matches!(
        save_tsbp(&path, &blueprint),
        Err(BlueprintError::Format(_))
    ));
    assert!(!path.exists());
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn rejects_unknown_entries() {
    let dir = temp_dir("entries");
    let unknown = dir.join("unknown.tsbp");
    write_zip(&unknown, &[("evil.txt", b"no")]);
    assert!(matches!(
        load_tsbp(&unknown),
        Err(BlueprintError::UnknownEntry(_))
    ));
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn rejects_bad_version_and_hash() {
    let dir = temp_dir("bad");
    let blueprint = test_blueprint();
    let voxels = encode_voxels(&blueprint.volume).unwrap();

    let mut bad_version = blueprint.metadata.clone();
    bad_version.format_version = 99;
    let version_path = dir.join("version.tsbp");
    let json = serde_json::to_vec(&bad_version).unwrap();
    write_zip(
        &version_path,
        &[("blueprint.json", &json), ("voxels.bin", &voxels)],
    );
    assert!(matches!(
        load_tsbp(&version_path),
        Err(BlueprintError::UnsupportedVersion(99))
    ));

    let mut bad_hash = blueprint.metadata.clone();
    bad_hash.format_version = FORMAT_VERSION;
    bad_hash.bounds_m = blueprint.volume.config().bounds_m();
    bad_hash.solid_voxels = u64::from(blueprint.volume.solid_count());
    bad_hash.content_hash = "blake3:0000".to_string();
    let hash_path = dir.join("hash.tsbp");
    let json = serde_json::to_vec(&bad_hash).unwrap();
    write_zip(
        &hash_path,
        &[("blueprint.json", &json), ("voxels.bin", &voxels)],
    );
    assert!(matches!(
        load_tsbp(&hash_path),
        Err(BlueprintError::HashMismatch { .. })
    ));
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn rejects_missing_entries_and_bad_zip() {
    let dir = temp_dir("missing");
    let missing = dir.join("missing.tsbp");
    let mut metadata = test_blueprint().metadata;
    metadata.content_hash = "blake3:placeholder".to_string();
    let json = serde_json::to_vec(&metadata).unwrap();
    write_zip(&missing, &[("blueprint.json", &json)]);
    assert!(matches!(
        load_tsbp(&missing),
        Err(BlueprintError::MissingEntry("voxels.bin"))
    ));

    let bad = dir.join("bad.tsbp");
    fs::write(&bad, b"not a zip").unwrap();
    assert!(matches!(load_tsbp(&bad), Err(BlueprintError::Zip(_))));
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn rejects_crafted_oversized_volume_header() {
    let dir = temp_dir("oversized-volume");
    let path = dir.join("bomb.tsbp");
    let mut metadata = test_blueprint().metadata;
    metadata.content_hash = "blake3:placeholder".to_string();
    let json = serde_json::to_vec(&metadata).unwrap();

    // Header claims 32³ chunks and zero records: 1.07 billion voxels of
    // declared capacity from a 32-byte stream.
    let mut voxels = Vec::new();
    voxels.extend_from_slice(b"TSBV");
    voxels.extend_from_slice(&1u16.to_le_bytes());
    voxels.extend_from_slice(&32u16.to_le_bytes());
    for _ in 0..3 {
        voxels.extend_from_slice(&32u32.to_le_bytes());
    }
    voxels.extend_from_slice(&0u32.to_le_bytes());
    voxels.extend_from_slice(&0u64.to_le_bytes());
    assert_eq!(voxels.len(), 32);

    write_zip(&path, &[("blueprint.json", &json), ("voxels.bin", &voxels)]);
    match load_tsbp(&path) {
        Err(BlueprintError::TooLarge { what, limit }) => {
            assert_eq!(what, "declared volume");
            assert_eq!(limit, core_blueprint::MAX_VOLUME_VOXELS);
        }
        other => panic!("expected a declared-volume rejection, got {other:?}"),
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn material_cost_roundtrips_and_zero_stays_omitted() {
    let dir = temp_dir("cost");
    let path = dir.join("cost.tsbp");
    let mut blueprint = test_blueprint();
    assert_eq!(blueprint.metadata.stats.material_cost, 0.0);
    assert!(
        serde_json::to_value(BlueprintStats::default())
            .expect("stats serialize")
            .get("material_cost")
            .is_none(),
        "zero cost must stay out of the canonical JSON"
    );

    blueprint.metadata.stats.material_cost = 12.5;
    save_tsbp(&path, &blueprint).expect("save");
    let loaded = load_tsbp(&path).expect("load");
    assert_eq!(loaded.metadata.stats.material_cost, 12.5);
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn rejects_non_finite_or_negative_material_cost() {
    let dir = temp_dir("cost-invalid");
    for cost in [f64::NAN, f64::INFINITY, -1.0] {
        let path = dir.join(format!("cost-{cost}.tsbp"));
        let mut blueprint = test_blueprint();
        blueprint.metadata.stats.material_cost = cost;
        assert!(matches!(
            save_tsbp(&path, &blueprint),
            Err(BlueprintError::Format(_))
        ));
        assert!(!path.exists());
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn golden_checksum_is_stable() {
    let blueprint = test_blueprint();
    let voxels = encode_voxels(&blueprint.volume).unwrap();
    let hash = compute_hash(&blueprint.metadata, &voxels).unwrap();
    assert_eq!(
        hash,
        "blake3:9f5bcd407d25c5b5204315c873faa1321dfb5dd969c9a22d2322f7502f95a070"
    );
}

#[test]
fn default_metadata_omits_structure() {
    let metadata = BlueprintMetadata::new("local:no-structure", "No Structure");
    assert!(metadata.structure.is_none());
    let value = serde_json::to_value(&metadata).expect("metadata json");
    assert!(
        value.get("structure").is_none(),
        "default metadata must stay byte-identical: {value}"
    );
}

#[test]
fn structure_survives_save_and_load() {
    let dir = temp_dir("structure");
    let path = dir.join("structure.tsbp");
    let mut blueprint = test_blueprint();
    let height = blueprint.metadata.bounds_m[1];
    let structure = StructureSpec::new(StructuralSystem::TimberFrame, 2, height, 0.0);
    blueprint.metadata.structure = Some(structure);
    save_tsbp(&path, &blueprint).expect("save");

    let loaded = load_tsbp(&path).expect("load");
    assert_eq!(loaded.metadata.structure, Some(structure));

    let json = serde_json::to_value(&loaded.metadata).expect("json");
    let structure_json = json.get("structure").expect("structure object");
    assert_eq!(
        structure_json
            .get("system")
            .and_then(|value| value.as_str()),
        Some("timber_frame")
    );
    assert!(
        structure_json.get("max_span_m").is_none(),
        "zero span is unspecified and stays out of the canonical JSON"
    );
    assert!(
        structure_json.get("foundation_depth_m").is_none(),
        "zero foundation stays out of the canonical JSON"
    );
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn an_over_limit_structure_is_a_draft_not_a_package_error() {
    let dir = temp_dir("structure-draft");
    let path = dir.join("structure.tsbp");
    let mut blueprint = test_blueprint();
    let height = blueprint.metadata.bounds_m[1];
    let structure = StructureSpec::new(StructuralSystem::TimberFrame, 4, height, 6.0);
    assert!(structure.validate().is_err());
    blueprint.metadata.structure = Some(structure);
    save_tsbp(&path, &blueprint).expect("draft saves");
    let loaded = load_tsbp(&path).expect("draft loads");
    assert_eq!(loaded.metadata.structure, Some(structure));
    assert!(loaded
        .metadata
        .structure
        .expect("structure")
        .validate()
        .is_err());
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn a_structure_height_mismatch_is_rejected_on_save() {
    let dir = temp_dir("structure-height");
    let path = dir.join("structure.tsbp");
    let mut blueprint = test_blueprint();
    let height = blueprint.metadata.bounds_m[1];
    blueprint.metadata.structure = Some(StructureSpec::new(
        StructuralSystem::TimberFrame,
        2,
        height + 1.0,
        0.0,
    ));
    let error = save_tsbp(&path, &blueprint).expect_err("height mismatch");
    assert!(matches!(error, BlueprintError::Format(_)));
    assert!(error.to_string().contains("does not match"));
    assert!(!path.exists());
    fs::remove_dir_all(dir).unwrap();
}

fn blueprint_with_dependencies(mods: &[&str], resource_packs: &[&str]) -> Blueprint {
    let mut blueprint = test_blueprint();
    blueprint.metadata.dependencies = core_blueprint::Dependencies {
        mods: mods.iter().map(|id| (*id).to_string()).collect(),
        resource_packs: resource_packs.iter().map(|id| (*id).to_string()).collect(),
        ..core_blueprint::Dependencies::default()
    };
    blueprint
}

#[test]
fn dependency_loaders_resolve_active_mods_but_default_stays_deny_all() {
    let dir = temp_dir("dependencies");
    let path = dir.join("deps.tsbp");
    save_tsbp(&path, &blueprint_with_dependencies(&["mymod"], &[])).expect("save");

    // Default loader: still deny-all.
    match load_tsbp(&path) {
        Err(BlueprintError::MissingDependency(message)) => {
            assert_eq!(message, "mods: mymod");
        }
        other => panic!("expected MissingDependency, got {other:?}"),
    }

    // Exact and namespace matches accept.
    let exact = load_tsbp_with_dependencies(&path, &["mymod"]).expect("exact match");
    assert_eq!(exact.metadata.dependencies.mods, vec!["mymod".to_string()]);
    load_tsbp_with_dependencies(&path, &["mymod:furniture"]).expect("namespace match");

    // Mismatch rejects with a deterministic message.
    match load_tsbp_with_dependencies(&path, &["othermod"]) {
        Err(BlueprintError::MissingDependency(message)) => {
            assert_eq!(message, "mods: mymod");
        }
        other => panic!("expected MissingDependency, got {other:?}"),
    }

    // The structured loader preserves the issues for a bridge payload.
    let error = load_tsbp_with_dependency_issues(&path, &["othermod"]).expect_err("missing mod");
    assert!(matches!(error.error, BlueprintError::MissingDependency(_)));
    assert_eq!(
        error.issues,
        vec![DependencyIssue {
            id: "mymod".to_string(),
            reason: DependencyReason::MissingMod,
        }]
    );
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn deny_all_load_accepts_base_and_blank_dependencies() {
    let dir = temp_dir("dependencies-base");
    let base_path = dir.join("base.tsbp");
    save_tsbp(&base_path, &blueprint_with_dependencies(&["base"], &[])).expect("save base");

    // `base` is always present, so the deny-all loader must not report it.
    let loaded = load_tsbp(&base_path).expect("base is always available");
    assert_eq!(loaded.metadata.dependencies.mods, vec!["base".to_string()]);
    load_tsbp_with_dependency_issues(&base_path, &[]).expect("base resolves with no active ids");

    // Blank entries are normalized away, not treated as missing content.
    let blank_path = dir.join("blank.tsbp");
    save_tsbp(&blank_path, &blueprint_with_dependencies(&["   "], &[])).expect("save blank");
    load_tsbp(&blank_path).expect("blank entries are not dependencies");
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn deny_all_missing_dependency_reports_non_empty_issues() {
    let dir = temp_dir("dependencies-issues");
    let path = dir.join("missing.tsbp");
    save_tsbp(&path, &blueprint_with_dependencies(&["mymod"], &[])).expect("save");

    let error = load_tsbp_with_dependency_issues(&path, &[]).expect_err("missing mod");
    assert!(matches!(error.error, BlueprintError::MissingDependency(_)));
    assert_eq!(
        error.issues,
        vec![DependencyIssue {
            id: "mymod".to_string(),
            reason: DependencyReason::MissingMod,
        }],
        "a reported dependency failure must carry its issues"
    );
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn resource_packs_fail_closed_with_active_ids() {
    let dir = temp_dir("resource-packs");
    let path = dir.join("pack.tsbp");
    save_tsbp(
        &path,
        &blueprint_with_dependencies(&["mymod"], &["terrain_pack"]),
    )
    .expect("save");

    match load_tsbp_with_dependencies(&path, &["mymod", "terrain_pack"]) {
        Err(BlueprintError::MissingDependency(message)) => {
            assert_eq!(message, "resource packs: terrain_pack");
        }
        other => panic!("expected MissingDependency, got {other:?}"),
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn dependency_provider_resolves_declared_mod_and_pack_kinds() {
    let dir = temp_dir("dependency-provider-kinds");
    let mod_path = dir.join("provider-mod.tsbp");
    let pack_path = dir.join("provider-pack.tsbp");
    save_tsbp(&mod_path, &blueprint_with_dependencies(&["mymod"], &[])).expect("save mod");
    save_tsbp(
        &pack_path,
        &blueprint_with_dependencies(&[], &["terrain_pack"]),
    )
    .expect("save pack");

    let mods = |_: &str, kind: DependencyKind| kind == DependencyKind::Mod;
    load_tsbp_with_dependency_provider(&mod_path, &["mymod"], Some(&mods))
        .expect("declared mod resolves when the provider reports Mod");

    let packs = |_: &str, kind: DependencyKind| kind == DependencyKind::ResourcePack;
    load_tsbp_with_dependency_provider(&pack_path, &["terrain_pack"], Some(&packs))
        .expect("declared resource pack resolves when the provider reports ResourcePack");
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn dependency_provider_rejects_a_mismatched_kind() {
    let dir = temp_dir("dependency-provider-mismatch");
    let mod_path = dir.join("provider-mod.tsbp");
    let pack_path = dir.join("provider-pack.tsbp");
    save_tsbp(&mod_path, &blueprint_with_dependencies(&["mymod"], &[])).expect("save mod");
    save_tsbp(
        &pack_path,
        &blueprint_with_dependencies(&[], &["terrain_pack"]),
    )
    .expect("save pack");

    let packs = |_: &str, kind: DependencyKind| kind == DependencyKind::ResourcePack;
    match load_tsbp_with_dependency_provider(&mod_path, &["mymod"], Some(&packs)) {
        Err(BlueprintError::MissingDependency(message)) => assert_eq!(message, "mods: mymod"),
        other => panic!("expected MissingDependency, got {other:?}"),
    }

    let mods = |_: &str, kind: DependencyKind| kind == DependencyKind::Mod;
    match load_tsbp_with_dependency_provider(&pack_path, &["terrain_pack"], Some(&mods)) {
        Err(BlueprintError::MissingDependency(message)) => {
            assert_eq!(message, "resource packs: terrain_pack");
        }
        other => panic!("expected MissingDependency, got {other:?}"),
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn dependency_provider_none_keeps_the_existing_loader() {
    let dir = temp_dir("dependency-provider-none");
    let mod_path = dir.join("provider-mod.tsbp");
    let pack_path = dir.join("provider-pack.tsbp");
    save_tsbp(&mod_path, &blueprint_with_dependencies(&["mymod"], &[])).expect("save mod");
    save_tsbp(
        &pack_path,
        &blueprint_with_dependencies(&[], &["terrain_pack"]),
    )
    .expect("save pack");

    let existing = load_tsbp_with_dependencies(&mod_path, &["mymod:furniture"]).expect("match");
    let providerless =
        load_tsbp_with_dependency_provider(&mod_path, &["mymod:furniture"], None).expect("match");
    assert_eq!(providerless, existing, "None must match the old loader");

    match load_tsbp_with_dependency_provider(&pack_path, &["terrain_pack"], None) {
        Err(BlueprintError::MissingDependency(message)) => {
            assert_eq!(message, "resource packs: terrain_pack");
        }
        other => panic!("expected MissingDependency, got {other:?}"),
    }
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn dependency_provider_issues_accept_a_matching_kind() {
    let dir = temp_dir("dependency-provider-issues-match");
    let mod_path = dir.join("provider-issues-mod.tsbp");
    let pack_path = dir.join("provider-issues-pack.tsbp");
    save_tsbp(&mod_path, &blueprint_with_dependencies(&["mymod"], &[])).expect("save mod");
    save_tsbp(
        &pack_path,
        &blueprint_with_dependencies(&[], &["terrain_pack"]),
    )
    .expect("save pack");

    let mods = |_: &str, kind: DependencyKind| kind == DependencyKind::Mod;
    let loaded = load_tsbp_with_dependency_provider_issues(&mod_path, &["mymod"], Some(&mods))
        .expect("declared mod resolves when the provider reports Mod");
    assert_eq!(loaded.metadata.dependencies.mods, vec!["mymod".to_string()]);
    assert_eq!(
        loaded,
        load_tsbp_with_dependency_provider(&mod_path, &["mymod"], Some(&mods))
            .expect("the plain loader accepts the same package")
    );

    let packs = |_: &str, kind: DependencyKind| kind == DependencyKind::ResourcePack;
    load_tsbp_with_dependency_provider_issues(&pack_path, &["terrain_pack"], Some(&packs))
        .expect("declared resource pack resolves when the provider reports ResourcePack");
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn dependency_provider_issues_reject_a_wrong_kind() {
    let dir = temp_dir("dependency-provider-issues-mismatch");
    let mod_path = dir.join("provider-issues-mod.tsbp");
    let pack_path = dir.join("provider-issues-pack.tsbp");
    save_tsbp(&mod_path, &blueprint_with_dependencies(&["mymod"], &[])).expect("save mod");
    save_tsbp(
        &pack_path,
        &blueprint_with_dependencies(&[], &["terrain_pack"]),
    )
    .expect("save pack");

    let packs = |_: &str, kind: DependencyKind| kind == DependencyKind::ResourcePack;
    let error = load_tsbp_with_dependency_provider_issues(&mod_path, &["mymod"], Some(&packs))
        .expect_err("a declared mod cannot resolve as a resource pack");
    assert!(matches!(
        error.error,
        BlueprintError::MissingDependency(ref message) if message == "mods: mymod"
    ));
    assert_eq!(
        error.issues,
        vec![DependencyIssue {
            id: "mymod".to_string(),
            reason: DependencyReason::MissingMod,
        }],
        "a kind mismatch keeps the declaration's reason"
    );

    let mods = |_: &str, kind: DependencyKind| kind == DependencyKind::Mod;
    let error =
        load_tsbp_with_dependency_provider_issues(&pack_path, &["terrain_pack"], Some(&mods))
            .expect_err("a declared resource pack cannot resolve as a mod");
    assert!(matches!(
        error.error,
        BlueprintError::MissingDependency(ref message) if message == "resource packs: terrain_pack"
    ));
    assert_eq!(
        error.issues,
        vec![DependencyIssue {
            id: "terrain_pack".to_string(),
            reason: DependencyReason::MissingResourcePack,
        }],
        "a kind mismatch keeps the declaration's reason"
    );
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn dependency_provider_issues_report_a_missing_provider_dependency() {
    let dir = temp_dir("dependency-provider-issues-missing");
    let path = dir.join("provider-issues-missing.tsbp");
    save_tsbp(
        &path,
        &blueprint_with_dependencies(&["mymod"], &["terrain_pack"]),
    )
    .expect("save");

    // The provider never adds ids, so an id absent from `active_ids` still fails.
    let accepts_everything = |_: &str, _: DependencyKind| true;
    let error =
        load_tsbp_with_dependency_provider_issues(&path, &["othermod"], Some(&accepts_everything))
            .expect_err("no active id satisfies either declaration");
    assert_eq!(
        error.issues,
        vec![
            DependencyIssue {
                id: "mymod".to_string(),
                reason: DependencyReason::MissingMod,
            },
            DependencyIssue {
                id: "terrain_pack".to_string(),
                reason: DependencyReason::MissingResourcePack,
            },
        ],
        "issues are sorted and keep each declaration's reason"
    );
    match error.error {
        BlueprintError::MissingDependency(message) => {
            assert_eq!(message, "mods: mymod; resource packs: terrain_pack");
        }
        other => panic!("expected MissingDependency, got {other:?}"),
    }

    // An id that is absent fails, and the empty active list still fails closed.
    let missing_provider = |id: &str, _: DependencyKind| id == "mymod";
    let error = load_tsbp_with_dependency_provider_issues(&path, &[], Some(&missing_provider))
        .expect_err("an empty active list cannot satisfy a declaration");
    assert_eq!(error.issues.len(), 2, "{:?}", error.issues);
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn dependency_provider_issues_none_matches_the_plain_loader() {
    let dir = temp_dir("dependency-provider-issues-none");
    let mod_path = dir.join("provider-issues-mod.tsbp");
    let pack_path = dir.join("provider-issues-pack.tsbp");
    let unknown = dir.join("provider-issues-unknown.tsbp");
    save_tsbp(&mod_path, &blueprint_with_dependencies(&["mymod"], &[])).expect("save mod");
    save_tsbp(
        &pack_path,
        &blueprint_with_dependencies(&[], &["terrain_pack"]),
    )
    .expect("save pack");
    write_zip(&unknown, &[("evil.txt", b"no")]);

    // A satisfied package returns the same blueprint as the other loaders.
    let structured = load_tsbp_with_dependency_provider_issues(&mod_path, &["mymod"], None)
        .expect("namespace match");
    assert_eq!(
        structured,
        load_tsbp_with_dependencies(&mod_path, &["mymod"]).expect("plain loader")
    );
    assert_eq!(
        structured,
        load_tsbp_with_dependency_issues(&mod_path, &["mymod"]).expect("structured loader")
    );

    // Without a provider, resource packs still fail closed with the same issue.
    let error = load_tsbp_with_dependency_provider_issues(&pack_path, &["terrain_pack"], None)
        .expect_err("resource packs fail closed without a provider");
    let existing = load_tsbp_with_dependency_issues(&pack_path, &["terrain_pack"])
        .expect_err("the existing structured loader agrees");
    assert_eq!(error.issues, existing.issues);
    match (error.error, existing.error) {
        (
            BlueprintError::MissingDependency(provider_message),
            BlueprintError::MissingDependency(existing_message),
        ) => assert_eq!(provider_message, existing_message),
        other => panic!("expected MissingDependency on both sides, got {other:?}"),
    }

    // A non-dependency failure keeps the empty issue list on both paths.
    let error = load_tsbp_with_dependency_provider_issues(&unknown, &["mymod"], None)
        .expect_err("unknown entry");
    assert!(matches!(error.error, BlueprintError::UnknownEntry(_)));
    assert!(error.issues.is_empty(), "{:?}", error.issues);
    fs::remove_dir_all(dir).unwrap();
}
