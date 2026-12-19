class_name ZoneOverlay
extends Node3D

## Semi-transparent painted-zone layer and legend (docs/02, D-050).
##
## One 4 m PlaneMesh instance per painted cell, coloured by zone kind, plus a
## tiled legend that names each colour in text. The layer and the legend toggle
## together. `refresh(core, seed)` reads `zone_state`; nothing here mutates the
## store or the save.
##
## Demand heat tint: while the paint tool is active, `refresh_heat` adds one
## subtle flat tint per painted cell with road frontage, coloured by the
## matching demand gap from `demand_hints.gd` (green in demand, amber balanced,
## red over-supplied); no city data draws nothing. Static, read-only, no motion.

const DemandHints = preload("res://demand_hints.gd")
const UiDirection = preload("res://ui_direction.gd")
const OverlayPalette = preload("res://overlay_palette.gd")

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
const HEAT_DEMAND := "demand"
const HEAT_BALANCED := "balanced"
const HEAT_OVER := "over"
const HEAT_COLORS := {
	"demand": Color(0.30, 0.90, 0.45, 0.26),
	"balanced": Color(1.0, 0.78, 0.25, 0.24),
	"over": Color(0.95, 0.28, 0.24, 0.26),
}
const HEAT_CELL_M := 4.0
const HEAT_LIFT_M := 0.08
const MAX_HEAT_CELLS := 2048

var _mesh_instance: MultiMeshInstance3D
var _heat_instance: MultiMeshInstance3D
var _heat_cells: Array[Dictionary] = []
var _heat_state: Dictionary = {}
var _heat_active := false
var _preview_instance: MultiMeshInstance3D
var _preview_visible := false
var _cursor: MeshInstance3D
var _cursor_material: StandardMaterial3D
var _legend_layer: CanvasLayer
var _legend_panel: PanelContainer
var _legend_labels: Array[Label] = []
var _heat_legend_label: Label
var _i18n = null
var _overlay_visible := true
var _count := 0
var _cursor_visible := false
var _palette_mode := "off"
var _zone_kinds: Array[String] = []
var _preview_kind := ""
var _preview_invalid := false
var _cursor_kind := ""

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
	_build_heat()
	_build_preview()
	_build_cursor()
	_build_legend()
	_refresh_legend()

func _build_heat() -> void:
	_heat_instance = MultiMeshInstance3D.new()
	_heat_instance.name = "ZoneHeatLayer"
	var plane := PlaneMesh.new()
	plane.size = Vector2(HEAT_CELL_M, HEAT_CELL_M)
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
	_heat_instance.multimesh = mesh
	_heat_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_heat_instance.visible = false
	add_child(_heat_instance)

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
	_legend_panel.offset_top = -184.0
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
		row.focus_mode = Control.FOCUS_NONE
		row.add_theme_font_size_override("font_size", 12)
		row.add_theme_color_override("font_color", ZONE_COLORS[kind])
		box.add_child(row)
		_legend_labels.append(row)
	_heat_legend_label = Label.new()
	_heat_legend_label.name = "ZoneHeatLegend"
	_heat_legend_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_heat_legend_label.focus_mode = Control.FOCUS_NONE
	_heat_legend_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_heat_legend_label.add_theme_font_size_override("font_size", 11)
	_heat_legend_label.add_theme_color_override("font_color", Color(0.82, 0.86, 0.88))
	box.add_child(_heat_legend_label)
	_legend_layer.add_child(_legend_panel)
	_legend_panel.visible = false

func configure(translator) -> void:
	_i18n = translator
	_refresh_legend()
	if _i18n != null and _i18n.has_method("direction"):
		apply_direction(str(_i18n.direction()))


## Mirror/unmirror the bottom-left legend panel (docs/16 §11c).
func apply_direction(direction: String) -> void:
	if _legend_panel != null and is_instance_valid(_legend_panel):
		UiDirection.apply_standalone(_legend_panel, direction)

func _localized(key: String, fallback: String, values: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(values) if not values.is_empty() else fallback
	var text := str(_i18n.t(key, values))
	return fallback if text.is_empty() or text.begins_with("!") else text

func _format_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)

func zone_name(kind: String) -> String:
	return _localized(
		"base.ui.world.zone_" + kind, str(ZONE_NAMES.get(kind, kind))
	)

func color_name(kind: String) -> String:
	if _palette_mode != "off":
		return _localized(
			"base.ui.world.zone_color_%s_%s" % [kind, _palette_mode],
			str(OverlayPalette.zone_color_name(_palette_mode, kind))
		)
	return _localized(
		"base.ui.world.zone_color_" + kind, str(ZONE_COLOR_NAMES.get(kind, ""))
	)

func color_for(kind: String) -> Color:
	var colors := OverlayPalette.zone_colors(_palette_mode)
	return colors.get(kind, Color(0.7, 0.7, 0.7, 0.35))

func legend_text() -> String:
	var lines: Array[String] = []
	for kind in ZONE_ORDER:
		lines.append("%s: %s" % [zone_name(kind), color_name(kind)])
	lines.append(heat_legend_text())
	return "\n".join(lines)

func heat_legend_text() -> String:
	var gaps: Dictionary = _heat_state.get("gaps", {})
	var housing_text := "—"
	if bool(gaps.get("housing_known", false)):
		housing_text = _format_int(int(gaps.get("housing_gap", 0)))
	var jobs_text := "—"
	if bool(gaps.get("jobs_known", false)):
		jobs_text = _format_int(int(gaps.get("jobs_gap", 0)))
	if _palette_mode != "off":
		return _localized(
			"base.ui.world.zone_heat_legend_mode",
			"Heat: demand · balanced · over-supplied · gaps {housing_gap}/{jobs_gap}",
			{"housing_gap": housing_text, "jobs_gap": jobs_text}
		)
	return _localized(
		"base.ui.world.zone_heat_legend",
		"Heat: green in demand · amber balanced · red over-supplied · gaps {housing_gap}/{jobs_gap}",
		{"housing_gap": housing_text, "jobs_gap": jobs_text}
	)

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
		row.add_theme_color_override("font_color", color_for(kind))
		row.accessibility_name = row.text
	if _heat_legend_label != null:
		_heat_legend_label.text = heat_legend_text()
		_heat_legend_label.accessibility_name = _heat_legend_label.text

func zone_count() -> int:
	return _count

func overlay_visible() -> bool:
	return _overlay_visible

func set_overlay_visible(visible: bool) -> bool:
	_overlay_visible = visible
	_refresh_visible()
	return _overlay_visible

func _refresh_visible() -> void:
	var heat_visible: bool = _heat_active and not _heat_cells.is_empty()
	_mesh_instance.visible = _overlay_visible and _count > 0
	_heat_instance.visible = _overlay_visible and heat_visible
	_legend_panel.visible = _overlay_visible and (_count > 0 or heat_visible)
	_cursor.visible = _overlay_visible and _cursor_visible
	_preview_instance.visible = _overlay_visible and _preview_visible

func heat_active() -> bool:
	return _heat_active

func set_heat_active(active: bool) -> bool:
	_heat_active = active
	if not active:
		_heat_cells.clear()
		_heat_instance.multimesh.instance_count = 0
	_refresh_visible()
	return _heat_active

func heat_count() -> int:
	return _heat_cells.size()

func heat_cells() -> Array[Dictionary]:
	return _heat_cells.duplicate()

func heat_state() -> Dictionary:
	return _heat_state.duplicate()

func heat_color(heat: String) -> Color:
	var colors := OverlayPalette.zone_heat(_palette_mode)
	return colors.get(heat, Color(0.7, 0.7, 0.7, 0.0))


func set_palette_mode(mode) -> String:
	_palette_mode = OverlayPalette.sanitize_mode(mode)
	_refresh_legend()
	_recolor_existing()
	return _palette_mode


func palette_mode() -> String:
	return _palette_mode


func _recolor_existing() -> void:
	var zone_mesh: MultiMesh = _mesh_instance.multimesh
	var zone_count := mini(_zone_kinds.size(), zone_mesh.instance_count)
	for index in zone_count:
		zone_mesh.set_instance_color(index, color_for(_zone_kinds[index]))
	var heat_mesh: MultiMesh = _heat_instance.multimesh
	for index in _heat_cells.size():
		var entry: Dictionary = _heat_cells[index]
		var color := heat_color(str(entry.get("heat", "")))
		entry["color"] = color
		if index < heat_mesh.instance_count:
			heat_mesh.set_instance_color(index, color)
	if _preview_visible and _preview_instance != null:
		var preview_mesh: MultiMesh = _preview_instance.multimesh
		var total := preview_mesh.instance_count
		var preview_color := color_for("erase" if _preview_kind == "erase" else _preview_kind)
		if _preview_kind == "erase":
			preview_color = OverlayPalette.zone_preview(_palette_mode)["erase"]
		preview_color.a = 0.55
		for index in total:
			if _preview_invalid and index == total - 1:
				preview_mesh.set_instance_color(
					index, OverlayPalette.zone_preview(_palette_mode)["invalid"]
				)
			else:
				preview_mesh.set_instance_color(index, preview_color)
	if _cursor_visible and _cursor_material != null and not _cursor_kind.is_empty():
		_cursor_material.albedo_color = color_for(_cursor_kind)
		_cursor_material.albedo_color.a = 0.55

func heat_legend_label() -> Label:
	return _heat_legend_label

## Map a painted zone kind to its matching demand heat label:
## residential -> housing gap, commercial/industrial -> jobs gap, park -> none.
static func heat_for_kind(kind: String, gaps: Dictionary) -> String:
	var known := false
	var gap := 0
	var over := 0
	if kind == "residential":
		known = bool(gaps.get("housing_known", false))
		gap = int(gaps.get("housing_gap", 0))
		over = int(gaps.get("housing_over", 0))
	elif kind == "commercial" or kind == "industrial":
		known = bool(gaps.get("jobs_known", false))
		gap = int(gaps.get("jobs_gap", 0))
		over = int(gaps.get("jobs_over", 0))
	else:
		return ""
	if not known:
		return ""
	if gap > 0:
		return HEAT_DEMAND
	if over > 0:
		return HEAT_OVER
	return HEAT_BALANCED

func _frontage_cells(core) -> Dictionary:
	var out: Dictionary = {}
	if core == null or not core.has_method("roads"):
		return out
	var roads_state: Dictionary = core.roads()
	if not bool(roads_state.get("ok", false)):
		return out
	for road in roads_state.get("roads", []):
		if out.size() >= MAX_HEAT_CELLS:
			break
		var start: PackedInt32Array = road.get("start", PackedInt32Array())
		var end: PackedInt32Array = road.get("end", PackedInt32Array())
		if start.size() != 2 or end.size() != 2:
			continue
		var width := float(int(road.get("width_m", 8)))
		var offset := width * 0.5 + HEAT_CELL_M * 0.5
		var length := absf(float(end[0] - start[0])) + absf(float(end[1] - start[1]))
		if length <= 0.0:
			continue
		var run_x := start[0] != end[0]
		var steps := maxi(floori(length / HEAT_CELL_M) + 1, 1)
		for step in steps:
			if out.size() >= MAX_HEAT_CELLS:
				break
			var t := float(step) / float(maxi(steps - 1, 1))
			var cx := lerpf(float(start[0]), float(end[0]), t)
			var cz := lerpf(float(start[1]), float(end[1]), t)
			for side in [-1.0, 1.0]:
				var x := cx
				var z := cz
				if run_x:
					z = cz + offset * side
				else:
					x = cx + offset * side
				var cell := Vector2i(
					floori(x / HEAT_CELL_M), floori(z / HEAT_CELL_M)
				)
				out[cell] = true
	return out

## Recompute the subtle demand heat tint for painted cells with road frontage.
## Read-only: one `zone_state` + `roads` read (plus terrain height) and no
## bridge mutator. `city` is the same `city_summary()` dictionary the F1 panel
## and demand hints read; empty/unavailable data clears every tint.
func refresh_heat(core, seed: int, city: Dictionary) -> Dictionary:
	var gaps: Dictionary = DemandHints.gaps_from_city(
		city if city is Dictionary else {}
	)
	var available := bool(gaps.get("available", false))
	var by_heat := {HEAT_DEMAND: 0, HEAT_BALANCED: 0, HEAT_OVER: 0}
	var state := {
		"ok": true,
		"available": available,
		"active": _heat_active,
		"cells": 0,
		"by_heat": by_heat,
		"gaps": gaps,
	}
	_heat_cells.clear()
	var mesh: MultiMesh = _heat_instance.multimesh
	mesh.instance_count = 0
	if core == null or not available:
		_heat_state = state
		_refresh_legend()
		_refresh_visible()
		return _heat_state.duplicate()

	var zone_state: Dictionary = core.zone_state(seed)
	var painted: Dictionary = {}
	for cell in zone_state.get("cells", []):
		if not (cell is Dictionary):
			continue
		var key := Vector2i(
			int((cell as Dictionary).get("x", 0)),
			int((cell as Dictionary).get("z", 0))
		)
		painted[key] = str((cell as Dictionary).get("kind", ""))
	var frontage := _frontage_cells(core)
	var keys: Array = []
	for key in frontage.keys():
		if painted.has(key):
			keys.append(key)
	keys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.x != b.x:
			return a.x < b.x
		return a.y < b.y)
	var half := HEAT_CELL_M * 0.5
	var entries: Array[Dictionary] = []
	for key in keys:
		if entries.size() >= MAX_HEAT_CELLS:
			break
		var kind := str(painted.get(key, ""))
		var heat := heat_for_kind(kind, gaps)
		if heat.is_empty():
			continue
		var x := float(key.x) * HEAT_CELL_M + half
		var z := float(key.y) * HEAT_CELL_M + half
		var ground: float = core.world_height_at(seed, x, z)
		if ground < 0.0:
			ground = 0.0
		var color: Color = heat_color(heat)
		entries.append({
			"x": key.x,
			"z": key.y,
			"kind": kind,
			"heat": heat,
			"color": color,
			"transform": Transform3D(
				Basis.IDENTITY, Vector3(x, ground + HEAT_LIFT_M, z)
			),
		})
		by_heat[heat] = int(by_heat.get(heat, 0)) + 1
	mesh.instance_count = entries.size()
	for index in range(entries.size()):
		var entry: Dictionary = entries[index]
		var entry_color: Color = entry["color"]
		mesh.set_instance_transform(index, entry["transform"])
		mesh.set_instance_color(index, entry_color)
		_heat_cells.append({
			"x": entry["x"],
			"z": entry["z"],
			"kind": entry["kind"],
			"heat": entry["heat"],
			"color": entry_color,
		})
	state["cells"] = _heat_cells.size()
	_heat_state = state
	_refresh_legend()
	_refresh_visible()
	return _heat_state.duplicate()

func refresh(core, seed: int) -> int:
	if core == null:
		return 0
	var state: Dictionary = core.zone_state(seed)
	var cells: Array = state.get("cells", [])
	var mesh: MultiMesh = _mesh_instance.multimesh
	mesh.instance_count = cells.size()
	_zone_kinds.clear()
	var half := ZONE_CELL_M * 0.5
	for index in range(cells.size()):
		var cell: Dictionary = cells[index]
		var kind := str(cell.get("kind", ""))
		_zone_kinds.append(kind)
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
	_preview_kind = kind
	_preview_invalid = invalid_cell.x != -999999
	var color: Color = color_for(kind)
	if kind == "erase":
		color = OverlayPalette.zone_preview(_palette_mode)["erase"]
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
		mesh.set_instance_color(
			total - 1, OverlayPalette.zone_preview(_palette_mode)["invalid"]
		)
	_preview_visible = total > 0
	_refresh_visible()
	return total

func clear_preview() -> void:
	_preview_visible = false
	_preview_invalid = false
	_preview_instance.multimesh.instance_count = 0
	_refresh_visible()

func preview_count() -> int:
	return _preview_instance.multimesh.instance_count if _preview_visible else 0

func show_cursor(cell: Vector2i, ground: float, kind: String) -> void:
	_cursor_visible = true
	_cursor_kind = kind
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
