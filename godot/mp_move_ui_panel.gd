extends PanelContainer

## Focusable developer building-move panel for the 3D multiplayer client.
##
## Presentation only: it renders the selected authoritative interest-view
## building (id, name, centre, tracked rotation when known, optional recipe)
## and the locally pending grid-snapped target and rotation. It never sends a
## command or predicts a move. The owning `mp_world_client.gd` owns the socket
## and feeds every authoritative `move_building_result` / `reject` back through
## `set_state()` / `set_status()`; an accepted move is only shown after the
## server result and refresh, while a refusal keeps the previous authoritative
## state and surfaces the stable code plus message honestly.
##
## Controls: focusable/clickable Prev/Next building, -X/+X/-Z/+Z one-metre
## target nudges, Rotate 90° clockwise, Apply, and Cancel buttons with
## tooltips, keyboard focus navigation (Tab/Shift+Tab and arrows through focus
## neighbors), Enter/Space/A activation, direct A/D building cycling, R rotate,
## and Esc/B cancel. The interest view has no rotation field, so the current
## rotation renders as an em dash until an accepted result reports it; pending
## targets snap to the shared 1 m placement grid and clamp to ±1,000,000 m.
## `ui_direction.gd` mirrors the root for RTL layouts; ids, names, coordinates,
## rotations, recipes, and the status/error line keep explicit LTR text flow.
## Colours come from the active `UiTheme` token set on every refresh, and the
## panel has no animations (reduced-motion safe).
##
## Localization: every player-facing label, tooltip, and accessibility name or
## description resolves through `WorldI18n` under `base.ui.mp_move.*` (EN/DE
## tables plus loaded language packs via `set_locale`). Dynamic a11y
## descriptions are clipped to `A11Y_LIMIT` (120 characters) after params, so a
## long placement name or server message cannot outgrow the bounded contract.

signal building_step_requested(step: int)
signal pending_changed(x: float, z: float, rotation_deg: int)
signal apply_requested(x: float, z: float, rotation_deg: int)
signal cancel_requested

const WorldI18n = preload("res://world_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")

const KEY_PREFIX := "base.ui.mp_move."
const GRID_STEP_M := 1.0
const MAX_COORD := 1000000.0
const A11Y_LIMIT := 120
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2
const NOT_AVAILABLE := "—"
const PANEL_WIDTH := 420.0

var _i18n = WorldI18n.new("en")
var _placement_id := 0
var _placement_name := ""
var _recipe_id := ""
var _current_center := Vector2.ZERO
var _current_rotation := 0
var _rotation_known := false
var _pending_x := 0.0
var _pending_z := 0.0
var _pending_rotation := 0
var _building_index := -1
var _building_count := 0
var _status_kind := "idle"
var _status_id := 0
var _status_x := 0.0
var _status_z := 0.0
var _status_rotation := 0
var _status_code := ""
var _status_message := ""
var _box: VBoxContainer
var _title: Label
var _placement_label: Label
var _current_label: Label
var _pending_label: Label
var _status_label: Label
var _hint: Label
var _prev: Button
var _next: Button
var _x_minus: Button
var _x_plus: Button
var _z_minus: Button
var _z_plus: Button
var _rotate: Button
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
	name = "WorldClientMoveUIPanel"
	custom_minimum_size = Vector2(PANEL_WIDTH, 0.0)
	focus_mode = Control.FOCUS_NONE
	_panel_style = StyleBoxFlat.new()
	_panel_style.border_color = Color(0.25, 0.32, 0.40)
	_panel_style.set_border_width_all(1)
	_panel_style.set_content_margin_all(10.0)
	add_theme_stylebox_override("panel", _panel_style)

	_box = VBoxContainer.new()
	_box.name = "MoveUIRows"
	_box.add_theme_constant_override("separation", 4)
	add_child(_box)

	_title = _make_label("MoveUITitle", 15)
	_box.add_child(_title)

	_placement_label = _make_label("MoveUIPlacement", 13)
	_placement_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_box.add_child(_placement_label)

	_current_label = _make_label("MoveUICurrent", 13)
	_box.add_child(_current_label)

	_pending_label = _make_label("MoveUIPending", 13)
	_box.add_child(_pending_label)

	_status_label = _make_label("MoveUIStatus", 12)
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_box.add_child(_status_label)

	_hint = _make_label("MoveUIHint", 11)
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_box.add_child(_hint)

	var select_row := HBoxContainer.new()
	select_row.name = "MoveUISelectRow"
	select_row.add_theme_constant_override("separation", 6)
	_box.add_child(select_row)
	_prev = _make_button("MoveUIPrev", "prev_building")
	select_row.add_child(_prev)
	_next = _make_button("MoveUINext", "next_building")
	select_row.add_child(_next)

	var move_row := HBoxContainer.new()
	move_row.name = "MoveUIMoveRow"
	move_row.add_theme_constant_override("separation", 6)
	_box.add_child(move_row)
	_x_minus = _make_button("MoveUIXMinus", "nudge_x_minus")
	move_row.add_child(_x_minus)
	_x_plus = _make_button("MoveUIXPlus", "nudge_x_plus")
	move_row.add_child(_x_plus)
	_z_minus = _make_button("MoveUIZMinus", "nudge_z_minus")
	move_row.add_child(_z_minus)
	_z_plus = _make_button("MoveUIZPlus", "nudge_z_plus")
	move_row.add_child(_z_plus)

	var rotate_row := HBoxContainer.new()
	rotate_row.name = "MoveUIRotateRow"
	rotate_row.add_theme_constant_override("separation", 6)
	_box.add_child(rotate_row)
	_rotate = _make_button("MoveUIRotate", "rotate")
	rotate_row.add_child(_rotate)

	var action_row := HBoxContainer.new()
	action_row.name = "MoveUIActionRow"
	action_row.add_theme_constant_override("separation", 6)
	_box.add_child(action_row)
	_apply_button = _make_button("MoveUIApply", "apply")
	action_row.add_child(_apply_button)
	_cancel = _make_button("MoveUICancel", "cancel")
	action_row.add_child(_cancel)

	_prev.pressed.connect(_on_prev_pressed)
	_next.pressed.connect(_on_next_pressed)
	_x_minus.pressed.connect(_on_x_minus_pressed)
	_x_plus.pressed.connect(_on_x_plus_pressed)
	_z_minus.pressed.connect(_on_z_minus_pressed)
	_z_plus.pressed.connect(_on_z_plus_pressed)
	_rotate.pressed.connect(_on_rotate_pressed)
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
	button.set_meta("move_action", action)
	return button


func _buttons() -> Array:
	return [
		_prev, _next, _x_minus, _x_plus, _z_minus, _z_plus, _rotate,
		_apply_button, _cancel,
	]


func _wire_focus() -> void:
	if _prev == null or not is_inside_tree():
		return
	_prev.focus_neighbor_left = _prev.get_path_to(_next)
	_prev.focus_neighbor_right = _prev.get_path_to(_next)
	_next.focus_neighbor_left = _next.get_path_to(_prev)
	_next.focus_neighbor_right = _next.get_path_to(_prev)
	_x_minus.focus_neighbor_left = _x_minus.get_path_to(_z_plus)
	_x_minus.focus_neighbor_right = _x_minus.get_path_to(_x_plus)
	_x_plus.focus_neighbor_left = _x_plus.get_path_to(_x_minus)
	_x_plus.focus_neighbor_right = _x_plus.get_path_to(_z_minus)
	_z_minus.focus_neighbor_left = _z_minus.get_path_to(_x_plus)
	_z_minus.focus_neighbor_right = _z_minus.get_path_to(_z_plus)
	_z_plus.focus_neighbor_left = _z_plus.get_path_to(_z_minus)
	_z_plus.focus_neighbor_right = _z_plus.get_path_to(_x_minus)
	_rotate.focus_neighbor_left = _rotate.get_path_to(_apply_button)
	_rotate.focus_neighbor_right = _rotate.get_path_to(_cancel)
	_apply_button.focus_neighbor_left = _apply_button.get_path_to(_cancel)
	_apply_button.focus_neighbor_right = _apply_button.get_path_to(_cancel)
	_cancel.focus_neighbor_left = _cancel.get_path_to(_apply_button)
	_cancel.focus_neighbor_right = _cancel.get_path_to(_apply_button)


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
	_placement_label.add_theme_color_override("font_color", text)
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
	for control in [_placement_label, _current_label, _pending_label, _status_label]:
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
	placement_id: int,
	placement_name: String,
	center: Vector2,
	current_rotation: int,
	rotation_known: bool,
	recipe_id: String,
	pending_x: float,
	pending_z: float,
	pending_rotation: int,
	building_index: int,
	building_count: int,
) -> void:
	_placement_id = placement_id
	_placement_name = placement_name
	_current_center = center
	_current_rotation = ((current_rotation % 360) + 360) % 360
	_rotation_known = rotation_known
	_recipe_id = recipe_id
	_pending_x = _grid_snap(pending_x)
	_pending_z = _grid_snap(pending_z)
	_pending_rotation = ((pending_rotation % 360) + 360) % 360
	_building_index = building_index
	_building_count = building_count
	_refresh()


func set_pending(x: float, z: float, rotation_deg: int) -> void:
	_pending_x = _grid_snap(x)
	_pending_z = _grid_snap(z)
	_pending_rotation = ((rotation_deg % 360) + 360) % 360
	_refresh()


func set_status(
	kind: String,
	placement_id: int = 0,
	x: float = 0.0,
	z: float = 0.0,
	rotation_deg: int = 0,
	code: String = "",
	message: String = "",
) -> void:
	_status_kind = kind
	_status_id = placement_id
	_status_x = x
	_status_z = z
	_status_rotation = ((rotation_deg % 360) + 360) % 360
	_status_code = code
	_status_message = message
	_refresh()


func placement_id() -> int:
	return _placement_id


func pending_x() -> float:
	return _pending_x


func pending_z() -> float:
	return _pending_z


func pending_rotation() -> int:
	return _pending_rotation


func status_kind() -> String:
	return _status_kind


func _grid_snap(value: float) -> float:
	if not is_finite(value):
		return 0.0
	return clampf(roundf(value / GRID_STEP_M) * GRID_STEP_M, -MAX_COORD, MAX_COORD)


func _format_coord(value: float) -> String:
	if is_equal_approx(value, roundf(value)):
		return "%d" % int(roundf(value))
	return "%.1f" % value


func _rotation_text(rotation_deg: int, known: bool) -> String:
	if not known:
		return NOT_AVAILABLE
	return "%d°" % (((rotation_deg % 360) + 360) % 360)


func press_prev_building() -> bool:
	if _placement_id <= 0:
		return false
	building_step_requested.emit(-1)
	return true


func press_next_building() -> bool:
	if _placement_id <= 0:
		return false
	building_step_requested.emit(1)
	return true


func press_nudge(dx: float, dz: float) -> bool:
	if _placement_id <= 0:
		return false
	var next_x := _grid_snap(_pending_x + dx)
	var next_z := _grid_snap(_pending_z + dz)
	if next_x == _pending_x and next_z == _pending_z:
		return false
	_pending_x = next_x
	_pending_z = next_z
	_refresh()
	pending_changed.emit(_pending_x, _pending_z, _pending_rotation)
	return true


func press_x_minus() -> bool:
	return press_nudge(-GRID_STEP_M, 0.0)


func press_x_plus() -> bool:
	return press_nudge(GRID_STEP_M, 0.0)


func press_z_minus() -> bool:
	return press_nudge(0.0, -GRID_STEP_M)


func press_z_plus() -> bool:
	return press_nudge(0.0, GRID_STEP_M)


func press_rotate() -> bool:
	if _placement_id <= 0:
		return false
	_pending_rotation = (_pending_rotation + 90) % 360
	_refresh()
	pending_changed.emit(_pending_x, _pending_z, _pending_rotation)
	return true


func press_apply() -> bool:
	if _placement_id <= 0:
		return false
	apply_requested.emit(_pending_x, _pending_z, _pending_rotation)
	return true


func press_cancel() -> bool:
	cancel_requested.emit()
	return true


func _on_prev_pressed() -> void:
	press_prev_building()


func _on_next_pressed() -> void:
	press_next_building()


func _on_x_minus_pressed() -> void:
	press_x_minus()


func _on_x_plus_pressed() -> void:
	press_x_plus()


func _on_z_minus_pressed() -> void:
	press_z_minus()


func _on_z_plus_pressed() -> void:
	press_z_plus()


func _on_rotate_pressed() -> void:
	press_rotate()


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
			press_prev_building()
			get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_D:
			press_next_building()
			get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_R:
			press_rotate()
			get_viewport().set_input_as_handled()
			return
	elif event is InputEventJoypadButton and event.pressed:
		if event.is_action_pressed("ui_cancel"):
			press_cancel()
			get_viewport().set_input_as_handled()
			return


func _t(key: String, params: Dictionary = {}) -> String:
	return _i18n.t(KEY_PREFIX + key, params) if _i18n != null else key


func _display_recipe(recipe_id: String) -> String:
	if recipe_id.is_empty():
		return ""
	var key := "base.ui.mp_recipe.recipe." + recipe_id
	if _i18n != null and _i18n.has_key(key):
		return _i18n.t(key)
	return recipe_id


func _clip(text: String, limit: int = A11Y_LIMIT) -> String:
	var trimmed := text.strip_edges().replace("\n", " ").replace("\r", " ").replace("\t", " ")
	if trimmed.length() <= limit:
		return trimmed
	if limit <= 3:
		return trimmed.substr(0, limit)
	return trimmed.substr(0, limit - 3) + "..."


func _status_text() -> String:
	match _status_kind:
		"refused":
			return _t("status.refused", {
				"code": _status_code if not _status_code.is_empty() else "unknown",
				"message": _status_message,
			})
		"select_refused":
			return _t("status.select_refused", {
				"id": str(_status_id),
				"code": _status_code if not _status_code.is_empty() else "unknown",
			})
		"accepted":
			return _t("status.accepted", {
				"id": str(_status_id),
				"x": _format_coord(_status_x),
				"z": _format_coord(_status_z),
				"rotation": str(_status_rotation),
			})
		"unchanged":
			return _t("status.unchanged", {
				"id": str(_status_id),
				"x": _format_coord(_status_x),
				"z": _format_coord(_status_z),
				"rotation": str(_status_rotation),
			})
		"pending":
			return _t("status.pending", {
				"x": _format_coord(_pending_x),
				"z": _format_coord(_pending_z),
				"rotation": str(_pending_rotation),
			})
		_:
			return _t("status.idle")


func _refresh() -> void:
	if _box == null:
		return
	_apply_theme()
	var title := _t("title")
	var placement_text := (
		_t("placement", {"id": str(_placement_id), "name": _placement_name})
		if _placement_id > 0
		else _t("placement_none")
	)
	if _placement_id > 0 and not _recipe_id.is_empty():
		placement_text += " · " + _display_recipe(_recipe_id)
	var current_text := (
		_t("current", {
			"x": _format_coord(_current_center.x),
			"z": _format_coord(_current_center.y),
			"rotation": _rotation_text(_current_rotation, _rotation_known),
		})
		if _placement_id > 0
		else _t("current_none")
	)
	var pending_text := (
		_t("pending", {
			"x": _format_coord(_pending_x),
			"z": _format_coord(_pending_z),
			"rotation": str(_pending_rotation),
		})
		if _placement_id > 0
		else _t("pending_none")
	)
	var hint_text := _t("hint")
	var status_text := _status_text()
	var prev_text := _t("prev_building")
	var next_text := _t("next_building")
	var x_minus_text := _t("nudge_x_minus")
	var x_plus_text := _t("nudge_x_plus")
	var z_minus_text := _t("nudge_z_minus")
	var z_plus_text := _t("nudge_z_plus")
	var rotate_text := _t("rotate")
	var apply_text := _t("apply")
	var cancel_text := _t("cancel")
	var tips := [
		_t("tooltip.prev_building"),
		_t("tooltip.next_building"),
		_t("tooltip.nudge_x_minus"),
		_t("tooltip.nudge_x_plus"),
		_t("tooltip.nudge_z_minus"),
		_t("tooltip.nudge_z_plus"),
		_t("tooltip.rotate"),
		_t("tooltip.apply"),
		_t("tooltip.cancel"),
	]

	_title.text = title
	_placement_label.text = placement_text
	_current_label.text = current_text
	_pending_label.text = pending_text
	_status_label.text = status_text
	_hint.text = hint_text
	_prev.text = prev_text
	_next.text = next_text
	_x_minus.text = x_minus_text
	_x_plus.text = x_plus_text
	_z_minus.text = z_minus_text
	_z_plus.text = z_plus_text
	_rotate.text = rotate_text
	_apply_button.text = apply_text
	_cancel.text = cancel_text
	var buttons := _buttons()
	for index in range(buttons.size()):
		var button: Button = buttons[index]
		button.tooltip_text = _clip(str(tips[index]))

	accessibility_name = _clip(_t("a11y.panel_name"))
	accessibility_description = _clip(_t("a11y.panel_desc"))
	_title.accessibility_name = _clip(title)
	_title.accessibility_description = _clip(_t("a11y.panel_desc"))
	_placement_label.accessibility_name = _clip(_t("a11y.placement_name"))
	_placement_label.accessibility_description = _clip(
		_t("a11y.placement_desc", {
			"id": str(_placement_id),
			"name": _placement_name,
		})
		if _placement_id > 0
		else _t("a11y.placement_none")
	)
	_current_label.accessibility_name = _clip(_t("a11y.current_name"))
	_current_label.accessibility_description = _clip(
		_t("a11y.current_desc", {
			"x": _format_coord(_current_center.x),
			"z": _format_coord(_current_center.y),
			"rotation": (
				str(_current_rotation)
				if _rotation_known
				else _t("a11y.rotation_unknown")
			),
		})
		if _placement_id > 0
		else _t("a11y.current_none")
	)
	_pending_label.accessibility_name = _clip(_t("a11y.pending_name"))
	_pending_label.accessibility_description = _clip(
		_t("a11y.pending_desc", {
			"x": _format_coord(_pending_x),
			"z": _format_coord(_pending_z),
			"rotation": str(_pending_rotation),
		})
		if _placement_id > 0
		else _t("a11y.pending_none")
	)
	_status_label.accessibility_name = _clip(_t("a11y.status_name"))
	_status_label.accessibility_description = _clip(
		status_text if _status_kind != "idle" else _t("a11y.status_idle")
	)
	_status_label.accessibility_live = (
		A11Y_LIVE_ASSERTIVE if _status_kind == "refused" or _status_kind == "select_refused"
		else A11Y_LIVE_POLITE if _status_kind != "idle"
		else A11Y_LIVE_OFF
	)
	_hint.accessibility_name = _clip(hint_text)
	_hint.accessibility_description = _clip(hint_text)
	var button_texts := [
		prev_text, next_text, x_minus_text, x_plus_text, z_minus_text,
		z_plus_text, rotate_text, apply_text, cancel_text,
	]
	var button_descs := [
		_t("a11y.prev_building_desc"),
		_t("a11y.next_building_desc"),
		_t("a11y.nudge_x_minus_desc"),
		_t("a11y.nudge_x_plus_desc"),
		_t("a11y.nudge_z_minus_desc"),
		_t("a11y.nudge_z_plus_desc"),
		_t("a11y.rotate_desc"),
		_t("a11y.apply_desc"),
		_t("a11y.cancel_desc"),
	]
	for index in range(buttons.size()):
		var button: Button = buttons[index]
		button.accessibility_name = _clip(str(button_texts[index]))
		button.accessibility_description = _clip(str(button_descs[index]))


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
		"placement": _entry(_placement_label, "status"),
		"current": _entry(_current_label, "status"),
		"pending": _entry(_pending_label, "status"),
		"status": _entry(_status_label, "status"),
		"hint": _entry(_hint, "status"),
		"prev_building": _entry(_prev, "button"),
		"next_building": _entry(_next, "button"),
		"nudge_x_minus": _entry(_x_minus, "button"),
		"nudge_x_plus": _entry(_x_plus, "button"),
		"nudge_z_minus": _entry(_z_minus, "button"),
		"nudge_z_plus": _entry(_z_plus, "button"),
		"rotate": _entry(_rotate, "button"),
		"apply": _entry(_apply_button, "button"),
		"cancel": _entry(_cancel, "button"),
	}


func snapshot() -> Dictionary:
	return {
		"locale": str(_i18n.locale()),
		"direction": ui_direction(),
		"placement_id": _placement_id,
		"placement_name": _placement_name,
		"recipe_id": _recipe_id,
		"current_x": _current_center.x,
		"current_z": _current_center.y,
		"current_rotation": _current_rotation,
		"rotation_known": _rotation_known,
		"pending_x": _pending_x,
		"pending_z": _pending_z,
		"pending_rotation": _pending_rotation,
		"building_index": _building_index,
		"building_count": _building_count,
		"status_kind": _status_kind,
		"title": str(_title.text) if _title != null else "",
		"placement_text": str(_placement_label.text) if _placement_label != null else "",
		"current_text": str(_current_label.text) if _current_label != null else "",
		"pending_text": str(_pending_label.text) if _pending_label != null else "",
		"status_text": str(_status_label.text) if _status_label != null else "",
		"hint": str(_hint.text) if _hint != null else "",
		"prev_building": str(_prev.text) if _prev != null else "",
		"next_building": str(_next.text) if _next != null else "",
		"nudge_x_minus": str(_x_minus.text) if _x_minus != null else "",
		"nudge_x_plus": str(_x_plus.text) if _x_plus != null else "",
		"nudge_z_minus": str(_z_minus.text) if _z_minus != null else "",
		"nudge_z_plus": str(_z_plus.text) if _z_plus != null else "",
		"rotate": str(_rotate.text) if _rotate != null else "",
		"apply": str(_apply_button.text) if _apply_button != null else "",
		"cancel": str(_cancel.text) if _cancel != null else "",
		"a11y": accessibility_snapshot(),
	}
