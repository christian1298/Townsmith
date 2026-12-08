//! Deterministic editor remesh benchmark.
//!
//! Compares a full 160 × 96 × 160 volume mesh against a chunk-local remesh
//! after one edited chunk. The fixture is the demo two-story house plus a
//! fixed stone block inside chunk `(2, 1, 2)`. Run with `--release` for the
//! reported numbers.
//!
//! Usage: `editor_remesh [--runs N] [--smoke] [--self-test]`.

use std::hint::black_box;
use std::time::Instant;

use core_voxel::coords::CHUNK_SIZE;
use core_voxel::demo;
use core_voxel::volume::{ChunkPos, VolumePos, VoxelVolume};

const DEFAULT_RUNS: usize = 3;
const SMOKE_RUNS: usize = 1;
const WARMUP_RUNS: usize = 1;
const EDITED_CHUNK: ChunkPos = ChunkPos::new(2, 1, 2);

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

fn main() {
    let mut runs = DEFAULT_RUNS;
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
            "--self-test" => {
                self_test();
                println!("EDITOR_REMESH_SELF_TEST status=ok");
                return;
            }
            "--help" | "-h" => {
                println!("usage: editor_remesh [--runs N] [--smoke] [--self-test]");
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
    for _ in 0..runs {
        let start = Instant::now();
        let mesh = black_box(volume.mesh());
        full.push(start.elapsed().as_secs_f64() * 1000.0);
        full_quads = mesh.quad_count();

        let start = Instant::now();
        let mesh = black_box(volume.mesh_chunk(EDITED_CHUNK));
        local.push(start.elapsed().as_secs_f64() * 1000.0);
        chunk_quads = mesh.quad_count();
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
}
