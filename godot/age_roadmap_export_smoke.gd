extends Control

## Headless contract for F1 Age roadmap Copy / Export TSV.
## Covers the full modeled five-age roadmap (summary progression fields, every
## age row in deterministic order with thresholds/state/materials, every starter
## blueprint with catalog counts/lists and each modeled starter field), payload
## order independence, TSV escaping, missing-field `—` reasons, unavailable/
## invalid/empty/closed refusals, atomic overwrite/dir targets, caps/bounds/IO
## failures, focus/pad/keyboard/Ctrl+C/world wiring, EN/DE/pseudo bounded a11y
## and unchanged world/save/checksums.

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")
const AgeRoadmapPanel = preload("res://age_roadmap_panel.gd")

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const BUILDING_NAME := "Acceptance House"
const SPOT_STEP := 8.0
const SPOT_RINGS := 18
const AGE_KEYS := ["wood", "masonry", "industrial", "modern", "information"]
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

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


func _row(rows: Array, section: String, id_text: String, field: String) -> Array:
	for raw in rows:
		if raw is Array:
			var cells: Array = raw
			if cells.size() >= 5 and str(cells[0]) == section \
					and str(cells[1]) == id_text and str(cells[2]) == field:
				return cells
	return []


func _cell(rows: Array, section: String, id_text: String, field: String,
		column: int) -> String:
	var cells := _row(rows, section, id_text, field)
	if cells.size() <= column:
		return ""
	return str(cells[column])


func _starter(age: String, id_text: String) -> Dictionary:
	return {
		"id": id_text,
		"name": id_text.get_slice(":", 1).capitalize(),
		"category": "residential",
		"age": age,
		"system": "timber_frame",
		"stories": 2,
		"footprint": PackedFloat32Array([6.4, 6.4]),
		"resident_capacity": 4,
		"job_slots": 0,
		"material_cost": 12000.0,
		"available": true,
	}


func _shuffled_progression(progression: Dictionary) -> Dictionary:
	var out: Dictionary = progression.duplicate(true)
	var ages: Array = out.get("ages", [])
	ages.reverse()
	out["ages"] = ages
	return out


func _shuffled_catalog(catalog: Dictionary) -> Dictionary:
	var out: Dictionary = catalog.duplicate(true)
	var items: Array = out.get("items", [])
	items.reverse()
	out["items"] = items
	return out


func _partial_catalog() -> Dictionary:
	return {
		"ok": true,
		"items": [
			{
				"id": "custom:partial",
				"name": "Partial",
				"age": "wood",
			},
			{
				"id": "",
				"name": "No Id",
				"age": "wood",
				"category": "civic",
				"system": "timber_frame",
				"stories": 1,
				"footprint": PackedFloat32Array([3.2, 3.2]),
				"resident_capacity": 0,
				"job_slots": 2,
				"material_cost": 500.0,
				"available": true,
			},
			{
				"id": "custom:nameless",
				"age": "wood",
				"category": "industry",
				"system": "steel_frame",
				"stories": 3,
				"footprint": [9.6, 6.4],
				"resident_capacity": 0,
				"job_slots": 4,
				"material_cost": 0.0,
				"available": false,
			},
			{
				"id": "custom:tricky",
				"name": "Tricky \"Tab\"\tSite\nLine",
				"age": "industrial",
				"category": "industry",
				"system": "reinforced_concrete",
				"stories": 2,
				"footprint": [12.8, 9.6],
				"resident_capacity": 0,
				"job_slots": 8,
				"material_cost": 42500.5,
				"available": false,
			},
		],
	}


func _missing_progression(progression: Dictionary) -> Dictionary:
	var out: Dictionary = progression.duplicate(true)
	out.erase("seed")
	out.erase("age_index")
	out.erase("materials")
	var ages: Array = out.get("ages", [])
	if ages.size() >= 2 and ages[1] is Dictionary:
		ages[1]["materials"] = []
	return out


func _large_catalog(count: int) -> Dictionary:
	var items: Array = []
	for index in range(count):
		items.append({
			"id": "custom:bulk_%03d" % index,
			"name": "Bulk %03d" % index,
			"category": "industry",
			"age": "wood",
			"system": "timber_frame",
			"stories": 1,
			"footprint": PackedFloat32Array([6.4, 6.4]),
			"resident_capacity": 1,
			"job_slots": 1,
			"material_cost": 1000.0,
			"available": true,
		})
	return {"ok": true, "items": items}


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

	var base := OS.get_user_data_dir().path_join("age_roadmap_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var i18n = WorldI18n.new("en")
	var core = TownsmithCore.new()
	var progression: Dictionary = core.progression_state(SEED)
	var catalog: Dictionary = core.starter_library(SEED)
	var panel = AgeRoadmapPanel.new()
	panel.name = "AgeRoadmapExportPanel"
	add_child(panel)
	panel.configure(i18n)
	panel.set_export_dir(base.path_join("default"))
	await get_tree().process_frame

	# --- defaults and bare refusal before any payload ----------------------
	full_ok = _check(
		panel.copy_button() != null
			and panel.copy_button().focus_mode == Control.FOCUS_ALL
			and panel.export_button() != null
			and panel.export_button().focus_mode == Control.FOCUS_ALL
			and not panel.actions_visible(),
		"ui.actions_built") and full_ok
	export_ok = _check(
		panel.export_filename() == "age_roadmap.tsv"
			and panel.export_path()
				== base.path_join("default").path_join("age_roadmap.tsv")
			and panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"export.path_defaults") and export_ok
	var bare = AgeRoadmapPanel.new()
	add_child(bare)
	bare.configure(i18n)
	bare.set_export_dir(base.path_join("bare"))
	await get_tree().process_frame
	var bare_copy: Dictionary = bare.copy_age_roadmap()
	var bare_export: Dictionary = bare.export_age_roadmap()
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
		"empty.bare_unavailable") and empty_ok
	bare.queue_free()

	# --- full modeled real bridge roadmap ----------------------------------
	var state_before := JSON.stringify(panel.refresh(progression, catalog))
	full_ok = _check(
		panel.is_available()
			and panel.actions_visible()
			and not panel.copy_button().disabled
			and not panel.export_button().disabled
			and panel.copy_button().is_visible_in_tree()
			and panel.export_button().is_visible_in_tree(),
		"full.actions_visible_enabled") and full_ok
	var columns: Array = panel.export_columns()
	full_ok = _check(
		columns == ["Section", "ID", "Field", "Value", "Missing"],
		"full.columns") and full_ok
	var rows: Array = panel.export_rows()
	var summary := "Summary"
	var age_section := "Age"
	var starter_section := "Starter blueprint"
	full_ok = _check(rows.size() == 250, "full.row_count") and full_ok
	full_ok = _check(
		_cell(rows, summary, "—", "Availability", 3) == "Available"
			and _cell(rows, summary, "—", "Availability", 4).is_empty()
			and _cell(rows, summary, "—", "Seed", 3)
				== i18n.format_int(SEED)
			and _cell(rows, summary, "—", "Population", 3)
				== i18n.format_int(0)
			and _cell(rows, summary, "—", "Current age", 3) == "Wood"
			and _cell(rows, summary, "—", "Current age index", 3)
				== i18n.format_int(0)
			and _cell(rows, summary, "—", "Next age", 3) == "Masonry"
			and _cell(rows, summary, "—", "Next threshold", 3)
				== i18n.format_int(250)
			and _cell(rows, summary, "—", "Progress", 3) == "0%"
			and _cell(rows, summary, "—", "Remaining residents", 3)
				== i18n.format_int(250)
			and _cell(rows, summary, "—", "Final age", 3) == "No",
		"full.summary_progression") and full_ok
	full_ok = _check(
		_cell(rows, summary, "—", "Current age materials", 3)
			== "timber, thatch, stone, clay, lime, glass"
			and _cell(rows, summary, "—", "Starter catalog", 3)
				== "Available"
			and _cell(rows, summary, "—", "Starter catalog reason", 3) == "—"
			and _cell(rows, summary, "—", "Starter catalog reason", 4)
				== "No starter catalog issue."
			and _cell(rows, summary, "—", "Age count", 3)
				== i18n.format_int(5)
			and _cell(rows, summary, "—", "Starter blueprint count", 3)
				== i18n.format_int(20),
		"full.summary_catalog") and full_ok

	# Every age row appears in deterministic wood -> information order with
	# threshold, localized + raw state, materials, and starter count/list.
	var age_ids: Array = []
	for raw in rows:
		if raw is Array and str((raw as Array)[0]) == age_section:
			var id_value := str((raw as Array)[1])
			if not age_ids.has(id_value):
				age_ids.append(id_value)
	full_ok = _check(age_ids == AGE_KEYS, "full.age_order") and full_ok
	var expected_states := ["current", "next", "locked", "locked", "locked"]
	var expected_state_labels := ["Current", "Next", "Locked", "Locked", "Locked"]
	var expected_thresholds := [0, 250, 20000, 150000, 750000]
	var expected_counts := [7, 5, 2, 3, 3]
	for index in AGE_KEYS.size():
		var age := str(AGE_KEYS[index])
		full_ok = _check(
			_cell(rows, age_section, age, "Age", 3)
				== panel._age_label(age)
				and _cell(rows, age_section, age, "Threshold", 3)
					== i18n.format_int(int(expected_thresholds[index]))
				and _cell(rows, age_section, age, "State", 3)
					== str(expected_state_labels[index])
				and _cell(rows, age_section, age, "State code", 3)
					== str(expected_states[index])
				and _cell(rows, age_section, age, "Materials", 4).is_empty()
				and _cell(rows, age_section, age, "Starter blueprint count", 3)
					== i18n.format_int(int(expected_counts[index]))
				and not _cell(rows, age_section, age, "Starter blueprints", 3)
					.is_empty(),
			"full.age_%s" % age
		) and full_ok
	full_ok = _check(
		_cell(rows, age_section, "wood", "Materials", 3)
			.contains("timber")
			and _cell(rows, age_section, "wood", "Materials", 3)
				.contains("glass")
			and _cell(rows, age_section, "wood", "Starter blueprints", 3)
				.contains("Cottage")
			and _cell(rows, age_section, "wood", "Starter blueprints", 3)
				.contains("Sawmill")
			and _cell(rows, age_section, "masonry", "Starter blueprints", 3)
				.contains("Town Hall")
			and _cell(rows, age_section, "industrial", "Materials", 3)
				.contains("coal")
			and _cell(rows, age_section, "modern", "Starter blueprints", 3)
				.contains("Hospital")
			and _cell(rows, age_section, "information", "Starter blueprints", 3)
				.contains("Data Center"),
		"full.age_values") and full_ok
	full_ok = _check(
		_cell(rows, starter_section, "base:cottage", "Name", 3) == "Cottage"
			and _cell(rows, starter_section, "base:cottage", "Age", 3) == "Wood"
			and _cell(rows, starter_section, "base:cottage", "Category", 3)
				== "residential"
			and _cell(rows, starter_section, "base:cottage",
				"Structural system", 3) == "timber_frame"
			and _cell(rows, starter_section, "base:cottage", "Stories", 3)
				== i18n.format_int(1)
			and _cell(rows, starter_section, "base:cottage", "Footprint", 3)
				== "6.4 × 6.4 m"
			and _cell(rows, starter_section, "base:cottage",
				"Resident capacity", 3) == i18n.format_int(4)
			and _cell(rows, starter_section, "base:cottage", "Job slots", 3)
				== i18n.format_int(0)
			and _cell(rows, starter_section, "base:cottage",
				"Material cost", 3) == i18n.format_float(12000.0, 2)
			and _cell(rows, starter_section, "base:cottage", "Available", 3)
				== "Yes"
			and _cell(rows, starter_section, "base:university", "Available", 3)
				== "No",
		"full.starter_fields") and full_ok
	var text_before: String = panel.export_text()
	full_ok = _check(
		text_before.begins_with(
			"# Age roadmap — Current: Wood · Population: 0 · 0% to Masonry\n")
			and text_before.contains(
				"Section\tID\tField\tValue\tMissing\n")
			and text_before.ends_with("\n")
			and not text_before.contains("\r")
			and text_before.split("\n").size() == rows.size() + 3,
		"full.text_header_shape") and full_ok

	# Payload order independence: reversed ages and reversed catalog items
	# export byte-identical TSV.
	panel.refresh(_shuffled_progression(progression), _shuffled_catalog(catalog))
	var shuffled_rows: Array = panel.export_rows()
	full_ok = _check(
		panel.export_text() == text_before
			and shuffled_rows == rows
			and _cell(shuffled_rows, "Age", "masonry", "Starter blueprint count", 3)
				== i18n.format_int(5),
		"full.payload_order_independence") and full_ok

	# All five ages/states fixture (Masonry current at 300 residents): reached,
	# current, next, locked.
	var reached: Dictionary = progression.duplicate(true)
	reached["population"] = 300
	reached["age"] = "masonry"
	reached["age_index"] = 1
	reached["next_age"] = "industrial"
	reached["next_threshold"] = 20000
	reached["progress"] = 0.0025252525
	reached["final_age"] = false
	var reached_ages: Array = reached["ages"]
	var reached_states := ["reached", "current", "next", "locked", "locked"]
	for index in reached_ages.size():
		reached_ages[index]["state"] = reached_states[index]
	panel.refresh(reached, catalog)
	var reached_rows: Array = panel.export_rows()
	full_ok = _check(
		_cell(reached_rows, age_section, "wood", "State", 3) == "Reached"
			and _cell(reached_rows, age_section, "wood", "State code", 3)
				== "reached"
			and _cell(reached_rows, age_section, "masonry", "State", 3)
				== "Current"
			and _cell(reached_rows, age_section, "industrial", "State", 3)
				== "Next"
			and _cell(reached_rows, age_section, "modern", "State", 3)
				== "Locked"
			and _cell(reached_rows, summary, "—", "Current age", 3)
				== "Masonry"
			and _cell(reached_rows, summary, "—", "Next threshold", 3)
				== i18n.format_int(20000)
			and _cell(reached_rows, summary, "—", "Remaining residents", 3)
				== i18n.format_int(19700)
			and _cell(reached_rows, summary, "—", "Final age", 3) == "No",
		"full.all_states_reached_current_next_locked") and full_ok

	# Final age fixture: no next age/threshold/remaining, final age Yes.
	var final_age: Dictionary = progression.duplicate(true)
	final_age["population"] = 1000000
	final_age["age"] = "information"
	final_age["age_index"] = 4
	final_age["next_age"] = ""
	final_age["next_threshold"] = 0
	final_age["progress"] = 1.0
	final_age["final_age"] = true
	var final_ages: Array = final_age["ages"]
	var final_states := ["reached", "reached", "reached", "reached", "current"]
	for index in final_ages.size():
		final_ages[index]["state"] = final_states[index]
	panel.refresh(final_age, catalog)
	var final_rows: Array = panel.export_rows()
	var final_text: String = panel.export_text()
	full_ok = _check(
		final_text.begins_with(
			"# Age roadmap — Current: Information · Population: %s · final age\n"
				% i18n.format_int(1000000))
			and _cell(final_rows, summary, "—", "Final age", 3) == "Yes"
			and _cell(final_rows, summary, "—", "Next age", 3) == "—"
			and _cell(final_rows, summary, "—", "Next age", 4)
				== "Final age; no next age."
			and _cell(final_rows, summary, "—", "Next threshold", 3) == "—"
			and _cell(final_rows, summary, "—", "Next threshold", 4)
				== "Final age; no next threshold."
			and _cell(final_rows, summary, "—", "Remaining residents", 3)
				== "—"
			and _cell(final_rows, summary, "—", "Remaining residents", 4)
				== "Final age; no remaining residents."
			and _cell(final_rows, summary, "—", "Progress", 3) == "100%"
			and _cell(final_rows, age_section, "information", "State", 3)
				== "Current"
			and _cell(final_rows, age_section, "wood", "State", 3)
				== "Reached",
		"full.final_age") and full_ok

	# --- TSV escaping ------------------------------------------------------
	var tricky := "Tricky \"Tab\"\tSite\nLine"
	panel.refresh(reached, _partial_catalog())
	var partial_rows: Array = panel.export_rows()
	var partial_text: String = panel.export_text()
	escape_ok = _check(
		panel.tsv_escape("a\tb") == "\"a\tb\""
			and panel.tsv_escape("a\"b") == "\"a\"\"b\""
			and panel.tsv_escape("a\nb") == "\"a\nb\""
			and panel.tsv_escape("a\rb") == "\"a\rb\""
			and panel.tsv_escape("plain") == "plain"
			and _cell(partial_rows, starter_section, "custom:tricky",
				"Name", 3) == tricky
			and partial_text.contains(panel.tsv_escape(tricky))
			and partial_text.ends_with("\n"),
		"escape.tsv_quoting") and escape_ok

	# --- missing / partial fields and catalog unavailable ------------------
	panel.refresh(_missing_progression(reached), _partial_catalog())
	var missing_rows: Array = panel.export_rows()
	absent_ok = _check(
		panel.actions_visible()
			and _cell(missing_rows, summary, "—", "Seed", 3) == "—"
			and _cell(missing_rows, summary, "—", "Seed", 4)
				== "Seed not provided."
			and _cell(missing_rows, summary, "—", "Current age index", 3)
				== "—"
			and _cell(missing_rows, summary, "—", "Current age index", 4)
				== "Current age index not provided."
			and _cell(missing_rows, summary, "—", "Current age materials", 3)
				== "—"
			and _cell(missing_rows, summary, "—", "Current age materials", 4)
				== "No materials listed for the current age."
			and _cell(missing_rows, age_section, "masonry", "Materials", 3)
				== "—"
			and _cell(missing_rows, age_section, "masonry", "Materials", 4)
				== "No materials listed for this age.",
		"absent.summary_age_missing") and absent_ok
	absent_ok = _check(
		_cell(missing_rows, starter_section, "custom:partial", "Name", 3)
			== "Partial"
			and _cell(missing_rows, starter_section, "custom:partial",
				"Category", 3) == "—"
			and _cell(missing_rows, starter_section, "custom:partial",
				"Category", 4) == "Category not provided."
			and _cell(missing_rows, starter_section, "custom:partial",
				"Structural system", 3) == "—"
			and _cell(missing_rows, starter_section, "custom:partial",
				"Structural system", 4) == "Structural system not provided."
			and _cell(missing_rows, starter_section, "custom:partial",
				"Stories", 3) == "—"
			and _cell(missing_rows, starter_section, "custom:partial",
				"Stories", 4) == "Stories not provided."
			and _cell(missing_rows, starter_section, "custom:partial",
				"Footprint", 3) == "—"
			and _cell(missing_rows, starter_section, "custom:partial",
				"Footprint", 4) == "Footprint not provided."
			and _cell(missing_rows, starter_section, "custom:partial",
				"Resident capacity", 3) == "—"
			and _cell(missing_rows, starter_section, "custom:partial",
				"Resident capacity", 4) == "Resident capacity not provided."
			and _cell(missing_rows, starter_section, "custom:partial",
				"Job slots", 3) == "—"
			and _cell(missing_rows, starter_section, "custom:partial",
				"Job slots", 4) == "Job slots not provided."
			and _cell(missing_rows, starter_section, "custom:partial",
				"Material cost", 3) == "—"
			and _cell(missing_rows, starter_section, "custom:partial",
				"Material cost", 4) == "Material cost not provided."
			and _cell(missing_rows, starter_section, "custom:partial",
				"Available", 3) == "—"
			and _cell(missing_rows, starter_section, "custom:partial",
				"Available", 4) == "Availability not provided.",
		"absent.starter_fields") and absent_ok
	absent_ok = _check(
		_cell(missing_rows, starter_section, "—", "Starter ID", 3) == "—"
			and _cell(missing_rows, starter_section, "—", "Starter ID", 4)
				== "Starter ID not provided."
			and _cell(missing_rows, starter_section, "—", "Name", 3)
				== "No Id"
			and _cell(missing_rows, starter_section, "custom:nameless",
				"Name", 3) == "—"
			and _cell(missing_rows, starter_section, "custom:nameless",
				"Name", 4) == "Starter name not provided."
			and _cell(missing_rows, age_section, "masonry",
				"Starter blueprint count", 3) == "0"
			and _cell(missing_rows, age_section, "masonry",
				"Starter blueprints", 3) == "—"
			and _cell(missing_rows, age_section, "masonry",
				"Starter blueprints", 4)
				== "None unlock at this age.",
		"absent.missing_ids_names_empty_age") and absent_ok

	# Catalog unavailable keeps age data, marks catalog/blueprints with reason.
	panel.refresh(progression, {})
	var no_catalog_rows: Array = panel.export_rows()
	absent_ok = _check(
		panel.actions_visible()
			and _cell(no_catalog_rows, summary, "—", "Starter catalog", 3)
				== "Unavailable"
			and _cell(no_catalog_rows, summary, "—",
				"Starter catalog reason", 3) == "starter catalog unavailable"
			and _cell(no_catalog_rows, summary, "—",
				"Starter blueprint count", 3) == "—"
			and _cell(no_catalog_rows, summary, "—",
				"Starter blueprint count", 4)
				== "Starter catalog unavailable: starter catalog unavailable."
			and _cell(no_catalog_rows, age_section, "wood",
				"Starter blueprint count", 3) == "—"
			and _cell(no_catalog_rows, age_section, "wood",
				"Starter blueprints", 4)
				== "Starter catalog unavailable: starter catalog unavailable."
			and _cell(no_catalog_rows, age_section, "wood", "State", 3)
				== "Current"
			and _cell(no_catalog_rows, starter_section, "base:cottage",
				"Name", 3).is_empty()
			and no_catalog_rows.size() == 50,
		"absent.catalog_unavailable") and absent_ok
	panel.refresh(progression, {"ok": true, "items": "bad"})
	absent_ok = _check(
		_cell(panel.export_rows(), summary, "—", "Starter catalog", 3)
			== "Unavailable"
			and _cell(panel.export_rows(), age_section, "information",
				"Starter blueprints", 4)
				== "Starter catalog unavailable: starter catalog unavailable.",
		"absent.invalid_catalog_payload") and absent_ok

	# --- unavailable / invalid / empty / closed refusals -------------------
	panel.refresh({}, {})
	empty_ok = _check(
		not panel.actions_visible()
			and panel.copy_button().disabled
			and panel.export_button().disabled
			and panel.export_rows().is_empty()
			and panel.export_text().is_empty(),
		"empty.unavailable_actions_hidden") and empty_ok
	var unavailable_copy: Dictionary = panel.copy_age_roadmap()
	var unavailable_export: Dictionary = panel.export_age_roadmap(
		base.path_join("unavailable.tsv"))
	empty_ok = _check(
		str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_copy.get("text", "x")).is_empty()
			and str(unavailable_export.get("status", "")) == "unavailable"
			and not FileAccess.file_exists(base.path_join("unavailable.tsv"))
			and panel.status_text()
				== "Age roadmap unavailable; nothing to export.",
		"empty.unavailable_refusal") and empty_ok
	panel.refresh({"ok": false, "reason": "closed"}, {})
	empty_ok = _check(
		not panel.actions_visible()
			and str(panel.copy_age_roadmap().get("status", "")) == "unavailable"
			and str(panel.export_age_roadmap(
				base.path_join("closed_source.tsv")).get("status", ""))
				== "unavailable"
			and not FileAccess.file_exists(base.path_join("closed_source.tsv")),
		"empty.closed_progression_payload") and empty_ok
	var invalid: Dictionary = progression.duplicate(true)
	invalid["ages"] = []
	panel.refresh(invalid, catalog)
	empty_ok = _check(
		not panel.actions_visible()
			and str(panel.export_age_roadmap(
				base.path_join("invalid.tsv")).get("status", "")) == "unavailable"
			and not FileAccess.file_exists(base.path_join("invalid.tsv")),
		"empty.invalid_payload") and empty_ok
	var empty_panel = AgeRoadmapPanel.new()
	add_child(empty_panel)
	empty_panel.configure(i18n)
	empty_panel.set_export_dir(base.path_join("empty_model"))
	empty_panel.refresh(progression, catalog)
	empty_panel._state = empty_panel.state()
	empty_panel._state["ages"] = []
	empty_panel._update_action_availability()
	await get_tree().process_frame
	var empty_copy: Dictionary = empty_panel.copy_age_roadmap()
	var empty_export: Dictionary = empty_panel.export_age_roadmap(
		base.path_join("empty_model.tsv"))
	empty_ok = _check(
		not empty_panel.actions_visible()
			and str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and str(empty_export.get("status", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and empty_panel.status_text()
				== "No age roadmap data to export."
			and not FileAccess.file_exists(base.path_join("empty_model.tsv")),
		"empty.empty_model_refusal") and empty_ok
	empty_panel.queue_free()

	# --- copy / export atomic write, overwrite, dir target -----------------
	panel.refresh(progression, catalog)
	var copy_before: int = panel.copy_requests()
	var copy_result: Dictionary = panel.copy_age_roadmap()
	copy_ok = _check(
		panel.copy_requests() == copy_before + 1
			and bool(copy_result.get("ok", false))
			and str(copy_result.get("status", "")) == "unavailable"
			and not bool(copy_result.get("written", true))
			and not bool(copy_result.get("clipboard", true))
			and str(copy_result.get("reason", "")) == "headless"
			and DisplayServer.get_name() == "headless"
			and int(copy_result.get("rows", -1)) == 250
			and not bool(copy_result.get("filtered", true)),
		"copy.headless_status") and copy_ok
	copy_ok = _check(
		str(copy_result.get("text", "")) == text_before
			and panel.last_copied_text() == text_before
			and panel.status_text()
				== "Clipboard unavailable; 250 age roadmap rows recorded."
			and panel.status_visible()
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement_kind() == "copy"
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.live_region().text == panel.last_announcement()
			and panel.live_region().accessibility_live == 1
			and panel.live_region().accessibility_name
				== "Age roadmap announcements",
		"copy.text_status_announce") and copy_ok
	readonly_ok = _check(
		JSON.stringify(panel.state()) == state_before,
		"readonly.copy_no_mutation") and readonly_ok

	var target := base.path_join("out").path_join("age_roadmap.tsv")
	var export_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_age_roadmap(target)
	export_ok = _check(
		panel.export_requests() == export_before + 1
			and bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 250
			and int(exported.get("bytes", -1))
				== text_before.to_utf8_buffer().size()
			and str(exported.get("path", ""))
				== ProjectSettings.globalize_path(target),
		"export.result") and export_ok
	export_ok = _check(
		FileAccess.file_exists(target)
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp")
			and panel.last_exported_text() == text_before
			and panel.last_export_path()
				== ProjectSettings.globalize_path(target)
			and panel.status_text()
				== "Exported 250 age roadmap rows to age_roadmap.tsv."
			and panel.last_announcement_kind() == "export"
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT,
		"export.file_status") and export_ok
	var sentinel := FileAccess.open(target, FileAccess.WRITE)
	if sentinel != null:
		sentinel.store_string("SENTINEL\n")
		sentinel.close()
	var overwritten: Dictionary = panel.export_age_roadmap(target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp"),
		"export.overwrite_atomic") and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = panel.export_age_roadmap(dir_target)
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", ""))
				== dir_target.path_join("age_roadmap.tsv")
			and FileAccess.file_exists(
				dir_target.path_join("age_roadmap.tsv")),
		"export.directory_target") and export_ok
	readonly_ok = _check(
		JSON.stringify(panel.state()) == state_before,
		"readonly.export_no_mutation") and readonly_ok

	# --- caps, bounds, IO failure ------------------------------------------
	panel.set_export_bounds(249, 0)
	var too_many: Dictionary = panel.export_age_roadmap(
		base.path_join("too_many.tsv"))
	bounds_ok = _check(
		not bool(too_many.get("ok", true))
			and str(too_many.get("status", "")) == "too_large"
			and str(too_many.get("error", "")) == "too_large"
			and not bool(too_many.get("written", true))
			and panel.status_text()
				== "Age roadmap too large to export."
			and not FileAccess.file_exists(base.path_join("too_many.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"bounds.rows") and bounds_ok
	panel.set_export_bounds(0, 20)
	var too_big: Dictionary = panel.export_age_roadmap(
		base.path_join("too_big.tsv"))
	bounds_ok = _check(
		str(too_big.get("status", "")) == "too_large"
			and not FileAccess.file_exists(base.path_join("too_big.tsv"))
			and not FileAccess.file_exists(base.path_join("too_big.tsv.tmp")),
		"bounds.bytes") and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.restore") and bounds_ok
	panel.refresh(progression, _large_catalog(110))
	var large_rows: Array = panel.export_rows()
	var large_result: Dictionary = panel.export_age_roadmap(
		base.path_join("large.tsv"))
	bounds_ok = _check(
		large_rows.size() > 1024
			and not panel.export_within_bounds()
			and str(large_result.get("status", "")) == "too_large"
			and not FileAccess.file_exists(base.path_join("large.tsv")),
		"bounds.default_row_cap") and bounds_ok
	panel.set_export_bounds(1024, 1)
	bounds_ok = _check(
		str(panel.export_age_roadmap(base.path_join("byte_cap.tsv")).get("status", ""))
			== "too_large"
			and not FileAccess.file_exists(base.path_join("byte_cap.tsv")),
		"bounds.default_byte_cap") and bounds_ok
	panel.set_export_bounds(0, 0)
	panel.refresh(progression, catalog)
	var blocked_parent := base.path_join("blocked_parent")
	var blocker := FileAccess.open(blocked_parent, FileAccess.WRITE)
	if blocker != null:
		blocker.store_string("not a directory")
		blocker.close()
	var failure_target := blocked_parent.path_join("age_roadmap.tsv")
	var failed: Dictionary = panel.export_age_roadmap(failure_target)
	bounds_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and panel.status_text().begins_with("Export failed:")
			and panel.status_text().length() <= 160
			and not FileAccess.file_exists(failure_target)
			and not FileAccess.file_exists(failure_target + ".tmp")
			and FileAccess.get_file_as_string(target) == text_before,
		"bounds.io_failure") and bounds_ok

	# Closed panel refuses non-mutating and preserves existing exported file.
	panel.visible = false
	empty_ok = _check(
		not panel.actions_visible()
			and not panel.copy_button().is_visible_in_tree(),
		"empty.closed_hidden") and empty_ok
	var closed_copy: Dictionary = panel.copy_age_roadmap()
	var closed_export: Dictionary = panel.export_age_roadmap(
		base.path_join("closed.tsv"))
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
				== "Age roadmap panel closed; nothing to export."
			and not FileAccess.file_exists(base.path_join("closed.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"empty.closed_refusal") and empty_ok
	panel.visible = true
	panel.refresh(progression, catalog)
	await get_tree().process_frame
	empty_ok = _check(
		panel.actions_visible()
			and not panel.copy_button().disabled
			and not panel.export_button().disabled,
		"empty.reopen_restores") and empty_ok

	# --- focus / activation / existing row ring ----------------------------
	panel.refresh(progression, catalog)
	focus_ok = _check(
		panel.focus_first() and panel.focused_index() == 0
			and panel.has_row_focus() and not panel.has_action_focus(),
		"focus.first_row") and focus_ok
	focus_ok = _check(
		panel.focus_copy() and panel.focused_action() == "copy"
			and panel.has_action_focus() and panel.has_control_focus()
			and panel.action_focus_neighbors_ok(),
		"focus.copy_neighbors") and focus_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.focused_action() == "export"
			and panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.action_left_right") and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_RIGHT) and panel.focused_action() == "export"
			and panel.handle_key(KEY_LEFT) and panel.focused_action() == "copy",
		"pad.key_action_left_right") and pad_ok
	var copy_req: int = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.copy_requests() == copy_req + 1,
		"focus.enter_copy") and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_SPACE) and panel.copy_requests() == copy_req + 1,
		"focus.space_copy") and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_A) and panel.copy_requests() == copy_req + 1,
		"focus.a_copy") and focus_ok
	copy_req = panel.copy_requests()
	panel.copy_button().pressed.emit()
	focus_ok = _check(
		panel.copy_requests() == copy_req + 1,
		"focus.click_copy") and focus_ok
	focus_ok = _check(
		panel.focus_export() and panel.focused_action() == "export",
		"focus.export") and focus_ok
	var export_req: int = panel.export_requests()
	focus_ok = _check(
		panel.handle_pad("ui_accept") and panel.export_requests() == export_req + 1,
		"focus.pad_accept_export") and focus_ok
	export_req = panel.export_requests()
	focus_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.export_requests() == export_req + 1,
		"focus.enter_export") and focus_ok
	export_req = panel.export_requests()
	panel.export_button().pressed.emit()
	focus_ok = _check(
		panel.export_requests() == export_req + 1,
		"focus.click_export") and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.focus_copy()
			and panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_req + 1,
		"focus.ctrl_c_copy") and focus_ok
	focus_ok = _check(
		panel.handle_pad("ui_up") and panel.focused_index() == 4
			and panel.has_row_focus(),
		"focus.action_up_last_row") and focus_ok
	focus_ok = _check(
		panel.handle_pad("ui_down") and panel.focused_index() == 0,
		"focus.row_down_wrap_unchanged") and focus_ok
	focus_ok = _check(
		panel.focus_first() and panel.handle_pad("ui_accept")
			and not panel.live_text().is_empty()
			and panel.live_text().length() <= A11Y_NAME_LIMIT
			and panel.live_region().accessibility_live == 1,
		"focus.row_accept_unchanged") and focus_ok
	panel.refresh({}, {})
	focus_ok = _check(
		not panel.focus_copy()
			and not panel.has_action_focus()
			and not panel.actions_visible(),
		"focus.unavailable_no_action_focus") and focus_ok
	panel.refresh(progression, catalog)
	panel.focus_first()

	# --- EN / DE / pseudo labels and bounded a11y --------------------------
	var en_snapshot: Dictionary = panel.accessibility_snapshot()
	var en_copy_label := panel.copy_button().text
	var en_export_label := panel.export_button().text
	var en_columns: Array = panel.export_columns()
	panel.copy_age_roadmap()
	var en_copy_status := panel.status_text()
	panel.export_age_roadmap(target)
	var en_export_status := panel.status_text()
	i18n_ok = _check(
		en_copy_label == "Copy"
			and en_export_label == "Export TSV"
			and en_columns[0] == "Section"
			and en_columns[4] == "Missing"
			and en_copy_status
				== "Clipboard unavailable; 250 age roadmap rows recorded."
			and en_export_status
				== "Exported 250 age roadmap rows to age_roadmap.tsv.",
		"i18n.en_baseline") and i18n_ok
	var en_table: Dictionary = WorldI18n.TABLES.get("en", {})
	var de_table: Dictionary = WorldI18n.TABLES.get("de", {})
	var age_key_count := 0
	var raw_keys_ok := true
	for key in en_table.keys():
		if not str(key).begins_with("base.ui.age_roadmap."):
			continue
		age_key_count += 1
		var raw_en := str(en_table[key])
		var raw_de := str(de_table.get(key, ""))
		if raw_en.is_empty() or raw_de.is_empty() \
				or raw_en.begins_with("!") or raw_de.begins_with("!"):
			raw_keys_ok = false
			_failures.append("i18n.raw_%s" % str(key))
	i18n_ok = _check(
		raw_keys_ok and age_key_count >= 147,
		"i18n.en_de_key_parity") and i18n_ok
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(progression, catalog)
	var de_snapshot: Dictionary = panel.accessibility_snapshot()
	panel.copy_age_roadmap()
	var de_copy_status := panel.status_text()
	var de_copy_text: String = panel.last_copied_text()
	panel.export_age_roadmap(target)
	var de_export_status := panel.status_text()
	var de_text := FileAccess.get_file_as_string(target)
	var de_rows: Array = panel.export_rows()
	var de_summary := "Zusammenfassung"
	var de_age := "Zeitalter"
	var de_starter := "Startbauplan"
	i18n_ok = _check(
		panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren"
			and panel.copy_button().text != en_copy_label
			and panel.export_button().text != en_export_label
			and panel.export_columns()[0] == "Abschnitt"
			and panel.export_columns()[4] == "Fehlend"
			and panel.export_columns() != en_columns,
		"i18n.de_labels_columns") and i18n_ok
	i18n_ok = _check(
		de_text == de_copy_text
			and de_text.begins_with(
				"# Zeitalter-Fahrplan — Aktuell: Holz · Bevölkerung: 0 · 0 % bis Mauerwerk\n")
			and de_text.contains(
				"Abschnitt\tID\tFeld\tWert\tFehlend\n")
			and _cell(de_rows, de_summary, "—", "Bevölkerung", 3)
				== i18n.format_int(0)
			and _cell(de_rows, de_age, "wood", "Status", 3) == "Aktuell"
			and _cell(de_rows, de_age, "masonry", "Status", 3)
				== "Nächstes"
			and _cell(de_rows, de_age, "wood", "Materialien", 3)
				.contains("Holz")
			and _cell(de_rows, de_starter, "base:cottage", "Name", 3)
				== "Kate"
			and _cell(de_rows, de_starter, "base:cottage", "Grundfläche", 3)
				== "6,4 × 6,4 m"
			and _cell(de_rows, de_starter, "base:cottage",
				"Materialkosten", 3) == i18n.format_float(12000.0, 2)
			and _cell(de_rows, de_summary, "—", "Nächste Schwelle", 3)
				== i18n.format_int(250)
			and not de_text.contains("!base.ui."),
		"i18n.de_export_text") and i18n_ok
	i18n_ok = _check(
		de_copy_status.contains("Zwischenablage")
			and de_copy_status.contains("Zeitalter-Fahrplan-Zeilen")
			and de_copy_status != en_copy_status
			and de_export_status.contains("exportiert")
			and de_export_status != en_export_status
			and not de_export_status.contains("!base.ui."),
		"i18n.de_status") and i18n_ok
	i18n_ok = _check(
		str(de_snapshot.get("copy", "")) == "Kopieren"
			and str(de_snapshot.get("export", "")) == "TSV exportieren"
			and str(de_snapshot.get("copy_desc", ""))
				!= str(en_snapshot.get("copy_desc", ""))
			and str(de_snapshot.get("export_desc", ""))
				!= str(en_snapshot.get("export_desc", ""))
			and not str(de_snapshot.get("status", "")).contains("!base.ui.")
			and not str(de_snapshot.get("live_name", "")).contains("!base.ui."),
		"i18n.de_a11y") and i18n_ok
	i18n.set_locale("en")
	var pseudo_table := {}
	for key in en_table.keys():
		if str(key).begins_with("base.ui.age_roadmap."):
			pseudo_table[key] = _pseudo_text(str(en_table[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(progression, catalog)
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	var pseudo_live_snapshot: Dictionary = pseudo_snapshot.get("live", {})
	panel.copy_age_roadmap()
	var pseudo_status := panel.status_text()
	panel.export_age_roadmap(target)
	var pseudo_file := FileAccess.get_file_as_string(target)
	var pseudo_bounds_ok := true
	for key in ["copy", "export"]:
		var value := str(pseudo_snapshot.get(key, ""))
		if value.is_empty() or value.contains("!base.ui.") \
				or value.length() > A11Y_NAME_LIMIT:
			pseudo_bounds_ok = false
			_failures.append("i18n.pseudo_name_%s" % key)
	var pseudo_live_name := str(pseudo_live_snapshot.get("name", ""))
	if pseudo_live_name.is_empty() or pseudo_live_name.contains("!base.ui.") \
			or pseudo_live_name.length() > A11Y_NAME_LIMIT:
		pseudo_bounds_ok = false
		_failures.append("i18n.pseudo_name_live_name")
	for key in ["copy_desc", "export_desc", "status_desc"]:
		var value := str(pseudo_snapshot.get(key, ""))
		if value.contains("!base.ui.") or value.length() > A11Y_DESC_LIMIT:
			pseudo_bounds_ok = false
			_failures.append("i18n.pseudo_desc_%s" % key)
	var pseudo_live_desc := str(pseudo_live_snapshot.get("description", ""))
	if pseudo_live_desc.contains("!base.ui.") \
			or pseudo_live_desc.length() > A11Y_DESC_LIMIT:
		pseudo_bounds_ok = false
		_failures.append("i18n.pseudo_desc_live")
	for age in AGE_KEYS:
		var row_entry: Dictionary = (pseudo_snapshot.get("rows", {}) as Dictionary) \
			.get(age, {})
		if str(row_entry.get("name", "")).is_empty() \
				or str(row_entry.get("name", "")).contains("!base.ui.") \
				or str(row_entry.get("name", "")).length() > A11Y_NAME_LIMIT \
				or str(row_entry.get("description", "")).length() > A11Y_DESC_LIMIT:
			pseudo_bounds_ok = false
			_failures.append("i18n.pseudo_row_%s" % age)
	pseudo_bounds_ok = pseudo_bounds_ok \
		and str(pseudo_snapshot.get("copy", "")).contains("«") \
		and str(pseudo_snapshot.get("export", "")).contains("«") \
		and panel.copy_button().text.contains("«") \
		and not panel.copy_button().text.contains("!base.ui.") \
		and pseudo_status.length() <= 160 \
		and panel.last_announcement().length() <= A11Y_NAME_LIMIT \
		and panel.live_region().text.length() <= A11Y_NAME_LIMIT \
		and str(pseudo_snapshot.get("status", "")).length() <= A11Y_NAME_LIMIT \
		and not pseudo_status.contains("!base.ui.") \
		and pseudo_file == panel.export_text() \
		and pseudo_file == panel.last_copied_text()
	i18n_ok = _check(pseudo_bounds_ok, "i18n.pseudo_bounds") and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(progression, catalog)
	i18n_ok = _check(
		panel.copy_button().text == en_copy_label
			and panel.export_button().text == en_export_label
			and panel.export_columns() == en_columns,
		"i18n.en_restore") and i18n_ok

	# Repeated copy/export remains deterministic and changes no panel state.
	var state_after := JSON.stringify(panel.state())
	for _index in 3:
		panel.copy_age_roadmap()
		panel.export_age_roadmap(target)
	readonly_ok = _check(
		JSON.stringify(panel.state()) == state_after
			and panel.export_text() == text_before
			and FileAccess.get_file_as_string(target) == text_before
			and panel.last_copy_result().get("rows", -1) == 250,
		"readonly.deterministic") and readonly_ok

	panel.queue_free()
	await get_tree().process_frame

	# --- real world wiring: pad/keyboard/Ctrl+C/photo/checksums ------------
	var reduced_before: bool = MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var world_panel = world.age_roadmap_panel
	pad_ok = _check(world_panel != null, "world.panel") and pad_ok
	if world_panel != null:
		world_panel.set_export_dir(base.path_join("world"))
		var blueprint_path := _ensure_blueprint(base, world)
		var spot := _find_spot(world, 169.0, 125.0, blueprint_path)
		var fixture_place: Dictionary = world.core.world_place_blueprint(
			SEED, blueprint_path, spot.x, spot.y, 0)
		pad_ok = _check(
			bool(fixture_place.get("ok", false)), "world.fixture_place"
		) and pad_ok
		var save_path := base.path_join("readonly.json")
		if FileAccess.file_exists(save_path):
			DirAccess.remove_absolute(save_path)
		var saved: Dictionary = world.core.world_save(save_path)
		var save_ok := _check(bool(saved.get("ok", false)), "world.save_before") \
			and pad_ok
		var save_bytes := FileAccess.get_file_as_bytes(save_path) \
			if FileAccess.file_exists(save_path) else PackedByteArray()
		var checks_before := _world_checksums(world.core)
		var before_selected: int = world.selected_id
		var before_paused: bool = world.time_paused
		var before_rate: int = world.time_rate
		pad_ok = _check(world._toggle_dashboard(), "world.open_dashboard") and pad_ok
		await get_tree().process_frame
		world_panel.refresh(progression, catalog)
		pad_ok = _check(
			world_panel.actions_visible()
				and world_panel.is_visible_in_tree(),
			"world.actions_visible") and pad_ok
		var world_text: String = world_panel.export_text()
		# Cross-section pad chain: Service staffing -> Age rows -> Copy/Export
		# -> City events summary; Up from actions returns to the last age row.
		world.service_staffing_panel.focus_last()
		pad_ok = _check(
			world._dispatch_gamepad("ui_down")
				and world.service_staffing_panel.has_filter_focus(),
			"world.pad_service_filter") and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_down")
				and world_panel.has_row_focus()
				and world_panel.focused_index() == 0,
			"world.pad_to_age_rows") and pad_ok
		world_panel.focus_last()
		pad_ok = _check(
			world._dispatch_gamepad("ui_down")
				and world_panel.has_action_focus()
				and world_panel.focused_action() == "copy",
			"world.pad_to_age_actions") and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_right")
				and world_panel.focused_action() == "export"
				and world._dispatch_gamepad("ui_left")
				and world_panel.focused_action() == "copy",
			"world.pad_action_pair") and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_up")
				and world_panel.has_row_focus()
				and world_panel.focused_index() == 4,
			"world.pad_action_up_row") and pad_ok
		world_panel.focus_last()
		world._dispatch_gamepad("ui_down")
		world._dispatch_gamepad("ui_right")
		var world_export_req: int = world_panel.export_requests()
		pad_ok = _check(
			world._dispatch_gamepad("ui_accept")
				and world_panel.export_requests() == world_export_req + 1
				and FileAccess.file_exists(
					ProjectSettings.globalize_path(
						base.path_join("world").path_join("age_roadmap.tsv")))
				and not world.time_paused,
			"world.pad_accept_export") and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_down")
				and world.events_summary_panel != null
				and world.events_summary_panel.has_row_focus()
				and not world_panel.has_control_focus(),
			"world.pad_actions_to_events") and pad_ok
		# Keyboard Ctrl+C, Enter/Space/A and Left/Right through world input.
		world_panel.focus_copy()
		var world_copy_req: int = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_C, true))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1
				and world_panel.last_copied_text() == world_text
				and world_panel.focused_action() == "copy",
			"world.ctrl_c_copy") and pad_ok
		world_panel.focus_export()
		world_export_req = world_panel.export_requests()
		world._unhandled_input(_key(KEY_SPACE))
		pad_ok = _check(
			world_panel.export_requests() == world_export_req + 1
				and not world.time_paused,
			"world.space_export") and pad_ok
		world_panel.focus_copy()
		world_copy_req = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_A))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1,
			"world.a_copy") and pad_ok
		world_panel.focus_export()
		world_export_req = world_panel.export_requests()
		world._unhandled_input(_key(KEY_ENTER))
		pad_ok = _check(
			world_panel.export_requests() == world_export_req + 1,
			"world.enter_export") and pad_ok
		world._unhandled_input(_key(KEY_LEFT))
		var left_action: String = world_panel.focused_action()
		world._unhandled_input(_key(KEY_RIGHT))
		pad_ok = _check(
			left_action == "copy" and world_panel.focused_action() == "export",
			"world.key_left_right") and pad_ok
		# Row focus still supports Ctrl+C without changing row navigation.
		world_panel.focus_first()
		world_copy_req = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_C, true))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1
				and world_panel.has_row_focus()
				and world_panel.focused_index() == 0,
			"world.ctrl_c_from_row") and pad_ok
		# Esc/B closes the dashboard unchanged from action focus.
		world_panel.focus_copy()
		world._dispatch_gamepad("ui_cancel")
		pad_ok = _check(
			not world.dashboard_visible
				and not world_panel.actions_visible(),
			"world.cancel_closes_dashboard") and pad_ok
		var closed_world_copy: Dictionary = world_panel.copy_age_roadmap()
		var closed_world_export: Dictionary = world_panel.export_age_roadmap(
			base.path_join("world_closed.tsv"))
		pad_ok = _check(
			str(closed_world_copy.get("status", "")) == "closed"
				and str(closed_world_copy.get("text", "x")).is_empty()
				and str(closed_world_export.get("status", "")) == "closed"
				and not FileAccess.file_exists(
					base.path_join("world_closed.tsv")),
			"world.closed_refuses") and pad_ok
		# Photo mode hides the panel/actions and refuses copy/export; restore.
		world._toggle_dashboard()
		world_panel.refresh(progression, catalog)
		await get_tree().process_frame
		var entered_photo: bool = world._toggle_photo_mode()
		pad_ok = _check(
			entered_photo and not world.dashboard_panel.is_visible_in_tree()
				and not world_panel.is_visible_in_tree()
				and not world_panel.actions_visible(),
			"world.photo_hides") and pad_ok
		var photo_copy: Dictionary = world_panel.copy_age_roadmap()
		var photo_export: Dictionary = world_panel.export_age_roadmap(
			base.path_join("photo.tsv"))
		pad_ok = _check(
			str(photo_copy.get("status", "")) == "closed"
				and str(photo_export.get("status", "")) == "closed"
				and not FileAccess.file_exists(base.path_join("photo.tsv")),
			"world.photo_refuses") and pad_ok
		world._toggle_photo_mode()
		await get_tree().process_frame
		world_panel.refresh(progression, catalog)
		pad_ok = _check(
			not world.photo_mode.is_active()
				and world.dashboard_panel.is_visible_in_tree()
				and world_panel.actions_visible(),
			"world.photo_restores") and pad_ok
		world._update_dashboard()
		pad_ok = _check(
			world_panel.actions_visible()
				and world_panel.row_count() == 5,
			"world.cadence_refresh_stable") and pad_ok
		readonly_ok = _check(
			_world_checksums(world.core) == checks_before
				and world.selected_id == before_selected
				and world.time_paused == before_paused
				and world.time_rate == before_rate
				and save_ok
				and FileAccess.file_exists(save_path)
				and FileAccess.get_file_as_bytes(save_path) == save_bytes,
			"readonly.world_checksums_save") and readonly_ok
	world.queue_free()
	await get_tree().process_frame
	MenuSettings.apply_reduced_motion(reduced_before)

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
			"AGE_ROADMAP_EXPORT status=ok checks=%d copy=%d export=%d full=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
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
		print("AGE_ROADMAP_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("AGE_ROADMAP_EXPORT_FAIL %s" % failure)
	print(
		"AGE_ROADMAP_EXPORT status=failed checks=%d copy=%d export=%d full=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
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
	print("AGE_ROADMAP_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0


func _key(code: int, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


func _ensure_blueprint(base: String, world) -> String:
	var path := base.path_join("acceptance_house.tsbp")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	var core = world.core if world != null else null
	if core == null:
		return ""
	if not core.create_editor_volume(0, 0, 0):
		return ""
	if not core.editor_build_acceptance_house():
		return ""
	var saved: Dictionary = core.editor_save_blueprint(
		path, "local:acceptance_house", BUILDING_NAME)
	return path if bool(saved.get("ok", false)) else ""


func _find_spot(world, x: float, z: float, blueprint_path: String) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var spot := Vector2(
					x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP)
				var result: Dictionary = world.core.world_validate_placement(
					SEED, blueprint_path, spot.x, spot.y, 0)
				if bool(result.get("ok", false)):
					return spot
	return Vector2(x, z)


func _world_checksums(core) -> Dictionary:
	var population: Dictionary = core.population_state()
	var economy: Dictionary = core.economy_state()
	var construction: Dictionary = core.construction_sites()
	return {
		"world": str(core.world_placement_checksum()),
		"construction": str(construction.get("checksum", "")),
		"population": str(population.get("checksum", "")),
		"economy": str(economy.get("checksum", "")),
		"utilities": str(core.utilities_checksum()),
		"services": str(core.services_checksum()),
	}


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
		var ch := text.substr(index, 1)
		out += str(PSEUDO_ACCENTS.get(ch, ch))
	return out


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
