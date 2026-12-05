//! Deterministic content-document merge benchmark.
//!
//! Measures the two data-path steps of
//! [`core_city::content_merge::merge_content_documents`]:
//!
//! - [`discover_packs`] walks a mods directory and parses every `mod.json`.
//! - [`merge_content_documents`] resolves the load order, reads each pack's
//!   `materials.json`, `props.json`, and `rooms.json`, parses and validates
//!   every definition, and folds them into one `(kind, id)`-ordered list.
//!
//! The fixture is `N` synthetic pack directories under
//! `std::env::temp_dir()/townsmith-content-merge-bench-<pid>-<counter>` (so
//! `TMPDIR` is honoured). Each pack `p<NNNN>` declares id `bench<NNNN>:pack`,
//! namespace `bench<NNNN>`, and two fixed, unique definitions per document:
//! `bench<NNNN>:m0`/`m1`, `p0`/`p1`, and `r0`/`r1`. Six definitions per pack
//! means the 1,000-pack default merges 6,000 definitions. Generation is not
//! timed.
//!
//! Each run measures discovery and merge separately; `median_ms` is the
//! median of the per-run totals (discover + merge), so it includes document
//! parsing and load-order resolution. The merged `(kind, id)` order is folded
//! into a 64-bit FNV-1a checksum: two runs at the same `N` must agree on the
//! definitions and their order; only the timings may change.
//!
//! ```text
//! cargo run --release -p townsmith-bench --bin content_merge -- --smoke
//! cargo run --release -p townsmith-bench --bin content_merge
//! cargo run --release -p townsmith-bench --bin content_merge -- --packs 250
//! ```
//!
//! This is a core data-path benchmark. It is not a render gate and does not
//! measure applying content to a world, scripts, networking, or Godot.

use std::fs;
use std::hint::black_box;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Instant;

use core_city::content_docs::DocumentEntry;
use core_city::content_loader::discover_packs;
use core_city::content_merge::{merge_content_documents, MergeError};

/// Default pack count for a full run.
const DEFAULT_PACKS: usize = 1000;
/// Smoke pack count: a fast CI sanity check.
const SMOKE_PACKS: usize = 50;
/// Measured runs for a full run; the reported time is the median.
const MEASURED_RUNS: usize = 3;
/// Smoke uses one run so the binary stays cheap.
const SMOKE_RUNS: usize = 1;
/// Definitions written per document kind, per pack.
const ENTRIES_PER_KIND: usize = 2;
/// Highest supported pack count: directory/ID indices use four digits.
const MAX_PACKS: usize = 10_000;

/// Stable FNV-1a 64 offset basis.
const FNV_OFFSET: u64 = 0xcbf2_9ce4_8422_2325;
/// Stable FNV-1a 64 prime.
const FNV_PRIME: u64 = 0x0000_0100_0000_01b3;
/// Field separator in the checksum; no kind label or id contains it.
const CHECKSUM_SEPARATOR: u8 = 0x1f;

/// Distinguishes concurrent benchmark roots in this process.
static NEXT_ROOT: AtomicU64 = AtomicU64::new(0);

#[derive(Debug)]
struct Config {
    packs: usize,
    runs: usize,
    keep: bool,
}

/// Fixture root. Removed on drop unless `--keep` asked to leave it in place.
struct TempPackRoot {
    path: PathBuf,
    keep: bool,
}

impl TempPackRoot {
    fn create(keep: bool) -> Result<Self, Failure> {
        let unique = NEXT_ROOT.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "townsmith-content-merge-bench-{}-{unique}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).map_err(|source| Failure {
            code: "content_merge.io",
            message: format!("cannot create {}: {source}", path.display()),
        })?;
        Ok(Self { path, keep })
    }
}

impl Drop for TempPackRoot {
    fn drop(&mut self) {
        if !self.keep {
            let _ = fs::remove_dir_all(&self.path);
        }
    }
}

/// One stable diagnostic line for a failed run.
#[derive(Debug)]
struct Failure {
    code: &'static str,
    message: String,
}

impl Failure {
    fn from_merge(error: MergeError) -> Self {
        Self {
            code: error.code(),
            message: error.to_string(),
        }
    }
}

fn main() {
    if let Err(failure) = run() {
        // One line, no spaces in code, message last so it may contain spaces.
        eprintln!(
            "CONTENT_MERGE status=error code={} message={}",
            failure.code, failure.message
        );
        std::process::exit(2);
    }
}

fn run() -> Result<(), Failure> {
    let Some(config) = parse_config()? else {
        return Ok(());
    };

    let root = TempPackRoot::create(config.keep)?;
    for index in 0..config.packs {
        write_pack(&root.path, index)?;
    }

    let mut discover_samples = Vec::with_capacity(config.runs);
    let mut merge_samples = Vec::with_capacity(config.runs);
    let mut total_samples = Vec::with_capacity(config.runs);
    let mut merged_count = 0;
    let mut checksum = FNV_OFFSET;

    for _ in 0..config.runs {
        let run_start = Instant::now();

        let start = Instant::now();
        let packs = discover_packs(&root.path).map_err(|error| Failure {
            code: error.code(),
            message: error.to_string(),
        })?;
        discover_samples.push(elapsed_ms(start));

        let start = Instant::now();
        let merged = merge_content_documents(&packs).map_err(Failure::from_merge)?;
        merge_samples.push(elapsed_ms(start));

        total_samples.push(elapsed_ms(run_start));
        merged_count = merged.len();
        checksum = entries_checksum(&merged.entries);
        black_box(&packs);
        black_box(&merged);
    }

    let expected = config.packs * ENTRIES_PER_KIND * 3;
    if merged_count != expected {
        return Err(Failure {
            code: "content_merge.count_mismatch",
            message: format!("merged {merged_count} definitions, generated {expected}"),
        });
    }

    println!(
        "CONTENT_MERGE packs={} definitions={} discover_ms={:.3} merge_ms={:.3} \
         median_ms={:.3} checksum={:016x} status=ok",
        config.packs,
        merged_count,
        median(&discover_samples),
        median(&merge_samples),
        median(&total_samples),
        checksum
    );
    if config.keep {
        eprintln!("CONTENT_MERGE_FIXTURE path={}", root.path.display());
    }
    Ok(())
}

/// Write one fixture pack: manifest plus two fixed definitions per kind.
fn write_pack(root: &Path, index: usize) -> Result<(), Failure> {
    let dir = root.join(format!("p{index:04}"));
    fs::create_dir_all(&dir).map_err(|source| Failure {
        code: "content_merge.io",
        message: format!("cannot create {}: {source}", dir.display()),
    })?;

    let namespace = format!("bench{index:04}");
    let manifest = format!(
        r#"{{"format_version":1,"id":"{namespace}:pack","version":"1.0.0","namespace":"{namespace}","requires":[]}}"#
    );
    write_file(&dir, "mod.json", &manifest)?;

    let materials = (0..ENTRIES_PER_KIND)
        .map(|entry| {
            format!(
                r#"{{"id":"{namespace}:m{entry}","name_key":"content.material.m{entry}","category":"wood","density_kg_m3":700,"color":[0.5,0.4,0.2],"cost_per_litre":1.25,"tags":["bench"],"draft":false}}"#
            )
        })
        .collect::<Vec<_>>()
        .join(",");
    write_file(
        &dir,
        "materials.json",
        &format!(r#"{{"format_version":1,"materials":[{materials}]}}"#),
    )?;

    let props = (0..ENTRIES_PER_KIND)
        .map(|entry| {
            format!(
                r#"{{"id":"{namespace}:p{entry}","name_key":"content.prop.p{entry}","footprint_m":[1.0,1.0],"height_m":0.5,"cost":2.0,"allowed_rooms":[],"tags":["bench"],"draft":false}}"#
            )
        })
        .collect::<Vec<_>>()
        .join(",");
    write_file(
        &dir,
        "props.json",
        &format!(r#"{{"format_version":1,"props":[{props}]}}"#),
    )?;

    let rooms = (0..ENTRIES_PER_KIND)
        .map(|entry| {
            format!(
                r#"{{"id":"{namespace}:r{entry}","name_key":"content.room.r{entry}","category":"living","min_area_m2":4.0,"required_tags":["bench"],"draft":false}}"#
            )
        })
        .collect::<Vec<_>>()
        .join(",");
    write_file(
        &dir,
        "rooms.json",
        &format!(r#"{{"format_version":1,"rooms":[{rooms}]}}"#),
    )?;

    Ok(())
}

fn write_file(dir: &Path, name: &str, contents: &str) -> Result<(), Failure> {
    let path = dir.join(name);
    fs::write(&path, contents).map_err(|source| Failure {
        code: "content_merge.io",
        message: format!("cannot write {}: {source}", path.display()),
    })
}

fn elapsed_ms(start: Instant) -> f64 {
    start.elapsed().as_secs_f64() * 1_000.0
}

fn median(samples: &[f64]) -> f64 {
    let mut sorted = samples.to_vec();
    sorted.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    if sorted.is_empty() {
        return 0.0;
    }
    let mid = sorted.len() / 2;
    if sorted.len().is_multiple_of(2) {
        (sorted[mid - 1] + sorted[mid]) / 2.0
    } else {
        sorted[mid]
    }
}

/// FNV-1a fold of the merged `kind:id` order.
fn entries_checksum(entries: &[DocumentEntry]) -> u64 {
    let mut hash = FNV_OFFSET;
    for entry in entries {
        let mut fold = |byte: u8| {
            hash ^= u64::from(byte);
            hash = hash.wrapping_mul(FNV_PRIME);
        };
        for byte in entry.kind().as_str().bytes() {
            fold(byte);
        }
        fold(b':');
        for byte in entry.id().bytes() {
            fold(byte);
        }
        fold(CHECKSUM_SEPARATOR);
    }
    hash
}

fn parse_config() -> Result<Option<Config>, Failure> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    parse_args(&args)
}

fn parse_args(args: &[String]) -> Result<Option<Config>, Failure> {
    if args.iter().any(|arg| arg == "--help" || arg == "-h") {
        print_usage();
        return Ok(None);
    }
    validate_tokens(args)?;

    let smoke = args.iter().any(|arg| arg == "--smoke");
    let keep = args.iter().any(|arg| arg == "--keep");
    let default_packs = if smoke { SMOKE_PACKS } else { DEFAULT_PACKS };
    let packs = option(args, "--packs")?.unwrap_or(default_packs);
    if packs == 0 {
        return Err(usage("--packs must be at least 1"));
    }
    if packs > MAX_PACKS {
        return Err(usage(format!("--packs must be at most {MAX_PACKS}")));
    }

    Ok(Some(Config {
        packs,
        runs: if smoke { SMOKE_RUNS } else { MEASURED_RUNS },
        keep,
    }))
}

/// Reject tokens that are neither a known flag nor the value of `--packs`.
fn validate_tokens(args: &[String]) -> Result<(), Failure> {
    let mut index = 0;
    while let Some(arg) = args.get(index) {
        match arg.as_str() {
            "--smoke" | "--keep" => index += 1,
            "--packs" => index += 2,
            _ if arg.starts_with("--") => {
                return Err(usage(format!("unknown option {arg}")));
            }
            _ => return Err(usage(format!("unexpected argument {arg}"))),
        }
    }
    Ok(())
}

fn option(args: &[String], name: &str) -> Result<Option<usize>, Failure> {
    let Some(index) = args.iter().position(|arg| arg == name) else {
        return Ok(None);
    };
    let raw = args
        .get(index + 1)
        .ok_or_else(|| usage(format!("{name} needs a value")))?;
    let value = raw.parse::<usize>().map_err(|_| {
        usage(format!(
            "{name} value {raw:?} is not a non-negative integer"
        ))
    })?;
    Ok(Some(value))
}

fn usage(message: impl Into<String>) -> Failure {
    Failure {
        code: "content_merge.usage",
        message: message.into(),
    }
}

fn print_usage() {
    println!("usage: content_merge [--smoke] [--packs N] [--keep]");
    println!("  default: {DEFAULT_PACKS} packs, {MEASURED_RUNS} runs");
    println!("  smoke:   {SMOKE_PACKS} packs, {SMOKE_RUNS} run");
    println!("  --keep leaves the generated pack fixture in place");
    println!(
        "  prints one CONTENT_MERGE line with median discover/merge/total ms and an order checksum"
    );
}

#[cfg(test)]
mod tests {
    use super::{
        entries_checksum, median, parse_args, write_pack, TempPackRoot, DEFAULT_PACKS,
        ENTRIES_PER_KIND, SMOKE_PACKS, SMOKE_RUNS,
    };
    use core_city::content_docs::DocumentEntry;
    use core_city::content_loader::discover_packs;
    use core_city::content_merge::merge_content_documents;

    fn args(values: &[&str]) -> Vec<String> {
        values.iter().map(|value| (*value).to_string()).collect()
    }

    #[test]
    fn parse_args_rejects_stray_positionals() {
        let failure = parse_args(&args(&["--smoke", "stray"])).expect_err("stray positional");
        assert_eq!(failure.code, "content_merge.usage");
        assert!(failure.message.contains("stray"), "{}", failure.message);

        let failure = parse_args(&args(&["--packs", "2", "stray"])).expect_err("stray value");
        assert_eq!(failure.code, "content_merge.usage");

        let config = parse_args(&args(&["--keep", "--packs", "2"]))
            .expect("valid args")
            .expect("run");
        assert_eq!((config.packs, config.keep), (2, true));
    }

    /// Stable JSON projection of the merged entries for equality checks.
    fn entries_json(entries: &[DocumentEntry]) -> String {
        let values: Vec<serde_json::Value> = entries
            .iter()
            .map(|entry| match entry {
                DocumentEntry::Material(definition) => {
                    serde_json::json!({"kind": "material", "definition": definition})
                }
                DocumentEntry::Prop(definition) => {
                    serde_json::json!({"kind": "prop", "definition": definition})
                }
                DocumentEntry::Room(definition) => {
                    serde_json::json!({"kind": "room", "definition": definition})
                }
                DocumentEntry::Recipe(definition) => {
                    serde_json::json!({"kind": "recipe", "definition": definition})
                }
                DocumentEntry::Building(definition) => {
                    serde_json::json!({"kind": "building", "definition": definition})
                }
                DocumentEntry::Tech(definition) => {
                    serde_json::json!({"kind": "tech", "definition": definition})
                }
            })
            .collect();
        serde_json::to_string(&values).expect("json")
    }

    #[test]
    fn eight_pack_fixture_merges_counts_and_is_deterministic() {
        let root = TempPackRoot::create(false).expect("temp root");
        for index in 0..8 {
            if let Err(failure) = write_pack(&root.path, index) {
                panic!(
                    "fixture write failed ({}): {}",
                    failure.code, failure.message
                );
            }
        }

        let packs = discover_packs(&root.path).expect("discovery");
        assert_eq!(packs.len(), 8);

        let first = merge_content_documents(&packs).expect("first merge");
        let second = merge_content_documents(&packs).expect("second merge");

        assert_eq!(first.len(), 8 * ENTRIES_PER_KIND * 3);
        assert_eq!(first.materials().count(), 8 * ENTRIES_PER_KIND);
        assert_eq!(first.props().count(), 8 * ENTRIES_PER_KIND);
        assert_eq!(first.rooms().count(), 8 * ENTRIES_PER_KIND);
        assert_eq!(first.order.len(), 8);

        // Two merges of the same fixture must match exactly, including JSON
        // and the order checksum.
        assert_eq!(first.entries, second.entries);
        assert_eq!(entries_json(&first.entries), entries_json(&second.entries));
        assert_eq!(
            entries_checksum(&first.entries),
            entries_checksum(&second.entries)
        );
        assert_ne!(entries_checksum(&first.entries), 0);

        // The checksum folds `(kind, id)` order, so a shorter merge differs.
        let subset = merge_content_documents(&packs[..1]).expect("subset merge");
        assert_ne!(
            entries_checksum(&subset.entries),
            entries_checksum(&first.entries)
        );
    }

    #[test]
    fn median_and_defaults_are_stable() {
        assert_eq!(median(&[3.0]), 3.0);
        assert_eq!(median(&[1.0, 3.0, 2.0]), 2.0);
        assert_eq!(median(&[1.0, 4.0, 2.0, 3.0]), 2.5);
        assert_eq!(median(&[]), 0.0);
        assert_eq!(DEFAULT_PACKS, 1000);
        assert_eq!(SMOKE_PACKS, 50);
        assert_eq!(SMOKE_RUNS, 1);
        assert_eq!(ENTRIES_PER_KIND, 2);
    }
}
