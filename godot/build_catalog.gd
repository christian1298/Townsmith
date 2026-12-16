extends Control

## Mayor build catalog palette.
##
## Lists every starter blueprint from `core.starter_library(SEED)` with its
## localized name, category, age lock/availability, and cost, and marks the
## currently selected blueprint. The panel is presentation only: Enter/A
## emits `select_requested(id)` for an available row and the world performs
## the selection through the existing starter path. Locked rows refuse locally
## with a localized reason. The panel never writes a save or touches the
## bridge, and the world keeps the selection as session state.
##
## Interaction:
##   - Up/Down or the D-pad move the gold focus ring between rows, Home/End
##     jump to the ends, Tab/Shift+Tab cycle rows and Close, Enter/Space/A
##     selects an available row, and Esc/B closes without pausing the tree.
##   - Every focused row announces its bounded (<=120 char) a11y name through
##     a zero-alpha 1x1 polite live region. Open, select, locked refusal, and
##     close announce politely too.
##   - Reduced motion skips the short fade and reveals the panel immediately.

signal select_requested(id: String)
signal closed

const WorldI18n = preload("res://world_i18n.gd")
const ContentI18n = preload("res://content_i18n.gd")
const UiMotion = preload("res://ui_motion.gd")

const A11Y_LIVE_POLITE := 1
const A11Y_MAX := 120
const OPEN_SECONDS := 0.10
const PANEL_MIN_W := 780.0
const SCROLL_MIN_H := 360.0

const CATEGORY_ORDER: Array[String] = ["residential", "industry", "civic"]
const CATEGORY_KEYS := {
	"residential": "base.ui.building_detail.kind.residential",
	"industry": "base.ui.building_detail.kind.industry",
	"civic": "base.ui.building_detail.kind.civic",
}
const CATEGORY_FALLBACKS := {
	"residential": "Residential",
	"industry": "Industry",
	"civic": "Civic",
}
const AGE_FALLBACKS := {
	"wood": "Wood",
	"masonry": "Masonry",
	"industrial": "Industrial",
	"modern": "Modern",
	"information": "Information",
}

var _i18n
var _open := false
var _last_reveal_instant := true
var _state: Dictionary = {}
var _selected_id := ""
var _focused_kind := ""
var _focused_id := ""
var _suppress_focus_announce := false
var _select_requests := 0
var _locked_attempts := 0
var _status_text := ""
var _status_is_error := false
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0

var _row_order: Array[String] = []
var _rows_by_id: Dictionary = {}
var _row_widgets: Dictionary = {}
var _group_nodes: Array = []

var _content: Control
var _panel: PanelContainer
var _title: Label
var _subtitle: Label
var _scroll: ScrollContainer
var _rows_box: VBoxContainer
var _empty_label: Label
var _status: Label
var _hint: Label
var _close_button: Button
var _a11y: Label


func _ready() -> void:
	if _i18n == null:
		_i18n = WorldI18n.new()
	_build_ui()
	_apply_labels()


func configure(p_i18n = null) -> void:
	if p_i18n != null:
		_i18n = p_i18n
	if _panel == null:
		return
	if _open:
		refresh(_state)
	else:
		_apply_labels()


func dispose() -> void:
	if _content != null and is_instance_valid(_content):
		_content.visible = false
	_open = false


func is_open() -> bool:
	return _open


func last_reveal_instant() -> bool:
	return _last_reveal_instant


func live_region() -> Label:
	return _a11y


func panel_node() -> PanelContainer:
	return _panel


func close_button() -> Button:
	return _close_button


func title_text() -> String:
	return _title.text if _title != null else ""


func subtitle_text() -> String:
	return _subtitle.text if _subtitle != null else ""


func hint_text() -> String:
	return _hint.text if _hint != null else ""


func status_text() -> String:
	return _status_text


func empty_text() -> String:
	return _empty_label.text if _empty_label != null else ""


func empty_visible() -> bool:
	return _empty_label != null and _empty_label.visible


func rows_visible() -> bool:
	return _scroll != null and _scroll.visible


func row_count() -> int:
	return _row_order.size()


func row_ids() -> Array:
	return _row_order.duplicate()


func group_ids() -> Array:
	var ids: Array = []
	for entry in _group_nodes:
		ids.append(str((entry as Dictionary).get("id", "")))
	return ids


func group_labels() -> Array:
	var labels: Array = []
	for entry in _group_nodes:
		var heading = (entry as Dictionary).get("heading", null)
		if heading != null and is_instance_valid(heading):
			labels.append((heading as Label).text)
	return labels


func selected_id() -> String:
	return _selected_id


func focused_kind() -> String:
	return _focused_kind if _open else ""


func focused_id() -> String:
	return _focused_id if _open else ""


func focus_owner_path() -> String:
	if not is_inside_tree() or get_viewport() == null:
		return ""
	var owner := get_viewport().gui_get_focus_owner()
	return str(owner.get_path()) if owner != null else ""


func row_info(id: String) -> Dictionary:
	if not _rows_by_id.has(id):
		return {}
	return (_rows_by_id[id] as Dictionary).duplicate(true)


func row_text(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _row_text(_rows_by_id[id])


func row_cost_text(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _format_cost(float((_rows_by_id[id] as Dictionary).get("cost", 0.0)))


func row_selected(id: String) -> bool:
	return _rows_by_id.has(id) and id == _selected_id


func row_available(id: String) -> bool:
	if not _rows_by_id.has(id):
		return false
	return bool((_rows_by_id[id] as Dictionary).get("available", false))


func row_locked(id: String) -> bool:
	return _rows_by_id.has(id) and not row_available(id)


func select_requests() -> int:
	return _select_requests


func locked_attempts() -> int:
	return _locked_attempts


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func focus_ring_style_ok() -> bool:
	if _close_button == null or not _close_button.has_theme_stylebox_override("focus"):
		return false
	for id in _row_order:
		var button := _row_button(str(id))
		if button == null or not button.has_theme_stylebox_override("focus"):
			return false
	return true


func accessibility_snapshot() -> Dictionary:
	var groups: Array = []
	for entry in _group_nodes:
		var heading = (entry as Dictionary).get("heading", null)
		if heading == null or not is_instance_valid(heading):
			continue
		groups.append({
			"id": str((entry as Dictionary).get("id", "")),
			"name": _bounded((heading as Label).accessibility_name),
			"description": _bounded((heading as Label).accessibility_description),
		})
	var rows: Array = []
	for id in _row_order:
		var button := _row_button(id)
		var info: Dictionary = _rows_by_id.get(id, {})
		rows.append({
			"id": id,
			"name": _bounded(str(button.accessibility_name)) if button != null else "",
			"description": _bounded(str(button.accessibility_description)) if button != null else "",
			"available": bool(info.get("available", false)),
			"selected": id == _selected_id,
			"cost_text": _format_cost(float(info.get("cost", 0.0))),
		})
	return {
		"title": _bounded(_title.accessibility_name) if _title != null else "",
		"panel": _bounded(accessibility_name),
		"description": _bounded(accessibility_description),
		"subtitle": _bounded(_subtitle.text) if _subtitle != null else "",
		"hint": _bounded(_hint.accessibility_name) if _hint != null else "",
		"empty": _bounded(_empty_label.text) if _empty_label != null else "",
		"status": _bounded(_status_text),
		"live": _bounded(_a11y.accessibility_name) if _a11y != null else "",
		"close": _bounded(_close_button.accessibility_name) if _close_button != null else "",
		"groups": groups,
		"rows": rows,
	}


## Open the modal with a fresh catalog snapshot. A failed or empty catalog is a
## normal open state: it shows the localized reason and focuses Close.
func open(state: Dictionary = {}) -> bool:
	if _panel == null or _open:
		return false
	_open = true
	_content.visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_state = state.duplicate(true)
	_status_text = ""
	_status_is_error = false
	_focused_kind = ""
	_focused_id = ""
	_last_announcement = ""
	_last_announcement_kind = ""
	_rebuild_rows()
	_apply_labels()
	_initial_focus(false)
	_last_reveal_instant = UiMotion.duration(OPEN_SECONDS) <= 0.0
	if _last_reveal_instant:
		_panel.modulate.a = 1.0
	else:
		UiMotion.fade_in(_panel, OPEN_SECONDS)
	_announce_open()
	return true


func close() -> bool:
	if not _open:
		return false
	_open = false
	_content.visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if is_inside_tree() and get_viewport() != null:
		var owner := get_viewport().gui_get_focus_owner()
		if owner != null and is_ancestor_of(owner):
			owner.release_focus()
	_status_text = ""
	_status_is_error = false
	if _status != null:
		_status.text = ""
	_announce(_t("base.ui.build_catalog.closed", "Build catalog closed."), "close")
	closed.emit()
	return true


## Rebuild rows from a new state, preserving the focused row across locale or
## selection refreshes. Never announces over the selection/open line.
func refresh(state: Dictionary = {}) -> int:
	if _panel == null:
		return 0
	_state = state.duplicate(true)
	_rebuild_rows()
	_apply_labels()
	if _open:
		_restore_focus()
	return _row_order.size()


## World answer after an available row was activated through Enter/A/click.
func report_selected(id: String) -> void:
	var info: Dictionary = _rows_by_id.get(id, {})
	var name := _starter_name(id, str(info.get("name", id)))
	var msg := _t("base.ui.build_catalog.selected", "Selected: {name}", {"name": name})
	_set_status(msg, false)
	_announce(msg, "select")


func report_failure(code: String) -> void:
	var msg := _t(
		"base.ui.build_catalog.select_failed",
		"Selection failed: {code}",
		{"code": code}
	)
	_set_status(msg, true)
	_announce(msg, "error")


# --- input -----------------------------------------------------------------

func handle_key(code: int, shift: bool = false, _ctrl: bool = false) -> bool:
	if not _open:
		return false
	match code:
		KEY_ESCAPE, KEY_B:
			close()
			return true
		KEY_TAB:
			_cycle_focus(-1 if shift else 1)
			return true
		KEY_UP:
			_move_rows(-1)
			return true
		KEY_DOWN:
			_move_rows(1)
			return true
		KEY_HOME:
			_focus_edge(true)
			return true
		KEY_END:
			_focus_edge(false)
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			_activate_focused()
			return true
	return false


func handle_pad(action: String) -> bool:
	if not _open:
		return false
	match action:
		"ui_up":
			_move_rows(-1)
			return true
		"ui_down":
			_move_rows(1)
			return true
		"ui_accept":
			_activate_focused()
			return true
		"ui_cancel":
			close()
			return true
	return false


func handle_joy_button(button: int) -> bool:
	match button:
		JOY_BUTTON_DPAD_UP:
			return handle_pad("ui_up")
		JOY_BUTTON_DPAD_DOWN:
			return handle_pad("ui_down")
		JOY_BUTTON_A:
			return handle_pad("ui_accept")
		JOY_BUTTON_B:
			return handle_pad("ui_cancel")
	return false


func _move_rows(step: int) -> void:
	if _row_order.is_empty():
		_focus_close(true)
		return
	if _focused_kind == "close":
		var edge := _row_order[0] if step >= 0 else _row_order[_row_order.size() - 1]
		_focus_row(edge, true)
		return
	var index := _row_order.find(_focused_id)
	if index < 0:
		index = 0 if step >= 0 else _row_order.size() - 1
	var next := posmod(index + step, _row_order.size())
	_focus_row(_row_order[next], true)


func _cycle_focus(step: int) -> void:
	var ring: Array[String] = _row_order.duplicate()
	ring.append("__close__")
	var current := "__close__" if _focused_kind == "close" else _focused_id
	var index := ring.find(current)
	if index < 0:
		index = 0 if step >= 0 else ring.size() - 1
	else:
		index = posmod(index + step, ring.size())
	if str(ring[index]) == "__close__":
		_focus_close(true)
	else:
		_focus_row(str(ring[index]), true)


func _focus_edge(first: bool) -> void:
	if _row_order.is_empty():
		_focus_close(true)
		return
	if first:
		_focus_row(_row_order[0], true)
	else:
		_focus_row(_row_order[_row_order.size() - 1], true)


func _activate_focused() -> void:
	if _focused_kind == "close":
		close()
		return
	var id := _focused_id
	if id == "" and not _row_order.is_empty():
		id = _row_order[0]
	if id == "":
		close()
		return
	_activate_row(id)


func _activate_row(id: String) -> void:
	if not _rows_by_id.has(id):
		return
	var info: Dictionary = _rows_by_id[id]
	if not bool(info.get("available", false)):
		_locked_attempts += 1
		var age := _age_text(str(info.get("age", "")))
		var msg := _t(
			"base.ui.build_catalog.locked_message",
			"Locked: requires the {age} age.",
			{"age": age}
		)
		_set_status(msg, true)
		_announce(msg, "locked")
		return
	_select_requests += 1
	select_requested.emit(id)


func _on_row_pressed(id: String) -> void:
	if not _open:
		return
	_focus_row(id, false)
	_activate_row(id)


func _on_row_focus_entered(id: String) -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = "row"
	_focused_id = id
	var button := _row_button(id)
	if button != null:
		_announce(_bounded(str(button.accessibility_name)), "focus")


func _on_close_focus_entered() -> void:
	if _suppress_focus_announce or not _open:
		return
	_focused_kind = "close"
	_focused_id = ""
	if _close_button != null:
		_announce(_bounded(str(_close_button.accessibility_name)), "focus")


# --- focus ----------------------------------------------------------------

func _row_button(id: String) -> Button:
	if not _row_widgets.has(id):
		return null
	var widget: Dictionary = _row_widgets[id]
	var button = widget.get("button", null)
	if button != null and is_instance_valid(button):
		return button
	return null


func _focus_row(id: String, announce: bool = true) -> bool:
	if not _open:
		return false
	var button := _row_button(id)
	if button == null or not is_instance_valid(button) or button.disabled:
		return false
	if button.focus_mode == Control.FOCUS_NONE:
		return false
	_focused_kind = "row"
	_focused_id = id
	_suppress_focus_announce = true
	button.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(str(button.accessibility_name)), "focus")
	return true


func _focus_close(announce: bool = true) -> void:
	if not _open or _close_button == null or not is_instance_valid(_close_button):
		return
	_focused_kind = "close"
	_focused_id = ""
	_suppress_focus_announce = true
	_close_button.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(str(_close_button.accessibility_name)), "focus")


func _initial_focus(announce: bool) -> void:
	if _row_order.is_empty():
		_focus_close(announce)
		return
	if _row_order.has(_selected_id) and _focus_row(_selected_id, announce):
		return
	_focus_row(_row_order[0], announce)


func _restore_focus() -> void:
	if _focused_kind == "close" and _focused_id == "":
		_focus_close(false)
		return
	if _focused_kind == "row" and _row_order.has(_focused_id) and _focus_row(_focused_id, false):
		return
	_initial_focus(false)


# --- ui --------------------------------------------------------------------

func _build_ui() -> void:
	name = "BuildCatalog"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	visible = true

	_content = Control.new()
	_content.name = "Content"
	_content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_content.mouse_filter = Control.MOUSE_FILTER_STOP
	_content.focus_mode = Control.FOCUS_NONE
	_content.visible = false
	add_child(_content)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.0, 0.0, 0.0, 0.62)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_content.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.add_child(center)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.custom_minimum_size = Vector2(PANEL_MIN_W, 0.0)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.focus_mode = Control.FOCUS_NONE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.12, 0.97)
	style.border_color = Color(0.98, 0.78, 0.25, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(20)
	_panel.add_theme_stylebox_override("panel", style)
	center.add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 8)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", 24)
	_title.add_theme_color_override("font_color", Color(0.92, 0.95, 1.0))
	column.add_child(_title)

	_subtitle = Label.new()
	_subtitle.name = "Subtitle"
	_subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_subtitle.add_theme_font_size_override("font_size", 13)
	_subtitle.add_theme_color_override("font_color", Color(0.66, 0.72, 0.80))
	column.add_child(_subtitle)

	_scroll = ScrollContainer.new()
	_scroll.name = "RowsScroll"
	_scroll.custom_minimum_size = Vector2(0.0, SCROLL_MIN_H)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.focus_mode = Control.FOCUS_NONE
	column.add_child(_scroll)

	_rows_box = VBoxContainer.new()
	_rows_box.name = "Rows"
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_box.add_theme_constant_override("separation", 4)
	_scroll.add_child(_rows_box)

	_empty_label = Label.new()
	_empty_label.name = "Empty"
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.custom_minimum_size = Vector2(0.0, 72.0)
	_empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty_label.add_theme_font_size_override("font_size", 16)
	_empty_label.add_theme_color_override("font_color", Color(0.72, 0.78, 0.86))
	_empty_label.visible = false
	column.add_child(_empty_label)

	_status = Label.new()
	_status.name = "Status"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", Color(0.98, 0.86, 0.50))
	_status.custom_minimum_size = Vector2(0.0, 18.0)
	column.add_child(_status)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", 12)
	_hint.add_theme_color_override("font_color", Color(0.62, 0.68, 0.76))
	column.add_child(_hint)

	var actions := HBoxContainer.new()
	actions.name = "Actions"
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	actions.add_theme_constant_override("separation", 12)
	column.add_child(actions)

	_close_button = Button.new()
	_close_button.name = "Close"
	_close_button.custom_minimum_size = Vector2(140.0, 36.0)
	_close_button.focus_mode = Control.FOCUS_ALL
	_style_action_button(_close_button)
	_close_button.pressed.connect(close)
	_close_button.focus_entered.connect(_on_close_focus_entered)
	actions.add_child(_close_button)

	# Zero-alpha polite live region on the always-visible root, so the close
	# announcement still reaches a screen reader after the content hides.
	_a11y = Label.new()
	_a11y.name = "BuildCatalogA11y"
	_a11y.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_a11y.custom_minimum_size = Vector2(1.0, 1.0)
	_a11y.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_a11y.focus_mode = Control.FOCUS_NONE
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	add_child(_a11y)


func _style_action_button(button: Button) -> void:
	button.add_theme_font_size_override("font_size", 12)
	button.add_theme_color_override("font_color", Color(0.90, 0.93, 0.97))
	button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
	button.add_theme_color_override("font_pressed_color", Color(0.98, 0.86, 0.50))
	button.add_theme_color_override("font_focus_color", Color(1.0, 0.96, 0.82))
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.10, 0.13, 0.17, 0.92)
	normal.border_color = Color(0.30, 0.36, 0.44, 0.7)
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(4)
	normal.set_content_margin_all(5)
	button.add_theme_stylebox_override("normal", normal)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.14, 0.18, 0.23, 0.96)
	hover.border_color = Color(0.98, 0.78, 0.25, 0.85)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", hover)
	button.add_theme_stylebox_override("focus", _focus_style())


func _style_row_button(button: Button, selected: bool) -> void:
	button.add_theme_font_size_override("font_size", 13)
	button.add_theme_color_override(
		"font_color",
		Color(0.99, 0.90, 0.55) if selected else Color(0.90, 0.93, 0.97)
	)
	button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
	button.add_theme_color_override("font_pressed_color", Color(0.98, 0.86, 0.50))
	button.add_theme_color_override("font_focus_color", Color(1.0, 0.96, 0.82))
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.15, 0.13, 0.07, 0.96) if selected \
		else Color(0.10, 0.13, 0.17, 0.92)
	normal.border_color = Color(0.98, 0.78, 0.25, 0.85) if selected \
		else Color(0.28, 0.34, 0.42, 0.65)
	normal.set_border_width_all(2 if selected else 1)
	normal.set_corner_radius_all(5)
	normal.set_content_margin_all(6)
	button.add_theme_stylebox_override("normal", normal)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.18, 0.16, 0.09, 0.98) if selected \
		else Color(0.14, 0.18, 0.23, 0.96)
	hover.border_color = Color(0.98, 0.78, 0.25, 0.95)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", hover)
	var disabled := normal.duplicate() as StyleBoxFlat
	disabled.bg_color = Color(0.08, 0.10, 0.13, 0.70)
	disabled.border_color = Color(0.24, 0.28, 0.34, 0.5)
	button.add_theme_stylebox_override("disabled", disabled)
	button.add_theme_stylebox_override("focus", _focus_style())


func _focus_style() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = Color(0.16, 0.20, 0.24, 0.98)
	ring.border_color = Color(0.98, 0.78, 0.25, 0.95)
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	ring.set_content_margin_all(4)
	return ring


func _rebuild_rows() -> void:
	if _rows_box == null:
		return
	for child in _rows_box.get_children():
		_rows_box.remove_child(child)
		child.queue_free()
	_row_order.clear()
	_rows_by_id.clear()
	_row_widgets.clear()
	_group_nodes.clear()
	_selected_id = str(_state.get("selected_id", ""))
	var items = _state.get("items", [])
	if not (items is Array):
		items = []
	var by_category: Dictionary = {}
	for raw in items:
		if not (raw is Dictionary):
			continue
		var item: Dictionary = raw
		var id := str(item.get("id", ""))
		if id.is_empty():
			continue
		var category := str(item.get("category", ""))
		if not by_category.has(category):
			by_category[category] = []
		(by_category[category] as Array).append(item)
	var categories: Array[String] = []
	for category in CATEGORY_ORDER:
		if by_category.has(category):
			categories.append(category)
	var extra: Array = []
	for category in by_category.keys():
		var code := str(category)
		if not CATEGORY_ORDER.has(code):
			extra.append(code)
	extra.sort()
	for code in extra:
		categories.append(str(code))
	for category in categories:
		var group_items: Array = by_category[category]
		var heading := Label.new()
		heading.name = "Group_%s" % category
		heading.add_theme_font_size_override("font_size", 15)
		heading.add_theme_color_override("font_color", Color(0.98, 0.78, 0.25))
		_rows_box.add_child(heading)
		_group_nodes.append({
			"id": category,
			"heading": heading,
			"count": group_items.size(),
		})
		for raw in group_items:
			var item: Dictionary = raw
			var id := str(item.get("id", ""))
			var info := {
				"id": id,
				"name": str(item.get("name", id)),
				"category": str(item.get("category", "")),
				"age": str(item.get("age", "")),
				"available": bool(item.get("available", false)),
				"cost": float(item.get("material_cost", 0.0)),
			}
			var selected := id == _selected_id
			var button := Button.new()
			button.name = "Row_%s" % id.replace(":", "_")
			button.alignment = HORIZONTAL_ALIGNMENT_LEFT
			button.focus_mode = Control.FOCUS_ALL
			button.custom_minimum_size = Vector2(0.0, 34.0)
			button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			button.clip_text = false
			_style_row_button(button, selected)
			button.pressed.connect(_on_row_pressed.bind(id))
			button.focus_entered.connect(_on_row_focus_entered.bind(id))
			_rows_box.add_child(button)
			_row_order.append(id)
			_rows_by_id[id] = info
			_row_widgets[id] = {"button": button, "category": category}


func _apply_labels() -> void:
	if _title == null:
		return
	var description := _bounded(_t(
		"base.ui.build_catalog.a11y.description",
		"Starter blueprint list. Arrows move, Enter selects, Escape closes."
	))
	var title := _t("base.ui.build_catalog.title", "Build catalog")
	_title.text = title
	_title.accessibility_name = _bounded(title)
	_title.accessibility_description = description
	accessibility_name = _bounded(_t("base.ui.build_catalog.a11y.title", "Build catalog"))
	accessibility_description = description
	_panel.accessibility_name = accessibility_name
	_panel.accessibility_description = description
	_content.accessibility_name = accessibility_name
	_content.accessibility_description = description

	var ok := bool(_state.get("ok", false))
	var available_count := 0
	for id in _row_order:
		if bool((_rows_by_id[id] as Dictionary).get("available", false)):
			available_count += 1
	if ok and not _row_order.is_empty():
		var age_code := str(_state.get("age", ""))
		var age_text := _age_text(age_code) if age_code != "" else ""
		_subtitle.text = _t(
			"base.ui.build_catalog.subtitle",
			"Age {age} · {available} of {total} available",
			{
				"age": age_text,
				"available": _fmt_int(available_count),
				"total": _fmt_int(_row_order.size()),
			}
		)
	else:
		_subtitle.text = ""
	_subtitle.accessibility_name = _bounded(_subtitle.text)
	_subtitle.accessibility_description = _bounded(_subtitle.text)

	for entry in _group_nodes:
		var heading: Label = (entry as Dictionary).get("heading", null)
		if heading == null:
			continue
		var category := str((entry as Dictionary).get("id", ""))
		heading.text = _t(
			"base.ui.build_catalog.group_count",
			"{category} ({count})",
			{
				"category": _category_text(category),
				"count": _fmt_int(int((entry as Dictionary).get("count", 0))),
			}
		)
		heading.accessibility_name = _bounded(heading.text)
		heading.accessibility_description = _bounded(_t(
			"base.ui.build_catalog.a11y.group",
			"Blueprint category"
		))

	for id in _row_order:
		var info: Dictionary = _rows_by_id[id]
		var button := _row_button(id)
		if button == null:
			continue
		var text := _row_text(info)
		var selected := id == _selected_id
		var available := bool(info.get("available", false))
		var age_text := _age_text(str(info.get("age", "")))
		button.text = text
		button.accessibility_name = _bounded(text)
		if not available:
			button.accessibility_description = _bounded(_t(
				"base.ui.build_catalog.row_desc_locked",
				"Locked until the {age} age.",
				{"age": age_text}
			))
		elif selected:
			button.accessibility_description = _bounded(_t(
				"base.ui.build_catalog.row_desc_selected",
				"Currently selected for placement."
			))
		else:
			button.accessibility_description = _bounded(_t(
				"base.ui.build_catalog.row_desc_available",
				"Available. Press Enter or A to select."
			))

	var has_rows := not _row_order.is_empty()
	_scroll.visible = has_rows
	_empty_label.visible = not has_rows
	if not has_rows:
		if not ok:
			var code := str(_state.get("error_code", _state.get("error", "unknown")))
			if code.is_empty():
				code = "unknown"
			_empty_label.text = _t(
				"base.ui.build_catalog.error",
				"Catalog unavailable: {code}",
				{"code": code}
			)
		else:
			_empty_label.text = _t(
				"base.ui.build_catalog.empty",
				"No starter blueprints available."
			)
	else:
		_empty_label.text = ""
	_empty_label.accessibility_name = _bounded(_empty_label.text)
	_empty_label.accessibility_description = _bounded(_empty_label.text)

	var hint := _t(
		"base.ui.build_catalog.hint",
		"Up/Down move · Home/End jump · Enter/A select · Esc/B close"
	)
	_hint.text = hint
	_hint.accessibility_name = _bounded(hint)
	_hint.accessibility_description = _bounded(hint)

	var close_text := _t("base.ui.build_catalog.close", "Close")
	_close_button.text = close_text
	_close_button.accessibility_name = _bounded(close_text)
	_close_button.accessibility_description = _bounded(_t(
		"base.ui.build_catalog.close_desc",
		"Close the build catalog and return to the world."
	))

	_status.text = _status_text
	_status.visible = _status_text != ""
	_status.add_theme_color_override(
		"font_color",
		Color(1.0, 0.55, 0.42) if _status_is_error else Color(0.75, 1.0, 0.75)
	)
	_status.accessibility_name = _bounded(_status_text)
	_status.accessibility_description = _bounded(_status_text)

	if _a11y != null:
		_a11y.accessibility_live = A11Y_LIVE_POLITE
		_a11y.accessibility_description = _bounded(_t(
			"base.ui.build_catalog.a11y.live",
			"Build catalog announcements"
		))
		if _last_announcement.is_empty():
			_a11y.accessibility_name = _a11y.accessibility_description


func _row_text(info: Dictionary) -> String:
	var id := str(info.get("id", ""))
	var name := _starter_name(id, str(info.get("name", id)))
	if id == _selected_id:
		name = _t("base.ui.build_catalog.selected_prefix", "Selected · ") + name
	var category := _category_text(str(info.get("category", "")))
	var age := _age_text(str(info.get("age", "")))
	var available := bool(info.get("available", false))
	var status := _t("base.ui.build_catalog.status.available", "Available") \
		if available else _t(
			"base.ui.build_catalog.status.locked",
			"Locked (needs {age})",
			{"age": age}
		)
	return _t(
		"base.ui.build_catalog.row",
		"{name} · {category} · {age} · {status} · Cost {cost}",
		{
			"name": name,
			"category": category,
			"age": age,
			"status": status,
			"cost": _format_cost(float(info.get("cost", 0.0))),
		}
	)


func _starter_name(id: String, fallback: String) -> String:
	if not id.begins_with("base:"):
		return fallback
	var key := "base.content.starter.%s" % id.get_slice(":", 1)
	var localized := ContentI18n.display(key, _locale())
	return fallback if localized == key else localized


func _category_text(category: String) -> String:
	if CATEGORY_KEYS.has(category):
		return _t(
			str(CATEGORY_KEYS[category]),
			str(CATEGORY_FALLBACKS.get(category, category.capitalize()))
		)
	return category.capitalize() if not category.is_empty() else "—"


func _age_text(age: String) -> String:
	if age.is_empty():
		return "—"
	return _t(
		"base.ui.build_catalog.age.%s" % age,
		str(AGE_FALLBACKS.get(age, age.capitalize()))
	)


func _format_cost(value: float) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, 0))
	return str(roundi(value))


func _t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback.format(params)
	var value := str(_i18n.t(key, params))
	if value.begins_with("!") and value.ends_with("!"):
		return fallback.format(params)
	return value


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_MAX:
		return trimmed.substr(0, A11Y_MAX).strip_edges()
	return trimmed


func _locale() -> String:
	if _i18n != null and _i18n.has_method("locale"):
		return str(_i18n.locale())
	return WorldI18n.DEFAULT_LOCALE


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _set_status(text: String, is_error: bool = false) -> void:
	_status_text = text.strip_edges()
	_status_is_error = is_error
	if _status != null:
		_status.text = _status_text
		_status.visible = _status_text != ""
		_status.add_theme_color_override(
			"font_color",
			Color(1.0, 0.55, 0.42) if is_error else Color(0.75, 1.0, 0.75)
		)
		_status.accessibility_name = _bounded(_status_text)
		_status.accessibility_description = _bounded(_status_text)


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


func _announce_open() -> void:
	if _row_order.is_empty():
		_announce(_t(
			"base.ui.build_catalog.opened_empty",
			"Build catalog opened. {reason}",
			{"reason": _empty_label.text}
		), "open")
		return
	_announce(_t(
		"base.ui.build_catalog.opened",
		"Build catalog opened. {count} blueprints.",
		{"count": _fmt_int(_row_order.size())}
	), "open")
