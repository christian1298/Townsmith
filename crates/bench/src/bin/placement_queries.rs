//! Deterministic placement spatial-index microbenchmark.
//!
//! Builds 250,000 synthetic placements on a 4 m city grid and compares the
//! linear reference planners with the cached [`PlacementQueryIndex`] for one
//! near-radius query and one bounded compact query. The indexed timings also
//! exercise the bridge's `PlacementStore::checksum()` metadata path per query,
//! so the run proves the derived checksum cache is populated once and reused
//! across repeated queries. Candidate, cell, match, selection, cache-counter,
//! and checksum fields are deterministic; milliseconds are median wall-clock
//! timings from this machine and are not a CI threshold.

use std::hint::black_box;
use std::time::Instant;

use core_city::placement_query::{plan_compact_linear, plan_near_linear, PlacementQueryBounds};
use core_city::{Placement, PlacementStore, FULL_CONDITION};

const DEFAULT_PLACEMENTS: usize = 250_000;
const DEFAULT_RUNS: usize = 5;
const DEFAULT_BATCH: usize = 8;
const NEAR_RADIUS_M: f64 = 240.0;
const NEAR_LIMIT: usize = 256;
const COMPACT_HALF_SPAN_M: f64 = 150.0;
const COMPACT_LIMIT: usize = 4_096;
const SPACING_M: f32 = 4.0;

fn arg_value(name: &str) -> Option<String> {
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        if arg == name {
            return args.next();
        }
    }
    None
}

fn median(mut samples: Vec<f64>) -> f64 {
    samples.sort_by(|left, right| left.total_cmp(right));
    let middle = samples.len() / 2;
    if samples.len().is_multiple_of(2) {
        (samples[middle - 1] + samples[middle]) * 0.5
    } else {
        samples[middle]
    }
}

fn build_store(count: usize) -> (PlacementStore, f32) {
    let side = (count as f64).sqrt().ceil().max(1.0) as usize;
    let extent = (side.saturating_sub(1) as f32) * SPACING_M;
    let mut store = PlacementStore::new(2026);
    store.placements.reserve(count);
    let template = Placement {
        id: 1,
        blueprint_id: "base:bench".to_string(),
        blueprint_hash: "blake3:bench".to_string(),
        blueprint_path: "/tmp/placements_bench.tsbp".to_string(),
        blueprint_ref: None,
        name: "Bench".to_string(),
        center: [0.0, 40.0, 0.0],
        rotation_deg: 0,
        footprint_m: [2.0, 2.0],
        bounds_m: [2.0, 6.0, 2.0],
        foundation_m: 0.0,
        material_cost: 100.0,
        resident_capacity: 2,
        job_slots: 0,
        solid_voxels: 100,
        structure: None,
        condition: FULL_CONDITION,
        condition_at_s: None,
        upgrade_tier: 0,
    };
    for index in 0..count {
        let mut placement = template.clone();
        placement.id = index as u64 + 1;
        placement.center = [
            (index % side) as f32 * SPACING_M,
            40.0,
            (index / side) as f32 * SPACING_M,
        ];
        store.placements.push(placement);
    }
    store.next_id = count as u64 + 1;
    store.invalidate_query_index();
    (store, extent)
}

fn selection_checksum(store: &PlacementStore, selected: &[usize]) -> u64 {
    let mut hash = 0xcbf2_9ce4_8422_2325_u64;
    for &index in selected {
        let id = store.placements[index].id;
        for byte in id.to_le_bytes() {
            hash ^= u64::from(byte);
            hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
        }
    }
    hash
}

/// Independent fresh serialization checksum used to verify the cached value.
fn fresh_store_checksum(store: &PlacementStore) -> u64 {
    let bytes = serde_json::to_vec(store).expect("placement store serialization");
    let mut hash = 0xcbf2_9ce4_8422_2325_u64;
    for byte in bytes {
        hash ^= u64::from(byte);
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    hash
}

fn main() {
    let smoke = std::env::args().skip(1).any(|arg| arg == "--smoke");
    let placements = if smoke {
        10_000
    } else {
        arg_value("--placements")
            .and_then(|value| value.parse::<usize>().ok())
            .unwrap_or(DEFAULT_PLACEMENTS)
    };
    let runs = if smoke {
        3
    } else {
        arg_value("--runs")
            .and_then(|value| value.parse::<usize>().ok())
            .unwrap_or(DEFAULT_RUNS)
    };
    let batch = if smoke {
        2
    } else {
        arg_value("--batch")
            .and_then(|value| value.parse::<usize>().ok())
            .unwrap_or(DEFAULT_BATCH)
    };
    if placements == 0 || runs == 0 || batch == 0 {
        eprintln!("usage: placement_queries [--smoke] [--placements N] [--runs N] [--batch N]");
        std::process::exit(2);
    }

    let (store, extent) = build_store(placements);
    let center = [extent * 0.5, 40.0, extent * 0.5];
    let bounds = PlacementQueryBounds::from_array([
        f64::from(extent * 0.5) - COMPACT_HALF_SPAN_M,
        f64::from(extent * 0.5) - COMPACT_HALF_SPAN_M,
        f64::from(extent * 0.5) + COMPACT_HALF_SPAN_M,
        f64::from(extent * 0.5) + COMPACT_HALF_SPAN_M,
    ]);

    let rebuild_start = Instant::now();
    let index = store.query_index();
    let rebuild_ms = rebuild_start.elapsed().as_secs_f64() * 1_000.0;
    let _ = black_box(index.len());

    let near_linear = plan_near_linear(&store.placements, center, NEAR_RADIUS_M, NEAR_LIMIT);
    let near_indexed = index.plan_near(placements, center, NEAR_RADIUS_M, NEAR_LIMIT);
    assert_eq!(near_linear.total, near_indexed.total, "near total");
    assert_eq!(
        near_linear.matched_count, near_indexed.matched_count,
        "near matched"
    );
    assert_eq!(
        near_linear.selected_indices, near_indexed.selected_indices,
        "near selection"
    );
    assert_eq!(near_linear.is_truncated(), near_indexed.is_truncated());
    assert_eq!(near_linear.culled_count(), near_indexed.culled_count());

    let compact_linear = plan_compact_linear(&store.placements, Some(bounds), COMPACT_LIMIT);
    let compact_indexed = index.plan_compact(placements, Some(bounds), COMPACT_LIMIT);
    assert_eq!(
        compact_linear.matched_count, compact_indexed.matched_count,
        "compact matched"
    );
    assert_eq!(
        compact_linear.selected_indices, compact_indexed.selected_indices,
        "compact selection"
    );

    let checksum = selection_checksum(&store, &near_indexed.selected_indices)
        ^ selection_checksum(&store, &compact_indexed.selected_indices);

    // The bridge fills query metadata with `store.checksum()`. Populate the
    // derived cache once here and require it to equal a fresh serialization.
    let fresh_checksum = fresh_store_checksum(&store);
    let cached_checksum = store.checksum();
    assert_eq!(cached_checksum, fresh_checksum, "checksum cache parity");
    let initial_cache = store.checksum_cache_stats();
    assert_eq!(initial_cache.rebuilds, 1, "checksum cache rebuild count");
    assert_eq!(initial_cache.hits, 0, "checksum cache initial hits");

    let mut near_linear_samples = Vec::with_capacity(runs);
    let mut near_indexed_samples = Vec::with_capacity(runs);
    let mut compact_linear_samples = Vec::with_capacity(runs);
    let mut compact_indexed_samples = Vec::with_capacity(runs);
    for _ in 0..runs {
        let start = Instant::now();
        for _ in 0..batch {
            black_box(plan_near_linear(
                &store.placements,
                center,
                NEAR_RADIUS_M,
                NEAR_LIMIT,
            ));
        }
        near_linear_samples.push(start.elapsed().as_secs_f64() * 1_000.0 / batch as f64);

        let start = Instant::now();
        for _ in 0..batch {
            let plan = index.plan_near(placements, center, NEAR_RADIUS_M, NEAR_LIMIT);
            black_box((plan, store.checksum()));
        }
        near_indexed_samples.push(start.elapsed().as_secs_f64() * 1_000.0 / batch as f64);

        let start = Instant::now();
        for _ in 0..batch {
            black_box(plan_compact_linear(
                &store.placements,
                Some(bounds),
                COMPACT_LIMIT,
            ));
        }
        compact_linear_samples.push(start.elapsed().as_secs_f64() * 1_000.0 / batch as f64);

        let start = Instant::now();
        for _ in 0..batch {
            let plan = index.plan_compact(placements, Some(bounds), COMPACT_LIMIT);
            black_box((plan, store.checksum()));
        }
        compact_indexed_samples.push(start.elapsed().as_secs_f64() * 1_000.0 / batch as f64);
    }
    let near_linear_ms = median(near_linear_samples);
    let near_indexed_ms = median(near_indexed_samples);
    let compact_linear_ms = median(compact_linear_samples);
    let compact_indexed_ms = median(compact_indexed_samples);
    let near_speedup = if near_indexed_ms > 0.0 {
        near_linear_ms / near_indexed_ms
    } else {
        0.0
    };
    let compact_speedup = if compact_indexed_ms > 0.0 {
        compact_linear_ms / compact_indexed_ms
    } else {
        0.0
    };
    let cache_stats = store.checksum_cache_stats();
    let expected_hits = (runs * batch * 2) as u64;
    assert!(cache_stats.populated, "checksum cache stays populated");
    assert_eq!(cache_stats.rebuilds, 1, "checksum cache rebuilt once");
    assert_eq!(cache_stats.hits, expected_hits, "checksum cache hits");
    assert_eq!(
        fresh_store_checksum(&store),
        cached_checksum,
        "cached checksum stays equal to fresh serialization"
    );
    println!(
        "PLACEMENT_QUERIES placements={} near_linear_candidates={} near_indexed_candidates={} near_indexed_cells={} near_linear_ms={:.4} near_indexed_ms={:.4} near_speedup={:.2} near_matched={} near_selected={} compact_linear_candidates={} compact_indexed_candidates={} compact_indexed_cells={} compact_linear_ms={:.4} compact_indexed_ms={:.4} compact_speedup={:.2} compact_matched={} compact_selected={} rebuild_ms={:.4} checksum_rebuilds={} checksum_hits={} checksum_parity=1 selected_checksum={:016x} status=ok",
        placements,
        near_linear.candidates_scanned,
        near_indexed.candidates_scanned,
        near_indexed.cells_visited,
        near_linear_ms,
        near_indexed_ms,
        near_speedup,
        near_indexed.matched_count,
        near_indexed.selected_indices.len(),
        compact_linear.candidates_scanned,
        compact_indexed.candidates_scanned,
        compact_indexed.cells_visited,
        compact_linear_ms,
        compact_indexed_ms,
        compact_speedup,
        compact_indexed.matched_count,
        compact_indexed.selected_indices.len(),
        rebuild_ms,
        cache_stats.rebuilds,
        cache_stats.hits,
        checksum,
    );
}
