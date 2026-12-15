extends Control

## Read-only citizen detail card for one selected resident (docs/100 B-27).
##
## The world supplies one state dictionary built from bridge reads:
## `named_citizens_for` (identity, slot, age, employment), the movement payload
## (route leg and progress), and `population_state().households` (needs,
## happiness, commute). This node never calls the bridge and never mutates a
## citizen, household, economy, placement, or save.
##
## A field the current state cannot supply renders `—` plus a reason. The reason
## is a localization key from `state.missing[field]`; the card never invents a
## value for an absent field.
##
## Presentation only: `show_state` opens it, `refresh` updates an open card, and
## `close` hides it. `focus_panel` moves pad/keyboard focus to the Close button;
## `handle_action("ui_cancel")` releases that focus. The world owns the Esc/B
## close-and-return-to-world path.
##
## Reduced motion: `open()` runs its short fade through `UiMotion`, so the
## setting makes the reveal instant and records `last_reveal_instant`.

const UiMotion = preload("res://ui_motion.gd")
const WorldI18n = preload("res://world_i18n.gd")

const PANEL_WIDTH := 392.0
const SIDE_MARGIN := 16.0
const TOP_OFFSET := 72.0
const BOTTOM_MARGIN := 128.0
const OPEN_SECONDS := 0.12
const A11Y_DESCRIPTION_MAX := 200
const NOT_AVAILABLE := "—"

## Fixed rows, in display order. The field id is also the `state.missing` key
## and the smoke lookup key.
const ROWS := [
	{"id": "name", "key": "base.ui.citizen_detail.row.name", "fallback": "Name"},
	{"id": "age", "key": "base.ui.citizen_detail.row.age", "fallback": "Age"},
	{"id": "home", "key": "base.ui.citizen_detail.row.home", "fallback": "Home"},
	{"id": "workplace", "key": "base.ui.citizen_detail.row.workplace", "fallback": "Workplace"},
	{"id": "activity", "key": "base.ui.citizen_detail.row.activity", "fallback": "Activity"},
	{"id": "needs", "key": "base.ui.citizen_detail.row.needs", "fallback": "Needs"},
	{"id": "happiness", "key": "base.ui.citizen_detail.row.happiness", "fallback": "Happiness"},
	{"id": "commute", "key": "base.ui.citizen_detail.row.commute", "fallback": "Commute"},
]

signal closed

var _i18n
var _open := false
var _last_reveal_instant := true
var _state: Dictionary = {}
var _row_widgets: Dictionary = {}
var _row_values: Dictionary = {}
var _row_missing: Dictionary = {}

var _panel: PanelContainer
var _title: Label
var _heading: Label
var _rows_box: VBoxContainer
var _close_button: Button
var _hint: Label


func _ready() -> void:
	if _i18n == null:
		_i18n = WorldI18n.new()
	_build_ui()
	_apply_labels()
	visible = false


func configure(p_i18n = null) -> void:
	if p_i18n != null:
		_i18n = p_i18n
	if _title != null:
		_apply_labels()
		_apply_state()


# --- ui --------------------------------------------------------------------

func _build_ui() -> void:
	name = "CitizenDetail"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# The root is a transparent pass-through: clicks outside the card still reach
	# the world. Only the card itself stops pointer input.
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.anchor_left = 0.0
	_panel.anchor_right = 0.0
	_panel.anchor_top = 0.0
	_panel.anchor_bottom = 1.0
	_panel.offset_left = SIDE_MARGIN
	_panel.offset_right = SIDE_MARGIN + PANEL_WIDTH
	_panel.offset_top = TOP_OFFSET
	_panel.offset_bottom = -BOTTOM_MARGIN
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.focus_mode = Control.FOCUS_NONE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.12, 0.94)
	style.border_color = Color(0.98, 0.78, 0.25, 0.62)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(12)
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 6)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.add_theme_font_size_override("font_size", 18)
	_title.add_theme_color_override("font_color", Color(0.98, 0.78, 0.25))
	column.add_child(_title)

	_heading = Label.new()
	_heading.name = "Heading"
	_heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_heading.add_theme_font_size_override("font_size", 14)
	column.add_child(_heading)

	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)

	_rows_box = VBoxContainer.new()
	_rows_box.name = "Rows"
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_box.add_theme_constant_override("separation", 6)
	scroll.add_child(_rows_box)

	for row_def in ROWS:
		var field := str(row_def["id"])
		var row := VBoxContainer.new()
		row.name = "Row_%s" % field
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_theme_constant_override("separation", 0)
		row.focus_mode = Control.FOCUS_NONE
		_rows_box.add_child(row)

		var line := HBoxContainer.new()
		line.name = "Line"
		line.add_theme_constant_override("separation", 8)
		row.add_child(line)

		var label := Label.new()
		label.name = "Label"
		label.custom_minimum_size = Vector2(118.0, 0.0)
		label.add_theme_font_size_override("font_size", 12)
		label.add_theme_color_override("font_color", Color(0.62, 0.68, 0.78))
		line.add_child(label)

		var value := Label.new()
		value.name = "Value"
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		value.add_theme_font_size_override("font_size", 13)
		line.add_child(value)

		var reason := Label.new()
		reason.name = "Reason"
		reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		reason.add_theme_font_size_override("font_size", 11)
		reason.add_theme_color_override("font_color", Color(0.72, 0.72, 0.66))
		reason.visible = false
		row.add_child(reason)

		_row_widgets[field] = {
			"row": row,
			"label": label,
			"value": value,
			"reason": reason,
		}
		_row_values[field] = NOT_AVAILABLE
		_row_missing[field] = false

	_close_button = Button.new()
	_close_button.name = "Close"
	_close_button.focus_mode = Control.FOCUS_ALL
	_close_button.custom_minimum_size = Vector2(0.0, 36.0)
	_close_button.pressed.connect(close)
	column.add_child(_close_button)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", 11)
	_hint.add_theme_color_override("font_color", Color(0.66, 0.72, 0.8))
	column.add_child(_hint)

	accessibility_name = "Citizen details"
	_panel.accessibility_name = "Citizen details"


func _apply_labels() -> void:
	if _panel == null:
		return
	_title.text = _t("base.ui.citizen_detail.title", "Citizen details")
	_close_button.text = _t("base.ui.citizen_detail.close", "Close")
	_close_button.accessibility_name = _close_button.text
	_close_button.accessibility_description = _bounded(
		_t("base.ui.citizen_detail.close_desc", "Close the citizen details and return to the world."))
	_hint.text = _t("base.ui.citizen_detail.hint", "E focus · Esc/B close")
	_hint.accessibility_name = _hint.text
	_hint.accessibility_description = _bounded(_hint.text)
	accessibility_name = _t("base.ui.citizen_detail.a11y.title", "Citizen details")
	_panel.accessibility_name = accessibility_name
	accessibility_description = _bounded(_t(
		"base.ui.citizen_detail.a11y.description",
		"Read-only resident identity, home, workplace, activity, and needs. E focuses; Esc or B closes."))
	_panel.accessibility_description = accessibility_description
	_title.accessibility_name = accessibility_name
	_title.accessibility_description = accessibility_description


# --- state -----------------------------------------------------------------

## Replace the state and open the panel. An empty state is a no-op.
func show_state(state: Dictionary) -> bool:
	if state.is_empty():
		return false
	_state = state.duplicate(true)
	_apply_state()
	return open()


## Update an open panel. A closed panel keeps its last snapshot until opened.
func refresh(state: Dictionary) -> void:
	if state.is_empty():
		return
	_state = state.duplicate(true)
	if _open:
		_apply_state()


func get_state() -> Dictionary:
	return _state.duplicate(true)


func _apply_state() -> void:
	if _title == null:
		return
	var id := int(_state.get("id", -1))
	var name_text := _row_text("name")
	_title.text = _t("base.ui.citizen_detail.title", "Citizen details")
	_heading.text = _t("base.ui.citizen_detail.subtitle", "#{id} · {name}", {
		"id": _int(id) if id >= 0 else NOT_AVAILABLE,
		"name": name_text,
	})
	_heading.accessibility_name = _heading.text
	_heading.accessibility_description = _bounded(_heading.text)

	for row_def in ROWS:
		var field := str(row_def["id"])
		var widgets: Dictionary = _row_widgets[field]
		var label: Label = widgets["label"]
		var value_label: Label = widgets["value"]
		var reason_label: Label = widgets["reason"]
		var row: VBoxContainer = widgets["row"]
		var value := _row_text(field)
		var reason := _reason(field)
		var missing := value == NOT_AVAILABLE or value.strip_edges().is_empty()
		if missing and value.strip_edges().is_empty():
			value = NOT_AVAILABLE
		_row_values[field] = value
		_row_missing[field] = missing
		label.text = _t(str(row_def["key"]), str(row_def["fallback"]))
		value_label.text = value
		reason_label.text = reason
		reason_label.visible = missing and reason != ""
		row.accessibility_name = _bounded("%s: %s" % [label.text, value])
		row.accessibility_description = _bounded(
			reason if missing and reason != "" else row.accessibility_name)
		label.accessibility_name = label.text
		label.accessibility_description = row.accessibility_description
		value_label.accessibility_name = value
		value_label.accessibility_description = row.accessibility_description
		reason_label.accessibility_name = _t(
			"base.ui.citizen_detail.a11y.reason", "Reason")
		reason_label.accessibility_description = _bounded(reason)


func _row_text(field: String) -> String:
	if field == "name":
		var value := str(_state.get("name", "")).strip_edges()
		return value if value != "" else NOT_AVAILABLE
	if field == "age":
		if not _state.has("age_years"):
			return NOT_AVAILABLE
		return _t("base.ui.citizen_detail.age_value", "{years} years", {
			"years": _int(int(_state.get("age_years", 0))),
		})
	if field == "home":
		var value := str(_state.get("home", "")).strip_edges()
		return value if value != "" else NOT_AVAILABLE
	if field == "workplace":
		var value := str(_state.get("workplace", "")).strip_edges()
		if value == "":
			return NOT_AVAILABLE
		var parts: Array[String] = []
		var workplace_id := int(_state.get("workplace_id", -1))
		if workplace_id >= 0:
			parts.append(_t("base.ui.citizen_detail.workplace_name_id", "{workplace} (#{id})", {
				"workplace": value,
				"id": _int(workplace_id),
			}))
		else:
			parts.append(value)
		var slot := int(_state.get("job_slot", -1))
		if slot >= 0:
			parts.append(_t("base.ui.citizen_detail.slot_value", "slot {slot}", {
				"slot": _int(slot),
			}))
		var industry := str(_state.get("industry", "")).strip_edges()
		if industry != "":
			parts.append(industry)
		return " · ".join(parts)
	if field == "activity":
		if bool(_state.get("absent", false)):
			return _t("base.ui.citizen_detail.absent", "Absent")
		var activity = _state.get("activity", null)
		if not (activity is Dictionary) or (activity as Dictionary).is_empty():
			return NOT_AVAILABLE
		var entry: Dictionary = activity
		var leg := str(entry.get("leg", ""))
		var leg_text := _t("base.ui.citizen_detail.leg.unknown", "On route")
		if leg == "outbound":
			leg_text = _t("base.ui.citizen_detail.leg.outbound", "To work")
		elif leg == "return":
			leg_text = _t("base.ui.citizen_detail.leg.return", "Going home")
		if not entry.has("progress"):
			return leg_text
		var progress := clampf(float(entry.get("progress", 0.0)), 0.0, 1.0)
		return _t("base.ui.citizen_detail.activity_line", "{leg} · {progress}%", {
			"leg": leg_text,
			"progress": _int(roundi(progress * 100.0)),
		})
	if field == "needs":
		var needs = _state.get("needs", null)
		if not (needs is Dictionary) or (needs as Dictionary).is_empty():
			return NOT_AVAILABLE
		var entry: Dictionary = needs
		return _t(
			"base.ui.citizen_detail.needs_line",
			"Food {food}% · water {water}% · rest {rest}%",
			{
				"food": _int(roundi(clampf(float(entry.get("food", 0.0)), 0.0, 1.0) * 100.0)),
				"water": _int(roundi(clampf(float(entry.get("water", 0.0)), 0.0, 1.0) * 100.0)),
				"rest": _int(roundi(clampf(float(entry.get("rest", 0.0)), 0.0, 1.0) * 100.0)),
			})
	if field == "happiness":
		if not _state.has("happiness"):
			return NOT_AVAILABLE
		return _t("base.ui.citizen_detail.happiness_value", "{value}%", {
			"value": _int(roundi(clampf(float(_state.get("happiness", 0.0)), 0.0, 1.0) * 100.0)),
		})
	if field == "commute":
		if not _state.has("commute_m"):
			return NOT_AVAILABLE
		var distance := _float(maxf(float(_state.get("commute_m", 0.0)), 0.0), 0)
		if _state.has("commute_s"):
			return _t("base.ui.citizen_detail.commute_time_value", "{distance} m · {time} s", {
				"distance": distance,
				"time": _float(maxf(float(_state.get("commute_s", 0.0)), 0.0), 0),
			})
		return _t("base.ui.citizen_detail.commute_value", "{distance} m", {
			"distance": distance,
		})
	return NOT_AVAILABLE


func _reason(field: String) -> String:
	var missing: Dictionary = _state.get("missing", {})
	var key := str(missing.get(field, ""))
	if key != "":
		return _bounded(_t(key, _fallback_reason(key)))
	if _row_text(field) == NOT_AVAILABLE:
		return _bounded(_t(
			"base.ui.citizen_detail.missing.generic",
			"No value is reported for this field in the current state."))
	return ""


func _fallback_reason(_key: String) -> String:
	# The table owns every key this card emits; this path keeps a missing or
	# malformed bridge key honest instead of printing `!key!`.
	return "No value is reported for this field in the current state."


# --- open/close ------------------------------------------------------------

func is_open() -> bool:
	return _open


## Show the card. Reduced motion makes the fade instant.
func open() -> bool:
	if _open:
		return false
	_apply_labels()
	_apply_state()
	_open = true
	visible = true
	_last_reveal_instant = UiMotion.duration(OPEN_SECONDS) <= 0.0
	if _last_reveal_instant:
		_panel.modulate.a = 1.0
	else:
		UiMotion.fade_in(_panel, OPEN_SECONDS)
	return true


## Hide and release focus. The world owns returning focus to the build strip.
func close() -> bool:
	if not _open:
		return false
	_open = false
	visible = false
	release_focus()
	closed.emit()
	return true


func last_reveal_instant() -> bool:
	return _last_reveal_instant


# --- focus/input -----------------------------------------------------------

## Focus the Close button so Tab/D-pad can reach the card controls.
func focus_panel() -> bool:
	if not _open or not visible:
		return false
	_close_button.grab_focus()
	return focus_inside()


func focus_inside() -> bool:
	return _close_button != null and _close_button.has_focus()


func focus_owner_path() -> String:
	var owner := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	return "" if owner == null else str(owner.get_path())


## Esc/B while the card owns focus releases it without closing; the world's
## Esc/B path closes the card and returns focus to the world.
func handle_action(action: String) -> bool:
	if not _open:
		return false
	if action == "ui_cancel" and focus_inside():
		release_focus()
		return true
	return false


# --- smoke interface -------------------------------------------------------

func title_text() -> String:
	return _title.text if _title != null else ""


func heading_text() -> String:
	return _heading.text if _heading != null else ""


func close_text() -> String:
	return _close_button.text if _close_button != null else ""


func hint_text() -> String:
	return _hint.text if _hint != null else ""


func row_value(field: String) -> String:
	return str(_row_values.get(field, NOT_AVAILABLE))


func row_reason(field: String) -> String:
	var widgets: Dictionary = _row_widgets.get(field, {})
	var reason: Label = widgets.get("reason", null)
	return str(reason.text) if reason != null else ""


func row_missing(field: String) -> bool:
	return bool(_row_missing.get(field, false))


func row_order() -> PackedStringArray:
	var fields := PackedStringArray()
	for row_def in ROWS:
		fields.append(str(row_def["id"]))
	return fields


func accessibility_snapshot() -> Dictionary:
	var rows: Array = []
	for row_def in ROWS:
		var field := str(row_def["id"])
		var widgets: Dictionary = _row_widgets.get(field, {})
		var row: VBoxContainer = widgets.get("row", null)
		rows.append({
			"id": field,
			"value": row_value(field),
			"missing": row_missing(field),
			"reason": row_reason(field),
			"name": row.accessibility_name if row != null else "",
			"description": row.accessibility_description if row != null else "",
		})
	return {
		"title": {
			"name": accessibility_name,
			"description": accessibility_description,
		},
		"heading": {
			"name": _heading.accessibility_name if _heading != null else "",
			"description": _heading.accessibility_description if _heading != null else "",
		},
		"close": {
			"name": _close_button.accessibility_name if _close_button != null else "",
			"description": _close_button.accessibility_description if _close_button != null else "",
		},
		"rows": rows,
	}


# --- helpers ---------------------------------------------------------------

func _t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(params)
	var value := str(_i18n.t(key, params))
	if value.begins_with("!") and value.ends_with("!"):
		return fallback.format(params)
	return value


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_DESCRIPTION_MAX:
		return trimmed.substr(0, A11Y_DESCRIPTION_MAX).strip_edges()
	return trimmed


func _int(value: int) -> String:
	return _i18n.format_int(value) if _i18n != null else str(value)


func _float(value: float, decimals: int) -> String:
	return _i18n.format_float(value, decimals) if _i18n != null else str(value)
