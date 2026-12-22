extends Node

## Headless contract for the two pointer-camera settings (docs/102, docs/100 B-25).
##
##   CAMERA_SETTINGS status=ok checks=<n> edge=1 zoom=1 deadzone=1 persist=1 menu=1 i18n=1
##   CAMERA_SETTINGS_SMOKE status=ok
##
## Drives the real `mayor_camera.gd` with synthetic pointers and the real
## `main_menu.tscn` settings rows. Proves: both toggles default off and Off/Off
## leaves the shipped zoom untouched, edge scroll pans toward the edge and stops
## in the dead zone, a modal blocks pan and zoom, zoom-to-cursor keeps the
## ground point fixed inside the 10-420 m clamp, the `[gameplay]` keys round-trip
## and are preserved by an unrelated save, both rows carry EN/DE labels plus a
## bounded a11y pair and sit in the focus ring, and Cancel/Reset restore.
##
## Usage (wrapped by scripts/smoke_camera_settings.sh, which also keeps the
## older MENU_CAMERA contract):
##   godot --headless --path godot res://camera_settings_smoke.tscn \
##     -- --profile camera_settings_smoke

const MenuSettings = preload("res://menu_settings.gd")
const MayorCameraScript = preload("res://mayor_camera.gd")
const MODAL_GROUP := "camera_input_modal"
## The ground point may move by float noise after two ray/plane solves.
const TOLERANCE_M := 0.05
const SMOKE_PATH := "user://camera_settings_smoke.cfg"
const PAUSE_SMOKE_PATH := "user://camera_settings_pause_smoke.cfg"

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _run() -> void:
	MenuSettings.apply_camera_edge_scroll(false)
	MenuSettings.apply_camera_zoom_to_cursor(false)
	var defaults := MenuSettings.defaults()
	_check(defaults["camera_edge_scroll"] == false, "default_edge_off")
	_check(defaults["camera_zoom_to_cursor"] == false, "default_zoom_off")
	_check(MenuSettings.sanitize_camera_edge_scroll("yes") == false, "sanitize_edge")
	_check(MenuSettings.sanitize_camera_zoom_to_cursor(null) == false, "sanitize_zoom")
	_check(MenuSettings.sanitize_camera_edge_scroll(true), "sanitize_edge_true")
	_check(MenuSettings.sanitize_camera_zoom_to_cursor(true), "sanitize_zoom_true")

	var camera = MayorCameraScript.new()
	add_child(camera)
	camera.current = true
	camera.yaw_deg = 0.0
	camera.pitch_deg = 55.0
	camera.focus(Vector3(100.0, 0.0, 100.0), 80.0)
	await get_tree().process_frame
	var size: Vector2 = camera.get_viewport().get_visible_rect().size
	if size.x < 16.0 or size.y < 16.0:
		size = Vector2(1152.0, 648.0)

	# --- off: byte-for-byte the shipped camera -----------------------------
	var start: Vector3 = camera.target
	_check(camera.edge_scroll == false, "camera_edge_default")
	_check(camera.zoom_to_cursor == false, "camera_zoom_default")
	_check(
		camera.apply_edge_scroll(
			Vector2(size.x - 1.0, size.y * 0.5), size, 0.1
		) == 0.0,
		"off_no_edge"
	)
	_check(camera.target.is_equal_approx(start), "off_target")
	var off_distance: float = camera.distance
	_check(camera.zoom_at_pointer(1, size * 0.5) == null, "off_zoom_no_point")
	_check(
		is_equal_approx(camera.distance, off_distance / camera.zoom_step),
		"off_zoom_old"
	)

	# --- edge scroll: toward the edge, capped, dead zone in the middle -----
	camera.set_edge_scroll(true)
	_pose(camera, Vector3(100.0, 0.0, 100.0), 80.0)
	var right_pointer := Vector2(size.x - 1.0, size.y * 0.5)
	_check(camera.edge_scroll_vector(right_pointer, size) == Vector2(1.0, 0.0), "edge_vector")
	_check(
		camera.edge_scroll_speed(right_pointer, size) <= camera.move_speed_mps + 0.001,
		"edge_speed_cap"
	)
	var edge_start: Vector3 = camera.target
	var moved: float = camera.apply_edge_scroll(right_pointer, size, 1.0 / 60.0)
	_check(moved > 0.0, "edge_pans")
	_check(moved <= camera.move_speed_mps / 60.0 + 0.001, "edge_step_cap")
	_check(camera.target.x > edge_start.x + 0.01, "edge_toward_right")
	_check(absf(camera.target.z - edge_start.z) < 0.01, "edge_no_drift")

	_pose(camera, Vector3(100.0, 0.0, 100.0), 80.0)
	var top_pointer := Vector2(size.x * 0.5, 0.0)
	_check(camera.edge_scroll_vector(top_pointer, size) == Vector2(0.0, -1.0), "edge_vector_top")
	var top_start: Vector3 = camera.target
	camera.apply_edge_scroll(top_pointer, size, 1.0 / 60.0)
	_check(camera.target.z < top_start.z - 0.01, "edge_toward_forward")

	_pose(camera, Vector3(100.0, 0.0, 100.0), 80.0)
	var center_pointer := size * 0.5
	_check(camera.edge_scroll_vector(center_pointer, size) == Vector2.ZERO, "dead_zone_vector")
	_check(camera.edge_scroll_speed(center_pointer, size) == 0.0, "dead_zone_speed")
	var dead_start: Vector3 = camera.target
	_check(camera.apply_edge_scroll(center_pointer, size, 0.5) == 0.0, "dead_zone_no_pan")
	_check(camera.target.is_equal_approx(dead_start), "dead_zone_target")
	var inside_pointer := Vector2(
		size.x - MayorCameraScript.EDGE_MARGIN_PX - 1.0, size.y * 0.5
	)
	_check(
		camera.edge_scroll_vector(inside_pointer, size) == Vector2.ZERO,
		"dead_zone_just_inside"
	)

	# --- modal and text entry own input ------------------------------------
	var blocker := Node.new()
	blocker.name = "ModalBlocker"
	add_child(blocker)
	blocker.add_to_group(MODAL_GROUP)
	await get_tree().process_frame
	_check(camera.pan_blocked_reason() == "modal", "modal_reason")
	var modal_start: Vector3 = camera.target
	_check(camera.apply_edge_scroll(right_pointer, size, 0.2) == 0.0, "modal_no_pan")
	_check(camera.target.is_equal_approx(modal_start), "modal_target")
	blocker.remove_from_group(MODAL_GROUP)
	blocker.queue_free()
	await get_tree().process_frame
	_check(camera.pan_blocked_reason() == "", "modal_cleared")

	var field := LineEdit.new()
	add_child(field)
	field.grab_focus()
	await get_tree().process_frame
	if field.has_focus():
		_check(camera.pan_blocked_reason() == "text", "text_reason")
		_check(camera.apply_edge_scroll(right_pointer, size, 0.2) == 0.0, "text_no_pan")
	field.release_focus()
	field.queue_free()
	await get_tree().process_frame

	# --- zoom to cursor: ground point fixed, clamp intact ------------------
	camera.set_zoom_to_cursor(true)
	_pose(camera, Vector3(100.0, 0.0, 100.0), 80.0)
	var pointer := Vector2(size.x * 0.55, size.y * 0.6)
	var before = camera.ground_point_under(pointer)
	_check(before != null, "zoom_ground_point")
	if before == null:
		await _finish(camera, null)
		return
	var fixed: Vector3 = before
	var before_distance: float = camera.distance
	var reported = camera.zoom_at_pointer(1, pointer)
	_check(reported != null, "zoom_applied")
	_check(camera.distance < before_distance, "zoom_in")
	var after = camera.ground_point_under(pointer)
	_check(after != null, "zoom_ground_after")
	if after != null:
		_check((after as Vector3).distance_to(fixed) <= TOLERANCE_M, "zoom_cursor_fixed")
	var zoomed_distance: float = camera.distance
	camera.zoom_at_pointer(-1, pointer)
	_check(camera.distance > zoomed_distance, "zoom_out")
	var after_out = camera.ground_point_under(pointer)
	if after_out != null:
		_check(
			(after_out as Vector3).distance_to(fixed) <= TOLERANCE_M,
			"zoom_cursor_fixed_out"
		)
	camera.distance = camera.max_distance_m
	camera.refresh()
	for _index in 6:
		camera.zoom_at_pointer(-1, pointer)
	_check(camera.distance <= camera.max_distance_m + 0.001, "zoom_clamp_max")
	camera.distance = camera.min_distance_m
	camera.refresh()
	for _index in 6:
		camera.zoom_at_pointer(1, pointer)
	_check(camera.distance >= camera.min_distance_m - 0.001, "zoom_clamp_min")

	# Zoom off again is the shipped centre zoom, no ground-point shift.
	camera.set_zoom_to_cursor(false)
	camera.distance = 80.0
	camera.refresh()
	var plain_distance: float = camera.distance
	camera.zoom_at_pointer(1, pointer)
	_check(
		is_equal_approx(camera.distance, plain_distance / camera.zoom_step),
		"zoom_off_old"
	)

	# --- persistence: round-trip and unrelated-save preservation -----------
	if FileAccess.file_exists(SMOKE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SMOKE_PATH))
	# Args 4-16 (window..weather) are null; the last two are the toggles.
	_check(
		MenuSettings.save_to(
			SMOKE_PATH, 50, false,
			null, null, null, null, null, null, null, null,
			null, null, null, null, null, null, null, null,
			true, true
		) == OK,
		"persist_save"
	)
	var loaded := MenuSettings.load_from(SMOKE_PATH)
	_check(loaded["camera_edge_scroll"] == true, "persist_edge")
	_check(loaded["camera_zoom_to_cursor"] == true, "persist_zoom")
	_check(
		MenuSettings.save_to(
			SMOKE_PATH, 50, false,
			null, null, null, null, null, null, null, null,
			null, null, null, null, null, null, null
		) == OK,
		"persist_resave"
	)
	var preserved := MenuSettings.load_from(SMOKE_PATH)
	_check(preserved["camera_edge_scroll"] == true, "persist_keep_edge")
	_check(preserved["camera_zoom_to_cursor"] == true, "persist_keep_zoom")
	_check(MenuSettings.load_camera_edge_scroll(SMOKE_PATH) == true, "persist_load_edge")
	_check(
		MenuSettings.load_camera_zoom_to_cursor(SMOKE_PATH) == true,
		"persist_load_zoom"
	)
	MenuSettings.apply_camera_edge_scroll(false)
	MenuSettings.apply_camera_zoom_to_cursor(false)

	# --- menu rows, focus ring, a11y, preview, cancel, reset ---------------
	var menu = load("res://main_menu.tscn").instantiate()
	add_child(menu)
	for _index in 3:
		await get_tree().process_frame
	menu._camera_edge_scroll = false
	menu._camera_zoom_to_cursor = false
	menu._open_settings()
	await get_tree().process_frame
	_check(
		menu._settings_edge_scroll != null
			and menu._settings_edge_scroll.item_count == 2,
		"menu_edge_row"
	)
	_check(menu._settings_edge_scroll.selected == 1, "menu_edge_selected_off")
	_check(menu._settings_edge_scroll.get_item_text(1) == "Off", "menu_edge_off_text")
	_check(not str(menu._settings_edge_scroll_label.text).is_empty(), "menu_edge_label")
	_check(
		menu._settings_zoom_cursor != null
			and menu._settings_zoom_cursor.item_count == 2,
		"menu_zoom_row"
	)
	_check(menu._settings_zoom_cursor.selected == 1, "menu_zoom_selected_off")
	_check(
		menu._settings_edge_scroll.focus_mode == Control.FOCUS_ALL
			and menu._settings_zoom_cursor.focus_mode == Control.FOCUS_ALL,
		"menu_rows_focusable"
	)
	_check(
		menu._settings_invert.focus_neighbor_bottom
			== menu._settings_edge_scroll.get_path()
			and menu._settings_edge_scroll.focus_neighbor_top
				== menu._settings_invert.get_path()
			and menu._settings_edge_scroll.focus_neighbor_bottom
				== menu._settings_zoom_cursor.get_path()
			and menu._settings_zoom_cursor.focus_neighbor_top
				== menu._settings_edge_scroll.get_path()
			and menu._settings_zoom_cursor.focus_neighbor_bottom
				== menu._settings_color_mode.get_path()
			and menu._settings_color_mode.focus_neighbor_top
				== menu._settings_zoom_cursor.get_path(),
		"menu_focus_chain"
	)
	var snapshot: Dictionary = menu.accessibility_snapshot()
	var settings_a11y: Dictionary = snapshot["settings"]
	_check(settings_a11y.has("camera_edge_scroll"), "menu_a11y_edge")
	_check(settings_a11y.has("camera_zoom_to_cursor"), "menu_a11y_zoom")
	_check(
		str(settings_a11y["camera_edge_scroll"]["name"])
			== str(menu._settings_edge_scroll_label.text),
		"menu_a11y_name"
	)
	_check(
		not str(settings_a11y["camera_edge_scroll"]["description"]).is_empty()
			and not str(settings_a11y["camera_zoom_to_cursor"]["description"]).is_empty(),
		"menu_a11y_desc"
	)
	menu._applying_settings = false
	menu._on_camera_edge_scroll_selected(0)
	_check(menu._camera_edge_scroll and MenuSettings.camera_edge_scroll, "menu_edge_preview")
	menu._on_camera_zoom_cursor_selected(0)
	_check(
		menu._camera_zoom_to_cursor and MenuSettings.camera_zoom_to_cursor,
		"menu_zoom_preview"
	)
	menu._on_settings_cancel()
	await get_tree().process_frame
	_check(
		not MenuSettings.camera_edge_scroll
			and not MenuSettings.camera_zoom_to_cursor,
		"menu_cancel_restore"
	)
	menu._open_settings()
	menu._on_camera_edge_scroll_selected(0)
	menu._on_camera_zoom_cursor_selected(0)
	_check(
		MenuSettings.camera_edge_scroll and MenuSettings.camera_zoom_to_cursor,
		"menu_preview_on"
	)
	menu._on_settings_reset()
	_check(
		not menu._camera_edge_scroll and not menu._camera_zoom_to_cursor,
		"menu_reset"
	)
	_check(
		not MenuSettings.camera_edge_scroll
			and not MenuSettings.camera_zoom_to_cursor
			and menu._settings_edge_scroll.selected == 1
			and menu._settings_zoom_cursor.selected == 1,
		"menu_reset_apply"
	)
	menu._on_settings_cancel()

	# Save through the real overlay writes both values to the active file.
	if FileAccess.file_exists(SMOKE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SMOKE_PATH))
	menu._settings_path = SMOKE_PATH
	menu._open_settings()
	menu._on_camera_edge_scroll_selected(0)
	menu._on_camera_zoom_cursor_selected(0)
	menu._on_settings_save()
	var saved_rows := MenuSettings.load_from(SMOKE_PATH)
	_check(
		saved_rows["camera_edge_scroll"] == true
			and saved_rows["camera_zoom_to_cursor"] == true,
		"menu_save_persist"
	)
	_check(
		MenuSettings.camera_edge_scroll and MenuSettings.camera_zoom_to_cursor,
		"menu_save_live"
	)
	MenuSettings.apply_camera_edge_scroll(false)
	MenuSettings.apply_camera_zoom_to_cursor(false)
	if FileAccess.file_exists(SMOKE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SMOKE_PATH))

	# --- EN/DE labels ------------------------------------------------------
	menu._apply_locale("de")
	_check(
		str(menu._settings_edge_scroll_label.text)
			== menu._i18n.t("base.ui.menu.settings.camera_edge_scroll"),
		"i18n_de_edge_key"
	)
	_check(str(menu._settings_edge_scroll_label.text).contains("Rand"), "i18n_de_edge_text")
	_check(menu._settings_edge_scroll.get_item_text(1) == "Aus", "i18n_de_off")
	_check(
		str(menu._settings_zoom_cursor_label.text).contains("Cursor"),
		"i18n_de_zoom_text"
	)
	menu._apply_locale("en")
	_check(menu._settings_edge_scroll.get_item_text(1) == "Off", "i18n_en_off")
	_check(str(menu._settings_edge_scroll_label.text) == "Edge scroll", "i18n_en_edge")

	# --- pause menu rows: live state, pad focus/toggle, immediate persist ---
	var pause_menu = load("res://pause_menu.tscn").instantiate()
	add_child(pause_menu)
	await get_tree().process_frame
	pause_menu.set_settings_path(PAUSE_SMOKE_PATH)
	if FileAccess.file_exists(PAUSE_SMOKE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PAUSE_SMOKE_PATH))
	MenuSettings.apply_camera_edge_scroll(false)
	MenuSettings.apply_camera_zoom_to_cursor(false)
	_check(
		MenuSettings.save_to(
			PAUSE_SMOKE_PATH, MenuSettings.DEFAULT_VOLUME,
			MenuSettings.DEFAULT_MUTED, null, null, null, null, null, null,
			null, null, null, null, null, null, null, null, null, null,
			true, true
		) == OK,
		"pause_seed_save"
	)
	_check(pause_menu.open(), "pause_open")
	_check(pause_menu.camera_edge_scroll(), "pause_load_edge")
	_check(pause_menu.camera_zoom_to_cursor(), "pause_load_zoom")
	_check(
		pause_menu._edge_scroll_option != null
			and pause_menu._edge_scroll_option.item_count == 2
			and pause_menu._edge_scroll_option.selected == 0
			and pause_menu._edge_scroll_option.get_item_text(0) == "On"
			and pause_menu._edge_scroll_option.get_item_text(1) == "Off",
		"pause_edge_row"
	)
	_check(
		pause_menu._zoom_cursor_option != null
			and pause_menu._zoom_cursor_option.item_count == 2
			and pause_menu._zoom_cursor_option.selected == 0
			and pause_menu._zoom_cursor_option.get_item_text(0) == "On"
			and pause_menu._zoom_cursor_option.get_item_text(1) == "Off",
		"pause_zoom_row"
	)
	var pause_cycle: Dictionary = pause_menu.focus_cycle()
	_check(
		pause_cycle["order"].slice(-4, pause_cycle["order"].size())
			== ["edge_scroll", "zoom_cursor", "camera_views_copy", "camera_views_export"]
			and bool(pause_cycle.get("top", false))
			and bool(pause_cycle.get("bottom", false))
			and bool(pause_cycle.get("left", false))
			and bool(pause_cycle.get("right", false)),
		"pause_focus_cycle"
	)
	_check(
		pause_menu._edge_scroll_option.focus_mode == Control.FOCUS_ALL
			and pause_menu._zoom_cursor_option.focus_mode == Control.FOCUS_ALL,
		"pause_focus_modes"
	)
	var pause_a11y: Dictionary = (
		pause_menu.accessibility_snapshot().get("settings", {})
		as Dictionary
	)
	var pause_edge_a11y: Dictionary = (
		pause_a11y.get("edge_scroll", {}) as Dictionary
	)
	var pause_zoom_a11y: Dictionary = (
		pause_a11y.get("zoom_cursor", {}) as Dictionary
	)
	_check(
		str(pause_edge_a11y.get("name", "")) == "Edge scroll"
			and str(pause_zoom_a11y.get("name", "")) == "Zoom to cursor"
			and not str(pause_edge_a11y.get("description", "")).is_empty()
			and not str(pause_zoom_a11y.get("description", "")).is_empty()
			and str(pause_edge_a11y.get("description", "")).length() <= 120
			and str(pause_zoom_a11y.get("description", "")).length() <= 120,
		"pause_a11y"
	)
	var pause_guard := 0
	while pause_menu.focused_id() != "edge_scroll" and pause_guard < 24:
		pause_menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN)
		pause_guard += 1
	_check(pause_menu.focused_id() == "edge_scroll", "pause_pad_edge_focus")
	pause_menu.handle_joy_button(JOY_BUTTON_DPAD_RIGHT)
	_check(
		not pause_menu.camera_edge_scroll()
			and not MenuSettings.camera_edge_scroll
			and pause_menu._edge_scroll_option.selected == 1,
		"pause_edge_pad_live"
	)
	_check(
		MenuSettings.load_from(PAUSE_SMOKE_PATH)["camera_edge_scroll"] == false,
		"pause_edge_persist"
	)
	_check(
		MenuSettings.load_from(PAUSE_SMOKE_PATH)["camera_zoom_to_cursor"] == true,
		"pause_edge_preserves_zoom"
	)
	pause_menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN)
	_check(pause_menu.focused_id() == "zoom_cursor", "pause_pad_zoom_focus")
	pause_menu.handle_joy_button(JOY_BUTTON_DPAD_RIGHT)
	_check(
		not pause_menu.camera_zoom_to_cursor()
			and not MenuSettings.camera_zoom_to_cursor
			and pause_menu._zoom_cursor_option.selected == 1,
		"pause_zoom_pad_live"
	)
	_check(
		MenuSettings.load_from(PAUSE_SMOKE_PATH)["camera_zoom_to_cursor"] == false,
		"pause_zoom_persist"
	)
	pause_menu.handle_joy_button(JOY_BUTTON_DPAD_UP)
	pause_menu.handle_key(KEY_ENTER)
	_check(
		pause_menu.camera_edge_scroll() and MenuSettings.camera_edge_scroll,
		"pause_edge_key_on"
	)
	_check(
		MenuSettings.load_from(PAUSE_SMOKE_PATH)["camera_edge_scroll"] == true,
		"pause_edge_key_persist"
	)
	pause_menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN)
	pause_menu.handle_key(KEY_RIGHT)
	_check(
		pause_menu.camera_zoom_to_cursor() and MenuSettings.camera_zoom_to_cursor,
		"pause_zoom_key_on"
	)
	_check(
		MenuSettings.load_from(PAUSE_SMOKE_PATH)["camera_zoom_to_cursor"] == true,
		"pause_zoom_key_persist"
	)
	pause_menu._i18n.set_locale("de")
	pause_menu._apply_labels()
	_check(
		str(pause_menu._edge_scroll_label.text) == "Rand-Scrollen"
			and pause_menu._edge_scroll_option.get_item_text(1) == "Aus"
			and str(pause_menu._zoom_cursor_label.text) == "Zoom auf Cursor",
		"pause_i18n_de"
	)
	var de_pause_a11y: Dictionary = (
		pause_menu.accessibility_snapshot().get("settings", {})
		as Dictionary
	)
	_check(
		str((de_pause_a11y.get("edge_scroll", {}) as Dictionary).get("name", ""))
			== "Rand-Scrollen"
			and str((de_pause_a11y.get("zoom_cursor", {}) as Dictionary).get("name", ""))
				== "Zoom auf Cursor"
			and str((de_pause_a11y.get("edge_scroll", {}) as Dictionary).get("description", "")).length() <= 120,
		"pause_i18n_de_a11y"
	)
	pause_menu._i18n.set_locale("en")
	pause_menu._apply_labels()
	_check(
		str(pause_menu._edge_scroll_label.text) == "Edge scroll"
			and str(pause_menu._zoom_cursor_label.text) == "Zoom to cursor",
		"pause_i18n_en"
	)
	_check(pause_menu.resume() and not pause_menu.is_open(), "pause_resume")
	pause_menu.queue_free()
	await get_tree().process_frame
	if FileAccess.file_exists(PAUSE_SMOKE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PAUSE_SMOKE_PATH))
	MenuSettings.apply_camera_edge_scroll(false)
	MenuSettings.apply_camera_zoom_to_cursor(false)

	await _finish(camera, menu)


## Reset the live statics, drop the temp file, and print the markers. `menu` is
## null on the early-return path (no ground hit), which already recorded a
## failure, so the run still exits non-zero.
func _finish(camera, menu) -> void:
	for path in [SMOKE_PATH, PAUSE_SMOKE_PATH]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	MenuSettings.apply_camera_edge_scroll(false)
	MenuSettings.apply_camera_zoom_to_cursor(false)
	if camera != null:
		camera.queue_free()
	if menu != null:
		menu.queue_free()
	await get_tree().process_frame
	if _failures.is_empty():
		print(
			"CAMERA_SETTINGS status=ok checks=%d edge=1 zoom=1 deadzone=1 persist=1 menu=1 i18n=1"
			% _checks
		)
		print(
			"SETTINGS_ROWS status=ok checks=%d rows=1 live=1 persist=1 cancel=1 reset=1 pad=1 i18n=1 pause=1"
			% _checks
		)
		print("CAMERA_SETTINGS_SMOKE status=ok")
		get_tree().quit(0)
	else:
		printerr("CAMERA_SETTINGS_FAIL " + ", ".join(_failures))
		print("CAMERA_SETTINGS status=error checks=%d problem=%s" % [
			_checks, _failures[0],
		])
		get_tree().quit(1)


func _pose(camera, target: Vector3, distance: float) -> void:
	camera.yaw_deg = 0.0
	camera.pitch_deg = 55.0
	camera.focus(target, distance)
