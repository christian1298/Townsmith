extends Node

## Headless contract for bus line editor Copy / Export TSV.
##
## Covers the full modeled line list plus stop detail rows independent of the
## 64-line display cap, selection, scroll, and payload order; deterministic
## ascending-id/stop order; operating hours/headways/schedules; TSV escaping;
## absent/invalid fields as `—` with localized reasons; copy/export/closed/
## hidden/empty/unavailable/oversize/IO refusals; atomic overwrite/directory
## targets; injectable bounds and defaults (1,024 rows / 1 MiB); focus/Ctrl+C/
## pad routing; EN/DE/pseudo bounds and RTL preservation; real world wiring and
## read-only checksums/save/selection.

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const BusLineEditor = preload("res://bus_line_editor.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const A11Y_LIVE_LIMIT := 120
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const COL_TYPE := 0
const COL_ID := 1
const COL_NAME := 2
const COL_LABEL := 3
const COL_STOP := 4
const COL_X := 5
const COL_Z := 6
const COL_STOPS := 7
const COL_CAPACITY := 8
const COL_HEADWAY := 9
const COL_FARE := 10
const COL_START := 11
const COL_END := 12
const COL_HOURS := 13
const COL_WINDOW_MIN := 14
const COL_WINDOW_S := 15
const COL_CHECKSUM := 16
const COL_MISSING := 17
const COL_COUNT := 18
const EN_COLUMNS := [
	"Type", "Line ID", "Name", "Label", "Stop", "X (m)", "Z (m)", "Stops",
	"Capacity", "Headway (s)", "Fare", "Service start (min)",
	"Service end (min)", "Service hours", "Service window (min)",
	"Service window (s)", "Checksum", "Missing",
]
const EXPORT_KEYS := [
	"base.ui.bus.editor.copy",
	"base.ui.bus.editor.copy_desc",
	"base.ui.bus.editor.export",
	"base.ui.bus.editor.export_desc",
	"base.ui.bus.editor.copied",
	"base.ui.bus.editor.copy_clipboard_unavailable",
	"base.ui.bus.editor.copy_empty",
	"base.ui.bus.editor.copy_unavailable",
	"base.ui.bus.editor.copy_closed",
	"base.ui.bus.editor.copy_hidden",
	"base.ui.bus.editor.exported",
	"base.ui.bus.editor.export_empty",
	"base.ui.bus.editor.export_unavailable",
	"base.ui.bus.editor.export_closed",
	"base.ui.bus.editor.export_hidden",
	"base.ui.bus.editor.export_too_large",
	"base.ui.bus.editor.export_failed",
	"base.ui.bus.editor.export.summary",
	"base.ui.bus.editor.export.type.line",
	"base.ui.bus.editor.export.type.stop",
	"base.ui.bus.editor.export.column.type",
	"base.ui.bus.editor.export.column.line_id",
	"base.ui.bus.editor.export.column.name",
	"base.ui.bus.editor.export.column.label",
	"base.ui.bus.editor.export.column.stop",
	"base.ui.bus.editor.export.column.x",
	"base.ui.bus.editor.export.column.z",
	"base.ui.bus.editor.export.column.stops",
	"base.ui.bus.editor.export.column.capacity",
	"base.ui.bus.editor.export.column.headway",
	"base.ui.bus.editor.export.column.fare",
	"base.ui.bus.editor.export.column.service_start",
	"base.ui.bus.editor.export.column.service_end",
	"base.ui.bus.editor.export.column.service_hours",
	"base.ui.bus.editor.export.column.service_window_min",
	"base.ui.bus.editor.export.column.service_window_s",
	"base.ui.bus.editor.export.column.checksum",
	"base.ui.bus.editor.export.column.missing",
	"base.ui.bus.editor.export.missing.name",
	"base.ui.bus.editor.export.missing.label",
	"base.ui.bus.editor.export.missing.stops",
	"base.ui.bus.editor.export.missing.stops_empty",
	"base.ui.bus.editor.export.missing.stop_coordinates",
	"base.ui.bus.editor.export.missing.stop_partial",
	"base.ui.bus.editor.export.missing.stop_x",
	"base.ui.bus.editor.export.missing.stop_z",
	"base.ui.bus.editor.export.missing.capacity",
	"base.ui.bus.editor.export.missing.headway",
	"base.ui.bus.editor.export.missing.fare",
	"base.ui.bus.editor.export.missing.service_start",
	"base.ui.bus.editor.export.missing.service_end",
	"base.ui.bus.editor.export.missing.service_start_full_day",
	"base.ui.bus.editor.export.missing.service_end_full_day",
	"base.ui.bus.editor.export.missing.service_hours",
	"base.ui.bus.editor.export.missing.service_window_min",
	"base.ui.bus.editor.export.missing.service_window_s",
	"base.ui.bus.editor.export.missing.checksum",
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


func _payload(reversed: bool = false) -> Dictionary:
	var lines: Array = [
		{
			"id": 30,
			"name": "Zeta \"Tab\"\tLine\nHalt",
			"label": "Zeta \"Tab\"\tLine\nHalt",
			"stops": [10, 20, 30, 40],
			"capacity": 60, "headway_s": 300, "fare": 3.25,
			"service_start_min": 360, "service_end_min": 1200,
			"service_window_min": 840, "service_window_s": 50400,
			"service_hours": "06:00-20:00", "checksum": "c030",
		},
		{
			"id": 12, "name": "", "label": "Line 12",
			"stops": PackedInt32Array([-10, 40, 50, 60, 70, 80]),
			"capacity": 40, "headway_s": 600, "fare": 2.0,
			"service_start_min": -1, "service_end_min": -1,
			"service_window_min": 1440, "service_window_s": 86400,
			"service_hours": "24h", "checksum": "c012",
		},
		{
			"id": 7, "name": "Alpha Loop", "label": "Alpha Loop",
			"stops": [100, 200, 300, 400],
			"capacity": 55, "headway_s": 420, "fare": 1.5,
			"service_start_min": 330, "service_end_min": 1380,
			"service_window_min": 1050, "service_window_s": 63000,
			"service_hours": "05:30-23:00", "checksum": "c007",
		},
		{
			"id": 3,
			"stops": [10, 20, 30, null, null, 50],
			"service_end_min": -1,
			"service_window_min": 0,
			"service_window_s": -5,
			"service_hours": "",
		},
		{
			"id": 5, "name": "No Stops", "label": "No Stops",
			"stops_count": 4,
			"capacity": 40, "headway_s": 600, "fare": 2.0,
			"service_start_min": 0, "service_end_min": 1440,
			"service_window_min": 1440, "service_window_s": 86400,
			"service_hours": "00:00-24:00", "checksum": "c005",
		},
	]
	if reversed:
		lines.reverse()
	return {
		"ok": true, "open": true, "seed": SEED, "count": lines.size(),
		"lines": lines, "checksum": "feedface",
	}


func _cap_payload(line_count: int = 66, reversed: bool = false) -> Dictionary:
	var lines: Array = []
	for index in line_count:
		var id := index + 1
		lines.append({
			"id": id,
			"name": "Cap %d" % id,
			"label": "Cap %d" % id,
			"stops": [id, id + 100, id + 1, id + 101],
			"capacity": 40, "headway_s": 600, "fare": 2.0,
			"service_start_min": -1, "service_end_min": -1,
			"service_window_min": 1440, "service_window_s": 86400,
			"service_hours": "24h", "checksum": "c%03d" % id,
		})
	if reversed:
		lines.reverse()
	return {
		"ok": true, "open": true, "seed": SEED, "count": lines.size(),
		"lines": lines, "checksum": "cap",
	}


func _empty_payload() -> Dictionary:
	return {
		"ok": true, "open": true, "seed": SEED, "count": 0,
		"lines": [], "checksum": "0000000000000000",
	}


func _closed_payload() -> Dictionary:
	return {
		"ok": true, "open": false, "seed": 0, "count": 0,
		"lines": [], "checksum": "0000000000000000",
	}


func _unavailable_payload() -> Dictionary:
	return {"ok": false, "error_code": "seed_mismatch"}


func _line_row(rows: Array, id: String) -> Array:
	for row in rows:
		var cells: Array = row
		if str(cells[COL_TYPE]) == "Line" and str(cells[COL_ID]) == id:
			return cells
	return []


func _stop_rows(rows: Array, id: String) -> Array:
	var out: Array = []
	for row in rows:
		var cells: Array = row
		if str(cells[COL_TYPE]) == "Stop" and str(cells[COL_ID]) == id:
			out.append(cells)
	return out


func _stop_row(rows: Array, id: String, stop_index: String) -> Array:
	for row in _stop_rows(rows, id):
		var cells: Array = row
		if str(cells[COL_STOP]) == stop_index:
			return cells
	return []


func _world_checksums(core) -> String:
	return "%s|%s|%s|%s|%s|%s|%s|%s" % [
		str(core.transit_lines().get("checksum", "")),
		str(core.transit_state().get("checksum", "")),
		str(core.world_placement_checksum()),
		str(core.construction_checksum()),
		str(core.population_checksum()),
		str(core.economy_checksum()),
		str(core.industry_checksum()),
		str(core.utilities_checksum()),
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


func _pseudo_length(text: String) -> int:
	return maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))


func _placeholders(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var found: Array = []
	for match in re.search_all(text):
		found.append(match.get_string())
	found.sort()
	return ",".join(found)


func _check_a11y(panel, locale: String) -> bool:
	var snapshot: Dictionary = panel.accessibility_snapshot()
	var entries: Dictionary = snapshot.get("entries", {})
	var ok := true
	for key in entries.keys():
		var entry: Dictionary = entries[key]
		var name_text := str(entry.get("name", ""))
		var desc := str(entry.get("description", ""))
		if name_text.is_empty() or desc.is_empty():
			ok = false
			_failures.append("a11y.%s.%s.empty" % [locale, key])
			continue
		if name_text.contains("!base.ui.") or desc.contains("!base.ui."):
			ok = false
			_failures.append("a11y.%s.%s.leak" % [locale, key])
		if name_text.length() > A11Y_NAME_LIMIT or desc.length() > A11Y_DESC_LIMIT:
			ok = false
			_failures.append("a11y.%s.%s.length" % [locale, key])
		if _pseudo_length(name_text) > A11Y_NAME_LIMIT or _pseudo_length(desc) > A11Y_NAME_LIMIT:
			ok = false
			_failures.append("a11y.%s.%s.pseudo" % [locale, key])
	if str(snapshot.get("live", "")) != "polite":
		ok = false
		_failures.append("a11y.%s.live" % locale)
	_checks += 1
	return ok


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
	var stops_ok := true
	var schedule_ok := true
	var escape_ok := true
	var absent_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var i18n = WorldI18n.new("en")
	var panel = BusLineEditor.new()
	panel.name = "BusLineExportEditor"
	add_child(panel)
	panel.configure(i18n)
	var base := OS.get_user_data_dir().path_join("bus_line_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	panel.set_export_dir(base.path_join("default"))
	await get_tree().process_frame

	# --- UI defaults / closed refusal before any payload --------------------
	full_ok = _check(
		panel.copy_button() != null
			and panel.copy_button().focus_mode == Control.FOCUS_ALL
			and panel.export_button() != null
			and panel.export_button().focus_mode == Control.FOCUS_ALL
			and not panel.actions_visible()
			and not panel.copy_button().visible and panel.copy_button().disabled
			and not panel.export_button().visible and panel.export_button().disabled,
		"ui.actions_built_hidden"
	) and full_ok
	export_ok = _check(
		panel.export_filename() == "bus_lines.tsv"
			and panel.export_path()
				== base.path_join("default").path_join("bus_lines.tsv")
			and panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"export.path_and_default_bounds"
	) and export_ok
	var closed_copy: Dictionary = panel.copy_bus_lines()
	var closed_export: Dictionary = panel.export_bus_lines(base.path_join("closed.tsv"))
	empty_ok = _check(
		not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "closed"
			and str(closed_copy.get("reason", "")) == "closed"
			and str(closed_copy.get("text", "x")).is_empty()
			and not bool(closed_export.get("ok", true))
			and str(closed_export.get("status", "")) == "closed"
			and str(closed_export.get("error", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and panel.status_text() == "Bus line editor closed; nothing to export."
			and panel.last_announcement_kind() == "export"
			and not FileAccess.file_exists(base.path_join("closed.tsv")),
		"empty.closed_refusal"
	) and empty_ok

	# --- full modeled fixture: model order, schema, schedule, stops ----------
	panel.open_panel(_payload())
	await get_tree().process_frame
	var text_before: String = panel.export_text()
	full_ok = _check(
		panel.actions_visible()
			and panel.copy_button().visible and not panel.copy_button().disabled
			and panel.export_button().visible and not panel.export_button().disabled
			and panel.copy_button().text == "Copy"
			and panel.export_button().text == "Export TSV",
		"full.actions_visible_labels"
	) and full_ok
	full_ok = _check(panel.export_columns() == EN_COLUMNS, "full.en_columns") and full_ok
	var rows: Array = panel.export_rows()
	full_ok = _check(rows.size() == 15, "full.row_count") and full_ok
	var line_ids: Array = []
	var stop_ids: Array = []
	for row in rows:
		var cells: Array = row
		if str(cells[COL_TYPE]) == "Line":
			line_ids.append(str(cells[COL_ID]))
		elif str(cells[COL_TYPE]) == "Stop":
			stop_ids.append(str(cells[COL_ID]))
	full_ok = _check(
		line_ids == ["3", "5", "7", "12", "30"]
			and stop_ids == ["3", "3", "3", "7", "7", "12", "12", "12", "30", "30"],
		"full.model_order"
	) and full_ok
	for row in rows:
		var cells: Array = row
		full_ok = _check(cells.size() == COL_COUNT, "full.row_width") and full_ok

	var row30 := _line_row(rows, "30")
	full_ok = _check(
		row30.size() == COL_COUNT
			and str(row30[COL_TYPE]) == "Line"
			and str(row30[COL_NAME]) == "Zeta \"Tab\"\tLine\nHalt"
			and str(row30[COL_LABEL]) == "Zeta \"Tab\"\tLine\nHalt"
			and str(row30[COL_STOP]) == "—"
			and str(row30[COL_X]) == "—"
			and str(row30[COL_Z]) == "—"
			and str(row30[COL_STOPS]) == "2"
			and str(row30[COL_CAPACITY]) == "60"
			and str(row30[COL_HEADWAY]) == "300"
			and str(row30[COL_FARE]) == "3.25"
			and str(row30[COL_START]) == "360"
			and str(row30[COL_END]) == "1,200"
			and str(row30[COL_HOURS]) == "06:00-20:00"
			and str(row30[COL_WINDOW_MIN]) == "840"
			and str(row30[COL_WINDOW_S]) == "50,400"
			and str(row30[COL_CHECKSUM]) == "c030"
			and str(row30[COL_MISSING]) == "—",
		"full.line30_fields"
	) and full_ok
	var row7 := _line_row(rows, "7")
	var row5 := _line_row(rows, "5")
	schedule_ok = _check(
		str(row7[COL_HOURS]) == "05:30-23:00"
			and str(row7[COL_START]) == "330"
			and str(row7[COL_END]) == "1,380"
			and str(row7[COL_WINDOW_MIN]) == "1,050"
			and str(row7[COL_WINDOW_S]) == "63,000"
			and str(row7[COL_HEADWAY]) == "420"
			and str(row7[COL_FARE]) == "1.50"
			and str(row7[COL_MISSING]) == "—",
		"schedule.scheduled_line"
	) and schedule_ok
	var row12 := _line_row(rows, "12")
	schedule_ok = _check(
		str(row12[COL_NAME]) == "—"
			and str(row12[COL_LABEL]) == "Line 12"
			and str(row12[COL_START]) == "—"
			and str(row12[COL_END]) == "—"
			and str(row12[COL_HOURS]) == "24h"
			and str(row12[COL_WINDOW_MIN]) == "1,440"
			and str(row12[COL_WINDOW_S]) == "86,400"
			and str(row12[COL_MISSING]).contains("Custom line name unavailable.")
			and str(row12[COL_MISSING]).contains("Full-day service: no start minute.")
			and str(row12[COL_MISSING]).contains("Full-day service: no end minute."),
		"schedule.full_day_and_absent_name"
	) and schedule_ok

	# --- stops detail rows + display-cap/selection/payload independence -----
	var stops12 := _stop_rows(rows, "12")
	var stop12_1 := _stop_row(rows, "12", "1")
	var stop12_2 := _stop_row(rows, "12", "2")
	var stop12_3 := _stop_row(rows, "12", "3")
	stops_ok = _check(
		stops12.size() == 3
			and str(stop12_1[COL_X]) == "-10"
			and str(stop12_1[COL_Z]) == "40"
			and str(stop12_2[COL_X]) == "50"
			and str(stop12_2[COL_Z]) == "60"
			and str(stop12_3[COL_X]) == "70"
			and str(stop12_3[COL_Z]) == "80"
			and str(stop12_1[COL_STOPS]) == "3"
			and str(stop12_1[COL_CAPACITY]) == "40"
			and str(stop12_1[COL_HOURS]) == "24h",
		"stops.detail_rows_order"
	) and stops_ok
	var stop30 := _stop_rows(rows, "30")
	stops_ok = _check(
		stop30.size() == 2
			and str((stop30[0] as Array)[COL_X]) == "10"
			and str((stop30[0] as Array)[COL_Z]) == "20"
			and str((stop30[1] as Array)[COL_X]) == "30"
			and str((stop30[1] as Array)[COL_Z]) == "40",
		"stops.line30_coordinates"
	) and stops_ok
	stops_ok = _check(
		str(row5[COL_STOPS]) == "4"
			and str(row5[COL_MISSING]).contains("Stop coordinates unavailable; stop rows omitted.")
			and _stop_rows(rows, "5").is_empty(),
		"stops.declared_without_coordinates"
	) and stops_ok
	# Selection and scroll do not change the exported text.
	panel.focus_control("line_7")
	panel.select_line(30, false)
	if panel._scroll != null:
		panel._scroll.scroll_vertical = 80
	full_ok = _check(
		panel.selected_line_id() == 30
			and panel.export_text() == text_before
			and panel.export_rows() == rows,
		"full.selection_scroll_independent"
	) and full_ok
	panel.open_panel(_payload(true))
	full_ok = _check(
		panel.export_text() == text_before
			and _line_row(panel.export_rows(), "3").size() == COL_COUNT
			and _line_row(panel.export_rows(), "30").size() == COL_COUNT,
		"full.payload_order_independent"
	) and full_ok
	# Beyond the 64-line visible cap, every modeled line and stop exports.
	panel.open_panel(_cap_payload(66))
	await get_tree().process_frame
	var cap_rows: Array = panel.export_rows()
	var cap_text: String = panel.export_text()
	stops_ok = _check(
		panel.line_count() == 64
			and panel.total_line_count() == 66
			and cap_rows.size() == 198
			and not _line_row(cap_rows, "66").is_empty()
			and _stop_rows(cap_rows, "66").size() == 2
			and cap_text == panel.export_text(),
		"stops.beyond_visible_cap"
	) and stops_ok
	panel.open_panel(_cap_payload(66, true))
	stops_ok = _check(
		panel.line_count() == 64
			and panel.export_rows().size() == 198
			and not _line_row(panel.export_rows(), "1").is_empty()
			and not _line_row(panel.export_rows(), "66").is_empty(),
		"stops.cap_payload_order_independent"
	) and stops_ok
	panel.open_panel(_payload())

	# --- escaping and summary/header shape -----------------------------------
	var escaped_name := "\"Zeta \"\"Tab\"\"\tLine\nHalt\""
	escape_ok = _check(
		panel.tsv_escape("plain") == "plain"
			and panel.tsv_escape("a\tb") == "\"a\tb\""
			and panel.tsv_escape("a\"b") == "\"a\"\"b\""
			and panel.tsv_escape("a\nb") == "\"a\nb\""
			and panel.tsv_escape("a\rb") == "\"a\rb\""
			and text_before.contains(escaped_name)
			and not text_before.contains("\r")
			and text_before.ends_with("\n")
			and text_before.begins_with(
				"# Bus lines — 5 lines · 14 stops\n"
				+ "\t".join(EN_COLUMNS) + "\n"
			)
			and text_before == panel.export_text(),
		"escape.helper_and_text"
	) and escape_ok

	# --- absent/invalid fields: explicit dash + localized reasons -----------
	var row3 := _line_row(rows, "3")
	var stop3_2 := _stop_row(rows, "3", "2")
	var stop3_3 := _stop_row(rows, "3", "3")
	absent_ok = _check(
		str(row3[COL_NAME]) == "—"
			and str(row3[COL_LABEL]) == "—"
			and str(row3[COL_STOPS]) == "3"
			and str(row3[COL_CAPACITY]) == "—"
			and str(row3[COL_HEADWAY]) == "—"
			and str(row3[COL_FARE]) == "—"
			and str(row3[COL_START]) == "—"
			and str(row3[COL_END]) == "—"
			and str(row3[COL_HOURS]) == "—"
			and str(row3[COL_WINDOW_MIN]) == "—"
			and str(row3[COL_WINDOW_S]) == "—"
			and str(row3[COL_CHECKSUM]) == "—"
			and str(row3[COL_MISSING]).contains("Custom line name unavailable.")
			and str(row3[COL_MISSING]).contains("Line label unavailable.")
			and str(row3[COL_MISSING]).contains("Some stop coordinates unavailable.")
			and str(row3[COL_MISSING]).contains("Vehicle capacity unavailable.")
			and str(row3[COL_MISSING]).contains("Headway unavailable.")
			and str(row3[COL_MISSING]).contains("Fare unavailable.")
			and str(row3[COL_MISSING]).contains("Service start unavailable.")
			and str(row3[COL_MISSING]).contains("Service end unavailable.")
			and str(row3[COL_MISSING]).contains("Service hours unavailable.")
			and str(row3[COL_MISSING]).contains("Service window minutes unavailable.")
			and str(row3[COL_MISSING]).contains("Service window seconds unavailable.")
			and str(row3[COL_MISSING]).contains("Line checksum unavailable.")
			and not str(row3[COL_MISSING]).contains("!base.ui."),
		"absent.line_fields"
	) and absent_ok
	absent_ok = _check(
		str(stop3_2[COL_X]) == "30"
			and str(stop3_2[COL_Z]) == "—"
			and str(stop3_2[COL_MISSING]).contains("Stop Z coordinate unavailable.")
			and str(stop3_3[COL_X]) == "—"
			and str(stop3_3[COL_Z]) == "50"
			and str(stop3_3[COL_MISSING]).contains("Stop X coordinate unavailable."),
		"absent.stop_coordinates"
	) and absent_ok

	# --- copy: headless recording and non-mutation ---------------------------
	var copy_req: int = panel.copy_requests()
	var copy_result: Dictionary = panel.copy_bus_lines()
	copy_ok = _check(
		panel.copy_requests() == copy_req + 1
			and bool(copy_result.get("ok", false))
			and str(copy_result.get("status", "")) == "unavailable"
			and str(copy_result.get("reason", "")) == "headless"
			and not bool(copy_result.get("clipboard", true))
			and not bool(copy_result.get("written", true))
			and int(copy_result.get("rows", -1)) == 15
			and not bool(copy_result.get("filtered", true))
			and str(copy_result.get("text", "x")) == text_before
			and panel.last_copied_text() == text_before
			and str(panel.last_copy_result().get("text", "")) == text_before
			and DisplayServer.get_name() == "headless",
		"copy.headless_records_text"
	) and copy_ok
	copy_ok = _check(
		panel.status_text()
			== "Clipboard unavailable; 15 bus line rows recorded."
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement_kind() == "copy"
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement().length() <= A11Y_LIVE_LIMIT
			and panel.live_region().text.length() <= A11Y_NAME_LIMIT
			and not panel.status_text().contains("!base.ui."),
		"copy.status_and_live_bounds"
	) and copy_ok

	# --- export: atomic write, overwrite, directory target, default ----------
	var target := base.path_join("explicit.tsv")
	var export_req: int = panel.export_requests()
	var exported: Dictionary = panel.export_bus_lines(target)
	export_ok = _check(
		panel.export_requests() == export_req + 1
			and bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 15
			and int(exported.get("bytes", -1)) == text_before.to_utf8_buffer().size()
			and str(exported.get("path", "")) == ProjectSettings.globalize_path(target)
			and str(exported.get("file", "")) == target
			and str(exported.get("text", "")) == text_before
			and panel.last_exported_text() == text_before
			and panel.last_export_path() == ProjectSettings.globalize_path(target)
			and str(panel.last_export_result().get("text", "")) == text_before
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp"),
		"export.result_atomic"
	) and export_ok
	export_ok = _check(
		panel.status_text() == "Exported 15 bus line rows to explicit.tsv."
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement_kind() == "export"
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement().length() <= A11Y_LIVE_LIMIT,
		"export.file_status"
	) and export_ok
	var sentinel_file := FileAccess.open(target, FileAccess.WRITE)
	if sentinel_file != null:
		sentinel_file.store_string("SENTINEL\n")
		sentinel_file.close()
	var overwritten: Dictionary = panel.export_bus_lines(target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp"),
		"export.overwrite_atomic"
	) and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = panel.export_bus_lines(dir_target)
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", "")) == dir_target.path_join("bus_lines.tsv")
			and FileAccess.file_exists(dir_target.path_join("bus_lines.tsv")),
		"export.directory_target"
	) and export_ok
	var default_result: Dictionary = panel.export_bus_lines()
	export_ok = _check(
		bool(default_result.get("ok", false))
			and str(default_result.get("file", ""))
				== base.path_join("default").path_join("bus_lines.tsv")
			and FileAccess.get_file_as_string(
				base.path_join("default").path_join("bus_lines.tsv")) == text_before,
		"export.default_path"
	) and export_ok

	# --- bounds, default row cap, and IO failure ------------------------------
	panel.set_export_bounds(5, 0)
	var too_many: Dictionary = panel.export_bus_lines(base.path_join("too_many.tsv"))
	bounds_ok = _check(
		not bool(too_many.get("ok", true))
			and str(too_many.get("status", "")) == "too_large"
			and str(too_many.get("error", "")) == "too_large"
			and not bool(too_many.get("written", true))
			and panel.status_text() == "Bus line export too large."
			and panel.last_announcement_kind() == "export"
			and not FileAccess.file_exists(base.path_join("too_many.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"bounds.rows"
	) and bounds_ok
	panel.set_export_bounds(0, 20)
	var too_big: Dictionary = panel.export_bus_lines(base.path_join("too_big.tsv"))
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
		"bounds.restore_defaults"
	) and bounds_ok
	# Shipped 1,024-row cap refuses a >1024-row model without writing.
	panel.open_panel(_cap_payload(342))
	await get_tree().process_frame
	var over_cap: Dictionary = panel.export_bus_lines(base.path_join("over_cap.tsv"))
	bounds_ok = _check(
		panel.export_rows().size() == 1026
			and not bool(over_cap.get("ok", true))
			and str(over_cap.get("status", "")) == "too_large"
			and not FileAccess.file_exists(base.path_join("over_cap.tsv"))
			and not FileAccess.file_exists(base.path_join("over_cap.tsv.tmp")),
		"bounds.default_row_cap"
	) and bounds_ok
	panel.open_panel(_payload())
	await get_tree().process_frame
	var blocked_parent := base.path_join("blocked_parent")
	var blocker := FileAccess.open(blocked_parent, FileAccess.WRITE)
	if blocker != null:
		blocker.store_string("not a directory")
		blocker.close()
	var failure_target := blocked_parent.path_join("bus_lines.tsv")
	var failed: Dictionary = panel.export_bus_lines(failure_target)
	bounds_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and panel.status_text().begins_with("Export failed:")
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement().length() <= A11Y_LIVE_LIMIT
			and not FileAccess.file_exists(failure_target)
			and not FileAccess.file_exists(failure_target + ".tmp")
			and FileAccess.get_file_as_string(target) == text_before,
		"bounds.io_failure"
	) and bounds_ok

	# --- hidden/empty/unavailable refusals preserve existing export ----------
	panel.visible = false
	empty_ok = _check(not panel.actions_visible(), "refuse.hidden_actions_hidden") and empty_ok
	var hidden_copy: Dictionary = panel.copy_bus_lines()
	var hidden_export: Dictionary = panel.export_bus_lines(base.path_join("hidden.tsv"))
	empty_ok = _check(
		not bool(hidden_copy.get("ok", true))
			and str(hidden_copy.get("status", "")) == "hidden"
			and str(hidden_copy.get("reason", "")) == "hidden"
			and str(hidden_copy.get("text", "x")).is_empty()
			and not bool(hidden_export.get("ok", true))
			and str(hidden_export.get("status", "")) == "hidden"
			and str(hidden_export.get("error", "")) == "hidden"
			and not bool(hidden_export.get("written", true))
			and not panel.focus_copy() and not panel.focus_export()
			and panel.status_text() == "Bus line editor hidden; nothing to export."
			and not FileAccess.file_exists(base.path_join("hidden.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"refuse.hidden"
	) and empty_ok
	panel.visible = true
	panel.open_panel(_unavailable_payload())
	await get_tree().process_frame
	var unavailable_copy: Dictionary = panel.copy_bus_lines()
	var unavailable_export: Dictionary = panel.export_bus_lines(
		base.path_join("unavailable.tsv"))
	empty_ok = _check(
		not panel.actions_visible()
			and panel.copy_button().disabled and panel.export_button().disabled
			and not bool(unavailable_copy.get("ok", true))
			and str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_copy.get("reason", "")) == "unavailable"
			and str(unavailable_copy.get("text", "x")).is_empty()
			and not bool(unavailable_export.get("ok", true))
			and str(unavailable_export.get("status", "")) == "unavailable"
			and str(unavailable_export.get("error", "")) == "unavailable"
			and not bool(unavailable_export.get("written", true))
			and panel.status_text()
				== "Bus line data unavailable; nothing to export."
			and not FileAccess.file_exists(base.path_join("unavailable.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"refuse.unavailable"
	) and empty_ok
	panel.open_panel(_empty_payload())
	await get_tree().process_frame
	var empty_copy: Dictionary = panel.copy_bus_lines()
	var empty_export: Dictionary = panel.export_bus_lines(base.path_join("empty.tsv"))
	empty_ok = _check(
		not panel.actions_visible()
			and panel.copy_button().disabled and panel.export_button().disabled
			and not bool(empty_copy.get("ok", true))
			and str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and not bool(empty_export.get("ok", true))
			and str(empty_export.get("status", "")) == "empty"
			and str(empty_export.get("error", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and panel.status_text() == "No bus lines to export."
			and not FileAccess.file_exists(base.path_join("empty.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"refuse.empty"
	) and empty_ok
	panel.open_panel(_closed_payload())
	var closed_store_copy: Dictionary = panel.copy_bus_lines()
	empty_ok = _check(
		not panel.actions_visible()
			and str(closed_store_copy.get("status", "")) == "empty"
			and not bool(closed_store_copy.get("ok", true)),
		"refuse.closed_store_empty"
	) and empty_ok

	# --- focus / pad / keyboard / Ctrl+C / existing ring ---------------------
	panel.open_panel(_payload())
	await get_tree().process_frame
	var selected_before: int = panel.selected_line_id()
	var field_before: String = panel.field_text("name")
	panel.focus_control("line_3")
	panel.select_line(3, false)
	focus_ok = _check(panel.focused_id() == "line_3", "focus.row_line3") and focus_ok
	focus_ok = _check(
		panel.focus_control("apply") and panel.focused_id() == "apply",
		"focus.apply"
	) and focus_ok
	panel.handle_key(KEY_DOWN)
	focus_ok = _check(panel.focused_id() == "duplicate", "focus.down_duplicate") and focus_ok
	panel.handle_key(KEY_DOWN)
	focus_ok = _check(panel.focused_id() == "delete", "focus.down_delete") and focus_ok
	panel.handle_key(KEY_DOWN)
	focus_ok = _check(panel.focused_id() == "cancel", "focus.down_cancel") and focus_ok
	panel.handle_key(KEY_DOWN)
	focus_ok = _check(panel.focused_id() == "copy", "focus.down_copy") and focus_ok
	focus_ok = _check(
		panel.focus_copy() and panel.focused_id() == "copy"
			and panel.has_action_focus() and panel.focused_action() == "copy"
			and panel.action_focus_neighbors_ok(),
		"focus.copy_state_neighbors"
	) and focus_ok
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
	copy_req = panel.copy_requests()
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
	panel.set_export_dir(base.path_join("focus"))
	focus_ok = _check(
		panel.focus_export() and panel.focused_action() == "export",
		"focus.export"
	) and focus_ok
	var export_req_focus: int = panel.export_requests()
	pad_ok = _check(
		panel.handle_pad("ui_accept")
			and panel.export_requests() == export_req_focus + 1,
		"pad.accept_export"
	) and pad_ok
	export_req_focus = panel.export_requests()
	pad_ok = _check(
		panel.handle_key(KEY_ENTER)
			and panel.export_requests() == export_req_focus + 1,
		"key.enter_export"
	) and pad_ok
	export_req_focus = panel.export_requests()
	panel.export_button().pressed.emit()
	pad_ok = _check(
		panel.export_requests() == export_req_focus + 1
			and FileAccess.file_exists(
				base.path_join("focus").path_join("bus_lines.tsv")),
		"click.export"
	) and pad_ok
	panel.focus_copy()
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_req + 1
			and panel.focused_action() == "copy",
		"key.ctrl_c_action_focus"
	) and focus_ok
	panel.focus_control("line_3")
	copy_req = panel.copy_requests()
	focus_ok = _check(
		panel.focused_id() == "line_3"
			and panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_req + 1
			and panel.focused_id() == "line_3"
			and panel.selected_line_id() == 3
			and panel.field_text("name") == field_before
			and panel.last_copied_text() == text_before,
		"key.ctrl_c_row_focus_no_mutation"
	) and focus_ok
	panel.focus_copy()
	panel.open_panel(_empty_payload())
	await get_tree().process_frame
	focus_ok = _check(
		not panel.has_action_focus()
			and not panel.actions_visible()
			and not panel.focus_copy() and not panel.focus_export(),
		"focus.released_when_empty"
	) and focus_ok
	panel.open_panel(_payload())
	await get_tree().process_frame
	panel.select_line(selected_before, false)
	focus_ok = _check(
		panel.focus_control("line_3") and panel.selected_line_id() == 3,
		"focus.restore_fixture"
	) and focus_ok

	# --- EN/DE/pseudo labels, columns, status, a11y, RTL ---------------------
	panel.open_panel(_payload())
	await get_tree().process_frame
	var en_snapshot: Dictionary = panel.accessibility_snapshot()
	var en_copy_label: String = panel.copy_button().text
	var en_export_label: String = panel.export_button().text
	var en_columns: Array = panel.export_columns()
	panel.copy_bus_lines()
	var en_copy_status: String = panel.status_text()
	panel.set_export_dir(base.path_join("i18n"))
	panel.export_bus_lines()
	var en_export_status: String = panel.status_text()
	var en_text: String = FileAccess.get_file_as_string(
		base.path_join("i18n").path_join("bus_lines.tsv"))
	i18n_ok = _check(
		en_copy_label == "Copy" and en_export_label == "Export TSV"
			and en_columns == EN_COLUMNS
			and en_text == text_before
			and en_copy_status
				== "Clipboard unavailable; 15 bus line rows recorded."
			and en_export_status
				== "Exported 15 bus line rows to bus_lines.tsv."
			and _check_a11y(panel, "en"),
		"i18n.en_baseline"
	) and i18n_ok
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.open_panel(_payload())
	await get_tree().process_frame
	var de_snapshot: Dictionary = panel.accessibility_snapshot()
	var de_columns: Array = panel.export_columns()
	var de_text: String = panel.export_text()
	panel.copy_bus_lines()
	var de_copy_status: String = panel.status_text()
	panel.export_bus_lines()
	var de_export_status: String = panel.status_text()
	var de_file := FileAccess.get_file_as_string(
		base.path_join("i18n").path_join("bus_lines.tsv"))
	i18n_ok = _check(
		panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren"
			and panel.copy_button().text != en_copy_label
			and panel.export_button().text != en_export_label
			and de_columns != en_columns
			and str(de_columns[COL_TYPE]) == "Typ"
			and str(de_columns[COL_LABEL]) == "Bezeichnung"
			and str(de_columns[COL_STOPS]) == "Haltestellen"
			and str(de_columns[COL_MISSING]) == "Fehlend"
			and de_text != en_text
			and de_text.begins_with("# Buslinien — 5 Linien · 14 Haltestellen\n")
			and de_text.contains("Eigener Linienname nicht verfügbar.")
			and de_text.contains("Ganztagsbetrieb: kein Beginn.")
			and de_text.contains("Linienprüfsumme nicht verfügbar.")
			and not de_text.contains("!base.ui.")
			and de_file == de_text,
		"i18n.de_labels_columns_text"
	) and i18n_ok
	var de_entries: Dictionary = de_snapshot.get("entries", {})
	var en_entries: Dictionary = en_snapshot.get("entries", {})
	var de_copy_entry: Dictionary = de_entries.get("copy", {})
	var de_export_entry: Dictionary = de_entries.get("export", {})
	var en_copy_entry: Dictionary = en_entries.get("copy", {})
	var en_export_entry: Dictionary = en_entries.get("export", {})
	i18n_ok = _check(
		de_copy_status.contains("Zwischenablage")
			and de_copy_status.contains("Buslinien-Zeilen")
			and de_copy_status != en_copy_status
			and de_export_status.contains("exportiert")
			and de_export_status != en_export_status
			and not de_export_status.contains("!base.ui.")
			and str(de_copy_entry.get("name", "")) == "Kopieren"
			and str(de_export_entry.get("name", "")) == "TSV exportieren"
			and str(de_copy_entry.get("description", ""))
				!= str(en_copy_entry.get("description", ""))
			and str(de_export_entry.get("description", ""))
				!= str(en_export_entry.get("description", ""))
			and _check_a11y(panel, "de")
			and de_copy_status.length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement().length() <= A11Y_LIVE_LIMIT,
		"i18n.de_status_a11y"
	) and i18n_ok
	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	for key in EXPORT_KEYS:
		var raw_en: String = str(en_table.raw(key, "en"))
		var raw_de: String = str(de_table.raw(key, "de"))
		i18n_ok = _check(
			not raw_en.is_empty() and not raw_de.is_empty()
				and not raw_en.begins_with("!") and not raw_de.begins_with("!")
				and _placeholders(raw_en) == _placeholders(raw_de),
			"i18n.key_%s" % key
		) and i18n_ok
	for key in [
		"base.ui.bus.editor.copy",
		"base.ui.bus.editor.export",
		"base.ui.bus.editor.export.summary",
		"base.ui.bus.editor.export.column.headway",
		"base.ui.bus.editor.copy_clipboard_unavailable",
		"base.ui.bus.editor.exported",
	]:
		i18n_ok = _check(
			str(en_table.raw(key, "en")) != str(de_table.raw(key, "de")),
			"i18n.differs_%s" % key
		) and i18n_ok
	# Pseudo-expanded bounds and export text.
	i18n.set_locale("en")
	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.bus.editor."):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.open_panel(_payload())
	await get_tree().process_frame
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	panel.copy_bus_lines()
	var pseudo_status: String = panel.status_text()
	panel.export_bus_lines()
	var pseudo_text: String = panel.export_text()
	var pseudo_file := FileAccess.get_file_as_string(
		base.path_join("i18n").path_join("bus_lines.tsv"))
	i18n_ok = _check(
		panel.copy_button().text.contains("«")
			and panel.export_button().text.contains("«")
			and not panel.copy_button().text.contains("!base.ui.")
			and _check_a11y(panel, "pseudo"),
		"i18n.pseudo_labels_a11y"
	) and i18n_ok
	var pseudo_entries: Dictionary = pseudo_snapshot.get("entries", {})
	var pseudo_copy_entry: Dictionary = pseudo_entries.get("copy", {})
	var pseudo_export_entry: Dictionary = pseudo_entries.get("export", {})
	i18n_ok = _check(
		pseudo_status.length() <= A11Y_STATUS_LIMIT
			and panel.last_announcement().length() <= A11Y_LIVE_LIMIT
			and panel.live_region().text.length() <= A11Y_NAME_LIMIT
			and str(pseudo_copy_entry.get("name", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_copy_entry.get("description", "")).length() <= A11Y_DESC_LIMIT
			and str(pseudo_export_entry.get("name", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_export_entry.get("description", "")).length() <= A11Y_DESC_LIMIT
			and not pseudo_status.contains("!base.ui.")
			and not pseudo_text.contains("!base.ui.")
			and pseudo_file == pseudo_text
			and panel.last_copied_text() == pseudo_text
			and panel.export_columns()[COL_MISSING].contains("«"),
		"i18n.pseudo_bounds_export"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.open_panel(_payload())
	await get_tree().process_frame
	var rtl_before: String = panel.export_text()
	panel.layout_direction = Control.LAYOUT_DIRECTION_RTL
	var rtl_visible: bool = panel.actions_visible() and panel.is_layout_rtl()
	panel.layout_direction = Control.LAYOUT_DIRECTION_LTR
	i18n_ok = _check(
		rtl_visible and panel.export_text() == rtl_before,
		"i18n.rtl_preserved"
	) and i18n_ok
	panel.set_export_dir(base.path_join("default"))

	# --- real world wiring: Ctrl+C, pad, photo, read-only -------------------
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	world.i18n.set_override_table({})
	var added_road: Dictionary = world._add_road(180, 125, 200, 125)
	var add_one: Dictionary = world.core.transit_add_line(
		SEED, PackedFloat32Array([182.0, 125.0, 198.0, 125.0]), 40, 600, 2.0
	)
	var add_two: Dictionary = world.core.transit_add_line(
		SEED, PackedFloat32Array([186.0, 125.0, 190.0, 125.0, 198.0, 125.0]),
		40, 600, 2.0
	)
	var named: Dictionary = world.core.transit_update_line_with_schedule(
		SEED, 2, "Riverside Express", 55, 300, 3.25, 360, 1200
	)
	readonly_ok = _check(
		bool(added_road.get("ok", false))
			and bool(add_one.get("ok", false)) and bool(add_two.get("ok", false))
			and bool(named.get("ok", false)),
		"world.fixture"
	) and readonly_ok
	var world_panel = world.bus_line_editor
	readonly_ok = _check(world_panel != null, "world.panel") and readonly_ok
	if world_panel != null:
		world_panel.set_export_dir(base.path_join("world"))
		var save_before_path := base.path_join("world_before.json")
		world.core.world_save(save_before_path)
		var save_bytes_before := FileAccess.get_file_as_string(save_before_path)
		var checks_before := _world_checksums(world.core)
		var balance_before := float(world.core.economy_state().get("balance", 0.0))
		var game_seconds_before := float(world._game_seconds)
		var overlay_before := JSON.stringify(world.bus_overlay.lines())
		readonly_ok = _check(
			world._open_bus_line_editor(),
			"world.open"
		) and readonly_ok
		await get_tree().process_frame
		readonly_ok = _check(
			world_panel.is_open()
				and world_panel.line_count() == 2
				and world_panel.line_ids() == [1, 2]
				and world_panel.actions_visible()
				and world_panel.focused_id() == "line_1",
			"world.open_actions"
		) and readonly_ok
		var world_selected: int = world_panel.selected_line_id()
		var world_field_name: String = world_panel.field_text("name")
		var world_copy_req: int = world_panel.copy_requests()
		world._smoke_press_key(KEY_C, false, false, true)
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1
				and world_panel.last_copied_text() == world_panel.export_text()
				and world_panel.focused_id() == "line_1"
				and world_panel.selected_line_id() == world_selected,
			"world.ctrl_c_copy"
		) and pad_ok
		var world_rows: Array = world_panel.export_rows()
		readonly_ok = _check(
			world_rows.size() == 7
				and not _line_row(world_rows, "1").is_empty()
				and _stop_rows(world_rows, "1").size() == 2
				and str(_line_row(world_rows, "2")[COL_NAME]) == "Riverside Express"
				and str(_line_row(world_rows, "2")[COL_HOURS]) == "06:00-20:00",
			"world.full_model_rows"
		) and readonly_ok
		pad_ok = _check(
			world_panel.focus_copy()
				and world._dispatch_gamepad("ui_right")
				and world_panel.focused_action() == "export"
				and world._dispatch_gamepad("ui_left")
				and world_panel.focused_action() == "copy",
			"world.pad_action_switch"
		) and pad_ok
		world_copy_req = world_panel.copy_requests()
		world._smoke_press_key(KEY_SPACE)
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1
				and world_panel.focused_action() == "copy",
			"world.space_copy"
		) and pad_ok
		world._smoke_press_key(KEY_RIGHT)
		pad_ok = _check(
			world_panel.focused_action() == "export",
			"world.key_right_export"
		) and pad_ok
		var world_export_req: int = world_panel.export_requests()
		var world_target := base.path_join("world").path_join("bus_lines.tsv")
		world._smoke_press_key(KEY_ENTER)
		pad_ok = _check(
			world_panel.export_requests() == world_export_req + 1
				and FileAccess.get_file_as_string(world_target)
					== world_panel.export_text(),
			"world.enter_export"
		) and pad_ok
		world_export_req = world_panel.export_requests()
		world._smoke_press_key(KEY_A)
		pad_ok = _check(
			world_panel.export_requests() == world_export_req + 1,
			"world.key_a_export"
		) and pad_ok
		world._smoke_press_key(KEY_LEFT)
		pad_ok = _check(
			world_panel.focused_action() == "copy",
			"world.key_left_copy"
		) and pad_ok
		world_copy_req = world_panel.copy_requests()
		pad_ok = _check(
			world._dispatch_gamepad("ui_accept")
				and world_panel.copy_requests() == world_copy_req + 1,
			"world.pad_accept_copy"
		) and pad_ok
		readonly_ok = _check(
			world_panel.selected_line_id() == world_selected
				and world_panel.field_text("name") == world_field_name
				and _world_checksums(world.core) == checks_before
				and absf(float(world.core.economy_state().get("balance", 0.0))
					- balance_before) <= 0.01
				and world._game_seconds == game_seconds_before
				and JSON.stringify(world.bus_overlay.lines()) == overlay_before
				and not world.bus_lines_dirty
				and FileAccess.get_file_as_string(save_before_path) == save_bytes_before,
			"world.readonly_checksums_selection_save"
		) and readonly_ok
		world_panel.focus_copy()
		pad_ok = _check(
			world._enter_photo_mode()
				and not world_panel.is_open()
				and not world_panel.is_visible_in_tree()
				and not world_panel.actions_visible(),
			"world.photo_hidden"
		) and pad_ok
		var photo_copy: Dictionary = world_panel.copy_bus_lines()
		var photo_export: Dictionary = world_panel.export_bus_lines(
			base.path_join("photo.tsv"))
		pad_ok = _check(
			str(photo_copy.get("status", "")) == "closed"
				and str(photo_copy.get("text", "x")).is_empty()
				and str(photo_export.get("status", "")) == "closed"
				and not FileAccess.file_exists(base.path_join("photo.tsv")),
			"world.photo_refuses"
		) and pad_ok
		pad_ok = _check(
			world._exit_photo_mode() and world_panel.visible
				and not world_panel.is_open(),
			"world.photo_restored"
		) and pad_ok
		world.bus_edit_button.grab_focus()
		pad_ok = _check(world._open_bus_line_editor(), "world.reopen") and pad_ok
		await get_tree().process_frame
		pad_ok = _check(
			world_panel.actions_visible()
				and world_panel.handle_key(KEY_ESCAPE)
				and not world_panel.is_open()
				and not world_panel.copy_button().is_visible_in_tree()
				and world.get_viewport().gui_get_focus_owner()
					== world.bus_edit_button,
			"world.esc_close_hides_restores_focus"
		) and pad_ok
	world.queue_free()
	await get_tree().process_frame

	# Repeated copy/export remains deterministic and changes no model state.
	panel.open_panel(_payload())
	await get_tree().process_frame
	for _index in 4:
		panel.copy_bus_lines()
		panel.export_bus_lines(target)
	readonly_ok = _check(
		panel.export_text() == text_before
			and FileAccess.get_file_as_string(target) == text_before
			and panel.last_copy_result().get("rows", -1) == 15
			and panel.last_export_result().get("rows", -1) == 15,
		"readonly.repeated_deterministic"
	) and readonly_ok

	panel.queue_free()
	_remove_tree(base)
	_report({
		"copy": copy_ok, "export": export_ok, "full": full_ok,
		"stops": stops_ok, "schedule": schedule_ok, "escape": escape_ok,
		"absent": absent_ok, "empty": empty_ok, "bounds": bounds_ok,
		"focus": focus_ok, "pad": pad_ok, "i18n": i18n_ok,
		"readonly": readonly_ok,
	})


func _report(flags: Dictionary) -> void:
	if _failures.is_empty():
		print(
			"BUS_LINE_EXPORT status=ok checks=%d copy=%d export=%d full=%d stops=%d schedule=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks,
				_flag(flags["copy"]),
				_flag(flags["export"]),
				_flag(flags["full"]),
				_flag(flags["stops"]),
				_flag(flags["schedule"]),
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
		print("BUS_LINE_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("BUS_LINE_EXPORT_FAIL %s" % failure)
	print(
		"BUS_LINE_EXPORT status=failed checks=%d copy=%d export=%d full=%d stops=%d schedule=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
		% [
			_checks,
			_flag(flags["copy"]),
			_flag(flags["export"]),
			_flag(flags["full"]),
			_flag(flags["stops"]),
			_flag(flags["schedule"]),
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
	print("BUS_LINE_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0
