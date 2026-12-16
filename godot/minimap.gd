extends Control

## Read-only corner minimap (M in Mayor mode), with a session-only zoom/pan view.
##
## A small top-down view of the city: road segments, placement footprints
## coloured by kind, and the Mayor camera's target plus a view cone. Placement
## footprints are drawn as oriented quads: each corner is rotated about the
## placement centre by its normalized `rotation_deg` in the same world-to-panel
## transform as every other layer, then clipped to the map square. It reads
## the same bridge dictionaries the dashboard already queries, so no new bridge
## method exists, and nothing here mutates the world, the simulation, a save,
## or a checksum.
##
## Redraw is static: the node samples its sources at most once per
## `REFRESH_SECONDS` (0.5 s), and `_draw` only walks the cached lists. There is
## no per-frame bridge read and no animation, so Reduced motion needs no branch.
##
## The view is a window on that snapshot. `refresh()` fits the city once into
## `fit_rect()`; the wheel (over the panel) and the pad's LT/RT then zoom
## between `MIN_ZOOM` and `MAX_ZOOM`, and the middle button or the arrow keys
## (while the panel has focus) pan. `Home` returns to the fitted view. A left
## click inside the map square, or `Enter`/pad A while the panel has focus,
## recentres the Mayor camera through the injected `recentre_source` callback:
## the panel only maps the point (inverted through `world_to_panel`, clamped to
## `fit_rect()`) and the world owns the camera write. A handled map click is
## consumed; clicks outside the square still pass through to the world. Zoom,
## pan, and recentre are session state only: they are never written to a
## profile, a save, or the bridge, and they are applied in one step, so there
## is still no animation to gate on Reduced motion. A single world-to-panel
## transform (`world_to_panel`) serves every layer, so zoom and pan cannot
## desynchronise roads, footprints, the marker, or its cone.
##
## Data sources are `Callable`s rather than a bridge object, so the headless
## smoke can feed fixed dictionaries without a world, a save, or a server.

const REFRESH_SECONDS := 0.5
## Bounded read budgets. A 250k-placement save must not stall the panel.
const MAX_ROADS := 512
const MAX_PLACEMENTS := 4096
## The smallest square the view ever shows, in metres. A fresh city still gets
## a readable map area instead of a degenerate zero-size rect.
const MIN_SPAN_M := 400.0
## Session-only view limits. 0.5x shows twice the fitted city, 4x a quarter.
const MIN_ZOOM := 0.5
const MAX_ZOOM := 4.0
const ZOOM_STEP := 1.25
## One pad trigger press is one zoom step; the axis must fall below this before
## it can fire again, so holding LT/RT does not run away.
const TRIGGER_DEADZONE := 0.5
## Arrow-key pan step in panel pixels (converted through the live scale).
const PAN_STEP_PX := 24.0
const PADDING := 8.0
const TITLE_H := 18.0
const FOOTER_H := 16.0
const HINT_H := 14.0
const ZOOM_LABEL_W := 76.0
const MARKER_RADIUS := 4.0
const CAMERA_CONE_PX := 30.0
const CAMERA_CONE_DEG := 34.0

const PANEL_BG := Color(0.06, 0.08, 0.11, 0.86)
const MAP_BG := Color(0.10, 0.13, 0.17, 0.92)
const BORDER := Color(0.55, 0.62, 0.70, 0.85)
const FOCUS_COLOR := Color(0.98, 0.82, 0.36)
const TEXT_COLOR := Color(0.86, 0.90, 0.94)
const ROAD_COLOR := Color(0.78, 0.78, 0.72)
const HOME_COLOR := Color(0.45, 0.82, 0.50)
const WORK_COLOR := Color(0.45, 0.65, 0.95)
const CIVIC_COLOR := Color(0.95, 0.78, 0.35)
const CAMERA_COLOR := Color(0.98, 0.32, 0.26)
const CONE_COLOR := Color(0.98, 0.32, 0.26, 0.22)

const KIND_HOME := "home"
const KIND_WORK := "work"
const KIND_CIVIC := "civic"

var _i18n
var _roads_source := Callable()
var _placements_source := Callable()
var _camera_source := Callable()
var _recentre_source := Callable()
var _title: Label
var _zoom_label: Label
var _counts_label: Label
var _hint_label: Label
var _open := false
var _refresh_accum := 0.0
# Cached draw data, rebuilt only by `refresh()`.
var _roads: Array = []
var _placements: Array = []
var _camera := {}
var _fit := Rect2()
var _view := Rect2()
var _kind_counts := {KIND_HOME: 0, KIND_WORK: 0, KIND_CIVIC: 0}
# Session-only view state: `_zoom` scales the fitted square, `_pan` offsets its
# centre in metres. Neither is saved anywhere; `_apply_view()` clamps `_pan`.
var _zoom := 1.0
var _pan := Vector2.ZERO
var _panning := false
var _left_trigger_held := false
var _right_trigger_held := false


func _ready() -> void:
	_ensure_ui()
	_apply_text()
	set_process(true)


func _ensure_ui() -> void:
	if _title != null:
		return
	# PASS: the panel reads the wheel and the middle button, consumes a handled
	# map click, and still lets an outside or closed click fall through.
	mouse_filter = Control.MOUSE_FILTER_PASS
	# ALL puts the open panel in the Tab focus ring so keyboard players can
	# pan/recentre without a mouse; the arrow keys pan only while it owns focus,
	# and Tab still leaves, so there is no trap.
	focus_mode = Control.FOCUS_ALL
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)
	_title = Label.new()
	_title.name = "MinimapTitle"
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	_title.add_theme_font_size_override("font_size", 13)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
	_title.anchor_right = 1.0
	_title.offset_left = PADDING
	_title.offset_top = 3.0
	_title.offset_right = -ZOOM_LABEL_W - PADDING
	_title.offset_bottom = TITLE_H
	add_child(_title)
	_zoom_label = Label.new()
	_zoom_label.name = "MinimapZoom"
	_zoom_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_zoom_label.focus_mode = Control.FOCUS_NONE
	_zoom_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_zoom_label.add_theme_font_size_override("font_size", 11)
	_zoom_label.add_theme_color_override("font_color", TEXT_COLOR)
	_zoom_label.anchor_left = 1.0
	_zoom_label.anchor_right = 1.0
	_zoom_label.offset_left = -ZOOM_LABEL_W - PADDING
	_zoom_label.offset_top = 4.0
	_zoom_label.offset_right = -PADDING
	_zoom_label.offset_bottom = TITLE_H
	add_child(_zoom_label)
	_counts_label = Label.new()
	_counts_label.name = "MinimapCounts"
	_counts_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_counts_label.focus_mode = Control.FOCUS_NONE
	_counts_label.add_theme_font_size_override("font_size", 11)
	_counts_label.add_theme_color_override("font_color", TEXT_COLOR)
	_counts_label.anchor_top = 1.0
	_counts_label.anchor_bottom = 1.0
	_counts_label.offset_left = PADDING
	_counts_label.offset_top = -FOOTER_H - 2.0
	_counts_label.offset_right = -PADDING
	_counts_label.offset_bottom = -3.0
	add_child(_counts_label)
	_hint_label = Label.new()
	_hint_label.name = "MinimapHint"
	_hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint_label.focus_mode = Control.FOCUS_NONE
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint_label.add_theme_font_size_override("font_size", 10)
	_hint_label.add_theme_color_override("font_color", Color(0.68, 0.75, 0.82))
	_hint_label.anchor_top = 1.0
	_hint_label.anchor_bottom = 1.0
	_hint_label.offset_left = PADDING
	_hint_label.offset_right = -PADDING
	_hint_label.offset_top = -FOOTER_H - HINT_H - 2.0
	_hint_label.offset_bottom = -FOOTER_H - 2.0
	add_child(_hint_label)
	_refresh_zoom_text()


func configure(
	i18n,
	roads_source: Callable,
	placements_source: Callable,
	camera_source: Callable,
	recentre_source: Callable = Callable()
) -> void:
	_i18n = i18n
	_roads_source = roads_source
	_placements_source = placements_source
	_camera_source = camera_source
	_recentre_source = recentre_source
	_ensure_ui()
	_apply_text()
	queue_redraw()


func is_open() -> bool:
	return _open


func set_open(value: bool) -> bool:
	_open = value
	visible = value
	if value:
		refresh()
	else:
		_refresh_accum = 0.0
		# A held trigger must not count as a fresh press after reopening.
		_left_trigger_held = false
		_right_trigger_held = false
		_panning = false
	return _open


func toggle() -> bool:
	return set_open(not _open)


func title_text() -> String:
	return _tr("base.ui.minimap.title")


func hint_text() -> String:
	return _tr("base.ui.minimap.hint")


func marker_counts() -> Dictionary:
	if _camera.is_empty():
		return {"roads": _roads.size(), "placements": _placements.size(), "camera": 0}
	return {"roads": _roads.size(), "placements": _placements.size(), "camera": 1}


func kind_counts() -> Dictionary:
	return _kind_counts.duplicate()


## World-space XZ bounds currently visible (the fitted snapshot plus zoom/pan).
func view_rect() -> Rect2:
	return _view


## World-space XZ bounds the snapshot was fitted to: the pannable city bounds.
func fit_rect() -> Rect2:
	return _fit


## Session-only zoom factor. 1.0 is the fitted city, 4.0 a quarter of it.
func zoom() -> float:
	return _zoom


## Session-only pan offset from the fitted centre, in metres (clamped).
func pan_offset() -> Vector2:
	return _pan


## Panel-space rect the map itself is drawn into.
func map_area() -> Rect2:
	return _map_rect()


## Clipped, panel-space oriented footprint polygon for a cached placement.
## Empty for an out-of-range index or a fully clipped-away footprint.
func footprint_polygon(index: int) -> PackedVector2Array:
	if index < 0 or index >= _placements.size():
		return PackedVector2Array()
	return _placement_panel_polygon(_placements[index])


## Panel-space point for a world-space XZ point. Roads, footprints, the camera
## marker, and its cone all go through this one transform.
func world_to_panel(point: Vector2) -> Vector2:
	return _to_panel(point)


## Inverse of `world_to_panel`: map a panel point to world XZ and clamp it to
## the fitted snapshot bounds so a click can never teleport the camera outside
## the valid city/camera region.
func panel_to_world(point: Vector2) -> Vector2:
	var map := _map_rect()
	if _view.size.x <= 0.0 or map.size.x <= 0.0 or map.size.y <= 0.0:
		return _fit.get_center()
	var t := Vector2(
		(point.x - map.position.x) / map.size.x,
		(point.y - map.position.y) / map.size.y
	)
	var world := _view.position + Vector2(t.x * _view.size.x, t.y * _view.size.y)
	return Vector2(
		clampf(world.x, _fit.position.x, _fit.end.x),
		clampf(world.y, _fit.position.y, _fit.end.y)
	)


## Recentre the Mayor camera from a panel-space click/activation. Returns true
## only for an open panel point inside the map square; outside/closed points
## return false and stay unhandled so they pass through as before.
func recentre_at(panel_point: Vector2) -> bool:
	if not _open:
		return false
	var map := _map_rect()
	if not map.has_point(panel_point):
		return false
	var world := panel_to_world(panel_point)
	if _recentre_source.is_valid():
		_recentre_source.call(world)
	# Only a handled map click refreshes the marker; no bridge write exists.
	refresh()
	return true


## Panel-space camera dot for the current snapshot.
func camera_marker() -> Vector2:
	if _camera.is_empty():
		return Vector2.ZERO
	return _to_panel(Vector2(float(_camera.get("x", 0.0)), float(_camera.get("z", 0.0))))


## Panel-space view-cone triangle for the current snapshot.
func camera_cone() -> PackedVector2Array:
	if _camera.is_empty():
		return PackedVector2Array()
	var apex := camera_marker()
	var yaw := deg_to_rad(float(_camera.get("yaw_deg", 0.0)))
	var forward := Vector2(-sin(yaw), -cos(yaw)) * CAMERA_CONE_PX
	return PackedVector2Array([
		apex,
		apex + forward.rotated(deg_to_rad(CAMERA_CONE_DEG)),
		apex + forward.rotated(deg_to_rad(-CAMERA_CONE_DEG)),
	])


## Clamped zoom. Returns the applied factor.
func set_zoom(value: float) -> float:
	_zoom = clampf(value, MIN_ZOOM, MAX_ZOOM)
	_apply_view()
	_refresh_zoom_text()
	queue_redraw()
	return _zoom


## Wheel/trigger step: one positive step is `ZOOM_STEP` in, one negative out.
func zoom_by(steps: float) -> float:
	return set_zoom(_zoom * pow(ZOOM_STEP, steps))


## Pan by panel pixels (middle-drag and arrow keys). Returns the clamped offset.
func pan_by_pixels(delta: Vector2) -> Vector2:
	var map := _map_rect()
	if map.size.x <= 0.0 or map.size.y <= 0.0 or _view.size.x <= 0.0:
		return _pan
	_pan += Vector2(
		delta.x * _view.size.x / map.size.x,
		delta.y * _view.size.y / map.size.y
	)
	_apply_view()
	queue_redraw()
	return _pan


## Back to the fitted snapshot. Session-only; a closed panel rejects it.
func reset_view() -> bool:
	if not _open:
		return false
	_zoom = 1.0
	_pan = Vector2.ZERO
	_apply_view()
	_refresh_zoom_text()
	queue_redraw()
	return true


func is_default_view() -> bool:
	return is_equal_approx(_zoom, 1.0) and _pan.is_zero_approx()


## Wheel over the panel. Returns true when the panel consumed the event.
func handle_wheel(button: int) -> bool:
	if not _open:
		return false
	match button:
		MOUSE_BUTTON_WHEEL_UP:
			zoom_by(1.0)
			return true
		MOUSE_BUTTON_WHEEL_DOWN:
			zoom_by(-1.0)
			return true
	return false


## Home and the arrow keys, while the panel has focus.
func handle_key(keycode: int) -> bool:
	if not _open:
		return false
	match keycode:
		KEY_HOME:
			reset_view()
		KEY_LEFT:
			pan_by_pixels(Vector2(-PAN_STEP_PX, 0.0))
		KEY_RIGHT:
			pan_by_pixels(Vector2(PAN_STEP_PX, 0.0))
		KEY_UP:
			pan_by_pixels(Vector2(0.0, -PAN_STEP_PX))
		KEY_DOWN:
			pan_by_pixels(Vector2(0.0, PAN_STEP_PX))
		KEY_ENTER, KEY_KP_ENTER:
			recentre_at(_map_rect().get_center())
		_:
			return false
	return true


## Pad LT/RT zoom, routed by the world after its own modal gates. One step per
## press: holding the trigger does not keep stepping.
func handle_pad(event: InputEvent) -> bool:
	if not _open:
		return false
	if event is InputEventJoypadButton:
		var button := event as InputEventJoypadButton
		if button.pressed and button.button_index == JOY_BUTTON_A and has_focus():
			return recentre_at(_map_rect().get_center())
	if event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		if motion.axis == JOY_AXIS_TRIGGER_RIGHT:
			return _pad_trigger(true, motion.axis_value)
		if motion.axis == JOY_AXIS_TRIGGER_LEFT:
			return _pad_trigger(false, motion.axis_value)
	return false


func _pad_trigger(right: bool, value: float) -> bool:
	var held := value >= TRIGGER_DEADZONE
	if right:
		if held and not _right_trigger_held:
			zoom_by(1.0)
		_right_trigger_held = held
	else:
		if held and not _left_trigger_held:
			zoom_by(-1.0)
		_left_trigger_held = held
	return true


func _gui_input(event: InputEvent) -> void:
	if not _open:
		return
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_MIDDLE:
			_panning = button.pressed
			if button.pressed:
				grab_focus()
			accept_event()
			return
		if button.pressed and handle_wheel(button.button_index):
			accept_event()
			return
		if button.pressed and button.button_index == MOUSE_BUTTON_LEFT:
			grab_focus()
			# Consume only a click on the open map square: it recentres the
			# camera, never places a building. Outside clicks still fall through.
			if recentre_at(button.position):
				accept_event()
		return
	if event is InputEventMouseMotion and _panning:
		var motion := event as InputEventMouseMotion
		pan_by_pixels(-motion.relative)
		accept_event()
		return
	if event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed or key.echo:
			return
		if not has_focus():
			return
		var code := key.physical_keycode if key.physical_keycode != 0 else key.keycode
		if handle_key(code):
			accept_event()


func _process(delta: float) -> void:
	if not _open:
		return
	_refresh_accum += delta
	if _refresh_accum < REFRESH_SECONDS:
		return
	_refresh_accum = 0.0
	refresh()


## Sample every source once and rebuild the cached draw lists. Read-only: the
## source dictionaries are copied, never written, and no bridge mutator exists.
func refresh() -> Dictionary:
	_ensure_ui()
	_roads = []
	_placements = []
	_kind_counts = {KIND_HOME: 0, KIND_WORK: 0, KIND_CIVIC: 0}
	var min_point := Vector2(INF, INF)
	var max_point := Vector2(-INF, -INF)

	var roads_state: Dictionary = _call_source(_roads_source)
	var road_rows: Array = roads_state.get("roads", [])
	for i in mini(road_rows.size(), MAX_ROADS):
		var road = road_rows[i]
		if typeof(road) != TYPE_DICTIONARY:
			continue
		var start: PackedInt32Array = road.get("start", PackedInt32Array())
		var end: PackedInt32Array = road.get("end", PackedInt32Array())
		if start.size() != 2 or end.size() != 2:
			continue
		var a := Vector2(float(start[0]), float(start[1]))
		var b := Vector2(float(end[0]), float(end[1]))
		_roads.append({
			"a": a,
			"b": b,
			"w": maxf(2.0, float(road.get("width_m", 8))),
		})
		min_point = min_point.min(a).min(b)
		max_point = max_point.max(a).max(b)

	var placement_state: Dictionary = _call_source(_placements_source)
	var placement_rows: Array = placement_state.get("placements", [])
	for i in mini(placement_rows.size(), MAX_PLACEMENTS):
		var placement = placement_rows[i]
		if typeof(placement) != TYPE_DICTIONARY:
			continue
		var center = placement.get("center", PackedFloat32Array())
		if not _is_vec3(center):
			continue
		var point := Vector2(float(center[0]), float(center[2]))
		var extent := _placement_size(placement)
		var rotation := _placement_rotation_deg(placement)
		var kind := _placement_kind(placement)
		_kind_counts[kind] = int(_kind_counts.get(kind, 0)) + 1
		_placements.append({
			"center": point,
			"size": extent,
			"rotation": rotation,
			"kind": kind,
		})
		for corner in _world_corners(point, extent, rotation):
			min_point = min_point.min(corner)
			max_point = max_point.max(corner)

	_camera = _call_source(_camera_source)
	if not _camera.is_empty():
		var camera_point := Vector2(
			float(_camera.get("x", 0.0)), float(_camera.get("z", 0.0))
		)
		min_point = min_point.min(camera_point)
		max_point = max_point.max(camera_point)

	if not is_finite(min_point.x) or not is_finite(max_point.x):
		min_point = Vector2.ZERO
		max_point = Vector2.ZERO
	var span := max_point - min_point
	var side := maxf(maxf(span.x, span.y) * 1.1, MIN_SPAN_M)
	var center := (min_point + max_point) * 0.5
	_fit = Rect2(center - Vector2(side, side) * 0.5, Vector2(side, side))
	_apply_view()

	_refresh_text()
	queue_redraw()
	return marker_counts()


## Recompute `_view` from the fitted rect, the zoom, and a clamped pan. The
## visible square never leaves the fitted city rect: at 1x and below there is
## no room to pan, so the view stays centred.
func _apply_view() -> void:
	if _fit.size.x <= 0.0:
		_view = _fit
		return
	var side := maxf(_fit.size.x / _zoom, 1.0)
	var limit := maxf(0.0, (_fit.size.x - side) * 0.5)
	_pan = Vector2(clampf(_pan.x, -limit, limit), clampf(_pan.y, -limit, limit))
	var center := _fit.get_center() + _pan
	var half := side * 0.5
	_view = Rect2(center - Vector2(half, half), Vector2(side, side))


func _call_source(source: Callable) -> Dictionary:
	if not source.is_valid():
		return {}
	var value = source.call()
	if typeof(value) != TYPE_DICTIONARY:
		return {}
	return value


func _placement_kind(placement: Dictionary) -> String:
	if int(placement.get("resident_capacity", 0)) > 0:
		return KIND_HOME
	if int(placement.get("job_slots", 0)) > 0:
		return KIND_WORK
	return KIND_CIVIC


func _apply_text() -> void:
	if _title == null:
		return
	_title.text = title_text()
	_title.accessibility_name = _tr("base.ui.minimap.title")
	_zoom_label.accessibility_name = _tr("base.ui.minimap.zoom", {"zoom": _format_float(_zoom, 1)})
	_counts_label.accessibility_name = _tr("base.ui.minimap.title")
	_hint_label.text = _tr("base.ui.minimap.hint")
	_hint_label.accessibility_name = _tr("base.ui.minimap.hint")
	accessibility_name = _tr("base.ui.minimap.title")
	accessibility_description = _tr("base.ui.minimap.a11y") + " " \
		+ _tr("base.ui.minimap.view_a11y")
	_refresh_zoom_text()
	_refresh_text()


func _refresh_text() -> void:
	if _counts_label == null:
		return
	var roads := _roads.size()
	var placements := _placements.size()
	if roads == 0 and placements == 0:
		_counts_label.text = _tr("base.ui.minimap.empty")
		return
	_counts_label.text = _tr("base.ui.minimap.counts", {
		"roads": _format_int(roads),
		"placements": _format_int(placements),
	})


func _refresh_zoom_text() -> void:
	if _zoom_label == null:
		return
	var text := _tr("base.ui.minimap.zoom", {"zoom": _format_float(_zoom, 1)})
	_zoom_label.text = text
	_zoom_label.accessibility_name = text
	_zoom_label.tooltip_text = _tr("base.ui.minimap.view_a11y")


func _format_int(value: int) -> String:
	if _i18n != null:
		return _i18n.format_int(value)
	return str(value)


func _format_float(value: float, decimals: int) -> String:
	if _i18n != null:
		return _i18n.format_float(value, decimals)
	return String.num(value, decimals)


func _tr(key: String, params := {}) -> String:
	if _i18n != null:
		return _i18n.t(key, params)
	return key


func _map_rect() -> Rect2:
	var width := maxf(4.0, size.x - PADDING * 2.0)
	var height := maxf(4.0, size.y - TITLE_H - FOOTER_H - HINT_H - 12.0)
	return Rect2(Vector2(PADDING, TITLE_H + 6.0), Vector2(width, height))


func _px_per_m() -> float:
	if _view.size.x <= 0.0:
		return 0.0
	return _map_rect().size.x / _view.size.x


func _to_panel(point: Vector2) -> Vector2:
	var map := _map_rect()
	if _view.size.x <= 0.0:
		return map.get_center()
	var t := (point - _view.position) / _view.size
	return map.position + Vector2(t.x * map.size.x, t.y * map.size.y)


func _draw() -> void:
	if not _open:
		return
	var outer := Rect2(Vector2.ZERO, size)
	draw_rect(outer, PANEL_BG, true)
	var map := _map_rect()
	draw_rect(map, MAP_BG, true)

	var scale := _px_per_m()
	for road in _roads:
		var segment := _clip_segment(_to_panel(road["a"]), _to_panel(road["b"]), map)
		if segment.size() != 2:
			continue
		draw_line(
			segment[0], segment[1], ROAD_COLOR, clampf(float(road["w"]) * scale, 2.0, 10.0)
		)

	for placement in _placements:
		var polygon := _placement_panel_polygon(placement)
		if polygon.size() < 3 or _polygon_area(polygon) <= 0.0:
			continue
		draw_colored_polygon(polygon, _kind_color(str(placement["kind"])))

	if not _camera.is_empty():
		var marker := camera_marker()
		# A zoomed/off-centre view can push the camera out of the window; the
		# marker and cone are drawn only while the target is inside the map.
		if map.has_point(marker):
			draw_colored_polygon(camera_cone(), CONE_COLOR)
			draw_circle(marker, MARKER_RADIUS, CAMERA_COLOR)

	draw_rect(outer, BORDER, false, 2.0)
	if has_focus():
		draw_rect(outer, FOCUS_COLOR, false, 1.0)


## Liang-Barsky segment clip against the map rect, so a zoomed view never draws
## roads over the title or the footer.
func _clip_segment(a: Vector2, b: Vector2, rect: Rect2) -> PackedVector2Array:
	var t0 := 0.0
	var t1 := 1.0
	var d := b - a
	var edges := [
		[-d.x, a.x - rect.position.x],
		[d.x, rect.end.x - a.x],
		[-d.y, a.y - rect.position.y],
		[d.y, rect.end.y - a.y],
	]
	for edge in edges:
		var p: float = float(edge[0])
		var q: float = float(edge[1])
		if is_zero_approx(p):
			if q < 0.0:
				return PackedVector2Array()
			continue
		var r := q / p
		if p < 0.0:
			t0 = maxf(t0, r)
		else:
			t1 = minf(t1, r)
		if t0 > t1:
			return PackedVector2Array()
	return PackedVector2Array([a + d * t0, a + d * t1])


func _is_vec3(value) -> bool:
	if value is PackedFloat32Array:
		return value.size() >= 3
	if value is PackedFloat64Array:
		return value.size() >= 3
	if value is Array:
		return value.size() >= 3
	return false


## Local width/depth of the placement footprint. The bridge supplies `bounds`
## (unrotated) beside the already-rotated `footprint`; prefer `bounds` so the
## minimap does not rotate a swapped footprint twice. Fixtures with only
## `footprint` use it as the local size. Degenerate/negative edges clamp to
## 2 m exactly as before.
func _placement_size(placement: Dictionary) -> Vector2:
	var bounds = placement.get("bounds", null)
	if _is_vec3(bounds):
		var bx := float(bounds[0])
		var bz := float(bounds[2])
		if is_finite(bx) and is_finite(bz):
			return Vector2(maxf(2.0, bx), maxf(2.0, bz))
	var footprint = placement.get("footprint", PackedFloat32Array())
	if (footprint is PackedFloat32Array or footprint is PackedFloat64Array
			or footprint is Array) and footprint.size() == 2:
		var fx := float(footprint[0])
		var fz := float(footprint[1])
		if is_finite(fx) and is_finite(fz):
			return Vector2(maxf(2.0, fx), maxf(2.0, fz))
	return Vector2(4.0, 4.0)


## Deterministic rotation normalization in degrees: finite values wrap into
## [0, 360), so 450 -> 90 and -90 -> 270. Non-finite or non-numeric input falls
## back to 0 (axis-aligned) without raising.
func _placement_rotation_deg(placement: Dictionary) -> float:
	var raw = placement.get("rotation_deg", 0.0)
	if typeof(raw) != TYPE_INT and typeof(raw) != TYPE_FLOAT:
		return 0.0
	var deg := float(raw)
	if not is_finite(deg):
		return 0.0
	var normalized := fposmod(deg, 360.0)
	if not is_finite(normalized):
		return 0.0
	return normalized


func _world_corners(center: Vector2, size: Vector2, rotation_deg: float) -> PackedVector2Array:
	var half := size * 0.5
	var rot := deg_to_rad(rotation_deg)
	return PackedVector2Array([
		center + Vector2(-half.x, -half.y).rotated(rot),
		center + Vector2(half.x, -half.y).rotated(rot),
		center + Vector2(half.x, half.y).rotated(rot),
		center + Vector2(-half.x, half.y).rotated(rot),
	])


func _placement_panel_polygon(placement: Dictionary) -> PackedVector2Array:
	var map := _map_rect()
	var world_size: Vector2 = placement["size"]
	# Rotate the footprint corners in world XZ, then project every corner
	# through the same world-to-panel transform as roads and the camera. Keep
	# the old 2-pixel minimum edge before projecting so sub-pixel footprints
	# remain visible and degenerate input cannot collapse the quad.
	if _view.size.x > 0.0 and _view.size.y > 0.0:
		var sx := map.size.x / _view.size.x
		var sy := map.size.y / _view.size.y
		if sx > 0.0:
			world_size.x = maxf(world_size.x, 2.0 / sx)
		if sy > 0.0:
			world_size.y = maxf(world_size.y, 2.0 / sy)
	var corners := _world_corners(placement["center"], world_size, float(placement["rotation"]))
	var polygon := PackedVector2Array()
	for corner in corners:
		polygon.append(_to_panel(corner))
	return _clip_polygon_to_rect(polygon, map)


## Sutherland-Hodgman polygon clip against the map rect, so a zoomed/pan view
## never draws a footprint over the title, footer, or outside the map square.
func _clip_polygon_to_rect(polygon: PackedVector2Array, rect: Rect2) -> PackedVector2Array:
	var output := polygon
	for edge in 4:
		if output.is_empty():
			return output
		var input := output
		output = PackedVector2Array()
		var prev := input[input.size() - 1]
		var prev_inside := _point_inside_edge(prev, edge, rect)
		for i in input.size():
			var cur := input[i]
			var cur_inside := _point_inside_edge(cur, edge, rect)
			if cur_inside:
				if not prev_inside:
					output.append(_edge_intersection(prev, cur, edge, rect))
				output.append(cur)
			elif prev_inside:
				output.append(_edge_intersection(prev, cur, edge, rect))
			prev = cur
			prev_inside = cur_inside
	return output


func _point_inside_edge(point: Vector2, edge: int, rect: Rect2) -> bool:
	match edge:
		0:
			return point.x >= rect.position.x
		1:
			return point.x <= rect.end.x
		2:
			return point.y >= rect.position.y
		_:
			return point.y <= rect.end.y


func _edge_intersection(a: Vector2, b: Vector2, edge: int, rect: Rect2) -> Vector2:
	var d := b - a
	match edge:
		0:
			if is_zero_approx(d.x):
				return Vector2(rect.position.x, a.y)
			return Vector2(rect.position.x, a.y + d.y * (rect.position.x - a.x) / d.x)
		1:
			if is_zero_approx(d.x):
				return Vector2(rect.end.x, a.y)
			return Vector2(rect.end.x, a.y + d.y * (rect.end.x - a.x) / d.x)
		2:
			if is_zero_approx(d.y):
				return Vector2(a.x, rect.position.y)
			return Vector2(a.x + d.x * (rect.position.y - a.y) / d.y, rect.position.y)
		_:
			if is_zero_approx(d.y):
				return Vector2(a.x, rect.end.y)
			return Vector2(a.x + d.x * (rect.end.y - a.y) / d.y, rect.end.y)


func _polygon_area(points: PackedVector2Array) -> float:
	if points.size() < 3:
		return 0.0
	var area := 0.0
	for i in points.size():
		var a := points[i]
		var b := points[(i + 1) % points.size()]
		area += a.x * b.y - b.x * a.y
	return absf(area) * 0.5


func _kind_color(kind: String) -> Color:
	match kind:
		KIND_HOME:
			return HOME_COLOR
		KIND_WORK:
			return WORK_COLOR
		_:
			return CIVIC_COLOR
