extends Control

## Read-only per-cell land-value hover tooltip and pinned inspector
## (docs/57 §5.1, docs/101).
##
## The world owns pointer hit-testing and feeds whole-metre cells here through
## `request_hover()` / `click_cell()`. This node owns the bounded query path:
## at most one bridge `land_value_cell(seed, cell_x, cell_z)` resolution per
## `QUERY_INTERVAL` (driven by the world's simulated/direct `step()`), one
## small LRU cache (`CACHE_CAP` cells), a per-session query budget, and honest
## missing markers (`— (reason)`) for every absent/non-finite field. It never
## ticks, writes a store, or changes a save/checksum.
##
## The compact panel is clamped inside the viewport and scrolls vertically so
## it stays usable at 200% layout scale. Every data row is forced LTR inside a
## mirrored RTL locale; labels are localized EN/DE and bounded to <=120
## characters for accessibility names/descriptions after pseudo expansion.
## Reduced motion is inherently safe: the panel has no animation branch.

signal closed

const Design = preload("res://ui_theme.gd")
const LandValueHeatmap = preload("res://land_value_heatmap.gd")

const QUERY_INTERVAL := 0.15
const CACHE_CAP := 64
const SESSION_QUERY_CAP := 1024
const WORLD_COORD_MAX := 1000000
const A11Y_LIMIT := 120
const A11Y_LIVE_POLITE := 1
const INVALID_CELL := Vector2i(-999999999, -999999999)
const PANEL_WIDTH := 360.0
const PANEL_MIN_WIDTH := 200.0
const PANEL_MIN_HEIGHT := 160.0
const PANEL_VIEWPORT_MARGIN := 8.0
const PANEL_CURSOR_OFFSET := Vector2(16.0, 16.0)
const ROW_ESTIMATE := 18.0
const PANEL_CHROME_ESTIMATE := 118.0

const SIGNAL_KEYS: Array[String] = [
	"school_coverage",
	"clinic_coverage",
	"fire_coverage",
	"police_coverage",
	"water_coverage",
	"power_coverage",
	"park_share",
	"crime_safety",
	"industry_proximity",
	"road_noise",
	"condition",
]

const SIGNAL_LABEL_KEYS := {
	"school_coverage": "base.ui.land_value.inspector.signal.school_coverage",
	"clinic_coverage": "base.ui.land_value.inspector.signal.clinic_coverage",
	"fire_coverage": "base.ui.land_value.inspector.signal.fire_coverage",
	"police_coverage": "base.ui.land_value.inspector.signal.police_coverage",
	"water_coverage": "base.ui.land_value.inspector.signal.water_coverage",
	"power_coverage": "base.ui.land_value.inspector.signal.power_coverage",
	"park_share": "base.ui.land_value.inspector.signal.park_share",
	"crime_safety": "base.ui.land_value.inspector.signal.crime_safety",
	"industry_proximity": "base.ui.land_value.inspector.signal.industry_proximity",
	"road_noise": "base.ui.land_value.inspector.signal.road_noise",
	"condition": "base.ui.land_value.inspector.signal.condition",
}

const SIGNAL_FALLBACKS := {
	"school_coverage": "School coverage",
	"clinic_coverage": "Clinic coverage",
	"fire_coverage": "Fire coverage",
	"police_coverage": "Police coverage",
	"water_coverage": "Water coverage",
	"power_coverage": "Power coverage",
	"park_share": "Park share",
	"crime_safety": "Crime safety",
	"industry_proximity": "Industry proximity",
	"road_noise": "Road noise",
	"condition": "Condition",
}

const BAND_KEYS := {
	"low": "base.ui.land_value.inspector.band_low",
	"fair": "base.ui.land_value.inspector.band_fair",
	"high": "base.ui.land_value.inspector.band_high",
}

const BAND_FALLBACKS := {
	"low": "Low",
	"fair": "Fair",
	"high": "High",
}

const FIELD_ROW_KEYS := [
	"cell",
	"placement",
	"score",
	"rent_factor",
	"rent_residential_per_m2_month",
	"rent_business_per_m2_month",
]

var _i18n = null
var _core = null
var _seed := 2026

var _active := false
var _panel: Panel
var _margin: MarginContainer
var _outer: VBoxContainer
var _title: Label
var _badge: Label
var _state_label: Label
var _scroll: ScrollContainer
var _rows_box: VBoxContainer
var _hint: Label
var _pin_button: Button
var _close_button: Button
var _live: Label

var _key_labels: Dictionary = {}
var _value_labels: Dictionary = {}
var _row_order: Array[String] = []
var _panel_anchor := Vector2(24.0, 24.0)

var _pending_cell := INVALID_CELL
var _pending_pin := false
var _resolved_cell := INVALID_CELL
var _resolved_payload: Dictionary = {}
var _model: Dictionary = {}
var _pinned := false
var _pinned_cell := INVALID_CELL
var _cooldown := 0.0

# Bounded LRU cache and read-only counters for tests/diagnostics.
var _cache: Dictionary = {}
var _cache_order: Array[String] = []
var _queries := 0
var _cache_hits := 0
var _coalesced := 0
var _throttled := 0
var _session_queries := 0
var _pinned_ignored := 0
var _announce_count := 0
var _last_announcement := ""
var _last_announcement_kind := ""


static func is_finite_number(value) -> bool:
	var kind := typeof(value)
	if kind != TYPE_INT and kind != TYPE_FLOAT:
		return false
	return is_finite(float(value))


static func _missing_field(reason: String) -> Dictionary:
	return {
		"present": false,
		"finite": false,
		"value": null,
		"reason": reason,
	}


static func _read_field(source: Dictionary, key: String) -> Dictionary:
	if not source.has(key):
		return _missing_field("missing")
	var raw = source.get(key, null)
	if raw == null:
		return _missing_field("missing")
	var kind := typeof(raw)
	if kind != TYPE_INT and kind != TYPE_FLOAT:
		var field := _missing_field("invalid")
		field["present"] = true
		return field
	var value := float(raw)
	if not is_finite(value):
		var field := _missing_field("non_finite")
		field["present"] = true
		return field
	return {
		"present": true,
		"finite": true,
		"value": value,
		"reason": "",
	}


static func _read_int_field(source: Dictionary, key: String) -> Dictionary:
	var field := _read_field(source, key)
	if not bool(field.get("finite", false)):
		return field
	var value := float(field.get("value", 0.0))
	if value != floorf(value):
		return {
			"present": true,
			"finite": false,
			"value": null,
			"reason": "invalid",
		}
	field["int_value"] = int(value)
	return field


static func _read_score(payload: Dictionary) -> Dictionary:
	if payload.has("score"):
		return _read_field(payload, "score")
	if payload.has("value"):
		return _read_field(payload, "value")
	return _missing_field("missing")


## Pure, engine-free projection of one `land_value_cell()` payload (or a
## malformed payload in tests) into normalized fields with explicit missing
## reasons. Never fabricates zeros for absent/non-finite data.
static func build_model(payload: Dictionary) -> Dictionary:
	var model := {
		"ok": false,
		"available": false,
		"state": "error",
		"reason": "query_error",
		"error_code": "query_error",
		"land_values_open": false,
		"checksum": "",
		"cell_x": {"present": false, "finite": false, "value": null, "reason": "missing"},
		"cell_z": {"present": false, "finite": false, "value": null, "reason": "missing"},
		"placement_id": {"present": false, "finite": false, "value": null, "reason": "missing"},
		"score": _missing_field("missing"),
		"band": "missing",
		"rent_factor": _missing_field("missing"),
		"rent_residential_per_m2_month": _missing_field("missing"),
		"rent_business_per_m2_month": _missing_field("missing"),
		"signals": {},
		"missing_fields": [],
	}
	var signals: Dictionary = {}
	for signal_key in SIGNAL_KEYS:
		signals[signal_key] = _missing_field("missing")
	model["signals"] = signals
	if not bool(payload.get("ok", false)):
		if payload.has("ok"):
			model["error_code"] = str(payload.get("error_code", "query_error"))
			if str(model["error_code"]).is_empty():
				model["error_code"] = "query_error"
			model["reason"] = str(model["error_code"])
		else:
			model["error_code"] = "query_error"
			model["reason"] = "query_error"
		# Still surface any malformed coordinates/fields honestly as missing.
		_collect_fields(model, payload)
		return model
	model["ok"] = true
	model["land_values_open"] = bool(payload.get("land_values_open", false))
	model["checksum"] = str(payload.get("checksum", ""))
	if not bool(payload.get("available", false)):
		var reason := str(payload.get("reason", "unavailable"))
		if reason.is_empty():
			reason = "unavailable"
		model["state"] = "unavailable"
		model["reason"] = reason
		model["error_code"] = reason
		_collect_fields(model, payload)
		return model
	model["available"] = true
	model["state"] = "ok"
	model["reason"] = ""
	model["error_code"] = ""
	_collect_fields(model, payload)
	return model


static func _collect_fields(model: Dictionary, payload: Dictionary) -> void:
	model["cell_x"] = _read_int_field(payload, "cell_x")
	model["cell_z"] = _read_int_field(payload, "cell_z")
	model["placement_id"] = _read_int_field(payload, "placement_id")
	model["score"] = _read_score(payload)
	model["rent_factor"] = _read_field(payload, "rent_factor")
	model["rent_residential_per_m2_month"] = _read_field(
		payload, "rent_residential_per_m2_month"
	)
	model["rent_business_per_m2_month"] = _read_field(
		payload, "rent_business_per_m2_month"
	)
	var sheet: Dictionary = {}
	var model_signals: Dictionary = model.get("signals", {})
	var raw_signals = payload.get("signals", null)
	if raw_signals is Dictionary:
		sheet = raw_signals
	var signal_source_present := raw_signals is Dictionary
	for signal_key in SIGNAL_KEYS:
		if signal_source_present:
			var field := _read_field(sheet, signal_key)
			if not bool(field.get("finite", false)) \
					and str(field.get("reason", "")) == "missing":
				field["reason"] = "missing"
			model_signals[signal_key] = field
		else:
			var field := _missing_field("missing")
			if raw_signals != null:
				field = _missing_field("invalid")
				field["present"] = true
			model_signals[signal_key] = field
	model["signals"] = model_signals
	var score_field: Dictionary = model.get("score", {})
	if bool(score_field.get("finite", false)):
		model["band"] = LandValueHeatmap.bucket_for(float(score_field.get("value", 0.0)))
	else:
		model["band"] = "missing"
	var missing: Array[String] = []
	if not bool((model["cell_x"] as Dictionary).get("finite", false)):
		missing.append("cell_x")
	if not bool((model["cell_z"] as Dictionary).get("finite", false)):
		missing.append("cell_z")
	if not bool((model["placement_id"] as Dictionary).get("finite", false)):
		missing.append("placement_id")
	for key in [
		"score",
		"rent_factor",
		"rent_residential_per_m2_month",
		"rent_business_per_m2_month",
	]:
		if not bool((model[key] as Dictionary).get("finite", false)):
			missing.append(key)
	for signal_key in SIGNAL_KEYS:
		if not bool((model_signals[signal_key] as Dictionary).get("finite", false)):
			missing.append("signal.%s" % signal_key)
	model["missing_fields"] = missing


func _init() -> void:
	name = "LandValueInspector"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	visible = false


func _t(key: String, fallback: String, values: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(values) if not values.is_empty() else fallback
	var text := str(_i18n.t(key, values))
	if text.is_empty() or text.begins_with("!"):
		return fallback.format(values) if not values.is_empty() else fallback
	return text


func _format_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _format_float(value: float, decimals: int) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, decimals))
	return ("%." + str(decimals) + "f") % value


func _clip(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_LIMIT:
		trimmed = trimmed.substr(0, A11Y_LIMIT)
	return trimmed


func configure(translator, core_obj = null, seed: int = 2026) -> void:
	_i18n = translator
	_core = core_obj
	_seed = seed
	_apply_labels()
	apply_theme()
	apply_direction("ltr")
	_refresh_badges()


func _set_text(control: Control, text: String) -> void:
	if control == null:
		return
	if control is Label:
		(control as Label).text = text
	elif control is Button:
		(control as Button).text = text
	control.accessibility_name = _clip(text)
	control.accessibility_description = _clip(text)


func _apply_labels() -> void:
	if _panel == null:
		return
	_set_text(_title, _t("base.ui.land_value.inspector.title", "Land value cell"))
	_set_text(_hint, _t("base.ui.land_value.inspector.hint", "Click a cell to pin · Esc closes."))
	_set_text(_pin_button, _t("base.ui.land_value.inspector.pin", "Pin"))
	_pin_button.tooltip_text = _t(
		"base.ui.land_value.inspector.pin_desc",
		"Pin or unpin the hovered land value cell."
	)
	_pin_button.accessibility_name = _clip(
		_t("base.ui.land_value.inspector.pin", "Pin")
	)
	_pin_button.accessibility_description = _clip(
		_t(
			"base.ui.land_value.inspector.pin_desc",
			"Pin or unpin the hovered land value cell."
		)
	)
	_set_text(_close_button, _t("base.ui.land_value.inspector.close", "Close"))
	_close_button.tooltip_text = _t(
		"base.ui.land_value.inspector.close_desc", "Close land value inspector."
	)
	_close_button.accessibility_name = _clip(
		_t("base.ui.land_value.inspector.close", "Close")
	)
	_close_button.accessibility_description = _clip(
		_t("base.ui.land_value.inspector.close_desc", "Close land value inspector.")
	)
	_set_text(
		_live,
		_t("base.ui.land_value.inspector.live", "Land value inspector announcements")
	)
	_live.accessibility_live = A11Y_LIVE_POLITE
	_live.accessibility_name = _clip(
		_t("base.ui.land_value.inspector.live", "Land value inspector announcements")
	)
	_live.accessibility_description = _clip(
		_t("base.ui.land_value.inspector.live", "Land value inspector announcements")
	)
	_panel.accessibility_name = _clip(
		_t("base.ui.land_value.inspector.a11y_name", "Land value cell inspector")
	)
	_panel.accessibility_description = _clip(
		_t(
			"base.ui.land_value.inspector.a11y_desc",
			"Read-only per-cell land value and rent details."
		)
	)
	_apply_row_keys()
	if not _model.is_empty():
		_render_model(_model)


func _build_ui() -> void:
	_panel = Panel.new()
	_panel.name = "InspectorPanel"
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.focus_mode = Control.FOCUS_NONE
	_panel.clip_contents = true
	_panel.visible = false
	add_child(_panel)
	_margin = MarginContainer.new()
	_margin.name = "InspectorMargin"
	_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		_margin.add_theme_constant_override(side, 8)
	_panel.add_child(_margin)
	_outer = VBoxContainer.new()
	_outer.name = "InspectorOuter"
	_outer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_outer.add_theme_constant_override("separation", 4)
	_margin.add_child(_outer)
	var header := HBoxContainer.new()
	header.name = "InspectorHeader"
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_theme_constant_override("separation", 6)
	_outer.add_child(header)
	_title = Label.new()
	_title.name = "InspectorTitle"
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.add_theme_font_size_override("font_size", 15)
	header.add_child(_title)
	_badge = Label.new()
	_badge.name = "InspectorBadge"
	_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_badge.add_theme_font_size_override("font_size", 11)
	header.add_child(_badge)
	_state_label = Label.new()
	_state_label.name = "InspectorState"
	_state_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_state_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_state_label.add_theme_font_size_override("font_size", 12)
	_outer.add_child(_state_label)
	_scroll = ScrollContainer.new()
	_scroll.name = "InspectorScroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.focus_mode = Control.FOCUS_NONE
	_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_outer.add_child(_scroll)
	_rows_box = VBoxContainer.new()
	_rows_box.name = "InspectorRows"
	_rows_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_box.add_theme_constant_override("separation", 2)
	_scroll.add_child(_rows_box)
	_add_key_row("cell")
	_add_key_row("placement")
	_add_key_row("score")
	_add_key_row("rent_factor")
	_add_key_row("rent_residential_per_m2_month")
	_add_key_row("rent_business_per_m2_month")
	_add_section_label("signals")
	for signal_key in SIGNAL_KEYS:
		_add_key_row("signal.%s" % signal_key)
	_hint = Label.new()
	_hint.name = "InspectorHint"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint.add_theme_font_size_override("font_size", 11)
	_outer.add_child(_hint)
	var buttons := HBoxContainer.new()
	buttons.name = "InspectorButtons"
	buttons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	buttons.add_theme_constant_override("separation", 6)
	_outer.add_child(buttons)
	_pin_button = Button.new()
	_pin_button.name = "InspectorPinButton"
	_pin_button.focus_mode = Control.FOCUS_ALL
	_pin_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_pin_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pin_button.pressed.connect(_on_pin_pressed)
	buttons.add_child(_pin_button)
	_close_button = Button.new()
	_close_button.name = "InspectorCloseButton"
	_close_button.focus_mode = Control.FOCUS_ALL
	_close_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_close_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_close_button.pressed.connect(_on_close_pressed)
	buttons.add_child(_close_button)
	_live = Label.new()
	_live.name = "LandValueInspectorA11y"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)


func _add_key_row(row_key: String) -> void:
	_row_order.append(row_key)
	var row := HBoxContainer.new()
	row.name = "Row_%s" % row_key
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.layout_direction = Control.LAYOUT_DIRECTION_LTR
	row.add_theme_constant_override("separation", 6)
	_rows_box.add_child(row)
	var key_label := Label.new()
	key_label.name = "Key_%s" % row_key
	key_label.custom_minimum_size = Vector2(132.0, 0.0)
	key_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	key_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	key_label.layout_direction = Control.LAYOUT_DIRECTION_LTR
	key_label.text_direction = Control.TEXT_DIRECTION_LTR
	key_label.add_theme_font_size_override("font_size", 11)
	row.add_child(key_label)
	var value_label := Label.new()
	value_label.name = "Value_%s" % row_key
	value_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	value_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	value_label.layout_direction = Control.LAYOUT_DIRECTION_LTR
	value_label.text_direction = Control.TEXT_DIRECTION_LTR
	value_label.add_theme_font_size_override("font_size", 11)
	row.add_child(value_label)
	_key_labels[row_key] = key_label
	_value_labels[row_key] = value_label


func _add_section_label(section_key: String) -> void:
	_row_order.append(section_key)
	var label := Label.new()
	label.name = "Section_%s" % section_key
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.layout_direction = Control.LAYOUT_DIRECTION_LTR
	label.text_direction = Control.TEXT_DIRECTION_LTR
	label.add_theme_font_size_override("font_size", 12)
	_rows_box.add_child(label)
	_key_labels[section_key] = label


func apply_theme() -> void:
	if _panel == null:
		return
	var panel_role := func() -> StyleBox: return Design.card()
	Design.set_style_role(_panel, &"panel", panel_role)
	for label in [_title, _badge, _state_label, _hint]:
		if label == null:
			continue
		var role := "text" if label == _title else "text_muted"
		if label == _badge:
			role = "accent"
		Design.set_color_role(label, &"font_color", role)
	for row_key in _key_labels.keys():
		var key_label: Label = _key_labels[row_key]
		var key_role := "accent"
		if row_key.begins_with("signal.") or row_key in FIELD_ROW_KEYS:
			key_role = "text_muted"
		Design.set_color_role(key_label, &"font_color", key_role)
		if row_key in FIELD_ROW_KEYS or row_key.begins_with("signal."):
			var value_label: Label = _value_labels.get(row_key, null)
			if value_label != null:
				Design.set_color_role(value_label, &"font_color", "text")
	if _scroll != null:
		_scroll.theme = Design.scroll_theme()
	var styles: Dictionary = Design.button_styles(Design.BUTTON_SECONDARY)
	var colors: Dictionary = Design.button_colors(Design.BUTTON_SECONDARY)
	for button in [_pin_button, _close_button]:
		if button == null:
			continue
		for state in styles:
			button.add_theme_stylebox_override(state, styles[state])
		for item in colors:
			button.add_theme_color_override(item, colors[item])
		button.add_theme_font_size_override("font_size", 12)
	Design.replay_roles(self)

## Mirror the panel shell for RTL while keeping every data row and value LTR.
func apply_direction(direction: String) -> void:
	var rtl := direction.strip_edges().to_lower() == "rtl"
	layout_direction = (
		Control.LAYOUT_DIRECTION_RTL if rtl else Control.LAYOUT_DIRECTION_LTR
	)
	for row_key in _row_order:
		var row_label: Label = _key_labels.get(row_key, null)
		if row_label != null:
			row_label.layout_direction = Control.LAYOUT_DIRECTION_LTR
			row_label.text_direction = Control.TEXT_DIRECTION_LTR
		var value_label: Label = _value_labels.get(row_key, null)
		if value_label != null:
			value_label.layout_direction = Control.LAYOUT_DIRECTION_LTR
			value_label.text_direction = Control.TEXT_DIRECTION_LTR
	if _outer != null:
		_outer.layout_direction = (
			Control.LAYOUT_DIRECTION_RTL if rtl else Control.LAYOUT_DIRECTION_LTR
		)
	if _rows_box != null:
		_rows_box.layout_direction = Control.LAYOUT_DIRECTION_LTR
	_apply_labels()
	if not _model.is_empty():
		_layout_panel()


func _apply_row_keys() -> void:
	if _key_labels.is_empty():
		return
	var keys := {
		"cell": ["base.ui.land_value.inspector.coord", "Cell"],
		"placement": ["base.ui.land_value.inspector.placement", "Placement"],
		"score": ["base.ui.land_value.inspector.score", "Score"],
		"rent_factor": ["base.ui.land_value.inspector.rent_factor", "Rent factor"],
		"rent_residential_per_m2_month": [
			"base.ui.land_value.inspector.rent_residential",
			"Residential /m²/mo",
		],
		"rent_business_per_m2_month": [
			"base.ui.land_value.inspector.rent_business",
			"Business /m²/mo",
		],
	}
	for row_key in keys.keys():
		var entry: Array = keys[row_key]
		_set_text(
			_key_labels[row_key],
			_t(str(entry[0]), str(entry[1]))
		)
	for signal_key in SIGNAL_KEYS:
		var row_key := "signal.%s" % signal_key
		_set_text(
			_key_labels[row_key],
			_t(str(SIGNAL_LABEL_KEYS[signal_key]), str(SIGNAL_FALLBACKS[signal_key]))
		)
	_set_text(
		_key_labels["signals"],
		_t("base.ui.land_value.inspector.signals", "Signals")
	)


func _band_text(band: String) -> String:
	if BAND_FALLBACKS.has(band):
		return _t(str(BAND_KEYS[band]), str(BAND_FALLBACKS[band]))
	return band if not band.is_empty() else _t(
		"base.ui.land_value.inspector.reason_missing", "missing"
	)


func _missing_text(reason_code: String) -> String:
	var reason := reason_code.strip_edges()
	match reason:
		"missing":
			reason = _t("base.ui.land_value.inspector.reason_missing", "missing")
		"non_finite":
			reason = _t("base.ui.land_value.inspector.reason_non_finite", "non-finite")
		"invalid":
			reason = _t("base.ui.land_value.inspector.reason_invalid", "invalid")
		_:
			if reason.is_empty():
				reason = _t("base.ui.land_value.inspector.reason_missing", "missing")
	return _t(
		"base.ui.land_value.inspector.missing_marker",
		"— ({reason})",
		{"reason": reason}
	)


func _field_text(field: Dictionary, formatter: Callable) -> String:
	if bool(field.get("finite", false)):
		return str(formatter.call(float(field.get("value", 0.0))))
	return _missing_text(str(field.get("reason", "missing")))


func _state_text(model: Dictionary) -> String:
	var reason := str(model.get("reason", ""))
	match str(model.get("state", "error")):
		"ok":
			return _t("base.ui.land_value.inspector.state_ok", "Available")
		"unavailable":
			return _t(
				"base.ui.land_value.inspector.state_unavailable",
				"Unavailable: {code}",
				{"code": reason}
			)
		_:
			return _t(
				"base.ui.land_value.inspector.state_error",
				"Error: {code}",
				{"code": reason}
			)


func _state_text_of(cell_x: int, cell_z: int, model: Dictionary) -> String:
	var state_text := _state_text(model)
	if str(model.get("state", "error")) == "ok":
		var score_text := _field_text(
			model.get("score", _missing_field("missing")),
			func(value: float) -> String: return _format_float(value, 2)
		)
		return _t(
			"base.ui.land_value.inspector.announce_hover",
			"Cell ({x}, {z}): score {score}, {band}.",
			{
				"x": _format_int(cell_x),
				"z": _format_int(cell_z),
				"score": score_text,
				"band": _band_text(str(model.get("band", "missing"))),
			}
		)
	return _t(
		"base.ui.land_value.inspector.announce_hover_unavailable",
		"Cell ({x}, {z}): {state}.",
		{
			"x": _format_int(cell_x),
			"z": _format_int(cell_z),
			"state": state_text,
		}
	)


func _cell_text(field_x: Dictionary, field_z: Dictionary) -> String:
	var x_ok := bool(field_x.get("finite", false))
	var z_ok := bool(field_z.get("finite", false))
	if x_ok and z_ok:
		return "(%s, %s)" % [
			_format_int(int(field_x.get("int_value", 0))),
			_format_int(int(field_z.get("int_value", 0))),
		]
	if not x_ok:
		return _missing_text(str(field_x.get("reason", "missing")))
	return _missing_text(str(field_z.get("reason", "missing")))


func _placement_text(model: Dictionary) -> String:
	var field: Dictionary = model.get("placement_id", _missing_field("missing"))
	if not bool(field.get("finite", false)):
		return _missing_text(str(field.get("reason", "missing")))
	var placement_id := int(field.get("int_value", -1))
	if placement_id >= 0:
		return _t(
			"base.ui.land_value.inspector.building",
			"Building #{id}",
			{"id": _format_int(placement_id)}
		)
	return _t("base.ui.land_value.inspector.open_ground", "Open ground (-1)")


func _render_model(model: Dictionary, pinned_override: bool = false) -> void:
	if _panel == null or _key_labels.is_empty():
		return
	_model = model
	var pinned := pinned_override
	_state_label.text = _state_text(model)
	_state_label.accessibility_name = _clip(_state_label.text)
	_state_label.accessibility_description = _clip(_state_label.text)
	_set_text(
		_value_labels["cell"],
		_cell_text(model.get("cell_x", {}), model.get("cell_z", {}))
	)
	_set_text(_value_labels["placement"], _placement_text(model))
	_set_text(
		_value_labels["score"],
		"%s · %s" % [
			_field_text(
				model.get("score", _missing_field("missing")),
				func(value: float) -> String: return _format_float(value, 2)
			),
			_band_text(str(model.get("band", "missing"))),
		]
	)
	_set_text(
		_value_labels["rent_factor"],
		_field_text(
			model.get("rent_factor", _missing_field("missing")),
			func(value: float) -> String: return _format_float(value, 2)
		)
	)
	for row_key in ["rent_residential_per_m2_month", "rent_business_per_m2_month"]:
		_set_text(
			_value_labels[row_key],
			_field_text(
				model.get(row_key, _missing_field("missing")),
				func(value: float) -> String: return _format_float(value, 2)
			)
		)
	var signals: Dictionary = model.get("signals", {})
	for signal_key in SIGNAL_KEYS:
		var field: Dictionary = signals.get(signal_key, _missing_field("missing"))
		_set_text(
			_value_labels["signal.%s" % signal_key],
			_field_text(
				field,
				func(value: float) -> String: return _format_float(value, 3)
			)
		)
	_refresh_badges(pinned)
	_update_panel_description(model)
	_panel.visible = true
	_layout_panel()


func _refresh_badges(pinned: bool = false) -> void:
	if _badge == null:
		return
	if pinned:
		_set_text(_badge, _t("base.ui.land_value.inspector.pinned", "Pinned"))
	else:
		_set_text(_badge, _t("base.ui.land_value.inspector.hover", "Hover"))
	_set_text(
		_pin_button,
		_t("base.ui.land_value.inspector.unpin", "Unpin") if pinned \
			else _t("base.ui.land_value.inspector.pin", "Pin")
	)


func _update_panel_description(model: Dictionary) -> void:
	if _panel == null:
		return
	var title := _t("base.ui.land_value.inspector.title", "Land value cell")
	var cell_text := _cell_text(model.get("cell_x", {}), model.get("cell_z", {}))
	var state_text := _state_text(model)
	if str(model.get("state", "error")) == "ok":
		var score_text := _field_text(
			model.get("score", _missing_field("missing")),
			func(value: float) -> String: return _format_float(value, 2)
		)
		var desc := "%s · %s %s · %s %s · %s" % [
			title,
			_t("base.ui.land_value.inspector.coord", "Cell"),
			cell_text,
			_t("base.ui.land_value.inspector.score", "Score"),
			"%s %s" % [score_text, _band_text(str(model.get("band", "missing")))],
			state_text,
		]
		_panel.accessibility_description = _clip(desc)
	else:
		var desc := "%s · %s %s · %s" % [
			title,
			_t("base.ui.land_value.inspector.coord", "Cell"),
			cell_text,
			state_text,
		]
		_panel.accessibility_description = _clip(desc)
	_panel.accessibility_name = _clip(
		_t("base.ui.land_value.inspector.a11y_name", "Land value cell inspector")
	)


func _layout_panel() -> void:
	if _panel == null:
		return
	var viewport_size := Vector2(1920.0, 1080.0)
	if is_inside_tree() and get_viewport() != null:
		viewport_size = get_viewport().get_visible_rect().size
	var max_width := maxf(PANEL_MIN_WIDTH, viewport_size.x - PANEL_VIEWPORT_MARGIN * 2.0)
	var width := clampf(PANEL_WIDTH, PANEL_MIN_WIDTH, max_width)
	var max_height := maxf(PANEL_MIN_HEIGHT, viewport_size.y - PANEL_VIEWPORT_MARGIN * 2.0)
	var content_height := PANEL_CHROME_ESTIMATE + float(_row_order.size()) * ROW_ESTIMATE
	var height := clampf(content_height, PANEL_MIN_HEIGHT, max_height)
	_panel.size = Vector2(width, height)
	var pos := _panel_anchor + PANEL_CURSOR_OFFSET
	if pos.x + width > viewport_size.x - PANEL_VIEWPORT_MARGIN:
		pos.x = _panel_anchor.x - width - PANEL_CURSOR_OFFSET.x
	if pos.y + height > viewport_size.y - PANEL_VIEWPORT_MARGIN:
		pos.y = _panel_anchor.y - height - PANEL_CURSOR_OFFSET.y
	pos.x = clampf(
		pos.x, PANEL_VIEWPORT_MARGIN,
		maxf(PANEL_VIEWPORT_MARGIN, viewport_size.x - width - PANEL_VIEWPORT_MARGIN)
	)
	pos.y = clampf(
		pos.y, PANEL_VIEWPORT_MARGIN,
		maxf(PANEL_VIEWPORT_MARGIN, viewport_size.y - height - PANEL_VIEWPORT_MARGIN)
	)
	_panel.position = pos


# --- bounded read-only query path ------------------------------------------

func set_active(value: bool) -> void:
	if value == _active:
		return
	_active = value
	if _active:
		visible = true
		_live.visible = true
	else:
		_clear_session()
		visible = false


func is_active() -> bool:
	return _active


func set_core(core_obj) -> void:
	var same := false
	if _core == null and core_obj == null:
		same = true
	elif _core != null and core_obj != null \
			and is_instance_valid(_core) and is_instance_valid(core_obj) \
			and _core == core_obj:
		same = true
	if same:
		return
	_core = core_obj
	reset_all()


func set_seed(seed_value: int) -> void:
	if _seed == seed_value:
		return
	_seed = seed_value
	reset_all()


func _clear_cache() -> void:
	_cache.clear()
	_cache_order.clear()


func _clear_session() -> void:
	_pending_cell = INVALID_CELL
	_pending_pin = false
	_resolved_cell = INVALID_CELL
	_resolved_payload = {}
	_model = {}
	_pinned = false
	_pinned_cell = INVALID_CELL
	_cooldown = 0.0
	_session_queries = 0
	_clear_cache()
	if _panel != null:
		_panel.visible = false


func reset_all() -> void:
	_clear_session()
	_queries = 0
	_cache_hits = 0
	_coalesced = 0
	_throttled = 0
	_pinned_ignored = 0
	_announce_count = 0
	_last_announcement = ""
	_last_announcement_kind = ""
	if _live != null:
		_set_text(
			_live,
			_t("base.ui.land_value.inspector.live", "Land value inspector announcements")
		)
	_refresh_badges(false)


static func _valid_cell(cell: Vector2i) -> bool:
	return cell.x >= -WORLD_COORD_MAX and cell.x <= WORLD_COORD_MAX \
		and cell.y >= -WORLD_COORD_MAX and cell.y <= WORLD_COORD_MAX


func request_hover(cell: Vector2i, anchor: Vector2 = Vector2.ZERO) -> bool:
	if not _active:
		return false
	_panel_anchor = anchor
	if _pinned:
		_pinned_ignored += 1
		return false
	if not _valid_cell(cell):
		clear_hover()
		return false
	if cell == _pending_cell:
		_coalesced += 1
		return false
	if cell == _resolved_cell and not _pending_pin:
		if _pending_cell != INVALID_CELL:
			_pending_cell = INVALID_CELL
		_coalesced += 1
		return false
	if _pending_cell != INVALID_CELL and _pending_cell != cell:
		_coalesced += 1
	_pending_cell = cell
	_pending_pin = false
	return true


func clear_hover() -> void:
	if _pending_cell != INVALID_CELL:
		_pending_cell = INVALID_CELL
		_pending_pin = false
	if _pinned:
		return
	_resolved_cell = INVALID_CELL
	_resolved_payload = {}
	_model = {}
	if _panel != null:
		_panel.visible = false


func click_cell(cell: Vector2i, anchor: Vector2 = Vector2.ZERO) -> bool:
	if not _active or not _valid_cell(cell):
		return false
	_panel_anchor = anchor
	if _pinned and _pinned_cell == cell:
		unpin()
		return true
	if cell == _resolved_cell and not _model.is_empty():
		_pinned = true
		_pinned_cell = cell
		_render_model(_model, true)
		announce("pinned")
		return true
	var key := "%d,%d" % [cell.x, cell.y]
	if _cache.has(key):
		_cache_hits += 1
		var payload: Dictionary = (_cache[key] as Dictionary).duplicate(true)
		_touch_cache_key(key)
		_ensure_cell_fields(payload, cell)
		_pending_cell = INVALID_CELL
		_pending_pin = false
		_resolved_cell = cell
		_resolved_payload = payload.duplicate(true)
		_model = build_model(payload)
		_pinned = true
		_pinned_cell = cell
		_cooldown = maxf(_cooldown, QUERY_INTERVAL)
		_render_model(_model, true)
		announce("pinned")
		return true
	_pending_cell = cell
	_pending_pin = true
	step(0.0)
	return true


func toggle_pin() -> bool:
	if not _active:
		return false
	if _pinned:
		return unpin()
	if _resolved_cell == INVALID_CELL or _model.is_empty():
		return false
	_pinned = true
	_pinned_cell = _resolved_cell
	_render_model(_model, true)
	announce("pinned")
	return true


func unpin() -> bool:
	if not _pinned:
		return false
	_pinned = false
	_pinned_cell = INVALID_CELL
	if _resolved_cell != INVALID_CELL and not _model.is_empty():
		_render_model(_model, false)
		announce("unpinned")
	else:
		if _panel != null:
			_panel.visible = false
	_refresh_badges(false)
	return true


func close() -> bool:
	if not _pinned and (_panel == null or not _panel.visible):
		return false
	var had_cell := _resolved_cell
	var had_model := not _model.is_empty()
	_pinned = false
	_pinned_cell = INVALID_CELL
	_pending_cell = INVALID_CELL
	_pending_pin = false
	_resolved_cell = INVALID_CELL
	_resolved_payload = {}
	_model = {}
	if _panel != null:
		_panel.visible = false
	_refresh_badges(false)
	if had_model or had_cell != INVALID_CELL:
		announce("closed")
	return true


func dismiss() -> bool:
	var closed_ok := close()
	if closed_ok:
		closed.emit()
	return closed_ok


func has_pin() -> bool:
	return _pinned


func pinned_cell() -> Vector2i:
	return _pinned_cell if _pinned else INVALID_CELL


func resolved_cell() -> Vector2i:
	return _resolved_cell


func payload() -> Dictionary:
	return _resolved_payload.duplicate(true)


func model() -> Dictionary:
	return _model.duplicate(true)


func panel_visible() -> bool:
	return _panel != null and _panel.visible and visible and is_visible_in_tree()


func panel_rect() -> Rect2:
	if _panel == null:
		return Rect2()
	return Rect2(_panel.position, _panel.size)


func panel_contains_screen(screen: Vector2) -> bool:
	if _panel == null or not _panel.visible or not _panel.is_visible_in_tree():
		return false
	return _panel.get_global_rect().has_point(screen)


func focus_inside() -> bool:
	if not is_inside_tree() or get_viewport() == null:
		return false
	var owner := get_viewport().gui_get_focus_owner()
	return owner != null and (owner == _pin_button or owner == _close_button)


func step(delta: float) -> void:
	_cooldown = maxf(0.0, _cooldown - maxf(0.0, delta))
	if not _active:
		return
	if _pending_cell == INVALID_CELL:
		return
	if _pending_cell == _resolved_cell and not _pending_pin:
		_pending_cell = INVALID_CELL
		return
	if not _valid_cell(_pending_cell):
		_pending_cell = INVALID_CELL
		_pending_pin = false
		return
	if _cooldown > 0.0:
		_throttled += 1
		return
	_resolve_pending()


func _ensure_cell_fields(payload: Dictionary, cell: Vector2i) -> void:
	if not payload.has("cell_x"):
		payload["cell_x"] = cell.x
	if not payload.has("cell_z"):
		payload["cell_z"] = cell.y


func _resolve_pending() -> void:
	var cell := _pending_cell
	var want_pin := _pending_pin
	_pending_cell = INVALID_CELL
	_pending_pin = false
	var key := "%d,%d" % [cell.x, cell.y]
	var payload: Dictionary = {}
	if _cache.has(key):
		_cache_hits += 1
		payload = (_cache[key] as Dictionary).duplicate(true)
		_touch_cache_key(key)
	else:
		if _core == null or not is_instance_valid(_core) \
				or not _core.has_method("land_value_cell"):
			payload = {"ok": false, "error_code": "method_missing"}
		elif _session_queries >= SESSION_QUERY_CAP:
			payload = {"ok": false, "error_code": "budget_exhausted"}
		else:
			var result = _core.land_value_cell(_seed, float(cell.x), float(cell.y))
			_queries += 1
			_session_queries += 1
			if result is Dictionary:
				payload = (result as Dictionary).duplicate(true)
			else:
				payload = {"ok": false, "error_code": "query_error"}
		_ensure_cell_fields(payload, cell)
		_cache_put(key, payload)
	_ensure_cell_fields(payload, cell)
	_resolved_cell = cell
	_resolved_payload = payload.duplicate(true)
	_model = build_model(payload)
	_cooldown = QUERY_INTERVAL
	if want_pin or _pinned:
		if want_pin:
			_pinned = true
			_pinned_cell = cell
		_render_model(_model, _pinned)
		if want_pin:
			announce("pinned")
	else:
		_render_model(_model, false)
		announce("hover")


func _touch_cache_key(key: String) -> void:
	var index := _cache_order.find(key)
	if index >= 0:
		_cache_order.remove_at(index)
	_cache_order.append(key)


func _cache_put(key: String, payload: Dictionary) -> void:
	if _cache.has(key):
		_touch_cache_key(key)
	else:
		_cache_order.append(key)
	_cache[key] = payload.duplicate(true)
	while _cache_order.size() > CACHE_CAP:
		var oldest: String = _cache_order.pop_front()
		_cache.erase(oldest)


func counters() -> Dictionary:
	return {
		"queries": _queries,
		"cache_hits": _cache_hits,
		"coalesced": _coalesced,
		"throttled": _throttled,
		"pinned_ignored": _pinned_ignored,
		"cache_entries": _cache.size(),
		"cache_capacity": CACHE_CAP,
		"session_queries": _session_queries,
		"session_budget": SESSION_QUERY_CAP,
		"budget_exhausted": _session_queries >= SESSION_QUERY_CAP,
		"query_interval": QUERY_INTERVAL,
		"pending": [_pending_cell.x, _pending_cell.y],
		"resolved": [_resolved_cell.x, _resolved_cell.y],
		"pinned": _pinned,
		"pinned_cell": [_pinned_cell.x, _pinned_cell.y],
		"announcements": _announce_count,
	}


func snapshot() -> Dictionary:
	return {
		"active": _active,
		"visible": visible,
		"panel_visible": panel_visible(),
		"pinned": _pinned,
		"pinned_cell": [_pinned_cell.x, _pinned_cell.y],
		"resolved_cell": [_resolved_cell.x, _resolved_cell.y],
		"model": _model.duplicate(true),
		"payload": _resolved_payload.duplicate(true),
		"counters": counters(),
		"panel_rect": {
			"x": _panel.position.x if _panel != null else 0.0,
			"y": _panel.position.y if _panel != null else 0.0,
			"width": _panel.size.x if _panel != null else 0.0,
			"height": _panel.size.y if _panel != null else 0.0,
		},
		"last_announcement": _last_announcement,
		"last_announcement_kind": _last_announcement_kind,
		"announcements": _announce_count,
		"text": visible_text(),
		"a11y": accessibility_snapshot(),
	}


func visible_text() -> String:
	if _panel == null or not _panel.visible:
		return ""
	var lines: Array[String] = []
	for label in [_title, _badge, _state_label]:
		if label != null:
			lines.append(label.text)
	for row_key in _row_order:
		var key_label: Label = _key_labels.get(row_key, null)
		var value_label: Label = _value_labels.get(row_key, null)
		if key_label != null and value_label != null:
			lines.append("%s: %s" % [key_label.text, value_label.text])
		elif key_label != null:
			lines.append(key_label.text)
	if _pin_button != null:
		lines.append(_pin_button.text)
	if _close_button != null:
		lines.append(_close_button.text)
	return "\n".join(lines)


func accessibility_snapshot() -> Dictionary:
	var rows: Array = []
	var rows_ltr := true
	for row_key in _row_order:
		var key_label: Label = _key_labels.get(row_key, null)
		var value_label: Label = _value_labels.get(row_key, null)
		if key_label == null:
			continue
		rows.append({
			"key": row_key,
			"name": str(key_label.accessibility_name),
			"description": str(key_label.accessibility_description),
			"text": key_label.text,
		})
		rows_ltr = rows_ltr \
			and key_label.layout_direction == Control.LAYOUT_DIRECTION_LTR \
			and key_label.text_direction == Control.TEXT_DIRECTION_LTR
		if value_label != null:
			rows.append({
				"key": row_key,
				"name": str(value_label.accessibility_name),
				"description": str(value_label.accessibility_description),
				"text": value_label.text,
			})
			rows_ltr = rows_ltr \
				and value_label.layout_direction == Control.LAYOUT_DIRECTION_LTR \
				and value_label.text_direction == Control.TEXT_DIRECTION_LTR
	return {
		"panel": _clip(str(_panel.accessibility_name)) if _panel != null else "",
		"panel_description": (
			_clip(str(_panel.accessibility_description)) if _panel != null else ""
		),
		"state": _clip(str(_state_label.accessibility_name)) if _state_label != null else "",
		"live": _clip(str(_live.accessibility_name)) if _live != null else "",
		"live_description": (
			_clip(str(_live.accessibility_description)) if _live != null else ""
		),
		"live_level": int(_live.accessibility_live) if _live != null else 0,
		"live_text": _clip(str(_live.text)) if _live != null else "",
		"pin_name": _clip(str(_pin_button.accessibility_name)) if _pin_button != null else "",
		"pin_description": (
			_clip(str(_pin_button.accessibility_description)) if _pin_button != null else ""
		),
		"close_name": _clip(str(_close_button.accessibility_name)) if _close_button != null else "",
		"close_description": (
			_clip(str(_close_button.accessibility_description)) if _close_button != null else ""
		),
		"rows": rows,
		"rows_ltr": rows_ltr,
		"root_layout": layout_direction,
	}


func a11y_snapshot_ok() -> bool:
	var snap := accessibility_snapshot()
	for key in [
		"panel", "panel_description", "state", "live", "live_description",
		"live_text", "pin_name", "pin_description", "close_name",
		"close_description",
	]:
		var value := str(snap.get(key, ""))
		if value.is_empty() or value.length() > A11Y_LIMIT:
			return false
		if value.contains("!base.ui."):
			return false
	if int(snap.get("live_level", 0)) != A11Y_LIVE_POLITE:
		return false
	if not bool(snap.get("rows_ltr", false)):
		return false
	var rows = snap.get("rows", [])
	if not (rows is Array) or (rows as Array).is_empty():
		return false
	for raw in rows:
		if not (raw is Dictionary):
			return false
		var row: Dictionary = raw
		var row_name := str(row.get("name", ""))
		var row_desc := str(row.get("description", ""))
		if row_name.is_empty() or row_name.length() > A11Y_LIMIT:
			return false
		if row_desc.is_empty() or row_desc.length() > A11Y_LIMIT:
			return false
		if row_name.contains("!base.ui.") or row_desc.contains("!base.ui."):
			return false
	return true


func panel_rect_inside_viewport() -> bool:
	if _panel == null or not _panel.visible:
		return false
	var viewport_size := Vector2(1920.0, 1080.0)
	if is_inside_tree() and get_viewport() != null:
		viewport_size = get_viewport().get_visible_rect().size
	var rect := panel_rect()
	var margin := PANEL_VIEWPORT_MARGIN - 0.5
	return rect.position.x >= margin \
		and rect.position.y >= margin \
		and rect.end.x <= viewport_size.x - margin + 0.01 \
		and rect.end.y <= viewport_size.y - margin + 0.01 \
		and rect.size.x > 0.0 and rect.size.y > 0.0


func announce(kind: String) -> void:
	var cell := _pinned_cell if kind in ["pinned", "unpinned"] and _pinned_cell != INVALID_CELL else _resolved_cell
	if cell == INVALID_CELL:
		cell = Vector2i(
			int((_model.get("cell_x", {}) as Dictionary).get("int_value", 0)),
			int((_model.get("cell_z", {}) as Dictionary).get("int_value", 0))
		)
	var message := ""
	match kind:
		"hover":
			if _model.is_empty():
				return
			message = _state_text_of(cell.x, cell.y, _model)
		"pinned":
			message = _t(
				"base.ui.land_value.inspector.announce_pinned",
				"Pinned cell ({x}, {z}).",
				{"x": _format_int(cell.x), "z": _format_int(cell.y)}
			)
		"unpinned":
			message = _t(
				"base.ui.land_value.inspector.announce_unpinned",
				"Unpinned cell ({x}, {z}).",
				{"x": _format_int(cell.x), "z": _format_int(cell.y)}
			)
		"closed":
			message = _t(
				"base.ui.land_value.inspector.announce_closed",
				"Land value inspector closed."
			)
		_:
			return
	message = _clip(message)
	if message.is_empty():
		return
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1
	if _live != null:
		_live.accessibility_live = A11Y_LIVE_POLITE
		_live.text = message
		_live.accessibility_name = message
		_live.accessibility_description = message


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func pin_button() -> Button:
	return _pin_button


func close_button() -> Button:
	return _close_button


func live_region() -> Label:
	return _live


func _on_pin_pressed() -> void:
	toggle_pin()


func _on_close_pressed() -> void:
	dismiss()
