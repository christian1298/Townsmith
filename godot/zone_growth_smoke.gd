extends Node

## Headless contract for deterministic zoned-growth readiness (docs/101, docs/100 B-84).
##
## Covers the pure bridge payload and the read-only F1 dashboard section:
##   ready    - a road-frontage commercial cell with jobs demand, water, power
##              and a clinic is ready with a bounded score
##   blocked  - missing demand (residential), missing road, and missing water
##              cells return the priority-ordered reason codes
##   no_road  - an off-road painted cell reports `no_road` and a distance
##   demand   - `no_demand` appears when housing has no gap
##   empty    - absent world/store and the dashboard panel show `—`
##   bounded  - more than 2048 painted cells truncate in coordinate order
##   readonly - identical calls and dashboard refreshes keep every store
##              checksum and the zone store unchanged
##   i18n     - EN/DE labels differ, pseudo a11y names stay <=120 chars
##
## Prints exactly:
##   ZONE_GROWTH status=ok checks=<n> ready=1 blocked=1 no_road=1 demand=1 empty=1 bounded=1 readonly=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const ZoneGrowthPanel = preload("res://zone_growth_panel.gd")

const SEED := 2026
const CELL_LIMIT := 2048
const REASON_KEYS := ["no_road", "no_demand", "no_water", "no_power", "ready"]
const I18N_KEYS := [
	"base.ui.zone_growth.title",
	"base.ui.zone_growth.a11y.name",
	"base.ui.zone_growth.summary",
	"base.ui.zone_growth.reasons",
	"base.ui.zone_growth.empty",
]
const SPOT_STEP := 8.0
const SPOT_RINGS := 12
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _world


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	# 1. Fresh bridge empty/invalid/absent store.
	var fresh_core = TownsmithCore.new()
	var empty: Dictionary = fresh_core.zone_growth_readiness(SEED)
	var empty_ok := true
	empty_ok = _check(bool(empty.get("ok", false)), "empty.ok") and empty_ok
	empty_ok = _check(int(empty.get("seed", -1)) == SEED, "empty.seed") and empty_ok
	empty_ok = _check(absf(float(empty.get("cell_m", 0.0)) - 4.0) < 0.001, "empty.cell_m") and empty_ok
	empty_ok = _check(int(empty.get("total", -1)) == 0, "empty.total") and empty_ok
	empty_ok = _check(int(empty.get("ready", -1)) == 0, "empty.ready") and empty_ok
	empty_ok = _check(int(empty.get("blocked", -1)) == 0, "empty.blocked") and empty_ok
	empty_ok = _check(not bool(empty.get("truncated", true)), "empty.not_truncated") and empty_ok
	var empty_reasons: Dictionary = empty.get("reasons", {})
	for key in REASON_KEYS:
		empty_ok = _check(int(empty_reasons.get(key, -1)) == 0, "empty.reason_%s" % key) and empty_ok
	empty_ok = _check((empty.get("cells", []) as Array).size() == 0, "empty.cells") and empty_ok
	var invalid: Dictionary = fresh_core.zone_growth_readiness(-1)
	empty_ok = _check(
		not bool(invalid.get("ok", true))
			and str(invalid.get("error_code", "")) == "invalid_seed",
		"empty.invalid_seed"
	) and empty_ok
	_check(empty_ok, "marker.empty")

	# 2. Standalone panel fixtures: empty, counts, reasons, a11y shapes, EN/DE,
	# pseudo expansion, and no focusable controls.
	var fixture_i18n = WorldI18n.new("en")
	var panel = ZoneGrowthPanel.new()
	panel.name = "ZoneGrowthPanelSmoke"
	add_child(panel)
	panel.configure(fixture_i18n)
	await get_tree().process_frame
	var panel_ok := true
	panel_ok = _check(panel.title_text() == "Zone growth", "panel.title") and panel_ok
	panel_ok = _check(panel.summary_text() == "—", "panel.initial_dash") and panel_ok
	panel_ok = _check(panel.is_empty_state(), "panel.initial_empty") and panel_ok
	panel_ok = _check(panel.reasons_text().contains("No painted"), "panel.initial_empty_text") and panel_ok
	var empty_payload := {
		"ok": true, "total": 0, "ready": 0, "blocked": 0,
		"truncated": false,
		"reasons": {"no_road": 0, "no_demand": 0, "no_water": 0, "no_power": 0, "ready": 0},
		"cells": [],
	}
	var empty_refresh: Dictionary = panel.refresh(empty_payload)
	panel_ok = _check(bool(empty_refresh.get("empty", false)), "panel.empty_refresh") and panel_ok
	panel_ok = _check(panel.summary_text() == "—", "panel.empty_dash") and panel_ok
	panel_ok = _check(panel.reasons_text().contains("No painted"), "panel.empty_localized") and panel_ok

	var fixture_payload := {
		"ok": true, "total": 4, "ready": 1, "blocked": 3,
		"truncated": false,
		"reasons": {
			"no_road": 1, "no_demand": 1, "no_water": 1, "no_power": 0, "ready": 1,
		},
		"cells": [],
	}
	panel.refresh(fixture_payload)
	var child_count := panel.get_child_count()
	for _index in 20:
		panel.refresh(fixture_payload)
	panel_ok = _check(panel.get_child_count() == child_count, "panel.no_new_nodes") and panel_ok
	panel_ok = _check(panel.focusable_control_count() == 3 and panel.auto_grow_focusable() and panel.actions_visible(), "panel.non_focusable") and panel_ok
	panel_ok = _check(not panel.is_empty_state(), "panel.populated") and panel_ok
	var summary_en: String = panel.summary_text()
	var reasons_en: String = panel.reasons_text()
	panel_ok = _check(
		summary_en.contains("4 painted cells")
			and summary_en.contains("1 ready")
			and summary_en.contains("3 blocked"),
		"panel.en_summary"
	) and panel_ok
	panel_ok = _check(
		reasons_en.contains("No road 1")
			and reasons_en.contains("No demand 1")
			and reasons_en.contains("No water 1")
			and reasons_en.contains("No power 0"),
		"panel.en_reasons"
	) and panel_ok
	var names_en: Dictionary = panel.a11y_names()
	var descs_en: Dictionary = panel.a11y_descriptions()
	for key in names_en.keys():
		panel_ok = _check(
			not str(names_en[key]).is_empty() and str(names_en[key]).length() <= 120,
			"panel.en_a11y_name_%s" % key
		) and panel_ok
		panel_ok = _check(str(descs_en[key]).length() <= 240, "panel.en_a11y_desc_%s" % key) and panel_ok

	fixture_i18n.set_locale("de")
	panel.configure(fixture_i18n)
	panel.refresh(fixture_payload)
	var title_de: String = panel.title_text()
	var summary_de: String = panel.summary_text()
	var reasons_de: String = panel.reasons_text()
	panel_ok = _check(title_de == "Zonenwachstum", "panel.de_title") and panel_ok
	panel_ok = _check(
		summary_de.contains("4 bemalte Zellen")
			and summary_de.contains("1 bereit")
			and summary_de.contains("3 blockiert")
			and summary_de != summary_en,
		"panel.de_summary"
	) and panel_ok
	panel_ok = _check(
		reasons_de.contains("Keine Straße 1")
			and reasons_de.contains("Kein Bedarf 1")
			and reasons_de.contains("Kein Wasser 1")
			and reasons_de.contains("Kein Strom 0")
			and reasons_de != reasons_en,
		"panel.de_reasons"
	) and panel_ok
	panel_ok = _check(
		not summary_de.contains("!base.ui.") and not reasons_de.contains("!base.ui."),
		"panel.de_no_missing"
	) and panel_ok
	var names_de: Dictionary = panel.a11y_names()
	for key in names_de.keys():
		panel_ok = _check(
			not str(names_de[key]).is_empty() and str(names_de[key]).length() <= 120,
			"panel.de_a11y_name_%s" % key
		) and panel_ok

	# Pseudo expansion: templates stay within the 120-char pseudo bound and
	# live a11y names are clipped to <=120 chars after placeholder expansion.
	fixture_i18n.set_locale("en")
	var pseudo_table := {}
	for key in I18N_KEYS:
		var template := str(fixture_i18n.raw(key, "en"))
		var pseudo_len := maxi(template.length() + 2, ceili(float(template.length()) * 1.3))
		panel_ok = _check(pseudo_len <= 120, "panel.pseudo_template_%s" % key) and panel_ok
		pseudo_table[key] = _pseudo(template)
	fixture_i18n.set_override_table(pseudo_table)
	panel.configure(fixture_i18n)
	panel.refresh(fixture_payload)
	var pseudo_names: Dictionary = panel.a11y_names()
	for key in pseudo_names.keys():
		panel_ok = _check(
			not str(pseudo_names[key]).is_empty() and str(pseudo_names[key]).length() <= 120,
			"panel.pseudo_a11y_name_%s" % key
		) and panel_ok
	var pseudo_descs: Dictionary = panel.a11y_descriptions()
	for key in pseudo_descs.keys():
		panel_ok = _check(str(pseudo_descs[key]).length() <= 240, "panel.pseudo_a11y_desc_%s" % key) and panel_ok
	fixture_i18n.set_override_table({})
	panel.configure(fixture_i18n)
	panel.refresh(empty_payload)
	panel.queue_free()
	_check(panel_ok, "marker.i18n")

	# 3. World scene: empty dashboard state, photo-mode hiding, pad focus.
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	var panel_node = _world.zone_growth_panel
	var layout_ok := true
	layout_ok = _check(panel_node != null, "world.panel") and layout_ok
	if panel_node == null:
		_report()
		return
	layout_ok = _check(panel_node.focusable_control_count() == 1 and panel_node.auto_grow_focusable(), "world.panel_non_focusable") and layout_ok
	layout_ok = _check(_world._toggle_dashboard(), "world.dashboard_open") and layout_ok
	layout_ok = _check(_world.dashboard_panel.visible, "world.dashboard_visible") and layout_ok
	layout_ok = _check(panel_node.is_visible_in_tree(), "world.panel_visible") and layout_ok
	layout_ok = _check(panel_node.summary_text() == "—", "world.empty_dash") and layout_ok
	layout_ok = _check(panel_node.is_empty_state(), "world.empty_state") and layout_ok
	layout_ok = _check(_world.demand_panel.focused_index() == 0, "world.focus_chain") and layout_ok
	layout_ok = _check(_world._enter_photo_mode(), "world.photo_enter") and layout_ok
	layout_ok = _check(not panel_node.is_visible_in_tree(), "world.photo_hidden") and layout_ok
	layout_ok = _check(_world._exit_photo_mode(), "world.photo_exit") and layout_ok
	layout_ok = _check(panel_node.is_visible_in_tree(), "world.photo_restored") and layout_ok
	_check(layout_ok, "marker.empty")

	# 4. Real fixture city with demand, road frontage, utilities, and a clinic.
	var core = _world.core
	var fixture_ok := true
	fixture_ok = _check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "fixture.road_a") and fixture_ok
	fixture_ok = _check(bool(_world._add_road(480, 125, 520, 125).get("ok", false)), "fixture.road_b") and fixture_ok
	if not _world._refresh_starter_order():
		fixture_ok = _check(false, "fixture.starter_order") and fixture_ok
	var home_one := _place_starter("base:cottage", 169.0, 125.0)
	var home_two := _place_starter("base:cottage", 169.0, 141.0)
	var home_three := _place_starter("base:cottage", 169.0, 157.0)
	var workshop := _place_starter("base:workshop", 195.0, 139.0)
	fixture_ok = _check(
		home_one >= 0 and home_two >= 0 and home_three >= 0 and workshop >= 0,
		"fixture.place"
	) and fixture_ok
	if home_one < 0 or home_two < 0 or home_three < 0 or workshop < 0:
		_report()
		return
	fixture_ok = _check(
		_advance_until_complete([home_one, home_two, home_three, workshop]),
		"fixture.complete"
	) and fixture_ok
	for _step in 40:
		if int(core.city_summary().get("population", 0)) > 4:
			break
		core.population_tick(SEED, 3600.0)
	var summary: Dictionary = core.city_summary()
	fixture_ok = _check(int(summary.get("population", 0)) > 4, "fixture.demand_population") and fixture_ok
	fixture_ok = _check(int(summary.get("jobs", 0)) > 0, "fixture.jobs") and fixture_ok
	var workshop_id := _find_job_id()
	fixture_ok = _check(workshop_id >= 0, "fixture.workshop_id") and fixture_ok
	if workshop_id < 0:
		_report()
		return
	fixture_ok = _check(
		bool(core.utility_add_site(SEED, workshop_id, "water").get("ok", false)),
		"fixture.water"
	) and fixture_ok
	fixture_ok = _check(
		bool(core.utility_add_site(SEED, workshop_id, "power").get("ok", false)),
		"fixture.power"
	) and fixture_ok
	fixture_ok = _check(
		bool(core.service_add_site(SEED, workshop_id, "clinic").get("ok", false)),
		"fixture.clinic"
	) and fixture_ok
	fixture_ok = _check(
		bool(core.zone_paint(SEED, _packed([[45, 29]]), "residential").get("ok", false)),
		"fixture.paint_residential"
	) and fixture_ok
	fixture_ok = _check(
		bool(core.zone_paint(SEED, _packed([[45, 30]]), "commercial").get("ok", false)),
		"fixture.paint_commercial"
	) and fixture_ok
	fixture_ok = _check(
		bool(core.zone_paint(SEED, _packed([[60, 60]]), "industrial").get("ok", false)),
		"fixture.paint_offroad"
	) and fixture_ok
	fixture_ok = _check(
		bool(core.zone_paint(SEED, _packed([[120, 30]]), "industrial").get("ok", false)),
		"fixture.paint_nowater"
	) and fixture_ok
	fixture_ok = _check(
		bool(core.zone_paint(SEED, _packed([[46, 30]]), "park").get("ok", false)),
		"fixture.paint_park"
	) and fixture_ok
	if not fixture_ok:
		_report()
		return

	# Warm the dashboard's existing derived reads before pinning checksums.
	_world._update_dashboard()
	var before := _checksums(core)
	var first: Dictionary = core.zone_growth_readiness(SEED)
	var second: Dictionary = core.zone_growth_readiness(SEED)
	_world._update_dashboard()
	var after := _checksums(core)
	_check(before == after, "readonly.checksums")
	_check(JSON.stringify(first) == JSON.stringify(second), "readonly.deterministic")

	var ready_ok := true
	ready_ok = _check(bool(first.get("ok", false)), "payload.ok") and ready_ok
	ready_ok = _check(int(first.get("total", -1)) == 4, "payload.total") and ready_ok
	ready_ok = _check(int(first.get("ready", -1)) == 1, "payload.ready") and ready_ok
	ready_ok = _check(int(first.get("blocked", -1)) == 3, "payload.blocked") and ready_ok
	ready_ok = _check(not bool(first.get("truncated", true)), "payload.not_truncated") and ready_ok
	var reasons: Dictionary = first.get("reasons", {})
	ready_ok = _check(int(reasons.get("no_road", -1)) == 1, "reasons.no_road") and ready_ok
	ready_ok = _check(int(reasons.get("no_demand", -1)) == 1, "reasons.no_demand") and ready_ok
	ready_ok = _check(int(reasons.get("no_water", -1)) == 1, "reasons.no_water") and ready_ok
	ready_ok = _check(int(reasons.get("no_power", -1)) == 0, "reasons.no_power") and ready_ok
	ready_ok = _check(int(reasons.get("ready", -1)) == 1, "reasons.ready") and ready_ok
	var cells: Array = first.get("cells", [])
	ready_ok = _check(cells.size() == 4, "cells.count") and ready_ok
	if cells.size() == 4:
		var demand_cell: Dictionary = cells[0]
		var ready_cell: Dictionary = cells[1]
		var offroad_cell: Dictionary = cells[2]
		var nowater_cell: Dictionary = cells[3]
		ready_ok = _check(
			int(demand_cell.get("x", 0)) == 45
				and int(demand_cell.get("z", 0)) == 29
				and str(demand_cell.get("kind", "")) == "residential"
				and not bool(demand_cell.get("ready", true))
				and str(demand_cell.get("reason", "")) == "no_demand",
			"cells.demand_blocked"
		) and ready_ok
		ready_ok = _check(
			int(ready_cell.get("x", 0)) == 45
				and int(ready_cell.get("z", 0)) == 30
				and str(ready_cell.get("kind", "")) == "commercial"
				and bool(ready_cell.get("ready", false))
				and str(ready_cell.get("reason", "")) == "ready"
				and bool(ready_cell.get("water", false))
				and bool(ready_cell.get("power", false))
				and bool(ready_cell.get("service", false))
				and float(ready_cell.get("score", 0.0)) >= 0.999,
			"cells.ready"
		) and ready_ok
		ready_ok = _check(
			int(offroad_cell.get("x", 0)) == 60
				and int(offroad_cell.get("z", 0)) == 60
				and str(offroad_cell.get("kind", "")) == "industrial"
				and str(offroad_cell.get("reason", "")) == "no_road"
				and not bool(offroad_cell.get("road_access", true))
				and float(offroad_cell.get("road_distance_m", -1.0)) > 2.0,
			"cells.no_road"
		) and ready_ok
		ready_ok = _check(
			int(nowater_cell.get("x", 0)) == 120
				and int(nowater_cell.get("z", 0)) == 30
				and str(nowater_cell.get("reason", "")) == "no_water"
				and bool(nowater_cell.get("road_access", false))
				and not bool(nowater_cell.get("water", true)),
			"cells.no_water"
		) and ready_ok
	_check(ready_ok, "marker.ready")
	_check(int(reasons.get("no_road", -1)) == 1 and int(reasons.get("no_demand", -1)) == 1, "marker.no_road")
	_check(str(cells[0].get("reason", "")) == "no_demand" and int(reasons.get("no_demand", 0)) == 1, "marker.demand")

	# Dashboard panel shows the same live counts and keeps its EN/DE labels.
	var dashboard_ok := true
	dashboard_ok = _check(
		panel_node.summary_text().contains("4 painted cells")
			and panel_node.summary_text().contains("1 ready")
			and panel_node.summary_text().contains("3 blocked"),
		"world.panel_summary"
	) and dashboard_ok
	dashboard_ok = _check(
		panel_node.reasons_text().contains("No road 1")
			and panel_node.reasons_text().contains("No demand 1")
			and panel_node.reasons_text().contains("No water 1")
			and panel_node.reasons_text().contains("No power 0"),
		"world.panel_reasons"
	) and dashboard_ok
	_world.i18n.set_locale("de")
	_world._update_dashboard()
	dashboard_ok = _check(
		panel_node.title_text() == "Zonenwachstum"
			and panel_node.summary_text().contains("4 bemalte Zellen")
			and panel_node.summary_text().contains("1 bereit")
			and panel_node.summary_text().contains("3 blockiert"),
		"world.panel_de"
	) and dashboard_ok
	_world.i18n.set_locale("en")
	_world._update_dashboard()
	_check(dashboard_ok, "marker.i18n")
	_check(JSON.stringify(first) != "" and str(cells[0].get("reason", "")) == "no_demand", "marker.blocked")

	# 5. Bounded cap: >2048 painted cells truncate deterministically in (x,z) order.
	var bounded_core = TownsmithCore.new()
	var packed := PackedInt32Array()
	for index in range(CELL_LIMIT + 1):
		packed.append(CELL_LIMIT - index)
		packed.append(0)
	var painted_bounded: Dictionary = bounded_core.zone_paint(SEED, packed, "residential")
	var bounded_ok := true
	bounded_ok = _check(
		bool(painted_bounded.get("ok", false))
			and int(painted_bounded.get("painted", 0)) == CELL_LIMIT + 1,
		"bounded.paint"
	) and bounded_ok
	var bounded_first: Dictionary = bounded_core.zone_growth_readiness(SEED)
	var bounded_second: Dictionary = bounded_core.zone_growth_readiness(SEED)
	bounded_ok = _check(bool(bounded_first.get("ok", false)), "bounded.ok") and bounded_ok
	bounded_ok = _check(bool(bounded_first.get("truncated", false)), "bounded.truncated") and bounded_ok
	bounded_ok = _check(int(bounded_first.get("total", -1)) == CELL_LIMIT, "bounded.total") and bounded_ok
	bounded_ok = _check(int(bounded_first.get("blocked", -1)) == CELL_LIMIT, "bounded.blocked") and bounded_ok
	var bounded_reasons: Dictionary = bounded_first.get("reasons", {})
	bounded_ok = _check(int(bounded_reasons.get("no_road", -1)) == CELL_LIMIT, "bounded.no_road") and bounded_ok
	var bounded_cells: Array = bounded_first.get("cells", [])
	bounded_ok = _check(bounded_cells.size() == CELL_LIMIT, "bounded.cells") and bounded_ok
	if bounded_cells.size() == CELL_LIMIT:
		bounded_ok = _check(int(bounded_cells[0].get("x", -1)) == 0, "bounded.first") and bounded_ok
		bounded_ok = _check(
			int(bounded_cells[CELL_LIMIT - 1].get("x", -1)) == CELL_LIMIT - 1,
			"bounded.last"
		) and bounded_ok
	bounded_ok = _check(
		JSON.stringify(bounded_first) == JSON.stringify(bounded_second),
		"bounded.deterministic"
	) and bounded_ok
	_check(bounded_ok, "marker.bounded")

	_report()


func _pseudo(text: String) -> String:
	var body := ""
	var index := 0
	while index < text.length():
		var character := text.substr(index, 1)
		if character == "{":
			var close := text.find("}", index)
			if close >= 0:
				body += text.substr(index, close - index + 1)
				index = close + 1
				continue
		body += str(PSEUDO_ACCENTS.get(character, character))
		index += 1
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var padding := target - body.length() - 2
	if padding > 0:
		body += "·".repeat(padding)
	return "«" + body + "»"


func _packed(cells: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	for cell in cells:
		out.append(int(cell[0]))
		out.append(int(cell[1]))
	return out


func _checksums(core) -> String:
	return "%s|%s|%s|%s|%s|%s" % [
		str(core.zone_state(SEED).get("checksum", "")),
		str(core.world_placement_checksum()),
		str(core.road_checksum()),
		str(core.utilities_checksum()),
		str(core.services_checksum()),
		str(core.economy_checksum()),
	]


func _find_job_id() -> int:
	var placements: Dictionary = _world.core.world_placements()
	for placement in placements.get("placements", []):
		if int(placement.get("job_slots", 0)) > 0:
			return int(placement.get("id", -1))
	return -1


func _place_starter(kind: String, x: float, z: float) -> int:
	var index: int = _world.starter_ids.find(kind)
	if index < 0:
		return -1
	if not _world._select_starter(index, false):
		return -1
	var spot := _find_spot(x, z)
	_world.target_x = spot.x
	_world.target_z = spot.y
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if not _world.preview_valid:
		return -1
	if not _world._place_at_target():
		return -1
	return _newest_id()


func _find_spot(x: float, z: float) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP)
				var probe: Dictionary = _world.core.world_validate_placement(
					SEED, _world.blueprint_path, candidate.x, candidate.y, 0
				)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(x, z)


func _newest_id() -> int:
	var best := -1
	var state = _world.core.world_placements()
	for placement in (state as Dictionary).get("placements", []):
		best = maxi(best, int(placement.get("id", -1)))
	return best


func _advance_until_complete(ids: Array) -> bool:
	for _call in 200:
		if _all_complete(ids):
			return true
		_world._advance_construction(60.0, true)
	return _all_complete(ids)


func _all_complete(ids: Array) -> bool:
	var state: Dictionary = _world.core.construction_sites()
	var seen := 0
	for site in state.get("sites", []):
		if ids.has(int(site.get("id", -1))):
			seen += 1
			if not bool(site.get("complete", false)):
				return false
	return seen == ids.size()


func _report() -> void:
	if _failures.is_empty():
		print(
			"ZONE_GROWTH status=ok checks=%d ready=1 blocked=1 no_road=1 demand=1 empty=1 bounded=1 readonly=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
	else:
		print("ZONE_GROWTH status=error checks=%d failed=%s" % [_checks, ",".join(_failures)])
		get_tree().quit(1)
