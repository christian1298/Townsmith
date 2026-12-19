extends Node3D

## Read-only bus stop post and rider marker overlay (docs/100, docs/101, docs/02).
##
## One small post is drawn at every snapped stop cell of every transit line and
## one rider capsule per line moves deterministically along the line polyline:
## `phase = fmod(game_seconds, headway_s) / headway_s`. Reduced motion pins the
## phase to a fixed constant so the marker never moves between ticks.
##
## The overlay only reads the bridge payloads `transit_state()` and
## `transit_lines()`; it never calls a mutator, advances the simulation, or
## touches a save. Geometry is a pair of pooled MultiMeshes, one for stop posts
## and one for rider capsules, with CPU-side mirrors because headless MultiMesh
## reads back black.

const OverlayPalette = preload("res://overlay_palette.gd")

const COLOR_LINES := [
	Color(0.95, 0.35, 0.32),
	Color(0.25, 0.72, 0.95),
	Color(0.98, 0.78, 0.25),
	Color(0.45, 0.85, 0.45),
	Color(0.75, 0.5, 0.95),
	Color(0.95, 0.55, 0.85),
	Color(0.3, 0.85, 0.8),
	Color(0.95, 0.65, 0.35),
]

const MAX_STOPS := 4096
const MAX_LINES := 1024
const REDUCED_RIDER_PHASE := 0.25

const STOP_POST_SIZE := Vector3(0.32, 1.6, 0.32)
const STOP_POST_LIFT_M := 0.8
const RIDER_RADIUS_M := 0.24
const RIDER_HEIGHT_M := 0.95
const RIDER_LIFT_M := 0.85

const STATE_OFF := "off"
const STATE_OK := "ok"
const STATE_EMPTY := "empty"
const STATE_UNAVAILABLE := "unavailable"

const LEGEND_KEY := "base.ui.bus_markers.legend"
const EMPTY_KEY := "base.ui.bus_markers.empty"
const OFF_KEY := "base.ui.bus_markers.off"
const UNAVAILABLE_KEY := "base.ui.bus_markers.unavailable"
const A11Y_KEY := "base.ui.bus_markers.a11y"

var _i18n
var _enabled := false
var _state: Dictionary = {}
var _stops: Array[Dictionary] = []
var _riders: Array[Dictionary] = []
var _stop_colors: Array[Color] = []
var _rider_colors: Array[Color] = []
var _stop_pool: MultiMeshInstance3D
var _rider_pool: MultiMeshInstance3D
var _stop_material: StandardMaterial3D
var _rider_material: StandardMaterial3D
var _stop_mesh: BoxMesh
var _rider_mesh: CapsuleMesh
var _palette_mode := "off"


func configure(i18n) -> void:
	_i18n = i18n


## Re-skin existing stop posts and riders for a colour mode without reading
## the bridge; no transit, placement, or save state changes.
func set_palette_mode(mode) -> String:
	_palette_mode = OverlayPalette.sanitize_mode(mode)
	_stop_colors.clear()
	for index in _stops.size():
		var entry: Dictionary = _stops[index]
		var color := line_color(int(entry.get("line_id", -1)))
		entry["color"] = color
		_stop_colors.append(color)
	_rider_colors.clear()
	for index in _riders.size():
		var entry: Dictionary = _riders[index]
		var color := line_color(int(entry.get("line_id", -1)))
		entry["color"] = color
		_rider_colors.append(color)
	_apply_pools()
	return _palette_mode


func palette_mode() -> String:
	return _palette_mode


func is_enabled() -> bool:
	return _enabled


func set_enabled(value: bool) -> bool:
	_enabled = value
	visible = value
	if not value:
		_clear_pools()
	return _enabled


func toggle() -> bool:
	return set_enabled(not _enabled)


func state() -> Dictionary:
	return _state.duplicate()


func marker_count() -> int:
	return _stops.size() + _riders.size()


func stop_count() -> int:
	return _stops.size()


func rider_count() -> int:
	return _riders.size()


func stop_markers() -> Array:
	return _stops.duplicate(true)


func rider_markers() -> Array:
	return _riders.duplicate(true)


func rider_positions() -> Array:
	var out: Array = []
	for rider in _riders:
		out.append(rider.get("position", Vector3.ZERO))
	return out


func stop_colors() -> Array[Color]:
	return _stop_colors.duplicate()


func rider_colors() -> Array[Color]:
	return _rider_colors.duplicate()


func geometry_state() -> Dictionary:
	return {
		"state": _state.duplicate(),
		"stop_count": _stops.size(),
		"rider_count": _riders.size(),
		"marker_count": _stops.size() + _riders.size(),
		"stops": _stops.duplicate(true),
		"riders": _riders.duplicate(true),
	}


func line_color(line_id: int) -> Color:
	var palette := OverlayPalette.bus_markers(_palette_mode)
	if palette.is_empty():
		return Color.WHITE
	return palette[posmod(line_id - 1, palette.size())]


func legend_text() -> String:
	if _i18n == null:
		return ""
	var state_code := str(_state.get("state", STATE_UNAVAILABLE))
	if state_code == STATE_OFF:
		return _i18n.t(OFF_KEY)
	if state_code == STATE_UNAVAILABLE:
		return _i18n.t(UNAVAILABLE_KEY)
	if state_code == STATE_EMPTY:
		return _i18n.t(EMPTY_KEY)
	return _i18n.t(LEGEND_KEY, {
		"lines": _i18n.format_int(int(_state.get("lines", 0))),
		"stops": _i18n.format_int(int(_state.get("stops", 0))),
		"riders": _i18n.format_int(int(_state.get("riders", 0))),
	})


func legend_a11y_text() -> String:
	if _i18n == null:
		return ""
	return _i18n.t(A11Y_KEY, {"legend": legend_text()})


## Rebuild the overlay from the bridge dictionaries. Safe to call while hidden:
## the counts still reach the legend, but no instance is generated.
func refresh(
	transit_state: Dictionary,
	transit_lines: Dictionary,
	game_seconds: float,
	reduced_motion: bool,
	height_at: Callable = Callable()
) -> Dictionary:
	var state := {
		"ok": true,
		"enabled": _enabled,
		"available": false,
		"state": STATE_UNAVAILABLE,
		"lines": 0,
		"stops": 0,
		"riders": 0,
		"ridership": 0,
		"reduced_motion": reduced_motion,
		"sim_time": game_seconds,
	}

	if not _enabled:
		_stops.clear()
		_riders.clear()
		_stop_colors.clear()
		_rider_colors.clear()
		state["state"] = STATE_OFF
		_state = state
		_apply_pools()
		return _state.duplicate()

	var state_open := bool(transit_state.get("ok", false)) and bool(transit_state.get("open", false))
	var lines_open := bool(transit_lines.get("ok", false)) and bool(transit_lines.get("open", false))
	var available := state_open and lines_open
	if not available:
		_stops.clear()
		_riders.clear()
		_stop_colors.clear()
		_rider_colors.clear()
		_state = state
		_apply_pools()
		return _state.duplicate()

	var raw_lines: Array = []
	var payload_lines = transit_lines.get("lines", [])
	if payload_lines is Array:
		raw_lines = payload_lines.duplicate()
	raw_lines.sort_custom(func(a, b) -> bool:
		return int((a as Dictionary).get("id", 0)) < int((b as Dictionary).get("id", 0)))
	if raw_lines.size() > MAX_LINES:
		raw_lines = raw_lines.slice(0, MAX_LINES)
	state["available"] = true
	state["ridership"] = int(transit_state.get("riders", 0))
	if raw_lines.is_empty():
		_stops.clear()
		_riders.clear()
		_stop_colors.clear()
		_rider_colors.clear()
		state["state"] = STATE_EMPTY
		_state = state
		_apply_pools()
		return _state.duplicate()

	var stops: Array[Dictionary] = []
	var riders: Array[Dictionary] = []
	var stop_colors: Array[Color] = []
	var rider_colors: Array[Color] = []
	for raw in raw_lines:
		if not (raw is Dictionary):
			continue
		var line: Dictionary = raw
		var line_id := int(line.get("id", -1))
		if line_id < 0:
			continue
		var color := line_color(line_id)
		var cells := _line_cells(line)
		if cells.size() < 2:
			continue
		var ground_points: Array[Vector3] = []
		for index in cells.size():
			if stops.size() >= MAX_STOPS:
				break
			var cell: Vector2i = cells[index]
			var ground := _sample_height(height_at, cell)
			ground_points.append(Vector3(float(cell.x), ground, float(cell.y)))
			stops.append({
				"line_id": line_id,
				"index": index,
				"cell": cell,
				"position": Vector3(
					float(cell.x), ground + STOP_POST_LIFT_M, float(cell.y)
				),
				"color": color,
			})
			stop_colors.append(color)
		if ground_points.is_empty():
			continue
		var headway := maxf(float(line.get("headway_s", 600)), 1.0)
		var phase := REDUCED_RIDER_PHASE
		if not reduced_motion:
			phase = fposmod(game_seconds, headway) / headway
		var ground_pos := _polyline_position(ground_points, phase)
		var rider_pos := Vector3(
			ground_pos.x, ground_pos.y + RIDER_LIFT_M, ground_pos.z
		)
		riders.append({
			"line_id": line_id,
			"phase": phase,
			"headway_s": headway,
			"position": rider_pos,
			"color": color,
		})
		rider_colors.append(color)

	_stops = stops
	_riders = riders
	_stop_colors = stop_colors
	_rider_colors = rider_colors
	state["lines"] = raw_lines.size()
	state["stops"] = stops.size()
	state["riders"] = riders.size()
	state["state"] = STATE_OK if not stops.is_empty() else STATE_EMPTY
	_state = state
	_apply_pools()
	return _state.duplicate()


func _line_cells(line: Dictionary) -> Array[Vector2i]:
	var raw_stops = line.get("stops", PackedInt32Array())
	var values: Array = []
	if raw_stops is PackedInt32Array:
		var packed: PackedInt32Array = raw_stops
		for value in packed:
			values.append(int(value))
	elif raw_stops is Array:
		values = raw_stops
	var cells: Array[Vector2i] = []
	var count := values.size() / 2
	for index in count:
		var x := int(values[index * 2])
		var z := int(values[index * 2 + 1])
		cells.append(Vector2i(x, z))
	return cells


func _sample_height(height_at: Callable, cell: Vector2i) -> float:
	if not height_at.is_valid():
		return 0.0
	var value = height_at.call(float(cell.x), float(cell.y))
	if value is float or value is int:
		return float(value)
	return 0.0


func _polyline_position(points: Array[Vector3], phase: float) -> Vector3:
	if points.is_empty():
		return Vector3.ZERO
	if points.size() == 1:
		return points[0]
	var total := 0.0
	for index in range(1, points.size()):
		total += points[index - 1].distance_to(points[index])
	if total <= 0.0001:
		return points[0]
	var target := clampf(phase, 0.0, 1.0) * total
	var walked := 0.0
	for index in range(1, points.size()):
		var segment := points[index - 1].distance_to(points[index])
		if segment > 0.0 and walked + segment >= target:
			var t := (target - walked) / segment
			return points[index - 1].lerp(points[index], t)
		walked += segment
	return points[points.size() - 1]


func _ensure_stop_material() -> void:
	if _stop_material != null:
		return
	_stop_material = StandardMaterial3D.new()
	_stop_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_stop_material.vertex_color_use_as_albedo = true
	_stop_material.cull_mode = BaseMaterial3D.CULL_DISABLED


func _ensure_rider_material() -> void:
	if _rider_material != null:
		return
	_rider_material = StandardMaterial3D.new()
	_rider_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_rider_material.vertex_color_use_as_albedo = true


func _ensure_stop_pool() -> MultiMeshInstance3D:
	if _stop_pool != null and is_instance_valid(_stop_pool):
		return _stop_pool
	_ensure_stop_material()
	_stop_mesh = BoxMesh.new()
	_stop_mesh.size = STOP_POST_SIZE
	var multimesh := MultiMesh.new()
	multimesh.mesh = _stop_mesh
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.instance_count = 0
	multimesh.visible_instance_count = 0
	_stop_pool = MultiMeshInstance3D.new()
	_stop_pool.name = "BusStopPosts"
	_stop_pool.multimesh = multimesh
	_stop_pool.material_override = _stop_material
	_stop_pool.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_stop_pool)
	return _stop_pool


func _ensure_rider_pool() -> MultiMeshInstance3D:
	if _rider_pool != null and is_instance_valid(_rider_pool):
		return _rider_pool
	_ensure_rider_material()
	_rider_mesh = CapsuleMesh.new()
	_rider_mesh.radius = RIDER_RADIUS_M
	_rider_mesh.height = RIDER_HEIGHT_M
	var multimesh := MultiMesh.new()
	multimesh.mesh = _rider_mesh
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.instance_count = 0
	multimesh.visible_instance_count = 0
	_rider_pool = MultiMeshInstance3D.new()
	_rider_pool.name = "BusRiders"
	_rider_pool.multimesh = multimesh
	_rider_pool.material_override = _rider_material
	_rider_pool.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_rider_pool)
	return _rider_pool


func _clear_pools() -> void:
	if _stop_pool != null and is_instance_valid(_stop_pool):
		_stop_pool.visible = false
		_stop_pool.multimesh.visible_instance_count = 0
	if _rider_pool != null and is_instance_valid(_rider_pool):
		_rider_pool.visible = false
		_rider_pool.multimesh.visible_instance_count = 0


func _apply_pools() -> void:
	if _stops.is_empty():
		_clear_pools_stop()
	else:
		var pool := _ensure_stop_pool()
		pool.visible = _enabled
		var multimesh := pool.multimesh
		if multimesh.instance_count < _stops.size():
			multimesh.instance_count = _stops.size()
		multimesh.visible_instance_count = _stops.size()
		for index in _stops.size():
			var entry: Dictionary = _stops[index]
			var color: Color = entry.get("color", Color.WHITE)
			multimesh.set_instance_transform(
				index,
				Transform3D(Basis.IDENTITY, entry.get("position", Vector3.ZERO))
			)
			multimesh.set_instance_color(index, color)
	if _riders.is_empty():
		_clear_pools_rider()
	else:
		var pool := _ensure_rider_pool()
		pool.visible = _enabled
		var multimesh := pool.multimesh
		if multimesh.instance_count < _riders.size():
			multimesh.instance_count = _riders.size()
		multimesh.visible_instance_count = _riders.size()
		for index in _riders.size():
			var entry: Dictionary = _riders[index]
			var color: Color = entry.get("color", Color.WHITE)
			multimesh.set_instance_transform(
				index,
				Transform3D(Basis.IDENTITY, entry.get("position", Vector3.ZERO))
			)
			multimesh.set_instance_color(index, color)


func _clear_pools_stop() -> void:
	if _stop_pool != null and is_instance_valid(_stop_pool):
		_stop_pool.visible = false
		_stop_pool.multimesh.visible_instance_count = 0


func _clear_pools_rider() -> void:
	if _rider_pool != null and is_instance_valid(_rider_pool):
		_rider_pool.visible = false
		_rider_pool.multimesh.visible_instance_count = 0
