//! Seeded property-style roundtrip tests for the world edit delta blob.
//!
//! [`DeltaStore`] is the world-save serialization of player terrain edits: a
//! compact binary blob embedded in the world save. A tiny xorshift generator
//! (no dependency) builds structurally valid stores across the surface:
//! empty, one edit, a full 256 x 256 chunk, extreme chunk coordinates, and
//! ordinary multi-chunk stores with negative coordinates.
//!
//! Every case asserts:
//!
//! - encode -> decode preserves the store and re-encodes byte-identically,
//! - the encoded length and checksum agree with the bytes,
//! - the same seed regenerates exactly the same case,
//! - truncated or corrupted blobs are rejected with an error, never a panic.
//!
//! The default run is bounded to a few seconds. The longer campaign is
//! `#[ignore]`d and can be sized from the environment:
//!
//! ```text
//! cargo test -p core_world --test property_delta -- --ignored
//! TOWNSMITH_DELTA_CASES=5000 cargo test -p core_world --test property_delta -- --ignored
//! ```

use std::collections::BTreeSet;
use std::panic::{catch_unwind, AssertUnwindSafe};

use core_world::coords::MAX_HEIGHT_M;
use core_world::delta::MAX_DELTA_EDITS_PER_CHUNK;
use core_world::{DeltaStore, WorldChunkCoord};

/// Fixed default seed; every failure message repeats it so a case is
/// reproducible with `TOWNSMITH_DELTA_SEED`.
const SEED: u64 = 0x5eed_de17a;

/// Structurally valid cases in the default run.
const CASES: usize = 300;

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

    fn range_i64(&mut self, low: i64, high: i64) -> i64 {
        assert!(low <= high);
        low + (self.next_u64() % (high - low + 1) as u64) as i64
    }
}

/// Build one structurally valid delta store.
fn generate_store(rng: &mut Rng, index: usize) -> DeltaStore {
    let mut store = DeltaStore::new();
    // Edge cases appear once per campaign (index < 4) so the run stays
    // bounded: the full-chunk case is 65,536 edits and every corruption
    // check decodes it again.
    match index {
        // Empty store: the smallest valid blob.
        0 => return store,
        // One edit at the origin corner.
        1 => {
            store
                .set_height(WorldChunkCoord::new(0, 0), 0, 0, 0)
                .expect("origin edit");
            return store;
        }
        // A full chunk: every local cell, at the per-chunk cap.
        2 => {
            let coord = WorldChunkCoord::new(-1, 1);
            for x in 0..256u16 {
                for z in 0..256u16 {
                    let height = (x + z) % (MAX_HEIGHT_M + 1);
                    store
                        .set_height(coord, x as u8, z as u8, height)
                        .expect("full chunk edit");
                }
            }
            return store;
        }
        // Extreme chunk coordinates roundtrip through the i64 fields.
        3 => {
            store
                .set_height(
                    WorldChunkCoord::new(i64::MIN, i64::MAX),
                    255,
                    255,
                    MAX_HEIGHT_M,
                )
                .expect("extreme edit");
            store
                .set_height(WorldChunkCoord::new(i64::MAX, i64::MIN), 0, 0, 0)
                .expect("extreme edit");
            return store;
        }
        _ => {}
    }

    let chunk_count = rng.below(8) + 1;
    let mut coords = BTreeSet::new();
    while coords.len() < chunk_count {
        coords.insert((rng.range_i64(-5, 5), rng.range_i64(-5, 5)));
    }
    for (x, z) in coords {
        let coord = WorldChunkCoord::new(x, z);
        let edit_count = rng.below(24) + 1;
        let mut cells = BTreeSet::new();
        while cells.len() < edit_count {
            cells.insert((rng.below(256) as u8, rng.below(256) as u8));
        }
        for (cell_x, cell_z) in cells {
            let height = rng.below(usize::from(MAX_HEIGHT_M) + 1) as u16;
            store
                .set_height(coord, cell_x, cell_z, height)
                .expect("generated edit");
        }
    }
    store
}

fn u32_at(bytes: &[u8], offset: usize) -> u32 {
    u32::from_le_bytes([
        bytes[offset],
        bytes[offset + 1],
        bytes[offset + 2],
        bytes[offset + 3],
    ])
}

/// Decode one malformed blob and require an error, never a panic.
fn expect_rejected(context: &str, label: &str, bytes: &[u8]) {
    let outcome = catch_unwind(AssertUnwindSafe(|| DeltaStore::decode(bytes)));
    match outcome {
        Ok(Ok(_)) => panic!("{context}: corruption {label:?} decoded successfully"),
        Ok(Err(_)) => {}
        Err(_) => panic!("{context}: corruption {label:?} panicked"),
    }
}

/// Truncations and targeted corruptions of one valid blob.
fn check_corruption(context: &str, bytes: &[u8]) {
    let length = bytes.len();
    let mut offsets = vec![0, 1, 4, 5, 6, 9, length / 2, length - 1];
    offsets.sort_unstable();
    offsets.dedup();
    for offset in offsets {
        expect_rejected(context, &format!("truncated at {offset}"), &bytes[..offset]);
    }

    let mutations = |label: &str, edit: &dyn Fn(&mut Vec<u8>)| {
        let mut copy = bytes.to_vec();
        edit(&mut copy);
        expect_rejected(context, label, &copy);
    };

    mutations("bad magic", &|copy| copy[0] ^= 0xff);
    mutations("unsupported version", &|copy| {
        copy[4..6].copy_from_slice(&2u16.to_le_bytes());
    });
    mutations("huge chunk count", &|copy| {
        copy[6..10].copy_from_slice(&u32::MAX.to_le_bytes());
    });
    mutations("trailing byte", &|copy| copy.push(0));

    let chunk_count = u32_at(bytes, 6) as usize;
    if chunk_count > 0 {
        let first_edits = u32_at(bytes, 26) as usize;
        // The last two bytes are the last edit's height.
        mutations("height over the cap", &|copy| {
            let end = copy.len();
            copy[end - 2..].copy_from_slice(&u16::MAX.to_le_bytes());
        });
        // Oversized per-chunk declaration.
        mutations("oversized edit count", &|copy| {
            let declared = u32::try_from(MAX_DELTA_EDITS_PER_CHUNK + 1).expect("fits u32");
            copy[26..30].copy_from_slice(&declared.to_le_bytes());
        });
        if first_edits >= 2 {
            mutations("duplicate edit cell", &|copy| {
                copy[34] = copy[30];
                copy[35] = copy[31];
            });
        }
        if chunk_count >= 2 {
            let second_chunk = 10 + 20 + first_edits * 4;
            mutations("duplicate chunk coordinate", &|copy| {
                let mut coord = [0u8; 16];
                coord.copy_from_slice(&copy[10..26]);
                copy[second_chunk..second_chunk + 16].copy_from_slice(&coord);
            });
        }
    }
}

fn run_campaign(seed: u64, cases: usize) {
    // Failures repeat the seed, so a run is reproducible from the message.
    let mut rng = Rng::new(seed);
    let mut generated = Vec::with_capacity(cases);
    for index in 0..cases {
        let context = format!("seed {seed:#018x} case {index}");
        let store = generate_store(&mut rng, index);
        let bytes = store.encode();
        assert_eq!(
            bytes.len(),
            store.encoded_len(),
            "{context}: encoded length is wrong"
        );
        assert_eq!(
            store.checksum(),
            DeltaStore::checksum_bytes(&bytes),
            "{context}: checksum disagrees with the bytes"
        );

        let decoded = DeltaStore::decode(&bytes)
            .unwrap_or_else(|error| panic!("{context}: decode failed: {error}"));
        assert_eq!(decoded, store, "{context}: store changed");
        assert_eq!(
            decoded.encode(),
            bytes,
            "{context}: re-encode is not byte-identical"
        );
        check_corruption(&context, &bytes);
        generated.push(store);
    }

    // Same seed -> same cases.
    let mut again = Rng::new(seed);
    for (index, expected) in generated.iter().enumerate() {
        let store = generate_store(&mut again, index);
        assert_eq!(
            store, *expected,
            "seed {seed:#018x} case {index}: the generator is not deterministic"
        );
    }
}

#[test]
fn seeded_delta_blobs_roundtrip_and_reject_corruption() {
    println!("property seed = {SEED:#018x}, cases = {CASES}");
    run_campaign(SEED, CASES);
}

#[test]
#[ignore = "longer seeded campaign; run with --ignored (TOWNSMITH_DELTA_CASES, TOWNSMITH_DELTA_SEED)"]
fn longer_seeded_campaign() {
    let seed = std::env::var("TOWNSMITH_DELTA_SEED")
        .ok()
        .and_then(|value| value.parse().ok())
        .unwrap_or(SEED ^ 0x9e37_79b9_7f4a_7c15);
    let cases = std::env::var("TOWNSMITH_DELTA_CASES")
        .ok()
        .and_then(|value| value.parse().ok())
        .unwrap_or(2_000);
    println!("property seed = {seed:#018x}, cases = {cases}");
    run_campaign(seed, cases);
}
