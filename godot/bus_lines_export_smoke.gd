extends Node

## Headless contract for the bus lines overview Copy / Export TSV actions in
## `godot/bus_lines.gd` (docs/56, docs/57, docs/102).
##
## Covers the full modeled line list in deterministic ascending-id order
## independent of payload order, scroll, and the 64-row display cap; the
## localized 14-column TSV schema; route length, trips/day, and daily capacity
## derivations; aggregate ridership plus an explicit per-line missing reason;
## TSV escaping for tabs, newlines, quotes, and backslashes; `—` with localized
## missing reasons; clipboard seam and honest headless fallback; atomic
## overwrite/directory/default exports; row/byte caps and IO refusals; empty,
## unavailable, hidden, and closed refusals; focus/pad/keyboard/click
## activation; EN/DE/pseudo-bounded a11y; and an unchanged read-only model.
##
## Run with `--headless`; prints exactly:
##
##   BUS_LINES_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1

const BusLines = preload("res://bus_lines.gd")
const WorldI18n = preload("res://world_i18n.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_STATUS_LIMIT := 160
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const COL_ID := 0
const COL_NAME := 1
const COL_LABEL := 2
const COL_COLOR := 3
const COL_STOPS := 4
const COL_LENGTH := 5
const COL_CAPACITY := 6
const COL_HEADWAY := 7
const COL_TRIPS := 8
const COL_DAILY := 9
const COL_FARE := 10
const COL_RIDERS := 11
const COL_CHECKSUM := 12
const COL_MISSING := 13
const COL_COUNT := 14
const EN_COLUMNS := [
	"Line ID", "Name", "Label", "Colour", "Stops", "Route length (m)",
	"Vehicle capacity", "Headway (s)", "Trips/day", "Daily capacity", "Fare",
	"Ridership", "Checksum", "Missing",
]
const EXPORT_KEYS := [
	"base.ui.bus.lines.title",
	"base.ui.bus.lines.subtitle",
	"base.ui.bus.lines.empty",
	"base.ui.bus.lines.row",
	"base.ui.bus.lines.overflow",
	"base.ui.bus.lines.summary",
	"base.ui.bus.lines.hint",
	"base.ui.bus.lines.close",
	"base.ui.bus.lines.close_desc",
	"base.ui.bus.lines.copy",
	"base.ui.bus.lines.copy_desc",
	"base.ui.bus.lines.export",
	"base.ui.bus.lines.export_desc",
	"base.ui.bus.lines.copied",
	"base.ui.bus.lines.copy_clipboard_unavailable",
	"base.ui.bus.lines.copy_empty",
	"base.ui.bus.lines.copy_unavailable",
	"base.ui.bus.lines.copy_closed",
	"base.ui.bus.lines.copy_hidden",
	"base.ui.bus.lines.exported",
	"base.ui.bus.lines.export_empty",
	"base.ui.bus.lines.export_unavailable",
	"base.ui.bus.lines.export_closed",
	"base.ui.bus.lines.export_hidden",
	"base.ui.bus.lines.export_too_large_rows",
	"base.ui.bus.lines.export_too_large_bytes",
	"base.ui.bus.lines.export_failed",
	"base.ui.bus.lines.export.summary",
	"base.ui.bus.lines.export.column.line_id",
	"base.ui.bus.lines.export.column.name",
	"base.ui.bus.lines.export.column.label",
	"base.ui.bus.lines.export.column.color",
	"base.ui.bus.lines.export.column.stops",
	"base.ui.bus.lines.export.column.route_length",
	"base.ui.bus.lines.export.column.capacity",
	"base.ui.bus.lines.export.column.headway",
	"base.ui.bus.lines.export.column.trips_per_day",
	"base.ui.bus.lines.export.column.daily_capacity",
	"base.ui.bus.lines.export.column.fare",
	"base.ui.bus.lines.export.column.ridership",
	"base.ui.bus.lines.export.column.checksum",
	"base.ui.bus.lines.export.column.missing",
	"base.ui.bus.lines.export.missing.id",
	"base.ui.bus.lines.export.missing.name",
	"base.ui.bus.lines.export.missing.label",
	"base.ui.bus.lines.export.missing.color",
	"base.ui.bus.lines.export.missing.stops",
	"base.ui.bus.lines.export.missing.route_length",
	"base.ui.bus.lines.export.missing.capacity",
	"base.ui.bus.lines.export.missing.headway",
	"base.ui.bus.lines.export.missing.service_window",
	"base.ui.bus.lines.export.missing.trips_per_day",
	"base.ui.bus.lines.export.missing.daily_capacity",
	"base.ui.bus.lines.export.missing.fare",
	"base.ui.bus.lines.export.missing.ridership",
	"base.ui.bus.lines.export.missing.checksum",
	"base.ui.bus.lines.opened",
	"base.ui.bus.lines.closed",
	"base.ui.bus.lines.a11y_title",
	"base.ui.bus.lines.a11y_description",
	"base.ui.bus.lines.a11y_live",
	"base.ui.bus.lines.a11y_status",
	"base.ui.bus.lines.a11y_hint",
	"base.ui.bus.lines.a11y_empty",
	"base.ui.bus.lines.a11y_overflow",
	"base.ui.bus.lines.a11y_overflow_idle",
]

var _checks := 0
var _failures: PackedStringArray = []
var _overlay


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _line(id: int, stops: PackedInt32Array, overrides: Dictionary = {}) -> Dictionary:
	var entry := {
		"id": id,
		"name": "Line %d" % id,
		"label": "Line %d" % id,
		"stops": stops,
		"capacity": 40,
		"headway_s": 600,
		"fare": 2.0,
		"service_start_min": -1,
		"service_end_min": -1,
		"service_window_min": 1440,
		"service_window_s": 86400,
		"service_hours": "24h",
		"checksum": "c%03d" % id,
	}
	for key in overrides.keys():
		if overrides[key] == null:
			entry.erase(key)
		else:
			entry[key] = overrides[key]
	return entry


func _payload(reversed := false) -> Dictionary:
	var lines: Array = [
		_line(30, PackedInt32Array([10, 20, 30, 40]), {
			"name": "Zeta \"Tab\"\tLine\nHalt\\Back",
			"label": "Zeta \"Tab\"\tLine\nHalt\\Back",
			"capacity": 60, "headway_s": 300, "fare": 3.25,
			"service_start_min": 360, "service_end_min": 1200,
			"service_window_min": 840, "service_window_s": 50400,
			"service_hours": "06:00-20:00", "checksum": "c030", "riders": 12,
		}),
		_line(12, PackedInt32Array([-10, 40, 50, 60, 70, 80]), {
			"name": null, "label": "Line 12",
		}),
		_line(7, PackedInt32Array([100, 200, 300, 400]), {
			"name": "Alpha Loop", "label": "Alpha Loop",
			"capacity": 55, "headway_s": 420, "fare": 1.5,
			"service_start_min": 330, "service_end_min": 1380,
			"service_window_min": 1050, "service_window_s": 63000,
			"service_hours": "05:30-23:00", "checksum": "c007",
		}),
		_line(3, PackedInt32Array([10, 20, 30, 20, 30, 50]), {
			"name": null, "label": null, "capacity": null, "headway_s": null,
			"fare": null, "service_start_min": null, "service_end_min": null,
			"service_window_min": null, "service_window_s": null,
			"service_hours": null, "checksum": null,
		}),
		_line(5, PackedInt32Array([0, 0, 3, 4]), {
			"capacity": 0, "headway_s": 0, "fare": -1.0,
			"service_window_s": 0, "checksum": "",
		}),
	]
	if reversed:
		lines.reverse()
	return {
		"ok": true, "open": true, "seed": SEED, "count": lines.size(),
		"lines": lines, "checksum": "feedface",
	}


func _cap_payload(count: int, reversed := false) -> Dictionary:
	var lines: Array = []
	for index in count:
		var id := index + 1
		lines.append(_line(id, PackedInt32Array([id, 0, id + 1, 0])))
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


func _unavailable_payload() -> Dictionary:
	return {"ok": false, "error_code": "seed_mismatch"}


func _row(rows: Array, id: String) -> Array:
	for row in rows:
		var cells: Array = row
		if str(cells[COL_ID]) == id:
			return cells
	return []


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


func _check_a11y(overlay, locale: String) -> bool:
	var snapshot: Dictionary = overlay.accessibility_snapshot()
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
		if name_text.length() > A11Y_NAME_LIMIT or desc.length() > A11Y_NAME_LIMIT:
			ok = false
			_failures.append("a11y.%s.%s.length" % [locale, key])
		if _pseudo_length(name_text) > A11Y_NAME_LIMIT \
				or _pseudo_length(desc) > A11Y_NAME_LIMIT:
			ok = false
			_failures.append("a11y.%s.%s.pseudo" % [locale, key])
	if str(snapshot.get("live", "")) != "polite":
		ok = false
		_failures.append("a11y.%s.live" % locale)
	_checks += 1
	return ok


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
	_overlay = BusLines.new()
	_overlay.name = "BusLinesOverviewExport"
	add_child(_overlay)
	_overlay.configure(null, SEED, i18n)
	await get_tree().process_frame
	var base := OS.get_user_data_dir().path_join("bus_lines_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	_overlay.set_export_dir(base.path_join("default"))
	_overlay.set_transit_state({"ok": true, "riders": 42})

	# --- defaults and closed refusal ---------------------------------------
	full_ok = _check(
		not _overlay.overview_open() and not _overlay.overview_visible()
			and _overlay.overview_action_ids().is_empty()
			and not _overlay.uses_tween() and _overlay.open_instant(),
		"ui.defaults_hidden_instant"
	) and full_ok
	export_ok = _check(
		_overlay.export_filename() == "bus_lines_overview.tsv"
			and _overlay.export_path()
				== base.path_join("default").path_join("bus_lines_overview.tsv")
			and _overlay.export_limits().get("rows", -1) == 1024
			and _overlay.export_limits().get("bytes", -1) == 1048576,
		"export.path_and_default_bounds"
	) and export_ok
	var closed_copy: Dictionary = _overlay.copy_bus_lines()
	var closed_export: Dictionary = _overlay.export_bus_lines(base.path_join("closed.tsv"))
	empty_ok = _check(
		not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "closed"
			and str(closed_copy.get("reason", "")) == "closed"
			and str(closed_copy.get("text", "x")).is_empty()
			and not bool(closed_export.get("ok", true))
			and str(closed_export.get("status", "")) == "closed"
			and str(closed_export.get("error", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and _overlay.overview_status_text()
				== "Bus lines overview closed; nothing to export."
			and _overlay.overview_last_announcement_kind() == "export"
			and not FileAccess.file_exists(base.path_join("closed.tsv")),
		"empty.closed_refusal"
	) and empty_ok

	# --- full model: order, schema, derived fields ---------------------------
	_overlay.refresh_committed(_payload())
	_overlay.open_overview()
	await get_tree().process_frame
	full_ok = _check(
		_overlay.overview_open() and _overlay.overview_visible()
			and _overlay.overview_action_ids() == ["sort", "copy", "export", "close"]
			and _overlay.overview_focused_id() == "copy"
			and _overlay.overview_action_text("copy") == "Copy"
			and _overlay.overview_action_text("export") == "Export TSV",
		"full.open_actions_ring"
	) and full_ok
	var text_before: String = _overlay.export_text()
	full_ok = _check(_overlay.export_columns() == EN_COLUMNS, "full.en_columns") and full_ok
	var rows: Array = _overlay.export_rows()
	full_ok = _check(rows.size() == 5, "full.row_count") and full_ok
	var ids: Array = []
	for row in rows:
		var cells: Array = row
		ids.append(str(cells[COL_ID]))
	full_ok = _check(ids == ["3", "5", "7", "12", "30"], "full.id_order") and full_ok
	for row in rows:
		full_ok = _check((row as Array).size() == COL_COUNT, "full.row_width") and full_ok
	var row30 := _row(rows, "30")
	full_ok = _check(
		row30.size() == COL_COUNT
			and str(row30[COL_NAME]) == "Zeta \"Tab\"\tLine\nHalt\\Back"
			and str(row30[COL_LABEL]) == "Zeta \"Tab\"\tLine\nHalt\\Back"
			and str(row30[COL_COLOR]).begins_with("#")
			and str(row30[COL_STOPS]) == "2"
			and str(row30[COL_LENGTH]) == "28.3"
			and str(row30[COL_CAPACITY]) == "60"
			and str(row30[COL_HEADWAY]) == "300"
			and str(row30[COL_TRIPS]) == "168"
			and str(row30[COL_DAILY]) == "10,080"
			and str(row30[COL_FARE]) == "3.25"
			and str(row30[COL_RIDERS]) == "12"
			and str(row30[COL_CHECKSUM]) == "c030"
			and str(row30[COL_MISSING]) == "—",
		"full.line30_fields"
	) and full_ok
	var row12 := _row(rows, "12")
	full_ok = _check(
		str(row12[COL_LABEL]) == "Line 12"
			and str(row12[COL_STOPS]) == "3"
			and str(row12[COL_TRIPS]) == "144"
			and str(row12[COL_DAILY]) == "5,760",
		"full.line12_derived"
	) and full_ok
	var row3 := _row(rows, "3")
	full_ok = _check(str(row3[COL_LENGTH]) == "50.0", "full.line3_length") and full_ok
	var row5 := _row(rows, "5")
	full_ok = _check(str(row5[COL_LENGTH]) == "5.0", "full.line5_length") and full_ok
	# Scroll and payload order never change the exported bytes.
	_overlay._overview_scroll.scroll_vertical = 40
	full_ok = _check(
		_overlay.export_text() == text_before and _overlay.export_rows() == rows,
		"full.scroll_independent"
	) and full_ok
	_overlay.refresh_committed(_payload(true))
	full_ok = _check(
		_overlay.export_text() == text_before
			and not _row(_overlay.export_rows(), "30").is_empty(),
		"full.payload_order_independent"
	) and full_ok
	# Beyond the 64-row display cap every modeled line still exports.
	_overlay.refresh_committed(_cap_payload(70))
	var cap_text: String = _overlay.export_text()
	full_ok = _check(
		_overlay.overview_row_count() == 64
			and _overlay.export_rows().size() == 70
			and not _row(_overlay.export_rows(), "70").is_empty()
			and _overlay.overview_overflow_text() != ""
			and cap_text == _overlay.export_text(),
		"full.beyond_display_cap"
	) and full_ok
	_overlay.refresh_committed(_cap_payload(70, true))
	full_ok = _check(
		_overlay.export_rows().size() == 70
			and _overlay.export_text() == cap_text
			and not _row(_overlay.export_rows(), "1").is_empty(),
		"full.cap_payload_order_independent"
	) and full_ok
	_overlay.refresh_committed(_payload())

	# --- escaping ----------------------------------------------------------
	var escaped_name := "\"Zeta \"\"Tab\"\"\tLine\nHalt\\\\Back\""
	escape_ok = _check(
		_overlay.tsv_escape("plain") == "plain"
			and _overlay.tsv_escape("a\tb") == "\"a\tb\""
			and _overlay.tsv_escape("a\"b") == "\"a\"\"b\""
			and _overlay.tsv_escape("a\nb") == "\"a\nb\""
			and _overlay.tsv_escape("a\rb") == "\"a\rb\""
			and _overlay.tsv_escape("a\\b") == "\"a\\\\b\""
			and text_before.contains(escaped_name)
			and not text_before.contains("\r")
			and text_before.ends_with("\n")
			and text_before.begins_with(
				"# Bus lines overview — 5 lines · 12 stops · 42 riders\n"
				+ "\t".join(EN_COLUMNS) + "\n"
			)
			and text_before == _overlay.export_text(),
		"escape.helper_and_text"
	) and escape_ok

	# --- absent/invalid fields: dash plus localized reasons -----------------
	var absent_row3 := _row(_overlay.export_rows(), "3")
	absent_ok = _check(
		str(absent_row3[COL_NAME]) == "—"
			and str(absent_row3[COL_LABEL]) == "—"
			and str(absent_row3[COL_CAPACITY]) == "—"
			and str(absent_row3[COL_HEADWAY]) == "—"
			and str(absent_row3[COL_TRIPS]) == "—"
			and str(absent_row3[COL_DAILY]) == "—"
			and str(absent_row3[COL_FARE]) == "—"
			and str(absent_row3[COL_RIDERS]) == "—"
			and str(absent_row3[COL_CHECKSUM]) == "—"
			and str(absent_row3[COL_MISSING]).contains("Custom line name unavailable.")
			and str(absent_row3[COL_MISSING]).contains("Line label unavailable.")
			and str(absent_row3[COL_MISSING]).contains("Vehicle capacity unavailable.")
			and str(absent_row3[COL_MISSING]).contains("Headway unavailable.")
			and str(absent_row3[COL_MISSING]).contains("Fare unavailable.")
			and str(absent_row3[COL_MISSING]).contains("Line checksum unavailable.")
			and str(absent_row3[COL_MISSING]).contains(
				"Per-line ridership not modeled; see the summary total."
			)
			and not str(absent_row3[COL_MISSING]).contains("!base.ui."),
		"absent.line_fields"
	) and absent_ok
	var absent_row5 := _row(_overlay.export_rows(), "5")
	absent_ok = _check(
		str(absent_row5[COL_CAPACITY]) == "—"
			and str(absent_row5[COL_HEADWAY]) == "—"
			and str(absent_row5[COL_FARE]) == "—"
			and str(absent_row5[COL_CHECKSUM]) == "—"
			and str(absent_row5[COL_MISSING]).contains("Service window unavailable.")
			and str(absent_row5[COL_MISSING]).contains("Vehicle capacity unavailable."),
		"absent.invalid_values"
	) and absent_ok

	# --- copy: clipboard seam and honest headless fallback ------------------
	var captured := {"text": ""}
	_overlay.set_clipboard_writer(func(text: String) -> bool:
		captured["text"] = text
		return true
	)
	var copy_req: int = _overlay.copy_requests()
	var copy_result: Dictionary = _overlay.copy_bus_lines()
	copy_ok = _check(
		_overlay.copy_requests() == copy_req + 1
			and bool(copy_result.get("ok", false))
			and str(copy_result.get("status", "")) == "copied"
			and bool(copy_result.get("clipboard", false))
			and bool(copy_result.get("written", false))
			and int(copy_result.get("rows", -1)) == 5
			and str(copy_result.get("text", "x")) == text_before
			and str(captured.get("text", "")) == text_before
			and _overlay.last_copied_text() == text_before
			and _overlay.overview_status_text() == "Copied 5 bus line rows."
			and _overlay.overview_last_announcement_kind() == "copy",
		"copy.seam_writes_exact_text"
	) and copy_ok
	_overlay.set_clipboard_writer(Callable())
	var headless_copy: Dictionary = _overlay.copy_bus_lines()
	copy_ok = _check(
		bool(headless_copy.get("ok", false))
			and str(headless_copy.get("status", "")) == "unavailable"
			and str(headless_copy.get("reason", "")) == "headless"
			and not bool(headless_copy.get("written", true))
			and str(headless_copy.get("text", "")) == text_before
			and DisplayServer.get_name() == "headless",
		"copy.headless_records_text"
	) and copy_ok
	var status_before: String = _overlay.overview_status_text()
	copy_ok = _check(
		status_before
			== "Clipboard unavailable; 5 bus line rows recorded."
			and _overlay.overview_last_announcement() == status_before
			and status_before.length() <= A11Y_STATUS_LIMIT
			and _overlay.overview_live_region().text.length() <= A11Y_NAME_LIMIT,
		"copy.status_and_live_bounds"
	) and copy_ok

	# --- export: atomic write, overwrite, directory, default ----------------
	var target := base.path_join("explicit.tsv")
	var export_req: int = _overlay.export_requests()
	var exported: Dictionary = _overlay.export_bus_lines(target)
	export_ok = _check(
		_overlay.export_requests() == export_req + 1
			and bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == 5
			and int(exported.get("bytes", -1)) == text_before.to_utf8_buffer().size()
			and str(exported.get("path", "")) == ProjectSettings.globalize_path(target)
			and str(exported.get("file", "")) == target
			and str(exported.get("text", "")) == text_before
			and _overlay.last_exported_text() == text_before
			and _overlay.last_export_path() == ProjectSettings.globalize_path(target)
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp"),
		"export.result_atomic"
	) and export_ok
	export_ok = _check(
		_overlay.overview_status_text()
			== "Exported 5 bus line rows to explicit.tsv."
			and _overlay.overview_last_announcement_kind() == "export",
		"export.file_status"
	) and export_ok
	var sentinel := FileAccess.open(target, FileAccess.WRITE)
	if sentinel != null:
		sentinel.store_string("SENTINEL\n")
		sentinel.close()
	var overwritten: Dictionary = _overlay.export_bus_lines(target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp"),
		"export.overwrite_atomic"
	) and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = _overlay.export_bus_lines(dir_target)
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", ""))
				== dir_target.path_join("bus_lines_overview.tsv")
			and FileAccess.file_exists(dir_target.path_join("bus_lines_overview.tsv")),
		"export.directory_target"
	) and export_ok
	var default_result: Dictionary = _overlay.export_bus_lines()
	export_ok = _check(
		bool(default_result.get("ok", false))
			and str(default_result.get("file", ""))
				== base.path_join("default").path_join("bus_lines_overview.tsv")
			and FileAccess.get_file_as_string(
				base.path_join("default").path_join("bus_lines_overview.tsv")
			) == text_before,
		"export.default_path"
	) and export_ok

	# --- bounds, shipped caps, IO failure -----------------------------------
	_overlay.set_export_bounds(2, 0)
	var too_many: Dictionary = _overlay.export_bus_lines(base.path_join("too_many.tsv"))
	bounds_ok = _check(
		not bool(too_many.get("ok", true))
			and str(too_many.get("status", "")) == "too_large"
			and str(too_many.get("error", "")) == "too_many_rows"
			and not bool(too_many.get("written", true))
			and not FileAccess.file_exists(base.path_join("too_many.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"bounds.rows"
	) and bounds_ok
	_overlay.set_export_bounds(0, 20)
	var too_big: Dictionary = _overlay.export_bus_lines(base.path_join("too_big.tsv"))
	bounds_ok = _check(
		str(too_big.get("status", "")) == "too_large"
			and str(too_big.get("error", "")) == "too_many_bytes"
			and not FileAccess.file_exists(base.path_join("too_big.tsv"))
			and not FileAccess.file_exists(base.path_join("too_big.tsv.tmp")),
		"bounds.bytes"
	) and bounds_ok
	_overlay.set_export_bounds(0, 0)
	bounds_ok = _check(
		_overlay.export_limits().get("rows", -1) == 1024
			and _overlay.export_limits().get("bytes", -1) == 1048576,
		"bounds.restore_defaults"
	) and bounds_ok
	_overlay.refresh_committed(_cap_payload(1030))
	var over_cap: Dictionary = _overlay.export_bus_lines(base.path_join("over_cap.tsv"))
	bounds_ok = _check(
		_overlay.export_rows().size() == 1030
			and not bool(over_cap.get("ok", true))
			and str(over_cap.get("status", "")) == "too_large"
			and str(over_cap.get("error", "")) == "too_many_rows"
			and not FileAccess.file_exists(base.path_join("over_cap.tsv")),
		"bounds.default_row_cap"
	) and bounds_ok
	_overlay.refresh_committed(_payload())
	var blocked_parent := base.path_join("blocked_parent")
	var blocker := FileAccess.open(blocked_parent, FileAccess.WRITE)
	if blocker != null:
		blocker.store_string("not a directory")
		blocker.close()
	var failure_target := blocked_parent.path_join("bus_lines_overview.tsv")
	var failed: Dictionary = _overlay.export_bus_lines(failure_target)
	bounds_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and _overlay.overview_status_text().begins_with("Export failed:")
			and not FileAccess.file_exists(failure_target)
			and not FileAccess.file_exists(failure_target + ".tmp")
			and FileAccess.get_file_as_string(target) == text_before,
		"bounds.io_failure"
	) and bounds_ok

	# --- empty / unavailable / hidden / closed refusals --------------------
	_overlay.refresh_committed(_empty_payload())
	var empty_copy: Dictionary = _overlay.copy_bus_lines()
	var empty_export: Dictionary = _overlay.export_bus_lines(base.path_join("empty.tsv"))
	empty_ok = _check(
		not _overlay.overview_action_ids().has("copy")
			and not _overlay.overview_action_ids().has("export")
			and _overlay.overview_action_disabled("copy")
			and _overlay.overview_action_disabled("export")
			and not bool(empty_copy.get("ok", true))
			and str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and str(empty_copy.get("text", "x")).is_empty()
			and not bool(empty_export.get("ok", true))
			and str(empty_export.get("status", "")) == "empty"
			and str(empty_export.get("error", "")) == "empty"
			and _overlay.overview_status_text() == "No bus lines to export."
			and not FileAccess.file_exists(base.path_join("empty.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"refuse.empty"
	) and empty_ok
	_overlay.refresh_committed(_unavailable_payload())
	var unavailable_copy: Dictionary = _overlay.copy_bus_lines()
	var unavailable_export: Dictionary = _overlay.export_bus_lines(
		base.path_join("unavailable.tsv"))
	empty_ok = _check(
		not bool(unavailable_copy.get("ok", true))
			and str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_copy.get("reason", "")) == "unavailable"
			and not bool(unavailable_export.get("ok", true))
			and str(unavailable_export.get("status", "")) == "unavailable"
			and str(unavailable_export.get("error", "")) == "unavailable"
			and _overlay.overview_status_text()
				== "Bus line data unavailable; nothing to export."
			and not FileAccess.file_exists(base.path_join("unavailable.tsv"))
			and FileAccess.get_file_as_string(target) == text_before,
		"refuse.unavailable"
	) and empty_ok
	_overlay.refresh_committed(_payload())
	_overlay.visible = false
	var hidden_copy: Dictionary = _overlay.copy_bus_lines()
	var hidden_export: Dictionary = _overlay.export_bus_lines(base.path_join("hidden.tsv"))
	empty_ok = _check(
		str(hidden_copy.get("status", "")) == "hidden"
			and str(hidden_export.get("status", "")) == "hidden"
			and not FileAccess.file_exists(base.path_join("hidden.tsv")),
		"refuse.hidden"
	) and empty_ok
	_overlay.visible = true
	_overlay.close_overview()
	var closed_store_copy: Dictionary = _overlay.copy_bus_lines()
	empty_ok = _check(
		str(closed_store_copy.get("status", "")) == "closed"
			and not bool(closed_store_copy.get("ok", true)),
		"refuse.closed"
	) and empty_ok
	_overlay.open_overview()

	# --- focus / pad / keyboard / click ------------------------------------
	focus_ok = _check(
		_overlay.focus_overview_action("copy")
			and _overlay.overview_focused_id() == "copy",
		"focus.copy"
	) and focus_ok
	pad_ok = _check(
		_overlay.handle_pad("ui_right") and _overlay.overview_focused_id() == "export"
			and _overlay.handle_pad("ui_left") and _overlay.overview_focused_id() == "copy",
		"pad.action_left_right"
	) and pad_ok
	pad_ok = _check(
		_overlay.handle_key(KEY_RIGHT) and _overlay.overview_focused_id() == "export"
			and _overlay.handle_key(KEY_LEFT) and _overlay.overview_focused_id() == "copy",
		"key.action_left_right"
	) and pad_ok
	copy_req = _overlay.copy_requests()
	pad_ok = _check(
		_overlay.handle_key(KEY_ENTER) and _overlay.copy_requests() == copy_req + 1,
		"key.enter_copy"
	) and pad_ok
	copy_req = _overlay.copy_requests()
	pad_ok = _check(
		_overlay.handle_key(KEY_SPACE) and _overlay.copy_requests() == copy_req + 1,
		"key.space_copy"
	) and pad_ok
	copy_req = _overlay.copy_requests()
	pad_ok = _check(
		_overlay.handle_key(KEY_A) and _overlay.copy_requests() == copy_req + 1,
		"key.a_copy"
	) and pad_ok
	copy_req = _overlay.copy_requests()
	_overlay._overview_copy_button.pressed.emit()
	pad_ok = _check(_overlay.copy_requests() == copy_req + 1, "click.copy") and pad_ok
	_overlay.set_export_dir(base.path_join("focus"))
	pad_ok = _check(
		_overlay.handle_pad("ui_right") and _overlay.overview_focused_id() == "export",
		"pad.focus_export"
	) and pad_ok
	var export_req_focus: int = _overlay.export_requests()
	pad_ok = _check(
		_overlay.handle_pad("ui_accept")
			and _overlay.export_requests() == export_req_focus + 1
			and FileAccess.file_exists(
				base.path_join("focus").path_join("bus_lines_overview.tsv")),
		"pad.accept_export"
	) and pad_ok
	pad_ok = _check(
		_overlay.handle_key(KEY_LEFT) and _overlay.overview_focused_id() == "copy"
			and _overlay.handle_key(KEY_DOWN)
			and _overlay.overview_focused_id() == "export"
			and _overlay.handle_key(KEY_UP)
			and _overlay.overview_focused_id() == "copy",
		"key.ring_wrap"
	) and pad_ok
	copy_req = _overlay.copy_requests()
	focus_ok = _check(
		_overlay.handle_key(KEY_C, false, true)
			and _overlay.copy_requests() == copy_req + 1
			and _overlay.overview_focused_id() == "copy",
		"key.ctrl_c"
	) and focus_ok
	focus_ok = _check(
		_overlay._overview_copy_button.focus_mode == Control.FOCUS_ALL
			and _overlay._overview_export_button.focus_mode == Control.FOCUS_ALL
			and not _overlay._overview_copy_button.focus_neighbor_left.is_empty()
			and not _overlay._overview_copy_button.focus_neighbor_right.is_empty()
			and not _overlay._overview_copy_button.focus_neighbor_top.is_empty()
			and not _overlay._overview_copy_button.focus_neighbor_bottom.is_empty()
			and not _overlay._overview_export_button.focus_neighbor_left.is_empty()
			and not _overlay._overview_export_button.focus_neighbor_right.is_empty()
			and not _overlay._overview_export_button.focus_neighbor_top.is_empty()
			and not _overlay._overview_export_button.focus_neighbor_bottom.is_empty()
			and _overlay._overview_copy_button.has_theme_stylebox_override("focus")
			and _overlay._overview_export_button.has_theme_stylebox_override("focus"),
		"focus.neighbors_and_ring"
	) and focus_ok
	pad_ok = _check(
		_overlay.handle_pad("ui_cancel") and not _overlay.overview_open()
			and not _overlay.overview_visible(),
		"pad.cancel_closes"
	) and pad_ok
	focus_ok = _check(
		_overlay.handle_key(KEY_ESCAPE) == false and _overlay.open_overview(),
		"focus.reopen"
	) and focus_ok

	# --- EN/DE/pseudo labels, columns, status, a11y, RTL --------------------
	var en_snapshot: Dictionary = _overlay.accessibility_snapshot()
	var en_copy_label: String = _overlay.overview_action_text("copy")
	var en_export_label: String = _overlay.overview_action_text("export")
	var en_columns: Array = _overlay.export_columns()
	i18n.set_locale("de")
	_overlay.configure(null, SEED, i18n)
	_overlay.refresh_committed(_payload())
	await get_tree().process_frame
	var de_snapshot: Dictionary = _overlay.accessibility_snapshot()
	var de_columns: Array = _overlay.export_columns()
	var de_text: String = _overlay.export_text()
	i18n_ok = _check(
		_overlay.overview_action_text("copy") == "Kopieren"
			and _overlay.overview_action_text("export") == "TSV exportieren"
			and _overlay.overview_action_text("copy") != en_copy_label
			and _overlay.overview_action_text("export") != en_export_label
			and de_columns != en_columns
			and str(de_columns[COL_ID]) == "Linien-ID"
			and str(de_columns[COL_STOPS]) == "Haltestellen"
			and str(de_columns[COL_MISSING]) == "Fehlend"
			and de_text != text_before
			and de_text.begins_with(
				"# Buslinien-Übersicht — 5 Linien · 12 Haltestellen · 42 Fahrgäste\n"
			)
			and de_text.contains("Eigener Linienname nicht verfügbar.")
			and de_text.contains("Fahrgäste pro Linie nicht modelliert; siehe Summe.")
			and not de_text.contains("!base.ui.")
			and _check_a11y(_overlay, "de"),
		"i18n.de_labels_columns_text"
	) and i18n_ok
	var de_copy_status := ""
	var de_export_status := ""
	_overlay.copy_bus_lines()
	de_copy_status = _overlay.overview_status_text()
	_overlay.export_bus_lines()
	de_export_status = _overlay.overview_status_text()
	i18n_ok = _check(
		de_copy_status.contains("Zwischenablage")
			and de_export_status.contains("exportiert")
			and not de_export_status.contains("!base.ui."),
		"i18n.de_status"
	) and i18n_ok
	var en_entries: Dictionary = en_snapshot.get("entries", {})
	var de_entries: Dictionary = de_snapshot.get("entries", {})
	i18n_ok = _check(
		str((de_entries.get("copy", {}) as Dictionary).get("name", "")) == "Kopieren"
			and str((de_entries.get("export", {}) as Dictionary).get("name", ""))
				== "TSV exportieren"
			and str((de_entries.get("copy", {}) as Dictionary).get("description", ""))
				!= str((en_entries.get("copy", {}) as Dictionary).get("description", "")),
		"i18n.de_a11y"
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
		"base.ui.bus.lines.copy",
		"base.ui.bus.lines.export",
		"base.ui.bus.lines.summary",
		"base.ui.bus.lines.export.column.headway",
		"base.ui.bus.lines.copy_clipboard_unavailable",
		"base.ui.bus.lines.exported",
	]:
		i18n_ok = _check(
			str(en_table.raw(key, "en")) != str(de_table.raw(key, "de")),
			"i18n.differs_%s" % key
		) and i18n_ok
	# Pseudo-expanded bounds.
	i18n.set_locale("en")
	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.bus.lines."):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	i18n.set_override_table(pseudo_table)
	_overlay.configure(null, SEED, i18n)
	_overlay.open_overview()
	await get_tree().process_frame
	var pseudo_snapshot: Dictionary = _overlay.accessibility_snapshot()
	_overlay.copy_bus_lines()
	var pseudo_status: String = _overlay.overview_status_text()
	_overlay.export_bus_lines()
	var pseudo_text: String = _overlay.export_text()
	i18n_ok = _check(
		_overlay.overview_action_text("copy").contains("«")
			and _overlay.overview_action_text("export").contains("«")
			and not _overlay.overview_action_text("copy").contains("!base.ui.")
			and _check_a11y(_overlay, "pseudo"),
		"i18n.pseudo_labels_a11y"
	) and i18n_ok
	var pseudo_entries: Dictionary = pseudo_snapshot.get("entries", {})
	i18n_ok = _check(
		pseudo_status.length() <= A11Y_STATUS_LIMIT
			and _overlay.overview_last_announcement().length() <= A11Y_NAME_LIMIT
			and _overlay.overview_live_region().text.length() <= A11Y_NAME_LIMIT
			and str((pseudo_entries.get("copy", {}) as Dictionary).get("name", "")).length()
				<= A11Y_NAME_LIMIT
			and str((pseudo_entries.get("export", {}) as Dictionary).get("description", "")).length()
				<= A11Y_NAME_LIMIT
			and not pseudo_status.contains("!base.ui.")
			and not pseudo_text.contains("!base.ui."),
		"i18n.pseudo_bounds_export"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	_overlay.configure(null, SEED, i18n)
	_overlay.refresh_committed(_payload())
	await get_tree().process_frame
	var rtl_before: String = _overlay.export_text()
	_overlay._overview_panel.layout_direction = Control.LAYOUT_DIRECTION_RTL
	var rtl_visible: bool = _overlay.overview_visible() \
		and _overlay._overview_panel.is_layout_rtl()
	_overlay._overview_panel.layout_direction = Control.LAYOUT_DIRECTION_LTR
	i18n_ok = _check(
		rtl_visible and _overlay.export_text() == rtl_before,
		"i18n.rtl_preserved"
	) and i18n_ok
	_overlay.set_export_dir(base.path_join("default"))

	# --- read-only model and deterministic repeats -------------------------
	_overlay.refresh_committed(_payload())
	var lines_before := JSON.stringify(_overlay.lines())
	var state_before := JSON.stringify(_overlay.state())
	var payload_before := JSON.stringify(_overlay._last_committed_payload)
	for _index in 3:
		_overlay.copy_bus_lines()
		_overlay.export_bus_lines(target)
	readonly_ok = _check(
		JSON.stringify(_overlay.lines()) == lines_before
			and JSON.stringify(_overlay.state()) == state_before
			and JSON.stringify(_overlay._last_committed_payload) == payload_before
			and FileAccess.get_file_as_string(target) == _overlay.export_text()
			and _overlay.last_copy_result().get("rows", -1) == 5
			and _overlay.last_export_result().get("rows", -1) == 5,
		"readonly.model_unchanged"
	) and readonly_ok

	# --- long line rows stay readable in the cramped overview --------------
	if _overlay.overview_open():
		_overlay.close_overview()
	var long_line := (
		"Intercity Express Loop Through The Entire Metropolitan District ".repeat(4)
	).strip_edges()
	_overlay.refresh_committed({
		"ok": true, "open": true, "seed": SEED, "count": 2,
		"checksum": "tooltip",
		"lines": [
			_line(1, PackedInt32Array([10, 20, 30, 40]), {"name": "Short", "label": "Short"}),
			_line(2, PackedInt32Array([10, 20, 30, 40]), {
				"name": long_line, "label": long_line,
			}),
		],
	})
	_overlay.open_overview()
	await get_tree().process_frame
	await get_tree().process_frame
	var tip_texts: PackedStringArray = _overlay.overview_row_texts()
	_check(_overlay.overview_row_count() == 2, "tooltip.row_count")
	_check(
		tip_texts.size() == 2
			and tip_texts[0].begins_with("Line 1")
			and tip_texts[1].begins_with("Line 2"),
		"tooltip.row_order"
	)
	_check(
		not _overlay.overview_row_truncated(0)
			and _overlay.overview_row_tooltip(0).is_empty()
			and _overlay.overview_row_a11y_description(0).length() <= 120,
		"tooltip.short_no_tooltip"
	)
	_check(
		_overlay.overview_row_truncated(1)
			and tip_texts.size() == 2
			and _overlay.overview_row_tooltip(1) == tip_texts[1]
			and _overlay.overview_row_a11y_description(1).length() <= 240,
		"tooltip.long_full_text"
	)
	var ring_after: Array = _overlay.overview_action_ids()
	_check(
		ring_after.size() == 4
			and str(ring_after[0]) == "sort"
			and str(ring_after[1]) == "copy"
			and str(ring_after[2]) == "export"
			and str(ring_after[3]) == "close",
		"tooltip.focus_ring_unchanged"
	)

	_overlay.queue_free()
	_remove_tree(base)
	_report({
		"copy": copy_ok, "export": export_ok, "full": full_ok,
		"escape": escape_ok, "absent": absent_ok, "empty": empty_ok,
		"bounds": bounds_ok, "focus": focus_ok, "pad": pad_ok,
		"i18n": i18n_ok, "readonly": readonly_ok,
	})


func _report(flags: Dictionary) -> void:
	if _failures.is_empty():
		print(
			"BUS_LINES_EXPORT status=ok checks=%d copy=%d export=%d full=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks,
				_flag(flags["copy"]), _flag(flags["export"]), _flag(flags["full"]),
				_flag(flags["escape"]), _flag(flags["absent"]), _flag(flags["empty"]),
				_flag(flags["bounds"]), _flag(flags["focus"]), _flag(flags["pad"]),
				_flag(flags["i18n"]), _flag(flags["readonly"]),
			]
		)
		print("BUS_LINES_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("BUS_LINES_EXPORT_FAIL %s" % failure)
	print(
		"BUS_LINES_EXPORT status=failed checks=%d copy=%d export=%d full=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
		% [
			_checks,
			_flag(flags["copy"]), _flag(flags["export"]), _flag(flags["full"]),
			_flag(flags["escape"]), _flag(flags["absent"]), _flag(flags["empty"]),
			_flag(flags["bounds"]), _flag(flags["focus"]), _flag(flags["pad"]),
			_flag(flags["i18n"]), _flag(flags["readonly"]),
		]
	)
	print("BUS_LINES_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0
