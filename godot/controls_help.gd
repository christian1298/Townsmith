extends CanvasLayer

## In-game controls reference (M0, docs/94 §23).
##
## A read-only modal overlay: a titled, grouped list of the keys the world
## scene actually binds. It never pauses the tree and owns no game state; the
## world scene opens/closes it, blocks world input while it is open, and keeps
## simulating underneath.
##
## Keys are owned by `world_placement.gd`. Every key in `GROUPS` exists in its
## Mayor/Architect bindings; the smoke re-presses the documented keys through
## the real handler so the list cannot drift into invented bindings silently.
## The overlay opens on `?` (Shift+/) or F12. F1 stays the dashboard toggle and
## H stays lot mode, so neither is taken for help.
##
## Scroll: Up/Down, Page Up/Page Down, Home/End, the wheel, the D-pad, or the
## left stick. Esc/B closes. `_input` consumes the keys while open so world
## hotkeys never see them.
##
## Copy and Export TSV write every modeled row in render order
## (section, action, id, keyboard, gamepad, missing) with a localized header,
## independent of scroll offset or focus. Export is atomic
## (`user://exports/controls_help.tsv`, `.tmp` + rename) and refuses empty or
## oversized lists; the headless clipboard path records the text and reports
## the clipboard unavailable honestly. Tab cycles root → Copy → Export → root;
## the pair joins Enter/Space, pad A and Left/Right, and clicks.
##
## Screen-reader semantics: the title, hint, each group heading, every row
## (`<action>` name, `Keys: <keys>` description), the Copy/Export buttons, and
## the status line carry a localized name and a bounded description
## (≤160 chars). The panel takes focus on open and releases it on close, so no
## other control is left focused.

const UiDirection = preload("res://ui_direction.gd")
const WorldI18n = preload("res://world_i18n.gd")
const InputBindings = preload("res://input_bindings.gd")
const Design = preload("res://ui_theme.gd")

const A11Y_DESCRIPTION_MAX := 160
## One wheel notch or one line key scrolls this many pixels.
const SCROLL_STEP := 48
## One Page Up / Page Down press scrolls this many pixels.
const SCROLL_PAGE := 240

const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "controls_help.tsv"
## Exported rows and bytes are capped so a runaway model cannot write an
## unbounded file; the whole controls reference is far below both.
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1048576
## Shown for a binding the overlay has no value for.
const MISSING_VALUE := "—"
const ACTION_ID_PREFIX := "base.ui.controls.row."

## Rows that map to a rebindable gamepad button action. The pad column resolves
## the live `[pad_actions]` map on every `_apply_labels`/open, so a Settings
## rebind shows up without restarting.
const PAD_ROW_ACTIONS := {
	"base.ui.controls.row.architect": "build",
	"base.ui.controls.row.rotate_blueprint": "rotate",
	"base.ui.controls.row.bulldoze": "delete",
	"base.ui.controls.row.first_hour": "guide",
	"base.ui.controls.row.save": "save",
	"base.ui.controls.row.time": "time",
}

## Groups and rows. Each row is `[keys, action_key]`; the keys column is a
## literal token, the action column is localized. Group ids are stable for the
## smoke and the accessibility snapshot.
const GROUPS := [
	{
		"id": "movement",
		"title_key": "base.ui.controls.group.movement",
		"rows": [
			["WASD · Shift", "base.ui.controls.row.move"],
			["Q / E", "base.ui.controls.row.rotate"],
			["Mouse wheel", "base.ui.controls.row.zoom"],
			["Mouse", "base.ui.controls.row.look"],
			["Right click", "base.ui.controls.row.select"],
		],
	},
	{
		"id": "build",
		"title_key": "base.ui.controls.group.build",
		"rows": [
			["Enter", "base.ui.controls.row.architect"],
			["Esc", "base.ui.controls.row.back"],
			["G", "base.ui.controls.row.road"],
			["H", "base.ui.controls.row.lot"],
			["X", "base.ui.controls.row.bulldoze"],
			["Shift+B", "base.ui.controls.row.stamp"],
			["Ctrl+B", "base.ui.controls.row.build_catalog"],
			["Ctrl+F", "base.ui.controls.row.locate_building"],
			["Shift+M", "base.ui.controls.row.move_building"],
			["Shift+U", "base.ui.controls.row.utility_lines"],
			["Shift+G", "base.ui.controls.row.upgrade"],
			["Shift+T", "base.ui.controls.row.terraform"],
			["Shift+L", "base.ui.controls.row.bus"],
			["Ctrl+M", "base.ui.controls.row.bus_markers"],
			["Ctrl+H", "base.ui.controls.row.stalled"],
			["R", "base.ui.controls.row.rotate_blueprint"],
			["I / U / K", "base.ui.controls.row.trades"],
			["F", "base.ui.controls.row.demand_hints"],
			["Shift+F", "base.ui.controls.row.service_coverage"],
			["Shift+V", "base.ui.controls.row.land_value_overlay"],
			["O / Shift+O", "base.ui.controls.row.zone_overlay"],
			["1 / 2 / 3", "base.ui.controls.row.zone"],
		],
	},
	{
		"id": "simulation",
		"title_key": "base.ui.controls.group.simulation",
		"rows": [
			["F1", "base.ui.controls.row.dashboard"],
			["Home", "base.ui.controls.row.dashboard_index"],
			["F2", "base.ui.controls.row.citizens"],
			["Shift+F3 / F6 / F8", "base.ui.controls.row.views"],
			["F7 / Shift+F7", "base.ui.controls.row.heatmap"],
			["F3 / Ctrl+F3", "base.ui.controls.row.perf_hud"],
			["Ctrl+E", "base.ui.controls.row.events"],
			["Ctrl+R", "base.ui.controls.row.research"],
			["Ctrl+T", "base.ui.controls.row.data_table"],
			["P", "base.ui.controls.row.photo"],
			["", "base.ui.controls.row.time", "time"],
			["N", "base.ui.controls.row.found"],
			["F5 / F9", "base.ui.controls.row.save"],
			["F10", "base.ui.controls.row.settlements"],
		],
	},
	{
		"id": "system",
		"title_key": "base.ui.controls.group.system",
		"rows": [
			["? / F12", "base.ui.controls.row.help"],
			["F11 / Back", "base.ui.controls.row.first_hour"],
			["Ctrl+1..4 / Shift+1..4", "base.ui.controls.row.camera_presets"],
			["M", "base.ui.controls.row.mayor"],
		],
	},
]

var _i18n
var _open := false

var _root: Control
var _panel: PanelContainer
var _focus_ring: Panel
var _title: Label
var _hint: Label
var _scroll: ScrollContainer
var _columns: VBoxContainer
var _column_headers: Dictionary = {}
var _group_nodes: Array = []
var _row_nodes: Array = []
var _copy_button: Button
var _export_button: Button
var _status: Label
var _status_text := ""

var _copy_requests := 0
var _export_requests := 0
var _last_copy_result: Dictionary = {}
var _last_copied_text := ""
var _last_export_result: Dictionary = {}
var _last_exported_text := ""
var _last_export_path := ""
var _last_announcement := ""
var _last_announcement_kind := ""
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES


func _ready() -> void:
	layer = 85
	_i18n = WorldI18n.new() if _i18n == null else _i18n
	_build_ui()
	_apply_labels()
	apply_direction(_i18n.direction() if _i18n != null else "ltr")
	_root.visible = false
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)


# --- Live theme roles -------------------------------------------------------
## The overlay lives under a CanvasLayer, outside the root theme's Control
## chain, so every hand-applied token records its semantic role here and is
## re-resolved after a live Dark/Light/High contrast switch (docs/13 §7.1,
## docs/102 §4). Visual only: no text, layout, focus, or behavior changes.

## Re-resolve every recorded role from the active theme mode.
func apply_theme() -> void:
	Design.replay_roles(self)


## Apply a palette token and remember it for replay.
func _theme_color(control: Control, item: StringName, role: String) -> void:
	Design.set_color_role(control, item, role)


## Apply a stylebox factory and remember it for replay.
func _theme_style(control: Control, item: StringName, factory: Callable) -> void:
	Design.set_style_role(control, item, factory)


## Re-apply one button preset from the active palette.
func _apply_button_chrome(button: Button, kind: String = Design.BUTTON_SECONDARY) -> void:
	if button == null:
		return
	Design.set_refresh_role(button, "button_chrome", _render_button_chrome.bind(button, kind))
	_render_button_chrome(button, kind)


func _render_button_chrome(button: Button, kind: String) -> void:
	var styles := Design.button_styles(kind)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(kind)
	for item in colors:
		button.add_theme_color_override(item, colors[item])


func configure(p_i18n = null) -> void:
	if p_i18n != null:
		_i18n = p_i18n
	if _root != null:
		_apply_labels()
		apply_direction(_i18n.direction() if _i18n != null else "ltr")


## Mirror/unmirror the full-rect modal root (docs/16 §11c).
func apply_direction(direction: String) -> void:
	if _root != null and is_instance_valid(_root):
		UiDirection.apply_root(_root, direction)


# --- ui --------------------------------------------------------------------

func _build_ui() -> void:
	_root = Control.new()
	_root.name = "ControlsRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# The modal swallows mouse input instead of letting it reach the terrain.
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
	_theme_style(_panel, &"panel", func() -> StyleBox: return Design.box(
		Design.surface(),
		Design.border(),
		1,
		Design.RADIUS_MODAL,
		Vector4(Design.SPACE_XL, Design.SPACE_XL, Design.SPACE_XL, Design.SPACE_XL)
	))
	center.add_child(_panel)

	_focus_ring = Panel.new()
	_focus_ring.name = "FocusRing"
	_focus_ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_focus_ring.z_index = 20
	_focus_ring.visible = false
	_theme_style(_focus_ring, &"panel", func() -> StyleBox: return Design.focus_ring(Design.RADIUS_MODAL))
	_root.add_child(_focus_ring)
	_root.focus_entered.connect(_update_focus_ring)
	_root.focus_exited.connect(_update_focus_ring)
	_root.resized.connect(_update_focus_ring)
	_root.visibility_changed.connect(_update_focus_ring)
	_panel.resized.connect(_update_focus_ring)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", Design.SPACE_M)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", Design.TYPE_DISPLAY)
	_theme_color(_title, &"font_color", "text")
	column.add_child(_title)

	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.custom_minimum_size = Vector2(660.0, 430.0)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.focus_mode = Control.FOCUS_NONE
	Design.set_refresh_role(
		_scroll, "scroll_theme", func() -> void: _scroll.theme = Design.scroll_theme()
	)
	_scroll.theme = Design.scroll_theme()
	column.add_child(_scroll)

	_columns = VBoxContainer.new()
	_columns.name = "Groups"
	_columns.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_columns.add_theme_constant_override("separation", Design.SPACE_L)
	_scroll.add_child(_columns)

	_build_header()
	for group in GROUPS:
		_build_group(group)

	var actions := HBoxContainer.new()
	actions.name = "Actions"
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", Design.SPACE_M)
	column.add_child(actions)

	_copy_button = _action_button("Copy")
	_copy_button.name = "Copy"
	_copy_button.pressed.connect(_on_copy_pressed)
	actions.add_child(_copy_button)

	_export_button = _action_button("Export")
	_export_button.name = "Export"
	_export_button.pressed.connect(_on_export_pressed)
	actions.add_child(_export_button)

	_status = Label.new()
	_status.name = "Status"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_color(_status, &"font_color", "accent")
	_status.visible = false
	column.add_child(_status)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_theme_color(_hint, &"font_color", "text_muted")
	column.add_child(_hint)


func _build_header() -> void:
	var header := GridContainer.new()
	header.name = "ColumnHeader"
	header.columns = 3
	header.add_theme_constant_override("h_separation", Design.SPACE_L)
	_columns.add_child(header)
	_column_headers["keys"] = _header_label("Keys", "base.ui.controls.column.keys")
	_column_headers["pad"] = _header_label("Gamepad", "base.ui.controls.column.gamepad")
	_column_headers["action"] = _header_label("Action", "base.ui.controls.column.action")
	header.add_child(_column_headers["keys"])
	header.add_child(_column_headers["pad"])
	header.add_child(_column_headers["action"])


func _header_label(fallback: String, key: String) -> Label:
	var label := Label.new()
	label.name = "Header_" + key.get_file()
	label.text = fallback
	label.custom_minimum_size = Vector2(190.0 if fallback != "Action" else 0.0, 0.0)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL if fallback == "Action" else Control.SIZE_FILL
	Design.section_label(label)
	_theme_color(label, &"font_color", "text_muted")
	return label


## Focusable action button; the default ring is root → Copy → Export → root.
func _action_button(fallback: String) -> Button:
	var button := Button.new()
	button.text = fallback
	button.focus_mode = Control.FOCUS_ALL
	button.custom_minimum_size = Vector2(120.0, 0.0)
	button.add_theme_font_size_override("font_size", Design.TYPE_BODY)
	_apply_button_chrome(button, Design.BUTTON_SECONDARY)
	return button


func _build_group(group: Dictionary) -> void:
	var box := VBoxContainer.new()
	box.name = "Group_" + str(group.get("id", ""))
	box.add_theme_constant_override("separation", Design.SPACE_XS)
	_columns.add_child(box)

	var heading := Label.new()
	heading.name = "Heading"
	heading.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	_theme_color(heading, &"font_color", "accent")
	box.add_child(heading)
	_group_nodes.append({"id": str(group.get("id", "")), "node": heading})

	var grid := GridContainer.new()
	grid.name = "Rows"
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", Design.SPACE_L)
	grid.add_theme_constant_override("v_separation", Design.SPACE_XS)
	box.add_child(grid)

	for row in group.get("rows", []):
		var keys_label := Label.new()
		keys_label.name = "Keys"
		keys_label.custom_minimum_size = Vector2(190.0, 0.0)
		keys_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		_theme_color(keys_label, &"font_color", "text")
		grid.add_child(keys_label)
		var pad_label := Label.new()
		pad_label.name = "Pad"
		pad_label.custom_minimum_size = Vector2(190.0, 0.0)
		pad_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		_theme_color(pad_label, &"font_color", "text_muted")
		grid.add_child(pad_label)
		var action_label := Label.new()
		action_label.name = "Action"
		action_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		action_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		action_label.add_theme_font_size_override("font_size", Design.TYPE_BODY)
		_theme_color(action_label, &"font_color", "text")
		grid.add_child(action_label)
		_row_nodes.append({
			"group_id": str(group.get("id", "")),
			"keys": keys_label,
			"pad": pad_label,
			"action": action_label,
			"keys_text": str(row[0]),
			"action_key": str(row[1]),
			"dynamic": str(row[2]) if row.size() > 2 else "",
		})


func _apply_labels() -> void:
	if _root == null:
		return
	var title := _t("base.ui.controls.title", "Controls")
	_title.text = title
	_root.accessibility_name = _t("base.ui.controls.a11y.title", "Controls reference")
	_title.accessibility_name = _t("base.ui.controls.a11y.title", "Controls reference")
	_title.accessibility_description = _bounded(_t(
		"base.ui.controls.a11y.title",
		"Controls reference"
	))

	if _column_headers.has("keys"):
		(_column_headers["keys"] as Label).text = _t("base.ui.controls.column.keys", "Keys")
	if _column_headers.has("pad"):
		(_column_headers["pad"] as Label).text = _t("base.ui.controls.column.gamepad", "Gamepad")
	if _column_headers.has("action"):
		(_column_headers["action"] as Label).text = _t("base.ui.controls.column.action", "Action")
	for entry in _group_nodes:
		var node: Label = entry["node"]
		var group_title := _t(str(_group_title_key(str(entry["id"]))), "")
		node.text = group_title
		node.accessibility_name = group_title
		node.accessibility_description = _bounded(_t(
			"base.ui.controls.a11y.group",
			"Control group"
		))

	for entry in _row_nodes:
		var keys: Label = entry["keys"]
		var pad: Label = entry["pad"]
		var action: Label = entry["action"]
		var keys_text := str(entry["keys_text"])
		var action_key := str(entry["action_key"])
		if str(entry.get("dynamic", "")) == "time":
			keys_text = _time_keys_text()
			entry["keys_text"] = keys_text
		var pad_text := _pad_row_text(action_key)
		entry["pad_text"] = pad_text
		var action_text := _t(action_key, keys_text)
		keys.text = keys_text
		pad.text = pad_text
		action.text = action_text
		action.accessibility_name = action_text
		action.accessibility_description = _bounded(_t(
			"base.ui.controls.a11y.keys",
			"Keys: {keys}",
			{"keys": keys_text}
		))
		keys.accessibility_name = keys_text
		keys.accessibility_description = action.accessibility_description
		pad.accessibility_name = pad_text
		pad.accessibility_description = _bounded(_t(
			"base.ui.controls.a11y.pad",
			"Gamepad: {keys}",
			{"keys": pad_text}
		))

	if _copy_button != null:
		var copy_text := _t("base.ui.controls.copy", "Copy")
		_copy_button.text = copy_text
		_copy_button.accessibility_name = _bounded(copy_text)
		_copy_button.accessibility_description = _bounded(_t(
			"base.ui.controls.copy_desc",
			"Copy the controls list as TSV."
		))
	if _export_button != null:
		var export_text := _t("base.ui.controls.export", "Export TSV")
		_export_button.text = export_text
		_export_button.accessibility_name = _bounded(export_text)
		_export_button.accessibility_description = _bounded(_t(
			"base.ui.controls.export_desc",
			"Save the controls list as a TSV file."
		))
	if _status != null:
		_status.accessibility_name = _bounded(_t(
			"base.ui.controls.export.a11y.status",
			"Controls copy and export status"
		))

	var hint := _t(
		"base.ui.controls.hint",
		"Up/Down: scroll · Tab: Copy/Export · Esc: close"
	)
	_hint.text = hint
	_hint.accessibility_name = _t("base.ui.controls.a11y.hint", "Controls help")
	_hint.accessibility_description = _bounded(_t(
		"base.ui.controls.a11y.hint",
		"Scroll with arrows or Page Up/Down. Tab reaches Copy and Export. Escape closes."
	))


## Live keyboard text for the four D-021 time controls (default Space / 1 / 2 / 4)
## resolved from the active profile's action bindings.
func _time_keys_text() -> String:
	var parts := PackedStringArray()
	for action in InputBindings.TIME_ACTIONS:
		var code := InputBindings.time_key(action)
		var label := OS.get_keycode_string(code) if code > 0 else ""
		if label.is_empty():
			label = "#%d" % code
		parts.append(label)
	return " / ".join(parts)


## Live gamepad label for one row (— when no rebindable pad action owns it).
func _pad_row_text(action_key: String) -> String:
	if not PAD_ROW_ACTIONS.has(action_key):
		return "—"
	var pad_action := str(PAD_ROW_ACTIONS[action_key])
	if pad_action == "time":
		var focus_button := InputBindings.pad_action_button("time_focus")
		return "%s · A / D-pad" % InputBindings.pad_button_label(focus_button)
	var button := InputBindings.pad_action_button(pad_action)
	if button < 0:
		return "—"
	return InputBindings.pad_button_label(button)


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
## paused: the world keeps simulating and only its input is blocked.
func open() -> bool:
	if _open:
		return false
	_apply_labels()
	_open = true
	_root.visible = true
	_scroll.scroll_vertical = 0
	_last_announcement = ""
	_last_announcement_kind = ""
	_set_status("")
	_focus_target("root")
	return true


## Hide the reference and hand focus back to nothing. Returns false when it was
## already closed.
func close() -> bool:
	if not _open:
		return false
	_open = false
	_root.visible = false
	_root.release_focus()
	return true


# --- focus ring ------------------------------------------------------------

## Tab and pad Left/Right walk this ring; the scroll list itself is not a focus
## stop, so the ring stays short and deterministic.
func _focus_order() -> Array:
	return ["root", "copy", "export"]


func focused_target() -> String:
	if not is_inside_tree() or _copy_button == null:
		return ""
	var owner := get_viewport().gui_get_focus_owner()
	if owner == null:
		return ""
	if owner == _copy_button:
		return "copy"
	if owner == _export_button:
		return "export"
	if owner == _root:
		return "root"
	return ""


func _cycle_focus(delta: int) -> void:
	var order := _focus_order()
	var index := order.find(focused_target())
	if index < 0:
		index = 0 if delta > 0 else order.size() - 1
	else:
		index = posmod(index + delta, order.size())
	_focus_target(str(order[index]))


func _focus_target(target: String) -> void:
	match target:
		"copy":
			_copy_button.grab_focus()
		"export":
			_export_button.grab_focus()
		_:
			_root.grab_focus()
	call_deferred("_update_focus_ring")


func _update_focus_ring() -> void:
	if _focus_ring == null or _root == null or _panel == null:
		return
	var shown := _root.is_visible_in_tree() and _root.has_focus()
	_focus_ring.visible = shown
	if not shown:
		return
	var rect := _panel.get_global_rect()
	var origin := _root.get_global_rect().position
	_focus_ring.position = rect.position - origin - Vector2(2.0, 2.0)
	_focus_ring.size = rect.size + Vector2(4.0, 4.0)


func focus_copy() -> bool:
	_copy_button.grab_focus()
	return focused_target() == "copy"


func focus_export() -> bool:
	_export_button.grab_focus()
	return focused_target() == "export"


func copy_has_focus() -> bool:
	return focused_target() == "copy"


func export_has_focus() -> bool:
	return focused_target() == "export"


func _activate_focused() -> bool:
	match focused_target():
		"copy":
			_on_copy_pressed()
			return true
		"export":
			_on_export_pressed()
			return true
	return false


# --- copy / export ---------------------------------------------------------

## Standard TSV field escaping: backslashes are doubled so an escaped tab can
## never be mistaken for a literal one; fields with tabs, newlines, carriage
## returns, or quotes are double-quoted with quotes doubled.
func tsv_escape(value: String) -> String:
	var text := value.replace("\\", "\\\\")
	if not (
		text.contains("\t") or text.contains("\n")
		or text.contains("\r") or text.contains("\"")
	):
		return text
	return "\"" + text.replace("\"", "\"\"") + "\""


func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines := PackedStringArray()
	var header := PackedStringArray()
	for column in columns:
		header.append(tsv_escape(str(column)))
	lines.append("\t".join(header))
	for raw_row in rows:
		var cells: Array = raw_row if raw_row is Array else []
		var parts := PackedStringArray()
		for index in columns.size():
			var cell := str(cells[index]) if index < cells.size() else ""
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines)


## Stable action id for one row: the localized key's suffix ("move", "time").
func _action_id(action_key: String) -> String:
	if action_key.begins_with(ACTION_ID_PREFIX):
		return action_key.trim_prefix(ACTION_ID_PREFIX)
	return action_key


## Localized export schema: one column per modeled field plus the explicit
## missing reason.
func export_columns() -> Array:
	return [
		_t("base.ui.controls.export.column.group", "Group"),
		_t("base.ui.controls.export.column.action", "Action"),
		_t("base.ui.controls.export.column.id", "ID"),
		_t("base.ui.controls.export.column.keyboard", "Keyboard"),
		_t("base.ui.controls.export.column.gamepad", "Gamepad"),
		_t("base.ui.controls.export.column.missing", "Missing"),
	]


## Localized reasons for absent bindings; empty when every cell has a value.
func _missing_reason(keys_text: String, pad_text: String) -> String:
	var reasons := PackedStringArray()
	if keys_text.strip_edges().is_empty():
		reasons.append(_t(
			"base.ui.controls.export.missing.keyboard",
			"keyboard binding unavailable"
		))
	if pad_text.strip_edges().is_empty() or pad_text == MISSING_VALUE:
		reasons.append(_t(
			"base.ui.controls.export.missing.gamepad",
			"gamepad binding unavailable"
		))
	return " · ".join(reasons)


## Every modeled row in render order (group → row), independent of scroll and
## focus, as export cells. Missing binding values stay an em dash and carry an
## explicit localized reason in the final column.
func visible_export_rows() -> Array:
	var rows: Array = []
	for entry in _row_nodes:
		var keys_text := str(entry.get("keys_text", ""))
		var pad_text := str(entry.get("pad_text", MISSING_VALUE))
		rows.append([
			_group_title(str(entry.get("group_id", ""))),
			str((entry["action"] as Label).text),
			_action_id(str(entry["action_key"])),
			keys_text,
			pad_text,
			_missing_reason(keys_text, pad_text),
		])
	return rows


func _group_title(id: String) -> String:
	var key := _group_title_key(id)
	return _t(key, id) if not key.is_empty() else id


func build_export_text(columns: Array, rows: Array) -> String:
	if columns.is_empty() or rows.is_empty():
		return ""
	return format_tsv(columns, rows) + "\n"


func reference_text() -> String:
	var rows := visible_export_rows()
	if rows.is_empty():
		return ""
	return build_export_text(export_columns(), rows)


func export_within_bounds(columns: Array, rows: Array) -> bool:
	if columns.is_empty() or rows.is_empty():
		return false
	if rows.size() > _export_max_rows:
		return false
	return build_export_text(columns, rows).to_utf8_buffer().size() <= _export_max_bytes


func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable without a
## synthetic model; non-positive values restore the shipped constants.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(export_filename())


## Copy the full controls list as TSV. The headless/no-clipboard path records
## the exact text and reports the clipboard unavailable; it never claims a
## write.
func copy_reference() -> Dictionary:
	_copy_requests += 1
	var rows := visible_export_rows()
	var result := {
		"ok": false,
		"status": "empty",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": rows.size(),
		"reason": "",
	}
	if rows.is_empty():
		_last_copy_result = result
		var empty_msg := _t("base.ui.controls.copy_empty", "No controls to copy.")
		_set_status(empty_msg)
		_announce("copy", empty_msg)
		return result
	var text := reference_text()
	var headless := DisplayServer.get_name() == "headless"
	var has_clipboard := DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)
	if not headless and has_clipboard:
		DisplayServer.clipboard_set(text)
		result["written"] = true
		result["clipboard"] = true
		result["status"] = "copied"
	else:
		result["status"] = "unavailable"
		result["reason"] = "headless" if headless else "no_clipboard"
	result["ok"] = true
	result["text"] = text
	_last_copied_text = text
	_last_copy_result = result
	var msg: String
	if str(result["status"]) == "copied":
		msg = _t("base.ui.controls.copied", "Copied {rows} controls.", {
			"rows": str(rows.size()),
		})
	else:
		msg = _t(
			"base.ui.controls.copy_unavailable",
			"Clipboard unavailable; {rows} controls recorded.",
			{"rows": str(rows.size())}
		)
	_set_status(msg)
	_announce("copy", msg)
	return result


## Export every modeled row as deterministic TSV. Writes through a `.tmp`
## sibling plus rename so a partial file never appears under the final name;
## empty/oversized/failed writes are refused before touching the final file.
## `path` overrides the default `user://exports/controls_help.tsv`.
func export_reference(path: String = "") -> Dictionary:
	_export_requests += 1
	var rows := visible_export_rows()
	var result := {
		"ok": false,
		"status": "unavailable",
		"path": "",
		"file": "",
		"rows": rows.size(),
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "",
	}
	if _panel == null or _scroll == null:
		_last_export_result = result
		var unavailable_msg := _t(
			"base.ui.controls.export_unavailable",
			"Export unavailable."
		)
		_set_status(unavailable_msg)
		_announce("export", unavailable_msg)
		return result
	if rows.is_empty():
		result["status"] = "empty"
		_last_export_result = result
		var empty_msg := _t("base.ui.controls.export_empty", "No controls to export.")
		_set_status(empty_msg)
		_announce("export", empty_msg)
		return result
	var columns := export_columns()
	if not export_within_bounds(columns, rows):
		result["status"] = "too_large"
		_last_export_result = result
		var large_msg := _t(
			"base.ui.controls.export_too_large",
			"Controls list too large to export."
		)
		_set_status(large_msg)
		_announce("export", large_msg)
		return result
	var content := reference_text()
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
		ProjectSettings.globalize_path(target)
	):
		target = target.path_join(export_filename())
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var fail_reason := ""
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
			"base.ui.controls.export_failed",
			"Export failed: {reason}.",
			{"reason": fail_reason}
		)
		_set_status(failed_msg)
		_announce("export", failed_msg)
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
		"base.ui.controls.exported",
		"Exported {rows} controls to {file}.",
		{"rows": str(rows.size()), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce("export", msg)
	return result


func _on_copy_pressed() -> void:
	if not _open:
		return
	copy_reference()


func _on_export_pressed() -> void:
	if not _open:
		return
	export_reference()


func _set_status(text: String) -> void:
	_status_text = _bounded(text)
	if _status == null:
		return
	_status.text = _status_text
	_status.visible = not _status_text.is_empty()


func _announce(kind: String, text: String) -> void:
	_last_announcement_kind = kind
	_last_announcement = _bounded(text)
	if _status != null:
		_status.accessibility_description = _last_announcement


# --- input -----------------------------------------------------------------

## Keyboard path for the smoke and `_input`. Esc closes; F12 and Shift+/ are
## the two documented open keys, so they toggle the overlay too.
func handle_key(code: int, shift := false) -> bool:
	if not _open:
		return false
	match code:
		KEY_TAB:
			_cycle_focus(-1 if shift else 1)
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			if _activate_focused():
				return true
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
		KEY_ESCAPE, KEY_F12:
			close()
			return true
		KEY_SLASH:
			if shift:
				close()
				return true
	return false


## Gamepad path: D-pad scrolls, Left/Right walk the focus ring, A activates the
## focused action (or enters the ring from the root), B closes.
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
			if focused_target() == "root":
				_focus_target("copy")
				return true
			return _activate_focused()
		JOY_BUTTON_B:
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
		else:
			# Swallow clicks so the terrain and HUD never see them.
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("ui_up"):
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


# --- smoke interface -------------------------------------------------------

func row_count() -> int:
	return _row_nodes.size()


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


## Every gamepad column value the player sees, in render order.
func pad_tokens() -> Array:
	var tokens: Array = []
	for entry in _row_nodes:
		tokens.append(str(entry.get("pad_text", MISSING_VALUE)))
	return tokens


## Gamepad label for one localized action key (empty when not a pad row).
func pad_text_for_action(action_key: String) -> String:
	for entry in _row_nodes:
		if str(entry["action_key"]) == action_key:
			return str(entry.get("pad_text", MISSING_VALUE))
	return ""


func scroll_offset() -> int:
	return _scroll.scroll_vertical


func focus_owner_path() -> String:
	var owner := get_viewport().gui_get_focus_owner()
	return "" if owner == null else str(owner.get_path())


func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func status_text() -> String:
	return _status_text


func status_visible() -> bool:
	return _status != null and _status.visible


func last_copy_result() -> Dictionary:
	return _last_copy_result


func last_copied_text() -> String:
	return _last_copied_text


func last_export_result() -> Dictionary:
	return _last_export_result


func last_exported_text() -> String:
	return _last_exported_text


func last_export_path() -> String:
	return _last_export_path


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func copy_requests() -> int:
	return _copy_requests


func export_requests() -> int:
	return _export_requests


func row_text(row: int) -> String:
	if row < 0 or row >= _row_nodes.size():
		return ""
	return str((_row_nodes[row]["action"] as Label).text)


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
		var pad: Label = entry["pad"]
		rows.append({
			"keys": keys.text,
			"pad": pad.text,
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
		"copy": _copy_button.accessibility_name if _copy_button != null else "",
		"copy_desc": _copy_button.accessibility_description if _copy_button != null else "",
		"export": _export_button.accessibility_name if _export_button != null else "",
		"export_desc": _export_button.accessibility_description if _export_button != null else "",
		"status": _status_text,
		"status_desc": _status.accessibility_description if _status != null else "",
	}
