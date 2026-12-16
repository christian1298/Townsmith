extends Node3D

## Streamed-world placement preview.
##
## Fly over the procedural terrain, aim the ghost 24 m ahead, validate the
## rotated footprint, place a saved blueprint, and save/load the placement
## layer. The bridge owns validation and persistence; this node owns the ghost,
## placed meshes, HUD, and input.

const TerrainStreamer = preload("res://terrain_streamer.gd")
const EditorCamera = preload("res://editor_camera.gd")
const MayorCamera = preload("res://mayor_camera.gd")
const WorldI18n = preload("res://world_i18n.gd")
const ContentI18n = preload("res://content_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")
const InputBindings = preload("res://input_bindings.gd")
const MpPlacementUi = preload("res://mp_placement_ui.gd")
const ContrastAudit = preload("res://contrast_audit.gd")
const CampaignPanel = preload("res://campaign_panel.gd")
const CampaignBalance = preload("res://campaign_balance.gd")
const FirstHourGuide = preload("res://first_hour_guide.gd")
const FirstHourSmoke = preload("res://first_hour_smoke.gd")
const FirstHourServiceSmoke = preload("res://first_hour_service_smoke.gd")
const TutorialToolsSmoke = preload("res://tutorial_tools_smoke.gd")
const BuildingDetail = preload("res://building_detail.gd")
const BuildingDetailSmoke = preload("res://building_detail_smoke.gd")
const UpgradeSmoke = preload("res://upgrade_smoke.gd")
const MilestonesSmoke = preload("res://milestones_smoke.gd")
const CitizenDetail = preload("res://citizen_detail.gd")
const CitizenDetailSmoke = preload("res://citizen_detail_smoke.gd")
const DemandPanel = preload("res://demand_panel.gd")
const DemandHints = preload("res://demand_hints.gd")
const ZoneMixPanel = preload("res://zone_mix_panel.gd")
const DistrictBudgetPanel = preload("res://district_budget_panel.gd")
const Minimap = preload("res://minimap.gd")
const UtilityLines = preload("res://utility_lines.gd")
const BusLines = preload("res://bus_lines.gd")
const BusMarkers = preload("res://bus_markers.gd")
const BudgetBreakdown = preload("res://budget_breakdown.gd")
const ZoneGrowthPanel = preload("res://zone_growth_panel.gd")
const MaintenancePanel = preload("res://maintenance_panel.gd")
const AdvisorPanel = preload("res://advisor_panel.gd")
const PerfHudScene = preload("res://perf_hud.tscn")
const StalledSites = preload("res://stalled_sites.gd")
const BuildingMove = preload("res://building_move.gd")
const TerraformTool = preload("res://terraform_tool.gd")
const PedestrianTool = preload("res://pedestrian_tool.gd")
const TimeControlsScene = preload("res://time_controls.tscn")
const PhotoMode = preload("res://photo_mode.gd")
const PhotoGallery = preload("res://photo_gallery.gd")
const DataTablePanel = preload("res://data_table_panel.gd")
const EventsPanel = preload("res://events_panel.gd")
const AchievementsPanel = preload("res://achievements_panel.gd")
const BuildCatalog = preload("res://build_catalog.gd")
const ResearchPanel = preload("res://research_panel.gd")
const DistrictPolicyPanel = preload("res://district_policy_panel.gd")
const EventMarkers = preload("res://event_markers.gd")
const LandValuePanel = preload("res://land_value_panel.gd")
const ToastCenter = preload("res://toast_center.gd")
const ToastA11y = preload("res://toast_a11y.gd")
const SettlementScreenScene = preload("res://settlement_screen.tscn")
const PauseMenuScene = preload("res://pause_menu.tscn")
const ContentHotReload = preload("res://content_hot_reload.gd")
const VoxelMaterials = preload("res://voxel_materials.gd")
const SaveSlots = preload("res://save_slots.gd")
const SaveAsSmoke = preload("res://save_as_smoke.gd")
const ControlsHelpScene = preload("res://controls_help.tscn")
const CameraPresets = preload("res://camera_presets.gd")
const UiMotion = preload("res://ui_motion.gd")
const Profile = preload("res://profile.gd")
const ConstructionVisuals = preload("res://construction_visuals.gd")
const ConditionVisuals = preload("res://condition_visuals.gd")
const DayNight = preload("res://day_night.gd")
const Weather = preload("res://weather.gd")
const WeatherForecast = preload("res://weather_forecast.gd")
const NightLights = preload("res://night_lights.gd")
const TourismMarkers = preload("res://tourism_markers.gd")
const BUTTON_COUNT_GUARD := 12

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const DEFAULT_BLUEPRINT := "acceptance_house.tsbp"
## Pad-only build loop (docs/101 gamepad coverage). The D-pad or left stick
## moves the ghost, X rotates it, A commits, Y opens the blueprint library,
## Start opens the pause overlay (where Save Now lives), and B is the same
## back/pause gesture as Esc.
const GAMEPAD_ACTIONS := [
	"ui_up",
	"ui_down",
	"ui_left",
	"ui_right",
	"ui_accept",
	"ui_cancel",
	"rotate",
	"library",
	"save",
	"bulldoze",
	"time_focus",
	"guide",
	"detail",
	"bus_markers",
	"stalled_sites",
	"research",
]
const GAMEPAD_DEADZONE := 0.5
const GAMEPAD_GHOST_STEP_M := 2.0
## L3 (left-stick click) is the only standard pad button no build action owns.
## Photo mode consumes it before the build dispatcher, so a pad player can
## enter and leave the view without a keyboard.
const PHOTO_PAD_BUTTON := JOY_BUTTON_LEFT_STICK
## standalone shoulder taps drive the F7 heatmap: LB toggles it and RB cycles
## the metric, mirroring `F7` / `Shift+F7`. A shoulder held with a D-pad press
## stays the camera-preset chord (`camera_presets.gd`); only a clean tap is a
## heatmap action.
const HEATMAP_PAD_TOGGLE := JOY_BUTTON_LEFT_SHOULDER
const HEATMAP_PAD_CYCLE := JOY_BUTTON_RIGHT_SHOULDER
## Drag-run preview. One MultiMesh holds every cell of the current run; the
## cursor move only rewrites transforms and colours. `MAX_ROAD_PREVIEW_CELLS`
## matches `core_city::road::MAX_ROAD_LENGTH_M`, so the bridge's longest legal
## segment always fits without a mesh rebuild.
const MAX_ROAD_PREVIEW_CELLS := 512
const ROAD_PREVIEW_LIFT_M := 0.15
const ROAD_PREVIEW_VALID := Color(0.35, 0.85, 0.45, 0.55)
const ROAD_PREVIEW_INVALID := Color(0.95, 0.30, 0.25, 0.62)
const ROAD_PREVIEW_GREY := Color(0.55, 0.57, 0.58, 0.45)
const ROAD_PREVIEW_EMISSION := 0.4
const ROAD_PREVIEW_PULSE := 0.15
const ROAD_PREVIEW_PULSE_HZ := 4.0
## Surface tiers in ascending cost order. Alt+R cycles the pending run's tier
## while drawing, or edits an aimed/selected committed road through the bridge.
const ROAD_TIERS: Array[String] = ["dirt", "paved", "avenue"]
const ROAD_TIER_MULTIPLIERS := {"dirt": 1.0, "paved": 2.0, "avenue": 4.0}
const ROAD_TIER_COLORS := {
	"dirt": Color(0.48, 0.36, 0.24),
	"paved": Color(0.42, 0.44, 0.47),
	"avenue": Color(0.12, 0.13, 0.15),
}
const ROAD_AVENUE_LINE_COLOR := Color(0.92, 0.78, 0.22)
const ROAD_COST_PER_METRE := 250.0
const ROAD_TIER_DOWNGRADE_REFUND_SHARE := 0.5
## Pending road direction. Q cycles two-way -> forward -> reverse.
const ROAD_DIRECTION_TWO_WAY := 0
const ROAD_DIRECTION_FORWARD := 1
const ROAD_DIRECTION_REVERSE := 2
## One arrow per committed one-way segment; the pool is fixed like the
## preview pool, so rebuilding never allocates a new mesh or material.
const MAX_ROAD_ARROWS := 4096
const ROAD_ARROW_LIFT_M := 0.35
const ROAD_ARROW_COLOR := Color(1.0, 0.78, 0.20, 0.9)
## Bus line tool (docs/100 B-54). The bridge fixes the build cost at 5000
## and refunds 50% on removal; the shell shows the same quote and never
## invents a second price. `Shift+L` is free in the Mayor bindings (`L`
## alone is the loan shortcut; editor Shift+L is a separate context).
const BUS_LINE_BUILD_COST := 5000.0
const BUS_LINE_REMOVE_REFUND := 2500.0
const BUS_DEFAULT_CAPACITY := 40
const BUS_DEFAULT_HEADWAY_S := 600
const BUS_DEFAULT_FARE := 2.0
const BUS_MAX_STOPS := 256
const BUS_AIM_RADIUS_M := 8.0
const BUS_REFRESH_SECONDS := 1.0
const BUS_MARKERS_REFRESH_SECONDS := 1.0
## Bulldoze outline. The fill is deliberately translucent so the red box reads
## as a target, not a replacement mesh. The pulse is skipped entirely under
## Reduced motion (docs/102); it never changes the target or the refund.
const BULLDOZE_OUTLINE_COLOR := Color(0.95, 0.18, 0.16, 0.30)
const BULLDOZE_OUTLINE_EMISSION := 0.55
const BULLDOZE_OUTLINE_PULSE := 0.22
const BULLDOZE_OUTLINE_PULSE_HZ := 1.2
const BULLDOZE_OUTLINE_LIFT_M := 0.3
## Largest rectangle batch. Mirrors BULLDOZE_BATCH_CAP in the bridge so the
## preview and the batch agree.
const BULLDOZE_DRAG_MAX := 64
## Pad actions the dashboard's Demand & capacity rows own while focused. Other
## actions fall through to the normal build/pause dispatcher.
const DEMAND_PANEL_PAD_ACTIONS := ["ui_up", "ui_down", "ui_accept", "ui_cancel"]
## Pad actions the dashboard's Budget breakdown rows own while focused.
const BUDGET_PANEL_PAD_ACTIONS := ["ui_up", "ui_down", "ui_accept", "ui_cancel"]
## Pad actions the dashboard's read-only Zone mix rows own while focused.
const ZONE_MIX_PANEL_PAD_ACTIONS := ["ui_up", "ui_down", "ui_accept", "ui_cancel"]
## Pad actions the dashboard's Zone growth section owns while focused.
const ZONE_GROWTH_PANEL_PAD_ACTIONS := [
	"ui_up", "ui_down", "ui_left", "ui_right", "ui_accept", "ui_cancel",
]
## Pad actions the dashboard's read-only District budgets rows own while focused.
const DISTRICT_BUDGET_PANEL_PAD_ACTIONS := ["ui_up", "ui_down", "ui_accept", "ui_cancel"]
## Pad actions the dashboard's Maintenance section owns while focused.
const MAINTENANCE_PANEL_PAD_ACTIONS := [
	"ui_up", "ui_down", "ui_left", "ui_right", "ui_accept", "ui_cancel",
]
## Pad actions the dashboard's advisor action rows own while focused.
const ADVISOR_PANEL_PAD_ACTIONS := ["ui_up", "ui_down", "ui_accept", "ui_cancel"]
## Advisor codes whose target resolution needs the placement list/centres.
const ADVISOR_PLACEMENT_CODES := [
	"city.unemployment",
	"city.vacant_homes",
	"city.no_residents",
	"city.construction_stalled",
	"city.construction_active",
]
## `user://blueprints/library` is the same content-addressed store the editor
## and browser use. `--library-root` overrides it for the isolated smoke.
const LIBRARY_DIR := "user://blueprints/library"
const LIBRARY_MAX_ROWS := 8
# M0 campaign starter kit (docs/94). The order is deliberate: the workshop
# supplies the lumber camp jobs, the cottage supplies housing, and the school
# is the fifth tutorial step. Cycling filters this list through the catalog's
# per-age `available` flag, so age-gated entries appear only when the city
# reaches their age; the curated count stays three.
const CAMPAIGN_STARTER_IDS := ["base:workshop", "base:cottage", "base:school"]
const CAMPAIGN_MARKER_GROUP := "campaign_site_marker"
const CAMPAIGN_MARKER_Y := 41.5
# Transient objective feedback. One toast at a time: a newer event replaces the
# text and restarts the countdown (docs/94 §14).
const CAMPAIGN_TOAST_SECONDS := CampaignBalance.TOAST_SECONDS
# `--campaign-perf-smoke` evidence probe (docs/94 §19). It starts the campaign,
# waits for the first derived tutorial state, then samples the engine's
# process-time monitor over a fixed frame count. Frame-time values vary with the
# machine, so this probe is evidence for a playtest record, not a CI gate.
const CAMPAIGN_PERF_FRAMES := 240
const CAMPAIGN_PERF_TUTORIAL_FRAMES := 120
const DEFAULT_SAVE := "world.json"
const SLOT_DIR := "slots"
const SLOT_META_TEMPLATE := "slot-%d.meta.json"
const SLOT_META_LIMIT := 4096
## Display-only sibling of the name sidecar; written on every slot save.
const SLOT_INFO_TEMPLATE := "slot-%d.info.json"
const SLOT_FILE_TEMPLATE := "slot-%d.json"
# The campaign autosaves every 30 s once at least one placement exists, so a
# crash or a quit without F5 keeps the settlement. Smokes and headless runs
# never touch the developer's save.
## Fallback cadence when the settings file cannot be read. The live value is
## `_autosave_interval`, read once at setup from `MenuSettings`.
const AUTOSAVE_SECONDS := 30.0
const SAVE_INDICATOR_SECONDS := 12.0
# Balance-table aliases (docs/94 §20). The names stay so existing call sites do
# not churn; the values come from `campaign_balance.gd`.
const STARTING_TREASURY := CampaignBalance.STARTING_TREASURY
const LOAN_AMOUNT := CampaignBalance.LOAN_AMOUNT
# Each dashboard rebuild asks the bridge for the advisor plus city, economy,
# industry, utilities, services, construction, traffic, progression, and
# research summaries; traffic_state rebuilds the road graph. That is too much
# work per HUD update, so the visible panel is refreshed on this cadence.
const DASHBOARD_REFRESH_SECONDS := 0.5
const ZONE_HEAT_REFRESH_SECONDS := 1.0
## Health is a read-only HUD cache: one bridge read per second feeds the
## demand panel and the sickness warning.
const HEALTH_REFRESH_SECONDS := 1.0
## Sick share that raises the one-shot citizens warning.
const HEALTH_WARNING_SICK_SHARE := 0.10
## Crime is a read-only HUD cache: one bridge read per second feeds the demand
## panel and the safety warning.
const CRIME_REFRESH_SECONDS := 1.0
## Crime rate that raises the one-shot citizens warning.
const CRIME_WARNING_RATE := 0.15
## Police coverage below this share raises the warning while crime is covered.
const CRIME_WARNING_COVERAGE := 0.5
## Condition warnings: one read-only placement refresh per second. The bridge
## reports `condition_warning` for completed buildings below 50% condition.
const CONDITION_REFRESH_SECONDS := 1.0
# A construction tick runs at 4 Hz and ends with a full HUD rebuild (blueprint,
# selected placement/owner, advisor, city, economy, industry, utilities,
# services, construction, traffic, progression, and research bridge queries).
# Rebuilding that whole panel four times a second, on top of the input-driven
# refreshes, dominated the tick cost, so the tick-driven refresh is throttled
# through a dirty flag; direct input handlers still call `_update_hud()` now.
const HUD_REFRESH_SECONDS := 0.5
const CONSTRUCTION_STEP_SECONDS := 0.25
# Maximum construction steps consumed by one frame. A stalled frame's backlog
# is clamped to `CONSTRUCTION_STEP_SECONDS * CONSTRUCTION_MAX_STEPS` (2 s)
# explicitly; the clamp is the only dropped-time path.
const CONSTRUCTION_MAX_STEPS := 8
# The dashboard's District section queries one circular district around the
# selected building (F6 selection focus) or the Mayor camera target; this
# matches the 512 m aggregate district cell scale in
# docs/07 and stays well inside the bridge's 0..=1,000,000 m radius guard.
const DISTRICT_RADIUS_M := 256.0
# F7 district heatmap overlay: one read-only query per refresh around the same
# focus as the materialization layer. 512 m / 32 m rounds up to a 32 x 32 grid,
# which is exactly the 1,024-cell cap the renderer accepts. Cells whose active
# metric is zero are omitted (zero cells stay hidden), and each visible cell is
# a flat pooled box lifted 0.15 m above the sampled terrain height.
const HEATMAP_REFRESH_SECONDS := 0.5
const HEATMAP_RADIUS_M := 512.0
const HEATMAP_CELL_M := 32.0
const HEATMAP_MAX_CELLS := 1024
const HEATMAP_LIFT_M := 0.15
# F service/utility coverage overlay refresh cadence. The layer is a pure
# projection of the placement/utility/service stores, so it only needs to follow
# a completion or a new site, not the frame rate.
const SERVICE_COVERAGE_REFRESH_SECONDS := 0.5
# Fire risk/incident refresh cadence (docs/100 B-47). One read-only
# `fire_state()` query per second; the store only changes on an economy tick
# (daily roll, response, burnout), so the HUD cannot miss an incident between
# construction ticks. The banner is deduped by placement id, so a repeated
# refresh is silent.
const FIRE_REFRESH_SECONDS := 1.0
## Night window overlay occupancy/placement re-read cadence. Presentation only:
## the per-frame fade still runs `night_lights.update` every frame.
const NIGHT_LIGHTS_REFRESH_SECONDS := 1.0
## Construction phase overlay camera-cull refresh cadence. The overlay bounds
## its draw to a 240 m camera radius and 256 nearest sites (docs/101), so one
## read per second keeps a panning/zooming camera in sync without a per-frame
## store scan; construction ticks still refresh phases at their own cadence.
const CONSTRUCTION_VISUALS_REFRESH_SECONDS := 1.0
## Condition wear overlay camera-cull/budget refresh cadence. Reads live
## condition from `world_placements`; one read per second keeps aging,
## repair, load, and camera pans in sync without a per-frame store scan.
const CONDITION_VISUALS_REFRESH_SECONDS := 1.0
const FIRE_TOAST_SECONDS := 6.0
# Colorblind-safe, perceptually ordered ramp for the F7 overlay. The six stops
# run dark purple -> blue -> teal -> green -> yellow, and sRGB luminance
# (0.2126 R + 0.7152 G + 0.0722 B) rises monotonically from the first stop to
# the last, so low/high magnitude survives red-green deficiency, blue-yellow
# deficiency, and monochrome viewing instead of relying on a red/green hue
# pair. Alpha rises 0.62 -> 0.74 but stays below 0.75 so terrain and
# buildings remain readable under the overlay. The legend names Low -> High
# and the active metric, so the scale is also explicit in text.
const HEATMAP_RAMP_STOPS: Array[Color] = [
	Color(0.267, 0.004, 0.329, 0.62),
	Color(0.255, 0.267, 0.529, 0.644),
	Color(0.165, 0.471, 0.557, 0.668),
	Color(0.133, 0.659, 0.518, 0.692),
	Color(0.478, 0.820, 0.318, 0.716),
	Color(0.992, 0.906, 0.145, 0.74),
]
# F7 opens on population; Shift+F7 cycles these in order while the overlay is
# visible. Jobs and population normalise against their own integer peak;
# happiness uses the bridge's 0..1 fraction and normalises against the happiest
# positive cell, then displays its peak as a percentage. Congestion uses the
# derived road-graph load/capacity ratio for every loaded edge in range, so its
# cells come from `traffic_congestion` rather than `district_heatmap`.
const HEATMAP_METRICS := ["population", "jobs", "happiness", "congestion"]
const HEATMAP_METRIC_KEYS := {
	"population": "base.ui.heatmap.metric.population",
	"jobs": "base.ui.heatmap.metric.jobs",
	"happiness": "base.ui.heatmap.metric.happiness",
	"congestion": "base.ui.heatmap.metric.congestion",
}
# The bridge clamps this to `core_city::MAX_CONGESTION_FLOWS`. Congestion v0
# routes one Dijkstra per flow, so the overlay asks for a bounded deterministic
# sample (household id order) rather than stalling a late-game city at the 2 Hz
# refresh. The peak still comes from real routed edges, never a scaled guess.
const HEATMAP_MAX_CONGESTION_FLOWS := 256
# D-033 role presets in the order the Shift+M control cycles them. The owner
# role is intentionally absent: ownership only changes through claim, transfer,
# or release, and core rejects an owner demotion.
const SETTLEMENT_ROLE_CYCLE := ["member", "builder", "manager"]
# The dashboard settlement detail renders at most this many member rows, then
# one localized overflow count. The full roster stays in the settlement editor.
const SETTLEMENT_MEMBER_DISPLAY_CAP := 8
# Permission bit -> localized token. Mirrors `SettlementPermission` in
# `core_city::settlement`; only granted bits are rendered, in this stable order.
const SETTLEMENT_PERMISSION_TOKENS := [
	[1, "base.ui.dashboard.settlement_members.permission.build"],
	[2, "base.ui.dashboard.settlement_members.permission.manage"],
	[4, "base.ui.dashboard.settlement_members.permission.tax"],
	[8, "base.ui.dashboard.settlement_members.permission.members"],
]
# Materialization is a derived, read-only selection around the Mayor focus or
# selected building. Rebuild on toggle/selection change and at the same 0.5 s
# cadence as the dashboard so a panning camera follows without per-frame nodes.
# The core keeps the previous selection and applies 80 m in / 120 m out
# hysteresis, so the overlay is a stateful scheduler rather than a fresh query.
const MATERIALIZATION_REFRESH_SECONDS := 0.5
const MATERIALIZATION_INNER_RADIUS_M := 250.0
const MATERIALIZATION_OUTER_RADIUS_M := 350.0
const MATERIALIZATION_DETAILED_RADIUS_M := 120.0
# Added and updated markers fade in over this window; removed markers fade out
# over it before their node is freed. It is shorter than the refresh cadence so
# a slow camera leaves only a brief cross-fade between two selections.
const MATERIALIZATION_FADE_SECONDS := 0.25
# Safety deadline for a removed node: even if its alpha never reaches zero, it
# is freed after this many seconds.
const MATERIALIZATION_FADE_MAX_SECONDS := 1.0
# The bridge returns at most this many diff entries per step. The overlay
# applies at most this many node changes per refresh, including any fallback
# reconciliation left over from a truncated diff.
const MATERIALIZATION_CHANGE_BUDGET := 64
const MOVEMENT_REFRESH_SECONDS := 0.1
# Crowd LOD for the F4 movement markers. Routed citizens inside this radius use
# the full-size near box; farther citizens share a second pooled MultiMesh with
# a smaller box, stride-sampled from the id-sorted far set to a fixed budget.
# The split is visual only and never removes simulation state.
const MOVEMENT_NEAR_RADIUS_M := 120.0
const MOVEMENT_FAR_BUDGET := 500
const MOVEMENT_NEAR_HEIGHT := 1.7
const MOVEMENT_FAR_HEIGHT := 0.9
const MOVEMENT_NEAR_SIZE := Vector3(0.32, 1.7, 0.32)
const MOVEMENT_FAR_SIZE := Vector3(0.12, 0.9, 0.12)
# Follow pulls the Mayor target toward the selected home with an exponential
# ease. The epsilon is the arrival radius and also the pan detector: a larger
# target move between follow steps means the player panned and takes over.
const FOLLOW_SHARPNESS := 6.0
const FOLLOW_ARRIVE_EPS_M := 0.05
# Named-citizen lifecycle clock: one game day per 60 real seconds. Whole days
# accumulate in `_process` and are applied through `named_lifecycle_tick` only
# while a household population store is open. Headless runs (including the
# scene smoke) keep the clock paused so save/load checksums and benchmark
# baselines stay fixed; a script may drive `_tick_named_lifecycle(days)`.
const LIFECYCLE_SECONDS_PER_DAY := 60.0
# `named_lifecycle_tick` accepts at most 36,500 days (100 years) per call.
const LIFECYCLE_MAX_DAYS_PER_TICK := 36500
const TAX_POLICIES := [
	{"name": "low", "resident": 4.0, "business": 2.0},
	{"name": "standard", "resident": 8.0, "business": 4.0},
	{"name": "high", "resident": 20.0, "business": 8.0},
]
# Compact dashboard policy editing (docs/57 §5.3). The dashboard edits only the
# smallest-id policy containing the district centre, through the existing
# bridge CRUD, and always re-sends the full record read from
# `district_policies_state`. Defaults mirror the standalone policy editor so a
# default create is deterministic and comparable across both consumers.
const POLICY_DEFAULT_RADIUS_M := 64.0
const POLICY_DEFAULT_TAX := 1.0
const POLICY_DEFAULT_FUNDING := 1.0
const POLICY_TAX_STEP := 0.25
const POLICY_FUNDING_STEP := 0.25
const POLICY_MIN_TAX := 0.25
const POLICY_MAX_TAX := 4.0
const POLICY_MAX_FUNDING := 2.0
const POLICY_STEP_SNAP := 0.01
## Per-zone rate and service funding percentage editor bounds (mirrors
## `core_city::policy`). The same projection reference base as the standalone
## editor keeps the monthly-income figures comparable between both scenes.
const POLICY_MIN_ZONE_RATE := 50
const POLICY_MAX_ZONE_RATE := 150
const POLICY_MIN_FUNDING_PERCENT := 50
const POLICY_MAX_FUNDING_PERCENT := 150
const POLICY_PERCENT_STEP := 5
const POLICY_PROJECTION_RESIDENTS := 1000
const POLICY_PROJECTION_JOBS := 500
const DASHBOARD_POLICY_ROW_PAD_ACTIONS := [
	"ui_up", "ui_down", "ui_left", "ui_right", "ui_accept", "ui_cancel",
]

## Effective key for a rebindable non-movement action. The mayor hotkey match
## and the headless smoke share this lookup, so a Settings rebind applies here
## without a second binding table.
static func bound_key(action: String) -> int:
	return InputBindings.key_for_action(action)


var core
var i18n
## Bounded in-memory toast history (docs/102). Presentation-only: it never
## enters the save file and `reset_notification_history()` clears it when a
## city loads or a new one starts.
var toast_center = ToastCenter.new()
## Screen-reader queue for the same toasts (docs/102). The live region is a
## zero-alpha Label: present in the accessibility tree, absent from the frame.
var toast_a11y = ToastA11y.new()
## Completion announcements for construction sites (docs/100 Route B,
## docs/101). Presentation only: nothing here enters the save. The bridge
## construction tick reports each completed site exactly once, so this model
## only remembers what it already announced; a load seeds every site that is
## already complete, so a reload or a HUD refresh cannot replay a line. A burst
## inside the window becomes one "N buildings completed" line instead of one
## line per site; when it spans named districts, up to two top district groups
## and the outside count are itemized with a bounded "and N more" tail.
const CONSTRUCTION_ANNOUNCE_COALESCE_SECONDS := 0.75
const CONSTRUCTION_GROUP_NAMED_LIMIT := 2
var _construction_announced: Dictionary = {}
var _construction_pending: Array = []
var _construction_pending_since := -1.0
var _construction_announce_calls := 0
var _construction_announce_batches := 0
var streamer
var camera: Camera3D
var mayor_camera
var architect_camera
## One sun/moon directional light and the cheap colour environment. The cycle
## is visual-only: it reads `_game_seconds`, never writes the clock or the save.
var day_night
var day_night_light: DirectionalLight3D
var day_night_environment: Environment
## Visual-only rain/snow particles. Deterministic from the simulated day and
## `SEED`, and toggled by `[gameplay] weather_visuals`; never simulation state.
var weather
## Presentation-only warm window overlay on completed buildings. Reads the
## world/population stores; never writes simulation state, saves, or checksums.
var night_lights
var night_lights_refresh_accum := 0.0
## Compact read-only "next 3 days" line in the HUD panel. Reads the same
## deterministic forecast as `weather`; adds no randomness and no save field.
var weather_forecast
## Current weather simulation effect appended to the forecast line, e.g.
## `Rain: build 75%`. Rebuilt with the HUD from `construction_summary`.
var weather_effect_text := ""
## Throttle for the bridge weather clock: the last whole simulated second and
## the last applied simulation toggle, so a live setting change is picked up on
## the very next simulated tick instead of waiting for the next second.
var weather_sim_last_second := -1.0
var weather_sim_last_affects := true
var mode := "mayor"
var placed_root: Node3D
var road_root: Node3D
var road_nodes: Dictionary = {}
var road_material: StandardMaterial3D
var road_mode := false
var road_start := Vector2i(-999999, -999999)
# Drag-run state. `road_drag_active` is the anchor; the preview is derived on
# every cursor move and disappears on commit or cancel.
var road_drag_active := false
var road_drag_hover := Vector2i(-999999, -999999)
var road_preview_multimesh: MultiMesh
var road_preview_bad_multimesh: MultiMesh
var road_preview_material: StandardMaterial3D
var road_preview_bad_material: StandardMaterial3D
var road_preview_mesh: BoxMesh
var road_preview_ground: Dictionary = {}
var road_preview_base_ground := 0.0
var road_preview_length := 0
var road_preview_cost := 0.0
var road_preview_valid := false
var road_preview_error := ""
var road_preview_cells_valid: PackedByteArray = PackedByteArray()
var road_preview_pulse_time := 0.0
## Pending direction for the next committed run (`ROAD_DIRECTION_*`). Q cycles
## it while the road tool is active; the run's start cell is the upstream end.
var road_direction := ROAD_DIRECTION_TWO_WAY
## Pending surface tier for the next committed run (`ROAD_TIERS`). Alt+R
## cycles it while drawing; an aimed/selected committed road edits in place.
var road_tier := "dirt"
## Shared tier materials plus the avenue centre-line material.
var road_tier_materials: Dictionary = {}
var road_avenue_line_material: StandardMaterial3D
## Right-click-selected committed road id, or -1.
var road_selected_id := -1
## Last `road_set_tier` payload, for smoke assertions and UI refresh.
var road_tier_last_result: Dictionary = {}
## Committed one-way markers: one fixed MultiMesh pool plus its node.
var road_arrow_multimesh: MultiMesh
var road_arrow_instance: MultiMeshInstance3D
var road_arrow_material: StandardMaterial3D
var road_arrow_mesh: CylinderMesh
# The last committed run, for Ctrl+Z. Bridge-local ids only; the authoritative
# road store remains the single source of truth.
var road_last_run_ids: Array[int] = []
var road_last_run_cost := 0.0
var road_last_add_cost := 0.0
# Painted zoning tool (docs/02, D-050). Cells are 4 m; a drag paints every
# cell along the straight line from the press anchor, like road drag. `erase`
# is a fifth kind selected with `0`, so paint and erase share one path.
const ZONE_CELL_M := 4.0
const ZONE_KINDS: Array[String] = [
	"residential", "commercial", "industrial", "park",
]
var zone_mode := false
var zone_kind := "residential"
var zone_drag_active := false
var zone_drag_start := Vector2i(-999999, -999999)
var zone_drag_hover := Vector2i(-999999, -999999)
var zone_drag_cells: Array[Vector2i] = []
var zone_cursor := Vector2i(-999999, -999999)
var zone_overlay
var zone_overlay_visible := true
var zone_last_painted := 0
var zone_heat_refresh_accum := 0.0
var zone_heat_refresh_count := 0
# Freehand brush state (docs/100 B-21). One stroke is one undo step.
var zone_brush = null
# F read-only service/utility coverage overlay. Off by default; a toggle
# projects the live stores onto two ground layers and never writes them.
var service_coverage_overlay
var service_coverage_visible := false
var service_coverage_refresh_accum := 0.0
var tourism_markers
# Fire risk/incident presentation (docs/100 B-47). `fire_state_cache` is the
# last 1 Hz read-only projection; `_fire_announced` dedupes the incident banner
# by placement id so each new fire is announced once and a reload is silent.
var fire_state_cache: Dictionary = {}
var fire_refresh_accum := 0.0
var _fire_announced: Dictionary = {}
var fire_last_toast_id := -1
var fire_active_count := 0
var fire_stalled_count := 0
var fire_covered_homes := 0
var fire_risk := 0.0
var traffic_root: Node3D
var traffic_cars: Dictionary = {}
var traffic_materials: Array[StandardMaterial3D] = []
var traffic_stats: Dictionary = {}
var lot_root: Node3D
var lot_nodes: Dictionary = {}
var lot_materials: Dictionary = {}
var lot_mode := false
var lot_start := Vector2i(-999999, -999999)
var settlement_root: Node3D
var settlement_nodes: Dictionary = {}
var settlement_material: StandardMaterial3D
var materialization_root: Node3D
var materialization_active_mesh: BoxMesh
var materialization_detailed_mesh: BoxMesh
var materialization_active_material: StandardMaterial3D
var materialization_detailed_material: StandardMaterial3D
var materialization_visible := false
var materialization_refresh_accum := 0.0
var materialization_selected_key := -1
var materialization_counts := Vector2i.ZERO
# Live markers keyed by citizen id. Retained citizens keep their node across
# refreshes; only the bounded diff touches nodes.
var materialization_nodes: Dictionary = {}
# Removed markers finish their fade outside the id map, then are freed.
var materialization_fading: Array[MeshInstance3D] = []
var movement_root: Node3D
var movement_mesh: BoxMesh
var movement_material: StandardMaterial3D
var movement_far_mesh: BoxMesh
var movement_far_material: StandardMaterial3D
# One pooled MultiMesh holds every routed citizen marker; the transform buffer
# is rewritten in place each refresh instead of creating a node per citizen.
# A container keeps the near/far pools as one child of `CitizenMovement`, so
# the route mesh plus this container stay the only two direct children.
var movement_pool_root: Node3D
var movement_multimesh_instance: MultiMeshInstance3D
var movement_multimesh: MultiMesh
var movement_far_multimesh_instance: MultiMeshInstance3D
var movement_far_multimesh: MultiMesh
# Cached terrain height keyed by citizen id. Entries are dropped when the
# citizen leaves the drawn near/far set so the cache stays bounded by
# (near count + far budget).
var movement_ground: Dictionary = {}
# Citizen ids in MultiMesh instance order for the most recent refresh. Near is
# every routed citizen inside MOVEMENT_NEAR_RADIUS_M; far is the deterministic
# stride sample of the id-sorted set beyond it, capped at MOVEMENT_FAR_BUDGET.
var movement_ids: Array[int] = []
var movement_far_ids: Array[int] = []
var movement_far_checksum := 0
var movement_lod_counts := Vector2i.ZERO
# One merged line mesh for every routed household, rebuilt only when the
# bridge movement checksum changes.
var movement_route_lines: MeshInstance3D
var movement_route_material: StandardMaterial3D
var movement_route_key := ""
var movement_accum := 0.0
var movement_time := 0.0
var last_movement_state: Dictionary = {}
# F7 district heatmap overlay. One MultiMesh holds up to HEATMAP_MAX_CELLS flat
# boxes; instance_count only grows, while visible_instance_count tracks the
# current nonzero-metric cell count. The ground cache is keyed by rounded
# cell centre and invalidated by the terrain-delta checksum. The rebuild key
# includes the active metric so Shift+F7 forces an immediate redraw.
var heatmap_root: Node3D
var heatmap_mesh: BoxMesh
var heatmap_material: StandardMaterial3D
var heatmap_multimesh_instance: MultiMeshInstance3D
var heatmap_multimesh: MultiMesh
var heatmap_visible := false
var heatmap_metric := "population"
var heatmap_refresh_accum := 0.0
# Live shoulder state, keyed by button. `chord` becomes true when the shoulder
# was held for a camera-preset D-pad press, so releasing it does not also fire
# the heatmap action.
var _heatmap_shoulder_held: Dictionary = {}
var _heatmap_shoulder_chord: Dictionary = {}
var heatmap_ground: Dictionary = {}
var heatmap_terrain_key := ""
var heatmap_rebuild_key := ""
var heatmap_last_state: Dictionary = {}
var heatmap_cells := 0
# Colours written to the pooled instances; headless MultiMesh reads back black,
# so smoke checks this CPU-side mirror instead.
var heatmap_colors: Array[Color] = []
var heatmap_peak := 0.0
var heatmap_error := ""
var demand_hints_refresh_accum := 0.0
var industry_root: Node3D
var industry_nodes: Dictionary = {}
# Per-frame animation state for the industry spinners, rebuilt with the nodes
# (F-070). Reading `base_y`/`spinner` back through `get_meta` and `get_child(0)`
# every frame was per-node Dictionary churn for values that never change; the
# cached list is the same data with direct references.
var industry_animated: Array[Dictionary] = []
var industry_kinds: Dictionary = {}
var industry_time := 0.0
var utility_root: Node3D
var utility_nodes: Dictionary = {}
var utility_kinds: Dictionary = {}
var utility_time := 0.0
var service_root: Node3D
var service_nodes: Dictionary = {}
var service_kinds: Dictionary = {}
var service_time := 0.0
var lot_zone := "residential"
var selection_box: MeshInstance3D
var selected_id := -1
## Bulldoze mode (X, HUD button, pad Back). While active the ghost is hidden,
## the target gets a red outline, and the HUD/button name the target and the
## authoritative refund. `bulldoze_armed_key` holds the key of a target whose
## confirmation is pending; no bridge call happens while it is set. Deleting is
## deliberate: there is no bulldoze undo.
var bulldoze_mode := false
var bulldoze_target: Dictionary = {}
var bulldoze_armed_key := ""
var bulldoze_last_cell := Vector2i(-999999, -999999)
var bulldoze_outline: MeshInstance3D
var bulldoze_outline_material: StandardMaterial3D
var bulldoze_button: Button
var bulldoze_label: Label
var bulldoze_pulse_time := 0.0
## Rectangle drag. `bulldoze_drag_active` is an in-progress selection;
## `bulldoze_drag_armed` holds the one confirmation prompt; items/refund are
## the current preview, recomputed from the bridge quotes on every hover.
var bulldoze_drag_active := false
var bulldoze_drag_armed := false
var bulldoze_drag_start := Vector2i(-999999, -999999)
var bulldoze_drag_hover := Vector2i(-999999, -999999)
var bulldoze_drag_items: Array[Dictionary] = []
var bulldoze_drag_refund := 0.0
var bulldoze_drag_capped := 0
var bulldoze_drag_outline: MeshInstance3D
# District focus follows the selected building when true (F6); the default is
# the Mayor camera target. Clearing the selection resets this to camera focus.
var district_focus_selection := false
# Dashboard settlement selector. A non-negative id is an explicit override:
# the 256 m District query, the Policies containment point, and the F7 heatmap
# use that settlement's centre ahead of F6 building focus and the camera.
# PageUp/PageDown cycle the id-sorted list through a leading "none" entry, so
# the override is always clearable. The id is runtime UI state: it is not saved,
# survives dashboard rebuilds, and is revalidated after a world load (a removed
# or foreign id falls back to no settlement and the camera/selection focus).
var selected_settlement_id := -1
## Two-press Shift+X release arm. The value is the settlement id waiting for
## confirmation; -1 means nothing is armed. A different key, a selection
## change, and closing the dashboard all clear it.
var settlement_release_armed_id := -1
## Two-press Shift+Delete remove arm. The value is the settlement id waiting
## for confirmation; -1 means nothing is armed. A different key, a selection
## change, and closing the dashboard all clear it.
var settlement_remove_armed_id := -1
## Shift+R rename overlay. The target id ties the open overlay to the record
## it was opened for; -1 means closed. A selection change, dashboard close,
## and Esc all cancel without a bridge call.
var settlement_rename_visible := false
var settlement_rename_target_id := -1
## Cached local bridge player id for the dashboard's developer "Mayor";
## -1 means not registered yet. Registration happens on first claim.
var mayor_player_id := -1

## Local bridge player id -> name map for the D-033 membership rows and
## action modals. Rebuilt once per membership refresh from `players_list()`;
## unknown ids and failed reads keep the numeric `#id` fallback.
var settlement_player_names := {}
var follow_active := false
var follow_target := Vector3.ZERO
var follow_prev_target := Vector3.ZERO

var ghost: Node3D
var ghost_mesh: MeshInstance3D
var ghost_foundation: MeshInstance3D
var ghost_material: StandardMaterial3D
var placed_material: StandardMaterial3D
var foundation_material: StandardMaterial3D
var construction_material: StandardMaterial3D

## D-024 material-tier palette for completed buildings. Index 0 is unused so
## tier 0 keeps the untouched vertex-colour material; 1..6 shift
## timber -> stone -> half-timber -> brick -> concrete -> steel/glass.
const UPGRADE_TIER_TINTS := [
	Color(1.0, 1.0, 1.0),
	Color(0.96, 0.78, 0.55),
	Color(0.76, 0.78, 0.82),
	Color(0.90, 0.68, 0.48),
	Color(0.80, 0.45, 0.36),
	Color(0.68, 0.70, 0.72),
	Color(0.58, 0.74, 0.90),
]
const UPGRADE_TIER_ACCENTS := [
	Color(1.0, 0.82, 0.25),
	Color(1.0, 0.82, 0.25),
	Color(0.92, 0.94, 0.98),
	Color(1.0, 0.82, 0.25),
	Color(1.0, 0.70, 0.45),
	Color(0.88, 0.90, 0.94),
	Color(0.82, 0.93, 1.0),
]

var hud: Label
var hud_panel: PanelContainer
var campaign_panel: PanelContainer
## Non-modal first-hour guide (docs/94). The world owns its live state and
## supplies it through `_refresh_first_hour_guide`; the card owns presentation,
## collapse, dismissal, and the step-completion signals.
var first_hour_guide
var _first_hour_hut_id := -1
var _first_hour_scanned := false
var _first_hour_toast_calls := 0
var _first_hour_complete_toasted := false
## The treasury block has rendered at least once this session. The budget step
## has no separate monthly panel on this branch; opening F1 counts.
var _first_hour_budget_seen := false
## The services coverage overlay has been opened at least once this session.
var _first_hour_coverage_seen := false
## Read-only selected-building detail card (docs/100, docs/101). The world
## assembles the state from bridge reads; the card never mutates anything.
var building_detail
var building_detail_refresh_accum := 0.0
var _starter_categories: Dictionary = {}
var _starter_categories_loaded := false
var status_label: Label
var modal_label: Label
var dashboard_panel: PanelContainer
var dashboard_text: RichTextLabel
var dashboard_visible := false
var dashboard_title: Label
var demand_panel: VBoxContainer
## Read-only spatial demand hints (KEY_F). The overlay only draws markers for
## the gaps `city_summary()` already reports; it never mutates the world.
var demand_hints
## Read-only corner minimap (M). It samples `roads()` and `world_placements()`
## on its own 0.5 s clock and never mutates the world or the save.
var minimap
## Read-only utility line overlay (Shift+U). Connects operational water/power
## sites to the placements they cover; view only, never a bridge write.
var utility_lines
var utility_lines_refresh_accum := 0.0
## Bus line tool and overlay (Shift+L, docs/100 B-54). The overlay draws
## committed geometry from `transit_lines()` plus the pending stop cells; the
## tool mutates the transit store only through `transit_add_line` /
## `transit_remove_line`.
var bus_overlay
var bus_mode := false
var bus_drag_active := false
var bus_drag_last_cell := Vector2i(-999999, -999999)
var bus_pending_stops: Array[Vector2i] = []
var bus_remove_armed_id := -1
var bus_remove_armed_stop := -1
var bus_chip: PanelContainer
var bus_chip_label: Label
var bus_button: Button
var bus_lines_cache: Dictionary = {}
var bus_state_cache: Dictionary = {}
var bus_lines_dirty := true
var bus_refresh_accum := 0.0
var _bus_hover_valid := false
var _bus_hover_cell := Vector2i(-999999, -999999)
var _bus_last_commit: Dictionary = {}
var zone_mix_panel: VBoxContainer
var district_budget_panel: VBoxContainer
## Read-only bus stop/riders overlay (Ctrl+M). Draws one stop post per snapped
## stop cell and one rider capsule per line; view only, never a bridge write.
## Its chip and focusable button use distinct names from the bus line tool.
var bus_markers
var bus_markers_refresh_accum := 0.0
var bus_markers_chip: PanelContainer
var bus_markers_chip_label: Label
var bus_markers_button: Button
var budget_panel: VBoxContainer
var zone_growth_panel: VBoxContainer
var maintenance_panel: VBoxContainer
## Actionable F1 advisor rows (docs/57, docs/101). The panel resolves pure
## targets from the current `city_advisor` report; the world executes the
## selected target as camera/panel/overlay view state only.
var advisor_panel: VBoxContainer
var _last_advisor_action: Dictionary = {}
var _advisor_action_detail: Dictionary = {}
var _advisor_return_row := -1
## Batch Repair all handler call counter for the headless contract. Process
## state only; it proves one click reaches the bridge once.
var _repair_all_calls := 0
var last_repair_all_result: Dictionary = {}
## Zone growth commit handler call counter for the headless contract. Process
## state only; it proves one confirmation reaches the placement bridge once.
var _zone_grow_calls := 0
var last_zone_growth_result: Dictionary = {}
var dashboard_hint: Label
var dashboard_policy_hint: Label
## Focusable F1 dashboard row that launches the in-game district policy rate
## and service funding editor, plus that modal panel.
var dashboard_policy_box: VBoxContainer
var dashboard_policy_button: Button
var dashboard_policy_detail: Label
var district_policy_panel
# Off-screen, zero-alpha Label proxies that expose the settlement dashboard
# blocks and the modal status line to screen readers. They never render, take
# pointer input, or join the focus order.
var dashboard_settlement_a11y_list: Label
var dashboard_settlement_a11y_detail: Label
var dashboard_settlement_a11y_status: Label
## Embedded production settlement screen (F10). One shared world core; the
## host owns show/hide and the screen never frees the injected core.
var settlement_screen_layer: CanvasLayer
var settlement_screen
var settlement_screen_visible := false
var settlement_rename_panel: PanelContainer
var settlement_rename_title: Label
var settlement_rename_input: LineEdit
var settlement_rename_hint: Label
var ui_layer: CanvasLayer
## In-game Esc overlay (docs/94). It owns the paused state and the four
## actions; the world supplies the save hook and remains the persistence owner.
var pause_menu
## In-game content-pack hot reload (docs/06 §6.4). `--resource-packs <dir>`
## configures the stack; `--hot-reload` polls file changes once a second.
var _content_reload = null
var _content_watch := false
var _content_watch_accum := 0.0
var _content_pack_roots: Array = []
## Monotonic world-loop counter sampled by the reload clock hook. A reload must
## never change it (no simulated tick, no save).
var _sim_ticks := 0
## Read-only `?` / F12 controls reference (docs/94 §23). It never pauses the
## tree; while open, this scene ignores world input and freezes the cameras.
var controls_help
## Opt-in developer performance HUD (F3). Off by default and remembered per
## profile; the overlay owns its own values and throttle.
var perf_hud
## Visible D-021 time controls. The world owns simulation time; the cluster is
## presentation plus requests. `time_paused` is the design freeze (simulation
## stops, editing continues), not `get_tree().paused`.
var time_controls
var time_paused := false
var time_rate := 1
var time_pause_reason := ""
var time_controls_accum := 0.0
## Focus-loss auto-pause is a single-player contract. Headless smokes and the
## paused overlay's own tree pause stay out of it.
var focus_auto_pause_enabled := false
## P / L3 view-only mode (docs/102). It hides the HUD and freezes the sim; the
## shell keeps the camera live and refuses editing through `_editing_blocked`.
var photo_mode
var photo_gallery
## Ctrl+T read-only overlay data table (docs/100 B-52, docs/102).
var data_table
## Ctrl+E read-only events calendar; scheduling charges the treasury and
## cancelling refunds it. The calendar advances one game day per 60 simulated
## seconds, announces happiness deltas, and toasts event starts/finishes.
var events_panel
var events_countdown_a11y: Label
var event_markers
var events_state_cache: Dictionary = {}
var events_refresh_accum := 0.0
var events_clock_accum := 0.0
var _events_completed_history: Array = []
var _events_started_announced: Dictionary = {}
var _events_active_ids: Dictionary = {}
## Ctrl+A achievements panel (docs/100 B-58). Ctrl+A is free in the world:
## camera presets use Ctrl+1..4 and the build keys have no Ctrl chords.
var achievements_panel
var achievements_last_state: Dictionary = {}
var achievements_refresh_accum := 0.0
var achievements_toast_count := 0
var _achievements_seen := {}
var _achievements_seeded := false
var _achievements_panel_signature := ""
## Ctrl+V read-only land value and rent panel. The world ticks the bridge at
## 1 Hz while the panel is open and joins placements to settlements once per
## open; the panel itself writes nothing.
var land_value_panel
var land_value_state_cache: Dictionary = {}
var land_value_refresh_accum := 0.0
var _land_value_group_map: Dictionary = {}
var _land_value_settlements: Array = []
var _land_value_band_last: Dictionary = {}
var _land_value_band_announced: Dictionary = {}
## Deterministic per-name refresh counters for the headless UI perf guard.
## Counting calls only (never wall-clock timing) keeps the hot-path contract
## testable without changing any cadence or simulation behavior.
var _refresh_counts: Dictionary = {}
## Mayor build catalog palette (Ctrl+B / Catalog HUD button, docs/100 B-77).
## Lists every starter blueprint item from `core.starter_library(SEED)`, marks
## the current selection, and delegates an available-row choice to the existing
## starter selection path. Session state only: no save or store checksum write.
var build_catalog
var catalog_button: Button
## Interactive research tree modal (Ctrl+R / Research HUD button / pad MISC3).
## Presentation lives in `research_panel.gd`; the world reads `research_state`
## and calls `research_unlock(seed, id)` only after an explicit confirmation.
var research_panel
var research_button: Button
var _research_focus_return: Control = null
var research_refresh_accum := 0.0

## Pad-only build loop. `_build_pad` is a visible, focusable HUD strip that
## guarantees a focus owner while the 3D world has no modal; the library picker
## is a second focus surface built from the same content-addressed packages the
## editor uses.
var _build_pad: Button
var _library_root := ""
var _library_picker_root: Control
var _library_picker_list: VBoxContainer
var _library_picker_status: Label
var _library_picker_close: Button
var _library_picker_open := false
var _library_selection := 0
var _library_rows: Array[Button] = []
var _gamepad_active := false
var _last_gamepad_action := ""
var _stick_held := false
## Keys the reference may document. A token rendered by the overlay that is
## missing here fails `--controls-help-smoke`, so the list cannot advertise a
## binding the world does not have. Kept beside `_unhandled_input`, which is the
## authority for these actions.
const CONTROLS_HELP_KEYS := [
	"WASD · Shift",
	"Q / E",
	"Mouse wheel",
	"Mouse",
	"Right click",
	"Enter",
	"Esc",
	"G",
	"H",
	"R",
	"X",
	"Shift+B",
	"Ctrl+B",
	"Shift+M",
	"Shift+U",
	"Shift+G",
	"Shift+T",
	"Shift+L",
	"Ctrl+M",
	"Ctrl+H",
	"I / U / K",
	"F",
	"Shift+F",
	"O / Shift+O",
	"1 / 2 / 3",
	"F1",
	"F2",
	"Shift+F3 / F6 / F8",
	"F7 / Shift+F7",
	"F3 / Ctrl+F3",
	"Ctrl+E",
	"Ctrl+R",
	"Ctrl+T",
	"P",
	"Space / 1 / 2 / 4",
	"N",
	"F5 / F9",
	"F10",
	"? / F12",
	"F11 / Back",
	"Ctrl+1..4 / Shift+1..4",
	"M",
]
var _pause_smoke_save_calls := 0
var _pause_smoke_save_slot_target := 0
var _pause_smoke_quit_calls := 0
var _pause_smoke_new_city_calls := 0
var dashboard_refresh_accum := 0.0
## Events calendar projection refresh cadence (read-only; ticks advance the
## store's own day on the simulated clock).
const EVENTS_REFRESH_SECONDS := 1.0
## Land value panel refresh cadence while the modal is open (a bridge tick).
const LAND_VALUE_REFRESH_SECONDS := 1.0
const RESEARCH_REFRESH_SECONDS := 1.0
## Waste state and its HUD warning refresh at 1 Hz even while the F1 dashboard
## is closed, so a full landfill or low hygiene reaches the HUD and the polite
## announcement without a full dashboard rebuild.
const WASTE_REFRESH_SECONDS := 1.0
const ACHIEVEMENTS_REFRESH_SECONDS := 1.0
const TOURISM_REFRESH_SECONDS := 1.0
var waste_last_state: Dictionary = {}
var waste_refresh_accum := 0.0
var _waste_warning_last := ""
var tourism_last_state: Dictionary = {}
var tourism_refresh_accum := 0.0
var health_refresh_accum := 0.0
var health_state_cache: Dictionary = {}
var _health_warned := false
## Condition warning state: seeded on the first refresh/load so an old damaged
## save does not replay warnings; one toast per newly lowered building.
var condition_refresh_accum := 0.0
var _condition_warning_announced: Dictionary = {}
var _condition_warning_seeded := false
var crime_refresh_accum := 0.0
var crime_last_state: Dictionary = {}
var _crime_warned := false
## Upper bound on a proxy description; the visible dashboard keeps the full
## text and the semantic copy only announces the start of the block.
const A11Y_DESCRIPTION_LIMIT := 240
## `Control.accessibility_live` values (Godot 4.7 exposes the property but not
## named enum constants). List/detail changes are polite; modal errors assertive.
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2
var citizen_panel: PanelContainer
var citizen_text: RichTextLabel
var citizen_visible := false
var citizen_refresh_accum := 0.0
## F2 row selection and the read-only detail card for that row. The card is
## built from named-citizen, movement, and household reads only.
var citizen_selected_index := 0
var citizen_detail
var citizen_detail_citizen: Dictionary = {}
var citizen_detail_refresh_accum := 0.0
## Last home/workplace camera focus request result (presentation only, smoke).
var _last_citizen_focus: Dictionary = {}
# Lifecycle clock state. The last result is kept so the status block can show
# the most recent tick without re-running it; the totals are presentation only.
var lifecycle_clock_enabled := true
var lifecycle_accum_days := 0.0
var lifecycle_days_total := 0
## Monotonic simulated seconds, advanced only by `_advance_construction`.
var _game_seconds := 0.0
var lifecycle_deaths_total := 0
var lifecycle_last_error := ""
var lifecycle_last_result: Dictionary = {}

# Opt-in construction clock (D-029, Proposed). The bridge store is the source
# of truth; these fields cache the last successful read. `campaign_clock_days`
# is presentation only: it accumulates construction-tick seconds divided by
# the campaign rate and resets when campaign mode is entered.
const CAMPAIGN_SECONDS_PER_DAY := 60.0
var construction_clock_mode := "developer_seconds"
var construction_clock_seconds_per_day := 0.0
var construction_clock_checksum := ""
var campaign_clock_days := 0.0
var construction_clock_last_error := ""

var blueprint_path := ""
var save_path := ""
var world_root := ""
var slot_dir := ""
var selected_slot := 1
## Four views for the active save slot, refreshed from `world_settings.cfg` on
## load and whenever the slot changes. Each entry is `{}` when unset.
var camera_presets: Array = []
var explicit_save := false
var _autosave_accum := 0.0
## Seconds between automatic saves; `0.0` means Off for this session.
var _autosave_interval := AUTOSAVE_SECONDS
var _autosave_skips := 0
var _last_save_signature := ""
var _save_status_label: Label
var _last_save_unix := -1
var _save_failed := false
## True only while `_save_world` owns the current write. A nested call (retry
## key during a save, pause save over autosave, exit save over a manual save)
## returns false instead of starting a second write.
var _save_in_flight := false
## Prepared token and target while a background durable write is running.
var _async_save_token := 0
var _async_save_target := ""
var _async_save_show_modal := false
var _async_save_result: Dictionary = {}
var _save_indicator_remaining := 0.0
## Session gate for the periodic write. Independent of the cadence so a world
## started with Off can be turned back on by a Settings hot-swap; smokes and
## headless runs keep it false.
var _autosave_allowed := false
var _autosave_enabled := false
var starter_index := -1
var starter_ids: Array = []
var blueprint_mesh: ArrayMesh
var blueprint_info: Dictionary = {}
var blueprint_info_cache: Dictionary = {}
var mesh_cache: Dictionary = {}
var placed_nodes: Dictionary = {}
var construction_nodes: Dictionary = {}
var construction_visual_root
var condition_visual_root
var event_markers_root
var construction_tick_accum := 0.0
var construction_visuals_refresh_accum := 0.0
var condition_visuals_refresh_accum := 0.0
var hud_refresh_accum := 0.0
var _campaign_founded_shown := false
# True only for a fresh New City session (or `--campaign-smoke`). Resume,
# sandbox, and the ordinary scene smoke stay on the full starter library and
# never show the founding-site marker.
var campaign_active := false
var _campaign_marker_hidden := false
# Campaign toast presentation. The baseline fields start at -1 and are seeded
# from the first derived state read, so loading a save never replays a toast.
var campaign_toast: Label
## Dedicated live region for toast announcements. Kept out of the focus order,
## pointer input, and the rendered frame; see `_make_a11y_proxy`.
var campaign_toast_a11y: Label
var campaign_toast_remaining := 0.0
## Milestone ids already toasted this session. Seeded quietly on the first
## bridge poll so loading a save never replays old rewards.
var _milestones_announced := {}
var _milestones_refresh_accum := 0.0
var _milestones_seeded := false
## Last world anchor a notification flew the camera to. Serialized data (cell,
## position, radius, and whether Reduced motion made it instant) so the headless
## contract can pin the result without reading private camera state.
var _last_toast_focus: Dictionary = {}
## A site notification frames a little wider than its own footprint; a radius
## of zero (a cell or a saved view target) keeps the current camera distance.
const TOAST_FOCUS_RADIUS_SCALE := 3.0
const TOAST_FOCUS_MIN_DISTANCE := 35.0
var _campaign_prev_completed := -1
## Tutorial skip is a small local preference, not campaign state. The derived
## objectives keep running underneath; the panel and toasts are just hidden.
var _tutorial_skipped := false
var _campaign_prev_population := -1
var _campaign_done_ids: Dictionary = {}
var _campaign_first_resident_toasted := false
var _campaign_complete_toasted := false
# Campaign opening fly-in (docs/94 §18). Presentation only: it drives the
# existing Mayor camera pose from a higher/further orbit to the normal one and
# never touches simulation state. Smokes drive `_tick_campaign_intro` directly.
const CAMPAIGN_INTRO_SECONDS := CampaignBalance.INTRO_SECONDS
const CAMPAIGN_INTRO_DISTANCE_SCALE := CampaignBalance.INTRO_DISTANCE_SCALE
const CAMPAIGN_INTRO_EPS_M := 0.05
## Camera-view feedback is a short confirmation, not an objective toast.
const CAMERA_PRESET_TOAST_SECONDS := 1.5
var campaign_intro_active := false
var _campaign_intro_elapsed := 0.0
var _campaign_intro_from_distance := 0.0
var _campaign_intro_from_pitch := 0.0
var _campaign_intro_from_yaw := 0.0
var _campaign_intro_to_distance := 0.0
var _campaign_intro_to_pitch := 0.0
var _campaign_intro_to_yaw := 0.0
var _campaign_intro_to_target := Vector3.ZERO
# Persistent free-play guidance: derived tutorial completion, cached by
# `_update_hud`. `_free_play_hint_state` de-dupes the per-frame visibility sync.
var _campaign_tutorial_complete := false
var _campaign_guided_step := ""
var _campaign_trade_toasted: Dictionary = {}
var _campaign_trade_toast_calls := 0
var _campaign_house_selected := false
var _campaign_explicit_cycle := false
var _campaign_guided_selecting := false
var _free_play_hint_state := -1
var hud_dirty := false
var first_click_guard := true
## Blueprint stamp (docs/100 B-30). While armed, every successful placement
## keeps the same blueprint selected, so each click/tap is another charged copy
## with its own construction site. `stamp_count` is presentation only: it counts
## successful stamps for this session and never enters the save.
var stamp_mode := false
var stamp_count := 0
var stamp_chip: PanelContainer
var stamp_chip_label: Label
var stamp_button: Button

## Completed-building move tool (docs/100). Shift+M arms it because plain M is
## the minimap toggle; the chip mirrors the build ghost palette.
var building_move
var move_chip: PanelContainer
var move_chip_label: Label
## Costed terrain brush (`Shift+T`, docs/101). The tool owns its plan/undo
## token and the chip names the live cost, cut/fill, or refusal reason.
var terraform_tool
var terraform_chip: PanelContainer
var terraform_chip_label: Label
## Pedestrian path tool (`Shift+P`, free in Mayor with the dashboard closed).
## The chip shows live kind/length/cost plus the walking-network overlay line.
var pedestrian_tool
var pedestrian_overlay
var pedestrian_chip: PanelContainer
var pedestrian_chip_label: Label
var pedestrian_refresh_accum := 0.0
const PEDESTRIAN_REFRESH_SECONDS := 1.0

## Stalled-site hints (docs/100 B-35/B-86). Presentation only: `stalled_sites`
## turns a long stall into one toast per site and drives the passive count chip
## plus its focusable action button. The action cycles the currently stalled
## sites in ascending id order and focuses their existing camera anchor; it
## never writes a store or moves a save checksum.
var stalled_sites = StalledSites.new()
var stalled_chip: PanelContainer
var stalled_chip_label: Label
var stalled_action_button: Button
var stalled_chip_a11y: Label
var _last_stalled_notice: Dictionary = {}
var _last_stalled_action: Dictionary = {}
var _stalled_focus_id := -1
var _stalled_focus_name := ""
const STALLED_A11Y_LIMIT := 120

var rotation_deg := 0
var target_x := FIXTURE_X
var target_z := FIXTURE_Z
var last_cell := Vector2i(-999999, -999999)
var preview_validation: Dictionary = {}
var preview_valid := false
var preview_error := ""

func _ready() -> void:
	InputBindings.ensure_gamepad_bindings()
	CameraPresets.ensure_actions()
	var user_args := OS.get_cmdline_user_args()
	var headless := DisplayServer.get_name() == "headless"
	# D-021 single-player auto-pause: only an interactive session can lose
	# window focus. Smoke harnesses drive `_on_application_focus_lost()` directly.
	focus_auto_pause_enabled = not headless and not user_args.has("--scene-smoke")
	var campaign_smoke := user_args.has("--campaign-smoke")
	var campaign_perf_smoke := user_args.has("--campaign-perf-smoke")
	var tutorial_skip_smoke := user_args.has("--tutorial-skip-smoke")
	# A New City hand-off is one-shot and only lands on an interactive launch.
	# Resume wins: loading a save is never a fresh founding, so the curated kit
	# and marker stay off.
	var new_city := AppState.new_city_requested \
		and not user_args.has("--scene-smoke") \
		and not headless
	campaign_active = campaign_smoke or campaign_perf_smoke or tutorial_skip_smoke \
		or (new_city and not AppState.resume_requested)
	lifecycle_clock_enabled = not user_args.has("--scene-smoke") \
		and not campaign_smoke \
		and not user_args.has("--pause-smoke") \
		and not user_args.has("--campaign-intro-smoke") \
		and not headless
	i18n = WorldI18n.new()
	toast_center.configure(i18n)
	toast_a11y.configure(
		MenuSettings.ensure_toast_announcements_loaded(),
		MenuSettings.ensure_toast_verbosity_loaded()
	)
	MenuSettings.ensure_notification_prefs_loaded()
	_load_tutorial_skip()
	core = TownsmithCore.new()
	_refresh_construction_clock_state()
	_resolve_paths()
	_reload_camera_presets()
	_setup_world()
	# Establish the completion baseline before the first tick, so a world opened
	# on saved state announces only genuinely new completions.
	_reset_construction_announcements()
	_reset_stalled_sites()
	_reset_achievement_announcements()
	if campaign_active:
		_setup_campaign_marker()
	_setup_ui()
	_setup_content_hot_reload(user_args)
	# A New City hand-off is a fresh history, even if the hand-off reuses an
	# instance; a loaded city clears it in `_load_world`.
	if new_city:
		reset_notification_history()
		_reset_construction_announcements()
		_reset_stalled_sites()
		_reset_achievement_announcements()
	_setup_ghost()
	_setup_selection()
	_setup_bulldoze()
	_setup_pedestrian_overlay()
	photo_mode.set_world_items(_photo_world_items())
	_setup_roads()
	_setup_zoning()
	_setup_service_coverage()
	_setup_traffic()
	_setup_lots()
	_setup_settlements()
	_setup_industry()
	_setup_utilities()
	_setup_services()
	_setup_materialization()
	_setup_heatmap()
	_setup_demand_hints()
	_refresh_health_state()
	_refresh_tourism_state()
	_setup_minimap()
	_setup_utility_lines()
	_setup_bus_lines()
	photo_mode.set_world_items(_photo_world_items())
	_refresh_bus_overlay(true)
	_autosave_interval = MenuSettings.autosave_interval()
	_autosave_allowed = not user_args.has("--scene-smoke") \
		and not user_args.has("--resume-smoke") \
		and not campaign_smoke \
		and not user_args.has("--pause-smoke") \
		and not user_args.has("--campaign-intro-smoke") \
		and not user_args.has("--tutorial-skip-smoke") \
		and not headless
	_autosave_enabled = _autosave_allowed and _autosave_interval > 0.0
	# Settings-to-world live cadence. The shared bus is a static object, not an
	# autoload; disconnect in `_exit_tree` so a scene swap cannot leave a stale
	# world listening.
	if not MenuSettings.autosave_bus.changed.is_connected(_on_autosave_setting_changed):
		MenuSettings.autosave_bus.changed.connect(_on_autosave_setting_changed)
	if _ensure_blueprint():
		if not campaign_active or not _select_campaign_starter():
			_refresh_preview(true)
	else:
		_set_modal(i18n.t("base.ui.modal.blueprint_failed", {"path": blueprint_path}), true)
	if user_args.has("--autosave-ui-smoke"):
		_run_autosave_ui_smoke()
	if user_args.has("--autosave-hitch-smoke"):
		_run_autosave_hitch_smoke()
		return
	if user_args.has("--autosave-dirty-smoke"):
		_run_autosave_dirty_smoke()
		return
	if user_args.has("--async-save-smoke"):
		call_deferred("_run_async_save_smoke")
		return
	if user_args.has("--pause-smoke"):
		_run_pause_smoke()
		return
	if user_args.has("--photo-smoke"):
		call_deferred("_run_photo_smoke")
		return
	if user_args.has("--save-as-smoke"):
		SaveAsSmoke.new().run(self)
		return
	if user_args.has("--controls-help-smoke"):
		_run_controls_help_smoke()
		return
	if user_args.has("--slot-smoke"):
		_run_slot_smoke()
		return
	if user_args.has("--resume-smoke"):
		_run_resume_smoke()
		return
	if AppState.resume_requested \
		and not user_args.has("--scene-smoke") \
		and not headless:
		AppState.resume_requested = false
		_load_world(true)
	# One initial read-only fire projection so the first HUD line is real; the
	# 1 Hz refresh in `_process` owns every later update.
	_refresh_fire_state()
	_update_hud()
	if user_args.has("--time-controls-smoke"):
		_run_time_controls_smoke()
		return
	if AppState.new_city_requested \
		and not user_args.has("--scene-smoke") \
		and not headless:
		AppState.new_city_requested = false
		_set_modal(i18n.t("base.ui.campaign.welcome"), false)
	if user_args.has("--first-hour-smoke"):
		FirstHourSmoke.new().run(self)
		return
	if user_args.has("--first-hour-service-smoke"):
		FirstHourServiceSmoke.new().run(self)
	if user_args.has("--tutorial-tools-smoke"):
		var tools_smoke = TutorialToolsSmoke.new()
		tools_smoke.run(self)
		tools_smoke.free()
		return
	if user_args.has("--building-detail-smoke"):
		BuildingDetailSmoke.new().run(self)
		return
	if user_args.has("--upgrade-smoke"):
		UpgradeSmoke.new().run(self)
		return
	if user_args.has("--milestones-smoke"):
		MilestonesSmoke.new().run(self)
	if user_args.has("--citizen-detail-smoke"):
		CitizenDetailSmoke.new().run(self)
		return
	# A fresh New City launch gets the first-hour guide and the one-shot
	# fly-in. Resume never reopens either: loading a save is not a new city.
	if new_city and not AppState.resume_requested:
		_start_first_hour_guide()
		_start_campaign_intro()
	if user_args.has("--tutorial-skip-smoke"):
		_run_tutorial_skip_smoke()
		return
	if user_args.has("--campaign-intro-smoke"):
		_run_campaign_intro_smoke()
		return
	if user_args.has("--campaign-perf-smoke"):
		_run_campaign_perf_smoke()
		return
	if user_args.has("--campaign-toast-smoke"):
		_run_campaign_toast_smoke()
		return
	if user_args.has("--campaign-trade-smoke"):
		_run_campaign_trade_smoke()
		return
	if user_args.has("--campaign-smoke"):
		_run_campaign_smoke()
		return
	if user_args.has("--one-way-roads-smoke"):
		_run_one_way_roads_smoke()
		return
	if user_args.has("--road-drag-smoke"):
		_run_road_drag_smoke()
	if user_args.has("--bulldoze-smoke"):
		_run_bulldoze_smoke()
		return
	if user_args.has("--scene-smoke"):
		_run_scene_smoke()
		return

	# A pad-only session lands here with no focused Control (the 3D world has
	# no buttons), so the build strip owns focus until a modal takes it.
	_ensure_focus_owner()
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _process(delta: float) -> void:
	# The pause overlay sets `get_tree().paused`, which already stops a
	# pausable node's `_process`. The explicit guard keeps the contract true for
	# a direct call (the smoke checks construction and autosave do not advance).
	if get_tree().paused:
		return
	# Photo mode freezes the simulation clock by not advancing any simulated
	# delta. Presentation-only feedback (the hint, the screenshot toast) still
	# ticks, and the camera keeps its own `_process`, so the view stays free.
	if photo_mode != null and photo_mode.is_active():
		photo_mode.tick(delta)
		_tick_campaign_toast(delta)
		_tick_toast_a11y(delta)
		# A durable save in flight is IO, not simulation: let it finish.
		_tick_async_save()
		_tick_save_indicator(delta)
		# Weather is presentation, not simulation: unlike day/night it keeps
		# animating in photo mode so a still can show falling rain. The D-021
		# pause below still freezes it.
		_update_weather(false)
		_tick_construction_visuals(delta)
		_tick_condition_visuals(delta)
		return
	_sim_ticks += 1
	_tick_content_watch(delta)
	# The 3D world has no implicit focus owner. If a modal closed or a pointer
	# click released focus, reclaim it for pad users without touching any other
	# keyboard/mouse path (a rename field and the pause overlay are skipped).
	if not _focus_owner_ok() and not settlement_rename_visible \
		and not settlement_screen_visible:
		_ensure_focus_owner()
	_tick_campaign_toast(delta)
	_tick_toast_a11y(delta)
	_tick_campaign_intro(delta)
	_tick_async_save()
	_tick_save_indicator(delta)
	_tick_milestones(delta)
	_tick_achievements(delta)
	_refresh_free_play_hint()
	if settlement_screen_visible:
		return
	if _autosave_enabled and _autosave_interval > 0.0:
		_autosave_accum += delta
		if _autosave_accum >= _autosave_interval:
			_autosave_accum = 0.0
			if core.world_placement_count() > 0:
				if _autosave_should_write():
					_save_world_async(false)
				else:
					_autosave_skips += 1
	if dashboard_visible:
		dashboard_refresh_accum += delta
		if dashboard_refresh_accum >= DASHBOARD_REFRESH_SECONDS:
			dashboard_refresh_accum = 0.0
			_update_dashboard()
	else:
		dashboard_refresh_accum = 0.0
	waste_refresh_accum += delta
	if waste_refresh_accum >= WASTE_REFRESH_SECONDS:
		waste_refresh_accum = 0.0
		_refresh_waste_state()
	# Tourism refreshes once a second even while the dashboard is closed, so the
	# F1 row, summary, and overlay all read the same projection.
	tourism_refresh_accum += delta
	if tourism_refresh_accum >= TOURISM_REFRESH_SECONDS:
		tourism_refresh_accum = 0.0
		_refresh_tourism_state()
	# Health refreshes once a second even while the dashboard is closed, so the
	# warning sees the same value the next panel refresh will draw.
	health_refresh_accum += delta
	if health_refresh_accum >= HEALTH_REFRESH_SECONDS:
		health_refresh_accum = 0.0
		_refresh_health_state()
	crime_refresh_accum += delta
	if crime_refresh_accum >= CRIME_REFRESH_SECONDS:
		crime_refresh_accum = 0.0
		_refresh_crime_state()
	condition_refresh_accum += delta
	if condition_refresh_accum >= CONDITION_REFRESH_SECONDS:
		condition_refresh_accum = 0.0
		_refresh_condition_warnings()
	events_refresh_accum += delta
	if events_refresh_accum >= EVENTS_REFRESH_SECONDS:
		events_refresh_accum = 0.0
		_refresh_events_state()
	_tick_event_markers(delta)
	_tick_construction_visuals(delta)
	_tick_condition_visuals(delta)
	if land_value_panel != null and land_value_panel.is_open():
		land_value_refresh_accum += delta
		if land_value_refresh_accum >= LAND_VALUE_REFRESH_SECONDS:
			land_value_refresh_accum = 0.0
			_refresh_land_value_state(true)
	else:
		land_value_refresh_accum = 0.0
	if research_panel != null and research_panel.is_open():
		research_refresh_accum += delta
		if research_refresh_accum >= RESEARCH_REFRESH_SECONDS:
			research_refresh_accum = 0.0
			_refresh_research_panel()
	else:
		research_refresh_accum = 0.0
	if materialization_visible:
		if selected_id != materialization_selected_key:
			_rebuild_materialization()
		materialization_refresh_accum += delta
		if materialization_refresh_accum >= MATERIALIZATION_REFRESH_SECONDS:
			materialization_refresh_accum = 0.0
			_step_materialization()
		movement_accum += delta
		movement_time += delta
		if movement_accum >= MOVEMENT_REFRESH_SECONDS:
			movement_accum = 0.0
			_update_movement_markers()
		_advance_materialization_fades(delta)
	else:
		materialization_refresh_accum = 0.0
		movement_accum = 0.0
	if citizen_visible:
		citizen_refresh_accum += delta
		if citizen_refresh_accum >= DASHBOARD_REFRESH_SECONDS:
			citizen_refresh_accum = 0.0
			_update_citizen_panel()
	else:
		citizen_refresh_accum = 0.0
	if citizen_detail != null and citizen_detail.is_open():
		citizen_detail_refresh_accum += delta
		if citizen_detail_refresh_accum >= DASHBOARD_REFRESH_SECONDS:
			citizen_detail_refresh_accum = 0.0
			_update_citizen_detail()
	else:
		citizen_detail_refresh_accum = 0.0
	if building_detail != null and building_detail.is_open():
		building_detail_refresh_accum += delta
		if building_detail_refresh_accum >= DASHBOARD_REFRESH_SECONDS:
			building_detail_refresh_accum = 0.0
			_update_building_detail()
	else:
		building_detail_refresh_accum = 0.0
	if heatmap_visible:
		heatmap_refresh_accum += delta
		if heatmap_refresh_accum >= HEATMAP_REFRESH_SECONDS:
			heatmap_refresh_accum = 0.0
			_refresh_heatmap()
	else:
		heatmap_refresh_accum = 0.0
	# Demand hints refresh only while the overlay is on; the dashboard pushes the
	# cheap city-only state on its own cadence so the panel can still name the gap.
	if demand_hints != null and demand_hints.is_enabled():
		demand_hints_refresh_accum += delta
		if demand_hints_refresh_accum >= DASHBOARD_REFRESH_SECONDS:
			demand_hints_refresh_accum = 0.0
			_refresh_demand_hints()
	else:
		demand_hints_refresh_accum = 0.0
	# Zone demand heat follows the zone paint tool at ~1 Hz; hidden otherwise.
	if zone_mode:
		zone_heat_refresh_accum += delta
		if zone_heat_refresh_accum >= ZONE_HEAT_REFRESH_SECONDS:
			zone_heat_refresh_accum = 0.0
			_refresh_zone_heat()
	else:
		zone_heat_refresh_accum = 0.0
	# Utility lines share the dashboard cadence and only read while visible. A
	# paused world still lets them refresh (their input is unchanged then, so the
	# drawn set is identical), exactly like the other presentation layers.
	if utility_lines != null and utility_lines.is_enabled():
		utility_lines_refresh_accum += delta
		if utility_lines_refresh_accum >= DASHBOARD_REFRESH_SECONDS:
			utility_lines_refresh_accum = 0.0
			_refresh_utility_lines()
	else:
		utility_lines_refresh_accum = 0.0
	# Bus chip/overlay share the 1 Hz presentation cadence. Committed geometry
	# only rebuilds when the transit checksum changes; the chip still reads
	# live riders/coverage from `transit_state()`.
	if bus_overlay != null:
		bus_refresh_accum += delta
		if bus_refresh_accum >= BUS_REFRESH_SECONDS:
			bus_refresh_accum = 0.0
			_refresh_bus_overlay()
	else:
		bus_refresh_accum = 0.0
	# Bus stop posts and rider markers refresh once a second while enabled.
	if bus_markers != null and bus_markers.is_enabled():
		bus_markers_refresh_accum += delta
		if bus_markers_refresh_accum >= BUS_MARKERS_REFRESH_SECONDS:
			bus_markers_refresh_accum = 0.0
			_refresh_bus_markers()
	else:
		bus_markers_refresh_accum = 0.0
	if service_coverage_visible:
		service_coverage_refresh_accum += delta
		if service_coverage_refresh_accum >= SERVICE_COVERAGE_REFRESH_SECONDS:
			service_coverage_refresh_accum = 0.0
			_refresh_service_coverage()
	else:
		service_coverage_refresh_accum = 0.0
	# Walking-network overlay refreshes once a second, and after every commit.
	pedestrian_refresh_accum += delta
	if pedestrian_refresh_accum >= PEDESTRIAN_REFRESH_SECONDS:
		pedestrian_refresh_accum = 0.0
		_refresh_pedestrian_state()
	# Fire risk and incidents stay live with the overlay closed: the HUD line
	# and the incident banner are the primary signal. The refresh is a pure
	# projection of the store, so a paused or photo-mode frame can run it too.
	fire_refresh_accum += delta
	if fire_refresh_accum >= FIRE_REFRESH_SECONDS:
		fire_refresh_accum = 0.0
		_refresh_fire_state()
	# Photo mode is a design freeze like D-021 pause: the sim does not tick.
	# Outside both, the HUD rate multiplies the frame delta.
	var sim_delta := 0.0
	var photo_active: bool = photo_mode != null and photo_mode.is_active()
	if not time_paused and not photo_active:
		sim_delta = delta * float(time_rate)
	if sim_delta > 0.0:
		if lifecycle_clock_enabled:
			_advance_lifecycle_clock(sim_delta)
		construction_tick_accum += sim_delta
	else:
		# A paused clock drops any partial tick instead of banking it for a
		# burst when the player resumes.
		construction_tick_accum = 0.0
	# A long frame stall must not silently vanish into `fmod`. Clamp the backlog
	# to exactly what one frame can consume, then step it; the remainder of a
	# pathological stall is dropped by this explicit clamp, not by truncation.
	if construction_tick_accum > CONSTRUCTION_STEP_SECONDS * CONSTRUCTION_MAX_STEPS:
		construction_tick_accum = CONSTRUCTION_STEP_SECONDS * CONSTRUCTION_MAX_STEPS
	# Weather simulation modifiers read the same simulated clock and seed as the
	# visual layer. Configure at most once per simulated second, or immediately
	# when the live `weather_affects_sim` toggle changes, before the tick loop,
	# so a slowed site and the HUD describe the same day.
	var weather_second := floorf(_game_seconds)
	var weather_affects_sim := MenuSettings.ensure_weather_affects_sim_loaded()
	if (
		weather_second != weather_sim_last_second
		or weather_affects_sim != weather_sim_last_affects
	):
		weather_sim_last_second = weather_second
		weather_sim_last_affects = weather_affects_sim
		core.weather_sim_configure(
			_game_seconds,
			SEED,
			weather_affects_sim
		)
	var steps := 0
	while construction_tick_accum >= CONSTRUCTION_STEP_SECONDS and steps < CONSTRUCTION_MAX_STEPS:
		_advance_construction(CONSTRUCTION_STEP_SECONDS, true)
		construction_tick_accum -= CONSTRUCTION_STEP_SECONDS
		steps += 1
	# Visual-only day/night. It reads the same simulated clock the HUD prints,
	# so pause/photo mode freeze it and resume advances it. Off pins noon.
	if day_night != null:
		day_night.apply(_game_seconds, MenuSettings.ensure_day_night_loaded())
	# Visual-only weather. The forecast follows the simulated day; D-021 pause
	# freezes the live particles in place, and the persisted setting is read
	# fresh so an edit applies without a reload.
	_update_weather(time_paused)
	# Visual-only night windows. Fade in from dusk to midnight and out toward
	# dawn from the same simulated clock; off when day_night is disabled.
	night_lights_refresh_accum += delta
	if night_lights_refresh_accum >= NIGHT_LIGHTS_REFRESH_SECONDS:
		_refresh_night_lights()
	if night_lights != null:
		var cycle_on := MenuSettings.ensure_day_night_loaded()
		if day_night != null:
			cycle_on = day_night.enabled
		night_lights.update(
			_game_seconds,
			cycle_on,
			weather.current_type() if weather != null else "clear",
			weather.current_intensity() if weather != null else 0.0
		)
	hud_refresh_accum = minf(hud_refresh_accum + delta, HUD_REFRESH_SECONDS)
	if hud_dirty and hud_refresh_accum >= HUD_REFRESH_SECONDS:
		_update_hud()
	# The clock cluster refreshes at 4 Hz even while paused, when construction
	# ticks no longer mark the main HUD dirty.
	time_controls_accum += delta
	if time_controls_accum >= 0.25:
		time_controls_accum = 0.0
		_refresh_time_controls()
	industry_time += delta
	var industry_bob := sin(industry_time * 2.0) * 0.15
	var worker_bob := 0.8 + absf(sin(industry_time * 3.0)) * 0.35
	for entry in industry_animated:
		var pivot: Node3D = entry.get("pivot")
		if not is_instance_valid(pivot):
			continue
		pivot.position.y = float(entry.get("base_y", 0.0)) + industry_bob
		var spinner: Node3D = entry.get("spinner")
		if is_instance_valid(spinner):
			spinner.rotation.y += delta * 2.4
			var worker: Node3D = entry.get("worker")
			if is_instance_valid(worker):
				worker.position.y = worker_bob
	utility_time += delta
	for node in utility_nodes.values():
		if is_instance_valid(node):
			var base_y := float(node.get_meta("base_y", 0.0))
			node.position.y = base_y + sin(utility_time * 1.6) * 0.08
	service_time += delta
	for node in service_nodes.values():
		if is_instance_valid(node):
			var base_y := float(node.get_meta("base_y", 0.0))
			node.position.y = base_y + sin(service_time * 1.4) * 0.06
	_update_traffic(delta)
	_update_road_preview_pulse(delta)
	_update_bulldoze_pulse(delta)
	_update_zone_cursor()
	if mode == "mayor" and mayor_camera != null:
		# Pointer-camera settings are live: a pause-menu or settings preview
		# applies on the next running frame without reloading the world.
		mayor_camera.set_edge_scroll(MenuSettings.ensure_camera_edge_scroll_loaded())
		mayor_camera.set_zoom_to_cursor(
			MenuSettings.ensure_camera_zoom_to_cursor_loaded()
		)
		_update_follow(delta)
		var ground: float = core.world_height_at(
			SEED, mayor_camera.target.x, mayor_camera.target.z
		)
		if ground >= 0.0:
			mayor_camera.target.y = ground
		mayor_camera.refresh()
	if blueprint_mesh == null or not is_instance_valid(camera):
		return
	if mode == "architect":
		return
	var target: Vector3 = mayor_camera.target
	var cell := Vector2i(floori(target.x), floori(target.z))
	if cell == last_cell:
		return
	last_cell = cell
	target_x = float(cell.x)
	target_z = float(cell.y)
	_refresh_preview(false)
	_refresh_bulldoze_target(false)
	_refresh_building_move_cell()
	_refresh_terraform_cell()
	_refresh_pedestrian_cell()
	if bus_mode:
		_refresh_bus_ghost()

func _unhandled_input(event: InputEvent) -> void:
	if _save_failed and event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_R, KEY_ENTER, KEY_KP_ENTER:
				_save_world(false)
			KEY_ESCAPE:
				pass
		return
	# Paused means the overlay owns the keyboard; the engine also skips this
	# handler while paused, and the guard keeps a direct smoke call consistent.
	if pause_menu != null and pause_menu.is_open():
		return
	# The controls reference is modal for the world: the overlay consumes its
	# own keys in `_input`, and this guard keeps a direct call (the smoke)
	# consistent with that contract.
	if controls_help != null and controls_help.is_open():
		return
	# The research tree is modal: Ctrl+R toggles it, Esc/B closes the
	# confirmation first and then the panel, and every other key is routed to
	# the panel and swallowed.
	if research_panel != null and research_panel.is_open():
		if event is InputEventKey and event.pressed and not event.echo:
			if event.ctrl_pressed and not event.shift_pressed \
					and event.physical_keycode == KEY_R:
				_toggle_research_panel()
			else:
				research_panel.handle_key(
					event.physical_keycode,
					event.shift_pressed,
					event.ctrl_pressed
				)
		elif event is InputEventMouseButton and event.pressed:
			research_panel.handle_wheel(event.button_index)
		return
	# The build catalog is modal in Mayor view: Ctrl+B toggles it, Esc/B closes
	# it, and every other key is routed to the panel and swallowed.
	if build_catalog != null and build_catalog.is_open():
		if event is InputEventKey and event.pressed and not event.echo:
			if event.ctrl_pressed and not event.shift_pressed \
					and event.physical_keycode == KEY_B:
				_toggle_build_catalog()
			else:
				build_catalog.handle_key(
					event.physical_keycode,
					event.shift_pressed,
					event.ctrl_pressed
				)
		return
	# The achievements panel is modal. Ctrl+A toggles it, Esc/B closes it, and
	# every other key is consumed by the panel.
	if achievements_panel != null and achievements_panel.is_open():
		if event is InputEventKey and event.pressed and not event.echo:
			if event.ctrl_pressed and not event.shift_pressed \
					and event.physical_keycode == KEY_A:
				_toggle_achievements()
			else:
				achievements_panel.handle_key(
					event.physical_keycode,
					event.shift_pressed,
					event.ctrl_pressed
				)
		return
	# The overlay data table is modal in Mayor and photo modes. Ctrl+T toggles
	# it, Esc closes it, and every other key is consumed by the panel.
	if data_table != null and data_table.is_open():
		if event is InputEventKey and event.pressed and not event.echo:
			if event.ctrl_pressed and not event.shift_pressed \
					and event.physical_keycode == KEY_T:
				_toggle_data_table()
			else:
				data_table.handle_key(
					event.physical_keycode,
					event.shift_pressed,
					event.ctrl_pressed
				)
		return
	if event is InputEventKey and event.pressed and not event.echo \
			and event.ctrl_pressed and not event.shift_pressed \
			and event.physical_keycode == KEY_T \
			and not settlement_screen_visible and not settlement_rename_visible:
		_toggle_data_table()
		return
	# The events calendar is modal: Ctrl+E toggles it, Esc/B closes it, and
	# every other key is routed to the panel and swallowed.
	if events_panel != null and events_panel.is_open():
		if event is InputEventKey and event.pressed and not event.echo:
			if event.ctrl_pressed and not event.shift_pressed \
					and event.physical_keycode == KEY_E:
				_close_events_panel()
			else:
				events_panel.handle_key(
					event.physical_keycode,
					event.shift_pressed,
					event.ctrl_pressed
				)
		return
	# District policy rates modal: Esc/B cancels, arrows step, and every other
	# key is consumed by the panel while it is open.
	if district_policy_panel != null and district_policy_panel.is_open():
		if event is InputEventKey and event.pressed and not event.echo:
			district_policy_panel.handle_key(
				event.physical_keycode,
				event.shift_pressed,
				event.ctrl_pressed
			)
		return
	# Achievements modal: Ctrl+A was verified free (camera presets are Ctrl+1..4
	# and no build action uses Ctrl+A). Photo mode hides the panel and refuses
	# to open it.
	if event is InputEventKey and event.pressed and not event.echo \
			and event.ctrl_pressed and not event.shift_pressed \
			and event.physical_keycode == KEY_A \
			and not settlement_screen_visible and not settlement_rename_visible \
			and not (photo_mode != null and photo_mode.is_active()):
		_toggle_achievements()
	# The land value panel is modal: Ctrl+V toggles it, Esc/B closes it, and
	# every other key is routed to the panel and swallowed.
	if land_value_panel != null and land_value_panel.is_open():
		if event is InputEventKey and event.pressed and not event.echo:
			if event.ctrl_pressed and not event.shift_pressed \
					and event.physical_keycode == KEY_V:
				_close_land_value_panel()
			else:
				land_value_panel.handle_key(
					event.physical_keycode,
					event.shift_pressed,
					event.ctrl_pressed
				)
		return
	# Photo mode owns its keys and swallows every build/edit path. Camera
	# movement is polled by the camera node, so falling through here (without
	# marking the event handled) keeps orbit/pan/zoom live.
	if photo_mode != null and photo_mode.is_active():
		if event is InputEventKey and event.pressed and not event.echo:
			if event.physical_keycode == KEY_F12:
				_capture_photo_screenshot()
			elif event.physical_keycode == KEY_G:
				# Colour filter cycle; presentation only, nothing saved.
				photo_mode.cycle_filter()
				# Routine confirmation for screen readers, Verbose only. The
				# on-screen caption is the normal feedback, so Normal and
				# Minimal stay silent (the filter itself never changes).
				if photo_mode.filter_caption_visible():
					toast_a11y.announce(
						photo_mode.filter_caption_text(),
						"info",
						_game_seconds,
						"routine"
					)
			elif event.physical_keycode == KEY_BRACKETLEFT:
				photo_mode.adjust_fov(-1)
			elif event.physical_keycode == KEY_BRACKETRIGHT:
				photo_mode.adjust_fov(1)
			elif event.physical_keycode == KEY_COMMA:
				photo_mode.adjust_tilt(-1)
			elif event.physical_keycode == KEY_PERIOD:
				photo_mode.adjust_tilt(1)
			elif event.physical_keycode == KEY_Z:
				photo_mode.adjust_time(-1)
			elif event.physical_keycode == KEY_X:
				photo_mode.adjust_time(1)
			elif event.physical_keycode == KEY_L:
				# Local photo gallery (docs/102 §4); browse only, no world write.
				_open_photo_gallery()
			elif event.physical_keycode == KEY_P and not event.shift_pressed:
				_exit_photo_mode()
			elif event.physical_keycode == KEY_ESCAPE:
				_exit_photo_mode()
		return
	# Any movement input cancels the opening fly-in before the normal binding
	# runs, so the very first key or wheel press hands control back immediately.
	if campaign_intro_active and _campaign_intro_event_cancels(event):
		_cancel_campaign_intro()
		return
	# The embedded settlement screen owns the keyboard while visible; F10 or
	# Esc closes it, every other key is swallowed by the host.
	if settlement_screen_visible:
		if event is InputEventKey and event.pressed and not event.echo:
			if event.physical_keycode == KEY_F10 or event.physical_keycode == KEY_ESCAPE:
				_close_settlement_screen()
		return
	if event is InputEventKey and event.pressed and not event.echo:
		# The rename overlay owns the keyboard while it is open: Enter commits,
		# Esc cancels, and every other game hotkey is swallowed.
		if settlement_rename_visible:
			if event.physical_keycode == KEY_ESCAPE:
				_cancel_settlement_rename()
			elif event.physical_keycode == KEY_ENTER or event.physical_keycode == KEY_KP_ENTER:
				_commit_settlement_rename()
			return
		# Ctrl+R opens the interactive research tree modal. Ctrl+R is free in
		# both world modes (plain R rotates the blueprint or room overlay) and
		# photo mode is handled above.
		if event.ctrl_pressed and not event.shift_pressed and not event.alt_pressed \
				and event.physical_keycode == KEY_R \
				and not _library_picker_open:
			_toggle_research_panel()
			return
		# Ctrl+B opens the Mayor build catalog palette. Plain B stays the starter
		# cycle and Shift+B stays the blueprint stamp, so the chord is free.
		if event.ctrl_pressed and not event.shift_pressed \
				and event.physical_keycode == KEY_B \
				and mode == "mayor" and not _library_picker_open:
			_toggle_build_catalog()
			return
		# Ctrl+H cycles the actionable stalled chip: focuses the next currently
		# stalled site through the same anchor path as its toast. Free in the
		# world catalog (plain H is lot mode); focus_notification returns to
		# Mayor when needed. Photo mode owns keys above and never reaches here.
		if event.ctrl_pressed and not event.shift_pressed and not event.alt_pressed \
				and event.physical_keycode == KEY_H and not _library_picker_open:
			_activate_stalled_site()
			return
		# Ctrl+E opens the events calendar modal. It is free in the world (E is
		# only the Architect "back to Mayor" key in that mode).
		if event.ctrl_pressed and not event.shift_pressed \
				and event.physical_keycode == KEY_E \
				and not _library_picker_open:
			_toggle_events_panel()
			return
		# The F2 list owns Up/Down/Enter while it is open: the arrows move the
		# resident row and Enter opens its read-only card. The card itself owns
		# Enter/Space activation for its focused Focus/Close control, plus Esc/B
		# and E through the dedicated branches below.
		if citizen_detail != null and citizen_detail.is_open() \
				and event is InputEventKey and event.pressed and not event.echo \
				and (event.physical_keycode == KEY_ENTER \
					or event.physical_keycode == KEY_KP_ENTER \
					or event.physical_keycode == KEY_SPACE):
			if citizen_detail.press_focused():
				return
		if citizen_visible and (citizen_detail == null or not citizen_detail.is_open()):
			if event.physical_keycode == KEY_UP:
				_move_citizen_selection(-1)
				return
			if event.physical_keycode == KEY_DOWN:
				_move_citizen_selection(1)
				return
			if event.physical_keycode == KEY_ENTER or event.physical_keycode == KEY_KP_ENTER:
				_open_selected_citizen_detail()
				return
		# Ctrl+1..4 / Shift+1..4 save and recall the four Mayor views. Checked
		# before the hotkey match so a preset wins over the plain lot-zone keys.
		if _handle_camera_preset_key(event):
			return
		# `?` (Shift+/) and F12 open the controls reference in either mode. F1
		# stays the dashboard toggle and H stays lot mode, so neither is taken.
		if event.physical_keycode == KEY_F12 \
			or (event.shift_pressed and event.physical_keycode == KEY_SLASH):
			_toggle_controls_help()
			return
		# D-021 HUD controls: Space toggles the design freeze and 1/2/4 set the
		# rate. Camera preset chords and lot-zone keys are handled above or
		# skipped by the helper.
		if _handle_time_control_key(event):
			return
		# F11 focuses the first-hour card. It is deliberately not a modal
		# toggle: the card stays visible and the world keeps running.
		if event.physical_keycode == KEY_F11:
			_focus_first_hour_guide()
			return
		# P is free in the world unless the dashboard is open, where it keeps
		# its policy-create/remove chord. Photo mode is a view state: it hides
		# the HUD, freezes the sim, and leaves the camera live.
		if event.physical_keycode == KEY_P and not event.shift_pressed \
				and not event.ctrl_pressed and not dashboard_visible:
			_toggle_photo_mode()
			return
		# Shift+X is a two-press release; Shift+Delete is a two-press member
		# removal. Every other key cancels a pending arm before its normal
		# action runs.
		var release_press: bool = event.physical_keycode == KEY_X and event.shift_pressed \
			and dashboard_visible
		var remove_press: bool = event.physical_keycode == KEY_DELETE and event.shift_pressed \
			and dashboard_visible
		if not release_press:
			settlement_release_armed_id = -1
		if not remove_press:
			settlement_remove_armed_id = -1
		if event.physical_keycode == KEY_M and mode == "architect":
			_return_to_mayor()
			return
		if event.physical_keycode == KEY_ESCAPE:
			if citizen_detail != null and citizen_detail.is_open():
				_close_citizen_detail()
				return
			if building_detail != null and building_detail.is_open():
				# Esc closes an open upgrade confirmation before the card.
				if building_detail.cancel_upgrade_confirm():
					return
				_close_building_detail()
				return
			if dashboard_visible and zone_growth_panel != null \
					and zone_growth_panel.cancel_confirm():
				return
			if dashboard_visible and maintenance_panel != null \
					and maintenance_panel.cancel_confirm():
				return
			if _cancel_building_move():
				return
			if _cancel_terraform():
				return
			if _cancel_pedestrian():
				return
			if _dismiss_service_coverage():
				return
			if follow_active:
				_stop_follow(i18n.t("base.ui.citizen.follow_stopped"))
			elif citizen_visible:
				_close_citizen_panel()
			elif dashboard_visible:
				_toggle_dashboard()
			elif mode == "architect":
				_return_to_mayor()
			elif bus_mode:
				_bus_cancel_action()
			elif zone_mode:
				if zone_drag_active:
					_cancel_zone_run()
				else:
					_exit_zone_mode()
			elif bulldoze_mode:
				_cancel_bulldoze()
			elif lot_mode:
				if lot_start.x != -999999:
					lot_start = Vector2i(-999999, -999999)
					_set_modal(i18n.t("base.ui.modal.lot_corner_cleared"), false)
				else:
					lot_mode = false
					_set_modal("", false)
				_update_hud()
			elif road_mode:
				if road_drag_active:
					_cancel_road_run()
				else:
					_exit_road_mode()
			elif stamp_mode:
				_exit_stamp_mode()
			else:
				# Nothing else consumed Esc: a visible modal still closes
				# first; with no modal, Esc opens the pause overlay.
				if _save_failed:
					return
				if modal_label != null and modal_label.visible:
					_set_modal("", false)
					Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
					_update_hud()
				else:
					_open_pause_menu()
			return
		if mode == "mayor":
			# The F1 Zone growth and Maintenance sections own Enter/A while their
			# button or inline confirmation has focus, and B cancels an open
			# confirmation first.
			if dashboard_visible and zone_growth_panel != null \
					and zone_growth_panel.confirm_open() \
					and event.physical_keycode == KEY_B and not event.shift_pressed:
				zone_growth_panel.cancel_confirm()
				return
			if dashboard_visible and zone_growth_panel != null \
					and zone_growth_panel.has_control_focus() \
					and (event.physical_keycode == KEY_ENTER \
						or event.physical_keycode == KEY_KP_ENTER) \
					and not event.shift_pressed:
				if zone_growth_panel.handle_accept():
					return
			if dashboard_visible and maintenance_panel != null \
					and maintenance_panel.confirm_open() \
					and event.physical_keycode == KEY_B and not event.shift_pressed:
				maintenance_panel.cancel_confirm()
				return
			if dashboard_visible and maintenance_panel != null \
					and maintenance_panel.has_control_focus() \
					and (event.physical_keycode == KEY_ENTER \
						or event.physical_keycode == KEY_KP_ENTER) \
					and not event.shift_pressed:
				if maintenance_panel.handle_accept():
					return
			# The F1 advisor rows own Enter/Space while one has focus (the pad
			# path mirrors this in `_dispatch_gamepad`); activation is view-only.
			if dashboard_visible and advisor_panel != null \
					and advisor_panel.has_row_focus() \
					and (event.physical_keycode == KEY_ENTER \
						or event.physical_keycode == KEY_KP_ENTER \
						or event.physical_keycode == KEY_SPACE) \
					and not event.shift_pressed:
				if advisor_panel.handle_accept():
					return
			# Alt+R cycles the pending road surface tier or edits the aimed /
			# selected committed road. Checked before the rotate binding.
			if event.physical_keycode == KEY_R and event.alt_pressed:
				_cycle_road_tier()
				return
			# The selected-building card owns B (close) and E (focus) while it is
			# open. B otherwise cycles the starter blueprint; that is unchanged
			# when the card is closed.
			if citizen_detail != null and citizen_detail.is_open():
				if event.physical_keycode == KEY_B and not event.shift_pressed:
					_close_citizen_detail()
					return
				if event.physical_keycode == KEY_E and not event.ctrl_pressed:
					_focus_citizen_detail()
					return
			if building_detail != null and building_detail.is_open():
				if event.physical_keycode == KEY_B and not event.shift_pressed:
					_close_building_detail()
					return
				if event.physical_keycode == KEY_E and not event.ctrl_pressed:
					_focus_building_detail()
					return
			# Ctrl+Z undoes the last zone stroke, then the last committed road
			# run. Zone undo restores the pre-stroke kind of every touched
			# cell; both are bridge state, so a loaded world clears them.
			if event.ctrl_pressed and event.physical_keycode == KEY_Z:
				if _undo_terraform():
					return
				if _undo_building_move():
					return
				if _undo_zone_brush():
					return
				if _undo_road_run():
					return
				if _undo_bulldoze_drag():
					return
			# Ctrl+V opens the land value and rent modal. It is free in the
			# Mayor match (plain V adds construction materials; the chord is
			# caught before the single-key switch).
			if event.ctrl_pressed and not event.shift_pressed \
					and event.physical_keycode == KEY_V:
				_toggle_land_value_panel()
				return
			if _handle_terraform_key(event):
				return
			# Rebindable build/rotate/delete keys. Defaults match the shipped
			# Enter/R/Delete shortcuts, so existing players see no change.
			var build_key := bound_key("build")
			var rotate_key := bound_key("rotate")
			var delete_key := bound_key("delete")
			if event.physical_keycode == rotate_key:
				if event.shift_pressed:
					if dashboard_visible and selected_settlement_id >= 0:
						_open_settlement_rename()
				else:
					rotation_deg = (rotation_deg + 90) % 360
					_refresh_preview(true)
				return
			if event.physical_keycode == delete_key:
				if event.shift_pressed and dashboard_visible and selected_settlement_id >= 0:
					_remove_selected_member()
				elif pedestrian_tool != null and pedestrian_tool.is_armed():
					_toggle_pedestrian_remove_mode()
				else:
					_clear_placements()
				return
			if event.physical_keycode == build_key \
					or (build_key == KEY_ENTER and event.physical_keycode == KEY_KP_ENTER):
				# An armed move owns the primary action: confirm it and keep the
				# mode armed for a second relocation.
				if pedestrian_tool != null and pedestrian_tool.is_armed():
					_pedestrian_pad_accept()
					return
				if terraform_tool != null and terraform_tool.is_armed():
					_confirm_terraform()
					return
				if building_move != null and building_move.is_armed():
					_confirm_building_move()
					return
				# Road mode reuses the same primary action: the first press
				# starts a run at the ghost cell, the second commits it. No new
				# keyboard binding is introduced.
				if bus_mode:
					_bus_accept_primary()
					return
				if road_mode:
					_road_pad_accept()
				if zone_mode:
					_zone_pad_accept()
					return
				if bulldoze_mode:
					_bulldoze_confirm_or_remove()
					return
				_enter_architect()
				return
			match event.physical_keycode:
				# Shift+R stays the settlement rename chord even when the
				# rotate action is rebound to another key.
				KEY_R:
					if event.shift_pressed and dashboard_visible and selected_settlement_id >= 0:
						_open_settlement_rename()
				KEY_B:
					# Shift+B arms/disarms the blueprint stamp; plain B stays
					# the starter cycle unless the bus tool owns cancel first.
					if event.shift_pressed:
						_toggle_stamp_mode()
					elif bus_mode:
						_bus_cancel_action()
					else:
						_cycle_starter()
				KEY_X:
					if event.ctrl_pressed:
						_edit_target(1)
					elif event.shift_pressed:
						if dashboard_visible and selected_settlement_id >= 0:
							_release_selected_settlement()
					elif pedestrian_tool != null and pedestrian_tool.is_armed():
						_toggle_pedestrian_kind()
					else:
						_toggle_bulldoze_mode()
				KEY_Z:
					_edit_target(-1)
				KEY_C:
					if event.shift_pressed:
						if dashboard_visible and selected_settlement_id >= 0:
							_claim_selected_settlement()
					else:
						_toggle_crew()
				KEY_F:
					# Plain F is the spatial demand-hints overlay (#938); Shift+F
					# is the read-only service/utility coverage overlay, which Esc
					# dismisses before any other Esc target runs. Neither chord
					# touches the simulation or the save.
					if event.shift_pressed:
						_toggle_service_coverage()
					elif not event.ctrl_pressed:
						_toggle_demand_hints()
				KEY_I:
					if event.shift_pressed:
						if dashboard_visible and selected_settlement_id >= 0:
							_invite_selected_member()
					else:
						_cycle_industry()
				KEY_U:
					# Shift+U is the read-only utility line overlay; plain U keeps
					# cycling the selected building's utility kind.
					if event.shift_pressed:
						_toggle_utility_lines()
					else:
						_cycle_utility()
				KEY_K:
					_cycle_service()
				KEY_F1:
					_toggle_dashboard()
				KEY_F2:
					_toggle_citizen_panel()
				KEY_F3:
					if event.shift_pressed:
						_toggle_follow()
					elif event.ctrl_pressed:
						_cycle_perf_hud_page()
					else:
						_toggle_perf_hud()
				KEY_F4:
					_toggle_materialization()
				KEY_F6:
					_toggle_district_focus()
				KEY_F7:
					if event.shift_pressed:
						_cycle_heatmap_metric()
					else:
						_toggle_heatmap()
				KEY_F8:
					_toggle_construction_clock()
				KEY_P:
					if dashboard_visible:
						if event.shift_pressed:
							_policy_remove_selected()
						else:
							_policy_create_default()
					elif event.shift_pressed and not event.ctrl_pressed:
						_toggle_pedestrian_tool()
				KEY_D:
					if event.shift_pressed and dashboard_visible:
						_open_district_policy_panel()
				KEY_J:
					if dashboard_visible:
						_policy_toggle_construction()
				KEY_BRACKETLEFT:
					if dashboard_visible:
						_policy_adjust_tax(-POLICY_TAX_STEP)
				KEY_BRACKETRIGHT:
					if dashboard_visible:
						_policy_adjust_tax(POLICY_TAX_STEP)
				KEY_COMMA:
					if dashboard_visible:
						_policy_adjust_funding(-POLICY_FUNDING_STEP)
				KEY_PERIOD:
					if dashboard_visible:
						_policy_adjust_funding(POLICY_FUNDING_STEP)
				KEY_PAGEUP:
					if dashboard_visible:
						_cycle_settlement(-1)
				KEY_PAGEDOWN:
					if dashboard_visible:
						_cycle_settlement(1)
				KEY_T:
					if event.shift_pressed:
						if dashboard_visible and selected_settlement_id >= 0:
							_cycle_selected_settlement_tax()
						elif not dashboard_visible:
							_toggle_terraform()
					else:
						_cycle_tax_policy()
				KEY_L:
					if event.shift_pressed:
						_toggle_bus_mode()
					else:
						_borrow()
				KEY_M:
					if event.shift_pressed:
						if dashboard_visible and selected_settlement_id >= 0:
							_cycle_selected_member_role()
						else:
							# `Shift+M` is the move tool. Plain `M` is the
							# minimap, so the chord is not free-standing.
							_toggle_building_move()
					elif event.ctrl_pressed:
						# `Ctrl+M` is the read-only bus stop/riders overlay.
						# Plain `M` stays the minimap; the chord was free in
						# Mayor mode (the minimap branch deliberately skipped
						# Ctrl+modified presses).
						_toggle_bus_markers()
					else:
						# Read-only view toggle. M is otherwise the Architect-mode
						# "back to Mayor" key, which is handled before this match.
						_toggle_minimap()
				KEY_Y:
					if event.shift_pressed and dashboard_visible:
						if selected_settlement_id >= 0:
							_transfer_selected_settlement()
					else:
						_research_next()
				KEY_V:
					core.construction_add_materials(10000)
					_update_hud()
				KEY_G:
					# Shift+G opens the selected building's upgrade section;
					# plain G stays the road tool.
					if event.shift_pressed:
						_trigger_selected_upgrade()
					else:
						_toggle_road_mode()
				KEY_Q:
					# Road-tool direction cycle. Q is otherwise unused in Mayor
					# mode (the Architect camera owns it). Outside the road tool
					# this is deliberately a no-op.
					if road_mode:
						_cycle_road_direction()
				KEY_H:
					_toggle_lot_mode()
				KEY_O:
					if event.shift_pressed:
						_toggle_zone_overlay()
					else:
						_toggle_zone_mode()
				KEY_N:
					if event.shift_pressed:
						_clear_settlements()
					else:
						_found_settlement()
				KEY_1:
					if zone_mode:
						_set_zone_kind("residential")
					elif lot_mode:
						_set_lot_zone("residential")
				KEY_2:
					if zone_mode:
						_set_zone_kind("commercial")
					elif lot_mode:
						_set_lot_zone("commercial")
				KEY_3:
					if zone_mode:
						_set_zone_kind("industrial")
					elif lot_mode:
						_set_lot_zone("industrial")
				KEY_4:
					if zone_mode:
						_set_zone_kind("park")
				KEY_0:
					if zone_mode:
						_set_zone_kind("erase")
				KEY_BACKSPACE:
					if bus_mode:
						_bus_backspace()
						return
					if lot_mode:
						core.lot_clear()
						_rebuild_lots()
					else:
						core.road_clear()
						road_last_run_ids.clear()
						road_last_run_cost = 0.0
						_cancel_road_drag_state()
						_rebuild_roads()
					_update_hud()
				KEY_F5:
					_save_world()
				KEY_F9:
					_load_world()
				KEY_F10:
					_toggle_settlement_screen()
		else:
			match event.physical_keycode:
				KEY_F3:
					if event.ctrl_pressed:
						_cycle_perf_hud_page()
					else:
						_toggle_perf_hud()
				KEY_F5:
					_save_world()
				KEY_F9:
					_load_world()
	elif event is InputEventMouseButton and event.pressed:
		if mode == "mayor" and event.button_index == MOUSE_BUTTON_RIGHT:
			if pedestrian_tool != null and pedestrian_tool.is_armed():
				_cancel_pedestrian()
			elif terraform_tool != null and terraform_tool.is_armed():
				_cancel_terraform()
			elif bus_mode:
				_bus_cancel_action()
			elif stamp_mode:
				_exit_stamp_mode()
			elif zone_mode:
				if zone_drag_active:
					_cancel_zone_run()
				else:
					_exit_zone_mode()
			elif road_mode:
				_road_pad_cancel()
			else:
				_select_at_screen(event.position)
		elif mode == "mayor" and event.button_index == MOUSE_BUTTON_LEFT:
			if first_click_guard:
				first_click_guard = false
				return
			if pedestrian_tool != null and pedestrian_tool.is_armed():
				_pedestrian_pointer_down_cell(_road_cell_at(event.position))
			elif terraform_tool != null and terraform_tool.is_armed():
				_confirm_terraform()
			elif building_move != null and building_move.is_armed():
				_confirm_building_move()
			elif bus_mode:
				_bus_pointer_down(event.position)
			elif zone_mode:
				_zone_pointer_down(event.position)
			elif bulldoze_mode:
				_bulldoze_drag_press(event.position)
			elif lot_mode:
				_lot_click(event.position)
			elif road_mode:
				_road_pointer_down(event.position)
			else:
				_place_at_target()
		elif mode == "architect" and event.button_index == MOUSE_BUTTON_LEFT:
			if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
				Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventMouseButton and not event.pressed:
		if mode == "mayor" and event.button_index == MOUSE_BUTTON_LEFT \
				and zone_mode and zone_drag_active:
			_zone_pointer_up(event.position)
		elif mode == "mayor" and event.button_index == MOUSE_BUTTON_LEFT \
				and bus_mode and bus_drag_active:
			_bus_pointer_up(event.position)
		elif mode == "mayor" and event.button_index == MOUSE_BUTTON_LEFT \
				and road_mode and road_drag_active:
			_road_pointer_up(event.position)
		elif mode == "mayor" and event.button_index == MOUSE_BUTTON_LEFT \
				and pedestrian_tool != null and pedestrian_tool.is_armed() \
				and pedestrian_tool.has_run():
			_pedestrian_pointer_up_cell(_road_cell_at(event.position))
		elif mode == "mayor" and event.button_index == MOUSE_BUTTON_LEFT \
				and bulldoze_mode and bulldoze_drag_active:
			_bulldoze_drag_release()

func _resolve_paths() -> void:
	var args := OS.get_cmdline_user_args()
	var user_dir := OS.get_user_data_dir().path_join("world_placement")
	if args.has("--scene-smoke"):
		user_dir = OS.get_user_data_dir().path_join("world_scene_smoke")
	elif args.has("--pedestrian-ui-smoke"):
		user_dir = OS.get_user_data_dir().path_join("pedestrian_ui_smoke")
	elif args.has("--road-drag-smoke"):
		user_dir = OS.get_user_data_dir().path_join("world_road_drag_smoke")
	elif args.has("--bulldoze-smoke"):
		user_dir = OS.get_user_data_dir().path_join("world_bulldoze_smoke")
	elif args.has("--resume-smoke"):
		user_dir = OS.get_user_data_dir().path_join("world_resume_smoke")
	elif args.has("--controls-help-smoke"):
		user_dir = OS.get_user_data_dir().path_join("controls_help_smoke")
	elif args.has("--photo-smoke"):
		user_dir = OS.get_user_data_dir().path_join("world_photo_smoke")
	elif args.has("--slot-smoke"):
		user_dir = OS.get_user_data_dir().path_join("world_slots_smoke")
	elif args.has("--autosave-ui-smoke"):
		user_dir = OS.get_user_data_dir().path_join("world_autosave_ui_smoke")
	elif args.has("--autosave-hitch-smoke"):
		user_dir = OS.get_user_data_dir().path_join("world_autosave_hitch_smoke")
	elif args.has("--autosave-dirty-smoke"):
		user_dir = OS.get_user_data_dir().path_join("world_autosave_dirty_smoke")
	elif args.has("--async-save-smoke"):
		user_dir = OS.get_user_data_dir().path_join("world_async_save_smoke")
	elif args.has("--save-as-smoke"):
		user_dir = OS.get_user_data_dir().path_join("world_save_as_smoke")
	elif args.has("--first-hour-smoke"):
		user_dir = OS.get_user_data_dir().path_join("first_hour_smoke")
	elif args.has("--first-hour-service-smoke"):
		user_dir = OS.get_user_data_dir().path_join("first_hour_service_smoke")
	elif args.has("--tutorial-tools-smoke"):
		user_dir = OS.get_user_data_dir().path_join("tutorial_tools_smoke")
	elif args.has("--service-coverage-smoke"):
		user_dir = OS.get_user_data_dir().path_join("world_service_coverage_smoke")
	elif args.has("--camera-presets-smoke"):
		user_dir = OS.get_user_data_dir().path_join("camera_presets_smoke")
	elif args.has("--minimap-smoke"):
		user_dir = OS.get_user_data_dir().path_join("minimap_smoke")
	elif args.has("--traffic-overlay-smoke"):
		user_dir = OS.get_user_data_dir().path_join("world_traffic_overlay_smoke")
	world_root = user_dir
	DirAccess.make_dir_recursive_absolute(user_dir)
	slot_dir = user_dir.path_join(SLOT_DIR)
	DirAccess.make_dir_recursive_absolute(slot_dir)
	if args.has("--camera-presets-smoke"):
		var settings := CameraPresets.settings_path(world_root)
		if FileAccess.file_exists(settings):
			DirAccess.remove_absolute(settings)
	if args.has("--scene-smoke") or args.has("--resume-smoke") \
			or args.has("--pedestrian-ui-smoke") \
			or args.has("--road-drag-smoke") \
			or args.has("--slot-smoke") or args.has("--save-as-smoke") \
			or args.has("--bulldoze-smoke") or args.has("--traffic-overlay-smoke"):
		# Keep the smokes deterministic across local reruns. Save As also owns
		# the name/info sidecars and previews, so clear every slot artefact.
		var stale_names := [
			DEFAULT_BLUEPRINT,
			DEFAULT_SAVE,
			SLOT_FILE_TEMPLATE % 1,
			SLOT_FILE_TEMPLATE % 2,
			SLOT_FILE_TEMPLATE % 3,
		]
		if args.has("--save-as-smoke"):
			for slot in range(1, AppState.SLOT_COUNT + 1):
				stale_names.append(SLOT_META_TEMPLATE % slot)
				stale_names.append(SLOT_INFO_TEMPLATE % slot)
		for name in stale_names:
			for stale in [user_dir.path_join(name), slot_dir.path_join(name)]:
				if FileAccess.file_exists(stale):
					DirAccess.remove_absolute(stale)
		if args.has("--save-as-smoke"):
			for slot in range(1, AppState.SLOT_COUNT + 1):
				var thumb := SaveSlots.thumb_path(user_dir, slot)
				if FileAccess.file_exists(thumb):
					DirAccess.remove_absolute(thumb)
	var slot_arg := _arg_value("--slot")
	if slot_arg != "":
		AppState.set_slot(int(slot_arg))
	selected_slot = AppState.clamp_slot(AppState.selected_slot)
	explicit_save = _arg_value("--world-save") != ""
	save_path = _arg_value("--world-save")
	if save_path == "":
		save_path = slot_path(selected_slot)
	else:
		save_path = _absolute_arg(save_path)
	var save_dir := save_path.get_base_dir()
	if save_dir != "":
		DirAccess.make_dir_recursive_absolute(save_dir)
	blueprint_path = _arg_value("--blueprint")
	if blueprint_path == "":
		blueprint_path = user_dir.path_join(DEFAULT_BLUEPRINT)
	else:
		blueprint_path = _absolute_arg(blueprint_path)
	_library_root = _arg_value("--library-root")
	if _library_root == "":
		_library_root = ProjectSettings.globalize_path(LIBRARY_DIR)
	else:
		_library_root = _absolute_arg(_library_root)

func slot_path(slot: int) -> String:
	return slot_dir.path_join(SLOT_FILE_TEMPLATE % AppState.clamp_slot(slot))


func slot_meta_path(slot: int) -> String:
	return slot_dir.path_join(SLOT_META_TEMPLATE % AppState.clamp_slot(slot))


func slot_info_path(slot: int) -> String:
	return slot_dir.path_join(SLOT_INFO_TEMPLATE % AppState.clamp_slot(slot))


func _legacy_save_path() -> String:
	return world_root.path_join(DEFAULT_SAVE)


func _select_slot(slot: int) -> void:
	selected_slot = AppState.set_slot(slot)
	if first_hour_guide != null:
		first_hour_guide.set_slot(selected_slot)
	if not explicit_save:
		save_path = slot_path(selected_slot)
	_reload_camera_presets()


## Re-read the four stored views for the active slot. Called on load, on a slot
## change, and by the smoke; a missing file leaves every entry empty.
func _reload_camera_presets() -> void:
	if world_root.is_empty():
		camera_presets = [{}, {}, {}, {}]
		return
	camera_presets = CameraPresets.load_all(world_root, selected_slot)


## Save the current Mayor pose into one slot. Overwriting is immediate and
## always confirmed with a short toast; empty slots are just as writable.
func _store_camera_preset(index: int) -> bool:
	if index < 0 or index >= CameraPresets.SLOT_COUNT or mayor_camera == null:
		return false
	if mode != "mayor":
		return false
	var view: Dictionary = mayor_camera.capture_view()
	if not CameraPresets.store(world_root, selected_slot, index, view):
		return false
	_reload_camera_presets()
	var target: Vector3 = view.get("target", Vector3.ZERO)
	_show_campaign_toast(i18n.t("base.ui.camera.view_saved", {
		"view": i18n.format_int(index + 1),
	}), CAMERA_PRESET_TOAST_SECONDS, "info", "system", {
		"x": target.x,
		"y": target.y,
		"z": target.z,
		"radius": 0.0,
	})
	return true


## Recall one stored view. An empty or malformed slot is a strict no-op: no
## camera movement, no toast, no modal. A live recall stops follow and the
## opening fly-in, then eases through `UiMotion` (instant under Reduced motion).
func _recall_camera_preset(index: int) -> bool:
	if index < 0 or index >= CameraPresets.SLOT_COUNT or mayor_camera == null:
		return false
	if mode != "mayor":
		return false
	_reload_camera_presets()
	var view: Dictionary = camera_presets[index]
	if view.is_empty():
		return false
	if campaign_intro_active:
		_cancel_campaign_intro()
	if follow_active:
		_stop_follow()
	var span := UiMotion.camera_duration(CameraPresets.EASE_SECONDS)
	mayor_camera.ease_to_view(view, span)
	# Routine confirmation: only the Verbose level hears a recall, because the
	# camera move is its own feedback. `announce` drops it at Normal/Minimal.
	toast_a11y.announce(
		i18n.t("base.ui.camera.view_recalled", {
			"view": i18n.format_int(index + 1),
		}),
		"info",
		_game_seconds,
		"routine"
	)
	return true


## Keyboard path, through the named actions so a future rebinding surface can
## replace the events. Returns true when the event was consumed.
func _handle_camera_preset_key(event: InputEventKey) -> bool:
	if mode != "mayor" or not event.pressed or event.echo:
		return false
	for index in CameraPresets.SLOT_COUNT:
		# `exact_match` keeps Ctrl+2 from also matching Shift+2.
		if event.is_action_pressed(str(CameraPresets.STORE_ACTIONS[index]), false, true):
			return _store_camera_preset(index)
		if event.is_action_pressed(str(CameraPresets.RECALL_ACTIONS[index]), false, true):
			return _recall_camera_preset(index)
	return false


## Pad chord path. Godot's InputMap cannot express "shoulder + D-pad", so the
## live shoulder state is read here and the D-pad button is dispatched only
## when one is held. A plain D-pad press returns false and stays with the
## existing ghost movement.
func _handle_camera_preset_pad_event(event: InputEvent) -> bool:
	if not (event is InputEventJoypadButton):
		return false
	var button := event as InputEventJoypadButton
	if not button.pressed:
		return false
	var index := CameraPresets.pad_index(button.button_index)
	if index < 0:
		return false
	var store_held := Input.is_joy_button_pressed(button.device, CameraPresets.STORE_MODIFIER)
	var recall_held := Input.is_joy_button_pressed(button.device, CameraPresets.RECALL_MODIFIER)
	# A shoulder used for a preset is a chord, not a heatmap tap. Mark it so
	# the later release does not toggle the overlay as a side effect.
	if store_held:
		_heatmap_shoulder_chord[CameraPresets.STORE_MODIFIER] = true
	if recall_held:
		_heatmap_shoulder_chord[CameraPresets.RECALL_MODIFIER] = true
	return _dispatch_camera_preset_pad(button.button_index, store_held, recall_held)


## Track and act on standalone shoulder taps. Returns true for every shoulder
## event so the same button is never also treated as a build or GUI action.
func _handle_heatmap_pad_event(event: InputEvent) -> bool:
	if not (event is InputEventJoypadButton):
		return false
	var button := event as InputEventJoypadButton
	if button.button_index != HEATMAP_PAD_TOGGLE and button.button_index != HEATMAP_PAD_CYCLE:
		return false
	if button.pressed:
		_heatmap_shoulder_held[button.button_index] = true
		_heatmap_shoulder_chord[button.button_index] = false
		return true
	if not _heatmap_shoulder_held.has(button.button_index):
		return false
	var chord := bool(_heatmap_shoulder_chord.get(button.button_index, false))
	_heatmap_shoulder_held.erase(button.button_index)
	_heatmap_shoulder_chord.erase(button.button_index)
	if chord:
		return true
	_heatmap_pad_tap(button.button_index)
	return true


## Apply one clean shoulder tap. Shared by live input and the headless contract:
## LB toggles the overlay, RB cycles the metric while it is visible.
func _heatmap_pad_tap(button: int) -> bool:
	if button == HEATMAP_PAD_TOGGLE:
		_toggle_heatmap()
		return true
	if button == HEATMAP_PAD_CYCLE:
		if not heatmap_visible:
			return false
		_cycle_heatmap_metric()
		return true
	return false


## Shared dispatcher used by live input and the headless pad contract. Focus
## ownership is irrelevant: `_input` runs before GUI focus routing, so a pad
## recall works while a HUD button owns focus.
func _dispatch_camera_preset_pad(button: int, store_held: bool, recall_held: bool) -> bool:
	if mode != "mayor":
		return false
	var index := CameraPresets.pad_index(button)
	if index < 0:
		return false
	if store_held:
		return _store_camera_preset(index)
	if recall_held:
		return _recall_camera_preset(index)
	return false


func slot_index() -> int:
	for index in range(1, AppState.SLOT_COUNT + 1):
		if save_path == slot_path(index):
			return index
	return 0


func _load_source_path() -> String:
	if explicit_save:
		return save_path
	if selected_slot == 1 and not FileAccess.file_exists(save_path):
		var legacy := _legacy_save_path()
		if FileAccess.file_exists(legacy):
			return legacy
	return save_path


func _arg_value(name: String) -> String:
	var args := OS.get_cmdline_user_args()
	for index in range(args.size()):
		if args[index] == name and index + 1 < args.size():
			return args[index + 1]
		var prefix := name + "="
		if args[index].begins_with(prefix):
			return args[index].substr(prefix.length())
	return ""

func _absolute_arg(value: String) -> String:
	if value.begins_with("res://") or value.begins_with("user://"):
		return ProjectSettings.globalize_path(value)
	return value

## Orbit distance the weather layer uses to hide itself when zoomed out. The
## Mayor rig stores the orbit distance directly; the Architect fly camera has
## no orbit, so its absolute height is the proxy. Unknown rigs stay visible.
func _weather_camera_distance() -> float:
	if mode == "mayor" and mayor_camera != null:
		return float(mayor_camera.distance)
	if architect_camera != null:
		return maxf(0.0, absf(float(architect_camera.global_position.y)))
	return 0.0


## One cheap visual update: follow the camera, pick the deterministic forecast
## for the current simulated day, and honour the persisted toggle. `frozen`
## is the D-021 design freeze, which stops the live particles without changing
## the chosen weather. The HUD forecast line reads the same day and toggle, so
## the two can never disagree.
func _update_weather(frozen: bool) -> void:
	if weather == null:
		return
	var visuals_enabled := MenuSettings.ensure_weather_visuals_loaded()
	weather.update(
		_game_seconds,
		camera,
		_weather_camera_distance(),
		visuals_enabled,
		frozen
	)
	if weather_forecast != null:
		weather_forecast.refresh(
			Weather.day_for(_game_seconds), SEED, visuals_enabled,
			weather_effect_text
		)


## One localized line naming the active weather effect, e.g.
## `Rain: build 75%` or `Winter: heating 135%`. Neutral days and a disabled
## toggle say so explicitly, so the HUD never implies an effect that is off.
func _weather_effect_text(construction: Dictionary) -> String:
	if not bool(construction.get("weather_enabled", false)):
		return i18n.t("base.ui.weather.effect_off")
	var condition := str(construction.get("weather_condition", "clear"))
	var season := str(construction.get("weather_season", "spring"))
	var speed := float(construction.get("weather_build_speed", 1.0))
	var heating := float(construction.get("weather_heating_demand", 1.0))
	var parts: Array[String] = []
	if speed < 0.999:
		parts.append(i18n.t("base.ui.weather.effect_build", {
			"condition": i18n.t("base.ui.weather." + condition),
			"speed": i18n.format_int(roundi(speed * 100.0)),
		}))
	if heating > 1.001:
		parts.append(i18n.t("base.ui.weather.effect_heating", {
			"season": i18n.t("base.ui.weather." + season),
			"heating": i18n.format_int(roundi(heating * 100.0)),
		}))
	if parts.is_empty():
		return i18n.t("base.ui.weather.effect_clear")
	return " · ".join(parts)


func _setup_world() -> void:
	streamer = TerrainStreamer.new()
	streamer.seed = SEED
	streamer.view_radius = 1
	streamer.keep_radius = 2
	streamer.builds_per_frame = 2
	streamer.core = core
	add_child(streamer)

	mayor_camera = MayorCamera.new()
	add_child(mayor_camera)
	mayor_camera.set_reduced_motion(MenuSettings.ensure_reduced_motion_loaded())
	mayor_camera.focus(Vector3(FIXTURE_X, 41.0, FIXTURE_Z), 90.0)
	mayor_camera.current = true
	camera = mayor_camera

	architect_camera = EditorCamera.new()
	architect_camera.position = Vector3(FIXTURE_X, 43.0, FIXTURE_Z + 12.0)
	architect_camera.far = 1500.0
	architect_camera.move_speed_mps = 8.0
	add_child(architect_camera)
	architect_camera.look_at(Vector3(FIXTURE_X, 42.0, FIXTURE_Z))
	architect_camera.sync_look_from_rotation()
	architect_camera.current = false
	streamer.bind_camera(camera)

	var light := DirectionalLight3D.new()
	light.name = "SunMoon"
	light.shadow_enabled = true
	add_child(light)
	day_night_light = light

	var world_environment := WorldEnvironment.new()
	world_environment.name = "Sky"
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.55, 0.72, 0.9)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.75, 0.8, 0.9)
	environment.ambient_light_energy = 0.55
	world_environment.environment = environment
	add_child(world_environment)
	day_night_environment = environment
	day_night = DayNight.new()
	day_night.setup(day_night_light, day_night_environment)
	# Honour [gameplay] day_night at load; Off pins noon from the first frame.
	day_night.apply(
		_game_seconds, MenuSettings.ensure_day_night_loaded(), true
	)

	# Visual-only rain/snow, deterministic from the simulated day and SEED.
	# It owns its meshes and materials, so no asset or import step is needed.
	weather = Weather.new()
	weather.name = "Weather"
	add_child(weather)
	weather.setup(SEED)
	weather.update(
		_game_seconds,
		camera,
		_weather_camera_distance(),
		MenuSettings.ensure_weather_visuals_loaded(),
		time_paused
	)

	# Presentation-only warm windows on completed buildings. The overlay is a
	# world node (not a HUD/photo-hidden item), so photo-mode filters still
	# render it and tint it with the rest of the frame.
	night_lights = NightLights.new()
	night_lights.name = "NightLights"
	add_child(night_lights)
	night_lights.bind(core)
	_refresh_night_lights()

	placed_root = Node3D.new()
	placed_root.name = "Placed"
	add_child(placed_root)

	# Procedural phase overlay for sites under construction. It is a sibling of
	# `Placed`, reads only bridge state, and never touches the placement meshes.
	construction_visual_root = ConstructionVisuals.new()
	construction_visual_root.name = "ConstructionVisuals"
	add_child(construction_visual_root)

	# Read-only condition wear overlay for completed buildings. It is a sibling
	# of `Placed`, never edits placement meshes/materials, and adds no draw call
	# for pristine buildings. Photo mode keeps world presentation visible.
	condition_visual_root = ConditionVisuals.new()
	condition_visual_root.name = "ConditionVisuals"
	add_child(condition_visual_root)
	condition_visual_root.bind(core)
	condition_visual_root.bind_camera(camera if camera != null else mayor_camera)
	_refresh_condition_overlay()

	# Procedural banner/beacon markers for upcoming and active city events.
	# Dedicated parent so a save/load rebuild never touches placement meshes.
	event_markers_root = EventMarkers.new()
	event_markers_root.name = "EventMarkers"
	add_child(event_markers_root)
	event_markers_root.bind(core, SEED)
	event_markers = event_markers_root

func _setup_ui() -> void:
	var layer := CanvasLayer.new()
	ui_layer = layer
	add_child(layer)
	var panel := PanelContainer.new()
	hud_panel = panel
	panel.position = Vector2(16.0, 16.0)
	panel.custom_minimum_size = Vector2(620.0, 0.0)
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = ContrastAudit.HUD_PANEL_BG
	panel.add_theme_stylebox_override("panel", panel_style)
	layer.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	panel.add_child(box)
	hud = Label.new()
	hud.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hud.add_theme_color_override("font_color", ContrastAudit.HUD_TEXT_COLOR)
	box.add_child(hud)
	status_label = Label.new()
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.add_theme_color_override("font_color", ContrastAudit.HUD_TEXT_COLOR)
	box.add_child(status_label)
	# Compact "next 3 days" forecast, directly under the status lines. It reads
	# the same deterministic schedule as the rain/snow layer and hides itself
	# when `[gameplay] weather_visuals` is off.
	weather_forecast = WeatherForecast.new()
	box.add_child(weather_forecast)
	weather_forecast.configure(i18n)
	weather_forecast.refresh(
		Weather.day_for(_game_seconds),
		SEED,
		MenuSettings.ensure_weather_visuals_loaded()
	)
	_save_status_label = Label.new()
	_save_status_label.name = "SaveStatus"
	_save_status_label.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_save_status_label.position = Vector2(-280.0, -42.0)
	_save_status_label.custom_minimum_size = Vector2(260.0, 0.0)
	_save_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_save_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_save_status_label.visible = false
	layer.add_child(_save_status_label)
	modal_label = Label.new()
	modal_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	modal_label.add_theme_color_override("font_color", Color(1.0, 0.55, 0.35))
	modal_label.visible = false
	box.add_child(modal_label)

	# Bulldoze readout (docs/02 §demolition). Kept in the existing HUD panel so
	# the name/refund is always near the status line, and mirrored onto the
	# button's accessibility name for screen readers.
	bulldoze_label = Label.new()
	bulldoze_label.name = "BulldozeReadout"
	bulldoze_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bulldoze_label.add_theme_color_override("font_color", Color(1.0, 0.62, 0.5))
	bulldoze_label.visible = false
	box.add_child(bulldoze_label)

	# Focusable HUD button, adjacent to the pad build strip. It shares the same
	# additive input path: clicking it toggles the mode and never places.
	bulldoze_button = Button.new()
	bulldoze_button.name = "BulldozeButton"
	bulldoze_button.text = i18n.t("base.ui.world.bulldoze")
	bulldoze_button.focus_mode = Control.FOCUS_ALL
	bulldoze_button.mouse_filter = Control.MOUSE_FILTER_STOP
	bulldoze_button.anchor_left = 0.5
	bulldoze_button.anchor_right = 0.5
	bulldoze_button.anchor_top = 1.0
	bulldoze_button.anchor_bottom = 1.0
	bulldoze_button.offset_left = 428.0
	bulldoze_button.offset_right = 572.0
	bulldoze_button.offset_top = -54.0
	bulldoze_button.offset_bottom = -14.0
	bulldoze_button.add_theme_font_size_override("font_size", 14)
	bulldoze_button.add_theme_color_override("font_color", Color(0.95, 0.72, 0.66))
	var bulldoze_ring := StyleBoxFlat.new()
	bulldoze_ring.bg_color = Color(0.12, 0.06, 0.07, 0.86)
	bulldoze_ring.border_color = Color(0.98, 0.35, 0.28, 0.85)
	bulldoze_ring.set_border_width_all(2)
	bulldoze_ring.set_corner_radius_all(8)
	bulldoze_button.add_theme_stylebox_override("focus", bulldoze_ring)
	bulldoze_button.accessibility_name = i18n.t("base.ui.world.bulldoze_a11y")
	bulldoze_button.accessibility_description = i18n.t("base.ui.world.bulldoze_desc")
	bulldoze_button.pressed.connect(_toggle_bulldoze_mode)
	layer.add_child(bulldoze_button)

	campaign_panel = CampaignPanel.new()
	campaign_panel.name = "CampaignPanel"
	campaign_panel.anchor_left = 0.5
	campaign_panel.anchor_right = 0.5
	campaign_panel.offset_left = -180.0
	campaign_panel.offset_right = 180.0
	campaign_panel.offset_top = 16.0
	campaign_panel.configure(i18n)
	layer.add_child(campaign_panel)

	# Transient objective feedback sits directly under the panel. It never
	# receives input or focus: it is a passive status line, not a control.
	campaign_toast = Label.new()
	campaign_toast.name = "CampaignToast"
	campaign_toast.anchor_left = 0.5
	campaign_toast.anchor_right = 0.5
	campaign_toast.offset_left = -240.0
	campaign_toast.offset_right = 240.0
	campaign_toast.offset_top = 260.0
	campaign_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	campaign_toast.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	campaign_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	campaign_toast.focus_mode = Control.FOCUS_NONE
	campaign_toast.visible = false
	campaign_toast.add_theme_color_override("font_color", Color(0.98, 0.88, 0.55))
	campaign_toast.add_theme_constant_override("outline_size", 4)
	campaign_toast.add_theme_color_override("font_outline_color", Color(0.05, 0.07, 0.1, 0.9))
	layer.add_child(campaign_toast)

	# Dedicated screen-reader live region for the same toasts (docs/102). It is
	# a zero-alpha, 1x1 proxy outside the focus order and pointer input, so it
	# announces without drawing and never moves a screenshot or bench checksum.
	campaign_toast_a11y = _make_a11y_proxy("CampaignToastA11y")
	campaign_toast_a11y.accessibility_name = i18n.t(
		"base.ui.notifications.a11y.live", "Notification announcements"
	)
	campaign_toast_a11y.accessibility_description = i18n.t(
		"base.ui.notifications.a11y.live_hint", "Transient game notifications"
	)
	layer.add_child(campaign_toast_a11y)
	# The first-hour guide is a compact top-right card, not a modal: its root
	# passes pointer input through and it never pauses the tree. The world owns
	# the live state; the card only renders and detects step edges.
	first_hour_guide = FirstHourGuide.new()
	first_hour_guide.name = "FirstHourGuide"
	first_hour_guide.configure(i18n)
	first_hour_guide.step_completed.connect(_on_first_hour_step_completed)
	first_hour_guide.guide_completed.connect(_on_first_hour_completed)
	first_hour_guide.show_me_requested.connect(_on_first_hour_show_me)
	first_hour_guide.reset_requested.connect(_on_first_hour_reset)
	layer.add_child(first_hour_guide)
	first_hour_guide.set_slot(AppState.selected_slot)
	building_detail = BuildingDetail.new()
	building_detail.name = "BuildingDetail"
	building_detail.configure(i18n)
	building_detail.repair_requested.connect(_on_building_repair_requested)
	building_detail.upgrade_requested.connect(_on_building_upgrade_requested)
	layer.add_child(building_detail)
	citizen_detail = CitizenDetail.new()
	citizen_detail.name = "CitizenDetail"
	citizen_detail.configure(i18n)
	citizen_detail.focus_requested.connect(_on_citizen_focus_requested)
	layer.add_child(citizen_detail)

	dashboard_panel = PanelContainer.new()
	dashboard_panel.name = "Dashboard"
	dashboard_panel.anchor_left = 1.0
	dashboard_panel.anchor_right = 1.0
	dashboard_panel.anchor_top = 0.0
	dashboard_panel.anchor_bottom = 1.0
	dashboard_panel.offset_left = -470.0
	dashboard_panel.offset_right = -16.0
	dashboard_panel.offset_top = 16.0
	dashboard_panel.offset_bottom = -16.0
	dashboard_panel.visible = false
	layer.add_child(dashboard_panel)
	var dashboard_box := VBoxContainer.new()
	dashboard_box.add_theme_constant_override("separation", 6)
	dashboard_panel.add_child(dashboard_box)
	dashboard_title = Label.new()
	dashboard_title.text = i18n.t("base.ui.dashboard.title")
	dashboard_title.add_theme_font_size_override("font_size", 20)
	dashboard_box.add_child(dashboard_title)
	demand_panel = DemandPanel.new()
	demand_panel.name = "DemandPanel"
	demand_panel.configure(i18n)
	demand_panel.hints_toggle_requested.connect(_toggle_demand_hints)
	dashboard_box.add_child(demand_panel)
	dashboard_text = RichTextLabel.new()
	dashboard_text.name = "DashboardText"
	dashboard_text.bbcode_enabled = true
	dashboard_text.fit_content = false
	dashboard_text.scroll_active = true
	dashboard_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dashboard_text.custom_minimum_size = Vector2(0.0, 420.0)
	dashboard_box.add_child(dashboard_text)
	zone_mix_panel = ZoneMixPanel.new()
	zone_mix_panel.name = "ZoneMixPanel"
	zone_mix_panel.configure(i18n)
	dashboard_box.add_child(zone_mix_panel)
	district_budget_panel = DistrictBudgetPanel.new()
	district_budget_panel.name = "DistrictBudgetPanel"
	district_budget_panel.configure(i18n)
	dashboard_box.add_child(district_budget_panel)
	_setup_dashboard_policy_row(dashboard_box)
	budget_panel = BudgetBreakdown.new()
	budget_panel.name = "BudgetBreakdown"
	budget_panel.configure(i18n)
	dashboard_box.add_child(budget_panel)
	zone_growth_panel = ZoneGrowthPanel.new()
	zone_growth_panel.name = "ZoneGrowthPanel"
	zone_growth_panel.configure(i18n)
	zone_growth_panel.grow_requested.connect(_on_zone_growth_requested)
	dashboard_box.add_child(zone_growth_panel)
	maintenance_panel = MaintenancePanel.new()
	maintenance_panel.name = "MaintenancePanel"
	maintenance_panel.configure(i18n)
	maintenance_panel.repair_all_requested.connect(_on_repair_all_requested)
	dashboard_box.add_child(maintenance_panel)
	advisor_panel = AdvisorPanel.new()
	advisor_panel.name = "AdvisorPanel"
	advisor_panel.configure(i18n)
	advisor_panel.action_requested.connect(_on_advisor_action_requested)
	dashboard_box.add_child(advisor_panel)
	dashboard_hint = Label.new()
	dashboard_hint.text = i18n.t("base.ui.dashboard.close_hint")
	dashboard_hint.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))
	dashboard_box.add_child(dashboard_hint)
	dashboard_policy_hint = Label.new()
	dashboard_policy_hint.text = i18n.t("base.ui.dashboard.policy_hint")
	dashboard_policy_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	dashboard_policy_hint.add_theme_color_override("font_color", Color(0.62, 0.78, 0.66))
	dashboard_box.add_child(dashboard_policy_hint)
	# Accessibility proxies. Copied text only: the visible labels above stay the
	# single source of truth, and these labels never draw or receive input.
	dashboard_settlement_a11y_list = _make_a11y_proxy("dashboard_settlement_a11y_list")
	dashboard_box.add_child(dashboard_settlement_a11y_list)
	dashboard_settlement_a11y_detail = _make_a11y_proxy("dashboard_settlement_a11y_detail")
	dashboard_box.add_child(dashboard_settlement_a11y_detail)
	dashboard_settlement_a11y_status = _make_a11y_proxy("dashboard_settlement_a11y_status")
	dashboard_box.add_child(dashboard_settlement_a11y_status)

	# Shift+R rename overlay. Small centered panel on the HUD layer with a
	# title, a prefilled single-line field, and the Enter/Esc hint. It is
	# hidden until an owned settlement is selected and the key is pressed.
	settlement_rename_panel = PanelContainer.new()
	settlement_rename_panel.name = "SettlementRename"
	settlement_rename_panel.anchor_left = 0.5
	settlement_rename_panel.anchor_right = 0.5
	settlement_rename_panel.anchor_top = 0.5
	settlement_rename_panel.anchor_bottom = 0.5
	settlement_rename_panel.offset_left = -220.0
	settlement_rename_panel.offset_right = 220.0
	settlement_rename_panel.offset_top = -80.0
	settlement_rename_panel.offset_bottom = 80.0
	settlement_rename_panel.visible = false
	layer.add_child(settlement_rename_panel)
	var rename_box := VBoxContainer.new()
	rename_box.add_theme_constant_override("separation", 6)
	settlement_rename_panel.add_child(rename_box)
	settlement_rename_title = Label.new()
	settlement_rename_title.name = "SettlementRenameTitle"
	settlement_rename_title.add_theme_font_size_override("font_size", 16)
	rename_box.add_child(settlement_rename_title)
	settlement_rename_input = LineEdit.new()
	settlement_rename_input.name = "SettlementRenameInput"
	settlement_rename_input.custom_minimum_size = Vector2(400.0, 0.0)
	settlement_rename_input.text_submitted.connect(_on_settlement_rename_submitted)
	settlement_rename_input.gui_input.connect(_on_settlement_rename_gui_input)
	rename_box.add_child(settlement_rename_input)
	settlement_rename_hint = Label.new()
	settlement_rename_hint.name = "SettlementRenameHint"
	settlement_rename_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	settlement_rename_hint.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))
	rename_box.add_child(settlement_rename_hint)

	citizen_panel = PanelContainer.new()
	citizen_panel.name = "CitizenPanel"
	citizen_panel.anchor_left = 0.0
	citizen_panel.anchor_right = 0.0
	citizen_panel.anchor_top = 1.0
	citizen_panel.anchor_bottom = 1.0
	citizen_panel.offset_left = 16.0
	citizen_panel.offset_right = 436.0
	citizen_panel.offset_top = -320.0
	citizen_panel.offset_bottom = -16.0
	citizen_panel.visible = false
	layer.add_child(citizen_panel)
	citizen_text = RichTextLabel.new()
	citizen_text.name = "CitizenText"
	citizen_text.bbcode_enabled = true
	citizen_text.fit_content = false
	citizen_text.scroll_active = true
	citizen_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	citizen_text.custom_minimum_size = Vector2(380.0, 280.0)
	citizen_panel.add_child(citizen_text)

	_setup_build_pad(layer)
	_setup_stamp_ui(layer)
	_setup_stalled_ui(layer)
	_setup_bus_ui(layer)
	_setup_bus_markers(layer)
	_setup_building_move(layer)
	_setup_terraform(layer)
	_setup_pedestrian(layer)
	_setup_library_picker(layer)

	pause_menu = PauseMenuScene.instantiate()
	pause_menu.name = "PauseMenu"
	add_child(pause_menu)
	pause_menu.configure(
		i18n,
		_pause_save_now,
		"res://main_menu.tscn",
		Callable(),
		Callable(self, "_pause_save_to_slot"),
		Callable(self, "_pause_restart_city"),
		Callable(self, "_pause_save_as"),
		Callable(self, "_pause_slot_states"),
		Callable(),
		Callable(self, "_pause_world_dirty"),
		toast_center,
		Callable(self, "_simulated_now"),
		Callable(self, "_pause_report_context"),
		Callable(self, "focus_notification"),
		Callable(self, "_pause_reload_content"),
		Callable(self, "_pause_new_city")
	)

	# Above the HUD (85) and below the pause overlay (90): a read-only
	# reference never outlives a pause or changes the simulation.
	controls_help = ControlsHelpScene.instantiate()
	controls_help.name = "ControlsHelp"
	add_child(controls_help)
	controls_help.configure(i18n)

	perf_hud = PerfHudScene.instantiate()
	perf_hud.name = "PerfHud"
	add_child(perf_hud)
	perf_hud.configure(self)
	_setup_events_panel(layer)
	_setup_achievements(layer)
	_setup_land_value_panel(layer)
	_setup_build_catalog(layer)
	_setup_research_ui(layer)
	_setup_district_policy_panel(layer)
	_setup_photo_mode()
	_setup_data_table()




	# Visible D-021 time controls. Bottom centre, above the pad build strip and
	# clear of the left citizen panel and right dashboard. It never grabs focus
	# on its own; the pad can move focus here with Back (see `_input`).
	time_controls = TimeControlsScene.instantiate()
	time_controls.name = "TimeControls"
	time_controls.anchor_left = 0.5
	time_controls.anchor_right = 0.5
	time_controls.anchor_top = 1.0
	time_controls.anchor_bottom = 1.0
	time_controls.offset_left = -300.0
	time_controls.offset_right = 300.0
	time_controls.offset_top = -122.0
	time_controls.offset_bottom = -58.0
	layer.add_child(time_controls)
	time_controls.configure(i18n)
	time_controls.pause_requested.connect(_on_time_pause_requested)
	time_controls.rate_requested.connect(_on_time_rate_requested)
	time_controls.vote_requested.connect(_on_time_vote_requested)


## Photo mode owns its own CanvasLayer and a11y live region (docs/102 §4). The
## world supplies the surfaces to hide and the screenshot hook; the module
## records each visibility flag on entry so exit restores exactly that state.
func _setup_photo_mode() -> void:
	photo_mode = PhotoMode.new()
	photo_mode.setup(
		self,
		i18n,
		_photo_hud_items(),
		[],
		[campaign_toast],
		perf_hud,
		day_night_environment
	)
	photo_mode.set_lens_camera(mayor_camera)
	photo_mode.set_time_controller(day_night)
	# Gallery: local thumbnails only, on its own layer above photo mode. It is
	# created here so the world owns its lifetime and closes it on exit.
	photo_gallery = PhotoGallery.new()
	photo_gallery.setup(self, i18n, PhotoMode.SCREENSHOT_DIR)


## Read-only overlay data table (Ctrl+T). Built once; it reads the same state
## dictionaries the overlays and dashboard already receive.
func _setup_data_table() -> void:
	data_table = DataTablePanel.new()
	data_table.setup(self, i18n)
	data_table.closed.connect(_on_data_table_closed)


func _on_data_table_closed() -> void:
	_set_cameras_frozen(false)
	if not (photo_mode != null and photo_mode.is_active()):
		_ensure_focus_owner(_build_pad)


## Focusable F1 dashboard row for the containing district policy's zone rates
## and service funding. Enter/click or `Shift+D` opens the focused editor.
func _setup_dashboard_policy_row(dashboard_box: VBoxContainer) -> void:
	dashboard_policy_box = VBoxContainer.new()
	dashboard_policy_box.name = "DashboardPolicyRow"
	dashboard_policy_box.add_theme_constant_override("separation", 0)
	dashboard_box.add_child(dashboard_policy_box)
	dashboard_policy_button = Button.new()
	dashboard_policy_button.name = "DashboardPolicyRates"
	dashboard_policy_button.focus_mode = Control.FOCUS_ALL
	dashboard_policy_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	dashboard_policy_button.custom_minimum_size = Vector2(0.0, 26.0)
	dashboard_policy_button.add_theme_font_size_override("font_size", 13)
	dashboard_policy_button.add_theme_color_override("font_color", Color(0.88, 0.91, 0.95))
	dashboard_policy_button.add_theme_color_override("font_focus_color", Color(0.88, 0.91, 0.95))
	dashboard_policy_button.add_theme_color_override("font_hover_color", Color(0.88, 0.91, 0.95))
	dashboard_policy_button.add_theme_color_override("font_pressed_color", Color(0.88, 0.91, 0.95))
	dashboard_policy_button.add_theme_stylebox_override("normal", _dashboard_policy_style(Color(0.0, 0.0, 0.0, 0.0), Color(0.0, 0.0, 0.0, 0.0)))
	dashboard_policy_button.add_theme_stylebox_override("hover", _dashboard_policy_style(Color(0.12, 0.15, 0.19, 0.6), Color(0.35, 0.42, 0.5)))
	dashboard_policy_button.add_theme_stylebox_override("pressed", _dashboard_policy_style(Color(0.08, 0.1, 0.14, 0.8), Color(0.98, 0.78, 0.25, 0.7)))
	dashboard_policy_button.add_theme_stylebox_override("focus", _dashboard_policy_focus_ring())
	dashboard_policy_button.pressed.connect(_on_dashboard_policy_row_pressed)
	dashboard_policy_box.add_child(dashboard_policy_button)
	dashboard_policy_detail = Label.new()
	dashboard_policy_detail.name = "DashboardPolicyRatesDetail"
	dashboard_policy_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	dashboard_policy_detail.add_theme_font_size_override("font_size", 12)
	dashboard_policy_detail.add_theme_color_override("font_color", Color(0.66, 0.71, 0.78))
	dashboard_policy_detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dashboard_policy_detail.focus_mode = Control.FOCUS_NONE
	dashboard_policy_box.add_child(dashboard_policy_detail)


func _dashboard_policy_style(bg: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(5)
	style.content_margin_left = 8.0
	style.content_margin_right = 8.0
	style.content_margin_top = 3.0
	style.content_margin_bottom = 3.0
	return style


func _dashboard_policy_focus_ring() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = Color(0.08, 0.1, 0.14, 0.86)
	ring.border_color = Color(0.98, 0.78, 0.25, 0.9)
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	return ring


func _focus_dashboard_policy_row() -> bool:
	if dashboard_policy_button == null or not dashboard_policy_button.is_inside_tree() \
			or not dashboard_policy_button.is_visible_in_tree():
		return false
	dashboard_policy_button.grab_focus()
	return dashboard_policy_button.has_focus()


func _setup_district_policy_panel(layer: CanvasLayer) -> void:
	district_policy_panel = DistrictPolicyPanel.new()
	district_policy_panel.name = "DistrictPolicyPanel"
	layer.add_child(district_policy_panel)
	district_policy_panel.configure(i18n)
	district_policy_panel.confirm_requested.connect(_on_district_policy_confirm_requested)
	district_policy_panel.closed.connect(_on_district_policy_panel_closed)


## City events calendar (Ctrl+E). The panel is presentation and emits
## schedule/cancel requests; the world owns every bridge call and save/load.
func _setup_events_panel(layer: CanvasLayer) -> void:
	events_panel = EventsPanel.new()
	events_panel.name = "EventsPanel"
	layer.add_child(events_panel)
	events_panel.configure(i18n)
	events_panel.closed.connect(_on_events_panel_closed)
	events_panel.schedule_requested.connect(_on_events_schedule_requested)
	events_panel.cancel_requested.connect(_on_events_cancel_requested)
	events_countdown_a11y = _make_a11y_proxy("EventsCountdownA11y")
	events_countdown_a11y.accessibility_live = A11Y_LIVE_POLITE
	events_countdown_a11y.accessibility_name = i18n.t(
		"base.ui.events.countdown_a11y_name"
	)
	events_countdown_a11y.accessibility_description = _a11y_clip(
		events_countdown_line()
	)
	layer.add_child(events_countdown_a11y)
	_refresh_events_state(true)


func _on_events_panel_closed() -> void:
	_set_cameras_frozen(false)
	if not (photo_mode != null and photo_mode.is_active()):
		_ensure_focus_owner(_build_pad)


func _toggle_events_panel() -> bool:
	if events_panel == null:
		return false
	if events_panel.is_open():
		return _close_events_panel()
	return _open_events_panel()


func _open_events_panel() -> bool:
	if events_panel == null:
		return false
	if events_panel.is_open():
		return true
	if photo_mode != null and photo_mode.is_active():
		return false
	if data_table != null and data_table.is_open():
		data_table.close()
	if photo_gallery != null and photo_gallery.is_open():
		photo_gallery.close()
	_refresh_events_state()
	if not events_panel.open(_events_panel_state()):
		return false
	_set_cameras_frozen(true)
	return true


func _close_events_panel() -> bool:
	if events_panel == null or not events_panel.is_open():
		return false
	return events_panel.close()


func _on_events_schedule_requested(kind: String) -> void:
	if core == null or events_panel == null:
		return
	var result: Dictionary = core.event_schedule(SEED, kind)
	if bool(result.get("ok", false)):
		_apply_events_state(result)
		events_panel.announce_scheduled(kind, result)
	else:
		var code := str(result.get("error_code", result.get("error", "event_failed")))
		events_panel.announce_failure(code)
		_refresh_events_state()
	_update_hud()


func _on_events_cancel_requested(id: int) -> void:
	if core == null or events_panel == null:
		return
	var kind := ""
	var start_day := 0
	for row in events_state_cache.get("upcoming", []):
		if row is Dictionary and int(row.get("id", -1)) == id:
			kind = str(row.get("kind", ""))
			start_day = int(row.get("start_day", 0))
			break
	var result: Dictionary = core.event_cancel(SEED, id)
	if bool(result.get("ok", false)):
		_apply_events_state(result)
		events_panel.announce_cancelled(kind, start_day, result)
	else:
		var code := str(result.get("error_code", result.get("error", "event_failed")))
		events_panel.announce_failure(code)
		_refresh_events_state()
	_update_hud()


## Count one named refresh for the headless UI perf guard (calls only).
func _count_refresh(name: String) -> void:
	_refresh_counts[name] = int(_refresh_counts.get(name, 0)) + 1


## Read-only accessor for `_refresh_counts`; used by `ui_perf_smoke.gd`.
func refresh_count(name: String) -> int:
	return int(_refresh_counts.get(name, 0))


## Poll the read-only calendar projection (1 Hz). The bridge owns the store;
## this only mirrors it for the HUD, panel, and change toasts.
func _refresh_events_state(seed_only := false) -> Dictionary:
	_count_refresh("events")
	if core == null:
		return {}
	var state: Dictionary = core.events_state()
	if state.is_empty():
		return events_state_cache
	_apply_events_state(state, seed_only)
	return events_state_cache


func _apply_events_state(state: Dictionary, seed_only := false) -> void:
	if state.is_empty():
		return
	var previous_checksum := str(events_state_cache.get("checksum", ""))
	var previous_active := _events_active_ids.duplicate()
	events_state_cache = state.duplicate(true)
	var active_ids := {}
	for row in state.get("active", []):
		if row is Dictionary:
			var id := int(row.get("id", -1))
			if id >= 0:
				active_ids[id] = (row as Dictionary).duplicate(true)
	if seed_only:
		for id in active_ids.keys():
			_events_started_announced[id] = true
	else:
		for id in active_ids.keys():
			if previous_active.has(id) or _events_started_announced.has(id):
				continue
			_events_started_announced[id] = true
			var row: Dictionary = active_ids[id]
			var kind := str(row.get("kind", ""))
			var text: String = i18n.t("base.ui.events.toast_started", {
				"kind": _events_kind_name(kind),
				"day": _event_day_text(row),
			})
			_show_campaign_toast(
				text, CAMPAIGN_TOAST_SECONDS, "info", "citizens"
			)
	_events_active_ids = active_ids
	_sync_event_markers()
	if events_panel != null:
		events_panel.refresh(_events_panel_state())
	if seed_only or str(state.get("checksum", "")) != previous_checksum:
		hud_dirty = true


func _events_panel_state() -> Dictionary:
	var state: Dictionary = events_state_cache.duplicate(true)
	state["completed"] = _events_completed_history.duplicate(true)
	return state


## One game day per 60 simulated seconds, matching the lifecycle clock.
func _advance_events_clock(seconds: float) -> int:
	if core == null or seconds <= 0.0 or not is_finite(seconds):
		return 0
	if not bool(events_state_cache.get("open", false)):
		events_clock_accum = 0.0
		return 0
	events_clock_accum += seconds
	var ticks := 0
	while events_clock_accum >= LIFECYCLE_SECONDS_PER_DAY and ticks < 32:
		events_clock_accum -= LIFECYCLE_SECONDS_PER_DAY
		_tick_events_day()
		ticks += 1
	return ticks


func _tick_events_day() -> Dictionary:
	if core == null:
		return {}
	var result: Dictionary = core.events_tick(SEED)
	if not bool(result.get("ok", false)):
		return result
	if not bool(result.get("open", false)):
		_apply_events_state(result)
		return result
	var completed_rows: Array = result.get("completed", [])
	for row in completed_rows:
		if not (row is Dictionary):
			continue
		var entry: Dictionary = (row as Dictionary).duplicate(true)
		_events_completed_history.append(entry)
		var kind := str(entry.get("kind", ""))
		_show_campaign_toast(
			i18n.t("base.ui.events.toast_finished", {
				"kind": _events_kind_name(kind),
			}),
			CAMPAIGN_TOAST_SECONDS,
			"info",
			"citizens"
		)
	while _events_completed_history.size() > 32:
		_events_completed_history.pop_front()
	_apply_events_state(result)
	var delta := float(result.get("happiness_delta", 0.0))
	if events_panel != null and (delta > 0.0 or not completed_rows.is_empty()):
		events_panel.announce_tick(result)
	return result


func _reset_events_state() -> void:
	_events_completed_history.clear()
	_events_started_announced.clear()
	_events_active_ids.clear()
	events_clock_accum = 0.0
	events_refresh_accum = 0.0
	events_state_cache = {}
	if event_markers != null:
		event_markers.clear()


func _events_kind_name(kind: String) -> String:
	return str(i18n.t("base.ui.events.kind.%s" % kind))


func _event_day_text(row: Dictionary) -> String:
	var start_day := int(row.get("start_day", 0))
	var end_day := int(row.get("end_day", start_day + 1))
	var last_day := maxi(start_day, end_day - 1)
	if last_day <= start_day:
		return i18n.t("base.ui.events.day_single", {
			"day": i18n.format_int(start_day),
		})
	return i18n.t("base.ui.events.day_range", {
		"start": i18n.format_int(start_day),
		"last": i18n.format_int(last_day),
	})


## Compact HUD line: names the active event with its day range, otherwise the
## upcoming count or `none`. Read-only; derived from the cached calendar.
func events_hud_line() -> String:
	var state := events_state_cache
	if state.is_empty() or not bool(state.get("open", false)):
		return i18n.t("base.ui.events.hud_none")
	var active_event := str(state.get("active_event", ""))
	if active_event != "":
		var row: Dictionary = {}
		var active_id := int(state.get("active_event_id", 0))
		for candidate in state.get("active", []):
			if candidate is Dictionary and int(candidate.get("id", 0)) == active_id:
				row = candidate
				break
		if row.is_empty() and state.get("active", []) is Array \
				and not (state.get("active", []) as Array).is_empty():
			var first = (state.get("active", []) as Array)[0]
			if first is Dictionary:
				row = first
		var day_text: String = _event_day_text(row) if not row.is_empty() \
			else i18n.t("base.ui.events.day_single", {
				"day": i18n.format_int(int(state.get("day", 0))),
			})
		return i18n.t("base.ui.events.hud_active", {
			"kind": _events_kind_name(active_event),
			"day": day_text,
		})
	var upcoming = state.get("upcoming", [])
	var count: int = (upcoming as Array).size() if upcoming is Array else 0
	if count > 0:
		return i18n.t("base.ui.events.hud_upcoming", {
			"count": i18n.format_int(count),
		})
	return i18n.t("base.ui.events.hud_none")


## Countdown HUD line: upcoming "next event in N days" or active
## "name · N days left". Read-only; derived from the same cached calendar the
## calendar panel and 1 Hz refresh use.
func events_countdown_line() -> String:
	var state := events_state_cache
	if state.is_empty() or not bool(state.get("open", false)):
		return i18n.t("base.ui.events.countdown_none")
	var day := int(state.get("day", 0))
	var active_list = state.get("active", [])
	if active_list is Array and not (active_list as Array).is_empty():
		var active_row: Dictionary = {}
		var active_id := int(state.get("active_event_id", 0))
		for candidate in active_list:
			if candidate is Dictionary \
					and int(candidate.get("id", -1)) == active_id:
				active_row = candidate
				break
		if active_row.is_empty():
			for candidate in active_list:
				if candidate is Dictionary:
					active_row = candidate
					break
		if not active_row.is_empty():
			var kind := str(active_row.get("kind", ""))
			var end_day := int(active_row.get("end_day", day + 1))
			var days_left := maxi(1, end_day - day)
			if days_left == 1:
				return i18n.t("base.ui.events.countdown_active_one", {
					"kind": _events_kind_name(kind),
				})
			return i18n.t("base.ui.events.countdown_active", {
				"kind": _events_kind_name(kind),
				"days": i18n.format_int(days_left),
			})
	var upcoming = state.get("upcoming", [])
	if upcoming is Array:
		var next_row: Dictionary = {}
		var next_start := 0
		for candidate in upcoming:
			if not (candidate is Dictionary):
				continue
			var start_day := int(candidate.get("start_day", 0))
			if next_row.is_empty() or start_day < next_start \
					or (start_day == next_start \
					and int(candidate.get("id", -1)) < int(next_row.get("id", -1))):
				next_row = candidate
				next_start = start_day
		if not next_row.is_empty():
			var kind := str(next_row.get("kind", ""))
			var days := maxi(1, next_start - day)
			if days == 1:
				return i18n.t("base.ui.events.countdown_upcoming_one", {
					"kind": _events_kind_name(kind),
				})
			return i18n.t("base.ui.events.countdown_upcoming", {
				"kind": _events_kind_name(kind),
				"days": i18n.format_int(days),
			})
	return i18n.t("base.ui.events.countdown_none")


func _event_marker_rows(state: Dictionary) -> Array:
	var rows: Array = []
	for status in ["upcoming", "active"]:
		var list = state.get(status, [])
		if not (list is Array):
			continue
		for row in list:
			if row is Dictionary:
				var copy: Dictionary = (row as Dictionary).duplicate()
				copy["status"] = status
				rows.append(copy)
	return rows


func _sync_event_markers() -> void:
	if event_markers == null:
		return
	event_markers.sync(_event_marker_rows(events_state_cache))


func _tick_event_markers(delta: float) -> void:
	if event_markers == null:
		return
	event_markers.tick(delta)


func events_snapshot() -> Dictionary:
	return {
		"state": events_state_cache.duplicate(true),
		"completed": _events_completed_history.duplicate(true),
		"hud": events_hud_line(),
		"countdown": events_countdown_line(),
		"markers": event_markers.marker_state() if event_markers != null else [],
		"panel_open": events_panel != null and events_panel.is_open(),
		"clock_accum": events_clock_accum,
		"refresh_accum": events_refresh_accum,
	}


## Land value and rent panel (Ctrl+V). Presentation-only: the world ticks the
## bridge once per second while the panel is open, joins placements to
## settlements once per open, and owns the optional drop-band toast.
func _setup_land_value_panel(layer: CanvasLayer) -> void:
	land_value_panel = LandValuePanel.new()
	land_value_panel.name = "LandValuePanel"
	layer.add_child(land_value_panel)
	land_value_panel.configure(i18n)
	land_value_panel.closed.connect(_on_land_value_panel_closed)


func _on_land_value_panel_closed() -> void:
	_set_cameras_frozen(false)
	if not (photo_mode != null and photo_mode.is_active()):
		if dashboard_visible and advisor_panel != null and _advisor_return_row >= 0 \
				and advisor_panel.focus_index(_advisor_return_row):
			_advisor_return_row = -1
			return
		_advisor_return_row = -1
		_ensure_focus_owner(_build_pad)


func _toggle_land_value_panel() -> bool:
	if land_value_panel == null:
		return false
	if land_value_panel.is_open():
		return _close_land_value_panel()
	_advisor_return_row = -1
	return _open_land_value_panel()


## Open the read-only land value modal. `allow_tick` refreshes the derived
## land-value cache first for the Ctrl+V path; advisor actions pass false so
## the action itself only changes view state and never touches a store.
func _open_land_value_panel(allow_tick := true) -> bool:
	if land_value_panel == null:
		return false
	if land_value_panel.is_open():
		return true
	if photo_mode != null and photo_mode.is_active():
		return false
	if data_table != null and data_table.is_open():
		data_table.close()
	if photo_gallery != null and photo_gallery.is_open():
		photo_gallery.close()
	if events_panel != null and events_panel.is_open():
		_close_events_panel()
	_rebuild_land_value_groups()
	_refresh_land_value_state(allow_tick)
	if not land_value_panel.open(_land_value_panel_model()):
		return false
	_set_cameras_frozen(true)
	_land_value_apply_bands(_land_value_panel_model())
	return true


func _close_land_value_panel() -> bool:
	if land_value_panel == null or not land_value_panel.is_open():
		return false
	return land_value_panel.close()


## Placement -> settlement join, rebuilt on open (or when the 1 Hz tick sees a
## new placement id). Only ids and groups are kept; the full placement payload
## is not cached. A placement inside nested settlements belongs to the
## smallest covering radius.
func _rebuild_land_value_groups() -> void:
	_land_value_group_map.clear()
	_land_value_settlements.clear()
	if core == null:
		return
	var settlement_state: Dictionary = core.settlements()
	var settlements = settlement_state.get("settlements", [])
	if settlements is Array:
		for item in settlements:
			if not (item is Dictionary):
				continue
			var settlement_center = (item as Dictionary).get("center", PackedInt32Array())
			if not (settlement_center is PackedInt32Array) \
					or (settlement_center as PackedInt32Array).size() < 2:
				continue
			_land_value_settlements.append({
				"id": int((item as Dictionary).get("id", -1)),
				"name": str((item as Dictionary).get("name", "")),
				"center": settlement_center,
				"radius": float((item as Dictionary).get("radius_m", 0)),
			})
	var world_state: Dictionary = core.world_placements()
	var placements = world_state.get("placements", [])
	if not (placements is Array):
		return
	for item in placements:
		if not (item is Dictionary):
			continue
		var center = (item as Dictionary).get("center", PackedFloat32Array())
		if not (center is PackedFloat32Array) \
				or (center as PackedFloat32Array).size() < 3:
			continue
		var best_id := -1
		var best_radius := INF
		for settlement in _land_value_settlements:
			var sc = settlement.get("center", PackedInt32Array())
			var dx: float = float(center[0]) - float(sc[0])
			var dz: float = float(center[2]) - float(sc[1])
			var radius := float(settlement.get("radius", 0.0))
			if radius > 0.0 and dx * dx + dz * dz <= radius * radius \
					and radius < best_radius:
				best_radius = radius
				best_id = int(settlement.get("id", -1))
		_land_value_group_map[int((item as Dictionary).get("id", -1))] = best_id


func _land_value_groups_stale() -> bool:
	var rows = land_value_state_cache.get("placements", [])
	if not (rows is Array):
		return false
	for row in rows:
		if row is Dictionary \
				and not _land_value_group_map.has(
					int((row as Dictionary).get("placement_id", -1))
				):
			return true
	return false


## One bounded land-value tick (only while the panel is open), followed by the
## panel refresh and the deduped drop-band toast.
func _refresh_land_value_state(tick := false) -> Dictionary:
	if core == null:
		return {}
	if tick:
		var result: Dictionary = core.land_value_tick(SEED)
		if bool(result.get("ok", false)):
			land_value_state_cache = result
	elif land_value_state_cache.is_empty():
		var state: Dictionary = core.land_value_state()
		if not state.is_empty():
			land_value_state_cache = state
	if land_value_panel != null and land_value_panel.is_open():
		if _land_value_groups_stale():
			_rebuild_land_value_groups()
		var model := _land_value_panel_model()
		land_value_panel.refresh(model)
		_land_value_apply_bands(model)
	return land_value_state_cache


func _land_value_panel_model() -> Dictionary:
	return LandValuePanel.build_model(
		land_value_state_cache,
		_land_value_group_map,
		_land_value_settlements
	)


func _land_value_band_text(band: String) -> String:
	match band:
		"low":
			return i18n.t("base.ui.land_value.band.low")
		"high":
			return i18n.t("base.ui.land_value.band.high")
		_:
			return i18n.t("base.ui.land_value.band.fair")


## Toast once when a group drops to a lower band; repeated reads in the same
## band stay silent, and same-band drops after a rise can warn again.
func _land_value_apply_bands(model: Dictionary) -> void:
	var rows = model.get("rows", [])
	if not (rows is Array):
		return
	var seen := {}
	var toasted := false
	for raw in rows:
		if not (raw is Dictionary):
			continue
		var row: Dictionary = raw
		var key := str(row.get("key", ""))
		var band := str(row.get("band", "fair"))
		if key == "":
			continue
		seen[key] = true
		var previous := str(_land_value_band_last.get(key, ""))
		_land_value_band_last[key] = band
		if previous == "" or previous == band:
			continue
		for token in _land_value_band_announced.keys():
			if str(token).begins_with(key + ":"):
				_land_value_band_announced.erase(token)
		var new_rank := int(LandValuePanel.BAND_RANK.get(band, 1))
		var old_rank := int(LandValuePanel.BAND_RANK.get(previous, 1))
		if new_rank >= old_rank:
			continue
		var token_new := "%s:%s" % [key, band]
		if _land_value_band_announced.has(token_new):
			continue
		_land_value_band_announced[token_new] = true
		# One drop toast per refresh: several settlements can fall on the same
		# tick, and the newest replaces the banner text anyway.
		if toasted:
			continue
		toasted = true
		var name_text := str(row.get("name", ""))
		if name_text.is_empty():
			var name_key := str(row.get("name_key", "base.ui.land_value.city"))
			if name_key == "base.ui.land_value.settlement_fallback":
				name_text = i18n.t(name_key, {
					"id": i18n.format_int(int(row.get("settlement_id", 0))),
				})
			else:
				name_text = i18n.t(name_key)
		_show_campaign_toast(
			i18n.t("base.ui.land_value.toast_drop", {
				"name": name_text,
				"band": _land_value_band_text(band),
			}),
			CAMPAIGN_TOAST_SECONDS,
			"warning",
			"economy"
		)
	for key in _land_value_band_last.keys():
		if seen.has(key):
			continue
		_land_value_band_last.erase(key)
		for token in _land_value_band_announced.keys():
			if str(token).begins_with(str(key) + ":"):
				_land_value_band_announced.erase(token)


func land_value_hud_line() -> String:
	var model := _land_value_panel_model()
	if not bool(model.get("open", false)) or int(model.get("count", 0)) == 0:
		return i18n.t("base.ui.land_value.hud_empty")
	return i18n.t("base.ui.land_value.hud", {
		"average": i18n.format_float(float(model.get("average", 0.0)), 2),
		"band": _land_value_band_text(str(model.get("band", "fair"))),
		"rent": i18n.format_int(roundi(float(model.get("rent_total", 0.0)))),
	})


func land_value_snapshot() -> Dictionary:
	return {
		"state": land_value_state_cache.duplicate(true),
		"model": _land_value_panel_model(),
		"panel_open": land_value_panel != null and land_value_panel.is_open(),
		"hud": land_value_hud_line(),
		"refresh_accum": land_value_refresh_accum,
		"bands": _land_value_band_last.duplicate(true),
	}


func _reset_condition_warnings() -> void:
	condition_refresh_accum = 0.0
	_condition_warning_announced.clear()
	_condition_warning_seeded = false


func _reset_land_value_state() -> void:
	land_value_state_cache = {}
	land_value_refresh_accum = 0.0
	_land_value_group_map.clear()
	_land_value_settlements.clear()
	_land_value_band_last.clear()
	_land_value_band_announced.clear()


## Which overlay the table summarizes. Service coverage wins while visible,
## then the traffic/heatmap layer, then painted zones, otherwise the city
## summary (housing/jobs/utilities plus optional waste/health/fire).
func _active_data_table_overlay() -> String:
	if service_coverage_visible:
		return "service"
	if heatmap_visible:
		return "traffic"
	if zone_overlay_visible and zone_overlay != null and zone_overlay.zone_count() > 0:
		return "zones"
	return "city"


## Same state payloads the overlays and dashboard already read; no new bridge
## method and no store write. Exposed for the standalone smoke.
func data_table_state() -> Dictionary:
	if core == null:
		return {}
	var traffic: Dictionary = traffic_stats
	if traffic.is_empty():
		traffic = core.traffic_state(SEED)
	var waste: Dictionary = waste_last_state
	if waste.is_empty():
		waste = core.waste_state()
	var health: Dictionary = health_state_cache
	if health.is_empty():
		health = core.health_state()
	var fire: Dictionary = fire_state_cache
	if fire.is_empty():
		fire = core.fire_state()
	return {
		"city": core.city_summary(),
		"utilities": core.utilities_state(),
		"services": core.services_state(),
		"placements": core.world_placements(),
		"construction": _construction_index(),
		"traffic": traffic,
		"zones": core.zone_state(SEED),
		"waste": waste,
		"health": health,
		"fire": fire,
	}


func _toggle_data_table() -> bool:
	if data_table == null:
		return false
	if data_table.is_open():
		return data_table.close()
	if photo_gallery != null and photo_gallery.is_open():
		photo_gallery.close()
	if not data_table.open(data_table_state(), _active_data_table_overlay()):
		return false
	_set_cameras_frozen(true)
	return true


## Achievements panel (Ctrl+A, docs/100 B-58). Presentation lives in
## `achievements_panel.gd`; this node owns the bridge reads, claims, 1 Hz
## polling, and the new-earned toast with per-id dedupe.
func _setup_achievements(layer: CanvasLayer) -> void:
	achievements_panel = AchievementsPanel.new()
	achievements_panel.name = "Achievements"
	layer.add_child(achievements_panel)
	achievements_panel.configure(i18n)
	achievements_panel.closed.connect(_on_achievements_closed)
	achievements_panel.claim_requested.connect(_on_achievement_claim_requested)
	achievements_panel.claim_all_requested.connect(_on_achievement_claim_all_requested)
	_reset_achievement_announcements()


func _on_achievements_closed() -> void:
	_set_cameras_frozen(false)
	if not (photo_mode != null and photo_mode.is_active()):
		_ensure_focus_owner(_build_pad)


## Mayor build catalog palette (Ctrl+B, docs/100 B-77). The panel is
## presentation only; the world owns the `starter_library` / `starter_blueprint`
## reads and reuses `_select_starter`, so selection stays session state and no
## world, construction, population, economy, or save checksum is written.
func _setup_build_catalog(layer: CanvasLayer) -> void:
	catalog_button = Button.new()
	catalog_button.name = "CatalogButton"
	catalog_button.text = i18n.t("base.ui.world.catalog_button")
	catalog_button.focus_mode = Control.FOCUS_ALL
	catalog_button.mouse_filter = Control.MOUSE_FILTER_STOP
	catalog_button.anchor_left = 0.5
	catalog_button.anchor_right = 0.5
	catalog_button.anchor_top = 1.0
	catalog_button.anchor_bottom = 1.0
	catalog_button.offset_left = 428.0
	catalog_button.offset_right = 572.0
	catalog_button.offset_top = -100.0
	catalog_button.offset_bottom = -60.0
	catalog_button.add_theme_font_size_override("font_size", 14)
	catalog_button.add_theme_color_override("font_color", Color(0.98, 0.88, 0.60))
	var ring := StyleBoxFlat.new()
	ring.bg_color = Color(0.11, 0.10, 0.05, 0.86)
	ring.border_color = Color(0.98, 0.78, 0.25, 0.9)
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(8)
	catalog_button.add_theme_stylebox_override("focus", ring)
	catalog_button.accessibility_name = i18n.t("base.ui.world.catalog_button_a11y")
	catalog_button.accessibility_description = i18n.t("base.ui.world.catalog_button_desc")
	catalog_button.pressed.connect(_toggle_build_catalog)
	layer.add_child(catalog_button)

	build_catalog = BuildCatalog.new()
	build_catalog.name = "BuildCatalog"
	layer.add_child(build_catalog)
	build_catalog.configure(i18n)
	build_catalog.select_requested.connect(_on_build_catalog_select_requested)
	build_catalog.closed.connect(_on_build_catalog_closed)


func _on_build_catalog_closed() -> void:
	_set_cameras_frozen(false)
	if not (photo_mode != null and photo_mode.is_active()):
		_ensure_focus_owner(_build_pad)


func _toggle_build_catalog() -> bool:
	if build_catalog == null:
		return false
	if build_catalog.is_open():
		return _close_build_catalog()
	return _open_build_catalog()


func _open_build_catalog() -> bool:
	if build_catalog == null:
		return false
	if build_catalog.is_open():
		return true
	if mode != "mayor":
		return false
	if photo_mode != null and photo_mode.is_active():
		return false
	if controls_help != null and controls_help.is_open():
		return false
	if data_table != null and data_table.is_open():
		data_table.close()
	if photo_gallery != null and photo_gallery.is_open():
		photo_gallery.close()
	_refresh_starter_order()
	if not build_catalog.open(_build_catalog_state()):
		return false
	_set_cameras_frozen(true)
	return true


func _close_build_catalog() -> bool:
	if build_catalog == null or not build_catalog.is_open():
		return false
	return build_catalog.close()


func _build_catalog_state() -> Dictionary:
	var catalog: Dictionary = {}
	if core == null:
		catalog = {"ok": false, "error_code": "no_core"}
	else:
		catalog = core.starter_library(SEED)
	var ok := bool(catalog.get("ok", false))
	var items: Array = []
	if ok:
		var raw_items = catalog.get("items", [])
		if raw_items is Array:
			items = (raw_items as Array).duplicate(true)
	var selected := str(blueprint_info.get("id", ""))
	if not selected.begins_with("base:"):
		selected = ""
	return {
		"ok": ok,
		"error_code": str(catalog.get("error_code", catalog.get("error", "unknown"))),
		"age": str(catalog.get("age", "")),
		"items": items,
		"selected_id": selected,
	}


func _on_build_catalog_select_requested(id: String) -> void:
	if build_catalog == null or core == null:
		return
	if not _refresh_starter_order():
		build_catalog.refresh(_build_catalog_state())
		build_catalog.report_failure("unavailable")
		return
	var index := starter_ids.find(id)
	if index < 0:
		var available := false
		var catalog: Dictionary = core.starter_library(SEED)
		if bool(catalog.get("ok", false)):
			for item in catalog.get("items", []):
				if item is Dictionary and str(item.get("id", "")) == id:
					available = bool(item.get("available", false))
					break
		if not available:
			build_catalog.refresh(_build_catalog_state())
			build_catalog.report_failure("unavailable")
			return
		# The curated campaign order stays intact until the player explicitly
		# chooses another available starter from the catalog.
		starter_ids.append(id)
		index = starter_ids.size() - 1
	if _campaign_guided_step == "house":
		_campaign_explicit_cycle = true
	if _select_starter(index, true):
		_update_hud()
		build_catalog.refresh(_build_catalog_state())
		build_catalog.report_selected(id)
	else:
		build_catalog.refresh(_build_catalog_state())
		build_catalog.report_failure("starter_failed")


## Interactive research tree modal (Ctrl+R / Research HUD button / pad MISC3,
## docs/61, docs/101). The panel is presentation only; the world owns the
## read-only `research_state` read and the confirmed `research_unlock` call.
func _setup_research_ui(layer: CanvasLayer) -> void:
	research_button = Button.new()
	research_button.name = "ResearchButton"
	research_button.text = i18n.t("base.ui.world.research_button")
	research_button.focus_mode = Control.FOCUS_ALL
	research_button.mouse_filter = Control.MOUSE_FILTER_STOP
	research_button.anchor_left = 0.5
	research_button.anchor_right = 0.5
	research_button.anchor_top = 1.0
	research_button.anchor_bottom = 1.0
	research_button.offset_left = 428.0
	research_button.offset_right = 572.0
	research_button.offset_top = -146.0
	research_button.offset_bottom = -106.0
	research_button.add_theme_font_size_override("font_size", 14)
	research_button.add_theme_color_override("font_color", Color(0.82, 0.92, 1.0))
	var ring := StyleBoxFlat.new()
	ring.bg_color = Color(0.08, 0.10, 0.14, 0.86)
	ring.border_color = Color(0.72, 0.86, 1.0, 0.9)
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(8)
	research_button.add_theme_stylebox_override("focus", ring)
	research_button.accessibility_name = i18n.t("base.ui.world.research_button_a11y")
	research_button.accessibility_description = i18n.t("base.ui.world.research_button_desc")
	research_button.pressed.connect(_toggle_research_panel)
	layer.add_child(research_button)

	research_panel = ResearchPanel.new()
	research_panel.name = "ResearchPanel"
	layer.add_child(research_panel)
	research_panel.configure(i18n)
	research_panel.unlock_requested.connect(_on_research_unlock_requested)
	research_panel.closed.connect(_on_research_panel_closed)


func _on_research_panel_closed() -> void:
	_set_cameras_frozen(false)
	if photo_mode != null and photo_mode.is_active():
		return
	var target := _research_focus_return
	_research_focus_return = null
	if target != null and is_instance_valid(target) and target.is_inside_tree() \
			and target.is_visible_in_tree() \
			and target.focus_mode != Control.FOCUS_NONE:
		target.grab_focus()
	else:
		_ensure_focus_owner(_build_pad)


func _toggle_research_panel() -> bool:
	if research_panel == null:
		return false
	if research_panel.is_open():
		return _close_research_panel()
	return _open_research_panel()


func _open_research_panel() -> bool:
	if research_panel == null:
		return false
	if research_panel.is_open():
		return true
	if _editing_blocked():
		return false
	if controls_help != null and controls_help.is_open():
		return false
	if data_table != null and data_table.is_open():
		data_table.close()
	if photo_gallery != null and photo_gallery.is_open():
		photo_gallery.close()
	var owner: Control = null
	if get_viewport() != null:
		owner = get_viewport().gui_get_focus_owner()
	if owner != null and is_instance_valid(owner) and owner.is_inside_tree() \
			and not research_panel.is_ancestor_of(owner):
		_research_focus_return = owner
	else:
		_research_focus_return = null
	if not research_panel.open(_research_panel_state()):
		_research_focus_return = null
		return false
	_set_cameras_frozen(true)
	return true


func _close_research_panel() -> bool:
	if research_panel == null or not research_panel.is_open():
		return false
	return research_panel.close()


func _research_panel_state() -> Dictionary:
	if core == null:
		return {"ok": false, "error_code": "no_core"}
	var state: Dictionary = core.research_state(SEED)
	if not (state is Dictionary):
		return {"ok": false, "error_code": "invalid_state"}
	return state


## Read-only refresh while the panel is open (1 Hz). Never calls a mutating
## bridge method and never writes a store or save.
func _refresh_research_panel() -> Dictionary:
	if research_panel == null or not research_panel.is_open():
		return {}
	var state := _research_panel_state()
	if bool(state.get("ok", false)):
		research_panel.refresh(state)
	return state


func _on_research_unlock_requested(id: String) -> void:
	if research_panel == null or core == null:
		return
	var result: Dictionary = core.research_unlock(SEED, id)
	var state: Dictionary = core.research_state(SEED)
	if bool(state.get("ok", false)):
		research_panel.refresh(state)
	research_panel.report_unlock(result)
	_update_hud()
	if dashboard_visible:
		_update_dashboard()


func _reset_achievement_announcements() -> void:
	_achievements_seen.clear()
	_achievements_seeded = false
	achievements_refresh_accum = 0.0
	_achievements_panel_signature = ""
	achievements_toast_count = 0


func _achievement_rows(state: Dictionary) -> Array:
	var rows = state.get("rows", [])
	return rows if rows is Array else []


func _achievement_name(row: Dictionary) -> String:
	var key := str(row.get("name", ""))
	if key.is_empty():
		key = "base.ui.achievement.%s" % str(row.get("id", ""))
	return i18n.t(key)


## Public for the smoke: refresh the achievement projection immediately.
func _refresh_achievements() -> Dictionary:
	if core == null:
		return achievements_last_state
	var state: Dictionary = core.achievements_state()
	if not bool(state.get("ok", false)):
		return achievements_last_state
	achievements_last_state = state
	if not _achievements_seeded:
		_achievements_seeded = true
		for row in _achievement_rows(state):
			if row is Dictionary and bool((row as Dictionary).get("earned", false)):
				_achievements_seen[str((row as Dictionary).get("id", ""))] = true
	else:
		apply_achievements_state(state)
	if achievements_panel != null and achievements_panel.is_open():
		var signature := _achievements_signature(state)
		if signature != _achievements_panel_signature:
			_achievements_panel_signature = signature
			achievements_panel.refresh(state)
	return state


func _tick_achievements(delta: float) -> void:
	if core == null:
		return
	achievements_refresh_accum += delta
	if achievements_refresh_accum < ACHIEVEMENTS_REFRESH_SECONDS:
		return
	achievements_refresh_accum = 0.0
	_refresh_achievements()


## Toast each newly earned achievement once. Synthetic states from the smoke
## use the same path; the first poll only seeds the seen set so a loaded save
## never replays old achievements.
func apply_achievements_state(state: Dictionary) -> int:
	var shown := 0
	for row in _achievement_rows(state):
		if not (row is Dictionary):
			continue
		var entry: Dictionary = row
		if not bool(entry.get("earned", false)):
			continue
		var id := str(entry.get("id", ""))
		if id.is_empty() or _achievements_seen.has(id):
			continue
		_achievements_seen[id] = true
		var name_text := _achievement_name(entry)
		_show_campaign_toast(
			i18n.t("base.ui.achievements.toast", {"name": name_text}),
			CAMPAIGN_TOAST_SECONDS,
			"info",
			"system"
		)
		achievements_toast_count += 1
		shown += 1
	return shown


func _achievements_signature(state: Dictionary) -> String:
	var parts := PackedStringArray()
	parts.append(str(int(state.get("earned", 0))))
	parts.append(str(int(state.get("claimed", 0))))
	for row in _achievement_rows(state):
		if not (row is Dictionary):
			continue
		var entry: Dictionary = row
		parts.append("%s:%s:%s:%s:%s" % [
			str(entry.get("id", "")),
			str(bool(entry.get("earned", false))),
			str(bool(entry.get("claimed", false))),
			str(int(entry.get("progress", 0))),
			str(int(entry.get("target", 0))),
		])
	return "|".join(parts)


func _close_achievements_panel() -> bool:
	if achievements_panel == null or not achievements_panel.is_open():
		return false
	return achievements_panel.close()


func _toggle_achievements() -> bool:
	if achievements_panel == null:
		return false
	if achievements_panel.is_open():
		return _close_achievements_panel()
	if photo_mode != null and photo_mode.is_active():
		return false
	var state: Dictionary = _refresh_achievements()
	if not bool(state.get("ok", false)):
		return false
	if data_table != null and data_table.is_open():
		data_table.close()
	if not achievements_panel.open(state):
		return false
	_achievements_panel_signature = _achievements_signature(state)
	_set_cameras_frozen(true)
	return true


func _on_achievement_claim_requested(id: String) -> void:
	if core == null:
		return
	var result: Dictionary = core.achievement_claim(id)
	var state: Dictionary = core.achievements_state()
	if bool(state.get("ok", false)):
		achievements_last_state = state
		if bool(result.get("ok", false)):
			_achievements_seen[id] = true
		_achievements_seeded = true
		_achievements_panel_signature = _achievements_signature(state)
		if achievements_panel != null:
			achievements_panel.refresh(state)
	if achievements_panel != null:
		achievements_panel.report_claim(result)


func _on_achievement_claim_all_requested() -> void:
	if core == null:
		return
	var state: Dictionary = core.achievements_state()
	var claimed := 0
	for row in _achievement_rows(state):
		if not (row is Dictionary):
			continue
		var entry: Dictionary = row
		if not bool(entry.get("earned", false)) or bool(entry.get("claimed", false)):
			continue
		var id := str(entry.get("id", ""))
		var result: Dictionary = core.achievement_claim(id)
		if bool(result.get("ok", false)):
			claimed += 1
			_achievements_seen[id] = true
	var after: Dictionary = core.achievements_state()
	if bool(after.get("ok", false)):
		achievements_last_state = after
		_achievements_seeded = true
		_achievements_panel_signature = _achievements_signature(after)
		if achievements_panel != null:
			achievements_panel.refresh(after)
	if achievements_panel != null:
		achievements_panel.report_claim_all(claimed)


## The HUD surfaces photo mode hides and restores. The smoke reads the same
## list, so a newly added panel cannot silently stay visible.
func _photo_hud_items() -> Array:
	return [
		hud_panel,
		_build_pad,
		bulldoze_button,
		campaign_panel,
		campaign_toast,
		dashboard_panel,
		citizen_panel,
		building_detail,
		citizen_detail,
		settlement_rename_panel,
		_library_picker_root,
		_save_status_label,
		stamp_chip,
		stamp_button,
		stalled_chip,
		stalled_action_button,
		move_chip,
		terraform_chip,
		events_panel,
		land_value_panel,
		pedestrian_chip,
		achievements_panel,
		build_catalog,
		catalog_button,
		research_panel,
		research_button,
		district_policy_panel,
		bus_chip,
		bus_button,
		bus_markers_chip,
		bus_markers_button,
	]

## 3D overlays that would pollute a photo: the placement ghost, the selection
## box, and the bulldoze outline.
func _photo_world_items() -> Array:
	var items := [
		ghost,
		ghost_foundation,
		selection_box,
		bulldoze_outline,
		building_move,
		terraform_tool,
		pedestrian_tool,
		event_markers_root,
		bus_overlay,
		pedestrian_overlay,
		bus_markers,
	]
	if tourism_markers != null:
		items.append_array(tourism_markers.photo_items())
	return items

## Visible, focusable HUD strip for the pad build loop. It is a Button so the
## native focus ring reads on every platform, but pointer input passes through:
## mouse users keep the existing click-to-place path untouched.
func _setup_build_pad(layer: CanvasLayer) -> void:
	_build_pad = Button.new()
	_build_pad.name = "BuildPad"
	_build_pad.text = i18n.t("base.ui.world.build_pad")
	_build_pad.focus_mode = Control.FOCUS_ALL
	_build_pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_pad.anchor_left = 0.5
	_build_pad.anchor_right = 0.5
	_build_pad.anchor_top = 1.0
	_build_pad.anchor_bottom = 1.0
	_build_pad.offset_left = -420.0
	_build_pad.offset_right = 420.0
	_build_pad.offset_top = -54.0
	_build_pad.offset_bottom = -14.0
	_build_pad.add_theme_font_size_override("font_size", 14)
	_build_pad.add_theme_color_override("font_color", Color(0.78, 0.84, 0.9))
	var ring := StyleBoxFlat.new()
	ring.bg_color = Color(0.08, 0.1, 0.14, 0.86)
	ring.border_color = Color(0.98, 0.78, 0.25, 0.85)
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(8)
	_build_pad.add_theme_stylebox_override("focus", ring)
	_build_pad.accessibility_name = i18n.t("base.ui.world.build_pad_a11y")
	_build_pad.accessibility_description = i18n.t("base.ui.world.build_pad_desc")
	_build_pad.pressed.connect(_on_build_pad_pressed)
	layer.add_child(_build_pad)


func _on_build_pad_pressed() -> void:
	# Keyboard Enter on the focused strip is a harmless focus refresh; the
	# actual build/rotate/library actions come from the pad dispatcher.
	_ensure_focus_owner(_build_pad)


## Stamp chip and toggle. The chip is passive (bottom-left, pointer/focus
## transparent) and names the armed blueprint, the Esc hint, and this session's
## count. The button mirrors the Bulldoze button on the opposite side of the
## build strip so a pad player can arm stamp without the keyboard.
func _setup_stamp_ui(layer: CanvasLayer) -> void:
	stamp_chip = PanelContainer.new()
	stamp_chip.name = "StampChip"
	stamp_chip.anchor_top = 1.0
	stamp_chip.anchor_bottom = 1.0
	stamp_chip.offset_left = 16.0
	stamp_chip.offset_right = 420.0
	stamp_chip.offset_top = -112.0
	stamp_chip.offset_bottom = -62.0
	stamp_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stamp_chip.visible = false
	var chip_style := StyleBoxFlat.new()
	chip_style.bg_color = Color(0.06, 0.09, 0.13, 0.9)
	chip_style.border_color = Color(0.45, 0.82, 0.95, 0.85)
	chip_style.set_border_width_all(2)
	chip_style.set_corner_radius_all(8)
	stamp_chip.add_theme_stylebox_override("panel", chip_style)
	layer.add_child(stamp_chip)
	stamp_chip_label = Label.new()
	stamp_chip_label.name = "StampChipLabel"
	stamp_chip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stamp_chip_label.add_theme_font_size_override("font_size", 14)
	stamp_chip_label.add_theme_color_override("font_color", Color(0.82, 0.94, 1.0))
	stamp_chip_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stamp_chip.add_child(stamp_chip_label)

	stamp_button = Button.new()
	stamp_button.name = "StampButton"
	stamp_button.text = i18n.t("base.ui.stamp.button")
	stamp_button.focus_mode = Control.FOCUS_ALL
	stamp_button.mouse_filter = Control.MOUSE_FILTER_STOP
	stamp_button.anchor_left = 0.5
	stamp_button.anchor_right = 0.5
	stamp_button.anchor_top = 1.0
	stamp_button.anchor_bottom = 1.0
	stamp_button.offset_left = -572.0
	stamp_button.offset_right = -428.0
	stamp_button.offset_top = -54.0
	stamp_button.offset_bottom = -14.0
	stamp_button.add_theme_font_size_override("font_size", 14)
	stamp_button.add_theme_color_override("font_color", Color(0.72, 0.9, 0.98))
	var stamp_ring := StyleBoxFlat.new()
	stamp_ring.bg_color = Color(0.05, 0.1, 0.13, 0.86)
	stamp_ring.border_color = Color(0.45, 0.86, 1.0, 0.9)
	stamp_ring.set_border_width_all(2)
	stamp_ring.set_corner_radius_all(8)
	stamp_button.add_theme_stylebox_override("focus", stamp_ring)
	stamp_button.accessibility_name = i18n.t("base.ui.stamp.a11y")
	stamp_button.accessibility_description = i18n.t("base.ui.stamp.desc")
	stamp_button.pressed.connect(_toggle_stamp_mode)
	layer.add_child(stamp_button)


## Stalled-site chip: bottom-left, just above the stamp chip. The panel and
## count label stay passive (pointer/focus transparent) so the passive counting
## semantics are unchanged; the focusable **Inspect stalled** button attached to
## the same panel cycles the currently stalled sites (Ctrl+H or pad MISC2) and
## focuses the camera through the existing notification anchor path. A polite
## zero-alpha live region announces each cycle. Hidden while none are stalled,
## and hidden/disabled while photo mode is active.
func _setup_stalled_ui(layer: CanvasLayer) -> void:
	stalled_chip = PanelContainer.new()
	stalled_chip.name = "StalledChip"
	stalled_chip.anchor_top = 1.0
	stalled_chip.anchor_bottom = 1.0
	stalled_chip.offset_left = 16.0
	stalled_chip.offset_right = 520.0
	stalled_chip.offset_top = -160.0
	stalled_chip.offset_bottom = -118.0
	stalled_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stalled_chip.focus_mode = Control.FOCUS_NONE
	stalled_chip.visible = false
	var chip_style := StyleBoxFlat.new()
	chip_style.bg_color = Color(0.13, 0.09, 0.05, 0.9)
	chip_style.border_color = Color(0.98, 0.72, 0.28, 0.9)
	chip_style.set_border_width_all(2)
	chip_style.set_corner_radius_all(8)
	stalled_chip.add_theme_stylebox_override("panel", chip_style)
	layer.add_child(stalled_chip)
	var chip_row := HBoxContainer.new()
	chip_row.name = "StalledChipRow"
	chip_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip_row.add_theme_constant_override("separation", 8)
	stalled_chip.add_child(chip_row)
	stalled_chip_label = Label.new()
	stalled_chip_label.name = "StalledChipLabel"
	stalled_chip_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stalled_chip_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	stalled_chip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stalled_chip_label.add_theme_font_size_override("font_size", 14)
	stalled_chip_label.add_theme_color_override("font_color", Color(1.0, 0.9, 0.72))
	stalled_chip_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stalled_chip_label.focus_mode = Control.FOCUS_NONE
	chip_row.add_child(stalled_chip_label)
	stalled_action_button = Button.new()
	stalled_action_button.name = "StalledActionButton"
	stalled_action_button.text = i18n.t("base.ui.stalled.action.button")
	stalled_action_button.focus_mode = Control.FOCUS_ALL
	stalled_action_button.mouse_filter = Control.MOUSE_FILTER_STOP
	stalled_action_button.custom_minimum_size = Vector2(0.0, 32.0)
	stalled_action_button.add_theme_font_size_override("font_size", 13)
	stalled_action_button.add_theme_color_override("font_color", Color(1.0, 0.86, 0.55))
	stalled_action_button.add_theme_color_override("font_hover_color", Color(1.0, 0.95, 0.8))
	var action_style := StyleBoxFlat.new()
	action_style.bg_color = Color(0.2, 0.12, 0.05, 0.9)
	action_style.border_color = Color(0.98, 0.72, 0.28, 0.65)
	action_style.set_border_width_all(1)
	action_style.set_corner_radius_all(6)
	stalled_action_button.add_theme_stylebox_override("normal", action_style)
	var action_ring := StyleBoxFlat.new()
	action_ring.bg_color = Color(0.22, 0.14, 0.06, 0.92)
	action_ring.border_color = Color(1.0, 0.86, 0.35, 0.95)
	action_ring.set_border_width_all(2)
	action_ring.set_corner_radius_all(6)
	stalled_action_button.add_theme_stylebox_override("focus", action_ring)
	stalled_action_button.pressed.connect(_activate_stalled_site)
	chip_row.add_child(stalled_action_button)
	stalled_chip_a11y = _make_a11y_proxy("StalledChipA11y")
	stalled_chip_a11y.accessibility_live = A11Y_LIVE_POLITE
	stalled_chip_a11y.accessibility_name = i18n.t("base.ui.stalled.action.a11y_name")
	stalled_chip_a11y.accessibility_description = i18n.t(
		"base.ui.stalled.action.desc"
	)
	layer.add_child(stalled_chip_a11y)


## Completed-building move tool (docs/100). `Shift+M` arms it because plain `M`
## is the minimap toggle; the chip reuses the passive stamp-chip shape and the
## tool owns its own ghost, so the build preview is never disturbed.
func _setup_building_move(layer: CanvasLayer) -> void:
	building_move = BuildingMove.new()
	building_move.name = "BuildingMove"
	add_child(building_move)
	building_move.configure(self, i18n, SEED)

	move_chip = PanelContainer.new()
	move_chip.name = "MoveChip"
	move_chip.anchor_top = 1.0
	move_chip.anchor_bottom = 1.0
	move_chip.offset_left = 16.0
	move_chip.offset_right = 460.0
	move_chip.offset_top = -208.0
	move_chip.offset_bottom = -166.0
	move_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	move_chip.visible = false
	var chip_style := StyleBoxFlat.new()
	chip_style.bg_color = Color(0.05, 0.12, 0.08, 0.9)
	chip_style.border_color = Color(0.45, 0.9, 0.55, 0.85)
	chip_style.set_border_width_all(2)
	chip_style.set_corner_radius_all(8)
	move_chip.add_theme_stylebox_override("panel", chip_style)
	layer.add_child(move_chip)
	move_chip_label = Label.new()
	move_chip_label.name = "MoveChipLabel"
	move_chip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	move_chip_label.add_theme_font_size_override("font_size", 14)
	move_chip_label.add_theme_color_override("font_color", Color(0.84, 1.0, 0.88))
	move_chip_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	move_chip.add_child(move_chip_label)


func _toggle_building_move() -> bool:
	if mode != "mayor" or _editing_blocked() or building_move == null:
		return false
	if building_move.is_armed():
		_cancel_building_move()
		return true
	# A right-click selection wins; otherwise the cell under the camera target.
	var id := selected_id
	if id < 0:
		id = _pick_building_at_cell(Vector2i(floori(target_x), floori(target_z)))
	if id < 0:
		_set_modal(i18n.t("base.ui.move.none"), true)
		return false
	if not building_move.arm(id):
		var reason: String = str(building_move.move_state().get("last_error", ""))
		_set_modal(i18n.t(
			"base.ui.move.incomplete" if reason == "incomplete" \
				else "base.ui.move.unavailable"
		), true)
		return false
	if bulldoze_mode:
		_toggle_bulldoze_mode()
	_set_modal(i18n.t("base.ui.move.enter"), false)
	_refresh_building_move()
	return true


func _cancel_building_move() -> bool:
	if building_move == null or not building_move.is_armed():
		return false
	building_move.cancel()
	_set_modal(i18n.t("base.ui.move.cancelled"), false)
	_refresh_building_move()
	return true


func _confirm_building_move() -> bool:
	if building_move == null or not building_move.is_armed():
		return false
	var result: Dictionary = building_move.confirm()
	if not bool(result.get("ok", false)):
		_set_modal(i18n.t("base.ui.move.failed", {
			"error": str(result.get("reason", "unknown")),
		}), true)
		_refresh_building_move()
		return false
	var placement = result.get("placement", {})
	var placed_name := str(placement.get("name", "")) if placement is Dictionary else ""
	_refresh_night_lights()
	_refresh_condition_overlay()
	_set_modal(i18n.t("base.ui.move.done", {"name": placed_name}), false)
	_refresh_building_move()
	return true


func _undo_building_move() -> bool:
	if building_move == null or not building_move.undo():
		return false
	_refresh_night_lights()
	_refresh_condition_overlay()
	_set_modal(i18n.t("base.ui.move.undone"), false)
	_refresh_building_move()
	return true


## Follow the world's cell cursor while armed. A settled camera changes nothing,
## so the validation call is skipped unless the cell moved.
func _refresh_building_move_cell() -> void:
	if building_move == null or not building_move.is_armed():
		return
	building_move.set_cell(Vector2i(floori(target_x), floori(target_z)))


## Chip and screen-reader sync. Presentation only; safe before the UI exists.
func _refresh_building_move() -> void:
	if move_chip == null or building_move == null:
		return
	var state: Dictionary = building_move.move_state()
	move_chip.visible = bool(state.get("armed", false))
	if not move_chip.visible:
		move_chip_label.text = ""
		return
	var placement: Dictionary = _placement_by_id(int(state.get("id", -1)))
	var placed_name := str(placement.get("name", ""))
	var line := ""
	if bool(state.get("valid", false)):
		line = i18n.t("base.ui.move.chip_ready", {"name": placed_name})
	else:
		line = i18n.t("base.ui.move.chip_blocked", {
			"name": placed_name,
			"reason": str(state.get("reason", "")),
		})
	move_chip_label.text = line
	move_chip_label.accessibility_name = i18n.t("base.ui.move.a11y", {
		"name": placed_name,
		"hint": line,
	})
	move_chip_label.accessibility_description = move_chip_label.accessibility_name


## Costed terrain brush tool (docs/101). `Shift+T` arms it when the dashboard
## does not own settlement-tax cycling; the chip mirrors the move chip shape.
func _setup_terraform(layer: CanvasLayer) -> void:
	terraform_tool = TerraformTool.new()
	terraform_tool.name = "TerraformTool"
	add_child(terraform_tool)
	terraform_tool.configure(self, i18n, SEED)

	terraform_chip = PanelContainer.new()
	terraform_chip.name = "TerraformChip"
	terraform_chip.anchor_top = 1.0
	terraform_chip.anchor_bottom = 1.0
	terraform_chip.offset_left = 16.0
	terraform_chip.offset_right = 520.0
	terraform_chip.offset_top = -256.0
	terraform_chip.offset_bottom = -212.0
	terraform_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	terraform_chip.visible = false
	var chip_style := StyleBoxFlat.new()
	chip_style.bg_color = Color(0.10, 0.09, 0.05, 0.92)
	chip_style.border_color = Color(0.88, 0.72, 0.4, 0.88)
	chip_style.set_border_width_all(2)
	chip_style.set_corner_radius_all(8)
	terraform_chip.add_theme_stylebox_override("panel", chip_style)
	layer.add_child(terraform_chip)
	terraform_chip_label = Label.new()
	terraform_chip_label.name = "TerraformChipLabel"
	terraform_chip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	terraform_chip_label.add_theme_font_size_override("font_size", 14)
	terraform_chip_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.72))
	terraform_chip_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	terraform_chip.add_child(terraform_chip_label)


func _terraform_mode_text(mode: String) -> String:
	return str(i18n.t(
		"base.ui.terraform.level" if mode == "level" else "base.ui.terraform.flatten"
	))


func _terraform_reason_text(reason: String) -> String:
	var key := "base.ui.terraform.reason.%s" % reason
	if i18n.has_key(key):
		return str(i18n.t(key))
	return str(i18n.t("base.ui.terraform.reason.unknown"))


func _toggle_terraform() -> bool:
	if mode != "mayor" or _editing_blocked() or terraform_tool == null:
		return false
	if terraform_tool.is_armed():
		return _cancel_terraform()
	if building_move != null and building_move.is_armed():
		_cancel_building_move()
	if bulldoze_mode:
		_cancel_bulldoze()
	if stamp_mode:
		_exit_stamp_mode()
	if zone_mode:
		_exit_zone_mode()
	if road_mode:
		_exit_road_mode()
	if lot_mode:
		lot_mode = false
		lot_start = Vector2i(-999999, -999999)
	target_x = float(floori(target_x))
	target_z = float(floori(target_z))
	if not terraform_tool.arm():
		_set_modal(i18n.t("base.ui.terraform.unavailable"), true)
		return false
	_set_modal(i18n.t("base.ui.terraform.enter"), false)
	_refresh_terraform()
	_update_hud()
	return true


func _cancel_terraform() -> bool:
	if terraform_tool == null or not terraform_tool.is_armed():
		return false
	terraform_tool.cancel()
	_set_modal(i18n.t("base.ui.terraform.cancelled"), false)
	_refresh_terraform()
	_update_hud()
	return true


func _confirm_terraform() -> bool:
	if terraform_tool == null or not terraform_tool.is_armed():
		return false
	var result: Dictionary = terraform_tool.confirm()
	if not bool(result.get("ok", false)):
		var reason := str(result.get("reason", result.get("error_code", "blocked")))
		_set_modal(i18n.t("base.ui.terraform.failed", {
			"error": _terraform_reason_text(reason),
		}), true)
		_refresh_terraform()
		return false
	if streamer != null:
		streamer.invalidate_all()
	_refresh_preview(true)
	var cost := float(result.get("charged", result.get("cost", 0.0)))
	_set_modal(i18n.t("base.ui.terraform.done", {
		"cost": i18n.format_int(roundi(cost)),
	}), false)
	_refresh_terraform()
	_update_hud()
	_refresh_first_hour_guide()
	return true


func _undo_terraform() -> bool:
	if terraform_tool == null or not terraform_tool.has_undo():
		return false
	if not terraform_tool.undo():
		_set_modal(i18n.t("base.ui.terraform.undo_failed", {
			"error": _terraform_reason_text(str(terraform_tool.last_error())),
		}), true)
		_refresh_terraform()
		return true
	if streamer != null:
		streamer.invalidate_all()
	_refresh_preview(true)
	_set_modal(i18n.t("base.ui.terraform.undone"), false)
	_refresh_terraform()
	_update_hud()
	return true


## Follow the world's cell cursor while armed. Only a settled cell change
## triggers a bridge preview.
func _refresh_terraform_cell() -> void:
	if terraform_tool == null or not terraform_tool.is_armed():
		return
	if terraform_tool.set_center(floori(target_x), floori(target_z)):
		_refresh_terraform()


## Chip and screen-reader sync. Presentation only; safe before the UI exists.
func _refresh_terraform() -> void:
	if terraform_chip == null or terraform_tool == null:
		return
	var state: Dictionary = terraform_tool.state()
	terraform_chip.visible = bool(state.get("armed", false))
	if not terraform_chip.visible:
		terraform_chip_label.text = ""
		return
	var mode_text := _terraform_mode_text(str(state.get("mode", "flatten")))
	var radius_text: String = str(i18n.format_float(float(state.get("radius_m", 0.0)), 0))
	var target_text: String = str(i18n.format_float(float(state.get("target_height_m", 0.0)), 0))
	var line := ""
	if bool(state.get("valid", false)):
		line = i18n.t("base.ui.terraform.chip_ready", {
			"mode": mode_text,
			"radius": radius_text,
			"target": target_text,
			"cost": i18n.format_float(float(state.get("cost", 0.0)), 0),
			"cut": i18n.format_float(float(state.get("cut_m3", 0.0)), 0),
			"fill": i18n.format_float(float(state.get("fill_m3", 0.0)), 0),
		})
	else:
		line = i18n.t("base.ui.terraform.chip_blocked", {
			"mode": mode_text,
			"reason": _terraform_reason_text(str(state.get("reason", "unknown"))),
		})
	terraform_chip_label.text = line
	terraform_chip_label.accessibility_name = _a11y_clip(i18n.t(
		"base.ui.terraform.a11y",
		{"mode": mode_text, "hint": line}
	))
	terraform_chip_label.accessibility_description = terraform_chip_label.accessibility_name


## Keys owned while the brush is armed: radius, target height, and mode. The
## primary confirm key stays in the shared build branch, Esc in the cancel chain.
func _handle_terraform_key(event: InputEventKey) -> bool:
	if terraform_tool == null or not terraform_tool.is_armed():
		return false
	if event.physical_keycode == bound_key("rotate") and not event.alt_pressed:
		terraform_tool.toggle_mode()
		_refresh_terraform()
		return true
	match event.physical_keycode:
		KEY_BRACKETLEFT:
			terraform_tool.adjust_radius(-TerraformTool.RADIUS_STEP_M)
		KEY_BRACKETRIGHT:
			terraform_tool.adjust_radius(TerraformTool.RADIUS_STEP_M)
		KEY_COMMA:
			terraform_tool.adjust_target(-TerraformTool.TARGET_STEP_M)
		KEY_PERIOD:
			terraform_tool.adjust_target(TerraformTool.TARGET_STEP_M)
		_:
			return false
	_refresh_terraform()
	return true


## Pedestrian path tool (`Shift+P` when the dashboard is closed; the chord is
## free in the Mayor KEY match — plain `P` stays photo mode and dashboard
## `Shift+P` stays policy removal).
func _setup_pedestrian(layer: CanvasLayer) -> void:
	pedestrian_tool = PedestrianTool.new()
	pedestrian_tool.name = "PedestrianTool"
	add_child(pedestrian_tool)
	pedestrian_tool.configure(self, i18n, SEED)

	pedestrian_chip = PanelContainer.new()
	pedestrian_chip.name = "PedestrianChip"
	pedestrian_chip.anchor_top = 1.0
	pedestrian_chip.anchor_bottom = 1.0
	pedestrian_chip.offset_left = 16.0
	pedestrian_chip.offset_right = 540.0
	pedestrian_chip.offset_top = -348.0
	pedestrian_chip.offset_bottom = -292.0
	pedestrian_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pedestrian_chip.visible = false
	var chip_style := StyleBoxFlat.new()
	chip_style.bg_color = Color(0.08, 0.08, 0.06, 0.92)
	chip_style.border_color = Color(0.92, 0.78, 0.45, 0.9)
	chip_style.set_border_width_all(2)
	chip_style.set_corner_radius_all(8)
	pedestrian_chip.add_theme_stylebox_override("panel", chip_style)
	layer.add_child(pedestrian_chip)
	pedestrian_chip_label = Label.new()
	pedestrian_chip_label.name = "PedestrianChipLabel"
	pedestrian_chip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pedestrian_chip_label.add_theme_font_size_override("font_size", 14)
	pedestrian_chip_label.add_theme_color_override("font_color", Color(1.0, 0.94, 0.8))
	pedestrian_chip_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pedestrian_chip.add_child(pedestrian_chip_label)
	_refresh_pedestrian()


func _pedestrian_kind_text(kind: String) -> String:
	return str(i18n.t(
		"base.ui.pedestrian.kind.shortcut" if kind == "shortcut"
		else "base.ui.pedestrian.kind.footpath"
	))


func _pedestrian_reason_text(reason: String) -> String:
	var key := "base.ui.pedestrian.reason.%s" % reason
	if i18n.has_key(key) or i18n.has_key(key, "en"):
		return str(i18n.t(key))
	return reason


func _pedestrian_ready_line(state: Dictionary) -> String:
	return str(i18n.t("base.ui.pedestrian.chip_ready", {
		"kind": _pedestrian_kind_text(str(state.get("kind", "footpath"))),
		"length": i18n.format_int(int(state.get("length_m", 0))),
		"cost": i18n.format_float(float(state.get("cost", 0.0)), 0),
	}))


func _pedestrian_status_text() -> String:
	if pedestrian_tool == null:
		return ""
	var state: Dictionary = pedestrian_tool.state()
	if bool(state.get("remove_mode", false)):
		if bool(state.get("focus_valid", false)):
			return str(i18n.t("base.ui.pedestrian.chip_remove_ready", {
				"kind": _pedestrian_kind_text(str(state.get("focused_kind", "footpath"))),
				"id": i18n.format_int(int(state.get("focused_id", 0))),
				"refund": i18n.format_float(float(state.get("focused_refund", 0.0)), 0),
			}))
		return str(i18n.t("base.ui.pedestrian.chip_remove_none"))
	if not bool(state.get("has_start", false)):
		return str(i18n.t("base.ui.pedestrian.enter"))
	if not bool(state.get("valid", false)):
		return str(i18n.t("base.ui.pedestrian.failed", {
			"reason": _pedestrian_reason_text(str(state.get("reason", "unknown"))),
		}))
	return _pedestrian_ready_line(state)


func _pedestrian_done_text(result: Dictionary) -> String:
	var path = result.get("path", {})
	var kind := "footpath"
	var length := 0
	if path is Dictionary:
		kind = str((path as Dictionary).get("kind", kind))
		length = int((path as Dictionary).get("length_m", 0))
	return str(i18n.t("base.ui.pedestrian.done", {
		"kind": _pedestrian_kind_text(kind),
		"length": i18n.format_int(length),
		"cost": i18n.format_float(float(result.get("cost", 0.0)), 0),
	}))


func _toggle_pedestrian_tool() -> bool:
	if mode != "mayor" or _editing_blocked() or pedestrian_tool == null:
		return false
	if pedestrian_tool.is_armed():
		return _cancel_pedestrian()
	if building_move != null and building_move.is_armed():
		_cancel_building_move()
	if terraform_tool != null and terraform_tool.is_armed():
		_cancel_terraform()
	if bulldoze_mode:
		_cancel_bulldoze()
	if stamp_mode:
		_exit_stamp_mode()
	if zone_mode:
		_exit_zone_mode()
	if road_mode:
		_exit_road_mode()
	if lot_mode:
		lot_mode = false
		lot_start = Vector2i(-999999, -999999)
	target_x = float(floori(target_x))
	target_z = float(floori(target_z))
	if not pedestrian_tool.arm():
		_set_modal(i18n.t("base.ui.pedestrian.unavailable"), true)
		return false
	_set_modal(i18n.t("base.ui.pedestrian.enter"), false)
	_refresh_pedestrian()
	_update_hud()
	return true


func _cancel_pedestrian() -> bool:
	if pedestrian_tool == null or not pedestrian_tool.is_armed():
		return false
	if pedestrian_tool.has_run():
		pedestrian_tool.cancel_run()
	else:
		pedestrian_tool.cancel()
	_set_modal(i18n.t("base.ui.pedestrian.cancelled"), false)
	_refresh_pedestrian()
	_update_hud()
	return true


func _pedestrian_removed_text(result: Dictionary) -> String:
	return str(i18n.t("base.ui.pedestrian.removed", {
		"refund": i18n.format_float(float(result.get("refund", 0.0)), 0),
	}))


func _pedestrian_pad_accept() -> bool:
	if pedestrian_tool == null or not pedestrian_tool.is_armed():
		return false
	var cell := Vector2i(floori(target_x), floori(target_z))
	return _pedestrian_apply_at(cell)


func _pedestrian_apply_at(cell: Vector2i) -> bool:
	if pedestrian_tool == null or not pedestrian_tool.is_armed():
		return false
	var remove_mode: bool = pedestrian_tool.remove_mode()
	var result: Dictionary = pedestrian_tool.accept_at(cell)
	if bool(result.get("started", false)):
		_set_modal(_pedestrian_status_text(), false)
		_refresh_pedestrian()
		return true
	if not bool(result.get("ok", false)):
		var reason := str(result.get("error_code", result.get("reason", "blocked")))
		var key := "base.ui.pedestrian.remove_failed" if remove_mode \
			else "base.ui.pedestrian.failed"
		_set_modal(i18n.t(key, {
			"reason": _pedestrian_reason_text(reason),
		}), true)
		_refresh_pedestrian()
		return false
	if bool(result.get("removed", false)) or remove_mode:
		_set_modal(_pedestrian_removed_text(result), false)
	else:
		_set_modal(_pedestrian_done_text(result), false)
	_refresh_pedestrian()
	_update_hud()
	return true


func _toggle_pedestrian_remove_mode() -> bool:
	if pedestrian_tool == null or not pedestrian_tool.is_armed():
		return false
	var remove_mode: bool = pedestrian_tool.toggle_remove_mode()
	_set_modal(
		i18n.t("base.ui.pedestrian.enter_remove") if remove_mode
		else i18n.t("base.ui.pedestrian.enter"),
		false
	)
	_refresh_pedestrian()
	return remove_mode


func _pedestrian_pointer_down_cell(cell: Vector2i) -> bool:
	if pedestrian_tool == null or not pedestrian_tool.is_armed():
		return false
	if pedestrian_tool.remove_mode():
		return _pedestrian_apply_at(cell)
	if pedestrian_tool.has_run():
		return _pedestrian_pointer_up_cell(cell)
	pedestrian_tool.start_run(cell)
	_set_modal(_pedestrian_status_text(), false)
	_refresh_pedestrian()
	return true


func _pedestrian_pointer_move_cell(cell: Vector2i) -> bool:
	if pedestrian_tool == null or not pedestrian_tool.is_armed():
		return false
	if pedestrian_tool.remove_mode():
		if not pedestrian_tool.set_hover(cell):
			return false
		_set_modal(_pedestrian_status_text(), false)
		_refresh_pedestrian()
		return true
	if not pedestrian_tool.has_run():
		return false
	if not pedestrian_tool.pointer_move(cell):
		return false
	_set_modal(_pedestrian_status_text(), not pedestrian_tool.preview_valid())
	_refresh_pedestrian()
	return true


func _pedestrian_pointer_up_cell(cell: Vector2i) -> bool:
	if pedestrian_tool == null or not pedestrian_tool.is_armed() \
			or not pedestrian_tool.has_run():
		return false
	var ok: bool = pedestrian_tool.pointer_up(cell)
	if ok:
		_set_modal(_pedestrian_done_text(pedestrian_tool.last_result()), false)
	elif pedestrian_tool.has_run():
		var state: Dictionary = pedestrian_tool.state()
		var reason := str(state.get("last_error", state.get("reason", "blocked")))
		if reason == "":
			reason = str(state.get("reason", "blocked"))
		_set_modal(i18n.t("base.ui.pedestrian.failed", {
			"reason": _pedestrian_reason_text(reason),
		}), true)
	_refresh_pedestrian()
	_update_hud()
	return true


func _toggle_pedestrian_kind() -> String:
	if pedestrian_tool == null or not pedestrian_tool.is_armed():
		return ""
	var kind: String = pedestrian_tool.cycle_kind()
	_set_modal(_pedestrian_status_text(), false)
	_refresh_pedestrian()
	return kind


func _refresh_pedestrian_cell() -> void:
	if pedestrian_tool == null or not pedestrian_tool.is_armed():
		return
	if pedestrian_tool.has_run() or pedestrian_tool.remove_mode():
		pass
	if not pedestrian_tool.set_hover(Vector2i(floori(target_x), floori(target_z))):
		return
	if pedestrian_tool.has_run():
		_set_modal(_pedestrian_status_text(), not pedestrian_tool.preview_valid())
	elif pedestrian_tool.remove_mode():
		_set_modal(_pedestrian_status_text(), false)
	_refresh_pedestrian()
	_refresh_pedestrian_overlay()


func _refresh_pedestrian_state() -> void:
	if pedestrian_tool == null:
		return
	pedestrian_tool.refresh_network()
	_refresh_pedestrian()


func _refresh_pedestrian() -> void:
	if pedestrian_chip == null or pedestrian_tool == null:
		return
	var state: Dictionary = pedestrian_tool.state()
	var path_count := int(state.get("paths", 0))
	var armed := bool(state.get("armed", false))
	pedestrian_chip.visible = armed or path_count > 0
	if not pedestrian_chip.visible:
		pedestrian_chip_label.text = ""
		return
	var line := ""
	if armed:
		if bool(state.get("remove_mode", false)):
			if bool(state.get("focus_valid", false)):
				line = str(i18n.t("base.ui.pedestrian.chip_remove_ready", {
					"kind": _pedestrian_kind_text(str(state.get("focused_kind", "footpath"))),
					"id": i18n.format_int(int(state.get("focused_id", 0))),
					"refund": i18n.format_float(float(state.get("focused_refund", 0.0)), 0),
				}))
			else:
				line = str(i18n.t("base.ui.pedestrian.chip_remove_none"))
		elif bool(state.get("has_start", false)) and int(state.get("length_m", 0)) > 0:
			if bool(state.get("valid", false)):
				line = _pedestrian_ready_line(state)
			else:
				line = str(i18n.t("base.ui.pedestrian.chip_blocked", {
					"kind": _pedestrian_kind_text(str(state.get("kind", "footpath"))),
					"reason": _pedestrian_reason_text(str(state.get("reason", "unknown"))),
				}))
		else:
			line = str(i18n.t("base.ui.pedestrian.chip_armed", {
				"kind": _pedestrian_kind_text(str(state.get("kind", "footpath"))),
			}))
	else:
		line = str(i18n.t("base.ui.pedestrian.chip_idle", {
			"paths": i18n.format_int(path_count),
		}))
	var network := str(i18n.t("base.ui.pedestrian.overlay_line", {
		"time": i18n.format_float(float(state.get("walk_time_s", 0.0)), 1),
		"share": i18n.format_float(float(state.get("shortcut_share", 0.0)) * 100.0, 0),
		"paths": i18n.format_int(path_count),
	}))
	var text := "%s\n%s" % [line, network]
	pedestrian_chip_label.text = text
	var a11y := _a11y_clip(i18n.t("base.ui.pedestrian.a11y", {
		"hint": text.replace("\n", " · "),
	}))
	pedestrian_chip_label.accessibility_name = a11y
	pedestrian_chip_label.accessibility_description = a11y
	_refresh_pedestrian_overlay()


## Modal blueprint picker. Rows are the editor's content-addressed library
## packages, so a pad player can choose a blueprint without leaving the world.
func _setup_library_picker(layer: CanvasLayer) -> void:
	_library_picker_root = Control.new()
	_library_picker_root.name = "BlueprintLibraryPicker"
	_library_picker_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_library_picker_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_library_picker_root.visible = false
	layer.add_child(_library_picker_root)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.0, 0.0, 0.0, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_library_picker_root.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_library_picker_root.add_child(center)

	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.custom_minimum_size = Vector2(520.0, 0.0)
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color(0.07, 0.09, 0.12, 0.97)
	panel_style.border_color = Color(0.98, 0.78, 0.25, 0.7)
	panel_style.set_border_width_all(1)
	panel_style.set_corner_radius_all(8)
	panel_style.set_content_margin_all(20)
	panel.add_theme_stylebox_override("panel", panel_style)
	center.add_child(panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 8)
	panel.add_child(column)

	var title := Label.new()
	title.name = "Title"
	title.text = i18n.t("base.ui.world.library.title")
	title.add_theme_font_size_override("font_size", 20)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(title)

	_library_picker_status = Label.new()
	_library_picker_status.name = "Status"
	_library_picker_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_library_picker_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(_library_picker_status)

	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.custom_minimum_size = Vector2(470.0, 220.0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	column.add_child(scroll)

	_library_picker_list = VBoxContainer.new()
	_library_picker_list.name = "Rows"
	_library_picker_list.add_theme_constant_override("separation", 6)
	scroll.add_child(_library_picker_list)

	var hint := Label.new()
	hint.name = "Hint"
	hint.text = i18n.t("base.ui.world.library.hint")
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.add_theme_color_override("font_color", Color(0.66, 0.72, 0.8))
	column.add_child(hint)

	_library_picker_close = Button.new()
	_library_picker_close.name = "LibraryClose"
	_library_picker_close.text = i18n.t("base.ui.world.library.close")
	_library_picker_close.focus_mode = Control.FOCUS_ALL
	_library_picker_close.custom_minimum_size = Vector2(0.0, 38.0)
	_library_picker_close.pressed.connect(_close_library_picker)
	column.add_child(_library_picker_close)


## One focus owner at every step. If the current owner is gone, hidden, or not
## focusable, take focus with `preferred` or the build strip. Kept on the world
## scene (not an autoload) because it owns these controls.
func _ensure_focus_owner(preferred: Control = null) -> bool:
	if not is_inside_tree() or get_viewport() == null:
		return false
	var owner := get_viewport().gui_get_focus_owner()
	if owner != null and is_instance_valid(owner) and owner.is_inside_tree() \
		and owner.is_visible_in_tree() and owner.focus_mode != Control.FOCUS_NONE:
		return true
	var target := preferred
	if target == null or not is_instance_valid(target) or not target.is_inside_tree() \
		or not target.is_visible_in_tree() or target.focus_mode == Control.FOCUS_NONE:
		target = _build_pad
	if target == null or not is_instance_valid(target) or not target.is_inside_tree() \
		or not target.is_visible_in_tree() or target.focus_mode == Control.FOCUS_NONE:
		return false
	target.grab_focus()
	return get_viewport().gui_get_focus_owner() == target


func _focus_owner_ok() -> bool:
	if not is_inside_tree() or get_viewport() == null:
		return false
	var owner := get_viewport().gui_get_focus_owner()
	return owner != null and is_instance_valid(owner) and owner.is_inside_tree() \
		and owner.is_visible_in_tree() and owner.focus_mode != Control.FOCUS_NONE


# --- Gamepad build loop ----------------------------------------------------

## Synthetic/smoke entry point plus the shared dispatcher for live joypad input.
## Only pad actions are accepted; keyboard and mouse behavior is unchanged.
func gamepad_action(action: String) -> Dictionary:
	_dispatch_gamepad(action)
	return gamepad_snapshot()


func gamepad_snapshot() -> Dictionary:
	return {
		"active": _gamepad_active,
		"last_action": _last_gamepad_action,
		"focus": str(get_viewport().gui_get_focus_owner().name) \
			if get_viewport() != null and get_viewport().gui_get_focus_owner() != null else "",
		"focus_ok": _focus_owner_ok(),
		"library_open": _library_picker_open,
		"library_rows": _library_rows.size(),
		"library_selection": _library_selection,
		"target_x": target_x,
		"target_z": target_z,
		"rotation": rotation_deg,
		"placements": core.world_placement_count() if core != null else -1,
		"pause_open": pause_menu != null and pause_menu.is_open(),
	}


func _input(event: InputEvent) -> void:
	# The research tree is modal: pad navigation, A/B, and MISC3 belong to its
	# focus ring before GUI focus or the build dispatcher.
	if research_panel != null and research_panel.is_open():
		if event is InputEventJoypadButton or event is InputEventJoypadMotion:
			var research_action := _gamepad_action_for_event(event)
			if research_action == "research":
				_toggle_research_panel()
			elif not research_action.is_empty():
				research_panel.handle_pad(research_action)
			get_viewport().set_input_as_handled()
			return
		if event is InputEventKey or event is InputEventMouseButton:
			return
	# The build catalog is modal in Mayor view: pad navigation and B belong to
	# its focus ring before GUI focus or the build dispatcher.
	if build_catalog != null and build_catalog.is_open():
		if event is InputEventJoypadButton or event is InputEventJoypadMotion:
			var catalog_action := _gamepad_action_for_event(event)
			if not catalog_action.is_empty():
				build_catalog.handle_pad(catalog_action)
			get_viewport().set_input_as_handled()
			return
		if event is InputEventKey or event is InputEventMouseButton:
			return
	# The achievements panel is modal: pad navigation and B belong to its focus
	# ring before GUI focus or the build dispatcher.
	if achievements_panel != null and achievements_panel.is_open():
		if event is InputEventJoypadButton or event is InputEventJoypadMotion:
			var achievement_action := _gamepad_action_for_event(event)
			if not achievement_action.is_empty():
				achievements_panel.handle_pad(achievement_action)
			get_viewport().set_input_as_handled()
			return
		if event is InputEventKey or event is InputEventMouseButton:
			return
	# The overlay data table is modal in Mayor and photo modes: pad navigation
	# and B belong to its focus ring before GUI focus or the build dispatcher.
	if data_table != null and data_table.is_open():
		if event is InputEventJoypadButton or event is InputEventJoypadMotion:
			var table_action := _gamepad_action_for_event(event)
			if not table_action.is_empty():
				data_table.handle_pad(table_action)
			get_viewport().set_input_as_handled()
			return
		if event is InputEventKey or event is InputEventMouseButton:
			return
	if events_panel != null and events_panel.is_open():
		if event is InputEventJoypadButton or event is InputEventJoypadMotion:
			var events_action := _gamepad_action_for_event(event)
			if not events_action.is_empty():
				events_panel.handle_pad(events_action)
			get_viewport().set_input_as_handled()
			return
		if event is InputEventKey or event is InputEventMouseButton:
			return
	if land_value_panel != null and land_value_panel.is_open():
		if event is InputEventJoypadButton or event is InputEventJoypadMotion:
			var land_action := _gamepad_action_for_event(event)
			if not land_action.is_empty():
				land_value_panel.handle_pad(land_action)
			get_viewport().set_input_as_handled()
			return
		if event is InputEventKey or event is InputEventMouseButton:
			return
	if district_policy_panel != null and district_policy_panel.is_open():
		if event is InputEventJoypadButton or event is InputEventJoypadMotion:
			var policy_panel_action := _gamepad_action_for_event(event)
			if not policy_panel_action.is_empty():
				district_policy_panel.handle_pad(policy_panel_action)
			get_viewport().set_input_as_handled()
			return
		if event is InputEventKey or event is InputEventMouseButton:
			return
	# The photo gallery is modal inside photo mode: it takes its keys and pads
	# here, before GUI focus navigation, so arrows drive the thumbnail grid and
	# never fall through to the camera or the build dispatcher.
	if photo_mode != null and photo_mode.is_active() and photo_gallery != null:
		if photo_gallery.is_open():
			if _handle_photo_gallery_event(event):
				get_viewport().set_input_as_handled()
				return
		elif event is InputEventJoypadButton \
				and (event as InputEventJoypadButton).pressed \
				and (event as InputEventJoypadButton).button_index == JOY_BUTTON_Y:
			_open_photo_gallery()
			get_viewport().set_input_as_handled()
			return
	if event is InputEventMouseMotion and bus_mode and bus_drag_active \
			and not (pause_menu != null and pause_menu.is_open()) \
			and not (controls_help != null and controls_help.is_open()):
		_bus_pointer_move(event.position)
		return
	if event is InputEventMouseMotion and bus_mode \
			and not (pause_menu != null and pause_menu.is_open()) \
			and not (controls_help != null and controls_help.is_open()):
		_bus_pointer_hover(event.position)
	if event is InputEventMouseMotion and road_mode and road_drag_active \
			and not (pause_menu != null and pause_menu.is_open()) \
			and not (controls_help != null and controls_help.is_open()):
		_road_pointer_move(event.position)
		return
	if event is InputEventMouseMotion and pedestrian_tool != null \
			and pedestrian_tool.is_armed() \
			and (pedestrian_tool.has_run() or pedestrian_tool.remove_mode()) \
			and not (pause_menu != null and pause_menu.is_open()) \
			and not (controls_help != null and controls_help.is_open()):
		_pedestrian_pointer_move_cell(_road_cell_at(event.position))
		return
	if event is InputEventMouseMotion and zone_mode and zone_drag_active \
			and not (pause_menu != null and pause_menu.is_open()) \
			and not (controls_help != null and controls_help.is_open()):
		_zone_pointer_move(event.position)
		return
	if event is InputEventMouseMotion and bulldoze_mode and bulldoze_drag_active \
			and not (pause_menu != null and pause_menu.is_open()) \
			and not (controls_help != null and controls_help.is_open()):
		_bulldoze_drag_hover_at(_bulldoze_drag_cell_at(event.position))
		return
	if not (event is InputEventJoypadButton or event is InputEventJoypadMotion):
		return
	if pause_menu != null and pause_menu.is_open():
		return
	if controls_help != null and controls_help.is_open():
		return
	if settlement_screen_visible or settlement_rename_visible:
		return
	# While the first-hour card owns focus, leave D-pad/A/B to Godot's GUI
	# navigation so the pad can reach Collapse and Skip guide.
	if first_hour_guide != null and first_hour_guide.focus_inside():
		return
	# L3 enters/leaves photo mode. It is consumed before the build dispatcher,
	# and while the mode is active every other pad action is swallowed.
	if event is InputEventJoypadButton:
		var pad_button := event as InputEventJoypadButton
		if pad_button.pressed and pad_button.button_index == PHOTO_PAD_BUTTON:
			_toggle_photo_mode()
			get_viewport().set_input_as_handled()
			return
	if photo_mode != null and photo_mode.is_active():
		if event is InputEventJoypadButton:
			var lens_button := event as InputEventJoypadButton
			if lens_button.pressed:
				match lens_button.button_index:
					JOY_BUTTON_DPAD_LEFT:
						photo_mode.adjust_fov(-1)
					JOY_BUTTON_DPAD_RIGHT:
						photo_mode.adjust_fov(1)
					JOY_BUTTON_DPAD_UP:
						photo_mode.adjust_tilt(1)
					JOY_BUTTON_DPAD_DOWN:
						photo_mode.adjust_tilt(-1)
					JOY_BUTTON_LEFT_SHOULDER:
						photo_mode.adjust_time(-1)
					JOY_BUTTON_RIGHT_SHOULDER:
						photo_mode.adjust_time(1)
		return
	# Read-only minimap zoom: pad LT/RT while the panel is open. Both trigger
	# axes are unused elsewhere, and this runs after the modal gates above.
	if minimap != null and minimap.handle_pad(event):
		get_viewport().set_input_as_handled()
		return
	# Standalone LB/RB taps toggle the heatmap and cycle its metric. This is
	# checked before the camera-preset chord so a clean tap is consumed here,
	# while a shoulder + D-pad press still reaches `_handle_camera_preset_pad_event`.
	if _handle_heatmap_pad_event(event):
		get_viewport().set_input_as_handled()
		return
	# Shoulder + D-pad is the pad equivalent of Ctrl/Shift+1..4. Focus does not
	# matter here: `_input` runs before GUI focus routing, and a plain D-pad
	# press falls through to the existing ghost-movement dispatcher.
	if _handle_camera_preset_pad_event(event):
		get_viewport().set_input_as_handled()
		return
	var action := _gamepad_action_for_event(event)
	if action.is_empty():
		return
	if _dispatch_gamepad(action):
		get_viewport().set_input_as_handled()


func _gamepad_action_for_event(event: InputEvent) -> String:
	if event is InputEventJoypadButton:
		var button := event as InputEventJoypadButton
		if not button.pressed:
			return ""
		match button.button_index:
			JOY_BUTTON_A:
				return "ui_accept"
			JOY_BUTTON_B:
				return "ui_cancel"
			JOY_BUTTON_X:
				return "rotate"
			JOY_BUTTON_Y:
				return "library"
			JOY_BUTTON_START:
				return "save"
			JOY_BUTTON_BACK:
				return "time_focus"
			JOY_BUTTON_RIGHT_STICK:
				return "guide"
			JOY_BUTTON_RIGHT_SHOULDER:
				return "detail"
			JOY_BUTTON_MISC1:
				return "bus_markers"
			JOY_BUTTON_MISC2:
				return "stalled_sites"
			JOY_BUTTON_MISC3:
				return "research"
			JOY_BUTTON_DPAD_UP:
				return "ui_up"
			JOY_BUTTON_DPAD_DOWN:
				return "ui_down"
			JOY_BUTTON_DPAD_LEFT:
				return "ui_left"
			JOY_BUTTON_DPAD_RIGHT:
				return "ui_right"
		for action in GAMEPAD_ACTIONS:
			# Project overrides may omit the optional build actions; probing a
			# missing action logs an engine error, so skip it instead of
			# treating absence as a match.
			if not InputMap.has_action(str(action)):
				continue
			if InputMap.event_is_action(button, action):
				return action
		return ""
	if event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		if motion.axis != JOY_AXIS_LEFT_X and motion.axis != JOY_AXIS_LEFT_Y:
			return ""
		if absf(motion.axis_value) < GAMEPAD_DEADZONE:
			_stick_held = false
			return ""
		if _stick_held:
			return ""
		_stick_held = true
		if motion.axis == JOY_AXIS_LEFT_X:
			return "ui_right" if motion.axis_value > 0.0 else "ui_left"
		return "ui_down" if motion.axis_value > 0.0 else "ui_up"
	return ""


func _dispatch_gamepad(action: String) -> bool:
	if not GAMEPAD_ACTIONS.has(action):
		return false
	if research_panel != null and research_panel.is_open():
		if action == "research":
			return _toggle_research_panel()
		return research_panel.handle_pad(action)
	if build_catalog != null and build_catalog.is_open():
		return build_catalog.handle_pad(action)
	if achievements_panel != null and achievements_panel.is_open():
		return achievements_panel.handle_pad(action)
	if district_policy_panel != null and district_policy_panel.is_open():
		return district_policy_panel.handle_pad(action)
	# The pad mirrors the keyboard contract: no build action runs in photo mode.
	if _editing_blocked():
		return false
	# The focused stalled-chip button consumes A/B itself so a focus user can
	# cycle with the pad without also placing a building underneath it.
	if stalled_action_button != null and is_instance_valid(stalled_action_button) \
			and get_viewport() != null \
			and get_viewport().gui_get_focus_owner() == stalled_action_button:
		if action == "ui_accept":
			stalled_action_button.pressed.emit()
			return true
		if action == "ui_cancel":
			if _build_pad != null and is_instance_valid(_build_pad) \
					and _build_pad.is_inside_tree() and _build_pad.is_visible_in_tree():
				_build_pad.grab_focus()
			else:
				_ensure_focus_owner()
			return true
	# B closes the selected-building card and returns focus to the build strip
	# before the normal cancel path can open the pause overlay.
	if citizen_detail != null and citizen_detail.is_open() and action == "ui_cancel":
		return _close_citizen_detail()
	if building_detail != null and building_detail.is_open() and action == "ui_cancel":
		# An open upgrade confirmation consumes B first; the card stays open.
		if building_detail.cancel_upgrade_confirm():
			return true
		return _close_building_detail()
	if pedestrian_tool != null and pedestrian_tool.is_armed():
		if action == "ui_cancel":
			return _cancel_pedestrian()
		if action == "ui_accept":
			return _pedestrian_pad_accept()
	if terraform_tool != null and terraform_tool.is_armed() and action == "ui_cancel":
		return _cancel_terraform()
	# B dismisses the coverage overlay first, mirroring the Esc chain.
	if service_coverage_visible and action == "ui_cancel":
		return _dismiss_service_coverage()
	var handled := false
	# While the time cluster owns focus, the normal pad navigation and A
	# belong to the GUI: let the event fall through instead of moving the
	# ghost or placing. B returns focus to the build strip (it does not open
	# the pause overlay from inside the cluster).
	if time_controls != null and time_controls.has_control_focus():
		if action in ["ui_up", "ui_down", "ui_left", "ui_right", "ui_accept"]:
			return false
		if action == "ui_cancel":
			if _build_pad != null:
				_build_pad.grab_focus()
			return not time_controls.has_control_focus()
	# The open citizen card owns cancel (close). While the F2 list is open and
	# the card is closed, Up/Down move the resident row and A opens the card;
	# the ghost does not move underneath it.
	if citizen_detail != null and citizen_detail.is_open():
		if action == "ui_accept":
			return citizen_detail.press_focused()
		if action in ["ui_up", "ui_down", "ui_left", "ui_right"]:
			return false
	elif citizen_visible:
		if action == "ui_up":
			return _move_citizen_selection(-1)
		if action == "ui_down":
			return _move_citizen_selection(1)
		if action == "ui_accept":
			return _open_selected_citizen_detail()
		if action == "ui_cancel":
			_close_citizen_panel()
			_ensure_focus_owner(_build_pad)
			return true
	if _library_picker_open:
		handled = _gamepad_library_dialog(action)
	elif pause_menu != null and pause_menu.is_open():
		handled = _gamepad_pause_dialog(action)
	elif dashboard_visible and dashboard_policy_button != null \
			and dashboard_policy_button.has_focus() \
			and DASHBOARD_POLICY_ROW_PAD_ACTIONS.has(action):
		if action == "ui_cancel":
			handled = _toggle_dashboard()
		elif action == "ui_accept":
			handled = _open_district_policy_panel()
		elif action == "ui_down" and budget_panel != null:
			handled = budget_panel.focus_first()
		elif action == "ui_up" and district_budget_panel != null \
				and district_budget_panel.row_count() > 0:
			handled = district_budget_panel.focus_last()
		elif action == "ui_up" and zone_mix_panel != null:
			handled = zone_mix_panel.focus_last()
		elif action == "ui_up" and demand_panel != null:
			handled = demand_panel.focus_last()
		else:
			handled = true
	elif dashboard_visible and budget_panel != null and budget_panel.has_row_focus() \
			and BUDGET_PANEL_PAD_ACTIONS.has(action):
		if action == "ui_cancel":
			handled = _toggle_dashboard()
		elif action == "ui_down" \
				and budget_panel.focused_index() == budget_panel.rows().size() - 1:
			if zone_growth_panel != null and zone_growth_panel.focus_first():
				handled = true
			elif maintenance_panel != null and maintenance_panel.focus_first():
				handled = true
			else:
				handled = false
		elif action == "ui_up" and budget_panel.focused_index() == 0:
			if dashboard_policy_button != null:
				handled = _focus_dashboard_policy_row()
			elif district_budget_panel != null and district_budget_panel.row_count() > 0:
				handled = district_budget_panel.focus_last()
			elif zone_mix_panel != null:
				handled = zone_mix_panel.focus_last()
			elif demand_panel != null:
				handled = demand_panel.focus_last()
		else:
			handled = budget_panel.handle_pad(action)
	elif dashboard_visible and district_budget_panel != null \
			and district_budget_panel.has_row_focus() \
			and DISTRICT_BUDGET_PANEL_PAD_ACTIONS.has(action):
		if action == "ui_cancel":
			handled = _toggle_dashboard()
		elif action == "ui_up" and district_budget_panel.focused_index() == 0:
			if zone_mix_panel != null:
				handled = zone_mix_panel.focus_last()
			elif demand_panel != null:
				handled = demand_panel.focus_last()
		elif action == "ui_down" \
				and district_budget_panel.focused_index() \
					== district_budget_panel.rows().size() - 1:
			if dashboard_policy_button != null:
				handled = _focus_dashboard_policy_row()
			elif budget_panel != null:
				handled = budget_panel.focus_first()
		else:
			handled = district_budget_panel.handle_pad(action)
	elif dashboard_visible and zone_mix_panel != null and zone_mix_panel.has_row_focus() \
			and ZONE_MIX_PANEL_PAD_ACTIONS.has(action):
		if action == "ui_cancel":
			handled = _toggle_dashboard()
		elif action == "ui_up" and zone_mix_panel.focused_index() == 0 \
				and demand_panel != null:
			handled = demand_panel.focus_last()
		elif action == "ui_down" \
				and zone_mix_panel.focused_index() == zone_mix_panel.rows().size() - 1:
			if district_budget_panel != null \
					and district_budget_panel.row_count() > 0:
				handled = district_budget_panel.focus_first()
			elif dashboard_policy_button != null:
				handled = _focus_dashboard_policy_row()
			elif budget_panel != null:
				handled = budget_panel.focus_first()
		else:
			handled = zone_mix_panel.handle_pad(action)
	elif dashboard_visible and zone_growth_panel != null \
			and zone_growth_panel.has_control_focus() \
			and ZONE_GROWTH_PANEL_PAD_ACTIONS.has(action):
		if action == "ui_cancel" and not zone_growth_panel.confirm_open():
			handled = _toggle_dashboard()
		elif action == "ui_up" and not zone_growth_panel.confirm_open():
			handled = budget_panel != null and budget_panel.focus_last()
		elif action in ["ui_left", "ui_right"] \
				and not zone_growth_panel.confirm_open():
			handled = true
		elif action == "ui_down" and not zone_growth_panel.confirm_open():
			if maintenance_panel != null and maintenance_panel.focus_first():
				handled = true
			else:
				handled = true
		else:
			handled = zone_growth_panel.handle_pad(action)
	elif dashboard_visible and maintenance_panel != null \
			and maintenance_panel.has_control_focus() \
			and MAINTENANCE_PANEL_PAD_ACTIONS.has(action):
		if action == "ui_cancel" and not maintenance_panel.confirm_open():
			handled = _toggle_dashboard()
		elif action == "ui_up" and not maintenance_panel.confirm_open():
			if zone_growth_panel != null and zone_growth_panel.focus_first():
				handled = true
			else:
				handled = budget_panel != null and budget_panel.focus_last()
		elif action in ["ui_left", "ui_right"] \
				and not maintenance_panel.confirm_open():
			handled = true
		elif action == "ui_down" and not maintenance_panel.confirm_open():
			if advisor_panel != null and advisor_panel.count() > 0:
				handled = advisor_panel.focus_first()
			else:
				handled = maintenance_panel.focus_first()
		else:
			handled = maintenance_panel.handle_pad(action)
	elif dashboard_visible and advisor_panel != null and advisor_panel.has_row_focus() \
			and ADVISOR_PANEL_PAD_ACTIONS.has(action):
		if action == "ui_cancel":
			handled = _toggle_dashboard()
		elif action == "ui_up" and advisor_panel.focused_index() == 0:
			if maintenance_panel != null and maintenance_panel.focus_first():
				handled = true
			elif budget_panel != null:
				handled = budget_panel.focus_last()
		elif action == "ui_accept":
			handled = advisor_panel.handle_accept()
		else:
			handled = advisor_panel.handle_pad(action)
	elif dashboard_visible and demand_panel != null and demand_panel.has_row_focus() \
			and DEMAND_PANEL_PAD_ACTIONS.has(action):
		if action == "ui_cancel":
			handled = _toggle_dashboard()
		elif action == "ui_down" \
				and demand_panel.focused_index() == demand_panel.rows().size() - 1:
			if zone_mix_panel != null:
				handled = zone_mix_panel.focus_first()
			elif district_budget_panel != null and district_budget_panel.row_count() > 0:
				handled = district_budget_panel.focus_first()
			elif dashboard_policy_button != null:
				handled = _focus_dashboard_policy_row()
			elif budget_panel != null:
				handled = budget_panel.focus_first()
		else:
			handled = demand_panel.handle_pad(action)
	else:
		match action:
			"research":
				handled = _toggle_research_panel()
			"ui_up":
				handled = _move_ghost(0.0, -1.0)
				if handled and bus_mode:
					_refresh_bus_ghost()
				if handled and zone_mode:
					handled = _zone_pad_stroke()
				if handled and bulldoze_mode and bulldoze_drag_active:
					handled = _bulldoze_drag_pad_stroke()
			"ui_down":
				handled = _move_ghost(0.0, 1.0)
				if handled and bus_mode:
					_refresh_bus_ghost()
				if handled and zone_mode:
					handled = _zone_pad_stroke()
				if handled and bulldoze_mode and bulldoze_drag_active:
					handled = _bulldoze_drag_pad_stroke()
			"ui_left":
				handled = _move_ghost(-1.0, 0.0)
				if handled and bus_mode:
					_refresh_bus_ghost()
				if handled and zone_mode:
					handled = _zone_pad_stroke()
				if handled and bulldoze_mode and bulldoze_drag_active:
					handled = _bulldoze_drag_pad_stroke()
			"ui_right":
				handled = _move_ghost(1.0, 0.0)
				if handled and bus_mode:
					_refresh_bus_ghost()
				if handled and zone_mode:
					handled = _zone_pad_stroke()
				if handled and bulldoze_mode and bulldoze_drag_active:
					handled = _bulldoze_drag_pad_stroke()
			"ui_accept":
				if pedestrian_tool != null and pedestrian_tool.is_armed():
					handled = _pedestrian_pad_accept()
				elif terraform_tool != null and terraform_tool.is_armed():
					handled = _confirm_terraform()
				elif building_move != null and building_move.is_armed():
					handled = _confirm_building_move()
				elif bus_mode:
					handled = _bus_accept_primary()
				elif zone_mode:
					handled = _zone_pad_accept()
				elif road_mode:
					handled = _road_pad_accept()
				elif bulldoze_mode:
					handled = _bulldoze_pad_accept()
				else:
					handled = _place_at_target()
			"ui_cancel":
				# B exits stamp first, then cancels an armed tool, then opens
				# the pause overlay. One arm per intent; no duplicate match.
				if pedestrian_tool != null and pedestrian_tool.is_armed():
					handled = _cancel_pedestrian()
				elif terraform_tool != null and terraform_tool.is_armed():
					handled = _cancel_terraform()
				elif building_move != null and building_move.is_armed():
					handled = _cancel_building_move()
				elif bus_mode:
					handled = _bus_cancel_action()
				elif stamp_mode:
					handled = _exit_stamp_mode()
				elif road_mode:
					handled = _road_pad_cancel()
				elif bulldoze_mode:
					handled = _cancel_bulldoze()
				else:
					handled = _open_pause_menu()
			"rotate":
				if pedestrian_tool != null and pedestrian_tool.is_armed():
					# Paths are axis-aligned; rotate is unused while armed.
					handled = true
				elif terraform_tool != null and terraform_tool.is_armed():
					terraform_tool.toggle_mode()
					_refresh_terraform()
					handled = true
				elif building_move != null and building_move.is_armed():
					handled = building_move.rotate_ghost()
					_refresh_building_move()
				else:
					handled = _rotate_placement()
			"library":
				if pedestrian_tool != null and pedestrian_tool.is_armed():
					_toggle_pedestrian_kind()
					handled = true
				elif terraform_tool != null and terraform_tool.is_armed():
					terraform_tool.cycle_radius()
					_refresh_terraform()
					handled = true
				elif road_mode:
					_cycle_road_tier()
					handled = true
				else:
					handled = _open_library_picker()
			"save":
				handled = _open_pause_menu()
			"bulldoze":
				if pedestrian_tool != null and pedestrian_tool.is_armed():
					_toggle_pedestrian_remove_mode()
					handled = true
				elif terraform_tool != null and terraform_tool.is_armed():
					terraform_tool.adjust_radius(-TerraformTool.RADIUS_STEP_M)
					_refresh_terraform()
					handled = true
				else:
					handled = _toggle_bulldoze_mode()
			"time_focus":
				handled = time_controls != null and time_controls.focus_first()
			"guide":
				if terraform_tool != null and terraform_tool.is_armed():
					terraform_tool.adjust_target(-TerraformTool.TARGET_STEP_M)
					_refresh_terraform()
					handled = true
				else:
					handled = _focus_first_hour_guide()
			"detail":
				if terraform_tool != null and terraform_tool.is_armed():
					terraform_tool.adjust_target(TerraformTool.TARGET_STEP_M)
					_refresh_terraform()
					handled = true
				else:
					handled = _focus_detail_card()
			"bus_markers":
				_toggle_bus_markers()
				handled = true
			"stalled_sites":
				handled = _activate_stalled_site()
	if handled:
		_gamepad_active = action != "ui_cancel"
		_last_gamepad_action = action
		if action != "time_focus":
			_ensure_focus_owner()
	return handled


func _gamepad_pause_dialog(action: String) -> bool:
	if pause_menu == null:
		return false
	var button := -1
	match action:
		"ui_up":
			button = JOY_BUTTON_DPAD_UP
		"ui_down":
			button = JOY_BUTTON_DPAD_DOWN
		"ui_left":
			button = JOY_BUTTON_DPAD_LEFT
		"ui_right":
			button = JOY_BUTTON_DPAD_RIGHT
		"ui_accept":
			button = JOY_BUTTON_A
		"ui_cancel":
			button = JOY_BUTTON_B
	if button < 0:
		return false
	return pause_menu.handle_joy_button(button)


func _move_ghost(dx: float, dz: float) -> bool:
	if mode != "mayor":
		return false
	target_x += dx * GAMEPAD_GHOST_STEP_M
	target_z += dz * GAMEPAD_GHOST_STEP_M
	# The mayor camera is the source of the ghost target every frame; move the
	# orbit target with the pad so `_process` does not snap the ghost back.
	if mayor_camera != null:
		mayor_camera.target.x = target_x
		mayor_camera.target.z = target_z
		var ground: float = core.world_height_at(SEED, target_x, target_z)
		if ground >= 0.0:
			mayor_camera.target.y = ground
		mayor_camera.refresh()
	_refresh_preview(true)
	if bulldoze_mode:
		_refresh_bulldoze_target(true)
	_refresh_building_move_cell()
	_refresh_terraform_cell()
	if bus_mode:
		_refresh_bus_ghost()
	return true


func _rotate_placement() -> bool:
	rotation_deg = (rotation_deg + 90) % 360
	_refresh_preview(true)
	return true


# --- Blueprint library picker ---------------------------------------------

func _open_library_picker() -> bool:
	if _library_picker_open:
		return true
	_refresh_library_rows()
	_library_picker_open = true
	_library_picker_root.visible = true
	if not _library_rows.is_empty():
		_library_selection = 0
		_library_rows[0].grab_focus()
	else:
		_library_picker_close.grab_focus()
	_ensure_focus_owner(_library_picker_close if _library_rows.is_empty() else _library_rows[0])
	return true


func _close_library_picker() -> void:
	if not _library_picker_open:
		return
	_library_picker_open = false
	_library_picker_root.visible = false
	_ensure_focus_owner()


func _refresh_library_rows() -> void:
	for row in _library_rows:
		if is_instance_valid(row):
			_library_picker_list.remove_child(row)
			row.queue_free()
	_library_rows.clear()
	_library_selection = 0
	var catalog: Dictionary = MpPlacementUi.load_catalog(core, _library_root)
	if not bool(catalog.get("ok", false)):
		_library_picker_status.text = i18n.t("base.ui.world.library.error", {
			"code": str(catalog.get("error", "catalog_failed")),
		})
		return
	var entries: Array = catalog.get("entries", [])
	_library_picker_status.text = i18n.t("base.ui.world.library.empty") \
		if entries.is_empty() else i18n.t("base.ui.world.library.count", {
			"count": i18n.format_int(entries.size()),
		})
	for index in mini(entries.size(), LIBRARY_MAX_ROWS):
		var entry: Dictionary = entries[index]
		var hash := str(entry.get("hash", ""))
		var base := hash.trim_prefix(MpPlacementUi.BLUEPRINT_HASH_PREFIX)
		var path := _library_root.path_join(base.substr(0, 2)).path_join(base + ".tsbp")
		var row := Button.new()
		row.name = "Blueprint%d" % index
		row.text = "%s · %s" % [str(entry.get("name", hash)), base.substr(0, 8)]
		row.alignment = HORIZONTAL_ALIGNMENT_LEFT
		row.focus_mode = Control.FOCUS_ALL
		row.custom_minimum_size = Vector2(0.0, 38.0)
		row.set_meta("path", path)
		row.accessibility_name = row.text
		row.pressed.connect(_on_library_row_pressed.bind(path))
		_library_picker_list.add_child(row)
		_library_rows.append(row)
	_wire_library_focus()


func _wire_library_focus() -> void:
	var ring: Array[Control] = []
	ring.append_array(_library_rows)
	ring.append(_library_picker_close)
	for index in ring.size():
		var previous := ring[(index - 1 + ring.size()) % ring.size()]
		var next := ring[(index + 1) % ring.size()]
		ring[index].focus_neighbor_top = previous.get_path()
		ring[index].focus_neighbor_bottom = next.get_path()


func _gamepad_library_dialog(action: String) -> bool:
	match action:
		"ui_up":
			_move_library_selection(-1)
			return true
		"ui_down":
			_move_library_selection(1)
			return true
		"ui_accept":
			_activate_library_selection()
			return true
		"ui_cancel":
			_close_library_picker()
			return true
	return true


func _move_library_selection(step: int) -> void:
	if _library_rows.is_empty():
		_library_picker_close.grab_focus()
		return
	_library_selection = posmod(_library_selection + step, _library_rows.size())
	_library_rows[_library_selection].grab_focus()


func _activate_library_selection() -> void:
	if _library_rows.is_empty():
		_close_library_picker()
		return
	var row := _library_rows[clampi(_library_selection, 0, _library_rows.size() - 1)]
	_on_library_row_pressed(str(row.get_meta("path", "")))


func _on_library_row_pressed(path: String) -> void:
	if path.is_empty():
		return
	blueprint_path = path
	if not _ensure_blueprint():
		_library_picker_status.text = i18n.t("base.ui.world.library.load_failed")
		return
	_refresh_preview(true)
	_close_library_picker()


func _setup_ghost() -> void:
	ghost = Node3D.new()
	ghost.name = "PlacementGhost"
	ghost.visible = false
	add_child(ghost)

	ghost_material = StandardMaterial3D.new()
	ghost_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ghost_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ghost_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	ghost_material.albedo_color = Color(0.2, 0.9, 0.4, 0.35)

	ghost_mesh = MeshInstance3D.new()
	ghost_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ghost_mesh.material_override = ghost_material
	ghost.add_child(ghost_mesh)

	ghost_foundation = MeshInstance3D.new()
	ghost_foundation.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ghost_foundation.visible = false
	var ghost_foundation_material := StandardMaterial3D.new()
	ghost_foundation_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ghost_foundation_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ghost_foundation_material.albedo_color = Color(0.3, 0.55, 0.3, 0.25)
	ghost_foundation.material_override = ghost_foundation_material
	ghost.add_child(ghost_foundation)

	placed_material = StandardMaterial3D.new()
	placed_material.albedo_color = Color(1.0, 1.0, 1.0)
	placed_material.vertex_color_use_as_albedo = true
	placed_material.roughness = 1.0
	placed_material.metallic = 0.0
	foundation_material = StandardMaterial3D.new()
	foundation_material.albedo_color = Color(0.45, 0.45, 0.42)
	foundation_material.roughness = 1.0
	foundation_material.metallic = 0.0
	construction_material = StandardMaterial3D.new()
	construction_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	construction_material.albedo_color = Color(0.95, 0.62, 0.25, 0.55)
	construction_material.roughness = 1.0
	construction_material.cull_mode = BaseMaterial3D.CULL_DISABLED

func _setup_selection() -> void:
	selection_box = MeshInstance3D.new()
	selection_box.name = "Selection"
	selection_box.visible = false
	selection_box.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.albedo_color = Color(1.0, 0.82, 0.2, 0.22)
	selection_box.material_override = material
	add_child(selection_box)

## Red target outline for bulldoze mode. Separate from the yellow selection
## box so a right-click selection and a demolition target can never be
## confused. It is a plain unshaded box; Reduced motion freezes the pulse.
func _setup_bulldoze() -> void:
	bulldoze_outline = MeshInstance3D.new()
	bulldoze_outline.name = "BulldozeTarget"
	bulldoze_outline.visible = false
	bulldoze_outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bulldoze_outline_material = StandardMaterial3D.new()
	bulldoze_outline_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	bulldoze_outline_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bulldoze_outline_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	bulldoze_outline_material.albedo_color = BULLDOZE_OUTLINE_COLOR
	bulldoze_outline_material.emission_enabled = true
	bulldoze_outline_material.emission = Color(0.95, 0.12, 0.10)
	bulldoze_outline_material.emission_energy_multiplier = BULLDOZE_OUTLINE_EMISSION
	bulldoze_outline.material_override = bulldoze_outline_material
	add_child(bulldoze_outline)
	bulldoze_drag_outline = MeshInstance3D.new()
	bulldoze_drag_outline.name = "BulldozeRect"
	bulldoze_drag_outline.visible = false
	bulldoze_drag_outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bulldoze_drag_outline.material_override = bulldoze_outline_material
	add_child(bulldoze_drag_outline)

func _setup_roads() -> void:
	road_root = Node3D.new()
	road_root.name = "Roads"
	add_child(road_root)
	road_tier_materials.clear()
	for tier in ROAD_TIERS:
		var material := StandardMaterial3D.new()
		material.albedo_color = ROAD_TIER_COLORS[tier]
		material.roughness = 1.0
		material.metallic = 0.0
		road_tier_materials[tier] = material
	road_material = road_tier_materials["dirt"]
	road_avenue_line_material = StandardMaterial3D.new()
	road_avenue_line_material.albedo_color = ROAD_AVENUE_LINE_COLOR
	road_avenue_line_material.roughness = 0.8
	road_avenue_line_material.metallic = 0.0
	_setup_road_preview()
	_setup_road_arrows()

## The drag preview is two fixed MultiMeshes (clear and blocked). Per-cell
## transforms change on a cursor move; the meshes, materials, and buffers do
## not. The clear pool switches from green to grey when the run as a whole is
## invalid, while the blocked pool stays red.
func _setup_road_preview() -> void:
	road_preview_mesh = BoxMesh.new()
	road_preview_mesh.size = Vector3(0.92, 0.16, 0.92)
	road_preview_material = _road_preview_material(ROAD_PREVIEW_VALID, true)
	road_preview_bad_material = _road_preview_material(ROAD_PREVIEW_INVALID, false)
	road_preview_multimesh = _road_preview_pool(road_preview_material, "RoadRunPreview")
	road_preview_bad_multimesh = _road_preview_pool(road_preview_bad_material, "RoadRunBlocked")

## One instanced cone per committed one-way segment, laid flat and yawed along
## the segment's stored start -> end direction. No asset is loaded: the mesh is
## a three-sided `CylinderMesh` and the pool is fixed, mirroring the preview.
func _setup_road_arrows() -> void:
	road_arrow_mesh = CylinderMesh.new()
	road_arrow_mesh.top_radius = 0.0
	road_arrow_mesh.bottom_radius = 0.38
	road_arrow_mesh.height = 1.5
	road_arrow_mesh.radial_segments = 3
	road_arrow_mesh.rings = 0
	road_arrow_material = StandardMaterial3D.new()
	road_arrow_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	road_arrow_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	road_arrow_material.albedo_color = ROAD_ARROW_COLOR
	road_arrow_multimesh = MultiMesh.new()
	road_arrow_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	road_arrow_multimesh.mesh = road_arrow_mesh
	road_arrow_multimesh.instance_count = MAX_ROAD_ARROWS
	road_arrow_multimesh.visible_instance_count = 0
	road_arrow_instance = MultiMeshInstance3D.new()
	road_arrow_instance.name = "RoadOneWayArrows"
	road_arrow_instance.multimesh = road_arrow_multimesh
	road_arrow_instance.material_override = road_arrow_material
	road_arrow_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	road_arrow_instance.visible = false
	road_root.add_child(road_arrow_instance)

## Rebuild the arrow pool from the bridge's road list. Reads only the `one_way`
## flag and the stored endpoints, so a two-way city draws zero instances.
func _refresh_road_arrows(roads: Array) -> void:
	if road_arrow_multimesh == null:
		return
	var count := 0
	for road in roads:
		if not bool(road.get("one_way", false)):
			continue
		if count >= MAX_ROAD_ARROWS:
			break
		var center: PackedFloat32Array = road.get("center", PackedFloat32Array())
		var start: PackedInt32Array = road.get("start", PackedInt32Array())
		var end: PackedInt32Array = road.get("end", PackedInt32Array())
		if center.size() != 2 or start.size() != 2 or end.size() != 2:
			continue
		var ground: float = core.world_height_at(SEED, center[0], center[1])
		if ground < 0.0:
			continue
		var direction := Vector3(float(end[0] - start[0]), 0.0, float(end[1] - start[1]))
		# The cone's tip is +Y; X+90° lays it along +Z, then yaw aims it.
		var basis := Basis(Vector3.UP, atan2(direction.x, direction.z)) \
			* Basis(Vector3.RIGHT, PI * 0.5)
		road_arrow_multimesh.set_instance_transform(
			count,
			Transform3D(basis, Vector3(center[0], ground + ROAD_ARROW_LIFT_M, center[1]))
		)
		count += 1
	road_arrow_multimesh.visible_instance_count = count
	road_arrow_instance.visible = road_mode and count > 0

func _road_preview_material(color: Color, pulse: bool) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = color
	material.emission_enabled = pulse
	material.emission = Color(0.15, 0.50, 0.20)
	material.emission_energy_multiplier = ROAD_PREVIEW_EMISSION if pulse else 0.0
	return material

func _road_preview_pool(material: StandardMaterial3D, instance_name: String) -> MultiMesh:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = road_preview_mesh
	multimesh.instance_count = MAX_ROAD_PREVIEW_CELLS
	multimesh.visible_instance_count = 0
	var instance := MultiMeshInstance3D.new()
	instance.name = instance_name
	instance.multimesh = multimesh
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	road_root.add_child(instance)
	return multimesh

func _setup_traffic() -> void:
	traffic_root = Node3D.new()
	traffic_root.name = "Traffic"
	add_child(traffic_root)
	for color in [Color(0.85, 0.2, 0.2), Color(0.2, 0.5, 0.85), Color(0.95, 0.8, 0.2), Color(0.9, 0.9, 0.9)]:
		var material := StandardMaterial3D.new()
		material.albedo_color = color
		material.roughness = 0.6
		material.metallic = 0.1
		traffic_materials.append(material)

func _rebuild_traffic() -> void:
	for node in traffic_cars.values():
		if is_instance_valid(node):
			node.free()
	traffic_cars.clear()
	traffic_stats = core.traffic_state(SEED)
	var roads: Dictionary = core.roads()
	for road in roads.get("roads", []):
		_add_traffic_car(road)

func _add_traffic_car(road: Dictionary) -> void:
	var id := int(road.get("id", -1))
	if id < 0 or traffic_cars.has(id):
		return
	var start: PackedInt32Array = road.get("start", PackedInt32Array())
	var end: PackedInt32Array = road.get("end", PackedInt32Array())
	var center: PackedFloat32Array = road.get("center", PackedFloat32Array())
	var length := float(road.get("length_m", 0))
	var width := float(road.get("width_m", 8))
	if start.size() != 2 or end.size() != 2 or center.size() != 2 or length <= 0.0:
		return
	var ground: float = core.world_height_at(SEED, center[0], center[1])
	if ground < 0.0:
		return
	var along_x := bool(road.get("runs_along_x", false))
	var body := BoxMesh.new()
	body.size = Vector3(1.5, 0.55, 0.8)
	var car := MeshInstance3D.new()
	car.mesh = body
	car.material_override = traffic_materials[id % traffic_materials.size()]
	car.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var lane := float((id % 3) - 1) * minf(width * 0.25, 2.0)
	car.set_meta("start", Vector2(float(start[0]), float(start[1])))
	car.set_meta("end", Vector2(float(end[0]), float(end[1])))
	car.set_meta("length", length)
	car.set_meta("speed", 6.0 + float(id % 5) * 1.3)
	car.set_meta("phase", float((id * 37) % 100) / 100.0)
	car.set_meta("reverse", id % 2 == 1)
	car.set_meta("lane", lane)
	car.set_meta("along_x", along_x)
	car.set_meta("ground", ground)
	car.set_meta("t", float(car.get_meta("phase")))
	car.rotation.y = 0.0 if along_x else PI * 0.5
	traffic_root.add_child(car)
	traffic_cars[id] = car
	_place_car(car)

func _place_car(car: MeshInstance3D) -> void:
	var start: Vector2 = car.get_meta("start")
	var end: Vector2 = car.get_meta("end")
	var t := float(car.get_meta("t"))
	var along := 1.0 - t if bool(car.get_meta("reverse")) else t
	var lane := float(car.get_meta("lane"))
	var point := start.lerp(end, along)
	if bool(car.get_meta("along_x")):
		point.y += lane
	else:
		point.x += lane
	car.position = Vector3(point.x, float(car.get_meta("ground")) + 0.5, point.y)

func _update_traffic(delta: float) -> void:
	if delta <= 0.0:
		return
	for car in traffic_cars.values():
		if not is_instance_valid(car):
			continue
		var length := float(car.get_meta("length", 1.0))
		if length <= 0.0:
			continue
		var speed := float(car.get_meta("speed", 6.0))
		var t := fmod(float(car.get_meta("t", 0.0)) + speed * delta / length, 1.0)
		car.set_meta("t", t)
		_place_car(car)

func _setup_lots() -> void:
	lot_root = Node3D.new()
	lot_root.name = "Lots"
	add_child(lot_root)
	var colors := {
		"residential": Color(0.25, 0.75, 0.35, 0.3),
		"commercial": Color(0.25, 0.5, 0.95, 0.3),
		"industrial": Color(0.95, 0.55, 0.2, 0.3),
	}
	for zone in colors:
		var material := StandardMaterial3D.new()
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		material.albedo_color = colors[zone]
		lot_materials[zone] = material

func _toggle_lot_mode() -> void:
	if _editing_blocked():
		return
	lot_mode = not lot_mode
	lot_start = Vector2i(-999999, -999999)
	if lot_mode:
		if stamp_mode:
			_exit_stamp_mode()
		if bus_mode:
			_exit_bus_mode()
		road_mode = false
		road_start = Vector2i(-999999, -999999)
		_set_modal(i18n.t("base.ui.modal.lot_mode_help"), false)
	else:
		_set_modal("", false)
	_update_hud()

func _set_lot_zone(zone: String) -> void:
	if not lot_materials.has(zone):
		return
	lot_zone = zone
	_set_modal(i18n.t("base.ui.modal.lot_zone", {"zone": zone}), false)
	_update_hud()

func _lot_click(screen: Vector2) -> bool:
	var point := _road_ground_point(screen)
	var cell := Vector2i(roundi(point.x / 4.0) * 4, roundi(point.y / 4.0) * 4)
	if lot_start.x == -999999:
		lot_start = cell
		_set_modal(i18n.t("base.ui.modal.lot_corner", {"x": cell.x, "z": cell.y}), false)
		return true
	var min_x := mini(lot_start.x, cell.x)
	var min_z := mini(lot_start.y, cell.y)
	var max_x := maxi(lot_start.x, cell.x)
	var max_z := maxi(lot_start.y, cell.y)
	if max_x - min_x < 4 or max_z - min_z < 4:
		_set_modal(i18n.t("base.ui.modal.lot_min_size"), true)
		return false
	var ok := _add_lot(min_x, min_z, max_x, max_z, lot_zone)
	if ok:
		lot_start = Vector2i(-999999, -999999)
	return ok

func _add_lot(min_x: int, min_z: int, max_x: int, max_z: int, zone: String) -> bool:
	var result: Dictionary = core.lot_add(
		SEED, min_x, min_z, max_x, max_z, zone
	)
	if not bool(result.get("ok", false)):
		_set_modal(i18n.t("base.ui.modal.lot_rejected", {
			"code": str(result.get("error_code", "unknown")),
		}), true)
		return false
	_add_lot_node(result.get("lot", {}))
	_update_hud()
	return true

func _rebuild_lots() -> void:
	_clear_lot_nodes()
	var state: Dictionary = core.lots()
	for lot in state.get("lots", []):
		_add_lot_node(lot)

func _clear_lot_nodes() -> void:
	for node in lot_nodes.values():
		if is_instance_valid(node):
			node.free()
	lot_nodes.clear()

func _add_lot_node(lot: Dictionary) -> void:
	var id := int(lot.get("id", -1))
	if id < 0 or lot_nodes.has(id):
		return
	var bounds: PackedInt32Array = lot.get("bounds", PackedInt32Array())
	var center: PackedFloat32Array = lot.get("center", PackedFloat32Array())
	if bounds.size() != 4 or center.size() != 2:
		return
	var ground: float = core.world_height_at(SEED, center[0], center[1])
	if ground < 0.0:
		return
	var box := BoxMesh.new()
	box.size = Vector3(
		float(bounds[2] - bounds[0]), 0.1, float(bounds[3] - bounds[1])
	)
	var node := MeshInstance3D.new()
	node.mesh = box
	node.material_override = lot_materials.get(str(lot.get("zone", "residential")))
	node.position = Vector3(center[0], ground + 0.06, center[1])
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	lot_root.add_child(node)
	lot_nodes[id] = node

func _lot_node_matches(lot: Dictionary) -> bool:
	var id := int(lot.get("id", -1))
	var node: MeshInstance3D = lot_nodes.get(id)
	if not is_instance_valid(node) or not (node.mesh is BoxMesh):
		return false
	var box := node.mesh as BoxMesh
	var bounds: PackedInt32Array = lot.get("bounds", PackedInt32Array())
	var center: PackedFloat32Array = lot.get("center", PackedFloat32Array())
	if bounds.size() != 4 or center.size() != 2:
		return false
	var zone := str(lot.get("zone", "residential"))
	return (
		absf(box.size.x - float(bounds[2] - bounds[0])) < 0.001
		and absf(box.size.z - float(bounds[3] - bounds[1])) < 0.001
		and absf(node.position.x - center[0]) < 0.001
		and absf(node.position.z - center[1]) < 0.001
		and node.material_override == lot_materials.get(zone)
	)

func _setup_settlements() -> void:
	settlement_root = Node3D.new()
	settlement_root.name = "Settlements"
	add_child(settlement_root)
	settlement_material = StandardMaterial3D.new()
	settlement_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	settlement_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	settlement_material.albedo_color = Color(0.95, 0.78, 0.2, 0.95)

func _setup_industry() -> void:
	industry_root = Node3D.new()
	industry_root.name = "Industry"
	add_child(industry_root)

func _setup_materialization() -> void:
	materialization_root = Node3D.new()
	materialization_root.name = "Materialization"
	add_child(materialization_root)
	materialization_active_mesh = BoxMesh.new()
	materialization_active_mesh.size = Vector3(0.45, 2.2, 0.45)
	materialization_detailed_mesh = BoxMesh.new()
	materialization_detailed_mesh.size = Vector3(0.9, 3.0, 0.9)
	materialization_active_material = StandardMaterial3D.new()
	materialization_active_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	materialization_active_material.albedo_color = Color(0.25, 0.55, 1.0)
	materialization_detailed_material = StandardMaterial3D.new()
	materialization_detailed_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	materialization_detailed_material.albedo_color = Color(1.0, 0.64, 0.18)
	movement_root = Node3D.new()
	movement_root.name = "CitizenMovement"
	add_child(movement_root)
	movement_mesh = BoxMesh.new()
	movement_mesh.size = MOVEMENT_NEAR_SIZE
	movement_material = StandardMaterial3D.new()
	movement_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	movement_material.albedo_color = Color(0.18, 0.95, 0.72)
	# Far markers are a smaller box, so the pooled sample reads as a crowd
	# without paying for a full-height agent at 120 m+.
	movement_far_mesh = BoxMesh.new()
	movement_far_mesh.size = MOVEMENT_FAR_SIZE
	movement_far_material = StandardMaterial3D.new()
	movement_far_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	movement_far_material.albedo_color = Color(0.14, 0.66, 0.5)
	movement_route_material = StandardMaterial3D.new()
	movement_route_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	movement_route_material.albedo_color = Color(0.16, 0.62, 0.58, 0.75)
	movement_route_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA

func _setup_movement_pool() -> void:
	# Created lazily on the first marker refresh so a hidden overlay owns no
	# child nodes under `CitizenMovement`. The container keeps both pools behind
	# one direct child, alongside the merged route mesh.
	if movement_root == null:
		return
	if movement_multimesh_instance != null and is_instance_valid(movement_multimesh_instance):
		if movement_far_multimesh_instance != null and is_instance_valid(movement_far_multimesh_instance):
			return
	if movement_pool_root == null or not is_instance_valid(movement_pool_root):
		movement_pool_root = Node3D.new()
		movement_pool_root.name = "CitizenMovementPools"
		movement_root.add_child(movement_pool_root)
	if movement_multimesh_instance == null or not is_instance_valid(movement_multimesh_instance):
		movement_multimesh = MultiMesh.new()
		movement_multimesh.mesh = movement_mesh
		# transform_format and use_colors must be set before instance_count; Godot
		# rejects both once instances exist.
		movement_multimesh.transform_format = MultiMesh.TRANSFORM_3D
		movement_multimesh.use_colors = false
		movement_multimesh.instance_count = 0
		movement_multimesh.visible_instance_count = 0
		movement_multimesh_instance = MultiMeshInstance3D.new()
		movement_multimesh_instance.name = "CitizenMovementNear"
		movement_multimesh_instance.multimesh = movement_multimesh
		movement_multimesh_instance.material_override = movement_material
		movement_multimesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		movement_pool_root.add_child(movement_multimesh_instance)
	if movement_far_multimesh_instance == null or not is_instance_valid(movement_far_multimesh_instance):
		movement_far_multimesh = MultiMesh.new()
		movement_far_multimesh.mesh = movement_far_mesh
		movement_far_multimesh.transform_format = MultiMesh.TRANSFORM_3D
		movement_far_multimesh.use_colors = false
		movement_far_multimesh.instance_count = 0
		movement_far_multimesh.visible_instance_count = 0
		movement_far_multimesh_instance = MultiMeshInstance3D.new()
		movement_far_multimesh_instance.name = "CitizenMovementFar"
		movement_far_multimesh_instance.multimesh = movement_far_multimesh
		movement_far_multimesh_instance.material_override = movement_far_material
		movement_far_multimesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		movement_pool_root.add_child(movement_far_multimesh_instance)

func _setup_heatmap() -> void:
	# The root exists even while the overlay is off so F7 can create the pool
	# lazily; a hidden overlay owns no child nodes or instance buffers.
	heatmap_root = Node3D.new()
	heatmap_root.name = "DistrictHeatmap"
	add_child(heatmap_root)
	heatmap_mesh = BoxMesh.new()
	heatmap_mesh.size = Vector3(HEATMAP_CELL_M * 0.94, 0.05, HEATMAP_CELL_M * 0.94)
	heatmap_material = StandardMaterial3D.new()
	heatmap_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	heatmap_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	heatmap_material.vertex_color_use_as_albedo = true
	heatmap_material.cull_mode = BaseMaterial3D.CULL_DISABLED

func _ensure_heatmap_pool() -> void:
	if heatmap_root == null:
		return
	if heatmap_multimesh_instance != null and is_instance_valid(heatmap_multimesh_instance):
		return
	heatmap_multimesh = MultiMesh.new()
	heatmap_multimesh.mesh = heatmap_mesh
	# transform_format and use_colors must be set before instance_count; Godot
	# rejects both once instances exist.
	heatmap_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	heatmap_multimesh.use_colors = true
	heatmap_multimesh.instance_count = 0
	heatmap_multimesh.visible_instance_count = 0
	heatmap_multimesh_instance = MultiMeshInstance3D.new()
	heatmap_multimesh_instance.name = "DistrictHeatmapPool"
	heatmap_multimesh_instance.multimesh = heatmap_multimesh
	heatmap_multimesh_instance.material_override = heatmap_material
	heatmap_multimesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	heatmap_root.add_child(heatmap_multimesh_instance)

func _heatmap_color(ratio: float) -> Color:
	# Interpolate the ordered ramp by position, never by hue alone: dark purple
	# is the low end, bright yellow is the high end, and each stop adds light.
	# The peak cell is therefore the brightest, not merely the "reddest".
	var value := clampf(ratio, 0.0, 1.0)
	var last := HEATMAP_RAMP_STOPS.size() - 1
	var scaled := value * float(last)
	var index := clampi(floori(scaled), 0, last - 1)
	return HEATMAP_RAMP_STOPS[index].lerp(
		HEATMAP_RAMP_STOPS[index + 1], scaled - float(index))

## sRGB luminance of a ramp colour. The stops are chosen so this value never
## decreases as `ratio` rises, which is what keeps the ramp readable without
## red/green hue discrimination.
func _heatmap_ramp_luminance(color: Color) -> float:
	return 0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b

func _heatmap_metric_value(cell: Dictionary) -> float:
	if heatmap_metric == "jobs":
		return float(int(cell.get("jobs", 0)))
	if heatmap_metric == "happiness":
		var happiness := float(cell.get("happiness", 0.0))
		if not is_finite(happiness):
			return 0.0
		return clampf(happiness, 0.0, 1.0)
	if heatmap_metric == "congestion":
		var congestion := float(cell.get("congestion", 0.0))
		if not is_finite(congestion):
			return 0.0
		return maxf(congestion, 0.0)
	return float(int(cell.get("population", 0)))

## Turn the bridge's per-edge load/capacity ratio into heatmap cells.
##
## `traffic_congestion` returns one record per loaded road whose midpoint is in
## the query circle, already scaled against the graph's fixed daily capacity.
## Each record becomes one cell at its road midpoint, so the overlay reuses the
## existing pooled draw path and never invents a value for an unloaded road.
func _congestion_cells(state: Dictionary) -> Array:
	var cells: Array = []
	if not bool(state.get("ok", false)):
		return cells
	for edge in state.get("road_edges", []):
		var from: PackedInt32Array = edge.get("from", PackedInt32Array())
		var to: PackedInt32Array = edge.get("to", PackedInt32Array())
		if from.size() != 2 or to.size() != 2:
			continue
		var edge_capacity := float(edge.get("capacity", 0))
		if edge_capacity <= 0.0:
			continue
		var load := float(edge.get("load", 0))
		if load <= 0.0:
			continue
		cells.append({
			"x": (float(from[0]) + float(to[0])) * 0.5,
			"z": (float(from[1]) + float(to[1])) * 0.5,
			"congestion": load / edge_capacity,
		})
	return cells

func _heatmap_peak_value(cells: Array) -> float:
	var peak := 0.0
	for cell in cells:
		peak = maxf(peak, _heatmap_metric_value(cell))
	return peak

func _heatmap_peak_text() -> String:
	# Happiness is a 0..1 fraction and congestion is a load/capacity ratio, so
	# both legends show a percentage. An empty metric renders the shared
	# not-available dash instead of a misleading zero.
	if heatmap_peak <= 0.0:
		return i18n.NOT_AVAILABLE if heatmap_metric in ["happiness", "congestion"] \
			else i18n.format_int(0)
	if heatmap_metric == "happiness":
		return i18n.format_float(heatmap_peak * 100.0, 0) + "%"
	if heatmap_metric == "congestion":
		return i18n.format_float(heatmap_peak * 100.0, 1) + "%"
	return i18n.format_int(roundi(heatmap_peak))

func _cycle_heatmap_metric() -> String:
	# Shift+F7 only cycles while the overlay is visible; a hidden overlay
	# keeps its selected metric for the next F7 open.
	if not heatmap_visible:
		return heatmap_metric
	var index := HEATMAP_METRICS.find(heatmap_metric)
	heatmap_metric = HEATMAP_METRICS[(index + 1) % HEATMAP_METRICS.size()]
	heatmap_refresh_accum = 0.0
	_refresh_heatmap()
	_update_hud()
	return heatmap_metric

func _heatmap_ground_at(x: float, z: float) -> float:
	var key := Vector2i(roundi(x), roundi(z))
	if heatmap_ground.has(key):
		return float(heatmap_ground[key])
	# F-070: this dictionary is the heatmap's only per-cell allocation and it is
	# already bounded: at most 2 * HEATMAP_MAX_CELLS rounded cell centres, each
	# one Vector2i -> float entry, cleared wholesale when the terrain changes.
	# The overlay itself is a single MultiMesh, so no per-frame node churn.
	if heatmap_ground.size() >= HEATMAP_MAX_CELLS * 2:
		heatmap_ground.clear()
	var ground: float = core.world_height_at(SEED, x, z)
	if ground >= 0.0:
		heatmap_ground[key] = ground
	return ground

func _clear_heatmap() -> void:
	if heatmap_root != null:
		for child in heatmap_root.get_children():
			if is_instance_valid(child):
				child.free()
	heatmap_multimesh_instance = null
	heatmap_multimesh = null
	heatmap_ground.clear()
	heatmap_terrain_key = ""
	heatmap_rebuild_key = ""
	heatmap_last_state = {}
	heatmap_cells = 0
	heatmap_colors.clear()
	heatmap_peak = 0.0
	heatmap_error = ""

func _refresh_heatmap() -> void:
	if not heatmap_visible or core == null or heatmap_root == null:
		return
	var center := _heatmap_center_xz()
	# Congestion comes from the derived road graph (one record per loaded edge),
	# while the other metrics come from the district household grid. Both feed
	# the same pooled draw path below.
	var state: Dictionary
	var cells: Array
	if heatmap_metric == "congestion":
		state = core.traffic_congestion(
			SEED, center.x, center.y, HEATMAP_RADIUS_M, HEATMAP_MAX_CONGESTION_FLOWS
		)
		cells = _congestion_cells(state)
	else:
		state = core.district_heatmap(
			SEED, center.x, center.y, HEATMAP_RADIUS_M, HEATMAP_CELL_M
		)
		cells = state.get("cells", [])
	heatmap_last_state = state
	heatmap_cells = 0
	heatmap_colors.clear()
	heatmap_peak = 0.0
	heatmap_error = ""
	# The key includes the active metric (plus the query centre), so a mode
	# change is a new layer rather than a stale redraw of the old colours.
	heatmap_rebuild_key = "%s|%.1f|%.1f" % [heatmap_metric, center.x, center.y]
	if not bool(state.get("ok", false)):
		heatmap_error = str(state.get("error_code", "unavailable"))
		_ensure_heatmap_pool()
		if heatmap_multimesh != null:
			heatmap_multimesh.visible_instance_count = 0
			heatmap_multimesh.custom_aabb = AABB()
		hud_dirty = true
		return
	var peak := _heatmap_peak_value(cells)
	heatmap_peak = peak
	# A terrain edit changes the sampled heights, so keep the cache honest
	# without querying the height field for every cell on every refresh.
	var terrain_key := str(core.terrain_delta_checksum())
	if terrain_key != heatmap_terrain_key:
		heatmap_terrain_key = terrain_key
		heatmap_ground.clear()
	var transforms: Array[Transform3D] = []
	var colors: Array[Color] = []
	var min_x := INF
	var max_x := -INF
	var min_z := INF
	var max_z := -INF
	var min_y := INF
	var max_y := -INF
	for cell in cells:
		var value := _heatmap_metric_value(cell)
		if value <= 0.0:
			continue
		var x := float(cell.get("x", 0.0))
		var z := float(cell.get("z", 0.0))
		var ground := _heatmap_ground_at(x, z)
		if ground < 0.0:
			continue
		var y := ground + HEATMAP_LIFT_M
		var ratio := value / peak if peak > 0.0 else 0.0
		transforms.append(Transform3D(Basis.IDENTITY, Vector3(x, y, z)))
		colors.append(_heatmap_color(ratio))
		min_x = minf(min_x, x)
		max_x = maxf(max_x, x)
		min_z = minf(min_z, z)
		max_z = maxf(max_z, z)
		min_y = minf(min_y, y)
		max_y = maxf(max_y, y)
	heatmap_cells = transforms.size()
	_ensure_heatmap_pool()
	if heatmap_multimesh == null:
		return
	# Grow the buffer once, then hide the unused tail with visible_instance_count
	# so a camera pan reuses the same MultiMesh instead of reallocating it.
	var count := transforms.size()
	if count > HEATMAP_MAX_CELLS:
		count = HEATMAP_MAX_CELLS
	if heatmap_multimesh.instance_count < count:
		heatmap_multimesh.instance_count = count
	heatmap_multimesh.visible_instance_count = count
	heatmap_colors = colors
	for index in count:
		heatmap_multimesh.set_instance_transform(index, transforms[index])
		heatmap_multimesh.set_instance_color(index, colors[index])
	if count == 0:
		heatmap_multimesh.custom_aabb = AABB()
	else:
		var half_x := HEATMAP_CELL_M * 0.47
		var half_z := HEATMAP_CELL_M * 0.47
		heatmap_multimesh.custom_aabb = AABB(
			Vector3(min_x - half_x, min_y - 0.025, min_z - half_z),
			Vector3(
				max_x - min_x + half_x * 2.0,
				max_y - min_y + 0.05,
				max_z - min_z + half_z * 2.0
			))
	# A cadence refresh must reach the visible peak/cell counts, not only the
	# MultiMesh; the HUD rebuild stays throttled by `HUD_REFRESH_SECONDS`.
	hud_dirty = true

func _toggle_heatmap() -> bool:
	heatmap_visible = not heatmap_visible
	heatmap_refresh_accum = 0.0
	if heatmap_visible:
		_refresh_heatmap()
	else:
		_clear_heatmap()
	_update_hud()
	return heatmap_visible


## KEY_F demand hints. The node is built once in `_ready` so the toggle never
## allocates a scene; it owns no marker pool until the first refresh draws one.
func _setup_demand_hints() -> void:
	demand_hints = DemandHints.new()
	demand_hints.name = "DemandHints"
	demand_hints.configure(i18n, Callable(self, "_demand_hint_ground"))
	add_child(demand_hints)


func _demand_hint_ground(x: float, z: float) -> float:
	if core == null:
		return 0.0
	return core.world_height_at(SEED, x, z)


## Read-only minimap panel in the bottom-left corner. Built once so the toggle
## never allocates a scene; it owns its own 0.5 s refresh clock, plus its own
## session-only zoom/pan view (wheel, middle-drag, arrows while focused, LT/RT,
## Home). None of that reaches the world, the save, or a checksum.
func _setup_minimap() -> void:
	if ui_layer == null or core == null:
		return
	minimap = Minimap.new()
	minimap.name = "Minimap"
	minimap.anchor_left = 0.0
	minimap.anchor_right = 0.0
	minimap.anchor_top = 1.0
	minimap.anchor_bottom = 1.0
	minimap.offset_left = 16.0
	minimap.offset_right = 216.0
	minimap.offset_top = -216.0
	minimap.offset_bottom = -16.0
	ui_layer.add_child(minimap)
	minimap.configure(
		i18n,
		Callable(core, "roads"),
		Callable(core, "world_placements"),
		Callable(self, "_minimap_camera_state"),
		Callable(self, "_minimap_recentre")
	)
	minimap.set_open(false)


## Mayor camera target and yaw for the minimap marker and cone. Empty while
## the camera is not built yet; the panel then shows no marker.
func _minimap_camera_state() -> Dictionary:
	if mayor_camera == null:
		return {}
	return {
		"x": mayor_camera.target.x,
		"z": mayor_camera.target.z,
		"yaw_deg": mayor_camera.yaw_deg,
	}


## Recentre the Mayor camera from a minimap click or key/pad activation. The
## point arrives already mapped and clamped by the minimap; this re-clamps it to
## the fitted snapshot bounds, cancels camera easing/intro/follow, snaps the
## target's terrain height, and writes only presentation state. No world,
## simulation, save, or checksum mutation.
func _minimap_recentre(point: Vector2) -> bool:
	if mayor_camera == null or mode != "mayor":
		return false
	if not is_finite(point.x) or not is_finite(point.y):
		return false
	if minimap != null:
		var fit: Rect2 = minimap.fit_rect()
		if fit.size.x > 0.0 and fit.size.y > 0.0:
			point.x = clampf(point.x, fit.position.x, fit.end.x)
			point.y = clampf(point.y, fit.position.y, fit.end.y)
	if campaign_intro_active:
		_cancel_campaign_intro()
	if follow_active:
		_stop_follow()
	var y: float = mayor_camera.target.y
	if core != null:
		var ground: float = core.world_height_at(SEED, point.x, point.y)
		if ground >= 0.0:
			y = ground
	# Snapping is the shipped behaviour and needs no Reduced-motion branch.
	mayor_camera.cancel_view_ease()
	mayor_camera.focus(Vector3(point.x, y, point.y))
	return true


## Plain M in Mayor mode. A view toggle only: no bridge write, no simulation
## step, no save change. It stays available with the dashboard open or closed.
func _toggle_minimap() -> bool:
	if minimap == null:
		return false
	return minimap.toggle()


## View toggle only: no bridge write, no simulation step, no save change. The
## dashboard hints row and KEY_F both land here.
func _toggle_demand_hints() -> bool:
	if demand_hints == null:
		return false
	var enabled: bool = demand_hints.toggle()
	_refresh_demand_hints()
	_update_hud()
	return enabled


## One bounded read per call. `demand_hints.gd` is a pure function of these
## dictionaries, so the smoke can feed fixtures without a bridge or a world.
func _refresh_demand_hints() -> Dictionary:
	if demand_hints == null or core == null:
		return {}
	var city: Dictionary = core.city_summary()
	var state: Dictionary
	if demand_hints.is_enabled():
		state = demand_hints.refresh(
			city,
			core.roads(),
			core.world_placements(),
			core.lots(),
			core.industry_state()
		)
	else:
		# Off: the panel still names the gap, so read the cheap summary only.
		state = demand_hints.refresh(city, {}, {}, {}, {})
	if demand_panel != null:
		demand_panel.set_hints_state(state)
	return state


# --- Bus line tool (Shift+L, docs/100 B-54) --------------------------------

## Passive riders/coverage chip and its focusable HUD button. The chip reads
## `transit_state()`; the button mirrors the stamp/bulldoze buttons for
## pointer and accessibility users.
func _setup_bus_ui(layer: CanvasLayer) -> void:
	bus_chip = PanelContainer.new()
	bus_chip.name = "BusChip"
	bus_chip.anchor_top = 1.0
	bus_chip.anchor_bottom = 1.0
	bus_chip.offset_left = 16.0
	bus_chip.offset_right = 520.0
	bus_chip.offset_top = -260.0
	bus_chip.offset_bottom = -214.0
	bus_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bus_chip.visible = false
	var chip_style := StyleBoxFlat.new()
	chip_style.bg_color = Color(0.05, 0.11, 0.13, 0.9)
	chip_style.border_color = Color(0.25, 0.82, 0.9, 0.85)
	chip_style.set_border_width_all(2)
	chip_style.set_corner_radius_all(8)
	bus_chip.add_theme_stylebox_override("panel", chip_style)
	layer.add_child(bus_chip)
	bus_chip_label = Label.new()
	bus_chip_label.name = "BusChipLabel"
	bus_chip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bus_chip_label.add_theme_font_size_override("font_size", 14)
	bus_chip_label.add_theme_color_override("font_color", Color(0.78, 0.96, 1.0))
	bus_chip_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bus_chip.add_child(bus_chip_label)

	bus_button = Button.new()
	bus_button.name = "BusButton"
	bus_button.text = i18n.t("base.ui.bus.button")
	bus_button.focus_mode = Control.FOCUS_ALL
	bus_button.mouse_filter = Control.MOUSE_FILTER_STOP
	bus_button.anchor_left = 0.5
	bus_button.anchor_right = 0.5
	bus_button.anchor_top = 1.0
	bus_button.anchor_bottom = 1.0
	bus_button.offset_left = -716.0
	bus_button.offset_right = -580.0
	bus_button.offset_top = -54.0
	bus_button.offset_bottom = -14.0
	bus_button.add_theme_font_size_override("font_size", 14)
	bus_button.add_theme_color_override("font_color", Color(0.72, 0.95, 1.0))
	var bus_ring := StyleBoxFlat.new()
	bus_ring.bg_color = Color(0.04, 0.12, 0.14, 0.86)
	bus_ring.border_color = Color(0.30, 0.92, 1.0, 0.9)
	bus_ring.set_border_width_all(2)
	bus_ring.set_corner_radius_all(8)
	bus_button.add_theme_stylebox_override("focus", bus_ring)
	bus_button.accessibility_name = i18n.t("base.ui.bus.a11y")
	bus_button.accessibility_description = i18n.t("base.ui.bus.desc")
	bus_button.pressed.connect(_toggle_bus_mode)
	layer.add_child(bus_button)


## Bus overlay node. Built once in `_ready` after the road store exists.
func _setup_bus_lines() -> void:
	bus_overlay = BusLines.new()
	bus_overlay.name = "BusLines"
	bus_overlay.configure(core, SEED, i18n)
	add_child(bus_overlay)


func _bus_tool_hint() -> String:
	return i18n.t("base.ui.bus.tool_hint")


func _bus_need_two_text() -> String:
	return i18n.t("base.ui.bus.need_two")


func _bus_cancel_attempt() -> void:
	bus_drag_active = false
	bus_drag_last_cell = Vector2i(-999999, -999999)


func _toggle_bus_mode() -> bool:
	if _editing_blocked() or mode != "mayor":
		return false
	if bus_mode:
		if bus_remove_armed_id >= 0:
			return _bus_cancel_remove()
		if not bus_pending_stops.is_empty() or bus_drag_active:
			_bus_clear_pending()
			_set_modal(_bus_tool_hint(), false)
			_update_hud()
			return true
		var aim := _bus_aim_line(_bus_aim_cell())
		if not aim.is_empty():
			return _bus_arm_remove(int(aim.get("line_id", -1)), int(aim.get("stop_index", -1)))
		return _exit_bus_mode()
	if stamp_mode:
		_exit_stamp_mode()
	if road_mode:
		_exit_road_mode()
	if zone_mode:
		_exit_zone_mode()
	if bulldoze_mode:
		_cancel_bulldoze()
	if lot_mode:
		lot_mode = false
		lot_start = Vector2i(-999999, -999999)
	bus_mode = true
	bus_remove_armed_id = -1
	bus_remove_armed_stop = -1
	_bus_hover_valid = false
	_bus_hover_cell = Vector2i(-999999, -999999)
	_bus_clear_pending()
	_set_modal(_bus_tool_hint(), false)
	_refresh_bus_overlay(true)
	_update_hud()
	return true


func _exit_bus_mode() -> bool:
	if not bus_mode and bus_remove_armed_id < 0:
		return false
	bus_mode = false
	_bus_cancel_attempt()
	_bus_clear_pending()
	bus_remove_armed_id = -1
	bus_remove_armed_stop = -1
	if bus_overlay != null:
		bus_overlay.clear_ghost()
		bus_overlay.set_remove_highlight(-1)
	_set_modal("", false)
	_update_hud()
	return true


func _bus_clear_pending() -> void:
	_bus_cancel_attempt()
	bus_pending_stops.clear()
	if bus_overlay != null:
		bus_overlay.clear_ghost()


func _bus_cancel_action() -> bool:
	if not bus_mode:
		return false
	if bus_remove_armed_id >= 0:
		return _bus_cancel_remove()
	if not bus_pending_stops.is_empty() or bus_drag_active:
		_bus_clear_pending()
		_set_modal(i18n.t("base.ui.bus.cancelled"), false)
		_update_hud()
		return true
	return _exit_bus_mode()


func _bus_accept_primary() -> bool:
	if _editing_blocked() or not bus_mode:
		return false
	if bus_remove_armed_id >= 0:
		return _bus_confirm_remove()
	if bus_pending_stops.size() >= 2:
		return _bus_commit_line()
	var raw := _bus_target_cell()
	var snapped := _bus_snap_to_road(raw)
	if snapped.x == -999999:
		_set_modal(i18n.t("base.ui.bus.not_on_road"), true)
		_update_hud()
		return false
	if bus_pending_stops.size() == 1 and bus_pending_stops[0] == snapped:
		_set_modal(_bus_need_two_text(), true)
		_update_hud()
		return false
	if _bus_pending_has(snapped):
		_set_modal(_bus_need_two_text(), true)
		_update_hud()
		return false
	return _bus_add_stop(snapped)


func _bus_pending_has(cell: Vector2i) -> bool:
	for stop in bus_pending_stops:
		if stop == cell:
			return true
	return false


func _bus_add_stop(cell: Vector2i) -> bool:
	if bus_pending_stops.size() >= BUS_MAX_STOPS:
		_set_modal(i18n.t("base.ui.bus.max_stops"), true)
		_update_hud()
		return false
	if _bus_pending_has(cell):
		return false
	bus_pending_stops.append(cell)
	_set_modal(_bus_status_text(), false)
	_refresh_bus_ghost()
	_update_hud()
	return true


func _bus_backspace() -> bool:
	if not bus_mode:
		return false
	if bus_remove_armed_id >= 0:
		return _bus_confirm_remove()
	var aim := _bus_aim_line(_bus_aim_cell())
	if not aim.is_empty() and bus_pending_stops.is_empty():
		return _bus_arm_remove(int(aim.get("line_id", -1)), int(aim.get("stop_index", -1)))
	if not bus_pending_stops.is_empty():
		bus_pending_stops.pop_back()
		_set_modal(i18n.t("base.ui.bus.stop_removed"), false)
		_refresh_bus_ghost()
		_update_hud()
		return true
	return false


func _bus_aim_cell() -> Vector2i:
	if _bus_hover_valid:
		return _bus_hover_cell
	return _bus_target_cell()


func _bus_target_cell() -> Vector2i:
	return Vector2i(roundi(target_x), roundi(target_z))


func _bus_cell_at(screen: Vector2) -> Vector2i:
	var raw := _road_cell_at(screen)
	return _bus_snap_to_road(raw)


## Replicate the core stop snap: nearest road centreline cell within the snap
## radius, deterministic on ties. `Vector2i(-999999, -999999)` means no road.
func _bus_snap_to_road(raw: Vector2i) -> Vector2i:
	var roads_state: Dictionary = core.roads()
	if not bool(roads_state.get("ok", false)) or not bool(roads_state.get("open", false)):
		return Vector2i(-999999, -999999)
	var best := Vector2i(-999999, -999999)
	var best_dist := INF
	var px := float(raw.x)
	var pz := float(raw.y)
	var radius := 64.0
	for road in roads_state.get("roads", []):
		var start: PackedInt32Array = road.get("start", PackedInt32Array())
		var end: PackedInt32Array = road.get("end", PackedInt32Array())
		if start.size() != 2 or end.size() != 2:
			continue
		var min_x := float(mini(start[0], end[0])) - radius
		var max_x := float(maxi(start[0], end[0])) + radius
		var min_z := float(mini(start[1], end[1])) - radius
		var max_z := float(maxi(start[1], end[1])) + radius
		if px < min_x or px > max_x or pz < min_z or pz > max_z:
			continue
		var dx := signi(end[0] - start[0])
		var dz := signi(end[1] - start[1])
		var length := absi(end[0] - start[0]) + absi(end[1] - start[1])
		for step in length + 1:
			var cell := Vector2i(start[0] + dx * step, start[1] + dz * step)
			var distance := Vector2(px - float(cell.x), pz - float(cell.y)).length()
			if distance > radius:
				continue
			if best.x == -999999 or distance < best_dist - 0.0001 					or (absf(distance - best_dist) <= 0.0001 and cell < best):
				best = cell
				best_dist = distance
	return best


func _bus_cell_on_road(cell: Vector2i) -> bool:
	return _bus_snap_to_road(cell) == cell


func _bus_aim_line(cell: Vector2i) -> Dictionary:
	var lines: Array = bus_lines_cache.get("lines", [])
	var best := {}
	var best_distance := BUS_AIM_RADIUS_M
	for line in lines:
		var id := int(line.get("id", -1))
		if id < 0:
			continue
		var flat: PackedInt32Array = line.get("stops", PackedInt32Array())
		var cells: Array[Vector2i] = []
		var pair_count := int(flat.size() / 2)
		for index in pair_count:
			cells.append(Vector2i(flat[index * 2], flat[index * 2 + 1]))
		for index in cells.size():
			var stop_cell: Vector2i = cells[index]
			var distance := Vector2(float(cell.x - stop_cell.x), float(cell.y - stop_cell.y)).length()
			if distance <= best_distance:
				best_distance = distance
				best = {"line_id": id, "stop_index": index + 1, "distance": distance}
		for index in range(1, cells.size()):
			var distance := _distance_point_segment_2d(
				Vector2(cell), Vector2(cells[index - 1]), Vector2(cells[index])
			)
			if distance <= minf(best_distance, BUS_AIM_RADIUS_M * 0.5):
				best_distance = distance
				best = {"line_id": id, "stop_index": -1, "distance": distance}
	return best


func _distance_point_segment_2d(point: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var length_sq := ab.length_squared()
	if length_sq <= 0.0001:
		return point.distance_to(a)
	var t := clampf((point - a).dot(ab) / length_sq, 0.0, 1.0)
	return point.distance_to(a + ab * t)


func _bus_arm_remove(line_id: int, stop_index: int) -> bool:
	if line_id < 0:
		_set_modal(i18n.t("base.ui.bus.remove_aim_none"), true)
		_update_hud()
		return false
	bus_remove_armed_id = line_id
	bus_remove_armed_stop = stop_index
	if bus_overlay != null:
		bus_overlay.set_remove_highlight(line_id, stop_index)
	_set_modal(i18n.t("base.ui.bus.remove_prompt", {
		"id": i18n.format_int(line_id),
		"refund": i18n.format_float(BUS_LINE_REMOVE_REFUND, 0),
	}), false)
	_update_hud()
	return true


func _bus_cancel_remove() -> bool:
	bus_remove_armed_id = -1
	bus_remove_armed_stop = -1
	if bus_overlay != null:
		bus_overlay.set_remove_highlight(-1)
	_set_modal(i18n.t("base.ui.bus.remove_cancelled"), false)
	_update_hud()
	return true


func _bus_confirm_remove() -> bool:
	var line_id := bus_remove_armed_id
	if line_id < 0:
		return false
	var result: Dictionary = core.transit_remove_line(SEED, line_id)
	if not bool(result.get("ok", false)):
		bus_remove_armed_id = -1
		bus_remove_armed_stop = -1
		if bus_overlay != null:
			bus_overlay.set_remove_highlight(-1)
		_set_modal(i18n.t("base.ui.bus.remove_failed", {
			"code": str(result.get("error_code", "unknown")),
		}), true)
		_update_hud()
		return false
	var refund := float(result.get("refund", BUS_LINE_REMOVE_REFUND))
	bus_remove_armed_id = -1
	bus_remove_armed_stop = -1
	_bus_clear_pending()
	bus_lines_dirty = true
	_refresh_bus_overlay(true)
	_set_modal(i18n.t("base.ui.bus.remove_done", {
		"id": i18n.format_int(line_id),
		"refund": i18n.format_float(refund, 0),
	}), false)
	_update_hud()
	return true


func _bus_commit_line() -> bool:
	if bus_pending_stops.size() < 2:
		_set_modal(_bus_need_two_text(), true)
		_update_hud()
		return false
	var packed := PackedFloat32Array()
	for cell in bus_pending_stops:
		packed.append(float(cell.x))
		packed.append(float(cell.y))
	var result: Dictionary = core.transit_add_line(
		SEED, packed, BUS_DEFAULT_CAPACITY, BUS_DEFAULT_HEADWAY_S, BUS_DEFAULT_FARE
	)
	if not bool(result.get("ok", false)):
		_set_modal(i18n.t("base.ui.bus.add_failed", {
			"code": str(result.get("error_code", "unknown")),
		}), true)
		_update_hud()
		return false
	_bus_last_commit = result.duplicate(true)
	_bus_clear_pending()
	bus_lines_dirty = true
	_refresh_bus_overlay(true)
	_set_modal(i18n.t("base.ui.bus.added", {
		"id": i18n.format_int(int(result.get("id", 0))),
		"stops": i18n.format_int(int(result.get("stops", 0))),
		"cost": i18n.format_float(float(result.get("cost", BUS_LINE_BUILD_COST)), 0),
	}), false)
	_update_hud()
	_refresh_first_hour_guide()
	return true


func _bus_status_text() -> String:
	var cost_text: String = str(i18n.format_float(BUS_LINE_BUILD_COST, 0))
	if bus_pending_stops.size() >= 2:
		return i18n.t("base.ui.bus.status_ready", {
			"stops": i18n.format_int(bus_pending_stops.size()),
			"cost": cost_text,
		})
	return i18n.t("base.ui.bus.status_drawing", {
		"stops": i18n.format_int(bus_pending_stops.size()),
		"cost": cost_text,
	})


func _bus_pointer_down(screen: Vector2) -> bool:
	if _editing_blocked() or not bus_mode:
		return false
	if bus_remove_armed_id >= 0:
		_bus_cancel_remove()
		return true
	var cell := _bus_cell_at(screen)
	if cell.x == -999999:
		_set_modal(i18n.t("base.ui.bus.not_on_road"), true)
		_update_hud()
		return false
	bus_drag_active = true
	bus_drag_last_cell = cell
	_bus_hover_valid = true
	_bus_hover_cell = cell
	if not _bus_pending_has(cell):
		if not _bus_add_stop(cell):
			return false
	else:
		_refresh_bus_ghost()
		_update_hud()
	return true


func _bus_pointer_move(screen: Vector2) -> bool:
	if _editing_blocked() or not bus_mode or not bus_drag_active:
		return false
	var cell := _bus_cell_at(screen)
	if cell.x == -999999:
		return false
	_bus_hover_valid = true
	_bus_hover_cell = cell
	if cell == bus_drag_last_cell:
		return false
	var from_cell := bus_drag_last_cell
	var steps := maxi(absi(cell.x - from_cell.x), absi(cell.y - from_cell.y))
	if steps <= 0:
		return false
	var last := from_cell
	for step in range(1, steps + 1):
		var t := float(step) / float(steps)
		var raw := Vector2i(
			roundi(lerpf(float(from_cell.x), float(cell.x), t)),
			roundi(lerpf(float(from_cell.y), float(cell.y), t))
		)
		var snapped := _bus_snap_to_road(raw)
		if snapped.x == -999999 or snapped == last:
			continue
		if not _bus_pending_has(snapped):
			if not _bus_add_stop(snapped):
				break
		last = snapped
		if bus_pending_stops.size() >= BUS_MAX_STOPS:
			break
	bus_drag_last_cell = cell
	_refresh_bus_ghost()
	_update_hud()
	return true


func _bus_pointer_up(screen: Vector2) -> bool:
	if not bus_drag_active:
		return false
	_bus_pointer_move(screen)
	_bus_cancel_attempt()
	_refresh_bus_ghost()
	_update_hud()
	return true


func _bus_pointer_hover(screen: Vector2) -> void:
	if _editing_blocked() or not bus_mode or bus_drag_active:
		return
	var cell := _bus_cell_at(screen)
	_bus_hover_valid = true
	_bus_hover_cell = cell
	_refresh_bus_ghost()


func _bus_ghost_cursor() -> Vector2i:
	if _bus_hover_valid:
		return _bus_hover_cell
	return _bus_snap_to_road(_bus_target_cell())


func _refresh_bus_ghost() -> Dictionary:
	if bus_overlay == null:
		return {}
	if not bus_mode:
		bus_overlay.clear_ghost()
		return {}
	var cursor := _bus_ghost_cursor()
	var valid := cursor.x != -999999
	var state: Dictionary = bus_overlay.refresh_ghost(
		bus_pending_stops, cursor, valid, bus_mode
	)
	if bus_remove_armed_id >= 0:
		bus_overlay.set_remove_highlight(bus_remove_armed_id, bus_remove_armed_stop)
	return state


## Rebuild the committed overlay and read the HUD state. Committed geometry is
## rebuilt only when the lines payload is dirty or its checksum changed, so the
## 1 Hz refresh stays cheap; live riders/coverage always come from
## `transit_state()` and never mutate the store.
func _refresh_bus_overlay(force := false) -> Dictionary:
	if core == null:
		return {}
	bus_refresh_accum = 0.0
	var lines_payload: Dictionary = core.transit_lines()
	var checksum := str(lines_payload.get("checksum", ""))
	if force or bus_lines_dirty \
			or checksum != str(bus_lines_cache.get("checksum", "")):
		bus_lines_cache = lines_payload
		bus_lines_dirty = false
		if bus_overlay != null:
			bus_overlay.refresh_committed(bus_lines_cache)
			if bus_remove_armed_id >= 0:
				bus_overlay.set_remove_highlight(bus_remove_armed_id, bus_remove_armed_stop)
	elif bus_overlay != null and bus_remove_armed_id >= 0:
		bus_overlay.set_remove_highlight(bus_remove_armed_id, bus_remove_armed_stop)
	bus_state_cache = core.transit_state()
	if bus_mode:
		_refresh_bus_ghost()
	_refresh_bus_chip()
	return bus_state_cache


func _refresh_bus_chip() -> void:
	if bus_chip == null or bus_chip_label == null:
		return
	var state: Dictionary = bus_state_cache
	var lines := int(state.get("lines", 0))
	var stops := int(state.get("stops", 0))
	var riders := int(state.get("riders", 0))
	var coverage := float(state.get("coverage_share", 0.0)) * 100.0
	var visible_now := bus_mode or lines > 0 or stops > 0 or bus_remove_armed_id >= 0
	bus_chip.visible = visible_now
	if bus_button != null:
		bus_button.text = (
			i18n.t("base.ui.bus.active") if bus_mode else i18n.t("base.ui.bus.button")
		)
	if not visible_now:
		bus_chip_label.text = ""
		return
	var lines_text: String = (
		i18n.t("base.ui.bus.chip_tool", {
			"pending": i18n.format_int(bus_pending_stops.size()),
			"cost": i18n.format_float(BUS_LINE_BUILD_COST, 0),
			"riders": i18n.format_int(riders),
			"coverage": i18n.format_float(coverage, 0),
		}) if bus_mode else i18n.t("base.ui.bus.chip", {
			"lines": i18n.format_int(lines),
			"stops": i18n.format_int(stops),
			"riders": i18n.format_int(riders),
			"coverage": i18n.format_float(coverage, 0),
		})
	)
	bus_chip_label.text = lines_text
	bus_chip_label.accessibility_name = i18n.t("base.ui.bus.chip_a11y", {
		"lines": i18n.format_int(lines),
		"stops": i18n.format_int(stops),
		"riders": i18n.format_int(riders),
		"coverage": i18n.format_float(coverage, 0),
		"hint": _bus_tool_hint() if bus_mode else i18n.t("base.ui.bus.chip_hint"),
	})
	bus_chip_label.accessibility_description = bus_chip_label.accessibility_name


# --- Read-only bus stop markers (Ctrl+M, docs/100 B-76) --------------------

## Bus stop posts and moving riders. Built once before photo mode captures the
## HUD/world hide lists; the node owns no instance until enabled. The
## focusable button sits between the bus line tool button and the build strip,
## and the pad MISC1 action mirrors the keyboard chord.
func _setup_bus_markers(layer: CanvasLayer) -> void:
	bus_markers = BusMarkers.new()
	bus_markers.name = "BusMarkers"
	bus_markers.configure(i18n)
	add_child(bus_markers)

	bus_markers_chip = PanelContainer.new()
	bus_markers_chip.name = "BusMarkersChip"
	bus_markers_chip.anchor_top = 1.0
	bus_markers_chip.anchor_bottom = 1.0
	bus_markers_chip.offset_left = 16.0
	bus_markers_chip.offset_right = 540.0
	bus_markers_chip.offset_top = -396.0
	bus_markers_chip.offset_bottom = -352.0
	bus_markers_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bus_markers_chip.focus_mode = Control.FOCUS_NONE
	bus_markers_chip.visible = false
	var chip_style := StyleBoxFlat.new()
	chip_style.bg_color = Color(0.06, 0.1, 0.12, 0.92)
	chip_style.border_color = Color(0.4, 0.82, 0.95, 0.9)
	chip_style.set_border_width_all(2)
	chip_style.set_corner_radius_all(8)
	bus_markers_chip.add_theme_stylebox_override("panel", chip_style)
	layer.add_child(bus_markers_chip)
	bus_markers_chip_label = Label.new()
	bus_markers_chip_label.name = "BusMarkersChipLabel"
	bus_markers_chip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bus_markers_chip_label.add_theme_font_size_override("font_size", 14)
	bus_markers_chip_label.add_theme_color_override("font_color", Color(0.84, 0.96, 1.0))
	bus_markers_chip_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bus_markers_chip.add_child(bus_markers_chip_label)

	bus_markers_button = Button.new()
	bus_markers_button.name = "BusMarkersButton"
	bus_markers_button.text = i18n.t("base.ui.bus_markers.button")
	bus_markers_button.focus_mode = Control.FOCUS_ALL
	bus_markers_button.mouse_filter = Control.MOUSE_FILTER_STOP
	bus_markers_button.anchor_left = 0.5
	bus_markers_button.anchor_right = 0.5
	bus_markers_button.anchor_top = 1.0
	bus_markers_button.anchor_bottom = 1.0
	bus_markers_button.offset_left = -572.0
	bus_markers_button.offset_right = -428.0
	bus_markers_button.offset_top = -54.0
	bus_markers_button.offset_bottom = -14.0
	bus_markers_button.add_theme_font_size_override("font_size", 14)
	bus_markers_button.add_theme_color_override("font_color", Color(0.72, 0.95, 1.0))
	var ring := StyleBoxFlat.new()
	ring.bg_color = Color(0.04, 0.12, 0.14, 0.86)
	ring.border_color = Color(0.30, 0.92, 1.0, 0.9)
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(8)
	bus_markers_button.add_theme_stylebox_override("focus", ring)
	bus_markers_button.accessibility_name = i18n.t("base.ui.bus_markers.button_a11y")
	bus_markers_button.accessibility_description = i18n.t("base.ui.bus_markers.desc")
	bus_markers_button.pressed.connect(_toggle_bus_markers)
	layer.add_child(bus_markers_button)


## Ctrl+M / pad MISC1 view toggle only: no bridge write, no simulation step,
## no save change.
func _toggle_bus_markers() -> bool:
	if bus_markers == null:
		return false
	if _editing_blocked():
		return false
	var enabled: bool = bus_markers.toggle()
	var state := _refresh_bus_markers()
	if enabled:
		_show_campaign_toast(bus_markers.legend_text(), CAMPAIGN_TOAST_SECONDS, "info", "system")
	_update_hud()
	return enabled


## One bounded read per call. The overlay is a pure function of these payloads,
## so the smoke feeds fixtures without a bridge or a world.
func _refresh_bus_markers() -> Dictionary:
	if bus_markers == null or core == null:
		return {}
	var state: Dictionary
	if bus_markers.is_enabled():
		state = bus_markers.refresh(
			core.transit_state(),
			core.transit_lines(),
			_game_seconds,
			MenuSettings.ensure_reduced_motion_loaded(),
			Callable(self, "_bus_marker_height")
		)
	else:
		state = bus_markers.refresh({}, {}, 0.0, true)
	bus_markers_refresh_accum = 0.0
	_refresh_bus_markers_chip()
	return state


func _bus_marker_height(x: float, z: float) -> float:
	if core == null:
		return 0.0
	return float(core.world_height_at(SEED, x, z))


func _refresh_bus_markers_chip() -> void:
	if bus_markers_chip == null or bus_markers == null:
		return
	bus_markers_chip.visible = bus_markers.is_enabled()
	if bus_markers_button != null:
		bus_markers_button.text = (
			i18n.t("base.ui.bus_markers.active")
			if bus_markers.is_enabled()
			else i18n.t("base.ui.bus_markers.button")
		)
	if not bus_markers_chip.visible:
		if bus_markers_chip_label != null:
			bus_markers_chip_label.text = ""
		return
	if bus_markers_chip_label != null:
		var legend: String = bus_markers.legend_text()
		bus_markers_chip_label.text = legend
		bus_markers_chip_label.accessibility_name = bus_markers.legend_a11y_text()
		bus_markers_chip_label.accessibility_description = legend


## Forget the overlay on a world load: markers clear, the chip hides, and the
## player can re-enable it against the loaded city.
func _reset_bus_markers() -> void:
	if bus_markers != null:
		bus_markers.set_enabled(false)
		bus_markers.refresh({}, {}, 0.0, true)
	bus_markers_refresh_accum = 0.0
	_refresh_bus_markers_chip()


## Shift+U utility lines. Built once in `_ready`; the node owns no instance
## until the first refresh with lines to draw.
func _setup_utility_lines() -> void:
	utility_lines = UtilityLines.new()
	utility_lines.name = "UtilityLines"
	utility_lines.configure(i18n)
	add_child(utility_lines)


## View toggle only: no bridge write, no simulation step, no save change. The
## legend count rides the existing campaign toast line, so the toggle states
## what it just drew without a new panel.
func _toggle_utility_lines() -> bool:
	if utility_lines == null:
		return false
	var enabled: bool = utility_lines.toggle()
	var state := _refresh_utility_lines()
	_show_campaign_toast(utility_lines.legend_text(), CAMPAIGN_TOAST_SECONDS, "info", "system")
	_update_hud()
	return enabled


## One bounded read per call. The overlay is a pure function of these payloads,
## so the smoke can feed fixtures without a bridge or a world.
func _refresh_utility_lines() -> Dictionary:
	if utility_lines == null or core == null:
		return {}
	var utilities: Dictionary = core.utilities_state()
	var state: Dictionary
	if utility_lines.is_enabled():
		state = utility_lines.refresh(
			utilities, core.world_placements(), core.construction_sites()
		)
	else:
		# Off: the legend still reads a state code, so no placement scan happens.
		state = utility_lines.refresh(utilities, {})
	utility_lines_refresh_accum = 0.0
	return state


func _materialization_center() -> Vector3:
	if selected_id >= 0:
		var selected := _selected_placement()
		var center: PackedFloat32Array = selected.get("center", PackedFloat32Array())
		if center.size() == 3:
			return Vector3(center[0], center[1], center[2])
	if mayor_camera != null:
		return mayor_camera.target
	return Vector3(target_x, 0.0, target_z)

## F7 query centre. An explicit settlement selection wins; otherwise the
## materialization centre (selected building, then Mayor camera target).
func _heatmap_center_xz() -> Vector2:
	var settlement_center := _settlement_focus_center()
	if is_finite(settlement_center.x) and is_finite(settlement_center.y):
		return settlement_center
	var center := _materialization_center()
	return Vector2(center.x, center.z)

func _materialization_pin() -> int:
	# The bridge treats 0 as "no pin"; selected_id is -1 when nothing is
	# selected and a negative id would be rejected.
	return maxi(selected_id, 0)

func _toggle_materialization() -> bool:
	materialization_visible = not materialization_visible
	materialization_refresh_accum = 0.0
	movement_accum = 0.0
	if not materialization_visible:
		_clear_movement_nodes()
	_rebuild_materialization()
	_update_hud()
	return materialization_visible

func _clear_materialization_nodes() -> void:
	if materialization_root == null:
		return
	for node in materialization_nodes.values():
		if is_instance_valid(node):
			node.free()
	materialization_nodes.clear()
	for node in materialization_fading:
		if is_instance_valid(node):
			node.free()
	materialization_fading.clear()
	for child in materialization_root.get_children():
		if is_instance_valid(child):
			child.free()
	materialization_counts = Vector2i.ZERO

func _materialization_marker_material(detailed_here: bool, alpha: float) -> StandardMaterial3D:
	var base: StandardMaterial3D = materialization_detailed_material if detailed_here else materialization_active_material
	var material := base.duplicate() as StandardMaterial3D
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var color := base.albedo_color
	color.a = clampf(alpha, 0.0, 1.0)
	material.albedo_color = color
	return material

func _set_materialization_marker_alpha(node: MeshInstance3D, alpha: float) -> void:
	var material := node.material_override as StandardMaterial3D
	if material == null:
		return
	var clamped := clampf(alpha, 0.0, 1.0)
	var color := material.albedo_color
	color.a = clamped
	material.albedo_color = color
	node.set_meta("materialization_alpha", clamped)

func _style_materialization_marker(node: MeshInstance3D, detailed_here: bool) -> void:
	node.mesh = materialization_detailed_mesh if detailed_here else materialization_active_mesh
	var base: StandardMaterial3D = materialization_detailed_material if detailed_here else materialization_active_material
	var material := node.material_override as StandardMaterial3D
	if material != null:
		var alpha := material.albedo_color.a
		material.albedo_color = Color(
			base.albedo_color.r, base.albedo_color.g, base.albedo_color.b, alpha
		)
	node.set_meta("materialization_detailed", detailed_here)

func _place_materialization_marker(node: MeshInstance3D, home: PackedFloat32Array) -> void:
	if home.size() != 2:
		return
	var ground: float = core.world_height_at(SEED, home[0], home[1])
	if ground < 0.0:
		return
	var mesh: BoxMesh = node.mesh as BoxMesh
	var height := mesh.size.y if mesh != null else 0.0
	node.position = Vector3(home[0], ground + height * 0.5, home[1])

func _create_materialization_marker(citizen: Dictionary, detailed_here: bool, fade_in: bool) -> MeshInstance3D:
	var home: PackedFloat32Array = citizen.get("home", PackedFloat32Array())
	if home.size() != 2:
		return null
	var ground: float = core.world_height_at(SEED, home[0], home[1])
	if ground < 0.0:
		return null
	var mesh: BoxMesh = materialization_detailed_mesh if detailed_here else materialization_active_mesh
	var alpha := 0.0 if fade_in else 1.0
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = _materialization_marker_material(detailed_here, alpha)
	node.position = Vector3(home[0], ground + mesh.size.y * 0.5, home[1])
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.set_meta("materialization_id", int(citizen.get("id", -1)))
	node.set_meta("materialization_detailed", detailed_here)
	node.set_meta("materialization_alpha", alpha)
	materialization_root.add_child(node)
	return node

func _reclaim_fading_marker(id: int) -> void:
	# A citizen that is re-added before its fade-out finishes replaces the old
	# marker instead of leaving two nodes for one id.
	for index in range(materialization_fading.size() - 1, -1, -1):
		var node: MeshInstance3D = materialization_fading[index]
		if not is_instance_valid(node):
			materialization_fading.remove_at(index)
		elif int(node.get_meta("materialization_id", -1)) == id:
			materialization_fading.remove_at(index)
			node.free()

func _upsert_materialization_marker(
	id: int, citizen: Dictionary, detailed_here: bool, fade_in: bool
) -> bool:
	var node: MeshInstance3D = materialization_nodes.get(id)
	if is_instance_valid(node):
		var home: PackedFloat32Array = citizen.get("home", PackedFloat32Array())
		_style_materialization_marker(node, detailed_here)
		_place_materialization_marker(node, home)
		if fade_in:
			_set_materialization_marker_alpha(node, 0.0)
		return true
	_reclaim_fading_marker(id)
	node = _create_materialization_marker(citizen, detailed_here, fade_in)
	if node == null:
		return false
	materialization_nodes[id] = node
	return true

func _retire_materialization_marker(id: int) -> void:
	var node: MeshInstance3D = materialization_nodes.get(id)
	if not is_instance_valid(node):
		materialization_nodes.erase(id)
		return
	materialization_nodes.erase(id)
	var alpha := float(node.get_meta("materialization_alpha", 1.0))
	if alpha <= 0.001:
		node.free()
		return
	node.set_meta("materialization_fade_from", alpha)
	node.set_meta("materialization_fade_out", 0.0)
	materialization_fading.append(node)

func _advance_materialization_fades(delta: float) -> void:
	if delta <= 0.0 or materialization_root == null:
		return
	var fade_step := delta / MATERIALIZATION_FADE_SECONDS
	for id in materialization_nodes.keys():
		var node: MeshInstance3D = materialization_nodes[id]
		if not is_instance_valid(node):
			materialization_nodes.erase(id)
			continue
		var alpha := float(node.get_meta("materialization_alpha", 1.0))
		if alpha < 1.0:
			_set_materialization_marker_alpha(node, minf(1.0, alpha + fade_step))
	var index := materialization_fading.size() - 1
	while index >= 0:
		var node := materialization_fading[index]
		if not is_instance_valid(node):
			materialization_fading.remove_at(index)
		else:
			var elapsed := float(node.get_meta("materialization_fade_out", 0.0)) + delta
			node.set_meta("materialization_fade_out", elapsed)
			var fade_from := float(node.get_meta("materialization_fade_from", 1.0))
			var remaining := clampf(1.0 - elapsed / MATERIALIZATION_FADE_SECONDS, 0.0, 1.0)
			_set_materialization_marker_alpha(node, fade_from * remaining)
			if remaining <= 0.0 or elapsed >= MATERIALIZATION_FADE_MAX_SECONDS:
				materialization_fading.remove_at(index)
				node.free()
		index -= 1

func _reconcile_materialization_markers(
	active_by_id: Dictionary, detailed_ids: Dictionary, budget: int
) -> int:
	# The bridge caps a diff at 64 changes, but it has already stored the full
	# new selection, so entries deferred by a truncated diff are never sent
	# again. Reconcile only the budget the diff left unused, so a truncated
	# step converges over later refreshes without exceeding 64 node changes.
	var changed := 0
	for id in materialization_nodes.keys():
		if changed >= budget:
			return changed
		if not active_by_id.has(id):
			_retire_materialization_marker(id)
			changed += 1
	for id in active_by_id.keys():
		if changed >= budget:
			return changed
		if not materialization_nodes.has(id):
			var citizen: Dictionary = active_by_id[id]
			if _upsert_materialization_marker(id, citizen, detailed_ids.has(id), true):
				changed += 1
	return changed

func _apply_materialization_state(state: Dictionary) -> void:
	var counts: Dictionary = state.get("counts", {})
	var active_count := int(counts.get("active", 0))
	var detailed_count := int(counts.get("detailed", 0))
	var active: Array = state.get("active", [])
	var detailed: Array = state.get("detailed", [])
	var detailed_ids := {}
	for index in mini(detailed_count, detailed.size()):
		var detailed_id := int(detailed[index].get("id", -1))
		if detailed_id >= 0:
			detailed_ids[detailed_id] = true
	var active_by_id := {}
	for index in mini(active_count, active.size()):
		var citizen: Dictionary = active[index]
		var id := int(citizen.get("id", -1))
		if id >= 0:
			active_by_id[id] = citizen
	var changed: Array = state.get("changed", [])
	var applied := 0
	for entry in changed:
		if applied >= MATERIALIZATION_CHANGE_BUDGET:
			break
		var id := int(entry.get("id", -1))
		if id < 0:
			continue
		match str(entry.get("action", "")):
			"removed":
				_retire_materialization_marker(id)
			"added", "updated":
				_upsert_materialization_marker(id, entry, detailed_ids.has(id), true)
			_:
				continue
		applied += 1
	if applied < MATERIALIZATION_CHANGE_BUDGET:
		applied += _reconcile_materialization_markers(
			active_by_id, detailed_ids, MATERIALIZATION_CHANGE_BUDGET - applied
		)
	# Detailed membership is not an identity/home change, so refresh retained
	# markers without touching their nodes or fade timers.
	for id in materialization_nodes.keys():
		var node: MeshInstance3D = materialization_nodes.get(id)
		if not is_instance_valid(node):
			continue
		var detailed_here := detailed_ids.has(id)
		if bool(node.get_meta("materialization_detailed", false)) != detailed_here:
			_style_materialization_marker(node, detailed_here)
			var citizen: Dictionary = active_by_id.get(id, {})
			if not citizen.is_empty():
				_place_materialization_marker(node, citizen.get("home", PackedFloat32Array()))

func _step_materialization() -> void:
	if not materialization_visible or core == null:
		return
	var previous_counts := materialization_counts
	var center := _materialization_center()
	var state: Dictionary = core.materialization_step(
		SEED, center.x, center.z,
		MATERIALIZATION_INNER_RADIUS_M, MATERIALIZATION_OUTER_RADIUS_M,
		MATERIALIZATION_DETAILED_RADIUS_M, _materialization_pin()
	)
	if not bool(state.get("ok", false)):
		return
	_apply_materialization_state(state)
	var counts: Dictionary = state.get("counts", {})
	materialization_counts = Vector2i(int(counts.get("active", 0)), int(counts.get("detailed", 0)))
	if materialization_counts != previous_counts:
		_update_hud()

func _rebuild_materialization() -> void:
	var previous_counts := materialization_counts
	_clear_materialization_nodes()
	materialization_selected_key = selected_id
	if not materialization_visible or core == null:
		return
	var center := _materialization_center()
	var state: Dictionary = core.materialization_step(
		SEED, center.x, center.z,
		MATERIALIZATION_INNER_RADIUS_M, MATERIALIZATION_OUTER_RADIUS_M,
		MATERIALIZATION_DETAILED_RADIUS_M, _materialization_pin()
	)
	if not bool(state.get("ok", false)):
		return
	var counts: Dictionary = state.get("counts", {})
	var active_count := int(counts.get("active", 0))
	var detailed_count := int(counts.get("detailed", 0))
	var active: Array = state.get("active", [])
	var detailed: Array = state.get("detailed", [])
	var detailed_ids := {}
	for index in mini(detailed_count, detailed.size()):
		var detailed_id := int(detailed[index].get("id", -1))
		if detailed_id >= 0:
			detailed_ids[detailed_id] = true
	# A selection/state reset recreates the full selection once. Steady-state
	# refreshes go through _step_materialization and stay within the budget.
	for index in mini(active_count, active.size()):
		var citizen: Dictionary = active[index]
		var id := int(citizen.get("id", -1))
		if id < 0:
			continue
		_upsert_materialization_marker(id, citizen, detailed_ids.has(id), true)
	materialization_counts = Vector2i(active_count, detailed_count)
	if materialization_counts != previous_counts:
		_update_hud()

func _clear_movement_nodes() -> void:
	if movement_root != null:
		for child in movement_root.get_children():
			if is_instance_valid(child):
				child.free()
	movement_multimesh_instance = null
	movement_multimesh = null
	movement_far_multimesh_instance = null
	movement_far_multimesh = null
	movement_pool_root = null
	movement_route_lines = null
	movement_route_key = ""
	movement_ground.clear()
	movement_ids.clear()
	movement_far_ids.clear()
	movement_far_checksum = 0
	movement_lod_counts = Vector2i.ZERO
	last_movement_state = {}


func _refresh_route_lines(state: Dictionary) -> void:
	if movement_root == null or core == null:
		return
	var key := str(state.get("checksum", ""))
	if movement_route_lines != null and is_instance_valid(movement_route_lines) and movement_route_key == key:
		return
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_LINES)
	var vertex_count := 0
	for route in state.get("route_polylines", []):
		var points: PackedVector2Array = route.get("points", PackedVector2Array())
		if points.size() < 2:
			continue
		for index in points.size() - 1:
			var start := points[index]
			var end := points[index + 1]
			var start_y: float = core.world_height_at(SEED, start.x, start.y)
			var end_y: float = core.world_height_at(SEED, end.x, end.y)
			if start_y < 0.0 or end_y < 0.0:
				continue
			surface.add_vertex(Vector3(start.x, start_y + 0.35, start.y))
			surface.add_vertex(Vector3(end.x, end_y + 0.35, end.y))
			vertex_count += 2
	var mesh: ArrayMesh = surface.commit() if vertex_count > 0 else null
	if movement_route_lines == null or not is_instance_valid(movement_route_lines):
		movement_route_lines = MeshInstance3D.new()
		movement_route_lines.name = "CitizenRoutes"
		movement_route_lines.material_override = movement_route_material
		movement_route_lines.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		movement_root.add_child(movement_route_lines)
		movement_root.move_child(movement_route_lines, 0)
	movement_route_lines.mesh = mesh
	movement_route_lines.visible = vertex_count > 0
	movement_route_key = key


func _movement_lod_split(samples: Array, center: Vector3) -> Dictionary:
	# Deterministic split by citizen id: near keeps every routed sample inside
	# MOVEMENT_NEAR_RADIUS_M, far stride-samples the id-sorted remainder to
	# MOVEMENT_FAR_BUDGET. Sorting ids (not relying on the bridge's position
	# order) keeps the far selection and checksum stable across refreshes.
	var by_id := {}
	var ids: Array[int] = []
	for sample in samples:
		var id := int(sample.get("id", -1))
		var point: PackedFloat32Array = sample.get("position", PackedFloat32Array())
		if id < 0 or point.size() != 2 or by_id.has(id):
			continue
		var dx := float(point[0]) - center.x
		var dz := float(point[1]) - center.z
		by_id[id] = {"id": id, "position": point, "distance_sq": dx * dx + dz * dz}
		ids.append(id)
	ids.sort()
	var near_radius_sq := MOVEMENT_NEAR_RADIUS_M * MOVEMENT_NEAR_RADIUS_M
	var near: Array = []
	var far_all: Array = []
	for id in ids:
		var entry: Dictionary = by_id[id]
		if float(entry.get("distance_sq", INF)) <= near_radius_sq:
			near.append(entry)
		else:
			far_all.append(entry)
	var far: Array = []
	if far_all.size() <= MOVEMENT_FAR_BUDGET:
		far = far_all
	else:
		# Uniform stride over sorted ids. Bounded by the budget; a far set that
		# is not a multiple of the stride draws fewer than the cap.
		var stride := maxi(1, int(ceil(float(far_all.size()) / float(MOVEMENT_FAR_BUDGET))))
		var index := 0
		while index < far_all.size() and far.size() < MOVEMENT_FAR_BUDGET:
			far.append(far_all[index])
			index += stride
	return {"near": near, "far": far}


func _movement_id_checksum(ids: Array[int]) -> int:
	# FNV-1a (32-bit) over the id order. The smoke compares this across repeats;
	# it is presentation-only and never enters save or network state.
	var digest := 2166136261
	for id in ids:
		digest = ((digest ^ (id & 0xFFFFFFFF)) * 16777619) & 0xFFFFFFFF
	return digest


func _movement_draw_set(entries: Array, height: float, seen: Dictionary) -> Dictionary:
	# Resolves cached ground height for drawn markers only, so the height cache
	# stays bounded by near + far rather than every routed citizen.
	var ids: Array[int] = []
	var transforms: Array[Transform3D] = []
	for entry in entries:
		var id := int(entry.get("id", -1))
		var point: PackedFloat32Array = entry.get("position", PackedFloat32Array())
		if id < 0 or point.size() != 2:
			continue
		if not movement_ground.has(id):
			var ground: float = core.world_height_at(SEED, point[0], point[1])
			if ground < 0.0:
				continue
			movement_ground[id] = ground
		ids.append(id)
		seen[id] = true
		var y := float(movement_ground[id]) + height
		transforms.append(Transform3D(Basis.IDENTITY, Vector3(point[0], y, point[1])))
	return {"ids": ids, "transforms": transforms}


func _write_movement_pool(multimesh: MultiMesh, transforms: Array, size: Vector3) -> void:
	var count := transforms.size()
	# Capacity grows only; `visible_instance_count` hides spare slots instead of
	# shrinking and reallocating the buffer when the near set changes size.
	if multimesh.instance_count < count:
		multimesh.instance_count = count
	multimesh.visible_instance_count = count
	for index in count:
		multimesh.set_instance_transform(index, transforms[index])
	if count == 0:
		multimesh.custom_aabb = AABB()
		return
	var min_point := Vector3(INF, INF, INF)
	var max_point := Vector3(-INF, -INF, -INF)
	for transform in transforms:
		var origin: Vector3 = transform.origin
		min_point.x = minf(min_point.x, origin.x)
		min_point.y = minf(min_point.y, origin.y)
		min_point.z = minf(min_point.z, origin.z)
		max_point.x = maxf(max_point.x, origin.x)
		max_point.y = maxf(max_point.y, origin.y)
		max_point.z = maxf(max_point.z, origin.z)
	var half_x := size.x * 0.5
	var half_z := size.z * 0.5
	var half_y := size.y * 0.5
	multimesh.custom_aabb = AABB(
		Vector3(min_point.x - half_x, min_point.y - half_y, min_point.z - half_z),
		Vector3(
			max_point.x - min_point.x + size.x,
			max_point.y - min_point.y + size.y,
			max_point.z - min_point.z + size.z
		))


func _update_movement_markers() -> void:
	if not materialization_visible or core == null or movement_root == null:
		return
	var center := _materialization_center()
	var state: Dictionary = core.citizen_movement(
		SEED, center.x, center.z,
		MATERIALIZATION_OUTER_RADIUS_M, MATERIALIZATION_DETAILED_RADIUS_M, movement_time
	)
	last_movement_state = state
	if not bool(state.get("ok", false)):
		return
	_setup_movement_pool()
	if movement_multimesh == null or movement_far_multimesh == null:
		return
	_refresh_route_lines(state)
	var lod := _movement_lod_split(state.get("positions", []), center)
	var seen := {}
	var near: Dictionary = _movement_draw_set(lod.get("near", []), MOVEMENT_NEAR_HEIGHT * 0.5, seen)
	var far: Dictionary = _movement_draw_set(lod.get("far", []), MOVEMENT_FAR_HEIGHT * 0.5, seen)
	# Drop cached heights for citizens that left the drawn near/far set.
	for id in movement_ground.keys():
		if not seen.has(id):
			movement_ground.erase(id)
	var previous_lod := movement_lod_counts
	movement_ids.clear()
	for id in near.get("ids", []):
		movement_ids.append(int(id))
	movement_far_ids.clear()
	for id in far.get("ids", []):
		movement_far_ids.append(int(id))
	movement_lod_counts = Vector2i(movement_ids.size(), movement_far_ids.size())
	movement_far_checksum = _movement_id_checksum(movement_far_ids)
	_write_movement_pool(movement_multimesh, near.get("transforms", []), MOVEMENT_NEAR_SIZE)
	_write_movement_pool(movement_far_multimesh, far.get("transforms", []), MOVEMENT_FAR_SIZE)
	if movement_lod_counts != previous_lod:
		_update_hud()


func _industry_color(kind: String) -> Color:
	match kind:
		"farm":
			return Color(0.85, 0.75, 0.2)
		"hunt":
			return Color(0.7, 0.35, 0.2)
		_:
			return Color(0.45, 0.3, 0.15)

func _refresh_industry_visuals() -> void:
	if industry_root == null:
		return
	for node in industry_nodes.values():
		if is_instance_valid(node):
			node.free()
	industry_nodes.clear()
	industry_animated.clear()
	industry_kinds.clear()
	if core == null:
		return
	var state: Dictionary = core.industry_state()
	for site in state.get("sites", []):
		var id := int(site.get("placement_id", -1))
		if id < 0:
			continue
		var kind := str(site.get("kind", ""))
		industry_kinds[id] = kind
		var pivot := Node3D.new()
		pivot.name = "Industry%d" % id
		var base_y := float(site.get("center_y", 40.0))
		pivot.position = Vector3(
			float(site.get("center_x", 0.0)),
			base_y,
			float(site.get("center_z", 0.0))
		)
		# The metas stay as the node-structure contract the scene smoke checks;
		# the per-frame loop reads the `industry_animated` cache instead.
		pivot.set_meta("base_y", base_y)
		var mesh_instance := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.8, 3.0, 0.8)
		mesh_instance.mesh = box
		mesh_instance.position.y = 1.7
		var material := StandardMaterial3D.new()
		material.albedo_color = _industry_color(kind)
		material.emission_enabled = true
		material.emission = _industry_color(kind) * 0.35
		mesh_instance.material_override = material
		pivot.add_child(mesh_instance)
		var spinner := Node3D.new()
		spinner.name = "WorkerLoop"
		var worker := MeshInstance3D.new()
		var worker_box := BoxMesh.new()
		worker_box.size = Vector3(0.45, 0.9, 0.45)
		worker.mesh = worker_box
		worker.position = Vector3(2.0, 0.8, 0.0)
		var worker_material := StandardMaterial3D.new()
		worker_material.albedo_color = Color(0.9, 0.9, 0.85)
		worker.material_override = worker_material
		spinner.add_child(worker)
		pivot.add_child(spinner)
		pivot.set_meta("spinner", spinner)
		var label := Label3D.new()
		label.text = _content_display("base.content.industry.%s" % kind, kind.capitalize())
		label.font_size = 40
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.position.y = 3.9
		label.modulate = _industry_color(kind)
		pivot.add_child(label)
		industry_root.add_child(pivot)
		industry_nodes[id] = pivot
		industry_animated.append({
			"pivot": pivot,
			"base_y": base_y,
			"spinner": spinner,
			"worker": worker,
		})

func _refresh_starter_order() -> bool:
	var catalog: Dictionary = core.starter_library(SEED)
	if not bool(catalog.get("ok", false)):
		_set_modal(i18n.t("base.ui.modal.starter_catalog_failed", {
			"code": str(catalog.get("error_code", "unknown")),
		}), true)
		return false
	var available: Dictionary = {}
	for item in catalog.get("items", []):
		if bool(item.get("available", false)):
			available[str(item.get("id", ""))] = true
	starter_ids.clear()
	if campaign_active:
		for id in CAMPAIGN_STARTER_IDS:
			if available.has(id):
				starter_ids.append(id)
	else:
		for item in catalog.get("items", []):
			if bool(item.get("available", false)):
				starter_ids.append(str(item.get("id", "")))
	if starter_ids.is_empty():
		_set_modal(i18n.t("base.ui.modal.starter_none"), true)
		return false
	return true


func _select_starter(index: int, announce := true) -> bool:
	if starter_ids.is_empty():
		return false
	starter_index = index % starter_ids.size()
	var selected_id := str(starter_ids[starter_index])
	var result: Dictionary = core.starter_blueprint(SEED, selected_id)
	if not bool(result.get("ok", false)):
		_set_modal(
			i18n.t("base.ui.modal.starter_failed", {
				"code": str(result.get("error_code", result.get("error", ""))),
			}),
			true
		)
		return false
	var path := str(result.get("path", ""))
	if path == "":
		_set_modal(i18n.t("base.ui.modal.starter_no_path"), true)
		return false
	blueprint_path = path
	if not _ensure_blueprint():
		_set_modal(i18n.t("base.ui.modal.starter_package_rejected"), true)
		return false
	_refresh_preview(true)
	# A hut selection is itself the second first-hour step; advancing it here
	# keeps the card honest even if the player clicks before the HUD cadence.
	_refresh_first_hour_guide()
	if announce:
		_set_modal(
			i18n.t("base.ui.modal.starter_selected", {
				"name": _starter_display(str(result.get("id", selected_id)), str(result.get("name", selected_id))),
				"index": starter_index + 1,
				"total": starter_ids.size(),
			}),
			false
		)
	return true


func _select_campaign_starter() -> bool:
	if not _refresh_starter_order():
		return false
	return _select_starter(0, false)


func _cycle_starter() -> void:
	if not _refresh_starter_order():
		return
	if _campaign_guided_step == "house":
		_campaign_explicit_cycle = true
	_select_starter(starter_index + 1, true)


func _setup_campaign_marker() -> void:
	var root := Node3D.new()
	root.name = "CampaignSiteMarker"
	root.add_to_group(CAMPAIGN_MARKER_GROUP)
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 6.0
	torus.outer_radius = 7.2
	ring.mesh = torus
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.98, 0.78, 0.25)
	material.emission_enabled = true
	material.emission = Color(0.98, 0.78, 0.25)
	material.emission_energy_multiplier = 2.0
	ring.material_override = material
	ring.position = Vector3(FIXTURE_X, CAMPAIGN_MARKER_Y, FIXTURE_Z)
	root.add_child(ring)
	var label := Label3D.new()
	label.text = i18n.t("base.ui.campaign.site_marker")
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.font_size = 48
	label.modulate = Color(0.98, 0.78, 0.25)
	label.position = Vector3(FIXTURE_X, CAMPAIGN_MARKER_Y + 3.0, FIXTURE_Z)
	root.add_child(label)
	add_child(root)


func _hide_campaign_marker() -> void:
	if _campaign_marker_hidden:
		return
	_campaign_marker_hidden = true
	for node in get_tree().get_nodes_in_group(CAMPAIGN_MARKER_GROUP):
		if node is Node3D:
			(node as Node3D).visible = false


func _run_campaign_smoke() -> void:
	var checks := 0
	var status := "ok"
	checks += 1
	if not _refresh_starter_order():
		status = "starter_order"
	checks += 1
	if starter_ids.is_empty() or str(starter_ids[0]) != "base:workshop":
		status = "first"
	checks += 1
	if starter_ids.size() > CAMPAIGN_STARTER_IDS.size():
		status = "curated_overflow"
	checks += 1
	var markers := get_tree().get_nodes_in_group(CAMPAIGN_MARKER_GROUP)
	if markers.is_empty() or not (markers[0] as Node3D).visible:
		status = "marker"
	checks += 1
	if blueprint_path.is_empty() or blueprint_mesh == null:
		status = "ghost"
	if status != "ok":
		push_error("Campaign starter smoke failed: " + status)
		print("CAMPAIGN_STARTER status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)
		return
	print("CAMPAIGN_STARTER status=ok curated=3 first=base:workshop marker=1")
	get_tree().quit(0)


## Poll the milestone table on the dashboard cadence.
##
## The first successful poll only seeds the announced set: a loaded save that
## already claimed rewards does not replay every banner. Later polls toast each
## newly claimed id once.
func _tick_milestones(delta: float) -> void:
	_count_refresh("milestones")
	if core == null:
		return
	_milestones_refresh_accum += delta
	if _milestones_refresh_accum < DASHBOARD_REFRESH_SECONDS:
		return
	_milestones_refresh_accum = 0.0
	var state: Dictionary = core.milestones_state(SEED)
	if not bool(state.get("ok", false)):
		return
	if not _milestones_seeded:
		_milestones_seeded = true
		for entry in _milestone_entries(state):
			if bool(entry.get("claimed", false)):
				_milestones_announced[str(entry.get("id", ""))] = true
		return
	apply_milestones_state(state)


func _milestone_entries(state: Dictionary) -> Array:
	var entries = state.get("milestones", [])
	return entries if entries is Array else []


## Toast every newly claimed milestone once. Returns the number shown.
##
## Synthetic states from `milestones_smoke.gd` use the same path, so the smoke
## asserts the real toast text, history record, and once-only guard. Empty or
## unclaimed-below-threshold states show nothing.
func apply_milestones_state(state: Dictionary) -> int:
	var shown := 0
	for entry in _milestone_entries(state):
		if not (entry is Dictionary):
			continue
		if not bool(entry.get("claimed", false)):
			continue
		var id := str(entry.get("id", ""))
		if id.is_empty() or _milestones_announced.has(id):
			continue
		_milestones_announced[id] = true
		var name_key := str(entry.get("name_key", "base.ui.milestone.unknown"))
		var name_text: String = i18n.t(name_key)
		var funds := int(round(float(entry.get("reward", 0.0))))
		_show_campaign_toast(
			i18n.t("base.ui.milestone.toast", {"name": name_text, "funds": str(funds)}),
			CAMPAIGN_TOAST_SECONDS,
			"info",
			"construction"
		)
		shown += 1
	return shown


func _show_campaign_toast(
	text: String,
	seconds := CAMPAIGN_TOAST_SECONDS,
	severity := "info",
	category := "system",
	focus := {}
) -> bool:
	# An error is a system event even if the caller labelled its flavour as
	# construction/economy: the System/errors category must never lose it.
	var safe_category := "system" if str(severity) == "error" else MenuSettings.notification_category(category)
	var show_banner := MenuSettings.notification_banner_enabled(safe_category)
	var record_history := MenuSettings.notification_history_enabled(safe_category, severity)
	# Every toast that is allowed to keep history lands in the pause overlay's
	# history, even when the banner for its category is off (docs/102). A world
	# anchor (when the emitting site has one) travels with the stored row, so a
	# later activation can fly to the exact same point.
	if record_history:
		toast_center.record(text, severity, _game_seconds, focus)
	if not show_banner or campaign_toast == null:
		return false
	campaign_toast.text = text
	campaign_toast.visible = true
	campaign_toast_remaining = maxf(0.0, seconds)
	# Only a toast that is actually shown is announced: a suppressed or
	# display-disabled toast never reaches the live region either. A toast with
	# a camera anchor is focus-critical, so the verbosity filter keeps it even
	# at Minimal; everything else is a standard line.
	var kind := "critical" if not focus.is_empty() else "standard"
	toast_a11y.announce(text, severity, _game_seconds, kind)
	return true


## Optional anchor for a placement-driven notification: the emitting site's own
## centre and half its footprint diagonal. A missing or malformed centre yields
## `{}`, which leaves the notification non-actionable instead of guessing.
func _placement_toast_focus(placement: Dictionary) -> Dictionary:
	var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	if center.size() != 3:
		return {}
	var radius := 0.0
	var bounds: PackedFloat32Array = placement.get("bounds", PackedFloat32Array())
	if bounds.size() == 3:
		radius = 0.5 * Vector2(bounds[0], bounds[2]).length()
	return {
		"x": center[0],
		"y": center[1],
		"z": center[2],
		"radius": radius,
	}


## Shared camera fly-to for a validated world anchor (toast focus and citizen
## card Focus home/workplace). Uses the existing `ease_to_view` path, which snaps
## in the calling frame when Reduced motion is on. Returns the exact record
## stored by callers, or `{}` when the anchor or camera is unavailable.
func _fly_camera_to_focus(focus) -> Dictionary:
	if mayor_camera == null or mode != "mayor":
		return {}
	var target := ToastCenter.sanitize_focus(focus)
	if target.is_empty():
		return {}
	if campaign_intro_active:
		_cancel_campaign_intro()
	if follow_active:
		_stop_follow()
	var point := Vector3(float(target["x"]), float(target["y"]), float(target["z"]))
	var radius := float(target.get("radius", 0.0))
	var view: Dictionary = mayor_camera.capture_view()
	view["target"] = point
	if radius > 0.0:
		view["distance"] = clampf(
			radius * TOAST_FOCUS_RADIUS_SCALE,
			TOAST_FOCUS_MIN_DISTANCE,
			mayor_camera.max_distance_m
		)
	var span := UiMotion.camera_duration(CameraPresets.EASE_SECONDS)
	mayor_camera.ease_to_view(view, span)
	return {
		"cell_x": int(target["cell_x"]),
		"cell_z": int(target["cell_z"]),
		"x": point.x,
		"y": point.y,
		"z": point.z,
		"radius": radius,
		"instant": span <= 0.0,
	}


## Fly the gameplay camera to a notification's recorded world anchor. Called by
## the pause overlay after it closes and unpauses, so the player lands back in
## the game. Uses the same `ease_to_view` path as a camera-preset recall, which
## snaps in the calling frame when Reduced motion is on.
func focus_notification(focus) -> bool:
	var target := ToastCenter.sanitize_focus(focus)
	if target.is_empty() or mayor_camera == null:
		return false
	if mode != "mayor":
		_return_to_mayor()
	var record := _fly_camera_to_focus(target)
	if record.is_empty():
		return false
	_last_toast_focus = record
	# Gameplay focus: the overlay is fading out but its rows must not keep the
	# keyboard/pad focus, so the build strip takes input again explicitly.
	if _build_pad != null and is_instance_valid(_build_pad) \
			and _build_pad.is_inside_tree() and _build_pad.is_visible_in_tree():
		_build_pad.grab_focus()
	else:
		_ensure_focus_owner()
	return true


func last_toast_focus() -> Dictionary:
	return _last_toast_focus.duplicate(true)


## Live announcement settings change (Accessibility). The world reads the
## profile value at setup; this method lets the menu or a contract preview it
## without a scene reload.
func set_toast_announcements(mode) -> String:
	var applied: String = toast_a11y.set_mode(mode)
	if campaign_toast_a11y != null:
		if applied == "off":
			campaign_toast_a11y.text = ""
			campaign_toast_a11y.accessibility_live = ToastA11y.A11Y_LIVE_OFF
		elif not toast_a11y.current_text().is_empty():
			campaign_toast_a11y.accessibility_live = toast_a11y.current_level()
	return applied


func toast_announcements() -> String:
	return toast_a11y.mode()


## Live announcement verbosity change (Accessibility: Minimal / Normal /
## Verbose). Only classifies future lines; a queued error is never dropped.
func set_toast_verbosity(level) -> String:
	return toast_a11y.set_verbosity(level)


func toast_verbosity() -> String:
	return toast_a11y.verbosity()


## One queued announcement at a time, held for `ToastA11y.HOLD_SECONDS` so a
## rapid burst cannot interrupt the line already being read.
func _tick_toast_a11y(delta: float) -> void:
	if campaign_toast_a11y == null:
		return
	var current: Dictionary = toast_a11y.tick(delta)
	if current.is_empty():
		if not campaign_toast_a11y.text.is_empty():
			campaign_toast_a11y.text = ""
			campaign_toast_a11y.accessibility_live = ToastA11y.A11Y_LIVE_OFF
		return
	var next_text := str(current.get("text", ""))
	if next_text == campaign_toast_a11y.text:
		return
	campaign_toast_a11y.accessibility_live = toast_a11y.level_for(
		str(current.get("severity", "info"))
	)
	campaign_toast_a11y.text = next_text


# --- construction completion announcements ---------------------------------

## Record the ids one authoritative construction tick reported as completed.
## Returns how many were newly queued. An id is announced at most once for the
## lifetime of the scene, so a replayed report, a second observer, or a HUD
## refresh cannot repeat a line.
func _note_construction_completions(completed) -> int:
	if not (completed is Array):
		return 0
	var queued := 0
	for raw_id in completed:
		var id := int(raw_id)
		if id < 0 or _construction_announced.has(id):
			continue
		_construction_announced[id] = true
		_construction_pending.append(id)
		queued += 1
	if queued > 0 and _construction_pending_since < 0.0:
		_construction_pending_since = maxf(0.0, _game_seconds)
	return queued


## Emit the coalesced completion line once its window closes, or immediately
## with `force`. It travels through `_show_campaign_toast`, so the
## construction notification preference, the toast history, and the
## screen-reader queue behave exactly like every other toast. Returns the
## emitted report, or `{}` when nothing was due.
func flush_construction_announcements(force := false) -> Dictionary:
	if _construction_pending.is_empty():
		return {}
	if not force and _game_seconds - _construction_pending_since \
			< CONSTRUCTION_ANNOUNCE_COALESCE_SECONDS:
		return {}
	var batch: Array = _construction_pending.duplicate()
	_construction_pending.clear()
	_construction_pending_since = -1.0
	var records := _placement_records(batch)
	var text := _construction_completion_text(batch, records)
	if text.is_empty():
		return {}
	var focus := _construction_completion_focus(batch, records)
	_construction_announce_calls += 1
	_construction_announce_batches += 1
	var shown := _show_campaign_toast(
		text, CAMPAIGN_TOAST_SECONDS, "info", "construction", focus
	)
	return {
		"ok": true,
		"text": text,
		"count": batch.size(),
		"shown": shown,
		"focus": focus,
	}


## One line for a completion batch: the site's own name and district, a shared
## district for one-district bursts, or a deterministic district grouping when
## several named districts (or mixed named/outside sites) landed together.
func _construction_completion_text(batch: Array, records: Dictionary) -> String:
	var count := batch.size()
	if count <= 0:
		return ""
	var policies := _district_policies()
	if count > 1:
		var shared := _construction_shared_district(batch, records, policies)
		if not shared.is_empty():
			return i18n.t("base.ui.construction.announce.batch_place", {
				"count": i18n.format_int(count),
				"district": shared,
			})
		var groups := _construction_district_groups(batch, records, policies)
		var named: Array = groups.get("named", [])
		if named.is_empty():
			return i18n.t("base.ui.construction.announce.batch", {
				"count": i18n.format_int(count),
			})
		return _construction_grouped_text(count, named, int(groups.get("outside", 0)))
	var placement := _placement_record(records, int(batch[0]))
	var name := str(placement.get("name", "")).strip_edges()
	if name.is_empty():
		name = i18n.t("base.ui.construction.announce.building")
	var district := _district_name_for(placement, policies)
	if district.is_empty():
		return i18n.t("base.ui.construction.announce.one", {"name": name})
	return i18n.t("base.ui.construction.announce.one_place", {
		"name": name,
		"district": district,
	})


## Deterministic district counts for one coalesced batch: named groups sorted by
## count descending then district name ascending, plus the outside count. Uses
## the same first-match `_district_name_for` semantics as every other surface.
func _construction_district_groups(
	batch: Array, records: Dictionary, policies: Array
) -> Dictionary:
	var counts := {}
	var outside := 0
	for raw_id in batch:
		var district := _district_name_for(
			_placement_record(records, int(raw_id)), policies
		)
		if district.is_empty():
			outside += 1
		else:
			counts[district] = int(counts.get(district, 0)) + 1
	var named: Array = []
	for district in counts.keys():
		named.append({"name": str(district), "count": int(counts[district])})
	named.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.get("count", 0)) != int(b.get("count", 0)):
			return int(a.get("count", 0)) > int(b.get("count", 0))
		return str(a.get("name", "")) < str(b.get("name", ""))
	)
	return {"named": named, "outside": outside}


## Compact localized group line. At most `CONSTRUCTION_GROUP_NAMED_LIMIT`
## named districts are itemized, the outside count is always named when
## non-zero, and any remaining sites collapse into one "and N more" tail.
## Bounded by groups, never by batch or district count.
func _construction_grouped_text(count: int, named: Array, outside: int) -> String:
	var fragments: PackedStringArray = []
	var listed := 0
	var limit := mini(named.size(), CONSTRUCTION_GROUP_NAMED_LIMIT)
	for index in limit:
		var group: Dictionary = named[index]
		var group_count := int(group.get("count", 0))
		fragments.append(i18n.t("base.ui.construction.announce.group", {
			"count": i18n.format_int(group_count),
			"district": str(group.get("name", "")),
		}))
		listed += group_count
	if outside > 0:
		fragments.append(i18n.t("base.ui.construction.announce.group_outside", {
			"count": i18n.format_int(outside),
		}))
		listed += outside
	var remaining := count - listed
	if remaining > 0:
		fragments.append(i18n.t("base.ui.construction.announce.more", {
			"count": i18n.format_int(remaining),
		}))
	var separator: String = i18n.t("base.ui.construction.announce.group_separator")
	return i18n.t("base.ui.construction.announce.batch_groups", {
		"count": i18n.format_int(count),
		"groups": separator.join(fragments),
	})


## Only a single completion carries a world anchor. A batch spans several
## sites, so flying to one of them would pick arbitrarily.
func _construction_completion_focus(batch: Array, records: Dictionary) -> Dictionary:
	if batch.size() != 1:
		return {}
	return _placement_toast_focus(_placement_record(records, int(batch[0])))


## Placement rows for the ids in one flush. One bridge read per coalesced
## batch, the same cost order the construction overlay already pays per tick.
func _placement_records(ids: Array) -> Dictionary:
	var records := {}
	if core == null:
		return records
	var wanted := {}
	for raw_id in ids:
		wanted[int(raw_id)] = true
	var state = core.world_placements()
	if typeof(state) != TYPE_DICTIONARY:
		return records
	for placement in state.get("placements", []):
		if not (placement is Dictionary):
			continue
		var id := int(placement.get("id", -1))
		if wanted.has(id):
			records[id] = placement
	return records


func _placement_record(records: Dictionary, id: int) -> Dictionary:
	var value = records.get(id, {})
	return value if value is Dictionary else {}


## The optional named-district registry the dashboard also reads. Never
## written: a completion announcement is presentation only.
func _district_policies() -> Array:
	if core == null:
		return []
	var state = core.district_policies_state(SEED)
	if typeof(state) != TYPE_DICTIONARY:
		return []
	var policies: Array = state.get("policies", [])
	return policies


## Name of the district policy containing a placement centre, or "" when the
## site is outside every named district.
func _district_name_for(placement: Dictionary, policies: Array) -> String:
	if placement.is_empty():
		return ""
	var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	if center.size() != 3:
		return ""
	var point := Vector2(center[0], center[2])
	for policy in policies:
		if not (policy is Dictionary):
			continue
		var policy_center: PackedFloat32Array = policy.get("center", PackedFloat32Array())
		if policy_center.size() != 2:
			continue
		var radius := float(policy.get("radius_m", 0.0))
		if radius <= 0.0:
			continue
		if point.distance_to(Vector2(policy_center[0], policy_center[1])) > radius:
			continue
		var name := str(policy.get("name", "")).strip_edges()
		if not name.is_empty():
			return name
	return ""


## The single district every site in a batch belongs to, or "" when they do not
## share one (or any site is outside every district).
func _construction_shared_district(
	batch: Array, records: Dictionary, policies: Array
) -> String:
	var shared := ""
	for raw_id in batch:
		var district := _district_name_for(
			_placement_record(records, int(raw_id)), policies
		)
		if district.is_empty():
			return ""
		if shared.is_empty():
			shared = district
		elif shared != district:
			return ""
	return shared


## Mark every site that is already complete as announced, so an old completion
## is never replayed after a load or a refresh.
func _seed_construction_announcements() -> int:
	if core == null:
		return 0
	var state = core.construction_sites()
	if typeof(state) != TYPE_DICTIONARY:
		return 0
	var seeded := 0
	for site in state.get("sites", []):
		if not (site is Dictionary) or not bool(site.get("complete", false)):
			continue
		var id := int(site.get("id", -1))
		if id < 0 or _construction_announced.has(id):
			continue
		_construction_announced[id] = true
		seeded += 1
	return seeded


## Drop pending lines and re-derive the announced baseline from what the
## bridge says is already complete. Called at setup, on an in-place city load,
## and on a New City hand-off.
func _reset_construction_announcements() -> int:
	_construction_announced.clear()
	_construction_pending.clear()
	_construction_pending_since = -1.0
	return _seed_construction_announcements()


# --- first-hour guide ------------------------------------------------------

## Gate for the guide. A new city opens it; Resume, a sandbox launch, and a
## per-profile dismissal never do. The smoke drives this directly.
func _first_hour_should_start(
	new_city: bool, resume_requested: bool, dismissed: bool
) -> bool:
	return new_city and not resume_requested and not dismissed


## Open the guide for a fresh New City and seed it from the live world. Returns
## false when the profile already dismissed it (or the HUD was never built).
func _start_first_hour_guide() -> bool:
	if first_hour_guide == null:
		return false
	if not _first_hour_should_start(
		true, AppState.resume_requested, FirstHourGuide.is_dismissed()
	):
		return false
	_first_hour_hut_id = -1
	_first_hour_scanned = false
	_first_hour_complete_toasted = false
	# A New City starts that slot's objective store fresh; a reloaded city
	# never opens the guide, so only genuine new campaigns clear it.
	FirstHourGuide.clear_stored(AppState.selected_slot)
	first_hour_guide.set_slot(AppState.selected_slot)
	var opened: bool = first_hour_guide.open()
	_refresh_first_hour_guide()
	return opened or first_hour_guide.is_open()


func _focus_first_hour_guide() -> bool:
	if first_hour_guide == null:
		return false
	return bool(first_hour_guide.focus_guide())


## A hut is a curated residential starter. The sandbox's default acceptance
## house is intentionally excluded so the guide teaches the starter cycle.
func _first_hour_is_hut(info: Dictionary) -> bool:
	var id := str(info.get("id", ""))
	return id.begins_with("base:") and int(info.get("resident_capacity", 0)) > 0


func _note_first_hour_placement(placement: Dictionary) -> void:
	if placement.is_empty() or _first_hour_hut_id >= 0:
		return
	var info := _info_for_path(_placement_blueprint_path(placement, blueprint_path))
	if _first_hour_is_hut(info):
		_first_hour_hut_id = int(placement.get("id", -1))
		_first_hour_scanned = true


## One scan for a guide that opens on a city where a hut already exists (for
## example a restarted New City on an existing store). Later placements update
## the cache through `_note_first_hour_placement` instead of rescanning.
func _first_hour_find_hut() -> int:
	var state: Dictionary = core.world_placements()
	for placement in state.get("placements", []):
		var info := _info_for_path(_placement_blueprint_path(placement, blueprint_path))
		if _first_hour_is_hut(info):
			return int(placement.get("id", -1))
	return -1


func _first_hour_state() -> Dictionary:
	var selected_info := _info_for_path(blueprint_path)
	var selected_hut := _first_hour_is_hut(selected_info)
	if _first_hour_hut_id < 0 and not _first_hour_scanned:
		_first_hour_scanned = true
		_first_hour_hut_id = _first_hour_find_hut()
	var hut_id := _first_hour_hut_id
	var commit := hut_id >= 0
	var finish := false
	if commit:
		var site := _construction_site_for(hut_id)
		finish = site.is_empty() or bool(site.get("complete", false))
	var city: Dictionary = core.city_summary()
	var population := int(city.get("population", 0))
	var coverage := _first_hour_coverage_state()
	var water := bool(coverage.get("water", false)) and bool(coverage.get("power", false))
	var service := bool(coverage.get("service", false))
	var home_point: Vector2 = coverage.get("home_point", Vector2(FIXTURE_X, FIXTURE_Z))
	var jobs: Array = coverage.get("jobs", [])
	var water_target := _first_hour_nearest_job(jobs, home_point, false)
	var service_target := _first_hour_nearest_job(jobs, home_point, true)
	var advice := ""
	if not commit:
		if selected_hut:
			advice = _first_hour_funds_advice(selected_info)
		else:
			advice = _first_hour_cheapest_advice()
	var next := _first_hour_next_state()
	return {
		"road": core.road_count() > 0,
		"hut": selected_hut or commit,
		"commit": commit,
		"finish": finish,
		"residents": population >= FirstHourGuide.RESIDENT_TARGET,
		"water": water,
		"service": service,
		"budget": _first_hour_budget_seen,
		"services": bool(next.get("services", false)),
		"upgrade": bool(next.get("upgrade", false)),
		"one_way": bool(next.get("one_way", false)),
		"terraform": bool(next.get("terraform", false)),
		"bus": bool(next.get("bus", false)),
		"population": population,
		"advice": advice,
		"targets": {
			"water": water_target >= 0,
			"service": service_target >= 0,
			"budget": true,
			"services": true,
			"upgrade": not _first_hour_completed_buildings().is_empty(),
			"one_way": true,
			"terraform": true,
			"bus": true,
		},
	}


## Live truth for the optional next-steps page: overlay seen, a placement
## upgraded above tier 0, a one-way road segment, a terrain delta, and a
## committed transit line. All reads; sticky persistence lives in the card.
func _first_hour_next_state() -> Dictionary:
	var upgraded := false
	var placements: Dictionary = core.world_placements()
	for placement in placements.get("placements", []):
		if int(placement.get("upgrade_tier", 0)) > 0:
			upgraded = true
			break
	var one_way := false
	var roads: Dictionary = core.roads()
	if bool(roads.get("ok", false)):
		for road in roads.get("roads", []):
			if bool(road.get("one_way", false)):
				one_way = true
				break
	var terraform := int(core.terrain_delta_count()) > 0
	var transit: Dictionary = core.transit_state()
	var bus := bool(transit.get("open", false)) and int(transit.get("lines", 0)) > 0
	return {
		"services": _first_hour_coverage_seen or service_coverage_visible,
		"upgrade": upgraded,
		"one_way": one_way,
		"terraform": terraform,
		"bus": bus,
	}


## Completed placements, used by the upgrade Show me target.
func _first_hour_completed_buildings() -> Array:
	var result: Array = []
	var placements: Dictionary = core.world_placements()
	var construction := _construction_index()
	for placement in placements.get("placements", []):
		var id := int(placement.get("id", -1))
		if id < 0:
			continue
		var site: Dictionary = construction.get(id, {})
		if not site.is_empty() and not bool(site.get("complete", false)):
			continue
		result.append(id)
	return result


## Completed homes and job buildings plus utility/civic coverage. Everything is
## read from the live bridge state (placements, construction, utilities,
## services); no flag is trusted and nothing is mutated.
func _first_hour_coverage_state() -> Dictionary:
	var placements: Dictionary = core.world_placements()
	var construction := _construction_index()
	var homes: Array = []
	var jobs: Array = []
	for placement in placements.get("placements", []):
		var id := int(placement.get("id", -1))
		if id < 0:
			continue
		var site: Dictionary = construction.get(id, {})
		if not site.is_empty() and not bool(site.get("complete", false)):
			continue
		var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
		if center.size() != 3:
			continue
		var is_home := int(placement.get("resident_capacity", 0)) > 0
		var has_jobs := int(placement.get("job_slots", 0)) > 0
		var entry := {
			"id": id,
			"x": float(center[0]),
			"z": float(center[2]),
			"home": is_home,
			"blueprint_id": str(placement.get("blueprint_id", "")),
		}
		if is_home:
			homes.append(entry)
		if has_jobs:
			jobs.append(entry)
	var utilities: Dictionary = core.utilities_state()
	var services: Dictionary = core.services_state()
	var home_point := Vector2(FIXTURE_X, FIXTURE_Z)
	if not homes.is_empty():
		home_point = Vector2(float(homes[0].get("x", FIXTURE_X)), float(homes[0].get("z", FIXTURE_Z)))
	var utility_sites: Array = utilities.get("sites", [])
	var service_sites: Array = services.get("sites", [])
	return {
		"water": _first_hour_sites_cover(utility_sites, "water", homes),
		"power": _first_hour_sites_cover(utility_sites, "power", homes),
		"service": _first_hour_sites_cover(service_sites, "school", homes)
			or _first_hour_sites_cover(service_sites, "clinic", homes),
		"homes": homes,
		"jobs": jobs,
		"home_point": home_point,
	}


## True when one operational site of `kind` covers at least one completed home.
func _first_hour_sites_cover(sites: Array, kind: String, homes: Array) -> bool:
	if homes.is_empty():
		return false
	for site in sites:
		if str(site.get("kind", "")) != kind:
			continue
		if float(site.get("build_days_remaining", 0.0)) > 0.0:
			continue
		for home in homes:
			if _first_hour_site_covers(site, home):
				return true
	return false


func _first_hour_site_covers(site: Dictionary, home: Dictionary) -> bool:
	var radius := float(site.get("radius_m", 0.0))
	var dx := float(site.get("center_x", 0.0)) - float(home.get("x", 0.0))
	var dz := float(site.get("center_z", 0.0)) - float(home.get("z", 0.0))
	return dx * dx + dz * dz <= radius * radius


## Nearest completed job building to a point. The service target prefers a
## school or clinic blueprint so Show me points at the natural place to press K.
func _first_hour_nearest_job(jobs: Array, from: Vector2, prefer_civic := false) -> int:
	var best := -1
	var best_distance := INF
	for pass_index in 2:
		for job in jobs:
			var blueprint_id := str(job.get("blueprint_id", ""))
			var civic := blueprint_id == "base:school" or blueprint_id == "base:clinic"
			if prefer_civic and pass_index == 0 and not civic:
				continue
			var dx := float(job.get("x", 0.0)) - from.x
			var dz := float(job.get("z", 0.0)) - from.y
			var distance := dx * dx + dz * dz
			if distance < best_distance:
				best_distance = distance
				best = int(job.get("id", -1))
		if best >= 0:
			return best
	return best


func _on_first_hour_show_me(id: String) -> void:
	match id:
		"budget":
			if not dashboard_visible:
				_toggle_dashboard()
			_show_campaign_toast(i18n.t("base.ui.first_hour.show.budget"))
			_refresh_first_hour_guide()
			return
		"water", "service":
			var coverage := _first_hour_coverage_state()
			var home_point: Vector2 = coverage.get(
				"home_point", Vector2(FIXTURE_X, FIXTURE_Z)
			)
			var target := _first_hour_nearest_job(
				coverage.get("jobs", []), home_point, id == "service"
			)
			if target < 0:
				return
			_select_placement(target)
			_show_campaign_toast(i18n.t("base.ui.first_hour.show.%s" % id))
			return
		"services":
			if not service_coverage_visible:
				_toggle_service_coverage()
			elif service_coverage_overlay != null \
					and service_coverage_overlay.mode() != "service":
				service_coverage_overlay.set_mode("service")
				_refresh_service_coverage()
				_announce_service_coverage()
			_show_campaign_toast(i18n.t("base.ui.first_hour.show.services"))
			_refresh_first_hour_guide()
			return
		"upgrade":
			var buildings := _first_hour_completed_buildings()
			if buildings.is_empty():
				return
			var target_id := selected_id if buildings.has(selected_id) \
				else int(buildings[0])
			if selected_id != target_id:
				_select_placement(target_id)
			_trigger_selected_upgrade()
			_show_campaign_toast(i18n.t("base.ui.first_hour.show.upgrade"))
			_refresh_first_hour_guide()
			return
		"one_way":
			if not road_mode:
				_toggle_road_mode()
			_show_campaign_toast(i18n.t("base.ui.first_hour.show.one_way"))
			_refresh_first_hour_guide()
			return
		"terraform":
			if dashboard_visible:
				_toggle_dashboard()
			if terraform_tool != null and not terraform_tool.is_armed():
				_toggle_terraform()
			_show_campaign_toast(i18n.t("base.ui.first_hour.show.terraform"))
			_refresh_first_hour_guide()
			return
		"bus":
			if not bus_mode:
				_toggle_bus_mode()
			_show_campaign_toast(i18n.t("base.ui.first_hour.show.bus"))
			_refresh_first_hour_guide()
			return


## Reset steps on the card also drops the session's treasury acknowledgement
## and the coverage-overlay seen flag, so live state re-derives cleanly.
func _on_first_hour_reset() -> void:
	_first_hour_budget_seen = false
	_first_hour_coverage_seen = false
	_refresh_first_hour_guide()


## Funds guard: the bridge charges a 3% first installment when a placement is
## committed. If the treasury cannot cover it, name a real way forward (the L
## loan, or the cheaper Tent from the same starter catalog); otherwise say to
## save up. The guide is never a dead end.
func _first_hour_funds_advice(info: Dictionary) -> String:
	if int(info.get("resident_capacity", 0)) <= 0:
		return ""
	var need := snappedf(float(info.get("material_cost", 0.0)) * 0.03, 0.01)
	var economy: Dictionary = core.economy_state()
	var balance := float(economy.get("balance", STARTING_TREASURY))
	if balance + 0.0001 >= need:
		return ""
	var id := str(info.get("id", ""))
	var name := _starter_display(id, id)
	var lines: Array[String] = [
		i18n.t("base.ui.first_hour.funds.need", {
			"name": name,
			"need": i18n.format_float(need, 0),
			"balance": i18n.format_float(balance, 0),
		}),
	]
	if bool(economy.get("can_borrow", true)):
		lines.append(i18n.t("base.ui.first_hour.funds.loan", {
			"amount": i18n.format_float(LOAN_AMOUNT, 0),
		}))
	else:
		lines.append(i18n.t("base.ui.first_hour.funds.save"))
	var cheaper := _first_hour_cheaper_hut(id, float(info.get("material_cost", 0.0)))
	if cheaper != "":
		lines.append(i18n.t("base.ui.first_hour.funds.cheaper", {"name": cheaper}))
	return " ".join(lines)


## While the player has not selected a hut yet, warn early only when even the
## cheapest available starter is out of reach.
func _first_hour_cheapest_advice() -> String:
	var catalog: Dictionary = core.starter_library(SEED)
	if not bool(catalog.get("ok", false)):
		return ""
	var cheapest := {}
	for item in catalog.get("items", []):
		if not bool(item.get("available", false)) or int(item.get("resident_capacity", 0)) <= 0:
			continue
		if cheapest.is_empty() \
				or float(item.get("material_cost", 0.0)) < float(cheapest.get("material_cost", 0.0)):
			cheapest = item
	if cheapest.is_empty():
		return ""
	return _first_hour_funds_advice(cheapest)


func _first_hour_cheaper_hut(current_id: String, current_cost: float) -> String:
	var catalog: Dictionary = core.starter_library(SEED)
	if not bool(catalog.get("ok", false)):
		return ""
	var best_name := ""
	var best_cost := current_cost
	for item in catalog.get("items", []):
		var id := str(item.get("id", ""))
		var cost := float(item.get("material_cost", 0.0))
		if id == current_id or not bool(item.get("available", false)):
			continue
		if int(item.get("resident_capacity", 0)) <= 0:
			continue
		if cost >= best_cost - 0.001:
			continue
		best_cost = cost
		best_name = _starter_display(id, str(item.get("name", id)))
	return best_name


func _refresh_first_hour_guide() -> void:
	if first_hour_guide == null or not first_hour_guide.is_open():
		return
	first_hour_guide.refresh(_first_hour_state())


func _on_first_hour_step_completed(_id: String, title: String) -> void:
	_first_hour_toast_calls += 1
	_show_campaign_toast(i18n.t("base.ui.first_hour.toast", {"title": title}))


func _on_first_hour_completed() -> void:
	if _first_hour_complete_toasted:
		return
	_first_hour_complete_toasted = true
	_first_hour_toast_calls += 1
	_show_campaign_toast(i18n.t("base.ui.first_hour.toast.done"))


## Simulated clock source for the notification history's age text.
func _simulated_now() -> float:
	return _game_seconds


## The history is presentation-only. Both in-place city load and the new-city
## bootstrap clear it; a fresh scene starts empty by construction.
func reset_notification_history() -> void:
	toast_center.clear()
	_last_toast_focus = {}
	_clear_toast_a11y()


## Drop queued announcements when the history resets or the tutorial hides
## its toasts. The live region is cleared so no stale line is read later.
func _clear_toast_a11y() -> void:
	toast_a11y.reset_queue()
	if campaign_toast_a11y != null:
		campaign_toast_a11y.text = ""
		campaign_toast_a11y.accessibility_live = ToastA11y.A11Y_LIVE_OFF


func _tick_campaign_toast(delta: float) -> void:
	if campaign_toast == null or not campaign_toast.visible:
		return
	campaign_toast_remaining = maxf(0.0, campaign_toast_remaining - maxf(0.0, delta))
	if campaign_toast_remaining <= 0.0:
		campaign_toast.visible = false


## Turns the derived tutorial/population deltas into one transient line. The
## first read seeds the baseline (load and resume stay quiet) and campaign mode
## is the only caller. Newer events replace the current toast.
func _update_campaign_feedback(campaign_state: Dictionary, tutorial: Dictionary) -> void:
	if not campaign_active:
		return
	if _tutorial_skipped:
		if campaign_panel != null:
			campaign_panel.hide_now()
		if campaign_toast != null:
			campaign_toast.visible = false
		_set_campaign_guided_step("")
		return
	_set_campaign_guided_step(str(campaign_state.get("current", "")))
	var completed := int(campaign_state.get("completed", 0))
	var population := int(campaign_state.get("population", 0))
	var steps: Array = tutorial.get("steps", []) if tutorial.get("steps", []) is Array else []
	var done_ids := {}
	for step in steps:
		if step is Dictionary and bool(step.get("done", false)):
			done_ids[str(step.get("id", ""))] = true
	if _campaign_prev_completed < 0:
		_campaign_prev_completed = completed
		_campaign_prev_population = population
		_campaign_done_ids = done_ids
		_campaign_first_resident_toasted = population >= 1
		_campaign_complete_toasted = bool(campaign_state.get("complete", false))
		return
	if completed > _campaign_prev_completed:
		var title := ""
		for step in steps:
			if not (step is Dictionary):
				continue
			var id := str(step.get("id", ""))
			if bool(step.get("done", false)) and not _campaign_done_ids.has(id):
				title = _tutorial_display(id, str(step.get("title", id)))
		if not title.is_empty():
			_show_campaign_toast(
				i18n.t("base.ui.campaign.toast.complete", {"title": title}),
				CAMPAIGN_TOAST_SECONDS, "info", "construction"
			)
	if population >= 1 and _campaign_prev_population < 1 and not _campaign_first_resident_toasted:
		_campaign_first_resident_toasted = true
		_show_campaign_toast(
			i18n.t("base.ui.campaign.toast.first_resident"),
			CAMPAIGN_TOAST_SECONDS, "info", "citizens"
		)
	if bool(campaign_state.get("complete", false)) and not _campaign_complete_toasted:
		_campaign_complete_toasted = true
		_show_campaign_toast(
			i18n.t("base.ui.campaign.toast.all_complete"),
			CAMPAIGN_TOAST_SECONDS, "info", "system"
		)
	_campaign_prev_completed = completed
	_campaign_prev_population = population
	_campaign_done_ids = done_ids


## Shift+K hides the guided panel and suppresses tutorial toasts. Replaying
## reseeds the toast baseline so the current derived state never fires a fake
## completion; the objectives themselves are untouched.
func _toggle_tutorial_skip() -> void:
	if not campaign_active:
		return
	_tutorial_skipped = not _tutorial_skipped
	_save_tutorial_skip()
	if _tutorial_skipped:
		_clear_toast_a11y()
		_campaign_prev_completed = -1
		if campaign_panel != null:
			campaign_panel.hide_now()
		if campaign_toast != null:
			campaign_toast.visible = false
		_set_campaign_guided_step("")
		_set_modal(i18n.t("base.ui.campaign.skip_on"), false)
	else:
		_campaign_prev_completed = -1
		_campaign_prev_population = 0
		_campaign_done_ids = {}
		if campaign_panel != null:
			campaign_panel.reveal()
			campaign_panel.refresh(core.tutorial_state(SEED), 0)
		_refresh_free_play_hint()
		_set_modal(i18n.t("base.ui.campaign.skip_off"), false)

func _tutorial_skip_path() -> String:
	return "user://tutorial_skip.cfg"

func _load_tutorial_skip() -> void:
	var config := ConfigFile.new()
	if config.load(_tutorial_skip_path()) == OK:
		_tutorial_skipped = bool(config.get_value("tutorial", "skipped", false))

func _save_tutorial_skip() -> void:
	var config := ConfigFile.new()
	config.set_value("tutorial", "skipped", _tutorial_skipped)
	var error := config.save(_tutorial_skip_path())
	if error != OK:
		push_warning("Could not write %s: %s" % [_tutorial_skip_path(), error_string(error)])

func _set_campaign_guided_step(step: String) -> void:
	if _campaign_guided_selecting:
		return
	if step == _campaign_guided_step:
		return
	_campaign_guided_step = step
	_campaign_explicit_cycle = false
	if step != "house" or _campaign_house_selected or _campaign_guided_selecting:
		return
	if not _refresh_starter_order():
		return
	var index := starter_ids.find("base:cottage")
	if index < 0:
		return
	_campaign_guided_selecting = true
	if _select_starter(index, false):
		_campaign_house_selected = true
	_campaign_guided_selecting = false


func _maybe_show_campaign_trade_toast(placement: Dictionary) -> void:
	if not campaign_active:
		return
	var keys := {"lumber_camp": "I", "farm": "I", "well": "U", "school": "K"}
	if not keys.has(_campaign_guided_step):
		return
	if int(placement.get("job_slots", 0)) <= 0:
		return
	var site := _construction_site_for(int(placement.get("id", -1)))
	if not (site.is_empty() or bool(site.get("complete", false))):
		return
	if bool(_campaign_trade_toasted.get(_campaign_guided_step, false)):
		return
	_campaign_trade_toasted[_campaign_guided_step] = true
	_campaign_trade_toast_calls += 1
	_show_campaign_toast(i18n.t("base.ui.campaign.toast.press", {
		"key": keys[_campaign_guided_step],
		"title": _tutorial_display(_campaign_guided_step, _campaign_guided_step),
	}), CAMPAIGN_TOAST_SECONDS, "info", "construction", _placement_toast_focus(placement))


func _start_campaign_intro() -> void:
	if mayor_camera == null:
		return
	campaign_intro_active = true
	_campaign_intro_elapsed = 0.0
	_campaign_intro_to_distance = mayor_camera.distance
	_campaign_intro_to_pitch = mayor_camera.pitch_deg
	_campaign_intro_to_yaw = mayor_camera.yaw_deg
	_campaign_intro_to_target = mayor_camera.target
	_campaign_intro_from_distance = clampf(
		mayor_camera.distance * CAMPAIGN_INTRO_DISTANCE_SCALE,
		mayor_camera.min_distance_m,
		mayor_camera.max_distance_m
	)
	_campaign_intro_from_pitch = clampf(
		mayor_camera.pitch_deg + 17.0, mayor_camera.min_pitch_deg, mayor_camera.max_pitch_deg
	)
	_campaign_intro_from_yaw = mayor_camera.yaw_deg - 30.0
	mayor_camera.distance = _campaign_intro_from_distance
	mayor_camera.pitch_deg = _campaign_intro_from_pitch
	mayor_camera.yaw_deg = _campaign_intro_from_yaw
	mayor_camera.refresh()


func _tick_campaign_intro(delta: float) -> void:
	if not campaign_intro_active or mayor_camera == null:
		return
	if mayor_camera.reduced_motion:
		_campaign_intro_elapsed = CAMPAIGN_INTRO_SECONDS
	else:
		_campaign_intro_elapsed += delta
	var t := clampf(_campaign_intro_elapsed / CAMPAIGN_INTRO_SECONDS, 0.0, 1.0)
	var eased := 1.0 - pow(1.0 - t, 3.0)
	mayor_camera.distance = lerpf(_campaign_intro_from_distance, _campaign_intro_to_distance, eased)
	mayor_camera.pitch_deg = lerpf(_campaign_intro_from_pitch, _campaign_intro_to_pitch, eased)
	mayor_camera.yaw_deg = lerpf(_campaign_intro_from_yaw, _campaign_intro_to_yaw, eased)
	mayor_camera.target = _campaign_intro_to_target
	mayor_camera.refresh()
	if t >= 1.0:
		campaign_intro_active = false


func _cancel_campaign_intro() -> void:
	campaign_intro_active = false


func _campaign_intro_event_cancels(event: InputEvent) -> bool:
	if event is InputEventKey and event.pressed and not event.echo:
		return event.physical_keycode in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_Q, KEY_E]
	if event is InputEventMouseButton and event.pressed:
		return event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]
	return false


func _free_play_hint_wanted() -> bool:
	if not campaign_active or not _campaign_tutorial_complete:
		return false
	if modal_label != null and modal_label.visible:
		return false
	return pause_menu == null or not pause_menu.is_open()


func _refresh_free_play_hint() -> void:
	if campaign_panel == null:
		return
	var wanted := _free_play_hint_wanted()
	var state := 1 if wanted else 0
	if state == _free_play_hint_state:
		return
	_free_play_hint_state = state
	campaign_panel.set_free_play_hint(wanted)


## Skip/replay contract: the panel hides without touching derived objectives,
## the preference persists, and replay reseeds the toast baseline quietly.
func _run_tutorial_skip_smoke() -> void:
	var checks := 0
	var status := "ok"
	_tutorial_skipped = false
	DirAccess.remove_absolute(ProjectSettings.globalize_path(_tutorial_skip_path()))
	if campaign_panel != null:
		campaign_panel.reveal()
	checks += 1
	if campaign_panel == null or not campaign_panel.visible:
		status = "panel"
	_toggle_tutorial_skip()
	checks += 1
	if not _tutorial_skipped or campaign_panel.visible:
		status = "skip"
	checks += 1
	var config := ConfigFile.new()
	if config.load(_tutorial_skip_path()) != OK or not bool(config.get_value("tutorial", "skipped", false)):
		status = "persist"
	checks += 1
	var tutorial: Dictionary = core.tutorial_state(SEED)
	var campaign_state: Dictionary = campaign_panel.refresh(tutorial, 0)
	_update_campaign_feedback(campaign_state, tutorial)
	checks += 1
	if campaign_panel.visible or campaign_toast.visible:
		status = "suppressed"
	_toggle_tutorial_skip()
	checks += 1
	if _tutorial_skipped or not campaign_panel.visible:
		status = "replay"
	checks += 1
	if _campaign_prev_completed != -1:
		status = "baseline"
	checks += 1
	i18n.set_locale("de")
	if i18n.t("base.ui.campaign.skip_on") == i18n.t("base.ui.campaign.skip_off"):
		status = "locale"
	i18n.set_locale("en")
	checks += 1
	if not i18n.t("base.ui.campaign.skip_on").is_empty():
		pass
	else:
		status = "text"
	if status == "ok":
		print("CAMPAIGN_SKIP status=ok checks=%d skip=1 replay=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Campaign skip smoke failed: %s" % status)
		print("CAMPAIGN_SKIP status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)

func _run_campaign_intro_smoke() -> void:
	var checks := 0
	var status := "ok"
	checks += 1
	if mayor_camera == null:
		status = "camera"
	checks += 1
	var start_distance: float = mayor_camera.distance
	_start_campaign_intro()
	if not campaign_intro_active or is_equal_approx(mayor_camera.distance, _campaign_intro_to_distance):
		status = "start"
	checks += 1
	_tick_campaign_intro(CAMPAIGN_INTRO_SECONDS)
	if campaign_intro_active:
		status = "finish"
	checks += 1
	if absf(mayor_camera.distance - _campaign_intro_to_distance) > CAMPAIGN_INTRO_EPS_M:
		status = "distance"
	checks += 1
	_start_campaign_intro()
	_smoke_press_key(KEY_W)
	var cancelled_at: float = mayor_camera.distance
	if campaign_intro_active:
		status = "cancel"
	checks += 1
	_tick_campaign_intro(1.0)
	if absf(mayor_camera.distance - cancelled_at) > CAMPAIGN_INTRO_EPS_M:
		status = "drift"
	checks += 1
	campaign_active = true
	_campaign_tutorial_complete = true
	_campaign_founded_shown = true
	_set_modal("", false)
	_free_play_hint_state = -1
	_refresh_free_play_hint()
	if not campaign_panel.free_play_hint_visible():
		status = "hint"
	checks += 1
	var en_hint: String = campaign_panel.free_play_hint_text()
	i18n.set_locale("de")
	campaign_panel.configure(i18n)
	_free_play_hint_state = -1
	_refresh_free_play_hint()
	var de_hint: String = campaign_panel.free_play_hint_text()
	i18n.set_locale("en")
	campaign_panel.configure(i18n)
	_campaign_tutorial_complete = false
	_refresh_free_play_hint()
	if de_hint.is_empty() or de_hint == en_hint or campaign_panel.free_play_hint_visible():
		status = "hint_i18n"
	checks += 1
	if campaign_panel.accessibility_description.length() > 160:
		status = "a11y"
	checks += 1
	if status == "ok":
		print("CAMPAIGN_INTRO status=ok checks=%d" % checks)
		get_tree().quit(0)
	else:
		print("CAMPAIGN_INTRO status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


func _run_campaign_trade_smoke() -> void:
	var checks := 0
	var status := "ok"
	campaign_active = true
	_campaign_guided_step = ""
	_campaign_trade_toasted.clear()
	_campaign_trade_toast_calls = 0
	_set_campaign_guided_step("lumber_camp")
	checks += 1
	if _campaign_guided_step != "lumber_camp":
		status = "step"
	_maybe_show_campaign_trade_toast({"id": -1, "job_slots": 1})
	checks += 1
	if _campaign_trade_toast_calls != 1:
		status = "toast"
	_maybe_show_campaign_trade_toast({"id": -1, "job_slots": 1})
	checks += 1
	if _campaign_trade_toast_calls != 1:
		status = "repeat"
	_set_campaign_guided_step("farm")
	_maybe_show_campaign_trade_toast({"id": -1, "job_slots": 1})
	checks += 1
	if _campaign_trade_toast_calls != 2:
		status = "next_step"
	_set_campaign_guided_step("house")
	checks += 1
	if _campaign_guided_step != "house":
		status = "house"
	if status == "ok":
		print("CAMPAIGN_TRADE status=ok checks=%d" % checks)
		get_tree().quit(0)
	else:
		print("CAMPAIGN_TRADE status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


func _run_campaign_toast_smoke() -> void:
	var checks := 0
	var status := "ok"
	_show_campaign_toast("toast-probe", CAMPAIGN_TOAST_SECONDS, "info", "construction")
	checks += 1
	if campaign_toast == null or not campaign_toast.visible:
		status = "show"
	checks += 1
	if campaign_toast == null or campaign_toast.text != "toast-probe":
		status = "text"
	checks += 1
	if campaign_toast == null or campaign_toast.mouse_filter != Control.MOUSE_FILTER_IGNORE:
		status = "mouse"
	checks += 1
	if campaign_toast == null or campaign_toast.focus_mode != Control.FOCUS_NONE:
		status = "focus"
	_tick_campaign_toast(CAMPAIGN_TOAST_SECONDS - 0.1)
	checks += 1
	if campaign_toast == null or not campaign_toast.visible:
		status = "early_hide"
	_tick_campaign_toast(0.2)
	checks += 1
	if campaign_toast == null or campaign_toast.visible:
		status = "late_hide"

	i18n.set_locale("en")
	checks += 1
	if i18n.t("base.ui.campaign.toast.first_resident") != "The first residents have moved in.":
		status = "en_first"
	checks += 1
	if i18n.t("base.ui.campaign.toast.complete", {"title": "Test"}) != "Objective complete: Test":
		status = "en_complete"
	checks += 1
	if i18n.t("base.ui.campaign.toast.all_complete") != "Settlement founded — free play unlocked.":
		status = "en_all"

	i18n.set_locale("de")
	checks += 1
	if i18n.t("base.ui.campaign.toast.first_resident") != "Die ersten Bewohner sind eingezogen.":
		status = "de_first"
	checks += 1
	if i18n.t("base.ui.campaign.toast.complete", {"title": "Test"}) != "Ziel erfüllt: Test":
		status = "de_complete"
	checks += 1
	if i18n.t("base.ui.campaign.toast.all_complete") != "Siedlung gegründet — freies Spiel freigeschaltet.":
		status = "de_all"

	if status != "ok":
		push_error("Campaign toast smoke failed: " + status)
		print("CAMPAIGN_TOAST status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)
		return
	print("CAMPAIGN_TOAST status=ok checks=%d" % checks)
	get_tree().quit(0)


## Headless campaign performance evidence (docs/94 §19). The probe starts in
## campaign mode, waits for the first derived tutorial state, then samples
## `Performance.TIME_PROCESS` once per frame for a fixed frame count. There are
## no wall-clock sleeps: the frame count, not elapsed time, bounds the probe.
## The measured values depend on the machine, so this is not part of
## `smoke_m0.sh` and never becomes a CI gate; it supports a playtest record.
func _run_campaign_perf_smoke() -> void:
	var checks := 0
	var status := "ok"
	checks += 1
	if not campaign_active:
		status = "campaign"
	checks += 1
	if not _refresh_starter_order() or starter_ids.is_empty() \
			or str(starter_ids[0]) != "base:workshop":
		status = "starter"

	var tutorial: Dictionary = {}
	var waited := 0
	while waited < CAMPAIGN_PERF_TUTORIAL_FRAMES:
		tutorial = core.tutorial_state(SEED)
		if bool(tutorial.get("ok", false)):
			break
		waited += 1
		await get_tree().process_frame
	checks += 1
	if not bool(tutorial.get("ok", false)):
		status = "tutorial"

	var samples := PackedFloat64Array()
	while samples.size() < CAMPAIGN_PERF_FRAMES:
		await get_tree().process_frame
		samples.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
	checks += 1
	if samples.size() != CAMPAIGN_PERF_FRAMES:
		status = "frames"

	var total := 0.0
	for sample in samples:
		total += sample
	var avg := total / float(maxi(samples.size(), 1))
	var sorted := samples.duplicate()
	sorted.sort()
	var p95 := 0.0
	if not sorted.is_empty():
		var index := clampi(int(ceil(0.95 * float(sorted.size()))) - 1, 0, sorted.size() - 1)
		p95 = sorted[index]
	checks += 1
	if not is_finite(avg) or avg < 0.0:
		status = "avg"
	checks += 1
	if not is_finite(p95) or p95 < avg - 0.0005:
		status = "p95"

	if status != "ok":
		push_error("Campaign perf smoke failed: " + status)
		print("CAMPAIGN_PERF frames=%d avg_ms=%.3f p95_ms=%.3f status=%s checks=%d problem=%s" % [
			samples.size(),
			avg,
			p95,
			status,
			checks,
			status,
		])
		get_tree().quit(1)
		return
	print("CAMPAIGN_PERF frames=%d avg_ms=%.3f p95_ms=%.3f status=ok checks=%d" % [
		CAMPAIGN_PERF_FRAMES,
		avg,
		p95,
		checks,
	])
	get_tree().quit(0)

func _cycle_industry() -> void:
	if selected_id < 0:
		_set_modal(i18n.t("base.ui.modal.select_building"), true)
		return
	var selected := _selected_placement()
	if int(selected.get("job_slots", 0)) <= 0:
		_set_modal(i18n.t("base.ui.modal.no_job_slots"), true)
		return
	var current := str(industry_kinds.get(selected_id, ""))
	var next := ""
	match current:
		"":
			next = "lumberjack"
		"lumberjack":
			next = "farm"
		"farm":
			next = "hunt"
		"hunt":
			next = ""
	if next == "":
		core.industry_remove_site(selected_id)
		_set_modal(i18n.t("base.ui.modal.industry_removed"), false)
	else:
		var result: Dictionary = core.industry_add_site(SEED, selected_id, next)
		if not bool(result.get("ok", false)):
			_set_modal(
				i18n.t("base.ui.modal.industry_failed", {
					"code": str(result.get("error_code", result.get("error", ""))),
				}),
				true
			)
			return
		_set_modal(i18n.t("base.ui.modal.industry_selected", {"kind": _content_display("base.content.industry.%s" % next, next)}), false)
	_refresh_industry_visuals()
	_update_hud()

func _setup_utilities() -> void:
	utility_root = Node3D.new()
	utility_root.name = "Utilities"
	add_child(utility_root)

func _setup_services() -> void:
	service_root = Node3D.new()
	service_root.name = "CivicServices"
	add_child(service_root)

func _service_color(kind: String) -> Color:
	match kind:
		"school":
			return Color(0.35, 0.65, 0.95)
		"clinic":
			return Color(0.35, 0.85, 0.55)
		"fire":
			return Color(0.95, 0.35, 0.25)
		"police":
			return Color(0.35, 0.45, 0.85)
		_:
			return Color(0.8, 0.8, 0.8)

func _service_offset(kind: String) -> Vector2:
	match kind:
		"school":
			return Vector2(-1.8, -1.8)
		"clinic":
			return Vector2(1.8, -1.8)
		"fire":
			return Vector2(-1.8, 1.8)
		"police":
			return Vector2(1.8, 1.8)
		_:
			return Vector2.ZERO

func _refresh_service_visuals() -> void:
	if service_root == null:
		return
	for node in service_nodes.values():
		if is_instance_valid(node):
			node.free()
	service_nodes.clear()
	service_kinds.clear()
	if core == null:
		return
	var state: Dictionary = core.services_state()
	for site in state.get("sites", []):
		var id := int(site.get("placement_id", -1))
		if id < 0:
			continue
		var kind := str(site.get("kind", ""))
		if not ["school", "clinic", "fire", "police"].has(kind):
			continue
		service_kinds[id] = kind
		var pivot := Node3D.new()
		pivot.name = "%s%d" % [kind.capitalize(), id]
		var base_y := float(site.get("center_y", 40.0))
		var offset := _service_offset(kind)
		pivot.position = Vector3(
			float(site.get("center_x", 0.0)) + offset.x,
			base_y,
			float(site.get("center_z", 0.0)) + offset.y
		)
		pivot.set_meta("base_y", base_y)
		var color := _service_color(kind)
		var base := MeshInstance3D.new()
		var base_box := BoxMesh.new()
		base_box.size = Vector3(1.8, 0.24, 1.8)
		base.mesh = base_box
		base.position.y = 0.12
		var base_material := StandardMaterial3D.new()
		base_material.albedo_color = color
		base_material.emission_enabled = true
		base_material.emission = color * 0.25
		base.material_override = base_material
		pivot.add_child(base)
		var column := MeshInstance3D.new()
		var column_box := BoxMesh.new()
		column_box.size = Vector3(0.9, 2.2, 0.9)
		column.mesh = column_box
		column.position.y = 1.35
		var column_material := StandardMaterial3D.new()
		column_material.albedo_color = color
		column.material_override = column_material
		pivot.add_child(column)
		var label := Label3D.new()
		label.text = _content_display("base.content.service.%s" % kind, kind.capitalize())
		label.font_size = 34
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.position.y = 3.1
		label.modulate = color
		pivot.add_child(label)
		service_root.add_child(pivot)
		service_nodes["%s:%d" % [kind, id]] = pivot

func _cycle_service() -> void:
	if selected_id < 0:
		_set_modal(i18n.t("base.ui.modal.select_building"), true)
		return
	var selected := _selected_placement()
	if int(selected.get("job_slots", 0)) <= 0:
		_set_modal(i18n.t("base.ui.modal.no_job_slots"), true)
		return
	var current := str(service_kinds.get(selected_id, ""))
	var next := ""
	match current:
		"":
			next = "school"
		"school":
			next = "clinic"
		"clinic":
			next = "fire"
		"fire":
			next = "police"
		"police":
			next = ""
	if next == "":
		core.service_remove_site(SEED, selected_id)
		_set_modal(i18n.t("base.ui.modal.service_removed"), false)
	else:
		var result: Dictionary = core.service_add_site(SEED, selected_id, next)
		if not bool(result.get("ok", false)):
			_set_modal(
				i18n.t("base.ui.modal.service_failed", {
					"code": str(result.get("error_code", result.get("error", ""))),
				}),
				true
			)
			return
		_set_modal(i18n.t("base.ui.modal.service_selected", {"kind": _content_display("base.content.service.%s" % next, next)}), false)
	_refresh_service_visuals()
	_update_hud()

func _utility_color(kind: String) -> Color:
	if kind == "power":
		return Color(0.95, 0.8, 0.25)
	return Color(0.25, 0.65, 0.95)

func _refresh_utility_visuals() -> void:
	if utility_root == null:
		return
	for node in utility_nodes.values():
		if is_instance_valid(node):
			node.free()
	utility_nodes.clear()
	utility_kinds.clear()
	if core == null:
		return
	var state: Dictionary = core.utilities_state()
	for site in state.get("sites", []):
		var id := int(site.get("placement_id", -1))
		if id < 0:
			continue
		var kind := str(site.get("kind", ""))
		if kind != "water" and kind != "power":
			continue
		if not utility_kinds.has(id):
			utility_kinds[id] = []
		utility_kinds[id].append(kind)
		var pivot := Node3D.new()
		pivot.name = "%s%d" % [kind.capitalize(), id]
		var base_y := float(site.get("center_y", 40.0))
		var offset := -1.4 if kind == "water" else 1.4
		pivot.position = Vector3(
			float(site.get("center_x", 0.0)) + offset,
			base_y,
			float(site.get("center_z", 0.0))
		)
		pivot.set_meta("base_y", base_y)
		var color := _utility_color(kind)
		var base := MeshInstance3D.new()
		var base_box := BoxMesh.new()
		base_box.size = Vector3(2.4, 0.22, 2.4)
		base.mesh = base_box
		base.position.y = 0.11
		var base_material := StandardMaterial3D.new()
		base_material.albedo_color = color
		base_material.emission_enabled = true
		base_material.emission = color * 0.25
		base.material_override = base_material
		pivot.add_child(base)
		var pipe := MeshInstance3D.new()
		var pipe_box := BoxMesh.new()
		pipe_box.size = Vector3(0.42, 2.6, 0.42)
		pipe.mesh = pipe_box
		pipe.position.y = 1.4
		var pipe_material := StandardMaterial3D.new()
		pipe_material.albedo_color = color
		pipe.material_override = pipe_material
		pivot.add_child(pipe)
		var label := Label3D.new()
		label.text = _utility_display(kind)
		label.font_size = 36
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.position.y = 3.2
		label.modulate = color
		pivot.add_child(label)
		utility_root.add_child(pivot)
		utility_nodes["%s:%d" % [kind, id]] = pivot
	# A site added or removed changes the served set, so the line overlay is
	# rebuilt here when it is visible. When it is off the cadence owns it.
	if utility_lines != null and utility_lines.is_enabled():
		_refresh_utility_lines()

func _cycle_utility() -> void:
	if selected_id < 0:
		_set_modal(i18n.t("base.ui.modal.select_building"), true)
		return
	var selected := _selected_placement()
	if int(selected.get("job_slots", 0)) <= 0:
		_set_modal(i18n.t("base.ui.modal.no_job_slots"), true)
		return
	var kinds: Array = utility_kinds.get(selected_id, [])
	var has_water := kinds.has("water")
	var has_power := kinds.has("power")
	if not has_water and not has_power:
		var result: Dictionary = core.utility_add_site(SEED, selected_id, "water")
		if not bool(result.get("ok", false)):
			_set_modal(i18n.t("base.ui.modal.utility_failed", {
				"code": str(result.get("error_code", "")),
			}), true)
			return
		_set_modal(i18n.t("base.ui.modal.utility_water"), false)
	elif has_water and not has_power:
		var result: Dictionary = core.utility_add_site(SEED, selected_id, "power")
		if not bool(result.get("ok", false)):
			_set_modal(i18n.t("base.ui.modal.utility_failed", {
				"code": str(result.get("error_code", "")),
			}), true)
			return
		_set_modal(i18n.t("base.ui.modal.utility_water_power"), false)
	elif has_power and not has_water:
		var result: Dictionary = core.utility_add_site(SEED, selected_id, "water")
		if not bool(result.get("ok", false)):
			_set_modal(i18n.t("base.ui.modal.utility_failed", {
				"code": str(result.get("error_code", "")),
			}), true)
			return
		_set_modal(i18n.t("base.ui.modal.utility_water_power"), false)
	else:
		core.utility_remove_site(SEED, selected_id, "water")
		core.utility_remove_site(SEED, selected_id, "power")
		_set_modal(i18n.t("base.ui.modal.utility_removed"), false)
	_refresh_utility_visuals()
	_update_hud()

func _cycle_tax_policy() -> void:
	var state: Dictionary = core.economy_state()
	var resident := float(state.get("tax_per_resident_per_day", 8.0))
	var business := float(state.get("business_tax_per_job_per_day", 4.0))
	var index := -1
	for i in TAX_POLICIES.size():
		var policy: Dictionary = TAX_POLICIES[i]
		if absf(float(policy["resident"]) - resident) < 0.01 and absf(float(policy["business"]) - business) < 0.01:
			index = i
			break
	var next: Dictionary = TAX_POLICIES[(index + 1) % TAX_POLICIES.size()]
	var result: Dictionary = core.economy_set_taxes(
		SEED, float(next["resident"]), float(next["business"])
	)
	if not bool(result.get("ok", false)):
		_set_modal(i18n.t("base.ui.modal.tax_failed", {
			"code": str(result.get("error_code", "")),
		}), true)
		return
	_set_modal(i18n.t("base.ui.modal.tax_policy", {"name": str(next["name"])}), false)
	_update_hud()

func _borrow() -> void:
	var result: Dictionary = core.economy_borrow(SEED, LOAN_AMOUNT)
	if not bool(result.get("ok", false)):
		_set_modal(i18n.t("base.ui.modal.loan_rejected", {
			"code": str(result.get("error_code", "")),
		}), true)
		_update_hud()
		return
	_set_modal(i18n.t("base.ui.modal.loan_taken", {
		"amount": "%.0f" % LOAN_AMOUNT,
		"debt": "%.0f" % float(result.get("debt", 0.0)),
	}), false)
	_update_hud()

func _found_settlement() -> bool:
	if _editing_blocked():
		return false
	var state: Dictionary = core.settlements()
	var used: Dictionary = {}
	for settlement in state.get("settlements", []):
		used[str(settlement.get("name", "")).to_lower()] = true
	var index: int = core.settlement_count() + 1
	var name := "Settlement %d" % index
	while used.has(name.to_lower()):
		index += 1
		name = "Settlement %d" % index
	var result: Dictionary = core.settlement_found(
		SEED,
		name,
		"player",
		roundi(target_x),
		roundi(target_z),
		64
	)
	if not bool(result.get("ok", false)):
		_set_modal(i18n.t("base.ui.modal.settlement_rejected", {
			"code": str(result.get("error_code", "unknown")),
		}), true)
		_update_hud()
		return false
	_add_settlement_node(result.get("settlement", {}))
	_set_modal(i18n.t("base.ui.modal.settlement_founded", {
		"name": str(result.get("settlement", {}).get("name", "settlement")),
	}), false)
	_update_hud()
	if dashboard_visible:
		_update_dashboard()
	return true

func _clear_settlements() -> void:
	core.settlement_clear()
	_clear_settlement_nodes()
	_cancel_settlement_rename()
	settlement_release_armed_id = -1
	settlement_remove_armed_id = -1
	selected_settlement_id = -1
	if heatmap_visible:
		_refresh_heatmap()
	_set_modal(i18n.t("base.ui.modal.settlements_cleared"), false)
	_update_hud()
	if dashboard_visible:
		_update_dashboard()

func _rebuild_settlements() -> void:
	_clear_settlement_nodes()
	var state: Dictionary = core.settlements()
	for settlement in state.get("settlements", []):
		_add_settlement_node(settlement)
	# A load may replace the layer with different ids; keep a still-valid
	# selection and drop a removed or foreign one.
	_validate_settlement_selection(state)

func _clear_settlement_nodes() -> void:
	for node in settlement_nodes.values():
		if is_instance_valid(node):
			node.free()
	settlement_nodes.clear()

func _add_settlement_node(settlement: Dictionary) -> void:
	var id := int(settlement.get("id", -1))
	if id < 0 or settlement_nodes.has(id):
		return
	var center: PackedInt32Array = settlement.get("center", PackedInt32Array())
	if center.size() != 2:
		return
	var ground: float = core.world_height_at(SEED, center[0], center[1])
	if ground < 0.0:
		return
	var radius := float(settlement.get("radius_m", 0))
	if radius < 1.0:
		return
	var root := Node3D.new()
	root.position = Vector3(center[0], ground, center[1])
	root.set_meta("radius_m", radius)
	root.set_meta("owner", str(settlement.get("owner", "player")))

	var ring_mesh := ImmediateMesh.new()
	ring_mesh.surface_begin(Mesh.PRIMITIVE_LINES, settlement_material)
	var segments := 64
	for index in range(segments):
		var a0 := TAU * float(index) / float(segments)
		var a1 := TAU * float(index + 1) / float(segments)
		var p0 := Vector3(cos(a0) * radius, 0.0, sin(a0) * radius)
		var p1 := Vector3(cos(a1) * radius, 0.0, sin(a1) * radius)
		var h0: float = core.world_height_at(SEED, root.position.x + p0.x, root.position.z + p0.z)
		var h1: float = core.world_height_at(SEED, root.position.x + p1.x, root.position.z + p1.z)
		p0.y = (h0 - ground) + 0.5 if h0 >= 0.0 else 0.5
		p1.y = (h1 - ground) + 0.5 if h1 >= 0.0 else 0.5
		ring_mesh.surface_add_vertex(p0)
		ring_mesh.surface_add_vertex(p1)
	ring_mesh.surface_end()
	var ring := MeshInstance3D.new()
	ring.mesh = ring_mesh
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(ring)

	var label := Label3D.new()
	label.text = "%s\n%s" % [
		str(settlement.get("name", "Settlement")),
		str(settlement.get("owner", "player")),
	]
	label.position = Vector3(0.0, 5.0, 0.0)
	label.font_size = 64
	label.pixel_size = 0.02
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.modulate = Color(1.0, 0.9, 0.5)
	root.add_child(label)

	settlement_root.add_child(root)
	settlement_nodes[id] = root

func _settlement_node_matches(settlement: Dictionary) -> bool:
	var id := int(settlement.get("id", -1))
	var root: Node3D = settlement_nodes.get(id) as Node3D
	if not is_instance_valid(root) or root.get_child_count() < 2:
		return false
	var center: PackedInt32Array = settlement.get("center", PackedInt32Array())
	if center.size() != 2:
		return false
	var ring := root.get_child(0) as MeshInstance3D
	var label := root.get_child(1) as Label3D
	if ring == null or not (ring.mesh is ImmediateMesh) or label == null:
		return false
	var radius := float(settlement.get("radius_m", -1))
	var owner := str(settlement.get("owner", ""))
	var arrays: Array = ring.mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	return (
		ring.mesh.get_surface_count() == 1
		and vertices.size() == 128
		and label.text.begins_with(str(settlement.get("name", "")))
		and label.text.contains(owner)
		and absf(float(root.get_meta("radius_m", -1)) - radius) < 0.001
		and str(root.get_meta("owner", "")) == owner
		and absf(root.position.x - center[0]) < 0.001
		and absf(root.position.z - center[1]) < 0.001
	)

## Settlement records in stable ascending-id order (a bridge read by default).
func _settlement_records(state: Dictionary = {}) -> Array:
	var source: Dictionary = state
	if source.is_empty():
		source = core.settlements()
	var value = source.get("settlements", [])
	if not (value is Array):
		return []
	var records: Array = value.duplicate()
	records.sort_custom(_settlement_id_less)
	return records

func _settlement_id_less(a, b) -> bool:
	if not (a is Dictionary) or not (b is Dictionary):
		return false
	return int(a.get("id", 0)) < int(b.get("id", 0))

func _settlement_by_id(id: int, state: Dictionary = {}) -> Dictionary:
	if id < 0:
		return {}
	var records := _settlement_records(state)
	for record in records:
		if int(record.get("id", -1)) == id:
			return record
	return {}

## Read an `[x, z]` centre from a plain or packed array; NAN when malformed.
func _settlement_center(settlement: Dictionary) -> Vector2:
	var value = settlement.get("center", null)
	if not (value is Array or value is PackedInt32Array or value is PackedFloat32Array):
		return Vector2(NAN, NAN)
	if value.size() < 2:
		return Vector2(NAN, NAN)
	return Vector2(float(value[0]), float(value[1]))

func _selected_settlement() -> Dictionary:
	if selected_settlement_id < 0:
		return {}
	return _settlement_by_id(selected_settlement_id)

## Current settlement override centre, or NAN when there is no valid override.
## A missing/malformed selection is cleared so callers fall back cleanly.
func _settlement_focus_center() -> Vector2:
	if selected_settlement_id < 0:
		return Vector2(NAN, NAN)
	var settlement := _settlement_by_id(selected_settlement_id)
	var center := _settlement_center(settlement)
	if not settlement.is_empty() and is_finite(center.x) and is_finite(center.y):
		return center
	settlement_release_armed_id = -1
	settlement_remove_armed_id = -1
	selected_settlement_id = -1
	return Vector2(NAN, NAN)

## Drop a selection whose id disappeared (load, clear, foreign id).
func _validate_settlement_selection(state: Dictionary = {}) -> bool:
	if selected_settlement_id < 0:
		return true
	var settlement := _settlement_by_id(selected_settlement_id, state)
	var center := _settlement_center(settlement)
	if not settlement.is_empty() and is_finite(center.x) and is_finite(center.y):
		return true
	_cancel_settlement_rename()
	settlement_release_armed_id = -1
	settlement_remove_armed_id = -1
	selected_settlement_id = -1
	return false

## Apply a settlement id (or -1 for none) to every dependent query.
func _apply_settlement_selection(id: int) -> int:
	var next_id := -1
	if id >= 0:
		var settlement := _settlement_by_id(id)
		var center := _settlement_center(settlement)
		if not settlement.is_empty() and is_finite(center.x) and is_finite(center.y):
			next_id = id
	if next_id != selected_settlement_id:
		settlement_release_armed_id = -1
		settlement_remove_armed_id = -1
		_cancel_settlement_rename()
	selected_settlement_id = next_id
	dashboard_refresh_accum = 0.0
	if heatmap_visible:
		_refresh_heatmap()
	if dashboard_visible:
		_update_dashboard()
	_update_hud()
	return selected_settlement_id

func _select_settlement(id: int) -> bool:
	var applied := _apply_settlement_selection(id)
	if id < 0:
		return applied < 0
	return applied == id

## Step through `none, id1, id2, ...` in ascending id order, wrapping.
func _cycle_settlement(direction: int) -> int:
	var cycle: Array[int] = [-1]
	for record in _settlement_records():
		var id := int(record.get("id", -1))
		if id >= 0:
			cycle.append(id)
	var index := cycle.find(selected_settlement_id)
	if index < 0:
		index = 0
	var step := -1 if direction < 0 else 1
	var next_index := (index + step + cycle.size()) % cycle.size()
	return _apply_settlement_selection(cycle[next_index])

func _ensure_blueprint() -> bool:
	if not FileAccess.file_exists(blueprint_path):
		if not core.create_editor_volume(0, 0, 0):
			return false
		if not core.editor_build_acceptance_house():
			return false
		var saved: Dictionary = core.editor_save_blueprint(
			blueprint_path,
			"local:acceptance_house",
			"Acceptance House"
		)
		if not bool(saved.get("ok", false)):
			return false

	var info: Dictionary = core.world_blueprint_info(blueprint_path)
	if not bool(info.get("ok", false)):
		_set_modal(i18n.t("base.ui.modal.blueprint_rejected", {
			"code": str(info.get("error_code", "unknown")),
		}), true)
		return false
	blueprint_info = info
	blueprint_info_cache[blueprint_path] = info
	var mesh: ArrayMesh = core.build_blueprint_mesh(blueprint_path)
	if mesh.get_surface_count() == 0:
		_set_modal(i18n.t("base.ui.modal.blueprint_mesh_empty"), true)
		return false
	blueprint_mesh = mesh
	mesh_cache[blueprint_path] = mesh
	var bounds: PackedFloat32Array = info.get("bounds", PackedFloat32Array())
	if bounds.size() != 3:
		_set_modal(i18n.t("base.ui.modal.blueprint_bounds_invalid"), true)
		return false
	ghost_mesh.mesh = mesh
	ghost_mesh.position = Vector3(-bounds[0] * 0.5, 0.0, -bounds[2] * 0.5)
	ghost.visible = true
	return true

func _refresh_preview(force: bool) -> void:
	if blueprint_mesh == null:
		return
	if force:
		last_cell = Vector2i(floori(target_x), floori(target_z))
	preview_validation = core.world_validate_placement(
		SEED, blueprint_path, target_x, target_z, rotation_deg
	)
	preview_valid = bool(preview_validation.get("ok", false))
	preview_error = str(preview_validation.get(
		"error_code", preview_validation.get("error", "")
	))

	var ground: float = core.world_height_at(SEED, target_x, target_z)
	if ground < 0.0:
		ground = camera.global_position.y - 8.0
	var y := ground
	var foundation := 0.0
	var footprint := Vector2(1.0, 1.0)
	var local_bounds: PackedFloat32Array = blueprint_info.get("bounds", PackedFloat32Array())
	if local_bounds.size() == 3:
		# The ghost pivot is rotated, so the foundation box must use the
		# unrotated blueprint footprint; `footprint_m` is already world-axis.
		footprint = Vector2(local_bounds[0], local_bounds[2])
	if preview_valid:
		var center: PackedFloat32Array = preview_validation.get("center", PackedFloat32Array())
		if center.size() == 3:
			y = center[1]
		foundation = float(preview_validation.get("foundation_m", 0.0))

	ghost.position = Vector3(target_x, y, target_z)
	ghost.rotation_degrees = Vector3(0.0, float(rotation_deg), 0.0)
	ghost_foundation.visible = preview_valid and foundation > 0.001
	if ghost_foundation.visible:
		var box := BoxMesh.new()
		box.size = Vector3(footprint.x, foundation, footprint.y)
		ghost_foundation.mesh = box
		ghost_foundation.position = Vector3(0.0, -foundation * 0.5, 0.0)
	_update_ghost_color()
	if bulldoze_mode:
		ghost.visible = false
		ghost_foundation.visible = false
	_update_hud()

func _update_ghost_color() -> void:
	if ghost_material == null:
		return
	ghost_material.albedo_color = (
		Color(0.2, 0.9, 0.4, 0.35) if preview_valid else Color(0.9, 0.2, 0.15, 0.35)
	)

func _content_display(key: String, fallback: String) -> String:
	var localized := ContentI18n.display(key, i18n.locale())
	return fallback if localized == key else localized


func _starter_display(id: String, fallback: String) -> String:
	if not id.begins_with("base:"):
		return fallback
	var key := "base.content.starter.%s" % id.get_slice(":", 1)
	var localized := ContentI18n.display(key, i18n.locale())
	return fallback if localized == key else localized


func _utility_display(kind: String) -> String:
	return _content_display("base.content.utility.%s" % kind, kind)


func _tutorial_display(step: String, fallback: String) -> String:
	if step == "":
		return fallback
	return _content_display("base.content.tutorial.%s" % step, fallback)


func _update_hud() -> void:
	if hud == null:
		return
	# Any rebuild satisfies a pending tick-driven refresh, so the dirty flag and
	# its cadence window restart here regardless of the caller.
	hud_dirty = false
	hud_refresh_accum = 0.0
	_refresh_stamp_ui()
	_refresh_stalled_chip()
	_refresh_bus_chip()
	var blueprint_name := _starter_display(str(blueprint_info.get("id", "")), str(blueprint_info.get("name", "none")))
	var rooms := int(blueprint_info.get("rooms", 0))
	var capacity := int(blueprint_info.get("resident_capacity", 0))
	var structure: Dictionary = blueprint_info.get("structure", {})
	var structure_text: String = i18n.t("base.ui.hud.structure")
	if not structure.is_empty() and bool(structure.get("present", false)):
		if bool(structure.get("valid", false)):
			structure_text = i18n.t("base.ui.hud.structure_valid", {
				"system": str(structure.get("system_name", "?")),
				"stories": i18n.format_int(int(structure.get("stories", 0))),
				"max_stories": i18n.format_int(int(structure.get("effective_max_stories", 0))),
				"span": i18n.format_float(float(structure.get("max_span_m", 0.0)), 1),
				"max_span": i18n.format_float(float(structure.get("effective_max_span_m", 0.0)), 1),
				"foundation": i18n.format_float(float(structure.get("foundation_depth_m", 0.0)), 1),
				"required": i18n.format_float(float(structure.get("required_foundation_m", 0.0)), 1),
			})
		else:
			structure_text = i18n.t("base.ui.hud.structure_invalid", {
				"system": str(structure.get("system_name", "?")),
				"error": str(structure.get("error", "")),
				"code": str(structure.get("error_code", "")),
			})
	var selected := _selected_placement()
	var selected_line: String = i18n.t("base.ui.hud.selected_none")
	if not selected.is_empty():
		var selected_info := _info_for_path(_placement_blueprint_path(selected))
		var footprint: PackedFloat32Array = selected.get("footprint", PackedFloat32Array())
		var footprint_text := "? × ? m"
		if footprint.size() == 2:
			footprint_text = "%s × %s m" % [
				i18n.format_float(footprint[0]),
				i18n.format_float(footprint[1]),
			]
		selected_line = i18n.t("base.ui.hud.selected", {
			"id": selected_id,
			"name": _starter_display(str(selected.get("blueprint_id", "")), str(selected.get("name", "?"))),
			"rooms": i18n.format_int(int(selected_info.get("rooms", 0))),
			"capacity": i18n.format_int(int(selected.get("resident_capacity", 0))),
			"jobs": i18n.format_int(int(selected.get("job_slots", 0))),
			"footprint": footprint_text,
		})
		var center: PackedFloat32Array = selected.get("center", PackedFloat32Array())
		if center.size() == 3:
			var owner_info: Dictionary = core.settlement_at(roundi(center[0]), roundi(center[2]))
			var owner_name: String = i18n.t("base.ui.hud.wilderness")
			if bool(owner_info.get("found", false)):
				var settlement: Dictionary = owner_info.get("settlement", {})
				owner_name = str(settlement.get("name", owner_name))
			selected_line += i18n.t("base.ui.hud.selected_owner", {"owner": owner_name})
		var industry_kind := str(industry_kinds.get(selected_id, ""))
		if industry_kind != "":
			selected_line += i18n.t("base.ui.hud.selected_industry", {
				"kind": _content_display("base.content.industry.%s" % industry_kind, industry_kind),
			})
		var utility_kinds_here: Array = utility_kinds.get(selected_id, [])
		if utility_kinds_here.size() > 0:
			var utility_names: Array[String] = []
			for utility_kind in utility_kinds_here:
				utility_names.append(_utility_display(str(utility_kind)))
			selected_line += i18n.t("base.ui.hud.selected_utility", {
				"kinds": ", ".join(utility_names),
			})
		var service_kind := str(service_kinds.get(selected_id, ""))
		if service_kind != "":
			selected_line += i18n.t("base.ui.hud.selected_service", {
				"kind": _content_display("base.content.service.%s" % service_kind, service_kind),
			})
		var selected_structure: Dictionary = selected.get("structure", {})
		if bool(selected_structure.get("present", false)):
			selected_line += i18n.t("base.ui.hud.selected_stories", {
				"system": str(selected_structure.get("system_name", "?")),
				"stories": i18n.format_int(int(selected_structure.get("stories", 0))),
			})
		var named: Dictionary = core.named_citizens_for(SEED, selected_id)
		if int(named.get("count", 0)) > 0:
			var names: Array = []
			for citizen in named.get("citizens", []):
				names.append(str(citizen.get("name", "?")))
			selected_line += i18n.t("base.ui.hud.selected_residents", {
				"names": ", ".join(names),
			})
	if mode == "architect":
		hud.text = "%s\n%s\n%s\n%s" % [
			i18n.t("base.ui.hud.architect.title", {"seed": SEED}),
			i18n.t("base.ui.hud.blueprint", {"name": blueprint_name}),
			structure_text,
			i18n.t("base.ui.help.architect"),
		]
	else:
		hud.text = "%s\n%s\n%s\n%s\n%s\n%s\n%s" % [
			i18n.t("base.ui.hud.mayor.title", {"seed": SEED}),
			i18n.t("base.ui.hud.blueprint_mayor", {
				"name": blueprint_name,
				"rooms": i18n.format_int(rooms),
				"capacity": i18n.format_int(capacity),
			}),
			structure_text,
			i18n.t("base.ui.help.move"),
			i18n.t("base.ui.help.edit"),
			i18n.t("base.ui.help.tools", {
				"follow": i18n.t("base.ui.help.follow"),
				"clock": i18n.t("base.ui.help.clock"),
			}),
			i18n.t("base.ui.help.views"),
		]
	var state: String = (
		i18n.t("base.ui.hud.valid")
		if preview_valid
		else i18n.t("base.ui.hud.invalid", {"error": preview_error})
	)
	var construction: Dictionary = core.construction_summary()
	weather_effect_text = _weather_effect_text(construction)
	var city: Dictionary = core.city_summary()
	var progression: Dictionary = core.progression_state(SEED)
	var age_text := "—"
	if bool(progression.get("ok", false)):
		var next_age := str(progression.get("next_age", ""))
		if next_age == "":
			age_text = i18n.t("base.ui.hud.age_final", {
				"age": str(progression.get("age", "?")),
			})
		else:
			age_text = i18n.t("base.ui.hud.age_next", {
				"age": str(progression.get("age", "?")),
				"next": next_age,
				"threshold": i18n.format_int(int(progression.get("next_threshold", 0))),
				"progress": i18n.format_int(roundi(float(progression.get("progress", 0.0)) * 100.0)),
			})
	var research: Dictionary = core.research_state(SEED)
	var research_text := "—"
	if bool(research.get("open", false)):
		research_text = i18n.t("base.ui.hud.research", {
			"points": i18n.format_int(roundi(float(research.get("points", 0.0)))),
			"completed": i18n.format_int(int(research.get("completed_count", 0))),
			"total": i18n.format_int(int(research.get("node_count", 0))),
			"rate": i18n.format_float(float(research.get("rate_per_day", 0.0)), 1),
		})
	var tutorial: Dictionary = core.tutorial_state(SEED)
	var tutorial_text := "—"
	if bool(tutorial.get("ok", false)):
		if bool(tutorial.get("complete", false)):
			tutorial_text = i18n.t("base.ui.hud.tutorial_complete", {
				"completed": i18n.format_int(int(tutorial.get("completed", 0))),
				"total": i18n.format_int(int(tutorial.get("total", 0))),
			})
		else:
			tutorial_text = i18n.t("base.ui.hud.tutorial_next", {
				"completed": i18n.format_int(int(tutorial.get("completed", 0))),
				"total": i18n.format_int(int(tutorial.get("total", 0))),
				"title": _tutorial_display(str(tutorial.get("current", "")), str(tutorial.get("current_title", "?"))),
			})
	if campaign_panel != null:
		var campaign_state: Dictionary = campaign_panel.refresh(tutorial, int(city.get("population", 0)))
		_campaign_tutorial_complete = bool(campaign_state.get("complete", false))
		_update_campaign_feedback(campaign_state, tutorial)
		_refresh_free_play_hint()
		if bool(campaign_state.get("founded", false)) \
				and int(campaign_state.get("population", 0)) >= CampaignBalance.founded_population() \
				and not _campaign_founded_shown:
			_campaign_founded_shown = true
			_set_modal(i18n.t("base.ui.campaign.free_play"), false)
	var economy: Dictionary = core.economy_state()
	var treasury_text := "—"
	if bool(economy.get("open", false)):
		var net := float(economy.get("daily_net", 0.0))
		var net_text: String = ("+" if net >= 0.0 else "") + i18n.format_float(net, 0)
		treasury_text = i18n.t("base.ui.hud.treasury_value", {
			"balance": i18n.format_float(float(economy.get("balance", 0.0)), 0),
			"net": net_text,
			"tax": i18n.format_float(float(economy.get("tax_per_resident_per_day", 0.0)), 0),
			"business": i18n.format_float(float(economy.get("business_tax_per_job_per_day", 0.0)), 0),
		})
		if float(economy.get("debt", 0.0)) > 0.001:
			treasury_text = i18n.t("base.ui.hud.treasury_debt", {
				"value": treasury_text,
				"debt": i18n.format_float(float(economy.get("debt", 0.0)), 0),
			})
		if bool(economy.get("bankrupt", false)):
			treasury_text = i18n.t("base.ui.hud.treasury_bankrupt", {"value": treasury_text})
	var industry: Dictionary = core.industry_state()
	var industry_text := "—"
	if bool(industry.get("open", false)):
		industry_text = i18n.t("base.ui.hud.industry_value", {
			"wood": i18n.format_float(float(industry.get("wood", 0.0)), 0),
			"food": i18n.format_float(float(industry.get("food", 0.0)), 0),
			"hides": i18n.format_float(float(industry.get("hides", 0.0)), 0),
			"supply": i18n.format_float(float(industry.get("food_supply", 0.0)) * 100.0, 0),
		})
	var utilities: Dictionary = core.utilities_state()
	var utilities_text := "—"
	if bool(utilities.get("open", false)):
		utilities_text = i18n.t("base.ui.hud.utilities_value", {
			"water": i18n.format_float(float(utilities.get("water_supply", 0.0)) * 100.0, 0),
			"water_sites": i18n.format_int(int(utilities.get("water_sites", 0))),
			"power": i18n.format_float(float(utilities.get("power_supply", 0.0)) * 100.0, 0),
			"power_sites": i18n.format_int(int(utilities.get("power_sites", 0))),
		})
	var services: Dictionary = core.services_state()
	var service_text := "—"
	if bool(services.get("open", false)):
		service_text = i18n.t("base.ui.hud.civic_value", {
			"school": i18n.format_float(float(services.get("school_supply", 0.0)) * 100.0, 0),
			"clinic": i18n.format_float(float(services.get("clinic_supply", 0.0)) * 100.0, 0),
			"fire": i18n.format_float(float(services.get("fire_supply", 0.0)) * 100.0, 0),
			"police": i18n.format_float(float(services.get("police_supply", 0.0)) * 100.0, 0),
			"research": i18n.format_float(float(services.get("research_per_day", 0.0)), 1),
		})
	if fire_state_cache.is_empty() and core != null:
		fire_state_cache = core.fire_state()
	var fire_text := "—"
	if bool(fire_state_cache.get("open", false)):
		fire_text = i18n.t("base.ui.hud.fire_value", {
			"active": i18n.format_int(int(fire_state_cache.get("active", 0))),
			"stalled": i18n.format_int(int(fire_state_cache.get("stalled_homes", 0))),
			"covered": i18n.format_int(int(fire_state_cache.get("covered_homes", 0))),
			"stations": i18n.format_int(int(fire_state_cache.get("stations", 0))),
			"risk": i18n.format_float(float(fire_state_cache.get("risk", 0.0)) * 100.0, 1),
		})
	var traffic: Dictionary = traffic_stats
	if traffic.is_empty():
		traffic = core.traffic_state(SEED)
	var traffic_text := "—"
	if bool(traffic.get("open", false)):
		traffic_text = i18n.t("base.ui.hud.traffic_value", {
			"nodes": i18n.format_int(int(traffic.get("nodes", 0))),
			"edges": i18n.format_int(int(traffic.get("edges", 0))),
			"length": i18n.format_float(float(traffic.get("total_length_m", 0.0)), 0),
			"cars": i18n.format_int(traffic_cars.size()),
		})
	var happiness_text := "—"
	var needs_text := "—"
	if int(city.get("population", 0)) > 0:
		happiness_text = i18n.format_float(float(city.get("happiness", 0.0)) * 100.0, 0) + "%"
		needs_text = i18n.t("base.ui.hud.needs_value", {
			"food": i18n.format_float(float(city.get("food", 0.0)) * 100.0, 0),
			"water": i18n.format_float(float(city.get("water", 0.0)) * 100.0, 0),
			"rest": i18n.format_float(float(city.get("rest", 0.0)) * 100.0, 0),
		})
	var status_lines: Array[String] = [
		selected_line,
		i18n.t("base.ui.hud.target", {
			"x": int(target_x),
			"z": int(target_z),
			"rotation": rotation_deg,
			"state": state,
		}),
		i18n.t("base.ui.hud.placements", {
			"placements": i18n.format_int(core.world_placement_count()),
			"roads": i18n.format_int(core.road_count()),
			"lots": i18n.format_int(core.lot_count()),
			"settlements": i18n.format_int(core.settlement_count()),
			"edits": i18n.format_int(core.terrain_delta_count()),
		}),
		i18n.t("base.ui.hud.city", {
			"population": i18n.format_int(int(city.get("population", 0))),
			"housing": i18n.format_int(int(city.get("housing_capacity", 0))),
			"vacant": i18n.format_int(int(city.get("vacancies", 0))),
			"jobs": i18n.format_int(int(city.get("jobs", 0))),
			"employed": i18n.format_int(int(city.get("employed", 0))),
			"happiness": happiness_text,
		}),
		i18n.t("base.ui.hud.age", {"value": age_text}),
		i18n.t("base.ui.hud.research_line", {"value": research_text}),
		i18n.t("base.ui.hud.tutorial_line", {"value": tutorial_text}),
		i18n.t("base.ui.hud.commute", {
			"commute": i18n.format_float(float(city.get("average_commute_m", 0.0)), 0),
			"wages": i18n.format_float(float(city.get("daily_wages", 0.0)), 0),
		}),
		i18n.t("base.ui.hud.needs", {"needs": needs_text}),
		i18n.t("base.ui.hud.treasury", {"treasury": treasury_text}),
		i18n.t("base.ui.hud.industry", {"value": industry_text}),
		i18n.t("base.ui.hud.utilities", {"value": utilities_text}),
		i18n.t("base.ui.hud.civic", {"value": service_text}),
		i18n.t("base.ui.hud.fire", {"value": fire_text}),
		i18n.t("base.ui.hud.traffic", {"value": traffic_text}),
		events_hud_line(),
		events_countdown_line(),
		i18n.t("base.ui.hud.construction", {
			"active": i18n.format_int(int(construction.get("active", 0))),
			"stalled": i18n.format_int(int(construction.get("stalled", 0))),
			"crew": i18n.format_int(int(construction.get("effective_crew", 0))),
			"capacity": i18n.format_int(int(construction.get("crew_capacity", 0))),
			"trades": i18n.format_int(int(construction.get("trades", []).size())),
			"materials": i18n.format_int(int(construction.get("materials_stock", 0))),
			"save": save_path,
			"clock": _construction_clock_text(),
		}),
	]
	if not lifecycle_last_result.is_empty():
		status_lines.append(i18n.t("base.ui.hud.lifecycle", {
			"day": i18n.format_int(lifecycle_days_total),
			"aged": i18n.format_int(int(lifecycle_last_result.get("aged", 0))),
			"died": i18n.format_int(lifecycle_deaths_total),
		}))
	status_label.text = "\n".join(status_lines)
	if events_countdown_a11y != null:
		events_countdown_a11y.accessibility_name = i18n.t(
			"base.ui.events.countdown_a11y_name"
		)
		events_countdown_a11y.accessibility_description = _a11y_clip(
			events_countdown_line()
		)
	if materialization_visible:
		status_label.text += "\n" + i18n.t("base.ui.hud.citizens_near", {
			"active": i18n.format_int(materialization_counts.x),
			"detailed": i18n.format_int(materialization_counts.y),
			"near": i18n.format_int(movement_lod_counts.x),
			"far": i18n.format_int(movement_lod_counts.y),
		})
	var heatmap_state: String = i18n.t("base.ui.heatmap.on") if heatmap_visible else i18n.t("base.ui.heatmap.off")
	status_label.text += "\n" + i18n.t("base.ui.heatmap.status", {
		"state": heatmap_state,
		"cells": i18n.format_int(heatmap_cells),
		"peak": _heatmap_peak_text(),
	})
	if heatmap_visible:
		status_label.text += "\n" + i18n.t("base.ui.heatmap.metric_line", {
			"metric": i18n.t(HEATMAP_METRIC_KEYS.get(heatmap_metric, "base.ui.heatmap.metric.population")),
			"peak": _heatmap_peak_text(),
		})
		status_label.text += "\n" + i18n.t("base.ui.heatmap.legend", {
			"metric": i18n.t(HEATMAP_METRIC_KEYS.get(heatmap_metric, "base.ui.heatmap.metric.population")),
		})
		if heatmap_error != "":
			status_label.text += "\n" + i18n.t("base.ui.heatmap.unavailable", {"code": heatmap_error})
		elif heatmap_peak <= 0.0:
			status_label.text += "\n" + i18n.t("base.ui.heatmap.empty")
	# Demand hints reuse the panel's own formatting so the HUD and the F1
	# dashboard can never disagree about the same gap.
	if demand_hints != null and demand_hints.is_enabled() and demand_panel != null:
		status_label.text += "\n" + demand_panel.hints_text()
		status_label.text += "\n" + demand_panel.hints_legend_text()
		status_label.text += "\n" + demand_panel.hints_reason_text()
	if demand_panel != null:
		var waste_warning: String = demand_panel.waste_warning_text()
		if waste_warning != "":
			status_label.text += "\n" + waste_warning
	_refresh_time_controls()
	_refresh_first_hour_guide()


## One bounded waste read per second. The panel formats the same dictionary,
## and a changed warning travels through the campaign toast path so the
## existing severity, history, preference, and polite live-region rules apply.
func _refresh_waste_state() -> Dictionary:
	if core == null:
		return {}
	waste_last_state = core.waste_state()
	if demand_panel != null:
		demand_panel.set_waste_state(waste_last_state)
	var warning: String = demand_panel.waste_warning_text() if demand_panel != null else ""
	if warning != _waste_warning_last:
		_waste_warning_last = warning
		if warning != "":
			_show_campaign_toast(warning, CAMPAIGN_TOAST_SECONDS, "warning", "citizens")
	return waste_last_state


## One bounded tourism read per second. The panel and F1 summary format the
## same dictionary; no store is created and no day advances here.
func _refresh_tourism_state() -> Dictionary:
	if core == null:
		return {}
	tourism_last_state = core.tourism_state()
	if demand_panel != null:
		demand_panel.set_tourism_state(tourism_last_state)
	_update_tourism_markers()
	return tourism_last_state

## Refresh the pooled attraction markers from the current tourism payload.
## Read-only; photo mode keeps them hidden even while the overlay stays open.
func _update_tourism_markers() -> void:
	if tourism_markers == null or core == null:
		return
	tourism_markers.configure(i18n)
	if tourism_last_state.is_empty():
		tourism_last_state = core.tourism_state()
	tourism_markers.refresh(core, SEED, tourism_last_state)
	tourism_markers.set_overlay_visible(service_coverage_visible and not _editing_blocked())


## Push the authoritative local time state and clock into the visible cluster.
## The world owns `time_paused` / `time_rate`; the cluster only presents them.
func _refresh_time_controls() -> void:
	if time_controls == null:
		return
	var values := perf_hud_values()
	var day := int(values.get("day", 0))
	var seconds := fmod(maxf(_game_seconds, 0.0), LIFECYCLE_SECONDS_PER_DAY)
	var total_minutes := floori((seconds / LIFECYCLE_SECONDS_PER_DAY) * 1440.0)
	var time_text := "%02d:%02d" % [total_minutes / 60, total_minutes % 60]
	var reason := time_pause_reason if time_paused else ""
	if time_controls.is_paused() != time_paused \
			or time_controls.rate() != time_rate \
			or time_controls.pause_reason() != reason:
		time_controls.set_local_state(time_paused, time_rate, reason)
	time_controls.set_clock(day, time_text)


func _on_time_pause_requested(paused: bool) -> void:
	_apply_time_pause(paused, "manual")


func _on_time_rate_requested(rate: int) -> void:
	_apply_time_rate(rate)


## Single-player has no vote path. The affordance is hidden in local mode, so
## this is only a defensive no-op; multiplayer hosts wire the signal to their
## own `time_vote` command.
func _on_time_vote_requested() -> void:
	pass


## D-021 design freeze. This stops simulation ticks; it does not set
## `get_tree().paused`, so input, camera, place, remove, and build all continue.
func _apply_time_pause(paused: bool, reason: String = "manual") -> bool:
	time_paused = paused
	time_pause_reason = reason if paused else ""
	if paused:
		construction_tick_accum = 0.0
	_refresh_time_controls()
	return true


## Choosing a speed is an explicit resume. There is no auto-resume path.
func _apply_time_rate(rate: int) -> bool:
	if rate not in [1, 2, 4]:
		return false
	time_rate = rate
	time_paused = false
	time_pause_reason = ""
	construction_tick_accum = 0.0
	_refresh_time_controls()
	return true


## Single-player D-021 auto-pause. Only focus loss pauses; focus return never
## resumes, and the paused overlay (tree pause) keeps its own state.
func _on_application_focus_lost() -> void:
	if not focus_auto_pause_enabled:
		return
	if pause_menu != null and pause_menu.is_open():
		return
	if time_paused:
		return
	_apply_time_pause(true, "focus")


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_on_application_focus_lost()


## Read-only contract used by `--time-controls-smoke`.
func time_control_snapshot() -> Dictionary:
	return {
		"paused": time_paused,
		"rate": time_rate,
		"reason": time_pause_reason,
		"cluster": time_controls.snapshot() if time_controls != null else {},
		"camera_controls": true,
	}


## Space toggles the design freeze and 1/2/4 set the rate. Guarded against text
## fields, lot-zone hotkeys, and modifier chords (camera presets own those).
func _handle_time_control_key(event: InputEventKey) -> bool:
	if not event.pressed or event.echo:
		return false
	if event.ctrl_pressed or event.alt_pressed or event.meta_pressed:
		return false
	var owner := get_viewport().gui_get_focus_owner()
	if owner is LineEdit or owner is TextEdit:
		return false
	var action := InputBindings.time_action_for(event.physical_keycode)
	if action.is_empty():
		return false
	if action == "time_pause":
		_apply_time_pause(not time_paused, "manual")
		return true
	if lot_mode:
		return false
	match action:
		"time_1x":
			_apply_time_rate(1)
		"time_2x":
			_apply_time_rate(2)
		"time_4x":
			_apply_time_rate(4)
	return true


func _toggle_citizen_panel() -> bool:
	citizen_visible = not citizen_visible
	if citizen_panel != null:
		citizen_panel.visible = citizen_visible
	citizen_refresh_accum = 0.0
	if citizen_visible:
		if building_detail != null:
			building_detail.close()
		if citizen_detail != null:
			citizen_detail.close()
		citizen_selected_index = 0
		_update_citizen_panel()
	else:
		if citizen_detail != null:
			citizen_detail.close()
	return citizen_visible

func _close_citizen_panel() -> void:
	citizen_visible = false
	if citizen_panel != null:
		citizen_panel.visible = false
	if citizen_detail != null:
		citizen_detail.close()
	citizen_refresh_accum = 0.0


# --- Selected-building details (read-only) ---------------------------------
#
# The card is built from bridge reads only: `world_placements` for name,
# footprint and blueprint; `world_bulldoze_preview` for completion, phase,
# progress, residents and workers; `construction_sites` for crew, material and
# trade; and the population runtime for resident/job capacity. Nothing here
# writes a placement, site, household, treasury, or save.

## Category code from the starter catalog for a blueprint id, or "" when the
## id is not a starter. Cached: the catalog is static for the session.
func _starter_category(id: String) -> String:
	if id == "":
		return ""
	if not _starter_categories_loaded:
		var catalog: Dictionary = core.starter_library(SEED)
		if bool(catalog.get("ok", false)):
			_starter_categories_loaded = true
			for item in catalog.get("items", []):
				_starter_categories[str(item.get("id", ""))] = str(item.get("category", ""))
	return str(_starter_categories.get(id, ""))


func _show_building_detail() -> bool:
	if building_detail == null or selected_id < 0:
		return false
	var state := _building_detail_state()
	if state.is_empty():
		building_detail.close()
		return false
	if citizen_visible:
		_close_citizen_panel()
	return building_detail.show_state(state)


func _update_building_detail() -> void:
	if building_detail == null or not building_detail.is_open():
		return
	if selected_id < 0:
		building_detail.close()
		return
	var state := _building_detail_state()
	if state.is_empty():
		building_detail.close()
	else:
		building_detail.refresh(state)


## Esc/B path. The building stays selected; focus returns to the world's build
## strip, which is the stable keyboard/pad owner for the 3D selection.
func _on_building_repair_requested(placement_id: int) -> void:
	if placement_id < 0:
		return
	var result: Dictionary = core.world_repair(SEED, placement_id)
	if bool(result.get("ok", false)) and bool(result.get("applied", false)):
		_show_campaign_toast(i18n.t("base.ui.repair.done", {
			"name": str(result.get("name", "")),
			"cost": i18n.format_float(float(result.get("charged", 0.0)), 2),
		}), CAMPAIGN_TOAST_SECONDS, "info", "construction")
	else:
		var code := str(result.get("code", result.get("error_code", "unknown")))
		_show_campaign_toast(i18n.t("base.ui.repair.failed", {"code": code}),
			CAMPAIGN_TOAST_SECONDS, "warning", "construction")
	_refresh_condition_overlay()
	_update_building_detail()
	_update_hud()


## Batch maintenance from the F1 Maintenance section's inline confirm. The
## bridge charges the previewed total once and repairs every eligible building
## atomically; the shell only announces the result and refreshes its panels.
func _on_repair_all_requested() -> void:
	if _editing_blocked():
		return
	_repair_all_calls += 1
	var result: Dictionary = core.world_repair_all(SEED)
	last_repair_all_result = result
	if bool(result.get("ok", false)) and bool(result.get("applied", false)):
		var repaired := int(result.get("repaired", result.get("count", 0)))
		var charged := float(result.get("charged", result.get("cost", 0.0)))
		_show_campaign_toast(i18n.t("base.ui.maintenance.done", {
			"count": i18n.format_int(repaired),
			"cost": i18n.format_float(charged, 2),
		}), CAMPAIGN_TOAST_SECONDS, "info", "construction")
	else:
		var code := str(result.get("code", result.get("error_code", "unknown")))
		_show_campaign_toast(i18n.t("base.ui.maintenance.failed", {"code": code}),
			CAMPAIGN_TOAST_SECONDS, "warning", "construction")
	_refresh_condition_overlay()
	_update_dashboard()
	_update_hud()
	_update_building_detail()
	_refresh_first_hour_guide()


## Grow the next ready painted zone cell from the F1 Zone growth inline
## confirm. Re-queries the deterministic plan so a stale confirmation refuses
## without mutation, then commits through the exact same starter package and
## world_place_blueprint path (normal first installment, construction site,
## ledger, and save behavior) as direct Mayor placement.
func _on_zone_growth_requested(candidate: Dictionary) -> void:
	if _editing_blocked():
		return
	_zone_grow_calls += 1
	var plan: Dictionary = core.zone_growth_plan(SEED)
	var raw_fresh = plan.get("candidate", null)
	var code := ""
	if not bool(plan.get("ok", false)):
		code = str(plan.get("error_code", "unknown"))
	elif not bool(plan.get("can_grow", false)):
		code = str(plan.get("status", plan.get("reason", "unavailable")))
	elif not (raw_fresh is Dictionary) 			or not _same_zone_growth_candidate(candidate, raw_fresh as Dictionary):
		code = "plan_changed"
	else:
		var fresh: Dictionary = raw_fresh
		var starter: Dictionary = core.starter_blueprint(
			SEED, str(fresh.get("starter_id", "")))
		if not bool(starter.get("ok", false)):
			code = str(starter.get("error_code", "starter_failed"))
		else:
			var path := str(starter.get("path", ""))
			if path.is_empty():
				code = "starter_failed"
			else:
				var result: Dictionary = core.world_place_blueprint(
					SEED,
					path,
					float(fresh.get("center_x", 0.0)),
					float(fresh.get("center_z", 0.0)),
					int(fresh.get("rotation_deg", 0)))
				last_zone_growth_result = result
				if bool(result.get("ok", false)):
					var raw_placement = result.get("placement", {})
					if raw_placement is Dictionary:
						var placed: Dictionary = raw_placement
						_add_placement_visual(placed)
						_note_first_hour_placement(placed)
						_refresh_construction_overlay()
						_refresh_night_lights()
					var display_name := _starter_display(
						str(fresh.get("starter_id", "")),
						str(fresh.get("blueprint_name", "")))
					var x_text: String = str(i18n.format_int(int(fresh.get("x", 0))))
					var z_text: String = str(i18n.format_int(int(fresh.get("z", 0))))
					var charged := float(fresh.get("installment_cost", 0.0))
					_show_campaign_toast(i18n.t("base.ui.zone_growth.done", {
						"name": display_name,
						"x": x_text,
						"z": z_text,
						"cost": i18n.format_float(charged, 2),
					}), CAMPAIGN_TOAST_SECONDS, "info", "construction")
					_update_dashboard()
					_update_hud()
					_update_building_detail()
					_refresh_first_hour_guide()
					return
				code = str(result.get("error_code", result.get("code", "unknown")))
	last_zone_growth_result = {"ok": false, "code": code, "can_grow": false}
	_show_campaign_toast(i18n.t("base.ui.zone_growth.failed", {"code": code}),
		CAMPAIGN_TOAST_SECONDS, "warning", "construction")
	_update_dashboard()
	_update_hud()
	_refresh_first_hour_guide()


func _same_zone_growth_candidate(left: Dictionary, right: Dictionary) -> bool:
	if left.is_empty() or right.is_empty():
		return false
	return str(left.get("starter_id", "")) == str(right.get("starter_id", "")) \
		and int(left.get("x", -999999)) == int(right.get("x", 999999)) \
		and int(left.get("z", -999999)) == int(right.get("z", 999999)) \
		and int(left.get("rotation_deg", -1)) == int(right.get("rotation_deg", -2)) \
		and absf(float(left.get("center_x", 0.0)) - float(right.get("center_x", 999999.0))) < 0.001 \
		and absf(float(left.get("center_z", 0.0)) - float(right.get("center_z", 999999.0))) < 0.001


## Material upgrade (D-024) from the detail card's confirm. The bridge is the
## only authority: it charges the previewed cost, preserves id/condition, and
## refuses with `insufficient_funds` without touching the tier.
func _on_building_upgrade_requested(placement_id: int, target_tier: int) -> void:
	if placement_id < 0 or target_tier < 0:
		return
	var result: Dictionary = core.upgrade_apply(SEED, placement_id, target_tier)
	if bool(result.get("ok", false)):
		var updated: Dictionary = result.get("placement", {})
		var tier_label := _localized_tier_name(str(result.get("to_tier_name", "")))
		var building_name := str(updated.get("name", ""))
		if building_name.strip_edges() == "":
			building_name = str(_selected_placement().get("name", ""))
		_show_campaign_toast(i18n.t("base.ui.upgrade.done", {
			"name": building_name,
			"tier": tier_label,
			"cost": i18n.format_float(float(result.get("charged", 0.0)), 2),
		}), CAMPAIGN_TOAST_SECONDS, "info", "construction")
		_refresh_placement_node(placement_id)
		_refresh_condition_overlay()
	else:
		var code := str(result.get("error_code", result.get("code", "unknown")))
		_show_campaign_toast(i18n.t("base.ui.upgrade.failed", {"code": code}),
			CAMPAIGN_TOAST_SECONDS, "warning", "construction")
	_update_building_detail()
	_update_hud()
	_refresh_first_hour_guide()


## Shift+G: open the detail card for the selected building and focus its
## Upgrade button. Never applies a tier by itself.
func _trigger_selected_upgrade() -> bool:
	if selected_id < 0 or building_detail == null:
		return false
	if not building_detail.is_open():
		if not _show_building_detail():
			return false
	else:
		_update_building_detail()
	if building_detail.upgrade_button_enabled():
		building_detail.focus_upgrade()
	return building_detail.is_open() and building_detail.upgrade_section_visible()


## Rebuild one placement's render node so a tier change refreshes the scene
## (the pivot carries the current tier metadata) without touching the mesh
## cache or any other node.
func _refresh_placement_node(placement_id: int) -> void:
	if placed_root == null or placement_id < 0:
		return
	var placement := _placement_by_id(placement_id)
	if placement.is_empty():
		return
	if placed_nodes.has(placement_id):
		var old = placed_nodes[placement_id]
		if is_instance_valid(old):
			old.free()
		placed_nodes.erase(placement_id)
	if construction_nodes.has(placement_id):
		return
	_add_placement_node(placement)


## Canonical bridge tier name ("half-timber") to the active locale's label,
## falling back to the canonical name when the key is absent.
func _localized_tier_name(tier_name: String) -> String:
	var slug := tier_name.strip_edges().to_lower().replace("/", "_").replace("-", "_").replace(" ", "_")
	if slug == "":
		return tier_name
	var value := str(i18n.t("base.ui.tier.%s" % slug))
	if value.begins_with("!") and value.ends_with("!"):
		return tier_name
	return value


func _close_building_detail() -> bool:
	if building_detail == null or not building_detail.is_open():
		return false
	building_detail.close()
	_ensure_focus_owner(_build_pad)
	return true


func _focus_building_detail() -> bool:
	if building_detail == null or not building_detail.is_open():
		return false
	return building_detail.focus_panel()


func _building_detail_state() -> Dictionary:
	if selected_id < 0:
		return {}
	var placement := _selected_placement()
	if placement.is_empty():
		return {}
	var placement_id := selected_id
	var preview: Dictionary = core.world_bulldoze_preview(SEED, placement_id)
	if not bool(preview.get("ok", false)):
		return {}
	var site := _construction_site_for(placement_id)
	var complete := bool(preview.get("complete", true))
	var missing: Dictionary = {}

	var state: Dictionary = {
		"id": placement_id,
		"name": _starter_display(
			str(placement.get("blueprint_id", "")),
			str(placement.get("name", ""))),
		"blueprint_id": str(placement.get("blueprint_id", "")),
	}
	if str(state["name"]).strip_edges() == "":
		missing["name"] = "base.ui.building_detail.missing.name_unknown"
	if str(state["blueprint_id"]).strip_edges() == "":
		missing["blueprint"] = "base.ui.building_detail.missing.no_blueprint"

	var repair: Dictionary = core.repair_preview(SEED, placement_id)
	if bool(repair.get("ok", false)):
		state["condition"] = float(repair.get("condition", -1.0))
		state["efficiency"] = float(repair.get("efficiency", 1.0))
		state["monthly_income_gain"] = float(repair.get("monthly_income_gain", 0.0))
		state["can_repair"] = bool(repair.get("can_repair", false))
		state["repair_cost"] = float(repair.get("cost", 0.0))
		state["repair_code"] = str(repair.get("code", ""))
	else:
		missing["condition"] = "base.ui.building_detail.missing.condition_unknown"

	var current_tier := clampi(int(placement.get("upgrade_tier", 0)), 0, 6)
	var target_tier := current_tier + 1
	var upgrade: Dictionary = core.upgrade_preview(SEED, placement_id, target_tier)
	if upgrade.is_empty():
		missing["upgrade"] = "base.ui.building_detail.upgrade.missing.no_preview"
	else:
		state["upgrade"] = {
			"tier": int(upgrade.get("from_tier", current_tier)),
			"tier_name": str(upgrade.get("from_tier_name", placement.get("tier_name", ""))),
			"next_tier": int(upgrade.get("to_tier", target_tier)),
			"next_tier_name": str(upgrade.get("to_tier_name", "")),
			"cost": float(upgrade.get("cost", 0.0)),
			"days": float(upgrade.get("days", 0.0)),
			"from_max_stories": int(upgrade.get("from_max_stories", 0)),
			"to_max_stories": int(upgrade.get("to_max_stories", 0)),
			"from_max_height_m": float(upgrade.get("from_max_height_m", 0.0)),
			"to_max_height_m": float(upgrade.get("to_max_height_m", 0.0)),
			"available": bool(upgrade.get("ok", false)),
			"code": str(upgrade.get("error_code", "")),
			"reason": str(upgrade.get("reason", "")),
		}

	var category := _starter_category(str(state["blueprint_id"]))
	if category != "":
		state["kind"] = category
	else:
		missing["kind"] = "base.ui.building_detail.missing.kind_unknown"

	var footprint: PackedFloat32Array = placement.get("footprint", PackedFloat32Array())
	if footprint.size() == 2:
		state["footprint"] = footprint
	else:
		missing["footprint"] = "base.ui.building_detail.missing.footprint_unknown"

	if site.is_empty():
		missing["phase"] = "base.ui.building_detail.missing.no_construction_record"
		missing["progress"] = "base.ui.building_detail.missing.no_construction_record"
		missing["crew"] = "base.ui.building_detail.missing.no_construction_record"
		missing["materials"] = "base.ui.building_detail.missing.no_construction_record"
	else:
		var phase := str(site.get("phase", ""))
		if phase != "":
			state["phase"] = phase
		else:
			missing["phase"] = "base.ui.building_detail.missing.phase_unknown"
		if site.has("progress"):
			state["progress"] = float(site.get("progress", 0.0))
			if site.has("phase_progress"):
				state["phase_progress"] = float(site.get("phase_progress", 0.0))
		else:
			missing["progress"] = "base.ui.building_detail.missing.progress_unknown"
		var trade := str(site.get("trade", ""))
		if trade != "":
			state["crew"] = {
				"trade": trade,
				"assigned": int(site.get("crew_assigned", 0)),
				"required": int(site.get("crew_required", 0)),
			}
		else:
			missing["crew"] = "base.ui.building_detail.missing.no_trade"
		var required := int(site.get("materials_required", 0))
		if required > 0:
			state["materials"] = {
				"required": required,
				"delivered": int(site.get("materials_delivered", 0)),
			}
		else:
			missing["materials"] = "base.ui.building_detail.missing.no_materials"

	if not site.is_empty() and str(site.get("phase", "")) != "complete":
		# Only an in-progress site is slowed; show the active weather
		# modifier and hide the row on a neutral day.
		var weather_summary: Dictionary = core.construction_summary()
		if bool(weather_summary.get("weather_enabled", false)):
			var build_speed := float(weather_summary.get("weather_build_speed", 1.0))
			if build_speed < 0.999:
				state["build_speed"] = build_speed

	# Next inspection is the modeled final inspection phase; there is no
	# scheduled inspection time in the v0 state, so absent means `—` + reason.
	if not site.is_empty():
		var phase := str(site.get("phase", ""))
		if phase == "inspection":
			state["inspection"] = {
				"status": "in_progress",
				"progress": float(site.get("phase_progress", 0.0)),
			}
		elif phase == "complete":
			missing["inspection"] = "base.ui.building_detail.missing.inspection_complete"
		elif phase != "":
			missing["inspection"] = "base.ui.building_detail.missing.inspection_not_scheduled"
		else:
			missing["inspection"] = "base.ui.building_detail.missing.no_construction_record"
	elif complete:
		missing["inspection"] = "base.ui.building_detail.missing.inspection_complete"
	else:
		missing["inspection"] = "base.ui.building_detail.missing.no_construction_record"

	var resident_capacity := int(placement.get("resident_capacity", 0))
	var job_slots := int(placement.get("job_slots", 0))
	if not complete:
		missing["occupancy"] = "base.ui.building_detail.missing.occupancy_after_completion"
	elif resident_capacity <= 0 and job_slots <= 0:
		missing["occupancy"] = "base.ui.building_detail.missing.no_capacity"
	else:
		var population: Dictionary = core.population_state()
		if not bool(population.get("open", false)):
			missing["occupancy"] = "base.ui.building_detail.missing.population_closed"
		else:
			state["occupancy"] = {
				"residents": int(preview.get("residents", 0)),
				"resident_capacity": resident_capacity,
				"workers": int(preview.get("workers", 0)),
				"job_slots": job_slots,
			}

	var connections: Dictionary = core.building_service_connections(SEED, placement_id)
	var connection_ok := bool(connections.get("ok", false))
	for network in ["water", "power", "waste", "school", "clinic", "police", "fire"]:
		var field := "service_%s" % network
		var raw = connections.get(network, {}) if connection_ok else {}
		if not (raw is Dictionary) or not bool((raw as Dictionary).get("tracked", false)):
			missing[field] = "base.ui.building_detail.missing.services_not_tracked"
			continue
		var entry: Dictionary = raw
		state[field] = {
			"tracked": true,
			"covered": bool(entry.get("covered", false)),
			"status": str(entry.get("status", "not_covered")),
			"source_count": int(entry.get("source_count", 0)),
			"source_name": str(entry.get("source_name", "")),
		}
	state["missing"] = missing
	return state


# --- Selected-citizen details (read-only, F2 rows) -------------------------
#
# The card is built from bridge reads only: `named_citizens_for` for identity,
# slot, and age; the last movement payload for the route leg and progress; and
# the population runtime for household needs, happiness, and commute. Nothing
# here writes a citizen, household, placement, economy, or save.

## One placement record by id. Read-only.
func _placement_by_id(id: int) -> Dictionary:
	if id < 0:
		return {}
	var state: Dictionary = core.world_placements()
	for placement in state.get("placements", []):
		if int(placement.get("id", -1)) == id:
			return placement
	return {}


## The household route for a home placement, or {} when the movement layer is
## off or the household has no reachable workplace.
func _movement_route_for(placement_id: int) -> Dictionary:
	for route in last_movement_state.get("route_polylines", []):
		if int(route.get("placement_id", -1)) == placement_id:
			return route
	return {}


## The sampled movement position for one citizen, or {} when it is not drawn.
func _movement_sample_for(citizen_id: int) -> Dictionary:
	for sample in last_movement_state.get("positions", []):
		if int(sample.get("id", -1)) == citizen_id:
			return sample
	return {}


## Named residents of the selected home, in bridge order. The F2 list and the
## detail card share this one read so a row and a card never disagree.
func _citizen_list() -> Array:
	if selected_id < 0:
		return []
	var named: Dictionary = core.named_citizens_for(SEED, selected_id)
	return named.get("citizens", [])


func _move_citizen_selection(delta: int) -> bool:
	var citizens := _citizen_list()
	if citizens.is_empty():
		return false
	var next := clampi(citizen_selected_index + delta, 0, citizens.size() - 1)
	if next == citizen_selected_index:
		return false
	citizen_selected_index = next
	_update_citizen_panel()
	return true


func _open_selected_citizen_detail(citizen: Dictionary = {}) -> bool:
	if citizen_detail == null:
		return false
	if citizen.is_empty():
		var citizens := _citizen_list()
		if citizens.is_empty():
			return false
		citizen_selected_index = clampi(citizen_selected_index, 0, citizens.size() - 1)
		citizen = citizens[citizen_selected_index]
	var state := _citizen_detail_state(citizen)
	if state.is_empty():
		citizen_detail.close()
		return false
	if building_detail != null:
		building_detail.close()
	citizen_detail_citizen = citizen.duplicate(true)
	citizen_detail_refresh_accum = 0.0
	var opened: bool = citizen_detail.show_state(state)
	if opened:
		_last_citizen_focus = {}
	return opened


func _update_citizen_detail() -> void:
	if citizen_detail == null or not citizen_detail.is_open():
		return
	if citizen_detail_citizen.is_empty() or selected_id < 0:
		citizen_detail.close()
		return
	var state := _citizen_detail_state(citizen_detail_citizen)
	if state.is_empty():
		citizen_detail.close()
	else:
		citizen_detail.refresh(state)


## Esc/B path. The F2 panel stays open; focus returns to the world's build
## strip, the stable keyboard/pad owner for the 3D view.
func _close_citizen_detail() -> bool:
	if citizen_detail == null or not citizen_detail.is_open():
		return false
	citizen_detail.close()
	_ensure_focus_owner(_build_pad)
	return true


func _focus_citizen_detail() -> bool:
	if citizen_detail == null or not citizen_detail.is_open():
		return false
	return citizen_detail.focus_panel()


func _on_citizen_focus_requested(target: String, placement_id: int) -> void:
	_focus_citizen_placement(target, placement_id)


## Camera-only focus action from the citizen card (docs/100 B-88). Re-resolves
## the live placement before moving the Mayor camera, so a stale button can
## never focus a missing or wrong building. The card stays open, keeps its live
## state, and no world/construction/population/economy store is written.
func _focus_citizen_placement(target: String, placement_id: int) -> bool:
	if citizen_detail == null or not citizen_detail.is_open():
		return false
	if target != "home" and target != "workplace":
		return false
	var expected_id := int(citizen_detail.get_state().get("%s_id" % target, -1))
	var placement: Dictionary = {}
	var focus: Dictionary = {}
	if placement_id >= 0 and expected_id == placement_id:
		placement = _placement_by_id(placement_id)
		if not placement.is_empty():
			focus = _placement_toast_focus(placement)
	if expected_id != placement_id or placement_id < 0 \
			or placement.is_empty() or focus.is_empty() \
			or mayor_camera == null or mode != "mayor":
		var reason_key := ""
		if expected_id != placement_id:
			reason_key = "base.ui.citizen_detail.action.focus_unavailable"
		elif placement_id < 0 or placement.is_empty():
			reason_key = "base.ui.citizen_detail.missing.no_home" \
				if target == "home" \
				else "base.ui.citizen_detail.missing.no_workplace"
		else:
			var action_missing = citizen_detail.get_state().get("action_missing", {})
			if action_missing is Dictionary:
				reason_key = str((action_missing as Dictionary).get(target, ""))
			if reason_key == "":
				reason_key = "base.ui.citizen_detail.action.no_center"
		var reason_text := str(i18n.t(reason_key))
		if reason_text.begins_with("!") and reason_text.ends_with("!"):
			reason_text = str(i18n.t("base.ui.citizen_detail.action.focus_unavailable"))
		_last_citizen_focus = {
			"ok": false,
			"target": target,
			"placement_id": placement_id,
			"reason": reason_key,
			"reason_text": reason_text,
		}
		citizen_detail.set_status(reason_text)
		_update_citizen_detail()
		return false
	var record := _fly_camera_to_focus(focus)
	if record.is_empty():
		var unavailable := str(i18n.t("base.ui.citizen_detail.action.focus_unavailable"))
		_last_citizen_focus = {
			"ok": false,
			"target": target,
			"placement_id": placement_id,
			"reason": "base.ui.citizen_detail.action.focus_unavailable",
			"reason_text": unavailable,
		}
		citizen_detail.set_status(unavailable)
		_update_citizen_detail()
		return false
	_last_citizen_focus = {
		"ok": true,
		"target": target,
		"placement_id": placement_id,
		"x": float(record.get("x", 0.0)),
		"y": float(record.get("y", 0.0)),
		"z": float(record.get("z", 0.0)),
		"radius": float(record.get("radius", 0.0)),
		"instant": bool(record.get("instant", false)),
	}
	citizen_detail.set_status(str(i18n.t(
		"base.ui.citizen_detail.action.focus_%s_done" % target)))
	return true


func last_citizen_focus() -> Dictionary:
	return _last_citizen_focus.duplicate(true)


## The pad `detail` action (RB) focuses whichever read-only card is open.
func _focus_detail_card() -> bool:
	if citizen_detail != null and citizen_detail.is_open():
		return _focus_citizen_detail()
	return _focus_building_detail()


func _citizen_detail_state(citizen: Dictionary) -> Dictionary:
	if citizen.is_empty():
		return {}
	var citizen_id := int(citizen.get("id", -1))
	if citizen_id < 0:
		return {}
	var home_id := selected_id
	var missing: Dictionary = {}
	var state: Dictionary = {
		"id": citizen_id,
		"slot": int(citizen.get("slot", 0)),
	}
	var name := str(citizen.get("name", "")).strip_edges()
	if name != "":
		state["name"] = name
	else:
		missing["name"] = "base.ui.citizen_detail.missing.no_name"
	if citizen.has("age_years"):
		state["age_years"] = int(citizen.get("age_years", 0))
	else:
		missing["age"] = "base.ui.citizen_detail.missing.no_age"

	var action_missing: Dictionary = {}
	var home := _placement_by_id(home_id)
	if home.is_empty():
		missing["home"] = "base.ui.citizen_detail.missing.no_home"
		action_missing["home"] = "base.ui.citizen_detail.missing.no_home"
	else:
		var home_name := _starter_display(
			str(home.get("blueprint_id", "")), str(home.get("name", "")))
		if home_name.strip_edges() == "":
			missing["home"] = "base.ui.citizen_detail.missing.no_home"
		else:
			state["home"] = i18n.t("base.ui.citizen_detail.home_value", {
				"name": home_name,
				"id": i18n.format_int(home_id),
			})
		var home_focus := ToastCenter.sanitize_focus(_placement_toast_focus(home))
		if home_focus.is_empty():
			action_missing["home"] = "base.ui.citizen_detail.action.no_center"
		else:
			state["home_id"] = home_id

	var route := _movement_route_for(home_id)
	var employed := bool(citizen.get("employed", false))
	var workplace_id := -1
	var workplace_name := ""
	var workplace_placement: Dictionary = {}
	if employed:
		workplace_id = int(citizen.get("workplace_id", -1))
		workplace_name = str(citizen.get("workplace_name", "")).strip_edges()
		if not route.is_empty():
			var route_id := int(route.get("workplace_id", -1))
			if workplace_id < 0:
				workplace_id = route_id
			if workplace_name == "" and route_id >= 0:
				var route_workplace := _placement_by_id(route_id)
				if not route_workplace.is_empty():
					workplace_name = _starter_display(
						str(route_workplace.get("blueprint_id", "")),
						str(route_workplace.get("name", ""))).strip_edges()
		if workplace_id >= 0:
			workplace_placement = _placement_by_id(workplace_id)
			if not workplace_placement.is_empty():
				var display_name := _starter_display(
					str(workplace_placement.get("blueprint_id", "")),
					str(workplace_placement.get("name", ""))).strip_edges()
				if display_name != "":
					workplace_name = display_name
		if workplace_id >= 0 and workplace_name != "" and not workplace_placement.is_empty():
			var industry_kind := str(industry_kinds.get(workplace_id, ""))
			if industry_kind != "":
				state["industry"] = _content_display(
					"base.content.industry.%s" % industry_kind, industry_kind)
			state["workplace"] = workplace_name
			var job_slot := int(citizen.get("job_slot", -1))
			if job_slot >= 0:
				state["job_slot"] = job_slot
			var workplace_focus := ToastCenter.sanitize_focus(
				_placement_toast_focus(workplace_placement))
			if workplace_focus.is_empty():
				action_missing["workplace"] = "base.ui.citizen_detail.action.no_center"
			else:
				state["workplace_id"] = workplace_id
		else:
			missing["workplace"] = "base.ui.citizen_detail.missing.no_workplace"
			action_missing["workplace"] = "base.ui.citizen_detail.missing.no_workplace"
	else:
		missing["workplace"] = "base.ui.citizen_detail.missing.no_job"
		action_missing["workplace"] = "base.ui.citizen_detail.missing.no_job"
	if not employed:
		missing["activity"] = "base.ui.citizen_detail.missing.no_job"
	elif route.is_empty():
		missing["activity"] = "base.ui.citizen_detail.missing.no_movement"
	else:
		var sample := _movement_sample_for(citizen_id)
		var leg := str(sample.get("leg", ""))
		if sample.is_empty() or leg == "":
			missing["activity"] = "base.ui.citizen_detail.missing.no_activity"
		else:
			state["activity"] = {
				"leg": leg,
				"progress": float(sample.get("route_progress", 0.0)),
			}

	var household := _household_for(home_id)
	if household.is_empty():
		missing["needs"] = "base.ui.citizen_detail.missing.no_household"
		missing["happiness"] = "base.ui.citizen_detail.missing.no_household"
		missing["commute"] = "base.ui.citizen_detail.missing.no_household"
	else:
		state["needs"] = {
			"food": float(household.get("food", 0.0)),
			"water": float(household.get("water", 0.0)),
			"rest": float(household.get("rest", 0.0)),
		}
		state["happiness"] = float(household.get("happiness", 0.0))
		state["employed"] = employed
		if employed and workplace_id >= 0 and not workplace_placement.is_empty():
			state["commute_m"] = float(household.get("commute_m", 0.0))
			if household.has("commute_time_s"):
				state["commute_s"] = float(household.get("commute_time_s", 0.0))
		elif not employed:
			missing["commute"] = "base.ui.citizen_detail.missing.no_job"
		else:
			missing["commute"] = "base.ui.citizen_detail.missing.no_workplace"
	state["absent"] = _citizen_absent_for(citizen, home_id)
	state["missing"] = missing
	state["action_missing"] = action_missing
	return state


## Deterministic per-citizen absence approximation (docs/100 B-59).
##
## The health model records absent workers per settlement, but the shell
## summary exposes only the aggregate `absent_workers` and named citizens do
## not carry a settlement id. Mark the first N employed resident slots across
## homes in ascending placement-id order absent, where N is the health summary
## count. With one settlement this matches the settlement-level prefix rule;
## with several it is a documented approximation that never mutates state.
func _citizen_absent_for(citizen: Dictionary, home_id: int) -> bool:
	if not bool(citizen.get("employed", false)):
		return false
	var health: Dictionary = health_state_cache
	if health.is_empty():
		health = core.health_state()
	var absent_workers := int(health.get("absent_workers", 0))
	if absent_workers <= 0:
		return false
	var households: Array = core.population_state().get("households", [])
	var sorted: Array = households.duplicate()
	sorted.sort_custom(func(a, b): return int(a.get("placement_id", 0)) < int(b.get("placement_id", 0)))
	var before := 0
	for household in sorted:
		var pid := int(household.get("placement_id", -1))
		if pid == home_id:
			var slot := int(citizen.get("job_slot", citizen.get("slot", -1)))
			return slot >= 0 and before + slot < absent_workers
		if pid > home_id:
			break
		before += mini(int(household.get("residents", 0)), int(household.get("workers", 0)))
	return false

func _toggle_follow() -> bool:
	if follow_active:
		_stop_follow(i18n.t("base.ui.citizen.follow_stopped"))
		return false
	return _start_follow()


## F3 developer overlay. It owns visibility, the 4 Hz throttle, and the
## per-profile preference; the world only supplies the current values.
func _toggle_perf_hud() -> void:
	if perf_hud != null:
		perf_hud.toggle()


## Ctrl+F3 pages the detail view while the overlay is on. Shift+F3 keeps
## the follow shortcut, so the page chord never competes with it.
func _cycle_perf_hud_page() -> void:
	if perf_hud != null and perf_hud.is_shown():
		perf_hud.cycle_page()


## --- Photo mode -----------------------------------------------------------
## A view-only state (docs/102 §4): the sim clock freezes exactly like a pause
## (no auto-resume, explicit exit), the camera stays live, and every build/edit
## path is refused. The module owns the hide/restore bookkeeping.

func _editing_blocked() -> bool:
	return photo_mode != null and photo_mode.is_active()


func _toggle_photo_mode() -> bool:
	if photo_mode == null:
		return false
	if photo_mode.is_active():
		return _exit_photo_mode()
	return _enter_photo_mode()


func _enter_photo_mode() -> bool:
	if photo_mode == null or photo_mode.is_active():
		return false
	# Keep the camera free: a running opening fly-in would fight the player.
	if campaign_intro_active:
		_cancel_campaign_intro()
	if stamp_mode:
		_exit_stamp_mode()
	if events_panel != null and events_panel.is_open():
		_close_events_panel()
	if achievements_panel != null and achievements_panel.is_open():
		achievements_panel.close()
	if build_catalog != null and build_catalog.is_open():
		build_catalog.close()
	if research_panel != null and research_panel.is_open():
		_close_research_panel()
	if district_policy_panel != null and district_policy_panel.is_open():
		district_policy_panel.cancel()
	if bus_mode:
		_exit_bus_mode()
	if land_value_panel != null and land_value_panel.is_open():
		_close_land_value_panel()
	if zone_growth_panel != null:
		zone_growth_panel.dismiss_confirm()
	# Carry the HUD rate into photo mode unless the caller already chose one,
	# so exiting restores how fast the city was actually running.
	if time_rate != 1 and is_equal_approx(photo_mode.speed(), 1.0):
		photo_mode.set_speed(float(time_rate))
	if not photo_mode.enter():
		return false
	# The modal lives in the hidden HUD; clear its text so exiting photo mode
	# never resurrects a stale message.
	_set_modal("", false)
	_refresh_zone_heat()
	_refresh_pedestrian_overlay()
	return true


func _exit_photo_mode() -> bool:
	if photo_mode == null or not photo_mode.is_active():
		return false
	if not photo_mode.exit():
		return false
	# Photo time scrub is presentation-only: replay the normal simulated clock
	# and [gameplay] day_night setting so a pinned noon or live cycle is back
	# exactly as before entry.
	if day_night != null:
		day_night.apply(_game_seconds, MenuSettings.ensure_day_night_loaded(), true)
	if photo_gallery != null:
		photo_gallery.close()
	if data_table != null and data_table.is_open():
		data_table.close()
	if achievements_panel != null and achievements_panel.is_open():
		achievements_panel.close()
	_update_tourism_markers()
	if build_catalog != null and build_catalog.is_open():
		build_catalog.close()
	if research_panel != null and research_panel.is_open():
		_close_research_panel()
	# Restore the rate the player had in photo mode through the D-021 cluster,
	# which is the single owner of simulation speed.
	var restored := int(round(photo_mode.speed()))
	if restored != time_rate:
		_apply_time_rate(restored)
	_refresh_zone_heat()
	_refresh_pedestrian_overlay()
	return true


## Toggle the local photo gallery. Browsing and deleting touch only PNGs under
## `user://screenshots/`; no world, save, or simulation store is read or
## written by the overlay.
func _open_photo_gallery() -> bool:
	if photo_gallery == null:
		return false
	if photo_gallery.is_open():
		return photo_gallery.close()
	return photo_gallery.open()


func _handle_photo_gallery_event(event: InputEvent) -> bool:
	if photo_gallery == null or not photo_gallery.is_open():
		return false
	if event is InputEventJoypadButton:
		return _handle_photo_gallery_pad(event as InputEventJoypadButton)
	if event is InputEventKey and (event as InputEventKey).pressed \
			and not (event as InputEventKey).echo:
		return _handle_photo_gallery_key(event as InputEventKey)
	return false


## Arrows select, Enter previews, Delete asks (Cancel is the default), Esc/B
## backs out, L closes the overlay. F12 and G are consumed so a capture can
## never photograph the gallery itself.
func _handle_photo_gallery_key(event: InputEventKey) -> bool:
	match event.physical_keycode:
		KEY_LEFT:
			photo_gallery.move_selection(-1)
		KEY_RIGHT:
			photo_gallery.move_selection(1)
		KEY_UP:
			photo_gallery.move_selection(-PhotoGallery.GRID_COLUMNS)
		KEY_DOWN:
			photo_gallery.move_selection(PhotoGallery.GRID_COLUMNS)
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			photo_gallery.activate()
		KEY_DELETE, KEY_BACKSPACE:
			photo_gallery.request_delete()
		KEY_TAB:
			photo_gallery.focus_confirm(-1 if event.shift_pressed else 1)
		KEY_ESCAPE:
			photo_gallery.back()
		KEY_L:
			photo_gallery.close()
		KEY_F12, KEY_G, KEY_Z, KEY_X:
			pass
		_:
			return false
	return true


## Pad: D-pad selects, A previews/confirms, B backs out, X asks to delete, Y
## closes the overlay. L3 still leaves photo mode through `_input`.
func _handle_photo_gallery_pad(event: InputEventJoypadButton) -> bool:
	if not event.pressed:
		return false
	match event.button_index:
		JOY_BUTTON_DPAD_LEFT:
			photo_gallery.move_selection(-1)
		JOY_BUTTON_DPAD_RIGHT:
			photo_gallery.move_selection(1)
		JOY_BUTTON_DPAD_UP:
			photo_gallery.move_selection(-PhotoGallery.GRID_COLUMNS)
		JOY_BUTTON_DPAD_DOWN:
			photo_gallery.move_selection(PhotoGallery.GRID_COLUMNS)
		JOY_BUTTON_A:
			photo_gallery.activate()
		JOY_BUTTON_B:
			photo_gallery.back()
		JOY_BUTTON_X:
			photo_gallery.request_delete()
		JOY_BUTTON_Y:
			photo_gallery.close()
		JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER:
			pass
		_:
			return false
	return true


## F12 in photo mode. The hint and the screenshot toast are hidden for the
## captured frame, so neither can appear in the PNG. A headless build cannot
## read the framebuffer, so it writes a small solid image with nonzero bytes.
func _capture_photo_screenshot() -> void:
	if photo_mode == null or not photo_mode.is_active():
		return
	var values := perf_hud_values()
	var city := save_path.get_file().get_basename() if not save_path.is_empty() else "city"
	var path: String = photo_mode.screenshot_path(
		city, int(values.get("day", 0)), int(values.get("tick", 0))
	)
	photo_mode.begin_capture()
	var image: Image = null
	if DisplayServer.get_name() != "headless":
		# Wait for the frame after the hint/transient controls were hidden.
		await RenderingServer.frame_post_draw
		var viewport := get_viewport()
		if viewport != null:
			var texture := viewport.get_texture()
			if texture != null:
				image = texture.get_image()
	if image == null or image.is_empty():
		image = PhotoMode.fallback_image()
	var written: bool = photo_mode.write_screenshot(path, image)
	photo_mode.end_capture()
	if written:
		_show_campaign_toast(
			i18n.t("base.ui.photo.saved", {"file": path.get_file()}), 3.0
		)
	else:
		_show_campaign_toast(i18n.t("base.ui.photo.save_failed"), 3.0, "error")


## Values the performance HUD can read from this shell. `-1` means the shell
## genuinely does not track the value; the overlay renders `—` for it. Agents
## exist only while the F4 movement layer is drawing them, chunks come from
## the live streamer, and the clock is the construction tick / game day the
## HUD already exposes.
func perf_hud_values() -> Dictionary:
	var agents := -1
	if materialization_visible:
		agents = movement_ids.size() + movement_far_ids.size()
	var chunks := -1
	if streamer != null and is_instance_valid(streamer):
		chunks = streamer.chunk_count()
	var day := -1
	if construction_clock_seconds_per_day > 0.0:
		day = floori(campaign_clock_days)
	else:
		day = floori(_game_seconds / LIFECYCLE_SECONDS_PER_DAY)
	return {
		"agents": agents,
		"chunks": chunks,
		"day": day,
		"tick": floori(_game_seconds / CONSTRUCTION_STEP_SECONDS),
	}


## Richer rows for the HUD's Detail page. Read-only bridge and streamer
## state, sampled by the overlay only while that page is visible. `-1`
## means the shell does not track the value, and the row renders `—`.
func perf_hud_detail_values() -> Dictionary:
	var chunks_loaded := -1
	var chunks_queued := -1
	if streamer != null and is_instance_valid(streamer):
		chunks_loaded = streamer.chunk_count()
		chunks_queued = streamer.queued_count()
	var placements := -1
	var citizens := -1
	var sites := -1
	if core != null:
		placements = core.world_placement_count()
		if materialization_visible:
			citizens = movement_ids.size() + movement_far_ids.size()
		if core.has_method("construction_summary"):
			sites = int(core.construction_summary().get("sites", 0))
	return {
		"chunks_loaded": chunks_loaded,
		"chunks_queued": chunks_queued,
		"placements": placements,
		"citizens": citizens,
		"sites": sites,
	}

func _start_follow() -> bool:
	if mode != "mayor" or mayor_camera == null:
		return false
	var selected := _selected_placement()
	if selected.is_empty():
		_set_modal(i18n.t("base.ui.citizen.follow_select_first"), true)
		return false
	var center: PackedFloat32Array = selected.get("center", PackedFloat32Array())
	if center.size() != 3:
		_set_modal(i18n.t("base.ui.citizen.follow_select_first"), true)
		return false
	follow_target = Vector3(center[0], center[1], center[2])
	follow_prev_target = mayor_camera.target
	follow_active = true
	_set_modal(i18n.t("base.ui.citizen.follow_started", {"id": selected_id}), false)
	_update_hud()
	if citizen_visible:
		_update_citizen_panel()
	return true

func _stop_follow(message: String = "") -> void:
	if not follow_active:
		return
	follow_active = false
	if message != "":
		_set_modal(message, false)
	_update_hud()
	if citizen_visible:
		_update_citizen_panel()

func _update_follow(delta: float) -> void:
	if not follow_active or mayor_camera == null:
		return
	if mode != "mayor" or selected_id < 0:
		_stop_follow()
		return
	var current: Vector3 = mayor_camera.target
	var drift := Vector2(
		current.x - follow_prev_target.x, current.z - follow_prev_target.z
	).length()
	if drift > FOLLOW_ARRIVE_EPS_M:
		# The camera target moved outside the follow step: the player panned,
		# so hand control back instead of fighting the existing controls.
		_stop_follow()
		return
	var weight := 1.0
	if not mayor_camera.reduced_motion:
		weight = 1.0 - exp(-FOLLOW_SHARPNESS * maxf(delta, 0.0))
	var next: Vector3 = current.lerp(follow_target, weight)
	if Vector2(
		next.x - follow_target.x, next.z - follow_target.z
	).length() <= FOLLOW_ARRIVE_EPS_M:
		next = follow_target
	mayor_camera.target = next
	follow_prev_target = next

func _household_for(placement_id: int) -> Dictionary:
	var state: Dictionary = core.population_state()
	for household in state.get("households", []):
		if int(household.get("placement_id", -1)) == placement_id:
			return household
	return {}

func _update_citizen_panel() -> void:
	if citizen_text == null:
		return
	var lines: Array[String] = []
	lines.append("[b]%s[/b]  (%s)" % [
		i18n.t("base.ui.citizen.title"),
		i18n.t("base.ui.citizen.close_hint"),
	])
	if selected_id < 0:
		lines.append("")
		lines.append(i18n.t("base.ui.citizen.no_selection"))
		lines.append(i18n.t("base.ui.citizen.no_selection_hint"))
		citizen_text.text = "\n".join(lines)
		return
	var selected := _selected_placement()
	if selected.is_empty():
		lines.append("")
		lines.append(i18n.t("base.ui.citizen.selection_unavailable"))
		citizen_text.text = "\n".join(lines)
		return
	lines.append("")
	lines.append("[b]#%d  %s[/b]" % [selected_id, _starter_display(str(selected.get("blueprint_id", "")), str(selected.get("name", "?")))])
	lines.append(i18n.t("base.ui.citizen.follow_hint"))
	if follow_active:
		lines.append(i18n.t("base.ui.citizen.following", {"id": selected_id}))
	var named: Dictionary = core.named_citizens_for(SEED, selected_id)
	var citizens: Array = named.get("citizens", [])
	if citizens.is_empty():
		citizen_selected_index = 0
		lines.append(i18n.t("base.ui.citizen.no_named"))
	else:
		citizen_selected_index = clampi(citizen_selected_index, 0, citizens.size() - 1)
		lines.append(i18n.t("base.ui.citizen.select_hint"))
		for index in citizens.size():
			var citizen: Dictionary = citizens[index]
			var resident_line: String = i18n.t("base.ui.citizen.resident_line", {
				"name": str(citizen.get("name", "?")),
				"slot": int(citizen.get("slot", 0)) + 1,
				"age": int(citizen.get("age_years", 0)),
				"employment": i18n.t("base.ui.citizen.employed") if bool(citizen.get("employed", false)) else i18n.t("base.ui.citizen.unemployed"),
			})
			if index == citizen_selected_index:
				lines.append("[color=#f9c73f]> %s[/color]" % resident_line.trim_prefix("· "))
			else:
				lines.append(resident_line)
	var household := _household_for(selected_id)
	if household.is_empty():
		lines.append("")
		lines.append(i18n.t("base.ui.citizen.household_unavailable"))
	else:
		lines.append("")
		lines.append("[b]%s[/b]" % i18n.t("base.ui.citizen.household"))
		lines.append(i18n.t("base.ui.citizen.household_line", {
			"residents": int(household.get("residents", 0)),
			"capacity": int(household.get("capacity", 0)),
			"employed": int(household.get("workers", 0)),
		}))
		lines.append(i18n.t("base.ui.citizen.commute_income", {
			"commute": "%.0f" % float(household.get("commute_m", 0.0)),
			"income": "%.0f" % float(household.get("income_per_day", 0.0)),
		}))
		lines.append(i18n.t("base.ui.citizen.needs", {
			"food": "%.0f" % (float(household.get("food", 0.0)) * 100.0),
			"water": "%.0f" % (float(household.get("water", 0.0)) * 100.0),
			"rest": "%.0f" % (float(household.get("rest", 0.0)) * 100.0),
		}))
	citizen_text.text = "\n".join(lines)

func _toggle_settlement_screen() -> bool:
	if settlement_screen == null:
		settlement_screen_layer = CanvasLayer.new()
		settlement_screen_layer.layer = 2
		add_child(settlement_screen_layer)
		settlement_screen = SettlementScreenScene.instantiate()
		settlement_screen.configure_shared(core, SEED)
		settlement_screen.close_requested.connect(_close_settlement_screen)
		settlement_screen_layer.add_child(settlement_screen)
	settlement_screen_visible = not settlement_screen_visible
	settlement_screen.visible = settlement_screen_visible
	if settlement_screen_visible:
		if selected_settlement_id >= 0:
			settlement_screen.focus_settlement(selected_settlement_id)
		settlement_screen.refresh()
		settlement_screen.grab_focus()
	else:
		settlement_screen.on_hidden()
		_update_dashboard()
	return settlement_screen_visible


func _close_settlement_screen() -> void:
	if settlement_screen == null:
		return
	settlement_screen_visible = false
	settlement_screen.visible = false
	settlement_screen.on_hidden()
	_update_dashboard()


func _toggle_dashboard() -> bool:
	if settlement_screen_visible:
		_close_settlement_screen()
	if district_policy_panel != null and district_policy_panel.is_open():
		district_policy_panel.cancel()
	dashboard_visible = not dashboard_visible
	settlement_release_armed_id = -1
	settlement_remove_armed_id = -1
	_advisor_return_row = -1
	if not dashboard_visible:
		_cancel_settlement_rename()
		if zone_growth_panel != null:
			zone_growth_panel.dismiss_confirm()
		if maintenance_panel != null:
			maintenance_panel.dismiss_confirm()
	if dashboard_panel != null:
		dashboard_panel.visible = dashboard_visible
	dashboard_refresh_accum = 0.0
	if dashboard_visible:
		_update_dashboard()
		if zone_growth_panel != null:
			zone_growth_panel.reveal()
		if maintenance_panel != null:
			maintenance_panel.reveal()
		if demand_panel != null:
			demand_panel.focus_first()
	else:
		_ensure_focus_owner()
	# The treasury acknowledgement is a guide input, so reflect it immediately
	# instead of waiting for the HUD cadence.
	_refresh_first_hour_guide()
	return dashboard_visible

## Builds one hidden Label proxy. Kept explicit so the three nodes share the
## same non-interactive setup: 1x1 minimum, fully transparent, no mouse, no
## focus. Text is only ever assigned through `accessibility_*` properties.
func _make_a11y_proxy(proxy_name: String) -> Label:
	var proxy := Label.new()
	proxy.name = proxy_name
	proxy.custom_minimum_size = Vector2(1.0, 1.0)
	proxy.modulate = Color(1.0, 1.0, 1.0, 0.0)
	proxy.mouse_filter = Control.MOUSE_FILTER_IGNORE
	proxy.focus_mode = Control.FOCUS_NONE
	return proxy


## Bounded, whitespace-trimmed description. The visible dashboard keeps the full
## block; the semantic copy announces only its first `A11Y_DESCRIPTION_LIMIT`
## characters, which stays deterministic for the smoke contract.
func _a11y_clip(text: String) -> String:
	var clipped := text.strip_edges()
	if clipped.length() > A11Y_DESCRIPTION_LIMIT:
		clipped = clipped.substr(0, A11Y_DESCRIPTION_LIMIT)
	return clipped


## Deterministic read-only description of one proxy. `live` mirrors the numeric
## `Control.accessibility_live` value as a stable English token.
func _a11y_entry(control: Control, role: String) -> Dictionary:
	if control == null:
		return {
			"name": "",
			"description": "",
			"role": role,
			"live": "off",
			"focus_mode": "none",
			"labelled": false,
		}
	var live := "off"
	if control.accessibility_live == A11Y_LIVE_POLITE:
		live = "polite"
	elif control.accessibility_live == A11Y_LIVE_ASSERTIVE:
		live = "assertive"
	var focus_mode := "none"
	if control.focus_mode == Control.FOCUS_ALL:
		focus_mode = "all"
	elif control.focus_mode == Control.FOCUS_CLICK:
		focus_mode = "click"
	var entry_name := str(control.accessibility_name)
	var description := str(control.accessibility_description)
	return {
		"name": entry_name,
		"description": description,
		"role": role,
		"live": live,
		"focus_mode": focus_mode,
		"labelled": not entry_name.is_empty() and not description.is_empty(),
	}


func _a11y_labelled(entry: Dictionary) -> bool:
	return bool(entry.get("labelled", false))


## Read-only snapshot of the three dashboard settlement proxies plus labelled
## and live-region counts. It queries no bridge state and mutates nothing.
func accessibility_snapshot() -> Dictionary:
	var entries := {
		"list": _a11y_entry(dashboard_settlement_a11y_list, "list"),
		"detail": _a11y_entry(dashboard_settlement_a11y_detail, "heading"),
		"status": _a11y_entry(dashboard_settlement_a11y_status, "status"),
	}
	var unlabelled: Array[String] = []
	for key in entries.keys():
		if not _a11y_labelled(entries[key]):
			unlabelled.append(str(key))
	return {
		"entries": entries,
		"live": {
			"list": str((entries["list"] as Dictionary)["live"]),
			"detail": str((entries["detail"] as Dictionary)["live"]),
			"status": str((entries["status"] as Dictionary)["live"]),
		},
		"counts": {
			"total": entries.size(),
			"labelled": entries.size() - unlabelled.size(),
			"unlabelled": unlabelled,
		},
	}


## Mirrors the two settlement blocks the visible dashboard just rendered. The
## payloads come from this rebuild, so the proxies add no bridge call.
func _update_dashboard_settlement_a11y(
	state: Dictionary, district: Dictionary, policy_state: Dictionary
) -> void:
	if dashboard_settlement_a11y_list != null:
		dashboard_settlement_a11y_list.accessibility_name = "Settlements"
		dashboard_settlement_a11y_list.accessibility_description = _a11y_clip(
			_settlements_section(state, district, policy_state)
		)
		dashboard_settlement_a11y_list.accessibility_live = A11Y_LIVE_POLITE
	if dashboard_settlement_a11y_detail != null:
		var selected := _settlement_by_id(selected_settlement_id, state)
		var detail := ""
		if not selected.is_empty():
			detail = _settlement_detail_section(selected, district, policy_state)
		dashboard_settlement_a11y_detail.accessibility_name = "Selected settlement"
		dashboard_settlement_a11y_detail.accessibility_description = _a11y_clip(
			detail if not detail.is_empty() else "No settlement selected."
		)
		dashboard_settlement_a11y_detail.accessibility_live = A11Y_LIVE_POLITE


## Cache the bridge health summary and raise one citizens warning when the sick
## share first crosses the threshold. The flag clears below the threshold, so a
## later outbreak warns again; repeated reads do not repeat the toast.
func _refresh_health_state() -> void:
	health_state_cache = core.health_state()
	var wanted := _health_warning_wanted(health_state_cache)
	if wanted and not _health_warned:
		_health_warned = true
		var percent := float(health_state_cache.get("sick_share", 0.0)) * 100.0
		_show_campaign_toast(
			i18n.t("base.ui.health.warning", {
				"percent": i18n.format_float(percent, 1),
			}),
			CAMPAIGN_TOAST_SECONDS,
			"warning",
			"citizens"
		)
	elif not wanted:
		_health_warned = false


## Pure threshold predicate, exposed for the smoke. A closed store never warns.
func _health_warning_wanted(state: Dictionary) -> bool:
	return bool(state.get("ok", false)) \
		and bool(state.get("open", false)) \
		and float(state.get("sick_share", 0.0)) > HEALTH_WARNING_SICK_SHARE


## Cache the bridge crime summary and raise one citizens warning when the rate
## crosses the threshold or police coverage is low. The flag clears when the
## condition clears, so a later rise warns again; repeated reads do not repeat.
func _refresh_crime_state() -> void:
	crime_last_state = core.crime_state()
	var services: Dictionary = core.services_state()
	if bool(services.get("open", false)):
		crime_last_state["police_coverage"] = float(services.get("police_coverage", 1.0))
	if demand_panel != null:
		demand_panel.set_crime_state(crime_last_state)
	var wanted := _crime_warning_wanted(crime_last_state)
	if wanted and not _crime_warned:
		_crime_warned = true
		_show_campaign_toast(
			i18n.t("base.ui.crime.warning", {
				"percent": i18n.format_float(
					float(crime_last_state.get("rate", 0.0)) * 100.0, 1
				),
			}),
			CAMPAIGN_TOAST_SECONDS,
			"warning",
			"citizens"
		)
	elif not wanted:
		_crime_warned = false


## Pure threshold predicate, exposed for the smoke. A closed store never warns.
func _crime_warning_wanted(state: Dictionary) -> bool:
	if not bool(state.get("ok", false)) or not bool(state.get("open", false)):
		return false
	if float(state.get("rate", 0.0)) >= CRIME_WARNING_RATE:
		return true
	return bool(state.get("covered", false)) \
		and float(state.get("police_coverage", 1.0)) < CRIME_WARNING_COVERAGE


## Warn once per completed building when it drops below the 50% condition
## threshold, naming the building and the repair action. The bridge derives
## `condition_warning` from the same threshold; the first successful refresh or
## load seeds every already-low building silently, repeated refreshes stay
## silent, and a repaired building that remains healthy is removed from the
## announced set so a later drop can warn again. One newly low building is
## toasted per refresh, through the existing toast sink and history.
func _refresh_condition_warnings() -> Dictionary:
	if core == null:
		return {}
	var state: Dictionary = core.world_placements()
	if not bool(state.get("ok", false)) or not bool(state.get("open", false)):
		return {}
	var raw_placements = state.get("placements", [])
	if not (raw_placements is Array):
		return {}
	var low: Dictionary = {}
	var first_new: Dictionary = {}
	for raw in raw_placements:
		if not (raw is Dictionary):
			continue
		var placement: Dictionary = raw
		var id := int(placement.get("id", -1))
		if id < 0 or not bool(placement.get("condition_warning", false)):
			continue
		low[id] = placement
		if first_new.is_empty() and not _condition_warning_announced.has(id):
			first_new = placement
	for id in _condition_warning_announced.keys():
		if not low.has(id):
			_condition_warning_announced.erase(id)
	if not _condition_warning_seeded:
		_condition_warning_seeded = true
		for id in low.keys():
			_condition_warning_announced[id] = true
		return {}
	if first_new.is_empty():
		return {}
	var warned_id := int(first_new.get("id", -1))
	_condition_warning_announced[warned_id] = true
	var efficiency := clampf(float(first_new.get("efficiency", 1.0)), 0.0, 1.0)
	var name_text := _starter_display(
		str(first_new.get("blueprint_id", "")),
		str(first_new.get("name", "")))
	if name_text.strip_edges() == "":
		name_text = i18n.t("base.ui.condition.unnamed")
	_show_campaign_toast(
		i18n.t("base.ui.condition.warning", {
			"name": name_text,
			"efficiency": i18n.format_int(roundi(efficiency * 100.0)),
		}),
		CAMPAIGN_TOAST_SECONDS,
		"warning",
		"construction",
		_placement_toast_focus(first_new)
	)
	return {"announced": warned_id}


func _update_dashboard() -> void:
	if dashboard_text == null:
		return
	if dashboard_title != null:
		dashboard_title.text = i18n.t("base.ui.dashboard.title")
	if dashboard_hint != null:
		dashboard_hint.text = i18n.t("base.ui.dashboard.close_hint")
	if dashboard_policy_hint != null:
		dashboard_policy_hint.text = i18n.t("base.ui.dashboard.policy_hint")
	var city: Dictionary = core.city_summary()
	var economy: Dictionary = core.economy_state()
	if dashboard_visible and bool(economy.get("open", false)):
		# The treasury block is this branch's finance surface; the budget step
		# completes the first time it is shown.
		_first_hour_budget_seen = true
	var industry: Dictionary = core.industry_state()
	var utilities: Dictionary = core.utilities_state()
	var services: Dictionary = core.services_state()
	crime_last_state = core.crime_state()
	if bool(services.get("open", false)):
		crime_last_state["police_coverage"] = float(services.get("police_coverage", 1.0))
	if demand_panel != null:
		demand_panel.set_crime_state(crime_last_state)
	var construction: Dictionary = core.construction_summary()
	var traffic: Dictionary = core.traffic_state(SEED)
	var progression: Dictionary = core.progression_state(SEED)
	var research: Dictionary = core.research_state(SEED)
	var milestone_state: Dictionary = core.milestones_state(SEED)
	var advice: Dictionary = core.city_advisor(SEED)
	var settlement_state: Dictionary = core.settlements()
	_validate_settlement_selection(settlement_state)
	var district_focus := not _district_focus_placement().is_empty()
	var district_center: Vector2 = _district_center_xz()
	var district: Dictionary = core.district_summary(
		SEED, district_center.x, district_center.y, DISTRICT_RADIUS_M
	)
	var policy_state: Dictionary = core.district_policies_state(SEED)
	_refresh_dashboard_policy_row(policy_state)
	_refresh_dashboard_advisor_actions(advice, utilities, services, industry)
	_update_dashboard_settlement_a11y(settlement_state, district, policy_state)
	_refresh_demand_hints()
	_refresh_waste_state()
	_refresh_tourism_state()
	if demand_panel != null:
		demand_panel.refresh(city, utilities, health_state_cache, crime_last_state)
	if zone_mix_panel != null:
		zone_mix_panel.refresh(core.zone_mix_state(SEED), selected_settlement_id)
	if district_budget_panel != null:
		district_budget_panel.refresh(core.district_budget_state(SEED))
	if budget_panel != null:
		budget_panel.refresh(core.budget_breakdown(SEED))
	if zone_growth_panel != null:
		var growth_readiness: Dictionary = core.zone_growth_readiness(SEED)
		var growth_plan: Dictionary = core.zone_growth_plan(SEED)
		zone_growth_panel.refresh(growth_readiness, growth_plan)
	if maintenance_panel != null:
		maintenance_panel.refresh(core.world_repair_all_preview(SEED))
	var population := int(city.get("population", 0))
	var happiness := "—"
	var needs := "—"
	if population > 0:
		happiness = i18n.format_float(float(city.get("happiness", 0.0)) * 100.0, 0) + "%"
		needs = i18n.t("base.ui.dashboard.body.needs_values", {
			"food": i18n.format_float(float(city.get("food", 0.0)) * 100.0, 0),
			"water": i18n.format_float(float(city.get("water", 0.0)) * 100.0, 0),
			"rest": i18n.format_float(float(city.get("rest", 0.0)) * 100.0, 0),
		})
	var treasury: String = i18n.t("base.ui.dashboard.body.treasury_closed")
	if bool(economy.get("open", false)):
		var net := float(economy.get("daily_net", 0.0))
		treasury = i18n.t("base.ui.dashboard.body.treasury", {
			"balance": i18n.format_float(float(economy.get("balance", 0.0)), 0),
			"net": ("+" if net >= 0.0 else "") + i18n.format_float(net, 0),
			"debt": i18n.format_float(float(economy.get("debt", 0.0)), 0),
		})
		if bool(economy.get("bankrupt", false)):
			treasury = i18n.t("base.ui.dashboard.body.treasury_bankrupt", {
				"treasury": treasury,
			})
	var utilities_line: String = i18n.t("base.ui.dashboard.body.utilities_closed")
	if bool(industry.get("open", false)) or bool(utilities.get("open", false)):
		utilities_line = i18n.t("base.ui.dashboard.body.utilities", {
			"food": i18n.format_float(float(industry.get("food_supply", 0.0)) * 100.0, 0),
			"water": i18n.format_float(float(utilities.get("water_supply", 0.0)) * 100.0, 0),
			"power": i18n.format_float(float(utilities.get("power_supply", 0.0)) * 100.0, 0),
		})
	var civic_line: String = i18n.t("base.ui.dashboard.body.civic_closed")
	if bool(services.get("open", false)):
		civic_line = i18n.t("base.ui.dashboard.body.civic", {
			"school": i18n.format_float(float(services.get("school_supply", 0.0)) * 100.0, 0),
			"clinic": i18n.format_float(float(services.get("clinic_supply", 0.0)) * 100.0, 0),
			"fire": i18n.format_float(float(services.get("fire_supply", 0.0)) * 100.0, 0),
			"police": i18n.format_float(float(services.get("police_supply", 0.0)) * 100.0, 0),
			"research": i18n.format_float(float(services.get("research_per_day", 0.0)), 1),
		})
	var roads: String = i18n.t("base.ui.dashboard.body.roads_closed")
	if bool(traffic.get("open", false)):
		roads = i18n.t("base.ui.dashboard.body.roads", {
			"nodes": i18n.format_int(int(traffic.get("nodes", 0))),
			"edges": i18n.format_int(int(traffic.get("edges", 0))),
			"length": i18n.format_float(float(traffic.get("total_length_m", 0.0)), 0),
			"components": i18n.format_int(int(traffic.get("components", 0))),
		})
	var tourism_line: String = i18n.NOT_AVAILABLE
	var tourism_available := bool(tourism_last_state.get("ok", false)) \
		and (bool(tourism_last_state.get("open", false)) \
			or int(tourism_last_state.get("attractions", 0)) > 0)
	if tourism_available:
		tourism_line = i18n.t("base.ui.dashboard.body.tourism", {
			"visitors": i18n.format_float(float(tourism_last_state.get("visitors", 0.0)), 1),
			"overnight": i18n.format_float(float(tourism_last_state.get("overnight", 0.0)), 1),
			"capacity": i18n.format_int(int(tourism_last_state.get("capacity", 0))),
			"spend": i18n.format_float(float(tourism_last_state.get("spend_per_day", 0.0)), 1),
		})
	var text := "[b]%s[/b]\n%s\n" % [
		i18n.t("base.ui.dashboard.section.population"),
		i18n.t("base.ui.dashboard.body.population", {
			"residents": i18n.format_int(population),
			"occupied": i18n.format_int(population),
			"housing": i18n.format_int(int(city.get("housing_capacity", 0))),
			"vacant": i18n.format_int(int(city.get("vacancies", 0))),
		}),
	]
	if materialization_visible:
		text += i18n.t("base.ui.dashboard.body.citizens_near", {
			"active": i18n.format_int(materialization_counts.x),
			"detailed": i18n.format_int(materialization_counts.y),
		}) + "\n"
	text += _milestones_section(milestone_state)
	text += _district_section(district, district_focus)
	text += _settlements_section(settlement_state, district, policy_state)
	text += _policies_section(policy_state)
	var age_line := "—"
	if bool(progression.get("ok", false)):
		var next_age := str(progression.get("next_age", ""))
		if next_age == "":
			age_line = i18n.t("base.ui.dashboard.body.age_final", {
				"age": str(progression.get("age", "?")),
			})
		else:
			age_line = i18n.t("base.ui.dashboard.body.age_next", {
				"age": str(progression.get("age", "?")),
				"next": next_age,
				"threshold": i18n.format_int(int(progression.get("next_threshold", 0))),
				"progress": i18n.format_int(roundi(float(progression.get("progress", 0.0)) * 100.0)),
			})
	text += "[b]%s[/b]\n%s\n" % [i18n.t("base.ui.dashboard.section.age"), age_line]
	var research_line := "—"
	if bool(research.get("open", false)):
		research_line = i18n.t("base.ui.dashboard.body.research", {
			"points": i18n.format_int(roundi(float(research.get("points", 0.0)))),
			"rate": i18n.format_float(float(research.get("rate_per_day", 0.0)), 1),
			"completed": i18n.format_int(int(research.get("completed_count", 0))),
			"total": i18n.format_int(int(research.get("node_count", 0))),
		})
	text += "[b]%s[/b]\n%s\n" % [i18n.t("base.ui.dashboard.section.research"), research_line]
	var tutorial: Dictionary = core.tutorial_state(SEED)
	var tutorial_line := "—"
	if bool(tutorial.get("ok", false)):
		if bool(tutorial.get("complete", false)):
			tutorial_line = i18n.t("base.ui.dashboard.body.tutorial_complete", {
				"completed": i18n.format_int(int(tutorial.get("completed", 0))),
				"total": i18n.format_int(int(tutorial.get("total", 0))),
			})
		else:
			tutorial_line = i18n.t("base.ui.dashboard.body.tutorial_next", {
				"completed": i18n.format_int(int(tutorial.get("completed", 0))),
				"total": i18n.format_int(int(tutorial.get("total", 0))),
				"title": _tutorial_display(str(tutorial.get("current", "")), str(tutorial.get("current_title", "?"))),
			})
	text += "[b]%s[/b]\n%s\n" % [i18n.t("base.ui.dashboard.section.tutorial"), tutorial_line]
	text += "[b]%s[/b]\n%s\n" % [
		i18n.t("base.ui.dashboard.section.work"),
		i18n.t("base.ui.dashboard.body.work", {
			"filled": i18n.format_int(int(city.get("employed", 0))),
			"jobs": i18n.format_int(int(city.get("jobs", 0))),
			"unemployed": i18n.format_int(int(city.get("unemployed", 0))),
			"commute": i18n.format_float(float(city.get("average_commute_m", 0.0)), 0),
		}),
	]
	text += "[b]%s[/b]\n%s\n%s\n" % [
		i18n.t("base.ui.dashboard.section.wellbeing"),
		i18n.t("base.ui.dashboard.body.happiness", {"value": happiness}),
		i18n.t("base.ui.dashboard.body.needs", {"needs": needs}),
	]
	text += "[b]%s[/b]\n%s\n[b]%s[/b]\n%s\n[b]%s[/b]\n%s\n[b]%s[/b]\n%s\n" % [
		i18n.t("base.ui.dashboard.section.utilities"),
		utilities_line,
		i18n.t("base.ui.dashboard.section.civic"),
		civic_line,
		i18n.t("base.ui.dashboard.section.treasury"),
		treasury,
		i18n.t("base.ui.dashboard.section.industry"),
		i18n.t("base.ui.dashboard.body.industry", {
			"wood": i18n.format_float(float(industry.get("wood", 0.0)), 0),
			"food": i18n.format_float(float(industry.get("food", 0.0)), 0),
			"hides": i18n.format_float(float(industry.get("hides", 0.0)), 0),
		}),
	]
	text += "[b]%s[/b]\n%s\n[b]%s[/b]\n%s\n" % [
		i18n.t("base.ui.dashboard.section.roads"),
		roads,
		i18n.t("base.ui.dashboard.section.construction"),
		i18n.t("base.ui.dashboard.body.construction", {
			"active": i18n.format_int(int(construction.get("active", 0))),
			"stalled": i18n.format_int(int(construction.get("stalled", 0))),
			"completed": i18n.format_int(int(city.get("completed_buildings", 0))),
		}),
	]
	text += "[b]%s[/b]\n%s\n" % [
		i18n.t("base.ui.dashboard.section.tourism"),
		tourism_line,
	]
	text += "\n[b]%s[/b]\n" % i18n.t("base.ui.dashboard.section.advisor")
	var messages: Array = advice.get("messages", [])
	if messages.is_empty():
		text += i18n.t("base.ui.dashboard.body.no_advice") + "\n"
	else:
		var advisor_fallback: String = i18n.t("base.ui.dashboard.body.advisor_fallback")
		for message in messages:
			var severity := str(message.get("severity", "info"))
			var color := "#9fd3ff"
			if severity == "critical":
				color = "#ff6b6b"
			elif severity == "warning":
				color = "#ffb454"
			elif severity == "info":
				color = "#9fe6a0"
			var title: String = i18n.advisor_title(
				str(message.get("code", "")),
				str(message.get("title", advisor_fallback)),
			)
			var detail: String = i18n.advisor_detail(
				str(message.get("code", "")),
				str(message.get("detail", "")),
				message.get("params", {}),
			)
			text += "[color=%s]■[/color] [b]%s[/b]\n%s\n" % [
				color,
				title,
				detail,
			]
	dashboard_text.text = text

## Feed the action rows the advisor report plus the read-only context the
## deterministic target resolution needs. Placement and construction-site
## payloads are read only when a current message can target one of them.
func _refresh_dashboard_advisor_actions(
	advice: Dictionary,
	utilities: Dictionary,
	services: Dictionary,
	industry: Dictionary
) -> void:
	if advisor_panel == null:
		return
	var messages_value = advice.get("messages", [])
	var messages: Array = messages_value if messages_value is Array else []
	advisor_panel.refresh(messages, _advisor_action_context(messages, utilities, services, industry))


func _advisor_action_context(
	messages: Array,
	utilities: Dictionary,
	services: Dictionary,
	industry: Dictionary
) -> Dictionary:
	var needs_placements := false
	var needs_sites := false
	for raw in messages:
		if not (raw is Dictionary):
			continue
		var code := str((raw as Dictionary).get("code", ""))
		if ADVISOR_PLACEMENT_CODES.has(code):
			needs_placements = true
		if code == "city.construction_stalled" or code == "city.construction_active":
			needs_sites = true
	var placements: Array = []
	if needs_placements and core != null:
		var placement_state = core.world_placements()
		if placement_state is Dictionary:
			var raw_placements = (placement_state as Dictionary).get("placements", [])
			if raw_placements is Array:
				placements = raw_placements
	var construction_sites: Array = []
	if needs_sites and core != null:
		var site_state = core.construction_sites()
		if site_state is Dictionary:
			var raw_sites = (site_state as Dictionary).get("sites", [])
			if raw_sites is Array:
				construction_sites = raw_sites
	var utility_sites = utilities.get("sites", [])
	var service_sites = services.get("sites", [])
	var industry_sites = industry.get("sites", [])
	return {
		"focus": _district_center_xz(),
		"placements": placements,
		"construction_sites": construction_sites,
		"utility_sites": utility_sites if utility_sites is Array else [],
		"service_sites": service_sites if service_sites is Array else [],
		"industry_sites": industry_sites if industry_sites is Array else [],
	}


## Execute one advisor action. Every branch is view state only: camera focus,
## dashboard row focus, overlay visibility, or the read-only land-value panel.
## Photo mode refuses before any branch runs, and stale targets are refused.
func _on_advisor_action_requested(target: Dictionary) -> bool:
	if _editing_blocked() or core == null or target.is_empty():
		return false
	var kind := str(target.get("kind", ""))
	var code := str(target.get("code", ""))
	var ok := false
	_advisor_action_detail = {}
	match kind:
		"focus_placement":
			ok = _advisor_focus_placement(int(target.get("placement_id", -1)))
		"budget_row":
			ok = budget_panel != null and budget_panel.focus_key(str(target.get("row", "")))
		"overlay":
			ok = _advisor_open_overlay(str(target.get("overlay", "")))
		"panel":
			if str(target.get("panel", "")) == "land_value":
				var row: int = int(advisor_panel.focused_index()) if advisor_panel != null else -1
				_advisor_return_row = row if dashboard_visible else -1
				ok = _open_land_value_panel(false)
	_last_advisor_action = {
		"ok": ok,
		"kind": kind,
		"code": code,
		"target": target.duplicate(true),
	}
	for key in _advisor_action_detail.keys():
		_last_advisor_action[key] = _advisor_action_detail[key]
	if not ok and kind == "panel":
		_advisor_return_row = -1
	if ok and kind == "focus_placement" and not _last_advisor_action.has("instant"):
		_last_advisor_action["instant"] = false
	return ok


func last_advisor_action() -> Dictionary:
	return _last_advisor_action.duplicate(true)


func _advisor_placement_for_focus(id: int) -> Dictionary:
	if id < 0 or core == null:
		return {}
	var state = core.world_placements()
	if not (state is Dictionary):
		return {}
	var placements = (state as Dictionary).get("placements", [])
	if not (placements is Array):
		return {}
	for raw in placements:
		if raw is Dictionary and int((raw as Dictionary).get("id", -1)) == id:
			return raw
	return {}


func _advisor_focus_placement(id: int) -> bool:
	if id < 0 or _editing_blocked():
		return false
	var placement := _advisor_placement_for_focus(id)
	if placement.is_empty():
		return false
	var focus := _placement_toast_focus(placement)
	if focus.is_empty():
		return false
	if mode != "mayor":
		_return_to_mayor()
	if not _select_placement(id, false):
		return false
	var record := _fly_camera_to_focus(focus)
	if record.is_empty():
		return false
	_advisor_action_detail = {
		"placement_id": id,
		"focus": focus.duplicate(true),
		"instant": bool(record.get("instant", false)),
	}
	return true


func _advisor_open_overlay(overlay: String) -> bool:
	if _editing_blocked():
		return false
	match overlay:
		"utility_lines":
			if utility_lines == null:
				return false
			if not utility_lines.is_enabled():
				_toggle_utility_lines()
			return utility_lines.is_enabled()
		"service_overlay":
			if service_coverage_overlay == null:
				return false
			if not service_coverage_visible:
				_toggle_service_coverage()
			elif service_coverage_overlay.mode() != "service":
				service_coverage_overlay.set_mode("service")
				service_coverage_refresh_accum = 0.0
				_refresh_service_coverage()
				_announce_service_coverage()
			return service_coverage_visible
		"demand_hints":
			if demand_hints == null:
				return false
			if not demand_hints.is_enabled():
				_toggle_demand_hints()
			return demand_hints.is_enabled()
		"traffic_overlay":
			if heatmap_root == null:
				return false
			if not heatmap_visible:
				heatmap_metric = "congestion"
				heatmap_refresh_accum = 0.0
				return _toggle_heatmap()
			if heatmap_metric != "congestion":
				heatmap_metric = "congestion"
				heatmap_refresh_accum = 0.0
				_refresh_heatmap()
				_update_hud()
			return heatmap_visible
	return false


func _district_focus_placement() -> Dictionary:
	if not district_focus_selection or selected_id < 0:
		return {}
	return _selected_placement()

func _district_center_xz() -> Vector2:
	# Precedence: an explicit settlement selection wins over F6 building focus,
	# which in turn wins over the camera target. A selected settlement id that is
	# missing, malformed, or foreign is cleared by `_settlement_focus_center` so
	# the section falls back to the normal camera/selection path instead of
	# querying a stale centre.
	var settlement_center := _settlement_focus_center()
	if is_finite(settlement_center.x) and is_finite(settlement_center.y):
		return settlement_center
	var focus := _district_focus_placement()
	if not focus.is_empty():
		var center: PackedFloat32Array = focus.get("center", PackedFloat32Array())
		if center.size() == 3:
			return Vector2(center[0], center[2])
		# The selection vanished or its placement is malformed: fall back to
		# the camera rather than querying a stale centre.
		district_focus_selection = false
	if mayor_camera != null:
		return Vector2(mayor_camera.target.x, mayor_camera.target.z)
	return Vector2(target_x, target_z)

func _toggle_district_focus() -> bool:
	if _selected_placement().is_empty():
		district_focus_selection = false
		_set_modal(i18n.t("base.ui.modal.select_building_full"), false)
		return false
	district_focus_selection = not district_focus_selection
	dashboard_refresh_accum = 0.0
	if dashboard_visible:
		_update_dashboard()
	return district_focus_selection

## Read-only "Next milestone" dashboard row. Consumes one `milestones_state`
## payload and never calls the bridge or writes a store. An absent, unloaded,
## empty, or malformed payload renders `—` instead of a fabricated value.
## Entries are ordered by threshold then stable id, matching the core's
## automatic claim order.
func _milestones_section(state: Dictionary) -> String:
	var section := "[b]%s[/b]\n" % i18n.t("base.ui.dashboard.section.milestones")
	if not bool(state.get("ok", false)) or not bool(state.get("open", false)):
		section += i18n.NOT_AVAILABLE + "\n"
		return section
	var raw_population = state.get("population", null)
	if not (raw_population is int or raw_population is float) \
			or not is_finite(float(raw_population)) or float(raw_population) < 0.0:
		section += i18n.NOT_AVAILABLE + "\n"
		return section
	var population := int(round(float(raw_population)))
	var raw_entries = state.get("milestones", null)
	if not (raw_entries is Array):
		section += i18n.NOT_AVAILABLE + "\n"
		return section
	var entries: Array = []
	for item in raw_entries:
		if not (item is Dictionary):
			continue
		var id := str(item.get("id", ""))
		var threshold := int(item.get("threshold", 0))
		var reward_value = item.get("reward", null)
		if id.is_empty() or threshold <= 0 \
				or not (reward_value is int or reward_value is float) \
				or not is_finite(float(reward_value)):
			continue
		entries.append({
			"id": id,
			"threshold": threshold,
			"claimed": bool(item.get("claimed", false)),
			"available": bool(item.get("available", false)),
			"reward": float(reward_value),
			"name_key": str(item.get("name_key", "base.ui.milestone.unknown")),
		})
	if entries.is_empty():
		section += i18n.NOT_AVAILABLE + "\n"
		return section
	entries.sort_custom(func(a, b):
		if int(a.get("threshold", 0)) == int(b.get("threshold", 0)):
			return str(a.get("id", "")) < str(b.get("id", ""))
		return int(a.get("threshold", 0)) < int(b.get("threshold", 0))
	)
	var claimed_count := 0
	var next: Dictionary = {}
	for entry in entries:
		if bool(entry.get("claimed", false)):
			claimed_count += 1
		elif next.is_empty():
			next = entry
	section += i18n.t("base.ui.dashboard.body.milestones_summary", {
		"residents": i18n.format_int(population),
		"claimed": i18n.format_int(claimed_count),
		"total": i18n.format_int(entries.size()),
	}) + "\n"
	if next.is_empty():
		section += i18n.t("base.ui.dashboard.body.milestones_complete") + "\n"
		return section
	var threshold := int(next.get("threshold", 0))
	var percent := clampf(float(population) / float(threshold) * 100.0, 0.0, 100.0)
	var params := {
		"name": i18n.t(str(next.get("name_key", "base.ui.milestone.unknown"))),
		"threshold": i18n.format_int(threshold),
		"percent": i18n.format_int(roundi(percent)),
		"remaining": i18n.format_int(maxi(0, threshold - population)),
		"reward": i18n.format_int(roundi(float(next.get("reward", 0.0)))),
	}
	var ready := bool(next.get("available", false)) or population >= threshold
	section += i18n.t(
		"base.ui.dashboard.body.milestones_ready" if ready else "base.ui.dashboard.body.milestones_next",
		params
	) + "\n"
	return section


func _district_section(district: Dictionary, focus_selected := false) -> String:
	var section := "[b]%s[/b]\n" % i18n.t("base.ui.dashboard.section.district")
	var action_key := "base.ui.dashboard.body.district_focus_action_camera" if focus_selected else "base.ui.dashboard.body.district_focus_action_selection"
	var settlement := _selected_settlement()
	var settlement_focus := not settlement.is_empty()
	if settlement_focus:
		section += i18n.t("base.ui.dashboard.body.settlement_focus", {
			"name": str(settlement.get("name", "")),
		}) + "\n"
	elif focus_selected:
		section += i18n.t("base.ui.dashboard.body.district_focus") + "\n"
	if not bool(district.get("ok", false)):
		section += i18n.t("base.ui.dashboard.body.district_unavailable") + "\n"
		if selected_id >= 0 and not settlement_focus:
			section += i18n.t(action_key) + "\n"
		return section
	var population := int(district.get("population", 0))
	var happiness: String = i18n.NOT_AVAILABLE
	var needs: String = i18n.NOT_AVAILABLE
	if population > 0:
		happiness = i18n.format_float(float(district.get("happiness", 0.0)) * 100.0, 0) + "%"
		needs = i18n.t("base.ui.dashboard.body.needs_values", {
			"food": i18n.format_float(float(district.get("food", 0.0)) * 100.0, 0),
			"water": i18n.format_float(float(district.get("water", 0.0)) * 100.0, 0),
			"rest": i18n.format_float(float(district.get("rest", 0.0)) * 100.0, 0),
		})
	section += i18n.t("base.ui.dashboard.body.district", {
		"residents": i18n.format_int(population),
		"housing": i18n.format_int(int(district.get("housing_capacity", 0))),
		"vacant": i18n.format_int(int(district.get("vacancies", 0))),
	}) + "\n"
	section += i18n.t("base.ui.dashboard.body.district_jobs", {
		"jobs": i18n.format_int(int(district.get("jobs", 0))),
		"employed": i18n.format_int(int(district.get("employed", 0))),
	}) + "\n"
	section += i18n.t("base.ui.dashboard.body.district_needs", {
		"happiness": happiness,
		"needs": needs,
		"commute": i18n.format_float(float(district.get("average_commute_m", 0.0)), 0),
	}) + "\n"
	if settlement_focus:
		section += i18n.t("base.ui.dashboard.body.settlement_focus_hint", {
			"radius": i18n.format_float(DISTRICT_RADIUS_M, 0),
		}) + "\n"
	else:
		section += i18n.t(
			"base.ui.dashboard.body.district_focus_hint" if focus_selected else "base.ui.dashboard.body.district_hint",
			{"radius": i18n.format_float(DISTRICT_RADIUS_M, 0)},
		) + "\n"
	if selected_id >= 0 and not settlement_focus:
		section += i18n.t(action_key) + "\n"
	return section

## Dashboard settlement list. Ids are stable selectors; PageUp/PageDown cycle
## the same id order with a leading "none" entry (see `_cycle_settlement`).
## When a settlement is selected, a read-only detail block follows the list:
## it reuses the dashboard's existing 256 m `district_summary` payload and the
## `district_policies_state` result, so it never adds a bridge call or save field.
func _settlements_section(state: Dictionary, district: Dictionary = {}, policy_state: Dictionary = {}) -> String:
	var section := "[b]%s[/b]\n" % i18n.t("base.ui.dashboard.section.settlements")
	if not bool(state.get("ok", true)):
		section += i18n.t("base.ui.dashboard.body.settlements_unavailable") + "\n"
		return section
	_validate_settlement_selection(state)
	var records := _settlement_records(state)
	if records.is_empty():
		section += i18n.t("base.ui.dashboard.body.settlements_none") + "\n"
		return section
	var selected_name: String = i18n.t("base.ui.dashboard.body.settlement_none")
	var selected := _settlement_by_id(selected_settlement_id, state)
	if not selected.is_empty():
		selected_name = str(selected.get("name", ""))
	section += i18n.t("base.ui.dashboard.body.settlements_count", {
		"count": i18n.format_int(records.size()),
		"selected": selected_name,
	}) + "\n"
	for record in records:
		var id := int(record.get("id", -1))
		var center := _settlement_center(record)
		var params := {
			"id": id,
			"name": str(record.get("name", "")),
			"owner": str(record.get("owner", "")),
			"x": int(center.x),
			"z": int(center.y),
			"radius": i18n.format_float(float(record.get("radius_m", 0.0)), 0),
		}
		if id == selected_settlement_id:
			section += "[b]%s[/b]\n" % i18n.t("base.ui.dashboard.body.settlement_row_selected", params)
		else:
			section += i18n.t("base.ui.dashboard.body.settlement_row", params) + "\n"
	section += i18n.t("base.ui.dashboard.body.settlement_hint") + "\n"
	if not selected.is_empty():
		section += _settlement_detail_section(selected, district, policy_state)
	return section

## Read-only per-settlement detail block under the Settlements list. The caller
## passes the payloads the dashboard already queried this rebuild, so this adds
## no bridge call. Missing, malformed, foreign-seed, or `ok=false` district data
## clears every derived value and falls back to the existing unavailable line.
func _settlement_detail_section(settlement: Dictionary, district: Dictionary, policy_state: Dictionary) -> String:
	var center := _settlement_center(settlement)
	if settlement.is_empty() or not is_finite(center.x) or not is_finite(center.y):
		return ""
	var block := "[b]%s[/b]\n" % i18n.t("base.ui.dashboard.body.settlement_detail_title")
	block += i18n.t("base.ui.dashboard.body.settlement_detail", {
		"name": str(settlement.get("name", "")),
		"owner": str(settlement.get("owner", "")),
		"id": int(settlement.get("id", 0)),
		"x": int(center.x),
		"z": int(center.y),
		"radius": i18n.format_float(float(settlement.get("radius_m", 0.0)), 0),
	}) + "\n"
	block += _settlement_membership_line(settlement) + "\n"
	var projection := _settlement_tax_projection_line(int(settlement.get("tax_rate", 0)))
	if not projection.is_empty():
		block += projection + "\n"
	var district_center := _xz_from_pair(district.get("center", null))
	if not bool(district.get("ok", false)) or not is_finite(district_center.x) \
		or not is_finite(district_center.y) or district_center.distance_to(center) >= 0.001:
		block += i18n.t("base.ui.dashboard.body.district_unavailable") + "\n"
		return block
	var population := int(district.get("population", 0))
	var happiness: String = i18n.NOT_AVAILABLE
	var needs: String = i18n.NOT_AVAILABLE
	if population > 0:
		happiness = i18n.format_float(float(district.get("happiness", 0.0)) * 100.0, 0) + "%"
		needs = i18n.t("base.ui.dashboard.body.needs_values", {
			"food": i18n.format_float(float(district.get("food", 0.0)) * 100.0, 0),
			"water": i18n.format_float(float(district.get("water", 0.0)) * 100.0, 0),
			"rest": i18n.format_float(float(district.get("rest", 0.0)) * 100.0, 0),
		})
	block += i18n.t("base.ui.dashboard.body.settlement_detail_district", {
		"radius": i18n.format_float(DISTRICT_RADIUS_M, 0),
		"residents": i18n.format_int(population),
		"housing": i18n.format_int(int(district.get("housing_capacity", 0))),
		"vacant": i18n.format_int(int(district.get("vacancies", 0))),
	}) + "\n"
	block += i18n.t("base.ui.dashboard.body.settlement_detail_jobs", {
		"jobs": i18n.format_int(int(district.get("jobs", 0))),
		"employed": i18n.format_int(int(district.get("employed", 0))),
		"unemployed": i18n.format_int(int(district.get("unemployed", 0))),
	}) + "\n"
	block += i18n.t("base.ui.dashboard.body.district_needs", {
		"happiness": happiness,
		"needs": needs,
		"commute": i18n.format_float(float(district.get("average_commute_m", 0.0)), 0),
	}) + "\n"
	# `district_summary` always reports both counts; if a payload ever omits
	# them, drop the line instead of inventing zeros.
	if district.has("completed_buildings") and district.has("construction_sites"):
		block += i18n.t("base.ui.dashboard.body.settlement_detail_buildings", {
			"completed": i18n.format_int(int(district.get("completed_buildings", 0))),
			"sites": i18n.format_int(int(district.get("construction_sites", 0))),
		}) + "\n"
	if not bool(policy_state.get("ok", false)):
		block += i18n.t("base.ui.dashboard.body.policies_unavailable") + "\n"
		return block
	var policies_value = policy_state.get("policies", [])
	var policies: Array = policies_value if policies_value is Array else []
	var policy := _containing_policy(policies, center)
	if policy.is_empty():
		block += i18n.t("base.ui.dashboard.body.settlement_detail_policy_none") + "\n"
		return block
	block += i18n.t("base.ui.dashboard.body.settlement_detail_policy", {
		"name": str(policy.get("name", "")),
		"tax": i18n.format_float(float(policy.get("tax_multiplier", 0.0)), 2),
		"funding": i18n.format_float(float(policy.get("service_funding", 0.0)), 2),
	}) + "\n"
	block += i18n.t(
		"base.ui.dashboard.body.policy_construction_allowed" if bool(policy.get("construction_allowed", false)) else "base.ui.dashboard.body.policy_construction_blocked"
	) + "\n"
	var allowlist_count := _policy_allowlist_count(policy.get("blueprint_allowlist", null))
	block += i18n.t("base.ui.dashboard.body.policy_allowlist", {
		"count": i18n.format_int(allowlist_count) if allowlist_count > 0 else i18n.NOT_AVAILABLE,
	}) + "\n"
	return block

## D-033 membership block for the settlement detail. It reads only the
## `settlements()` record the list already rendered: `owned`, `owner_id`,
## `members`, `membership_revision`, and the data-only `tax_rate`. Rows follow
## the payload's ascending member order and show the player id, local bridge
## name when one exists, role, and the localized permission tokens. Names are
## cached once per refresh; an unknown id or failed `players_list()` keeps the
## numeric fallback. An unowned record keeps the compact fallback
## and never invents an owner. Numbers use `WorldI18n.format_int`.
## Read-only D-039 preview: base multiplier 1.0 plus the record's whole-percent
## rate, capped by the core helper. It never mutates a store or the treasury.
func _settlement_tax_projection_line(rate: int) -> String:
	var projection: Dictionary = core.tax_projection(rate)
	if not bool(projection.get("ok", false)):
		return ""
	var multiplier := float(projection.get("combined_multiplier", 0.0))
	if not is_finite(multiplier):
		return ""
	return i18n.t("base.ui.dashboard.settlement_tax.projection", {
		"multiplier": i18n.format_float(multiplier, 2),
	})

func _settlement_membership_line(settlement: Dictionary) -> String:
	var revision: String = i18n.format_int(int(settlement.get("membership_revision", 0)))
	if not bool(settlement.get("owned", false)):
		return i18n.t("base.ui.dashboard.settlement_members.unowned", {"revision": revision})
	_refresh_settlement_player_names()
	var owner_value = settlement.get("owner_id", null)
	var owner_id := int(owner_value) if owner_value != null else -1
	var owner_text: String = i18n.format_int(owner_id) if owner_id > 0 else i18n.NOT_AVAILABLE
	var owner_name := _settlement_player_name(owner_id)
	var rows_value = settlement.get("members", [])
	var rows: Array = rows_value if rows_value is Array else []
	var lines: Array[String] = []
	lines.append(i18n.t(
		"base.ui.dashboard.settlement_members.summary_named" if not owner_name.is_empty() else "base.ui.dashboard.settlement_members.summary",
		{
			"count": i18n.format_int(rows.size()),
			"owner": owner_text,
			"name": owner_name,
			"revision": revision,
			"tax": i18n.format_int(int(settlement.get("tax_rate", 0))),
		}
	))
	if rows.is_empty():
		lines.append(i18n.t("base.ui.dashboard.settlement_members.empty"))
	else:
		lines.append_array(_settlement_member_lines(settlement))
	lines.append(i18n.t("base.ui.dashboard.settlement_members.hint_invite"))
	lines.append(i18n.t("base.ui.dashboard.settlement_members.hint_role"))
	lines.append(i18n.t("base.ui.dashboard.settlement_members.hint_remove"))
	return "\n".join(lines)

## Dashboard detail member rows: at most SETTLEMENT_MEMBER_DISPLAY_CAP rows,
## followed by one localized `+N more members` line when members remain. The
## full roster stays in the settlement editor. An unowned or malformed record
## renders no rows; member order and the named/`#id` fallback match
## `_settlement_member_row`. Pure read: safe to call without a dashboard.
func _settlement_member_lines(record: Dictionary) -> Array[String]:
	var lines: Array[String] = []
	if not bool(record.get("owned", false)):
		return lines
	var rows_value = record.get("members", [])
	var rows: Array = rows_value if rows_value is Array else []
	var shown := 0
	var hidden := 0
	for member in rows:
		if not (member is Dictionary):
			continue
		if shown < SETTLEMENT_MEMBER_DISPLAY_CAP:
			lines.append(_settlement_member_row(member))
			shown += 1
		else:
			hidden += 1
	if hidden > 0:
		lines.append(i18n.t("base.ui.dashboard.body.settlement_members_more", {
			"count": i18n.format_int(hidden),
		}))
	return lines

## Rebuild the local player id -> name map. Called once per membership rebuild
## or action, never per row. A failed or malformed `players_list()` clears the
## map, so every lookup falls back to the numeric id.
func _refresh_settlement_player_names() -> void:
	var names := {}
	var listed: Dictionary = core.players_list()
	if bool(listed.get("ok", false)):
		var players_value = listed.get("players", [])
		var players: Array = players_value if players_value is Array else []
		for entry in players:
			if entry is Dictionary:
				var player := int(entry.get("id", 0))
				var name := str(entry.get("name", "")).strip_edges()
				if player > 0 and not name.is_empty():
					names[player] = name
	settlement_player_names = names

## Local bridge display name for one id; empty when unknown.
func _settlement_player_name(player_id: int) -> String:
	return str(settlement_player_names.get(player_id, ""))

## Single-token name for smoke markers; unknown ids print `-`.
func _settlement_marker_name(player_id: int) -> String:
	var name := _settlement_player_name(player_id).replace(" ", "_").replace("\t", "_")
	return name if not name.is_empty() else "-"

## Localized permission tokens for one D-033 `SettlementPermission` bitmask.
## Unknown bits are ignored; an empty mask renders the no-permissions token.
func _settlement_permission_tokens(permissions: int) -> String:
	var tokens: PackedStringArray = PackedStringArray()
	for entry in SETTLEMENT_PERMISSION_TOKENS:
		if permissions & int(entry[0]) != 0:
			tokens.append(i18n.t(str(entry[1])))
	if tokens.is_empty():
		return i18n.t("base.ui.dashboard.settlement_members.no_permissions")
	return ", ".join(tokens)

## One member row: player id, local bridge name when known, role token, and
## granted permission tokens. Role tokens are the stable D-033 protocol names,
## like bridge error codes. Names come from the cached membership map, so an
## unknown id or failed `players_list()` keeps the plain `#id` row.
func _settlement_member_row(member: Dictionary) -> String:
	var player := int(member.get("player", 0))
	var params := {
		"id": i18n.format_int(player),
		"role": str(member.get("role", "member")),
		"permissions": _settlement_permission_tokens(int(member.get("permissions", 0))),
	}
	var name := _settlement_player_name(player)
	if name.is_empty():
		return i18n.t("base.ui.dashboard.settlement_members.row", params)
	params["name"] = name
	return i18n.t("base.ui.dashboard.settlement_members.row_named", params)

## Next role in the Shift+M cycle. The owner role never enters the cycle, so
## an unknown/owner value starts at `member`; `manager` wraps to `member`.
func _next_settlement_role(role: String) -> String:
	var index := SETTLEMENT_ROLE_CYCLE.find(role)
	if index < 0:
		return SETTLEMENT_ROLE_CYCLE[0]
	return SETTLEMENT_ROLE_CYCLE[(index + 1) % SETTLEMENT_ROLE_CYCLE.size()]

## Every member id in one record, including the owner when present.
func _settlement_member_ids(settlement: Dictionary) -> Array[int]:
	var ids: Array[int] = []
	var rows_value = settlement.get("members", [])
	var rows: Array = rows_value if rows_value is Array else []
	for member in rows:
		if member is Dictionary:
			var player := int(member.get("player", -1))
			if player > 0:
				ids.append(player)
	return ids

## Role for one member id, or an empty string when the id is not a member.
func _settlement_member_role(settlement: Dictionary, player_id: int) -> String:
	var rows_value = settlement.get("members", [])
	var rows: Array = rows_value if rows_value is Array else []
	for member in rows:
		if member is Dictionary and int(member.get("player", -1)) == player_id:
			return str(member.get("role", ""))
	return ""

## Lowest member id that is neither the owner id nor an owner-role row. Owner
## protection is enforced by core; this helper keeps Shift+M and Shift+Delete
## from ever targeting the owner in the first place.
func _lowest_non_owner_member_id(settlement: Dictionary) -> int:
	var owner_value = settlement.get("owner_id", null)
	var owner_id := int(owner_value) if owner_value != null else -1
	var rows_value = settlement.get("members", [])
	var rows: Array = rows_value if rows_value is Array else []
	var lowest := -1
	for member in rows:
		if not (member is Dictionary):
			continue
		var player := int(member.get("player", -1))
		var role := str(member.get("role", ""))
		if player <= 0 or player == owner_id or role == "owner":
			continue
		if lowest < 0 or player < lowest:
			lowest = player
	return lowest

## Lowest registered player id not in `members`; -1 when none is eligible.
func _lowest_unlisted_player(players: Array, members: Array[int]) -> int:
	var lowest := -1
	for entry in players:
		if not (entry is Dictionary):
			continue
		var player := int(entry.get("id", -1))
		if player <= 0 or members.has(player):
			continue
		if lowest < 0 or player < lowest:
			lowest = player
	return lowest

## Deterministic Shift+I recipient: the lowest registered local player that is
## not already a member. When the roster holds at most one player (normally just
## the owner), register "Builder" once and retry, matching the transfer control.
## Returns `{player}` on success or `{player: -1, error_code, ...}` on failure.
func _invite_candidate(settlement: Dictionary) -> Dictionary:
	var listed: Dictionary = core.players_list()
	if not bool(listed.get("ok", false)):
		return {
			"player": -1,
			"error_code": str(listed.get("error_code", "player.unavailable")),
			"message": str(listed.get("error", "")),
		}
	var players_value = listed.get("players", [])
	var players: Array = players_value if players_value is Array else []
	var members := _settlement_member_ids(settlement)
	var candidate := _lowest_unlisted_player(players, members)
	if candidate > 0:
		return {"player": candidate}
	if players.size() <= 1:
		var registered: Dictionary = core.players_register("Builder")
		if not bool(registered.get("ok", false)):
			return {
				"player": -1,
				"register": true,
				"error_code": str(registered.get("error_code", "player.invalid_name")),
				"message": str(registered.get("error", "")),
			}
		listed = core.players_list()
		players_value = listed.get("players", [])
		players = players_value if players_value is Array else []
		candidate = _lowest_unlisted_player(players, members)
		if candidate > 0:
			return {"player": candidate}
	return {"player": -1, "error_code": "settlement.no_eligible"}

## Shift+I: invite the lowest registered non-member as `member`. Only the
## dashboard + a selected owned record reach here. The selected payload's
## `membership_revision` is re-read on every call; `expected_revision` is an
## optional test seam (-1 reads the payload) for a deterministic stale check.
## Success refreshes the list/detail in place and prints a stable marker;
## rejections leave the store and local selection untouched.
func _invite_selected_member(expected_revision := -1) -> Dictionary:
	var settlement := _selected_settlement()
	var id := int(settlement.get("id", -1))
	if settlement.is_empty() or id < 0:
		return {"ok": false, "status": "rejected", "error_code": "settlement.unknown"}
	if not bool(settlement.get("owned", false)):
		_set_modal(i18n.t("base.ui.dashboard.settlement_members.unowned_action", {
			"id": i18n.format_int(id),
		}), true)
		_update_hud()
		print("DASHBOARD_INVITE status=rejected code=settlement.unowned")
		return {"ok": false, "status": "rejected", "error_code": "settlement.unowned", "id": id}
	var candidate := _invite_candidate(settlement)
	var player := int(candidate.get("player", -1))
	if player <= 0:
		var code := str(candidate.get("error_code", "settlement.no_eligible"))
		if bool(candidate.get("register", false)):
			_set_modal(i18n.t("base.ui.dashboard.settlement_members.register_failed", {
				"code": code,
				"message": str(candidate.get("message", "")),
			}), true)
		else:
			_set_modal(i18n.t("base.ui.dashboard.settlement_members.no_eligible"), true)
		_update_hud()
		print("DASHBOARD_INVITE status=rejected code=%s" % code)
		return {"ok": false, "status": "rejected", "error_code": code, "id": id}
	_refresh_settlement_player_names()
	var revision := int(settlement.get("membership_revision", 0))
	if expected_revision >= 0:
		revision = expected_revision
	var result: Dictionary = core.settlement_invite(id, player, "member", revision)
	if not bool(result.get("ok", false)):
		var code := str(result.get("error_code", "unknown"))
		_set_modal(i18n.t("base.ui.dashboard.settlement_members.failed", {
			"code": code,
			"message": str(result.get("error", "")),
		}), true)
		_update_hud()
		print("DASHBOARD_INVITE status=rejected code=%s" % code)
		return {
			"ok": false,
			"status": "rejected",
			"error_code": code,
			"error": str(result.get("error", "")),
			"id": id,
			"player": player,
		}
	var updated: Dictionary = result.get("settlement", {})
	var revision_after := int(updated.get("membership_revision", revision + 1))
	var player_name := _settlement_player_name(player)
	_set_modal(i18n.t(
		"base.ui.dashboard.settlement_members.invite_success_named" if not player_name.is_empty() else "base.ui.dashboard.settlement_members.invite_success",
		{
			"player": i18n.format_int(player),
			"name": player_name,
			"role": "member",
			"revision": i18n.format_int(revision_after),
		}
	), false)
	dashboard_refresh_accum = 0.0
	_update_dashboard()
	_update_hud()
	print("DASHBOARD_INVITE status=ok id=%d player=%d name=%s role=member revision=%d->%d" % [
		id,
		player,
		_settlement_marker_name(player),
		revision,
		revision_after,
	])
	return {
		"ok": true,
		"status": "ok",
		"id": id,
		"player": player,
		"role": "member",
		"revision_before": revision,
		"revision_after": revision_after,
	}

## Shift+M: cycle the lowest-id non-owner member through
## `member -> builder -> manager -> member` with `settlement_set_role`.
## Owner protection keeps the owner out of the candidate set, and core rejects
## a stale revision or an owner target as a second line of defence.
func _cycle_selected_member_role(expected_revision := -1) -> Dictionary:
	var settlement := _selected_settlement()
	var id := int(settlement.get("id", -1))
	if settlement.is_empty() or id < 0:
		return {"ok": false, "status": "rejected", "error_code": "settlement.unknown"}
	if not bool(settlement.get("owned", false)):
		_set_modal(i18n.t("base.ui.dashboard.settlement_members.unowned_action", {
			"id": i18n.format_int(id),
		}), true)
		_update_hud()
		print("DASHBOARD_ROLE status=rejected code=settlement.unowned")
		return {"ok": false, "status": "rejected", "error_code": "settlement.unowned", "id": id}
	var player := _lowest_non_owner_member_id(settlement)
	if player <= 0:
		_set_modal(i18n.t("base.ui.dashboard.settlement_members.no_member", {
			"id": i18n.format_int(id),
		}), true)
		_update_hud()
		print("DASHBOARD_ROLE status=rejected code=settlement.no_member")
		return {"ok": false, "status": "rejected", "error_code": "settlement.no_member", "id": id}
	_refresh_settlement_player_names()
	var role := _next_settlement_role(_settlement_member_role(settlement, player))
	var revision := int(settlement.get("membership_revision", 0))
	if expected_revision >= 0:
		revision = expected_revision
	var result: Dictionary = core.settlement_set_role(id, player, role, revision)
	if not bool(result.get("ok", false)):
		var code := str(result.get("error_code", "unknown"))
		_set_modal(i18n.t("base.ui.dashboard.settlement_members.failed", {
			"code": code,
			"message": str(result.get("error", "")),
		}), true)
		_update_hud()
		print("DASHBOARD_ROLE status=rejected code=%s" % code)
		return {
			"ok": false,
			"status": "rejected",
			"error_code": code,
			"error": str(result.get("error", "")),
			"id": id,
			"player": player,
		}
	var updated: Dictionary = result.get("settlement", {})
	var revision_after := int(updated.get("membership_revision", revision + 1))
	var player_name := _settlement_player_name(player)
	_set_modal(i18n.t(
		"base.ui.dashboard.settlement_members.role_success_named" if not player_name.is_empty() else "base.ui.dashboard.settlement_members.role_success",
		{
			"player": i18n.format_int(player),
			"name": player_name,
			"role": role,
			"revision": i18n.format_int(revision_after),
		}
	), false)
	dashboard_refresh_accum = 0.0
	_update_dashboard()
	_update_hud()
	print("DASHBOARD_ROLE status=ok id=%d player=%d name=%s role=%s revision=%d->%d" % [
		id,
		player,
		_settlement_marker_name(player),
		role,
		revision,
		revision_after,
	])
	return {
		"ok": true,
		"status": "ok",
		"id": id,
		"player": player,
		"role": role,
		"revision_before": revision,
		"revision_after": revision_after,
	}

## Shift+Delete: two-press removal of the lowest-id non-owner member. The first
## press only arms the settlement id; any other key, a selection change, or a
## dashboard toggle clears it. `expected_revision` is an optional test seam
## (-1 reads the payload) for a deterministic stale-revision rejection.
func _remove_selected_member(expected_revision := -1) -> Dictionary:
	var settlement := _selected_settlement()
	var id := int(settlement.get("id", -1))
	if settlement.is_empty() or id < 0:
		_settlement_remove_disarm()
		return {"ok": false, "status": "rejected", "error_code": "settlement.unknown"}
	if not bool(settlement.get("owned", false)):
		_settlement_remove_disarm()
		_set_modal(i18n.t("base.ui.dashboard.settlement_members.unowned_action", {
			"id": i18n.format_int(id),
		}), true)
		_update_hud()
		print("DASHBOARD_REMOVE status=rejected code=settlement.unowned")
		return {"ok": false, "status": "rejected", "error_code": "settlement.unowned", "id": id}
	var player := _lowest_non_owner_member_id(settlement)
	if player <= 0:
		_settlement_remove_disarm()
		_set_modal(i18n.t("base.ui.dashboard.settlement_members.no_member", {
			"id": i18n.format_int(id),
		}), true)
		_update_hud()
		print("DASHBOARD_REMOVE status=rejected code=settlement.no_member")
		return {"ok": false, "status": "rejected", "error_code": "settlement.no_member", "id": id}
	_refresh_settlement_player_names()
	if settlement_remove_armed_id != id:
		settlement_remove_armed_id = id
		var armed_name := _settlement_player_name(player)
		_set_modal(i18n.t(
			"base.ui.dashboard.settlement_members.remove_armed_named" if not armed_name.is_empty() else "base.ui.dashboard.settlement_members.remove_armed",
			{
				"player": i18n.format_int(player),
				"name": armed_name,
			}
		), false)
		_update_hud()
		return {"ok": false, "armed": true, "id": id, "player": player}
	settlement_remove_armed_id = -1
	var revision := int(settlement.get("membership_revision", 0))
	if expected_revision >= 0:
		revision = expected_revision
	var result: Dictionary = core.settlement_remove_member(id, player, revision)
	if not bool(result.get("ok", false)):
		var code := str(result.get("error_code", "unknown"))
		_set_modal(i18n.t("base.ui.dashboard.settlement_members.failed", {
			"code": code,
			"message": str(result.get("error", "")),
		}), true)
		_update_hud()
		print("DASHBOARD_REMOVE status=rejected code=%s" % code)
		return {
			"ok": false,
			"status": "rejected",
			"error_code": code,
			"error": str(result.get("error", "")),
			"id": id,
			"player": player,
		}
	var updated: Dictionary = result.get("settlement", {})
	var revision_after := int(updated.get("membership_revision", revision + 1))
	var removed_name := _settlement_player_name(player)
	_set_modal(i18n.t(
		"base.ui.dashboard.settlement_members.remove_success_named" if not removed_name.is_empty() else "base.ui.dashboard.settlement_members.remove_success",
		{
			"player": i18n.format_int(player),
			"name": removed_name,
			"revision": i18n.format_int(revision_after),
		}
	), false)
	dashboard_refresh_accum = 0.0
	_update_dashboard()
	_update_hud()
	print("DASHBOARD_REMOVE status=ok id=%d player=%d name=%s revision=%d->%d" % [
		id,
		player,
		_settlement_marker_name(player),
		revision,
		revision_after,
	])
	return {
		"ok": true,
		"status": "ok",
		"id": id,
		"player": player,
		"revision_before": revision,
		"revision_after": revision_after,
	}

## Drop a pending Shift+Delete arm without a bridge call.
func _settlement_remove_disarm() -> void:
	settlement_remove_armed_id = -1

## Next settlement tax step. The store accepts 0..=100; out-of-range input is
## clamped into that window first, and 100 wraps to 0 so the control never
## sends an invalid rate. Pure so the smoke can pin the whole cycle.
func _next_settlement_tax(current: int) -> int:
	var clamped := clampi(current, 0, 100)
	if clamped >= 100:
		return 0
	return clamped + 5

## Shift+T: step the selected settlement's tax by 5% through the bridge.
## Only the Settlements section writes here. The key is gated by the dashboard
## and a valid selection; an unowned record is rejected locally without a
## bridge call or a store mutation. Success refreshes the list/detail in place
## (same selected id) and reports the returned rate and store checksum.
func _cycle_selected_settlement_tax() -> bool:
	var settlement := _selected_settlement()
	if settlement.is_empty():
		return false
	if not bool(settlement.get("owned", false)):
		_set_modal(i18n.t("base.ui.dashboard.settlement_tax.unowned"), true)
		_update_hud()
		return false
	var id := int(settlement.get("id", -1))
	if id < 0:
		return false
	var next_rate := _next_settlement_tax(int(settlement.get("tax_rate", 0)))
	var result: Dictionary = core.settlement_set_tax(id, next_rate)
	if not bool(result.get("ok", false)):
		_set_modal(i18n.t("base.ui.dashboard.settlement_tax.failed", {
			"code": str(result.get("error_code", "unknown")),
			"message": str(result.get("error", "")),
		}), true)
		_update_hud()
		return false
	var updated: Dictionary = result.get("settlement", {})
	var rate := int(updated.get("tax_rate", next_rate))
	_set_modal(i18n.t("base.ui.dashboard.settlement_tax.success", {
		"rate": i18n.format_int(rate),
		"checksum": str(result.get("checksum", "")),
	}), false)
	dashboard_refresh_accum = 0.0
	_update_dashboard()
	_update_hud()
	return true

## Shift+C: claim the selected unowned settlement as the local developer
## player. Only the Settlements section writes here. The key is gated by the
## dashboard and a valid selection. An owned record is rejected locally with
## the localized owner line and no bridge call; an unowned record registers the
## cached "Mayor" player on first use, then calls `settlement_claim` with the
## record's `membership_revision`. Success refreshes the list/detail in place
## (same selected id) and reports the claimed id, player id, and checksum.
func _claim_selected_settlement() -> bool:
	var settlement := _selected_settlement()
	if settlement.is_empty():
		return false
	var id := int(settlement.get("id", -1))
	if id < 0:
		return false
	if bool(settlement.get("owned", false)):
		var owner_value = settlement.get("owner_id", null)
		var owner_id := int(owner_value) if owner_value != null else -1
		_set_modal(i18n.t("base.ui.dashboard.settlement_claim.already_owned", {
			"id": i18n.format_int(id),
			"player": (i18n.format_int(owner_id) if owner_id > 0 else i18n.NOT_AVAILABLE),
		}), true)
		_update_hud()
		return false
	var player_id := _mayor_player_id()
	if player_id <= 0:
		return false
	var revision := int(settlement.get("membership_revision", 0))
	var result: Dictionary = core.settlement_claim(id, player_id, revision)
	if not bool(result.get("ok", false)):
		_set_modal(i18n.t("base.ui.dashboard.settlement_claim.failed", {
			"code": str(result.get("error_code", "unknown")),
			"message": str(result.get("error", "")),
		}), true)
		_update_hud()
		return false
	var updated: Dictionary = result.get("settlement", {})
	var claimed_value = updated.get("owner_id", player_id)
	var claimed_id := int(claimed_value) if claimed_value != null else player_id
	_set_modal(i18n.t("base.ui.dashboard.settlement_claim.success", {
		"id": i18n.format_int(id),
		"player": i18n.format_int(claimed_id),
		"checksum": str(result.get("checksum", "")),
	}), false)
	dashboard_refresh_accum = 0.0
	_update_dashboard()
	_update_hud()
	return true

## Shift+Y: transfer the selected owned settlement to a deterministic local
## recipient. Only the Settlements section writes here. The key is gated by
## the dashboard and a valid selection. The local roster ensures "Mayor" is
## registered, then uses the lowest registered id that is not the current
## owner; when no other id exists it registers "Builder" once and retries.
## The record's current membership revision is sent as the optimistic check.
## Success refreshes the list/detail in place (same selected id) and reports
## the old owner, new owner, and revision. A bridge failure shows the stable
## code and leaves the selection, dashboard text, and store untouched.
## Returns the bridge-shaped result so the smoke can call it without a key.
func _transfer_selected_settlement() -> Dictionary:
	var settlement := _selected_settlement()
	if settlement.is_empty():
		return {"ok": false, "error_code": "settlement.unknown", "error": ""}
	var id := int(settlement.get("id", -1))
	if id < 0:
		return {"ok": false, "error_code": "settlement.unknown", "error": ""}
	if not bool(settlement.get("owned", false)):
		_set_modal(i18n.t("base.ui.dashboard.settlement_transfer.unowned", {
			"id": i18n.format_int(id),
		}), true)
		_update_hud()
		return {"ok": false, "error_code": "settlement.unowned", "error": "", "id": id}
	var owner_value = settlement.get("owner_id", null)
	var owner_id := int(owner_value) if owner_value != null else -1
	var mayor := _mayor_player_id()
	if mayor <= 0:
		return {"ok": false, "error_code": "player.invalid_id", "error": "", "id": id}
	var recipient := _transfer_recipient(owner_id)
	if recipient <= 0:
		_set_modal(i18n.t("base.ui.dashboard.settlement_transfer.no_recipient", {
			"id": i18n.format_int(id),
		}), true)
		_update_hud()
		return {"ok": false, "error_code": "settlement.no_recipient", "error": "", "id": id}
	var revision := int(settlement.get("membership_revision", 0))
	var result: Dictionary = core.settlement_transfer(id, recipient, revision)
	if not bool(result.get("ok", false)):
		_set_modal(i18n.t("base.ui.dashboard.settlement_transfer.failed", {
			"code": str(result.get("error_code", "unknown")),
			"message": str(result.get("error", "")),
		}), true)
		_update_hud()
		return result
	var updated: Dictionary = result.get("settlement", {})
	var owner_after_value = updated.get("owner_id", recipient)
	var owner_after := int(owner_after_value) if owner_after_value != null else recipient
	var revision_after := int(updated.get("membership_revision", revision + 1))
	_set_modal(i18n.t("base.ui.dashboard.settlement_transfer.success", {
		"id": i18n.format_int(id),
		"from": i18n.format_int(owner_id),
		"to": i18n.format_int(owner_after),
		"revision": i18n.format_int(revision_after),
	}), false)
	dashboard_refresh_accum = 0.0
	_update_dashboard()
	_update_hud()
	result["id"] = id
	result["from"] = owner_id
	result["to"] = owner_after
	result["revision"] = revision_after
	return result

## Shift+X: two-press release of the selected owned settlement. The first
## press only arms the id; the second calls the local bridge force-release.
## Unowned or unavailable records reject locally without a bridge call.
func _release_selected_settlement() -> Dictionary:
	var settlement := _selected_settlement()
	if settlement.is_empty():
		_set_modal(i18n.t("base.ui.dashboard.settlement_release.unavailable", {
			"id": i18n.format_int(selected_settlement_id),
		}), true)
		_update_hud()
		return {"ok": false, "error_code": "settlement.unknown", "error": ""}
	var id := int(settlement.get("id", -1))
	if id < 0:
		_set_modal(i18n.t("base.ui.dashboard.settlement_release.unavailable", {
			"id": i18n.format_int(selected_settlement_id),
		}), true)
		_update_hud()
		return {"ok": false, "error_code": "settlement.unknown", "error": ""}
	if not bool(settlement.get("owned", false)):
		settlement_release_armed_id = -1
		_set_modal(i18n.t("base.ui.dashboard.settlement_release.unowned", {
			"id": i18n.format_int(id),
		}), true)
		_update_hud()
		return {"ok": false, "error_code": "settlement.unowned", "error": "", "id": id}
	if settlement_release_armed_id != id:
		settlement_release_armed_id = id
		_set_modal(i18n.t("base.ui.dashboard.settlement_release.armed", {
			"id": i18n.format_int(id),
		}), false)
		_update_hud()
		return {"ok": false, "armed": true, "id": id}
	settlement_release_armed_id = -1
	var owner_value = settlement.get("owner_id", null)
	var owner_before := int(owner_value) if owner_value != null else -1
	var revision := int(settlement.get("membership_revision", 0))
	var result: Dictionary = core.settlement_release(id, revision)
	if not bool(result.get("ok", false)):
		_set_modal(i18n.t("base.ui.dashboard.settlement_release.failed", {
			"code": str(result.get("error_code", "unknown")),
			"message": str(result.get("error", "")),
		}), true)
		_update_hud()
		return result
	var updated: Dictionary = result.get("settlement", {})
	var revision_after := int(updated.get("membership_revision", revision + 1))
	_set_modal(i18n.t("base.ui.dashboard.settlement_release.success", {
		"id": i18n.format_int(id),
		"revision": i18n.format_int(revision_after),
	}), false)
	dashboard_refresh_accum = 0.0
	_update_dashboard()
	_update_hud()
	result["id"] = id
	result["owner_before"] = owner_before
	result["revision"] = revision_after
	return result

## Shift+R: open the rename overlay for the selected owned settlement. The
## panel is already built in `_setup_ui`; this only fills it from the current
## record. An unowned or missing selection returns false without a bridge call.
func _open_settlement_rename() -> bool:
	var settlement := _selected_settlement()
	if settlement.is_empty() or not bool(settlement.get("owned", false)):
		return false
	var id := int(settlement.get("id", -1))
	if id < 0 or settlement_rename_panel == null or settlement_rename_input == null:
		return false
	settlement_rename_target_id = id
	settlement_rename_visible = true
	settlement_rename_panel.visible = true
	if settlement_rename_title != null:
		settlement_rename_title.text = i18n.t(
			"base.ui.dashboard.settlement_rename.title",
			{"name": str(settlement.get("name", ""))}
		)
	if settlement_rename_hint != null:
		settlement_rename_hint.text = i18n.t("base.ui.dashboard.settlement_rename.hint")
	settlement_rename_input.text = str(settlement.get("name", ""))
	settlement_rename_input.grab_focus()
	settlement_rename_input.select_all()
	return true

## Hide the rename overlay and drop its target. Never touches the bridge.
func _cancel_settlement_rename() -> void:
	settlement_rename_visible = false
	settlement_rename_target_id = -1
	if settlement_rename_panel != null:
		settlement_rename_panel.visible = false
	if settlement_rename_input != null:
		settlement_rename_input.release_focus()
		settlement_rename_input.text = ""

## Enter in the rename overlay. Empty and unchanged names reject locally with
## a localized line and no bridge call. The real commit sends the trimmed name
## and the record's membership revision as the optimistic check. Success keeps
## the same selection, refreshes the list/detail in place, and prints the
## deterministic smoke marker; a bridge rejection leaves the overlay open and
## the store untouched. `expected_revision` is an optional test seam (-1 reads
## the selected record) so the smoke can pin a stale revision deterministically.
func _commit_settlement_rename(expected_revision := -1) -> Dictionary:
	if not settlement_rename_visible:
		return {"ok": false, "status": "rejected", "error_code": "settlement.rename_closed"}
	var settlement := _selected_settlement()
	var id := int(settlement.get("id", -1))
	if settlement.is_empty() or id < 0 or id != settlement_rename_target_id:
		_cancel_settlement_rename()
		return {"ok": false, "status": "rejected", "error_code": "settlement.unknown"}
	var current_name := str(settlement.get("name", ""))
	var name := ""
	if settlement_rename_input != null:
		name = settlement_rename_input.text.strip_edges()
	var revision := int(settlement.get("membership_revision", 0))
	if expected_revision >= 0:
		revision = expected_revision
	if name == "":
		_set_modal(i18n.t("base.ui.dashboard.settlement_rename.empty"), true)
		print("DASHBOARD_RENAME status=rejected code=settlement.name_empty")
		return {
			"ok": false,
			"status": "rejected",
			"error_code": "settlement.name_empty",
			"id": id,
		}
	if name == current_name:
		_set_modal(i18n.t("base.ui.dashboard.settlement_rename.unchanged"), true)
		print("DASHBOARD_RENAME status=rejected code=settlement.name_unchanged")
		return {
			"ok": false,
			"status": "rejected",
			"error_code": "settlement.name_unchanged",
			"id": id,
		}
	var result: Dictionary = core.settlement_rename(id, name, revision)
	if not bool(result.get("ok", false)):
		var code := str(result.get("error_code", "unknown"))
		_set_modal(i18n.t("base.ui.dashboard.settlement_rename.rejected", {
			"code": code,
			"message": str(result.get("error", "")),
		}), true)
		print("DASHBOARD_RENAME status=rejected code=%s" % code)
		return {
			"ok": false,
			"status": "rejected",
			"error_code": code,
			"error": str(result.get("error", "")),
			"id": id,
		}
	var updated: Dictionary = result.get("settlement", {})
	var revision_after := int(updated.get("membership_revision", revision + 1))
	var checksum := str(result.get("checksum", ""))
	_cancel_settlement_rename()
	_set_modal(i18n.t("base.ui.dashboard.settlement_rename.success", {
		"id": i18n.format_int(id),
		"revision": i18n.format_int(revision_after),
		"checksum": checksum,
	}), false)
	dashboard_refresh_accum = 0.0
	_update_dashboard()
	_update_hud()
	print("DASHBOARD_RENAME status=ok id=%d revision=%d->%d checksum=%s" % [
		id,
		revision,
		revision_after,
		checksum,
	])
	return {
		"ok": true,
		"status": "ok",
		"id": id,
		"name": str(updated.get("name", name)),
		"revision_before": revision,
		"revision_after": revision_after,
		"checksum": checksum,
	}

func _on_settlement_rename_submitted(_text: String) -> void:
	_commit_settlement_rename()

## Esc inside the focused LineEdit cancels the overlay here and consumes the
## event, so it can never reach the dashboard-close branch.
func _on_settlement_rename_gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo \
		and event.physical_keycode == KEY_ESCAPE:
		settlement_rename_input.accept_event()
		_cancel_settlement_rename()

## Lowest registered local player id that is not `owner_id`. The roster
## registers "Mayor" first and "Builder" only when no other id exists yet.
func _transfer_recipient(owner_id: int) -> int:
	if _mayor_player_id() <= 0:
		return -1
	var recipient := _lowest_other_player(owner_id)
	if recipient > 0:
		return recipient
	var registered: Dictionary = core.players_register("Builder")
	if not bool(registered.get("ok", false)):
		return -1
	return _lowest_other_player(owner_id)

## Lowest positive registered id different from `owner_id`; -1 when the
## registry cannot be read or has no other player.
func _lowest_other_player(owner_id: int) -> int:
	var listed: Dictionary = core.players_list()
	if not bool(listed.get("ok", false)):
		return -1
	var players_value = listed.get("players", [])
	var players: Array = players_value if players_value is Array else []
	var lowest := -1
	for entry in players:
		if entry is Dictionary:
			var candidate := int(entry.get("id", -1))
			if candidate > 0 and candidate != owner_id and (lowest < 0 or candidate < lowest):
				lowest = candidate
	return lowest

## Register the local developer player once and cache the stable bridge id.
## A failed registration shows the localized code/message and leaves the cache
## unset so the next attempt retries.
func _mayor_player_id() -> int:
	if mayor_player_id > 0:
		return mayor_player_id
	var result: Dictionary = core.players_register("Mayor")
	if not bool(result.get("ok", false)):
		_set_modal(i18n.t("base.ui.dashboard.settlement_claim.register_failed", {
			"code": str(result.get("error_code", "unknown")),
			"message": str(result.get("error", "")),
		}), true)
		_update_hud()
		return -1
	var player: Dictionary = result.get("player", {})
	var id := int(player.get("id", -1))
	if id <= 0:
		_set_modal(i18n.t("base.ui.dashboard.settlement_claim.register_failed", {
			"code": "player.invalid_id",
			"message": "",
		}), true)
		_update_hud()
		return -1
	mayor_player_id = id
	return id

## Read an `[x, z]` pair from a plain or packed array; NAN when malformed.
## A detail-only helper: it never converts missing values into a fake zero.
func _xz_from_pair(value) -> Vector2:
	if not (value is Array or value is PackedInt32Array or value is PackedFloat32Array):
		return Vector2(NAN, NAN)
	if value.size() < 2:
		return Vector2(NAN, NAN)
	return Vector2(float(value[0]), float(value[1]))

func _policies_section(state: Dictionary) -> String:
	var section := "[b]%s[/b]\n" % i18n.t("base.ui.dashboard.section.policies")
	if not bool(state.get("ok", false)):
		section += i18n.t("base.ui.dashboard.body.policies_unavailable") + "\n"
		return section
	var policies_value = state.get("policies", [])
	var policies: Array = policies_value if policies_value is Array else []
	section += i18n.t("base.ui.dashboard.body.policies_count", {
		"count": i18n.format_int(policies.size()),
	}) + "\n"
	var policy := _containing_policy(policies, _district_center_xz())
	if policy.is_empty():
		section += i18n.t("base.ui.dashboard.body.policy_none") + "\n"
		return section
	section += i18n.t("base.ui.dashboard.body.policy", {
		"name": str(policy.get("name", "")),
		"tax": i18n.format_float(float(policy.get("tax_multiplier", 0.0)), 2),
		"funding": i18n.format_float(float(policy.get("service_funding", 0.0)), 2),
	}) + "\n"
	section += i18n.t(
		"base.ui.dashboard.body.policy_construction_allowed" if bool(policy.get("construction_allowed", false)) else "base.ui.dashboard.body.policy_construction_blocked"
	) + "\n"
	var allowlist_count := _policy_allowlist_count(policy.get("blueprint_allowlist", null))
	section += i18n.t("base.ui.dashboard.body.policy_allowlist", {
		"count": i18n.format_int(allowlist_count) if allowlist_count > 0 else i18n.NOT_AVAILABLE,
	}) + "\n"
	return section

## Smallest-id policy covering the dashboard district centre, or an error.
## `no_policy` is a local target state, never a bridge error code.
func _policy_edit_target(seed: int) -> Dictionary:
	var state: Dictionary = core.district_policies_state(seed)
	if not bool(state.get("ok", false)):
		return {"ok": false, "error_code": _policy_error_code(state)}
	var policy := _containing_policy(_policy_array(state), _district_center_xz())
	if policy.is_empty():
		return {"ok": false, "error_code": "no_policy"}
	return {"ok": true, "policy": policy}

## Resolve the editable policy and report a missing/failed target once.
func _policy_target_or_report(seed: int) -> Dictionary:
	var target := _policy_edit_target(seed)
	if bool(target.get("ok", false)):
		return target
	var code := str(target.get("error_code", "failed"))
	if code == "no_policy":
		_set_modal(i18n.t("base.ui.policies.no_target"), true)
	else:
		_set_modal(i18n.t("base.ui.policies.failed", {"code": code}), true)
	return target

## Create the deterministic default policy at the district centre: radius 64 m,
## tax 1.0, funding 1.0, construction allowed, empty allowlist, named
## `District {n}` for n = live count + 1. The store assigns the id.
func _policy_create_default(seed: int = SEED) -> Dictionary:
	var state: Dictionary = core.district_policies_state(seed)
	if not bool(state.get("ok", false)):
		return _policy_failure(_policy_error_code(state))
	var index := _policy_array(state).size() + 1
	var center: Vector2 = _district_center_xz()
	var result: Dictionary = core.district_policy_create(
		seed,
		"District %d" % index,
		center.x,
		center.y,
		POLICY_DEFAULT_RADIUS_M,
		POLICY_DEFAULT_TAX,
		POLICY_DEFAULT_FUNDING,
		true,
		PackedStringArray()
	)
	if bool(result.get("ok", false)):
		var policy: Dictionary = result.get("policy", {})
		_set_modal(i18n.t("base.ui.policies.created", {
			"id": i18n.format_int(int(policy.get("id", 0))),
			"name": str(policy.get("name", "")),
		}), false)
		_policy_refresh_dashboard()
	else:
		_policy_failure(_policy_error_code(result))
	return result

## Remove the containing policy by id.
func _policy_remove_selected(seed: int = SEED) -> Dictionary:
	var target := _policy_target_or_report(seed)
	if not bool(target.get("ok", false)):
		return target
	var policy: Dictionary = target.get("policy", {})
	var id := int(policy.get("id", 0))
	if id <= 0:
		return _policy_failure("invalid_record")
	var result: Dictionary = core.district_policy_remove(seed, id)
	if bool(result.get("ok", false)):
		_set_modal(i18n.t("base.ui.policies.removed", {
			"id": i18n.format_int(id),
		}), false)
		_policy_refresh_dashboard()
	else:
		_policy_failure(_policy_error_code(result))
	return result

## Flip `construction_allowed` on the containing policy.
func _policy_toggle_construction(seed: int = SEED) -> Dictionary:
	var target := _policy_target_or_report(seed)
	if not bool(target.get("ok", false)):
		return target
	var policy: Dictionary = target.get("policy", {})
	var current = policy.get("construction_allowed", null)
	if not (current is bool):
		return _policy_failure("invalid_record")
	return _policy_apply_update(seed, policy, {"construction_allowed": not bool(current)})

func _policy_adjust_tax(delta: float, seed: int = SEED) -> Dictionary:
	return _policy_adjust_field(seed, "tax_multiplier", delta, POLICY_MIN_TAX, POLICY_MAX_TAX)

func _policy_adjust_funding(delta: float, seed: int = SEED) -> Dictionary:
	return _policy_adjust_field(seed, "service_funding", delta, 0.0, POLICY_MAX_FUNDING)

## Step one numeric field by `delta`, clamp to the bridge bounds, and send the
## complete record. A step that clamps back to the current value sends nothing.
func _policy_adjust_field(
	seed: int, field: String, delta: float, minimum: float, maximum: float
) -> Dictionary:
	var target := _policy_target_or_report(seed)
	if not bool(target.get("ok", false)):
		return target
	var policy: Dictionary = target.get("policy", {})
	var value = policy.get(field, null)
	if not _policy_is_number(value):
		return _policy_failure("invalid_record")
	var current := float(value)
	var next := clampf(snappedf(current + delta, POLICY_STEP_SNAP), minimum, maximum)
	if is_equal_approx(next, current):
		return {"ok": true, "unchanged": true, "policy": policy}
	return _policy_apply_update(seed, policy, {field: next})

## Send the full record through `district_policy_update`. Fields not named in
## `overrides` come from the state payload unchanged; a missing or mistyped
## field rejects locally as `invalid_record` instead of inventing a value.
func _policy_apply_update(seed: int, policy: Dictionary, overrides: Dictionary) -> Dictionary:
	var request := _policy_update_request(policy, overrides)
	if not bool(request.get("ok", false)):
		return _policy_failure(str(request.get("error_code", "invalid_record")))
	var values: Dictionary = request["request"]
	var result: Dictionary = core.district_policy_update(
		seed,
		int(values["id"]),
		str(values["name"]),
		float(values["center_x"]),
		float(values["center_z"]),
		float(values["radius_m"]),
		float(values["tax_multiplier"]),
		float(values["service_funding"]),
		bool(values["construction_allowed"]),
		values["blueprint_allowlist"]
	)
	if bool(result.get("ok", false)):
		_set_modal(i18n.t("base.ui.policies.updated", {
			"id": i18n.format_int(int(values["id"])),
		}), false)
		_policy_refresh_dashboard()
	else:
		_policy_failure(_policy_error_code(result))
	return result

## Build the exact update request from the state record plus explicit
## overrides. Every required field must exist with the expected type; the
## dashboard never substitutes a default for a missing field.
func _policy_update_request(policy: Dictionary, overrides: Dictionary) -> Dictionary:
	var center := _policy_center(policy.get("center", null))
	var allowlist = policy.get("blueprint_allowlist", null)
	var id := int(policy.get("id", 0))
	var policy_name = policy.get("name", null)
	var radius = policy.get("radius_m", null)
	var tax = policy.get("tax_multiplier", null)
	var funding = policy.get("service_funding", null)
	var construction = policy.get("construction_allowed", null)
	var valid := id > 0 and policy_name is String \
		and is_finite(center.x) and is_finite(center.y) \
		and _policy_is_number(radius) and _policy_is_number(tax) \
		and _policy_is_number(funding) and construction is bool \
		and (allowlist is Array or allowlist is PackedStringArray)
	if not valid:
		return {"ok": false, "error_code": "invalid_record"}
	return {"ok": true, "request": {
		"id": id,
		"name": policy_name,
		"center_x": center.x,
		"center_z": center.y,
		"radius_m": float(radius),
		"tax_multiplier": float(overrides.get("tax_multiplier", tax)),
		"service_funding": float(overrides.get("service_funding", funding)),
		"construction_allowed": bool(overrides.get("construction_allowed", construction)),
		"blueprint_allowlist": _policy_allowlist_copy(allowlist),
	}}

## Copy the allowlist without changing entries or order.
func _policy_allowlist_copy(value) -> PackedStringArray:
	var copy := PackedStringArray()
	if value is PackedStringArray:
		for entry in value:
			copy.append(entry)
	elif value is Array:
		for entry in value:
			copy.append(str(entry))
	return copy

func _policy_is_number(value) -> bool:
	return value is int or value is float

func _policy_array(state: Dictionary) -> Array:
	var value = state.get("policies", [])
	return value if value is Array else []

func _policy_error_code(result: Dictionary) -> String:
	var code := str(result.get("error_code", ""))
	return code if not code.is_empty() else "failed"

func _policy_failure(code: String) -> Dictionary:
	_set_modal(i18n.t("base.ui.policies.failed", {"code": code}), true)
	return {"ok": false, "error_code": code}

func _policy_refresh_dashboard() -> void:
	dashboard_refresh_accum = 0.0
	if dashboard_visible:
		_update_dashboard()


# --- In-game district policy rates panel (docs/57 §5.3) --------------------

func _on_dashboard_policy_row_pressed() -> void:
	_open_district_policy_panel()


func _on_district_policy_panel_closed() -> void:
	if photo_mode != null and photo_mode.is_active():
		return
	if dashboard_visible and dashboard_policy_button != null:
		dashboard_policy_button.grab_focus()
	else:
		_ensure_focus_owner(_build_pad)


## Open the focused editor for the smallest-id policy containing the same
## district centre as the Policies section. Read-only projections are passed
## as a bound callable; every write stays behind the Confirm signal.
func _open_district_policy_panel() -> bool:
	if district_policy_panel == null or not dashboard_visible:
		return false
	if district_policy_panel.is_open():
		return true
	if photo_mode != null and photo_mode.is_active():
		return false
	var target := _policy_edit_target(SEED)
	var model := {
		"ok": bool(target.get("ok", false)),
		"error_code": str(target.get("error_code", "")),
	}
	if bool(target.get("ok", false)):
		var policy: Dictionary = target.get("policy", {})
		var id := int(policy.get("id", 0))
		var reference := _policy_service_upkeep_reference()
		var reference_ok := bool(reference.get("ok", false))
		var base_per_day := float(reference.get("base_per_day", -1.0)) if reference_ok else -1.0
		var month_days := float(reference.get("month_days", 30.0)) if reference_ok else 30.0
		model["policy_id"] = id
		model["policy_name"] = str(policy.get("name", ""))
		model["committed"] = _policy_editable_values(policy)
		model["projection_residents"] = POLICY_PROJECTION_RESIDENTS
		model["projection_jobs"] = POLICY_PROJECTION_JOBS
		model["preview"] = Callable(self, "_district_policy_preview").bind(
			id, base_per_day, month_days
		)
	return district_policy_panel.open_panel(model)


func _district_policy_preview(
	pending: Dictionary, id: int, service_base_per_day: float, month_days: float
) -> Dictionary:
	if core == null or id <= 0:
		return {}
	var zone: Dictionary = core.district_policy_zone_projection(
		SEED,
		id,
		int(pending.get("residential", 100)),
		int(pending.get("commercial", 100)),
		int(pending.get("industrial", 100)),
		POLICY_PROJECTION_RESIDENTS,
		POLICY_PROJECTION_JOBS
	)
	var funding: Dictionary = {"ok": false, "error_code": "unavailable"}
	if is_finite(service_base_per_day) and service_base_per_day >= 0.0:
		funding = core.district_policy_service_funding_projection(
			SEED,
			id,
			int(pending.get("funding", 100)),
			service_base_per_day
		)
	return {
		"zone": zone,
		"funding": funding,
		"month_days": month_days,
		"service_base_per_day": service_base_per_day,
	}


## Neutral civic-service upkeep per day from the dashboard's existing budget
## breakdown payload. Closed/unavailable treasury data returns ok=false so the
## panel shows the unavailable line instead of a fabricated base.
func _policy_service_upkeep_reference() -> Dictionary:
	if core == null:
		return {"ok": false}
	var budget: Dictionary = core.budget_breakdown(SEED)
	if not bool(budget.get("ok", false)) or not bool(budget.get("open", false)):
		return {"ok": false}
	var month_days := 30.0
	var period = budget.get("period", null)
	if period is Dictionary:
		var raw_days = (period as Dictionary).get("month_days", null)
		if _policy_is_number(raw_days) and is_finite(float(raw_days)) and float(raw_days) > 0.0:
			month_days = float(raw_days)
	for line in budget.get("lines", []):
		if not (line is Dictionary):
			continue
		var entry: Dictionary = line
		if str(entry.get("category", "")) != "service_funding":
			continue
		if not bool(entry.get("available", false)):
			continue
		var amount = entry.get("amount", null)
		if _policy_is_number(amount):
			return {
				"ok": true,
				"base_per_day": maxf(0.0, float(amount) / month_days),
				"month_days": month_days,
			}
	return {"ok": false}


## Stored whole-percentage view used by the dashboard row and the panel.
## Zone rates default to neutral 100% and are clamped by the bridge payload;
## service funding reads the bridge's stored percentage and preserves a
## legacy out-of-band multiplier so the panel can show and normalise it.
func _policy_zone_rates(policy: Dictionary) -> Dictionary:
	var rates := {"residential": 100, "commercial": 100, "industrial": 100}
	var raw = policy.get("zone_rates", null)
	if raw is Dictionary:
		for zone in ["residential", "commercial", "industrial"]:
			var value = (raw as Dictionary).get(zone, 100)
			if _policy_is_number(value):
				rates[zone] = clampi(
					int(round(float(value))),
					POLICY_MIN_ZONE_RATE,
					POLICY_MAX_ZONE_RATE
				)
	return rates


func _policy_editable_values(policy: Dictionary) -> Dictionary:
	var rates := _policy_zone_rates(policy)
	var funding := 100
	var percent = policy.get("service_funding_percent", null)
	if _policy_is_number(percent):
		funding = int(round(float(percent)))
	else:
		var multiplier = policy.get("service_funding", null)
		if _policy_is_number(multiplier):
			funding = int(round(float(multiplier) * 100.0))
	return {
		"residential": int(rates.get("residential", 100)),
		"commercial": int(rates.get("commercial", 100)),
		"industrial": int(rates.get("industrial", 100)),
		"funding": funding,
	}


func _refresh_dashboard_policy_row(policy_state: Dictionary) -> void:
	if dashboard_policy_button == null:
		return
	var title: String = i18n.t("base.ui.district_policy.row_title")
	var key_hint: String = i18n.t("base.ui.district_policy.row_key_hint")
	dashboard_policy_button.text = "%s · %s" % [title, key_hint]
	var summary := ""
	if not bool(policy_state.get("ok", false)):
		summary = i18n.t("base.ui.dashboard.body.policies_unavailable")
	else:
		var policy := _containing_policy(_policy_array(policy_state), _district_center_xz())
		if policy.is_empty():
			summary = i18n.t("base.ui.district_policy.row_unavailable")
		else:
			var values := _policy_editable_values(policy)
			summary = i18n.t("base.ui.district_policy.row_summary", {
				"residential": i18n.format_int(int(values.get("residential", 100))),
				"commercial": i18n.format_int(int(values.get("commercial", 100))),
				"industrial": i18n.format_int(int(values.get("industrial", 100))),
				"funding": i18n.format_int(int(values.get("funding", 100))),
			})
	if dashboard_policy_detail != null:
		dashboard_policy_detail.text = summary
		dashboard_policy_detail.accessibility_name = title.left(92)
		dashboard_policy_detail.accessibility_description = summary.left(92)
	dashboard_policy_button.accessibility_name = title.left(92)
	dashboard_policy_button.accessibility_description = ("%s · %s" % [summary, key_hint]).left(92)


## Apply only the pending rates/funding through the dedicated bridge setters.
## An unchanged request writes nothing and returns unchanged=true.
func _confirm_district_policy_changes(pending: Dictionary) -> Dictionary:
	var target := _policy_edit_target(SEED)
	if not bool(target.get("ok", false)):
		return {"ok": false, "error_code": str(target.get("error_code", "no_policy"))}
	var policy: Dictionary = target.get("policy", {})
	var id := int(policy.get("id", 0))
	if id <= 0:
		return {"ok": false, "error_code": "invalid_record"}
	var current := _policy_editable_values(policy)
	var requested := {
		"residential": clampi(
			int(pending.get("residential", 100)),
			POLICY_MIN_ZONE_RATE,
			POLICY_MAX_ZONE_RATE
		),
		"commercial": clampi(
			int(pending.get("commercial", 100)),
			POLICY_MIN_ZONE_RATE,
			POLICY_MAX_ZONE_RATE
		),
		"industrial": clampi(
			int(pending.get("industrial", 100)),
			POLICY_MIN_ZONE_RATE,
			POLICY_MAX_ZONE_RATE
		),
		"funding": clampi(
			int(pending.get("funding", 100)),
			POLICY_MIN_FUNDING_PERCENT,
			POLICY_MAX_FUNDING_PERCENT
		),
	}
	var rates_changed := int(requested["residential"]) != int(current["residential"]) \
		or int(requested["commercial"]) != int(current["commercial"]) \
		or int(requested["industrial"]) != int(current["industrial"])
	var funding_changed := int(requested["funding"]) != int(current["funding"])
	if not rates_changed and not funding_changed:
		return {"ok": true, "unchanged": true, "policy": policy}
	var latest: Dictionary = policy
	if rates_changed:
		var rates_result: Dictionary = core.district_policy_set_zone_tax_rates(
			SEED,
			id,
			int(requested["residential"]),
			int(requested["commercial"]),
			int(requested["industrial"])
		)
		if not bool(rates_result.get("ok", false)):
			return {"ok": false, "error_code": _policy_error_code(rates_result)}
		latest = rates_result.get("policy", latest)
	if funding_changed:
		var funding_result: Dictionary = core.district_policy_set_service_funding(
			SEED, id, int(requested["funding"])
		)
		if not bool(funding_result.get("ok", false)):
			if rates_changed:
				# Keep the failed confirm atomic from the dashboard's point of
				# view: restore the rates the first setter already replaced.
				core.district_policy_set_zone_tax_rates(
					SEED,
					id,
					int(current["residential"]),
					int(current["commercial"]),
					int(current["industrial"])
				)
			return {"ok": false, "error_code": _policy_error_code(funding_result)}
		latest = funding_result.get("policy", latest)
	return {
		"ok": true,
		"policy": latest,
		"rates_changed": rates_changed,
		"funding_changed": funding_changed,
		"values": requested,
	}


func _on_district_policy_confirm_requested(pending: Dictionary) -> void:
	var result := _confirm_district_policy_changes(pending)
	if bool(result.get("ok", false)):
		var unchanged := bool(result.get("unchanged", false))
		_set_modal(
			i18n.t(
				"base.ui.district_policy.no_changes" if unchanged
				else "base.ui.district_policy.confirmed"
			),
			false
		)
		dashboard_refresh_accum = 0.0
		if dashboard_visible:
			_update_dashboard()
		if district_policy_panel != null and district_policy_panel.is_open():
			if unchanged:
				district_policy_panel.close()
			else:
				district_policy_panel.notify_saved()
		return
	var code := str(result.get("error_code", "failed"))
	_set_modal(i18n.t("base.ui.policies.failed", {"code": code}), true)
	if district_policy_panel != null:
		district_policy_panel.show_error(i18n.t("base.ui.district_policy.failed", {"code": code}))

## Smallest-id policy whose inclusive XZ circle contains `point`.
func _containing_policy(policies: Array, point: Vector2) -> Dictionary:
	var best: Dictionary = {}
	for value in policies:
		if not (value is Dictionary):
			continue
		var policy: Dictionary = value
		var center := _policy_center(policy.get("center", null))
		var radius := float(policy.get("radius_m", 0.0))
		if not is_finite(center.x) or not is_finite(center.y):
			continue
		if not is_finite(radius) or radius < 0.0:
			continue
		if point.distance_to(center) > radius:
			continue
		var id := int(policy.get("id", 0))
		if best.is_empty() or id < int(best.get("id", 0)):
			best = policy
	return best

## Read an `[x, z]` centre from a plain or packed array; NAN when malformed.
func _policy_center(value) -> Vector2:
	if not (value is Array or value is PackedFloat32Array):
		return Vector2(NAN, NAN)
	if value.size() < 2:
		return Vector2(NAN, NAN)
	return Vector2(float(value[0]), float(value[1]))

## Allowlist length for a plain or packed string array.
func _policy_allowlist_count(value) -> int:
	if value is Array or value is PackedStringArray:
		return value.size()
	return 0

func _info_for_path(path: String) -> Dictionary:
	if path == "":
		return {}
	if blueprint_info_cache.has(path):
		return blueprint_info_cache[path]
	var info: Dictionary = core.world_blueprint_info(path)
	blueprint_info_cache[path] = info
	return info

## Package path a placement should render/query from.
##
## A world loaded with `world_load_with_library` can carry a bridge-only
## `resolved_blueprint_path` when the recorded package file is gone. The
## recorded `blueprint_path` stays authoritative for saves.
func _placement_blueprint_path(placement: Dictionary, fallback := "") -> String:
	var path := str(placement.get("blueprint_path", fallback))
	var resolved := str(placement.get("resolved_blueprint_path", ""))
	return resolved if resolved != "" else path

func _selected_placement() -> Dictionary:
	if selected_id < 0:
		return {}
	var state: Dictionary = core.world_placements()
	for placement in state.get("placements", []):
		if int(placement.get("id", -1)) == selected_id:
			return placement
	return {}

func _select_at_screen(screen: Vector2) -> bool:
	var id := _pick_placement_at(screen)
	if id < 0:
		var road_id := _pick_road_at_cell(_road_cell_at(screen))
		if road_id >= 0:
			return _select_road(road_id)
		_clear_selection()
		return false
	return _select_placement(id)


## Select one committed road for in-place surface tier edits (Alt+R). The
## selection box mirrors the segment like the building selection does.
func _select_road(id: int) -> bool:
	var road := _road_segment_by_id(id)
	if road.is_empty():
		_clear_selection()
		return false
	_clear_selection()
	road_selected_id = id
	var center: PackedFloat32Array = road.get("center", PackedFloat32Array())
	var length := float(road.get("length_m", 0))
	var width := float(road.get("width_m", 8))
	if selection_box != null and center.size() == 2:
		var box := BoxMesh.new()
		if bool(road.get("runs_along_x", false)):
			box.size = Vector3(length + 0.6, 0.5, width + 0.6)
		else:
			box.size = Vector3(width + 0.6, 0.5, length + 0.6)
		var ground: float = core.world_height_at(SEED, center[0], center[1])
		if ground < 0.0:
			ground = 0.0
		selection_box.mesh = box
		selection_box.position = Vector3(center[0], ground + 0.35, center[1])
		selection_box.visible = not bulldoze_mode
	_set_road_modal(_road_tool_hint(), false)
	_update_hud()
	return true

func _select_placement(id: int, show_detail := true) -> bool:
	if id != selected_id:
		_stop_follow()
	road_selected_id = -1
	selected_id = id
	var placement := _selected_placement()
	if placement.is_empty():
		_clear_selection()
		return false
	_maybe_show_campaign_trade_toast(placement)
	var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	var footprint: PackedFloat32Array = placement.get("footprint", PackedFloat32Array())
	var bounds: PackedFloat32Array = placement.get("bounds", PackedFloat32Array())
	if center.size() != 3 or footprint.size() != 2 or bounds.size() != 3:
		_clear_selection()
		return false
	var box := BoxMesh.new()
	box.size = Vector3(footprint[0] + 0.4, bounds[1] + 0.4, footprint[1] + 0.4)
	selection_box.mesh = box
	selection_box.position = Vector3(
		center[0], center[1] + bounds[1] * 0.5, center[2]
	)
	selection_box.visible = true and not bulldoze_mode
	_update_hud()
	if citizen_visible:
		_update_citizen_panel()
	if bulldoze_mode:
		_refresh_bulldoze_target(true)
	if show_detail:
		_show_building_detail()
	elif building_detail != null:
		building_detail.close()
	return true

func _clear_selection() -> void:
	_stop_follow()
	selected_id = -1
	road_selected_id = -1
	district_focus_selection = false
	if selection_box != null:
		selection_box.visible = false
	if building_detail != null:
		building_detail.close()
	_update_hud()
	if citizen_visible:
		_update_citizen_panel()
	if bulldoze_mode:
		_refresh_bulldoze_target(true)

# --- Bulldoze mode (X / HUD button / pad Back) -----------------------------
#
# The bridge is the only authority: every target comes from
# `world_bulldoze_preview` or `road_bulldoze_preview`, every removal from
# `world_bulldoze` or `road_bulldoze`. The shell only displays the quote,
# applies the confirmation rule, and rebuilds visuals. Deleting is deliberate:
# no bulldoze undo is recorded.

func _toggle_bulldoze_mode() -> bool:
	if mode != "mayor" or _editing_blocked():
		return false
	bulldoze_mode = not bulldoze_mode
	bulldoze_armed_key = ""
	if bulldoze_mode:
		if stamp_mode:
			_exit_stamp_mode()
		if bus_mode:
			_exit_bus_mode()
		if road_mode:
			_toggle_road_mode()
		if lot_mode:
			lot_mode = false
			lot_start = Vector2i(-999999, -999999)
		if dashboard_visible:
			_toggle_dashboard()
		ghost.visible = false
		ghost_foundation.visible = false
		if selection_box != null:
			selection_box.visible = false
		bulldoze_last_cell = Vector2i(-999999, -999999)
		_set_modal(i18n.t("base.ui.bulldoze.enter"), false)
		_refresh_bulldoze_target(true)
	else:
		_clear_bulldoze_target()
		ghost.visible = blueprint_mesh != null
		if selection_box != null:
			selection_box.visible = selected_id >= 0
		_set_modal("", false)
		_refresh_preview(true)
	_update_hud()
	return true

## Refresh the current demolition target without changing the world. Called on
## a target-cell change, after a right-click selection, and on mode entry.
func _refresh_bulldoze_target(force := false) -> void:
	if not bulldoze_mode:
		_clear_bulldoze_target()
		return
	if mode != "mayor":
		return
	if bulldoze_drag_active or bulldoze_drag_armed:
		return
	var cell := Vector2i(floori(target_x), floori(target_z))
	if not force and cell == bulldoze_last_cell:
		return
	bulldoze_last_cell = cell
	var target: Dictionary = {}
	# A right-click selection stays the target until another building is
	# selected; keyboard and pad users get the picked cell instead.
	if selected_id >= 0:
		var selected := _selected_placement()
		if not selected.is_empty():
			target = core.world_bulldoze_preview(SEED, selected_id)
	if target.is_empty() or not bool(target.get("ok", false)):
		var building_id := _pick_building_at_cell(cell)
		if building_id >= 0:
			target = core.world_bulldoze_preview(SEED, building_id)
		else:
			var road_id := _pick_road_at_cell(cell)
			if road_id >= 0:
				target = core.road_bulldoze_preview(SEED, road_id)
	if target.is_empty() or not bool(target.get("ok", false)):
		bulldoze_target = {}
	else:
		bulldoze_target = target
	var key := _bulldoze_target_key(bulldoze_target)
	if key != bulldoze_armed_key:
		bulldoze_armed_key = ""
	_position_bulldoze_outline()
	_refresh_bulldoze_readout()

## Pick the placement whose footprint contains a world cell. Ties resolve to
## the closest centre so a stack of records still targets deterministically.
func _pick_building_at_cell(cell: Vector2i) -> int:
	var state: Dictionary = core.world_placements()
	var point := Vector2(float(cell.x), float(cell.y))
	var best := INF
	var best_id := -1
	for placement in state.get("placements", []):
		var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
		var footprint: PackedFloat32Array = placement.get("footprint", PackedFloat32Array())
		if center.size() != 3 or footprint.size() != 2:
			continue
		if absf(point.x - center[0]) > footprint[0] * 0.5:
			continue
		if absf(point.y - center[2]) > footprint[1] * 0.5:
			continue
		var distance := Vector2(center[0], center[2]).distance_to(point)
		if distance < best:
			best = distance
			best_id = int(placement.get("id", -1))
	return best_id

## Pick the road segment whose paved width contains a world cell. Buildings
## win over roads when both match, because a road may pass under a building.
func _pick_road_at_cell(cell: Vector2i) -> int:
	var state: Dictionary = core.roads()
	var point := Vector2(float(cell.x), float(cell.y))
	var best := INF
	var best_id := -1
	for road in state.get("roads", []):
		var start: PackedInt32Array = road.get("start", PackedInt32Array())
		var end: PackedInt32Array = road.get("end", PackedInt32Array())
		if start.size() != 2 or end.size() != 2:
			continue
		var width := float(road.get("width_m", 8))
		var half := width * 0.5 + 0.5
		var inside := false
		if bool(road.get("runs_along_x", false)):
			inside = absf(point.y - float(start[1])) <= half \
				and point.x >= float(mini(start[0], end[0])) - 0.5 \
				and point.x <= float(maxi(start[0], end[0])) + 0.5
		else:
			inside = absf(point.x - float(start[0])) <= half \
				and point.y >= float(mini(start[1], end[1])) - 0.5 \
				and point.y <= float(maxi(start[1], end[1])) + 0.5
		if not inside:
			continue
		var center: PackedFloat32Array = road.get("center", PackedFloat32Array())
		var distance := 0.0
		if center.size() == 2:
			distance = Vector2(center[0], center[1]).distance_to(point)
		if distance < best:
			best = distance
			best_id = int(road.get("id", -1))
	return best_id

func _bulldoze_target_key(target: Dictionary) -> String:
	if target.is_empty() or not bool(target.get("ok", false)):
		return ""
	return "%s:%d" % [str(target.get("kind", "")), int(target.get("id", -1))]

func _bulldoze_display_name(target: Dictionary) -> String:
	if target.is_empty():
		return ""
	if str(target.get("kind", "")) == "road":
		return i18n.t("base.ui.bulldoze.road_name", {
			"id": i18n.format_int(int(target.get("id", 0))),
		})
	return str(target.get("name", ""))

func _position_bulldoze_outline() -> void:
	if bulldoze_outline == null:
		return
	if bulldoze_target.is_empty() or not bool(bulldoze_target.get("ok", false)):
		bulldoze_outline.visible = false
		return
	var box := BoxMesh.new()
	if str(bulldoze_target.get("kind", "")) == "road":
		var length := float(bulldoze_target.get("length_m", 0))
		var width := float(bulldoze_target.get("width_m", 8))
		var along_x := bool(bulldoze_target.get("runs_along_x", true))
		box.size = Vector3(length + 0.8, 0.8, width + 0.8) if along_x \
			else Vector3(width + 0.8, 0.8, length + 0.8)
		var center: PackedFloat32Array = bulldoze_target.get("center", PackedFloat32Array())
		var x := center[0] if center.size() == 2 else target_x
		var z := center[1] if center.size() == 2 else target_z
		var ground: float = core.world_height_at(SEED, x, z)
		if ground < 0.0:
			ground = 0.0
		bulldoze_outline.position = Vector3(x, ground + BULLDOZE_OUTLINE_LIFT_M, z)
	else:
		var center: PackedFloat32Array = bulldoze_target.get("center", PackedFloat32Array())
		var footprint: PackedFloat32Array = bulldoze_target.get("footprint", PackedFloat32Array())
		var bounds: PackedFloat32Array = bulldoze_target.get("bounds", PackedFloat32Array())
		if center.size() != 3 or footprint.size() != 2 or bounds.size() != 3:
			bulldoze_outline.visible = false
			return
		box.size = Vector3(footprint[0] + 0.8, bounds[1] + 0.8, footprint[1] + 0.8)
		bulldoze_outline.position = Vector3(
			center[0], center[1] + bounds[1] * 0.5, center[2]
		)
	bulldoze_outline.mesh = box
	bulldoze_outline.visible = true
	bulldoze_outline_material.emission_energy_multiplier = _bulldoze_pulse_energy(0.0)

## Reduced motion collapses the pulse to the resting emission. The test hook
## takes an explicit time so the headless smoke can prove both branches.
func _bulldoze_pulse_energy(time_s: float) -> float:
	if UiMotion.duration(0.1) <= 0.0:
		return BULLDOZE_OUTLINE_EMISSION
	return BULLDOZE_OUTLINE_EMISSION \
		+ sin(time_s * TAU * BULLDOZE_OUTLINE_PULSE_HZ) * BULLDOZE_OUTLINE_PULSE

func _update_bulldoze_pulse(delta: float) -> void:
	if not bulldoze_mode or bulldoze_target.is_empty():
		return
	if bulldoze_outline_material == null or bulldoze_outline == null:
		return
	if not bulldoze_outline.visible:
		return
	bulldoze_pulse_time += maxf(delta, 0.0)
	bulldoze_outline_material.emission_energy_multiplier = \
		_bulldoze_pulse_energy(bulldoze_pulse_time)

func _refresh_bulldoze_readout() -> void:
	if bulldoze_label == null or bulldoze_button == null:
		return
	if not bulldoze_mode:
		bulldoze_label.visible = false
		bulldoze_button.text = i18n.t("base.ui.world.bulldoze")
		bulldoze_button.accessibility_name = i18n.t("base.ui.world.bulldoze_a11y")
		return
	bulldoze_button.text = i18n.t("base.ui.world.bulldoze_active")
	if bulldoze_drag_active or bulldoze_drag_armed:
		_refresh_bulldoze_drag_readout()
		return
	var name: String = _bulldoze_display_name(bulldoze_target)
	var refund: String = str(i18n.format_float(float(bulldoze_target.get("refund", 0.0)), 2))
	var line := ""
	var a11y := ""
	if bulldoze_target.is_empty() or not bool(bulldoze_target.get("ok", false)):
		line = i18n.t("base.ui.bulldoze.none")
		a11y = line
	else:
		var armed := bulldoze_armed_key == _bulldoze_target_key(bulldoze_target)
		line = i18n.t(
			"base.ui.bulldoze.target_confirm" if armed else "base.ui.bulldoze.target",
			{"name": name, "refund": refund}
		)
		var warning := _bulldoze_warning(bulldoze_target)
		if warning != "":
			line += " · " + warning
		a11y = i18n.t("base.ui.bulldoze.a11y", {
			"name": name,
			"refund": refund,
			"hint": i18n.t(
				"base.ui.bulldoze.hint_confirm" if armed else "base.ui.bulldoze.hint_ready"
			),
		})
		if warning != "":
			a11y += " " + warning
	bulldoze_label.text = line
	bulldoze_label.visible = true
	bulldoze_label.accessibility_name = a11y
	bulldoze_label.accessibility_description = a11y
	bulldoze_button.accessibility_name = a11y

func _bulldoze_warning(target: Dictionary) -> String:
	var residents := int(target.get("residents", 0))
	if residents > 0:
		return i18n.t("base.ui.bulldoze.warning_residents", {
			"residents": i18n.format_int(residents),
		})
	var workers := int(target.get("workers", 0))
	if workers > 0:
		return i18n.t("base.ui.bulldoze.warning_jobs", {
			"jobs": i18n.format_int(workers),
		})
	return ""

func _bulldoze_confirm_text() -> String:
	var name: String = _bulldoze_display_name(bulldoze_target)
	var refund: String = str(i18n.format_float(float(bulldoze_target.get("refund", 0.0)), 2))
	var residents := int(bulldoze_target.get("residents", 0))
	var workers := int(bulldoze_target.get("workers", 0))
	if residents > 0:
		return i18n.t("base.ui.bulldoze.confirm_residents", {
			"name": name,
			"refund": refund,
			"residents": i18n.format_int(residents),
		})
	if workers > 0:
		return i18n.t("base.ui.bulldoze.confirm_jobs", {
			"name": name,
			"refund": refund,
			"jobs": i18n.format_int(workers),
		})
	return i18n.t("base.ui.bulldoze.confirm", {"name": name, "refund": refund})

## First press arms a confirmation when the quote asks for one; the second
## press removes. Targets that refund money and are not completed remove on the
## first press. Cancel never reaches the bridge.
func _bulldoze_confirm_or_remove() -> bool:
	if not bulldoze_mode:
		return false
	if bulldoze_target.is_empty() or not bool(bulldoze_target.get("ok", false)):
		_set_modal(i18n.t("base.ui.bulldoze.none"), true)
		return false
	var key := _bulldoze_target_key(bulldoze_target)
	var requires := bool(bulldoze_target.get("requires_confirm", true))
	if requires and bulldoze_armed_key != key:
		bulldoze_armed_key = key
		_set_modal(_bulldoze_confirm_text(), false)
		_refresh_bulldoze_readout()
		return true
	var kind := str(bulldoze_target.get("kind", "building"))
	var id := int(bulldoze_target.get("id", -1))
	var name := _bulldoze_display_name(bulldoze_target)
	var result: Dictionary
	if kind == "road":
		result = core.road_bulldoze(SEED, id)
	else:
		result = core.world_bulldoze(SEED, id)
	if not bool(result.get("ok", false)):
		var error := str(result.get("error_code", result.get("error", "unknown")))
		_set_modal(i18n.t("base.ui.bulldoze.failed", {"error": error}), true)
		_refresh_bulldoze_readout()
		return false
	var refund := float(result.get("refund", 0.0))
	bulldoze_armed_key = ""
	if kind == "road":
		_rebuild_roads()
	else:
		_remove_placement_visual(id)
		if selected_id == id:
			_clear_selection()
		_refresh_construction_visuals()
		_refresh_night_lights()
		_refresh_condition_overlay()
		_refresh_industry_visuals()
		_refresh_utility_visuals()
		_refresh_service_visuals()
	_set_modal(i18n.t("base.ui.bulldoze.done", {
		"name": name,
		"refund": i18n.format_float(refund, 2),
	}), false)
	_clear_bulldoze_target()
	_refresh_bulldoze_target(true)
	_update_hud()
	if citizen_visible:
		_update_citizen_panel()
	if materialization_visible:
		_step_materialization()
	return true

func _cancel_bulldoze() -> bool:
	if not bulldoze_mode:
		return false
	if bulldoze_drag_active or bulldoze_drag_armed:
		_clear_bulldoze_drag_state()
		_set_modal(i18n.t("base.ui.bulldoze.cancelled"), false)
		return true
	if bulldoze_armed_key != "":
		bulldoze_armed_key = ""
		_set_modal(i18n.t("base.ui.bulldoze.cancelled"), false)
		_refresh_bulldoze_readout()
		return true
	_toggle_bulldoze_mode()
	return true

## Rectangle drag (docs/100 B-29). The bridge stays authoritative: the shell
## collects the rectangle's placements/roads, quotes each one, and applies the
## whole selection through `world_bulldoze_batch`. A single click never enters
## this path: it releases with start == hover and falls back to the existing
## single-target confirmation.

func _bulldoze_drag_cell_at(screen: Vector2) -> Vector2i:
	var point := _road_ground_point(screen)
	return Vector2i(floori(point.x), floori(point.y))

func _bulldoze_drag_begin(cell: Vector2i) -> bool:
	if not bulldoze_mode:
		return false
	bulldoze_drag_active = true
	bulldoze_drag_armed = false
	bulldoze_drag_start = cell
	bulldoze_drag_hover = cell
	bulldoze_drag_items.clear()
	bulldoze_drag_refund = 0.0
	bulldoze_drag_capped = 0
	if bulldoze_outline != null:
		bulldoze_outline.visible = false
	_update_bulldoze_drag_preview()
	return true

func _bulldoze_drag_press(screen: Vector2) -> bool:
	if not bulldoze_mode:
		return false
	if bulldoze_drag_armed:
		return _bulldoze_drag_apply()
	if bulldoze_drag_active:
		return _bulldoze_drag_finish()
	return _bulldoze_drag_begin(_bulldoze_drag_cell_at(screen))

func _bulldoze_drag_hover_at(cell: Vector2i) -> void:
	if not bulldoze_drag_active:
		return
	if cell == bulldoze_drag_hover:
		return
	bulldoze_drag_hover = cell
	_update_bulldoze_drag_preview()

func _bulldoze_drag_release() -> bool:
	if not bulldoze_drag_active:
		return false
	if bulldoze_drag_hover == bulldoze_drag_start:
		# A click is still a click: keep the existing single-target flow.
		bulldoze_drag_active = false
		if bulldoze_drag_outline != null:
			bulldoze_drag_outline.visible = false
		_refresh_bulldoze_target(true)
		_refresh_bulldoze_readout()
		return _bulldoze_confirm_or_remove()
	return _bulldoze_drag_finish()

func _bulldoze_drag_finish() -> bool:
	if not bulldoze_drag_active:
		return false
	_update_bulldoze_drag_preview()
	bulldoze_drag_active = false
	if bulldoze_drag_items.is_empty():
		_clear_bulldoze_drag_state()
		_set_modal(i18n.t("base.ui.bulldoze.none"), true)
		return false
	bulldoze_drag_armed = true
	var text: String = i18n.t("base.ui.bulldoze.drag_confirm", {
		"count": i18n.format_int(bulldoze_drag_items.size()),
		"refund": str(i18n.format_float(bulldoze_drag_refund, 2)),
	})
	if bulldoze_drag_capped > 0:
		text += " · " + i18n.t("base.ui.bulldoze.drag_capped", {
			"cap": i18n.format_int(BULLDOZE_DRAG_MAX),
			"extra": i18n.format_int(bulldoze_drag_capped),
		})
	_set_modal(text, false)
	_position_bulldoze_drag_outline()
	_refresh_bulldoze_readout()
	return true

## Collect the rectangle's targets and quote each one. Returns
## `{items, refund, capped}` where `items` is capped at BULLDOZE_DRAG_MAX and
## `capped` counts valid candidates left out.
func _bulldoze_drag_collect(start: Vector2i, finish: Vector2i) -> Dictionary:
	var min_x := float(mini(start.x, finish.x))
	var max_x := float(maxi(start.x, finish.x) + 1)
	var min_z := float(mini(start.y, finish.y))
	var max_z := float(maxi(start.y, finish.y) + 1)
	var candidates: Array[Dictionary] = []
	var seen: Dictionary = {}
	var placements: Dictionary = core.world_placements()
	for placement in placements.get("placements", []):
		var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
		var footprint: PackedFloat32Array = placement.get("footprint", PackedFloat32Array())
		if center.size() != 3 or footprint.size() != 2:
			continue
		var half_x := footprint[0] * 0.5
		var half_z := footprint[1] * 0.5
		if center[0] + half_x <= min_x or center[0] - half_x >= max_x:
			continue
		if center[2] + half_z <= min_z or center[2] - half_z >= max_z:
			continue
		var id := int(placement.get("id", -1))
		var key := "building:%d" % id
		if id >= 0 and not seen.has(key):
			seen[key] = true
			candidates.append({"kind": "building", "id": id})
	var roads: Dictionary = core.roads()
	for road in roads.get("roads", []):
		var start_cell: PackedInt32Array = road.get("start", PackedInt32Array())
		var end_cell: PackedInt32Array = road.get("end", PackedInt32Array())
		if start_cell.size() != 2 or end_cell.size() != 2:
			continue
		var half := float(road.get("width_m", 8)) * 0.5 + 0.5
		var x1 := float(mini(start_cell[0], end_cell[0])) - 0.5
		var x2 := float(maxi(start_cell[0], end_cell[0])) + 0.5
		var z1 := float(mini(start_cell[1], end_cell[1])) - 0.5
		var z2 := float(maxi(start_cell[1], end_cell[1])) + 0.5
		if bool(road.get("runs_along_x", false)):
			z1 = float(start_cell[1]) - half
			z2 = float(start_cell[1]) + half
		else:
			x1 = float(start_cell[0]) - half
			x2 = float(start_cell[0]) + half
		if x2 <= min_x or x1 >= max_x or z2 <= min_z or z1 >= max_z:
			continue
		var id := int(road.get("id", -1))
		var key := "road:%d" % id
		if id >= 0 and not seen.has(key):
			seen[key] = true
			candidates.append({"kind": "road", "id": id})
	var items: Array[Dictionary] = []
	var refund := 0.0
	for candidate in candidates:
		if items.size() >= BULLDOZE_DRAG_MAX:
			break
		var quote: Dictionary
		if str(candidate.get("kind", "")) == "road":
			quote = core.road_bulldoze_preview(SEED, int(candidate.get("id", -1)))
		else:
			quote = core.world_bulldoze_preview(SEED, int(candidate.get("id", -1)))
		if not bool(quote.get("ok", false)):
			continue
		var amount := float(quote.get("refund", 0.0))
		items.append({
			"kind": str(candidate.get("kind", "building")),
			"id": int(candidate.get("id", -1)),
			"refund": amount,
		})
		refund += amount
	var capped := 0
	if candidates.size() > BULLDOZE_DRAG_MAX:
		capped = candidates.size() - BULLDOZE_DRAG_MAX
	return {"items": items, "refund": refund, "capped": capped}

func _update_bulldoze_drag_preview() -> void:
	var rect: Dictionary = _bulldoze_drag_collect(bulldoze_drag_start, bulldoze_drag_hover)
	bulldoze_drag_items = rect.get("items", [])
	bulldoze_drag_refund = float(rect.get("refund", 0.0))
	bulldoze_drag_capped = int(rect.get("capped", 0))
	_position_bulldoze_drag_outline()
	_refresh_bulldoze_readout()

func _position_bulldoze_drag_outline() -> void:
	if bulldoze_drag_outline == null:
		return
	if not bulldoze_drag_active and not bulldoze_drag_armed:
		bulldoze_drag_outline.visible = false
		return
	if bulldoze_drag_items.is_empty():
		bulldoze_drag_outline.visible = false
		return
	var min_x := float(mini(bulldoze_drag_start.x, bulldoze_drag_hover.x))
	var max_x := float(maxi(bulldoze_drag_start.x, bulldoze_drag_hover.x) + 1)
	var min_z := float(mini(bulldoze_drag_start.y, bulldoze_drag_hover.y))
	var max_z := float(maxi(bulldoze_drag_start.y, bulldoze_drag_hover.y) + 1)
	var center_x := (min_x + max_x) * 0.5
	var center_z := (min_z + max_z) * 0.5
	var ground: float = core.world_height_at(SEED, center_x, center_z)
	if ground < 0.0:
		ground = 0.0
	var box := BoxMesh.new()
	box.size = Vector3(max_x - min_x, 0.4, max_z - min_z)
	bulldoze_drag_outline.mesh = box
	bulldoze_drag_outline.position = Vector3(
		center_x, ground + BULLDOZE_OUTLINE_LIFT_M, center_z
	)
	bulldoze_drag_outline.visible = true

func _refresh_bulldoze_drag_readout() -> void:
	if bulldoze_label == null:
		return
	var key := "base.ui.bulldoze.drag_confirm" if bulldoze_drag_armed 		else "base.ui.bulldoze.drag_target"
	var line: String = i18n.t(key, {
		"count": i18n.format_int(bulldoze_drag_items.size()),
		"refund": str(i18n.format_float(bulldoze_drag_refund, 2)),
	})
	if bulldoze_drag_capped > 0:
		line += " · " + i18n.t("base.ui.bulldoze.drag_capped", {
			"cap": i18n.format_int(BULLDOZE_DRAG_MAX),
			"extra": i18n.format_int(bulldoze_drag_capped),
		})
	bulldoze_label.text = line
	bulldoze_label.visible = true
	bulldoze_label.accessibility_name = line
	bulldoze_label.accessibility_description = line
	if bulldoze_button != null:
		bulldoze_button.accessibility_name = line

func _clear_bulldoze_drag_state() -> void:
	bulldoze_drag_active = false
	bulldoze_drag_armed = false
	bulldoze_drag_start = Vector2i(-999999, -999999)
	bulldoze_drag_hover = Vector2i(-999999, -999999)
	bulldoze_drag_items.clear()
	bulldoze_drag_refund = 0.0
	bulldoze_drag_capped = 0
	if bulldoze_drag_outline != null:
		bulldoze_drag_outline.visible = false
	_refresh_bulldoze_readout()

func _bulldoze_pad_accept() -> bool:
	if not bulldoze_mode:
		return false
	if bulldoze_drag_armed:
		return _bulldoze_drag_apply()
	if not bulldoze_drag_active:
		return _bulldoze_drag_begin(
			Vector2i(floori(target_x), floori(target_z))
		)
	return _bulldoze_drag_finish()

func _bulldoze_drag_pad_stroke() -> bool:
	if not bulldoze_mode or not bulldoze_drag_active:
		return false
	bulldoze_drag_hover = Vector2i(floori(target_x), floori(target_z))
	_update_bulldoze_drag_preview()
	return true

func _bulldoze_drag_apply() -> bool:
	if not bulldoze_drag_armed:
		return false
	if bulldoze_drag_items.is_empty():
		_clear_bulldoze_drag_state()
		return false
	var placement_ids := PackedInt64Array()
	var road_ids := PackedInt64Array()
	for item in bulldoze_drag_items:
		if str(item.get("kind", "")) == "road":
			road_ids.append(int(item.get("id", -1)))
		else:
			placement_ids.append(int(item.get("id", -1)))
	var result: Dictionary = core.world_bulldoze_batch(SEED, placement_ids, road_ids)
	if not bool(result.get("ok", false)):
		_set_modal(i18n.t("base.ui.bulldoze.failed", {
			"error": str(result.get("error_code", "unknown")),
		}), true)
		_refresh_bulldoze_readout()
		return false
	var removed := int(result.get("removed", 0))
	var refund := float(result.get("refund", 0.0))
	for id in placement_ids:
		_remove_placement_visual(int(id))
		if selected_id == int(id):
			selected_id = -1
			if selection_box != null:
				selection_box.visible = false
	if road_ids.size() > 0:
		_rebuild_roads()
	_refresh_construction_visuals()
	_refresh_night_lights()
	_refresh_condition_overlay()
	_refresh_industry_visuals()
	_refresh_utility_visuals()
	_refresh_service_visuals()
	_clear_bulldoze_drag_state()
	_clear_bulldoze_target()
	_refresh_bulldoze_target(true)
	_set_modal(i18n.t("base.ui.bulldoze.drag_done", {
		"count": i18n.format_int(removed),
		"refund": str(i18n.format_float(refund, 2)),
	}), false)
	_update_hud()
	if citizen_visible:
		_update_citizen_panel()
	if materialization_visible:
		_step_materialization()
	return true

## Ctrl+Z restores the last drag batch exactly: placements and roads return at
## their original ids/order, construction sites and road charges return, and
## the credited refund is debited again. A single-target bulldoze has no
## snapshot, so this returns false and older undo paths keep priority.
func _undo_bulldoze_drag() -> bool:
	var result: Dictionary = core.world_bulldoze_undo(SEED)
	if not bool(result.get("ok", false)):
		return false
	var restored := int(result.get("restored", 0))
	if restored <= 0:
		return false
	_clear_placed_nodes()
	var state: Dictionary = core.world_placements()
	var construction_index := _construction_index()
	for placement in state.get("placements", []):
		_add_placement_visual(
			placement, construction_index.get(int(placement.get("id", -1)), {})
		)
	_refresh_construction_overlay()
	_rebuild_roads()
	_refresh_construction_visuals()
	_refresh_night_lights()
	_refresh_condition_overlay()
	_refresh_industry_visuals()
	_refresh_utility_visuals()
	_refresh_service_visuals()
	_clear_bulldoze_drag_state()
	_clear_bulldoze_target()
	_refresh_bulldoze_target(true)
	_refresh_preview(true)
	_set_modal(i18n.t("base.ui.bulldoze.drag_undone", {
		"count": i18n.format_int(restored),
		"refund": str(i18n.format_float(float(result.get("refund", 0.0)), 2)),
	}), false)
	_update_hud()
	if citizen_visible:
		_update_citizen_panel()
	return true

func _clear_bulldoze_target() -> void:
	bulldoze_target = {}
	bulldoze_armed_key = ""
	bulldoze_last_cell = Vector2i(-999999, -999999)
	bulldoze_drag_active = false
	bulldoze_drag_armed = false
	bulldoze_drag_items.clear()
	bulldoze_drag_refund = 0.0
	bulldoze_drag_capped = 0
	if bulldoze_outline != null:
		bulldoze_outline.visible = false
	if bulldoze_drag_outline != null:
		bulldoze_drag_outline.visible = false
	_refresh_bulldoze_readout()

func _remove_placement_visual(id: int) -> void:
	for index in range(2):
		var nodes: Dictionary = placed_nodes if index == 0 else construction_nodes
		var node = nodes.get(id)
		if is_instance_valid(node):
			node.free()
		nodes.erase(id)

func _pick_placement_at(screen: Vector2) -> int:
	if camera == null:
		return -1
	var origin := camera.project_ray_origin(screen)
	var direction := camera.project_ray_normal(screen).normalized()
	var state: Dictionary = core.world_placements()
	var best := INF
	var best_id := -1
	for placement in state.get("placements", []):
		var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
		var footprint: PackedFloat32Array = placement.get("footprint", PackedFloat32Array())
		var bounds: PackedFloat32Array = placement.get("bounds", PackedFloat32Array())
		if center.size() != 3 or footprint.size() != 2 or bounds.size() != 3:
			continue
		var min_point := Vector3(
			center[0] - footprint[0] * 0.5,
			center[1],
			center[2] - footprint[1] * 0.5
		)
		var max_point := Vector3(
			center[0] + footprint[0] * 0.5,
			center[1] + bounds[1],
			center[2] + footprint[1] * 0.5
		)
		var hit := _ray_aabb(origin, direction, min_point, max_point)
		if hit >= 0.0 and hit < best:
			best = hit
			best_id = int(placement.get("id", -1))
	return best_id

func _ray_aabb(
	origin: Vector3, direction: Vector3, min_point: Vector3, max_point: Vector3
) -> float:
	var t_min := -INF
	var t_max := INF
	for axis in range(3):
		if absf(direction[axis]) < 0.000001:
			if origin[axis] < min_point[axis] or origin[axis] > max_point[axis]:
				return -1.0
			continue
		var inverse := 1.0 / direction[axis]
		var t1 := (min_point[axis] - origin[axis]) * inverse
		var t2 := (max_point[axis] - origin[axis]) * inverse
		if t1 > t2:
			var swap := t1
			t1 = t2
			t2 = swap
		t_min = maxf(t_min, t1)
		t_max = minf(t_max, t2)
		if t_min > t_max:
			return -1.0
	if t_min >= 0.0:
		return t_min
	return t_max if t_max >= 0.0 else -1.0

func _door_position(placement: Dictionary) -> Vector3:
	var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	var footprint: PackedFloat32Array = placement.get("footprint", PackedFloat32Array())
	if center.size() != 3 or footprint.size() != 2:
		return Vector3.ZERO
	var bounds: PackedFloat32Array = placement.get("bounds", PackedFloat32Array())
	if bounds.size() != 3:
		return Vector3.ZERO
	var rotation := deg_to_rad(float(placement.get("rotation_deg", 0)))
	var front := Vector3(0.0, 0.0, 1.0).rotated(Vector3.UP, rotation)
	var distance := bounds[2] * 0.5 + 2.0
	return Vector3(center[0], center[1], center[2]) + front * distance

func _enter_architect() -> bool:
	if mode != "mayor" or _editing_blocked():
		return false
	if stamp_mode:
		_exit_stamp_mode()
	_stop_follow()
	if citizen_visible:
		_close_citizen_panel()
	if dashboard_visible:
		_toggle_dashboard()
	var placement := _selected_placement()
	if placement.is_empty():
		_set_modal(i18n.t("base.ui.modal.select_building_full"), true)
		return false
	var door := _door_position(placement)
	var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	var ground: float = core.world_height_at(SEED, door.x, door.z)
	var base := center[1] if center.size() == 3 else 0.0
	if ground < 0.0:
		ground = base
	ground = maxf(ground, base)
	architect_camera.global_position = Vector3(door.x, ground + 1.7, door.z)
	if center.size() == 3:
		architect_camera.look_at(
			Vector3(center[0], center[1] + 1.5, center[2]), Vector3.UP
		)
	architect_camera.sync_look_from_rotation()
	architect_camera.current = true
	mayor_camera.current = false
	camera = architect_camera
	mode = "architect"
	streamer.bind_camera(architect_camera)
	ghost.visible = false
	selection_box.visible = false
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_set_modal(i18n.t("base.ui.modal.architect_view"), false)
	_update_hud()
	return true

func _return_to_mayor() -> bool:
	if mode != "architect":
		return false
	mode = "mayor"
	camera = mayor_camera
	mayor_camera.current = true
	architect_camera.current = false
	streamer.bind_camera(mayor_camera)
	ghost.visible = true
	selection_box.visible = selected_id >= 0
	if DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_set_modal("", false)
	_refresh_preview(true)
	return true

func _edit_target(delta: int) -> bool:
	var current: float = core.world_height_at(SEED, target_x, target_z)
	if current < 0.0:
		_set_modal(i18n.t("base.ui.modal.no_terrain"), true)
		return false
	var height := clampi(roundi(current) + delta, 0, 255)
	var result: Dictionary = core.terrain_edit_height(
		SEED, int(target_x), int(target_z), height
	)
	if not bool(result.get("ok", false)):
		_set_modal(i18n.t("base.ui.modal.terrain_edit_failed", {
			"code": str(result.get("error_code", "unknown")),
		}), true)
		_update_hud()
		return false
	var chunk := Vector2i(
		int(result.get("chunk_x", 0)), int(result.get("chunk_z", 0))
	)
	var local_x := int(result.get("local_x", 0))
	var local_z := int(result.get("local_z", 0))
	for coord in _touched_chunks(chunk, local_x, local_z):
		streamer.invalidate_chunk(coord)
	_set_modal(i18n.t("base.ui.modal.terrain_edit", {
		"height": height,
		"x": int(target_x),
		"z": int(target_z),
	}), false)
	_refresh_preview(true)
	return true

func _touched_chunks(chunk: Vector2i, local_x: int, local_z: int) -> Array[Vector2i]:
	# The far edge comes from the streamer, never a literal 255: a copied
	# CHUNK_CELLS would silently stop invalidating the neighbour chunk (and
	# leave a stale border) if the chunk resolution ever changed.
	var cells: int = streamer.chunk_cell_count() if streamer != null else 1
	var last := maxi(cells, 1) - 1
	var touched: Array[Vector2i] = [chunk]
	if local_x == 0:
		touched.append(chunk + Vector2i(-1, 0))
	elif local_x >= last:
		touched.append(chunk + Vector2i(1, 0))
	if local_z == 0:
		touched.append(chunk + Vector2i(0, -1))
	elif local_z >= last:
		touched.append(chunk + Vector2i(0, 1))
	return touched

func _toggle_road_mode() -> void:
	if _editing_blocked():
		return
	road_mode = not road_mode
	_cancel_road_drag_state()
	if road_mode:
		if stamp_mode:
			_exit_stamp_mode()
		if bus_mode:
			_exit_bus_mode()
		lot_mode = false
		lot_start = Vector2i(-999999, -999999)
		_set_road_modal(_road_tool_hint(), false)
	else:
		_set_modal("", false)
	_sync_road_arrow_visibility()
	_update_hud()

## Cycle the pending run direction: two-way -> forward -> reverse -> two-way.
## Q is free in Mayor mode (the architect fly camera owns it in Architect mode).
## The next committed run uses this direction; the anchor is the upstream end
## for forward and the downstream end for reverse.
func _cycle_road_direction() -> int:
	road_direction = (road_direction + 1) % 3
	if road_drag_active:
		_refresh_road_preview()
	else:
		_set_road_modal(_road_tool_hint(), false)
	_update_hud()
	return road_direction

## Localized direction name for the pending run. A reverse run swaps the
## anchor and hover before naming the compass axis, so the hint matches the
## segment that would be committed.
func _road_direction_name() -> String:
	if road_direction == ROAD_DIRECTION_TWO_WAY:
		return i18n.t("base.ui.modal.road_direction_two_way")
	if not road_drag_active:
		return i18n.t("base.ui.modal.road_direction_one_way")
	var start := road_start
	var end := _road_snap_end(road_start, road_drag_hover)
	if road_direction == ROAD_DIRECTION_REVERSE:
		var swap := start
		start = end
		end = swap
	var dx := end.x - start.x
	var dz := end.y - start.y
	if absi(dx) >= absi(dz):
		return i18n.t(
			"base.ui.modal.road_direction_east" if dx >= 0
			else "base.ui.modal.road_direction_west"
		)
	return i18n.t(
		"base.ui.modal.road_direction_south" if dz >= 0
		else "base.ui.modal.road_direction_north"
	)

func _road_direction_hint() -> String:
	return i18n.t("base.ui.modal.road_direction_hint", {
		"direction": _road_direction_name(),
	})

func _road_tier_name(tier: String) -> String:
	return i18n.t("base.ui.road.tier.%s" % tier)


func _road_tier_multiplier(tier: String) -> float:
	return float(ROAD_TIER_MULTIPLIERS.get(tier, 1.0))


func _road_next_tier(tier: String) -> String:
	var index := ROAD_TIERS.find(tier)
	if index < 0:
		return ROAD_TIERS[0]
	return ROAD_TIERS[(index + 1) % ROAD_TIERS.size()]


func _road_tier_change_delta(length_m: int, from_tier: String, to_tier: String) -> float:
	if from_tier == to_tier:
		return 0.0
	var base := float(length_m) * ROAD_COST_PER_METRE
	var old_cost := base * _road_tier_multiplier(from_tier)
	var new_cost := base * _road_tier_multiplier(to_tier)
	if new_cost >= old_cost:
		return new_cost - old_cost
	return -(old_cost - new_cost) * ROAD_TIER_DOWNGRADE_REFUND_SHARE


func _road_tier_hint() -> String:
	return i18n.t("base.ui.modal.road_tier_hint", {
		"tier": _road_tier_name(road_tier),
		"multiplier": i18n.format_int(roundi(_road_tier_multiplier(road_tier))),
	})


func _road_segment_by_id(id: int) -> Dictionary:
	if id < 0:
		return {}
	for road in core.roads().get("roads", []):
		if int(road.get("id", -1)) == id:
			return road
	return {}


func _aimed_road_id() -> int:
	if road_selected_id >= 0:
		return road_selected_id
	if road_mode and not road_drag_active:
		return _pick_road_at_cell(Vector2i(roundi(target_x), roundi(target_z)))
	return -1


func _road_tier_edit_hint() -> String:
	var id := _aimed_road_id()
	if id < 0:
		return ""
	var road := _road_segment_by_id(id)
	if road.is_empty():
		return ""
	var from_tier := str(road.get("tier", "dirt"))
	var to_tier := _road_next_tier(from_tier)
	var delta := _road_tier_change_delta(int(road.get("length_m", 0)), from_tier, to_tier)
	if delta >= 0.0:
		return i18n.t("base.ui.modal.road_tier_edit_upgrade", {
			"id": i18n.format_int(id),
			"from": _road_tier_name(from_tier),
			"to": _road_tier_name(to_tier),
			"cost": i18n.format_float(delta, 0),
		})
	return i18n.t("base.ui.modal.road_tier_edit_downgrade", {
		"id": i18n.format_int(id),
		"from": _road_tier_name(from_tier),
		"to": _road_tier_name(to_tier),
		"refund": i18n.format_float(-delta, 0),
	})


func _road_tool_hint() -> String:
	var hint := "%s · %s · %s" % [
		i18n.t("base.ui.modal.road_mode_help"), _road_direction_hint(),
		_road_tier_hint(),
	]
	var edit_hint := _road_tier_edit_hint()
	if edit_hint != "":
		hint += " · " + edit_hint
	return hint


func _set_road_modal(message: String, is_error: bool) -> void:
	_set_modal(message, is_error)
	if modal_label != null:
		modal_label.accessibility_name = i18n.t("base.ui.road.tier_a11y", {
			"tier": _road_tier_name(road_tier),
			"multiplier": i18n.format_int(roundi(_road_tier_multiplier(road_tier))),
		})
		modal_label.accessibility_description = _a11y_clip(message)


## Cycle the pending run tier, or edit the aimed/selected committed road.
## Optional pad `library` action and Alt+R both call this.
func _cycle_road_tier() -> String:
	var id := _aimed_road_id()
	if id >= 0:
		var road := _road_segment_by_id(id)
		if not road.is_empty():
			var target := _road_next_tier(str(road.get("tier", "dirt")))
			_change_road_tier(id, target)
			var updated := _road_segment_by_id(id)
			return str(updated.get("tier", road_tier))
	if not road_mode:
		return road_tier
	road_tier = _road_next_tier(road_tier)
	if road_drag_active:
		_refresh_road_preview()
	elif road_mode:
		_set_road_modal(_road_tool_hint(), false)
	_update_hud()
	return road_tier


## Apply a committed-road tier edit through the bridge. Refusals show a toast
## and leave the road, selection, and treasury untouched.
func _change_road_tier(id: int, target_tier: String) -> Dictionary:
	var result: Dictionary = core.road_set_tier(SEED, id, target_tier)
	road_tier_last_result = result
	if not bool(result.get("ok", false)):
		var code := str(result.get("error_code", result.get("error", "unknown")))
		_set_road_modal(i18n.t("base.ui.modal.road_tier_rejected", {"code": code}), true)
		_show_campaign_toast(
			i18n.t("base.ui.road.tier_failed", {"code": code}),
			CAMPAIGN_TOAST_SECONDS,
			"warning",
			"system"
		)
		_update_hud()
		return result
	var tier := str(result.get("tier", target_tier))
	var charge := float(result.get("charge", 0.0))
	var refund := float(result.get("refund", 0.0))
	var toast_text: String
	if charge > 0.0:
		toast_text = i18n.t("base.ui.road.tier_upgraded", {
			"tier": _road_tier_name(tier),
			"cost": i18n.format_float(charge, 0),
		})
	elif refund > 0.0:
		toast_text = i18n.t("base.ui.road.tier_downgraded", {
			"tier": _road_tier_name(tier),
			"refund": i18n.format_float(refund, 0),
		})
	else:
		toast_text = i18n.t("base.ui.road.tier_unchanged", {"tier": _road_tier_name(tier)})
	_show_campaign_toast(toast_text, CAMPAIGN_TOAST_SECONDS, "info", "construction")
	_rebuild_roads()
	if road_selected_id == id:
		_select_road(id)
	else:
		_set_road_modal(_road_tool_hint(), false)
	_update_hud()
	return result

## Arrows are part of the road tool: hidden while the tool is closed, so a
## normal city view stays unchanged.
func _sync_road_arrow_visibility() -> void:
	if road_arrow_instance != null and road_arrow_multimesh != null:
		road_arrow_instance.visible = road_mode \
			and road_arrow_multimesh.visible_instance_count > 0

# --- Zoning paint tool -----------------------------------------------------

## Build the zone colour layer and legend once. The overlay reads the bridge
## zone state and never writes it; a world with no cells hides both.
func _setup_zoning() -> void:
	zone_overlay = ZoneOverlay.new()
	zone_overlay.name = "ZoneOverlay"
	zone_overlay.configure(i18n)
	add_child(zone_overlay)
	zone_overlay.set_overlay_visible(zone_overlay_visible)
	_refresh_zone_overlay()

func _refresh_zone_overlay() -> void:
	if zone_overlay == null or core == null:
		return
	zone_overlay.refresh(core, SEED)

## Read-only zone demand tint. Active only while the paint tool is open and
## photo mode is off; one `city_summary()` read drives the same gap math as the
## demand hints overlay. Hides (clears) the tint on exit/photo.
func _refresh_zone_heat() -> Dictionary:
	zone_heat_refresh_count += 1
	if zone_overlay == null or core == null:
		return {}
	var active: bool = zone_mode and not _editing_blocked()
	zone_overlay.set_heat_active(active)
	if not active:
		return zone_overlay.heat_state()
	return zone_overlay.refresh_heat(core, SEED, core.city_summary())

# --- Service/utility coverage overlay -------------------------------------

## Build the coverage layers and legend once. The overlay reads the placement,
## utility, and service stores and never writes them; it starts hidden and the
## player opens it with F (or closes it with F/Esc/B).
func _setup_service_coverage() -> void:
	service_coverage_overlay = ServiceOverlay.new()
	service_coverage_overlay.name = "ServiceCoverageOverlay"
	service_coverage_overlay.configure(i18n)
	service_coverage_overlay.set_mode("service")
	add_child(service_coverage_overlay)
	service_coverage_overlay.set_overlay_visible(service_coverage_visible)
	tourism_markers = TourismMarkers.new()
	tourism_markers.name = "TourismMarkers"
	add_child(tourism_markers)
	tourism_markers.configure(i18n)
	if photo_mode != null:
		photo_mode.set_world_items(_photo_world_items())

func _refresh_service_coverage() -> void:
	if service_coverage_overlay == null or core == null:
		return
	service_coverage_overlay.refresh(core, SEED, _construction_index())
	_update_tourism_markers()
	_refresh_pedestrian_overlay()

## Build the read-only pedestrian path/shortcut overlay once. It shares the
## coverage overlay's visibility flag and hides in photo mode; no path store or
## save is written by a refresh.
func _setup_pedestrian_overlay() -> void:
	pedestrian_overlay = PedestrianOverlay.new()
	pedestrian_overlay.name = "PedestrianOverlay"
	pedestrian_overlay.configure(i18n)
	add_child(pedestrian_overlay)
	_refresh_pedestrian_overlay()

func _refresh_pedestrian_overlay() -> Dictionary:
	if pedestrian_overlay == null:
		return {}
	if not service_coverage_visible or _editing_blocked():
		pedestrian_overlay.set_overlay_visible(false)
		return pedestrian_overlay.counts()
	return pedestrian_overlay.refresh(core, SEED, true)

func _toggle_service_coverage() -> bool:
	if service_coverage_visible:
		_dismiss_service_coverage()
		return false
	service_coverage_visible = true
	_first_hour_coverage_seen = true
	service_coverage_refresh_accum = 0.0
	if service_coverage_overlay != null:
		service_coverage_overlay.set_mode("service")
		service_coverage_overlay.set_overlay_visible(true)
	_refresh_service_coverage()
	_announce_service_coverage()
	_refresh_first_hour_guide()
	return service_coverage_visible

## Shift+T in Mayor view switches the coverage overlay to its read-only tourism
## mode: completed landmark/park/civic/lodging placements highlighted with a
## legend naming the counts, visitors, and overnight beds. Pressing Shift+T
## again (or Shift+F/Esc/B) closes it.
func _toggle_tourism_overlay() -> bool:
	if service_coverage_visible and service_coverage_overlay != null \
			and service_coverage_overlay.mode() == "tourism":
		return _dismiss_service_coverage()
	service_coverage_visible = true
	service_coverage_refresh_accum = 0.0
	if service_coverage_overlay != null:
		service_coverage_overlay.set_mode("tourism")
		service_coverage_overlay.set_overlay_visible(true)
	_refresh_service_coverage()
	_announce_service_coverage()
	return service_coverage_visible

func _dismiss_service_coverage() -> bool:
	if not service_coverage_visible:
		return false
	service_coverage_visible = false
	service_coverage_refresh_accum = 0.0
	if service_coverage_overlay != null:
		service_coverage_overlay.set_overlay_visible(false)
	_update_tourism_markers()
	_refresh_pedestrian_overlay()
	_announce_service_coverage()
	return true

## One HUD toast on open: the mode's counts, or the OFF line on close. The
## overlay repeats the counts in its own legend.
func _announce_service_coverage() -> void:
	var tourism: bool = service_coverage_overlay != null \
		and service_coverage_overlay.mode() == "tourism"
	var text := str(i18n.t(
		"base.ui.world.tourism_overlay_off" if tourism else "base.ui.world.service_coverage_off"
	))
	if service_coverage_visible and service_coverage_overlay != null:
		var counts: Dictionary = service_coverage_overlay.counts()
		if tourism:
			text = str(i18n.t("base.ui.world.tourism_overlay_counts", {
				"attractions": i18n.format_int(int(counts.get("attractions", 0))),
				"visitors": i18n.format_float(float(counts.get("visitors", 0.0)), 1),
				"beds": i18n.format_int(int(counts.get("capacity", 0))),
			}))
		else:
			text = str(i18n.t("base.ui.world.service_coverage_counts", {
				"served": int(counts.get("served", 0)),
				"unserved": int(counts.get("unserved", 0)),
				"none": int(counts.get("none", 0)),
			}))
	_show_campaign_toast(text, CAMPAIGN_TOAST_SECONDS, "info", "system")
	_update_hud()

# --- Fire risk and incidents ---------------------------------------------

## Project the fire store onto the HUD line and the incident banner.
##
## Read-only: one `fire_state()` query, no tick, charge, or save. A newly
## burning placement is announced once per session with its own camera anchor,
## so the pause overlay's Notifications row can fly there. A reload or a
## repeated 1 Hz refresh is silent, and a fire that burns out can announce
## again if it reignites. Photo mode hides the HUD, so its banner is recorded
## to the anchored history only and never shown over the frame.
func _refresh_fire_state() -> Dictionary:
	if core == null:
		return {}
	var state: Dictionary = core.fire_state()
	fire_state_cache = state
	fire_active_count = int(state.get("active", 0))
	fire_stalled_count = int(state.get("stalled_homes", 0))
	fire_covered_homes = int(state.get("covered_homes", 0))
	fire_risk = float(state.get("risk", 0.0))
	if not bool(state.get("open", false)):
		return state
	var burning: Dictionary = {}
	for row in state.get("fires", []):
		if not (row is Dictionary):
			continue
		var id := int(row.get("placement_id", -1))
		if id < 0:
			continue
		burning[id] = true
		if _fire_announced.has(id):
			continue
		_fire_announced[id] = true
		_announce_fire_incident(id)
	for id in _fire_announced.keys():
		if not burning.has(id):
			_fire_announced.erase(id)
	hud_dirty = true
	return state


func _announce_fire_incident(id: int) -> void:
	var placement := _placement_by_id(id)
	var name_text := str(placement.get("name", i18n.t("base.ui.fire.unknown")))
	if name_text.is_empty():
		name_text = str(i18n.t("base.ui.fire.unknown"))
	var text: String = i18n.t("base.ui.fire.incident", {"name": name_text})
	fire_last_toast_id = id
	var focus := _placement_toast_focus(placement)
	if photo_mode != null and photo_mode.is_active():
		toast_center.record(text, "warning", _game_seconds, focus)
		return
	_show_campaign_toast(text, FIRE_TOAST_SECONDS, "warning", "system", focus)


func _toggle_zone_mode() -> void:
	zone_mode = not zone_mode
	_cancel_zone_drag_state()
	if zone_mode:
		if stamp_mode:
			_exit_stamp_mode()
		if bus_mode:
			_exit_bus_mode()
		road_mode = false
		_cancel_road_drag_state()
		lot_mode = false
		lot_start = Vector2i(-999999, -999999)
		if bulldoze_mode:
			_cancel_bulldoze()
		zone_overlay_visible = true
		zone_overlay.set_overlay_visible(true)
		zone_heat_refresh_accum = 0.0
		_refresh_zone_heat()
		_set_modal(_zone_status_text(), false)
		_announce_zone_mode()
	else:
		zone_heat_refresh_accum = 0.0
		_refresh_zone_heat()
		zone_overlay.hide_cursor()
		_set_modal("", false)
	_update_hud()

func _exit_zone_mode() -> void:
	zone_mode = false
	zone_heat_refresh_accum = 0.0
	_cancel_zone_drag_state()
	if zone_overlay != null:
		_refresh_zone_heat()
		zone_overlay.hide_cursor()
	_set_modal("", false)
	_update_hud()

## Polite screen-reader line once on entering zone mode; the 1 Hz heat refresh
## and kind changes never call this again, so it cannot spam.
func _announce_zone_mode() -> void:
	if zone_overlay == null:
		return
	var legend: String = zone_overlay.heat_legend_text()
	var text := str(i18n.t("base.ui.world.zone_heat_a11y", {
		"legend": legend,
	}))
	toast_a11y.announce(text, "info", _game_seconds, "system")

func _toggle_zone_overlay() -> void:
	zone_overlay_visible = not zone_overlay_visible
	if zone_overlay != null:
		zone_overlay.set_overlay_visible(zone_overlay_visible)
	var key := "base.ui.world.zone_overlay_on" if zone_overlay_visible \
		else "base.ui.world.zone_overlay_off"
	_set_modal(i18n.t(key), false)
	_update_hud()

func _zone_status_text() -> String:
	var kind: String
	if zone_kind == "erase":
		kind = str(i18n.t("base.ui.world.zone_erase"))
	else:
		kind = zone_overlay.zone_name(zone_kind)
	return i18n.t("base.ui.world.zone_mode_help", {"kind": kind})

func _set_zone_kind(kind: String) -> void:
	if kind != "erase" and not ZONE_KINDS.has(kind):
		return
	zone_kind = kind
	_refresh_zone_heat()
	_set_modal(_zone_status_text(), false)
	_update_zone_cursor()

func _zone_cell_at(screen: Vector2) -> Vector2i:
	var point := _road_ground_point(screen)
	return Vector2i(
		floori(point.x / ZONE_CELL_M), floori(point.y / ZONE_CELL_M)
	)

func _zone_ground_at(cell: Vector2i) -> float:
	var ground: float = core.world_height_at(
		SEED,
		float(cell.x) * ZONE_CELL_M + ZONE_CELL_M * 0.5,
		float(cell.y) * ZONE_CELL_M + ZONE_CELL_M * 0.5
	)
	return ground if ground >= 0.0 else 0.0

func _update_zone_cursor() -> void:
	if not zone_mode or zone_overlay == null:
		return
	if zone_drag_active:
		zone_overlay.show_cursor(zone_drag_hover, _zone_ground_at(zone_drag_hover), zone_kind)
		return
	if Input.mouse_mode != Input.MOUSE_MODE_VISIBLE:
		zone_overlay.hide_cursor()
		return
	var cell := _zone_cell_at(get_viewport().get_mouse_position())
	if cell == zone_cursor:
		return
	zone_cursor = cell
	zone_overlay.show_cursor(cell, _zone_ground_at(cell), zone_kind)

func _zone_pointer_down(screen: Vector2) -> bool:
	return _zone_brush_begin(_zone_cell_at(screen))

func _zone_pointer_move(screen: Vector2) -> bool:
	return _zone_brush_stroke(_zone_cell_at(screen))

func _zone_pointer_up(screen: Vector2) -> bool:
	if not zone_drag_active:
		return false
	_zone_brush_stroke(_zone_cell_at(screen))
	return _zone_finish_zone_stroke()

## Primary action on the pad (and keyboard Enter) mirrors the pointer: the
## first press arms a stroke on the ghost cell, D-pad movement paints, and the
## next press finishes it, so one pad stroke is also one undo step.
func _zone_pad_accept() -> bool:
	if zone_drag_active:
		return _zone_finish_zone_stroke()
	var cell := Vector2i(
		floori(target_x / ZONE_CELL_M), floori(target_z / ZONE_CELL_M)
	)
	return _zone_brush_begin(cell)

func _zone_pad_stroke() -> bool:
	if not zone_mode or not zone_drag_active:
		return false
	var cell := Vector2i(
		floori(target_x / ZONE_CELL_M), floori(target_z / ZONE_CELL_M)
	)
	return _zone_brush_stroke(cell)

func _ensure_zone_brush() -> void:
	if zone_brush == null:
		zone_brush = ZoneBrush.new()

func _zone_brush_begin(cell: Vector2i) -> bool:
	_ensure_zone_brush()
	if zone_brush.is_active():
		return false
	if not zone_brush.begin(core, SEED, cell, zone_kind):
		_zone_invalid_toast()
		return false
	zone_drag_active = true
	zone_drag_start = cell
	zone_drag_hover = cell
	zone_drag_cells = zone_brush.preview_cells()
	_refresh_zone_preview()
	_refresh_zone_heat()
	_zone_stroke_status()
	return true

func _zone_brush_stroke(cell: Vector2i) -> bool:
	if not zone_drag_active or zone_brush == null:
		return false
	if cell == zone_drag_hover:
		return false
	zone_drag_hover = cell
	var changed: int = zone_brush.stroke_to(cell)
	zone_drag_cells = zone_brush.preview_cells()
	_refresh_zone_preview()
	if changed > 0:
		_refresh_zone_heat()
	if zone_brush.is_invalid():
		return _zone_finish_zone_stroke()
	_zone_stroke_status()
	return true

## One batched stroke ends here: one undo record, one overlay refresh, one
## toast. The prior kinds travel with the brush, so `Ctrl+Z` restores the exact
## pre-drag mix.
func _zone_finish_zone_stroke() -> bool:
	if zone_brush == null or not zone_brush.is_active():
		_clear_zone_drag_ui()
		return false
	var changed: int = zone_brush.end_drag()
	var total: int = zone_brush.total_count()
	var bad: bool = zone_brush.is_invalid()
	var bad_cell: Vector2i = zone_brush.invalid_at
	zone_last_painted = changed
	_clear_zone_drag_ui()
	_refresh_zone_overlay()
	_refresh_zone_heat()
	if bad:
		_set_modal(i18n.t("base.ui.world.zone_brush_invalid", {
			"x": bad_cell.x,
			"z": bad_cell.y,
			"count": changed,
		}), true)
	else:
		_set_modal(i18n.t("base.ui.world.zone_painted", {
			"count": changed,
			"total": total,
		}), false)
	_update_hud()
	return true

func _refresh_zone_preview() -> void:
	if zone_overlay == null or zone_brush == null:
		return
	var bad := Vector2i(-999999, -999999)
	if zone_brush.is_invalid():
		bad = zone_brush.invalid_at
	zone_overlay.set_preview(core, SEED, zone_drag_cells, zone_kind, bad)

func _zone_stroke_status() -> void:
	if zone_brush == null:
		return
	var kind: String
	if zone_kind == "erase":
		kind = str(i18n.t("base.ui.world.zone_erase"))
	else:
		kind = zone_overlay.zone_name(zone_kind)
	_set_modal(i18n.t("base.ui.world.zone_brush_active", {
		"kind": kind,
		"count": zone_brush.changed_count(),
	}), false)
	_update_hud()

func _zone_invalid_toast() -> void:
	var bad := Vector2i(0, 0)
	if zone_brush != null:
		bad = zone_brush.invalid_at
	_set_modal(i18n.t("base.ui.world.zone_brush_invalid", {
		"x": bad.x,
		"z": bad.y,
		"count": 0,
	}), true)
	_update_hud()

func _undo_zone_brush() -> bool:
	if zone_brush == null or not zone_brush.has_undo():
		return false
	var restored: int = zone_brush.undo()
	if restored <= 0:
		return false
	_refresh_zone_overlay()
	_refresh_zone_heat()
	_set_modal(i18n.t("base.ui.world.zone_brush_undone", {
		"count": restored,
	}), false)
	_update_hud()
	return true

func _cancel_zone_run() -> bool:
	if not zone_drag_active:
		return false
	_cancel_zone_drag_state()
	_set_modal(i18n.t("base.ui.world.zone_run_cancelled"), false)
	_update_hud()
	return true

## Reset the drag UI. The brush keeps its completed undo record; only an
## in-progress stroke is reverted.
func _clear_zone_drag_ui() -> void:
	zone_drag_active = false
	zone_drag_start = Vector2i(-999999, -999999)
	zone_drag_hover = Vector2i(-999999, -999999)
	zone_drag_cells.clear()
	if zone_overlay != null:
		zone_overlay.clear_preview()
		zone_overlay.hide_cursor()

func _cancel_zone_drag_state() -> void:
	if zone_brush != null:
		zone_brush.cancel()
	_clear_zone_drag_ui()

func _road_cell_at(screen: Vector2) -> Vector2i:
	var point := _road_ground_point(screen)
	return Vector2i(roundi(point.x), roundi(point.y))

## Snap a free cursor cell onto the run's dominant axis, exactly like the old
## two-click path. The anchor is never moved, so the preview always starts at
## the cell the player pressed.
func _road_snap_end(anchor: Vector2i, cell: Vector2i) -> Vector2i:
	var end := cell
	if absi(end.x - anchor.x) >= absi(end.y - anchor.y):
		end.y = anchor.y
	else:
		end.x = anchor.x
	return end

func _road_pointer_down(screen: Vector2) -> bool:
	return _road_pointer_down_cell(_road_cell_at(screen))

func _road_pointer_move(screen: Vector2) -> bool:
	return _road_pointer_move_cell(_road_cell_at(screen))

func _road_pointer_up(screen: Vector2) -> bool:
	return _road_pointer_up_cell(_road_cell_at(screen))

func _road_pointer_down_cell(cell: Vector2i) -> bool:
	if road_drag_active:
		# A second press is the keyboard/two-click commit path. A drag release
		# already committed, so this only runs when the first release stayed
		# at the anchor.
		return _road_pointer_up_cell(cell)
	return _road_start_run(cell)

func _road_pointer_move_cell(cell: Vector2i) -> bool:
	if not road_drag_active:
		return false
	if cell == road_drag_hover:
		return false
	road_drag_hover = cell
	_refresh_road_preview()
	return true

func _road_pointer_up_cell(cell: Vector2i) -> bool:
	if not road_drag_active:
		return false
	road_drag_hover = cell
	_refresh_road_preview()
	if _road_snap_end(road_start, road_drag_hover) == road_start:
		# A click without movement keeps the old two-click arm: the next press
		# or Enter commits.
		_set_modal(_road_run_status_text(), false)
		return true
	return _commit_road_run()

func _road_start_run(cell: Vector2i) -> bool:
	road_drag_active = true
	road_start = cell
	road_drag_hover = cell
	road_preview_ground.clear()
	road_preview_base_ground = _road_ground_height(cell)
	_refresh_road_preview()
	return true

func _road_pad_accept() -> bool:
	var cell := Vector2i(roundi(target_x), roundi(target_z))
	if road_drag_active:
		road_drag_hover = cell
		_refresh_road_preview()
		return _commit_road_run()
	return _road_start_run(cell)

func _road_pad_cancel() -> bool:
	if road_drag_active:
		return _cancel_road_run()
	return _exit_road_mode()

func _exit_road_mode() -> bool:
	road_mode = false
	_cancel_road_drag_state()
	_sync_road_arrow_visibility()
	_set_modal("", false)
	_update_hud()
	return true

func _cancel_road_run() -> bool:
	if not road_drag_active:
		return false
	_cancel_road_drag_state()
	_set_modal(i18n.t("base.ui.modal.road_run_cancelled"), false)
	_update_hud()
	return true

func _cancel_road_drag_state() -> void:
	road_drag_active = false
	road_start = Vector2i(-999999, -999999)
	road_drag_hover = Vector2i(-999999, -999999)
	road_preview_ground.clear()
	_hide_road_preview()

## Reduced-motion gate for the preview's soft pulse. `Reduced motion` On keeps
## the preview at a steady emission and resets the phase, so no animation runs.
func _update_road_preview_pulse(delta: float) -> void:
	if not road_drag_active or not road_preview_valid:
		road_preview_pulse_time = 0.0
		road_preview_material.emission_energy_multiplier = 0.0
		return
	if MenuSettings.ensure_reduced_motion_loaded():
		road_preview_pulse_time = 0.0
		road_preview_material.emission_energy_multiplier = ROAD_PREVIEW_EMISSION
		return
	road_preview_pulse_time += delta
	road_preview_material.emission_energy_multiplier = ROAD_PREVIEW_EMISSION \
		+ ROAD_PREVIEW_PULSE * sin(road_preview_pulse_time * TAU * ROAD_PREVIEW_PULSE_HZ)

func _hide_road_preview() -> void:
	if road_preview_multimesh != null:
		road_preview_multimesh.visible_instance_count = 0
	if road_preview_bad_multimesh != null:
		road_preview_bad_multimesh.visible_instance_count = 0
	road_preview_length = 0
	road_preview_cost = 0.0
	road_preview_valid = false
	road_preview_error = ""
	road_preview_cells_valid = PackedByteArray()
	road_preview_pulse_time = 0.0

func _road_ground_height(cell: Vector2i) -> float:
	if road_preview_ground.has(cell):
		return float(road_preview_ground[cell])
	var ground: float = core.world_height_at(SEED, cell.x, cell.y)
	if ground < 0.0:
		ground = road_preview_base_ground if road_preview_base_ground > 0.0 else 0.0
	road_preview_ground[cell] = ground
	return ground

## Update the fixed preview pool and the live status line. Called on cursor
## moves, never per frame; the pulse in `_process` only touches the material.
func _refresh_road_preview() -> void:
	if not road_mode or not road_drag_active:
		_hide_road_preview()
		return
	var end := _road_snap_end(road_start, road_drag_hover)
	var preview: Dictionary = core.road_run_preview(
		SEED, road_start.x, road_start.y, end.x, end.y, 8
	)
	if not bool(preview.get("ok", false)):
		_hide_road_preview()
		road_preview_error = str(preview.get("error_code", "preview_failed"))
		_set_road_modal(_road_run_status_text(), true)
		return
	var length := int(preview.get("length_m", 0))
	road_preview_length = length
	road_preview_cost = float(preview.get("cost", 0.0)) * _road_tier_multiplier(road_tier)
	road_preview_valid = bool(preview.get("valid", false))
	road_preview_error = str(preview.get("error_code", ""))
	var balance := float(preview.get("balance", 0.0))
	if road_preview_valid and road_preview_cost > balance + 0.000001:
		road_preview_valid = false
		road_preview_error = "unaffordable"
	var flags: PackedByteArray = preview.get("cells_valid", PackedByteArray())
	road_preview_cells_valid = flags
	var direction := Vector2i(
		signi(end.x - road_start.x), signi(end.y - road_start.y)
	)
	var cells := mini(length, MAX_ROAD_PREVIEW_CELLS)
	var has_flags := flags.size() > 0
	var good_index := 0
	var bad_index := 0
	for index in cells:
		var cell := road_start + direction * index
		var ground := _road_ground_height(cell)
		var transform := Transform3D(
			Basis(),
			Vector3(
				cell.x + 0.5 * direction.x,
				ground + ROAD_PREVIEW_LIFT_M,
				cell.y + 0.5 * direction.y
			)
		)
		var cell_valid := not has_flags or (index < flags.size() and flags[index] != 0)
		if not road_preview_valid and has_flags and not cell_valid:
			road_preview_bad_multimesh.set_instance_transform(bad_index, transform)
			bad_index += 1
		else:
			road_preview_multimesh.set_instance_transform(good_index, transform)
			good_index += 1
	road_preview_multimesh.visible_instance_count = good_index
	road_preview_bad_multimesh.visible_instance_count = bad_index
	road_preview_material.albedo_color = (
		ROAD_PREVIEW_VALID if road_preview_valid else ROAD_PREVIEW_GREY
	)
	_set_road_modal(_road_run_status_text(), not road_preview_valid)

func _road_run_status_text() -> String:
	if not road_drag_active:
		return _road_tool_hint()
	if road_preview_length <= 0:
		return i18n.t("base.ui.modal.road_run_start", {
			"x": road_start.x,
			"z": road_start.y,
		})
	var state: String
	if road_preview_valid:
		state = i18n.t("base.ui.modal.road_run_valid")
	else:
		state = i18n.t("base.ui.modal.road_run_invalid", {
			"code": road_preview_error if road_preview_error != "" else "invalid",
		})
	return "%s · %s · %s" % [
		i18n.t("base.ui.modal.road_run_preview", {
			"length": i18n.format_int(road_preview_length),
			"cost": i18n.format_float(road_preview_cost, 0),
			"state": state,
		}),
		_road_direction_hint(),
		_road_tier_hint(),
	]

func _commit_road_run() -> bool:
	if not road_drag_active:
		return false
	var end := _road_snap_end(road_start, road_drag_hover)
	if end == road_start:
		_set_modal(i18n.t("base.ui.modal.road_zero_length"), true)
		return false
	var start_cell := road_start
	var end_cell := end
	if road_direction == ROAD_DIRECTION_REVERSE:
		var swap := start_cell
		start_cell = end_cell
		end_cell = swap
	var result := _add_road(
		start_cell.x, start_cell.y, end_cell.x, end_cell.y,
		road_direction != ROAD_DIRECTION_TWO_WAY
	)
	if not bool(result.get("ok", false)):
		# Keep the run armed so the player can adjust it. The bridge refused
		# the whole run and charged nothing.
		return false
	var road: Dictionary = result.get("road", {})
	var id := int(road.get("id", -1))
	road_last_run_ids.clear()
	if id >= 0:
		road_last_run_ids.append(id)
	road_last_run_cost = float(result.get("cost", road_last_add_cost))
	var length := absi(end.x - road_start.x) + absi(end.y - road_start.y)
	_cancel_road_drag_state()
	_set_modal(i18n.t("base.ui.modal.road_run_added", {
		"length": i18n.format_int(length),
		"cost": i18n.format_float(road_last_run_cost, 0),
	}), false)
	_update_hud()
	return true

## Undo the last committed run. Bridge `road_remove` refunds the exact recorded
## charge, so the marker's refund check compares the treasury before and after.
func _undo_road_run() -> bool:
	if road_last_run_ids.is_empty():
		return false
	var before := float(core.economy_state().get("balance", 0.0))
	var removed := 0
	for id in road_last_run_ids:
		if core.road_remove(id):
			removed += 1
	var after := float(core.economy_state().get("balance", 0.0))
	var refunded := maxf(after - before, 0.0)
	var expected := road_last_run_cost
	road_last_run_ids.clear()
	road_last_run_cost = 0.0
	_rebuild_roads()
	_set_modal(i18n.t("base.ui.modal.road_run_undone", {
		"amount": i18n.format_float(refunded, 0),
	}), false)
	_update_hud()
	return removed > 0 and absf(refunded - expected) < 0.01

func _add_road(
	x1: int, z1: int, x2: int, z2: int, one_way := false, tier := ""
) -> Dictionary:
	# A one-way run keeps the same validation, cost, and charge path; only the
	# stored direction differs. `start` is the upstream end. The chosen surface
	# tier scales the charge and is stored on the segment.
	var chosen := road_tier if tier == "" else tier
	var result: Dictionary
	if one_way:
		result = core.road_add_one_way(SEED, x1, z1, x2, z2, 8)
		if bool(result.get("ok", false)) and chosen != "dirt":
			var added: Dictionary = result.get("road", {})
			var added_id := int(added.get("id", -1))
			var upgrade: Dictionary = core.road_set_tier(SEED, added_id, chosen)
			if bool(upgrade.get("ok", false)):
				result["cost"] = float(result.get("cost", 0.0)) \
					+ float(upgrade.get("charge", 0.0))
				result["balance"] = upgrade.get("balance", result.get("balance", 0.0))
				result["road"] = upgrade.get("road", added)
				result["tier"] = chosen
			else:
				core.road_remove(added_id)
				result = upgrade
	else:
		result = core.road_add_tiered(SEED, x1, z1, x2, z2, 8, chosen)
	if not bool(result.get("ok", false)):
		road_last_add_cost = 0.0
		_set_modal(i18n.t("base.ui.modal.road_run_rejected", {
			"code": str(result.get("error_code", "unknown")),
		}), true)
		return result
	road_last_add_cost = float(result.get("cost", 0.0))
	_rebuild_roads()
	_update_hud()
	_refresh_first_hour_guide()
	return result

func _rebuild_roads() -> void:
	for node in road_nodes.values():
		if is_instance_valid(node):
			node.free()
	road_nodes.clear()
	var state: Dictionary = core.roads()
	for road in state.get("roads", []):
		_add_road_node(road)
	_refresh_road_arrows(state.get("roads", []))
	_rebuild_traffic()

func _add_road_node(road: Dictionary) -> void:
	var id := int(road.get("id", -1))
	if id < 0 or road_nodes.has(id):
		return
	var center: PackedFloat32Array = road.get("center", PackedFloat32Array())
	var start: PackedInt32Array = road.get("start", PackedInt32Array())
	var end: PackedInt32Array = road.get("end", PackedInt32Array())
	var width := float(road.get("width_m", 8))
	var length := float(road.get("length_m", 0))
	if center.size() != 2 or start.size() != 2 or end.size() != 2 or length <= 0.0:
		return
	var ground: float = core.world_height_at(SEED, center[0], center[1])
	if ground < 0.0:
		return
	var box := BoxMesh.new()
	if bool(road.get("runs_along_x", false)):
		box.size = Vector3(length + 0.2, 0.2, width)
	else:
		box.size = Vector3(width, 0.2, length + 0.2)
	var tier := str(road.get("tier", "dirt"))
	var node := MeshInstance3D.new()
	node.mesh = box
	node.material_override = road_tier_materials.get(tier, road_material)
	node.position = Vector3(center[0], ground + 0.12, center[1])
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.set_meta("tier", tier)
	road_root.add_child(node)
	if tier == "avenue":
		var line := MeshInstance3D.new()
		line.name = "CentreLine"
		var line_mesh := BoxMesh.new()
		if bool(road.get("runs_along_x", false)):
			line_mesh.size = Vector3(length + 0.1, 0.04, 0.32)
		else:
			line_mesh.size = Vector3(0.32, 0.04, length + 0.1)
		line.mesh = line_mesh
		line.material_override = road_avenue_line_material
		line.position = Vector3(0.0, 0.12, 0.0)
		line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(line)
	road_nodes[id] = node

func _road_ground_point(screen: Vector2) -> Vector2:
	var origin := camera.project_ray_origin(screen)
	var direction := camera.project_ray_normal(screen).normalized()
	for distance in range(0, 600, 2):
		var point := origin + direction * float(distance)
		var height: float = core.world_height_at(SEED, point.x, point.z)
		if height >= 0.0 and point.y <= height + 0.5:
			return Vector2(point.x, point.z)
	return Vector2(mayor_camera.target.x, mayor_camera.target.z)

func _road_node_matches(road: Dictionary) -> bool:
	var id := int(road.get("id", -1))
	var node: MeshInstance3D = road_nodes.get(id)
	if not is_instance_valid(node) or not (node.mesh is BoxMesh):
		return false
	var box := node.mesh as BoxMesh
	var width := float(road.get("width_m", 8))
	var length := float(road.get("length_m", 0))
	if bool(road.get("runs_along_x", false)):
		return absf(box.size.x - (length + 0.2)) < 0.001 and absf(box.size.z - width) < 0.001
	return absf(box.size.x - width) < 0.001 and absf(box.size.z - (length + 0.2)) < 0.001

func _place_at_target() -> bool:
	if _editing_blocked():
		return false
	if not preview_valid or blueprint_mesh == null:
		_set_modal(i18n.t("base.ui.modal.cannot_place", {"error": preview_error}), true)
		return false
	var result: Dictionary = core.world_place_blueprint(
		SEED, blueprint_path, target_x, target_z, rotation_deg
	)
	if not bool(result.get("ok", false)):
		preview_error = str(result.get("error_code", result.get("error", "place_failed")))
		_set_modal(i18n.t("base.ui.modal.placement_failed", {"error": preview_error}), true)
		_update_hud()
		return false
	var placement: Dictionary = result.get("placement", {})
	_add_placement_visual(placement)
	_note_first_hour_placement(placement)
	_refresh_construction_overlay()
	_refresh_night_lights()
	_refresh_condition_overlay()
	if campaign_active:
		_hide_campaign_marker()
	# A stamp keeps the same blueprint armed after a successful copy. The bridge
	# already charged the normal construction cost and created the site above,
	# so stamping has no cheaper or faster path.
	if stamp_mode:
		stamp_count += 1
		_refresh_stamp_ui()
	_set_modal(i18n.t("base.ui.modal.construction_site"), false)
	_refresh_preview(true)
	_refresh_first_hour_guide()
	return true


## Blueprint stamp (docs/100 B-30). Arming never places, charges, or saves; it
## only keeps the currently selected blueprint ready after each successful
## placement. A failed validation or bridge rejection leaves it armed.
func _toggle_stamp_mode() -> bool:
	if stamp_mode:
		return _exit_stamp_mode()
	if mode != "mayor" or _editing_blocked():
		return false
	if blueprint_path.is_empty() or blueprint_mesh == null:
		_set_modal(i18n.t("base.ui.stamp.no_blueprint"), true)
		return false
	if road_mode or zone_mode or bulldoze_mode or lot_mode or bus_mode:
		return false
	stamp_mode = true
	_update_hud()
	return true


func _exit_stamp_mode() -> bool:
	if not stamp_mode:
		return false
	stamp_mode = false
	_update_hud()
	return true


## Chip/button sync. Presentation only; safe before the UI exists.
func _refresh_stamp_ui() -> void:
	if stamp_chip != null:
		stamp_chip.visible = stamp_mode
		if stamp_mode:
			stamp_chip_label.text = i18n.t("base.ui.stamp.chip", {
				"name": _stamp_blueprint_name(),
				"count": i18n.format_int(stamp_count),
			})
	if stamp_button != null:
		stamp_button.text = (
			i18n.t("base.ui.stamp.active") if stamp_mode else i18n.t("base.ui.stamp.button")
		)


func _stamp_blueprint_name() -> String:
	return _starter_display(
		str(blueprint_info.get("id", "")), str(blueprint_info.get("name", "none"))
	)

func _add_placement_visual(placement: Dictionary, site_override: Dictionary = {}) -> void:
	var site := site_override
	if site.is_empty():
		site = _construction_site_for(int(placement.get("id", -1)))
	if site.is_empty() or bool(site.get("complete", false)):
		_add_placement_node(placement)
	else:
		_add_construction_node(placement, site)

func _construction_index() -> Dictionary:
	var index: Dictionary = {}
	var state: Dictionary = core.construction_sites()
	for site in state.get("sites", []):
		index[int(site.get("id", -1))] = site
	return index

func _construction_site_for(id: int) -> Dictionary:
	if id < 0:
		return {}
	var state: Dictionary = core.construction_sites()
	for site in state.get("sites", []):
		if int(site.get("id", -1)) == id:
			return site
	return {}

func _create_placement_pivot(
	placement: Dictionary, material: StandardMaterial3D, y_scale: float
) -> Node3D:
	var id := int(placement.get("id", -1))
	if id < 0 or placed_nodes.has(id):
		return null
	var path := _placement_blueprint_path(placement, blueprint_path)
	var mesh: ArrayMesh = mesh_cache.get(path)
	if mesh == null:
		mesh = core.build_blueprint_mesh(path)
		if mesh.get_surface_count() == 0:
			return null
		mesh_cache[path] = mesh
	var bounds: PackedFloat32Array = placement.get("bounds", PackedFloat32Array())
	var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	if bounds.size() != 3 or center.size() != 3:
		return null
	var pivot := Node3D.new()
	pivot.position = Vector3(center[0], center[1], center[2])
	pivot.rotation_degrees = Vector3(0.0, float(placement.get("rotation_deg", 0)), 0.0)
	pivot.set_meta("placement_id", id)
	pivot.set_meta("upgrade_tier", int(placement.get("upgrade_tier", 0)))
	var mesh_node := MeshInstance3D.new()
	mesh_node.mesh = mesh
	mesh_node.position = Vector3(-bounds[0] * 0.5, 0.0, -bounds[2] * 0.5)
	mesh_node.scale.y = maxf(y_scale, 0.01)
	mesh_node.material_override = material
	pivot.add_child(mesh_node)
	var foundation := float(placement.get("foundation_m", 0.0))
	if foundation > 0.001:
		# Keep the foundation top above the sampled terrain plane. A top that
		# is exactly coplanar with the terrain z-fights across the whole lot;
		# the 2 cm plinth is hidden at the building edge and removes the fight.
		var foundation_height := foundation + 0.02
		var box := BoxMesh.new()
		box.size = Vector3(bounds[0], foundation_height, bounds[2])
		var foundation_node := MeshInstance3D.new()
		foundation_node.name = "Foundation"
		foundation_node.mesh = box
		foundation_node.position = Vector3(0.0, 0.01 - foundation * 0.5, 0.0)
		foundation_node.material_override = foundation_material
		pivot.add_child(foundation_node)
	# Tier 0 stays byte/geometry-identical: no extra children, no material
	# duplicate, no y-scale change. An upgraded completed building adds a
	# taller scaled body, storey bands proportional to the tier, a tinted
	# material palette, and a subtle top-corner marker.
	if material == placed_material and y_scale >= 0.999:
		_apply_upgrade_visuals(pivot, placement, mesh_node, bounds)
	return pivot

func _apply_upgrade_visuals(
	pivot: Node3D, placement: Dictionary, mesh_node: MeshInstance3D, bounds: PackedFloat32Array
) -> void:
	var tier := clampi(int(placement.get("upgrade_tier", 0)), 0, 6)
	pivot.set_meta("upgrade_tier", tier)
	if tier <= 0:
		return
	var tint: Color = UPGRADE_TIER_TINTS[tier]
	var material := placed_material.duplicate() as StandardMaterial3D
	material.albedo_color = tint
	if tier >= 5:
		material.metallic = 0.25 if tier == 5 else 0.5
		material.roughness = 0.75 if tier == 5 else 0.45
	mesh_node.material_override = material
	mesh_node.set_meta("upgrade_tier", tier)
	# Each tier raises the body and adds a proportional storey band above it.
	var tier_height_scale := 1.0 + 0.12 * float(tier)
	mesh_node.scale.y = tier_height_scale
	var body_height := bounds[1] * tier_height_scale
	var band_height := maxf(0.5, bounds[1] * 0.10 * float(tier))
	var band_mesh := BoxMesh.new()
	band_mesh.size = Vector3(bounds[0] * 0.88, band_height, bounds[2] * 0.88)
	var band_node := MeshInstance3D.new()
	band_node.name = "UpgradeStoreys"
	band_node.mesh = band_mesh
	band_node.position = Vector3(0.0, body_height + band_height * 0.5, 0.0)
	band_node.material_override = material
	band_node.set_meta("upgrade_tier", tier)
	pivot.add_child(band_node)
	var total_height := body_height + band_height
	var marker_size := maxf(0.35, minf(bounds[0], bounds[2]) * 0.12)
	var marker_mesh := BoxMesh.new()
	marker_mesh.size = Vector3(marker_size, marker_size, marker_size)
	var marker_material := StandardMaterial3D.new()
	marker_material.albedo_color = UPGRADE_TIER_ACCENTS[tier]
	marker_material.roughness = 0.8
	marker_material.metallic = 0.15
	var marker_node := MeshInstance3D.new()
	marker_node.name = "CornerMarker"
	marker_node.mesh = marker_mesh
	marker_node.position = Vector3(
		bounds[0] * 0.42, total_height + marker_size * 0.5, bounds[2] * 0.42
	)
	marker_node.material_override = marker_material
	marker_node.set_meta("upgrade_tier", tier)
	pivot.add_child(marker_node)
	pivot.set_meta("upgrade_visual_tier", tier)
	pivot.set_meta("upgrade_height_scale", tier_height_scale)


## Presentation-only signature of one rendered placement (used by the upgrade
## visuals smoke and read-only diagnostics). Empty when no node exists.
func placement_visual_signature(placement_id: int) -> Dictionary:
	var pivot: Node3D = placed_nodes.get(placement_id, null)
	if pivot == null or not is_instance_valid(pivot):
		return {}
	var tier := int(pivot.get_meta("upgrade_tier", -1))
	var main: MeshInstance3D = null
	if pivot.get_child_count() > 0:
		main = pivot.get_child(0) as MeshInstance3D
	var mesh_scale_y := main.scale.y if main != null else 0.0
	var tint := ""
	if main != null and main.material_override is StandardMaterial3D:
		tint = (main.material_override as StandardMaterial3D).albedo_color.to_html(false)
	var top := 0.0
	var marker := false
	var storeys := false
	for child in pivot.get_children():
		var node := child as MeshInstance3D
		if node == null or node.mesh == null:
			continue
		var aabb: AABB = node.mesh.get_aabb()
		top = maxf(top, node.position.y + (aabb.position.y + aabb.size.y) * absf(node.scale.y))
		if node.name == "CornerMarker":
			marker = true
		elif node.name == "UpgradeStoreys":
			storeys = true
	return {
		"present": true,
		"tier": tier,
		"children": pivot.get_child_count(),
		"mesh_scale_y": snappedf(mesh_scale_y, 0.0001),
		"top": snappedf(top, 0.0001),
		"tint": tint,
		"storeys": storeys,
		"marker": marker,
		"signature": "%d|%d|%.4f|%.4f|%s|%d|%d" % [
			tier,
			pivot.get_child_count(),
			snappedf(mesh_scale_y, 0.0001),
			snappedf(top, 0.0001),
			tint,
			1 if storeys else 0,
			1 if marker else 0,
		],
	}

func _add_placement_node(placement: Dictionary) -> void:
	var pivot := _create_placement_pivot(placement, placed_material, 1.0)
	if pivot == null:
		return
	placed_root.add_child(pivot)
	placed_nodes[int(placement.get("id", -1))] = pivot

func _add_construction_node(placement: Dictionary, site: Dictionary) -> void:
	var id := int(placement.get("id", -1))
	var progress := clampf(float(site.get("progress", 0.0)), 0.02, 0.98)
	var pivot := _create_placement_pivot(placement, construction_material, progress)
	if pivot == null:
		return
	var bounds: PackedFloat32Array = placement.get("bounds", PackedFloat32Array())
	var label := Label3D.new()
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.font_size = 28
	label.position = Vector3(0.0, (bounds[1] if bounds.size() == 3 else 6.0) + 1.2, 0.0)
	label.text = _construction_label(site)
	pivot.add_child(label)
	placed_root.add_child(pivot)
	placed_nodes[id] = pivot
	construction_nodes[id] = {
		"pivot": pivot,
		"mesh": pivot.get_child(0),
		"label": label,
		"placement": placement,
	}

func _construction_label(site: Dictionary) -> String:
	var phase := str(site.get("phase_label", site.get("phase", "Construction")))
	var trade := str(site.get("trade_name", ""))
	var percent := roundi(float(site.get("progress", 0.0)) * 100.0)
	var stall := str(site.get("stall_reason", ""))
	var trade_text := "" if trade == "" else " · " + trade
	if stall != "":
		return "%s%s %d%% · stalled: %s" % [phase, trade_text, percent, stall]
	return "%s%s %d%%" % [phase, trade_text, percent]

func _refresh_construction_visuals() -> void:
	_refresh_construction_overlay()
	if construction_nodes.is_empty():
		return
	var state: Dictionary = core.construction_sites()
	var sites: Dictionary = {}
	for site in state.get("sites", []):
		sites[int(site.get("id", -1))] = site
	var completed_any := false
	for id in construction_nodes.keys().duplicate():
		var entry: Dictionary = construction_nodes[id]
		var site: Dictionary = sites.get(id, {})
		if site.is_empty() or bool(site.get("complete", false)):
			var pivot: Node3D = entry.get("pivot")
			if is_instance_valid(pivot):
				pivot.free()
			placed_nodes.erase(id)
			construction_nodes.erase(id)
			_add_placement_node(entry.get("placement", {}))
			completed_any = true
			continue
		var mesh: MeshInstance3D = entry.get("mesh")
		var label: Label3D = entry.get("label")
		if is_instance_valid(mesh):
			mesh.scale.y = clampf(float(site.get("progress", 0.0)), 0.02, 0.98)
		if is_instance_valid(label):
			label.text = _construction_label(site)
	if completed_any:
		_refresh_night_lights()
		_refresh_condition_overlay()

func _research_next() -> void:
	var state: Dictionary = core.research_state(SEED)
	var nodes: Array = state.get("nodes", [])
	var best := ""
	var best_cost := INF
	for node in nodes:
		if bool(node.get("available", false)) and float(node.get("cost", INF)) < best_cost:
			best = str(node.get("id", ""))
			best_cost = float(node.get("cost", INF))
	if best == "":
		_set_modal(i18n.t("base.ui.modal.research_none"), true)
		return
	var result: Dictionary = core.research_unlock(SEED, best)
	if bool(result.get("ok", false)):
		_set_modal(i18n.t("base.ui.modal.researched", {
			"name": str(result.get("name", best)),
		}), false)
	else:
		_set_modal(i18n.t("base.ui.modal.research_failed", {
			"error": str(result.get("error", "unknown")),
		}), true)
	_update_hud()

func _advance_lifecycle_clock(delta: float) -> void:
	if not lifecycle_clock_enabled or not is_finite(delta) or delta <= 0.0:
		return
	lifecycle_accum_days += delta / LIFECYCLE_SECONDS_PER_DAY
	var days := floori(lifecycle_accum_days)
	if days < 1:
		return
	var population: Dictionary = core.population_state()
	if not bool(population.get("open", false)):
		# Keep at most one day banked so a later population store catches up
		# without replaying the whole paused clock.
		lifecycle_accum_days = minf(lifecycle_accum_days, 1.0)
		return
	var days_to_tick := float(mini(days, LIFECYCLE_MAX_DAYS_PER_TICK))
	var result := _tick_named_lifecycle(days_to_tick)
	if bool(result.get("ok", false)):
		lifecycle_accum_days = maxf(0.0, lifecycle_accum_days - days_to_tick)
	else:
		lifecycle_accum_days = 0.0


func _tick_named_lifecycle(days: float) -> Dictionary:
	if core == null or not is_finite(days) or days < 0.0:
		return {"ok": false, "error_code": "invalid_days"}
	var population: Dictionary = core.population_state()
	if not bool(population.get("open", false)):
		return {"ok": false, "error_code": "no_population"}
	var result: Dictionary = core.named_lifecycle_tick(SEED, days)
	if not bool(result.get("ok", false)):
		var code := str(result.get("error_code", result.get("error", "lifecycle_failed")))
		if code != lifecycle_last_error:
			lifecycle_last_error = code
			push_warning("Named lifecycle tick failed: " + code)
		return result
	lifecycle_last_error = ""
	lifecycle_last_result = result
	lifecycle_days_total += int(floor(days))
	lifecycle_deaths_total += int(result.get("died", 0))
	_update_hud()
	if citizen_visible:
		_update_citizen_panel()
	if building_detail != null and building_detail.is_open():
		_update_building_detail()
	if materialization_visible:
		_step_materialization()
	return result


func _advance_construction(seconds: float, defer_hud := false) -> Dictionary:
	if seconds <= 0.0:
		return {}
	_game_seconds += seconds
	core.construction_set_trades(SEED)
	if construction_clock_mode == "campaign_days" and construction_clock_seconds_per_day > 0.0:
		campaign_clock_days += seconds / construction_clock_seconds_per_day
	var report: Dictionary = core.construction_tick(seconds)
	# The tick is the only completion source. Recording it here (before any HUD
	# work) keeps the announcement tied to the authoritative event, and the
	# coalescing window rides the same simulated clock the tick advances.
	_note_construction_completions(report.get("completed", []))
	flush_construction_announcements()
	core.utilities_refresh(SEED)
	core.services_refresh(SEED)
	core.industry_tick(SEED, seconds)
	core.population_tick(SEED, seconds)
	core.research_tick(SEED, seconds)
	core.economy_tick(SEED, seconds)
	_advance_events_clock(seconds)
	_refresh_construction_visuals()
	_track_stalled_sites(report)
	if bulldoze_mode and not bulldoze_target.is_empty() \
			and not bool(bulldoze_target.get("complete", true)):
		_refresh_bulldoze_target(true)
	# The `_process` loop runs up to eight ticks per frame and marks the HUD
	# dirty instead of rebuilding it per tick; every other caller (input, smoke,
	# save/load) still wants the panel updated immediately.
	if defer_hud:
		hud_dirty = true
	else:
		_update_hud()
	return report


## Drive the stall tracker from one authoritative tick. The report already
## carries the stalled count, so a healthy tick costs one integer check and no
## site enumeration; a stalled tick reads the site list once, the same order
## the overlay and the HUD already pay per tick.
func _track_stalled_sites(report: Dictionary) -> int:
	if core == null:
		return 0
	var sites: Array = []
	if int(report.get("stalled", 0)) > 0:
		var state = core.construction_sites()
		if typeof(state) == TYPE_DICTIONARY:
			sites = (state as Dictionary).get("sites", [])
	var notices: Array = stalled_sites.observe(_game_seconds, sites)
	for notice in notices:
		if notice is Dictionary:
			_announce_stalled_site(notice)
	_refresh_stalled_chip()
	return notices.size()


## One warning toast, anchored to the site's own centre so the notification
## history can fly the camera there. The construction preference owns whether
## it is shown or recorded; the tracker still marks the episode as sent, so a
## suppressed hint never repeats every tick.
func _announce_stalled_site(notice: Dictionary) -> bool:
	var id := int(notice.get("id", -1))
	if id < 0:
		return false
	var placement := _placement_record(_placement_records([id]), id)
	var name := str(placement.get("name", "")).strip_edges()
	if name.is_empty():
		name = i18n.t("base.ui.construction.announce.building")
	var code := str(notice.get("code", "other"))
	var focus := _placement_toast_focus(placement)
	var text: String = i18n.t("base.ui.stalled.toast.%s" % code, {"name": name})
	_last_stalled_notice = {
		"id": id,
		"reason": str(notice.get("reason", "")),
		"code": code,
		"seconds": float(notice.get("seconds", 0.0)),
		"text": text,
		"focus": focus,
	}
	var shown := _show_campaign_toast(
		text, CAMPAIGN_TOAST_SECONDS, "warning", "construction", focus
	)
	_last_stalled_notice["shown"] = shown
	return shown


## Passive count chip plus its focusable action button: visible only while at
## least one site is stalled and photo mode is off. The count label keeps its
## passive text until the player inspects a site; then it appends the focused
## index/total and building name. All writes are presentation only.
func _refresh_stalled_chip() -> void:
	if stalled_chip == null:
		return
	var count := stalled_sites.count()
	var photo_active: bool = photo_mode != null and photo_mode.is_active()
	var ids: Array = stalled_sites.ordered_ids() if count > 0 else []
	var focus_index := -1
	if count > 0 and _stalled_focus_id >= 0:
		focus_index = ids.find(_stalled_focus_id)
		if focus_index < 0:
			_stalled_focus_id = -1
			_stalled_focus_name = ""
	var visible_now := count > 0 and not photo_active
	stalled_chip.visible = visible_now
	if stalled_action_button != null:
		stalled_action_button.visible = visible_now
		stalled_action_button.text = i18n.t("base.ui.stalled.action.button")
		stalled_action_button.accessibility_name = _stalled_a11y_clip(
			i18n.t("base.ui.stalled.action.button_a11y")
		)
		stalled_action_button.accessibility_description = _stalled_a11y_clip(
			i18n.t("base.ui.stalled.action.desc")
		)
	if stalled_chip_a11y != null:
		stalled_chip_a11y.accessibility_name = _stalled_a11y_clip(
			i18n.t("base.ui.stalled.action.a11y_name")
		)
	if not visible_now:
		if stalled_chip_label != null:
			stalled_chip_label.text = ""
		return
	if stalled_chip_label == null:
		return
	var chip_text := ""
	if focus_index >= 0 and not _stalled_focus_name.is_empty():
		chip_text = i18n.t("base.ui.stalled.chip_focus", {
			"count": i18n.format_int(count),
			"index": i18n.format_int(focus_index + 1),
			"total": i18n.format_int(ids.size()),
			"name": _stalled_focus_name,
		})
	else:
		chip_text = i18n.t("base.ui.stalled.chip", {
			"count": i18n.format_int(count),
		})
	stalled_chip_label.text = chip_text
	var chip_a11y := _stalled_a11y_clip(chip_text)
	stalled_chip_label.accessibility_name = chip_a11y
	stalled_chip_label.accessibility_description = chip_a11y


## Clip dynamic stalled copy to the bounded screen-reader budget (120 chars).
func _stalled_a11y_clip(text: String) -> String:
	var clipped := text.strip_edges()
	if clipped.length() > STALLED_A11Y_LIMIT:
		clipped = clipped.substr(0, STALLED_A11Y_LIMIT)
	return clipped


## Announce one stalled-chip action through the dedicated polite live region.
func _announce_stalled_chip_action(text: String) -> void:
	if stalled_chip_a11y == null:
		return
	var clipped := _stalled_a11y_clip(text)
	stalled_chip_a11y.text = clipped
	stalled_chip_a11y.accessibility_name = _stalled_a11y_clip(
		i18n.t("base.ui.stalled.action.a11y_name")
	)
	stalled_chip_a11y.accessibility_description = clipped
	stalled_chip_a11y.accessibility_live = A11Y_LIVE_POLITE


## Focus the next currently stalled site in ascending site id order, wrapping
## after the last, through the same camera anchor path as the toast history.
## Zero stalled sites is a graceful no-op with a polite status line. Returns
## true only when a site was focused. Presentation only: no bridge/store write.
func _activate_stalled_site() -> bool:
	if core == null or stalled_sites == null:
		return false
	if _editing_blocked():
		return false
	var ids: Array = stalled_sites.ordered_ids()
	var total := ids.size()
	if total <= 0:
		_stalled_focus_id = -1
		_stalled_focus_name = ""
		var none_text: String = i18n.t("base.ui.stalled.action.none")
		_last_stalled_action = {
			"ok": false,
			"none": true,
			"id": -1,
			"index": 0,
			"total": 0,
			"wrapped": false,
			"text": none_text,
			"focus": {},
		}
		_announce_stalled_chip_action(none_text)
		_refresh_stalled_chip()
		return false
	var current := ids.find(_stalled_focus_id)
	var next_index := 0 if current < 0 else (current + 1) % total
	var wrapped := current >= 0 and next_index == 0
	var id := int(ids[next_index])
	var placement := _placement_record(_placement_records([id]), id)
	var site_name := str(placement.get("name", "")).strip_edges()
	if site_name.is_empty():
		site_name = i18n.t("base.ui.construction.announce.building")
	var code := stalled_sites.reason_for(id)
	if code.is_empty():
		code = "other"
	var focus := _placement_toast_focus(placement)
	var focus_was_button := false
	if stalled_action_button != null and is_instance_valid(stalled_action_button) \
			and get_viewport() != null:
		focus_was_button = get_viewport().gui_get_focus_owner() == stalled_action_button
	var focused := false
	if not focus.is_empty():
		focused = focus_notification(focus)
	_stalled_focus_id = id
	_stalled_focus_name = site_name
	var index_number := next_index + 1
	var toast_line: String = i18n.t(
		"base.ui.stalled.toast.%s" % code, {"name": site_name}
	)
	var hint: String = i18n.t("base.ui.stalled.action.hint", {
		"index": i18n.format_int(index_number),
		"total": i18n.format_int(total),
		"text": toast_line,
	})
	_last_stalled_action = {
		"ok": focused,
		"none": false,
		"id": id,
		"index": index_number,
		"total": total,
		"wrapped": wrapped,
		"name": site_name,
		"code": code,
		"text": hint,
		"focus": focus,
		"focused": focused,
		"instant": bool(_last_toast_focus.get("instant", false)),
	}
	_announce_stalled_chip_action(hint)
	_refresh_stalled_chip()
	if focus_was_button and stalled_action_button != null \
			and is_instance_valid(stalled_action_button) \
			and stalled_action_button.is_visible_in_tree():
		stalled_action_button.grab_focus()
	return focused


## The last stall line this session emitted, for the smoke and the HUD.
func last_stalled_notice() -> Dictionary:
	return _last_stalled_notice.duplicate(true)


## The last actionable-chip result, for the smoke and the HUD.
func last_stalled_action() -> Dictionary:
	return _last_stalled_action.duplicate(true)


## Forget every stalled episode, its chip, and the action cursor. Called
## wherever the city identity changes (setup, load, New City): a reloaded
## still-stalled site earns a fresh threshold instead of replaying an old toast.
func _reset_stalled_sites() -> void:
	stalled_sites.reset()
	_last_stalled_notice = {}
	_last_stalled_action = {}
	_stalled_focus_id = -1
	_stalled_focus_name = ""
	_refresh_stalled_chip()


func _refresh_construction_clock_state() -> Dictionary:
	var state: Dictionary = core.construction_time_scale_state()
	if bool(state.get("ok", false)):
		construction_clock_mode = str(state.get("mode", "developer_seconds"))
		construction_clock_seconds_per_day = float(state.get("seconds_per_game_day", 0.0))
		construction_clock_checksum = str(state.get("checksum", ""))
	else:
		var code := str(state.get("error_code", "clock_state_failed"))
		if code != construction_clock_last_error:
			construction_clock_last_error = code
			push_warning("Construction clock state failed: " + code)
	return state


func _construction_clock_text() -> String:
	if construction_clock_mode == "campaign_days":
		return i18n.t("base.ui.hud.clock_campaign", {
			"seconds": i18n.format_float(construction_clock_seconds_per_day, 0),
			"day": i18n.format_int(floori(campaign_clock_days)),
		})
	return i18n.t("base.ui.hud.clock_developer")


func _toggle_construction_clock() -> bool:
	var next_mode := "developer" if construction_clock_mode == "campaign_days" else "campaign"
	var seconds := 0.0 if next_mode == "developer" else CAMPAIGN_SECONDS_PER_DAY
	var result: Dictionary = core.set_construction_time_scale(next_mode, seconds)
	if not bool(result.get("ok", false)):
		var code := str(result.get("error_code", result.get("error", "clock_failed")))
		if code != construction_clock_last_error:
			construction_clock_last_error = code
			push_warning("Construction clock change failed: " + code)
		return false
	construction_clock_last_error = ""
	construction_clock_mode = str(result.get("mode", "developer_seconds"))
	construction_clock_seconds_per_day = float(result.get("seconds_per_game_day", 0.0))
	construction_clock_checksum = str(result.get("checksum", ""))
	if construction_clock_mode == "campaign_days":
		campaign_clock_days = 0.0
	_update_hud()
	return true

func _toggle_crew() -> void:
	var summary: Dictionary = core.construction_summary()
	var capacity := int(summary.get("crew_capacity", 4))
	var next := 0 if capacity > 0 else 4
	if core.construction_set_crew(next):
		_set_modal(i18n.t("base.ui.modal.crew", {"count": next}), false)
	_update_hud()

func _refresh_construction_overlay() -> Dictionary:
	construction_visuals_refresh_accum = 0.0
	if construction_visual_root == null or core == null:
		return {}
	construction_visual_root.bind(core)
	construction_visual_root.bind_camera(camera if camera != null else mayor_camera)
	return construction_visual_root.refresh()


## Throttled camera-move/zoom refresh for the distance-culled construction
## overlay. Construction ticks still refresh phases through
## `_refresh_construction_visuals()`; this only keeps the visible site set in
## step with a panning or zooming camera without a per-frame store read.
func _tick_construction_visuals(delta: float) -> void:
	if construction_visual_root == null or core == null:
		return
	construction_visuals_refresh_accum += delta
	if construction_visuals_refresh_accum >= CONSTRUCTION_VISUALS_REFRESH_SECONDS:
		_refresh_construction_overlay()


## Throttled camera-move/aging refresh for the condition wear overlay. Repair,
## load, upgrade, move, and bulldoze call `_refresh_condition_overlay()`
## directly so a state change never waits for the next 1 s tick.
func _tick_condition_visuals(delta: float) -> void:
	if condition_visual_root == null or core == null:
		return
	condition_visuals_refresh_accum += delta
	if condition_visuals_refresh_accum >= CONDITION_VISUALS_REFRESH_SECONDS:
		_refresh_condition_overlay()


func _refresh_night_lights() -> Dictionary:
	if night_lights == null or core == null:
		return {}
	night_lights_refresh_accum = 0.0
	return night_lights.refresh()

func _refresh_condition_overlay() -> Dictionary:
	condition_visuals_refresh_accum = 0.0
	if condition_visual_root == null or core == null:
		return {}
	condition_visual_root.bind(core)
	condition_visual_root.bind_camera(camera if camera != null else mayor_camera)
	return condition_visual_root.refresh()

func _clear_placed_nodes() -> void:
	for node in placed_nodes.values():
		if is_instance_valid(node):
			node.free()
	placed_nodes.clear()
	construction_nodes.clear()
	if construction_visual_root != null:
		construction_visual_root.clear()
	if condition_visual_root != null:
		condition_visual_root.clear()

func _clear_placements() -> void:
	if _editing_blocked():
		return
	_clear_selection()
	_clear_placed_nodes()
	core.world_clear_placements()
	_refresh_night_lights()
	_refresh_industry_visuals()
	_refresh_utility_visuals()
	_refresh_service_visuals()
	_set_modal("", false)
	_refresh_preview(true)
	_update_hud()

## Esc with no modal, panel, or mode consuming it opens the pause overlay.
## The overlay pauses the tree and owns the keyboard until Resume/Main Menu.
func _open_pause_menu() -> bool:
	if pause_menu == null:
		return false
	if not pause_menu.open():
		return false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	return true


## Save hook handed to the pause overlay. The world still owns persistence and
## the F5 modal; the overlay only reports the boolean result.
func _pause_save_now() -> bool:
	return _save_world()


## Pause-menu Save to slot. The world owns the path; the overlay only reports
## the slot. A failed save restores the previously selected slot and path.
func _pause_save_to_slot(slot: int) -> int:
	var previous := selected_slot
	var previous_path := save_path
	_select_slot(slot)
	if _save_world(false):
		return selected_slot
	AppState.set_slot(previous)
	_select_slot(previous)
	save_path = previous_path
	return 0

## Pause-menu Save As. The dialog chose the slot and name; the world owns the
## same durable write, name sidecar, population/day sidecar, and thumbnail as
## every other save. The chosen slot becomes current so the next quick Save
## writes here instead of advancing the cycle.
func _pause_save_as(slot: int, name: String) -> int:
	if explicit_save:
		return 0
	var target := AppState.clamp_slot(slot)
	var previous := selected_slot
	var previous_path := save_path
	_select_slot(target)
	if not _save_world(false, true):
		AppState.set_slot(previous)
		_select_slot(previous)
		save_path = previous_path
		return 0
	SaveSlots.write_meta(world_root, target, name)
	_touch_slot_info()
	return target


## Snapshot for the Save As dialog: occupancy plus the name and population/day
## sidecars. Present but unreadable saves still count as occupied.
func _pause_slot_states() -> Array:
	var states: Array = []
	for slot in range(1, AppState.SLOT_COUNT + 1):
		var present := SaveSlots.is_occupied(world_root, slot)
		var meta := SaveSlots.read_meta(world_root, slot)
		var info := SaveSlots.read_info(world_root, slot)
		states.append({
			"slot": slot,
			"present": present,
			"name": SaveSlots.normalize_name(str(meta.get("name", ""))),
			"population": int(info.get("population", -1)),
			"age_days": int(info.get("age_days", -1)),
			"thumb_path": SaveSlots.thumb_path(world_root, slot),
		})
	return states


## Pause-menu dirty read. The same signature comparison the autosave skip uses
## decides whether the quit confirmation names unsaved changes. An untouched
## world reports clean; a load or any edit reports dirty.
func _pause_world_dirty() -> bool:
	return _autosave_should_write()


## Pause-menu Report a problem: the live tick/day, the current save target, and
## the active profile. The bundle writer owns redaction and consent; this only
## names the files the player is already looking at.
func _pause_report_context() -> Dictionary:
	var values := perf_hud_values()
	return {
		"tick": int(values.get("tick", 0)),
		"day": int(values.get("day", 0)),
		"save_path": save_path,
		"settings_path": MenuSettings.active_settings_path(),
		"profile": Profile.active_profile(),
		"locale": i18n.locale(),
	}


## Configure in-game content hot reload (docs/06 §6.4).
##
## The pack root comes from `--resource-packs <dir>` or `user://packs.cfg`
## `[packs] dir=...`. With no root the action still reloads language packs.
## `--hot-reload` polls the configured files once a second and applies a
## change with the same validation and identity rules as the pause action.
func _setup_content_hot_reload(user_args: Array) -> void:
	_content_watch = user_args.has("--hot-reload")
	var raw := _content_arg_value(user_args, "--resource-packs")
	if raw.is_empty():
		raw = _content_pack_dir_setting()
	var resolution := ContentHotReload.resolve_roots(raw)
	if not bool(resolution.get("ok", false)):
		if not raw.strip_edges().is_empty():
			push_warning("world: %s" % str(resolution.get("error", "content pack setup failed")))
		_content_pack_roots = []
	else:
		_content_pack_roots = resolution.get("roots", [])
	_content_reload = ContentHotReload.new()
	_content_reload.configure({
		"roots": _content_pack_roots,
		"language_dir": "",
		"hooks": {
			"apply_tiles": Callable(self, "_apply_content_tiles"),
			"reload_strings": Callable(self, "_reload_content_strings"),
			"refresh_hud": Callable(self, "_update_hud"),
			"clock": Callable(self, "_content_clock"),
		},
	})
	var primed: Dictionary = _content_reload.prime()
	if not bool(primed.get("ok", false)):
		push_warning(
			"world: content pack stack failed to load: %s %s"
			% [str(primed.get("code", "")), str(primed.get("reasons", []))]
		)


## Reload controller status for a smoke or diagnostic.
func content_reload_status() -> Dictionary:
	if _content_reload == null:
		return {"ok": false, "code": "content.no_packs", "reasons": ["no reload controller"]}
	return _content_reload.status()


## Pause-menu action. One toast, one HUD refresh, no save, no clock step.
func _pause_reload_content() -> Dictionary:
	if _content_reload == null:
		return {
			"ok": false,
			"code": "content.no_packs",
			"reasons": ["content reload is not configured"],
		}
	var result: Dictionary = _content_reload.reload()
	var ok := bool(result.get("ok", false))
	if ok:
		_show_campaign_toast(i18n.t("base.ui.pause.reload.toast_ok"), CAMPAIGN_TOAST_SECONDS, "info")
	else:
		_show_campaign_toast(
			i18n.t("base.ui.pause.reload.toast_failed", {
				"code": str(result.get("code", "content.reload_failed")),
			}),
			CAMPAIGN_TOAST_SECONDS,
			"error"
		)
	return result


## Tile side of a hot reload. The world has no voxel chunk meshes today, so a
## node opts in by joining the `voxel_chunk` group with a `ShaderMaterial`
## whose `atlas` parameter is the shared `Texture2DArray`; one pass updates
## every visible chunk material without rebuilding geometry. Returns the number
## of apply passes (0 when there is no chunk to update).
func _apply_content_tiles(overrides: Dictionary) -> int:
	var chunks := get_tree().get_nodes_in_group("voxel_chunk")
	if chunks.is_empty():
		return 0
	var atlas := VoxelMaterials.build_texture_array("off", overrides)
	var applied := 0
	for node in chunks:
		if not (node is MeshInstance3D):
			continue
		var material := (node as MeshInstance3D).material_override
		if material is ShaderMaterial:
			(material as ShaderMaterial).set_shader_parameter("atlas", atlas)
			applied += 1
	return 1 if applied > 0 else 0


func _content_clock() -> int:
	return _sim_ticks


## A language reload resets the pack font to the captured default. Re-apply the
## player's current locale so a pack font survives a string-only reload.
func _reload_content_strings(_language_dir: String, _packs: Array) -> void:
	if i18n != null:
		i18n.set_locale(i18n.locale())


func _tick_content_watch(delta: float) -> void:
	if not _content_watch or _content_reload == null:
		return
	_content_watch_accum += delta
	if _content_watch_accum < 1.0:
		return
	_content_watch_accum = 0.0
	var result: Dictionary = _content_reload.poll()
	if result.is_empty():
		return
	if bool(result.get("ok", false)):
		_show_campaign_toast(i18n.t("base.ui.pause.reload.toast_ok"), CAMPAIGN_TOAST_SECONDS, "info")
	else:
		_show_campaign_toast(
			i18n.t("base.ui.pause.reload.toast_failed", {
				"code": str(result.get("code", "content.reload_failed")),
			}),
			CAMPAIGN_TOAST_SECONDS,
			"error"
		)


func _content_arg_value(args: Array, name: String) -> String:
	for index in args.size():
		var value := str(args[index])
		if value == name and index + 1 < args.size():
			return str(args[index + 1])
		if value.begins_with(name + "="):
			return value.substr(name.length() + 1)
	return ""


## `user://packs.cfg` `[packs] dir=res://packs` opt-in for players/developers.
## The value goes through the same safe `res://` translation as the CLI.
func _content_pack_dir_setting() -> String:
	var config := ConfigFile.new()
	if config.load("user://packs.cfg") != OK:
		return ""
	return str(config.get_value("packs", "dir", ""))


## Pause-menu Restart City. The pause overlay has already dismissed itself and
## unpaused the tree; this marks a fresh campaign and reloads the world scene.
## Saved slots stay untouched until the next save, so a restart is recoverable.
func _pause_restart_city() -> bool:
	AppState.new_city_requested = true
	AppState.resume_requested = false
	var error := get_tree().change_scene_to_file("res://world_placement.tscn")
	if error != OK:
		AppState.new_city_requested = false
		push_error("world: restart failed with error %d" % error)
		return false
	return true


## Pause-menu New City. The overlay has already closed, unpaused the tree, and
## armed the one-shot `AppState.new_city_requested` hand-off on the default
## slot. This re-arms the same first-run state the front-end New City action
## does (the editor objective card and this slot's first-hour store), then
## reloads the world so the fresh city boots through `_ready`'s new-city path:
## campaign mode, the welcome modal, the first-hour guide, and the intro.
func _pause_new_city() -> bool:
	Profile.clear_onboarding()
	FirstHourGuide.clear_stored(AppState.selected_slot)
	AppState.resume_requested = false
	AppState.new_city_requested = true
	var error := get_tree().change_scene_to_file("res://world_placement.tscn")
	if error != OK:
		AppState.new_city_requested = false
		push_error("world: new city failed with error %d" % error)
		return false
	return true

func _save_world(show_success_modal := true, allow_thumbnail_fallback := false) -> bool:
	# A manual save waits for a running autosave write instead of refusing.
	if _async_save_token != 0:
		_join_async_save()
	if _save_in_flight:
		return false
	_save_in_flight = true
	_set_save_state("saving")
	var result: Dictionary = core.world_save(save_path)
	var ok := bool(result.get("ok", false))
	if ok:
		_save_failed = false
		_last_save_unix = int(Time.get_unix_time_from_system())
		_last_save_signature = str(core.world_state_signature())
		_set_save_state("saved")
		_touch_slot_meta()
		_capture_slot_thumbnail(allow_thumbnail_fallback)
		if show_success_modal:
			_set_modal(i18n.t("base.ui.modal.saved", {
			"placements": core.world_placement_count(),
			"edits": core.terrain_delta_count(),
			"sites": int(result.get("construction_sites", 0)),
			"roads": core.road_count(),
			"lots": core.lot_count(),
			"settlements": core.settlement_count(),
				"path": save_path,
			}), false)
	else:
		_save_failed = true
		_set_save_state("failed")
		_set_modal(
			i18n.t("base.ui.modal.save_failed", {
				"error": str(result.get("error_code", result.get("error", ""))),
			}) + " " + i18n.t("base.ui.save.retry"),
			true
		)
	_update_hud()
	_save_in_flight = false
	return ok


## Start the durable write on a bridge worker. Serialization stays on the main
## thread; the ~20 ms fsync/rename no longer blocks a frame.
func _save_world_async(show_success_modal := false) -> bool:
	if _save_in_flight or _async_save_token != 0:
		return false
	_save_in_flight = true
	_set_save_state("saving")
	var result: Dictionary = core.world_save_prepare(save_path)
	if not bool(result.get("ok", false)):
		_finish_save_failure(result)
		return false
	var token := int(result.get("token", 0))
	if token == 0 or int(core.world_save_start(token)) != 0:
		core.world_save_discard(token)
		_finish_save_failure({"error_code": "save.busy", "error": "save write busy"})
		return false
	_async_save_token = token
	_async_save_target = save_path
	_async_save_show_modal = show_success_modal
	_async_save_result = result
	return true


## Poll the worker each frame; commit the success/failure state exactly once.
func _tick_async_save() -> void:
	if _async_save_token == 0:
		return
	var poll: Dictionary = core.world_save_poll(_async_save_token)
	var state := str(poll.get("state", "pending"))
	if state == "pending":
		return
	var token := _async_save_token
	_async_save_token = 0
	if state == "done":
		_finish_save_success(_async_save_show_modal)
	else:
		_finish_save_failure(poll)
	core.world_save_discard(token)


## Block the call briefly until a pending worker finishes. Used only by manual
## saves and exit, where the user is already waiting for a durable result.
func _join_async_save() -> void:
	var waited := 0
	while _async_save_token != 0 and waited < 500:
		_tick_async_save()
		if _async_save_token == 0:
			break
		OS.delay_msec(2)
		waited += 1
	if _async_save_token != 0:
		var token := _async_save_token
		_async_save_token = 0
		core.world_save_discard(token)
		_finish_save_failure({"error_code": "save.timeout", "error": "save write timed out"})


func _finish_save_success(show_success_modal: bool) -> void:
	_save_failed = false
	_last_save_unix = int(Time.get_unix_time_from_system())
	_last_save_signature = str(core.world_state_signature())
	_set_save_state("saved")
	_touch_slot_meta()
	_touch_slot_info()
	_capture_slot_thumbnail()
	if show_success_modal:
		_set_modal(i18n.t("base.ui.modal.saved", {
			"placements": core.world_placement_count(),
			"edits": core.terrain_delta_count(),
			"sites": int(_async_save_result.get("construction_sites", 0)),
			"roads": core.road_count(),
			"lots": core.lot_count(),
			"settlements": core.settlement_count(),
			"path": _async_save_target,
		}), false)
	_update_hud()
	_save_in_flight = false


func _finish_save_failure(result: Dictionary) -> void:
	_save_failed = true
	_set_save_state("failed")
	_set_modal(
		i18n.t("base.ui.modal.save_failed", {
			"error": str(result.get("error_code", result.get("error", ""))),
		}) + " " + i18n.t("base.ui.save.retry"),
		true
	)
	_update_hud()
	_save_in_flight = false


func _exit_tree() -> void:
	# Scene cleanup clears photo mode and its presentation-only time override
	# before the nodes and day/night environment go away.
	if photo_mode != null and photo_mode.is_active():
		photo_mode.exit()
	if day_night != null:
		day_night.restore_override()
	if MenuSettings.autosave_bus.changed.is_connected(_on_autosave_setting_changed):
		MenuSettings.autosave_bus.changed.disconnect(_on_autosave_setting_changed)
	if _async_save_token != 0:
		_join_async_save()


## Apply a Settings cadence change to this running session. The accumulator is
## reset so a shorter interval starts a fresh window instead of inheriting the
## time already spent under the old cadence. Off only stops future ticks: an
## in-flight async write keeps its token and is finished by `_tick_async_save`.
## This never schedules a write; a save happens only from `_process` or an
## explicit manual-save action.
func _on_autosave_setting_changed(seconds: int) -> void:
	_autosave_interval = maxf(0.0, float(seconds))
	_autosave_accum = 0.0
	_autosave_enabled = _autosave_allowed and _autosave_interval > 0.0


## True when the periodic autosave should write: never skip a failed target,
## the first save of a fresh/loaded world, or a state whose signature moved.
func _autosave_should_write() -> bool:
	if _save_failed:
		return true
	if _last_save_signature.is_empty():
		return true
	return str(core.world_state_signature()) != _last_save_signature


func _save_time_text() -> String:
	var unix := _last_save_unix if _last_save_unix > 0 else int(Time.get_unix_time_from_system())
	var bias := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var local := Time.get_datetime_dict_from_unix_time(unix + bias)
	return "%02d:%02d" % [int(local.get("hour", 0)), int(local.get("minute", 0))]


func _set_save_state(state: String) -> void:
	if _save_status_label == null:
		return
	match state:
		"saving":
			_save_status_label.text = i18n.t("base.ui.save.saving")
			_save_status_label.add_theme_color_override("font_color", Color(0.8, 0.85, 0.95))
			_save_indicator_remaining = SAVE_INDICATOR_SECONDS
		"saved":
			_save_status_label.text = i18n.t("base.ui.save.saved", {
				"time": _save_time_text(),
				"slot": str(AppState.clamp_slot(selected_slot)),
			})
			_save_status_label.add_theme_color_override("font_color", Color(0.6, 0.95, 0.65))
			_save_indicator_remaining = SAVE_INDICATOR_SECONDS
		"failed":
			_save_status_label.text = i18n.t("base.ui.save.failed")
			_save_status_label.add_theme_color_override("font_color", Color(1.0, 0.55, 0.45))
	_save_status_label.visible = true


func _tick_save_indicator(delta: float) -> void:
	if _save_status_label == null or not _save_status_label.visible:
		return
	if _save_failed:
		return
	_save_indicator_remaining -= delta
	if _save_indicator_remaining <= 0.0:
		_save_status_label.visible = false


## Headless contract for the unchanged-world autosave skip.
##
## Proves a clean world does not write, an edit re-arms the write, a failed
## save never suppresses the next attempt, a manual save always writes, and a
## load starts dirty again. Prints
## `AUTOSAVE_DIRTY status=ok checks=N skipped=1 saved=1`.
func _run_autosave_dirty_smoke() -> void:
	i18n.set_locale("en")
	var checks := 0
	var failure := ""
	var skipped := 0
	var saved := 0
	if not _ensure_blueprint():
		failure = "blueprint"
	var placed: Dictionary = core.world_place_blueprint(
		SEED, blueprint_path, FIXTURE_X, FIXTURE_Z, 0.0)
	checks += 1
	if not bool(placed.get("ok", false)):
		failure = "place"

	# The first save records the signature; the next autosave is a no-op.
	var first := _save_world(false)
	checks += 1
	if not first or _save_failed or _last_save_signature.is_empty():
		failure = "first_save"
	else:
		saved += 1
	checks += 1
	if failure == "" and _autosave_should_write():
		failure = "clean_dirty"
	if failure == "":
		_autosave_enabled = true
		_autosave_accum = 0.0
		_process(_autosave_interval if _autosave_interval > 0.0 else AUTOSAVE_SECONDS)
		skipped = _autosave_skips
	checks += 1
	if failure == "" and skipped != 1:
		failure = "process_skip"

	# Any saved-state change re-arms the write.
	var state: Dictionary = core.world_placements()
	var ids: Array = state.get("placements", [])
	var removed := false
	if not ids.is_empty():
		removed = core.world_remove_placement(int(ids[0].get("id", -1)))
	checks += 1
	if not removed:
		failure = "edit_remove"
	checks += 1
	if failure == "" and not _autosave_should_write():
		failure = "edit_not_dirty"

	# A failed save keeps the target dirty instead of silently skipping.
	var good_path := save_path
	var bad_path := good_path.get_basename() + "_dirty_bad.json"
	DirAccess.make_dir_recursive_absolute(bad_path)
	save_path = bad_path
	var failed := not _save_world(false)
	checks += 1
	if not failed or not _save_failed:
		failure = "failed_save"
	checks += 1
	if failure == "" and not _autosave_should_write():
		failure = "failure_skips"
	save_path = good_path
	var retry := _save_world(false)
	checks += 1
	if not retry or _save_failed:
		failure = "retry"
	checks += 1
	if failure == "" and _autosave_should_write():
		failure = "retry_dirty"

	# A manual save writes even when the signature matches.
	checks += 1
	if not _save_world(true):
		failure = "manual"

	# A load starts dirty so the first autosave after it writes.
	checks += 1
	if failure == "" and not _load_world():
		failure = "load"
	checks += 1
	if failure == "" and not _last_save_signature.is_empty():
		failure = "load_signature"
	DirAccess.remove_absolute(bad_path)

	if failure == "":
		print("AUTOSAVE_DIRTY status=ok checks=%d skipped=%d saved=%d" % [
			checks, skipped, saved])
		get_tree().quit(0)
	else:
		printerr("AUTOSAVE_DIRTY_FAIL %s" % failure)
		print("AUTOSAVE_DIRTY status=error checks=%d skipped=%d saved=%d" % [
			checks, skipped, saved])
		get_tree().quit(1)


func _run_autosave_hitch_smoke() -> void:
	i18n.set_locale("en")
	if not _ensure_blueprint():
		print("AUTOSAVE_HITCH status=error reason=blueprint")
		get_tree().quit(1)
		return
	var placed: Dictionary = core.world_place_blueprint(SEED, blueprint_path, FIXTURE_X, FIXTURE_Z, 0.0)
	if not bool(placed.get("ok", false)):
		print("AUTOSAVE_HITCH status=error reason=place")
		get_tree().quit(1)
		return
	var times := PackedFloat64Array()
	for _run in range(10):
		var started := Time.get_ticks_usec()
		var ok := _save_world(false)
		var elapsed := float(Time.get_ticks_usec() - started) / 1000.0
		if not ok:
			print("AUTOSAVE_HITCH status=error reason=save")
			get_tree().quit(1)
			return
		times.append(elapsed)
	times.sort()
	var median := (times[4] + times[5]) / 2.0
	print("AUTOSAVE_HITCH status=ok runs=%d median_ms=%.2f max_ms=%.2f" % [times.size(), median, times[times.size() - 1]])
	get_tree().quit(0)


## Deterministic async-write contract: prepare writes nothing, the worker
## produces a byte-identical save, a second start is refused while busy, a
## failed target leaves no primary file, and a later save still works.
func _run_async_save_smoke() -> void:
	await get_tree().process_frame
	# Freeze construction/cohort ticks so the sync comparison sees the same
	# state the prepared snapshot captured.
	get_tree().paused = true
	i18n.set_locale("en")
	var checks := 0
	var failure := ""
	var synced := 0
	var busy := 0
	var cleaned := 0
	if not _ensure_blueprint():
		failure = "blueprint"
	var placed: Dictionary = core.world_place_blueprint(
		SEED, blueprint_path, FIXTURE_X, FIXTURE_Z, 0.0)
	checks += 1
	if failure == "" and not bool(placed.get("ok", false)):
		failure = "place"

	var async_path := save_path
	var sync_path := async_path.get_basename() + "_sync.json"
	for path in [async_path, sync_path]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)

	var prepare_started := Time.get_ticks_usec()
	var prepared: Dictionary = core.world_save_prepare(async_path)
	var prepare_ms := float(Time.get_ticks_usec() - prepare_started) / 1000.0
	checks += 1
	if failure == "" and not bool(prepared.get("ok", false)):
		failure = "prepare"
	checks += 1
	if failure == "" and (
			not bool(prepared.get("deferred", false))
			or int(prepared.get("token", 0)) <= 0):
		failure = "token"
	checks += 1
	if failure == "" and FileAccess.file_exists(async_path):
		failure = "prepared_wrote"

	var token := int(prepared.get("token", 0))
	var started: int = int(core.world_save_start(token))
	checks += 1
	if failure == "" and started != 0:
		failure = "start"
	var second: Dictionary = core.world_save_prepare(async_path.get_basename() + "_busy.json")
	var second_token := int(second.get("token", 0))
	checks += 1
	if failure == "" and int(core.world_save_start(second_token)) != 1:
		failure = "busy"
	elif failure == "":
		busy = 1
		core.world_save_discard(second_token)

	var polls := 0
	while polls < 600:
		var poll: Dictionary = core.world_save_poll(token)
		var state := str(poll.get("state", "pending"))
		if state != "pending":
			checks += 1
			if failure == "" and state != "done":
				failure = "poll"
			break
		polls += 1
		await get_tree().process_frame
	if polls >= 600:
		failure = "timeout"
	core.world_save_discard(token)
	checks += 1
	if failure == "" and not FileAccess.file_exists(async_path):
		failure = "missing_file"

	var sync_result: Dictionary = core.world_save(sync_path)
	checks += 1
	if failure == "" and not bool(sync_result.get("ok", false)):
		failure = "sync"
	if failure == "":
		synced = 1 if FileAccess.get_file_as_string(async_path) 			== FileAccess.get_file_as_string(sync_path) else 0
	checks += 1
	if failure == "" and not synced:
		failure = "bytes"

	var bad_path := save_path.get_basename() + "_bad_async.json"
	DirAccess.make_dir_recursive_absolute(bad_path)
	var bad_prepared: Dictionary = core.world_save_prepare(bad_path)
	var bad_token := int(bad_prepared.get("token", 0))
	if bad_token > 0:
		core.world_save_start(bad_token)
		var bad_polls := 0
		while bad_polls < 600:
			var bad_poll: Dictionary = core.world_save_poll(bad_token)
			var bad_state := str(bad_poll.get("state", "pending"))
			if bad_state != "pending":
				checks += 1
				if failure == "" and bad_state != "failed":
					failure = "bad_state"
				break
			bad_polls += 1
			await get_tree().process_frame
		core.world_save_discard(bad_token)
	checks += 1
	if failure == "" and (FileAccess.file_exists(bad_path)
			or FileAccess.file_exists(bad_path + ".tmp")):
		failure = "bad_partial"
	elif failure == "":
		cleaned = 1
	DirAccess.remove_absolute(bad_path)
	if FileAccess.file_exists(bad_path + ".tmp"):
		DirAccess.remove_absolute(bad_path + ".tmp")

	# A normal save after the worker finishes must still work.
	var after: Dictionary = core.world_save(sync_path)
	checks += 1
	if failure == "" and not bool(after.get("ok", false)):
		failure = "after"

	get_tree().paused = false
	if failure == "":
		print("AUTOSAVE_ASYNC status=ok checks=%d synced=%d busy=%d cleaned=%d prepare_ms=%.2f" % [
			checks, synced, busy, cleaned, prepare_ms])
		get_tree().quit(0)
	else:
		get_tree().paused = false
		printerr("AUTOSAVE_ASYNC_FAIL %s" % failure)
		print("AUTOSAVE_ASYNC status=error checks=%d synced=%d busy=%d cleaned=%d prepare_ms=%.2f" % [
			checks, synced, busy, cleaned, prepare_ms])
		get_tree().quit(1)


func _run_autosave_ui_smoke() -> void:
	i18n.set_locale("en")
	var checks := 0
	var failure := ""
	if not _ensure_blueprint():
		failure = "blueprint"
	var placed: Dictionary = core.world_place_blueprint(SEED, blueprint_path, FIXTURE_X, FIXTURE_Z, 0.0)
	checks += 1
	if not bool(placed.get("ok", false)):
		failure = "place"
	var saved := _save_world(false)
	checks += 1
	if not saved or _save_failed or _last_save_unix <= 0:
		failure = "save"
	checks += 1
	if _save_status_label == null or not _save_status_label.visible or not _save_status_label.text.contains("Saved"):
		failure = "saved_label"
	_save_in_flight = true
	var nested := _save_world(false)
	_save_in_flight = false
	checks += 1
	if nested or _save_failed:
		failure = "save_in_flight"
	var good_path := save_path
	var bad_path := good_path.get_basename() + "_bad.json"
	DirAccess.make_dir_recursive_absolute(bad_path)
	save_path = bad_path
	var failed := not _save_world(false)
	checks += 1
	if not failed or not _save_failed or not _save_status_label.text.contains("Save failed"):
		failure = "failed_label"
	var retry := InputEventKey.new()
	retry.physical_keycode = KEY_R
	retry.pressed = true
	save_path = good_path
	_unhandled_input(retry)
	checks += 1
	if _save_failed or not FileAccess.file_exists(save_path):
		failure = "retry"
	checks += 1
	if not _save_status_label.text.contains("Saved"):
		failure = "retry_label"
	DirAccess.remove_absolute(bad_path)
	if failure == "":
		print("AUTOSAVE_UI status=ok checks=%d retry=ok" % checks)
		get_tree().quit(0)
	else:
		printerr("AUTOSAVE_UI_FAIL %s" % failure)
		print("AUTOSAVE_UI status=error checks=%d retry=ok" % checks)
		get_tree().quit(1)

## Bump the sidecar timestamp only when this slot already has a named meta file.
## The editor never creates a name automatically; a plain slot stays unnamed.
## Optional save preview beside the slot (`slot-1.thumb.png`), shown by the
## main menu and the Save As dialog. The capture runs after the save succeeds,
## hides the HUD/pause layers for one forced frame, and records the active
## camera pose in the slot info sidecar. Best effort: a headless or empty
## viewport, or a write failure, leaves the save successful and simply omits
## the image. It never reads simulation state or advances the game clock.
func _capture_slot_thumbnail(allow_fallback := false) -> void:
	if save_path.is_empty():
		return
	var pose := _camera_pose()
	var image: Image = null
	var hidden: Array = []
	for child in get_children():
		if child is CanvasLayer and (child as CanvasLayer).visible:
			(child as CanvasLayer).visible = false
			hidden.append(child)
	if DisplayServer.get_name() != "headless":
		# Draw the world without HUD/pause surfaces, then read the same frame.
		RenderingServer.force_draw()
		image = SaveSlots.capture_viewport(get_viewport())
	for layer in hidden:
		(layer as CanvasLayer).visible = true
	if image == null or image.is_empty():
		if not allow_fallback:
			return
		# Save As always leaves a preview so the picker has a row image even
		# when the viewport cannot be read (headless, hidden window).
		image = Image.create(SaveSlots.THUMB_WIDTH, SaveSlots.THUMB_HEIGHT, false, SaveSlots.PREVIEW_FORMAT)
		image.fill(Color(0.07, 0.09, 0.13, 1.0))
	var slot := slot_index()
	if slot > 0 and save_path == slot_path(slot):
		SaveSlots.write_thumbnail(world_root, slot, image, pose)
	else:
		SaveSlots.write_thumbnail_at(
			save_path.get_basename() + SaveSlots.SLOT_THUMB_SUFFIX, image
		)


## Small stable description of the camera that produced a capture: front-end
## mode, eye position, Euler rotation, and vertical FOV. Rounded so two reads
## of the same pose produce the same sidecar, and never derived from the
## simulation clock.
func _camera_pose() -> Dictionary:
	var active: Camera3D = camera
	if active == null:
		active = mayor_camera
	if active == null:
		return {}
	var transform := active.global_transform
	var euler := transform.basis.get_euler()
	return {
		"mode": "architect" if active == architect_camera else "mayor",
		"position": [
			snappedf(transform.origin.x, 0.001),
			snappedf(transform.origin.y, 0.001),
			snappedf(transform.origin.z, 0.001),
		],
		"rotation": [
			snappedf(euler.x, 0.001),
			snappedf(euler.y, 0.001),
			snappedf(euler.z, 0.001),
		],
		"fov": snappedf(active.fov, 0.01),
	}


func _touch_slot_meta() -> void:
	if explicit_save:
		return
	var slot := slot_index()
	if slot <= 0:
		return
	var path := slot_meta_path(slot)
	if not FileAccess.file_exists(path):
		return
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty() or text.length() > SLOT_META_LIMIT:
		return
	var data = JSON.parse_string(text)
	if not (data is Dictionary):
		return
	data["updated_unix"] = int(Time.get_unix_time_from_system())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(data))
	file.close()


## Sidecar for the picker: population and simulated age, separate from the
## player's name so an unnamed slot still gets numbers and rename/delete keep
## their current semantics. Read-modify-write so the thumbnail pose recorded by
## the capture path survives a later info refresh. Best effort: a write failure
## never fails the save.
func _touch_slot_info() -> void:
	if explicit_save:
		return
	var slot := slot_index()
	if slot <= 0:
		return
	var population := -1
	if core != null:
		var summary: Dictionary = core.city_summary()
		if bool(summary.get("ok", true)):
			population = maxi(0, int(summary.get("population", 0)))
	var age_days := maxi(0, floori(_game_seconds / LIFECYCLE_SECONDS_PER_DAY))
	var values := {
		"version": 1,
		"age_days": age_days,
		"updated_unix": int(Time.get_unix_time_from_system()),
	}
	if population >= 0:
		values["population"] = population
	SaveSlots.merge_info(world_root, slot, values)


func _load_world(from_menu := false) -> bool:
	# A scene/save load must never leave a photo time override or hidden HUD
	# state behind; clear the view-only mode first.
	if photo_mode != null and photo_mode.is_active():
		_exit_photo_mode()
	var source := _load_source_path()
	var result: Dictionary = core.world_load(source, SEED)
	if not bool(result.get("ok", false)):
		var error_code := str(result.get("error_code", result.get("error", "")))
		var message: String = (
			i18n.t("base.ui.campaign.save_corrupt")
			if error_code in ["corrupt_save", "invalid_json"]
			else i18n.t("base.ui.modal.load_failed", {"error": error_code})
		)
		if from_menu:
			# A menu-initiated Continue/Load Game owns the failure: return to
			# the menu with the localized reason instead of leaving a modal in
			# a world that never loaded.
			AppState.menu_load_error = message
			call_deferred("_return_to_menu_after_load_error")
			return false
		_set_modal(message, true)
		_update_hud()
		return false
	_clear_selection()
	_clear_placed_nodes()
	_last_save_signature = ""
	reset_notification_history()
	# A loaded city is not a fresh founding: every site that is already
	# complete becomes the announced baseline, so Continue never replays an
	# old completion line.
	_reset_construction_announcements()
	_reset_stalled_sites()
	_reset_bus_markers()
	_reset_events_state()
	_refresh_events_state(true)
	_reset_achievement_announcements()
	_reset_condition_warnings()
	_reset_land_value_state()
	if tourism_markers != null:
		tourism_markers.clear()
		tourism_markers.set_overlay_visible(false)
	road_last_run_ids.clear()
	road_last_run_cost = 0.0
	_cancel_road_drag_state()
	# A loaded world's zone store replaces the one the last stroke recorded
	# against, so drop that undo record.
	if zone_brush != null:
		zone_brush.clear()
	else:
		_cancel_zone_drag_state()
	# The bridge drops the terraform undo token on load, so the local mirror
	# must forget it too and leave the armed brush.
	if terraform_tool != null:
		terraform_tool.clear()
		_refresh_terraform()
	if pedestrian_tool != null:
		pedestrian_tool.clear()
		_refresh_pedestrian()
	# A loaded city is not a fresh founding: retire a guide left open by an
	# earlier New City and clear its placement cache for the new store.
	if first_hour_guide != null:
		first_hour_guide.close()
	_first_hour_hut_id = -1
	_first_hour_scanned = false
	_first_hour_complete_toasted = false
	_rebuild_roads()
	_rebuild_lots()
	_rebuild_settlements()
	bus_pending_stops.clear()
	bus_drag_active = false
	bus_remove_armed_id = -1
	bus_remove_armed_stop = -1
	if bus_overlay != null:
		bus_overlay.clear_ghost()
		bus_overlay.set_remove_highlight(-1)
	_refresh_bus_overlay(true)
	_refresh_zone_overlay()
	_refresh_industry_visuals()
	_refresh_utility_visuals()
	_refresh_service_visuals()
	streamer.invalidate_all()
	var state: Dictionary = core.world_placements()
	var construction_index := _construction_index()
	for placement in state.get("placements", []):
		_add_placement_visual(
			placement, construction_index.get(int(placement.get("id", -1)), {})
		)
	# Recompute the phase overlay from the restored sites; nothing is stored.
	_refresh_construction_overlay()
	_refresh_night_lights()
	_refresh_condition_overlay()
	if placed_nodes.size() != int(state.get("count", -1)):
		_set_modal(
			i18n.t("base.ui.modal.loaded_mismatch", {
				"placements": core.world_placement_count(),
				"rebuilt": placed_nodes.size(),
			}),
			true
		)
		_update_hud()
		return false
	_set_modal(i18n.t("base.ui.modal.loaded", {
		"placements": core.world_placement_count(),
		"path": source,
	}), false)
	_reload_camera_presets()
	_refresh_preview(true)
	return true


## Deferred because the menu-initiated call runs inside this scene's `_ready`.
## The menu consumes `AppState.menu_load_error` and shows it inline.
func _return_to_menu_after_load_error() -> void:
	var error := get_tree().change_scene_to_file("res://main_menu.tscn")
	if error != OK:
		push_error("world_placement: could not return to the menu (error %d)" % error)


func _set_modal(message: String, is_error: bool) -> void:
	if modal_label == null:
		return
	modal_label.text = message
	modal_label.visible = message != ""
	modal_label.add_theme_color_override(
		"font_color", Color(1.0, 0.55, 0.35) if is_error else Color(0.75, 1.0, 0.75)
	)
	if dashboard_settlement_a11y_status != null:
		dashboard_settlement_a11y_status.accessibility_name = "Settlement status"
		dashboard_settlement_a11y_status.accessibility_description = _a11y_clip(message)
		dashboard_settlement_a11y_status.accessibility_live = (
			A11Y_LIVE_ASSERTIVE if is_error else A11Y_LIVE_POLITE
		)

func _foundation_matches_bounds(node: Node) -> bool:
	if node.get_child_count() < 2:
		return false
	var foundation_node := node.get_child(1) as MeshInstance3D
	if foundation_node == null or not (foundation_node.mesh is BoxMesh):
		return false
	var box := foundation_node.mesh as BoxMesh
	var bounds: PackedFloat32Array = blueprint_info.get("bounds", PackedFloat32Array())
	if bounds.size() != 3:
		return false
	# The foundation top must sit above the placement base; a coplanar top
	# z-fights with the terrain across the whole footprint.
	var foundation_top := foundation_node.position.y + box.size.y * 0.5
	return absf(box.size.x - bounds[0]) < 0.001 and absf(box.size.z - bounds[2]) < 0.001 and foundation_top > 0.001

## Smoke-only: dispatch one synthetic key through the real input handler so the
## dashboard policy bindings are exercised, not just their action helpers.
func _smoke_press_key(code: int, shift := false, alt := false, ctrl := false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.shift_pressed = shift
	event.alt_pressed = alt
	event.ctrl_pressed = ctrl
	event.pressed = true
	_unhandled_input(event)

## Smoke-only contract for the compact editor: a value edit must preserve the
## name, centre, radius, and allowlist it never edits.
func _smoke_policy_preserved(policy: Dictionary, center: Vector2, policy_name: String) -> bool:
	if policy.is_empty():
		return false
	if str(policy.get("name", "")) != policy_name:
		return false
	if absf(float(policy.get("radius_m", 0.0)) - POLICY_DEFAULT_RADIUS_M) > 0.001:
		return false
	if _policy_center(policy.get("center", null)).distance_to(center) > 0.001:
		return false
	var allowlist = policy.get("blueprint_allowlist", null)
	return _policy_allowlist_count(allowlist) == 1 and str(allowlist[0]) == "base:workshop"

func _toggle_controls_help() -> bool:
	if controls_help == null:
		return false
	if controls_help.is_open():
		return _close_controls_help()
	return _open_controls_help()


func _open_controls_help() -> bool:
	if controls_help == null or not controls_help.open():
		return false
	# A captured pointer would hide the cursor and keep looking around behind
	# the modal; release it and restore it on close.
	if mode == "architect" and DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_set_cameras_frozen(true)
	return true


func _close_controls_help() -> bool:
	if controls_help == null or not controls_help.close():
		return false
	_set_cameras_frozen(false)
	if mode == "architect" and DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	return true


## Camera nodes read held keys in their own `_process`; disabling it freezes the
## view without pausing the tree. The simulation, construction, and autosave
## keep running.
func _set_cameras_frozen(frozen: bool) -> void:
	for cam in [mayor_camera, architect_camera]:
		if cam != null:
			cam.process_mode = Node.PROCESS_MODE_DISABLED if frozen else Node.PROCESS_MODE_INHERIT


func _pause_smoke_save() -> bool:
	_pause_smoke_save_calls += 1
	return true


func _pause_smoke_save_slot(slot: int) -> int:
	_pause_smoke_save_slot_target = slot
	return slot


func _pause_smoke_quit() -> void:
	_pause_smoke_quit_calls += 1


## Stub for the New City hand-off: records the call and reports success so the
## smoke never swaps the scene. The menu itself owns the AppState flag.
func _pause_smoke_new_city() -> bool:
	_pause_smoke_new_city_calls += 1
	AppState.resume_requested = false
	AppState.new_city_requested = true
	AppState.set_slot(1)
	return true


func _run_controls_help_smoke() -> void:
	var checks := 0
	var status := "ok"
	var rows := 0
	checks += 1
	if controls_help == null:
		status = "instance"
	if controls_help != null:
		rows = controls_help.row_count()
	if status == "ok":
		# Every rendered key column must be one the world binds (no invention).
		checks += 1
		var unknown: Array = []
		for token in controls_help.key_tokens():
			if not CONTROLS_HELP_KEYS.has(str(token)):
				unknown.append(str(token))
		if not unknown.is_empty():
			status = "keys:" + ",".join(unknown)
	# The brief's key coverage: movement, build, save/load, settlements, help.
	checks += 1
	var tokens: Array = controls_help.key_tokens()
	for required in ["WASD · Shift", "Q / E", "Mouse wheel", "Enter", "Esc",
			"I / U / K", "F1", "F5 / F9", "F10", "? / F12",
			"Shift+M", "Shift+U", "Shift+G", "Shift+T", "F", "Shift+F",
			"O / Shift+O", "F7 / Shift+F7", "F3 / Ctrl+F3", "Ctrl+E",
			"Ctrl+R", "Ctrl+B", "Ctrl+T", "P"]:
		if not tokens.has(required):
			status = "missing:" + required
			break
	# `?` (Shift+/) opens through the real world handler.
	checks += 1
	if not _open_controls_help() or not controls_help.is_open():
		status = "open"
	# Opening the reference never pauses the tree.
	checks += 1
	if get_tree().paused:
		status = "paused"
	# Focus is trapped inside the overlay.
	checks += 1
	if controls_help.focus_owner_path() == "":
		status = "focus"
	# World input is blocked: F1 must not reach the dashboard while open.
	checks += 1
	_smoke_press_key(KEY_F1)
	if dashboard_visible:
		status = "world_input"
	# Scroll keys are consumed by the overlay.
	checks += 1
	if not controls_help.handle_key(KEY_PAGEDOWN):
		status = "scroll"
	# Esc closes and releases focus.
	checks += 1
	_press_help_key(KEY_ESCAPE)
	if controls_help.is_open():
		status = "close"
	checks += 1
	if controls_help.focus_owner_path() != "":
		status = "focus_leak"
	# F12 opens and closes through the same handler.
	checks += 1
	if not _toggle_controls_help() or not controls_help.is_open():
		status = "f12_open"
	checks += 1
	_press_help_key(KEY_F12)
	if controls_help.is_open():
		status = "f12_close"
	# The documented keys still reach the world after the overlay closes.
	checks += 1
	if not _toggle_dashboard() or not dashboard_visible:
		status = "dashboard_key"
	_toggle_dashboard()
	checks += 1
	_toggle_lot_mode()
	if not lot_mode:
		status = "lot_key"
	_toggle_lot_mode()
	checks += 1
	_toggle_road_mode()
	if not road_mode:
		status = "road_key"
	_toggle_road_mode()
	# Accessibility: title, groups, rows all named, bounded descriptions.
	checks += 1
	_open_controls_help()
	var snapshot: Dictionary = controls_help.accessibility_snapshot()
	var a11y_ok := not str((snapshot.get("title", {}) as Dictionary).get("name", "")).is_empty()
	a11y_ok = a11y_ok and not str((snapshot.get("hint", {}) as Dictionary).get("name", "")).is_empty()
	for group in snapshot.get("groups", []):
		var entry: Dictionary = group
		if str(entry.get("name", "")).is_empty() \
			or str(entry.get("description", "")).length() > 160:
			a11y_ok = false
	for row in snapshot.get("rows", []):
		var entry: Dictionary = row
		if str(entry.get("name", "")).is_empty() \
			or str(entry.get("description", "")).is_empty() \
			or str(entry.get("description", "")).length() > 160:
			a11y_ok = false
	if not a11y_ok:
		status = "a11y"
	# Locale parity: the same keys render different English and German text.
	checks += 1
	var en_title := str((snapshot.get("title", {}) as Dictionary).get("name", ""))
	var en_row: String = controls_help.row_text(0)
	i18n.set_locale("de")
	controls_help.configure(i18n)
	var de_snapshot: Dictionary = controls_help.accessibility_snapshot()
	var de_title := str((de_snapshot.get("title", {}) as Dictionary).get("name", ""))
	var de_row: String = controls_help.row_text(0)
	i18n.set_locale("en")
	controls_help.configure(i18n)
	if de_title.is_empty() or de_title == en_title \
		or de_row.is_empty() or de_row == en_row:
		status = "locale"
	# Row count matches the rendered key columns; four documented groups.
	checks += 1
	if rows != controls_help.key_tokens().size() or rows < 16:
		status = "rows"
	checks += 1
	if controls_help.group_ids() != ["movement", "build", "simulation", "system"]:
		status = "groups"
	_close_controls_help()
	print("CONTROLS_HELP status=%s checks=%d rows=%d" % [status, checks, rows])
	get_tree().quit(0 if status == "ok" else 1)


## Drive the overlay's real `_input` handler with a synthetic key so the smoke
## exercises the same path as the running game.
func _press_help_key(code: int, shift := false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.shift_pressed = shift
	event.pressed = true
	controls_help._input(event)


func _run_slot_smoke() -> void:
	var checks := 0
	var problems: PackedStringArray = []
	checks += 1
	if AppState.SLOT_COUNT != 3:
		problems.append("slot_count")
	_select_slot(1)
	checks += 1
	if selected_slot != 1 or slot_path(1).get_file() != "slot-1.json":
		problems.append("slot_path")
	var placed: Dictionary = core.world_place_blueprint(SEED, blueprint_path, FIXTURE_X, FIXTURE_Z, 0.0)
	if not bool(placed.get("ok", false)):
		problems.append("place")
	if not _save_world():
		problems.append("save_slot1")
	checks += 1
	if not FileAccess.file_exists(slot_path(1)):
		problems.append("slot1_file")
	var slot1_text := FileAccess.get_file_as_string(slot_path(1))
	var legacy := _legacy_save_path()
	var legacy_file := FileAccess.open(legacy, FileAccess.WRITE)
	if legacy_file != null:
		legacy_file.store_string(slot1_text)
		legacy_file.close()
	DirAccess.remove_absolute(slot_path(1))
	checks += 1
	if _load_source_path() != legacy:
		problems.append("legacy_fallback")
	if not _load_world():
		problems.append("legacy_load")
	if core.world_placement_count() != 1:
		problems.append("legacy_count")
	checks += 1
	_select_slot(2)
	if save_path != slot_path(2):
		problems.append("slot2_path")
	if not _save_world():
		problems.append("save_slot2")
	checks += 1
	if not FileAccess.file_exists(slot_path(2)) or FileAccess.file_exists(slot_path(1)):
		problems.append("slot_isolation")
	checks += 1
	if AppState.clamp_slot(9) != 3 or AppState.clamp_slot(0) != 1:
		problems.append("clamp")
	checks += 1
	if not _load_world():
		problems.append("slot2_load")
	if core.world_placement_count() != 1:
		problems.append("slot2_count")
	for slot in range(1, AppState.SLOT_COUNT + 1):
		if FileAccess.file_exists(slot_path(slot)):
			DirAccess.remove_absolute(slot_path(slot))
	if FileAccess.file_exists(legacy):
		DirAccess.remove_absolute(legacy)
	_select_slot(1)
	checks += 1
	if slot_index() != 1:
		problems.append("slot_index")
	if problems.is_empty():
		print("SAVE_SLOTS status=ok checks=%d slots=3 current=1" % checks)
		get_tree().quit(0)
	else:
		printerr("SAVE_SLOTS_FAIL " + ",".join(problems))
		print("SAVE_SLOTS status=error checks=%d problems=%s" % [checks, ",".join(problems)])
		get_tree().quit(1)


func _run_time_controls_smoke() -> void:
	i18n.set_locale("en")
	var checks := 0
	var failures: Array[String] = []
	var groups := {
		"pause": true, "rate": true, "focus": true,
		"edit": true, "frozen": true, "server": true, "vote": true,
	}
	var pause_requests: Array = []
	var rate_requests: Array = []
	var vote_requests: Array = []
	if time_controls == null:
		failures.append("cluster_missing")
	else:
		time_controls.pause_requested.connect(func(value: bool) -> void: pause_requests.append(value))
		time_controls.rate_requested.connect(func(value: int) -> void: rate_requests.append(value))
		time_controls.vote_requested.connect(func() -> void: vote_requests.append(true))
	focus_auto_pause_enabled = true
	lifecycle_clock_enabled = true
	get_tree().paused = false
	time_rate = 1
	time_paused = false
	time_pause_reason = ""
	_apply_time_rate(1)
	_refresh_time_controls()
	checks += 1
	if time_controls.is_paused() or time_controls.rate() != 1:
		failures.append("initial_state")
		groups["pause"] = false
		groups["rate"] = false

	# --- Rate multiplies elapsed simulated time on a fixed clock -------------
	var rates: Array = [1, 2, 4]
	var elapsed: Dictionary = {}
	for rate_value in rates:
		_game_seconds = 0.0
		construction_tick_accum = 0.0
		_apply_time_rate(rate_value)
		for _step in 4:
			_process(0.25)
		elapsed[rate_value] = _game_seconds
		checks += 1
		if absf(float(elapsed[rate_value]) - float(rate_value)) > 0.01:
			failures.append("rate_%d_elapsed_%s" % [rate_value, str(elapsed[rate_value])])
			groups["rate"] = false
	if failures.is_empty() and not (
		absf(float(elapsed[1]) * 2.0 - float(elapsed[2])) < 0.01
		and absf(float(elapsed[1]) * 4.0 - float(elapsed[4])) < 0.01
	):
		failures.append("rate_ratio")
		groups["rate"] = false
	checks += 1

	# A construction site gives the freeze a real progress value.
	_apply_time_rate(1)
	var placed: Dictionary = core.world_place_blueprint(
		SEED, blueprint_path, FIXTURE_X, FIXTURE_Z, 0.0)
	checks += 1
	var site_id := int(placed.get("placement", {}).get("id", -1))
	if not bool(placed.get("ok", false)):
		failures.append("place_site")
		groups["frozen"] = false
	var site_before := _construction_site_for(site_id)
	if site_before.is_empty():
		failures.append("site_missing")
		groups["frozen"] = false

	# --- Pause freezes construction and citizen ticks ------------------------
	var frozen_seconds := _game_seconds
	var frozen_progress := float(site_before.get("progress", 0.0))
	var frozen_days := lifecycle_days_total
	_apply_time_pause(true, "manual")
	checks += 1
	if not time_controls.is_paused():
		failures.append("pause_not_visible")
		groups["pause"] = false
		groups["frozen"] = false
	for _step in 8:
		_process(0.5)
	var site_after := _construction_site_for(site_id)
	checks += 1
	if absf(_game_seconds - frozen_seconds) > 0.0001:
		failures.append("pause_clock_moved")
		groups["frozen"] = false
	checks += 1
	if not site_after.is_empty() and absf(float(site_after.get("progress", 0.0)) - frozen_progress) > 0.0001:
		failures.append("pause_progress_moved")
		groups["frozen"] = false
	checks += 1
	if lifecycle_days_total != frozen_days:
		failures.append("pause_citizen_moved")
		groups["frozen"] = false
	checks += 1
	if construction_tick_accum != 0.0:
		failures.append("pause_accum")
		groups["frozen"] = false
	checks += 1
	if not bool(time_controls.snapshot().get("paused_banner_visible", false)):
		failures.append("pause_banner_hidden")
		groups["pause"] = false

	# --- Editing while paused still works ------------------------------------
	var placements_before: int = int(core.world_placement_count())
	var edit_targets := [
		Vector2(FIXTURE_X + 20.0, FIXTURE_Z),
		Vector2(FIXTURE_X, FIXTURE_Z + 20.0),
		Vector2(FIXTURE_X + 20.0, FIXTURE_Z + 20.0),
		Vector2(FIXTURE_X + 40.0, FIXTURE_Z),
	]
	var edit_placed: Dictionary = {}
	for target in edit_targets:
		var attempt: Dictionary = core.world_place_blueprint(
			SEED, blueprint_path, target.x, target.y, 0.0)
		if bool(attempt.get("ok", false)):
			edit_placed = attempt
			break
	checks += 1
	if edit_placed.is_empty() or core.world_placement_count() != placements_before + 1:
		failures.append("paused_place")
		groups["edit"] = false
	var edit_id := int(edit_placed.get("placement", {}).get("id", -1))
	var removed: bool = core.world_remove_placement(edit_id) if edit_id >= 0 else false
	checks += 1
	if not removed or core.world_placement_count() != placements_before:
		failures.append("paused_remove")
		groups["edit"] = false
	checks += 1
	if time_controls.is_paused() == false:
		failures.append("edit_resumed_clock")
		groups["edit"] = false

	# --- Explicit resume continues construction ------------------------------
	_apply_time_pause(false, "manual")
	construction_tick_accum = 0.0
	var resume_seconds := _game_seconds
	for _step in 8:
		_process(0.25)
	var site_resumed := _construction_site_for(site_id)
	checks += 1
	if _game_seconds <= resume_seconds + 0.5:
		failures.append("resume_clock")
		groups["pause"] = false
	checks += 1
	if site_resumed.is_empty() or float(site_resumed.get("progress", 0.0)) <= frozen_progress:
		failures.append("resume_progress")
		groups["frozen"] = false

	# --- Focus loss auto-pauses; focus return never resumes -------------------
	_apply_time_rate(2)
	checks += 1
	if time_controls.rate() != 2 or time_controls.is_paused():
		failures.append("focus_prepare")
		groups["focus"] = false
	_on_application_focus_lost()
	checks += 1
	if not time_paused or time_pause_reason != "focus":
		failures.append("focus_not_paused")
		groups["focus"] = false
	checks += 1
	if not str(time_controls.snapshot().get("paused_banner", "")).contains("focus"):
		failures.append("focus_banner")
		groups["focus"] = false
	_notification(NOTIFICATION_APPLICATION_FOCUS_IN)
	checks += 1
	if not time_paused or time_controls.rate() != 2:
		failures.append("focus_auto_resumed")
		groups["focus"] = false
	checks += 1
	if pause_requests.size() != 0:
		failures.append("focus_command_leak")
		groups["focus"] = false
	_apply_time_pause(false, "manual")

	# --- Server authority: read-only client, vote only when allowed ----------
	_apply_time_rate(1)
	# The world is single-player; temporarily detach its local handlers so the
	# server-mode presses test the component contract (the multiplayer host
	# sends `time_control` and waits for the snapshot instead).
	time_controls.pause_requested.disconnect(_on_time_pause_requested)
	time_controls.rate_requested.disconnect(_on_time_rate_requested)
	time_controls.set_mode("server")
	time_controls.set_server_state(false, 1, false, true, true, false, false, "")
	checks += 1
	var read_only: Dictionary = time_controls.snapshot()
	if bool(read_only.get("can_control", true)) or bool(read_only.get("pause_enabled", true)):
		failures.append("server_control_enabled")
		groups["server"] = false
	checks += 1
	if bool(read_only.get("rate_enabled", {}).get(4, true)):
		failures.append("server_rate_enabled")
		groups["server"] = false
	checks += 1
	var pause_emits_before := pause_requests.size()
	var rate_emits_before := rate_requests.size()
	if time_controls.press_pause():
		failures.append("server_pause_emitted")
		groups["server"] = false
	checks += 1
	if time_controls.press_rate(4):
		failures.append("server_rate_emitted")
		groups["server"] = false
	checks += 1
	if pause_requests.size() != pause_emits_before or rate_requests.size() != rate_emits_before:
		failures.append("server_signal_leak")
		groups["server"] = false
	checks += 1
	if time_controls.rate() != 1 or time_controls.is_paused():
		failures.append("server_local_mutation")
		groups["server"] = false

	# Vote affordance appears only when possible.
	checks += 1
	if not bool(read_only.get("vote_visible", false)) or not bool(read_only.get("vote_enabled", false)):
		failures.append("vote_missing")
		groups["vote"] = false
	if not time_controls.press_vote() or vote_requests.size() != 1:
		failures.append("vote_not_emitted")
		groups["vote"] = false
	checks += 1
	time_controls.set_server_state(false, 1, false, true, true, true, false, "")
	checks += 1
	if bool(time_controls.snapshot().get("vote_visible", true)):
		failures.append("vote_visible_open")
		groups["vote"] = false
	time_controls.set_server_state(false, 1, false, true, true, false, true, "")
	checks += 1
	if bool(time_controls.snapshot().get("vote_visible", true)):
		failures.append("vote_visible_cooldown")
		groups["vote"] = false
	time_controls.set_server_state(false, 1, false, false, true, false, false, "")
	checks += 1
	if bool(time_controls.snapshot().get("vote_visible", true)):
		failures.append("vote_visible_no_permission")
		groups["vote"] = false

	# Admin sends the existing command signals and still never mutates locally.
	time_controls.set_server_state(false, 1, true, true, false, false, false, "")
	time_controls.set_vote_action("pause")
	checks += 1
	var admin: Dictionary = time_controls.snapshot()
	if not bool(admin.get("pause_enabled", false)):
		failures.append("admin_pause_disabled")
		groups["server"] = false
	var admin_rate_before := rate_requests.size()
	checks += 1
	if not time_controls.press_rate(2):
		failures.append("admin_rate_missing")
		groups["server"] = false
	checks += 1
	if rate_requests.size() != admin_rate_before + 1 or int(rate_requests[-1]) != 2:
		failures.append("admin_rate_command")
		groups["server"] = false
	checks += 1
	if time_controls.rate() != 1:
		failures.append("admin_local_mutation")
		groups["server"] = false
	time_controls.set_mode("local")
	time_controls.set_local_state(time_paused, time_rate, time_pause_reason)
	time_controls.set_vote_action("")
	time_controls.pause_requested.connect(_on_time_pause_requested)
	time_controls.rate_requested.connect(_on_time_rate_requested)

	# --- Keyboard and pad ----------------------------------------------------
	var space := InputEventKey.new()
	space.pressed = true
	space.physical_keycode = KEY_SPACE
	checks += 1
	if not _handle_time_control_key(space) or not time_paused:
		failures.append("key_space")
		groups["pause"] = false
	var key_two := InputEventKey.new()
	key_two.pressed = true
	key_two.physical_keycode = KEY_2
	checks += 1
	if not _handle_time_control_key(key_two) or time_paused or time_rate != 2:
		failures.append("key_2")
		groups["rate"] = false
	var lot_was := lot_mode
	lot_mode = true
	checks += 1
	if _handle_time_control_key(key_two):
		failures.append("key_lot_leak")
		groups["rate"] = false
	lot_mode = lot_was
	_apply_time_rate(1)

	checks += 1
	if not time_controls.focus_first() or not time_controls.has_control_focus():
		failures.append("pad_focus")
		groups["pause"] = false
	checks += 1
	if _dispatch_gamepad("ui_accept"):
		failures.append("pad_accept_stolen")
		groups["pause"] = false
	checks += 1
	if not _dispatch_gamepad("ui_cancel") or time_controls.has_control_focus():
		failures.append("pad_cancel")
		groups["pause"] = false

	# --- Clock, a11y, reduced motion ----------------------------------------
	time_controls.set_clock(3, "07:30")
	checks += 1
	var clock_snapshot: Dictionary = time_controls.snapshot()
	if not str(clock_snapshot.get("clock_text", "")).contains("Day 3") \
			or not str(clock_snapshot.get("clock_text", "")).contains("07:30"):
		failures.append("clock_text")
		groups["pause"] = false
	time_controls.set_local_state(true, 1, "manual")
	var voice: Dictionary = time_controls.accessibility_snapshot()
	checks += 1
	if str(voice.get("clock", {}).get("live", "")) != "off" \
			or str(voice.get("paused", {}).get("live", "")) != "polite":
		failures.append("a11y_live")
		groups["pause"] = false
	checks += 1
	if str(voice.get("pause", {}).get("name", "")).is_empty() \
			or str(voice.get("rate_2", {}).get("description", "")).find("2") < 0:
		failures.append("a11y_names")
		groups["pause"] = false
	time_controls.set_local_state(false, 1, "")
	time_controls.press_rate(2)
	checks += 1
	if not str(time_controls.snapshot().get("announcement", "")).contains("2"):
		failures.append("a11y_rate_announce")
		groups["rate"] = false
	checks += 1
	if str(time_controls.snapshot().get("motion", "")) != "instant":
		failures.append("reduced_motion")
		groups["rate"] = false
	_apply_time_rate(1)
	time_controls.set_local_state(time_paused, time_rate, time_pause_reason)

	var ok := failures.is_empty() and checks > 0
	for group in groups.keys():
		if not bool(groups[group]):
			ok = false
	if ok:
		print("TIME_CONTROLS status=ok checks=%d pause=1 rate=1 focus=1 edit=1 frozen=1 server=1 vote=1" % checks)
		get_tree().quit(0)
	else:
		printerr("TIME_CONTROLS_FAIL %s checks=%d" % [",".join(failures), checks])
		print("TIME_CONTROLS status=error checks=%d pause=%d rate=%d focus=%d edit=%d frozen=%d server=%d vote=%d" % [
			checks,
			1 if groups["pause"] else 0,
			1 if groups["rate"] else 0,
			1 if groups["focus"] else 0,
			1 if groups["edit"] else 0,
			1 if groups["frozen"] else 0,
			1 if groups["server"] else 0,
			1 if groups["vote"] else 0,
		])
		get_tree().quit(1)
## Photo mode contract (docs/102 §4, docs/100 F-4y). Boots the live world scene
## and prints exactly one line:
##   PHOTO_MODE status=ok checks=<n> hide=1 freeze=1 camera=1 edit=1 shot=1 restore=1 pad=1
func _run_photo_smoke() -> void:
	var checks := 0
	var status := "ok"
	var hide_ok := false
	var freeze_ok := false
	var camera_ok := false
	var edit_ok := false
	var shot_ok := false
	var restore_ok := false
	var pad_ok := false
	# Filter contract (separate marker so PHOTO_MODE stays byte-compatible).
	var filter_checks := 0
	var filter_status := "ok"
	var cycle_ok := false
	var filter_restore_ok := false
	var caption_ok := true
	var filter_i18n_ok := true
	var instant_ok := false
	# Gallery contract (own marker, so the two older lines stay byte-stable).
	var gallery_checks := 0
	var gallery_status := "ok"
	var gallery_capture_ok := false
	var gallery_list_ok := false
	var gallery_nav_ok := false
	var gallery_delete_ok := false
	var gallery_cancel_ok := false
	var gallery_corrupt_ok := false
	var gallery_pad_ok := false
	var gallery_i18n_ok := true
	# Time-of-day scrub contract (own marker, older lines stay byte-stable).
	var time_checks := 0
	var time_status := "ok"
	var time_day_ok := false
	var time_night_ok := false
	var time_readonly_ok := false
	var time_restore_ok := false
	var time_capture_ok := false
	var time_i18n_ok := false
	var time_pad_ok := false

	_clear_photo_screenshots()
	# Make the perf HUD observable and leave one HUD surface deliberately hidden
	# before entry, so exit must restore a mixed state, not "all visible".
	perf_hud.show_hud(false)
	_build_pad.visible = false
	photo_mode.set_speed(2.0)
	var hud_items := _photo_hud_items()
	var world_items := _photo_world_items()
	var hud_before := _photo_visibilities(hud_items)
	var world_before := _photo_visibilities(world_items)
	var perf_before: bool = perf_hud.is_shown()
	var render_before: String = await _photo_render_checksum()
	# A deliberately non-default look state before entry: the Environment on
	# exit must match this exactly, even after injected drift mid-session.
	day_night_environment.adjustment_enabled = true
	day_night_environment.adjustment_saturation = 0.7
	day_night_environment.adjustment_contrast = 1.15
	var env_prior: Dictionary = photo_mode.environment_snapshot()
	var sim_before := _photo_sim_checksum()
	var camera_distance: float = mayor_camera.distance
	var key := InputEventKey.new()
	key.physical_keycode = KEY_P
	key.pressed = true

	# --- keyboard entry, HUD hide, hint ------------------------------------
	_unhandled_input(key)
	checks += 1
	if not photo_mode.is_active():
		status = "enter"
	checks += 1
	var hidden := true
	for item in hud_items:
		if item != null and is_instance_valid(item) and (item as Node).visible:
			hidden = false
	for item in world_items:
		if item != null and is_instance_valid(item) and (item as Node).visible:
			hidden = false
	hide_ok = hidden and not perf_hud.is_shown()
	if not hide_ok and status == "ok":
		status = "hide"
	checks += 1
	if not photo_mode.hint_visible() \
			or photo_mode.hint_text() != i18n.t("base.ui.photo.hint"):
		if status == "ok":
			status = "hint"
	photo_mode.tick(2.0)
	var hint_held: bool = photo_mode.hint_visible() and is_equal_approx(photo_mode.hint_alpha(), 1.0)
	var fade_span: float = UiMotion.duration(PhotoMode.HINT_FADE_SECONDS)
	photo_mode.tick(1.0 + (fade_span * 0.5 if fade_span > 0.0 else 0.01))
	var hint_fading := false
	if MenuSettings.ensure_reduced_motion_loaded():
		hint_fading = not photo_mode.hint_visible() or photo_mode.hint_alpha() <= 1.0
	else:
		hint_fading = photo_mode.hint_visible() and photo_mode.hint_alpha() < 1.0
	photo_mode.tick(1.0)
	checks += 1
	if not hint_held or not hint_fading or photo_mode.hint_visible():
		if status == "ok":
			status = "hint_lifetime"

	# --- colour filters: entry reset, cycle order, caption, i18n, instant ---
	# Entry always starts on None, caption hidden, and the swap is unconditional
	# (fade span 0), so Reduced motion has nothing to shorten.
	instant_ok = photo_mode.filter_fade_seconds() == 0.0 \
		and photo_mode.filter_id() == "none" \
		and not photo_mode.filter_caption_visible()
	filter_checks += 1
	if not instant_ok:
		filter_status = "instant"
	var key_g := InputEventKey.new()
	key_g.physical_keycode = KEY_G
	key_g.pressed = true
	var filter_order: Array = []
	for _step in PhotoMode.FILTERS.size():
		_unhandled_input(key_g)
		filter_order.append(photo_mode.filter_id())
		filter_checks += 1
		if photo_mode.filter_id() == "none":
			if photo_mode.filter_caption_visible():
				caption_ok = false
			continue
		var filter_name: String = i18n.t(
			"base.ui.photo.filter.%s" % photo_mode.filter_id()
		)
		var expected_caption: String = i18n.t(
			"base.ui.photo.filter.caption", {"name": filter_name}
		)
		if not photo_mode.filter_caption_visible() \
				or photo_mode.filter_caption_text() != expected_caption:
			caption_ok = false
		if expected_caption.contains("!") or filter_name.is_empty():
			filter_i18n_ok = false
	filter_checks += 1
	cycle_ok = filter_order == ["warm", "cool", "sepia", "mono", "none"]
	if not cycle_ok and filter_status == "ok":
		filter_status = "cycle"
	# EN/DE must actually differ, and both must be non-empty and formattable.
	var german = WorldI18n.new("de")
	for id in ["warm", "cool", "sepia", "mono"]:
		var filter_key := "base.ui.photo.filter.%s" % id
		var en: String = i18n.t(filter_key)
		var de: String = german.t(filter_key)
		if en.is_empty() or de.is_empty() or en.contains("!") or de.contains("!"):
			filter_i18n_ok = false
	if i18n.t("base.ui.photo.filter.mono") == german.t("base.ui.photo.filter.mono"):
		filter_i18n_ok = false
	if not german.t("base.ui.photo.filter.caption").contains("{name}") \
			or german.t("base.ui.photo.filter.caption").format(
				{"name": german.t("base.ui.photo.filter.mono")}
			) != "Filter · Monochrom":
		filter_i18n_ok = false
	filter_checks += 1
	if not caption_ok and filter_status == "ok":
		filter_status = "caption"
	if not filter_i18n_ok and filter_status == "ok":
		filter_status = "i18n"
	# Presentation only: cycling every filter changes no simulation checksum.
	filter_checks += 1
	if _photo_sim_checksum() != sim_before:
		filter_status = "sim"
	# Drive the look somewhere else, then let exit put it back exactly.
	day_night_environment.adjustment_enabled = false
	day_night_environment.adjustment_saturation = 0.0
	day_night_environment.adjustment_contrast = 1.0
	day_night_environment.ambient_light_energy = 0.05

	# --- sim clock frozen while the mode is active -------------------------
	var seconds_before := _game_seconds
	var accum_before := construction_tick_accum
	_process(0.5)
	checks += 1
	freeze_ok = photo_mode.is_active() \
		and _game_seconds == seconds_before \
		and construction_tick_accum == accum_before
	if not freeze_ok and status == "ok":
		status = "freeze"

	# --- camera stays live -------------------------------------------------
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	mayor_camera._unhandled_input(wheel)
	checks += 1
	camera_ok = photo_mode.is_active() and mayor_camera.current \
		and mayor_camera.distance < camera_distance
	if not camera_ok and status == "ok":
		status = "camera"

	# --- editing refused ---------------------------------------------------
	var placements_before: int = core.world_placement_count()
	var place_refused := not _place_at_target()
	var architect_refused := not _enter_architect()
	var mode_after := mode
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	_unhandled_input(click)
	checks += 1
	edit_ok = place_refused and architect_refused and mode_after == "mayor" \
		and core.world_placement_count() == placements_before \
		and not _dispatch_gamepad("ui_accept")
	if not edit_ok and status == "ok":
		status = "edit"

	# --- gallery: no photos and a folder that does not exist ----------------
	# Both are normal states: zero rows, the empty line, no error, and every
	# action is a quiet no-op instead of a crash.
	gallery_checks += 1
	var zero_ok: bool = _open_photo_gallery()
	var zero_snapshot: Dictionary = photo_gallery.snapshot()
	zero_ok = zero_ok and int(zero_snapshot.get("count", -1)) == 0 \
		and bool(zero_snapshot.get("empty_visible", false)) \
		and photo_gallery.focused_index() == -1 \
		and photo_gallery.move_selection(1) == -1 \
		and not photo_gallery.preview() \
		and not photo_gallery.request_delete() \
		and photo_gallery.back() == "gallery" \
		and not photo_gallery.is_open()
	if not zero_ok and gallery_status == "ok":
		gallery_status = "zero"
	gallery_checks += 1
	var missing_gallery := PhotoGallery.new()
	missing_gallery.setup(self, i18n, "user://photo_gallery_missing")
	var missing_ok: bool = missing_gallery.open() \
		and int(missing_gallery.snapshot().get("count", -1)) == 0 \
		and bool(missing_gallery.snapshot().get("empty_visible", false)) \
		and missing_gallery.back() == "gallery"
	missing_gallery.dispose()
	if not missing_ok and gallery_status == "ok":
		gallery_status = "missing"

	# --- F12 writes a named screenshot ------------------------------------
	var values := perf_hud_values()
	var city := save_path.get_file().get_basename() if not save_path.is_empty() else "city"
	var attempted: String = photo_mode.screenshot_path(
		city, int(values.get("day", 0)), int(values.get("tick", 0))
	)
	await _capture_photo_screenshot()
	# The written name is the module's: a same-second collision appends `-2`.
	var expected: String = photo_mode.last_screenshot_path()
	var absolute := ProjectSettings.globalize_path(expected)
	checks += 1
	shot_ok = not expected.is_empty() \
		and FileAccess.file_exists(absolute) and _photo_file_size(absolute) > 0 \
		and expected.begins_with(PhotoMode.SCREENSHOT_DIR) \
		and expected.get_file().begins_with(PhotoMode.city_slug(city) + "-") \
		and expected.get_file().ends_with(".png") \
		and _photo_name_has_stamp(expected.get_file()) \
		and (expected == attempted \
			or expected.begins_with(attempted.get_basename() + "-")) \
		and photo_mode.hint_hidden_for_capture() \
		and photo_mode.count_visible()
	if not shot_ok and status == "ok":
		status = "shot"
	checks += 1
	if not (campaign_toast.visible and campaign_toast.text.contains(expected.get_file())):
		if status == "ok":
			status = "toast"

	# --- gallery: capture, list, nav, preview, delete, corrupt, pad --------
	# A second capture of the same tick must land in a new file: the name is
	# timestamped and `write_screenshot` resolves a free name, never replaces.
	var first_absolute := absolute
	await _capture_photo_screenshot()
	var second_path: String = photo_mode.last_screenshot_path()
	var second_absolute := ProjectSettings.globalize_path(second_path)
	gallery_checks += 1
	gallery_capture_ok = second_path != expected \
		and FileAccess.file_exists(first_absolute) \
		and FileAccess.file_exists(second_absolute) \
		and _photo_name_has_stamp(second_path.get_file()) \
		and photo_mode.count_visible() \
		and photo_mode.count_text() == i18n.t(
			"base.ui.photo.count", {"count": photo_mode.screenshot_count()}
		)
	# The counter is HUD, not photo: a capture hides it, end_capture restores it.
	photo_mode.begin_capture()
	var count_hidden: bool = not photo_mode.count_visible()
	photo_mode.end_capture()
	gallery_capture_ok = gallery_capture_ok and count_hidden \
		and photo_mode.count_visible()
	if not gallery_capture_ok and gallery_status == "ok":
		gallery_status = "capture"

	# A corrupt PNG is counted and skipped, never listed or previewed.
	var corrupt_absolute := ProjectSettings.globalize_path(
		PhotoMode.SCREENSHOT_DIR.path_join("corrupt.png")
	)
	var corrupt_file := FileAccess.open(corrupt_absolute, FileAccess.WRITE)
	if corrupt_file != null:
		corrupt_file.store_string("not a png")
		corrupt_file.close()
	gallery_checks += 1
	var opened: bool = _open_photo_gallery()
	var listed: Dictionary = photo_gallery.snapshot()
	var focused_thumb: Button = photo_gallery.focused_button()
	gallery_list_ok = opened and int(listed.get("count", -1)) == 2 \
		and int(listed.get("corrupt", -1)) == 1 \
		and str(listed.get("selected_name", "")) == second_path.get_file() \
		and focused_thumb != null and focused_thumb.has_focus() \
		and not bool(listed.get("empty_visible", true))
	if not gallery_list_ok and gallery_status == "ok":
		gallery_status = "list"
	gallery_checks += 1
	gallery_corrupt_ok = int(listed.get("corrupt", -1)) == 1 \
		and str(photo_gallery.selected_name()) != "corrupt.png"
	if not gallery_corrupt_ok and gallery_status == "ok":
		gallery_status = "corrupt"

	gallery_checks += 1
	var start_index: int = photo_gallery.focused_index()
	var moved_index: int = photo_gallery.move_selection(1)
	var moved_button: Button = photo_gallery.focused_button()
	var preview_opened: bool = photo_gallery.preview()
	var preview_closed: bool = photo_gallery.back() == "preview" \
		and photo_gallery.is_open() and not photo_gallery.preview_visible()
	var back_button: Button = photo_gallery.focused_button()
	gallery_nav_ok = preview_opened and preview_closed \
		and moved_index != start_index \
		and moved_button != null and moved_button.has_focus() \
		and back_button != null and back_button.has_focus()
	if not gallery_nav_ok and gallery_status == "ok":
		gallery_status = "nav"

	gallery_checks += 1
	var pad_right := InputEventJoypadButton.new()
	pad_right.button_index = JOY_BUTTON_DPAD_RIGHT
	pad_right.pressed = true
	var pad_index_before: int = photo_gallery.focused_index()
	_input(pad_right)
	var pad_moved: bool = photo_gallery.focused_index() != pad_index_before
	var pad_accept := InputEventJoypadButton.new()
	pad_accept.button_index = JOY_BUTTON_A
	pad_accept.pressed = true
	_input(pad_accept)
	var pad_preview: bool = photo_gallery.preview_visible()
	var pad_back := InputEventJoypadButton.new()
	pad_back.button_index = JOY_BUTTON_B
	pad_back.pressed = true
	_input(pad_back)
	gallery_pad_ok = pad_moved and pad_preview \
		and not photo_gallery.preview_visible() \
		and photo_gallery.is_open() and photo_mode.is_active()
	if not gallery_pad_ok and gallery_status == "ok":
		gallery_status = "pad"

	# Cancel is the default: asking and cancelling removes nothing.
	gallery_checks += 1
	var delete_target: String = photo_gallery.selected_path()
	var target_absolute := ProjectSettings.globalize_path(delete_target)
	var asked: bool = photo_gallery.request_delete()
	var cancel_focused: bool = photo_gallery.confirm_focus() == "cancel" \
		and photo_gallery.cancel_button().has_focus()
	var cancelled: bool = photo_gallery.cancel_delete() \
		and not photo_gallery.confirm_visible()
	gallery_cancel_ok = asked and cancel_focused and cancelled \
		and FileAccess.file_exists(target_absolute) \
		and photo_gallery.visible_count() == 2
	if not gallery_cancel_ok and gallery_status == "ok":
		gallery_status = "cancel"

	# Confirming removes exactly that one PNG and leaves the world untouched.
	gallery_checks += 1
	var files_before := _photo_file_count()
	asked = photo_gallery.request_delete()
	photo_gallery.focus_confirm(1)
	var deleted: bool = photo_gallery.activate()
	gallery_delete_ok = asked and deleted \
		and not FileAccess.file_exists(target_absolute) \
		and _photo_file_count() == files_before - 1 \
		and photo_gallery.is_open() \
		and photo_gallery.visible_count() == 1 \
		and photo_gallery.last_deleted() == delete_target.get_file() \
		and _photo_sim_checksum() == sim_before
	if not gallery_delete_ok and gallery_status == "ok":
		gallery_status = "delete"

	gallery_checks += 1
	var closed_gallery: bool = photo_gallery.back() == "gallery" \
		and not photo_gallery.is_open()
	var gallery_live: Label = photo_gallery.live_region()
	if not closed_gallery or gallery_live == null \
			or gallery_live.focus_mode != Control.FOCUS_NONE \
			or gallery_live.mouse_filter != Control.MOUSE_FILTER_IGNORE \
			or photo_gallery.announce_count() < 3:
		if gallery_status == "ok":
			gallery_status = "close"

	gallery_checks += 1
	var german_gallery = WorldI18n.new("de")
	for gallery_key in [
		"base.ui.photo.count",
		"base.ui.photo.gallery.title",
		"base.ui.photo.gallery.hint",
		"base.ui.photo.gallery.empty",
		"base.ui.photo.gallery.count",
		"base.ui.photo.gallery.confirm",
		"base.ui.photo.gallery.cancel",
		"base.ui.photo.gallery.delete",
		"base.ui.photo.gallery.deleted",
		"base.ui.photo.gallery.delete_failed",
	]:
		var gallery_en: String = i18n.t(gallery_key)
		var gallery_de: String = german_gallery.t(gallery_key)
		if gallery_en.is_empty() or gallery_de.is_empty() \
				or gallery_en.contains("!") or gallery_de.contains("!"):
			gallery_i18n_ok = false
	if i18n.t("base.ui.photo.gallery.title") \
			== german_gallery.t("base.ui.photo.gallery.title"):
		gallery_i18n_ok = false
	if not german_gallery.t("base.ui.photo.gallery.confirm").contains("{name}") \
			or not german_gallery.t("base.ui.photo.gallery.count").contains("{count}"):
		gallery_i18n_ok = false
	if not gallery_i18n_ok and gallery_status == "ok":
		gallery_status = "i18n"

	# --- P exit restores the mixed visibility state and the rate -----------
	_unhandled_input(key)
	checks += 1
	if photo_mode.is_active() and status == "ok":
		status = "exit"
	restore_ok = not photo_mode.is_active() \
		and _photo_visibilities(hud_items) == hud_before \
		and _photo_visibilities(world_items) == world_before \
		and perf_hud.is_shown() == perf_before \
		and is_equal_approx(photo_mode.speed(), 2.0)
	if not restore_ok and status == "ok":
		status = "restore"

	# --- filters leave no trace: Environment restored, sim untouched -------
	filter_checks += 1
	filter_restore_ok = _photo_environment_equal(
		photo_mode.environment_snapshot(), env_prior
	) and photo_mode.filter_id() == "none" \
		and not photo_mode.filter_caption_visible()
	if not filter_restore_ok and filter_status == "ok":
		filter_status = "restore"
	filter_checks += 1
	if _photo_sim_checksum() != sim_before and filter_status == "ok":
		filter_status = "sim_exit"

	# --- the previous 2x rate applies again (1.0 s over 0.5 s of frames) ---
	construction_tick_accum = 0.0
	var seconds_after := _game_seconds
	_process(0.5)
	checks += 1
	if absf(_game_seconds - seconds_after - 1.0) > 0.001:
		if status == "ok":
			status = "rate"

	# --- pad toggles -------------------------------------------------------
	var pad := InputEventJoypadButton.new()
	pad.button_index = PHOTO_PAD_BUTTON
	pad.pressed = true
	_input(pad)
	checks += 1
	pad_ok = photo_mode.is_active()
	# No persistence: every entry starts on None with the caption hidden.
	filter_checks += 1
	if not pad_ok or photo_mode.filter_id() != "none" \
			or photo_mode.filter_caption_visible():
		cycle_ok = false
		if filter_status == "ok":
			filter_status = "reentry"
	_input(pad)
	checks += 1
	pad_ok = pad_ok and not photo_mode.is_active()
	if not pad_ok and status == "ok":
		status = "pad"

	# --- each entry/exit announced once; region is non-interactive ----------
	checks += 1
	var live: Label = photo_mode.live_region()
	if photo_mode.announce_count() != 4 or live == null \
			or live.focus_mode != Control.FOCUS_NONE \
			or live.mouse_filter != Control.MOUSE_FILTER_IGNORE:
		if status == "ok":
			status = "a11y"

	# --- lens: FOV/tilt clamps, caption, and exact restore ------------------
	var lens_checks := 0
	var lens_status := "ok"
	_toggle_photo_mode()
	lens_checks += 1
	if not photo_mode.is_active() or photo_mode.fov() != 75.0 \
			or photo_mode.tilt() != 0.0:
		lens_status = "entry"
	var base_fov: float = photo_mode.fov()
	var base_pitch: float = photo_mode.tilt()
	photo_mode.set_fov(20)
	photo_mode.adjust_fov(-1)
	lens_checks += 1
	if photo_mode.fov() != 20.0:
		lens_status = "fov_min"
	photo_mode.set_fov(90)
	photo_mode.adjust_fov(1)
	lens_checks += 1
	if photo_mode.fov() != 90.0:
		lens_status = "fov_max"
	photo_mode.set_tilt(15)
	photo_mode.adjust_tilt(1)
	lens_checks += 1
	if photo_mode.tilt() != 15.0:
		lens_status = "tilt_max"
	photo_mode.set_tilt(-15)
	photo_mode.adjust_tilt(-1)
	lens_checks += 1
	if photo_mode.tilt() != -15.0:
		lens_status = "tilt_min"
	var lens_expected: String = i18n.t(
		"base.ui.photo.lens.caption",
		{"fov": "90", "tilt": photo_mode.tilt_label(-15.0)}
	)
	lens_checks += 1
	if not photo_mode.lens_caption_visible() \
			or photo_mode.lens_caption_text() != lens_expected \
			or lens_expected.contains("!"):
		lens_status = "caption"
	var german_lens = WorldI18n.new("de")
	lens_checks += 1
	if german_lens.t("base.ui.photo.lens.caption", {"fov": "90", "tilt": ""}) == lens_expected:
		lens_status = "i18n"
	_toggle_photo_mode()
	lens_checks += 1
	if photo_mode.is_active() or absf(photo_mode.fov() - base_fov) > 0.001 \
			or absf(photo_mode.tilt() - base_pitch) > 0.001:
		lens_status = "restore"

	# --- photo time-of-day scrub: wrap, gradient, readonly, restore --------
	# Capture the live normal day/night + store state before entering. Time
	# scrubbing must stage only the presentation clock on the day/night
	# controller: sim clock, saves, core checksums and the [gameplay] setting
	# stay untouched, and exit puts the exact normal state (or pinned noon)
	# back.
	var time_sim_before = _photo_sim_checksum()
	var time_seconds_before = _game_seconds
	var time_accum_before = construction_tick_accum
	var time_day_setting: bool = MenuSettings.ensure_day_night_loaded()
	var time_hud_before: Dictionary = perf_hud_values()
	var time_normal_day: Dictionary = day_night.snapshot()
	var time_normal_env: Dictionary = photo_mode.environment_snapshot()
	var time_normal_day_text = var_to_str(time_normal_day)
	var time_normal_env_text = var_to_str(time_normal_env)
	# Keyboard P enters and starts on the current normal day/night fraction.
	_unhandled_input(key)
	time_checks += 1
	var time_base_expected := float(time_normal_day["day_fraction"])
	if not photo_mode.is_active() \
			or not is_equal_approx(photo_mode.time_fraction(), time_base_expected) \
			or not photo_mode.time_caption_visible() \
			or photo_mode.time_dirty() \
			or photo_mode.time_caption_text() != i18n.t(
				"base.ui.photo.time.caption",
				{"time": photo_mode.time_text()}
			):
		time_status = "entry"
	# Z steps back one hour and wraps midnight; X steps forward and wraps too.
	photo_mode.set_time_fraction(0.0)
	var z_key := InputEventKey.new()
	z_key.physical_keycode = KEY_Z
	z_key.pressed = true
	_unhandled_input(z_key)
	var wrap_back_ok = is_equal_approx(photo_mode.time_fraction(), 23.0 / 24.0) \
		and photo_mode.time_text() == "23:00"
	var x_key := InputEventKey.new()
	x_key.physical_keycode = KEY_X
	x_key.pressed = true
	_unhandled_input(x_key)
	var wrap_forward_ok = is_equal_approx(photo_mode.time_fraction(), 0.0) \
		and photo_mode.time_text() == "00:00"
	var wrap_safe_ok = is_equal_approx(
		PhotoMode.wrap_fraction(INF), PhotoMode.TIME_NOON
	) and is_equal_approx(PhotoMode.wrap_fraction(-0.25), 0.75)
	time_checks += 1
	if not (wrap_back_ok and wrap_forward_ok and wrap_safe_ok):
		time_status = "wrap"
	# Noon: bright/warm sun, bright blue zenith and horizon; the procedural
	# sky material follows the controller's gradient fields.
	photo_mode.set_time_fraction(PhotoMode.TIME_NOON)
	var day_snap: Dictionary = day_night.snapshot()
	var day_zenith: Color = day_snap["sky_zenith_color"]
	var day_horizon: Color = day_snap["sky_horizon_color"]
	var day_light_energy := float(day_snap["light_energy"])
	var day_ambient_energy := float(day_snap["ambient_energy"])
	var day_light_rot: Vector3 = day_night.light.rotation_degrees
	var sky_mat = day_night.environment.sky.sky_material if (
		day_night.environment.sky != null
	) else null
	var sky_on_material_ok = day_night.environment.background_mode \
		== Environment.BG_SKY and day_night.environment.sky != null \
		and sky_mat is ProceduralSkyMaterial \
		and (sky_mat as ProceduralSkyMaterial).sky_top_color.is_equal_approx(
			day_night.sky_zenith_color
		) and (sky_mat as ProceduralSkyMaterial).sky_horizon_color.is_equal_approx(
			day_night.sky_horizon_color
		)
	var dawn_snap: Dictionary = DayNight.sample(15.0, true)
	var dusk_snap: Dictionary = DayNight.sample(45.0, true)
	var dawn_horizon: Color = dawn_snap["sky_horizon_color"]
	var dusk_horizon: Color = dusk_snap["sky_horizon_color"]
	var dawn_zenith: Color = dawn_snap["sky_zenith_color"]
	var midnight_snap: Dictionary = DayNight.sample(0.0, true)
	var midnight_ground: Color = midnight_snap["sky_ground_color"]
	# Dusk through the actual scrub path: warm horizon, 18:00 readout.
	photo_mode.set_time_fraction(0.75)
	var dusk_scrub_horizon: Color = day_night.sky_horizon_color
	var dusk_scrub_ok = photo_mode.time_text() == "18:00" \
		and is_equal_approx(day_night.day_fraction, 0.75) \
		and dusk_scrub_horizon.r > dusk_scrub_horizon.b \
		and (dusk_scrub_horizon as Color).is_equal_approx(
			(sky_mat as ProceduralSkyMaterial).sky_horizon_color
		)
	time_checks += 1
	if not (sky_on_material_ok and day_light_energy > 0.0 \
			and day_ambient_energy > 0.0 \
			and day_zenith.b > day_zenith.r \
			and dawn_horizon.r > dawn_horizon.b \
			and dusk_horizon.r > dusk_horizon.b \
			and not (dawn_horizon as Color).is_equal_approx(dusk_horizon) \
			and day_zenith.get_luminance() > dawn_zenith.get_luminance() \
			and dawn_zenith.get_luminance() > midnight_ground.get_luminance() \
			and dusk_scrub_ok \
			and photo_mode.time_caption_text() == i18n.t(
				"base.ui.photo.time.caption", {"time": "18:00"}
			)):
		time_status = "gradient"
	# Midnight: darker blue night sky/horizon, cool moon, lower energy, but the
	# readable ambient floor and a moved sun/moon angle remain.
	photo_mode.set_time_fraction(0.0)
	var night_snap: Dictionary = day_night.snapshot()
	var night_zenith: Color = night_snap["sky_zenith_color"]
	var night_horizon: Color = night_snap["sky_horizon_color"]
	var night_light_color: Color = night_snap["light_color"]
	var night_light_energy := float(night_snap["light_energy"])
	var night_ambient_energy := float(night_snap["ambient_energy"])
	var night_light_rot: Vector3 = day_night.light.rotation_degrees
	time_day_ok = sky_on_material_ok and dusk_scrub_ok \
		and day_light_energy > night_light_energy \
		and day_ambient_energy > night_ambient_energy \
		and day_zenith.get_luminance() > night_zenith.get_luminance() \
		and day_horizon.get_luminance() > night_horizon.get_luminance() \
		and day_zenith.b > day_zenith.r
	time_night_ok = is_equal_approx(float(night_snap["day_fraction"]), 0.0) \
		and night_light_energy > 0.0 \
		and night_light_energy < day_light_energy \
		and night_ambient_energy >= DayNight.NIGHT_AMBIENT_FLOOR \
		and night_ambient_energy < day_ambient_energy \
		and night_light_color.b > night_light_color.r \
		and night_zenith.get_luminance() < day_zenith.get_luminance() \
		and night_horizon.get_luminance() < day_horizon.get_luminance() \
		and not night_light_rot.is_equal_approx(day_light_rot) \
		and night_light_rot.is_equal_approx(Vector3(
			float(night_snap["light_pitch_deg"]),
			float(night_snap["light_yaw_deg"]),
			0.0
		))
	time_checks += 1
	if not (time_day_ok and time_night_ok):
		time_status = "day_night"
	# Frozen-mode process frame: the D-021 clock, store checksums, HUD
	# day/tick, and [gameplay] day_night all stay untouched while scrubbed.
	var seconds_mid = _game_seconds
	var accum_mid = construction_tick_accum
	var sim_mid = _photo_sim_checksum()
	var hud_mid: Dictionary = perf_hud_values()
	_process(0.5)
	var hud_after: Dictionary = perf_hud_values()
	time_readonly_ok = photo_mode.is_active() \
		and _game_seconds == time_seconds_before \
		and _game_seconds == seconds_mid \
		and construction_tick_accum == time_accum_before \
		and construction_tick_accum == accum_mid \
		and _photo_sim_checksum() == time_sim_before \
		and _photo_sim_checksum() == sim_mid \
		and int(hud_after.get("day", -999)) == int(time_hud_before.get("day", -998)) \
		and int(hud_after.get("tick", -999)) == int(time_hud_before.get("tick", -998)) \
		and int(hud_after.get("day", -999)) == int(hud_mid.get("day", -998)) \
		and int(hud_after.get("tick", -999)) == int(hud_mid.get("tick", -998)) \
		and MenuSettings.ensure_day_night_loaded() == time_day_setting
	time_checks += 1
	if not time_readonly_ok:
		time_status = "readonly"
	# Capture hides the readout like the filter/lens captions; its a11y labels
	# stay bounded, non-interactive, and polite. The readout is static, so
	# Reduced motion has nothing to shorten.
	var time_label: Label = photo_mode.time_caption_node()
	var time_before_capture = photo_mode.time_caption_text()
	photo_mode.begin_capture()
	var capture_hides_time = not photo_mode.time_caption_visible() \
		and photo_mode.time_caption_text().is_empty()
	photo_mode.end_capture()
	var capture_restores_time = photo_mode.time_caption_visible() \
		and photo_mode.time_caption_text() == time_before_capture
	var motion_before := MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	var reduced_still_ok = photo_mode.time_caption_visible() \
		and photo_mode.time_fade_seconds() == 0.0
	MenuSettings.apply_reduced_motion(motion_before)
	var time_a11y_ok = time_label != null \
		and time_label.accessibility_name.length() <= 120 \
		and time_label.accessibility_description.length() <= 120 \
		and time_label.accessibility_description == time_before_capture \
		and time_label.mouse_filter == Control.MOUSE_FILTER_IGNORE \
		and time_label.focus_mode == Control.FOCUS_NONE \
		and int(time_label.accessibility_live) == PhotoMode.A11Y_LIVE_POLITE
	time_capture_ok = capture_hides_time and capture_restores_time \
		and reduced_still_ok and time_a11y_ok
	time_checks += 1
	if not time_capture_ok:
		time_status = "capture"
	# EN/DE readout and a11y keys differ, stay formattable, and respect the
	# 120-character pseudo-locale expansion bound.
	var german_time = WorldI18n.new("de")
	var time_en: String = i18n.t(
		"base.ui.photo.time.caption", {"time": "12:00"}
	)
	var time_de: String = german_time.t(
		"base.ui.photo.time.caption", {"time": "12:00"}
	)
	time_i18n_ok = not time_en.is_empty() and not time_de.is_empty() \
		and not time_en.contains("!") and not time_de.contains("!") \
		and time_en != time_de and time_en.contains("12:00") \
		and time_de.contains("12:00")
	for time_key in [
		"base.ui.photo.time.caption",
		"base.ui.photo.time.a11y",
		"base.ui.photo.time.a11y_desc",
	]:
		var key_en: String = i18n.t(time_key, {"time": "12:00"})
		var key_de: String = german_time.t(time_key, {"time": "12:00"})
		if key_en.is_empty() or key_de.is_empty() \
				or key_en.contains("!") or key_de.contains("!") \
				or key_en == key_de:
			time_i18n_ok = false
		var template_en: String = i18n.raw(time_key, "en")
		var template_de: String = german_time.raw(time_key, "de")
		for template in [template_en, template_de]:
			var pseudo_len := maxi(
				template.length() + 2,
				int(ceil(float(template.length()) * 1.3))
			)
			if pseudo_len > 120:
				time_i18n_ok = false
	time_checks += 1
	if not time_i18n_ok:
		time_status = "i18n"
	# P exits: hidden caption, clean reset, exact day/night + sky + environment
	# restore, and still-frozen checksums.
	_unhandled_input(key)
	time_restore_ok = not photo_mode.is_active() \
		and not photo_mode.time_caption_visible() \
		and photo_mode.time_caption_text().is_empty() \
		and is_equal_approx(photo_mode.time_fraction(), PhotoMode.TIME_NOON) \
		and not photo_mode.time_dirty() \
		and var_to_str(day_night.snapshot()) == time_normal_day_text \
		and var_to_str(photo_mode.environment_snapshot()) == time_normal_env_text \
		and _photo_sim_checksum() == time_sim_before \
		and _game_seconds == time_seconds_before \
		and MenuSettings.ensure_day_night_loaded() == time_day_setting
	time_checks += 1
	if not time_restore_ok:
		time_status = "restore"
	# Deliberate off-setting behavior: day/night cycle Off pins noon normally,
	# yet photo mode can still scrub for photos, and exit restores pinned noon
	# and the Off setting.
	MenuSettings.apply_day_night(false)
	day_night.apply(_game_seconds, false, true)
	var off_day_snap: Dictionary = day_night.snapshot()
	var off_day_text = var_to_str(off_day_snap)
	var off_env_text = var_to_str(photo_mode.environment_snapshot())
	_unhandled_input(key)
	var off_enter_ok = photo_mode.is_active() \
		and is_equal_approx(photo_mode.time_fraction(), PhotoMode.TIME_NOON) \
		and is_equal_approx(day_night.day_fraction, PhotoMode.TIME_NOON) \
		and not day_night.enabled \
		and MenuSettings.ensure_day_night_loaded() == false \
		and photo_mode.time_caption_visible()
	photo_mode.set_time_fraction(0.0)
	var off_scrub_ok = is_equal_approx(day_night.day_fraction, 0.0) \
		and day_night.sky_zenith_color.get_luminance() \
			< (off_day_snap["sky_zenith_color"] as Color).get_luminance() \
		and not day_night.enabled
	_process(0.5)
	var off_readonly_ok := _game_seconds == time_seconds_before \
		and construction_tick_accum == time_accum_before \
		and _photo_sim_checksum() == time_sim_before
	_unhandled_input(key)
	var off_exit_ok = not photo_mode.is_active() \
		and not photo_mode.time_caption_visible() \
		and var_to_str(day_night.snapshot()) == off_day_text \
		and var_to_str(photo_mode.environment_snapshot()) == off_env_text \
		and not day_night.enabled \
		and MenuSettings.ensure_day_night_loaded() == false \
		and _photo_sim_checksum() == time_sim_before \
		and _game_seconds == time_seconds_before
	MenuSettings.apply_day_night(time_day_setting)
	day_night.apply(_game_seconds, time_day_setting, true)
	var off_restore_ok = var_to_str(day_night.snapshot()) == time_normal_day_text \
		and var_to_str(photo_mode.environment_snapshot()) == time_normal_env_text
	time_checks += 1
	if not (off_enter_ok and off_scrub_ok and off_readonly_ok \
			and off_exit_ok and off_restore_ok):
		time_status = "off_setting"
		time_restore_ok = false
	# Direct exit (the path scene cleanup uses) also clears the time override.
	_toggle_photo_mode()
	photo_mode.set_time_fraction(0.25)
	var cleanup_restored = photo_mode.exit() \
		and not photo_mode.is_active() \
		and not photo_mode.time_caption_visible() \
		and is_equal_approx(photo_mode.time_fraction(), PhotoMode.TIME_NOON) \
		and var_to_str(day_night.snapshot()) == time_normal_day_text \
		and var_to_str(photo_mode.environment_snapshot()) == time_normal_env_text \
		and _photo_sim_checksum() == time_sim_before \
		and _game_seconds == time_seconds_before
	time_checks += 1
	if not cleanup_restored:
		time_status = "cleanup"
		time_restore_ok = false
	# Pad LB/RB scrub one hour each way and stay consumed while the gallery is
	# open (modal gallery never scrubs the world behind it).
	_toggle_photo_mode()
	var pad_base: float = photo_mode.time_fraction()
	var time_pad_right := InputEventJoypadButton.new()
	time_pad_right.button_index = JOY_BUTTON_RIGHT_SHOULDER
	time_pad_right.pressed = true
	_input(time_pad_right)
	var pad_step_right = is_equal_approx(
		photo_mode.time_fraction(), fposmod(pad_base + PhotoMode.TIME_STEP, 1.0)
	) and is_equal_approx(day_night.day_fraction, photo_mode.time_fraction()) \
		and photo_mode.time_caption_text().contains(photo_mode.time_text())
	var time_pad_left := InputEventJoypadButton.new()
	time_pad_left.button_index = JOY_BUTTON_LEFT_SHOULDER
	time_pad_left.pressed = true
	_input(time_pad_left)
	var pad_step_left = is_equal_approx(photo_mode.time_fraction(), pad_base) \
		and is_equal_approx(day_night.day_fraction, pad_base)
	var gallery_opened = _open_photo_gallery()
	var pad_before_gallery = photo_mode.time_fraction()
	_input(time_pad_right)
	_input(z_key)
	var pad_gallery_blocked = gallery_opened \
		and is_equal_approx(photo_mode.time_fraction(), pad_before_gallery)
	var escape_key := InputEventKey.new()
	escape_key.physical_keycode = KEY_ESCAPE
	escape_key.pressed = true
	if gallery_opened:
		_input(escape_key)
	_toggle_photo_mode()
	time_pad_ok = pad_step_right and pad_step_left and pad_gallery_blocked \
		and not photo_mode.is_active()
	time_checks += 1
	if not time_pad_ok:
		time_status = "pad"
	if time_status != "ok":
		if status == "ok":
			status = "time_" + time_status
	# --- render checksum is unchanged while the mode is off ----------------
	mayor_camera.distance = camera_distance
	mayor_camera.refresh()
	var render_after: String = await _photo_render_checksum()
	checks += 1
	if render_before.is_empty() or render_before != render_after:
		if status == "ok":
			status = "render"

	print(
		"PHOTO_MODE status=%s checks=%d hide=%d freeze=%d camera=%d edit=%d shot=%d restore=%d pad=%d"
		% [
			status, checks, int(hide_ok), int(freeze_ok), int(camera_ok),
			int(edit_ok), int(shot_ok), int(restore_ok), int(pad_ok),
		]
	)
	print(
		"PHOTO_FILTERS status=%s checks=%d cycle=%d restore=%d caption=%d i18n=%d instant=%d"
		% [
			filter_status, filter_checks, int(cycle_ok), int(filter_restore_ok),
			int(caption_ok), int(filter_i18n_ok), int(instant_ok),
		]
	)
	print(
		"PHOTO_LENS status=%s checks=%d fov=%d tilt=%d clamp=%d restore=%d i18n=%d"
		% [
			lens_status, lens_checks, int(lens_status == "ok"),
			int(lens_status != "tilt_min"), int(lens_status in ["ok", "caption", "i18n"]),
			int(lens_status in ["ok", "caption", "i18n"]),
			int(lens_status != "i18n"),
		]
	)
	if lens_status != "ok" and status == "ok":
		status = "lens_" + lens_status
	print(
		"PHOTO_TIME status=%s checks=%d day=%d night=%d readonly=%d restore=%d capture=%d i18n=%d pad=%d"
		% [
			time_status, time_checks, int(time_day_ok), int(time_night_ok),
			int(time_readonly_ok), int(time_restore_ok), int(time_capture_ok),
			int(time_i18n_ok), int(time_pad_ok),
		]
	)
	print(
		"PHOTO_GALLERY status=%s checks=%d capture=%d list=%d nav=%d delete=%d cancel=%d corrupt=%d pad=%d i18n=%d"
		% [
			gallery_status, gallery_checks, int(gallery_capture_ok),
			int(gallery_list_ok), int(gallery_nav_ok), int(gallery_delete_ok),
			int(gallery_cancel_ok), int(gallery_corrupt_ok),
			int(gallery_pad_ok), int(gallery_i18n_ok),
		]
	)
	if status != "ok":
		push_error("Photo mode smoke failed: " + status)
		get_tree().quit(1)
		return
	if filter_status != "ok":
		push_error("Photo filter smoke failed: " + filter_status)
		get_tree().quit(1)
		return
	if gallery_status != "ok":
		push_error("Photo gallery smoke failed: " + gallery_status)
		get_tree().quit(1)
		return
	if time_status != "ok":
		push_error("Photo time scrub smoke failed: " + time_status)
		get_tree().quit(1)
		return
	get_tree().quit(0)


## Presentation only: the simulation stores must be byte-identical across a
## filter session. No filter, caption, or Environment write touches them.
func _photo_sim_checksum() -> String:
	return "%s|%s|%s" % [
		str(core.world_placement_checksum()),
		str(core.construction_checksum()),
		str(core.population_checksum()),
	]


## Dictionaries hold floats and Colors here; `var_to_str` is an exact,
## order-independent-enough textual form for a before/after equality check.
func _photo_environment_equal(before: Dictionary, after: Dictionary) -> bool:
	return var_to_str(before) == var_to_str(after)


func _photo_visibilities(items: Array) -> Array:
	var flags: Array = []
	for item in items:
		if item == null or not is_instance_valid(item):
			flags.append(null)
		else:
			flags.append(bool((item as Node).visible))
	return flags


func _photo_file_size(path: String) -> int:
	if not FileAccess.file_exists(path):
		return 0
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return 0
	return file.get_length()


## Count the PNGs currently in the photo folder, so "one capture, one file"
## and "delete removes exactly one" are measured against the folder itself.
func _photo_file_count() -> int:
	var dir := DirAccess.open(ProjectSettings.globalize_path(PhotoMode.SCREENSHOT_DIR))
	if dir == null:
		return 0
	var count := 0
	for file in dir.get_files():
		if str(file).to_lower().ends_with(".png"):
			count += 1
	return count


## True when the name carries a stamp, with or without a `-N` collision suffix.
func _photo_name_has_stamp(file_name: String) -> bool:
	return PhotoGallery._stamp_of(file_name) != "" \
		or PhotoGallery._sequence_of(file_name) > 0


func _clear_photo_screenshots() -> void:
	var dir_path := ProjectSettings.globalize_path(PhotoMode.SCREENSHOT_DIR)
	DirAccess.make_dir_recursive_absolute(dir_path)
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for file in dir.get_files():
		dir.remove(file)


## A fixed procedural probe (the same one `smoke_perf_hud.sh` gates), not the
## live streamer: two runs must agree even while the world streams around them.
func _photo_render_checksum() -> String:
	var probe := TerrainStreamer.new()
	probe.seed = SEED
	probe.view_radius = 1
	probe.keep_radius = 1
	probe.builds_per_frame = 4
	probe.commit_barrier = true
	add_child(probe)
	var probe_camera := Camera3D.new()
	probe_camera.position = Vector3(128.0, 70.0, 128.0)
	add_child(probe_camera)
	probe_camera.current = true
	probe.bind_camera(probe_camera)
	var frames := 0
	while not probe.is_drained() and frames < 4000:
		await get_tree().process_frame
		frames += 1
	var result := "%s:%d" % [probe.commit_checksum_hex(), probe.chunk_count()]
	probe_camera.queue_free()
	probe.queue_free()
	await get_tree().process_frame
	mayor_camera.current = true
	return result


func _run_pause_smoke() -> void:
	var checks := 0
	var status := "ok"
	var settings_checks := 0
	var settings_status := "ok"
	# Isolated settings file: the smoke must never write user://settings.cfg.
	var settings_path := "user://pause_settings_smoke.cfg"
	var absolute_settings := ProjectSettings.globalize_path(settings_path)
	if FileAccess.file_exists(settings_path):
		DirAccess.remove_absolute(absolute_settings)
	var master_bus := AudioServer.get_bus_index("Master")
	var original_db := AudioServer.get_bus_volume_db(master_bus) if master_bus >= 0 else 0.0
	var original_muted := AudioServer.is_bus_mute(master_bus) if master_bus >= 0 else false
	checks += 1
	if pause_menu == null:
		status = "menu"
	checks += 1
	pause_menu.configure(
		i18n,
		Callable(self, "_pause_smoke_save"),
		"res://main_menu.tscn",
		Callable(self, "_pause_smoke_quit")
	)
	pause_menu.set_settings_path(settings_path)
	checks += 1
	if not pause_menu.open() or not pause_menu.is_open() or not get_tree().paused:
		status = "open"
	checks += 1
	if pause_menu.focused_id() != "resume":
		status = "focus_start"
	checks += 1
	var open_status: Dictionary = pause_menu.accessibility_snapshot().get("status", {}) as Dictionary
	if int(open_status.get("live", 0)) != 1 \
		or str(open_status.get("description", "")).is_empty():
		status = "live_region"
	checks += 1
	var autosave_before := _autosave_accum
	var tick_before := construction_tick_accum
	_process(1.0)
	if _autosave_accum != autosave_before or construction_tick_accum != tick_before:
		status = "paused_process"
	checks += 1
	if not pause_menu.handle_key(KEY_ESCAPE) or pause_menu.is_open() or get_tree().paused:
		status = "resume"
	checks += 1
	if not pause_menu.open():
		status = "reopen"
	checks += 1
	var expected_cycle: Array = pause_menu.focus_order()
	var tab_seen: Array = []
	for _step in expected_cycle.size():
		tab_seen.append(pause_menu.focused_id())
		pause_menu.handle_key(KEY_TAB)
	if tab_seen != expected_cycle or pause_menu.focused_id() != "resume":
		status = "tab_cycle"
	checks += 1
	pause_menu.handle_key(KEY_TAB, true)
	if pause_menu.focused_id() != "zoom_cursor":
		status = "tab_reverse"
	pause_menu.handle_key(KEY_TAB)
	if pause_menu.focused_id() != "resume":
		status = "tab_forward"
	checks += 1
	var pad_seen: Array = []
	for _step in expected_cycle.size():
		pad_seen.append(pause_menu.focused_id())
		pause_menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN)
	if pad_seen != expected_cycle or pause_menu.focused_id() != "resume":
		status = "pad_cycle"
	checks += 1
	var cycle_info: Dictionary = pause_menu.focus_cycle()
	if cycle_info.get("order", []) != expected_cycle \
		or not bool(cycle_info.get("top", false)) \
		or not bool(cycle_info.get("bottom", false)) \
		or not bool(cycle_info.get("left", false)) \
		or not bool(cycle_info.get("right", false)):
		status = "focus_neighbors"
	checks += 1
	var first_focus: String = pause_menu.focused_id()
	pause_menu.handle_key(KEY_DOWN)
	if pause_menu.focused_id() == first_focus:
		status = "focus_move"
	checks += 1
	for _step in range(BUTTON_COUNT_GUARD):
		if pause_menu.focused_id() == "save":
			break
		pause_menu.handle_key(KEY_DOWN)
	if pause_menu.focused_id() != "save":
		status = "focus_save"
	pause_menu.handle_key(KEY_ENTER)
	if pause_menu.save_call_count() != 1:
		status = "save_calls"
	checks += 1
	# Restart City opens a confirmation whose safe default is Cancel.
	for _step in range(BUTTON_COUNT_GUARD):
		if pause_menu.focused_id() == "restart":
			break
		pause_menu.handle_key(KEY_DOWN)
	if pause_menu.focused_id() != "restart":
		status = "restart_focus"
	checks += 1
	if pause_menu.restart_text().is_empty():
		status = "restart_text"
	checks += 1
	pause_menu.handle_key(KEY_ENTER)
	if not pause_menu.confirm_open() or pause_menu.focused_id() != "confirm_cancel":
		status = "restart_confirm"
	checks += 1
	pause_menu.handle_key(KEY_DOWN)
	if pause_menu.focused_id() != "confirm_restart":
		status = "restart_confirm_move"
	checks += 1
	pause_menu.handle_key(KEY_ESCAPE)
	if pause_menu.confirm_open() or pause_menu.focused_id() != "restart":
		status = "restart_cancel"
	checks += 1
	if pause_menu.main_menu_target() != "res://main_menu.tscn" or not ResourceLoader.exists("res://main_menu.tscn"):
		status = "main_menu"
	checks += 1
	for _step in range(BUTTON_COUNT_GUARD):
		if pause_menu.focused_id() == "quit":
			break
		pause_menu.handle_key(KEY_DOWN)
	pause_menu.handle_key(KEY_ENTER)
	if pause_menu.quit_call_count() != 1:
		status = "quit_calls"
	checks += 1
	var snapshot: Dictionary = pause_menu.accessibility_snapshot()
	var a11y_ok := true
	for key in ["title", "panel", "hint", "status"]:
		var entry: Dictionary = snapshot.get(key, {}) as Dictionary
		var label_name := str(entry.get("name", ""))
		var label_desc := str(entry.get("description", ""))
		if label_name.is_empty() or label_desc.is_empty() or label_desc.length() > 160:
			a11y_ok = false
	var settings_entries: Dictionary = snapshot.get("settings", {}) as Dictionary
	for key in ["volume", "autosave", "mute", "label", "volume_label", "autosave_label"]:
		var entry: Dictionary = settings_entries.get(key, {}) as Dictionary
		var label_name := str(entry.get("name", ""))
		var label_desc := str(entry.get("description", ""))
		if label_name.is_empty() or label_desc.is_empty() or label_desc.length() > 160:
			a11y_ok = false
	for entry in snapshot.get("buttons", []):
		var button: Dictionary = entry
		var button_desc := str(button.get("description", ""))
		if str(button.get("name", "")).is_empty() or button_desc.is_empty() \
			or button_desc.length() > 160:
			a11y_ok = false
	if not a11y_ok:
		status = "a11y"
	checks += 1
	var settings_row: Dictionary = snapshot.get("settings_row", {}) as Dictionary
	var row_desc := str(settings_row.get("description", ""))
	if not bool(settings_row.get("disabled", false)) \
		or str(settings_row.get("name", "")).is_empty() \
		or row_desc.is_empty() or row_desc.length() > 160 \
		or str(settings_row.get("note", "")).is_empty():
		status = "settings_row"
	checks += 1
	var en_buttons: Dictionary = {}
	for entry in snapshot.get("buttons", []):
		var button: Dictionary = entry
		en_buttons[str(button.get("id", ""))] = str(button.get("name", ""))
	var en_row_name := str(settings_row.get("name", ""))
	var en_row_note := str(settings_row.get("note", ""))
	var en_title := str((snapshot.get("title", {}) as Dictionary).get("name", ""))
	i18n.set_locale("de")
	pause_menu.configure(i18n, Callable(self, "_pause_smoke_save"), "res://main_menu.tscn", Callable(self, "_pause_smoke_quit"))
	var de_snapshot: Dictionary = pause_menu.accessibility_snapshot()
	var de_title := str((de_snapshot.get("title", {}) as Dictionary).get("name", ""))
	var locale_ok := not de_title.is_empty() and de_title != en_title
	for entry in de_snapshot.get("buttons", []):
		var button: Dictionary = entry
		var id := str(button.get("id", ""))
		var de_name := str(button.get("name", ""))
		if de_name.is_empty() or de_name == str(en_buttons.get(id, "")):
			locale_ok = false
	var de_row: Dictionary = de_snapshot.get("settings_row", {}) as Dictionary
	if str(de_row.get("name", "")).is_empty() \
		or str(de_row.get("name", "")) == en_row_name \
		or str(de_row.get("note", "")).is_empty() \
		or str(de_row.get("note", "")) == en_row_note:
		locale_ok = false
	i18n.set_locale("en")
	pause_menu.configure(i18n, Callable(self, "_pause_smoke_save"), "res://main_menu.tscn", Callable(self, "_pause_smoke_quit"), Callable(self, "_pause_smoke_save_slot"))
	if not locale_ok:
		status = "locale"
	checks += 1

	# --- save to slot (docs/97) ------------------------------------------
	if pause_menu.is_open():
		pause_menu.resume()
	_pause_smoke_save_slot_target = 0
	pause_menu.configure(
		i18n,
		Callable(self, "_pause_smoke_save"),
		"res://main_menu.tscn",
		Callable(self, "_pause_smoke_quit"),
		Callable(self, "_pause_smoke_save_slot")
	)
	pause_menu.open()
	for _step in range(BUTTON_COUNT_GUARD):
		if pause_menu.focused_id() == "save_slot":
			break
		pause_menu.handle_key(KEY_DOWN)
	if pause_menu.focused_id() != "save_slot":
		status = "save_slot_focus"
	checks += 1
	pause_menu.handle_key(KEY_ENTER)
	if _pause_smoke_save_slot_target != 1 or pause_menu.save_slot_call_count() != 1:
		status = "save_slot_first"
	checks += 1
	pause_menu.handle_key(KEY_ENTER)
	if _pause_smoke_save_slot_target != 2:
		status = "save_slot_cycle"
	checks += 1
	if pause_menu.save_slot_text().is_empty() or pause_menu.status_text().is_empty():
		status = "save_slot_text"
	checks += 1
	if pause_menu.is_open():
		pause_menu.resume()
	print("PAUSE_SAVE_SLOT status=ok checks=%d slot=2" % 4)

	# --- New City (pause overlay, docs/100) -------------------------------
	# A fresh city without restarting the app: the row is present, the
	# confirmation starts on Cancel, cancel changes nothing, and only confirm
	# arms the one-shot AppState hand-off on the default slot and calls the
	# world reload. The stub never swaps the scene.
	if pause_menu.is_open():
		pause_menu.resume()
	var new_city_slot_before := AppState.selected_slot
	var new_city_save_before: int = pause_menu.save_call_count()
	AppState.new_city_requested = false
	_pause_smoke_new_city_calls = 0
	var new_city_checks := 0
	var new_city_status := "ok"
	pause_menu.configure(
		i18n,
		Callable(self, "_pause_smoke_save"),
		"res://main_menu.tscn",
		Callable(self, "_pause_smoke_quit"),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		null,
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(self, "_pause_smoke_new_city")
	)
	if not pause_menu.open():
		new_city_status = "new_city_open"
	new_city_checks += 1
	if pause_menu.new_city_text().is_empty():
		new_city_status = "new_city_button"
	new_city_checks += 1
	if pause_menu.focus_order().size() != BUTTON_COUNT_GUARD + 5 \
		or not pause_menu.focus_order().has("new_city"):
		new_city_status = "new_city_guard"
	new_city_checks += 1
	for _step in range(BUTTON_COUNT_GUARD):
		if pause_menu.focused_id() == "new_city":
			break
		pause_menu.handle_key(KEY_DOWN)
	if pause_menu.focused_id() != "new_city":
		new_city_status = "new_city_focus"
	new_city_checks += 1
	pause_menu.handle_key(KEY_ENTER)
	if not pause_menu.new_city_confirm_open() \
		or pause_menu.new_city_confirm_focus_id() != "new_city_cancel":
		new_city_status = "new_city_cancel_default"
	new_city_checks += 1
	if pause_menu.new_city_confirm_text().is_empty():
		new_city_status = "new_city_body"
	new_city_checks += 1
	pause_menu.handle_key(KEY_ESCAPE)
	if pause_menu.new_city_confirm_open() \
		or pause_menu.focused_id() != "new_city":
		new_city_status = "new_city_cancel_close"
	if _pause_smoke_new_city_calls != 0 \
		or AppState.new_city_requested \
		or AppState.selected_slot != new_city_slot_before \
		or pause_menu.save_call_count() != new_city_save_before:
		new_city_status = "new_city_cancel_effect"
	new_city_checks += 1
	pause_menu.handle_key(KEY_ENTER)
	if not pause_menu.new_city_confirm_open():
		new_city_status = "new_city_reopen"
	pause_menu.handle_joy_button(JOY_BUTTON_B)
	if pause_menu.new_city_confirm_open() \
		or pause_menu.focused_id() != "new_city":
		new_city_status = "new_city_pad_cancel"
	new_city_checks += 1
	pause_menu.handle_key(KEY_ENTER)
	pause_menu.handle_key(KEY_DOWN)
	if pause_menu.new_city_confirm_focus_id() != "new_city_confirm":
		new_city_status = "new_city_confirm_focus"
	new_city_checks += 1
	pause_menu.handle_key(KEY_ENTER)
	if _pause_smoke_new_city_calls != 1 \
		or not AppState.new_city_requested \
		or AppState.resume_requested \
		or AppState.selected_slot != 1 \
		or pause_menu.is_open() or get_tree().paused \
		or pause_menu.save_call_count() != new_city_save_before:
		new_city_status = "new_city_confirm_effect"
	new_city_checks += 1
	var new_city_en: String = pause_menu.new_city_text()
	i18n.set_locale("de")
	pause_menu.configure(
		i18n,
		Callable(self, "_pause_smoke_save"),
		"res://main_menu.tscn",
		Callable(self, "_pause_smoke_quit"),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		null,
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(self, "_pause_smoke_new_city")
	)
	if pause_menu.new_city_text().is_empty() or pause_menu.new_city_text() == new_city_en:
		new_city_status = "new_city_i18n"
	new_city_checks += 1
	i18n.set_locale("en")
	pause_menu.configure(
		i18n,
		Callable(self, "_pause_smoke_save"),
		"res://main_menu.tscn",
		Callable(self, "_pause_smoke_quit"),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		null,
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(self, "_pause_smoke_new_city")
	)
	AppState.new_city_requested = false
	AppState.set_slot(AppState.clamp_slot(new_city_slot_before))
	checks += new_city_checks
	if new_city_status == "ok":
		print("PAUSE_NEW_CITY status=ok checks=%d button=1 cancel=1 confirm=1 focus=1 i18n=1" % new_city_checks)
	elif status == "ok":
		status = new_city_status
		push_error("Pause menu New City smoke failed: " + new_city_status)
		print("PAUSE_NEW_CITY status=error checks=%d problem=%s" % [new_city_checks, new_city_status])

	# --- audio settings (docs/94 §12) -------------------------------------
	# The focus ring reaches the volume slider and mute toggle, Left/Right and
	# Enter drive them, the Master bus follows, and the isolated settings file
	# records the change. The real user://settings.cfg is never touched and the
	# original bus state is restored before the marker.
	if pause_menu.is_open():
		pause_menu.resume()
	# Pin the live cadence and camera toggles so the isolated settings-file
	# assertion is stable on a developer machine whose real settings.cfg chose
	# something else.
	MenuSettings.apply_autosave(MenuSettings.DEFAULT_AUTOSAVE_SECONDS)
	MenuSettings.apply_camera_edge_scroll(false)
	MenuSettings.apply_camera_zoom_to_cursor(false)
	settings_checks += 1
	if not pause_menu.open():
		settings_status = "settings_open"
	settings_checks += 1
	if pause_menu.focus_order() != ["resume", "save", "save_as", "notifications", "report", "controls", "reload_packs", "restart", "save_slot", "new_city", "main_menu", "quit", "volume", "autosave", "mute", "edge_scroll", "zoom_cursor"]:
		settings_status = "settings_focus_order"
	settings_checks += 1
	for _step in range(BUTTON_COUNT_GUARD):
		if pause_menu.focused_id() == "volume":
			break
		pause_menu.handle_key(KEY_DOWN)
	if pause_menu.focused_id() != "volume":
		settings_status = "settings_focus_volume"
	settings_checks += 1
	var volume_before: int = pause_menu.volume()
	pause_menu.handle_key(KEY_LEFT)
	var volume_lower: int = pause_menu.volume()
	if volume_lower >= volume_before and volume_before > MenuSettings.MIN_VOLUME:
		settings_status = "settings_volume_left"
	settings_checks += 1
	var expected_db := linear_to_db(clampf(float(volume_lower) / 100.0, MenuSettings.MIN_LINEAR, 1.0))
	if master_bus < 0 or absf(AudioServer.get_bus_volume_db(master_bus) - expected_db) > 0.01:
		settings_status = "settings_bus_volume"
	settings_checks += 1
	pause_menu.handle_key(KEY_RIGHT)
	var volume_raised: int = pause_menu.volume()
	if volume_raised <= volume_lower:
		settings_status = "settings_volume_right"
	settings_checks += 1
	var persisted_volume: Dictionary = MenuSettings.load_from(settings_path)
	if not bool(persisted_volume.get("loaded", false)) \
		or int(persisted_volume.get("volume", -1)) != volume_raised:
		settings_status = "settings_persist_volume"
	settings_checks += 1
	# The pause menu exposes the same cadence row so a player can change it
	# mid-session; the change reaches the live world and persists immediately.
	pause_menu.handle_key(KEY_DOWN)
	if pause_menu.focused_id() != "autosave":
		settings_status = "settings_focus_autosave"
	settings_checks += 1
	if pause_menu.autosave_seconds() != MenuSettings.DEFAULT_AUTOSAVE_SECONDS:
		settings_status = "settings_autosave_load"
	settings_checks += 1
	pause_menu.handle_key(KEY_RIGHT)
	var persisted_autosave: Dictionary = MenuSettings.load_from(settings_path)
	if pause_menu.autosave_seconds() != 300 \
		or MenuSettings.autosave_seconds != 300 \
		or not is_equal_approx(_autosave_interval, 300.0) \
		or _autosave_accum != 0.0:
		settings_status = "settings_autosave_apply"
	settings_checks += 1
	if int(persisted_autosave.get("autosave_seconds", -1)) != 300:
		settings_status = "settings_autosave_persist"
	settings_checks += 1
	pause_menu.handle_key(KEY_LEFT)
	if pause_menu.autosave_seconds() != MenuSettings.DEFAULT_AUTOSAVE_SECONDS \
		or MenuSettings.autosave_seconds != MenuSettings.DEFAULT_AUTOSAVE_SECONDS \
		or not is_equal_approx(_autosave_interval, float(MenuSettings.DEFAULT_AUTOSAVE_SECONDS)):
		settings_status = "settings_autosave_restore"
	settings_checks += 1
	pause_menu.handle_key(KEY_DOWN)
	if pause_menu.focused_id() != "mute":
		settings_status = "settings_focus_mute"
	settings_checks += 1
	pause_menu.handle_key(KEY_ENTER)
	var persisted_mute: Dictionary = MenuSettings.load_from(settings_path)
	if master_bus < 0 or not AudioServer.is_bus_mute(master_bus) or not pause_menu.muted() \
		or not bool(persisted_mute.get("muted", false)):
		settings_status = "settings_mute"
	settings_checks += 1
	# Pointer-camera rows follow Mute: keyboard/D-pad toggles apply live and
	# persist immediately, and the running camera picks up the live flags.
	pause_menu.handle_key(KEY_DOWN)
	if pause_menu.focused_id() != "edge_scroll":
		settings_status = "settings_focus_edge"
	settings_checks += 1
	pause_menu.handle_key(KEY_RIGHT)
	var persisted_edge: Dictionary = MenuSettings.load_from(settings_path)
	if not pause_menu.camera_edge_scroll() \
		or not MenuSettings.camera_edge_scroll \
		or not bool(persisted_edge.get("camera_edge_scroll", false)):
		settings_status = "settings_edge_toggle"
	settings_checks += 1
	pause_menu.handle_key(KEY_DOWN)
	if pause_menu.focused_id() != "zoom_cursor":
		settings_status = "settings_focus_zoom"
	settings_checks += 1
	pause_menu.handle_key(KEY_ENTER)
	var persisted_zoom: Dictionary = MenuSettings.load_from(settings_path)
	if not pause_menu.camera_zoom_to_cursor() \
		or not MenuSettings.camera_zoom_to_cursor \
		or not bool(persisted_zoom.get("camera_zoom_to_cursor", false)):
		settings_status = "settings_zoom_toggle"
	settings_checks += 1
	if pause_menu.is_open():
		pause_menu.resume()
	_process(0.01)
	if mayor_camera == null or not mayor_camera.edge_scroll \
		or not mayor_camera.zoom_to_cursor:
		settings_status = "settings_camera_live"
	settings_checks += 1
	MenuSettings.apply_camera_edge_scroll(false)
	MenuSettings.apply_camera_zoom_to_cursor(false)
	if mayor_camera != null:
		mayor_camera.set_edge_scroll(false)
		mayor_camera.set_zoom_to_cursor(false)
	var settings_a11y: Dictionary = pause_menu.accessibility_snapshot().get("settings", {}) as Dictionary
	var volume_entry: Dictionary = settings_a11y.get("volume", {}) as Dictionary
	var mute_entry: Dictionary = settings_a11y.get("mute", {}) as Dictionary
	var volume_desc := str(volume_entry.get("description", ""))
	var mute_desc := str(mute_entry.get("description", ""))
	if str(volume_entry.get("name", "")).is_empty() or volume_desc.is_empty() \
		or not volume_desc.contains(str(pause_menu.volume())) \
		or str(mute_entry.get("name", "")).is_empty() or mute_desc.is_empty() \
		or volume_desc.length() > 160 or mute_desc.length() > 160:
		settings_status = "settings_a11y"
	settings_checks += 1
	if pause_menu.settings_save_count() < 3 or pause_menu.settings_failure_count() != 0:
		settings_status = "settings_saves"
	settings_checks += 1
	if pause_menu.is_open():
		pause_menu.resume()
	if master_bus >= 0:
		AudioServer.set_bus_volume_db(master_bus, original_db)
		AudioServer.set_bus_mute(master_bus, original_muted)
	if FileAccess.file_exists(settings_path):
		DirAccess.remove_absolute(absolute_settings)
	checks += settings_checks
	if settings_status == "ok":
		print("PAUSE_MENU_SETTINGS status=ok checks=%d" % settings_checks)
	elif status == "ok":
		status = settings_status
		push_error("Pause menu settings smoke failed: " + settings_status)
		print("PAUSE_MENU_SETTINGS status=error checks=%d problem=%s" % [settings_checks, settings_status])

	if status == "ok":
		print("PAUSE_MENU status=ok checks=%d a11y=1 focus=1 pad=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Pause menu smoke failed: " + status)
		print("PAUSE_MENU status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)


func _run_resume_smoke() -> void:
	var placed: Dictionary = core.world_place_blueprint(SEED, blueprint_path, FIXTURE_X, FIXTURE_Z, 0.0)
	var saved: Dictionary = core.world_save(save_path)
	var loaded: Dictionary = core.world_load(save_path, SEED)
	var ok: bool = bool(placed.get("ok", false)) and bool(saved.get("ok", false)) \
		and bool(loaded.get("ok", false)) and core.world_placement_count() == 1
	print("RESUME status=%s placements=%d" % ["ok" if ok else "failed", core.world_placement_count()])
	get_tree().quit(0 if ok else 1)

## One-way roads smoke: direction cycling, directed add/charge, arrow overlay,
## reverse/conflict rejection, save round-trip, and pad cancel.
func _run_one_way_roads_smoke() -> void:
	var checks := 0
	var failures: Array[String] = []
	core.road_clear()
	core.economy_clear()
	road_mode = false
	_toggle_road_mode()
	_smoke_press_key(KEY_Q)
	checks += 1
	if road_direction != ROAD_DIRECTION_FORWARD:
		failures.append("cycle")
	_smoke_press_key(KEY_Q)
	_smoke_press_key(KEY_Q)
	checks += 1
	if road_direction != ROAD_DIRECTION_TWO_WAY:
		failures.append("cycle_back")

	# A two-way run keeps the old cost and payload.
	var two := _add_road(150, 150, 170, 150)
	var roads: Array = core.roads().get("roads", [])
	checks += 1
	if not bool(two.get("ok", false)) or roads.size() != 1 \
			or bool(roads[0].get("one_way", true)):
		failures.append("two_way")

	# A directed run stores its direction and keeps the same charge.
	var one := _add_road(150, 160, 170, 160, true)
	roads = core.roads().get("roads", [])
	var one_road: Dictionary = roads[-1] if roads.size() > 1 else {}
	checks += 1
	if not bool(one.get("ok", false)) or not bool(one_road.get("one_way", false)):
		failures.append("set")
	checks += 1
	if absf(float(one.get("cost", 0.0)) - 20.0 * 250.0) > 0.01:
		failures.append("cost")

	# The arrow overlay follows the committed direction.
	checks += 1
	if road_arrow_instance == null or road_arrow_multimesh == null \
			or not road_arrow_instance.visible \
			or road_arrow_multimesh.visible_instance_count < 1:
		failures.append("arrow")

	# A reversed run keeps its direction, and unknown direction edits are
	# refused without touching the store (the core test proves reverse travel
	# is blocked for the same data).
	var west := _add_road(170, 170, 150, 170, true)
	roads = core.roads().get("roads", [])
	var west_road: Dictionary = west.get("road", {})
	var refused: Dictionary = core.road_set_one_way(SEED, 999999, true)
	checks += 1
	if not bool(west.get("ok", false)) \
			or int(west_road.get("start", [0, 0])[0]) <= int(west_road.get("end", [0, 0])[0]) \
			or bool(refused.get("ok", true)) \
			or str(refused.get("error_code", "")) != "unknown_id":
		failures.append("reverse_blocked")

	# Direction survives a world save: only one-way segments carry the key.
	var path := OS.get_user_data_dir().path_join("one_way_roads_smoke.json")
	var saved: Dictionary = core.world_save(path)
	var saved_text := FileAccess.get_file_as_string(path)
	checks += 1
	if not bool(saved.get("ok", false)) \
			or not saved_text.contains("\"one_way\": true"):
		failures.append("persist")

	# Pad cancel leaves road mode without touching the roads.
	checks += 1
	if not _dispatch_gamepad("ui_cancel") or road_mode:
		failures.append("pad")

	checks += 1
	var german = WorldI18n.new("de")
	if german.t("base.ui.modal.road_direction_one_way") \
			== i18n.t("base.ui.modal.road_direction_one_way"):
		failures.append("i18n")

	var status := "ok" if failures.is_empty() else "failed"
	print(
		"ONE_WAY_ROADS status=%s checks=%d set=%d reverse_blocked=%d two_way=%d arrow=%d persist=%d pad=%d i18n=%d"
		% [
			status, checks, int(not failures.has("set")),
			int(not failures.has("reverse_blocked")), int(not failures.has("two_way")),
			int(not failures.has("arrow")), int(not failures.has("persist")),
			int(not failures.has("pad")), int(not failures.has("i18n")),
		]
	)
	for failure in failures:
		printerr("ONE_WAY_ROADS_FAIL %s" % failure)
	get_tree().quit(0 if failures.is_empty() else 1)


## Drag-run smoke: drives the real anchor, preview, commit, cancel, undo, and
## pad/keyboard start-end paths through the same handlers the player uses.
func _run_road_drag_smoke() -> void:
	var status := "ok"
	var checks := 0
	core.road_clear()
	core.economy_clear()
	road_last_run_ids.clear()
	road_last_run_cost = 0.0
	road_mode = false
	_toggle_road_mode()
	if not road_mode:
		status = "road_mode"

	# 1. Preview: one fixed MultiMesh, 20 m run, live cost.
	checks += 1
	var mesh_before: Mesh = road_preview_multimesh.mesh
	_road_pointer_down_cell(Vector2i(180, 125))
	_road_pointer_move_cell(Vector2i(200, 125))
	var preview_ok: bool = road_drag_active and road_preview_length == 20
	preview_ok = preview_ok and absf(road_preview_cost - 20.0 * 250.0) < 0.01
	preview_ok = preview_ok and road_preview_valid
	preview_ok = preview_ok and road_preview_multimesh.visible_instance_count == 20
	preview_ok = preview_ok and road_preview_bad_multimesh.visible_instance_count == 0
	preview_ok = preview_ok and road_preview_multimesh.mesh == mesh_before
	preview_ok = preview_ok and road_preview_multimesh.instance_count == MAX_ROAD_PREVIEW_CELLS
	if not preview_ok:
		status = "preview"
	if status == "ok":
		checks += 1
		var motion_before := MenuSettings.ensure_reduced_motion_loaded()
		MenuSettings.apply_reduced_motion(true)
		road_preview_pulse_time = 1.0
		_update_road_preview_pulse(0.5)
		if road_preview_pulse_time != 0.0 or not is_equal_approx(
				road_preview_material.emission_energy_multiplier, ROAD_PREVIEW_EMISSION):
			status = "reduced_motion"
		MenuSettings.apply_reduced_motion(motion_before)
	if status == "ok":
		checks += 1
		if MenuSettings.ensure_reduced_motion_loaded():
			status = "reduced_motion_restore"

	# 2. Commit and undo: exact charge and exact refund.
	var balance_before := STARTING_TREASURY
	if status == "ok":
		checks += 1
		if not _road_pointer_up_cell(Vector2i(200, 125)):
			status = "commit"
		if core.road_count() != 1 or road_last_run_ids.size() != 1:
			status = "commit_count"
		balance_before = float(core.economy_state().get("balance", 0.0))
		if absf(balance_before - (STARTING_TREASURY - road_last_run_cost)) > 0.01:
			status = "commit_charge"
		if road_preview_multimesh.visible_instance_count != 0:
			status = "commit_preview"
	if status == "ok":
		checks += 1
		var charged := road_last_run_cost
		if not _undo_road_run():
			status = "undo"
		var restored := float(core.economy_state().get("balance", 0.0))
		if core.road_count() != 0 or not road_last_run_ids.is_empty():
			status = "undo_count"
		if absf(restored - (balance_before + charged)) > 0.01:
			status = "refund"
		if road_preview_multimesh.visible_instance_count != 0:
			status = "undo_preview"

	# 3. Cancel: no road and no charge.
	if status == "ok":
		checks += 1
		var before_cancel := float(core.economy_state().get("balance", 0.0))
		_road_pointer_down_cell(Vector2i(180, 125))
		_road_pointer_move_cell(Vector2i(200, 125))
		_cancel_road_run()
		var after_cancel := float(core.economy_state().get("balance", 0.0))
		if core.road_count() != 0 or road_drag_active:
			status = "cancel_state"
		if absf(after_cancel - before_cancel) > 0.01:
			status = "cancel_charge"
		if road_preview_multimesh.visible_instance_count != 0:
			status = "cancel_preview"

	# 4. Atomic invalid run: water marks the preview invalid and the commit is
	# refused with the single-placement code, leaving the run and treasury alone.
	if status == "ok":
		checks += 1
		var before_invalid := float(core.economy_state().get("balance", 0.0))
		_road_pointer_down_cell(Vector2i(120, 128))
		_road_pointer_move_cell(Vector2i(136, 128))
		if road_preview_valid or road_preview_error != "water":
			status = "invalid_preview"
		if road_preview_multimesh.visible_instance_count + road_preview_bad_multimesh.visible_instance_count != 16:
			status = "invalid_cells"
		if road_preview_bad_multimesh.visible_instance_count == 0:
			status = "invalid_blocked_pool"
		var has_blocked := false
		for flag in road_preview_cells_valid:
			if flag == 0:
				has_blocked = true
		if not has_blocked:
			status = "invalid_flags"
		if _road_pointer_up_cell(Vector2i(136, 128)):
			status = "invalid_commit"
		if core.road_count() != 0:
			status = "invalid_count"
		if absf(float(core.economy_state().get("balance", 0.0)) - before_invalid) > 0.01:
			status = "invalid_charge"
		if not road_drag_active:
			status = "invalid_anchor"
		_cancel_road_run()

	# 5. Keyboard-only: the existing primary (Enter/build) starts and ends the run.
	if status == "ok":
		checks += 1
		target_x = 180.0
		target_z = 125.0
		_smoke_press_key(bound_key("build"))
		target_x = 190.0
		_smoke_press_key(bound_key("build"))
		if core.road_count() != 1 or road_last_run_ids.size() != 1:
			status = "keyboard"
		if not _undo_road_run():
			status = "keyboard_undo"

	# 6. Pad-only: A starts and ends the same run; B cancels an armed run.
	if status == "ok":
		checks += 1
		target_x = 180.0
		target_z = 125.0
		if not _dispatch_gamepad("ui_accept"):
			status = "pad_start"
		target_x = 195.0
		if not _dispatch_gamepad("ui_accept"):
			status = "pad_commit"
		if core.road_count() != 1 or road_last_run_ids.size() != 1:
			status = "pad_count"
		if not _undo_road_run():
			status = "pad_undo"
	if status == "ok":
		checks += 1
		target_x = 180.0
		target_z = 125.0
		_dispatch_gamepad("ui_accept")
		if not road_drag_active:
			status = "pad_arm"
		if not _dispatch_gamepad("ui_cancel"):
			status = "pad_cancel"
		if road_drag_active or core.road_count() != 0:
			status = "pad_cancel_state"
		if not road_mode:
			status = "pad_mode"

	if status == "ok":
		print("ROAD_DRAG status=ok checks=%d preview=1 cost=1 atomic=1 cancel=1 undo=1 refund=1 pad=1" % checks)
		get_tree().quit(0)
	else:
		push_error("Road drag smoke failed: " + status)
		print("ROAD_DRAG status=error checks=%d problem=%s" % [checks, status])
		get_tree().quit(1)
func _run_bulldoze_smoke() -> void:
	i18n.set_locale("en")
	var checks := 0
	var failure := ""
	var early_ok := false
	var late_ok := false
	var escrow_ok := false
	var road_ok := false
	var occupied_ok := false
	var cancel_ok := false
	var ledger_ok := true
	var reduced_ok := false
	var material_cost := 0.0

	if not _ensure_blueprint():
		failure = "blueprint"

	# 1) Complete inside 24 simulated hours: full material refund.
	if failure == "":
		checks += 1
		var placed := _smoke_bulldoze_place()
		if not bool(placed.get("ok", false)):
			failure = "early_place:" + str(placed.get("error_code", ""))
		else:
			var id := int((placed.get("placement", {}) as Dictionary).get("id", -1))
			checks += 1
			if not _smoke_bulldoze_complete(id):
				failure = "early_complete"
			var before: Dictionary = core.economy_state()
			var quote: Dictionary = core.world_bulldoze_preview(SEED, id)
			material_cost = float(quote.get("material_cost", 0.0))
			checks += 1
			early_ok = failure == "" \
				and bool(quote.get("ok", false)) \
				and bool(quote.get("complete", false)) \
				and bool(quote.get("requires_confirm", false)) \
				and absf(float(quote.get("refund", -1.0)) - material_cost) <= 0.01
			var result: Dictionary = core.world_bulldoze(SEED, id)
			checks += 1
			early_ok = early_ok \
				and bool(result.get("ok", false)) \
				and core.world_placement_count() == 0 \
				and _smoke_bulldoze_delta(before, quote, result)
			ledger_ok = ledger_ok and early_ok
			if not early_ok:
				failure = "early_refund"

	# 2) Complete, then age past the window: 50% (never above the charge).
	if failure == "":
		checks += 1
		var placed := _smoke_bulldoze_place()
		if not bool(placed.get("ok", false)):
			failure = "late_place:" + str(placed.get("error_code", ""))
		else:
			var id := int((placed.get("placement", {}) as Dictionary).get("id", -1))
			checks += 1
			if not _smoke_bulldoze_complete(id):
				failure = "late_complete"
			# The treasury clock is the refund clock. Two full days puts the
			# completion timestamp outside the 24-hour window.
			core.economy_tick(SEED, 86400.0)
			core.economy_tick(SEED, 86400.0)
			var before: Dictionary = core.economy_state()
			var quote: Dictionary = core.world_bulldoze_preview(SEED, id)
			var expected := minf(material_cost * 0.5, float(quote.get("charged", 0.0)))
			checks += 1
			late_ok = bool(quote.get("ok", false)) \
				and bool(quote.get("complete", false)) \
				and absf(float(quote.get("refund", -1.0)) - expected) <= 0.01 \
				and float(quote.get("age_s", 0.0)) > 86400.0
			var result: Dictionary = core.world_bulldoze(SEED, id)
			checks += 1
			late_ok = late_ok \
				and bool(result.get("ok", false)) \
				and _smoke_bulldoze_delta(before, quote, result)
			ledger_ok = ledger_ok and late_ok
			if not late_ok:
				failure = "late_refund"

	# 3) In progress: refund only the escrow already charged.
	if failure == "":
		checks += 1
		var placed := _smoke_bulldoze_place()
		if not bool(placed.get("ok", false)):
			failure = "escrow_place:" + str(placed.get("error_code", ""))
		else:
			var id := int((placed.get("placement", {}) as Dictionary).get("id", -1))
			var before: Dictionary = core.economy_state()
			var quote: Dictionary = core.world_bulldoze_preview(SEED, id)
			var charged := float(quote.get("charged", 0.0))
			checks += 1
			escrow_ok = bool(quote.get("ok", false)) \
				and not bool(quote.get("complete", false)) \
				and charged > 0.0 \
				and absf(float(quote.get("refund", -1.0)) - charged) <= 0.01 \
				and float(quote.get("refund", 0.0)) < material_cost \
				and not bool(quote.get("requires_confirm", true))
			var result: Dictionary = core.world_bulldoze(SEED, id)
			checks += 1
			escrow_ok = escrow_ok \
				and bool(result.get("ok", false)) \
				and _smoke_bulldoze_delta(before, quote, result)
			ledger_ok = ledger_ok and escrow_ok
			if not escrow_ok:
				failure = "escrow_refund"

	# 4) Road segment: charged through the road ledger, refunded in full when
	# removed inside the 24-hour window, so no confirmation is required.
	if failure == "":
		checks += 1
		if not _add_road(180, 125, 200, 125):
			failure = "road_add"
		else:
			var road_id := -1
			for road in core.roads().get("roads", []):
				road_id = int(road.get("id", -1))
			checks += 1
			var before: Dictionary = core.economy_state()
			var quote: Dictionary = core.road_bulldoze_preview(SEED, road_id)
			var result: Dictionary = core.road_bulldoze(SEED, road_id)
			_rebuild_roads()
			checks += 1
			var after: Dictionary = core.economy_state()
			var road_refund := float(quote.get("refund", -1.0))
			var road_charged := float(quote.get("charged", 0.0))
			road_ok = road_id >= 0 \
				and bool(quote.get("ok", false)) \
				and str(quote.get("kind", "")) == "road" \
				and road_charged > 0.0 \
				and is_equal_approx(road_refund, road_charged) \
				and not bool(quote.get("requires_confirm", true)) \
				and bool(result.get("ok", false)) \
				and core.road_count() == 0 \
				and core.world_placement_count() == 0 \
				and absf(float(after.get("balance", 0.0)) - float(before.get("balance", 0.0)) - road_refund) <= 0.01
			ledger_ok = ledger_ok and road_ok
			if not road_ok:
				failure = "road"

	# 5) Occupied: residents are displaced, confirmation is mandatory, and the
	# population drops by exactly the reported household.
	if failure == "":
		checks += 1
		var placed := _smoke_bulldoze_place()
		if not bool(placed.get("ok", false)):
			failure = "occupied_place:" + str(placed.get("error_code", ""))
		else:
			var id := int((placed.get("placement", {}) as Dictionary).get("id", -1))
			checks += 1
			if not _smoke_bulldoze_complete(id):
				failure = "occupied_complete"
			core.economy_tick(SEED, 1.0)
			core.population_tick(SEED, 120.0)
			var before: Dictionary = core.economy_state()
			var quote: Dictionary = core.world_bulldoze_preview(SEED, id)
			var residents := int(quote.get("residents", 0))
			checks += 1
			occupied_ok = residents > 0 \
				and bool(quote.get("occupied", false)) \
				and bool(quote.get("requires_confirm", false))
			var result: Dictionary = core.world_bulldoze(SEED, id)
			checks += 1
			occupied_ok = occupied_ok \
				and bool(result.get("ok", false)) \
				and int(result.get("population_after", -1)) \
					== int(result.get("population_before", 0)) - residents \
				and _smoke_bulldoze_delta(before, quote, result)
			ledger_ok = ledger_ok and occupied_ok
			if not occupied_ok:
				failure = "occupied"

	# 6) Cancel at the real confirmation step leaves placements, treasury, and
	# population untouched and never calls the bridge removal.
	if failure == "":
		checks += 1
		var placed := _smoke_bulldoze_place()
		if not bool(placed.get("ok", false)):
			failure = "cancel_place:" + str(placed.get("error_code", ""))
		else:
			var id := int((placed.get("placement", {}) as Dictionary).get("id", -1))
			checks += 1
			if not _smoke_bulldoze_complete(id):
				failure = "cancel_complete"
			selected_id = id
			_toggle_bulldoze_mode()
			_refresh_bulldoze_target(true)
			var checksum_before := str(core.world_placement_checksum())
			var balance_before := float(core.economy_state().get("balance", 0.0))
			var population_before := int(core.population_state().get("population", 0))
			var armed := _bulldoze_confirm_or_remove()
			var confirm_text: String = modal_label.text
			var a11y_name: String = bulldoze_button.accessibility_name
			var expected_refund := float(core.world_bulldoze_preview(SEED, id).get("refund", 0.0))
			checks += 1
			cancel_ok = armed and confirm_text.contains(i18n.format_float(expected_refund, 2))
			cancel_ok = cancel_ok and _cancel_bulldoze()
			checks += 1
			cancel_ok = cancel_ok \
				and str(core.world_placement_checksum()) == checksum_before \
				and absf(float(core.economy_state().get("balance", 0.0)) - balance_before) <= 0.01 \
				and int(core.population_state().get("population", 0)) == population_before \
				and core.world_placement_count() == 1
			cancel_ok = cancel_ok \
				and a11y_name.contains("Acceptance House") \
				and a11y_name.contains(i18n.format_float(expected_refund, 2))
			if not cancel_ok:
				failure = "cancel"
			# Leave the mode and clean up without exercising the UI again.
			if bulldoze_mode:
				_cancel_bulldoze()
			core.world_bulldoze(SEED, id)

	# 7) Reduced motion never pulses the red outline.
	checks += 1
	MenuSettings.apply_reduced_motion(false)
	var moving := not is_equal_approx(
		_bulldoze_pulse_energy(0.0), _bulldoze_pulse_energy(0.21))
	MenuSettings.apply_reduced_motion(true)
	var still := is_equal_approx(
		_bulldoze_pulse_energy(0.0), _bulldoze_pulse_energy(0.21))
	MenuSettings.apply_reduced_motion(false)
	reduced_ok = moving and still
	if failure == "" and not reduced_ok:
		failure = "reduced_motion"

	# 8) Bulldoze never records an undo entry. The placement store has no undo
	# surface at all, and the scene keeps no bulldoze history; Ctrl+Z stays with
	# the editor/road-run paths and can never restore a demolished building.
	checks += 1
	ledger_ok = ledger_ok and not (core.world_placements() as Dictionary).has("undo")

	# 9) Rectangle drag: two placements plus a road, one prompt, one batch
	# refund, one undo, the 64-item cap, and the pad A/D-pad/A/B path.
	var drag_rect_ok := false
	var drag_refund_ok := false
	var drag_undo_ok := false
	var drag_cap_ok := false
	var drag_pad_ok := false
	var drag_checks := 0
	var drag_placement_checksum := ""
	var drag_road_checksum := ""
	var drag_balance_before := 0.0
	var drag_expected := 0.0
	if failure == "":
		drag_checks += 1
		var first := _smoke_bulldoze_place()
		var second: Dictionary = {"ok": false}
		for offset in [
			Vector2(24.0, 0.0), Vector2(0.0, 24.0), Vector2(-24.0, 0.0),
			Vector2(0.0, -24.0), Vector2(32.0, 32.0), Vector2(-32.0, 32.0),
		]:
			second = core.world_place_blueprint(
				SEED, blueprint_path, FIXTURE_X + offset.x, FIXTURE_Z + offset.y, 0.0
			)
			if bool(second.get("ok", false)):
				break
		if not bool(first.get("ok", false)) or not bool(second.get("ok", false)):
			failure = "drag_place"
		elif not bool(_add_road(180, 125, 200, 125).get("ok", false)):
			failure = "drag_road"
		else:
			var first_id := int((first.get("placement", {}) as Dictionary).get("id", -1))
			var second_id := int((second.get("placement", {}) as Dictionary).get("id", -1))
			drag_expected = float(core.world_bulldoze_preview(SEED, first_id).get("refund", 0.0))
			drag_expected += float(core.world_bulldoze_preview(SEED, second_id).get("refund", 0.0))
			for road in core.roads().get("roads", []):
				drag_expected += float(core.road_bulldoze_preview(SEED, int(road.get("id", -1))).get("refund", 0.0))
			drag_placement_checksum = str(core.world_placement_checksum())
			drag_road_checksum = str(core.road_checksum())
			drag_balance_before = float(core.economy_state().get("balance", 0.0))
			if bulldoze_mode:
				_cancel_bulldoze()
			_toggle_bulldoze_mode()
			_bulldoze_drag_begin(Vector2i(158, 98))
			_bulldoze_drag_hover_at(Vector2i(300, 260))
			var armed := _bulldoze_drag_finish()
			drag_checks += 1
			drag_rect_ok = armed and bulldoze_drag_armed 				and bulldoze_drag_items.size() == 3 				and bulldoze_drag_outline.visible 				and modal_label.text.contains("3")
			drag_refund_ok = absf(bulldoze_drag_refund - drag_expected) <= 0.01 				and modal_label.text.contains(i18n.format_float(drag_expected, 2))
			if not (drag_rect_ok and drag_refund_ok):
				failure = "drag_rect"
			var applied := _bulldoze_drag_apply()
			drag_checks += 1
			drag_rect_ok = drag_rect_ok and applied 				and core.world_placement_count() == 0 and core.road_count() == 0
			var credited := float(core.economy_state().get("balance", 0.0)) - drag_balance_before
			drag_refund_ok = drag_refund_ok and absf(credited - drag_expected) <= 0.01
			if not (drag_rect_ok and drag_refund_ok):
				failure = "drag_apply"
		if failure == "":
			drag_checks += 1
			drag_undo_ok = _undo_bulldoze_drag() 				and core.world_placement_count() == 2 				and core.road_count() == 1 				and str(core.world_placement_checksum()) == drag_placement_checksum 				and str(core.road_checksum()) == drag_road_checksum 				and absf(float(core.economy_state().get("balance", 0.0)) - drag_balance_before) <= 0.01
			if not drag_undo_ok:
				failure = "drag_undo"
		# Pad: A starts, D-pad expands, A confirms, A applies.
		if failure == "":
			drag_checks += 1
			if bulldoze_mode:
				_cancel_bulldoze()
			core.world_clear_placements()
			core.road_clear()
			_clear_placed_nodes()
			_rebuild_roads()
			var pad_place := _smoke_bulldoze_place()
			_toggle_bulldoze_mode()
			target_x = FIXTURE_X
			target_z = FIXTURE_Z
			var pad_start := _bulldoze_pad_accept()
			target_x = FIXTURE_X + 20.0
			var pad_stroke := _bulldoze_drag_pad_stroke()
			var pad_arm := _bulldoze_pad_accept()
			var pad_apply := _bulldoze_pad_accept()
			drag_pad_ok = bool(pad_place.get("ok", false)) 				and pad_start and pad_stroke and pad_arm and pad_apply 				and core.world_placement_count() == 0
			if not drag_pad_ok:
				failure = "drag_pad"
		# Cap: the UI names the 64-target cap and the overflow count.
		if failure == "":
			drag_checks += 1
			if bulldoze_mode:
				_cancel_bulldoze()
			bulldoze_drag_items.clear()
			for index in range(BULLDOZE_DRAG_MAX):
				bulldoze_drag_items.append({"kind": "building", "id": index})
			bulldoze_drag_capped = 3
			bulldoze_drag_refund = 1234.0
			_refresh_bulldoze_drag_readout()
			drag_cap_ok = BULLDOZE_DRAG_MAX == 64 \
				and bulldoze_label.text.contains("64") \
				and bulldoze_label.text.contains("3")
			_clear_bulldoze_drag_state()
			if not drag_cap_ok:
				failure = "drag_cap"

	if failure != "":
		print("BULLDOZE status=error checks=%d reason=%s early=%d late=%d escrow=%d road=%d occupied=%d cancel=%d ledger=%d" % [
			checks,
			failure,
			1 if early_ok else 0,
			1 if late_ok else 0,
			1 if escrow_ok else 0,
			1 if road_ok else 0,
			1 if occupied_ok else 0,
			1 if cancel_ok else 0,
			1 if ledger_ok and early_ok and late_ok and escrow_ok and road_ok and occupied_ok and cancel_ok else 0,
		])
		get_tree().quit(1)
		return
	print("BULLDOZE status=ok checks=%d early=1 late=1 escrow=1 road=1 occupied=1 cancel=1 ledger=1" % checks)
	print("BULLDOZE_DRAG status=ok checks=%d rect=1 refund=1 undo=1 cap=1 pad=1" % drag_checks)
	get_tree().quit(0)

func _smoke_bulldoze_place() -> Dictionary:
	return core.world_place_blueprint(SEED, blueprint_path, FIXTURE_X, FIXTURE_Z, 0.0)

func _smoke_bulldoze_complete(id: int) -> bool:
	core.construction_add_materials(100000)
	for _step in range(4):
		core.construction_tick(3600.0)
		if bool(_construction_site_for(id).get("complete", false)):
			return true
	return false

func _smoke_bulldoze_delta(before: Dictionary, quote: Dictionary, result: Dictionary) -> bool:
	var refund := float(result.get("refund", -1.0))
	var delta := float(result.get("balance_after", 0.0)) - float(before.get("balance", 0.0))
	return is_equal_approx(refund, float(quote.get("refund", -2.0))) \
		and absf(delta - refund) <= 0.01 \
		and refund <= float(quote.get("charged", 0.0)) + 0.001 \
		and refund >= 0.0

## Deterministic valid targets around the scene fixture. Each candidate goes
## through the real preview validation, so water, slopes, and the already
## placed fixture are skipped instead of being hard-coded. Targets stay at least
## 24 m apart so two copies cannot overlap each other.
func _stamp_targets(count: int) -> Array:
	var found: Array = []
	for radius in [28.0, 36.0, 44.0, 52.0, 60.0]:
		for step in 32:
			if found.size() >= count:
				return found
			var angle := TAU * float(step) / 32.0
			var candidate := Vector2(
				FIXTURE_X + cos(angle) * radius, FIXTURE_Z + sin(angle) * radius
			)
			var far_enough := true
			for other in found:
				if candidate.distance_to(other) < 20.0:
					far_enough = false
					break
			if not far_enough:
				continue
			target_x = candidate.x
			target_z = candidate.y
			rotation_deg = 0
			_refresh_preview(true)
			if preview_valid:
				found.append(candidate)
	return found


func _latest_placement() -> Dictionary:
	var newest: Dictionary = {}
	var newest_id := -1
	for placement in core.world_placements().get("placements", []):
		var id := int(placement.get("id", -1))
		if id > newest_id:
			newest_id = id
			newest = placement
	return newest


## Headless stamp contract (docs/100 B-30). Keyboard first, then the pad. Every
## copy goes through the real `_place_at_target` -> bridge path, so it is charged
## and creates a construction site exactly like a single placement.
func _run_stamp_contract() -> Dictionary:
	var checks := 0
	var failure := ""
	var arm_ok := false
	var twice_ok := false
	var charge_ok := false
	var rotate_ok := false
	var exit_ok := false
	var invalid_ok := false
	var pad_ok := false
	var targets := _stamp_targets(4)
	if blueprint_path.is_empty() or blueprint_info.is_empty():
		failure = "blueprint"
	elif targets.size() < 4:
		failure = "targets"
	var cost := snappedf(float(blueprint_info.get("material_cost", 0.0)) * 0.03, 0.01)
	if failure == "" and cost <= 0.0:
		failure = "cost"
	if failure == "":
		i18n.set_locale("en")
		var before_count: int = core.world_placement_count()
		var before_sites := int(core.construction_summary().get("sites", 0))
		var before_spent := float(core.economy_state().get("construction_spent", 0.0))
		var before_balance := float(core.economy_state().get("balance", 0.0))

		# Arm through the real Shift+B handler.
		_smoke_press_key(KEY_B, true)
		checks += 1
		arm_ok = stamp_mode and stamp_chip != null and stamp_chip.visible
		arm_ok = arm_ok and stamp_chip_label != null
		arm_ok = arm_ok and stamp_chip_label.text.contains("Stamp · ")
		arm_ok = arm_ok and stamp_chip_label.text.contains("Esc to finish")
		arm_ok = arm_ok and stamp_button != null
		arm_ok = arm_ok and stamp_button.text == i18n.t("base.ui.stamp.active")
		if not arm_ok and failure == "":
			failure = "arm"

		# First copy: charged, one new site, stays armed.
		target_x = targets[0].x
		target_z = targets[0].y
		rotation_deg = 0
		_refresh_preview(true)
		var first := _place_at_target()
		checks += 1
		if not first and failure == "":
			failure = "first_place"
		twice_ok = first
		twice_ok = twice_ok and core.world_placement_count() == before_count + 1
		twice_ok = twice_ok and int(core.construction_summary().get("sites", 0)) == before_sites + 1
		twice_ok = twice_ok and stamp_mode and stamp_count == 1
		twice_ok = twice_ok and stamp_chip_label.text.contains("1 placed")
		if not twice_ok and failure == "":
			failure = "first_result"

		# R rotates between stamps through the real key handler.
		_smoke_press_key(bound_key("rotate"))
		checks += 1
		if rotation_deg != 90 and failure == "":
			failure = "rotate"

		# Second copy.
		target_x = targets[1].x
		target_z = targets[1].y
		_refresh_preview(true)
		var second := _place_at_target()
		checks += 1
		if not second and failure == "":
			failure = "second_place"
		var latest := _latest_placement()
		rotate_ok = second and int(latest.get("rotation_deg", -1)) == 90
		if not rotate_ok and failure == "":
			failure = "rotate_record"
		twice_ok = twice_ok and second
		twice_ok = twice_ok and core.world_placement_count() == before_count + 2
		twice_ok = twice_ok and stamp_mode and stamp_count == 2

		# Both copies charged the normal price (3% of material cost each).
		checks += 1
		charge_ok = absf(float(core.economy_state().get("construction_spent", 0.0)) - (before_spent + cost * 2.0)) < 0.02
		charge_ok = charge_ok and absf(float(core.economy_state().get("balance", 0.0)) - (before_balance - cost * 2.0)) < 0.02
		charge_ok = charge_ok and int(core.construction_summary().get("sites", 0)) == before_sites + 2
		if not charge_ok and failure == "":
			failure = "charge"

		# An invalid (water) target keeps the mode armed and changes nothing.
		var count_before_invalid: int = core.world_placement_count()
		var balance_before_invalid := float(core.economy_state().get("balance", 0.0))
		target_x = 128.0
		target_z = 128.0
		rotation_deg = 0
		_refresh_preview(true)
		var invalid_place := _place_at_target()
		checks += 1
		invalid_ok = not invalid_place and not preview_valid
		invalid_ok = invalid_ok and stamp_mode
		invalid_ok = invalid_ok and core.world_placement_count() == count_before_invalid
		invalid_ok = invalid_ok and absf(float(core.economy_state().get("balance", 0.0)) - balance_before_invalid) < 0.01
		if not invalid_ok and failure == "":
			failure = "invalid"

		# Esc exits the stamp mode; it must not open the pause overlay.
		_smoke_press_key(KEY_ESCAPE)
		checks += 1
		exit_ok = not stamp_mode and not stamp_chip.visible
		exit_ok = exit_ok and (pause_menu == null or not pause_menu.is_open())
		exit_ok = exit_ok and stamp_button.text == i18n.t("base.ui.stamp.button")
		if not exit_ok and failure == "":
			failure = "exit"

		# Pad: A places and stays armed, A again places another, B exits.
		_smoke_press_key(KEY_B, true)
		target_x = targets[2].x
		target_z = targets[2].y
		rotation_deg = 0
		_refresh_preview(true)
		var pad_first := _dispatch_gamepad("ui_accept")
		var pad_armed := stamp_mode
		target_x = targets[3].x
		target_z = targets[3].y
		_refresh_preview(true)
		var pad_second := _dispatch_gamepad("ui_accept")
		var pad_stay := stamp_mode
		var pad_exit := _dispatch_gamepad("ui_cancel")
		checks += 1
		pad_ok = pad_first and pad_second and pad_armed and pad_stay
		pad_ok = pad_ok and pad_exit and not stamp_mode
		pad_ok = pad_ok and core.world_placement_count() == count_before_invalid + 2
		pad_ok = pad_ok and (pause_menu == null or not pause_menu.is_open())
		if not pad_ok and failure == "":
			failure = "pad"

	var ok := failure == "" and arm_ok and twice_ok and charge_ok and rotate_ok \
		and exit_ok and invalid_ok and pad_ok
	print("BLUEPRINT_STAMP status=%s checks=%d arm=%d twice=%d charge=%d rotate=%d exit=%d invalid=%d pad=%d%s" % [
		"ok" if ok else "error",
		checks,
		1 if arm_ok else 0,
		1 if twice_ok else 0,
		1 if charge_ok else 0,
		1 if rotate_ok else 0,
		1 if exit_ok else 0,
		1 if invalid_ok else 0,
		1 if pad_ok else 0,
		"" if ok else " reason=" + failure,
	])
	return {"ok": ok, "checks": checks, "reason": failure}


func _run_scene_smoke() -> void:
	var status := "ok"
	var preview_ok := false
	var water_ok := false
	var rotation_ok := false
	var edit_ok := false
	var chunk_cells_ok := false
	var place_ok := false
	var road_ok := false
	var traffic_ok := false
	var lot_ok := false
	var settlement_ok := false
	var select_ok := false
	var enter_ok := false
	var return_ok := false
	var build_ok := false
	var build_done_ok := false
	var trades_ok := false
	var named_ok := false
	var citizens_ok := false
	var citizen_rows_ok := false
	var citizen_i18n_ok := false
	var content_i18n_ok := false
	var content_ui_ok := false
	var materialization_ok := false
	var materialization_step_ok := false
	var materialization_fade_ok := false
	var movement_scene_ok := false
	var movement_pool_ok := false
	var movement_routes_ok := false
	var movement_lod_ok := false
	var follow_ok := false
	var render_ok := false
	var structure_ok := false
	var age_ok := false
	var research_ok := false
	var occupancy_before_ok := false
	var occupancy_after_ok := false
	var industry_ok := false
	var utility_ok := false
	var service_ok := false
	var tutorial_ok := false
	var starter_ok := false
	var economy_ok := false
	var dashboard_ok := false
	var district_ui_ok := false
	var policy_ui_ok := false
	var policy_edit_ok := false
	var district_select_ok := false
	var settlement_select_ok := false
	var settlement_detail_ok := false
	var dashboard_tax_ok := false
	var dashboard_tax_projection_ok := false
	var dashboard_claim_ok := false
	var dashboard_transfer_ok := false
	var dashboard_release_ok := false
	var dashboard_rename_ok := false
	var dashboard_members_ok := false
	var dashboard_member_cap_ok := false
	var settlement_a11y_ok := false
	var heatmap_ui_ok := false
	var heatmap_modes_ok := false
	var advisor_i18n_ok := false
	var advisor_detail_i18n_ok := false
	var hud_i18n_ok := false
	var modal_i18n_ok := false
	var number_i18n_ok := false
	var hud_body_i18n_ok := false
	var hud_status_i18n_ok := false
	var dashboard_body_i18n_ok := false
	var lifecycle_scene_ok := false
	var campaign_hud_ok := false
	var save_ok := false
	var clear_ok := false
	var load_ok := false
	var rooms := int(blueprint_info.get("rooms", -1))
	var smoke_locale: String = i18n.locale()
	# Keep the English assertions below deterministic on a German desktop;
	# the citizen check switches to `de` explicitly and restores this locale.
	i18n.set_locale("en")

	# Empty world: no settlement store, no rows, no selection. Reading and
	# cycling must not create a store, and the section must render the
	# localized "none" text (plus the unavailable state on a failed read).
	var empty_settlements: Dictionary = core.settlements()
	settlement_select_ok = not bool(empty_settlements.get("open", true))
	settlement_select_ok = settlement_select_ok and int(empty_settlements.get("count", -1)) == 0
	settlement_select_ok = settlement_select_ok and _settlement_records(empty_settlements).is_empty()
	settlement_select_ok = settlement_select_ok and not _select_settlement(1)
	settlement_select_ok = settlement_select_ok and selected_settlement_id == -1
	settlement_select_ok = settlement_select_ok and _cycle_settlement(1) == -1
	settlement_select_ok = settlement_select_ok and not bool(core.settlements().get("open", true))
	var empty_settlement_section := _settlements_section(empty_settlements)
	settlement_select_ok = settlement_select_ok and empty_settlement_section.contains(i18n.t("base.ui.dashboard.body.settlements_none"))
	settlement_select_ok = settlement_select_ok and not empty_settlement_section.contains("!base.ui.")
	settlement_select_ok = settlement_select_ok and _settlements_section({"ok": false}).contains(i18n.t("base.ui.dashboard.body.settlements_unavailable"))
	settlement_select_ok = settlement_select_ok and not _settlements_section({"ok": false}).contains("!base.ui.")
	# Detail block: zero settlements means no block at all; an unavailable read
	# keeps the existing unavailable line and never invents a record.
	settlement_detail_ok = not empty_settlement_section.contains(i18n.t("base.ui.dashboard.body.settlement_detail_title"))
	settlement_detail_ok = settlement_detail_ok and not empty_settlement_section.contains(i18n.t("base.ui.dashboard.body.settlement_detail_policy_none"))
	settlement_detail_ok = settlement_detail_ok and _settlement_detail_section({}, {}, {}).is_empty()
	settlement_detail_ok = settlement_detail_ok and not _settlements_section({"ok": false}, {}, {}).contains(i18n.t("base.ui.dashboard.body.settlement_detail_title"))
	settlement_detail_ok = settlement_detail_ok and not _settlements_section({"ok": false}, {}, {}).contains("!base.ui.")

	target_x = FIXTURE_X
	target_z = FIXTURE_Z
	rotation_deg = 0
	_refresh_preview(true)
	preview_ok = preview_valid and ghost_material.albedo_color.g > ghost_material.albedo_color.r and absf(ghost.position.y - 41.0) < 0.001
	if not preview_ok:
		status = "preview_failed:" + preview_error

	target_x = 128.0
	target_z = 128.0
	_refresh_preview(true)
	water_ok = not preview_valid and preview_error == "water" and ghost_material.albedo_color.r > ghost_material.albedo_color.g
	var water_place: Dictionary = core.world_place_blueprint(SEED, blueprint_path, 128.0, 128.0, 0)
	var economy_after_reject: Dictionary = core.economy_state()
	water_ok = water_ok and not bool(water_place.get("ok", true))
	water_ok = water_ok and not bool(economy_after_reject.get("open", true))
	if not water_ok and status == "ok":
		status = "water_failed:" + preview_error

	rotation_deg = 90
	target_x = FIXTURE_X
	target_z = FIXTURE_Z
	_refresh_preview(true)
	rotation_ok = preview_valid and absf(ghost.rotation_degrees.y - 90.0) < 0.001
	if not rotation_ok and status == "ok":
		status = "rotation_failed:" + preview_error

	if status == "ok":
		var bad_road: Dictionary = core.road_add(SEED, 120, 128, 136, 128, 8)
		var empty_after_reject := not bool(core.world_placements().get("open", true))
		var road_added: Dictionary = _add_road(180, 125, 200, 125)
		var roads_state: Dictionary = core.roads()
		var road_list: Array = roads_state.get("roads", [])
		road_ok = not bool(bad_road.get("ok", true)) and empty_after_reject
		road_ok = road_ok and bool(road_added.get("ok", false)) and core.road_count() == 1
		road_ok = road_ok and road_nodes.size() == 1
		road_ok = road_ok and road_list.size() == 1 and _road_node_matches(road_list[0])
		road_ok = road_ok and bool(core.world_placements().get("open", false))
		road_ok = road_ok and core.world_placement_count() == 0
		if not road_ok:
			status = "road_failed:" + str(bad_road.get("error_code", ""))

		var traffic: Dictionary = core.traffic_state(SEED)
		traffic_ok = bool(traffic.get("open", false))
		traffic_ok = traffic_ok and int(traffic.get("nodes", -1)) == 2
		traffic_ok = traffic_ok and int(traffic.get("edges", -1)) == 1
		traffic_ok = traffic_ok and int(traffic.get("components", -1)) == 1
		traffic_ok = traffic_ok and bool(traffic.get("connected", false))
		traffic_ok = traffic_ok and absf(float(traffic.get("total_length_m", 0.0)) - 20.0) < 0.01
		traffic_ok = traffic_ok and traffic_cars.size() == 1
		if traffic_cars.size() == 1:
			var car: MeshInstance3D = traffic_cars.values()[0]
			var before_car := car.position
			_update_traffic(1.0)
			traffic_ok = traffic_ok and car.position.distance_to(before_car) > 0.5
		if not traffic_ok:
			status = "traffic_failed"

		var bad_lot: Dictionary = core.lot_add(SEED, 120, 128, 136, 140, "residential")
		var lot_added := _add_lot(184, 128, 198, 140, "residential")
		var lots_state: Dictionary = core.lots()
		var lot_list: Array = lots_state.get("lots", [])
		lot_ok = not bool(bad_lot.get("ok", true)) and str(bad_lot.get("error_code", "")) == "no_road_frontage"
		lot_ok = lot_ok and lot_added and core.lot_count() == 1 and lot_nodes.size() == 1
		lot_ok = lot_ok and lot_list.size() == 1 and _lot_node_matches(lot_list[0])
		if not lot_ok:
			status = "lot_failed:" + str(bad_lot.get("error_code", ""))

		var settlement_found := _found_settlement()
		var settlement_state: Dictionary = core.settlements()
		var settlement_list: Array = settlement_state.get("settlements", [])
		var owner_state: Dictionary = core.settlement_at(int(FIXTURE_X), int(FIXTURE_Z))
		settlement_ok = settlement_found and core.settlement_count() == 1
		settlement_ok = settlement_ok and settlement_list.size() == 1
		settlement_ok = settlement_ok and _settlement_node_matches(settlement_list[0])
		settlement_ok = settlement_ok and bool(owner_state.get("found", false))
		var owner_settlement: Dictionary = owner_state.get("settlement", {})
		settlement_ok = settlement_ok and str(owner_settlement.get("owner", "")) == "player"
		if not settlement_ok:
			status = "settlement_failed"

	edit_ok = _edit_target(1) and core.terrain_delta_count() == 1 and absf(core.world_height_at(SEED, FIXTURE_X, FIXTURE_Z) - 42.0) < 0.001 and streamer.dirty_count() > 0
	# The bridge is the single source of truth for chunk geometry: the streamer
	# must agree with `cells`, and the border probes below use the bridge's
	# `last` instead of a copied 255/256.
	var chunk_geometry: Dictionary = core.terrain_chunk_cells(0, 0)
	var chunk_cells := int(chunk_geometry.get("cells", 0))
	var last_cell := int(chunk_geometry.get("last", -1))
	chunk_cells_ok = bool(chunk_geometry.get("ok", false))
	chunk_cells_ok = chunk_cells_ok and chunk_cells > 0 and last_cell == chunk_cells - 1
	chunk_cells_ok = chunk_cells_ok and chunk_cells == streamer.chunk_cell_count()
	if not chunk_cells_ok and status == "ok":
		status = "chunk_cells_mismatch"
	var border_touched := _touched_chunks(Vector2i(0, 0), 0, last_cell)
	edit_ok = edit_ok and border_touched.size() == 3 and border_touched.has(Vector2i(-1, 0)) and border_touched.has(Vector2i(0, 1))
	var far_corner := _touched_chunks(Vector2i(0, 0), last_cell, last_cell)
	chunk_cells_ok = chunk_cells_ok and far_corner.size() == 3
	chunk_cells_ok = chunk_cells_ok and far_corner.has(Vector2i(1, 0))
	chunk_cells_ok = chunk_cells_ok and far_corner.has(Vector2i(0, 1))
	chunk_cells_ok = chunk_cells_ok and _touched_chunks(Vector2i(0, 0), 1, 1).size() == 1
	if not chunk_cells_ok and status == "ok":
		status = "chunk_cells_failed"
	# A chunk that is still on its first build must also be invalidated by load.
	streamer.in_flight[9999] = {"coord": Vector2i(1, 1), "step": 1, "generation": 0}
	streamer.invalidate_all()
	edit_ok = edit_ok and streamer.dirty.has(Vector2i(1, 1))
	streamer.in_flight.erase(9999)
	if not edit_ok and status == "ok":
		status = "edit_failed:" + preview_error

	place_ok = _place_at_target() and core.world_placement_count() == 1 and placed_root.get_child_count() == 1
	if place_ok:
		var node := placed_root.get_child(0)
		place_ok = absf(node.rotation_degrees.y - 90.0) < 0.001 and _foundation_matches_bounds(node)
		var economy_after_place: Dictionary = core.economy_state()
		var construction_spent := float(economy_after_place.get("construction_spent", 0.0))
		var material_cost := float(blueprint_info.get("material_cost", -1.0))
		var expected_cost := snappedf(material_cost * 0.03, 0.01)
		place_ok = place_ok and bool(economy_after_place.get("open", false))
		place_ok = place_ok and material_cost > 0.0
		place_ok = place_ok and absf(construction_spent - expected_cost) < 0.01
		place_ok = place_ok and absf(float(economy_after_place.get("balance", 0.0)) - (STARTING_TREASURY - expected_cost - road_last_add_cost)) < 0.01
	if not place_ok and status == "ok":
		status = "place_failed:" + preview_error

	if status == "ok":
		var site := _construction_site_for(1)
		var construction_summary: Dictionary = core.construction_summary()
		build_ok = not site.is_empty() and construction_summary.sites == 1
		build_ok = build_ok and construction_summary.has("payment_due") and construction_summary.has("payment_stalled")
		build_ok = build_ok and construction_nodes.has(1) and int(site.get("crew_required", 0)) >= 1
		var before_progress := float(site.get("progress", 0.0))
		_advance_construction(2.0)
		var after_site := _construction_site_for(1)
		build_ok = build_ok and float(after_site.get("progress", 0.0)) > before_progress
		var trade_summary: Dictionary = core.construction_summary()
		trades_ok = int(trade_summary.get("trades", []).size()) > 0
		trades_ok = trades_ok and int(trade_summary.get("effective_crew", 0)) >= 1
		var trade_site := _construction_site_for(1)
		trades_ok = trades_ok and str(trade_site.get("trade", "")) != ""
		var city_before: Dictionary = core.city_summary()
		occupancy_before_ok = int(city_before.get("population", -1)) == 0
		occupancy_before_ok = occupancy_before_ok and int(city_before.get("housing_capacity", -1)) == 0
		occupancy_before_ok = occupancy_before_ok and int(city_before.get("jobs", -1)) == 0
		occupancy_before_ok = occupancy_before_ok and int(city_before.get("completed_buildings", -1)) == 0
		occupancy_before_ok = occupancy_before_ok and int(city_before.get("construction_sites", -1)) == 1
		if not build_ok:
			status = "construction_failed"
		elif not trades_ok:
			status = "trades_failed"

	if status == "ok":
		mayor_camera.focus(Vector3(FIXTURE_X, 42.0, FIXTURE_Z), 60.0)
		mayor_camera.current = true
		architect_camera.current = false
		camera = mayor_camera
		var screen := camera.unproject_position(Vector3(FIXTURE_X, 44.0, FIXTURE_Z))
		var miss_ok := not _select_at_screen(screen + Vector2(2000.0, 0.0))
		select_ok = miss_ok and _select_at_screen(screen) and selected_id >= 0 and selection_box.visible
		if select_ok:
			var selected := _selected_placement()
			var selected_info := _info_for_path(_placement_blueprint_path(selected))
			select_ok = int(selected_info.get("rooms", -1)) == 4
		if select_ok:
			var selected := _selected_placement()
			var home_center: PackedFloat32Array = selected.get("center", PackedFloat32Array())
			follow_ok = home_center.size() == 3 and _start_follow()
			for _step in 40:
				_update_follow(0.05)
			follow_ok = follow_ok and mayor_camera.target.distance_to(Vector3(home_center[0], home_center[1], home_center[2])) < 0.5
			# Selection changes and Architect entry cancel the follow.
			_clear_selection()
			follow_ok = follow_ok and not follow_active
			follow_ok = follow_ok and _select_placement(1)
			follow_ok = follow_ok and _start_follow()
			follow_ok = follow_ok and _enter_architect()
			follow_ok = follow_ok and not follow_active
			follow_ok = follow_ok and _return_to_mayor()
		if select_ok:
			var mayor_target: Vector3 = mayor_camera.target
			enter_ok = _enter_architect() and mode == "architect" and camera == architect_camera
			if enter_ok:
				var selected := _selected_placement()
				var center: PackedFloat32Array = selected.get("center", PackedFloat32Array())
				enter_ok = architect_camera.current and streamer.camera == architect_camera
				enter_ok = enter_ok and not ghost.visible and not selection_box.visible
				if center.size() == 3:
					enter_ok = enter_ok and architect_camera.global_position.y >= center[1] + 1.7 - 0.001
					var forward: Vector3 = -architect_camera.global_transform.basis.z
					var to_center: Vector3 = Vector3(center[0], center[1] + 1.5, center[2]) - architect_camera.global_position
					enter_ok = enter_ok and forward.dot(to_center.normalized()) > 0.9
				return_ok = _return_to_mayor() and mode == "mayor" and camera == mayor_camera
				return_ok = return_ok and mayor_camera.current and streamer.camera == mayor_camera
				return_ok = return_ok and ghost.visible and selection_box.visible
				return_ok = return_ok and mayor_camera.target.distance_to(mayor_target) < 0.001
		if not select_ok:
			status = "select_failed"
		elif not enter_ok:
			status = "enter_failed"
		elif not return_ok:
			status = "return_failed"

	var saved_site_progress := 0.0
	if status == "ok":
		saved_site_progress = float(_construction_site_for(1).get("progress", 0.0))
		save_ok = _save_world()
		if not save_ok:
			status = "save_failed"

	var road_checksum := ""
	var traffic_checksum := ""
	var lot_checksum := ""
	var settlement_checksum := ""
	if status == "ok":
		var edit_checksum := str(core.terrain_delta_checksum())
		road_checksum = str(core.road_checksum())
		traffic_checksum = str(core.traffic_state(SEED).get("checksum", ""))
		lot_checksum = str(core.lot_checksum())
		settlement_checksum = str(core.settlement_checksum())
		_clear_placements()
		clear_ok = core.world_placement_count() == 0 and placed_root.get_child_count() == 0
		clear_ok = clear_ok and core.construction_summary().sites == 0
		if not clear_ok:
			status = "clear_failed"
		else:
			core.terrain_clear_deltas()
			core.road_clear()
			_rebuild_roads()
			core.lot_clear()
			_rebuild_lots()
			_clear_settlements()
			if core.terrain_delta_count() != 0 or core.road_count() != 0 or road_nodes.size() != 0:
				status = "delta_clear_failed"
			if core.lot_count() != 0 or lot_nodes.size() != 0:
				status = "lot_clear_failed"
			if core.settlement_count() != 0 or settlement_nodes.size() != 0:
				status = "settlement_clear_failed"
			load_ok = _load_world() and core.world_placement_count() == 1 and placed_root.get_child_count() == 1
			if load_ok:
				var loaded_placements: Dictionary = core.world_placements()
				var loaded_placement_list: Array = loaded_placements.get("placements", [])
				var loaded_structure: Dictionary = {}
				if loaded_placement_list.size() == 1:
					loaded_structure = loaded_placement_list[0].get("structure", {})
				load_ok = bool(loaded_structure.get("present", false))
				load_ok = load_ok and str(loaded_structure.get("system", "")) == "timber_frame"
				load_ok = load_ok and int(loaded_structure.get("stories", 0)) == 2
				var node := placed_root.get_child(0)
				load_ok = absf(node.rotation_degrees.y - 90.0) < 0.001 and _foundation_matches_bounds(node)
				load_ok = load_ok and core.terrain_delta_count() == 1
				load_ok = load_ok and absf(core.world_height_at(SEED, FIXTURE_X, FIXTURE_Z) - 42.0) < 0.001
				load_ok = load_ok and str(core.terrain_delta_checksum()) == edit_checksum
				load_ok = load_ok and core.terrain_deltas_seed() == SEED
				load_ok = load_ok and core.road_count() == 1
				load_ok = load_ok and str(core.road_checksum()) == road_checksum
				load_ok = load_ok and road_nodes.size() == 1
				load_ok = load_ok and traffic_cars.size() == 1
				load_ok = load_ok and str(core.traffic_state(SEED).get("checksum", "")) == traffic_checksum
				load_ok = load_ok and core.lot_count() == 1
				load_ok = load_ok and str(core.lot_checksum()) == lot_checksum
				load_ok = load_ok and lot_nodes.size() == 1
				load_ok = load_ok and core.settlement_count() == 1
				load_ok = load_ok and str(core.settlement_checksum()) == settlement_checksum
				load_ok = load_ok and settlement_nodes.size() == 1
				if core.road_count() == 1:
					var roads_state: Dictionary = core.roads()
					var road_list: Array = roads_state.get("roads", [])
					load_ok = load_ok and road_list.size() == 1 and _road_node_matches(road_list[0])
				if core.lot_count() == 1:
					var lots_state: Dictionary = core.lots()
					var lot_list: Array = lots_state.get("lots", [])
					load_ok = load_ok and lot_list.size() == 1 and _lot_node_matches(lot_list[0])
				if core.settlement_count() == 1:
					var settlements_state: Dictionary = core.settlements()
					var settlement_list: Array = settlements_state.get("settlements", [])
					load_ok = load_ok and settlement_list.size() == 1 and _settlement_node_matches(settlement_list[0])
					var owner_after: Dictionary = core.settlement_at(int(FIXTURE_X), int(FIXTURE_Z))
					var owner_record: Dictionary = owner_after.get("settlement", {})
					load_ok = load_ok and bool(owner_after.get("found", false))
					load_ok = load_ok and str(owner_record.get("owner", "")) == "player"
				load_ok = load_ok and construction_nodes.has(1) and not placed_nodes.is_empty()
				var loaded_site := _construction_site_for(1)
				load_ok = load_ok and absf(float(loaded_site.get("progress", -1.0)) - saved_site_progress) < 0.001
				var loaded_entry: Dictionary = construction_nodes.get(1, {})
				var loaded_mesh: MeshInstance3D = loaded_entry.get("mesh")
				var loaded_label: Label3D = loaded_entry.get("label")
				load_ok = load_ok and is_instance_valid(loaded_mesh)
				load_ok = load_ok and absf(loaded_mesh.scale.y - saved_site_progress) < 0.01
				load_ok = load_ok and is_instance_valid(loaded_label) and loaded_label.text.contains("%")
			if load_ok:
				_advance_construction(1000.0)
				var done_site := _construction_site_for(1)
				build_done_ok = bool(done_site.get("complete", false)) and construction_nodes.is_empty()
				build_done_ok = build_done_ok and placed_nodes.has(1) and placed_root.get_child_count() == 1
				build_done_ok = build_done_ok and _foundation_matches_bounds(placed_root.get_child(0))
				var finished_mesh := placed_root.get_child(0).get_child(0) as MeshInstance3D
				build_done_ok = build_done_ok and finished_mesh != null and finished_mesh.material_override == placed_material
				build_done_ok = build_done_ok and absf(finished_mesh.scale.y - 1.0) < 0.001
				if finished_mesh != null and finished_mesh.mesh != null:
					var arrays: Array = finished_mesh.mesh.surface_get_arrays(0)
					render_ok = placed_material.vertex_color_use_as_albedo
					render_ok = render_ok and arrays.size() > Mesh.ARRAY_COLOR
					if render_ok:
						render_ok = (arrays[Mesh.ARRAY_COLOR] as PackedColorArray).size() > 0
				var blueprint_structure: Dictionary = blueprint_info.get("structure", {})
				structure_ok = bool(blueprint_structure.get("valid", false))
				structure_ok = structure_ok and str(blueprint_structure.get("system", "")) == "timber_frame"
				structure_ok = structure_ok and int(blueprint_structure.get("stories", 0)) == 2
				structure_ok = structure_ok and int(blueprint_structure.get("effective_max_stories", 0)) == 3
				var placement_state: Dictionary = core.world_placements()
				var placement_list: Array = placement_state.get("placements", [])
				if placement_list.size() == 1:
					var placement_structure: Dictionary = placement_list[0].get("structure", {})
					structure_ok = structure_ok and bool(placement_structure.get("present", false))
					structure_ok = structure_ok and str(placement_structure.get("system", "")) == "timber_frame"
					structure_ok = structure_ok and int(placement_structure.get("stories", 0)) == 2
				else:
					structure_ok = false
				var pacing_ok: bool = core.population_set_rate(1.0)
				core.population_clear()
				_advance_construction(0.25)
				pacing_ok = pacing_ok and int(core.city_summary().get("population", -1)) == 0
				_advance_construction(2.0)
				pacing_ok = pacing_ok and int(core.city_summary().get("population", -1)) == 2
				var city_after: Dictionary = core.city_summary()
				occupancy_after_ok = pacing_ok
				occupancy_after_ok = occupancy_after_ok and int(city_after.get("population", -1)) == 2
				occupancy_after_ok = occupancy_after_ok and int(city_after.get("housing_capacity", -1)) == 2
				occupancy_after_ok = occupancy_after_ok and int(city_after.get("jobs", -1)) == 2
				occupancy_after_ok = occupancy_after_ok and int(city_after.get("employed", -1)) == 2
				occupancy_after_ok = occupancy_after_ok and int(city_after.get("completed_buildings", -1)) == 1
				occupancy_after_ok = occupancy_after_ok and int(city_after.get("construction_sites", -1)) == 0
				occupancy_after_ok = occupancy_after_ok and int(city_after.get("vacancies", -1)) == 0
				occupancy_after_ok = occupancy_after_ok and float(city_after.get("happiness", 0.0)) > 0.5
				occupancy_after_ok = occupancy_after_ok and absf(float(city_after.get("average_commute_m", -1.0))) < 0.001
				occupancy_after_ok = occupancy_after_ok and absf(float(city_after.get("daily_wages", 0.0)) - 40.0) < 0.01
				occupancy_after_ok = occupancy_after_ok and float(city_after.get("food", 0.0)) > 0.0
				occupancy_after_ok = occupancy_after_ok and float(city_after.get("water", 0.0)) > 0.0
				occupancy_after_ok = occupancy_after_ok and float(city_after.get("rest", 0.0)) > 0.0
				var named_home: Dictionary = core.named_citizens_for(SEED, 1)
				named_ok = int(named_home.get("count", 0)) == 2
				var named_ids: Array = []
				for citizen in named_home.get("citizens", []):
					named_ids.append(int(citizen.get("id", 0)))
					named_ok = named_ok and str(citizen.get("name", "")) != ""
				var named_again: Dictionary = core.named_citizens_for(SEED, 1)
				var again_ids: Array = []
				for citizen in named_again.get("citizens", []):
					again_ids.append(int(citizen.get("id", 0)))
				named_ok = named_ok and named_ids == again_ids
				var known_name := ""
				if not named_home.get("citizens", []).is_empty():
					known_name = str(named_home.get("citizens", [])[0].get("name", ""))
				_clear_selection()
				_toggle_citizen_panel()
				citizens_ok = citizen_panel.visible
				citizens_ok = citizens_ok and citizen_text.text.contains("No home selected")
				_close_citizen_panel()
				citizens_ok = citizens_ok and not citizen_panel.visible
				citizens_ok = citizens_ok and _select_placement(1)
				_toggle_citizen_panel()
				citizens_ok = citizens_ok and citizen_panel.visible
				citizens_ok = citizens_ok and known_name != "" and citizen_text.text.contains(known_name)
				citizens_ok = citizens_ok and citizen_text.text.contains("2 / 2 residents")
				citizens_ok = citizens_ok and citizen_text.text.contains("40/day")
				citizen_rows_ok = citizen_text.text.contains("age ") and (citizen_text.text.contains("employed") or citizen_text.text.contains("unemployed"))
				content_i18n_ok = ContentI18n.display("base.content.service.school", "en") == "School"
				content_i18n_ok = content_i18n_ok and ContentI18n.display("base.content.service.school", "de") == "Schule"
				var saved_content_locale: String = i18n.locale()
				i18n.set_locale("de")
				content_ui_ok = _starter_display("base:cottage", "Cottage") == "Kate"
				content_ui_ok = content_ui_ok and _utility_display("water") == "Wasser"
				content_ui_ok = content_ui_ok and _tutorial_display("house", "House") == "Haus"
				i18n.set_locale("en")
				content_ui_ok = content_ui_ok and _starter_display("base:cottage", "Cottage") == "Cottage"
				content_ui_ok = content_ui_ok and _utility_display("water") == "Water"
				content_ui_ok = content_ui_ok and _tutorial_display("house", "House") == "House"
				i18n.set_locale(saved_content_locale)
				_close_citizen_panel()
				citizens_ok = citizens_ok and not citizen_panel.visible
				# The same card must render in German and English.
				_select_placement(1)
				i18n.set_locale("de")
				_toggle_citizen_panel()
				citizen_i18n_ok = citizen_text.text.contains("Bürger")
				citizen_i18n_ok = citizen_i18n_ok and known_name != "" and citizen_text.text.contains(known_name)
				i18n.set_locale("en")
				_update_citizen_panel()
				citizen_i18n_ok = citizen_i18n_ok and citizen_text.text.contains("Citizens")
				_close_citizen_panel()
				i18n.set_locale(smoke_locale)
				var materialization_center := _materialization_center()
				var materialization_query: Dictionary = core.materialization_step(
					SEED, materialization_center.x, materialization_center.z,
					MATERIALIZATION_INNER_RADIUS_M, MATERIALIZATION_OUTER_RADIUS_M,
					MATERIALIZATION_DETAILED_RADIUS_M, _materialization_pin()
				)
				var materialization_query_counts: Dictionary = materialization_query.get("counts", {})
				var expected_active := int(materialization_query_counts.get("active", 0))
				var expected_detailed := int(materialization_query_counts.get("detailed", 0))
				materialization_ok = bool(materialization_query.get("ok", false))
				materialization_ok = materialization_ok and expected_active > 0
				materialization_ok = materialization_ok and expected_detailed > 0
				var step_diff: Dictionary = materialization_query.get("diff", {})
				var step_changed: Array = materialization_query.get("changed", [])
				materialization_step_ok = materialization_ok
				materialization_step_ok = materialization_step_ok and str(materialization_query.get("checksum", "")).length() == 16
				for key in ["added", "removed", "updated", "retained", "changed", "applied", "truncated"]:
					materialization_step_ok = materialization_step_ok and step_diff.has(key)
				materialization_step_ok = materialization_step_ok and step_changed.size() <= 64
				materialization_step_ok = materialization_step_ok and step_changed.size() == int(step_diff.get("applied", -1))
				materialization_step_ok = materialization_step_ok and int(step_diff.get("applied", 65)) <= 64
				materialization_step_ok = materialization_step_ok and int(step_diff.get("changed", 0)) >= step_changed.size()
				materialization_ok = materialization_ok and materialization_step_ok
				materialization_ok = materialization_ok and _toggle_materialization()
				materialization_ok = materialization_ok and materialization_root.get_child_count() > 0
				materialization_ok = materialization_ok and materialization_root.get_child_count() <= expected_active
				materialization_ok = materialization_ok and materialization_counts == Vector2i(expected_active, expected_detailed)
				materialization_ok = materialization_ok and hud.text.contains("F4 materialization")
				materialization_ok = materialization_ok and status_label.text.contains(
					"Citizens near: %d active · %d detailed" % [expected_active, expected_detailed]
				)
				# Added markers fade in: a clear resets the bridge selection so
				# the next step is an all-added diff against the same node map.
				_advance_materialization_fades(MATERIALIZATION_FADE_SECONDS + 0.05)
				var settled_alpha_ok := materialization_root.get_child_count() > 0
				for child in materialization_root.get_children():
					if is_instance_valid(child) and child.material_override is StandardMaterial3D:
						settled_alpha_ok = settled_alpha_ok and (
							(child.material_override as StandardMaterial3D).albedo_color.a >= 0.999
						)
				materialization_fade_ok = settled_alpha_ok
				core.materialization_clear()
				var marker_count := materialization_root.get_child_count()
				_step_materialization()
				var added_fading_ok := false
				for child in materialization_root.get_children():
					if is_instance_valid(child) and child.material_override is StandardMaterial3D:
						if (child.material_override as StandardMaterial3D).albedo_color.a < 0.999:
							added_fading_ok = true
				materialization_fade_ok = materialization_fade_ok and added_fading_ok
				materialization_fade_ok = materialization_fade_ok and materialization_root.get_child_count() == marker_count
				movement_time = 0.0
				_update_movement_markers()
				movement_scene_ok = bool(last_movement_state.get("ok", false))
				var movement_positions: Array = last_movement_state.get("positions", [])
				movement_scene_ok = movement_scene_ok and movement_positions.size() > 0
				var movement_pool: MultiMeshInstance3D = movement_multimesh_instance
				var movement_pool_live := movement_pool != null and is_instance_valid(movement_pool)
				# One pooled MultiMesh instead of one node per citizen.
				movement_pool_ok = movement_pool_live and movement_multimesh != null
				movement_pool_ok = movement_pool_ok and movement_root.get_child_count() == 2
				movement_pool_ok = movement_pool_ok and movement_multimesh.instance_count == movement_positions.size()
				movement_pool_ok = movement_pool_ok and movement_ids.size() == movement_positions.size()
				movement_pool_ok = movement_pool_ok and movement_ground.size() == movement_positions.size()
				var route_vertices := 0
				var route_count := 0
				for route in last_movement_state.get("route_polylines", []):
					var route_points: PackedVector2Array = route.get("points", PackedVector2Array())
					if route_points.size() < 2:
						continue
					route_count += 1
					route_vertices += (route_points.size() - 1) * 2
				movement_routes_ok = route_count > 0 and route_vertices > 0
				movement_routes_ok = movement_routes_ok and movement_route_lines != null and is_instance_valid(movement_route_lines)
				var route_mesh: ArrayMesh = null
				if movement_route_lines != null:
					route_mesh = movement_route_lines.mesh as ArrayMesh
				movement_routes_ok = movement_routes_ok and route_mesh != null
				movement_routes_ok = movement_routes_ok and route_mesh.get_surface_count() == 1
				movement_routes_ok = movement_routes_ok and route_mesh.surface_get_array_len(0) == route_vertices
				movement_routes_ok = movement_routes_ok and movement_route_key.length() > 0
				var route_mesh_ref := movement_route_lines
				movement_lod_ok = movement_lod_counts.x + movement_lod_counts.y == movement_positions.size()
				movement_lod_ok = movement_lod_ok and movement_lod_counts.y <= MOVEMENT_FAR_BUDGET
				movement_lod_ok = movement_lod_ok and movement_ids.size() == movement_lod_counts.x
				movement_lod_ok = movement_lod_ok and movement_far_ids.size() == movement_lod_counts.y
				var first_far_ids: Array[int] = movement_far_ids.duplicate()
				var first_far_checksum := movement_far_checksum
				movement_scene_ok = movement_scene_ok and movement_pool_ok and movement_routes_ok
				var movement_cache: Dictionary = core.movement_cache_state()
				movement_scene_ok = movement_scene_ok and bool(movement_cache.get("open", false))
				movement_scene_ok = movement_scene_ok and int(movement_cache.get("citizens", 0)) == movement_positions.size()
				movement_time = 10.0
				_update_movement_markers()
				var moved_positions: Array = last_movement_state.get("positions", [])
				movement_scene_ok = movement_scene_ok and bool(last_movement_state.get("ok", false))
				# The pool is reused across ticks; only count and transforms change.
				movement_scene_ok = movement_scene_ok and movement_pool_live and movement_multimesh_instance == movement_pool
				movement_scene_ok = movement_scene_ok and movement_root.get_child_count() == 2
				movement_scene_ok = movement_scene_ok and movement_multimesh.instance_count >= movement_lod_counts.x
				movement_pool_ok = movement_pool_ok and movement_ids.size() == moved_positions.size()
				movement_lod_ok = movement_lod_ok and movement_far_ids == first_far_ids
				movement_lod_ok = movement_lod_ok and movement_far_checksum == first_far_checksum
				movement_routes_ok = movement_routes_ok and movement_route_lines == route_mesh_ref
				movement_scene_ok = movement_scene_ok and movement_routes_ok
				_advance_materialization_fades(MATERIALIZATION_FADE_SECONDS + 0.05)
				var added_settled_ok := materialization_root.get_child_count() > 0
				for child in materialization_root.get_children():
					if is_instance_valid(child) and child.material_override is StandardMaterial3D:
						added_settled_ok = added_settled_ok and (
							(child.material_override as StandardMaterial3D).albedo_color.a >= 0.999
						)
				materialization_fade_ok = materialization_fade_ok and added_settled_ok
				# Removed markers stay mounted while their alpha falls, then are
				# freed at the fade deadline. Move the fallback camera target far
				# enough that hysteresis drops the whole selection.
				_clear_selection()
				var materialization_target: Vector3 = mayor_camera.target
				mayor_camera.target = materialization_target + Vector3(5000.0, 0.0, 0.0)
				var fade_marker_count := materialization_root.get_child_count()
				_step_materialization()
				materialization_fade_ok = materialization_fade_ok and materialization_nodes.is_empty()
				materialization_fade_ok = materialization_fade_ok and materialization_root.get_child_count() == fade_marker_count
				_advance_materialization_fades(0.05)
				var removed_fading_ok := false
				for child in materialization_root.get_children():
					if is_instance_valid(child) and child.material_override is StandardMaterial3D:
						if (child.material_override as StandardMaterial3D).albedo_color.a < 0.999:
							removed_fading_ok = true
				materialization_fade_ok = materialization_fade_ok and removed_fading_ok
				_advance_materialization_fades(MATERIALIZATION_FADE_SECONDS + 0.05)
				materialization_fade_ok = materialization_fade_ok and materialization_root.get_child_count() == 0
				mayor_camera.target = materialization_target
				materialization_ok = materialization_ok and _select_placement(1)
				_rebuild_materialization()
				_advance_materialization_fades(MATERIALIZATION_FADE_SECONDS + 0.05)
				materialization_ok = materialization_ok and materialization_counts == Vector2i(expected_active, expected_detailed)
				materialization_ok = materialization_ok and not _toggle_materialization()
				materialization_ok = materialization_ok and materialization_root.get_child_count() == 0
				# F4 off frees the pooled markers and clears the height/id caches.
				movement_scene_ok = movement_scene_ok and movement_root.get_child_count() == 0
				movement_scene_ok = movement_scene_ok and movement_multimesh_instance == null
				movement_scene_ok = movement_scene_ok and movement_route_lines == null
				movement_pool_ok = movement_pool_ok and movement_root.get_child_count() == 0
				movement_pool_ok = movement_pool_ok and movement_multimesh == null
				movement_pool_ok = movement_pool_ok and movement_ground.is_empty()
				movement_pool_ok = movement_pool_ok and movement_ids.is_empty()
				# A small camera move must run through the stored selection and
				# return a bounded diff with a checksum.
				var moved_step: Dictionary = core.materialization_step(
					SEED, materialization_center.x + 1.0, materialization_center.z + 1.0,
					MATERIALIZATION_INNER_RADIUS_M, MATERIALIZATION_OUTER_RADIUS_M,
					MATERIALIZATION_DETAILED_RADIUS_M, _materialization_pin()
				)
				var moved_diff: Dictionary = moved_step.get("diff", {})
				var moved_changed: Array = moved_step.get("changed", [])
				materialization_step_ok = materialization_step_ok and bool(moved_step.get("ok", false))
				materialization_step_ok = materialization_step_ok and str(moved_step.get("checksum", "")).length() == 16
				for moved_key in ["added", "removed", "updated", "retained", "changed", "applied", "truncated"]:
					materialization_step_ok = materialization_step_ok and moved_diff.has(moved_key)
				materialization_step_ok = materialization_step_ok and moved_changed.size() <= 64
				materialization_step_ok = materialization_step_ok and moved_changed.size() == int(moved_diff.get("applied", -1))
				materialization_step_ok = materialization_step_ok and int(moved_diff.get("truncated", 0)) <= 1
				materialization_ok = materialization_ok and materialization_step_ok
				var progression_after: Dictionary = core.progression_state(SEED)
				age_ok = bool(progression_after.get("ok", false))
				age_ok = age_ok and str(progression_after.get("age", "")) == "wood"
				age_ok = age_ok and str(progression_after.get("next_age", "")) == "masonry"
				age_ok = age_ok and int(progression_after.get("next_threshold", 0)) == 250
				age_ok = age_ok and float(progression_after.get("progress", -1.0)) >= 0.0
				core.population_tick(SEED, 1000.0)
				var utility_before: Dictionary = core.city_summary()
				var before_water := float(utility_before.get("water", 0.0))
				var before_rest := float(utility_before.get("rest", 0.0))
				var water_added: Dictionary = core.utility_add_site(SEED, 1, "water")
				var power_added: Dictionary = core.utility_add_site(SEED, 1, "power")
				_refresh_utility_visuals()
				var utility_report: Dictionary = core.utilities_refresh(SEED)
				utility_ok = bool(water_added.get("ok", false)) and bool(power_added.get("ok", false))
				utility_ok = utility_ok and bool(utility_report.get("open", false))
				utility_ok = utility_ok and int(utility_report.get("water_sites", 0)) == 1
				utility_ok = utility_ok and int(utility_report.get("power_sites", 0)) == 1
				utility_ok = utility_ok and float(utility_report.get("water_supply", 0.0)) > 0.99
				utility_ok = utility_ok and float(utility_report.get("power_supply", 0.0)) > 0.99
				utility_ok = utility_ok and utility_nodes.size() == 2
				utility_ok = utility_ok and before_water < 0.8
				core.population_tick(SEED, 300.0)
				var utility_after: Dictionary = core.city_summary()
				var after_water := float(utility_after.get("water", 0.0))
				var after_rest := float(utility_after.get("rest", 0.0))
				utility_ok = utility_ok and after_water > before_water
				utility_ok = utility_ok and after_rest >= before_rest
				industry_ok = true
				for kind in ["lumberjack", "farm", "hunt"]:
					var added: Dictionary = core.industry_add_site(SEED, 1, kind)
					industry_ok = industry_ok and bool(added.get("ok", false))
					_refresh_industry_visuals()
					industry_ok = industry_ok and industry_nodes.size() == 1
					industry_ok = industry_ok and str(industry_kinds.get(1, "")) == kind
					var kind_tick: Dictionary = core.industry_tick(SEED, 300.0)
					industry_ok = industry_ok and int(kind_tick.get("workers", 0)) == 2
					match kind:
						"lumberjack":
							industry_ok = industry_ok and float(kind_tick.get("stock_wood", 0.0)) > 0.0
						"farm":
							industry_ok = industry_ok and float(kind_tick.get("stock_food", 0.0)) > 0.0
						"hunt":
							industry_ok = industry_ok and float(kind_tick.get("stock_food", 0.0)) > 0.0
							industry_ok = industry_ok and float(kind_tick.get("stock_hides", 0.0)) > 0.0
				var industry_added: Dictionary = core.industry_add_site(SEED, 1, "farm")
				industry_ok = industry_ok and bool(industry_added.get("ok", false))
				_refresh_industry_visuals()
				var beacon = industry_nodes.get(1, null)
				industry_ok = industry_ok and beacon != null
				industry_ok = industry_ok and beacon.has_meta("spinner")
				var industry_tick: Dictionary = core.industry_tick(SEED, 300.0)
				industry_ok = industry_ok and bool(industry_tick.get("open", false))
				industry_ok = industry_ok and int(industry_tick.get("workers", 0)) == 2
				industry_ok = industry_ok and float(industry_tick.get("food", 0.0)) > 0.0
				industry_ok = industry_ok and float(industry_tick.get("stock_food", 0.0)) > 0.0
				industry_ok = industry_ok and float(industry_tick.get("food_supply", 0.0)) > 0.99
				core.population_tick(SEED, 300.0)
				industry_ok = industry_ok and float(core.city_summary().get("food", 0.0)) > 0.9
				var industry_after: Dictionary = core.industry_state()
				industry_ok = industry_ok and int(industry_after.get("site_count", 0)) == 1
				industry_ok = industry_ok and float(industry_after.get("food", 0.0)) > 0.0
				occupancy_after_ok = occupancy_after_ok and industry_ok
				service_ok = true
				for service_kind in ["school", "clinic", "fire", "police"]:
					var service_added: Dictionary = core.service_add_site(SEED, 1, service_kind)
					service_ok = service_ok and bool(service_added.get("ok", false))
					service_ok = service_ok and str(service_added.get("tier", "")) == "basic"
					_refresh_service_visuals()
					service_ok = service_ok and service_nodes.size() == 1
					service_ok = service_ok and str(service_kinds.get(1, "")) == service_kind
					var service_report: Dictionary = core.services_refresh(SEED)
					service_ok = service_ok and bool(service_report.get("open", false))
					service_ok = service_ok and int(service_report.get("site_count", 0)) == 1
					match service_kind:
						"school":
							service_ok = service_ok and float(service_report.get("school_supply", 0.0)) > 0.99
							service_ok = service_ok and float(service_report.get("research_per_day", 0.0)) > 7.9
						"clinic":
							service_ok = service_ok and float(service_report.get("clinic_supply", 0.0)) > 0.99
						"fire":
							service_ok = service_ok and float(service_report.get("fire_supply", 0.0)) > 0.99
						"police":
							service_ok = service_ok and float(service_report.get("police_supply", 0.0)) > 0.99
				var final_school: Dictionary = core.service_add_site(SEED, 1, "school")
				service_ok = service_ok and bool(final_school.get("ok", false))
				_refresh_service_visuals()
				var final_service: Dictionary = core.services_refresh(SEED)
				service_ok = service_ok and float(final_service.get("research_per_day", 0.0)) > 7.9
				service_ok = service_ok and float(core.research_state(SEED).get("rate_per_day", 0.0)) > 8.0
				occupancy_after_ok = occupancy_after_ok and service_ok
				var tutorial: Dictionary = core.tutorial_state(SEED)
				tutorial_ok = bool(tutorial.get("ok", false))
				tutorial_ok = tutorial_ok and int(tutorial.get("total", 0)) == 5
				tutorial_ok = tutorial_ok and int(tutorial.get("completed", 0)) >= 4
				tutorial_ok = tutorial_ok and str(tutorial.get("current", "")) == "lumber_camp"
				tutorial_ok = tutorial_ok and tutorial.get("steps", []).size() == 5
				occupancy_after_ok = occupancy_after_ok and tutorial_ok
				var economy_after: Dictionary = core.economy_state()
				occupancy_after_ok = occupancy_after_ok and bool(economy_after.get("open", false))
				occupancy_after_ok = occupancy_after_ok and float(economy_after.get("balance", 100000.0)) < 100000.0
				occupancy_after_ok = occupancy_after_ok and float(economy_after.get("daily_net", 0.0)) < 0.0
				occupancy_after_ok = occupancy_after_ok and not bool(economy_after.get("bankrupt", true))
				var advice: Dictionary = core.city_advisor(SEED)
				var advice_codes: Array = []
				for advice_message in advice.get("messages", []):
					advice_codes.append(str(advice_message.get("code", "")))
				dashboard_ok = bool(advice.get("ok", false))
				dashboard_ok = dashboard_ok and dashboard_panel != null and not dashboard_panel.visible
				dashboard_ok = dashboard_ok and int(advice.get("warnings", 0)) >= 1
				dashboard_ok = dashboard_ok and advice_codes.has("city.budget_deficit")
				dashboard_ok = dashboard_ok and not bool(advice.get("healthy", true))
				_toggle_dashboard()
				dashboard_ok = dashboard_ok and dashboard_panel.visible
				dashboard_ok = dashboard_ok and dashboard_text != null
				dashboard_ok = dashboard_ok and dashboard_text.text.contains("Advisor")
				dashboard_ok = dashboard_ok and dashboard_text.text.contains("deficit")
				var district_world_checksum := str(core.world_placement_checksum())
				var district_population_checksum := str(core.population_checksum())
				var district_construction_checksum := str(core.construction_checksum())
				var district_center: Vector2 = _district_center_xz()
				var district: Dictionary = core.district_summary(
					SEED, district_center.x, district_center.y, DISTRICT_RADIUS_M
				)
				district_ui_ok = bool(district.get("ok", false))
				district_ui_ok = district_ui_ok and absf(float(district.get("radius_m", -1.0)) - DISTRICT_RADIUS_M) < 0.001
				district_ui_ok = district_ui_ok and int(district.get("population", -1)) == 2
				district_ui_ok = district_ui_ok and int(district.get("jobs", -1)) == 2
				for district_field in ["population", "housing_capacity", "vacancies", "jobs", "employed", "unemployed", "happiness", "food", "water", "rest", "average_commute_m"]:
					var district_value := float(district.get(district_field, -1.0))
					district_ui_ok = district_ui_ok and is_finite(district_value) and district_value >= 0.0
				district_ui_ok = district_ui_ok and dashboard_text.text.contains("District")
				district_ui_ok = district_ui_ok and dashboard_text.text.contains("Within 256 m of the camera target")
				district_ui_ok = district_ui_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.district", {
					"residents": i18n.format_int(int(district.get("population", 0))),
					"housing": i18n.format_int(int(district.get("housing_capacity", 0))),
					"vacant": i18n.format_int(int(district.get("vacancies", 0))),
				}))
				district_ui_ok = district_ui_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.district_jobs", {
					"jobs": i18n.format_int(int(district.get("jobs", 0))),
					"employed": i18n.format_int(int(district.get("employed", 0))),
				}))
				district_ui_ok = district_ui_ok and _district_section({}).contains(i18n.t("base.ui.dashboard.body.district_unavailable"))
				district_ui_ok = district_ui_ok and not _district_section({}).contains("!base.ui.")
				district_ui_ok = district_ui_ok and str(core.world_placement_checksum()) == district_world_checksum
				district_ui_ok = district_ui_ok and str(core.population_checksum()) == district_population_checksum
				district_ui_ok = district_ui_ok and str(core.construction_checksum()) == district_construction_checksum
				# District focus: F6 moves the district query to the selected
				# building and F6 returns it to the camera. Clearing the
				# selection also returns it to the camera.
				var focus_placement := _selected_placement()
				var focus_center: PackedFloat32Array = focus_placement.get("center", PackedFloat32Array())
				var camera_district_center: Vector2 = _district_center_xz()
				district_select_ok = not district_focus_selection and focus_center.size() == 3
				district_select_ok = district_select_ok and not dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.district_focus"))
				if focus_center.size() == 3:
					var focus_on := _toggle_district_focus()
					district_select_ok = district_select_ok and focus_on and district_focus_selection
					var district_focus_center: Vector2 = _district_center_xz()
					district_select_ok = district_select_ok and absf(district_focus_center.x - focus_center[0]) < 0.001
					district_select_ok = district_select_ok and absf(district_focus_center.y - focus_center[2]) < 0.001
					var focused_district: Dictionary = core.district_summary(
						SEED, district_focus_center.x, district_focus_center.y, DISTRICT_RADIUS_M
					)
					district_select_ok = district_select_ok and bool(focused_district.get("ok", false))
					var focused_center: PackedFloat32Array = focused_district.get("center", PackedFloat32Array())
					district_select_ok = district_select_ok and focused_center.size() == 2
					if focused_center.size() == 2:
						district_select_ok = district_select_ok and absf(focused_center[0] - focus_center[0]) < 0.001
						district_select_ok = district_select_ok and absf(focused_center[1] - focus_center[2]) < 0.001
					district_select_ok = district_select_ok and int(focused_district.get("population", -1)) == 2
					district_select_ok = district_select_ok and int(focused_district.get("jobs", -1)) == 2
					_update_dashboard()
					district_select_ok = district_select_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.district_focus"))
					district_select_ok = district_select_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.district_focus_hint", {
						"radius": i18n.format_float(DISTRICT_RADIUS_M, 0),
					}))
					district_select_ok = district_select_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.district_focus_action_camera"))
					i18n.set_locale("de")
					_update_dashboard()
					district_select_ok = district_select_ok and dashboard_text.text.contains("Stadtteilfokus: ausgewähltes Gebäude")
					district_select_ok = district_select_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.district_focus_action_camera"))
					district_select_ok = district_select_ok and dashboard_text.text.contains("Im Umkreis von 256 m um das ausgewählte Gebäude")
					i18n.set_locale("en")
					_update_dashboard()
					var focus_off := not _toggle_district_focus()
					district_select_ok = district_select_ok and focus_off and not district_focus_selection
					var camera_again: Vector2 = _district_center_xz()
					district_select_ok = district_select_ok and camera_again.distance_to(camera_district_center) < 0.001
					_update_dashboard()
					district_select_ok = district_select_ok and not dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.district_focus"))
					district_select_ok = district_select_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.district_hint", {
						"radius": i18n.format_float(DISTRICT_RADIUS_M, 0),
					}))
					district_select_ok = district_select_ok and _toggle_district_focus()
					_clear_selection()
					district_select_ok = district_select_ok and not district_focus_selection
					var cleared_center: Vector2 = _district_center_xz()
					district_select_ok = district_select_ok and cleared_center.distance_to(camera_district_center) < 0.001
					district_select_ok = district_select_ok and _select_placement(1)
					_update_dashboard()
					district_select_ok = district_select_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.district_focus_action_selection"))
					district_select_ok = district_select_ok and str(core.world_placement_checksum()) == district_world_checksum
					district_select_ok = district_select_ok and str(core.population_checksum()) == district_population_checksum
					district_select_ok = district_select_ok and str(core.construction_checksum()) == district_construction_checksum
				# Compact dashboard policy editing: the same bridge CRUD as the
				# standalone editor, driven by the footer keys. The dashboard
				# edits only the smallest-id containing policy and re-sends the
				# full record read from `district_policies_state`.
				policy_edit_ok = dashboard_visible and dashboard_policy_hint != null
				policy_edit_ok = policy_edit_ok and dashboard_policy_hint.text == i18n.t("base.ui.dashboard.policy_hint")
				policy_edit_ok = policy_edit_ok and not dashboard_policy_hint.text.contains("!base.ui.")
				var edit_fresh: Dictionary = core.district_policies_state(SEED)
				policy_edit_ok = policy_edit_ok and bool(edit_fresh.get("ok", false))
				policy_edit_ok = policy_edit_ok and int(edit_fresh.get("count", -1)) == 0
				policy_edit_ok = policy_edit_ok and str(edit_fresh.get("checksum", "")) == "0000000000000000"
				var edit_center: Vector2 = _district_center_xz()
				var edit_world_checksum := str(core.world_placement_checksum())
				var edit_population_checksum := str(core.population_checksum())
				var edit_construction_checksum := str(core.construction_checksum())
				var edit_created: Dictionary = _policy_create_default()
				var edit_state: Dictionary = core.district_policies_state(SEED)
				var edit_target: Dictionary = _policy_edit_target(SEED)
				var edit_policy: Dictionary = edit_target.get("policy", {})
				var edit_id := int(edit_policy.get("id", 0))
				policy_edit_ok = policy_edit_ok and bool(edit_created.get("ok", false))
				policy_edit_ok = policy_edit_ok and bool(edit_target.get("ok", false))
				policy_edit_ok = policy_edit_ok and int(edit_state.get("count", -1)) == 1
				policy_edit_ok = policy_edit_ok and _policy_array(edit_state).size() == 1
				policy_edit_ok = policy_edit_ok and edit_id == 1
				policy_edit_ok = policy_edit_ok and str(edit_policy.get("name", "")) == "District 1"
				policy_edit_ok = policy_edit_ok and absf(float(edit_policy.get("radius_m", 0.0)) - POLICY_DEFAULT_RADIUS_M) < 0.001
				policy_edit_ok = policy_edit_ok and _policy_center(edit_policy.get("center", null)).distance_to(edit_center) < 0.001
				policy_edit_ok = policy_edit_ok and absf(float(edit_policy.get("tax_multiplier", 0.0)) - POLICY_DEFAULT_TAX) < 0.001
				policy_edit_ok = policy_edit_ok and absf(float(edit_policy.get("service_funding", 0.0)) - POLICY_DEFAULT_FUNDING) < 0.001
				policy_edit_ok = policy_edit_ok and bool(edit_policy.get("construction_allowed", false))
				policy_edit_ok = policy_edit_ok and _policy_allowlist_count(edit_policy.get("blueprint_allowlist", null)) == 0
				policy_edit_ok = policy_edit_ok and modal_label.text == i18n.t("base.ui.policies.created", {
					"id": i18n.format_int(1),
					"name": "District 1",
				})
				_update_dashboard()
				policy_edit_ok = policy_edit_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policies_count", {
					"count": i18n.format_int(1),
				}))
				policy_edit_ok = policy_edit_ok and not dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policy_none"))
				# Give the record a non-default name and allowlist so every
				# compact edit proves it preserved both.
				var edit_seeded: Dictionary = core.district_policy_update(
					SEED,
					edit_id,
					"Compact Test",
					edit_center.x,
					edit_center.y,
					POLICY_DEFAULT_RADIUS_M,
					POLICY_DEFAULT_TAX,
					POLICY_DEFAULT_FUNDING,
					true,
					PackedStringArray(["base:workshop"])
				)
				policy_edit_ok = policy_edit_ok and bool(edit_seeded.get("ok", false))
				_smoke_press_key(KEY_J)
				edit_policy = _policy_edit_target(SEED).get("policy", {})
				policy_edit_ok = policy_edit_ok and not bool(edit_policy.get("construction_allowed", true))
				policy_edit_ok = policy_edit_ok and _smoke_policy_preserved(edit_policy, edit_center, "Compact Test")
				for index in 13:
					_smoke_press_key(KEY_BRACKETRIGHT)
				edit_policy = _policy_edit_target(SEED).get("policy", {})
				policy_edit_ok = policy_edit_ok and absf(float(edit_policy.get("tax_multiplier", 0.0)) - POLICY_MAX_TAX) < 0.001
				for index in 15:
					_smoke_press_key(KEY_BRACKETLEFT)
				_smoke_press_key(KEY_BRACKETLEFT)
				edit_policy = _policy_edit_target(SEED).get("policy", {})
				policy_edit_ok = policy_edit_ok and absf(float(edit_policy.get("tax_multiplier", 0.0)) - POLICY_MIN_TAX) < 0.001
				for index in 5:
					_smoke_press_key(KEY_PERIOD)
				edit_policy = _policy_edit_target(SEED).get("policy", {})
				policy_edit_ok = policy_edit_ok and absf(float(edit_policy.get("service_funding", 0.0)) - POLICY_MAX_FUNDING) < 0.001
				for index in 9:
					_smoke_press_key(KEY_COMMA)
				edit_policy = _policy_edit_target(SEED).get("policy", {})
				policy_edit_ok = policy_edit_ok and absf(float(edit_policy.get("service_funding", 0.0))) < 0.001
				policy_edit_ok = policy_edit_ok and _smoke_policy_preserved(edit_policy, edit_center, "Compact Test")
				# Remove through the real key path; the section falls back to
				# the no-policy line and the count drops to zero.
				_smoke_press_key(KEY_P, true)
				edit_state = core.district_policies_state(SEED)
				policy_edit_ok = policy_edit_ok and int(edit_state.get("count", -1)) == 0
				policy_edit_ok = policy_edit_ok and _policy_array(edit_state).is_empty()
				policy_edit_ok = policy_edit_ok and modal_label.text == i18n.t("base.ui.policies.removed", {"id": i18n.format_int(1)})
				_update_dashboard()
				policy_edit_ok = policy_edit_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policies_count", {
					"count": i18n.format_int(0),
				}))
				policy_edit_ok = policy_edit_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policy_none"))
				# A foreign seed and a rejected update must leave the registry,
				# the world checksums, and the UI state unchanged.
				var reject_created: Dictionary = _policy_create_default()
				var reject_before: Dictionary = core.district_policies_state(SEED)
				var reject_policy: Dictionary = _policy_edit_target(SEED).get("policy", {})
				var reject_result: Dictionary = _policy_apply_update(SEED + 1, reject_policy, {"construction_allowed": false})
				var reject_after: Dictionary = core.district_policies_state(SEED)
				var reject_record: Dictionary = _policy_edit_target(SEED).get("policy", {})
				policy_edit_ok = policy_edit_ok and bool(reject_created.get("ok", false))
				policy_edit_ok = policy_edit_ok and not bool(reject_result.get("ok", true))
				policy_edit_ok = policy_edit_ok and str(reject_result.get("error_code", "")) == "seed_mismatch"
				policy_edit_ok = policy_edit_ok and modal_label.text == i18n.t("base.ui.policies.failed", {"code": "seed_mismatch"})
				policy_edit_ok = policy_edit_ok and not modal_label.text.contains("!base.ui.")
				policy_edit_ok = policy_edit_ok and bool(reject_record.get("construction_allowed", false))
				policy_edit_ok = policy_edit_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policies_count", {
					"count": i18n.format_int(1),
				}))
				policy_edit_ok = policy_edit_ok and str(reject_after.get("checksum", "")) == str(reject_before.get("checksum", ""))
				policy_edit_ok = policy_edit_ok and int(reject_after.get("count", -1)) == int(reject_before.get("count", -2))
				policy_edit_ok = policy_edit_ok and str(core.world_placement_checksum()) == edit_world_checksum
				policy_edit_ok = policy_edit_ok and str(core.population_checksum()) == edit_population_checksum
				policy_edit_ok = policy_edit_ok and str(core.construction_checksum()) == edit_construction_checksum
				_smoke_press_key(KEY_P, true)
				edit_state = core.district_policies_state(SEED)
				policy_edit_ok = policy_edit_ok and int(edit_state.get("count", -1)) == 0
				var edit_empty_checksum := str(edit_state.get("checksum", ""))
				# The footer and no-target message are keyed in EN/DE.
				i18n.set_locale("de")
				_update_dashboard()
				policy_edit_ok = policy_edit_ok and dashboard_policy_hint.text == i18n.t("base.ui.dashboard.policy_hint")
				policy_edit_ok = policy_edit_ok and dashboard_policy_hint.text.contains("Umschalt+P")
				_policy_toggle_construction(SEED)
				policy_edit_ok = policy_edit_ok and modal_label.text == i18n.t("base.ui.policies.no_target")
				policy_edit_ok = policy_edit_ok and not modal_label.text.contains("!base.ui.")
				i18n.set_locale("en")
				_set_modal("", false)
				_update_dashboard()
				# Policies: one read-only section driven by one
				# `district_policies_state` call per dashboard rebuild. The
				# bridge has no `policy_at`, so GDScript scans the inclusive
				# XZ circle at the district centre and takes the smallest id.
				var policy_probe: Vector2 = Vector2.ZERO
				var plain_policies: Array = [
					{"id": 2, "center": [64.0, 0.0], "radius_m": 64.0},
					{"id": 1, "center": [10.0, 0.0], "radius_m": 50.0},
				]
				policy_ui_ok = int(_containing_policy(plain_policies, policy_probe).get("id", 0)) == 1
				policy_ui_ok = policy_ui_ok and int(_containing_policy(plain_policies, Vector2(128.0, 0.0)).get("id", 0)) == 2
				var packed_policies: Array = [
					{"id": 3, "center": PackedFloat32Array([0.0, 0.0]), "radius_m": 16.0},
				]
				policy_ui_ok = policy_ui_ok and int(_containing_policy(packed_policies, Vector2(16.0, 0.0)).get("id", 0)) == 3
				var invalid_policies: Array = [
					{"id": 4, "center": [NAN, 0.0], "radius_m": 64.0},
					{"id": 5, "center": [0.0, 0.0], "radius_m": INF},
				]
				policy_ui_ok = policy_ui_ok and _containing_policy(invalid_policies, policy_probe).is_empty()
				policy_ui_ok = policy_ui_ok and _policies_section({"ok": false}).contains(i18n.t("base.ui.dashboard.body.policies_unavailable"))
				policy_ui_ok = policy_ui_ok and not _policies_section({"ok": false}).contains("!base.ui.")
				var policy_state: Dictionary = core.district_policies_state(SEED)
				policy_ui_ok = policy_ui_ok and bool(policy_state.get("ok", false))
				policy_ui_ok = policy_ui_ok and int(policy_state.get("count", -1)) == 0
				policy_ui_ok = policy_ui_ok and str(policy_state.get("checksum", "")) == edit_empty_checksum
				_update_dashboard()
				policy_ui_ok = policy_ui_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.section.policies"))
				policy_ui_ok = policy_ui_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policies_count", {
					"count": i18n.format_int(0),
				}))
				policy_ui_ok = policy_ui_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policy_none"))
				var policy_world_checksum := str(core.world_placement_checksum())
				var policy_population_checksum := str(core.population_checksum())
				var policy_construction_checksum := str(core.construction_checksum())
				var policy_center: Vector2 = _district_center_xz()
				var policy_created: Dictionary = core.district_policy_create(
					SEED,
					"Old Town",
					policy_center.x,
					policy_center.y,
					64.0,
					1.25,
					1.1,
					true,
					PackedStringArray(["base:workshop"])
				)
				var created_policy: Dictionary = policy_created.get("policy", {})
				var policy_id := int(created_policy.get("id", 0))
				policy_ui_ok = policy_ui_ok and bool(policy_created.get("ok", false)) and policy_id > 0
				_update_dashboard()
				policy_ui_ok = policy_ui_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policies_count", {
					"count": i18n.format_int(1),
				}))
				policy_ui_ok = policy_ui_ok and dashboard_text.text.contains("Old Town")
				policy_ui_ok = policy_ui_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policy", {
					"name": "Old Town",
					"tax": i18n.format_float(1.25, 2),
					"funding": i18n.format_float(1.1, 2),
				}))
				policy_ui_ok = policy_ui_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policy_construction_allowed"))
				policy_ui_ok = policy_ui_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policy_allowlist", {
					"count": i18n.format_int(1),
				}))
				policy_ui_ok = policy_ui_ok and not dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policy_none"))
				i18n.set_locale("de")
				_update_dashboard()
				policy_ui_ok = policy_ui_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.section.policies"))
				policy_ui_ok = policy_ui_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policies_count", {
					"count": i18n.format_int(1),
				}))
				policy_ui_ok = policy_ui_ok and dashboard_text.text.contains("Old Town")
				policy_ui_ok = policy_ui_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policy", {
					"name": "Old Town",
					"tax": i18n.format_float(1.25, 2),
					"funding": i18n.format_float(1.1, 2),
				}))
				policy_ui_ok = policy_ui_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policy_construction_allowed"))
				policy_ui_ok = policy_ui_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policy_allowlist", {
					"count": i18n.format_int(1),
				}))
				policy_ui_ok = policy_ui_ok and not dashboard_text.text.contains("!base.ui.")
				i18n.set_locale("en")
				var policy_updated: Dictionary = core.district_policy_update(
					SEED,
					policy_id,
					"Old Town",
					policy_center.x,
					policy_center.y,
					64.0,
					1.25,
					1.1,
					false,
					PackedStringArray(["base:workshop"])
				)
				policy_ui_ok = policy_ui_ok and bool(policy_updated.get("ok", false))
				_update_dashboard()
				policy_ui_ok = policy_ui_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policy_construction_blocked"))
				policy_ui_ok = policy_ui_ok and not dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policy_construction_allowed"))
				i18n.set_locale("de")
				_update_dashboard()
				policy_ui_ok = policy_ui_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policy_construction_blocked"))
				policy_ui_ok = policy_ui_ok and not dashboard_text.text.contains("!base.ui.")
				i18n.set_locale("en")
				var policy_removed: Dictionary = core.district_policy_remove(SEED, policy_id)
				policy_ui_ok = policy_ui_ok and bool(policy_removed.get("ok", false))
				policy_ui_ok = policy_ui_ok and int(policy_removed.get("count", -1)) == 0
				_update_dashboard()
				policy_ui_ok = policy_ui_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policies_count", {
					"count": i18n.format_int(0),
				}))
				policy_ui_ok = policy_ui_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.policy_none"))
				policy_ui_ok = policy_ui_ok and not dashboard_text.text.contains("Old Town")
				policy_ui_ok = policy_ui_ok and str(core.world_placement_checksum()) == policy_world_checksum
				policy_ui_ok = policy_ui_ok and str(core.population_checksum()) == policy_population_checksum
				policy_ui_ok = policy_ui_ok and str(core.construction_checksum()) == policy_construction_checksum
				# Settlements: a second record makes the selector observable.
				# The id order is stable, PageUp/PageDown cycle none -> id1 ->
				# id2 -> none, the selected row is marked, and an explicit
				# settlement override wins over F6 building focus for the
				# district query. A removed/foreign id falls back cleanly.
				var second_found: Dictionary = core.settlement_found(
					SEED, "Smoke Harbour", "player", 600, 125, 64
				)
				var second_record: Dictionary = second_found.get("settlement", {})
				var second_settlement_id := int(second_record.get("id", -1))
				var second_settlement_center := _settlement_center(second_record)
				var settlement_records: Array = _settlement_records()
				var first_record: Dictionary = settlement_records[0] if settlement_records.size() > 0 else {}
				var first_settlement_id := int(first_record.get("id", -1))
				var first_settlement_center := _settlement_center(first_record)
				settlement_select_ok = settlement_select_ok and bool(second_found.get("ok", false))
				settlement_select_ok = settlement_select_ok and settlement_records.size() == 2
				settlement_select_ok = settlement_select_ok and second_settlement_id > first_settlement_id
				settlement_select_ok = settlement_select_ok and selected_settlement_id == -1
				settlement_select_ok = settlement_select_ok and _cycle_settlement(1) == first_settlement_id
				settlement_select_ok = settlement_select_ok and selected_settlement_id == first_settlement_id
				settlement_select_ok = settlement_select_ok and _cycle_settlement(1) == second_settlement_id
				settlement_select_ok = settlement_select_ok and selected_settlement_id == second_settlement_id
				settlement_select_ok = settlement_select_ok and _cycle_settlement(1) == -1
				settlement_select_ok = settlement_select_ok and _cycle_settlement(-1) == second_settlement_id
				settlement_select_ok = settlement_select_ok and _cycle_settlement(-1) == first_settlement_id
				settlement_select_ok = settlement_select_ok and _select_settlement(second_settlement_id)
				var settlement_district_center: Vector2 = _district_center_xz()
				settlement_select_ok = settlement_select_ok and settlement_district_center.distance_to(second_settlement_center) < 0.001
				var settlement_district: Dictionary = core.district_summary(
					SEED, settlement_district_center.x, settlement_district_center.y, DISTRICT_RADIUS_M
				)
				settlement_select_ok = settlement_select_ok and bool(settlement_district.get("ok", false))
				settlement_select_ok = settlement_select_ok and int(settlement_district.get("population", -1)) == 0
				settlement_select_ok = settlement_select_ok and int(settlement_district.get("jobs", -1)) == 0
				_update_dashboard()
				var first_row_params := {
					"id": first_settlement_id,
					"name": str(first_record.get("name", "")),
					"owner": str(first_record.get("owner", "")),
					"x": int(first_settlement_center.x),
					"z": int(first_settlement_center.y),
					"radius": i18n.format_float(float(first_record.get("radius_m", 0.0)), 0),
				}
				var second_row_params := {
					"id": second_settlement_id,
					"name": "Smoke Harbour",
					"owner": "player",
					"x": int(second_settlement_center.x),
					"z": int(second_settlement_center.y),
					"radius": i18n.format_float(float(second_record.get("radius_m", 0.0)), 0),
				}
				var settlement_section: String = _settlements_section(core.settlements())
				settlement_select_ok = settlement_select_ok and settlement_section.contains(i18n.t("base.ui.dashboard.body.settlements_count", {
					"count": i18n.format_int(2),
					"selected": "Smoke Harbour",
				}))
				settlement_select_ok = settlement_select_ok and settlement_section.contains(i18n.t("base.ui.dashboard.body.settlement_row_selected", second_row_params))
				settlement_select_ok = settlement_select_ok and settlement_section.contains(i18n.t("base.ui.dashboard.body.settlement_row", first_row_params))
				settlement_select_ok = settlement_select_ok and settlement_section.contains(i18n.t("base.ui.dashboard.body.settlement_hint"))
				settlement_select_ok = settlement_select_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.settlement_focus", {"name": "Smoke Harbour"}))
				settlement_select_ok = settlement_select_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.settlement_focus_hint", {
					"radius": i18n.format_float(DISTRICT_RADIUS_M, 0),
				}))
				settlement_select_ok = settlement_select_ok and not dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.district_focus"))
				print("SETTLEMENT_UI settlements=%d selected=%d centre=(%d,%d) district_population=%d" % [
					settlement_records.size(),
					selected_settlement_id,
					int(second_settlement_center.x),
					int(second_settlement_center.y),
					int(settlement_district.get("population", 0)),
				])
				# Per-settlement detail block. It reuses the same 256 m district
				# payload and policy state the dashboard already queried. The two
				# centres are 431 m apart, so population, jobs, and the containing
				# policy must differ and must never bleed between records.
				var detail_policy: Dictionary = core.district_policy_create(
					SEED,
					"Smoke Detail",
					first_settlement_center.x,
					first_settlement_center.y,
					96.0,
					1.5,
					1.2,
					false,
					PackedStringArray(["base:cottage"])
				)
				var detail_policy_id := int(detail_policy.get("policy", {}).get("id", -1))
				settlement_detail_ok = bool(detail_policy.get("ok", false)) and detail_policy_id >= 0
				var detail_policy_outer: Dictionary = core.district_policy_create(
					SEED,
					"Smoke Detail Outer",
					first_settlement_center.x + 10.0,
					first_settlement_center.y,
					200.0,
					0.5,
					0.5,
					true,
					PackedStringArray()
				)
				var detail_outer_id := int(detail_policy_outer.get("policy", {}).get("id", -1))
				settlement_detail_ok = settlement_detail_ok and bool(detail_policy_outer.get("ok", false))
				settlement_detail_ok = settlement_detail_ok and detail_outer_id > detail_policy_id
				var first_district: Dictionary = core.district_summary(
					SEED, first_settlement_center.x, first_settlement_center.y, DISTRICT_RADIUS_M
				)
				var second_district: Dictionary = core.district_summary(
					SEED, second_settlement_center.x, second_settlement_center.y, DISTRICT_RADIUS_M
				)
				settlement_detail_ok = settlement_detail_ok and bool(first_district.get("ok", false))
				settlement_detail_ok = settlement_detail_ok and bool(second_district.get("ok", false))
				settlement_detail_ok = settlement_detail_ok and first_district.has("completed_buildings")
				settlement_detail_ok = settlement_detail_ok and first_district.has("construction_sites")
				var first_detail_params := {
					"name": str(first_record.get("name", "")),
					"owner": str(first_record.get("owner", "")),
					"id": first_settlement_id,
					"x": int(first_settlement_center.x),
					"z": int(first_settlement_center.y),
					"radius": i18n.format_float(float(first_record.get("radius_m", 0.0)), 0),
				}
				var second_detail_params := {
					"name": "Smoke Harbour",
					"owner": "player",
					"id": second_settlement_id,
					"x": int(second_settlement_center.x),
					"z": int(second_settlement_center.y),
					"radius": i18n.format_float(float(second_record.get("radius_m", 0.0)), 0),
				}
				# `settlement_found` creates an unowned v1 record: revision 0,
				# no members. The fixture therefore exercises the unowned
				# membership line; the helper check covers the owned format.
				var unowned_membership_line: String = i18n.t("base.ui.dashboard.settlement_members.unowned", {
					"revision": i18n.format_int(0),
				})
				var owned_membership_line: String = _settlement_membership_line({
					"owned": true,
					"owner_id": 42,
					"membership_revision": 7,
					"tax_rate": 25,
					"members": [
						{"player": 3, "role": "member", "permissions": 0},
						{"player": 4, "role": "builder", "permissions": 1},
						{"player": 5, "role": "manager", "permissions": 9},
						{"player": 6, "role": "builder", "permissions": 1},
					],
				})
				settlement_detail_ok = settlement_detail_ok and owned_membership_line.contains("Owner #42 · 4 members · revision 7 · tax 25%")
				settlement_detail_ok = settlement_detail_ok and owned_membership_line.contains("#3 member · no permissions")
				settlement_detail_ok = settlement_detail_ok and owned_membership_line.contains("#4 builder · build")
				settlement_detail_ok = settlement_detail_ok and owned_membership_line.contains("#5 manager · build, members")
				settlement_detail_ok = settlement_detail_ok and owned_membership_line.contains(i18n.t("base.ui.dashboard.settlement_members.hint_invite"))
				settlement_detail_ok = settlement_detail_ok and _settlement_membership_line({}) == unowned_membership_line
				settlement_detail_ok = settlement_detail_ok and _select_settlement(first_settlement_id)
				_update_dashboard()
				var first_detail_section: String = _settlements_section(
					core.settlements(), first_district, core.district_policies_state(SEED)
				)
				settlement_detail_ok = settlement_detail_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.settlement_detail_title"))
				settlement_detail_ok = settlement_detail_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.settlement_detail", first_detail_params))
				settlement_detail_ok = settlement_detail_ok and first_detail_section.contains(i18n.t("base.ui.dashboard.body.settlement_detail", first_detail_params))
				settlement_detail_ok = settlement_detail_ok and first_detail_section.contains(unowned_membership_line)
				settlement_detail_ok = settlement_detail_ok and first_detail_section.contains(i18n.t("base.ui.dashboard.body.settlement_detail_district", {
					"radius": i18n.format_float(DISTRICT_RADIUS_M, 0),
					"residents": i18n.format_int(int(first_district.get("population", 0))),
					"housing": i18n.format_int(int(first_district.get("housing_capacity", 0))),
					"vacant": i18n.format_int(int(first_district.get("vacancies", 0))),
				}))
				settlement_detail_ok = settlement_detail_ok and first_detail_section.contains(i18n.t("base.ui.dashboard.body.settlement_detail_jobs", {
					"jobs": i18n.format_int(int(first_district.get("jobs", 0))),
					"employed": i18n.format_int(int(first_district.get("employed", 0))),
					"unemployed": i18n.format_int(int(first_district.get("unemployed", 0))),
				}))
				settlement_detail_ok = settlement_detail_ok and first_detail_section.contains(i18n.t("base.ui.dashboard.body.settlement_detail_buildings", {
					"completed": i18n.format_int(int(first_district.get("completed_buildings", 0))),
					"sites": i18n.format_int(int(first_district.get("construction_sites", 0))),
				}))
				settlement_detail_ok = settlement_detail_ok and first_detail_section.contains(i18n.t("base.ui.dashboard.body.district_needs", {
					"happiness": i18n.format_float(float(first_district.get("happiness", 0.0)) * 100.0, 0) + "%",
					"needs": i18n.t("base.ui.dashboard.body.needs_values", {
						"food": i18n.format_float(float(first_district.get("food", 0.0)) * 100.0, 0),
						"water": i18n.format_float(float(first_district.get("water", 0.0)) * 100.0, 0),
						"rest": i18n.format_float(float(first_district.get("rest", 0.0)) * 100.0, 0),
					}),
					"commute": i18n.format_float(float(first_district.get("average_commute_m", 0.0)), 0),
				}))
				settlement_detail_ok = settlement_detail_ok and first_detail_section.contains(i18n.t("base.ui.dashboard.body.settlement_detail_policy", {
					"name": "Smoke Detail",
					"tax": i18n.format_float(1.5, 2),
					"funding": i18n.format_float(1.2, 2),
				}))
				settlement_detail_ok = settlement_detail_ok and first_detail_section.contains(i18n.t("base.ui.dashboard.body.policy_construction_blocked"))
				settlement_detail_ok = settlement_detail_ok and first_detail_section.contains(i18n.t("base.ui.dashboard.body.policy_allowlist", {
					"count": i18n.format_int(1),
				}))
				# Smallest id wins even though the outer policy also contains
				# the settlement centre.
				settlement_detail_ok = settlement_detail_ok and first_detail_section.contains("Smoke Detail")
				settlement_detail_ok = settlement_detail_ok and not first_detail_section.contains("Smoke Detail Outer")
				settlement_detail_ok = settlement_detail_ok and not first_detail_section.contains(i18n.t("base.ui.dashboard.body.settlement_detail", second_detail_params))
				settlement_detail_ok = settlement_detail_ok and not first_detail_section.contains("!base.ui.")
				settlement_detail_ok = settlement_detail_ok and int(first_district.get("population", -1)) == 2
				settlement_detail_ok = settlement_detail_ok and int(first_district.get("jobs", -1)) == 2
				settlement_detail_ok = settlement_detail_ok and int(first_district.get("completed_buildings", 0)) >= 1
				settlement_detail_ok = settlement_detail_ok and int(second_district.get("population", -1)) == 0
				# Selecting the other settlement swaps every derived value; no
				# identity, district, or policy from the first record survives.
				settlement_detail_ok = settlement_detail_ok and _select_settlement(second_settlement_id)
				_update_dashboard()
				var second_detail_section: String = _settlements_section(
					core.settlements(), second_district, core.district_policies_state(SEED)
				)
				settlement_detail_ok = settlement_detail_ok and second_detail_section.contains(i18n.t("base.ui.dashboard.body.settlement_detail", second_detail_params))
				settlement_detail_ok = settlement_detail_ok and second_detail_section.contains(unowned_membership_line)
				settlement_detail_ok = settlement_detail_ok and second_detail_section.contains(i18n.t("base.ui.dashboard.body.settlement_detail_district", {
					"radius": i18n.format_float(DISTRICT_RADIUS_M, 0),
					"residents": i18n.format_int(int(second_district.get("population", 0))),
					"housing": i18n.format_int(int(second_district.get("housing_capacity", 0))),
					"vacant": i18n.format_int(int(second_district.get("vacancies", 0))),
				}))
				settlement_detail_ok = settlement_detail_ok and second_detail_section.contains(i18n.t("base.ui.dashboard.body.settlement_detail_jobs", {
					"jobs": i18n.format_int(int(second_district.get("jobs", 0))),
					"employed": i18n.format_int(int(second_district.get("employed", 0))),
					"unemployed": i18n.format_int(int(second_district.get("unemployed", 0))),
				}))
				settlement_detail_ok = settlement_detail_ok and second_detail_section.contains(i18n.t("base.ui.dashboard.body.district_needs", {
					"happiness": i18n.NOT_AVAILABLE,
					"needs": i18n.NOT_AVAILABLE,
					"commute": i18n.format_float(float(second_district.get("average_commute_m", 0.0)), 0),
				}))
				settlement_detail_ok = settlement_detail_ok and second_detail_section.contains(i18n.t("base.ui.dashboard.body.settlement_detail_policy_none"))
				settlement_detail_ok = settlement_detail_ok and not second_detail_section.contains("Smoke Detail")
				settlement_detail_ok = settlement_detail_ok and not second_detail_section.contains(i18n.t("base.ui.dashboard.body.settlement_detail", first_detail_params))
				settlement_detail_ok = settlement_detail_ok and not second_detail_section.contains("!base.ui.")
				# A foreign seed is a bridge `seed_mismatch`: the block keeps
				# the record identity and clears every derived value.
				var foreign_district: Dictionary = core.district_summary(
					SEED + 1, first_settlement_center.x, first_settlement_center.y, DISTRICT_RADIUS_M
				)
				settlement_detail_ok = settlement_detail_ok and not bool(foreign_district.get("ok", true))
				var foreign_detail_section: String = _settlements_section(
					core.settlements(), foreign_district, core.district_policies_state(SEED)
				)
				settlement_detail_ok = settlement_detail_ok and foreign_detail_section.contains(i18n.t("base.ui.dashboard.body.district_unavailable"))
				settlement_detail_ok = settlement_detail_ok and foreign_detail_section.contains(i18n.t("base.ui.dashboard.body.settlement_detail", second_detail_params))
				settlement_detail_ok = settlement_detail_ok and not foreign_detail_section.contains(i18n.t("base.ui.dashboard.body.settlement_detail_district", {
					"radius": i18n.format_float(DISTRICT_RADIUS_M, 0),
					"residents": i18n.format_int(int(second_district.get("population", 0))),
					"housing": i18n.format_int(int(second_district.get("housing_capacity", 0))),
					"vacant": i18n.format_int(int(second_district.get("vacancies", 0))),
				}))
				settlement_detail_ok = settlement_detail_ok and not foreign_detail_section.contains(i18n.t("base.ui.dashboard.body.settlement_detail_policy_none"))
				settlement_detail_ok = settlement_detail_ok and not foreign_detail_section.contains("!base.ui.")
				# A malformed centre yields no block; an `ok=false` payload with
				# a matching centre keeps the identity and the unavailable line.
				var malformed_detail: String = _settlement_detail_section(
					{
						"id": first_settlement_id,
						"name": "Malformed",
						"owner": "player",
						"center": [NAN, 0.0],
						"radius_m": 64.0,
					},
					first_district,
					core.district_policies_state(SEED)
				)
				settlement_detail_ok = settlement_detail_ok and malformed_detail.is_empty()
				var failed_detail: String = _settlement_detail_section(
					second_record,
					{
						"ok": false,
						"center": PackedFloat32Array([second_settlement_center.x, second_settlement_center.y]),
					},
					core.district_policies_state(SEED)
				)
				settlement_detail_ok = settlement_detail_ok and failed_detail.contains(i18n.t("base.ui.dashboard.body.district_unavailable"))
				settlement_detail_ok = settlement_detail_ok and not failed_detail.contains("residents")
				settlement_detail_ok = settlement_detail_ok and not failed_detail.contains("!base.ui.")
				# Removing both policies restores the containing-policy miss and
				# leaves the placement/checksum state untouched.
				var detail_outer_removed: Dictionary = core.district_policy_remove(SEED, detail_outer_id)
				var detail_removed: Dictionary = core.district_policy_remove(SEED, detail_policy_id)
				settlement_detail_ok = settlement_detail_ok and bool(detail_outer_removed.get("ok", false))
				settlement_detail_ok = settlement_detail_ok and bool(detail_removed.get("ok", false))
				settlement_detail_ok = settlement_detail_ok and int(detail_removed.get("count", -1)) == 0
				settlement_detail_ok = settlement_detail_ok and str(core.world_placement_checksum()) == policy_world_checksum
				settlement_detail_ok = settlement_detail_ok and _select_settlement(first_settlement_id)
				_update_dashboard()
				var clean_detail_text := dashboard_text.text
				settlement_detail_ok = settlement_detail_ok and not clean_detail_text.contains("Smoke Detail")
				settlement_detail_ok = settlement_detail_ok and clean_detail_text.contains(i18n.t("base.ui.dashboard.body.settlement_detail_policy_none"))
				settlement_detail_ok = settlement_detail_ok and clean_detail_text.contains(i18n.t("base.ui.dashboard.body.settlement_detail", first_detail_params))
				# Deterministic repeat: none -> same settlement rebuilds the
				# identical block.
				settlement_detail_ok = settlement_detail_ok and _select_settlement(-1)
				settlement_detail_ok = settlement_detail_ok and _select_settlement(first_settlement_id)
				_update_dashboard()
				settlement_detail_ok = settlement_detail_ok and dashboard_text.text == clean_detail_text
				settlement_detail_ok = settlement_detail_ok and _select_settlement(second_settlement_id)
				_update_dashboard()
				print("SETTLEMENT_DETAIL first_id=%d first_population=%d second_id=%d second_population=%d first_completed=%d policies=%d" % [
					first_settlement_id,
					int(first_district.get("population", -1)),
					second_settlement_id,
					int(second_district.get("population", -1)),
					int(first_district.get("completed_buildings", -1)),
					int(core.district_policies_state(SEED).get("count", -1)),
				])
				# F6 building focus still toggles, but the explicit settlement
				# override keeps the district centre on the settlement.
				settlement_select_ok = settlement_select_ok and _select_placement(1)
				var settlement_building_focus := _toggle_district_focus()
				_update_dashboard()
				var override_center: Vector2 = _district_center_xz()
				settlement_select_ok = settlement_select_ok and settlement_building_focus and district_focus_selection
				settlement_select_ok = settlement_select_ok and override_center.distance_to(second_settlement_center) < 0.001
				settlement_select_ok = settlement_select_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.settlement_focus", {"name": "Smoke Harbour"}))
				settlement_select_ok = settlement_select_ok and not _toggle_district_focus()
				# The choice survives repeated dashboard rebuilds and the
				# load-path settlement rebuild while the id still exists.
				_update_dashboard()
				_update_dashboard()
				settlement_select_ok = settlement_select_ok and selected_settlement_id == second_settlement_id
				_rebuild_settlements()
				_update_dashboard()
				settlement_select_ok = settlement_select_ok and selected_settlement_id == second_settlement_id
				settlement_select_ok = settlement_select_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.settlement_focus", {"name": "Smoke Harbour"}))
				i18n.set_locale("de")
				_update_dashboard()
				settlement_select_ok = settlement_select_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.section.settlements"))
				settlement_select_ok = settlement_select_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.settlement_row_selected", second_row_params))
				settlement_select_ok = settlement_select_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.settlement_focus", {"name": "Smoke Harbour"}))
				settlement_select_ok = settlement_select_ok and not dashboard_text.text.contains("!base.ui.")
				settlement_detail_ok = settlement_detail_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.settlement_detail_title"))
				settlement_detail_ok = settlement_detail_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.settlement_detail", second_detail_params))
				settlement_detail_ok = settlement_detail_ok and dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.settlement_detail_policy_none"))
				settlement_detail_ok = settlement_detail_ok and not dashboard_text.text.contains("!base.ui.")
				i18n.set_locale("en")
				_update_dashboard()
				# A foreign id must not crash or query a stale centre: the
				# dashboard validation clears it and the camera takes over. The
				# detail block disappears with the selection.
				selected_settlement_id = 999999
				_update_dashboard()
				settlement_select_ok = settlement_select_ok and selected_settlement_id == -1
				settlement_detail_ok = settlement_detail_ok and not dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.settlement_detail_title"))
				var foreign_center: Vector2 = _district_center_xz()
				settlement_select_ok = settlement_select_ok and foreign_center.distance_to(Vector2(mayor_camera.target.x, mayor_camera.target.z)) < 0.001
				settlement_select_ok = settlement_select_ok and not _select_settlement(999999)
				settlement_select_ok = settlement_select_ok and selected_settlement_id == -1
				_update_dashboard()
				settlement_select_ok = settlement_select_ok and not dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.settlement_focus", {"name": "Smoke Harbour"}))
				settlement_detail_ok = settlement_detail_ok and not dashboard_text.text.contains(i18n.t("base.ui.dashboard.body.settlement_detail_title"))
				settlement_detail_ok = settlement_detail_ok and not dashboard_text.text.contains("!base.ui.")
				settlement_select_ok = settlement_select_ok and _select_settlement(-1)
				settlement_select_ok = settlement_select_ok and selected_settlement_id == -1
				# Shift+T: the one settlement write control. The helper cycle is
				# pure; unowned records reject locally; a claimed record persists
				# through settlement_set_tax and refreshes the same selection.
				dashboard_tax_ok = _next_settlement_tax(0) == 5
				dashboard_tax_ok = dashboard_tax_ok and _next_settlement_tax(95) == 100
				dashboard_tax_ok = dashboard_tax_ok and _next_settlement_tax(100) == 0
				dashboard_tax_ok = dashboard_tax_ok and _next_settlement_tax(-3) == 5
				dashboard_tax_ok = dashboard_tax_ok and _next_settlement_tax(250) == 0
				_select_settlement(first_settlement_id)
				var tax_before := int(_selected_settlement().get("tax_rate", -1))
				var tax_checksum_before := str(core.settlement_checksum())
				_set_modal("", false)
				_smoke_press_key(KEY_T, true)
				dashboard_tax_ok = dashboard_tax_ok and modal_label.text == "settlement.unowned"
				dashboard_tax_ok = dashboard_tax_ok and int(_selected_settlement().get("tax_rate", -2)) == tax_before
				dashboard_tax_ok = dashboard_tax_ok and str(core.settlement_checksum()) == tax_checksum_before
				dashboard_tax_ok = dashboard_tax_ok and selected_settlement_id == first_settlement_id
				# The shared smoke fixture founds unowned records. Claiming one
				# makes the same key exercise the real bridge write and the
				# detail refresh without touching any other scene or save.
				var tax_claim: Dictionary = core.settlement_claim(
					first_settlement_id,
					1,
					int(_selected_settlement().get("membership_revision", 0))
				)
				dashboard_tax_ok = dashboard_tax_ok and bool(tax_claim.get("ok", false))
				dashboard_tax_ok = dashboard_tax_ok and _select_settlement(first_settlement_id)
				_set_modal("", false)
				_smoke_press_key(KEY_T, true)
				var owned_tax := int(_selected_settlement().get("tax_rate", -1))
				dashboard_tax_ok = dashboard_tax_ok and owned_tax == _next_settlement_tax(tax_before)
				dashboard_tax_ok = dashboard_tax_ok and selected_settlement_id == first_settlement_id
				dashboard_tax_ok = dashboard_tax_ok and modal_label.text.contains("Settlement tax: %d%%" % owned_tax)
				dashboard_tax_ok = dashboard_tax_ok and modal_label.text.contains(str(core.settlement_checksum()))
				dashboard_tax_ok = dashboard_tax_ok and dashboard_text.text.contains("tax %d%%" % owned_tax)
				_set_modal("", false)
				_smoke_press_key(KEY_T, true)
				var owned_tax_next := int(_selected_settlement().get("tax_rate", -1))
				dashboard_tax_ok = dashboard_tax_ok and owned_tax_next == _next_settlement_tax(owned_tax)
				dashboard_tax_ok = dashboard_tax_ok and modal_label.text.contains("Settlement tax: %d%%" % owned_tax_next)
				dashboard_tax_ok = dashboard_tax_ok and str(core.settlement_checksum()) == str(core.settlements().get("checksum", ""))
				# No selection: the key is gated in the input handler, so neither
				# the modal nor the store changes.
				_select_settlement(-1)
				_set_modal("", false)
				var tax_no_selection_checksum := str(core.settlement_checksum())
				_smoke_press_key(KEY_T, true)
				dashboard_tax_ok = dashboard_tax_ok and modal_label.text == ""
				dashboard_tax_ok = dashboard_tax_ok and str(core.settlement_checksum()) == tax_no_selection_checksum
				print("DASHBOARD_TAX cycle=ok 0->5 95->100 100->0 unowned=ok owned=%d->%d checksum=%s" % [
					owned_tax,
					owned_tax_next,
					str(core.settlement_checksum()),
				])
				# The projection is a read-only D-039 preview. It must expose
				# the helper's 0/5/100 values, hide out-of-range rates, and
				# leave the settlement store checksum untouched.
				var projection_checksum := str(core.settlement_checksum())
				var projection_zero: Dictionary = core.tax_projection(0)
				var projection_five: Dictionary = core.tax_projection(5)
				var projection_hundred: Dictionary = core.tax_projection(100)
				var projection_negative: Dictionary = core.tax_projection(-1)
				var projection_over: Dictionary = core.tax_projection(101)
				dashboard_tax_projection_ok = bool(projection_zero.get("ok", false))
				dashboard_tax_projection_ok = dashboard_tax_projection_ok and is_equal_approx(float(projection_zero.get("combined_multiplier", 0.0)), 1.0)
				dashboard_tax_projection_ok = dashboard_tax_projection_ok and is_equal_approx(float(projection_five.get("combined_multiplier", 0.0)), 1.05)
				dashboard_tax_projection_ok = dashboard_tax_projection_ok and is_equal_approx(float(projection_hundred.get("combined_multiplier", 0.0)), 2.0)
				dashboard_tax_projection_ok = dashboard_tax_projection_ok and not bool(projection_negative.get("ok", true))
				dashboard_tax_projection_ok = dashboard_tax_projection_ok and not bool(projection_over.get("ok", true))
				dashboard_tax_projection_ok = dashboard_tax_projection_ok and str(projection_negative.get("error_code", "")) == "tax.projection.rate_out_of_range"
				dashboard_tax_projection_ok = dashboard_tax_projection_ok and _settlement_tax_projection_line(0).contains("x1.00")
				dashboard_tax_projection_ok = dashboard_tax_projection_ok and _settlement_tax_projection_line(5).contains("x1.05")
				dashboard_tax_projection_ok = dashboard_tax_projection_ok and _settlement_tax_projection_line(100).contains("x2.00")
				dashboard_tax_projection_ok = dashboard_tax_projection_ok and _settlement_tax_projection_line(-1).is_empty()
				dashboard_tax_projection_ok = dashboard_tax_projection_ok and str(core.settlement_checksum()) == projection_checksum
				print("DASHBOARD_TAX_PROJECTION zero=1.00 five=1.05 hundred=2.00 invalid=rejected checksum=%s" % projection_checksum)
				# Shift+C: seed one fresh unowned record through the local
				# bridge. The first key press registers and caches "Mayor",
				# claims with the record's membership revision, and refreshes
				# the same selection. A second press rejects locally because
				# the record is now owned. A hidden dashboard leaves a second
				# unowned record and every checksum untouched (no bridge call).
				var claim_found: Dictionary = core.settlement_found(
					SEED, "Smoke Claim", "player", 900, 900, 64
				)
				var claim_record: Dictionary = claim_found.get("settlement", {})
				var claim_id := int(claim_record.get("id", -1))
				dashboard_claim_ok = bool(claim_found.get("ok", false)) and claim_id > 0
				dashboard_claim_ok = dashboard_claim_ok and not bool(claim_record.get("owned", true))
				dashboard_claim_ok = dashboard_claim_ok and int(claim_record.get("membership_revision", -1)) == 0
				dashboard_claim_ok = dashboard_claim_ok and _select_settlement(claim_id)
				dashboard_claim_ok = dashboard_claim_ok and selected_settlement_id == claim_id
				var claim_registered: Dictionary = core.players_register("Mayor")
				var claim_player: Dictionary = claim_registered.get("player", {})
				var claim_player_id := int(claim_player.get("id", -1))
				dashboard_claim_ok = dashboard_claim_ok and bool(claim_registered.get("ok", false))
				dashboard_claim_ok = dashboard_claim_ok and claim_player_id > 0
				mayor_player_id = -1
				var claim_revision := int(_selected_settlement().get("membership_revision", -1))
				var claim_world_before := str(core.world_placement_checksum())
				var claim_population_before := str(core.population_checksum())
				var claim_construction_before := str(core.construction_checksum())
				_set_modal("", false)
				_smoke_press_key(KEY_C, true)
				var claimed_record: Dictionary = _selected_settlement()
				var claim_checksum_after := str(core.settlement_checksum())
				dashboard_claim_ok = dashboard_claim_ok and mayor_player_id == claim_player_id
				dashboard_claim_ok = dashboard_claim_ok and bool(claimed_record.get("owned", false))
				dashboard_claim_ok = dashboard_claim_ok and int(claimed_record.get("owner_id", -1)) == claim_player_id
				dashboard_claim_ok = dashboard_claim_ok and int(claimed_record.get("membership_revision", -1)) == claim_revision + 1
				dashboard_claim_ok = dashboard_claim_ok and selected_settlement_id == claim_id
				dashboard_claim_ok = dashboard_claim_ok and modal_label.text == i18n.t(
					"base.ui.dashboard.settlement_claim.success",
					{
						"id": i18n.format_int(claim_id),
						"player": i18n.format_int(claim_player_id),
						"checksum": claim_checksum_after,
					}
				)
				dashboard_claim_ok = dashboard_claim_ok and dashboard_text.text.contains(
					i18n.t("base.ui.dashboard.body.settlements_count", {
						"count": i18n.format_int(3),
						"selected": "Smoke Claim",
					})
				)
				dashboard_claim_ok = dashboard_claim_ok and str(core.world_placement_checksum()) == claim_world_before
				dashboard_claim_ok = dashboard_claim_ok and str(core.population_checksum()) == claim_population_before
				dashboard_claim_ok = dashboard_claim_ok and str(core.construction_checksum()) == claim_construction_before
				# Owned records reject locally: the second press shows the
				# localized owner line without a bridge call or checksum drift.
				_set_modal("", false)
				_smoke_press_key(KEY_C, true)
				dashboard_claim_ok = dashboard_claim_ok and modal_label.text == i18n.t(
					"base.ui.dashboard.settlement_claim.already_owned",
					{
						"id": i18n.format_int(claim_id),
						"player": i18n.format_int(claim_player_id),
					}
				)
				dashboard_claim_ok = dashboard_claim_ok and str(core.settlement_checksum()) == claim_checksum_after
				dashboard_claim_ok = dashboard_claim_ok and int(_selected_settlement().get("membership_revision", -1)) == claim_revision + 1
				# Hidden dashboard: the real input handler gates the key, so a
				# second unowned record stays unowned and no modal appears.
				var hidden_found: Dictionary = core.settlement_found(
					SEED, "Smoke Claim Hidden", "player", 1200, 900, 64
				)
				var hidden_record: Dictionary = hidden_found.get("settlement", {})
				var hidden_id := int(hidden_record.get("id", -1))
				dashboard_claim_ok = dashboard_claim_ok and bool(hidden_found.get("ok", false))
				dashboard_claim_ok = dashboard_claim_ok and hidden_id > claim_id
				dashboard_claim_ok = dashboard_claim_ok and not bool(hidden_record.get("owned", true))
				dashboard_claim_ok = dashboard_claim_ok and _select_settlement(hidden_id)
				var hidden_checksum_before := str(core.settlement_checksum())
				_toggle_dashboard()
				_set_modal("", false)
				_smoke_press_key(KEY_C, true)
				dashboard_claim_ok = dashboard_claim_ok and not dashboard_panel.visible
				dashboard_claim_ok = dashboard_claim_ok and modal_label.text == ""
				dashboard_claim_ok = dashboard_claim_ok and not bool(_selected_settlement().get("owned", true))
				dashboard_claim_ok = dashboard_claim_ok and str(core.settlement_checksum()) == hidden_checksum_before
				_toggle_dashboard()
				_select_settlement(first_settlement_id)
				_update_dashboard()
				dashboard_claim_ok = dashboard_claim_ok and bool(_settlement_by_id(claim_id).get("owned", false))
				print("DASHBOARD_CLAIM status=%s id=%d player=%d revision=%d->%d owned=%d second=rejected hidden=untouched checksum=%s" % [
					"ok" if dashboard_claim_ok else "failed",
					claim_id,
					claim_player_id,
					claim_revision,
					int(_selected_settlement().get("membership_revision", -1)),
					int(_selected_settlement().get("owner_id", -1)),
					claim_checksum_after,
				])

				# Shift+I / Shift+M / Shift+Delete: invite the next local
				# player, cycle the lowest non-owner role, cancel and stale-check
				# removal, then remove. No bridge mutation on rejects.
				dashboard_members_ok = _select_settlement(claim_id)
				var members_revision := int(_selected_settlement().get("membership_revision", -1))
				var invite_result: Dictionary = _invite_selected_member()
				var invited_id := int(invite_result.get("player", -1))
				dashboard_members_ok = dashboard_members_ok and bool(invite_result.get("ok", false))
				dashboard_members_ok = dashboard_members_ok and invited_id > 0
				dashboard_members_ok = dashboard_members_ok and int(invite_result.get("revision_before", -1)) == members_revision
				dashboard_members_ok = dashboard_members_ok and int(invite_result.get("revision_after", -1)) == members_revision + 1
				dashboard_members_ok = dashboard_members_ok and _settlement_member_ids(_selected_settlement()).has(invited_id)
				var role_one: Dictionary = _cycle_selected_member_role()
				dashboard_members_ok = dashboard_members_ok and bool(role_one.get("ok", false))
				dashboard_members_ok = dashboard_members_ok and str(role_one.get("role", "")) == "builder"
				var role_two: Dictionary = _cycle_selected_member_role()
				dashboard_members_ok = dashboard_members_ok and bool(role_two.get("ok", false))
				dashboard_members_ok = dashboard_members_ok and str(role_two.get("role", "")) == "manager"
				var members_after_roles := int(_selected_settlement().get("membership_revision", -1))
				var members_checksum := str(core.settlement_checksum())
				_set_modal("", false)
				var remove_arm: Dictionary = _remove_selected_member()
				dashboard_members_ok = dashboard_members_ok and bool(remove_arm.get("armed", false))
				dashboard_members_ok = dashboard_members_ok and settlement_remove_armed_id == claim_id
				_settlement_remove_disarm()
				dashboard_members_ok = dashboard_members_ok and settlement_remove_armed_id == -1
				dashboard_members_ok = dashboard_members_ok and str(core.settlement_checksum()) == members_checksum
				# Two-press stale removal: the first press arms, the second
				# uses the old revision and must reject without mutation.
				_remove_selected_member(members_after_roles - 1)
				var stale_remove: Dictionary = _remove_selected_member(members_after_roles - 1)
				dashboard_members_ok = dashboard_members_ok and not bool(stale_remove.get("ok", true))
				dashboard_members_ok = dashboard_members_ok and str(stale_remove.get("error_code", "")) == "settlement.revision_conflict"
				dashboard_members_ok = dashboard_members_ok and str(core.settlement_checksum()) == members_checksum
				_settlement_remove_disarm()
				_set_modal("", false)
				_remove_selected_member()
				var remove_result: Dictionary = _remove_selected_member()
				dashboard_members_ok = dashboard_members_ok and bool(remove_result.get("ok", false))
				dashboard_members_ok = dashboard_members_ok and int(remove_result.get("player", -1)) == invited_id
				dashboard_members_ok = dashboard_members_ok and int(_selected_settlement().get("membership_revision", -1)) == members_after_roles + 1
				dashboard_members_ok = dashboard_members_ok and _lowest_non_owner_member_id(_selected_settlement()) <= 0
				dashboard_members_ok = dashboard_members_ok and int(_selected_settlement().get("owner_id", -1)) == claim_player_id
				var members_checksum_after := str(core.settlement_checksum())
				dashboard_members_ok = dashboard_members_ok and members_checksum_after != members_checksum
				print("DASHBOARD_MEMBERS status=%s id=%d player=%d role=manager remove=%d revision=%d->%d checksum=%s" % [
					"ok" if dashboard_members_ok else "failed",
					claim_id,
					invited_id,
					invited_id,
					members_revision,
					int(_selected_settlement().get("membership_revision", -1)),
					members_checksum_after,
				])

				# Shift+Y: transfer the claimed record to a deterministic local
				# recipient, then back. The old owner remains as Manager; stale
				# revisions and unowned records are rejected without drift.
				var transfer_builder: Dictionary = core.players_register("Builder")
				var builder_id := int(transfer_builder.get("player", {}).get("id", -1))
				dashboard_transfer_ok = bool(transfer_builder.get("ok", false)) and builder_id > 0
				dashboard_transfer_ok = dashboard_transfer_ok and _select_settlement(claim_id)
				var transfer_before := _selected_settlement()
				var transfer_revision := int(transfer_before.get("membership_revision", -1))
				_set_modal("", false)
				var transfer_result: Dictionary = _transfer_selected_settlement()
				var transfer_after := _selected_settlement()
				dashboard_transfer_ok = dashboard_transfer_ok and bool(transfer_result.get("ok", false))
				dashboard_transfer_ok = dashboard_transfer_ok and int(transfer_result.get("from", -1)) == claim_player_id
				dashboard_transfer_ok = dashboard_transfer_ok and int(transfer_result.get("to", -1)) == builder_id
				dashboard_transfer_ok = dashboard_transfer_ok and int(transfer_after.get("owner_id", -1)) == builder_id
				dashboard_transfer_ok = dashboard_transfer_ok and int(transfer_after.get("membership_revision", -1)) == transfer_revision + 1
				dashboard_transfer_ok = dashboard_transfer_ok and selected_settlement_id == claim_id
				dashboard_transfer_ok = dashboard_transfer_ok and modal_label.text == i18n.t(
					"base.ui.dashboard.settlement_transfer.success",
					{
						"id": i18n.format_int(claim_id),
						"from": i18n.format_int(claim_player_id),
						"to": i18n.format_int(builder_id),
						"revision": i18n.format_int(transfer_revision + 1),
					}
				)
				var old_owner_member := false
				for member in transfer_after.get("members", []):
					if int(member.get("player", -1)) == claim_player_id and str(member.get("role", "")) == "manager":
						old_owner_member = true
				dashboard_transfer_ok = dashboard_transfer_ok and old_owner_member
				var transfer_checksum := str(core.settlement_checksum())
				# The real Shift+Y path transfers back to the lowest other id.
				_set_modal("", false)
				_smoke_press_key(KEY_Y, true)
				var transfer_back := _selected_settlement()
				dashboard_transfer_ok = dashboard_transfer_ok and int(transfer_back.get("owner_id", -1)) == claim_player_id
				dashboard_transfer_ok = dashboard_transfer_ok and int(transfer_back.get("membership_revision", -1)) == transfer_revision + 2
				dashboard_transfer_ok = dashboard_transfer_ok and modal_label.text == i18n.t(
					"base.ui.dashboard.settlement_transfer.success",
					{
						"id": i18n.format_int(claim_id),
						"from": i18n.format_int(builder_id),
						"to": i18n.format_int(claim_player_id),
						"revision": i18n.format_int(transfer_revision + 2),
					}
				)
				# Local bridge names resolve in membership rows; an unknown id
				# keeps the numeric fallback. Run this after transfer so the
				# recipient selection above is unchanged.
				var named_builder: Dictionary = core.players_register("Builder")
				var named_builder_id := int(named_builder.get("player", {}).get("id", -1))
				var named_line: String = _settlement_membership_line({
					"id": 9000,
					"name": "Named Fixture",
					"owned": true,
					"owner_id": named_builder_id,
					"membership_revision": 1,
					"tax_rate": 0,
					"members": [
						{"player": named_builder_id, "role": "manager", "permissions": 15},
						{"player": 9001, "role": "member", "permissions": 0},
					],
				})
				var member_names_ok := bool(named_builder.get("ok", false)) and named_builder_id > 0
				member_names_ok = member_names_ok and named_line.contains("Owner #%d Builder" % named_builder_id)
				member_names_ok = member_names_ok and named_line.contains("#%d Builder · manager · build, manage, tax, members" % named_builder_id)
				member_names_ok = member_names_ok and named_line.contains("#9,001 member · no permissions")
				dashboard_members_ok = dashboard_members_ok and member_names_ok
				print("DASHBOARD_MEMBER_NAMES status=%s named=Builder fallback=#9001" % [
					"ok" if member_names_ok else "failed",
				])

				# The detail block caps at 8 member rows plus one overflow
				# count; the full roster stays in the settlement editor.
				var cap_members: Array = []
				for cap_index in range(10):
					cap_members.append({"player": 9100 + cap_index, "role": "member", "permissions": 0})
				var cap_overflow: String = i18n.t("base.ui.dashboard.body.settlement_members_more", {
					"count": i18n.format_int(2),
				})
				var cap_lines: Array[String] = _settlement_member_lines({
					"owned": true,
					"owner_id": named_builder_id,
					"members": cap_members,
				})
				dashboard_member_cap_ok = cap_lines.size() == SETTLEMENT_MEMBER_DISPLAY_CAP + 1
				dashboard_member_cap_ok = dashboard_member_cap_ok and cap_lines[0] == _settlement_member_row(cap_members[0])
				dashboard_member_cap_ok = dashboard_member_cap_ok and cap_lines[7] == _settlement_member_row(cap_members[7])
				dashboard_member_cap_ok = dashboard_member_cap_ok and cap_lines[8] == cap_overflow
				dashboard_member_cap_ok = dashboard_member_cap_ok and cap_overflow.contains("+2")
				var short_member := {"player": 9200, "role": "builder", "permissions": 1}
				var short_lines: Array[String] = _settlement_member_lines({
					"owned": true,
					"owner_id": named_builder_id,
					"members": [short_member],
				})
				dashboard_member_cap_ok = dashboard_member_cap_ok and short_lines.size() == 1
				dashboard_member_cap_ok = dashboard_member_cap_ok and short_lines[0] == _settlement_member_row(short_member)
				dashboard_member_cap_ok = dashboard_member_cap_ok and not short_lines.has(cap_overflow)
				var unowned_lines: Array[String] = _settlement_member_lines({
					"owned": false,
					"members": cap_members,
				})
				dashboard_member_cap_ok = dashboard_member_cap_ok and unowned_lines.is_empty()
				print("DASHBOARD_MEMBER_CAP status=%s rows=8 overflow=+2 short=ok unowned=ok" % [
					"ok" if dashboard_member_cap_ok else "failed",
				])

				# Shift+R: open the overlay through the real input handler,
				# rename the owned record, and assert the revision bump and
				# checksum change. Empty, unchanged, and stale names reject
				# without touching the store; Esc closes only the overlay.
				dashboard_rename_ok = _select_settlement(claim_id)
				var rename_before := _selected_settlement()
				var rename_id := int(rename_before.get("id", -1))
				var rename_revision := int(rename_before.get("membership_revision", -1))
				var rename_checksum_before := str(core.settlement_checksum())
				_set_modal("", false)
				_smoke_press_key(KEY_R, true)
				dashboard_rename_ok = dashboard_rename_ok and settlement_rename_visible
				dashboard_rename_ok = dashboard_rename_ok and settlement_rename_panel.visible
				dashboard_rename_ok = dashboard_rename_ok and settlement_rename_input.text == "Smoke Claim"
				dashboard_rename_ok = dashboard_rename_ok and settlement_rename_title.text == i18n.t(
					"base.ui.dashboard.settlement_rename.title", {"name": "Smoke Claim"}
				)
				settlement_rename_input.text = "Riverside"
				var rename_result: Dictionary = _commit_settlement_rename()
				var renamed := _selected_settlement()
				var rename_checksum_after := str(core.settlement_checksum())
				dashboard_rename_ok = dashboard_rename_ok and bool(rename_result.get("ok", false))
				dashboard_rename_ok = dashboard_rename_ok and int(rename_result.get("id", -1)) == rename_id
				dashboard_rename_ok = dashboard_rename_ok and int(rename_result.get("revision_after", -1)) == rename_revision + 1
				dashboard_rename_ok = dashboard_rename_ok and str(renamed.get("name", "")) == "Riverside"
				dashboard_rename_ok = dashboard_rename_ok and int(renamed.get("membership_revision", -1)) == rename_revision + 1
				dashboard_rename_ok = dashboard_rename_ok and rename_checksum_after != rename_checksum_before
				dashboard_rename_ok = dashboard_rename_ok and not settlement_rename_visible
				dashboard_rename_ok = dashboard_rename_ok and selected_settlement_id == rename_id
				dashboard_rename_ok = dashboard_rename_ok and dashboard_text.text.contains("Riverside")
				dashboard_rename_ok = dashboard_rename_ok and modal_label.text == i18n.t(
					"base.ui.dashboard.settlement_rename.success",
					{
						"id": i18n.format_int(rename_id),
						"revision": i18n.format_int(rename_revision + 1),
						"checksum": rename_checksum_after,
					}
				)
				# Empty name: localized local rejection, overlay stays open,
				# and no bridge call or checksum drift. Shift+N must not clear
				# settlements while the overlay owns the keyboard.
				_smoke_press_key(KEY_R, true)
				settlement_rename_input.text = "   "
				_set_modal("", false)
				var empty_rename: Dictionary = _commit_settlement_rename()
				dashboard_rename_ok = dashboard_rename_ok and not bool(empty_rename.get("ok", true))
				dashboard_rename_ok = dashboard_rename_ok and str(empty_rename.get("error_code", "")) == "settlement.name_empty"
				dashboard_rename_ok = dashboard_rename_ok and settlement_rename_visible
				dashboard_rename_ok = dashboard_rename_ok and modal_label.text == i18n.t("base.ui.dashboard.settlement_rename.empty")
				var rename_count_before := int(core.settlement_count())
				_smoke_press_key(KEY_N, true)
				dashboard_rename_ok = dashboard_rename_ok and settlement_rename_visible
				dashboard_rename_ok = dashboard_rename_ok and int(core.settlement_count()) == rename_count_before
				dashboard_rename_ok = dashboard_rename_ok and str(core.settlement_checksum()) == rename_checksum_after
				# Unchanged name: second local rejection, no bridge call.
				settlement_rename_input.text = "Riverside"
				_set_modal("", false)
				var unchanged_rename: Dictionary = _commit_settlement_rename()
				dashboard_rename_ok = dashboard_rename_ok and not bool(unchanged_rename.get("ok", true))
				dashboard_rename_ok = dashboard_rename_ok and str(unchanged_rename.get("error_code", "")) == "settlement.name_unchanged"
				dashboard_rename_ok = dashboard_rename_ok and settlement_rename_visible
				dashboard_rename_ok = dashboard_rename_ok and modal_label.text == i18n.t("base.ui.dashboard.settlement_rename.unchanged")
				dashboard_rename_ok = dashboard_rename_ok and str(core.settlement_checksum()) == rename_checksum_after
				# Stale revision: the helper sends the pre-rename revision, the
				# bridge rejects with revision_conflict, and nothing mutates.
				settlement_rename_input.text = "Stale Riverside"
				_set_modal("", false)
				var stale_rename: Dictionary = _commit_settlement_rename(rename_revision)
				dashboard_rename_ok = dashboard_rename_ok and not bool(stale_rename.get("ok", true))
				dashboard_rename_ok = dashboard_rename_ok and str(stale_rename.get("error_code", "")) == "settlement.revision_conflict"
				dashboard_rename_ok = dashboard_rename_ok and settlement_rename_visible
				dashboard_rename_ok = dashboard_rename_ok and modal_label.text == i18n.t(
					"base.ui.dashboard.settlement_rename.rejected",
					{
						"code": "settlement.revision_conflict",
						"message": str(stale_rename.get("error", "")),
					}
				)
				dashboard_rename_ok = dashboard_rename_ok and str(_selected_settlement().get("name", "")) == "Riverside"
				dashboard_rename_ok = dashboard_rename_ok and int(_selected_settlement().get("membership_revision", -1)) == rename_revision + 1
				dashboard_rename_ok = dashboard_rename_ok and str(core.settlement_checksum()) == rename_checksum_after
				# Esc cancels the overlay before the dashboard-close branch.
				_smoke_press_key(KEY_ESCAPE)
				dashboard_rename_ok = dashboard_rename_ok and not settlement_rename_visible
				dashboard_rename_ok = dashboard_rename_ok and not settlement_rename_panel.visible
				dashboard_rename_ok = dashboard_rename_ok and dashboard_visible
				dashboard_rename_ok = dashboard_rename_ok and dashboard_panel.visible
				print("DASHBOARD_RENAME_SMOKE status=%s id=%d revision=%d->%d empty=rejected unchanged=rejected stale=rejected esc=ok checksum=%s" % [
					"ok" if dashboard_rename_ok else "failed",
					rename_id,
					rename_revision,
					rename_revision + 1,
					rename_checksum_after,
				])
				# A stale direct bridge call must not mutate the store.
				var transfer_repeat_checksum := str(core.settlement_checksum())
				var stale_transfer: Dictionary = core.settlement_transfer(
					claim_id, builder_id, transfer_revision
				)
				dashboard_transfer_ok = dashboard_transfer_ok and not bool(stale_transfer.get("ok", true))
				dashboard_transfer_ok = dashboard_transfer_ok and str(stale_transfer.get("error_code", "")) == "settlement.revision_conflict"
				dashboard_transfer_ok = dashboard_transfer_ok and str(core.settlement_checksum()) == transfer_repeat_checksum
				# Unowned selection: localized rejection, no bridge mutation.
				dashboard_transfer_ok = dashboard_transfer_ok and _select_settlement(hidden_id)
				var transfer_unowned_checksum := str(core.settlement_checksum())
				_set_modal("", false)
				var unowned_transfer: Dictionary = _transfer_selected_settlement()
				dashboard_transfer_ok = dashboard_transfer_ok and not bool(unowned_transfer.get("ok", true))
				dashboard_transfer_ok = dashboard_transfer_ok and str(unowned_transfer.get("error_code", "")) == "settlement.unowned"
				dashboard_transfer_ok = dashboard_transfer_ok and modal_label.text == i18n.t(
					"base.ui.dashboard.settlement_transfer.unowned",
					{"id": i18n.format_int(hidden_id)}
				)
				dashboard_transfer_ok = dashboard_transfer_ok and str(core.settlement_checksum()) == transfer_unowned_checksum
				print("DASHBOARD_TRANSFER status=%s id=%d from=%d to=%d revision=%d->%d back=%d stale=rejected unowned=rejected checksum=%s" % [
					"ok" if dashboard_transfer_ok else "failed",
					claim_id,
					claim_player_id,
					builder_id,
					transfer_revision,
					int(transfer_after.get("membership_revision", -1)),
					int(transfer_back.get("membership_revision", -1)),
					transfer_checksum,
				])
				# Shift+X: arm, cancel with another key, re-arm, release, then
				# reject the now-unowned selection without drift.
				dashboard_release_ok = _select_settlement(claim_id)
				var release_before := _selected_settlement()
				var release_revision := int(release_before.get("membership_revision", -1))
				var release_owner := int(release_before.get("owner_id", -1))
				var release_checksum_before := str(core.settlement_checksum())
				_set_modal("", false)
				var release_arm: Dictionary = _release_selected_settlement()
				dashboard_release_ok = dashboard_release_ok and not bool(release_arm.get("ok", true))
				dashboard_release_ok = dashboard_release_ok and bool(release_arm.get("armed", false))
				dashboard_release_ok = dashboard_release_ok and settlement_release_armed_id == claim_id
				dashboard_release_ok = dashboard_release_ok and modal_label.text == i18n.t(
					"base.ui.dashboard.settlement_release.armed",
					{"id": i18n.format_int(claim_id)}
				)
				dashboard_release_ok = dashboard_release_ok and str(core.settlement_checksum()) == release_checksum_before
				_smoke_press_key(KEY_R, false)
				dashboard_release_ok = dashboard_release_ok and settlement_release_armed_id == -1
				dashboard_release_ok = dashboard_release_ok and str(core.settlement_checksum()) == release_checksum_before
				_set_modal("", false)
				_smoke_press_key(KEY_X, true)
				dashboard_release_ok = dashboard_release_ok and settlement_release_armed_id == claim_id
				_smoke_press_key(KEY_X, true)
				var released := _selected_settlement()
				var release_checksum_after := str(core.settlement_checksum())
				var release_revision_after := int(released.get("membership_revision", -1))
				dashboard_release_ok = dashboard_release_ok and not bool(released.get("owned", true))
				dashboard_release_ok = dashboard_release_ok and selected_settlement_id == claim_id
				dashboard_release_ok = dashboard_release_ok and release_revision_after == release_revision + 1
				dashboard_release_ok = dashboard_release_ok and release_checksum_after != release_checksum_before
				dashboard_release_ok = dashboard_release_ok and modal_label.text == i18n.t(
					"base.ui.dashboard.settlement_release.success",
					{
						"id": i18n.format_int(claim_id),
						"revision": i18n.format_int(release_revision_after),
					}
				)
				_set_modal("", false)
				_smoke_press_key(KEY_X, true)
				dashboard_release_ok = dashboard_release_ok and modal_label.text == i18n.t(
					"base.ui.dashboard.settlement_release.unowned",
					{"id": i18n.format_int(claim_id)}
				)
				dashboard_release_ok = dashboard_release_ok and not bool(_selected_settlement().get("owned", true))
				dashboard_release_ok = dashboard_release_ok and str(core.settlement_checksum()) == release_checksum_after
				print("DASHBOARD_RELEASE status=%s id=%d owner_before=%d revision=%d->%d second=rejected unowned=rejected checksum=%s" % [
					"ok" if dashboard_release_ok else "failed",
					claim_id,
					release_owner,
					release_revision,
					release_revision_after,
					release_checksum_after,
				])
				_select_settlement(first_settlement_id)
				_update_dashboard()
				_toggle_dashboard()
				dashboard_ok = dashboard_ok and not dashboard_panel.visible
				var heatmap_checksum := ""
				heatmap_ui_ok = not heatmap_visible
				heatmap_ui_ok = heatmap_ui_ok and heatmap_root != null and heatmap_root.name == "DistrictHeatmap"
				heatmap_ui_ok = heatmap_ui_ok and heatmap_root.get_child_count() == 0
				heatmap_ui_ok = heatmap_ui_ok and status_label.text.contains(i18n.t("base.ui.heatmap.status", {
					"state": i18n.t("base.ui.heatmap.off"),
					"cells": i18n.format_int(0),
					"peak": i18n.format_int(0),
				}))
				heatmap_ui_ok = heatmap_ui_ok and _toggle_heatmap()
				var heatmap_state: Dictionary = heatmap_last_state
				heatmap_ui_ok = heatmap_ui_ok and bool(heatmap_state.get("ok", false))
				var heatmap_cols := int(heatmap_state.get("cols", 0))
				var heatmap_rows := int(heatmap_state.get("rows", 0))
				heatmap_ui_ok = heatmap_ui_ok and heatmap_cols == 32 and heatmap_rows == 32
				heatmap_ui_ok = heatmap_ui_ok and absf(float(heatmap_state.get("radius_m", 0.0)) - HEATMAP_RADIUS_M) < 0.001
				heatmap_ui_ok = heatmap_ui_ok and absf(float(heatmap_state.get("cell_m", 0.0)) - HEATMAP_CELL_M) < 0.001
				var heatmap_cell_list: Array = heatmap_state.get("cells", [])
				heatmap_ui_ok = heatmap_ui_ok and heatmap_cell_list.size() == heatmap_cols * heatmap_rows
				heatmap_ui_ok = heatmap_ui_ok and heatmap_cell_list.size() <= HEATMAP_MAX_CELLS
				var heatmap_nonzero := 0
				var heatmap_expected_peak := 0.0
				for heatmap_cell in heatmap_cell_list:
					var heatmap_population := float(int(heatmap_cell.get("population", 0)))
					if heatmap_population > 0.0:
						heatmap_nonzero += 1
						heatmap_expected_peak = maxf(heatmap_expected_peak, heatmap_population)
				heatmap_ui_ok = heatmap_ui_ok and heatmap_nonzero == heatmap_cells
				heatmap_ui_ok = heatmap_ui_ok and is_equal_approx(heatmap_expected_peak, heatmap_peak)
				heatmap_ui_ok = heatmap_ui_ok and heatmap_root.get_child_count() == 1
				var heatmap_pool: MultiMeshInstance3D = heatmap_multimesh_instance
				heatmap_ui_ok = heatmap_ui_ok and heatmap_pool != null and is_instance_valid(heatmap_pool)
				heatmap_ui_ok = heatmap_ui_ok and heatmap_pool.get_parent() == heatmap_root
				heatmap_ui_ok = heatmap_ui_ok and heatmap_multimesh != null
				heatmap_ui_ok = heatmap_ui_ok and heatmap_multimesh.visible_instance_count == heatmap_nonzero
				heatmap_ui_ok = heatmap_ui_ok and heatmap_multimesh.instance_count <= HEATMAP_MAX_CELLS
				heatmap_ui_ok = heatmap_ui_ok and heatmap_multimesh.instance_count >= heatmap_nonzero
				heatmap_ui_ok = heatmap_ui_ok and heatmap_multimesh.use_colors
				heatmap_checksum = str(heatmap_state.get("checksum", ""))
				heatmap_ui_ok = heatmap_ui_ok and heatmap_checksum.length() == 16
				print("HEATMAP_UI cells=%d instances=%d peak=%.3f checksum=%s" % [
					heatmap_nonzero,
					heatmap_multimesh.visible_instance_count if heatmap_multimesh != null else -1,
					heatmap_peak,
					heatmap_checksum,
				])
				var heatmap_center: PackedFloat32Array = heatmap_state.get("center", PackedFloat32Array())
				heatmap_ui_ok = heatmap_ui_ok and heatmap_center.size() == 2
				if heatmap_center.size() == 2:
					var heatmap_repeat: Dictionary = core.district_heatmap(
						SEED, heatmap_center[0], heatmap_center[1], HEATMAP_RADIUS_M, HEATMAP_CELL_M
					)
					heatmap_ui_ok = heatmap_ui_ok and bool(heatmap_repeat.get("ok", false))
					heatmap_ui_ok = heatmap_ui_ok and str(heatmap_repeat.get("checksum", "")) == heatmap_checksum
				else:
					heatmap_ui_ok = false
				# An explicit settlement selection moves the F7 query centre;
				# clearing it restores the camera-centred checksum pin.
				var camera_heatmap_checksum := str(heatmap_last_state.get("checksum", ""))
				# Camera-centred fixture pin. It depends only on the fixture
				# placements and the fixed 512 m / 32 m query, so a change here
				# means the fixture or the query drifted.
				heatmap_ui_ok = heatmap_ui_ok and camera_heatmap_checksum == "3cba652232a478a0"
				settlement_select_ok = settlement_select_ok and _select_settlement(second_settlement_id)
				var settlement_heatmap_center: PackedFloat32Array = heatmap_last_state.get("center", PackedFloat32Array())
				heatmap_ui_ok = heatmap_ui_ok and bool(heatmap_last_state.get("ok", false))
				heatmap_ui_ok = heatmap_ui_ok and settlement_heatmap_center.size() == 2
				if settlement_heatmap_center.size() == 2:
					heatmap_ui_ok = heatmap_ui_ok and absf(settlement_heatmap_center[0] - second_settlement_center.x) < 0.001
					heatmap_ui_ok = heatmap_ui_ok and absf(settlement_heatmap_center[1] - second_settlement_center.y) < 0.001
				var settlement_heatmap_checksum := str(heatmap_last_state.get("checksum", ""))
				heatmap_ui_ok = heatmap_ui_ok and settlement_heatmap_checksum.length() == 16
				heatmap_ui_ok = heatmap_ui_ok and settlement_heatmap_checksum != camera_heatmap_checksum
				settlement_select_ok = settlement_select_ok and _select_settlement(-1)
				heatmap_ui_ok = heatmap_ui_ok and str(heatmap_last_state.get("checksum", "")) == camera_heatmap_checksum
				heatmap_ui_ok = heatmap_ui_ok and status_label.text.contains(i18n.t("base.ui.heatmap.legend", {
					"metric": i18n.t("base.ui.heatmap.metric.population"),
				}))
				if heatmap_nonzero > 0:
					heatmap_ui_ok = heatmap_ui_ok and not status_label.text.contains(i18n.t("base.ui.heatmap.empty"))
				else:
					# The fixture may have too few placements for a populated
					# cell; keep the grid/instance contract and show the empty
					# legend instead of requiring residents.
					heatmap_ui_ok = heatmap_ui_ok and status_label.text.contains(i18n.t("base.ui.heatmap.empty"))
				heatmap_ui_ok = heatmap_ui_ok and status_label.text.contains(i18n.t("base.ui.heatmap.status", {
					"state": i18n.t("base.ui.heatmap.on"),
					"cells": i18n.format_int(heatmap_nonzero),
					"peak": _heatmap_peak_text(),
				}))
				heatmap_ui_ok = heatmap_ui_ok and hud.text.contains("F7 heatmap")
				# Heatmap modes: F7 opens on population, Shift+F7 cycles
				# jobs -> happiness -> congestion -> population. Each mode redraws
				# through the same bounded pool, the metric line names the active
				# metric, and the colour/peak contract is recomputed from the
				# bridge payload rather than trusting the renderer.
				heatmap_modes_ok = heatmap_metric == "population"
				heatmap_modes_ok = heatmap_modes_ok and status_label.text.contains(i18n.t("base.ui.heatmap.metric_line", {
					"metric": i18n.t("base.ui.heatmap.metric.population"),
					"peak": _heatmap_peak_text(),
				}))
				heatmap_modes_ok = heatmap_modes_ok and status_label.text.contains("Shift+F7")
				var heatmap_mode_keys: Array[String] = [heatmap_rebuild_key]
				var heatmap_mode_peaks: Array[float] = [heatmap_peak]
				var heatmap_mode_colors: Array[Color] = []
				for heatmap_mode in ["jobs", "happiness"]:
					var heatmap_previous_key := heatmap_rebuild_key
					var heatmap_cycled: String = _cycle_heatmap_metric()
					var heatmap_cycle_ok: bool = heatmap_cycled == heatmap_mode
					var heatmap_metric_ok: bool = heatmap_metric == heatmap_mode
					var heatmap_key_ok: bool = heatmap_rebuild_key != heatmap_previous_key \
						and heatmap_rebuild_key.begins_with(heatmap_mode + "|")
					var heatmap_mode_nonzero := 0
					var heatmap_mode_peak := 0.0
					for heatmap_cell in heatmap_cell_list:
						var heatmap_value := _heatmap_metric_value(heatmap_cell)
						if heatmap_value > 0.0:
							heatmap_mode_nonzero += 1
							heatmap_mode_peak = maxf(heatmap_mode_peak, heatmap_value)
					var heatmap_peak_ok: bool = is_finite(heatmap_peak) and heatmap_peak >= 0.0 \
						and is_equal_approx(heatmap_mode_peak, heatmap_peak)
					var heatmap_mode_instances := heatmap_multimesh.visible_instance_count if heatmap_multimesh != null else -1
					var heatmap_instances_ok: bool = heatmap_mode_instances == heatmap_mode_nonzero \
						and heatmap_mode_instances <= HEATMAP_MAX_CELLS
					var heatmap_mode_label: String = str(i18n.t(HEATMAP_METRIC_KEYS.get(heatmap_mode, "base.ui.heatmap.metric.population")))
					var heatmap_label_ok: bool = status_label.text.contains(i18n.t("base.ui.heatmap.metric_line", {
						"metric": heatmap_mode_label,
						"peak": _heatmap_peak_text(),
					}))
					heatmap_label_ok = heatmap_label_ok and not status_label.text.contains("!base.ui.")
					# Colour determinism: recompute the first rendered cell's
					# value/peak ratio from the bridge payload and the active
					# metric. Headless MultiMesh colour readback returns defaults,
					# so the contract is the deterministic colour helper input.
					var heatmap_color_ok: bool = true
					var heatmap_expected_color := Color.TRANSPARENT
					if heatmap_mode_instances > 0:
						var heatmap_first_value := -1.0
						for heatmap_cell in heatmap_cell_list:
							var heatmap_value := _heatmap_metric_value(heatmap_cell)
							if heatmap_value <= 0.0:
								continue
							var heatmap_x := float(heatmap_cell.get("x", 0.0))
							var heatmap_z := float(heatmap_cell.get("z", 0.0))
							if _heatmap_ground_at(heatmap_x, heatmap_z) >= 0.0:
								heatmap_first_value = heatmap_value
								break
						heatmap_color_ok = heatmap_first_value > 0.0
						if heatmap_color_ok:
							heatmap_expected_color = _heatmap_color(heatmap_first_value / heatmap_peak)
							heatmap_color_ok = heatmap_expected_color.a > 0.0
					heatmap_mode_colors.append(heatmap_expected_color)
					heatmap_mode_peaks.append(heatmap_peak)
					heatmap_modes_ok = heatmap_modes_ok and heatmap_cycle_ok and heatmap_metric_ok \
						and heatmap_key_ok and heatmap_mode_nonzero == heatmap_cells \
						and heatmap_peak_ok and heatmap_instances_ok and heatmap_label_ok \
						and heatmap_color_ok and (heatmap_mode_instances > 0 or heatmap_mode_nonzero == 0)
					heatmap_mode_keys.append(heatmap_rebuild_key)
					print("HEATMAP_MODE metric=%s cells=%d instances=%d peak=%.3f key=%s cycle=%s key_ok=%s peak_ok=%s label_ok=%s color=%s" % [
						heatmap_mode,
						heatmap_mode_nonzero,
						heatmap_mode_instances,
						heatmap_peak,
						heatmap_rebuild_key,
						heatmap_cycle_ok,
						heatmap_key_ok,
						heatmap_peak_ok,
						heatmap_label_ok,
						heatmap_expected_color,
					])
				heatmap_modes_ok = heatmap_modes_ok and heatmap_mode_keys[0] != heatmap_mode_keys[1]
				heatmap_modes_ok = heatmap_modes_ok and heatmap_mode_keys[1] != heatmap_mode_keys[2]
				heatmap_modes_ok = heatmap_modes_ok and heatmap_mode_keys[0] != heatmap_mode_keys[2]
				# The 0..1 happiness scale must stay bounded, and the colour ramp
				# must produce distinct low/high values deterministically.
				heatmap_modes_ok = heatmap_modes_ok and heatmap_mode_peaks.size() == 3 \
					and heatmap_mode_peaks[2] >= 0.0 and heatmap_mode_peaks[2] <= 1.0
				heatmap_modes_ok = heatmap_modes_ok and _heatmap_color(0.0) != _heatmap_color(1.0)
				heatmap_modes_ok = heatmap_modes_ok and _heatmap_color(0.25) != _heatmap_color(0.75)
				if heatmap_cells > 0:
					heatmap_modes_ok = heatmap_modes_ok and heatmap_mode_colors.size() == 2 \
						and heatmap_mode_colors[0].a > 0.0 and heatmap_mode_colors[1].a > 0.0
				# Localized metric labels resolve in DE and EN.
				i18n.set_locale("de")
				_update_hud()
				heatmap_modes_ok = heatmap_modes_ok and status_label.text.contains("Kennzahl: Zufriedenheit")
				heatmap_modes_ok = heatmap_modes_ok and status_label.text.contains("Umschalt+F7")
				heatmap_modes_ok = heatmap_modes_ok and not status_label.text.contains("!base.ui.")
				i18n.set_locale("en")
				_update_hud()
				heatmap_modes_ok = heatmap_modes_ok and status_label.text.contains("Metric: Happiness")
				heatmap_modes_ok = heatmap_modes_ok and status_label.text.contains("Shift+F7")
				heatmap_modes_ok = heatmap_modes_ok and not status_label.text.contains("!base.ui.")
				# Colorblind-safe ramp contract: at least five ordered stops,
				# distinct endpoints and neighbours, alpha inside the
				# 0.62..0.74 readability window, and non-decreasing luminance
				# across 0..1. The legend names the active metric and spells
				# out Low/High in both locales, so the scale never depends on
				# hue alone.
				var heatmap_ramp_adjacent_ok := true
				for heatmap_ramp_index in range(HEATMAP_RAMP_STOPS.size() - 1):
					if HEATMAP_RAMP_STOPS[heatmap_ramp_index] == HEATMAP_RAMP_STOPS[heatmap_ramp_index + 1]:
						heatmap_ramp_adjacent_ok = false
				var heatmap_ramp_alpha_ok := true
				for heatmap_ramp_stop in HEATMAP_RAMP_STOPS:
					# Color stores float32, so 0.74 reads back a hair above
					# 0.74; keep a small tolerance on the documented window.
					heatmap_ramp_alpha_ok = heatmap_ramp_alpha_ok \
						and (heatmap_ramp_stop.a >= 0.62 - 0.0005 and heatmap_ramp_stop.a <= 0.74 + 0.0005)
				var heatmap_ramp_luminance_ok := true
				var heatmap_ramp_previous_luminance := -1.0
				for heatmap_ramp_sample in range(17):
					var heatmap_ramp_sample_luminance := _heatmap_ramp_luminance(
						_heatmap_color(float(heatmap_ramp_sample) / 16.0))
					if heatmap_ramp_sample_luminance < heatmap_ramp_previous_luminance:
						heatmap_ramp_luminance_ok = false
					heatmap_ramp_previous_luminance = heatmap_ramp_sample_luminance
				var heatmap_legend_en_ok: bool = status_label.text.contains("Low") \
					and status_label.text.contains("High") \
					and status_label.text.contains("Happiness")
				i18n.set_locale("de")
				_update_hud()
				var heatmap_legend_de_ok: bool = status_label.text.contains("Niedrig") \
					and status_label.text.contains("Hoch") \
					and status_label.text.contains("Zufriedenheit") \
					and not status_label.text.contains("!base.ui.")
				i18n.set_locale("en")
				_update_hud()
				var heatmap_ramp_ok: bool = HEATMAP_RAMP_STOPS.size() >= 5 \
					and heatmap_ramp_adjacent_ok and heatmap_ramp_alpha_ok \
					and heatmap_ramp_luminance_ok and heatmap_legend_en_ok \
					and heatmap_legend_de_ok \
					and _heatmap_color(0.0) != _heatmap_color(1.0)
				heatmap_modes_ok = heatmap_modes_ok and heatmap_ramp_ok
				print("HEATMAP_RAMP stops=%d low_high=%s adjacent=%s alpha=%s luminance=%s legend_en=%s legend_de=%s status=%s" % [
					HEATMAP_RAMP_STOPS.size(),
					"diff" if _heatmap_color(0.0) != _heatmap_color(1.0) else "same",
					"diff" if heatmap_ramp_adjacent_ok else "same",
					"ok" if heatmap_ramp_alpha_ok else "fail",
					"ok" if heatmap_ramp_luminance_ok else "fail",
					"ok" if heatmap_legend_en_ok else "fail",
					"ok" if heatmap_legend_de_ok else "fail",
					"ok" if heatmap_ramp_ok else "fail",
				])
				# Wrap through congestion back to population so the off-state
				# check stays the same numeric contract as the pre-modes smoke.
				var heatmap_congestion_wrap: String = _cycle_heatmap_metric()
				heatmap_modes_ok = heatmap_modes_ok and heatmap_congestion_wrap == "congestion"
				heatmap_modes_ok = heatmap_modes_ok and heatmap_metric == "congestion"
				var heatmap_wrapped: String = _cycle_heatmap_metric()
				heatmap_modes_ok = heatmap_modes_ok and heatmap_wrapped == "population"
				heatmap_modes_ok = heatmap_modes_ok and heatmap_metric == "population"
				i18n.set_locale("de")
				_update_hud()
				heatmap_ui_ok = heatmap_ui_ok and status_label.text.contains("Stadtteil-Heatmap: an")
				heatmap_ui_ok = heatmap_ui_ok and hud.text.contains("F7: Heatmap")
				i18n.set_locale("en")
				_update_hud()
				heatmap_ui_ok = heatmap_ui_ok and not _toggle_heatmap()
				heatmap_ui_ok = heatmap_ui_ok and heatmap_root.get_child_count() == 0
				heatmap_ui_ok = heatmap_ui_ok and heatmap_multimesh_instance == null
				heatmap_ui_ok = heatmap_ui_ok and heatmap_multimesh == null
				heatmap_ui_ok = heatmap_ui_ok and heatmap_ground.is_empty()
				heatmap_ui_ok = heatmap_ui_ok and heatmap_last_state.is_empty()
				heatmap_ui_ok = heatmap_ui_ok and heatmap_rebuild_key == ""
				heatmap_modes_ok = heatmap_modes_ok and heatmap_root.get_child_count() == 0
				heatmap_modes_ok = heatmap_modes_ok and heatmap_multimesh == null
				heatmap_modes_ok = heatmap_modes_ok and heatmap_ground.is_empty()
				heatmap_modes_ok = heatmap_modes_ok and heatmap_rebuild_key == ""
				heatmap_ui_ok = heatmap_ui_ok and status_label.text.contains(i18n.t("base.ui.heatmap.status", {
					"state": i18n.t("base.ui.heatmap.off"),
					"cells": i18n.format_int(0),
					"peak": _heatmap_peak_text(),
				}))
				i18n.set_locale("de")
				_update_dashboard()
				_update_hud()
				hud_i18n_ok = dashboard_title.text.contains("Stadt") and dashboard_text.text.contains("Bevölkerung")
				dashboard_body_i18n_ok = dashboard_text.text.contains("Bewohner")
				dashboard_body_i18n_ok = dashboard_body_i18n_ok and dashboard_text.text.contains("Arbeitsplätze")
				dashboard_body_i18n_ok = dashboard_body_i18n_ok and dashboard_text.text.contains("Zufriedenheit")
				dashboard_body_i18n_ok = dashboard_body_i18n_ok and not dashboard_text.text.contains("!base.ui.")
				district_ui_ok = district_ui_ok and dashboard_text.text.contains("Stadtteil")
				district_ui_ok = district_ui_ok and dashboard_text.text.contains("Im Umkreis von 256 m")
				district_ui_ok = district_ui_ok and _district_section({}).contains(i18n.t("base.ui.dashboard.body.district_unavailable"))
				district_ui_ok = district_ui_ok and not _district_section({}).contains("!base.ui.")
				advisor_i18n_ok = dashboard_text.text.contains("Haushaltsdefizit")
				advisor_i18n_ok = advisor_i18n_ok and i18n.advisor_title("city.unknown", "Fallback") == "Fallback"
				advisor_detail_i18n_ok = i18n.advisor_detail("city.budget_deficit", "Fallback", {"net": "-1"}).contains("verliert")
				i18n.set_locale("en")
				advisor_detail_i18n_ok = advisor_detail_i18n_ok and i18n.advisor_detail("city.budget_deficit", "Fallback", {"net": "-1"}).contains("losing")
				i18n.set_locale("de")
				hud_body_i18n_ok = hud.text.contains("Bürgermeistermodus")
				hud_body_i18n_ok = hud_body_i18n_ok and status_label.text.contains("Platzierungen:")
				hud_body_i18n_ok = hud_body_i18n_ok and not hud.text.contains("!base.ui.")
				hud_body_i18n_ok = hud_body_i18n_ok and not status_label.text.contains("!base.ui.")
				hud_status_i18n_ok = status_label.text.contains("Zeitalter:")
				hud_status_i18n_ok = hud_status_i18n_ok and status_label.text.contains("Forschung:")
				hud_status_i18n_ok = hud_status_i18n_ok and status_label.text.contains("Industrie:")
				_set_modal(i18n.t("base.ui.modal.crew", {"count": 4}), false)
				hud_status_i18n_ok = hud_status_i18n_ok and modal_label != null and modal_label.text.contains("Bautrupp")
				i18n.set_locale("en")
				_update_dashboard()
				_update_hud()
				hud_i18n_ok = hud_i18n_ok and dashboard_title.text.contains("City Dashboard") and dashboard_text.text.contains("Population")
				dashboard_body_i18n_ok = dashboard_body_i18n_ok and dashboard_text.text.contains("residents")
				dashboard_body_i18n_ok = dashboard_body_i18n_ok and dashboard_text.text.contains("jobs filled")
				dashboard_body_i18n_ok = dashboard_body_i18n_ok and dashboard_text.text.contains("happiness")
				dashboard_body_i18n_ok = dashboard_body_i18n_ok and not dashboard_text.text.contains("!base.ui.")
				district_ui_ok = district_ui_ok and dashboard_text.text.contains("District")
				district_ui_ok = district_ui_ok and dashboard_text.text.contains("Within 256 m of the camera target")
				advisor_i18n_ok = advisor_i18n_ok and dashboard_text.text.contains("The city is running a deficit")
				hud_body_i18n_ok = hud_body_i18n_ok and hud.text.contains("Mayor Mode")
				hud_body_i18n_ok = hud_body_i18n_ok and status_label.text.contains("Placements:")
				hud_body_i18n_ok = hud_body_i18n_ok and not hud.text.contains("!base.ui.")
				hud_body_i18n_ok = hud_body_i18n_ok and not status_label.text.contains("!base.ui.")
				hud_status_i18n_ok = hud_status_i18n_ok and status_label.text.contains("Age:")
				hud_status_i18n_ok = hud_status_i18n_ok and status_label.text.contains("Research:")
				hud_status_i18n_ok = hud_status_i18n_ok and status_label.text.contains("Industry:")
				_set_modal(i18n.t("base.ui.modal.crew", {"count": 4}), false)
				hud_status_i18n_ok = hud_status_i18n_ok and modal_label != null and modal_label.text.contains("Construction crew")
				_set_modal("", false)
				dashboard_ok = dashboard_ok and hud_i18n_ok
				var saved_selected := selected_id
				selected_id = -1
				i18n.set_locale("de")
				_cycle_industry()
				modal_i18n_ok = modal_label.text.contains("Zuerst ein Gebäude auswählen")
				i18n.set_locale("en")
				_cycle_industry()
				modal_i18n_ok = modal_i18n_ok and modal_label.text.contains("Select a building first")
				i18n.set_locale("de")
				number_i18n_ok = i18n.format_int(1000) == "1.000" and i18n.format_float(1234.5, 1) == "1.234,5"
				var expected_de: String = i18n.format_float(float(economy_after.get("balance", 0.0)), 0)
				_update_dashboard()
				number_i18n_ok = number_i18n_ok and dashboard_text.text.contains(expected_de)
				i18n.set_locale("en")
				number_i18n_ok = number_i18n_ok and i18n.format_int(1000) == "1,000" and i18n.format_float(1234.5, 1) == "1,234.5"
				var expected_en: String = i18n.format_float(float(economy_after.get("balance", 0.0)), 0)
				_update_dashboard()
				number_i18n_ok = number_i18n_ok and dashboard_text.text.contains(expected_en)
				number_i18n_ok = number_i18n_ok and expected_de != expected_en
				selected_id = saved_selected
				_set_modal("", false)
				var balance_before_loan := float(economy_after.get("balance", 0.0))
				var loan_state: Dictionary = core.economy_borrow(SEED, LOAN_AMOUNT)
				var tax_state: Dictionary = core.economy_set_taxes(SEED, 100.0, 8.0)
				var economy_recovered: Dictionary = core.economy_state()
				economy_ok = bool(loan_state.get("ok", false)) and bool(tax_state.get("ok", false))
				economy_ok = economy_ok and absf(
					float(economy_recovered.get("balance", 0.0)) - (balance_before_loan + LOAN_AMOUNT)
				) < 0.01
				economy_ok = economy_ok and float(economy_recovered.get("debt", 0.0)) > 49999.0
				economy_ok = economy_ok and float(economy_recovered.get("daily_net", 0.0)) > 0.0
				occupancy_after_ok = occupancy_after_ok and economy_ok
				var economy_balance := float(economy_recovered.get("balance", 0.0))
				var economy_net := float(economy_recovered.get("daily_net", 0.0))
				var economy_debt := float(economy_recovered.get("debt", 0.0))
				var research_generation: Dictionary = core.research_tick(SEED, 86400.0)
				var research_before: Dictionary = core.research_state(SEED)
				var research_checksum: String = str(core.research_checksum())
				var research_points := float(research_before.get("points", 0.0))
				research_ok = bool(research_generation.get("ok", false))
				research_ok = research_ok and float(research_generation.get("gained", 0.0)) > 8.0
				research_ok = research_ok and bool(research_before.get("ok", false))
				research_ok = research_ok and int(research_before.get("node_count", 0)) >= 14
				research_ok = research_ok and str(research_before.get("age", "")) == "wood"
				research_ok = research_ok and research_points > 50.0
				var timber_result: Dictionary = core.research_unlock(SEED, "construction.timber_frame")
				research_ok = research_ok and bool(timber_result.get("ok", false))
				research_ok = research_ok and int(timber_result.get("completed_count", 0)) == 1
				research_ok = research_ok and float(timber_result.get("points", 0.0)) < research_points
				var duplicate_result: Dictionary = core.research_unlock(SEED, "construction.timber_frame")
				research_ok = research_ok and not bool(duplicate_result.get("ok", true))
				research_ok = research_ok and str(duplicate_result.get("error_code", "")) == "already_unlocked"
				var locked_result: Dictionary = core.research_unlock(SEED, "construction.concrete")
				research_ok = research_ok and not bool(locked_result.get("ok", true))
				research_ok = research_ok and str(locked_result.get("error_code", "")) == "age_locked"
				research_checksum = str(core.research_checksum())
				var research_points_after := float(core.research_state(SEED).get("points", 0.0))
				occupancy_after_ok = occupancy_after_ok and research_ok
				var starter_catalog: Dictionary = core.starter_library(SEED)
				starter_ok = bool(starter_catalog.get("ok", false))
				starter_ok = starter_ok and str(starter_catalog.get("age", "")) == "wood"
				var starter_items: Array = starter_catalog.get("items", [])
				starter_ok = starter_ok and starter_items.size() >= 7
				var starter_available := 0
				for item in starter_items:
					if bool(item.get("available", false)):
						starter_available += 1
				starter_ok = starter_ok and starter_available >= 7
				var starter_bundle: Dictionary = core.starter_blueprint(SEED, "base:cottage")
				starter_ok = starter_ok and bool(starter_bundle.get("ok", false))
				var starter_path := str(starter_bundle.get("path", ""))
				starter_ok = starter_ok and starter_path != "" and FileAccess.file_exists(starter_path)
				var starter_info: Dictionary = core.world_blueprint_info(starter_path)
				starter_ok = starter_ok and bool(starter_info.get("ok", false))
				starter_ok = starter_ok and str(starter_info.get("id", "")) == "base:cottage"
				starter_ok = starter_ok and int(starter_info.get("resident_capacity", 0)) == 4
				var starter_structure: Dictionary = starter_info.get("structure", {})
				starter_ok = starter_ok and bool(starter_structure.get("present", false))
				var starter_mesh: ArrayMesh = core.build_blueprint_mesh(starter_path)
				starter_ok = starter_ok and starter_mesh.get_surface_count() > 0
				if occupancy_after_ok:
					var population_checksum: String = str(core.population_checksum())
					var economy_checksum: String = str(core.economy_checksum())
					var industry_checksum: String = str(core.industry_checksum())
					var industry_stock := float(core.industry_state().get("food", 0.0))
					var utility_checksum: String = str(core.utilities_checksum())
					var utility_state_before: Dictionary = core.utilities_state()
					var utility_water := float(utility_state_before.get("water_supply", 0.0))
					var utility_power := float(utility_state_before.get("power_supply", 0.0))
					var service_checksum: String = str(core.services_checksum())
					var service_state_before: Dictionary = core.services_state()
					var service_school := float(service_state_before.get("school_supply", 0.0))
					var service_research := float(service_state_before.get("research_per_day", 0.0))
					var populated := _save_world()
					core.population_clear()
					core.economy_clear()
					core.industry_clear()
					core.utilities_clear()
					core.services_clear()
					core.research_clear()
					var reloaded := _load_world()
					var city_persisted: Dictionary = core.city_summary()
					var households: Dictionary = core.population_state()
					occupancy_after_ok = populated and reloaded
					occupancy_after_ok = occupancy_after_ok and int(city_persisted.get("population", -1)) == 2
					occupancy_after_ok = occupancy_after_ok and int(city_persisted.get("vacancies", -1)) == 0
					occupancy_after_ok = occupancy_after_ok and absf(float(city_persisted.get("daily_wages", 0.0)) - 40.0) < 0.01
					occupancy_after_ok = occupancy_after_ok and absf(float(city_persisted.get("average_commute_m", -1.0))) < 0.001
					var household_list: Array = households.get("households", [])
					occupancy_after_ok = occupancy_after_ok and household_list.size() == 1
					if household_list.size() == 1:
						var saved_household: Dictionary = household_list[0]
						occupancy_after_ok = occupancy_after_ok and absf(float(saved_household.get("commute_m", -1.0))) < 0.001
						occupancy_after_ok = occupancy_after_ok and absf(float(saved_household.get("income_per_day", 0.0)) - 40.0) < 0.01
					occupancy_after_ok = occupancy_after_ok and str(core.population_checksum()) == population_checksum
					occupancy_after_ok = occupancy_after_ok and str(core.economy_checksum()) == economy_checksum
					var economy_persisted: Dictionary = core.economy_state()
					occupancy_after_ok = occupancy_after_ok and bool(economy_persisted.get("open", false))
					occupancy_after_ok = occupancy_after_ok and absf(float(economy_persisted.get("balance", 0.0)) - economy_balance) < 0.01
					occupancy_after_ok = occupancy_after_ok and absf(float(economy_persisted.get("daily_net", 0.0)) - economy_net) < 0.01
					occupancy_after_ok = occupancy_after_ok and absf(float(economy_persisted.get("debt", 0.0)) - economy_debt) < 0.01
					occupancy_after_ok = occupancy_after_ok and not bool(economy_persisted.get("bankrupt", true))
					var industry_persisted: Dictionary = core.industry_state()
					occupancy_after_ok = occupancy_after_ok and bool(industry_persisted.get("open", false))
					occupancy_after_ok = occupancy_after_ok and int(industry_persisted.get("site_count", -1)) == 1
					occupancy_after_ok = occupancy_after_ok and absf(float(industry_persisted.get("food", 0.0)) - industry_stock) < 0.01
					occupancy_after_ok = occupancy_after_ok and str(core.industry_checksum()) == industry_checksum
					occupancy_after_ok = occupancy_after_ok and industry_nodes.size() == 1
					var utility_persisted: Dictionary = core.utilities_state()
					var utility_persisted_ok := bool(utility_persisted.get("open", false))
					utility_persisted_ok = utility_persisted_ok and int(utility_persisted.get("site_count", 0)) == 2
					utility_persisted_ok = utility_persisted_ok and int(utility_persisted.get("water_sites", 0)) == 1
					utility_persisted_ok = utility_persisted_ok and int(utility_persisted.get("power_sites", 0)) == 1
					utility_persisted_ok = utility_persisted_ok and absf(float(utility_persisted.get("water_supply", 0.0)) - utility_water) < 0.01
					utility_persisted_ok = utility_persisted_ok and absf(float(utility_persisted.get("power_supply", 0.0)) - utility_power) < 0.01
					utility_persisted_ok = utility_persisted_ok and str(core.utilities_checksum()) == utility_checksum
					utility_persisted_ok = utility_persisted_ok and str(utility_persisted.get("checksum", "")) == str(core.utilities_checksum())
					utility_persisted_ok = utility_persisted_ok and utility_nodes.size() == 2
					utility_ok = utility_ok and utility_persisted_ok
					var service_persisted: Dictionary = core.services_state()
					var service_persisted_ok := bool(service_persisted.get("open", false))
					service_persisted_ok = service_persisted_ok and int(service_persisted.get("site_count", 0)) == 1
					service_persisted_ok = service_persisted_ok and int(service_persisted.get("school_sites", 0)) == 1
					service_persisted_ok = service_persisted_ok and absf(float(service_persisted.get("school_supply", 0.0)) - service_school) < 0.01
					service_persisted_ok = service_persisted_ok and absf(float(service_persisted.get("research_per_day", 0.0)) - service_research) < 0.01
					service_persisted_ok = service_persisted_ok and str(core.services_checksum()) == service_checksum
					service_persisted_ok = service_persisted_ok and service_nodes.size() == 1
					service_ok = service_ok and service_persisted_ok
					var research_persisted: Dictionary = core.research_state(SEED)
					research_ok = research_ok and bool(research_persisted.get("open", false))
					research_ok = research_ok and int(research_persisted.get("completed_count", -1)) == 1
					research_ok = research_ok and absf(float(research_persisted.get("points", 0.0)) - research_points_after) < 0.001
					research_ok = research_ok and str(core.research_checksum()) == research_checksum
				if not build_done_ok:
					status = "construction_complete_failed"
				elif not render_ok:
					status = "render_failed"
				elif not structure_ok:
					status = "structure_failed"
				elif not age_ok:
					status = "age_failed"
				elif not research_ok:
					status = "research_failed"
				elif not (occupancy_before_ok and occupancy_after_ok):
					status = "occupancy_failed"
				elif not named_ok:
					status = "named_failed"
				elif not citizens_ok:
					status = "citizens_failed"
				elif not follow_ok:
					status = "follow_failed"
				elif not citizen_i18n_ok:
					status = "citizen_i18n_failed"
				elif not materialization_ok:
					status = "materialization_failed"
				elif not materialization_fade_ok:
					status = "materialization_fade_failed"
				elif not industry_ok:
					status = "industry_failed"
				elif not utility_ok:
					status = "utility_failed"
				elif not service_ok:
					status = "service_failed"
				elif not tutorial_ok:
					status = "tutorial_failed"
				elif not dashboard_ok:
					status = "dashboard_failed"
				elif not district_ui_ok:
					status = "district_ui_failed"
				elif not policy_ui_ok:
					status = "policy_ui_failed"
				elif not policy_edit_ok:
					status = "policy_edit_failed"
				elif not heatmap_ui_ok:
					status = "heatmap_ui_failed"
				elif not heatmap_modes_ok:
					status = "heatmap_modes_failed"
			if not load_ok:
				status = "load_failed"

	if status == "ok":
		# A failed load must leave the active store, deltas, and nodes alone.
		var before_failed_load := placed_root.get_child_count()
		var before_failed_edits: int = core.terrain_delta_count()
		var before_failed_checksum: String = str(core.terrain_delta_checksum())
		var before_failed_lots: int = core.lot_count()
		var before_failed_lot_checksum: String = str(core.lot_checksum())
		var before_failed_settlements: int = core.settlement_count()
		var before_failed_settlement_checksum: String = str(core.settlement_checksum())
		var before_failed_economy: String = str(core.economy_checksum())
		var before_failed_industry: String = str(core.industry_checksum())
		var before_failed_utility: String = str(core.utilities_checksum())
		var before_failed_service: String = str(core.services_checksum())
		var blueprint_backup := blueprint_path + ".bak"
		if DirAccess.rename_absolute(blueprint_path, blueprint_backup) != OK:
			status = "load_guard_backup_failed"
		else:
			var failed_load := _load_world()
			if failed_load or core.world_placement_count() != 1 or placed_root.get_child_count() != before_failed_load:
				status = "load_failure_changed_scene"
			elif core.terrain_delta_count() != before_failed_edits or str(core.terrain_delta_checksum()) != before_failed_checksum:
				status = "load_failure_changed_deltas"
			elif str(core.economy_checksum()) != before_failed_economy:
				status = "load_failure_changed_economy"
			elif str(core.industry_checksum()) != before_failed_industry:
				status = "load_failure_changed_industry"
			elif str(core.utilities_checksum()) != before_failed_utility:
				status = "load_failure_changed_utility"
			elif str(core.services_checksum()) != before_failed_service:
				status = "load_failure_changed_service"
			elif core.lot_count() != before_failed_lots or str(core.lot_checksum()) != before_failed_lot_checksum:
				status = "load_failure_changed_lots"
			elif core.settlement_count() != before_failed_settlements or str(core.settlement_checksum()) != before_failed_settlement_checksum:
				status = "load_failure_changed_settlements"
			if DirAccess.rename_absolute(blueprint_backup, blueprint_path) != OK:
				status = "load_guard_restore_failed"

	if status == "ok":
		var before_named: Dictionary = core.named_citizens_state(SEED)
		var before_population := int(core.population_state().get("population", -1))
		var zero_tick: Dictionary = _tick_named_lifecycle(0.0)
		lifecycle_scene_ok = bool(zero_tick.get("ok", false))
		lifecycle_scene_ok = lifecycle_scene_ok and int(zero_tick.get("count", -1)) == int(before_named.get("count", -2))
		lifecycle_scene_ok = lifecycle_scene_ok and int(zero_tick.get("aged", -1)) == 0
		lifecycle_scene_ok = lifecycle_scene_ok and int(zero_tick.get("died", -1)) == 0
		lifecycle_scene_ok = lifecycle_scene_ok and int(zero_tick.get("applied_deaths", -1)) == 0
		var one_tick: Dictionary = _tick_named_lifecycle(1.0)
		lifecycle_scene_ok = lifecycle_scene_ok and bool(one_tick.get("ok", false))
		lifecycle_scene_ok = lifecycle_scene_ok and int(one_tick.get("count", -1)) > 0
		lifecycle_scene_ok = lifecycle_scene_ok and int(one_tick.get("aged", -1)) == int(one_tick.get("count", -2))
		lifecycle_scene_ok = lifecycle_scene_ok and int(one_tick.get("died", -1)) == 0
		lifecycle_scene_ok = lifecycle_scene_ok and int(one_tick.get("applied_deaths", -1)) == 0
		lifecycle_scene_ok = lifecycle_scene_ok and int(one_tick.get("population", -1)) == before_population
		lifecycle_scene_ok = lifecycle_scene_ok and int(one_tick.get("average_age_days", -1)) > 0
		if not lifecycle_scene_ok:
			status = "lifecycle_failed"

	if status == "ok":
		var developer_state: Dictionary = core.construction_time_scale_state()
		var developer_checksum := str(developer_state.get("checksum", ""))
		campaign_hud_ok = bool(developer_state.get("ok", false))
		campaign_hud_ok = campaign_hud_ok and str(developer_state.get("mode", "")) == "developer_seconds"
		campaign_hud_ok = campaign_hud_ok and developer_checksum.length() == 16
		campaign_hud_ok = campaign_hud_ok and status_label.text.contains("Clock: Developer")
		if campaign_hud_ok:
			var toggled_campaign := _toggle_construction_clock()
			var campaign_state: Dictionary = core.construction_time_scale_state()
			campaign_hud_ok = toggled_campaign and bool(campaign_state.get("ok", false))
			campaign_hud_ok = campaign_hud_ok and str(campaign_state.get("mode", "")) == "campaign_days"
			campaign_hud_ok = campaign_hud_ok and absf(float(campaign_state.get("seconds_per_game_day", 0.0)) - 60.0) < 0.001
			campaign_hud_ok = campaign_hud_ok and str(campaign_state.get("checksum", "")) == construction_clock_checksum
			campaign_hud_ok = campaign_hud_ok and str(campaign_state.get("checksum", "")) != developer_checksum
			campaign_hud_ok = campaign_hud_ok and status_label.text.contains("Clock: Campaign · 60 s/day · Day 0")
			i18n.set_locale("de")
			_update_hud()
			campaign_hud_ok = campaign_hud_ok and status_label.text.contains("Uhr: Kampagne · 60 s/Tag · Tag 0")
			campaign_hud_ok = campaign_hud_ok and not status_label.text.contains("!base.ui.")
			i18n.set_locale("en")
			_update_hud()
			var toggled_developer := _toggle_construction_clock()
			var restored_state: Dictionary = core.construction_time_scale_state()
			campaign_hud_ok = campaign_hud_ok and toggled_developer and bool(restored_state.get("ok", false))
			campaign_hud_ok = campaign_hud_ok and str(restored_state.get("mode", "")) == "developer_seconds"
			campaign_hud_ok = campaign_hud_ok and str(restored_state.get("checksum", "")) == developer_checksum
			campaign_hud_ok = campaign_hud_ok and status_label.text.contains("Clock: Developer")
		if not campaign_hud_ok:
			status = "campaign_hud_failed"

	if status == "ok" and not movement_lod_ok:
		status = "movement_lod_failed"

	if status == "ok" and not district_select_ok:
		status = "district_select_failed"

	if status == "ok" and not settlement_select_ok:
		status = "settlement_select_failed"

	if status == "ok" and not settlement_detail_ok:
		status = "settlement_detail_failed"

	if status == "ok" and not dashboard_tax_ok:
		status = "dashboard_tax_failed"

	if status == "ok" and not dashboard_tax_projection_ok:
		status = "dashboard_tax_projection_failed"

	if status == "ok" and not dashboard_claim_ok:
		status = "dashboard_claim_failed"

	if status == "ok" and not dashboard_transfer_ok:
		status = "dashboard_transfer_failed"

	if status == "ok" and not dashboard_release_ok:
		status = "dashboard_release_failed"

	if status == "ok" and not dashboard_rename_ok:
		status = "dashboard_rename_failed"
	if status == "ok" and not dashboard_members_ok:
		status = "dashboard_members_failed"
	if status == "ok" and not dashboard_member_cap_ok:
		status = "dashboard_member_cap_failed"

	if status == "ok":
		# Dashboard settlement accessibility contract: the three hidden proxies
		# must be labelled from the visible rebuild, list/detail polite, and the
		# modal status polite for info plus assertive for errors.
		_update_dashboard()
		_set_modal("Settlement status check", false)
		var a11y: Dictionary = accessibility_snapshot()
		var a11y_entries: Dictionary = a11y.get("entries", {})
		var a11y_counts: Dictionary = a11y.get("counts", {})
		var a11y_live: Dictionary = a11y.get("live", {})
		var a11y_checks := 0
		settlement_a11y_ok = int(a11y_counts.get("total", 0)) == 3
		a11y_checks += 1
		settlement_a11y_ok = settlement_a11y_ok and int(a11y_counts.get("labelled", 0)) == 3
		a11y_checks += 1
		settlement_a11y_ok = settlement_a11y_ok and (a11y_counts.get("unlabelled", []) as Array).is_empty()
		a11y_checks += 1
		for key in ["list", "detail", "status"]:
			settlement_a11y_ok = settlement_a11y_ok and bool(
				(a11y_entries.get(key, {}) as Dictionary).get("labelled", false)
			)
			a11y_checks += 1
		settlement_a11y_ok = settlement_a11y_ok and str(a11y_live.get("list", "")) == "polite"
		a11y_checks += 1
		settlement_a11y_ok = settlement_a11y_ok and str(a11y_live.get("detail", "")) == "polite"
		a11y_checks += 1
		settlement_a11y_ok = settlement_a11y_ok and str(a11y_live.get("status", "")) == "polite"
		a11y_checks += 1
		_set_modal("Settlement status error", true)
		var error_a11y: Dictionary = accessibility_snapshot()
		settlement_a11y_ok = settlement_a11y_ok and str(
			(error_a11y.get("live", {}) as Dictionary).get("status", "")
		) == "assertive"
		a11y_checks += 1
		_set_modal("", false)
		if settlement_a11y_ok:
			print("DASHBOARD_SETTLEMENT_A11Y status=ok checks=%d" % a11y_checks)

	if status == "ok" and not settlement_a11y_ok:
		status = "settlement_a11y"

	var stamp_ok := false
	if status == "ok":
		var stamp_contract := _run_stamp_contract()
		stamp_ok = bool(stamp_contract.get("ok", false))
		if not stamp_ok:
			status = "stamp_failed:" + str(stamp_contract.get("reason", "?"))

	if status == "ok" and rooms != 4:
		status = "rooms_mismatch"

	print("WORLD_SCENE rooms=%d preview=%s water=%s rotate=%s edits=%s chunk_cells=%s place=%s roads=%s lots=%s settlements=%s build=%s done=%s trades=%s render=%s structure=%s age=%s research=%s tutorial=%s starter=%s named=%s citizens=%s citizen_rows=%s content_i18n=%s content_ui=%s follow=%s citizen_i18n=%s materialization=%s materialization_step=%s materialization_fade=%s movement_scene=%s movement_pool=%s movement_routes=%s movement_lod=%s occupancy=%s industry=%s utilities=%s services=%s economy=%s dashboard=%s district_ui=%s policy_ui=%s policy_edit=%s district_select=%s settlement_select=%s settlement_detail=%s dashboard_tax=%s dashboard_tax_projection=%s dashboard_claim=%s dashboard_transfer=%s dashboard_release=%s dashboard_rename=%s dashboard_members=%s dashboard_member_cap=%s heatmap_ui=%s heatmap_modes=%s hud_i18n=%s hud_body_i18n=%s hud_status_i18n=%s dashboard_body_i18n=%s advisor_i18n=%s advisor_detail_i18n=%s modal_i18n=%s number_i18n=%s traffic=%s select=%s enter=%s return=%s save=%s load=%s guard=%s lifecycle_scene=%s campaign_hud=%s status=%s" % [
		rooms,
		"ok" if preview_ok else "failed",
		"ok" if water_ok else "failed",
		"ok" if rotation_ok else "failed",
		"ok" if edit_ok else "failed",
		"ok" if chunk_cells_ok else "failed",
		"ok" if place_ok else "failed",
		"ok" if road_ok else "failed",
		"ok" if lot_ok else "failed",
		"ok" if settlement_ok else "failed",
		"ok" if build_ok else "failed",
		"ok" if build_done_ok else "failed",
		"ok" if trades_ok else "failed",
		"ok" if render_ok else "failed",
		"ok" if structure_ok else "failed",
		"ok" if age_ok else "failed",
		"ok" if research_ok else "failed",
		"ok" if tutorial_ok else "failed",
		"ok" if starter_ok else "failed",
		"ok" if named_ok else "failed",
		"ok" if citizens_ok else "failed",
		"ok" if citizen_rows_ok else "failed",
		"ok" if content_i18n_ok else "failed",
		"ok" if content_ui_ok else "failed",
		"ok" if follow_ok else "failed",
		"ok" if citizen_i18n_ok else "failed",
		"ok" if materialization_ok else "failed",
		"ok" if materialization_step_ok else "failed",
		"ok" if materialization_fade_ok else "failed",
		"ok" if movement_scene_ok else "failed",
		"ok" if movement_pool_ok else "failed",
		"ok" if movement_routes_ok else "failed",
		"ok" if movement_lod_ok else "failed",
		"ok" if occupancy_before_ok and occupancy_after_ok else "failed",
		"ok" if industry_ok else "failed",
		"ok" if utility_ok else "failed",
		"ok" if service_ok else "failed",
		"ok" if economy_ok else "failed",
		"ok" if dashboard_ok else "failed",
		"ok" if district_ui_ok else "failed",
		"ok" if policy_ui_ok else "failed",
		"ok" if policy_edit_ok else "failed",
		"ok" if district_select_ok else "failed",
		"ok" if settlement_select_ok else "failed",
		"ok" if settlement_detail_ok else "failed",
		"ok" if dashboard_tax_ok else "failed",
		"ok" if dashboard_tax_projection_ok else "failed",
		"ok" if dashboard_claim_ok else "failed",
		"ok" if dashboard_transfer_ok else "failed",
		"ok" if dashboard_release_ok else "failed",
		"ok" if dashboard_rename_ok else "failed",
		"ok" if dashboard_members_ok else "failed",
		"ok" if dashboard_member_cap_ok else "failed",
		"ok" if heatmap_ui_ok else "failed",
		"ok" if heatmap_modes_ok else "failed",
		"ok" if hud_i18n_ok else "failed",
		"ok" if hud_body_i18n_ok else "failed",
		"ok" if hud_status_i18n_ok else "failed",
		"ok" if dashboard_body_i18n_ok else "failed",
		"ok" if advisor_i18n_ok else "failed",
		"ok" if advisor_detail_i18n_ok else "failed",
		"ok" if modal_i18n_ok else "failed",
		"ok" if number_i18n_ok else "failed",
		"ok" if traffic_ok else "failed",
		"ok" if select_ok else "failed",
		"ok" if enter_ok else "failed",
		"ok" if return_ok else "failed",
		"ok" if save_ok else "failed",
		"ok" if load_ok else "failed",
		"ok" if status == "ok" else "failed",
		"ok" if lifecycle_scene_ok else "failed",
		"ok" if campaign_hud_ok else "failed",
		status,
	])
	get_tree().quit(0 if status == "ok" else 1)
