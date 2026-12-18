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
## Screen-reader semantics: the title, hint, each group heading, and every
## row (`<action>` name, `Keys: <keys>` description) carry a localized name and
## a bounded description (≤160 chars). The panel takes focus on open and
## releases it on close, so no other control is left focused.

const UiDirection = preload("res://ui_direction.gd")
const WorldI18n = preload("res://world_i18n.gd")
const InputBindings = preload("res://input_bindings.gd")

const A11Y_DESCRIPTION_MAX := 160
## One wheel notch or one line key scrolls this many pixels.
const SCROLL_STEP := 48
## One Page Up / Page Down press scrolls this many pixels.
const SCROLL_PAGE := 240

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
var _title: Label
var _hint: Label
var _scroll: ScrollContainer
var _columns: VBoxContainer
var _column_headers: Dictionary = {}
var _group_nodes: Array = []
var _row_nodes: Array = []


func _ready() -> void:
	layer = 85
	_i18n = WorldI18n.new() if _i18n == null else _i18n
	_build_ui()
	_apply_labels()
	apply_direction(_i18n.direction() if _i18n != null else "ltr")
	_root.visible = false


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

	_build_header()
	for group in GROUPS:
		_build_group(group)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", 13)
	_hint.add_theme_color_override("font_color", Color(0.62, 0.68, 0.76))
	column.add_child(_hint)


func _build_header() -> void:
	var header := GridContainer.new()
	header.name = "ColumnHeader"
	header.columns = 3
	header.add_theme_constant_override("h_separation", 18)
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
	label.add_theme_font_size_override("font_size", 13)
	label.add_theme_color_override("font_color", Color(0.98, 0.78, 0.25))
	return label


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
	grid.columns = 3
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
		var pad_label := Label.new()
		pad_label.name = "Pad"
		pad_label.custom_minimum_size = Vector2(190.0, 0.0)
		pad_label.add_theme_font_size_override("font_size", 15)
		pad_label.add_theme_color_override("font_color", Color(0.80, 0.86, 0.95))
		grid.add_child(pad_label)
		var action_label := Label.new()
		action_label.name = "Action"
		action_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		action_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		action_label.add_theme_font_size_override("font_size", 15)
		grid.add_child(action_label)
		_row_nodes.append({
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

	var hint := _t(
		"base.ui.controls.hint",
		"Up/Down or Page Up/Down: scroll · Esc: close"
	)
	_hint.text = hint
	_hint.accessibility_name = _t("base.ui.controls.a11y.hint", "Controls help")
	_hint.accessibility_description = _bounded(_t(
		"base.ui.controls.a11y.hint",
		"Scroll with the arrow keys or Page Up and Page Down. Escape closes it."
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
	_root.grab_focus()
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


# --- input -----------------------------------------------------------------

## Keyboard path for the smoke and `_input`. Esc closes; F12 and Shift+/ are
## the two documented open keys, so they toggle the overlay too.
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
		KEY_ESCAPE, KEY_F12:
			close()
			return true
		KEY_SLASH:
			if shift:
				close()
				return true
	return false


## Gamepad path: D-pad and B. A and Y are deliberately inert — the reference
## has nothing to activate.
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
		tokens.append(str(entry.get("pad_text", "—")))
	return tokens


## Gamepad label for one localized action key (empty when not a pad row).
func pad_text_for_action(action_key: String) -> String:
	for entry in _row_nodes:
		if str(entry["action_key"]) == action_key:
			return str(entry.get("pad_text", "—"))
	return ""


func scroll_offset() -> int:
	return _scroll.scroll_vertical


func focus_owner_path() -> String:
	var owner := get_viewport().gui_get_focus_owner()
	return "" if owner == null else str(owner.get_path())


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
	}
