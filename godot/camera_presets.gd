extends RefCounted

## Four savable Mayor-camera views per save slot (docs/102, docs/100 F-4k).
##
## A view is the orbit state the Mayor camera already owns: the focus point,
## yaw, pitch, and distance. The store writes it to the world's own
## `world_settings.cfg` beside the save slots, under one section per slot:
##
##     [camera_presets]
##     slot_1_view_1="169,41,125,0,55,90"
##
## Values are plain decimal strings so an old or hand-edited file can never
## crash a load: a malformed entry decodes to an empty view and recall of that
## slot is a no-op. Files are read on every recall, so a preset stored in one
## process is visible to the next one without a cache or a restart.
##
## Keyboard and gamepad are named actions, not raw key checks, so a future
## rebinding surface (#883) can replace the events without touching the world:
##
##     camera_view_store_1..4   Ctrl+1..4
##     camera_view_recall_1..4  Shift+1..4
##
## The pad chord is shoulder + D-pad: hold LB and a D-pad direction to store,
## hold RB and a direction to recall. Godot's InputMap cannot express a chord,
## so the D-pad button is registered on the same actions for discoverability
## and the world combines it with the live shoulder state. A plain D-pad press
## therefore still belongs to the existing build-ghost movement.

const SLOT_COUNT := 4
## Same directory as the save slots, so a copy of the world directory carries
## its camera views with it.
const SETTINGS_FILE := "world_settings.cfg"
const SECTION := "camera_presets"
## Recall eases for ~250 ms. `UiMotion.camera_duration` clamps and collapses
## this to zero when Reduced motion is on.
const EASE_SECONDS := 0.25

const STORE_ACTIONS := [
	"camera_view_store_1",
	"camera_view_store_2",
	"camera_view_store_3",
	"camera_view_store_4",
]
const RECALL_ACTIONS := [
	"camera_view_recall_1",
	"camera_view_recall_2",
	"camera_view_recall_3",
	"camera_view_recall_4",
]
const PAD_BUTTONS := [
	JOY_BUTTON_DPAD_UP,
	JOY_BUTTON_DPAD_DOWN,
	JOY_BUTTON_DPAD_LEFT,
	JOY_BUTTON_DPAD_RIGHT,
]
## Hold to store; hold to recall. The two shoulders keep the four directions
## free for the existing ghost movement when neither is held.
const STORE_MODIFIER := JOY_BUTTON_LEFT_SHOULDER
const RECALL_MODIFIER := JOY_BUTTON_RIGHT_SHOULDER

## Bounds used only to reject absurd hand-edited values. The camera's own
## `refresh()` still owns the real pitch/distance clamp.
const MAX_DISTANCE_M := 100000.0
const MIN_DISTANCE_M := 0.01
const MAX_ABS_COORD := 10000000.0


static func settings_path(world_root: String) -> String:
	return world_root.path_join(SETTINGS_FILE)


static func _key(slot: int, index: int) -> String:
	return "slot_%d_view_%d" % [slot, index + 1]


## Register the eight named actions once per process. An existing action (from
## a project override or a prior call) is kept and only missing events are
## added, so this is safe from every scene entry point.
static func ensure_actions() -> void:
	for index in SLOT_COUNT:
		_ensure_action(
			str(STORE_ACTIONS[index]), KEY_1 + index, true, false, int(PAD_BUTTONS[index])
		)
		_ensure_action(
			str(RECALL_ACTIONS[index]), KEY_1 + index, false, true, int(PAD_BUTTONS[index])
		)


static func _ensure_action(action: String, keycode: int, ctrl: bool, shift: bool, button: int) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	if not _has_key_event(action, keycode, ctrl, shift):
		var event := InputEventKey.new()
		event.physical_keycode = keycode
		event.ctrl_pressed = ctrl
		event.shift_pressed = shift
		InputMap.action_add_event(action, event)
	if not _has_joy_event(action, button):
		var joy := InputEventJoypadButton.new()
		joy.button_index = button
		InputMap.action_add_event(action, joy)


static func _has_key_event(action: String, keycode: int, ctrl: bool, shift: bool) -> bool:
	for event in InputMap.action_get_events(action):
		if event is InputEventKey:
			var key := event as InputEventKey
			if key.physical_keycode == keycode \
				and key.ctrl_pressed == ctrl and key.shift_pressed == shift:
				return true
	return false


static func _has_joy_event(action: String, button: int) -> bool:
	for event in InputMap.action_get_events(action):
		if event is InputEventJoypadButton and event.button_index == button:
			return true
	return false


## 0-based view index for a D-pad button, or `-1` for anything else.
static func pad_index(button: int) -> int:
	return PAD_BUTTONS.find(int(button))


## `[empty, ...]` with four entries. Missing or malformed entries stay empty.
static func load_all(world_root: String, slot: int) -> Array:
	var views: Array = []
	for index in SLOT_COUNT:
		views.append({})
	var path := settings_path(world_root)
	if path.is_empty() or not FileAccess.file_exists(path):
		return views
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return views
	for index in SLOT_COUNT:
		var view := decode(str(config.get_value(SECTION, _key(slot, index), "")))
		if not view.is_empty():
			views[index] = view
	return views


## Persist one view. Returns false when the directory/file cannot be written;
## a failed write leaves the previous preset on disk untouched.
static func store(world_root: String, slot: int, index: int, view: Dictionary) -> bool:
	if index < 0 or index >= SLOT_COUNT:
		return false
	var encoded := encode(view)
	if encoded.is_empty():
		return false
	var path := settings_path(world_root)
	if path.is_empty():
		return false
	var dir := path.get_base_dir()
	if not dir.is_empty():
		DirAccess.make_dir_recursive_absolute(dir)
	var config := ConfigFile.new()
	if FileAccess.file_exists(path):
		config.load(path)
	config.set_value(SECTION, _key(slot, index), encoded)
	return config.save(path) == OK


## Remove one preset. An absent key is a success: callers use this in smokes
## and a future "clear view" action without needing a pre-check.
static func clear(world_root: String, slot: int, index: int) -> bool:
	if index < 0 or index >= SLOT_COUNT:
		return false
	var path := settings_path(world_root)
	if path.is_empty() or not FileAccess.file_exists(path):
		return true
	var config := ConfigFile.new()
	if config.load(path) != OK:
		return false
	config.erase_section_key(SECTION, _key(slot, index))
	return config.save(path) == OK


## Stable decimal form consumed by `decode`.
static func encode(view: Dictionary) -> String:
	if view.is_empty():
		return ""
	var target: Vector3 = view.get("target", Vector3.ZERO)
	var yaw := float(view.get("yaw", 0.0))
	var pitch := float(view.get("pitch", 0.0))
	var distance := float(view.get("distance", 0.0))
	var values := [target.x, target.y, target.z, yaw, pitch, distance]
	for value in values:
		if not is_finite(float(value)):
			return ""
	var parts := PackedStringArray()
	for value in values:
		parts.append(String.num(float(value), 4))
	return ",".join(parts)


## Decode a stored string into a view, or `{}` when it is malformed or out of
## the modest sanity bounds. No camera state is touched here.
static func decode(text: String) -> Dictionary:
	var trimmed := text.strip_edges()
	if trimmed.is_empty():
		return {}
	var parts := trimmed.split(",")
	if parts.size() != 6:
		return {}
	var values: Array[float] = []
	for part in parts:
		var value := part.strip_edges()
		if not value.is_valid_float():
			return {}
		var number := float(value)
		if not is_finite(number):
			return {}
		values.append(number)
	if absf(values[0]) > MAX_ABS_COORD or absf(values[1]) > MAX_ABS_COORD \
		or absf(values[2]) > MAX_ABS_COORD:
		return {}
	if absf(values[3]) > 100000.0 or absf(values[4]) > 100000.0:
		return {}
	if values[5] < MIN_DISTANCE_M or values[5] > MAX_DISTANCE_M:
		return {}
	return {
		"target": Vector3(values[0], values[1], values[2]),
		"yaw": values[3],
		"pitch": values[4],
		"distance": values[5],
	}
