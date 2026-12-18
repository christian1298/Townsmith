class_name RadiusPreview
extends Node3D

## Read-only placement-time coverage radius preview (docs/100 B-100, docs/101).
##
## While the placement ghost is armed, this node asks the bridge for a
## read-only `blueprint_effect_preview` of the selected blueprint at the ghost
## cell. When the blueprint maps to a radius service (school/clinic/fire/
## police) or utility (water/power), it draws one translucent ground disc at
## that exact radius plus pooled markers over the existing completed buildings
## the radius covers, and shows a compact localized hint naming the kind,
## radius, and covered count.
##
## Blueprints with no radius effect (homes, industries, unknown/library
## packages, or a known name with unavailable data) hide the ring, markers,
## and hint and keep zero visible nodes. Nothing here mutates a placement,
## construction, service, utility, economy, population, or save state; the
## ring and markers are static pooled meshes (no pulse, so Reduced motion has
## no branch) and photo mode hides the node and its hint layer.

const ContentI18n = preload("res://content_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")

const MAX_COVERED_MARKERS := 512
const RING_LIFT_M := 0.09
const MARKER_LIFT_M := 0.11
const MARKER_RADIUS_M := 1.9
const A11Y_MAX := 160
const HINT_LAYER := 4

const KIND_COLORS := {
	"water": Color(0.24, 0.60, 1.0, 0.24),
	"power": Color(1.0, 0.84, 0.28, 0.24),
	"school": Color(0.42, 0.90, 0.52, 0.24),
	"clinic": Color(0.95, 0.55, 0.85, 0.24),
	"fire": Color(1.0, 0.40, 0.30, 0.24),
	"police": Color(0.55, 0.60, 1.0, 0.24),
}
const INVALID_COLOR := Color(0.95, 0.28, 0.24, 0.22)
const COVERED_COLOR := Color(0.36, 0.88, 0.48, 0.72)
const COVERED_INVALID_COLOR := Color(0.62, 0.66, 0.62, 0.35)

var _ring_instance: MultiMeshInstance3D
var _covered_instance: MultiMeshInstance3D
var _hint_layer: CanvasLayer
var _hint_panel: PanelContainer
var _hint_label: Label
var _i18n
var _visible := false
var _state: Dictionary = {}
var _ring_color := Color.TRANSPARENT
var _ring_transform := Transform3D.IDENTITY
var _marker_count := 0


func _init() -> void:
	_ring_instance = _make_disc_layer("RadiusPreviewDisc", 64, 0.04, 1)
	add_child(_ring_instance)
	_covered_instance = _make_disc_layer(
		"RadiusPreviewCovered", 24, 0.03, MAX_COVERED_MARKERS
	)
	add_child(_covered_instance)
	_build_hint()
	_hide_nodes("hidden")


func _make_disc_layer(
	node_name: String, segments: int, height: float, capacity: int
) -> MultiMeshInstance3D:
	var instance := MultiMeshInstance3D.new()
	instance.name = node_name
	var disc := CylinderMesh.new()
	disc.top_radius = 1.0
	disc.bottom_radius = 1.0
	disc.height = height
	disc.radial_segments = segments
	disc.rings = 1
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	disc.material = material
	var mesh := MultiMesh.new()
	mesh.transform_format = MultiMesh.TRANSFORM_3D
	mesh.use_colors = true
	mesh.mesh = disc
	mesh.instance_count = capacity
	mesh.visible_instance_count = 0
	instance.multimesh = mesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.visible = false
	return instance


func _build_hint() -> void:
	_hint_layer = CanvasLayer.new()
	_hint_layer.name = "RadiusPreviewHintLayer"
	_hint_layer.layer = HINT_LAYER
	add_child(_hint_layer)
	_hint_panel = PanelContainer.new()
	_hint_panel.name = "RadiusPreviewHint"
	_hint_panel.anchor_left = 1.0
	_hint_panel.anchor_right = 1.0
	_hint_panel.anchor_top = 1.0
	_hint_panel.anchor_bottom = 1.0
	_hint_panel.offset_left = -440.0
	_hint_panel.offset_right = -16.0
	_hint_panel.offset_top = -94.0
	_hint_panel.offset_bottom = -48.0
	_hint_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint_panel.focus_mode = Control.FOCUS_NONE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.06, 0.08, 0.82)
	style.border_color = Color(0.55, 0.70, 0.85, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	_hint_panel.add_theme_stylebox_override("panel", style)
	_hint_label = Label.new()
	_hint_label.name = "RadiusPreviewHintLabel"
	_hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint_label.focus_mode = Control.FOCUS_NONE
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint_label.add_theme_font_size_override("font_size", 12)
	_hint_label.add_theme_color_override("font_color", Color(0.82, 0.92, 1.0))
	_hint_panel.add_child(_hint_label)
	_hint_layer.add_child(_hint_panel)
	_hint_panel.visible = false


func configure(translator) -> void:
	_i18n = translator
	if _hint_panel != null:
		_hint_panel.accessibility_name = _bounded(
			_t("base.ui.world.radius_preview.a11y", "Coverage radius preview")
		)
	if _i18n != null and _i18n.has_method("direction"):
		apply_direction(str(_i18n.direction()))


## Mirror/unmirror the bottom-right hint panel (docs/16 §11c).
func apply_direction(direction: String) -> void:
	if _hint_panel != null and is_instance_valid(_hint_panel):
		UiDirection.apply_standalone(_hint_panel, direction)


func _t(key: String, fallback: String, values: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(values)
	var text := str(_i18n.t(key, values))
	return fallback.format(values) if text.is_empty() or text.begins_with("!") else text


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	return trimmed.substr(0, A11Y_MAX).strip_edges() if trimmed.length() > A11Y_MAX else trimmed


func _number(value: int) -> String:
	return _i18n.format_int(value) if _i18n != null else str(value)


func _radius_text(radius_m: float) -> String:
	if _i18n == null:
		return str(roundi(radius_m))
	if absf(radius_m - roundf(radius_m)) <= 0.05:
		return _i18n.format_int(roundi(radius_m))
	return _i18n.format_float(radius_m, 1)


func _kind_display(effect: String, kind: String) -> String:
	var locale := str(_i18n.locale()) if _i18n != null else "en"
	var key := "base.content.%s.%s" % [effect, kind]
	var label := str(ContentI18n.display(key, locale))
	if label == "" or label == key:
		return kind.capitalize()
	return label


## Refresh the preview for the armed placement ghost.
##
## `armed` is false whenever the ghost or placement mode is inactive (photo,
## pause/modal, other tools, architect view); `valid`/`error_code` carry the
## existing placement validation result so an invalid ghost dims the disc red
## and names the reason instead of claiming it can be placed. Read-only.
func refresh(
	core,
	seed: int,
	blueprint_id: String,
	blueprint_name: String,
	center: Vector3,
	rotation_deg: int,
	valid: bool,
	error_code: String,
	armed: bool
) -> Dictionary:
	if not armed:
		return hide_preview("inactive")
	if core == null:
		return hide_preview("unavailable")
	var payload: Dictionary = core.blueprint_effect_preview(
		seed, blueprint_id, blueprint_name, center.x, center.z
	)
	if not bool(payload.get("ok", false)):
		var state := hide_preview("unavailable")
		state["error_code"] = str(payload.get("error_code", payload.get("error", "")))
		_state = state
		return _state.duplicate()
	if not bool(payload.get("has_effect", false)):
		return hide_preview("none")
	var radius_m := float(payload.get("radius_m", 0.0))
	if not is_finite(radius_m) or radius_m <= 0.0:
		return hide_preview("unavailable")
	var effect := str(payload.get("effect", ""))
	var kind := str(payload.get("kind", ""))
	var color: Color = KIND_COLORS.get(kind, Color(0.55, 0.72, 0.95, 0.24))
	if not valid:
		color = INVALID_COLOR
	var ring_y := center.y + RING_LIFT_M
	var ring_transform := Transform3D(
		Basis.IDENTITY.scaled(Vector3(radius_m, 1.0, radius_m)),
		Vector3(center.x, ring_y, center.z)
	)
	_ring_transform = ring_transform
	var ring_mesh := _ring_instance.multimesh
	ring_mesh.set_instance_transform(0, ring_transform)
	ring_mesh.set_instance_color(0, color)
	ring_mesh.visible_instance_count = 1
	_ring_instance.visible = true
	_ring_color = color

	var covered = payload.get("covered", [])
	var marker_color := COVERED_COLOR if valid else COVERED_INVALID_COLOR
	var markers := 0
	var covered_mesh := _covered_instance.multimesh
	if covered is Array:
		for item in covered:
			if markers >= MAX_COVERED_MARKERS:
				break
			if not (item is Dictionary):
				continue
			var entry: Dictionary = item
			var raw_center = entry.get("center", PackedFloat32Array())
			if not (raw_center is PackedFloat32Array or raw_center is Array) \
					or raw_center.size() < 3:
				continue
			var mx := float(raw_center[0])
			var my := float(raw_center[1])
			var mz := float(raw_center[2])
			if not is_finite(mx) or not is_finite(my) or not is_finite(mz):
				continue
			covered_mesh.set_instance_transform(
				markers,
				Transform3D(
					Basis.IDENTITY.scaled(
						Vector3(MARKER_RADIUS_M, 1.0, MARKER_RADIUS_M)
					),
					Vector3(mx, my + MARKER_LIFT_M, mz)
				)
			)
			covered_mesh.set_instance_color(markers, marker_color)
			markers += 1
	covered_mesh.visible_instance_count = markers
	_covered_instance.visible = markers > 0
	_marker_count = markers

	var covered_total := int(payload.get("covered_total", markers))
	var kind_text := _kind_display(effect, kind)
	var radius_text := _radius_text(radius_m)
	var reason := error_code if not error_code.is_empty() else "invalid"
	var text := ""
	if valid:
		text = _t(
			"base.ui.world.radius_preview",
			"Coverage preview: {kind} · radius {radius} m · {served} covered",
			{
				"kind": kind_text,
				"radius": radius_text,
				"served": _number(covered_total),
			}
		)
	else:
		text = _t(
			"base.ui.world.radius_preview.invalid",
			"Coverage preview: {kind} · radius {radius} m · cannot place here ({reason})",
			{
				"kind": kind_text,
				"radius": radius_text,
				"reason": reason,
			}
		)
	_hint_label.text = text
	_hint_label.accessibility_name = _bounded(text)
	_hint_label.accessibility_description = _bounded(text)
	_hint_panel.visible = true

	_visible = true
	_state = {
		"visible": true,
		"reason": "ok" if valid else "invalid",
		"blueprint_id": blueprint_id,
		"effect": effect,
		"kind": kind,
		"radius_m": radius_m,
		"capacity": float(payload.get("capacity", 0.0)),
		"tier": str(payload.get("tier", "")),
		"age": str(payload.get("age", "")),
		"valid": valid,
		"error_code": error_code,
		"served": covered_total,
		"completed_total": int(payload.get("completed_total", 0)),
		"markers": markers,
		"center": center,
		"ring_origin": ring_transform.origin,
		"rotation_deg": rotation_deg,
		"ring_visible": true,
		"hint_visible": true,
		"ring_color": _ring_color,
		"hint_text": text,
	}
	return _state.duplicate()


func hide_preview(reason: String = "hidden") -> Dictionary:
	_hide_nodes(reason)
	return _state.duplicate()


func _hide_nodes(reason: String) -> void:
	_ring_color = Color.TRANSPARENT
	_ring_transform = Transform3D.IDENTITY
	_marker_count = 0
	if _ring_instance != null and _ring_instance.multimesh != null:
		_ring_instance.multimesh.visible_instance_count = 0
		_ring_instance.visible = false
	if _covered_instance != null and _covered_instance.multimesh != null:
		_covered_instance.multimesh.visible_instance_count = 0
		_covered_instance.visible = false
	if _hint_panel != null:
		_hint_panel.visible = false
		if _hint_label != null:
			_hint_label.text = ""
	_visible = false
	_state = {
		"visible": false,
		"reason": reason,
		"effect": "",
		"kind": "",
		"radius_m": 0.0,
		"capacity": 0.0,
		"tier": "",
		"age": "",
		"valid": false,
		"error_code": "",
		"served": 0,
		"completed_total": 0,
		"markers": 0,
		"rotation_deg": 0,
		"ring_visible": false,
		"hint_visible": false,
		"ring_color": _ring_color,
		"hint_text": "",
	}


# --- smoke/read-only accessors --------------------------------------------

func preview_visible() -> bool:
	return _visible


func state() -> Dictionary:
	return _state.duplicate()


func hint_text() -> String:
	return _hint_label.text if _hint_label != null else ""


func ring_radius_m() -> float:
	return float(_state.get("radius_m", 0.0))


func ring_color() -> Color:
	return _ring_color


func ring_transform() -> Transform3D:
	return _ring_transform


func covered_marker_count() -> int:
	return _marker_count


func ring_node() -> MultiMeshInstance3D:
	return _ring_instance


func covered_node() -> MultiMeshInstance3D:
	return _covered_instance


func hint_panel() -> PanelContainer:
	return _hint_panel


func hint_layer_node() -> CanvasLayer:
	return _hint_layer


## Static by construction: no pulse/tween, so Reduced motion needs no branch.
func pulse_seconds() -> float:
	return 0.0
