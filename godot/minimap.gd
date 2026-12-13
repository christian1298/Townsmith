extends Control

## Read-only corner minimap (M in Mayor mode).
##
## A small top-down view of the city: road segments, placement footprints
## coloured by kind, and the Mayor camera's target plus a view cone. It reads
## the same bridge dictionaries the dashboard already queries, so no new bridge
## method exists, and nothing here mutates the world, the simulation, a save,
## or a checksum.
##
## Redraw is static: the node samples its sources at most once per
## `REFRESH_SECONDS` (0.5 s), and `_draw` only walks the cached lists. There is
## no per-frame bridge read and no animation, so Reduced motion needs no branch.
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
const PADDING := 8.0
const TITLE_H := 18.0
const FOOTER_H := 16.0
const MARKER_RADIUS := 4.0
const CAMERA_CONE_PX := 30.0
const CAMERA_CONE_DEG := 34.0

const PANEL_BG := Color(0.06, 0.08, 0.11, 0.86)
const MAP_BG := Color(0.10, 0.13, 0.17, 0.92)
const BORDER := Color(0.55, 0.62, 0.70, 0.85)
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
var _title: Label
var _counts_label: Label
var _open := false
var _refresh_accum := 0.0
# Cached draw data, rebuilt only by `refresh()`.
var _roads: Array = []
var _placements: Array = []
var _camera := {}
var _view := Rect2()
var _kind_counts := {KIND_HOME: 0, KIND_WORK: 0, KIND_CIVIC: 0}


func _ready() -> void:
	_ensure_ui()
	_apply_text()
	set_process(true)


func _ensure_ui() -> void:
	if _title != null:
		return
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	_title = Label.new()
	_title.name = "MinimapTitle"
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	_title.add_theme_font_size_override("font_size", 13)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
	_title.offset_left = PADDING
	_title.offset_top = 3.0
	_title.offset_right = -PADDING
	_title.offset_bottom = TITLE_H
	add_child(_title)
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


func configure(
	i18n,
	roads_source: Callable,
	placements_source: Callable,
	camera_source: Callable
) -> void:
	_i18n = i18n
	_roads_source = roads_source
	_placements_source = placements_source
	_camera_source = camera_source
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
	return _open


func toggle() -> bool:
	return set_open(not _open)


func title_text() -> String:
	return _tr("base.ui.minimap.title")


func marker_counts() -> Dictionary:
	if _camera.is_empty():
		return {"roads": _roads.size(), "placements": _placements.size(), "camera": 0}
	return {"roads": _roads.size(), "placements": _placements.size(), "camera": 1}


func kind_counts() -> Dictionary:
	return _kind_counts.duplicate()


## World-space XZ bounds shown by the current snapshot.
func view_rect() -> Rect2:
	return _view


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
		var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
		if center.size() < 3:
			continue
		var point := Vector2(float(center[0]), float(center[2]))
		var footprint: PackedFloat32Array = placement.get("footprint", PackedFloat32Array())
		var extent := Vector2(4.0, 4.0)
		if footprint.size() == 2:
			extent = Vector2(maxf(2.0, float(footprint[0])), maxf(2.0, float(footprint[1])))
		var kind := _placement_kind(placement)
		_kind_counts[kind] = int(_kind_counts.get(kind, 0)) + 1
		_placements.append({
			"center": point,
			"size": extent,
			"kind": kind,
		})
		min_point = min_point.min(point - extent * 0.5).min(point + extent * 0.5)
		max_point = max_point.max(point - extent * 0.5).max(point + extent * 0.5)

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
	_view = Rect2(center - Vector2(side, side) * 0.5, Vector2(side, side))

	_refresh_text()
	queue_redraw()
	return marker_counts()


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
	_counts_label.accessibility_name = _tr("base.ui.minimap.title")
	accessibility_name = _tr("base.ui.minimap.title")
	accessibility_description = _tr("base.ui.minimap.a11y")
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


func _format_int(value: int) -> String:
	if _i18n != null:
		return _i18n.format_int(value)
	return str(value)


func _tr(key: String, params := {}) -> String:
	if _i18n != null:
		return _i18n.t(key, params)
	return key


func _map_rect() -> Rect2:
	var width := maxf(4.0, size.x - PADDING * 2.0)
	var height := maxf(4.0, size.y - TITLE_H - FOOTER_H - 12.0)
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
		var a: Vector2 = _to_panel(road["a"])
		var b: Vector2 = _to_panel(road["b"])
		var width := clampf(float(road["w"]) * scale, 2.0, 10.0)
		draw_line(a, b, ROAD_COLOR, width)

	for placement in _placements:
		var center: Vector2 = _to_panel(placement["center"])
		var extent: Vector2 = placement["size"] * scale
		var box := Rect2(
			center - extent * 0.5,
			Vector2(maxf(2.0, extent.x), maxf(2.0, extent.y))
		)
		draw_rect(box, _kind_color(str(placement["kind"])), true)

	if not _camera.is_empty():
		draw_colored_polygon(camera_cone(), CONE_COLOR)
		draw_circle(camera_marker(), MARKER_RADIUS, CAMERA_COLOR)

	draw_rect(outer, BORDER, false, 2.0)


func _kind_color(kind: String) -> Color:
	match kind:
		KIND_HOME:
			return HOME_COLOR
		KIND_WORK:
			return WORK_COLOR
		_:
			return CIVIC_COLOR
