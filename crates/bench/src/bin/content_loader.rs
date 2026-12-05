//! Deterministic content-loader scale benchmark.
//!
//! Measures the two loader-v1 steps from
//! [`core_city::content_loader`]: [`discover_packs`] walks a mods directory and
//! parses every manifest, and [`resolve_load_order`] turns the declared
//! requirements into a stable topological order.
//!
//! The fixture is `N` synthetic pack directories under
//! `std::env::temp_dir()/townsmith-content-bench-<pid>-<counter>`. Each pack
//! has a valid `mod.json` (`format_version: 1`), a unique ID
//! `ns000000:pack_000000`, a unique namespace `ns000000`, and a single
//! requirement on the previous pack.
//! The linear `requires` chain makes `resolve_load_order` walk the dependents
//! one pack at a time instead of finishing in one ready-set drain.
//!
//! IDs use `_` rather than `-` because the loader's mod-ID grammar is
//! `^[a-z0-9_]+(:[a-z0-9_]+)?$`; only the directory names use `pack-000000`.
//!
//! Generation is not timed. Discovery and resolution are measured separately
//! over 3 runs, and the reported value is the median in milliseconds. The
//! resolved order is folded into a 64-bit FNV-1a checksum so two runs at the
//! same `N` can be diffed: only the timings may change.
//!
//! ```text
//! cargo run --release -p townsmith-bench --bin content_loader -- --smoke
//! cargo run --release -p townsmith-bench --bin content_loader -- --packs 1000
//! ```
//!
//! This is a data-structure benchmark for loader scaling. It is not a render
//! gate and does not measure content merging, scripts, or Godot.

use std::fs;
use std::hint::black_box;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Instant;

use core_city::content_loader::{discover_packs, resolve_load_order, LoadError};
use serde_json::json;

/// Default pack count for a full run.
const DEFAULT_PACKS: usize = 1000;
/// Smoke pack count: a fast CI sanity check.
const SMOKE_PACKS: usize = 50;
/// Measured runs for a full run; the reported time is the median.
const MEASURED_RUNS: usize = 3;
/// Smoke uses one run so the binary stays cheap.
const SMOKE_RUNS: usize = 1;
/// Highest supported pack count: directory/ID indices use six digits.
const MAX_PACKS: usize = 1_000_000;

/// Stable FNV-1a 64 offset basis.
const FNV_OFFSET: u64 = 0xcbf2_9ce4_8422_2325;
/// Stable FNV-1a 64 prime.
const FNV_PRIME: u64 = 0x0000_0100_0000_01b3;

/// Distinguishes concurrent benchmark roots in this process.
static NEXT_ROOT: AtomicU64 = AtomicU64::new(0);

#[derive(Debug)]
struct Config {
    packs: usize,
    runs: usize,
}

/// Removal guard: the fixture is cleaned up on success and on error.
struct TempPackRoot {
    path: PathBuf,
}

impl TempPackRoot {
    fn create() -> Result<Self, Failure> {
        let unique = NEXT_ROOT.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "townsmith-content-bench-{}-{unique}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&path);
        fs::create_dir_all(&path).map_err(|source| Failure {
            code: "content.io",
            message: format!("cannot create {}: {source}", path.display()),
        })?;
        Ok(Self { path })
    }
}

impl Drop for TempPackRoot {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.path);
    }
}

/// One stable diagnostic line for a failed run.
#[derive(Debug)]
struct Failure {
    code: &'static str,
    message: String,
}

impl Failure {
    fn from_load(error: LoadError) -> Self {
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
            "CONTENT_LOADER status=error code={} message={}",
            failure.code, failure.message
        );
        std::process::exit(2);
    }
}

fn run() -> Result<(), Failure> {
    let Some(config) = parse_config()? else {
        return Ok(());
    };

    let root = TempPackRoot::create()?;
    for index in 0..config.packs {
        write_pack(&root.path, index)?;
    }

    let mut discover_samples = Vec::with_capacity(config.runs);
    let mut resolve_samples = Vec::with_capacity(config.runs);
    let mut resolved: Vec<String> = Vec::new();

    for _ in 0..config.runs {
        let start = Instant::now();
        let packs = discover_packs(&root.path).map_err(Failure::from_load)?;
        discover_samples.push(elapsed_ms(start));

        let start = Instant::now();
        resolved = resolve_load_order(&packs).map_err(Failure::from_load)?;
        resolve_samples.push(elapsed_ms(start));

        black_box(&packs);
    }

    if resolved.len() != config.packs {
        return Err(Failure {
            code: "content.order_mismatch",
            message: format!(
                "resolved {} packs, generated {}",
                resolved.len(),
                config.packs
            ),
        });
    }

    println!(
        "CONTENT_LOADER packs={} discover_ms={:.3} resolve_ms={:.3} \
         order_checksum={:016x} status=ok",
        config.packs,
        median(&discover_samples),
        median(&resolve_samples),
        order_checksum(&resolved)
    );
    Ok(())
}

/// Write one fixture pack: unique namespace, unique ID, linear requirement.
fn write_pack(root: &Path, index: usize) -> Result<(), Failure> {
    let dir = root.join(format!("pack-{index:06}"));
    fs::create_dir_all(&dir).map_err(|source| Failure {
        code: "content.io",
        message: format!("cannot create {}: {source}", dir.display()),
    })?;

    let id = format!("ns{index:06}:pack_{index:06}");
    let requires = if index == 0 {
        Vec::new()
    } else {
        vec![format!("ns{:06}:pack_{:06}", index - 1, index - 1)]
    };
    let manifest = json!({
        "format_version": 1,
        "id": id,
        "version": "1.0.0",
        "requires": requires,
    });

    fs::write(dir.join("mod.json"), manifest.to_string()).map_err(|source| Failure {
        code: "content.io",
        message: format!("cannot write manifest in {}: {source}", dir.display()),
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

/// FNV-1a fold of the resolved IDs, separated by a byte no ID can contain.
fn order_checksum(order: &[String]) -> u64 {
    let mut hash = FNV_OFFSET;
    for id in order {
        for byte in id.bytes().chain(std::iter::once(0x1f)) {
            hash ^= u64::from(byte);
            hash = hash.wrapping_mul(FNV_PRIME);
        }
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
    }))
}

/// Reject tokens that are neither a known flag nor the value of `--packs`.
fn validate_tokens(args: &[String]) -> Result<(), Failure> {
    let mut index = 0;
    while let Some(arg) = args.get(index) {
        match arg.as_str() {
            "--smoke" => index += 1,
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
        code: "content.usage",
        message: message.into(),
    }
}

fn print_usage() {
    println!("usage: content_loader [--smoke] [--packs N]");
    println!("  default: {DEFAULT_PACKS} packs, {MEASURED_RUNS} runs");
    println!("  smoke:   {SMOKE_PACKS} packs, {SMOKE_RUNS} run");
    println!(
        "  prints one CONTENT_LOADER line with median discover/resolve ms and an order checksum"
    );
}

#[cfg(test)]
mod tests {
    use super::{
        order_checksum, parse_args, write_pack, TempPackRoot, DEFAULT_PACKS, MAX_PACKS,
        SMOKE_PACKS, SMOKE_RUNS,
    };
    use core_city::content_loader::discover_packs;
    use core_city::content_loader::resolve_load_order;
    use std::fs;

    fn args(values: &[&str]) -> Vec<String> {
        values.iter().map(|value| (*value).to_string()).collect()
    }

    #[test]
    fn concurrent_temp_roots_do_not_share_a_directory() {
        let first = TempPackRoot::create().expect("first root");
        let marker = first.path.join("marker");
        fs::write(&marker, b"alive").expect("marker");

        let second = TempPackRoot::create().expect("second root");
        assert_ne!(first.path, second.path);
        assert!(
            marker.is_file(),
            "creating a second root removed the first root's files"
        );
    }

    #[test]
    fn parse_args_rejects_stray_positionals() {
        let failure = parse_args(&args(&["--smoke", "stray"])).expect_err("stray positional");
        assert_eq!(failure.code, "content.usage");
        assert!(failure.message.contains("stray"), "{}", failure.message);

        let failure = parse_args(&args(&["--packs", "2", "stray"])).expect_err("stray value");
        assert_eq!(failure.code, "content.usage");

        let config = parse_args(&args(&["--packs", "2"]))
            .expect("valid args")
            .expect("run");
        assert_eq!(config.packs, 2);
    }

    #[test]
    fn max_packs_exactly_fills_the_six_digit_index_space() {
        let last_index = MAX_PACKS - 1;
        assert_eq!(
            format!("ns{last_index:06}:pack_{last_index:06}"),
            "ns999999:pack_999999"
        );

        let Err(failure) = parse_args(&args(&["--packs", "1000001"])) else {
            panic!("packs above the cap must be rejected");
        };
        assert_eq!(failure.code, "content.usage");
    }

    #[test]
    fn fixture_manifests_discover_and_resolve_in_chain_order() {
        let root = TempPackRoot::create().expect("temp root");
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
        let order = resolve_load_order(&packs).expect("linear chain resolves");
        assert_eq!(order.len(), 8);
        assert_eq!(order[0], "ns000000:pack_000000");
        assert_eq!(order[7], "ns000007:pack_000007");
    }

    #[test]
    fn checksum_is_stable_and_order_sensitive() {
        let forward = vec!["alpha:a".to_owned(), "beta:b".to_owned()];
        let reversed = vec!["beta:b".to_owned(), "alpha:a".to_owned()];
        assert_eq!(order_checksum(&forward), order_checksum(&forward));
        assert_ne!(order_checksum(&forward), order_checksum(&reversed));
        assert_eq!(order_checksum(&[]), super::FNV_OFFSET);
    }

    #[test]
    fn defaults_are_sized_for_scale_and_smoke() {
        assert_eq!(DEFAULT_PACKS, 1000);
        assert_eq!(SMOKE_PACKS, 50);
        assert_eq!(SMOKE_RUNS, 1);
    }
}
