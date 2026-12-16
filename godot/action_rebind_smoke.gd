extends SceneTree

## Headless contract for non-movement action rebinding (docs/101, docs/102).
##
## Asserts the ten rebindable actions (including the four D-021 time controls)
## default, capture, conflict/reserved reject,
## Escape-cancel rollback, save/reload persistence, Reset, old-file fallback,
## and that the editor's key lookup reads the same captured map.
##
## Run it with:
##   godot --headless --path godot --script res://action_rebind_smoke.gd

const InputBindings = preload("res://input_bindings.gd")

const TEST_PATH := "user://action_rebind_smoke.cfg"
const LEGACY_PATH := "user://action_rebind_legacy_smoke.cfg"
## Non-reserved, distinct from the WASD defaults and from each other.
const CAPTURED := {
	"build": KEY_B,
	"rotate": KEY_T,
	"delete": KEY_Y,
	"snap": KEY_H,
	"camera_preset_1": KEY_N,
	"camera_preset_2": KEY_M,
	"time_pause": KEY_5,
	"time_1x": KEY_6,
	"time_2x": KEY_7,
	"time_4x": KEY_8,
}


func _init() -> void:
	var status := "ok"
	var checks := 0
	_remove(TEST_PATH)
	_remove(LEGACY_PATH)

	# 1. A missing file loads the six defaults without an error.
	checks += 1
	if InputBindings.load_bindings(TEST_PATH) != InputBindings.DEFAULT_SCHEME:
		status = "defaults_scheme"
	for action in InputBindings.ACTION_SET:
		checks += 1
		if InputBindings.key_for_action(action) != InputBindings.default_action_key(action):
			status = "defaults_" + action

	# 2. Every action captures its own key and leaves capture mode.
	for action in InputBindings.ACTION_SET:
		checks += 1
		if not InputBindings.begin_capture(action):
			status = "begin_" + action
			continue
		if not InputBindings.is_capturing() \
				or InputBindings.capture_action() != action:
			status = "capture_state_" + action
		checks += 1
		if InputBindings.capture_key(action, int(CAPTURED[action])) \
				!= InputBindings.CAPTURE_OK:
			status = "capture_" + action
		if InputBindings.is_capturing():
			status = "capture_stuck_" + action
		checks += 1
		if InputBindings.key_for_action(action) != int(CAPTURED[action]):
			status = "lookup_" + action

	# 3. A duplicate is rejected and does not overwrite the target.
	checks += 1
	InputBindings.begin_capture("build")
	if InputBindings.capture_key("build", int(CAPTURED["rotate"])) \
			!= InputBindings.CAPTURE_CONFLICT:
		status = "conflict"
	checks += 1
	if InputBindings.key_for_action("build") != int(CAPTURED["build"]):
		status = "conflict_kept"
	InputBindings.cancel_capture()

	# 3b. Capturing a movement key is rejected even before movement is custom.
	checks += 1
	InputBindings.begin_capture("time_pause")
	if InputBindings.capture_key("time_pause", KEY_W) != InputBindings.CAPTURE_CONFLICT:
		status = "movement_conflict"
	checks += 1
	if InputBindings.key_for_action("time_pause") != int(CAPTURED["time_pause"]):
		status = "movement_conflict_kept"
	InputBindings.cancel_capture()

	# 4. Reserved menu and debug-harness keys are rejected.
	for key in [KEY_ESCAPE, KEY_TAB, KEY_F5, KEY_F12]:
		checks += 1
		InputBindings.begin_capture("snap")
		if InputBindings.capture_key("snap", key) != InputBindings.CAPTURE_RESERVED:
			status = "reserved_%d" % key
		InputBindings.cancel_capture()

	# 5. A file without the new keys loads movement and action defaults.
	var legacy := ConfigFile.new()
	legacy.set_value("input", "movement_scheme", "arrows")
	legacy.set_value("input", "key_forward", KEY_UP)
	legacy.set_value("input", "key_back", KEY_DOWN)
	legacy.set_value("input", "key_left", KEY_LEFT)
	legacy.set_value("input", "key_right", KEY_RIGHT)
	checks += 1
	if legacy.save(LEGACY_PATH) != OK:
		status = "legacy_save"
	checks += 1
	if InputBindings.load_bindings(LEGACY_PATH) != "arrows" \
			or InputBindings.key_for("forward") != KEY_UP:
		status = "legacy_movement"
	for action in InputBindings.ACTION_SET:
		checks += 1
		if InputBindings.key_for_action(action) != InputBindings.default_action_key(action):
			status = "legacy_" + action

	# 6. Re-capture, save, and reload: each action persists, and the movement
	# scheme keys keep their existing names and values.
	for action in InputBindings.ACTION_SET:
		InputBindings.begin_capture(action)
		InputBindings.capture_key(action, int(CAPTURED[action]))
	checks += 1
	if InputBindings.save_bindings(TEST_PATH) != OK:
		status = "save"
	checks += 1
	if InputBindings.load_bindings(TEST_PATH) != "arrows":
		status = "reload_scheme"
	for action in InputBindings.ACTION_SET:
		checks += 1
		if InputBindings.key_for_action(action) != int(CAPTURED[action]):
			status = "persist_" + action
	checks += 1
	var saved := ConfigFile.new()
	if saved.load(TEST_PATH) != OK \
			or str(saved.get_value("input", "movement_scheme", "")) != "arrows" \
			or int(saved.get_value("input", "key_forward", 0)) != KEY_UP:
		status = "legacy_keys"

	# 7. Escape/cancel called while a row is capturing restores the previous
	# key instead of leaving a half-started draft behind.
	var before_cancel := InputBindings.key_for_action("build")
	InputBindings.begin_capture("build")
	InputBindings.cancel_capture()
	checks += 1
	if InputBindings.key_for_action("build") != before_cancel:
		status = "cancel_restore"
	checks += 1
	if InputBindings.is_capturing():
		status = "cancel_state"

	# 8. Reset restores every default without touching the movement scheme.
	checks += 1
	if InputBindings.scheme() != "arrows":
		status = "movement_before_reset"
	InputBindings.reset_actions()
	for action in InputBindings.ACTION_SET:
		checks += 1
		if InputBindings.key_for_action(action) != InputBindings.default_action_key(action):
			status = "reset_" + action

	# 9. The editor's public lookup reads the same captured map.
	InputBindings.begin_capture("build")
	InputBindings.capture_key("build", KEY_B)
	var editor_script = load("res://editor.gd")
	checks += 1
	if editor_script == null or int(editor_script.bound_key("build")) != KEY_B:
		status = "editor_lookup"

	_remove(TEST_PATH)
	_remove(LEGACY_PATH)
	InputBindings.reset_defaults()
	if status != "ok":
		print("ACTION_REBIND status=error checks=%d problem=%s" % [checks, status])
		quit(1)
		return
	print((
		"ACTION_REBIND status=ok checks=%d actions=10 captured=1 conflict=1 "
		+ "cancel=1 persist=1 reset=1"
	) % checks)
	quit(0)


func _remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
