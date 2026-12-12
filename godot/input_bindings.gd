## Movement-key schemes shared by the editor and the world cameras.
##
## Ships WASD (default), arrow keys, and a per-action `custom` scheme captured
## from the Settings row. The custom keys are stored alongside the scheme in
## the same file so a partial capture can never claim `custom` without all
## four distinct keys. The file is stored separately from `settings.cfg` so a
## reset of audio/display settings does not silently change movement. Like the
## settings file, bindings are per profile (`profile.gd`, docs/102): `default`
## keeps `user://input_bindings.cfg`, a named profile uses
## `user://profiles/<id>/input_bindings.cfg`, and the profiles directory is
## created on the first save.
extends RefCounted

const PATH := "user://input_bindings.cfg"
## Sentinel for "resolve the live profile's path"; never written to disk.
const ACTIVE_PATH := "@active"
const Profile = preload("res://profile.gd")
const SCHEMES := ["wasd", "arrows", "custom"]
const DEFAULT_SCHEME := "wasd"
const CUSTOM_SCHEME := "custom"
const ACTIONS := ["forward", "back", "left", "right"]
const SCHEME_KEYS := {
	"wasd": {"forward": KEY_W, "back": KEY_S, "left": KEY_A, "right": KEY_D},
	"arrows": {"forward": KEY_UP, "back": KEY_DOWN, "left": KEY_LEFT, "right": KEY_RIGHT},
}
## Menu/navigation keys never become movement keys: Escape cancels the capture
## and Enter/Tab are focus keys the settings overlay relies on.
const RESERVED_KEYS := [KEY_ESCAPE, KEY_ENTER, KEY_KP_ENTER, KEY_TAB]

## Godot 4.7 ships the D-pad and left stick on the built-in `ui_*` actions but
## leaves Accept/Cancel keyboard-only. A gamepad player cannot leave the main
## menu without them, so add the two standard face buttons once per process.
## The helper is idempotent: a project override or a repeated call never adds a
## duplicate event, and no custom action is invented.
const GAMEPAD_DEFAULTS := {
	"ui_accept": [JOY_BUTTON_A],
	"ui_cancel": [JOY_BUTTON_B],
}

## `capture_key` result codes. `CAPTURE_OK` mirrors the Godot `OK` value.
const CAPTURE_OK := 0
## The key is reserved for menu/navigation.
const CAPTURE_RESERVED := 1
## The key is already bound to another of the four movement actions.
const CAPTURE_CONFLICT := 2
## Unknown action or a non-key code.
const CAPTURE_INVALID := 3

static var _scheme := DEFAULT_SCHEME
## Captured keys, `{}` until the first capture (or a loaded custom scheme).
static var _custom_keys := {}
static var _capture_action := ""
static var _capture_backup := {}
static var _loaded := false


## Add the standard Accept/Cancel face buttons to the built-in actions missing
## them. Safe to call from every scene: an existing event (project override or
## a previous call) is left untouched.
static func ensure_gamepad_bindings() -> void:
	for action in GAMEPAD_DEFAULTS:
		if not InputMap.has_action(action):
			continue
		for raw_button in GAMEPAD_DEFAULTS[action]:
			var button := int(raw_button)
			if _has_joy_button(action, button):
				continue
			var event := InputEventJoypadButton.new()
			event.button_index = button
			InputMap.action_add_event(action, event)


static func _has_joy_button(action: String, button: int) -> bool:
	for event in InputMap.action_get_events(action):
		if event is InputEventJoypadButton and event.button_index == button:
			return true
	return false


## `custom` is only a real scheme when all four keys are present and distinct;
## otherwise the value falls back to WASD.
static func sanitize_scheme(raw) -> String:
	var value := str(raw).to_lower()
	if not SCHEMES.has(value):
		return DEFAULT_SCHEME
	if value == CUSTOM_SCHEME and not custom_keys_valid():
		return DEFAULT_SCHEME
	return value


static func custom_keys_valid() -> bool:
	var seen := {}
	for action in ACTIONS:
		var key := int(_custom_keys.get(action, 0))
		if key <= 0 or seen.has(key):
			return false
		seen[key] = true
	return true


## Current scheme, loading the file once on first use.
static func scheme() -> String:
	if not _loaded:
		load_bindings()
	return _scheme


static func key_for(action: String) -> int:
	if scheme() == CUSTOM_SCHEME:
		return int(_custom_keys.get(action, 0))
	var keys: Dictionary = SCHEME_KEYS[_scheme]
	return int(keys.get(action, 0))


## `{action -> keycode}` copy of the live custom map (empty when unset).
static func custom_keys() -> Dictionary:
	return _custom_keys.duplicate()


static func set_scheme(raw) -> String:
	_scheme = sanitize_scheme(raw)
	_loaded = true
	return _scheme


## Point-in-time `{scheme, keys}` copy used by Settings Cancel.
static func snapshot() -> Dictionary:
	if not _loaded:
		load_bindings()
	return {"scheme": _scheme, "keys": _custom_keys.duplicate()}


static func restore(snapshot_value) -> String:
	if snapshot_value is Dictionary:
		var keys = snapshot_value.get("keys", {})
		_custom_keys = keys.duplicate() if keys is Dictionary else {}
		_scheme = sanitize_scheme(snapshot_value.get("scheme", DEFAULT_SCHEME))
	_loaded = true
	_clear_capture()
	return _scheme


## Enter capture for one action. Seeds the draft map from the active scheme so
## conflict checks see all four movement keys, even before the first key.
static func begin_capture(action: String) -> bool:
	if not ACTIONS.has(action):
		return false
	if not _loaded:
		load_bindings()
	# Keep the pre-capture snapshot across the forward/back/left/right
	# sequence so one Escape rolls the whole capture back.
	if not is_capturing():
		_capture_backup = snapshot()
	_capture_action = action
	if not custom_keys_valid():
		var source: Dictionary = SCHEME_KEYS.get(_scheme, SCHEME_KEYS[DEFAULT_SCHEME])
		_custom_keys = source.duplicate()
	return true


static func is_capturing() -> bool:
	return not _capture_action.is_empty()


static func capture_action() -> String:
	return _capture_action


## Assign one captured key. Rejects reserved keys and keys already used by a
## different movement action; returns `CAPTURE_OK` on success.
static func capture_key(action: String, keycode: int) -> int:
	if not ACTIONS.has(action):
		return CAPTURE_INVALID
	var key := int(keycode)
	if key <= 0:
		return CAPTURE_INVALID
	if RESERVED_KEYS.has(key):
		return CAPTURE_RESERVED
	if not custom_keys_valid():
		var source: Dictionary = SCHEME_KEYS.get(_scheme, SCHEME_KEYS[DEFAULT_SCHEME])
		_custom_keys = source.duplicate()
	for other in ACTIONS:
		if other != action and int(_custom_keys.get(other, 0)) == key:
			return CAPTURE_CONFLICT
	_custom_keys[action] = key
	_scheme = CUSTOM_SCHEME
	_loaded = true
	# Capturing the last action completes the sequence: leave capture mode but
	# keep the captured keys (Cancel Settings still restores its own snapshot).
	if action == ACTIONS[ACTIONS.size() - 1] and custom_keys_valid():
		_clear_capture()
	return CAPTURE_OK


## Abandon the in-flight capture and roll the draft keys back to the state at
## `begin_capture` (the whole capture, not just the current action).
static func cancel_capture() -> void:
	if not _capture_action.is_empty() and not _capture_backup.is_empty():
		var keys = _capture_backup.get("keys", {})
		_custom_keys = keys.duplicate() if keys is Dictionary else {}
		_scheme = sanitize_scheme(_capture_backup.get("scheme", DEFAULT_SCHEME))
	_clear_capture()


static func _clear_capture() -> void:
	_capture_action = ""
	_capture_backup = {}


static func load_bindings(path: String = ACTIVE_PATH) -> String:
	if path == ACTIVE_PATH:
		path = Profile.input_bindings_path()
	_scheme = DEFAULT_SCHEME
	_custom_keys = {}
	_clear_capture()
	_loaded = true
	if path.is_empty() or not FileAccess.file_exists(path):
		return _scheme
	var config := ConfigFile.new()
	if config.load(path) == OK:
		for action in ACTIONS:
			var key := int(config.get_value("input", "key_" + action, 0))
			if key > 0:
				_custom_keys[action] = key
		_scheme = sanitize_scheme(config.get_value("input", "movement_scheme", DEFAULT_SCHEME))
	return _scheme


static func save_bindings(path: String = ACTIVE_PATH) -> Error:
	if path == ACTIVE_PATH:
		path = Profile.input_bindings_path()
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	var dir := path.get_base_dir()
	if not dir.is_empty():
		var dir_error := DirAccess.make_dir_recursive_absolute(dir)
		if dir_error != OK and dir_error != ERR_ALREADY_EXISTS:
			return dir_error
	var config := ConfigFile.new()
	config.set_value("input", "movement_scheme", _scheme)
	for action in ACTIONS:
		config.set_value("input", "key_" + action, int(_custom_keys.get(action, 0)))
	return config.save(path)


static func reset_defaults() -> String:
	_scheme = DEFAULT_SCHEME
	_custom_keys = {}
	_clear_capture()
	_loaded = true
	return _scheme
