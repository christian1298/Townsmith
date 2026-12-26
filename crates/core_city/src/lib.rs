//! Synthetic city layouts and world-placement rules.
//!
//! Townsmith's Phase 0 rendering work needs a repeatable city that stresses the
//! MultiMesh path at several scales before terrain, roads, and simulation are
//! involved. This crate builds that city from a seed: box-shaped buildings on a
//! street grid, split into Early, Mid, and Late tiers.
//!
//! Phase 2 adds [`placement`]: the validated instance of a saved blueprint on
//! the terrain, including slope, water, and overlap checks plus a small JSON
//! save format.
//!
//! The crate is engine-agnostic and has no dependencies. It does not read
//! terrain, generate road geometry, place citizens, or render anything. A shell
//! can consume [`CityLayout::buildings`] directly, for example by adding one
//! transformed box instance per building to a `MultiMesh`.
//!
//! # Coordinates
//!
//! - The synthetic ground is the `y = 0` plane.
//! - `position` is the center of the building's axis-aligned box. Its `y` is
//!   therefore `size[1] / 2` for a flat city.
//! - `size` is the full box extent in meters: width, height, depth.
//! - `bounds_m` is `[min_x, min_z, max_x, max_z]`, centered on the origin.
//!
//! # Determinism
//!
//! Generation uses only integer PCG32 arithmetic plus `f32` add, subtract,
//! multiply, divide, and square root in a fixed order. There are no
//! transcendental functions and no external `rand` dependency, so the same
//! seed, tier, and binary produce an identical [`CityLayout`].

#![forbid(unsafe_code)]

mod bounded_read;

pub mod achievements;
pub mod advisor;
pub mod budget;
pub mod construction;
pub mod content_docs;
pub mod content_loader;
pub mod content_merge;
pub mod content_registry;
pub mod content_validate;
pub mod crime;
pub mod district;
pub mod district_budget;
pub mod economy;
pub mod events;
pub mod fire;
pub mod happiness;
pub mod health;
pub mod industry;
pub mod journal;
pub mod land_value;
pub mod library;
pub mod lot;
pub mod manifest;
pub mod metrics;
pub mod milestone;
pub mod mod_abi;
pub mod mod_sandbox;
pub mod movement;
pub mod named;
pub mod pack;
pub mod pedestrian;
pub mod placement;
pub mod placement_query;
pub mod placement_rule;
pub mod player;
pub mod policy;
pub mod policy_effect;
pub mod population;
pub mod pricing;
pub mod production;
pub mod progression;
pub mod recipes;
pub mod registry;
pub mod repair;
pub mod research;
pub mod resource_pack;
pub mod road;
pub mod road_access;
pub mod route_cache;
pub mod runtime_content;
pub mod services;
pub mod settlement;
pub mod settlement_tax;
pub mod tax_composition;
pub mod terraform;
pub mod tourism;
pub mod trades;
pub mod traffic;
pub mod transit;
pub mod tutorial;
pub mod upgrade;
pub mod utilities;
pub mod voxel_edit;
pub mod waste;
pub mod weather;
pub mod zone;
pub mod zone_growth;

use std::error::Error;
use std::fmt;

pub use achievements::{
    evaluate as evaluate_achievements, AchievementError, AchievementId, AchievementState,
    AchievementStats,
};
pub use advisor::{
    advise, AdvisorInput, AdvisorMessage, AdvisorReport, Severity, MAX_ADVISOR_MESSAGES,
};
pub use budget::{
    monthly_budget, rank_contributors, BudgetCategory, BudgetContributor, BudgetInput, BudgetKind,
    BudgetLine, MonthlyBudget, ZoneBreakdown, ZoneTaxSplit, MAX_CONTRIBUTORS, MONTH_DAYS,
};
pub use construction::{
    bulldoze_refund, campaign_phase_days_for, campaign_total_days_for, first_construction_payment,
    settle_first_installment, total_seconds_for, ConstructionError, ConstructionPhase,
    ConstructionSite, ConstructionStore, ConstructionTick, ConstructionTimeScale,
    BULLDOZE_FULL_REFUND_SECONDS, CAMPAIGN_COTTAGE_DAYS, CAMPAIGN_COTTAGE_VOXELS,
    CAMPAIGN_DEFAULT_SECONDS_PER_GAME_DAY, CAMPAIGN_MATERIAL_LEAD_FRACTION,
    CAMPAIGN_MAX_BUILD_DAYS, CAMPAIGN_MAX_PHASE_DAYS, CAMPAIGN_MAX_SECONDS_PER_GAME_DAY,
    CAMPAIGN_MIN_BUILD_DAYS, CAMPAIGN_MIN_SECONDS_PER_GAME_DAY, CAMPAIGN_SIZE_EXPONENT,
    CONSTRUCTION_FORMAT_VERSION, MAX_SITES as MAX_CONSTRUCTION_SITES, MAX_SITE_COST,
    MAX_TICK_SECONDS,
};
pub use content_docs::{
    BuildingDef, BuildingsDocument, ContentDocuments, DocumentEntry, DocumentError, DocumentKind,
    MaterialQuantity, MaterialsDocument, PropsDocument, RecipeDef, RecipesDocument, RoomsDocument,
    TechDef, TechDocument, BUILDINGS_FILE_NAME, CONTENT_DOC_FORMAT_VERSION, MATERIALS_FILE_NAME,
    MAX_BUILDING_FOOTPRINT, MAX_BUILDING_STORIES, MAX_CONTENT_DOC_BYTES, MAX_CONTENT_DOC_ENTRIES,
    MAX_QUANTITY, MAX_RECIPE_SECONDS, PROPS_FILE_NAME, RECIPES_FILE_NAME, ROOMS_FILE_NAME,
    TECH_FILE_NAME,
};
pub use content_merge::{
    merge_content_documents, merge_packs, ContentConflict, MergeError, MergedContent,
    MergedDocuments,
};
pub use content_registry::{
    is_canonical_content_checksum, is_valid_content_id, parse_content_registry_manifest,
    ContentRegistryEntry, ContentRegistryError, ContentRegistryKind, ContentRegistryManifest,
    BASE_CONTENT_ID, CONTENT_CHECKSUM_HEX_LEN, CONTENT_CHECKSUM_PREFIX, CONTENT_REGISTRY_FILE_NAME,
    CONTENT_REGISTRY_FORMAT_VERSION, MAX_CONTENT_ID_BYTES, MAX_CONTENT_REGISTRY_BYTES,
    MAX_CONTENT_REGISTRY_ENTRIES,
};
pub use content_validate::{
    validate_content_tree, ContentPackSummary, ContentTree, ContentTreeError,
};
pub use core_structure::{StructuralSystem, StructureError, StructureSpec, StructureSummary};
pub use crime::{
    settlement_police_coverage, CrimeError, CrimeState, CrimeStore, SettlementPoliceCoverage,
    CRIME_BASE_RATE, CRIME_COVERAGE_REDUCTION, CRIME_DENSITY_FLOOR, CRIME_DENSITY_REFERENCE,
    CRIME_FORMAT_VERSION, CRIME_INCIDENTS_PER_PERSON_PER_DAY, CRIME_LAND_VALUE_PENALTY_RATE,
    CRIME_RATE_ADJUST_DAYS, CRIME_SAFETY_ADJUST_DAYS, CRIME_SAFETY_RATE_PENALTY,
    CRIME_TAX_PENALTY_RATE, CRIME_UNEMPLOYMENT_FLOOR, MAX_CRIME_ADVANCE_DAYS,
    MAX_CRIME_BREAKDOWN_ROWS, MAX_CRIME_DAYS, MAX_CRIME_INCIDENTS, MAX_CRIME_SETTLEMENTS,
};
pub use district::{
    heatmap_grid, summarize_district, summarize_heatmap, DistrictCell, DistrictHeatmap,
    DistrictSummary, MAX_HEATMAP_CELLS, MAX_HEATMAP_CELL_M, MIN_HEATMAP_CELL_M,
};
pub use district_budget::{
    district_budget, DistrictBudgetAmounts, DistrictBudgetGroup, DistrictBudgetInput,
    DistrictBudgetKind, DistrictBudgetRates, DistrictBudgetReport, DistrictBudgetRow,
    SettlementTaxAllocation, OUTSIDE_DISTRICTS_NAME,
};
pub use economy::{
    Economy, EconomyError, EconomyTick, InfrastructureCosts, Loan, LoanRepayment,
    LoanRepaymentError, PolicyServiceWeight, PolicyTaxWeights, BANKRUPTCY_THRESHOLD, DAY_SECONDS,
    DEFAULT_BUSINESS_TAX_PER_JOB_PER_DAY, DEFAULT_LOAN_RATE_PER_DAY, DEFAULT_LOAN_TERM_DAYS,
    DEFAULT_SERVICE_UPKEEP_PER_SITE_PER_DAY, DEFAULT_TAX_PER_RESIDENT_PER_DAY,
    DEFAULT_UPKEEP_PER_BUILDING_PER_DAY, DEFAULT_UTILITY_UPKEEP_PER_SITE_PER_DAY,
    ECONOMY_FORMAT_VERSION, MAX_ECONOMY_TICK_SECONDS, MAX_INFRASTRUCTURE_UPKEEP_PER_SITE_PER_DAY,
    MAX_LOAN, MAX_LOANS, MAX_LOAN_RATE_PER_DAY, MAX_LOAN_TERM_DAYS, MAX_POLICY_SERVICE_WEIGHT,
    MAX_POLICY_TAX_WEIGHT, MAX_TOTAL_DEBT, MIN_POLICY_SERVICE_WEIGHT, MIN_POLICY_TAX_WEIGHT,
    STARTING_BALANCE,
};
pub use events::{
    CityEvent, EventError, EventKind, EventQuote, EventRequest, EventStatus, EventStore, EventTick,
    EVENTS_FORMAT_VERSION, MAX_ATTENDANCE_PER_DAY, MAX_EVENTS, MAX_EVENT_ADVANCE_DAYS,
    MAX_EVENT_DAY,
};
pub use fire::{
    daily_risk, risk_roll, ActiveFire, FireBuilding, FireError, FireState, FireStation, FireStore,
    FireTick, FIRE_BASE_RISK_PER_DAY, FIRE_CONDITION_RISK_WEIGHT, FIRE_DENSITY_CELL_M,
    FIRE_DENSITY_RISK_WEIGHT, FIRE_DENSITY_SATURATION, FIRE_FORMAT_VERSION, FIRE_MAX_RISK_PER_DAY,
    FIRE_RESPONSE_FEE, FIRE_RESPONSE_TICKS, FIRE_STALL_DAYS, FIRE_UNCOVERED_DAMAGE,
    MAX_FIRE_CATCHUP_DAYS, MAX_FIRE_INCIDENTS,
};
pub use happiness::{
    breakdown as happiness_breakdown, exact_from_runtime, household_happiness, household_terms,
    needs_average, ExactHappiness, FactorReason, FactorStatus, HappinessBreakdown,
    HappinessDiagnostics, HappinessFactor, HouseholdHappinessTerms, COMMUTE_WEIGHT,
    EMPLOYMENT_WEIGHT, FACTOR_IDS as HAPPINESS_FACTOR_IDS, NEEDS_FACTOR_WEIGHT, NEEDS_WEIGHT,
    RECONCILE_TOLERANCE,
};
pub use health::{
    HealthConsumer, HealthError, HealthReport, HealthState, HealthStore, SettlementHealth,
    COVERED_SICK_SHARE, HEALTH_DECAY_PER_DAY, HEALTH_FORMAT_VERSION, HEALTH_RECOVERY_PER_DAY,
    MAX_ADVANCE_DAYS, MAX_ELAPSED_DAYS, MAX_HEALTH_SETTLEMENTS, MAX_OUTBREAK_FACTOR,
    MIN_OUTBREAK_FACTOR, SICKNESS_RESPONSE_PER_DAY, UNASSIGNED_SETTLEMENT, UNCOVERED_SICK_SHARE,
};
pub use industry::{
    IndustryError, IndustryKind, IndustrySite, IndustryStore, IndustryTick, Stockpile, WorkshopRun,
    WorkshopStall, FOOD_PER_FARM_WORKER_PER_DAY, FOOD_PER_HUNTER_WORKER_PER_DAY,
    FOOD_PER_RESIDENT_PER_DAY, HIDES_PER_HUNTER_WORKER_PER_DAY, INDUSTRY_FORMAT_VERSION,
    MAX_INDUSTRY_SITES, MAX_INDUSTRY_TICK_SECONDS, MAX_STOCK, WOOD_PER_LUMBERJACK_WORKER_PER_DAY,
};
pub use journal::{
    Journal, JournalEntry, JournalError, DEFAULT_MAX_JOURNAL_ENTRIES, JOURNAL_FORMAT_VERSION,
    MAX_JOURNAL_RESULT_CODE_BYTES, MAX_JOURNAL_TAG_BYTES,
};
pub use land_value::{
    apply_land_value_penalty, clamp_land_value, land_value, land_value_with_penalty, monthly_rent,
    LandValueEntry, LandValueError, LandValueInput, LandValueStore, RentKind,
    BUSINESS_RENT_PER_M2_MONTH, LAND_VALUE_FORMAT_VERSION,
    MAX_ADVANCE_DAYS as MAX_LAND_VALUE_ADVANCE_DAYS, MAX_AREA_M2, MAX_LAND_VALUE,
    MAX_LAND_VALUE_ENTRIES, MIN_LAND_VALUE, NEUTRAL_LAND_VALUE, RESIDENTIAL_RENT_PER_M2_MONTH,
};
pub use library::{
    available as available_starters, starter, starters, StarterBuilding, StarterCategory,
};
pub use lot::{
    Lot, LotError, LotRequest, LotStore, Zone, LOT_FORMAT_VERSION, LOT_ROAD_GAP_M, MAX_LOTS,
    MAX_LOT_AREA_M2, MAX_LOT_SIDE_M, MAX_LOT_SLOPE_M, MIN_LOT_AREA_M2, MIN_LOT_SIDE_M,
};
pub use manifest::{
    merged_content, validate_set, ManifestError, ModContentPaths, ModManifest,
    MAX_DEPENDENCY_DEPTH, MAX_MANIFESTS, MOD_FORMAT_VERSION,
};
pub use metrics::{summarize, CitySummary};
pub use milestone::{
    mark_claimed, milestone, newly_eligible, EligibleMilestone, Milestone, MilestoneError,
    MilestoneState, MILESTONES,
};
pub use movement::{
    phase_offset_s, CitizenMotion, CitizenPosition, MotionCacheStats, MotionLeg,
    MIN_MOVEMENT_CYCLE_S,
};
pub use named::{
    age_years, age_years_from_days, citizen_id, diff_selection, mix64, name_for, CitizenDeath,
    LifecycleOutcome, LifecycleTick, MaterializationBudget, MaterializationDiff,
    MaterializationSelection, MaterializedCitizen, NamedCitizen, NamedCitizens, NamedError,
    NamedSave, DAYS_PER_YEAR, IDENTITY_VERSION, MAX_ACTIVE_CITIZENS, MAX_AGE_DAYS,
    MAX_DETAILED_CITIZENS, MAX_MATERIALIZATION_CHANGES, MAX_NAMED_CITIZENS, MAX_NAMED_NAME_BYTES,
    NAMED_FORMAT_VERSION,
};
pub use pack::{ContentPack, PackError};
pub use pedestrian::{
    road_only_report, walk_time_seconds, PathKind, PathRequest, PathSegment, PedestrianError,
    PedestrianFlow, PedestrianReport, PedestrianStore, DEFAULT_WALK_SPEED_MPS, MAX_PATHS,
    MAX_PATH_ID, MAX_PATH_LENGTH_M, MAX_PATH_SLOPE_M, MAX_PATH_WIDTH_M, MIN_PATH_WIDTH_M,
    PEDESTRIAN_FORMAT_VERSION,
};
pub use placement::{
    footprint_for, normalize_rotation, validate_placement, Placement, PlacementChecksumCacheStats,
    PlacementError, PlacementIndex, PlacementPlan, PlacementRequest, PlacementStore,
    MAX_BUILDING_HEIGHT_M, MAX_FOOTPRINT_M, MAX_SLOPE_M, MAX_WORLD_COORD_M, PLACEMENT_GAP_M,
    PLACEMENT_INDEX_CELL_M, WATER_LEVEL_M, WORLD_SAVE_FORMAT_VERSION,
};
pub use placement_query::{
    plan_compact_linear, plan_near_linear, PlacementCompactPlan, PlacementNearPlan,
    PlacementQueryBounds, PlacementQueryIndex, PLACEMENT_QUERY_CELL_M,
};
pub use placement_rule::{structure_age_error, structure_required_age};
pub use player::{
    Player, PlayerError, PlayerId, PlayerRegistry, MAX_PLAYERS, MAX_PLAYER_ID,
    MAX_PLAYER_NAME_CHARS, PLAYER_FORMAT_VERSION,
};
pub use policy::{
    policy_allows_placement, policy_placement_denial, service_funding_percent_to_multiplier,
    DistrictPolicy, DistrictPolicyError, DistrictPolicyRequest, DistrictPolicyStore,
    PolicyPlacementDenial, ZoneTaxRates, DEFAULT_DISTRICT_SERVICE_FUNDING_PERCENT,
    DEFAULT_DISTRICT_ZONE_TAX_RATE, DISTRICT_POLICY_FORMAT_VERSION, MAX_DISTRICT_POLICIES,
    MAX_DISTRICT_POLICY_ALLOWLIST, MAX_DISTRICT_POLICY_ID, MAX_DISTRICT_POLICY_NAME_CHARS,
    MAX_DISTRICT_POLICY_RADIUS_M, MAX_DISTRICT_SERVICE_FUNDING,
    MAX_DISTRICT_SERVICE_FUNDING_PERCENT, MAX_DISTRICT_TAX_MULTIPLIER, MAX_DISTRICT_ZONE_TAX_RATE,
    MIN_DISTRICT_POLICY_RADIUS_M, MIN_DISTRICT_SERVICE_FUNDING_PERCENT,
    MIN_DISTRICT_TAX_MULTIPLIER, MIN_DISTRICT_ZONE_TAX_RATE,
};
pub use policy_effect::{
    apply_multiplier, clamp_base_rate, projected_monthly_income, DistrictPolicyEffect,
    DAYS_PER_MONTH, MAX_POLICY_EFFECT_BASE_RATE,
};
pub use population::{
    CityRuntime, Home, Household, PopulationError, PopulationReport, Workplace,
    FOOD_REPLENISH_PER_S, MAX_COMMUTE_M, MAX_HOUSEHOLDS, MAX_MOVE_IN_PER_SECOND,
    MAX_TICK_SECONDS as MAX_POPULATION_TICK_SECONDS, POPULATION_FORMAT_VERSION,
    WAGE_PER_WORKER_PER_DAY,
};
pub use production::{
    production_overview, ProductionInput, ProductionOverview, ProductionSiteRow,
    ProductionSiteStatus, ProductionSupplies, ProductionWaste, RecipeFlow, RecipeSiteStatus,
    RecipeStatusRow, StockpileRow, StockpileStatus, MAX_PRODUCTION_SITES,
};
pub use progression::{age_roadmap, Age, AgeRoadmap, AgeRoadmapEntry, AgeRoadmapState, AgeState};
pub use recipes::{Good, Recipe, RecipeGood, MAX_PROCESSED_GOODS};
pub use registry::{
    ContentRegistry, MaterialCategory, MaterialDef, PropDef, RegistryError, RoomCategory, RoomDef,
    CONTENT_FORMAT_VERSION,
};
pub use repair::{
    clamp_condition, condition_at, condition_factor, condition_is_pristine, condition_warning_due,
    decay_condition, full_condition, monthly_income_gain, plan_repair_all,
    repair_all_with_treasury, repair_cost, weighted_condition_factor, RepairAllApplied,
    RepairAllError, RepairAllItem, RepairAllOutcome, RepairAllPlan, RepairOutcome,
    CONDITION_DECAY_PER_YEAR, CONDITION_WARNING_THRESHOLD, FULL_CONDITION, MIN_CONDITION,
    MIN_CONDITION_FACTOR, REPAIR_COST_FRACTION, SECONDS_PER_YEAR, SKIP_AT_FULL_CONDITION,
    SKIP_NOT_COMPLETE,
};
pub use research::{
    ResearchError, ResearchStore, ResearchTick, ResearchUnlock, TechNode, TechTree,
    MAX_RESEARCH_POINTS, MAX_RESEARCH_RATE_PER_DAY, MAX_RESEARCH_TICK_SECONDS, MAX_TECH_COST,
    MAX_TECH_NODES, RESEARCH_FORMAT_VERSION, RESEARCH_PER_RESIDENT_PER_DAY, STARTING_RESEARCH,
    TECH_TREE_FORMAT_VERSION,
};
pub use road::{
    road_cost, road_tier_change_delta, road_tier_cost, RoadError, RoadRequest, RoadRunPreview,
    RoadSegment, RoadStore, RoadTier, RoadTierChange, MAX_ROADS, MAX_ROAD_LENGTH_M,
    MAX_ROAD_SLOPE_M, MAX_ROAD_WIDTH_M, MIN_ROAD_WIDTH_M, ROAD_COST_PER_METRE, ROAD_FORMAT_VERSION,
    TIER_DOWNGRADE_REFUND_SHARE,
};
pub use road_access::{
    classify_road_access, RoadAccessBuilding, RoadAccessClass, RoadAccessReport, RoadAccessRoad,
    MAX_ROAD_ACCESS_BUILDING_ROWS, MAX_ROAD_ACCESS_ROAD_ROWS,
};
pub use route_cache::{
    CachedRoute, RouteCache, DEFAULT_ROUTE_CACHE_CAPACITY, MAX_ROUTE_CACHE_CAPACITY,
};
pub use runtime_content::{DefinitionCounts, RuntimeContent, RuntimeContentError};
pub use services::{
    service_staffing_report, ServiceConsumer, ServiceError, ServiceKind, ServiceReport,
    ServiceSite, ServiceStaffingCounts, ServiceStaffingKind, ServiceStaffingReport,
    ServiceStaffingSite, ServiceStore, ServiceTier, MAX_SERVICE_CAPACITY, MAX_SERVICE_RADIUS_M,
    MAX_SERVICE_RESEARCH_PER_DAY, MAX_SERVICE_SITES, SCHOOL_DEMAND_PER_RESIDENT,
    SERVICES_FORMAT_VERSION, SERVICE_DEMAND_UNITS_PER_STAFF, WORKER_SERVICE_DEMAND,
};
pub use settlement::{
    MigrationReport, Settlement, SettlementError, SettlementMember, SettlementPermission,
    SettlementRequest, SettlementRole, SettlementStore, MAX_SETTLEMENTS,
    MAX_SETTLEMENTS_OWNED_PER_PLAYER, MAX_SETTLEMENT_ID, MAX_SETTLEMENT_MEMBERS,
    MAX_SETTLEMENT_NAME_CHARS, MAX_SETTLEMENT_OWNER_CHARS, MAX_SETTLEMENT_RADIUS_M,
    MIN_SETTLEMENT_RADIUS_M, SETTLEMENT_FORMAT_VERSION, SETTLEMENT_FORMAT_VERSION_V1,
};
pub use settlement_tax::{
    resolve_settlement_tax, SettlementTaxError, SettlementTaxKind, SettlementTaxKindTotal,
    SettlementTaxResolution, SettlementTaxRow, SettlementTaxSite, SETTLEMENT_TAX_CAP,
};
pub use tax_composition::{
    compose_tax_multiplier, TaxCompositionError, TaxLocation, MAX_TAX_COMPOSITION_SETTLEMENT_RATE,
    TAX_COMPOSITION_CAP,
};
pub use terraform::{
    apply_terraform, level_heights, plan_terraform, TerraformMode, TerraformPlan, TerraformRequest,
    TerraformResult, TerraformUndo, LEVEL_BLEND, MAX_TERRAFORM_RADIUS_M, MAX_TERRAFORM_SLOPE_M,
    REASON_HEIGHT_LIMIT, REASON_INVALID_CENTER, REASON_INVALID_RADIUS, REASON_INVALID_TARGET,
    REASON_NO_CELLS, REASON_PLACEMENT_BLOCKED, REASON_SLOPE_BUDGET, REASON_WATER,
    TERRAFORM_COST_PER_M3,
};
pub use tourism::{
    quantize_2dp, quantize_weight, TourismAttraction, TourismAttractionKind, TourismError,
    TourismInput, TourismSite, TourismState, TourismStore, BASE_VISITORS_PER_DAY,
    CIVIC_VISITORS_PER_DAY, DAY_VARIATION_PERMILLE, LANDMARK_VISITORS_PER_DAY,
    MAX_ATTRACTION_WEIGHT, MAX_LODGING_CAPACITY, MAX_SPEND_PER_DAY, MAX_TOURISM_ATTRACTIONS,
    MAX_VISITORS_PER_DAY, MIN_BEAUTY_FACTOR, MIN_ROAD_ACCESS_FACTOR, MONEY_SCALE, OVERNIGHT_SHARE,
    PARK_VISITORS_PER_DAY, TOURISM_FORMAT_VERSION, VISITOR_SPEND_PER_DAY,
};
pub use trades::{Trade, TradeError, TradePool};
pub use traffic::{
    edge_daily_capacity, edge_daily_capacity_width, travel_time_seconds,
    travel_time_seconds_congested, CommuteFlow, CongestionEdge, CongestionReport, FlowField,
    FlowFieldCache, RoadGraph, RoadNode, TrafficError, TrafficStats, CONGESTION_TOP_EDGES,
    DEFAULT_CONGESTION_ITERATIONS, DEFAULT_EDGE_DAILY_CAPACITY, DEFAULT_EDGE_WIDTH_M,
    DEFAULT_TRAVEL_SPEED_MPS, MAX_CONGESTION_EDGES, MAX_CONGESTION_FACTOR, MAX_CONGESTION_FLOWS,
    MAX_CONGESTION_ITERATIONS, MAX_CONGESTION_TRIPS_PER_FLOW, MAX_TRAFFIC_NODES, MAX_TRAFFIC_ROADS,
};
pub use transit::{
    sanitize_line_name, snap_to_road, validate_service_window, TransitError, TransitLine,
    TransitLineRequest, TransitReport, TransitStop, TransitStore, DEFAULT_BUS_CAPACITY,
    DEFAULT_BUS_FARE, DEFAULT_BUS_HEADWAY_S, MAX_STOPS_PER_LINE, MAX_TRANSIT_ADVANCE_DAYS,
    MAX_TRANSIT_FARE, MAX_TRANSIT_HEADWAY_S, MAX_TRANSIT_LINES, MAX_TRANSIT_LINE_ID,
    MAX_TRANSIT_LINE_NAME_CHARS, MAX_TRANSIT_VEHICLE_CAPACITY, MIN_STOPS_PER_LINE,
    MIN_TRANSIT_HEADWAY_S, RIDERSHIP_SHARE_DENOMINATOR, RIDERSHIP_SHARE_NUMERATOR,
    SERVICE_MINUTES_PER_DAY, STOP_SNAP_RADIUS_M, STOP_WALK_RADIUS_M, TRANSIT_FORMAT_VERSION,
    TRANSIT_SECONDS_PER_DAY,
};
pub use tutorial::{
    evaluate as evaluate_tutorial, TutorialInput, TutorialReport, TutorialStep, TutorialStepState,
};
pub use upgrade::{
    apply_upgrade, tier_max_height_m, tier_max_stories, tier_name, tier_system, upgrade_cost,
    upgrade_days, upgrade_placement, upgrade_plan, UpgradeApply, UpgradePlan, UpgradeRequest,
    UpgradeSource, UpgradeTarget, MATERIAL_TIER_NAMES, MAX_UPGRADE_TIER,
    UPGRADE_COST_PER_M2_PER_TIER, UPGRADE_DAYS_PER_M2_PER_TIER, UPGRADE_DAYS_PER_TIER,
};
pub use utilities::{
    UtilityConsumer, UtilityError, UtilityKind, UtilityReport, UtilitySite, UtilityStore,
    DEFAULT_POWER_RADIUS_M, DEFAULT_WATER_RADIUS_M, MAX_UTILITY_CAPACITY, MAX_UTILITY_RADIUS_M,
    MAX_UTILITY_SITES, POWER_CAPACITY_PER_SITE, POWER_PER_RESIDENT, POWER_PER_WORKER,
    UTILITIES_FORMAT_VERSION, WATER_CAPACITY_PER_SITE, WATER_PER_RESIDENT,
};
pub use voxel_edit::{
    in_bounds, is_canonical_blueprint_hash, validate_batch, EditBatchError, PlacedBlueprintEdit,
    VoxelEdit, VoxelEditError, BLUEPRINT_HASH_HEX_LEN, BLUEPRINT_HASH_PREFIX, MATERIAL_EMPTY,
    MATERIAL_RESERVED, MAX_EDITS_PER_BATCH, MAX_EDIT_LOG,
};
pub use waste::{
    WasteBuilding, WasteConsumer, WasteError, WastePolicy, WasteReport, WasteSite, WasteSiteKind,
    WasteStore, DEFAULT_LANDFILL_RADIUS_M, DEFAULT_RECYCLING_RADIUS_M, HYGIENE_DECAY_PER_DAY,
    HYGIENE_RECOVERY_PER_DAY, LANDFILL_CAPACITY_PER_SITE, LOW_HYGIENE_THRESHOLD,
    MAX_ADVANCE_DAYS as MAX_WASTE_ADVANCE_DAYS, MAX_RECYCLING_SHARE, MAX_WASTE_BUILDINGS,
    MAX_WASTE_CAPACITY, MAX_WASTE_RADIUS_M, MAX_WASTE_SITES, RECYCLING_CAPACITY_PER_SITE,
    WASTE_FORMAT_VERSION, WASTE_PER_RESIDENT_PER_DAY, WASTE_PER_WORKER_PER_DAY,
};
pub use weather::{
    construction_speed_for, day_for_seconds, forecast_for, heating_demand_for, modifiers_for,
    season_for, wind_for, wind_vector, Season, WeatherCondition, WeatherForecast, WeatherModifiers,
    WindVector, CLEAR_BUILD_SPEED, DAYS_PER_SEASON, DEFAULT_WEATHER_SEED, MAX_BUILD_SPEED,
    MIN_BUILD_SPEED, NEUTRAL_HEATING_FACTOR, RAIN_BUILD_SPEED, SEASONS as WEATHER_SEASONS,
    SECONDS_PER_DAY as WEATHER_SECONDS_PER_DAY, SNOW_BUILD_SPEED, WIND_MAX_SPEED_MPS,
    WIND_MIN_FRACTION, WINTER_HEATING_FACTOR,
};
pub use zone::{
    cell_at_world, cell_center_world, zone_mix_by_settlement, zone_tax_multipliers,
    SettlementZoneMix, ZoneCell, ZoneError, ZoneKind, ZoneMix, ZoneStore, MAX_ZONE_CELLS,
    MAX_ZONE_CELL_COORD, ZONE_CELL_M, ZONE_FORMAT_VERSION,
};
pub use zone_growth::{
    evaluate_zone_growth, growth_blueprints, select_zone_growth_plan, ZoneGrowthBlueprint,
    ZoneGrowthCandidate, ZoneGrowthCell, ZoneGrowthCounts, ZoneGrowthDemand, ZoneGrowthInput,
    ZoneGrowthPlan, ZoneGrowthPlanStatus, ZoneGrowthReason, ZoneGrowthReport, ZoneGrowthRoad,
    ZoneGrowthSite, ZoneGrowthUse, MAX_ZONE_GROWTH_CELLS, MAX_ZONE_GROWTH_ROADS,
    MAX_ZONE_GROWTH_SITES, ZONE_GROWTH_ROAD_GAP_M,
};

/// Floor-to-floor height used by the synthetic layout, in meters.
pub const FLOOR_HEIGHT_M: f32 = 3.0;

/// Gap between a building footprint and its lot boundary, in meters.
///
/// Adjacent lots therefore have at least `2 * LOT_MARGIN_M` of open space
/// between buildings, and road strips between blocks stay empty.
pub const LOT_MARGIN_M: f32 = 1.5;

/// Scale of the synthetic city to generate.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[repr(u8)]
pub enum CityTier {
    /// Village-scale settlement: low-rise, sparse, and compact.
    Early = 0,
    /// Town-scale settlement: mid-rise, mixed use, and denser.
    Mid = 1,
    /// Metropolis-scale settlement: high-rise core with low-rise outskirts.
    Late = 2,
}

impl CityTier {
    /// Every tier, in ascending scale order.
    pub const ALL: [Self; 3] = [Self::Early, Self::Mid, Self::Late];

    /// Short lowercase name used in benchmark output and documentation.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Early => "early",
            Self::Mid => "mid",
            Self::Late => "late",
        }
    }

    /// Population target for the tier.
    #[must_use]
    pub const fn target_population(self) -> u32 {
        match self {
            Self::Early => 500,
            Self::Mid => 100_000,
            Self::Late => 1_000_000,
        }
    }

    /// Building-count target for the tier.
    #[must_use]
    pub const fn target_buildings(self) -> u32 {
        match self {
            Self::Early => 200,
            Self::Mid => 10_000,
            Self::Late => 100_000,
        }
    }

    /// Side length of the square city bounds, in meters.
    #[must_use]
    pub const fn extent_m(self) -> f32 {
        match self {
            Self::Early => 600.0,
            Self::Mid => 3_000.0,
            Self::Late => 8_000.0,
        }
    }
}

impl fmt::Display for CityTier {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

/// Use of a synthetic building.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[repr(u8)]
pub enum BuildingKind {
    /// Detached low-rise house.
    House = 0,
    /// Multi-storey residential building.
    Apartment = 1,
    /// Street-level shop or mixed-use low-rise.
    Shop = 2,
    /// Office or tower.
    Office = 3,
    /// Warehouse, workshop, or light industry.
    Industry = 4,
}

impl BuildingKind {
    /// Every kind, in documentation order.
    pub const ALL: [Self; 5] = [
        Self::House,
        Self::Apartment,
        Self::Shop,
        Self::Office,
        Self::Industry,
    ];

    /// Short lowercase name used in documentation and tests.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::House => "house",
            Self::Apartment => "apartment",
            Self::Shop => "shop",
            Self::Office => "office",
            Self::Industry => "industry",
        }
    }
}

impl fmt::Display for BuildingKind {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

/// One box-shaped building in a synthetic layout.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct BuildingInstance {
    /// Stable, zero-based identity within the layout.
    pub id: u32,
    /// Center of the building box, in meters.
    pub position: [f32; 3],
    /// Full box extent `[width, height, depth]`, in meters.
    pub size: [f32; 3],
    /// Linear RGB color in `0.0..=1.0` used by the render benchmark.
    pub color: [f32; 3],
    /// Building use.
    pub kind: BuildingKind,
}

impl BuildingInstance {
    /// Number of 3 m floors implied by [`Self::size`].
    #[must_use]
    pub fn floors(self) -> u16 {
        (self.size[1] / FLOOR_HEIGHT_M).round() as u16
    }
}

/// A complete synthetic city for one tier and seed.
#[derive(Debug, Clone, PartialEq)]
pub struct CityLayout {
    /// Tier this layout was generated for.
    pub tier: CityTier,
    /// Seed used for generation.
    pub seed: u64,
    /// Population target for the tier.
    ///
    /// This is a benchmark input, not a sum of simulated residents. Building
    /// occupancy is intentionally out of scope.
    pub population: u32,
    /// Buildings in deterministic generation order.
    pub buildings: Vec<BuildingInstance>,
    /// City bounds as `[min_x, min_z, max_x, max_z]`, in meters.
    pub bounds_m: [f32; 4],
}

impl CityLayout {
    /// Generate a deterministic layout for `tier` and `seed`.
    ///
    /// The layout uses a centered street grid. Blocks are separated by empty
    /// road strips; buildings sit inside disjoint lots, inset by
    /// [`LOT_MARGIN_M`], so footprints never overlap.
    ///
    /// # Errors
    ///
    /// Returns [`CityError`] if the tier configuration cannot fit its building
    /// target or if generation misses the tier count tolerance. The current
    /// tier constants satisfy both checks, so this is an invariant guard rather
    /// than a normal runtime failure.
    pub fn generate(tier: CityTier, seed: u64) -> Result<Self, CityError> {
        let config = TierConfig::for_tier(tier);
        let blocks = config.blocks_per_axis();
        if blocks == 0 {
            return Err(CityError::EmptyLotGrid { tier });
        }

        let candidate_lots = config.candidate_lots(blocks);
        let target = usize::try_from(config.buildings).unwrap_or(usize::MAX);
        if candidate_lots < target {
            return Err(CityError::InsufficientLots {
                tier,
                required: config.buildings,
                available: u32::try_from(candidate_lots).unwrap_or(u32::MAX),
            });
        }

        let pitch = config.block_m + config.road_m;
        let grid_extent = blocks as f32 * config.block_m + (blocks - 1) as f32 * config.road_m;
        let grid_origin = -grid_extent * 0.5;
        let lot_m = config.block_m / config.lots_per_axis as f32;
        let max_footprint = (lot_m - 2.0 * LOT_MARGIN_M).max(1.0);
        let half_extent = config.extent_m * 0.5;

        let tier_salt = 0x9E37_79B9_7F4A_7C15_u64.wrapping_mul(tier as u64 + 1);
        let mut rng = Pcg32::new(seed ^ tier_salt);
        let mut buildings = Vec::with_capacity(target);
        let mut lot_index = 0_u64;
        let target_u64 = target as u64;
        let candidate_u64 = candidate_lots as u64;

        for block_z in 0..blocks {
            let block_z0 = grid_origin + block_z as f32 * pitch;
            for block_x in 0..blocks {
                let block_x0 = grid_origin + block_x as f32 * pitch;
                for lot_z in 0..config.lots_per_axis {
                    let lot_center_z = block_z0 + (lot_z as f32 + 0.5) * lot_m;
                    for lot_x in 0..config.lots_per_axis {
                        // Exactly `target` lots survive, spread across the grid
                        // by an arithmetic progression modulo the lot count.
                        let keep = (lot_index * target_u64) % candidate_u64 < target_u64;
                        lot_index += 1;
                        if !keep {
                            continue;
                        }

                        let lot_center_x = block_x0 + (lot_x as f32 + 0.5) * lot_m;
                        let radius = (lot_center_x * lot_center_x + lot_center_z * lot_center_z)
                            .sqrt()
                            / half_extent;
                        let centrality = (1.0 - radius).clamp(0.0, 1.0);
                        let core = smoothstep(0.30, 0.85, centrality);

                        let kind = pick_kind(tier, core, &mut rng);
                        let floors = pick_floors(tier, kind, core, &mut rng);
                        let height = floors as f32 * FLOOR_HEIGHT_M;
                        let (width, depth) = pick_footprint(kind, max_footprint, &mut rng);

                        // Jitter inside the lot, never past the margin.
                        let slack_x = (lot_m - 2.0 * LOT_MARGIN_M - width).max(0.0);
                        let slack_z = (lot_m - 2.0 * LOT_MARGIN_M - depth).max(0.0);
                        let x = lot_center_x + (rng.next_f32() - 0.5) * slack_x;
                        let z = lot_center_z + (rng.next_f32() - 0.5) * slack_z;
                        let color = pick_color(tier, kind, &mut rng);

                        // The tier targets top out at 100,000 buildings, so the
                        // index always fits in `u32`.
                        buildings.push(BuildingInstance {
                            id: buildings.len() as u32,
                            position: [x, height * 0.5, z],
                            size: [width, height, depth],
                            color,
                            kind,
                        });
                    }
                }
            }
        }

        let actual = u32::try_from(buildings.len()).unwrap_or(u32::MAX);
        let tolerance = config.buildings / 10;
        if actual.abs_diff(config.buildings) > tolerance {
            return Err(CityError::CountOutOfTolerance {
                tier,
                target: config.buildings,
                actual,
            });
        }

        Ok(Self {
            tier,
            seed,
            population: config.population,
            buildings,
            bounds_m: [-half_extent, -half_extent, half_extent, half_extent],
        })
    }

    /// Number of buildings in the layout.
    #[must_use]
    pub fn building_count(&self) -> usize {
        self.buildings.len()
    }

    /// Width of the city bounds, in meters.
    #[must_use]
    pub fn bounds_width(&self) -> f32 {
        self.bounds_m[2] - self.bounds_m[0]
    }

    /// Depth of the city bounds, in meters.
    #[must_use]
    pub fn bounds_depth(&self) -> f32 {
        self.bounds_m[3] - self.bounds_m[1]
    }

    /// Stable 64-bit checksum of the layout contents.
    ///
    /// The checksum is FNV-1a over the tier, seed, population, bounds, and every
    /// building field. It is intended for benchmark logs and regression
    /// comparisons within the same build, not as a cryptographic hash.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let mut hash = Fnv1a::new();
        hash.write_u8(self.tier as u8);
        hash.write_u64(self.seed);
        hash.write_u32(self.population);
        for bound in self.bounds_m {
            hash.write_f32(bound);
        }
        hash.write_u64(self.buildings.len() as u64);
        for building in &self.buildings {
            hash.write_u32(building.id);
            hash.write_u8(building.kind as u8);
            for component in building.position {
                hash.write_f32(component);
            }
            for component in building.size {
                hash.write_f32(component);
            }
            for component in building.color {
                hash.write_f32(component);
            }
        }
        hash.finish()
    }
}

/// Generation errors.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CityError {
    /// The tier configuration produced no blocks.
    EmptyLotGrid {
        /// Tier that failed.
        tier: CityTier,
    },
    /// The lot grid cannot fit the tier's building target.
    InsufficientLots {
        /// Tier that failed.
        tier: CityTier,
        /// Buildings the tier asks for.
        required: u32,
        /// Candidate lots available in the grid.
        available: u32,
    },
    /// Generation produced a building count outside the tier tolerance.
    CountOutOfTolerance {
        /// Tier that failed.
        tier: CityTier,
        /// Target building count.
        target: u32,
        /// Actual building count.
        actual: u32,
    },
}

impl fmt::Display for CityError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::EmptyLotGrid { tier } => {
                write!(f, "{tier} tier produced an empty lot grid")
            }
            Self::InsufficientLots {
                tier,
                required,
                available,
            } => write!(
                f,
                "{tier} tier needs {required} lots but the grid has {available}"
            ),
            Self::CountOutOfTolerance {
                tier,
                target,
                actual,
            } => write!(
                f,
                "{tier} tier generated {actual} buildings, outside the target of {target} ±10%"
            ),
        }
    }
}

impl Error for CityError {}

/// Per-tier generation constants.
struct TierConfig {
    extent_m: f32,
    road_m: f32,
    block_m: f32,
    lots_per_axis: usize,
    population: u32,
    buildings: u32,
}

impl TierConfig {
    const fn for_tier(tier: CityTier) -> Self {
        match tier {
            CityTier::Early => Self {
                extent_m: tier.extent_m(),
                road_m: 12.0,
                block_m: 48.0,
                lots_per_axis: 2,
                population: tier.target_population(),
                buildings: tier.target_buildings(),
            },
            CityTier::Mid => Self {
                extent_m: tier.extent_m(),
                road_m: 14.0,
                block_m: 40.0,
                lots_per_axis: 2,
                population: tier.target_population(),
                buildings: tier.target_buildings(),
            },
            CityTier::Late => Self {
                extent_m: tier.extent_m(),
                road_m: 16.0,
                block_m: 34.0,
                lots_per_axis: 2,
                population: tier.target_population(),
                buildings: tier.target_buildings(),
            },
        }
    }

    fn blocks_per_axis(&self) -> usize {
        let pitch = self.block_m + self.road_m;
        let blocks = ((self.extent_m - self.road_m) / pitch).floor();
        blocks.max(0.0) as usize
    }

    fn candidate_lots(&self, blocks: usize) -> usize {
        let lots_per_block = self.lots_per_axis * self.lots_per_axis;
        blocks.saturating_mul(blocks).saturating_mul(lots_per_block)
    }
}

/// Weighted building-kind choice for a tier and normalized core factor.
///
/// `core` is 0 on the outskirts and 1 in the center.
fn kind_weights(tier: CityTier, core: f32) -> [f32; 5] {
    match tier {
        CityTier::Early => [0.70, 0.06, 0.16, 0.02, 0.06],
        CityTier::Mid => [
            0.22 - 0.12 * core,
            0.30 + 0.12 * core,
            0.20,
            0.20 + 0.10 * core,
            0.08 - 0.04 * core,
        ],
        CityTier::Late => [
            0.48 - 0.46 * core,
            0.16 + 0.26 * core,
            0.14 - 0.04 * core,
            0.05 + 0.37 * core,
            0.17 - 0.10 * core,
        ],
    }
}

fn pick_kind(tier: CityTier, core: f32, rng: &mut Pcg32) -> BuildingKind {
    let weights = kind_weights(tier, core);
    let total: f32 = weights.iter().sum();
    let mut roll = rng.next_f32() * total;
    for (index, weight) in weights.iter().enumerate() {
        if roll < *weight {
            return BuildingKind::ALL[index];
        }
        roll -= *weight;
    }
    BuildingKind::Industry
}

/// Floor range before the tier's central-height scaling.
fn floor_range(tier: CityTier, kind: BuildingKind) -> (u32, u32) {
    match tier {
        CityTier::Early => match kind {
            BuildingKind::House => (2, 3),
            BuildingKind::Apartment => (3, 5),
            BuildingKind::Shop => (1, 2),
            BuildingKind::Office => (3, 5),
            BuildingKind::Industry => (2, 3),
        },
        CityTier::Mid => match kind {
            BuildingKind::House => (2, 4),
            BuildingKind::Apartment => (6, 14),
            BuildingKind::Shop => (2, 3),
            BuildingKind::Office => (8, 22),
            BuildingKind::Industry => (3, 5),
        },
        CityTier::Late => match kind {
            BuildingKind::House => (2, 4),
            BuildingKind::Apartment => (8, 28),
            BuildingKind::Shop => (2, 4),
            BuildingKind::Office => (16, 60),
            BuildingKind::Industry => (3, 6),
        },
    }
}

fn pick_floors(tier: CityTier, kind: BuildingKind, core: f32, rng: &mut Pcg32) -> u32 {
    let (min, max) = floor_range(tier, kind);
    let scale = match (tier, kind) {
        (CityTier::Mid, BuildingKind::Apartment | BuildingKind::Office) => 0.70 + 0.30 * core,
        (CityTier::Late, BuildingKind::Apartment) => 0.40 + 0.60 * core,
        (CityTier::Late, BuildingKind::Office) => 0.28 + 0.72 * core,
        _ => 1.0,
    };
    let low = ((min as f32) * scale).round().max(1.0) as u32;
    let high = ((max as f32) * scale).round().max(low as f32) as u32;
    let span = high - low + 1;
    low + rng.next_u32() % span
}

/// Footprint ranges `(min_width, max_width, min_depth, max_depth)` by kind.
fn footprint_range(kind: BuildingKind) -> (f32, f32, f32, f32) {
    match kind {
        BuildingKind::House => (7.0, 12.0, 8.0, 14.0),
        BuildingKind::Apartment => (10.0, 15.0, 12.0, 16.0),
        BuildingKind::Shop => (8.0, 14.0, 9.0, 16.0),
        BuildingKind::Office => (11.0, 15.0, 12.0, 16.0),
        BuildingKind::Industry => (12.0, 16.0, 12.0, 18.0),
    }
}

fn pick_footprint(kind: BuildingKind, limit: f32, rng: &mut Pcg32) -> (f32, f32) {
    let (min_width, max_width, min_depth, max_depth) = footprint_range(kind);
    (
        pick_extent(min_width, max_width, limit, rng),
        pick_extent(min_depth, max_depth, limit, rng),
    )
}

fn pick_extent(min: f32, max: f32, limit: f32, rng: &mut Pcg32) -> f32 {
    let low = min.min(limit).max(1.0);
    let high = max.min(limit).max(low);
    low + rng.next_f32() * (high - low)
}

const HOUSE_PALETTE: [[f32; 3]; 3] = [[0.78, 0.70, 0.56], [0.68, 0.47, 0.35], [0.55, 0.44, 0.32]];

const APARTMENT_PALETTE: [[f32; 3]; 3] =
    [[0.74, 0.73, 0.69], [0.66, 0.50, 0.40], [0.80, 0.78, 0.72]];

const SHOP_PALETTE: [[f32; 3]; 3] = [[0.86, 0.78, 0.62], [0.40, 0.58, 0.56], [0.72, 0.36, 0.30]];

const OFFICE_PALETTE: [[f32; 3]; 3] = [[0.45, 0.58, 0.68], [0.62, 0.64, 0.67], [0.32, 0.38, 0.44]];

const INDUSTRY_PALETTE: [[f32; 3]; 3] =
    [[0.58, 0.42, 0.32], [0.52, 0.52, 0.49], [0.66, 0.56, 0.36]];

fn palette(kind: BuildingKind) -> &'static [[f32; 3]; 3] {
    match kind {
        BuildingKind::House => &HOUSE_PALETTE,
        BuildingKind::Apartment => &APARTMENT_PALETTE,
        BuildingKind::Shop => &SHOP_PALETTE,
        BuildingKind::Office => &OFFICE_PALETTE,
        BuildingKind::Industry => &INDUSTRY_PALETTE,
    }
}

fn tier_tint(tier: CityTier) -> [f32; 3] {
    match tier {
        CityTier::Early => [0.02, 0.01, -0.02],
        CityTier::Mid => [0.0, 0.0, 0.0],
        CityTier::Late => [-0.03, 0.0, 0.035],
    }
}

fn pick_color(tier: CityTier, kind: BuildingKind, rng: &mut Pcg32) -> [f32; 3] {
    let palette = palette(kind);
    let base = palette[(rng.next_u32() as usize) % palette.len()];
    let tint = tier_tint(tier);
    let mut color = [0.0; 3];
    for (channel, value) in color.iter_mut().enumerate() {
        let jitter = (rng.next_f32() - 0.5) * 0.07;
        *value = (base[channel] + tint[channel] + jitter).clamp(0.0, 1.0);
    }
    color
}

fn smoothstep(edge0: f32, edge1: f32, value: f32) -> f32 {
    let t = ((value - edge0) / (edge1 - edge0)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// Small PCG32 generator, following the pattern in `core_sim::active`.
///
/// Only wrapping integer arithmetic is used for the state transition.
#[derive(Debug, Clone)]
struct Pcg32 {
    state: u64,
    increment: u64,
}

impl Pcg32 {
    const MULTIPLIER: u64 = 6_364_136_223_846_793_005;
    const F32_SCALE: f32 = 1.0 / 16_777_216.0;

    fn new(seed: u64) -> Self {
        let mut rng = Self {
            state: 0,
            increment: (seed << 1) | 1,
        };
        rng.next_u32();
        rng.state = rng.state.wrapping_add(seed);
        rng.next_u32();
        rng
    }

    fn next_u32(&mut self) -> u32 {
        let old = self.state;
        self.state = old
            .wrapping_mul(Self::MULTIPLIER)
            .wrapping_add(self.increment);
        let xorshifted = (((old >> 18) ^ old) >> 27) as u32;
        let rotation = (old >> 59) as u32;
        xorshifted.rotate_right(rotation)
    }

    fn next_f32(&mut self) -> f32 {
        (self.next_u32() >> 8) as f32 * Self::F32_SCALE
    }
}

/// FNV-1a 64-bit hasher for [`CityLayout::checksum`].
struct Fnv1a(u64);

impl Fnv1a {
    const OFFSET_BASIS: u64 = 0xcbf2_9ce4_8422_2325;
    const PRIME: u64 = 0x0000_0100_0000_01b3;

    fn new() -> Self {
        Self(Self::OFFSET_BASIS)
    }

    fn write_u8(&mut self, value: u8) {
        self.0 ^= u64::from(value);
        self.0 = self.0.wrapping_mul(Self::PRIME);
    }

    fn write_u32(&mut self, value: u32) {
        for byte in value.to_le_bytes() {
            self.write_u8(byte);
        }
    }

    fn write_u64(&mut self, value: u64) {
        for byte in value.to_le_bytes() {
            self.write_u8(byte);
        }
    }

    fn write_f32(&mut self, value: f32) {
        self.write_u32(value.to_bits());
    }

    fn finish(self) -> u64 {
        self.0
    }
}

#[cfg(test)]
mod content_registry_faults;

#[cfg(test)]
mod tests {
    use std::collections::HashMap;

    use super::{BuildingInstance, CityLayout, CityTier, FLOOR_HEIGHT_M};

    const SEED: u64 = 0x5EED_0000_0000_0001;
    const CELL_M: f32 = 32.0;

    #[test]
    fn counts_match_tier_targets_exactly() {
        for tier in CityTier::ALL {
            let layout = CityLayout::generate(tier, SEED).expect("layout generates");
            let target = tier.target_buildings();
            let actual = layout.building_count() as u32;
            assert_eq!(actual, target, "{tier}: building count");
            assert_eq!(layout.population, tier.target_population());
        }
    }

    #[test]
    fn golden_checksums_pin_the_fixture_layouts() {
        let expected = [
            (CityTier::Early, 16_539_281_832_476_610_770_u64),
            (CityTier::Mid, 1_997_117_545_588_945_985_u64),
            (CityTier::Late, 13_094_279_148_273_860_104_u64),
        ];
        for (tier, checksum) in expected {
            let layout = CityLayout::generate(tier, SEED).expect("layout generates");
            assert_eq!(layout.checksum(), checksum, "{tier}: checksum drifted");
        }
    }

    #[test]
    fn smoke_seed_late_checksum_is_stable() {
        let layout = CityLayout::generate(CityTier::Late, 2026).expect("layout generates");
        assert_eq!(layout.checksum(), 2_595_171_946_372_580_485);
    }

    #[test]
    fn same_seed_produces_identical_layouts() {
        for tier in CityTier::ALL {
            let first = CityLayout::generate(tier, SEED).expect("layout generates");
            let second = CityLayout::generate(tier, SEED).expect("layout generates");
            assert_eq!(first, second, "{tier}: same seed changed the layout");
            assert_eq!(first.checksum(), second.checksum());
        }
    }

    #[test]
    fn different_seeds_produce_different_layouts() {
        for tier in CityTier::ALL {
            let first = CityLayout::generate(tier, 1).expect("layout generates");
            let second = CityLayout::generate(tier, 2).expect("layout generates");
            assert_ne!(
                first.checksum(),
                second.checksum(),
                "{tier}: different seeds produced the same checksum"
            );
        }
    }

    #[test]
    fn bounds_contain_every_building() {
        for tier in CityTier::ALL {
            let layout = CityLayout::generate(tier, SEED).expect("layout generates");
            let [min_x, min_z, max_x, max_z] = layout.bounds_m;
            for building in &layout.buildings {
                assert!(building.size[0] > 0.0);
                assert!(building.size[1] > 0.0);
                assert!(building.size[2] > 0.0);
                let half_x = building.size[0] * 0.5;
                let half_z = building.size[2] * 0.5;
                assert!(
                    building.position[0] - half_x >= min_x - f32::EPSILON,
                    "{tier}: building {} escapes min x",
                    building.id
                );
                assert!(
                    building.position[0] + half_x <= max_x + f32::EPSILON,
                    "{tier}: building {} escapes max x",
                    building.id
                );
                assert!(
                    building.position[2] - half_z >= min_z - f32::EPSILON,
                    "{tier}: building {} escapes min z",
                    building.id
                );
                assert!(
                    building.position[2] + half_z <= max_z + f32::EPSILON,
                    "{tier}: building {} escapes max z",
                    building.id
                );
            }
        }
    }

    #[test]
    fn footprints_do_not_overlap() {
        for tier in CityTier::ALL {
            let layout = CityLayout::generate(tier, SEED).expect("layout generates");
            assert_no_overlaps(&layout.buildings);
        }
    }

    #[test]
    fn tiers_scale_in_population_buildings_and_area() {
        let early = CityLayout::generate(CityTier::Early, SEED).expect("layout");
        let mid = CityLayout::generate(CityTier::Mid, SEED).expect("layout");
        let late = CityLayout::generate(CityTier::Late, SEED).expect("layout");

        assert!(early.building_count() < mid.building_count());
        assert!(mid.building_count() < late.building_count());
        assert!(early.population < mid.population);
        assert!(mid.population < late.population);
        assert!(early.bounds_width() < mid.bounds_width());
        assert!(mid.bounds_width() < late.bounds_width());
        assert!(early.bounds_depth() < mid.bounds_depth());
        assert!(mid.bounds_depth() < late.bounds_depth());
        assert_eq!(early.bounds_width(), early.bounds_depth());
        assert_eq!(mid.bounds_width(), mid.bounds_depth());
        assert_eq!(late.bounds_width(), late.bounds_depth());
    }

    #[test]
    fn ids_are_unique_and_sequential() {
        for tier in CityTier::ALL {
            let layout = CityLayout::generate(tier, SEED).expect("layout generates");
            for (expected, building) in layout.buildings.iter().enumerate() {
                assert_eq!(
                    building.id,
                    u32::try_from(expected).expect("count fits u32"),
                    "{tier}: building ids are not sequential"
                );
            }
        }
    }

    #[test]
    fn buildings_are_whole_floor_boxes_with_valid_colors() {
        for tier in CityTier::ALL {
            let layout = CityLayout::generate(tier, SEED).expect("layout generates");
            for building in &layout.buildings {
                assert!(building.floors() >= 1);
                let floors = f32::from(building.floors());
                assert!(
                    (building.size[1] - floors * FLOOR_HEIGHT_M).abs() < 1.0e-3,
                    "{tier}: building {} height is not a whole floor count",
                    building.id
                );
                for channel in building.color {
                    assert!(
                        (0.0..=1.0).contains(&channel),
                        "{tier}: building {} has color channel {channel}",
                        building.id
                    );
                }
            }
        }
    }

    fn assert_no_overlaps(buildings: &[BuildingInstance]) {
        let mut cells: HashMap<(i32, i32), Vec<usize>> = HashMap::new();
        for (index, building) in buildings.iter().enumerate() {
            let min_x = building.position[0] - building.size[0] * 0.5;
            let max_x = building.position[0] + building.size[0] * 0.5;
            let min_z = building.position[2] - building.size[2] * 0.5;
            let max_z = building.position[2] + building.size[2] * 0.5;
            for cell_z in cell_range(min_z, max_z) {
                for cell_x in cell_range(min_x, max_x) {
                    cells.entry((cell_x, cell_z)).or_default().push(index);
                }
            }
        }

        for bucket in cells.values() {
            for (offset, first) in bucket.iter().enumerate() {
                for second in &bucket[offset + 1..] {
                    let a = &buildings[*first];
                    let b = &buildings[*second];
                    assert!(
                        !overlaps(a, b),
                        "buildings {} and {} overlap: {:?} vs {:?}",
                        a.id,
                        b.id,
                        a,
                        b
                    );
                }
            }
        }
    }

    fn cell_range(min: f32, max: f32) -> std::ops::RangeInclusive<i32> {
        ((min / CELL_M).floor() as i32)..=((max / CELL_M).floor() as i32)
    }

    fn overlaps(a: &BuildingInstance, b: &BuildingInstance) -> bool {
        let a_min_x = a.position[0] - a.size[0] * 0.5;
        let a_max_x = a.position[0] + a.size[0] * 0.5;
        let a_min_z = a.position[2] - a.size[2] * 0.5;
        let a_max_z = a.position[2] + a.size[2] * 0.5;
        let b_min_x = b.position[0] - b.size[0] * 0.5;
        let b_max_x = b.position[0] + b.size[0] * 0.5;
        let b_min_z = b.position[2] - b.size[2] * 0.5;
        let b_max_z = b.position[2] + b.size[2] * 0.5;

        a_min_x < b_max_x && b_min_x < a_max_x && a_min_z < b_max_z && b_min_z < a_max_z
    }
}
