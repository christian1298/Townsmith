extends Control

## Headless contract for photo mode Copy / Export TSV (docs/102 §4).
##
## Covers the focusable Copy / Export actions on the photo overlay, the fixed
## modeled settings rows (field, localized label, value, default, state,
## missing) in deterministic order, the localized header/summary rows,
## TSV quoting for tabs/newlines/backslashes/quotes, `—` plus explicit Missing
## reasons, closed/hidden/empty/oversize/directory/IO refusals, the 1,024-row /
## 1 MiB caps, atomic `.tmp` + rename to `user://exports/photo_mode.tsv`,
## EN/DE parity and pseudo bounds, focus/pad/keyboard routing, capture hiding,
## and read-only behavior (no camera, filter, time, counter, save, or
## screenshot mutation).
##
## Prints:
##   PHOTO_MODE_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
##   PHOTO_MODE_EXPORT_SMOKE status=ok

const PhotoMode = preload("res://photo_mode.gd")
const WorldI18n = preload("res://world_i18n.gd")

const BASE_DIR := "user://photo_mode_export_smoke"
const EXPORT_DIR := "user://photo_mode_export_smoke/exports"
const BOUNDS_DIR := "user://photo_mode_export_smoke/bounds"
const FAILURE_DIR := "user://photo_mode_export_smoke/failure"
const I18N_DIR := "user://photo_mode_export_smoke/i18n"
const SHOT_PATH := "user://photo_mode_export_smoke/photos/photo.png"
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const FIELDS: Array[String] = [
	"mode", "simulation_speed", "filter", "filter_index", "field_of_view",
	"tilt", "time_of_day", "photos_taken", "last_photo", "announcements",
	"hint", "environment_guard",
]
const EN_COLUMNS := ["Field", "Label", "Value", "Default", "State", "Missing"]
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _groups := {
	"copy": true, "export": true, "full": true, "escape": true,
	"absent": true, "empty": true, "bounds": true, "focus": true,
	"pad": true, "i18n": true, "readonly": true,
}
var _injected_calls := 0
var _injected_text := ""
var _injected_mode := "ok"


class InjectedI18n:
	extends RefCounted
	var inner
	var overrides := {}

	func _init(source, table: Dictionary) -> void:
		inner = source
		overrides = table

	func t(key: String, params := {}) -> String:
		if overrides.has(key):
			var value := str(overrides[key])
			return value.format(params) if not params.is_empty() else value
		return inner.t(key, params)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()
	_report()


func _check(group, condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
		if group is Array:
			for item in group:
				_groups[str(item)] = false
		else:
			_groups[str(group)] = false
	return condition


func _report() -> void:
	if not _failures.is_empty():
		printerr("PHOTO_MODE_EXPORT_FAIL " + ", ".join(_failures))
		print("PHOTO_MODE_EXPORT status=failed checks=%d problem=%s" % [
			_checks, _failures[0],
		])
		print("PHOTO_MODE_EXPORT_SMOKE status=failed")
		get_tree().quit(1)
		return
	print(
		"PHOTO_MODE_EXPORT status=ok checks=%d copy=%d export=%d full=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
		% [
			_checks,
			int(_groups["copy"]), int(_groups["export"]),
			int(_groups["full"]), int(_groups["escape"]),
			int(_groups["absent"]), int(_groups["empty"]),
			int(_groups["bounds"]), int(_groups["focus"]),
			int(_groups["pad"]), int(_groups["i18n"]),
			int(_groups["readonly"]),
		]
	)
	print("PHOTO_MODE_EXPORT_SMOKE status=ok")
	get_tree().quit(0)


func _run() -> void:
	_remove_tree(BASE_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(
		BASE_DIR.path_join("exports")
	))
	var en = WorldI18n.new("en")
	var de = WorldI18n.new("de")
	var host := Control.new()
	host.name = "ExportHost"
	add_child(host)
	var mode = PhotoMode.new()
	mode.setup(host, en, [], [], [], null, null)
	mode.set_export_dir(EXPORT_DIR)
	await get_tree().process_frame

	await _run_closed_and_defaults(mode)
	mode.enter()
	await get_tree().process_frame
	await _run_full_and_copy(mode, en)
	await _run_export(mode)
	await _run_escape_and_absent(mode, en)
	await _run_bounds(mode)
	await _run_focus_and_pad(mode)
	await _run_capture_hiding(mode)
	await _run_i18n(en, de)
	await _run_environment_guard(en)
	await _run_closed_after_exit(mode)
	_remove_tree(BASE_DIR)


# --- helpers ---------------------------------------------------------------

## Minimal RFC-4180-style TSV parser: quoted fields may contain tabs and
## newlines and `""` is one quote. Enough to prove the table shape survives.
func _parse_tsv(text: String) -> Array:
	var lines: Array = []
	var fields := PackedStringArray()
	var current := ""
	var quoted := false
	var index := 0
	while index < text.length():
		var ch := text[index]
		if quoted:
			if ch == "\"":
				if index + 1 < text.length() and text[index + 1] == "\"":
					current += "\""
					index += 2
					continue
				quoted = false
			else:
				current += ch
		else:
			match ch:
				"\"":
					quoted = true
				"\t":
					fields.append(current)
					current = ""
				"\n":
					fields.append(current)
					current = ""
					lines.append(fields)
					fields = PackedStringArray()
				_:
					current += ch
		index += 1
	if not current.is_empty() or not fields.is_empty():
		fields.append(current)
		lines.append(fields)
	return lines


func _table_lines(text: String) -> Array:
	var out: Array = []
	for line in _parse_tsv(text):
		var cells: Array = line
		if cells.is_empty():
			continue
		if str(cells[0]).begins_with("# "):
			continue
		out.append(cells)
	return out


func _row_map(rows: Array) -> Dictionary:
	var out := {}
	for row in rows:
		var cells: Array = row
		out[str(cells[0])] = cells
	return out


func _read_text(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)


func _write_text(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(
		path.get_base_dir()
	))
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


func _pseudo(text: String) -> String:
	var out := ""
	for index in text.length():
		var ch := text[index]
		out += str(PSEUDO_ACCENTS.get(ch, ch))
	var target := int(ceil(float(text.length()) * 1.30))
	while out.length() < target:
		out += "·"
	return "«" + out + "»"


func _inject_clipboard(text: String):
	_injected_calls += 1
	_injected_text = text
	if _injected_mode == "refuse":
		return {"clipboard": false, "written": false, "reason": "no_clipboard"}
	return {"clipboard": true, "written": true, "reason": ""}


# --- phases ----------------------------------------------------------------

func _run_closed_and_defaults(mode) -> void:
	var full_ok := true
	full_ok = _check(["full"], mode.export_filename() == "photo_mode.tsv" \
		and mode.export_limits() == {"rows": 1024, "bytes": 1048576} \
		and mode.export_path() == EXPORT_DIR.path_join("photo_mode.tsv") \
		and mode.export_columns() == EN_COLUMNS \
		and mode.export_rows().size() == FIELDS.size(), "full.defaults") and full_ok
	var copy_closed: Dictionary = mode.copy_settings()
	var export_closed: Dictionary = mode.export_settings()
	var closed_ok := _check(["empty", "copy", "export"],
		str(copy_closed.get("status", "")) == "closed" \
		and str(copy_closed.get("reason", "")) == "closed" \
		and str(copy_closed.get("text", "x")).is_empty() \
		and str(export_closed.get("status", "")) == "closed" \
		and str(export_closed.get("error", "")) == "closed" \
		and not bool(export_closed.get("written", true)) \
		and not mode.actions_enabled() \
		and mode.copy_button().disabled and mode.export_button().disabled \
		and mode.copy_button().focus_mode == Control.FOCUS_NONE \
		and not mode.copy_button().is_visible_in_tree() \
		and mode.export_text().is_empty() \
		and not FileAccess.file_exists(mode.export_path()), "empty.closed_refusal")
	_check("full", full_ok, "full.defaults_ok")


func _run_full_and_copy(mode, en) -> void:
	var full_ok := true
	var copy_ok := true
	full_ok = _check(["full"], mode.actions_enabled() \
		and mode.copy_button().focus_mode == Control.FOCUS_ALL \
		and mode.export_button().focus_mode == Control.FOCUS_ALL \
		and mode.copy_button().is_visible_in_tree() \
		and mode.export_button().is_visible_in_tree() \
		and mode.copy_button().has_theme_stylebox_override("focus") \
		and mode.export_button().has_theme_stylebox_override("focus") \
		and mode.copy_button().text == en.t("base.ui.photo.export.copy") \
		and mode.export_button().text == en.t("base.ui.photo.export.export") \
		and str(mode.copy_button().accessibility_name) \
			== en.t("base.ui.photo.export.copy_a11y") \
		and str(mode.export_button().accessibility_name) \
			== en.t("base.ui.photo.export.export_a11y"), "full.open_controls") and full_ok
	# Fixed field order, unique fields, and six populated columns per row.
	var parsed := _table_lines(mode.export_text())
	var header: Array = parsed[0] if not parsed.is_empty() else []
	var data: Array = parsed.slice(1)
	var fields: Array = []
	var shaped := data.size() == FIELDS.size()
	for row in data:
		var cells: Array = row
		if cells.size() != EN_COLUMNS.size():
			shaped = false
		for column in mini(cells.size(), 5):
			if str(cells[column]).is_empty():
				shaped = false
		fields.append(str(cells[0]))
	full_ok = _check(["full"], header == EN_COLUMNS and shaped \
		and fields == FIELDS, "full.shape_order") and full_ok
	# Live values track the modeled state (and the row order never moves).
	mode.set_speed(2.0)
	mode.set_filter(1)
	mode.set_fov(50.0)
	mode.set_tilt(5.0)
	mode.adjust_time(1)
	var rows := _row_map(mode.export_rows())
	full_ok = _check(["full"], str(rows["simulation_speed"][2]) == "2×" \
		and str(rows["filter"][2]) == en.t("base.ui.photo.filter.warm") \
		and str(rows["filter_index"][2]) == "1" \
		and str(rows["field_of_view"][2]) == "50°" \
		and str(rows["tilt"][2]) == "+5°" \
		and str(rows["time_of_day"][2]) == "13:00" \
		and str(rows["time_of_day"][3]) == "12:00" \
		and str(rows["time_of_day"][4]) == en.t(
			"base.ui.photo.export.state.scrubbed"
		) and str(rows["filter"][4]) == en.t(
			"base.ui.photo.export.state.changed"
		), "full.live_values") and full_ok
	# A real capture increments the modeled counters and fills Last photo.
	full_ok = _check(["full"], mode.write_screenshot(
		SHOT_PATH, PhotoMode.fallback_image()
	), "full.capture_written") and full_ok
	rows = _row_map(mode.export_rows())
	full_ok = _check(["full"], str(rows["photos_taken"][2]) == "1" \
		and str(rows["last_photo"][2]) == SHOT_PATH \
		and str(rows["last_photo"][5]).is_empty(), "full.counter_rows") and full_ok
	# Focus and selection never reorder or change the modeled rows.
	var text_before_focus: String = mode.export_text()
	mode.focus_export()
	full_ok = _check(["full"], mode.export_text() == text_before_focus,
		"full.focus_independent") and full_ok
	# Headless copy records the exact text and reports the clipboard honestly.
	var before_requests: int = mode.copy_requests()
	var copy: Dictionary = mode.copy_settings()
	copy_ok = _check(["copy", "full"], bool(copy.get("ok", false)) \
		and str(copy.get("status", "")) == "unavailable" \
		and str(copy.get("reason", "")) == "headless" \
		and not bool(copy.get("clipboard", true)) \
		and not bool(copy.get("written", true)) \
		and str(copy.get("text", "")) == text_before_focus \
		and int(copy.get("rows", 0)) == FIELDS.size() \
		and mode.last_copied_text() == text_before_focus \
		and mode.copy_requests() == before_requests + 1 \
		and mode.status_text() == en.t(
			"base.ui.photo.export.copy_clipboard_unavailable", {"rows": "12"}
		) and mode.live_region().text == mode.status_text() \
		and mode.live_region().text.length() <= A11Y_NAME_LIMIT \
		and mode.status_label().visible \
		and str(mode.status_label().accessibility_name).length() \
			<= A11Y_NAME_LIMIT \
		and mode.status_text().length() <= A11Y_STATUS_LIMIT,
		"copy.headless_record") and copy_ok
	_injected_calls = 0
	_injected_text = ""
	_injected_mode = "ok"
	mode.set_clipboard_writer(Callable(self, "_inject_clipboard"))
	var injected: Dictionary = mode.copy_settings()
	copy_ok = _check(["copy"], str(injected.get("status", "")) == "copied" \
		and bool(injected.get("written", false)) \
		and _injected_calls == 1 and _injected_text == text_before_focus \
		and mode.status_text() == en.t(
			"base.ui.photo.export.copied", {"rows": "12"}
		), "copy.injected_success") and copy_ok
	_injected_mode = "refuse"
	var refused: Dictionary = mode.copy_settings()
	copy_ok = _check(["copy", "readonly"], str(refused.get("status", "")) \
		== "unavailable" \
		and str(refused.get("reason", "")) == "no_clipboard" \
		and _injected_calls == 2, "copy.injected_refusal") and copy_ok
	_injected_mode = "ok"


func _run_export(mode) -> void:
	var export_ok := true
	var expected: String = mode.export_text()
	var target := EXPORT_DIR.path_join("photo_mode.tsv")
	var abs_target := ProjectSettings.globalize_path(target)
	var export: Dictionary = mode.export_settings()
	export_ok = _check(["export", "full"], bool(export.get("ok", false)) \
		and str(export.get("status", "")) == "exported" \
		and bool(export.get("written", false)) \
		and str(export.get("path", "")) == abs_target \
		and int(export.get("rows", 0)) == FIELDS.size() \
		and int(export.get("bytes", 0)) \
			== expected.to_utf8_buffer().size() \
		and str(export.get("text", "")) == expected \
		and mode.last_export_path() == abs_target \
		and mode.last_exported_text() == expected \
		and _read_text(abs_target) == expected \
		and not FileAccess.file_exists(abs_target + ".tmp"),
		"export.atomic_content") and export_ok
	_write_text(abs_target, "stale contents")
	var overwrite: Dictionary = mode.export_settings()
	export_ok = _check(["export"], bool(overwrite.get("ok", false)) \
		and _read_text(abs_target) == expected \
		and not FileAccess.file_exists(abs_target + ".tmp"),
		"export.overwrite") and export_ok
	var dir_target := EXPORT_DIR.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(
		dir_target
	))
	var dir_result: Dictionary = mode.export_settings(dir_target + "/")
	export_ok = _check(["export"], bool(dir_result.get("ok", false)) \
		and _read_text(
			ProjectSettings.globalize_path(
				dir_target.path_join("photo_mode.tsv")
			)
		) == expected, "export.directory_target") and export_ok
	# A directory path without a trailing slash resolves inside it too.
	var file_as_dir := dir_target.path_join("no_slash")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(
		file_as_dir
	))
	var as_dir: Dictionary = mode.export_settings(file_as_dir)
	export_ok = _check(["export"], bool(as_dir.get("ok", false)) \
		and _read_text(
			ProjectSettings.globalize_path(
				file_as_dir.path_join("photo_mode.tsv")
			)
		) == expected, "export.directory_target_no_slash") and export_ok


func _run_escape_and_absent(mode, en) -> void:
	var escape_ok := true
	escape_ok = _check("escape", mode.tsv_escape("plain") == "plain" \
		and mode.tsv_escape("a\tb") == "\"a\tb\"" \
		and mode.tsv_escape("a\nb") == "\"a\nb\"" \
		and mode.tsv_escape("q\"q") == "\"q\"\"q\"" \
		and mode.tsv_escape("back\\slash") == "\"back\\\\slash\"",
		"escape.helper") and escape_ok
	# Inject a label with a tab, LF, and backslash through the i18n seam.
	var injected := InjectedI18n.new(en, {
		"base.ui.photo.export.row.hint": "Hint\twith\nnewline\\backslash",
	})
	var host := Control.new()
	host.name = "EscapeHost"
	add_child(host)
	var escape_mode = PhotoMode.new()
	escape_mode.setup(host, injected, [], [], [], null, null)
	escape_mode.enter()
	await get_tree().process_frame
	var text := escape_mode.export_text()
	escape_ok = _check("escape",
		text.contains("\"Hint\twith\nnewline\\\\backslash\""),
		"escape.exported_label") and escape_ok
	var parsed := _table_lines(text)
	var data: Array = parsed.slice(1)
	escape_ok = _check("escape", data.size() == FIELDS.size(), "escape.rows") \
		and escape_ok
	var hint_cells: Array = data[FIELDS.find("hint")]
	escape_ok = _check("escape",
		str(hint_cells[1]) == "Hint\twith\nnewline\\\\backslash",
		"escape.round_trip") and escape_ok
	escape_mode.exit()

	# Absent modeled values: no capture and no Environment render `—` with
	# explicit localized Missing reasons, never a fabricated value.
	var absent_ok := true
	var rows := _row_map(mode.export_rows())
	absent_ok = _check(["absent"],
		str(rows["environment_guard"][2]) == mode.EXPORT_DASH \
		and str(rows["environment_guard"][4]) == en.t(
			"base.ui.photo.export.state.not_captured"
		) and str(rows["environment_guard"][5]) == en.t(
			"base.ui.photo.export.missing.environment"
		), "absent.environment") and absent_ok
	# Last photo is filled by the earlier capture; a fresh mode has none.
	var host2 := Control.new()
	host2.name = "AbsentHost"
	add_child(host2)
	var fresh = PhotoMode.new()
	fresh.setup(host2, en, [], [], [], null, null)
	fresh.enter()
	await get_tree().process_frame
	var fresh_rows := _row_map(fresh.export_rows())
	absent_ok = _check(["absent"],
		str(fresh_rows["last_photo"][2]) == fresh.EXPORT_DASH \
		and str(fresh_rows["last_photo"][4]) == en.t(
			"base.ui.photo.export.state.none"
		) and str(fresh_rows["last_photo"][5]) == en.t(
			"base.ui.photo.export.missing.last_photo"
		), "absent.last_photo") and absent_ok
	fresh.exit()


func _run_bounds(mode) -> void:
	var bounds_ok := true
	var sentinel := BOUNDS_DIR.path_join("photo_mode.tsv")
	_write_text(sentinel, "sentinel")
	mode.set_export_dir(BOUNDS_DIR)
	mode.set_export_bounds(3, 1_048_576)
	var too_many: Dictionary = mode.export_settings()
	bounds_ok = _check(["bounds"], str(too_many.get("status", "")) == "too_large" \
		and _read_text(sentinel) == "sentinel" \
		and not FileAccess.file_exists(sentinel + ".tmp"),
		"bounds.rows_cap") and bounds_ok
	mode.set_export_bounds(0, 8)
	var too_big: Dictionary = mode.export_settings()
	bounds_ok = _check(["bounds"], str(too_big.get("status", "")) == "too_large" \
		and _read_text(sentinel) == "sentinel", "bounds.bytes_cap") and bounds_ok
	mode.set_export_bounds(0, 0)
	# A file where a directory is needed fails cleanly with no temp sibling.
	_write_text(FAILURE_DIR.path_join("blocked"), "not a directory")
	var failed: Dictionary = mode.export_settings(
		FAILURE_DIR.path_join("blocked").path_join("x.tsv")
	)
	bounds_ok = _check(["bounds"], str(failed.get("status", "")) == "failed" \
		and not str(failed.get("error", "")).is_empty() \
		and not bool(failed.get("written", true)),
		"bounds.io_failure") and bounds_ok
	mode.set_export_dir(EXPORT_DIR)


func _run_focus_and_pad(mode) -> void:
	var focus_ok := true
	var pad_ok := true
	# Drop the ring entirely: releasing the last focused control moves focus
	# to its neighbor, so release both (export first) to leave no owner.
	mode.export_button().release_focus()
	mode.copy_button().release_focus()
	var copies_before_focus: int = mode.copy_requests()
	pad_ok = _check(["pad"], mode.handle_pad("accept") \
		and mode.focused_action() == "copy" \
		and mode.copy_requests() == copies_before_focus,
		"pad.accept_focuses_first") and pad_ok
	focus_ok = _check(["focus"], mode.focus_copy() \
		and mode.focused_action() == "copy" \
		and mode.focus_area_name() == "copy", "focus.copy") and focus_ok
	focus_ok = _check(["focus"], mode.handle_key(KEY_TAB) \
		and mode.focused_action() == "export", "focus.tab_export") and focus_ok
	focus_ok = _check(["focus"], mode.handle_key(KEY_TAB, false, true) \
		and mode.focused_action() == "copy", "focus.shift_tab_copy") and focus_ok
	focus_ok = _check(["focus"], mode.cycle_focus(-1) == "export" \
		and mode.focused_action() == "export", "focus.wrap_left") and focus_ok
	focus_ok = _check(["focus"], mode.handle_key(KEY_RIGHT) \
		and mode.focused_action() == "copy", "focus.right") and focus_ok
	focus_ok = _check(["focus"], mode.handle_key(KEY_LEFT) \
		and mode.focused_action() == "export", "focus.left") and focus_ok
	focus_ok = _check(["focus"],
		mode.copy_button().focus_neighbor_right \
			== mode.export_button().get_path() \
		and mode.export_button().focus_neighbor_left \
			== mode.copy_button().get_path(), "focus.neighbors") and focus_ok
	var copies: int = mode.copy_requests()
	focus_ok = _check(["focus"], mode.focus_copy() \
		and mode.handle_key(KEY_ENTER) \
		and mode.copy_requests() == copies + 1, "focus.enter_copy") and focus_ok
	var exports: int = mode.export_requests()
	pad_ok = _check(["pad"], mode.focus_export() \
		and mode.handle_pad("accept") \
		and mode.export_requests() == exports + 1, "pad.accept_export") and pad_ok
	pad_ok = _check(["pad"], mode.handle_pad("focus_next") \
		and mode.focused_action() == "copy", "pad.focus_next") and pad_ok
	pad_ok = _check(["pad"], mode.handle_pad("focus_prev") \
		and mode.focused_action() == "export", "pad.focus_prev") and pad_ok


func _run_capture_hiding(mode) -> void:
	var capture_ok := true
	mode.focus_export()
	mode.begin_capture()
	capture_ok = _check(["readonly"],
		not mode.actions_row().visible \
		and not mode.status_label().visible \
		and mode.hint_hidden_for_capture(), "capture.hides_actions")
	mode.end_capture()
	capture_ok = _check(["readonly"],
		mode.actions_row().visible, "capture.restores_actions")
	_check("readonly", capture_ok, "capture.round_trip")


func _run_i18n(en, de) -> void:
	var i18n_ok := true
	var host := Control.new()
	host.name = "I18nHost"
	add_child(host)
	var de_mode = PhotoMode.new()
	de_mode.setup(host, de, [], [], [], null, null)
	de_mode.set_export_dir(I18N_DIR)
	de_mode.enter()
	await get_tree().process_frame
	var de_columns: Array = de_mode.export_columns()
	i18n_ok = _check(["i18n"], de_columns != EN_COLUMNS \
		and not de_mode.export_text().contains("!base.ui.") \
		and not de_mode.status_text().contains("!base.ui.") \
		and de_mode.copy_button().text \
			== de.t("base.ui.photo.export.copy") \
		and de_mode.export_button().text \
			== de.t("base.ui.photo.export.export"), "i18n.de") and i18n_ok
	var de_copy: Dictionary = de_mode.copy_settings()
	i18n_ok = _check(["i18n"], not str(de_copy.get("message", "")).contains(
		"!base.ui."
	) and str(de_copy.get("message", "")) \
		== de.t("base.ui.photo.export.copy_clipboard_unavailable",
			{"rows": "12"}), "i18n.de_status") and i18n_ok
	# Pseudo-expanded copy stays inside the 120/240 a11y bounds.
	var names_ok := true
	for key in [
		"base.ui.photo.export.copy_a11y",
		"base.ui.photo.export.export_a11y",
		"base.ui.photo.export.status_a11y",
	]:
		if _pseudo(en.t(key)).length() > A11Y_NAME_LIMIT:
			names_ok = false
	for key in [
		"base.ui.photo.export.copy_a11y_desc",
		"base.ui.photo.export.export_a11y_desc",
	]:
		if _pseudo(en.t(key)).length() > A11Y_DESC_LIMIT:
			names_ok = false
	for row in FIELDS:
		if _pseudo(en.t("base.ui.photo.export.row." + row)).length() \
				> A11Y_NAME_LIMIT:
			names_ok = false
	i18n_ok = _check(["i18n"], names_ok, "i18n.pseudo_bounds") and i18n_ok
	de_mode.exit()


func _run_environment_guard(en) -> void:
	var host := Control.new()
	host.name = "EnvHost"
	add_child(host)
	var env_mode = PhotoMode.new()
	env_mode.setup(host, en, [], [], [], null, Environment.new())
	env_mode.enter()
	await get_tree().process_frame
	var rows := _row_map(env_mode.export_rows())
	_check("full", str(rows["environment_guard"][2]) \
		== en.t("base.ui.photo.export.value.fields", {"count": "7"}) \
		and str(rows["environment_guard"][4]) == en.t(
			"base.ui.photo.export.state.captured"
		) and str(rows["environment_guard"][5]).is_empty(),
		"full.environment_captured")
	env_mode.exit()


func _run_closed_after_exit(mode) -> void:
	var empty_ok := true
	var readonly_ok := true
	mode.set_clipboard_writer(Callable())
	var shots_before := _dir_file_count(BASE_DIR.path_join("photos"))
	var before := {
		"active": mode.is_active(),
		"filter": mode.filter_id(),
		"fov": mode.fov(),
		"tilt": mode.tilt(),
		"time": mode.time_fraction(),
		"photos": mode.screenshot_count(),
		"last": mode.last_screenshot_path(),
		"announce": mode.announce_count(),
		"hint": mode.hint_text(),
		"environment": mode.environment_snapshot(),
	}
	var copy_result: Dictionary = mode.copy_settings()
	var export_result: Dictionary = mode.export_settings()
	var after := {
		"active": mode.is_active(),
		"filter": mode.filter_id(),
		"fov": mode.fov(),
		"tilt": mode.tilt(),
		"time": mode.time_fraction(),
		"photos": mode.screenshot_count(),
		"last": mode.last_screenshot_path(),
		"announce": mode.announce_count(),
		"hint": mode.hint_text(),
		"environment": mode.environment_snapshot(),
	}
	readonly_ok = _check(["readonly", "copy", "export"],
		before == after \
		and _dir_file_count(BASE_DIR.path_join("photos")) == shots_before \
		and str(copy_result.get("status", "")) == "unavailable" \
		and str(export_result.get("status", "")) == "exported",
		"readonly.active_actions") and readonly_ok
	mode.exit()
	await get_tree().process_frame
	var closed_copy: Dictionary = mode.copy_settings()
	var closed_export: Dictionary = mode.export_settings()
	empty_ok = _check(["empty"], str(closed_copy.get("status", "")) == "closed" \
		and str(closed_export.get("status", "")) == "closed" \
		and not mode.actions_enabled() \
		and not mode.copy_button().is_visible_in_tree() \
		and not mode.export_button().is_visible_in_tree() \
		and mode.export_text().is_empty(), "empty.after_exit") and empty_ok
	# Hidden overlay refuses even while the mode is active.
	mode.enter()
	await get_tree().process_frame
	var root = mode.get("_root")
	root.visible = false
	var hidden: Dictionary = mode.copy_settings()
	empty_ok = _check(["empty"], str(hidden.get("status", "")) == "hidden" \
		and str(hidden.get("text", "x")).is_empty() \
		and not mode.copy_enabled() and not mode.export_enabled(),
		"empty.hidden_refusal") and empty_ok
	root.visible = true
	mode.exit()
	_check("readonly", readonly_ok, "readonly.snapshot")
	_check("empty", empty_ok, "empty.group")


func _dir_file_count(path: String) -> int:
	var dir := DirAccess.open(path)
	if dir == null:
		return 0
	var count := 0
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != ".." and not dir.current_is_dir():
			count += 1
		entry = dir.get_next()
	dir.list_dir_end()
	return count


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
