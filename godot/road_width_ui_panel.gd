extends PanelContainer

## Focusable developer road-width panel for the 3D multiplayer client.
##
## Presentation only: it renders the selected road's authoritative id,
## endpoints, and current width from `interest_view.roads`, plus the locally
## pending width. It never sends a command or predicts a width. The owning
## `mp_world_client.gd` feeds every authoritative `set_road_width_result` /
## `reject` back through `set_state()` / `set_status()`; an accepted change is
## only shown after the server result and refresh, while a refusal keeps the
## previous authoritative width and surfaces the stable code plus message.
##
## Controls: focusable/clickable Prev road, Next road, Decrement, Increment,
## Apply, and Cancel buttons with tooltips, keyboard focus navigation
## (Tab/Shift+Tab and arrows through focus neighbors), Enter/Space/A
## activation, direct A/D road cycling, -/= width adjustment, and Esc/B cancel.
## Width steps clamp to 2..=24 m. `ui_direction.gd` mirrors the root for RTL
## layouts; ids, endpoints, widths, checksums, and the status/error line keep
## explicit LTR text flow. Colours come from the active `UiTheme` token set on
## every refresh, and the panel has no animations (reduced-motion safe).
##
## Localization: every player-facing label, tooltip, and accessibility name or
## description resolves through `WorldI18n` under `base.ui.mp_road_width.*`
## (EN/DE tables plus loaded language packs via `set_locale`). Dynamic a11y
## descriptions are clipped to `A11Y_LIMIT` (120 characters) after params, so a
## long server message cannot outgrow the bounded contract.

signal road_step_requested(step: int)
signal pending_changed(width_m: int)
signal apply_requested(width_m: int)
signal cancel_requested

const WorldI18n = preload("res://world_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")

const KEY_PREFIX := "base.ui.mp_road_width."
const MIN_WIDTH_M := 2
const MAX_WIDTH_M := 24
const A11Y_LIMIT := 120
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2
const NOT_AVAILABLE := "—"
const PANEL_WIDTH := 420.0

var _i18n = WorldI18n.new("en")
var _road_id := 0
var _start_text := ""
var _end_text := ""
var _current_width := 0
var _pending_width := 0
var _status_kind := "idle"
var _status_width := 0
var _status_code := ""
var _status_message := ""
var _box: VBoxContainer
var _title: Label
var _road_label: Label
var _current_label: Label
var _pending_label: Label
var _status_label: Label
var _hint: Label
var _prev: Button
var _next: Button
var _decrement: Button
var _increment: Button
var _apply_button: Button
var _cancel: Button
var _panel_style: StyleBoxFlat


func _ready() -> void:
	if _box == null:
		_build_ui()
	_wire_focus()
	_apply_direction()
	if not _i18n.locale_changed.is_connected(_on_locale_changed):
		_i18n.locale_changed.connect(_on_locale_changed)
	if not get_tree().root.theme_changed.is_connected(_on_root_theme_changed):
		get_tree().root.theme_changed.connect(_on_root_theme_changed)
	_refresh()


func _exit_tree() -> void:
	if get_tree() != null and get_tree().root != null:
		if get_tree().root.theme_changed.is_connected(_on_root_theme_changed):
			get_tree().root.theme_changed.disconnect(_on_root_theme_changed)


func _on_root_theme_changed() -> void:
	if _box != null:
		_apply_theme()


func _build_ui() -> void:
	name = "WorldClientRoadWidthUIPanel"
	custom_minimum_size = Vector2(PANEL_WIDTH, 0.0)
	focus_mode = Control.FOCUS_NONE
	_panel_style = StyleBoxFlat.new()
	_panel_style.border_color = Color(0.25, 0.32, 0.40)
	_panel_style.set_border_width_all(1)
	_panel_style.set_content_margin_all(10.0)
	add_theme_stylebox_override("panel", _panel_style)

	_box = VBoxContainer.new()
	_box.name = "RoadWidthUIRows"
	_box.add_theme_constant_override("separation", 4)
	add_child(_box)

	_title = _make_label("RoadWidthUITitle", 15)
	_box.add_child(_title)

	_road_label = _make_label("RoadWidthUIRoad", 13)
	_road_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_box.add_child(_road_label)

	_current_label = _make_label("RoadWidthUICurrent", 13)
	_box.add_child(_current_label)

	_pending_label = _make_label("RoadWidthUIPending", 13)
	_box.add_child(_pending_label)

	_status_label = _make_label("RoadWidthUIStatus", 12)
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_box.add_child(_status_label)

	_hint = _make_label("RoadWidthUIHint", 11)
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_box.add_child(_hint)

	var road_row := HBoxContainer.new()
	road_row.name = "RoadWidthUIRoadRow"
	road_row.add_theme_constant_override("separation", 6)
	_box.add_child(road_row)
	_prev = _make_button("RoadWidthUIPrev", "prev_road")
	road_row.add_child(_prev)
	_next = _make_button("RoadWidthUINext", "next_road")
	road_row.add_child(_next)

	var width_row := HBoxContainer.new()
	width_row.name = "RoadWidthUIWidthRow"
	width_row.add_theme_constant_override("separation", 6)
	_box.add_child(width_row)
	_decrement = _make_button("RoadWidthUIDecrement", "decrease")
	width_row.add_child(_decrement)
	_increment = _make_button("RoadWidthUIIncrease", "increase")
	width_row.add_child(_increment)

	var action_row := HBoxContainer.new()
	action_row.name = "RoadWidthUIActionRow"
	action_row.add_theme_constant_override("separation", 6)
	_box.add_child(action_row)
	_apply_button = _make_button("RoadWidthUIApply", "apply")
	action_row.add_child(_apply_button)
	_cancel = _make_button("RoadWidthUICancel", "cancel")
	action_row.add_child(_cancel)

	_prev.pressed.connect(_on_prev_pressed)
	_next.pressed.connect(_on_next_pressed)
	_decrement.pressed.connect(_on_decrement_pressed)
	_increment.pressed.connect(_on_increment_pressed)
	_apply_button.pressed.connect(_on_apply_pressed)
	_cancel.pressed.connect(_on_cancel_pressed)


func _make_label(node_name: String, font_size: int) -> Label:
	var label := Label.new()
	label.name = node_name
	label.add_theme_font_size_override("font_size", font_size)
	return label


func _make_button(node_name: String, action: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.custom_minimum_size = Vector2(0.0, 30.0)
	button.set_meta("road_width_action", action)
	return button


func _buttons() -> Array:
	return [_prev, _next, _decrement, _increment, _apply_button, _cancel]


func _wire_focus() -> void:
	if _prev == null or not is_inside_tree():
		return
	_prev.focus_neighbor_left = _prev.get_path_to(_cancel)
	_prev.focus_neighbor_right = _prev.get_path_to(_next)
	_next.focus_neighbor_left = _next.get_path_to(_prev)
	_next.focus_neighbor_right = _next.get_path_to(_decrement)
	_decrement.focus_neighbor_left = _decrement.get_path_to(_next)
	_decrement.focus_neighbor_right = _decrement.get_path_to(_increment)
	_increment.focus_neighbor_left = _increment.get_path_to(_decrement)
	_increment.focus_neighbor_right = _increment.get_path_to(_apply_button)
	_apply_button.focus_neighbor_left = _apply_button.get_path_to(_increment)
	_apply_button.focus_neighbor_right = _apply_button.get_path_to(_cancel)
	_cancel.focus_neighbor_left = _cancel.get_path_to(_apply_button)
	_cancel.focus_neighbor_right = _cancel.get_path_to(_prev)


func _apply_theme() -> void:
	var surface: Color = UiTheme.token("surface")
	var border: Color = UiTheme.token("border")
	var text: Color = UiTheme.token("text")
	var muted: Color = UiTheme.token("text_muted")
	var accent: Color = UiTheme.token("accent")
	var danger: Color = UiTheme.token("danger")
	_panel_style.bg_color = surface
	_panel_style.border_color = border
	_title.add_theme_color_override("font_color", text)
	_road_label.add_theme_color_override("font_color", text)
	_current_label.add_theme_color_override("font_color", muted)
	_pending_label.add_theme_color_override("font_color", accent)
	_status_label.add_theme_color_override("font_color", danger)
	_hint.add_theme_color_override("font_color", muted)
	var styles: Dictionary = UiTheme.button_styles("secondary")
	var colors: Dictionary = UiTheme.button_colors("secondary")
	for button in _buttons():
		for state in styles:
			button.add_theme_stylebox_override(str(state), styles[state])
		for item in colors:
			button.add_theme_color_override(str(item), colors[item])


func _on_locale_changed(_resolved: String) -> void:
	_apply_direction()
	_refresh()


func ui_direction() -> String:
	if _i18n == null:
		return UiDirection.LTR
	return UiDirection.normalize(_i18n.direction())


func apply_direction(direction: String) -> void:
	UiDirection.apply_root(self, UiDirection.normalize(direction))
	for control in [_road_label, _current_label, _pending_label, _status_label]:
		if control is Control:
			UiDirection.apply_ltr_value(control)


func _apply_direction() -> void:
	if _i18n != null and _i18n.has_method("direction"):
		apply_direction(str(_i18n.direction()))


func set_locale(code: String) -> String:
	var resolved: String = _i18n.set_locale(code)
	_apply_direction()
	_refresh()
	return resolved


func set_override_table(table: Dictionary) -> void:
	_i18n.set_override_table(table)
	_refresh()


func open() -> void:
	visible = true
	_refresh()
	if _apply_button != null and is_inside_tree():
		_apply_button.grab_focus()


func close() -> void:
	visible = false


func is_open() -> bool:
	return visible


func set_state(
	road_id: int,
	start_text: String,
	end_text: String,
	current_width: int,
	pending_width: int,
) -> void:
	_road_id = road_id
	_start_text = start_text
	_end_text = end_text
	_current_width = current_width
	_pending_width = clampi(pending_width, MIN_WIDTH_M, MAX_WIDTH_M) if road_id > 0 else 0
	_refresh()


func set_pending(width_m: int) -> void:
	if _road_id <= 0:
		return
	_pending_width = clampi(width_m, MIN_WIDTH_M, MAX_WIDTH_M)
	_refresh()


func set_status(kind: String, width_m: int = 0, code: String = "", message: String = "") -> void:
	_status_kind = kind
	_status_width = width_m
	_status_code = code
	_status_message = message
	_refresh()


func road_id() -> int:
	return _road_id


func current_width() -> int:
	return _current_width


func pending_width() -> int:
	return _pending_width


func status_kind() -> String:
	return _status_kind


func next_width(delta: int) -> int:
	if _road_id <= 0:
		return _pending_width
	return clampi(_pending_width + delta, MIN_WIDTH_M, MAX_WIDTH_M)


func press_prev_road() -> bool:
	if _road_id <= 0:
		return false
	road_step_requested.emit(-1)
	return true


func press_next_road() -> bool:
	if _road_id <= 0:
		return false
	road_step_requested.emit(1)
	return true


func press_decrement() -> bool:
	if _road_id <= 0:
		return false
	var next_m := next_width(-1)
	if next_m == _pending_width:
		return false
	_pending_width = next_m
	_refresh()
	pending_changed.emit(_pending_width)
	return true


func press_increment() -> bool:
	if _road_id <= 0:
		return false
	var next_m := next_width(1)
	if next_m == _pending_width:
		return false
	_pending_width = next_m
	_refresh()
	pending_changed.emit(_pending_width)
	return true


func press_apply() -> bool:
	if _road_id <= 0 or _pending_width < MIN_WIDTH_M:
		return false
	apply_requested.emit(_pending_width)
	return true


func press_cancel() -> bool:
	cancel_requested.emit()
	return true


func _on_prev_pressed() -> void:
	press_prev_road()


func _on_next_pressed() -> void:
	press_next_road()


func _on_decrement_pressed() -> void:
	press_decrement()


func _on_increment_pressed() -> void:
	press_increment()


func _on_apply_pressed() -> void:
	press_apply()


func _on_cancel_pressed() -> void:
	press_cancel()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.is_action_pressed("ui_cancel") or event.keycode == KEY_ESCAPE:
			press_cancel()
			get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_A:
			press_prev_road()
			get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_D:
			press_next_road()
			get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_MINUS or event.keycode == KEY_KP_SUBTRACT:
			press_decrement()
			get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_EQUAL or event.keycode == KEY_KP_ADD:
			press_increment()
			get_viewport().set_input_as_handled()
			return
	elif event is InputEventJoypadButton and event.pressed:
		if event.is_action_pressed("ui_cancel"):
			press_cancel()
			get_viewport().set_input_as_handled()
			return


func _t(key: String, params: Dictionary = {}) -> String:
	return _i18n.t(KEY_PREFIX + key, params) if _i18n != null else key


func _clip(text: String, limit: int = A11Y_LIMIT) -> String:
	var trimmed := text.strip_edges().replace("\n", " ").replace("\r", " ").replace("\t", " ")
	if trimmed.length() <= limit:
		return trimmed
	if limit <= 3:
		return trimmed.substr(0, limit)
	return trimmed.substr(0, limit - 3) + "..."


func _status_text() -> String:
	var width := _status_width if _status_width > 0 else _pending_width
	match _status_kind:
		"refused":
			return _t("status.refused", {
				"code": _status_code if not _status_code.is_empty() else "unknown",
				"message": _status_message,
			})
		"accepted":
			return _t("status.accepted", {"width": str(width)})
		"unchanged":
			return _t("status.unchanged", {"width": str(width)})
		"pending":
			return _t("status.pending", {"width": str(width)})
		_:
			return _t("status.idle")


func _refresh() -> void:
	if _box == null:
		return
	_apply_theme()
	var title := _t("title")
	var road_text := (
		_t("road", {"id": str(_road_id), "start": _start_text, "end": _end_text})
		if _road_id > 0
		else _t("road_none")
	)
	var current_text := (
		_t("current", {"width": str(_current_width)})
		if _current_width > 0
		else _t("current_none")
	)
	var pending_text := (
		_t("pending", {"width": str(_pending_width)})
		if _road_id > 0 and _pending_width > 0
		else _t("pending_none")
	)
	var hint_text := _t("hint")
	var status_text := _status_text()
	var prev_text := _t("prev_road")
	var next_text := _t("next_road")
	var dec_text := _t("decrease")
	var inc_text := _t("increase")
	var apply_text := _t("apply")
	var cancel_text := _t("cancel")
	var prev_tip := _t("tooltip.prev_road")
	var next_tip := _t("tooltip.next_road")
	var dec_tip := _t("tooltip.decrease")
	var inc_tip := _t("tooltip.increase")
	var apply_tip := _t("tooltip.apply")
	var cancel_tip := _t("tooltip.cancel")

	_title.text = title
	_road_label.text = road_text
	_current_label.text = current_text
	_pending_label.text = pending_text
	_status_label.text = status_text
	_hint.text = hint_text
	_prev.text = prev_text
	_next.text = next_text
	_decrement.text = dec_text
	_increment.text = inc_text
	_apply_button.text = apply_text
	_cancel.text = cancel_text
	var tips := [prev_tip, next_tip, dec_tip, inc_tip, apply_tip, cancel_tip]
	var buttons := _buttons()
	for index in range(buttons.size()):
		var button: Button = buttons[index]
		button.tooltip_text = _clip(str(tips[index]))

	accessibility_name = _clip(_t("a11y.panel_name"))
	accessibility_description = _clip(_t("a11y.panel_desc"))
	_title.accessibility_name = _clip(title)
	_title.accessibility_description = _clip(_t("a11y.panel_desc"))
	_road_label.accessibility_name = _clip(_t("a11y.road_name"))
	_road_label.accessibility_description = _clip(
		_t("a11y.road_desc", {
			"id": str(_road_id), "start": _start_text, "end": _end_text,
		})
		if _road_id > 0
		else _t("a11y.road_none")
	)
	_current_label.accessibility_name = _clip(_t("a11y.current_name"))
	_current_label.accessibility_description = _clip(
		_t("a11y.current_desc", {"width": str(_current_width)})
		if _current_width > 0
		else _t("a11y.current_none")
	)
	_pending_label.accessibility_name = _clip(_t("a11y.pending_name"))
	_pending_label.accessibility_description = _clip(
		_t("a11y.pending_desc", {"width": str(_pending_width)})
		if _road_id > 0 and _pending_width > 0
		else _t("a11y.pending_none")
	)
	_status_label.accessibility_name = _clip(_t("a11y.status_name"))
	_status_label.accessibility_description = _clip(
		status_text if _status_kind != "idle" else _t("a11y.status_idle")
	)
	_status_label.accessibility_live = (
		A11Y_LIVE_ASSERTIVE if _status_kind == "refused"
		else A11Y_LIVE_POLITE if _status_kind != "idle"
		else A11Y_LIVE_OFF
	)
	_hint.accessibility_name = _clip(hint_text)
	_hint.accessibility_description = _clip(hint_text)
	_prev.accessibility_name = _clip(prev_text)
	_prev.accessibility_description = _clip(prev_tip)
	_next.accessibility_name = _clip(next_text)
	_next.accessibility_description = _clip(next_tip)
	_decrement.accessibility_name = _clip(dec_text)
	_decrement.accessibility_description = _clip(dec_tip)
	_increment.accessibility_name = _clip(inc_text)
	_increment.accessibility_description = _clip(inc_tip)
	_apply_button.accessibility_name = _clip(apply_text)
	_apply_button.accessibility_description = _clip(apply_tip)
	_cancel.accessibility_name = _clip(cancel_text)
	_cancel.accessibility_description = _clip(cancel_tip)


func _entry(control: Control, role: String) -> Dictionary:
	if control == null:
		return {
			"name": "",
			"description": "",
			"role": role,
			"live": "off",
			"visible": false,
			"focus_mode": "none",
			"reachable": false,
			"tooltip": "",
			"text": "",
			"text_direction_ltr": false,
		}
	var live := "off"
	if control.accessibility_live == A11Y_LIVE_POLITE:
		live = "polite"
	elif control.accessibility_live == A11Y_LIVE_ASSERTIVE:
		live = "assertive"
	var focus_mode := "none"
	if control.focus_mode == Control.FOCUS_ALL:
		focus_mode = "all"
	elif control.focus_mode == Control.FOCUS_CLICK:
		focus_mode = "click"
	var tooltip := ""
	var text := ""
	var text_direction_ltr := false
	if control is Button:
		var button := control as Button
		tooltip = str(button.tooltip_text)
		text = str(button.text)
		text_direction_ltr = button.text_direction == Control.TEXT_DIRECTION_LTR
	elif control is Label:
		var label := control as Label
		text = str(label.text)
		text_direction_ltr = label.text_direction == Control.TEXT_DIRECTION_LTR
	return {
		"name": str(control.accessibility_name),
		"description": str(control.accessibility_description),
		"role": role,
		"live": live,
		"visible": control.visible,
		"focus_mode": focus_mode,
		"reachable": control.is_inside_tree() and control.visible,
		"tooltip": tooltip,
		"text": text,
		"text_direction_ltr": text_direction_ltr,
	}


## Read-only screen-reader/control contract used by the client smoke.
func accessibility_snapshot() -> Dictionary:
	return {
		"panel": _entry(self, "group"),
		"title": _entry(_title, "heading"),
		"road": _entry(_road_label, "status"),
		"current": _entry(_current_label, "status"),
		"pending": _entry(_pending_label, "status"),
		"status": _entry(_status_label, "status"),
		"hint": _entry(_hint, "status"),
		"prev_road": _entry(_prev, "button"),
		"next_road": _entry(_next, "button"),
		"decrease": _entry(_decrement, "button"),
		"increase": _entry(_increment, "button"),
		"apply": _entry(_apply_button, "button"),
		"cancel": _entry(_cancel, "button"),
	}


func snapshot() -> Dictionary:
	return {
		"locale": str(_i18n.locale()),
		"direction": ui_direction(),
		"road_id": _road_id,
		"start_text": _start_text,
		"end_text": _end_text,
		"current_width": _current_width,
		"pending_width": _pending_width,
		"status_kind": _status_kind,
		"title": str(_title.text) if _title != null else "",
		"road_text": str(_road_label.text) if _road_label != null else "",
		"current_text": str(_current_label.text) if _current_label != null else "",
		"pending_text": str(_pending_label.text) if _pending_label != null else "",
		"status_text": str(_status_label.text) if _status_label != null else "",
		"hint": str(_hint.text) if _hint != null else "",
		"prev_road": str(_prev.text) if _prev != null else "",
		"next_road": str(_next.text) if _next != null else "",
		"decrease": str(_decrement.text) if _decrement != null else "",
		"increase": str(_increment.text) if _increment != null else "",
		"apply": str(_apply_button.text) if _apply_button != null else "",
		"cancel": str(_cancel.text) if _cancel != null else "",
		"a11y": accessibility_snapshot(),
	}
