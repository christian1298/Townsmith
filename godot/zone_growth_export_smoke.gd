extends Control

## Headless contract for F1 Zone growth Copy / Export TSV.
## Covers the full modeled readiness payload independent of UI state, focus,
## confirmation, and payload order (Summary row, every evaluated cell in
## deterministic x/z/kind order including blocked and no-power cells, then the
## Plan row and Candidate row only when present); localized schema columns;
## TSV escaping; absent/non-finite fields with explicit localized reasons;
## atomic export/overwrite/directory target; unavailable/closed/empty/oversized/
## IO-failure refusals; focusable Copy/Export actions, focus restore, keyboard
## Ctrl+C/Enter/Space/A and Left/Right, world pad/photo/Esc routing; EN/DE/
## pseudo labels and bounded a11y; and unchanged panel/world/save state.

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const ZoneGrowthPanel = preload("res://zone_growth_panel.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const COL_TYPE := 0
const COL_X := 1
const COL_Z := 2
const COL_KIND := 3
const COL_READY := 4
const COL_REASON := 5
const COL_ROAD_DISTANCE := 6
const COL_ROAD_ACCESS := 7
const COL_DEMAND := 8
const COL_WATER := 9
const COL_POWER := 10
const COL_SERVICE := 11
const COL_SCORE := 12
const COL_TOTAL := 13
const COL_READY_CELLS := 14
const COL_BLOCKED := 15
const COL_TRUNCATED := 16
const COL_NO_ROAD := 17
const COL_NO_DEMAND := 18
const COL_NO_WATER := 19
const COL_NO_POWER := 20
const COL_STATUS := 21
const COL_CAN_GROW := 22
const COL_PLACEMENT_ERROR := 23
const COL_SEED := 24
const COL_CELL_M := 25
const COL_STARTER_ID := 26
const COL_BLUEPRINT := 27
const COL_CENTER_X := 28
const COL_CENTER_Z := 29
const COL_ROTATION := 30
const COL_FOOTPRINT := 31
const COL_BOUNDS := 32
const COL_MATERIAL_COST := 33
const COL_INSTALLMENT_COST := 34
const COL_MISSING := 35
const COL_COUNT := 36

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _tricky_blueprint() -> String:
	return "Tricky \"Tab\"\tBlueprint\nLine\\Slash"


func _cell(
	x: int, z: int, kind: String, ready: bool, reason: String,
	road_distance_m, road_access: bool, demand: bool, water: bool,
	power: bool, service: bool, score
) -> Dictionary:
	return {
		"x": x, "z": z, "kind": kind, "ready": ready, "reason": reason,
		"road_distance_m": road_distance_m, "road_access": road_access,
		"demand": demand, "water": water, "power": power,
		"service": service, "score": score,
	}


func _payload(reversed: bool = false) -> Array:
	var cells: Array = [
		_cell(45, 29, "residential", false, "no_demand", 0.0, true, false,
			true, true, false, 0.55),
		_cell(45, 30, "commercial", true, "ready", 0.0, true, true,
			true, true, true, 1.0),
		_cell(60, 60, "industrial", false, "no_road", 12.5, false, true,
			false, false, false, 0.0),
		_cell(120, 30, "industrial", false, "no_water", 3.0, true, true,
			false, false, false, 0.7),
		_cell(120, 40, "industrial", false, "no_power", 3.0, true, true,
			true, false, false, 0.85),
	]
	if reversed:
		cells.reverse()
	var plan := {
		"ok": true, "seed": SEED, "cell_m": 4.0,
		"status": "ready", "reason": "ready", "can_grow": true,
		"total": 5, "ready": 1, "blocked": 4, "truncated": false,
		"placement_error": "",
		"candidate": {
			"x": 45, "z": 30, "kind": "commercial", "score": 1.0,
			"starter_id": "base:workshop",
			"blueprint_name": _tricky_blueprint(),
			"center_x": 182.0, "center_z": 122.0, "rotation_deg": 0,
			"footprint": PackedFloat32Array([6.4, 6.4]),
			"bounds": PackedFloat32Array([178.8, 118.8, 185.2, 125.2]),
			"material_cost": 14000.0, "installment_cost": 3500.0,
		},
	}
	return [{
		"ok": true, "seed": SEED, "cell_m": 4.0,
		"total": 5, "ready": 1, "blocked": 4, "truncated": false,
		"reasons": {
			"no_road": 1, "no_demand": 1, "no_water": 1, "no_power": 1,
			"ready": 1,
		},
		"cells": cells,
	}, plan]


func _empty_payload() -> Array:
	return [
		{
			"ok": true, "seed": SEED, "cell_m": 4.0,
			"total": 0, "ready": 0, "blocked": 0, "truncated": false,
			"reasons": {
				"no_road": 0, "no_demand": 0, "no_water": 0, "no_power": 0,
				"ready": 0,
			},
			"cells": [],
		},
		{
			"ok": true, "seed": SEED, "cell_m": 4.0,
			"status": "no_painted_cells", "reason": "no_painted_cells",
			"can_grow": false, "total": 0, "ready": 0, "blocked": 0,
			"truncated": false, "placement_error": "", "candidate": null,
		},
	]


func _absent_payload() -> Array:
	var data := {
		"ok": true, "seed": SEED, "cell_m": 4.0,
		"total": 2, "ready": 0, "blocked": 2, "truncated": false,
		"reasons": {"no_road": 2, "ready": 0},
		"cells": [
			_cell(10, 20, "residential", false, "no_road", NAN, false,
				false, false, false, false, NAN),
			{"x": 11, "z": 20},
		],
	}
	var plan := {
		"ok": true, "seed": SEED, "cell_m": 4.0,
		"status": "no_ready_cells", "reason": "no_ready_cells",
		"can_grow": false, "total": 2, "ready": 0, "blocked": 2,
		"truncated": false, "candidate": null,
	}
	return [data, plan]


func _missing_candidate_payload() -> Array:
	var data := {
		"ok": true, "seed": SEED, "cell_m": 4.0,
		"total": 1, "ready": 1, "blocked": 0, "truncated": false,
		"reasons": {
			"no_road": 0, "no_demand": 0, "no_water": 0, "no_power": 0,
			"ready": 1,
		},
		"cells": [
			_cell(45, 30, "commercial", true, "ready", 0.0, true, true,
				true, true, true, 1.0),
		],
	}
	var plan := {
		"ok": true, "seed": SEED, "cell_m": 4.0,
		"status": "ready", "reason": "ready", "can_grow": true,
		"total": 1, "ready": 1, "blocked": 0, "truncated": false,
		"placement_error": "",
		"candidate": {
			"x": 45, "z": 30, "kind": "commercial", "score": NAN,
			"starter_id": "", "blueprint_name": "",
			"center_x": NAN, "center_z": NAN, "rotation_deg": "bad",
			"footprint": PackedFloat32Array([NAN, 2.0]),
			"bounds": PackedFloat32Array(),
			"material_cost": -1.0, "installment_cost": NAN,
		},
	}
	return [data, plan]


func _row_of_type(rows: Array, type_label: String, nth: int = 0) -> Array:
	var seen := 0
	for row in rows:
		var cells: Array = row
		if str(cells[COL_TYPE]) == type_label:
			if seen == nth:
				return cells
			seen += 1
	return []


func _rows_of_type(rows: Array, type_label: String) -> Array:
	var result: Array = []
	for row in rows:
		var cells: Array = row
		if str(cells[COL_TYPE]) == type_label:
			result.append(cells)
	return result


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var escape_ok := true
	var absent_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var i18n = WorldI18n.new("en")
	var panel = ZoneGrowthPanel.new()
	panel.name = "ZoneGrowthExportPanel"
	add_child(panel)
	panel.configure(i18n)
	var base := OS.get_user_data_dir().path_join(
		"zone_growth_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	panel.set_export_dir(base.path_join("default"))
	await get_tree().process_frame

	# --- UI defaults / bare refusal before any payload ----------------------
	full_ok = _check(
		panel.copy_button() != null
			and panel.export_button() != null
			and panel.copy_button().focus_mode == Control.FOCUS_NONE
			and panel.export_button().focus_mode == Control.FOCUS_NONE
			and not panel.actions_visible()
			and panel.status_text().is_empty(),
		"ui.actions_built_hidden"
	) and full_ok
	export_ok = _check(
		panel.export_filename() == "zone_growth.tsv"
			and panel.export_path()
				== base.path_join("default").path_join("zone_growth.tsv")
			and panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"export.path_and_default_bounds"
	) and export_ok
	var bare = ZoneGrowthPanel.new()
	bare.configure(i18n)
	bare.set_export_dir(base.path_join("bare"))
	var bare_copy: Dictionary = bare.copy_zone_growth()
	var bare_export: Dictionary = bare.export_zone_growth()
	empty_ok = _check(
		not bool(bare_copy.get("ok", true))
			and str(bare_copy.get("status", "")) == "unavailable"
			and str(bare_copy.get("reason", "")) == "unavailable"
			and str(bare_copy.get("text", "x")).is_empty()
			and not bool(bare_export.get("ok", true))
			and str(bare_export.get("status", "")) == "unavailable"
			and str(bare_export.get("error", "")) == "unavailable"
			and not bool(bare_export.get("written", true))
			and not DirAccess.dir_exists_absolute(
				ProjectSettings.globalize_path(base.path_join("bare"))),
		"empty.bare_unavailable"
	) and empty_ok
	bare.free()

	# --- full modeled fixture: schema, order, escaping, absent fields --------
	var fixture := _payload()
	var payload: Dictionary = fixture[0]
	var plan: Dictionary = fixture[1]
	panel.refresh(payload, plan)
	var state_before := JSON.stringify(panel.state())
	full_ok = _check(panel.actions_visible(), "actions.visible") and full_ok
	full_ok = _check(
		not panel.copy_button().disabled
			and not panel.export_button().disabled
			and panel.copy_button().focus_mode == Control.FOCUS_ALL
			and panel.export_button().focus_mode == Control.FOCUS_ALL
			and panel.copy_button().text == "Copy"
			and panel.export_button().text == "Export TSV",
		"actions.enabled_labels"
	) and full_ok
	var expected_columns := [
		"Type", "X", "Z", "Kind", "Ready", "Reason", "Road distance (m)",
		"Road access", "Demand", "Water", "Power", "Service", "Score",
		"Total cells", "Ready cells", "Blocked cells", "Truncated",
		"No road", "No demand", "No water", "No power", "Plan status",
		"Can grow", "Placement error", "Seed", "Cell size (m)",
		"Starter ID", "Blueprint", "Center X", "Center Z", "Rotation (deg)",
		"Footprint (m)", "Bounds (m)", "Material cost", "Installment cost",
		"Missing",
	]
	full_ok = _check(panel.export_columns() == expected_columns,
		"schema.columns") and full_ok
	var rows: Array = panel.export_rows()
	full_ok = _check(rows.size() == 8, "schema.total_rows") and full_ok
	full_ok = _check(
		_rows_of_type(rows, "Summary").size() == 1
			and _rows_of_type(rows, "Cell").size() == 5
			and _rows_of_type(rows, "Plan").size() == 1
			and _rows_of_type(rows, "Candidate").size() == 1,
		"schema.row_types"
	) and full_ok
	for row in rows:
		var cells: Array = row
		full_ok = _check(cells.size() == COL_COUNT,
			"schema.row_width") and full_ok

	var summary := _row_of_type(rows, "Summary")
	full_ok = _check(
		str(summary[COL_TYPE]) == "Summary"
			and str(summary[COL_TOTAL]) == "5"
			and str(summary[COL_READY_CELLS]) == "1"
			and str(summary[COL_BLOCKED]) == "4"
			and str(summary[COL_TRUNCATED]) == "No"
			and str(summary[COL_NO_ROAD]) == "1"
			and str(summary[COL_NO_DEMAND]) == "1"
			and str(summary[COL_NO_WATER]) == "1"
			and str(summary[COL_NO_POWER]) == "1"
			and str(summary[COL_SEED]) == "2,026"
			and str(summary[COL_CELL_M]) == "4.0"
			and str(summary[COL_X]) == "—"
			and str(summary[COL_MISSING]) == "—",
		"full.summary_row"
	) and full_ok

	var cell_rows := _rows_of_type(rows, "Cell")
	var cell_order: Array = []
	for cell_row in cell_rows:
		var cells: Array = cell_row
		cell_order.append("%s,%s,%s" % [
			str(cells[COL_X]), str(cells[COL_Z]), str(cells[COL_KIND])])
	full_ok = _check(
		cell_order == [
			"45,29,Residential", "45,30,Commercial", "60,60,Industrial",
			"120,30,Industrial", "120,40,Industrial",
		],
		"full.cell_model_order"
	) and full_ok
	var demand_cell: Array = cell_rows[0]
	var ready_cell: Array = cell_rows[1]
	var offroad_cell: Array = cell_rows[2]
	var nowater_cell: Array = cell_rows[3]
	var nopower_cell: Array = cell_rows[4]
	full_ok = _check(
		str(demand_cell[COL_KIND]) == "Residential"
			and str(demand_cell[COL_READY]) == "No"
			and str(demand_cell[COL_REASON]) == "No demand"
			and str(demand_cell[COL_ROAD_DISTANCE]) == "0.0"
			and str(demand_cell[COL_ROAD_ACCESS]) == "Yes"
			and str(demand_cell[COL_DEMAND]) == "No"
			and str(demand_cell[COL_WATER]) == "Yes"
			and str(demand_cell[COL_POWER]) == "Yes"
			and str(demand_cell[COL_SERVICE]) == "No"
			and str(demand_cell[COL_SCORE]) == "0.55"
			and str(demand_cell[COL_MISSING]) == "—",
		"full.cell_no_demand"
	) and full_ok
	full_ok = _check(
		str(ready_cell[COL_KIND]) == "Commercial"
			and str(ready_cell[COL_READY]) == "Yes"
			and str(ready_cell[COL_REASON]) == "Ready"
			and str(ready_cell[COL_DEMAND]) == "Yes"
			and str(ready_cell[COL_WATER]) == "Yes"
			and str(ready_cell[COL_POWER]) == "Yes"
			and str(ready_cell[COL_SERVICE]) == "Yes"
			and str(ready_cell[COL_SCORE]) == "1.00",
		"full.cell_ready"
	) and full_ok
	full_ok = _check(
		str(offroad_cell[COL_REASON]) == "No road"
			and str(offroad_cell[COL_ROAD_DISTANCE]) == "12.5"
			and str(offroad_cell[COL_ROAD_ACCESS]) == "No"
			and str(offroad_cell[COL_DEMAND]) == "Yes"
			and str(offroad_cell[COL_WATER]) == "No"
			and str(offroad_cell[COL_POWER]) == "No"
			and str(offroad_cell[COL_SCORE]) == "0.00",
		"full.cell_no_road"
	) and full_ok
	full_ok = _check(
		str(nowater_cell[COL_REASON]) == "No water"
			and str(nowater_cell[COL_ROAD_ACCESS]) == "Yes"
			and str(nowater_cell[COL_DEMAND]) == "Yes"
			and str(nowater_cell[COL_WATER]) == "No"
			and str(nowater_cell[COL_POWER]) == "No"
			and str(nowater_cell[COL_SCORE]) == "0.70",
		"full.cell_no_water"
	) and full_ok
	full_ok = _check(
		str(nopower_cell[COL_REASON]) == "No power"
			and str(nopower_cell[COL_ROAD_ACCESS]) == "Yes"
			and str(nopower_cell[COL_WATER]) == "Yes"
			and str(nopower_cell[COL_POWER]) == "No"
			and str(nopower_cell[COL_SERVICE]) == "No"
			and str(nopower_cell[COL_SCORE]) == "0.85",
		"full.cell_no_power"
	) and full_ok

	var plan_row := _row_of_type(rows, "Plan")
	full_ok = _check(
		str(plan_row[COL_STATUS]) == "Ready"
			and str(plan_row[COL_CAN_GROW]) == "Yes"
			and str(plan_row[COL_TOTAL]) == "5"
			and str(plan_row[COL_READY_CELLS]) == "1"
			and str(plan_row[COL_BLOCKED]) == "4"
			and str(plan_row[COL_TRUNCATED]) == "No"
			and str(plan_row[COL_PLACEMENT_ERROR]) == "—"
			and str(plan_row[COL_SEED]) == "2,026"
			and str(plan_row[COL_CELL_M]) == "4.0"
			and str(plan_row[COL_MISSING]) == "—",
		"full.plan_row"
	) and full_ok
	var candidate_row := _row_of_type(rows, "Candidate")
	full_ok = _check(
		str(candidate_row[COL_X]) == "45"
			and str(candidate_row[COL_Z]) == "30"
			and str(candidate_row[COL_KIND]) == "Commercial"
			and str(candidate_row[COL_SCORE]) == "1.00"
			and str(candidate_row[COL_STARTER_ID]) == "base:workshop"
			and str(candidate_row[COL_BLUEPRINT]) == _tricky_blueprint()
			and str(candidate_row[COL_CENTER_X]) == "182.00"
			and str(candidate_row[COL_CENTER_Z]) == "122.00"
			and str(candidate_row[COL_ROTATION]) == "0"
			and str(candidate_row[COL_FOOTPRINT]) == "6.40 × 6.40"
			and str(candidate_row[COL_BOUNDS])
				== "178.80 × 118.80 × 185.20 × 125.20"
			and str(candidate_row[COL_MATERIAL_COST]) == "14,000.00"
			and str(candidate_row[COL_INSTALLMENT_COST]) == "3,500.00"
			and str(candidate_row[COL_MISSING]) == "—",
		"full.candidate_row"
	) and full_ok

	escape_ok = _check(
		panel.tsv_escape("a\tb") == "\"a\tb\""
			and panel.tsv_escape("a\"b") == "\"a\"\"b\""
			and panel.tsv_escape("a\nb") == "\"a\nb\""
			and panel.tsv_escape("a\rb") == "\"a\rb\""
			and panel.tsv_escape("a\\b") == "a\\b"
			and panel.tsv_escape("plain") == "plain",
		"escape.helper"
	) and escape_ok
	var text_before: String = panel.export_text()
	var escaped_blueprint := "\"Tricky \"\"Tab\"\"\tBlueprint\nLine\\Slash\""
	escape_ok = _check(
		text_before.begins_with(
			"# Zone growth — 5 painted cells · 1 ready · 4 blocked\n"
			+ "Type\tX\tZ\tKind\tReady\tReason\tRoad distance (m)\t"
			+ "Road access\tDemand\tWater\tPower\tService\tScore\t"
			+ "Total cells\tReady cells\tBlocked cells\tTruncated\t"
			+ "No road\tNo demand\tNo water\tNo power\tPlan status\t"
			+ "Can grow\tPlacement error\tSeed\tCell size (m)\t"
			+ "Starter ID\tBlueprint\tCenter X\tCenter Z\tRotation (deg)\t"
			+ "Footprint (m)\tBounds (m)\tMaterial cost\tInstallment cost\t"
			+ "Missing\n"
		)
			and text_before.ends_with("\n")
			and not text_before.ends_with("\n\n")
			and not text_before.contains("\r")
			and text_before.contains(escaped_blueprint)
			and text_before == panel.export_text(),
		"escape.export_text"
	) and escape_ok

	# --- order / UI-state independence: reversed payload, confirm open --------
	var reversed_fixture := _payload(true)
	panel.refresh(reversed_fixture[0], reversed_fixture[1])
	full_ok = _check(
		panel.export_text() == text_before
			and str((_rows_of_type(panel.export_rows(), "Cell")[0] as Array)[COL_X])
				== "45",
		"full.payload_order_independent"
	) and full_ok
	panel.focus_grow()
	panel.press_grow_next()
	full_ok = _check(
		panel.confirm_open() and panel.export_text() == text_before
			and panel.export_rows().size() == 8,
		"full.confirm_open_independent"
	) and full_ok
	panel.cancel_grow()
	panel.refresh(payload, plan)
	full_ok = _check(panel.export_text() == text_before,
		"full.restored") and full_ok

	# --- absent/missing/non-finite fields + explicit localized reasons --------
	var absent_fixture := _absent_payload()
	panel.refresh(absent_fixture[0], absent_fixture[1])
	var absent_rows: Array = panel.export_rows()
	absent_ok = _check(
		absent_rows.size() == 4
			and _rows_of_type(absent_rows, "Cell").size() == 2
			and _rows_of_type(absent_rows, "Plan").size() == 1
			and _rows_of_type(absent_rows, "Candidate").is_empty(),
		"absent.row_shape"
	) and absent_ok
	var absent_summary := _row_of_type(absent_rows, "Summary")
	absent_ok = _check(
		str(absent_summary[COL_NO_ROAD]) == "2"
			and str(absent_summary[COL_NO_DEMAND]) == "—"
			and str(absent_summary[COL_NO_WATER]) == "—"
			and str(absent_summary[COL_NO_POWER]) == "—"
			and str(absent_summary[COL_MISSING])
				== "No-demand count unavailable. No-water count unavailable. No-power count unavailable.",
		"absent.summary_missing_counts"
	) and absent_ok
	var absent_cells := _rows_of_type(absent_rows, "Cell")
	var absent_cell_one: Array = absent_cells[0]
	var absent_cell_two: Array = absent_cells[1]
	absent_ok = _check(
		str(absent_cell_one[COL_KIND]) == "Residential"
			and str(absent_cell_one[COL_READY]) == "No"
			and str(absent_cell_one[COL_REASON]) == "No road"
			and str(absent_cell_one[COL_ROAD_DISTANCE]) == "—"
			and str(absent_cell_one[COL_SCORE]) == "—"
			and str(absent_cell_one[COL_MISSING])
				== "Road distance unavailable. Readiness score unavailable.",
		"absent.cell_nonfinite"
	) and absent_ok
	absent_ok = _check(
		str(absent_cell_two[COL_X]) == "11"
			and str(absent_cell_two[COL_Z]) == "20"
			and str(absent_cell_two[COL_KIND]) == "—"
			and str(absent_cell_two[COL_READY]) == "—"
			and str(absent_cell_two[COL_REASON]) == "—"
			and str(absent_cell_two[COL_ROAD_ACCESS]) == "—"
			and str(absent_cell_two[COL_DEMAND]) == "—"
			and str(absent_cell_two[COL_SCORE]) == "—"
			and str(absent_cell_two[COL_MISSING])
				== "Zone kind unavailable. Ready state unavailable. Blocker reason unavailable. Road distance unavailable. Road access unavailable. Demand coverage unavailable. Water coverage unavailable. Power coverage unavailable. Service coverage unavailable. Readiness score unavailable.",
		"absent.cell_fields"
	) and absent_ok
	var absent_plan := _row_of_type(absent_rows, "Plan")
	absent_ok = _check(
		str(absent_plan[COL_STATUS]) == "No ready cells"
			and str(absent_plan[COL_CAN_GROW]) == "No"
			and str(absent_plan[COL_TOTAL]) == "2"
			and str(absent_plan[COL_PLACEMENT_ERROR]) == "—"
			and str(absent_plan[COL_MISSING])
				== "Placement error unavailable.",
		"absent.plan_missing_error"
	) and absent_ok
	var missing_cand_fixture := _missing_candidate_payload()
	panel.refresh(missing_cand_fixture[0], missing_cand_fixture[1])
	var missing_rows: Array = panel.export_rows()
	var missing_candidate := _row_of_type(missing_rows, "Candidate")
	absent_ok = _check(
		str(missing_candidate[COL_X]) == "45"
			and str(missing_candidate[COL_KIND]) == "Commercial"
			and str(missing_candidate[COL_SCORE]) == "—"
			and str(missing_candidate[COL_STARTER_ID]) == "—"
			and str(missing_candidate[COL_BLUEPRINT]) == "—"
			and str(missing_candidate[COL_CENTER_X]) == "—"
			and str(missing_candidate[COL_CENTER_Z]) == "—"
			and str(missing_candidate[COL_ROTATION]) == "—"
			and str(missing_candidate[COL_FOOTPRINT]) == "—"
			and str(missing_candidate[COL_BOUNDS]) == "—"
			and str(missing_candidate[COL_MATERIAL_COST]) == "—"
			and str(missing_candidate[COL_INSTALLMENT_COST]) == "—"
			and str(missing_candidate[COL_MISSING])
				== "Readiness score unavailable. Starter ID unavailable. Blueprint name unavailable. Center X unavailable. Center Z unavailable. Rotation unavailable. Footprint unavailable. Bounds unavailable. Material cost unavailable. Installment cost unavailable.",
		"absent.candidate_fields"
	) and absent_ok
	panel.refresh({"ok": false, "error_code": "seed_mismatch"},
		{"ok": false, "error_code": "seed_mismatch"})
	absent_ok = _check(not panel.actions_visible(),
		"absent.error_hides_actions") and absent_ok
	panel.refresh(payload, plan)

	# --- copy: headless clipboard fallback and non-mutation ------------------
	var copy_before: int = panel.copy_requests()
	var copy_result: Dictionary = panel.copy_zone_growth()
	copy_ok = _check(panel.copy_requests() == copy_before + 1,
		"copy.requests") and copy_ok
	copy_ok = _check(
		bool(copy_result.get("ok", false))
			and str(copy_result.get("status", "")) == "unavailable"
			and not bool(copy_result.get("written", true))
			and not bool(copy_result.get("clipboard", true))
			and str(copy_result.get("reason", "")) == "headless"
			and DisplayServer.get_name() == "headless"
			and int(copy_result.get("rows", -1)) == 8,
		"copy.headless_counts"
	) and copy_ok
	copy_ok = _check(
		str(copy_result.get("text", "")) == text_before
			and panel.last_copied_text() == text_before
			and panel.status_text()
				== "Clipboard unavailable; 8 zone growth rows recorded."
			and panel.status_visible()
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement_kind() == "copy"
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.live_label().accessibility_live == 1,
		"copy.text_status_announce"
	) and copy_ok
	copy_ok = _check(
		panel.copy_growth().get("rows", -1) == 8
			and panel.export_growth(base.path_join("alias.tsv")).get("ok", false),
		"copy.aliases"
	) and copy_ok
	DirAccess.remove_absolute(
		ProjectSettings.globalize_path(base.path_join("alias.tsv")))
	readonly_ok = _check(
		JSON.stringify(panel.state()) == state_before
			and not FileAccess.file_exists(
				ProjectSettings.globalize_path(panel.export_path())),
		"readonly.copy_no_mutation"
	) and readonly_ok

	# --- export: atomic write, overwrite, directory target, failure ----------
	var target := base.path_join("out").path_join("zone_growth.tsv")
	var export_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_zone_growth(target)
	export_ok = _check(panel.export_requests() == export_before + 1,
		"export.requests") and export_ok
	export_ok = _check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 8
			and int(exported.get("bytes", -1))
				== text_before.to_utf8_buffer().size()
			and str(exported.get("path", ""))
				== ProjectSettings.globalize_path(target),
		"export.result"
	) and export_ok
	export_ok = _check(
		FileAccess.file_exists(target)
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp")
			and panel.last_exported_text() == text_before
			and panel.last_export_path() == ProjectSettings.globalize_path(target)
			and panel.status_text()
				== "Exported 8 zone growth rows to zone_growth.tsv."
			and panel.last_announcement_kind() == "export"
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT,
		"export.file_status"
	) and export_ok
	var sentinel_file := FileAccess.open(target, FileAccess.WRITE)
	if sentinel_file != null:
		sentinel_file.store_string("SENTINEL\n")
		sentinel_file.close()
	var overwritten: Dictionary = panel.export_zone_growth(target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp"),
		"export.overwrite_atomic"
	) and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = panel.export_zone_growth(dir_target)
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", ""))
				== dir_target.path_join("zone_growth.tsv")
			and FileAccess.file_exists(
				dir_target.path_join("zone_growth.tsv")),
		"export.directory_target"
	) and export_ok
	var default_export: Dictionary = panel.export_zone_growth()
	export_ok = _check(
		bool(default_export.get("ok", false))
			and FileAccess.file_exists(
				base.path_join("default").path_join("zone_growth.tsv"))
			and FileAccess.get_file_as_string(
				base.path_join("default").path_join("zone_growth.tsv"))
				== text_before,
		"export.default_path"
	) and export_ok

	# --- bounds + IO failure before touching existing files ------------------
	panel.set_export_bounds(7, 0)
	var too_many: Dictionary = panel.export_zone_growth(
		base.path_join("too_many.tsv"))
	bounds_ok = _check(
		not bool(too_many.get("ok", true))
			and str(too_many.get("status", "")) == "too_large"
			and str(too_many.get("error", "")) == "too_large"
			and not bool(too_many.get("written", true))
			and panel.status_text() == "Zone growth data too large to export."
			and not FileAccess.file_exists(base.path_join("too_many.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"bounds.rows"
	) and bounds_ok
	panel.set_export_bounds(0, 20)
	var too_big: Dictionary = panel.export_zone_growth(
		base.path_join("too_big.tsv"))
	bounds_ok = _check(
		str(too_big.get("status", "")) == "too_large"
			and not FileAccess.file_exists(base.path_join("too_big.tsv"))
			and not FileAccess.file_exists(base.path_join("too_big.tsv.tmp")),
		"bounds.bytes"
	) and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.restore"
	) and bounds_ok
	var blocked_parent := base.path_join("blocked_parent")
	var blocker := FileAccess.open(blocked_parent, FileAccess.WRITE)
	if blocker != null:
		blocker.store_string("not a directory")
		blocker.close()
	var failure_target := blocked_parent.path_join("zone_growth.tsv")
	var failed: Dictionary = panel.export_zone_growth(failure_target)
	bounds_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and panel.status_text().begins_with("Export failed:")
			and not FileAccess.file_exists(failure_target)
			and not FileAccess.file_exists(failure_target + ".tmp"),
		"bounds.io_failure"
	) and bounds_ok

	# --- closed/empty/unavailable refusals preserve existing export ----------
	panel.refresh(payload, plan)
	await get_tree().process_frame
	panel.visible = false
	await get_tree().process_frame
	var closed_copy: Dictionary = panel.copy_zone_growth()
	var closed_export: Dictionary = panel.export_zone_growth(
		base.path_join("closed.tsv"))
	empty_ok = _check(
		not panel.actions_visible()
			and panel.copy_button().disabled
			and panel.export_button().disabled
			and panel.copy_button().focus_mode == Control.FOCUS_NONE
			and panel.export_button().focus_mode == Control.FOCUS_NONE
			and not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "closed"
			and str(closed_copy.get("reason", "")) == "closed"
			and str(closed_copy.get("text", "x")).is_empty()
			and not bool(closed_export.get("ok", true))
			and str(closed_export.get("status", "")) == "closed"
			and str(closed_export.get("error", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and panel.status_text()
				== "Zone growth closed; nothing to export."
			and not FileAccess.file_exists(base.path_join("closed.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"empty.closed"
	) and empty_ok
	panel.visible = true
	await get_tree().process_frame
	empty_ok = _check(panel.actions_visible()
		and not panel.copy_button().disabled
		and panel.export_button().disabled == false,
		"empty.reopen_actions") and empty_ok
	var empty_fixture := _empty_payload()
	panel.refresh(empty_fixture[0], empty_fixture[1])
	var empty_copy: Dictionary = panel.copy_zone_growth()
	var empty_export: Dictionary = panel.export_zone_growth(
		base.path_join("empty.tsv"))
	empty_ok = _check(
		not panel.actions_visible()
			and panel.copy_button().disabled and panel.export_button().disabled
			and str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and str(empty_export.get("status", "")) == "empty"
			and str(empty_export.get("error", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and panel.status_text()
				== "No zone growth data to export."
			and not FileAccess.file_exists(base.path_join("empty.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"empty.true_empty"
	) and empty_ok
	panel.refresh({"ok": false, "error_code": "seed_mismatch"})
	var unavailable_copy: Dictionary = panel.copy_zone_growth()
	var unavailable_export: Dictionary = panel.export_zone_growth(
		base.path_join("unavailable.tsv"))
	empty_ok = _check(
		not panel.actions_visible()
			and panel.copy_button().disabled and panel.export_button().disabled
			and str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_copy.get("reason", "")) == "unavailable"
			and str(unavailable_copy.get("text", "x")).is_empty()
			and str(unavailable_export.get("status", "")) == "unavailable"
			and str(unavailable_export.get("error", "")) == "unavailable"
			and not bool(unavailable_export.get("written", true))
			and panel.status_text()
				== "Zone growth unavailable; nothing to export."
			and not FileAccess.file_exists(base.path_join("unavailable.tsv")),
		"empty.unavailable"
	) and empty_ok

	# --- focus / pad / keyboard / Ctrl+C / focus restore ---------------------
	panel.refresh(payload, plan)
	await get_tree().process_frame
	focus_ok = _check(
		panel.focus_first() and panel.focused_control_id() == "grow",
		"focus.existing_grow_ring"
	) and focus_ok
	focus_ok = _check(
		panel.focus_copy() and panel.focused_action() == "copy"
			and panel.has_action_focus()
			and panel.has_control_focus()
			and not panel.grow_button_enabled() == false
			and panel.focused_control_id() == "copy",
		"focus.copy_state"
	) and focus_ok
	focus_ok = _check(panel.action_focus_neighbors_ok(),
		"focus.action_neighbors") and focus_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.focused_action() == "export"
			and panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.action_left_right"
	) and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_RIGHT) and panel.focused_action() == "export"
			and panel.handle_key(KEY_LEFT) and panel.focused_action() == "copy",
		"key.action_left_right"
	) and pad_ok
	var copy_req: int = panel.copy_requests()
	pad_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.copy_requests() == copy_req + 1,
		"key.enter_copy"
	) and pad_ok
	copy_req = panel.copy_requests()
	pad_ok = _check(
		panel.handle_key(KEY_SPACE) and panel.copy_requests() == copy_req + 1,
		"key.space_copy"
	) and pad_ok
	copy_req = panel.copy_requests()
	pad_ok = _check(
		panel.handle_key(KEY_A) and panel.copy_requests() == copy_req + 1,
		"key.a_copy"
	) and pad_ok
	focus_ok = _check(
		panel.focus_export() and panel.focused_action() == "export",
		"focus.export"
	) and focus_ok
	var export_req: int = panel.export_requests()
	pad_ok = _check(
		panel.handle_pad("ui_accept")
			and panel.export_requests() == export_req + 1,
		"pad.accept_export"
	) and pad_ok
	export_req = panel.export_requests()
	pad_ok = _check(
		panel.handle_key(KEY_ENTER)
			and panel.export_requests() == export_req + 1,
		"key.enter_export"
	) and pad_ok
	panel.focus_copy()
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_req + 1,
		"key.ctrl_c_action_focus"
	) and focus_ok
	panel.focus_auto_grow()
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_req + 1,
		"key.ctrl_c_auto_grow_focus"
	) and focus_ok
	panel.focus_first()
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.focused_control_id() == "grow"
			and panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_req + 1,
		"key.ctrl_c_grow_focus"
	) and focus_ok
	focus_ok = _check(
		not panel.handle_key(KEY_ESCAPE) and not panel.handle_key(KEY_B),
		"key.esc_b_unchanged"
	) and focus_ok
	panel.focus_copy()
	copy_req = panel.copy_requests()
	panel.copy_button().pressed.emit()
	focus_ok = _check(panel.copy_requests() == copy_req + 1,
		"focus.click_copy") and focus_ok
	panel.focus_export()
	export_req = panel.export_requests()
	panel.export_button().pressed.emit()
	focus_ok = _check(panel.export_requests() == export_req + 1,
		"focus.click_export") and focus_ok
	panel.focus_copy()
	pad_ok = _check(
		panel.handle_pad("ui_up")
			and panel.focused_control_id() == "auto_grow",
		"pad.up_to_auto_grow"
	) and pad_ok
	panel.focus_copy()
	panel.refresh(payload, plan)
	focus_ok = _check(
		panel.has_action_focus() and panel.focused_action() == "copy",
		"focus.action_survives_refresh"
	) and focus_ok
	var empty_refresh := _empty_payload()
	panel.refresh(empty_refresh[0], empty_refresh[1])
	focus_ok = _check(
		not panel.has_action_focus() and not panel.focus_copy()
			and not panel.actions_visible(),
		"focus.action_released_when_empty"
	) and focus_ok
	panel.refresh(payload, plan)
	panel.visible = false
	await get_tree().process_frame
	panel.refresh(payload, plan)
	focus_ok = _check(
		not panel.actions_visible() and not panel.focus_copy(),
		"focus.hidden_refresh_stays_hidden"
	) and focus_ok
	panel.visible = true
	await get_tree().process_frame
	focus_ok = _check(panel.actions_visible() and panel.focus_export(),
		"focus.reopen_restores") and focus_ok

	# --- EN/DE/pseudo labels, headers, status and bounded a11y ---------------
	panel.refresh(payload, plan)
	var en_snapshot: Dictionary = panel.accessibility_snapshot()
	var en_copy_label := panel.copy_button().text
	var en_export_label := panel.export_button().text
	var en_columns: Array = panel.export_columns()
	panel.copy_zone_growth()
	var en_copy_status := panel.status_text()
	panel.export_zone_growth(target)
	var en_export_status := panel.status_text()
	i18n_ok = _check(
		FileAccess.get_file_as_string(target) == text_before
			and en_copy_status
				== "Clipboard unavailable; 8 zone growth rows recorded."
			and en_export_status
				== "Exported 8 zone growth rows to zone_growth.tsv."
			and str(en_snapshot.get("copy", "")) == "Copy"
			and str(en_snapshot.get("export", "")) == "Export TSV",
		"i18n.en_baseline"
	) and i18n_ok
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(payload, plan)
	var de_snapshot: Dictionary = panel.accessibility_snapshot()
	panel.copy_zone_growth()
	var de_copy_status := panel.status_text()
	var de_copy_text: String = panel.last_copied_text()
	panel.export_zone_growth(target)
	var de_export_status := panel.status_text()
	var de_text := FileAccess.get_file_as_string(target)
	i18n_ok = _check(
		panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren"
			and panel.copy_button().text != en_copy_label
			and panel.export_button().text != en_export_label,
		"i18n.de_labels"
	) and i18n_ok
	i18n_ok = _check(
		panel.export_columns() != en_columns
			and panel.export_columns()[COL_TYPE] == "Typ"
			and panel.export_columns()[COL_KIND] == "Art"
			and panel.export_columns()[COL_READY] == "Bereit"
			and panel.export_columns()[COL_REASON] == "Grund"
			and panel.export_columns()[COL_ROAD_DISTANCE]
				== "Straßenabstand (m)"
			and panel.export_columns()[COL_STATUS] == "Planstatus"
			and panel.export_columns()[COL_MISSING] == "Fehlend",
		"i18n.de_columns"
	) and i18n_ok
	i18n_ok = _check(
		de_text == de_copy_text
			and de_text.begins_with(
				"# Zonenwachstum — 5 bemalte Zellen · 1 bereit · 4 blockiert\n")
			and de_text.contains("\nÜbersicht\t")
			and de_text.contains("\nZelle\t")
			and de_text.contains("\nKandidat\t")
			and de_text.contains("\nZelle\t45\t29\tWohnen\tNein\tKein Bedarf\t")
			and de_text.contains("\tJa\t")
			and de_text.contains("\tNein\t")
			and de_text.contains("Keine Straße")
			and de_text.contains("Keine gültige Platzierung")
				== false
			and de_text.contains("Kein Strom")
			and de_text.contains("Bereit")
			and not de_text.contains("!base.ui."),
		"i18n.de_export_text"
	) and i18n_ok
	i18n_ok = _check(
		de_copy_status.contains("Zwischenablage")
			and de_copy_status.contains("Zonenwachstum-Zeilen")
			and de_copy_status != en_copy_status
			and de_export_status.contains("exportiert")
			and de_export_status != en_export_status
			and not de_export_status.contains("!base.ui."),
		"i18n.de_status"
	) and i18n_ok
	i18n_ok = _check(
		str(de_snapshot.get("copy", "")) == "Kopieren"
			and str(de_snapshot.get("export", "")) == "TSV exportieren"
			and str(de_snapshot.get("copy_desc", ""))
				!= str(en_snapshot.get("copy_desc", ""))
			and str(de_snapshot.get("export_desc", ""))
				!= str(en_snapshot.get("export_desc", ""))
			and not str(de_snapshot.get("status", "")).is_empty()
			and not str(de_snapshot.get("status", "")).contains("!base.ui."),
		"i18n.de_a11y"
	) and i18n_ok
	panel.refresh(absent_fixture[0], absent_fixture[1])
	var de_absent_text: String = panel.export_text()
	i18n_ok = _check(
		de_absent_text.contains("Straßenabstand nicht verfügbar.")
			and de_absent_text.contains("Bereitschaftswert nicht verfügbar.")
			and de_absent_text.contains("Platzierungsfehler nicht verfügbar.")
			and not de_absent_text.contains("!base.ui."),
		"i18n.de_missing_reasons"
	) and i18n_ok
	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	var zone_growth_key_count := 0
	for key in en_table.keys("en"):
		if not str(key).begins_with("base.ui.zone_growth."):
			continue
		zone_growth_key_count += 1
		var raw_en: String = str(en_table.raw(str(key), "en"))
		var raw_de: String = str(de_table.raw(str(key), "de"))
		i18n_ok = _check(
			not raw_en.is_empty() and not raw_de.is_empty()
				and not raw_en.begins_with("!") and not raw_de.begins_with("!"),
			"i18n.key_%s" % str(key)
		) and i18n_ok
	i18n_ok = _check(zone_growth_key_count >= 146,
		"i18n.key_count") and i18n_ok
	i18n.set_locale("en")
	var pseudo_table := {}
	var en_rows_table: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows_table.keys():
		if str(key).begins_with("base.ui.zone_growth."):
			pseudo_table[key] = _pseudo_text(str(en_rows_table[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(payload, plan)
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	panel.copy_zone_growth()
	var pseudo_status := panel.status_text()
	panel.export_zone_growth(target)
	var pseudo_file := FileAccess.get_file_as_string(target)
	i18n_ok = _check(
		str(pseudo_snapshot.get("copy", "")).contains("«")
			and str(pseudo_snapshot.get("export", "")).contains("«")
			and panel.copy_button().text.contains("«")
			and not panel.copy_button().text.contains("!base.ui.")
			and panel.export_columns()[COL_MISSING].contains("«"),
		"i18n.pseudo_labels"
	) and i18n_ok
	i18n_ok = _check(
		pseudo_status.length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.live_label().text.length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy", "")).length()
				<= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("export", "")).length()
				<= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("export_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("status", "")).length()
				<= A11Y_NAME_LIMIT
			and not pseudo_status.contains("!base.ui."),
		"i18n.pseudo_bounds"
	) and i18n_ok
	i18n_ok = _check(
		pseudo_file == panel.export_text()
			and pseudo_file == panel.last_copied_text(),
		"i18n.pseudo_export"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(payload, plan)

	# --- real world wiring: bridge empty/painted, Ctrl+C, pad, photo, Esc ---
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var world_panel = world.zone_growth_panel
	readonly_ok = _check(world_panel != null, "world.panel") and readonly_ok
	if world_panel != null:
		world_panel.set_export_dir(base.path_join("world"))
		readonly_ok = _check(world._toggle_dashboard(),
			"world.open_dashboard") and readonly_ok
		await get_tree().process_frame
		world._update_dashboard()
		readonly_ok = _check(
			not world_panel.actions_visible()
				and world_panel.copy_button().disabled
				and world_panel.export_button().disabled,
			"world.fresh_actions_hidden"
		) and readonly_ok
		var fresh_copy: Dictionary = world_panel.copy_zone_growth()
		readonly_ok = _check(
			str(fresh_copy.get("status", "")) == "empty"
				and str(fresh_copy.get("text", "x")).is_empty(),
			"world.fresh_copy_refused"
		) and readonly_ok
		# Real bridge populated payload (blocked industrial cell) exports.
		var painted: Dictionary = world.core.zone_paint(
			SEED, _packed([[60, 60]]), "industrial")
		readonly_ok = _check(bool(painted.get("ok", false)),
			"world.paint") and readonly_ok
		world._update_dashboard()
		await get_tree().process_frame
		var real_text: String = world_panel.export_text()
		readonly_ok = _check(
			world_panel.actions_visible()
				and real_text.contains("\tIndustrial\tNo\tNo road\t")
				and real_text.contains("\tNo ready cells\tNo\t")
				and not world_panel.copy_button().disabled,
			"world.real_bridge_export"
		) and readonly_ok

		var before_checks := _world_checksums(world.core)
		var before_selected: int = world.selected_id
		var before_paused: bool = world.time_paused
		var before_rate: int = world.time_rate
		var save_path := base.path_join("world.json")
		var save_before: Dictionary = world.core.world_save(save_path)
		readonly_ok = _check(bool(save_before.get("ok", false)),
			"world.save_before") and readonly_ok
		var save_bytes_before := FileAccess.get_file_as_string(save_path)
		readonly_ok = _check(
			not save_bytes_before.is_empty()
				and not save_bytes_before.contains("\"zone_growth\""),
			"world.save_shape") and readonly_ok

		world_panel.refresh(payload, plan)
		pad_ok = _check(world_panel.actions_visible()
			and not world_panel.copy_button().disabled,
			"world.synthetic_actions") and pad_ok
		world_panel.focus_copy()
		var world_copy_req: int = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_C, true))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1
				and world_panel.last_copied_text() == text_before
				and world_panel.has_action_focus()
				and world_panel.focused_action() == "copy",
			"world.ctrl_c_copy"
		) and pad_ok
		world_copy_req = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_A))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1
				and world_panel.has_action_focus(),
			"world.a_copy"
		) and pad_ok
		world_panel.focus_export()
		var world_export_req: int = world_panel.export_requests()
		world._unhandled_input(_key(KEY_SPACE))
		pad_ok = _check(
			world_panel.export_requests() == world_export_req + 1
				and FileAccess.file_exists(
					ProjectSettings.globalize_path(
						base.path_join("world").path_join("zone_growth.tsv")))
				and not world.time_paused,
			"world.space_export"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_left")
				and world_panel.focused_action() == "copy",
			"world.pad_left_action"
		) and pad_ok
		world_export_req = world_panel.export_requests()
		world_panel.focus_export()
		pad_ok = _check(
			world._dispatch_gamepad("ui_accept")
				and world_panel.export_requests() == world_export_req + 1,
			"world.pad_accept_export"
		) and pad_ok
		world_panel.focus_copy()
		world_copy_req = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_ENTER))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1,
			"world.enter_copy"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_up")
				and world_panel.focused_control_id() == "auto_grow",
			"world.action_up_auto_grow"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_up")
				and world_panel.focused_control_id() == "grow",
			"world.auto_grow_up_grow"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_down")
				and world_panel.focused_control_id() == "auto_grow"
				and world._dispatch_gamepad("ui_down")
				and world_panel.focused_control_id() == "copy",
			"world.grow_auto_copy_ring"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_down")
				and world.dashboard_visible
				and not world_panel.has_control_focus(),
			"world.action_down_leaves_section"
		) and pad_ok
		pad_ok = _check(world._toggle_photo_mode(), "world.photo_enter") and pad_ok
		await get_tree().process_frame
		pad_ok = _check(
			not world_panel.actions_visible()
				and world_panel.copy_button().disabled
				and world_panel.export_button().disabled,
			"world.photo_hides_actions"
		) and pad_ok
		var photo_copy: Dictionary = world_panel.copy_zone_growth()
		pad_ok = _check(
			str(photo_copy.get("status", "")) == "closed"
				and str(photo_copy.get("text", "x")).is_empty(),
			"world.photo_refuses_copy"
		) and pad_ok
		pad_ok = _check(world._toggle_photo_mode(), "world.photo_exit") and pad_ok
		await get_tree().process_frame
		pad_ok = _check(
			world_panel.actions_visible()
				and not world_panel.copy_button().disabled,
			"world.photo_restores_actions"
		) and pad_ok
		world_panel.focus_copy()
		world._unhandled_input(_key(KEY_ESCAPE))
		pad_ok = _check(not world.dashboard_visible, "world.esc_close") and pad_ok
		var closed_world_copy: Dictionary = world_panel.copy_zone_growth()
		pad_ok = _check(
			str(closed_world_copy.get("status", "")) == "closed"
				and str(closed_world_copy.get("text", "x")).is_empty(),
			"world.closed_refuses_copy"
		) and pad_ok
		readonly_ok = _check(
			_world_checksums(world.core) == before_checks
				and world.selected_id == before_selected
				and world.time_paused == before_paused
				and world.time_rate == before_rate,
			"world.readonly_checksums"
		) and readonly_ok
		var save_after: Dictionary = world.core.world_save(save_path)
		readonly_ok = _check(
			bool(save_after.get("ok", false))
				and FileAccess.get_file_as_string(save_path) == save_bytes_before
				and not save_bytes_before.contains("\"zone_growth\""),
			"world.readonly_save_bytes"
		) and readonly_ok
	world.queue_free()
	await get_tree().process_frame

	# Repeated copy/export remains deterministic and changes no model state.
	panel.refresh(payload, plan)
	var state_after := JSON.stringify(panel.state())
	for _index in 4:
		panel.copy_zone_growth()
		panel.export_zone_growth(target)
	readonly_ok = _check(
		JSON.stringify(panel.state()) == state_after
			and panel.export_text() == text_before
			and FileAccess.get_file_as_string(target) == text_before
			and panel.last_copy_result().get("rows", -1) == 8,
		"readonly.deterministic"
	) and readonly_ok

	panel.queue_free()
	_remove_tree(base)

	var flags := {
		"copy": copy_ok,
		"export": export_ok,
		"full": full_ok,
		"escape": escape_ok,
		"absent": absent_ok,
		"empty": empty_ok,
		"bounds": bounds_ok,
		"focus": focus_ok,
		"pad": pad_ok,
		"i18n": i18n_ok,
		"readonly": readonly_ok,
	}
	var all_ok := _failures.is_empty()
	for key in flags.keys():
		if not bool(flags[key]):
			all_ok = false
	if all_ok:
		print(
			"ZONE_GROWTH_EXPORT status=ok checks=%d copy=%d export=%d full=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks,
				_flag(flags["copy"]),
				_flag(flags["export"]),
				_flag(flags["full"]),
				_flag(flags["escape"]),
				_flag(flags["absent"]),
				_flag(flags["empty"]),
				_flag(flags["bounds"]),
				_flag(flags["focus"]),
				_flag(flags["pad"]),
				_flag(flags["i18n"]),
				_flag(flags["readonly"]),
			]
		)
		print("ZONE_GROWTH_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("ZONE_GROWTH_EXPORT_FAIL %s" % failure)
	print(
		"ZONE_GROWTH_EXPORT status=failed checks=%d copy=%d export=%d full=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
		% [
			_checks,
			_flag(flags["copy"]),
			_flag(flags["export"]),
			_flag(flags["full"]),
			_flag(flags["escape"]),
			_flag(flags["absent"]),
			_flag(flags["empty"]),
			_flag(flags["bounds"]),
			_flag(flags["focus"]),
			_flag(flags["pad"]),
			_flag(flags["i18n"]),
			_flag(flags["readonly"]),
		]
	)
	print("ZONE_GROWTH_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0


func _packed(cells: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	for cell in cells:
		out.append(int(cell[0]))
		out.append(int(cell[1]))
	return out


func _key(code: int, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


func _world_checksums(core) -> String:
	var population: Dictionary = core.population_state()
	var economy: Dictionary = core.economy_state()
	var construction: Dictionary = core.construction_sites()
	return "%s|%s|%s|%s|%s|%s|%s|%s" % [
		str(core.zone_state(SEED).get("checksum", "")),
		str(core.world_placement_checksum()),
		str(core.road_checksum()),
		str(core.utilities_checksum()),
		str(core.services_checksum()),
		str(construction.get("checksum", "")),
		str(population.get("checksum", "")),
		str(economy.get("checksum", "")),
	]


func _pseudo_text(text: String) -> String:
	var body := ""
	var i := 0
	while i < text.length():
		var ch := text.substr(i, 1)
		if ch == "{":
			var end := text.find("}", i)
			if end >= 0:
				body += text.substr(i, end - i + 1)
				i = end + 1
				continue
		body += str(PSEUDO_ACCENTS.get(ch, ch))
		i += 1
	var target := maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := path.path_join(entry)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)
