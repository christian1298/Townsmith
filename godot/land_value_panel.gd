extends Control

## Read-only land value and rent panel (Ctrl+V) for the Mayor HUD.
##
## The panel renders one model built by `build_model` from the bridge's
## `land_value_state()` payload plus a placement-to-settlement join the world
## keeps once per open. It never calls the bridge itself and writes nothing to
## the world, simulation, or save.
##
## Each settlement row shows the average land value as a readable band
## (`low` / `fair` / `high`), the total monthly rent, and the top contributor
## signals. Contribution weights mirror `core_city::land_value` so the ranked
## drivers match the bridge's own score; the bridge payload is unchanged.
##
## Keyboard: Ctrl+V opens/closes (owned by the world), Tab / arrows move the
## row ring, Esc or B closes. Pad: D-pad moves, B closes. While closed the root
## stays in the tree so the polite live region is always available; photo mode
## hides the root through the world's HUD item list.

signal closed

const WorldI18n = preload("res://world_i18n.gd")

const A11Y_LIVE_POLITE := 1
## Bound for every accessibility name and description (docs/86 §5).
const A11Y_DESC_MAX := 200

## Land value bands on the bridge's 0..3 scale (`1.0` is neutral).
const BAND_LOW_BELOW := 0.85
const BAND_HIGH_FROM := 1.25

## Mirrors `core_city::land_value` weights.
const SCHOOL_WEIGHT := 0.25
const CLINIC_WEIGHT := 0.25
const FIRE_WEIGHT := 0.20
const POLICE_WEIGHT := 0.20
const WATER_WEIGHT := 0.20
const POWER_WEIGHT := 0.20
const PARK_WEIGHT := 0.30
const CRIME_SAFETY_WEIGHT := 0.40
const INDUSTRY_NOISE_WEIGHT := 0.60
const ROAD_NOISE_WEIGHT := 0.40
const CONDITION_PENALTY_WEIGHT := 0.50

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

const DRIVER_ORDER: Array[String] = [
	"coverage",
	"parks",
	"crime_safety",
	"industry_proximity",
	"road_noise",
	"condition",
]

const DRIVER_LABELS := {
	"coverage": ["base.ui.land_value.signal.coverage", "Coverage"],
	"parks": ["base.ui.land_value.signal.parks", "Parks"],
	"crime_safety": ["base.ui.land_value.signal.crime_safety", "Crime safety"],
	"industry_proximity": ["base.ui.land_value.signal.industry_proximity", "Industry proximity"],
	"road_noise": ["base.ui.land_value.signal.road_noise", "Road noise"],
	"condition": ["base.ui.land_value.signal.condition", "Condition"],
}

const BAND_LABELS := {
	"low": ["base.ui.land_value.band.low", "Low"],
	"fair": ["base.ui.land_value.band.fair", "Fair"],
	"high": ["base.ui.land_value.band.high", "High"],
}

const BAND_RANK := {"low": 0, "fair": 1, "high": 2}
const TOP_DRIVER_COUNT := 3
const DRIVER_EPSILON := 0.005
const MAX_DRIVERS_IN_LINE := 3

const TEXT_COLOR := Color(0.88, 0.91, 0.95)
const DETAIL_COLOR := Color(0.66, 0.71, 0.78)
const FOCUS_BORDER := Color(0.98, 0.78, 0.25, 0.9)

var _i18n = null
var _open := false
var _state: Dictionary = {}
var _rows: Array = []
var _signature := ""
var _action_ids: Array = []
var _action_controls: Dictionary = {}
var _close_button: Button
var _focus_index := 0
var _suppress_focus_announce := false
var _announce_count := 0
var _last_announcement := ""
var _last_announcement_kind := ""
var _status_text := ""

var _modal: Control
var _panel: PanelContainer
var _title: Label
var _summary: Label
var _scroll: ScrollContainer
var _rows_box: VBoxContainer
var _empty_label: Label
var _hint: Label
var _a11y: Label


func _ready() -> void:
	if _i18n == null:
		_i18n = WorldI18n.new()
	_build_ui()
	_apply_labels()
	_render(true)
	_modal.visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func configure(p_i18n = null) -> void:
	if p_i18n != null:
		_i18n = p_i18n
	if _title != null:
		_apply_labels()
		_render(true)


# --- UI construction -------------------------------------------------------

func _build_ui() -> void:
	name = "LandValuePanel"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	visible = true

	_modal = Control.new()
	_modal.name = "Modal"
	_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_modal.mouse_filter = Control.MOUSE_FILTER_STOP
	_modal.focus_mode = Control.FOCUS_NONE
	_modal.visible = false
	add_child(_modal)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.0, 0.0, 0.0, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_modal.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_modal.add_child(center)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.custom_minimum_size = Vector2(700.0, 0.0)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.focus_mode = Control.FOCUS_NONE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.12, 0.97)
	style.border_color = Color(0.98, 0.78, 0.25, 0.7)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(16)
	_panel.add_theme_stylebox_override("panel", style)
	center.add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 8)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.add_theme_font_size_override("font_size", 20)
	_title.add_theme_color_override("font_color", Color(0.98, 0.78, 0.25))
	column.add_child(_title)

	_summary = Label.new()
	_summary.name = "Summary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", 13)
	_summary.add_theme_color_override("font_color", Color(0.86, 0.9, 0.95))
	column.add_child(_summary)

	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.custom_minimum_size = Vector2(660.0, 210.0)
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.follow_focus = true
	column.add_child(_scroll)

	_rows_box = VBoxContainer.new()
	_rows_box.name = "Rows"
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_box.add_theme_constant_override("separation", 4)
	_scroll.add_child(_rows_box)

	_empty_label = Label.new()
	_empty_label.name = "Empty"
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.add_theme_font_size_override("font_size", 13)
	_empty_label.add_theme_color_override("font_color", Color(0.72, 0.76, 0.82))
	_empty_label.visible = false
	column.add_child(_empty_label)

	var footer := HBoxContainer.new()
	footer.name = "Footer"
	footer.add_theme_constant_override("separation", 8)
	column.add_child(footer)

	_close_button = _make_button("Close")
	_close_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_close_button.pressed.connect(_on_close_pressed)
	footer.add_child(_close_button)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", 11)
	_hint.add_theme_color_override("font_color", DETAIL_COLOR)
	column.add_child(_hint)

	_a11y = Label.new()
	_a11y.name = "LandValueA11y"
	_a11y.custom_minimum_size = Vector2(1.0, 1.0)
	_a11y.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_a11y.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_a11y.focus_mode = Control.FOCUS_NONE
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	add_child(_a11y)


func _make_button(button_name: String) -> Button:
	var button := Button.new()
	button.name = button_name
	button.focus_mode = Control.FOCUS_ALL
	button.custom_minimum_size = Vector2(0.0, 34.0)
	button.add_theme_font_size_override("font_size", 13)
	var ring := StyleBoxFlat.new()
	ring.bg_color = Color(0.09, 0.12, 0.16, 0.92)
	ring.border_color = FOCUS_BORDER
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(6)
	button.add_theme_stylebox_override("focus", ring)
	return button


func _apply_labels() -> void:
	if _title == null:
		return
	var title := _t("base.ui.land_value.title", "Land value & rent")
	var description := _bounded(_t(
		"base.ui.land_value.a11y.description",
		"Read-only land value panel. Arrows move, Esc closes."
	))
	_title.text = title
	_title.accessibility_name = title
	_title.accessibility_description = description
	_close_button.text = _t("base.ui.land_value.close", "Close")
	_close_button.accessibility_name = _close_button.text
	_close_button.accessibility_description = _bounded(_t(
		"base.ui.land_value.close_desc",
		"Close the land value panel and return to the world."
	))
	_hint.text = _t(
		"base.ui.land_value.hint",
		"Arrows/Tab move · Esc/B closes"
	)
	_hint.accessibility_name = _hint.text
	_hint.accessibility_description = _bounded(_hint.text)
	accessibility_name = _t("base.ui.land_value.a11y.title", "Land value and rent")
	accessibility_description = description
	_panel.accessibility_name = accessibility_name
	_panel.accessibility_description = description
	if _last_announcement.is_empty():
		_a11y.accessibility_name = _t(
			"base.ui.land_value.a11y.live", "Land value announcements"
		)
	_a11y.accessibility_description = _bounded(
		_t("base.ui.land_value.a11y.live", "Land value announcements")
	)
	_a11y.accessibility_live = A11Y_LIVE_POLITE


# --- model -----------------------------------------------------------------

## Group the bridge's per-placement rows by settlement and rank the drivers.
##
## `land_state` is the `land_value_state()` / `land_value_tick()` payload,
## `placement_groups` maps placement id -> settlement id (`-1` outside any
## settlement; an empty map means no settlement layer), and `settlements` is
## the `settlements()` array (`id`, `name`, `center`, `radius_m`). Pure data;
## no bridge calls and no scene state.
static func build_model(
	land_state: Dictionary,
	placement_groups: Dictionary,
	settlements: Array
) -> Dictionary:
	var has_settlements := not settlements.is_empty()
	var names := {}
	for settlement in settlements:
		if settlement is Dictionary:
			var sid := int((settlement as Dictionary).get("id", -1))
			if sid >= 0:
				names[sid] = str((settlement as Dictionary).get("name", ""))
	var land_open := bool(land_state.get("ok", false)) \
		and bool(land_state.get("open", false))
	var groups := {}
	var rows_in = land_state.get("placements", [])
	if rows_in is Array:
		for row in rows_in:
			if not (row is Dictionary):
				continue
			var item: Dictionary = row
			var pid := int(item.get("placement_id", -1))
			var raw_group = placement_groups.get(pid, -1)
			var sid := int(raw_group) if raw_group is int or raw_group is float else -1
			var key := _group_key(sid, has_settlements)
			if not groups.has(key):
				groups[key] = {
					"key": key,
					"settlement_id": sid,
					"count": 0,
					"value_sum": 0.0,
					"rent_sum": 0.0,
					"area_sum": 0.0,
					"signal_sums": _zero_signals(),
				}
			var group: Dictionary = groups[key]
			group["count"] = int(group.get("count", 0)) + 1
			group["value_sum"] = float(group.get("value_sum", 0.0)) \
				+ float(item.get("value", 0.0))
			group["rent_sum"] = float(group.get("rent_sum", 0.0)) \
				+ float(item.get("monthly_rent", 0.0))
			group["area_sum"] = float(group.get("area_sum", 0.0)) \
				+ float(item.get("area_m2", 0.0))
			var signals = item.get("signals", {})
			if signals is Dictionary:
				var sums: Dictionary = group.get("signal_sums", {})
				for signal_key in SIGNAL_KEYS:
					sums[signal_key] = float(sums.get(signal_key, 0.0)) \
						+ float((signals as Dictionary).get(signal_key, 0.0))
				group["signal_sums"] = sums

	var ordered: Array = []
	for key in groups.keys():
		var group: Dictionary = groups[key]
		var sid := int(group.get("settlement_id", -1))
		var count := int(group.get("count", 0))
		var average := float(group.get("value_sum", 0.0)) / float(count) if count > 0 else 0.0
		var signal_avg := _zero_signals()
		var sums: Dictionary = group.get("signal_sums", {})
		for signal_key in SIGNAL_KEYS:
			signal_avg[signal_key] = float(sums.get(signal_key, 0.0)) / float(count) \
				if count > 0 else 0.0
		var contributions := _contributions(signal_avg)
		var drivers: Array = []
		for driver in DRIVER_ORDER:
			if absf(float(contributions.get(driver, 0.0))) >= DRIVER_EPSILON:
				drivers.append(driver)
		drivers.sort_custom(func(a, b):
			return absf(float(contributions.get(a, 0.0))) \
				> absf(float(contributions.get(b, 0.0))))
		if drivers.size() > TOP_DRIVER_COUNT:
			drivers.resize(TOP_DRIVER_COUNT)
		var name_key := ""
		var display_name := ""
		if sid >= 0:
			display_name = str(names.get(sid, ""))
			if display_name.is_empty():
				name_key = "base.ui.land_value.settlement_fallback"
		elif has_settlements:
			name_key = "base.ui.land_value.outside"
		else:
			name_key = "base.ui.land_value.city"
		ordered.append({
			"key": str(group.get("key", "")),
			"settlement_id": sid,
			"name": display_name,
			"name_key": name_key,
			"count": count,
			"average": average,
			"band": _band(average),
			"rent_total": float(group.get("rent_sum", 0.0)),
			"area_m2": float(group.get("area_sum", 0.0)),
			"signals": signal_avg,
			"contributions": contributions,
			"drivers": drivers,
			"default_group": sid < 0,
		})
	ordered.sort_custom(func(a, b):
		var a_default := bool((a as Dictionary).get("default_group", false))
		var b_default := bool((b as Dictionary).get("default_group", false))
		if a_default != b_default:
			return not a_default
		return int((a as Dictionary).get("settlement_id", -1)) \
			< int((b as Dictionary).get("settlement_id", -1)))

	var total_count := 0
	var value_sum := 0.0
	var rent_sum := 0.0
	for row in ordered:
		total_count += int((row as Dictionary).get("count", 0))
		value_sum += float((row as Dictionary).get("average", 0.0)) \
			* float(int((row as Dictionary).get("count", 0)))
		rent_sum += float((row as Dictionary).get("rent_total", 0.0))
	var average := value_sum / float(total_count) if total_count > 0 else 0.0
	return {
		"open": land_open,
		"count": total_count,
		"average": average,
		"band": _band(average),
		"rent_total": float(land_state.get("rent_total", rent_sum)) if land_open else rent_sum,
		"rows": ordered,
	}


static func _group_key(settlement_id: int, has_settlements: bool) -> String:
	if settlement_id >= 0:
		return "s%d" % settlement_id
	return "outside" if has_settlements else "city"


static func _zero_signals() -> Dictionary:
	var result := {}
	for signal_key in SIGNAL_KEYS:
		result[signal_key] = 0.0
	return result


static func _contributions(signals: Dictionary) -> Dictionary:
	var coverage := SCHOOL_WEIGHT * clampf(float(signals.get("school_coverage", 0.0)), 0.0, 1.0) \
		+ CLINIC_WEIGHT * clampf(float(signals.get("clinic_coverage", 0.0)), 0.0, 1.0) \
		+ FIRE_WEIGHT * clampf(float(signals.get("fire_coverage", 0.0)), 0.0, 1.0) \
		+ POLICE_WEIGHT * clampf(float(signals.get("police_coverage", 0.0)), 0.0, 1.0) \
		+ WATER_WEIGHT * clampf(float(signals.get("water_coverage", 0.0)), 0.0, 1.0) \
		+ POWER_WEIGHT * clampf(float(signals.get("power_coverage", 0.0)), 0.0, 1.0)
	var condition := clampf(float(signals.get("condition", 1.0)), 0.0, 1.0)
	return {
		"coverage": coverage,
		"parks": PARK_WEIGHT * clampf(float(signals.get("park_share", 0.0)), 0.0, 1.0),
		"crime_safety": CRIME_SAFETY_WEIGHT \
			* clampf(float(signals.get("crime_safety", 0.0)), 0.0, 1.0),
		"industry_proximity": -INDUSTRY_NOISE_WEIGHT \
			* clampf(float(signals.get("industry_proximity", 0.0)), 0.0, 1.0),
		"road_noise": -ROAD_NOISE_WEIGHT \
			* clampf(float(signals.get("road_noise", 0.0)), 0.0, 1.0),
		"condition": -CONDITION_PENALTY_WEIGHT * (1.0 - condition),
	}


static func _band(average: float) -> String:
	if average < BAND_LOW_BELOW:
		return "low"
	if average >= BAND_HIGH_FROM:
		return "high"
	return "fair"


# --- state and rendering ---------------------------------------------------

## Update the model. Rebuilds row widgets only when the content, locale, or
## availability changed, so a 1 Hz refresh never steals focus.
func refresh(model: Dictionary) -> int:
	if model.is_empty():
		return _rows.size()
	_state = model.duplicate(true)
	_render(false)
	return _rows.size()


func open(model: Dictionary = {}) -> bool:
	if _open or _title == null:
		return false
	if not model.is_empty():
		_state = model.duplicate(true)
	_open = true
	_status_text = ""
	_modal.visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_modal.mouse_filter = Control.MOUSE_FILTER_STOP
	_apply_labels()
	_render(true)
	var ring := _focusable_ids()
	if not ring.is_empty():
		focus_action(str(ring[0]))
	_announce(_t(
		"base.ui.land_value.opened",
		"Land value panel opened. {count} buildings assessed.",
		{"count": _int(int(_state.get("count", 0)))}
	), "open")
	return true


func close() -> bool:
	if not _open:
		return false
	_open = false
	_modal.visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_release_panel_focus()
	_announce(_t("base.ui.land_value.closed", "Land value panel closed."), "close")
	closed.emit()
	return true


func _render(force: bool) -> void:
	if _title == null:
		return
	_apply_labels()
	var model := _formatted_model()
	var signature := _build_signature(model)
	var rebuild := force or signature != _signature
	if rebuild:
		var focused_id := focused_action_id() if _open else ""
		_signature = signature
		_rebuild_rows(model)
		if _open:
			if focused_id == "" or not focus_action(focused_id):
				var ring := _focusable_ids()
				if not ring.is_empty():
					focus_action(str(ring[0]))
	else:
		_rows = model["rows"]
	_update_summary(model)
	_update_empty_visibility()


func _formatted_model() -> Dictionary:
	var has_data := bool(_state.get("open", false)) \
		and int(_state.get("count", 0)) > 0
	var source_rows = _state.get("rows", [])
	var rows: Array = []
	if source_rows is Array:
		for raw in source_rows:
			if not (raw is Dictionary):
				continue
			var row: Dictionary = raw
			var display_name := str(row.get("name", ""))
			if display_name.is_empty():
				var name_key := str(row.get("name_key", "base.ui.land_value.city"))
				if name_key == "base.ui.land_value.settlement_fallback":
					display_name = _t(
						name_key,
						"Settlement {id}",
						{"id": _int(int(row.get("settlement_id", 0)))}
					)
				elif name_key == "base.ui.land_value.outside":
					display_name = _t(name_key, "Outside settlements")
				else:
					display_name = _t(name_key, "City")
			var average := float(row.get("average", 0.0))
			var band := str(row.get("band", "fair"))
			var band_text := _band_text(band)
			var average_text := _float(average, 2)
			var rent_text := _int(roundi(float(row.get("rent_total", 0.0))))
			var count_text := _int(int(row.get("count", 0)))
			var contributions: Dictionary = row.get("contributions", {})
			var drivers: Array = row.get("drivers", []) if row.get("drivers", []) is Array else []
			var drivers_text := _drivers_text(drivers, contributions)
			var line_one := _t(
				"base.ui.land_value.row",
				"{name} · {band}",
				{"name": display_name, "band": band_text}
			)
			var line_two := _t(
				"base.ui.land_value.row_detail",
				"Average {average} · {count} buildings · rent {rent}",
				{"average": average_text, "count": count_text, "rent": rent_text}
			)
			var line_three := _t(
				"base.ui.land_value.row_drivers",
				"Top drivers: {drivers}",
				{"drivers": drivers_text}
			)
			var text := "%s\n%s\n%s" % [line_one, line_two, line_three]
			var a11y_name := _bounded(_t(
				"base.ui.land_value.a11y.row",
				"{name}, land value {average}, {band}. Rent {rent}. Drivers: {drivers}.",
				{
					"name": display_name,
					"average": average_text,
					"band": band_text,
					"rent": rent_text,
					"drivers": drivers_text,
				}
			))
			var a11y_description := _bounded(_t(
				"base.ui.land_value.a11y.row_desc",
				"Read-only row. Average land value {average}, band {band}, monthly rent {rent}.",
				{
					"average": average_text,
					"band": band_text,
					"rent": rent_text,
				}
			))
			rows.append({
				"key": str(row.get("key", "")),
				"settlement_id": int(row.get("settlement_id", -1)),
				"name": display_name,
				"count": int(row.get("count", 0)),
				"average": average,
				"band": band,
				"band_text": band_text,
				"rent_total": float(row.get("rent_total", 0.0)),
				"rent_text": rent_text,
				"count_text": count_text,
				"signals": (row.get("signals", {}) as Dictionary).duplicate(true),
				"contributions": contributions.duplicate(true),
				"drivers": drivers.duplicate(),
				"drivers_text": drivers_text,
				"text": text,
				"a11y_name": a11y_name,
				"a11y_description": a11y_description,
			})
	var count := int(_state.get("count", 0))
	var average := float(_state.get("average", 0.0))
	var band := str(_state.get("band", "fair"))
	var rent_total := float(_state.get("rent_total", 0.0))
	return {
		"has_data": has_data,
		"count": count,
		"average": average,
		"band": band,
		"band_text": _band_text(band),
		"rent_total": rent_total,
		"rows": rows,
	}


func _build_signature(model: Dictionary) -> String:
	var parts: PackedStringArray = PackedStringArray()
	parts.append(str(_locale()))
	parts.append(str(model.get("has_data", false)))
	parts.append(str(model.get("count", 0)))
	parts.append(str(model.get("average", 0.0)))
	parts.append(str(model.get("band", "")))
	parts.append(str(model.get("rent_total", 0.0)))
	for row in model.get("rows", []):
		parts.append("%s|%s|%s|%s|%s" % [
			str(row.get("key", "")),
			str(row.get("name", "")),
			str(row.get("average", "")),
			str(row.get("band", "")),
			str(row.get("text", "")),
		])
	return "\n".join(parts)


func _rebuild_rows(model: Dictionary) -> void:
	for child in _rows_box.get_children():
		_rows_box.remove_child(child)
		child.free()
	_action_ids.clear()
	_action_controls.clear()

	_rows = model.get("rows", [])
	for row in _rows:
		var button := _make_button("Row_%s" % str(row.get("key", "row")))
		button.custom_minimum_size = Vector2(0.0, 64.0)
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.text = str(row.get("text", ""))
		button.accessibility_name = _bounded(str(row.get("a11y_name", "")))
		button.accessibility_description = _bounded(
			str(row.get("a11y_description", ""))
		)
		_rows_box.add_child(button)
		var id := str(row.get("key", ""))
		_action_ids.append(id)
		_action_controls[id] = button

	_action_ids.append("close")
	_action_controls["close"] = _close_button


func _update_summary(model: Dictionary) -> void:
	if _summary == null:
		return
	var text := ""
	if bool(model.get("has_data", false)):
		text = _t(
			"base.ui.land_value.summary",
			"{count} buildings · average {average} ({band}) · rent {rent}",
			{
				"count": _int(int(model.get("count", 0))),
				"average": _float(float(model.get("average", 0.0)), 2),
				"band": str(model.get("band_text", "")),
				"rent": _int(roundi(float(model.get("rent_total", 0.0)))),
			}
		)
	else:
		text = _t(
			"base.ui.land_value.summary_empty",
			"No land values assessed yet."
		)
	_summary.text = text
	_summary.accessibility_name = _bounded(text)
	_summary.accessibility_description = _bounded(text)


func _update_empty_visibility() -> void:
	var empty := _rows.is_empty()
	if _scroll != null:
		_scroll.visible = not empty
	if _empty_label != null:
		_empty_label.visible = empty
		_empty_label.text = _t(
			"base.ui.land_value.empty",
			"No completed buildings. Complete a building to assess its land value."
		)
		_empty_label.accessibility_name = _bounded(_empty_label.text)
		_empty_label.accessibility_description = _bounded(_empty_label.text)


# --- input and focus -------------------------------------------------------

func handle_key(code: int, shift: bool = false, _ctrl: bool = false) -> bool:
	if not _open:
		return false
	match code:
		KEY_ESCAPE, KEY_B:
			close()
			return true
		KEY_TAB:
			return _move_focus(-1 if shift else 1)
		KEY_UP, KEY_LEFT:
			return _move_focus(-1)
		KEY_DOWN, KEY_RIGHT:
			return _move_focus(1)
		KEY_HOME:
			var ring_home := _focusable_ids()
			if ring_home.is_empty():
				return false
			focus_action(str(ring_home[0]))
			_announce(_action_control(str(ring_home[0])), "focus")
			return true
		KEY_END:
			var ring_end := _focusable_ids()
			if ring_end.is_empty():
				return false
			focus_action(str(ring_end[ring_end.size() - 1]))
			_announce(_action_control(str(ring_end[ring_end.size() - 1])), "focus")
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			return _activate_focused()
	return false


func handle_pad(action: String) -> bool:
	if not _open:
		return false
	match action:
		"ui_up", "ui_left":
			return _move_focus(-1)
		"ui_down", "ui_right":
			return _move_focus(1)
		"ui_accept":
			return _activate_focused()
		"ui_cancel":
			close()
			return true
	return false


func _focusable_ids() -> Array:
	var result: Array = []
	for id in _action_ids:
		var control = _action_controls.get(id, null)
		if control == null or not is_instance_valid(control):
			continue
		if not (control as Control).visible or (control as Button).disabled:
			continue
		result.append(id)
	return result


func _move_focus(step: int) -> bool:
	var ring := _focusable_ids()
	if ring.is_empty():
		return false
	var current := focused_action_id()
	var index := ring.find(current)
	if index < 0:
		index = 0
	else:
		index = posmod(index + step, ring.size())
	var id := str(ring[index])
	if not focus_action(id):
		return false
	if not _suppress_focus_announce:
		_announce(_action_control(id), "focus")
	return true


func _activate_focused() -> bool:
	var id := focused_action_id()
	if id == "":
		return false
	if id == "close":
		return close()
	# Row buttons are read-only: activating keeps focus and announces the row.
	_announce(_action_control(id), "focus")
	return true


func _on_close_pressed() -> void:
	close()


func _release_panel_focus() -> void:
	if not is_inside_tree() or get_viewport() == null:
		return
	var owner := get_viewport().gui_get_focus_owner()
	if owner != null and is_ancestor_of(owner):
		owner.release_focus()


func focus_action(id: String) -> bool:
	if not _open:
		return false
	var control = _action_controls.get(id, null)
	if control == null or not is_instance_valid(control):
		return false
	if not (control as Control).visible or (control as Button).disabled:
		return false
	_suppress_focus_announce = true
	(control as Control).grab_focus()
	_suppress_focus_announce = false
	_focus_index = maxi(_action_ids.find(id), 0)
	return (control as Control).has_focus()


func focused_action_id() -> String:
	for id in _action_ids:
		var control = _action_controls.get(id, null)
		if control != null and is_instance_valid(control) and (control as Control).has_focus():
			return str(id)
	return ""


func focus_inside() -> bool:
	return focused_action_id() != ""


func _action_control(id: String) -> String:
	var control = _action_controls.get(id, null)
	if control == null or not is_instance_valid(control):
		return ""
	return str((control as Control).accessibility_name)


# --- announcements and queries ---------------------------------------------

func announce(text: String, kind: String = "info") -> void:
	var message := text.strip_edges()
	if message.is_empty():
		return
	if _a11y != null:
		_a11y.accessibility_live = A11Y_LIVE_POLITE
		_a11y.text = message
		_a11y.accessibility_name = _bounded(message)
		_a11y.accessibility_description = _bounded(message)
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


func _announce(text: String, kind: String) -> void:
	announce(text, kind)


func is_open() -> bool:
	return _open


func title_text() -> String:
	return _title.text if _title != null else ""


func summary_text() -> String:
	return _summary.text if _summary != null else ""


func hint_text() -> String:
	return _hint.text if _hint != null else ""


func empty_text() -> String:
	return _empty_label.text if _empty_label != null else ""


func empty_visible() -> bool:
	return _empty_label != null and _empty_label.visible


func row_count() -> int:
	return _rows.size()


func row_info(index: int) -> Dictionary:
	if index < 0 or index >= _rows.size():
		return {}
	return (_rows[index] as Dictionary).duplicate(true)


func action_ids() -> Array:
	return _action_ids.duplicate()


func focusable_action_ids() -> Array:
	return _focusable_ids()


func action_text(id: String) -> String:
	var control = _action_controls.get(id, null)
	if control == null or not is_instance_valid(control):
		return ""
	return str((control as Button).text)


func action_accessibility(id: String) -> Dictionary:
	var control = _action_controls.get(id, null)
	if control == null or not is_instance_valid(control):
		return {}
	var button := control as Button
	return {
		"name": str(button.accessibility_name),
		"description": str(button.accessibility_description),
		"focus_mode": button.focus_mode,
	}


func live_region() -> Label:
	return _a11y


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func accessibility_snapshot() -> Dictionary:
	var actions: Array = []
	for id in _action_ids:
		var control = _action_controls.get(id, null)
		if control == null or not is_instance_valid(control):
			continue
		var button := control as Button
		actions.append({
			"id": str(id),
			"name": str(button.accessibility_name),
			"description": str(button.accessibility_description),
			"focus_mode": button.focus_mode,
		})
	var rows: Array = []
	for row in _rows:
		rows.append({
			"key": str((row as Dictionary).get("key", "")),
			"name": _bounded(str((row as Dictionary).get("a11y_name", ""))),
			"description": _bounded(str((row as Dictionary).get("a11y_description", ""))),
		})
	return {
		"title": accessibility_name,
		"description": accessibility_description,
		"summary": str(_summary.accessibility_name) if _summary != null else "",
		"summary_description": str(_summary.accessibility_description) if _summary != null else "",
		"hint": str(_hint.accessibility_name) if _hint != null else "",
		"close": action_accessibility("close"),
		"actions": actions,
		"rows": rows,
		"live": str(_a11y.accessibility_name) if _a11y != null else "",
		"live_level": int(_a11y.accessibility_live) if _a11y != null else 0,
	}


# --- helpers ---------------------------------------------------------------

func band_rank(band: String) -> int:
	return int(BAND_RANK.get(band, 1))


func _band_text(band: String) -> String:
	var pair = BAND_LABELS.get(band, BAND_LABELS["fair"])
	return _t(str(pair[0]), str(pair[1]))


func _driver_label(driver: String) -> String:
	var pair = DRIVER_LABELS.get(driver, [driver, driver])
	return _t(str(pair[0]), str(pair[1]))


func _drivers_text(drivers: Array, contributions: Dictionary) -> String:
	if drivers.is_empty():
		return _t("base.ui.land_value.drivers_none", "none")
	var parts: PackedStringArray = PackedStringArray()
	var limit := mini(drivers.size(), MAX_DRIVERS_IN_LINE)
	for index in limit:
		var driver := str(drivers[index])
		var value := float(contributions.get(driver, 0.0))
		var sign_text := "+" if value >= 0.0 else "−"
		parts.append("%s %s%s" % [
			_driver_label(driver),
			sign_text,
			_float(absf(value), 2),
		])
	return " · ".join(parts)


func _t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(params)
	var value := str(_i18n.t(key, params))
	if value.begins_with("!") and value.ends_with("!"):
		return fallback.format(params)
	return value


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_DESC_MAX:
		return trimmed.substr(0, A11Y_DESC_MAX).strip_edges()
	return trimmed


func _locale() -> String:
	if _i18n != null and _i18n.has_method("locale"):
		return str(_i18n.locale())
	return WorldI18n.DEFAULT_LOCALE


func _int(value: int) -> String:
	return _i18n.format_int(value) if _i18n != null else str(value)


func _float(value: float, decimals: int) -> String:
	return _i18n.format_float(value, decimals) if _i18n != null else str(value)
