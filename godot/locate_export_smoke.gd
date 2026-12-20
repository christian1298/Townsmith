extends Control

## Headless contract for read-only Locate building Copy / Export TSV actions.
##
## Covers the full modeled placement set in deterministic placement-id order
## independent of kind/age/district/settlement/text filters, sort mode, scroll,
## payload order, and the 32-row UI cap; localized 22-column schema; TSV
## escaping; absent/non-finite fields rendered `—` with explicit localized
## reasons in the Missing cell; clipboard-seam copy; atomic `.tmp` + rename
## export, overwrite and directory targets; 1,024-row / 1 MiB bounds and IO
## failure refusal without touching existing files; empty/unavailable/closed/
## hidden refusals; focus ring/pad/Enter/Space/A/click/Ctrl+C activation;
## EN/DE/pseudo bounded a11y; and unchanged store/save checksums.
##
## Run with `--headless`; prints:
##   LOCATE_EXPORT status=ok checks=<n> copy=1 export=1 full=1 filter=1 sort=1 cap=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
##   LOCATE_EXPORT_SMOKE status=ok

const WorldScene = preload("res://world_placement.tscn")
const LocatePanel = preload("res://locate_panel.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const FIXTURE_BASES := [
	Vector2(160.0, 180.0),
	Vector2(169.0, 125.0),
]
const FIXTURE_STARTERS := ["base:cottage", "base:workshop"]
const FIXTURE_ROTATIONS := [0.0, 90.0]
const EXPECTED_COLUMNS_EN := [
	"ID", "Name", "Blueprint", "Kind", "Age", "District", "Settlement",
	"Rotation", "Center (m)", "Footprint (m)", "Bounds (m)", "Foundation (m)",
	"Material cost", "Solid voxels", "Resident capacity", "Job slots",
	"Upgrade tier", "Condition", "Efficiency", "Condition status",
	"Distance (m)", "Missing",
]
const EXPORT_KEYS := [
	"base.ui.locate.copy",
	"base.ui.locate.copy_desc",
	"base.ui.locate.export",
	"base.ui.locate.export_desc",
	"base.ui.locate.copied",
	"base.ui.locate.copy_clipboard_unavailable",
	"base.ui.locate.copy_empty",
	"base.ui.locate.copy_unavailable",
	"base.ui.locate.copy_closed",
	"base.ui.locate.exported",
	"base.ui.locate.export_empty",
	"base.ui.locate.export_unavailable",
	"base.ui.locate.export_closed",
	"base.ui.locate.export_too_large",
	"base.ui.locate.export_failed",
	"base.ui.locate.export.summary",
	"base.ui.locate.export.column.id",
	"base.ui.locate.export.column.name",
	"base.ui.locate.export.column.blueprint",
	"base.ui.locate.export.column.kind",
	"base.ui.locate.export.column.age",
	"base.ui.locate.export.column.district",
	"base.ui.locate.export.column.settlement",
	"base.ui.locate.export.column.rotation",
	"base.ui.locate.export.column.center",
	"base.ui.locate.export.column.footprint",
	"base.ui.locate.export.column.bounds",
	"base.ui.locate.export.column.foundation",
	"base.ui.locate.export.column.material_cost",
	"base.ui.locate.export.column.solid_voxels",
	"base.ui.locate.export.column.resident_capacity",
	"base.ui.locate.export.column.job_slots",
	"base.ui.locate.export.column.tier",
	"base.ui.locate.export.column.condition",
	"base.ui.locate.export.column.efficiency",
	"base.ui.locate.export.column.condition_status",
	"base.ui.locate.export.column.distance",
	"base.ui.locate.export.column.missing",
	"base.ui.locate.export.reason.blueprint",
	"base.ui.locate.export.reason.rotation",
	"base.ui.locate.export.reason.center",
	"base.ui.locate.export.reason.footprint",
	"base.ui.locate.export.reason.bounds",
	"base.ui.locate.export.reason.foundation",
	"base.ui.locate.export.reason.material_cost",
	"base.ui.locate.export.reason.solid_voxels",
	"base.ui.locate.export.reason.resident_capacity",
	"base.ui.locate.export.reason.job_slots",
	"base.ui.locate.export.reason.tier",
	"base.ui.locate.export.reason.condition",
	"base.ui.locate.export.reason.efficiency",
	"base.ui.locate.export.reason.condition_status",
	"base.ui.locate.export.reason.distance",
	"base.ui.locate.export.center_value",
	"base.ui.locate.export.footprint_value",
	"base.ui.locate.export.bounds_value",
	"base.ui.locate.export.foundation_value",
	"base.ui.locate.export.distance_value",
	"base.ui.locate.export.percent_value",
	"base.ui.locate.export.condition.warning",
	"base.ui.locate.export.condition.ok",
]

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


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := path.path_join(entry)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(ProjectSettings.globalize_path(child))
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _row_for_id(rows: Array, id: String) -> Array:
	for raw in rows:
		var cells: Array = raw
		if cells.size() > 0 and str(cells[0]) == id:
			return cells
	return []


func _row_ids(rows: Array) -> Array:
	var ids: Array = []
	for raw in rows:
		var cells: Array = raw
		if cells.size() > 0:
			ids.append(str(cells[0]))
	return ids


func _expected_ids() -> Array:
	var ids: Array = []
	for id in range(1, 41):
		ids.append(str(id))
	return ids


func _model_state(reversed_order: bool = false, with_origin: bool = true) -> Dictionary:
	var placements: Array = []
	var ages := ["wood", "masonry", "industrial", "modern", "information"]
	for id in range(1, 41):
		var item := {
			"id": id,
			"name": "Tent",
			"blueprint_id": "base:tent",
			"kind": "residential",
			"age": ages[(id - 1) % ages.size()],
			"district": "Filler District",
			"settlement": "Filler Settlement",
			"settlement_id": 9,
			"rotation_deg": float((id % 4) * 90),
			"center": [float(id), 0.5, float(id * 2)],
			"footprint": [8.0, 6.0],
			"bounds": [8.0, 6.0, 6.0],
			"foundation_m": 1.5,
			"material_cost": 12000.0,
			"solid_voxels": 3200,
			"resident_capacity": 4,
			"job_slots": 2,
			"upgrade_tier": 2,
			"tier_name": "stone",
			"condition": 0.875,
			"efficiency": 0.9,
			"condition_warning": true,
		}
		if id == 3:
			item["name"] = "Cottage"
			item["blueprint_id"] = "base:cottage"
			item["kind"] = "residential"
			item["age"] = "wood"
			item["district"] = "Beta District"
			item["settlement"] = "Beta Settlement"
			item["settlement_id"] = 2
			item["rotation_deg"] = 180.0
			item["center"] = [3.0, 0.0, 6.0]
			item["footprint"] = [8.0, 6.0]
			item["bounds"] = [8.0, 6.0, 6.0]
			item["foundation_m"] = 2.5
			item["material_cost"] = 12000.0
			item["solid_voxels"] = 3200
			item["resident_capacity"] = 4
			item["job_slots"] = 2
			item["upgrade_tier"] = 1
			item["tier_name"] = "timber"
			item["condition"] = 0.5
			item["efficiency"] = 0.75
			item["condition_warning"] = true
		elif id == 7:
			item["name"] = "Cottage"
			item["blueprint_id"] = "base:cottage"
			item["kind"] = "residential"
			item["age"] = "wood"
			item["district"] = "Alpha District"
			item["settlement"] = "Alpha Settlement"
			item["settlement_id"] = 1
			item["rotation_deg"] = 90.0
		elif id == 9:
			item["name"] = "Tricky \"Tab\"\tSite\nLine"
			item["blueprint_id"] = "mod:tricky"
			item["kind"] = "industry"
			item["age"] = "masonry"
		elif id == 12:
			item["name"] = "Workshop"
			item["blueprint_id"] = "base:workshop"
			item["kind"] = "industry"
			item["age"] = "wood"
			item["district"] = ""
			item["settlement"] = ""
			item["settlement_id"] = -1
			item["rotation_deg"] = 270.0
		elif id == 20:
			item["name"] = "Custom Hall"
			item["blueprint_id"] = "local:custom_hall"
			item["kind"] = "civic"
			item["age"] = "masonry"
			item["district"] = "Alpha District"
			item["settlement"] = "Alpha Settlement"
			item["settlement_id"] = 1
			item["rotation_deg"] = 0.0
		elif id == 35:
			item["name"] = "Mystery Shed"
			item["blueprint_id"] = ""
			item["kind"] = "mystery_kind"
			item.erase("age")
			item["district"] = "Alpha District"
			item["settlement"] = ""
			item["settlement_id"] = -1
			item["rotation_deg"] = 0.0
			item.erase("center")
			for key in [
				"footprint", "bounds", "foundation_m", "material_cost",
				"solid_voxels", "resident_capacity", "job_slots",
				"upgrade_tier", "tier_name", "condition", "efficiency",
				"condition_warning",
			]:
				item.erase(key)
		elif id == 39:
			item["age"] = 17
			item["rotation_deg"] = NAN
			item["center"] = [NAN, 0.0, 0.0]
			item["footprint"] = [8.0, NAN]
			item["bounds"] = [1.0, 2.0]
			item["foundation_m"] = -1.0
			item["material_cost"] = INF
			item["solid_voxels"] = "many"
			item["resident_capacity"] = NAN
			item["job_slots"] = -2
			item["upgrade_tier"] = 9
			item["tier_name"] = ""
			item["condition"] = 1.5
			item["efficiency"] = NAN
			item["condition_warning"] = "yes"
		elif id == 40:
			item["age"] = "bogus_age"
			item["rotation_deg"] = "bad"
			item["center"] = [1.0, 2.0]
			item["footprint"] = "wide"
			item["bounds"] = []
			item["foundation_m"] = null
			item["material_cost"] = null
			item["solid_voxels"] = null
			item["resident_capacity"] = null
			item["job_slots"] = null
			item["upgrade_tier"] = null
			item["tier_name"] = null
			item["condition"] = null
			item["efficiency"] = null
			item["condition_warning"] = null
		placements.append(item)
	placements.append("malformed-row")
	if reversed_order:
		placements.reverse()
	var state := {"ok": true, "open": true, "placements": placements}
	if with_origin:
		state["distance_origin"] = [10.0, 0.0, 20.0]
	return state


func _run() -> void:
	var reduced_before: bool = MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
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
	var panel = LocatePanel.new()
	panel.name = "LocateExportPanel"
	add_child(panel)
	panel.configure(i18n)
	var base := OS.get_user_data_dir().path_join("locate_export_smoke")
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
			and not panel.actions_visible(),
		"ui.actions_built"
	) and full_ok
	export_ok = _check(
		panel.export_filename() == "locate.tsv"
			and panel.export_path()
				== base.path_join("default").path_join("locate.tsv")
			and panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"export.path_and_default_bounds"
	) and export_ok
	var bare = LocatePanel.new()
	bare.configure(i18n)
	bare.set_export_dir(base.path_join("bare"))
	var bare_copy: Dictionary = bare.copy_locate()
	var bare_export: Dictionary = bare.export_locate()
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

	# --- full modeled fixture: schema, order, escaping, absent fields --------
	var state := _model_state()
	var state_before := str(state)
	var did_open := panel.open(state)
	full_ok = _check(did_open, "full.open") and full_ok
	full_ok = _check(panel.actions_visible(), "actions.visible") and full_ok
	full_ok = _check(
		not panel.copy_button().disabled
			and not panel.export_button().disabled
			and panel.copy_button().text == "Copy"
			and panel.export_button().text == "Export TSV"
			and panel.copy_button().mouse_filter == Control.MOUSE_FILTER_STOP
			and panel.export_button().mouse_filter == Control.MOUSE_FILTER_STOP,
		"actions.enabled_labels"
	) and full_ok
	var columns: Array = panel.export_columns()
	full_ok = _check(
		columns == EXPECTED_COLUMNS_EN and columns.size() == 22,
		"schema.columns"
	) and full_ok
	var rows: Array = panel.export_rows()
	full_ok = _check(
		rows.size() == 40 and _row_ids(rows) == _expected_ids(),
		"schema.full_model_order"
	) and full_ok
	for raw_row in rows:
		var width_row: Array = raw_row
		full_ok = _check(width_row.size() == 22, "schema.row_width") and full_ok
	var expected_dist := "%s m" % i18n.format_float(sqrt(245.0), 1)
	var row3 := _row_for_id(rows, "3")
	full_ok = _check(
		row3 == [
			"3", "Cottage", "base:cottage", "Residential", "Wood",
			"Beta District", "Beta Settlement", "180°",
			"%s, %s, %s m" % [
				i18n.format_float(3.0, 1),
				i18n.format_float(0.0, 1),
				i18n.format_float(6.0, 1),
			],
			"8.0 × 6.0 m", "8.0 × 6.0 × 6.0 m", "2.5 m",
			i18n.format_int(12000), i18n.format_int(3200),
			i18n.format_int(4), i18n.format_int(2), "timber",
			"%s%%" % i18n.format_int(50), "%s%%" % i18n.format_int(75),
			"Warning", expected_dist, "—",
		],
		"schema.full_row_values"
	) and full_ok
	var row12 := _row_for_id(rows, "12")
	full_ok = _check(
		str(row12[2]) == "base:workshop" and str(row12[3]) == "Industry"
			and str(row12[5]) == "No district"
			and str(row12[6]) == "Outside settlements",
		"schema.no_district_outside"
	) and full_ok
	var row35 := _row_for_id(rows, "35")
	absent_ok = _check(
		str(row35[1]) == "Mystery Shed"
			and str(row35[2]) == "—"
			and str(row35[3]) == "Other"
			and str(row35[4]) == "Unknown"
			and str(row35[8]) == "—"
			and str(row35[9]) == "—"
			and str(row35[10]) == "—"
			and str(row35[11]) == "—"
			and str(row35[12]) == "—"
			and str(row35[13]) == "—"
			and str(row35[14]) == "—"
			and str(row35[15]) == "—"
			and str(row35[16]) == "—"
			and str(row35[17]) == "—"
			and str(row35[18]) == "—"
			and str(row35[19]) == "—"
			and str(row35[20]) == "—"
			and str(row35[21]).contains("Blueprint id unavailable.")
			and str(row35[21]).contains("Center unavailable.")
			and str(row35[21]).contains("Footprint unavailable.")
			and str(row35[21]).contains("Bounds unavailable.")
			and str(row35[21]).contains("Foundation unavailable.")
			and str(row35[21]).contains("Material cost unavailable.")
			and str(row35[21]).contains("Solid voxels unavailable.")
			and str(row35[21]).contains("Resident capacity unavailable.")
			and str(row35[21]).contains("Job slots unavailable.")
			and str(row35[21]).contains("Upgrade tier unavailable.")
			and str(row35[21]).contains("Condition unavailable.")
			and str(row35[21]).contains("Efficiency unavailable.")
			and str(row35[21]).contains("Condition status unavailable.")
			and str(row35[21]).contains("Distance unavailable."),
		"absent.missing_fields_and_reasons"
	) and absent_ok
	var row39 := _row_for_id(rows, "39")
	absent_ok = _check(
		str(row39[0]) == "39"
			and str(row39[2]) == "base:tent"
			and str(row39[7]) == "—"
			and str(row39[8]) == "—"
			and str(row39[9]) == "—"
			and str(row39[10]) == "—"
			and str(row39[11]) == "—"
			and str(row39[12]) == "—"
			and str(row39[13]) == "—"
			and str(row39[14]) == "—"
			and str(row39[15]) == "—"
			and str(row39[16]) == "—"
			and str(row39[17]) == "—"
			and str(row39[18]) == "—"
			and str(row39[19]) == "—"
			and str(row39[20]) == "—"
			and str(row39[21]).contains("Rotation unavailable.")
			and str(row39[21]).contains("Center unavailable.")
			and str(row39[21]).contains("Footprint unavailable.")
			and str(row39[21]).contains("Bounds unavailable.")
			and str(row39[21]).contains("Foundation unavailable.")
			and str(row39[21]).contains("Material cost unavailable.")
			and str(row39[21]).contains("Solid voxels unavailable.")
			and str(row39[21]).contains("Resident capacity unavailable.")
			and str(row39[21]).contains("Job slots unavailable.")
			and str(row39[21]).contains("Upgrade tier unavailable.")
			and str(row39[21]).contains("Condition unavailable.")
			and str(row39[21]).contains("Efficiency unavailable.")
			and str(row39[21]).contains("Condition status unavailable.")
			and str(row39[21]).contains("Distance unavailable.")
			and not str(row39[17]).contains("0"),
		"absent.nonfinite_malformed_fields"
	) and absent_ok
	var row40 := _row_for_id(rows, "40")
	absent_ok = _check(
		str(row40[7]) == "—"
			and str(row40[8]) == "—"
			and str(row40[9]) == "—"
			and str(row40[10]) == "—"
			and str(row40[11]) == "—"
			and str(row40[12]) == "—"
			and str(row40[13]) == "—"
			and str(row40[14]) == "—"
			and str(row40[15]) == "—"
			and str(row40[16]) == "—"
			and str(row40[17]) == "—"
			and str(row40[18]) == "—"
			and str(row40[19]) == "—"
			and str(row40[20]) == "—"
			and str(row40[21]).contains("Rotation unavailable."),
		"absent.null_malformed_fields"
	) and absent_ok
	escape_ok = _check(
		panel.tsv_escape("a\tb") == "\"a\tb\""
			and panel.tsv_escape("a\"b") == "\"a\"\"b\""
			and panel.tsv_escape("a\nb") == "\"a\nb\""
			and panel.tsv_escape("a\rb") == "\"a\rb\""
			and panel.tsv_escape("plain") == "plain",
		"escape.helper"
	) and escape_ok
	var text_before: String = panel.export_text()
	full_ok = _check(
		text_before.begins_with("# Locate building — 40 buildings\n")
			and text_before.contains(
				"\t".join(EXPECTED_COLUMNS_EN) + "\n")
			and text_before.ends_with("\n")
			and not text_before.ends_with("\n\n")
			and not text_before.contains("\r"),
		"export.header_and_trailing_newline"
	) and full_ok
	escape_ok = _check(
		text_before.contains("\"Tricky \"\"Tab\"\"\tSite\nLine\"")
			and str(_row_for_id(rows, "9")[1])
				== "Tricky \"Tab\"\tSite\nLine",
		"escape.quoted_cell"
	) and escape_ok

	# --- origin-less distance refusal is explicit and reason-bearing ---------
	var no_origin_panel = LocatePanel.new()
	no_origin_panel.name = "LocateExportNoOrigin"
	add_child(no_origin_panel)
	no_origin_panel.configure(i18n)
	no_origin_panel.open(_model_state(false, false))
	var no_origin_row := _row_for_id(no_origin_panel.export_rows(), "3")
	absent_ok = _check(
		str(no_origin_row[20]) == "—"
			and str(no_origin_row[21]).contains("Distance unavailable."),
		"absent.no_distance_origin"
	) and absent_ok
	no_origin_panel.queue_free()

	# --- filter / sort / scroll / cap independence ---------------------------
	cap_ok = _check(
		panel.row_count() == 32 and panel.hidden_count() == 8
			and panel.matched_count() == 40,
		"cap.ui_32_of_40"
	) and cap_ok
	panel._scroll.scroll_vertical = 400
	panel.set_search_text("cottage", false)
	panel.set_kind_filter("residential", false)
	panel.set_age_filter("wood", false)
	panel.set_district_filter("d:Alpha District", false)
	panel.set_settlement_filter("s:1", false)
	filter_ok = _check(
		panel.result_ids() == [7] and panel.matched_count() == 1
			and panel.export_text() == text_before
			and _row_ids(panel.export_rows()) == _expected_ids(),
		"filter.combined_export_all"
	) and filter_ok
	panel.set_search_text("no-such-building", false)
	filter_ok = _check(
		panel.row_count() == 0 and panel.empty_visible()
			and panel.export_text() == text_before,
		"filter.no_match_export_all"
	) and filter_ok
	panel.clear_filters(false)
	var sort_modes := ["name", "age", "distance", "id"]
	for mode in sort_modes:
		panel.set_sort_mode(mode, false)
		sort_ok = _check(
			panel.sort_mode() == mode and panel.export_text() == text_before,
			"sort.%s_export_all" % mode
		) and sort_ok
	panel.set_sort_mode("name", false)
	panel.set_kind_filter("industry", false)
	panel.set_search_text("workshop", false)
	sort_ok = _check(
		panel.sort_mode() == "name" and panel.export_text() == text_before
			and _row_ids(panel.export_rows()) == _expected_ids(),
		"sort.after_filters_export_all"
	) and sort_ok
	panel.clear_filters(false)
	panel.set_sort_mode("id", false)
	panel.refresh(_model_state(true))
	filter_ok = _check(
		panel.export_text() == text_before
			and _row_ids(panel.export_rows()) == _expected_ids()
			and panel.total_count() == 40,
		"filter.payload_order_independent"
	) and filter_ok

	# --- copy: clipboard seam, non-mutating ----------------------------------
	var copy_req: int = panel.copy_requests()
	var copy_result: Dictionary = panel.copy_locate()
	copy_ok = _check(panel.copy_requests() == copy_req + 1, "copy.requests") and copy_ok
	copy_ok = _check(
		bool(copy_result.get("ok", false))
			and str(copy_result.get("status", "")) == "unavailable"
			and not bool(copy_result.get("written", true))
			and not bool(copy_result.get("clipboard", true))
			and str(copy_result.get("reason", "")) == "headless"
			and DisplayServer.get_name() == "headless"
			and int(copy_result.get("rows", -1)) == 40
			and not bool(copy_result.get("filtered", true)),
		"copy.headless_counts"
	) and copy_ok
	copy_ok = _check(
		str(copy_result.get("text", "")) == text_before
			and panel.last_copied_text() == text_before
			and panel.status_text()
				== "Clipboard unavailable; 40 building rows recorded."
			and panel.status_visible()
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement_kind() == "copy"
			and panel.last_announcement().length() <= A11Y_DESCRIPTION_LIMIT
			and panel.live_region().accessibility_live == 1
			and str(panel.live_region().accessibility_name).length()
				<= A11Y_NAME_LIMIT,
		"copy.text_status_announce"
	) and copy_ok
	readonly_ok = _check(
		str(state) == state_before
			and JSON.stringify(panel.export_rows())
				== JSON.stringify(rows)
			and not FileAccess.file_exists(
				ProjectSettings.globalize_path(panel.export_path())),
		"readonly.copy_no_mutation"
	) and readonly_ok

	# --- export: atomic write, overwrite, directory target, failure ----------
	var target := base.path_join("out").path_join("locate.tsv")
	var export_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_locate(target)
	export_ok = _check(panel.export_requests() == export_before + 1, "export.requests") and export_ok
	export_ok = _check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 40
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
			and panel.status_text().ends_with("to locate.tsv.")
			and panel.status_text().begins_with("Exported 40 building rows")
			and panel.last_announcement_kind() == "export"
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT,
		"export.file_status"
	) and export_ok
	var default_target := base.path_join("default").path_join("locate.tsv")
	var default_export: Dictionary = panel.export_locate()
	export_ok = _check(
		bool(default_export.get("ok", false))
			and FileAccess.file_exists(default_target)
			and FileAccess.get_file_as_string(default_target) == text_before,
		"export.default_path"
	) and export_ok
	var sentinel_file := FileAccess.open(target, FileAccess.WRITE)
	if sentinel_file != null:
		sentinel_file.store_string("SENTINEL\n")
		sentinel_file.close()
	var overwritten: Dictionary = panel.export_locate(target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp"),
		"export.overwrite_atomic"
	) and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = panel.export_locate(dir_target)
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", ""))
				== dir_target.path_join("locate.tsv")
			and FileAccess.file_exists(
				dir_target.path_join("locate.tsv")),
		"export.directory_target"
	) and export_ok

	# --- bounds + IO failure before touching existing files ------------------
	panel.set_export_bounds(39, 0)
	var too_many: Dictionary = panel.export_locate(base.path_join("too_many.tsv"))
	bounds_ok = _check(
		not bool(too_many.get("ok", true))
			and str(too_many.get("status", "")) == "too_large"
			and str(too_many.get("error", "")) == "too_large"
			and not bool(too_many.get("written", true))
			and panel.status_text() == "Locate building export too large."
			and not FileAccess.file_exists(base.path_join("too_many.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"bounds.rows"
	) and bounds_ok
	panel.set_export_bounds(0, 20)
	var too_big: Dictionary = panel.export_locate(base.path_join("too_big.tsv"))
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
	var failure_target := blocked_parent.path_join("locate.tsv")
	var failed: Dictionary = panel.export_locate(failure_target)
	bounds_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and panel.status_text().begins_with("Export failed:")
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and not FileAccess.file_exists(failure_target)
			and not FileAccess.file_exists(failure_target + ".tmp"),
		"bounds.io_failure"
	) and bounds_ok

	# --- closed / hidden / empty / unavailable refusals ----------------------
	panel.close()
	empty_ok = _check(
		not panel.actions_visible()
			and not panel.focus_copy() and not panel.focus_export(),
		"refuse.closed_actions_hidden"
	) and empty_ok
	var closed_copy: Dictionary = panel.copy_locate()
	var closed_target := base.path_join("closed.tsv")
	var closed_export: Dictionary = panel.export_locate(closed_target)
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
				== "Locate panel closed; nothing to export."
			and not FileAccess.file_exists(closed_target)
			and FileAccess.get_file_as_string(target) == text_before,
		"refuse.closed"
	) and empty_ok
	panel.open(state)
	panel.hide()
	var hidden_copy: Dictionary = panel.copy_locate()
	var hidden_target := base.path_join("hidden.tsv")
	var hidden_export: Dictionary = panel.export_locate(hidden_target)
	empty_ok = _check(
		str(hidden_copy.get("status", "")) == "closed"
			and str(hidden_export.get("status", "")) == "closed"
			and not FileAccess.file_exists(hidden_target),
		"refuse.hidden"
	) and empty_ok
	panel.show()
	panel.close()
	panel.open({"ok": true, "open": true, "placements": []})
	var empty_copy: Dictionary = panel.copy_locate()
	var empty_target := base.path_join("empty.tsv")
	var empty_export: Dictionary = panel.export_locate(empty_target)
	empty_ok = _check(
		not panel.actions_visible()
			and panel.copy_button().disabled and panel.export_button().disabled
			and str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and str(empty_export.get("status", "")) == "empty"
			and str(empty_export.get("error", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and panel.status_text() == "No buildings to export."
			and not FileAccess.file_exists(empty_target)
			and FileAccess.get_file_as_string(target) == text_before,
		"refuse.empty"
	) and empty_ok
	panel.close()
	panel.open({"ok": false, "error_code": "bridge_test", "placements": []})
	var unavailable_copy: Dictionary = panel.copy_locate()
	var unavailable_export: Dictionary = panel.export_locate(
		base.path_join("unavailable.tsv"))
	empty_ok = _check(
		not panel.actions_visible()
			and str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_export.get("status", "")) == "unavailable"
			and str(unavailable_export.get("error", "")) == "unavailable"
			and not bool(unavailable_export.get("written", true))
			and panel.status_text()
				== "Placements unavailable; nothing to export."
			and not FileAccess.file_exists(base.path_join("unavailable.tsv")),
		"refuse.unavailable"
	) and empty_ok
	panel.close()
	panel.open({"ok": true, "open": false, "placements": []})
	var store_closed_copy: Dictionary = panel.copy_locate()
	empty_ok = _check(
		str(store_closed_copy.get("status", "")) == "unavailable"
			and panel.status_text()
				== "Placements unavailable; nothing to copy.",
		"refuse.store_closed"
	) and empty_ok
	panel.close()

	# --- focus / pad / keyboard / click / Ctrl+C / focus restore ------------
	panel.open(state)
	await get_tree().process_frame
	focus_ok = _check(
		panel.actions_visible() and panel.focus_ring_style_ok()
			and panel.action_focus_neighbors_ok(),
		"focus.actions_ring"
	) and focus_ok
	focus_ok = _check(
		panel.focus_copy() and panel.focused_kind() == "copy"
			and panel.focused_action() == "copy"
			and panel.has_action_focus(),
		"focus.copy"
	) and focus_ok
	focus_ok = _check(
		panel.focus_export() and panel.focused_kind() == "export"
			and panel.focused_action() == "export",
		"focus.export"
	) and focus_ok
	# Keyboard Left/Right switch the action pair.
	focus_ok = _check(
		panel.handle_key(KEY_LEFT) and panel.focused_action() == "copy"
			and panel.handle_key(KEY_RIGHT) and panel.focused_action() == "export",
		"focus.key_left_right_actions"
	) and focus_ok
	# Pad Left/Right switch the pair, A activates.
	var pad_copy_req: int = panel.copy_requests()
	pad_ok = _check(
		panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.left_action"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.focused_action() == "export"
			and panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.right_left_actions"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_accept")
			and panel.copy_requests() == pad_copy_req + 1,
		"pad.accept_copy"
	) and pad_ok
	# Enter/Space/A activate the focused action; click emits pressed.
	panel.focus_copy()
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.copy_requests() == copy_req + 1,
		"key.enter_copy"
	) and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_SPACE) and panel.copy_requests() == copy_req + 1,
		"key.space_copy"
	) and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_A) and panel.copy_requests() == copy_req + 1,
		"key.a_copy"
	) and focus_ok
	panel.focus_export()
	var export_req: int = panel.export_requests()
	focus_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.export_requests() == export_req + 1
			and FileAccess.file_exists(default_target),
		"key.enter_export"
	) and focus_ok
	panel.focus_export()
	export_req = panel.export_requests()
	pad_ok = _check(
		panel.handle_pad("ui_accept")
			and panel.export_requests() == export_req + 1,
		"pad.accept_export"
	) and pad_ok
	panel.copy_button().pressed.emit()
	export_req = panel.export_requests()
	panel.export_button().pressed.emit()
	focus_ok = _check(
		panel.export_requests() == export_req + 1,
		"click.export_button"
	) and focus_ok
	panel.focus_copy()
	copy_req = panel.copy_requests()
	panel.copy_button().pressed.emit()
	focus_ok = _check(
		panel.copy_requests() == copy_req + 1,
		"click.copy_button"
	) and focus_ok
	# Ctrl+C copies from action, row, and search focus.
	panel.focus_copy()
	copy_req = panel.copy_requests()
	pad_ok = _check(
		panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_req + 1,
		"key.ctrl_c_action"
	) and pad_ok
	panel._focus_search(false)
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_req + 1,
		"key.ctrl_c_search"
	) and focus_ok
	panel.clear_search(false)
	panel.handle_key(KEY_DOWN)
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.focused_kind() == "row" and panel.focused_id() == 1
			and panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_req + 1,
		"key.ctrl_c_row"
	) and focus_ok
	# Row navigation still wraps from actions (Up -> last, Down -> first).
	panel.focus_copy()
	pad_ok = _check(
		panel.handle_pad("ui_up") and panel.focused_kind() == "row"
			and panel.focused_id() == 32,
		"pad.action_up_to_last_row"
	) and pad_ok
	panel.focus_export()
	pad_ok = _check(
		panel.handle_pad("ui_down") and panel.focused_kind() == "row"
			and panel.focused_id() == 1,
		"pad.action_down_to_first_row"
	) and pad_ok
	# Refresh preserves action focus; empty refresh releases it.
	panel.focus_export()
	panel.refresh(state)
	focus_ok = _check(
		panel.focused_action() == "export" and panel.focused_kind() == "export"
			and panel.actions_visible(),
		"focus.action_survives_refresh"
	) and focus_ok
	panel.focus_copy()
	panel.refresh({"ok": true, "open": true, "placements": []})
	focus_ok = _check(
		not panel.actions_visible() and not panel.has_action_focus()
			and panel.copy_button().disabled and panel.export_button().disabled,
		"focus.action_released_when_empty"
	) and focus_ok
	panel.refresh(state)
	panel.focus_copy()
	focus_ok = _check(
		panel.handle_key(KEY_ESCAPE) and not panel.is_open()
			and not panel.actions_visible(),
		"focus.esc_close"
	) and focus_ok
	panel.open(state)
	panel.focus_export()
	focus_ok = _check(
		panel.handle_key(KEY_B) and not panel.is_open(),
		"focus.b_close"
	) and focus_ok
	panel.open(state)
	panel.focus_export()
	pad_ok = _check(
		panel.handle_pad("ui_cancel") and not panel.is_open(),
		"pad.b_cancel"
	) and pad_ok

	# --- EN/DE/pseudo labels, columns, status, bounded a11y ----------------
	panel.open(state)
	var en_snapshot: Dictionary = panel.accessibility_snapshot()
	var en_columns := panel.export_columns()
	var en_text: String = panel.export_text()
	var en_copy_status := panel.status_text()
	panel.copy_locate()
	en_copy_status = panel.status_text()
	panel.export_locate(target)
	var en_export_status := panel.status_text()
	var en_export_file := FileAccess.get_file_as_string(target)
	i18n_ok = _check(
		en_export_file == en_text
			and en_text.begins_with("# Locate building — 40 buildings\n")
			and en_copy_status
				== "Clipboard unavailable; 40 building rows recorded."
			and en_export_status
				== "Exported 40 building rows to locate.tsv.",
		"i18n.en_baseline"
	) and i18n_ok
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(state)
	var de_snapshot: Dictionary = panel.accessibility_snapshot()
	var de_columns := panel.export_columns()
	panel.copy_locate()
	var de_copy_status := panel.status_text()
	var de_text: String = panel.last_copied_text()
	panel.export_locate(target)
	var de_export_status := panel.status_text()
	var de_file := FileAccess.get_file_as_string(target)
	i18n_ok = _check(
		panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren"
			and de_columns != en_columns
			and de_columns[2] == "Bauplan"
			and de_columns[4] == "Zeitalter"
			and de_columns[17] == "Zustand"
			and de_columns[21] == "Fehlend",
		"i18n.de_labels_columns"
	) and i18n_ok
	i18n_ok = _check(
		de_file == de_text
			and de_text.begins_with("# Gebäude finden — 40 Gebäude\n")
			and de_text.contains(
				"ID\tName\tBauplan\tArt\tZeitalter\tBezirk\tSiedlung\tDrehung\t"
				+ "Zentrum (m)\tGrundfläche (m)\tAbmessungen (m)\tFundament (m)\t"
				+ "Materialkosten\tFeste Voxel\tBewohnerkapazität\tArbeitsplätze\t"
				+ "Ausbaustufe\tZustand\tEffizienz\tZustandsstatus\tEntfernung (m)\tFehlend\n")
			and de_text.contains("\tHolz\t")
			and de_text.contains("\tWarnung\t")
			and de_text.contains("Bauplan-ID nicht verfügbar.")
			and de_text.contains("Zentrum nicht verfügbar.")
			and de_text.contains("Entfernung nicht verfügbar.")
			and not de_text.contains("!base.ui."),
		"i18n.de_export_text"
	) and i18n_ok
	i18n_ok = _check(
		de_copy_status.contains("Zwischenablage")
			and de_copy_status.contains("Gebäudezeilen")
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
			and _a11y_bounded(de_snapshot),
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
	var en_table_keys: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_table_keys.keys():
		if str(key).begins_with("base.ui.locate."):
			pseudo_table[str(key)] = _pseudo_text(str(en_table_keys[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(state)
	panel.copy_locate()
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	var pseudo_status: String = panel.status_text()
	panel.export_locate(target)
	i18n_ok = _check(
		panel.copy_button().text.contains("«")
			and panel.export_button().text.contains("«")
			and not panel.copy_button().text.contains("!base.ui.")
			and _a11y_bounded(pseudo_snapshot),
		"i18n.pseudo_labels"
	) and i18n_ok
	i18n_ok = _check(
		str(pseudo_snapshot.get("copy", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("export", "")).length()
				<= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("export_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("status", "")).length()
				<= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("status_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("live", "")).length()
				<= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("live_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and pseudo_status.length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement().length()
				<= A11Y_DESCRIPTION_LIMIT
			and panel.live_region().text.length() <= A11Y_NAME_LIMIT,
		"i18n.pseudo_bounds"
	) and i18n_ok
	i18n_ok = _check(
		FileAccess.get_file_as_string(target) == panel.last_copied_text()
			and FileAccess.get_file_as_string(target) == panel.last_exported_text(),
		"i18n.pseudo_export"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(state)
	panel.close()

	# --- real world wiring: state pass-through, Ctrl+C, pad, photo, readonly -
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	world.reset_notification_history()
	if not _check(world.locate_panel != null and world.locate_button != null,
			"world.setup"):
		_finish(reduced_before, copy_ok, export_ok, full_ok, filter_ok, sort_ok,
			cap_ok, escape_ok, absent_ok, empty_ok, bounds_ok, focus_ok, pad_ok,
			i18n_ok, readonly_ok)
		return
	if not _build_real_fixture(world):
		_finish(reduced_before, copy_ok, export_ok, full_ok, filter_ok, sort_ok,
			cap_ok, escape_ok, absent_ok, empty_ok, bounds_ok, focus_ok, pad_ok,
			i18n_ok, readonly_ok)
		return
	var world_panel = world.locate_panel
	world_panel.set_export_dir(base.path_join("world"))
	var world_state: Dictionary = world.locate_building_state()
	var world_rows: Array = world_state.get("placements", [])
	full_ok = _check(
		world_rows.size() == 2
			and (world_rows[0] as Dictionary).has("footprint")
			and (world_rows[0] as Dictionary).has("bounds")
			and (world_rows[0] as Dictionary).has("resident_capacity")
			and (world_rows[0] as Dictionary).has("job_slots")
			and (world_rows[0] as Dictionary).has("condition")
			and (world_rows[0] as Dictionary).has("condition_warning"),
		"world.state_passthrough"
	) and full_ok
	var save_path: String = world.save_path
	var save_existed_before := FileAccess.file_exists(save_path)
	var placement_before := str(world.core.world_placement_checksum())
	var construction_before := str(world.core.construction_checksum())
	var population_before := str(world.core.population_checksum())
	var economy_before := str(world.core.economy_checksum())
	var services_before := str(world.core.services_checksum())
	var utilities_before := str(world.core.utilities_checksum())
	var roads_before := str(world.core.road_checksum())
	var selected_before: int = world.selected_id
	var settlement_before: int = world.selected_settlement_id
	var paused_before: bool = world.time_paused
	var mode_before: String = world.mode
	world.locate_button.pressed.emit()
	await get_tree().process_frame
	full_ok = _check(
		world_panel.is_open() and world_panel.actions_visible(),
		"world.open_actions_visible"
	) and full_ok
	var world_text: String = world_panel.export_text()
	var world_rows_export: Array = world_panel.export_rows()
	full_ok = _check(
		world_rows_export.size() == 2
			and str(_row_for_id(world_rows_export, "1")[2]) == "base:cottage"
			and str(_row_for_id(world_rows_export, "1")[9]) != "—"
			and str(_row_for_id(world_rows_export, "1")[10]) != "—"
			and str(_row_for_id(world_rows_export, "1")[11]) != "—"
			and str(_row_for_id(world_rows_export, "1")[12]) != "—"
			and str(_row_for_id(world_rows_export, "1")[16]) != "—"
			and str(_row_for_id(world_rows_export, "1")[17]) != "—"
			and str(_row_for_id(world_rows_export, "1")[18]) != "—"
			and str(_row_for_id(world_rows_export, "1")[19]) != "—"
			and str(_row_for_id(world_rows_export, "1")[20]) != "—"
			and str(_row_for_id(world_rows_export, "2")[3]) == "Industry",
		"world.export_real_fields"
	) and full_ok
	world_panel.focus_copy()
	var world_copy_req: int = world_panel.copy_requests()
	world._unhandled_input(_key(KEY_C, true))
	pad_ok = _check(
		world_panel.copy_requests() == world_copy_req + 1
			and world_panel.last_copied_text() == world_text
			and world_panel.focused_action() == "copy",
		"world.ctrl_c_copy"
	) and pad_ok
	world_panel.focus_export()
	var world_export_req: int = world_panel.export_requests()
	world._unhandled_input(_key(KEY_SPACE))
	pad_ok = _check(
		world_panel.export_requests() == world_export_req + 1
			and FileAccess.file_exists(
				base.path_join("world").path_join("locate.tsv"))
			and not world.time_paused,
		"world.space_export"
	) and pad_ok
	world_panel.focus_copy()
	pad_ok = _check(
		world._dispatch_gamepad("ui_left")
			and world_panel.focused_action() == "export",
		"world.pad_left_action"
	) and pad_ok
	world_export_req = world_panel.export_requests()
	pad_ok = _check(
		world._dispatch_gamepad("ui_accept")
			and world_panel.export_requests() == world_export_req + 1,
		"world.pad_accept_export"
	) and pad_ok
	world_panel.focus_copy()
	world_copy_req = world_panel.copy_requests()
	world._unhandled_input(_key(KEY_A))
	pad_ok = _check(
		world_panel.copy_requests() == world_copy_req + 1,
		"world.a_copy"
	) and pad_ok
	pad_ok = _check(
		world._dispatch_gamepad("ui_up")
			and world_panel.focused_kind() == "row"
			and world_panel.focused_id() == 2,
		"world.action_up_to_row"
	) and pad_ok
	# Esc/B still close and return focus to the build strip.
	world._unhandled_input(_key(KEY_ESCAPE))
	pad_ok = _check(
		not world_panel.is_open() and not world_panel.actions_visible()
			and world.get_viewport().gui_get_focus_owner() == world._build_pad,
		"world.esc_close_focus"
	) and pad_ok
	world.locate_button.pressed.emit()
	world._unhandled_input(_key(KEY_DOWN))
	world._unhandled_input(_key(KEY_B))
	focus_ok = _check(
		not world_panel.is_open()
			and world.get_viewport().gui_get_focus_owner() == world._build_pad,
		"world.b_close_focus"
	) and focus_ok
	# Photo mode hides/closes and refuses open/copy/export.
	world.locate_button.pressed.emit()
	_check(world_panel.is_open(), "world.photo_open_before")
	_check(world._enter_photo_mode(), "world.photo_enter")
	pad_ok = _check(
		not world_panel.is_open() and not world_panel.visible
			and not world_panel.actions_visible()
			and not world._open_locate_panel(),
		"world.photo_hidden_refused"
	) and pad_ok
	var photo_copy: Dictionary = world_panel.copy_locate()
	var photo_export_target := base.path_join("photo.tsv")
	var photo_export: Dictionary = world_panel.export_locate(photo_export_target)
	pad_ok = _check(
		str(photo_copy.get("status", "")) == "closed"
			and str(photo_export.get("status", "")) == "closed"
			and not FileAccess.file_exists(photo_export_target),
		"world.photo_copy_export_refused"
	) and pad_ok
	_check(world._exit_photo_mode(), "world.photo_exit")
	focus_ok = _check(
		world_panel.visible and not world_panel.is_open()
			and world._open_locate_panel() and world_panel.actions_visible(),
		"world.photo_exit_restore"
	) and focus_ok
	world._unhandled_input(_key(KEY_ESCAPE))
	readonly_ok = _check(
		str(world.core.world_placement_checksum()) == placement_before
			and str(world.core.construction_checksum()) == construction_before
			and str(world.core.population_checksum()) == population_before
			and str(world.core.economy_checksum()) == economy_before
			and str(world.core.services_checksum()) == services_before
			and str(world.core.utilities_checksum()) == utilities_before
			and str(world.core.road_checksum()) == roads_before
			and FileAccess.file_exists(save_path) == save_existed_before
			and world.selected_id == selected_before
			and world.selected_settlement_id == settlement_before
			and world.time_paused == paused_before
			and world.mode == mode_before
			and not get_tree().paused,
		"world.readonly_checksums_save"
	) and readonly_ok
	world.queue_free()
	await get_tree().process_frame
	panel.queue_free()
	_remove_tree(base)
	_finish(reduced_before, copy_ok, export_ok, full_ok, filter_ok, sort_ok,
		cap_ok, escape_ok, absent_ok, empty_ok, bounds_ok, focus_ok, pad_ok,
		i18n_ok, readonly_ok)


func _finish(
	reduced_before: bool, copy_ok: bool, export_ok: bool, full_ok: bool,
	filter_ok: bool, sort_ok: bool, cap_ok: bool, escape_ok: bool,
	absent_ok: bool, empty_ok: bool, bounds_ok: bool, focus_ok: bool,
	pad_ok: bool, i18n_ok: bool, readonly_ok: bool
) -> void:
	MenuSettings.apply_reduced_motion(reduced_before)
	var flags := {
		"copy": copy_ok, "export": export_ok, "full": full_ok,
		"filter": filter_ok, "sort": sort_ok, "cap": cap_ok,
		"escape": escape_ok, "absent": absent_ok, "empty": empty_ok,
		"bounds": bounds_ok, "focus": focus_ok, "pad": pad_ok,
		"i18n": i18n_ok, "readonly": readonly_ok,
	}
	var all_ok := _failures.is_empty()
	for key in flags.keys():
		if not bool(flags[key]):
			all_ok = false
	if all_ok:
		print(
			"LOCATE_EXPORT status=ok checks=%d copy=1 export=1 full=1 filter=1 sort=1 cap=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		print("LOCATE_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("LOCATE_EXPORT_FAIL %s" % failure)
	print("LOCATE_EXPORT status=failed checks=%d" % _checks)
	print("LOCATE_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in [
		"title", "panel", "description", "subtitle", "hint", "empty",
		"status", "live", "close", "search", "search_placeholder",
		"search_desc", "clear", "clear_desc", "filter_status",
		"kind_label", "age_label", "district_label", "settlement_label",
		"sort_label", "district_overflow", "settlement_overflow",
		"copy", "export",
	]:
		var value := str(snapshot.get(field, ""))
		if value.length() > A11Y_NAME_LIMIT or value.contains("!base."):
			return false
	for field in ["copy_desc", "export_desc", "status_desc", "live_desc"]:
		var value := str(snapshot.get(field, ""))
		if value.length() > A11Y_DESCRIPTION_LIMIT or value.contains("!base."):
			return false
	for group in ["kind_chips", "age_chips", "district_chips", "settlement_chips", "sort_chips"]:
		var chips: Array = snapshot.get(group, [])
		if not (chips is Array) or chips.is_empty():
			return false
		for raw_chip in chips:
			var chip: Dictionary = raw_chip
			for field in ["text", "name", "description"]:
				var value := str(chip.get(field, ""))
				if value.length() > A11Y_NAME_LIMIT or value.contains("!base."):
					return false
	for raw in snapshot.get("rows", []):
		var entry: Dictionary = raw
		for field in ["name", "description", "text"]:
			var value := str(entry.get(field, ""))
			if value.length() > A11Y_NAME_LIMIT or value.contains("!base."):
				return false
	return true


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


func _key(code: int, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


func _build_real_fixture(world) -> bool:
	var fails_before := _failures.size()
	if not _check(world._refresh_starter_order(), "fixture.starter_order"):
		return false
	for index in FIXTURE_STARTERS.size():
		var starter_id: String = str(FIXTURE_STARTERS[index])
		var blueprint: Dictionary = world.core.starter_blueprint(SEED, starter_id)
		if not _check(bool(blueprint.get("ok", false)),
				"fixture.blueprint_%s" % starter_id):
			return false
		var path := str(blueprint.get("path", ""))
		var rotation := float(FIXTURE_ROTATIONS[index])
		var spot := _find_spot(world, path, FIXTURE_BASES[index], rotation)
		if not _check(not is_nan(spot.x), "fixture.spot_%d" % index):
			return false
		var placed: Dictionary = world.core.world_place_blueprint(
			SEED, path, spot.x, spot.y, rotation)
		if not _check(
			bool(placed.get("ok", false)),
			"fixture.place_%d:%s" % [index, str(placed.get("error_code", ""))]
		):
			return false
	return _failures.size() == fails_before


func _find_spot(world, path: String, base: Vector2, rotation: float) -> Vector2:
	for ring in range(0, 17):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(
					base.x + float(dx) * 4.0, base.y + float(dz) * 4.0)
				var probe: Dictionary = world.core.world_validate_placement(
					SEED, path, candidate.x, candidate.y, rotation)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(NAN, NAN)
