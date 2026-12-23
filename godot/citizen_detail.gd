extends Control

## Read-only citizen detail card for one selected resident (docs/100 B-27,
## B-88).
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
## Action buttons focus the Mayor camera on the resolved home or workplace
## placement. The card only knows the ids and disabled reasons the world put in
## the state; pressing an enabled action emits `focus_requested(target, id)`
## and the world re-checks the live placement before moving the camera. The card
## stays open and keeps showing live state.
##
## Presentation only: `show_state` opens it, `refresh` updates an open card, and
## `close` hides it. `focus_panel` moves pad/keyboard focus to the Close button;
## `handle_action("ui_cancel")` releases that focus. The world owns the Esc/B
## close-and-return-to-world path.
##
## Copy / Export TSV are focusable read-only actions available while the card is
## open with a modeled resident. They export the full fixed resident model as
## deterministic localized TSV (summary lines + six columns) to the clipboard or
## atomically to `user://exports/citizen_detail.tsv`; they never move the camera,
## emit focus requests, or mutate any store/save/checksum.
##
## Reduced motion: `open()` runs its short fade through `UiMotion`, so the
## setting makes the reveal instant and records `last_reveal_instant`.

const UiMotion = preload("res://ui_motion.gd")
const WorldI18n = preload("res://world_i18n.gd")
const Design = preload("res://ui_theme.gd")

const PANEL_WIDTH := 392.0
const SIDE_MARGIN := 16.0
const TOP_OFFSET := 72.0
const BOTTOM_MARGIN := 128.0
const OPEN_SECONDS := 0.12
const A11Y_DESCRIPTION_MAX := 200
const A11Y_LIVE_MAX := 120
const A11Y_NAME_MAX := 120
const A11Y_STATUS_MAX := 160
## `Control.accessibility_live` values (Godot 4.7 exposes the property but not
## named enum constants).
const A11Y_LIVE_POLITE := 1
const NOT_AVAILABLE := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "citizen_detail.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
## Fixed export row order (Section, Field) for one modeled resident:
## Identity: Resident ID, Name, Age, Resident slot, State, Employment;
## Home: Home, Home placement ID; Workplace: Workplace, Workplace placement ID,
## Job slot, Industry; Activity: Activity leg, Activity progress;
## Needs: Food, Water, Rest; Wellbeing: Happiness;
## Commute: Commute distance, Commute time.
const EXPORT_COLUMN_KEYS := [
	["base.ui.citizen_detail.export.column.section", "Section"],
	["base.ui.citizen_detail.export.column.field", "Field"],
	["base.ui.citizen_detail.export.column.value", "Value"],
	["base.ui.citizen_detail.export.column.unit", "Unit/Status"],
	["base.ui.citizen_detail.export.column.reason", "Reason"],
	["base.ui.citizen_detail.export.column.missing", "Missing"],
]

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

## Camera-focus actions, in focus/Tab order before Close. The field id matches
## the `home_id`/`workplace_id` state keys and `action_missing`.
const ACTIONS := [
	{
		"id": "home",
		"button": "FocusHome",
		"label_key": "base.ui.citizen_detail.action.focus_home",
		"label_fallback": "Focus home",
		"desc_key": "base.ui.citizen_detail.action.focus_home_desc",
		"desc_fallback": "Move the Mayor camera to this resident's home.",
	},
	{
		"id": "workplace",
		"button": "FocusWorkplace",
		"label_key": "base.ui.citizen_detail.action.focus_workplace",
		"label_fallback": "Focus workplace",
		"desc_key": "base.ui.citizen_detail.action.focus_workplace_desc",
		"desc_fallback": "Move the Mayor camera to this resident's workplace.",
	},
]

signal closed
signal focus_requested(target: String, placement_id: int)

var _i18n
var _open := false
var _last_reveal_instant := true
var _state: Dictionary = {}
var _row_widgets: Dictionary = {}
var _row_values: Dictionary = {}
var _row_missing: Dictionary = {}
var _action_widgets: Dictionary = {}

var _panel: PanelContainer
var _title: Label
var _heading: Label
var _rows_box: VBoxContainer
var _actions_box: VBoxContainer
var _actions_title: Label
var _copy_button: Button
var _export_button: Button
var _close_button: Button
var _hint: Label
var _status_a11y: Label
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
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


func _ready() -> void:
	if _i18n == null:
		_i18n = WorldI18n.new()
	_build_ui()
	_apply_labels()
	_apply_actions()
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
	Design.apply_panel(_panel)
	add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", Design.SPACE_S)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	_title.add_theme_color_override("font_color", Design.TEXT)
	column.add_child(_title)

	_heading = Label.new()
	_heading.name = "Heading"
	_heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_heading.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_heading.add_theme_color_override("font_color", Design.TEXT)
	column.add_child(_heading)

	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)

	_rows_box = VBoxContainer.new()
	_rows_box.name = "Rows"
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_box.add_theme_constant_override("separation", Design.SPACE_XS)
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
		line.add_theme_constant_override("separation", Design.SPACE_S)
		row.add_child(line)

		var label := Label.new()
		label.name = "Label"
		label.custom_minimum_size = Vector2(118.0, 0.0)
		label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
		label.add_theme_color_override("font_color", Design.TEXT_MUTED)
		line.add_child(label)

		var value := Label.new()
		value.name = "Value"
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		value.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		value.add_theme_color_override("font_color", Design.TEXT)
		line.add_child(value)

		var reason := Label.new()
		reason.name = "Reason"
		reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		reason.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
		reason.add_theme_color_override("font_color", Design.TEXT_MUTED)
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

	_actions_box = VBoxContainer.new()
	_actions_box.name = "Actions"
	_actions_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_actions_box.add_theme_constant_override("separation", Design.SPACE_XS)
	column.add_child(_actions_box)

	_actions_title = Label.new()
	_actions_title.name = "ActionsTitle"
	Design.section_label(_actions_title)
	_actions_box.add_child(_actions_title)

	for action_def in ACTIONS:
		var field := str(action_def["id"])
		var action_row := VBoxContainer.new()
		action_row.name = "Action_%s" % field
		action_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		action_row.add_theme_constant_override("separation", 0)
		action_row.focus_mode = Control.FOCUS_NONE
		_actions_box.add_child(action_row)

		var button := Button.new()
		button.name = str(action_def["button"])
		button.focus_mode = Control.FOCUS_ALL
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size = Vector2(0.0, 32.0)
		_apply_button_style(button)
		button.pressed.connect(_on_action_pressed.bind(field))
		action_row.add_child(button)

		var action_reason := Label.new()
		action_reason.name = "Reason"
		action_reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		action_reason.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
		action_reason.add_theme_color_override("font_color", Design.TEXT_MUTED)
		action_reason.visible = false
		action_row.add_child(action_reason)

		_action_widgets[field] = {
			"row": action_row,
			"button": button,
			"reason": action_reason,
		}

	_copy_button = _make_export_button("Copy", "Copy")
	_actions_box.add_child(_copy_button)
	_export_button = _make_export_button("Export TSV", "Export")
	_actions_box.add_child(_export_button)

	_close_button = Button.new()
	_close_button.name = "Close"
	_close_button.focus_mode = Control.FOCUS_ALL
	_close_button.custom_minimum_size = Vector2(0.0, 36.0)
	_apply_button_style(_close_button, Design.BUTTON_SECONDARY, Design.TYPE_BODY)
	_close_button.pressed.connect(close)
	column.add_child(_close_button)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	_hint.add_theme_color_override("font_color", Design.TEXT_MUTED)
	column.add_child(_hint)

	# Zero-alpha polite live region on the card root: action focus and refusal
	# feedback reaches a screen reader without adding visible chrome.
	_status_a11y = Label.new()
	_status_a11y.name = "CitizenDetailA11y"
	_status_a11y.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_status_a11y.custom_minimum_size = Vector2(1.0, 1.0)
	_status_a11y.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_a11y.focus_mode = Control.FOCUS_NONE
	_status_a11y.accessibility_live = A11Y_LIVE_POLITE
	add_child(_status_a11y)

	accessibility_name = "Citizen details"
	_panel.accessibility_name = "Citizen details"


func _make_export_button(fallback: String, node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = fallback
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size = Vector2(0.0, 30.0)
	_apply_button_style(button)
	button.visible = false
	button.disabled = true
	button.pressed.connect(_on_copy_pressed if node_name == "Copy" else _on_export_pressed)
	return button


## One design-system button preset: surface, border, disabled palette, and the
## 2 px focus ring (docs/13 §7). The card lives under a CanvasLayer, so it
## cannot rely on the root theme and applies the preset explicitly.
func _apply_button_style(button: Button, kind: String = Design.BUTTON_SECONDARY,
		font_size: int = Design.TYPE_SMALL) -> void:
	if button == null:
		return
	var styles := Design.button_styles(kind)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(kind)
	for item in colors:
		button.add_theme_color_override(item, colors[item])
	button.add_theme_font_size_override("font_size", font_size)


func _apply_labels() -> void:
	if _panel == null:
		return
	_title.text = _t("base.ui.citizen_detail.title", "Citizen details")
	_close_button.text = _t("base.ui.citizen_detail.close", "Close")
	_close_button.accessibility_name = _close_button.text
	_close_button.accessibility_description = _bounded(
		_t("base.ui.citizen_detail.close_desc", "Close the citizen details and return to the world."))
	_hint.text = _t(
		"base.ui.citizen_detail.hint", "Tab/D-pad actions · E focus · Esc/B close")
	_hint.accessibility_name = _hint.text
	_hint.accessibility_description = _bounded(_hint.text)
	_actions_title.text = _t("base.ui.citizen_detail.actions.title", "Actions")
	_actions_title.accessibility_name = _actions_title.text
	_actions_title.accessibility_description = _bounded(_actions_title.text)
	_status_a11y.accessibility_name = _t(
		"base.ui.citizen_detail.a11y.live", "Citizen action announcements")
	_status_a11y.accessibility_description = _bounded_live(_t(
		"base.ui.citizen_detail.a11y.live_desc",
		"Camera focus and copy/export feedback for the selected resident."))
	if _copy_button != null:
		_copy_button.text = _t(
			"base.ui.citizen_detail.action.copy", "Copy")
		_copy_button.accessibility_name = _bounded_name(_copy_button.text)
		_copy_button.accessibility_description = _bounded(_t(
			"base.ui.citizen_detail.action.copy_desc",
			"Copy the resident card as TSV."))
	if _export_button != null:
		_export_button.text = _t(
			"base.ui.citizen_detail.action.export", "Export TSV")
		_export_button.accessibility_name = _bounded_name(_export_button.text)
		_export_button.accessibility_description = _bounded(_t(
			"base.ui.citizen_detail.action.export_desc",
			"Save the resident card as a TSV file."))
	accessibility_name = _t("base.ui.citizen_detail.a11y.title", "Citizen details")
	_panel.accessibility_name = accessibility_name
	accessibility_description = _bounded(_t(
		"base.ui.citizen_detail.a11y.description",
		"Read-only resident details. Focus actions move the camera; E focuses; Esc or B closes."))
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

	_apply_actions()


func _apply_actions() -> void:
	if _actions_box == null:
		return
	var previous_owner = null
	if _open and is_inside_tree() and get_viewport() != null:
		previous_owner = get_viewport().gui_get_focus_owner()
	var action_missing = _state.get("action_missing", {})
	if not (action_missing is Dictionary):
		action_missing = {}
	for action_def in ACTIONS:
		var field := str(action_def["id"])
		var widgets: Dictionary = _action_widgets[field]
		var button: Button = widgets["button"]
		var reason_label: Label = widgets["reason"]
		var id := _action_id(field)
		var reason_key := str(action_missing.get(field, ""))
		var enabled := id >= 0 and reason_key == ""
		var reason := ""
		if not enabled:
			if reason_key == "":
				reason_key = "base.ui.citizen_detail.action.focus_unavailable"
			reason = _action_reason_text(reason_key)
		button.text = _t(str(action_def["label_key"]), str(action_def["label_fallback"]))
		button.disabled = not enabled
		button.focus_mode = Control.FOCUS_ALL if enabled else Control.FOCUS_NONE
		button.accessibility_name = _bounded(button.text)
		var description := reason if not enabled and reason != "" else _t(
			str(action_def["desc_key"]), str(action_def["desc_fallback"]))
		button.accessibility_description = _bounded(description)
		reason_label.text = reason
		reason_label.visible = not enabled and reason != ""
		reason_label.accessibility_name = _t(
			"base.ui.citizen_detail.a11y.reason", "Reason")
		reason_label.accessibility_description = _bounded(reason)
	_apply_export_actions()
	_wire_action_focus()
	# A refresh can disable the button that held focus. Keep focus inside the
	# open card by returning it to Close instead of stranding the pad user.
	if previous_owner != null and is_instance_valid(previous_owner) \
			and _open and visible:
		var still_focusable: bool = previous_owner.focus_mode != Control.FOCUS_NONE \
			and previous_owner.is_visible_in_tree()
		if not still_focusable:
			_close_button.grab_focus()


func _apply_export_actions() -> void:
	if _copy_button == null or _export_button == null:
		return
	var ready := _open and _has_model()
	for button in [_copy_button, _export_button]:
		button.visible = ready
		button.disabled = not ready
		button.focus_mode = Control.FOCUS_ALL if ready else Control.FOCUS_NONE
		if not ready and button.has_focus():
			button.release_focus()


func _wire_action_focus() -> void:
	var ring: Array[Control] = []
	var clear_buttons: Array[Control] = []
	for action_def in ACTIONS:
		var field := str(action_def["id"])
		var widgets: Dictionary = _action_widgets.get(field, {})
		var button: Button = widgets.get("button", null)
		if button == null:
			continue
		clear_buttons.append(button)
		if not button.disabled and button.focus_mode != Control.FOCUS_NONE:
			ring.append(button)
	for button in [_copy_button, _export_button]:
		if button != null:
			clear_buttons.append(button)
			if button.visible and not button.disabled \
					and button.focus_mode != Control.FOCUS_NONE:
				ring.append(button)
	if _close_button != null:
		clear_buttons.append(_close_button)
		if _close_button.focus_mode != Control.FOCUS_NONE:
			ring.append(_close_button)
	for control in clear_buttons:
		control.focus_neighbor_top = NodePath()
		control.focus_neighbor_bottom = NodePath()
		control.focus_neighbor_left = NodePath()
		control.focus_neighbor_right = NodePath()
		control.focus_next = NodePath()
		control.focus_previous = NodePath()
	if _copy_button != null and _export_button != null \
			and ring.has(_copy_button) and ring.has(_export_button):
		_copy_button.focus_neighbor_left = _export_button.get_path()
		_copy_button.focus_neighbor_right = _export_button.get_path()
		_export_button.focus_neighbor_left = _copy_button.get_path()
		_export_button.focus_neighbor_right = _copy_button.get_path()
	if ring.size() <= 1:
		return
	for index in ring.size():
		var control: Control = ring[index]
		var previous: Control = ring[(index - 1 + ring.size()) % ring.size()]
		var next: Control = ring[(index + 1) % ring.size()]
		control.focus_neighbor_top = previous.get_path()
		control.focus_neighbor_bottom = next.get_path()
		control.focus_next = next.get_path()
		control.focus_previous = previous.get_path()
	# Preserve the existing Close ring edges checked by the original smoke:
	# Up/D-pad from Close still lands on the last Focus action when enabled.
	if _close_button != null and ring.has(_close_button):
		var work_button: Button = (_action_widgets.get("workplace", {}) as Dictionary).get("button", null)
		if work_button != null and ring.has(work_button):
			_close_button.focus_neighbor_top = work_button.get_path()


func _action_id(target: String) -> int:
	if target != "home" and target != "workplace":
		return -1
	return int(_state.get("%s_id" % target, -1))


func _action_reason_text(key: String) -> String:
	var fallback := "Focus unavailable."
	match key:
		"base.ui.citizen_detail.missing.no_home":
			fallback = "The selected home placement is no longer available."
		"base.ui.citizen_detail.missing.no_workplace":
			fallback = "No available workplace is assigned to this resident."
		"base.ui.citizen_detail.missing.no_job":
			fallback = "This resident has no job assignment."
		"base.ui.citizen_detail.action.no_center":
			fallback = "This placement has no map position."
	return _bounded(_t(key, fallback))


func _on_action_pressed(target: String) -> void:
	if not _open:
		return
	if not action_enabled(target):
		return
	var id := _action_id(target)
	if id < 0:
		return
	focus_requested.emit(target, id)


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
		if _valid_bool(_state.get("absent")) == true:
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
	_set_status_text("")
	_open = true
	visible = true
	_apply_actions()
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
	_apply_export_actions()
	_wire_action_focus()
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
	if _close_button != null and _close_button.has_focus():
		return true
	if _copy_button != null and _copy_button.has_focus():
		return true
	if _export_button != null and _export_button.has_focus():
		return true
	for action_def in ACTIONS:
		var widgets: Dictionary = _action_widgets.get(str(action_def["id"]), {})
		var button: Button = widgets.get("button", null)
		if button != null and button.has_focus():
			return true
	return false


func focus_owner_path() -> String:
	var owner := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	return "" if owner == null else str(owner.get_path())


## Focus one action button when it exists and is enabled (smoke entry point).
func focus_action(target: String) -> bool:
	if not _open or not visible:
		return false
	if target == "copy":
		return focus_copy()
	if target == "export":
		return focus_export()
	var widgets: Dictionary = _action_widgets.get(target, {})
	var button: Button = widgets.get("button", null)
	if button == null or button.disabled or button.focus_mode == Control.FOCUS_NONE:
		return false
	button.grab_focus()
	return button.has_focus()


## Simulate a click on an enabled action button (smoke entry point).
func press_action(target: String) -> bool:
	if target == "copy":
		if _copy_button == null or _copy_button.disabled or not _open:
			return false
		_copy_button.pressed.emit()
		return true
	if target == "export":
		if _export_button == null or _export_button.disabled or not _open:
			return false
		_export_button.pressed.emit()
		return true
	if not _open or not action_enabled(target):
		return false
	var widgets: Dictionary = _action_widgets.get(target, {})
	var button: Button = widgets.get("button", null)
	if button == null:
		return false
	button.pressed.emit()
	return true


## Activate whichever card control owns focus (keyboard Enter/Space or pad A).
func press_focused() -> bool:
	if not _open or not visible:
		return false
	var owner = get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if owner == null:
		return false
	if owner == _close_button:
		_close_button.pressed.emit()
		return true
	if owner == _copy_button:
		if _copy_button.disabled:
			return false
		_copy_button.pressed.emit()
		return true
	if owner == _export_button:
		if _export_button.disabled:
			return false
		_export_button.pressed.emit()
		return true
	for action_def in ACTIONS:
		var widgets: Dictionary = _action_widgets.get(str(action_def["id"]), {})
		var button: Button = widgets.get("button", null)
		if button != null and owner == button:
			if button.disabled:
				return false
			button.pressed.emit()
			return true
	return false


## Esc/B while the card owns focus releases it without closing; the world's
## Esc/B path closes the card and returns focus to the world.
func handle_action(action: String) -> bool:
	if not _open:
		return false
	if action == "ui_accept":
		return press_focused()
	if action == "ui_cancel" and focus_inside():
		release_focus()
		return true
	return false


# --- copy / export ---------------------------------------------------------

func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func focus_copy() -> bool:
	if _copy_button == null or not export_actions_available():
		return false
	_copy_button.grab_focus()
	return _copy_button.has_focus()


func focus_export() -> bool:
	if _export_button == null or not export_actions_available():
		return false
	_export_button.grab_focus()
	return _export_button.has_focus()


func export_focused_action() -> String:
	if _copy_button != null and _copy_button.has_focus():
		return "copy"
	if _export_button != null and _export_button.has_focus():
		return "export"
	return ""


func has_export_action_focus() -> bool:
	return export_focused_action() != ""


func export_actions_available() -> bool:
	return _open and visible and is_visible_in_tree() \
		and _copy_button != null and _copy_button.visible \
		and not _copy_button.disabled and _copy_button.focus_mode != Control.FOCUS_NONE \
		and _export_button != null and _export_button.visible \
		and not _export_button.disabled and _export_button.focus_mode != Control.FOCUS_NONE


func action_focus_neighbors_ok() -> bool:
	if _copy_button == null or _export_button == null:
		return false
	for button in [_copy_button, _export_button]:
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


func _switch_export_action(step: int) -> bool:
	if not export_actions_available():
		return false
	var actions: Array = [_copy_button, _export_button]
	var index := 0
	if _export_button.has_focus():
		index = 1
	var next := posmod(index + step, actions.size())
	(actions[next] as Button).grab_focus()
	return (actions[next] as Button).has_focus()


func _activate_export_action() -> bool:
	var focused := export_focused_action()
	if focused == "copy":
		copy_citizen_detail()
		return true
	if focused == "export":
		export_citizen_detail()
		return true
	return false


## Keyboard path for focused Copy/Export controls (Enter/Space/A, Left/Right)
## and Ctrl+C while the card owns focus.
func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if not _open or not visible:
		return false
	if ctrl and not shift and code == KEY_C:
		if not focus_inside():
			return false
		copy_citizen_detail()
		return true
	if not shift and not ctrl:
		if has_export_action_focus():
			if code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
				return _activate_export_action()
			if code == KEY_LEFT:
				return _switch_export_action(-1)
			if code == KEY_RIGHT:
				return _switch_export_action(1)
		if _close_button != null and _close_button.has_focus():
			if code == KEY_LEFT and export_actions_available():
				return focus_export()
			if code == KEY_RIGHT and export_actions_available():
				return focus_copy()
	return false


## Pad actions owned by the card controls: Left/Right switch Copy/Export,
## Accept activates the focused control, and Up/Down stay on the existing GUI
## focus-ring path for Close and the Focus actions.
func handle_pad(action: String) -> bool:
	if not _open or not visible:
		return false
	if has_export_action_focus():
		match action:
			"ui_left":
				return _switch_export_action(-1)
			"ui_right":
				return _switch_export_action(1)
			"ui_accept":
				return _activate_export_action()
			"ui_down":
				if _close_button != null:
					_close_button.grab_focus()
					return _close_button.has_focus()
			"ui_up":
				var work_button: Button = (_action_widgets.get("workplace", {}) as Dictionary).get("button", null)
				if work_button != null and not work_button.disabled \
						and work_button.focus_mode != Control.FOCUS_NONE:
					work_button.grab_focus()
					return work_button.has_focus()
		return false
	if _close_button != null and _close_button.has_focus() \
			and export_actions_available():
		if action == "ui_left":
			return focus_export()
		if action == "ui_right":
			return focus_copy()
	if action == "ui_accept":
		return press_focused()
	return false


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


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds; non-positive values restore defaults.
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


func _has_model() -> bool:
	return _valid_nonneg_int(_state.get("id")) != null


func _export_missing_status() -> String:
	if not _open:
		return "closed"
	if not visible or (is_inside_tree() and not is_visible_in_tree()):
		return "hidden"
	if _state.is_empty():
		return "empty"
	if not _has_model():
		return "unavailable"
	return ""


func _missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	var prefix := "base.ui.citizen_detail.copy_" if is_copy else "base.ui.citizen_detail.export_"
	var fallback := ""
	match status:
		"empty":
			fallback = "No resident details to copy." if is_copy else "No resident details to export."
		"closed":
			fallback = "Citizen card closed; nothing to copy." if is_copy else "Citizen card closed; nothing to export."
		"hidden":
			fallback = "Citizen details hidden; nothing to copy." if is_copy else "Citizen details hidden; nothing to export."
		_:
			fallback = "Citizen details unavailable; nothing to copy." if is_copy else "Citizen details unavailable; nothing to export."
	return _bounded_live(_t(prefix + status, fallback))


func export_columns() -> Array:
	var columns: Array = []
	for column in EXPORT_COLUMN_KEYS:
		columns.append(_t(str(column[0]), str(column[1])))
	return columns


func _valid_nonneg_int(value):
	if value is bool:
		return null
	if value is int:
		return value if value >= 0 else null
	if value is float and is_finite(value):
		if value >= 0.0 and floor(value) == value \
				and value <= 9007199254740992.0:
			return int(value)
	return null


func _valid_nonneg_float(value):
	if value is bool:
		return null
	if value is int:
		return float(value) if value >= 0 else null
	if value is float and is_finite(value) and value >= 0.0:
		return value
	return null


func _valid_unit_float(value):
	var parsed = _valid_nonneg_float(value)
	if parsed == null or float(parsed) > 1.0:
		return null
	return parsed


func _valid_string(value):
	if value is String or value is StringName:
		var text := str(value).strip_edges()
		return text if text != "" else null
	return null


func _valid_bool(value):
	if value is bool:
		return value
	return null


func _state_missing_key(field: String) -> String:
	var missing = _state.get("missing", {})
	if missing is Dictionary:
		var key = (missing as Dictionary).get(field, "")
		if key is String or key is StringName:
			var text := str(key)
			if text != "":
				return text
	return ""


func _export_cell(ok: bool, value_text: String, reason_key: String,
		reason_fallback: String, missing_field: String = "") -> Dictionary:
	if ok:
		return {"value": value_text, "reason": "", "missing": false}
	var fallback := _t(reason_key, reason_fallback)
	var reason := fallback
	if missing_field != "":
		var key := _state_missing_key(missing_field)
		if key != "":
			reason = _t(key, fallback)
	return {
		"value": NOT_AVAILABLE,
		"reason": _bounded(reason),
		"missing": true,
	}


func _export_row(section_key: String, section_fallback: String,
		field_key: String, field_fallback: String,
		cell: Dictionary, unit_text: String) -> Array:
	var missing := bool(cell.get("missing", false))
	return [
		_t(section_key, section_fallback),
		_t(field_key, field_fallback),
		str(cell.get("value", NOT_AVAILABLE)),
		unit_text,
		str(cell.get("reason", "")),
		_t(
			"base.ui.citizen_detail.export.missing.yes" if missing
				else "base.ui.citizen_detail.export.missing.no",
			"Yes" if missing else "No"),
	]


## Every modeled resident field in the documented fixed 20-row order above.
## Absent/invalid/non-finite/negative/wrong-type values render `—` with an
## explicit localized reason; nothing is fabricated and payload key order never
## affects the result.
func export_rows() -> Array:
	var rows: Array = []
	if not _has_model():
		return rows
	var id_v = _valid_nonneg_int(_state.get("id"))
	var name_v = _valid_string(_state.get("name"))
	var age_v = _valid_nonneg_int(_state.get("age_years"))
	var slot_v = _valid_nonneg_int(_state.get("slot"))
	var absent_v = _valid_bool(_state.get("absent"))
	var employed_v = _valid_bool(_state.get("employed"))
	var home_v = _valid_string(_state.get("home"))
	var home_id_v = _valid_nonneg_int(_state.get("home_id"))
	var workplace_v = _valid_string(_state.get("workplace"))
	var workplace_id_v = _valid_nonneg_int(_state.get("workplace_id"))
	var job_slot_v = _valid_nonneg_int(_state.get("job_slot"))
	var industry_v = _valid_string(_state.get("industry"))

	var activity_raw = _state.get("activity", null)
	var activity_dict = activity_raw if activity_raw is Dictionary \
		and not (activity_raw as Dictionary).is_empty() else null
	var absent_flag := absent_v != null and bool(absent_v)
	var leg_cell: Dictionary
	var progress_cell: Dictionary
	if absent_flag:
		leg_cell = {
			"value": _t("base.ui.citizen_detail.absent", "Absent"),
			"reason": "",
			"missing": false,
		}
		progress_cell = _export_cell(
			false, "", "base.ui.citizen_detail.export.reason.absent",
			"Resident is absent")
	elif activity_dict == null:
		leg_cell = _export_cell(
			false, "", "base.ui.citizen_detail.export.reason.activity_leg",
			"Activity leg unavailable", "activity")
		progress_cell = _export_cell(
			false, "", "base.ui.citizen_detail.export.reason.activity_progress",
			"Activity progress unavailable", "activity")
	else:
		var leg_raw = _valid_string(activity_dict.get("leg"))
		if leg_raw == null:
			leg_cell = _export_cell(
				false, "", "base.ui.citizen_detail.export.reason.activity_leg",
				"Activity leg unavailable", "activity")
		else:
			var leg_key := "base.ui.citizen_detail.leg.unknown"
			var leg_fb := "On route"
			if leg_raw == "outbound":
				leg_key = "base.ui.citizen_detail.leg.outbound"
				leg_fb = "To work"
			elif leg_raw == "return":
				leg_key = "base.ui.citizen_detail.leg.return"
				leg_fb = "Going home"
			leg_cell = {
				"value": _t(leg_key, leg_fb),
				"reason": "",
				"missing": false,
			}
		var progress_v = _valid_unit_float(activity_dict.get("progress"))
		if progress_v == null:
			progress_cell = _export_cell(
				false, "", "base.ui.citizen_detail.export.reason.activity_progress",
				"Activity progress unavailable", "activity")
		else:
			progress_cell = {
				"value": _int(roundi(float(progress_v) * 100.0)),
				"reason": "",
				"missing": false,
			}

	var needs_raw = _state.get("needs", null)
	var needs_dict = needs_raw if needs_raw is Dictionary \
		and not (needs_raw as Dictionary).is_empty() else null
	var needs_cells: Dictionary = {}
	for key in ["food", "water", "rest"]:
		var fallback_fb := "%s need unavailable" % key.capitalize()
		var reason_key := "base.ui.citizen_detail.export.reason.%s" % key
		if needs_dict == null:
			needs_cells[key] = _export_cell(
				false, "", reason_key, fallback_fb, "needs")
		else:
			var parsed = _valid_unit_float(needs_dict.get(key))
			if parsed == null:
				needs_cells[key] = _export_cell(
					false, "", reason_key, fallback_fb)
			else:
				needs_cells[key] = {
					"value": _int(roundi(float(parsed) * 100.0)),
					"reason": "",
					"missing": false,
				}

	var happiness_v = _valid_unit_float(_state.get("happiness"))
	var happiness_cell: Dictionary
	if happiness_v == null:
		happiness_cell = _export_cell(
			false, "", "base.ui.citizen_detail.export.reason.happiness",
			"Happiness unavailable", "happiness")
	else:
		happiness_cell = {
			"value": _int(roundi(float(happiness_v) * 100.0)),
			"reason": "",
			"missing": false,
		}

	var commute_m_v = _valid_nonneg_float(_state.get("commute_m"))
	var commute_s_v = _valid_nonneg_float(_state.get("commute_s"))
	var commute_cell: Dictionary
	if commute_m_v == null:
		commute_cell = _export_cell(
			false, "", "base.ui.citizen_detail.export.reason.commute_distance",
			"Commute distance unavailable", "commute")
	else:
		commute_cell = {
			"value": _float(float(commute_m_v), 0),
			"reason": "",
			"missing": false,
		}
	var commute_time_cell: Dictionary
	if commute_s_v == null:
		commute_time_cell = _export_cell(
			false, "", "base.ui.citizen_detail.export.reason.commute_time",
			"Commute time unavailable", "commute")
	else:
		commute_time_cell = {
			"value": _float(float(commute_s_v), 0),
			"reason": "",
			"missing": false,
		}

	var unit_id := _t("base.ui.citizen_detail.export.unit.id", "ID")
	var unit_years := _t("base.ui.citizen_detail.export.unit.years", "years")
	var unit_slot := _t("base.ui.citizen_detail.export.unit.slot", "slot")
	var unit_percent := _t("base.ui.citizen_detail.export.unit.percent", "%")
	var unit_meters := _t("base.ui.citizen_detail.export.unit.meters", "m")
	var unit_seconds := _t("base.ui.citizen_detail.export.unit.seconds", "s")
	var unit_status := _t("base.ui.citizen_detail.export.unit.status", "Status")

	var id_cell: Dictionary
	if id_v != null:
		id_cell = {"value": _int(int(id_v)), "reason": "", "missing": false}
	else:
		id_cell = _export_cell(false, "", "base.ui.citizen_detail.export.reason.id", "Resident ID unavailable")
	var name_cell: Dictionary
	if name_v != null:
		name_cell = {"value": name_v, "reason": "", "missing": false}
	else:
		name_cell = _export_cell(false, "", "base.ui.citizen_detail.export.reason.name", "Resident name unavailable", "name")
	var age_cell: Dictionary
	if age_v != null:
		age_cell = {"value": _int(int(age_v)), "reason": "", "missing": false}
	else:
		age_cell = _export_cell(false, "", "base.ui.citizen_detail.export.reason.age", "Resident age unavailable", "age")
	var slot_cell: Dictionary
	if slot_v != null:
		slot_cell = {"value": _int(int(slot_v)), "reason": "", "missing": false}
	else:
		slot_cell = _export_cell(false, "", "base.ui.citizen_detail.export.reason.slot", "Resident slot unavailable")
	var state_cell: Dictionary
	if absent_v != null:
		state_cell = {
			"value": _t(
				"base.ui.citizen_detail.export.state.absent" if bool(absent_v)
					else "base.ui.citizen_detail.export.state.present",
				"Absent" if bool(absent_v) else "Present"),
			"reason": "",
			"missing": false,
		}
	else:
		state_cell = _export_cell(false, "", "base.ui.citizen_detail.export.reason.state", "Absence state unavailable")
	var employed_cell: Dictionary
	if employed_v != null:
		employed_cell = {
			"value": _t(
				"base.ui.citizen_detail.export.employed" if bool(employed_v)
					else "base.ui.citizen_detail.export.unemployed",
				"Employed" if bool(employed_v) else "Unemployed"),
			"reason": "",
			"missing": false,
		}
	else:
		employed_cell = _export_cell(false, "", "base.ui.citizen_detail.export.reason.employed", "Employment state unavailable")
	var home_cell: Dictionary
	if home_v != null:
		home_cell = {"value": home_v, "reason": "", "missing": false}
	else:
		home_cell = _export_cell(false, "", "base.ui.citizen_detail.export.reason.home", "Home placement unavailable", "home")
	var home_id_cell: Dictionary
	if home_id_v != null:
		home_id_cell = {"value": _int(int(home_id_v)), "reason": "", "missing": false}
	else:
		home_id_cell = _export_cell(false, "", "base.ui.citizen_detail.export.reason.home_id", "Home placement ID unavailable")
	var workplace_cell: Dictionary
	if workplace_v != null:
		workplace_cell = {"value": workplace_v, "reason": "", "missing": false}
	else:
		workplace_cell = _export_cell(false, "", "base.ui.citizen_detail.export.reason.workplace", "Workplace unavailable", "workplace")
	var workplace_id_cell: Dictionary
	if workplace_id_v != null:
		workplace_id_cell = {"value": _int(int(workplace_id_v)), "reason": "", "missing": false}
	else:
		workplace_id_cell = _export_cell(false, "", "base.ui.citizen_detail.export.reason.workplace_id", "Workplace placement ID unavailable")
	var job_slot_cell: Dictionary
	if job_slot_v != null:
		job_slot_cell = {"value": _int(int(job_slot_v)), "reason": "", "missing": false}
	else:
		job_slot_cell = _export_cell(false, "", "base.ui.citizen_detail.export.reason.job_slot", "Job slot unavailable")
	var industry_cell: Dictionary
	if industry_v != null:
		industry_cell = {"value": industry_v, "reason": "", "missing": false}
	else:
		industry_cell = _export_cell(false, "", "base.ui.citizen_detail.export.reason.industry", "Industry unavailable")

	rows.append(_export_row("base.ui.citizen_detail.export.section.identity", "Identity", "base.ui.citizen_detail.export.field.id", "Resident ID", id_cell, unit_id))
	rows.append(_export_row("base.ui.citizen_detail.export.section.identity", "Identity", "base.ui.citizen_detail.export.field.name", "Name", name_cell, ""))
	rows.append(_export_row("base.ui.citizen_detail.export.section.identity", "Identity", "base.ui.citizen_detail.export.field.age", "Age", age_cell, unit_years))
	rows.append(_export_row("base.ui.citizen_detail.export.section.identity", "Identity", "base.ui.citizen_detail.export.field.slot", "Resident slot", slot_cell, unit_slot))
	rows.append(_export_row("base.ui.citizen_detail.export.section.identity", "Identity", "base.ui.citizen_detail.export.field.state", "State", state_cell, unit_status))
	rows.append(_export_row("base.ui.citizen_detail.export.section.identity", "Identity", "base.ui.citizen_detail.export.field.employed", "Employment", employed_cell, unit_status))
	rows.append(_export_row("base.ui.citizen_detail.export.section.home", "Home", "base.ui.citizen_detail.export.field.home", "Home", home_cell, ""))
	rows.append(_export_row("base.ui.citizen_detail.export.section.home", "Home", "base.ui.citizen_detail.export.field.home_id", "Home placement ID", home_id_cell, unit_id))
	rows.append(_export_row("base.ui.citizen_detail.export.section.workplace", "Workplace", "base.ui.citizen_detail.export.field.workplace", "Workplace", workplace_cell, ""))
	rows.append(_export_row("base.ui.citizen_detail.export.section.workplace", "Workplace", "base.ui.citizen_detail.export.field.workplace_id", "Workplace placement ID", workplace_id_cell, unit_id))
	rows.append(_export_row("base.ui.citizen_detail.export.section.workplace", "Workplace", "base.ui.citizen_detail.export.field.job_slot", "Job slot", job_slot_cell, unit_slot))
	rows.append(_export_row("base.ui.citizen_detail.export.section.workplace", "Workplace", "base.ui.citizen_detail.export.field.industry", "Industry", industry_cell, ""))
	rows.append(_export_row("base.ui.citizen_detail.export.section.activity", "Activity", "base.ui.citizen_detail.export.field.activity_leg", "Activity leg", leg_cell, unit_status))
	rows.append(_export_row("base.ui.citizen_detail.export.section.activity", "Activity", "base.ui.citizen_detail.export.field.activity_progress", "Activity progress", progress_cell, unit_percent))
	rows.append(_export_row("base.ui.citizen_detail.export.section.needs", "Needs", "base.ui.citizen_detail.export.field.food", "Food", needs_cells["food"], unit_percent))
	rows.append(_export_row("base.ui.citizen_detail.export.section.needs", "Needs", "base.ui.citizen_detail.export.field.water", "Water", needs_cells["water"], unit_percent))
	rows.append(_export_row("base.ui.citizen_detail.export.section.needs", "Needs", "base.ui.citizen_detail.export.field.rest", "Rest", needs_cells["rest"], unit_percent))
	rows.append(_export_row("base.ui.citizen_detail.export.section.wellbeing", "Wellbeing", "base.ui.citizen_detail.export.field.happiness", "Happiness", happiness_cell, unit_percent))
	rows.append(_export_row("base.ui.citizen_detail.export.section.commute", "Commute", "base.ui.citizen_detail.export.field.commute_distance", "Commute distance", commute_cell, unit_meters))
	rows.append(_export_row("base.ui.citizen_detail.export.section.commute", "Commute", "base.ui.citizen_detail.export.field.commute_time", "Commute time", commute_time_cell, unit_seconds))
	return rows


func _one_line(text: String) -> String:
	return text.replace("\r", " ").replace("\n", " ").replace("\t", " ")


func _export_summary_text(rows: Array) -> String:
	var id_text := NOT_AVAILABLE
	var id_v = _valid_nonneg_int(_state.get("id"))
	if id_v != null:
		id_text = "#" + _int(int(id_v))
	var name_text := NOT_AVAILABLE
	var name_v = _valid_string(_state.get("name"))
	if name_v != null:
		name_text = str(name_v)
	var age_text := NOT_AVAILABLE
	var age_v = _valid_nonneg_int(_state.get("age_years"))
	if age_v != null:
		age_text = _t(
			"base.ui.citizen_detail.age_value", "{years} years",
			{"years": _int(int(age_v))})
	return _t(
		"base.ui.citizen_detail.export.summary",
		"Citizen {id} — {name} · {age} · {rows} rows",
		{
			"id": id_text,
			"name": name_text,
			"age": age_text,
			"rows": _int(rows.size()),
		})


func _export_missing_summary_text(rows: Array) -> String:
	var missing_label := _t(
		"base.ui.citizen_detail.export.missing.yes", "Yes")
	var count := 0
	for row in rows:
		var cells: Array = row
		if cells.size() >= 6 and str(cells[5]) == missing_label:
			count += 1
	return _t(
		"base.ui.citizen_detail.export.missing_summary",
		"Missing values: {count}",
		{"count": _int(count)})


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
	if not _has_model():
		return ""
	var rows := export_rows()
	var lines: PackedStringArray = PackedStringArray()
	lines.append("# " + _one_line(_export_summary_text(rows)))
	lines.append("# " + _one_line(_export_missing_summary_text(rows)))
	var table := format_tsv(export_columns(), rows)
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


## Record the full modeled resident card as TSV in the clipboard. Headless
## reports the unavailable clipboard instead of pretending it wrote. Closed,
## hidden, empty, and unavailable cards refuse with explicit status and no text.
func copy_citizen_detail() -> Dictionary:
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
	var missing_status := _export_missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["reason"] = missing_status
		_last_copy_result = result
		var missing_msg := _missing_message(missing_status, "copy")
		_announce(missing_msg, "copy")
		return result
	var text := export_text()
	var rows := export_rows().size()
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
	var msg: String
	if result["status"] == "copied":
		msg = _t(
			"base.ui.citizen_detail.copied",
			"Copied {rows} citizen detail rows.",
			{"rows": _int(rows)})
	else:
		msg = _t(
			"base.ui.citizen_detail.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} citizen detail rows recorded.",
			{"rows": _int(rows)})
	_announce(msg, "copy")
	return result


## Export the full modeled resident card as deterministic TSV. Writes through a
## `.tmp` sibling plus rename so a partial file never appears under the final
## name. Closed/hidden/empty/unavailable/oversized models refuse before any
## filesystem write; directory targets resolve to the filename inside, while a
## final path that is itself a directory or any IO failure refuses without
## touching the final file. `path` overrides `user://exports/citizen_detail.tsv`.
func export_citizen_detail(path: String = "") -> Dictionary:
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
	var missing_status := _export_missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["error"] = missing_status
		_last_export_result = result
		var missing_msg := _missing_message(missing_status, "export")
		_announce(missing_msg, "export")
		return result
	var rows := export_rows().size()
	result["rows"] = rows
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result
		var large_msg := _t(
			"base.ui.citizen_detail.export_too_large",
			"Citizen details too large to export.")
		_announce(large_msg, "export")
		return result
	var content := export_text()
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(target)):
		target = target.path_join(export_filename())
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var fail_reason := ""
	if DirAccess.dir_exists_absolute(abs_path):
		fail_reason = "target_is_directory"
	else:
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
			"base.ui.citizen_detail.export_failed",
			"Export failed: {reason}.",
			{"reason": fail_reason})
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
		"base.ui.citizen_detail.exported",
		"Exported {rows} citizen detail rows to {file}.",
		{"rows": _int(rows), "file": abs_path.get_file()})
	_announce(msg, "export")
	return result


func _on_copy_pressed() -> void:
	copy_citizen_detail()


func _on_export_pressed() -> void:
	export_citizen_detail()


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


func action_enabled(target: String) -> bool:
	var widgets: Dictionary = _action_widgets.get(target, {})
	var button: Button = widgets.get("button", null)
	if button == null or button.disabled or button.focus_mode == Control.FOCUS_NONE:
		return false
	return _action_id(target) >= 0


func action_text(target: String) -> String:
	var widgets: Dictionary = _action_widgets.get(target, {})
	var button: Button = widgets.get("button", null)
	return button.text if button != null else ""


func action_reason(target: String) -> String:
	var widgets: Dictionary = _action_widgets.get(target, {})
	var label: Label = widgets.get("reason", null)
	return str(label.text) if label != null else ""


func action_id(target: String) -> int:
	return _action_id(target)


func action_button(target: String) -> Button:
	var widgets: Dictionary = _action_widgets.get(target, {})
	return widgets.get("button", null)


func actions_title_text() -> String:
	return _actions_title.text if _actions_title != null else ""


func set_status(text: String) -> void:
	_set_status_text(text)


func status_text() -> String:
	return _status_a11y.text if _status_a11y != null else ""


func live_region_text() -> String:
	return status_text()


func _set_status_text(text: String) -> void:
	if _status_a11y == null:
		return
	var clipped := _bounded_live(text)
	if clipped.length() > A11Y_STATUS_MAX:
		clipped = clipped.substr(0, A11Y_STATUS_MAX).strip_edges()
	_status_a11y.text = clipped


func _announce(text: String, kind: String) -> void:
	var message := _bounded_live(text)
	_set_status_text(message)
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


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
	var actions: Dictionary = {}
	for action_def in ACTIONS:
		var field := str(action_def["id"])
		var widgets: Dictionary = _action_widgets.get(field, {})
		var button: Button = widgets.get("button", null)
		actions[field] = {
			"enabled": action_enabled(field),
			"text": action_text(field),
			"reason": action_reason(field),
			"name": button.accessibility_name if button != null else "",
			"description": button.accessibility_description if button != null else "",
		}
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
		"hint": {
			"name": _hint.accessibility_name if _hint != null else "",
			"description": _hint.accessibility_description if _hint != null else "",
		},
		"actions": actions,
		"copy": _copy_button.accessibility_name if _copy_button != null else "",
		"copy_desc": _copy_button.accessibility_description if _copy_button != null else "",
		"export": _export_button.accessibility_name if _export_button != null else "",
		"export_desc": _export_button.accessibility_description if _export_button != null else "",
		"copy_visible": _copy_button != null and _copy_button.visible and not _copy_button.disabled,
		"export_visible": _export_button != null and _export_button.visible and not _export_button.disabled,
		"live": {
			"name": _status_a11y.accessibility_name if _status_a11y != null else "",
			"description": _status_a11y.accessibility_description if _status_a11y != null else "",
			"text": status_text(),
			"level": int(_status_a11y.accessibility_live) if _status_a11y != null else 0,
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


func _bounded_name(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_NAME_MAX:
		return trimmed.substr(0, A11Y_NAME_MAX).strip_edges()
	return trimmed


func _bounded_live(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_LIVE_MAX:
		return trimmed.substr(0, A11Y_LIVE_MAX).strip_edges()
	return trimmed


func _int(value: int) -> String:
	return _i18n.format_int(value) if _i18n != null else str(value)


func _float(value: float, decimals: int) -> String:
	return _i18n.format_float(value, decimals) if _i18n != null else str(value)
