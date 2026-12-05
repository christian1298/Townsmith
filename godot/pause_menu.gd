extends CanvasLayer

## In-game pause overlay (M0, docs/94).
##
## A `CanvasLayer` so it stays above the HUD and the dashboard while the scene
## tree is paused. `PROCESS_MODE_ALWAYS` keeps the menu's input alive after
## `get_tree().paused = true`; every other node (including the world scene's
## construction and autosave tick) stops.
##
## The menu owns no game state. "Save Now" calls the callback the world scene
## supplies, so persistence stays in `world_placement.gd`; "Main Menu" unpauses
## before changing scenes; "Quit" closes the game. Focus wraps through the four
## buttons, and Up/Down, Enter/A, Esc/B work on both keyboard and gamepad.
##
## Screen-reader semantics: the title, hint, status line, and every button get a
## localized `accessibility_name` and a bounded `accessibility_description`.
## The status line is a polite live region so a save result is announced.

const WorldI18n = preload("res://world_i18n.gd")

const MAIN_MENU_SCENE := "res://main_menu.tscn"
const BUTTON_WIDTH := 320.0
const BUTTON_HEIGHT := 44.0
const A11Y_DESCRIPTION_MAX := 160
## `Control.accessibility_live` values (Godot 4.7 exposes the property but not
## named enum constants).
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1

const BUTTON_IDS := ["resume", "save", "main_menu", "quit"]

var _i18n
var _save_callback := Callable()
var _quit_callback := Callable()
var _main_menu_scene := MAIN_MENU_SCENE
var _save_calls := 0
var _quit_calls := 0
var _open := false
var _focus_index := 0

var _root: Control
var _title: Label
var _hint: Label
var _status: Label
var _buttons_box: VBoxContainer
var _buttons: Array[Button] = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 90
	_i18n = WorldI18n.new() if _i18n == null else _i18n
	_build_ui()
	_apply_labels()
	_root.visible = false


## Wire the world-owned save hook and the scene/callback targets. Called by the
## world scene after the menu is added to the tree; the smoke passes stubs so
## it never writes a save or changes scenes.
func configure(
	p_i18n = null,
	p_save_callback := Callable(),
	p_main_menu_scene := MAIN_MENU_SCENE,
	p_quit_callback := Callable()
) -> void:
	if p_i18n != null:
		_i18n = p_i18n
	_save_callback = p_save_callback
	_quit_callback = p_quit_callback
	_main_menu_scene = p_main_menu_scene if not p_main_menu_scene.is_empty() else MAIN_MENU_SCENE
	if _root != null:
		_apply_labels()


func _build_ui() -> void:
	_root = Control.new()
	_root.name = "PauseRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.0, 0.0, 0.0, 0.62)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)

	var panel := PanelContainer.new()
	panel.name = "Panel"
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color(0.07, 0.09, 0.12, 0.96)
	panel_style.border_color = Color(0.98, 0.78, 0.25, 0.65)
	panel_style.set_border_width_all(1)
	panel_style.set_corner_radius_all(8)
	panel_style.set_content_margin_all(24)
	panel.add_theme_stylebox_override("panel", panel_style)
	center.add_child(panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 10)
	panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", 30)
	_title.add_theme_color_override("font_color", Color(0.92, 0.95, 1.0))
	column.add_child(_title)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0.0, 8.0)
	column.add_child(gap)

	_buttons_box = VBoxContainer.new()
	_buttons_box.name = "Buttons"
	_buttons_box.add_theme_constant_override("separation", 8)
	column.add_child(_buttons_box)

	for index in BUTTON_IDS.size():
		var button := Button.new()
		button.name = "Item_" + str(BUTTON_IDS[index])
		button.custom_minimum_size = Vector2(BUTTON_WIDTH, BUTTON_HEIGHT)
		button.alignment = HORIZONTAL_ALIGNMENT_CENTER
		button.focus_mode = Control.FOCUS_ALL
		button.add_theme_font_size_override("font_size", 19)
		button.pressed.connect(_on_button_pressed.bind(str(BUTTON_IDS[index])))
		button.focus_entered.connect(_on_button_focus.bind(index))
		_buttons_box.add_child(button)
		_buttons.append(button)

	for index in _buttons.size():
		var previous := _buttons[(index - 1 + _buttons.size()) % _buttons.size()]
		var next := _buttons[(index + 1) % _buttons.size()]
		_buttons[index].focus_neighbor_top = previous.get_path()
		_buttons[index].focus_neighbor_bottom = next.get_path()

	_status = Label.new()
	_status.name = "Status"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_color_override("font_color", Color(0.75, 1.0, 0.75))
	_status.accessibility_live = A11Y_LIVE_POLITE
	column.add_child(_status)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", 13)
	_hint.add_theme_color_override("font_color", Color(0.62, 0.68, 0.76))
	column.add_child(_hint)

	_root.accessibility_name = _t("base.ui.pause.title", "Paused")


func _apply_labels() -> void:
	var title := _t("base.ui.pause.title", "Paused")
	_title.text = title
	_root.accessibility_name = title
	_title.accessibility_name = title
	_title.accessibility_description = _bounded(_t("base.ui.pause.a11y.title", title))

	var labels := {
		"resume": _t("base.ui.pause.resume", "Resume"),
		"save": _t("base.ui.pause.save", "Save Now"),
		"main_menu": _t("base.ui.pause.main_menu", "Main Menu"),
		"quit": _t("base.ui.pause.quit", "Quit"),
	}
	var descriptions := {
		"resume": _t("base.ui.pause.a11y.resume", "Closes the pause menu and returns to the game"),
		"save": _t("base.ui.pause.a11y.save", "Saves the settlement immediately"),
		"main_menu": _t("base.ui.pause.a11y.main_menu", "Unpauses and opens the main menu"),
		"quit": _t("base.ui.pause.a11y.quit", "Closes the game"),
	}
	for index in _buttons.size():
		var id := str(BUTTON_IDS[index])
		var label := str(labels[id])
		_buttons[index].text = label
		_buttons[index].accessibility_name = label
		_buttons[index].accessibility_description = _bounded(str(descriptions[id]))

	_hint.text = _t("base.ui.pause.hint", "Up/Down or D-pad: focus · Enter/A: choose · Esc/B: resume")
	_hint.accessibility_name = _t("base.ui.pause.a11y.hint", "Pause menu controls")
	_hint.accessibility_description = _bounded(_hint.text)
	_status.accessibility_name = _t("base.ui.pause.a11y.status", "Pause menu status")
	_status.accessibility_description = _bounded(_status.text)


func _t(key: String, fallback: String) -> String:
	if _i18n == null:
		return fallback
	return str(_i18n.t(key))


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_DESCRIPTION_MAX:
		return trimmed.substr(0, A11Y_DESCRIPTION_MAX).strip_edges()
	return trimmed


# --- open/close ------------------------------------------------------------

func is_open() -> bool:
	return _open


## Show the overlay and pause the tree. Returns false when it was already open.
func open() -> bool:
	if _open:
		return false
	_open = true
	_root.visible = true
	_status.text = ""
	_status.accessibility_description = ""
	get_tree().paused = true
	_set_focus(0)
	return true


## Hide the overlay and unpause the tree.
func resume() -> bool:
	if not _open:
		return false
	_open = false
	_root.visible = false
	get_tree().paused = false
	return true


# --- focus and actions -----------------------------------------------------

func _set_focus(index: int) -> void:
	if _buttons.is_empty():
		return
	_focus_index = wrapi(index, 0, _buttons.size())
	_buttons[_focus_index].grab_focus()


func _move_focus(step: int) -> void:
	_set_focus(_focus_index + step)


func _on_button_focus(index: int) -> void:
	_focus_index = index


func _activate() -> void:
	if _buttons.is_empty():
		return
	_on_button_pressed(str(BUTTON_IDS[_focus_index]))


func _on_button_pressed(id: String) -> void:
	match id:
		"resume":
			resume()
		"save":
			_save_now()
		"main_menu":
			_open_main_menu()
		"quit":
			_quit()


func _save_now() -> void:
	if not _save_callback.is_valid():
		_status.text = _t("base.ui.pause.save_failed", "Save failed.")
		_status.accessibility_description = _bounded(_status.text)
		return
	_save_calls += 1
	var result = _save_callback.call()
	var ok := true if result == null else bool(result)
	_status.text = _t(
		"base.ui.pause.saved" if ok else "base.ui.pause.save_failed",
		"Saved." if ok else "Save failed."
	)
	_status.accessibility_description = _bounded(_status.text)


func _open_main_menu() -> void:
	_open = false
	_root.visible = false
	get_tree().paused = false
	var error := get_tree().change_scene_to_file(_main_menu_scene)
	if error != OK:
		push_error("pause_menu: could not open %s (error %d)" % [_main_menu_scene, error])
		get_tree().quit(1)


func _quit() -> void:
	_quit_calls += 1
	if _quit_callback.is_valid():
		_quit_callback.call()
		return
	get_tree().quit(0)


# --- input -----------------------------------------------------------------

## Keyboard/action path. Kept public so the headless smoke can drive the same
## code without synthesising viewport events.
func handle_key(code: int) -> bool:
	if not _open:
		return false
	match code:
		KEY_UP:
			_move_focus(-1)
			return true
		KEY_DOWN:
			_move_focus(1)
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			_activate()
			return true
		KEY_ESCAPE:
			resume()
			return true
	return false


## Gamepad D-pad/A/B path for the smoke and for `_input`.
func handle_joy_button(button: int) -> bool:
	if not _open:
		return false
	match button:
		JOY_BUTTON_DPAD_UP:
			_move_focus(-1)
			return true
		JOY_BUTTON_DPAD_DOWN:
			_move_focus(1)
			return true
		JOY_BUTTON_A:
			_activate()
			return true
		JOY_BUTTON_B:
			resume()
			return true
	return false


func _input(event: InputEvent) -> void:
	if not _open:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var code: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
		if handle_key(code):
			get_viewport().set_input_as_handled()
		return
	if event is InputEventJoypadButton and event.pressed:
		if handle_joy_button(event.button_index):
			get_viewport().set_input_as_handled()
		return
	# Analog stick or remapped actions.
	if event.is_action_pressed("ui_up"):
		_move_focus(-1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_down"):
		_move_focus(1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_accept"):
		_activate()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_cancel"):
		resume()
		get_viewport().set_input_as_handled()


# --- smoke interface -------------------------------------------------------

func focused_id() -> String:
	if _buttons.is_empty():
		return ""
	return str(BUTTON_IDS[wrapi(_focus_index, 0, BUTTON_IDS.size())])


func save_call_count() -> int:
	return _save_calls


func quit_call_count() -> int:
	return _quit_calls


func main_menu_target() -> String:
	return _main_menu_scene


func accessibility_snapshot() -> Dictionary:
	var buttons: Array = []
	for index in _buttons.size():
		var button := _buttons[index]
		buttons.append({
			"id": str(BUTTON_IDS[index]),
			"name": button.accessibility_name,
			"description": button.accessibility_description,
			"focus_mode": button.focus_mode == Control.FOCUS_ALL,
		})
	return {
		"locale": _i18n.locale() if _i18n != null else "",
		"title": _a11y_entry(_title),
		"buttons": buttons,
		"hint": _a11y_entry(_hint),
		"status": _a11y_entry(_status),
		"main_menu_target": _main_menu_scene,
		"quit_target": "quit",
	}


func _a11y_entry(control: Control) -> Dictionary:
	if control == null:
		return {"name": "", "description": ""}
	return {
		"name": control.accessibility_name,
		"description": control.accessibility_description,
	}
