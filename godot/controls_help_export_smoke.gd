extends Node

## Headless contract for the in-game controls help overlay's Copy / Export TSV
## (docs/94 §24).
##
## Instantiates the real `controls_help.gd`, then asserts:
##   - every modeled row exports in render order (group → row), independent of
##     scroll offset and focus, with a localized six-column header;
##   - action ids are stable and unique, pad rows resolve live gamepad labels,
##     and pad-less rows keep `—` plus the localized Missing reason;
##   - TSV escaping covers tabs, newlines, carriage returns, quotes, and
##     backslashes;
##   - copy records the exact text in headless mode and reports the clipboard
##     unavailable honestly;
##   - export is atomic and deterministic (`controls_help.tsv`, `.tmp` +
##     rename), overwrites, accepts a directory target, and refuses
##     empty/unavailable/oversized/failed writes without clobbering files;
##   - Tab/Shift+Tab, Enter/Space, pad A/Left/Right/B and the buttons form the
##     focus ring while Up/Down still scroll;
##   - EN/DE/pseudo labels, headers, status, and a11y text stay bounded and
##     translated;
##   - input bindings and the overlay model stay untouched.
##
## Prints:
##   CONTROLS_HELP_EXPORT status=ok checks=<n> copy=1 export=1 order=1 escape=1 refuse=1 focus=1 i18n=1 readonly=1

const ControlsHelp = preload("res://controls_help.gd")
const InputBindings = preload("res://input_bindings.gd")
const WorldI18n = preload("res://world_i18n.gd")

const EXPECTED_ROWS := 45
const EXPORT_DIR := "user://controls_help_export_smoke_exports"
const FAILURE_DIR := "user://controls_help_export_smoke_fail"
const A11Y_MAX := 160

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _run() -> void:
	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)

	var i18n = WorldI18n.new("en")
	var overlay = ControlsHelp.new()
	add_child(overlay)
	await get_tree().process_frame
	overlay.configure(i18n)
	overlay.set_export_dir(EXPORT_DIR)

	_check(overlay.open(), "open.ok")
	_check(overlay.is_open(), "open.is_open")
	_check(overlay.row_count() == EXPECTED_ROWS, "rows.count")
	_check(overlay.group_ids() == ["movement", "build", "simulation", "system"], "rows.groups")

	# --- UI, paths, and the deterministic full model ---------------------
	var copy_btn: Button = overlay.copy_button()
	var export_btn: Button = overlay.export_button()
	_check(
		copy_btn != null and copy_btn.focus_mode == Control.FOCUS_ALL
		and not copy_btn.disabled and not copy_btn.text.is_empty(),
		"ui.copy"
	)
	_check(
		export_btn != null and export_btn.focus_mode == Control.FOCUS_ALL
		and not export_btn.disabled and not export_btn.text.is_empty(),
		"ui.export"
	)
	_check(not overlay.status_visible() and overlay.status_text() == "", "ui.status_hidden")
	_check(overlay.export_filename() == "controls_help.tsv", "path.filename")
	overlay.set_export_dir("")
	_check(overlay.export_path() == "user://exports/controls_help.tsv", "path.default")
	overlay.set_export_dir(EXPORT_DIR)
	var export_abs := ProjectSettings.globalize_path(overlay.export_path())
	_check(export_abs.is_absolute_path(), "path.abs")

	var columns: Array = overlay.export_columns()
	_check(
		columns == ["Group", "Action", "ID", "Keyboard", "Gamepad", "Missing"],
		"columns.en"
	)
	var rows: Array = overlay.visible_export_rows()
	_check(rows.size() == EXPECTED_ROWS, "export_rows.count")
	_check(
		str(rows[0][0]) == "Movement" and str(rows[0][2]) == "move",
		"rows.first"
	)
	_check(str(rows[rows.size() - 1][2]) == "mayor", "rows.last")
	var ids: Array = []
	for row in rows:
		ids.append(str(row[2]))
	_check(_unique(ids).size() == ids.size(), "rows.unique_ids")
	var move_row: Array = _row_fields(overlay.reference_text(), "move")
	var bulldoze_row: Array = _row_fields(overlay.reference_text(), "bulldoze")
	_check(
		str(move_row[4]) == "—"
		and str(move_row[5]) == "gamepad binding unavailable",
		"rows.missing_reason"
	)
	_check(
		not str(bulldoze_row[4]).is_empty() and str(bulldoze_row[4]) != "—"
		and str(bulldoze_row[5]) == "",
		"rows.pad_value"
	)

	var text: String = overlay.reference_text()
	_check(text.ends_with("\n") and not text.contains("\r"), "text.newlines")
	var lines: PackedStringArray = text.split("\n", true)
	_check(lines.size() == EXPECTED_ROWS + 2, "text.lines")
	_check(
		str(lines[0]) == "Group\tAction\tID\tKeyboard\tGamepad\tMissing",
		"text.header"
	)
	var shape_ok := true
	for index in range(1, EXPECTED_ROWS + 1):
		var fields := str(lines[index]).split("\t")
		if fields.size() != 6:
			shape_ok = false
			break
		for column in [0, 1, 2, 3]:
			if str(fields[column]).strip_edges().is_empty():
				shape_ok = false
				break
	_check(shape_ok, "text.row_shape")

	# Order is render order and ignores scroll/focus.
	var scroll_saved: int = overlay.scroll_offset()
	overlay._scroll.scroll_vertical = 200
	_check(overlay.reference_text() == text, "order.scroll_independent")
	overlay._scroll.scroll_vertical = scroll_saved
	overlay.focus_export()
	_check(overlay.reference_text() == text, "order.focus_independent")
	overlay._focus_target("root")

	# --- TSV escaping and bounds helpers --------------------------------
	_check(overlay.tsv_escape("plain") == "plain", "escape.plain")
	_check(overlay.tsv_escape("a\tb") == "\"a\tb\"", "escape.tab")
	_check(overlay.tsv_escape("q\"r") == "\"q\"\"r\"", "escape.quote")
	_check(overlay.tsv_escape("line\nbreak") == "\"line\nbreak\"", "escape.newline")
	_check(overlay.tsv_escape("cr\rhere") == "\"cr\rhere\"", "escape.cr")
	_check(overlay.tsv_escape("back\\slash") == "back\\\\slash", "escape.backslash")
	_check(
		overlay.format_tsv(["H\t1", "H2"], [["a\tb", "q\"r"], ["line\nbreak", ""]])
		== "\"H\t1\"\tH2\n\"a\tb\"\t\"q\"\"r\"\n\"line\nbreak\"\t",
		"escape.format"
	)
	var limits: Dictionary = overlay.export_limits()
	_check(
		int(limits.get("rows", 0)) == 1024 and int(limits.get("bytes", 0)) == 1048576,
		"bounds.limits"
	)
	_check(overlay.export_within_bounds(["A"], [["x"]]), "bounds.ok")
	_check(not overlay.export_within_bounds([], [["x"]]), "bounds.no_columns")
	_check(not overlay.export_within_bounds(["A"], []), "bounds.no_rows")
	var too_many_rows: Array = []
	for _index in int(limits.get("rows", 0)) + 1:
		too_many_rows.append(["x"])
	_check(not overlay.export_within_bounds(["A"], too_many_rows), "bounds.rows")
	_check(
		not overlay.export_within_bounds(["A"], [["x".repeat(int(limits.get("bytes", 0)) + 1)]]),
		"bounds.bytes"
	)
	_check(overlay.build_export_text([], []) == "", "bounds.empty_text")

	# --- copy -----------------------------------------------------------
	var input_sig := _input_signature()
	var copy_before: int = overlay.copy_requests()
	var copied: Dictionary = overlay.copy_reference()
	_check(overlay.copy_requests() == copy_before + 1, "copy.requests")
	_check(bool(copied.get("ok", false)) and str(copied.get("text", "")) == text, "copy.text")
	_check(
		str(copied.get("status", "")) == "unavailable"
		and not bool(copied.get("written", true))
		and not bool(copied.get("clipboard", true))
		and str(copied.get("reason", "")) == "headless",
		"copy.headless"
	)
	_check(int(copied.get("rows", -1)) == EXPECTED_ROWS, "copy.rows")
	_check(overlay.last_copied_text() == text, "copy.last_text")
	_check(
		overlay.status_visible()
		and overlay.status_text() == "Clipboard unavailable; 45 controls recorded.",
		"copy.status"
	)
	_check(
		overlay.last_announcement_kind() == "copy"
		and overlay.last_announcement() == overlay.status_text(),
		"copy.announce"
	)

	# --- export ---------------------------------------------------------
	var export_before: int = overlay.export_requests()
	var exported: Dictionary = overlay.export_reference()
	_check(overlay.export_requests() == export_before + 1, "export.requests")
	_check(
		bool(exported.get("ok", false))
		and str(exported.get("status", "")) == "exported"
		and bool(exported.get("written", false)),
		"export.result"
	)
	_check(
		str(exported.get("path", "")) == export_abs
		and str(exported.get("file", "")) == overlay.export_path(),
		"export.path"
	)
	_check(FileAccess.file_exists(export_abs), "export.file_exists")
	var file_text: String = FileAccess.get_file_as_string(export_abs)
	_check(
		file_text == text and file_text == overlay.last_exported_text(),
		"export.content"
	)
	_check(
		int(exported.get("bytes", -1)) == file_text.to_utf8_buffer().size(),
		"export.bytes"
	)
	_check(
		overlay.last_export_path() == export_abs
		and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.no_tmp"
	)
	_check(
		overlay.status_text() == "Exported 45 controls to controls_help.tsv.",
		"export.status"
	)
	_check(
		overlay.last_announcement_kind() == "export"
		and overlay.last_announcement() == overlay.status_text(),
		"export.announce"
	)
	var repeat: Dictionary = overlay.export_reference()
	_check(
		bool(repeat.get("ok", false))
		and FileAccess.get_file_as_string(export_abs) == text,
		"export.deterministic"
	)
	var dir_target := ProjectSettings.globalize_path(EXPORT_DIR).path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_export: Dictionary = overlay.export_reference(dir_target)
	_check(
		bool(dir_export.get("ok", false))
		and FileAccess.file_exists(dir_target.path_join("controls_help.tsv")),
		"export.dir_target"
	)
	overlay.export_reference(export_abs)

	# --- refusals: bounds, IO, unavailable, empty ------------------------
	var bytes_before: PackedByteArray = FileAccess.get_file_as_bytes(export_abs)
	overlay.set_export_bounds(EXPECTED_ROWS - 1, 1048576)
	var oversize_rows: Dictionary = overlay.export_reference()
	_check(
		str(oversize_rows.get("status", "")) == "too_large"
		and not bool(oversize_rows.get("written", true))
		and str(oversize_rows.get("path", "x")).is_empty(),
		"bounds.rows_refused"
	)
	_check(
		overlay.status_text() == "Controls list too large to export.",
		"bounds.rows_status"
	)
	overlay.set_export_bounds(0, 64)
	_check(str(overlay.export_reference().get("status", "")) == "too_large", "bounds.bytes_refused")
	_check(
		FileAccess.get_file_as_bytes(export_abs) == bytes_before
		and not FileAccess.file_exists(export_abs + ".tmp"),
		"bounds.preserve"
	)
	overlay.set_export_bounds(0, 0)
	_check(
		int(overlay.export_limits().get("rows", 0)) == 1024
		and int(overlay.export_limits().get("bytes", 0)) == 1048576,
		"bounds.reset"
	)

	var failure_abs := ProjectSettings.globalize_path(FAILURE_DIR)
	DirAccess.make_dir_recursive_absolute(failure_abs)
	var blocker := failure_abs.path_join("blocker")
	var blocker_file := FileAccess.open(blocker, FileAccess.WRITE)
	if blocker_file != null:
		blocker_file.store_string("x")
		blocker_file.close()
	var failure_target := blocker.path_join("controls_help.tsv")
	var failed: Dictionary = overlay.export_reference(failure_target)
	_check(
		str(failed.get("status", "")) == "failed"
		and not str(failed.get("error", "")).is_empty()
		and not bool(failed.get("written", true)),
		"failure.result"
	)
	_check(
		overlay.status_text() == "Export failed: %s." % str(failed.get("error", "")),
		"failure.status"
	)
	_check(
		not FileAccess.file_exists(failure_target)
		and not FileAccess.file_exists(failure_target + ".tmp"),
		"failure.no_partial"
	)

	var bare = ControlsHelp.new()
	var unavailable: Dictionary = bare.export_reference()
	_check(
		str(unavailable.get("status", "")) == "unavailable"
		and not bool(unavailable.get("written", true))
		and str(unavailable.get("path", "x")).is_empty(),
		"unavailable.result"
	)
	_check(bare.status_text() == "Export unavailable.", "unavailable.status")
	bare.free()

	var empty = ControlsHelp.new()
	add_child(empty)
	await get_tree().process_frame
	empty.configure(i18n)
	empty.set_export_dir(EXPORT_DIR.path_join("empty"))
	empty._row_nodes.clear()
	var empty_copy: Dictionary = empty.copy_reference()
	_check(
		str(empty_copy.get("status", "")) == "empty"
		and int(empty_copy.get("rows", -1)) == 0
		and str(empty_copy.get("text", "x")).is_empty(),
		"empty.copy"
	)
	_check(empty.status_text() == "No controls to copy.", "empty.copy_status")
	var empty_export: Dictionary = empty.export_reference()
	_check(
		str(empty_export.get("status", "")) == "empty"
		and not bool(empty_export.get("written", true))
		and str(empty_export.get("path", "x")).is_empty(),
		"empty.export"
	)
	_check(
		not DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(EXPORT_DIR.path_join("empty"))
		),
		"empty.no_dir"
	)
	empty.queue_free()
	await get_tree().process_frame

	# --- focus ring: Tab/Shift+Tab, Enter/Space, pad, scroll -------------
	overlay._focus_target("root")
	_check(overlay.focused_target() == "root", "focus.start")
	_check(overlay.handle_key(KEY_TAB), "focus.tab_copy")
	_check(overlay.focused_target() == "copy" and overlay.copy_has_focus(), "focus.at_copy")
	var copy_req: int = overlay.copy_requests()
	_check(overlay.handle_key(KEY_ENTER), "focus.enter")
	_check(
		overlay.copy_requests() == copy_req + 1 and overlay.copy_has_focus(),
		"focus.enter_copies"
	)
	_check(overlay.handle_key(KEY_SPACE), "focus.space")
	_check(overlay.copy_requests() == copy_req + 2, "focus.space_copies")
	_check(overlay.handle_joy_button(JOY_BUTTON_DPAD_RIGHT), "focus.pad_right")
	_check(
		overlay.focused_target() == "export" and overlay.export_has_focus(),
		"focus.at_export"
	)
	var export_req: int = overlay.export_requests()
	_check(overlay.handle_joy_button(JOY_BUTTON_A), "focus.pad_a")
	_check(overlay.export_requests() == export_req + 1, "focus.a_exports")
	_check(overlay.handle_key(KEY_TAB), "focus.tab_root")
	_check(overlay.focused_target() == "root", "focus.at_root")
	_check(overlay.handle_joy_button(JOY_BUTTON_A), "focus.root_a")
	_check(overlay.focused_target() == "copy", "focus.root_a_copy")
	_check(overlay.handle_key(KEY_TAB, true), "focus.shift_tab")
	_check(overlay.focused_target() == "root", "focus.shift_tab_root")
	_check(overlay.focus_export(), "focus.export_helper")
	var scroll_before: int = overlay.scroll_offset()
	_check(overlay.handle_key(KEY_DOWN), "focus.down_scroll")
	_check(
		overlay.scroll_offset() >= scroll_before and overlay.export_has_focus(),
		"focus.down_keeps_focus"
	)
	_check(overlay.handle_key(KEY_UP), "focus.up_scroll")
	_check(overlay.handle_joy_button(JOY_BUTTON_B), "focus.close_b")
	_check(not overlay.is_open() and overlay.focused_target() == "", "focus.closed")
	overlay.open()

	# --- EN / DE / pseudo labels, headers, status, a11y ------------------
	var en_copy: String = copy_btn.text
	var en_export: String = export_btn.text
	var en_header: Array = overlay.export_columns()
	i18n.set_locale("de")
	overlay.configure(i18n)
	_check(
		copy_btn.text != en_copy and not copy_btn.text.contains("!base."),
		"i18n.de_copy"
	)
	_check(
		export_btn.text != en_export and not export_btn.text.contains("!base."),
		"i18n.de_export"
	)
	var de_columns: Array = overlay.export_columns()
	_check(
		de_columns != en_header and str(de_columns[0]) == "Gruppe",
		"i18n.de_header"
	)
	var de_text: String = overlay.reference_text()
	var de_move: Array = _row_fields(de_text, "move")
	_check(
		not de_text.contains("!base.ui.")
		and de_text.contains("Bewegung\t")
		and str(de_move[5]) == "Gamepad-Belegung nicht verfügbar",
		"i18n.de_text"
	)
	overlay.copy_reference()
	_check(
		overlay.status_text().contains("Zwischenablage")
		and not overlay.status_text().contains("!base."),
		"i18n.de_copy_status"
	)
	overlay.export_reference()
	_check(
		overlay.status_text().contains("exportiert")
		and not overlay.status_text().contains("!base."),
		"i18n.de_export_status"
	)
	_check(_a11y_ok(overlay.accessibility_snapshot(), true), "i18n.de_a11y")

	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.controls."):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	i18n.set_override_table(pseudo_table)
	overlay.configure(i18n)
	_check(_a11y_ok(overlay.accessibility_snapshot(), false), "pseudo.a11y_bounds")
	overlay.copy_reference()
	_check(
		overlay.status_text().length() <= A11Y_MAX
		and not overlay.status_text().contains("!base."),
		"pseudo.status_bounded"
	)
	i18n.set_override_table({})
	i18n.set_locale("en")
	overlay.configure(i18n)
	_check(
		copy_btn.text == en_copy
		and export_btn.text == en_export
		and overlay.export_columns() == en_header,
		"i18n.en_restore"
	)

	# --- read-only and cleanup ------------------------------------------
	_check(_input_signature() == input_sig, "readonly.input")
	_check(overlay.row_count() == EXPECTED_ROWS, "readonly.rows")
	var no_tmp := true
	var export_dir := DirAccess.open(ProjectSettings.globalize_path(EXPORT_DIR))
	if export_dir != null:
		export_dir.list_dir_begin()
		var entry := export_dir.get_next()
		while entry != "":
			if str(entry).ends_with(".tmp"):
				no_tmp = false
			entry = export_dir.get_next()
		export_dir.list_dir_end()
	_check(no_tmp, "readonly.no_tmp")
	overlay.close()

	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)
	_report()


func _report() -> void:
	if _failures.is_empty():
		print(
			"CONTROLS_HELP_EXPORT status=ok checks=%d copy=1 export=1 order=1 escape=1 refuse=1 focus=1 i18n=1 readonly=1"
			% _checks
		)
		print("CONTROLS_HELP_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("CONTROLS_HELP_EXPORT_FAIL %s" % failure)
	print("CONTROLS_HELP_EXPORT status=failed checks=%d" % _checks)
	print("CONTROLS_HELP_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _row_fields(text: String, id: String) -> Array:
	for line in text.split("\n"):
		var fields := str(line).split("\t")
		if fields.size() >= 3 and str(fields[2]) == id:
			return fields
	return []


func _unique(values: Array) -> Array:
	var seen := {}
	var unique: Array = []
	for value in values:
		if not seen.has(value):
			seen[value] = true
			unique.append(value)
	return unique


func _a11y_ok(snapshot: Dictionary, expect_status: bool) -> bool:
	for field in ["copy", "copy_desc", "export", "export_desc"]:
		var value := str(snapshot.get(field, "")).strip_edges()
		if value.is_empty() or value.length() > A11Y_MAX or value.contains("!base."):
			return false
	var status := str(snapshot.get("status", "")).strip_edges()
	if expect_status and (
		status.is_empty() or status.length() > A11Y_MAX or status.contains("!base.")
	):
		return false
	var status_desc := str(snapshot.get("status_desc", "")).strip_edges()
	if status_desc.length() > A11Y_MAX or status_desc.contains("!base."):
		return false
	var title: Dictionary = snapshot.get("title", {})
	if str(title.get("name", "")).is_empty() \
			or str(title.get("description", "")).length() > A11Y_MAX:
		return false
	for group in snapshot.get("groups", []):
		var entry: Dictionary = group
		if str(entry.get("name", "")).is_empty() \
				or str(entry.get("description", "")).is_empty() \
				or str(entry.get("description", "")).length() > A11Y_MAX \
				or str(entry.get("description", "")).contains("!base."):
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


func _input_signature() -> String:
	var parts := PackedStringArray()
	var snapshot: Dictionary = InputBindings.snapshot()
	parts.append("scheme=" + str(snapshot.get("scheme", "")))
	for action in InputBindings.ACTIONS:
		parts.append("move:%s=%d" % [str(action), InputBindings.key_for(str(action))])
	for action in InputBindings.ACTION_SET:
		parts.append("act:%s=%d" % [str(action), InputBindings.key_for_action(str(action))])
	for action in InputBindings.PAD_ACTION_SET:
		parts.append("pad:%s=%d" % [str(action), InputBindings.pad_action_button(str(action))])
	var actions: Array = []
	for action in InputMap.get_actions():
		actions.append(str(action))
	actions.sort()
	for action in actions:
		var events := PackedStringArray()
		for event in InputMap.action_get_events(str(action)):
			if event is InputEventKey:
				var key_event := event as InputEventKey
				events.append("k:%d:%d" % [int(key_event.physical_keycode), int(key_event.keycode)])
			elif event is InputEventJoypadButton:
				events.append("j:%d" % int((event as InputEventJoypadButton).button_index))
		events.sort()
		parts.append("map:%s=%s" % [str(action), ",".join(events)])
	return "|".join(parts)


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
