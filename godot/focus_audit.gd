extends Node

## Generic focus-ring integrity audit across the major UI panels (docs/102).
##
## One fixed list of panels/scenes is instantiated from the real scenes and
## scripts, every focusable Control in each panel is collected, and for each
## one the audit asserts:
##   - focus_neighbor_top/bottom/left/right is empty or resolves to a Control
##     that can actually receive focus (visible in tree, FOCUS_ALL, enabled);
##   - walking focus_next / focus_previous from the first focusable control
##     visits every focusable control and returns to the start: a closed ring,
##     no orphans, no infinite loop over N steps;
##   - no focusable control is unreachable from the first one;
##   - every focusable control draws a visible non-zero focus style in Dark,
##     Light, and High contrast (stylebox, focus-ring overlay, or a custom
##     drawn focus indicator) that clears the 3:1 non-text contrast floor
##     against its own backdrop;
##   - no collected focusable control sits behind an invisible or disabled
##     container;
##   - scenes and standalone panel fixtures free every node they add (no node
##     leaks after cleanup).
##
## The walk follows an explicit focus_next / focus_previous path when the
## control sets one, and the panel-scoped scene-tree order (the engine's
## default) otherwise, wrapping at the end. Working in panel scope keeps the
## audit independent of unrelated HUD controls around the panel.
##
## Run headless; prints exactly one marker:
##   FOCUS_AUDIT status=ok scenes=<n> controls=<n> rings=1 orphans=0
## On failure it lists `scene:control reason=...` lines and exits 1.

const SEED := 2026
const MainMenuScene = preload("res://main_menu.tscn")
const WorldScene = preload("res://world_placement.tscn")
const DistrictScene = preload("res://district_panel.tscn")
const ModManagerScene = preload("res://mod_manager.tscn")
const ChatScene = preload("res://chat_panel.tscn")
const Design = preload("res://ui_theme.gd")
const ProductionPanel = preload("res://production_panel.gd")
const SeasonPanel = preload("res://season_panel.gd")
const AgeRoadmapPanel = preload("res://age_roadmap_panel.gd")
const ServiceStaffingPanel = preload("res://service_staffing_panel.gd")
const ConstructionQueuePanel = preload("res://construction_queue_panel.gd")
const EventsSummaryPanel = preload("res://events_summary_panel.gd")
const BudgetBreakdown = preload("res://budget_breakdown.gd")
const HappinessBreakdownPanel = preload("res://happiness_breakdown_panel.gd")
const DistrictBudgetPanel = preload("res://district_budget_panel.gd")
const ZoneMixPanel = preload("res://zone_mix_panel.gd")
const ZoneGrowthPanel = preload("res://zone_growth_panel.gd")
const DemandPanel = preload("res://demand_panel.gd")
const DashboardIndex = preload("res://dashboard_index.gd")
const CampaignPanel = preload("res://campaign_panel.gd")
const ResearchPanel = preload("res://research_panel.gd")
const DistrictPolicyPanel = preload("res://district_policy_panel.gd")
const PlacementStats = preload("res://placement_stats.gd")
const PolicyEditorScene = preload("res://policy_editor.tscn")
const BlueprintBrowserScene = preload("res://blueprint_browser.tscn")
const SettlementScreenScene = preload("res://settlement_screen.tscn")
const SettlementEditorScene = preload("res://settlement_editor.tscn")
const TimeVotePanelScene = preload("res://time_vote_panel.tscn")
const ServerStatusPanelScript = preload("res://server_status_panel.gd")
const ContentBrowserScene = preload("res://content_browser.tscn")
const RecipeUIPanel = preload("res://recipe_ui_panel.gd")
const RoadWidthUIPanel = preload("res://road_width_ui_panel.gd")
const MoveUIPanel = preload("res://mp_move_ui_panel.gd")

const AUDITED_SCENES: Array[String] = [
	"main_menu",
	"pause_menu",
	"dashboard",
	"advisor",
	"district",
	"events",
	"build_catalog",
	"data_table",
	"mod_manager",
	"settings",
	"controls_help",
	"bus_lines",
	"loans",
	"locate",
	"maintenance",
	"land_value",
	"achievements",
	"first_hour",
	"chat",
	"photo_mode",
	# Newer standalone / F1 dashboard panels (Waves 94-103).
	"production_panel",
	"season_panel",
	"age_roadmap_panel",
	"service_staffing_panel",
	"construction_queue_panel",
	"events_summary_panel",
	"budget_breakdown",
	"happiness_breakdown",
	"district_budget",
	"zone_mix",
	"zone_growth",
	"demand",
	"dashboard_index",
	"campaign",
	"research",
	"district_policy",
	"placement_stats",
	"minimap",
	"policy_editor",
	"blueprint_browser",
	"settlement_screen",
	"settlement_editor",
	"time_vote",
	"server_status",
	# Wave 106 read-only content browser and multiplayer debug panels.
	"content_browser",
	"mp_recipe_panel",
	"mp_road_width_panel",
	"mp_move_panel",
]

## Panels that intentionally expose zero Godot FOCUS_ALL stops in their
## audited state. They draw and route focus themselves; the audit asserts the
## zero count honestly instead of inventing a control.
const EXPECTED_EMPTY_SCENES: Array[String] = [
	"settlement_screen",
]

var _world
var _menu
var _standalone: Array[Node] = []
var _scenes := 0
var _controls := 0
var _orphans := 0
var _ring_failed := false
var _failures: PackedStringArray = []
var _dashboard_open := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()
	_report()


func _run() -> void:
	_menu = MainMenuScene.instantiate()
	add_child(_menu)
	await get_tree().process_frame
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_build_fixture_city()

	for scene_name in AUDITED_SCENES:
		var nodes_before := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
		await _prepare(scene_name)
		await get_tree().process_frame
		for root in _roots(scene_name):
			await _audit(scene_name, root)
		await _cleanup(scene_name)
		await get_tree().process_frame
		await get_tree().process_frame
		var nodes_after := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
		if _scene_owns_standalone_nodes(scene_name) and nodes_after > nodes_before:
			_fail(
				scene_name,
				"<scene>",
				"leaked %d node(s) after cleanup" % (nodes_after - nodes_before)
			)


func _reveal_panel(panel) -> void:
	if panel != null and panel.has_method("reveal"):
		panel.reveal()
	if panel is CanvasItem:
		(panel as CanvasItem).modulate.a = 1.0


## Deterministic standalone fixtures for the newer F1 dashboard panels. Each
## payload matches the panel's own headless contract; no world save or user://
## file is touched by the focus audit.
func _production_fixture() -> Dictionary:
	var sites: Array = [
		{
			"placement_id": 1, "name": "Valley Farm", "blueprint_id": "test:farm",
			"kind": "farm", "workers": 4, "slots": 6, "condition": 0.9,
			"status": "working", "reason": null,
			"output_per_worker_day": {"wood": 0.0, "food": 12.0, "hides": 0.0},
			"output_per_day": {"wood": 0.0, "food": 48.0, "hides": 0.0},
			"produced_per_day": 48.0, "lifetime_produced": 240.0,
			"stock": null, "stock_tracked": false,
		},
		{
			"placement_id": 2, "name": "Hunting Lodge",
			"blueprint_id": "test:hunt", "kind": "hunt", "workers": 2,
			"slots": 4, "condition": 0.75, "status": "stalled",
			"reason": "under_construction",
			"output_per_worker_day": {"wood": 0.0, "food": 6.0, "hides": 2.0},
			"output_per_day": {"wood": 0.0, "food": 12.0, "hides": 4.0},
			"produced_per_day": 16.0, "lifetime_produced": 30.0,
			"stock": null, "stock_tracked": false,
		},
	]
	var stockpile: Array = []
	for item in [
		["wood", "Wood", "units", 120.0, 16.0, 0.0, 16.0, "surplus"],
		["food", "Food", "units", 80.0, 30.0, 20.0, 10.0, "surplus"],
		["hides", "Hides", "units", 5.0, 4.0, 4.0, 0.0, "balanced"],
	]:
		stockpile.append({
			"id": item[0], "key": item[0],
			"name_key": "base.ui.production.resource.%s" % item[0],
			"name": item[1], "unit": item[2], "available": true, "missing": false,
			"status": item[7], "amount": item[3], "produced_per_day": item[4],
			"consumed_per_day": item[5], "net_per_day": item[6],
		})
	stockpile.append({
		"id": "materials", "key": "materials",
		"name_key": "base.ui.production.resource.materials", "name": "Materials",
		"unit": "litres", "available": true, "missing": false,
		"status": "not_modeled", "reason": "rates_not_modeled", "amount": 50000.0,
	})
	return {
		"ok": true, "seed": SEED, "open": true, "empty": false,
		"site_count": sites.size(), "shown_sites": sites.size(), "overflow_sites": 0,
		"working_sites": 1, "stalled_sites": 1, "no_worker_sites": 0,
		"total_workers": 6, "total_slots": 10, "materials_stock": 50000,
		"stockpile": stockpile, "sites": sites,
		"supplies": {
			"food_available": true, "food_supply": 0.9,
			"water_available": true, "water_supply": 1.0,
			"power_available": true, "power_supply": 0.8,
		},
		"waste": {
			"open": true, "generated": 12.0, "collected": 9.0, "diverted": 3.0,
			"landfilled": 6.0, "uncollected": 0.0, "landfill_fill_percent": 25.0,
			"recycling_share": 0.25, "recycling_capacity": 500.0, "blocked_sites": 0,
		},
	}


func _service_staffing_fixture() -> Dictionary:
	var kinds: Array = []
	var sites: Array = []
	var names := ["school", "clinic", "fire", "police"]
	var statuses := ["staffed", "short", "empty", "incomplete"]
	var required := [2, 3, 4, 0]
	var assigned := [2, 1, 0, 0]
	var ratios := [1.0, 1.0 / 3.0, 0.0, 0.0]
	var supplies := [1.0, 0.5, 0.0, 0.0]
	var uncovered := [1, 2, 3, 0]
	for index in 4:
		kinds.append({
			"kind": names[index], "available": true, "sites": 1,
			"operational": 0 if index == 3 else 1,
			"incomplete": 1 if index == 3 else 0,
			"required_staff": required[index], "assigned_staff": assigned[index],
			"ratio": ratios[index], "status": statuses[index],
			"reason": "site_building" if index == 3 else "",
			"supply": supplies[index], "coverage": supplies[index],
			"demand": 4.0, "capacity": 200.0, "covered_buildings": 1,
			"uncovered_buildings": uncovered[index],
		})
		sites.append({
			"placement_id": 10 + index * 10, "kind": names[index],
			"tier": "basic", "operational": index != 3,
			"required_staff": required[index], "assigned_staff": assigned[index],
			"ratio": ratios[index], "status": statuses[index],
			"reason": "site_building" if index == 3 else (
				"understaffed" if index == 1 else ("no_workers" if index == 2 else "")),
			"build_days_remaining": 1.5 if index == 3 else 0.0,
		})
	return {
		"ok": true, "seed": SEED, "open": true, "workers_available": true,
		"available": true, "reason": "", "population": 5, "city_workers": 5,
		"counts": {
			"sites": 4, "operational": 3, "incomplete": 1,
			"required_staff": 9, "assigned_staff": 3,
			"staffed_kinds": 1, "short_kinds": 1, "empty_kinds": 1,
			"uncovered_buildings": 6, "shortage_kinds": ["clinic", "fire"],
		},
		"kinds": kinds, "sites": sites, "checksum": "0000000000000000",
	}


func _construction_queue_fixture() -> Array:
	var sites := [
		{
			"id": 7, "phase": "envelope", "phase_progress": 0.1, "progress": 0.1,
			"complete": false, "stall_reason": "materials", "eta_s": 99.0,
			"materials_required": 200, "materials_delivered": 0,
			"crew_required": 3, "crew_assigned": 0, "trade": "carpenter",
		},
		{
			"id": 4, "phase": "structure", "phase_progress": 0.75, "progress": 0.75,
			"complete": false, "materials_required": 100, "materials_delivered": 100,
			"crew_required": 4, "crew_assigned": 4, "trade": "carpenter",
		},
		{
			"id": 2, "phase": "survey", "phase_progress": 0.5, "progress": 0.5,
			"complete": false, "eta_s": 65.0,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 1, "crew_assigned": 1, "trade": "laborer",
		},
		{"id": 9, "phase": "complete", "phase_progress": 1.0, "progress": 1.0, "complete": true},
	]
	var placements := [
		{"id": 7, "blueprint_id": "base:workshop", "name": "Workshop"},
		{"id": 4, "blueprint_id": "base:cottage", "name": "Cottage"},
		{"id": 2, "blueprint_id": "base:cottage", "name": "Cottage"},
		{"id": 9, "blueprint_id": "base:cottage", "name": "Cottage"},
	]
	return [
		{"ok": true, "count": sites.size(), "sites": sites, "checksum": "0000000000000000"},
		{"ok": true, "placements": placements},
	]


func _events_summary_fixture() -> Dictionary:
	return {
		"ok": true, "open": true, "day": 4,
		"active": [
			{
				"id": 42, "kind": "fair", "start_day": 1, "end_day": 5,
				"duration_days": 4, "days_elapsed": 3, "remaining_days": 1,
				"attendance_total": 7, "cost": 1500,
				"happiness_per_day": 0.12, "happiness_total": 0.48,
			},
			{
				"id": 40, "kind": "festival", "start_day": 2, "end_day": 5,
				"duration_days": 3, "days_elapsed": 1, "remaining_days": 2,
				"attendance_total": 1234, "cost": 2500,
				"happiness_per_day": 0.15, "happiness_total": 0.45,
			},
		],
		"upcoming": [
			{
				"id": 20, "kind": "fair", "start_day": 6, "end_day": 9,
				"duration_days": 3, "happiness_per_day": 0.12,
			},
			{
				"id": 2, "kind": "market", "start_day": 7, "end_day": 9,
				"duration_days": 2, "happiness_per_day": 0.08,
			},
		],
	}


func _zone_mix_fixture() -> Dictionary:
	return {
		"ok": true, "seed": SEED, "count": 13,
		"counts": {
			"residential": 6, "commercial": 2, "industrial": 3, "park": 2,
			"total": 13,
		},
		"mix": {
			"home_cells": 6, "work_cells": 5,
			"home_share": 6.0 / 11.0, "work_share": 5.0 / 11.0,
		},
		"settlements": [
			{
				"id": 1, "name": "Alpha",
				"counts": {
					"residential": 4, "commercial": 2, "industrial": 0,
					"park": 1, "total": 7,
				},
				"mix": {"home_cells": 4, "work_cells": 2},
			},
			{
				"id": 2, "name": "Beta",
				"counts": {
					"residential": 1, "commercial": 0, "industrial": 3,
					"park": 1, "total": 5,
				},
				"mix": {"home_cells": 1, "work_cells": 3},
			},
		],
		"settlement_count": 2,
	}


func _zone_growth_fixture() -> Dictionary:
	return {
		"ok": true, "total": 4, "ready": 1, "blocked": 3, "truncated": false,
		"reasons": {
			"no_road": 1, "no_demand": 1, "no_water": 1, "no_power": 0, "ready": 1,
		},
		"cells": [],
	}


func _zone_growth_plan_fixture() -> Dictionary:
	return {
		"ok": true, "can_grow": true, "status": "ready",
		"candidate": {
			"starter_id": "base:cottage", "blueprint_name": "Cottage",
			"x": 10, "z": 20, "rotation_deg": 0, "installment_cost": 120.0,
		},
	}


func _dashboard_index_fixture() -> Array:
	return [
		{"id": "demand", "label": "Demand & capacity", "enabled": true},
		{"id": "production", "label": "Resources & production", "enabled": true},
		{"id": "zone_growth", "label": "Zone growth", "enabled": false, "reason": "No growth candidate."},
		{"id": "budget", "label": "Budget breakdown", "enabled": true},
	]


## A road plus two completed cottages gives the dashboard and its sections a
## real, populated city without touching a save slot.
func _build_fixture_city() -> void:
	if not bool(_world._add_road(180, 125, 200, 125).get("ok", false)):
		_fail("fixture", "world", "road placement failed")
		return
	_world._refresh_starter_order()
	var cottage_index: int = _world.starter_ids.find("base:cottage")
	if cottage_index < 0 or not _world._select_starter(cottage_index, false):
		_fail("fixture", "world", "starter cottage unavailable")
		return
	_world.target_x = 169.0
	_world.target_z = 125.0
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if _world.preview_valid and _world._place_at_target():
		_world._advance_construction(1000.0)
	else:
		_fail("fixture", "world", "first cottage placement failed")
	var second_placed := false
	for cell in [Vector2i(181, 139), Vector2i(155, 125), Vector2i(169, 111), Vector2i(183, 153)]:
		_world.target_x = float(cell.x)
		_world.target_z = float(cell.y)
		_world.rotation_deg = 0
		_world._refresh_preview(true)
		if _world.preview_valid and _world._place_at_target():
			second_placed = true
			break
	if second_placed:
		_world._advance_construction(1000.0)
	else:
		_fail("fixture", "world", "second cottage placement failed")
	for _step in 12:
		if int(_world.core.city_summary().get("population", 0)) >= 6:
			break
		_world.core.population_tick(_world.SEED, 120.0)


func _prepare(scene_name: String) -> void:
	match scene_name:
		"main_menu":
			pass
		"pause_menu":
			_world.pause_menu.open()
			get_tree().paused = false
		"dashboard", "advisor", "loans", "maintenance":
			if not _dashboard_open:
				_dashboard_open = bool(_world._toggle_dashboard())
		"district":
			_add_standalone(DistrictScene.instantiate())
		"events":
			_world.events_panel.open({})
		"build_catalog":
			_world._open_build_catalog()
		"data_table":
			_world.data_table.open(_world.data_table_state(), "city")
		"mod_manager":
			var mods := ModManagerScene.instantiate()
			mods.configure(true)
			_add_standalone(mods)
		"settings":
			_menu._open_settings()
		"controls_help":
			_world.controls_help.open()
		"bus_lines":
			_world.bus_overlay.open_overview()
		"locate":
			_world._open_locate_panel()
		"land_value":
			_world._open_land_value_panel()
		"achievements":
			_world._refresh_achievements()
			_world.achievements_panel.open(_world.achievements_last_state)
		"first_hour":
			_world.first_hour_guide.open()
		"chat":
			var chat := ChatScene.instantiate()
			chat.embed_mode = true
			_add_standalone(chat)
		"photo_mode":
			_world._enter_photo_mode()
		"production_panel":
			var production := ProductionPanel.new()
			production.name = "ProductionPanel"
			_add_standalone(production)
			production.configure(_world.i18n)
			production.refresh(_production_fixture())
			_reveal_panel(production)
		"season_panel":
			var season := SeasonPanel.new()
			season.name = "SeasonPanel"
			_add_standalone(season)
			season.configure(_world.i18n)
			var core = TownsmithCore.new()
			var current: Dictionary = core.weather_sim_for_day(0, SEED, true)
			var forecast: Array = []
			for offset in range(1, 4):
				forecast.append(core.weather_sim_for_day(offset, SEED, true))
			season.refresh(current, forecast)
			_reveal_panel(season)
		"age_roadmap_panel":
			var roadmap := AgeRoadmapPanel.new()
			roadmap.name = "AgeRoadmapPanel"
			_add_standalone(roadmap)
			roadmap.configure(_world.i18n)
			var roadmap_core = TownsmithCore.new()
			roadmap.refresh(
				roadmap_core.progression_state(SEED),
				roadmap_core.starter_library(SEED)
			)
			_reveal_panel(roadmap)
		"service_staffing_panel":
			var staffing := ServiceStaffingPanel.new()
			staffing.name = "ServiceStaffingPanel"
			_add_standalone(staffing)
			staffing.configure(_world.i18n)
			staffing.refresh(_service_staffing_fixture())
			_reveal_panel(staffing)
		"construction_queue_panel":
			var queue := ConstructionQueuePanel.new()
			queue.name = "ConstructionQueuePanel"
			_add_standalone(queue)
			queue.configure(_world.i18n)
			var queue_payload := _construction_queue_fixture()
			queue.refresh(queue_payload[0], queue_payload[1])
			_reveal_panel(queue)
		"events_summary_panel":
			var summary := EventsSummaryPanel.new()
			summary.name = "EventsSummaryPanel"
			_add_standalone(summary)
			summary.configure(_world.i18n)
			summary.refresh(_events_summary_fixture())
			_reveal_panel(summary)
		"budget_breakdown":
			var budget := BudgetBreakdown.new()
			budget.name = "BudgetBreakdown"
			_add_standalone(budget)
			budget.configure(_world.i18n)
			budget.refresh(_world.core.budget_breakdown(SEED))
			_reveal_panel(budget)
		"happiness_breakdown":
			var happiness := HappinessBreakdownPanel.new()
			happiness.name = "HappinessBreakdown"
			_add_standalone(happiness)
			happiness.configure(_world.i18n)
			happiness.refresh(_world.core.happiness_breakdown(SEED))
			_reveal_panel(happiness)
		"district_budget":
			var district_budget := DistrictBudgetPanel.new()
			district_budget.name = "DistrictBudgetPanel"
			_add_standalone(district_budget)
			district_budget.configure(_world.i18n)
			district_budget.refresh(_world.core.district_budget_state(SEED))
			_reveal_panel(district_budget)
		"zone_mix":
			var zone_mix := ZoneMixPanel.new()
			zone_mix.name = "ZoneMixPanel"
			_add_standalone(zone_mix)
			zone_mix.configure(_world.i18n)
			zone_mix.refresh(_zone_mix_fixture(), -1)
			_reveal_panel(zone_mix)
		"zone_growth":
			var zone_growth := ZoneGrowthPanel.new()
			zone_growth.name = "ZoneGrowthPanel"
			_add_standalone(zone_growth)
			zone_growth.configure(_world.i18n)
			zone_growth.refresh(_zone_growth_fixture(), _zone_growth_plan_fixture())
			_reveal_panel(zone_growth)
		"demand":
			var demand := DemandPanel.new()
			demand.name = "DemandPanel"
			_add_standalone(demand)
			demand.configure(_world.i18n)
			var demand_core = TownsmithCore.new()
			var crime: Dictionary = demand_core.crime_state()
			demand.set_crime_state(crime)
			demand.refresh(
				demand_core.city_summary(),
				demand_core.utilities_state(),
				demand_core.health_state(),
				crime
			)
			_reveal_panel(demand)
		"dashboard_index":
			var dashboard_index := DashboardIndex.new()
			dashboard_index.name = "DashboardIndex"
			_add_standalone(dashboard_index)
			dashboard_index.configure(_world.i18n)
			dashboard_index.refresh(_dashboard_index_fixture())
			_reveal_panel(dashboard_index)
		"campaign":
			_world.campaign_panel.refresh(_world.core.tutorial_state(SEED), 0)
			_world.campaign_panel.reveal()
		"research":
			_world._open_research_panel()
		"district_policy":
			var policy_panel := DistrictPolicyPanel.new()
			policy_panel.name = "DistrictPolicyPanel"
			_add_standalone(policy_panel)
			policy_panel.configure(_world.i18n)
			policy_panel.open_panel({
				"ok": true,
				"policy_id": 1,
				"policy_name": "Fixture District",
				"committed": {
					"residential": 100, "commercial": 100,
					"industrial": 100, "funding": 100,
				},
			})
			_reveal_panel(policy_panel)
		"placement_stats":
			var placement := PlacementStats.new()
			placement.name = "PlacementStats"
			_add_standalone(placement)
			placement.configure(_world.i18n)
			placement.refresh({
				"blueprint_id": "base:cottage", "name": "Cottage",
				"category": "residential", "age": "wood",
				"age_available": true, "footprint": [3.0, 3.0],
				"material_cost": 120.0, "first_payment": 12.0,
				"solid_voxels": 270, "resident_capacity": 1, "job_slots": 0,
			})
			placement.set_shown(true)
			_reveal_panel(placement)
		"minimap":
			if _world.minimap != null and not _world.minimap.is_open():
				_world._toggle_minimap()
		"policy_editor":
			var policy_editor := PolicyEditorScene.instantiate()
			policy_editor.name = "PolicyEditor"
			_add_standalone(policy_editor)
		"blueprint_browser":
			var browser := BlueprintBrowserScene.instantiate()
			browser.name = "BlueprintBrowser"
			_add_standalone(browser)
		"settlement_screen":
			var settlement_core = TownsmithCore.new()
			settlement_core.settlement_found(SEED, "Harbor", "player", 0, 0, 32)
			var settlement_screen := SettlementScreenScene.instantiate()
			settlement_screen.name = "SettlementScreen"
			settlement_screen.configure_shared(settlement_core, SEED)
			_add_standalone(settlement_screen)
		"settlement_editor":
			var settlement_editor := SettlementEditorScene.instantiate()
			settlement_editor.name = "SettlementEditor"
			_add_standalone(settlement_editor)
		"time_vote":
			var vote_panel := TimeVotePanelScene.instantiate()
			vote_panel.name = "TimeVotePanel"
			_add_standalone(vote_panel)
			vote_panel.set_permissions(true, true)
			vote_panel.set_status({
				"vote_id": 7, "state": "open", "action": "pause",
				"initiator": "alice", "yes": 1, "no": 0, "online": 2,
				"started_tick": 10, "ends_tick": 70, "cooldown_until": 0,
				"paused": false, "clock": 10, "checksum": "1111222233334444",
			})
		"server_status":
			var status_panel = ServerStatusPanelScript.new()
			status_panel.name = "ServerStatusPanel"
			status_panel.set_manual_mode(true)
			_add_standalone(status_panel)
			status_panel.configure(_world.i18n)
			status_panel._read_status({
				"tick": 120, "population": 6, "balance": 1000.0,
				"roads": 1, "buildings": 2, "settlements": 1,
				"placements": 2, "online": 1, "chat_seq": 0, "locks": 0,
				"paused": false, "lock_lease_ticks": 300,
				"retain_locks": false, "checksum": "0011223344556677",
			})
			status_panel._refresh_ui()
		"content_browser":
			var browser := ContentBrowserScene.instantiate()
			browser.name = "ContentBrowser"
			_add_standalone(browser)
		"mp_recipe_panel":
			var recipe_panel := RecipeUIPanel.new()
			recipe_panel.name = "RecipeUIPanel"
			_add_standalone(recipe_panel)
			recipe_panel.set_locale("en")
			recipe_panel.set_state(
				1, "Fixture workshop", "planks", "Planks", "clothing"
			)
			recipe_panel.set_status(
				"refused", "clothing", "unknown_recipe", "Unknown workshop recipe."
			)
			recipe_panel.open()
			_reveal_panel(recipe_panel)
		"mp_road_width_panel":
			var road_panel := RoadWidthUIPanel.new()
			road_panel.name = "RoadWidthUIPanel"
			_add_standalone(road_panel)
			road_panel.set_locale("en")
			road_panel.set_state(7, "(0, 0)", "(4, 0)", 8, 10)
			road_panel.set_status(
				"refused", 8, "role.forbidden", "Mayor or admin role required."
			)
			road_panel.open()
			_reveal_panel(road_panel)
		"mp_move_panel":
			var move_panel := MoveUIPanel.new()
			move_panel.name = "MoveUIPanel"
			_add_standalone(move_panel)
			move_panel.set_locale("en")
			move_panel.set_state(
				1, "Fixture cottage", Vector2(16.0, 16.0), 90, true, "",
				18.0, 20.0, 90, 0, 2
			)
			move_panel.set_status(
				"refused", 1, 18.0, 20.0, 90, "MOVE_NOT_COMPLETED",
				"placement has an incomplete construction site"
			)
			move_panel.open()
			_reveal_panel(move_panel)


func _cleanup(scene_name: String) -> void:
	match scene_name:
		"pause_menu":
			_world.pause_menu.resume()
		"events":
			_world.events_panel.close()
		"build_catalog":
			_world._close_build_catalog()
		"data_table":
			_world.data_table.close()
		"settings":
			_menu._close_settings()
		"controls_help":
			_world.controls_help.close()
		"bus_lines":
			_world.bus_overlay.close_overview()
		"locate":
			_world._close_locate_panel()
		"land_value":
			_world._close_land_value_panel()
		"achievements":
			_world.achievements_panel.close()
		"first_hour":
			_world.first_hour_guide.close()
		"photo_mode":
			_world._exit_photo_mode()
		"research":
			_world._close_research_panel()
		"district", "mod_manager", "chat", "production_panel", "season_panel", "age_roadmap_panel", "service_staffing_panel", "construction_queue_panel", "events_summary_panel", "budget_breakdown", "happiness_breakdown", "district_budget", "zone_mix", "zone_growth", "demand", "dashboard_index", "district_policy", "placement_stats", "policy_editor", "blueprint_browser", "settlement_screen", "settlement_editor", "time_vote", "server_status", "content_browser", "mp_recipe_panel", "mp_road_width_panel", "mp_move_panel":
			_free_standalone()
		"minimap":
			if _world.minimap != null and _world.minimap.is_open():
				_world._toggle_minimap()
	# The dashboard and the main menu stay open for the entries that share them.
	if scene_name == "maintenance" and _dashboard_open:
		_world._toggle_dashboard()
		_dashboard_open = false


func _add_standalone(node: Node) -> void:
	add_child(node)
	_standalone.append(node)


func _free_standalone() -> void:
	for node in _standalone:
		if is_instance_valid(node):
			node.queue_free()
	_standalone.clear()


func _roots(scene_name: String) -> Array:
	match scene_name:
		"main_menu":
			return [_menu]
		"pause_menu":
			return [_world.pause_menu._root]
		"dashboard":
			return [_world.dashboard_panel]
		"advisor":
			return [_world.advisor_panel]
		"district", "mod_manager", "chat":
			return [_standalone[0]] if not _standalone.is_empty() else []
		"events":
			return [_world.events_panel]
		"build_catalog":
			return [_world.build_catalog]
		"data_table":
			return [_world.data_table._root]
		"settings":
			return [_menu._settings_overlay]
		"controls_help":
			return [_world.controls_help._root]
		"bus_lines":
			return [_world.bus_overlay._overview_root]
		"loans":
			return [_world.loans_panel]
		"locate":
			return [_world.locate_panel]
		"maintenance":
			return [_world.maintenance_panel]
		"land_value":
			return [_world.land_value_panel]
		"achievements":
			return [_world.achievements_panel]
		"first_hour":
			return [_world.first_hour_guide]
		"photo_mode":
			return [_world.photo_mode._root]
		"production_panel", "season_panel", "age_roadmap_panel", "service_staffing_panel", "construction_queue_panel", "events_summary_panel", "budget_breakdown", "happiness_breakdown", "district_budget", "zone_mix", "zone_growth", "demand", "dashboard_index", "district_policy", "placement_stats", "policy_editor", "blueprint_browser", "settlement_screen", "settlement_editor", "time_vote", "server_status", "content_browser", "mp_recipe_panel", "mp_road_width_panel", "mp_move_panel":
			return [_standalone[0]] if not _standalone.is_empty() else []
		"minimap":
			return [_world.minimap]
		"campaign":
			return [_world.campaign_panel]
		"research":
			return [_world.research_panel]
	return []


# --- audit ---------------------------------------------------------------


func _audit(scene_name: String, root: Node) -> void:
	_scenes += 1
	if root == null or not is_instance_valid(root):
		_fail(scene_name, "<root>", "missing panel root")
		return
	var focusables := _collect_focusables(root)
	_controls += focusables.size()
	if focusables.is_empty():
		if EXPECTED_EMPTY_SCENES.has(scene_name):
			return
		_fail(scene_name, str(root.name), "no focusable controls")
		return
	for control in focusables:
		_check_container_state(scene_name, control)
		_check_neighbor(scene_name, control, "top", control.focus_neighbor_top)
		_check_neighbor(scene_name, control, "bottom", control.focus_neighbor_bottom)
		_check_neighbor(scene_name, control, "left", control.focus_neighbor_left)
		_check_neighbor(scene_name, control, "right", control.focus_neighbor_right)
		_check_neighbor(scene_name, control, "next", control.focus_next)
		_check_neighbor(scene_name, control, "previous", control.focus_previous)
	_check_ring(scene_name, focusables, true)
	_check_ring(scene_name, focusables, false)
	await _audit_focus_styles(scene_name, root, focusables)


func _collect_focusables(root: Node) -> Array[Control]:
	var found: Array[Control] = []
	_collect_into(root, found)
	return found


func _collect_into(node: Node, found: Array[Control]) -> void:
	if node is Control and _is_focusable(node):
		found.append(node)
	for child in node.get_children():
		_collect_into(child, found)


func _is_focusable(control: Control) -> bool:
	if control == null or not is_instance_valid(control):
		return false
	if control.focus_mode != Control.FOCUS_ALL:
		return false
	if not control.is_visible_in_tree():
		return false
	if control is BaseButton and (control as BaseButton).disabled:
		return false
	return true


func _check_container_state(scene_name: String, control: Control) -> void:
	var node: Node = control
	while node != null:
		if node is Control:
			var ancestor := node as Control
			if not ancestor.is_visible_in_tree():
				_fail(
					scene_name,
					_label(control),
					"focusable control is inside an invisible container (%s)" % _label(ancestor)
				)
				return
			if ancestor is BaseButton and (ancestor as BaseButton).disabled:
				_fail(
					scene_name,
					_label(control),
					"focusable control is inside a disabled container (%s)" % _label(ancestor)
				)
				return
		node = node.get_parent()


func _audit_focus_styles(
	scene_name: String, root: Node, focusables: Array[Control]
) -> void:
	var ui_theme = get_node_or_null("/root/UiTheme")
	if ui_theme == null:
		_fail(scene_name, "<root>", "UiTheme autoload missing for focus style audit")
		return
	var original_theme: Theme = null
	if root is Control:
		original_theme = (root as Control).theme
	for mode in Design.MODES:
		ui_theme.apply_mode(mode)
		if root is Control and original_theme == null:
			(root as Control).theme = ui_theme.applied_theme
		if _world != null and is_instance_valid(_world) and _world.has_method("_apply_hud_theme"):
			_world._apply_hud_theme()
		await get_tree().process_frame
		for control in focusables:
			if not is_instance_valid(control):
				_fail(scene_name, "<freed>", "focusable control freed during %s audit" % mode)
				continue
			_check_focus_visual(scene_name, root, control, mode)
	ui_theme.apply_mode(Design.MODE_DARK)
	if root is Control and original_theme == null:
		(root as Control).theme = ui_theme.applied_theme
	if _world != null and is_instance_valid(_world) and _world.has_method("_apply_hud_theme"):
		_world._apply_hud_theme()
	await get_tree().process_frame


func _check_focus_visual(
	scene_name: String, root: Node, control: Control, mode: String
) -> void:
	var direct_reason := ""
	var direct_attempted := _draws_focus_stylebox(control)
	if direct_attempted:
		var sb: StyleBox = control.get_theme_stylebox("focus")
		direct_reason = _stylebox_focus_reason(sb, _backdrop_for(control, mode))
		if direct_reason.is_empty():
			return
	var overlay := _overlay_focus_result(control, root, mode)
	if bool(overlay.get("ok", false)):
		return
	if _custom_draw_focus_ok(control):
		return
	var reason := direct_reason
	if reason.is_empty():
		reason = str(overlay.get("reason", ""))
	if reason.is_empty():
		reason = "no visible focus style"
	_fail(scene_name, _label(control), "focus style %s: %s" % [mode, reason])


func _draws_focus_stylebox(control: Control) -> bool:
	return control is BaseButton or control is LineEdit \
		or control is TextEdit or control is RichTextLabel \
		or control is ItemList or control is Tree or control is TabBar \
		or control is ScrollContainer or control is HSlider \
		or control is VSlider


func _stylebox_focus_reason(sb: StyleBox, backdrop: Color) -> String:
	if sb == null:
		return "missing focus style"
	if sb is StyleBoxEmpty:
		return "empty focus stylebox"
	if sb is StyleBoxFlat:
		var flat := sb as StyleBoxFlat
		var border_widths := flat.border_width_left + flat.border_width_top \
			+ flat.border_width_right + flat.border_width_bottom
		var has_border := border_widths > 0 and flat.border_color.a > 0.01
		var has_fill := flat.bg_color.a > 0.01
		if not has_border and not has_fill:
			return "zero-width/transparent focus stylebox"
		var best := 0.0
		if has_border:
			best = maxf(
				best,
				_contrast_ratio(_blend_over(flat.border_color, backdrop), backdrop)
			)
		if has_fill:
			best = maxf(
				best,
				_contrast_ratio(_blend_over(flat.bg_color, backdrop), backdrop)
			)
		if best < 3.0:
			return "focus contrast %.2f:1 below 3.0:1" % best
		return ""
	if sb is StyleBoxTexture:
		if (sb as StyleBoxTexture).texture != null:
			return ""
		return "focus texture is empty"
	return "unsupported focus stylebox type %s" % sb.get_class()


func _backdrop_for(control: Control, mode: String) -> Color:
	var palette: Dictionary = Design.palette_for(mode)
	var fallback: Color = palette.get("surface", Design.SURFACE)
	var own := _resting_stylebox(control)
	if own != null:
		var own_bg := _stylebox_bg(own)
		if own_bg.a >= 0.5:
			return _blend_over(own_bg, fallback)
	var node := control.get_parent()
	while node != null:
		if node is PanelContainer or node is Panel:
			var panel_sb: StyleBox = (node as Control).get_theme_stylebox("panel")
			if panel_sb != null:
				var panel_bg := _stylebox_bg(panel_sb)
				if panel_bg.a > 0.05:
					return _blend_over(panel_bg, palette.get("bg", Design.BG))
		node = node.get_parent()
	return fallback


func _resting_stylebox(control: Control) -> StyleBox:
	if control is BaseButton or control is LineEdit or control is TextEdit:
		if control.has_theme_stylebox("normal"):
			return control.get_theme_stylebox("normal")
	return null


func _stylebox_bg(sb: StyleBox) -> Color:
	if sb is StyleBoxFlat:
		return (sb as StyleBoxFlat).bg_color
	return Color(0, 0, 0, 0)


func _blend_over(color: Color, backdrop: Color) -> Color:
	var a := clampf(color.a, 0.0, 1.0)
	return Color(
		color.r * a + backdrop.r * (1.0 - a),
		color.g * a + backdrop.g * (1.0 - a),
		color.b * a + backdrop.b * (1.0 - a),
		1.0
	)


func _contrast_ratio(left: Color, right: Color) -> float:
	var lum_left := _relative_luminance(left)
	var lum_right := _relative_luminance(right)
	var hi := maxf(lum_left, lum_right)
	var lo := minf(lum_left, lum_right)
	return (hi + 0.05) / (lo + 0.05)


func _relative_luminance(color: Color) -> float:
	return 0.2126 * _linear_channel(color.r) \
		+ 0.7152 * _linear_channel(color.g) \
		+ 0.0722 * _linear_channel(color.b)


func _linear_channel(value: float) -> float:
	var channel := clampf(value, 0.0, 1.0)
	if channel <= 0.04045:
		return channel / 12.92
	return pow((channel + 0.055) / 1.055, 2.4)


func _find_focus_ring(root: Node) -> Control:
	if root == null or not is_instance_valid(root):
		return null
	# A scene root can host its external overlay ring beside the panel we are
	# auditing (for example the main menu owns the ring for its Settings
	# overlay). Walk up to the top-level audited node and search there.
	var top: Node = root
	while top.get_parent() != null and top.get_parent() != self:
		top = top.get_parent()
	var candidates: Array[Node] = [root]
	if top != root:
		candidates.append(top)
	for candidate in candidates:
		if candidate == null or not is_instance_valid(candidate):
			continue
		var maybe = candidate.get("_focus_ring")
		if maybe is Control and (maybe as Control) != root:
			return maybe as Control
		if candidate is Control and candidate.has_method("focus_ring_node"):
			var via_method = candidate.call("focus_ring_node")
			if via_method is Control:
				return via_method as Control
		for node in candidate.find_children("*", "", true, false):
			if node is Control:
				var lower := str(node.name).to_lower()
				if lower.contains("focusring") or lower.contains("focus_ring"):
					return node as Control
	return null


func _overlay_focus_result(control: Control, root: Node, mode: String) -> Dictionary:
	var ring := _find_focus_ring(root)
	if ring == null:
		return {"attempted": false, "ok": false, "reason": ""}
	control.grab_focus()
	var ok := false
	var reason := "focus ring overlay did not appear"
	if is_instance_valid(ring) and ring.is_visible_in_tree():
		if ring is Panel or ring is PanelContainer:
			var sb: StyleBox = ring.get_theme_stylebox("panel")
			reason = _stylebox_focus_reason(sb, _backdrop_for(control, mode))
			ok = reason.is_empty()
		elif _has_focus_draw(ring):
			ok = true
			reason = ""
	if control.has_focus():
		control.release_focus()
	return {"attempted": true, "ok": ok, "reason": reason}


func _has_focus_draw(ring: Control) -> bool:
	if not ring.get_signal_connection_list("draw").is_empty():
		return true
	var script = ring.get_script()
	if script is GDScript:
		return (script as GDScript).source_code.contains("func _draw")
	return false


func _custom_draw_focus_ok(control: Control) -> bool:
	var script = control.get_script()
	if not (script is GDScript):
		return false
	var source: String = (script as GDScript).source_code
	return source.contains("func _draw(") and source.contains("has_focus()") \
		and (source.contains("focus") or source.contains("FOCUS"))


func _check_neighbor(
	scene_name: String, control: Control, side: String, path: NodePath
) -> void:
	if path.is_empty():
		return
	var target := control.get_node_or_null(path)
	if target == null:
		_fail(scene_name, _label(control), "focus_neighbor_%s points to a missing node" % side)
		return
	if not (target is Control):
		_fail(scene_name, _label(control), "focus_neighbor_%s is not a Control" % side)
		return
	var target_control := target as Control
	if not _is_focusable(target_control):
		_fail(
			scene_name,
			_label(control),
			"focus_neighbor_%s points to a non-focusable control (%s)" % [side, _label(target_control)]
		)


func _check_ring(scene_name: String, focusables: Array[Control], forward: bool) -> void:
	var first := focusables[0]
	var order := {}
	for index in focusables.size():
		order[focusables[index]] = index
	var seen := {}
	var current := first
	for step in focusables.size():
		if seen.has(current):
			_ring_failed = true
			_fail(
				scene_name,
				_label(current),
				"ring repeats after %d of %d controls" % [step, focusables.size()]
			)
			_report_unreachable(scene_name, focusables, seen)
			return
		seen[current] = step
		var next := _ring_step(current, focusables, order, forward)
		if next == null:
			_ring_failed = true
			_fail(
				scene_name,
				_label(current),
				"ring dead end after %d of %d controls" % [step, focusables.size()]
			)
			_report_unreachable(scene_name, focusables, seen)
			return
		if not order.has(next):
			_ring_failed = true
			_fail(
				scene_name,
				_label(current),
				"ring leaves the panel to %s" % _label(next)
			)
			_report_unreachable(scene_name, focusables, seen)
			return
		current = next
	if current != first:
		_ring_failed = true
		_fail(
			scene_name,
			_label(first),
			"ring does not return to the first control after %d steps" % focusables.size()
		)
	_report_unreachable(scene_name, focusables, seen)


func _ring_step(
	control: Control, focusables: Array[Control], order: Dictionary, forward: bool
) -> Control:
	var explicit: NodePath = control.focus_next if forward else control.focus_previous
	if not explicit.is_empty():
		var target := control.get_node_or_null(explicit)
		if target is Control:
			return target as Control
		return null
	var index: int = order[control]
	var next_index: int = (index + 1) % focusables.size() if forward \
		else (index - 1 + focusables.size()) % focusables.size()
	return focusables[next_index]


func _report_unreachable(scene_name: String, focusables: Array[Control], seen: Dictionary) -> void:
	var missed := 0
	for control in focusables:
		if not seen.has(control):
			missed += 1
			_fail(scene_name, _label(control), "unreachable from the first focusable control")
	_orphans += missed


func _label(control: Control) -> String:
	if control == null or not is_instance_valid(control):
		return "<freed>"
	var parent := control.get_parent()
	var path := str(control.name)
	while parent != null and parent is Control:
		path = str(parent.name) + "/" + path
		parent = parent.get_parent()
	return path


func _scene_owns_standalone_nodes(scene_name: String) -> bool:
	return scene_name in [
		"district", "mod_manager", "chat", "production_panel", "season_panel",
		"age_roadmap_panel", "service_staffing_panel", "construction_queue_panel",
		"events_summary_panel", "budget_breakdown", "happiness_breakdown",
		"district_budget", "zone_mix", "zone_growth", "demand",
		"dashboard_index", "district_policy", "placement_stats",
		"policy_editor", "blueprint_browser", "settlement_screen",
		"settlement_editor", "time_vote", "server_status",
		"content_browser", "mp_recipe_panel", "mp_road_width_panel",
		"mp_move_panel",
	]


func _fail(scene_name: String, control_label: String, reason: String) -> void:
	_failures.append("%s:%s reason=%s" % [scene_name, control_label, reason])


func _report() -> void:
	for line in _failures:
		print("FOCUS_AUDIT_FAIL ", line)
	var rings := 0 if _ring_failed else 1
	if _failures.is_empty():
		print(
			"FOCUS_AUDIT status=ok scenes=%d controls=%d rings=1 orphans=0"
			% [_scenes, _controls]
		)
		get_tree().quit(0)
		return
	print(
		"FOCUS_AUDIT status=error scenes=%d controls=%d rings=%d orphans=%d failures=%d"
		% [_scenes, _controls, rings, _orphans, _failures.size()]
	)
	get_tree().quit(1)
