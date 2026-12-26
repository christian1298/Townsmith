//! Deterministic headless land-value per-cell and cached-state benchmark.
//!
//! Builds one deterministic fixture with a large grid of completed (and a
//! deterministic minority of incomplete) placements, operational service and
//! utility sites, painted zones, roads, settlements, tracked crime states, and
//! a simulated economy clock. It then mirrors the read-only bridge
//! `land_value_cell(seed, cell_x, cell_z)` signal path and the cached
//! `refresh_land_values` / `land_value_state` derivation over that fixture
//! using the public `core_city` surface:
//!
//! - per-cell equivalent throughput over deterministic sampled whole-metre
//!   cells drawn from completed placement centres, guaranteed open ground
//!   between placements, and a coarse world grid; results are verified against
//!   the cached per-placement rows (score, all 11 signals, tracked-crime
//!   policy, and monthly rents) at every sampled placement centre;
//! - full cached state refresh timing (completed placement filtering, signal
//!   derivation, update vector, store placement insertion) plus derived cached
//!   row construction, totals, and `LandValueStore::checksum()` equivalent to
//!   the bridge `land_value_state()` payload;
//! - read-only verification that placement, road, construction, economy,
//!   service, utility, zone, settlement, crime, and cached land-value
//!   checksums are unchanged by all cell queries and state refreshes;
//! - invalid query rejection counters matching the bridge's coordinate and
//!   seed validation.
//!
//! Timings are machine-local medians and are printed on a separate `timings_ms`
//! line; the `LAND_VALUE_CELL_BENCH` marker contains only deterministic
//! counters, parity flags, and checksums. No payload dictionary is printed and
//! fixture totals are bounded by argument caps.
//!
//! ```text
//! cargo run --release -p townsmith-bench --bin land_value_cell -- --smoke
//! cargo run --release -p townsmith-bench --bin land_value_cell
//! cargo run --release -p townsmith-bench --bin land_value_cell -- --placements 20000 --cells 1000 --runs 3
//! ```
//!
//! This is a CPU-only read-path microbenchmark; it is not a render gate and
//! does not depend on Godot or the server.

use std::collections::{BTreeMap, BTreeSet};
use std::hint::black_box;
use std::time::Instant;

use core_city::{
    monthly_rent, starter, ConstructionPhase, ConstructionStore, CrimeState, CrimeStore, Economy,
    LandValueInput, LandValueStore, Placement, PlacementStore, RentKind, RoadRequest, RoadSegment,
    RoadStore, ServiceKind, ServiceStore, ServiceTier, SettlementRequest, SettlementStore,
    StarterCategory, UtilityKind, UtilityStore, ZoneKind, ZoneStore, DAY_SECONDS, FULL_CONDITION,
};

/// Deterministic fixture seed.
const SEED: u64 = 2026;
/// Simulated economy days in the fixture; drives live condition decay.
const NOW_DAYS: f64 = 30.0;
/// Placement grid spacing in metres.
const SPACING_M: f32 = 12.0;
/// Placement grid spacing as an integer for exact whole-metre coordinates.
const SPACING_I: i64 = 12;
/// Whole-metre offset from a placement centre to an open ground sample.
const OPEN_OFFSET_I: i64 = 6;
/// Placement footprint edge in metres.
const FOOTPRINT_M: f32 = 8.0;
/// Neighborhood radius for park share, industry proximity, and road noise.
const LAND_VALUE_NEIGHBORHOOD_RADIUS_M: f32 = 64.0;

/// Stable FNV-1a 64 offset basis.
const FNV_OFFSET: u64 = 0xcbf2_9ce4_8422_2325;
/// Stable FNV-1a 64 prime.
const FNV_PRIME: u64 = 0x0000_0100_0000_01b3;

/// Default placement count for a full run.
const DEFAULT_PLACEMENTS: usize = 20_000;
/// Default sampled cell count for a full run.
const DEFAULT_CELLS: usize = 1_000;
/// Default measured runs; reported timings are medians.
const DEFAULT_RUNS: usize = 3;
/// Smoke placement count: fast but exercises services, roads, crime, and wear.
const SMOKE_PLACEMENTS: usize = 2_048;
/// Smoke sampled cell count.
const SMOKE_CELLS: usize = 192;
/// Smoke runs; still reports a real median.
const SMOKE_RUNS: usize = 3;
/// Highest supported placement count.
const MAX_PLACEMENTS: usize = 250_000;
/// Highest supported sampled cell count.
const MAX_CELLS: usize = 1_000_000;
/// Highest supported run count.
const MAX_RUNS: usize = 100;
/// Cap on placements * cells to keep an accidental argument from running for
/// hours; memory is bounded independently by the fixture and sample caps.
const MAX_WORK: usize = 500_000_000;

/// Pinned smoke fixture identity. Update only for an intentional fixture or
/// formula change, and update the docs/15 line with it.
const SMOKE_CELL_CHECKSUM: u64 = 0x14c8_9240_ef85_e44c;
const SMOKE_STATE_CHECKSUM: u64 = 0x4c4f_321c_5d84_ff67;
const SMOKE_DERIVED_CHECKSUM: u64 = 0xae00_e65b_ebeb_8714;

/// Stable diagnostic failure line.
#[derive(Debug)]
struct Failure {
    code: &'static str,
    message: String,
}

impl Failure {
    fn new(code: &'static str, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }
}

#[derive(Debug)]
struct Config {
    smoke: bool,
    placements: usize,
    cells: usize,
    runs: usize,
}

/// Deterministic fixture stores mirroring the bridge's land-value inputs.
struct Fixture {
    seed: u64,
    side: usize,
    now_s: f64,
    placements: PlacementStore,
    construction: ConstructionStore,
    services: ServiceStore,
    utilities: UtilityStore,
    zones: ZoneStore,
    roads: RoadStore,
    settlements: SettlementStore,
    crime: CrimeStore,
    economy: Economy,
    completed_placements: usize,
    incomplete_placements: usize,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct StoreChecksums {
    placements: u64,
    roads: u64,
    construction: u64,
    economy: u64,
    services: u64,
    utilities: u64,
    zones: u64,
    settlements: u64,
    crime: u64,
}

impl Fixture {
    fn checksums(&self) -> StoreChecksums {
        StoreChecksums {
            placements: self.placements.checksum(),
            roads: self.roads.checksum(),
            construction: self.construction.checksum(),
            economy: self.economy.checksum(),
            services: self.services.checksum(),
            utilities: self.utilities.checksum(),
            zones: self.zones.checksum(),
            settlements: self.settlements.checksum(),
            crime: self.crime.checksum(),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum SampleKind {
    Center,
    Open,
    Grid,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct SampleCell {
    x: i64,
    z: i64,
    kind: SampleKind,
    expected_placement: Option<u64>,
}

struct Samples {
    cells: Vec<SampleCell>,
    centers: usize,
    open: usize,
    grid: usize,
}

/// Narrow deterministic counters for the sampled per-cell query pass.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
struct QueryCounters {
    occupied_cells: usize,
    open_ground_cells: usize,
    tracked_crime_cells: usize,
    untracked_crime_cells: usize,
    penalized_cells: usize,
    industry_cells: usize,
    road_noise_cells: usize,
    park_cells: usize,
    worn_cells: usize,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct QueryRun {
    cells: usize,
    counters: QueryCounters,
    checksum: u64,
}

/// Engine-free mirror of the bridge `LandValueCellReport` fields used by the
/// benchmark (available is always true for the loaded fixture).
#[derive(Debug, Clone, Copy, PartialEq)]
struct CellReport {
    placement_id: Option<u64>,
    input: LandValueInput,
    score: f32,
    crime_tracked: bool,
    crime_land_value_penalty: f64,
}

#[derive(Debug, Clone, Copy, PartialEq)]
struct DerivedRow {
    placement_id: u64,
    value: f32,
    rent: f64,
    area_m2: f32,
    kind: RentKind,
    input: LandValueInput,
}

#[derive(Debug, Clone, Copy, PartialEq)]
struct StateSummary {
    rows: usize,
    land_value_total: f64,
    rent_total: f64,
    land_value_checksum: u64,
    derived_checksum: u64,
}

struct StateOutput {
    rows: Vec<DerivedRow>,
    summary: StateSummary,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct ParityCounts {
    center_checks: usize,
    open_ground_checks: usize,
}

fn main() {
    if let Err(failure) = run() {
        // One line, no spaces in code, message last so it may contain spaces.
        eprintln!(
            "LAND_VALUE_CELL_BENCH status=error code={} message={}",
            failure.code, failure.message
        );
        std::process::exit(2);
    }
}

fn run() -> Result<(), Failure> {
    let Some(config) = parse_config()? else {
        return Ok(());
    };

    let fixture = build_fixture(&config)?;
    let before = fixture.checksums();
    let samples = build_samples(&fixture, config.cells)?;

    // Baseline cached state: one full refresh plus the derived row payload
    // equivalent to the bridge's `land_value_state()`.
    let mut baseline_store = LandValueStore::new(SEED);
    let baseline_rows =
        refresh_land_value_store(&fixture, SEED, fixture.now_s, &mut baseline_store)?;
    if baseline_rows != fixture.completed_placements {
        return Err(Failure::new(
            "land_value_cell_bench.state_rows",
            format!(
                "refresh cached {baseline_rows} rows, expected {} completed placements",
                fixture.completed_placements
            ),
        ));
    }
    baseline_store
        .validate()
        .map_err(|error| Failure::new("land_value_cell_bench.invalid_store", error.to_string()))?;
    let baseline_state = derive_land_value_state(&fixture, &baseline_store);
    if baseline_state.summary.rows != fixture.completed_placements {
        return Err(Failure::new(
            "land_value_cell_bench.state_rows",
            format!(
                "state derived {} rows, expected {}",
                baseline_state.summary.rows, fixture.completed_placements
            ),
        ));
    }
    let baseline_store_checksum = baseline_store.checksum();

    let parity = verify_parity(&fixture, &baseline_store, &baseline_state.rows, &samples)?;

    let invalid_queries = count_invalid_queries()?;

    let mut cell_samples = Vec::with_capacity(config.runs);
    let mut refresh_samples = Vec::with_capacity(config.runs);
    let mut state_samples = Vec::with_capacity(config.runs);
    let mut expected_query: Option<QueryRun> = None;
    let mut expected_state: Option<StateSummary> = None;

    for _ in 0..config.runs {
        let start = Instant::now();
        let query = query_cells(&fixture, &samples)?;
        cell_samples.push(elapsed_ms(start));

        match &expected_query {
            Some(previous) => {
                if previous != &query {
                    return Err(Failure::new(
                        "land_value_cell_bench.unstable_query",
                        format!("cell query changed from {previous:?} to {query:?}"),
                    ));
                }
            }
            None => expected_query = Some(query),
        }

        let start = Instant::now();
        let mut run_store = LandValueStore::new(SEED);
        let run_rows = refresh_land_value_store(&fixture, SEED, fixture.now_s, &mut run_store)?;
        refresh_samples.push(elapsed_ms(start));
        if run_rows != baseline_rows {
            return Err(Failure::new(
                "land_value_cell_bench.unstable_refresh",
                format!("refresh cached {run_rows} rows, baseline {baseline_rows}"),
            ));
        }

        let start = Instant::now();
        let state = derive_land_value_state(&fixture, &run_store);
        state_samples.push(elapsed_ms(start));

        if state.rows != baseline_state.rows
            || state.summary != baseline_state.summary
            || run_store.checksum() != baseline_store_checksum
        {
            return Err(Failure::new(
                "land_value_cell_bench.unstable_state",
                "refreshed state differs from the baseline cached state".to_owned(),
            ));
        }
        match &expected_state {
            Some(previous) => {
                if previous != &state.summary {
                    return Err(Failure::new(
                        "land_value_cell_bench.unstable_state",
                        format!(
                            "derived state changed from {previous:?} to {:?}",
                            state.summary
                        ),
                    ));
                }
            }
            None => expected_state = Some(state.summary),
        }
    }

    // Every query and refresh was read-only: fixture stores and the baseline
    // cached land-value store must still have their exact original checksums.
    let after = fixture.checksums();
    if after != before {
        return Err(Failure::new(
            "land_value_cell_bench.readonly",
            format!("fixture checksums changed from {before:?} to {after:?}"),
        ));
    }
    let after_store = derive_land_value_state(&fixture, &baseline_store);
    if baseline_store.checksum() != baseline_store_checksum
        || after_store.summary != baseline_state.summary
    {
        return Err(Failure::new(
            "land_value_cell_bench.readonly",
            "baseline land-value store changed during read-only queries".to_owned(),
        ));
    }

    let query = expected_query.ok_or_else(|| {
        Failure::new(
            "land_value_cell_bench.missing_result",
            "no measured query run completed",
        )
    })?;

    if config.smoke
        && config.placements == SMOKE_PLACEMENTS
        && config.cells == SMOKE_CELLS
        && config.runs == SMOKE_RUNS
    {
        verify_smoke_pins(&query, &baseline_state.summary)?;
    }

    let cell_ms = median(&cell_samples);
    let refresh_ms = median(&refresh_samples);
    let state_ms = median(&state_samples);
    let cells = query.cells.max(1) as f64;
    let rows = baseline_state.summary.rows.max(1) as f64;
    println!(
        "timings_ms machine=local cell_ms={:.4} ns_per_cell={:.2} refresh_ms={:.4} \
         refresh_ns_per_row={:.1} state_ms={:.4} state_ns_per_row={:.1}",
        cell_ms,
        cell_ms * 1_000_000.0 / cells,
        refresh_ms,
        refresh_ms * 1_000_000.0 / rows,
        state_ms,
        state_ms * 1_000_000.0 / rows,
    );

    let c = query.counters;
    println!(
        "LAND_VALUE_CELL_BENCH placements={} completed={} incomplete={} roads={} \
         services={} utilities={} zone_cells={} settlements={} cells={} runs={} \
         sample_centers={} sample_open={} sample_grid={} occupied_cells={} \
         open_ground_cells={} center_parity={} open_ground_parity={} \
         signals_parity=1 rents_parity=1 \
         tracked_crime_cells={} untracked_crime_cells={} penalized_cells={} \
         industry_cells={} road_noise_cells={} park_cells={} worn_cells={} \
         invalid_queries={} cell_checksum=0x{:016x} state_rows={} \
         land_value_total={:.3} rent_total={:.3} land_value_checksum=0x{:016x} \
         state_derived_checksum=0x{:016x} placement_checksum=0x{:016x} \
         road_checksum=0x{:016x} construction_checksum=0x{:016x} \
         economy_checksum=0x{:016x} services_checksum=0x{:016x} \
         utilities_checksum=0x{:016x} zones_checksum=0x{:016x} \
         settlements_checksum=0x{:016x} crime_checksum=0x{:016x} parity=1 \
         readonly=1 status=ok",
        config.placements,
        fixture.completed_placements,
        fixture.incomplete_placements,
        fixture.roads.roads.len(),
        fixture.services.site_count(),
        fixture.utilities.site_count(),
        fixture.zones.count(),
        fixture.settlements.count(),
        query.cells,
        config.runs,
        samples.centers,
        samples.open,
        samples.grid,
        c.occupied_cells,
        c.open_ground_cells,
        parity.center_checks,
        parity.open_ground_checks,
        c.tracked_crime_cells,
        c.untracked_crime_cells,
        c.penalized_cells,
        c.industry_cells,
        c.road_noise_cells,
        c.park_cells,
        c.worn_cells,
        invalid_queries,
        query.checksum,
        baseline_state.summary.rows,
        baseline_state.summary.land_value_total,
        baseline_state.summary.rent_total,
        baseline_store_checksum,
        baseline_state.summary.derived_checksum,
        before.placements,
        before.roads,
        before.construction,
        before.economy,
        before.services,
        before.utilities,
        before.zones,
        before.settlements,
        before.crime,
    );
    Ok(())
}

/// Build the deterministic large fixture.
fn build_fixture(config: &Config) -> Result<Fixture, Failure> {
    let placements_count = config.placements;
    let side = (placements_count as f64).sqrt().ceil().max(1.0) as usize;
    let mut placements = PlacementStore::new(SEED);
    placements.placements.reserve(placements_count);

    let template = Placement {
        id: 1,
        blueprint_id: "base:cottage".to_string(),
        blueprint_hash: "blake3:land-value-cell-bench".to_string(),
        blueprint_path: "/tmp/land_value_cell_bench.tsbp".to_string(),
        blueprint_ref: None,
        name: "Land Value Bench".to_string(),
        center: [0.0, 40.0, 0.0],
        rotation_deg: 0,
        footprint_m: [FOOTPRINT_M, FOOTPRINT_M],
        bounds_m: [FOOTPRINT_M, 6.0, FOOTPRINT_M],
        foundation_m: 0.0,
        material_cost: 100.0,
        resident_capacity: 4,
        job_slots: 0,
        solid_voxels: 100,
        structure: None,
        condition: FULL_CONDITION,
        condition_at_s: None,
        upgrade_tier: 0,
    };

    for index in 0..placements_count {
        let mut placement = template.clone();
        placement.id = index as u64 + 1;
        placement.name = format!("Land Value {}", placement.id);
        let col = index % side;
        let row = index / side;
        placement.center = [col as f32 * SPACING_M, 40.0, row as f32 * SPACING_M];
        if index % 5 == 0 {
            placement.blueprint_id = "base:workshop".to_string();
            placement.resident_capacity = 0;
            placement.job_slots = 4;
        }
        if index % 13 == 7 {
            placement.condition = 0.65;
            placement.condition_at_s = Some(0.0);
        } else if index % 29 == 11 {
            placement.condition = 0.35;
            placement.condition_at_s = Some(0.0);
        }
        placements.placements.push(placement);
    }
    placements.next_id = placements_count as u64 + 1;
    placements.invalidate_query_index();

    let mut construction = ConstructionStore::new(4, 1_000_000);
    let mut completed_placements = 0usize;
    let mut incomplete_placements = 0usize;
    for placement in &placements.placements {
        construction.add_site(placement.id, 100).map_err(|error| {
            Failure::new("land_value_cell_bench.construction", error.to_string())
        })?;
        let site = construction
            .site_mut(placement.id)
            .expect("just inserted construction site");
        if placement.id % 17 == 0 {
            incomplete_placements += 1;
        } else {
            site.phase = ConstructionPhase::Complete;
            site.phase_progress = 1.0;
            site.completed_at_s = Some(0.0);
            completed_placements += 1;
        }
    }

    let mut services = ServiceStore::new(SEED);
    let mut utilities = UtilityStore::new(SEED);
    let mut next_site_id = placements_count as u64 + 1;
    let site_step = (side / 3).max(4);
    let mut site_index = 0usize;
    for row in (0..side).step_by(site_step) {
        for col in (0..side).step_by(site_step) {
            let x = col as f32 * SPACING_M;
            let z = row as f32 * SPACING_M;
            let tier = match site_index % 3 {
                0 => ServiceTier::Basic,
                1 => ServiceTier::Improved,
                _ => ServiceTier::Advanced,
            };
            for (kind_index, kind) in ServiceKind::ALL.into_iter().enumerate() {
                let offset = kind_index as f32 * 48.0;
                let center = [x + offset, 0.0, z + offset];
                let id = next_site_id;
                next_site_id += 1;
                services.add_site(id, kind, tier, center).map_err(|error| {
                    Failure::new("land_value_cell_bench.services", error.to_string())
                })?;
            }
            for (kind_index, kind) in UtilityKind::ALL.into_iter().enumerate() {
                let offset = kind_index as f32 * 36.0 - 18.0;
                let center = [x + offset, 0.0, z - offset];
                let id = next_site_id;
                next_site_id += 1;
                utilities.add_site(id, kind, center).map_err(|error| {
                    Failure::new("land_value_cell_bench.utilities", error.to_string())
                })?;
            }
            site_index += 1;
        }
    }

    let mut zones = ZoneStore::new(SEED);
    let mut park_cells = Vec::new();
    let mut residential_cells = Vec::new();
    let mut industrial_cells = Vec::new();
    for (index, placement) in placements.placements.iter().enumerate() {
        let cell_x = (placement.center[0] / 4.0) as i32;
        let cell_z = (placement.center[2] / 4.0) as i32;
        if index % 37 == 0 {
            park_cells.push([cell_x, cell_z]);
        } else if index % 71 == 0 {
            residential_cells.push([cell_x, cell_z]);
        } else if index % 113 == 0 {
            industrial_cells.push([cell_x, cell_z]);
        }
    }
    for (cells, kind) in [
        (&park_cells, ZoneKind::Park),
        (&residential_cells, ZoneKind::Residential),
        (&industrial_cells, ZoneKind::Industrial),
    ] {
        if !cells.is_empty() {
            zones
                .paint(cells, kind)
                .map_err(|error| Failure::new("land_value_cell_bench.zones", error.to_string()))?;
        }
    }

    let extent_i = (side.saturating_sub(1) as i64) * SPACING_I;
    let mut roads = RoadStore::new(SEED);
    if extent_i >= 2 {
        let road_step = (side / 8).max(4);
        let max_segment_m = 480_i64;
        let lines: Vec<i64> = (0..side)
            .step_by(road_step)
            .map(|grid| grid as i64 * SPACING_I + OPEN_OFFSET_I)
            .collect();
        for coord in lines {
            for chunk_start in (0..extent_i).step_by(max_segment_m as usize) {
                let start = chunk_start;
                let end = (start + max_segment_m).min(extent_i);
                if end <= start {
                    continue;
                }
                let coord_i32 = coord as i32;
                let start_i32 = start as i32;
                let end_i32 = end as i32;
                roads
                    .add(
                        &RoadRequest {
                            start: [coord_i32, start_i32],
                            end: [coord_i32, end_i32],
                            width_m: 8,
                            one_way: false,
                        },
                        |_, _| 40,
                    )
                    .map_err(|error| {
                        Failure::new("land_value_cell_bench.roads", error.to_string())
                    })?;
                roads
                    .add(
                        &RoadRequest {
                            start: [start_i32, coord_i32],
                            end: [end_i32, coord_i32],
                            width_m: 8,
                            one_way: false,
                        },
                        |_, _| 40,
                    )
                    .map_err(|error| {
                        Failure::new("land_value_cell_bench.roads", error.to_string())
                    })?;
            }
        }
    }

    let mut settlements = SettlementStore::new(SEED);
    let extent_i32 = extent_i as i32;
    let radius_m = ((extent_i32 / 3).clamp(16, 2_000)) as u32;
    for (name, center) in [
        ("Bench Alpha", [extent_i32 / 4, extent_i32 / 4]),
        ("Bench Beta", [extent_i32 * 3 / 4, extent_i32 * 3 / 4]),
        ("Bench Gamma", [extent_i32 * 3 / 4, extent_i32 / 4]),
    ] {
        settlements
            .found(&SettlementRequest {
                name: name.to_string(),
                owner: "bench".to_string(),
                center,
                radius_m,
            })
            .map_err(|error| {
                Failure::new("land_value_cell_bench.settlements", error.to_string())
            })?;
    }

    let mut crime = CrimeStore::new(SEED);
    crime.day = 7;
    for (settlement_id, rate, safety) in [(1_u64, 0.35_f64, 0.72_f64), (2_u64, 0.60, 0.50)] {
        crime.settlements.insert(
            settlement_id,
            CrimeState {
                covered: true,
                rate,
                safety,
                incidents: 11,
            },
        );
    }
    crime
        .validate()
        .map_err(|error| Failure::new("land_value_cell_bench.crime", error.to_string()))?;

    let mut economy = Economy::new(SEED);
    economy.days_elapsed = NOW_DAYS;
    let now_s = economy.days_elapsed * DAY_SECONDS;

    Ok(Fixture {
        seed: SEED,
        side,
        now_s,
        placements,
        construction,
        services,
        utilities,
        zones,
        roads,
        settlements,
        crime,
        economy,
        completed_placements,
        incomplete_placements,
    })
}

/// Build deterministic whole-metre sample cells split across completed
/// placement centres, guaranteed open ground between placement centres, and a
/// coarse world grid spanning the fixture plus a margin.
fn build_samples(fixture: &Fixture, cells: usize) -> Result<Samples, Failure> {
    let completed: Vec<&Placement> = fixture
        .placements
        .placements
        .iter()
        .filter(|placement| {
            fixture
                .construction
                .site(placement.id)
                .is_some_and(|site| site.is_complete())
        })
        .collect();
    if completed.is_empty() {
        return Err(Failure::new(
            "land_value_cell_bench.no_completed",
            "fixture has no completed placements to sample",
        ));
    }

    let center_target = cells.div_ceil(3);
    let remaining = cells - center_target;
    let open_target = remaining.div_ceil(2);
    let grid_target = remaining - open_target;

    let mut samples = Vec::with_capacity(cells);
    for index in 0..center_target {
        let completed_index = index * completed.len() / center_target;
        let placement = completed[completed_index];
        samples.push(SampleCell {
            x: placement.center[0].round() as i64,
            z: placement.center[2].round() as i64,
            kind: SampleKind::Center,
            expected_placement: Some(placement.id),
        });
    }
    for index in 0..open_target {
        let col = index % fixture.side;
        let row = (index / fixture.side) % fixture.side;
        samples.push(SampleCell {
            x: col as i64 * SPACING_I + OPEN_OFFSET_I,
            z: row as i64 * SPACING_I + OPEN_OFFSET_I,
            kind: SampleKind::Open,
            expected_placement: None,
        });
    }
    let extent_i = (fixture.side.saturating_sub(1) as i64) * SPACING_I;
    let span = extent_i + 480;
    let grid_side = ceil_sqrt(grid_target);
    let denominator = (grid_side.saturating_sub(1)).max(1) as i64;
    for index in 0..grid_target {
        let gx = (index % grid_side) as i64;
        let gz = (index / grid_side) as i64;
        samples.push(SampleCell {
            x: -240 + gx * span / denominator,
            z: -240 + gz * span / denominator,
            kind: SampleKind::Grid,
            expected_placement: None,
        });
    }
    debug_assert_eq!(samples.len(), cells);
    Ok(Samples {
        cells: samples,
        centers: center_target,
        open: open_target,
        grid: grid_target,
    })
}

fn ceil_sqrt(value: usize) -> usize {
    if value == 0 {
        return 1;
    }
    let mut root = 0usize;
    while root * root < value {
        root += 1;
    }
    root
}

/// Mirror the bridge's seed and whole-metre coordinate validation.
fn validate_cell_query(
    seed: i64,
    cell_x: f64,
    cell_z: f64,
) -> Result<(u64, i64, i64), &'static str> {
    let seed = u64::try_from(seed).map_err(|_| "invalid_seed")?;
    for value in [cell_x, cell_z] {
        if !value.is_finite() || value.fract() != 0.0 {
            return Err("invalid_coordinate");
        }
        if value.abs() > f64::from(core_city::MAX_WORLD_COORD_M) {
            return Err("coordinate_out_of_range");
        }
    }
    Ok((seed, cell_x as i64, cell_z as i64))
}

fn count_invalid_queries() -> Result<usize, Failure> {
    let seed = SEED as i64;
    let cases = [
        (-1_i64, 0.0_f64, 0.0_f64, "invalid_seed"),
        (seed, f64::NAN, 0.0, "invalid_coordinate"),
        (seed, 0.0, 1.5, "invalid_coordinate"),
        (seed, 1_000_001.0, 0.0, "coordinate_out_of_range"),
        (seed, 0.0, -1_000_001.0, "coordinate_out_of_range"),
        (seed, f64::INFINITY, 0.0, "invalid_coordinate"),
    ];
    let mut rejected = 0usize;
    for (seed_arg, x, z, expected_code) in cases {
        match validate_cell_query(seed_arg, x, z) {
            Err(code) if code == expected_code => rejected += 1,
            other => {
                return Err(Failure::new(
                    "land_value_cell_bench.invalid_query",
                    format!(
                        "invalid query ({seed_arg}, {x}, {z}) returned {other:?}, expected {expected_code}"
                    ),
                ));
            }
        }
    }
    Ok(rejected)
}

/// Run the read-only cell query across every sampled cell and return narrow
/// counters plus a canonical checksum over all per-cell checksums.
fn query_cells(fixture: &Fixture, samples: &Samples) -> Result<QueryRun, Failure> {
    let mut hash = FNV_OFFSET;
    let mut counters = QueryCounters::default();
    for sample in &samples.cells {
        let report = land_value_cell_report(fixture, SEED, sample.x, sample.z)?;
        let cell_checksum = land_value_cell_checksum(
            SEED,
            sample.x,
            sample.z,
            report.placement_id,
            Some(&report.input),
            Some(report.score),
        );
        fnv1a_push(&mut hash, &sample.x.to_le_bytes());
        fnv1a_push(&mut hash, &sample.z.to_le_bytes());
        fnv1a_push(&mut hash, &cell_checksum.to_le_bytes());
        black_box(cell_checksum);

        match report.placement_id {
            Some(_) => counters.occupied_cells += 1,
            None => counters.open_ground_cells += 1,
        }
        if report.crime_tracked {
            counters.tracked_crime_cells += 1;
        } else {
            counters.untracked_crime_cells += 1;
        }
        if report.crime_land_value_penalty != 1.0 {
            counters.penalized_cells += 1;
        }
        if report.input.industry_proximity > 0.0 {
            counters.industry_cells += 1;
        }
        if report.input.road_noise > 0.0 {
            counters.road_noise_cells += 1;
        }
        if report.input.park_share > 0.0 {
            counters.park_cells += 1;
        }
        if report.input.condition < 1.0 {
            counters.worn_cells += 1;
        }
    }
    Ok(QueryRun {
        cells: samples.cells.len(),
        counters,
        checksum: hash,
    })
}

/// Verify sampled placement centres against the cached rows and signals, and
/// open-ground samples against the pristine open-ground invariant.
fn verify_parity(
    fixture: &Fixture,
    store: &LandValueStore,
    derived_rows: &[DerivedRow],
    samples: &Samples,
) -> Result<ParityCounts, Failure> {
    let rows: BTreeMap<u64, DerivedRow> = derived_rows
        .iter()
        .map(|row| (row.placement_id, *row))
        .collect();
    let mut center_checks = 0usize;
    let mut open_ground_checks = 0usize;
    for sample in &samples.cells {
        match sample.kind {
            SampleKind::Center => {
                let expected_id = sample.expected_placement.ok_or_else(|| {
                    Failure::new(
                        "land_value_cell_bench.parity",
                        "center sample lacks expected placement id",
                    )
                })?;
                let report = land_value_cell_report(fixture, SEED, sample.x, sample.z)?;
                if report.placement_id != Some(expected_id) {
                    return Err(Failure::new(
                        "land_value_cell_bench.parity",
                        format!(
                            "center ({}, {}) occupied by {:?}, expected {expected_id}",
                            sample.x, sample.z, report.placement_id
                        ),
                    ));
                }
                let row = rows.get(&expected_id).ok_or_else(|| {
                    Failure::new(
                        "land_value_cell_bench.parity",
                        format!("placement {expected_id} missing from cached rows"),
                    )
                })?;
                let entry = store.entry(expected_id).ok_or_else(|| {
                    Failure::new(
                        "land_value_cell_bench.parity",
                        format!("placement {expected_id} missing from cached store"),
                    )
                })?;
                if report.score.to_bits() != row.value.to_bits()
                    || report.input != row.input
                    || entry.input != report.input
                    || core_city::land_value(&entry.input).to_bits() != entry.value.to_bits()
                {
                    return Err(Failure::new(
                        "land_value_cell_bench.parity",
                        format!("placement {expected_id} cell and cached row fields differ"),
                    ));
                }
                let row_rent = monthly_rent(row.area_m2, row.value, row.kind);
                let res_rent = monthly_rent(1.0, report.score, RentKind::Residential);
                let biz_rent = monthly_rent(1.0, report.score, RentKind::Business);
                if row.rent.to_bits() != row_rent.to_bits()
                    || res_rent.to_bits()
                        != monthly_rent(1.0, row.value, RentKind::Residential).to_bits()
                    || biz_rent.to_bits()
                        != monthly_rent(1.0, row.value, RentKind::Business).to_bits()
                {
                    return Err(Failure::new(
                        "land_value_cell_bench.parity",
                        format!("placement {expected_id} cell and cached rents differ"),
                    ));
                }
                center_checks += 1;
            }
            SampleKind::Open => {
                let report = land_value_cell_report(fixture, SEED, sample.x, sample.z)?;
                if report.placement_id.is_some() || report.input.condition != 1.0 {
                    return Err(Failure::new(
                        "land_value_cell_bench.parity",
                        format!(
                            "open-ground cell ({}, {}) returned placement {:?} condition {}",
                            sample.x, sample.z, report.placement_id, report.input.condition
                        ),
                    ));
                }
                open_ground_checks += 1;
            }
            SampleKind::Grid => {}
        }
    }
    Ok(ParityCounts {
        center_checks,
        open_ground_checks,
    })
}

/// Engine-free mirror of the bridge `land_value_cell_report` read path.
fn land_value_cell_report(
    fixture: &Fixture,
    seed: u64,
    cell_x: i64,
    cell_z: i64,
) -> Result<CellReport, Failure> {
    let point = [cell_x as f32, cell_z as f32];
    if fixture.placements.seed != seed
        || fixture.roads.seed != seed
        || fixture.settlements.seed != seed
        || fixture.services.seed != seed
        || fixture.utilities.seed != seed
        || fixture.zones.seed != seed
        || fixture.crime.seed != seed
    {
        return Err(Failure::new(
            "land_value_cell_bench.seed_mismatch",
            "fixture stores belong to a different seed",
        ));
    }

    let mut industry_centers: Vec<(u64, [f32; 2])> = Vec::new();
    let mut occupying: Option<(u64, f32)> = None;
    for placement in &fixture.placements.placements {
        let Some(site) = fixture.construction.site(placement.id) else {
            continue;
        };
        if !site.is_complete() {
            continue;
        }
        let center = [placement.center[0], placement.center[2]];
        if placement_is_industry(placement, Some(&fixture.services), Some(&fixture.utilities)) {
            industry_centers.push((placement.id, center));
        }
        let half_x = if placement.footprint_m[0].is_finite() {
            (placement.footprint_m[0] * 0.5).max(0.0)
        } else {
            0.0
        };
        let half_z = if placement.footprint_m[1].is_finite() {
            (placement.footprint_m[1] * 0.5).max(0.0)
        } else {
            0.0
        };
        let contains =
            (center[0] - point[0]).abs() <= half_x && (center[1] - point[1]).abs() <= half_z;
        if contains && occupying.is_none_or(|(current_id, _)| placement.id < current_id) {
            occupying = Some((
                placement.id,
                placement.condition_at(site.completed_at_s, fixture.now_s),
            ));
        }
    }
    let (placement_id, condition) = match occupying {
        Some((id, condition)) => (Some(id), condition),
        None => (None, 1.0),
    };
    let school_coverage =
        service_coverage_at(Some(&fixture.services), seed, point, ServiceKind::School);
    let clinic_coverage =
        service_coverage_at(Some(&fixture.services), seed, point, ServiceKind::Clinic);
    let fire_coverage =
        service_coverage_at(Some(&fixture.services), seed, point, ServiceKind::Fire);
    let police_coverage =
        service_coverage_at(Some(&fixture.services), seed, point, ServiceKind::Police);
    let water_coverage =
        utility_coverage_at(Some(&fixture.utilities), seed, point, UtilityKind::Water);
    let power_coverage =
        utility_coverage_at(Some(&fixture.utilities), seed, point, UtilityKind::Power);
    let park_share = park_share_at(Some(&fixture.zones), seed, point);
    let industry_proximity =
        industry_proximity_at(&industry_centers, placement_id.unwrap_or(u64::MAX), point);
    let road_noise = road_noise_at(Some(&fixture.roads), seed, point);
    let settlement_id = settlement_id_at_cell(Some(&fixture.settlements), seed, cell_x, cell_z);
    let crime_state = tracked_crime_state_for(Some(&fixture.crime), seed, settlement_id);
    let base_input = LandValueInput {
        school_coverage,
        clinic_coverage,
        fire_coverage,
        police_coverage,
        water_coverage,
        power_coverage,
        park_share,
        crime_safety: police_coverage,
        industry_proximity,
        road_noise,
        condition,
    };
    let (input, crime_tracked, crime_land_value_penalty) =
        land_value_input_with_crime(base_input, crime_state);
    let score = core_city::land_value_with_penalty(&input, crime_land_value_penalty);
    Ok(CellReport {
        placement_id,
        input,
        score,
        crime_tracked,
        crime_land_value_penalty,
    })
}

/// Mirror of the bridge `refresh_land_values` cache update into `store`.
fn refresh_land_value_store(
    fixture: &Fixture,
    seed: u64,
    now_s: f64,
    store: &mut LandValueStore,
) -> Result<usize, Failure> {
    if fixture.placements.seed != seed
        || fixture.roads.seed != seed
        || fixture.settlements.seed != seed
        || fixture.services.seed != seed
        || fixture.utilities.seed != seed
        || fixture.zones.seed != seed
        || fixture.crime.seed != seed
        || store.seed != seed
    {
        return Err(Failure::new(
            "land_value_cell_bench.seed_mismatch",
            "fixture or land-value store belongs to a different seed",
        ));
    }
    let completed: Vec<&Placement> = fixture
        .placements
        .placements
        .iter()
        .filter(|placement| {
            fixture
                .construction
                .site(placement.id)
                .is_some_and(|site| site.is_complete())
        })
        .collect();
    let industry_centers: Vec<(u64, [f32; 2])> = completed
        .iter()
        .filter(|placement| {
            placement_is_industry(placement, Some(&fixture.services), Some(&fixture.utilities))
        })
        .map(|placement| (placement.id, [placement.center[0], placement.center[2]]))
        .collect();
    let mut updates = Vec::with_capacity(completed.len());
    for placement in completed {
        let Some(site) = fixture.construction.site(placement.id) else {
            continue;
        };
        let point = [placement.center[0], placement.center[2]];
        let school_coverage =
            service_coverage_at(Some(&fixture.services), seed, point, ServiceKind::School);
        let clinic_coverage =
            service_coverage_at(Some(&fixture.services), seed, point, ServiceKind::Clinic);
        let fire_coverage =
            service_coverage_at(Some(&fixture.services), seed, point, ServiceKind::Fire);
        let police_coverage =
            service_coverage_at(Some(&fixture.services), seed, point, ServiceKind::Police);
        let water_coverage =
            utility_coverage_at(Some(&fixture.utilities), seed, point, UtilityKind::Water);
        let power_coverage =
            utility_coverage_at(Some(&fixture.utilities), seed, point, UtilityKind::Power);
        let park_share = park_share_at(Some(&fixture.zones), seed, point);
        let industry_proximity = industry_proximity_at(&industry_centers, placement.id, point);
        let road_noise = road_noise_at(Some(&fixture.roads), seed, point);
        let condition = placement.condition_at(site.completed_at_s, now_s);
        let settlement_id =
            settlement_id_at_world_pos(Some(&fixture.settlements), seed, point[0], point[1]);
        let crime_state = tracked_crime_state_for(Some(&fixture.crime), seed, settlement_id);
        let base_input = LandValueInput {
            school_coverage,
            clinic_coverage,
            fire_coverage,
            police_coverage,
            water_coverage,
            power_coverage,
            park_share,
            crime_safety: police_coverage,
            industry_proximity,
            road_noise,
            condition,
        };
        let (input, _, _) = land_value_input_with_crime(base_input, crime_state);
        updates.push((
            placement.id,
            placement_area_m2(placement),
            placement_rent_kind(placement),
            input,
        ));
    }
    if updates.is_empty() {
        store.clear();
        return Ok(0);
    }
    let live: BTreeSet<u64> = updates.iter().map(|(id, _, _, _)| *id).collect();
    let stale: Vec<u64> = store
        .iter()
        .map(|(id, _)| id)
        .filter(|id| !live.contains(id))
        .collect();
    for id in stale {
        store.remove_placement(id);
    }
    for (id, area_m2, kind, input) in updates {
        store
            .set_placement(id, area_m2, kind, &input)
            .map_err(|error| {
                Failure::new(
                    "land_value_cell_bench.invalid_land_value",
                    error.to_string(),
                )
            })?;
    }
    Ok(store.count())
}

/// Derive cached rows, totals, and checksum equivalent to the bridge
/// `land_value_state()` payload.
fn derive_land_value_state(fixture: &Fixture, store: &LandValueStore) -> StateOutput {
    let penalties = land_value_crime_penalties(
        fixture.seed,
        store,
        Some(&fixture.placements),
        Some(&fixture.settlements),
        Some(&fixture.crime),
    );
    let rows = land_value_derived_rows(store, &penalties);
    let (land_value_total, rent_total) = land_value_totals_from_rows(&rows);
    let derived_checksum = derived_rows_checksum(&rows, land_value_total, rent_total);
    StateOutput {
        summary: StateSummary {
            rows: rows.len(),
            land_value_total,
            rent_total,
            land_value_checksum: store.checksum(),
            derived_checksum,
        },
        rows,
    }
}

fn derived_rows_checksum(rows: &[DerivedRow], land_value_total: f64, rent_total: f64) -> u64 {
    let mut hash = FNV_OFFSET;
    fnv1a_push(&mut hash, &(rows.len() as u64).to_le_bytes());
    for row in rows {
        fnv1a_push(&mut hash, &row.placement_id.to_le_bytes());
        fnv1a_push(&mut hash, &row.value.to_bits().to_le_bytes());
        fnv1a_push(&mut hash, &row.rent.to_bits().to_le_bytes());
        fnv1a_push(&mut hash, &row.area_m2.to_bits().to_le_bytes());
        let kind_tag = match row.kind {
            RentKind::Residential => 0u8,
            RentKind::Business => 1u8,
        };
        fnv1a_push(&mut hash, &[kind_tag]);
        for value in [
            row.input.school_coverage,
            row.input.clinic_coverage,
            row.input.fire_coverage,
            row.input.police_coverage,
            row.input.water_coverage,
            row.input.power_coverage,
            row.input.park_share,
            row.input.crime_safety,
            row.input.industry_proximity,
            row.input.road_noise,
            row.input.condition,
        ] {
            fnv1a_push(&mut hash, &value.to_bits().to_le_bytes());
        }
    }
    fnv1a_push(&mut hash, &land_value_total.to_bits().to_le_bytes());
    fnv1a_push(&mut hash, &rent_total.to_bits().to_le_bytes());
    hash
}

// ---------------------------------------------------------------------------
// Signal helpers mirrored from the bridge's read-only land-value query path.
// ---------------------------------------------------------------------------

fn service_coverage_at(
    store: Option<&ServiceStore>,
    seed: u64,
    point: [f32; 2],
    kind: ServiceKind,
) -> f32 {
    let Some(store) = store.filter(|store| store.seed == seed) else {
        return 0.0;
    };
    let covered = store.sites.values().any(|site| {
        site.kind == kind
            && site.is_operational()
            && site_covers_point(site.center, site.radius_m, point)
    });
    if covered {
        1.0
    } else {
        0.0
    }
}

fn utility_coverage_at(
    store: Option<&UtilityStore>,
    seed: u64,
    point: [f32; 2],
    kind: UtilityKind,
) -> f32 {
    let Some(store) = store.filter(|store| store.seed == seed) else {
        return 0.0;
    };
    let sites = match kind {
        UtilityKind::Water => &store.water_sites,
        UtilityKind::Power => &store.power_sites,
    };
    let covered = sites
        .values()
        .any(|site| site.is_operational() && site_covers_point(site.center, site.radius_m, point));
    if covered {
        1.0
    } else {
        0.0
    }
}

fn park_share_at(store: Option<&ZoneStore>, seed: u64, point: [f32; 2]) -> f32 {
    let Some(store) = store.filter(|store| store.seed == seed) else {
        return 0.0;
    };
    let mix = store.mix_in_circle(point, LAND_VALUE_NEIGHBORHOOD_RADIUS_M);
    let total = mix.total();
    if total == 0 {
        0.0
    } else {
        (mix.park as f64 / total as f64) as f32
    }
}

fn placement_is_industry(
    placement: &Placement,
    services: Option<&ServiceStore>,
    utilities: Option<&UtilityStore>,
) -> bool {
    if let Some(starter) = starter(&placement.blueprint_id) {
        return starter.category == StarterCategory::Industry;
    }
    if placement.job_slots == 0 || placement.resident_capacity > 0 {
        return false;
    }
    let is_service = services.is_some_and(|store| store.sites.contains_key(&placement.id));
    let is_utility = utilities.is_some_and(|store| {
        store.water_sites.contains_key(&placement.id)
            || store.power_sites.contains_key(&placement.id)
    });
    !is_service && !is_utility
}

fn industry_proximity_at(centers: &[(u64, [f32; 2])], placement_id: u64, point: [f32; 2]) -> f32 {
    let mut nearest = LAND_VALUE_NEIGHBORHOOD_RADIUS_M;
    let mut found = false;
    for &(other_id, center) in centers {
        if other_id == placement_id {
            continue;
        }
        let dx = center[0] - point[0];
        let dz = center[1] - point[1];
        let distance = (dx * dx + dz * dz).sqrt();
        if distance < nearest {
            nearest = distance;
            found = true;
        }
    }
    if found {
        (1.0 - nearest / LAND_VALUE_NEIGHBORHOOD_RADIUS_M).clamp(0.0, 1.0)
    } else {
        0.0
    }
}

fn distance_to_road(point: [f32; 2], road: &RoadSegment) -> f32 {
    let (start_x, start_z) = (road.start[0] as f32, road.start[1] as f32);
    let (end_x, end_z) = (road.end[0] as f32, road.end[1] as f32);
    if road.runs_along_x() {
        let min_x = start_x.min(end_x);
        let max_x = start_x.max(end_x);
        let closest_x = point[0].clamp(min_x, max_x);
        let dx = point[0] - closest_x;
        let dz = point[1] - start_z;
        (dx * dx + dz * dz).sqrt()
    } else {
        let min_z = start_z.min(end_z);
        let max_z = start_z.max(end_z);
        let closest_z = point[1].clamp(min_z, max_z);
        let dx = point[0] - start_x;
        let dz = point[1] - closest_z;
        (dx * dx + dz * dz).sqrt()
    }
}

fn road_noise_at(store: Option<&RoadStore>, seed: u64, point: [f32; 2]) -> f32 {
    let Some(store) = store.filter(|store| store.seed == seed) else {
        return 0.0;
    };
    let mut nearest = LAND_VALUE_NEIGHBORHOOD_RADIUS_M;
    for road in &store.roads {
        let edge = (distance_to_road(point, road) - f32::from(road.width_m) * 0.5).max(0.0);
        if edge < nearest {
            nearest = edge;
        }
    }
    (1.0 - nearest / LAND_VALUE_NEIGHBORHOOD_RADIUS_M).clamp(0.0, 1.0)
}

fn settlement_id_at_cell(
    settlements: Option<&SettlementStore>,
    seed: u64,
    cell_x: i64,
    cell_z: i64,
) -> Option<u64> {
    let settlements = settlements.filter(|store| store.seed == seed)?;
    let x = i32::try_from(cell_x).ok()?;
    let z = i32::try_from(cell_z).ok()?;
    settlements.owner_at(x, z).map(|settlement| settlement.id)
}

fn settlement_id_at_world_pos(
    settlements: Option<&SettlementStore>,
    seed: u64,
    x: f32,
    z: f32,
) -> Option<u64> {
    let settlements = settlements.filter(|store| store.seed == seed)?;
    settlements
        .owner_at(x.round() as i32, z.round() as i32)
        .map(|settlement| settlement.id)
}

fn tracked_crime_state_for(
    crime: Option<&CrimeStore>,
    seed: u64,
    settlement_id: Option<u64>,
) -> Option<&CrimeState> {
    let settlement_id = settlement_id?;
    crime
        .filter(|store| store.seed == seed)?
        .settlement(settlement_id)
        .filter(|state| state.covered)
}

fn land_value_input_with_crime(
    input: LandValueInput,
    crime_state: Option<&CrimeState>,
) -> (LandValueInput, bool, f64) {
    match crime_state {
        Some(state) => {
            let mut tracked = input;
            tracked.crime_safety = state.safety as f32;
            let penalty = state.land_value_penalty();
            (tracked.sanitized(), true, penalty)
        }
        None => (input.sanitized(), false, 1.0),
    }
}

fn land_value_crime_penalties(
    seed: u64,
    store: &LandValueStore,
    world: Option<&PlacementStore>,
    settlements: Option<&SettlementStore>,
    crime: Option<&CrimeStore>,
) -> BTreeMap<u64, f64> {
    if store.is_empty() {
        return BTreeMap::new();
    }
    let Some(crime) = crime.filter(|store| store.seed == seed && !store.is_neutral()) else {
        return BTreeMap::new();
    };
    let Some(settlements) = settlements.filter(|store| store.seed == seed) else {
        return BTreeMap::new();
    };
    let Some(world) = world.filter(|store| store.seed == seed) else {
        return BTreeMap::new();
    };
    let mut penalties = BTreeMap::new();
    for placement in &world.placements {
        if store.entry(placement.id).is_none() {
            continue;
        }
        let x = placement.center[0].round() as i32;
        let z = placement.center[2].round() as i32;
        let Some(settlement) = settlements.owner_at(x, z) else {
            continue;
        };
        let Some(state) = crime
            .settlement(settlement.id)
            .filter(|state| state.covered)
        else {
            continue;
        };
        let penalty = state.land_value_penalty();
        if penalty != 1.0 {
            penalties.insert(placement.id, penalty);
        }
    }
    penalties
}

fn land_value_derived_rows(
    store: &LandValueStore,
    penalties: &BTreeMap<u64, f64>,
) -> Vec<DerivedRow> {
    store
        .iter()
        .map(|(placement_id, entry)| {
            let penalty = penalties.get(&placement_id).copied().unwrap_or(1.0);
            let value = store
                .penalized_value_at(placement_id, penalty)
                .unwrap_or(entry.value);
            let rent = store
                .penalized_rent_at(placement_id, penalty)
                .unwrap_or(entry.rent);
            DerivedRow {
                placement_id,
                value,
                rent,
                area_m2: entry.area_m2,
                kind: entry.kind,
                input: entry.input,
            }
        })
        .collect()
}

fn land_value_totals_from_rows(rows: &[DerivedRow]) -> (f64, f64) {
    rows.iter().fold((0.0, 0.0), |(values, rents), row| {
        (values + f64::from(row.value), rents + row.rent)
    })
}

fn placement_area_m2(placement: &Placement) -> f32 {
    let area = placement.footprint_m[0] * placement.footprint_m[1];
    if area.is_finite() {
        area.max(0.0)
    } else {
        0.0
    }
}

fn placement_rent_kind(placement: &Placement) -> RentKind {
    if placement.resident_capacity > 0 {
        RentKind::Residential
    } else if placement.job_slots > 0 {
        RentKind::Business
    } else {
        RentKind::Residential
    }
}

fn site_covers_point(center: [f32; 3], radius_m: f32, point: [f32; 2]) -> bool {
    if !center.iter().all(|value| value.is_finite())
        || !radius_m.is_finite()
        || !point.iter().all(|value| value.is_finite())
    {
        return false;
    }
    let dx = f64::from(center[0]) - f64::from(point[0]);
    let dz = f64::from(center[2]) - f64::from(point[1]);
    let radius = f64::from(radius_m);
    dx * dx + dz * dz <= radius * radius
}

/// Mirror of the bridge's per-cell checksum (FNV-1a over all report fields).
fn land_value_cell_checksum(
    seed: u64,
    cell_x: i64,
    cell_z: i64,
    placement_id: Option<u64>,
    input: Option<&LandValueInput>,
    score: Option<f32>,
) -> u64 {
    let mut hash = FNV_OFFSET;
    fnv1a_push(&mut hash, &seed.to_le_bytes());
    fnv1a_push(&mut hash, &cell_x.to_le_bytes());
    fnv1a_push(&mut hash, &cell_z.to_le_bytes());
    match placement_id {
        Some(id) => {
            fnv1a_push(&mut hash, &[1]);
            fnv1a_push(&mut hash, &id.to_le_bytes());
        }
        None => fnv1a_push(&mut hash, &[0]),
    }
    match (input, score) {
        (Some(input), Some(score)) => {
            fnv1a_push(&mut hash, &[1]);
            fnv1a_push(&mut hash, &score.to_bits().to_le_bytes());
            for value in [
                input.school_coverage,
                input.clinic_coverage,
                input.fire_coverage,
                input.police_coverage,
                input.water_coverage,
                input.power_coverage,
                input.park_share,
                input.crime_safety,
                input.industry_proximity,
                input.road_noise,
                input.condition,
            ] {
                fnv1a_push(&mut hash, &value.to_bits().to_le_bytes());
            }
        }
        _ => fnv1a_push(&mut hash, &[0]),
    }
    hash
}

fn fnv1a_push(hash: &mut u64, bytes: &[u8]) {
    for byte in bytes {
        *hash ^= u64::from(*byte);
        *hash = hash.wrapping_mul(FNV_PRIME);
    }
}

fn verify_smoke_pins(query: &QueryRun, state: &StateSummary) -> Result<(), Failure> {
    if query.checksum != SMOKE_CELL_CHECKSUM {
        return Err(Failure::new(
            "land_value_cell_bench.smoke_pin_drift",
            format!(
                "smoke cell checksum changed to 0x{:016x}, pinned 0x{SMOKE_CELL_CHECKSUM:016x}",
                query.checksum
            ),
        ));
    }
    if state.land_value_checksum != SMOKE_STATE_CHECKSUM {
        return Err(Failure::new(
            "land_value_cell_bench.smoke_pin_drift",
            format!(
                "smoke land-value checksum changed to 0x{:016x}, pinned 0x{SMOKE_STATE_CHECKSUM:016x}",
                state.land_value_checksum
            ),
        ));
    }
    if state.derived_checksum != SMOKE_DERIVED_CHECKSUM {
        return Err(Failure::new(
            "land_value_cell_bench.smoke_pin_drift",
            format!(
                "smoke derived checksum changed to 0x{:016x}, pinned 0x{SMOKE_DERIVED_CHECKSUM:016x}",
                state.derived_checksum
            ),
        ));
    }
    Ok(())
}

fn elapsed_ms(start: Instant) -> f64 {
    start.elapsed().as_secs_f64() * 1_000.0
}

fn median(samples: &[f64]) -> f64 {
    let mut sorted = samples.to_vec();
    sorted.sort_by(|a, b| a.total_cmp(b));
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

fn parse_config() -> Result<Option<Config>, Failure> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    parse_args(&args)
}

fn parse_args(args: &[String]) -> Result<Option<Config>, Failure> {
    if args.iter().any(|arg| arg == "--help" || arg == "-h") {
        print_usage();
        return Ok(None);
    }

    let mut smoke = false;
    let mut placements: Option<usize> = None;
    let mut cells: Option<usize> = None;
    let mut runs: Option<usize> = None;
    let mut index = 0usize;
    while let Some(arg) = args.get(index) {
        match arg.as_str() {
            "--smoke" => {
                if smoke {
                    return Err(usage("--smoke specified more than once"));
                }
                smoke = true;
                index += 1;
            }
            "--placements" => {
                set_option_once(
                    &mut placements,
                    value(args, &mut index, "--placements")?,
                    "--placements",
                )?;
            }
            "--cells" => {
                set_option_once(&mut cells, value(args, &mut index, "--cells")?, "--cells")?;
            }
            "--runs" => {
                set_option_once(&mut runs, value(args, &mut index, "--runs")?, "--runs")?;
            }
            other if other.starts_with('-') => {
                return Err(usage(format!("unknown option {other}")));
            }
            other => return Err(usage(format!("unexpected argument {other}"))),
        }
    }

    let default_placements = if smoke {
        SMOKE_PLACEMENTS
    } else {
        DEFAULT_PLACEMENTS
    };
    let default_cells = if smoke { SMOKE_CELLS } else { DEFAULT_CELLS };
    let default_runs = if smoke { SMOKE_RUNS } else { DEFAULT_RUNS };
    let placements = placements.unwrap_or(default_placements);
    let cells = cells.unwrap_or(default_cells);
    let runs = runs.unwrap_or(default_runs);

    if placements == 0 {
        return Err(usage("--placements must be at least 1"));
    }
    if placements > MAX_PLACEMENTS {
        return Err(usage(format!(
            "--placements must be at most {MAX_PLACEMENTS}"
        )));
    }
    if cells == 0 {
        return Err(usage("--cells must be at least 1"));
    }
    if cells > MAX_CELLS {
        return Err(usage(format!("--cells must be at most {MAX_CELLS}")));
    }
    if runs == 0 {
        return Err(usage("--runs must be at least 1"));
    }
    if runs > MAX_RUNS {
        return Err(usage(format!("--runs must be at most {MAX_RUNS}")));
    }
    if placements
        .checked_mul(cells)
        .is_none_or(|work| work > MAX_WORK)
    {
        return Err(usage(format!(
            "placements * cells must be at most {MAX_WORK}"
        )));
    }

    Ok(Some(Config {
        smoke,
        placements,
        cells,
        runs,
    }))
}

fn value(args: &[String], index: &mut usize, name: &str) -> Result<usize, Failure> {
    let raw = args
        .get(*index + 1)
        .ok_or_else(|| usage(format!("{name} needs a value")))?;
    let value = raw.parse::<usize>().map_err(|_| {
        usage(format!(
            "{name} value {raw:?} is not a non-negative integer"
        ))
    })?;
    *index += 2;
    Ok(value)
}

fn set_option_once(slot: &mut Option<usize>, value: usize, name: &str) -> Result<(), Failure> {
    if slot.is_some() {
        return Err(usage(format!("{name} specified more than once")));
    }
    *slot = Some(value);
    Ok(())
}

fn usage(message: impl Into<String>) -> Failure {
    Failure::new("land_value_cell_bench.usage", message)
}

fn print_usage() {
    println!("usage: land_value_cell [--smoke] [--placements N] [--cells N] [--runs N]");
    println!(
        "  default: {DEFAULT_PLACEMENTS} placements, {DEFAULT_CELLS} sampled cells, {DEFAULT_RUNS} runs"
    );
    println!(
        "  smoke:   {SMOKE_PLACEMENTS} placements, {SMOKE_CELLS} sampled cells, {SMOKE_RUNS} runs with pinned fixture identity"
    );
    println!(
        "  prints machine-local timings_ms and one deterministic LAND_VALUE_CELL_BENCH marker"
    );
}

#[cfg(test)]
mod tests {
    use super::{
        build_fixture, build_samples, ceil_sqrt, count_invalid_queries, derive_land_value_state,
        land_value_cell_checksum, land_value_cell_report, median, parse_args, query_cells,
        refresh_land_value_store, validate_cell_query, verify_parity, Config, DEFAULT_CELLS,
        DEFAULT_PLACEMENTS, DEFAULT_RUNS, SEED, SMOKE_CELLS, SMOKE_PLACEMENTS, SMOKE_RUNS,
    };
    use core_city::LandValueStore;

    fn config(placements: usize, cells: usize, runs: usize) -> Config {
        Config {
            smoke: false,
            placements,
            cells,
            runs,
        }
    }

    fn args(values: &[&str]) -> Vec<String> {
        values.iter().map(|value| (*value).to_string()).collect()
    }

    #[test]
    fn parse_args_defaults_and_strict_errors() {
        let smoke = parse_args(&args(&["--smoke"]))
            .expect("smoke args")
            .expect("run");
        assert!(smoke.smoke);
        assert_eq!(smoke.placements, SMOKE_PLACEMENTS);
        assert_eq!(smoke.cells, SMOKE_CELLS);
        assert_eq!(smoke.runs, SMOKE_RUNS);

        let default = parse_args(&args(&[])).expect("default args").expect("run");
        assert!(!default.smoke);
        assert_eq!(default.placements, DEFAULT_PLACEMENTS);
        assert_eq!(default.cells, DEFAULT_CELLS);
        assert_eq!(default.runs, DEFAULT_RUNS);

        let custom = parse_args(&args(&[
            "--placements",
            "256",
            "--cells",
            "24",
            "--runs",
            "2",
        ]))
        .expect("custom args")
        .expect("run");
        assert_eq!(custom.placements, 256);
        assert_eq!(custom.cells, 24);
        assert_eq!(custom.runs, 2);

        for bad in [
            args(&["--bogus"]),
            args(&["stray"]),
            args(&["--placements"]),
            args(&["--placements", "x"]),
            args(&["--placements", "0"]),
            args(&["--cells", "0"]),
            args(&["--runs", "0"]),
            args(&["--placements", "1000000"]),
            args(&["--cells", "2000000"]),
            args(&["--runs", "101"]),
            args(&["--placements", "100", "--placements", "200"]),
            args(&["--smoke", "--smoke"]),
            args(&["--placements", "250000", "--cells", "1000000"]),
        ] {
            let error = parse_args(&bad).expect_err("bad args");
            assert_eq!(error.code, "land_value_cell_bench.usage", "{bad:?}");
        }

        assert!(parse_args(&args(&["--help"])).expect("help").is_none());
    }

    #[test]
    fn fixture_cell_queries_match_cached_rows_and_are_read_only() {
        let cfg = config(128, 36, 1);
        let fixture = build_fixture(&cfg).expect("fixture");
        let before = fixture.checksums();
        let samples = build_samples(&fixture, cfg.cells).expect("samples");
        assert_eq!(samples.cells.len(), 36);
        assert_eq!(samples.centers + samples.open + samples.grid, 36);
        assert!(samples.centers > 0 && samples.open > 0 && samples.grid > 0);

        let mut store = LandValueStore::new(SEED);
        let rows =
            refresh_land_value_store(&fixture, SEED, fixture.now_s, &mut store).expect("refresh");
        assert_eq!(rows, fixture.completed_placements);
        let state = derive_land_value_state(&fixture, &store);
        assert_eq!(state.summary.rows, rows);
        let parity = verify_parity(&fixture, &store, &state.rows, &samples).expect("parity");
        assert_eq!(parity.center_checks, samples.centers);
        assert_eq!(parity.open_ground_checks, samples.open);

        let query = query_cells(&fixture, &samples).expect("query");
        let repeat = query_cells(&fixture, &samples).expect("repeat query");
        assert_eq!(query, repeat);
        assert_eq!(query.cells, 36);
        assert_eq!(
            query.counters.occupied_cells + query.counters.open_ground_cells,
            36
        );
        assert!(query.counters.tracked_crime_cells > 0);
        assert!(query.counters.untracked_crime_cells > 0);
        assert!(query.counters.industry_cells > 0 || query.counters.road_noise_cells > 0);
        assert_eq!(fixture.checksums(), before);
        assert_eq!(count_invalid_queries().expect("invalid"), 6);

        let mut refreshed = LandValueStore::new(SEED);
        refresh_land_value_store(&fixture, SEED, fixture.now_s, &mut refreshed).expect("refresh2");
        let state2 = derive_land_value_state(&fixture, &refreshed);
        assert_eq!(state.summary, state2.summary);
        assert_eq!(refreshed.checksum(), store.checksum());
        assert_eq!(store.checksum(), state.summary.land_value_checksum);
    }

    #[test]
    fn cell_checksum_matches_bridge_field_order() {
        let fixture = build_fixture(&config(64, 12, 1)).expect("fixture");
        let report = land_value_cell_report(&fixture, SEED, 0, 0).expect("report");
        let checksum = land_value_cell_checksum(
            SEED,
            0,
            0,
            report.placement_id,
            Some(&report.input),
            Some(report.score),
        );
        let repeated = land_value_cell_checksum(
            SEED,
            0,
            0,
            report.placement_id,
            Some(&report.input),
            Some(report.score),
        );
        assert_eq!(checksum, repeated);
        assert_ne!(checksum, 0);
        assert_eq!(report.placement_id, Some(1));
    }

    #[test]
    fn invalid_queries_mirror_bridge_codes() {
        let seed = SEED as i64;
        assert_eq!(validate_cell_query(seed, 0.0, 0.0), Ok((SEED, 0, 0)));
        assert_eq!(validate_cell_query(-1, 0.0, 0.0), Err("invalid_seed"));
        assert_eq!(
            validate_cell_query(seed, f64::NAN, 0.0),
            Err("invalid_coordinate")
        );
        assert_eq!(
            validate_cell_query(seed, 0.5, 0.0),
            Err("invalid_coordinate")
        );
        assert_eq!(
            validate_cell_query(seed, 1_000_001.0, 0.0),
            Err("coordinate_out_of_range")
        );
        assert_eq!(count_invalid_queries().expect("count"), 6);
    }

    #[test]
    fn small_fixture_has_deterministic_checksums_and_sizes() {
        let first = build_fixture(&config(64, 24, 1)).expect("fixture");
        let second = build_fixture(&config(64, 24, 1)).expect("fixture");
        assert_eq!(first.checksums(), second.checksums());
        assert_eq!(first.completed_placements, 64 - 3);
        assert_eq!(first.incomplete_placements, 3);
        assert_eq!(first.settlements.count(), 3);
        assert_eq!(first.crime.settlements.len(), 2);
        assert_eq!(first.economy.days_elapsed, 30.0);
        assert!(!first.roads.roads.is_empty());
        assert!(first.services.site_count() > 0);
        assert!(first.utilities.site_count() > 0);
        assert!(first.zones.count() > 0);
        let samples = build_samples(&first, 24).expect("samples");
        assert_eq!(samples.cells.len(), 24);
        assert_eq!(ceil_sqrt(9), 3);
        assert_eq!(ceil_sqrt(10), 4);
        assert_eq!(ceil_sqrt(0), 1);
    }

    #[test]
    fn median_handles_odd_and_even_samples() {
        assert_eq!(median(&[3.0, 1.0, 2.0]), 2.0);
        assert_eq!(median(&[4.0, 1.0, 2.0, 3.0]), 2.5);
        assert_eq!(median(&[]), 0.0);
    }
}
