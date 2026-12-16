extends Control

## Interactive research tree modal for the Mayor HUD (docs/61, docs/101).
##
## Lists every technology node from `research_state(seed)` grouped by age in
## stable age/cost/id order, with a localized name, cost, prerequisites,
## unlocks, and one explicit status: Completed, Available, Age locked,
## Prerequisites missing, or Not enough points. The panel is presentation
## only: opening, browsing, refreshing, and cancelling a confirmation never
## call the bridge or write a store. Only an explicit confirmation emits
## `unlock_requested(id)` for the world to call `research_unlock(seed, id)`
## and refresh from the bridge.
##
## Interaction:
##   - Ctrl+R or the focusable Research HUD button toggles the modal; pad
##     MISC3 opens/closes it too, and photo mode hides and blocks it.
##   - Up/Down or the D-pad move the gold focus ring between rows, Tab cycles
##     rows and Close, Home/End jump to the ends, Page Up/Page Down and the
##     wheel scroll with clamping at both ends, Enter/Space/A activates an
##     available row or the focused confirm button, and Esc/B closes the
##     confirmation first and then only this modal, returning focus.
##   - An available row opens an inline confirmation naming the node and its
##     exact point cost, with focus defaulting to Cancel.
##   - Completed, age-locked, prerequisite-missing, and unaffordable rows
##     refuse locally with a named reason and never emit an unlock request.
##   - Every focused row/control, confirmation, refusal, unlock, and close
##     announces through a zero-alpha 1x1 polite live region. Accessibility
##     names and descriptions are bounded to 120 characters.
##   - Reduced motion reveals the panel immediately with no tween.

signal unlock_requested(id: String)
signal closed

const WorldI18n = preload("res://world_i18n.gd")
const UiMotion = preload("res://ui_motion.gd")

const A11Y_LIVE_POLITE := 1
const A11Y_MAX := 120
const OPEN_SECONDS := 0.10
const PANEL_MIN_W := 860.0
const SCROLL_MIN_H := 360.0
const SCROLL_STEP := 48
const SCROLL_PAGE := 240
const DAY_SECONDS := 86_400.0

const AGE_ORDER: Array[String] = [
	"wood", "masonry", "industrial", "modern", "information",
]
const AGE_FALLBACKS := {
	"wood": "Wood",
	"masonry": "Masonry",
	"industrial": "Industrial",
	"modern": "Modern",
	"information": "Information",
}
const STATUS_KEYS := {
	"completed": ["base.ui.research.status.completed", "Completed"],
	"available": ["base.ui.research.status.available", "Available"],
	"age_locked": ["base.ui.research.status.age_locked", "Age locked"],
	"prerequisites_missing": [
		"base.ui.research.status.prerequisites_missing",
		"Prerequisites missing",
	],
	"not_enough_points": [
		"base.ui.research.status.not_enough_points",
		"Not enough points",
	],
}
const STATUS_COLORS := {
	"completed": Color(0.70, 0.95, 0.72),
	"available": Color(0.99, 0.90, 0.55),
	"age_locked": Color(0.64, 0.69, 0.76),
	"prerequisites_missing": Color(0.82, 0.74, 0.94),
	"not_enough_points": Color(0.95, 0.78, 0.55),
}
const NODE_FALLBACKS := {
	"construction.timber_frame": "Timber framing",
	"industry.farming": "Crop farming",
	"utilities.well": "Community wells",
	"construction.masonry": "Masonry construction",
	"utilities.aqueduct": "Aqueducts",
	"services.school": "Schools",
	"industry.factory": "Factories",
	"construction.concrete": "Reinforced concrete",
	"utilities.power": "Power grid",
	"services.hospital": "Hospitals",
	"construction.steel": "Steel frames",
	"utilities.solar": "Solar farms",
	"services.university": "Universities",
	"construction.composite": "Composite cores",
}
const UNLOCK_FALLBACKS := {
	"structure:timber_frame": "Timber frame",
	"building:farm": "Farm",
	"utility:water": "Water",
	"structure:load_bearing_stone": "Load-bearing stone",
	"structure:half_timber": "Half-timbering",
	"structure:load_bearing_brick": "Load-bearing brick",
	"utility:water:large": "Large water",
	"service:school": "School",
	"building:factory": "Factory",
	"structure:reinforced_concrete": "Reinforced concrete",
	"utility:power": "Power",
	"service:hospital": "Hospital",
	"structure:steel_frame": "Steel frame",
	"utility:solar": "Solar",
	"service:university": "University",
	"structure:composite_core": "Composite core",
}

var _i18n
var _open := false
var _last_reveal_instant := true
var _state: Dictionary = {}
var _row_order: Array[String] = []
var _rows_by_id: Dictionary = {}
var _row_widgets: Dictionary = {}
var _group_nodes: Array = []
var _row_signature_value := ""
var _focused_kind := ""
var _focused_id := ""
var _confirming_id := ""
var _confirm_focus := ""
var _suppress_focus_announce := false
var _unlock_requests := 0
var _confirm_opens := 0
var _refusal_attempts := 0
var _status_text := ""
var _status_is_error := false
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
var _last_requested_id := ""
var _last_result: Dictionary = {}
var _row_scroll_cache := {}

var _content: Control
var _panel: PanelContainer
var _title: Label
var _subtitle: Label
var _scroll: ScrollContainer
var _rows_box: VBoxContainer
var _empty_label: Label
var _confirm_box: VBoxContainer
var _confirm_label: Label
var _confirm_row: HBoxContainer
var _cancel_button: Button
var _confirm_button: Button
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
	_apply_labels()
	if _open:
		_refresh_a11y_descriptions()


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


func focused_kind() -> String:
	return _focused_kind if _open else ""


func focused_id() -> String:
	return _focused_id if _open else ""


func confirm_open() -> bool:
	return _open and _confirming_id != "" and _confirm_box != null \
		and _confirm_box.visible


func confirm_node_id() -> String:
	return _confirming_id if confirm_open() else ""


func confirm_focus() -> String:
	return _confirm_focus if confirm_open() else ""


func confirm_text() -> String:
	return _confirm_label.text if _confirm_label != null else ""


func cancel_button_text() -> String:
	return _cancel_button.text if _cancel_button != null else ""


func confirm_button_text() -> String:
	return _confirm_button.text if _confirm_button != null else ""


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


func row_name(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _node_name(_rows_by_id[id])


func row_cost_text(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _format_points(float((_rows_by_id[id] as Dictionary).get("cost", 0.0)))


func row_status(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _status_label(_status_code(_rows_by_id[id]))


func row_status_code(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _status_code(_rows_by_id[id])


func row_available(id: String) -> bool:
	if not _rows_by_id.has(id):
		return false
	return bool((_rows_by_id[id] as Dictionary).get("available", false))


func row_prerequisite_text(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _prerequisites_text(_rows_by_id[id])


func row_unlock_text(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	return _unlocks_text(_rows_by_id[id])


func unlock_requests() -> int:
	return _unlock_requests


func confirm_opens() -> int:
	return _confirm_opens


func refusal_attempts() -> int:
	return _refusal_attempts


func last_result() -> Dictionary:
	return _last_result.duplicate(true)


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func focus_ring_style_ok() -> bool:
	for button in [_close_button, _cancel_button, _confirm_button]:
		if button == null or not button.has_theme_stylebox_override("focus"):
			return false
	for id in _row_order:
		var row_button := _row_button(str(id))
		if row_button == null or not row_button.has_theme_stylebox_override("focus"):
			return false
	return true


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
		var button := _row_button(str(id))
		var info: Dictionary = _rows_by_id.get(str(id), {})
		rows.append({
			"id": str(id),
			"name": _bounded(str(button.accessibility_name)) if button != null else "",
			"description": _bounded(str(button.accessibility_description)) if button != null else "",
			"status": _bounded(_status_label(_status_code(info))),
			"status_code": _status_code(info),
			"available": bool(info.get("available", false)),
			"cost_text": _bounded(_format_points(float(info.get("cost", 0.0)))),
			"prerequisite_text": _bounded(_prerequisites_text(info)),
			"unlock_text": _bounded(_unlocks_text(info)),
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
		"confirm": {
			"open": confirm_open(),
			"text": _bounded(_confirm_label.text) if _confirm_label != null else "",
			"description": _bounded(_confirm_label.accessibility_description) \
				if _confirm_label != null else "",
			"cancel": _bounded(_cancel_button.accessibility_name) \
				if _cancel_button != null else "",
			"cancel_description": _bounded(_cancel_button.accessibility_description) \
				if _cancel_button != null else "",
			"confirm": _bounded(_confirm_button.accessibility_name) \
				if _confirm_button != null else "",
			"confirm_description": _bounded(_confirm_button.accessibility_description) \
				if _confirm_button != null else "",
		},
	}


## Open the modal with a fresh research snapshot. A failed or empty tree is a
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
	_confirming_id = ""
	_confirm_focus = ""
	_last_requested_id = ""
	_last_result = {}
	_last_announcement = ""
	_last_announcement_kind = ""
	_row_signature_value = _row_signature()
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
	_reset_confirm()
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
		_status.visible = false
	_announce(_t("base.ui.research.closed", "Research closed."), "close")
	closed.emit()
	return true


## Rebuild rows from a new state while preserving focus and an open
## confirmation when the node stays available. Never mutates the bridge.
func refresh(state: Dictionary = {}) -> int:
	if _panel == null:
		return 0
	_state = state.duplicate(true)
	var signature := _row_signature()
	if signature != _row_signature_value or _row_order.is_empty():
		_row_signature_value = signature
		_rebuild_rows()
	_apply_labels()
	if _open:
		if _confirming_id != "":
			if not _rows_by_id.has(_confirming_id) \
					or not bool((_rows_by_id[_confirming_id] as Dictionary).get("available", false)):
				_cancel_confirm(false)
			else:
				_apply_confirm()
				_focus_confirm(_confirm_focus if _confirm_focus != "" else "cancel", false)
		else:
			_restore_focus()
	return _row_order.size()


## World answer after a confirmation called `research_unlock(seed, id)`.
func report_unlock(result: Dictionary) -> void:
	_last_result = result.duplicate(true)
	var id := str(result.get("node", _last_requested_id))
	if id.is_empty():
		id = _last_requested_id
	var info: Dictionary = _rows_by_id.get(id, {})
	var name := _node_name(info) if not info.is_empty() else str(result.get("name", id))
	if bool(result.get("ok", false)):
		var cost := float(result.get("spent", info.get("cost", 0.0)))
		var msg := _t(
			"base.ui.research.unlocked",
			"Researched {name} · spent {cost} points.",
			{"name": name, "cost": _format_points(cost)}
		)
		_set_status(msg, false)
		_announce(msg, "unlock")
		return
	var code := str(result.get("error_code", result.get("error", "unknown")))
	var msg := _refusal_text(id, code)
	_set_status(msg, true)
	_announce(msg, "refused")


## Cancel an open confirmation without calling the bridge. Returns true only
## when a confirmation was open.
func cancel_confirm() -> bool:
	return _cancel_confirm(true)


func confirm_unlock() -> bool:
	return _confirm_unlock()


# --- input -----------------------------------------------------------------

func handle_key(code: int, shift: bool = false, _ctrl: bool = false) -> bool:
	if not _open:
		return false
	if _confirming_id != "":
		match code:
			KEY_ESCAPE, KEY_B:
				cancel_confirm()
				return true
			KEY_TAB:
				_move_confirm_focus(-1 if shift else 1)
				return true
			KEY_LEFT, KEY_UP:
				_move_confirm_focus(-1)
				return true
			KEY_RIGHT, KEY_DOWN:
				_move_confirm_focus(1)
				return true
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
				_activate_confirm()
				return true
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
		KEY_PAGEUP:
			_scroll_by(-SCROLL_PAGE)
			return true
		KEY_PAGEDOWN:
			_scroll_by(SCROLL_PAGE)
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
	if _confirming_id != "":
		match action:
			"ui_cancel":
				cancel_confirm()
				return true
			"ui_accept":
				_activate_confirm()
				return true
			"ui_left", "ui_up":
				_move_confirm_focus(-1)
				return true
			"ui_right", "ui_down":
				_move_confirm_focus(1)
				return true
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
		JOY_BUTTON_DPAD_LEFT:
			return handle_pad("ui_left")
		JOY_BUTTON_DPAD_RIGHT:
			return handle_pad("ui_right")
		JOY_BUTTON_A:
			return handle_pad("ui_accept")
		JOY_BUTTON_B:
			return handle_pad("ui_cancel")
	return false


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
	if _row_order.is_empty():
		_focus_close(true)
		return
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
		_refuse_row(id)
		return
	_open_confirm(id)


func _on_row_pressed(id: String) -> void:
	if not _open or _confirming_id != "":
		return
	_focus_row(id, false)
	_activate_row(id)


func _on_row_focus_entered(id: String) -> void:
	if _suppress_focus_announce or not _open or _confirming_id != "":
		return
	_focused_kind = "row"
	_focused_id = id
	var button := _row_button(id)
	if button != null:
		_announce(_bounded(str(button.accessibility_name)), "focus")


func _on_close_focus_entered() -> void:
	if _suppress_focus_announce or not _open or _confirming_id != "":
		return
	_focused_kind = "close"
	_focused_id = ""
	if _close_button != null:
		_announce(_bounded(str(_close_button.accessibility_name)), "focus")


func _on_cancel_focus_entered() -> void:
	if _suppress_focus_announce or not _open or _confirming_id == "":
		return
	_confirm_focus = "cancel"
	if _cancel_button != null:
		_announce(_bounded(str(_cancel_button.accessibility_name)), "focus")


func _on_confirm_button_focus_entered() -> void:
	if _suppress_focus_announce or not _open or _confirming_id == "":
		return
	_confirm_focus = "confirm"
	if _confirm_button != null:
		_announce(_bounded(str(_confirm_button.accessibility_name)), "focus")


func _open_confirm(id: String) -> void:
	if not _rows_by_id.has(id):
		return
	if not bool((_rows_by_id[id] as Dictionary).get("available", false)):
		_refuse_row(id)
		return
	_confirming_id = id
	_confirm_focus = "cancel"
	_confirm_opens += 1
	_confirm_box.visible = true
	_reset_confirm_text()
	_apply_labels()
	_focus_confirm("cancel", false)
	_announce(_bounded(_confirm_label.text), "confirm_open")


func _close_confirm_visual() -> void:
	_confirming_id = ""
	_confirm_focus = ""
	if _confirm_box != null:
		_confirm_box.visible = false
	_reset_confirm_text()


func _reset_confirm_text() -> void:
	if _confirm_label != null:
		_confirm_label.text = ""
		_confirm_label.accessibility_name = ""
		_confirm_label.accessibility_description = ""
	if _cancel_button != null:
		_cancel_button.accessibility_description = ""
	if _confirm_button != null:
		_confirm_button.accessibility_description = ""


func _cancel_confirm(announce: bool) -> bool:
	if _confirming_id == "":
		return false
	var id := _confirming_id
	var info: Dictionary = _rows_by_id.get(id, {})
	var name := _node_name(info) if not info.is_empty() else id
	_close_confirm_visual()
	if announce:
		var msg := _t(
			"base.ui.research.cancelled",
			"Unlock cancelled: {name}.",
			{"name": name}
		)
		_set_status(msg, false)
		_announce(msg, "cancel")
	if _open:
		if _rows_by_id.has(id) and _focus_row(id, false):
			pass
		else:
			_restore_focus()
	_apply_labels()
	return true


func _activate_confirm() -> void:
	if _confirming_id == "":
		return
	if _confirm_focus == "confirm":
		_confirm_unlock()
	else:
		_cancel_confirm(true)


func _move_confirm_focus(step: int) -> void:
	if _confirming_id == "":
		return
	var current := "cancel" if _confirm_focus != "confirm" else "confirm"
	var next := "confirm" if current == "cancel" else "cancel"
	# Two controls wrap in both directions; step only documents intent.
	if step == 0:
		return
	_focus_confirm(next, true)


func _confirm_unlock() -> bool:
	if _confirming_id == "":
		return false
	var id := _confirming_id
	var info: Dictionary = _rows_by_id.get(id, {})
	if info.is_empty():
		_close_confirm_visual()
		_apply_labels()
		return false
	if not bool(info.get("available", false)):
		_close_confirm_visual()
		_focus_row(id, false)
		_apply_labels()
		_refuse_row(id)
		return false
	_last_requested_id = id
	_close_confirm_visual()
	_focus_row(id, false)
	_apply_labels()
	_unlock_requests += 1
	unlock_requested.emit(id)
	return true


func _refuse_row(id: String) -> void:
	var info: Dictionary = _rows_by_id.get(id, {})
	if info.is_empty():
		return
	_refusal_attempts += 1
	var code := _status_code(info)
	var msg := _refusal_text(id, code)
	_set_status(msg, true)
	_announce(msg, "refused")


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
	if not _open or _confirming_id != "":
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
	if _scroll != null:
		_scroll.ensure_control_visible(button)
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(str(button.accessibility_name)), "focus")
	return true


func _focus_close(announce: bool = true) -> void:
	if not _open or _confirming_id != "" or _close_button == null \
			or not is_instance_valid(_close_button):
		return
	_focused_kind = "close"
	_focused_id = ""
	_suppress_focus_announce = true
	_close_button.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(str(_close_button.accessibility_name)), "focus")


func _focus_confirm(which: String, announce: bool) -> void:
	if not _open or _confirming_id == "":
		return
	var target := _cancel_button if which != "confirm" else _confirm_button
	if target == null or not is_instance_valid(target):
		return
	_confirm_focus = "cancel" if which != "confirm" else "confirm"
	_suppress_focus_announce = true
	target.grab_focus()
	_suppress_focus_announce = false
	if announce:
		_announce(_bounded(str(target.accessibility_name)), "focus")


func _initial_focus(announce: bool) -> void:
	if _row_order.is_empty():
		_focus_close(announce)
		return
	_focus_row(_row_order[0], announce)


func _restore_focus() -> void:
	if _confirming_id != "":
		return
	if _row_order.is_empty():
		_focus_close(false)
		return
	if _focused_kind == "close":
		_focus_close(false)
		return
	if _focused_kind == "row" and _focused_id != "" \
			and _row_order.has(_focused_id) and _focus_row(_focused_id, false):
		return
	_initial_focus(false)


# --- ui --------------------------------------------------------------------

func _build_ui() -> void:
	name = "ResearchPanel"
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
	_scroll.follow_focus = true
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

	_confirm_box = VBoxContainer.new()
	_confirm_box.name = "ConfirmBox"
	_confirm_box.add_theme_constant_override("separation", 6)
	_confirm_box.visible = false
	column.add_child(_confirm_box)

	_confirm_label = Label.new()
	_confirm_label.name = "ConfirmLabel"
	_confirm_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_confirm_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm_label.add_theme_font_size_override("font_size", 15)
	_confirm_label.add_theme_color_override("font_color", Color(0.99, 0.88, 0.55))
	_confirm_box.add_child(_confirm_label)

	_confirm_row = HBoxContainer.new()
	_confirm_row.name = "ConfirmButtons"
	_confirm_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_confirm_row.add_theme_constant_override("separation", 12)
	_confirm_box.add_child(_confirm_row)

	_cancel_button = Button.new()
	_cancel_button.name = "Cancel"
	_cancel_button.focus_mode = Control.FOCUS_ALL
	_cancel_button.custom_minimum_size = Vector2(140.0, 36.0)
	_style_action_button(_cancel_button)
	_cancel_button.pressed.connect(_on_cancel_pressed)
	_cancel_button.focus_entered.connect(_on_cancel_focus_entered)
	_confirm_row.add_child(_cancel_button)

	_confirm_button = Button.new()
	_confirm_button.name = "Confirm"
	_confirm_button.focus_mode = Control.FOCUS_ALL
	_confirm_button.custom_minimum_size = Vector2(180.0, 36.0)
	_style_action_button(_confirm_button)
	_confirm_button.pressed.connect(_on_confirm_pressed)
	_confirm_button.focus_entered.connect(_on_confirm_button_focus_entered)
	_confirm_row.add_child(_confirm_button)

	_status = Label.new()
	_status.name = "Status"
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", Color(0.98, 0.86, 0.50))
	_status.custom_minimum_size = Vector2(0.0, 18.0)
	_status.visible = false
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

	# Zero-alpha polite live region on the always-visible root, so a close
	# announcement still reaches a screen reader after the content hides.
	_a11y = Label.new()
	_a11y.name = "ResearchA11y"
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


func _style_row_button(button: Button, status_code: String) -> void:
	button.add_theme_font_size_override("font_size", 13)
	button.add_theme_color_override(
		"font_color",
		STATUS_COLORS.get(status_code, Color(0.90, 0.93, 0.97))
	)
	button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
	button.add_theme_color_override("font_pressed_color", Color(0.98, 0.86, 0.50))
	button.add_theme_color_override("font_focus_color", Color(1.0, 0.96, 0.82))
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.10, 0.13, 0.17, 0.92)
	normal.border_color = Color(0.28, 0.34, 0.42, 0.65)
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(5)
	normal.set_content_margin_all(6)
	button.add_theme_stylebox_override("normal", normal)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.14, 0.18, 0.23, 0.96)
	hover.border_color = Color(0.98, 0.78, 0.25, 0.95)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", hover)
	button.add_theme_stylebox_override("focus", _focus_style())


func _focus_style() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = Color(0.16, 0.20, 0.24, 0.98)
	ring.border_color = Color(0.98, 0.78, 0.25, 0.95)
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	ring.set_content_margin_all(4)
	return ring


func _reset_confirm() -> void:
	_confirming_id = ""
	_confirm_focus = ""
	if _confirm_box != null:
		_confirm_box.visible = false
	_reset_confirm_text()


func _on_cancel_pressed() -> void:
	if not _open or _confirming_id == "":
		return
	_cancel_confirm(true)


func _on_confirm_pressed() -> void:
	if not _open or _confirming_id == "":
		return
	_confirm_unlock()


func _row_signature() -> String:
	var parts := PackedStringArray()
	parts.append(str(_state.get("ok", false)))
	parts.append(str(_state.get("error_code", _state.get("error", ""))))
	parts.append(str(_state.get("age", "")))
	parts.append(str(_state.get("node_count", 0)))
	var nodes = _state.get("nodes", [])
	if not (nodes is Array):
		nodes = []
	for raw in nodes:
		if not (raw is Dictionary):
			continue
		var item: Dictionary = raw
		parts.append("%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s" % [
			str(item.get("id", "")),
			str(item.get("name", "")),
			str(item.get("age", "")),
			str(item.get("cost", "")),
			str(item.get("unlocked", false)),
			str(item.get("age_locked", false)),
			str(item.get("prerequisites_met", false)),
			str(item.get("affordable", false)),
			str(item.get("available", false)),
			str(item.get("prerequisites", [])),
			str(item.get("unlocks", [])),
			str(item.get("note", "")),
		])
	return "|".join(parts)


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
	_row_scroll_cache.clear()
	var nodes = _state.get("nodes", [])
	if not (nodes is Array):
		nodes = []
	var grouped: Dictionary = {}
	for raw in nodes:
		if not (raw is Dictionary):
			continue
		var item: Dictionary = raw
		var id := str(item.get("id", ""))
		if id.is_empty() or _rows_by_id.has(id):
			continue
		var prerequisites: Array = []
		if item.get("prerequisites", []) is Array:
			prerequisites = (item.get("prerequisites", []) as Array).duplicate()
		var unlocks: Array = []
		if item.get("unlocks", []) is Array:
			unlocks = (item.get("unlocks", []) as Array).duplicate()
		var info := {
			"id": id,
			"name": str(item.get("name", id)),
			"age": str(item.get("age", "")),
			"cost": float(item.get("cost", 0.0)),
			"prerequisites": prerequisites,
			"unlocks": unlocks,
			"unlocked": bool(item.get("unlocked", false)),
			"age_locked": bool(item.get("age_locked", false)),
			"prerequisites_met": bool(item.get("prerequisites_met", true)),
			"affordable": bool(item.get("affordable", false)),
			"available": bool(item.get("available", false)),
		}
		_rows_by_id[id] = info
		var age := str(item.get("age", ""))
		if not grouped.has(age):
			grouped[age] = []
		(grouped[age] as Array).append(id)
	var ages: Array[String] = []
	for age in AGE_ORDER:
		if grouped.has(age):
			ages.append(age)
		else:
			grouped.erase(age)
	var extras: Array = []
	for age in grouped.keys():
		if not AGE_ORDER.has(str(age)):
			extras.append(str(age))
	extras.sort()
	for age in extras:
		ages.append(str(age))
	for age in ages:
		var ages_items: Array = grouped.get(age, [])
		var heading := Label.new()
		heading.name = "Group_%s" % age
		heading.add_theme_font_size_override("font_size", 15)
		heading.add_theme_color_override("font_color", Color(0.98, 0.78, 0.25))
		_rows_box.add_child(heading)
		_group_nodes.append({
			"id": age,
			"heading": heading,
			"count": ages_items.size(),
		})
		for raw_id in ages_items:
			var id := str(raw_id)
			var info: Dictionary = _rows_by_id[id]
			var code := _status_code(info)
			var button := Button.new()
			button.name = "Row_%s" % id.replace(".", "_")
			button.alignment = HORIZONTAL_ALIGNMENT_LEFT
			button.focus_mode = Control.FOCUS_ALL
			button.custom_minimum_size = Vector2(0.0, 34.0)
			button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			button.clip_text = false
			_style_row_button(button, code)
			button.pressed.connect(_on_row_pressed.bind(id))
			button.focus_entered.connect(_on_row_focus_entered.bind(id))
			_rows_box.add_child(button)
			_row_order.append(id)
			_row_widgets[id] = {"button": button, "age": info.get("age", "")}


func _apply_labels() -> void:
	if _title == null:
		return
	var description := _bounded(_t(
		"base.ui.research.a11y.description",
		"Research tree list. Arrows move, Enter opens confirmation, Escape closes."
	))
	var title := _t("base.ui.research.title", "Research")
	_title.text = _bounded(title)
	_title.accessibility_name = _bounded(title)
	_title.accessibility_description = description
	accessibility_name = _bounded(_t("base.ui.research.a11y.title", "Research tree"))
	accessibility_description = description
	_panel.accessibility_name = accessibility_name
	_panel.accessibility_description = description
	_content.accessibility_name = accessibility_name
	_content.accessibility_description = description

	var ok := bool(_state.get("ok", false))
	var has_rows := not _row_order.is_empty()
	if ok and has_rows:
		var points := _fmt_int(roundi(float(_state.get("points", 0.0))))
		var rate := _fmt_float(float(_state.get("rate_per_day", 0.0)), 1)
		var completed := _fmt_int(int(_state.get("completed_count", 0)))
		var total := _fmt_int(int(_state.get("node_count", _row_order.size())))
		var age := _age_text(str(_state.get("age", "")))
		_subtitle.text = _bounded(_t(
			"base.ui.research.subtitle",
			"{points} pts · +{rate}/day · {completed} of {total} completed · Age {age}",
			{
				"points": points,
				"rate": rate,
				"completed": completed,
				"total": total,
				"age": age,
			}
		))
	else:
		_subtitle.text = ""
	_subtitle.accessibility_name = _bounded(_subtitle.text)
	_subtitle.accessibility_description = _bounded(_subtitle.text)

	for entry in _group_nodes:
		var heading: Label = (entry as Dictionary).get("heading", null)
		if heading == null:
			continue
		var age_id := str((entry as Dictionary).get("id", ""))
		heading.text = _bounded(_t(
			"base.ui.research.group_count",
			"{age} ({count})",
			{
				"age": _age_text(age_id),
				"count": _fmt_int(int((entry as Dictionary).get("count", 0))),
			}
		))
		heading.accessibility_name = _bounded(heading.text)
		heading.accessibility_description = _bounded(_t(
			"base.ui.research.a11y.group",
			"Technology age"
		))

	for id in _row_order:
		var info: Dictionary = _rows_by_id[id]
		var button := _row_button(id)
		if button == null:
			continue
		var text := _row_text(info)
		var code := _status_code(info)
		var age_text := _age_text(str(info.get("age", "")))
		button.text = text
		button.accessibility_name = _bounded(text)
		match code:
			"available":
				button.accessibility_description = _bounded(_t(
					"base.ui.research.row_desc_available",
					"Available. Press Enter or A to unlock."
				))
			"completed":
				button.accessibility_description = _bounded(_t(
					"base.ui.research.row_desc_completed",
					"Already completed."
				))
			"age_locked":
				button.accessibility_description = _bounded(_t(
					"base.ui.research.row_desc_age_locked",
					"Locked until the {age} age.",
					{"age": age_text}
				))
			"prerequisites_missing":
				button.accessibility_description = _bounded(_t(
					"base.ui.research.row_desc_prereq",
					"Complete the prerequisites first."
				))
			"not_enough_points":
				button.accessibility_description = _bounded(_t(
					"base.ui.research.row_desc_points",
					"Not enough research points."
				))
			_:
				button.accessibility_description = _bounded(_status_label(code))

	_scroll.visible = has_rows
	_empty_label.visible = not has_rows
	if not has_rows:
		if not ok:
			var code := str(_state.get("error_code", _state.get("error", "unknown")))
			if code.is_empty():
				code = "unknown"
			_empty_label.text = _bounded(_t(
				"base.ui.research.error",
				"Research unavailable: {code}",
				{"code": code}
			))
		else:
			_empty_label.text = _bounded(_t(
				"base.ui.research.empty",
				"No technologies in the research tree."
			))
	else:
		_empty_label.text = ""
	_empty_label.accessibility_name = _bounded(_empty_label.text)
	_empty_label.accessibility_description = _bounded(_empty_label.text)

	if _confirming_id != "":
		_apply_confirm()
	elif _confirm_box != null:
		_confirm_box.visible = false

	var hint_key := "base.ui.research.hint_confirm" if _confirming_id != "" \
		else "base.ui.research.hint"
	var hint_fallback := (
		"Left/Right choose · Enter/A confirm · Esc/B cancel"
		if _confirming_id != "" else
		"Up/Down move · Enter/A select · Esc/B close"
	)
	var hint := _t(hint_key, hint_fallback)
	_hint.text = _bounded(hint)
	_hint.accessibility_name = _bounded(hint)
	_hint.accessibility_description = _bounded(hint)

	var close_text := _t("base.ui.research.close", "Close")
	_close_button.text = _bounded(close_text)
	_close_button.accessibility_name = _bounded(close_text)
	_close_button.accessibility_description = _bounded(_t(
		"base.ui.research.close_desc",
		"Close the research tree and return to the world."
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
			"base.ui.research.a11y.live",
			"Research announcements"
		))
		if _last_announcement.is_empty():
			_a11y.accessibility_name = _a11y.accessibility_description


func _refresh_a11y_descriptions() -> void:
	if _panel == null:
		return
	var description := _bounded(_t(
		"base.ui.research.a11y.description",
		"Research tree list. Arrows move, Enter opens confirmation, Escape closes."
	))
	_panel.accessibility_description = description
	_content.accessibility_description = description
	_title.accessibility_description = description
	if _a11y != null:
		_a11y.accessibility_description = _bounded(_t(
			"base.ui.research.a11y.live",
			"Research announcements"
		))
	if _confirming_id != "":
		_apply_confirm()


func _apply_confirm() -> void:
	if _confirm_box == null or _confirm_label == null:
		return
	if _confirming_id == "" or not _rows_by_id.has(_confirming_id):
		_confirm_box.visible = false
		return
	var info: Dictionary = _rows_by_id[_confirming_id]
	var name := _node_name(info)
	var cost_text := _format_points(float(info.get("cost", 0.0)))
	_confirm_box.visible = true
	var text := _bounded(_t(
		"base.ui.research.confirm",
		"Unlock {name} for {cost} points?",
		{"name": name, "cost": cost_text}
	))
	_confirm_label.text = text
	_confirm_label.accessibility_name = _bounded(text)
	_confirm_label.accessibility_description = _bounded(_t(
		"base.ui.research.confirm_a11y_desc",
		"Confirmation names the technology and exact research point cost. Cancel is focused first.",
		{"name": name, "cost": cost_text}
	))
	var cancel_text := _bounded(_t("base.ui.research.cancel_button", "Cancel"))
	_cancel_button.text = cancel_text
	_cancel_button.accessibility_name = _bounded(cancel_text)
	_cancel_button.accessibility_description = _bounded(_t(
		"base.ui.research.cancel_desc",
		"Cancel without spending points."
	))
	var confirm_text := _bounded(_t("base.ui.research.confirm_button", "Confirm unlock"))
	_confirm_button.text = confirm_text
	_confirm_button.accessibility_name = _bounded(_t(
		"base.ui.research.confirm_button_a11y",
		"Confirm unlock {name} for {cost} points",
		{"name": name, "cost": cost_text}
	))
	_confirm_button.accessibility_description = _bounded(_t(
		"base.ui.research.confirm_button_desc",
		"Confirm spending {cost} points on {name}.",
		{"name": name, "cost": cost_text}
	))


func _row_text(info: Dictionary) -> String:
	var name := _node_name(info)
	var age := _age_text(str(info.get("age", "")))
	var cost := _format_points(float(info.get("cost", 0.0)))
	var status := _status_label(_status_code(info))
	var prereqs := _prerequisites_text(info)
	var unlocks := _unlocks_text(info)
	return _t(
		"base.ui.research.row",
		"{name} · {age} · {cost} pts · {status} · Prerequisites: {prereqs} · Unlocks: {unlocks}",
		{
			"name": name,
			"age": age,
			"cost": cost,
			"status": status,
			"prereqs": prereqs,
			"unlocks": unlocks,
		}
	)


func _status_code(info: Dictionary) -> String:
	if bool(info.get("unlocked", false)):
		return "completed"
	if bool(info.get("age_locked", false)):
		return "age_locked"
	if not bool(info.get("prerequisites_met", true)):
		return "prerequisites_missing"
	if not bool(info.get("affordable", true)):
		return "not_enough_points"
	return "available"


func _status_label(code: String) -> String:
	var spec: Array = STATUS_KEYS.get(code, [])
	if spec.size() == 2:
		return _t(str(spec[0]), str(spec[1]))
	return code


func _node_name(info: Dictionary) -> String:
	var id := str(info.get("id", ""))
	var fallback := str(info.get("name", NODE_FALLBACKS.get(id, id)))
	return _t("base.ui.research.node.%s" % id, fallback)


func _node_name_for_id(id: String) -> String:
	if _rows_by_id.has(id):
		return _node_name(_rows_by_id[id])
	return _t(
		"base.ui.research.node.%s" % id,
		str(NODE_FALLBACKS.get(id, id))
	)


func _unlock_text(id: String) -> String:
	var key := "base.ui.research.unlock.%s" % id.replace(":", "_")
	return _t(key, str(UNLOCK_FALLBACKS.get(id, id)))


func _prerequisites_text(info: Dictionary) -> String:
	var prerequisites = info.get("prerequisites", [])
	if not (prerequisites is Array) or (prerequisites as Array).is_empty():
		return _t("base.ui.research.prereq_none", "None")
	var names: Array[String] = []
	for raw in prerequisites:
		names.append(_node_name_for_id(str(raw)))
	return _bounded(", ".join(names))


func _unlocks_text(info: Dictionary) -> String:
	var unlocks = info.get("unlocks", [])
	if not (unlocks is Array) or (unlocks as Array).is_empty():
		return _t("base.ui.research.prereq_none", "None")
	var names: Array[String] = []
	for raw in unlocks:
		names.append(_unlock_text(str(raw)))
	return _bounded(", ".join(names))


func _missing_prereqs_text(id: String) -> String:
	if not _rows_by_id.has(id):
		return ""
	var info: Dictionary = _rows_by_id[id]
	var prerequisites = info.get("prerequisites", [])
	if not (prerequisites is Array):
		return ""
	var names: Array[String] = []
	for raw in prerequisites:
		var prereq_id := str(raw)
		if _rows_by_id.has(prereq_id) and bool((_rows_by_id[prereq_id] as Dictionary).get("unlocked", false)):
			continue
		names.append(_node_name_for_id(prereq_id))
	if names.is_empty():
		return _prerequisites_text(info)
	return _bounded(", ".join(names))


func _refusal_text(id: String, code: String) -> String:
	var info: Dictionary = _rows_by_id.get(id, {})
	var name := _node_name(info) if not info.is_empty() else id
	match code:
		"completed", "already_unlocked":
			return _t(
				"base.ui.research.refused.completed",
				"Already completed: {name}.",
				{"name": name}
			)
		"age_locked":
			var age := _age_text(str(info.get("age", "")))
			return _t(
				"base.ui.research.refused.age_locked",
				"Age locked: {name} requires the {age} age.",
				{"name": name, "age": age}
			)
		"prerequisites_missing", "prerequisite_missing":
			var missing := _missing_prereqs_text(id)
			if missing.is_empty():
				missing = _prerequisites_text(info)
			missing = _bounded(missing)
			return _t(
				"base.ui.research.refused.prerequisites_missing",
				"Prerequisites missing for {name}: {missing}.",
				{"name": name, "missing": missing}
			)
		"not_enough_points", "insufficient_research":
			var cost := _format_points(float(info.get("cost", 0.0)))
			var points := _fmt_int(roundi(float(_state.get("points", 0.0))))
			return _t(
				"base.ui.research.refused.not_enough_points",
				"Not enough points for {name}: {cost} needed, {points} available.",
				{"name": name, "cost": cost, "points": points}
			)
		_:
			return _t(
				"base.ui.research.refused.unknown",
				"Unlock failed for {name}: {code}.",
				{"name": name, "code": code}
			)


func _apply_labels_status_only() -> void:
	_status.text = _status_text
	_status.visible = _status_text != ""
	_status.add_theme_color_override(
		"font_color",
		Color(1.0, 0.55, 0.42) if _status_is_error else Color(0.75, 1.0, 0.75)
	)
	_status.accessibility_name = _bounded(_status_text)
	_status.accessibility_description = _bounded(_status_text)


func _set_status(text: String, is_error: bool = false) -> void:
	_status_text = _bounded(text)
	_status_is_error = is_error
	_apply_labels_status_only()


func _announce(text: String, kind: String) -> void:
	var message := _bounded(text)
	if message.is_empty():
		return
	if _a11y != null:
		_a11y.accessibility_live = A11Y_LIVE_POLITE
		_a11y.text = message
		_a11y.accessibility_name = message
		_a11y.accessibility_description = _bounded(_t(
			"base.ui.research.a11y.live",
			"Research announcements"
		))
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


func _announce_open() -> void:
	if _row_order.is_empty():
		_announce(_t(
			"base.ui.research.opened_empty",
			"Research opened. {reason}",
			{"reason": _empty_label.text}
		), "open")
		return
	_announce(_t(
		"base.ui.research.opened",
		"Research opened. {points} points, {completed} of {total} completed.",
		{
			"points": _fmt_int(roundi(float(_state.get("points", 0.0)))),
			"completed": _fmt_int(int(_state.get("completed_count", 0))),
			"total": _fmt_int(int(_state.get("node_count", _row_order.size()))),
		}
	), "open")


func _scroll_by(amount: int) -> void:
	if _scroll == null:
		return
	_scroll.scroll_vertical = clampi(
		_scroll.scroll_vertical + amount, 0, scroll_limit()
	)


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


func _age_text(age: String) -> String:
	if age.is_empty():
		return "—"
	return _t(
		"base.ui.research.age.%s" % age,
		str(AGE_FALLBACKS.get(age, age.capitalize()))
	)


func _format_points(value: float) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, 0))
	return str(roundi(value))


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _fmt_float(value: float, decimals: int) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, decimals))
	return str(snappedf(value, 0.1))
