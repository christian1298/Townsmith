extends Node

## Headless contract for the toast centre full-history Copy / Export TSV
## (docs/102). It drives the model directly for the export contract and the
## real world scene plus pause overlay for the focusable actions.
##
## Covered:
##   copy    - injectable clipboard seam records the exact TSV; the headless
##             and seam-refused paths report an honest unavailable status
##   export  - atomic `notifications.tsv` write under an injected directory,
##             deterministic overwrite, directory target, and IO refusal
##   full    - every modeled entry exports in deterministic newest-first order,
##             including rows hidden by the panel's filter/search/sort
##   escape  - tabs, newlines, quotes, and backslashes round-trip through TSV
##   absent  - a missing anchor (and other absent fields) render `—` with a
##             localized Missing reason instead of an invented value
##   empty   - an empty history refuses Copy/Export and creates no file
##   bounds  - 1,024-row / 1 MiB caps, tightened through the test hook, refuse
##             with honest `rows_cap` / `bytes_cap` reasons
##   focus   - Copy/Export join the history panel's closed focus ring
##   pad     - D-pad moves the ring and A/Enter/Space/click activate
##   i18n    - EN/DE headers and Missing reasons differ with no raw keys; the
##             pseudo expansion stays within the 120-character a11y bound
##   readonly- copy/export never mutate the bounded history, the world or save,
##             or the profile acknowledgement file
##
## Prints:
##   TOAST_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const ToastCenter = preload("res://toast_center.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")
const Profile = preload("res://profile.gd")

const PROFILE := "toast_export_smoke"
const EXPORT_DIR := "user://toast_export_smoke_exports"
const PANEL_EXPORT_DIR := "user://toast_export_smoke_panel"
const FAILURE_DIR := "user://toast_export_smoke_fail"
const A11Y_LIMIT := 120
const TOTAL_ROWS := 7
const SPECIAL_TAB := "Tab\there"
const SPECIAL_NEWLINE := "Line\nbreak"
const SPECIAL_QUOTE := "Quote \"q\""
const SPECIAL_BACKSLASH := "Back\\slash"
const ANCHOR := {"x": 12.5, "y": 3.0, "z": -7.25, "radius": 2.0}
const ANCHOR_CELL := "12.500,3.000,-7.250,2.000"

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _menu
var _center
var _i18n
var _clipboard_text := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	MenuSettings.apply_reduced_motion(true)
	_remove_dir(EXPORT_DIR)
	_remove_dir(PANEL_EXPORT_DIR)
	_remove_dir(FAILURE_DIR)
	_check(Profile.active_profile() == PROFILE, "profile.active")
	_i18n = WorldI18n.new("en")

	# --- deterministic model history -------------------------------------
	var model = ToastCenter.new()
	model.configure(_i18n)
	model.record("First info", "info", 10.0, {}, "system")
	model.record("Second warning", "warning", 20.0, ANCHOR, "construction")
	model.record("Third error", "error", 30.0, {}, "economy")
	model.record("Third error", "error", 30.0, {}, "economy")
	model.record(SPECIAL_TAB, "info", 40.0, {}, "citizens")
	model.record(SPECIAL_NEWLINE, "info", 50.0, {}, "multiplayer")
	model.record(SPECIAL_QUOTE, "warning", 60.0, {}, "system")
	model.record(SPECIAL_BACKSLASH, "info", 70.0, {}, "system")
	_check(model.size() == TOTAL_ROWS, "seed.count")
	var dedupe_count := 0
	for entry in model.entries():
		if str(entry.get("text", "")) == "Third error":
			dedupe_count = int(entry.get("count", 0))
	_check(dedupe_count == 2, "seed.dedupe")
	var payload_before := JSON.stringify(model.to_payload())

	# --- full deterministic order and tie-breaks -------------------------
	var ordered: Array = model.ordered_entries()
	_check(str(ordered[0].get("text", "")) == SPECIAL_BACKSLASH, "full.newest_first")
	_check(
		str(ordered[ordered.size() - 1].get("text", "")) == "First info",
		"full.oldest_last"
	)
	var tie = ToastCenter.new()
	tie.configure(_i18n)
	tie.restore([
		{"text": "old", "severity": "info", "at_seconds": 100.0, "seq": 9},
		{"text": "tie low seq", "severity": "info", "at_seconds": 700.0, "seq": 2},
		{"text": "tie high seq", "severity": "info", "at_seconds": 700.0, "seq": 7},
		{"text": "tie same seq", "severity": "info", "at_seconds": 700.0, "seq": 7},
	])
	var tie_order: Array = tie.ordered_entries()
	var tie_texts: PackedStringArray = PackedStringArray()
	for entry in tie_order:
		tie_texts.append(str(entry.get("text", "")))
	_check(
		tie_texts == PackedStringArray(
			["tie high seq", "tie same seq", "tie low seq", "old"]
		),
		"full.tie_breaks"
	)
	var rows: Array = model.export_rows()
	_check(rows.size() == TOTAL_ROWS, "full.row_count")
	var full_text: String = model.export_text()
	_check(full_text.ends_with("\n") and not full_text.contains("\r"), "full.lines")
	# One summary line, one header, one line per row, one literal newline inside
	# the quoted NEWLINE message, and the trailing newline.
	_check(
		full_text.count("\n") == TOTAL_ROWS + 3,
		"full.line_count"
	)
	for entry in model.entries():
		_check(
			full_text.contains(ToastCenter.escape_tsv(str(entry.get("text", "")))),
			"full.contains_%s" % str(entry.get("seq", 0))
		)

	# --- escaping --------------------------------------------------------
	_check(model.escape_tsv("plain") == "plain", "escape.plain")
	_check(model.escape_tsv("a\tb") == "\"a\tb\"", "escape.tab")
	_check(model.escape_tsv("q\"r") == "\"q\"\"r\"", "escape.quote")
	_check(
		model.escape_tsv("line\nbreak") == "\"line\nbreak\"",
		"escape.newline"
	)
	_check(model.escape_tsv("cr\rhere") == "\"cr\rhere\"", "escape.cr")
	_check(
		model.escape_tsv(SPECIAL_BACKSLASH) == "\"Back\\\\slash\"",
		"escape.backslash"
	)
	var formatted: String = model.format_tsv(
		["H\t1", "H2"],
		[["a\tb", "q\"r"], ["line\nbreak", ""]]
	)
	_check(
		formatted == "\"H\t1\"\tH2\n\"a\tb\"\t\"q\"\"r\"\n\"line\nbreak\"\t",
		"escape.format"
	)

	# --- absent fields render `—` plus a localized Missing reason --------
	var plain_row: Array = model.export_row(model.entries()[0])
	_check(
		str(plain_row[4]).begins_with("— [Missing: "),
		"absent.anchor_mark"
	)
	_check(
		str(plain_row[4]).contains("No camera location"),
		"absent.anchor_reason"
	)
	var anchored_row: Array = model.export_row(model.entries()[6])
	for entry in model.entries():
		if str(entry.get("text", "")) == "Second warning":
			anchored_row = model.export_row(entry)
	_check(str(anchored_row[4]) == ANCHOR_CELL, "absent.anchor_value")
	var hollow_row: Array = model.export_row({})
	var hollow_missing := 0
	for cell in hollow_row:
		if str(cell).begins_with("— [Missing: "):
			hollow_missing += 1
	_check(hollow_missing >= 5, "absent.many_cells")

	# --- copy: seam, headless fallback, refusal ---------------------------
	var copied: Dictionary = model.copy_export(
		func(text):
			_clipboard_text = text
			return true
	)
	_check(bool(copied.get("ok", false)), "copy.ok")
	_check(str(copied.get("status", "")) == "copied", "copy.status")
	_check(
		bool(copied.get("clipboard", false))
		and bool(copied.get("written", false))
		and _clipboard_text == full_text
		and model.last_copied_text() == full_text,
		"copy.seam_text"
	)
	_check(
		model.copy_status_text(copied) == "Copied %d notifications." % TOTAL_ROWS,
		"copy.status_text"
	)
	var headless_copy: Dictionary = model.copy_export()
	_check(
		bool(headless_copy.get("ok", false))
		and str(headless_copy.get("status", "")) == "unavailable"
		and str(headless_copy.get("reason", "")) == "headless"
		and not bool(headless_copy.get("written", true))
		and str(headless_copy.get("text", "")) == full_text
		and DisplayServer.get_name() == "headless",
		"copy.headless"
	)
	var refused: Dictionary = model.copy_export(func(_text): return false)
	_check(
		str(refused.get("status", "")) == "unavailable"
		and str(refused.get("reason", "")) == "seam_refused"
		and str(refused.get("text", "")) == full_text,
		"copy.seam_refused"
	)

	# --- export: atomic write, overwrite, directory, failure -------------
	model.set_export_dir(EXPORT_DIR)
	_check(model.export_filename() == "notifications.tsv", "export.filename")
	_check(
		model.export_path() == EXPORT_DIR.path_join("notifications.tsv"),
		"export.path"
	)
	var export_abs := ProjectSettings.globalize_path(model.export_path())
	var exported: Dictionary = model.export_tsv()
	_check(
		bool(exported.get("ok", false))
		and str(exported.get("status", "")) == "exported"
		and bool(exported.get("written", false))
		and str(exported.get("path", "")) == export_abs
		and int(exported.get("rows", -1)) == TOTAL_ROWS,
		"export.result"
	)
	_check(
		FileAccess.file_exists(export_abs)
		and FileAccess.get_file_as_string(export_abs) == full_text
		and model.last_exported_text() == full_text
		and model.last_export_path() == export_abs,
		"export.text"
	)
	_check(
		int(exported.get("bytes", -1)) == full_text.to_utf8_buffer().size()
		and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.atomic"
	)
	var repeat: Dictionary = model.export_tsv()
	_check(
		bool(repeat.get("ok", false))
		and FileAccess.get_file_as_string(export_abs) == full_text,
		"export.overwrite"
	)
	var dir_export: Dictionary = model.export_tsv(EXPORT_DIR)
	_check(
		bool(dir_export.get("ok", false))
		and str(dir_export.get("path", "")) == export_abs,
		"export.directory"
	)
	var failure_abs := ProjectSettings.globalize_path(FAILURE_DIR)
	DirAccess.make_dir_recursive_absolute(failure_abs)
	var blocker := failure_abs.path_join("blocker")
	var blocker_file := FileAccess.open(blocker, FileAccess.WRITE)
	if blocker_file != null:
		blocker_file.store_string("x")
		blocker_file.close()
	var fail_target := blocker.path_join("notifications.tsv")
	var failed: Dictionary = model.export_tsv(fail_target)
	var fail_reason := str(failed.get("reason", ""))
	_check(
		not bool(failed.get("ok", true))
		and str(failed.get("status", "")) == "failed"
		and ["mkdir_failed", "open_failed", "write_failed", "rename_failed"].has(
			fail_reason
		)
		and not bool(failed.get("written", true))
		and str(failed.get("path", "x")).is_empty(),
		"export.failure"
	)
	_check(
		not FileAccess.file_exists(fail_target)
		and not FileAccess.file_exists(fail_target + ".tmp")
		and FileAccess.get_file_as_string(export_abs) == full_text,
		"export.failure_preserve"
	)

	# --- empty history refuses without creating a file -------------------
	var empty = ToastCenter.new()
	empty.configure(_i18n)
	var empty_copy: Dictionary = empty.copy_export()
	_check(
		not bool(empty_copy.get("ok", true))
		and str(empty_copy.get("status", "")) == "empty"
		and int(empty_copy.get("rows", -1)) == 0
		and str(empty_copy.get("text", "x")).is_empty(),
		"empty.copy"
	)
	var empty_target := EXPORT_DIR.path_join("empty.tsv")
	var empty_export: Dictionary = empty.export_tsv(empty_target)
	_check(
		not bool(empty_export.get("ok", true))
		and str(empty_export.get("status", "")) == "empty"
		and not bool(empty_export.get("written", true))
		and not FileAccess.file_exists(ProjectSettings.globalize_path(empty_target)),
		"empty.export"
	)
	_check(
		empty.export_text() == ""
		and empty.build_export_text([], [["x"]]) == ""
		and empty.build_export_text(["A"], []) == "",
		"empty.text"
	)

	# --- bounds: row and byte caps with honest reasons --------------------
	model.set_export_bounds(2, 0)
	var row_capped: Dictionary = model.export_tsv()
	_check(
		str(row_capped.get("status", "")) == "too_large"
		and str(row_capped.get("reason", "")) == "rows_cap"
		and not bool(row_capped.get("written", true)),
		"bounds.rows"
	)
	model.set_export_bounds(0, 8)
	var byte_capped: Dictionary = model.export_tsv()
	_check(
		str(byte_capped.get("status", "")) == "too_large"
		and str(byte_capped.get("reason", "")) == "bytes_cap",
		"bounds.bytes"
	)
	model.set_export_bounds(0, 0)
	_check(
		int(model.export_limits().get("rows", 0)) == 1024
		and int(model.export_limits().get("bytes", 0)) == 1048576,
		"bounds.reset"
	)
	_check(
		FileAccess.get_file_as_string(export_abs) == full_text
		and not FileAccess.file_exists(export_abs + ".tmp"),
		"bounds.preserve"
	)

	# --- i18n: DE differs, no raw keys, pseudo a11y stays bounded ---------
	var en_columns: Array = model.export_columns()
	var en_missing: String = str(model.export_row(model.entries()[0])[4])
	var en_a11y: Dictionary = model.action_a11y()
	_i18n.set_locale("de")
	var de_columns: Array = model.export_columns()
	var de_missing: String = str(model.export_row(model.entries()[0])[4])
	var de_a11y: Dictionary = model.action_a11y()
	var de_text: String = model.export_text()
	_check(
		str(de_columns[0]) == "Tag" and str(de_columns[0]) != str(en_columns[0]),
		"i18n.de_header"
	)
	_check(
		de_missing.contains("Fehlt") and de_missing != en_missing,
		"i18n.de_missing"
	)
	_check(
		not de_text.contains("!base.")
		and str((de_a11y.get("copy", {}) as Dictionary).get("name", ""))
			!= str((en_a11y.get("copy", {}) as Dictionary).get("name", "")),
		"i18n.de_text"
	)
	var pseudo_ok := true
	for action in ["copy", "export"]:
		for field in ["name", "description"]:
			var info: Dictionary = en_a11y.get(action, {})
			var pseudo: String = _pseudo_text(str(info.get(field, "")))
			if pseudo.length() > A11Y_LIMIT:
				pseudo_ok = false
	_check(pseudo_ok, "i18n.pseudo_a11y")
	_i18n.set_locale("en")

	# --- readonly at the model boundary ----------------------------------
	_check(JSON.stringify(model.to_payload()) == payload_before, "readonly.payload")
	_check(model.ack_store() == null, "readonly.no_ack_store")
	_check(
		not FileAccess.file_exists(Profile.notifications_path()),
		"readonly.ack_untouched"
	)

	# --- real world: panel focus ring, pad, status, reduced motion -------
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_menu = _world.pause_menu
	_center = _world.toast_center
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table({})
	_world.reset_notification_history(true)
	_check(_menu != null and _center != null, "setup.world")
	var signature_before := str(_world.core.world_state_signature())
	var save_path := str(_world.save_path)
	var save_before := _file_bytes(save_path)
	_center.clear()
	_world._game_seconds = 100.0
	_world._show_campaign_toast("Cottage ready", 3.0, "info", "construction", ANCHOR)
	_world._game_seconds = 101.0
	_world._show_campaign_toast("Road blocked", 3.0, "warning", "construction")
	_world._game_seconds = 102.0
	_world._show_campaign_toast("Treasury low", 3.0, "warning", "economy")
	_world._game_seconds = 103.0
	_world._show_campaign_toast(SPECIAL_TAB, 3.0, "error", "system")
	_check(_center.size() == 4, "panel.seed")
	var history_before := JSON.stringify(_center.entries())
	_check(_menu.open(), "panel.open")
	_check(_menu.open_notifications(), "panel.notifications")
	_check(_menu.notifications_open() and get_tree().paused, "panel.modal")
	_check(not UiMotion.is_active(_menu._notifications_root), "panel.instant")
	var ack_path := Profile.notifications_path()
	var ack_after_open := _file_bytes(ack_path)
	var copy_button: Button = _menu.notification_copy_button()
	var export_button: Button = _menu.notification_export_button()
	_check(
		copy_button != null and copy_button.focus_mode == Control.FOCUS_ALL
		and copy_button.visible and not copy_button.disabled,
		"focus.copy_button"
	)
	_check(
		export_button != null and export_button.focus_mode == Control.FOCUS_ALL
		and export_button.visible and not export_button.disabled,
		"focus.export_button"
	)
	_check(
		_menu._notifications_focusables.has(copy_button)
		and _menu._notifications_focusables.has(export_button)
		and _menu._notifications_focusables.find(copy_button)
			< _menu._notifications_focusables.find(export_button),
		"focus.ring_order"
	)
	_check(
		_menu._notifications_status.accessibility_live == 1,
		"focus.polite_live"
	)
	_menu.notification_set_export_dir(PANEL_EXPORT_DIR)
	_check(_focus_until("notifications_copy"), "pad.focus_copy")
	var copy_requests: int = _menu.notification_copy_requests()
	_check(_menu.handle_key(KEY_ENTER), "pad.enter_copy")
	_check(
		_menu.notification_copy_requests() == copy_requests + 1
		and _menu.notification_focus_id() == "notifications_copy",
		"pad.enter_copied"
	)
	_check(
		not _menu.notification_status_text().is_empty()
		and _menu.notification_status_text().length() <= 160,
		"pad.status_bounded"
	)
	_check(_menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN), "pad.down_export")
	_check(
		_menu.notification_focus_id() == "notifications_export",
		"pad.at_export"
	)
	var export_requests: int = _menu.notification_export_requests()
	_check(_menu.handle_joy_button(JOY_BUTTON_A), "pad.a_export")
	_check(
		_menu.notification_export_requests() == export_requests + 1,
		"pad.a_exported"
	)
	_check(
		FileAccess.file_exists(
			ProjectSettings.globalize_path(
				PANEL_EXPORT_DIR.path_join("notifications.tsv")
			)
		),
		"pad.export_file"
	)
	_check(_menu.handle_key(KEY_SPACE), "pad.space_export")
	_check(
		_menu.notification_export_requests() == export_requests + 2,
		"pad.space_exported"
	)
	var click_requests: int = _menu.notification_copy_requests()
	copy_button.emit_signal("pressed")
	_check(
		_menu.notification_copy_requests() == click_requests + 1,
		"pad.click_copy"
	)
	copy_button.grab_focus()
	_check(_menu.handle_key(KEY_TAB), "pad.tab_export")
	_check(
		_menu.notification_focus_id() == "notifications_export",
		"pad.tab_at_export"
	)
	# The full model export ignores the panel's search filter.
	_menu.set_notification_search_text("Cottage", true)
	_check(_menu.notification_shown_count() == 1, "full.filtered_rows")
	_check(
		_center.export_rows().size() == _center.size()
		and _center.export_text().contains("Treasury low")
		and not _menu.notification_export_text().contains("Treasury low"),
		"full.independent_of_filter"
	)
	_menu.set_notification_search_text("", true)
	_check(
		_menu.notification_tsv_escape(SPECIAL_BACKSLASH)
			== ToastCenter.escape_tsv(SPECIAL_BACKSLASH),
		"full.shared_escape"
	)
	_check(_menu.handle_key(KEY_ESCAPE), "pad.esc_close")
	_check(
		not _menu.notifications_open() and _menu.is_open(),
		"pad.esc_panel_only"
	)
	_menu.resume()
	_check(not get_tree().paused, "panel.resumed")

	# --- readonly at the world boundary ----------------------------------
	_check(
		JSON.stringify(_center.entries()) == history_before,
		"readonly.history"
	)
	_check(
		str(_world.core.world_state_signature()) == signature_before,
		"readonly.world"
	)
	_check(
		_file_bytes(save_path) == save_before,
		"readonly.save"
	)
	_check(_file_bytes(ack_path) == ack_after_open, "readonly.ack")
	_check(
		_center.size() == 4 and _center.to_payload().has("entries"),
		"readonly.history_shape"
	)

	# --- cleanup and report ----------------------------------------------
	MenuSettings.apply_reduced_motion(false)
	_remove_dir(EXPORT_DIR)
	_remove_dir(PANEL_EXPORT_DIR)
	_remove_dir(FAILURE_DIR)
	var status := "ok" if _failures.is_empty() else "error"
	print(
		"TOAST_EXPORT status=%s checks=%d copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
		% [status, _checks]
	)
	if not _failures.is_empty():
		printerr("TOAST_EXPORT problems: " + ",".join(_failures))
	get_tree().quit(0 if _failures.is_empty() else 1)


func _focus_until(target: String) -> bool:
	for _step in 40:
		if _menu.notification_focus_id() == target:
			return true
		if not _menu.handle_key(KEY_DOWN):
			return false
	return _menu.notification_focus_id() == target


func _file_bytes(path: String) -> PackedByteArray:
	if path.is_empty() or not FileAccess.file_exists(path):
		return PackedByteArray()
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return PackedByteArray()
	var data := file.get_buffer(file.get_length())
	file.close()
	return data


func _remove_dir(path: String) -> void:
	var abs_path := path if path.is_absolute_path() else ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs_path):
		return
	var dir := DirAccess.open(abs_path)
	if dir != null:
		dir.list_dir_begin()
		var entry := dir.get_next()
		while not entry.is_empty():
			if entry != "." and entry != "..":
				var child := abs_path.path_join(entry)
				if dir.current_is_dir():
					_remove_dir(child)
				else:
					DirAccess.remove_absolute(child)
			entry = dir.get_next()
		dir.list_dir_end()
	DirAccess.remove_absolute(abs_path)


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
	var accents := {
		"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
		"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
	}
	var out := ""
	for index in text.length():
		var ch := text.substr(index, 1)
		out += str(accents.get(ch, ch))
	return out


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok
