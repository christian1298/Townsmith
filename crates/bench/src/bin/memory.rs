//! Peak-memory probe for the city core stores.
//!
//! The parent process validates the arguments, spawns a fresh child
//! (`--child city`) and reports what the child measured. A fresh process
//! matters: `VmHWM` is the highest resident set the process has ever reached,
//! so measuring inside a long-lived shell or test runner would report that
//! process's history instead of the scenario.
//!
//! The child reads `VmRSS` before it allocates the city, builds 250,000
//! placements through the indexed placement path, adds one construction site
//! per placement, syncs 250,000 households (1,000,000 residents), runs 30
//! economy days, and reads `VmHWM` afterwards. `--smoke` shrinks the same scene
//! to 2,000 placements and 1 day and repeats it to pin the checksum.
//!
//! This is core-store and CPU memory evidence, not the render gate: it never
//! builds meshes, never allocates render data, and does not measure VRAM. See
//! docs/15 and docs/101.

use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::Instant;

use core_city::{
    CityRuntime, ConstructionStore, Economy, Home, InfrastructureCosts, PlacementIndex,
    PlacementRequest, PlacementStore, DAY_SECONDS, MAX_MOVE_IN_PER_SECOND,
};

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
const SCENARIOS: [&str; 1] = ["city"];

fn main() {
    if let Some(scenario) = arg_value("--child") {
        let smoke = flag("--smoke");
        match scenario.as_str() {
            "city" => match city_report(smoke) {
                Ok(report) => {
                    println!("{report}");
                }
                Err(error) => {
                    eprintln!("memory_probe: child: {error}");
                    std::process::exit(1);
                }
            },
            other => {
                eprintln!("memory_probe: unknown child scenario '{other}'");
                std::process::exit(2);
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
                "MEMORY_PROBE scenario={} peak_mb=0.00 delta_mb=0.00 status=failed",
                marker_scenario(&scenario, smoke)
            );
            std::process::exit(1);
        }
    }
}

/// The marker's scene token: `smoke` for the shrink fixture, else the scenario.
fn marker_scenario(scenario: &str, smoke: bool) -> &str {
    if smoke {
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
        let stable = first["checksum"] == second["checksum"]
            && first["placements"] == second["placements"]
            && first["construction_sites"] == second["construction_sites"]
            && first["households"] == second["households"]
            && first["population"] == second["population"]
            && first["economy_days"] == second["economy_days"];
        deterministic = Some(stable);
    }

    let status = if deterministic.unwrap_or(true) {
        "ok"
    } else {
        "failed"
    };
    let mut report = serde_json::json!({
        "scene": "memory_probe",
        "format_version": 1,
        "scenario": scenario,
        "smoke": smoke,
        "seed": SEED,
        "placements": first["placements"],
        "construction_sites": first["construction_sites"],
        "households": first["households"],
        "population": first["population"],
        "economy_days": first["economy_days"],
        "residents_per_household": RESIDENTS_PER_HOUSEHOLD,
        "rss_start_mb": first["rss_start_mb"],
        "rss_peak_mb": first["rss_peak_mb"],
        "rss_delta_mb": first["rss_delta_mb"],
        "duration_ms": first["duration_ms"],
        "checksum": first["checksum"],
        "status": status,
    });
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

/// The city scene, measured inside the child process.
fn city_report(smoke: bool) -> Result<serde_json::Value, String> {
    let placements = if smoke {
        SMOKE_PLACEMENTS
    } else {
        DEFAULT_PLACEMENTS
    };
    let days = if smoke { SMOKE_DAYS } else { DEFAULT_DAYS };
    if !(MIN_PLACEMENTS..=MAX_PLACEMENTS).contains(&placements) {
        return Err(format!(
            "placements must be {MIN_PLACEMENTS}..={MAX_PLACEMENTS}, got {placements}"
        ));
    }

    let start_mb = read_vm_mb("VmRSS:").unwrap_or(0.0);
    let started = Instant::now();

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
            other => other.to_string(),
        }
    };
    format!(
        "# Memory probe — {scenario}\n\n\
         | Metric | Value |\n\
         |---|---|\n\
         | Scenario | {scenario} |\n\
         | Smoke | {smoke} |\n\
         | Placements | {placements} |\n\
         | Construction sites | {sites} |\n\
         | Households | {households} |\n\
         | Population | {population} |\n\
         | Economy days | {days} |\n\
         | RSS start | {start} MiB |\n\
         | RSS peak | {peak} MiB |\n\
         | RSS delta | {delta} MiB |\n\
         | Duration | {duration} ms |\n\
         | Checksum | `{checksum}` |\n\
         | Status | **{status}** |\n\n\
         Measured in a fresh child process, so `VmHWM` covers only this scene.\n\
         Evidence only: core-store/CPU memory, not the VRAM or renderer gate.\n",
        scenario = value("scenario"),
        smoke = value("smoke"),
        placements = value("placements"),
        sites = value("construction_sites"),
        households = value("households"),
        population = value("population"),
        days = value("economy_days"),
        start = value("rss_start_mb"),
        peak = value("rss_peak_mb"),
        delta = value("rss_delta_mb"),
        duration = value("duration_ms"),
        checksum = value("checksum"),
        status = value("status"),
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
    fn combined_checksum_changes_with_any_store() {
        let base = combined_checksum([1, 2, 3, 4]);
        assert_ne!(base, combined_checksum([9, 2, 3, 4]));
        assert_ne!(base, combined_checksum([1, 2, 3, 5]));
    }

    #[test]
    fn marker_scenario_switches_for_smoke() {
        assert_eq!(marker_scenario("city", false), "city");
        assert_eq!(marker_scenario("city", true), "smoke");
    }
}
