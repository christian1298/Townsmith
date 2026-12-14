#![forbid(unsafe_code)]

//! Deterministic long-session city soak harness.
//!
//! Advances a fixed-seed mid city (the `city_loop` fixture) for a configurable
//! simulated duration, ticking construction, industry, population, and the
//! treasury. Every `--checkpoint-days` game days it writes the composed core
//! stores to a temp file, renames it atomically, reloads it, and checks that the
//! reloaded state hashes identically to the in-memory state. The report records
//! the process RSS (Linux `/proc/self/status`), tick count, per-checkpoint
//! checksums, and any construction site that failed to advance across a whole
//! simulated day.
//!
//! This is a core harness, not the Godot world save or the server save path: it
//! catches core-store serialization drift, composite save/load failures, and
//! gross leaks over long simulated sessions. No wall-clock sleeps are used; the
//! clock advances only through simulated ticks.

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::time::Instant;

use core_city::{
    CityRuntime, ConstructionStore, Economy, FlowFieldCache, Home, IndustryKind, IndustryStore,
    Placement, PlacementPlan, PlacementRequest, PlacementStore, RoadGraph, RoadSegment, RoadStore,
    UtilityConsumer, UtilityKind, UtilityStore, Workplace, MAX_LOAN,
};

/// Fixed fixture seed, matching the city-loop mid scenario.
const SEED: u64 = 2026;
/// Full-mode simulated duration.
const DEFAULT_DAYS: u64 = 30;
/// `--smoke` simulated duration.
const SMOKE_DAYS: u64 = 1;
/// Default simulation step.
const DEFAULT_STEP_SECONDS: f64 = 300.0;
/// Default save/load interval in game days.
const DEFAULT_CHECKPOINT_DAYS: u64 = 5;
/// Hard cap on a soak duration: ten game years.
const MAX_DAYS: u64 = 3_650;
/// Hard cap on repeated runs in one invocation.
const MAX_RUNS: u64 = 100;
/// Fail only on gross RSS growth; a real leak will far exceed this.
const MAX_RSS_GROWTH_X: f64 = 10.0;
const SECONDS_PER_DAY: f64 = 86_400.0;

// The mid city-loop fixture (`SCENARIOS[1]`).
const HOUSES: u64 = 50;
const WORKPLACES: u64 = 5;
const INDUSTRY_COUNT: u64 = 10;
const CAPACITY_PER_HOUSE: u32 = 10;
const JOBS_PER_HOUSE: u32 = 10;
const JOBS_PER_WORKPLACE: u32 = 80;
const SOLID_VOXELS: u64 = 10_000;
const CREW_CAPACITY: u16 = 8;
const MATERIALS_STOCK: u64 = 10_000_000;
const CONSTRUCTION_COST_PER_BUILDING: f64 = 3_000.0;
const RECOVERY_TAX_PER_RESIDENT: f64 = 20.0;
const RECOVERY_TAX_PER_JOB: f64 = 4.0;
const RECOVERY_DAY: f64 = 15.0;
const MOVE_IN_PER_SECOND: f32 = 5.0;

/// Parsed `soak` arguments.
#[derive(Debug, Clone, PartialEq, Eq)]
struct Cli {
    days: u64,
    step_micros: u64,
    checkpoint_days: u64,
    runs: u64,
    smoke: bool,
    keep: bool,
    save_dir: Option<PathBuf>,
    report: Option<PathBuf>,
}

impl Default for Cli {
    fn default() -> Self {
        Self {
            days: DEFAULT_DAYS,
            step_micros: seconds_to_micros(DEFAULT_STEP_SECONDS),
            checkpoint_days: DEFAULT_CHECKPOINT_DAYS,
            runs: 1,
            smoke: false,
            keep: false,
            save_dir: None,
            report: None,
        }
    }
}

impl Cli {
    /// The step in seconds, reconstructed from the exact integer micros.
    fn step(&self) -> f64 {
        self.step_micros as f64 / 1_000_000.0
    }

    fn validate(self) -> Result<Self, String> {
        if !(1..=MAX_DAYS).contains(&self.days) {
            return Err(format!("--days must be 1..={MAX_DAYS}, got {}", self.days));
        }
        let step = self.step();
        if !step.is_finite() || step <= 0.0 || step > core_city::MAX_POPULATION_TICK_SECONDS {
            return Err(format!(
                "--step must be within 0..={} seconds, got {step}",
                core_city::MAX_POPULATION_TICK_SECONDS
            ));
        }
        if self.checkpoint_days == 0 || self.checkpoint_days > self.days {
            return Err(format!(
                "--checkpoint-days must be 1..={}, got {}",
                self.days, self.checkpoint_days
            ));
        }
        if !(1..=MAX_RUNS).contains(&self.runs) {
            return Err(format!("--runs must be 1..={MAX_RUNS}, got {}", self.runs));
        }
        Ok(self)
    }
}

fn usage() -> String {
    format!(
        "usage: soak [--days 1..={MAX_DAYS}] [--step SECONDS] \
         [--checkpoint-days N] [--runs 1..={MAX_RUNS}] [--save-dir DIR] \
         [--report PATH] [--keep] [--smoke]\n\
         --smoke runs {SMOKE_DAYS} game day(s) with a forced final checkpoint."
    )
}

/// Parse the CLI, rejecting unknown flags and malformed values with exit 2.
/// Supports both `--flag value` and `--flag=value`.
fn parse_args(arguments: &[String]) -> Result<Cli, String> {
    let mut cli = Cli::default();
    let mut days_given = false;
    let mut index = 0;
    while index < arguments.len() {
        let argument = &arguments[index];
        index += 1;
        let (flag, inline) = match argument.split_once('=') {
            Some((flag, value)) if flag.starts_with("--") => (flag, Some(value)),
            _ => (argument.as_str(), None),
        };
        match flag {
            "--days" => {
                let raw = take_value(arguments, &mut index, flag, inline)?;
                cli.days = parse_u64(flag, &raw)?;
                days_given = true;
            }
            "--step" => {
                let raw = take_value(arguments, &mut index, flag, inline)?;
                cli.step_micros = seconds_to_micros(parse_step(flag, &raw)?);
            }
            "--checkpoint-days" => {
                let raw = take_value(arguments, &mut index, flag, inline)?;
                cli.checkpoint_days = parse_u64(flag, &raw)?;
            }
            "--runs" => {
                let raw = take_value(arguments, &mut index, flag, inline)?;
                cli.runs = parse_u64(flag, &raw)?;
            }
            "--save-dir" => {
                let raw = take_value(arguments, &mut index, flag, inline)?;
                cli.save_dir = Some(PathBuf::from(raw));
            }
            "--report" => {
                let raw = take_value(arguments, &mut index, flag, inline)?;
                cli.report = Some(PathBuf::from(raw));
            }
            "--keep" => {
                if inline.is_some() {
                    return Err("--keep does not take a value".to_string());
                }
                cli.keep = true;
            }
            "--smoke" => {
                if inline.is_some() {
                    return Err("--smoke does not take a value".to_string());
                }
                cli.smoke = true;
            }
            other => return Err(format!("unknown argument `{other}`")),
        }
    }
    if cli.smoke && !days_given {
        cli.days = SMOKE_DAYS;
        if cli.checkpoint_days > cli.days {
            cli.checkpoint_days = cli.days;
        }
    }
    cli.validate()
}

fn take_value(
    arguments: &[String],
    index: &mut usize,
    flag: &str,
    inline: Option<&str>,
) -> Result<String, String> {
    if let Some(value) = inline {
        return Ok(value.to_string());
    }
    let value = arguments
        .get(*index)
        .ok_or_else(|| format!("{flag} requires a value"))?;
    *index += 1;
    Ok(value.clone())
}

fn parse_u64(flag: &str, raw: &str) -> Result<u64, String> {
    raw.parse::<u64>()
        .map_err(|_| format!("{flag} expects a non-negative integer, got `{raw}`"))
}

fn parse_step(flag: &str, raw: &str) -> Result<f64, String> {
    raw.parse::<f64>()
        .map_err(|_| format!("{flag} expects a number, got `{raw}`"))
}

/// Round to whole microseconds so the step survives parse/compare unchanged.
fn seconds_to_micros(seconds: f64) -> u64 {
    (seconds * 1_000_000.0).round() as u64
}

fn main() {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let cli = match parse_args(&arguments) {
        Ok(cli) => cli,
        Err(error) => {
            eprintln!("{error}\n{}", usage());
            std::process::exit(2);
        }
    };
    match run(&cli) {
        Ok(report) => {
            if let Some(path) = &cli.report {
                if let Err(error) = write_report(path, &report) {
                    eprintln!("SOAK status=failed error={error}");
                    std::process::exit(1);
                }
            }
            let marker = report["marker"].as_str().unwrap_or("SOAK status=failed");
            println!("{marker}");
            if cli.report.is_none() {
                println!(
                    "{}",
                    serde_json::to_string_pretty(&report).expect("report json")
                );
            }
            if report["status"] != "ok" {
                std::process::exit(1);
            }
        }
        Err(error) => {
            eprintln!("SOAK status=failed error={error}");
            std::process::exit(1);
        }
    }
}

fn write_report(path: &Path, report: &serde_json::Value) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)
                .map_err(|error| format!("create {}: {error}", parent.display()))?;
        }
    }
    let encoded = serde_json::to_string_pretty(report).map_err(|error| error.to_string())?;
    fs::write(path, encoded).map_err(|error| format!("write {}: {error}", path.display()))
}

/// One checkpoint's post-load checksum.
#[derive(Debug, Clone, serde::Serialize)]
struct Checkpoint {
    day: u64,
    checksum: String,
}

/// One full soak run.
#[derive(Debug, Clone, serde::Serialize)]
struct RunReport {
    days: u64,
    step_seconds: f64,
    checkpoint_days: u64,
    ticks: u64,
    checkpoints: u64,
    drift: u64,
    save_failures: u64,
    stalled: u64,
    rss_start_mb: Option<u64>,
    rss_end_mb: Option<u64>,
    rss_growth_x: Option<f64>,
    tmp_residue: u64,
    final_checksum: String,
    population: u64,
    employed: u64,
    completed_buildings: u64,
    construction_sites: u64,
    checksum_trace: Vec<Checkpoint>,
    elapsed_ms: f64,
    status: &'static str,
}

/// Round every float to three decimals before hashing. `Economy` stores f64
/// values that JSON can reload with a last-bit difference; the drift gate is
/// about real state changes, not that representation noise.
fn normalize_json(value: &mut serde_json::Value) {
    match value {
        serde_json::Value::Number(number) => {
            if let Some(raw) = number.as_f64() {
                let rounded = (raw * 1000.0).round() / 1000.0;
                if let Some(replacement) = serde_json::Number::from_f64(rounded) {
                    *number = replacement;
                }
            }
        }
        serde_json::Value::Array(items) => {
            for item in items {
                normalize_json(item);
            }
        }
        serde_json::Value::Object(map) => {
            for item in map.values_mut() {
                normalize_json(item);
            }
        }
        _ => {}
    }
}

fn run(cli: &Cli) -> Result<serde_json::Value, String> {
    let save_dir = cli.save_dir.clone().unwrap_or_else(default_save_dir);
    let owns_dir = cli.save_dir.is_none();
    fs::create_dir_all(&save_dir)
        .map_err(|error| format!("create {}: {error}", save_dir.display()))?;

    let mut run_checksums: Vec<String> = Vec::new();
    let mut reports: Vec<RunReport> = Vec::new();
    for _ in 0..cli.runs {
        let report = run_once(cli, &save_dir)?;
        run_checksums.push(report.final_checksum.clone());
        reports.push(report);
    }

    if !cli.keep {
        let _ = fs::remove_file(save_dir.join("soak_checkpoint.json"));
        if owns_dir {
            let _ = fs::remove_dir(&save_dir);
        }
    }

    let deterministic = match run_checksums.first() {
        Some(first) => run_checksums.iter().all(|checksum| checksum == first),
        None => false,
    };
    let all_ok = reports.iter().all(|report| report.status == "ok");
    let status = if deterministic && all_ok {
        "ok"
    } else {
        "failed"
    };
    let last = reports
        .last()
        .cloned()
        .ok_or_else(|| "no runs completed".to_string())?;
    let marker = format_marker(&last, status);
    Ok(serde_json::json!({
        "scene": "soak",
        "seed": SEED,
        "mode": if cli.smoke { "smoke" } else { "full" },
        "runs": cli.runs,
        "deterministic": deterministic,
        "run_checksums": run_checksums,
        "status": status,
        "marker": marker,
        "run": last,
    }))
}

fn default_save_dir() -> PathBuf {
    std::env::temp_dir().join(format!("townsmith_soak_{}", std::process::id()))
}

fn run_once(cli: &Cli, save_dir: &Path) -> Result<RunReport, String> {
    let start = Instant::now();
    let mut city = City::build()?;
    let step = cli.step();
    let ticks_per_day = (SECONDS_PER_DAY / step).ceil() as u64;
    let total_ticks = cli.days.saturating_mul(ticks_per_day);
    let rss_start_mb = read_rss_mb();
    let checkpoint_path = save_dir.join("soak_checkpoint.json");

    let mut tick = 0_u64;
    let mut day = 0_u64;
    let mut checkpoints = 0_u64;
    let mut drift = 0_u64;
    let mut save_failures = 0_u64;
    let mut trace: Vec<Checkpoint> = Vec::new();
    let mut stalled: BTreeSet<u64> = BTreeSet::new();
    let mut previous_progress: BTreeMap<u64, f32> = BTreeMap::new();

    while tick < total_ticks {
        city.tick(step)?;
        tick += 1;
        if !tick.is_multiple_of(ticks_per_day) {
            continue;
        }
        day += 1;

        let mut current_progress = BTreeMap::new();
        for (&id, site) in &city.construction.sites {
            if site.is_complete() {
                continue;
            }
            let progress = site.progress();
            if let Some(previous) = previous_progress.get(&id) {
                if progress <= *previous {
                    stalled.insert(id);
                }
            }
            current_progress.insert(id, progress);
        }
        previous_progress = current_progress;

        if day.is_multiple_of(cli.checkpoint_days) || day == cli.days {
            checkpoints += 1;
            let before = city.checksum();
            match checkpoint(&mut city, &checkpoint_path) {
                Ok(after) => {
                    if after != before {
                        drift += 1;
                        eprintln!(
                            "soak: checksum drift at day {day}: {before:016x} -> {after:016x}"
                        );
                    }
                    trace.push(Checkpoint {
                        day,
                        checksum: format!("{after:016x}"),
                    });
                }
                Err(error) => {
                    save_failures += 1;
                    eprintln!("soak: checkpoint at day {day} failed: {error}");
                }
            }
        }
    }

    let rss_end_mb = read_rss_mb();
    let rss_growth_x = match (rss_start_mb, rss_end_mb) {
        (Some(start), Some(end)) if start > 0 => Some(round2(end as f64 / start as f64)),
        _ => None,
    };
    let tmp_residue = count_tmp(save_dir);
    let rss_ok = rss_growth_x.is_none_or(|growth| growth <= MAX_RSS_GROWTH_X);
    let ok = drift == 0
        && save_failures == 0
        && tmp_residue == 0
        && rss_ok
        && checkpoints > 0
        && day == cli.days;

    Ok(RunReport {
        days: cli.days,
        step_seconds: step,
        checkpoint_days: cli.checkpoint_days,
        ticks: total_ticks,
        checkpoints,
        drift,
        save_failures,
        stalled: stalled.len() as u64,
        rss_start_mb,
        rss_end_mb,
        rss_growth_x,
        tmp_residue,
        final_checksum: format!("{:016x}", city.checksum()),
        population: city.runtime.population(),
        employed: city.runtime.workers(),
        completed_buildings: city
            .construction
            .sites
            .values()
            .filter(|site| site.is_complete())
            .count() as u64,
        construction_sites: city.construction.site_count() as u64,
        checksum_trace: trace,
        elapsed_ms: round2(start.elapsed().as_secs_f64() * 1000.0),
        status: if ok { "ok" } else { "failed" },
    })
}

fn format_marker(run: &RunReport, status: &str) -> String {
    fn opt_rss(value: Option<u64>) -> String {
        value.map_or_else(|| "na".to_string(), |mb| mb.to_string())
    }
    format!(
        "SOAK days={} ticks={} rss_start_mb={} rss_end_mb={} drift={} status={status}",
        run.days,
        run.ticks,
        opt_rss(run.rss_start_mb),
        opt_rss(run.rss_end_mb),
        run.drift,
    )
}

fn round2(value: f64) -> f64 {
    (value * 100.0).round() / 100.0
}

/// Write the composed stores to a temp file, rename atomically, then reload them
/// into `city`. Returns the post-load checksum.
fn checkpoint(city: &mut City, path: &Path) -> Result<u64, String> {
    let tmp = tmp_path(path);
    let value = city.to_value();
    let encoded = serde_json::to_string(&value).map_err(|error| error.to_string())?;
    fs::write(&tmp, encoded).map_err(|error| format!("write {}: {error}", tmp.display()))?;
    if let Err(error) = fs::rename(&tmp, path) {
        let _ = fs::remove_file(&tmp);
        return Err(format!("rename {}: {error}", path.display()));
    }
    city.load_into(path)?;
    Ok(city.checksum())
}

fn tmp_path(path: &Path) -> PathBuf {
    let mut name = path.as_os_str().to_os_string();
    name.push(".tmp");
    PathBuf::from(name)
}

/// Count leftover `*.tmp` files in the checkpoint directory.
fn count_tmp(dir: &Path) -> u64 {
    let Ok(entries) = fs::read_dir(dir) else {
        return 0;
    };
    entries
        .filter_map(Result::ok)
        .filter(|entry| entry.path().extension().is_some_and(|ext| ext == "tmp"))
        .count() as u64
}

/// Read this process's resident set size in MiB from `/proc/self/status`.
///
/// Returns `None` when the file is unavailable (non-Linux) or malformed.
fn read_rss_mb() -> Option<u64> {
    let status = fs::read_to_string("/proc/self/status").ok()?;
    for line in status.lines() {
        if let Some(rest) = line.strip_prefix("VmRSS:") {
            let kb = rest.split_whitespace().next()?.parse::<u64>().ok()?;
            return Some(kb / 1024);
        }
    }
    None
}

struct City {
    placements: PlacementStore,
    construction: ConstructionStore,
    runtime: CityRuntime,
    economy: Economy,
    industry: IndustryStore,
    utilities: UtilityStore,
    roads: RoadStore,
    traffic: RoadGraph,
    flow_cache: FlowFieldCache,
    water_ids: BTreeSet<u64>,
    power_ids: BTreeSet<u64>,
    flow_capacity: usize,
}

impl City {
    fn build() -> Result<Self, String> {
        let mut placements = PlacementStore::new(SEED);
        let mut construction = ConstructionStore::new(CREW_CAPACITY, MATERIALS_STOCK);

        for index in 0..HOUSES {
            let id = index + 1;
            let x = 128.0 + (index % 10) as f32 * 20.0;
            let z = 128.0 + (index / 10) as f32 * 20.0;
            let request = PlacementRequest {
                blueprint_id: "local:city_loop_house".to_string(),
                blueprint_hash: "blake3:city-loop".to_string(),
                blueprint_path: "/city_loop/house.tsbp".to_string(),
                name: "City Loop House".to_string(),
                bounds_m: [8.0, 6.0, 8.0],
                center_x: x,
                center_z: z,
                rotation_deg: 0,
                material_cost: CONSTRUCTION_COST_PER_BUILDING,
                resident_capacity: CAPACITY_PER_HOUSE,
                job_slots: if index < INDUSTRY_COUNT {
                    JOBS_PER_HOUSE
                } else {
                    0
                },
                solid_voxels: SOLID_VOXELS,
                structure: None,
            };
            let plan = PlacementPlan {
                center: [x, 40.0, z],
                rotation_deg: 0,
                footprint_m: [8.0, 8.0],
                foundation_m: 0.0,
            };
            placements
                .placements
                .push(Placement::from_request(id, &request, plan));
            construction
                .add_site(id, SOLID_VOXELS)
                .map_err(|error| error.to_string())?;
        }
        for index in 0..WORKPLACES {
            let id = HOUSES + index + 1;
            let x = 116.0;
            let z = 128.0 + index as f32 * 20.0;
            let request = PlacementRequest {
                blueprint_id: "local:city_loop_workshop".to_string(),
                blueprint_hash: "blake3:city-loop".to_string(),
                blueprint_path: "/city_loop/workshop.tsbp".to_string(),
                name: "City Loop Workshop".to_string(),
                bounds_m: [12.0, 8.0, 12.0],
                center_x: x,
                center_z: z,
                rotation_deg: 0,
                material_cost: CONSTRUCTION_COST_PER_BUILDING,
                resident_capacity: 0,
                job_slots: JOBS_PER_WORKPLACE,
                solid_voxels: SOLID_VOXELS,
                structure: None,
            };
            let plan = PlacementPlan {
                center: [x, 40.0, z],
                rotation_deg: 0,
                footprint_m: [12.0, 12.0],
                foundation_m: 0.0,
            };
            placements
                .placements
                .push(Placement::from_request(id, &request, plan));
            construction
                .add_site(id, SOLID_VOXELS)
                .map_err(|error| error.to_string())?;
        }
        placements.next_id = HOUSES + WORKPLACES + 1;

        let rows = HOUSES.div_ceil(10);
        let mut roads = RoadStore::new(SEED);
        roads.roads.push(RoadSegment {
            id: 1,
            start: [120, 118],
            end: [120, 128 + (rows as i32 - 1) * 20 + 10],
            width_m: 8,
            one_way: false,
            tier: core_city::RoadTier::Dirt,
        });
        for index in 0..rows {
            roads.roads.push(RoadSegment {
                id: index + 2,
                start: [120, 118 + index as i32 * 20],
                end: [318, 118 + index as i32 * 20],
                width_m: 8,
                one_way: false,
                tier: core_city::RoadTier::Dirt,
            });
        }
        roads.next_id = rows + 2;
        roads.validate_loaded().map_err(|error| error.to_string())?;
        let traffic = RoadGraph::build(&roads.roads).map_err(|error| error.to_string())?;

        let mut industry = IndustryStore::new(SEED);
        for index in 0..INDUSTRY_COUNT {
            let kind = match index % 10 {
                0..=3 => IndustryKind::Farm,
                4..=6 => IndustryKind::Lumberjack,
                _ => IndustryKind::Hunt,
            };
            industry
                .add_site(index + 1, kind)
                .map_err(|error| error.to_string())?;
        }

        let water_ids = even_ids(HOUSES, (HOUSES / 25).max(2));
        let power_ids = even_ids(HOUSES, (HOUSES / 20).max(3));
        let utilities = UtilityStore::new(SEED);

        let mut runtime = CityRuntime::new(SEED);
        runtime.set_move_in_per_second(MOVE_IN_PER_SECOND);
        let flow_capacity = usize::try_from(WORKPLACES).expect("workplaces fit usize")
            + usize::try_from(INDUSTRY_COUNT).expect("industry fits usize");
        let flow_cache = FlowFieldCache::new(flow_capacity);

        let mut economy = Economy::new(SEED);
        let construction_cost = (HOUSES + WORKPLACES) as f64 * CONSTRUCTION_COST_PER_BUILDING;
        let loan_amount = (construction_cost - 50_000.0).clamp(50_000.0, MAX_LOAN);
        economy
            .take_loan(
                loan_amount,
                core_city::DEFAULT_LOAN_RATE_PER_DAY,
                core_city::DEFAULT_LOAN_TERM_DAYS,
            )
            .map_err(|error| error.to_string())?;
        economy.charge_construction(construction_cost);

        Ok(Self {
            placements,
            construction,
            runtime,
            economy,
            industry,
            utilities,
            roads,
            traffic,
            flow_cache,
            water_ids,
            power_ids,
            flow_capacity,
        })
    }

    fn tick(&mut self, step: f64) -> Result<(), String> {
        self.construction.tick(step);
        if self.economy.days_elapsed >= RECOVERY_DAY {
            self.economy
                .set_taxes(RECOVERY_TAX_PER_RESIDENT, RECOVERY_TAX_PER_JOB);
        }

        for &id in &self.water_ids {
            add_utility_if_complete(
                &mut self.utilities,
                &self.construction,
                &self.placements,
                id,
                UtilityKind::Water,
            )?;
        }
        for &id in &self.power_ids {
            add_utility_if_complete(
                &mut self.utilities,
                &self.construction,
                &self.placements,
                id,
                UtilityKind::Power,
            )?;
        }

        let homes: Vec<Home> = self
            .placements
            .placements
            .iter()
            .filter(|placement| {
                placement.resident_capacity > 0
                    && self
                        .construction
                        .site(placement.id)
                        .is_some_and(|site| site.is_complete())
            })
            .map(|placement| Home {
                id: placement.id,
                capacity: placement.resident_capacity,
                center: [placement.center[0], placement.center[2]],
            })
            .collect();
        let workplaces: Vec<Workplace> = self
            .placements
            .placements
            .iter()
            .filter(|placement| {
                placement.job_slots > 0
                    && self
                        .construction
                        .site(placement.id)
                        .is_some_and(|site| site.is_complete())
            })
            .map(|placement| Workplace {
                id: placement.id,
                slots: placement.job_slots,
                center: [placement.center[0], placement.center[2]],
            })
            .collect();
        let consumers: Vec<UtilityConsumer> = self
            .placements
            .placements
            .iter()
            .filter(|placement| {
                self.construction
                    .site(placement.id)
                    .is_some_and(|site| site.is_complete())
            })
            .map(|placement| UtilityConsumer {
                id: placement.id,
                center: [placement.center[0], placement.center[2]],
                residents: self
                    .runtime
                    .households
                    .get(&placement.id)
                    .map_or(0, |household| household.residents),
                workers: self
                    .runtime
                    .staffing
                    .get(&placement.id)
                    .copied()
                    .unwrap_or(0),
            })
            .collect();
        let _ = self.utilities.refresh(&consumers);

        self.industry.tick_with_power(
            step,
            &self.runtime.staffing,
            self.runtime.population(),
            self.utilities.power_supply,
        );
        self.runtime.tick_with_supplies_and_roads_cached(
            step,
            &homes,
            &workplaces,
            self.industry.food_supply,
            self.utilities.water_supply,
            self.utilities.power_supply,
            Some(&self.traffic),
            &mut self.flow_cache,
        );

        let completed = self
            .construction
            .sites
            .values()
            .filter(|site| site.is_complete())
            .count() as u64;
        let jobs = workplaces
            .iter()
            .map(|work| u64::from(work.slots))
            .sum::<u64>();
        let population = self.runtime.population();
        let employed = self.runtime.workers().min(jobs);
        self.economy.tick(step, population, employed, completed);
        Ok(())
    }

    /// The stable identity of the current state: FNV-1a over the canonical JSON
    /// of the reloadable stores. Derived fields (traffic graph, flow cache) are
    /// rebuilt on load and are intentionally excluded.
    fn checksum(&self) -> u64 {
        const OFFSET: u64 = 0xcbf2_9ce4_8422_2325;
        const PRIME: u64 = 0x0000_0100_0000_01b3;
        let mut value = self.to_value();
        normalize_json(&mut value);
        let encoded = serde_json::to_vec(&value).expect("soak state always serializes");
        let mut hash = OFFSET;
        for byte in encoded {
            hash ^= u64::from(byte);
            hash = hash.wrapping_mul(PRIME);
        }
        hash
    }

    fn to_value(&self) -> serde_json::Value {
        serde_json::json!({
            "placements": self.placements,
            "construction": self.construction,
            "population": self.runtime,
            "economy": self.economy,
            "industry": self.industry,
            "utilities": self.utilities,
            "roads": self.roads,
        })
    }

    fn load_into(&mut self, path: &Path) -> Result<(), String> {
        let text = fs::read_to_string(path)
            .map_err(|error| format!("read {}: {error}", path.display()))?;
        let value: serde_json::Value =
            serde_json::from_str(&text).map_err(|error| format!("parse: {error}"))?;
        let placements: PlacementStore = decode(&value, "placements")?;
        let construction: ConstructionStore = decode(&value, "construction")?;
        let runtime: CityRuntime = decode(&value, "population")?;
        let economy: Economy = decode(&value, "economy")?;
        let industry: IndustryStore = decode(&value, "industry")?;
        let utilities: UtilityStore = decode(&value, "utilities")?;
        let roads: RoadStore = decode(&value, "roads")?;

        placements
            .validate_loaded()
            .map_err(|error| format!("placements: {error}"))?;
        construction
            .validate()
            .map_err(|error| format!("construction: {error}"))?;
        runtime
            .validate()
            .map_err(|error| format!("population: {error}"))?;
        economy
            .validate()
            .map_err(|error| format!("economy: {error}"))?;
        industry
            .validate()
            .map_err(|error| format!("industry: {error}"))?;
        utilities
            .validate()
            .map_err(|error| format!("utilities: {error}"))?;
        roads
            .validate_loaded()
            .map_err(|error| format!("roads: {error}"))?;
        let traffic = RoadGraph::build(&roads.roads).map_err(|error| error.to_string())?;

        self.placements = placements;
        self.construction = construction;
        self.runtime = runtime;
        self.economy = economy;
        self.industry = industry;
        self.utilities = utilities;
        self.roads = roads;
        self.traffic = traffic;
        self.flow_cache = FlowFieldCache::new(self.flow_capacity);
        Ok(())
    }
}

fn add_utility_if_complete(
    utilities: &mut UtilityStore,
    construction: &ConstructionStore,
    placements: &PlacementStore,
    id: u64,
    kind: UtilityKind,
) -> Result<(), String> {
    let already_present = match kind {
        UtilityKind::Water => utilities.water_sites.contains_key(&id),
        UtilityKind::Power => utilities.power_sites.contains_key(&id),
    };
    if already_present {
        return Ok(());
    }
    if !construction.site(id).is_some_and(|site| site.is_complete()) {
        return Ok(());
    }
    let placement = placements
        .placements
        .iter()
        .find(|placement| placement.id == id)
        .ok_or_else(|| format!("utility site {id} has no placement"))?;
    utilities
        .add_site(id, kind, placement.center)
        .map_err(|error| error.to_string())
}

fn decode<T: serde::de::DeserializeOwned>(
    value: &serde_json::Value,
    key: &str,
) -> Result<T, String> {
    let member = value.get(key).ok_or_else(|| format!("missing {key}"))?;
    serde_json::from_value(member.clone()).map_err(|error| format!("{key}: {error}"))
}

/// Evenly spaced ids `1..=span`, matching the city-loop utility fixture.
fn even_ids(span: u64, count: u64) -> BTreeSet<u64> {
    if span == 0 || count == 0 {
        return BTreeSet::new();
    }
    if count == 1 {
        return [1].into_iter().collect();
    }
    (0..count)
        .map(|index| 1 + index * (span - 1) / (count - 1))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(values: impl IntoIterator<Item = &'static str>) -> Vec<String> {
        values.into_iter().map(str::to_string).collect()
    }

    fn temp_dir(name: &str) -> PathBuf {
        let dir =
            std::env::temp_dir().join(format!("townsmith_soak_test_{}_{name}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        dir
    }

    #[test]
    fn smoke_defaults_to_one_day() {
        let cli = parse_args(&args(["--smoke"])).expect("parse");
        assert!(cli.smoke);
        assert_eq!(cli.days, SMOKE_DAYS);
        assert_eq!(cli.checkpoint_days, SMOKE_DAYS);
        assert_eq!(cli.runs, 1);
    }

    #[test]
    fn explicit_flags_parse() {
        let cli = parse_args(&args([
            "--days=12",
            "--step",
            "60",
            "--checkpoint-days=3",
            "--runs=2",
            "--save-dir",
            "/tmp/x",
            "--report=/tmp/r.json",
            "--keep",
        ]))
        .expect("parse");
        assert_eq!(cli.days, 12);
        assert_eq!(cli.step(), 60.0);
        assert_eq!(cli.checkpoint_days, 3);
        assert_eq!(cli.runs, 2);
        assert_eq!(cli.save_dir, Some(PathBuf::from("/tmp/x")));
        assert_eq!(cli.report, Some(PathBuf::from("/tmp/r.json")));
        assert!(cli.keep);
    }

    #[test]
    fn malformed_and_unknown_flags_are_rejected() {
        assert!(parse_args(&args(["--days"])).is_err());
        assert!(parse_args(&args(["--days", "0"])).is_err());
        assert!(parse_args(&args(["--days", "abc"])).is_err());
        assert!(parse_args(&args(["--step", "0"])).is_err());
        assert!(parse_args(&args(["--step", "abc"])).is_err());
        assert!(parse_args(&args(["--checkpoint-days", "0"])).is_err());
        assert!(parse_args(&args(["--checkpoint-days", "2", "--days", "1"])).is_err());
        assert!(parse_args(&args(["--runs", "0"])).is_err());
        assert!(parse_args(&args(["--smoke=1"])).is_err());
        assert!(parse_args(&args(["--bogus"])).is_err());
        assert!(parse_args(&args(["7"])).is_err());
    }

    #[test]
    fn even_ids_match_the_city_loop_fixture() {
        assert_eq!(even_ids(50, 2), [1, 50].into_iter().collect());
        assert_eq!(even_ids(50, 1), [1].into_iter().collect());
        assert!(even_ids(0, 5).is_empty());
    }

    #[test]
    fn marker_is_stable() {
        let report = RunReport {
            days: 1,
            step_seconds: 300.0,
            checkpoint_days: 1,
            ticks: 288,
            checkpoints: 1,
            drift: 0,
            save_failures: 0,
            stalled: 0,
            rss_start_mb: Some(12),
            rss_end_mb: Some(13),
            rss_growth_x: Some(1.08),
            tmp_residue: 0,
            final_checksum: "0123456789abcdef".to_string(),
            population: 500,
            employed: 500,
            completed_buildings: 55,
            construction_sites: 0,
            checksum_trace: Vec::new(),
            elapsed_ms: 1.0,
            status: "ok",
        };
        assert_eq!(
            format_marker(&report, "ok"),
            "SOAK days=1 ticks=288 rss_start_mb=12 rss_end_mb=13 drift=0 status=ok"
        );
        assert_eq!(
            format_marker(&report, "failed"),
            "SOAK days=1 ticks=288 rss_start_mb=12 rss_end_mb=13 drift=0 status=failed"
        );
    }

    #[test]
    fn tmp_residue_is_counted_and_removed_with_the_default_dir() {
        let dir = temp_dir("tmp_residue");
        fs::create_dir_all(&dir).expect("dir");
        fs::write(dir.join("save.json.tmp"), b"x").expect("write");
        assert_eq!(count_tmp(&dir), 1);
        fs::remove_file(dir.join("save.json.tmp")).expect("remove");
        assert_eq!(count_tmp(&dir), 0);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn rss_is_readable_on_linux() {
        if cfg!(target_os = "linux") {
            assert!(read_rss_mb().is_some());
        }
    }

    #[test]
    fn one_day_soak_is_clean_and_deterministic() {
        let dir = temp_dir("one_day");
        let mut cli = Cli {
            save_dir: Some(dir.clone()),
            ..Cli::default()
        };
        cli.smoke = true;
        cli.days = SMOKE_DAYS;
        cli.checkpoint_days = SMOKE_DAYS;

        let report = run(&cli).expect("soak");
        assert_eq!(report["status"], "ok");
        assert_eq!(report["deterministic"], true);
        assert_eq!(report["seed"], SEED);
        assert_eq!(report["mode"], "smoke");

        let run = &report["run"];
        assert_eq!(run["days"], 1);
        assert_eq!(run["checkpoints"], 1);
        assert_eq!(run["drift"], 0);
        assert_eq!(run["save_failures"], 0);
        assert_eq!(run["tmp_residue"], 0);
        assert_eq!(run["stalled"], 0);
        assert_eq!(run["status"], "ok");
        assert_eq!(run["ticks"], 288);
        assert_eq!(run["checksum_trace"].as_array().expect("trace").len(), 1);
        assert!(run["population"].as_u64().expect("population") > 0);

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn multi_day_checkpoints_do_not_drift() {
        let dir = temp_dir("multi_day");
        let cli = Cli {
            days: 2,
            checkpoint_days: 1,
            runs: 2,
            save_dir: Some(dir.clone()),
            ..Cli::default()
        };
        let report = run(&cli).expect("soak");
        assert_eq!(report["status"], "ok");
        assert_eq!(report["deterministic"], true);
        let run = &report["run"];
        assert_eq!(run["checkpoints"], 2);
        assert_eq!(run["drift"], 0);
        assert_eq!(run["save_failures"], 0);
        assert_eq!(run["tmp_residue"], 0);
        assert_eq!(run["checksum_trace"].as_array().expect("trace").len(), 2);
        assert_eq!(report["run_checksums"].as_array().expect("runs").len(), 2);
        let checksums = report["run_checksums"].as_array().expect("checksums");
        assert_eq!(checksums[0], checksums[1]);

        let _ = fs::remove_dir_all(&dir);
    }
}
