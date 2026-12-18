extends Control

## Read-only controls reference opened by the pause menu (docs/100 F-3c,
## docs/102 §2.2).
##
## The list is generated from the live binding model, never from a copied
## key table: camera, build, and time rows read `input_bindings.gd`, and the
## UI rows read the engine's `InputMap`. A rebind therefore shows up the next
## time the panel is opened (and immediately through `refresh()`), with no
## second source of truth to drift.
##
## The pause overlay already owns the paused tree; this panel never touches
## the pause state. It is a modal focus surface inside that overlay: it grabs
## focus on open, consumes every key/button while visible, and emits `closed`
## so the pause menu can restore focus to its Controls row. The scroll list
## takes Up/Down, Page Up/Page Down, Home/End, the wheel, the D-pad, and the
## left stick; it clamps at both ends. Esc/B closes.
##
## Screen-reader semantics: the title, hint, panel, each group heading, and
## every row carry a localized name and a bounded (≤160 char) description.

signal closed

const InputBindings = preload("res://input_bindings.gd")
const KeybindConflicts = preload("res://keybind_conflicts.gd")
const ContrastAudit = preload("res://contrast_audit.gd")
const UiMotion = preload("res://ui_motion.gd")

const A11Y_DESCRIPTION_MAX := 160
## One wheel notch or one line key scrolls this many pixels.
const SCROLL_STEP := 48
## One Page Up / Page Down press scrolls this many pixels.
const SCROLL_PAGE := 240
const OPEN_SECONDS := 0.10

## Groups are ids, not a copied key table. The action ids are resolved live.
const GROUPS := [
	{
		"id": "camera",
		"title_key": "base.ui.pause.controls.group.camera",
		"actions": [
			"forward", "back", "left", "right",
			"camera_preset_1", "camera_preset_2",
		],
	},
	{
		"id": "build",
		"title_key": "base.ui.pause.controls.group.build",
		"actions": ["build", "rotate", "delete", "snap"],
	},
	{
		"id": "time",
		"title_key": "base.ui.pause.controls.group.time",
		"actions": ["time_pause", "time_1x", "time_2x", "time_4x"],
	},
	{
		"id": "ui",
		"title_key": "base.ui.pause.controls.group.ui",
		"actions": ["ui_accept", "ui_cancel"],
	},
	{
		"id": "world",
		"title_key": "base.ui.pause.controls.group.world",
		"actions": [
			"building_move", "blueprint_stamp", "utility_lines", "building_upgrade",
			"terraform", "land_value_overlay",
			"road_mode", "lot_mode", "zone_mode", "zone_overlay",
			"bulldoze", "raise_terrain", "lower_terrain", "world_undo",
			"road_direction", "zone_residential", "zone_commercial",
			"zone_industrial", "zone_park", "zone_erase", "crew", "industry",
			"utility", "services", "starter_cycle", "tax_policy", "loan",
			"research", "founder", "clear_settlements", "materials_boost",
			"demand_hints", "service_coverage", "heatmap", "heatmap_metric",
			"materialization", "district_focus", "construction_clock", "follow",
			"minimap", "photo_mode", "events_panel", "build_catalog", "locate_building",
			"research_panel", "data_table", "perf_hud",
			"perf_hud_page", "dashboard", "citizen_panel", "first_hour",
			"settlement_screen", "policy_create", "policy_remove",
			"policy_construction", "policy_tax_down", "policy_tax_up",
			"policy_funding_down", "policy_funding_up",
			"settlement_cycle_prev", "settlement_cycle_next",
			"settlement_rename", "settlement_tax", "settlement_member_role",
			"settlement_claim", "settlement_transfer", "settlement_release",
			"settlement_invite", "settlement_member_remove",
		],
	},
	{
		"id": "photo",
		"title_key": "base.ui.pause.controls.group.photo",
		"actions": [
			"photo_filter", "photo_fov_decrease", "photo_fov_increase",
			"photo_tilt_down", "photo_tilt_up", "photo_gallery",
			"photo_screenshot", "photo_exit",
		],
	},
]

## Pad labels for the rebindable rows. The pad buttons are dispatched by the
## world (`world_placement.gd`) rather than an InputMap action, so they are
## documented here as reference text. An absent entry renders `pad.none`.
const PAD_HINTS := {
	"forward": "left_stick",
	"back": "left_stick",
	"left": "left_stick",
	"right": "left_stick",
	"build": "a",
	"rotate": "x",
	"time_pause": "time_focus",
	"time_1x": "time_rate",
	"time_2x": "time_rate",
	"time_4x": "time_rate",
}

var _i18n
var _open := false
## `-1` follows the real connected-pad state; the smoke forces `0`/`1` so the
## pad column is testable on a headless machine.
var _pad_override := -1
var _pad_connected := false

var _panel: PanelContainer
var _title: Label
var _hint: Label
var _scroll: ScrollContainer
var _content: VBoxContainer
var _header: HBoxContainer
var _header_action: Label
var _header_keys: Label
var _header_pad: Label
var _group_nodes: Array = []
var _row_nodes: Array = []
var _tween: Tween = null
var _panel_tween: Tween = null


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	_build_ui()
	visible = false


func _build_ui() -> void:
	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.0, 0.0, 0.0, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	_panel = PanelContainer.new()
	_panel.name = "ControlsPanel"
	_panel.custom_minimum_size = Vector2(700.0, 0.0)
	var style := StyleBoxFlat.new()
	style.bg_color = ContrastAudit.PAUSE_PANEL_BG
	style.border_color = ContrastAudit.PAUSE_PANEL_BORDER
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
	_title.add_theme_font_size_override("font_size", 26)
	_title.add_theme_color_override("font_color", ContrastAudit.TITLE_COLOR)
	column.add_child(_title)

	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.custom_minimum_size = Vector2(640.0, 360.0)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.focus_mode = Control.FOCUS_NONE
	column.add_child(_scroll)

	_content = VBoxContainer.new()
	_content.name = "Content"
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 12)
	_scroll.add_child(_content)

	_header = HBoxContainer.new()
	_header.name = "Header"
	_header.add_theme_constant_override("separation", 18)
	_content.add_child(_header)

	_header_action = _column_label("Action", 180.0)
	_header_keys = _column_label("Keyboard", 240.0)
	_header_pad = _column_label("Gamepad", 170.0)
	_header.add_child(_header_action)
	_header.add_child(_header_keys)
	_header.add_child(_header_pad)

	for group in GROUPS:
		_build_group(group)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", 13)
	_hint.add_theme_color_override("font_color", ContrastAudit.MUTED_COLOR)
	column.add_child(_hint)


func _column_label(fallback: String, width: float) -> Label:
	var label := Label.new()
	label.text = fallback
	label.custom_minimum_size = Vector2(width, 0.0)
	label.add_theme_font_size_override("font_size", 13)
	label.add_theme_color_override("font_color", ContrastAudit.PAUSE_SETTINGS_COLOR)
	return label


func _build_group(group: Dictionary) -> void:
	var box := VBoxContainer.new()
	box.name = "Group_" + str(group.get("id", ""))
	box.add_theme_constant_override("separation", 4)
	_content.add_child(box)

	var heading := Label.new()
	heading.name = "Heading"
	heading.add_theme_font_size_override("font_size", 17)
	heading.add_theme_color_override("font_color", Color(0.98, 0.78, 0.25))
	box.add_child(heading)

	var rows := VBoxContainer.new()
	rows.name = "Rows"
	rows.add_theme_constant_override("separation", 3)
	box.add_child(rows)

	_group_nodes.append({
		"id": str(group.get("id", "")),
		"title_key": str(group.get("title_key", "")),
		"heading": heading,
		"rows": rows,
	})


## Rebuild every row from the live binding model. Called on open and by the
## smoke after a simulated rebind, so the displayed key is never stale.
func refresh() -> void:
	if _scroll == null:
		return
	_pad_connected = _pad_present()
	_header_pad.visible = _pad_connected
	_header_keys.custom_minimum_size = Vector2(150.0 if _pad_connected else 240.0, 0.0)
	_row_nodes.clear()
	for entry in _group_nodes:
		var rows: VBoxContainer = entry["rows"]
		for child in rows.get_children():
			rows.remove_child(child)
			child.queue_free()
		for action in _actions_for_group(str(entry["id"])):
			_add_row(rows, action)
	_apply_labels()


func _actions_for_group(id: String) -> Array:
	for group in GROUPS:
		if str(group.get("id", "")) == id:
			return (group.get("actions", []) as Array).duplicate()
	return []


func _add_row(parent: VBoxContainer, action: String) -> void:
	var row := HBoxContainer.new()
	row.name = "Row_" + action
	row.add_theme_constant_override("separation", 18)
	parent.add_child(row)

	var action_label := Label.new()
	action_label.name = "Action"
	action_label.custom_minimum_size = Vector2(180.0, 0.0)
	action_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	action_label.add_theme_font_size_override("font_size", 15)
	action_label.add_theme_color_override("font_color", ContrastAudit.CONTROL_TEXT_COLOR)
	row.add_child(action_label)

	var key_label := Label.new()
	key_label.name = "Keyboard"
	key_label.custom_minimum_size = Vector2(
		150.0 if _pad_connected else 240.0, 0.0
	)
	key_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	key_label.add_theme_font_size_override("font_size", 15)
	key_label.add_theme_color_override("font_color", ContrastAudit.PAUSE_SETTINGS_COLOR)
	row.add_child(key_label)

	var pad_label := Label.new()
	pad_label.name = "Gamepad"
	pad_label.custom_minimum_size = Vector2(170.0, 0.0)
	pad_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pad_label.add_theme_font_size_override("font_size", 15)
	pad_label.add_theme_color_override("font_color", ContrastAudit.PAUSE_SETTINGS_COLOR)
	pad_label.visible = _pad_connected
	row.add_child(pad_label)

	_row_nodes.append({
		"action": action,
		"action_label": action_label,
		"key_label": key_label,
		"pad_label": pad_label,
	})


func _apply_labels() -> void:
	if _title == null:
		return
	var title := _t("base.ui.pause.controls.title", "Controls")
	_title.text = title
	_title.accessibility_name = _t("base.ui.pause.controls.a11y.title", "Controls reference")
	_title.accessibility_description = _bounded(title)

	var panel_desc := _t(
		"base.ui.pause.controls.a11y.panel",
		"Read-only list of the current keyboard and gamepad bindings."
	)
	accessibility_name = _t("base.ui.pause.controls.a11y.title", "Controls reference")
	accessibility_description = _bounded(panel_desc)
	_panel.accessibility_name = title
	_panel.accessibility_description = _bounded(panel_desc)

	_header_action.text = _t("base.ui.pause.controls.column.action", "Action")
	_header_keys.text = _t("base.ui.pause.controls.column.keyboard", "Keyboard")
	_header_pad.text = _t("base.ui.pause.controls.column.pad", "Gamepad")
	_header_pad.visible = _pad_connected

	for entry in _group_nodes:
		var heading: Label = entry["heading"]
		var group_title := _t(str(entry["title_key"]), str(entry["id"]))
		heading.text = group_title
		heading.accessibility_name = group_title
		heading.accessibility_description = _bounded(
			_t("base.ui.pause.controls.a11y.group", "Control group")
		)

	for entry in _row_nodes:
		var action := str(entry["action"])
		var action_label: Label = entry["action_label"]
		var key_label: Label = entry["key_label"]
		var pad_label: Label = entry["pad_label"]
		var action_text := _action_label(action)
		var keys_text := _key_text(action)
		var pad_text := _pad_text(action)
		action_label.text = action_text
		key_label.text = keys_text
		pad_label.text = pad_text
		pad_label.visible = _pad_connected
		var description := _t(
			"base.ui.pause.controls.a11y.row",
			"{action}: {keys}",
			{"action": action_text, "keys": keys_text}
		)
		if _pad_connected:
			description += " · " + _t(
				"base.ui.pause.controls.a11y.pad",
				"Gamepad: {keys}",
				{"keys": pad_text}
			)
		action_label.accessibility_name = action_text
		action_label.accessibility_description = _bounded(description)
		key_label.accessibility_name = keys_text
		key_label.accessibility_description = _bounded(description)
		pad_label.accessibility_name = pad_text
		pad_label.accessibility_description = _bounded(description)

	var hint := _t(
		"base.ui.pause.controls.hint",
		"Up/Down or Page Up/Down: scroll · Esc/B: close"
	)
	_hint.text = hint
	_hint.accessibility_name = _t("base.ui.pause.controls.a11y.hint", "Controls help")
	_hint.accessibility_description = _bounded(
		_t(
			"base.ui.pause.controls.a11y.hint",
			"Scroll with the arrow keys, Page Up and Page Down, or the mouse wheel. Escape or B closes it."
		)
	)


func _action_label(action: String) -> String:
	if InputBindings.TIME_ACTIONS.has(action):
		return _t("base.ui.pause.controls.action." + action, action)
	return _t("base.ui.menu.settings.actions." + action, action)


## Keyboard text for one row. Movement, action, and time keys all resolve
## through `input_bindings.gd`; UI rows resolve from the engine `InputMap`.
func _key_text(action: String) -> String:
	var key := _bound_key(action)
	if key > 0:
		return _key_label(key)
	if KeybindConflicts.exists(action):
		var fixed := _fixed_key_text(action)
		if not fixed.is_empty():
			return fixed
	return _ui_events_text(action, false)


## Keyboard text for a fixed catalog action (for example `Shift+M`), resolved
## from `KeybindConflicts.slots()` so the reference shares the conflict table.
func _fixed_key_text(action: String) -> String:
	var parts := PackedStringArray()
	for raw in KeybindConflicts.slots(action):
		var slot: Dictionary = raw
		if str(slot.get("kind", "key")) != "key":
			continue
		var code := int(slot.get("code", 0))
		if code <= 0:
			continue
		var label := _key_label(code)
		match str(slot.get("mod", "none")):
			"ctrl":
				label = "Ctrl+" + label
			"shift":
				label = "Shift+" + label
			"alt":
				label = "Alt+" + label
			"meta":
				label = "Meta+" + label
		if not parts.has(label):
			parts.append(label)
	return " / ".join(parts)


func _bound_key(action: String) -> int:
	if InputBindings.is_move_action(action):
		return InputBindings.key_for(action)
	if InputBindings.ACTION_SET.has(action):
		return InputBindings.key_for_action(action)
	if InputBindings.TIME_ACTIONS.has(action):
		return InputBindings.time_key(action)
	return 0


func _pad_text(action: String) -> String:
	if not _pad_connected:
		return ""
	if action == "ui_accept" or action == "ui_cancel":
		var live := _ui_events_text(action, true)
		if not live.is_empty():
			return live
	# Rebindable pad actions read the live `[pad_actions]` map so a custom
	# button shows on the next open (and immediately through `refresh()`).
	if InputBindings.PAD_ACTION_SET.has(action):
		var button := InputBindings.pad_action_button(action)
		if button >= 0:
			return InputBindings.pad_button_label(button)
	if action == "time_pause":
		var focus_button := InputBindings.pad_action_button("time_focus")
		if focus_button == InputBindings.default_pad_action_button("time_focus"):
			return _t("base.ui.pause.controls.pad.time_focus", "Back, then A")
		return _t(
			"base.ui.pause.controls.pad.time_focus_custom",
			"{button}, then A",
			{"button": InputBindings.pad_button_label(focus_button)},
		)
	var hint := str(PAD_HINTS.get(action, ""))
	if hint.is_empty():
		return _t("base.ui.pause.controls.pad.none", "—")
	return _t("base.ui.pause.controls.pad." + hint, hint)


func _key_label(keycode: int) -> String:
	var label := OS.get_keycode_string(keycode)
	return label if not label.is_empty() else "#%d" % keycode


func _ui_events_text(action: String, pad: bool) -> String:
	if not InputMap.has_action(action):
		return ""
	var parts := PackedStringArray()
	for event in InputMap.action_get_events(action):
		if pad and event is InputEventJoypadButton:
			var button := _joy_label((event as InputEventJoypadButton).button_index)
			if not button.is_empty() and not parts.has(button):
				parts.append(button)
		elif not pad and event is InputEventKey:
			var key_event := event as InputEventKey
			var code := key_event.physical_keycode
			if code == 0:
				code = key_event.keycode
			var label := _key_label(code) if code > 0 else ""
			if not label.is_empty() and not parts.has(label):
				parts.append(label)
	return " / ".join(parts)


func _joy_label(button: int) -> String:
	if button < 0 or button > JOY_BUTTON_MAX:
		return ""
	return InputBindings.pad_button_label(button)


func _t(key: String, fallback: String, values: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(values)
	return str(_i18n.t(key, values))


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_DESCRIPTION_MAX:
		return trimmed.substr(0, A11Y_DESCRIPTION_MAX).strip_edges()
	return trimmed


# --- pad state -------------------------------------------------------------

func _pad_present() -> bool:
	if _pad_override >= 0:
		return _pad_override == 1
	return Input.get_connected_joypads().size() > 0


## Test hook: force the pad column on or off without a physical controller.
func set_pad_connected(value: bool) -> void:
	_pad_override = 1 if value else 0
	if _open:
		refresh()


func pad_enabled() -> bool:
	return _pad_connected


# --- open/close ------------------------------------------------------------

func is_open() -> bool:
	return _open


## Show the reference. Called only from an already-open pause overlay; the
## tree pause state belongs to that overlay and is never touched here.
func open(p_i18n = null) -> bool:
	if _open:
		return false
	if p_i18n != null:
		_i18n = p_i18n
	_open = true
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	refresh()
	_scroll.scroll_vertical = 0
	grab_focus()
	_cancel_motion()
	_tween = UiMotion.fade_in(self, OPEN_SECONDS)
	_panel_tween = UiMotion.slide_in(_panel, Vector2(0.0, 10.0), OPEN_SECONDS)
	return true


## Hide the reference and tell the pause menu to restore its Controls row.
func close() -> bool:
	if not _open:
		return false
	_open = false
	_cancel_motion()
	visible = false
	modulate.a = 1.0
	release_focus()
	closed.emit()
	return true


func configure(p_i18n) -> void:
	if p_i18n == null:
		return
	_i18n = p_i18n
	if _open:
		refresh()


func _cancel_motion() -> void:
	if _tween != null:
		UiMotion.cancel(_tween, self, 1.0)
		_tween = null
	if _panel_tween != null:
		UiMotion.cancel(_panel_tween, _panel, 1.0)
		_panel_tween = null


# --- input -----------------------------------------------------------------

## Keyboard path for the pause overlay's dispatcher. Every key is consumed
## while the panel is open, so no menu or gameplay shortcut leaks through.
func handle_key(code: int, shift: bool = false) -> bool:
	if not _open:
		return false
	match code:
		KEY_UP:
			_scroll_by(-SCROLL_STEP)
		KEY_DOWN:
			_scroll_by(SCROLL_STEP)
		KEY_PAGEUP:
			_scroll_by(-SCROLL_PAGE)
		KEY_PAGEDOWN:
			_scroll_by(SCROLL_PAGE)
		KEY_HOME:
			_scroll.scroll_vertical = 0
		KEY_END:
			_scroll.scroll_vertical = scroll_limit()
		KEY_ESCAPE:
			close()
	return true


func handle_joy_button(button: int) -> bool:
	if not _open:
		return false
	match button:
		JOY_BUTTON_DPAD_UP:
			_scroll_by(-SCROLL_STEP)
		JOY_BUTTON_DPAD_DOWN:
			_scroll_by(SCROLL_STEP)
		JOY_BUTTON_B:
			close()
	return true


## Analog stick / remapped-action path.
func handle_action(action: String) -> bool:
	if not _open:
		return false
	match action:
		"ui_up":
			_scroll_by(-SCROLL_STEP)
		"ui_down":
			_scroll_by(SCROLL_STEP)
		"ui_page_up":
			_scroll_by(-SCROLL_PAGE)
		"ui_page_down":
			_scroll_by(SCROLL_PAGE)
		"ui_cancel":
			close()
	return true


func handle_wheel(button: int) -> bool:
	if not _open:
		return false
	if button == MOUSE_BUTTON_WHEEL_UP:
		_scroll_by(-SCROLL_STEP)
		return true
	if button == MOUSE_BUTTON_WHEEL_DOWN:
		_scroll_by(SCROLL_STEP)
		return true
	return false


func _scroll_by(amount: int) -> void:
	_scroll.scroll_vertical = clampi(
		_scroll.scroll_vertical + amount, 0, scroll_limit()
	)


# --- smoke interface -------------------------------------------------------

func scroll_offset() -> int:
	return _scroll.scroll_vertical if _scroll != null else 0


func scroll_limit() -> int:
	if _scroll == null:
		return 0
	var bar := _scroll.get_v_scroll_bar()
	return int(maxf(0.0, bar.max_value - bar.page))


func scroll_to_start() -> void:
	if _scroll != null:
		_scroll.scroll_vertical = 0


func scroll_to_end() -> void:
	if _scroll != null:
		_scroll.scroll_vertical = scroll_limit()


func group_ids() -> Array:
	var ids: Array = []
	for entry in _group_nodes:
		ids.append(str(entry["id"]))
	return ids


func group_title(id: String) -> String:
	for entry in _group_nodes:
		if str(entry["id"]) == id:
			return (entry["heading"] as Label).text
	return ""


func action_ids() -> Array:
	var ids: Array = []
	for entry in _row_nodes:
		ids.append(str(entry["action"]))
	return ids


func action_count() -> int:
	return _row_nodes.size()


func displayed_key(action: String) -> String:
	for entry in _row_nodes:
		if str(entry["action"]) == action:
			return (entry["key_label"] as Label).text
	return ""


func displayed_pad(action: String) -> String:
	for entry in _row_nodes:
		if str(entry["action"]) == action:
			return (entry["pad_label"] as Label).text
	return ""


func title_text() -> String:
	return _title.text if _title != null else ""


func focus_owner_path() -> String:
	var owner := get_viewport().gui_get_focus_owner()
	return "" if owner == null else str(owner.get_path())


func accessibility_snapshot() -> Dictionary:
	var groups: Array = []
	for entry in _group_nodes:
		var heading: Label = entry["heading"]
		groups.append({
			"id": str(entry["id"]),
			"name": heading.accessibility_name,
			"description": heading.accessibility_description,
		})
	var rows: Array = []
	for entry in _row_nodes:
		rows.append({
			"action": str(entry["action"]),
			"keys": (entry["key_label"] as Label).text,
			"pad": (entry["pad_label"] as Label).text,
			"name": (entry["action_label"] as Label).accessibility_name,
			"description": (entry["action_label"] as Label).accessibility_description,
		})
	return {
		"locale": _i18n.locale() if _i18n != null else "",
		"title": title_text(),
		"panel": accessibility_description,
		"hint": _hint.text if _hint != null else "",
		"pad": _pad_connected,
		"groups": groups,
		"rows": rows,
	}
