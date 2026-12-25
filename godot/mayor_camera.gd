extends Camera3D

const InputBindings = preload("res://input_bindings.gd")
const MenuSettings = preload("res://menu_settings.gd")
const UiFocus = preload("res://ui_focus.gd")

## RTS-style Mayor Mode camera.
##
## The camera orbits a terrain target: WASD pans the target, Q/E rotates the
## view, the mouse wheel zooms, and Shift boosts pan. The scene keeps the
## target's Y on the sampled terrain. There is no collision or edge clamp yet.
##
## Two optional pointer behaviours are read from `MenuSettings` at `_ready` and
## both default off, so a camera that never touches them keeps the shipped
## keyboard-only pan and centre zoom exactly:
##
## * **Edge scroll** pans while the pointer sits in an 8 px screen-edge band.
##   The interior is a dead zone, the ramp is capped at `move_speed_mps`, and
##   nothing runs while a modal, a captured pointer, a held mouse button, or a
##   text field owns input (`pan_blocked_reason`).
## * **Zoom to cursor** keeps the ground point under the pointer fixed by
##   shifting the orbit target by the pre/post-zoom ground delta; the existing
##   `min_distance_m`..`max_distance_m` clamp still applies.
##
## Both only move `target`/`distance`, which are presentation state: no
## simulation, save, or checksum path reads them.

@export var move_speed_mps := 80.0
@export var boost_multiplier := 3.0
@export var zoom_step := 1.12
@export var min_distance_m := 10.0
@export var max_distance_m := 420.0
@export var min_pitch_deg := 20.0
@export var max_pitch_deg := 82.0
## Width of the screen-edge band that starts a pan. The rest of the viewport is
## the dead zone, so a pointer away from an edge never moves the camera.
const EDGE_MARGIN_PX := 8.0
## Scene-tree group a modal overlay joins while it owns input. The pause menu
## is the shipped member; any dashboard or dialog that grabs input can join.
const MODAL_GROUP := "camera_input_modal"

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
## Live pointer toggles. Both are loaded once in `_ready` from the settings file
## and can be overridden through `set_edge_scroll`/`set_zoom_to_cursor` (the
## owning scene and the smoke use that path). Both default off.
var edge_scroll := MenuSettings.DEFAULT_CAMERA_EDGE_SCROLL
var zoom_to_cursor := MenuSettings.DEFAULT_CAMERA_ZOOM_TO_CURSOR

func _ready() -> void:
	if not reduced_motion:
		reduced_motion = MenuSettings.ensure_reduced_motion_loaded()
	edge_scroll = MenuSettings.ensure_camera_edge_scroll_loaded()
	zoom_to_cursor = MenuSettings.ensure_camera_zoom_to_cursor_loaded()
	refresh()

func set_reduced_motion(enabled: bool) -> void:
	reduced_motion = enabled


## Opt in/out of edge scrolling without a settings file (owner scene, smoke).
func set_edge_scroll(enabled: bool) -> void:
	edge_scroll = enabled


## Opt in/out of zoom-to-cursor without a settings file (owner scene, smoke).
func set_zoom_to_cursor(enabled: bool) -> void:
	zoom_to_cursor = enabled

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
	# Reduced motion owns every camera ease: the owning scene's opt-in and the
	# live persisted setting both collapse the span to an instant apply.
	if reduced_motion or MenuSettings.ensure_reduced_motion_loaded():
		seconds = 0.0
	if not is_finite(seconds) or seconds <= 0.0:
		apply_view(view)
		return null
	var from := capture_view()
	var to := view.duplicate()
	var span := seconds
	# reduced-motion: handled - the span above is already zero when it is on.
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

## Why pointer-driven camera motion must not run right now. Empty means free.
## Read-only: it never changes input state, so it is safe to call every frame.
## `modal` covers the pause menu and any overlay that joins `MODAL_GROUP`;
## `text` covers LineEdit/TextEdit focus (dashboard search, Save As name).
func pan_blocked_reason() -> String:
	if not current:
		return "inactive"
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		return "captured"
	if (
		Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
		or Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
		or Input.is_mouse_button_pressed(MOUSE_BUTTON_MIDDLE)
	):
		return "drag"
	var tree := get_tree()
	if tree != null and tree.get_first_node_in_group(MODAL_GROUP) != null:
		return "modal"
	var viewport := get_viewport()
	if viewport != null:
		var focus := viewport.gui_get_focus_owner()
		if focus is LineEdit or focus is TextEdit:
			return "text"
	return ""


## Screen-space pan direction: -1/0/1 per axis. A pointer inside the 8 px edge
## band yields that edge's sign; everything else is the dead zone (zero).
func edge_scroll_vector(pointer: Vector2, size: Vector2) -> Vector2:
	if size.x <= 0.0 or size.y <= 0.0:
		return Vector2.ZERO
	var vector := Vector2.ZERO
	if pointer.x <= EDGE_MARGIN_PX:
		vector.x = -1.0
	elif pointer.x >= size.x - EDGE_MARGIN_PX:
		vector.x = 1.0
	if pointer.y <= EDGE_MARGIN_PX:
		vector.y = -1.0
	elif pointer.y >= size.y - EDGE_MARGIN_PX:
		vector.y = 1.0
	return vector


## Pan speed in m/s: zero in the dead zone, ramping to `move_speed_mps` at the
## very edge and never above it (the existing maximum camera speed).
func edge_scroll_speed(pointer: Vector2, size: Vector2) -> float:
	if size.x <= 0.0 or size.y <= 0.0:
		return 0.0
	var depth := 0.0
	if pointer.x <= EDGE_MARGIN_PX:
		depth = maxf(depth, EDGE_MARGIN_PX - pointer.x)
	elif pointer.x >= size.x - EDGE_MARGIN_PX:
		depth = maxf(depth, pointer.x - (size.x - EDGE_MARGIN_PX))
	if pointer.y <= EDGE_MARGIN_PX:
		depth = maxf(depth, EDGE_MARGIN_PX - pointer.y)
	elif pointer.y >= size.y - EDGE_MARGIN_PX:
		depth = maxf(depth, pointer.y - (size.y - EDGE_MARGIN_PX))
	if depth <= 0.0:
		return 0.0
	return move_speed_mps * clampf(depth / EDGE_MARGIN_PX, 0.0, 1.0)


## Pan for one frame of edge scrolling and return the distance moved in metres
## (0 when the toggle is off, input is blocked, or the pointer is in the dead
## zone). Rate-based, so callers pass the frame delta; the step is capped the
## same way keyboard pan is.
func apply_edge_scroll(pointer: Vector2, size: Vector2, delta: float) -> float:
	if not edge_scroll or not pan_blocked_reason().is_empty():
		return 0.0
	var vector := edge_scroll_vector(pointer, size)
	if vector == Vector2.ZERO:
		return 0.0
	var speed := edge_scroll_speed(pointer, size)
	if speed <= 0.0:
		return 0.0
	var yaw := deg_to_rad(yaw_deg)
	var forward := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	var direction := right * vector.x - forward * vector.y
	if direction == Vector3.ZERO:
		return 0.0
	var step := direction.normalized() * speed * minf(delta, 0.1)
	target += step
	refresh()
	return step.length()


## World point where the pointer ray meets the horizontal plane through the
## orbit target. Returns null when the ray is parallel to that plane or hits it
## behind the camera, so callers never get a fabricated point.
func ground_point_under(pointer: Vector2) -> Variant:
	if not current:
		return null
	var origin := project_ray_origin(pointer)
	var direction := project_ray_normal(pointer)
	if absf(direction.y) < 0.0001:
		return null
	var reach := (target.y - origin.y) / direction.y
	if reach <= 0.0:
		return null
	return origin + direction * reach


## Zoom by whole wheel steps (positive zooms in). With Zoom to cursor on, the
## ground point under `pointer` stays fixed: the target shifts by the pre/post
## ground delta after the distance clamp. Returns that point, or null when the
## toggle is off, input is blocked, or the pointer misses the ground plane.
## Off is byte-for-byte the old `distance /= zoom_step` behaviour.
func zoom_at_pointer(steps: int, pointer: Vector2) -> Variant:
	if steps == 0:
		return null
	if not zoom_to_cursor:
		distance = clampf(
			distance * pow(zoom_step, -float(steps)),
			min_distance_m,
			max_distance_m
		)
		refresh()
		return null
	if not pan_blocked_reason().is_empty():
		return null
	var before = ground_point_under(pointer)
	distance = clampf(
		distance * pow(zoom_step, -float(steps)),
		min_distance_m,
		max_distance_m
	)
	refresh()
	if before == null:
		return null
	var after = ground_point_under(pointer)
	if after == null:
		return null
	target += before - after
	refresh()
	return before


func _process(delta: float) -> void:
	if not current or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		return
	if UiFocus.has_text_input_focus(self):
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
	if edge_scroll:
		var viewport := get_viewport()
		if viewport != null:
			apply_edge_scroll(
				viewport.get_mouse_position(),
				viewport.get_visible_rect().size,
				delta
			)
	if changed:
		refresh()

func _unhandled_input(event: InputEvent) -> void:
	if not current:
		return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			if zoom_to_cursor:
				zoom_at_pointer(1, get_viewport().get_mouse_position())
			else:
				distance /= zoom_step
				refresh()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if zoom_to_cursor:
				zoom_at_pointer(-1, get_viewport().get_mouse_position())
			else:
				distance *= zoom_step
				refresh()
