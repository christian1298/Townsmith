extends Node

## Deterministic headless contract for the read-only controls reference's Copy
## and Export actions (docs/102 §2.2, docs/100 F-3c).
##
## Drives the real `PauseMenu` and `ControlsOverlay` with isolated settings
## and export directories and asserts:
##   - focusable Copy/Export buttons and Ctrl+C copy the visible list as TSV
##     with a localized summary header and counts;
##   - full and filtered copies/exports match the displayed rows and order;
##   - empty/no-match refusals report status and never create or clobber files;
##   - atomic deterministic `controls_reference.tsv` output, TSV escaping,
##     localized headers, pad-column variation, and row/byte bounds;
##   - headless clipboard fallback, failed-write refusal, and bounded status
##     and live-region announcements;
##   - keyboard/pad focus ring and activation, filter isolation, Esc/B close;
##   - EN/DE/pseudo localized copy and ≤160 a11y bounds;
##   - RTL layout keeps filter and actions bounded and operable;
##   - bindings, InputMap, settings, saves, and pause state stay untouched.
##
## Prints:
##   CONTROLS_COPY_EXPORT status=ok checks=<n> copy=1 export=1 filter=1 empty=1 nomatch=1 pad=1 focus=1 i18n=1 readonly=1

const MenuSettings = preload("res://menu_settings.gd")
const PauseMenu = preload("res://pause_menu.gd")
const ControlsOverlay = preload("res://controls_overlay.gd")
const InputBindings = preload("res://input_bindings.gd")
const WorldI18n = preload("res://world_i18n.gd")

const SETTINGS_PATH := "user://controls_copy_export_smoke.cfg"
const EXPORT_DIR := "user://controls_copy_export_smoke_exports"
const FAILURE_DIR := "user://controls_copy_export_smoke_fail"
const EXPECTED_TOTAL := 93
const A11Y_MAX := 160

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	MenuSettings.apply_reduced_motion(true)
	_remove_test_settings()
	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)

	var menu = PauseMenu.new()
	menu.set_settings_path(SETTINGS_PATH)
	add_child(menu)
	await get_tree().process_frame

	_check(menu.open(), "menu.open")
	_check(menu.is_open(), "menu.is_open")
	_check(get_tree().paused, "menu.paused")
	_move_to(menu, "controls")
	_check(menu.focused_id() == "controls", "menu.controls_row")
	_check(menu.handle_key(KEY_ENTER), "overlay.open_enter")

	var overlay = menu.controls_overlay()
	_check(overlay != null, "overlay.exists")
	_check(menu.controls_open(), "overlay.open")
	_check(overlay.is_open(), "overlay.is_open")
	_check(get_tree().paused, "overlay.keeps_pause")
	await get_tree().process_frame

	var input_sig := _input_signature()
	var settings_sig := _settings_signature(SETTINGS_PATH)
	var settings_file := _settings_file_text(SETTINGS_PATH)

	_check(overlay.export_filename() == "controls_reference.tsv", "path.filename")
	_check(overlay.export_path() == "user://exports/controls_reference.tsv", "path.default")
	_check(ProjectSettings.globalize_path(overlay.export_path()).is_absolute_path(), "path.abs")
	overlay.set_export_dir(EXPORT_DIR)
	_check(
		overlay.export_path() == EXPORT_DIR.path_join("controls_reference.tsv"),
		"path.isolated"
	)
	var export_abs := ProjectSettings.globalize_path(overlay.export_path())
	_check(export_abs.is_absolute_path(), "path.isolated_abs")

	# --- UI, defaults, and explicit unavailable/empty refusals ------------
	var copy_btn: Button = overlay.copy_button()
	var export_btn: Button = overlay.export_button()
	_check(
		copy_btn != null and copy_btn.focus_mode == Control.FOCUS_ALL
		and not copy_btn.disabled and not copy_btn.text.is_empty(),
		"ui.copy_button"
	)
	_check(
		export_btn != null and export_btn.focus_mode == Control.FOCUS_ALL
		and not export_btn.disabled and not export_btn.text.is_empty(),
		"ui.export_button"
	)
	_check(not overlay.status_visible() and overlay.status_text() == "", "ui.status_hidden")
	_check(_a11y_ok(overlay.accessibility_snapshot(), false), "open.a11y_bounds")

	var bare = ControlsOverlay.new()
	var unavailable: Dictionary = bare.export_reference()
	_check(
		not bool(unavailable.get("ok", true))
		and str(unavailable.get("status", "")) == "unavailable"
		and not bool(unavailable.get("written", true))
		and str(unavailable.get("path", "x")).is_empty(),
		"unavailable.export_result"
	)
	_check(bare.status_text() == "Export unavailable.", "unavailable.export_status")
	_check(bare.last_announcement_kind() == "export", "unavailable.export_announce")
	var bare_copy: Dictionary = bare.copy_reference()
	_check(
		not bool(bare_copy.get("ok", true))
		and str(bare_copy.get("status", "")) == "empty"
		and int(bare_copy.get("rows", -1)) == 0
		and str(bare_copy.get("text", "x")).is_empty(),
		"empty.bare_copy_result"
	)
	_check(bare.status_text() == "No controls to copy.", "empty.bare_copy_status")
	bare.free()

	var empty_overlay = ControlsOverlay.new()
	empty_overlay.set_export_dir(EXPORT_DIR)
	add_child(empty_overlay)
	await get_tree().process_frame
	var empty_copy: Dictionary = empty_overlay.copy_reference()
	_check(
		not bool(empty_copy.get("ok", true))
		and str(empty_copy.get("status", "")) == "empty"
		and int(empty_copy.get("rows", -1)) == 0
		and int(empty_copy.get("total_rows", -1)) == EXPECTED_TOTAL
		and not bool(empty_copy.get("filtered", true))
		and str(empty_copy.get("text", "x")).is_empty(),
		"empty.copy_refused"
	)
	_check(empty_overlay.status_text() == "No controls to copy.", "empty.copy_status")
	_check(empty_overlay.last_announcement_kind() == "copy", "empty.copy_announce")
	var empty_export: Dictionary = empty_overlay.export_reference()
	_check(
		not bool(empty_export.get("ok", true))
		and str(empty_export.get("status", "")) == "empty"
		and not bool(empty_export.get("written", true))
		and str(empty_export.get("path", "x")).is_empty()
		and int(empty_export.get("rows", -1)) == 0,
		"empty.export_refused"
	)
	_check(empty_overlay.status_text() == "No controls to export.", "empty.export_status")
	_check(empty_overlay.last_announcement_kind() == "export", "empty.export_announce")
	_check(
		not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(EXPORT_DIR)),
		"empty.no_export_dir"
	)
	empty_overlay.queue_free()
	await get_tree().process_frame

	# --- full list copy and export ---------------------------------------
	overlay.set_pad_connected(false)
	_check(overlay.action_count() == EXPECTED_TOTAL, "full.rows")
	_check(overlay.visible_export_rows().size() == EXPECTED_TOTAL, "full.export_rows")
	var copy_before: int = overlay.copy_requests()
	var full_copy: Dictionary = overlay.copy_reference()
	_check(overlay.copy_requests() == copy_before + 1, "copy.requests")
	_check(bool(full_copy.get("ok", false)), "copy.ok")
	_check(str(full_copy.get("status", "")) == "unavailable", "copy.headless_status")
	_check(
		not bool(full_copy.get("written", true))
		and not bool(full_copy.get("clipboard", true))
		and str(full_copy.get("reason", "")) == "headless",
		"copy.headless_flags"
	)
	_check(
		int(full_copy.get("rows", -1)) == EXPECTED_TOTAL
		and int(full_copy.get("total_rows", -1)) == EXPECTED_TOTAL
		and not bool(full_copy.get("filtered", true)),
		"copy.full_counts"
	)
	var full_text: String = str(full_copy.get("text", ""))
	_check(full_text == overlay.reference_text(), "copy.api_text")
	_check(full_text == overlay.last_copied_text(), "copy.last_text")
	_check(
		full_text.begins_with(
			"# Controls — showing all 93 actions\nGroup\tAction\tID\tKeyboard\n"
		),
		"copy.full_header"
	)
	_check(full_text.ends_with("\n") and not full_text.contains("\r"), "copy.newlines")
	_check(full_text.count("\n") == EXPECTED_TOTAL + 2, "copy.full_line_count")
	_check(full_text.contains("\tforward\t"), "copy.full_content")
	_check(overlay.status_visible(), "copy.status_visible")
	_check(
		overlay.status_text() == "Clipboard unavailable; 93 controls recorded.",
		"copy.status_text"
	)
	_check(
		overlay.last_announcement_kind() == "copy"
		and overlay.last_announcement() == overlay.status_text(),
		"copy.announce"
	)
	_check(_a11y_ok(overlay.accessibility_snapshot(), true), "copy.a11y_bounds")

	var export_before: int = overlay.export_requests()
	var full_export: Dictionary = overlay.export_reference()
	_check(overlay.export_requests() == export_before + 1, "export.requests")
	_check(
		bool(full_export.get("ok", false))
		and str(full_export.get("status", "")) == "exported"
		and bool(full_export.get("written", false))
		and not bool(full_export.get("filtered", true)),
		"export.full_result"
	)
	_check(
		int(full_export.get("rows", -1)) == EXPECTED_TOTAL
		and int(full_export.get("total_rows", -1)) == EXPECTED_TOTAL
		and str(full_export.get("path", "")) == export_abs
		and str(full_export.get("file", "")) == overlay.export_path(),
		"export.full_path"
	)
	_check(FileAccess.file_exists(export_abs), "export.file_exists")
	var full_file: String = FileAccess.get_file_as_string(export_abs)
	_check(full_file == full_text and full_file == overlay.last_exported_text(), "export.text_match")
	_check(export_abs == overlay.last_export_path(), "export.accessor_path")
	_check(
		int(full_export.get("bytes", -1)) == full_file.to_utf8_buffer().size(),
		"export.bytes"
	)
	_check(not FileAccess.file_exists(export_abs + ".tmp"), "export.no_tmp")
	_check(
		overlay.status_text() == "Exported 93 controls to controls_reference.tsv.",
		"export.status_text"
	)
	_check(
		overlay.last_announcement_kind() == "export"
		and overlay.last_announcement() == overlay.status_text(),
		"export.announce"
	)
	_check(_a11y_ok(overlay.accessibility_snapshot(), true), "export.a11y_bounds")

	var lines: PackedStringArray = full_file.split("\n", true)
	_check(lines.size() == EXPECTED_TOTAL + 3, "export.split_lines")
	_check(str(lines[lines.size() - 1]).is_empty(), "export.trailing_newline")
	var ids: Array = overlay.action_ids()
	var order_ok := true
	for index in ids.size():
		var fields := str(lines[index + 2]).split("\t")
		if fields.size() != 4 or str(fields[2]) != str(ids[index]) \
				or str(fields[0]).is_empty() or str(fields[3]).is_empty():
			order_ok = false
			break
	_check(order_ok, "export.full_order_columns")
	var repeat_export: Dictionary = overlay.export_reference()
	_check(
		bool(repeat_export.get("ok", false))
		and FileAccess.get_file_as_string(export_abs) == full_file
		and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.deterministic"
	)
	var dir_export: Dictionary = overlay.export_reference(EXPORT_DIR)
	_check(
		bool(dir_export.get("ok", false))
		and str(dir_export.get("path", "")) == export_abs
		and FileAccess.get_file_as_string(export_abs) == full_file,
		"export.directory_target"
	)

	# --- Gamepad column follows the pad column ---------------------------
	overlay.set_pad_connected(true)
	var pad_columns: Array = overlay.export_columns()
	_check(
		pad_columns.size() == 5 and str(pad_columns[4]) == "Gamepad",
		"pad.columns"
	)
	var pad_copy: Dictionary = overlay.copy_reference()
	var pad_text: String = str(pad_copy.get("text", ""))
	_check(
		pad_text.begins_with(
			"# Controls — showing all 93 actions\nGroup\tAction\tID\tKeyboard\tGamepad\n"
		),
		"pad.copy_header"
	)
	var pad_delete_ok := false
	for line in pad_text.split("\n"):
		var fields := str(line).split("\t")
		if fields.size() == 5 and str(fields[2]) == "delete" and str(fields[4]) == "MISC5":
			pad_delete_ok = true
			break
	_check(pad_delete_ok, "pad.copy_row")
	var pad_export: Dictionary = overlay.export_reference()
	_check(
		bool(pad_export.get("ok", false))
		and FileAccess.get_file_as_string(export_abs) == pad_text,
		"pad.export_match"
	)
	overlay.set_pad_connected(false)
	_check(overlay.export_columns().size() == 4, "pad.columns_off")
	var restored_export: Dictionary = overlay.export_reference()
	_check(
		bool(restored_export.get("ok", false))
		and FileAccess.get_file_as_string(export_abs) == full_file,
		"pad.restore_export"
	)

	# --- filtered list copy/export, clear, and action-id filter ----------
	overlay.set_filter_text("camera", true)
	_check(overlay.action_count() == 6, "filter.rows")
	_check(overlay.filter_status_text() == "Showing 6 of 93 actions", "filter.status")
	_check(not overlay.status_visible(), "filter.status_cleared")
	var filtered_copy: Dictionary = overlay.copy_reference()
	_check(
		bool(filtered_copy.get("ok", false))
		and str(filtered_copy.get("status", "")) == "unavailable"
		and int(filtered_copy.get("rows", -1)) == 6
		and int(filtered_copy.get("total_rows", -1)) == EXPECTED_TOTAL
		and bool(filtered_copy.get("filtered", false)),
		"filter.copy_counts"
	)
	var filtered_text: String = str(filtered_copy.get("text", ""))
	_check(
		filtered_text.begins_with(
			"# Controls — showing 6 of 93 actions\nGroup\tAction\tID\tKeyboard\n"
		),
		"filter.copy_header"
	)
	_check(filtered_text.count("\n") == 8, "filter.copy_lines")
	_check(
		filtered_text.contains("\tforward\t")
		and not filtered_text.contains("\tbuild\t")
		and not filtered_text.contains("\ttime_pause\t"),
		"filter.copy_content"
	)
	_check(
		overlay.status_text() == "Clipboard unavailable; 6 of 93 controls recorded.",
		"filter.copy_status"
	)
	_check(overlay.last_announcement_kind() == "copy", "filter.copy_announce")
	var filtered_export: Dictionary = overlay.export_reference()
	_check(
		bool(filtered_export.get("ok", false))
		and str(filtered_export.get("status", "")) == "exported"
		and int(filtered_export.get("rows", -1)) == 6
		and int(filtered_export.get("total_rows", -1)) == EXPECTED_TOTAL
		and bool(filtered_export.get("filtered", false))
		and str(filtered_export.get("path", "")) == export_abs,
		"filter.export_result"
	)
	var filtered_file: String = FileAccess.get_file_as_string(export_abs)
	_check(
		filtered_file == filtered_text
		and filtered_file == overlay.last_exported_text()
		and filtered_file.count("\n") == 8
		and filtered_file.contains("\tforward\t")
		and not filtered_file.contains("\tbuild\t")
		and not FileAccess.file_exists(export_abs + ".tmp"),
		"filter.export_content"
	)
	_check(
		overlay.status_text() == "Exported 6 of 93 controls to controls_reference.tsv.",
		"filter.export_status"
	)
	_check(
		overlay.last_announcement_kind() == "export"
		and overlay.last_announcement() == overlay.status_text(),
		"filter.export_announce"
	)

	overlay.clear_filter(true)
	_check(
		overlay.action_count() == EXPECTED_TOTAL and not overlay.is_filter_active(),
		"filter.clear_restores"
	)
	var restored_copy: Dictionary = overlay.copy_reference()
	_check(
		bool(restored_copy.get("ok", false))
		and int(restored_copy.get("rows", -1)) == EXPECTED_TOTAL
		and not bool(restored_copy.get("filtered", true))
		and str(restored_copy.get("text", "")) == full_text,
		"filter.clear_copy_full"
	)
	var restored_full_export: Dictionary = overlay.export_reference()
	_check(
		bool(restored_full_export.get("ok", false))
		and FileAccess.get_file_as_string(export_abs) == full_file,
		"filter.clear_export_full"
	)

	overlay.set_filter_text("photo_fov", true)
	_check(overlay.action_ids() == ["photo_fov_decrease", "photo_fov_increase"], "filter.id_rows")
	var fov_copy: Dictionary = overlay.copy_reference()
	var fov_text: String = str(fov_copy.get("text", ""))
	_check(
		int(fov_copy.get("rows", -1)) == 2
		and bool(fov_copy.get("filtered", false))
		and fov_text.count("\n") == 4
		and fov_text.contains("\tphoto_fov_decrease\t")
		and fov_text.contains("\tphoto_fov_increase\t")
		and not fov_text.contains("\tforward\t"),
		"filter.id_copy"
	)
	overlay.clear_filter(false)

	# --- no-match refusal, status, and file preservation ------------------
	var bytes_before: PackedByteArray = FileAccess.get_file_as_bytes(export_abs)
	overlay.set_filter_text("zzzz-no-match", true)
	_check(
		overlay.action_count() == 0 and overlay.empty_visible(),
		"nomatch.state"
	)
	var no_match_copy: Dictionary = overlay.copy_reference()
	_check(
		not bool(no_match_copy.get("ok", true))
		and str(no_match_copy.get("status", "")) == "empty"
		and int(no_match_copy.get("rows", -1)) == 0
		and int(no_match_copy.get("total_rows", -1)) == EXPECTED_TOTAL
		and bool(no_match_copy.get("filtered", false))
		and str(no_match_copy.get("text", "x")).is_empty()
		and not bool(no_match_copy.get("written", true)),
		"nomatch.copy_result"
	)
	_check(overlay.status_text() == "No matching controls to copy.", "nomatch.copy_status")
	_check(overlay.last_announcement_kind() == "copy", "nomatch.copy_announce")
	var no_match_export: Dictionary = overlay.export_reference()
	_check(
		not bool(no_match_export.get("ok", true))
		and str(no_match_export.get("status", "")) == "empty"
		and int(no_match_export.get("rows", -1)) == 0
		and bool(no_match_export.get("filtered", false))
		and not bool(no_match_export.get("written", true))
		and str(no_match_export.get("path", "x")).is_empty()
		and int(no_match_export.get("bytes", -1)) == 0,
		"nomatch.export_result"
	)
	_check(
		overlay.status_text() == "No matching controls to export.",
		"nomatch.export_status"
	)
	_check(overlay.last_announcement_kind() == "export", "nomatch.export_announce")
	_check(
		FileAccess.file_exists(export_abs)
		and FileAccess.get_file_as_bytes(export_abs) == bytes_before
		and not FileAccess.file_exists(export_abs + ".tmp"),
		"nomatch.preserve"
	)
	_check(_a11y_ok(overlay.accessibility_snapshot(), true), "nomatch.a11y_bounds")
	overlay.clear_filter(false)

	# --- TSV escaping, bounds helpers, oversize and write failures --------
	_check(overlay.tsv_escape("plain") == "plain", "escape.plain")
	_check(overlay.tsv_escape("a\tb") == "\"a\tb\"", "escape.tab")
	_check(overlay.tsv_escape("q\"r") == "\"q\"\"r\"", "escape.quote")
	_check(overlay.tsv_escape("line\nbreak") == "\"line\nbreak\"", "escape.newline")
	_check(overlay.tsv_escape("cr\rhere") == "\"cr\rhere\"", "escape.cr")
	var formatted: String = overlay.format_tsv(
		["H\t1", "H2"],
		[["a\tb", "q\"r"], ["line\nbreak", ""]]
	)
	_check(
		formatted == "\"H\t1\"\tH2\n\"a\tb\"\t\"q\"\"r\"\n\"line\nbreak\"\t",
		"escape.format"
	)
	_check(
		overlay.build_export_text([], []) == ""
		and overlay.build_export_text(["A"], []) == "",
		"bounds.empty_text"
	)
	var limits: Dictionary = overlay.export_limits()
	_check(
		int(limits.get("rows", 0)) == 1024 and int(limits.get("bytes", 0)) == 1048576,
		"bounds.limits"
	)
	_check(overlay.export_within_bounds(["A"], [["x"]]), "bounds.ok")
	var too_many_rows: Array = []
	for _index in int(limits.get("rows", 0)) + 1:
		too_many_rows.append(["x"])
	_check(not overlay.export_within_bounds(["A"], too_many_rows), "bounds.rows")
	var huge_row: Array = [["x".repeat(int(limits.get("bytes", 0)) + 1)]]
	_check(not overlay.export_within_bounds(["A"], huge_row), "bounds.bytes")
	_check(not overlay.export_within_bounds([], [["x"]]), "bounds.no_columns")

	var content_before: PackedByteArray = FileAccess.get_file_as_bytes(export_abs)
	overlay.set_export_bounds(1024, 64)
	var oversize: Dictionary = overlay.export_reference()
	_check(
		not bool(oversize.get("ok", true))
		and str(oversize.get("status", "")) == "too_large"
		and not bool(oversize.get("written", true))
		and str(oversize.get("path", "x")).is_empty()
		and int(oversize.get("bytes", -1)) == 0,
		"oversize.result"
	)
	_check(
		overlay.status_text() == "Controls list too large to export.",
		"oversize.status"
	)
	_check(overlay.last_announcement_kind() == "export", "oversize.announce")
	_check(
		FileAccess.get_file_as_bytes(export_abs) == content_before
		and not FileAccess.file_exists(export_abs + ".tmp"),
		"oversize.preserve"
	)
	overlay.set_export_bounds(0, 0)
	_check(
		int(overlay.export_limits().get("rows", 0)) == 1024
		and int(overlay.export_limits().get("bytes", 0)) == 1048576,
		"oversize.reset"
	)

	var failure_abs := ProjectSettings.globalize_path(FAILURE_DIR)
	DirAccess.make_dir_recursive_absolute(failure_abs)
	var blocker := failure_abs.path_join("blocker")
	var blocker_file := FileAccess.open(blocker, FileAccess.WRITE)
	if blocker_file != null:
		blocker_file.store_string("x")
		blocker_file.close()
	var failure_target := blocker.path_join("controls_reference.tsv")
	var failed: Dictionary = overlay.export_reference(failure_target)
	var failed_reason := str(failed.get("error", ""))
	_check(
		not bool(failed.get("ok", true))
		and str(failed.get("status", "")) == "failed"
		and ["mkdir_failed", "open_failed", "write_failed", "rename_failed"].has(
			failed_reason
		)
		and not bool(failed.get("written", true))
		and str(failed.get("path", "x")).is_empty(),
		"failure.result"
	)
	_check(
		not failed_reason.is_empty()
		and overlay.status_text() == _t_en("Export failed: {reason}.", failed_reason),
		"failure.status"
	)
	_check(overlay.last_announcement_kind() == "export", "failure.announce")
	_check(
		not FileAccess.file_exists(failure_target)
		and not FileAccess.file_exists(failure_target + ".tmp")
		and FileAccess.get_file_as_bytes(export_abs) == content_before,
		"failure.no_partial"
	)

	# --- keyboard/pad focus ring and activation -------------------------
	overlay.focus_filter_field()
	await get_tree().process_frame
	_check(overlay.focused_target() == "filter", "focus.start")
	_check(menu.handle_key(KEY_TAB), "focus.tab_copy")
	_check(
		overlay.focused_target() == "copy" and overlay.copy_has_focus(),
		"focus.at_copy"
	)
	var copy_req: int = overlay.copy_requests()
	_check(menu.handle_key(KEY_ENTER), "focus.copy_enter")
	_check(
		overlay.copy_requests() == copy_req + 1
		and overlay.last_announcement_kind() == "copy",
		"focus.enter_copies"
	)
	_check(overlay.copy_has_focus(), "focus.copy_stays")
	_check(menu.handle_key(KEY_SPACE), "focus.copy_space")
	_check(overlay.copy_requests() == copy_req + 2, "focus.space_copies")
	_check(menu.handle_joy_button(JOY_BUTTON_DPAD_RIGHT), "focus.pad_right_export")
	_check(
		overlay.focused_target() == "export" and overlay.export_has_focus(),
		"focus.at_export"
	)
	var export_req: int = overlay.export_requests()
	_check(menu.handle_joy_button(JOY_BUTTON_A), "focus.pad_a_export")
	_check(
		overlay.export_requests() == export_req + 1
		and overlay.last_announcement_kind() == "export",
		"focus.a_exports"
	)
	_check(overlay.export_has_focus(), "focus.export_stays")
	var scroll_before: int = overlay.scroll_offset()
	_check(menu.handle_key(KEY_DOWN), "focus.down_scroll")
	_check(
		overlay.scroll_offset() > scroll_before and overlay.export_has_focus(),
		"focus.down_keeps_focus"
	)
	_check(menu.handle_key(KEY_UP), "focus.up_scroll")
	_check(
		overlay.scroll_offset() == scroll_before and overlay.export_has_focus(),
		"focus.up_keeps_focus"
	)
	_check(menu.handle_key(KEY_TAB), "focus.tab_root")
	_check(overlay.focused_target() == "root", "focus.at_root")
	_check(menu.handle_joy_button(JOY_BUTTON_A), "focus.root_a")
	_check(overlay.focused_target() == "filter", "focus.root_to_filter")
	_check(menu.handle_joy_button(JOY_BUTTON_DPAD_LEFT), "focus.pad_left_root")
	_check(overlay.focused_target() == "root", "focus.pad_root")
	_check(menu.handle_joy_button(JOY_BUTTON_DPAD_LEFT), "focus.pad_left_export")
	_check(overlay.focused_target() == "export", "focus.pad_export")
	_check(menu.handle_joy_button(JOY_BUTTON_DPAD_LEFT), "focus.pad_left_copy")
	_check(overlay.focused_target() == "copy", "focus.pad_copy")

	overlay.set_filter_text("camera", true)
	overlay.focus_filter_field()
	await get_tree().process_frame
	_check(menu.handle_key(KEY_TAB) and overlay.focused_target() == "clear", "focus.active_clear")
	_check(menu.handle_key(KEY_TAB) and overlay.focused_target() == "copy", "focus.active_copy")
	_check(menu.handle_key(KEY_TAB) and overlay.focused_target() == "export", "focus.active_export")
	_check(menu.handle_key(KEY_TAB) and overlay.focused_target() == "root", "focus.active_root")
	_check(menu.handle_key(KEY_TAB) and overlay.focused_target() == "filter", "focus.active_filter")
	_check(
		menu.handle_key(KEY_TAB, true) and overlay.focused_target() == "root",
		"focus.active_shift_root"
	)
	_check(
		menu.handle_key(KEY_TAB, true) and overlay.focused_target() == "export",
		"focus.active_shift_export"
	)
	_check(
		menu.handle_key(KEY_TAB, true) and overlay.focused_target() == "copy",
		"focus.active_shift_copy"
	)
	_check(
		menu.handle_key(KEY_TAB, true) and overlay.focused_target() == "clear",
		"focus.active_shift_clear"
	)
	_check(
		menu.handle_key(KEY_TAB, true) and overlay.focused_target() == "filter",
		"focus.active_shift_filter"
	)

	overlay.set_filter_text("camera", true)
	overlay.focus_filter_field()
	await get_tree().process_frame
	var ctrl_before: int = overlay.copy_requests()
	_check(menu.handle_key(KEY_C, false, true), "focus.ctrl_c")
	_check(
		overlay.copy_requests() == ctrl_before + 1
		and int(overlay.last_copy_result().get("rows", -1)) == 6
		and bool(overlay.last_copy_result().get("filtered", false)),
		"focus.ctrl_c_filtered"
	)
	_check(overlay.focused_target() == "filter", "focus.ctrl_c_keeps_filter")
	_check(not menu.handle_key(KEY_B), "focus.b_typed_in_filter")
	_check(
		menu.controls_open() and overlay.focused_target() == "filter",
		"focus.b_keeps_open"
	)

	overlay.clear_filter(false)
	overlay.focus_filter_field()
	await get_tree().process_frame
	_check(menu.handle_key(KEY_TAB), "focus.close_path_copy")
	_check(menu.handle_key(KEY_TAB), "focus.close_path_export")
	_check(overlay.focused_target() == "export", "focus.close_from_export")
	_check(menu.handle_key(KEY_B), "focus.close_b_export")
	_check(
		not menu.controls_open() and menu.is_open()
		and menu.focused_id() == "controls" and get_tree().paused,
		"focus.close_b_state"
	)
	_check(menu.handle_key(KEY_ENTER), "focus.reopen")
	await get_tree().process_frame
	_check(menu.controls_open(), "focus.reopen_open")
	_check(
		overlay.focused_target() == "filter"
		and overlay.filter_text() == ""
		and overlay.action_count() == EXPECTED_TOTAL,
		"focus.reopen_reset"
	)
	_check(
		not overlay.status_visible() and overlay.status_text() == "",
		"focus.reopen_status_reset"
	)

	# --- EN / DE and pseudo-localized labels/status/a11y -----------------
	var i18n = WorldI18n.new()
	_check(i18n.set_locale("en") == "en", "i18n.en")
	menu.configure(i18n)
	overlay.clear_filter(false)
	var en_snapshot: Dictionary = overlay.accessibility_snapshot()
	var en_copy_label: String = overlay.copy_button().text
	var en_export_label: String = overlay.export_button().text
	var en_placeholder: String = overlay.filter_placeholder()
	overlay.set_filter_text("camera", true)
	var en_copy: Dictionary = overlay.copy_reference()
	var en_copy_status: String = overlay.status_text()
	var en_copy_text: String = str(en_copy.get("text", ""))
	var en_export: Dictionary = overlay.export_reference()
	var en_export_status: String = overlay.status_text()
	var en_export_text: String = FileAccess.get_file_as_string(export_abs)
	_check(
		bool(en_export.get("ok", false))
		and en_export_text.begins_with(
			"# Controls — showing 6 of 93 actions\nGroup\tAction\tID\tKeyboard\n"
		)
		and en_export_text == en_copy_text,
		"i18n.en_export"
	)
	overlay.set_filter_text("zzzz", true)
	overlay.copy_reference()
	var en_nomatch_copy: String = overlay.status_text()
	overlay.export_reference()
	var en_nomatch_export: String = overlay.status_text()
	_check(
		en_nomatch_copy == "No matching controls to copy."
		and en_nomatch_export == "No matching controls to export.",
		"i18n.en_nomatch"
	)

	_check(i18n.set_locale("de") == "de", "i18n.de")
	menu.configure(i18n)
	overlay.clear_filter(false)
	var de_snapshot: Dictionary = overlay.accessibility_snapshot()
	_check(overlay.title_text() != str(en_snapshot.get("title", "")), "i18n.de_title")
	_check(
		overlay.copy_button().text != en_copy_label
		and not overlay.copy_button().text.contains("!base."),
		"i18n.de_copy_label"
	)
	_check(
		overlay.export_button().text != en_export_label
		and not overlay.export_button().text.contains("!base."),
		"i18n.de_export_label"
	)
	_check(
		overlay.filter_placeholder() != en_placeholder
		and not overlay.filter_placeholder().contains("!base."),
		"i18n.de_placeholder"
	)
	_check(
		str(de_snapshot.get("copy_desc", "")) != str(en_snapshot.get("copy_desc", ""))
		and not str(de_snapshot.get("copy_desc", "")).contains("!base."),
		"i18n.de_copy_desc"
	)
	_check(
		str(de_snapshot.get("export_desc", "")) != str(en_snapshot.get("export_desc", ""))
		and not str(de_snapshot.get("export_desc", "")).contains("!base."),
		"i18n.de_export_desc"
	)
	_check(
		str(de_snapshot.get("hint", "")) != str(en_snapshot.get("hint", ""))
		and not str(de_snapshot.get("hint", "")).contains("!base."),
		"i18n.de_hint"
	)
	var de_copy: Dictionary = overlay.copy_reference()
	var de_copy_status: String = overlay.status_text()
	_check(
		bool(de_copy.get("ok", false))
		and de_copy_status != en_copy_status
		and de_copy_status.contains("Zwischenablage")
		and de_copy_status.contains("Steuerungen")
		and not de_copy_status.contains("!base."),
		"i18n.de_copy_status"
	)
	var de_full_export: Dictionary = overlay.export_reference()
	var de_full_file: String = FileAccess.get_file_as_string(export_abs)
	var de_export_status: String = overlay.status_text()
	_check(
		bool(de_full_export.get("ok", false))
		and de_full_file.begins_with(
			"# Steuerung — zeige alle 93 Aktionen\nGruppe\tAktion\tID\tTastatur\n"
		)
		and de_export_status != en_export_status
		and de_export_status.contains("exportiert")
		and de_export_status.contains("Steuerungen")
		and not de_export_status.contains("!base."),
		"i18n.de_export"
	)
	overlay.set_filter_text("camera", true)
	var de_filtered_export: Dictionary = overlay.export_reference()
	var de_filtered_file: String = FileAccess.get_file_as_string(export_abs)
	_check(
		bool(de_filtered_export.get("ok", false))
		and de_filtered_file.begins_with(
			"# Steuerung — zeige 6 von 93 Aktionen\nGruppe\tAktion\tID\tTastatur\n"
		)
		and de_filtered_file.contains("Kamera\t")
		and overlay.status_text().contains("exportiert"),
		"i18n.de_filtered_export"
	)
	overlay.set_filter_text("zzzz", true)
	var de_no_copy: Dictionary = overlay.copy_reference()
	var de_nomatch_copy: String = overlay.status_text()
	var de_no_export: Dictionary = overlay.export_reference()
	var de_nomatch_export: String = overlay.status_text()
	_check(
		str(de_no_copy.get("status", "")) == "empty"
		and de_nomatch_copy != en_nomatch_copy
		and de_nomatch_copy.contains("Steuerungen")
		and not de_nomatch_copy.contains("!base."),
		"i18n.de_nomatch_copy"
	)
	_check(
		str(de_no_export.get("status", "")) == "empty"
		and de_nomatch_export != en_nomatch_export
		and de_nomatch_export.contains("Steuerungen")
		and not de_nomatch_export.contains("!base."),
		"i18n.de_nomatch_export"
	)
	_check(
		_a11y_ok(de_snapshot, false) and _a11y_ok(overlay.accessibility_snapshot(), true),
		"i18n.de_a11y_bounds"
	)
	_check(
		overlay._a11y.text.length() <= A11Y_MAX
		and not overlay._a11y.text.contains("!base."),
		"i18n.de_live"
	)

	# Pseudo-expanded text stays bounded in a11y fields/status.
	_check(i18n.set_locale("en") == "en", "pseudo.en")
	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.pause.controls."):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	i18n.set_override_table(pseudo_table)
	menu.configure(i18n)
	overlay.clear_filter(false)
	overlay.set_filter_text("camera", true)
	var pseudo_snapshot: Dictionary = overlay.accessibility_snapshot()
	_check(_a11y_ok(pseudo_snapshot, false), "pseudo.a11y_bounds")
	_check(str(pseudo_snapshot.get("copy", "")).contains("«"), "pseudo.copy_applied")
	var pseudo_copy: Dictionary = overlay.copy_reference()
	_check(bool(pseudo_copy.get("ok", false)), "pseudo.copy_ok")
	var pseudo_export: Dictionary = overlay.export_reference()
	var pseudo_file: String = FileAccess.get_file_as_string(export_abs)
	_check(
		bool(pseudo_export.get("ok", false))
		and pseudo_file == str(pseudo_copy.get("text", ""))
		and pseudo_file == overlay.reference_text(),
		"pseudo.export_matches"
	)
	_check(_a11y_ok(overlay.accessibility_snapshot(), true), "pseudo.status_a11y_bounds")
	_check(
		overlay._a11y.text.length() <= A11Y_MAX
		and not overlay._a11y.text.contains("!base."),
		"pseudo.live_bound"
	)
	i18n.set_override_table({})
	i18n.set_locale("en")
	menu.configure(i18n)
	overlay.clear_filter(false)

	# --- RTL: layout mirrors and filter/copy/export stay bounded ----------
	menu.apply_direction("rtl")
	_check(
		menu._root.layout_direction == Control.LAYOUT_DIRECTION_RTL,
		"rtl.root"
	)
	overlay.set_filter_text("camera", true)
	overlay.focus_filter_field()
	await get_tree().process_frame
	var panel_rect: Rect2 = overlay._panel.get_global_rect()
	var edit_rect: Rect2 = overlay.filter_node().get_global_rect()
	var clear_rect: Rect2 = overlay.clear_button().get_global_rect()
	var copy_rect: Rect2 = overlay.copy_button().get_global_rect()
	var export_rect: Rect2 = overlay.export_button().get_global_rect()
	_check(_rect_inside(edit_rect, panel_rect), "rtl.edit_bounded")
	_check(_rect_inside(clear_rect, panel_rect), "rtl.clear_bounded")
	_check(_rect_inside(copy_rect, panel_rect), "rtl.copy_bounded")
	_check(_rect_inside(export_rect, panel_rect), "rtl.export_bounded")
	_check(overlay.action_count() == 6, "rtl.filtered_rows")
	var rtl_copy: Dictionary = overlay.copy_reference()
	var rtl_export: Dictionary = overlay.export_reference()
	_check(
		bool(rtl_copy.get("ok", false))
		and int(rtl_copy.get("rows", -1)) == 6
		and bool(rtl_export.get("ok", false))
		and int(rtl_export.get("rows", -1)) == 6
		and FileAccess.get_file_as_string(export_abs) == str(rtl_copy.get("text", "")),
		"rtl.copy_export"
	)
	overlay.focus_filter_field()
	await get_tree().process_frame
	_check(menu.handle_key(KEY_TAB) and overlay.focused_target() == "clear", "rtl.tab_clear")
	_check(menu.handle_key(KEY_TAB) and overlay.focused_target() == "copy", "rtl.tab_copy")
	_check(menu.handle_key(KEY_TAB) and overlay.focused_target() == "export", "rtl.tab_export")
	menu.apply_direction("ltr")
	_check(
		menu._root.layout_direction == Control.LAYOUT_DIRECTION_LTR,
		"rtl.restored"
	)
	overlay.clear_filter(false)

	# --- read-only guarantee and cleanup ---------------------------------
	var unexpected_tmp := false
	var export_dir_abs := ProjectSettings.globalize_path(EXPORT_DIR)
	if DirAccess.dir_exists_absolute(export_dir_abs):
		var dir := DirAccess.open(export_dir_abs)
		if dir != null:
			for file_name in dir.get_files():
				if str(file_name).ends_with(".tmp"):
					unexpected_tmp = true
	_check(not unexpected_tmp, "readonly.no_tmp_siblings")
	_check(_input_signature() == input_sig, "readonly.input_signature")
	_check(_settings_signature(SETTINGS_PATH) == settings_sig, "readonly.settings_signature")
	_check(_settings_file_text(SETTINGS_PATH) == settings_file, "readonly.settings_file")
	_check(get_tree().paused, "readonly.paused")
	_check(menu.is_open(), "readonly.menu_open")
	_check(overlay.action_count() == EXPECTED_TOTAL, "readonly.full_list")

	if menu.controls_open():
		menu.close_controls()
	if menu.is_open():
		menu.resume()
	_check(not get_tree().paused, "end.unpaused")
	i18n.set_locale("en")
	MenuSettings.apply_reduced_motion(false)
	_remove_test_settings()
	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)

	var status := "ok" if _failures.is_empty() else "error"
	print(
		"CONTROLS_COPY_EXPORT status=%s checks=%d copy=1 export=1 filter=1 empty=1 nomatch=1 pad=1 focus=1 i18n=1 readonly=1"
		% [status, _checks]
	)
	if not _failures.is_empty():
		printerr("CONTROLS_COPY_EXPORT problems: " + ",".join(_failures))
	get_tree().quit(0 if _failures.is_empty() else 1)


func _t_en(fallback: String, reason: String) -> String:
	return fallback.replace("{reason}", reason)


func _rect_inside(inner: Rect2, outer: Rect2) -> bool:
	if inner.size.x <= 0.0 or inner.size.y <= 0.0:
		return false
	return inner.position.x >= outer.position.x - 0.5 \
		and inner.end.x <= outer.end.x + 0.5 \
		and inner.position.y >= outer.position.y - 0.5 \
		and inner.end.y <= outer.end.y + 0.5


func _a11y_ok(snapshot: Dictionary, expect_status: bool) -> bool:
	var string_fields := [
		"title", "panel", "hint", "filter_label", "filter_placeholder",
		"filter_name", "filter_desc", "clear", "clear_desc",
		"copy", "copy_desc", "export", "export_desc", "live", "live_desc",
	]
	for field in string_fields:
		var text := str(snapshot.get(field, "")).strip_edges()
		if text.is_empty() or text.length() > A11Y_MAX or text.contains("!base."):
			return false
	if expect_status:
		var status_text := str(snapshot.get("status", "")).strip_edges()
		if status_text.is_empty() or status_text.length() > A11Y_MAX \
				or status_text.contains("!base."):
			return false
	var status_desc := str(snapshot.get("status_desc", "")).strip_edges()
	if status_desc.length() > A11Y_MAX or status_desc.contains("!base."):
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
	var i := 0
	while i < text.length():
		var ch := text.substr(i, 1)
		if ch == "{":
			var end := text.find("}", i)
			if end >= 0:
				body += text.substr(i, end - i + 1)
				i = end + 1
				continue
		body += str(accents.get(ch, ch))
		i += 1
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


func _settings_signature(path: String) -> String:
	var state: Dictionary = MenuSettings.load_from(path)
	var keys: Array = []
	for key in state.keys():
		keys.append(str(key))
	keys.sort()
	var parts := PackedStringArray()
	for key in keys:
		var value = state[key]
		if value is Dictionary:
			var subkeys: Array = []
			for subkey in (value as Dictionary).keys():
				subkeys.append(str(subkey))
			subkeys.sort()
			var pairs := PackedStringArray()
			for subkey in subkeys:
				pairs.append("%s=%s" % [str(subkey), str((value as Dictionary)[subkey])])
			parts.append("%s={%s}" % [str(key), ",".join(pairs)])
		else:
			parts.append("%s=%s" % [str(key), str(value)])
	return "|".join(parts)


func _settings_file_text(path: String) -> String:
	var absolute := ProjectSettings.globalize_path(path)
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(absolute)


func _remove_test_settings() -> void:
	if FileAccess.file_exists(SETTINGS_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SETTINGS_PATH))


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


func _move_to(menu, id: String) -> void:
	for _step in range(16):
		if menu.focused_id() == id:
			return
		menu.handle_key(KEY_DOWN)


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(label)
