## Player key bindings shared by the editor and the world cameras.
##
## Movement ships WASD (default), arrow keys, and a per-action `custom` scheme
## captured from the Settings row. The custom keys are stored alongside the
## scheme in the same file so a partial capture can never claim `custom`
## without all four distinct keys. Non-movement actions (build, rotate, delete,
## snap, the two camera presets, and the four D-021 time controls) are stored
## separately under `[actions]`, so an old `input_bindings.cfg` without that
## section still loads the defaults. The file is stored separately from
## `settings.cfg` so a reset of audio/display settings does not silently change
## movement. Like the settings
## file, bindings are per profile (`profile.gd`, docs/102): `default` keeps
## `user://input_bindings.cfg`, a named profile uses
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
## Movement is the original four-action set; `ACTION_SET` is the independent
## non-movement set added by the action rebind row. Keeping them apart means a
## movement scheme change never resets `[actions]` and vice versa.
## Rebindable D-021 time controls. Defaults stay Space / 1 / 2 / 4; the world
## reads the live `[actions]` map (never a hard-coded key table), and the pause
## controls reference resolves the same rows.
const TIME_ACTIONS := ["time_pause", "time_1x", "time_2x", "time_4x"]
const ACTION_SET := [
	"build", "rotate", "delete", "snap", "camera_preset_1", "camera_preset_2",
	"time_pause", "time_1x", "time_2x", "time_4x",
]
const REBIND_ACTIONS := [
	"forward", "back", "left", "right",
	"build", "rotate", "delete", "snap", "camera_preset_1", "camera_preset_2",
	"time_pause", "time_1x", "time_2x", "time_4x",
]
const SCHEME_KEYS := {
	"wasd": {"forward": KEY_W, "back": KEY_S, "left": KEY_A, "right": KEY_D},
	"arrows": {"forward": KEY_UP, "back": KEY_DOWN, "left": KEY_LEFT, "right": KEY_RIGHT},
}
## Defaults chosen to match the shipped hardcoded shortcuts:
##   build  Enter    (editor shape commit / world enter architect)
##   rotate R        (world blueprint rotation)
##   delete Delete   (world clear placements)
##   snap   G        (editor snap toggle; Shift+G stays the shipped chord)
## The camera presets have no in-game handler yet; F1/F2 are the intended
## slots and remain visible in the list so a player can move them now.
## Time controls default to the shipped Space pause and 1/2/4 rate keys.
const DEFAULT_ACTION_KEYS := {
	"build": KEY_ENTER,
	"rotate": KEY_R,
	"delete": KEY_DELETE,
	"snap": KEY_G,
	"camera_preset_1": KEY_F1,
	"camera_preset_2": KEY_F2,
	"time_pause": KEY_SPACE,
	"time_1x": KEY_1,
	"time_2x": KEY_2,
	"time_4x": KEY_4,
}

## Non-movement gamepad button bindings stored under `[pad_actions]` in the
## same per-profile `input_bindings.cfg`. Defaults preserve every shipped
## fixed pad mapping:
##   build/place A, rotate X, library Y, detail RB, guide R3,
##   time controls focus Back, save/pause Start.
## Every standard face/d-pad/shoulder/stick button is already owned by a fixed
## action, so `delete/bulldoze` defaults to previously unbound MISC5 and
## `snap` (editor-only) shares RB with world-only `detail` in a disjoint
## context. `ui_cancel` (B), D-pad navigation, L3 (photo mode), and Guide stay
## reserved/navigation buttons and are refused by capture.
const PAD_ACTION_SET := [
	"build", "rotate", "delete", "snap", "library",
	"detail", "guide", "time_focus", "save",
]
const PAD_ACTION_CONTEXTS := {
	"build": ["world", "editor"],
	"rotate": ["world"],
	"delete": ["world", "editor"],
	"snap": ["editor"],
	"library": ["world"],
	"detail": ["world"],
	"guide": ["world"],
	"time_focus": ["world"],
	"save": ["world"],
}
const DEFAULT_PAD_ACTION_BUTTONS := {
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
const RESERVED_PAD_BUTTONS := [
	JOY_BUTTON_B,
	JOY_BUTTON_GUIDE,
	JOY_BUTTON_LEFT_STICK,
	JOY_BUTTON_DPAD_UP,
	JOY_BUTTON_DPAD_DOWN,
	JOY_BUTTON_DPAD_LEFT,
	JOY_BUTTON_DPAD_RIGHT,
]

## Menu/navigation keys never become bindings: Escape cancels the capture,
## Enter/Tab are focus keys the settings overlay relies on, and F1-F12 belong
## to the debug/playtest harnesses.
const RESERVED_KEYS := [
	KEY_ESCAPE, KEY_ENTER, KEY_KP_ENTER, KEY_TAB,
	KEY_F1, KEY_F2, KEY_F3, KEY_F4, KEY_F5, KEY_F6,
	KEY_F7, KEY_F8, KEY_F9, KEY_F10, KEY_F11, KEY_F12,
]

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
## The key is reserved for menu/navigation or a debug harness.
const CAPTURE_RESERVED := 1
## The key is already bound to another action.
const CAPTURE_CONFLICT := 2
## Unknown action or a non-key code.
const CAPTURE_INVALID := 3

static var _scheme := DEFAULT_SCHEME
## Captured movement keys, `{}` until the first capture (or a loaded custom
## scheme). Non-movement keys always hold an effective value.
static var _custom_keys := {}
static var _action_keys := DEFAULT_ACTION_KEYS.duplicate()
static var _pad_actions := DEFAULT_PAD_ACTION_BUTTONS.duplicate()
static var _capture_action := ""
static var _capture_backup := {}
static var _pad_capture_action := ""
static var _pad_capture_backup := {}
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


## The action map is always complete; a hand-edited partial or duplicate file
## falls back to the defaults rather than leaving a row blank.
static func action_keys_valid() -> bool:
	var seen := {}
	for action in ACTION_SET:
		var key := int(_action_keys.get(action, 0))
		if key <= 0 or seen.has(key):
			return false
		seen[key] = true
	return true


static func is_move_action(action: String) -> bool:
	return ACTIONS.has(action)


static func is_rebind_action(action: String) -> bool:
	return REBIND_ACTIONS.has(action)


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


## Effective key for a non-movement action. Loads the file once on first use.
static func key_for_action(action: String) -> int:
	if not _loaded:
		load_bindings()
	return int(_action_keys.get(action, 0))


## `{action -> keycode}` copy of the live custom movement map (empty when
## unset).
static func custom_keys() -> Dictionary:
	return _custom_keys.duplicate()


## `{action -> keycode}` copy of the non-movement action map.
static func action_keys() -> Dictionary:
	if not _loaded:
		load_bindings()
	return _action_keys.duplicate()


static func default_action_key(action: String) -> int:
	return int(DEFAULT_ACTION_KEYS.get(action, 0))


## True for a parser-accepted pad button code. Button 0 (A) is valid, so this
## cannot use a > 0 check.
static func is_valid_pad_button(button: int) -> bool:
	return button >= 0 and button <= JOY_BUTTON_MAX


## The action map is complete; a hand-edited duplicate inside a shared
## context, an out-of-range code, or a reserved/navigation button falls back
## to the defaults rather than leaving a row dead or stealing B/D-pad.
static func pad_actions_valid() -> bool:
	for action in PAD_ACTION_SET:
		if not _pad_actions.has(action):
			return false
		var raw = _pad_actions[action]
		if typeof(raw) != TYPE_INT:
			return false
		var button := int(raw)
		if not is_valid_pad_button(button) or RESERVED_PAD_BUTTONS.has(button):
			return false
	for index in PAD_ACTION_SET.size():
		var first := str(PAD_ACTION_SET[index])
		for other_index in range(index + 1, PAD_ACTION_SET.size()):
			var second := str(PAD_ACTION_SET[other_index])
			if int(_pad_actions.get(first, -1)) != int(_pad_actions.get(second, -2)):
				continue
			if _pad_contexts_overlap(first, second):
				return false
	return true


static func _pad_contexts_overlap(first: String, second: String) -> bool:
	var a: Array = PAD_ACTION_CONTEXTS.get(first, [])
	var b: Array = PAD_ACTION_CONTEXTS.get(second, [])
	for context in a:
		if b.has(context):
			return true
	return false


static func pad_contexts(action: String) -> Array:
	return (PAD_ACTION_CONTEXTS.get(action, []) as Array).duplicate()


static func is_pad_action(action: String) -> bool:
	return PAD_ACTION_SET.has(action)


## Effective gamepad button for one pad action (0/A is valid). Loads the file
## once on first use.
static func pad_action_button(action: String) -> int:
	if not _loaded:
		load_bindings()
	if not PAD_ACTION_SET.has(action):
		return -1
	return int(_pad_actions.get(action, -1))


static func default_pad_action_button(action: String) -> int:
	return int(DEFAULT_PAD_ACTION_BUTTONS.get(action, -1))


static func default_pad_action_buttons() -> Dictionary:
	return DEFAULT_PAD_ACTION_BUTTONS.duplicate()


## `{action -> button}` copy of the live pad action map.
static func pad_action_buttons() -> Dictionary:
	if not _loaded:
		load_bindings()
	return _pad_actions.duplicate()


## Reverse lookup for a raw button in one runtime context. The same physical
## button may serve editor-only snap and world-only detail because those
## contexts never overlap. Button B/D-pad are never listed.
static func pad_action_for_button(button: int, context: String = "") -> String:
	if not _loaded:
		load_bindings()
	for action in PAD_ACTION_SET:
		if int(_pad_actions.get(action, -1)) != int(button):
			continue
		var contexts: Array = PAD_ACTION_CONTEXTS.get(action, [])
		if context.is_empty() or contexts.has(context):
			return str(action)
	return ""


## The other pad action already using `button` in an overlapping context, or
## `""`. Used by capture to refuse duplicates and name the owner.
static func pad_conflict_action(action: String, button: int) -> String:
	if not PAD_ACTION_SET.has(action):
		return ""
	for other in PAD_ACTION_SET:
		if other == action:
			continue
		if int(_pad_actions.get(other, -1)) == int(button) \
				and _pad_contexts_overlap(action, other):
			return str(other)
	return ""


## Human-readable glyph/name for a JoyButton code. Stable tokens shared by the
## Settings rows, controls overlay Pad column, and controls help.
static func pad_button_label(button: int) -> String:
	match int(button):
		JOY_BUTTON_A:
			return "A"
		JOY_BUTTON_B:
			return "B"
		JOY_BUTTON_X:
			return "X"
		JOY_BUTTON_Y:
			return "Y"
		JOY_BUTTON_BACK:
			return "Back"
		JOY_BUTTON_GUIDE:
			return "Guide"
		JOY_BUTTON_START:
			return "Start"
		JOY_BUTTON_LEFT_STICK:
			return "L3"
		JOY_BUTTON_RIGHT_STICK:
			return "R3"
		JOY_BUTTON_LEFT_SHOULDER:
			return "LB"
		JOY_BUTTON_RIGHT_SHOULDER:
			return "RB"
		JOY_BUTTON_DPAD_UP:
			return "D-pad Up"
		JOY_BUTTON_DPAD_DOWN:
			return "D-pad Down"
		JOY_BUTTON_DPAD_LEFT:
			return "D-pad Left"
		JOY_BUTTON_DPAD_RIGHT:
			return "D-pad Right"
		JOY_BUTTON_MISC1:
			return "MISC1"
		JOY_BUTTON_MISC2:
			return "MISC2"
		JOY_BUTTON_MISC3:
			return "MISC3"
		JOY_BUTTON_MISC4:
			return "MISC4"
		JOY_BUTTON_MISC5:
			return "MISC5"
		JOY_BUTTON_MISC6:
			return "MISC6"
		JOY_BUTTON_PADDLE1:
			return "Paddle 1"
		JOY_BUTTON_PADDLE2:
			return "Paddle 2"
		JOY_BUTTON_PADDLE3:
			return "Paddle 3"
		JOY_BUTTON_PADDLE4:
			return "Paddle 4"
		JOY_BUTTON_TOUCHPAD:
			return "Touchpad"
	return "Button %d" % int(button)


## Live key for a time control, or `0` for an unknown id. See `TIME_ACTIONS`.
## The time rows are ordinary rebindable `[actions]` entries now.
static func time_key(action: String) -> int:
	if not TIME_ACTIONS.has(action):
		return 0
	return key_for_action(action)


## Reverse lookup used by the world's key handler, so rebound time hotkeys and
## the pause reference resolve from the same live map.
static func time_action_for(keycode: int) -> String:
	if int(keycode) <= 0:
		return ""
	for action in TIME_ACTIONS:
		if key_for_action(action) == int(keycode):
			return str(action)
	return ""


static func set_scheme(raw) -> String:
	_scheme = sanitize_scheme(raw)
	_loaded = true
	return _scheme


## Point-in-time `{scheme, keys, actions}` copy used by Settings Cancel.
static func snapshot() -> Dictionary:
	if not _loaded:
		load_bindings()
	return {
		"scheme": _scheme,
		"keys": _custom_keys.duplicate(),
		"actions": _action_keys.duplicate(),
		"pad_actions": _pad_actions.duplicate(),
	}


static func restore(snapshot_value) -> String:
	if snapshot_value is Dictionary:
		var keys = snapshot_value.get("keys", {})
		_custom_keys = keys.duplicate() if keys is Dictionary else {}
		var actions = snapshot_value.get("actions", DEFAULT_ACTION_KEYS)
		_action_keys = actions.duplicate() if actions is Dictionary else DEFAULT_ACTION_KEYS.duplicate()
		if not action_keys_valid():
			_action_keys = DEFAULT_ACTION_KEYS.duplicate()
		var pad_actions = snapshot_value.get("pad_actions", DEFAULT_PAD_ACTION_BUTTONS)
		_pad_actions = pad_actions.duplicate() if pad_actions is Dictionary else DEFAULT_PAD_ACTION_BUTTONS.duplicate()
		if not pad_actions_valid():
			_pad_actions = DEFAULT_PAD_ACTION_BUTTONS.duplicate()
		_scheme = sanitize_scheme(snapshot_value.get("scheme", DEFAULT_SCHEME))
	_loaded = true
	_clear_capture()
	_clear_pad_capture()
	return _scheme


## Install a complete snapshot without the `restore` validity fallback.
##
## Keybind profiles (docs/102 B-32) may deliberately carry a key that another
## action already owns: import reports conflicts but never blocks them, and
## `restore` would silently replace such a map with the defaults. The caller
## validates the candidate first and verifies it through `snapshot()`; the
## `custom` scheme is still sanitized, because a half-filled movement map must
## never claim it.
static func install(snapshot_value) -> String:
	if snapshot_value is Dictionary:
		var keys = snapshot_value.get("keys", {})
		_custom_keys = keys.duplicate() if keys is Dictionary else {}
		var actions = snapshot_value.get("actions", DEFAULT_ACTION_KEYS)
		_action_keys = actions.duplicate() if actions is Dictionary else DEFAULT_ACTION_KEYS.duplicate()
		var pad_actions = snapshot_value.get("pad_actions", DEFAULT_PAD_ACTION_BUTTONS)
		_pad_actions = pad_actions.duplicate() if pad_actions is Dictionary else DEFAULT_PAD_ACTION_BUTTONS.duplicate()
		_scheme = sanitize_scheme(snapshot_value.get("scheme", DEFAULT_SCHEME))
	_loaded = true
	_clear_capture()
	_clear_pad_capture()
	return _scheme


## Enter capture for one action. Seeds the movement draft from the active
## scheme so conflict checks see all four movement keys, even before the first
## key; the non-movement draft is always complete.
static func begin_capture(action: String) -> bool:
	if not is_rebind_action(action):
		return false
	if not _loaded:
		load_bindings()
	if is_pad_capturing():
		cancel_pad_capture()
	# Keep the pre-capture snapshot across the forward/back/left/right
	# sequence so one Escape rolls the whole capture back.
	if not is_capturing():
		_capture_backup = snapshot()
	_capture_action = action
	if is_move_action(action) and not custom_keys_valid():
		var source: Dictionary = SCHEME_KEYS.get(_scheme, SCHEME_KEYS[DEFAULT_SCHEME])
		_custom_keys = source.duplicate()
	if not is_move_action(action) and not action_keys_valid():
		_action_keys = DEFAULT_ACTION_KEYS.duplicate()
	return true


static func is_capturing() -> bool:
	return not _capture_action.is_empty()


static func capture_action() -> String:
	return _capture_action


## Assign one captured key. Rejects reserved keys and keys already used by a
## different action; returns `CAPTURE_OK` on success. Movement keeps the
## original forward→back→left→right sequence; every other action completes
## its single-row capture immediately.
static func capture_key(action: String, keycode: int) -> int:
	if not is_rebind_action(action):
		return CAPTURE_INVALID
	var key := int(keycode)
	if key <= 0:
		return CAPTURE_INVALID
	if RESERVED_KEYS.has(key):
		return CAPTURE_RESERVED
	if is_move_action(action) and not custom_keys_valid():
		var source: Dictionary = SCHEME_KEYS.get(_scheme, SCHEME_KEYS[DEFAULT_SCHEME])
		_custom_keys = source.duplicate()
	if not is_move_action(action) and not action_keys_valid():
		_action_keys = DEFAULT_ACTION_KEYS.duplicate()
	for other in REBIND_ACTIONS:
		if other != action and _draft_key(other) == key:
			return CAPTURE_CONFLICT
	if is_move_action(action):
		_custom_keys[action] = key
		_scheme = CUSTOM_SCHEME
		_loaded = true
		# Capturing the last movement action completes the sequence: leave
		# capture mode but keep the captured keys (Cancel Settings still
		# restores its own snapshot).
		if action == ACTIONS[ACTIONS.size() - 1] and custom_keys_valid():
			_clear_capture()
	else:
		_action_keys[action] = key
		_loaded = true
		_clear_capture()
	return CAPTURE_OK


## Key the draft map currently holds for `action` (used for conflict checks).
## Movement falls back to the active scheme before the first capture, so a
## non-movement capture cannot silently shadow W/A/S/D or the arrow keys.
static func _draft_key(action: String) -> int:
	if is_move_action(action):
		if _custom_keys.has(action) and (_scheme == CUSTOM_SCHEME or is_capturing()):
			return int(_custom_keys.get(action, 0))
		var keys: Dictionary = SCHEME_KEYS.get(_scheme, SCHEME_KEYS[DEFAULT_SCHEME])
		return int(keys.get(action, 0))
	return int(_action_keys.get(action, 0))


## Enter capture for one gamepad button action. Seeds defaults if a partial
## draft was loaded, snapshots the whole binding state for Escape/B cancel,
## and leaves keyboard capture mode so only one capture is active.
static func begin_pad_capture(action: String) -> bool:
	if not PAD_ACTION_SET.has(action):
		return false
	if not _loaded:
		load_bindings()
	if is_capturing():
		cancel_capture()
	if not pad_actions_valid():
		_pad_actions = DEFAULT_PAD_ACTION_BUTTONS.duplicate()
	if not is_pad_capturing():
		_pad_capture_backup = snapshot()
	_pad_capture_action = action
	return true


static func is_pad_capturing() -> bool:
	return not _pad_capture_action.is_empty()


static func pad_capture_action() -> String:
	return _pad_capture_action


## Assign one captured gamepad button. Rejects invalid/non-button codes,
## reserved/navigation buttons, and duplicates inside a shared context;
## returns `CAPTURE_OK` on success and leaves the draft untouched on error.
static func capture_pad_button(action: String, button: int) -> int:
	if not PAD_ACTION_SET.has(action):
		return CAPTURE_INVALID
	var value := int(button)
	if not is_valid_pad_button(value):
		return CAPTURE_INVALID
	if RESERVED_PAD_BUTTONS.has(value):
		return CAPTURE_RESERVED
	if not _loaded:
		load_bindings()
	if not pad_actions_valid():
		_pad_actions = DEFAULT_PAD_ACTION_BUTTONS.duplicate()
	if not pad_conflict_action(action, value).is_empty():
		return CAPTURE_CONFLICT
	_pad_actions[action] = value
	_loaded = true
	_clear_pad_capture()
	return CAPTURE_OK


static func cancel_pad_capture() -> void:
	if not _pad_capture_action.is_empty() and not _pad_capture_backup.is_empty():
		var keys = _pad_capture_backup.get("keys", {})
		_custom_keys = keys.duplicate() if keys is Dictionary else {}
		var actions = _pad_capture_backup.get("actions", DEFAULT_ACTION_KEYS)
		_action_keys = actions.duplicate() if actions is Dictionary else DEFAULT_ACTION_KEYS.duplicate()
		if not action_keys_valid():
			_action_keys = DEFAULT_ACTION_KEYS.duplicate()
		var pad_actions = _pad_capture_backup.get("pad_actions", DEFAULT_PAD_ACTION_BUTTONS)
		_pad_actions = pad_actions.duplicate() if pad_actions is Dictionary else DEFAULT_PAD_ACTION_BUTTONS.duplicate()
		if not pad_actions_valid():
			_pad_actions = DEFAULT_PAD_ACTION_BUTTONS.duplicate()
		_scheme = sanitize_scheme(_pad_capture_backup.get("scheme", DEFAULT_SCHEME))
	_clear_pad_capture()


static func _clear_pad_capture() -> void:
	_pad_capture_action = ""
	_pad_capture_backup = {}


## Abandon the in-flight capture and roll the draft keys back to the state at
## `begin_capture` (the whole capture, not just the current action).
static func cancel_capture() -> void:
	if not _capture_action.is_empty() and not _capture_backup.is_empty():
		var keys = _capture_backup.get("keys", {})
		_custom_keys = keys.duplicate() if keys is Dictionary else {}
		var actions = _capture_backup.get("actions", DEFAULT_ACTION_KEYS)
		_action_keys = actions.duplicate() if actions is Dictionary else DEFAULT_ACTION_KEYS.duplicate()
		if not action_keys_valid():
			_action_keys = DEFAULT_ACTION_KEYS.duplicate()
		var pad_actions = _capture_backup.get("pad_actions", DEFAULT_PAD_ACTION_BUTTONS)
		_pad_actions = pad_actions.duplicate() if pad_actions is Dictionary else DEFAULT_PAD_ACTION_BUTTONS.duplicate()
		if not pad_actions_valid():
			_pad_actions = DEFAULT_PAD_ACTION_BUTTONS.duplicate()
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
	_action_keys = DEFAULT_ACTION_KEYS.duplicate()
	_pad_actions = DEFAULT_PAD_ACTION_BUTTONS.duplicate()
	_clear_capture()
	_clear_pad_capture()
	_loaded = true
	if path.is_empty() or not FileAccess.file_exists(path):
		return _scheme
	var config := ConfigFile.new()
	if config.load(path) == OK:
		for action in ACTIONS:
			var key := int(config.get_value("input", "key_" + action, 0))
			if key > 0:
				_custom_keys[action] = key
		for action in ACTION_SET:
			var key := int(config.get_value("actions", action, 0))
			if key > 0:
				_action_keys[action] = key
		if not action_keys_valid():
			_action_keys = DEFAULT_ACTION_KEYS.duplicate()
		_scheme = sanitize_scheme(config.get_value("input", "movement_scheme", DEFAULT_SCHEME))
		if config.has_section("pad_actions"):
			var pad_ok := true
			for section_key in config.get_section_keys("pad_actions"):
				var action_name := str(section_key)
				if not PAD_ACTION_SET.has(action_name):
					pad_ok = false
					break
				var raw = config.get_value("pad_actions", action_name, null)
				if typeof(raw) != TYPE_INT:
					pad_ok = false
					break
				_pad_actions[action_name] = int(raw)
			if pad_ok:
				# Missing keys in a partial section keep their defaults; the
				# whole map still has to pass the duplicate/reserved validator.
				if not pad_actions_valid():
					_pad_actions = DEFAULT_PAD_ACTION_BUTTONS.duplicate()
			else:
				_pad_actions = DEFAULT_PAD_ACTION_BUTTONS.duplicate()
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
	for action in ACTION_SET:
		config.set_value("actions", action, int(_action_keys.get(action, 0)))
	for action in PAD_ACTION_SET:
		config.set_value("pad_actions", action, int(_pad_actions.get(action, 0)))
	return config.save(path)


## Restore only the non-movement action keys; movement keeps its scheme.
static func reset_actions() -> void:
	_action_keys = DEFAULT_ACTION_KEYS.duplicate()
	_clear_capture()
	_loaded = true


## Restore only the gamepad button actions; keyboard and movement keep theirs.
static func reset_pad_actions() -> void:
	_pad_actions = DEFAULT_PAD_ACTION_BUTTONS.duplicate()
	_clear_pad_capture()
	_loaded = true


## Restore one action to its shipped default (docs/102 conflict reset). A
## movement action takes the WASD default and stays a custom scheme unless the
## four keys now match WASD exactly, in which case the scheme collapses back to
## `wasd`. Returns the resulting key, or `0` for an unknown action.
static func reset_action(action: String) -> int:
	if str(action).begins_with("pad_"):
		var pad_action := str(action).trim_prefix("pad_")
		if not PAD_ACTION_SET.has(pad_action):
			return 0
		_pad_actions[pad_action] = int(DEFAULT_PAD_ACTION_BUTTONS.get(pad_action, 0))
		_clear_pad_capture()
		_loaded = true
		return int(_pad_actions[pad_action])
	if not is_rebind_action(action):
		return 0
	if not _loaded:
		load_bindings()
	_clear_capture()
	if is_move_action(action):
		var keys: Dictionary = SCHEME_KEYS[DEFAULT_SCHEME]
		_custom_keys[action] = int(keys.get(action, 0))
		var same := true
		for other in ACTIONS:
			if int(_custom_keys.get(other, 0)) != int(keys.get(other, 0)):
				same = false
		_scheme = DEFAULT_SCHEME if same else CUSTOM_SCHEME
		return int(keys.get(action, 0))
	_action_keys[action] = int(DEFAULT_ACTION_KEYS.get(action, 0))
	return int(_action_keys[action])


static func reset_defaults() -> String:
	_scheme = DEFAULT_SCHEME
	_custom_keys = {}
	_action_keys = DEFAULT_ACTION_KEYS.duplicate()
	_pad_actions = DEFAULT_PAD_ACTION_BUTTONS.duplicate()
	_clear_capture()
	_clear_pad_capture()
	_loaded = true
	return _scheme
