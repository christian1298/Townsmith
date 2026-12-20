extends Control

## Focusable in-game editor for committed bus line names, service settings, and
## optional operating hours (docs/02 transit lines, docs/56, docs/101 follow-up).
##
## The host opens the modal from the **Edit lines** HUD button or `Ctrl+L`, and
## connects `apply_requested` to the bridge's `transit_update_line`,
## `delete_requested` to `transit_remove_line`, and `duplicate_requested` to
## the world's authoritative `transit_add_line` duplicate path. This panel
## never touches a store, treasury, save, or simulation tick: it stages the
## four fields, validates local numeric parsing and no-op edits, asks for
## Cancel-first confirmation before emitting a delete or duplicate request,
## derives a deterministic unique copy name, and announces refusals with a
## polite live region. A successful bridge update closes the modal and returns
## focus to the control that opened it; a deletion or duplication refreshes
## the open list and selects the affected row.
##
## Interaction:
##   - Up/Down/Tab or the D-pad move across line rows, fields, Apply,
##     Duplicate, Delete, Cancel, and the confirmation buttons.
##   - Enter/A on a line row selects it; on a numeric field Left/Right step
##     headway (+60 s), capacity (+5), and fare (+0.5); on Apply/Duplicate/
##     Delete/Cancel or the confirmation buttons activates. Left/Right also
##     move between confirmation buttons.
##   - Typed LineEdit values are sent as-is (trimmed for the name) to the
##     bridge so its stable bounds/error codes drive refusal feedback. The
##     optional operating-hours fields accept whole minutes of day; leaving
##     both blank means full-day service.
##   - Esc/B cancels the confirmation first (restoring focus to Delete), then
##     closes the editor without writing. There is no Tween: Reduced motion and
##     photo mode are inherently safe.

signal apply_requested(payload: Dictionary)
signal delete_requested(payload: Dictionary)
signal duplicate_requested(payload: Dictionary)
signal closed

const A11Y_LIVE_POLITE := 1
const A11Y_MAX_CHARS := 92
const MAX_VISIBLE_LINES := 64
const MAX_NAME_CHARS := 48
const MIN_HEADWAY_S := 30
const MAX_HEADWAY_S := 86400
const HEADWAY_STEP := 60
const MIN_CAPACITY := 1
const MAX_CAPACITY := 1000
const CAPACITY_STEP := 5
const MIN_FARE := 0.0
const MAX_FARE := 1000.0
const FARE_STEP := 0.5
const MIN_SERVICE_MIN := 0
const MAX_SERVICE_MIN := 1440
const SERVICE_STEP := 30
const FIELD_IDS: Array[String] = ["name", "headway", "capacity", "fare", "service_start", "service_end"]
const DEFAULT_REMOVE_REFUND := 2500.0
const DEFAULT_REMOVE_REFUND_PERCENT := 50
const DEFAULT_ADD_COST := 5000.0

const TEXT_COLOR := Color(0.9, 0.93, 0.97)
const DETAIL_COLOR := Color(0.72, 0.76, 0.82)
const GOLD_COLOR := Color(0.98, 0.78, 0.25)
const OK_COLOR := Color(0.62, 0.86, 0.66)
const WARN_COLOR := Color(0.98, 0.78, 0.35)
const ERROR_COLOR := Color(0.96, 0.48, 0.42)

var _i18n
var _open := false
var _lines: Array[Dictionary] = []
var _total_lines := 0
var _taken_names: Dictionary = {}
var _line_buttons: Dictionary = {}
var _selected_id := -1
var _status_text := ""
var _status_kind := "info"
var _last_announcement := ""
var _last_announcement_kind := ""
var _last_error_code := ""
var _last_result: Dictionary = {}

var _modal: Control
var _panel: PanelContainer
var _title: Label
var _subtitle: Label
var _selected_label: Label
var _bounds_label: Label
var _empty_label: Label
var _overflow_label: Label
var _scroll: ScrollContainer
var _lines_box: VBoxContainer
var _fields_box: VBoxContainer
var _field_labels: Dictionary = {}
var _name_input: LineEdit
var _headway_input: LineEdit
var _capacity_input: LineEdit
var _fare_input: LineEdit
var _service_start_input: LineEdit
var _service_end_input: LineEdit
var _apply_button: Button
var _duplicate_button: Button
var _delete_button: Button
var _cancel_button: Button
var _confirm_box: VBoxContainer
var _confirm_label: Label
var _confirm_detail_label: Label
var _confirm_delete_button: Button
var _confirm_cancel_button: Button
var _confirm_open := false
var _confirm_id := -1
var _confirm_action := "delete"
var _confirm_duplicate_name := ""
var _remove_refund := DEFAULT_REMOVE_REFUND
var _remove_refund_percent := DEFAULT_REMOVE_REFUND_PERCENT
var _add_cost := DEFAULT_ADD_COST
var _status_label: Label
var _hint_label: Label
var _a11y: Label


func _ready() -> void:
	if _i18n == null:
		_i18n = preload("res://world_i18n.gd").new()
	_build_ui()
	_apply_labels()
	_refresh_controls(false)
	_modal.visible = false


func configure(p_i18n = null) -> void:
	if p_i18n != null:
		_i18n = p_i18n
	if _title == null:
		return
	_apply_labels()
	_refresh_controls(false)


# --- Public contract -------------------------------------------------------

func is_open() -> bool:
	return _open


func panel_node() -> PanelContainer:
	return _panel


func live_region() -> Label:
	return _a11y


func open_instant() -> bool:
	return true


func uses_tween() -> bool:
	return false


func line_count() -> int:
	return _lines.size()


func total_line_count() -> int:
	return _total_lines


func line_ids() -> Array[int]:
	var ids: Array[int] = []
	for line in _lines:
		ids.append(int(line.get("id", -1)))
	return ids


func selected_line_id() -> int:
	return _selected_id


func selected_name() -> String:
	var line := _line_by_id(_selected_id)
	return str(line.get("name", ""))


func line_button(line_id: int) -> Button:
	return _line_buttons.get(line_id, null)


func field_control(field: String) -> Control:
	return _control_for(field)


func field_text(field: String) -> String:
	var control := _control_for(field)
	if control is LineEdit:
		return (control as LineEdit).text
	return ""


func set_field_text(field: String, value: String) -> bool:
	var control := _control_for(field)
	if control is LineEdit:
		(control as LineEdit).text = value
		return true
	return false


func select_line(line_id: int, announce := false) -> bool:
	return _select_line(line_id, announce)


func focus_control(id: String) -> bool:
	return _focus_control(id, false)


func focused_id() -> String:
	return _focused_id()


func apply_button() -> Button:
	return _apply_button


func cancel_button() -> Button:
	return _cancel_button


func delete_button() -> Button:
	return _delete_button


func delete_text() -> String:
	return _delete_button.text if _delete_button != null else ""


func duplicate_button() -> Button:
	return _duplicate_button


func duplicate_text() -> String:
	return _duplicate_button.text if _duplicate_button != null else ""


func duplicate_preview_name() -> String:
	if _selected_id < 0 or _lines.is_empty():
		return ""
	var line := _line_by_id(_selected_id)
	if line.is_empty():
		return ""
	return _derive_duplicate_name(line)


func confirm_action() -> String:
	return _confirm_action if _confirm_open else ""


func confirm_visible() -> bool:
	return _confirm_open and _confirm_box != null and _confirm_box.visible


func confirm_text() -> String:
	return _confirm_label.text if _confirm_label != null else ""


func confirm_detail_text() -> String:
	return _confirm_detail_label.text if _confirm_detail_label != null else ""


func confirm_line_id() -> int:
	return _confirm_id if _confirm_open else -1


func confirm_delete_button() -> Button:
	return _confirm_delete_button


func confirm_duplicate_button() -> Button:
	return _confirm_delete_button


func confirm_cancel_button() -> Button:
	return _confirm_cancel_button


func confirm_delete_text() -> String:
	return _confirm_delete_button.text if _confirm_delete_button != null else ""


func confirm_duplicate_text() -> String:
	return _confirm_delete_button.text if _confirm_delete_button != null else ""


func confirm_cancel_text() -> String:
	return _confirm_cancel_button.text if _confirm_cancel_button != null else ""


func empty_visible() -> bool:
	return _empty_label != null and _empty_label.visible


func empty_text() -> String:
	return _empty_label.text if _empty_label != null else ""


func status_text() -> String:
	return _status_text


func status_kind() -> String:
	return _status_kind


func last_error_code() -> String:
	return _last_error_code


func last_result() -> Dictionary:
	return _last_result.duplicate(true)


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func title_text() -> String:
	return _title.text if _title != null else ""


func subtitle_text() -> String:
	return _subtitle.text if _subtitle != null else ""


func hint_text() -> String:
	return _hint_label.text if _hint_label != null else ""


func bounds_text() -> String:
	return _bounds_label.text if _bounds_label != null else ""


func apply_text() -> String:
	return _apply_button.text if _apply_button != null else ""


func cancel_text() -> String:
	return _cancel_button.text if _cancel_button != null else ""


func line_text(line_id: int) -> String:
	var button: Button = _line_buttons.get(line_id, null)
	return button.text if button != null else ""


func open_panel(payload: Dictionary) -> bool:
	if _title == null:
		return false
	_remove_refund = float(payload.get("remove_refund", DEFAULT_REMOVE_REFUND))
	_remove_refund_percent = int(payload.get(
		"remove_refund_percent", DEFAULT_REMOVE_REFUND_PERCENT
	))
	_add_cost = float(payload.get("add_cost", DEFAULT_ADD_COST))
	_reset_confirm_state()
	_load_lines(payload)
	_open = true
	_modal.visible = true
	_status_text = ""
	_status_kind = "info"
	_last_error_code = ""
	_last_result = {}
	if _lines.is_empty():
		_selected_id = -1
		_clear_fields()
	else:
		_select_line(int(_lines[0].get("id", -1)), false)
	_refresh_controls(false)
	if _lines.is_empty():
		_cancel_button.grab_focus()
		_announce(_t("base.ui.bus.editor.a11y_empty"), "open")
	else:
		var first: Button = _line_buttons.get(int(_lines[0].get("id", -1)), null)
		if first != null and first.visible:
			first.grab_focus()
		else:
			_name_input.grab_focus()
		_announce(_t("base.ui.bus.editor.selected", {
			"id": _i18n.format_int(_selected_id),
		}), "open")
	return true


func close_panel() -> void:
	if not _open:
		return
	_open = false
	_modal.visible = false
	_release_panel_focus()
	closed.emit()


func cancel() -> void:
	if not _open:
		return
	_last_result = {"ok": false, "cancelled": true}
	_last_error_code = "cancelled"
	_announce(_t("base.ui.bus.editor.cancelled"), "cancel")
	close_panel()


func show_error(code: String, message := "") -> void:
	if not _open:
		return
	var was_confirm := _confirm_open
	var was_action := _confirm_action
	if was_confirm:
		_reset_confirm_state()
	_last_error_code = code
	_last_result = {"ok": false, "error_code": code}
	var text := message
	if text.is_empty():
		text = _t("base.ui.bus.editor.rejected", {"code": code})
	_set_status(text, "error")
	_announce(text, "error")
	_refresh_controls(false)
	if was_confirm:
		_restore_after_confirm_focus(was_action)


func note_applied(announcement: String, result: Dictionary) -> void:
	_last_error_code = ""
	_last_result = result.duplicate(true)
	_last_result["ok"] = true
	_set_status(announcement, "ok")
	_announce(announcement, "applied")


# --- Input -----------------------------------------------------------------

func handle_key(code: int, shift := false, _ctrl := false) -> bool:
	if not _open:
		return false
	match code:
		KEY_ESCAPE, KEY_B:
			if _confirm_open:
				_cancel_delete_confirm()
			else:
				cancel()
			return true
		KEY_TAB:
			return _move_focus(-1 if shift else 1)
		KEY_UP:
			return _move_focus(-1)
		KEY_DOWN:
			return _move_focus(1)
		KEY_LEFT:
			return _step_focused(-1)
		KEY_RIGHT:
			return _step_focused(1)
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			return _activate_focused()
	return false


func handle_pad(action: String) -> bool:
	if not _open:
		return false
	match action:
		"ui_up":
			return _move_focus(-1)
		"ui_down":
			return _move_focus(1)
		"ui_left":
			return _step_focused(-1)
		"ui_right":
			return _step_focused(1)
		"ui_accept":
			return _activate_focused()
		"ui_cancel":
			if _confirm_open:
				_cancel_delete_confirm()
			else:
				cancel()
			return true
	return false


func _move_focus(step: int) -> bool:
	var ids := _focusable_ids()
	if ids.is_empty():
		return false
	var current := _focused_id()
	var index := ids.find(current)
	if index < 0:
		index = 0 if step >= 0 else ids.size() - 1
	else:
		index = posmod(index + step, ids.size())
	return _focus_control(str(ids[index]), true)


func _focusable_ids() -> Array[String]:
	var ids: Array[String] = []
	if not _open:
		return ids
	if _confirm_open:
		ids.append("confirm_cancel")
		ids.append(
			"confirm_duplicate" if _confirm_action == "duplicate"
			else "confirm_delete"
		)
		return ids
	for line in _lines:
		var id := int(line.get("id", -1))
		if _line_buttons.has(id):
			ids.append(_line_control_id(id))
	if _selected_id >= 0 and not _lines.is_empty():
		for field in FIELD_IDS:
			ids.append(field)
		ids.append("apply")
		ids.append("duplicate")
		ids.append("delete")
	ids.append("cancel")
	return ids


func _line_control_id(id: int) -> String:
	return "line_%d" % id


func _control_for(id: String) -> Control:
	if id == "name":
		return _name_input
	if id == "headway":
		return _headway_input
	if id == "capacity":
		return _capacity_input
	if id == "fare":
		return _fare_input
	if id == "service_start":
		return _service_start_input
	if id == "service_end":
		return _service_end_input
	if id == "apply":
		return _apply_button
	if id == "duplicate":
		return _duplicate_button
	if id == "delete":
		return _delete_button
	if id == "cancel":
		return _cancel_button
	if id == "confirm_delete" or id == "confirm_duplicate":
		return _confirm_delete_button
	if id == "confirm_cancel":
		return _confirm_cancel_button
	if id.begins_with("line_"):
		var line_id := int(id.substr(5))
		return _line_buttons.get(line_id, null)
	return null


func _focused_id() -> String:
	if not _open:
		return ""
	for id in _focusable_ids():
		var control := _control_for(id)
		if control != null and control.has_focus():
			return id
	return ""


func _focus_control(id: String, announce := true) -> bool:
	if not _open:
		return false
	var control := _control_for(id)
	if control == null or not control.visible \
			or not control.is_visible_in_tree() \
			or (control is Button and (control as Button).disabled):
		return false
	control.grab_focus()
	if not control.has_focus():
		return false
	if announce:
		_announce(_control_a11y_description(id), "focus")
	return true


func _activate_focused() -> bool:
	var id := _focused_id()
	if id.is_empty():
		return false
	if id == "apply":
		_on_apply_pressed()
		return true
	if id == "duplicate":
		_open_duplicate_confirm()
		return true
	if id == "delete":
		_open_delete_confirm()
		return true
	if id == "cancel":
		cancel()
		return true
	if id == "confirm_delete":
		_confirm_delete()
		return true
	if id == "confirm_duplicate":
		_confirm_duplicate()
		return true
	if id == "confirm_cancel":
		_cancel_delete_confirm()
		return true
	if id.begins_with("line_"):
		return _select_line(int(id.substr(5)), true)
	if FIELD_IDS.has(id):
		var control := _control_for(id)
		if control is LineEdit:
			control.grab_focus()
			(control as LineEdit).select_all()
		_announce(_control_a11y_description(id), "focus")
		return true
	return false


func _step_focused(delta: int) -> bool:
	var id := _focused_id()
	if id == "headway":
		return _step_numeric("headway", delta)
	if id == "capacity":
		return _step_numeric("capacity", delta)
	if id == "fare":
		return _step_numeric("fare", delta)
	if id == "service_start" or id == "service_end":
		return _step_numeric(id, delta)
	if id == "apply" or id == "duplicate" or id == "delete" or id == "cancel" \
			or id == "confirm_cancel" or id == "confirm_delete" \
			or id == "confirm_duplicate":
		return _move_focus(delta)
	if FIELD_IDS.has(id):
		return false
	return false


func _step_numeric(field: String, delta: int) -> bool:
	if _selected_id < 0:
		return false
	var line := _line_by_id(_selected_id)
	var control := _control_for(field)
	if control == null or not (control is LineEdit):
		return false
	var input := control as LineEdit
	var text := input.text.strip_edges()
	var max_value := MAX_HEADWAY_S
	var min_value := MIN_HEADWAY_S
	if field == "headway":
		var base := int(line.get("headway_s", 600))
		if text.is_valid_int():
			base = int(text)
		var raw := base + delta * HEADWAY_STEP
		var clamped := clampi(raw, MIN_HEADWAY_S, MAX_HEADWAY_S)
		input.text = str(clamped)
		if clamped != raw:
			_set_status(_clamped_text(field, min_value, max_value), "warning")
		else:
			_set_status("", "info")
		_announce(_control_a11y_description(field), "step")
		_refresh_controls(false)
		return true
	if field == "capacity":
		var base_cap := int(line.get("capacity", 40))
		if text.is_valid_int():
			base_cap = int(text)
		var raw_cap := base_cap + delta * CAPACITY_STEP
		var clamped_cap := clampi(raw_cap, MIN_CAPACITY, MAX_CAPACITY)
		input.text = str(clamped_cap)
		if clamped_cap != raw_cap:
			_set_status(_clamped_text(field, MIN_CAPACITY, MAX_CAPACITY), "warning")
		else:
			_set_status("", "info")
		_announce(_control_a11y_description(field), "step")
		_refresh_controls(false)
		return true
	if field == "service_start" or field == "service_end":
		var base_min := 0 if field == "service_start" else MAX_SERVICE_MIN
		if text.is_valid_int():
			base_min = int(text)
		var raw_min := base_min + delta * SERVICE_STEP
		var clamped_min := clampi(raw_min, MIN_SERVICE_MIN, MAX_SERVICE_MIN)
		input.text = str(clamped_min)
		if clamped_min != raw_min:
			_set_status(_clamped_text(field, MIN_SERVICE_MIN, MAX_SERVICE_MIN), "warning")
		else:
			_set_status("", "info")
		_announce(_control_a11y_description(field), "step")
		_refresh_controls(false)
		return true
	if field == "fare":
		var base_fare := float(line.get("fare", 2.0))
		if text.is_valid_float() and is_finite(float(text)):
			base_fare = float(text)
		var raw_fare := base_fare + float(delta) * FARE_STEP
		var clamped_fare := clampf(raw_fare, MIN_FARE, MAX_FARE)
		input.text = String.num(clamped_fare, 2)
		if not is_equal_approx(clamped_fare, raw_fare):
			_set_status(_clamped_text(field, 0, int(MAX_FARE)), "warning")
		else:
			_set_status("", "info")
		_announce(_control_a11y_description(field), "step")
		_refresh_controls(false)
		return true
	return false


func _clamped_text(field: String, min_value: int, max_value: int) -> String:
	return _t("base.ui.bus.editor.clamped", {
		"field": _field_label(field),
		"min": _i18n.format_int(min_value),
		"max": _i18n.format_int(max_value),
	})


func _on_line_pressed(line_id: int) -> void:
	if _confirm_open:
		return
	_focus_control(_line_control_id(line_id), false)
	_select_line(line_id, true)


func _on_field_gui_input(event: InputEvent, field: String) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var key := event as InputEventKey
	var control := _control_for(field)
	match key.physical_keycode:
		KEY_ESCAPE:
			if control != null:
				control.accept_event()
			cancel()
		KEY_UP:
			if control != null:
				control.accept_event()
			_move_focus(-1)
		KEY_DOWN:
			if control != null:
				control.accept_event()
			_move_focus(1)
		KEY_TAB:
			if control != null:
				control.accept_event()
			_move_focus(-1 if key.shift_pressed else 1)
		KEY_ENTER, KEY_KP_ENTER:
			if control != null:
				control.accept_event()
			_on_apply_pressed()


func _on_text_submitted(_text: String) -> void:
	_on_apply_pressed()


func _on_apply_pressed() -> void:
	if not _open or _confirm_open:
		return
	if _selected_id < 0 or _lines.is_empty():
		show_error("unknown_id", _t("base.ui.bus.editor.no_selection"))
		return
	var line := _line_by_id(_selected_id)
	var name_text := _name_input.text.strip_edges()
	var headway_text := _headway_input.text.strip_edges()
	var capacity_text := _capacity_input.text.strip_edges()
	var fare_text := _fare_input.text.strip_edges()
	var service_start_text := _service_start_input.text.strip_edges()
	var service_end_text := _service_end_input.text.strip_edges()
	if not headway_text.is_valid_int():
		show_error("invalid_headway", _t("base.ui.bus.editor.invalid_headway"))
		return
	if not capacity_text.is_valid_int():
		show_error("invalid_capacity", _t("base.ui.bus.editor.invalid_capacity"))
		return
	if not fare_text.is_valid_float():
		show_error("invalid_fare", _t("base.ui.bus.editor.invalid_fare"))
		return
	var headway_s := int(headway_text)
	var capacity := int(capacity_text)
	var fare := float(fare_text)
	if not is_finite(fare):
		show_error("invalid_fare", _t("base.ui.bus.editor.invalid_fare"))
		return
	var service_start := -1
	var service_end := -1
	if not service_start_text.is_empty() or not service_end_text.is_empty():
		if service_start_text.is_empty() or service_end_text.is_empty():
			show_error("incomplete_service_window", _t("base.ui.bus.editor.incomplete_service_window"))
			return
		if not service_start_text.is_valid_int() or not service_end_text.is_valid_int():
			show_error("invalid_service_window", _t("base.ui.bus.editor.invalid_service_window"))
			return
		service_start = int(service_start_text)
		service_end = int(service_end_text)
		if service_start < MIN_SERVICE_MIN or service_start > MAX_SERVICE_MIN \
				or service_end < MIN_SERVICE_MIN or service_end > MAX_SERVICE_MIN \
				or service_start >= service_end:
			show_error("invalid_service_window", _t("base.ui.bus.editor.invalid_service_window"))
			return
	if name_text == str(line.get("name", "")) \
			and headway_s == int(line.get("headway_s", 0)) \
			and capacity == int(line.get("capacity", 0)) \
			and is_equal_approx(fare, float(line.get("fare", 0.0))) \
			and service_start == int(line.get("service_start_min", -1)) \
			and service_end == int(line.get("service_end_min", -1)):
		_last_error_code = "no_changes"
		_last_result = {"ok": false, "error_code": "no_changes"}
		var unchanged := _t("base.ui.bus.editor.no_changes")
		_set_status(unchanged, "info")
		_announce(unchanged, "info")
		_refresh_controls(false)
		return
	_last_error_code = ""
	_last_result = {
		"ok": false,
		"pending": true,
		"id": _selected_id,
		"name": name_text,
		"headway_s": headway_s,
		"capacity": capacity,
		"fare": fare,
		"service_start_min": service_start,
		"service_end_min": service_end,
	}
	apply_requested.emit({
		"id": _selected_id,
		"name": name_text,
		"headway_s": headway_s,
		"capacity": capacity,
		"fare": fare,
		"service_start_min": service_start,
		"service_end_min": service_end,
	})


func _on_delete_pressed() -> void:
	_open_delete_confirm()


func _on_duplicate_pressed() -> void:
	_open_duplicate_confirm()


func _open_delete_confirm() -> bool:
	if not _open:
		return false
	if _confirm_open:
		return true
	if _selected_id < 0 or _lines.is_empty():
		show_error("unknown_id", _t("base.ui.bus.editor.no_selection"))
		return false
	var line := _line_by_id(_selected_id)
	if line.is_empty():
		show_error("stale_id", _t("base.ui.bus.editor.delete_stale", {
			"id": _i18n.format_int(_selected_id),
		}))
		return false
	_confirm_action = "delete"
	_confirm_id = _selected_id
	_confirm_duplicate_name = ""
	_confirm_open = true
	_confirm_box.visible = true
	_last_error_code = ""
	_last_result = {
		"ok": false,
		"pending": true,
		"id": _confirm_id,
		"action": "delete",
	}
	_refresh_controls(false)
	_focus_control("confirm_cancel", false)
	var prompt := _confirmation_prompt(line)
	_set_status(prompt, "warning")
	_announce(prompt, "confirm")
	return true


func _open_duplicate_confirm() -> bool:
	if not _open:
		return false
	if _confirm_open:
		return true
	if _selected_id < 0 or _lines.is_empty():
		show_error("unknown_id", _t("base.ui.bus.editor.no_selection"))
		return false
	var line := _line_by_id(_selected_id)
	if line.is_empty():
		show_error("stale_id", _t("base.ui.bus.editor.duplicate_stale", {
			"id": _i18n.format_int(_selected_id),
		}))
		return false
	_confirm_action = "duplicate"
	_confirm_id = _selected_id
	_confirm_duplicate_name = _derive_duplicate_name(line)
	_confirm_open = true
	_confirm_box.visible = true
	_last_error_code = ""
	_last_result = {
		"ok": false,
		"pending": true,
		"id": _confirm_id,
		"source_id": _confirm_id,
		"name": _line_display_name(line),
		"new_name": _confirm_duplicate_name,
		"action": "duplicate",
	}
	_refresh_controls(false)
	_focus_control("confirm_cancel", false)
	var prompt := _confirmation_prompt(line)
	_set_status(prompt, "warning")
	_announce(prompt, "confirm")
	return true


func cancel_delete_confirm() -> bool:
	if not _open or not _confirm_open:
		return false
	return _cancel_delete_confirm()


func cancel_duplicate_confirm() -> bool:
	if not _open or not _confirm_open or _confirm_action != "duplicate":
		return false
	return _cancel_delete_confirm()


func _cancel_delete_confirm() -> bool:
	if not _open or not _confirm_open:
		return false
	var action := _confirm_action
	_confirm_open = false
	_confirm_id = -1
	_confirm_duplicate_name = ""
	_confirm_action = "delete"
	if _confirm_box != null:
		_confirm_box.visible = false
	_last_error_code = ""
	_last_result = {"ok": false, "cancelled": true, "action": action}
	var message := _t(
		"base.ui.bus.editor.duplicate_cancelled" if action == "duplicate"
		else "base.ui.bus.editor.delete_cancelled"
	)
	_set_status(message, "info")
	_announce(message, "cancel")
	_refresh_controls(false)
	_restore_after_confirm_focus(action)
	return true


func _confirm_delete() -> bool:
	if not _open or not _confirm_open or _confirm_action != "delete":
		return false
	var id := _confirm_id
	var line := _line_by_id(id)
	if id < 0 or line.is_empty():
		show_error("unknown_id", _t("base.ui.bus.editor.no_selection"))
		return false
	_last_error_code = ""
	_last_result = {
		"ok": false,
		"pending": true,
		"id": id,
		"name": _line_display_name(line),
		"action": "delete",
	}
	delete_requested.emit({
		"id": id,
		"name": _line_display_name(line),
		"action": "delete",
	})
	return true


func _confirm_duplicate() -> bool:
	if not _open or not _confirm_open or _confirm_action != "duplicate":
		return false
	var id := _confirm_id
	var line := _line_by_id(id)
	if id < 0 or line.is_empty():
		show_error("unknown_id", _t("base.ui.bus.editor.no_selection"))
		return false
	var source_name := _line_display_name(line)
	var new_name := _confirm_duplicate_name
	_last_error_code = ""
	_last_result = {
		"ok": false,
		"pending": true,
		"id": id,
		"source_id": id,
		"name": source_name,
		"new_name": new_name,
		"action": "duplicate",
	}
	duplicate_requested.emit({
		"id": id,
		"source_id": id,
		"name": source_name,
		"new_name": new_name,
		"action": "duplicate",
	})
	return true


func _reset_confirm_state() -> void:
	_confirm_open = false
	_confirm_id = -1
	_confirm_action = "delete"
	_confirm_duplicate_name = ""
	if _confirm_box != null:
		_confirm_box.visible = false


func _restore_after_confirm_focus(action := "delete") -> bool:
	if action == "duplicate" and _selected_id >= 0 and not _lines.is_empty() \
			and _duplicate_button != null and not _duplicate_button.disabled:
		if _focus_control("duplicate", false):
			return true
	if action != "duplicate" and _selected_id >= 0 and not _lines.is_empty() \
			and _delete_button != null and not _delete_button.disabled:
		if _focus_control("delete", false):
			return true
	if _selected_id >= 0 and not _line_by_id(_selected_id).is_empty():
		if _focus_control(_line_control_id(_selected_id), false):
			return true
	return _focus_control("cancel", false)


func _focus_selected_row_or_cancel() -> bool:
	if _selected_id >= 0 and not _line_by_id(_selected_id).is_empty():
		if _focus_control(_line_control_id(_selected_id), false):
			return true
	return _focus_control("cancel", false)


func note_deleted(announcement: String, result: Dictionary, payload: Dictionary) -> void:
	if not _open:
		return
	var deleted_id := int(result.get("id", _confirm_id))
	var previous_index := 0
	for index in _lines.size():
		if int(_lines[index].get("id", -1)) == deleted_id:
			previous_index = index
			break
	_remove_refund = float(payload.get("remove_refund", _remove_refund))
	_remove_refund_percent = int(payload.get(
		"remove_refund_percent", _remove_refund_percent
	))
	_add_cost = float(payload.get("add_cost", _add_cost))
	_reset_confirm_state()
	_load_lines(payload)
	_last_error_code = ""
	_last_result = result.duplicate(true)
	_last_result["ok"] = true
	_last_result["deleted_id"] = deleted_id
	if _lines.is_empty():
		_selected_id = -1
		_clear_fields()
		_set_status(announcement, "ok")
		_announce(announcement, "deleted")
		_refresh_controls(false)
		if _cancel_button != null:
			_cancel_button.grab_focus()
		return
	var next_index := clampi(previous_index, 0, _lines.size() - 1)
	var next_id := int(_lines[next_index].get("id", -1))
	_select_line(next_id, false)
	_set_status(announcement, "ok")
	_announce(announcement, "deleted")
	_refresh_controls(false)
	var row: Button = _line_buttons.get(next_id, null)
	if row != null and row.visible:
		row.grab_focus()
	else:
		_name_input.grab_focus()


func note_duplicated(announcement: String, result: Dictionary, payload: Dictionary) -> void:
	if not _open:
		return
	var new_id := int(result.get("id", -1))
	_remove_refund = float(payload.get("remove_refund", _remove_refund))
	_remove_refund_percent = int(payload.get(
		"remove_refund_percent", _remove_refund_percent
	))
	_add_cost = float(payload.get("add_cost", _add_cost))
	_reset_confirm_state()
	_load_lines(payload)
	_last_error_code = ""
	_last_result = result.duplicate(true)
	_last_result["ok"] = true
	_last_result["duplicated_id"] = new_id
	if _line_by_id(new_id).is_empty():
		if _lines.is_empty():
			_selected_id = -1
			_clear_fields()
		else:
			_select_line(int(_lines[0].get("id", -1)), false)
		_set_status(announcement, "ok")
		_announce(announcement, "duplicated")
		_refresh_controls(false)
		_focus_selected_row_or_cancel()
		return
	_select_line(new_id, false)
	_set_status(announcement, "ok")
	_announce(announcement, "duplicated")
	_refresh_controls(false)
	var row: Button = _line_buttons.get(new_id, null)
	if row != null and row.visible:
		row.grab_focus()
	else:
		_name_input.grab_focus()


func _derive_duplicate_name(line: Dictionary) -> String:
	var base := _line_display_name(line).strip_edges()
	if base.is_empty():
		base = _t("base.ui.bus.editor.line_default", {
			"id": _i18n.format_int(int(line.get("id", -1))),
		})
	var taken := _taken_names.duplicate()
	for entry in _lines:
		taken[_line_display_name(entry).strip_edges()] = true
	var sequence := 1
	while sequence <= 9999:
		var key := (
			"base.ui.bus.editor.duplicate_suffix" if sequence == 1
			else "base.ui.bus.editor.duplicate_suffix_n"
		)
		var params := {"base": ""}
		if sequence > 1:
			params["n"] = _i18n.format_int(sequence)
		var suffix := _t(key, params)
		var room := MAX_NAME_CHARS - suffix.length()
		if room < 1:
			room = 1
		var stem := base.left(room).strip_edges()
		var candidate := (stem + suffix).strip_edges()
		if candidate.length() > MAX_NAME_CHARS:
			candidate = candidate.left(MAX_NAME_CHARS).strip_edges()
		if not taken.has(candidate):
			return candidate
		sequence += 1
	var fallback := base.left(MAX_NAME_CHARS).strip_edges()
	return fallback


func refresh_from_payload(payload: Dictionary, focus_selection := false) -> void:
	if not _open:
		return
	var previous_id := _selected_id
	var previous_index := 0
	for index in _lines.size():
		if int(_lines[index].get("id", -1)) == previous_id:
			previous_index = index
			break
	_remove_refund = float(payload.get("remove_refund", _remove_refund))
	_remove_refund_percent = int(payload.get(
		"remove_refund_percent", _remove_refund_percent
	))
	_add_cost = float(payload.get("add_cost", _add_cost))
	_reset_confirm_state()
	_load_lines(payload)
	if _lines.is_empty():
		_selected_id = -1
		_clear_fields()
	else:
		var target_id := previous_id
		if _line_by_id(target_id).is_empty():
			var next_index := clampi(previous_index, 0, _lines.size() - 1)
			target_id = int(_lines[next_index].get("id", -1))
		_select_line(target_id, false)
	_refresh_controls(false)
	if focus_selection:
		_focus_selected_row_or_cancel()


func _release_panel_focus() -> void:
	if not is_inside_tree() or get_viewport() == null:
		return
	var owner := get_viewport().gui_get_focus_owner()
	if owner != null and is_ancestor_of(owner):
		owner.release_focus()


# --- State and refresh -----------------------------------------------------

func _load_lines(payload: Dictionary) -> void:
	_lines.clear()
	_line_buttons.clear()
	_taken_names.clear()
	_total_lines = 0
	for child in _lines_box.get_children():
		_lines_box.remove_child(child)
		child.queue_free()
	# A closed store or malformed payload renders the honest empty state.
	var raw_lines = payload.get("lines", [])
	if not bool(payload.get("ok", true)) or not bool(payload.get("open", false)):
		raw_lines = []
	if not (raw_lines is Array):
		raw_lines = []
	var parsed: Array[Dictionary] = []
	for item in raw_lines:
		if not (item is Dictionary):
			continue
		var entry: Dictionary = item
		var id := int(entry.get("id", -1))
		if id < 0:
			continue
		var name := str(entry.get("name", "")).strip_edges()
		var stop_count := int(entry.get("stops_count", _stop_count(entry.get("stops", PackedInt32Array()))))
		parsed.append({
			"id": id,
			"name": name,
			"label": str(entry.get("label", "")),
			"stops": stop_count,
			"capacity": int(entry.get("capacity", 0)),
			"headway_s": int(entry.get("headway_s", 0)),
			"fare": float(entry.get("fare", 0.0)),
			"service_start_min": int(entry.get("service_start_min", -1)),
			"service_end_min": int(entry.get("service_end_min", -1)),
			"service_hours": str(entry.get("service_hours", "24h")),
			"checksum": str(entry.get("checksum", "")),
		})
		var taken_name := name
		if taken_name.is_empty():
			taken_name = _t("base.ui.bus.editor.line_default", {
				"id": _i18n.format_int(id),
			})
		_taken_names[taken_name] = true
	parsed.sort_custom(func(a, b) -> bool:
		return int(a.get("id", 0)) < int(b.get("id", 0)))
	_total_lines = parsed.size()
	var shown := mini(parsed.size(), MAX_VISIBLE_LINES)
	for index in shown:
		var line: Dictionary = parsed[index]
		_lines.append(line)
		var id := int(line.get("id", -1))
		var button := Button.new()
		button.name = "BusLineRow_%d" % id
		button.focus_mode = Control.FOCUS_ALL
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.custom_minimum_size = Vector2(0.0, 32.0)
		button.add_theme_font_size_override("font_size", 14)
		button.add_theme_color_override("font_color", TEXT_COLOR)
		button.add_theme_color_override("font_focus_color", TEXT_COLOR)
		button.add_theme_stylebox_override("normal", _row_style(Color(0.09, 0.12, 0.16, 0.94), Color(0.18, 0.22, 0.28)))
		button.add_theme_stylebox_override("hover", _row_style(Color(0.11, 0.14, 0.19, 0.96), Color(0.32, 0.38, 0.46)))
		button.add_theme_stylebox_override("pressed", _row_style(Color(0.07, 0.09, 0.12, 0.96), Color(0.98, 0.78, 0.25, 0.7)))
		button.add_theme_stylebox_override("focus", _focus_ring())
		button.pressed.connect(_on_line_pressed.bind(id))
		_lines_box.add_child(button)
		_line_buttons[id] = button
	_overflow_label.visible = _total_lines > shown
	_overflow_label.text = _t("base.ui.bus.editor.overflow", {
		"shown": _i18n.format_int(shown),
		"total": _i18n.format_int(_total_lines),
	}) if _overflow_label.visible else ""


func _stop_count(stops_payload) -> int:
	if stops_payload is PackedInt32Array:
		return int((stops_payload as PackedInt32Array).size() / 2)
	if stops_payload is Array:
		return int((stops_payload as Array).size() / 2)
	return 0


func _select_line(line_id: int, announce := true) -> bool:
	var line := _line_by_id(line_id)
	if line.is_empty():
		return false
	_selected_id = line_id
	_name_input.text = str(line.get("name", ""))
	_headway_input.text = str(int(line.get("headway_s", 0)))
	_capacity_input.text = str(int(line.get("capacity", 0)))
	_fare_input.text = String.num(float(line.get("fare", 0.0)), 2)
	var service_start := int(line.get("service_start_min", -1))
	var service_end := int(line.get("service_end_min", -1))
	_service_start_input.text = "" if service_start < 0 else str(service_start)
	_service_end_input.text = "" if service_end < 0 else str(service_end)
	if announce:
		_announce(_t("base.ui.bus.editor.selected", {
			"id": _i18n.format_int(line_id),
		}), "select")
	_refresh_controls(false)
	return true


func _clear_fields() -> void:
	_name_input.text = ""
	_headway_input.text = ""
	_capacity_input.text = ""
	_fare_input.text = ""
	_service_start_input.text = ""
	_service_end_input.text = ""


func _line_by_id(line_id: int) -> Dictionary:
	for line in _lines:
		if int(line.get("id", -1)) == line_id:
			return line
	return {}


func _line_display_name(line: Dictionary) -> String:
	var id := int(line.get("id", -1))
	var name := str(line.get("name", ""))
	if not name.is_empty():
		return name
	return _t("base.ui.bus.editor.line_default", {"id": _i18n.format_int(id)})


func _line_a11y_description(line: Dictionary) -> String:
	return _clip(_t("base.ui.bus.editor.line_a11y_desc", {
		"label": _line_display_name(line),
		"stops": _i18n.format_int(int(line.get("stops", 0))),
		"capacity": _i18n.format_int(int(line.get("capacity", 0))),
		"headway": _i18n.format_int(int(line.get("headway_s", 0))),
		"fare": _i18n.format_float(float(line.get("fare", 0.0)), 2),
	}))


func _refresh_controls(announce_focus := false) -> void:
	if _title == null:
		return
	_apply_labels()
	var has_lines := not _lines.is_empty()
	var has_selection := _selected_id >= 0 and has_lines
	_empty_label.visible = not has_lines
	_selected_label.visible = has_selection
	_selected_label.text = _t("base.ui.bus.editor.selected", {
		"id": _i18n.format_int(_selected_id),
	}) if has_selection else _t("base.ui.bus.editor.no_selection")
	_selected_label.accessibility_name = _clip(_t("base.ui.bus.editor.a11y_selected"))
	_selected_label.accessibility_description = _clip(_selected_label.text)
	_scroll.visible = has_lines
	_fields_box.visible = has_selection
	if not has_selection:
		_clear_fields()
	for line in _lines:
		var id := int(line.get("id", -1))
		var button: Button = _line_buttons.get(id, null)
		if button == null:
			continue
		var display_name := _line_display_name(line)
		button.text = _t("base.ui.bus.editor.line_row", {
			"id": _i18n.format_int(id),
			"label": display_name,
			"stops": _i18n.format_int(int(line.get("stops", 0))),
		})
		button.accessibility_name = _clip(_t("base.ui.bus.editor.line_a11y", {
			"id": _i18n.format_int(id),
		}))
		button.accessibility_description = _line_a11y_description(line)
	for field in FIELD_IDS:
		var label: Label = _field_labels.get(field, null)
		if label != null:
			label.text = _field_label(field)
			label.accessibility_name = _clip(_t("base.ui.bus.editor.a11y_field_label", {
				"field": _field_label(field),
			}))
			label.accessibility_description = label.text
		var control := _control_for(field)
		if control == null:
			continue
		control.accessibility_name = _clip(_t("base.ui.bus.editor.a11y_%s" % field))
		control.accessibility_description = _field_description(field)
	if _confirm_open:
		var confirm_line := _line_by_id(_confirm_id)
		if confirm_line.is_empty() or _selected_id != _confirm_id:
			_reset_confirm_state()
	_apply_button.disabled = not has_selection or _confirm_open
	_apply_button.accessibility_name = _clip(_t("base.ui.bus.editor.a11y_apply_name"))
	_apply_button.accessibility_description = _clip(_t("base.ui.bus.editor.a11y_apply_desc"))
	_duplicate_button.disabled = not has_selection or _confirm_open
	_duplicate_button.accessibility_name = _clip(_t("base.ui.bus.editor.a11y_duplicate_name"))
	_duplicate_button.accessibility_description = _clip(_t("base.ui.bus.editor.a11y_duplicate_desc"))
	_delete_button.disabled = not has_selection or _confirm_open
	_delete_button.accessibility_name = _clip(_t("base.ui.bus.editor.a11y_delete_name"))
	_delete_button.accessibility_description = _clip(_t("base.ui.bus.editor.a11y_delete_desc"))
	_cancel_button.accessibility_name = _clip(_t("base.ui.bus.editor.a11y_cancel_name"))
	_cancel_button.accessibility_description = _clip(_t("base.ui.bus.editor.a11y_cancel_desc"))
	var confirm_line_now := _line_by_id(_confirm_id)
	var confirm_prompt := ""
	var confirm_detail := ""
	if _confirm_open and not confirm_line_now.is_empty():
		confirm_prompt = _confirmation_prompt(confirm_line_now)
		if _confirm_action == "duplicate":
			confirm_detail = _confirmation_detail(confirm_line_now)
	var is_duplicate_confirm := _confirm_action == "duplicate"
	_confirm_box.visible = _confirm_open
	_confirm_label.text = confirm_prompt
	_confirm_label.accessibility_name = _clip(_t(
		"base.ui.bus.editor.a11y_confirm_duplicate_name" if is_duplicate_confirm
		else "base.ui.bus.editor.a11y_confirm_name"
	))
	_confirm_label.accessibility_description = _clip(
		confirm_prompt if _confirm_open
		else _t(
			"base.ui.bus.editor.a11y_confirm_duplicate_idle" if is_duplicate_confirm
			else "base.ui.bus.editor.a11y_confirm_idle"
		)
	)
	_confirm_detail_label.visible = _confirm_open and is_duplicate_confirm
	_confirm_detail_label.text = confirm_detail if _confirm_detail_label.visible else ""
	_confirm_detail_label.accessibility_name = _clip(
		_t("base.ui.bus.editor.a11y_duplicate_detail_name")
	)
	_confirm_detail_label.accessibility_description = _clip(
		confirm_detail if _confirm_detail_label.visible
		else _t("base.ui.bus.editor.a11y_duplicate_detail_idle")
	)
	_confirm_delete_button.text = _t(
		"base.ui.bus.editor.confirm_duplicate" if is_duplicate_confirm
		else "base.ui.bus.editor.confirm_delete"
	)
	_confirm_delete_button.accessibility_name = _clip(_t(
		"base.ui.bus.editor.a11y_confirm_duplicate_name" if is_duplicate_confirm
		else "base.ui.bus.editor.a11y_confirm_delete_name"
	))
	_confirm_delete_button.accessibility_description = _clip(
		_confirm_duplicate_description(confirm_line_now) if _confirm_open and is_duplicate_confirm
		else (
			_confirm_delete_description(confirm_line_now) if _confirm_open
			else (
				_t("base.ui.bus.editor.a11y_confirm_duplicate_idle") if is_duplicate_confirm
				else _t("base.ui.bus.editor.a11y_confirm_delete_idle")
			)
		)
	)
	_confirm_cancel_button.accessibility_name = _clip(_t(
		"base.ui.bus.editor.a11y_confirm_duplicate_cancel_name" if is_duplicate_confirm
		else "base.ui.bus.editor.a11y_confirm_cancel_name"
	))
	_confirm_cancel_button.accessibility_description = _clip(_t(
		"base.ui.bus.editor.a11y_confirm_duplicate_cancel_desc" if is_duplicate_confirm
		else "base.ui.bus.editor.a11y_confirm_cancel_desc"
	))
	_overflow_label.accessibility_name = _clip(_t("base.ui.bus.editor.a11y_overflow"))
	_overflow_label.accessibility_description = _clip(_overflow_label.text if _overflow_label.visible else _t("base.ui.bus.editor.a11y_overflow_idle"))
	_empty_label.accessibility_name = _clip(_t("base.ui.bus.editor.a11y_empty"))
	_empty_label.accessibility_description = _clip(_empty_label.text)
	_hint_label.accessibility_name = _clip(_t("base.ui.bus.editor.a11y_hint_name"))
	_hint_label.accessibility_description = _clip(_hint_label.text)
	_title.accessibility_name = _clip(_t("base.ui.bus.editor.title"))
	_title.accessibility_description = _clip(_t("base.ui.bus.editor.a11y_description"))
	_subtitle.accessibility_name = _clip(_t("base.ui.bus.editor.a11y_subtitle"))
	_subtitle.accessibility_description = _clip(_subtitle.text)
	_bounds_label.accessibility_name = _clip(_t("base.ui.bus.editor.a11y_bounds"))
	_bounds_label.accessibility_description = _clip(_bounds_label.text)
	_refresh_status_label()
	_wire_focus_ring()
	if announce_focus:
		var id := _focused_id()
		if not id.is_empty():
			_announce(_control_a11y_description(id), "focus")


func _refresh_status_label() -> void:
	if _status_label == null:
		return
	_status_label.text = _status_text
	_status_label.visible = not _status_text.is_empty()
	var color := OK_COLOR
	if _status_kind == "warning":
		color = WARN_COLOR
	elif _status_kind == "error":
		color = ERROR_COLOR
	elif _status_kind == "info":
		color = DETAIL_COLOR
	_status_label.add_theme_color_override("font_color", color)
	_status_label.accessibility_name = _clip(_t("base.ui.bus.editor.a11y_status"))
	_status_label.accessibility_description = _clip(
		_status_text if not _status_text.is_empty()
		else _t("base.ui.bus.editor.a11y_status_idle")
	)


func _apply_labels() -> void:
	if _title == null:
		return
	_title.text = _t("base.ui.bus.editor.title")
	_subtitle.text = _t("base.ui.bus.editor.subtitle")
	_hint_label.text = _t("base.ui.bus.editor.hint")
	_bounds_label.text = _t("base.ui.bus.editor.bounds", {
		"name": _i18n.format_int(MAX_NAME_CHARS),
		"hmin": _i18n.format_int(MIN_HEADWAY_S),
		"hmax": _i18n.format_int(MAX_HEADWAY_S),
		"cmin": _i18n.format_int(MIN_CAPACITY),
		"cmax": _i18n.format_int(MAX_CAPACITY),
		"fmax": _i18n.format_int(int(MAX_FARE)),
	})
	_empty_label.text = _t("base.ui.bus.editor.empty")
	_name_input.placeholder_text = _t("base.ui.bus.editor.placeholder_name")
	_service_start_input.placeholder_text = _t("base.ui.bus.editor.placeholder_service_window")
	_service_end_input.placeholder_text = _t("base.ui.bus.editor.placeholder_service_window")
	_apply_button.text = _t("base.ui.bus.editor.apply")
	_duplicate_button.text = _t("base.ui.bus.editor.duplicate")
	_delete_button.text = _t("base.ui.bus.editor.delete")
	_cancel_button.text = _t("base.ui.bus.editor.cancel")
	_confirm_cancel_button.text = _t("base.ui.bus.editor.confirm_cancel")
	_confirm_delete_button.text = _t("base.ui.bus.editor.confirm_delete")


func _confirmation_prompt(line: Dictionary) -> String:
	if _confirm_action == "duplicate":
		return _t("base.ui.bus.editor.duplicate_confirm", {
			"id": _i18n.format_int(int(line.get("id", -1))),
			"name": _line_display_name(line),
			"new_name": _confirm_duplicate_name,
		})
	return _t("base.ui.bus.editor.delete_confirm", {
		"id": _i18n.format_int(int(line.get("id", -1))),
		"name": _line_display_name(line),
		"refund": _i18n.format_float(_remove_refund, 0),
		"percent": _i18n.format_int(_remove_refund_percent),
	})


func _confirmation_detail(line: Dictionary) -> String:
	if _confirm_action != "duplicate":
		return ""
	var fields := _t("base.ui.bus.editor.duplicate_confirm_fields", {
		"stops": _i18n.format_int(int(line.get("stops", 0))),
		"capacity": _i18n.format_int(int(line.get("capacity", 0))),
		"headway": _i18n.format_int(int(line.get("headway_s", 0))),
		"fare": _i18n.format_float(float(line.get("fare", 0.0)), 2),
	})
	var cost := _t("base.ui.bus.editor.duplicate_confirm_cost", {
		"cost": _i18n.format_float(_add_cost, 0),
		"refund": _i18n.format_float(_remove_refund, 0),
		"percent": _i18n.format_int(_remove_refund_percent),
	})
	return "%s · %s" % [fields, cost]


func _confirm_delete_description(line: Dictionary) -> String:
	if line.is_empty():
		return _t("base.ui.bus.editor.a11y_confirm_delete_idle")
	return _t("base.ui.bus.editor.a11y_confirm_delete_desc", {
		"id": _i18n.format_int(int(line.get("id", -1))),
		"name": _line_display_name(line),
		"refund": _i18n.format_float(_remove_refund, 0),
	})


func _confirm_duplicate_description(line: Dictionary) -> String:
	if line.is_empty():
		return _t("base.ui.bus.editor.a11y_confirm_duplicate_idle")
	return _t("base.ui.bus.editor.a11y_confirm_duplicate_desc", {
		"id": _i18n.format_int(int(line.get("id", -1))),
		"name": _line_display_name(line),
		"new_name": _confirm_duplicate_name,
		"cost": _i18n.format_float(_add_cost, 0),
	})


func _field_label(field: String) -> String:
	return _t("base.ui.bus.editor.field_%s" % field)


func _field_description(field: String) -> String:
	match field:
		"name":
			return _clip(_t("base.ui.bus.editor.a11y_name_desc", {
				"max": _i18n.format_int(MAX_NAME_CHARS),
			}))
		"headway":
			return _clip(_t("base.ui.bus.editor.a11y_headway_desc", {
				"min": _i18n.format_int(MIN_HEADWAY_S),
				"max": _i18n.format_int(MAX_HEADWAY_S),
			}))
		"capacity":
			return _clip(_t("base.ui.bus.editor.a11y_capacity_desc", {
				"min": _i18n.format_int(MIN_CAPACITY),
				"max": _i18n.format_int(MAX_CAPACITY),
			}))
		"fare":
			return _clip(_t("base.ui.bus.editor.a11y_fare_desc", {
				"min": _i18n.format_int(int(MIN_FARE)),
				"max": _i18n.format_int(int(MAX_FARE)),
			}))
		"service_start":
			return _clip(_t("base.ui.bus.editor.a11y_service_start_desc"))
		"service_end":
			return _clip(_t("base.ui.bus.editor.a11y_service_end_desc"))
	return ""


func _control_a11y_description(id: String) -> String:
	if id == "apply":
		return _clip(_t("base.ui.bus.editor.a11y_apply_desc"))
	if id == "duplicate":
		return _clip(_t("base.ui.bus.editor.a11y_duplicate_desc"))
	if id == "delete":
		return _clip(_t("base.ui.bus.editor.a11y_delete_desc"))
	if id == "cancel":
		return _clip(_t("base.ui.bus.editor.a11y_cancel_desc"))
	if id == "confirm_cancel":
		return _clip(_t("base.ui.bus.editor.a11y_confirm_duplicate_cancel_desc"
			if _confirm_action == "duplicate"
			else "base.ui.bus.editor.a11y_confirm_cancel_desc"))
	if id == "confirm_duplicate":
		var dup_line := _line_by_id(_confirm_id)
		if not dup_line.is_empty():
			return _clip(_confirm_duplicate_description(dup_line))
		return _clip(_t("base.ui.bus.editor.a11y_confirm_duplicate_idle"))
	if id == "confirm_delete":
		var line := _line_by_id(_confirm_id)
		if not line.is_empty():
			return _clip(_confirm_delete_description(line))
		return _clip(_t("base.ui.bus.editor.a11y_confirm_delete_idle"))
	if id.begins_with("line_"):
		var line := _line_by_id(int(id.substr(5)))
		return _line_a11y_description(line) if not line.is_empty() else ""
	if FIELD_IDS.has(id):
		return _field_description(id)
	return ""


func _wire_focus_ring() -> void:
	var ids := _focusable_ids()
	if ids.is_empty():
		return
	for index in ids.size():
		var control := _control_for(str(ids[index]))
		if control == null:
			continue
		var previous := _control_for(str(ids[(index - 1 + ids.size()) % ids.size()]))
		var next := _control_for(str(ids[(index + 1) % ids.size()]))
		if previous != null:
			control.focus_neighbor_top = previous.get_path()
			control.focus_neighbor_left = previous.get_path()
		if next != null:
			control.focus_neighbor_bottom = next.get_path()
			control.focus_neighbor_right = next.get_path()
		if _confirm_open:
			control.focus_next = next.get_path() if next != null else NodePath()
			control.focus_previous = previous.get_path() if previous != null else NodePath()


func _set_status(text: String, kind: String) -> void:
	_status_text = text
	_status_kind = kind
	_refresh_status_label()


func _announce(text: String, kind: String) -> void:
	var message := str(text).strip_edges()
	if message.is_empty():
		return
	_last_announcement = message
	_last_announcement_kind = kind
	if _a11y != null:
		_a11y.text = _clip(message)
		_a11y.accessibility_name = _clip(_t("base.ui.bus.editor.a11y_status"))
		_a11y.accessibility_description = _clip(message)
		_a11y.accessibility_live = A11Y_LIVE_POLITE


func _clip(text: String) -> String:
	return str(text).left(A11Y_MAX_CHARS)


func _t(key: String, params = null) -> String:
	if _i18n == null:
		return ""
	if params is Dictionary:
		return _i18n.t(key, params)
	return _i18n.t(key)


# --- Accessibility snapshot ------------------------------------------------

func accessibility_snapshot() -> Dictionary:
	var controls := {
		"title": _title,
		"subtitle": _subtitle,
		"selected": _selected_label,
		"bounds": _bounds_label,
		"empty": _empty_label,
		"overflow": _overflow_label,
		"name": _name_input,
		"headway": _headway_input,
		"capacity": _capacity_input,
		"fare": _fare_input,
		"service_start": _service_start_input,
		"service_end": _service_end_input,
		"apply": _apply_button,
		"duplicate": _duplicate_button,
		"delete": _delete_button,
		"cancel": _cancel_button,
		"confirm": _confirm_label,
		"confirm_detail": _confirm_detail_label,
		"confirm_delete": _confirm_delete_button,
		"confirm_cancel": _confirm_cancel_button,
		"hint": _hint_label,
		"status": _status_label,
		"live": _a11y,
	}
	for line in _lines:
		var id := int(line.get("id", -1))
		controls[_line_control_id(id)] = _line_buttons.get(id, null)
	var entries := {}
	for key in controls.keys():
		var control = controls[key]
		if control == null or not is_instance_valid(control):
			entries[key] = {"name": "", "description": "", "visible": false, "focus_mode": 0}
			continue
		entries[key] = {
			"name": str((control as Control).accessibility_name),
			"description": str((control as Control).accessibility_description),
			"visible": (control as Control).visible,
			"focus_mode": int((control as Control).focus_mode),
		}
	return {
		"entries": entries,
		"live": "polite" if _a11y != null and _a11y.accessibility_live == A11Y_LIVE_POLITE else "off",
		"open": _open,
	}


# --- UI construction -------------------------------------------------------

func _build_ui() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	visible = true

	_modal = Control.new()
	_modal.name = "Modal"
	_modal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_modal.mouse_filter = Control.MOUSE_FILTER_STOP
	_modal.focus_mode = Control.FOCUS_NONE
	_modal.visible = false
	add_child(_modal)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.0, 0.0, 0.0, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_modal.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_modal.add_child(center)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.custom_minimum_size = Vector2(760.0, 0.0)
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_panel.focus_mode = Control.FOCUS_NONE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.12, 0.97)
	style.border_color = Color(0.98, 0.78, 0.25, 0.7)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(16)
	_panel.add_theme_stylebox_override("panel", style)
	center.add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 8)
	_panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.add_theme_font_size_override("font_size", 20)
	_title.add_theme_color_override("font_color", GOLD_COLOR)
	column.add_child(_title)

	_subtitle = Label.new()
	_subtitle.name = "Subtitle"
	_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_subtitle.add_theme_font_size_override("font_size", 13)
	_subtitle.add_theme_color_override("font_color", TEXT_COLOR)
	column.add_child(_subtitle)

	_selected_label = Label.new()
	_selected_label.name = "Selected"
	_selected_label.add_theme_font_size_override("font_size", 13)
	_selected_label.add_theme_color_override("font_color", GOLD_COLOR)
	column.add_child(_selected_label)

	_empty_label = Label.new()
	_empty_label.name = "Empty"
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.add_theme_color_override("font_color", DETAIL_COLOR)
	column.add_child(_empty_label)

	_scroll = ScrollContainer.new()
	_scroll.name = "LineScroll"
	_scroll.custom_minimum_size = Vector2(0.0, 140.0)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(_scroll)
	_lines_box = VBoxContainer.new()
	_lines_box.name = "Lines"
	_lines_box.add_theme_constant_override("separation", 4)
	_lines_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_lines_box)

	_overflow_label = Label.new()
	_overflow_label.name = "Overflow"
	_overflow_label.add_theme_font_size_override("font_size", 12)
	_overflow_label.add_theme_color_override("font_color", WARN_COLOR)
	column.add_child(_overflow_label)

	_fields_box = VBoxContainer.new()
	_fields_box.name = "Fields"
	_fields_box.add_theme_constant_override("separation", 4)
	column.add_child(_fields_box)
	for field in FIELD_IDS:
		var row := HBoxContainer.new()
		row.name = "FieldRow_%s" % field
		row.add_theme_constant_override("separation", 8)
		_fields_box.add_child(row)
		var label := Label.new()
		label.name = "FieldLabel_%s" % field
		label.custom_minimum_size = Vector2(150.0, 0.0)
		label.add_theme_font_size_override("font_size", 13)
		label.add_theme_color_override("font_color", DETAIL_COLOR)
		row.add_child(label)
		_field_labels[field] = label
		var input := LineEdit.new()
		input.name = "FieldInput_%s" % field
		input.focus_mode = Control.FOCUS_ALL
		input.custom_minimum_size = Vector2(440.0, 0.0)
		input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		input.add_theme_stylebox_override("focus", _focus_ring())
		input.text_submitted.connect(_on_text_submitted)
		input.gui_input.connect(_on_field_gui_input.bind(field))
		row.add_child(input)
		match field:
			"name":
				_name_input = input
			"headway":
				_headway_input = input
			"capacity":
				_capacity_input = input
			"fare":
				_fare_input = input
			"service_start":
				_service_start_input = input
			"service_end":
				_service_end_input = input

	_bounds_label = Label.new()
	_bounds_label.name = "Bounds"
	_bounds_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_bounds_label.add_theme_font_size_override("font_size", 12)
	_bounds_label.add_theme_color_override("font_color", DETAIL_COLOR)
	column.add_child(_bounds_label)

	_confirm_box = VBoxContainer.new()
	_confirm_box.name = "DeleteConfirm"
	_confirm_box.visible = false
	_confirm_box.add_theme_constant_override("separation", 6)
	column.add_child(_confirm_box)

	_confirm_label = Label.new()
	_confirm_label.name = "DeleteConfirmLabel"
	_confirm_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm_label.add_theme_font_size_override("font_size", 13)
	_confirm_label.add_theme_color_override("font_color", WARN_COLOR)
	_confirm_box.add_child(_confirm_label)

	_confirm_detail_label = Label.new()
	_confirm_detail_label.name = "DuplicateConfirmDetail"
	_confirm_detail_label.visible = false
	_confirm_detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm_detail_label.add_theme_font_size_override("font_size", 12)
	_confirm_detail_label.add_theme_color_override("font_color", DETAIL_COLOR)
	_confirm_box.add_child(_confirm_detail_label)

	var confirm_buttons := HBoxContainer.new()
	confirm_buttons.name = "DeleteConfirmButtons"
	confirm_buttons.alignment = BoxContainer.ALIGNMENT_END
	confirm_buttons.add_theme_constant_override("separation", 8)
	_confirm_box.add_child(confirm_buttons)

	_confirm_cancel_button = Button.new()
	_confirm_cancel_button.name = "ConfirmCancelButton"
	_confirm_cancel_button.focus_mode = Control.FOCUS_ALL
	_confirm_cancel_button.custom_minimum_size = Vector2(120.0, 34.0)
	_confirm_cancel_button.add_theme_stylebox_override("focus", _focus_ring())
	_confirm_cancel_button.pressed.connect(_cancel_delete_confirm)
	confirm_buttons.add_child(_confirm_cancel_button)

	_confirm_delete_button = Button.new()
	_confirm_delete_button.name = "ConfirmDeleteButton"
	_confirm_delete_button.focus_mode = Control.FOCUS_ALL
	_confirm_delete_button.custom_minimum_size = Vector2(160.0, 34.0)
	_confirm_delete_button.add_theme_color_override("font_color", ERROR_COLOR)
	_confirm_delete_button.add_theme_stylebox_override("focus", _focus_ring())
	_confirm_delete_button.pressed.connect(_confirm_delete)
	confirm_buttons.add_child(_confirm_delete_button)

	_status_label = Label.new()
	_status_label.name = "Status"
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.add_theme_font_size_override("font_size", 13)
	_status_label.add_theme_color_override("font_color", ERROR_COLOR)
	column.add_child(_status_label)

	var buttons := HBoxContainer.new()
	buttons.name = "Buttons"
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override("separation", 8)
	column.add_child(buttons)

	_apply_button = Button.new()
	_apply_button.name = "ApplyButton"
	_apply_button.focus_mode = Control.FOCUS_ALL
	_apply_button.custom_minimum_size = Vector2(160.0, 34.0)
	_apply_button.add_theme_stylebox_override("focus", _focus_ring())
	_apply_button.pressed.connect(_on_apply_pressed)
	buttons.add_child(_apply_button)

	_duplicate_button = Button.new()
	_duplicate_button.name = "DuplicateButton"
	_duplicate_button.focus_mode = Control.FOCUS_ALL
	_duplicate_button.custom_minimum_size = Vector2(140.0, 34.0)
	_duplicate_button.add_theme_color_override("font_color", OK_COLOR)
	_duplicate_button.add_theme_stylebox_override("focus", _focus_ring())
	_duplicate_button.pressed.connect(_on_duplicate_pressed)
	buttons.add_child(_duplicate_button)

	_delete_button = Button.new()
	_delete_button.name = "DeleteButton"
	_delete_button.focus_mode = Control.FOCUS_ALL
	_delete_button.custom_minimum_size = Vector2(140.0, 34.0)
	_delete_button.add_theme_color_override("font_color", ERROR_COLOR)
	_delete_button.add_theme_stylebox_override("focus", _focus_ring())
	_delete_button.pressed.connect(_on_delete_pressed)
	buttons.add_child(_delete_button)

	_cancel_button = Button.new()
	_cancel_button.name = "CancelButton"
	_cancel_button.focus_mode = Control.FOCUS_ALL
	_cancel_button.custom_minimum_size = Vector2(120.0, 34.0)
	_cancel_button.add_theme_stylebox_override("focus", _focus_ring())
	_cancel_button.pressed.connect(cancel)
	buttons.add_child(_cancel_button)

	_hint_label = Label.new()
	_hint_label.name = "Hint"
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint_label.add_theme_font_size_override("font_size", 12)
	_hint_label.add_theme_color_override("font_color", DETAIL_COLOR)
	column.add_child(_hint_label)

	_a11y = Label.new()
	_a11y.name = "BusLineEditorA11y"
	_a11y.custom_minimum_size = Vector2(1.0, 1.0)
	_a11y.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_a11y.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_a11y.focus_mode = Control.FOCUS_NONE
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	column.add_child(_a11y)


func _row_style(bg: Color, border: Color) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.border_color = border
	box.set_border_width_all(1)
	box.set_corner_radius_all(5)
	box.set_content_margin_all(6)
	return box


func _focus_ring() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = Color(0.09, 0.12, 0.16, 0.96)
	ring.border_color = GOLD_COLOR
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	ring.set_content_margin_all(4)
	return ring
