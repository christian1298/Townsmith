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

signal hints_toggle_requested

const WorldI18n = preload("res://world_i18n.gd")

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

const TEXT_COLOR := Color(0.88, 0.91, 0.95)
const DETAIL_COLOR := Color(0.66, 0.71, 0.78)
const FOCUS_BORDER := Color(0.98, 0.78, 0.25, 0.85)
const FOCUS_FILL := Color(0.08, 0.1, 0.14, 0.86)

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


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)

	_title = Label.new()
	_title.name = "DemandTitle"
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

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
		header.add_theme_font_size_override("font_size", 13)
		header.add_theme_color_override("font_color", TEXT_COLOR)
		header.add_theme_color_override("font_focus_color", TEXT_COLOR)
		header.add_theme_color_override("font_hover_color", TEXT_COLOR)
		header.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		header.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
		header.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
		header.add_theme_stylebox_override("focus", _make_focus_ring())
		header.pressed.connect(_on_row_pressed.bind(key))
		row.add_child(header)

		var detail := Label.new()
		detail.name = "%sDetail" % key.capitalize()
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.add_theme_font_size_override("font_size", 12)
		detail.add_theme_color_override("font_color", DETAIL_COLOR)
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

	_build_waste_section()
	_build_tourism_section()
	_build_hints_section()


## The Tourism section is appended after Waste and before the hints row, so
## the original rows and the hints focus index stay stable. One plain row
## reports visitors, overnight beds used versus capacity, and daily spend from
## `tourism_state()`. A closed store with no attractions renders `—`.
func _build_tourism_section() -> void:
	var section := VBoxContainer.new()
	section.name = "TourismSection"
	section.add_theme_constant_override("separation", 0)
	add_child(section)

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
	header.add_theme_font_size_override("font_size", 13)
	header.add_theme_color_override("font_color", TEXT_COLOR)
	header.add_theme_color_override("font_focus_color", TEXT_COLOR)
	header.add_theme_color_override("font_hover_color", TEXT_COLOR)
	header.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	header.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
	header.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
	header.add_theme_stylebox_override("focus", _make_focus_ring())
	header.pressed.connect(_on_row_pressed.bind(ROW_TOURISM))
	row.add_child(header)

	var detail := Label.new()
	detail.name = "TourismDetail"
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail.add_theme_font_size_override("font_size", 12)
	detail.add_theme_color_override("font_color", DETAIL_COLOR)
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


## The hints section is appended after the three density rows so their indices,
## the existing focus order, and the demand-panel contract stay unchanged.
func _build_hints_section() -> void:
	var section := VBoxContainer.new()
	section.name = "DemandHintsSection"
	section.add_theme_constant_override("separation", 0)
	add_child(section)

	_hints_header = Button.new()
	_hints_header.name = "DemandHintsHeader"
	_hints_header.focus_mode = Control.FOCUS_ALL
	_hints_header.flat = true
	_hints_header.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_hints_header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hints_header.custom_minimum_size = Vector2(0.0, 22.0)
	_hints_header.add_theme_font_size_override("font_size", 13)
	_hints_header.add_theme_color_override("font_color", TEXT_COLOR)
	_hints_header.add_theme_color_override("font_focus_color", TEXT_COLOR)
	_hints_header.add_theme_color_override("font_hover_color", TEXT_COLOR)
	_hints_header.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	_hints_header.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
	_hints_header.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
	_hints_header.add_theme_stylebox_override("focus", _make_focus_ring())
	_hints_header.pressed.connect(_press_hints)
	section.add_child(_hints_header)
	_rows.append(_hints_header)

	_hints_legend = Label.new()
	_hints_legend.name = "DemandHintsLegend"
	_hints_legend.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hints_legend.add_theme_font_size_override("font_size", 12)
	_hints_legend.add_theme_color_override("font_color", DETAIL_COLOR)
	_hints_legend.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hints_legend.focus_mode = Control.FOCUS_NONE
	section.add_child(_hints_legend)

	_hints_reason = Label.new()
	_hints_reason.name = "DemandHintsReason"
	_hints_reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hints_reason.add_theme_font_size_override("font_size", 12)
	_hints_reason.add_theme_color_override("font_color", TEXT_COLOR)
	_hints_reason.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hints_reason.focus_mode = Control.FOCUS_NONE
	section.add_child(_hints_reason)


func _ready() -> void:
	# Paths are only absolute once the section is inside the dashboard tree.
	_wire_focus_ring()


## The Waste section is appended after the hints row so the original rows and
## their focus indices stay unchanged. Three plain rows report landfill fill,
## mean home hygiene, and blocked landfill count from `waste_state()`.
func _build_waste_section() -> void:
	var section := VBoxContainer.new()
	section.name = "WasteSection"
	section.add_theme_constant_override("separation", 0)
	add_child(section)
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
		header.add_theme_font_size_override("font_size", 13)
		header.add_theme_color_override("font_color", TEXT_COLOR)
		header.add_theme_color_override("font_focus_color", TEXT_COLOR)
		header.add_theme_color_override("font_hover_color", TEXT_COLOR)
		header.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		header.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
		header.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
		header.add_theme_stylebox_override("focus", _make_focus_ring())
		header.pressed.connect(_on_row_pressed.bind(key))
		row.add_child(header)

		var detail := Label.new()
		detail.name = "%sDetail" % str(key).to_pascal_case()
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.add_theme_font_size_override("font_size", 12)
		detail.add_theme_color_override("font_color", DETAIL_COLOR)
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


## Feed the live `waste_state()` dictionary. The section only formats it; no
## world, simulation, or save write is reachable from here.
func set_waste_state(state: Dictionary) -> void:
	_waste_state = state.duplicate()
	_refresh_waste()


## Feed the live `crime_state()` dictionary. The row only formats it.
func set_crime_state(state: Dictionary) -> void:
	_crime_state = state.duplicate()
	_refresh_safety()


## Feed the live `tourism_state()` dictionary. The row only formats it.
func set_tourism_state(state: Dictionary) -> void:
	_tourism_state = state.duplicate()
	_refresh_tourism()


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


## Feed the overlay state `demand_hints.gd` returns. The section stores a copy
## and only formats it, so nothing here can mutate the world.
func set_hints_state(state: Dictionary) -> void:
	_hints_state = state.duplicate()
	_refresh_hints()


## Rewrite the rows from live bridge dictionaries. Returns the status of each
## row for callers and the smoke. Unknown or zeroed data stays `—`.
func refresh(city: Dictionary, utilities: Dictionary, health := {}, crime := {}, tourism = null) -> Dictionary:
	if tourism is Dictionary:
		_tourism_state = (tourism as Dictionary).duplicate()
	_refresh_titles()
	_refresh_housing(city)
	_refresh_jobs(city)
	_refresh_utilities(utilities)
	_refresh_education(city)
	_refresh_health(health)
	_crime_state = crime.duplicate()
	_refresh_safety()
	_refresh_hints()
	_refresh_waste()
	_refresh_tourism()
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


## Handle the four pad actions the section owns. The host closes the dashboard
## on `ui_cancel`; the section leaves it unhandled so the normal back gesture
## still works. Other pad actions fall through to the world build loop.
func handle_pad(action: String) -> bool:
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


func _make_focus_ring() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = FOCUS_FILL
	ring.border_color = FOCUS_BORDER
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	return ring


func _refresh_titles() -> void:
	if _i18n == null:
		return
	_title.text = _t("base.ui.demand.title", "Demand & capacity")
	_title.accessibility_name = _t("base.ui.demand.a11y.name", "Demand and capacity")
	for key in ROW_KEYS:
		var header: Button = _by_key[key]["header"]
		header.accessibility_name = _empty_a11y_name(key)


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
	for kind in kinds:
		var demand := _float(utilities, "%s_demand" % kind)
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


func _set_row(key: String, title: String, state: String, detail: String, unit: String) -> void:
	var entry: Dictionary = _by_key[key]
	var header: Button = entry["header"]
	var status := _status_label(state)
	var header_text := "%s · %s · %s" % [title, status, _unit_short(key)]
	header.text = header_text
	(entry["detail"] as Label).text = detail
	_statuses[key] = state
	_texts[key] = header_text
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
