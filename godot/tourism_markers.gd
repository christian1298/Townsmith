extends Node3D

## Read-only 3D tourism attraction markers (docs/100 B-63, docs/101).
##
## Draws one above-ground pooled marker per completed attraction or lodging
## row from the bridge's additive `attraction_rows` payload. Each kind has its
## own shape and colour:
##   - landmark: gold prism
##   - park: green sphere
##   - civic: violet box
##   - lodging: blue cylinder
##
## The modal is hidden while no marker exists (and the legend reads `—`), is
## only drawn while the coverage/tourism overlay is open, and is listed in the
## photo-mode hide set by the world. A small legend line names the marker count
## and the bridge's visitor estimate. Nothing here writes a store, charges the
## treasury, advances a day, or changes a checksum.

const UiDirection = preload("res://ui_direction.gd")
const OverlayPalette = preload("res://overlay_palette.gd")
const KIND_ORDER: Array[String] = ["landmark", "park", "civic", "lodging"]
const KIND_COLORS := {
	"landmark": Color(1.0, 0.84, 0.28),
	"park": Color(0.36, 0.88, 0.48),
	"civic": Color(0.72, 0.55, 1.0),
	"lodging": Color(0.24, 0.60, 1.0),
}
const KIND_SHAPES := {
	"landmark": "prism",
	"park": "sphere",
	"civic": "box",
	"lodging": "cylinder",
}
const KIND_HEIGHTS := {
	"landmark": 4.4,
	"park": 3.2,
	"civic": 3.2,
	"lodging": 4.0,
}
## Pool ceiling per kind; the bridge already bounds the attraction set in
## practice, and this keeps a pathological save from growing the GPU pool.
const MAX_MARKERS_PER_KIND := 1024
## Marker centre above the sampled terrain, in metres.
const MARKER_ALTITUDE_M := 7.0
const LEGEND_A11Y_LIMIT := 120

var _i18n = null
var _overlay_visible := false
var _markers: Array[Dictionary] = []
var _visitors := 0.0
var _instances: Dictionary = {}
var _multimeshes: Dictionary = {}
var _materials: Dictionary = {}
var _palette_mode := "off"
var _legend_layer: CanvasLayer
var _legend_panel: PanelContainer
var _legend_label: Label


func _init() -> void:
	_build_layers()
	_build_legend()
	_refresh_legend()
	_apply_visibility()


func _build_layers() -> void:
	var colors := OverlayPalette.tourism_markers(_palette_mode)
	for kind in KIND_ORDER:
		var mesh: PrimitiveMesh = _make_mesh(kind)
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = colors[kind]
		material.emission_enabled = true
		material.emission = colors[kind]
		material.emission_energy_multiplier = 0.25
		_materials[kind] = material
		mesh.material = material
		var multimesh := MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_3D
		multimesh.mesh = mesh
		multimesh.instance_count = MAX_MARKERS_PER_KIND
		multimesh.visible_instance_count = 0
		var instance := MultiMeshInstance3D.new()
		instance.name = "TourismMarkers%s" % kind.capitalize()
		instance.multimesh = multimesh
		instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		instance.visible = false
		add_child(instance)
		_multimeshes[kind] = multimesh
		_instances[kind] = instance


func _make_mesh(kind: String) -> PrimitiveMesh:
	match kind:
		"landmark":
			var prism := PrismMesh.new()
			prism.size = Vector3(3.2, KIND_HEIGHTS[kind], 3.2)
			return prism
		"park":
			var sphere := SphereMesh.new()
			sphere.radius = 1.6
			sphere.height = KIND_HEIGHTS[kind]
			sphere.radial_segments = 12
			sphere.rings = 6
			return sphere
		"civic":
			var box := BoxMesh.new()
			box.size = Vector3(3.2, KIND_HEIGHTS[kind], 3.2)
			return box
		_:
			var cylinder := CylinderMesh.new()
			cylinder.top_radius = 1.2
			cylinder.bottom_radius = 1.6
			cylinder.height = KIND_HEIGHTS[kind]
			cylinder.radial_segments = 12
			return cylinder


func _build_legend() -> void:
	_legend_layer = CanvasLayer.new()
	_legend_layer.name = "TourismMarkersLegendLayer"
	_legend_layer.layer = 5
	add_child(_legend_layer)
	_legend_panel = PanelContainer.new()
	_legend_panel.name = "TourismMarkersLegend"
	_legend_panel.anchor_left = 0.0
	_legend_panel.anchor_right = 0.0
	_legend_panel.anchor_top = 1.0
	_legend_panel.anchor_bottom = 1.0
	_legend_panel.offset_left = 316.0
	_legend_panel.offset_right = 700.0
	_legend_panel.offset_top = -64.0
	_legend_panel.offset_bottom = -16.0
	_legend_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.06, 0.08, 0.82)
	style.border_color = Color(0.55, 0.70, 0.85, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	_legend_panel.add_theme_stylebox_override("panel", style)
	_legend_label = Label.new()
	_legend_label.name = "Line"
	_legend_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_legend_label.add_theme_font_size_override("font_size", 12)
	_legend_label.add_theme_color_override("font_color", Color(0.82, 0.92, 1.0))
	_legend_panel.add_child(_legend_label)
	_legend_layer.add_child(_legend_panel)
	_legend_panel.visible = false


func kind_color(kind: String) -> Color:
	var colors := OverlayPalette.tourism_markers(_palette_mode)
	return colors.get(kind, colors["civic"])


func set_palette_mode(mode) -> String:
	_palette_mode = OverlayPalette.sanitize_mode(mode)
	var colors := OverlayPalette.tourism_markers(_palette_mode)
	for kind in KIND_ORDER:
		var material: StandardMaterial3D = _materials.get(kind, null)
		if material != null:
			material.albedo_color = colors[kind]
			material.emission = colors[kind]
	for marker in _markers:
		marker["color"] = colors.get(
			str(marker.get("kind", "civic")), colors["civic"]
		)
	return _palette_mode


func palette_mode() -> String:
	return _palette_mode


func configure(translator) -> void:
	_i18n = translator
	_refresh_legend()
	if _i18n != null and _i18n.has_method("direction"):
		apply_direction(str(_i18n.direction()))


## Mirror/unmirror the bottom legend panel (docs/16 §11c).
func apply_direction(direction: String) -> void:
	if _legend_panel != null and is_instance_valid(_legend_panel):
		UiDirection.apply_standalone(_legend_panel, direction)


func _t(key: String, fallback: String, values: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(values)
	var text := str(_i18n.t(key, values))
	return fallback.format(values) if text.is_empty() or text.begins_with("!") else text


func _number(value: int) -> String:
	return _i18n.format_int(value) if _i18n != null else str(value)


func _number_float(value: float) -> String:
	var rounded := absf(value - roundf(value)) <= 0.05
	if rounded:
		return _number(roundi(value))
	if _i18n != null:
		return _i18n.format_float(value, 1)
	return "%.1f" % value


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	return trimmed.substr(0, LEGEND_A11Y_LIMIT).strip_edges() \
		if trimmed.length() > LEGEND_A11Y_LIMIT else trimmed


func _refresh_legend() -> void:
	if _legend_label == null:
		return
	var count := _markers.size()
	if count == 0:
		_legend_label.text = "—"
	else:
		_legend_label.text = _t(
			"base.ui.world.tourism_markers_legend",
			"Tourism markers: {count} attractions · {visitors} visitors/day",
			{"count": _number(count), "visitors": _number_float(_visitors)}
		)
	var a11y_name := _t(
		"base.ui.world.tourism_markers_a11y", "Tourism attraction markers"
	)
	_legend_panel.accessibility_name = a11y_name
	_legend_panel.accessibility_description = _bounded(_legend_label.text)
	_legend_label.accessibility_name = _bounded(a11y_name)
	_legend_label.accessibility_description = _bounded(_legend_label.text)


## Project the bridge tourism payload onto the pooled layers. Read-only: a
## missing `attraction_rows` key simply yields no markers. Returns the marker
## snapshot for the caller (and the smoke).
func refresh(core, seed: int, state: Dictionary = {}) -> Dictionary:
	var payload := state
	if payload.is_empty() and core != null:
		payload = core.tourism_state()
	_visitors = float(payload.get("visitors", 0.0))
	_markers.clear()
	var rows = payload.get("attraction_rows", [])
	var colors := OverlayPalette.tourism_markers(_palette_mode)
	if rows is Array:
		for row in rows:
			if not (row is Dictionary):
				continue
			var data: Dictionary = row
			var kind := str(data.get("kind", ""))
			if not colors.has(kind):
				continue
			var x := float(data.get("x", 0.0))
			var z := float(data.get("z", 0.0))
			var ground := 0.0
			if core != null:
				var sampled := float(core.world_height_at(seed, x, z))
				if sampled >= 0.0:
					ground = sampled
			_markers.append({
				"id": int(data.get("id", -1)),
				"x": x,
				"z": z,
				"y": ground,
				"kind": kind,
				"weight": float(data.get("weight", 1.0)),
				"shape": KIND_SHAPES[kind],
				"color": colors[kind],
				"position": Vector3(x, ground + MARKER_ALTITUDE_M, z),
			})
	_rebuild_markers()
	_refresh_legend()
	_apply_visibility()
	return marker_snapshot()


func _rebuild_markers() -> void:
	var buckets := {}
	for kind in KIND_ORDER:
		buckets[kind] = []
	for marker in _markers:
		var kind := str(marker.get("kind", ""))
		if buckets.has(kind):
			(buckets[kind] as Array).append(marker)
	for kind in KIND_ORDER:
		var rows: Array = buckets[kind]
		var count := mini(rows.size(), MAX_MARKERS_PER_KIND)
		var multimesh: MultiMesh = _multimeshes[kind]
		multimesh.visible_instance_count = count
		for index in count:
			var marker: Dictionary = rows[index]
			var position: Vector3 = marker.get("position", Vector3.ZERO)
			multimesh.set_instance_transform(index, Transform3D(Basis.IDENTITY, position))


func clear() -> void:
	_markers.clear()
	_visitors = 0.0
	for kind in KIND_ORDER:
		var multimesh: MultiMesh = _multimeshes[kind]
		multimesh.visible_instance_count = 0
	_refresh_legend()
	_apply_visibility()


func set_overlay_visible(show: bool) -> bool:
	_overlay_visible = show
	_apply_visibility()
	return _overlay_visible


func _apply_visibility() -> void:
	var count := _markers.size()
	var on := _overlay_visible and count > 0
	visible = on
	if _legend_layer != null:
		_legend_layer.visible = on
	var per_kind := {}
	for kind in KIND_ORDER:
		per_kind[kind] = 0
	for marker in _markers:
		var kind := str(marker.get("kind", ""))
		if per_kind.has(kind):
			per_kind[kind] = int(per_kind[kind]) + 1
	for kind in KIND_ORDER:
		var instance: MultiMeshInstance3D = _instances[kind]
		instance.visible = on and int(per_kind[kind]) > 0
	_legend_panel.visible = on


## --- metadata API (tests and world introspection) --------------------------

func marker_count() -> int:
	return _markers.size()


func marker_state() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for marker in _markers:
		rows.append(marker.duplicate(true))
	return rows


func marker_snapshot() -> Dictionary:
	return {
		"count": _markers.size(),
		"visible": visible,
		"overlay_visible": _overlay_visible,
		"visitors": _visitors,
		"markers": marker_state(),
	}


func markers_visible() -> bool:
	return visible and _legend_layer != null and _legend_layer.visible


func legend_text() -> String:
	return _legend_label.text if _legend_label != null else "—"


func legend_visible() -> bool:
	return _legend_layer != null and _legend_layer.visible


func a11y_description() -> String:
	return str(_legend_panel.accessibility_description) if _legend_panel != null else ""


## Nodes that photo mode hides and restores; the world appends these to its
## `_photo_world_items` list.
func photo_items() -> Array:
	return [self, _legend_layer]
