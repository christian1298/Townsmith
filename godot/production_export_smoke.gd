extends Node

## Headless contract for F1 Resources & production Copy / Export TSV.
## Covers the full modeled industry-site list independent of the site filter,
## sort mode, 12-row display cap, and payload order; deterministic model order
## (placement id, name, kind, input order tie); localized schema columns; live
## condition/condition-factor; inputs/outputs/rates; TSV escaping;
## absent/non-finite values with localized reasons; atomic export/overwrite/
## directory target; empty/closed/unavailable refusals; row/byte bounds and IO
## failure; focusable Copy/Export actions, focus restore, keyboard Ctrl+C,
## pad Enter/Space/A/Left/Right and world routing; EN/DE/pseudo labels and
## bounded a11y; and read-only panel/world state.

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const ProductionPanel = preload("res://production_panel.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const COL_ID := 0
const COL_NAME := 1
const COL_BLUEPRINT := 2
const COL_KIND := 3
const COL_STATUS := 4
const COL_ACTIVE := 5
const COL_REASON := 6
const COL_WORKERS := 7
const COL_SLOTS := 8
const COL_CONDITION := 9
const COL_FACTOR := 10
const COL_OUTPUT_WORKER := 11
const COL_OUTPUT_DAY := 12
const COL_PRODUCED := 13
const COL_LIFETIME := 14
const COL_INPUTS := 15
const COL_STOCK := 16
const COL_MISSING := 17
const COL_COUNT := 18
const EXPORT_KEYS := [
	"base.ui.production.copy",
	"base.ui.production.copy_desc",
	"base.ui.production.export",
	"base.ui.production.export_desc",
	"base.ui.production.copied",
	"base.ui.production.copy_clipboard_unavailable",
	"base.ui.production.copy_empty",
	"base.ui.production.copy_unavailable",
	"base.ui.production.copy_closed",
	"base.ui.production.copy_store_closed",
	"base.ui.production.exported",
	"base.ui.production.export_empty",
	"base.ui.production.export_unavailable",
	"base.ui.production.export_closed",
	"base.ui.production.export_store_closed",
	"base.ui.production.export_too_large",
	"base.ui.production.export_failed",
	"base.ui.production.export.summary",
	"base.ui.production.export.yes",
	"base.ui.production.export.no",
	"base.ui.production.export.column.id",
	"base.ui.production.export.column.name",
	"base.ui.production.export.column.blueprint",
	"base.ui.production.export.column.kind",
	"base.ui.production.export.column.status",
	"base.ui.production.export.column.active",
	"base.ui.production.export.column.reason",
	"base.ui.production.export.column.workers",
	"base.ui.production.export.column.slots",
	"base.ui.production.export.column.condition",
	"base.ui.production.export.column.condition_factor",
	"base.ui.production.export.column.output_per_worker",
	"base.ui.production.export.column.output_per_day",
	"base.ui.production.export.column.produced_per_day",
	"base.ui.production.export.column.lifetime_produced",
	"base.ui.production.export.column.inputs_per_day",
	"base.ui.production.export.column.stock",
	"base.ui.production.export.column.missing",
	"base.ui.production.missing.id",
	"base.ui.production.missing.name",
	"base.ui.production.missing.blueprint",
	"base.ui.production.missing.kind",
	"base.ui.production.missing.status",
	"base.ui.production.missing.active",
	"base.ui.production.missing.reason",
	"base.ui.production.missing.workers",
	"base.ui.production.missing.slots",
	"base.ui.production.missing.condition",
	"base.ui.production.missing.condition_factor",
	"base.ui.production.missing.output",
	"base.ui.production.missing.output_partial",
	"base.ui.production.missing.inputs",
	"base.ui.production.missing.inputs_partial",
	"base.ui.production.missing.produced",
	"base.ui.production.missing.lifetime",
	"base.ui.production.missing.stock",
]

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _sites(reversed: bool = false) -> Array:
	var sites: Array = [
		{
			"placement_id": 30, "name": "Zeta Mill",
			"blueprint_id": "test:mill", "kind": "farm",
			"workers": 3, "slots": 6, "condition": 0.8,
			"condition_factor": 0.85, "status": "working", "reason": null,
			"output_per_worker_day": {"wood": 0.0, "food": 12.0, "hides": 0.0},
			"output_per_day": {"wood": 0.0, "food": 24.0, "hides": 0.0},
			"produced_per_day": 24.0, "lifetime_produced": 240.0,
			"stock": 42.0, "stock_tracked": true,
			"input_per_day": {"grain": 4.0},
		},
		{
			"placement_id": 12, "name": "Beta Hunt",
			"blueprint_id": "test:hunt", "kind": "hunt",
			"workers": 2, "slots": 4, "condition": 0.75,
			"condition_factor": 0.9, "status": "stalled",
			"reason": "under_construction",
			"output_per_worker_day": {"wood": 0.0, "food": 6.0, "hides": 2.0},
			"output_per_day": {"wood": 0.0, "food": 12.0, "hides": 4.0},
			"produced_per_day": 16.0, "lifetime_produced": 30.0,
			"stock": null, "stock_tracked": false,
			"input_per_day": {},
		},
		{
			"placement_id": 7, "name": "beta farm",
			"blueprint_id": "test:farm", "kind": "farm",
			"workers": 1, "slots": 2, "condition": 0.55,
			"condition_factor": 1.0, "status": "working", "reason": null,
			"output_per_worker_day": {"wood": 0.0, "food": 10.0, "hides": 0.0},
			"output_per_day": {"wood": 0.0, "food": 10.0, "hides": 0.0},
			"produced_per_day": 10.0, "lifetime_produced": 50.0,
			"stock": null, "stock_tracked": false,
			"input_per_day": {"grain": 2.5, "arrows": 1.0},
		},
		{
			"placement_id": 3, "name": "",
			"blueprint_id": "test:mist", "kind": "lumberjack",
			"workers": 0, "slots": 2, "condition": 0.4,
			"condition_factor": 0.5, "status": "no_workers",
			"reason": "no_workers",
			"output_per_worker_day": {"wood": 8.0, "food": 0.0, "hides": 0.0},
			"output_per_day": {"wood": 0.0, "food": 0.0, "hides": 0.0},
			"produced_per_day": 0.0, "lifetime_produced": 0.0,
			"stock": null, "stock_tracked": false,
		},
		{
			"placement_id": 20, "name": "Tricky \"Tab\"\tSite\nLine",
			"blueprint_id": "mod:tricky", "kind": "hunt",
			"workers": 2, "slots": null, "condition": NAN,
			"condition_factor": NAN, "status": "no_power",
			"reason": "no_power",
			"output_per_worker_day": {"wood": 0.0, "food": NAN, "hides": 2.0},
			"produced_per_day": NAN, "lifetime_produced": NAN,
			"stock": null, "stock_tracked": false,
			"input_per_day": {"clay": 1.5},
		},
		{
			"placement_id": 5, "name": "Alpha Farm",
			"blueprint_id": "test:farm", "kind": "farm",
			"workers": 0, "slots": 2, "condition": 0.0,
			"condition_factor": 0.25, "status": "missing", "reason": null,
			"output_per_worker_day": {"wood": 0.0, "food": 12.0, "hides": 0.0},
			"output_per_day": {"wood": 0.0, "food": 0.0, "hides": 0.0},
			"produced_per_day": 0.0, "lifetime_produced": 0.0,
			"stock": null, "stock_tracked": false,
			"input_per_day": {},
		},
		{
			"placement_id": 40, "name": "Gamma Hunt",
			"blueprint_id": "test:hunt", "kind": "hunt",
			"slots": null, "condition": null,
			"condition_factor": 0.8, "status": "working", "reason": null,
			"output_per_worker_day": {"wood": 0.0, "food": 6.0, "hides": 2.0},
			"output_per_day": {"wood": 0.0, "food": 6.0, "hides": 2.0},
			"produced_per_day": 8.0, "lifetime_produced": 80.0,
			"stock": null, "stock_tracked": false,
			"input_per_day": {"clay": 0.5},
		},
		{
			"placement_id": 9, "name": "Alpha Hunt",
			"blueprint_id": "", "kind": "hunt",
			"workers": 2, "slots": 4, "condition": 0.5,
			"status": "stalled", "reason": "under_construction",
			"output_per_worker_day": {"wood": 0.0, "food": 6.0, "hides": 2.0},
			"output_per_day": {"wood": 0.0, "food": 12.0, "hides": 4.0},
			"produced_per_day": 16.0, "lifetime_produced": 30.0,
			"stock": null, "stock_tracked": false,
		},
	]
	if reversed:
		sites.reverse()
	return sites


func _stockpile() -> Array:
	return [
		{
			"id": "wood", "name": "Wood", "unit": "units", "available": true,
			"missing": false, "status": "surplus", "amount": 120.0,
			"produced_per_day": 16.0, "consumed_per_day": 0.0,
			"net_per_day": 16.0,
		},
		{
			"id": "food", "name": "Food", "unit": "units", "available": true,
			"missing": false, "status": "surplus", "amount": 80.0,
			"produced_per_day": 30.0, "consumed_per_day": 20.0,
			"net_per_day": 10.0,
		},
		{
			"id": "hides", "name": "Hides", "unit": "units", "available": true,
			"missing": false, "status": "balanced", "amount": 5.0,
			"produced_per_day": 4.0, "consumed_per_day": 4.0,
			"net_per_day": 0.0,
		},
		{
			"id": "materials", "name": "Materials", "unit": "litres",
			"available": true, "missing": false, "status": "not_modeled",
			"reason": "rates_not_modeled", "amount": 50000.0,
		},
	]


func _payload(reversed: bool = false) -> Dictionary:
	var sites := _sites(reversed)
	return {
		"ok": true, "seed": SEED, "open": true, "empty": false,
		"site_count": sites.size(), "shown_sites": sites.size(),
		"overflow_sites": 0, "working_sites": 3, "stalled_sites": 2,
		"no_worker_sites": 1, "total_workers": 12, "total_slots": 30,
		"materials_stock": 50000,
		"stockpile": _stockpile(), "sites": sites,
		"supplies": {
			"food_available": true, "food_supply": 0.9,
			"water_available": true, "water_supply": 1.0,
			"power_available": true, "power_supply": 0.8,
		},
		"waste": {
			"open": true, "generated": 12.0, "collected": 9.0,
			"diverted": 3.0, "uncollected": 0.0,
		},
	}


func _empty_payload() -> Dictionary:
	return {
		"ok": true, "seed": SEED, "open": true, "empty": true,
		"site_count": 0, "shown_sites": 0, "overflow_sites": 0,
		"working_sites": 0, "stalled_sites": 0, "no_worker_sites": 0,
		"total_workers": 0, "total_slots": 0,
		"stockpile": [], "sites": [], "supplies": {},
		"waste": {"open": false},
	}


func _closed_payload() -> Dictionary:
	return {
		"ok": true, "seed": SEED, "open": false, "empty": true,
		"site_count": 0, "shown_sites": 0, "overflow_sites": 0,
		"working_sites": 0, "stalled_sites": 0, "no_worker_sites": 0,
		"total_workers": 0, "total_slots": 0,
		"stockpile": [], "sites": [], "supplies": {},
		"waste": {"open": false},
	}


func _unavailable_payload() -> Dictionary:
	return {"ok": false, "error_code": "seed_mismatch"}


func _cap_payload(reversed: bool = false) -> Dictionary:
	var sites: Array = []
	for index in 14:
		sites.append({
			"placement_id": 101 + index,
			"name": "Cap Site %d" % (101 + index),
			"blueprint_id": "test:cap", "kind": "farm",
			"workers": 1, "slots": 2, "condition": 0.9,
			"condition_factor": 1.0, "status": "working", "reason": null,
			"output_per_worker_day": {"wood": 0.0, "food": 1.0, "hides": 0.0},
			"output_per_day": {"wood": 0.0, "food": 1.0, "hides": 0.0},
			"produced_per_day": 1.0, "lifetime_produced": 5.0,
			"stock": null, "stock_tracked": false,
			"input_per_day": {"clay": 1.0},
		})
	if reversed:
		sites.reverse()
	return {
		"ok": true, "seed": SEED, "open": true, "empty": false,
		"site_count": sites.size(), "shown_sites": sites.size(),
		"overflow_sites": 2, "working_sites": 14, "stalled_sites": 0,
		"no_worker_sites": 0, "total_workers": 14, "total_slots": 28,
		"stockpile": _stockpile(), "sites": sites,
		"supplies": {}, "waste": {"open": false},
	}


func _row_ids(rows: Array) -> Array:
	var ids: Array = []
	for row in rows:
		ids.append(str((row as Array)[COL_ID]))
	return ids


func _row_for_id(rows: Array, id: String) -> Array:
	for row in rows:
		var cells: Array = row
		if cells.size() > 0 and str(cells[COL_ID]) == id:
			return cells
	return []


func _world_checksums(core) -> String:
	return "%s|%s|%s|%s|%s|%s|%s" % [
		str(core.world_placement_checksum()),
		str(core.construction_checksum()),
		str(core.population_checksum()),
		str(core.economy_checksum()),
		str(core.industry_checksum()),
		str(core.utilities_checksum()),
		str(core.services_checksum()),
	]


func _pseudo_text(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var body := ""
	var cursor := 0
	for match in re.search_all(text):
		body += _accent(text.substr(cursor, match.get_start() - cursor))
		body += match.get_string()
		cursor = match.get_end()
	body += _accent(text.substr(cursor))
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _accent(text: String) -> String:
	var out := ""
	for index in text.length():
		var character := text.substr(index, 1)
		out += str(PSEUDO_ACCENTS.get(character, character))
	return out


func _key(code: int, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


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


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var filter_ok := true
	var sort_ok := true
	var cap_ok := true
	var escape_ok := true
	var absent_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var i18n = WorldI18n.new("en")
	var panel = ProductionPanel.new()
	panel.name = "ProductionExportPanel"
	add_child(panel)
	panel.configure(i18n)
	var base := OS.get_user_data_dir().path_join("production_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	panel.set_export_dir(base.path_join("default"))
	await get_tree().process_frame

	# --- UI defaults / bare refusal before any payload ----------------------
	full_ok = _check(
		panel.copy_button() != null
			and panel.copy_button().focus_mode == Control.FOCUS_ALL
			and panel.export_button() != null
			and panel.export_button().focus_mode == Control.FOCUS_ALL
			and not panel.actions_visible()
			and panel.copy_button().disabled and panel.export_button().disabled,
		"ui.actions_built"
	) and full_ok
	export_ok = _check(
		panel.export_filename() == "production.tsv"
			and panel.export_path()
				== base.path_join("default").path_join("production.tsv")
			and panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"export.path_and_default_bounds"
	) and export_ok
	var bare = ProductionPanel.new()
	bare.configure(i18n)
	bare.set_export_dir(base.path_join("bare"))
	var bare_copy: Dictionary = bare.copy_production()
	var bare_export: Dictionary = bare.export_production()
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
		"refuse.bare_unavailable"
	) and empty_ok
	bare.free()

	# --- full modeled fixture: schema, order, live condition, absent fields --
	var payload := _payload()
	var state_before := JSON.stringify(panel.refresh(payload))
	full_ok = _check(panel.actions_visible(), "actions.visible") and full_ok
	full_ok = _check(
		not panel.copy_button().disabled
			and not panel.export_button().disabled
			and panel.copy_button().text == "Copy"
			and panel.export_button().text == "Export TSV",
		"actions.enabled_labels"
	) and full_ok
	var expected_columns := [
		"ID", "Name", "Blueprint", "Kind", "Status", "Active", "Reason",
		"Workers", "Slots", "Condition", "Condition factor",
		"Output/worker/day", "Output/day", "Produced/day",
		"Lifetime produced", "Inputs/day", "Stock", "Missing",
	]
	var columns: Array = panel.export_columns()
	full_ok = _check(columns == expected_columns, "schema.columns") and full_ok
	var rows: Array = panel.export_rows()
	full_ok = _check(
		rows.size() == 8
			and _row_ids(rows)
				== ["3", "5", "7", "9", "12", "20", "30", "40"],
		"schema.model_order"
	) and full_ok
	var row3 := _row_for_id(rows, "3")
	var row5 := _row_for_id(rows, "5")
	var row9 := _row_for_id(rows, "9")
	var row12 := _row_for_id(rows, "12")
	var row20 := _row_for_id(rows, "20")
	var row30 := _row_for_id(rows, "30")
	var row40 := _row_for_id(rows, "40")
	full_ok = _check(
		row30.size() == COL_COUNT
			and str(row30[COL_NAME]) == "Zeta Mill"
			and str(row30[COL_BLUEPRINT]) == "test:mill"
			and str(row30[COL_KIND]) == "Farm"
			and str(row30[COL_STATUS]) == "Working"
			and str(row30[COL_ACTIVE]) == "Yes"
			and str(row30[COL_REASON]) == "—"
			and str(row30[COL_WORKERS]) == "3"
			and str(row30[COL_SLOTS]) == "6"
			and str(row30[COL_CONDITION]) == "80%"
			and str(row30[COL_FACTOR]) == "85%"
			and str(row30[COL_OUTPUT_WORKER])
				== "Wood 0 · Food 12 · Hides 0"
			and str(row30[COL_OUTPUT_DAY])
				== "Wood 0 · Food 24 · Hides 0"
			and str(row30[COL_PRODUCED]) == "24"
			and str(row30[COL_LIFETIME]) == "240"
			and str(row30[COL_INPUTS]) == "Grain 4"
			and str(row30[COL_STOCK]) == "42"
			and str(row30[COL_MISSING]) == "—",
		"full.live_condition_efficiency_and_rates"
	) and full_ok
	full_ok = _check(
		str(row12[COL_STATUS]) == "Stalled"
			and str(row12[COL_ACTIVE]) == "No"
			and str(row12[COL_REASON]) == "Under construction"
			and str(row12[COL_CONDITION]) == "75%"
			and str(row12[COL_FACTOR]) == "90%"
			and str(row12[COL_INPUTS]) == "—"
			and str(row12[COL_STOCK]) == "—"
			and str(row12[COL_MISSING])
				== "Recipe inputs not modelled. Per-site stock not tracked; city stockpile authoritative.",
		"full.stalled_reason_and_missing_reasons"
	) and full_ok
	for row in rows:
		var cells: Array = row
		full_ok = _check(cells.size() == COL_COUNT, "schema.row_width") and full_ok

	escape_ok = _check(
		str(row20[COL_NAME]) == "Tricky \"Tab\"\tSite\nLine"
			and panel.tsv_escape("a\tb") == "\"a\tb\""
			and panel.tsv_escape("a\"b") == "\"a\"\"b\""
			and panel.tsv_escape("a\nb") == "\"a\nb\""
			and panel.tsv_escape("plain") == "plain",
		"escape.cells_and_helper"
	) and escape_ok
	absent_ok = _check(
		str(row3[COL_NAME]) == "—"
			and str(row3[COL_KIND]) == "Lumberjack"
			and str(row3[COL_STATUS]) == "No workers"
			and str(row3[COL_ACTIVE]) == "No"
			and str(row3[COL_REASON]) == "No workers assigned"
			and str(row3[COL_CONDITION]) == "40%"
			and str(row3[COL_FACTOR]) == "50%"
			and str(row3[COL_MISSING]).contains("Building name unavailable.")
			and str(row3[COL_MISSING]).contains("Recipe inputs not modelled.")
			and str(row3[COL_MISSING]).contains("Per-site stock not tracked"),
		"absent.empty_name_and_inputs"
	) and absent_ok
	absent_ok = _check(
		str(row9[COL_BLUEPRINT]) == "—"
			and str(row9[COL_MISSING]).contains("Blueprint unavailable.")
			and str(row9[COL_FACTOR]) == "—"
			and str(row9[COL_MISSING]).contains("Condition factor unavailable.")
			and str(row9[COL_MISSING]).contains("Recipe inputs not modelled.")
			and str(row9[COL_MISSING]).contains("Per-site stock not tracked"),
		"absent.blueprint_factor"
	) and absent_ok
	absent_ok = _check(
		str(row20[COL_CONDITION]) == "—"
			and str(row20[COL_FACTOR]) == "—"
			and str(row20[COL_SLOTS]) == "—"
			and str(row20[COL_OUTPUT_WORKER])
				== "Wood 0 · Food — · Hides 2"
			and str(row20[COL_OUTPUT_DAY]) == "—"
			and str(row20[COL_PRODUCED]) == "—"
			and str(row20[COL_LIFETIME]) == "—"
			and str(row20[COL_MISSING]).contains("Job slots unavailable.")
			and str(row20[COL_MISSING]).contains("Condition unavailable.")
			and str(row20[COL_MISSING]).contains("Condition factor unavailable.")
			and str(row20[COL_MISSING]).contains("Some output rates unavailable.")
			and str(row20[COL_MISSING]).contains("Output rates unavailable.")
			and str(row20[COL_MISSING]).contains("Produced per day unavailable.")
			and str(row20[COL_MISSING]).contains("Lifetime production unavailable.")
			and str(row20[COL_MISSING]).contains("Per-site stock not tracked")
			and not str(row20[COL_PRODUCED]).contains("0"),
		"absent.nonfinite_fields"
	) and absent_ok
	absent_ok = _check(
		str(row5[COL_STATUS]) == "Missing"
			and str(row5[COL_REASON]) == "—"
			and str(row5[COL_MISSING]).contains("Shortage reason unavailable.")
			and str(row5[COL_CONDITION]) == "0%"
			and str(row5[COL_FACTOR]) == "25%",
		"absent.missing_reason"
	) and absent_ok
	absent_ok = _check(
		str(row40[COL_WORKERS]) == "—"
			and str(row40[COL_SLOTS]) == "—"
			and str(row40[COL_CONDITION]) == "—"
			and str(row40[COL_FACTOR]) == "80%"
			and str(row40[COL_MISSING]).contains("Worker count unavailable.")
			and str(row40[COL_MISSING]).contains("Job slots unavailable.")
			and str(row40[COL_MISSING]).contains("Condition unavailable."),
		"absent.workers_slots_condition"
	) and absent_ok
	var text_before: String = panel.export_text()
	export_ok = _check(
		text_before.begins_with(
			"# Resources & production — 8 sites · 3 working · 2 stalled · 12/30 workers\n"
			+ "ID\tName\tBlueprint\tKind\tStatus\tActive\tReason\tWorkers\tSlots\tCondition\tCondition factor\tOutput/worker/day\tOutput/day\tProduced/day\tLifetime produced\tInputs/day\tStock\tMissing\n"
		)
			and text_before.ends_with("\n")
			and not text_before.contains("\r")
			and text_before.contains("\"Tricky \"\"Tab\"\"\tSite\nLine\"")
			and text_before == panel.export_text(),
		"export.header_escaping_trailing_newline"
	) and export_ok

	# --- filter/sort/cap/payload-order independence --------------------------
	panel.set_filter("farm")
	var filtered_state := panel.state()
	sort_ok = _check(
		bool(filtered_state.get("filter_active", false))
			and int(filtered_state.get("shown_sites", 0)) == 3
			and panel.export_text() == text_before
			and _row_ids(panel.export_rows())
				== ["3", "5", "7", "9", "12", "20", "30", "40"],
		"filter.export_all"
	) and sort_ok
	panel.select_sort("name")
	_check(panel.sort_mode() == "name", "sort.name_selected")
	sort_ok = _check(
		panel.sort_mode() == "name"
			and panel.export_text() == text_before
			and _row_ids(panel.export_rows())
				== ["3", "5", "7", "9", "12", "20", "30", "40"],
		"sort.name_export_all"
	) and sort_ok
	panel.select_sort("output")
	panel.select_sort("condition")
	panel.select_sort("status")
	sort_ok = _check(
		panel.sort_mode() == "status"
			and panel.export_text() == text_before,
		"sort.all_modes_export_all"
	) and sort_ok
	panel.clear_filter(true)
	panel.select_sort("default")
	panel.refresh(_payload(true))
	filter_ok = _check(
		panel.export_text() == text_before
			and _row_ids(panel.export_rows())
				== ["3", "5", "7", "9", "12", "20", "30", "40"],
		"filter.reversed_payload_order_independent"
	) and filter_ok
	# No-match filter still exports every modeled site.
	panel.refresh(_payload())
	panel.set_filter("no-such-site-zzz")
	filter_ok = _check(
		bool(panel.state().get("no_match", false))
			and panel.actions_visible()
			and not panel.copy_button().disabled
			and panel.export_text() == text_before,
		"filter.no_match_export_all"
	) and filter_ok
	panel.clear_filter(true)
	# Display cap independent export.
	panel.refresh(_cap_payload())
	var cap_rows: Array = panel.export_rows()
	var cap_ids := _row_ids(cap_rows)
	var cap_text: String = panel.export_text()
	cap_ok = _check(
		int(panel.state().get("shown_sites", 0)) == 12
			and int(panel.state().get("overflow_sites", 0)) == 2
			and cap_rows.size() == 14
			and int(cap_ids[0]) == 101
			and int(cap_ids[13]) == 114,
		"cap.export_beyond_display"
	) and cap_ok
	panel.set_filter("cap")
	panel.select_sort("name")
	panel.refresh(_cap_payload(true))
	cap_ok = _check(
		int(panel.state().get("shown_sites", 0)) == 12
			and panel.sort_mode() == "name"
			and panel.filter_active()
			and panel.export_text() == cap_text
			and _row_ids(panel.export_rows()) == cap_ids,
		"cap.filter_sort_reverse_independent"
	) and cap_ok
	# Restore full fixture for copy/export/focus checks.
	panel.refresh(_payload())
	panel.clear_filter(true)
	panel.select_sort("default")

	# --- copy: headless clipboard fallback and non-mutation ------------------
	var copy_before: int = panel.copy_requests()
	var copy_result: Dictionary = panel.copy_production()
	copy_ok = _check(
		panel.copy_requests() == copy_before + 1,
		"copy.requests"
	) and copy_ok
	copy_ok = _check(
		bool(copy_result.get("ok", false))
			and str(copy_result.get("status", "")) == "unavailable"
			and not bool(copy_result.get("written", true))
			and not bool(copy_result.get("clipboard", true))
			and str(copy_result.get("reason", "")) == "headless"
			and DisplayServer.get_name() == "headless"
			and int(copy_result.get("rows", -1)) == 8
			and not bool(copy_result.get("filtered", true)),
		"copy.headless_counts"
	) and copy_ok
	copy_ok = _check(
		str(copy_result.get("text", "")) == text_before
			and panel.last_copied_text() == text_before
			and panel.status_text()
				== "Clipboard unavailable; 8 industry site rows recorded."
			and panel.status_visible()
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement_kind() == "copy"
			and panel.last_announcement().length() <= A11Y_STATUS_LIMIT
			and panel.live_region().accessibility_live == 1,
		"copy.text_status_announce"
	) and copy_ok
	readonly_ok = _check(
		JSON.stringify(panel.state()) == state_before
			and not FileAccess.file_exists(
				ProjectSettings.globalize_path(panel.export_path())),
		"readonly.copy_no_mutation"
	) and readonly_ok

	# --- export: atomic write, overwrite, directory target, failure ----------
	var target := base.path_join("out").path_join("production.tsv")
	var export_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_production(target)
	export_ok = _check(
		panel.export_requests() == export_before + 1,
		"export.requests"
	) and export_ok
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
			and panel.status_text().ends_with("to production.tsv.")
			and panel.status_text().begins_with("Exported 8 industry site rows")
			and panel.last_announcement_kind() == "export"
			and panel.last_announcement().length() <= A11Y_STATUS_LIMIT,
		"export.file_status"
	) and export_ok
	var sentinel_file := FileAccess.open(target, FileAccess.WRITE)
	if sentinel_file != null:
		sentinel_file.store_string("SENTINEL\n")
		sentinel_file.close()
	var overwritten: Dictionary = panel.export_production(target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp"),
		"export.overwrite_atomic"
	) and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = panel.export_production(dir_target)
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", ""))
				== dir_target.path_join("production.tsv")
			and FileAccess.file_exists(
				dir_target.path_join("production.tsv")),
		"export.directory_target"
	) and export_ok

	# --- bounds + IO failure before touching existing files ------------------
	panel.set_export_bounds(5, 0)
	var too_many: Dictionary = panel.export_production(base.path_join("too_many.tsv"))
	bounds_ok = _check(
		not bool(too_many.get("ok", true))
			and str(too_many.get("status", "")) == "too_large"
			and str(too_many.get("error", "")) == "too_large"
			and not bool(too_many.get("written", true))
			and panel.status_text() == "Production sites too large to export."
			and panel.last_announcement_kind() == "export"
			and not FileAccess.file_exists(base.path_join("too_many.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"bounds.rows"
	) and bounds_ok
	panel.set_export_bounds(0, 20)
	var too_big: Dictionary = panel.export_production(base.path_join("too_big.tsv"))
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
	var failure_target := blocked_parent.path_join("production.tsv")
	var failed: Dictionary = panel.export_production(failure_target)
	bounds_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and panel.status_text().begins_with("Export failed:")
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and not FileAccess.file_exists(failure_target)
			and not FileAccess.file_exists(failure_target + ".tmp")
			and FileAccess.get_file_as_string(target) == text_before,
		"bounds.io_failure"
	) and bounds_ok

	# --- empty/closed/unavailable refusals preserve existing export ----------
	panel.refresh(_payload())
	panel.visible = false
	empty_ok = _check(
		not panel.actions_visible(),
		"refuse.hidden_actions_not_visible"
	) and empty_ok
	var closed_copy: Dictionary = panel.copy_production()
	var closed_export: Dictionary = panel.export_production(base.path_join("closed.tsv"))
	empty_ok = _check(
		not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "closed"
			and str(closed_copy.get("reason", "")) == "closed"
			and str(closed_copy.get("text", "x")).is_empty()
			and not bool(closed_export.get("ok", true))
			and str(closed_export.get("status", "")) == "closed"
			and str(closed_export.get("error", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and panel.status_text()
				== "Production panel closed; nothing to export."
			and not FileAccess.file_exists(base.path_join("closed.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"refuse.panel_closed"
	) and empty_ok
	panel.visible = true
	panel.refresh(_payload())
	panel.export_production(target)
	panel.refresh(_closed_payload())
	var store_closed_copy: Dictionary = panel.copy_production()
	var store_closed_export: Dictionary = panel.export_production(
		base.path_join("store_closed.tsv"))
	empty_ok = _check(
		not panel.actions_visible()
			and panel.copy_button().disabled and panel.export_button().disabled
			and str(store_closed_copy.get("status", "")) == "store_closed"
			and str(store_closed_export.get("status", "")) == "store_closed"
			and str(store_closed_export.get("error", "")) == "store_closed"
			and not bool(store_closed_export.get("written", true))
			and panel.status_text()
				== "Industry store closed; nothing to export."
			and not FileAccess.file_exists(base.path_join("store_closed.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"refuse.store_closed"
	) and empty_ok
	panel.refresh(_payload())
	panel.export_production(target)
	panel.refresh(_empty_payload())
	var empty_copy: Dictionary = panel.copy_production()
	var empty_export: Dictionary = panel.export_production(base.path_join("empty.tsv"))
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
				== "No industry sites to export."
			and not FileAccess.file_exists(base.path_join("empty.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"refuse.empty"
	) and empty_ok
	panel.refresh(_unavailable_payload())
	var unavailable_copy: Dictionary = panel.copy_production()
	var unavailable_export: Dictionary = panel.export_production(
		base.path_join("unavailable.tsv"))
	empty_ok = _check(
		not panel.actions_visible()
			and str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_export.get("status", "")) == "unavailable"
			and str(unavailable_export.get("error", "")) == "unavailable"
			and not bool(unavailable_export.get("written", true))
			and panel.status_text()
				== "Production data unavailable; nothing to export."
			and not FileAccess.file_exists(base.path_join("unavailable.tsv")),
		"refuse.unavailable"
	) and empty_ok

	# --- focus / pad / keyboard / Ctrl+C / focus restore ---------------------
	panel.refresh(_payload())
	await get_tree().process_frame
	panel.focus_first()
	panel.focus_copy()
	focus_ok = _check(
		panel.focused_action() == "copy"
			and panel.has_action_focus()
			and panel.has_control_focus()
			and not panel.has_row_focus(),
		"focus.copy_state"
	) and focus_ok
	focus_ok = _check(panel.action_focus_neighbors_ok(), "focus.action_neighbors") and focus_ok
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
	copy_req = panel.copy_requests()
	panel.copy_button().pressed.emit()
	pad_ok = _check(
		panel.copy_requests() == copy_req + 1,
		"click.copy"
	) and pad_ok
	focus_ok = _check(
		panel.focus_export() and panel.focused_action() == "export",
		"focus.export"
	) and focus_ok
	var export_req: int = panel.export_requests()
	pad_ok = _check(
		panel.handle_pad("ui_accept") and panel.export_requests() == export_req + 1,
		"pad.accept_export"
	) and pad_ok
	export_req = panel.export_requests()
	pad_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.export_requests() == export_req + 1,
		"key.enter_export"
	) and pad_ok
	export_req = panel.export_requests()
	panel.export_button().pressed.emit()
	pad_ok = _check(
		panel.export_requests() == export_req + 1,
		"click.export"
	) and pad_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_req + 1,
		"key.ctrl_c_action_focus"
	) and focus_ok
	panel.focus_first()
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.has_row_focus()
			and panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_req + 1,
		"key.ctrl_c_row_focus"
	) and focus_ok
	# Action up returns to the last row; down wraps to Search when filtering.
	panel.focus_copy()
	pad_ok = _check(
		panel.handle_pad("ui_up") and panel.has_row_focus()
			and panel.focused_index() == panel.rows().size() - 1,
		"pad.up_to_last_row"
	) and pad_ok
	panel.focus_copy()
	pad_ok = _check(
		panel.handle_pad("ui_down") and panel.has_search_focus(),
		"pad.down_to_search"
	) and pad_ok
	# Existing filter/sort/row navigation remains unchanged.
	focus_ok = _check(
		panel.focus_search() and panel.handle_pad("ui_down")
			and panel.has_row_focus() and panel.focused_index() == 0,
		"focus.search_down_row"
	) and focus_ok
	focus_ok = _check(
		panel.focus_last() and panel.handle_pad("ui_down")
			and panel.has_search_focus(),
		"focus.last_down_search"
	) and focus_ok
	focus_ok = _check(
		panel.focus_sort() and panel.handle_pad("ui_left")
			and panel.sort_mode() == "status" and panel.has_sort_focus()
			and panel.handle_pad("ui_right")
			and panel.sort_mode() == "default" and panel.has_sort_focus(),
		"focus.sort_cycle_unchanged"
	) and focus_ok
	panel.select_sort("default")
	# Action focus survives a refresh while populated, then releases when empty.
	panel.focus_copy()
	panel.refresh(_payload())
	focus_ok = _check(
		panel.has_action_focus() and panel.focused_action() == "copy",
		"focus.action_survives_refresh"
	) and focus_ok
	panel.refresh(_empty_payload())
	focus_ok = _check(
		not panel.has_action_focus() and not panel.focus_copy()
			and not panel.actions_visible(),
		"focus.action_released_when_empty"
	) and focus_ok
	panel.refresh(_payload())

	# --- EN/DE/pseudo labels, headers, status and bounded a11y ---------------
	var en_snapshot: Dictionary = panel.a11y_snapshot()
	var en_copy_label := panel.copy_button().text
	var en_export_label := panel.export_button().text
	var en_columns: Array = panel.export_columns()
	panel.copy_production()
	var en_copy_status := panel.status_text()
	panel.export_production(target)
	var en_export_status := panel.status_text()
	var en_text := FileAccess.get_file_as_string(target)
	i18n_ok = _check(
		en_text == text_before and en_text.begins_with(
			"# Resources & production — 8 sites · 3 working · 2 stalled · 12/30 workers\n")
			and en_copy_status
				== "Clipboard unavailable; 8 industry site rows recorded."
			and en_export_status
				== "Exported 8 industry site rows to production.tsv."
			and str(en_snapshot.get("copy", "")) == "Copy"
			and str(en_snapshot.get("export", "")) == "Export TSV",
		"i18n.en_baseline"
	) and i18n_ok
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(_payload())
	panel.copy_production()
	var de_copy_status := panel.status_text()
	var de_copy_text: String = panel.last_copied_text()
	panel.export_production(target)
	var de_export_status := panel.status_text()
	var de_text := FileAccess.get_file_as_string(target)
	var de_snapshot: Dictionary = panel.a11y_snapshot()
	i18n_ok = _check(
		panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren"
			and panel.copy_button().text != en_copy_label
			and panel.export_button().text != en_export_label,
		"i18n.de_labels"
	) and i18n_ok
	i18n_ok = _check(
		panel.export_columns() != en_columns
			and panel.export_columns()[COL_BLUEPRINT] == "Bauplan"
			and panel.export_columns()[COL_KIND] == "Art"
			and panel.export_columns()[COL_FACTOR] == "Zustandsfaktor"
			and panel.export_columns()[COL_INPUTS] == "Einsatz/Tag"
			and panel.export_columns()[COL_MISSING] == "Fehlend",
		"i18n.de_columns"
	) and i18n_ok
	i18n_ok = _check(
		de_text == de_copy_text
			and de_text.begins_with(
				"# Ressourcen & Produktion — 8 Standorte · 3 aktiv · 2 gestaut · 12/30 Arbeiter\n")
			and de_text.contains("\tZeta Mill\ttest:mill\tBauernhof\tArbeitet\tJa\t—\t3\t6\t80%\t85%\t")
			and de_text.contains("Gebäudename nicht verfügbar.")
			and de_text.contains("Rezepteinsatz nicht modelliert.")
			and de_text.contains("Standortbestand nicht erfasst; Stadtlager ist maßgeblich.")
			and not de_text.contains("!base.ui."),
		"i18n.de_export_text"
	) and i18n_ok
	i18n_ok = _check(
		de_copy_status.contains("Zwischenablage")
			and de_copy_status.contains("Industriestandort-Zeilen")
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
	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	for key in EXPORT_KEYS:
		var raw_en: String = str(en_table.raw(key, "en"))
		var raw_de: String = str(de_table.raw(key, "de"))
		i18n_ok = _check(
			not raw_en.is_empty() and not raw_de.is_empty()
				and not raw_en.begins_with("!") and not raw_de.begins_with("!"),
			"i18n.key_%s" % key
		) and i18n_ok
	i18n.set_locale("en")
	var pseudo_table := {}
	var en_rows_table: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows_table.keys():
		if str(key).begins_with("base.ui.production."):
			pseudo_table[key] = _pseudo_text(str(en_rows_table[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(_payload())
	var pseudo_snapshot: Dictionary = panel.a11y_snapshot()
	panel.copy_production()
	var pseudo_status := panel.status_text()
	panel.export_production(target)
	var pseudo_file := FileAccess.get_file_as_string(target)
	i18n_ok = _check(
		str(pseudo_snapshot.get("copy", "")).contains("«")
			and str(pseudo_snapshot.get("export", "")).contains("«")
			and panel.copy_button().text.contains("«")
			and not panel.copy_button().text.contains("!base.ui."),
		"i18n.pseudo_labels"
	) and i18n_ok
	i18n_ok = _check(
		pseudo_status.length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.live_region().text.length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("export", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("export_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("status", "")).length() <= A11Y_NAME_LIMIT
			and not pseudo_status.contains("!base.ui."),
		"i18n.pseudo_bounds"
	) and i18n_ok
	i18n_ok = _check(
		pseudo_file == panel.export_text()
			and pseudo_file == panel.last_copied_text()
			and panel.export_columns()[COL_MISSING].contains("«"),
		"i18n.pseudo_export"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(_payload())

	# --- real world wiring: Ctrl+C, keyboard actions, pad, B/Esc, photo, read-only
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var world_panel = world.production_panel
	readonly_ok = _check(world_panel != null, "world.panel") and readonly_ok
	if world_panel != null:
		world_panel.set_export_dir(base.path_join("world"))
		var before_checks := _world_checksums(world.core)
		var before_selected: int = world.selected_id
		var before_paused: bool = world.time_paused
		var before_rate: int = world.time_rate
		pad_ok = _check(world._toggle_dashboard(), "world.open_dashboard") and pad_ok
		await get_tree().process_frame
		world_panel.refresh(_payload())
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
		world_panel.focus_export()
		var world_export_req: int = world_panel.export_requests()
		world._unhandled_input(_key(KEY_SPACE))
		pad_ok = _check(
			world_panel.export_requests() == world_export_req + 1
				and FileAccess.file_exists(
					ProjectSettings.globalize_path(
						base.path_join("world").path_join("production.tsv")))
				and not world.time_paused,
			"world.space_export"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_left")
				and world_panel.focused_action() == "copy"
				and world._dispatch_gamepad("ui_right")
				and world_panel.focused_action() == "export",
			"world.pad_left_right_action"
		) and pad_ok
		world_panel.focus_copy()
		world_copy_req = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_A))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1,
			"world.a_copy"
		) and pad_ok
		world_export_req = world_panel.export_requests()
		world_panel.focus_export()
		pad_ok = _check(
			world._dispatch_gamepad("ui_accept")
				and world_panel.export_requests() == world_export_req + 1,
			"world.pad_accept_export"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_up")
				and world_panel.has_row_focus()
				and world_panel.focused_index()
					== world_panel.rows().size() - 1,
			"world.action_up_to_row"
		) and pad_ok
		# Photo mode hides and refuses copy/export without mutating payload.
		world_panel.refresh(_payload())
		pad_ok = _check(
			world._enter_photo_mode()
				and not world_panel.is_visible_in_tree()
				and not world_panel.actions_visible(),
			"world.photo_hidden"
		) and pad_ok
		var photo_copy: Dictionary = world_panel.copy_production()
		pad_ok = _check(
			str(photo_copy.get("status", "")) == "closed"
				and str(photo_copy.get("text", "x")).is_empty(),
			"world.photo_refuses_copy"
		) and pad_ok
		pad_ok = _check(
			world._exit_photo_mode()
				and world_panel.is_visible_in_tree()
				and world_panel.actions_visible(),
			"world.photo_restored"
		) and pad_ok
		# B closes the dashboard while an action is focused.
		world_panel.focus_copy()
		world._unhandled_input(_key(KEY_B))
		pad_ok = _check(not world.dashboard_visible, "world.b_closes") and pad_ok
		var closed_world_copy: Dictionary = world_panel.copy_production()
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
	world.queue_free()
	await get_tree().process_frame

	# Repeated copy/export remains deterministic and changes no model state.
	panel.refresh(_payload())
	var state_after := JSON.stringify(panel.state())
	for _index in 4:
		panel.copy_production()
		panel.export_production(target)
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
		"filter": filter_ok,
		"sort": sort_ok,
		"cap": cap_ok,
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
			"PRODUCTION_EXPORT status=ok checks=%d copy=%d export=%d full=%d filter=%d sort=%d cap=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks,
				_flag(flags["copy"]),
				_flag(flags["export"]),
				_flag(flags["full"]),
				_flag(flags["filter"]),
				_flag(flags["sort"]),
				_flag(flags["cap"]),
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
		print("PRODUCTION_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("PRODUCTION_EXPORT_FAIL %s" % failure)
	print(
		"PRODUCTION_EXPORT status=failed checks=%d copy=%d export=%d full=%d filter=%d sort=%d cap=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
		% [
			_checks,
			_flag(flags["copy"]),
			_flag(flags["export"]),
			_flag(flags["full"]),
			_flag(flags["filter"]),
			_flag(flags["sort"]),
			_flag(flags["cap"]),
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
	print("PRODUCTION_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0
