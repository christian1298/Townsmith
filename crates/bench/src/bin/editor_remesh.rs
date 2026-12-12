//! Deterministic editor remesh benchmark.
//!
//! Compares a full 160 × 96 × 160 volume mesh against a chunk-local remesh
//! after one edited chunk. The fixture is the demo two-story house plus a
//! fixed stone block inside chunk `(2, 1, 2)`. Run with `--release` for the
//! reported numbers.
//!
//! `--atlas` additionally measures the per-vertex texture-array layer work
//! that `godot/editor.gd` does after the Rust mesh arrives, and `--atlas-uv2`
//! includes the extra `UV2` attribute buffer. The loop mirrors
//! `_apply_voxel_layers`: one palette colour per vertex, a persistent
//! colour-keyed layer cache, and a nearest-tile search only on a cache miss.
//!
//! Usage: `editor_remesh [--runs N] [--smoke] [--self-test] [--atlas] [--atlas-uv2]`.

use std::collections::HashMap;
use std::hint::black_box;
use std::time::Instant;

use core_voxel::coords::CHUNK_SIZE;
use core_voxel::demo;
use core_voxel::volume::{ChunkPos, VolumePos, VoxelVolume};
use core_voxel::{MaterialId, MeshBuffers};

const DEFAULT_RUNS: usize = 3;
const SMOKE_RUNS: usize = 1;
const WARMUP_RUNS: usize = 1;
const EDITED_CHUNK: ChunkPos = ChunkPos::new(2, 1, 2);

/// Repetitions used to expose the tiny per-chunk assignment cost above the
/// timer noise floor. The reported per-call value is the elapsed time divided
/// by this count.
const ASSIGN_REPS: usize = 256;

/// The `off` editor palette in `godot/color_mode.gd`, indexed by array layer.
/// Material ids 1..=5 map to layers 0..=4, matching `voxel_materials.gd`.
const ATLAS_LAYERS: [[f32; 3]; 5] = [
    [0.72, 0.62, 0.48],
    [0.52, 0.50, 0.46],
    [0.35, 0.30, 0.27],
    [0.35, 0.62, 0.82],
    [0.30, 0.18, 0.10],
];

/// Vertex colour for materials outside the editor palette, as written by
/// `voxel_material_color` in `crates/godot_ext`.
const ATLAS_FALLBACK: [f32; 3] = [0.75, 0.70, 0.60];

const FNV_OFFSET_BASIS: u64 = 0xcbf2_9ce4_8422_2325;
const FNV_PRIME: u64 = 0x0000_0100_0000_01b3;

fn median(samples: &mut [f64]) -> f64 {
    if samples.is_empty() {
        return 0.0;
    }
    samples.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    let mid = samples.len() / 2;
    if samples.len().is_multiple_of(2) {
        (samples[mid - 1] + samples[mid]) / 2.0
    } else {
        samples[mid]
    }
}

fn fixture() -> VoxelVolume {
    let mut volume = demo::two_story_house().expect("deterministic house fits the default volume");
    let origin = EDITED_CHUNK.origin_voxels();
    let min = VolumePos::new(origin[0] + 2, origin[1] + 2, origin[2] + 2);
    let max = VolumePos::new(origin[0] + 10, origin[1] + 10, origin[2] + 10);
    volume
        .fill_box(min, max, 2)
        .expect("edited block stays inside the volume");
    volume
}

/// Display colour the mesh bridge assigns to an editor-palette material.
fn atlas_color(material: MaterialId) -> [f32; 3] {
    match material {
        1 => ATLAS_LAYERS[0],
        2 => ATLAS_LAYERS[1],
        3 => ATLAS_LAYERS[2],
        4 => ATLAS_LAYERS[3],
        5 => ATLAS_LAYERS[4],
        _ => ATLAS_FALLBACK,
    }
}

/// 8-bit RGBA cache key, the equivalent of `Color.to_rgba32()` in
/// `_layer_for_color`.
fn rgba_key(color: [f32; 3]) -> u32 {
    fn channel(value: f32) -> u32 {
        (value.clamp(0.0, 1.0) * 255.0).round() as u32
    }
    channel(color[0]) | (channel(color[1]) << 8) | (channel(color[2]) << 16) | (255 << 24)
}

/// Nearest array layer for a mesh vertex colour, cached by packed RGBA exactly
/// like `_layer_for_color`. The second return value marks a cache miss.
fn layer_for_color(color: [f32; 3], cache: &mut HashMap<u32, u8>) -> (u8, bool) {
    let key = rgba_key(color);
    if let Some(&layer) = cache.get(&key) {
        return (layer, false);
    }
    let mut best = 0u8;
    let mut best_distance = f32::INFINITY;
    for (layer, base) in ATLAS_LAYERS.iter().enumerate() {
        let dr = color[0] - base[0];
        let dg = color[1] - base[1];
        let db = color[2] - base[2];
        let distance = dr * dr + dg * dg + db * db;
        if distance < best_distance {
            best_distance = distance;
            best = layer as u8;
        }
    }
    cache.insert(key, best);
    (best, true)
}

/// Result of one `_apply_voxel_layers` equivalent pass.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct AtlasAssignment {
    /// Deterministic FNV-1a fold over every layer index.
    checksum: u64,
    /// Palette colours that needed the nearest-tile search (first call only).
    misses: usize,
    /// Vertices that received a layer.
    vertices: usize,
    /// Length of the emitted `UV2` buffer, zero when the attribute is disabled.
    uv2_len: usize,
}

/// Rebuild the per-vertex layer selector for one surface, mirroring
/// `_apply_voxel_layers` in `godot/editor.gd` without the engine mesh copy.
fn assign_uv2(
    mesh: &MeshBuffers,
    cache: &mut HashMap<u32, u8>,
    write_uv2: bool,
) -> AtlasAssignment {
    let mut uv2 = Vec::with_capacity(if write_uv2 { mesh.vertices.len() } else { 0 });
    let mut checksum = FNV_OFFSET_BASIS;
    let mut misses = 0usize;
    for vertex in &mesh.vertices {
        let (layer, miss) = layer_for_color(atlas_color(vertex.material), cache);
        if miss {
            misses += 1;
        }
        if write_uv2 {
            uv2.push([f32::from(layer), 0.0]);
        }
        checksum = (checksum ^ u64::from(layer)).wrapping_mul(FNV_PRIME);
    }
    AtlasAssignment {
        checksum,
        misses,
        vertices: mesh.vertices.len(),
        uv2_len: uv2.len(),
    }
}

fn atlas_delta_pct(baseline_ms: f64, atlas_ms: f64) -> f64 {
    if baseline_ms > 0.0 {
        (atlas_ms / baseline_ms - 1.0) * 100.0
    } else {
        0.0
    }
}

/// One `EDITOR_REMESH_ATLAS` marker row.
struct AtlasLine<'a> {
    mode: &'a str,
    baseline_ms: f64,
    atlas_ms: f64,
    combined_ms: f64,
    assign_us: f64,
    assignment: AtlasAssignment,
    write_uv2: bool,
    unique_layers: usize,
}

fn print_atlas_line(report: AtlasLine<'_>) {
    println!(
        "EDITOR_REMESH_ATLAS mode={} baseline_ms={:.4} atlas_ms={:.4} delta_pct={:.2} \
         combined_ms={:.4} assign_us={:.3} vertices={} uv2={} layer_misses={} \
         layers_checksum={:016x}",
        report.mode,
        report.baseline_ms,
        report.atlas_ms,
        atlas_delta_pct(report.baseline_ms, report.atlas_ms),
        report.combined_ms,
        report.assign_us,
        report.assignment.vertices,
        u8::from(report.write_uv2),
        report.unique_layers,
        report.assignment.checksum,
    );
}

fn main() {
    let mut runs = DEFAULT_RUNS;
    let mut atlas = false;
    let mut write_uv2 = false;
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--runs" => {
                let Some(value) = args.next() else {
                    eprintln!("editor_remesh: --runs needs a value");
                    std::process::exit(2);
                };
                runs = match value.parse::<usize>() {
                    Ok(value) if value > 0 => value,
                    _ => {
                        eprintln!("editor_remesh: --runs must be a positive integer");
                        std::process::exit(2);
                    }
                };
            }
            "--smoke" => runs = SMOKE_RUNS,
            "--atlas" => atlas = true,
            "--atlas-uv2" => {
                atlas = true;
                write_uv2 = true;
            }
            "--self-test" => {
                self_test();
                println!("EDITOR_REMESH_SELF_TEST status=ok");
                return;
            }
            "--help" | "-h" => {
                println!(
                    "usage: editor_remesh [--runs N] [--smoke] [--self-test] [--atlas] [--atlas-uv2]"
                );
                return;
            }
            other => {
                eprintln!("editor_remesh: unknown argument {other}");
                std::process::exit(2);
            }
        }
    }

    let volume = fixture();
    let chunks = volume.config().chunks();
    let chunk_count = chunks[0] * chunks[1] * chunks[2];
    let voxels = volume.config().voxels();
    let solid = volume.solid_count();

    for _ in 0..WARMUP_RUNS {
        black_box(volume.mesh());
        black_box(volume.mesh_chunk(EDITED_CHUNK));
    }

    let mut full = Vec::with_capacity(runs);
    let mut local = Vec::with_capacity(runs);
    let mut full_quads = 0;
    let mut chunk_quads = 0;
    let mut full_assign_us = Vec::with_capacity(runs);
    let mut chunk_assign_us = Vec::with_capacity(runs);
    let mut full_combined_ms = Vec::with_capacity(runs);
    let mut chunk_combined_ms = Vec::with_capacity(runs);
    let mut layer_cache: HashMap<u32, u8> = HashMap::new();
    let mut full_assignment = AtlasAssignment {
        checksum: FNV_OFFSET_BASIS,
        misses: 0,
        vertices: 0,
        uv2_len: 0,
    };
    let mut chunk_assignment = full_assignment;

    for _ in 0..runs {
        let start = Instant::now();
        let mesh = black_box(volume.mesh());
        full.push(start.elapsed().as_secs_f64() * 1000.0);
        full_quads = mesh.quad_count();

        let start = Instant::now();
        let mesh = black_box(volume.mesh_chunk(EDITED_CHUNK));
        local.push(start.elapsed().as_secs_f64() * 1000.0);
        chunk_quads = mesh.quad_count();

        if atlas {
            // One shot with both phases, matching the editor call sequence.
            let start = Instant::now();
            let mesh = black_box(volume.mesh());
            full_assignment = black_box(assign_uv2(&mesh, &mut layer_cache, write_uv2));
            full_combined_ms.push(start.elapsed().as_secs_f64() * 1000.0);

            let start = Instant::now();
            let mesh = black_box(volume.mesh_chunk(EDITED_CHUNK));
            chunk_assignment = black_box(assign_uv2(&mesh, &mut layer_cache, write_uv2));
            chunk_combined_ms.push(start.elapsed().as_secs_f64() * 1000.0);

            // The assignment is far below one timer tick on a small chunk;
            // repeat it so the per-call cost is measurable, then divide.
            let full_mesh = volume.mesh();
            let start = Instant::now();
            for _ in 0..ASSIGN_REPS {
                black_box(assign_uv2(&full_mesh, &mut layer_cache, write_uv2));
            }
            full_assign_us.push(start.elapsed().as_secs_f64() * 1_000_000.0 / ASSIGN_REPS as f64);
            black_box(&full_mesh);

            let chunk_mesh = volume.mesh_chunk(EDITED_CHUNK);
            let start = Instant::now();
            for _ in 0..ASSIGN_REPS {
                black_box(assign_uv2(&chunk_mesh, &mut layer_cache, write_uv2));
            }
            chunk_assign_us.push(start.elapsed().as_secs_f64() * 1_000_000.0 / ASSIGN_REPS as f64);
            black_box(&chunk_mesh);
        }
    }

    let full_ms = median(&mut full);
    let chunk_ms = median(&mut local);
    let speedup = if chunk_ms > 0.0 {
        full_ms / chunk_ms
    } else {
        0.0
    };

    println!(
        "{{\"bench\":\"editor_remesh\",\"runs\":{},\"chunks\":{},\"voxels\":[{},{},{}],\
         \"chunk\":[{},{},{}],\"chunk_size\":{},\"solid_voxels\":{},\
         \"full_ms_median\":{:.4},\"chunk_ms_median\":{:.4},\"speedup\":{:.2},\
         \"full_quads\":{},\"chunk_quads\":{}}}",
        runs,
        chunk_count,
        voxels[0],
        voxels[1],
        voxels[2],
        EDITED_CHUNK.x,
        EDITED_CHUNK.y,
        EDITED_CHUNK.z,
        CHUNK_SIZE,
        solid,
        full_ms,
        chunk_ms,
        speedup,
        full_quads,
        chunk_quads,
    );

    if atlas {
        let full_assign_ms = median(&mut full_assign_us) / 1000.0;
        let chunk_assign_ms = median(&mut chunk_assign_us) / 1000.0;
        let layer_misses = layer_cache.len();
        print_atlas_line(AtlasLine {
            mode: "full",
            baseline_ms: full_ms,
            atlas_ms: full_ms + full_assign_ms,
            combined_ms: median(&mut full_combined_ms),
            assign_us: full_assign_ms * 1000.0,
            assignment: full_assignment,
            write_uv2,
            unique_layers: layer_misses,
        });
        print_atlas_line(AtlasLine {
            mode: "chunk",
            baseline_ms: chunk_ms,
            atlas_ms: chunk_ms + chunk_assign_ms,
            combined_ms: median(&mut chunk_combined_ms),
            assign_us: chunk_assign_ms * 1000.0,
            assignment: chunk_assignment,
            write_uv2,
            unique_layers: layer_misses,
        });
    }
}

fn self_test() {
    assert_eq!(median(&mut [3.0]), 3.0);
    assert_eq!(median(&mut [3.0, 1.0]), 2.0);
    assert_eq!(median(&mut [4.0, 1.0, 3.0]), 3.0);
    assert_eq!(median(&mut [2.0, 9.0, 1.0, 5.0]), 3.5);
    let volume = fixture();
    assert!(volume.solid_count() > 0);
    assert!(volume.mesh().quad_count() > 0);
    assert!(volume.mesh_chunk(EDITED_CHUNK).quad_count() > 0);

    let mut cache = HashMap::new();
    for (layer, base) in ATLAS_LAYERS.iter().enumerate() {
        assert_eq!(layer_for_color(*base, &mut cache), (layer as u8, true));
    }
    assert_eq!(cache.len(), ATLAS_LAYERS.len());
    assert_eq!(layer_for_color(ATLAS_FALLBACK, &mut cache), (0, true));
    let mut warm = HashMap::new();
    assert_eq!(layer_for_color(ATLAS_LAYERS[3], &mut warm).0, 3);
    assert_eq!(layer_for_color(ATLAS_LAYERS[3], &mut warm), (3, false));

    let mesh = volume.mesh_chunk(EDITED_CHUNK);
    let first = assign_uv2(&mesh, &mut HashMap::new(), true);
    let second = assign_uv2(&mesh, &mut HashMap::new(), true);
    assert_eq!(first, second);
    assert_eq!(first.vertices, mesh.vertices.len());
    assert_eq!(first.uv2_len, mesh.vertices.len());
    assert!((1..=ATLAS_LAYERS.len()).contains(&first.misses));
    assert!(first.checksum != FNV_OFFSET_BASIS);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn median_handles_even_and_odd_samples() {
        assert_eq!(median(&mut []), 0.0);
        assert_eq!(median(&mut [3.0]), 3.0);
        assert_eq!(median(&mut [3.0, 1.0]), 2.0);
        assert_eq!(median(&mut [9.0, 1.0, 5.0]), 5.0);
        assert_eq!(median(&mut [2.0, 9.0, 1.0, 5.0]), 3.5);
    }

    #[test]
    fn fixture_is_deterministic_and_meshes() {
        let first = fixture();
        let second = fixture();
        assert_eq!(first.solid_count(), second.solid_count());
        assert_eq!(first.mesh().quad_count(), second.mesh().quad_count());
        assert!(first.mesh_chunk(EDITED_CHUNK).quad_count() > 0);
    }

    #[test]
    fn palette_colors_resolve_to_their_own_layer() {
        for material in 1..=5 {
            let mut cache = HashMap::new();
            let (layer, miss) = layer_for_color(atlas_color(material), &mut cache);
            assert_eq!(u16::from(layer), material - 1);
            assert!(miss);
        }
        let mut cache = HashMap::new();
        assert_eq!(layer_for_color(ATLAS_FALLBACK, &mut cache).0, 0);
    }

    #[test]
    fn uv2_round_trip_is_deterministic() {
        let mesh = fixture().mesh_chunk(EDITED_CHUNK);
        let mut cache = HashMap::new();
        let first = assign_uv2(&mesh, &mut cache, true);
        let second = assign_uv2(&mesh, &mut cache, false);
        assert_eq!(first.vertices, second.vertices);
        assert_eq!(first.checksum, second.checksum);
        assert_eq!(first.uv2_len, mesh.vertices.len());
        assert_eq!(second.uv2_len, 0);
        assert_eq!(second.misses, 0);
    }

    #[test]
    fn delta_is_zero_for_equal_timings() {
        assert_eq!(atlas_delta_pct(2.0, 2.0), 0.0);
        assert!((atlas_delta_pct(1.0, 1.5) - 50.0).abs() < f64::EPSILON);
        assert_eq!(atlas_delta_pct(0.0, 1.0), 0.0);
    }
}
