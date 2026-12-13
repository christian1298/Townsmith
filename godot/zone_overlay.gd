class_name ZoneOverlay
extends Node3D

## Semi-transparent painted-zone layer and legend (docs/02, D-050).
##
## One 4 m PlaneMesh instance per painted cell, coloured by zone kind, plus a
## tiled legend that names each colour in text. The layer and the legend toggle
## together. `refresh(core, seed)` reads `zone_state`; nothing here mutates the
## store or the save.

const ZONE_CELL_M := 4.0
const ZONE_ORDER: Array[String] = [
	"residential", "commercial", "industrial", "park",
]
const ZONE_COLORS := {
	"residential": Color(0.35, 0.86, 0.45, 0.38),
	"commercial": Color(0.35, 0.62, 1.0, 0.38),
	"industrial": Color(1.0, 0.72, 0.30, 0.38),
	"park": Color(0.20, 0.85, 0.72, 0.38),
}
const ZONE_COLOR_NAMES := {
	"residential": "green",
	"commercial": "blue",
	"industrial": "amber",
	"park": "teal",
}
const ZONE_NAMES := {
	"residential": "Residential",
	"commercial": "Commercial",
	"industrial": "Industrial",
	"park": "Park",
}

var _mesh_instance: MultiMeshInstance3D
var _preview_instance: MultiMeshInstance3D
var _preview_visible := false
var _cursor: MeshInstance3D
var _cursor_material: StandardMaterial3D
var _legend_layer: CanvasLayer
var _legend_panel: PanelContainer
var _legend_labels: Array[Label] = []
var _i18n = null
var _overlay_visible := true
var _count := 0
var _cursor_visible := false

func _init() -> void:
	_mesh_instance = MultiMeshInstance3D.new()
	_mesh_instance.name = "ZoneColourLayer"
	var plane := PlaneMesh.new()
	plane.size = Vector2(ZONE_CELL_M, ZONE_CELL_M)
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	plane.material = material
	var mesh := MultiMesh.new()
	mesh.transform_format = MultiMesh.TRANSFORM_3D
	mesh.use_colors = true
	mesh.mesh = plane
	mesh.instance_count = 0
	_mesh_instance.multimesh = mesh
	_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_mesh_instance)
	_build_preview()
	_build_cursor()
	_build_legend()
	_refresh_legend()

func _build_preview() -> void:
	_preview_instance = MultiMeshInstance3D.new()
	_preview_instance.name = "ZoneBrushPreview"
	var plane := PlaneMesh.new()
	plane.size = Vector2(ZONE_CELL_M, ZONE_CELL_M)
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	plane.material = material
	var mesh := MultiMesh.new()
	mesh.transform_format = MultiMesh.TRANSFORM_3D
	mesh.use_colors = true
	mesh.mesh = plane
	mesh.instance_count = 0
	_preview_instance.multimesh = mesh
	_preview_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_preview_instance.visible = false
	add_child(_preview_instance)

func _build_cursor() -> void:
	_cursor = MeshInstance3D.new()
	_cursor.name = "ZoneCursor"
	var plane := PlaneMesh.new()
	plane.size = Vector2(ZONE_CELL_M, ZONE_CELL_M)
	_cursor_material = StandardMaterial3D.new()
	_cursor_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_cursor_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_cursor_material.albedo_color = Color(1.0, 1.0, 1.0, 0.35)
	_cursor_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	plane.material = _cursor_material
	_cursor.mesh = plane
	_cursor.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_cursor.visible = false
	add_child(_cursor)

func _build_legend() -> void:
	_legend_layer = CanvasLayer.new()
	_legend_layer.name = "ZoneLegendLayer"
	_legend_layer.layer = 4
	add_child(_legend_layer)
	_legend_panel = PanelContainer.new()
	_legend_panel.name = "ZoneLegend"
	_legend_panel.anchor_top = 1.0
	_legend_panel.anchor_bottom = 1.0
	_legend_panel.offset_left = 16.0
	_legend_panel.offset_right = 272.0
	_legend_panel.offset_top = -148.0
	_legend_panel.offset_bottom = -16.0
	_legend_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.06, 0.07, 0.78)
	style.border_color = Color(0.42, 0.62, 0.55, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	_legend_panel.add_theme_stylebox_override("panel", style)
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 2)
	_legend_panel.add_child(box)
	var title := Label.new()
	title.name = "ZoneLegendTitle"
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title.add_theme_font_size_override("font_size", 14)
	title.add_theme_color_override("font_color", Color(0.82, 0.96, 0.86))
	title.accessibility_name = "Zone legend"
	box.add_child(title)
	_legend_labels.clear()
	for kind in ZONE_ORDER:
		var row := Label.new()
		row.name = "ZoneLegend_" + kind
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_theme_font_size_override("font_size", 12)
		row.add_theme_color_override("font_color", ZONE_COLORS[kind])
		box.add_child(row)
		_legend_labels.append(row)
	_legend_layer.add_child(_legend_panel)
	_legend_panel.visible = false

func configure(translator) -> void:
	_i18n = translator
	_refresh_legend()

func _localized(key: String, fallback: String) -> String:
	if _i18n == null:
		return fallback
	var text := str(_i18n.t(key))
	return fallback if text.is_empty() or text.begins_with("!") else text

func zone_name(kind: String) -> String:
	return _localized(
		"base.ui.world.zone_" + kind, str(ZONE_NAMES.get(kind, kind))
	)

func color_name(kind: String) -> String:
	return _localized(
		"base.ui.world.zone_color_" + kind, str(ZONE_COLOR_NAMES.get(kind, ""))
	)

func color_for(kind: String) -> Color:
	return ZONE_COLORS.get(kind, Color(0.7, 0.7, 0.7, 0.35))

func legend_text() -> String:
	var lines: Array[String] = []
	for kind in ZONE_ORDER:
		lines.append("%s: %s" % [zone_name(kind), color_name(kind)])
	return "\n".join(lines)

func _refresh_legend() -> void:
	if _legend_panel == null:
		return
	var title := _legend_panel.get_node_or_null("VBoxContainer/ZoneLegendTitle")
	if title is Label:
		title.text = _localized("base.ui.world.zone_legend", "Zones")
	for index in range(ZONE_ORDER.size()):
		if index >= _legend_labels.size():
			break
		var kind := ZONE_ORDER[index]
		var row := _legend_labels[index]
		row.text = "%s: %s" % [zone_name(kind), color_name(kind)]
		row.accessibility_name = row.text

func zone_count() -> int:
	return _count

func overlay_visible() -> bool:
	return _overlay_visible

func set_overlay_visible(visible: bool) -> bool:
	_overlay_visible = visible
	_refresh_visible()
	return _overlay_visible

func _refresh_visible() -> void:
	_mesh_instance.visible = _overlay_visible and _count > 0
	_legend_panel.visible = _overlay_visible and _count > 0
	_cursor.visible = _overlay_visible and _cursor_visible
	_preview_instance.visible = _overlay_visible and _preview_visible

func refresh(core, seed: int) -> int:
	if core == null:
		return 0
	var state: Dictionary = core.zone_state(seed)
	var cells: Array = state.get("cells", [])
	var mesh: MultiMesh = _mesh_instance.multimesh
	mesh.instance_count = cells.size()
	var half := ZONE_CELL_M * 0.5
	for index in range(cells.size()):
		var cell: Dictionary = cells[index]
		var kind := str(cell.get("kind", ""))
		var x := float(int(cell.get("x", 0))) * ZONE_CELL_M + half
		var z := float(int(cell.get("z", 0))) * ZONE_CELL_M + half
		var ground: float = core.world_height_at(seed, x, z)
		if ground < 0.0:
			ground = 0.0
		mesh.set_instance_transform(
			index, Transform3D(Basis.IDENTITY, Vector3(x, ground + 0.06, z))
		)
		mesh.set_instance_color(index, color_for(kind))
	_count = cells.size()
	_refresh_visible()
	return _count

## Draw the live brush path: one tinted plate per entered cell, plus the first
## invalid cell in red. `invalid_cell` uses the (-999999, -999999) sentinel for
## "none". Reads terrain height only; never mutates the zone store.
func set_preview(core, seed: int, cells: Array, kind: String, invalid_cell: Vector2i) -> int:
	var mesh: MultiMesh = _preview_instance.multimesh
	var total: int = cells.size() + (1 if invalid_cell.x != -999999 else 0)
	mesh.instance_count = total
	var color: Color = color_for(kind)
	if kind == "erase":
		color = Color(0.92, 0.92, 0.92, 0.5)
	color.a = 0.55
	var half := ZONE_CELL_M * 0.5
	for index in range(cells.size()):
		var cell: Vector2i = cells[index]
		var x := float(cell.x) * ZONE_CELL_M + half
		var z := float(cell.y) * ZONE_CELL_M + half
		var ground: float = 0.0
		if core != null:
			ground = core.world_height_at(seed, x, z)
		mesh.set_instance_transform(
			index,
			Transform3D(Basis.IDENTITY, Vector3(x, maxf(ground, 0.0) + 0.09, z))
		)
		mesh.set_instance_color(index, color)
	if invalid_cell.x != -999999:
		var x := float(invalid_cell.x) * ZONE_CELL_M + half
		var z := float(invalid_cell.y) * ZONE_CELL_M + half
		var ground: float = 0.0
		if core != null:
			ground = core.world_height_at(seed, x, z)
		mesh.set_instance_transform(
			total - 1,
			Transform3D(Basis.IDENTITY, Vector3(x, maxf(ground, 0.0) + 0.09, z))
		)
		mesh.set_instance_color(total - 1, Color(1.0, 0.22, 0.18, 0.72))
	_preview_visible = total > 0
	_refresh_visible()
	return total

func clear_preview() -> void:
	_preview_visible = false
	_preview_instance.multimesh.instance_count = 0
	_refresh_visible()

func preview_count() -> int:
	return _preview_instance.multimesh.instance_count if _preview_visible else 0

func show_cursor(cell: Vector2i, ground: float, kind: String) -> void:
	_cursor_visible = true
	_cursor.position = Vector3(
		float(cell.x) * ZONE_CELL_M + ZONE_CELL_M * 0.5,
		ground + 0.10,
		float(cell.y) * ZONE_CELL_M + ZONE_CELL_M * 0.5
	)
	_cursor_material.albedo_color = color_for(kind)
	_cursor_material.albedo_color.a = 0.55
	_refresh_visible()

func hide_cursor() -> void:
	_cursor_visible = false
	_refresh_visible()
