extends Camera3D

const InputBindings = preload("res://input_bindings.gd")
const MenuSettings = preload("res://menu_settings.gd")

## RTS-style Mayor Mode camera.
##
## The camera orbits a terrain target: WASD pans the target, Q/E rotates the
## view, the mouse wheel zooms, and Shift boosts pan. The scene keeps the
## target's Y on the sampled terrain. There is no collision or edge clamp yet.

@export var move_speed_mps := 80.0
@export var boost_multiplier := 3.0
@export var zoom_step := 1.12
@export var min_distance_m := 10.0
@export var max_distance_m := 420.0
@export var min_pitch_deg := 20.0
@export var max_pitch_deg := 82.0

var target := Vector3.ZERO
var yaw_deg := 0.0
var pitch_deg := 55.0
var distance := 80.0
## Live recall tween. A second recall cancels it before starting, so two saved
## views can never fight over the same camera pose.
var _view_tween: Tween
## When true, scene-driven moves (the campaign intro, settlement follow) snap
## to their final pose instead of interpolating. The persisted Accessibility
## setting is loaded once in `_ready`; `set_reduced_motion` lets the owning
## scene opt in without touching the file.
var reduced_motion := false

func _ready() -> void:
	if not reduced_motion:
		reduced_motion = MenuSettings.ensure_reduced_motion_loaded()
	refresh()

func set_reduced_motion(enabled: bool) -> void:
	reduced_motion = enabled

func focus(point: Vector3, new_distance: float = -1.0) -> void:
	target = point
	if new_distance > 0.0:
		distance = clampf(new_distance, min_distance_m, max_distance_m)
	refresh()


## Snapshot the complete orbit pose as a plain dictionary. `CameraPresets`
## handles encoding and persistence; this method owns no file access.
func capture_view() -> Dictionary:
	return {
		"target": target,
		"yaw": yaw_deg,
		"pitch": pitch_deg,
		"distance": distance,
	}


## Apply a view in one step. `refresh()` still clamps pitch/distance, so a
## hand-edited preset can never put the camera outside its existing bounds.
func apply_view(view: Dictionary) -> bool:
	if view.is_empty():
		return false
	var new_target: Vector3 = view.get("target", target)
	target = new_target
	yaw_deg = float(view.get("yaw", yaw_deg))
	pitch_deg = float(view.get("pitch", pitch_deg))
	distance = float(view.get("distance", distance))
	refresh()
	return true


## Ease from the current pose to a stored view. A non-positive span applies the
## final pose in this frame and returns null (Reduced motion). Otherwise the
## tween writes an interpolated pose every frame and snaps the exact target on
## completion, so the camera never jumps mid-frame and never stops at a
## floating-point approximation. Yaw takes the shorter way around the circle.
func ease_to_view(view: Dictionary, seconds: float) -> Tween:
	cancel_view_ease()
	if view.is_empty():
		return null
	if not is_finite(seconds) or seconds <= 0.0:
		apply_view(view)
		return null
	var from := capture_view()
	var to := view.duplicate()
	var span := seconds
	_view_tween = create_tween()
	_view_tween.set_trans(Tween.TRANS_SINE)
	_view_tween.set_ease(Tween.EASE_IN_OUT)
	# Camera recall keeps running through the pause overlay, matching UiMotion.
	_view_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_view_tween.tween_method(_apply_view_step.bind(from, to), 0.0, 1.0, span)
	_view_tween.finished.connect(_finish_view_ease.bind(to), CONNECT_ONE_SHOT)
	return _view_tween


## Stop a live recall without moving the camera further. The next recall starts
## from wherever the previous one left the pose.
func cancel_view_ease() -> void:
	if _view_tween is Tween and _view_tween.is_valid():
		_view_tween.kill()
	_view_tween = null


func is_view_easing() -> bool:
	return _view_tween is Tween and _view_tween.is_valid() and _view_tween.is_running()


func _apply_view_step(weight: float, from: Dictionary, to: Dictionary) -> void:
	var from_target: Vector3 = from.get("target", target)
	var to_target: Vector3 = to.get("target", target)
	var from_yaw := float(from.get("yaw", yaw_deg))
	var to_yaw := float(to.get("yaw", yaw_deg))
	var from_pitch := float(from.get("pitch", pitch_deg))
	var to_pitch := float(to.get("pitch", pitch_deg))
	var from_distance := float(from.get("distance", distance))
	var to_distance := float(to.get("distance", distance))
	var eased := clampf(weight, 0.0, 1.0)
	target = from_target.lerp(to_target, eased)
	yaw_deg = wrapf(from_yaw + wrapf(to_yaw - from_yaw, -180.0, 180.0) * eased, -180.0, 180.0)
	pitch_deg = lerpf(from_pitch, to_pitch, eased)
	distance = lerpf(from_distance, to_distance, eased)
	refresh()


func _finish_view_ease(to: Dictionary) -> void:
	_view_tween = null
	apply_view(to)

func refresh() -> void:
	distance = clampf(distance, min_distance_m, max_distance_m)
	pitch_deg = clampf(pitch_deg, min_pitch_deg, max_pitch_deg)
	var yaw := deg_to_rad(yaw_deg)
	var pitch := deg_to_rad(pitch_deg)
	var offset := Vector3(
		sin(yaw) * cos(pitch),
		sin(pitch),
		cos(yaw) * cos(pitch)
	) * distance
	global_position = target + offset
	look_at(target, Vector3.UP if absf(pitch_deg) < 89.0 else Vector3.FORWARD)

func _process(delta: float) -> void:
	if not current or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		return
	var yaw := deg_to_rad(yaw_deg)
	var forward := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	var direction := Vector3.ZERO
	if Input.is_physical_key_pressed(InputBindings.key_for("forward")):
		direction += forward
	if Input.is_physical_key_pressed(InputBindings.key_for("back")):
		direction -= forward
	if Input.is_physical_key_pressed(InputBindings.key_for("right")):
		direction += right
	if Input.is_physical_key_pressed(InputBindings.key_for("left")):
		direction -= right
	var changed := false
	if direction != Vector3.ZERO:
		var speed := move_speed_mps
		if Input.is_physical_key_pressed(KEY_SHIFT):
			speed *= boost_multiplier
		target += direction.normalized() * speed * minf(delta, 0.1)
		changed = true
	if Input.is_physical_key_pressed(KEY_Q):
		yaw_deg = wrapf(yaw_deg - 45.0 * delta, -180.0, 180.0)
		changed = true
	if Input.is_physical_key_pressed(KEY_E):
		yaw_deg = wrapf(yaw_deg + 45.0 * delta, -180.0, 180.0)
		changed = true
	if changed:
		refresh()

func _unhandled_input(event: InputEvent) -> void:
	if not current:
		return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			distance /= zoom_step
			refresh()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			distance *= zoom_step
			refresh()
