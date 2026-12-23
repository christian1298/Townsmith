//! Seeded property-style roundtrip tests for the v1 `.tsbp` package.
//!
//! A tiny xorshift generator (no dependency) builds structurally valid
//! blueprints across the package surface: edge and odd chunk grids, sparse and
//! dense volumes, the real demo material palette, props with rotations and
//! door state, room metadata, optional structure declarations, and canonical
//! package metadata.
//!
//! Every case asserts:
//!
//! - save -> load preserves the volume and every metadata field,
//! - saving the loaded package again is byte-identical,
//! - the same seed regenerates exactly the same case,
//! - truncated or corrupted payloads are rejected with an error, never a panic.
//!
//! The default run is bounded to a few seconds. The longer campaign is
//! `#[ignore]`d and can be sized from the environment:
//!
//! ```text
//! cargo test -p core_blueprint --test property_roundtrip -- --ignored
//! TOWNSMITH_PROP_CASES=5000 TOWNSMITH_PROP_SEED=42 \
//!   cargo test -p core_blueprint --test property_roundtrip -- --ignored
//! ```

use std::collections::BTreeMap;
use std::fs;
use std::io::{Cursor, Read, Write};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};

use core_blueprint::{
    load_tsbp, save_tsbp_with_hash, Blueprint, BlueprintMetadata, BlueprintStats, DoorProp,
    PackageMetadata, PropRecord, RoomRecord, StructuralSystem, StructureSpec,
};
use core_voxel::demo::{PARTITION, ROOF, STONE, WOOD};
use core_voxel::volume::{VolumeConfig, VolumePos, VoxelVolume};
use core_voxel::MaterialId;

/// Fixed default seed; every failure message repeats it so a case is
/// reproducible with `TOWNSMITH_PROP_SEED`.
const SEED: u64 = 0x5eed_1020_2026;

/// Structurally valid cases in the default run.
const CASES: usize = 240;

/// The real voxel palette used by the demo content.
const PALETTE: [MaterialId; 4] = [WOOD, STONE, ROOF, PARTITION];

/// Tiny deterministic xorshift64* generator, local to the test.
struct Rng(u64);

impl Rng {
    fn new(seed: u64) -> Self {
        // xorshift has a fixed point at zero.
        Self(if seed == 0 {
            0x9e37_79b9_7f4a_7c15
        } else {
            seed
        })
    }

    fn next_u64(&mut self) -> u64 {
        let mut state = self.0;
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        self.0 = state;
        state.wrapping_mul(0x2545_f491_4f6c_dd1d)
    }

    /// Uniform-ish value in `0..upper`; `upper` must be non-zero.
    fn below(&mut self, upper: usize) -> usize {
        assert!(upper > 0, "below(0) has no value");
        (self.next_u64() % upper as u64) as usize
    }

    /// Inclusive range.
    fn range(&mut self, low: u32, high: u32) -> u32 {
        assert!(low <= high);
        low + (self.next_u64() % u64::from(high - low + 1)) as u32
    }

    fn chance(&mut self, percent: u32) -> bool {
        self.range(0, 99) < percent
    }

    fn material(&mut self) -> MaterialId {
        PALETTE[self.below(PALETTE.len())]
    }

    fn pick<'a, T>(&mut self, values: &'a [T]) -> &'a T {
        &values[self.below(values.len())]
    }
}

/// Self-cleaning unique directory under the OS temp directory.
struct TempDir {
    path: PathBuf,
}

impl TempDir {
    fn new(label: &str) -> Self {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        let unique = NEXT.fetch_add(1, Ordering::Relaxed);
        let stamp = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_or(0, |duration| duration.as_nanos());
        let path = std::env::temp_dir().join(format!(
            "townsmith-blueprint-property-{}-{stamp}-{unique}-{label}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).expect("create temp directory");
        Self { path }
    }

    fn join(&self, name: &str) -> PathBuf {
        self.path.join(name)
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.path);
    }
}

/// One generated blueprint case.
struct Case {
    volume: VoxelVolume,
    /// Metadata after [`Blueprint::new`] synchronized the derived fields.
    metadata: BlueprintMetadata,
}

/// Build one structurally valid case from the generator.
fn generate_case(rng: &mut Rng, index: usize) -> Case {
    // Edge sizes first: 1x1x1, odd axes, a couple of ordinary grids, and the
    // max-ish sparse 512 x 32 x 512 grid (16 x 1 x 16 chunks).
    let chunks = match index % 20 {
        0 | 1 => [1, 1, 1],
        2 => [1, 1, 3],
        3 => [3, 1, 1],
        4 => [2, 1, 2],
        5 => [3, 2, 3],
        6 => [16, 1, 16],
        7 => [8, 1, 8],
        8 => [2, 3, 2],
        9 => [4, 2, 4],
        _ => [rng.range(1, 4), rng.range(1, 3), rng.range(1, 4)],
    };
    let config = VolumeConfig::new(chunks[0], chunks[1], chunks[2]).expect("valid case grid");
    let mut volume = VoxelVolume::new(config).expect("case volume");

    // Density modes: empty, one voxel, a whole dense chunk, and mixed random
    // writes plus a small box. Large declared grids stay sparse so the run
    // stays bounded.
    match index % 6 {
        0 => {}
        1 => {
            volume
                .set_voxel(VolumePos::new(0, 0, 0), rng.material())
                .expect("corner voxel");
        }
        2 => {
            let chunk = [
                rng.below(chunks[0] as usize) as u32,
                rng.below(chunks[1] as usize) as u32,
                rng.below(chunks[2] as usize) as u32,
            ];
            let origin = VolumePos::new(chunk[0] * 32, chunk[1] * 32, chunk[2] * 32);
            volume
                .fill_box(
                    origin,
                    VolumePos::new(origin.x + 32, origin.y + 32, origin.z + 32),
                    rng.material(),
                )
                .expect("dense chunk");
        }
        _ => {
            // Keep the written region small even on the max-ish grid: at most
            // 2 x 2 x 2 chunks, and usually a single chunk, so every encode
            // stays bounded.
            let mut region_chunks = [1usize; 3];
            for (axis, chunk_count) in chunks.iter().enumerate() {
                if rng.chance(30) {
                    region_chunks[axis] = rng.below((*chunk_count).min(2) as usize) + 1;
                }
            }
            let region_origin = [
                rng.below(chunks[0] as usize - region_chunks[0] + 1) * 32,
                rng.below(chunks[1] as usize - region_chunks[1] + 1) * 32,
                rng.below(chunks[2] as usize - region_chunks[2] + 1) * 32,
            ];
            let region_dims = [
                region_chunks[0] * 32,
                region_chunks[1] * 32,
                region_chunks[2] * 32,
            ];
            let voxels = region_dims[0] * region_dims[1] * region_dims[2];
            let write_cap = if voxels > 100_000 { 24 } else { 64 };
            for _ in 0..rng.below(write_cap) + 1 {
                let pos = VolumePos::new(
                    (region_origin[0] + rng.below(region_dims[0])) as u32,
                    (region_origin[1] + rng.below(region_dims[1])) as u32,
                    (region_origin[2] + rng.below(region_dims[2])) as u32,
                );
                volume.set_voxel(pos, rng.material()).expect("random voxel");
            }
            if rng.chance(60) {
                let len = [rng.below(7) + 1, rng.below(5) + 1, rng.below(7) + 1];
                let start = [
                    region_origin[0] + rng.below(region_dims[0] - len[0] + 1),
                    region_origin[1] + rng.below(region_dims[1] - len[1] + 1),
                    region_origin[2] + rng.below(region_dims[2] - len[2] + 1),
                ];
                volume
                    .fill_box(
                        VolumePos::new(start[0] as u32, start[1] as u32, start[2] as u32),
                        VolumePos::new(
                            (start[0] + len[0]) as u32,
                            (start[1] + len[1]) as u32,
                            (start[2] + len[2]) as u32,
                        ),
                        rng.material(),
                    )
                    .expect("fixture box");
            }
        }
    }

    let bounds = volume.config().bounds_m();
    let mut metadata = BlueprintMetadata::new(
        format!("local:property-{index:04}"),
        format!("Property Case {index:04}"),
    );
    metadata.author = (*rng.pick(&["player", "ada", "builder"])).to_string();

    for tag in 0..rng.below(4) {
        metadata.tags.push(format!("tag{tag}-{}", rng.below(10)));
    }

    let mut materials = BTreeMap::new();
    for key in ["base:oak_plank", "base:stone", "base:brick"] {
        if rng.chance(60) {
            materials.insert(key.to_string(), (rng.below(500) + 1) as u64);
        }
    }
    metadata.materials = materials;

    // Rooms: 0..=4, always some when the index asks for them so the campaign
    // covers the full range deterministically.
    for room in 0..(index % 5) {
        metadata.rooms.push(RoomRecord {
            id: format!("room-{room}"),
            room_type: (*rng.pick(&["bedroom", "kitchen", "hall", "bath"])).to_string(),
            floor: rng.below(4) as u32,
            area_m2: (rng.below(400) as f32 + 1.0) / 4.0,
            volume_m3: (rng.below(1600) as f32 + 1.0) / 4.0,
            beds: rng.below(4) as u32,
            doors: rng.below(3) as u32,
            windows: rng.below(4) as u32,
        });
    }

    // Props: quarter-turn and arbitrary finite rotations, plus door state.
    for _ in 0..(index % 7) {
        let door = if rng.chance(30) {
            Some(DoorProp {
                axis: (*rng.pick(&["x", "z"])).to_string(),
                hinge: (*rng.pick(&["left", "right"])).to_string(),
                open: rng.chance(50),
            })
        } else {
            None
        };
        let id = if door.is_some() {
            "base:door".to_string()
        } else {
            (*rng.pick(&["base:bed_single", "base:table", "base:chair"])).to_string()
        };
        metadata.props.push(PropRecord {
            id,
            position: [
                rng.below(200) as f32 / 10.0,
                rng.below(100) as f32 / 10.0,
                rng.below(200) as f32 / 10.0,
            ],
            rotation: *rng.pick(&[0.0, 90.0, 180.0, 270.0, 45.0, -12.5, 33.25]),
            door,
        });
    }

    metadata.stats = BlueprintStats {
        resident_capacity: rng.below(8) as u32,
        job_slots: rng.below(5) as u32,
        class: (*rng.pick(&["lower_middle", "middle", "upper_middle"])).to_string(),
        material_cost: if rng.chance(40) {
            0.0
        } else {
            rng.below(10_000) as f64 / 8.0
        },
    };

    // Optional structure: the declared height must match the volume height.
    if index.is_multiple_of(3) || rng.chance(20) {
        let system = StructuralSystem::ALL[rng.below(StructuralSystem::ALL.len())];
        let stories = (rng.below(3) + 1) as u16;
        let span = if rng.chance(50) {
            0.0
        } else {
            rng.below(8) as f32
        };
        metadata.structure = Some(
            StructureSpec::new(system, stories, bounds[1], span)
                .with_foundation_depth(rng.below(3) as f32),
        );
    }

    // Dependencies stay satisfiable by the deny-all loader: `base` is always
    // present and blank entries are normalized away.
    match index % 5 {
        0 => metadata.dependencies.mods = vec!["base".to_string()],
        1 => metadata.dependencies.mods = vec!["".to_string(), "   ".to_string()],
        2 => metadata.dependencies.game = ">=0.2.0".to_string(),
        _ => {}
    }

    // Canonical optional metadata (trimmed, lowercase, unique tags).
    if index.is_multiple_of(4) || rng.chance(20) {
        let mut tags = Vec::new();
        for _ in 0..rng.below(4) {
            let tag = format!("tag{}", rng.below(5));
            if !tags.contains(&tag) {
                tags.push(tag);
            }
        }
        metadata.metadata = Some(
            PackageMetadata::default()
                .with_name(*rng.pick(&["Timber Hall", "Stone Keep"]))
                .with_author("Ada")
                .with_tags(tags),
        );
    }

    let blueprint = Blueprint::new(metadata, volume);
    Case {
        volume: blueprint.volume,
        metadata: blueprint.metadata,
    }
}

/// One valid package plus its two payload entries.
struct Saved {
    bytes: Vec<u8>,
    json: Vec<u8>,
    voxels: Vec<u8>,
}

fn zip_entry(bytes: &[u8], name: &str) -> Vec<u8> {
    let mut archive = zip::ZipArchive::new(Cursor::new(bytes)).expect("package zip");
    let mut entry = archive.by_name(name).expect("package entry");
    let mut data = Vec::new();
    entry.read_to_end(&mut data).expect("read package entry");
    data
}

fn zip_bytes(entries: &[(&str, &[u8])]) -> Vec<u8> {
    let mut zip = zip::ZipWriter::new(Cursor::new(Vec::new()));
    let options = zip::write::SimpleFileOptions::default()
        .compression_method(zip::CompressionMethod::Stored)
        .unix_permissions(0o644);
    for (name, data) in entries {
        zip.start_file(*name, options).expect("start entry");
        zip.write_all(data).expect("write entry");
    }
    zip.finish().expect("finish zip").into_inner()
}

fn edited_json(json: &[u8], edit: impl FnOnce(&mut serde_json::Value)) -> Vec<u8> {
    let mut value: serde_json::Value = serde_json::from_slice(json).expect("case json");
    edit(&mut value);
    serde_json::to_vec(&value).expect("encode edited json")
}

/// Save, load, and re-save one case; assert the roundtrip and byte identity.
fn check_roundtrip(context: &str, case: &Case, dir: &TempDir, index: usize) -> Saved {
    let first = dir.join(&format!("case-{index}-a.tsbp"));
    let second = dir.join(&format!("case-{index}-b.tsbp"));
    let blueprint = Blueprint::new(case.metadata.clone(), case.volume.clone());
    let hash = save_tsbp_with_hash(&first, &blueprint)
        .unwrap_or_else(|error| panic!("{context}: save failed: {error}"));

    let loaded =
        load_tsbp(&first).unwrap_or_else(|error| panic!("{context}: load failed: {error}"));
    assert_eq!(loaded.volume, case.volume, "{context}: volume changed");
    let mut expected = case.metadata.clone();
    expected.content_hash = hash.clone();
    assert_eq!(loaded.metadata, expected, "{context}: metadata changed");
    assert!(
        loaded.metadata.content_hash.starts_with("blake3:"),
        "{context}: content hash is not canonical"
    );

    let rehash = save_tsbp_with_hash(&second, &loaded)
        .unwrap_or_else(|error| panic!("{context}: re-save failed: {error}"));
    assert_eq!(rehash, hash, "{context}: content hash changed on re-save");
    let first_bytes = fs::read(&first).expect("read first package");
    let second_bytes = fs::read(&second).expect("read second package");
    assert_eq!(
        first_bytes, second_bytes,
        "{context}: package bytes are not identical after a reload"
    );

    Saved {
        json: zip_entry(&first_bytes, "blueprint.json"),
        voxels: zip_entry(&first_bytes, "voxels.bin"),
        bytes: first_bytes,
    }
}

/// Load one malformed package and require an error, never a panic.
fn expect_rejected(context: &str, label: &str, bytes: &[u8], dir: &TempDir, index: usize) {
    let path = dir.join(&format!("case-{index}-corrupt.tsbp"));
    fs::write(&path, bytes).expect("write corrupt package");
    let outcome = catch_unwind(AssertUnwindSafe(|| load_tsbp(&path)));
    match outcome {
        Ok(Ok(_)) => panic!("{context}: corruption {label:?} loaded successfully"),
        Ok(Err(_)) => {}
        Err(_) => panic!("{context}: corruption {label:?} panicked"),
    }
}

/// Truncations and payload corruptions of one valid package.
fn check_corruption(context: &str, saved: &Saved, dir: &TempDir, index: usize, full_battery: bool) {
    let length = saved.bytes.len();
    let mut offsets = vec![0, 1, 4, length / 2, length - 1];
    offsets.sort_unstable();
    offsets.dedup();
    for offset in offsets {
        expect_rejected(
            context,
            &format!("truncated package at {offset}"),
            &saved.bytes[..offset],
            dir,
            index,
        );
    }

    let half_json = &saved.json[..saved.json.len() / 2];
    let half_voxels = &saved.voxels[..saved.voxels.len() / 2];
    let mut flipped = saved.voxels.clone();
    if let Some(last) = flipped.last_mut() {
        *last ^= 0xff;
    }

    let mut cases: Vec<(String, Vec<u8>)> = vec![
        (
            "truncated manifest".to_string(),
            zip_bytes(&[("blueprint.json", half_json), ("voxels.bin", &saved.voxels)]),
        ),
        (
            "truncated voxel stream".to_string(),
            zip_bytes(&[("blueprint.json", &saved.json), ("voxels.bin", half_voxels)]),
        ),
        (
            "flipped last voxel byte".to_string(),
            zip_bytes(&[("blueprint.json", &saved.json), ("voxels.bin", &flipped)]),
        ),
        (
            "forged content hash".to_string(),
            zip_bytes(&[
                (
                    "blueprint.json",
                    &edited_json(&saved.json, |value| {
                        value["content_hash"] =
                            serde_json::Value::String(format!("blake3:{}", "0".repeat(64)));
                    }),
                ),
                ("voxels.bin", &saved.voxels),
            ]),
        ),
    ];

    if full_battery {
        let mut trailing = saved.voxels.clone();
        trailing.push(0);
        let mut bad_chunk_size = saved.voxels.clone();
        if bad_chunk_size.len() >= 8 {
            bad_chunk_size[6..8].copy_from_slice(&16u16.to_le_bytes());
        }
        cases.push((
            "voxel stream with trailing byte".to_string(),
            zip_bytes(&[("blueprint.json", &saved.json), ("voxels.bin", &trailing)]),
        ));
        cases.push((
            "voxel stream with a bad chunk size".to_string(),
            zip_bytes(&[
                ("blueprint.json", &saved.json),
                ("voxels.bin", &bad_chunk_size),
            ]),
        ));
        cases.push((
            "unknown zip entry".to_string(),
            zip_bytes(&[
                ("blueprint.json", &saved.json),
                ("voxels.bin", &saved.voxels),
                ("evil.txt", b"no"),
            ]),
        ));
        cases.push((
            "metadata solid count off by one".to_string(),
            zip_bytes(&[
                (
                    "blueprint.json",
                    &edited_json(&saved.json, |value| {
                        let solid = value["solid_voxels"].as_u64().expect("solid count");
                        value["solid_voxels"] = serde_json::Value::from(solid + 1);
                    }),
                ),
                ("voxels.bin", &saved.voxels),
            ]),
        ));
    }

    for (label, bytes) in cases {
        expect_rejected(context, &label, &bytes, dir, index);
    }
}

fn run_campaign(seed: u64, cases: usize, corrupt_every: usize) {
    // Failures repeat the seed, so a run is reproducible from the message.
    let dir = TempDir::new("campaign");
    let mut rng = Rng::new(seed);
    let mut generated = Vec::with_capacity(cases);
    for index in 0..cases {
        let context = format!("seed {seed:#018x} case {index}");
        let case = generate_case(&mut rng, index);
        let saved = check_roundtrip(&context, &case, &dir, index);
        let full_battery = corrupt_every > 0 && index % corrupt_every == 0;
        check_corruption(&context, &saved, &dir, index, full_battery);
        generated.push(case);
    }

    // Same seed -> same cases.
    let mut again = Rng::new(seed);
    for (index, expected) in generated.iter().enumerate() {
        let case = generate_case(&mut again, index);
        assert_eq!(
            case.volume, expected.volume,
            "seed {seed:#018x} case {index}: regenerated volume differs"
        );
        assert_eq!(
            case.metadata, expected.metadata,
            "seed {seed:#018x} case {index}: regenerated metadata differs"
        );
    }
}

#[test]
fn seeded_packages_roundtrip_and_reject_corruption() {
    println!("property seed = {SEED:#018x}, cases = {CASES}");
    run_campaign(SEED, CASES, 5);
}

#[test]
#[ignore = "longer seeded campaign; run with --ignored (TOWNSMITH_PROP_CASES, TOWNSMITH_PROP_SEED)"]
fn longer_seeded_campaign() {
    let seed = std::env::var("TOWNSMITH_PROP_SEED")
        .ok()
        .and_then(|value| value.parse().ok())
        .unwrap_or(SEED ^ 0x9e37_79b9_7f4a_7c15);
    let cases = std::env::var("TOWNSMITH_PROP_CASES")
        .ok()
        .and_then(|value| value.parse().ok())
        .unwrap_or(2_000);
    println!("property seed = {seed:#018x}, cases = {cases}");
    run_campaign(seed, cases, 17);
}
