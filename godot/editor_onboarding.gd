extends CanvasLayer

## First-run onboarding card for the blueprint editor.
##
## A small modal shown once on the first normal editor start: a title, one
## intro line, six key rows, and two buttons. `Start building` dismisses the
## card; `Open controls` dismisses it and asks the editor for the full
## `editor_help.gd` overlay. Either path marks the card as seen in
## `user://editor_onboarding.cfg`, so the next start stays clean.
##
## The card never pauses the tree and owns no editing state: no volume edit, no
## remesh, no history batch. The editor blocks its own input and the fly camera
## while the card is open, exactly like the help overlay.
##
## Mouse: the full-rect root stops clicks from reaching the volume and the
## buttons take focus. Keyboard: the primary button takes focus on open, Tab
## and the arrow keys move between the two buttons, Enter/Space activates the
## focused button, and Esc dismisses.
##
## Screen-reader semantics: the title, intro, every key row, and both buttons
## carry a localized name and a bounded description (≤160 chars).

const EditorI18n = preload("res://editor_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")
const Design = preload("res://ui_theme.gd")

const CONFIG_PATH := "user://editor_onboarding.cfg"
const CONFIG_SECTION := "onboarding"
const SEEN_KEY := "seen"
const A11Y_DESCRIPTION_MAX := 160

## One row is `[keys token, localized action key]`. The key tokens mirror the
## bindings in `editor.gd` and `editor_camera.gd`; the help overlay is the
## full list and this card only carries the first-run essentials.
const ROWS := [
	["WASD", "base.editor.onboarding.row.move"],
	["1-9", "base.editor.onboarding.row.palette"],
	["Right click / Left click", "base.editor.onboarding.row.place_remove"],
	["F5 / F9", "base.editor.onboarding.row.save_load"],
	["Ctrl+Z / Ctrl+Y", "base.editor.onboarding.row.undo"],
	["? / F12", "base.editor.onboarding.row.help"],
]

signal dismissed
signal controls_requested

var _i18n
var _open := false

var _root: Control
var _panel: PanelContainer
var _title: Label
var _intro: Label
var _row_nodes: Array = []
var _primary: Button
var _controls: Button


func _ready() -> void:
	layer = 96
	_i18n = EditorI18n.new() if _i18n == null else _i18n
	_build_ui()
	_apply_labels()
	_apply_direction()
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)
	_root.visible = false


## Re-resolve every recorded semantic role from the active theme mode. The
## card lives under a CanvasLayer, outside the root theme's reach; visual only
## and safe to call repeatedly.
func apply_theme() -> void:
	Design.replay_roles(self)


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


# --- persistence -----------------------------------------------------------

## True once any dismissal wrote `seen = true`. A missing or unreadable file
## counts as unseen: the first run must show the card.
func has_seen() -> bool:
	var config := ConfigFile.new()
	if config.load(CONFIG_PATH) != OK:
		return false
	return bool(config.get_value(CONFIG_SECTION, SEEN_KEY, false))


func mark_seen() -> void:
	var config := ConfigFile.new()
	config.load(CONFIG_PATH)
	config.set_value(CONFIG_SECTION, SEEN_KEY, true)
	config.save(CONFIG_PATH)


# --- ui --------------------------------------------------------------------

func _build_ui() -> void:
	_root = Control.new()
	_root.name = "EditorOnboardingRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# Stop mouse input at the overlay so the volume never sees a click; the
	# buttons are children and still receive their own presses.
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.focus_mode = Control.FOCUS_ALL
	add_child(_root)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.0, 0.0, 0.0, 0.5)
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
	_panel.custom_minimum_size = Vector2(560.0, 0.0)
	Design.set_style_role(_panel, "panel", _panel_style)
	center.add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", Design.SPACE_M)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", Design.TYPE_HEADING)
	Design.set_color_role(_title, "font_color", "text")
	column.add_child(_title)

	_intro = Label.new()
	_intro.name = "Intro"
	_intro.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_intro.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_intro, "font_color", "text_muted")
	column.add_child(_intro)

	var grid := GridContainer.new()
	grid.name = "Rows"
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", Design.SPACE_L)
	grid.add_theme_constant_override("v_separation", Design.SPACE_XS)
	column.add_child(grid)

	for row in ROWS:
		var keys_label := Label.new()
		keys_label.name = "Keys"
		keys_label.custom_minimum_size = Vector2(170.0, 0.0)
		keys_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		Design.set_color_role(keys_label, "font_color", "text_muted")
		grid.add_child(keys_label)
		var action_label := Label.new()
		action_label.name = "Action"
		action_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		action_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		action_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		Design.set_color_role(action_label, "font_color", "text")
		grid.add_child(action_label)
		_row_nodes.append({
			"keys": keys_label,
			"action": action_label,
			"keys_text": str(row[0]),
			"action_key": str(row[1]),
		})

	var buttons := HBoxContainer.new()
	buttons.name = "Buttons"
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", Design.SPACE_M)
	column.add_child(buttons)

	_controls = Button.new()
	_controls.name = "OpenControls"
	_controls.focus_mode = Control.FOCUS_ALL
	_controls.pressed.connect(activate_controls)
	_style_button(_controls, Design.BUTTON_SECONDARY)
	buttons.add_child(_controls)

	_primary = Button.new()
	_primary.name = "StartBuilding"
	_primary.focus_mode = Control.FOCUS_ALL
	_primary.pressed.connect(activate_primary)
	_style_button(_primary, Design.BUTTON_PRIMARY)
	buttons.add_child(_primary)


## Apply a design-system button preset. The card lives under a CanvasLayer, so
## it does not inherit the root theme and every state is set explicitly. The
## preset is recorded as a refresh role so a live theme switch re-resolves it.
func _style_button(button: Button, kind: String) -> void:
	button.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_refresh_role(button, "editor_onboarding_button", _render_button.bind(button, kind))
	_render_button(button, kind)


func _render_button(button: Button, kind: String) -> void:
	var styles := Design.button_styles(kind)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(kind)
	for item in colors:
		button.add_theme_color_override(item, colors[item])


## Modal surface for the onboarding card.
func _panel_style() -> StyleBox:
	return Design.box(
		Design.surface(),
		Design.border(),
		1,
		Design.RADIUS_MODAL,
		Vector4(Design.SPACE_XL, Design.SPACE_XL, Design.SPACE_XL, Design.SPACE_XL)
	)


func _apply_labels() -> void:
	if _root == null:
		return
	var title := _t("base.editor.onboarding.title", "Welcome to the blueprint editor")
	_title.text = title
	_root.accessibility_name = _t(
		"base.editor.onboarding.a11y.title", "Welcome to the blueprint editor")
	_root.accessibility_description = _bounded(_t(
		"base.editor.onboarding.a11y.intro",
		"Build a structure, save it as a blueprint, and place it in the world."))
	_title.accessibility_name = _root.accessibility_name
	_title.accessibility_description = _root.accessibility_description

	var intro := _t(
		"base.editor.onboarding.intro",
		"Build a structure, save it as a .tsbp, and place it in the world.")
	_intro.text = intro
	_intro.accessibility_name = _t(
		"base.editor.onboarding.a11y.intro",
		"Build a structure, save it as a blueprint, and place it in the world.")
	_intro.accessibility_description = _bounded(_t(
		"base.editor.onboarding.a11y.choice",
		"Choose Start building or Open controls."))

	for entry in _row_nodes:
		var keys: Label = entry["keys"]
		var action: Label = entry["action"]
		var keys_text := str(entry["keys_text"])
		var action_text := _t(str(entry["action_key"]), keys_text)
		keys.text = keys_text
		action.text = action_text
		action.accessibility_name = action_text
		action.accessibility_description = _bounded(_t(
			"base.editor.onboarding.a11y.row", "Keys: {keys}", {"keys": keys_text}))
		keys.accessibility_name = keys_text
		keys.accessibility_description = action.accessibility_description

	var primary := _t("base.editor.onboarding.primary", "Start building")
	_primary.text = primary
	_primary.accessibility_name = primary
	_primary.accessibility_description = _bounded(_t(
		"base.editor.onboarding.a11y.primary",
		"Close this card and start building"))

	var controls := _t("base.editor.onboarding.controls", "Open controls")
	_controls.text = controls
	_controls.accessibility_name = controls
	_controls.accessibility_description = _bounded(_t(
		"base.editor.onboarding.a11y.controls",
		"Close this card and open the full controls list"))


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


## Show the card and give the primary button focus. Returns false when it was
## already open. Marking seen happens on dismissal, never on open.
func open() -> bool:
	if _open:
		return false
	_apply_labels()
	_open = true
	_root.visible = true
	_primary.grab_focus()
	return true


## Hide the card, write `seen = true`, and release focus. Returns false when it
## was already closed. Every dismissal path (primary, controls, Esc, or a
## programmatic close) goes through here so the marker cannot be missed.
func close() -> bool:
	if not _open:
		return false
	_open = false
	_root.visible = false
	_root.release_focus()
	mark_seen()
	dismissed.emit()
	return true


func activate_primary() -> void:
	if not _open:
		return
	close()


func activate_controls() -> void:
	if not _open:
		return
	if close():
		controls_requested.emit()


# --- input -----------------------------------------------------------------

## Keyboard path shared by `_input` and the smoke. Esc dismisses; Enter, KP
## Enter, and Space activate the focused button (primary unless the secondary
## button has focus).
func handle_key(code: int) -> bool:
	if not _open:
		return false
	match code:
		KEY_ESCAPE:
			close()
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			if _controls.has_focus():
				activate_controls()
			else:
				activate_primary()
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
		# The two documented dismiss keys also cover a QWERTZ board where `?`
		# is not Shift+/.
		if event.keycode == KEY_QUESTION or event.keycode == KEY_F12:
			close()
			get_viewport().set_input_as_handled()


# --- smoke interface -------------------------------------------------------

func row_count() -> int:
	return _row_nodes.size()


func row_text(row: int) -> String:
	if row < 0 or row >= _row_nodes.size():
		return ""
	return str((_row_nodes[row]["action"] as Label).text)


func row_keys(row: int) -> String:
	if row < 0 or row >= _row_nodes.size():
		return ""
	return str((_row_nodes[row]["keys"] as Label).text)


func primary_focused() -> bool:
	return _primary != null and _primary.has_focus()


func focus_owner_path() -> String:
	var owner := get_viewport().gui_get_focus_owner()
	return "" if owner == null else str(owner.get_path())


func accessibility_snapshot() -> Dictionary:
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
		"intro": {
			"name": _intro.accessibility_name,
			"description": _intro.accessibility_description,
		},
		"rows": rows,
		"primary": {
			"name": _primary.accessibility_name,
			"description": _primary.accessibility_description,
		},
		"controls": {
			"name": _controls.accessibility_name,
			"description": _controls.accessibility_description,
		},
	}
