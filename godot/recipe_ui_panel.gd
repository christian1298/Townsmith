extends PanelContainer

## Focusable developer workshop-recipe panel for the 3D multiplayer client.
##
## This panel is presentation only: it renders the selected placement's
## authoritative name/current recipe and the locally pending recipe choice.
## It never sends a command or predicts a switch. `mp_world_client.gd` owns the
## socket and feeds every authoritative result/refusal back through
## `set_state()` / `set_status()`; an accepted switch is only shown after the
## server's `set_workshop_recipe_result` and refresh, while a refusal leaves the
## previous authoritative recipe in place and surfaces the stable code plus the
## server message honestly.
##
## Controls: focusable/clickable Previous, Next, Apply, and Cancel buttons with
## tooltips, keyboard focus navigation (Tab/Shift+Tab and arrow keys through
## focus neighbors), Enter/Space/A activation, direct A/D cycling, and Esc/B
## cancel. `ui_direction.gd` mirrors the root for RTL layouts; ids, names,
## recipes, checksums, and the status/error line keep explicit LTR text flow.
##
## Localization: every player-facing label, tooltip, and accessibility name or
## description resolves through `WorldI18n` under `base.ui.mp_recipe.*`
## (EN/DE tables plus loaded language packs via `set_locale`). Dynamic a11y
## descriptions are clipped to `A11Y_LIMIT` (120 characters) after params, so a
## long placement name or server message cannot outgrow the bounded contract.

signal pending_changed(recipe_id: String)
signal apply_requested(recipe_id: String)
signal cancel_requested

const WorldI18n = preload("res://world_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")

const KEY_PREFIX := "base.ui.mp_recipe."
const RECIPE_IDS := ["planks", "clothing"]
const A11Y_LIMIT := 120
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2
const NOT_AVAILABLE := "—"
const PANEL_WIDTH := 420.0

var _i18n = WorldI18n.new("en")
var _placement_id := 0
var _placement_name := ""
var _current_id := ""
var _current_name := ""
var _pending_id := ""
var _status_kind := "idle"
var _status_recipe := ""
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
	name = "WorldClientRecipeUIPanel"
	custom_minimum_size = Vector2(PANEL_WIDTH, 0.0)
	focus_mode = Control.FOCUS_NONE
	_panel_style = StyleBoxFlat.new()
	_panel_style.set_border_width_all(1)
	_panel_style.set_content_margin_all(10.0)
	add_theme_stylebox_override("panel", _panel_style)

	_box = VBoxContainer.new()
	_box.name = "RecipeUIRows"
	_box.add_theme_constant_override("separation", 4)
	add_child(_box)

	_title = Label.new()
	_title.name = "RecipeUITitle"
	_title.add_theme_font_size_override("font_size", 15)
	_box.add_child(_title)

	_placement_label = Label.new()
	_placement_label.name = "RecipeUIPlacement"
	_placement_label.add_theme_font_size_override("font_size", 13)
	_placement_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_box.add_child(_placement_label)

	_current_label = Label.new()
	_current_label.name = "RecipeUICurrent"
	_current_label.add_theme_font_size_override("font_size", 13)
	_box.add_child(_current_label)

	_pending_label = Label.new()
	_pending_label.name = "RecipeUIPending"
	_pending_label.add_theme_font_size_override("font_size", 13)
	_box.add_child(_pending_label)

	_status_label = Label.new()
	_status_label.name = "RecipeUIStatus"
	_status_label.add_theme_font_size_override("font_size", 12)
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_box.add_child(_status_label)

	_hint = Label.new()
	_hint.name = "RecipeUIHint"
	_hint.add_theme_font_size_override("font_size", 11)
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_box.add_child(_hint)

	var row := HBoxContainer.new()
	row.name = "RecipeUIButtons"
	row.add_theme_constant_override("separation", 6)
	_box.add_child(row)

	_prev = _make_button("RecipeUIPrev", "prev")
	row.add_child(_prev)
	_next = _make_button("RecipeUINext", "next")
	row.add_child(_next)
	_apply_button = _make_button("RecipeUIApply", "apply")
	row.add_child(_apply_button)
	_cancel = _make_button("RecipeUICancel", "cancel")
	row.add_child(_cancel)

	_prev.pressed.connect(_on_prev_pressed)
	_next.pressed.connect(_on_next_pressed)
	_apply_button.pressed.connect(_on_apply_pressed)
	_cancel.pressed.connect(_on_cancel_pressed)


func _make_button(node_name: String, action: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.custom_minimum_size = Vector2(0.0, 30.0)
	button.set_meta("recipe_action", action)
	return button


func _wire_focus() -> void:
	if _prev == null or not is_inside_tree():
		return
	_prev.focus_neighbor_left = _prev.get_path_to(_cancel)
	_prev.focus_neighbor_right = _prev.get_path_to(_next)
	_next.focus_neighbor_left = _next.get_path_to(_prev)
	_next.focus_neighbor_right = _next.get_path_to(_apply_button)
	_apply_button.focus_neighbor_left = _apply_button.get_path_to(_next)
	_apply_button.focus_neighbor_right = _apply_button.get_path_to(_cancel)
	_cancel.focus_neighbor_left = _cancel.get_path_to(_apply_button)
	_cancel.focus_neighbor_right = _cancel.get_path_to(_prev)


func _buttons() -> Array:
	return [_prev, _next, _apply_button, _cancel]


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
	current_id: String,
	current_name: String,
	pending_id: String,
) -> void:
	_placement_id = placement_id
	_placement_name = placement_name
	_current_id = current_id
	_current_name = current_name
	_pending_id = pending_id
	_refresh()


func set_pending(pending_id: String) -> void:
	_pending_id = pending_id
	_refresh()


func set_status(kind: String, recipe_id: String = "", code: String = "", message: String = "") -> void:
	_status_kind = kind
	_status_recipe = recipe_id
	_status_code = code
	_status_message = message
	_refresh()


func current_recipe_id() -> String:
	return _current_id


func pending_recipe_id() -> String:
	return _pending_id


func status_kind() -> String:
	return _status_kind


func placement_id() -> int:
	return _placement_id


func next_recipe_id(step: int) -> String:
	var index := RECIPE_IDS.find(_pending_id)
	if index < 0:
		index = RECIPE_IDS.find(_current_id)
	if index < 0:
		index = 0 if step >= 0 else RECIPE_IDS.size() - 1
	else:
		index = ((index + step) % RECIPE_IDS.size() + RECIPE_IDS.size()) % RECIPE_IDS.size()
	return str(RECIPE_IDS[index])


func _cycle(step: int) -> bool:
	var next_id := next_recipe_id(step)
	_pending_id = next_id
	_refresh()
	pending_changed.emit(next_id)
	return true


func press_prev() -> bool:
	return _cycle(-1)


func press_next() -> bool:
	return _cycle(1)


func press_apply() -> bool:
	var recipe_id := _pending_id
	if recipe_id.is_empty():
		return false
	apply_requested.emit(recipe_id)
	return true


func press_cancel() -> bool:
	cancel_requested.emit()
	return true


func _on_prev_pressed() -> void:
	press_prev()


func _on_next_pressed() -> void:
	press_next()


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
			press_prev()
			get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_D:
			press_next()
			get_viewport().set_input_as_handled()
			return
	elif event is InputEventJoypadButton and event.pressed:
		if event.is_action_pressed("ui_cancel"):
			press_cancel()
			get_viewport().set_input_as_handled()
			return


func _t(key: String, params: Dictionary = {}) -> String:
	return _i18n.t(KEY_PREFIX + key, params) if _i18n != null else key


func _display_recipe(recipe_id: String, fallback: String = "") -> String:
	if recipe_id.is_empty():
		return NOT_AVAILABLE
	var key := "recipe." + recipe_id
	var full_key := KEY_PREFIX + key
	var localized := ""
	if _i18n != null and _i18n.has_key(full_key):
		localized = _i18n.t(full_key)
	if not localized.is_empty():
		return localized
	if not fallback.is_empty():
		return fallback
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
		"accepted":
			return _t("status.accepted", {
				"recipe": _display_recipe(_status_recipe),
			})
		"pending":
			return _t("status.pending", {
				"recipe": _display_recipe(_status_recipe),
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
	var current_text := (
		_t("current", {"recipe": _display_recipe(_current_id, _current_name)})
		if not _current_id.is_empty()
		else _t("current_none")
	)
	var pending_text := (
		_t("pending", {"recipe": _display_recipe(_pending_id)})
		if not _pending_id.is_empty()
		else _t("pending_none")
	)
	var hint_text := _t("hint")
	var status_text := _status_text()
	var prev_text := _t("prev")
	var next_text := _t("next")
	var apply_text := _t("apply")
	var cancel_text := _t("cancel")
	var prev_tip := _t("tooltip.prev")
	var next_tip := _t("tooltip.next")
	var apply_tip := _t("tooltip.apply")
	var cancel_tip := _t("tooltip.cancel")

	_title.text = title
	_placement_label.text = placement_text
	_current_label.text = current_text
	_pending_label.text = pending_text
	_status_label.text = status_text
	_hint.text = hint_text
	_prev.text = prev_text
	_next.text = next_text
	_apply_button.text = apply_text
	_cancel.text = cancel_text
	for button in [_prev, _next, _apply_button, _cancel]:
		button.tooltip_text = _clip(
			prev_tip if button == _prev else next_tip if button == _next
			else apply_tip if button == _apply_button else cancel_tip
		)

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
			"recipe": _display_recipe(_current_id, _current_name),
		})
		if not _current_id.is_empty()
		else _t("a11y.current_none")
	)
	_pending_label.accessibility_name = _clip(_t("a11y.pending_name"))
	_pending_label.accessibility_description = _clip(
		_t("a11y.pending_desc", {"recipe": _display_recipe(_pending_id)})
		if not _pending_id.is_empty()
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
		live = live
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
		"prev": _entry(_prev, "button"),
		"next": _entry(_next, "button"),
		"apply": _entry(_apply_button, "button"),
		"cancel": _entry(_cancel, "button"),
	}


func snapshot() -> Dictionary:
	return {
		"locale": str(_i18n.locale()),
		"direction": ui_direction(),
		"placement_id": _placement_id,
		"placement_name": _placement_name,
		"current_id": _current_id,
		"pending_id": _pending_id,
		"status_kind": _status_kind,
		"title": str(_title.text) if _title != null else "",
		"placement_text": str(_placement_label.text) if _placement_label != null else "",
		"current_text": str(_current_label.text) if _current_label != null else "",
		"pending_text": str(_pending_label.text) if _pending_label != null else "",
		"status_text": str(_status_label.text) if _status_label != null else "",
		"hint": str(_hint.text) if _hint != null else "",
		"prev": str(_prev.text) if _prev != null else "",
		"next": str(_next.text) if _next != null else "",
		"apply": str(_apply_button.text) if _apply_button != null else "",
		"cancel": str(_cancel.text) if _cancel != null else "",
		"a11y": accessibility_snapshot(),
	}
