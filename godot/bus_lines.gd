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
const Design = preload("res://ui_theme.gd")
const UiTruncation = preload("res://ui_truncation.gd")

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

## Read-only lines overview (Copy / Export TSV) bounds and display cap.
const A11Y_LIVE_POLITE := 1
const A11Y_TEXT_MAX := 120
const A11Y_STATUS_LIMIT := 160
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "bus_lines_overview.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const EXPORT_DASH := "—"
const MAX_OVERVIEW_ROWS := 64

## Session-only overview sort: Default keeps the historical ascending-id
## order; the other modes rank the modeled per-line fields.
const SORT_DEFAULT := "default"
const SORT_NAME := "name"
const SORT_STOPS := "stops"
const SORT_LENGTH := "length"
const SORT_ORDER: Array[String] = [SORT_DEFAULT, SORT_NAME, SORT_STOPS, SORT_LENGTH]
const SORT_KEYS := {
	"default": ["base.ui.bus.lines.sort.default", "Default"],
	"name": ["base.ui.bus.lines.sort.name", "Name"],
	"stops": ["base.ui.bus.lines.sort.stops", "Stops"],
	"length": ["base.ui.bus.lines.sort.length", "Length"],
}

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

var _transit_state: Dictionary = {}
var _overview_root: Control
var _overview_panel: PanelContainer
var _overview_title: Label
var _overview_subtitle: Label
var _overview_summary: Label
var _overview_scroll: ScrollContainer
var _overview_rows_box: VBoxContainer
var _overview_empty: Label
var _overview_overflow: Label
var _overview_hint: Label
var _overview_status: Label
var _overview_action_bar: HBoxContainer
var _overview_sort_button: Button
var _overview_copy_button: Button
var _overview_export_button: Button
var _overview_close_button: Button
var _overview_a11y: Label
var _overview_open := false
var _overview_controls: Dictionary = {}
var _sort_mode := SORT_DEFAULT
var _overview_status_text := ""
var _last_announcement := ""
var _last_announcement_kind := ""
var _suppress_focus_announce := false
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES
var _clipboard_writer := Callable()
var _copy_requests := 0
var _export_requests := 0
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}


func _ready() -> void:
	_build_overview_ui()
	_apply_overview_labels()
	_refresh_overview()
	if not visibility_changed.is_connected(_sync_overview_visibility):
		visibility_changed.connect(_sync_overview_visibility)


## Photo mode and other host hides set the overlay invisible; keep the overview
## subtree in step without discarding its open state or focus ring.
func _sync_overview_visibility() -> void:
	if _overview_root != null:
		_overview_root.visible = _overview_open and visible


func configure(core, seed: int, i18n) -> void:
	_core = core
	_seed = seed
	_i18n = i18n
	if _overview_panel != null:
		_apply_overview_labels()
		_refresh_overview()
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
		_refresh_overview()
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
			"raw": line.duplicate(true),
			"source_index": _lines.size(),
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
	_refresh_overview()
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


# --- Read-only lines overview (Copy / Export TSV) --------------------------

## Optional aggregate transit report for the overview summary. Presentation
## only: stores a copy of the read-only payload.
func set_transit_state(payload: Dictionary) -> void:
	_transit_state = payload.duplicate(true)
	_refresh_overview()


func overview_panel() -> PanelContainer:
	return _overview_panel


func overview_open() -> bool:
	return _overview_open


func overview_visible() -> bool:
	return _overview_root != null and _overview_root.visible


func overview_row_count() -> int:
	return _overview_rows_box.get_child_count() if _overview_rows_box != null else 0


func overview_row_texts() -> PackedStringArray:
	var texts := PackedStringArray()
	if _overview_rows_box == null:
		return texts
	for child in _overview_rows_box.get_children():
		texts.append(str((child as Label).text))
	return texts


func overview_row_tooltip(index: int) -> String:
	var rows: Array = _overview_rows_box.get_children() if _overview_rows_box != null else []
	if index < 0 or index >= rows.size():
		return ""
	return (rows[index] as Label).tooltip_text


func overview_row_truncated(index: int) -> bool:
	var rows: Array = _overview_rows_box.get_children() if _overview_rows_box != null else []
	if index < 0 or index >= rows.size():
		return false
	return bool((rows[index] as Label).get_meta("bus_row_truncated", false))


func overview_row_a11y_description(index: int) -> String:
	var rows: Array = _overview_rows_box.get_children() if _overview_rows_box != null else []
	if index < 0 or index >= rows.size():
		return ""
	return str((rows[index] as Label).accessibility_description)


func overview_overflow_text() -> String:
	return _overview_overflow.text if _overview_overflow != null else ""


func overview_status_text() -> String:
	return _overview_status_text


func overview_last_announcement() -> String:
	return _last_announcement


func overview_last_announcement_kind() -> String:
	return _last_announcement_kind


func overview_focused_id() -> String:
	return focused_overview_id()


func overview_action_ids() -> Array:
	return _overview_ring_ids().duplicate()


func overview_action_text(id: String) -> String:
	var control = _overview_controls.get(id, null)
	return (control as Button).text if control != null else ""


func overview_action_disabled(id: String) -> bool:
	var control = _overview_controls.get(id, null)
	return (control as Button).disabled if control != null else true


# --- Overview sort ---------------------------------------------------------

func sort_modes() -> Array:
	return SORT_ORDER.duplicate()


func sort_mode() -> String:
	return _sort_mode


func sort_button() -> Button:
	return _overview_sort_button


func sort_text() -> String:
	return _overview_sort_button.text if _overview_sort_button != null else ""


func sort_a11y_name() -> String:
	return str(_overview_sort_button.accessibility_name) \
		if _overview_sort_button != null else ""


func sort_a11y_description() -> String:
	return str(_overview_sort_button.accessibility_description) \
		if _overview_sort_button != null else ""


func has_sort_focus() -> bool:
	return _overview_sort_button != null and _overview_sort_button.has_focus()


## True while sorting can change the overview: open, visible, modeled lines.
func sort_available() -> bool:
	return _overview_sort_button != null and not _overview_sort_button.disabled \
		and _overview_open and _has_export_model() and is_visible_in_tree()


func focus_sort() -> bool:
	if not sort_available():
		return false
	return focus_overview_action("sort")


## Cycle the session-only overview order (Default -> Name -> Stops -> Length),
## keeping focus on the Sort control and reordering both the displayed rows and
## the Copy/Export model through the shared `_sorted_lines()` order.
func cycle_sort(step: int = 1) -> bool:
	if not sort_available():
		return false
	var current := maxi(0, SORT_ORDER.find(_sort_mode))
	return select_sort(str(SORT_ORDER[posmod(current + step, SORT_ORDER.size())]))


## Select a known sort mode directly; unknown codes are refused and empty
## aliases Default. Session-only: never writes a line, store, or save.
func select_sort(mode: String, announce_change: bool = true) -> bool:
	if not sort_available():
		return false
	var normalized := str(mode).strip_edges().to_lower()
	if normalized.is_empty():
		normalized = SORT_DEFAULT
	if not SORT_ORDER.has(normalized):
		return false
	_sort_mode = normalized
	_refresh_overview()
	if announce_change:
		_announce(_sort_announcement(), "sort")
	return true


func set_sort_mode(mode: String, announce_change: bool = true) -> bool:
	return select_sort(mode, announce_change)


## Reset to Default without touching focus unless the reorder drops it.
func reset_sort(announce_change: bool = false) -> void:
	_sort_mode = SORT_DEFAULT
	_refresh_overview()
	if announce_change and _has_export_model() and is_visible_in_tree():
		_announce(_sort_announcement(), "sort")


func overview_live_region() -> Label:
	return _overview_a11y


func uses_tween() -> bool:
	return false


func open_instant() -> bool:
	return true


func copy_requests() -> int:
	return _copy_requests


func export_requests() -> int:
	return _export_requests


func last_copied_text() -> String:
	return _last_copied_text


func last_exported_text() -> String:
	return _last_exported_text


func last_export_path() -> String:
	return _last_export_path


func last_copy_result() -> Dictionary:
	return _last_copy_result.duplicate(true)


func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


## Clipboard seam for headless tests: a callable receives the exact text and
## returns whether the write succeeded. Empty restores the DisplayServer path.
func set_clipboard_writer(writer: Callable) -> void:
	_clipboard_writer = writer


func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds; non-positive values restore the shipped
## 1,024-row / 1 MiB constants.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(EXPORT_FILENAME)


## Open the read-only overview. Focus lands on Copy when a line model exists,
## otherwise on Close. No tween: Reduced motion sees the final state instantly.
func open_overview() -> bool:
	if _overview_panel == null:
		return false
	if _overview_open:
		return true
	_overview_open = true
	_sync_overview_visibility()
	_overview_status_text = ""
	_sort_mode = SORT_DEFAULT
	_refresh_overview()
	_sync_overview_actions()
	var first := "copy" if _overview_actions_enabled() else "close"
	focus_overview_action(first, false)
	_set_overview_status(_te("base.ui.bus.lines.opened", "Bus lines overview opened."), "open")
	return true


func close_overview() -> bool:
	if not _overview_open:
		return false
	_overview_open = false
	_sync_overview_visibility()
	_release_overview_focus()
	_sync_overview_actions()
	_set_overview_status(_te("base.ui.bus.lines.closed", "Bus lines overview closed."), "close")
	return true


func toggle_overview() -> bool:
	return close_overview() if _overview_open else open_overview()


func handle_key(code: int, shift := false, ctrl := false) -> bool:
	if not _overview_open:
		return false
	if ctrl and not shift and code == KEY_C:
		copy_bus_lines()
		return true
	match code:
		KEY_ESCAPE, KEY_B:
			close_overview()
			return true
		KEY_TAB:
			return _move_overview_focus(-1 if shift else 1)
		KEY_UP:
			return _move_overview_focus(-1)
		KEY_DOWN:
			return _move_overview_focus(1)
		KEY_LEFT:
			if focused_overview_id() == "sort":
				return cycle_sort(-1)
			if _is_overview_action_focus():
				return _switch_overview_action(-1)
			return _move_overview_focus(-1)
		KEY_RIGHT:
			if focused_overview_id() == "sort":
				return cycle_sort(1)
			if _is_overview_action_focus():
				return _switch_overview_action(1)
			return _move_overview_focus(1)
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A:
			return _activate_overview_focused()
	return false


func handle_pad(action: String) -> bool:
	if not _overview_open:
		return false
	match action:
		"ui_cancel":
			close_overview()
			return true
		"ui_up":
			return _move_overview_focus(-1)
		"ui_down":
			return _move_overview_focus(1)
		"ui_left":
			if focused_overview_id() == "sort":
				return cycle_sort(-1)
			if _is_overview_action_focus():
				return _switch_overview_action(-1)
			return _move_overview_focus(-1)
		"ui_right":
			if focused_overview_id() == "sort":
				return cycle_sort(1)
			if _is_overview_action_focus():
				return _switch_overview_action(1)
			return _move_overview_focus(1)
		"ui_accept":
			return _activate_overview_focused()
	return false


func focus_overview_action(id: String, announce := true) -> bool:
	if not _overview_open:
		return false
	var control = _overview_controls.get(id, null)
	if control == null or not is_instance_valid(control):
		return false
	if not (control as Control).is_visible_in_tree() or (control as Button).disabled:
		return false
	_suppress_focus_announce = true
	(control as Control).grab_focus()
	_suppress_focus_announce = false
	if announce and (control as Control).has_focus():
		_announce(_control_text(control), "focus")
	return (control as Control).has_focus()


func focused_overview_id() -> String:
	if not _overview_open:
		return ""
	for id in _overview_ring_ids():
		var control = _overview_controls.get(id, null)
		if control != null and is_instance_valid(control) and (control as Control).has_focus():
			return str(id)
	return ""


# --- Export model ----------------------------------------------------------

func tsv_escape(value: String) -> String:
	if not (
		value.contains("\t") or value.contains("\n")
		or value.contains("\r") or value.contains("\"")
		or value.contains("\\")
	):
		return value
	var escaped := value.replace("\\", "\\\\").replace("\"", "\"\"")
	return "\"" + escaped + "\""


func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines := PackedStringArray()
	var header := PackedStringArray()
	for column in columns:
		header.append(tsv_escape(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts := PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines) + "\n"


func export_columns() -> Array:
	return [
		_te("base.ui.bus.lines.export.column.line_id", "Line ID"),
		_te("base.ui.bus.lines.export.column.name", "Name"),
		_te("base.ui.bus.lines.export.column.label", "Label"),
		_te("base.ui.bus.lines.export.column.color", "Colour"),
		_te("base.ui.bus.lines.export.column.stops", "Stops"),
		_te("base.ui.bus.lines.export.column.route_length", "Route length (m)"),
		_te("base.ui.bus.lines.export.column.capacity", "Vehicle capacity"),
		_te("base.ui.bus.lines.export.column.headway", "Headway (s)"),
		_te("base.ui.bus.lines.export.column.trips_per_day", "Trips/day"),
		_te("base.ui.bus.lines.export.column.daily_capacity", "Daily capacity"),
		_te("base.ui.bus.lines.export.column.fare", "Fare"),
		_te("base.ui.bus.lines.export.column.ridership", "Ridership"),
		_te("base.ui.bus.lines.export.column.checksum", "Checksum"),
		_te("base.ui.bus.lines.export.column.missing", "Missing"),
	]


## Every modeled line in deterministic ascending id order (ties by name,
## label, checksum, input order), independent of the overview scroll or the
## 64-row display cap. Absent fields stay `—` with an explicit reason.
func export_rows() -> Array:
	var rows: Array = []
	if not _has_export_model():
		return rows
	for line in _sorted_lines():
		rows.append(_export_line_row(line))
	return rows


func export_text() -> String:
	if not _has_export_model():
		return ""
	var summary := _export_summary_line().replace("\r", " ").replace("\n", " ")
	var table := format_tsv(export_columns(), export_rows())
	return "# " + summary + "\n" + table


## Empty error means the text fits; otherwise the honest refusal code is
## `too_many_rows` or `too_many_bytes`.
func export_within_bounds() -> Dictionary:
	if not _has_export_model() or export_rows().is_empty():
		return {"ok": false, "error": "empty"}
	if export_rows().size() > _export_max_rows:
		return {"ok": false, "error": "too_many_rows"}
	if export_text().to_utf8_buffer().size() > _export_max_bytes:
		return {"ok": false, "error": "too_many_bytes"}
	return {"ok": true, "error": ""}


## Record every modeled line as clipboard text. Headless runs report the honest
## unavailable clipboard instead of pretending a write; an injected writer
## proves the exact text without a display.
func copy_bus_lines() -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false, "status": "unavailable", "text": "", "clipboard": false,
		"written": false, "rows": 0, "reason": "",
	}
	var missing_status := _missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["reason"] = missing_status
		_last_copy_result = result
		_set_overview_status(_missing_message(missing_status, "copy"), "copy")
		return result
	var text := export_text()
	var rows := export_rows().size()
	result["ok"] = true
	result["rows"] = rows
	result["text"] = text
	var clip := _write_clipboard(text)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["status"] = "copied" if bool(clip.get("written", false)) else "unavailable"
	result["reason"] = str(clip.get("reason", ""))
	_last_copied_text = text
	_last_copy_result = result
	var message := ""
	if result["status"] == "copied":
		message = _te(
			"base.ui.bus.lines.copied", "Copied {rows} bus line rows.",
			{"rows": _fmt_int(rows)}
		)
	else:
		message = _te(
			"base.ui.bus.lines.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} bus line rows recorded.",
			{"rows": _fmt_int(rows)}
		)
	_set_overview_status(message, "copy")
	return result


## Export the full modeled line list as deterministic TSV. A sibling `.tmp`
## plus rename keeps a partial file from appearing under the final name.
func export_bus_lines(path: String = "") -> Dictionary:
	_export_requests += 1
	var result := {
		"ok": false, "status": "unavailable", "path": "", "file": "",
		"rows": 0, "bytes": 0, "written": false, "text": "", "error": "",
	}
	var missing_status := _missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["error"] = missing_status
		_last_export_result = result
		_set_overview_status(_missing_message(missing_status, "export"), "export")
		return result
	var rows := export_rows().size()
	result["rows"] = rows
	var bounds := export_within_bounds()
	if not bool(bounds.get("ok", false)):
		var code := str(bounds.get("error", "too_many_rows"))
		result["status"] = "too_large"
		result["error"] = code
		_last_export_result = result
		_set_overview_status(_te(
			"base.ui.bus.lines.export_too_large_rows" if code == "too_many_rows"
			else "base.ui.bus.lines.export_too_large_bytes",
			"Bus line overview has too many rows to export."
			if code == "too_many_rows"
			else "Bus line overview export is too large."
		), "export")
		return result
	var content := export_text()
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
		ProjectSettings.globalize_path(target)
	):
		target = target.path_join(export_filename())
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var fail_reason := ""
	var make_error := DirAccess.make_dir_recursive_absolute(abs_dir)
	if make_error != OK and not DirAccess.dir_exists_absolute(abs_dir):
		fail_reason = "mkdir_failed"
	else:
		var tmp_path := abs_path + ".tmp"
		var file := FileAccess.open(tmp_path, FileAccess.WRITE)
		if file == null:
			fail_reason = "open_failed"
		else:
			file.store_string(content)
			file.flush()
			var write_error := file.get_error()
			file.close()
			if write_error != OK:
				fail_reason = "write_failed"
				DirAccess.remove_absolute(tmp_path)
			elif DirAccess.rename_absolute(tmp_path, abs_path) != OK:
				fail_reason = "rename_failed"
				DirAccess.remove_absolute(tmp_path)
	if not fail_reason.is_empty():
		result["status"] = "failed"
		result["error"] = fail_reason
		_last_export_result = result
		_set_overview_status(_te(
			"base.ui.bus.lines.export_failed", "Export failed: {reason}.",
			{"reason": fail_reason}
		), "export")
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["written"] = true
	result["path"] = abs_path
	result["file"] = target
	result["bytes"] = content.to_utf8_buffer().size()
	result["text"] = content
	_last_export_path = abs_path
	_last_exported_text = content
	_last_export_result = result
	_set_overview_status(_te(
		"base.ui.bus.lines.exported", "Exported {rows} bus line rows to {file}.",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	), "export")
	return result


func accessibility_snapshot() -> Dictionary:
	var entries := {}
	var controls := {
		"title": _overview_title,
		"subtitle": _overview_subtitle,
		"summary": _overview_summary,
		"empty": _overview_empty,
		"overflow": _overview_overflow,
		"hint": _overview_hint,
		"status": _overview_status,
		"sort": _overview_sort_button,
		"copy": _overview_copy_button,
		"export": _overview_export_button,
		"close": _overview_close_button,
		"live": _overview_a11y,
	}
	for key in controls.keys():
		var control = controls[key]
		if control == null or not is_instance_valid(control):
			entries[key] = {"name": "", "description": "", "visible": false, "focus_mode": 0}
			continue
		entries[key] = {
			"name": str((control as Control).accessibility_name),
			"description": str((control as Control).accessibility_description),
			"visible": (control as Control).visible,
			"focus_mode": int((control as Control).focus_mode),
		}
	return {
		"entries": entries,
		"live": "polite" if _overview_a11y != null \
			and _overview_a11y.accessibility_live == A11Y_LIVE_POLITE else "off",
		"open": _overview_open,
	}


# --- Overview internals ----------------------------------------------------

func _has_export_model() -> bool:
	return bool(_state.get("ok", false)) and not _lines.is_empty()


func _sorted_lines() -> Array[Dictionary]:
	var sorted: Array[Dictionary] = []
	for line in _lines:
		sorted.append(line.duplicate(true))
	sorted.sort_custom(_line_less)
	return sorted


## Shared active order for the displayed rows and Copy/Export. Default keeps
## the historical ascending-id order; every other mode falls back to that same
## comparator as its final tie-breaker, so equal keys never depend on payload
## or dictionary order.
func _line_less(a: Dictionary, b: Dictionary) -> bool:
	if _sort_mode == SORT_NAME:
		return _name_line_less(a, b)
	if _sort_mode == SORT_STOPS:
		return _stops_line_less(a, b)
	if _sort_mode == SORT_LENGTH:
		return _length_line_less(a, b)
	return _default_line_less(a, b)


## Name - visible line name ascending, case-insensitive and numeric-aware
## ("Line 2" before "Line 10"), id tie via the default comparator.
func _name_line_less(a: Dictionary, b: Dictionary) -> bool:
	var compared := _line_sort_name(a).naturalnocasecmp_to(_line_sort_name(b))
	if compared != 0:
		return compared < 0
	return _default_line_less(a, b)


## Stops - stop count descending (most stops first), name then id tie.
func _stops_line_less(a: Dictionary, b: Dictionary) -> bool:
	var count_a := _line_stop_count(a)
	var count_b := _line_stop_count(b)
	if count_a != count_b:
		return count_a > count_b
	return _named_tie_less(a, b)


## Length - route length descending (longest first, unmeasured last), name
## then id tie.
func _length_line_less(a: Dictionary, b: Dictionary) -> bool:
	var length_a = _route_length_m(a.get("stops", []))
	var length_b = _route_length_m(b.get("stops", []))
	if length_a != null and length_b != null:
		if not is_equal_approx(float(length_a), float(length_b)):
			return float(length_a) > float(length_b)
	elif length_a != null or length_b != null:
		return length_a != null
	return _named_tie_less(a, b)


func _named_tie_less(a: Dictionary, b: Dictionary) -> bool:
	var compared := _line_sort_name(a).naturalnocasecmp_to(_line_sort_name(b))
	if compared != 0:
		return compared < 0
	return _default_line_less(a, b)


## Deterministic, locale-independent sort name: label first (what the row
## shows), then the optional custom name, then id through the final tie-break.
func _line_sort_name(line: Dictionary) -> String:
	var label := str(line.get("label", "")).strip_edges()
	if not label.is_empty():
		return label
	return str(line.get("name", "")).strip_edges()


func _line_stop_count(line: Dictionary) -> int:
	var cells = line.get("stops", [])
	return cells.size() if cells is Array else 0


func _default_line_less(a: Dictionary, b: Dictionary) -> bool:
	var id_a := int(a.get("id", -1))
	var id_b := int(b.get("id", -1))
	if id_a != id_b:
		return id_a < id_b
	var name_a := str(a.get("name", ""))
	var name_b := str(b.get("name", ""))
	if name_a != name_b:
		return name_a < name_b
	var label_a := str(a.get("label", ""))
	var label_b := str(b.get("label", ""))
	if label_a != label_b:
		return label_a < label_b
	var sum_a := str(a.get("checksum", ""))
	var sum_b := str(b.get("checksum", ""))
	if sum_a != sum_b:
		return sum_a < sum_b
	return int(a.get("source_index", 0)) < int(b.get("source_index", 0))


func _export_line_row(line: Dictionary) -> Array:
	var raw: Dictionary = {}
	var raw_value = line.get("raw", {})
	if raw_value is Dictionary:
		raw = raw_value
	var reasons: Array = []

	var id_text := EXPORT_DASH
	var id_value = _export_nonneg_int_or_null(line.get("id", null))
	if id_value == null:
		reasons.append("id")
	else:
		id_text = _fmt_int(int(id_value))

	var name_text := EXPORT_DASH
	var name_value = _export_text_or_null(raw.get("name", null))
	if name_value == null:
		reasons.append("name")
	else:
		name_text = str(name_value)

	var label_text := EXPORT_DASH
	var label_value = _export_text_or_null(raw.get("label", null))
	if label_value == null:
		reasons.append("label")
	else:
		label_text = str(label_value)

	var color_text := EXPORT_DASH
	var color_value = line.get("color", null)
	if color_value is Color:
		color_text = "#" + (color_value as Color).to_html(false).to_upper()
	else:
		reasons.append("color")

	var cells: Array = line.get("stops", [])
	var stops_text := EXPORT_DASH
	if cells.is_empty():
		reasons.append("stops")
	else:
		stops_text = _fmt_int(cells.size())

	var length_text := EXPORT_DASH
	var length_value = _route_length_m(cells)
	if length_value == null:
		reasons.append("route_length")
	else:
		length_text = _fmt_float(float(length_value), 1)

	var capacity_text := EXPORT_DASH
	var capacity_value = _export_positive_int_or_null(raw.get("capacity", null))
	if capacity_value == null:
		reasons.append("capacity")
	else:
		capacity_text = _fmt_int(int(capacity_value))

	var headway_text := EXPORT_DASH
	var headway_value = _export_positive_int_or_null(raw.get("headway_s", null))
	if headway_value == null:
		reasons.append("headway")
	else:
		headway_text = _fmt_int(int(headway_value))

	var window_s = _export_positive_int_or_null(raw.get("service_window_s", null))
	if window_s == null:
		var start_value = _export_int_or_null(raw.get("service_start_min", null))
		var end_value = _export_int_or_null(raw.get("service_end_min", null))
		if start_value != null and end_value != null \
				and int(start_value) >= 0 and int(end_value) > int(start_value):
			window_s = (int(end_value) - int(start_value)) * 60
	var trips_text := EXPORT_DASH
	var trips_value = null
	if headway_value == null:
		reasons.append("trips_per_day")
	if window_s == null:
		reasons.append("service_window")
	if headway_value != null and window_s != null:
		trips_value = maxi(1, int(window_s) / int(headway_value))
		trips_text = _fmt_int(int(trips_value))

	var daily_text := EXPORT_DASH
	if capacity_value != null and trips_value != null:
		daily_text = _fmt_int(int(capacity_value) * int(trips_value))
	else:
		reasons.append("daily_capacity")

	var fare_text := EXPORT_DASH
	var fare_value = _export_nonneg_float_or_null(raw.get("fare", null))
	if fare_value == null:
		reasons.append("fare")
	else:
		fare_text = _fmt_float(float(fare_value), 2)

	var riders_text := EXPORT_DASH
	var riders_value = _export_nonneg_int_or_null(raw.get("riders", null))
	if riders_value == null:
		reasons.append("ridership")
	else:
		riders_text = _fmt_int(int(riders_value))

	var checksum_text := EXPORT_DASH
	var checksum_value = _export_text_or_null(raw.get("checksum", null))
	if checksum_value == null:
		reasons.append("checksum")
	else:
		checksum_text = str(checksum_value)

	return [
		id_text, name_text, label_text, color_text, stops_text, length_text,
		capacity_text, headway_text, trips_text, daily_text, fare_text,
		riders_text, checksum_text, _join_missing(reasons),
	]


func _route_length_m(cells: Array):
	if cells.size() < 2:
		return null
	var total := 0.0
	for index in range(1, cells.size()):
		var from_cell: Vector2i = cells[index - 1]
		var to_cell: Vector2i = cells[index]
		var dx := float(to_cell.x - from_cell.x)
		var dz := float(to_cell.y - from_cell.y)
		total += sqrt(dx * dx + dz * dz)
	if not is_finite(total):
		return null
	return total


func _export_summary_line() -> String:
	var stop_count := 0
	for line in _lines:
		var cells: Array = line.get("stops", [])
		stop_count += cells.size()
	var riders_text := EXPORT_DASH
	var riders_value = _export_nonneg_int_or_null(_transit_state.get("riders", null))
	if riders_value != null:
		riders_text = _fmt_int(int(riders_value))
	return _te(
		"base.ui.bus.lines.export.summary",
		"Bus lines overview — {lines} lines · {stops} stops · {riders} riders",
		{
			"lines": _fmt_int(_lines.size()),
			"stops": _fmt_int(stop_count),
			"riders": riders_text,
		}
	)


func _join_missing(reasons: Array) -> String:
	if reasons.is_empty():
		return EXPORT_DASH
	var parts := PackedStringArray()
	for code in reasons:
		parts.append(_missing_text(str(code)))
	return " ".join(parts)


func _missing_text(code: String) -> String:
	var fallback := "Value unavailable."
	match code:
		"id":
			fallback = "Line ID unavailable."
		"name":
			fallback = "Custom line name unavailable."
		"label":
			fallback = "Line label unavailable."
		"color":
			fallback = "Line colour unavailable."
		"stops":
			fallback = "Stops unavailable."
		"route_length":
			fallback = "Route length unavailable."
		"capacity":
			fallback = "Vehicle capacity unavailable."
		"headway":
			fallback = "Headway unavailable."
		"service_window":
			fallback = "Service window unavailable."
		"trips_per_day":
			fallback = "Trips per day unavailable."
		"daily_capacity":
			fallback = "Daily capacity unavailable."
		"fare":
			fallback = "Fare unavailable."
		"ridership":
			fallback = "Per-line ridership not modeled; see the summary total."
		"checksum":
			fallback = "Line checksum unavailable."
	return _te("base.ui.bus.lines.export.missing.%s" % code, fallback)


func _export_text_or_null(value):
	if not (value is String or value is StringName):
		return null
	var text := str(value)
	if text.strip_edges().is_empty():
		return null
	return text


func _export_int_or_null(value):
	if value is bool:
		return null
	if value is int:
		return int(value)
	if value is float:
		var number := float(value)
		if not is_finite(number) or number != floorf(number):
			return null
		return int(number)
	if value is String and str(value).is_valid_int():
		return int(str(value))
	return null


func _export_nonneg_int_or_null(value):
	var parsed = _export_int_or_null(value)
	if parsed == null or int(parsed) < 0:
		return null
	return int(parsed)


func _export_positive_int_or_null(value):
	var parsed = _export_int_or_null(value)
	if parsed == null or int(parsed) <= 0:
		return null
	return int(parsed)


func _export_nonneg_float_or_null(value):
	if value is bool:
		return null
	if value is int:
		return float(value) if int(value) >= 0 else null
	if value is float:
		var number := float(value)
		if not is_finite(number) or number < 0.0:
			return null
		return number
	if value is String and str(value).is_valid_float():
		var parsed := float(str(value))
		if is_finite(parsed) and parsed >= 0.0:
			return parsed
	return null


func _write_clipboard(text: String) -> Dictionary:
	if _clipboard_writer.is_valid():
		var written = _clipboard_writer.call(text)
		return {
			"clipboard": true,
			"written": bool(written),
			"reason": "" if bool(written) else "writer_refused",
		}
	var headless := DisplayServer.get_name() == "headless"
	var has_clipboard := DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)
	if not headless and has_clipboard:
		DisplayServer.clipboard_set(text)
		return {"clipboard": true, "written": true, "reason": ""}
	return {
		"clipboard": false,
		"written": false,
		"reason": "headless" if headless else "no_clipboard",
	}


func _missing_status() -> String:
	if not _overview_open:
		return "closed"
	if _overview_panel == null or not visible \
			or not _overview_panel.is_visible_in_tree():
		return "hidden"
	if not bool(_state.get("ok", false)):
		return "unavailable"
	if _lines.is_empty():
		return "empty"
	return ""


func _missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	match status:
		"empty":
			return _te(
				"base.ui.bus.lines.copy_empty" if is_copy
				else "base.ui.bus.lines.export_empty",
				"No bus lines to copy." if is_copy else "No bus lines to export."
			)
		"closed":
			return _te(
				"base.ui.bus.lines.copy_closed" if is_copy
				else "base.ui.bus.lines.export_closed",
				"Bus lines overview closed; nothing to copy." if is_copy
				else "Bus lines overview closed; nothing to export."
			)
		"hidden":
			return _te(
				"base.ui.bus.lines.copy_hidden" if is_copy
				else "base.ui.bus.lines.export_hidden",
				"Bus lines overview hidden; nothing to copy." if is_copy
				else "Bus lines overview hidden; nothing to export."
			)
	return _te(
		"base.ui.bus.lines.copy_unavailable" if is_copy
		else "base.ui.bus.lines.export_unavailable",
		"Bus line data unavailable; nothing to copy." if is_copy
		else "Bus line data unavailable; nothing to export."
	)


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _fmt_float(value: float, decimals: int = 0) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, decimals))
	return ("%." + str(decimals) + "f") % value


func _clip(text: String) -> String:
	var trimmed := str(text).strip_edges()
	if trimmed.length() > A11Y_TEXT_MAX:
		return trimmed.left(A11Y_TEXT_MAX).strip_edges()
	return trimmed


func _te(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback if params.is_empty() else fallback.format(params)
	var value := str(_i18n.t(key, params))
	if value.begins_with("!") and value.ends_with("!"):
		return fallback if params.is_empty() else fallback.format(params)
	return value


func _announce(text: String, kind: String) -> void:
	var message := _clip(text)
	if message.is_empty():
		return
	_last_announcement = message
	_last_announcement_kind = kind
	if _overview_a11y != null:
		_overview_a11y.text = message
		_overview_a11y.accessibility_name = _clip(
			_te("base.ui.bus.lines.a11y_live", "Bus line overview announcements")
		)
		_overview_a11y.accessibility_description = message
		_overview_a11y.accessibility_live = A11Y_LIVE_POLITE


func _set_overview_status(text: String, kind: String) -> void:
	_overview_status_text = str(text).left(A11Y_STATUS_LIMIT)
	if _overview_status != null:
		_overview_status.text = _overview_status_text
		_overview_status.visible = not _overview_status_text.is_empty()
		_overview_status.accessibility_name = _clip(
			_te("base.ui.bus.lines.a11y_status", "Bus line overview status")
		)
		_overview_status.accessibility_description = _clip(_overview_status_text)
	_announce(_overview_status_text, kind)


func _overview_actions_enabled() -> bool:
	return _overview_open and _has_export_model() and is_inside_tree() \
		and visible and is_visible_in_tree()


func _overview_ring_ids() -> Array[String]:
	var ids: Array[String] = []
	if not _overview_open:
		return ids
	if _overview_actions_enabled():
		ids.append("sort")
		ids.append("copy")
		ids.append("export")
	ids.append("close")
	return ids


func _is_overview_action_focus() -> bool:
	var id := focused_overview_id()
	return id == "copy" or id == "export"


func _move_overview_focus(step: int) -> bool:
	var ids := _overview_ring_ids()
	if ids.is_empty():
		return false
	var current := focused_overview_id()
	var index := ids.find(current)
	if index < 0:
		index = 0 if step >= 0 else ids.size() - 1
	else:
		index = posmod(index + step, ids.size())
	return focus_overview_action(str(ids[index]), true)


func _switch_overview_action(step: int) -> bool:
	var pair: Array[String] = ["copy", "export"]
	var current := focused_overview_id()
	var index := pair.find(current)
	if index < 0:
		return false
	return focus_overview_action(str(pair[posmod(index + step, pair.size())]), true)


func _activate_overview_focused() -> bool:
	var id := focused_overview_id()
	if id == "sort":
		return cycle_sort(1)
	if id == "copy":
		return _activate_overview_action("copy")
	if id == "export":
		return _activate_overview_action("export")
	if id == "close":
		return close_overview()
	return false


func _activate_overview_action(id: String) -> bool:
	if id == "sort":
		return cycle_sort(1)
	if id == "copy":
		copy_bus_lines()
		return true
	if id == "export":
		export_bus_lines()
		return true
	return false


func _on_overview_sort_pressed() -> void:
	if not _overview_open:
		return
	if _overview_sort_button != null and not _overview_sort_button.has_focus():
		_overview_sort_button.grab_focus()
	cycle_sort(1)


func _on_overview_copy_pressed() -> void:
	if _overview_open:
		copy_bus_lines()


func _on_overview_export_pressed() -> void:
	if _overview_open:
		export_bus_lines()


func _on_overview_close_pressed() -> void:
	close_overview()


func _release_overview_focus() -> void:
	if not is_inside_tree() or get_viewport() == null:
		return
	var owner := get_viewport().gui_get_focus_owner()
	if owner != null and is_ancestor_of(owner):
		owner.release_focus()


func _control_text(control) -> String:
	if control == null or not is_instance_valid(control):
		return ""
	return _clip(str((control as Control).accessibility_name))


func _wire_overview_neighbors() -> void:
	if not is_inside_tree():
		return
	var ids := _overview_ring_ids()
	if ids.is_empty():
		return
	for index in ids.size():
		var control = _overview_controls.get(ids[index], null)
		if control == null or not is_instance_valid(control):
			continue
		var previous = _overview_controls.get(ids[(index - 1 + ids.size()) % ids.size()], null)
		var next = _overview_controls.get(ids[(index + 1) % ids.size()], null)
		if previous != null and is_instance_valid(previous):
			(control as Control).focus_neighbor_left = (previous as Control).get_path()
			(control as Control).focus_neighbor_top = (previous as Control).get_path()
		if next != null and is_instance_valid(next):
			(control as Control).focus_neighbor_right = (next as Control).get_path()
			(control as Control).focus_neighbor_bottom = (next as Control).get_path()


func _sync_overview_actions() -> void:
	if _overview_action_bar == null:
		return
	var enabled := _overview_actions_enabled()
	_overview_action_bar.visible = _overview_open
	for button in [_overview_sort_button, _overview_copy_button, _overview_export_button]:
		if button == null:
			continue
		(button as Button).disabled = not enabled
	if _overview_close_button != null:
		_overview_close_button.disabled = false
	if not enabled:
		for button in [_overview_sort_button, _overview_copy_button, _overview_export_button]:
			if button != null and (button as Button).has_focus():
				(button as Button).release_focus()
	_wire_overview_neighbors()


func _refresh_overview() -> void:
	if _overview_rows_box == null:
		return
	_refresh_sort_label()
	var focused := focused_overview_id()
	for child in _overview_rows_box.get_children():
		_overview_rows_box.remove_child(child)
		child.free()
	var sorted := _sorted_lines()
	var total := sorted.size()
	var shown := mini(total, MAX_OVERVIEW_ROWS)
	for index in shown:
		var line: Dictionary = sorted[index]
		var label := Label.new()
		label.name = "LineRow_%d" % int(line.get("id", -1))
		label.text = _overview_row_text(line)
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		label.mouse_filter = Control.MOUSE_FILTER_PASS
		label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
		label.add_theme_color_override("font_color", Design.TEXT)
		label.accessibility_name = _clip(label.text)
		label.set_meta("bus_row_base_description", _clip(label.text))
		label.resized.connect(_update_overview_row_tooltip.bind(label))
		_overview_rows_box.add_child(label)
		_update_overview_row_tooltip(label)
	_overview_empty.visible = total == 0
	_overview_scroll.visible = total > 0
	_overview_overflow.visible = total > shown
	_overview_overflow.text = ""
	if total > shown:
		_overview_overflow.text = _te(
			"base.ui.bus.lines.overflow",
			"Showing first {shown} of {total} lines",
			{"shown": _fmt_int(shown), "total": _fmt_int(total)}
		)
	_overview_overflow.accessibility_name = _clip(
		_te("base.ui.bus.lines.a11y_overflow", "Bus line overview overflow")
	)
	_overview_overflow.accessibility_description = _clip(
		_overview_overflow.text if _overview_overflow.visible
		else _te("base.ui.bus.lines.a11y_overflow_idle", "All bus lines shown")
	)
	_overview_empty.accessibility_name = _clip(
		_te("base.ui.bus.lines.a11y_empty", "No bus lines in the overview")
	)
	_overview_empty.accessibility_description = _clip(_overview_empty.text)
	_overview_summary.text = _overview_summary_text()
	_overview_summary.accessibility_name = _clip(_overview_summary.text)
	_overview_summary.accessibility_description = _clip(_overview_summary.text)
	_sync_overview_actions()
	if focused != "" and _overview_ring_ids().has(focused):
		focus_overview_action(focused, false)


## The 560 px overview column clips long line names. When the row text does
## not fit, expose that exact text as the hover tooltip and as the bounded
## screen-reader description; fitting rows restore their semantic text.
func _update_overview_row_tooltip(label: Label) -> void:
	if label == null or not is_instance_valid(label):
		return
	var truncated := UiTruncation.is_truncated(label, label.text)
	label.set_meta("bus_row_truncated", truncated)
	if truncated:
		label.tooltip_text = label.text
		label.accessibility_description = UiTruncation.bounded(label.text)
	else:
		label.tooltip_text = ""
		label.accessibility_description = str(
			label.get_meta("bus_row_base_description", ""))


func _overview_summary_text() -> String:
	var stop_count := 0
	for line in _lines:
		var cells: Array = line.get("stops", [])
		stop_count += cells.size()
	var riders_text := EXPORT_DASH
	var riders_value = _export_nonneg_int_or_null(_transit_state.get("riders", null))
	if riders_value != null:
		riders_text = _fmt_int(int(riders_value))
	return _te(
		"base.ui.bus.lines.summary",
		"{lines} lines · {stops} stops · {riders} riders",
		{
			"lines": _fmt_int(_lines.size()),
			"stops": _fmt_int(stop_count),
			"riders": riders_text,
		}
	)


func _sort_mode_text(mode: String) -> String:
	var spec: Array = SORT_KEYS.get(mode, [])
	if spec.size() == 2:
		return _te(str(spec[0]), str(spec[1]))
	return _te("base.ui.bus.lines.sort.default", "Default")


func _refresh_sort_label() -> void:
	if _overview_sort_button == null:
		return
	var mode_text := _sort_mode_text(_sort_mode)
	_overview_sort_button.text = _clip(_te(
		"base.ui.bus.lines.sort.label", "Sort: {mode}", {"mode": mode_text}
	))
	_overview_sort_button.accessibility_name = _clip(_te(
		"base.ui.bus.lines.sort.a11y_name", "Sort bus lines: {mode}", {"mode": mode_text}
	))
	_overview_sort_button.accessibility_description = _clip(_te(
		"base.ui.bus.lines.sort.desc",
		"Press Enter, Space, A, Left, or Right to change the line sort order."
	))


func _sort_announcement() -> String:
	var mode_text := _sort_mode_text(_sort_mode)
	if _lines.is_empty():
		return _te(
			"base.ui.bus.lines.sort.announce_empty", "Sorted by {mode}. No lines.",
			{"mode": mode_text}
		)
	return _te(
		"base.ui.bus.lines.sort.announce", "Sorted by {mode}. {count} lines.",
		{"mode": mode_text, "count": _fmt_int(_lines.size())}
	)


func _overview_row_text(line: Dictionary) -> String:
	var id := int(line.get("id", -1))
	var label := str(line.get("label", "")).strip_edges()
	if label.is_empty():
		label = _te("base.ui.bus.editor.line_default", "Line {id}", {
			"id": _fmt_int(id),
		})
	var cells: Array = line.get("stops", [])
	var length_text := EXPORT_DASH
	var length_value = _route_length_m(cells)
	if length_value != null:
		length_text = _fmt_float(float(length_value), 1)
	return _te(
		"base.ui.bus.lines.row",
		"Line {id} · {label} · {stops} stops · {length} m",
		{
			"id": _fmt_int(id),
			"label": label,
			"stops": _fmt_int(cells.size()),
			"length": length_text,
		}
	)


func _apply_overview_labels() -> void:
	if _overview_panel == null:
		return
	_overview_title.text = _te("base.ui.bus.lines.title", "Bus lines overview")
	_overview_title.accessibility_name = _clip(_overview_title.text)
	_overview_title.accessibility_description = _clip(
		_te("base.ui.bus.lines.a11y_title", "Read-only bus line overview")
	)
	_overview_subtitle.text = _te(
		"base.ui.bus.lines.subtitle",
		"Read-only list. Copy or export every line; Esc closes."
	)
	_overview_subtitle.accessibility_name = _clip(_overview_subtitle.text)
	_overview_subtitle.accessibility_description = _clip(_overview_subtitle.text)
	_overview_empty.text = _te("base.ui.bus.lines.empty", "No bus lines yet.")
	_overview_hint.text = _te(
		"base.ui.bus.lines.hint",
		"Arrows/Tab move · Left/Right switches sort or Copy/Export · Enter/A activates · Esc/B closes"
	)
	_overview_hint.accessibility_name = _clip(
		_te("base.ui.bus.lines.a11y_hint", "Bus line overview controls")
	)
	_overview_hint.accessibility_description = _clip(
		_te("base.ui.bus.lines.a11y_hint", "Bus line overview controls")
	)
	_refresh_sort_label()
	_overview_copy_button.text = _te("base.ui.bus.lines.copy", "Copy")
	_overview_copy_button.accessibility_name = _clip(_overview_copy_button.text)
	_overview_copy_button.accessibility_description = _clip(
		_te("base.ui.bus.lines.copy_desc", "Copy all bus lines as TSV.")
	)
	_overview_export_button.text = _te("base.ui.bus.lines.export", "Export TSV")
	_overview_export_button.accessibility_name = _clip(_overview_export_button.text)
	_overview_export_button.accessibility_description = _clip(
		_te("base.ui.bus.lines.export_desc", "Export all bus lines as a TSV file.")
	)
	_overview_close_button.text = _te("base.ui.bus.lines.close", "Close")
	_overview_close_button.accessibility_name = _clip(_overview_close_button.text)
	_overview_close_button.accessibility_description = _clip(
		_te("base.ui.bus.lines.close_desc", "Close the bus lines overview.")
	)
	_overview_panel.accessibility_name = _clip(_overview_title.text)
	_overview_panel.accessibility_description = _clip(
		_te("base.ui.bus.lines.a11y_description", "Read-only bus line list with copy and export actions")
	)
	_overview_a11y.accessibility_name = _clip(
		_te("base.ui.bus.lines.a11y_live", "Bus line overview announcements")
	)
	_overview_a11y.accessibility_description = _clip(
		_te("base.ui.bus.lines.a11y_live", "Bus line overview announcements")
	)
	_overview_a11y.accessibility_live = A11Y_LIVE_POLITE


func _build_overview_ui() -> void:
	_overview_root = Control.new()
	_overview_root.name = "BusLinesOverviewRoot"
	_overview_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overview_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overview_root.focus_mode = Control.FOCUS_NONE
	_overview_root.visible = false
	add_child(_overview_root)

	_overview_panel = PanelContainer.new()
	_overview_panel.name = "BusLinesOverview"
	_overview_panel.anchor_left = 1.0
	_overview_panel.anchor_right = 1.0
	_overview_panel.offset_left = -584.0
	_overview_panel.offset_right = -24.0
	_overview_panel.offset_top = 96.0
	_overview_panel.offset_bottom = 420.0
	_overview_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_overview_panel.focus_mode = Control.FOCUS_NONE
	Design.apply_panel(_overview_panel)
	_overview_root.add_child(_overview_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 6)
	_overview_panel.add_child(column)

	_overview_title = Label.new()
	_overview_title.name = "Title"
	_overview_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	_overview_title.add_theme_color_override("font_color", Design.TEXT)
	column.add_child(_overview_title)

	_overview_subtitle = Label.new()
	_overview_subtitle.name = "Subtitle"
	_overview_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_overview_subtitle.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_overview_subtitle.add_theme_color_override("font_color", Design.TEXT_MUTED)
	column.add_child(_overview_subtitle)

	_overview_summary = Label.new()
	_overview_summary.name = "Summary"
	_overview_summary.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_overview_summary.add_theme_color_override("font_color", Design.TEXT)
	column.add_child(_overview_summary)

	_overview_scroll = ScrollContainer.new()
	_overview_scroll.name = "LineScroll"
	_overview_scroll.custom_minimum_size = Vector2(0.0, 120.0)
	_overview_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_overview_scroll.follow_focus = true
	_overview_scroll.theme = Design.scroll_theme()
	column.add_child(_overview_scroll)

	_overview_rows_box = VBoxContainer.new()
	_overview_rows_box.name = "Lines"
	_overview_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_overview_rows_box.add_theme_constant_override("separation", 2)
	_overview_scroll.add_child(_overview_rows_box)

	_overview_empty = Label.new()
	_overview_empty.name = "Empty"
	_overview_empty.visible = false
	_overview_empty.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_overview_empty.add_theme_color_override("font_color", Design.TEXT_MUTED)
	column.add_child(_overview_empty)

	_overview_overflow = Label.new()
	_overview_overflow.name = "Overflow"
	_overview_overflow.visible = false
	_overview_overflow.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	_overview_overflow.add_theme_color_override("font_color", Design.ACCENT)
	column.add_child(_overview_overflow)

	_overview_hint = Label.new()
	_overview_hint.name = "Hint"
	_overview_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_overview_hint.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	_overview_hint.add_theme_color_override("font_color", Design.TEXT_MUTED)
	column.add_child(_overview_hint)

	_overview_status = Label.new()
	_overview_status.name = "Status"
	_overview_status.visible = false
	_overview_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_overview_status.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_overview_status.add_theme_color_override("font_color", Design.SUCCESS)
	column.add_child(_overview_status)

	_overview_action_bar = HBoxContainer.new()
	_overview_action_bar.name = "OverviewActions"
	_overview_action_bar.alignment = BoxContainer.ALIGNMENT_END
	_overview_action_bar.add_theme_constant_override("separation", 8)
	column.add_child(_overview_action_bar)

	_overview_sort_button = _make_overview_button("BusLinesSortButton")
	_overview_sort_button.pressed.connect(_on_overview_sort_pressed)
	_overview_action_bar.add_child(_overview_sort_button)
	_overview_controls["sort"] = _overview_sort_button

	_overview_copy_button = _make_overview_button("BusLinesCopyButton")
	_overview_copy_button.pressed.connect(_on_overview_copy_pressed)
	_overview_action_bar.add_child(_overview_copy_button)
	_overview_controls["copy"] = _overview_copy_button

	_overview_export_button = _make_overview_button("BusLinesExportButton")
	_overview_export_button.pressed.connect(_on_overview_export_pressed)
	_overview_action_bar.add_child(_overview_export_button)
	_overview_controls["export"] = _overview_export_button

	_overview_close_button = _make_overview_button("BusLinesOverviewCloseButton")
	_overview_close_button.pressed.connect(_on_overview_close_pressed)
	_overview_action_bar.add_child(_overview_close_button)
	_overview_controls["close"] = _overview_close_button

	_overview_a11y = Label.new()
	_overview_a11y.name = "BusLinesOverviewA11y"
	_overview_a11y.custom_minimum_size = Vector2(1.0, 1.0)
	_overview_a11y.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_overview_a11y.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overview_a11y.focus_mode = Control.FOCUS_NONE
	_overview_a11y.accessibility_live = A11Y_LIVE_POLITE
	column.add_child(_overview_a11y)


func _make_overview_button(button_name: String) -> Button:
	var button := Button.new()
	button.name = button_name
	button.focus_mode = Control.FOCUS_ALL
	button.custom_minimum_size = Vector2(120.0, 32.0)
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	var styles := Design.button_styles(Design.BUTTON_SECONDARY)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(Design.BUTTON_SECONDARY)
	for item in colors:
		button.add_theme_color_override(item, colors[item])
	return button
