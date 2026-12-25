extends Camera3D

const InputBindings = preload("res://input_bindings.gd")

## First-person fly camera for the voxel editor shell.
##
## The editor owns mouse capture and editing; this node only turns relative
## mouse motion into yaw/pitch and moves on WASD + Space/Ctrl. Horizontal
## movement uses the yaw-only basis so looking down does not slow the walk,
## and diagonal input is normalized so strafing is not faster than walking
## forward.
##
## Pitch is clamped just short of vertical to avoid a degenerate look basis.
## Movement is free flight: there is no gravity or collision yet.
##
## Mouse look goes through `CameraLook`, so the persisted Settings sensitivity
## (0.25x..3.0x) and Invert Y apply to the editor too. The values are loaded
## once in `_ready`; `look_delta` reads them live, so a Settings save changes
## the feel without reloading the scene. No display call is made here.

const CameraLook = preload("res://camera_look.gd")
const MenuSettings = preload("res://menu_settings.gd")
const UiFocus = preload("res://ui_focus.gd")

## The volume is only 16 m across; 6 m/s crossed it in under three seconds.
@export var move_speed_mps := 2.0
const BOOST_MULTIPLIER := 3.0
const PITCH_LIMIT := 1.5533  # 89 degrees

var _yaw := 0.0
var _pitch := 0.0

func _ready() -> void:
	# A scene opened directly never passes through the menu's settings load.
	MenuSettings.ensure_camera_look_loaded()
	sync_look_from_rotation()

## Read the node's current rotation into the internal yaw/pitch pair.
##
## Call this after `look_at` so the first mouse motion continues from the
## authored view instead of snapping back to zero.
func sync_look_from_rotation() -> void:
	_yaw = rotation.y
	_pitch = clampf(rotation.x, -PITCH_LIMIT, PITCH_LIMIT)

## Radians for relative mouse motion, from the persisted sensitivity and
## Invert Y. Public so the headless smoke can assert the mapping headlessly.
func look_delta(relative: Vector2) -> Vector2:
	return CameraLook.look_delta(relative)

## Apply one look sample: yaw wraps, pitch clamps, rotation is rebuilt from
## the pair. Kept separate from `_unhandled_input` so input plumbing and the
## math can be tested independently.
func apply_look(relative: Vector2) -> void:
	var delta := look_delta(relative)
	_yaw = wrapf(_yaw + delta.x, -PI, PI)
	_pitch = clampf(_pitch + delta.y, -PITCH_LIMIT, PITCH_LIMIT)
	rotation = Vector3(_pitch, _yaw, 0.0)

func _unhandled_input(event: InputEvent) -> void:
	if not current:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		apply_look(event.relative)

func _process(delta: float) -> void:
	if not current or Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return
	if UiFocus.has_text_input_focus(self):
		return

	var forward := Vector3(-sin(_yaw), 0.0, -cos(_yaw))
	var right := Vector3(cos(_yaw), 0.0, -sin(_yaw))
	var direction := Vector3.ZERO
	if Input.is_physical_key_pressed(InputBindings.key_for("forward")):
		direction += forward
	if Input.is_physical_key_pressed(InputBindings.key_for("back")):
		direction -= forward
	if Input.is_physical_key_pressed(InputBindings.key_for("right")):
		direction += right
	if Input.is_physical_key_pressed(InputBindings.key_for("left")):
		direction -= right
	if Input.is_physical_key_pressed(KEY_SPACE):
		direction += Vector3.UP
	if Input.is_physical_key_pressed(KEY_CTRL):
		direction -= Vector3.UP

	if direction == Vector3.ZERO:
		return
	var speed := move_speed_mps
	if Input.is_physical_key_pressed(KEY_SHIFT):
		speed *= BOOST_MULTIPLIER
	# A synchronous remesh can stall one frame; clamp the step so the camera
	# does not teleport when the next frame arrives.
	global_position += direction.normalized() * speed * minf(delta, 0.1)
