extends Control

## Headless contract for City events summary Copy / Export TSV (Wave 93 Task 14).
## Uses a deterministic synthetic events_state payload to cover full-model
## export order beyond the six visible rows, effect fallbacks, TSV escaping,
## atomic export/overwrite/bounds/IO refusals, headless clipboard behavior,
## copy/export focus, pad/keyboard, EN/DE labels and bounded a11y without
## mutating the panel state.

const WorldI18n = preload("res://world_i18n.gd")
const EventsSummaryPanel = preload("res://events_summary_panel.gd")

var _checks := 0
var _failures: PackedStringArray = []


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _event(id: int, kind: String, start_day: int, end_day: int, extra: Dictionary = {}) -> Dictionary:
	var row := {
		"id": id,
		"kind": kind,
		"start_day": start_day,
		"end_day": end_day,
		"duration_days": end_day - start_day,
	}
	for key in extra:
		row[key] = extra[key]
	return row


func _payload() -> Dictionary:
	return {
		"ok": true,
		"day": 10,
		"active": [
			_event(5, "fair", 9, 14, {"cost": 120.5, "happiness_per_day": 1.25, "attendance_total": 42, "days_elapsed": 1}),
			_event(2, "market", 7, 12, {"cost": 50, "happiness_per_day": 0.5, "attendance_total": 17, "days_elapsed": 3}),
			_event(1, "market", 8, 12, {"cost": 30, "happiness_per_day": 0.25, "attendance_total": 9, "days_elapsed": 2}),
		],
		"upcoming": [
			_event(9, "fair", 20, 23, {"cost": 80, "happiness_per_day": 1.0}),
			_event(7, "zeta\t\"tab\"", 15, 17, {"cost": "bad", "happiness_per_day": -1}),
			_event(8, "market", 12, 13),
			_event(4, "market", 12, 14, {"happiness_total": 3.5}),
			_event(3, "fair", 12, 13, {"cost": 0, "happiness_per_day": 0}),
			_event(6, "market", 18, 20),
		],
	}


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var order_ok := true
	var cap_ok := true
	var escape_ok := true
	var refuse_ok := true
	var focus_ok := true
	var i18n_ok := true
	var i18n = WorldI18n.new("en")
	var panel = EventsSummaryPanel.new()
	panel.name = "EventsSummaryExportPanel"
	add_child(panel)
	panel.configure(i18n)
	var base := OS.get_user_data_dir().path_join("events_summary_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	panel.set_export_dir(base.path_join("default"))
	panel.refresh(_payload())
	await get_tree().process_frame

	# Visible rows remain capped at six while export includes all nine events.
	cap_ok = _check(panel.row_count() == 6, "cap.visible_rows") and cap_ok
	order_ok = _check(panel.actions_visible(), "actions.visible") and order_ok
	order_ok = _check(not panel.copy_button().disabled and not panel.export_button().disabled,
		"actions.enabled") and order_ok
	order_ok = _check(panel.copy_button().focus_mode == Control.FOCUS_ALL
		and panel.export_button().focus_mode == Control.FOCUS_ALL, "actions.focus_mode") and order_ok

	var rows := panel.export_rows()
	order_ok = _check(rows.size() == 9, "rows.total") and order_ok
	order_ok = _check(str(rows[0][2]) == "2" and str(rows[1][2]) == "1"
		and str(rows[2][2]) == "5", "rows.active_order") and order_ok
	order_ok = _check(str(rows[3][2]) == "3" and str(rows[4][2]) == "8"
		and str(rows[5][2]) == "4" and str(rows[6][2]) == "7"
		and str(rows[7][2]) == "6" and str(rows[8][2]) == "9", "rows.upcoming_order") and order_ok
	# Effect fallbacks: upcoming attendance is dash; bad cost/happiness are dash;
	# missing cost is dash rather than fabricated zero.
	order_ok = _check(str(rows[0][7]) == "17" and str(rows[0][8]) == "50"
		and str(rows[0][9]) == "0.50" and str(rows[1][7]) == "9"
		and str(rows[1][8]) == "30" and str(rows[1][9]) == "0.25",
		"rows.effects_active") and order_ok
	order_ok = _check(str(rows[5][7]) == panel.NOT_AVAILABLE
		and str(rows[5][8]) == panel.NOT_AVAILABLE
		and str(rows[5][9]) == panel.NOT_AVAILABLE, "rows.effects_fallback") and order_ok
	order_ok = _check(str(rows[5][10]) == "3.50" and str(rows[3][8]) == "0"
		and str(rows[3][10]) == "0.00", "rows.zero_and_total") and order_ok
	var text_before := panel.export_text()
	order_ok = _check(text_before.contains("\t") and text_before.ends_with("\n"), "text.shape") and order_ok
	order_ok = _check(text_before.contains("\\t") or text_before.contains("Zeta"),
		"text.fallback_kind") and order_ok
	escape_ok = _check(panel.tsv_escape("a\tb") == "\"a\tb\""
		and panel.tsv_escape("a\"b") == "\"a\"\"b\""
		and panel.tsv_escape("a\nb") == "\"a\nb\""
		and panel.tsv_escape("plain") == "plain", "tsv.escape") and escape_ok
	escape_ok = _check(text_before.contains("\"Zeta \"\"tab\"\"\""),
		"text.escaped_kind") and escape_ok

	# Copy is exact and non-mutating; Ctrl+C routes while action focus is held.
	var state_before := JSON.stringify(panel.state())
	panel.focus_copy()
	var copy_result: Dictionary = panel.copy_events()
	copy_ok = _check(bool(copy_result.get("ok", false))
		and str(copy_result.get("text", "")) == text_before
		and panel.last_copied_text() == text_before, "copy.exact") and copy_ok
	copy_ok = _check(str(copy_result.get("status", "")) in ["copied", "unavailable"]
		and int(copy_result.get("rows", 0)) == 9
		and panel.last_announcement() == panel.status_text()
		and panel.last_announcement_kind() == "copy", "copy.status") and copy_ok
	copy_ok = _check(panel.handle_key(KEY_C, false, true)
		and panel.copy_requests() == 2, "copy.ctrl_c") and copy_ok
	copy_ok = _check(JSON.stringify(panel.state()) == state_before, "copy.state_unchanged") and copy_ok

	# Export is atomic, deterministic, overwrites and accepts a directory target.
	var target := base.path_join("out").path_join("events_summary.tsv")
	var exported: Dictionary = panel.export_events(target)
	export_ok = _check(bool(exported.get("ok", false))
		and bool(exported.get("written", false))
		and int(exported.get("rows", 0)) == 9, "export.ok") and export_ok
	export_ok = _check(FileAccess.file_exists(target)
		and FileAccess.get_file_as_string(target) == text_before
		and not FileAccess.file_exists(target + ".tmp"), "export.content") and export_ok
	export_ok = _check(panel.last_exported_text() == text_before
		and panel.last_export_path() == ProjectSettings.globalize_path(target)
		and panel.last_announcement_kind() == "export", "export.accessors") and export_ok
	var second: Dictionary = panel.export_events(target)
	export_ok = _check(bool(second.get("ok", false))
		and FileAccess.get_file_as_string(target) == text_before, "export.overwrite") and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = panel.export_events(dir_target)
	export_ok = _check(bool(dir_result.get("ok", false))
		and FileAccess.file_exists(dir_target.path_join("events_summary.tsv")),
		"export.dir_target") and export_ok
	export_ok = _check(JSON.stringify(panel.state()) == state_before
		and panel.export_requests() == 3, "export.state_and_requests") and export_ok

	# Caps and IO failure refuse before touching final files.
	panel.set_export_bounds(8, 1_048_576)
	var too_many_path := base.path_join("too_many.tsv")
	var too_many: Dictionary = panel.export_events(too_many_path)
	export_ok = _check(str(too_many.get("status", "")) == "too_large"
		and not FileAccess.file_exists(too_many_path)
		and not FileAccess.file_exists(too_many_path + ".tmp"), "export.rows_cap") and export_ok
	panel.set_export_bounds(0, 8)
	var too_big: Dictionary = panel.export_events(base.path_join("too_big.tsv"))
	export_ok = _check(str(too_big.get("status", "")) == "too_large", "export.bytes_cap") and export_ok
	panel.set_export_bounds(0, 0)
	var blocked_parent := base.path_join("blocked_parent")
	var block := FileAccess.open(blocked_parent, FileAccess.WRITE)
	if block != null:
		block.store_string("not a directory")
		block.close()
	var failed: Dictionary = panel.export_events(blocked_parent.path_join("x.tsv"))
	export_ok = _check(str(failed.get("status", "")) == "failed"
		and not str(failed.get("error", "")).is_empty()
		and not bool(failed.get("written", true)), "export.io_failure") and export_ok

	# Empty and unavailable models hide actions and refuse without writing.
	panel.refresh({"ok": true, "day": 1, "active": [], "upcoming": []})
	refuse_ok = _check(not panel.actions_visible(), "empty.actions_hidden") and refuse_ok
	var empty_copy: Dictionary = panel.copy_events()
	var empty_export: Dictionary = panel.export_events(base.path_join("empty.tsv"))
	refuse_ok = _check(str(empty_copy.get("status", "")) == "empty"
		and str(empty_export.get("status", "")) == "empty"
		and not bool(empty_export.get("written", true))
		and not FileAccess.file_exists(base.path_join("empty.tsv")), "empty.refusal") and refuse_ok
	panel.refresh({"ok": false})
	refuse_ok = _check(not panel.actions_visible(), "unavailable.actions_hidden") and refuse_ok
	var unavailable_export: Dictionary = panel.export_events(base.path_join("unavailable.tsv"))
	refuse_ok = _check(str(unavailable_export.get("status", "")) == "unavailable"
		and not bool(unavailable_export.get("written", true)), "unavailable.refusal") and refuse_ok

	# Focus, keyboard and pad switch/activate Copy/Export.
	panel.refresh(_payload())
	await get_tree().process_frame
	focus_ok = _check(panel.focus_copy() and panel.focused_action() == "copy",
		"focus.copy") and focus_ok
	focus_ok = _check(panel.handle_key(KEY_RIGHT) and panel.focused_action() == "export",
		"key.right_export") and focus_ok
	focus_ok = _check(panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"pad.left_copy") and focus_ok
	focus_ok = _check(panel.action_focus_neighbors_ok(), "focus.neighbors") and focus_ok
	var before_copy := panel.copy_requests()
	focus_ok = _check(panel.handle_key(KEY_ENTER)
		and panel.copy_requests() == before_copy + 1, "key.enter_copy") and focus_ok
	var before_export := panel.export_requests()
	focus_ok = _check(panel.focus_export() and panel.handle_pad("ui_accept")
		and panel.export_requests() == before_export + 1, "pad.accept_export") and focus_ok
	focus_ok = _check(panel.handle_pad("ui_up") and panel.has_row_focus(),
		"pad.up_rows") and focus_ok
	focus_ok = _check(panel.handle_accept(), "row.accept_still_works") and focus_ok

	# EN/DE labels, headers, status and bounded a11y copy.
	var en_copy := panel.copy_button().text
	var en_export := panel.export_button().text
	var en_header: Array = panel.export_columns()
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(_payload())
	await get_tree().process_frame
	i18n_ok = _check(panel.copy_button().text != en_copy
		and panel.export_button().text != en_export
		and not panel.copy_button().text.contains("!base.ui.")
		and not panel.export_button().text.contains("!base.ui."), "i18n.de_labels") and i18n_ok
	i18n_ok = _check(panel.export_columns() != en_header
		and not panel.export_text().contains("!base.ui.")
		and not panel.status_text().contains("!base.ui."), "i18n.de_export") and i18n_ok
	var snap: Dictionary = panel.accessibility_snapshot()
	var a11y_ok := true
	for key in ["copy", "copy_desc", "export", "export_desc", "status", "title", "summary", "live"]:
		var value = snap.get(key, "")
		var text := str(value.get("name", "")) if value is Dictionary else str(value)
		if text.is_empty() or text.contains("!base.ui."):
			a11y_ok = false
			_failures.append("a11y.%s" % key)
	i18n_ok = _check(a11y_ok, "i18n.de_a11y") and i18n_ok
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(_payload())
	await get_tree().process_frame
	i18n_ok = _check(panel.copy_button().text == en_copy
		and panel.export_button().text == en_export
		and panel.export_columns() == en_header, "i18n.en_restore") and i18n_ok

	_remove_tree(base)
	_report(copy_ok, export_ok, order_ok, cap_ok, escape_ok, refuse_ok, focus_ok, i18n_ok)


func _report(copy_ok: bool, export_ok: bool, order_ok: bool, cap_ok: bool,
		escape_ok: bool, refuse_ok: bool, focus_ok: bool, i18n_ok: bool) -> void:
	var flags := {
		"copy": 1 if copy_ok else 0, "export": 1 if export_ok else 0,
		"order": 1 if order_ok else 0, "cap": 1 if cap_ok else 0,
		"escape": 1 if escape_ok else 0, "refuse": 1 if refuse_ok else 0,
		"focus": 1 if focus_ok else 0, "i18n": 1 if i18n_ok else 0,
	}
	if _failures.is_empty():
		print(
			"EVENTS_SUMMARY_EXPORT status=ok checks=%d copy=%d export=%d order=%d cap=%d escape=%d refuse=%d focus=%d i18n=%d"
			% [_checks, flags["copy"], flags["export"], flags["order"], flags["cap"],
				flags["escape"], flags["refuse"], flags["focus"], flags["i18n"]]
		)
		print("EVENTS_SUMMARY_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("EVENTS_SUMMARY_EXPORT_FAIL %s" % failure)
	print("EVENTS_SUMMARY_EXPORT status=failed checks=%d" % _checks)
	print("EVENTS_SUMMARY_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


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
