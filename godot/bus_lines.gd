extends Node3D

## Bus line overlay for the Mayor bus tool (docs/100 B-54, docs/101).
##
## Draws committed transit lines as colored ribbons with named stop discs and
## the pending polyline/stops/cursor while the player paints a new line. All
## geometry is rebuilt from the read-only bridge payloads
## (`transit_lines()`, `transit_state()`) plus the shell's pending stop cells;
## the overlay never mutates a store, treasury, or save. CPU-side mirrors of
## every segment/marker/colour let the headless smoke assert the exact drawing
## without a graphics device.

const OverlayPalette = preload("res://overlay_palette.gd")

const LINE_PALETTE: Array[Color] = [
	Color(0.18, 0.78, 0.86),
	Color(0.98, 0.62, 0.20),
	Color(0.78, 0.46, 0.98),
	Color(0.95, 0.40, 0.56),
	Color(0.52, 0.86, 0.36),
	Color(0.38, 0.58, 1.0),
]
const RIBBON_LIFT_M := 0.42
const RIBBON_WIDTH_M := 0.85
const RIBBON_HEIGHT_M := 0.22
const STOP_LIFT_M := 0.30
const STOP_RADIUS_M := 1.20
const STOP_HEIGHT_M := 0.28
const MARKER_LABEL_LIFT_M := 3.2
const GHOST_LIFT_M := 0.50
const GHOST_COLOR := Color(1.0, 0.86, 0.28, 0.72)
const GHOST_CURSOR_VALID := Color(1.0, 0.96, 0.55, 0.90)
const GHOST_CURSOR_INVALID := Color(1.0, 0.32, 0.26, 0.90)
const REMOVE_COLOR := Color(1.0, 0.26, 0.20, 0.88)
const MAX_DRAWN_STOPS := 4096

const STATE_CLOSED := "closed"
const STATE_OK := "ok"
const STATE_EMPTY := "empty"

var _i18n
var _core
var _seed := 2026
var _committed_root: Node3D
var _ghost_root: Node3D
var _highlight_root: Node3D
var _materials: Dictionary = {}
var _mesh_cache: Dictionary = {}

var _lines: Array[Dictionary] = []
var _ribbons: Array[Dictionary] = []
var _markers: Array[Dictionary] = []
var _colors: Array[Color] = []
var _state: Dictionary = {}
var _ghost_stops: Array[Dictionary] = []
var _ghost_ribbons: Array[Dictionary] = []
var _ghost_colors: Array[Color] = []
var _cursor: Dictionary = {}
var _remove: Dictionary = {}
var _remove_nodes: Array[Node3D] = []
var _palette_mode := "off"
var _last_committed_payload: Dictionary = {}
var _ghost_input_stops: Array[Vector2i] = []
var _ghost_input_cursor := Vector2i(-999999, -999999)
var _ghost_input_valid := false
var _ghost_input_has_cursor := false


func configure(core, seed: int, i18n) -> void:
	_core = core
	_seed = seed
	_i18n = i18n
	if _committed_root == null:
		_committed_root = Node3D.new()
		_committed_root.name = "Committed"
		add_child(_committed_root)
	if _ghost_root == null:
		_ghost_root = Node3D.new()
		_ghost_root.name = "Ghost"
		add_child(_ghost_root)
	if _highlight_root == null:
		_highlight_root = Node3D.new()
		_highlight_root.name = "RemoveHighlight"
		add_child(_highlight_root)


## Deterministic per-line colour: ids 1..N cycle the mode's fixed palette.
func line_color(line_id: int) -> Color:
	var palette := OverlayPalette.transit_lines(_palette_mode)
	if palette.is_empty():
		return Color(0.7, 0.7, 0.7)
	var index := (maxi(line_id, 1) - 1) % palette.size()
	return palette[index]


## Re-skin committed/ghost/remove geometry for a colour mode from the last
## read-only payload; never touches the bridge, save, or checksum.
func set_palette_mode(mode) -> String:
	_palette_mode = OverlayPalette.sanitize_mode(mode)
	var remove_line := int(_remove.get("line_id", -1))
	var remove_stop := int(_remove.get("stop_index", -1))
	if not _last_committed_payload.is_empty():
		refresh_committed(_last_committed_payload)
		if remove_line >= 0:
			set_remove_highlight(remove_line, remove_stop)
	refresh_ghost(
		_ghost_input_stops, _ghost_input_cursor, _ghost_input_valid,
		_ghost_input_has_cursor
	)
	return _palette_mode


func palette_mode() -> String:
	return _palette_mode


func state() -> Dictionary:
	return _state.duplicate(true)


func lines() -> Array[Dictionary]:
	return _lines.duplicate(true)


func ribbons() -> Array[Dictionary]:
	return _ribbons.duplicate(true)


func markers() -> Array[Dictionary]:
	return _markers.duplicate(true)


func colors() -> Array[Color]:
	return _colors.duplicate()


func line_count() -> int:
	return _lines.size()


func ribbon_count() -> int:
	return _ribbons.size()


func marker_count() -> int:
	return _markers.size()


func marker_names() -> PackedStringArray:
	var names := PackedStringArray()
	for marker in _markers:
		names.append(str(marker.get("label", "")))
	return names


func marker_cells() -> Array:
	var cells: Array = []
	for marker in _markers:
		cells.append(marker.get("cell", Vector2i.ZERO))
	return cells


func ghost_stops() -> Array[Dictionary]:
	return _ghost_stops.duplicate(true)


func ghost_ribbons() -> Array[Dictionary]:
	return _ghost_ribbons.duplicate(true)


func ghost_colors() -> Array[Color]:
	return _ghost_colors.duplicate()


func ghost_stop_count() -> int:
	return _ghost_stops.size()


func ghost_ribbon_count() -> int:
	return _ghost_ribbons.size()


func ghost_cursor() -> Dictionary:
	return _cursor.duplicate(true)


func remove_state() -> Dictionary:
	return _remove.duplicate(true)


## Rebuild committed geometry from `core.transit_lines()`. Returns the overlay
## state summary (`lines`, `stops`, `ribbons`, `markers`, `checksum`, `state`).
func refresh_committed(payload: Dictionary) -> Dictionary:
	_last_committed_payload = payload.duplicate(true)
	_clear_root(_committed_root)
	_lines.clear()
	_ribbons.clear()
	_markers.clear()
	_colors.clear()
	var state := {
		"ok": bool(payload.get("ok", false)),
		"open": bool(payload.get("open", false)),
		"state": STATE_CLOSED,
		"lines": 0,
		"stops": 0,
		"ribbons": 0,
		"markers": 0,
		"checksum": str(payload.get("checksum", "0000000000000000")),
	}
	if not bool(payload.get("ok", false)) or not bool(payload.get("open", false)):
		_state = state
		_clear_highlight()
		return _state.duplicate(true)
	var raw_lines: Array = payload.get("lines", [])
	var sorted := raw_lines.duplicate()
	sorted.sort_custom(func(a, b) -> bool:
		return int(a.get("id", 0)) < int(b.get("id", 0)))
	var drawn_stops := 0
	for raw in sorted:
		if not (raw is Dictionary):
			continue
		var line: Dictionary = raw
		var id := int(line.get("id", -1))
		if id < 0:
			continue
		var flat: PackedInt32Array = line.get("stops", PackedInt32Array())
		var cells: Array[Vector2i] = []
		var pair_count := int(flat.size() / 2)
		for index in pair_count:
			cells.append(Vector2i(flat[index * 2], flat[index * 2 + 1]))
		if cells.size() < 2:
			continue
		var color := line_color(id)
		_lines.append({
			"id": id,
			"name": str(line.get("name", "")),
			"label": str(line.get("label", "")),
			"stops": cells,
			"capacity": int(line.get("capacity", 0)),
			"headway_s": int(line.get("headway_s", 0)),
			"fare": float(line.get("fare", 0.0)),
			"checksum": str(line.get("checksum", "")),
			"color": color,
		})
		state["lines"] = int(state.get("lines", 0)) + 1
		for index in range(1, cells.size()):
			if _ribbons.size() >= MAX_DRAWN_STOPS:
				break
			var from_cell: Vector2i = cells[index - 1]
			var to_cell: Vector2i = cells[index]
			_ribbons.append({
				"line_id": id,
				"from": from_cell,
				"to": to_cell,
				"color": color,
			})
			_colors.append(color)
			_add_ribbon_node(_committed_root, from_cell, to_cell, color, RIBBON_LIFT_M, RIBBON_WIDTH_M)
		for index in cells.size():
			if _markers.size() >= MAX_DRAWN_STOPS:
				break
			var cell: Vector2i = cells[index]
			var label_text := _marker_label(id, index + 1)
			var point := _ground_point(cell, STOP_LIFT_M)
			_add_stop_node(_committed_root, cell, color, STOP_LIFT_M, STOP_RADIUS_M)
			_add_label_node(_committed_root, cell, label_text, color)
			_markers.append({
				"line_id": id,
				"index": index + 1,
				"cell": cell,
				"position": point,
				"label": label_text,
				"color": color,
			})
			drawn_stops += 1
			state["stops"] = int(state.get("stops", 0)) + 1
	state["ribbons"] = _ribbons.size()
	state["markers"] = _markers.size()
	state["state"] = STATE_OK if _lines.size() > 0 else STATE_EMPTY
	_state = state
	_clear_highlight()
	return _state.duplicate(true)


## Rebuild the pending ghost polyline, stop discs, and cursor preview.
## `stops` are snapped road cells; `cursor_cell` uses `Vector2i(-999999, -999999)`
## when there is no cursor; `cursor_valid` paints the cursor green/amber vs red.
func refresh_ghost(
	stops: Array[Vector2i],
	cursor_cell: Vector2i,
	cursor_valid: bool,
	has_cursor: bool = true
) -> Dictionary:
	_ghost_input_stops = stops.duplicate()
	_ghost_input_cursor = cursor_cell
	_ghost_input_valid = cursor_valid
	_ghost_input_has_cursor = has_cursor
	var ghost_colors := OverlayPalette.bus_ghost(_palette_mode)
	var ghost_color: Color = ghost_colors["ghost"]
	var cursor_valid_color: Color = ghost_colors["cursor_valid"]
	var cursor_invalid_color: Color = ghost_colors["cursor_invalid"]
	_clear_root(_ghost_root)
	_ghost_stops.clear()
	_ghost_ribbons.clear()
	_ghost_colors.clear()
	_cursor = {}
	var state := {
		"stops": stops.size(),
		"ribbons": 0,
		"cursor": {},
		"colors": [],
	}
	var count := mini(stops.size(), MAX_DRAWN_STOPS)
	for index in count:
		var cell: Vector2i = stops[index]
		_add_stop_node(_ghost_root, cell, ghost_color, GHOST_LIFT_M, STOP_RADIUS_M * 0.85)
		_ghost_colors.append(ghost_color)
		_ghost_stops.append({
			"index": index + 1,
			"cell": cell,
			"position": _ground_point(cell, GHOST_LIFT_M),
			"color": ghost_color,
		})
	for index in range(1, count):
		var from_cell: Vector2i = stops[index - 1]
		var to_cell: Vector2i = stops[index]
		_add_ribbon_node(_ghost_root, from_cell, to_cell, ghost_color, GHOST_LIFT_M, RIBBON_WIDTH_M)
		_ghost_colors.append(ghost_color)
		_ghost_ribbons.append({
			"from": from_cell,
			"to": to_cell,
			"color": ghost_color,
		})
	if has_cursor and cursor_cell.x != -999999 and cursor_cell.y != -999999:
		var cursor_color := cursor_valid_color if cursor_valid else cursor_invalid_color
		_add_stop_node(_ghost_root, cursor_cell, cursor_color, GHOST_LIFT_M, STOP_RADIUS_M * 0.7)
		_ghost_colors.append(cursor_color)
		if count > 0 and cursor_valid:
			var last_cell: Vector2i = stops[count - 1]
			if last_cell != cursor_cell:
				_add_ribbon_node(
					_ghost_root, last_cell, cursor_cell, ghost_color,
					GHOST_LIFT_M, RIBBON_WIDTH_M * 0.6
				)
				_ghost_colors.append(ghost_color)
		_cursor = {
			"cell": cursor_cell,
			"valid": cursor_valid,
			"color": cursor_color,
			"position": _ground_point(cursor_cell, GHOST_LIFT_M),
		}
	state["ribbons"] = _ghost_ribbons.size()
	state["cursor"] = _cursor.duplicate(true)
	var color_names := PackedStringArray()
	for color in _ghost_colors:
		color_names.append(color.to_html(true))
	state["colors"] = color_names
	return state


## Red highlight over the aimed committed line (all stops) or one stop.
func set_remove_highlight(line_id: int, stop_index: int = -1) -> Dictionary:
	_clear_highlight()
	_remove = {}
	if line_id < 0:
		return _remove.duplicate(true)
	var line := _line_by_id(line_id)
	if line.is_empty():
		return _remove.duplicate(true)
	var cells: Array = line.get("stops", [])
	var remove_color: Color = OverlayPalette.bus_ghost(_palette_mode)["remove"]
	_remove = {
		"active": true,
		"line_id": line_id,
		"stop_index": stop_index,
		"cells": [],
	}
	var highlighted: Array = []
	for index in cells.size():
		var cell: Vector2i = cells[index]
		if stop_index >= 0 and index != stop_index - 1:
			continue
		_add_stop_node(_highlight_root, cell, remove_color, GHOST_LIFT_M, STOP_RADIUS_M * 1.35)
		highlighted.append(cell)
	if highlighted.is_empty() and cells.size() > 0:
		var cell: Vector2i = cells[0]
		_add_stop_node(_highlight_root, cell, remove_color, GHOST_LIFT_M, STOP_RADIUS_M * 1.35)
		highlighted.append(cell)
	_remove["cells"] = highlighted
	return _remove.duplicate(true)


func clear_ghost() -> void:
	refresh_ghost([], Vector2i(-999999, -999999), false, false)


func _clear_highlight() -> void:
	_clear_root(_highlight_root)
	_remove_nodes.clear()
	_remove = {}


func _line_by_id(line_id: int) -> Dictionary:
	for line in _lines:
		if int(line.get("id", -1)) == line_id:
			return line
	return {}


func _marker_label(line_id: int, stop_number: int) -> String:
	if _i18n != null:
		return str(_i18n.t("base.ui.bus.stop_marker", {
			"line": _i18n.format_int(line_id),
			"stop": _i18n.format_int(stop_number),
		}))
	return "Line %d · Stop %d" % [line_id, stop_number]


func _clear_root(root: Node3D) -> void:
	if root == null:
		return
	for child in root.get_children():
		root.remove_child(child)
		child.queue_free()


func _ground_height(cell: Vector2i) -> float:
	if _core != null:
		var height: float = _core.world_height_at(_seed, float(cell.x), float(cell.y))
		if height >= 0.0:
			return height
	return 0.0


func _ground_point(cell: Vector2i, lift: float) -> Vector3:
	return Vector3(float(cell.x), _ground_height(cell) + lift, float(cell.y))


func _color_material(color: Color, unshaded := true) -> StandardMaterial3D:
	var key := color.to_html(true) + ("_u" if unshaded else "_s")
	if _materials.has(key):
		return _materials[key] as StandardMaterial3D
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = color
	if unshaded:
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_materials[key] = material
	return material


func _stop_mesh(radius: float) -> CylinderMesh:
	var key := "stop:%.3f" % radius
	if _mesh_cache.has(key):
		return _mesh_cache[key] as CylinderMesh
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = STOP_HEIGHT_M
	mesh.radial_segments = 12
	mesh.rings = 1
	_mesh_cache[key] = mesh
	return mesh


func _add_stop_node(
	root: Node3D,
	cell: Vector2i,
	color: Color,
	lift: float,
	radius: float
) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = _stop_mesh(radius)
	node.material_override = _color_material(color)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.position = _ground_point(cell, lift)
	root.add_child(node)
	return node


func _add_ribbon_node(
	root: Node3D,
	from_cell: Vector2i,
	to_cell: Vector2i,
	color: Color,
	lift: float,
	width: float
) -> MeshInstance3D:
	var from_point := _ground_point(from_cell, lift)
	var to_point := _ground_point(to_cell, lift)
	var delta := to_point - from_point
	var length := Vector2(delta.x, delta.z).length()
	var node := MeshInstance3D.new()
	if length > 0.001:
		var box := BoxMesh.new()
		box.size = Vector3(length, RIBBON_HEIGHT_M, width)
		node.mesh = box
		node.material_override = _color_material(color)
		node.position = (from_point + to_point) * 0.5
		node.rotation.y = atan2(-delta.z, delta.x)
	else:
		node.mesh = _stop_mesh(maxf(width * 0.5, 0.25))
		node.material_override = _color_material(color)
		node.position = from_point
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(node)
	return node


func _add_label_node(
	root: Node3D,
	cell: Vector2i,
	text: String,
	color: Color
) -> Label3D:
	var label := Label3D.new()
	label.text = text
	label.font_size = 40
	label.pixel_size = 0.02
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.shaded = false
	label.modulate = color.lightened(0.35)
	label.outline_modulate = Color(0.03, 0.05, 0.07, 0.95)
	label.outline_size = 8
	label.fixed_size = false
	label.position = Vector3(
		float(cell.x),
		_ground_height(cell) + MARKER_LABEL_LIFT_M,
		float(cell.y)
	)
	root.add_child(label)
	return label
