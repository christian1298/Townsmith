extends SceneTree

## Headless contract for non-movement gamepad button rebinding (docs/100
## B-135, docs/101 Gamepad coverage, docs/102).
##
## Covers:
##   default    every shipped pad mapping stays byte-for-byte identical and
##              defaults are conflict-free in the global catalog
##   capture    Settings row reachable, focused row enters capture, accepts a
##              pressed button, ignores stick motion, Esc/B cancels, and the
##              delta-driven timeout deterministically cancels
##   conflict   unknown action/invalid-button/reserved/navigation/duplicate
##              refusals leave the draft untouched and name the owner
##   persist    `[pad_actions]` round-trip in the per-profile bindings file;
##              old files without the section load defaults
##   reset      Reset restores every shipped default
##   live       the real world and editor dispatch the rebound button on the
##              next input (old defaults inert) and keep world checksums stable
##   overlay    pause Controls overlay Pad column and `?`/F12 controls help
##              reflect custom bindings
##   isolate    named profile bindings never bleed into another profile path
##   readonly   binding/capture/save/reset never touches a save file or world
##              checksum
##   i18n       new EN/DE keys exist, differ, and stay within the pseudo bound
##
## Prints:
##   GAMEPAD_REBIND status=ok checks=<n> default=1 capture=1 persist=1 \
##     conflict=1 cancel=1 reset=1 live=1 overlay=1 isolate=1 readonly=1 i18n=1

const InputBindings = preload("res://input_bindings.gd")
const KeybindConflicts = preload("res://keybind_conflicts.gd")
const Profile = preload("res://profile.gd")
const MenuSettings = preload("res://menu_settings.gd")
const WorldI18n = preload("res://world_i18n.gd")
const UiMotion = preload("res://ui_motion.gd")
## Scenes are loaded at runtime (after project autoloads are registered) so
## the --script entry point can instantiate the real main menu/world/editor.
const MAIN_MENU_SCENE := "res://main_menu.tscn"
const WORLD_SCENE := "res://world_placement.tscn"
const EDITOR_SCENE := "res://editor.tscn"
const CONTROLS_OVERLAY_SCRIPT := "res://controls_overlay.gd"
const CONTROLS_HELP_SCENE := "res://controls_help.tscn"

const PROFILE_ID := "gamepad_rebind_smoke"
const LEGACY_FILE := "user://gamepad_rebind_legacy.cfg"
const SAMPLE_SAVE := "user://gamepad_rebind_readonly.json"
const SAMPLE_SAVE_BYTES := "{\"version\":1,\"readonly\":true}\n"
const CAPTURE_ACTION := "rotate"
const CAPTURE_BUTTON := JOY_BUTTON_PADDLE1
const CAPTURE_LIBRARY := JOY_BUTTON_PADDLE2
const CAPTURE_BUILD := JOY_BUTTON_PADDLE3
const CAPTURE_SNAP := JOY_BUTTON_PADDLE4

const EN_PAD_KEYS := [
	"base.ui.menu.settings.pad_actions",
	"base.ui.menu.settings.pad_actions.reset",
	"base.ui.menu.settings.pad_actions.reset_done",
	"base.ui.menu.settings.actions.pad_build",
	"base.ui.menu.settings.actions.pad_rotate",
	"base.ui.menu.settings.actions.pad_delete",
	"base.ui.menu.settings.actions.pad_snap",
	"base.ui.menu.settings.actions.pad_library",
	"base.ui.menu.settings.actions.pad_detail",
	"base.ui.menu.settings.actions.pad_guide",
	"base.ui.menu.settings.actions.pad_time_focus",
	"base.ui.menu.settings.actions.pad_save",
	"base.ui.menu.settings.capture.pad_action",
	"base.ui.menu.settings.capture.pad_action_done",
	"base.ui.menu.settings.capture.pad_hint",
	"base.ui.menu.settings.capture.pad_conflict_action",
	"base.ui.menu.settings.capture.pad_reserved",
	"base.ui.menu.settings.capture.pad_canceled",
	"base.ui.menu.settings.capture.pad_timeout",
	"base.ui.menu.settings.capture.pad_invalid",
	"base.ui.menu.a11y.pad_actions_hint",
	"base.ui.menu.a11y.pad_actions_reset_hint",
	"base.ui.pause.controls.pad.time_focus_custom",
	"base.ui.controls.column.keys",
	"base.ui.controls.column.gamepad",
	"base.ui.controls.column.action",
	"base.ui.controls.a11y.pad",
]
## Same-text EN/DE tokens are controller glyphs, not prose.
const SAME_TEXT_OK := {
	"base.ui.controls.column.gamepad": true,
	"base.ui.controls.a11y.pad": true,
}

var _checks := 0
var _groups := {
	"default": true,
	"capture": true,
	"conflict": true,
	"cancel": true,
	"persist": true,
	"reset": true,
	"live": true,
	"overlay": true,
	"isolate": true,
	"readonly": true,
	"i18n": true,
}
var _failures: PackedStringArray = []
var _active_path := ""
var _menu
var _world
var _editor
var _completed := false


func _initialize() -> void:
	await _run()
	var ok := _completed and _failures.is_empty()
	if not _completed and _failures.is_empty():
		_failures.append("run_aborted")
	for group in _groups:
		if not bool(_groups[group]):
			ok = false
	var bits := PackedStringArray()
	for key in ["default", "capture", "persist", "conflict", "cancel", "reset",
			"live", "overlay", "isolate", "readonly", "i18n"]:
		bits.append("%s=%d" % [key, 1 if bool(_groups[key]) else 0])
	if ok:
		print("GAMEPAD_REBIND status=ok checks=%d %s" % [_checks, " ".join(bits)])
		quit(0)
	else:
		printerr("GAMEPAD_REBIND_FAIL " + ",".join(_failures))
		print("GAMEPAD_REBIND status=error checks=%d %s" % [_checks, " ".join(bits)])
		quit(1)


func _check(condition: bool, label: String, group: String = "", output_group: String = "") -> bool:
	_checks += 1
	var target_group := output_group if not output_group.is_empty() else group
	if not condition:
		_failures.append(label)
		if not target_group.is_empty() and _groups.has(target_group):
			_groups[target_group] = false
	return condition


func _remove(path: String) -> void:
	var absolute := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(absolute):
		DirAccess.remove_absolute(absolute)


func _button_event(button: int, pressed: bool = true) -> InputEventJoypadButton:
	var event := InputEventJoypadButton.new()
	event.device = 0
	event.button_index = button
	event.pressed = pressed
	return event


func _key_event(code: int) -> InputEventKey:
	var event := InputEventKey.new()
	event.pressed = true
	event.keycode = code
	event.physical_keycode = code
	return event


func _motion_event() -> InputEventJoypadMotion:
	var event := InputEventJoypadMotion.new()
	event.device = 0
	event.axis = JOY_AXIS_LEFT_X
	event.axis_value = 1.0
	return event


func _run() -> void:
	if Profile.active_profile() != PROFILE_ID:
		_check(false, "profile_arg", "isolate")
		return
	_active_path = Profile.input_bindings_path()
	_remove(_active_path)
	_remove(LEGACY_FILE)
	_remove(SAMPLE_SAVE)
	InputBindings.reset_defaults()
	InputBindings.load_bindings()

	# --- default: exact shipped mappings, conflict-free -------------------
	var expected_defaults := {
		"build": JOY_BUTTON_A,
		"rotate": JOY_BUTTON_X,
		"delete": JOY_BUTTON_MISC5,
		"snap": JOY_BUTTON_RIGHT_SHOULDER,
		"library": JOY_BUTTON_Y,
		"detail": JOY_BUTTON_RIGHT_SHOULDER,
		"guide": JOY_BUTTON_RIGHT_STICK,
		"time_focus": JOY_BUTTON_BACK,
		"save": JOY_BUTTON_START,
	}
	_check(InputBindings.PAD_ACTION_SET.size() == expected_defaults.size(), "default.count", "default")
	for action in expected_defaults:
		_check(
			InputBindings.pad_action_button(str(action)) == int(expected_defaults[action])
				and InputBindings.default_pad_action_button(str(action)) == int(expected_defaults[action]),
			"default.%s" % str(action), "default")
	_check(KeybindConflicts.conflict_count() == 0, "default.conflicts", "default")
	_check(
		KeybindConflicts.startup_line() == "KEYBIND_CONFLICTS status=ok conflicts=0",
		"default.startup", "default")
	_check(
		InputBindings.pad_action_for_button(JOY_BUTTON_A, "world") == "build"
			and InputBindings.pad_action_for_button(JOY_BUTTON_X, "world") == "rotate"
			and InputBindings.pad_action_for_button(JOY_BUTTON_Y, "world") == "library"
			and InputBindings.pad_action_for_button(JOY_BUTTON_BACK, "world") == "time_focus"
			and InputBindings.pad_action_for_button(JOY_BUTTON_START, "world") == "save"
			and InputBindings.pad_action_for_button(JOY_BUTTON_RIGHT_STICK, "world") == "guide"
			and InputBindings.pad_action_for_button(JOY_BUTTON_RIGHT_SHOULDER, "world") == "detail"
			and InputBindings.pad_action_for_button(JOY_BUTTON_RIGHT_SHOULDER, "editor") == "snap"
			and InputBindings.pad_action_for_button(JOY_BUTTON_MISC5, "world") == "delete"
			and InputBindings.pad_action_for_button(JOY_BUTTON_MISC5, "editor") == "delete",
		"default.contexts", "default")
	# Old input_bindings.cfg without [pad_actions] loads the defaults.
	var legacy := ConfigFile.new()
	legacy.set_value("input", "movement_scheme", "wasd")
	legacy.set_value("actions", "build", KEY_B)
	_check(legacy.save(LEGACY_FILE) == OK, "legacy.write")
	InputBindings.load_bindings(LEGACY_FILE)
	var legacy_defaults_ok := true
	for action in expected_defaults:
		if InputBindings.pad_action_button(str(action)) != int(expected_defaults[action]):
			legacy_defaults_ok = false
	_check(legacy_defaults_ok, "legacy.defaults", "default")
	_check(InputBindings.key_for_action("build") == KEY_B, "legacy.keyboard", "default")
	InputBindings.load_bindings(_active_path)

	# --- i18n strings exist, differ, stay bounded -------------------------
	_check_i18n()

	# --- settings capture flow -------------------------------------------
	MenuSettings.apply_reduced_motion(true)
	var main_menu_scene = load(MAIN_MENU_SCENE)
	_menu = main_menu_scene.instantiate()
	root.add_child(_menu)
	await process_frame
	await process_frame
	# Re-apply after the menu's own `_load_settings()` reads the isolated
	# profile settings file.
	MenuSettings.apply_reduced_motion(true)
	_menu._open_settings()
	_check(
		_menu._settings_overlay.visible
			and is_equal_approx(_menu._settings_overlay.modulate.a, 1.0)
			and not UiMotion.is_active(_menu._settings_overlay),
		"capture.reduced_instant", "capture")
	_check(
		_menu._settings_pad_actions != null
			and _menu._settings_pad_actions.focus_mode == Control.FOCUS_ALL
			and _menu._settings_actions.focus_neighbor_bottom
				== _menu._settings_pad_actions.get_path()
			and _menu._settings_pad_actions.focus_neighbor_top
				== _menu._settings_actions.get_path(),
		"capture.row_reachable", "capture")
	_menu._on_pad_actions_pressed()
	_check(
		_menu._pad_actions_panel.visible
			and _menu._pad_action_buttons.size() == InputBindings.PAD_ACTION_SET.size()
			and (_menu._pad_action_buttons["build"] as Button).has_focus(),
		"capture.panel_focus", "capture")
	# Pause motion is not a button: it never binds while capture is active.
	_menu._on_pad_action_rebind_pressed(CAPTURE_ACTION)
	_check(
		InputBindings.is_pad_capturing()
			and InputBindings.pad_capture_action() == CAPTURE_ACTION
			and str(_menu._settings_capture.text).contains("Rotate"),
		"capture.begin", "capture")
	_menu._unhandled_input(_motion_event())
	_check(
		InputBindings.is_pad_capturing()
			and InputBindings.pad_action_button(CAPTURE_ACTION) == JOY_BUTTON_X,
		"capture.motion_ignored", "capture")
	_menu._unhandled_input(_button_event(CAPTURE_BUTTON, true))
	_check(
		not InputBindings.is_pad_capturing()
			and InputBindings.pad_action_button(CAPTURE_ACTION) == CAPTURE_BUTTON,
		"capture.accept_button", "capture")
	_check(
		(_menu._pad_action_buttons[CAPTURE_ACTION] as Button).text
			== InputBindings.pad_button_label(CAPTURE_BUTTON)
			and str(_menu._settings_status.text).contains("button updated"),
		"capture.row_updated", "capture")

	# --- cancel: B, Escape, and deterministic delta timeout --------------
	var before_delete := InputBindings.pad_action_button("delete")
	_menu._on_pad_action_rebind_pressed("delete")
	_menu._unhandled_input(_button_event(JOY_BUTTON_B, true))
	_check(
		not InputBindings.is_pad_capturing()
			and InputBindings.pad_action_button("delete") == before_delete
			and str(_menu._settings_status.text).contains("canceled"),
		"cancel.b", "cancel")
	_menu._on_pad_action_rebind_pressed("delete")
	_menu._unhandled_input(_key_event(KEY_ESCAPE))
	_check(
		not InputBindings.is_pad_capturing()
			and InputBindings.pad_action_button("delete") == before_delete
			and str(_menu._settings_status.text).contains("canceled"),
		"cancel.escape", "cancel")
	_menu._on_pad_action_rebind_pressed("delete")
	_menu._process(4.0)
	_check(InputBindings.is_pad_capturing(), "capture.timeout_not_yet", "cancel")
	_menu._process(4.1)
	_check(
		not InputBindings.is_pad_capturing()
			and InputBindings.pad_action_button("delete") == before_delete
			and str(_menu._settings_status.text).contains("timed out"),
		"capture.delta_timeout", "cancel")

	# --- conflict / invalid / reserved rejection -------------------------
	var rotate_before := InputBindings.pad_action_button("rotate")
	_check(
		InputBindings.begin_pad_capture("rotate")
			and InputBindings.capture_pad_button("rotate", JOY_BUTTON_Y)
				== InputBindings.CAPTURE_CONFLICT
			and InputBindings.pad_action_button("rotate") == rotate_before,
		"conflict.duplicate", "conflict")
	InputBindings.cancel_pad_capture()
	_check(
		InputBindings.capture_pad_button("unknown", JOY_BUTTON_X)
			== InputBindings.CAPTURE_INVALID
			and InputBindings.capture_pad_button("rotate", 9999)
				== InputBindings.CAPTURE_INVALID
			and InputBindings.capture_pad_button("rotate", -1)
				== InputBindings.CAPTURE_INVALID,
		"conflict.invalid", "conflict")
	_check(
		InputBindings.capture_pad_button("rotate", JOY_BUTTON_B)
			== InputBindings.CAPTURE_RESERVED
			and InputBindings.capture_pad_button("rotate", JOY_BUTTON_DPAD_UP)
				== InputBindings.CAPTURE_RESERVED
			and InputBindings.capture_pad_button("rotate", JOY_BUTTON_LEFT_STICK)
				== InputBindings.CAPTURE_RESERVED,
		"conflict.reserved", "conflict")
	InputBindings.cancel_pad_capture()
	# UI conflict names the catalog owner and stays capturing.
	_menu._on_pad_action_rebind_pressed("rotate")
	_menu._unhandled_input(_button_event(JOY_BUTTON_Y, true))
	_check(
		InputBindings.is_pad_capturing()
			and InputBindings.pad_action_button("rotate") == rotate_before
			and str(_menu._settings_status.text).contains("Blueprint library"),
		"conflict.ui_named", "conflict")
	_menu._unhandled_input(_button_event(JOY_BUTTON_B, true))
	# Fixed pad shortcut conflict is refused too (MISC1 = bus markers).
	_menu._on_pad_action_rebind_pressed("rotate")
	_menu._unhandled_input(_button_event(JOY_BUTTON_MISC1, true))
	_check(
		InputBindings.is_pad_capturing()
			and InputBindings.pad_action_button("rotate") == rotate_before
			and str(_menu._settings_status.text).contains("Bus stop markers"),
		"conflict.fixed_named", "conflict")
	_menu._unhandled_input(_button_event(JOY_BUTTON_B, true))

	# --- persist / reload / profile isolation ----------------------------
	_menu._on_pad_action_rebind_pressed("library")
	_menu._unhandled_input(_button_event(CAPTURE_LIBRARY, true))
	_check(
		InputBindings.pad_action_button("library") == CAPTURE_LIBRARY,
		"persist.capture_library", "persist")
	# read-only sample file must survive every binding write below.
	var save_handle := FileAccess.open(SAMPLE_SAVE, FileAccess.WRITE)
	save_handle.store_string(SAMPLE_SAVE_BYTES)
	save_handle.close()
	_check(InputBindings.save_bindings(_active_path) == OK, "persist.save", "persist")
	var config := ConfigFile.new()
	_check(config.load(_active_path) == OK, "persist.load_file", "persist")
	_check(
		int(config.get_value("pad_actions", "rotate", -1)) == CAPTURE_BUTTON
			and int(config.get_value("pad_actions", "library", -1)) == CAPTURE_LIBRARY,
		"persist.section_values", "persist")
	InputBindings.reset_defaults()
	InputBindings.load_bindings(_active_path)
	_check(
		InputBindings.pad_action_button("rotate") == CAPTURE_BUTTON
			and InputBindings.pad_action_button("library") == CAPTURE_LIBRARY,
		"persist.reload", "persist")
	# Profile isolation: two named profile paths keep independent maps.
	var profile_a := str(Profile.profile_paths("pad_smoke_a")["input_bindings"])
	var profile_b := str(Profile.profile_paths("pad_smoke_b")["input_bindings"])
	_remove(profile_a)
	_remove(profile_b)
	_check(
		profile_a != profile_b and profile_a.contains("/profiles/pad_smoke_a/")
			and profile_b.contains("/profiles/pad_smoke_b/"),
		"isolate.paths", "isolate")
	InputBindings.load_bindings(profile_a)
	InputBindings.begin_pad_capture("rotate")
	InputBindings.capture_pad_button("rotate", JOY_BUTTON_PADDLE3 + 0)
	_check(InputBindings.save_bindings(profile_a) == OK, "isolate.save_a", "isolate")
	InputBindings.load_bindings(profile_b)
	_check(
		InputBindings.pad_action_button("rotate") == JOY_BUTTON_X,
		"isolate.b_defaults", "isolate")
	InputBindings.begin_pad_capture("rotate")
	InputBindings.capture_pad_button("rotate", JOY_BUTTON_MISC6)
	_check(InputBindings.save_bindings(profile_b) == OK, "isolate.save_b", "isolate")
	InputBindings.load_bindings(profile_a)
	_check(
		InputBindings.pad_action_button("rotate") == JOY_BUTTON_PADDLE3 + 0,
		"isolate.a_kept", "isolate")
	InputBindings.load_bindings(profile_b)
	_check(
		InputBindings.pad_action_button("rotate") == JOY_BUTTON_MISC6,
		"isolate.b_kept", "isolate")
	_remove(profile_a)
	_remove(profile_b)
	InputBindings.load_bindings(_active_path)

	# --- reset restores defaults -----------------------------------------
	_menu._on_pad_actions_reset()
	var reset_ok := true
	for action in expected_defaults:
		if InputBindings.pad_action_button(str(action)) != int(expected_defaults[action]):
			reset_ok = false
	_check(reset_ok, "reset.defaults", "reset")
	_check(
		str(_menu._settings_status.text).contains("reset")
			and (_menu._pad_action_buttons["rotate"] as Button).text == "X",
		"reset.row_updated", "reset")
	# Settings Cancel restores the pre-open snapshot (including pad map).
	_menu._on_pad_action_rebind_pressed("rotate")
	_menu._unhandled_input(_button_event(CAPTURE_BUTTON, true))
	_menu._on_settings_cancel()
	_check(
		InputBindings.pad_action_button("rotate") == JOY_BUTTON_X,
		"reset.cancel_restores", "reset")
	MenuSettings.apply_reduced_motion(false)

	# --- live world + editor + readonly ----------------------------------
	# Persist a full custom set used by the live scenes.
	for pair in [
		["rotate", CAPTURE_BUTTON],
		["library", CAPTURE_LIBRARY],
		["build", CAPTURE_BUILD],
		["snap", CAPTURE_SNAP],
	]:
		InputBindings.begin_pad_capture(str(pair[0]))
		_check(
			InputBindings.capture_pad_button(str(pair[0]), int(pair[1]))
				== InputBindings.CAPTURE_OK,
			"live.capture_%s" % str(pair[0]), "live")
	_check(InputBindings.save_bindings(_active_path) == OK, "live.save", "live")
	InputBindings.load_bindings(_active_path)
	_check(KeybindConflicts.conflict_count() == 0, "live.no_conflicts", "live")

	var world_scene = load(WORLD_SCENE)
	_world = world_scene.instantiate()
	root.add_child(_world)
	await process_frame
	_world.set_process(false)
	_world.time_paused = true
	_world._autosave_allowed = false
	_world._autosave_enabled = false
	var placement_before := str(_world.core.world_placement_checksum())
	var road_before := str(_world.core.road_checksum())
	var economy_state_before: Dictionary = _world.core.economy_state()
	var economy_before := str(economy_state_before.get("balance", 0.0)) + "|" + str(economy_state_before.get("checksum", ""))
	var old_x := _button_event(JOY_BUTTON_X, true)
	var new_rotate := _button_event(CAPTURE_BUTTON, true)
	_check(
		_world._gamepad_action_for_event(old_x).is_empty()
			and _world._gamepad_action_for_event(new_rotate) == "rotate",
		"live.world_mapping", "live")
	var rotation_before := int(_world.rotation_deg)
	_world._input(new_rotate)
	_check(
		int(_world.rotation_deg) == posmod(rotation_before + 90, 360),
		"live.world_dispatch", "live")
	_check(
		_world._gamepad_action_for_event(_button_event(CAPTURE_BUILD, true)) == "ui_accept"
			and _world._gamepad_action_for_event(_button_event(JOY_BUTTON_A, true)).is_empty(),
		"live.world_build_mapping", "live")
	_check(
		_world._gamepad_action_for_event(_button_event(CAPTURE_LIBRARY, true)) == "library",
		"live.world_library_mapping", "live")
	var economy_state_after: Dictionary = _world.core.economy_state()
	_check(
		str(_world.core.world_placement_checksum()) == placement_before
			and str(_world.core.road_checksum()) == road_before
			and str(economy_state_after.get("balance", 0.0)) + "|" + str(economy_state_after.get("checksum", "")) == economy_before,
		"readonly.world_checksums", "readonly")
	var save_bytes := FileAccess.get_file_as_string(SAMPLE_SAVE)
	_check(save_bytes == SAMPLE_SAVE_BYTES, "readonly.sample_save", "readonly")

	# Editor: seed onboarding/objectives as dismissed, then exercise snap.
	var onboarding := ConfigFile.new()
	onboarding.set_value("onboarding", "seen", true)
	onboarding.set_value("onboarding", "objective_card_dismissed", true)
	onboarding.save("user://editor_onboarding.cfg")
	var profile_onboarding := ConfigFile.new()
	profile_onboarding.set_value("onboarding", "seen", true)
	profile_onboarding.set_value("onboarding", "objective_card_dismissed", true)
	profile_onboarding.save(Profile.onboarding_path())
	var editor_scene = load(EDITOR_SCENE)
	_editor = editor_scene.instantiate()
	root.add_child(_editor)
	await process_frame
	_editor.set_process(false)
	var snap_before := bool(_editor.snap_enabled)
	_check(
		_editor._gamepad_action_for_event(_button_event(JOY_BUTTON_RIGHT_SHOULDER, true)).is_empty()
			and _editor._gamepad_action_for_event(_button_event(CAPTURE_SNAP, true)) == "pad_snap",
		"live.editor_mapping", "live")
	_editor._unhandled_input(_button_event(CAPTURE_SNAP, true))
	_check(
		bool(_editor.snap_enabled) != snap_before,
		"live.editor_snap_dispatch", "live")
	_check(
		_editor._gamepad_action_for_event(_button_event(JOY_BUTTON_MISC5, true))
			== "pad_delete",
		"live.editor_delete_default", "live")

	# --- controls overlay and controls help reflect custom bindings ------
	var i18n = WorldI18n.new()
	i18n.set_locale("en")
	var controls_overlay_script = load(CONTROLS_OVERLAY_SCRIPT)
	var overlay = controls_overlay_script.new()
	root.add_child(overlay)
	await process_frame
	overlay.configure(i18n)
	overlay.set_pad_connected(true)
	overlay.refresh()
	_check(
		overlay.displayed_pad("rotate") == InputBindings.pad_button_label(CAPTURE_BUTTON)
			and overlay.displayed_pad("build") == InputBindings.pad_button_label(CAPTURE_BUILD)
			and overlay.displayed_pad("delete") == "MISC5"
			and overlay.displayed_pad("snap") == InputBindings.pad_button_label(CAPTURE_SNAP)
			and overlay.displayed_pad("time_pause") == "Back, then A",
		"overlay.custom_pad", "overlay")
	var help_scene = load(CONTROLS_HELP_SCENE)
	var help = help_scene.instantiate()
	root.add_child(help)
	await process_frame
	help.configure(i18n)
	help.open()
	_check(
		help.pad_text_for_action("base.ui.controls.row.rotate_blueprint")
			== InputBindings.pad_button_label(CAPTURE_BUTTON)
			and help.pad_text_for_action("base.ui.controls.row.architect")
				== InputBindings.pad_button_label(CAPTURE_BUILD)
			and help.pad_text_for_action("base.ui.controls.row.bulldoze") == "MISC5"
			and help.pad_tokens().has("R3")
			and help.pad_tokens().has("Start"),
		"overlay.help_custom", "overlay")
	var help_a11y: Dictionary = help.accessibility_snapshot()
	var help_a11y_ok := true
	for row in help_a11y.get("rows", []):
		var entry: Dictionary = row
		if str(entry.get("description", "")).length() > 160 \
				or str(entry.get("pad", "")).is_empty():
			help_a11y_ok = false
	_check(help_a11y_ok, "overlay.help_a11y", "overlay")
	overlay.queue_free()
	help.queue_free()

	# --- reset again and verify overlay restores defaults ----------------
	InputBindings.reset_pad_actions()
	_check(
		InputBindings.pad_action_button("rotate") == JOY_BUTTON_X
			and InputBindings.pad_action_button("build") == JOY_BUTTON_A
			and InputBindings.pad_action_button("snap") == JOY_BUTTON_RIGHT_SHOULDER,
		"reset.pad_actions", "reset")
	_check(
		InputBindings.key_for_action("build") == InputBindings.default_action_key("build"),
		"reset.keyboard_kept", "reset")
	_check(
		FileAccess.get_file_as_string(SAMPLE_SAVE) == SAMPLE_SAVE_BYTES,
		"readonly.sample_save_after_reset", "readonly")

	# Cleanup live scenes / temp files.
	if _editor != null:
		_editor.queue_free()
	if _world != null:
		_world.queue_free()
	await process_frame
	_remove(_active_path)
	_remove(_active_path.get_base_dir().path_join("settings.cfg"))
	_remove(_active_path.get_base_dir().path_join("editor_prefs.cfg"))
	_remove(Profile.onboarding_path())
	_remove(LEGACY_FILE)
	_remove(SAMPLE_SAVE)
	_remove("user://editor_onboarding.cfg")
	InputBindings.reset_defaults()
	_completed = true


func _check_i18n() -> void:
	var en := WorldI18n.new()
	var de := WorldI18n.new()
	en.set_locale("en")
	de.set_locale("de")
	var labels_ok := true
	for raw_key in EN_PAD_KEYS:
		var key := str(raw_key)
		if not en.has_key(key, "en") or not de.has_key(key, "de"):
			labels_ok = false
			_failures.append("i18n_missing_" + key)
			continue
		var en_text := str(en.t(key, {"action": "Build", "button": "LB"}))
		var de_text := str(de.t(key, {"action": "Bauen", "button": "LB"}))
		if en_text.is_empty() or de_text.is_empty() \
				or en_text.begins_with("!base.") or de_text.begins_with("!base."):
			labels_ok = false
			_failures.append("i18n_raw_" + key)
		if not bool(SAME_TEXT_OK.get(key, false)) and en_text == de_text:
			labels_ok = false
			_failures.append("i18n_de_" + key)
		# Pseudo-locale bound: 1.3x length + marker/pad must stay <= 120.
		if int(ceil(float(en_text.length()) * 1.3)) + 2 > 120:
			labels_ok = false
			_failures.append("i18n_pseudo_len_" + key)
	_check(labels_ok, "i18n.new_keys", "i18n")
	# Every pad action label in the settings/conflict catalog is localized.
	var catalog_labels_ok := true
	for action in InputBindings.PAD_ACTION_SET:
		var key := "base.ui.menu.settings.actions.pad_" + str(action)
		if not en.has_key(key, "en") or not de.has_key(key, "de"):
			catalog_labels_ok = false
			_failures.append("i18n_catalog_missing_" + str(action))
		elif str(en.t(key)) == str(de.t(key)):
			catalog_labels_ok = false
			_failures.append("i18n_catalog_same_" + str(action))
	_check(catalog_labels_ok, "i18n.catalog_labels", "i18n")
