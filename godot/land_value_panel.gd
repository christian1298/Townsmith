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
## focus ring (sort chips, rows, Close), Left/Right move horizontally (mirrored
## in RTL), Enter/Space/A activates a sort chip or announces a row, Home/End
## jump to the first row/Close, Esc or B closes. Pad: D-pad moves, A accepts,
## B closes. Sorting is presentation-only over the already-built model rows:
## Default preserves the exact existing row order (including outside/city
## grouping), Value sorts average land value descending, Rent sorts total
## monthly rent descending, and Name sorts the localized settlement name
## ascending case-insensitively. Missing/invalid values sort last, ties break
## by stable settlement id/name. Sort is session-only and resets to Default on
## open; refresh preserves it. The panel never calls the bridge or mutates a
## store/save. While closed the root stays in the tree so the polite live
## region is always available; photo mode hides the root through the world's
## HUD item list.

signal closed

const WorldI18n = preload("res://world_i18n.gd")
const UiMotion = preload("res://ui_motion.gd")
const Design = preload("res://ui_theme.gd")

const A11Y_LIVE_POLITE := 1
## Bound for every accessibility name and description (docs/86 §5).
const A11Y_DESC_MAX := 200
const A11Y_LIVE_LIMIT := 160
const OPEN_SECONDS := 0.10

const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "land_value.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const EXPORT_ABSENT := "—"

const SORT_DEFAULT := "default"
const SORT_VALUE := "value"
const SORT_RENT := "rent"
const SORT_NAME := "name"
const SORT_ORDER: Array[String] = [
	SORT_DEFAULT, SORT_VALUE, SORT_RENT, SORT_NAME,
]
const SORT_KEYS := {
	"default": "base.ui.land_value.sort.default",
	"value": "base.ui.land_value.sort.value",
	"rent": "base.ui.land_value.sort.rent",
	"name": "base.ui.land_value.sort.name",
}
const SORT_FALLBACKS := {
	"default": "Default",
	"value": "Value",
	"rent": "Rent",
	"name": "Name",
}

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
const SIGNAL_LABELS := {
	"school_coverage": ["base.ui.land_value.signal.school_coverage", "School coverage"],
	"clinic_coverage": ["base.ui.land_value.signal.clinic_coverage", "Clinic coverage"],
	"fire_coverage": ["base.ui.land_value.signal.fire_coverage", "Fire coverage"],
	"police_coverage": ["base.ui.land_value.signal.police_coverage", "Police coverage"],
	"water_coverage": ["base.ui.land_value.signal.water_coverage", "Water coverage"],
	"power_coverage": ["base.ui.land_value.signal.power_coverage", "Power coverage"],
	"park_share": ["base.ui.land_value.signal.park_share", "Park share"],
	"crime_safety": ["base.ui.land_value.signal.crime_safety", "Crime safety"],
	"industry_proximity": ["base.ui.land_value.signal.industry_proximity", "Industry proximity"],
	"road_noise": ["base.ui.land_value.signal.road_noise", "Road noise"],
	"condition": ["base.ui.land_value.signal.condition", "Condition"],
}
const TOP_DRIVER_COUNT := 3
const DRIVER_EPSILON := 0.005
const MAX_DRIVERS_IN_LINE := 3

const TEXT_COLOR := Design.TEXT
const DETAIL_COLOR := Design.TEXT_MUTED

var _i18n = null
var _open := false
var _state: Dictionary = {}
var _rows: Array = []
var _sort_mode := SORT_DEFAULT
var _last_reveal_instant := true
var _signature := ""
var _action_ids: Array = []
var _action_controls: Dictionary = {}
var _sort_buttons: Dictionary = {}
var _close_button: Button
var _focus_index := 0
var _suppress_focus_announce := false
var _announce_count := 0
var _last_announcement := ""
var _last_announcement_kind := ""
var _status_text := ""
var _copy_requests := 0
var _export_requests := 0
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES

var _modal: Control
var _panel: PanelContainer
var _title: Label
var _summary: Label
var _sort_bar: VBoxContainer
var _sort_label: Label
var _sort_chips_row: HBoxContainer
var _scroll: ScrollContainer
var _rows_box: VBoxContainer
var _empty_label: Label
var _action_bar: HBoxContainer
var _copy_button: Button
var _export_button: Button
var _status: Label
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
	var style := Design.modal()
	style.set_content_margin_all(Design.SPACE_L)
	_panel.add_theme_stylebox_override("panel", style)
	center.add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 8)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.add_theme_font_size_override("font_size", Design.TYPE_HEADING)
	_title.add_theme_color_override("font_color", Design.TEXT)
	column.add_child(_title)

	_summary = Label.new()
	_summary.name = "Summary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_summary.add_theme_color_override("font_color", Design.TEXT_MUTED)
	column.add_child(_summary)

	_sort_bar = VBoxContainer.new()
	_sort_bar.name = "SortBar"
	_sort_bar.add_theme_constant_override("separation", 4)
	column.add_child(_sort_bar)

	_sort_label = Label.new()
	_sort_label.name = "SortLabel"
	_sort_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_sort_label.add_theme_color_override("font_color", Design.TEXT_MUTED)
	_sort_bar.add_child(_sort_label)

	_sort_chips_row = HBoxContainer.new()
	_sort_chips_row.name = "SortChipsRow"
	_sort_chips_row.add_theme_constant_override("separation", 6)
	_sort_bar.add_child(_sort_chips_row)
	for code in SORT_ORDER:
		var sort_chip := _make_sort_chip("SortChip_%s" % code)
		sort_chip.pressed.connect(_on_sort_chip_pressed.bind(code))
		sort_chip.focus_entered.connect(_on_sort_chip_focus_entered.bind(code))
		_sort_chips_row.add_child(sort_chip)
		_sort_buttons[code] = sort_chip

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
	_empty_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_empty_label.add_theme_color_override("font_color", Design.TEXT_MUTED)
	_empty_label.visible = false
	column.add_child(_empty_label)

	_action_bar = HBoxContainer.new()
	_action_bar.name = "LandValueActions"
	_action_bar.add_theme_constant_override("separation", 6)
	_action_bar.visible = false
	column.add_child(_action_bar)

	_copy_button = _make_button("Copy")
	_copy_button.name = "LandValueCopy"
	_copy_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_button("Export TSV")
	_export_button.name = "LandValueExport"
	_export_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_status = Label.new()
	_status.name = "LandValueStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	_status.add_theme_color_override("font_color", Design.SUCCESS)
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.visible = false
	column.add_child(_status)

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
	_hint.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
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
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	var styles := Design.button_styles(Design.BUTTON_SECONDARY)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(Design.BUTTON_SECONDARY)
	for item in colors:
		button.add_theme_color_override(item, colors[item])
	return button


func _make_sort_chip(node_name: String) -> Button:
	var button := _make_button(node_name)
	button.toggle_mode = true
	button.custom_minimum_size = Vector2(0.0, 30.0)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.add_theme_font_size_override("font_size", 12)
	_style_sort_chip(button, false)
	return button


func _style_sort_chip(button: Button, selected: bool) -> void:
	if button == null:
		return
	button.add_theme_color_override(
		"font_color", Design.ACCENT if selected else Design.TEXT)
	button.add_theme_color_override("font_hover_color", Design.TEXT)
	button.add_theme_color_override("font_pressed_color", Design.TEXT)
	button.add_theme_color_override("font_focus_color", Design.TEXT)
	button.add_theme_stylebox_override(
		"normal",
		Design.row_style(Design.ROW_SELECTED if selected else Design.ROW_NORMAL))
	button.add_theme_stylebox_override("hover", Design.row_style(Design.ROW_HOVER))
	button.add_theme_stylebox_override("pressed", Design.row_style(Design.ROW_SELECTED))
	button.add_theme_stylebox_override("focus", Design.row_style(Design.ROW_FOCUS))


func _style_row_button(button: Button) -> void:
	button.add_theme_color_override("font_color", Design.TEXT)
	button.add_theme_color_override("font_hover_color", Design.TEXT)
	button.add_theme_color_override("font_pressed_color", Design.TEXT)
	button.add_theme_color_override("font_focus_color", Design.TEXT)
	button.add_theme_stylebox_override("normal", Design.row_style(Design.ROW_NORMAL))
	button.add_theme_stylebox_override("hover", Design.row_style(Design.ROW_HOVER))
	button.add_theme_stylebox_override("pressed", Design.row_style(Design.ROW_SELECTED))
	button.add_theme_stylebox_override("focus", Design.row_style(Design.ROW_FOCUS))


func _apply_labels() -> void:
	if _title == null:
		return
	var title := _t("base.ui.land_value.title", "Land value & rent")
	var description := _bounded(_t(
		"base.ui.land_value.a11y.description",
		"Read-only land value panel. Arrows move, Enter selects, Esc closes."
	))
	_title.text = title
	_title.accessibility_name = _bounded(title)
	_title.accessibility_description = description
	_close_button.text = _t("base.ui.land_value.close", "Close")
	_close_button.accessibility_name = _bounded(_close_button.text)
	_close_button.accessibility_description = _bounded(_t(
		"base.ui.land_value.close_desc",
		"Close the land value panel and return to the world."
	))
	_hint.text = _t(
		"base.ui.land_value.hint",
		"Arrows/Tab move · Enter/A select · Ctrl+C copy · Esc/B closes"
	)
	_hint.accessibility_name = _bounded(_hint.text)
	_hint.accessibility_description = _bounded(_hint.text)
	if _copy_button != null:
		_copy_button.text = _t("base.ui.land_value.copy", "Copy")
		_copy_button.accessibility_name = _bounded(_copy_button.text)
		_copy_button.accessibility_description = _bounded(_t(
			"base.ui.land_value.copy_desc",
			"Copy the land value rows as TSV."
		))
	if _export_button != null:
		_export_button.text = _t("base.ui.land_value.export", "Export TSV")
		_export_button.accessibility_name = _bounded(_export_button.text)
		_export_button.accessibility_description = _bounded(_t(
			"base.ui.land_value.export_desc",
			"Save the land value rows as a TSV file."
		))
	if _status != null and not _status_text.is_empty():
		_status.text = _status_text
		_status.accessibility_name = _bounded(_status_text)
		_status.accessibility_description = _bounded(_status_text)
	accessibility_name = _bounded(_t(
		"base.ui.land_value.a11y.title", "Land value and rent"
	))
	accessibility_description = description
	_panel.accessibility_name = accessibility_name
	_panel.accessibility_description = description
	if _last_announcement.is_empty():
		_a11y.accessibility_name = _bounded(_t(
			"base.ui.land_value.a11y.live", "Land value announcements"
		))
	_a11y.accessibility_description = _bounded(
		_t("base.ui.land_value.a11y.live", "Land value announcements")
	)
	_a11y.accessibility_live = A11Y_LIVE_POLITE

	if _sort_label != null:
		var sort_label_text := _t("base.ui.land_value.sort.label", "Sort")
		var sort_group_desc := _t(
			"base.ui.land_value.sort.a11y_group", "Sort land value rows"
		)
		_sort_label.text = sort_label_text
		_sort_label.accessibility_name = _bounded(sort_label_text)
		_sort_label.accessibility_description = _bounded(sort_group_desc)
	if _sort_buttons.is_empty():
		return
	var chip_desc := _t(
		"base.ui.land_value.sort.chip_desc",
		"Press Enter, Space, or A to sort rows."
	)
	for code in SORT_ORDER:
		var chip = _sort_buttons.get(code, null)
		if chip == null or not is_instance_valid(chip):
			continue
		var mode_text := _sort_mode_text(code)
		var chip_a11y := _t(
			"base.ui.land_value.sort.chip",
			"Sort: {mode}",
			{"mode": mode_text}
		)
		(chip as Button).text = mode_text
		(chip as Button).set_pressed_no_signal(code == _sort_mode)
		(chip as Button).accessibility_name = _bounded(chip_a11y)
		(chip as Button).accessibility_description = _bounded(chip_desc)
		_style_sort_chip(chip as Button, code == _sort_mode)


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


static func _is_valid_number(value) -> bool:
	if value is int or value is float:
		return is_finite(float(value))
	return false


func _apply_sort(rows: Array) -> void:
	match _sort_mode:
		SORT_VALUE:
			rows.sort_custom(_sort_less_value)
		SORT_RENT:
			rows.sort_custom(_sort_less_rent)
		SORT_NAME:
			rows.sort_custom(_sort_less_name)


func _sort_tie_less(a: Dictionary, b: Dictionary) -> bool:
	var id_a := int(a.get("settlement_id", -1))
	var id_b := int(b.get("settlement_id", -1))
	if id_a != id_b:
		return id_a < id_b
	var name_a := str(a.get("name", "")).strip_edges().to_lower()
	var name_b := str(b.get("name", "")).strip_edges().to_lower()
	if name_a != name_b:
		return name_a < name_b
	return str(a.get("key", "")) < str(b.get("key", ""))


func _sort_less_value(a: Dictionary, b: Dictionary) -> bool:
	var valid_a := bool(a.get("value_valid", true))
	var valid_b := bool(b.get("value_valid", true))
	if valid_a != valid_b:
		return valid_a
	if valid_a:
		var value_a := float(a.get("average", 0.0))
		var value_b := float(b.get("average", 0.0))
		if value_a != value_b:
			return value_a > value_b
	return _sort_tie_less(a, b)


func _sort_less_rent(a: Dictionary, b: Dictionary) -> bool:
	var valid_a := bool(a.get("rent_valid", true))
	var valid_b := bool(b.get("rent_valid", true))
	if valid_a != valid_b:
		return valid_a
	if valid_a:
		var rent_a := float(a.get("rent_total", 0.0))
		var rent_b := float(b.get("rent_total", 0.0))
		if rent_a != rent_b:
			return rent_a > rent_b
	return _sort_tie_less(a, b)


func _sort_less_name(a: Dictionary, b: Dictionary) -> bool:
	var name_a := str(a.get("name", "")).strip_edges().to_lower()
	var name_b := str(b.get("name", "")).strip_edges().to_lower()
	if name_a != name_b:
		return name_a < name_b
	return _sort_tie_less(a, b)


func _sort_mode_text(mode: String) -> String:
	if SORT_KEYS.has(mode):
		return _t(
			str(SORT_KEYS[mode]),
			str(SORT_FALLBACKS.get(mode, mode.capitalize()))
		)
	return _t("base.ui.land_value.sort.default", "Default")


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
	_sort_mode = SORT_DEFAULT
	_set_status("")
	_modal.visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_modal.mouse_filter = Control.MOUSE_FILTER_STOP
	_apply_labels()
	_render(true)
	var target := _default_focus_id()
	if not target.is_empty():
		focus_action(target)
	_last_reveal_instant = UiMotion.duration(OPEN_SECONDS) <= 0.0
	if _last_reveal_instant:
		_panel.modulate.a = 1.0
	else:
		UiMotion.fade_in(_panel, OPEN_SECONDS)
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
	_sync_sort_controls(not (model.get("rows", []) as Array).is_empty())
	_sync_export_controls(_has_export_data())
	var signature := _build_signature(model)
	var rebuild := force or signature != _signature
	if rebuild:
		var focused_id := focused_action_id() if _open else ""
		_signature = signature
		_rebuild_rows(model)
		if _open:
			if focused_id == "" or not focus_action(focused_id):
				var target := _default_focus_id()
				if not target.is_empty():
					focus_action(target)
	else:
		_rows = model["rows"]
	_update_summary(model)
	_update_empty_visibility()


func _sync_sort_controls(has_rows: bool) -> void:
	if _sort_bar != null:
		_sort_bar.visible = has_rows
	if _sort_chips_row != null:
		_sort_chips_row.visible = has_rows
	for code in SORT_ORDER:
		var chip = _sort_buttons.get(code, null)
		if chip == null or not is_instance_valid(chip):
			continue
		(chip as Button).disabled = not has_rows


func _sync_export_controls(populated: bool) -> void:
	if _action_bar != null:
		_action_bar.visible = populated
	for button in [_copy_button, _export_button]:
		if button == null:
			continue
		(button as Button).visible = populated
		(button as Button).disabled = not populated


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
			var raw_average = row.get("average", null)
			var value_valid := _is_valid_number(raw_average)
			var average := float(raw_average) if value_valid else 0.0
			var band := str(row.get("band", "fair"))
			var band_text := _band_text(band)
			var average_text := _float(average, 2)
			var raw_rent = row.get("rent_total", null)
			var rent_valid := _is_valid_number(raw_rent)
			var rent_total := float(raw_rent) if rent_valid else 0.0
			var rent_text := _int(roundi(rent_total))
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
				"rent_total": rent_total,
				"rent_text": rent_text,
				"count_text": count_text,
				"value_valid": value_valid,
				"rent_valid": rent_valid,
				"signals": (row.get("signals", {}) as Dictionary).duplicate(true),
				"contributions": contributions.duplicate(true),
				"drivers": drivers.duplicate(),
				"drivers_text": drivers_text,
				"text": text,
				"a11y_name": a11y_name,
				"a11y_description": a11y_description,
			})
	_apply_sort(rows)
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
	parts.append(str(_sort_mode))
	parts.append(str(model.get("has_data", false)))
	parts.append(str(model.get("count", 0)))
	parts.append(str(model.get("average", 0.0)))
	parts.append(str(model.get("band", "")))
	parts.append(str(model.get("rent_total", 0.0)))
	for row in model.get("rows", []):
		parts.append("%s|%s|%s|%s|%s|%s|%s" % [
			str(row.get("key", "")),
			str(row.get("name", "")),
			str(row.get("average", "")),
			str(row.get("band", "")),
			str(row.get("value_valid", "")),
			str(row.get("rent_valid", "")),
			str(row.get("text", "")),
		])
	return "\n".join(parts)


func _rebuild_rows(model: Dictionary) -> void:
	for child in _rows_box.get_children():
		_rows_box.remove_child(child)
		child.free()
	_action_ids.clear()
	_action_controls.clear()

	for code in SORT_ORDER:
		var chip = _sort_buttons.get(code, null)
		if chip == null or not is_instance_valid(chip):
			continue
		var sort_id := _sort_action_id(code)
		_action_ids.append(sort_id)
		_action_controls[sort_id] = chip

	_rows = model.get("rows", [])
	for row in _rows:
		var button := _make_button("Row_%s" % str(row.get("key", "row")))
		_style_row_button(button)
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

	if _has_export_data():
		_action_ids.append("copy")
		_action_controls["copy"] = _copy_button
		_action_ids.append("export")
		_action_controls["export"] = _export_button

	_action_ids.append("close")
	_action_controls["close"] = _close_button


static func _sort_action_id(code: String) -> String:
	return "sort:%s" % code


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

func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if not _open:
		return false
	if ctrl and not shift and code == KEY_C:
		copy_land_value()
		return true
	match code:
		KEY_ESCAPE, KEY_B:
			close()
			return true
		KEY_TAB:
			return _move_focus(-1 if shift else 1)
		KEY_UP:
			return _move_focus(-1)
		KEY_DOWN:
			return _move_focus(1)
		KEY_LEFT:
			return _move_focus(_horizontal_step(-1))
		KEY_RIGHT:
			return _move_focus(_horizontal_step(1))
		KEY_HOME:
			var home_id := _first_row_id()
			if home_id.is_empty():
				var ring_home := _focusable_ids()
				if ring_home.is_empty():
					return false
				home_id = str(ring_home[0])
			focus_action(home_id)
			_announce(_action_control(home_id), "focus")
			return true
		KEY_END:
			var ring_end := _focusable_ids()
			if ring_end.is_empty():
				return false
			var end_id := str(ring_end[ring_end.size() - 1])
			focus_action(end_id)
			_announce(_action_control(end_id), "focus")
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A:
			return _activate_focused()
	return false


func handle_pad(action: String) -> bool:
	if not _open:
		return false
	match action:
		"ui_up":
			return _move_focus(-1)
		"ui_down":
			return _move_focus(1)
		"ui_left":
			return _move_focus(_horizontal_step(-1))
		"ui_right":
			return _move_focus(_horizontal_step(1))
		"ui_accept":
			return _activate_focused()
		"ui_cancel":
			close()
			return true
	return false


func _horizontal_step(step: int) -> int:
	return -step if is_layout_rtl() else step


func _focusable_ids() -> Array:
	var result: Array = []
	for id in _action_ids:
		var control = _action_controls.get(id, null)
		if control == null or not is_instance_valid(control):
			continue
		if not (control as Control).is_visible_in_tree() or (control as Button).disabled:
			continue
		result.append(id)
	return result


func _first_row_id() -> String:
	for id in _action_ids:
		var sid := str(id)
		if sid == "close" or sid == "copy" or sid == "export" \
				or sid.begins_with("sort:"):
			continue
		var control = _action_controls.get(sid, null)
		if control == null or not is_instance_valid(control):
			continue
		if not (control as Control).is_visible_in_tree() or (control as Button).disabled:
			continue
		return sid
	return ""


func _default_focus_id() -> String:
	var row_id := _first_row_id()
	if not row_id.is_empty():
		return row_id
	var ring := _focusable_ids()
	if ring.is_empty():
		return ""
	return str(ring[0])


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
	if id == "copy":
		copy_land_value()
		return true
	if id == "export":
		export_land_value()
		return true
	if id.begins_with("sort:"):
		var code := id.substr(5)
		if not set_sort_mode(code, true):
			return false
		focus_action(id)
		return true
	# Row buttons are read-only: activating keeps focus and announces the row.
	_announce(_action_control(id), "focus")
	return true


func _on_sort_chip_pressed(code: String) -> void:
	if not _open:
		return
	_focus_sort_chip(code, false)
	set_sort_mode(code, true)


func _on_sort_chip_focus_entered(code: String) -> void:
	if _suppress_focus_announce or not _open:
		return
	var id := _sort_action_id(code)
	_announce(_bounded(_action_control(id)), "focus")


func _on_close_pressed() -> void:
	close()


func _on_copy_pressed() -> void:
	copy_land_value()


func _on_export_pressed() -> void:
	export_land_value()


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
	if not (control as Control).is_visible_in_tree() or (control as Button).disabled:
		return false
	_suppress_focus_announce = true
	(control as Control).grab_focus()
	_suppress_focus_announce = false
	_focus_index = maxi(_action_ids.find(id), 0)
	return (control as Control).has_focus()


func _focus_sort_chip(code: String, announce_focus: bool = true) -> bool:
	if not _open:
		return false
	var chip = _sort_buttons.get(code, null)
	if chip == null or not is_instance_valid(chip):
		return false
	if not (chip as Control).is_visible_in_tree() or (chip as Button).disabled:
		return false
	var id := _sort_action_id(code)
	var ok := focus_action(id)
	if ok and announce_focus:
		_announce(_bounded(_action_control(id)), "focus")
	return ok


## Select the deterministic row sort mode. Session-only; resets on open.
## Unknown codes are ignored. Never touches the bridge or any store/save.
func set_sort_mode(mode: String, announce_change: bool = true) -> bool:
	if not _open:
		return false
	var normalized := str(mode).strip_edges().to_lower()
	if normalized.is_empty():
		normalized = SORT_DEFAULT
	if not SORT_ORDER.has(normalized):
		return false
	_sort_mode = normalized
	_render(true)
	var focus_id := focused_sort_code()
	if not focus_id.is_empty():
		focus_action(_sort_action_id(focus_id))
	if announce_change:
		_announce(_sort_announcement(), "sort")
	return true


func _sort_announcement() -> String:
	var mode_text := _sort_mode_text(_sort_mode)
	if _rows.is_empty():
		return _t(
			"base.ui.land_value.sort.announce_empty",
			"Sorted by {mode}. No rows.",
			{"mode": mode_text}
		)
	return _t(
		"base.ui.land_value.sort.announce",
		"Sorted by {mode}. {count} rows.",
		{"mode": mode_text, "count": _int(_rows.size())}
	)


func sort_mode() -> String:
	return _sort_mode


func focused_sort_code() -> String:
	var id := focused_action_id()
	if id.begins_with("sort:"):
		return id.substr(5)
	return ""


func sort_chip_node(code: String) -> Button:
	if not _sort_buttons.has(code):
		return null
	var chip = _sort_buttons[code]
	if chip != null and is_instance_valid(chip):
		return chip as Button
	return null


func sort_chip_text(code: String) -> String:
	var chip := sort_chip_node(code)
	return chip.text if chip != null else ""


func sort_label_text() -> String:
	return _sort_label.text if _sort_label != null else ""


func sort_bar_visible() -> bool:
	return _sort_bar != null and _sort_bar.visible


func last_reveal_instant() -> bool:
	return _last_reveal_instant


func panel_node() -> PanelContainer:
	return _panel


func focus_ring_style_ok() -> bool:
	if _close_button == null or not _close_button.has_theme_stylebox_override("focus"):
		return false
	for code in SORT_ORDER:
		var chip := sort_chip_node(code)
		if chip == null or not chip.has_theme_stylebox_override("focus"):
			return false
	for id in _action_ids:
		if str(id).begins_with("sort:") or str(id) == "close" \
				or str(id) == "copy" or str(id) == "export":
			continue
		var control = _action_controls.get(id, null)
		if control == null or not is_instance_valid(control):
			continue
		if not (control as Control).has_theme_stylebox_override("focus"):
			return false
	for button in [_copy_button, _export_button]:
		if button == null or not (button as Button).has_theme_stylebox_override("focus"):
			return false
	return true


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
	_last_announcement = _clip(message, A11Y_LIVE_LIMIT)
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
		"name": _bounded(str(button.accessibility_name)),
		"description": _bounded(str(button.accessibility_description)),
		"focus_mode": button.focus_mode,
		"selected": button.button_pressed,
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
	var sort_chips: Array = []
	for code in SORT_ORDER:
		var chip := sort_chip_node(code)
		sort_chips.append({
			"code": code,
			"text": _bounded(chip.text) if chip != null else "",
			"name": _bounded(str(chip.accessibility_name)) if chip != null else "",
			"description": _bounded(str(chip.accessibility_description)) if chip != null else "",
			"selected": chip.button_pressed if chip != null else false,
			"disabled": chip.disabled if chip != null else true,
		})
	return {
		"title": _bounded(accessibility_name),
		"description": _bounded(accessibility_description),
		"summary": _bounded(str(_summary.accessibility_name)) if _summary != null else "",
		"summary_description": _bounded(str(_summary.accessibility_description)) if _summary != null else "",
		"hint": _bounded(str(_hint.accessibility_name)) if _hint != null else "",
		"sort_label": _bounded(str(_sort_label.accessibility_name)) if _sort_label != null else "",
		"sort_chips": sort_chips,
		"close": action_accessibility("close"),
		"copy": _export_action_accessibility("copy"),
		"export": _export_action_accessibility("export"),
		"status": _bounded(_status_text),
		"actions": actions,
		"rows": rows,
		"live": _bounded(str(_a11y.accessibility_name)) if _a11y != null else "",
		"live_level": int(_a11y.accessibility_live) if _a11y != null else 0,
	}


func _export_action_accessibility(id: String) -> Dictionary:
	var control: Button = _copy_button if id == "copy" else _export_button
	if control == null or not is_instance_valid(control):
		return {}
	return {
		"name": _bounded(str(control.accessibility_name)),
		"description": _bounded(str(control.accessibility_description)),
		"focus_mode": control.focus_mode,
		"disabled": control.disabled,
		"visible": control.is_visible_in_tree(),
	}


# --- copy / export ---------------------------------------------------------

func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func status_text() -> String:
	return _status_text


func status_visible() -> bool:
	return _status != null and _status.visible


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


func copy_requests() -> int:
	return _copy_requests


func export_requests() -> int:
	return _export_requests


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable without a
## synthetic model; non-positive values restore the shipped constants.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_limits() -> Dictionary:
	return {
		"rows": _export_max_rows,
		"bytes": _export_max_bytes,
	}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(export_filename())


func _has_export_data() -> bool:
	if not _open:
		return false
	if not bool(_state.get("open", false)):
		return false
	if int(_state.get("count", 0)) <= 0:
		return false
	return not _canonical_state_rows().is_empty()


## Modeled rows in the deterministic Default order (settlement rows by id,
## then outside/city), independent of the presentation sort mode or UI focus.
func _canonical_state_rows() -> Array:
	var source = _state.get("rows", [])
	var rows: Array = []
	if source is Array:
		for raw in source:
			if raw is Dictionary:
				rows.append((raw as Dictionary).duplicate(true))
	rows.sort_custom(func(a, b):
		var a_dict: Dictionary = a
		var b_dict: Dictionary = b
		var a_id := int(a_dict.get("settlement_id", -1))
		var b_id := int(b_dict.get("settlement_id", -1))
		var a_default := bool(a_dict.get("default_group", a_id < 0))
		var b_default := bool(b_dict.get("default_group", b_id < 0))
		if a_default != b_default:
			return not a_default
		if a_id != b_id:
			return a_id < b_id
		return str(a_dict.get("key", "")) < str(b_dict.get("key", "")))
	return rows


func _row_display_name(row: Dictionary) -> String:
	var display_name := str(row.get("name", ""))
	if not display_name.is_empty():
		return display_name
	var name_key := str(row.get("name_key", "base.ui.land_value.city"))
	if name_key == "base.ui.land_value.settlement_fallback":
		return _t(
			name_key,
			"Settlement {id}",
			{"id": _int(int(row.get("settlement_id", 0)))}
		)
	if name_key == "base.ui.land_value.outside":
		return _t(name_key, "Outside settlements")
	return _t(name_key, "City")


func _signal_label(signal_key: String) -> String:
	var pair = SIGNAL_LABELS.get(signal_key, [
		"base.ui.land_value.signal.%s" % signal_key,
		signal_key.capitalize().replace("_", " "),
	])
	return _t(str(pair[0]), str(pair[1]))


func export_columns() -> Array:
	var columns: Array = [
		_t("base.ui.land_value.export.column.key", "Key"),
		_t("base.ui.land_value.export.column.kind", "Kind"),
		_t("base.ui.land_value.export.column.settlement_id", "Settlement ID"),
		_t("base.ui.land_value.export.column.name", "Name"),
		_t("base.ui.land_value.export.column.buildings", "Buildings"),
		_t("base.ui.land_value.export.column.value", "Value"),
		_t("base.ui.land_value.export.column.band", "Band"),
		_t("base.ui.land_value.export.column.rent", "Rent"),
		_t("base.ui.land_value.export.column.area", "Area m²"),
		_t("base.ui.land_value.export.column.state", "State"),
		_t("base.ui.land_value.export.column.reason", "Reason"),
		_t("base.ui.land_value.export.column.drivers", "Top drivers"),
	]
	for driver in DRIVER_ORDER:
		columns.append(_t(
			"base.ui.land_value.export.column.contribution",
			"Contribution: {name}",
			{"name": _driver_label(str(driver))}
		))
	for signal_key in SIGNAL_KEYS:
		columns.append(_t(
			"base.ui.land_value.export.column.signal",
			"Signal: {name}",
			{"name": _signal_label(signal_key)}
		))
	return columns


func _add_reason(reasons: Array, text: String) -> void:
	if text.is_empty() or reasons.has(text):
		return
	reasons.append(text)


func _export_row(row: Dictionary) -> Array:
	var reasons: Array = []
	var key := str(row.get("key", ""))
	var kind_text := _t("base.ui.land_value.export.kind.settlement", "Settlement")
	if key == "city":
		kind_text = _t("base.ui.land_value.export.kind.city", "City")
	elif key == "outside":
		kind_text = _t("base.ui.land_value.export.kind.outside", "Outside")
	var settlement_id := int(row.get("settlement_id", -1))
	var settlement_id_text := _int(settlement_id) if settlement_id >= 0 else EXPORT_ABSENT

	var raw_count = row.get("count", null)
	var count_valid := _is_valid_number(raw_count)
	var count_text := EXPORT_ABSENT
	if count_valid:
		count_text = _int(int(raw_count))
	else:
		_add_reason(reasons, _t(
			"base.ui.land_value.export.reason.count",
			"missing or non-finite building count"
		))

	var raw_value = row.get("average", null)
	var value_valid := _is_valid_number(raw_value)
	var value_text := EXPORT_ABSENT
	if value_valid:
		value_text = _float(float(raw_value), 2)
	else:
		_add_reason(reasons, _t(
			"base.ui.land_value.export.reason.value",
			"missing or non-finite land value"
		))

	var band_text := EXPORT_ABSENT
	var raw_band := str(row.get("band", ""))
	if value_valid:
		if BAND_LABELS.has(raw_band):
			band_text = _band_text(raw_band)
		else:
			_add_reason(reasons, _t(
				"base.ui.land_value.export.reason.band", "missing band"
			))

	var raw_rent = row.get("rent_total", null)
	var rent_valid := _is_valid_number(raw_rent)
	var rent_text := EXPORT_ABSENT
	if rent_valid:
		rent_text = _float(float(raw_rent), 2)
	else:
		_add_reason(reasons, _t(
			"base.ui.land_value.export.reason.rent",
			"missing or non-finite rent"
		))

	var raw_area = row.get("area_m2", null)
	var area_text := EXPORT_ABSENT
	if _is_valid_number(raw_area):
		area_text = _float(float(raw_area), 2)
	else:
		_add_reason(reasons, _t(
			"base.ui.land_value.export.reason.area",
			"missing or non-finite area"
		))

	var contribs_raw = row.get("contributions", null)
	var has_contributions := contribs_raw is Dictionary \
		and not (contribs_raw as Dictionary).is_empty()
	var contribution_cells: Array = []
	if not has_contributions:
		_add_reason(reasons, _t(
			"base.ui.land_value.export.reason.contributions",
			"contributions unavailable"
		))
		for _driver in DRIVER_ORDER:
			contribution_cells.append(EXPORT_ABSENT)
	else:
		var contributions: Dictionary = contribs_raw
		for driver in DRIVER_ORDER:
			var raw = contributions.get(driver, null)
			if _is_valid_number(raw):
				contribution_cells.append(_float(float(raw), 2))
			else:
				contribution_cells.append(EXPORT_ABSENT)
				_add_reason(reasons, _t(
					"base.ui.land_value.export.reason.contribution",
					"missing or non-finite contribution: {name}",
					{"name": _driver_label(str(driver))}
				))

	var signals_raw = row.get("signals", null)
	var has_signals := signals_raw is Dictionary \
		and not (signals_raw as Dictionary).is_empty()
	var signal_cells: Array = []
	if not has_signals:
		_add_reason(reasons, _t(
			"base.ui.land_value.export.reason.signals",
			"signals unavailable"
		))
		for _signal_key in SIGNAL_KEYS:
			signal_cells.append(EXPORT_ABSENT)
	else:
		var signals: Dictionary = signals_raw
		for signal_key in SIGNAL_KEYS:
			var raw = signals.get(signal_key, null)
			if _is_valid_number(raw):
				signal_cells.append(_float(float(raw), 2))
			else:
				signal_cells.append(EXPORT_ABSENT)
				_add_reason(reasons, _t(
					"base.ui.land_value.export.reason.signal",
					"missing or non-finite signal: {name}",
					{"name": _signal_label(str(signal_key))}
				))

	var drivers_raw = row.get("drivers", [])
	var drivers: Array = drivers_raw if drivers_raw is Array else []
	var drivers_text := EXPORT_ABSENT
	if has_contributions:
		drivers_text = _drivers_text(drivers, contribs_raw as Dictionary)

	var available := value_valid and rent_valid
	var state_text := _t(
		"base.ui.land_value.export.state.available" if available
		else "base.ui.land_value.export.state.unavailable",
		"Available" if available else "Unavailable"
	)
	var cells: Array = [
		key,
		kind_text,
		settlement_id_text,
		_row_display_name(row),
		count_text,
		value_text,
		band_text,
		rent_text,
		area_text,
		state_text,
		" · ".join(reasons),
		drivers_text,
	]
	cells.append_array(contribution_cells)
	cells.append_array(signal_cells)
	return cells


## All modeled settlement rows in deterministic Default order. Rows are
## exported regardless of the active presentation sort; values never fabricate
## missing or non-finite fields (`—` plus a reason instead).
func export_rows() -> Array:
	if not _has_export_data():
		return []
	var rows: Array = []
	for row in _canonical_state_rows():
		rows.append(_export_row(row))
	return rows


func _export_summary_lines() -> PackedStringArray:
	var lines: PackedStringArray = PackedStringArray()
	var count_text := _int(int(_state.get("count", 0)))
	var raw_average = _state.get("average", null)
	var average_text := EXPORT_ABSENT
	if _is_valid_number(raw_average):
		average_text = _float(float(raw_average), 2)
	var band_text := EXPORT_ABSENT
	var raw_band := str(_state.get("band", ""))
	if BAND_LABELS.has(raw_band):
		band_text = _band_text(raw_band)
	var raw_rent = _state.get("rent_total", null)
	var rent_text := EXPORT_ABSENT
	if _is_valid_number(raw_rent):
		rent_text = _float(float(raw_rent), 2)
	lines.append(_t(
		"base.ui.land_value.export.summary",
		"{title} — {count} buildings · average {average} ({band}) · rent {rent}",
		{
			"title": _t("base.ui.land_value.title", "Land value & rent"),
			"count": count_text,
			"average": average_text,
			"band": band_text,
			"rent": rent_text,
		}
	))
	return lines


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes using
## standard double-quote escaping so column shape survives round trips.
func tsv_escape(value: String) -> String:
	if not (
		value.contains("\t") or value.contains("\n")
		or value.contains("\r") or value.contains("\"")
	):
		return value
	return "\"" + value.replace("\"", "\"\"") + "\""


func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	var header: PackedStringArray = PackedStringArray()
	for column in columns:
		header.append(tsv_escape(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts: PackedStringArray = PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines) + "\n"


func export_text() -> String:
	if not _has_export_data():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	for line in _export_summary_lines():
		lines.append("# " + line)
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	if not table.is_empty():
		lines.append(table)
	return "\n".join(lines) + "\n"


func export_within_bounds() -> bool:
	if not _has_export_data():
		return false
	var rows := export_rows()
	if rows.size() > _export_max_rows:
		return false
	return export_text().to_utf8_buffer().size() <= _export_max_bytes


func _write_clipboard(text: String) -> Dictionary:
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


## Record the modeled land value rows as TSV in the clipboard (headless reports
## the unavailable clipboard instead of pretending it wrote). Empty/unavailable
## models refuse with explicit status and no text.
func copy_land_value() -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": 0,
		"reason": "",
	}
	if not _has_export_data():
		var state_open := bool(_state.get("open", false))
		var missing_status := "empty" if _open and state_open else "unavailable"
		result["status"] = missing_status
		if not _open:
			result["reason"] = "closed"
		elif not state_open:
			result["reason"] = "unavailable"
		else:
			result["reason"] = "empty"
		_last_copy_result = result
		var missing_msg := _t(
			"base.ui.land_value.copy_empty" if missing_status == "empty"
			else "base.ui.land_value.copy_unavailable",
			"No land value rows to copy." if missing_status == "empty"
			else "Land value data unavailable; nothing to copy."
		)
		_set_status(missing_msg)
		_announce(missing_msg, "copy")
		return result
	var rows := export_rows().size()
	var text := export_text()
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
	var msg := ""
	if result["status"] == "copied":
		msg = _t(
			"base.ui.land_value.copied",
			"Copied {rows} land value rows.",
			{"rows": _int(rows)}
		)
	else:
		msg = _t(
			"base.ui.land_value.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} land value rows recorded.",
			{"rows": _int(rows)}
		)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled rows as deterministic TSV. Writes through a `.tmp`
## sibling plus rename so a partial file never appears under the final name.
## Empty/unavailable/oversized models refuse before any filesystem write.
## `path` overrides the default `user://exports/land_value.tsv`.
func export_land_value(path: String = "") -> Dictionary:
	_export_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"path": "",
		"file": "",
		"rows": 0,
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "",
	}
	if not _has_export_data():
		var state_open := bool(_state.get("open", false))
		var missing_status := "empty" if _open and state_open else "unavailable"
		result["status"] = missing_status
		if not _open:
			result["error"] = "closed"
		elif not state_open:
			result["error"] = "unavailable"
		else:
			result["error"] = "empty"
		_last_export_result = result
		var missing_msg := _t(
			"base.ui.land_value.export_empty" if missing_status == "empty"
			else "base.ui.land_value.export_unavailable",
			"No land value rows to export." if missing_status == "empty"
			else "Land value data unavailable; nothing to export."
		)
		_set_status(missing_msg)
		_announce(missing_msg, "export")
		return result
	var rows := export_rows().size()
	result["rows"] = rows
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result
		var large_msg := _t(
			"base.ui.land_value.export_too_large",
			"Land value rows too large to export."
		)
		_set_status(large_msg)
		_announce(large_msg, "export")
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
		var failed_msg := _t(
			"base.ui.land_value.export_failed",
			"Export failed: {reason}.",
			{"reason": fail_reason}
		)
		_set_status(failed_msg)
		_announce(failed_msg, "export")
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
	var msg := _t(
		"base.ui.land_value.exported",
		"Exported {rows} land value rows to {file}.",
		{"rows": _int(rows), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce(msg, "export")
	return result


func _set_status(text: String) -> void:
	_status_text = _clip(text, A11Y_LIVE_LIMIT)
	if _status != null:
		_status.text = _status_text
		_status.visible = not _status_text.is_empty()
		_status.accessibility_name = _bounded(_status_text)
		_status.accessibility_description = _bounded(_status_text)


func _clip(text: String, limit: int) -> String:
	var clipped := text.strip_edges()
	if clipped.length() > limit:
		clipped = clipped.substr(0, limit)
	return clipped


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
