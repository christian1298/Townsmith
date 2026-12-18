extends CanvasLayer

## In-editor controls reference.
##
## A read-only modal overlay for the blueprint editor: a titled, grouped list of
## the keys `editor.gd` and `editor_camera.gd` actually bind. It never pauses
## the tree and owns no editing state; the editor opens/closes it, blocks its
## own input while it is open, freezes the fly camera, and keeps the volume and
## remesh loop exactly as they were.
##
## Every key column in `GROUPS` exists in the editor's real bindings; the smoke
## re-presses the documented keys through the editor's own handler so the list
## cannot drift into invented bindings silently. The overlay opens on `?`
## (Shift+/) or F12. Those keys are not bound to anything else in the editor:
## F5/F9 are save/load and F1 is not used here.
##
## Scroll: Up/Down, Page Up/Page Down, Home/End, or the wheel. Esc closes.
## `_input` consumes the keys while open so editor hotkeys never see them.
##
## The footer actions mirror the objectives card: **Show objectives** reopens
## it and **Reset objectives** asks the editor to clear the per-profile card
## state (with a confirmation when a step was already completed). Tab and
## Left/Right reach the two buttons; Enter/Space or `ui_accept` activates the
## focused one.
##
## Screen-reader semantics: the title, hint, each group heading, and every row
## (`<action>` name, `Keys: <keys>` description) carry a localized name and a
## bounded description (≤160 chars). The panel takes focus on open and releases
## it on close, so no other control is left focused.

const EditorI18n = preload("res://editor_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")

signal show_objectives_requested
signal reset_objectives_requested

const A11Y_DESCRIPTION_MAX := 160
## One wheel notch or one line key scrolls this many pixels.
const SCROLL_STEP := 48
## One Page Up / Page Down press scrolls this many pixels.
const SCROLL_PAGE := 240

## Groups and rows. Each row is `[keys, action_key]`; the keys column is a
## literal token, the action column is localized. Group ids are stable for the
## smoke and the accessibility snapshot.
const GROUPS := [
	{
		"id": "move",
		"title_key": "base.editor.controls.group.move",
		"rows": [
			["WASD", "base.editor.controls.row.move"],
			["Space / Ctrl", "base.editor.controls.row.elevate"],
			["Shift", "base.editor.controls.row.boost"],
			["Mouse", "base.editor.controls.row.look"],
		],
	},
	{
		"id": "build",
		"title_key": "base.editor.controls.group.build",
		"rows": [
			["Right click", "base.editor.controls.row.place"],
			["Left click", "base.editor.controls.row.remove"],
			["1-5", "base.editor.controls.row.materials"],
			["6-9", "base.editor.controls.row.props"],
			["X", "base.editor.controls.row.brush"],
			["E", "base.editor.controls.row.door"],
			["Y / Shift+Y", "base.editor.controls.row.door_config"],
			["Ctrl+Z / Ctrl+Y", "base.editor.controls.row.undo"],
		],
	},
	{
		"id": "selection",
		"title_key": "base.editor.controls.group.selection",
		"rows": [
			["R", "base.editor.controls.row.rooms"],
			["[ / ]", "base.editor.controls.row.room_cycle"],
			["H", "base.editor.controls.row.structure"],
		],
	},
	{
		"id": "system",
		"title_key": "base.editor.controls.group.system",
		"rows": [
			["F5 / F9", "base.editor.controls.row.save_load"],
			["L", "base.editor.controls.row.language"],
			["Esc", "base.editor.controls.row.release_mouse"],
			["? / F12", "base.editor.controls.row.help"],
		],
	},
]

var _i18n
var _open := false

var _root: Control
var _panel: PanelContainer
var _title: Label
var _hint: Label
var _scroll: ScrollContainer
var _columns: VBoxContainer
var _group_nodes: Array = []
var _row_nodes: Array = []
var _actions: HBoxContainer
var _show_objectives: Button
var _reset_objectives: Button


func _ready() -> void:
	layer = 95
	_i18n = EditorI18n.new() if _i18n == null else _i18n
	_build_ui()
	_apply_labels()
	_apply_direction()
	_root.visible = false


func configure(p_i18n = null) -> void:
	if p_i18n != null:
		_i18n = p_i18n
	if _root != null:
		_apply_labels()
		_apply_direction()


## Mirror/unmirror the full-rect modal root (docs/16 §11c).
func apply_direction(direction: String) -> void:
	if _root != null and is_instance_valid(_root):
		UiDirection.apply_root(_root, direction)


func _apply_direction() -> void:
	if _i18n != null and _i18n.has_method("direction"):
		apply_direction(str(_i18n.direction()))


# --- ui --------------------------------------------------------------------

func _build_ui() -> void:
	_root = Control.new()
	_root.name = "EditorHelpRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# The modal swallows mouse input instead of letting it reach the volume.
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	# Focusable so the panel is a real focus stop: opening it moves focus into
	# the overlay, closing releases it.
	_root.focus_mode = Control.FOCUS_ALL
	add_child(_root)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.0, 0.0, 0.0, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(center)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.custom_minimum_size = Vector2(720.0, 0.0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.12, 0.96)
	style.border_color = Color(0.98, 0.78, 0.25, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(24)
	_panel.add_theme_stylebox_override("panel", style)
	center.add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 10)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", 28)
	_title.add_theme_color_override("font_color", Color(0.92, 0.95, 1.0))
	column.add_child(_title)

	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.custom_minimum_size = Vector2(660.0, 430.0)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.focus_mode = Control.FOCUS_NONE
	column.add_child(_scroll)

	_columns = VBoxContainer.new()
	_columns.name = "Groups"
	_columns.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_columns.add_theme_constant_override("separation", 14)
	_scroll.add_child(_columns)

	for group in GROUPS:
		_build_group(group)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", 13)
	_hint.add_theme_color_override("font_color", Color(0.62, 0.68, 0.76))
	column.add_child(_hint)

	_actions = HBoxContainer.new()
	_actions.name = "Actions"
	_actions.alignment = BoxContainer.ALIGNMENT_CENTER
	_actions.add_theme_constant_override("separation", 8)
	column.add_child(_actions)

	_show_objectives = _add_action_button("ShowObjectives")
	_show_objectives.pressed.connect(show_objectives_requested.emit)
	_reset_objectives = _add_action_button("ResetObjectives")
	_reset_objectives.pressed.connect(reset_objectives_requested.emit)

	_show_objectives.focus_next = _reset_objectives.get_path()
	_show_objectives.focus_previous = _root.get_path()
	_show_objectives.focus_neighbor_left = _root.get_path()
	_show_objectives.focus_neighbor_right = _reset_objectives.get_path()
	_reset_objectives.focus_next = _root.get_path()
	_reset_objectives.focus_previous = _show_objectives.get_path()
	_reset_objectives.focus_neighbor_left = _show_objectives.get_path()
	_reset_objectives.focus_neighbor_right = _root.get_path()
	_root.focus_next = _show_objectives.get_path()
	_root.focus_previous = _reset_objectives.get_path()


func _add_action_button(node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.focus_mode = Control.FOCUS_ALL
	button.add_theme_font_size_override("font_size", 15)
	_actions.add_child(button)
	return button


func _build_group(group: Dictionary) -> void:
	var box := VBoxContainer.new()
	box.name = "Group_" + str(group.get("id", ""))
	box.add_theme_constant_override("separation", 4)
	_columns.add_child(box)

	var heading := Label.new()
	heading.name = "Heading"
	heading.add_theme_font_size_override("font_size", 17)
	heading.add_theme_color_override("font_color", Color(0.98, 0.78, 0.25))
	box.add_child(heading)
	_group_nodes.append({"id": str(group.get("id", "")), "node": heading})

	var grid := GridContainer.new()
	grid.name = "Rows"
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 18)
	grid.add_theme_constant_override("v_separation", 3)
	box.add_child(grid)

	for row in group.get("rows", []):
		var keys_label := Label.new()
		keys_label.name = "Keys"
		keys_label.custom_minimum_size = Vector2(190.0, 0.0)
		keys_label.add_theme_font_size_override("font_size", 15)
		keys_label.add_theme_color_override("font_color", Color(0.80, 0.86, 0.95))
		grid.add_child(keys_label)
		var action_label := Label.new()
		action_label.name = "Action"
		action_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		action_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		action_label.add_theme_font_size_override("font_size", 15)
		grid.add_child(action_label)
		_row_nodes.append({
			"keys": keys_label,
			"action": action_label,
			"keys_text": str(row[0]),
			"action_key": str(row[1]),
		})


func _apply_labels() -> void:
	if _root == null:
		return
	var title := _t("base.editor.controls.title", "Editor controls")
	_title.text = title
	_root.accessibility_name = _t("base.editor.controls.a11y.title", "Editor controls")
	_title.accessibility_name = _t("base.editor.controls.a11y.title", "Editor controls")
	_title.accessibility_description = _bounded(_t(
		"base.editor.controls.a11y.title",
		"Editor controls"
	))

	for entry in _group_nodes:
		var node: Label = entry["node"]
		var group_title := _t(str(_group_title_key(str(entry["id"]))), "")
		node.text = group_title
		node.accessibility_name = group_title
		node.accessibility_description = _bounded(_t(
			"base.editor.controls.a11y.group",
			"Control group"
		))

	for entry in _row_nodes:
		var keys: Label = entry["keys"]
		var action: Label = entry["action"]
		var keys_text := str(entry["keys_text"])
		var action_text := _t(str(entry["action_key"]), keys_text)
		keys.text = keys_text
		action.text = action_text
		action.accessibility_name = action_text
		action.accessibility_description = _bounded(_t(
			"base.editor.controls.a11y.keys",
			"Keys: {keys}",
			{"keys": keys_text}
		))
		keys.accessibility_name = keys_text
		keys.accessibility_description = action.accessibility_description

	var hint := _t(
		"base.editor.controls.hint",
		"Up/Down or Page Up/Down: scroll · Esc: close"
	)
	_hint.text = hint
	_hint.accessibility_name = _t("base.editor.controls.a11y.hint", "Editor controls help")
	_hint.accessibility_description = _bounded(_t(
		"base.editor.controls.a11y.hint",
		"Scroll with the arrow keys or Page Up and Page Down. Escape closes it."
	))

	var show_text := _t("base.editor.objectives.show", "Show objectives")
	_show_objectives.text = show_text
	_show_objectives.accessibility_name = show_text
	_show_objectives.accessibility_description = _bounded(_t(
		"base.editor.objectives.a11y.show",
		"Close the controls and show the first steps objectives"))

	var reset_text := _t("base.editor.objectives.reset", "Reset objectives")
	_reset_objectives.text = reset_text
	_reset_objectives.accessibility_name = reset_text
	_reset_objectives.accessibility_description = _bounded(_t(
		"base.editor.objectives.a11y.reset",
		"Clear completed objective steps and show the card again"))


func _group_title_key(id: String) -> String:
	for group in GROUPS:
		if str(group.get("id", "")) == id:
			return str(group.get("title_key", ""))
	return ""


func _t(key: String, fallback: String, values: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(values)
	return str(_i18n.t(key, values))


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_DESCRIPTION_MAX:
		return trimmed.substr(0, A11Y_DESCRIPTION_MAX).strip_edges()
	return trimmed


# --- open/close ------------------------------------------------------------

func is_open() -> bool:
	return _open


## Show the reference. Returns false when it was already open. The tree is not
## paused: the editor keeps its volume, history, and remesh loop; only its
## input and the fly camera are held back by the caller.
func open() -> bool:
	if _open:
		return false
	_apply_labels()
	_open = true
	_root.visible = true
	_scroll.scroll_vertical = 0
	_root.grab_focus()
	return true


## Hide the reference and release focus. Returns false when it was already
## closed.
func close() -> bool:
	if not _open:
		return false
	_open = false
	_root.visible = false
	_root.release_focus()
	return true


# --- input -----------------------------------------------------------------

## Keyboard path for the smoke and `_input`. Esc, F12, and Shift+/ close, so
## the two documented open keys toggle the overlay too.
func handle_key(code: int, shift := false) -> bool:
	if not _open:
		return false
	match code:
		KEY_UP:
			_scroll_by(-SCROLL_STEP)
			return true
		KEY_DOWN:
			_scroll_by(SCROLL_STEP)
			return true
		KEY_PAGEUP:
			_scroll_by(-SCROLL_PAGE)
			return true
		KEY_PAGEDOWN:
			_scroll_by(SCROLL_PAGE)
			return true
		KEY_HOME:
			_scroll.scroll_vertical = 0
			return true
		KEY_END:
			_scroll.scroll_vertical = int(_scroll.get_v_scroll_bar().max_value)
			return true
		KEY_ESCAPE, KEY_F12, KEY_QUESTION:
			close()
			return true
		KEY_SLASH:
			if shift:
				close()
				return true
	return false


func _scroll_by(amount: int) -> void:
	var bar := _scroll.get_v_scroll_bar()
	var limit := int(maxf(0.0, bar.max_value - bar.page))
	_scroll.scroll_vertical = clampi(_scroll.scroll_vertical + amount, 0, limit)


func _input(event: InputEvent) -> void:
	if not _open:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var code: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
		if handle_key(code, event.shift_pressed):
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_QUESTION or event.keycode == KEY_F12:
			# Layout-aware fallback: on a QWERTZ board `?` is not Shift+/.
			close()
			get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_scroll_by(-SCROLL_STEP)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_scroll_by(SCROLL_STEP)
		# Swallow clicks so the volume and HUD never see them.
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("ui_right"):
		_focus_action(1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_left"):
		_focus_action(-1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_accept"):
		if handle_action("ui_accept"):
			get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_up"):
		_scroll_by(-SCROLL_STEP)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_down"):
		_scroll_by(SCROLL_STEP)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_page_up"):
		_scroll_by(-SCROLL_PAGE)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_page_down"):
		_scroll_by(SCROLL_PAGE)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


## Focus the first action when neither button has focus; otherwise step through
## the two-button ring. Used by Left/Right and the smoke.
func _focus_action(direction: int) -> void:
	if _show_objectives.has_focus():
		if direction > 0:
			_reset_objectives.grab_focus()
		else:
			_show_objectives.grab_focus()
	elif _reset_objectives.has_focus():
		if direction > 0:
			_show_objectives.grab_focus()
		else:
			_reset_objectives.grab_focus()
	else:
		_show_objectives.grab_focus()


## Gamepad/action path shared by `_input` and the smoke. A activates the
## focused footer button; B closes.
func handle_action(action: String) -> bool:
	if not _open:
		return false
	match action:
		"ui_cancel":
			close()
			return true
		"ui_left":
			_focus_action(-1)
			return true
		"ui_right":
			_focus_action(1)
			return true
		"ui_accept":
			if _show_objectives.has_focus():
				show_objectives_requested.emit()
				return true
			if _reset_objectives.has_focus():
				reset_objectives_requested.emit()
				return true
	return false


# --- smoke interface -------------------------------------------------------

func row_count() -> int:
	return _row_nodes.size()


func action_count() -> int:
	return _actions.get_child_count()


func show_objectives_text() -> String:
	return _show_objectives.text


func reset_objectives_text() -> String:
	return _reset_objectives.text


func group_ids() -> Array:
	var ids: Array = []
	for group in GROUPS:
		ids.append(str(group.get("id", "")))
	return ids


## Every key column the player sees, in render order.
func key_tokens() -> Array:
	var tokens: Array = []
	for entry in _row_nodes:
		tokens.append(str(entry["keys_text"]))
	return tokens


func scroll_offset() -> int:
	return _scroll.scroll_vertical


func focus_owner_path() -> String:
	var owner := get_viewport().gui_get_focus_owner()
	return "" if owner == null else str(owner.get_path())


func row_text(row: int) -> String:
	if row < 0 or row >= _row_nodes.size():
		return ""
	return str((_row_nodes[row]["action"] as Label).text)


func group_text(group_id: String) -> String:
	for entry in _group_nodes:
		if str(entry["id"]) == group_id:
			return str((entry["node"] as Label).text)
	return ""


func accessibility_snapshot() -> Dictionary:
	var groups: Array = []
	for entry in _group_nodes:
		var heading: Label = entry["node"]
		groups.append({
			"id": str(entry["id"]),
			"name": heading.accessibility_name,
			"description": heading.accessibility_description,
		})
	var rows: Array = []
	for entry in _row_nodes:
		var action: Label = entry["action"]
		var keys: Label = entry["keys"]
		rows.append({
			"keys": keys.text,
			"name": action.accessibility_name,
			"description": action.accessibility_description,
		})
	return {
		"locale": _i18n.locale() if _i18n != null else "",
		"title": {
			"name": _title.accessibility_name,
			"description": _title.accessibility_description,
		},
		"hint": {
			"name": _hint.accessibility_name,
			"description": _hint.accessibility_description,
		},
		"groups": groups,
		"rows": rows,
	}
