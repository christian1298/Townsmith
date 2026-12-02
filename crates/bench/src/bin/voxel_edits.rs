//! Deterministic voxel-edit batch benchmark for one placed blueprint.
//!
//! Models the D-038 edit path from [[79 - Voxel Edit Sync]] §3–§6: one placed
//! blueprint with a fixed package hash, a synthetic 3.2 m cube (32 × 32 × 32 =
//! 32,768 cells at 10 cm), and an append-only delta log. Each batch is a
//! deterministic pseudo-random set of distinct cells, generated from a fixed
//! seed with an in-file SplitMix64-style generator (no `rand` dependency).
//! Every batch is applied through [`PlacedBlueprintEdit::apply_batch`], so the
//! timed region includes the public validation pass (bounds, material,
//! duplicate positions) and the log append.
//!
//! The log is grown until [`MAX_EDIT_LOG`]: the default 256 batches × 1,024
//! edits lands exactly on the 262,144-edit cap, and a larger `--batches` is
//! clamped to the remaining capacity and reported as `capped`.
//!
//! Output is one `VOXEL_EDITS_BENCH` marker with a JSON object: deterministic
//! fixture identity plus a 3-run median workload time. Only the timings vary
//! between runs; `checksum`, `revision`, and `len` are pinned by the fixture.
//!
//! ```text
//! cargo run --release -p townsmith-bench --bin voxel_edits -- --smoke
//! cargo run --release -p townsmith-bench --bin voxel_edits -- --batches 256 --edits 1024
//! ```

use std::collections::HashSet;
use std::hint::black_box;
use std::time::Instant;

use core_city::{PlacedBlueprintEdit, VoxelEdit, MAX_EDITS_PER_BATCH, MAX_EDIT_LOG};
use serde_json::json;

/// Default batches for a full run: exactly fills [`MAX_EDIT_LOG`] at 1,024
/// edits per batch.
const DEFAULT_BATCHES: usize = 256;
/// Default edits per batch: the D-038 per-batch cap.
const DEFAULT_EDITS: usize = MAX_EDITS_PER_BATCH;
/// Smoke batches. 16 × 64 = 1,024 edits, small enough for a fast CI check.
const SMOKE_BATCHES: usize = 16;
/// Smoke edits per batch.
const SMOKE_EDITS: usize = 64;
/// Measured runs; the reported time is the median.
const RUNS: usize = 3;
/// Untimed runs before measuring, so allocator growth is not the first sample.
const WARMUP_RUNS: usize = 1;

/// Fixed fixture seed (`"VOXELEDI"`). No other randomness exists in the bench.
const SEED: u64 = 0x564F_5845_4C45_4449;
/// Synthetic volume edge in voxels: 32 cells = 3.2 m at 10 cm.
const GRID: u16 = 32;
/// Exclusive volume extents passed to `apply_batch`.
const BOUNDS: [u16; 3] = [GRID; 3];
/// Stable placement id for the fixture log.
const PLACEMENT_ID: u64 = 1;
/// Package revision at placement time.
const BASE_REVISION: u32 = 7;
/// Canonical placeholder package hash (`blake3:` + 64 lowercase hex digits).
const BLUEPRINT_HASH: &str =
    "blake3:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
/// Material ids drawn by the generator: `0..=MATERIAL_KINDS`, where `0` is a
/// remove. [`MATERIAL_RESERVED`] is never generated.
const MATERIAL_KINDS: u32 = 8;

struct Config {
    batches: usize,
    edits: usize,
    requested_batches: usize,
    requested_edits: usize,
}

impl Config {
    fn capped(&self) -> bool {
        self.batches != self.requested_batches || self.edits != self.requested_edits
    }

    fn total_edits(&self) -> usize {
        self.batches.saturating_mul(self.edits)
    }
}

struct RunResult {
    total_ms: f64,
    batch_ms: Vec<f64>,
    revision: u32,
    checksum: u64,
    len: usize,
}

fn main() {
    if let Err(message) = run() {
        eprintln!("VOXEL_EDITS_BENCH status=error error={message}");
        std::process::exit(2);
    }
}

fn run() -> Result<(), String> {
    let Some(config) = parse_config()? else {
        return Ok(());
    };

    // Generate every batch up front so fixture generation is never inside the
    // timed region and each measured run replays the exact same input.
    let prepared: Vec<Vec<VoxelEdit>> = (0..config.batches)
        .map(|batch| generate_batch(SEED, batch, config.edits, BOUNDS))
        .collect();

    for _ in 0..WARMUP_RUNS {
        black_box(run_once(&prepared));
    }

    let mut samples = Vec::with_capacity(RUNS);
    let mut last = None;
    for _ in 0..RUNS {
        let result = run_once(&prepared);
        samples.push(result.total_ms);
        last = Some(result);
    }

    let last = last.expect("at least one measured run");
    let median_ms = median(&samples);
    let min_ms = samples.iter().copied().fold(f64::INFINITY, f64::min);
    let max_ms = samples.iter().copied().fold(f64::NEG_INFINITY, f64::max);
    let batch_median_ms = median(&last.batch_ms);
    let total_edits = config.total_edits();
    let edits_per_second = if median_ms > 0.0 {
        total_edits as f64 / (median_ms / 1_000.0)
    } else {
        0.0
    };

    println!(
        "voxel_edits_bench: batches={} edits/batch={} total_edits={} runs={} capped={}",
        config.batches,
        config.edits,
        total_edits,
        RUNS,
        config.capped()
    );
    println!("  median    {median_ms:>10.4} ms");
    println!("  min       {min_ms:>10.4} ms");
    println!("  max       {max_ms:>10.4} ms");
    println!("  batch p50 {batch_median_ms:>10.4} ms");
    println!(
        "  revision={} len={} checksum=0x{:016x}",
        last.revision, last.len, last.checksum
    );

    let output = json!({
        "scene": "voxel_edit_batch_32cube",
        "bounds": BOUNDS,
        "seed": format!("0x{SEED:016x}"),
        "placement_id": PLACEMENT_ID,
        "base_revision": BASE_REVISION,
        "edits": config.edits,
        "batches": config.batches,
        "total_edits": total_edits,
        "requested_batches": config.requested_batches,
        "requested_edits": config.requested_edits,
        "capped": config.capped(),
        "runs": RUNS,
        "warmup_runs": WARMUP_RUNS,
        "median_ms": median_ms,
        "min_ms": min_ms,
        "max_ms": max_ms,
        "batch_median_ms": batch_median_ms,
        "edits_per_second": edits_per_second,
        "revision": last.revision,
        "checksum": format!("0x{:016x}", last.checksum),
        "len": last.len,
        "status": "ok",
    });
    println!(
        "VOXEL_EDITS_BENCH {}",
        serde_json::to_string(&output).expect("benchmark output serializes")
    );
    Ok(())
}

/// Apply every prepared batch once and time each `apply_batch` call.
fn run_once(prepared: &[Vec<VoxelEdit>]) -> RunResult {
    let mut log = PlacedBlueprintEdit::new(PLACEMENT_ID, BLUEPRINT_HASH, BASE_REVISION);
    let mut batch_ms = Vec::with_capacity(prepared.len());
    let mut total_ms = 0.0;

    for batch in prepared {
        let revision = log.edit_revision;
        let start = Instant::now();
        log.apply_batch(revision, batch, BOUNDS)
            .expect("generated batch satisfies the edit contract");
        let elapsed = start.elapsed().as_secs_f64() * 1_000.0;
        total_ms += elapsed;
        batch_ms.push(elapsed);
    }

    black_box(&log);
    RunResult {
        total_ms,
        batch_ms,
        revision: log.edit_revision,
        checksum: log.checksum(),
        len: log.delta_count(),
    }
}

/// SplitMix64-style generator: deterministic and dependency-free.
struct Lcg(u64);

impl Lcg {
    fn new(seed: u64) -> Self {
        Self(seed)
    }

    fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }

    /// Uniform-enough value below `upper` (`upper` must be non-zero). The
    /// modulo bias is irrelevant for a synthetic benchmark fixture.
    fn next_below(&mut self, upper: u32) -> u32 {
        let value = u32::try_from(self.next_u64() >> 32).expect("high half fits u32");
        value % upper
    }
}

/// Deterministic batch of distinct positions inside `bounds`.
///
/// The same `(seed, batch, edits, bounds)` always yields the same edits. The
/// position and material draws share the stream, so a retry on a duplicate
/// cell is deterministic too.
fn generate_batch(seed: u64, batch: usize, edits: usize, bounds: [u16; 3]) -> Vec<VoxelEdit> {
    let cells = u32::from(bounds[0]) * u32::from(bounds[1]) * u32::from(bounds[2]);
    let requested = u32::try_from(edits).expect("edit count fits u32");
    assert!(
        requested > 0 && requested <= cells,
        "a batch needs 1..={cells} distinct cells"
    );

    let mut rng = Lcg::new(seed ^ (batch as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15));
    let mut seen = HashSet::with_capacity(edits);
    let mut batch_edits = Vec::with_capacity(edits);
    let span_x = u32::from(bounds[0]);
    let span_y = u32::from(bounds[1]);

    while batch_edits.len() < edits {
        let index = rng.next_below(cells);
        if !seen.insert(index) {
            continue;
        }
        let x = u16::try_from(index % span_x).expect("x fits u16");
        let y = u16::try_from((index / span_x) % span_y).expect("y fits u16");
        let z = u16::try_from(index / (span_x * span_y)).expect("z fits u16");
        let material =
            u16::try_from(rng.next_below(MATERIAL_KINDS + 1)).expect("material fits u16");
        batch_edits.push(VoxelEdit {
            pos: [x, y, z],
            material,
        });
    }

    batch_edits
}

fn median(samples: &[f64]) -> f64 {
    let mut sorted = samples.to_vec();
    sorted.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    let mid = sorted.len() / 2;
    if sorted.is_empty() {
        0.0
    } else if sorted.len().is_multiple_of(2) {
        (sorted[mid - 1] + sorted[mid]) / 2.0
    } else {
        sorted[mid]
    }
}

fn parse_config() -> Result<Option<Config>, String> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.iter().any(|arg| arg == "--help" || arg == "-h") {
        print_usage();
        return Ok(None);
    }
    if let Some(unknown) = args.iter().find(|arg| {
        arg.starts_with("--") && !matches!(arg.as_str(), "--smoke" | "--batches" | "--edits")
    }) {
        return Err(format!("unknown option {unknown}"));
    }

    let smoke = args.iter().any(|arg| arg == "--smoke");
    let (default_batches, default_edits) = if smoke {
        (SMOKE_BATCHES, SMOKE_EDITS)
    } else {
        (DEFAULT_BATCHES, DEFAULT_EDITS)
    };
    let requested_batches = option(&args, "--batches")?.unwrap_or(default_batches);
    let requested_edits = option(&args, "--edits")?.unwrap_or(default_edits);
    if requested_batches == 0 {
        return Err("--batches must be at least 1".to_owned());
    }
    if requested_edits == 0 {
        return Err("--edits must be at least 1".to_owned());
    }

    let edits = requested_edits.min(MAX_EDITS_PER_BATCH);
    let batches = requested_batches.min(MAX_EDIT_LOG / edits);
    Ok(Some(Config {
        batches,
        edits,
        requested_batches,
        requested_edits,
    }))
}

fn option(args: &[String], name: &str) -> Result<Option<usize>, String> {
    let Some(index) = args.iter().position(|arg| arg == name) else {
        return Ok(None);
    };
    let raw = args
        .get(index + 1)
        .ok_or_else(|| format!("{name} needs a value"))?;
    let value = raw
        .parse::<usize>()
        .map_err(|_| format!("{name} value {raw:?} is not a non-negative integer"))?;
    Ok(Some(value))
}

fn print_usage() {
    println!("usage: voxel_edits [--smoke] [--batches N] [--edits N]");
    println!(
        "  default: {DEFAULT_BATCHES} batches × {DEFAULT_EDITS} edits \
         (fills MAX_EDIT_LOG = {MAX_EDIT_LOG})"
    );
    println!("  smoke:   {SMOKE_BATCHES} batches × {SMOKE_EDITS} edits");
    println!(
        "  edits/batch is clamped to MAX_EDITS_PER_BATCH = {MAX_EDITS_PER_BATCH}; \
         batches are clamped to the remaining MAX_EDIT_LOG capacity"
    );
}

#[cfg(test)]
mod tests {
    use super::{generate_batch, BLUEPRINT_HASH, BOUNDS, PLACEMENT_ID, SEED, SMOKE_EDITS};
    use core_city::{in_bounds, PlacedBlueprintEdit, MATERIAL_RESERVED};
    use std::collections::HashSet;

    #[test]
    fn generator_is_deterministic_distinct_and_in_bounds() {
        let first = generate_batch(SEED, 0, SMOKE_EDITS, BOUNDS);
        let second = generate_batch(SEED, 0, SMOKE_EDITS, BOUNDS);
        assert_eq!(first, second, "same seed and batch reproduce the edits");
        assert_eq!(first.len(), SMOKE_EDITS);

        let unique: HashSet<_> = first.iter().map(|edit| edit.pos).collect();
        assert_eq!(
            unique.len(),
            first.len(),
            "positions are distinct within one batch"
        );

        for edit in &first {
            assert!(in_bounds(edit.pos, BOUNDS), "position {:?}", edit.pos);
            assert_ne!(edit.material, MATERIAL_RESERVED);
        }
    }

    #[test]
    fn batch_index_changes_the_stream() {
        let first = generate_batch(SEED, 0, SMOKE_EDITS, BOUNDS);
        let next = generate_batch(SEED, 1, SMOKE_EDITS, BOUNDS);
        assert_ne!(first, next);
    }

    #[test]
    fn generated_batches_apply_in_order() {
        let mut log = PlacedBlueprintEdit::new(PLACEMENT_ID, BLUEPRINT_HASH, 7);
        for batch in 0..4 {
            let edits = generate_batch(SEED, batch, SMOKE_EDITS, BOUNDS);
            let revision = log.edit_revision;
            log.apply_batch(revision, &edits, BOUNDS)
                .expect("generated batch is valid");
        }
        assert_eq!(log.edit_revision, 4);
        assert_eq!(log.delta_count(), 4 * SMOKE_EDITS);
    }
}
