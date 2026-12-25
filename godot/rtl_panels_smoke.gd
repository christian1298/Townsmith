extends Node

## Headless RTL mirroring contract for the sixteen newer F1 dashboard panels
## (docs/16 §11c, docs/102, docs/101).
##
## Boots the real `world_placement.tscn` at 1920×1080 under an isolated data
## directory, opens the F1 dashboard, and feeds every newer panel a
## deterministic populated fixture:
## - dashboard index, demand, budget breakdown, happiness breakdown, production,
##   zone mix, zone growth, district budgets, events summary, construction
##   queue, service staffing, age roadmap, season, loans, maintenance, advisor.
##
## Captures an EN/LTR baseline, an LTR pseudo-locale baseline, then switches an
## RTL language pack on under the same pseudo text and asserts:
## - `_apply_ui_direction` sets/restores every panel root's layout direction;
## - visible controls mirror horizontally inside each panel (rows, columns,
##   action/filter/search bars, details, and header blocks);
## - every panel stays within the dashboard column horizontally and visible
##   interactive controls never overlap or clip;
## - inherently LTR data controls, rows, details, statuses, and inputs keep
##   explicit LTR text/layout direction while localized strings stay
##   bidi-isolated pseudo-RTL;
## - physical left/right pad and keyboard actions mirror (sort/filter cycles and
##   Copy/Export ring switching), focus remains usable, and tab/arrow neighbors
##   stay wired;
## - theme role replay under Light/Dark keeps RTL direction, geometry, and data
##   direction;
## - switching back to EN restores exact panel/control geometry and LTR layout
##   without touching any bridge store checksum.
##
## Run it with:
##   godot --headless --fixed-fps 60 --path godot res://rtl_panels_smoke.tscn \
##     -- --pseudo-rtl=/path/to/pseudo_rtl.json
##
## `scripts/smoke_rtl_panels.sh` builds the pseudo-RTL table with
## `scripts/check_pseudo_locale.py --rtl` and asserts:
##   RTL_PANELS status=ok checks=<n> panels=16 rtl=1 en=1 layout=1 data=1 \
##     focus=1 pad=1 theme=1 restore=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")
const MenuSettings = preload("res://menu_settings.gd")
const AdvisorHistory = preload("res://advisor_history.gd")
const Design = preload("res://ui_theme.gd")

const PACK_DIR_NAME := "rtl_panels_packs"
const VIEWPORT := Vector2i(1920, 1080)
const SEED := 2026
const SCREEN_W := 1920.0
const PANEL_NAMES := [
	"dashboard_index", "demand", "budget", "happiness", "production",
	"zone_mix", "zone_growth", "district_budget", "events_summary",
	"construction_queue", "service_staffing", "age_roadmap", "season",
	"loans", "maintenance", "advisor",
]

var _checks := 0
var _failures: PackedStringArray = PackedStringArray()
var _pseudo: Dictionary = {}
var _pack_dir := ""
var _world
var _fixture_core
var _en_capture: Dictionary = {}
var _pseudo_ltr_capture: Dictionary = {}
var _rtl_capture: Dictionary = {}
var _en_panel_rects: Dictionary = {}
var _checksums_before: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_window().size = VIEWPORT
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _arg_value(args: PackedStringArray, prefix: String) -> String:
	for arg in args:
		if arg.begins_with(prefix):
			return arg.trim_prefix(prefix)
	return ""


func _frames(count: int = 2) -> void:
	for _index in count:
		await get_tree().process_frame


func _reset_scroll() -> void:
	if _world != null and _world.dashboard_scroll != null:
		_world.dashboard_scroll.scroll_horizontal = 0
		_world.dashboard_scroll.scroll_vertical = 0


func _rect(control) -> Rect2:
	if control == null or not (control is Control) or not is_instance_valid(control):
		return Rect2()
	return (control as Control).get_global_rect()


func _mirrored_x(en: Rect2, rtl: Rect2, panel_width: float, tolerance := 2.0) -> bool:
	var expected := panel_width - (en.position.x + en.size.x)
	return absf(rtl.position.x - expected) <= tolerance \
		and absf(rtl.size.x - en.size.x) <= tolerance


func _write_pack(path: String, data: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(data))
	file.close()


func _remove_dir_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		var child := path.path_join(name)
		if dir.current_is_dir():
			_remove_dir_tree(child)
		else:
			DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _load_pseudo() -> void:
	var path := _arg_value(OS.get_cmdline_user_args(), "--pseudo-rtl=")
	_check(not path.is_empty(), "pseudo.path")
	if path.is_empty() or not FileAccess.file_exists(path):
		_check(false, "pseudo.file")
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	_check(parsed is Dictionary, "pseudo.parse")
	if not parsed is Dictionary:
		return
	_pseudo = parsed
	_check(not _pseudo.is_empty(), "pseudo.nonempty")
	var sample := str(_pseudo.get("base.ui.age_roadmap.title", ""))
	_check(
		sample.begins_with("\u2067") and sample.ends_with("\u2069")
		and sample.contains("\u200f"),
		"pseudo.bidi"
	)
	_check(not str(_pseudo.get("base.ui.zone_growth.title", "")).is_empty(), "pseudo.panel_keys")


func _setup_pack_dir() -> void:
	_pack_dir = OS.get_user_data_dir().path_join(PACK_DIR_NAME)
	_remove_dir_tree(_pack_dir)
	DirAccess.make_dir_recursive_absolute(_pack_dir)
	_write_pack(_pack_dir.path_join("ar.json"), {
		"code": "ar",
		"name": "RTL panels smoke",
		"version": 1,
		"direction": "rtl",
		"keys": {"base.ui.menu.title": "RTL panels smoke"},
	})
	WorldI18n.set_language_pack_dir(_pack_dir, true)


func _panel(name: String):
	match name:
		"dashboard_index": return _world.dashboard_index
		"demand": return _world.demand_panel
		"budget": return _world.budget_panel
		"happiness": return _world.happiness_panel
		"production": return _world.production_panel
		"zone_mix": return _world.zone_mix_panel
		"zone_growth": return _world.zone_growth_panel
		"district_budget": return _world.district_budget_panel
		"events_summary": return _world.events_summary_panel
		"construction_queue": return _world.construction_queue_panel
		"service_staffing": return _world.service_staffing_panel
		"age_roadmap": return _world.age_roadmap_panel
		"season": return _world.season_panel
		"loans": return _world.loans_panel
		"maintenance": return _world.maintenance_panel
		"advisor": return _world.advisor_panel
	return null


func _panels() -> Array:
	var result: Array = []
	for name in PANEL_NAMES:
		result.append([name, _panel(name)])
	return result


func _capture_checksums() -> Dictionary:
	return {
		"placement": str(_world.core.world_placement_checksum()),
		"construction": str(_world.core.construction_checksum()),
		"population": str(_world.core.population_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"services": str(_world.core.services_checksum()),
		"utilities": str(_world.core.utilities_checksum()),
	}


func _visible_descendant_controls(panel: Control) -> Array:
	var result: Array = []
	for node in panel.find_children("*", "Control", true, false):
		var control: Control = node as Control
		if control == null or not is_instance_valid(control):
			continue
		if not control.is_visible_in_tree() or control.modulate.a <= 0.001:
			continue
		var rect := control.get_global_rect()
		if rect.size.x <= 0.001 or rect.size.y <= 0.001:
			continue
		result.append(control)
	return result


func _capture_panels() -> Dictionary:
	var result: Dictionary = {}
	for entry in _panels():
		var name := str(entry[0])
		var panel = entry[1]
		if panel == null:
			continue
		var panel_rect := _rect(panel)
		var controls: Dictionary = {}
		for control in _visible_descendant_controls(panel):
			var rel := Rect2(
				_rect(control).position.x - panel_rect.position.x,
				_rect(control).position.y - panel_rect.position.y,
				_rect(control).size.x,
				_rect(control).size.y
			)
			controls[panel.get_path_to(control)] = rel
		result[name] = {
			"rect": panel_rect,
			"controls": controls,
		}
	return result


func _capture_root_rects() -> Dictionary:
	var result: Dictionary = {}
	for entry in _panels():
		var name := str(entry[0])
		var panel = entry[1]
		if panel != null:
			result[name] = _rect(panel)
	return result


func _data_controls(name: String, panel) -> Array:
	var result: Array = []
	match name:
		"dashboard_index":
			result = [panel._status, panel._live]
			result.append_array(panel._rows)
		"age_roadmap":
			result = [panel._summary, panel._reason, panel._status, panel._live]
			result.append_array(panel._rows)
			for age in panel._detail_by_age.keys():
				result.append(panel._detail_by_age[age])
		"season":
			result = [panel._reason, panel._status, panel._live]
			result.append_array(panel._rows)
			for key in panel._blocks.keys():
				result.append(panel._blocks[key]["detail"])
		"production":
			for control in [
				panel._summary, panel._supplies, panel._waste, panel._recipes,
				panel._filter_status, panel._sort_status, panel._stock_header,
				panel._site_header, panel._overflow, panel._status, panel._hint,
				panel._a11y,
			]:
				result.append(control)
			for key in panel._stock_rows.keys():
				result.append(panel._stock_rows[key]["button"])
				result.append(panel._stock_rows[key]["detail"])
			for entry in panel._site_blocks:
				result.append(entry["button"])
				result.append(entry["detail"])
		"service_staffing":
			for control in [
				panel._summary, panel._filter_note, panel._reason,
				panel._status, panel._live,
			]:
				result.append(control)
			result.append_array(panel._rows)
			result.append_array(panel._details)
		"construction_queue":
			for control in [
				panel._summary, panel._phases, panel._reason, panel._overflow,
				panel._hint, panel._status, panel._live,
			]:
				result.append(control)
			result.append_array(panel._rows)
		"events_summary":
			for control in [
				panel._summary, panel._overflow, panel._status, panel._live,
			]:
				result.append(control)
			result.append_array(panel._rows)
			result.append_array(panel._details)
		"budget":
			for control in [panel._period, panel._total, panel._status, panel._live]:
				result.append(control)
			result.append_array(panel._rows)
			for key in panel._row_blocks.keys():
				var contributors: VBoxContainer = panel._row_blocks[key]["contributors"]
				for child in contributors.get_children():
					if child is Control:
						result.append(child)
		"happiness":
			for control in [
				panel._overall, panel._counts, panel._top_driver,
				panel._status, panel._live,
			]:
				result.append(control)
			result.append_array(panel._rows)
			for key in panel._row_blocks.keys():
				result.append(panel._row_blocks[key]["detail"])
		"district_budget":
			for control in [
				panel._scope, panel._reason, panel._overflow, panel._status,
				panel._live,
			]:
				result.append(control)
			for entry in panel._pool:
				result.append(entry["button"])
				var details: VBoxContainer = entry["details"]
				for child in details.get_children():
					if child is Control:
						result.append(child)
		"zone_mix":
			for control in [
				panel._scope, panel._total, panel._mix, panel._status, panel._live,
			]:
				result.append(control)
			result.append_array(panel._rows)
		"zone_growth":
			for control in [
				panel._summary, panel._reasons, panel._candidate_label,
				panel._reason_label, panel._grow_button, panel._status,
				panel._live, panel._confirm_label,
			]:
				result.append(control)
		"demand":
			result.append_array(panel._rows)
			result.append_array(panel._details)
			for control in [
				panel._hints_header, panel._hints_legend, panel._hints_reason,
				panel._status, panel._live,
			]:
				result.append(control)
		"advisor":
			result = [
				panel._history_summary, panel._muted_summary,
				panel._history_status, panel._status, panel._live,
			]
			result.append_array(panel._rows)
			result.append_array(panel._history_buttons)
			result.append_array(panel._muted_buttons)
		"loans":
			for control in [
				panel._summary, panel._reason, panel._status, panel._live,
				panel._confirm_label, panel._confirm_treasury,
				panel._confirm_principal, panel._amount_label,
				panel._confirm_error, panel._borrow_unavailable,
				panel._borrow_label, panel._borrow_rate, panel._borrow_payment,
				panel._borrow_total, panel._borrow_limit,
				panel._borrow_treasury, panel._borrow_amount_label,
				panel._borrow_error,
			]:
				result.append(control)
			for widget in panel._row_widgets:
				for key in ["title", "detail1", "detail2", "detail3", "button"]:
					result.append(widget[key])
		"maintenance":
			for control in [
				panel._eligible_label, panel._cost_label, panel._skips_label,
				panel._reason_label, panel._status, panel._live,
				panel._confirm_label,
			]:
				result.append(control)
	var filtered: Array = []
	for control in result:
		if control is Control:
			filtered.append(control)
	return filtered


func _input_controls(name: String, panel) -> Array:
	match name:
		"production":
			return [panel._search_edit]
		"loans":
			return [panel._amount_edit, panel._borrow_amount_edit]
	return []


func _populate_panels() -> void:
	if _world == null:
		return
	if _fixture_core == null:
		_fixture_core = TownsmithCore.new()
	# Dashboard sections index.
	_world.dashboard_index.refresh([
		{"id": "demand", "label": "Demand & capacity", "enabled": true, "target": "Demand"},
		{"id": "budget", "label": "Budget breakdown", "enabled": true, "target": "Budget"},
		{"id": "loans", "label": "Loans & debt", "enabled": true, "target": "Loans"},
		{"id": "advisor", "label": "Advisor actions", "enabled": false, "reason": "No advice available."},
	])
	# Age roadmap (real bridge fixture).
	_world.age_roadmap_panel.refresh(
		_fixture_core.progression_state(SEED),
		_fixture_core.starter_library(SEED)
	)
	# Season & weather (real bridge fixture).
	var current_weather: Dictionary = _fixture_core.weather_sim_for_day(0, SEED, true)
	var forecast: Array = []
	for offset in range(1, 4):
		forecast.append(_fixture_core.weather_sim_for_day(offset, SEED, true))
	_world.season_panel.refresh(current_weather, forecast, true)
	# Resources & production.
	_world.production_panel.refresh(_production_payload())
	# Service staffing.
	_world.service_staffing_panel.refresh(_service_staffing_payload())
	# Construction queue.
	var queue_payload := _construction_queue_payload()
	_world.construction_queue_panel.refresh(queue_payload[0], queue_payload[1])
	# City events summary.
	_world.events_summary_panel.refresh(_events_summary_payload())
	# Budget breakdown.
	_world.budget_panel.refresh(_budget_payload())
	# Happiness breakdown.
	_world.happiness_panel.refresh(_happiness_payload())
	# District budgets.
	_world.district_budget_panel.refresh(_district_budget_payload())
	# Zone mix.
	_world.zone_mix_panel.refresh(_zone_mix_payload(), -1)
	# Zone growth readiness + plan.
	_world.zone_growth_panel.refresh(
		_zone_growth_payload(), _zone_growth_plan_payload()
	)
	# Demand & capacity.
	_world.demand_panel.refresh(_demand_city_payload(), _demand_utilities_payload())
	# Advisor actions + acknowledged history/muted rows.
	_world.advisor_panel.refresh(_advisor_messages(), {})
	# Loans & debt.
	_world.loans_panel.refresh(_loans_payload())
	# Maintenance.
	_world.maintenance_panel.refresh(_maintenance_payload())


func _seed_advisor_history() -> void:
	var panel = _world.advisor_panel
	if panel == null:
		return
	var entries: Array = [
		AdvisorHistory.entry_for("ack", "city.vacant_homes|warning|focus_placement:3", 1, "08:00"),
		AdvisorHistory.entry_for("dismiss", "city.water_shortage|warning|utility_lines", 2, "09:30"),
		AdvisorHistory.entry_for("ack", "city.debt|warning|none", 3, "10:15"),
	]
	var saved: Dictionary = AdvisorHistory.save_state([], entries, panel.history_path(), [])
	_check(bool(saved.get("ok", false)), "fixture.advisor_history_save")
	panel.reload_history()
	_check(panel.history_count() == entries.size(), "fixture.advisor_history_load")


func _reset_panels_presentation() -> void:
	for entry in _panels():
		var name := str(entry[0])
		var panel = entry[1]
		if panel == null:
			continue
		match name:
			"age_roadmap", "season", "events_summary", "budget", "happiness", \
					"demand", "loans", "maintenance":
				if panel.has_method("reset_sort"):
					panel.reset_sort(false)
			"production":
				if panel.has_method("select_sort"):
					panel.select_sort("default")
			"construction_queue":
				if panel.has_method("select_sort"):
					panel.select_sort("default")
				if panel.has_method("select_filter"):
					panel.select_filter("all")
			"service_staffing":
				if panel.has_method("select_filter"):
					panel.select_filter("all")
	if _world.advisor_panel != null:
		_world.advisor_panel.reset_history_sort()
		if _world.advisor_panel.has_method("select_history_sort"):
			_world.advisor_panel.select_history_sort("default", false)
	if _world.loans_panel != null:
		if _world.loans_panel.has_method("cancel_confirm"):
			_world.loans_panel.cancel_confirm()
		if _world.loans_panel.has_method("cancel_borrow"):
			_world.loans_panel.cancel_borrow()
		_world.loans_panel._reset_confirm()
		_world.loans_panel._reset_borrow()
	if _world.zone_growth_panel != null:
		_world.zone_growth_panel.dismiss_confirm()
	if _world.maintenance_panel != null:
		_world.maintenance_panel.dismiss_confirm()
	var owner := get_viewport().gui_get_focus_owner()
	if owner != null:
		owner.release_focus()


# --- deterministic populated fixtures --------------------------------------

func _production_payload() -> Dictionary:
	return {
		"ok": true, "seed": SEED, "open": true, "empty": false,
		"site_count": 3, "shown_sites": 3, "overflow_sites": 0,
		"working_sites": 1, "stalled_sites": 1, "no_worker_sites": 1,
		"total_workers": 6, "total_slots": 12, "materials_stock": 50000,
		"stockpile": [
			{
				"id": "wood", "key": "wood", "name_key": "base.ui.production.resource.wood",
				"name": "Wood", "unit": "units", "available": true, "missing": false,
				"status": "surplus", "amount": 120.0, "produced_per_day": 16.0,
				"consumed_per_day": 0.0, "net_per_day": 16.0,
			},
			{
				"id": "food", "key": "food", "name_key": "base.ui.production.resource.food",
				"name": "Food", "unit": "units", "available": true, "missing": false,
				"status": "surplus", "amount": 80.0, "produced_per_day": 30.0,
				"consumed_per_day": 20.0, "net_per_day": 10.0,
			},
			{
				"id": "hides", "key": "hides", "name_key": "base.ui.production.resource.hides",
				"name": "Hides", "unit": "units", "available": true, "missing": false,
				"status": "balanced", "amount": 5.0, "produced_per_day": 4.0,
				"consumed_per_day": 4.0, "net_per_day": 0.0,
			},
			{
				"id": "materials", "key": "materials",
				"name_key": "base.ui.production.resource.materials",
				"name": "Materials", "unit": "litres", "available": true,
				"missing": false, "status": "not_modeled", "reason": "rates_not_modeled",
				"amount": 50000.0,
			},
		],
		"sites": [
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
			{
				"placement_id": 3, "name": "Lumber Camp",
				"blueprint_id": "test:lumber", "kind": "lumberjack", "workers": 0,
				"slots": 2, "condition": 1.0, "status": "no_workers",
				"reason": "no_workers",
				"output_per_worker_day": {"wood": 8.0, "food": 0.0, "hides": 0.0},
				"output_per_day": {"wood": 0.0, "food": 0.0, "hides": 0.0},
				"produced_per_day": 0.0, "lifetime_produced": 0.0,
				"stock": null, "stock_tracked": false,
			},
		],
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


func _service_staffing_payload() -> Dictionary:
	var kinds: Array = []
	var sites: Array = []
	var statuses := ["staffed", "short", "empty", "unavailable"]
	var names := ["school", "clinic", "fire", "police"]
	var required := [2, 3, 4, 0]
	var assigned := [2, 1, 0, 0]
	var ratios := [1.0, 1.0 / 3.0, 0.0, 0.0]
	var supplies := [1.0, 0.5, 0.0, 0.0]
	var uncovered := [1, 2, 3, 0]
	for index in 4:
		kinds.append({
			"kind": names[index], "available": index != 3,
			"sites": 1, "operational": 1 if index != 3 else 0,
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
				"understaffed" if index == 1 else ("no_workers" if index == 2 else "")
			),
			"build_days_remaining": 1.5 if index == 3 else 0.0,
		})
	return {
		"ok": true, "seed": SEED, "open": true, "workers_available": true,
		"available": true, "reason": "", "population": 5, "city_workers": 5,
		"counts": {
			"sites": 4, "operational": 3, "incomplete": 1,
			"required_staff": 9, "assigned_staff": 3, "staffed_kinds": 1,
			"short_kinds": 1, "empty_kinds": 1, "uncovered_buildings": 6,
			"shortage_kinds": ["clinic", "fire"],
		},
		"kinds": kinds, "sites": sites, "checksum": "0000000000000000",
	}


func _construction_queue_payload() -> Array:
	var sites := [
		{
			"id": 9, "phase": "complete", "phase_progress": 1.0, "progress": 1.0,
			"complete": true, "materials_required": 100,
			"materials_delivered": 100, "crew_required": 0,
			"crew_assigned": 0, "trade": "engineer",
		},
		{
			"id": 7, "phase": "envelope", "phase_progress": 0.1, "progress": 0.1,
			"complete": false, "stall_reason": "materials", "eta_s": 99.0,
			"materials_required": 200, "materials_delivered": 0,
			"crew_required": 3, "crew_assigned": 0, "trade": "carpenter",
		},
		{
			"id": 4, "phase": "structure", "phase_progress": 0.75, "progress": 0.75,
			"complete": false, "materials_required": 100,
			"materials_delivered": 100, "crew_required": 4,
			"crew_assigned": 4, "trade": "carpenter",
		},
		{
			"id": 5, "phase": "foundation", "phase_progress": 0.25, "progress": 0.25,
			"complete": false, "stall_reason": "payment",
			"payment_stalled": true, "materials_required": 100,
			"materials_delivered": 20, "crew_required": 3,
			"crew_assigned": 2, "trade": "mason",
		},
		{
			"id": 2, "phase": "survey", "phase_progress": 0.5, "progress": 0.5,
			"complete": false, "eta_s": 65.0, "materials_required": 100,
			"materials_delivered": 100, "crew_required": 1,
			"crew_assigned": 1, "trade": "laborer",
		},
	]
	var placements := [
		{"id": 2, "blueprint_id": "base:cottage", "name": "Cottage"},
		{"id": 4, "blueprint_id": "base:workshop", "name": "Workshop"},
		{"id": 5, "blueprint_id": "base:cottage", "name": "Cottage"},
		{"id": 7, "blueprint_id": "base:workshop", "name": "Workshop"},
		{"id": 9, "blueprint_id": "base:cottage", "name": "Cottage"},
	]
	return [
		{"ok": true, "count": sites.size(), "sites": sites, "checksum": "0000000000000000"},
		{"ok": true, "placements": placements},
	]


func _events_summary_payload() -> Dictionary:
	return {
		"ok": true, "open": true, "day": 4,
		"active": [
			{"id": 10, "kind": "festival", "start_day": 2, "end_day": 8, "happiness_per_day": 0.15},
			{"id": 3, "kind": "market", "start_day": 1, "end_day": 5, "happiness_per_day": 0.08},
		],
		"upcoming": [
			{"id": 20, "kind": "fair", "start_day": 9, "end_day": 13, "happiness_per_day": 0.12},
			{"id": 2, "kind": "market", "start_day": 6, "end_day": 9, "happiness_per_day": 0.08},
		],
	}


func _budget_payload() -> Dictionary:
	return {
		"ok": true, "open": true, "complete": false,
		"period": {"month_days": 30, "day_of_month": 11, "days_elapsed": 10.5},
		"lines": [
			{"category": "resident_tax", "kind": "income", "available": true, "amount": 4800.0, "contributors": []},
			{"category": "business_tax", "kind": "income", "available": true, "amount": 1200.0, "contributors": []},
			{"category": "settlement_tax", "kind": "income", "available": true, "amount": 300.0, "contributors": []},
			{"category": "refunds", "kind": "income", "available": false, "contributors": []},
			{"category": "wages", "kind": "expense", "available": true, "amount": 6000.0, "contributors": []},
			{"category": "building_upkeep", "kind": "expense", "available": true, "amount": 500.0, "contributors": []},
			{
				"category": "utility_upkeep", "kind": "expense", "available": true,
				"amount": 90.0,
				"contributors": [
					{"id": 7, "label": "power", "amount": 30.0},
					{"id": 3, "label": "water", "amount": 60.0},
				],
			},
			{
				"category": "service_funding", "kind": "expense", "available": true,
				"amount": 240.0,
				"contributors": [
					{"id": 9, "label": "school", "amount": 120.0},
					{"id": 10, "label": "fire", "amount": 60.0},
				],
			},
			{
				"category": "loan_service", "kind": "expense", "available": true,
				"amount": 400.0,
				"contributors": [{"id": 1, "label": "loan", "amount": 400.0}],
			},
			{"category": "construction", "kind": "expense", "available": false, "contributors": []},
		],
		"income_total": 6300.0, "expense_total": 7230.0, "total": -930.0,
	}


func _happiness_payload() -> Dictionary:
	return {
		"ok": true, "available": true, "empty": false,
		"happiness": 0.72, "population": 12, "households": 4,
		"contribution_sum": 0.72, "reconcile": true,
		"exact_count": 5, "diagnostic_count": 13, "factor_count": 18,
		"top_driver": {
			"id": "food", "group": "needs", "exact": true, "label": "Food",
			"unit": "share", "value": 0.8, "weight": 0.2,
			"contribution": 0.16, "status": "good", "available": true,
		},
		"factors": [
			{
				"id": "food", "group": "needs", "exact": true, "label": "Food",
				"unit": "share", "value": 0.8, "weight": 0.2,
				"contribution": 0.16, "status": "good", "available": true,
			},
			{
				"id": "water", "group": "needs", "exact": false, "label": "Water",
				"unit": "share", "value": 0.9, "weight": 0.15,
				"contribution": 0.1, "status": "good", "available": true,
			},
			{
				"id": "employment", "group": "jobs", "exact": true,
				"label": "Employment", "unit": "share", "value": 0.75,
				"weight": 0.2, "contribution": 0.15, "status": "warn",
				"available": true,
			},
		],
	}


func _district_budget_payload() -> Dictionary:
	return {
		"ok": true, "open": true, "month_days": 30,
		"day_of_month": 11, "days_elapsed": 10.5,
		"rows": [
			{
				"kind": "district", "id": 1, "name": "Alpha",
				"completed_buildings": 2,
				"cells": {"residential": 4, "commercial": 1, "industrial": 0, "park": 1},
				"net_contribution": 120.5, "placement_count": 3, "population": 12,
				"resident_tax": 300.0, "business_tax": 100.0,
				"settlement_tax": 0.0, "wages": 40.0, "building_upkeep": 10.0,
				"utility_upkeep": 5.0, "service_funding": 20.0,
				"service_funding_percent": 80.0,
			},
			{
				"kind": "outside", "id": 2, "completed_buildings": 1,
				"cells": {}, "net_contribution": -5.0,
			},
		],
	}


func _zone_mix_payload() -> Dictionary:
	return {
		"ok": true, "count": 13,
		"counts": {
			"residential": 6, "commercial": 2, "industrial": 3, "park": 2,
			"total": 13,
		},
		"mix": {
			"total": 13, "home_cells": 6, "work_cells": 5,
			"home_share": 6.0 / 11.0, "work_share": 5.0 / 11.0,
		},
		"settlements": [],
	}


func _zone_growth_payload() -> Dictionary:
	return {
		"ok": true, "total": 4, "ready": 1, "blocked": 3,
		"truncated": false,
		"reasons": {
			"no_road": 1, "no_demand": 1, "no_water": 1, "no_power": 0, "ready": 1,
		},
		"cells": [],
	}


func _zone_growth_plan_payload() -> Dictionary:
	return {
		"ok": true, "can_grow": true, "status": "ready",
		"starter_id": "base:cottage",
		"candidate": {
			"starter_id": "base:cottage", "blueprint_name": "Cottage",
			"x": 4, "z": 8, "rotation_deg": 0, "installment_cost": 1200.0,
		},
	}


func _demand_city_payload() -> Dictionary:
	return {
		"ok": true, "population": 120, "housing_capacity": 100,
		"jobs": 100, "employed": 100, "unemployed": 0,
	}


func _demand_utilities_payload() -> Dictionary:
	return {
		"ok": true, "open": true,
		"water_demand": 300.0, "water_capacity": 300.0, "water_served": 45.0,
		"power_demand": 300.0, "power_capacity": 45.0, "power_served": 45.0,
	}


func _advisor_messages() -> Array:
	return [
		{
			"code": "city.vacant_homes", "severity": "warning",
			"title": "Vacant homes", "detail": "Homes are waiting for residents.",
			"params": {},
		},
		{
			"code": "city.water_shortage", "severity": "critical",
			"title": "Water shortage", "detail": "Water coverage is low.",
			"params": {},
		},
		{
			"code": "city.construction_active", "severity": "info",
			"title": "Construction active", "detail": "Crews are working.",
			"params": {},
		},
	]


func _loan_row(index: int, principal: float, balance: float, interest: float, payoff: int) -> Dictionary:
	return {
		"index": index, "principal": principal, "balance": balance,
		"rate_per_day": 0.0005, "payment_per_day": 100.0,
		"interest_per_day": interest, "next_payment": interest + minf(100.0, balance),
		"remaining_days": 100.0, "projected_interest": balance * 0.1,
		"total_remaining": balance * 1.1, "payoff_day": payoff,
	}


func _loans_payload() -> Dictionary:
	return {
		"ok": true, "open": true, "balance": 120000.0, "bankrupt": false,
		"can_borrow": true, "loan_rate_per_day": 0.0005,
		"loan_term_days": 365.0, "max_loan": 250000.0,
		"max_total_debt": 500000.0, "max_loans": 8, "debt": 87000.0,
		"loan_count": 5,
		"loans": [
			_loan_row(3, 30000.0, 7000.0, 2.5, 120),
			_loan_row(0, 50000.0, 40000.0, 20.0, 200),
			_loan_row(4, 10000.0, 25000.0, 1.0, 400),
			_loan_row(1, 20000.0, 5000.0, 12.5, 80),
			_loan_row(2, 60000.0, 10000.0, 5.0, 150),
		],
	}


func _maintenance_payload() -> Dictionary:
	return {
		"ok": true, "found": true, "count": 6, "eligible": 6,
		"cost": 225.0, "total_cost": 225.0, "balance": 1000.0,
		"treasury_open": true, "affordable": true, "can_repair": true,
		"code": "", "monthly_income_gain": 3.0,
		"skips": {"not_complete": 0, "at_full_condition": 0}, "skipped": 0,
		"items": [
			{"id": 3, "name": "Depot 10", "condition_before": 0.5, "cost": 50.0},
			{"id": 1, "name": "Depot 2", "condition_before": 0.25, "cost": 50.0},
			{"id": 5, "name": "Annex", "condition_before": 0.9, "cost": 10.0},
			{"id": 2},
			{"id": 4, "name": "depot 1", "condition_before": 0.25, "cost": 100.0},
			{"id": 6, "name": "Annex", "condition_before": 0.9, "cost": 10.0},
		],
	}


# --- checks -----------------------------------------------------------------

func _check_data_direction(phase: String) -> void:
	for entry in _panels():
		var name := str(entry[0])
		var panel = entry[1]
		if panel == null:
			_check(false, "%s.%s_panel" % [phase, name])
			continue
		for control in _data_controls(name, panel):
			_check(
				(control as Control).text_direction == Control.TEXT_DIRECTION_LTR,
				"%s.%s_data_ltr" % [phase, name]
			)
		for input in _input_controls(name, panel):
			_check(
				(input as Control).text_direction == Control.TEXT_DIRECTION_LTR
				and (input as Control).layout_direction == Control.LAYOUT_DIRECTION_LTR,
				"%s.%s_input_ltr" % [phase, name]
			)


func _actions_visible(panel) -> bool:
	if panel == null:
		return false
	if panel.has_method("actions_visible"):
		return bool(panel.actions_visible())
	if panel._action_bar == null or not panel._action_bar.visible:
		return false
	for button in [panel._copy_button, panel._export_button]:
		if button == null or not (button as Control).is_visible_in_tree():
			return false
	return true


func _check_actions_visible(phase: String) -> void:
	for entry in _panels():
		var name := str(entry[0])
		var panel = entry[1]
		_check(_actions_visible(panel), "%s.%s_actions_visible" % [phase, name])


func _check_pseudo_bidi(phase: String) -> void:
	for entry in _panels():
		var name := str(entry[0])
		var panel = entry[1]
		var found := false
		for node in panel.find_children("*", "Control", true, false):
			var control: Control = node as Control
			if control == null or not control.is_visible_in_tree():
				continue
			var text := ""
			if control is Label:
				text = (control as Label).text
			elif control is Button:
				text = (control as Button).text
			if text.contains("\u2067") and text.contains("\u2069"):
				found = true
				break
		_check(found, "%s.%s_pseudo_bidi" % [phase, name])


func _check_rtl_layout(capture: Dictionary) -> void:
	var dashboard: Rect2 = _rect(_world.dashboard_panel)
	_check(_world.ui_direction() == "rtl", "rtl.ui_direction")
	_check(_world.hud_root.layout_direction == Control.LAYOUT_DIRECTION_RTL, "rtl.hud_root")
	_check(dashboard.end.x < SCREEN_W * 0.5, "rtl.dashboard_left")
	_check(_world.dashboard_panel.is_layout_rtl(), "rtl.dashboard_inherit")
	for entry in _panels():
		var name := str(entry[0])
		var panel = entry[1]
		if panel == null:
			_check(false, "rtl.%s_panel" % name)
			continue
		_check(
			panel.layout_direction == Control.LAYOUT_DIRECTION_RTL,
			"rtl.%s_root_dir" % name
		)
		_check(panel.is_layout_rtl(), "rtl.%s_inherit" % name)
		var panel_rect: Rect2 = capture[name]["rect"]
		_check(
			panel_rect.position.x >= dashboard.position.x - 1.0
			and panel_rect.end.x <= dashboard.end.x + 1.0,
			"rtl.%s_inside_dashboard" % name
		)
		var pseudo_ltr: Dictionary = _pseudo_ltr_capture[name]["controls"]
		var rtl_controls: Dictionary = capture[name]["controls"]
		_check(not rtl_controls.is_empty(), "rtl.%s_controls_nonempty" % name)
		var moved := 0
		for path in pseudo_ltr.keys():
			if not rtl_controls.has(path):
				_check(false, "rtl.%s_missing_control" % name)
				continue
			var en_rel: Rect2 = pseudo_ltr[path]
			var rtl_rel: Rect2 = rtl_controls[path]
			var panel_width := panel_rect.size.x
			_check(
				_mirrored_x(en_rel, rtl_rel, panel_width),
				"rtl.%s_mirror" % name
			)
			if absf(rtl_rel.position.x - en_rel.position.x) > 1.0:
				moved += 1
			_check(
				rtl_rel.position.x >= -1.0
				and rtl_rel.position.x + rtl_rel.size.x <= panel_width + 1.0,
				"rtl.%s_unclipped" % name
			)
		_check(moved > 0, "rtl.%s_mirrored_controls" % name)
		# No visible interactive controls overlap inside a panel.
		var interactive: Array = []
		for control in _visible_descendant_controls(panel):
			if control is BaseButton or control is LineEdit:
				interactive.append(control)
		var overlap := false
		for i in interactive.size():
			for j in range(i + 1, interactive.size()):
				var a: Rect2 = _rect(interactive[i])
				var b: Rect2 = _rect(interactive[j])
				if a.intersection(b).size.x > 1.0 and a.intersection(b).size.y > 1.0:
					overlap = true
					break
			if overlap:
				break
		_check(not overlap, "rtl.%s_no_overlap" % name)


func _check_restore(capture: Dictionary) -> void:
	_check(_world.ui_direction() == "ltr", "restore.ui_direction")
	_check(_world.hud_root.layout_direction == Control.LAYOUT_DIRECTION_LTR, "restore.hud_root")
	var dashboard: Rect2 = _rect(_world.dashboard_panel)
	_check(absf(dashboard.end.x - (SCREEN_W - 16.0)) <= 1.0, "restore.dashboard_right")
	_check(not _world.dashboard_panel.is_layout_rtl(), "restore.dashboard_ltr")
	for entry in _panels():
		var name := str(entry[0])
		var panel = entry[1]
		if panel == null:
			continue
		_check(
			panel.layout_direction == Control.LAYOUT_DIRECTION_LTR,
			"restore.%s_root_ltr" % name
		)
		_check(not panel.is_layout_rtl(), "restore.%s_inherit_ltr" % name)
		var en_capture: Dictionary = _en_capture[name]
		var restored: Dictionary = capture[name]
		var panel_ok: bool = (
			absf(restored["rect"].position.x - en_capture["rect"].position.x) <= 1.0
			and absf(restored["rect"].position.y - en_capture["rect"].position.y) <= 1.0
			and absf(restored["rect"].size.x - en_capture["rect"].size.x) <= 1.0
			and absf(restored["rect"].size.y - en_capture["rect"].size.y) <= 1.0
		)
		_check(panel_ok, "restore.%s_panel_rect" % name)
		var en_controls: Dictionary = en_capture["controls"]
		var restored_controls: Dictionary = restored["controls"]
		_check(restored_controls.size() == en_controls.size(), "restore.%s_control_count" % name)
		for path in en_controls.keys():
			if not restored_controls.has(path):
				_check(false, "restore.%s_missing_control" % name)
				continue
			var a: Rect2 = en_controls[path]
			var b: Rect2 = restored_controls[path]
			_check(
				absf(a.position.x - b.position.x) <= 1.0
				and absf(a.position.y - b.position.y) <= 1.0
				and absf(a.size.x - b.size.x) <= 1.0
				and absf(a.size.y - b.size.y) <= 1.0,
				"restore.%s_control_rect" % name
			)


func _check_rtl_pad_mirroring() -> void:
	# Every panel owns a focusable Copy/Export action pair. In RTL physical
	# Left from Copy reaches Export (logical next), and physical Right returns.
	for entry in _panels():
		var name := str(entry[0])
		var panel = entry[1]
		if panel == null:
			continue
		var copy_button: Button = panel._copy_button
		var export_button: Button = panel._export_button
		_check(copy_button != null and export_button != null, "pad.%s_buttons" % name)
		if copy_button == null or export_button == null:
			continue
		copy_button.grab_focus()
		_check(copy_button.has_focus(), "pad.%s_copy_focus" % name)
		_check(panel.handle_pad("ui_left"), "pad.%s_left_handled" % name)
		_check(export_button.has_focus(), "pad.%s_left_to_export" % name)
		_check(panel.handle_pad("ui_right"), "pad.%s_right_handled" % name)
		_check(copy_button.has_focus(), "pad.%s_right_to_copy" % name)
	# Sort buttons cycle forward from physical Left in RTL and back from Right.
	for name in [
		"age_roadmap", "season", "production", "construction_queue",
		"events_summary", "budget", "happiness", "demand", "loans", "maintenance",
	]:
		var panel = _panel(name)
		if panel == null:
			continue
		match name:
			"production":
				panel.select_sort("default")
			"construction_queue":
				panel.select_sort("default")
			_:
				panel.reset_sort(false)
		_check(panel.focus_sort(), "pad.%s_sort_focus" % name)
		var before := str(panel.sort_mode())
		_check(before == "default", "pad.%s_sort_default" % name)
		_check(panel.handle_pad("ui_left"), "pad.%s_sort_left" % name)
		_check(str(panel.sort_mode()) != before, "pad.%s_sort_left_advances" % name)
		_check(panel.handle_pad("ui_right"), "pad.%s_sort_right" % name)
		_check(str(panel.sort_mode()) == before, "pad.%s_sort_right_returns" % name)
		if panel.has_method("reset_sort"):
			panel.reset_sort(false)
	# Status filter chips mirror too.
	for name in ["service_staffing", "construction_queue"]:
		var panel = _panel(name)
		if panel == null:
			continue
		panel.select_filter("all")
		if name == "service_staffing":
			_check(panel.focus_filter_mode("all"), "pad.%s_filter_focus" % name)
		else:
			_check(panel.focus_filter(), "pad.%s_filter_focus" % name)
		_check(panel.handle_pad("ui_left"), "pad.%s_filter_left" % name)
		_check(str(panel.filter_mode()) != "all", "pad.%s_filter_left_advances" % name)
		_check(panel.handle_pad("ui_right"), "pad.%s_filter_right" % name)
		_check(str(panel.filter_mode()) == "all", "pad.%s_filter_right_returns" % name)
	# Advisor history sort mirrors direction.
	var advisor = _panel("advisor")
	if advisor != null and advisor.focus_history_sort():
		advisor.select_history_sort("default", false)
		_check(advisor.handle_pad("ui_left"), "pad.advisor_history_left")
		_check(advisor.history_sort_mode() != "default", "pad.advisor_history_advances")
		_check(advisor.handle_pad("ui_right"), "pad.advisor_history_right")
		_check(advisor.history_sort_mode() == "default", "pad.advisor_history_returns")
	# Production search/clear row physical direction: Right from Clear reaches
	# Search (logical left) and Search Left reaches Clear.
	var production = _panel("production")
	if production != null:
		production._clear_button.grab_focus()
		_check(production.handle_pad("ui_right"), "pad.production_clear_right")
		_check(production._search_edit.has_focus(), "pad.production_clear_right_search")
		_check(production.handle_pad("ui_left"), "pad.production_search_left")
		_check(production._clear_button.has_focus(), "pad.production_search_left_clear")
	# Row focus still moves with up/down and stays inside each panel.
	for entry in _panels():
		var name := str(entry[0])
		var panel = entry[1]
		if panel == null:
			continue
		if not panel.has_method("rows"):
			var focusable := 0
			for control in _visible_descendant_controls(panel):
				if (control is BaseButton or control is LineEdit) \
						and (control as Control).focus_mode != Control.FOCUS_NONE:
					focusable += 1
			_check(focusable > 0, "focus.%s_focusable" % name)
			continue
		var rows: Array = panel.rows()
		_check(not rows.is_empty(), "focus.%s_rows" % name)
		if rows.is_empty():
			continue
		var row: Button = rows[0] as Button
		row.grab_focus()
		_check(row.has_focus(), "focus.%s_row_grabs" % name)
		_check(panel.has_row_focus(), "focus.%s_has_row" % name)


func _check_rtl_loan_inputs() -> void:
	var panel = _panel("loans")
	if panel == null:
		return
	# Open the inline repayment confirmation and verify the numeric amount
	# input stays LTR, visible, inside the panel and non-overlapping.
	panel.refresh(_loans_payload())
	await _frames(1)
	panel._open_confirm(0)
	await _frames(2)
	_check(panel.confirm_open(), "loans.confirm_open")
	var confirm_rect := _rect(panel._confirm_box)
	var panel_rect := _rect(panel)
	_check(panel._amount_edit.layout_direction == Control.LAYOUT_DIRECTION_LTR, "loans.amount_layout_ltr")
	_check(panel._amount_edit.text_direction == Control.TEXT_DIRECTION_LTR, "loans.amount_text_ltr")
	_check(panel._amount_edit.is_visible_in_tree(), "loans.amount_visible")
	var edit_rect := _rect(panel._amount_edit)
	_check(
		edit_rect.position.x >= panel_rect.position.x - 1.0
		and edit_rect.end.x <= panel_rect.end.x + 1.0,
		"loans.amount_inside"
	)
	_check(confirm_rect.size.x > 0.0, "loans.confirm_rect")
	panel._amount_edit.text = "1000"
	await _frames(1)
	_check(panel._amount_edit.text == "1000", "loans.amount_value")
	panel._reset_confirm()
	await _frames(1)
	_check(not panel.confirm_open(), "loans.confirm_closed")


func _check_theme_replay() -> void:
	_reset_scroll()
	await _frames(1)
	var before_rects := _capture_root_rects()
	var before_controls: Dictionary = {}
	for entry in _panels():
		var name := str(entry[0])
		var panel = entry[1]
		if panel != null and panel._copy_button != null:
			before_controls[name] = _rect(panel._copy_button)
	var ui_theme = get_node_or_null("/root/UiTheme")
	if ui_theme == null:
		_check(false, "theme.autoload")
		return
	ui_theme.apply_mode(Design.MODE_LIGHT)
	for entry in _panels():
		var name := str(entry[0])
		var panel = entry[1]
		if panel == null:
			continue
		_check(panel.layout_direction == Control.LAYOUT_DIRECTION_RTL, "theme.%s_dir_light" % name)
		_check(panel.is_layout_rtl(), "theme.%s_inherit_light" % name)
		var rect := _rect(panel)
		var before: Rect2 = before_rects[name]
		_check(
			absf(rect.position.x - before.position.x) <= 1.0
			and absf(rect.size.x - before.size.x) <= 1.0,
			"theme.%s_rect_light" % name
		)
		if before_controls.has(name):
			var copy_rect := _rect(panel._copy_button)
			var old_copy: Rect2 = before_controls[name]
			_check(
				absf(copy_rect.position.x - old_copy.position.x) <= 1.0
				and absf(copy_rect.size.x - old_copy.size.x) <= 1.0,
				"theme.%s_action_rect_light" % name
			)
	_check_data_direction("theme_light")
	ui_theme.apply_mode(Design.MODE_DARK)
	await _frames(2)
	for entry in _panels():
		var name := str(entry[0])
		var panel = entry[1]
		if panel == null:
			continue
		_check(panel.layout_direction == Control.LAYOUT_DIRECTION_RTL, "theme.%s_dir_dark" % name)
		_check(panel.is_layout_rtl(), "theme.%s_inherit_dark" % name)
	_check_data_direction("theme_dark")


func _run() -> void:
	_load_pseudo()
	_setup_pack_dir()
	MenuSettings.apply_reduced_motion(true)
	_world = WorldScene.instantiate()
	add_child(_world)
	await _frames(3)
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world._toggle_dashboard()
	await _frames(2)
	_seed_advisor_history()
	_populate_panels()
	await _frames(3)
	_checksums_before = _capture_checksums()
	_check_actions_visible("en")
	_check_data_direction("en")
	_reset_scroll()
	await _frames(1)
	_en_capture = _capture_panels()
	for entry in _panels():
		var name := str(entry[0])
		_check(_en_capture.has(name) and not _en_capture[name]["controls"].is_empty(), "en.%s_controls" % name)
		_en_panel_rects[name] = _en_capture[name]["rect"]

	# LTR pseudo locale proxy baseline (same text lengths as RTL).
	_world.i18n.set_override_table(_pseudo)
	_populate_panels()
	await _frames(3)
	_check(_world.ui_direction() == "ltr", "pseudo_ltr.ui_direction")
	_check_pseudo_bidi("pseudo_ltr")
	_check_data_direction("pseudo_ltr")
	_check_actions_visible("pseudo_ltr")
	_reset_scroll()
	await _frames(1)
	_pseudo_ltr_capture = _capture_panels()

	# RTL pack with the same pseudo text.
	_world.i18n.set_locale("ar")
	await _frames(2)
	_check(_world.i18n.direction() == "rtl", "rtl.pack_direction")
	_populate_panels()
	await _frames(3)
	_check_pseudo_bidi("rtl")
	_check_data_direction("rtl")
	_check_actions_visible("rtl")
	_reset_scroll()
	await _frames(1)
	_rtl_capture = _capture_panels()
	_check_rtl_layout(_rtl_capture)

	# Focus/pad direction mirroring under RTL.
	_check_rtl_pad_mirroring()
	await _check_rtl_loan_inputs()
	_reset_panels_presentation()
	_populate_panels()
	await _frames(2)
	_check_rtl_pad_mirroring()

	# Theme role replay must not overwrite layout or data direction.
	await _check_theme_replay()

	# Restore EN + clear pseudo; exact geometry must return.
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	await _frames(2)
	_reset_panels_presentation()
	_populate_panels()
	await _frames(3)
	_reset_scroll()
	await _frames(1)
	var restored_capture := _capture_panels()
	_check_restore(restored_capture)
	_check_data_direction("restore")
	_check_actions_visible("restore")
	_check(_world.ui_direction() == "ltr", "restore.pack_direction")
	var checksums_after := _capture_checksums()
	for key in _checksums_before.keys():
		_check(
			str(checksums_after.get(key, "")) == str(_checksums_before[key]),
			"readonly.%s" % key
		)

	MenuSettings.apply_reduced_motion(false)
	if _failures.is_empty():
		print(
			"RTL_PANELS status=ok checks=%d panels=16 rtl=1 en=1 layout=1 data=1 focus=1 pad=1 theme=1 restore=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("RTL_PANELS_FAIL %s" % failure)
	print(
		"RTL_PANELS status=error checks=%d failures=%d panels=16"
		% [_checks, _failures.size()]
	)
	get_tree().quit(1)
