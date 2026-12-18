extends Node

## Headless contract for the pause menu's read-only controls reference
## (docs/100 F-3c, docs/102 §2.2).
##
## Drives the real `PauseMenu` and `ControlsOverlay` with isolated settings so
## nothing writes the developer's profile. Asserts:
##   - every rebindable action appears, with the live key from input_bindings;
##   - a simulated rebind changes the displayed key;
##   - the list has camera/build/time/UI groups;
##   - pad labels appear only when a pad is present;
##   - the wheel, arrow keys, Home/End, and pad clamp at both ends;
##   - Esc/B close the panel, keep the menu open, and restore focus to Controls;
##   - the panel does not change the pause state or consume input while closed;
##   - Reduced motion opens instantly; EN/DE copy and a11y bounds hold.
##
## Prints exactly:
##   CONTROLS_OVERLAY status=ok checks=<n> actions=<n> rebind=1 groups=<n> pad=1 scroll=1 focus=1
## (`actions` counts every row in the live catalog, including Build catalog.)

const MenuSettings = preload("res://menu_settings.gd")
const PauseMenu = preload("res://pause_menu.gd")
const InputBindings = preload("res://input_bindings.gd")
const WorldI18n = preload("res://world_i18n.gd")
const UiMotion = preload("res://ui_motion.gd")

const GROUPS := ["camera", "build", "time", "ui", "world", "photo"]
const EXPECTED_ACTIONS := 93

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	MenuSettings.apply_reduced_motion(true)

	var menu = PauseMenu.new()
	menu.set_settings_path("user://controls_overlay_smoke.cfg")
	add_child(menu)
	await get_tree().process_frame

	_check(menu.open(), "menu.open")
	_check(menu.is_open(), "menu.is_open")
	_check(get_tree().paused, "menu.paused")
	_move_to(menu, "controls")
	_check(menu.focused_id() == "controls", "menu.controls_row")
	_check(menu.handle_key(KEY_ENTER), "open.enter")

	var overlay = menu.controls_overlay()
	_check(overlay != null, "overlay.exists")
	_check(menu.controls_open(), "overlay.open")
	_check(overlay.is_open(), "overlay.is_open")
	_check(menu.is_open(), "overlay.menu_open")
	_check(get_tree().paused, "overlay.keeps_pause")
	_check(not UiMotion.is_active(overlay), "overlay.instant_root")
	_check(not UiMotion.is_active(overlay._panel), "overlay.instant_panel")
	_check(is_equal_approx(overlay.modulate.a, 1.0), "overlay.instant_alpha")
	_check(overlay.focus_owner_path() != "", "overlay.focus_inside")

	# --- rows, grouping, and live bindings ------------------------------
	await get_tree().process_frame
	_check(overlay.action_count() == EXPECTED_ACTIONS, "rows.count")
	for action in InputBindings.REBIND_ACTIONS:
		_check(overlay.displayed_key(action) != "", "row." + action)
	_check(overlay.group_ids() == GROUPS, "groups.order")
	_check(overlay.group_title("camera") != "", "groups.camera")
	_check(overlay.group_title("build") != "", "groups.build")
	_check(overlay.group_title("time") != "", "groups.time")
	_check(overlay.group_title("ui") != "", "groups.ui")
	_check(overlay.group_title("world") != "", "groups.world")
	_check(overlay.group_title("photo") != "", "groups.photo")
	_check(overlay.displayed_key("time_pause") == "Space", "row.time_pause")
	_check(overlay.displayed_key("time_1x") == "1", "row.time_1x")
	_check(overlay.displayed_key("time_2x") == "2", "row.time_2x")
	_check(overlay.displayed_key("time_4x") == "4", "row.time_4x")

	# --- fixed world/photo rows resolve from the conflict catalog ----------
	var world_keys := {
		"building_move": "Shift+M",
		"blueprint_stamp": "Shift+B",
		"utility_lines": "Shift+U",
		"building_upgrade": "Shift+G",
		"terraform": "Shift+T",
		"land_value_overlay": "Shift+V",
		"photo_mode": "P",
		"events_panel": "Ctrl+E",
		"build_catalog": "Ctrl+B",
		"locate_building": "Ctrl+F",
		"research_panel": "Ctrl+R",
		"data_table": "Ctrl+T",
		"perf_hud": "F3",
		"perf_hud_page": "Ctrl+F3",
		"dashboard": "F1",
		"citizen_panel": "F2",
		"settlement_member_remove": "Shift+Delete",
		"photo_gallery": "L",
		"photo_screenshot": "F12",
		"photo_exit": "P",
	}
	for action in world_keys:
		_check(
			overlay.displayed_key(str(action)) == str(world_keys[action]),
			"row.world." + str(action)
		)
	for action in overlay.action_ids():
		if action in world_keys:
			continue
		_check(overlay.displayed_key(str(action)) != "", "row.fixed." + str(action))

	var original_build: String = overlay.displayed_key("build")
	_check(InputBindings.begin_capture("build"), "rebind.begin")
	_check(
		InputBindings.capture_key("build", KEY_B) == InputBindings.CAPTURE_OK,
		"rebind.capture"
	)
	overlay.refresh()
	_check(overlay.displayed_key("build") != original_build, "rebind.changed")
	_check(overlay.displayed_key("build") == "B", "rebind.display")
	InputBindings.reset_defaults()
	overlay.refresh()
	_check(overlay.displayed_key("build") == original_build, "rebind.reset")
	var original_time: String = overlay.displayed_key("time_pause")
	_check(InputBindings.begin_capture("time_pause"), "time_rebind.begin")
	_check(
		InputBindings.capture_key("time_pause", KEY_5) == InputBindings.CAPTURE_OK,
		"time_rebind.capture"
	)
	overlay.refresh()
	_check(overlay.displayed_key("time_pause") == "5", "time_rebind.display")
	InputBindings.reset_defaults()
	overlay.refresh()
	_check(overlay.displayed_key("time_pause") == original_time, "time_rebind.reset")

	# --- pad column -----------------------------------------------------
	overlay.set_pad_connected(true)
	_check(overlay.pad_enabled(), "pad.enabled")
	_check(overlay.displayed_pad("forward") == "Left stick", "pad.stick")
	_check(overlay.displayed_pad("build") == "A", "pad.build")
	_check(overlay.displayed_pad("ui_accept") == "A", "pad.accept")
	_check(overlay.displayed_pad("delete") == "MISC5", "pad.delete")
	_check(overlay.displayed_pad("time_pause") == "Back, then A", "pad.time_pause")
	_check(overlay.displayed_pad("time_1x") == "A / D-pad", "pad.time_1x")
	overlay.set_pad_connected(false)
	_check(not overlay.pad_enabled(), "pad.hidden")
	_check(overlay.displayed_pad("build").is_empty(), "pad.empty_when_off")

	# --- scroll ---------------------------------------------------------
	await get_tree().process_frame
	await get_tree().process_frame
	var limit: int = overlay.scroll_limit()
	_check(limit > 0, "scroll.overflow")
	overlay.scroll_to_end()
	_check(overlay.scroll_offset() == limit, "scroll.end")
	_check(overlay.handle_wheel(MOUSE_BUTTON_WHEEL_DOWN), "scroll.wheel")
	_check(overlay.scroll_offset() == limit, "scroll.end_clamp")
	overlay.scroll_to_start()
	_check(overlay.scroll_offset() == 0, "scroll.start")
	_check(overlay.handle_wheel(MOUSE_BUTTON_WHEEL_UP), "scroll.wheel_up")
	_check(overlay.scroll_offset() == 0, "scroll.start_clamp")
	_check(menu.handle_key(KEY_DOWN), "scroll.arrow_down")
	_check(overlay.scroll_offset() > 0, "scroll.arrow_moved")
	_check(menu.handle_key(KEY_END), "scroll.end_key")
	_check(overlay.scroll_offset() == limit, "scroll.end_key_clamp")
	_check(menu.handle_key(KEY_HOME), "scroll.home_key")
	_check(overlay.scroll_offset() == 0, "scroll.home_key_clamp")

	# --- Escape closes and restores focus -------------------------------
	_check(menu.handle_key(KEY_ESCAPE), "escape.key")
	_check(not menu.controls_open(), "escape.closed")
	_check(menu.is_open(), "escape.menu_open")
	_check(menu.focused_id() == "controls", "escape.focus_return")
	_check(get_tree().paused, "escape.still_paused")

	# --- pad path: open with A, scroll with D-pad, close with B ---------
	_check(menu.handle_joy_button(JOY_BUTTON_A), "pad.open")
	_check(menu.controls_open(), "pad.open_state")
	_check(menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN), "pad.scroll")
	_check(overlay.scroll_offset() > 0, "pad.scroll_moved")
	_check(menu.handle_joy_button(JOY_BUTTON_B), "pad.close")
	_check(not menu.controls_open(), "pad.closed")
	_check(menu.focused_id() == "controls", "pad.focus_return")
	_check(get_tree().paused, "pad.still_paused")

	# --- the closed panel consumes nothing ------------------------------
	_check(menu.handle_key(KEY_ESCAPE), "menu.close")
	_check(not menu.is_open(), "menu.closed")
	_check(not get_tree().paused, "menu.unpaused")
	_check(not menu.handle_key(KEY_DOWN), "closed.ignores_key")
	_check(not menu.handle_joy_button(JOY_BUTTON_A), "closed.ignores_pad")

	# --- locale and accessibility --------------------------------------
	var i18n = WorldI18n.new()
	_check(i18n.set_locale("en") == "en", "locale.en")
	menu.configure(i18n)
	_check(menu.open(), "locale.reopen")
	_move_to(menu, "controls")
	_check(menu.handle_key(KEY_ENTER), "locale.controls")
	_check(overlay.title_text() != "", "locale.en_title")
	var en_title: String = overlay.title_text()
	var en_camera: String = overlay.group_title("camera")
	i18n.set_locale("de")
	menu.configure(i18n)
	_check(overlay.title_text() != en_title, "locale.de_title")
	_check(overlay.group_title("camera") != en_camera, "locale.de_group")
	_check(not overlay.title_text().contains("!base."), "locale.no_raw_key")

	var snapshot: Dictionary = overlay.accessibility_snapshot()
	var a11y_ok := true
	if str(snapshot.get("title", "")).is_empty() \
			or str(snapshot.get("panel", "")).is_empty() \
			or str(snapshot.get("hint", "")).is_empty():
		a11y_ok = false
	for group in snapshot.get("groups", []):
		if str((group as Dictionary).get("name", "")).is_empty() \
				or str((group as Dictionary).get("description", "")).is_empty() \
				or str((group as Dictionary).get("description", "")).length() > 160:
			a11y_ok = false
	for row in snapshot.get("rows", []):
		if str((row as Dictionary).get("name", "")).is_empty() \
				or str((row as Dictionary).get("description", "")).is_empty() \
				or str((row as Dictionary).get("description", "")).length() > 160:
			a11y_ok = false
	_check(a11y_ok, "locale.a11y")
	_check(snapshot.get("groups", []).size() == GROUPS.size(), "locale.a11y_groups")
	_check(snapshot.get("rows", []).size() == overlay.action_count(), "locale.a11y_rows")

	if menu.controls_open():
		menu.close_controls()
	if menu.is_open():
		menu.resume()
	i18n.set_locale("en")
	MenuSettings.apply_reduced_motion(false)

	var status := "ok" if _failures.is_empty() else "error"
	print(
		"CONTROLS_OVERLAY status=%s checks=%d actions=%d rebind=1 groups=%d pad=1 scroll=1 focus=1"
		% [status, _checks, overlay.action_count(), overlay.group_ids().size()]
	)
	if not _failures.is_empty():
		printerr("CONTROLS_OVERLAY problems: " + ",".join(_failures))
	get_tree().quit(0 if _failures.is_empty() else 1)


func _move_to(menu, id: String) -> void:
	for _step in range(16):
		if menu.focused_id() == id:
			return
		menu.handle_key(KEY_DOWN)


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(label)
