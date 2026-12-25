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
## Filter: a focusable LineEdit and Clear button above the list filter rows
## live (trimmed case-insensitive substring) over the localized action label,
## the literal key tokens, and the localized group title. Groups and rows keep
## their deterministic order; groups with zero matches hide, a visible count
## reads `Showing X of Y shortcuts`, and a localized no-match state is shown
## separately from an empty list. Clear restores the full list. Opening the
## overlay resets the filter to empty and focuses the filter field. `/` while
## the filter is not focused, Ctrl+F anywhere, or Ctrl+F from the editor opens
## or focuses the filter without colliding with an editor binding.
##
## Scroll: Up/Down, Page Up/Page Down, Home/End, or the wheel. Esc clears a
## non-empty filter first and closes on the next press (or immediately when
## empty). `_input` consumes the keys while open so editor hotkeys never see
## them; while the filter field owns focus, printable keys and text editing
## shortcuts are left to the LineEdit so typing never triggers a hotkey or
## closes the overlay.
##
## The footer actions mirror the objectives card: **Show objectives** reopens
## it and **Reset objectives** asks the editor to clear the per-profile card
## state (with a confirmation when a step was already completed). Tab and
## Shift+Tab cycle the modal ring through the filter, Clear (when enabled),
## and the two footer buttons; D-pad Left/Right cycles the same ring. Enter,
## Space, or gamepad A activates the focused control; B mirrors Esc.
##
## Screen-reader semantics: the title, hint, filter field/button, status,
## no-match label, each group heading, and every visible row (`<action>` name,
## `Keys: <keys>` description) carry a localized name and a bounded
## description (≤160 chars). Filter changes announce through a zero-alpha
## polite live region at the root. The panel takes focus on open and restores
## the previous focus on close.

const EditorI18n = preload("res://editor_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")
const Design = preload("res://ui_theme.gd")

signal show_objectives_requested
signal reset_objectives_requested

const A11Y_DESCRIPTION_MAX := 160
const A11Y_LIVE_POLITE := 1
const FILTER_MAX_LENGTH := 64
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
var _filter_text := ""
var _filter_updating := false
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
var _previous_focus: Control = null

var _root: Control
var _panel: PanelContainer
var _title: Label
var _filter_bar: HBoxContainer
var _filter_label: Label
var _filter_edit: LineEdit
var _clear_button: Button
var _filter_status: Label
var _hint: Label
var _scroll: ScrollContainer
var _columns: VBoxContainer
var _empty_label: Label
var _group_nodes: Array = []
var _row_nodes: Array = []
var _actions: HBoxContainer
var _show_objectives: Button
var _reset_objectives: Button
var _a11y: Label


func _ready() -> void:
	layer = 95
	_i18n = EditorI18n.new() if _i18n == null else _i18n
	_build_ui()
	_apply_labels()
	_apply_direction()
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)
	_root.visible = false


## Re-resolve every recorded semantic role from the active theme mode. The
## overlay lives under a CanvasLayer, outside the root theme's reach; visual
## only and safe to call repeatedly.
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
	_root.gui_input.connect(_on_root_gui_input)
	add_child(_root)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.0, 0.0, 0.0, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.custom_minimum_size = Vector2(720.0, 0.0)
	Design.set_style_role(_panel, "panel", _panel_style)
	center.add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", Design.SPACE_M)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", Design.TYPE_DISPLAY)
	Design.set_color_role(_title, "font_color", "text")
	column.add_child(_title)

	_build_filter_bar(column)

	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.custom_minimum_size = Vector2(660.0, 430.0)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.focus_mode = Control.FOCUS_NONE
	Design.set_refresh_role(_scroll, "editor_help_scroll", _refresh_scroll)
	_refresh_scroll()
	column.add_child(_scroll)

	_columns = VBoxContainer.new()
	_columns.name = "Groups"
	_columns.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_columns.add_theme_constant_override("separation", Design.SPACE_M)
	_scroll.add_child(_columns)

	for group in GROUPS:
		_build_group(group)

	_empty_label = Label.new()
	_empty_label.name = "Empty"
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_empty_label, "font_color", "text_muted")
	_empty_label.visible = false
	_columns.add_child(_empty_label)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_hint, "font_color", "text_muted")
	column.add_child(_hint)

	_actions = HBoxContainer.new()
	_actions.name = "Actions"
	_actions.alignment = BoxContainer.ALIGNMENT_CENTER
	_actions.add_theme_constant_override("separation", Design.SPACE_S)
	column.add_child(_actions)

	_show_objectives = _add_action_button("ShowObjectives")
	_show_objectives.pressed.connect(show_objectives_requested.emit)
	_reset_objectives = _add_action_button("ResetObjectives")
	_reset_objectives.pressed.connect(reset_objectives_requested.emit)

	_build_a11y_region()
	_wire_focus_neighbors()


func _build_filter_bar(column: VBoxContainer) -> void:
	_filter_bar = HBoxContainer.new()
	_filter_bar.name = "FilterBar"
	_filter_bar.add_theme_constant_override("separation", Design.SPACE_S)
	column.add_child(_filter_bar)

	_filter_label = Label.new()
	_filter_label.name = "FilterLabel"
	_filter_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_filter_label, "font_color", "text_muted")
	_filter_bar.add_child(_filter_label)

	_filter_edit = LineEdit.new()
	_filter_edit.name = "Filter"
	_filter_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_filter_edit.custom_minimum_size = Vector2(0.0, 32.0)
	_filter_edit.focus_mode = Control.FOCUS_ALL
	_filter_edit.max_length = FILTER_MAX_LENGTH
	_filter_edit.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	Design.set_color_role(_filter_edit, "font_color", "text")
	Design.set_color_role(_filter_edit, "font_placeholder_color", "text_faint")
	Design.set_style_role(_filter_edit, "normal", Design.input)
	Design.set_style_role(_filter_edit, "focus", Design.input_focus)
	_filter_edit.text_changed.connect(_on_filter_changed)
	_filter_bar.add_child(_filter_edit)

	_clear_button = Button.new()
	_clear_button.name = "ClearFilter"
	_clear_button.custom_minimum_size = Vector2(140.0, 32.0)
	_clear_button.focus_mode = Control.FOCUS_ALL
	_style_button(_clear_button, Design.BUTTON_SECONDARY)
	_clear_button.disabled = true
	_clear_button.pressed.connect(_on_clear_pressed)
	_filter_bar.add_child(_clear_button)

	_filter_status = Label.new()
	_filter_status.name = "FilterStatus"
	_filter_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_filter_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_filter_status.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_filter_status, "font_color", "accent")
	_filter_status.visible = false
	column.add_child(_filter_status)


## Apply a design-system button preset. The overlay lives under a CanvasLayer,
## so it does not inherit the root theme and every state is set explicitly.
## The preset is recorded as a refresh role so a live theme switch re-resolves
## it from the active palette.
func _style_button(button: Button, kind: String) -> void:
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_refresh_role(button, "editor_help_button", _render_button.bind(button, kind))
	_render_button(button, kind)


func _render_button(button: Button, kind: String) -> void:
	var styles := Design.button_styles(kind)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(kind)
	for item in colors:
		button.add_theme_color_override(item, colors[item])


## Modal surface for the overlay panel.
func _panel_style() -> StyleBox:
	return Design.box(
		Design.surface(),
		Design.border(),
		1,
		Design.RADIUS_MODAL,
		Vector4(Design.SPACE_XL, Design.SPACE_XL, Design.SPACE_XL, Design.SPACE_XL)
	)


## Scroll chrome depends on the active palette, so it is rebuilt on replay.
func _refresh_scroll() -> void:
	if _scroll != null:
		_scroll.theme = Design.scroll_theme()


func _build_a11y_region() -> void:
	# Zero-alpha polite live region at the always-visible root so filter counts
	# and no-match announcements reach a screen reader after rows hide.
	_a11y = Label.new()
	_a11y.name = "EditorHelpA11y"
	_a11y.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_a11y.custom_minimum_size = Vector2(1.0, 1.0)
	_a11y.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_a11y.focus_mode = Control.FOCUS_NONE
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	_root.add_child(_a11y)


func _wire_focus_neighbors() -> void:
	var filter_path := _filter_edit.get_path()
	var clear_path := _clear_button.get_path()
	var show_path := _show_objectives.get_path()
	var reset_path := _reset_objectives.get_path()
	var root_path := _root.get_path()
	_filter_edit.focus_next = clear_path
	_filter_edit.focus_previous = root_path
	_filter_edit.focus_neighbor_left = root_path
	_filter_edit.focus_neighbor_right = clear_path
	_clear_button.focus_next = show_path
	_clear_button.focus_previous = filter_path
	_clear_button.focus_neighbor_left = filter_path
	_clear_button.focus_neighbor_right = show_path
	_show_objectives.focus_next = reset_path
	_show_objectives.focus_previous = clear_path
	_show_objectives.focus_neighbor_left = clear_path
	_show_objectives.focus_neighbor_right = reset_path
	_reset_objectives.focus_next = root_path
	_reset_objectives.focus_previous = show_path
	_reset_objectives.focus_neighbor_left = show_path
	_reset_objectives.focus_neighbor_right = root_path
	_root.focus_next = filter_path
	_root.focus_previous = reset_path
	_root.focus_neighbor_left = reset_path
	_root.focus_neighbor_right = filter_path


func _add_action_button(node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.focus_mode = Control.FOCUS_ALL
	_style_button(button, Design.BUTTON_SECONDARY)
	button.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_actions.add_child(button)
	return button


func _build_group(group: Dictionary) -> void:
	var box := VBoxContainer.new()
	box.name = "Group_" + str(group.get("id", ""))
	box.add_theme_constant_override("separation", Design.SPACE_XS)
	_columns.add_child(box)

	var heading := Label.new()
	heading.name = "Heading"
	heading.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(heading, "font_color", "accent")
	box.add_child(heading)
	_group_nodes.append({
		"id": str(group.get("id", "")),
		"title_key": str(group.get("title_key", "")),
		"node": heading,
		"box": box,
	})

	var grid := GridContainer.new()
	grid.name = "Rows"
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", Design.SPACE_L)
	grid.add_theme_constant_override("v_separation", Design.SPACE_XS)
	box.add_child(grid)

	for row in group.get("rows", []):
		var keys_label := Label.new()
		keys_label.name = "Keys"
		keys_label.custom_minimum_size = Vector2(190.0, 0.0)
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
			"group_id": str(group.get("id", "")),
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

	var filter_name := _t(
		"base.editor.controls.filter.a11y_name", "Filter shortcuts")
	var filter_desc := _t(
		"base.editor.controls.filter.a11y_desc",
		"Type to filter shortcuts by action, key, or group.")
	_filter_label.text = _t("base.editor.controls.filter.label", "Filter")
	_filter_label.accessibility_name = _bounded(filter_name)
	_filter_label.accessibility_description = _bounded(filter_desc)
	_filter_edit.placeholder_text = _t(
		"base.editor.controls.filter.placeholder", "Action, key, or group")
	_sync_filter_field()
	_filter_edit.accessibility_name = _bounded(filter_name)
	_filter_edit.accessibility_description = _bounded(filter_desc)
	var clear_text := _t("base.editor.controls.filter.clear", "Clear filter")
	_clear_button.text = clear_text
	_clear_button.accessibility_name = _bounded(clear_text)
	_clear_button.accessibility_description = _bounded(_t(
		"base.editor.controls.filter.clear_desc",
		"Clear the filter and show every shortcut."))

	for entry in _group_nodes:
		var node: Label = entry["node"]
		var group_title := _t(
			str(entry.get("title_key", _group_title_key(str(entry["id"])))), "")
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
		"Tab: focus · Up/Down: scroll · / or Ctrl+F: filter · Esc: clear/close"
	)
	_hint.text = hint
	_hint.accessibility_name = _t("base.editor.controls.a11y.hint", "Editor controls help")
	_hint.accessibility_description = _bounded(_t(
		"base.editor.controls.a11y.hint",
		"Type to filter. Arrows or Page Up/Down scroll. Esc clears the filter or closes."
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

	_apply_filter_visibility()


func _apply_filter_visibility() -> void:
	if _root == null:
		return
	var query := _normalized_query()
	var active := not query.is_empty()
	var shown := 0
	for entry in _group_nodes:
		var box: VBoxContainer = entry["box"]
		var group_id := str(entry["id"])
		var matched := 0
		for row_entry in _row_nodes:
			if str(row_entry["group_id"]) != group_id:
				continue
			var row_matches := not active or _row_matches(row_entry, query)
			(row_entry["keys"] as Label).visible = row_matches
			(row_entry["action"] as Label).visible = row_matches
			if row_matches:
				matched += 1
		box.visible = matched > 0
		shown += matched
	if _filter_status != null:
		_filter_status.visible = active
		if active:
			_filter_status.text = _t(
				"base.editor.controls.filter.showing",
				"Showing {shown} of {total} shortcuts",
				{"shown": _fmt_int(shown), "total": _fmt_int(_row_nodes.size())}
			)
		else:
			_filter_status.text = ""
		_filter_status.accessibility_name = _bounded(_filter_status.text)
		_filter_status.accessibility_description = _bounded(_filter_status.text)
	if _empty_label != null:
		var no_match := active and shown == 0
		_empty_label.visible = no_match
		if no_match:
			_empty_label.text = _t(
				"base.editor.controls.filter.empty",
				"No shortcuts match. Clear the filter to show all.")
		else:
			_empty_label.text = ""
		_empty_label.accessibility_name = _bounded(_empty_label.text)
		_empty_label.accessibility_description = _bounded(_empty_label.text)
	if _clear_button != null:
		_clear_button.disabled = _filter_text.is_empty()
	if _a11y != null:
		_a11y.accessibility_live = A11Y_LIVE_POLITE
		var live_desc := _t(
			"base.editor.controls.filter.a11y_live", "Shortcut filter announcements")
		_a11y.accessibility_description = _bounded(live_desc)
		if _last_announcement.is_empty():
			_a11y.accessibility_name = _bounded(live_desc)


func _row_matches(entry: Dictionary, query: String) -> bool:
	var group_id := str(entry.get("group_id", ""))
	var group_title := ""
	for group_entry in _group_nodes:
		if str(group_entry["id"]) == group_id:
			group_title = (group_entry["node"] as Label).text
			break
	var fields := [
		(entry["action"] as Label).text,
		str(entry["keys_text"]),
		group_title,
	]
	for raw in fields:
		if str(raw).to_lower().contains(query):
			return true
	return false


func _group_title_key(id: String) -> String:
	for group in GROUPS:
		if str(group.get("id", "")) == id:
			return str(group.get("title_key", ""))
	return ""


func _t(key: String, fallback: String, values: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(values)
	return str(_i18n.t(key, values))


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_DESCRIPTION_MAX:
		return trimmed.substr(0, A11Y_DESCRIPTION_MAX).strip_edges()
	return trimmed


# --- filter ----------------------------------------------------------------

func _normalized_query() -> String:
	return _filter_text.strip_edges().to_lower()


func _sync_filter_field() -> void:
	if _filter_edit == null:
		return
	if _filter_edit.text == _filter_text:
		return
	_filter_updating = true
	_filter_edit.text = _filter_text
	_filter_updating = false


func _on_filter_changed(text: String) -> void:
	if _filter_updating or not _open:
		return
	_filter_text = text
	_apply_filter_change(true)


func _on_clear_pressed() -> void:
	if not _open:
		return
	clear_filter(true)


func _apply_filter_change(announce: bool) -> void:
	if _root == null:
		return
	_apply_labels()
	if not _open:
		return
	if _scroll != null:
		_scroll.scroll_vertical = 0
	_clamp_scroll()
	_restore_focus_after_filter()
	if announce:
		_announce_filter_result()


func _clamp_scroll() -> void:
	if _scroll != null:
		_scroll.scroll_vertical = clampi(
			_scroll.scroll_vertical, 0, scroll_limit())


func _restore_focus_after_filter() -> void:
	if _clear_button != null and _clear_button.disabled \
			and _clear_button.has_focus():
		focus_filter_field()
		return
	var owner := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	var in_overlay := owner != null and (
		owner == _root or _root.is_ancestor_of(owner))
	if not in_overlay:
		focus_filter_field()


func _announce_filter_result() -> void:
	var total := _row_nodes.size()
	var shown := visible_row_count()
	if _normalized_query().is_empty():
		_announce(_t(
			"base.editor.controls.filter.announce_all",
			"Showing all {total} shortcuts.",
			{"total": _fmt_int(total)}
		), "filter")
		return
	if shown == 0:
		_announce(_t(
			"base.editor.controls.filter.announce_empty",
			"No shortcuts match. Showing 0 of {total} shortcuts.",
			{"total": _fmt_int(total)}
		), "filter")
		return
	_announce(_t(
		"base.editor.controls.filter.announce",
		"Showing {shown} of {total} shortcuts.",
		{"shown": _fmt_int(shown), "total": _fmt_int(total)}
	), "filter")


func _announce(text: String, kind: String) -> void:
	var message := text.strip_edges()
	if message.is_empty():
		return
	if _a11y != null:
		_a11y.accessibility_live = A11Y_LIVE_POLITE
		_a11y.text = message
		_a11y.accessibility_name = _bounded(message)
		_a11y.accessibility_description = _bounded(message)
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


# --- open/close ------------------------------------------------------------

func is_open() -> bool:
	return _open


## Show the reference. Returns false when it was already open. The tree is not
## paused: the editor keeps its volume, history, and remesh loop; only its
## input and the fly camera are held back by the caller. Every open resets the
## filter to empty and focuses the filter field so typing filters immediately.
func open() -> bool:
	if _open:
		return false
	_previous_focus = null
	if is_inside_tree():
		var owner := get_viewport().gui_get_focus_owner()
		if owner is Control and owner != _root and not _root.is_ancestor_of(owner):
			_previous_focus = owner as Control
	_filter_text = ""
	_sync_filter_field()
	_last_announcement = ""
	_last_announcement_kind = ""
	if _a11y != null:
		_a11y.text = ""
	_apply_labels()
	_open = true
	_root.visible = true
	_scroll.scroll_vertical = 0
	focus_filter_field()
	return true


## Hide the reference and release/restore focus. Returns false when it was
## already closed.
func close() -> bool:
	if not _open:
		return false
	_open = false
	if is_inside_tree():
		var owner := get_viewport().gui_get_focus_owner()
		if owner != null and (owner == _root or _root.is_ancestor_of(owner)):
			owner.release_focus()
	_root.visible = false
	_restore_previous_focus()
	return true


func _restore_previous_focus() -> void:
	var target := _previous_focus
	_previous_focus = null
	if target != null and is_instance_valid(target) \
			and target.is_inside_tree() and target.is_visible_in_tree() \
			and target.focus_mode != Control.FOCUS_NONE:
		target.grab_focus()


func focus_filter_field() -> void:
	if _filter_edit != null and is_instance_valid(_filter_edit):
		_filter_edit.grab_focus()


# --- input -----------------------------------------------------------------

## Keyboard path for the smoke and `_input`. Esc clears a non-empty filter
## first and closes on the next press; F12 closes when the filter is not
## focused; Shift+/ toggles the help when the filter is not focused; `/`
## focuses the filter; Ctrl+F focuses the filter from anywhere. While the
## filter field owns focus, printable keys, editing keys and F12 return false
## so the LineEdit receives them.
func handle_key(code: int, shift := false, ctrl := false) -> bool:
	if not _open:
		return false
	if ctrl and code == KEY_F:
		focus_filter_field()
		return true
	match code:
		KEY_TAB:
			_cycle_focus(-1 if shift else 1)
			return true
		KEY_UP:
			if filter_has_focus():
				return false
			_scroll_by(-SCROLL_STEP)
			return true
		KEY_DOWN:
			if filter_has_focus():
				return false
			_scroll_by(SCROLL_STEP)
			return true
		KEY_PAGEUP:
			if filter_has_focus():
				return false
			_scroll_by(-SCROLL_PAGE)
			return true
		KEY_PAGEDOWN:
			if filter_has_focus():
				return false
			_scroll_by(SCROLL_PAGE)
			return true
		KEY_HOME:
			if filter_has_focus():
				return false
			_scroll.scroll_vertical = 0
			return true
		KEY_END:
			if filter_has_focus():
				return false
			_scroll.scroll_vertical = scroll_limit()
			return true
		KEY_ESCAPE:
			_handle_escape()
			return true
		KEY_F12:
			if filter_has_focus():
				return false
			close()
			return true
		KEY_SLASH:
			if filter_has_focus():
				return false
			if shift:
				close()
				return true
			focus_filter_field()
			return true
		KEY_QUESTION:
			if filter_has_focus():
				return false
			close()
			return true
	if not filter_has_focus():
		match code:
			KEY_LEFT:
				_cycle_focus(-1)
				return true
			KEY_RIGHT:
				_cycle_focus(1)
				return true
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
				_activate_focus()
				return true
	return false


func _handle_escape() -> bool:
	if not _filter_text.is_empty():
		clear_filter(true)
		return true
	return close()


func _scroll_by(amount: int) -> void:
	if _scroll == null:
		return
	_scroll.scroll_vertical = clampi(
		_scroll.scroll_vertical + amount, 0, scroll_limit())


func scroll_limit() -> int:
	if _scroll == null:
		return 0
	var bar := _scroll.get_v_scroll_bar()
	return int(maxf(0.0, bar.max_value - bar.page))


func _input(event: InputEvent) -> void:
	if not _open:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var code: int = event.physical_keycode if event.physical_keycode != 0 else event.keycode
		if handle_key(code, event.shift_pressed, event.ctrl_pressed):
			get_viewport().set_input_as_handled()
		elif filter_has_focus():
			# Leave printable keys and editing shortcuts to the LineEdit; the
			# editor's `_unhandled_input` also short-circuits while help is open.
			return
		elif event.keycode == KEY_QUESTION or event.keycode == KEY_F12:
			# Layout-aware fallback: on a QWERTZ board `?` is not Shift+/.
			close()
			get_viewport().set_input_as_handled()
		else:
			# Modal swallows unhandled keys so editor hotkeys never see them.
			get_viewport().set_input_as_handled()
		return
	if event is InputEventJoypadButton and event.pressed:
		if handle_joy_button(event.button_index):
			get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_scroll_by(-SCROLL_STEP)
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_scroll_by(SCROLL_STEP)
			get_viewport().set_input_as_handled()
		# Non-wheel clicks reach the filter/Clear/footer controls normally;
		# the full-rect STOP root swallows clicks outside the panel.
		return
	if event.is_action_pressed("ui_right"):
		handle_action("ui_right")
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_left"):
		handle_action("ui_left")
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_accept"):
		if handle_action("ui_accept"):
			get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_up"):
		handle_action("ui_up")
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_down"):
		handle_action("ui_down")
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_page_up"):
		handle_action("ui_page_up")
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_page_down"):
		handle_action("ui_page_down")
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_cancel"):
		handle_action("ui_cancel")
		get_viewport().set_input_as_handled()


func _on_root_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		_root.accept_event()


func _focus_order() -> Array:
	var order: Array = ["filter"]
	if _clear_button != null and not _clear_button.disabled:
		order.append("clear")
	order.append("show")
	order.append("reset")
	order.append("root")
	return order


func _current_focus_target() -> String:
	if filter_has_focus():
		return "filter"
	if clear_has_focus():
		return "clear"
	if show_has_focus():
		return "show"
	if reset_has_focus():
		return "reset"
	if root_has_focus():
		return "root"
	var owner := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if owner != null and (owner == _root or _root.is_ancestor_of(owner)):
		return "root"
	return ""


func _cycle_focus(step: int) -> void:
	var order := _focus_order()
	if order.is_empty():
		return
	var current := order.find(_current_focus_target())
	if current < 0:
		current = 0 if step > 0 else order.size() - 1
	var next := wrapi(current + step, 0, order.size())
	_focus_target(str(order[next]))


func _focus_target(target: String) -> void:
	match target:
		"filter":
			focus_filter_field()
		"clear":
			if _clear_button != null and is_instance_valid(_clear_button) \
					and not _clear_button.disabled:
				_clear_button.grab_focus()
			else:
				focus_filter_field()
		"show":
			if _show_objectives != null and is_instance_valid(_show_objectives):
				_show_objectives.grab_focus()
			else:
				focus_filter_field()
		"reset":
			if _reset_objectives != null and is_instance_valid(_reset_objectives):
				_reset_objectives.grab_focus()
			else:
				focus_filter_field()
		_:
			_root.grab_focus()


func _activate_focus() -> bool:
	if clear_has_focus():
		if _clear_button != null and not _clear_button.disabled:
			clear_filter(true)
		return true
	if show_has_focus():
		show_objectives_requested.emit()
		return true
	if reset_has_focus():
		reset_objectives_requested.emit()
		return true
	if filter_has_focus():
		return true
	if root_has_focus():
		focus_filter_field()
		return true
	focus_filter_field()
	return true


## Focus the first action when neither button has focus; otherwise step through
## the ring. Used by Left/Right and the smoke.
func _focus_action(direction: int) -> void:
	_cycle_focus(1 if direction > 0 else -1)


## Gamepad button path shared by `_input` and the smoke. D-pad follows the
## focus/scroll ring; A activates the focused control; B mirrors Esc.
func handle_joy_button(button: int) -> bool:
	if not _open:
		return false
	match button:
		JOY_BUTTON_DPAD_UP:
			_scroll_by(-SCROLL_STEP)
			return true
		JOY_BUTTON_DPAD_DOWN:
			_scroll_by(SCROLL_STEP)
			return true
		JOY_BUTTON_DPAD_LEFT:
			_cycle_focus(-1)
			return true
		JOY_BUTTON_DPAD_RIGHT:
			_cycle_focus(1)
			return true
		JOY_BUTTON_A:
			_activate_focus()
			return true
		JOY_BUTTON_B:
			_handle_escape()
			return true
	return false


## Gamepad/action path shared by `_input` and the smoke. A activates the
## focused filter/clear/footer control; B mirrors Esc.
func handle_action(action: String) -> bool:
	if not _open:
		return false
	match action:
		"ui_cancel":
			_handle_escape()
			return true
		"ui_left":
			_cycle_focus(-1)
			return true
		"ui_right":
			_cycle_focus(1)
			return true
		"ui_up":
			_scroll_by(-SCROLL_STEP)
			return true
		"ui_down":
			_scroll_by(SCROLL_STEP)
			return true
		"ui_page_up":
			_scroll_by(-SCROLL_PAGE)
			return true
		"ui_page_down":
			_scroll_by(SCROLL_PAGE)
			return true
		"ui_accept":
			return _activate_focus()
	return false


# --- filter public interface / smoke helpers -------------------------------

## Programmatic filter setter (smoke and tests). Uses the same rebuild and
## announcement path as typing into the field.
func set_filter_text(text: String, announce: bool = true) -> void:
	if _filter_edit == null:
		return
	_filter_text = text
	_sync_filter_field()
	if _open:
		_apply_filter_change(announce)
	elif _root != null:
		_apply_labels()


## Reset the filter field and restore the full list.
func clear_filter(announce: bool = true) -> void:
	if _filter_edit == null:
		return
	_filter_text = ""
	_sync_filter_field()
	if _open:
		_apply_filter_change(announce)
	elif _root != null:
		_apply_labels()


func is_filter_active() -> bool:
	return not _normalized_query().is_empty()


func filter_text() -> String:
	return _filter_text


func filter_node() -> LineEdit:
	return _filter_edit


func clear_button() -> Button:
	return _clear_button


func filter_status_text() -> String:
	return _filter_status.text if _filter_status != null else ""


func filter_status_visible() -> bool:
	return _filter_status != null and _filter_status.visible


func empty_text() -> String:
	return _empty_label.text if _empty_label != null else ""


func empty_visible() -> bool:
	return _empty_label != null and _empty_label.visible


func filter_placeholder() -> String:
	return _filter_edit.placeholder_text if _filter_edit != null else ""


func filter_has_focus() -> bool:
	return _filter_edit != null and is_instance_valid(_filter_edit) \
		and _filter_edit.has_focus()


func clear_has_focus() -> bool:
	return _clear_button != null and is_instance_valid(_clear_button) \
		and _clear_button.has_focus()


func show_has_focus() -> bool:
	return _show_objectives != null and is_instance_valid(_show_objectives) \
		and _show_objectives.has_focus()


func reset_has_focus() -> bool:
	return _reset_objectives != null and is_instance_valid(_reset_objectives) \
		and _reset_objectives.has_focus()


func root_has_focus() -> bool:
	return _root != null and _root.has_focus()


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func focused_target() -> String:
	return _current_focus_target()


func is_no_match() -> bool:
	return is_filter_active() and visible_row_count() == 0


func visible_row_count() -> int:
	if _row_nodes.is_empty():
		return 0
	var count := 0
	for entry in _row_nodes:
		if (entry["action"] as Label).visible:
			count += 1
	return count


func visible_group_ids() -> Array:
	var ids: Array = []
	for entry in _group_nodes:
		if (entry["box"] as VBoxContainer).visible:
			ids.append(str(entry["id"]))
	return ids


func group_visible(id: String) -> bool:
	for entry in _group_nodes:
		if str(entry["id"]) == id:
			return (entry["box"] as VBoxContainer).visible
	return false


func row_visible(row: int) -> bool:
	if row < 0 or row >= _row_nodes.size():
		return false
	return (_row_nodes[row]["action"] as Label).visible


# --- smoke interface -------------------------------------------------------

func row_count() -> int:
	return _row_nodes.size()


func total_row_count() -> int:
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


## Every visible key column the player sees, in render order.
func key_tokens() -> Array:
	var tokens: Array = []
	for entry in _row_nodes:
		if (entry["action"] as Label).visible:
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
			"visible": (entry["box"] as VBoxContainer).visible,
		})
	var rows: Array = []
	for entry in _row_nodes:
		var action: Label = entry["action"]
		if not action.visible:
			continue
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
		"filter_active": is_filter_active(),
		"filter_text": _bounded(_filter_text),
		"filter_has_focus": filter_has_focus(),
		"filter_label": _bounded(_filter_label.text),
		"filter_placeholder": _bounded(_filter_edit.placeholder_text),
		"filter_name": _bounded(str(_filter_edit.accessibility_name)),
		"filter_desc": _bounded(str(_filter_edit.accessibility_description)),
		"filter_status": _bounded(_filter_status.text),
		"filter_status_visible": _filter_status.visible,
		"filter_visible_count": visible_row_count(),
		"filter_total_count": _row_nodes.size(),
		"no_match": is_no_match(),
		"empty": _bounded(_empty_label.text),
		"empty_visible": _empty_label.visible,
		"clear": _bounded(str(_clear_button.accessibility_name)),
		"clear_desc": _bounded(str(_clear_button.accessibility_description)),
		"clear_disabled": _clear_button.disabled,
		"live": _bounded(str(_a11y.accessibility_name)),
		"live_desc": _bounded(str(_a11y.accessibility_description)),
		"live_kind": _last_announcement_kind,
		"live_mode": "polite" if _a11y.accessibility_live == A11Y_LIVE_POLITE else "assertive",
		"groups": groups,
		"rows": rows,
	}
