class_name PedestrianOverlay
extends Node3D

## Read-only pedestrian path and shortcut usage overlay (docs/100 B-63, docs/101).
##
## Shown while the service/utility coverage overlay is open (`Shift+F`), hidden
## in photo mode. It projects only `pedestrian_state()`:
##
## - footpaths draw as thin, muted beige ground ribbons;
## - shortcuts draw amber, with a wider, brighter emphasis layer marking the
##   shortcuts that are in use;
## - a legend line reports walk time, mean walk time, shortcut share, mean
##   shortest-route distance ("shortest walk"), and routed trips; a world with
##   no paths reads `—` instead of invented zeroes.
##
## The bridge does not expose per-path trip/usage counts, so every shortcut is
## treated as in use and highlighted (the same additive-free contract as the
## tool and report). When per-path usage is added, only shortcuts with usage
## need the emphasis layer; the row `highlighted` flag is already per path.
##
## Geometry is three pooled `MultiMeshInstance3D` layers built from one shared
## box mesh and unshaded flat materials: no assets, no textures, no animation.
## Nothing here writes the path store, treasury, save, or a checksum.

const UiDirection = preload("res://ui_direction.gd")
const OverlayPalette = preload("res://overlay_palette.gd")
const FOOTPATH_COLOR := Color(0.88, 0.82, 0.66, 0.55)
const SHORTCUT_COLOR := Color(1.0, 0.68, 0.15, 0.72)
const SHORTCUT_HIGHLIGHT_COLOR := Color(1.0, 0.88, 0.30, 0.96)
const RIBBON_THICKNESS_M := 0.18
const BASE_RIBBON_LIFT_M := 0.18
const HIGHLIGHT_LIFT_M := 0.22
const FOOTPATH_WIDTH_PAD_M := 0.4
const SHORTCUT_WIDTH_PAD_M := 0.4
const HIGHLIGHT_WIDTH_PAD_M := 1.4
## Draw cap keeps a pathological store bounded; the counts still report truth.
const MAX_PATHS := 4096
const LEGEND_MAX := 160

const TITLE_KEY := "base.ui.pedestrian.overlay_title"
const STATS_KEY := "base.ui.pedestrian.overlay_stats"
const COUNTS_KEY := "base.ui.pedestrian.overlay_counts"
const EMPTY_KEY := "base.ui.pedestrian.overlay_empty"
const A11Y_KEY := "base.ui.pedestrian.overlay_a11y"

var _i18n = null
var _visible := false
var _net_state: Dictionary = {}
var _paths: Array[Dictionary] = []
var _foot_paths: Array[Dictionary] = []
var _shortcut_paths: Array[Dictionary] = []
var _highlighted_paths: Array[Dictionary] = []
var _counts: Dictionary = {}

var _foot_instance: MultiMeshInstance3D
var _shortcut_instance: MultiMeshInstance3D
var _highlight_instance: MultiMeshInstance3D
var _foot_multimesh: MultiMesh
var _shortcut_multimesh: MultiMesh
var _highlight_multimesh: MultiMesh
var _layer_materials: Dictionary = {}
var _palette_mode := "off"

var _legend_layer: CanvasLayer
var _legend_panel: PanelContainer
var _title_label: Label
var _stats_label: Label
var _counts_label: Label


func _init() -> void:
	_foot_instance = _make_layer("PedestrianOverlayFootpaths", FOOTPATH_COLOR)
	_foot_multimesh = _foot_instance.multimesh
	add_child(_foot_instance)
	_shortcut_instance = _make_layer("PedestrianOverlayShortcuts", SHORTCUT_COLOR)
	_shortcut_multimesh = _shortcut_instance.multimesh
	add_child(_shortcut_instance)
	_highlight_instance = _make_layer(
		"PedestrianOverlayShortcutsInUse", SHORTCUT_HIGHLIGHT_COLOR
	)
	_highlight_multimesh = _highlight_instance.multimesh
	add_child(_highlight_instance)
	_build_legend()
	_apply_labels()
	_refresh_visibility()


func _make_layer(node_name: String, color: Color) -> MultiMeshInstance3D:
	var instance := MultiMeshInstance3D.new()
	instance.name = node_name
	var mesh := BoxMesh.new()
	mesh.size = Vector3.ONE
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.material = material
	_layer_materials[node_name] = material
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = mesh
	multimesh.instance_count = 0
	multimesh.visible_instance_count = 0
	instance.multimesh = multimesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.visible = false
	return instance


# --- legend ----------------------------------------------------------------

func _build_legend() -> void:
	_legend_layer = CanvasLayer.new()
	_legend_layer.name = "PedestrianOverlayLegendLayer"
	_legend_layer.layer = 4
	add_child(_legend_layer)
	_legend_panel = PanelContainer.new()
	_legend_panel.name = "PedestrianOverlayLegend"
	_legend_panel.anchor_top = 1.0
	_legend_panel.anchor_bottom = 1.0
	_legend_panel.offset_left = 16.0
	_legend_panel.offset_right = 436.0
	_legend_panel.offset_top = -214.0
	_legend_panel.offset_bottom = -156.0
	_legend_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.06, 0.05, 0.80)
	style.border_color = Color(0.92, 0.78, 0.45, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	_legend_panel.add_theme_stylebox_override("panel", style)
	var box := VBoxContainer.new()
	box.name = "Rows"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 2)
	_legend_panel.add_child(box)
	_title_label = _make_label(box, "Title", 13, Color(1.0, 0.94, 0.8))
	_stats_label = _make_label(box, "Stats", 11, Color(0.86, 0.86, 0.78))
	_counts_label = _make_label(box, "Counts", 11, Color(0.96, 0.80, 0.45))
	_legend_layer.add_child(_legend_panel)
	_legend_panel.visible = false


func _make_label(parent: Node, node_name: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.name = node_name
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.focus_mode = Control.FOCUS_NONE
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	parent.add_child(label)
	return label


## Re-skin the pooled ribbons and legend text for a colour mode. Read-only:
## no path store, save, or checksum change.
func set_palette_mode(mode) -> String:
	_palette_mode = OverlayPalette.sanitize_mode(mode)
	var colors := OverlayPalette.pedestrian(_palette_mode)
	_apply_color("PedestrianOverlayFootpaths", colors["footpath"])
	_apply_color("PedestrianOverlayShortcuts", colors["shortcut"])
	_apply_color("PedestrianOverlayShortcutsInUse", colors["highlight"])
	for row in _paths:
		var highlighted := bool(row.get("highlighted", false))
		var shortcut := bool(row.get("shortcut", false))
		row["color"] = colors["highlight"] if highlighted else (
			colors["footpath"] if not shortcut else colors["shortcut"]
		)
	if _counts_label != null:
		_counts_label.add_theme_color_override(
			"font_color",
			Color(0.96, 0.80, 0.45) if _palette_mode == "off" 			else colors["highlight"]
		)
	return _palette_mode


func _apply_color(node_name: String, color: Color) -> void:
	var material: StandardMaterial3D = _layer_materials.get(node_name, null)
	if material != null:
		material.albedo_color = color


func palette_mode() -> String:
	return _palette_mode


func configure(translator) -> void:
	_i18n = translator
	_apply_labels()
	if _i18n != null and _i18n.has_method("direction"):
		apply_direction(str(_i18n.direction()))


## Mirror/unmirror the bottom-left legend panel (docs/16 §11c).
func apply_direction(direction: String) -> void:
	if _legend_panel != null and is_instance_valid(_legend_panel):
		UiDirection.apply_standalone(_legend_panel, direction)


func _t(key: String, fallback: String, values: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(values) if not values.is_empty() else fallback
	var text := str(_i18n.t(key, values))
	return fallback if text.is_empty() or text.begins_with("!") else text


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	return trimmed.substr(0, LEGEND_MAX).strip_edges() if trimmed.length() > LEGEND_MAX else trimmed


func _apply_labels() -> void:
	if _legend_panel == null:
		return
	_legend_panel.accessibility_name = _t(A11Y_KEY, "Pedestrian overlay")
	for label in [_title_label, _stats_label, _counts_label]:
		if label == null:
			continue
		label.accessibility_name = _bounded(label.text)
		label.accessibility_description = _bounded(label.text)
	_refresh_legend()


func _format_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _format_float(value: float, digits: int) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, digits))
	return ("%." + str(digits) + "f") % value


func _refresh_legend() -> void:
	if _title_label == null:
		return
	_title_label.text = _t(TITLE_KEY, "Walking overlay")
	var path_count := int(_counts.get("paths", 0))
	if path_count <= 0:
		_stats_label.text = _t(EMPTY_KEY, "No paths yet · —")
		_counts_label.text = _t(
			COUNTS_KEY,
			"Paths {paths} · footpaths {footpaths} · shortcuts {shortcuts} · highlighted {highlighted}",
			{
				"paths": _format_int(0),
				"footpaths": _format_int(0),
				"shortcuts": _format_int(0),
				"highlighted": _format_int(0),
			}
		)
	else:
		_stats_label.text = _t(
			STATS_KEY,
			"Walk {time} s · avg {avg} s · shortcuts {share}% · shortest {distance} m · {trips} trips",
			{
				"time": _format_float(float(_counts.get("walk_s", 0.0)), 1),
				"avg": _format_float(float(_counts.get("walk_time_s", 0.0)), 1),
				"share": _format_float(
					float(_counts.get("shortcut_share", 0.0)) * 100.0, 0
				),
				"distance": _format_float(
					float(_counts.get("shortest_walk_m", 0.0)), 1
				),
				"trips": _format_int(int(_counts.get("trips", 0))),
			}
		)
		_counts_label.text = _t(
			COUNTS_KEY,
			"Paths {paths} · footpaths {footpaths} · shortcuts {shortcuts} · highlighted {highlighted}",
			{
				"paths": _format_int(int(_counts.get("paths", 0))),
				"footpaths": _format_int(int(_counts.get("footpaths", 0))),
				"shortcuts": _format_int(int(_counts.get("shortcuts", 0))),
				"highlighted": _format_int(int(_counts.get("highlighted_shortcuts", 0))),
			}
		)
	for label in [_title_label, _stats_label, _counts_label]:
		label.accessibility_name = _bounded(label.text)
		label.accessibility_description = _bounded(label.text)


func legend_text() -> String:
	if _stats_label == null:
		return ""
	return "\n".join([
		_title_label.text, _stats_label.text, _counts_label.text,
	])


func stats_text() -> String:
	return _stats_label.text if _stats_label != null else ""


func accessibility_snapshot() -> Dictionary:
	var rows: Array = []
	if _legend_panel != null:
		for label in [_title_label, _stats_label, _counts_label]:
			if label == null:
				continue
			rows.append({
				"name": label.accessibility_name,
				"description": label.accessibility_description,
			})
	return {
		"panel": _legend_panel.accessibility_name if _legend_panel != null else "",
		"rows": rows,
	}


# --- visibility ------------------------------------------------------------

func overlay_visible() -> bool:
	return _visible


func set_overlay_visible(visible: bool) -> bool:
	_visible = visible
	_refresh_visibility()
	return _visible


func _refresh_visibility() -> void:
	var shown := _visible
	visible = shown
	if _legend_layer != null:
		_legend_layer.visible = shown
	if _legend_panel != null:
		_legend_panel.visible = shown
	if _foot_instance != null:
		_foot_instance.visible = shown and not _foot_paths.is_empty()
	if _shortcut_instance != null:
		_shortcut_instance.visible = shown and not _shortcut_paths.is_empty()
	if _highlight_instance != null:
		_highlight_instance.visible = shown and not _highlighted_paths.is_empty()


# --- read-only projection --------------------------------------------------

## Project `pedestrian_state()` onto the pooled layers and legend. `active`
## mirrors the coverage overlay visibility (false in photo mode). Safe while
## hidden: counts and legend update, geometry stays hidden.
func refresh(core, seed: int, active := true) -> Dictionary:
	_visible = active
	_net_state = {}
	if core != null:
		_net_state = core.pedestrian_state()
	_collect_paths(core, seed)
	_apply_pool()
	_refresh_legend()
	_refresh_visibility()
	return counts()


func _collect_paths(core, seed: int) -> void:
	_paths.clear()
	_foot_paths.clear()
	_shortcut_paths.clear()
	_highlighted_paths.clear()
	var raw = _net_state.get("paths", [])
	if not (raw is Array):
		raw = []
	for row in raw:
		if not (row is Dictionary):
			continue
		var dict: Dictionary = row
		var start: PackedInt32Array = dict.get("start", PackedInt32Array())
		var end: PackedInt32Array = dict.get("end", PackedInt32Array())
		if start.size() != 2 or end.size() != 2:
			continue
		var center: PackedFloat32Array = dict.get("center", PackedFloat32Array())
		var cx := float(center[0]) if center.size() == 2 else float(start[0] + end[0]) * 0.5
		var cz := float(center[1]) if center.size() == 2 else float(start[1] + end[1]) * 0.5
		var length := float(maxi(absi(end[0] - start[0]) + absi(end[1] - start[1]), 1))
		var width := float(int(dict.get("width_m", 2)))
		var along_x := bool(dict.get("runs_along_x", start[1] == end[1]))
		var kind := str(dict.get("kind", "footpath"))
		var shortcut := kind == "shortcut" or bool(dict.get("is_shortcut", false))
		if shortcut:
			kind = "shortcut"
		# No per-path usage is exposed by the bridge: treat every shortcut as in
		# use and highlight it. This is the documented additive-free fallback.
		var highlighted := shortcut
		var ground := _ground(core, seed, cx, cz)
		var colors := OverlayPalette.pedestrian(_palette_mode)
		var row_state := {
			"id": int(dict.get("id", -1)),
			"kind": kind,
			"shortcut": shortcut,
			"in_use": highlighted,
			"highlighted": highlighted,
			"state": "highlighted" if highlighted else (
				"footpath" if not shortcut else "shortcut"
			),
			"color": colors["highlight"] if highlighted else (
				colors["footpath"] if not shortcut else colors["shortcut"]
			),
			"length_m": length,
			"width_m": width,
			"along_x": along_x,
			"center_x": cx,
			"center_z": cz,
			"ground": ground,
		}
		_paths.append(row_state)
		if shortcut:
			_shortcut_paths.append(row_state)
			if highlighted:
				_highlighted_paths.append(row_state)
		else:
			_foot_paths.append(row_state)

	var path_count := _paths.size()
	var shortcut_count := _shortcut_paths.size()
	var highlight_count := _highlighted_paths.size()
	var trips := int(_net_state.get("trips", 0))
	var walk_s := float(_net_state.get("walk_s", 0.0))
	var walk_m := float(_net_state.get("walk_m", 0.0))
	var shortcut_share := float(_net_state.get("shortcut_share", 0.0))
	var coverage := float(_net_state.get("coverage", 0.0))
	_counts = {
		"ok": true,
		"open": bool(_net_state.get("open", false)),
		"visible": _visible,
		"has_paths": path_count > 0,
		"paths": path_count,
		"footpaths": path_count - shortcut_count,
		"shortcuts": shortcut_count,
		"highlighted": highlight_count,
		"highlighted_shortcuts": highlight_count,
		"walk_m": walk_m,
		"walk_s": walk_s,
		"walk_time_s": walk_s / float(trips) if trips > 0 else 0.0,
		"shortest_walk_m": walk_m / float(trips) if trips > 0 else 0.0,
		"shortcut_share": shortcut_share,
		"trips": trips,
		"coverage": coverage,
	}


func _apply_pool() -> void:
	_apply_rows(
		_foot_multimesh, _foot_instance, _foot_paths,
		FOOTPATH_WIDTH_PAD_M, RIBBON_THICKNESS_M, BASE_RIBBON_LIFT_M
	)
	_apply_rows(
		_shortcut_multimesh, _shortcut_instance, _shortcut_paths,
		SHORTCUT_WIDTH_PAD_M, RIBBON_THICKNESS_M, BASE_RIBBON_LIFT_M
	)
	_apply_rows(
		_highlight_multimesh, _highlight_instance, _highlighted_paths,
		HIGHLIGHT_WIDTH_PAD_M, RIBBON_THICKNESS_M + 0.04, HIGHLIGHT_LIFT_M
	)


func _apply_rows(
	multimesh: MultiMesh,
	instance: MultiMeshInstance3D,
	rows: Array[Dictionary],
	width_pad_m: float,
	thickness_m: float,
	lift_m: float
) -> void:
	if multimesh == null or instance == null:
		return
	var count := mini(rows.size(), MAX_PATHS)
	multimesh.instance_count = maxi(count, 1)
	multimesh.visible_instance_count = count
	instance.visible = _visible and count > 0
	for index in count:
		var row: Dictionary = rows[index]
		var length := float(row.get("length_m", 1.0))
		var width := float(row.get("width_m", 2.0)) + width_pad_m
		var along_x := bool(row.get("along_x", true))
		var scale := (
			Vector3(length + 0.2, thickness_m, width) if along_x
			else Vector3(width, thickness_m, length + 0.2)
		)
		multimesh.set_instance_transform(
			index,
			Transform3D(
				Basis.IDENTITY.scaled(scale),
				Vector3(
					float(row.get("center_x", 0.0)),
					float(row.get("ground", 0.0)) + lift_m,
					float(row.get("center_z", 0.0))
				)
			)
		)


func _ground(core, seed: int, x: float, z: float) -> float:
	if core == null:
		return 0.0
	var sampled: float = core.world_height_at(seed, x, z)
	return maxf(0.0, sampled)


# --- smoke interface -------------------------------------------------------

func counts() -> Dictionary:
	return _counts.duplicate()


func path_count() -> int:
	return int(_counts.get("paths", 0))


func footpath_count() -> int:
	return int(_counts.get("footpaths", 0))


func shortcut_count() -> int:
	return int(_counts.get("shortcuts", 0))


func highlighted_shortcut_count() -> int:
	return int(_counts.get("highlighted_shortcuts", 0))


func highlight_states() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for row in _paths:
		out.append(row.duplicate())
	return out


func has_overlay_nodes() -> bool:
	return _foot_instance != null and _shortcut_instance != null \
		and _highlight_instance != null and _legend_layer != null \
		and _foot_instance.is_inside_tree() and _shortcut_instance.is_inside_tree() \
		and _highlight_instance.is_inside_tree()


func drawn_counts() -> Dictionary:
	return {
		"footpaths": _foot_multimesh.visible_instance_count if _foot_multimesh != null else 0,
		"shortcuts": _shortcut_multimesh.visible_instance_count if _shortcut_multimesh != null else 0,
		"highlighted": _highlight_multimesh.visible_instance_count if _highlight_multimesh != null else 0,
	}
