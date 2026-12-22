extends Node

## Headless contract for the first-hour guide Copy / Export TSV actions
## (docs/94 §6a).
##
## Instantiates the real `first_hour_guide.gd`, then asserts:
##   - every modeled row of both pages exports in fixed STEPS-then-NEXT_STEPS
##     order, independent of the active page, current step, collapse state,
##     and focus, with a localized ten-column header;
##   - an unrenderable field becomes `—` plus a localized Missing reason;
##   - TSV escaping covers tabs, newlines, carriage returns, quotes, and
##     backslashes;
##   - copy records the exact text in headless mode, reports the clipboard
##     unavailable honestly, and honors an injected clipboard seam;
##   - export is atomic and deterministic (`first_hour_guide.tsv`, `.tmp` +
##     rename), overwrites, accepts a directory target, and refuses
##     empty/closed/oversized/failed writes without clobbering files;
##   - the Copy/Export buttons are focusable and joined to the guide's focus
##     contract;
##   - EN/DE/pseudo labels, headers, status, and a11y text stay bounded and
##     translated;
##   - copy/export never mutate guide progress or the profile file.
##
## Prints:
##   FIRST_HOUR_GUIDE_EXPORT status=ok checks=<n> copy=1 export=1 order=1 escape=1 refuse=1 focus=1 i18n=1 readonly=1
##   FIRST_HOUR_GUIDE_EXPORT_SMOKE status=ok

const FirstHourGuide = preload("res://first_hour_guide.gd")
const WorldI18n = preload("res://world_i18n.gd")

const EXPECTED_ROWS := 13
const EXPECTED_IDS := [
	"road", "hut", "commit", "finish", "residents", "water", "service",
	"budget", "services", "upgrade", "one_way", "terraform", "bus",
]
const EXPORT_DIR := "user://first_hour_guide_export_smoke_exports"
const FAILURE_DIR := "user://first_hour_guide_export_smoke_fail"
const A11Y_MAX := 160
const EN_COLUMNS := "Order\tID\tPage\tTitle\tHint\tState\tDone\tShow me\tMissing\tReason"

var _checks := 0
var _failures: PackedStringArray = []
var _clipboard_capture: Array = []


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _run() -> void:
	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(EXPORT_DIR))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(FAILURE_DIR))

	var i18n = WorldI18n.new("en")
	var guide = FirstHourGuide.new()
	guide.name = "FirstHourGuideExportSmoke"
	add_child(guide)
	await get_tree().process_frame
	guide.configure(i18n)
	guide.set_export_dir(EXPORT_DIR)
	var export_abs := ProjectSettings.globalize_path(guide.export_path())

	# --- defaults and closed refusals -----------------------------------
	_check(guide.export_filename() == "first_hour_guide.tsv", "path.filename")
	_check(guide.export_path() == EXPORT_DIR.path_join("first_hour_guide.tsv"), "path.dir")
	var limits: Dictionary = guide.export_limits()
	_check(
		int(limits.get("rows", 0)) == 1024 and int(limits.get("bytes", 0)) == 1048576,
		"path.limits")
	_check(
		guide.copy_button() != null
		and guide.copy_button().focus_mode == Control.FOCUS_ALL
		and guide.export_button() != null
		and guide.export_button().focus_mode == Control.FOCUS_ALL,
		"ui.buttons")
	_check(not guide.status_visible(), "ui.status_hidden")
	var closed_copy: Dictionary = guide.copy_steps()
	var closed_export: Dictionary = guide.export_steps()
	_check(
		str(closed_copy.get("status", "")) == "unavailable"
			and str(closed_copy.get("reason", "")) == "closed"
			and str(closed_export.get("status", "")) == "unavailable"
			and str(closed_export.get("error", "")) == "closed"
			and not FileAccess.file_exists(export_abs),
		"refuse.closed")

	_check(guide.open(), "open.ok")
	await get_tree().process_frame

	# --- full model, deterministic order, localized header --------------
	var columns: Array = guide.export_columns()
	_check("\t".join(columns) == EN_COLUMNS, "columns.en")
	var rows: Array = guide.export_rows()
	_check(rows.size() == EXPECTED_ROWS, "rows.count")
	var ids: Array = []
	var width_ok := true
	for row in rows:
		if (row as Array).size() != columns.size():
			width_ok = false
		ids.append(str((row as Array)[1]))
	_check(width_ok, "rows.width")
	_check(ids == EXPECTED_IDS, "rows.order")
	var first: Array = rows[0]
	_check(
		str(first[0]) == "1"
			and str(first[1]) == "road"
			and str(first[2]) == "First hour"
			and str(first[3]) == "Place a road"
			and str(first[4]) == "Press G, then click a start cell and an end cell."
			and str(first[5]) == "Current step"
			and str(first[6]) == "No"
			and str(first[7]) == "No"
			and str(first[8]) == "No"
			and str(first[9]) == "",
		"rows.first")
	var last: Array = rows[EXPECTED_ROWS - 1]
	_check(
		str(last[0]) == "13"
			and str(last[1]) == "bus"
			and str(last[2]) == "Next steps"
			and str(last[3]) == "Run a bus line"
			and str(last[5]) == "Pending",
		"rows.last")

	var text: String = guide.export_text()
	_check(
		text.ends_with("\n") and not text.ends_with("\n\n") and not text.contains("\r"),
		"text.newlines")
	var lines: PackedStringArray = text.split("\n", true)
	_check(lines.size() == EXPECTED_ROWS + 4, "text.lines")
	_check(str(lines[2]) == EN_COLUMNS, "text.header")

	# Completing rows changes values but never the row set or order.
	_check(guide.set_step_done("road", true), "order.done_changed")
	var after: Array = guide.export_rows()
	_check(
		str((after[0] as Array)[5]) == "Done" and str((after[0] as Array)[6]) == "Yes",
		"order.done_state")
	_check(str((after[1] as Array)[5]) == "Current step", "order.current_moves")
	for step in FirstHourGuide.STEPS:
		guide.set_step_done(str(step["id"]), true)
	var page_text: String = guide.export_text()
	_check(guide.show_next_steps(), "order.page_switch")
	_check(guide.export_text() == page_text, "order.page_independent")
	guide.toggle_collapsed()
	_check(guide.export_text() == page_text, "order.collapse_independent")
	guide.toggle_collapsed()
	_check(guide.focus_export(), "order.focus_export")
	_check(guide.export_text() == page_text, "order.focus_independent")
	_check(guide.handle_action("ui_cancel"), "order.cancel")
	_check(not guide.focus_inside(), "order.cancel_released")
	guide.reset()

	# --- TSV escaping ---------------------------------------------------
	_check(guide.escape_tsv("plain") == "plain", "escape.plain")
	_check(guide.escape_tsv("a\tb") == "\"a\tb\"", "escape.tab")
	_check(guide.escape_tsv("q\"r") == "\"q\"\"r\"", "escape.quote")
	_check(guide.escape_tsv("line\nbreak") == "\"line\nbreak\"", "escape.newline")
	_check(guide.escape_tsv("cr\rhere") == "\"cr\rhere\"", "escape.cr")
	_check(guide.escape_tsv("back\\slash") == "\"back\\\\slash\"", "escape.backslash")
	_check(
		guide.format_tsv(["H\t1", "H2"], [["a\tb", "q\"r"], ["line\nbreak", ""]])
			== "\"H\t1\"\tH2\n\"a\tb\"\t\"q\"\"r\"\n\"line\nbreak\"\t",
		"escape.format")

	# --- Missing: `—` plus an explicit localized reason ------------------
	i18n.set_override_table({
		"base.ui.first_hour.step.road": "!base.ui.first_hour.step.road!",
		"base.ui.first_hour.hint.road": "!base.ui.first_hour.hint.road!",
	})
	guide.configure(i18n)
	var missing_rows: Array = guide.export_rows()
	_check(
		str((missing_rows[0] as Array)[3]) == "—"
			and str((missing_rows[0] as Array)[4]) == "—"
			and str((missing_rows[0] as Array)[8]) == "Yes"
			and str((missing_rows[0] as Array)[9]).contains("Title unavailable.")
			and str((missing_rows[0] as Array)[9]).contains("Hint unavailable.")
			and not guide.export_text().contains("!base.ui."),
		"rows.missing_reasons")
	i18n.set_override_table({})
	guide.configure(i18n)

	guide.refresh({"targets": {"road": true}})
	_check(str((guide.export_rows()[0] as Array)[7]) == "Yes", "rows.show_me")
	guide.refresh({"targets": {}})
	_check(str((guide.export_rows()[0] as Array)[7]) == "No", "rows.show_me_off")

	# --- copy -----------------------------------------------------------
	var clean_text: String = guide.export_text()
	var copied: Dictionary = guide.copy_steps()
	_check(bool(copied.get("ok", false)), "copy.ok")
	_check(
		str(copied.get("status", "")) == "unavailable"
			and str(copied.get("reason", "")) == "headless"
			and not bool(copied.get("clipboard", true))
			and not bool(copied.get("written", true))
			and int(copied.get("rows", -1)) == EXPECTED_ROWS
			and str(copied.get("text", "")) == clean_text,
		"copy.headless")
	_check(
		guide.last_copied_text() == clean_text
			and guide.last_copy_result() == copied
			and guide.status_text() == "Clipboard unavailable; 13 guide rows recorded."
			and guide.status_visible()
			and guide.status_text().length() <= A11Y_MAX,
		"copy.status")
	_clipboard_capture.clear()
	guide.set_clipboard_writer(Callable(self, "_record_clipboard"))
	var seam_copy: Dictionary = guide.copy_steps()
	_check(
		str(seam_copy.get("status", "")) == "copied"
			and bool(seam_copy.get("clipboard", false))
			and bool(seam_copy.get("written", false))
			and _clipboard_capture.size() == 1
			and str(_clipboard_capture[0]) == clean_text
			and guide.status_text() == "Copied 13 guide rows.",
		"copy.seam")
	guide.set_clipboard_writer(Callable(self, "_refuse_clipboard"))
	_check(str(guide.copy_steps().get("reason", "")) == "seam_refused", "copy.seam_refused")
	guide.clear_clipboard_writer()

	# --- export: atomic write, overwrite, refusals, bounds --------------
	var exported: Dictionary = guide.export_steps()
	_check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == EXPECTED_ROWS
			and str(exported.get("path", "")) == export_abs
			and int(exported.get("bytes", -1)) == clean_text.to_utf8_buffer().size()
			and str(exported.get("text", "")) == clean_text
			and guide.last_export_path() == export_abs
			and guide.last_exported_text() == clean_text
			and guide.last_export_result() == exported
			and guide.status_text() == "Exported 13 guide rows to first_hour_guide.tsv.",
		"export.result")
	_check(
		FileAccess.file_exists(export_abs)
			and FileAccess.get_file_as_string(export_abs) == clean_text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.file_atomic")
	_write_text(export_abs, "OLD\n")
	var overwritten: Dictionary = guide.export_steps()
	_check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == clean_text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.overwrite")
	var dir_target: Dictionary = guide.export_steps(EXPORT_DIR + "/")
	_check(
		bool(dir_target.get("ok", false))
			and str(dir_target.get("file", "")) == EXPORT_DIR.path_join("first_hour_guide.tsv"),
		"export.dir_target")
	var blocker := ProjectSettings.globalize_path(FAILURE_DIR).path_join("blocker")
	_write_text(blocker, "sentinel")
	var blocked: Dictionary = guide.export_steps(blocker.path_join("first_hour_guide.tsv"))
	_check(
		not bool(blocked.get("ok", true))
			and str(blocked.get("status", "")) == "failed"
			and str(blocked.get("error", "")) in ["mkdir_failed", "open_failed"]
			and guide.status_text().begins_with("Export failed:")
			and guide.status_text().length() <= A11Y_MAX
			and FileAccess.get_file_as_string(blocker) == "sentinel"
			and FileAccess.get_file_as_string(export_abs) == clean_text,
		"export.failure_no_clobber")
	guide.set_export_bounds(1, 1048576)
	var row_bounded: Dictionary = guide.export_steps()
	guide.set_export_bounds(0, 20)
	var byte_bounded: Dictionary = guide.export_steps()
	guide.set_export_bounds(0, 0)
	_check(
		str(row_bounded.get("status", "")) == "too_large"
			and str(row_bounded.get("error", "")) == "rows_cap"
			and guide.status_text() == "Guide data too large to export."
			and str(byte_bounded.get("status", "")) == "too_large"
			and str(byte_bounded.get("error", "")) == "bytes_cap"
			and int(guide.export_limits().get("rows", 0)) == 1024
			and int(guide.export_limits().get("bytes", 0)) == 1048576
			and FileAccess.get_file_as_string(export_abs) == clean_text,
		"refuse.bounds")
	guide.set_export_dir("")
	var default_export: Dictionary = guide.export_steps()
	var default_abs := ProjectSettings.globalize_path("user://exports/first_hour_guide.tsv")
	_check(
		bool(default_export.get("ok", false))
			and str(default_export.get("path", "")) == default_abs
			and FileAccess.get_file_as_string(default_abs) == clean_text,
		"export.default_path")
	if FileAccess.file_exists(default_abs):
		DirAccess.remove_absolute(default_abs)
	guide.set_export_dir(EXPORT_DIR)

	# --- focus ring and click ------------------------------------------
	_check(guide.focus_copy() and guide.focused_action() == "copy", "focus.copy")
	var copy_before: int = guide.copy_requests()
	guide.copy_button().pressed.emit()
	_check(guide.copy_requests() == copy_before + 1, "focus.click_copy")
	_check(guide.focus_export() and guide.focused_action() == "export", "focus.export")
	var export_before: int = guide.export_requests()
	guide.export_button().pressed.emit()
	_check(guide.export_requests() == export_before + 1, "focus.click_export")
	_check(guide.focus_inside(), "focus.inside_export")
	_check(guide.handle_action("ui_cancel"), "focus.cancel")
	_check(not guide.focus_inside(), "focus.cancel_released")

	# --- EN / DE / pseudo bounds ----------------------------------------
	var en_copy: String = guide.copy_button().text
	var en_export: String = guide.export_button().text
	var en_header: Array = guide.export_columns()
	i18n.set_locale("de")
	guide.configure(i18n)
	_check(guide.copy_button().text == "Kopieren", "i18n.de_copy")
	_check(guide.export_button().text == "TSV exportieren", "i18n.de_export")
	var de_columns: Array = guide.export_columns()
	_check(
		str(de_columns[0]) == "Reihenfolge" and de_columns != en_header, "i18n.de_header")
	var de_rows: Array = guide.export_rows()
	_check(
		str((de_rows[0] as Array)[2]) == "Erste Stunde"
			and str((de_rows[0] as Array)[3]) == "Straße bauen"
			and str((de_rows[0] as Array)[5]) == "Aktueller Schritt"
			and str((de_rows[0] as Array)[6]) == "Nein"
			and not guide.export_text().contains("!base.ui."),
		"i18n.de_rows")
	guide.copy_steps()
	_check(
		guide.status_text() == "Zwischenablage nicht verfügbar; 13 Anleitungszeilen gespeichert."
			and not guide.status_text().contains("!base."),
		"i18n.de_copy_status")
	guide.export_steps()
	_check(
		guide.status_text() == "13 Anleitungszeilen nach first_hour_guide.tsv exportiert."
			and not guide.status_text().contains("!base."),
		"i18n.de_export_status")

	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.first_hour."):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	i18n.set_override_table(pseudo_table)
	guide.configure(i18n)
	var snapshot: Dictionary = guide.accessibility_snapshot()
	guide.copy_steps()
	_check(
		guide.copy_button().text.contains("«")
			and guide.export_button().text.contains("«")
			and guide.status_text().length() <= A11Y_MAX
			and not guide.status_text().contains("!base."),
		"i18n.pseudo_status_bounds")
	_check(_a11y_ok(snapshot), "i18n.pseudo_a11y_bounds")
	i18n.set_override_table({})
	i18n.set_locale("en")
	guide.configure(i18n)
	_check(
		guide.copy_button().text == en_copy
			and guide.export_button().text == en_export
			and guide.export_columns() == en_header,
		"i18n.en_restore")

	# --- read-only: copy/export never mutate progress -------------------
	var config_abs := ProjectSettings.globalize_path(FirstHourGuide.config_path())
	var config_before := ""
	if FileAccess.file_exists(config_abs):
		config_before = FileAccess.get_file_as_string(config_abs)
	var state_before: Dictionary = guide.get_state()
	var text_before: String = guide.export_text()
	guide.copy_steps()
	guide.export_steps()
	var config_after := ""
	if FileAccess.file_exists(config_abs):
		config_after = FileAccess.get_file_as_string(config_abs)
	_check(
		config_before == config_after
			and guide.get_state() == state_before
			and guide.export_text() == text_before
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"readonly.model_and_profile")

	guide.queue_free()
	await get_tree().process_frame
	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)
	if FileAccess.file_exists(default_abs):
		DirAccess.remove_absolute(default_abs)
	_report()


func _record_clipboard(text: String) -> bool:
	_clipboard_capture.append(text)
	return true


func _refuse_clipboard(_text: String) -> bool:
	return false


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _a11y_ok(snapshot: Dictionary) -> bool:
	for field in ["copy", "export"]:
		var entry: Dictionary = snapshot.get(field, {})
		var name := str(entry.get("name", "")).strip_edges()
		var description := str(entry.get("description", "")).strip_edges()
		if name.is_empty() or name.length() > A11Y_MAX:
			return false
		if description.is_empty() or description.length() > A11Y_MAX:
			return false
		if name.contains("!base.") or description.contains("!base."):
			return false
	var status: Dictionary = snapshot.get("status", {})
	if str(status.get("name", "")).is_empty() \
			or str(status.get("name", "")).length() > A11Y_MAX \
			or str(status.get("description", "")).length() > A11Y_MAX \
			or int(status.get("live", 0)) != 1:
		return false
	var title: Dictionary = snapshot.get("title", {})
	if str(title.get("name", "")).is_empty() \
			or str(title.get("description", "")).length() > A11Y_MAX:
		return false
	for row in snapshot.get("rows", []):
		var entry: Dictionary = row
		if str(entry.get("name", "")).is_empty() \
				or str(entry.get("description", "")).is_empty() \
				or str(entry.get("description", "")).length() > A11Y_MAX \
				or str(entry.get("description", "")).contains("!base."):
			return false
	return true


func _pseudo_text(text: String) -> String:
	var accents := {
		"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
		"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
	}
	var body := ""
	var index := 0
	while index < text.length():
		var char := text.substr(index, 1)
		if char == "{":
			var end := text.find("}", index)
			if end >= 0:
				body += text.substr(index, end - index + 1)
				index = end + 1
				continue
		body += str(accents.get(char, char))
		index += 1
	var target := maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


func _remove_dir(path: String) -> void:
	var abs_path := path if path.is_absolute_path() else ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs_path):
		return
	var dir := DirAccess.open(abs_path)
	if dir != null:
		dir.list_dir_begin()
		var name := dir.get_next()
		while not name.is_empty():
			if name != "." and name != "..":
				var child := abs_path.path_join(name)
				if dir.current_is_dir():
					_remove_dir(child)
				else:
					DirAccess.remove_absolute(child)
			name = dir.get_next()
		dir.list_dir_end()
	DirAccess.remove_absolute(abs_path)


func _report() -> void:
	if _failures.is_empty():
		print(
			"FIRST_HOUR_GUIDE_EXPORT status=ok checks=%d copy=1 export=1 order=1 escape=1 refuse=1 focus=1 i18n=1 readonly=1"
			% _checks
		)
		print("FIRST_HOUR_GUIDE_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("FIRST_HOUR_GUIDE_EXPORT_FAIL %s" % failure)
	print("FIRST_HOUR_GUIDE_EXPORT status=failed checks=%d" % _checks)
	print("FIRST_HOUR_GUIDE_EXPORT_SMOKE status=failed")
	get_tree().quit(1)
