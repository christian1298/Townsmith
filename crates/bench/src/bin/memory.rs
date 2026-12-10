//! Peak-memory probe for the core stores: city, save, and streaming.
//!
//! The parent process validates the arguments, spawns a fresh child
//! (`--child <scenario>`) and reports what the child measured. A fresh process
//! matters: `VmHWM` is the highest resident set the process has ever reached,
//! so measuring inside a long-lived shell or test runner would report that
//! process's history instead of the scenario. The parent's own `VmHWM` is never
//! trusted.
//!
//! - `city`: reads `VmRSS`, builds 250,000 placements through the indexed
//!   placement path, adds one construction site per placement, syncs 250,000
//!   households (1,000,000 residents), runs 30 economy days, then reads
//!   `VmHWM`. `--smoke` shrinks the same scene to 2,000 placements and 1 day.
//! - `save`: builds the save harness's placement set (25,000 placements in
//!   `--smoke`, the 250,000 cell default), one four-resident household each, and
//!   one construction site per placement, serializes the save envelope to a
//!   temp file, reads and re-parses it, verifies the checksum, and drops both
//!   copies. The peak covers build + save + reload + drop.
//! - `streaming`: drives the streaming/LOD workload — a moving centre, a
//!   bounded resident ring with per-band LOD meshes, eviction, and in-place LOD
//!   switches — for a fixed step count.
//!
//! This is core-store and CPU memory evidence, not the render gate: it never
//! builds render data and does not measure VRAM. See docs/15 and docs/101.

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::Instant;

use core_city::{
    CityRuntime, ConstructionStore, Economy, Home, InfrastructureCosts, PlacementIndex,
    PlacementRequest, PlacementStore, DAY_SECONDS, MAX_MOVE_IN_PER_SECOND,
};
use core_world::{
    terrain_mesh_lod_with_sampler, TerrainMesh, TerrainPos, TerrainVertex, WorldChunk,
    WorldChunkCoord, WorldGenerator,
};
use serde::{Deserialize, Serialize};

const SEED: u64 = 2026;
const DEFAULT_PLACEMENTS: usize = 250_000;
const SMOKE_PLACEMENTS: usize = 2_000;
const MIN_PLACEMENTS: usize = 1_000;
const MAX_PLACEMENTS: usize = 250_000;
const DEFAULT_DAYS: usize = 30;
const SMOKE_DAYS: usize = 1;
const RESIDENTS_PER_HOUSEHOLD: u32 = 4;
const SPACING_M: f32 = 10.0;
const BOUNDS_M: [f32; 3] = [8.0, 6.0, 8.0];
const GROUND_M: u16 = 40;

/// `save_1m --smoke` builds 25,000 placements; the save scenario mirrors that
/// fixture's placement set so the two harnesses are comparable.
const SAVE_SMOKE_PLACEMENTS: usize = 25_000;

/// Streaming ring: radius, resident cap, per-step generation budget, and step
/// count. The smoke scene keeps the same shape at a smaller size.
struct StreamScene {
    steps: usize,
    radius: i64,
    cap: usize,
    budget: usize,
}

const STREAM_SMOKE: StreamScene = StreamScene {
    steps: 8,
    radius: 2,
    cap: 25,
    budget: 8,
};
const STREAM_DEFAULT: StreamScene = StreamScene {
    steps: 20,
    radius: 7,
    cap: 225,
    budget: 32,
};
/// Near / mid / far LOD steps by Chebyshev distance band.
const STREAM_LOD_STEPS: [usize; 3] = [1, 2, 4];

const SCENARIOS: [&str; 3] = ["city", "save", "streaming"];

fn main() {
    if let Some(scenario) = arg_value("--child") {
        let smoke = flag("--smoke");
        let report = match scenario.as_str() {
            "city" => city_report(smoke),
            "save" => save_report(smoke),
            "streaming" => streaming_report(smoke),
            other => {
                eprintln!("memory_probe: unknown child scenario '{other}'");
                std::process::exit(2);
            }
        };
        match report {
            Ok(report) => println!("{report}"),
            Err(error) => {
                eprintln!("memory_probe: child: {error}");
                std::process::exit(1);
            }
        }
        return;
    }

    let scenario = arg_value("--scenario").unwrap_or_else(|| "city".to_string());
    if !SCENARIOS.contains(&scenario.as_str()) {
        eprintln!(
            "memory_probe: unknown scenario '{scenario}' (supported: {})",
            SCENARIOS.join(", ")
        );
        std::process::exit(2);
    }
    let smoke = flag("--smoke");
    let json_path = arg_value("--json").map(PathBuf::from);
    let markdown_path = arg_value("--markdown").map(PathBuf::from);

    match run_parent(
        &scenario,
        smoke,
        json_path.as_deref(),
        markdown_path.as_deref(),
    ) {
        Ok(report) => {
            println!(
                "{}",
                serde_json::to_string_pretty(&report).expect("report json")
            );
            println!(
                "MEMORY_PROBE scenario={} peak_mb={:.2} delta_mb={:.2} status={}",
                marker_scenario(&scenario, smoke),
                report["rss_peak_mb"].as_f64().unwrap_or(0.0),
                report["rss_delta_mb"].as_f64().unwrap_or(0.0),
                report["status"].as_str().unwrap_or("failed"),
            );
            if report["status"] != "ok" {
                std::process::exit(1);
            }
        }
        Err(error) => {
            eprintln!("memory_probe: {error}");
            println!(
                "MEMORY_PROBE scenario={} peak_mb=0.00 delta_mb=0.00 status=failed note={error}",
                marker_scenario(&scenario, smoke)
            );
            std::process::exit(1);
        }
    }
}

/// The marker's scene token. The city smoke fixture keeps its historical
/// `scenario=smoke` token (existing scripts and docs pin it); save and
/// streaming keep their scenario name in both modes so three markers stay
/// distinguishable.
fn marker_scenario(scenario: &str, smoke: bool) -> &str {
    if smoke && scenario == "city" {
        "smoke"
    } else {
        scenario
    }
}

fn flag(name: &str) -> bool {
    std::env::args().skip(1).any(|arg| arg == name)
}

fn arg_value(name: &str) -> Option<String> {
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        if arg == name {
            return args.next();
        }
        if let Some(value) = arg.strip_prefix(&format!("{name}=")) {
            return Some(value.to_string());
        }
    }
    None
}

/// Fields that must match across the two smoke children. Keys a scenario does
/// not emit are absent from both reports and therefore compare equal.
const STABLE_KEYS: [&str; 11] = [
    "checksum",
    "placements",
    "construction_sites",
    "households",
    "population",
    "economy_days",
    "save_bytes",
    "chunks_requested",
    "chunks_generated",
    "peak_resident",
    "lod_switches",
];

/// Run the child once (twice for a smoke determinism check) and assemble the
/// parent report from the child's measurements.
fn run_parent(
    scenario: &str,
    smoke: bool,
    json_path: Option<&Path>,
    markdown_path: Option<&Path>,
) -> Result<serde_json::Value, String> {
    let first = spawn_child(scenario, smoke)?;
    let mut deterministic = None;
    if smoke {
        let second = spawn_child(scenario, smoke)?;
        let stable = STABLE_KEYS
            .iter()
            .all(|key| first.get(*key) == second.get(*key));
        deterministic = Some(stable);
    }

    let status = if deterministic.unwrap_or(true) {
        "ok"
    } else {
        "failed"
    };
    let mut report = first;
    report["scene"] = serde_json::Value::String("memory_probe".to_string());
    report["format_version"] = serde_json::json!(1);
    report["scenario"] = serde_json::Value::String(scenario.to_string());
    report["smoke"] = serde_json::Value::Bool(smoke);
    report["seed"] = serde_json::json!(SEED);
    report["status"] = serde_json::Value::String(status.to_string());
    if let Some(stable) = deterministic {
        report["deterministic"] = serde_json::Value::Bool(stable);
    }

    if let Some(path) = json_path {
        write_file(
            path,
            &serde_json::to_string_pretty(&report).expect("report json"),
        )?;
    }
    if let Some(path) = markdown_path {
        write_file(path, &markdown(&report))?;
    }
    Ok(report)
}

/// Spawn the same binary in child mode and parse its one-line JSON report.
fn spawn_child(scenario: &str, smoke: bool) -> Result<serde_json::Value, String> {
    let exe = std::env::current_exe().map_err(|error| format!("current_exe: {error}"))?;
    let mut command = Command::new(exe);
    command
        .arg("--child")
        .arg(scenario)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    if smoke {
        command.arg("--smoke");
    }
    let output = command
        .output()
        .map_err(|error| format!("spawn {}: {error}", command.get_program().to_string_lossy()))?;
    if !output.status.success() {
        let stderr = String::from_utf8_lossy(&output.stderr);
        return Err(format!(
            "child exited with {}: {}",
            output.status,
            stderr.trim()
        ));
    }
    let stdout = String::from_utf8_lossy(&output.stdout);
    serde_json::from_str(stdout.trim())
        .map_err(|error| format!("child report is not json: {error}"))
}

/// Build the placement set, one construction site per placement, and a runtime
/// with one four-resident household per placement. Shared by `city` and `save`.
fn build_city_stores(
    placements: usize,
) -> Result<(PlacementStore, ConstructionStore, CityRuntime), String> {
    if !(MIN_PLACEMENTS..=MAX_PLACEMENTS).contains(&placements) {
        return Err(format!(
            "placements must be {MIN_PLACEMENTS}..={MAX_PLACEMENTS}, got {placements}"
        ));
    }

    let side = (placements as f64).sqrt().ceil() as i64;
    let offset = -((side - 1) as f32 * SPACING_M) * 0.5;
    let mut store = PlacementStore::new(SEED);
    let mut index = PlacementIndex::new();
    for slot in 0..placements {
        let column = (slot as i64) % side;
        let row = (slot as i64) / side;
        let request = PlacementRequest {
            blueprint_id: "base:tenement".to_string(),
            blueprint_hash: "0000000000000000000000000000000000000000000000000000000000000000"
                .to_string(),
            blueprint_path: "res://content/base/tenement.tsbp".to_string(),
            name: "Tenement".to_string(),
            bounds_m: BOUNDS_M,
            center_x: offset + column as f32 * SPACING_M,
            center_z: offset + row as f32 * SPACING_M,
            rotation_deg: 0,
            material_cost: 60_000.0,
            resident_capacity: RESIDENTS_PER_HOUSEHOLD,
            job_slots: 0,
            solid_voxels: 4_800,
            structure: None,
        };
        store
            .place_indexed(&mut index, &request, |_, _| GROUND_M)
            .map_err(|error| error.to_string())?;
    }
    if index.len() != placements {
        return Err(format!(
            "placement index has {} entries, expected {placements}",
            index.len()
        ));
    }

    // One active construction site per placement. The phase is not advanced:
    // the probe measures the store's footprint, not a build schedule.
    let mut construction = ConstructionStore::new(64, 0);
    for placement in &store.placements {
        construction
            .add_site(placement.id, placement.solid_voxels)
            .map_err(|error| error.to_string())?;
    }
    construction.validate().map_err(|error| error.to_string())?;

    let mut runtime = CityRuntime::new(SEED);
    runtime.set_move_in_per_second(MAX_MOVE_IN_PER_SECOND);
    let homes: Vec<Home> = store
        .placements
        .iter()
        .map(|placement| Home {
            id: placement.id,
            capacity: placement.resident_capacity,
            center: [placement.center[0], placement.center[2]],
        })
        .collect();
    runtime.sync_homes(&homes);
    for household in runtime.households.values_mut() {
        household.residents = household.capacity;
    }
    runtime.validate().map_err(|error| error.to_string())?;

    Ok((store, construction, runtime))
}

/// The city scene, measured inside the child process.
fn city_report(smoke: bool) -> Result<serde_json::Value, String> {
    let placements = if smoke {
        SMOKE_PLACEMENTS
    } else {
        DEFAULT_PLACEMENTS
    };
    let days = if smoke { SMOKE_DAYS } else { DEFAULT_DAYS };

    let start_mb = read_vm_mb("VmRSS:").unwrap_or(0.0);
    let started = Instant::now();
    let (store, construction, runtime) = build_city_stores(placements)?;

    let mut economy = Economy::new(SEED);
    for _ in 0..days {
        economy.tick_with_infrastructure_costs(
            DAY_SECONDS,
            runtime.population(),
            0,
            placements as u64,
            InfrastructureCosts::ZERO,
        );
    }
    economy.validate().map_err(|error| error.to_string())?;

    let checksum = combined_checksum([
        store.checksum(),
        construction.checksum(),
        runtime.checksum(),
        economy.checksum(),
    ]);
    let duration_ms = started.elapsed().as_secs_f64() * 1_000.0;
    let peak_mb = read_vm_mb("VmHWM:").unwrap_or(0.0);
    let delta_mb = (peak_mb - start_mb).max(0.0);

    Ok(serde_json::json!({
        "scenario": "city",
        "placements": placements,
        "construction_sites": construction.site_count(),
        "households": runtime.households.len(),
        "population": runtime.population(),
        "economy_days": days,
        "checksum": format!("{checksum:016x}"),
        "rss_start_mb": round2(start_mb),
        "rss_peak_mb": round2(peak_mb),
        "rss_delta_mb": round2(delta_mb),
        "duration_ms": (duration_ms * 1_000.0).round() / 1_000.0,
    }))
}

/// The save envelope measured by the save scenario: the same three stores the
/// save harness round-trips, minus the infrastructure the memory probe does not
/// need to measure. `serde_json` is the save harness's wire format.
#[derive(Deserialize, Serialize)]
struct MemorySave {
    placements: PlacementStore,
    construction: ConstructionStore,
    population: CityRuntime,
}

/// The save scene: build, save, reload, verify, drop. The peak covers the
/// source fixture, the serialized string, and the reloaded stores.
fn save_report(smoke: bool) -> Result<serde_json::Value, String> {
    let placements = if smoke {
        SAVE_SMOKE_PLACEMENTS
    } else {
        DEFAULT_PLACEMENTS
    };
    let path = temp_save_path();

    let start_mb = read_vm_mb("VmRSS:").unwrap_or(0.0);
    let started = Instant::now();

    let (placements_store, construction, runtime) = build_city_stores(placements)?;
    let checksum = combined_checksum([
        placements_store.checksum(),
        construction.checksum(),
        runtime.checksum(),
        0,
    ]);
    let envelope = MemorySave {
        placements: placements_store,
        construction,
        population: runtime,
    };

    let json = serde_json::to_string(&envelope).map_err(|error| error.to_string())?;
    let save_bytes = json.len() as u64;
    {
        let mut file = fs::File::create(&path)
            .map_err(|error| format!("create {}: {error}", path.display()))?;
        file.write_all(json.as_bytes())
            .map_err(|error| format!("write {}: {error}", path.display()))?;
        file.flush()
            .map_err(|error| format!("flush {}: {error}", path.display()))?;
    }
    // Release the serialized string and the source fixture before the reload
    // allocates its copy; the peak is read after the whole operation.
    drop(json);
    drop(envelope);

    let encoded =
        fs::read_to_string(&path).map_err(|error| format!("read {}: {error}", path.display()))?;
    let parsed: MemorySave =
        serde_json::from_str(&encoded).map_err(|error| format!("parse save: {error}"))?;
    drop(encoded);
    let loaded_checksum = combined_checksum([
        parsed.placements.checksum(),
        parsed.construction.checksum(),
        parsed.population.checksum(),
        0,
    ]);
    parsed
        .population
        .validate()
        .map_err(|error| format!("reloaded runtime: {error}"))?;
    let loaded_placements = parsed.placements.placements.len();
    let loaded_households = parsed.population.households.len();
    let loaded_population = parsed.population.population();
    drop(parsed);
    let _ = fs::remove_file(&path);

    if loaded_checksum != checksum {
        return Err(format!(
            "save round-trip checksum changed: {loaded_checksum:016x} != {checksum:016x}"
        ));
    }

    let duration_ms = started.elapsed().as_secs_f64() * 1_000.0;
    let peak_mb = read_vm_mb("VmHWM:").unwrap_or(0.0);
    let delta_mb = (peak_mb - start_mb).max(0.0);

    Ok(serde_json::json!({
        "scenario": "save",
        "placements": loaded_placements,
        "construction_sites": placements,
        "households": loaded_households,
        "population": loaded_population,
        "economy_days": 0,
        "save_bytes": save_bytes,
        "checksum": format!("{checksum:016x}"),
        "rss_start_mb": round2(start_mb),
        "rss_peak_mb": round2(peak_mb),
        "rss_delta_mb": round2(delta_mb),
        "duration_ms": (duration_ms * 1_000.0).round() / 1_000.0,
    }))
}

fn temp_save_path() -> PathBuf {
    std::env::temp_dir().join(format!("townsmith-memory-save-{}.json", std::process::id()))
}

/// The streaming scene: a moving centre over a bounded resident ring, per-band
/// LOD meshing, eviction, in-place LOD switches, and a per-step generation
/// budget. This mirrors the streaming harness's inner loop without its
/// building-record layer.
fn streaming_report(smoke: bool) -> Result<serde_json::Value, String> {
    let scene = if smoke {
        &STREAM_SMOKE
    } else {
        &STREAM_DEFAULT
    };

    let start_mb = read_vm_mb("VmRSS:").unwrap_or(0.0);
    let started = Instant::now();

    let generator = WorldGenerator::new(SEED);
    let mut resident: BTreeMap<WorldChunkCoord, (WorldChunk, TerrainMesh, usize)> = BTreeMap::new();
    let mut checksum = 0xcbf2_9ce4_8422_2325_u64;
    let mut chunks_requested = 0usize;
    let mut chunks_generated = 0usize;
    let mut peak_resident = 0usize;
    let mut mesh_bytes_peak = 0usize;
    let mut lod_switches = 0usize;

    for step in 0..scene.steps {
        let center = WorldChunkCoord::new(step as i64, 0);
        checksum = fnv_u64(checksum, step as u64);
        checksum = fnv_u64(checksum, center.x as u64);

        let desired: Vec<(WorldChunkCoord, usize)> = {
            let mut desired = Vec::new();
            for dz in -scene.radius..=scene.radius {
                for dx in -scene.radius..=scene.radius {
                    let coord = WorldChunkCoord::new(center.x + dx, center.z + dz);
                    let distance = coord.distance_chebyshev(center);
                    let band = if distance <= scene.radius / 2 {
                        0
                    } else if distance <= scene.radius * 3 / 4 {
                        1
                    } else {
                        2
                    };
                    desired.push((coord, STREAM_LOD_STEPS[band]));
                }
            }
            desired
        };
        let wanted: BTreeSet<WorldChunkCoord> = desired.iter().map(|(coord, _)| *coord).collect();

        let leaving: Vec<WorldChunkCoord> = resident
            .keys()
            .copied()
            .filter(|coord| !wanted.contains(coord))
            .collect();
        for coord in leaving {
            resident.remove(&coord);
        }

        let mut generated_this_step = 0usize;
        for (coord, lod_step) in desired {
            chunks_requested += 1;
            if let Some(entry) = resident.get_mut(&coord) {
                if entry.2 != lod_step {
                    entry.1 = build_mesh(&generator, &entry.0, lod_step);
                    entry.2 = lod_step;
                    lod_switches += 1;
                }
                continue;
            }
            if generated_this_step >= scene.budget || resident.len() >= scene.cap {
                continue;
            }
            let chunk = generator
                .generate(coord)
                .map_err(|error| error.to_string())?;
            checksum = fnv_u64(checksum, chunk.coord().x as u64);
            checksum = fnv_u64(checksum, chunk.coord().z as u64);
            let mesh = build_mesh(&generator, &chunk, lod_step);
            checksum = fnv_u64(checksum, mesh.vertices.len() as u64);
            checksum = fnv_u64(checksum, mesh.indices.len() as u64);
            let bytes = mesh_bytes(&mesh);
            mesh_bytes_peak = mesh_bytes_peak.max(bytes);
            resident.insert(coord, (chunk, mesh, lod_step));
            generated_this_step += 1;
            chunks_generated += 1;
            peak_resident = peak_resident.max(resident.len());
        }
    }

    let duration_ms = started.elapsed().as_secs_f64() * 1_000.0;
    let peak_mb = read_vm_mb("VmHWM:").unwrap_or(0.0);
    let delta_mb = (peak_mb - start_mb).max(0.0);

    Ok(serde_json::json!({
        "scenario": "streaming",
        "placements": 0,
        "construction_sites": 0,
        "households": 0,
        "population": 0,
        "economy_days": 0,
        "chunks_requested": chunks_requested,
        "chunks_generated": chunks_generated,
        "peak_resident": peak_resident,
        "mesh_bytes_peak": mesh_bytes_peak,
        "lod_switches": lod_switches,
        "checksum": format!("{checksum:016x}"),
        "rss_start_mb": round2(start_mb),
        "rss_peak_mb": round2(peak_mb),
        "rss_delta_mb": round2(delta_mb),
        "duration_ms": (duration_ms * 1_000.0).round() / 1_000.0,
    }))
}

fn build_mesh(generator: &WorldGenerator, chunk: &WorldChunk, step: usize) -> TerrainMesh {
    terrain_mesh_lod_with_sampler(chunk, step, |x, z| {
        generator.height_at(TerrainPos::new(x, z))
    })
}

fn mesh_bytes(mesh: &TerrainMesh) -> usize {
    mesh.vertices.len() * std::mem::size_of::<TerrainVertex>()
        + mesh.indices.len() * std::mem::size_of::<u32>()
}

/// FNV-1a over the four store checksums, matching the save harness shape.
fn combined_checksum(checksums: [u64; 4]) -> u64 {
    let mut hash = 0xcbf2_9ce4_8422_2325_u64;
    for value in checksums {
        for byte in value.to_le_bytes() {
            hash ^= u64::from(byte);
            hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
        }
    }
    hash
}

fn fnv_u64(mut hash: u64, value: u64) -> u64 {
    for byte in value.to_le_bytes() {
        hash ^= u64::from(byte);
        hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
    }
    hash
}

/// Read a `/proc/self/status` field in MiB, e.g. `VmRSS:` or `VmHWM:`.
fn read_vm_mb(field: &str) -> Option<f64> {
    let status = fs::read_to_string("/proc/self/status").ok()?;
    let line = status.lines().find(|line| line.starts_with(field))?;
    let kb: f64 = line.split_whitespace().nth(1)?.parse().ok()?;
    Some(kb / 1024.0)
}

fn round2(value: f64) -> f64 {
    (value * 100.0).round() / 100.0
}

fn write_file(path: &Path, contents: &str) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)
                .map_err(|error| format!("create {}: {error}", parent.display()))?;
        }
    }
    let mut file =
        fs::File::create(path).map_err(|error| format!("create {}: {error}", path.display()))?;
    file.write_all(contents.as_bytes())
        .map_err(|error| format!("write {}: {error}", path.display()))?;
    file.write_all(b"\n")
        .map_err(|error| format!("write {}: {error}", path.display()))?;
    file.flush()
        .map_err(|error| format!("flush {}: {error}", path.display()))
}

fn markdown(report: &serde_json::Value) -> String {
    let value = |key: &str| -> String {
        match &report[key] {
            serde_json::Value::String(text) => text.clone(),
            serde_json::Value::Bool(flag) => {
                if *flag {
                    "yes".to_string()
                } else {
                    "no".to_string()
                }
            }
            serde_json::Value::Null => "—".to_string(),
            serde_json::Value::Number(number) => number.to_string(),
            other => other.to_string(),
        }
    };
    let rows = [
        ("Scenario", "scenario"),
        ("Smoke", "smoke"),
        ("Placements", "placements"),
        ("Construction sites", "construction_sites"),
        ("Households", "households"),
        ("Population", "population"),
        ("Economy days", "economy_days"),
        ("Save bytes", "save_bytes"),
        ("Chunks requested", "chunks_requested"),
        ("Chunks generated", "chunks_generated"),
        ("Peak resident chunks", "peak_resident"),
        ("Peak mesh bytes", "mesh_bytes_peak"),
        ("LOD switches", "lod_switches"),
        ("RSS start (MiB)", "rss_start_mb"),
        ("RSS peak (MiB)", "rss_peak_mb"),
        ("RSS delta (MiB)", "rss_delta_mb"),
        ("Duration (ms)", "duration_ms"),
        ("Checksum", "checksum"),
        ("Status", "status"),
    ];
    let mut table = String::new();
    for (label, key) in rows {
        if report.get(key).is_some() {
            table.push_str(&format!("| {label} | {} |\n", value(key)));
        }
    }
    format!(
        "# Memory probe — {scenario}\n\n\
         | Metric | Value |\n\
         |---|---|\n\
         {table}\n\
         Measured in a fresh child process, so `VmHWM` covers only this scene.\n\
         Evidence only: core-store/CPU memory, not the VRAM or renderer gate.\n",
        scenario = value("scenario"),
        table = table,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    #[cfg(target_os = "linux")]
    fn vm_fields_are_readable_on_linux() {
        assert!(read_vm_mb("VmRSS:").is_some());
        assert!(read_vm_mb("VmHWM:").is_some());
    }

    #[test]
    fn smoke_city_has_the_expected_shape() {
        let report = city_report(true).expect("smoke report");
        assert_eq!(report["scenario"], "city");
        assert_eq!(report["placements"], SMOKE_PLACEMENTS);
        assert_eq!(report["construction_sites"], SMOKE_PLACEMENTS);
        assert_eq!(report["households"], SMOKE_PLACEMENTS);
        assert_eq!(
            report["population"],
            u64::try_from(SMOKE_PLACEMENTS).expect("count") * u64::from(RESIDENTS_PER_HOUSEHOLD)
        );
        assert_eq!(report["economy_days"], SMOKE_DAYS);
        if cfg!(target_os = "linux") {
            assert!(report["rss_peak_mb"].as_f64().expect("peak") > 0.0);
        }
        assert!(report["rss_delta_mb"].as_f64().expect("delta") >= 0.0);
        assert!(report["duration_ms"].as_f64().expect("duration") > 0.0);
    }

    #[test]
    fn smoke_city_checksum_is_deterministic() {
        let first = city_report(true).expect("first");
        let second = city_report(true).expect("second");
        assert_eq!(first["checksum"], second["checksum"]);
        assert_eq!(first["population"], second["population"]);
    }

    #[test]
    fn smoke_save_round_trips_and_is_deterministic() {
        let first = save_report(true).expect("save report");
        assert_eq!(first["scenario"], "save");
        assert_eq!(first["placements"], SAVE_SMOKE_PLACEMENTS);
        assert_eq!(first["population"], SAVE_SMOKE_PLACEMENTS * 4);
        assert!(first["save_bytes"].as_u64().expect("bytes") > 0);
        if cfg!(target_os = "linux") {
            assert!(first["rss_peak_mb"].as_f64().expect("peak") > 0.0);
        }
        let second = save_report(true).expect("second save report");
        assert_eq!(first["checksum"], second["checksum"]);
        assert_eq!(first["save_bytes"], second["save_bytes"]);
    }

    #[test]
    fn smoke_streaming_fills_the_ring_and_is_deterministic() {
        let first = streaming_report(true).expect("streaming report");
        assert_eq!(first["scenario"], "streaming");
        assert_eq!(first["peak_resident"], STREAM_SMOKE.cap);
        assert!(first["chunks_generated"].as_u64().expect("generated") > 0);
        assert!(first["lod_switches"].as_u64().expect("switches") > 0);
        if cfg!(target_os = "linux") {
            assert!(first["rss_peak_mb"].as_f64().expect("peak") > 0.0);
        }
        let second = streaming_report(true).expect("second streaming report");
        assert_eq!(first["checksum"], second["checksum"]);
        assert_eq!(first["chunks_generated"], second["chunks_generated"]);
    }

    #[test]
    fn combined_checksum_changes_with_any_store() {
        let base = combined_checksum([1, 2, 3, 4]);
        assert_ne!(base, combined_checksum([9, 2, 3, 4]));
        assert_ne!(base, combined_checksum([1, 2, 3, 5]));
    }

    #[test]
    fn marker_scenario_switches_for_smoke() {
        assert_eq!(marker_scenario("city", false), "city");
        assert_eq!(marker_scenario("city", true), "smoke");
        assert_eq!(marker_scenario("save", true), "save");
        assert_eq!(marker_scenario("streaming", true), "streaming");
    }
}
