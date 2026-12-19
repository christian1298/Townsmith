class_name LandValueOverlay
extends Node3D

## Read-only world land-value and rent overlay (docs/100 B-100, docs/101).
##
## Draws one flat pooled footprint marker per assessed completed placement,
## coloured by its land-value band (`low` / `fair` / `high`) or its monthly
## rent level relative to the visible average (`low` / `fair` / `high`). The
## payload is the bridge's derived `land_value_state()` plus `world_placements()`
## joined by placement id; this node never calls a bridge mutator and never
## ticks or writes the land-value store, placements, economy, or save.
##
## A world with no land-value store stays empty and the legend names the
## reason instead of inventing zeros. The draw pool is capped at
## `MAX_MARKERS` completed placements in ascending id order; no per-frame work
## or allocation runs here, the world refreshes it on its overlay cadence.
## Everything is static geometry and text, so Reduced motion adds no branch.

const LandValuePanel = preload("res://land_value_panel.gd")
const UiDirection = preload("res://ui_direction.gd")
const OverlayPalette = preload("res://overlay_palette.gd")

const MODE_BAND := "band"
const MODE_RENT := "rent"
const STATE_OFF := "off"
const STATE_OK := "ok"
const STATE_EMPTY := "empty"
const STATE_UNAVAILABLE := "unavailable"

## Draw cap matching the other read-only world marker layers.
const MAX_MARKERS := 4096
const MARKER_LIFT_M := 0.12
const FOOTPRINT_MARGIN_M := 0.6
const MIN_MARKER_M := 2.0
## Rent level thresholds relative to the average drawn monthly rent.
const RENT_LOW_RATIO := 0.75
const RENT_HIGH_RATIO := 1.25

const A11Y_DESC_MAX := 120
const A11Y_LIVE_POLITE := 1

## Colorblind-aware luminance-ordered ramp: violet -> blue -> gold. Legend rows
## repeat the labels and counts so hue is never the only channel.
const LEVEL_COLORS := {
	"low": Color(0.62, 0.28, 0.78, 0.46),
	"fair": Color(0.22, 0.58, 0.88, 0.46),
	"high": Color(0.99, 0.82, 0.24, 0.52),
}

var _mesh_instance: MultiMeshInstance3D
var _legend_layer: CanvasLayer
var _legend_panel: PanelContainer
var _title: Label
var _summary: Label
var _low_label: Label
var _fair_label: Label
var _high_label: Label
var _hint: Label
var _a11y: Label
var _i18n = null
var _enabled := false
var _mode := MODE_BAND
var _state: Dictionary = {}
var _markers: Array[Dictionary] = []
var _colors: Array[Color] = []
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
var _palette_mode := "off"


func _init() -> void:
	_mesh_instance = MultiMeshInstance3D.new()
	_mesh_instance.name = "LandValueMarkers"
	var plane := PlaneMesh.new()
	plane.size = Vector2(1.0, 1.0)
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
	_build_legend()
	_apply_labels()
	_refresh_legend()
	visible = false


func _build_legend() -> void:
	_legend_layer = CanvasLayer.new()
	_legend_layer.name = "LandValueLegendLayer"
	_legend_layer.layer = 4
	add_child(_legend_layer)
	_legend_panel = PanelContainer.new()
	_legend_panel.name = "LandValueLegend"
	_legend_panel.anchor_top = 1.0
	_legend_panel.anchor_bottom = 1.0
	_legend_panel.offset_left = 16.0
	_legend_panel.offset_right = 332.0
	_legend_panel.offset_top = -198.0
	_legend_panel.offset_bottom = -16.0
	_legend_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_legend_panel.focus_mode = Control.FOCUS_NONE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.06, 0.08, 0.84)
	style.border_color = Color(0.86, 0.74, 0.42, 0.62)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	_legend_panel.add_theme_stylebox_override("panel", style)
	var box := VBoxContainer.new()
	box.name = "Rows"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 2)
	_legend_panel.add_child(box)
	_title = _make_label(box, "Title", 14, Color(0.98, 0.88, 0.60))
	_summary = _make_label(box, "Summary", 12, Color(0.86, 0.90, 0.96))
	_low_label = _make_label(box, "Low", 12, LEVEL_COLORS["low"])
	_fair_label = _make_label(box, "Fair", 12, LEVEL_COLORS["fair"])
	_high_label = _make_label(box, "High", 12, LEVEL_COLORS["high"])
	_hint = _make_label(box, "Hint", 11, Color(0.62, 0.68, 0.76))
	_legend_layer.add_child(_legend_panel)
	_legend_panel.visible = false
	_legend_layer.visible = false
	_a11y = Label.new()
	_a11y.name = "LandValueOverlayA11y"
	_a11y.custom_minimum_size = Vector2(1.0, 1.0)
	_a11y.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_a11y.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_a11y.focus_mode = Control.FOCUS_NONE
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	_legend_layer.add_child(_a11y)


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


func configure(translator) -> void:
	_i18n = translator
	_apply_labels()
	_refresh_legend()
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
	if text.is_empty() or text.begins_with("!"):
		return fallback.format(values) if not values.is_empty() else fallback
	return text


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_DESC_MAX:
		return trimmed.substr(0, A11Y_DESC_MAX).strip_edges()
	return trimmed


func _number(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _number_float(value: float, decimals: int) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, decimals))
	return ("%." + str(decimals) + "f") % value


func _dash() -> String:
	return "—"


func _apply_labels() -> void:
	if _legend_panel == null:
		return
	var title := _t("base.ui.land_value_overlay.title", "Land value overlay")
	var hint := _t("base.ui.land_value_overlay.hint", "Shift+V or Esc/B to close")
	var live_name := _t(
		"base.ui.land_value_overlay.a11y.live", "Land value overlay announcements"
	)
	_title.text = title
	_title.accessibility_name = _bounded(title)
	_title.accessibility_description = _bounded(title)
	_hint.text = hint
	_hint.accessibility_name = _bounded(hint)
	_hint.accessibility_description = _bounded(hint)
	_legend_panel.accessibility_name = _bounded(title)
	_legend_panel.accessibility_description = _bounded(hint)
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	_a11y.accessibility_name = _bounded(live_name)
	_a11y.accessibility_description = _bounded(live_name)


func _set_label_text(label: Label, text: String) -> void:
	label.text = text
	label.accessibility_name = _bounded(text)
	label.accessibility_description = _bounded(text)


func _apply_level_colors() -> void:
	if _low_label == null:
		return
	var levels := OverlayPalette.land_value_levels(_palette_mode)
	_low_label.add_theme_color_override("font_color", levels["low"])
	_fair_label.add_theme_color_override("font_color", levels["fair"])
	_high_label.add_theme_color_override("font_color", levels["high"])


func _refresh_legend() -> void:
	if _summary == null:
		return
	_apply_level_colors()
	var state_code := str(_state.get("state", STATE_OFF))
	var count := int(_state.get("count", 0))
	var summary_text := ""
	if state_code == STATE_OK:
		if _mode == MODE_RENT:
			summary_text = _t(
				"base.ui.land_value_overlay.summary_rent",
				"{count} buildings · average rent {rent}",
				{
					"count": _number(count),
					"rent": _number(roundi(float(_state.get("average_rent", 0.0)))),
				}
			)
		else:
			summary_text = _t(
				"base.ui.land_value_overlay.summary_band",
				"{count} buildings · average {average}",
				{
					"count": _number(count),
					"average": _number_float(float(_state.get("average_value", 0.0)), 2),
				}
			)
	elif state_code == STATE_EMPTY:
		summary_text = _t(
			"base.ui.land_value_overlay.empty_none",
			"No completed buildings to assess."
		)
	else:
		summary_text = _t(
			"base.ui.land_value_overlay.empty_closed",
			"No land values yet. Open Ctrl+V to assess."
		)
	_set_label_text(_summary, summary_text)
	var has_counts := state_code == STATE_OK or state_code == STATE_EMPTY
	var low_text := _dash()
	var fair_text := _dash()
	var high_text := _dash()
	if has_counts:
		low_text = _number(int(_state.get("low", 0)))
		fair_text = _number(int(_state.get("fair", 0)))
		high_text = _number(int(_state.get("high", 0)))
	if _mode == MODE_RENT:
		_set_label_text(_low_label, _t(
			"base.ui.land_value_overlay.rent.row.low", "Low rent: {count}",
			{"count": low_text}
		))
		_set_label_text(_fair_label, _t(
			"base.ui.land_value_overlay.rent.row.fair", "Mid rent: {count}",
			{"count": fair_text}
		))
		_set_label_text(_high_label, _t(
			"base.ui.land_value_overlay.rent.row.high", "High rent: {count}",
			{"count": high_text}
		))
	else:
		_set_label_text(_low_label, _t(
			"base.ui.land_value_overlay.row.low", "Low: {count}",
			{"count": low_text}
		))
		_set_label_text(_fair_label, _t(
			"base.ui.land_value_overlay.row.fair", "Fair: {count}",
			{"count": fair_text}
		))
		_set_label_text(_high_label, _t(
			"base.ui.land_value_overlay.row.high", "High: {count}",
			{"count": high_text}
		))
	_hint.accessibility_name = _bounded(_hint.text)
	_hint.accessibility_description = _bounded(_hint.text)


# --- visibility and mode ---------------------------------------------------

## Re-skin existing markers and legend for a colour mode without re-reading
## the bridge; `off` restores the shipped constants exactly.
func set_palette_mode(mode) -> String:
	_palette_mode = OverlayPalette.sanitize_mode(mode)
	var levels := OverlayPalette.land_value_levels(_palette_mode)
	_colors.clear()
	for index in _markers.size():
		var marker: Dictionary = _markers[index]
		var color: Color = levels.get(
			str(marker.get("level", "fair")), levels["fair"]
		)
		marker["color"] = color
		_colors.append(color)
	_apply_level_colors()
	_apply_pool()
	return _palette_mode


func palette_mode() -> String:
	return _palette_mode


func overlay_visible() -> bool:
	return _enabled


func is_enabled() -> bool:
	return _enabled


func mode() -> String:
	return _mode


func set_mode(value: String) -> bool:
	if value != MODE_BAND and value != MODE_RENT:
		return false
	if _mode == value:
		return false
	_mode = value
	_refresh_legend()
	return true


func set_overlay_visible(value: bool) -> bool:
	_enabled = value
	_refresh_visible()
	return _enabled


func _refresh_visible() -> void:
	visible = _enabled
	_legend_layer.visible = _enabled
	_legend_panel.visible = _enabled
	if _mesh_instance != null:
		_mesh_instance.visible = _enabled and not _markers.is_empty()


## Nodes the world photo mode hides/restores as one overlay.
func photo_items() -> Array:
	return [self, _legend_layer, _legend_panel]


# --- read-only projection --------------------------------------------------

static func band_for_value(value: float) -> String:
	if not is_finite(value):
		return "fair"
	if value < LandValuePanel.BAND_LOW_BELOW:
		return "low"
	if value >= LandValuePanel.BAND_HIGH_FROM:
		return "high"
	return "fair"


static func rent_level_for(rent: float, average: float) -> String:
	if not is_finite(rent):
		rent = 0.0
	if not is_finite(average) or average <= 0.0:
		return "low" if rent <= 0.0 else "fair"
	if rent < average * RENT_LOW_RATIO:
		return "low"
	if rent >= average * RENT_HIGH_RATIO:
		return "high"
	return "fair"


## Rebuild the pooled marker layer from bridge payload copies. `land_state` is
## `land_value_state()`; `placements` is `world_placements()`. Read-only.
func refresh(land_state: Dictionary, placements: Dictionary) -> Dictionary:
	_apply_labels()
	_markers.clear()
	_colors.clear()
	var state := {
		"ok": true,
		"enabled": _enabled,
		"mode": _mode,
		"available": false,
		"state": STATE_OFF,
		"total": 0,
		"count": 0,
		"truncated": 0,
		"skipped": 0,
		"low": 0,
		"fair": 0,
		"high": 0,
		"average_value": 0.0,
		"average_rent": 0.0,
		"land_checksum": str(land_state.get("checksum", "")),
	}
	if not _enabled:
		_state = state
		_apply_pool()
		_refresh_legend()
		_refresh_visible()
		return _state.duplicate(true)
	var land_open := bool(land_state.get("ok", false)) \
		and bool(land_state.get("open", false))
	if not land_open:
		state["state"] = STATE_UNAVAILABLE
		_state = state
		_apply_pool()
		_refresh_legend()
		_refresh_visible()
		return _state.duplicate(true)
	state["available"] = true
	var placement_by_id := {}
	var placement_list = placements.get("placements", [])
	if placement_list is Array:
		for placement in placement_list:
			if placement is Dictionary:
				var pid := int((placement as Dictionary).get("id", -1))
				if pid >= 0:
					placement_by_id[pid] = placement
	var rows = land_state.get("placements", [])
	var row_list: Array = rows if rows is Array else []
	state["total"] = row_list.size()
	var candidates: Array[Dictionary] = []
	var value_sum := 0.0
	var rent_sum := 0.0
	var skipped := 0
	var truncated := 0
	# Bridge rows iterate in ascending placement id; keep that deterministic
	# order for the cap and for equal-order rendering.
	for row in row_list:
		if not (row is Dictionary):
			skipped += 1
			continue
		var item: Dictionary = row
		var placement_id := int(item.get("placement_id", -1))
		var placement: Dictionary = placement_by_id.get(placement_id, {})
		var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
		var footprint: PackedFloat32Array = placement.get("footprint", PackedFloat32Array())
		if placement_id < 0 or placement.is_empty() or center.size() != 3 \
				or footprint.size() != 2:
			skipped += 1
			continue
		var x := float(center[0])
		var y := float(center[1])
		var z := float(center[2])
		var width := absf(float(footprint[0]))
		var depth := absf(float(footprint[1]))
		if not (is_finite(x) and is_finite(y) and is_finite(z) \
				and is_finite(width) and is_finite(depth)):
			skipped += 1
			continue
		if width <= 0.0 or depth <= 0.0:
			skipped += 1
			continue
		if candidates.size() >= MAX_MARKERS:
			truncated += 1
			continue
		var value := float(item.get("value", 1.0))
		var rent := float(item.get("monthly_rent", 0.0))
		if not is_finite(value):
			value = 1.0
		if not is_finite(rent):
			rent = 0.0
		candidates.append({
			"placement_id": placement_id,
			"kind": str(item.get("kind", "")),
			"x": x,
			"y": y,
			"z": z,
			"width": maxf(width + FOOTPRINT_MARGIN_M, MIN_MARKER_M),
			"depth": maxf(depth + FOOTPRINT_MARGIN_M, MIN_MARKER_M),
			"value": value,
			"monthly_rent": rent,
			"band": band_for_value(value),
		})
		value_sum += value
		rent_sum += rent
	state["skipped"] = skipped
	state["truncated"] = truncated
	if candidates.is_empty():
		state["state"] = STATE_EMPTY
		_state = state
		_apply_pool()
		_refresh_legend()
		_refresh_visible()
		return _state.duplicate(true)
	var count := candidates.size()
	var average_value := value_sum / float(count)
	var average_rent := rent_sum / float(count)
	var low_count := 0
	var fair_count := 0
	var high_count := 0
	for candidate in candidates:
		var rent_level := rent_level_for(float(candidate.get("monthly_rent", 0.0)), average_rent)
		var level := str(candidate.get("band", "fair"))
		if _mode == MODE_RENT:
			level = rent_level
		var levels := OverlayPalette.land_value_levels(_palette_mode)
		var color: Color = levels.get(level, levels["fair"])
		match level:
			"low":
				low_count += 1
			"high":
				high_count += 1
			_:
				fair_count += 1
		var marker: Dictionary = candidate
		marker["rent_level"] = rent_level
		marker["level"] = level
		marker["color"] = color
		_markers.append(marker)
		_colors.append(color)
	state["state"] = STATE_OK
	state["count"] = count
	state["low"] = low_count
	state["fair"] = fair_count
	state["high"] = high_count
	state["average_value"] = average_value
	state["average_rent"] = average_rent
	_state = state
	_apply_pool()
	_refresh_legend()
	_refresh_visible()
	return _state.duplicate(true)


func _apply_pool() -> void:
	var mesh: MultiMesh = _mesh_instance.multimesh
	var count := _markers.size()
	mesh.instance_count = count
	for index in count:
		var marker: Dictionary = _markers[index]
		mesh.set_instance_transform(
			index,
			Transform3D(
				Basis.IDENTITY.scaled(Vector3(
					float(marker.get("width", MIN_MARKER_M)),
					1.0,
					float(marker.get("depth", MIN_MARKER_M))
				)),
				Vector3(
					float(marker.get("x", 0.0)),
					float(marker.get("y", 0.0)) + MARKER_LIFT_M,
					float(marker.get("z", 0.0))
				)
			)
		)
		var levels := OverlayPalette.land_value_levels(_palette_mode)
		mesh.set_instance_color(
			index, marker.get("color", levels["fair"]) as Color
		)
	_mesh_instance.visible = _enabled and count > 0


func clear() -> void:
	_markers.clear()
	_colors.clear()
	_state = {}
	_apply_pool()
	_refresh_legend()
	_refresh_visible()


# --- announcements and smoke interface -------------------------------------

func announce_event(kind: String) -> void:
	var message := ""
	match kind:
		"opened":
			message = _t(
				"base.ui.land_value_overlay.opened",
				"Land value overlay on. {count} buildings.",
				{"count": _number(int(_state.get("count", 0)))}
			)
		"closed":
			message = _t(
				"base.ui.land_value_overlay.closed", "Land value overlay off."
			)
		"mode_band":
			message = _t(
				"base.ui.land_value_overlay.mode_band", "Showing land value bands."
			)
		"mode_rent":
			message = _t(
				"base.ui.land_value_overlay.mode_rent", "Showing rent levels."
			)
	if message.strip_edges().is_empty():
		return
	message = _bounded(message)
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	_a11y.text = message
	_a11y.accessibility_name = _bounded(message)
	_a11y.accessibility_description = _bounded(message)


func state() -> Dictionary:
	return _state.duplicate(true)


func marker_count() -> int:
	return _markers.size()


func markers() -> Array[Dictionary]:
	return _markers.duplicate(true)


func colors() -> Array[Color]:
	return _colors.duplicate()


func counts() -> Dictionary:
	return {
		"low": int(_state.get("low", 0)),
		"fair": int(_state.get("fair", 0)),
		"high": int(_state.get("high", 0)),
		"count": int(_state.get("count", 0)),
	}


func title_text() -> String:
	return _title.text if _title != null else ""


func summary_text() -> String:
	return _summary.text if _summary != null else ""


func hint_text() -> String:
	return _hint.text if _hint != null else ""


func row_text(level: String) -> String:
	match level:
		"low":
			return _low_label.text if _low_label != null else ""
		"high":
			return _high_label.text if _high_label != null else ""
		_:
			return _fair_label.text if _fair_label != null else ""


func legend_text() -> String:
	return "\n".join([
		_title.text, _summary.text, _low_label.text, _fair_label.text,
		_high_label.text, _hint.text,
	])


func empty_visible() -> bool:
	var state_code := str(_state.get("state", STATE_OFF))
	return state_code == STATE_EMPTY or state_code == STATE_UNAVAILABLE


func empty_text() -> String:
	return _summary.text if empty_visible() else ""


func live_region() -> Label:
	return _a11y


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func accessibility_snapshot() -> Dictionary:
	var rows: Array = []
	for label in [_title, _summary, _low_label, _fair_label, _high_label, _hint]:
		rows.append({
			"name": str(label.accessibility_name),
			"description": str(label.accessibility_description),
		})
	return {
		"panel": str(_legend_panel.accessibility_name),
		"panel_description": str(_legend_panel.accessibility_description),
		"rows": rows,
		"live": str(_a11y.accessibility_name),
		"live_description": str(_a11y.accessibility_description),
		"live_level": int(_a11y.accessibility_live),
	}
