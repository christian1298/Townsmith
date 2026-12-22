extends SceneTree

## Headless contract for camera-view Copy / Export TSV (docs/102, docs/100 F-4k).
##
## Drives the `camera_presets.gd` export model directly, then the real world
## scene plus the pause overlay's focusable Copy/Export pair:
##
##   CAMERA_PRESETS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 \
##     missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1
##
## Usage (wrapped by scripts/smoke_camera_presets_export.sh):
##   godot --headless --fixed-fps 60 --path godot -s res://camera_presets_export_smoke.gd \
##     -- --camera-presets-export-smoke

const CameraPresets = preload("res://camera_presets.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SLOT := 1
const EXPORT_DIR := "user://camera_presets_export_smoke_exports"
const PANEL_EXPORT_DIR := "user://camera_presets_export_smoke_panel"
const A11Y_LIMIT := 120
const COLUMN_COUNT := 11
const COL_SLOT := 0
const COL_VIEW := 1
const COL_NAME := 2
const COL_TARGET_X := 3
const COL_YAW := 6
const COL_STATE := 9
const COL_REASON := 10

var _checks := 0
var _failures: PackedStringArray = []
var _completed := false
var _world
var _menu
var _clipboard_text := ""


func _initialize() -> void:
	await _run()
	if not _completed and _failures.is_empty():
		_failures.append("run_incomplete")
	if _failures.is_empty():
		print(
			"CAMERA_PRESETS_EXPORT status=ok checks=%d copy=1 export=1 full=1 escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		quit(0)
	else:
		printerr("CAMERA_PRESETS_EXPORT_FAIL " + ", ".join(_failures))
		print("CAMERA_PRESETS_EXPORT status=error checks=%d problem=%s" % [
			_checks, _failures[0],
		])
		quit(1)


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _run() -> void:
	_remove_tree(EXPORT_DIR)
	_remove_tree(PANEL_EXPORT_DIR)
	CameraPresets.reset_export_state()
	CameraPresets.set_export_dir(EXPORT_DIR)
	var en := WorldI18n.new("en")
	var de := WorldI18n.new("de")

	# --- fixture: saved, empty, invalid, saved ---------------------------
	var views := [
		{
			"target": Vector3(169.0, 41.0, 125.0),
			"yaw": 0.0,
			"pitch": 55.0,
			"distance": 90.0,
		},
		{},
		{
			"target": Vector3(INF, 0.0, 0.0),
			"yaw": "bad",
			"pitch": 0.0,
			"distance": -5.0,
		},
		{
			"target": Vector3(391.0, 49.0, 407.0),
			"yaw": 179.0,
			"pitch": 25.0,
			"distance": 20.0,
		},
	]
	var views_before := views.duplicate(true)

	# --- full: every modeled row, deterministic slot/view order ----------
	var columns: Array = CameraPresets.export_columns(en)
	var rows: Array = CameraPresets.export_rows(en, SLOT, views)
	var full_ok := true
	full_ok = _check(columns.size() == COLUMN_COUNT, "full.columns") and full_ok
	full_ok = _check(rows.size() == CameraPresets.SLOT_COUNT, "full.rows") and full_ok
	for index in rows.size():
		var row: Array = rows[index]
		full_ok = _check(row.size() == COLUMN_COUNT, "full.row_width_%d" % (index + 1)) and full_ok
		full_ok = _check(str(row[COL_SLOT]) == str(SLOT), "full.slot_%d" % (index + 1)) and full_ok
		full_ok = _check(str(row[COL_VIEW]) == str(index + 1), "full.view_%d" % (index + 1)) and full_ok
		full_ok = _check(
			str(row[COL_NAME]) == "Camera view %d" % (index + 1),
			"full.name_%d" % (index + 1)
		) and full_ok
	full_ok = _check(
		str(rows[0][COL_TARGET_X]) == String.num(169.0, 4), "full.target_x"
	) and full_ok
	full_ok = _check(str(rows[0][COL_YAW]) == String.num(0.0, 4), "full.yaw") and full_ok
	full_ok = _check(
		str(rows[3][COL_TARGET_X]) == String.num(391.0, 4), "full.target_x_last"
	) and full_ok
	var text: String = CameraPresets.export_text(en, SLOT, views)
	full_ok = _check(text.begins_with("# Camera views · slot 1\n"), "full.summary") and full_ok
	full_ok = _check(text.ends_with("\n") and not text.contains("\r"), "full.lines") and full_ok
	full_ok = _check(text.count("\n") == rows.size() + 2, "full.line_count") and full_ok
	# A different focus/camera state cannot change the export: the model has no
	# selection parameter and the same input produces the same bytes.
	full_ok = _check(
		CameraPresets.export_text(en, SLOT, views) == text, "full.deterministic"
	) and full_ok
	if not full_ok:
		return

	# Key insertion order must not matter.
	var reordered := {
		"distance": 90.0,
		"pitch": 55.0,
		"yaw": 0.0,
		"target": Vector3(169.0, 41.0, 125.0),
	}
	_check(
		CameraPresets.export_row(en, SLOT, 0, reordered) == rows[0],
		"full.key_order"
	)

	# --- missing: em dash plus a localized reason ------------------------
	var empty_row: Array = rows[1]
	var invalid_row: Array = rows[2]
	var missing_ok := true
	missing_ok = _check(str(empty_row[COL_STATE]) == "Empty", "missing.empty_state") and missing_ok
	missing_ok = _check(not str(empty_row[COL_REASON]).is_empty(), "missing.empty_reason") and missing_ok
	missing_ok = _check(str(invalid_row[COL_STATE]) == "Invalid", "missing.invalid_state") and missing_ok
	missing_ok = _check(
		not str(invalid_row[COL_REASON]).is_empty(), "missing.invalid_reason"
	) and missing_ok
	for column in [COL_TARGET_X, COL_YAW, COL_STATE - 1]:
		missing_ok = _check(
			str(invalid_row[column]).begins_with(CameraPresets.NOT_AVAILABLE)
				and str(invalid_row[column]).contains("Missing:"),
			"missing.cell_%d" % column
		) and missing_ok
	if not missing_ok:
		return

	# --- escape: tabs, newlines, quotes, backslashes ---------------------
	_check(CameraPresets.escape_tsv("plain") == "plain", "escape.plain")
	_check(CameraPresets.escape_tsv("a\tb") == "\"a\tb\"", "escape.tab")
	_check(CameraPresets.escape_tsv("line\nbreak") == "\"line\nbreak\"", "escape.newline")
	_check(CameraPresets.escape_tsv("q\"r") == "\"q\"\"r\"", "escape.quote")
	_check(CameraPresets.escape_tsv("back\\slash") == "\"back\\\\slash\"", "escape.backslash")
	_check(CameraPresets.format_tsv(["a"], [["x\ty"]]) == "a\n\"x\ty\"", "escape.format")

	# --- copy: seam records the exact text -------------------------------
	var seam := func(value: String) -> bool:
		_clipboard_text = value
		return true
	var copy: Dictionary = CameraPresets.copy_export(en, SLOT, views, seam)
	_check(bool(copy.get("ok", false)), "copy.ok")
	_check(str(copy.get("status", "")) == "copied", "copy.status")
	_check(_clipboard_text == text, "copy.text")
	_check(CameraPresets.last_copied_text() == text, "copy.recorded")
	var headless_copy: Dictionary = CameraPresets.copy_export(en, SLOT, views)
	_check(
		str(headless_copy.get("status", "")) == "unavailable"
			and str(headless_copy.get("reason", "")) == "headless",
		"copy.headless"
	)
	var refused := func(_value: String) -> bool:
		return false
	var refused_copy: Dictionary = CameraPresets.copy_export(en, SLOT, views, refused)
	_check(
		str(refused_copy.get("status", "")) == "unavailable"
			and str(refused_copy.get("reason", "")) == "seam_refused",
		"copy.refused"
	)

	# --- empty: all-empty slot refuses and creates no file ---------------
	var empty_copy: Dictionary = CameraPresets.copy_export(en, SLOT, [{}, {}, {}, {}], seam)
	_check(
		str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "no_views",
		"empty.copy"
	)
	var empty_export: Dictionary = CameraPresets.export_tsv(en, SLOT, [{}, {}, {}, {}])
	_check(str(empty_export.get("status", "")) == "empty", "empty.export")
	_check(
		not FileAccess.file_exists(CameraPresets.export_path()), "empty.no_file"
	)

	# --- export: atomic write, overwrite, directory target ---------------
	var exported: Dictionary = CameraPresets.export_tsv(en, SLOT, views)
	_check(bool(exported.get("ok", false)), "export.ok")
	_check(str(exported.get("status", "")) == "exported", "export.status")
	var path: String = CameraPresets.export_path()
	_check(FileAccess.file_exists(path), "export.exists")
	_check(not FileAccess.file_exists(path + ".tmp"), "export.no_tmp")
	_check(_file_text(path) == text, "export.content")
	var again: Dictionary = CameraPresets.export_tsv(en, SLOT, views)
	_check(
		str(again.get("status", "")) == "exported" and _file_text(path) == text,
		"export.overwrite"
	)
	var dir_target: Dictionary = CameraPresets.export_tsv(en, SLOT, views, EXPORT_DIR + "/")
	_check(
		str(dir_target.get("status", "")) == "exported"
			and str(dir_target.get("path", "")) == ProjectSettings.globalize_path(path),
		"export.directory_target"
	)

	# --- bounds: row and byte caps refuse without touching the file ------
	_check(int(CameraPresets.export_limits().get("rows", 0)) == CameraPresets.MAX_EXPORT_ROWS, "bounds.default_rows")
	_check(int(CameraPresets.export_limits().get("bytes", 0)) == CameraPresets.MAX_EXPORT_BYTES, "bounds.default_bytes")
	CameraPresets.set_export_bounds(2, CameraPresets.MAX_EXPORT_BYTES)
	var rows_cap: Dictionary = CameraPresets.export_tsv(en, SLOT, views)
	_check(
		str(rows_cap.get("status", "")) == "too_large"
			and str(rows_cap.get("reason", "")) == "rows_cap",
		"bounds.rows"
	)
	CameraPresets.set_export_bounds(CameraPresets.MAX_EXPORT_ROWS, 1)
	var bytes_cap: Dictionary = CameraPresets.export_tsv(en, SLOT, views)
	_check(
		str(bytes_cap.get("status", "")) == "too_large"
			and str(bytes_cap.get("reason", "")) == "bytes_cap",
		"bounds.bytes"
	)
	CameraPresets.set_export_bounds(0, 0)
	_check(_file_text(path) == text, "bounds.preserved")

	# --- failed: a file where a directory is needed ----------------------
	var blocker := EXPORT_DIR.path_join("blocker")
	_write_text(blocker, "x")
	var failed: Dictionary = CameraPresets.export_tsv(
		en, SLOT, views, blocker + "/camera_presets.tsv"
	)
	_check(
		str(failed.get("status", "")) == "failed"
			and str(failed.get("reason", "")) in ["mkdir_failed", "open_failed"],
		"export.failed"
	)

	# --- i18n: EN/DE headers and reasons differ, no raw keys -------------
	var de_columns: Array = CameraPresets.export_columns(de)
	var de_text: String = CameraPresets.export_text(de, SLOT, views)
	var i18n_ok := true
	i18n_ok = _check(de_columns != columns, "i18n.header_differs") and i18n_ok
	# "Slot" is the one header the German glossary keeps unchanged.
	i18n_ok = _check(str(de_columns[COL_SLOT]) == "Slot", "i18n.slot") and i18n_ok
	i18n_ok = _check(de_text.contains("Kameraansicht 1"), "i18n.name") and i18n_ok
	i18n_ok = _check(de_text.contains("Keine gespeicherte Ansicht"), "i18n.reason") and i18n_ok
	i18n_ok = _check(
		not text.contains("!base.") and not de_text.contains("!base."), "i18n.no_raw_key"
	) and i18n_ok
	var a11y: Dictionary = CameraPresets.action_a11y(en)
	var de_a11y: Dictionary = CameraPresets.action_a11y(de)
	for action in ["copy", "export"]:
		var entry: Dictionary = a11y.get(action, {}) as Dictionary
		var de_entry: Dictionary = de_a11y.get(action, {}) as Dictionary
		i18n_ok = _check(
			not str(entry.get("name", "")).is_empty()
				and not str(entry.get("description", "")).is_empty(),
			"i18n.a11y_%s" % action
		) and i18n_ok
		i18n_ok = _check(
			str(entry.get("name", "")).length() <= A11Y_LIMIT
				and str(entry.get("description", "")).length() <= A11Y_LIMIT,
			"i18n.a11y_bound_%s" % action
		) and i18n_ok
		i18n_ok = _check(
			str(entry.get("name", "")) != str(de_entry.get("name", "")),
			"i18n.a11y_de_%s" % action
		) and i18n_ok
	if not i18n_ok:
		return

	# --- readonly: the model input is unchanged --------------------------
	_check(views == views_before, "readonly.model")

	# --- world: focusable pair, pad/keyboard, clipboard seam -------------
	_world = load("res://world_placement.tscn").instantiate()
	root.add_child(_world)
	current_scene = _world
	await _wait_frames(3)
	if not _check(_world != null and _world.has_method("_store_camera_preset"), "world.script"):
		return
	if not _check(is_instance_valid(_world.mayor_camera), "world.camera"):
		return
	_world.i18n.set_locale("en")
	MenuSettings.apply_reduced_motion(true)
	_world.mayor_camera.set_reduced_motion(true)
	var poses := [
		{"target": Vector3(169.0, 41.0, 125.0), "yaw": 0.0, "pitch": 55.0, "distance": 90.0},
		{"target": Vector3(268.0, 44.0, 188.0), "yaw": 37.0, "pitch": 35.0, "distance": 45.0},
		{"target": Vector3(82.0, 38.0, 64.0), "yaw": -120.0, "pitch": 72.0, "distance": 300.0},
		{"target": Vector3(391.0, 49.0, 407.0), "yaw": 179.0, "pitch": 25.0, "distance": 20.0},
	]
	var camera = _world.mayor_camera
	for index in CameraPresets.SLOT_COUNT:
		_apply_pose(camera, poses[index])
		await process_frame
		if not _check(_world._store_camera_preset(index), "world.store_%d" % (index + 1)):
			return
	var settings_path: String = CameraPresets.settings_path(_world.world_root)
	var settings_bytes := FileAccess.get_file_as_bytes(settings_path)
	var presets_before: Array = _world.camera_presets.duplicate(true)
	var pose_before: Dictionary = camera.capture_view()

	_menu = _world.pause_menu
	if not _check(_menu != null, "world.menu"):
		return
	_check(_menu.open(), "focus.open")
	await _wait_frames(2)
	var order: Array = _menu.focus_order()
	var focus_ok := true
	focus_ok = _check(order.has("camera_views_copy"), "focus.copy_id") and focus_ok
	focus_ok = _check(order.has("camera_views_export"), "focus.export_id") and focus_ok
	focus_ok = _check(
		_menu._camera_views_copy.focus_mode == Control.FOCUS_ALL
			and _menu._camera_views_export.focus_mode == Control.FOCUS_ALL,
		"focus.modes"
	) and focus_ok
	var menu_a11y: Dictionary = (_menu.accessibility_snapshot().get("settings", {}) as Dictionary)
	for key in ["camera_views_copy", "camera_views_export"]:
		var entry: Dictionary = menu_a11y.get(key, {}) as Dictionary
		focus_ok = _check(
			not str(entry.get("name", "")).is_empty()
				and not str(entry.get("description", "")).is_empty()
				and str(entry.get("description", "")).length() <= A11Y_LIMIT,
			"focus.a11y_%s" % key
		) and focus_ok
	_menu.set_clipboard_writer(func(value: String) -> bool:
		_clipboard_text = value
		return true)
	_menu._set_focus(order.find("camera_views_copy"))
	focus_ok = _check(_menu.focused_id() == "camera_views_copy", "focus.copy") and focus_ok
	_menu.handle_key(KEY_ENTER)
	var expected_text: String = CameraPresets.build_export_text(
		_world.i18n, int(_world.selected_slot), _world.camera_presets
	)
	focus_ok = _check(_clipboard_text == expected_text, "focus.copy_text") and focus_ok
	focus_ok = _check(
		str((_menu.camera_views_snapshot().get("copy", {}) as Dictionary).get("status", ""))
			== "copied",
		"focus.copy_status"
	) and focus_ok
	# Left/Right walk the pair, and A activates the same action.
	var left_right_ok := true
	_menu._set_focus(order.find("camera_views_export"))
	_menu.handle_joy_button(JOY_BUTTON_DPAD_UP)
	left_right_ok = _check(_menu.focused_id() == "camera_views_copy", "pad.up_from_export") and left_right_ok
	_menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN)
	left_right_ok = _check(_menu.focused_id() == "camera_views_export", "pad.down_to_export") and left_right_ok
	CameraPresets.set_export_dir(PANEL_EXPORT_DIR)
	_menu.handle_joy_button(JOY_BUTTON_A)
	left_right_ok = _check(
		FileAccess.file_exists(CameraPresets.export_path()), "pad.export_file"
	) and left_right_ok
	left_right_ok = _check(
		str((_menu.camera_views_snapshot().get("export", {}) as Dictionary).get("status", ""))
			== "exported",
		"pad.export_status"
	) and left_right_ok
	# Ctrl+C copies while either action owns focus.
	_menu._set_focus(order.find("camera_views_copy"))
	_clipboard_text = ""
	left_right_ok = _check(_menu.handle_key(KEY_C, false, true), "pad.ctrl_c") and left_right_ok
	left_right_ok = _check(_clipboard_text == expected_text, "pad.ctrl_c_text") and left_right_ok
	# EN/DE labels differ and stay bounded.
	var en_copy_text := str(_menu._camera_views_copy.text)
	_menu._i18n.set_locale("de")
	_menu._apply_labels()
	var de_ok := true
	de_ok = _check(
		str(_menu._camera_views_copy.text) != en_copy_text
			and not str(_menu._camera_views_copy.text).contains("!base."),
		"i18n.menu_de"
	) and de_ok
	var menu_de_a11y: Dictionary = (
		_menu.accessibility_snapshot().get("settings", {}) as Dictionary
	)
	for key in ["camera_views_copy", "camera_views_export"]:
		var entry: Dictionary = menu_de_a11y.get(key, {}) as Dictionary
		de_ok = _check(
			not str(entry.get("name", "")).is_empty()
				and str(entry.get("description", "")).length() <= A11Y_LIMIT,
			"i18n.menu_de_%s" % key
		) and de_ok
	_menu._i18n.set_locale("en")
	_menu._apply_labels()
	# Read-only: presets, stored file bytes, camera pose, and save bytes hold.
	var readonly_ok := true
	readonly_ok = _check(
		_world.camera_presets == presets_before, "readonly.presets"
	) and readonly_ok
	readonly_ok = _check(
		FileAccess.get_file_as_bytes(settings_path) == settings_bytes,
		"readonly.settings_bytes"
	) and readonly_ok
	readonly_ok = _check(
		camera.capture_view() == pose_before, "readonly.camera"
	) and readonly_ok
	_menu.resume()
	readonly_ok = _check(not _menu.is_open(), "focus.resume") and readonly_ok
	if not (focus_ok and left_right_ok and de_ok and readonly_ok):
		return
	_completed = true


func _apply_pose(camera, pose: Dictionary) -> void:
	camera.focus(pose.get("target", Vector3.ZERO), float(pose.get("distance", 90.0)))
	camera.yaw_deg = float(pose.get("yaw", 0.0))
	camera.pitch_deg = float(pose.get("pitch", 55.0))
	camera.refresh()


func _wait_frames(count: int) -> void:
	for _index in count:
		await process_frame


func _write_text(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(text)
	file.close()


func _file_text(path: String) -> String:
	var bytes := FileAccess.get_file_as_bytes(path)
	return bytes.get_string_from_utf8()


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name != "." and name != "..":
			var child := path.path_join(name)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)
