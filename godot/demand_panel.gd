extends VBoxContainer

## Compact "Demand & capacity" section for the F1 city dashboard.
##
## The rows read only the values the bridge already exposes:
## - `city_summary()`: population, housing_capacity, jobs, employed, unemployed;
## - `utilities_state()`: water/power demand, capacity, served, open.
##
## The section does not run a second simulation. A row's status is a direct
## comparison of the demand the simulation reports with the capacity the
## simulation reports: demand above capacity is **Short**, equal is
## **Balanced**, and capacity above demand is **Over capacity**. A value the
## bridge does not have (no world, no utility store, no consumers) renders as
## the explicit `—` state instead of a fabricated zero.
##
## The appended "Demand hints" section is a toggle row plus the overlay legend
## and one "why" line. It owns no hint data itself: the world hands it the small
## state dictionary `demand_hints.gd` returns, and the section only formats it.
## `hints_toggle_requested` is the only way it can change the world, and the
## world treats that as a view toggle, never a simulation or save change.
##
## Layout is built once in `_init()`. `refresh()` only rewrites text and
## accessibility properties, so the dashboard's 0.5 s cadence allocates no
## nodes. The four rows plus the hints row are focusable buttons that reuse the
## build strip's gold focus ring and are wired into a vertical focus ring.
##
## A focusable **Sort** action cycles the session-only presentation order
## (Default / Name / Status / Value). Default keeps the exact legacy row order
## and export bytes; every other mode is a deterministic total order with the
## canonical row key as the final tie-breaker. The displayed rows and the
## Copy/Export TSV share the active order; sorting never mutates a store, save
## field, or checksum.

signal hints_toggle_requested

const WorldI18n = preload("res://world_i18n.gd")
const Design = preload("res://ui_theme.gd")

const ROW_HOUSING := "housing"
const ROW_JOBS := "jobs"
const ROW_UTILITIES := "utilities"
const ROW_EDUCATION := "education"
const ROW_HEALTH := "health"
const ROW_SAFETY := "safety"
const ROW_KEYS := [ROW_HOUSING, ROW_JOBS, ROW_UTILITIES, ROW_EDUCATION, ROW_HEALTH, ROW_SAFETY]

const STATE_SHORT := "short"
const STATE_BALANCED := "balanced"
const STATE_OVER := "over"
const STATE_UNAVAILABLE := "unavailable"
const STATE_HEALTHY := "healthy"
const STATE_STABLE := "stable"
const STATE_AT_RISK := "at_risk"
const STATE_SAFE := "safe"
const STATE_WATCH := "watch"
const STATE_ACTIVE := "active"

## Sick share that turns the health row's status to "At risk".
const HEALTH_AT_RISK_SHARE := 0.10

## Crime rate that turns the safety row to Watch and At risk.
const CRIME_WATCH_RATE := 0.05
const CRIME_AT_RISK_RATE := 0.15

const ROW_TOURISM := "tourism"
const ROW_WASTE_FILL := "waste_fill"
const ROW_WASTE_HYGIENE := "waste_hygiene"
const ROW_WASTE_BLOCKED := "waste_blocked"
const WASTE_ROW_KEYS := [ROW_WASTE_FILL, ROW_WASTE_HYGIENE, ROW_WASTE_BLOCKED]
const ROW_HINTS := "hints"

## Canonical row order (the legacy display order and the Default sort).
const ALL_ROW_KEYS: Array[String] = [
	ROW_HOUSING, ROW_JOBS, ROW_UTILITIES, ROW_EDUCATION, ROW_HEALTH,
	ROW_SAFETY, ROW_WASTE_FILL, ROW_WASTE_HYGIENE, ROW_WASTE_BLOCKED,
	ROW_TOURISM, ROW_HINTS,
]

const SORT_DEFAULT := "default"
const SORT_NAME := "name"
const SORT_STATUS := "status"
const SORT_VALUE := "value"
const SORT_ORDER: Array[String] = [
	SORT_DEFAULT, SORT_NAME, SORT_STATUS, SORT_VALUE,
]
const SORT_KEYS := {
	"default": "base.ui.demand.sort.default",
	"name": "base.ui.demand.sort.name",
	"status": "base.ui.demand.sort.status",
	"value": "base.ui.demand.sort.value",
}
const SORT_FALLBACKS := {
	"default": "Default",
	"name": "Name",
	"status": "Status",
	"value": "Value",
}

## Attention-first status order for the Status sort; unknown codes rank last.
const STATUS_SORT_RANK := {
	"short": 0,
	"at_risk": 1,
	"blocked": 2,
	"full": 3,
	"watch": 4,
	"low": 5,
	"fair": 6,
	"stable": 7,
	"filling": 8,
	"active": 9,
	"healthy": 10,
	"safe": 11,
	"balanced": 12,
	"over": 13,
	"clean": 14,
	"clear": 15,
	"unavailable": 16,
}

const STATE_FULL := "full"
const STATE_FILLING := "filling"
const STATE_CLEAR := "clear"
const STATE_LOW := "low"
const STATE_FAIR := "fair"
const STATE_CLEAN := "clean"
const STATE_BLOCKED := "blocked"

## Hygiene below this value is reported as low and raises the HUD warning.
const LOW_HYGIENE := 0.5

## Float guard for demand/capacity equality. Utilities store f64 demand where
## power adds 0.25 per resident plus one per worker, so exact integer equality
## is not reliable for that row.
const EPSILON := 0.000_001

const A11Y_NAME_LIMIT := 80
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_LIMIT := 120
const A11Y_STATUS_LIMIT := 160
const A11Y_LIVE_POLITE := 1
const NOT_AVAILABLE := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "demand.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const EXPORT_COLUMN_COUNT := 7

var _i18n
var _title: Label
var _rows: Array[Button] = []
var _details: Array[Label] = []
var _by_key: Dictionary = {}
var _statuses: Dictionary = {}
var _texts: Dictionary = {}
var _a11y_names: Dictionary = {}
var _a11y_descriptions: Dictionary = {}
var _hints_header: Button
var _hints_legend: Label
var _hints_reason: Label
var _hints_state: Dictionary = {}
var _hints_text := ""
var _hints_legend_text := ""
var _hints_reason_text := ""
var _hints_a11y_name := ""
var _hints_a11y_description := ""
var _waste_state: Dictionary = {}
var _waste_warning := ""
var _waste_texts: Dictionary = {}
var _crime_state: Dictionary = {}
var _tourism_state: Dictionary = {}
var _city_state: Dictionary = {}
var _utilities_state: Dictionary = {}
var _health_state: Dictionary = {}
var _hints_state_label := ""
var _action_bar: HBoxContainer
var _copy_button: Button
var _export_button: Button
var _status: Label
var _status_text := ""
var _live: Label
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
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0

# --- sort state (session-only presentation) ---------------------------------
var _sort_host: VBoxContainer
var _sort_button: Button
var _sort_mode := SORT_DEFAULT
var _display_keys: Array[String] = []
var _row_units: Dictionary = {}
var _row_headers: Dictionary = {}
var _row_homes: Dictionary = {}
var _key_by_header: Dictionary = {}
var _titles: Dictionary = {}
var _sort_values: Dictionary = {}
var _sort_has_value: Dictionary = {}
var _waste_section: VBoxContainer
var _tourism_section: VBoxContainer
var _hints_section: VBoxContainer
var _hints_group: VBoxContainer


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)

	_title = Label.new()
	_title.name = "DemandTitle"
	_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_title, &"font_color", "text")
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	# Flat sort host sits directly below the title. It stays hidden in Default
	# (the legacy nested row layout is untouched) and only receives the row
	# units while a non-Default presentation order is active.
	_sort_host = VBoxContainer.new()
	_sort_host.name = "DemandSortHost"
	_sort_host.add_theme_constant_override("separation", 0)
	_sort_host.visible = false
	add_child(_sort_host)

	for key in ROW_KEYS:
		var row := VBoxContainer.new()
		row.name = "%sRow" % key.capitalize()
		row.add_theme_constant_override("separation", 0)
		add_child(row)

		var header := Button.new()
		header.name = "%sHeader" % key.capitalize()
		header.focus_mode = Control.FOCUS_ALL
		header.flat = true
		header.alignment = HORIZONTAL_ALIGNMENT_LEFT
		header.mouse_filter = Control.MOUSE_FILTER_IGNORE
		header.custom_minimum_size = Vector2(0.0, 22.0)
		header.clip_text = true
		header.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		header.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		Design.set_color_role(header, &"font_color", "text")
		Design.set_color_role(header, &"font_focus_color", "text")
		Design.set_color_role(header, &"font_hover_color", "text")
		_apply_row_chrome(header)
		header.pressed.connect(_on_row_pressed.bind(key))
		row.add_child(header)

		var detail := Label.new()
		detail.name = "%sDetail" % key.capitalize()
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
		Design.set_color_role(detail, &"font_color", "text_muted")
		detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		detail.focus_mode = Control.FOCUS_NONE
		row.add_child(detail)

		_rows.append(header)
		_details.append(detail)
		_by_key[key] = {"row": row, "header": header, "detail": detail, "button_index": _rows.size() - 1}
		_statuses[key] = STATE_UNAVAILABLE
		_texts[key] = ""
		_a11y_names[key] = ""
		_a11y_descriptions[key] = ""
		_register_row_unit(key, row, header)

	_build_waste_section()
	_build_tourism_section()
	_build_hints_section()
	_build_actions()
	_display_keys = ALL_ROW_KEYS.duplicate()
	_capture_row_homes()
	_refresh_sort_label()


## Remember one sortable row unit (the VBox holding its header and details) and
## the focusable header that represents it in the focus ring.
func _register_row_unit(key: String, unit: Node, header: Button) -> void:
	_row_units[key] = unit
	_row_headers[key] = header
	_key_by_header[header] = key
	_titles[key] = ""
	_sort_values[key] = 0.0
	_sort_has_value[key] = false


## Original parent/index of every row unit, used to restore the exact legacy
## layout when the sort returns to Default.
func _capture_row_homes() -> void:
	_row_homes.clear()
	for key in ALL_ROW_KEYS:
		var unit: Node = _row_units.get(key)
		if unit == null or unit.get_parent() == null:
			continue
		_row_homes[key] = {
			"parent": unit.get_parent(),
			"index": unit.get_index(),
		}


## Focusable Sort / Copy / Export TSV actions sit after the hints section so the
## existing row order and focus indices stay unchanged. They are hidden and
## disabled until the section is visible with modeled demand data.
func _build_actions() -> void:
	_action_bar = HBoxContainer.new()
	_action_bar.name = "DemandActions"
	_action_bar.add_theme_constant_override("separation", 6)
	_action_bar.visible = false
	add_child(_action_bar)

	_sort_button = _make_action_button("Sort: Default", "DemandSort")
	_sort_button.pressed.connect(_on_sort_pressed)
	_action_bar.add_child(_sort_button)

	_copy_button = _make_action_button("Copy", "DemandCopy")
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export TSV", "DemandExport")
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_status = Label.new()
	_status.name = "DemandStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	Design.set_color_role(_status, &"font_color", "text_muted")
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.visible = false
	add_child(_status)

	_live = Label.new()
	_live.name = "DemandLive"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.clip_text = true
	_live.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	visibility_changed.connect(_on_visibility_changed)
	# Data headers/details and numeric hint/status lines stay explicitly LTR
	# while the section mirrors as a unit (docs/16 §11c).
	for label in [_hints_legend, _hints_reason, _status, _live]:
		(label as Control).text_direction = Control.TEXT_DIRECTION_LTR
	for button in _rows:
		button.text_direction = Control.TEXT_DIRECTION_LTR
	for detail in _details:
		detail.text_direction = Control.TEXT_DIRECTION_LTR


func _make_action_button(label: String, node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = label
	button.focus_mode = Control.FOCUS_NONE
	button.disabled = true
	button.visible = false
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.custom_minimum_size = Vector2(112.0, 28.0)
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_refresh_role(
		button, "button_kind", _apply_button_kind.bind(button, Design.BUTTON_SECONDARY)
	)
	_apply_button_kind(button, Design.BUTTON_SECONDARY)
	button.accessibility_name = label
	button.accessibility_description = label
	return button


## The Tourism section is appended after Waste and before the hints row, so
## the original rows and the hints focus index stay stable. One plain row
## reports visitors, overnight beds used versus capacity, and daily spend from
## `tourism_state()`. A closed store with no attractions renders `—`.
func _build_tourism_section() -> void:
	var section := VBoxContainer.new()
	section.name = "TourismSection"
	section.add_theme_constant_override("separation", 0)
	add_child(section)
	_tourism_section = section

	var row := VBoxContainer.new()
	row.name = "TourismRow"
	row.add_theme_constant_override("separation", 0)
	section.add_child(row)

	var header := Button.new()
	header.name = "TourismHeader"
	header.focus_mode = Control.FOCUS_ALL
	header.flat = true
	header.alignment = HORIZONTAL_ALIGNMENT_LEFT
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.custom_minimum_size = Vector2(0.0, 22.0)
	header.clip_text = true
	header.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	header.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(header, &"font_color", "text")
	Design.set_color_role(header, &"font_focus_color", "text")
	Design.set_color_role(header, &"font_hover_color", "text")
	_apply_row_chrome(header)
	header.pressed.connect(_on_row_pressed.bind(ROW_TOURISM))
	row.add_child(header)

	var detail := Label.new()
	detail.name = "TourismDetail"
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(detail, &"font_color", "text_muted")
	detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	detail.focus_mode = Control.FOCUS_NONE
	row.add_child(detail)

	_rows.append(header)
	_by_key[ROW_TOURISM] = {
		"row": row, "header": header, "detail": detail,
		"button_index": _rows.size() - 1,
	}
	_statuses[ROW_TOURISM] = STATE_UNAVAILABLE
	_texts[ROW_TOURISM] = ""
	_a11y_names[ROW_TOURISM] = ""
	_a11y_descriptions[ROW_TOURISM] = ""
	_register_row_unit(ROW_TOURISM, row, header)


## The hints section is appended after the three density rows so their indices,
## the existing focus order, and the demand-panel contract stay unchanged.
func _build_hints_section() -> void:
	var section := VBoxContainer.new()
	section.name = "DemandHintsSection"
	section.add_theme_constant_override("separation", 0)
	add_child(section)
	_hints_section = section

	# One sortable unit keeps the toggle header, legend, and why line together
	# when a non-Default order flattens the rows.
	_hints_group = VBoxContainer.new()
	_hints_group.name = "DemandHintsRow"
	_hints_group.add_theme_constant_override("separation", 0)
	section.add_child(_hints_group)

	_hints_header = Button.new()
	_hints_header.name = "DemandHintsHeader"
	_hints_header.focus_mode = Control.FOCUS_ALL
	_hints_header.flat = true
	_hints_header.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_hints_header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hints_header.custom_minimum_size = Vector2(0.0, 22.0)
	_hints_header.clip_text = true
	_hints_header.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_hints_header.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_hints_header, &"font_color", "text")
	Design.set_color_role(_hints_header, &"font_focus_color", "text")
	Design.set_color_role(_hints_header, &"font_hover_color", "text")
	_apply_row_chrome(_hints_header)
	_hints_header.pressed.connect(_press_hints)
	_hints_group.add_child(_hints_header)
	_rows.append(_hints_header)

	_hints_legend = Label.new()
	_hints_legend.name = "DemandHintsLegend"
	_hints_legend.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hints_legend.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_hints_legend, &"font_color", "text_muted")
	_hints_legend.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hints_legend.focus_mode = Control.FOCUS_NONE
	_hints_group.add_child(_hints_legend)

	_hints_reason = Label.new()
	_hints_reason.name = "DemandHintsReason"
	_hints_reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hints_reason.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_hints_reason, &"font_color", "text")
	_hints_reason.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hints_reason.focus_mode = Control.FOCUS_NONE
	_hints_group.add_child(_hints_reason)
	_register_row_unit(ROW_HINTS, _hints_group, _hints_header)


func _ready() -> void:
	# Paths are only absolute once the section is inside the dashboard tree.
	_wire_focus_ring()
	_wire_action_neighbors()
	_sync_actions()
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)


## Re-resolve every recorded role from the active theme mode (docs/13 §7.1).
## The demand panel is hosted under the HUD CanvasLayer, outside the root
## theme's Control chain, so it replays its roles instead of keeping colours
## captured at build time. Visual only; safe to call again at any time.
func apply_theme() -> void:
	Design.replay_roles(self)


## The Waste section is appended after the hints row so the original rows and
## their focus indices stay unchanged. Three plain rows report landfill fill,
## mean home hygiene, and blocked landfill count from `waste_state()`.
func _build_waste_section() -> void:
	var section := VBoxContainer.new()
	section.name = "WasteSection"
	section.add_theme_constant_override("separation", 0)
	add_child(section)
	_waste_section = section
	for key in WASTE_ROW_KEYS:
		var row := VBoxContainer.new()
		row.name = "%sRow" % str(key).to_pascal_case()
		row.add_theme_constant_override("separation", 0)
		section.add_child(row)

		var header := Button.new()
		header.name = "%sHeader" % str(key).to_pascal_case()
		header.focus_mode = Control.FOCUS_ALL
		header.flat = true
		header.alignment = HORIZONTAL_ALIGNMENT_LEFT
		header.mouse_filter = Control.MOUSE_FILTER_IGNORE
		header.custom_minimum_size = Vector2(0.0, 22.0)
		header.clip_text = true
		header.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		header.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		Design.set_color_role(header, &"font_color", "text")
		Design.set_color_role(header, &"font_focus_color", "text")
		Design.set_color_role(header, &"font_hover_color", "text")
		_apply_row_chrome(header)
		header.pressed.connect(_on_row_pressed.bind(key))
		row.add_child(header)

		var detail := Label.new()
		detail.name = "%sDetail" % str(key).to_pascal_case()
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
		Design.set_color_role(detail, &"font_color", "text_muted")
		detail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		detail.focus_mode = Control.FOCUS_NONE
		row.add_child(detail)

		_rows.append(header)
		_by_key[key] = {
			"row": row, "header": header, "detail": detail,
			"button_index": _rows.size() - 1,
		}
		_statuses[key] = STATE_UNAVAILABLE
		_texts[key] = ""
		_a11y_names[key] = ""
		_a11y_descriptions[key] = ""
		_register_row_unit(key, row, header)


## Feed the live `waste_state()` dictionary. The section only formats it; no
## world, simulation, or save write is reachable from here.
func set_waste_state(state: Dictionary) -> void:
	_waste_state = state.duplicate(true)
	_refresh_waste()
	_sync_actions()
	_resort_if_active()


## Feed the live `crime_state()` dictionary. The row only formats it.
func set_crime_state(state: Dictionary) -> void:
	_crime_state = state.duplicate(true)
	_refresh_safety()
	_sync_actions()
	_resort_if_active()


## Feed the live `tourism_state()` dictionary. The row only formats it.
func set_tourism_state(state: Dictionary) -> void:
	_tourism_state = state.duplicate(true)
	_refresh_tourism()
	_sync_actions()
	_resort_if_active()


## Warning line for the HUD, or `""` when waste is closed or healthy. A full
## landfill takes priority over low hygiene.
func waste_warning_text() -> String:
	return _waste_warning


func waste_warning_a11y() -> String:
	if _waste_warning.is_empty():
		return ""
	return _clip(
		_t("base.ui.demand.waste.a11y.warning", "Waste warning: {warning}", {
			"warning": _waste_warning,
		}),
		A11Y_DESCRIPTION_LIMIT
	)


func waste_button(key: String) -> Button:
	var entry: Dictionary = _by_key.get(key, {})
	if entry.is_empty():
		return null
	return entry["header"] as Button


func configure(i18n) -> void:
	_i18n = i18n
	_title.text = _t("base.ui.demand.title", "Demand & capacity")
	_title.accessibility_name = _t("base.ui.demand.a11y.name", "Demand and capacity")
	if _i18n != null:
		for key in ROW_KEYS:
			var entry: Dictionary = _by_key[key]
			var header: Button = entry["header"]
			header.accessibility_name = _empty_a11y_name(key)
	_refresh_titles()
	_refresh_hints()
	_refresh_waste()
	_refresh_safety()
	_refresh_tourism()
	_sync_actions()
	_wire_action_neighbors()
	if _sort_mode != SORT_DEFAULT:
		_apply_display_order()
	else:
		_refresh_sort_label()


## Feed the overlay state `demand_hints.gd` returns. The section stores a copy
## and only formats it, so nothing here can mutate the world.
func set_hints_state(state: Dictionary) -> void:
	_hints_state = state.duplicate(true)
	_refresh_hints()
	_sync_actions()
	_resort_if_active()


## Rewrite the rows from live bridge dictionaries. Returns the status of each
## row for callers and the smoke. Unknown or zeroed data stays `—`.
func refresh(city: Dictionary, utilities: Dictionary, health := {}, crime := {}, tourism = null) -> Dictionary:
	_city_state = city.duplicate(true)
	_utilities_state = utilities.duplicate(true)
	_health_state = health.duplicate(true) if health is Dictionary else {}
	if tourism is Dictionary:
		_tourism_state = (tourism as Dictionary).duplicate(true)
	if not _has_model() and _sort_mode != SORT_DEFAULT:
		# Session-only sort: a closed/unavailable model returns to Default so a
		# reopened panel never inherits a stale order.
		reset_sort(false)
	_refresh_titles()
	_refresh_housing(city)
	_refresh_jobs(city)
	_refresh_utilities(utilities)
	_refresh_education(city)
	_refresh_health(health)
	_crime_state = crime.duplicate(true) if crime is Dictionary else {}
	_refresh_safety()
	_refresh_hints()
	_refresh_waste()
	_refresh_tourism()
	_sync_actions()
	_wire_action_neighbors()
	_resort_if_active()
	return {
		"ok": true,
		ROW_HOUSING: _statuses[ROW_HOUSING],
		ROW_JOBS: _statuses[ROW_JOBS],
		ROW_UTILITIES: _statuses[ROW_UTILITIES],
		ROW_EDUCATION: _statuses[ROW_EDUCATION],
		ROW_HEALTH: _statuses[ROW_HEALTH],
		ROW_SAFETY: _statuses[ROW_SAFETY],
		ROW_TOURISM: _statuses[ROW_TOURISM],
	}


func row_text(key: String) -> String:
	return str(_texts.get(key, ""))


func row_detail_text(key: String) -> String:
	var entry: Dictionary = _by_key.get(key, {})
	if entry.is_empty():
		return ""
	return str((entry["detail"] as Label).text)


func status_for(key: String) -> String:
	return str(_statuses.get(key, STATE_UNAVAILABLE))


func row_a11y_name(key: String) -> String:
	return str(_a11y_names.get(key, ""))


func row_a11y_description(key: String) -> String:
	return str(_a11y_descriptions.get(key, ""))


func hints_text() -> String:
	return _hints_text


func hints_legend_text() -> String:
	return _hints_legend_text


func hints_reason_text() -> String:
	return _hints_reason_text


func hints_button() -> Button:
	return _hints_header


func hints_a11y_description() -> String:
	return _hints_a11y_description


func rows() -> Array[Button]:
	return _rows.duplicate()


func focus_first() -> bool:
	if _rows.is_empty():
		return false
	_rows[0].grab_focus()
	return has_row_focus()


func focus_last() -> bool:
	if _rows.is_empty():
		return false
	_rows[_rows.size() - 1].grab_focus()
	return has_row_focus()


func has_row_focus() -> bool:
	for row in _rows:
		if row.has_focus():
			return true
	return false


func focused_index() -> int:
	for index in _rows.size():
		if _rows[index].has_focus():
			return index
	return -1


func move_focus(step: int) -> int:
	if _rows.is_empty():
		return -1
	var index := focused_index()
	if index < 0:
		index = 0 if step >= 0 else _rows.size() - 1
	else:
		index = posmod(index + step, _rows.size())
	_rows[index].grab_focus()
	return index


## Handle the pad actions the section owns. Up/Down keep the existing row wrap
## (and the hints row Accept toggle); Left on the first row and Right on the
## last row enter the action bar, where Left/Right switch (or cycle the Sort
## mode while it owns focus), Accept activates, Up returns to the last row, and
## Down returns to the first row.
## The host closes the dashboard on `ui_cancel`, so it stays unhandled here.
func handle_pad(action: String) -> bool:
	if is_layout_rtl():
		if action == "ui_left":
			action = "ui_right"
		elif action == "ui_right":
			action = "ui_left"
	if has_sort_focus():
		match action:
			"ui_left":
				return cycle_sort(-1)
			"ui_right":
				return cycle_sort(1)
			"ui_accept":
				return cycle_sort(1)
			"ui_up":
				return focus_last()
			"ui_down":
				return focus_first()
		return false
	if has_action_focus():
		match action:
			"ui_left":
				_switch_action(-1)
				return true
			"ui_right":
				_switch_action(1)
				return true
			"ui_accept":
				_activate_action()
				return true
			"ui_up":
				return focus_last()
			"ui_down":
				return focus_first()
		return false
	match action:
		"ui_up":
			move_focus(-1)
			return true
		"ui_down":
			move_focus(1)
			return true
		"ui_accept":
			# A is the toggle when the hints row owns focus; on a density row it
			# only reports focus, as before.
			if _hints_header != null and _hints_header.has_focus():
				_press_hints()
			return has_row_focus()
		"ui_left":
			if _actions_enabled() and focused_index() == 0:
				return focus_export()
			return false
		"ui_right":
			if _actions_enabled() and focused_index() == _rows.size() - 1:
				return focus_copy()
			return false
	return false


## Keyboard path for the action bar and Ctrl+C while the section owns focus.
## Enter/Space/A activate the focused action, Left/Right switch the action ring,
## and Left/Right/Enter/Space/A cycle the Sort mode while it owns focus; row
## activation stays on the existing Button/focus path.
func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if not is_visible_in_tree():
		return false
	if is_layout_rtl():
		if code == KEY_LEFT:
			code = KEY_RIGHT
		elif code == KEY_RIGHT:
			code = KEY_LEFT
	if ctrl and not shift and code == KEY_C:
		copy_demand()
		return true
	if has_sort_focus():
		if not shift and not ctrl:
			if code == KEY_LEFT:
				return cycle_sort(-1)
			if code == KEY_RIGHT or code in [
					KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
				return cycle_sort(1)
		return false
	if has_action_focus():
		if not shift and code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
			_activate_action()
			return true
		if not shift and not ctrl and code == KEY_LEFT:
			_switch_action(-1)
			return true
		if not shift and not ctrl and code == KEY_RIGHT:
			_switch_action(1)
			return true
	return false


## Row/keyboard Accept: activate a focused action or reuse the existing row
## behavior (the hints row toggles; other rows only report focus).
func handle_accept() -> bool:
	if has_action_focus():
		_activate_action()
		return true
	if has_row_focus():
		return handle_pad("ui_accept")
	return false


func focus_style_present() -> bool:
	if _rows.is_empty():
		return false
	return _rows[0].has_theme_stylebox_override("focus")


func focus_neighbors_ok() -> bool:
	if _rows.size() < 2:
		return false
	for index in _rows.size():
		var row := _rows[index]
		if row.focus_neighbor_top.is_empty() or row.focus_neighbor_bottom.is_empty():
			return false
	return true


func _on_row_pressed(key: String) -> void:
	var entry: Dictionary = _by_key.get(key, {})
	if entry.is_empty():
		return
	(entry["header"] as Button).grab_focus()


## The only world-facing affordance in this section. The world owns the overlay,
## so the section asks rather than toggles; the next refresh shows the new state.
func _press_hints() -> void:
	_hints_header.grab_focus()
	hints_toggle_requested.emit()


## Format the overlay state. Numbers are the bridge's; a missing or unknown
## state renders as `—` rather than a zero. Nothing here invents a count.
func _refresh_hints() -> void:
	var enabled := bool(_hints_state.get("enabled", false))
	var available := bool(_hints_state.get("ok", false)) and bool(_hints_state.get("available", false))
	if not available:
		_hints_state_label = NOT_AVAILABLE
		_hints_text = _t("base.ui.demand.hints.header", "{title} · {state} · {key}", {
			"title": _t("base.ui.demand.hints.title", "Demand hints"),
			"state": "—",
			"key": _t("base.ui.demand.hints.key", "F"),
		})
		_hints_legend_text = "—"
		_hints_reason_text = "—"
		_hints_a11y_name = _clip(
			_t("base.ui.demand.hints.a11y.name", "Demand hints: {state}", {
				"state": _t("base.ui.demand.hints.unavailable", "not available"),
			}),
			A11Y_NAME_LIMIT
		)
		_hints_a11y_description = _t(
			"base.ui.demand.a11y.row_unavailable",
			"{label}: not available. {unit}",
			{
				"label": _t("base.ui.demand.hints.title", "Demand hints"),
				"unit": _t("base.ui.demand.hints.unit", "Unit: search hints for unmet demand."),
			}
		)
		_titles[ROW_HINTS] = _t("base.ui.demand.hints.title", "Demand hints")
		_statuses[ROW_HINTS] = STATE_UNAVAILABLE
		_set_sort_value(ROW_HINTS, 0.0, false)
		_apply_hints_text()
		return

	var housing_gap := int(_hints_state.get("housing_gap", 0))
	var jobs_gap := int(_hints_state.get("jobs_gap", 0))
	var housing_cells := int(_hints_state.get("housing_cells", 0))
	var jobs_cells := int(_hints_state.get("jobs_cells", 0))
	var largest := str(_hints_state.get("largest", "none"))
	var state_text: String
	if not enabled:
		state_text = _t("base.ui.demand.hints.off", "Off")
	elif housing_cells + jobs_cells <= 0:
		state_text = _t("base.ui.demand.hints.no_spots", "no spots")
	else:
		state_text = _t("base.ui.demand.hints.on", "On")
	_hints_state_label = state_text
	_hints_text = _t("base.ui.demand.hints.header", "{title} · {state} · {key}", {
		"title": _t("base.ui.demand.hints.title", "Demand hints"),
		"state": state_text,
		"key": _t("base.ui.demand.hints.key", "F"),
	})
	_hints_legend_text = _t(
		"base.ui.demand.hints.legend",
		"Large cells: housing demand · Small cells: jobs demand · bright = best spot"
	)
	if largest == "housing":
		var key := "base.ui.demand.hints.reason.housing" if housing_cells > 0 \
			else "base.ui.demand.hints.reason.housing_none"
		var fallback := "Why: housing {gap} short · {cells} spots with free road frontage" \
			if housing_cells > 0 else "Why: housing {gap} short · no free road frontage found"
		_hints_reason_text = _t(key, fallback, {
			"gap": _fmt_int(housing_gap),
			"cells": _fmt_int(housing_cells),
		})
	elif largest == "jobs":
		var key := "base.ui.demand.hints.reason.jobs" if jobs_cells > 0 \
			else "base.ui.demand.hints.reason.jobs_none"
		var fallback := "Why: jobs {gap} short · {cells} spots beside workplaces" \
			if jobs_cells > 0 else "Why: jobs {gap} short · no free land beside workplaces"
		_hints_reason_text = _t(key, fallback, {
			"gap": _fmt_int(jobs_gap),
			"cells": _fmt_int(jobs_cells),
		})
	else:
		_hints_reason_text = _t(
			"base.ui.demand.hints.reason.balanced",
			"Why: no unmet demand · housing {housing_over} spare · jobs {jobs_over} spare",
			{
				"housing_over": _fmt_int(int(_hints_state.get("housing_over", 0))),
				"jobs_over": _fmt_int(int(_hints_state.get("jobs_over", 0))),
			}
		)
	_hints_a11y_name = _clip(
		_t("base.ui.demand.hints.a11y.name", "Demand hints: {state}", {"state": state_text}),
		A11Y_NAME_LIMIT
	)
	_hints_a11y_description = _clip(
		_t("base.ui.demand.hints.a11y.row", "{legend}. {reason}. {unit}", {
			"legend": _hints_legend_text,
			"reason": _hints_reason_text,
			"unit": _t(
				"base.ui.demand.hints.unit",
				"Unit: search hints for unmet demand, not a build count."
			),
		}),
		A11Y_DESCRIPTION_LIMIT
	)
	_titles[ROW_HINTS] = _t("base.ui.demand.hints.title", "Demand hints")
	_statuses[ROW_HINTS] = STATE_ACTIVE
	_set_sort_value(ROW_HINTS, float(housing_gap + jobs_gap), true)
	_apply_hints_text()


func _apply_hints_text() -> void:
	if _hints_header != null:
		_hints_header.text = _hints_text
		_hints_header.accessibility_name = _hints_a11y_name
		_hints_header.accessibility_description = _hints_a11y_description
	if _hints_legend != null:
		_hints_legend.text = _hints_legend_text
	if _hints_reason != null:
		_hints_reason.text = _hints_reason_text


func _wire_focus_ring() -> void:
	for index in _rows.size():
		var previous := _rows[(index - 1 + _rows.size()) % _rows.size()]
		var next := _rows[(index + 1) % _rows.size()]
		_rows[index].focus_neighbor_top = previous.get_path()
		_rows[index].focus_neighbor_bottom = next.get_path()


## Wire the Sort / Copy / Export actions into one horizontal ring and connect
## them to the first/last row edges so the actions join the existing focus ring
## without changing the row Up/Down wrap order. The legacy Copy/Export adjacency
## (Copy right reaches Export, Export left reaches Copy) is preserved.
func _wire_action_neighbors() -> void:
	if _sort_button == null or _copy_button == null or _export_button == null \
			or not is_inside_tree() \
			or not _sort_button.is_inside_tree() \
			or not _copy_button.is_inside_tree() \
			or not _export_button.is_inside_tree():
		return
	var actions: Array = [_sort_button, _copy_button, _export_button]
	for index in actions.size():
		var action: Button = actions[index]
		var previous: Button = actions[
			(index - 1 + actions.size()) % actions.size()]
		var next: Button = actions[(index + 1) % actions.size()]
		action.focus_neighbor_left = (
			next.get_path() if is_layout_rtl() else previous.get_path())
		action.focus_neighbor_right = (
			previous.get_path() if is_layout_rtl() else next.get_path())
	if _rows.is_empty():
		return
	var first_row: Button = _rows[0]
	var last_row: Button = _rows[_rows.size() - 1]
	for action in actions:
		(action as Button).focus_neighbor_top = last_row.get_path()
		(action as Button).focus_neighbor_bottom = first_row.get_path()
	if _actions_enabled():
		if is_layout_rtl():
			first_row.focus_neighbor_right = _export_button.get_path()
			last_row.focus_neighbor_left = _copy_button.get_path()
		else:
			first_row.focus_neighbor_left = _export_button.get_path()
			last_row.focus_neighbor_right = _copy_button.get_path()
	else:
		first_row.focus_neighbor_left = NodePath()
		first_row.focus_neighbor_right = NodePath()
		last_row.focus_neighbor_left = NodePath()
		last_row.focus_neighbor_right = NodePath()


## Shared chrome for the flat row headers: transparent resting row, hover and
## selected tints, and the 2 px focus ring. `flat` rows only draw the focus
## style, which is the state keyboard users see.
func _apply_row_chrome(button: Button) -> void:
	Design.set_style_role(button, &"normal", _row_style_factory.bind(Design.ROW_NORMAL))
	Design.set_style_role(button, &"hover", _row_style_factory.bind(Design.ROW_HOVER))
	Design.set_style_role(button, &"pressed", _row_style_factory.bind(Design.ROW_SELECTED))
	Design.set_style_role(button, &"focus", _row_style_factory.bind(Design.ROW_FOCUS))


## Row-state style factory for role replay.
func _row_style_factory(state: String) -> StyleBox:
	return Design.row_style(state)


## Re-apply one button kind's styleboxes and font colours after a theme switch.
func _apply_button_kind(button: Button, kind: String) -> void:
	if button == null:
		return
	var styles := Design.button_styles(kind)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(kind)
	for item in colors:
		button.add_theme_color_override(item, colors[item])


func _refresh_titles() -> void:
	_refresh_action_texts()
	if _i18n == null:
		return
	_title.text = _t("base.ui.demand.title", "Demand & capacity")
	_title.accessibility_name = _t("base.ui.demand.a11y.name", "Demand and capacity")
	for key in ROW_KEYS:
		var header: Button = _by_key[key]["header"]
		header.accessibility_name = _empty_a11y_name(key)


func _refresh_action_texts() -> void:
	_refresh_sort_label()
	if _copy_button != null:
		_copy_button.text = _t("base.ui.demand.copy", "Copy")
		_copy_button.accessibility_name = _clip(
			_copy_button.text, A11Y_NAME_LIMIT)
		_copy_button.accessibility_description = _clip(_t(
			"base.ui.demand.copy_desc",
			"Copy the full demand and capacity data as TSV."
		), A11Y_DESCRIPTION_LIMIT)
	if _export_button != null:
		_export_button.text = _t("base.ui.demand.export", "Export TSV")
		_export_button.accessibility_name = _clip(
			_export_button.text, A11Y_NAME_LIMIT)
		_export_button.accessibility_description = _clip(_t(
			"base.ui.demand.export_desc",
			"Save the full demand and capacity data as a TSV file."
		), A11Y_DESCRIPTION_LIMIT)
	if _status != null and not _status_text.is_empty():
		_status.accessibility_name = _clip(_status_text, A11Y_NAME_LIMIT)
		_status.accessibility_description = _clip(
			_status_text, A11Y_DESCRIPTION_LIMIT)
	if _live != null:
		_live.accessibility_name = _clip(
			_t("base.ui.demand.a11y.live", "Demand announcements"),
			A11Y_NAME_LIMIT)
		if _last_announcement.is_empty():
			_live.accessibility_description = _clip(
				_t(
					"base.ui.demand.a11y.live_desc",
					"Demand copy and export announcements."
				), A11Y_DESCRIPTION_LIMIT)


func _refresh_housing(city: Dictionary) -> void:
	var demand := int(city.get("population", 0))
	var capacity := int(city.get("housing_capacity", 0))
	var available := bool(city.get("ok", false)) and (demand > 0 or capacity > 0)
	if not available:
		_set_unavailable(ROW_HOUSING, "Housing", "Housing demand")
		return
	var state := _classify(float(demand), float(capacity))
	var gap: String
	if state == STATE_SHORT:
		gap = _t("base.ui.demand.housing.short", "{gap} short", {
			"gap": _fmt_float(float(demand - capacity)),
		})
	elif state == STATE_BALANCED:
		gap = _t("base.ui.demand.housing.none_vacant", "no vacancy")
	else:
		gap = _t("base.ui.demand.housing.vacant", "{gap} vacant", {
			"gap": _fmt_float(float(capacity - demand)),
		})
	var detail := _t(
		"base.ui.demand.housing.line",
		"{demand} residents / {capacity} homes · {gap}",
		{
			"demand": _fmt_int(demand),
			"capacity": _fmt_int(capacity),
			"gap": gap,
		}
	)
	_set_row(
		ROW_HOUSING,
		_t("base.ui.demand.row.housing", "Housing"),
		state,
		detail,
		_t("base.ui.demand.unit.housing", "Unit: residents needing a home versus completed housing slots.")
	)
	_set_sort_value(ROW_HOUSING, float(demand), true)


func _refresh_jobs(city: Dictionary) -> void:
	var filled := int(city.get("employed", 0))
	var capacity := int(city.get("jobs", 0))
	var unemployed := int(city.get("unemployed", 0))
	var workers := filled + unemployed
	var available := bool(city.get("ok", false)) and (capacity > 0 or workers > 0)
	if not available:
		_set_unavailable(ROW_JOBS, "Jobs", "Jobs demand")
		return
	var state := _classify(float(workers), float(capacity))
	var vacant := maxi(capacity - filled, 0)
	var detail := _t(
		"base.ui.demand.jobs.line",
		"{filled} filled / {capacity} jobs · {vacant} vacant · {unemployed} unemployed",
		{
			"filled": _fmt_int(filled),
			"capacity": _fmt_int(capacity),
			"vacant": _fmt_int(vacant),
			"unemployed": _fmt_int(unemployed),
		}
	)
	_set_row(
		ROW_JOBS,
		_t("base.ui.demand.row.jobs", "Jobs"),
		state,
		detail,
		_t("base.ui.demand.unit.jobs", "Unit: workers seeking work versus completed job slots.")
	)
	_set_sort_value(ROW_JOBS, float(workers), true)


func _refresh_utilities(utilities: Dictionary) -> void:
	var open := bool(utilities.get("ok", false)) and bool(utilities.get("open", false))
	var kinds: Array[String] = []
	if open and (_float(utilities, "water_demand") > 0.0 or _float(utilities, "water_capacity") > 0.0):
		kinds.append("water")
	if open and (_float(utilities, "power_demand") > 0.0 or _float(utilities, "power_capacity") > 0.0):
		kinds.append("power")
	if kinds.is_empty():
		_set_unavailable(ROW_UTILITIES, "Utilities", "Utility capacity")
		return
	var states: Array[String] = []
	var segments: Array[String] = []
	var total_demand := 0.0
	for kind in kinds:
		var demand := _float(utilities, "%s_demand" % kind)
		total_demand += demand
		var capacity := _float(utilities, "%s_capacity" % kind)
		var served := _float(utilities, "%s_served" % kind)
		var state := _classify_service(demand, capacity, served)
		states.append(state)
		var headroom := capacity - demand
		var headroom_text: String
		if headroom >= -EPSILON:
			headroom_text = _t("base.ui.demand.headroom.spare", "{value} headroom", {
				"value": _fmt_float(maxf(headroom, 0.0)),
			})
		else:
			headroom_text = _t("base.ui.demand.headroom.short", "{value} short", {
				"value": _fmt_float(-headroom),
			})
		var served_pct := 100.0
		if demand > EPSILON:
			served_pct = clampf(served / demand, 0.0, 1.0) * 100.0
		segments.append(_t(
			"base.ui.demand.utilities.%s" % kind,
			"%s {demand} / {capacity} · {headroom} · {served}%% served" % kind.capitalize(),
			{
				"demand": _fmt_float(demand),
				"capacity": _fmt_float(capacity),
				"headroom": headroom_text,
				"served": _fmt_float(served_pct),
			}
		))
	var state := _combine_states(states)
	var detail := _t(
		"base.ui.demand.utilities.line",
		"{segments}",
		{"segments": " · ".join(segments)}
	)
	_set_row(
		ROW_UTILITIES,
		_t("base.ui.demand.row.utilities", "Utilities"),
		state,
		detail,
		_t(
			"base.ui.demand.unit.utilities",
			"Unit: demand units versus installed site capacity; headroom is capacity minus demand."
		)
	)
	_set_sort_value(ROW_UTILITIES, total_demand, true)


func _refresh_education(city: Dictionary) -> void:
	var students := _float(city, "school_covered")
	var seats := _float(city, "school_capacity")
	var qualified := _float(city, "qualified_share")
	var available := bool(city.get("ok", false)) and seats > 0.0
	if not available:
		_set_unavailable(ROW_EDUCATION, "Education", "Education coverage")
		return
	var state := _classify(students, seats)
	var detail := _t(
		"base.ui.demand.education.line",
		"{students} students / {capacity} seats · {qualified}% qualified",
		{
			"students": _fmt_float(students),
			"capacity": _fmt_float(seats),
			"qualified": _fmt_float(clampf(qualified, 0.0, 1.0) * 100.0),
		}
	)
	_set_row(
		ROW_EDUCATION,
		_t("base.ui.demand.row.education", "Education"),
		state,
		detail,
		_t(
			"base.ui.demand.unit.education",
			"Unit: students taught versus school seats; qualified is the workforce share."
		)
	)
	_set_sort_value(ROW_EDUCATION, students, true)

func _refresh_health(health: Dictionary) -> void:
	var open := bool(health.get("ok", false)) and bool(health.get("open", false))
	if not open:
		_set_unavailable(ROW_HEALTH, "Health", "Health and sickness")
		return
	var sick := _float(health, "sick")
	var sick_share := _float(health, "sick_share")
	var health_value := _float(health, "health")
	var absent := int(health.get("absent_workers", 0))
	var state := STATE_HEALTHY
	if sick_share > HEALTH_AT_RISK_SHARE:
		state = STATE_AT_RISK
	elif sick_share > 0.0 or absent > 0 or health_value < 1.0:
		state = STATE_STABLE
	var detail := _t(
		"base.ui.demand.health.line",
		"{sick} sick · {sick_pct}% ill · {health_pct}% health · {absent} absent",
		{
			"sick": _fmt_float(sick),
			"sick_pct": _fmt_float(sick_share * 100.0),
			"health_pct": _fmt_float(health_value * 100.0),
			"absent": _fmt_int(absent),
		}
	)
	_set_row(
		ROW_HEALTH,
		_t("base.ui.demand.row.health", "Health"),
		state,
		detail,
		_t(
			"base.ui.demand.unit.health",
			"Unit: sick residents, illness share, health stat, and absent workers."
		)
	)
	_set_sort_value(ROW_HEALTH, sick, true)

func _refresh_safety() -> void:
	var open := bool(_crime_state.get("ok", false)) and bool(_crime_state.get("open", false))
	if not open:
		_set_unavailable(ROW_SAFETY, "Safety", "Crime and police coverage")
		return
	var rate := clampf(_float(_crime_state, "rate"), 0.0, 1.0)
	var safety := clampf(_float(_crime_state, "safety"), 0.0, 1.0)
	var tax := clampf(_float(_crime_state, "tax_penalty"), 0.0, 1.0)
	var state := STATE_SAFE
	if rate >= CRIME_AT_RISK_RATE:
		state = STATE_AT_RISK
	elif rate >= CRIME_WATCH_RATE:
		state = STATE_WATCH
	var detail := _t(
		"base.ui.demand.safety.line",
		"{crime}% crime · {safety}% safety · {tax}% tax",
		{
			"crime": _fmt_float(rate * 100.0),
			"safety": _fmt_float(safety * 100.0),
			"tax": _fmt_float(tax * 100.0),
		}
	)
	_set_row(
		ROW_SAFETY,
		_t("base.ui.demand.row.safety", "Safety"),
		state,
		detail,
		_t(
			"base.ui.demand.unit.safety",
			"Unit: crime rate, safety stat, and tax-income multiplier under police coverage."
		)
	)
	_set_sort_value(ROW_SAFETY, rate, true)

func _waste_title(key: String) -> String:
	if key == ROW_WASTE_HYGIENE:
		return _t("base.ui.demand.row.waste_hygiene", "Hygiene")
	if key == ROW_WASTE_BLOCKED:
		return _t("base.ui.demand.row.waste_blocked", "Blocked sites")
	return _t("base.ui.demand.row.waste_fill", "Waste")


func _waste_a11y(key: String) -> String:
	if key == ROW_WASTE_HYGIENE:
		return _t("base.ui.demand.a11y.waste_hygiene", "Home hygiene")
	if key == ROW_WASTE_BLOCKED:
		return _t("base.ui.demand.a11y.waste_blocked", "Blocked waste sites")
	return _t("base.ui.demand.a11y.waste_fill", "Waste collection")


## Format the closed/open waste summary. A closed store renders `—` in every
## waste row, never a fabricated zero; a closed city raises no warning.
func _refresh_waste() -> void:
	_waste_warning = ""
	var open := bool(_waste_state.get("ok", false)) and bool(_waste_state.get("open", false))
	if not open:
		for key in WASTE_ROW_KEYS:
			_set_unavailable(key, _waste_title(key), _waste_a11y(key))
		return

	var percent := clampf(_float(_waste_state, "landfill_fill_percent"), 0.0, 100.0)
	var fill := _float(_waste_state, "landfill_fill")
	var capacity := _float(_waste_state, "landfill_capacity")
	var landfills := int(_waste_state.get("landfill_sites", 0))
	var recycling := int(_waste_state.get("recycling_sites", 0))
	var blocked := int(_waste_state.get("blocked_sites", 0))
	var hygiene := clampf(_float(_waste_state, "hygiene_average"), 0.0, 1.0)
	var homes := int(_waste_state.get("homes", 0))
	var low := int(_waste_state.get("low_hygiene_homes", 0))
	var sites := int(_waste_state.get("site_count", landfills + recycling))

	var fill_state := STATE_FILLING
	if blocked > 0 or percent >= 99.5:
		fill_state = STATE_FULL
	elif fill <= 0.0:
		fill_state = STATE_CLEAR
	_set_row(
		ROW_WASTE_FILL,
		_waste_title(ROW_WASTE_FILL),
		fill_state,
		_t(
			"base.ui.demand.waste.fill_line",
			"{percent}% full · {fill} / {capacity} units · {landfills} landfill · {recycling} recycling",
			{
				"percent": _fmt_float(percent),
				"fill": _fmt_float(fill),
				"capacity": _fmt_float(capacity),
				"landfills": _fmt_int(landfills),
				"recycling": _fmt_int(recycling),
			}
		),
		_t(
			"base.ui.demand.unit.waste_fill",
			"Unit: landfill fill percentage and stored waste versus capacity."
		)
	)
	_set_sort_value(ROW_WASTE_FILL, percent, true)

	var hygiene_state := STATE_CLEAN
	if hygiene < LOW_HYGIENE:
		hygiene_state = STATE_LOW
	elif hygiene < 0.8:
		hygiene_state = STATE_FAIR
	_set_row(
		ROW_WASTE_HYGIENE,
		_waste_title(ROW_WASTE_HYGIENE),
		hygiene_state,
		_t(
			"base.ui.demand.waste.hygiene_line",
			"{percent}% average · {low} homes below 50% · {homes} homes",
			{
				"percent": _fmt_float(hygiene * 100.0),
				"low": _fmt_int(low),
				"homes": _fmt_int(homes),
			}
		),
		_t(
			"base.ui.demand.unit.waste_hygiene",
			"Unit: mean home hygiene; below 50% is low."
		)
	)
	_set_sort_value(ROW_WASTE_HYGIENE, hygiene * 100.0, true)

	var blocked_state := STATE_BLOCKED if blocked > 0 else STATE_CLEAR
	_set_row(
		ROW_WASTE_BLOCKED,
		_waste_title(ROW_WASTE_BLOCKED),
		blocked_state,
		_t(
			"base.ui.demand.waste.blocked_line",
			"{blocked} full · {sites} sites",
			{"blocked": _fmt_int(blocked), "sites": _fmt_int(sites)}
		),
		_t(
			"base.ui.demand.unit.waste_blocked",
			"Unit: landfills with no room left."
		)
	)
	_set_sort_value(ROW_WASTE_BLOCKED, float(blocked), true)

	if blocked > 0:
		_waste_warning = _t(
			"base.ui.demand.waste.warning.fill",
			"Landfill full: {sites} site cannot accept more waste.",
			{"sites": _fmt_int(blocked)}
		)
	elif homes > 0 and hygiene < LOW_HYGIENE:
		_waste_warning = _t(
			"base.ui.demand.waste.warning.hygiene",
			"Low hygiene: {homes} homes below 50%.",
			{"homes": _fmt_int(maxi(low, 1))}
		)


## Format the tourism projection. A closed store with no attractions renders
## `—`; a city with completed attractions shows visitors, overnight beds used
## versus capacity, and the daily spend, never a fabricated zero.
func _refresh_tourism() -> void:
	var open := bool(_tourism_state.get("ok", false)) \
		and (bool(_tourism_state.get("open", false)) \
			or int(_tourism_state.get("attractions", 0)) > 0)
	if not open:
		_set_unavailable(ROW_TOURISM, "Tourism", "Tourism")
		return
	var visitors := _float(_tourism_state, "visitors")
	var overnight := _float(_tourism_state, "overnight")
	var capacity := _float(_tourism_state, "capacity")
	var spend := _float(_tourism_state, "spend_per_day")
	var state := STATE_ACTIVE
	var detail := _t(
		"base.ui.demand.tourism.line",
		"{visitors} visitors/day · {overnight} / {capacity} beds · {spend}/day",
		{
			"visitors": _fmt_float(visitors),
			"overnight": _fmt_float(overnight),
			"capacity": _fmt_float(capacity),
			"spend": _fmt_float(spend),
		}
	)
	_set_row(
		ROW_TOURISM,
		_t("base.ui.demand.row.tourism", "Tourism"),
		state,
		detail,
		_t(
			"base.ui.demand.unit.tourism",
			"Unit: visitors, overnight beds used versus capacity, and daily spend."
		)
	)
	_set_sort_value(ROW_TOURISM, visitors, true)


func _set_row(key: String, title: String, state: String, detail: String, unit: String) -> void:
	var entry: Dictionary = _by_key[key]
	var header: Button = entry["header"]
	var status := _status_label(state)
	var header_text := "%s · %s · %s" % [title, status, _unit_short(key)]
	header.text = header_text
	(entry["detail"] as Label).text = detail
	_statuses[key] = state
	_texts[key] = header_text
	_titles[key] = title
	var a11y_label := _a11y_label(key, title)
	var name := _t(
		"base.ui.demand.a11y.row_name",
		"{label}: {status}",
		{"label": a11y_label, "status": status}
	)
	var description := _t(
		"base.ui.demand.a11y.row",
		"{label}: {status}. {detail}. {unit}",
		{"label": a11y_label, "status": status, "detail": detail, "unit": unit}
	)
	_a11y_names[key] = _clip(name, A11Y_NAME_LIMIT)
	_a11y_descriptions[key] = _clip(description, A11Y_DESCRIPTION_LIMIT)
	header.accessibility_name = _a11y_names[key]
	header.accessibility_description = _a11y_descriptions[key]


func _set_unavailable(key: String, fallback_title: String, fallback_label: String) -> void:
	var entry: Dictionary = _by_key[key]
	var header: Button = entry["header"]
	var title := _t("base.ui.demand.row.%s" % key, fallback_title)
	var dash := "—"
	header.text = "%s · %s · %s" % [title, dash, _unit_short(key)]
	(entry["detail"] as Label).text = dash
	_statuses[key] = STATE_UNAVAILABLE
	_texts[key] = header.text
	_titles[key] = title
	_set_sort_value(key, 0.0, false)
	var label := _t("base.ui.demand.a11y.%s" % key, fallback_label)
	var name := _t(
		"base.ui.demand.a11y.row_name",
		"{label}: {status}",
		{"label": label, "status": dash}
	)
	var description := _t(
		"base.ui.demand.a11y.row_unavailable",
		"{label}: not available. {unit}",
		{
			"label": label,
			"unit": _t(
				"base.ui.demand.unit.%s" % ("utilities" if key == ROW_UTILITIES else key),
				""
			),
		}
	)
	_a11y_names[key] = _clip(name, A11Y_NAME_LIMIT)
	_a11y_descriptions[key] = _clip(description, A11Y_DESCRIPTION_LIMIT)
	header.accessibility_name = _a11y_names[key]
	header.accessibility_description = _a11y_descriptions[key]


func _empty_a11y_name(key: String) -> String:
	var fallback := "Housing demand"
	if key == ROW_JOBS:
		fallback = "Jobs demand"
	elif key == ROW_UTILITIES:
		fallback = "Utility capacity"
	elif key == ROW_EDUCATION:
		fallback = "Education coverage"
	elif key in WASTE_ROW_KEYS:
		fallback = _waste_a11y(key)
	elif key == ROW_HEALTH:
		fallback = "Health and sickness"
	elif key == ROW_SAFETY:
		fallback = "Crime and police coverage"
	elif key == ROW_TOURISM:
		fallback = "Tourism"
	return _t("base.ui.demand.a11y.%s" % key, fallback)


func _a11y_label(key: String, fallback: String) -> String:
	return _t("base.ui.demand.a11y.%s" % key, fallback)


func _unit_short(key: String) -> String:
	var fallback := "demand vs capacity"
	if key == ROW_HOUSING:
		fallback = "residents vs homes"
	elif key == ROW_JOBS:
		fallback = "workers vs jobs"
	elif key == ROW_EDUCATION:
		fallback = "students vs seats"
	elif key == ROW_WASTE_FILL:
		fallback = "fill %"
	elif key == ROW_WASTE_HYGIENE:
		fallback = "hygiene"
	elif key == ROW_WASTE_BLOCKED:
		fallback = "blocked sites"
	elif key == ROW_HEALTH:
		fallback = "sick share vs health"
	elif key == ROW_SAFETY:
		fallback = "crime vs coverage"
	elif key == ROW_TOURISM:
		fallback = "visitors/beds/spend"
	return _t("base.ui.demand.unit_short.%s" % key, fallback)


func _status_label(state: String) -> String:
	match state:
		STATE_SHORT:
			return _t("base.ui.demand.status.short", "Short")
		STATE_BALANCED:
			return _t("base.ui.demand.status.balanced", "Balanced")
		STATE_OVER:
			return _t("base.ui.demand.status.over", "Over capacity")
		STATE_FULL:
			return _t("base.ui.demand.status.full", "Full")
		STATE_FILLING:
			return _t("base.ui.demand.status.filling", "Filling")
		STATE_CLEAR:
			return _t("base.ui.demand.status.clear", "Clear")
		STATE_LOW:
			return _t("base.ui.demand.status.low", "Low")
		STATE_FAIR:
			return _t("base.ui.demand.status.fair", "Fair")
		STATE_CLEAN:
			return _t("base.ui.demand.status.clean", "Clean")
		STATE_BLOCKED:
			return _t("base.ui.demand.status.blocked", "Blocked")
		STATE_HEALTHY:
			return _t("base.ui.demand.health.status.healthy", "Healthy")
		STATE_STABLE:
			return _t("base.ui.demand.health.status.stable", "Stable")
		STATE_AT_RISK:
			return _t("base.ui.demand.health.status.at_risk", "At risk")
		STATE_SAFE:
			return _t("base.ui.demand.safety.status.safe", "Safe")
		STATE_WATCH:
			return _t("base.ui.demand.safety.status.watch", "Watch")
		STATE_ACTIVE:
			return _t("base.ui.demand.status.active", "Active")
	return "—"


func _classify(demand: float, capacity: float) -> String:
	if demand > capacity + EPSILON:
		return STATE_SHORT
	if absf(demand - capacity) <= EPSILON:
		return STATE_BALANCED
	return STATE_OVER


func _classify_service(demand: float, capacity: float, served: float) -> String:
	if demand > EPSILON and served + EPSILON < demand:
		return STATE_SHORT
	return _classify(demand, capacity)


func _combine_states(states: Array[String]) -> String:
	if states.has(STATE_SHORT):
		return STATE_SHORT
	if states.has(STATE_BALANCED):
		return STATE_BALANCED
	if states.has(STATE_OVER):
		return STATE_OVER
	return STATE_UNAVAILABLE


func _float(source: Dictionary, key: String) -> float:
	var value = source.get(key, 0.0)
	if value is float:
		return value if is_finite(value) else 0.0
	if value is int:
		return float(value)
	if value is String and value.is_valid_float():
		return float(value)
	return 0.0


func _fmt_int(value: int) -> String:
	if _i18n != null:
		return _i18n.format_int(value)
	return str(value)


func _fmt_float(value: float) -> String:
	if not is_finite(value):
		return "—"
	if absf(value - roundf(value)) <= 0.0005:
		return _fmt_int(int(roundf(value)))
	if _i18n != null:
		return _i18n.format_float(value, 1)
	return "%.1f" % value


func _t(key: String, fallback: String, params := {}) -> String:
	if _i18n != null:
		return _i18n.t(key, params)
	if params.is_empty():
		return fallback
	var text := fallback
	for name in params:
		text = text.replace("{%s}" % name, str(params[name]))
	return text


func _clip(text: String, limit: int) -> String:
	var clipped := text.strip_edges()
	if clipped.length() > limit:
		clipped = clipped.substr(0, limit)
	return clipped


# --- copy / export / actions ------------------------------------------------

func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func actions_visible() -> bool:
	return _actions_enabled() and _action_bar != null and _action_bar.visible \
		and _sort_button != null and _sort_button.visible \
		and _copy_button != null and _copy_button.visible \
		and _export_button != null and _export_button.visible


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


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func live_region() -> Label:
	return _live


func live_text() -> String:
	return _live.text if _live != null else ""


func has_action_focus() -> bool:
	if _sort_button != null and _sort_button.has_focus():
		return true
	if _copy_button != null and _copy_button.has_focus():
		return true
	return _export_button != null and _export_button.has_focus()


func has_control_focus() -> bool:
	return has_row_focus() or has_action_focus()


func focused_action() -> String:
	if _sort_button != null and _sort_button.has_focus():
		return "sort"
	if _copy_button != null and _copy_button.has_focus():
		return "copy"
	if _export_button != null and _export_button.has_focus():
		return "export"
	return ""


func focus_sort() -> bool:
	if _sort_button == null or not _sort_button.is_visible_in_tree() \
			or _sort_button.disabled \
			or _sort_button.focus_mode == Control.FOCUS_NONE:
		return false
	_sort_button.grab_focus()
	return _sort_button.has_focus()


func focus_copy() -> bool:
	if _copy_button == null or not _copy_button.is_visible_in_tree() \
			or _copy_button.disabled \
			or _copy_button.focus_mode == Control.FOCUS_NONE:
		return false
	_copy_button.grab_focus()
	return _copy_button.has_focus()


func focus_export() -> bool:
	if _export_button == null or not _export_button.is_visible_in_tree() \
			or _export_button.disabled \
			or _export_button.focus_mode == Control.FOCUS_NONE:
		return false
	_export_button.grab_focus()
	return _export_button.has_focus()


func action_focus_neighbors_ok() -> bool:
	if _sort_button == null or _copy_button == null or _export_button == null:
		return false
	for button in [_sort_button, _copy_button, _export_button]:
		if not button.has_theme_stylebox_override("focus"):
			return false
		if button.focus_mode != Control.FOCUS_ALL:
			return false
		if button.focus_neighbor_left.is_empty() \
				or button.focus_neighbor_right.is_empty() \
				or button.focus_neighbor_top.is_empty() \
				or button.focus_neighbor_bottom.is_empty():
			return false
	return true


func accessibility_snapshot() -> Dictionary:
	return {
		"sort": str(_sort_button.accessibility_name) if _sort_button != null else "",
		"sort_desc": str(_sort_button.accessibility_description) \
			if _sort_button != null else "",
		"sort_text": _sort_button.text if _sort_button != null else "",
		"sort_mode": _sort_mode,
		"copy": str(_copy_button.accessibility_name) if _copy_button != null else "",
		"copy_desc": str(_copy_button.accessibility_description) \
			if _copy_button != null else "",
		"export": str(_export_button.accessibility_name) \
			if _export_button != null else "",
		"export_desc": str(_export_button.accessibility_description) \
			if _export_button != null else "",
		"status": str(_status.accessibility_name) if _status != null else "",
		"live": {
			"name": str(_live.accessibility_name) if _live != null else "",
			"description": str(_live.accessibility_description) \
				if _live != null else "",
			"text": _live.text if _live != null else "",
			"level": int(_live.accessibility_live) if _live != null else 0,
		},
		"actions_visible": actions_visible(),
		"copy_enabled": _copy_button != null and not _copy_button.disabled,
		"export_enabled": _export_button != null and not _export_button.disabled,
	}


func _has_any_key(source: Dictionary, keys: Array) -> bool:
	for key in keys:
		if source.has(key):
			return true
	return false


func _has_model() -> bool:
	if bool(_city_state.get("ok", false)) and _has_any_key(_city_state, [
		"population", "housing_capacity", "jobs", "employed", "unemployed",
		"school_covered", "school_capacity", "qualified_share",
	]):
		return true
	if bool(_utilities_state.get("ok", false)) \
			and bool(_utilities_state.get("open", false)) \
			and _has_any_key(_utilities_state, [
				"water_demand", "water_capacity", "power_demand", "power_capacity",
			]):
		return true
	if bool(_hints_state.get("ok", false)) \
			and bool(_hints_state.get("available", false)):
		return true
	if bool(_waste_state.get("ok", false)) \
			and bool(_waste_state.get("open", false)):
		return true
	if bool(_tourism_state.get("ok", false)) \
			and (bool(_tourism_state.get("open", false)) \
				or int(_tourism_state.get("attractions", 0)) > 0):
		return true
	if bool(_health_state.get("ok", false)) \
			and bool(_health_state.get("open", false)):
		return true
	if bool(_crime_state.get("ok", false)) \
			and bool(_crime_state.get("open", false)):
		return true
	return false


func _explicit_unavailable() -> bool:
	for source in [
		_city_state, _utilities_state, _health_state, _crime_state,
		_waste_state, _tourism_state, _hints_state,
	]:
		if source is Dictionary and source.has("ok") \
				and not bool(source.get("ok", false)):
			return true
	return false


func _actions_enabled() -> bool:
	return _has_model() and is_inside_tree() and is_visible_in_tree()


func _missing_status() -> String:
	if not is_inside_tree() or not is_visible_in_tree():
		return "closed"
	if not _has_model():
		return "unavailable" if _explicit_unavailable() else "empty"
	return ""


func _missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	if status == "empty":
		return _t(
			"base.ui.demand.copy_empty" if is_copy
			else "base.ui.demand.export_empty",
			"No demand data to copy." if is_copy
			else "No demand data to export."
		)
	if status == "closed":
		return _t(
			"base.ui.demand.copy_closed" if is_copy
			else "base.ui.demand.export_closed",
			"Demand panel closed; nothing to copy." if is_copy
			else "Demand panel closed; nothing to export."
		)
	return _t(
		"base.ui.demand.copy_unavailable" if is_copy
		else "base.ui.demand.export_unavailable",
		"Demand data unavailable; nothing to copy." if is_copy
		else "Demand data unavailable; nothing to export."
	)


func _sync_actions() -> void:
	var enabled := _actions_enabled()
	if _action_bar != null:
		_action_bar.visible = enabled
	if _sort_button != null:
		_sort_button.visible = enabled
		_sort_button.disabled = not enabled
		_sort_button.focus_mode = (
			Control.FOCUS_ALL if enabled else Control.FOCUS_NONE)
	if _copy_button != null:
		_copy_button.visible = enabled
		_copy_button.disabled = not enabled
		_copy_button.focus_mode = (
			Control.FOCUS_ALL if enabled else Control.FOCUS_NONE)
	if _export_button != null:
		_export_button.visible = enabled
		_export_button.disabled = not enabled
		_export_button.focus_mode = (
			Control.FOCUS_ALL if enabled else Control.FOCUS_NONE)
	if not enabled and has_action_focus():
		_release_action_focus()
	_wire_action_neighbors()


func _on_visibility_changed() -> void:
	if not is_inside_tree():
		return
	if not is_visible_in_tree():
		reset_sort(false)
	_sync_actions()


func _release_action_focus() -> void:
	if _sort_button != null and _sort_button.has_focus():
		_sort_button.release_focus()
	if _copy_button != null and _copy_button.has_focus():
		_copy_button.release_focus()
	if _export_button != null and _export_button.has_focus():
		_export_button.release_focus()


func _switch_action(step: int) -> void:
	var actions: Array = [_sort_button, _copy_button, _export_button]
	var index := 0
	for i in actions.size():
		if actions[i] != null and (actions[i] as Button).has_focus():
			index = i
			break
	var next := posmod(index + step, actions.size())
	if actions[next] != null:
		(actions[next] as Button).grab_focus()


func _activate_action() -> void:
	if _sort_button != null and _sort_button.has_focus():
		cycle_sort(1)
	elif _copy_button != null and _copy_button.has_focus():
		copy_demand()
	elif _export_button != null and _export_button.has_focus():
		export_demand()


func _on_copy_pressed() -> void:
	if not is_visible_in_tree():
		return
	copy_demand()


func _on_export_pressed() -> void:
	if not is_visible_in_tree():
		return
	export_demand()


# --- sort ------------------------------------------------------------------

## Deterministic presentation-only sort modes; Default is the legacy order.
func sort_modes() -> Array:
	return SORT_ORDER.duplicate()


func sort_mode() -> String:
	return _sort_mode


func sort_button() -> Button:
	return _sort_button


func sort_text() -> String:
	return _sort_button.text if _sort_button != null else ""


func sort_a11y_name() -> String:
	return str(_sort_button.accessibility_name) if _sort_button != null else ""


func sort_a11y_description() -> String:
	return str(_sort_button.accessibility_description) \
		if _sort_button != null else ""


func has_sort_focus() -> bool:
	return _sort_button != null and _sort_button.visible \
		and _sort_button.has_focus()


## True while sorting can change something: modeled data and a visible panel.
func sort_available() -> bool:
	return _sort_button != null and not _sort_button.disabled \
		and _sort_button.focus_mode == Control.FOCUS_ALL \
		and _actions_enabled()


## Row keys in current display order (Default is the canonical build order).
func display_order() -> Array[String]:
	return _display_keys.duplicate()


## Canonical row key at one display index, or `""` when out of range.
func row_key(index: int) -> String:
	if index < 0 or index >= _display_keys.size():
		return ""
	return _display_keys[index]


## Cycle the session-only display sort (Default -> Name -> Status -> Value).
func cycle_sort(step: int = 1, announce_change: bool = true) -> bool:
	if not sort_available():
		return false
	var current := maxi(0, SORT_ORDER.find(_sort_mode))
	var next := str(SORT_ORDER[posmod(current + step, SORT_ORDER.size())])
	return select_sort(next, announce_change)


## Select a known deterministic sort mode directly. Unknown codes are refused;
## reselecting the active mode is a no-op that returns false.
func select_sort(mode: String, announce_change: bool = true) -> bool:
	var normalized := mode.strip_edges()
	if normalized.is_empty():
		normalized = SORT_DEFAULT
	if not SORT_ORDER.has(normalized) or not sort_available() \
			or normalized == _sort_mode:
		return false
	_sort_mode = normalized
	_apply_display_order()
	if announce_change:
		_announce(_sort_announcement(), "sort")
	return true


func set_sort_mode(mode: String, announce_change: bool = true) -> bool:
	return select_sort(mode, announce_change)


## Restore Default (the exact legacy layout and export bytes).
func reset_sort(announce_change: bool = false) -> void:
	if _sort_mode == SORT_DEFAULT:
		_refresh_sort_label()
		return
	_sort_mode = SORT_DEFAULT
	_apply_display_order()
	if announce_change and _has_model() and is_visible_in_tree():
		_announce(_sort_announcement(), "sort")


func _on_sort_pressed() -> void:
	if _sort_button != null and not _sort_button.has_focus() and is_inside_tree():
		_sort_button.grab_focus()
	cycle_sort(1)


func _sort_mode_text(mode: String) -> String:
	return _t(
		str(SORT_KEYS.get(mode, "base.ui.demand.sort.default")),
		str(SORT_FALLBACKS.get(mode, "Default"))
	)


func _refresh_sort_label() -> void:
	if _sort_button == null:
		return
	var mode_text := _sort_mode_text(_sort_mode)
	_sort_button.text = _clip(_t(
		"base.ui.demand.sort.label", "Sort: {mode}", {"mode": mode_text}
	), A11Y_NAME_LIMIT)
	_sort_button.tooltip_text = _sort_button.text
	_sort_button.accessibility_name = _clip(_t(
		"base.ui.demand.sort.a11y_name", "Sort demand rows: {mode}",
		{"mode": mode_text}
	), A11Y_NAME_LIMIT)
	_sort_button.accessibility_description = _clip(_t(
		"base.ui.demand.sort.desc",
		"Press Enter, Space, A, Left, or Right to change the demand sort order."
	), A11Y_DESCRIPTION_LIMIT)


func _sort_announcement() -> String:
	return _t(
		"base.ui.demand.sort.announce", "Sorted by {mode}. {count} rows.",
		{
			"mode": _sort_mode_text(_sort_mode),
			"count": _fmt_int(_display_keys.size()),
		}
	)


## Apply the active mode: Default restores every row to its original parent and
## index; other modes flatten the row units into the sort host in the computed
## order. Focus follows the same row key across the reorder.
func _apply_display_order() -> void:
	var focused_key := _focused_row_key()
	_display_keys = _sorted_keys()
	if _sort_mode == SORT_DEFAULT:
		_restore_row_homes()
		if _sort_host != null:
			_sort_host.visible = false
	else:
		_flatten_rows()
		for index in _display_keys.size():
			var unit: Node = _row_units.get(_display_keys[index])
			if unit != null:
				_sort_host.move_child(unit, index)
		_sort_host.visible = true
	_sync_rows_array()
	_wire_focus_ring()
	_wire_action_neighbors()
	_refresh_sort_label()
	_restore_row_focus(focused_key)


func _sorted_keys() -> Array[String]:
	var keys: Array[String] = ALL_ROW_KEYS.duplicate()
	if _sort_mode == SORT_DEFAULT:
		return keys
	keys.sort_custom(_sort_key_before)
	return keys


func _sort_key_before(left: String, right: String) -> bool:
	var compared := _compare_sort_keys(left, right)
	if compared != 0:
		return compared < 0
	return left < right


func _compare_sort_keys(left: String, right: String) -> int:
	if _sort_mode == SORT_NAME:
		return _title_for(left).naturalnocasecmp_to(_title_for(right))
	if _sort_mode == SORT_STATUS:
		return _status_rank(left) - _status_rank(right)
	if _sort_mode == SORT_VALUE:
		var left_has: bool = bool(_sort_has_value.get(left, false))
		var right_has: bool = bool(_sort_has_value.get(right, false))
		if left_has != right_has:
			return -1 if left_has else 1
		if left_has:
			var left_value := float(_sort_values.get(left, 0.0))
			var right_value := float(_sort_values.get(right, 0.0))
			if left_value != right_value:
				return -1 if left_value > right_value else 1
	return 0


func _title_for(key: String) -> String:
	var title := str(_titles.get(key, ""))
	return key if title.is_empty() else title


func _status_rank(key: String) -> int:
	var status := str(_statuses.get(key, STATE_UNAVAILABLE))
	return int(STATUS_SORT_RANK.get(status, STATUS_SORT_RANK.size()))


## Move every row unit into the flat sort host and hide the now-empty legacy
## section wrappers. Only used for non-Default modes.
func _flatten_rows() -> void:
	if _sort_host == null:
		return
	for key in ALL_ROW_KEYS:
		var unit: Node = _row_units.get(key)
		if unit == null or unit.get_parent() == _sort_host:
			continue
		if unit.get_parent() != null:
			unit.get_parent().remove_child(unit)
		_sort_host.add_child(unit)
	for section in [_waste_section, _tourism_section, _hints_section]:
		if section != null:
			section.visible = false


## Put every row unit back under its original parent at its original index and
## restore the legacy section wrappers.
func _restore_row_homes() -> void:
	for key in ALL_ROW_KEYS:
		var unit: Node = _row_units.get(key)
		var home: Dictionary = _row_homes.get(key, {})
		if unit == null or home.is_empty():
			continue
		var parent: Node = home.get("parent", null)
		if parent == null or not is_instance_valid(parent):
			continue
		var target := int(home.get("index", 0))
		if unit.get_parent() == parent:
			parent.move_child(unit, target)
			continue
		if unit.get_parent() != null:
			unit.get_parent().remove_child(unit)
		parent.add_child(unit)
		parent.move_child(unit, target)
	for section in [_waste_section, _tourism_section, _hints_section]:
		if section != null:
			section.visible = true


## Rebuild the focus-order array from the display order and refresh the cached
## per-key button index.
func _sync_rows_array() -> void:
	_rows.clear()
	for key in _display_keys:
		var header = _row_headers.get(key)
		if header is Button:
			_rows.append(header)
	for key in _by_key:
		var entry: Dictionary = _by_key[key]
		entry["button_index"] = _display_keys.find(key)


func _focused_row_key() -> String:
	for header in _rows:
		if header.has_focus():
			return str(_key_by_header.get(header, ""))
	return ""


func _restore_row_focus(key: String) -> void:
	if key.is_empty() or not is_inside_tree():
		return
	var header = _row_headers.get(key)
	if header is Button and (header as Button).is_inside_tree() \
			and (header as Button).is_visible_in_tree():
		(header as Button).grab_focus()


func _set_sort_value(key: String, value: float, available: bool) -> void:
	_sort_values[key] = value if available and is_finite(value) else 0.0
	_sort_has_value[key] = available and is_finite(value)


## Recompute the presentation order after titles/values changed. Default needs
## no work because it never sorts; an unchanged order skips the focus churn.
func _resort_if_active() -> void:
	if _sort_mode == SORT_DEFAULT:
		return
	if _sorted_keys() == _display_keys:
		return
	_apply_display_order()


func _set_status(text: String) -> void:
	_status_text = _clip(text, A11Y_STATUS_LIMIT)
	if _status != null:
		_status.text = _status_text
		_status.visible = not _status_text.is_empty()
		_status.accessibility_name = _clip(_status_text, A11Y_NAME_LIMIT)
		_status.accessibility_description = _clip(
			_status_text, A11Y_DESCRIPTION_LIMIT)


func _announce(text: String, kind: String = "summary") -> void:
	var message := _clip(text, A11Y_LIVE_LIMIT)
	if _live == null:
		return
	_live.text = message
	_live.accessibility_name = _clip(
		_t("base.ui.demand.a11y.live", "Demand announcements"),
		A11Y_NAME_LIMIT)
	_live.accessibility_description = message
	_live.accessibility_live = A11Y_LIVE_POLITE
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


# --- copy / export ---------------------------------------------------------

## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable without a
## synthetic model; non-positive values restore the shipped constants.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(export_filename())


func _metric_label(code: String, fallback: String) -> String:
	return _t("base.ui.demand.export.metric.%s" % code, fallback)


func _section_label(code: String, fallback: String) -> String:
	match code:
		"housing":
			return _t("base.ui.demand.row.housing", fallback)
		"jobs":
			return _t("base.ui.demand.row.jobs", fallback)
		"utilities":
			return _t("base.ui.demand.row.utilities", fallback)
		"education":
			return _t("base.ui.demand.row.education", fallback)
		"health":
			return _t("base.ui.demand.row.health", fallback)
		"safety":
			return _t("base.ui.demand.row.safety", fallback)
		"waste":
			return _t("base.ui.demand.row.waste_fill", fallback)
		"tourism":
			return _t("base.ui.demand.row.tourism", fallback)
		"hints":
			return _t("base.ui.demand.hints.title", fallback)
	return fallback


func _unit_label(code: String, fallback: String) -> String:
	return _t("base.ui.demand.export.unit.%s" % code, fallback)


func _yes_no(value: bool) -> String:
	return _t(
		"base.ui.demand.export.yes" if value
		else "base.ui.demand.export.no",
		"Yes" if value else "No"
	)


func _missing_reason(field_label: String, code: String) -> String:
	var fallback := "%s unavailable." % field_label
	if code == "invalid":
		fallback = "%s invalid." % field_label
	elif code == "negative":
		fallback = "%s negative." % field_label
	elif code == "closed":
		fallback = "%s closed." % field_label
	return _t(
		"base.ui.demand.export.missing.%s" % code,
		fallback,
		{"name": field_label}
	)


func _add_missing(reasons: Array, text: String) -> void:
	if text.is_empty() or reasons.has(text):
		return
	reasons.append(text)


func _number_field(
	source: Dictionary,
	key: String,
	field_label: String,
	reasons: Array,
	non_negative: bool = true
):
	if not source.has(key) or source.get(key) == null:
		reasons.append(_missing_reason(field_label, "unavailable"))
		return null
	var raw = source.get(key)
	var value = null
	if raw is int:
		value = float(raw)
	elif raw is float:
		if not is_finite(raw):
			reasons.append(_missing_reason(field_label, "invalid"))
			return null
		value = float(raw)
	elif raw is String and raw.is_valid_float():
		var parsed := float(raw)
		if not is_finite(parsed):
			reasons.append(_missing_reason(field_label, "invalid"))
			return null
		value = parsed
	else:
		reasons.append(_missing_reason(field_label, "invalid"))
		return null
	if non_negative and float(value) < 0.0:
		reasons.append(_missing_reason(field_label, "negative"))
		return null
	return value


func _bool_field(
	source: Dictionary,
	key: String,
	field_label: String,
	reasons: Array
):
	if not source.has(key) or source.get(key) == null:
		reasons.append(_missing_reason(field_label, "unavailable"))
		return null
	var raw = source.get(key)
	if raw is bool:
		return raw
	if raw is int and (raw == 0 or raw == 1):
		return raw != 0
	reasons.append(_missing_reason(field_label, "invalid"))
	return null


func _string_field(
	source: Dictionary,
	key: String,
	field_label: String,
	reasons: Array
):
	if not source.has(key) or source.get(key) == null:
		reasons.append(_missing_reason(field_label, "unavailable"))
		return null
	var raw = source.get(key)
	if raw is String:
		return raw
	if raw is StringName:
		return str(raw)
	reasons.append(_missing_reason(field_label, "invalid"))
	return null


func _export_row(
	section: String,
	metric: String,
	value: String,
	unit: String,
	status: String,
	reason: String,
	missing: Array
) -> Array:
	var missing_text := NOT_AVAILABLE
	if not missing.is_empty():
		missing_text = " ".join(missing)
	return [section, metric, value, unit, status, reason, missing_text]


func _append_housing_rows(rows: Array) -> void:
	var section := _section_label("housing", "Housing")
	var demand_label := _metric_label("housing_demand", "Housing demand")
	var capacity_label := _metric_label("housing_capacity", "Housing capacity")
	var city_ok := bool(_city_state.get("ok", false))
	var pop_reasons: Array = []
	var cap_reasons: Array = []
	var pop = null
	var cap = null
	if not city_ok:
		pop_reasons.append(_missing_reason(demand_label, "unavailable"))
		cap_reasons.append(_missing_reason(capacity_label, "unavailable"))
	else:
		pop = _number_field(_city_state, "population", demand_label, pop_reasons)
		cap = _number_field(
			_city_state, "housing_capacity", capacity_label, cap_reasons)
	var status := NOT_AVAILABLE
	var reason := NOT_AVAILABLE
	if pop != null and cap != null:
		var p := float(pop)
		var c := float(cap)
		if p > 0.0 or c > 0.0:
			var st := _classify(p, c)
			status = _status_label(st)
			if st == STATE_SHORT:
				reason = _t("base.ui.demand.housing.short", "{gap} short", {
					"gap": _fmt_float(p - c),
				})
			elif st == STATE_BALANCED:
				reason = _t("base.ui.demand.housing.none_vacant", "no vacancy")
			else:
				reason = _t("base.ui.demand.housing.vacant", "{gap} vacant", {
					"gap": _fmt_float(c - p),
				})
	var demand_missing: Array = pop_reasons.duplicate()
	if pop != null and cap == null:
		for item in cap_reasons:
			_add_missing(demand_missing, str(item))
	var capacity_missing: Array = cap_reasons.duplicate()
	if cap != null and pop == null:
		for item in pop_reasons:
			_add_missing(capacity_missing, str(item))
	rows.append(_export_row(
		section, demand_label,
		_fmt_float(float(pop)) if pop != null else NOT_AVAILABLE,
		_unit_label("residents", "residents"), status, reason, demand_missing))
	rows.append(_export_row(
		section, capacity_label,
		_fmt_float(float(cap)) if cap != null else NOT_AVAILABLE,
		_unit_label("homes", "homes"), status, reason, capacity_missing))


func _append_jobs_rows(rows: Array) -> void:
	var section := _section_label("jobs", "Jobs")
	var demand_label := _metric_label("jobs_demand", "Jobs demand")
	var capacity_label := _metric_label("jobs_capacity", "Jobs capacity")
	var filled_label := _metric_label("jobs_filled", "Jobs filled")
	var unemployed_label := _metric_label("jobs_unemployed", "Unemployed")
	var vacant_label := _metric_label("jobs_vacant", "Vacant jobs")
	var city_ok := bool(_city_state.get("ok", false))
	var emp_reasons: Array = []
	var unemp_reasons: Array = []
	var jobs_reasons: Array = []
	var employed = null
	var unemployed = null
	var jobs_cap = null
	if not city_ok:
		emp_reasons.append(_missing_reason(filled_label, "unavailable"))
		unemp_reasons.append(_missing_reason(unemployed_label, "unavailable"))
		jobs_reasons.append(_missing_reason(capacity_label, "unavailable"))
	else:
		employed = _number_field(
			_city_state, "employed", filled_label, emp_reasons)
		unemployed = _number_field(
			_city_state, "unemployed", unemployed_label, unemp_reasons)
		jobs_cap = _number_field(
			_city_state, "jobs", capacity_label, jobs_reasons)
	var workers = null
	var worker_reasons: Array = []
	if employed != null and unemployed != null:
		workers = float(employed) + float(unemployed)
	else:
		for item in emp_reasons:
			_add_missing(worker_reasons, str(item))
		for item in unemp_reasons:
			_add_missing(worker_reasons, str(item))
		if worker_reasons.is_empty():
			worker_reasons.append(_missing_reason(demand_label, "unavailable"))
	var status := NOT_AVAILABLE
	if workers != null and jobs_cap != null:
		var w := float(workers)
		var j := float(jobs_cap)
		if w > 0.0 or j > 0.0:
			status = _status_label(_classify(w, j))
	var vacant = null
	var vacant_reasons: Array = []
	if jobs_cap != null and employed != null:
		vacant = maxf(float(jobs_cap) - float(employed), 0.0)
	else:
		if jobs_cap == null:
			for item in jobs_reasons:
				_add_missing(vacant_reasons, str(item))
		if employed == null:
			for item in emp_reasons:
				_add_missing(vacant_reasons, str(item))
		if vacant_reasons.is_empty():
			vacant_reasons.append(_missing_reason(vacant_label, "unavailable"))
	var demand_missing: Array = worker_reasons.duplicate()
	if jobs_cap == null:
		for item in jobs_reasons:
			_add_missing(demand_missing, str(item))
	var capacity_missing: Array = jobs_reasons.duplicate()
	if workers == null:
		for item in worker_reasons:
			_add_missing(capacity_missing, str(item))
	rows.append(_export_row(
		section, demand_label,
		_fmt_float(float(workers)) if workers != null else NOT_AVAILABLE,
		_unit_label("workers", "workers"), status, NOT_AVAILABLE,
		demand_missing))
	rows.append(_export_row(
		section, capacity_label,
		_fmt_float(float(jobs_cap)) if jobs_cap != null else NOT_AVAILABLE,
		_unit_label("jobs", "jobs"), status, NOT_AVAILABLE, capacity_missing))
	rows.append(_export_row(
		section, filled_label,
		_fmt_float(float(employed)) if employed != null else NOT_AVAILABLE,
		_unit_label("jobs", "jobs"), status, NOT_AVAILABLE, emp_reasons))
	rows.append(_export_row(
		section, unemployed_label,
		_fmt_float(float(unemployed)) if unemployed != null else NOT_AVAILABLE,
		_unit_label("workers", "workers"), status, NOT_AVAILABLE,
		unemp_reasons))
	rows.append(_export_row(
		section, vacant_label,
		_fmt_float(float(vacant)) if vacant != null else NOT_AVAILABLE,
		_unit_label("jobs", "jobs"), status, NOT_AVAILABLE, vacant_reasons))


func _append_utility_rows(rows: Array) -> void:
	var section := _section_label("utilities", "Utilities")
	var ok := bool(_utilities_state.get("ok", false))
	var open := ok and bool(_utilities_state.get("open", false))
	for kind in ["water", "power"]:
		var title := str(kind).capitalize()
		var demand_label := _metric_label(
			"%s_demand" % kind, "%s demand" % title)
		var capacity_label := _metric_label(
			"%s_capacity" % kind, "%s capacity" % title)
		var served_label := _metric_label(
			"%s_served" % kind, "%s served" % title)
		var d_reasons: Array = []
		var c_reasons: Array = []
		var s_reasons: Array = []
		var demand = null
		var capacity = null
		var served = null
		if not ok:
			d_reasons.append(_missing_reason(demand_label, "unavailable"))
			c_reasons.append(_missing_reason(capacity_label, "unavailable"))
			s_reasons.append(_missing_reason(served_label, "unavailable"))
		elif not open:
			d_reasons.append(_missing_reason(demand_label, "closed"))
			c_reasons.append(_missing_reason(capacity_label, "closed"))
			s_reasons.append(_missing_reason(served_label, "closed"))
		else:
			demand = _number_field(
				_utilities_state, "%s_demand" % kind, demand_label, d_reasons)
			capacity = _number_field(
				_utilities_state, "%s_capacity" % kind, capacity_label,
				c_reasons)
			served = _number_field(
				_utilities_state, "%s_served" % kind, served_label, s_reasons)
		var status := NOT_AVAILABLE
		var reason := NOT_AVAILABLE
		if demand != null and capacity != null and served != null:
			var d := float(demand)
			var c := float(capacity)
			var s := float(served)
			if d > 0.0 or c > 0.0:
				status = _status_label(_classify_service(d, c, s))
				var headroom := c - d
				if headroom >= -EPSILON:
					reason = _t(
						"base.ui.demand.headroom.spare", "{value} headroom",
						{"value": _fmt_float(maxf(headroom, 0.0))})
				else:
					reason = _t(
						"base.ui.demand.headroom.short", "{value} short",
						{"value": _fmt_float(-headroom)})
		var d_missing: Array = d_reasons.duplicate()
		if demand != null and status == NOT_AVAILABLE:
			for item in c_reasons:
				_add_missing(d_missing, str(item))
			for item in s_reasons:
				_add_missing(d_missing, str(item))
		var c_missing: Array = c_reasons.duplicate()
		if capacity != null and status == NOT_AVAILABLE:
			for item in d_reasons:
				_add_missing(c_missing, str(item))
			for item in s_reasons:
				_add_missing(c_missing, str(item))
		var s_missing: Array = s_reasons.duplicate()
		if served != null and status == NOT_AVAILABLE:
			for item in d_reasons:
				_add_missing(s_missing, str(item))
			for item in c_reasons:
				_add_missing(s_missing, str(item))
		var unit := _unit_label("units", "units")
		rows.append(_export_row(
			section, demand_label,
			_fmt_float(float(demand)) if demand != null else NOT_AVAILABLE,
			unit, status, reason, d_missing))
		rows.append(_export_row(
			section, capacity_label,
			_fmt_float(float(capacity)) if capacity != null else NOT_AVAILABLE,
			unit, status, reason, c_missing))
		rows.append(_export_row(
			section, served_label,
			_fmt_float(float(served)) if served != null else NOT_AVAILABLE,
			unit, status, reason, s_missing))


func _append_education_rows(rows: Array) -> void:
	var section := _section_label("education", "Education")
	var students_label := _metric_label(
		"education_students", "Students covered")
	var capacity_label := _metric_label(
		"education_capacity", "School capacity")
	var qualified_label := _metric_label(
		"education_qualified", "Qualified share")
	var city_ok := bool(_city_state.get("ok", false))
	var s_reasons: Array = []
	var c_reasons: Array = []
	var q_reasons: Array = []
	var students = null
	var seats = null
	var qualified = null
	if not city_ok:
		s_reasons.append(_missing_reason(students_label, "unavailable"))
		c_reasons.append(_missing_reason(capacity_label, "unavailable"))
		q_reasons.append(_missing_reason(qualified_label, "unavailable"))
	else:
		students = _number_field(
			_city_state, "school_covered", students_label, s_reasons)
		seats = _number_field(
			_city_state, "school_capacity", capacity_label, c_reasons)
		qualified = _number_field(
			_city_state, "qualified_share", qualified_label, q_reasons)
		if qualified != null and float(qualified) > 1.0:
			qualified = null
			_add_missing(
				q_reasons, _missing_reason(qualified_label, "invalid"))
	var status := NOT_AVAILABLE
	if students != null and seats != null and float(seats) > 0.0:
		status = _status_label(_classify(float(students), float(seats)))
	var all_missing: Array = []
	for item in s_reasons:
		_add_missing(all_missing, str(item))
	for item in c_reasons:
		_add_missing(all_missing, str(item))
	for item in q_reasons:
		_add_missing(all_missing, str(item))
	var rows_missing: Array = all_missing if status == NOT_AVAILABLE else []
	rows.append(_export_row(
		section, students_label,
		_fmt_float(float(students)) if students != null else NOT_AVAILABLE,
		_unit_label("students", "students"), status, NOT_AVAILABLE,
		_merge_missing(s_reasons, rows_missing)))
	rows.append(_export_row(
		section, capacity_label,
		_fmt_float(float(seats)) if seats != null else NOT_AVAILABLE,
		_unit_label("seats", "seats"), status, NOT_AVAILABLE,
		_merge_missing(c_reasons, rows_missing)))
	rows.append(_export_row(
		section, qualified_label,
		_fmt_float(float(qualified) * 100.0) if qualified != null \
			else NOT_AVAILABLE,
		_unit_label("percent", "%"), status, NOT_AVAILABLE,
		_merge_missing(q_reasons, rows_missing)))


func _merge_missing(own: Array, extra: Array) -> Array:
	var out: Array = own.duplicate()
	for item in extra:
		_add_missing(out, str(item))
	return out


func _append_health_rows(rows: Array) -> void:
	var section := _section_label("health", "Health")
	var sick_label := _metric_label("health_sick", "Sick residents")
	var share_label := _metric_label("health_sick_share", "Illness share")
	var health_label := _metric_label("health_health", "Health")
	var absent_label := _metric_label("health_absent", "Absent workers")
	var ok := bool(_health_state.get("ok", false))
	var open := ok and bool(_health_state.get("open", false))
	var sick_reasons: Array = []
	var share_reasons: Array = []
	var health_reasons: Array = []
	var absent_reasons: Array = []
	var sick = null
	var sick_share = null
	var health = null
	var absent = null
	if not ok:
		for item in [
			[sick_reasons, sick_label],
			[share_reasons, share_label],
			[health_reasons, health_label],
			[absent_reasons, absent_label],
		]:
			(item[0] as Array).append(
				_missing_reason(str(item[1]), "unavailable"))
	elif not open:
		for item in [
			[sick_reasons, sick_label],
			[share_reasons, share_label],
			[health_reasons, health_label],
			[absent_reasons, absent_label],
		]:
			(item[0] as Array).append(
				_missing_reason(str(item[1]), "closed"))
	else:
		sick = _number_field(
			_health_state, "sick", sick_label, sick_reasons)
		sick_share = _number_field(
			_health_state, "sick_share", share_label, share_reasons)
		health = _number_field(
			_health_state, "health", health_label, health_reasons)
		absent = _number_field(
			_health_state, "absent_workers", absent_label, absent_reasons)
	var status := NOT_AVAILABLE
	if open and sick_share != null and health != null and absent != null:
		var state := STATE_HEALTHY
		if float(sick_share) > HEALTH_AT_RISK_SHARE:
			state = STATE_AT_RISK
		elif float(sick_share) > 0.0 or float(absent) > 0.0 \
				or float(health) < 1.0:
			state = STATE_STABLE
		status = _status_label(state)
	var all_missing: Array = []
	for arr in [sick_reasons, share_reasons, health_reasons, absent_reasons]:
		for item in arr:
			_add_missing(all_missing, str(item))
	var rows_missing: Array = all_missing if status == NOT_AVAILABLE else []
	rows.append(_export_row(
		section, sick_label,
		_fmt_float(float(sick)) if sick != null else NOT_AVAILABLE,
		_unit_label("residents", "residents"), status, NOT_AVAILABLE,
		_merge_missing(sick_reasons, rows_missing)))
	rows.append(_export_row(
		section, share_label,
		_fmt_float(float(sick_share) * 100.0) if sick_share != null \
			else NOT_AVAILABLE,
		_unit_label("percent", "%"), status, NOT_AVAILABLE,
		_merge_missing(share_reasons, rows_missing)))
	rows.append(_export_row(
		section, health_label,
		_fmt_float(float(health) * 100.0) if health != null \
			else NOT_AVAILABLE,
		_unit_label("percent", "%"), status, NOT_AVAILABLE,
		_merge_missing(health_reasons, rows_missing)))
	rows.append(_export_row(
		section, absent_label,
		_fmt_float(float(absent)) if absent != null else NOT_AVAILABLE,
		_unit_label("workers", "workers"), status, NOT_AVAILABLE,
		_merge_missing(absent_reasons, rows_missing)))


func _append_safety_rows(rows: Array) -> void:
	var section := _section_label("safety", "Safety")
	var rate_label := _metric_label("safety_rate", "Crime rate")
	var safety_label := _metric_label("safety_safety", "Safety")
	var tax_label := _metric_label("safety_tax", "Tax multiplier")
	var ok := bool(_crime_state.get("ok", false))
	var open := ok and bool(_crime_state.get("open", false))
	var rate_reasons: Array = []
	var safety_reasons: Array = []
	var tax_reasons: Array = []
	var rate = null
	var safety = null
	var tax = null
	if not ok:
		rate_reasons.append(_missing_reason(rate_label, "unavailable"))
		safety_reasons.append(_missing_reason(safety_label, "unavailable"))
		tax_reasons.append(_missing_reason(tax_label, "unavailable"))
	elif not open:
		rate_reasons.append(_missing_reason(rate_label, "closed"))
		safety_reasons.append(_missing_reason(safety_label, "closed"))
		tax_reasons.append(_missing_reason(tax_label, "closed"))
	else:
		rate = _number_field(
			_crime_state, "rate", rate_label, rate_reasons)
		safety = _number_field(
			_crime_state, "safety", safety_label, safety_reasons)
		tax = _number_field(
			_crime_state, "tax_penalty", tax_label, tax_reasons)
	var status := NOT_AVAILABLE
	if open and rate != null:
		var state := STATE_SAFE
		if float(rate) >= CRIME_AT_RISK_RATE:
			state = STATE_AT_RISK
		elif float(rate) >= CRIME_WATCH_RATE:
			state = STATE_WATCH
		status = _status_label(state)
	var all_missing: Array = []
	for arr in [rate_reasons, safety_reasons, tax_reasons]:
		for item in arr:
			_add_missing(all_missing, str(item))
	var rows_missing: Array = all_missing if status == NOT_AVAILABLE else []
	rows.append(_export_row(
		section, rate_label,
		_fmt_float(float(rate) * 100.0) if rate != null else NOT_AVAILABLE,
		_unit_label("percent", "%"), status, NOT_AVAILABLE,
		_merge_missing(rate_reasons, rows_missing)))
	rows.append(_export_row(
		section, safety_label,
		_fmt_float(float(safety) * 100.0) if safety != null \
			else NOT_AVAILABLE,
		_unit_label("percent", "%"), status, NOT_AVAILABLE,
		_merge_missing(safety_reasons, rows_missing)))
	rows.append(_export_row(
		section, tax_label,
		_fmt_float(float(tax) * 100.0) if tax != null else NOT_AVAILABLE,
		_unit_label("percent", "%"), status, NOT_AVAILABLE,
		_merge_missing(tax_reasons, rows_missing)))


func _append_waste_rows(rows: Array) -> void:
	var section := _section_label("waste", "Waste")
	var percent_label := _metric_label(
		"waste_fill_percent", "Landfill fill")
	var fill_label := _metric_label("waste_fill", "Stored waste")
	var capacity_label := _metric_label(
		"waste_capacity", "Landfill capacity")
	var hygiene_label := _metric_label("waste_hygiene", "Hygiene")
	var blocked_label := _metric_label("waste_blocked", "Blocked sites")
	var ok := bool(_waste_state.get("ok", false))
	var open := ok and bool(_waste_state.get("open", false))
	var p_reasons: Array = []
	var f_reasons: Array = []
	var c_reasons: Array = []
	var h_reasons: Array = []
	var b_reasons: Array = []
	var percent = null
	var fill = null
	var capacity = null
	var hygiene = null
	var blocked = null
	var pairs := [
		[p_reasons, percent_label],
		[f_reasons, fill_label],
		[c_reasons, capacity_label],
		[h_reasons, hygiene_label],
		[b_reasons, blocked_label],
	]
	if not ok:
		for pair in pairs:
			(pair[0] as Array).append(
				_missing_reason(str(pair[1]), "unavailable"))
	elif not open:
		for pair in pairs:
			(pair[0] as Array).append(
				_missing_reason(str(pair[1]), "closed"))
	else:
		percent = _number_field(
			_waste_state, "landfill_fill_percent", percent_label, p_reasons)
		fill = _number_field(
			_waste_state, "landfill_fill", fill_label, f_reasons)
		capacity = _number_field(
			_waste_state, "landfill_capacity", capacity_label, c_reasons)
		hygiene = _number_field(
			_waste_state, "hygiene_average", hygiene_label, h_reasons)
		blocked = _number_field(
			_waste_state, "blocked_sites", blocked_label, b_reasons)
	var fill_status := NOT_AVAILABLE
	if open and percent != null and fill != null and blocked != null:
		var fill_state := STATE_FILLING
		if float(blocked) > 0.0 or float(percent) >= 99.5:
			fill_state = STATE_FULL
		elif float(fill) <= 0.0:
			fill_state = STATE_CLEAR
		fill_status = _status_label(fill_state)
	var hygiene_status := NOT_AVAILABLE
	if open and hygiene != null:
		var hygiene_state := STATE_CLEAN
		if float(hygiene) < LOW_HYGIENE:
			hygiene_state = STATE_LOW
		elif float(hygiene) < 0.8:
			hygiene_state = STATE_FAIR
		hygiene_status = _status_label(hygiene_state)
	var blocked_status := NOT_AVAILABLE
	if open and blocked != null:
		blocked_status = _status_label(
			STATE_BLOCKED if float(blocked) > 0.0 else STATE_CLEAR)
	var fill_missing: Array = []
	for arr in [p_reasons, f_reasons, c_reasons, b_reasons]:
		for item in arr:
			_add_missing(fill_missing, str(item))
	rows.append(_export_row(
		section, percent_label,
		_fmt_float(float(percent)) if percent != null else NOT_AVAILABLE,
		_unit_label("percent", "%"), fill_status, NOT_AVAILABLE,
		_merge_missing(p_reasons, fill_missing if fill_status == NOT_AVAILABLE else [])))
	rows.append(_export_row(
		section, fill_label,
		_fmt_float(float(fill)) if fill != null else NOT_AVAILABLE,
		_unit_label("units", "units"), fill_status, NOT_AVAILABLE,
		_merge_missing(f_reasons, fill_missing if fill_status == NOT_AVAILABLE else [])))
	rows.append(_export_row(
		section, capacity_label,
		_fmt_float(float(capacity)) if capacity != null else NOT_AVAILABLE,
		_unit_label("units", "units"), fill_status, NOT_AVAILABLE,
		_merge_missing(c_reasons, fill_missing if fill_status == NOT_AVAILABLE else [])))
	rows.append(_export_row(
		section, hygiene_label,
		_fmt_float(float(hygiene) * 100.0) if hygiene != null \
			else NOT_AVAILABLE,
		_unit_label("percent", "%"), hygiene_status, NOT_AVAILABLE,
		_merge_missing(h_reasons, h_reasons if hygiene_status == NOT_AVAILABLE else [])))
	rows.append(_export_row(
		section, blocked_label,
		_fmt_float(float(blocked)) if blocked != null else NOT_AVAILABLE,
		_unit_label("sites", "sites"), blocked_status, NOT_AVAILABLE,
		_merge_missing(b_reasons, b_reasons if blocked_status == NOT_AVAILABLE else [])))


func _append_tourism_rows(rows: Array) -> void:
	var section := _section_label("tourism", "Tourism")
	var visitors_label := _metric_label("tourism_visitors", "Visitors")
	var overnight_label := _metric_label(
		"tourism_overnight", "Overnight beds used")
	var capacity_label := _metric_label("tourism_capacity", "Bed capacity")
	var spend_label := _metric_label("tourism_spend", "Daily spend")
	var ok := bool(_tourism_state.get("ok", false))
	var open := ok and (bool(_tourism_state.get("open", false)) \
		or int(_tourism_state.get("attractions", 0)) > 0)
	var v_reasons: Array = []
	var o_reasons: Array = []
	var c_reasons: Array = []
	var s_reasons: Array = []
	var visitors = null
	var overnight = null
	var capacity = null
	var spend = null
	var pairs := [
		[v_reasons, visitors_label],
		[o_reasons, overnight_label],
		[c_reasons, capacity_label],
		[s_reasons, spend_label],
	]
	if not ok:
		for pair in pairs:
			(pair[0] as Array).append(
				_missing_reason(str(pair[1]), "unavailable"))
	elif not open:
		for pair in pairs:
			(pair[0] as Array).append(
				_missing_reason(str(pair[1]), "closed"))
	else:
		visitors = _number_field(
			_tourism_state, "visitors", visitors_label, v_reasons)
		overnight = _number_field(
			_tourism_state, "overnight", overnight_label, o_reasons)
		capacity = _number_field(
			_tourism_state, "capacity", capacity_label, c_reasons)
		spend = _number_field(
			_tourism_state, "spend_per_day", spend_label, s_reasons)
	var active_label := _status_label(STATE_ACTIVE) if open else NOT_AVAILABLE
	rows.append(_export_row(
		section, visitors_label,
		_fmt_float(float(visitors)) if visitors != null else NOT_AVAILABLE,
		_unit_label("visitors_per_day", "visitors/day"),
		active_label if visitors != null else NOT_AVAILABLE,
		NOT_AVAILABLE, v_reasons))
	rows.append(_export_row(
		section, overnight_label,
		_fmt_float(float(overnight)) if overnight != null else NOT_AVAILABLE,
		_unit_label("beds", "beds"),
		active_label if overnight != null else NOT_AVAILABLE,
		NOT_AVAILABLE, o_reasons))
	rows.append(_export_row(
		section, capacity_label,
		_fmt_float(float(capacity)) if capacity != null else NOT_AVAILABLE,
		_unit_label("beds", "beds"),
		active_label if capacity != null else NOT_AVAILABLE,
		NOT_AVAILABLE, c_reasons))
	rows.append(_export_row(
		section, spend_label,
		_fmt_float(float(spend)) if spend != null else NOT_AVAILABLE,
		_unit_label("per_day", "per day"),
		active_label if spend != null else NOT_AVAILABLE,
		NOT_AVAILABLE, s_reasons))


func _largest_label(code: String) -> String:
	var fallback := "None"
	match code:
		"housing":
			fallback = "Housing"
		"jobs":
			fallback = "Jobs"
	return _t("base.ui.demand.export.largest.%s" % code, fallback)


func _append_hints_rows(rows: Array) -> void:
	var section := _section_label("hints", "Demand hints")
	var state_label := _metric_label("hints_state", "Hints state")
	var enabled_label := _metric_label("hints_enabled", "Hints enabled")
	var housing_cells_label := _metric_label(
		"hints_housing_cells", "Housing hint cells")
	var jobs_cells_label := _metric_label(
		"hints_jobs_cells", "Jobs hint cells")
	var housing_gap_label := _metric_label(
		"hints_housing_gap", "Housing gap")
	var jobs_gap_label := _metric_label("hints_jobs_gap", "Jobs gap")
	var largest_label := _metric_label("hints_largest", "Largest gap")
	var legend_label := _metric_label("hints_legend", "Legend")
	var why_label := _metric_label("hints_why", "Why")
	var ok := bool(_hints_state.get("ok", false))
	var available := ok and bool(_hints_state.get("available", false))
	if not available:
		var code := "unavailable"
		for entry in [
			[state_label, NOT_AVAILABLE],
			[enabled_label, NOT_AVAILABLE],
			[housing_cells_label, _unit_label("cells", "cells")],
			[jobs_cells_label, _unit_label("cells", "cells")],
			[housing_gap_label, _unit_label("homes", "homes")],
			[jobs_gap_label, _unit_label("jobs", "jobs")],
			[largest_label, NOT_AVAILABLE],
			[legend_label, NOT_AVAILABLE],
			[why_label, NOT_AVAILABLE],
		]:
			var metric := str(entry[0])
			var missing: Array = []
			missing.append(_missing_reason(metric, code))
			rows.append(_export_row(
				section, metric, NOT_AVAILABLE, str(entry[1]),
				NOT_AVAILABLE, NOT_AVAILABLE, missing))
		return
	var state_value := _hints_state_label
	if state_value.is_empty():
		state_value = NOT_AVAILABLE
	var enabled_reasons: Array = []
	var enabled = _bool_field(
		_hints_state, "enabled", enabled_label, enabled_reasons)
	var hc_reasons: Array = []
	var jc_reasons: Array = []
	var hg_reasons: Array = []
	var jg_reasons: Array = []
	var housing_cells = _number_field(
		_hints_state, "housing_cells", housing_cells_label, hc_reasons)
	var jobs_cells = _number_field(
		_hints_state, "jobs_cells", jobs_cells_label, jc_reasons)
	var housing_gap = _number_field(
		_hints_state, "housing_gap", housing_gap_label, hg_reasons)
	var jobs_gap = _number_field(
		_hints_state, "jobs_gap", jobs_gap_label, jg_reasons)
	var largest_reasons: Array = []
	var largest_raw = _string_field(
		_hints_state, "largest", largest_label, largest_reasons)
	var largest_value := NOT_AVAILABLE
	if largest_raw != null:
		var code := str(largest_raw)
		if code in ["housing", "jobs", "none"]:
			largest_value = _largest_label(code)
		else:
			largest_reasons.append(
				_missing_reason(largest_label, "invalid"))
	var legend_reasons: Array = []
	var legend_value := _hints_legend_text
	if legend_value.is_empty() or legend_value == NOT_AVAILABLE:
		legend_value = NOT_AVAILABLE
		legend_reasons.append(
			_missing_reason(legend_label, "unavailable"))
	var why_reasons: Array = []
	var why_value := _hints_reason_text
	if why_value.is_empty() or why_value == NOT_AVAILABLE:
		why_value = NOT_AVAILABLE
		why_reasons.append(_missing_reason(why_label, "unavailable"))
	rows.append(_export_row(
		section, state_label, state_value, NOT_AVAILABLE,
		state_value, NOT_AVAILABLE, []))
	rows.append(_export_row(
		section, enabled_label,
		_yes_no(bool(enabled)) if enabled != null else NOT_AVAILABLE,
		NOT_AVAILABLE, state_value, NOT_AVAILABLE, enabled_reasons))
	rows.append(_export_row(
		section, housing_cells_label,
		_fmt_float(float(housing_cells)) if housing_cells != null \
			else NOT_AVAILABLE,
		_unit_label("cells", "cells"), state_value, NOT_AVAILABLE,
		hc_reasons))
	rows.append(_export_row(
		section, jobs_cells_label,
		_fmt_float(float(jobs_cells)) if jobs_cells != null \
			else NOT_AVAILABLE,
		_unit_label("cells", "cells"), state_value, NOT_AVAILABLE,
		jc_reasons))
	rows.append(_export_row(
		section, housing_gap_label,
		_fmt_float(float(housing_gap)) if housing_gap != null \
			else NOT_AVAILABLE,
		_unit_label("homes", "homes"), state_value, NOT_AVAILABLE,
		hg_reasons))
	rows.append(_export_row(
		section, jobs_gap_label,
		_fmt_float(float(jobs_gap)) if jobs_gap != null else NOT_AVAILABLE,
		_unit_label("jobs", "jobs"), state_value, NOT_AVAILABLE,
		jg_reasons))
	rows.append(_export_row(
		section, largest_label, largest_value, NOT_AVAILABLE,
		state_value, NOT_AVAILABLE, largest_reasons))
	rows.append(_export_row(
		section, legend_label, legend_value, NOT_AVAILABLE,
		state_value, NOT_AVAILABLE, legend_reasons))
	rows.append(_export_row(
		section, why_label, why_value, NOT_AVAILABLE,
		state_value, NOT_AVAILABLE, why_reasons))


func export_columns() -> Array:
	return [
		_t("base.ui.demand.export.column.section", "Section"),
		_t("base.ui.demand.export.column.metric", "Metric"),
		_t("base.ui.demand.export.column.value", "Value"),
		_t("base.ui.demand.export.column.unit", "Unit"),
		_t("base.ui.demand.export.column.status", "Status"),
		_t("base.ui.demand.export.column.reason", "Reason"),
		_t("base.ui.demand.export.column.missing", "Missing"),
	]


## Map one display row to its export section block. The three waste rows share
## the single Waste block, so the block is emitted at the first waste row.
func _export_block_for(key: String) -> String:
	match key:
		ROW_HOUSING:
			return "housing"
		ROW_JOBS:
			return "jobs"
		ROW_UTILITIES:
			return "utilities"
		ROW_EDUCATION:
			return "education"
		ROW_HEALTH:
			return "health"
		ROW_SAFETY:
			return "safety"
		ROW_WASTE_FILL, ROW_WASTE_HYGIENE, ROW_WASTE_BLOCKED:
			return "waste"
		ROW_TOURISM:
			return "tourism"
		ROW_HINTS:
			return "hints"
	return ""


## Full modeled demand payload in the active presentation order. Default keeps
## the fixed section order: Housing, Jobs, Utilities (water then power),
## Education, Health, Safety, Waste, Tourism, Demand hints. A sorted view emits
## each section block at its first displayed row. Independent of UI focus,
## expansion, display caps, and payload key order. Absent/invalid/negative
## fields render `—` with localized reasons.
func export_rows() -> Array:
	var rows: Array = []
	if not _has_model():
		return rows
	var emitted: Dictionary = {}
	for key in _display_keys:
		var block := _export_block_for(key)
		if block.is_empty() or emitted.has(block):
			continue
		emitted[block] = true
		match block:
			"housing":
				_append_housing_rows(rows)
			"jobs":
				_append_jobs_rows(rows)
			"utilities":
				_append_utility_rows(rows)
			"education":
				_append_education_rows(rows)
			"health":
				_append_health_rows(rows)
			"safety":
				_append_safety_rows(rows)
			"waste":
				_append_waste_rows(rows)
			"tourism":
				_append_tourism_rows(rows)
			"hints":
				_append_hints_rows(rows)
	return rows


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes
## using standard double-quote escaping so column shape survives round trips.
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


func _add_unavailable_item(items: Array, name: String, reason: String) -> void:
	var text := _t(
		"base.ui.demand.export.unavailable_item",
		"{name} — {reason}",
		{"name": name, "reason": reason}
	)
	if not items.has(text):
		items.append(text)


func _summary_value(
	source: Dictionary,
	key: String,
	field_label: String,
	section_ok: bool,
	open_required: bool,
	section_open: bool,
	missing_items: Array
) -> String:
	var reasons: Array = []
	if not section_ok:
		reasons.append(_missing_reason(field_label, "unavailable"))
	elif open_required and not section_open:
		reasons.append(_missing_reason(field_label, "closed"))
	else:
		var value = _number_field(source, key, field_label, reasons)
		if value != null:
			return _fmt_float(float(value))
	if not reasons.is_empty():
		_add_unavailable_item(
			missing_items, field_label, str(reasons[0]))
	return NOT_AVAILABLE


func _export_summary_lines() -> PackedStringArray:
	var lines: PackedStringArray = PackedStringArray()
	var missing_items: Array = []
	var title_text := _t("base.ui.demand.title", "Demand & capacity")
	if _title != null and not _title.text.is_empty():
		title_text = _title.text
	var city_ok := bool(_city_state.get("ok", false))
	var population_label := _metric_label("housing_demand", "Housing demand")
	var housing_label := _metric_label(
		"housing_capacity", "Housing capacity")
	var jobs_label := _metric_label("jobs_capacity", "Jobs capacity")
	var population := _summary_value(
		_city_state, "population", population_label, city_ok, false, true,
		missing_items)
	var housing := _summary_value(
		_city_state, "housing_capacity", housing_label, city_ok, false, true,
		missing_items)
	var jobs := _summary_value(
		_city_state, "jobs", jobs_label, city_ok, false, true, missing_items)
	lines.append(_t(
		"base.ui.demand.export.summary",
		"{title} — {population} residents · {housing} homes · {jobs} jobs",
		{
			"title": title_text,
			"population": population,
			"housing": housing,
			"jobs": jobs,
		}
	))
	var util_ok := bool(_utilities_state.get("ok", false))
	var util_open := util_ok and bool(_utilities_state.get("open", false))
	var water_demand_label := _metric_label(
		"water_demand", "Water demand")
	var water_capacity_label := _metric_label(
		"water_capacity", "Water capacity")
	var power_demand_label := _metric_label(
		"power_demand", "Power demand")
	var power_capacity_label := _metric_label(
		"power_capacity", "Power capacity")
	var water_demand := _summary_value(
		_utilities_state, "water_demand", water_demand_label, util_ok, true,
		util_open, missing_items)
	var water_capacity := _summary_value(
		_utilities_state, "water_capacity", water_capacity_label, util_ok,
		true, util_open, missing_items)
	var power_demand := _summary_value(
		_utilities_state, "power_demand", power_demand_label, util_ok, true,
		util_open, missing_items)
	var power_capacity := _summary_value(
		_utilities_state, "power_capacity", power_capacity_label, util_ok,
		true, util_open, missing_items)
	lines.append(_t(
		"base.ui.demand.export.summary_utilities",
		"Utilities — Water {water_demand} / {water_capacity} · Power {power_demand} / {power_capacity}",
		{
			"water_demand": water_demand,
			"water_capacity": water_capacity,
			"power_demand": power_demand,
			"power_capacity": power_capacity,
		}
	))
	var hints_ok := bool(_hints_state.get("ok", false))
	var hints_available := hints_ok and bool(_hints_state.get("available", false))
	var hints_state_label := _metric_label("hints_state", "Hints state")
	var hints_state_text := NOT_AVAILABLE
	if hints_available:
		hints_state_text = _hints_state_label
		if hints_state_text.is_empty():
			hints_state_text = NOT_AVAILABLE
	else:
		_add_unavailable_item(
			missing_items, hints_state_label,
			_missing_reason(hints_state_label, "unavailable"))
	var hints_housing_label := _metric_label(
		"hints_housing_gap", "Housing gap")
	var hints_jobs_label := _metric_label("hints_jobs_gap", "Jobs gap")
	var hints_housing_gap := _summary_value(
		_hints_state, "housing_gap", hints_housing_label, hints_ok, true,
		hints_available, missing_items)
	var hints_jobs_gap := _summary_value(
		_hints_state, "jobs_gap", hints_jobs_label, hints_ok, true,
		hints_available, missing_items)
	lines.append(_t(
		"base.ui.demand.export.summary_hints",
		"Demand hints — {state} · housing {housing_gap} short · jobs {jobs_gap} short",
		{
			"state": hints_state_text,
			"housing_gap": hints_housing_gap,
			"jobs_gap": hints_jobs_gap,
		}
	))
	if not missing_items.is_empty():
		lines.append(_t(
			"base.ui.demand.export.unavailable",
			"Unavailable: {items}",
			{"items": " · ".join(missing_items)}
		))
	return lines


func export_text() -> String:
	if not _has_model():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	for line in _export_summary_lines():
		lines.append(
			"# " + str(line).replace("\n", " ").replace("\r", " "))
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	if not table.is_empty():
		lines.append(table)
	return "\n".join(lines) + "\n"


func export_within_bounds() -> bool:
	if not _has_model():
		return false
	var rows := export_rows()
	if rows.is_empty() or rows.size() > _export_max_rows:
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


## Copy the full modeled demand table as TSV through the clipboard seam.
## Headless records the exact text and reports the unavailable clipboard.
func copy_demand() -> Dictionary:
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
	var missing_status := _missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["reason"] = missing_status
		_last_copy_result = result.duplicate(true)
		var missing_msg := _missing_message(missing_status, "copy")
		_set_status(missing_msg)
		_announce(missing_msg, "copy")
		return result
	var text := export_text()
	var row_count := export_rows().size()
	result["ok"] = true
	result["rows"] = row_count
	result["text"] = text
	var clip := _write_clipboard(text)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["status"] = "copied" if bool(clip.get("written", false)) \
		else "unavailable"
	result["reason"] = str(clip.get("reason", ""))
	_last_copied_text = text
	_last_copy_result = result.duplicate(true)
	var msg: String
	if result["status"] == "copied":
		msg = _t(
			"base.ui.demand.copied", "Copied {rows} demand rows.",
			{"rows": _fmt_int(row_count)}
		)
	else:
		msg = _t(
			"base.ui.demand.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} demand rows recorded.",
			{"rows": _fmt_int(row_count)}
		)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled demand table as deterministic TSV. Writes through a
## `.tmp` sibling plus rename so a partial file never appears under the final
## name. Empty/unavailable/closed/oversized panels refuse first.
func export_demand(path: String = "") -> Dictionary:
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
	var missing_status := _missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["error"] = missing_status
		_last_export_result = result.duplicate(true)
		var missing_msg := _missing_message(missing_status, "export")
		_set_status(missing_msg)
		_announce(missing_msg, "export")
		return result
	var row_count := export_rows().size()
	result["rows"] = row_count
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result.duplicate(true)
		var large_msg := _t(
			"base.ui.demand.export_too_large",
			"Demand data too large to export."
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
		_last_export_result = result.duplicate(true)
		var failed_msg := _t(
			"base.ui.demand.export_failed",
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
	_last_export_result = result.duplicate(true)
	var msg := _t(
		"base.ui.demand.exported", "Exported {rows} demand rows to {file}.",
		{"rows": _fmt_int(row_count), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce(msg, "export")
	return result
