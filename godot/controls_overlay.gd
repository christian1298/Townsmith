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
## focus on open, consumes navigation keys/buttons while visible, and emits
## `closed` so the pause menu can restore focus to its Controls row.
##
## Filter: a focusable LineEdit and Clear button above the list filter rows
## live (case-insensitive, whitespace-trimmed) over the raw action id, the
## localized label, the displayed keyboard key, the displayed gamepad button
## (only while the pad column is present), and the localized/id group. The
## six groups and their actions keep their deterministic order; empty groups
## hide, a visible result count shows `Showing X of Y actions`, and a
## localized no-match state replaces the rows. Open resets the filter; Clear
## restores the full list. Filtering is read-only and never touches bindings,
## `InputMap`, saves, or the pause state.
##
## The scroll list takes Up/Down, Page Up/Page Down, Home/End, the wheel, the
## D-pad, and the left stick; it clamps at both ends. Esc/B closes. Tab (or
## D-pad Left/Right) cycles the modal focus ring between the filter field,
## Clear when enabled, and the overlay root.
##
## Screen-reader semantics: the title, hint, panel, filter field/button,
## Copy/Export actions, result count, empty state, each group heading, and
## every row carry a localized name and a bounded (≤160 char) description;
## filter, copy, and export changes announce through a zero-alpha polite live
## region at the root.
##
## Copy / Ctrl+C and Export TSV operate on the currently visible (filtered)
## rows, with a localized summary header and counts. Export writes atomic
## deterministic `controls_reference.tsv` under `user://exports/` (or an
## injected test directory). Empty/no-match/copy-unavailable/oversize/failure
## cases report explicit localized status instead of writing an empty file.
## Both actions are read-only over the binding model: they never touch
## bindings, `InputMap`, settings, saves, or the pause state.

signal closed

const InputBindings = preload("res://input_bindings.gd")
const KeybindConflicts = preload("res://keybind_conflicts.gd")
const ContrastAudit = preload("res://contrast_audit.gd")
const UiMotion = preload("res://ui_motion.gd")

const A11Y_DESCRIPTION_MAX := 160
const A11Y_LIVE_POLITE := 1
const FILTER_MAX_LENGTH := 64
## One wheel notch or one line key scrolls this many pixels.
const SCROLL_STEP := 48
## One Page Up / Page Down press scrolls this many pixels.
const SCROLL_PAGE := 240
const OPEN_SECONDS := 0.10
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "controls_reference.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576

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
var _filter_text := ""
var _filter_updating := false
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
var _copy_requests := 0
var _export_requests := 0
var _last_copied_text := ""
var _last_copy_result: Dictionary = {}
var _last_exported_text := ""
var _last_export_path := ""
var _last_export_result: Dictionary = {}
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES
var _status_text := ""

var _panel: PanelContainer
var _title: Label
var _filter_bar: HBoxContainer
var _filter_label: Label
var _filter_edit: LineEdit
var _clear_button: Button
var _filter_status: Label
var _action_bar: HBoxContainer
var _copy_button: Button
var _export_button: Button
var _copy_export_status: Label
var _empty_label: Label
var _hint: Label
var _scroll: ScrollContainer
var _content: VBoxContainer
var _header: HBoxContainer
var _header_action: Label
var _header_keys: Label
var _header_pad: Label
var _a11y: Label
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

	_build_filter_bar(column)
	_build_action_bar(column)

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

	_empty_label = Label.new()
	_empty_label.name = "Empty"
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.custom_minimum_size = Vector2(0.0, 120.0)
	_empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty_label.add_theme_font_size_override("font_size", 16)
	_empty_label.add_theme_color_override("font_color", ContrastAudit.PAUSE_SETTINGS_COLOR)
	_empty_label.visible = false
	_content.add_child(_empty_label)

	for group in GROUPS:
		_build_group(group)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", 13)
	_hint.add_theme_color_override("font_color", ContrastAudit.MUTED_COLOR)
	column.add_child(_hint)

	# Zero-alpha polite live region at the always-visible root so filter count
	# and no-match announcements reach a screen reader after content hides.
	_a11y = Label.new()
	_a11y.name = "ControlsOverlayA11y"
	_a11y.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_a11y.custom_minimum_size = Vector2(1.0, 1.0)
	_a11y.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_a11y.focus_mode = Control.FOCUS_NONE
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	add_child(_a11y)


func _build_filter_bar(column: VBoxContainer) -> void:
	_filter_bar = HBoxContainer.new()
	_filter_bar.name = "FilterBar"
	_filter_bar.add_theme_constant_override("separation", 8)
	column.add_child(_filter_bar)

	_filter_label = Label.new()
	_filter_label.name = "FilterLabel"
	_filter_label.add_theme_font_size_override("font_size", 14)
	_filter_label.add_theme_color_override("font_color", ContrastAudit.PAUSE_SETTINGS_COLOR)
	_filter_bar.add_child(_filter_label)

	_filter_edit = LineEdit.new()
	_filter_edit.name = "Filter"
	_filter_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_filter_edit.custom_minimum_size = Vector2(0.0, 32.0)
	_filter_edit.focus_mode = Control.FOCUS_ALL
	_filter_edit.max_length = FILTER_MAX_LENGTH
	_filter_edit.add_theme_font_size_override("font_size", 14)
	_filter_edit.add_theme_color_override("font_color", ContrastAudit.CONTROL_TEXT_COLOR)
	_filter_edit.add_theme_color_override("font_placeholder_color", ContrastAudit.MUTED_COLOR)
	var edit_normal := StyleBoxFlat.new()
	edit_normal.bg_color = ContrastAudit.PANEL_BG
	edit_normal.border_color = ContrastAudit.PANEL_BORDER
	edit_normal.set_border_width_all(1)
	edit_normal.set_corner_radius_all(4)
	edit_normal.set_content_margin_all(5)
	_filter_edit.add_theme_stylebox_override("normal", edit_normal)
	_filter_edit.add_theme_stylebox_override("focus", _focus_style())
	_filter_edit.text_changed.connect(_on_filter_changed)
	_filter_bar.add_child(_filter_edit)

	_clear_button = Button.new()
	_clear_button.name = "ClearFilter"
	_clear_button.custom_minimum_size = Vector2(120.0, 32.0)
	_clear_button.focus_mode = Control.FOCUS_ALL
	_clear_button.add_theme_font_size_override("font_size", 13)
	_clear_button.add_theme_color_override("font_color", ContrastAudit.CONTROL_TEXT_COLOR)
	_clear_button.add_theme_color_override("font_hover_color", ContrastAudit.TITLE_COLOR)
	_clear_button.add_theme_color_override("font_pressed_color", ContrastAudit.ACCENT_COLOR)
	_clear_button.add_theme_color_override("font_focus_color", ContrastAudit.TITLE_COLOR)
	var button_normal := StyleBoxFlat.new()
	button_normal.bg_color = ContrastAudit.BUTTON_NORMAL_BG
	button_normal.border_color = ContrastAudit.BUTTON_BORDER
	button_normal.set_border_width_all(1)
	button_normal.set_corner_radius_all(4)
	button_normal.set_content_margin_all(5)
	_clear_button.add_theme_stylebox_override("normal", button_normal)
	var button_hover := button_normal.duplicate() as StyleBoxFlat
	button_hover.bg_color = ContrastAudit.BUTTON_HOVER_BG
	button_hover.border_color = ContrastAudit.ACCENT_COLOR
	_clear_button.add_theme_stylebox_override("hover", button_hover)
	_clear_button.add_theme_stylebox_override("pressed", button_hover)
	var button_disabled := button_normal.duplicate() as StyleBoxFlat
	button_disabled.bg_color = ContrastAudit.PAUSE_PANEL_BG
	button_disabled.border_color = ContrastAudit.PANEL_BORDER
	_clear_button.add_theme_stylebox_override("disabled", button_disabled)
	_clear_button.add_theme_stylebox_override("focus", _focus_style())
	_clear_button.disabled = true
	_clear_button.pressed.connect(_on_clear_pressed)
	_filter_bar.add_child(_clear_button)

	_filter_status = Label.new()
	_filter_status.name = "FilterStatus"
	_filter_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_filter_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_filter_status.add_theme_font_size_override("font_size", 13)
	_filter_status.add_theme_color_override("font_color", ContrastAudit.ACCENT_COLOR)
	_filter_status.visible = false
	column.add_child(_filter_status)


func _build_action_bar(column: VBoxContainer) -> void:
	_action_bar = HBoxContainer.new()
	_action_bar.name = "ActionBar"
	_action_bar.add_theme_constant_override("separation", 8)
	column.add_child(_action_bar)

	_copy_button = _action_button("Copy", 120.0)
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _action_button("Export", 130.0)
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_copy_export_status = Label.new()
	_copy_export_status.name = "CopyExportStatus"
	_copy_export_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_copy_export_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_copy_export_status.add_theme_font_size_override("font_size", 13)
	_copy_export_status.add_theme_color_override("font_color", ContrastAudit.ACCENT_COLOR)
	_copy_export_status.visible = false
	column.add_child(_copy_export_status)


func _action_button(fallback: String, width: float) -> Button:
	var button := Button.new()
	button.name = fallback
	button.text = fallback
	button.custom_minimum_size = Vector2(width, 32.0)
	button.focus_mode = Control.FOCUS_ALL
	button.add_theme_font_size_override("font_size", 13)
	button.add_theme_color_override("font_color", ContrastAudit.CONTROL_TEXT_COLOR)
	button.add_theme_color_override("font_hover_color", ContrastAudit.TITLE_COLOR)
	button.add_theme_color_override("font_pressed_color", ContrastAudit.ACCENT_COLOR)
	button.add_theme_color_override("font_focus_color", ContrastAudit.TITLE_COLOR)
	var normal := StyleBoxFlat.new()
	normal.bg_color = ContrastAudit.BUTTON_NORMAL_BG
	normal.border_color = ContrastAudit.BUTTON_BORDER
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(4)
	normal.set_content_margin_all(5)
	button.add_theme_stylebox_override("normal", normal)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = ContrastAudit.BUTTON_HOVER_BG
	hover.border_color = ContrastAudit.ACCENT_COLOR
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", hover)
	button.add_theme_stylebox_override("focus", _focus_style())
	return button


func _focus_style() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = ContrastAudit.BUTTON_HOVER_BG
	ring.border_color = ContrastAudit.ACCENT_COLOR
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(4)
	ring.set_content_margin_all(4)
	return ring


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
		"box": box,
		"heading": heading,
		"rows": rows,
	})


## Rebuild the displayed rows from the live binding model and the trimmed
## case-insensitive filter query. Called on open, on every filter edit, and by
## the smoke after a simulated rebind, so the displayed key is never stale.
func refresh() -> void:
	if _scroll == null:
		return
	_pad_connected = _pad_present()
	_header_pad.visible = _pad_connected
	_header_keys.custom_minimum_size = Vector2(150.0 if _pad_connected else 240.0, 0.0)
	_row_nodes.clear()
	var query := _normalized_query()
	for entry in _group_nodes:
		var rows: VBoxContainer = entry["rows"]
		var group_id := str(entry["id"])
		for child in rows.get_children():
			rows.remove_child(child)
			child.queue_free()
		var matched := 0
		for action in _actions_for_group(group_id):
			if query.is_empty() or _action_matches(str(action), group_id, query):
				_add_row(rows, action, group_id)
				matched += 1
		var box: VBoxContainer = entry["box"]
		box.visible = matched > 0
	_apply_labels()


func _actions_for_group(id: String) -> Array:
	for group in GROUPS:
		if str(group.get("id", "")) == id:
			return (group.get("actions", []) as Array).duplicate()
	return []


func _normalized_query() -> String:
	return _filter_text.strip_edges().to_lower()


func _group_label(group_id: String) -> String:
	for group in GROUPS:
		if str(group.get("id", "")) == group_id:
			return _t(str(group.get("title_key", "")), group_id)
	return group_id


## A row matches when the trimmed lower-case query is a substring of any of
## its live displayed or identifying fields: raw action id, localized label,
## keyboard key text, pad button text, group id, or localized group title.
func _action_matches(action: String, group_id: String, query: String) -> bool:
	var fields := [
		action,
		_action_label(action),
		_key_text(action),
		_pad_text(action),
		group_id,
		_group_label(group_id),
	]
	for raw in fields:
		if str(raw).to_lower().contains(query):
			return true
	return false


func _total_action_count() -> int:
	var total := 0
	for group in GROUPS:
		total += (group.get("actions", []) as Array).size()
	return total


func _add_row(parent: VBoxContainer, action: String, group_id: String) -> void:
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
		"group_id": group_id,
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

	var filter_name := _t("base.ui.pause.controls.filter.a11y_name", "Filter controls")
	var filter_desc := _t(
		"base.ui.pause.controls.filter.a11y_desc",
		"Type to filter actions by id, label, key, gamepad button, or group."
	)
	if _filter_label != null:
		_filter_label.text = _t("base.ui.pause.controls.filter.label", "Filter")
		_filter_label.accessibility_name = _bounded(filter_name)
		_filter_label.accessibility_description = _bounded(filter_desc)
	if _filter_edit != null:
		_filter_edit.placeholder_text = _t(
			"base.ui.pause.controls.filter.placeholder",
			"Action, key, pad, or group"
		)
		_sync_filter_field()
		_filter_edit.accessibility_name = _bounded(filter_name)
		_filter_edit.accessibility_description = _bounded(filter_desc)
	if _clear_button != null:
		var clear_text := _t("base.ui.pause.controls.filter.clear", "Clear filter")
		_clear_button.text = clear_text
		_clear_button.accessibility_name = _bounded(clear_text)
		_clear_button.accessibility_description = _bounded(_t(
			"base.ui.pause.controls.filter.clear_desc",
			"Clear the filter and show every control."
		))
		_clear_button.disabled = _filter_text.is_empty()
	if _copy_button != null:
		var copy_text := _t("base.ui.pause.controls.copy", "Copy")
		_copy_button.text = copy_text
		_copy_button.accessibility_name = _bounded(copy_text)
		_copy_button.accessibility_description = _bounded(_t(
			"base.ui.pause.controls.copy_desc",
			"Copy the visible controls to the clipboard."
		))
	if _export_button != null:
		var export_text := _t("base.ui.pause.controls.export", "Export TSV")
		_export_button.text = export_text
		_export_button.accessibility_name = _bounded(export_text)
		_export_button.accessibility_description = _bounded(_t(
			"base.ui.pause.controls.export_desc",
			"Save the visible controls as a TSV file."
		))

	var query_active := not _normalized_query().is_empty()
	var total := _total_action_count()
	var shown := _row_nodes.size()
	if _filter_status != null:
		_filter_status.visible = query_active
		if query_active:
			_filter_status.text = _t(
				"base.ui.pause.controls.filter.showing",
				"Showing {shown} of {total} actions",
				{"shown": _fmt_int(shown), "total": _fmt_int(total)}
			)
		else:
			_filter_status.text = ""
		_filter_status.accessibility_name = _bounded(_filter_status.text)
		_filter_status.accessibility_description = _bounded(_filter_status.text)
	if _empty_label != null:
		var empty := query_active and shown == 0
		_empty_label.visible = empty
		if empty:
			_empty_label.text = _t(
				"base.ui.pause.controls.filter.empty",
				"No actions match. Clear the filter to show all controls."
			)
		else:
			_empty_label.text = ""
		_empty_label.accessibility_name = _bounded(_empty_label.text)
		_empty_label.accessibility_description = _bounded(_empty_label.text)
	if _header != null:
		_header.visible = shown > 0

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
		"Tab: filter/Copy/Export · Up/Down or Page Up/Down: scroll · Esc/B: close"
	)
	_hint.text = hint
	_hint.accessibility_name = _t("base.ui.pause.controls.a11y.hint", "Controls help")
	_hint.accessibility_description = _bounded(
		_t(
			"base.ui.pause.controls.a11y.hint",
			"Tab focuses controls. Arrows or Page Up/Down scroll. Esc/B closes."
		)
	)
	if _a11y != null:
		_a11y.accessibility_live = A11Y_LIVE_POLITE
		_a11y.accessibility_description = _bounded(_t(
			"base.ui.pause.controls.filter.a11y_live",
			"Controls filter announcements"
		))
		if _last_announcement.is_empty():
			_a11y.accessibility_name = _a11y.accessibility_description
	_apply_status()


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
	_set_status("")
	refresh()
	if not _open:
		return
	if _scroll != null:
		_scroll.scroll_vertical = 0
	_restore_focus_after_filter()
	if announce:
		_announce_filter_result()


func _restore_focus_after_filter() -> void:
	if _clear_button != null and _clear_button.disabled \
			and _clear_button.has_focus():
		if _filter_edit != null and is_instance_valid(_filter_edit):
			_filter_edit.grab_focus()
		else:
			grab_focus()
		return
	if _filter_edit != null and is_instance_valid(_filter_edit) \
			and not _filter_edit.has_focus() and not has_focus() \
			and not (_clear_button != null and _clear_button.has_focus()) \
			and not copy_has_focus() and not export_has_focus():
		_filter_edit.grab_focus()


func _announce_filter_result() -> void:
	var total := _total_action_count()
	var shown := _row_nodes.size()
	if _normalized_query().is_empty():
		_announce(_t(
			"base.ui.pause.controls.filter.announce_all",
			"Showing all {total} actions.",
			{"total": _fmt_int(total)}
		), "filter")
		return
	if shown == 0:
		_announce(_t(
			"base.ui.pause.controls.filter.announce_empty",
			"No actions match. Showing 0 of {total} actions.",
			{"total": _fmt_int(total)}
		), "filter")
		return
	_announce(_t(
		"base.ui.pause.controls.filter.announce",
		"Showing {shown} of {total} actions.",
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


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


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


# --- copy / export ---------------------------------------------------------

## Quote TSV fields containing tabs, newlines, carriage returns, or quotes using
## standard double-quote escaping so row/column shape survives round trips.
func tsv_escape(value: String) -> String:
	if not (
		value.contains("\t") or value.contains("\n")
		or value.contains("\r") or value.contains("\"")
	):
		return value
	return "\"" + value.replace("\"", "\"\"") + "\""


func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	var header: PackedStringArray = PackedStringArray()
	for column in columns:
		header.append(tsv_escape(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = []
		if row is Array:
			cells = row
		var parts: PackedStringArray = PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines)


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable without a
## synthetic catalog; non-positive values restore the shipped constants.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_limits() -> Dictionary:
	return {
		"rows": _export_max_rows,
		"bytes": _export_max_bytes,
	}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(export_filename())


func export_columns() -> Array:
	var columns: Array = [
		_t("base.ui.pause.controls.export.column.group", "Group"),
		_t("base.ui.pause.controls.column.action", "Action"),
		_t("base.ui.pause.controls.export.column.id", "ID"),
		_t("base.ui.pause.controls.column.keyboard", "Keyboard"),
	]
	if _pad_connected:
		columns.append(_t("base.ui.pause.controls.column.pad", "Gamepad"))
	return columns


func _summary_for(shown: int, total: int, filtered: bool) -> String:
	var title := _t("base.ui.pause.controls.title", "Controls")
	if filtered:
		return _t(
			"base.ui.pause.controls.export.summary_filtered",
			"{title} — showing {shown} of {total} actions",
			{
				"title": title,
				"shown": _fmt_int(shown),
				"total": _fmt_int(total),
			}
		)
	return _t(
		"base.ui.pause.controls.export.summary_all",
		"{title} — showing all {total} actions",
		{"title": title, "total": _fmt_int(total)}
	)


func export_summary() -> String:
	return _summary_for(
		_row_nodes.size(), _total_action_count(), is_filter_active()
	)


## Visible rows in deterministic group/action order as export cells. The
## Gamepad column is present only while the pad column is shown, matching the
## displayed table and filter matching rules.
func visible_export_rows() -> Array:
	var rows: Array = []
	if _panel == null:
		return rows
	for entry in _row_nodes:
		var action := str(entry["action"])
		var group_id := str(entry.get("group_id", ""))
		var action_label: Label = entry["action_label"]
		var key_label: Label = entry["key_label"]
		var pad_label: Label = entry["pad_label"]
		var cells: Array = [
			_group_label(group_id),
			action_label.text,
			action,
			key_label.text,
		]
		if _pad_connected:
			cells.append(pad_label.text)
		rows.append(cells)
	return rows


func build_export_text(columns: Array, rows: Array, summary: String = "") -> String:
	if columns.is_empty() or rows.is_empty():
		return ""
	var line := summary.strip_edges()
	if line.is_empty():
		line = _summary_for(rows.size(), _total_action_count(), is_filter_active())
	return "# " + line + "\n" + format_tsv(columns, rows) + "\n"


func reference_text() -> String:
	var rows := visible_export_rows()
	if rows.is_empty():
		return ""
	return build_export_text(export_columns(), rows, export_summary())


func export_within_bounds(columns: Array, rows: Array) -> bool:
	if columns.is_empty() or rows.is_empty():
		return false
	if rows.size() > _export_max_rows:
		return false
	var text := build_export_text(columns, rows)
	return text.to_utf8_buffer().size() <= _export_max_bytes


## Copy the visible controls as TSV (only filtered rows while a filter is
## active, with the localized summary/header and counts). A headless display
## server records the value and reports an unavailable clipboard status
## without pretending the OS clipboard was written.
func copy_reference() -> Dictionary:
	_copy_requests += 1
	var query_active := is_filter_active()
	var rows := visible_export_rows()
	var result := {
		"ok": false,
		"status": "empty",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": rows.size(),
		"total_rows": _total_action_count(),
		"filtered": query_active,
		"reason": "",
	}
	if rows.is_empty():
		_last_copy_result = result
		var empty_msg: String
		if query_active and _total_action_count() > 0:
			empty_msg = _t(
				"base.ui.pause.controls.copy_no_match",
				"No matching controls to copy."
			)
		else:
			empty_msg = _t(
				"base.ui.pause.controls.copy_empty",
				"No controls to copy."
			)
		_set_status(empty_msg)
		_announce(empty_msg, "copy")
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
		result["clipboard"] = false
		result["written"] = false
		result["status"] = "unavailable"
		result["reason"] = "headless" if headless else "no_clipboard"
	result["ok"] = true
	result["text"] = text
	_last_copied_text = text
	_last_copy_result = result
	var msg: String
	if str(result.get("status", "")) == "copied":
		if query_active:
			msg = _t(
				"base.ui.pause.controls.copied_filtered",
				"Copied {rows} of {total} controls.",
				{
					"rows": _fmt_int(rows.size()),
					"total": _fmt_int(_total_action_count()),
				}
			)
		else:
			msg = _t(
				"base.ui.pause.controls.copied",
				"Copied {rows} controls.",
				{"rows": _fmt_int(rows.size())}
			)
	else:
		if query_active:
			msg = _t(
				"base.ui.pause.controls.copy_unavailable_filtered",
				"Clipboard unavailable; {rows} of {total} controls recorded.",
				{
					"rows": _fmt_int(rows.size()),
					"total": _fmt_int(_total_action_count()),
				}
			)
		else:
			msg = _t(
				"base.ui.pause.controls.copy_unavailable",
				"Clipboard unavailable; {rows} controls recorded.",
				{"rows": _fmt_int(rows.size())}
			)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the visible controls (filtered rows while a filter is active) as
## deterministic TSV. Writes through a `.tmp` sibling plus rename so a partial
## file never appears under the final name; empty/no-match/unavailable/
## oversized lists are refused before any filesystem write. `path` overrides
## the default `user://exports/controls_reference.tsv`.
func export_reference(path: String = "") -> Dictionary:
	_export_requests += 1
	var query_active := is_filter_active()
	var rows := visible_export_rows()
	var result := {
		"ok": false,
		"status": "unavailable",
		"path": "",
		"file": "",
		"rows": rows.size(),
		"total_rows": _total_action_count(),
		"filtered": query_active,
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "",
	}
	if _panel == null or _scroll == null:
		_last_export_result = result
		var unavailable_msg := _t(
			"base.ui.pause.controls.export_unavailable",
			"Export unavailable."
		)
		_set_status(unavailable_msg)
		_announce(unavailable_msg, "export")
		return result
	if rows.is_empty():
		result["status"] = "empty"
		_last_export_result = result
		var empty_msg: String
		if query_active and _total_action_count() > 0:
			empty_msg = _t(
				"base.ui.pause.controls.export_no_match",
				"No matching controls to export."
			)
		else:
			empty_msg = _t(
				"base.ui.pause.controls.export_empty",
				"No controls to export."
			)
		_set_status(empty_msg)
		_announce(empty_msg, "export")
		return result
	var columns := export_columns()
	if not export_within_bounds(columns, rows):
		result["status"] = "too_large"
		_last_export_result = result
		var large_msg := _t(
			"base.ui.pause.controls.export_too_large",
			"Controls list too large to export."
		)
		_set_status(large_msg)
		_announce(large_msg, "export")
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
			"base.ui.pause.controls.export_failed",
			"Export failed: {reason}.",
			{"reason": fail_reason}
		)
		_set_status(failed_msg)
		_announce(failed_msg, "export")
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
	var msg: String
	if query_active:
		msg = _t(
			"base.ui.pause.controls.exported_filtered",
			"Exported {rows} of {total} controls to {file}.",
			{
				"rows": _fmt_int(rows.size()),
				"total": _fmt_int(_total_action_count()),
				"file": abs_path.get_file(),
			}
		)
	else:
		msg = _t(
			"base.ui.pause.controls.exported",
			"Exported {rows} controls to {file}.",
			{
				"rows": _fmt_int(rows.size()),
				"file": abs_path.get_file(),
			}
		)
	_set_status(msg)
	_announce(msg, "export")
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
	_status_text = text.strip_edges()
	_apply_status()


func _apply_status() -> void:
	if _copy_export_status == null:
		return
	_copy_export_status.visible = not _status_text.is_empty()
	_copy_export_status.text = _status_text
	_copy_export_status.accessibility_name = _bounded(_status_text)
	_copy_export_status.accessibility_description = _bounded(_status_text)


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


# --- filter -----------------------------------------------------------------

## Programmatic filter setter (smoke and tests). Uses the same rebuild and
## announcement path as typing into the field.
func set_filter_text(text: String, announce: bool = true) -> void:
	if _filter_edit == null:
		return
	_filter_text = text
	_sync_filter_field()
	if _open:
		_apply_filter_change(announce)


## Reset the filter field and restore the full list.
func clear_filter(announce: bool = true) -> void:
	if _filter_edit == null:
		return
	_filter_text = ""
	_sync_filter_field()
	if _open:
		_apply_filter_change(announce)


func is_filter_active() -> bool:
	return not _normalized_query().is_empty()


func filter_text() -> String:
	return _filter_text


func filter_node() -> LineEdit:
	return _filter_edit


func clear_button() -> Button:
	return _clear_button


func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func copy_requests() -> int:
	return _copy_requests


func export_requests() -> int:
	return _export_requests


func last_copied_text() -> String:
	return _last_copied_text


func last_copy_result() -> Dictionary:
	return _last_copy_result.duplicate(true)


func last_exported_text() -> String:
	return _last_exported_text


func last_export_path() -> String:
	return _last_export_path


func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


func status_text() -> String:
	return _status_text


func status_visible() -> bool:
	return _copy_export_status != null and _copy_export_status.visible


func total_action_count() -> int:
	return _total_action_count()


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


func copy_has_focus() -> bool:
	return _copy_button != null and is_instance_valid(_copy_button) \
		and _copy_button.has_focus()


func export_has_focus() -> bool:
	return _export_button != null and is_instance_valid(_export_button) \
		and _export_button.has_focus()


func root_has_focus() -> bool:
	return has_focus()


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func focused_target() -> String:
	return _current_focus_target()


# --- open/close ------------------------------------------------------------

func is_open() -> bool:
	return _open


## Show the reference. Called only from an already-open pause overlay; the
## tree pause state belongs to that overlay and is never touched here. Each
## open resets the filter to empty and focuses the filter field so typing
## filters immediately while scroll keys still work.
func open(p_i18n = null) -> bool:
	if _open:
		return false
	if p_i18n != null:
		_i18n = p_i18n
	_open = true
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_filter_text = ""
	if _filter_edit != null:
		_filter_updating = true
		_filter_edit.text = ""
		_filter_updating = false
	_last_announcement = ""
	_last_announcement_kind = ""
	_status_text = ""
	refresh()
	_scroll.scroll_vertical = 0
	focus_filter_field()
	_cancel_motion()
	_tween = UiMotion.fade_in(self, OPEN_SECONDS)
	_panel_tween = UiMotion.slide_in(_panel, Vector2(0.0, 10.0), OPEN_SECONDS)
	return true


## Hide the reference and tell the pause menu to restore its Controls row.
## Releases focus from whichever modal control owns it (root, filter, clear).
func close() -> bool:
	if not _open:
		return false
	_open = false
	_cancel_motion()
	visible = false
	modulate.a = 1.0
	var owner := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if owner != null and (owner == self or is_ancestor_of(owner)):
		owner.release_focus()
	else:
		release_focus()
	closed.emit()
	return true


func configure(p_i18n) -> void:
	if p_i18n == null:
		return
	_i18n = p_i18n
	if _open:
		refresh()


func focus_filter_field() -> void:
	if _filter_edit != null and is_instance_valid(_filter_edit):
		_filter_edit.grab_focus()


func _cancel_motion() -> void:
	if _tween != null:
		UiMotion.cancel(_tween, self, 1.0)
		_tween = null
	if _panel_tween != null:
		UiMotion.cancel(_panel_tween, _panel, 1.0)
		_panel_tween = null


# --- input -----------------------------------------------------------------

## Keyboard path for the pause overlay's dispatcher. Navigation keys and
## modal close are consumed; while the filter field owns focus, text-entry
## keys are returned unhandled so the LineEdit receives them and text_changed
## filters live. B closes when the field is not editing (and Esc always does).
func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if not _open:
		return false
	if ctrl and code == KEY_C:
		copy_reference()
		return true
	match code:
		KEY_ESCAPE:
			close()
			return true
		KEY_TAB:
			_cycle_focus(-1 if shift else 1)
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
			_scroll.scroll_vertical = scroll_limit()
			return true
	if filter_has_focus():
		return false
	if clear_has_focus():
		match code:
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
				if _clear_button != null and not _clear_button.disabled:
					clear_filter(true)
				return true
			KEY_B:
				close()
				return true
		return true
	if copy_has_focus():
		match code:
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
				copy_reference()
				return true
			KEY_B:
				close()
				return true
		return true
	if export_has_focus():
		match code:
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
				export_reference()
				return true
			KEY_B:
				close()
				return true
		return true
	if code == KEY_B:
		close()
		return true
	if code == KEY_ENTER or code == KEY_KP_ENTER or code == KEY_SPACE:
		_activate_focus()
		return true
	return true


func _focus_order() -> Array:
	var order: Array = []
	if _filter_edit != null:
		order.append("filter")
	if _clear_button != null and not _clear_button.disabled:
		order.append("clear")
	if _copy_button != null:
		order.append("copy")
	if _export_button != null:
		order.append("export")
	order.append("root")
	return order


func _current_focus_target() -> String:
	if filter_has_focus():
		return "filter"
	if clear_has_focus():
		return "clear"
	if copy_has_focus():
		return "copy"
	if export_has_focus():
		return "export"
	if has_focus():
		return "root"
	var owner := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if owner != null and (owner == self or is_ancestor_of(owner)):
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
			if _filter_edit != null and is_instance_valid(_filter_edit):
				_filter_edit.grab_focus()
		"clear":
			if _clear_button != null and is_instance_valid(_clear_button) \
					and not _clear_button.disabled:
				_clear_button.grab_focus()
			else:
				focus_filter_field()
		"copy":
			if _copy_button != null and is_instance_valid(_copy_button):
				_copy_button.grab_focus()
			else:
				focus_filter_field()
		"export":
			if _export_button != null and is_instance_valid(_export_button):
				_export_button.grab_focus()
			else:
				focus_filter_field()
		_:
			grab_focus()


func _activate_focus() -> bool:
	if clear_has_focus():
		if _clear_button != null and not _clear_button.disabled:
			clear_filter(true)
		return true
	if copy_has_focus():
		copy_reference()
		return true
	if export_has_focus():
		export_reference()
		return true
	if has_focus():
		focus_filter_field()
	return true


func handle_joy_button(button: int) -> bool:
	if not _open:
		return false
	match button:
		JOY_BUTTON_DPAD_UP:
			_scroll_by(-SCROLL_STEP)
		JOY_BUTTON_DPAD_DOWN:
			_scroll_by(SCROLL_STEP)
		JOY_BUTTON_DPAD_LEFT:
			_cycle_focus(-1)
		JOY_BUTTON_DPAD_RIGHT:
			_cycle_focus(1)
		JOY_BUTTON_A:
			_activate_focus()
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
		"ui_left":
			_cycle_focus(-1)
		"ui_right":
			_cycle_focus(1)
		"ui_accept":
			_activate_focus()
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
		"filter_label": _bounded(_filter_label.text) if _filter_label != null else "",
		"filter_text": _bounded(_filter_edit.text) if _filter_edit != null else "",
		"filter_placeholder": _bounded(_filter_edit.placeholder_text) if _filter_edit != null else "",
		"filter_name": _bounded(str(_filter_edit.accessibility_name)) if _filter_edit != null else "",
		"filter_desc": _bounded(str(_filter_edit.accessibility_description)) if _filter_edit != null else "",
		"filter_status": _bounded(_filter_status.text) if _filter_status != null else "",
		"empty": _bounded(_empty_label.text) if _empty_label != null else "",
		"clear": _bounded(_clear_button.accessibility_name) if _clear_button != null else "",
		"clear_desc": _bounded(str(_clear_button.accessibility_description)) if _clear_button != null else "",
		"copy": _bounded(str(_copy_button.accessibility_name)) if _copy_button != null else "",
		"copy_desc": _bounded(str(_copy_button.accessibility_description)) if _copy_button != null else "",
		"export": _bounded(str(_export_button.accessibility_name)) if _export_button != null else "",
		"export_desc": _bounded(str(_export_button.accessibility_description)) if _export_button != null else "",
		"status": _bounded(str(_copy_export_status.accessibility_name)) if _copy_export_status != null else "",
		"status_desc": _bounded(str(_copy_export_status.accessibility_description)) if _copy_export_status != null else "",
		"live": _bounded(str(_a11y.accessibility_name)) if _a11y != null else "",
		"live_desc": _bounded(str(_a11y.accessibility_description)) if _a11y != null else "",
		"live_kind": _last_announcement_kind,
		"groups": groups,
		"rows": rows,
	}
