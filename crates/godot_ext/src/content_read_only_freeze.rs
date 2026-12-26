//! Q-129 bridge-wide read-only content freeze (engine-free unit layer).
//!
//! `VarDictionary`-returning `#[func]` bridge methods need the Godot runtime;
//! `scripts/smoke_content_read_only_freeze.sh` exercises the full mutator
//! table through headless Godot against the real GDExtension. These unit tests
//! pin the same freeze state on the engine-free Rust core: D-035 content
//! identity inspection, bool/JSON mutator refusals, `world_clear_placements`
//! cannot reset the flag, persistent stores and undo stacks stay untouched,
//! read-side refreshes do not write while read-only, and a normal world still
//! mutates.

use super::*;
use serde_json::Value;

const SEED: u64 = 2026;
const PACK_ID: &str = "example:copper_age";
const PACK_CHECKSUM: u64 = 0xad4c_6458_69a4_11ed;
const REGISTRY_CHECKSUM: u64 = 0x330a_538d_0780_5b50;
const BASE_CHECKSUM: u64 = 0xc2df_0f24_2f5e_78d2;

fn pack_active() -> ActiveContentIdentity {
    ActiveContentIdentity::pack(PACK_ID, PACK_CHECKSUM, REGISTRY_CHECKSUM, BASE_CHECKSUM)
}

fn base_active() -> ActiveContentIdentity {
    ActiveContentIdentity::base(BASE_CHECKSUM, BASE_CHECKSUM)
}

fn other_pack_active() -> ActiveContentIdentity {
    ActiveContentIdentity::pack(
        "example:iron_age",
        PACK_CHECKSUM.wrapping_add(1),
        REGISTRY_CHECKSUM.wrapping_add(1),
        BASE_CHECKSUM,
    )
}

fn recorded_identity() -> WorldContentIdentity {
    WorldContentIdentity {
        format_version: content_identity::CONTENT_IDENTITY_FORMAT_VERSION,
        pack_id: PACK_ID.to_string(),
        pack_checksum: PACK_CHECKSUM,
        registry_checksum: REGISTRY_CHECKSUM,
    }
}

fn place_test_house(store: &mut PlacementStore) -> Placement {
    let request = PlacementRequest {
        blueprint_id: "local:freeze_house".to_string(),
        blueprint_hash: "blake3:freeze".to_string(),
        blueprint_path: "/tmp/freeze_house.tsbp".to_string(),
        name: "Freeze House".to_string(),
        bounds_m: [3.2, 3.2, 3.2],
        center_x: 100.0,
        center_z: 100.0,
        rotation_deg: 0,
        material_cost: 100.0,
        resident_capacity: 4,
        job_slots: 8,
        solid_voxels: 16,
        structure: None,
    };
    store.place(&request, |_, _| 40).expect("placement")
}

fn populated_core() -> TownsmithCore {
    let core = TownsmithCore::default();
    let mut world = PlacementStore::new(SEED);
    let placement = place_test_house(&mut world);
    let mut construction = ConstructionStore::new(4, 1_000_000);
    construction
        .add_site(placement.id, 16)
        .expect("construction site");
    let mut roads = RoadStore::new(SEED);
    roads.roads.push(RoadSegment {
        id: 1,
        start: [0, 0],
        end: [10, 0],
        width_m: 8,
        one_way: false,
        tier: RoadTier::Dirt,
    });
    roads.next_id = 2;
    let lots = LotStore::new(SEED);
    let mut settlements = SettlementStore::new(SEED);
    settlements
        .found(&SettlementRequest {
            name: "Freeze".to_string(),
            owner: "mayor".to_string(),
            center: [100, 100],
            radius_m: 64,
        })
        .expect("settlement");
    let mut services = ServiceStore::new(SEED);
    services.school_supply = 0.5;
    *core.world.lock().expect("world") = Some(world);
    *core.construction.lock().expect("construction") = construction;
    *core.roads.lock().expect("roads") = Some(roads);
    *core.lots.lock().expect("lots") = Some(lots);
    *core.settlements.lock().expect("settlements") = Some(settlements);
    *core.economy.lock().expect("economy") = Some(Economy::new(SEED));
    *core.services.lock().expect("services") = Some(services);
    *core.population.lock().expect("population") = Some(CityRuntime::new(SEED));
    *core.industry.lock().expect("industry") = Some(IndustryStore::new(SEED));
    *core.utilities.lock().expect("utilities") = Some(UtilityStore::new(SEED));
    *core.transit.lock().expect("transit") = Some(TransitStore::new(SEED));
    *core.research.lock().expect("research") = Some(ResearchStore::new(SEED));
    *core.fire.lock().expect("fire") = Some(FireStore::new(SEED));
    core
}

fn mark_read_only(core: &TownsmithCore) {
    *core.world_content.lock().expect("world content identity") = Some(recorded_identity());
    *core.world_content_read_only.lock().expect("read-only flag") = true;
}

#[derive(Debug, PartialEq, Eq)]
struct PureSnapshot {
    placement_count: i64,
    placement_checksum: String,
    road_count: i64,
    road_checksum: String,
    lot_count: i64,
    lot_checksum: String,
    construction_checksum: String,
    settlement_checksum: String,
    economy_checksum: String,
    terrain_checksum: String,
    services_checksum: String,
    utilities_checksum: String,
    industry_checksum: String,
    research_checksum: String,
    fire_checksum: String,
    state_signature: String,
    voxel_logs: usize,
    bulldoze_snapshot: bool,
    pedestrian_undo: String,
    terraform_depth: i64,
    weather: String,
    read_only: bool,
    identity: Option<WorldContentIdentity>,
}

fn snapshot(core: &TownsmithCore) -> PureSnapshot {
    let weather = *core
        .weather_sim
        .lock()
        .unwrap_or_else(|error| error.into_inner());
    let pedestrian_undo = {
        let guard = core
            .pedestrian_undo
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        format!("{}:{}", guard.generation, guard.records.len())
    };
    let (placement_count, placement_checksum) = {
        let guard = core.world.lock().expect("world");
        (
            guard
                .as_ref()
                .map_or(0, |store| store.placements.len() as i64),
            guard
                .as_ref()
                .map_or(0, PlacementStore::checksum)
                .to_string(),
        )
    };
    let (road_count, road_checksum) = {
        let guard = core.roads.lock().expect("roads");
        (
            guard.as_ref().map_or(0, |store| store.roads.len() as i64),
            guard.as_ref().map_or(0, RoadStore::checksum).to_string(),
        )
    };
    let (lot_count, lot_checksum) = {
        let guard = core.lots.lock().expect("lots");
        (
            guard.as_ref().map_or(0, |store| store.lots.len() as i64),
            guard.as_ref().map_or(0, LotStore::checksum).to_string(),
        )
    };
    let construction_checksum = core
        .construction
        .lock()
        .expect("construction")
        .checksum()
        .to_string();
    let settlement_checksum = core
        .settlements
        .lock()
        .expect("settlements")
        .as_ref()
        .map_or(0, SettlementStore::checksum)
        .to_string();
    let economy_checksum = core
        .economy
        .lock()
        .expect("economy")
        .as_ref()
        .map_or(0, Economy::checksum)
        .to_string();
    let terrain_checksum = core
        .terrain_deltas
        .read()
        .expect("terrain")
        .checksum()
        .to_string();
    let services_checksum = core
        .services
        .lock()
        .expect("services")
        .as_ref()
        .map_or(0, ServiceStore::checksum)
        .to_string();
    let utilities_checksum = core
        .utilities
        .lock()
        .expect("utilities")
        .as_ref()
        .map_or(0, UtilityStore::checksum)
        .to_string();
    let industry_checksum = core
        .industry
        .lock()
        .expect("industry")
        .as_ref()
        .map_or(0, IndustryStore::checksum)
        .to_string();
    let research_checksum = core
        .research
        .lock()
        .expect("research")
        .as_ref()
        .map_or(0, ResearchStore::checksum)
        .to_string();
    let fire_checksum = core
        .fire
        .lock()
        .expect("fire")
        .as_ref()
        .map_or(0, FireStore::checksum)
        .to_string();
    let state_signature = core.world_state_signature_string();
    let voxel_logs = core.voxel_edits.lock().expect("voxel edits").len();
    let bulldoze_snapshot = core
        .bulldoze_snapshot
        .lock()
        .expect("bulldoze snapshot")
        .is_some();
    let terraform_depth = core
        .terraform_undo_stack
        .lock()
        .expect("terraform undo")
        .len() as i64;
    let read_only = *core.world_content_read_only.lock().expect("flag");
    let identity = core.world_content.lock().expect("identity").clone();
    PureSnapshot {
        placement_count,
        placement_checksum,
        road_count,
        road_checksum,
        lot_count,
        lot_checksum,
        construction_checksum,
        settlement_checksum,
        economy_checksum,
        terrain_checksum,
        services_checksum,
        utilities_checksum,
        industry_checksum,
        research_checksum,
        fire_checksum,
        state_signature,
        voxel_logs,
        bulldoze_snapshot,
        pedestrian_undo,
        terraform_depth,
        weather: format!("{weather:?}"),
        read_only,
        identity,
    }
}

#[test]
fn read_only_refuses_bool_and_voxel_mutators_without_state_change() {
    let core = populated_core();
    mark_read_only(&core);
    let before = snapshot(&core);
    let placement_id = core
        .world
        .lock()
        .expect("world")
        .as_ref()
        .expect("store")
        .placements[0]
        .id;

    let bool_refusals: Vec<(&str, bool)> = vec![
        ("world_clear_placements", core.world_clear_placements()),
        ("pedestrian_clear", core.pedestrian_clear()),
        ("road_clear", core.road_clear()),
        ("road_remove", core.road_remove(1)),
        ("lot_clear", core.lot_clear()),
        ("lot_remove", core.lot_remove(1)),
        ("settlement_clear", core.settlement_clear()),
        ("settlement_remove", core.settlement_remove(1)),
        (
            "world_remove_placement",
            core.world_remove_placement(placement_id as i64),
        ),
        ("population_set_rate", core.population_set_rate(2.0)),
        ("population_clear", core.population_clear()),
        ("economy_clear", core.economy_clear()),
        (
            "industry_remove_site",
            core.industry_remove_site(placement_id as i64),
        ),
        ("industry_clear", core.industry_clear()),
        ("utilities_clear", core.utilities_clear()),
        ("services_clear", core.services_clear()),
        ("fire_clear", core.fire_clear()),
        ("transit_clear", core.transit_clear()),
        ("research_clear", core.research_clear()),
        ("construction_set_crew", core.construction_set_crew(8)),
        (
            "construction_add_materials",
            core.construction_add_materials(500),
        ),
        ("construction_clear", core.construction_clear()),
        ("terrain_clear_deltas", core.terrain_clear_deltas()),
    ];
    for (label, refused) in bool_refusals {
        assert!(!refused, "{label} must refuse with false");
        assert_eq!(snapshot(&core), before, "{label} mutated read-only state");
    }

    let recipe = core
        .world_set_workshop_recipe_report(SEED, placement_id, "clothing")
        .expect_err("read-only recipe refusal");
    assert_eq!(recipe.0, "content_read_only");
    assert_eq!(
        snapshot(&core),
        before,
        "workshop recipe mutation mutated read-only state"
    );

    let json = core.edit_placement_voxels(
        placement_id.to_string(),
        r#"[{"pos":[1,1,1],"material":1}]"#.to_string(),
    );
    let value: Value = serde_json::from_str(&json).expect("json refusal");
    assert_eq!(value["ok"], false);
    assert_eq!(value["error_code"], "content_read_only");
    assert_eq!(
        snapshot(&core),
        before,
        "voxel edit mutated read-only state"
    );
}

#[test]
fn world_clear_placements_cannot_reset_read_only_flag_or_identity() {
    let core = populated_core();
    mark_read_only(&core);
    let before = snapshot(&core);
    assert!(!core.world_clear_placements());
    assert_eq!(
        snapshot(&core),
        before,
        "read-only clear must keep placements, identity, and the guard"
    );
    assert!(core.content_is_read_only());
    assert_eq!(before.placement_count, 1);
    assert_eq!(before.identity, Some(recorded_identity()));
}

#[test]
fn read_only_refuses_batch_move_before_validation_and_keeps_state() {
    let core = populated_core();
    mark_read_only(&core);
    let before = snapshot(&core);
    let error = core
        .move_placements_batch_report(SEED as i64, &[1], &[150.0], &[100.0], &[0], true)
        .expect_err("batch move must refuse read-only");
    assert_eq!(error.code, "content_read_only");
    let exact_noop = core
        .move_placements_batch_report(SEED as i64, &[1], &[100.0], &[100.0], &[0], true)
        .expect_err("even an exact no-op batch write must refuse read-only");
    assert_eq!(exact_noop.code, "content_read_only");
    assert_eq!(
        snapshot(&core),
        before,
        "read-only batch move mutated state"
    );

    // Read-only validation remains available and changes nothing.
    let preview = core
        .move_placements_batch_report(SEED as i64, &[1], &[100.0], &[100.0], &[0], false)
        .expect("read-only preview");
    assert_eq!(preview.plans.len(), 1);
    assert!(!preview.changed);
    assert_eq!(snapshot(&core), before, "read-only preview mutated state");
}

#[test]
fn read_only_read_refresh_helpers_do_not_mutate_persistent_stores() {
    let core = populated_core();
    mark_read_only(&core);
    let services_before = core
        .services
        .lock()
        .expect("services")
        .as_ref()
        .expect("store")
        .checksum();
    let _ = core.civic_research_per_day(SEED);
    assert_eq!(
        core.services
            .lock()
            .expect("services")
            .as_ref()
            .expect("store")
            .checksum(),
        services_before,
        "read-only read helper must refresh a copy, not the persisted store"
    );

    // The same helper still refreshes a writable world.
    *core.world_content_read_only.lock().expect("flag") = false;
    let stale = core
        .services
        .lock()
        .expect("services")
        .as_ref()
        .expect("store")
        .checksum();
    let _ = core.civic_research_per_day(SEED);
    let refreshed = core
        .services
        .lock()
        .expect("services")
        .as_ref()
        .expect("store")
        .checksum();
    assert_ne!(
        refreshed, stale,
        "writable refresh keeps its existing behavior"
    );
}

#[test]
fn inspecting_content_identity_is_read_only_for_missing_and_mismatch() {
    let json = PlacementStore::new(SEED)
        .to_json_pretty()
        .expect("fixture world json");
    let stamped = stamp_world_content(&json, &pack_active(), None).expect("content save");

    let strict_missing =
        verify_world_content(&stamped.json, &base_active()).expect_err("strict missing pack");
    assert_eq!(strict_missing.code, "content_pack_missing");
    let inspecting_missing =
        verify_world_content_inspecting(&stamped.json, &base_active()).expect("inspect missing");
    assert!(inspecting_missing.read_only());
    assert_eq!(
        inspecting_missing.identity.as_ref(),
        Some(&recorded_identity())
    );

    let strict_mismatch = verify_world_content(&stamped.json, &other_pack_active())
        .expect_err("strict mismatched pack");
    assert_eq!(strict_mismatch.code, "content_pack_mismatch");
    let inspecting_mismatch = verify_world_content_inspecting(&stamped.json, &other_pack_active())
        .expect("inspect mismatch");
    assert!(inspecting_mismatch.read_only());
    assert_eq!(
        inspecting_mismatch.identity.as_ref(),
        Some(&recorded_identity())
    );

    let matched = verify_world_content(&stamped.json, &pack_active()).expect("match");
    assert!(!matched.read_only());
    let inspected_match =
        verify_world_content_inspecting(&stamped.json, &pack_active()).expect("inspect match");
    assert!(!inspected_match.read_only());
}

#[test]
fn normal_base_world_bool_and_voxel_mutators_still_work() {
    let core = populated_core();
    assert!(!core.content_is_read_only());
    let before = snapshot(&core);
    assert!(core.construction_set_crew(8));
    assert!(core.construction_add_materials(500));
    assert!(core.population_set_rate(2.0));
    assert!(core.industry_clear());
    let after = snapshot(&core);
    assert_ne!(after.construction_checksum, before.construction_checksum);
    assert_ne!(after.state_signature, before.state_signature);

    let placement_id = core
        .world
        .lock()
        .expect("world")
        .as_ref()
        .expect("store")
        .placements[0]
        .id;
    let json = core.edit_placement_voxels(
        placement_id.to_string(),
        r#"[{"pos":[1,1,1],"material":1}]"#.to_string(),
    );
    let value: Value = serde_json::from_str(&json).expect("edit result");
    assert_eq!(value["ok"], true);
    assert_eq!(value["revision"], 1);
    assert_eq!(core.voxel_edits.lock().expect("voxel edits").len(), 1);

    assert!(core.world_clear_placements());
    assert!(core
        .world
        .lock()
        .expect("world")
        .as_ref()
        .is_some_and(|store| store.placements.is_empty()));
    assert!(!core.content_is_read_only());
    assert!(core.world_content.lock().expect("identity").is_none());
}
