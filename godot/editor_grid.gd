extends Node3D

## Build grid and dimension ruler for the blueprint editor.
##
## One drafting sheet: a 160 x 160 m floor grid in 1 m cells, brighter every
## 8 m, with tick marks and 0..160 metre labels along the -X and -Z edges.
## Everything is visual only:
##
## - The grid lives outside `_volume_root`, so it is never part of the voxel
##   mesh, a chunk rebuild, the selection box, or the room overlay.
## - It never calls the bridge, so it cannot add an undo/history batch.
## - The editor's raycast is analytic against `core_voxel`, not physics, so
##   `MeshInstance3D`/`Label3D` nodes cannot block placement or removal.
##
## The geometry is built lazily on the first `set_grid_visible(true)` so the
## other editor smokes (and the live shell until `G` is pressed) pay nothing.
## After that nothing updates per frame: one `ImmediateMesh` holds every line
## segment and the 42 ruler labels are created once.
##
## The sheet is centred on the 16 x 16 m build volume, so the volume sits at
## ruler 72..88 m; label 0 is the sheet's -X / -Z edge. See docs/98 §12.

## The draft sheet is 160 m square (10x the 16 m volume) at 1 m spacing.
const GRID_SPAN_M := 160.0
const GRID_STEP_M := 1.0
## Every eighth line is brighter; Godot line primitives have no width, so
## "stronger" is a brighter, more opaque colour rather than a thicker line.
const GRID_MAJOR_M := 8.0
## Keep the sheet a hair above the pad/voxel Y=0 plane to avoid z-fighting.
const GRID_LIFT_M := 0.002

## Ruler: a tick at every metre, a longer tick and a label every 8 m.
## 21 labels per axis x 2 axes = 42, the cap `--grid-smoke` enforces.
const LABEL_STEP_M := 8.0
const LABEL_COUNT_PER_AXIS := 21
const TICK_MINOR_M := 0.6
const TICK_MAJOR_M := 1.5
const LABEL_FONT_SIZE := 64
const LABEL_PIXEL_SIZE := 0.02
const LABEL_Y_M := 0.9
const LABEL_EDGE_GAP_M := 1.2

const Design = preload("res://ui_theme.gd")

## The drafting sheet is drawn over the 3D viewport, not a theme surface, so
## its ink/paper tones follow the active theme mode. Dark keeps the shipped
## light-on-dark sheet; Light switches to dark ink on a light outline; High
## contrast uses black ink with a white outline (maximum contrast on the
## light-blue viewport). `apply_theme()` rebuilds the baked line colours and
## relabels the ruler after a live Dark/Light/High contrast switch.
func _ink() -> Color:
	var mode := Design.mode()
	if mode == Design.MODE_HIGH_CONTRAST:
		return Design.bg()
	return Design.text()


func _paper() -> Color:
	var mode := Design.mode()
	if mode == Design.MODE_HIGH_CONTRAST:
		return Design.text()
	return Design.bg() if mode == Design.MODE_DARK else Design.surface()


func _color_minor() -> Color:
	return Color(_ink(), 0.18)


func _color_major() -> Color:
	return Color(_ink(), 0.55)


func _color_tick() -> Color:
	return Color(_ink(), 0.42)


func _label_color() -> Color:
	return Color(_ink(), 0.95)


func _label_outline() -> Color:
	return Color(_paper(), 0.9)


## World-space minimum corner of the sheet (`-80, 0, -80` for the default
## volume). The top-left ruler label (0) sits at this corner's X/Z edges.
var _origin := Vector3.ZERO
var _built := false
var _visible := false
var _lines := 0
var _mesh: ImmediateMesh
var _mesh_instance: MeshInstance3D
## ImmediateMesh has no primitive-type getter, so the builder records what it
## opened for `--grid-smoke`.
var _primitive := Mesh.PRIMITIVE_TRIANGLES
var _label_root: Node3D
var _labels: Array[Label3D] = []


## Place the sheet on `volume_origin`'s floor, centred on the volume footprint.
## Called once by the editor before the node enters the tree.
func configure(volume_origin: Vector3, volume_bounds: Vector3) -> void:
	_origin = Vector3(
		volume_origin.x + (volume_bounds.x - GRID_SPAN_M) * 0.5,
		volume_origin.y,
		volume_origin.z + (volume_bounds.z - GRID_SPAN_M) * 0.5)
	name = "BuildGrid"
	visible = false


func set_grid_visible(on: bool) -> void:
	_visible = on
	if on:
		_build()
	if _mesh_instance != null:
		_mesh_instance.visible = on
	if _label_root != null:
		_label_root.visible = on
	visible = on


func is_grid_visible() -> bool:
	return _visible and _built


## Re-colour the sheet after a live theme switch. A no-op before the first
## show; otherwise the baked line surface is rebuilt and every ruler label
## re-toned. Visual only: the line/label counts stay identical.
func apply_theme() -> void:
	if not _built or _mesh == null:
		return
	_mesh.clear_surfaces()
	_lines = 0
	_build_lines()
	for label in _labels:
		label.modulate = _label_color()
		label.outline_modulate = _label_outline()


## Number of 2-vertex line segments in the grid mesh (grid lines plus ticks).
func line_count() -> int:
	return _lines


## Number of ruler labels; 42 for the default 160 m sheet.
func label_count() -> int:
	return _labels.size()


func label_texts() -> PackedStringArray:
	var out := PackedStringArray()
	for label in _labels:
		out.append(label.text)
	return out


func label_positions() -> PackedVector3Array:
	var out := PackedVector3Array()
	for label in _labels:
		out.append(label.position)
	return out


## The grid's single `ImmediateMesh`, or null before the first show.
func grid_mesh() -> ImmediateMesh:
	return _mesh


func mesh_surface_count() -> int:
	return _mesh.get_surface_count() if _mesh != null else 0


func uses_line_primitives() -> bool:
	if _mesh == null or _mesh.get_surface_count() < 1:
		return false
	return _primitive == Mesh.PRIMITIVE_LINES


func _build() -> void:
	if _built:
		return
	_built = true

	_mesh = ImmediateMesh.new()
	_mesh_instance = MeshInstance3D.new()
	_mesh_instance.name = "GridLines"
	_mesh_instance.mesh = _mesh
	_mesh_instance.material_override = _line_material()
	# Visual only: no shadows, and 3D nodes have no collision body here.
	_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mesh_instance.visible = false
	add_child(_mesh_instance)

	_label_root = Node3D.new()
	_label_root.name = "GridRuler"
	_label_root.visible = false
	add_child(_label_root)

	_build_lines()
	_build_labels()


func _line_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return material


## Every grid line and tick goes into one line-primitive surface.
func _build_lines() -> void:
	var y := _origin.y + GRID_LIFT_M
	var steps := int(round(GRID_SPAN_M / GRID_STEP_M))
	_primitive = Mesh.PRIMITIVE_LINES
	_mesh.surface_begin(_primitive)
	for i in steps + 1:
		var offset := float(i) * GRID_STEP_M
		var color := _color_major() if _is_major(offset) else _color_minor()
		# Line at constant Z (runs along X), then at constant X (runs along Z).
		_add_line(
			Vector3(_origin.x, y, _origin.z + offset),
			Vector3(_origin.x + GRID_SPAN_M, y, _origin.z + offset),
			color)
		_add_line(
			Vector3(_origin.x + offset, y, _origin.z),
			Vector3(_origin.x + offset, y, _origin.z + GRID_SPAN_M),
			color)
		# Edge ticks on the two labelled edges, pointing into the sheet.
		var tick := TICK_MAJOR_M if _is_major(offset) else TICK_MINOR_M
		_add_line(
			Vector3(_origin.x + offset, y, _origin.z),
			Vector3(_origin.x + offset, y, _origin.z + tick),
			_color_tick())
		_add_line(
			Vector3(_origin.x, y, _origin.z + offset),
			Vector3(_origin.x + tick, y, _origin.z + offset),
			_color_tick())
	_mesh.surface_end()


func _build_labels() -> void:
	var y := _origin.y + LABEL_Y_M
	for i in LABEL_COUNT_PER_AXIS:
		var value := float(i) * LABEL_STEP_M
		# X ruler along the -Z edge, Z ruler along the -X edge.
		_add_label(
			"RulerX%d" % int(value),
			Vector3(_origin.x + value, y, _origin.z - LABEL_EDGE_GAP_M),
			str(int(value)))
		_add_label(
			"RulerZ%d" % int(value),
			Vector3(_origin.x - LABEL_EDGE_GAP_M, y, _origin.z + value),
			str(int(value)))


func _add_label(node_name: String, where: Vector3, text: String) -> void:
	var label := Label3D.new()
	label.name = node_name
	label.text = text
	label.font_size = LABEL_FONT_SIZE
	label.pixel_size = LABEL_PIXEL_SIZE
	label.outline_size = 10
	label.outline_modulate = _label_outline()
	label.modulate = _label_color()
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.position = where
	_label_root.add_child(label)
	_labels.append(label)


func _add_line(from: Vector3, to: Vector3, color: Color) -> void:
	_mesh.surface_set_color(color)
	_mesh.surface_add_vertex(from)
	_mesh.surface_set_color(color)
	_mesh.surface_add_vertex(to)
	_lines += 1


func _is_major(offset_m: float) -> bool:
	return is_zero_approx(fmod(offset_m, GRID_MAJOR_M))
