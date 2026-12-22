extends Control

## Focused in-game editor for the containing district policy's per-zone tax
## rates and service funding percentage (docs/57 §5.3, docs/101, docs/100
## B-80).
##
## The modal is opened from the F1 dashboard row or `Shift+D` and stages every
## edit locally as pending values. Nothing reaches the bridge until Confirm;
## the host connects `confirm_requested` and owns the actual
## `district_policy_set_zone_tax_rates` / `district_policy_set_service_funding`
## calls. Cancel, Esc, and pad B discard pending edits and close.
##
## Live projections are supplied by the host through the model's `preview`
## callable, which wraps the existing read-only bridge projection calls. This
## panel never touches a store or save.
##
## Interaction:
##   - Up/Down or Tab move across the four rows, Confirm (when changed), and
##     Cancel; Left/Right step the focused value by 5 within 50..150%.
##   - Enter/Space or pad A activates Confirm/Cancel; Esc or pad B cancels.
##   - Every control carries a bounded screen-reader name/description. The raw
##     bound is 92 characters so the 130% pseudo-locale expansion stays inside
##     the 120-character budget.

signal confirm_requested(pending: Dictionary)
signal closed

const UiMotion = preload("res://ui_motion.gd")

const ROW_KEYS: Array[String] = ["residential", "commercial", "industrial", "funding"]
const MIN_PERCENT := 50
const MAX_PERCENT := 150
const STEP_PERCENT := 5
const OPEN_FADE_SECONDS := 0.12
const A11Y_LIVE_POLITE := 1
## 92 raw characters: pseudo-localization pads to max(len+2, ceil(len*1.3)),
## so 92 -> 120 characters, matching the accessibility bound.
const A11Y_MAX_CHARS := 92
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "district_policy_panel.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const MAX_EXPORT_STATUS := 160
const MAX_EXPORT_A11Y_NAME := 120
const MAX_EXPORT_A11Y_DESC := 240
const EXPORT_DASH := "—"
const EXPORT_COLUMN_KEYS := [
	["base.ui.district_policy.export.column.policy_id", "Policy ID"],
	["base.ui.district_policy.export.column.policy_name", "Policy name"],
	["base.ui.district_policy.export.column.row", "Row"],
	["base.ui.district_policy.export.column.committed", "Committed %"],
	["base.ui.district_policy.export.column.pending", "Pending %"],
	["base.ui.district_policy.export.column.state", "State"],
	["base.ui.district_policy.export.column.projection", "Projection"],
	["base.ui.district_policy.export.column.present", "Present"],
	["base.ui.district_policy.export.column.missing", "Missing"],
]
const EXPORT_REASON_KEYS := {
	"policy_id": "policy ID unavailable",
	"policy_name": "policy name unavailable",
	"committed": "committed value unavailable",
	"pending": "pending value unavailable",
	"projection": "projection unavailable",
}
const TEXT_COLOR := Color(0.9, 0.93, 0.97)
const DETAIL_COLOR := Color(0.72, 0.76, 0.82)
const GOLD_COLOR := Color(0.98, 0.78, 0.25)
const OK_COLOR := Color(0.62, 0.86, 0.66)
const WARN_COLOR := Color(0.98, 0.78, 0.35)
const ERROR_COLOR := Color(0.96, 0.48, 0.42)

var _i18n
var _open := false
var _target_ok := false
var _policy_id := 0
var _policy_name := ""
var _committed: Dictionary = {}
var _pending: Dictionary = {}
var _preview: Callable
var _projection: Dictionary = {}
var _projection_residents := 1000
var _projection_jobs := 500
var _status_text := ""
var _status_kind := "info"
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
var _confirm_requests := 0
var _reveal_tween: Tween
var _reveal_instant := true
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES
var _clipboard_writer: Callable = Callable()
var _copy_requests := 0
var _export_requests := 0
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}

var _modal: Control
var _panel: PanelContainer
var _title: Label
var _subtitle: Label
var _bounds_label: Label
var _rows_box: VBoxContainer
var _row_buttons: Dictionary = {}
var _empty_label: Label
var _zone_projection_label: Label
var _funding_projection_label: Label
var _status_label: Label
var _action_bar: HBoxContainer
var _copy_button: Button
var _export_button: Button
var _confirm_button: Button
var _cancel_button: Button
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
	if _open:
		_refresh_controls(false)


# --- Public contract -------------------------------------------------------

func is_open() -> bool:
	return _open


func panel_node() -> PanelContainer:
	return _panel


func live_region() -> Label:
	return _a11y


func open_instant() -> bool:
	return _reveal_instant


func policy_id() -> int:
	return _policy_id


func policy_name() -> String:
	return _policy_name


func target_ok() -> bool:
	return _target_ok


func title_text() -> String:
	return _title.text if _title != null else ""


func subtitle_text() -> String:
	return _subtitle.text if _subtitle != null else ""


func hint_text() -> String:
	return _hint_label.text if _hint_label != null else ""


func bounds_text() -> String:
	return _bounds_label.text if _bounds_label != null else ""


func row_text(row: String) -> String:
	var button: Button = _row_buttons.get(row, null)
	return button.text if button != null else ""


func pending_value(row: String) -> int:
	return int(_pending.get(row, 100))


func committed_value(row: String) -> int:
	return int(_committed.get(row, 100))


func is_dirty() -> bool:
	return _is_dirty()


func confirm_disabled() -> bool:
	return _confirm_button != null and _confirm_button.disabled


func confirm_requests() -> int:
	return _confirm_requests


func zone_projection_text() -> String:
	return _zone_projection_label.text if _zone_projection_label != null else ""


func funding_projection_text() -> String:
	return _funding_projection_label.text if _funding_projection_label != null else ""


func status_text() -> String:
	return _status_text


func status_kind() -> String:
	return _status_kind


func empty_visible() -> bool:
	return _empty_label != null and _empty_label.visible


func empty_text() -> String:
	return _empty_label.text if _empty_label != null else ""


func focused_id() -> String:
	return _focused_id()


func focus_row(row: String) -> bool:
	return _focus_control(row, false)


func confirm_button() -> Button:
	return _confirm_button


func cancel_button() -> Button:
	return _cancel_button


func row_button(row: String) -> Button:
	return _row_buttons.get(row, null)


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func actions_visible() -> bool:
	return _open and _action_bar != null and _action_bar.visible \
		and _copy_button != null and _copy_button.visible \
		and _export_button != null and _export_button.visible


func has_action_focus() -> bool:
	return (_copy_button != null and _copy_button.has_focus()) \
		or (_export_button != null and _export_button.has_focus())


func focused_action() -> String:
	if _copy_button != null and _copy_button.has_focus():
		return "copy"
	if _export_button != null and _export_button.has_focus():
		return "export"
	return ""


func copy_requests() -> int:
	return _copy_requests


func export_requests() -> int:
	return _export_requests


func last_copied_text() -> String:
	return _last_copied_text


func last_exported_text() -> String:
	return _last_exported_text


func last_export_path() -> String:
	return _last_export_path


func last_copy_result() -> Dictionary:
	return _last_copy_result.duplicate(true)


func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


# --- Open / close ----------------------------------------------------------

## Stage one host model. `committed` holds the stored whole percentages;
## `preview` is `Callable(pending) -> {zone, funding, month_days,
## service_base_per_day}` backed by the read-only bridge projections.
func open_panel(model: Dictionary) -> bool:
	if _open or _title == null:
		return false
	_target_ok = bool(model.get("ok", false)) and int(model.get("policy_id", 0)) > 0
	_policy_id = int(model.get("policy_id", 0)) if _target_ok else 0
	_policy_name = str(model.get("policy_name", "")) if _target_ok else ""
	_committed = _default_values()
	var raw_committed = model.get("committed", {})
	if raw_committed is Dictionary:
		for key in ROW_KEYS:
			var value = raw_committed.get(key, 100)
			if value is int or value is float:
				_committed[key] = int(round(float(value)))
	_pending = _clamped_pending_from(_committed)
	_preview = model.get("preview", Callable())
	var residents = model.get("projection_residents", 1000)
	if residents is int or residents is float:
		_projection_residents = int(residents)
	var jobs = model.get("projection_jobs", 500)
	if jobs is int or jobs is float:
		_projection_jobs = int(jobs)
	_projection = {}
	_status_text = ""
	_status_kind = "info"
	_last_announcement = ""
	_last_announcement_kind = ""
	_announce_count = 0
	if _target_ok:
		_refresh_projection()
	_open = true
	_modal.visible = true
	_modal.mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_filter = Control.MOUSE_FILTER_STOP
	_apply_labels()
	_refresh_controls(false)
	_focus_control("residential" if _target_ok else "cancel", false)
	# Reduced motion settles the reveal in this frame with no live Tween.
	_panel.modulate.a = 0.0
	_reveal_tween = UiMotion.fade_in(_panel, OPEN_FADE_SECONDS)
	_reveal_instant = not UiMotion.is_active(_panel)
	if _reveal_instant:
		_panel.modulate.a = 1.0
	_announce(_t("base.ui.district_policy.opened"), "open")
	return true


## Close without writing and clear pending state. Called after a host-confirmed
## save or by Cancel/Esc/B.
func close() -> bool:
	if not _open:
		return false
	if _reveal_tween is Tween and _reveal_tween.is_valid():
		UiMotion.cancel(_reveal_tween, _panel, 1.0)
	_reveal_tween = null
	_open = false
	_modal.visible = false
	_modal.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_release_panel_focus()
	_pending = _clamped_pending_from(_committed)
	_projection = {}
	closed.emit()
	return true


## Cancel restores the committed pending values and closes without a write.
func cancel() -> bool:
	if not _open:
		return false
	_set_status(_t("base.ui.district_policy.cancelled"), "info")
	_announce(_t("base.ui.district_policy.cancelled"), "cancel")
	_pending = _clamped_pending_from(_committed)
	return close()


## Called by the host after the bridge accepted every pending change.
func notify_saved() -> void:
	if not _open:
		return
	_set_status(_t("base.ui.district_policy.confirmed"), "info")
	_announce(_t("base.ui.district_policy.confirmed"), "confirm")
	_pending = _clamped_pending_from(_committed)
	close()


func show_error(text: String) -> void:
	if not _open:
		return
	_set_status(text, "error")
	_announce(text, "error")
	_refresh_controls(false)


# --- Input -----------------------------------------------------------------

func handle_key(code: int, shift := false, ctrl := false) -> bool:
	if not _open:
		return false
	if ctrl and not shift and code == KEY_C:
		copy_policy_rates()
		return true
	var focused := _focused_id()
	var action_focused := focused == "copy" or focused == "export"
	match code:
		KEY_ESCAPE, KEY_B:
			cancel()
			return true
		KEY_TAB:
			return _move_focus(-1 if shift else 1)
		KEY_UP:
			return _move_focus(-1)
		KEY_DOWN:
			return _move_focus(1)
		KEY_LEFT:
			if action_focused:
				return _switch_action(-1)
			if ROW_KEYS.has(focused):
				return _step_row(focused, -STEP_PERCENT)
			return true
		KEY_RIGHT:
			if action_focused:
				return _switch_action(1)
			if ROW_KEYS.has(focused):
				return _step_row(focused, STEP_PERCENT)
			return true
		KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
			return _activate_focused()
	return false


func handle_pad(action: String) -> bool:
	if not _open:
		return false
	var focused := _focused_id()
	if focused == "copy" or focused == "export":
		match action:
			"ui_left":
				return _switch_action(-1)
			"ui_right":
				return _switch_action(1)
			"ui_accept":
				return _activate_focused()
			"ui_cancel":
				cancel()
				return true
	match action:
		"ui_up":
			return _move_focus(-1)
		"ui_down":
			return _move_focus(1)
		"ui_left":
			if ROW_KEYS.has(focused):
				return _step_row(focused, -STEP_PERCENT)
			return true
		"ui_right":
			if ROW_KEYS.has(focused):
				return _step_row(focused, STEP_PERCENT)
			return true
		"ui_accept":
			return _activate_focused()
		"ui_cancel":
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
	if not _target_ok:
		ids.append("cancel")
		return ids
	for key in ROW_KEYS:
		ids.append(key)
	if _is_dirty():
		ids.append("confirm")
	ids.append("cancel")
	ids.append("copy")
	ids.append("export")
	return ids


func _control_for(id: String) -> Control:
	if id == "confirm":
		return _confirm_button
	if id == "cancel":
		return _cancel_button
	if id == "copy":
		return _copy_button
	if id == "export":
		return _export_button
	return _row_buttons.get(id, null)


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
	if control == null or not control.visible or (control is Button and (control as Button).disabled):
		return false
	control.grab_focus()
	if not control.has_focus():
		return false
	if announce:
		_announce(_control_a11y_description(id), "focus")
	return true


func _activate_focused() -> bool:
	var id := _focused_id()
	if id == "confirm":
		_on_confirm_pressed()
		return true
	if id == "cancel":
		_on_cancel_pressed()
		return true
	if id == "copy":
		_on_copy_pressed()
		return true
	if id == "export":
		_on_export_pressed()
		return true
	if ROW_KEYS.has(id):
		_announce(_row_a11y_description(id), "focus")
		return true
	return false


func _step_row(row: String, delta: int) -> bool:
	if not _target_ok or not ROW_KEYS.has(row):
		return false
	var old := int(_pending.get(row, 100))
	var raw := old + delta
	var clamped := clampi(raw, MIN_PERCENT, MAX_PERCENT)
	_pending[row] = clamped
	var clamp_message := ""
	if clamped != raw:
		clamp_message = _t("base.ui.district_policy.clamped", {
			"row": _row_label(row),
			"min": _i18n.format_int(MIN_PERCENT),
			"max": _i18n.format_int(MAX_PERCENT),
		})
		_set_status(clamp_message, "warning")
	else:
		_set_status("", "info")
	_refresh_projection()
	_refresh_controls(false)
	if not clamp_message.is_empty():
		_announce(clamp_message, "clamp")
	else:
		_announce(_row_a11y_description(row), "step")
	return true


func _on_row_pressed(row: String) -> void:
	_focus_control(row, true)


func _on_confirm_pressed() -> void:
	if not _open or not _target_ok:
		return
	if not _is_dirty():
		_set_status(_t("base.ui.district_policy.no_changes"), "info")
		_announce(_t("base.ui.district_policy.no_changes"), "info")
		_refresh_controls(false)
		return
	_confirm_requests += 1
	confirm_requested.emit(_pending.duplicate())


func _on_cancel_pressed() -> void:
	cancel()


func _release_panel_focus() -> void:
	if not is_inside_tree() or get_viewport() == null:
		return
	var owner := get_viewport().gui_get_focus_owner()
	if owner != null and is_ancestor_of(owner):
		owner.release_focus()


# --- State and refresh -----------------------------------------------------

func _default_values() -> Dictionary:
	return {
		"residential": 100,
		"commercial": 100,
		"industrial": 100,
		"funding": 100,
	}


func _clamped_pending_from(values: Dictionary) -> Dictionary:
	var pending := _default_values()
	for key in ROW_KEYS:
		pending[key] = clampi(int(values.get(key, 100)), MIN_PERCENT, MAX_PERCENT)
	return pending


func _is_dirty() -> bool:
	if not _target_ok:
		return false
	for key in ROW_KEYS:
		if int(_pending.get(key, 100)) != int(_committed.get(key, 100)):
			return true
	return false


func _refresh_projection() -> void:
	_projection = {}
	if not _target_ok or not _preview.is_valid():
		return
	var result = _preview.call(_pending.duplicate())
	if result is Dictionary:
		_projection = result


func _refresh_controls(announce_focus := false) -> void:
	if _title == null:
		return
	_apply_label_texts()
	var dirty := _is_dirty()
	for row in ROW_KEYS:
		var button: Button = _row_buttons.get(row, null)
		if button == null:
			continue
		button.visible = _target_ok
		button.text = _t("base.ui.district_policy.row_line", {
			"label": _row_label(row),
			"value": _row_value_text(row),
		})
		button.accessibility_name = _clip(_row_a11y_name(row))
		button.accessibility_description = _clip(_row_a11y_description(row))
	_empty_label.visible = not _target_ok
	_empty_label.text = _t("base.ui.district_policy.target_none")
	_empty_label.accessibility_name = _clip(_t("base.ui.district_policy.a11y_empty"))
	_empty_label.accessibility_description = _clip(_empty_label.text)
	_subtitle.text = _subtitle_text()
	_subtitle.accessibility_name = _clip(_t("base.ui.district_policy.a11y_subtitle_name"))
	_subtitle.accessibility_description = _clip(_subtitle.text)
	_zone_projection_label.visible = _target_ok
	_funding_projection_label.visible = _target_ok
	_zone_projection_label.text = _zone_projection_text()
	_funding_projection_label.text = _funding_projection_text()
	_zone_projection_label.accessibility_name = _clip(
		_t("base.ui.district_policy.a11y_zone_projection")
	)
	_zone_projection_label.accessibility_description = _clip(_zone_projection_label.text)
	_funding_projection_label.accessibility_name = _clip(
		_t("base.ui.district_policy.a11y_funding_projection")
	)
	_funding_projection_label.accessibility_description = _clip(
		_funding_projection_label.text
	)
	_refresh_status_label()
	_confirm_button.disabled = not _target_ok or not dirty
	_confirm_button.accessibility_name = _clip(
		_t("base.ui.district_policy.a11y_confirm_name")
	)
	_confirm_button.accessibility_description = _clip(
		_t("base.ui.district_policy.a11y_confirm")
	)
	_cancel_button.accessibility_name = _clip(
		_t("base.ui.district_policy.a11y_cancel_name")
	)
	_cancel_button.accessibility_description = _clip(
		_t("base.ui.district_policy.a11y_cancel")
	)
	_action_bar.visible = _actions_available()
	_copy_button.disabled = not _actions_available()
	_export_button.disabled = not _actions_available()
	_copy_button.accessibility_name = _export_a11y_name(
		_t("base.ui.district_policy.a11y_copy_name")
	)
	_copy_button.accessibility_description = _export_a11y_desc(
		_t("base.ui.district_policy.a11y_copy")
	)
	_export_button.accessibility_name = _export_a11y_name(
		_t("base.ui.district_policy.a11y_export_name")
	)
	_export_button.accessibility_description = _export_a11y_desc(
		_t("base.ui.district_policy.a11y_export")
	)
	if not _actions_available() and has_action_focus():
		_copy_button.release_focus()
		_export_button.release_focus()
	_hint_label.accessibility_name = _clip(_t("base.ui.district_policy.a11y_hint_name"))
	_hint_label.accessibility_description = _clip(_hint_label.text)
	_bounds_label.accessibility_name = _clip(_t("base.ui.district_policy.a11y_bounds"))
	_bounds_label.accessibility_description = _clip(_bounds_label.text)
	_title.accessibility_name = _clip(_t("base.ui.district_policy.title"))
	_title.accessibility_description = _clip(
		_t("base.ui.district_policy.a11y.description")
	)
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
	_status_label.add_theme_color_override("font_color", color)
	_status_label.accessibility_name = _clip(
		_t("base.ui.district_policy.a11y_status")
	)
	_status_label.accessibility_description = _clip(
		_status_text if not _status_text.is_empty()
		else _t("base.ui.district_policy.a11y_status_idle")
	)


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


func _control_a11y_description(id: String) -> String:
	if id == "confirm":
		return _clip(_t("base.ui.district_policy.a11y_confirm"))
	if id == "cancel":
		return _clip(_t("base.ui.district_policy.a11y_cancel"))
	if ROW_KEYS.has(id):
		return _row_a11y_description(id)
	return ""


func _row_a11y_name(row: String) -> String:
	return _t("base.ui.district_policy.a11y_%s" % row)


func _row_a11y_description(row: String) -> String:
	return _t("base.ui.district_policy.a11y_row", {
		"label": _row_label(row),
		"value": _row_value_text(row),
		"old": _i18n.format_int(int(_committed.get(row, 100))),
		"min": _i18n.format_int(MIN_PERCENT),
		"max": _i18n.format_int(MAX_PERCENT),
	})


func _row_label(row: String) -> String:
	return _t("base.ui.district_policy.row.%s" % row)


func _row_value_text(row: String) -> String:
	var committed := int(_committed.get(row, 100))
	var pending := int(_pending.get(row, 100))
	if pending != committed:
		return _t("base.ui.district_policy.pending", {
			"old": _i18n.format_int(committed),
			"new": _i18n.format_int(pending),
		})
	return _t("base.ui.district_policy.value", {
		"value": _i18n.format_int(pending),
	})


func _zone_projection_text() -> String:
	if not _target_ok:
		return ""
	var zone = _projection.get("zone", {})
	if not (zone is Dictionary) or not bool((zone as Dictionary).get("ok", false)):
		return _t("base.ui.district_policy.zone_projection_unavailable")
	return _t("base.ui.district_policy.zone_projection", {
		"income": _i18n.format_float(float((zone as Dictionary).get("monthly_income", 0.0)), 0),
		"residents": _i18n.format_int(_projection_residents),
		"jobs": _i18n.format_int(_projection_jobs),
	})


func _funding_projection_text() -> String:
	if not _target_ok:
		return ""
	var funding = _projection.get("funding", {})
	var base_value = _projection.get("service_base_per_day", null)
	if not (funding is Dictionary) or not bool((funding as Dictionary).get("ok", false)) \
			or not (base_value is int or base_value is float):
		return _t("base.ui.district_policy.funding_projection_unavailable")
	var base_per_day := float(base_value)
	if not is_finite(base_per_day) or base_per_day < 0.0:
		return _t("base.ui.district_policy.funding_projection_unavailable")
	var month_days_value = _projection.get("month_days", 30.0)
	var month_days := 30.0
	if month_days_value is int or month_days_value is float:
		if is_finite(float(month_days_value)) and float(month_days_value) > 0.0:
			month_days = float(month_days_value)
	var projected_month := float((funding as Dictionary).get("projected_upkeep_per_day", 0.0)) * month_days
	var base_month := base_per_day * month_days
	var delta_month := float((funding as Dictionary).get("delta_per_day", 0.0)) * month_days
	var delta_text: String = str(_i18n.format_float(delta_month, 0))
	if delta_month > 0.0:
		delta_text = "+" + delta_text
	return _t("base.ui.district_policy.funding_projection", {
		"upkeep": _i18n.format_float(projected_month, 0),
		"delta": delta_text,
		"base": _i18n.format_float(base_month, 0),
	})


func _subtitle_text() -> String:
	if not _target_ok:
		return _t("base.ui.district_policy.target_none")
	return _t("base.ui.district_policy.subtitle", {
		"id": _i18n.format_int(_policy_id),
		"name": _policy_name,
	})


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
	_announce_count += 1
	if _a11y != null:
		_a11y.text = _clip(message)
		_a11y.accessibility_name = _clip(_t("base.ui.district_policy.a11y_status"))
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


# --- Copy / export ---------------------------------------------------------

## Test seam for the clipboard; an injected writer records the exact text in a
## headless smoke instead of pretending the real clipboard wrote it.
func set_clipboard_writer(writer: Callable) -> void:
	_clipboard_writer = writer


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Tighten the export bounds for tests; non-positive values restore constants.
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
	var columns: Array = []
	for column in EXPORT_COLUMN_KEYS:
		columns.append(_export_t(str(column[0]), str(column[1])))
	return columns


func _export_has_model() -> bool:
	return _actions_available()


func _actions_available() -> bool:
	return _open and _target_ok


func _export_percent(value):
	if value is bool:
		return null
	if value is int:
		return int(value)
	if value is float:
		var number := float(value)
		if not is_finite(number):
			return null
		return int(roundf(number))
	return null


func _export_projection_ok(row: String) -> bool:
	if not _export_has_model():
		return false
	if row == "funding":
		var funding_value = _projection.get("funding", {})
		var base_value = _projection.get("service_base_per_day", null)
		return funding_value is Dictionary \
			and bool((funding_value as Dictionary).get("ok", false)) \
			and (base_value is int or base_value is float) \
			and is_finite(float(base_value)) and float(base_value) >= 0.0
	var zone_value = _projection.get("zone", {})
	return zone_value is Dictionary \
		and bool((zone_value as Dictionary).get("ok", false))


func _export_projection_text(row: String) -> String:
	if row == "funding":
		return _funding_projection_text()
	return _zone_projection_text()


## Every modeled policy row in fixed ROW_KEYS order, independent of focus,
## scroll, or selection. Absent/wrong-type/non-finite values render `—` with
## explicit localized Missing reasons.
func export_rows() -> Array:
	var rows: Array = []
	if not _export_has_model():
		return rows
	for row in ROW_KEYS:
		rows.append(_export_row(row))
	return rows


func _export_row(row: String) -> Array:
	var reasons: PackedStringArray = PackedStringArray()
	var present_count := 0
	var policy_id_text := EXPORT_DASH
	if _policy_id > 0:
		present_count += 1
		policy_id_text = _export_fmt_int(_policy_id)
	else:
		reasons.append(_export_reason("policy_id"))
	var name_text := EXPORT_DASH
	if not str(_policy_name).strip_edges().is_empty():
		present_count += 1
		name_text = str(_policy_name)
	else:
		reasons.append(_export_reason("policy_name"))
	var committed_value = _export_percent(_committed.get(row, null))
	var committed_text := EXPORT_DASH
	if committed_value == null:
		reasons.append(_export_reason("committed"))
	else:
		present_count += 1
		committed_text = _export_fmt_int(int(committed_value))
	var pending_value = _export_percent(_pending.get(row, null))
	var pending_text := EXPORT_DASH
	if pending_value == null:
		reasons.append(_export_reason("pending"))
	else:
		present_count += 1
		pending_text = _export_fmt_int(int(pending_value))
	var state_text := EXPORT_DASH
	if committed_value != null and pending_value != null:
		if int(pending_value) == int(committed_value):
			state_text = _export_t(
				"base.ui.district_policy.export.state.unchanged", "Unchanged")
		else:
			state_text = _export_t(
				"base.ui.district_policy.export.state.pending", "Pending")
	var projection_text := EXPORT_DASH
	if _export_projection_ok(row):
		projection_text = _export_projection_text(row)
	else:
		reasons.append(_export_reason("projection"))
	var present_text := ""
	if reasons.is_empty():
		present_text = _export_t(
			"base.ui.district_policy.export.present.complete", "Complete")
	elif present_count == 0:
		present_text = _export_t(
			"base.ui.district_policy.export.present.none", "Missing")
	else:
		present_text = _export_t(
			"base.ui.district_policy.export.present.partial", "Partial")
	var missing_text := ""
	if not reasons.is_empty():
		missing_text = " · ".join(reasons)
	return [
		policy_id_text,
		name_text,
		_row_label(row),
		committed_text,
		pending_text,
		state_text,
		projection_text,
		present_text,
		missing_text,
	]


func _export_summary_line() -> String:
	var pending_count := 0
	for row in ROW_KEYS:
		var committed = _export_percent(_committed.get(row, null))
		var pending = _export_percent(_pending.get(row, null))
		if committed != null and pending != null and int(pending) != int(committed):
			pending_count += 1
	return _export_t(
		"base.ui.district_policy.export.summary",
		"District policy rates — {name} · id {id} · {pending} pending · {rows} rows",
		{
			"name": str(_policy_name)
				if not str(_policy_name).strip_edges().is_empty() else EXPORT_DASH,
			"id": _export_fmt_int(_policy_id) if _policy_id > 0 else EXPORT_DASH,
			"pending": _export_fmt_int(pending_count),
			"rows": _export_fmt_int(ROW_KEYS.size()),
		}
	)


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes.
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
		var cells: Array = row if row is Array else []
		var parts: PackedStringArray = PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines) + "\n"


func export_text() -> String:
	if not _export_has_model():
		return ""
	var summary := _export_summary_line().replace("\r", " ").replace("\n", " ")
	var table := format_tsv(export_columns(), export_rows())
	return "# " + summary + "\n" + table


func export_within_bounds() -> bool:
	if not _export_has_model():
		return false
	var rows := export_rows()
	if rows.is_empty() or rows.size() > _export_max_rows:
		return false
	return export_text().to_utf8_buffer().size() <= _export_max_bytes


func _write_clipboard(text: String) -> Dictionary:
	if _clipboard_writer.is_valid():
		var injected = _clipboard_writer.call(text)
		if injected is Dictionary:
			return {
				"clipboard": bool((injected as Dictionary).get("clipboard", false)),
				"written": bool((injected as Dictionary).get("written", false)),
				"reason": str((injected as Dictionary).get("reason", "")),
			}
		return {"clipboard": false, "written": false, "reason": "no_clipboard"}
	var headless := DisplayServer.get_name() == "headless"
	var has_clipboard := DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)
	if not headless and has_clipboard:
		DisplayServer.clipboard_set(text)
		return {"clipboard": true, "written": true, "reason": ""}
	return {
		"clipboard": false,
		"written": false,
		"reason": "headless" if headless else "no_clipboard",
	}


func _export_missing_status() -> String:
	if not _open:
		return "closed"
	if not visible or not is_visible_in_tree():
		return "hidden"
	if not _target_ok:
		return "unavailable"
	if export_rows().is_empty():
		return "empty"
	return ""


func _export_missing_reason(status: String) -> String:
	if status == "unavailable":
		return "unavailable"
	return status


func _export_missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	match status:
		"empty":
			return _export_t(
				"base.ui.district_policy.copy_empty" if is_copy
				else "base.ui.district_policy.export_empty",
				"No district policy rows to copy." if is_copy
				else "No district policy rows to export."
			)
		"closed":
			return _export_t(
				"base.ui.district_policy.copy_closed" if is_copy
				else "base.ui.district_policy.export_closed",
				"District policy editor closed; nothing to copy." if is_copy
				else "District policy editor closed; nothing to export."
			)
		"hidden":
			return _export_t(
				"base.ui.district_policy.copy_hidden" if is_copy
				else "base.ui.district_policy.export_hidden",
				"District policy editor hidden; nothing to copy." if is_copy
				else "District policy editor hidden; nothing to export."
			)
	return _export_t(
		"base.ui.district_policy.copy_unavailable" if is_copy
		else "base.ui.district_policy.export_unavailable",
		"Policy rates unavailable; nothing to copy." if is_copy
		else "Policy rates unavailable; nothing to export."
	)


func _set_export_status(text: String, kind: String = "info") -> void:
	_set_status(_bounded_export(text, MAX_EXPORT_STATUS), kind)


func _bounded_export(text: String, limit: int) -> String:
	var trimmed := text.strip_edges()
	if limit <= 0:
		return ""
	if trimmed.length() <= limit:
		return trimmed
	return trimmed.left(limit - 1).strip_edges() + "…"


func _export_a11y_name(text: String) -> String:
	return _bounded_export(text, MAX_EXPORT_A11Y_NAME)


func _export_a11y_desc(text: String) -> String:
	return _bounded_export(text, MAX_EXPORT_A11Y_DESC)


func _export_t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _i18n == null:
		return fallback
	var text := str(_i18n.t(key, params))
	if text.is_empty() or (text.begins_with("!") and text.ends_with("!")):
		return fallback
	return text


func _export_fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _export_reason(key: String) -> String:
	return _export_t(
		"base.ui.district_policy.export.reason.%s" % key,
		str(EXPORT_REASON_KEYS.get(key, "value unavailable"))
	)


## Record every modeled policy row as TSV in the clipboard (headless reports
## the unavailable clipboard instead of pretending it wrote). Refusals leave
## the text empty and never touch the modeled state.
func copy_policy_rates() -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": 0,
		"reason": "",
	}
	var missing_status := _export_missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["reason"] = _export_missing_reason(missing_status)
		_last_copy_result = result
		var missing_msg := _export_missing_message(missing_status, "copy")
		_set_export_status(missing_msg)
		_announce(missing_msg, "copy")
		return result
	var text := export_text()
	var rows := export_rows().size()
	result["ok"] = true
	result["rows"] = rows
	result["text"] = text
	var clip := _write_clipboard(text)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["status"] = "copied" if bool(clip.get("written", false)) else "unavailable"
	result["reason"] = str(clip.get("reason", ""))
	_last_copied_text = text
	_last_copy_result = result
	var msg := ""
	if result["status"] == "copied":
		msg = _export_t(
			"base.ui.district_policy.copied",
			"Copied {rows} district policy rows.",
			{"rows": _export_fmt_int(rows)}
		)
	else:
		msg = _export_t(
			"base.ui.district_policy.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} district policy rows recorded.",
			{"rows": _export_fmt_int(rows)}
		)
	_set_export_status(msg)
	_announce(msg, "copy")
	return result


## Export every modeled policy row as deterministic TSV. Writes through a
## `.tmp` sibling plus rename so a partial file never appears under the final
## name. Refusals happen before any filesystem write. `path` overrides the
## default `user://exports/district_policy_panel.tsv`; trailing slash or
## existing directory targets receive the export filename.
func export_policy_rates(path: String = "") -> Dictionary:
	_export_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"path": "",
		"file": "",
		"rows": 0,
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "",
	}
	var missing_status := _export_missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["error"] = _export_missing_reason(missing_status)
		_last_export_result = result
		var missing_msg := _export_missing_message(missing_status, "export")
		_set_export_status(missing_msg)
		_announce(missing_msg, "export")
		return result
	var rows := export_rows().size()
	result["rows"] = rows
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result
		var large_msg := _export_t(
			"base.ui.district_policy.export_too_large",
			"Policy rates too large to export."
		)
		_set_export_status(large_msg, "warning")
		_announce(large_msg, "export")
		return result
	var content := export_text()
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(target)):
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
		var failed_msg := _export_t(
			"base.ui.district_policy.export_failed",
			"Export failed: {reason}.",
			{"reason": fail_reason}
		)
		_set_export_status(failed_msg, "error")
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
	var msg := _export_t(
		"base.ui.district_policy.exported",
		"Exported {rows} district policy rows to {file}.",
		{"rows": _export_fmt_int(rows), "file": abs_path.get_file()}
	)
	_set_export_status(msg)
	_announce(msg, "export")
	return result


func _on_copy_pressed() -> void:
	if not _open:
		return
	copy_policy_rates()


func _on_export_pressed() -> void:
	if not _open:
		return
	export_policy_rates()


## Left/Right swap the Copy/Export pair while either owns focus.
func _switch_action(_step: int) -> bool:
	var focused := _focused_id()
	if focused != "copy" and focused != "export":
		return false
	return _focus_control("export" if focused == "copy" else "copy", true)


func focus_copy() -> bool:
	if _copy_button == null or not _copy_button.is_visible_in_tree() \
			or _copy_button.disabled:
		return false
	_copy_button.grab_focus()
	return _copy_button.has_focus()


func focus_export() -> bool:
	if _export_button == null or not _export_button.is_visible_in_tree() \
			or _export_button.disabled:
		return false
	_export_button.grab_focus()
	return _export_button.has_focus()


# --- Accessibility snapshot ------------------------------------------------

## Read-only snapshot of every labelled control for the headless smoke.
func accessibility_snapshot() -> Dictionary:
	var controls := {
		"title": _title,
		"subtitle": _subtitle,
		"bounds": _bounds_label,
		"residential": _row_buttons.get("residential", null),
		"commercial": _row_buttons.get("commercial", null),
		"industrial": _row_buttons.get("industrial", null),
		"funding": _row_buttons.get("funding", null),
		"empty": _empty_label,
		"zone_projection": _zone_projection_label,
		"funding_projection": _funding_projection_label,
		"status": _status_label,
		"confirm": _confirm_button,
		"cancel": _cancel_button,
		"copy": _copy_button,
		"export": _export_button,
		"hint": _hint_label,
		"live": _a11y,
	}
	var entries := {}
	for key in controls.keys():
		var control = controls[key]
		if control == null or not is_instance_valid(control):
			entries[key] = {"name": "", "description": "", "visible": false}
			continue
		entries[key] = {
			"name": str((control as Control).accessibility_name),
			"description": str((control as Control).accessibility_description),
			"visible": (control as Control).visible,
			"focus_mode": (control as Control).focus_mode,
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
	_panel.custom_minimum_size = Vector2(700.0, 0.0)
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

	_bounds_label = Label.new()
	_bounds_label.name = "Bounds"
	_bounds_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_bounds_label.add_theme_font_size_override("font_size", 12)
	_bounds_label.add_theme_color_override("font_color", DETAIL_COLOR)
	column.add_child(_bounds_label)

	_rows_box = VBoxContainer.new()
	_rows_box.name = "Rows"
	_rows_box.add_theme_constant_override("separation", 4)
	column.add_child(_rows_box)
	for row in ROW_KEYS:
		var button := Button.new()
		button.name = "Row_%s" % row
		button.focus_mode = Control.FOCUS_ALL
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.custom_minimum_size = Vector2(0.0, 34.0)
		button.add_theme_font_size_override("font_size", 14)
		button.add_theme_color_override("font_color", TEXT_COLOR)
		button.add_theme_color_override("font_focus_color", TEXT_COLOR)
		button.add_theme_stylebox_override("normal", _row_style(Color(0.09, 0.12, 0.16, 0.94), Color(0.18, 0.22, 0.28)))
		button.add_theme_stylebox_override("hover", _row_style(Color(0.11, 0.14, 0.19, 0.96), Color(0.32, 0.38, 0.46)))
		button.add_theme_stylebox_override("pressed", _row_style(Color(0.07, 0.09, 0.12, 0.96), Color(0.98, 0.78, 0.25, 0.7)))
		button.add_theme_stylebox_override("focus", _focus_ring())
		button.pressed.connect(_on_row_pressed.bind(row))
		_rows_box.add_child(button)
		_row_buttons[row] = button

	_empty_label = Label.new()
	_empty_label.name = "Empty"
	_empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty_label.add_theme_font_size_override("font_size", 13)
	_empty_label.add_theme_color_override("font_color", DETAIL_COLOR)
	_empty_label.visible = false
	column.add_child(_empty_label)

	_zone_projection_label = Label.new()
	_zone_projection_label.name = "ZoneProjection"
	_zone_projection_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_zone_projection_label.add_theme_font_size_override("font_size", 12)
	_zone_projection_label.add_theme_color_override("font_color", DETAIL_COLOR)
	column.add_child(_zone_projection_label)

	_funding_projection_label = Label.new()
	_funding_projection_label.name = "FundingProjection"
	_funding_projection_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_funding_projection_label.add_theme_font_size_override("font_size", 12)
	_funding_projection_label.add_theme_color_override("font_color", DETAIL_COLOR)
	column.add_child(_funding_projection_label)

	_status_label = Label.new()
	_status_label.name = "Status"
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.add_theme_font_size_override("font_size", 12)
	_status_label.add_theme_color_override("font_color", OK_COLOR)
	_status_label.visible = false
	column.add_child(_status_label)

	var footer := HBoxContainer.new()
	footer.name = "Footer"
	footer.add_theme_constant_override("separation", 8)
	column.add_child(footer)

	_confirm_button = _make_action_button("Confirm")
	_confirm_button.pressed.connect(_on_confirm_pressed)
	footer.add_child(_confirm_button)

	_cancel_button = _make_action_button("Cancel")
	_cancel_button.pressed.connect(_on_cancel_pressed)
	footer.add_child(_cancel_button)

	_action_bar = HBoxContainer.new()
	_action_bar.name = "ExportActions"
	_action_bar.add_theme_constant_override("separation", 8)
	column.add_child(_action_bar)

	_copy_button = _make_action_button("Copy")
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export")
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_hint_label = Label.new()
	_hint_label.name = "Hint"
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint_label.add_theme_font_size_override("font_size", 11)
	_hint_label.add_theme_color_override("font_color", Color(0.66, 0.72, 0.8))
	column.add_child(_hint_label)

	_a11y = Label.new()
	_a11y.name = "DistrictPolicyA11y"
	_a11y.custom_minimum_size = Vector2(1.0, 1.0)
	_a11y.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_a11y.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_a11y.focus_mode = Control.FOCUS_NONE
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	add_child(_a11y)


func _make_action_button(button_name: String) -> Button:
	var button := Button.new()
	button.name = button_name
	button.focus_mode = Control.FOCUS_ALL
	button.custom_minimum_size = Vector2(0.0, 34.0)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.add_theme_font_size_override("font_size", 13)
	button.add_theme_color_override("font_color", TEXT_COLOR)
	button.add_theme_color_override("font_focus_color", TEXT_COLOR)
	button.add_theme_stylebox_override("normal", _row_style(Color(0.09, 0.12, 0.16, 0.94), Color(0.18, 0.22, 0.28)))
	button.add_theme_stylebox_override("hover", _row_style(Color(0.11, 0.14, 0.19, 0.96), Color(0.32, 0.38, 0.46)))
	button.add_theme_stylebox_override("pressed", _row_style(Color(0.07, 0.09, 0.12, 0.96), Color(0.98, 0.78, 0.25, 0.7)))
	button.add_theme_stylebox_override("disabled", _row_style(Color(0.06, 0.08, 0.1, 0.7), Color(0.16, 0.18, 0.22)))
	button.add_theme_stylebox_override("focus", _focus_ring())
	return button


func _row_style(bg: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(5)
	style.content_margin_left = 10.0
	style.content_margin_right = 10.0
	style.content_margin_top = 4.0
	style.content_margin_bottom = 4.0
	return style


func _focus_ring() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = Color(0.08, 0.1, 0.14, 0.86)
	ring.border_color = Color(0.98, 0.78, 0.25, 0.9)
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	return ring


func _apply_labels() -> void:
	if _title == null:
		return
	_title.text = _t("base.ui.district_policy.title")
	_hint_label.text = _t("base.ui.district_policy.hint")
	_bounds_label.text = _t("base.ui.district_policy.bounds_note")
	_confirm_button.text = _t("base.ui.district_policy.confirm")
	_cancel_button.text = _t("base.ui.district_policy.cancel")
	_copy_button.text = _t("base.ui.district_policy.copy")
	_export_button.text = _t("base.ui.district_policy.export")
	_apply_label_texts()


func _apply_label_texts() -> void:
	if _title == null:
		return
	_title.text = _t("base.ui.district_policy.title")
	_hint_label.text = _t("base.ui.district_policy.hint")
	_bounds_label.text = _t("base.ui.district_policy.bounds_note")
	_confirm_button.text = _t("base.ui.district_policy.confirm")
	_cancel_button.text = _t("base.ui.district_policy.cancel")
	_copy_button.text = _t("base.ui.district_policy.copy")
	_export_button.text = _t("base.ui.district_policy.export")
	_subtitle.text = _subtitle_text()
