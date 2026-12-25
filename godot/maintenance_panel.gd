extends VBoxContainer

## Batch maintenance section for the F1 city dashboard (docs/100 B-83, docs/101).
##
## The section consumes one `world_repair_all_preview(seed)` payload from the
## bridge. It renders the authoritative eligible count, total cost, per-reason
## skips, and refusal reason without computing conditions or prices itself.
## Pressing **Repair all** opens an inline confirmation that names the exact
## count and cost and defaults focus to **Cancel**; confirming emits
## `repair_all_requested` once so the world calls `world_repair_all(seed)` once
## and refreshes the dashboard/HUD.
##
## Layout is built once in `_init()`. `refresh()` only rewrites text,
## visibility, and accessibility properties, so the dashboard's 0.5 s cadence
## allocates no nodes. The Repair all button and confirmation buttons reuse the
## build strip's gold focus ring.

signal repair_all_requested

const UiMotion = preload("res://ui_motion.gd")
const Design = preload("res://ui_theme.gd")

const REVEAL_SECONDS := 0.10
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_LIMIT := 160
const NOT_AVAILABLE := "—"
const DASH := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "maintenance.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const SORT_DEFAULT := "default"
const SORT_COST := "cost"
const SORT_CONDITION := "condition"
const SORT_NAME := "name"
const SORT_ORDER: Array[String] = [
	SORT_DEFAULT, SORT_COST, SORT_CONDITION, SORT_NAME,
]

const TEXT_ROLE := "text"
const DETAIL_ROLE := "text_muted"
const REASON_ROLE := "accent"
const CONFIRM_ROLE := "accent"

var _i18n
var _title: Label
var _eligible_label: Label
var _cost_label: Label
var _skips_label: Label
var _reason_label: Label
var _repair_button: Button
var _sort_button: Button
var _sort_mode := SORT_DEFAULT
var _confirm_box: VBoxContainer
var _confirm_label: Label
var _confirm_row: HBoxContainer
var _confirm_button: Button
var _cancel_button: Button
var _action_bar: HBoxContainer
var _copy_button: Button
var _export_button: Button
var _status: Label
var _status_text := ""
var _live: Label
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
var _copy_requests := 0
var _export_requests := 0
var _last_copied_text := ""
var _last_exported_text := ""
var _last_export_path := ""
var _last_copy_result: Dictionary = {}
var _last_export_result: Dictionary = {}
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES

var _state: Dictionary = {}
var _available := false
var _count := 0
var _cost := 0.0
var _skip_full := 0
var _skip_not_complete := 0
var _can_repair := false
var _code := ""
var _confirm_open := false
var _confirm_count := 0
var _confirm_cost := 0.0
var _last_reveal_instant := true
var _reveal_tween = null
var _confirm_tween = null


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)
	accessibility_name = _t(
		"base.ui.maintenance.a11y.title", "Maintenance")
	accessibility_description = _clip(
		_t(
			"base.ui.maintenance.a11y.description",
			"Batch repair for completed damaged buildings. Total cost is charged once."),
		A11Y_DESCRIPTION_LIMIT)

	_title = Label.new()
	_title.name = "MaintenanceTitle"
	_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_title, &"font_color", TEXT_ROLE)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_eligible_label = _make_detail_label("MaintenanceEligible")
	add_child(_eligible_label)

	_cost_label = _make_detail_label("MaintenanceCost")
	add_child(_cost_label)

	_skips_label = _make_detail_label("MaintenanceSkips")
	add_child(_skips_label)

	_reason_label = _make_detail_label("MaintenanceReason")
	Design.set_color_role(_reason_label, &"font_color", REASON_ROLE)
	_reason_label.visible = false
	add_child(_reason_label)

	_repair_button = Button.new()
	_repair_button.name = "RepairAll"
	_repair_button.focus_mode = Control.FOCUS_ALL
	_repair_button.flat = true
	_repair_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_repair_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_repair_button.custom_minimum_size = Vector2(0.0, 28.0)
	_repair_button.clip_text = true
	_repair_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_repair_button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_apply_button_chrome(_repair_button, Design.BUTTON_GHOST)
	_repair_button.pressed.connect(_on_repair_pressed)
	add_child(_repair_button)

	_sort_button = _make_action_button("Sort: Default", "MaintenanceSort")
	_sort_button.custom_minimum_size = Vector2(0.0, 26.0)
	_sort_button.pressed.connect(_on_sort_pressed)
	add_child(_sort_button)

	_action_bar = HBoxContainer.new()
	_action_bar.name = "MaintenanceActions"
	_action_bar.add_theme_constant_override("separation", 6)
	_action_bar.visible = false
	add_child(_action_bar)

	_copy_button = _make_action_button("Copy", "MaintenanceCopy")
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export TSV", "MaintenanceExport")
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_status = Label.new()
	_status.name = "MaintenanceStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	Design.set_color_role(_status, &"font_color", CONFIRM_ROLE)
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.visible = false
	add_child(_status)

	_live = Label.new()
	_live.name = "MaintenanceA11y"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.clip_text = true
	_live.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	_confirm_box = VBoxContainer.new()
	_confirm_box.name = "MaintenanceConfirm"
	_confirm_box.visible = false
	_confirm_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_confirm_box.add_theme_constant_override("separation", 4)
	add_child(_confirm_box)

	_confirm_label = Label.new()
	_confirm_label.name = "ConfirmLabel"
	_confirm_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_confirm_label, &"font_color", CONFIRM_ROLE)
	_confirm_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_confirm_label.focus_mode = Control.FOCUS_NONE
	_confirm_box.add_child(_confirm_label)

	_confirm_row = HBoxContainer.new()
	_confirm_row.name = "ConfirmButtons"
	_confirm_row.add_theme_constant_override("separation", 6)
	_confirm_box.add_child(_confirm_row)

	_confirm_button = _make_confirm_button("ConfirmRepairAll")
	_confirm_button.pressed.connect(_on_confirm_pressed)
	_confirm_row.add_child(_confirm_button)

	_cancel_button = _make_confirm_button("CancelRepairAll")
	_cancel_button.pressed.connect(_on_cancel_pressed)
	_confirm_row.add_child(_cancel_button)

	# Numeric preview/confirm/status lines stay explicitly LTR while the
	# section mirrors as a unit (docs/16 §11c).
	for label in [
		_eligible_label, _cost_label, _skips_label, _reason_label, _status,
		_live, _confirm_label,
	]:
		(label as Control).text_direction = Control.TEXT_DIRECTION_LTR

	_refresh_labels()


func _ready() -> void:
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)
	_wire_focus_ring()
	_update_action_availability()


## Re-resolve every recorded semantic role from the active theme mode. The
## dashboard panels live under the HUD CanvasLayer, outside the root theme's
## reach; visual only and safe to call repeatedly.
func apply_theme() -> void:
	Design.replay_roles(self)


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and _action_bar != null:
		_update_action_availability()


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_labels()
	_apply_state()


## Rewrite labels and controls from one `world_repair_all_preview()` payload.
## Returns the parsed state for the caller and the smoke.
func refresh(data: Dictionary) -> Dictionary:
	_state = data.duplicate(true) if data is Dictionary else {}
	_available = bool(_state.get("ok", false))
	var skips = _state.get("skips", {})
	if not (skips is Dictionary):
		skips = {}
	if _available:
		_count = int(_state.get("count", _state.get("eligible", 0)))
		_cost = float(_state.get("cost", _state.get("total_cost", 0.0)))
		_can_repair = bool(_state.get("can_repair", false))
		_skip_full = int((skips as Dictionary).get("at_full_condition", 0))
		_skip_not_complete = int((skips as Dictionary).get("not_complete", 0))
		_code = str(_state.get("code", ""))
	else:
		_count = 0
		_cost = 0.0
		_can_repair = false
		_skip_full = 0
		_skip_not_complete = 0
		_code = str(_state.get("error_code", _state.get("code", "unknown")))
	_apply_state()
	return _snapshot()


func reveal() -> void:
	# Session-only presentation sort: every dashboard open starts at Default,
	# which keeps the historical item order (placement id ascending).
	_sort_mode = SORT_DEFAULT
	_refresh_sort_label()
	_reveal_tween = UiMotion.fade_in(self, REVEAL_SECONDS)
	_last_reveal_instant = UiMotion.duration(REVEAL_SECONDS) <= 0.0
	if _last_reveal_instant:
		modulate.a = 1.0
	_update_action_availability()


func last_reveal_instant() -> bool:
	return _last_reveal_instant


# --- smoke / integration interface -----------------------------------------

func title_text() -> String:
	return _title.text if _title != null else ""


func eligible_count_text() -> String:
	return _eligible_label.text if _eligible_label != null else ""


func cost_text() -> String:
	return _cost_label.text if _cost_label != null else ""


func skips_text() -> String:
	return _skips_label.text if _skips_label != null else ""


func reason_text() -> String:
	return _reason_label.text if _reason_label != null and _reason_label.visible else ""


func repair_button_text() -> String:
	return _repair_button.text if _repair_button != null else ""


func repair_button_enabled() -> bool:
	return _repair_button != null and not _repair_button.disabled


func confirm_open() -> bool:
	return _confirm_open and _confirm_box != null and _confirm_box.visible


func confirm_text() -> String:
	if not confirm_open():
		return ""
	return _confirm_label.text if _confirm_label != null else ""


func confirm_button_text() -> String:
	return _confirm_button.text if _confirm_button != null else ""


func cancel_button_text() -> String:
	return _cancel_button.text if _cancel_button != null else ""


func focus_first() -> bool:
	if focus_repair():
		return true
	return focus_actions_first()


func focus_repair() -> bool:
	if _repair_button == null or not _repair_button.is_visible_in_tree():
		return false
	if _repair_button.disabled:
		return false
	_repair_button.grab_focus()
	return _repair_button.has_focus()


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


func focus_sort_available() -> bool:
	return _sort_button != null and _sort_button.is_visible_in_tree() \
		and not _sort_button.disabled


func focus_sort() -> bool:
	if not focus_sort_available():
		return false
	_sort_button.grab_focus()
	return _sort_button.has_focus()


func has_sort_focus() -> bool:
	return _sort_button != null and _sort_button.has_focus()


func focus_actions_first() -> bool:
	if focus_copy():
		return true
	return focus_export()


func has_action_focus() -> bool:
	if _sort_button != null and _sort_button.has_focus():
		return true
	if _copy_button != null and _copy_button.has_focus():
		return true
	return _export_button != null and _export_button.has_focus()


func focused_action() -> String:
	if _sort_button != null and _sort_button.has_focus():
		return "sort"
	if _copy_button != null and _copy_button.has_focus():
		return "copy"
	if _export_button != null and _export_button.has_focus():
		return "export"
	return ""


func has_control_focus() -> bool:
	if _repair_button != null and _repair_button.has_focus():
		return true
	if has_action_focus():
		return true
	if _confirm_open:
		if _confirm_button != null and _confirm_button.has_focus():
			return true
		if _cancel_button != null and _cancel_button.has_focus():
			return true
	return false


func focused_control_id() -> String:
	if _repair_button != null and _repair_button.has_focus():
		return "repair"
	if _sort_button != null and _sort_button.has_focus():
		return "sort"
	if _copy_button != null and _copy_button.has_focus():
		return "copy"
	if _export_button != null and _export_button.has_focus():
		return "export"
	if _confirm_open:
		if _confirm_button != null and _confirm_button.has_focus():
			return "confirm"
		if _cancel_button != null and _cancel_button.has_focus():
			return "cancel"
	return ""


func press_repair_all() -> bool:
	if not _can_repair or _repair_button == null or _repair_button.disabled:
		return false
	_on_repair_pressed()
	return confirm_open()


func confirm_repair_all() -> bool:
	if not confirm_open():
		return false
	_on_confirm_pressed()
	return true


func cancel_repair_all() -> bool:
	if not _confirm_open:
		return false
	_on_cancel_pressed()
	return not _confirm_open


## Cancel an open confirmation and restore focus to Repair all. Returns true
## only when a confirmation owned the Esc/B press.
func cancel_confirm() -> bool:
	if not _confirm_open:
		return false
	_on_cancel_pressed()
	return true


## Drop a confirmation without moving focus (dashboard close / stale state).
func dismiss_confirm() -> void:
	_reset_confirm()


func handle_accept() -> bool:
	if not has_control_focus():
		return false
	return handle_pad("ui_accept")


## Handle the pad actions the section owns while its controls have focus.
## Up/Down cross-section movement is owned by the world; Cancel when no
## confirmation is open falls through so B closes the dashboard normally.
func handle_pad(action: String) -> bool:
	if is_layout_rtl():
		if action == "ui_left":
			action = "ui_right"
		elif action == "ui_right":
			action = "ui_left"
	if _confirm_open:
		match action:
			"ui_left", "ui_up":
				_cancel_button.grab_focus()
				return true
			"ui_right", "ui_down":
				_confirm_button.grab_focus()
				return true
			"ui_accept":
				if _cancel_button.has_focus():
					_on_cancel_pressed()
				elif _confirm_button.has_focus():
					_on_confirm_pressed()
				return true
			"ui_cancel":
				_on_cancel_pressed()
				return true
		return false
	if has_action_focus():
		match action:
			"ui_left":
				if has_sort_focus():
					return cycle_sort(-1)
				_switch_action(-1)
				return true
			"ui_right":
				if has_sort_focus():
					return cycle_sort(1)
				_switch_action(1)
				return true
			"ui_accept":
				if has_sort_focus():
					return cycle_sort(1)
				_activate_action()
				return true
			"ui_up":
				return focus_repair()
			"ui_down":
				if has_sort_focus():
					return focus_copy()
		return false
	if action == "ui_left" or action == "ui_right":
		return _repair_button != null and _repair_button.has_focus()
	if action == "ui_accept":
		if _repair_button != null and _repair_button.has_focus():
			if not _repair_button.disabled:
				_on_repair_pressed()
			return true
	return false


## Keyboard path for focused Copy/Export controls and Ctrl+C. Repair all and
## its confirmation keep their existing Enter/Esc/B/pad semantics.
func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if is_layout_rtl():
		if code == KEY_LEFT:
			code = KEY_RIGHT
		elif code == KEY_RIGHT:
			code = KEY_LEFT
	if ctrl and not shift and code == KEY_C:
		copy_maintenance()
		return true
	if has_action_focus():
		if not shift and code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
			if has_sort_focus():
				return cycle_sort(1)
			_activate_action()
			return true
		if not shift and not ctrl and code == KEY_LEFT:
			if has_sort_focus():
				return cycle_sort(-1)
			_switch_action(-1)
			return true
		if not shift and not ctrl and code == KEY_RIGHT:
			if has_sort_focus():
				return cycle_sort(1)
			_switch_action(1)
			return true
	return false


func accessibility_snapshot() -> Dictionary:
	return {
		"copy": _copy_button.accessibility_name if _copy_button != null else "",
		"copy_desc": (
			_copy_button.accessibility_description
			if _copy_button != null else ""),
		"export": (
			_export_button.accessibility_name if _export_button != null else ""),
		"export_desc": (
			_export_button.accessibility_description
			if _export_button != null else ""),
		"status": (
			_status.accessibility_name if _status != null else ""),
		"status_desc": (
			_status.accessibility_description if _status != null else ""),
		"live": _live.accessibility_description if _live != null else "",
		"live_name": (
			_live.accessibility_name if _live != null else ""),
		"live_level": int(_live.accessibility_live) if _live != null else 0,
		"title": {
			"name": accessibility_name,
			"description": accessibility_description,
		},
		"eligible": {
			"name": _eligible_label.accessibility_name if _eligible_label != null else "",
			"description": (
				_eligible_label.accessibility_description
				if _eligible_label != null else ""),
		},
		"cost": {
			"name": _cost_label.accessibility_name if _cost_label != null else "",
			"description": (
				_cost_label.accessibility_description if _cost_label != null else ""),
		},
		"skips": {
			"name": _skips_label.accessibility_name if _skips_label != null else "",
			"description": (
				_skips_label.accessibility_description if _skips_label != null else ""),
		},
		"reason": {
			"name": _reason_label.accessibility_name if _reason_label != null else "",
			"description": (
				_reason_label.accessibility_description if _reason_label != null else ""),
		},
		"button": {
			"text": repair_button_text(),
			"name": _repair_button.accessibility_name if _repair_button != null else "",
			"description": (
				_repair_button.accessibility_description if _repair_button != null else ""),
		},
		"confirm": {
			"open": confirm_open(),
			"text": confirm_text(),
			"label": {
				"name": _confirm_label.accessibility_name if _confirm_label != null else "",
				"description": (
					_confirm_label.accessibility_description
					if _confirm_label != null else ""),
			},
			"confirm_button": {
				"text": confirm_button_text(),
				"name": (
					_confirm_button.accessibility_name
					if _confirm_button != null else ""),
				"description": (
					_confirm_button.accessibility_description
					if _confirm_button != null else ""),
			},
			"cancel_button": {
				"text": cancel_button_text(),
				"name": (
					_cancel_button.accessibility_name
					if _cancel_button != null else ""),
				"description": (
					_cancel_button.accessibility_description
					if _cancel_button != null else ""),
			},
		},
	}


# --- state application -----------------------------------------------------

func _refresh_labels() -> void:
	accessibility_name = _t("base.ui.maintenance.a11y.title", "Maintenance")
	accessibility_description = _clip(
		_t(
			"base.ui.maintenance.a11y.description",
			"Batch repair for completed damaged buildings. Total cost is charged once."),
		A11Y_DESCRIPTION_LIMIT)
	if _title != null:
		_title.text = _t("base.ui.maintenance.title", "Maintenance")
		_title.accessibility_name = _clip(_title.text, A11Y_NAME_LIMIT)
		_title.accessibility_description = _clip(_title.text, A11Y_DESCRIPTION_LIMIT)
	if _confirm_button != null:
		_confirm_button.text = _t(
			"base.ui.maintenance.confirm_button", "Confirm repair")
	if _cancel_button != null:
		_cancel_button.text = _t(
			"base.ui.maintenance.cancel_button", "Cancel")
	if _copy_button != null:
		_copy_button.text = _t("base.ui.maintenance.copy", "Copy")
		_copy_button.accessibility_name = _clip(
			_copy_button.text, A11Y_NAME_LIMIT)
		_copy_button.accessibility_description = _clip(
			_t(
				"base.ui.maintenance.copy_desc",
				"Copy the maintenance repair preview as TSV."),
			A11Y_DESCRIPTION_LIMIT)
	if _export_button != null:
		_export_button.text = _t(
			"base.ui.maintenance.export", "Export TSV")
		_export_button.accessibility_name = _clip(
			_export_button.text, A11Y_NAME_LIMIT)
		_export_button.accessibility_description = _clip(
			_t(
				"base.ui.maintenance.export_desc",
				"Save the maintenance repair preview as a TSV file."),
			A11Y_DESCRIPTION_LIMIT)
	if _live != null:
		_live.accessibility_name = _clip(
			_t(
				"base.ui.maintenance.a11y.live",
				"Maintenance announcements"),
			A11Y_NAME_LIMIT)
		if _last_announcement.is_empty():
			_live.accessibility_description = _live.accessibility_name
	if _sort_button != null:
		_refresh_sort_label()


func _apply_state() -> void:
	if _title == null:
		return
	_refresh_labels()
	if _available:
		var count_text := _fmt_int(_count)
		var cost_text := _fmt_float(_cost, 2)
		_eligible_label.text = _t(
			"base.ui.maintenance.eligible",
			"Damaged buildings: {count}",
			{"count": count_text})
		_cost_label.text = _t(
			"base.ui.maintenance.cost",
			"Repair cost: {cost}",
			{"cost": cost_text})
		_skips_label.text = _t(
			"base.ui.maintenance.skips",
			"Skipped: {full} full condition · {not_complete} under construction",
			{
				"full": _fmt_int(_skip_full),
				"not_complete": _fmt_int(_skip_not_complete),
			})
	else:
		_eligible_label.text = NOT_AVAILABLE
		_cost_label.text = NOT_AVAILABLE
		_skips_label.text = NOT_AVAILABLE
	for label in [_eligible_label, _cost_label, _skips_label]:
		label.visible = true
		label.accessibility_name = _clip(label.text, A11Y_NAME_LIMIT)
		label.accessibility_description = _clip(label.text, A11Y_DESCRIPTION_LIMIT)

	var reason := "" if _can_repair else _reason_text_for(_code)
	_reason_label.text = reason
	_reason_label.visible = reason != ""
	_reason_label.accessibility_name = _clip(reason, A11Y_NAME_LIMIT)
	_reason_label.accessibility_description = _clip(reason, A11Y_DESCRIPTION_LIMIT)

	if _repair_button != null:
		_repair_button.disabled = not _can_repair
		if _available and _count > 0:
			var cost_text := _fmt_float(_cost, 2)
			_repair_button.text = _t(
				"base.ui.maintenance.button",
				"Repair all · {cost}",
				{"cost": cost_text})
			_repair_button.accessibility_name = _clip(
				_t(
					"base.ui.maintenance.a11y.button",
					"Repair all damaged buildings: {count} for {cost}",
					{"count": _fmt_int(_count), "cost": cost_text}),
				A11Y_NAME_LIMIT)
		else:
			_repair_button.text = _t(
				"base.ui.maintenance.button_idle", "Repair all")
			_repair_button.accessibility_name = _clip(
				_t(
					"base.ui.maintenance.a11y.button_idle",
					"Repair all: no eligible buildings"),
				A11Y_NAME_LIMIT)
		var description := reason if reason != "" else _t(
			"base.ui.maintenance.a11y.description",
			"Batch repair for completed damaged buildings. Total cost is charged once.")
		_repair_button.accessibility_description = _clip(
			description, A11Y_DESCRIPTION_LIMIT)

	_update_action_availability()
	if _confirm_open:
		if not _can_repair:
			_reset_confirm()
		else:
			_apply_confirm()


func _apply_confirm() -> void:
	_confirm_count = _count
	_confirm_cost = _cost
	var count_text := _fmt_int(_confirm_count)
	var cost_text := _fmt_float(_confirm_cost, 2)
	var params := {"count": count_text, "cost": cost_text}
	_confirm_label.text = _t(
		"base.ui.maintenance.confirm",
		"Repair {count} buildings for {cost}?",
		params)
	_confirm_label.accessibility_name = _clip(_confirm_label.text, A11Y_NAME_LIMIT)
	_confirm_label.accessibility_description = _clip(
		_t(
			"base.ui.maintenance.a11y.confirm",
			"Repair {count} buildings for {cost}? Confirm to charge once.",
			params),
		A11Y_DESCRIPTION_LIMIT)
	_confirm_button.text = _t(
		"base.ui.maintenance.confirm_button", "Confirm repair")
	_confirm_button.accessibility_name = _clip(_confirm_button.text, A11Y_NAME_LIMIT)
	_confirm_button.accessibility_description = _clip(
		_t(
			"base.ui.maintenance.a11y.confirm",
			"Repair {count} buildings for {cost}? Confirm to charge once.",
			params),
		A11Y_DESCRIPTION_LIMIT)
	_cancel_button.text = _t(
		"base.ui.maintenance.cancel_button", "Cancel")
	_cancel_button.accessibility_name = _clip(_cancel_button.text, A11Y_NAME_LIMIT)
	_cancel_button.accessibility_description = _clip(
		_t(
			"base.ui.maintenance.a11y.cancel",
			"Cancel repair and return to Repair all."),
		A11Y_DESCRIPTION_LIMIT)


func _reset_confirm() -> void:
	_confirm_open = false
	if _confirm_box != null:
		_confirm_box.visible = false
		_reveal_settle_confirm()


func _on_repair_pressed() -> void:
	if not _can_repair:
		return
	_confirm_open = true
	_confirm_box.visible = true
	_apply_confirm()
	_confirm_tween = UiMotion.fade_in(_confirm_box, REVEAL_SECONDS)
	_last_reveal_instant = UiMotion.duration(REVEAL_SECONDS) <= 0.0
	if _last_reveal_instant:
		_confirm_box.modulate.a = 1.0
	# Safe default: focus Cancel so a stray A/Enter cannot confirm a batch
	# charge. Confirm is one D-pad Right / Tab away.
	_cancel_button.grab_focus()


func _on_cancel_pressed() -> void:
	_reset_confirm()
	if _repair_button != null and not _repair_button.disabled \
			and _repair_button.is_visible_in_tree():
		_repair_button.grab_focus()


func _on_confirm_pressed() -> void:
	if not _confirm_open:
		return
	if not _can_repair:
		_reset_confirm()
		return
	_reset_confirm()
	repair_all_requested.emit()
	if _repair_button != null and not _repair_button.disabled \
			and _repair_button.is_visible_in_tree():
		_repair_button.grab_focus()
	elif _repair_button != null and _repair_button.has_focus():
		_repair_button.release_focus()


func _reason_text_for(code: String) -> String:
	match code:
		"insufficient_funds":
			return _t("base.ui.maintenance.reason.insufficient_funds", "Not enough funds.")
		"at_full_condition":
			return _t(
				"base.ui.maintenance.reason.at_full_condition",
				"All completed buildings are in full condition.")
		"not_complete":
			return _t(
				"base.ui.maintenance.reason.not_complete",
				"Buildings are still under construction.")
		"treasury_closed":
			return _t(
				"base.ui.maintenance.reason.treasury_closed", "Treasury unavailable.")
		"no_world":
			return _t("base.ui.maintenance.reason.no_world", "No city yet.")
		_:
			if code == "":
				return ""
			return _t("base.ui.maintenance.reason.unknown", "Repair unavailable.")


func _snapshot() -> Dictionary:
	return {
		"available": _available,
		"count": _count,
		"cost": _cost,
		"skips": {
			"at_full_condition": _skip_full,
			"not_complete": _skip_not_complete,
		},
		"can_repair": _can_repair,
		"code": _code,
		"confirm_open": _confirm_open,
		"confirm_count": _confirm_count,
		"confirm_cost": _confirm_cost,
	}


# --- copy / export ---------------------------------------------------------

func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func state() -> Dictionary:
	return _snapshot()


func actions_visible() -> bool:
	return _action_bar != null and _action_bar.visible \
		and is_visible_in_tree() \
		and _copy_button != null and _copy_button.visible \
		and not _copy_button.disabled \
		and _export_button != null and _export_button.visible \
		and not _export_button.disabled


func status_text() -> String:
	return _status_text


func status_visible() -> bool:
	return _status != null and _status.visible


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


func copy_requests() -> int:
	return _copy_requests


func export_requests() -> int:
	return _export_requests


func announce_count() -> int:
	return _announce_count


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func live_region() -> Label:
	return _live


func sort_mode() -> String:
	return _sort_mode


func sort_mode_ids() -> Array:
	return SORT_ORDER.duplicate()


func sort_button() -> Button:
	return _sort_button


func sort_text() -> String:
	return _sort_button.text if _sort_button != null else ""


func sort_a11y_name() -> String:
	return str(_sort_button.accessibility_name) if _sort_button != null else ""


func sort_a11y_description() -> String:
	return str(_sort_button.accessibility_description) if _sort_button != null else ""


## Cycle the session-only item sort mode: Default -> Cost -> Condition ->
## Name. Keeps focus on the sort control and announces politely. Empty,
## unavailable, hidden (photo/dashboard closed), and disabled states refuse
## without changing the mode.
func cycle_sort(step: int = 1) -> bool:
	if not _sort_available():
		return false
	var current := maxi(0, SORT_ORDER.find(_sort_mode))
	_sort_mode = str(SORT_ORDER[posmod(current + step, SORT_ORDER.size())])
	_after_sort_change(true)
	return true


## Select a known sort mode directly (tests and callers that already know the
## deterministic choice). Unknown codes are refused; empty means Default.
func select_sort(mode: String, announce_change: bool = true) -> bool:
	if not _sort_available():
		return false
	var normalized := str(mode).strip_edges().to_lower()
	if normalized.is_empty():
		normalized = SORT_DEFAULT
	if not SORT_ORDER.has(normalized):
		return false
	_sort_mode = normalized
	_after_sort_change(announce_change)
	return true


func set_sort_mode(mode: String, announce_change: bool = true) -> bool:
	return select_sort(mode, announce_change)


## Reset the session sort to Default without touching focus.
func reset_sort(announce_change: bool = false) -> void:
	_sort_mode = SORT_DEFAULT
	_refresh_sort_label()
	if announce_change and _available and is_visible_in_tree():
		_announce(_sort_announcement(), "sort")


## Item ids in the active sort order (-1 for a missing id). Default is the
## historical export order: placement id ascending, input order tie, missing
## ids last.
func ordered_item_ids() -> Array:
	var ids: Array = []
	for entry in _ordered_item_entries():
		var item: Dictionary = entry.get("item", {})
		var id_value = _int_or_null(item.get("id", null))
		ids.append(int(id_value) if id_value != null else -1)
	return ids


## Item names in the active sort order (empty string when the item has none).
func ordered_item_names() -> Array:
	var names: Array = []
	for entry in _ordered_item_entries():
		names.append(_item_name(entry.get("item", {})))
	return names


func action_focus_neighbors_ok() -> bool:
	if _copy_button == null or _export_button == null \
			or _sort_button == null:
		return false
	for button in [_copy_button, _export_button, _sort_button]:
		if not button.has_theme_stylebox_override("focus"):
			return false
		if button.focus_mode != Control.FOCUS_ALL:
			return false
		if button.focus_neighbor_left.is_empty() \
				or button.focus_neighbor_right.is_empty() \
				or button.focus_neighbor_top.is_empty() \
				or button.focus_neighbor_bottom.is_empty():
			return false
	return true


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds so oversize refusal is reachable without a
## synthetic model; non-positive values restore the shipped constants.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(export_filename())


func _has_preview_data() -> bool:
	if not _available:
		return false
	var count_value = null
	if _state.has("count"):
		count_value = _int_or_null(_state.get("count"))
	if count_value == null and _state.has("eligible"):
		count_value = _int_or_null(_state.get("eligible"))
	if count_value != null:
		return int(count_value) > 0
	var items_value = _state.get("items", null)
	if items_value is Array:
		return not (items_value as Array).is_empty()
	return false


func _missing_status() -> String:
	if not _available:
		return "unavailable"
	if not _has_preview_data():
		return "empty"
	if not is_visible_in_tree():
		return "closed"
	return ""


func _missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	if status == "empty":
		return _t(
			"base.ui.maintenance.copy_empty" if is_copy
			else "base.ui.maintenance.export_empty",
			"No eligible maintenance buildings to copy." if is_copy
			else "No eligible maintenance buildings to export."
		)
	if status == "closed":
		return _t(
			"base.ui.maintenance.copy_closed" if is_copy
			else "base.ui.maintenance.export_closed",
			"Maintenance panel closed; nothing to copy." if is_copy
			else "Maintenance panel closed; nothing to export."
		)
	return _t(
		"base.ui.maintenance.copy_unavailable" if is_copy
		else "base.ui.maintenance.export_unavailable",
		"Maintenance preview unavailable; nothing to copy." if is_copy
		else "Maintenance preview unavailable; nothing to export."
	)


func export_columns() -> Array:
	return [
		_t("base.ui.maintenance.export.column.section", "Section"),
		_t("base.ui.maintenance.export.column.id", "ID"),
		_t("base.ui.maintenance.export.column.field", "Field"),
		_t("base.ui.maintenance.export.column.value", "Value"),
		_t("base.ui.maintenance.export.column.missing", "Missing"),
	]


func _missing_export(key: String, fallback: String) -> String:
	if not _available:
		return _t(
			"base.ui.maintenance.export.missing.unavailable",
			"Preview unavailable.")
	return _t("base.ui.maintenance.export.missing." + key, fallback)


func _export_add(
		rows: Array, section: String, id_text: String, field: String,
		value: String, missing: String = "") -> void:
	rows.append([section, id_text, field, value, missing])


func _export_flag(
		field_key: String, value_key: String, value_fallback: String,
		missing_key: String, missing_fallback: String) -> Dictionary:
	if not _available:
		return {
			"value": DASH,
			"missing": _missing_export("unavailable", "Preview unavailable."),
		}
	if not _state.has(field_key) or _state.get(field_key) == null:
		return {
			"value": DASH,
			"missing": _missing_export(missing_key, missing_fallback),
		}
	var value = _bool_or_null(_state.get(field_key))
	if value == null:
		return {
			"value": DASH,
			"missing": _missing_export(missing_key, missing_fallback),
		}
	return {
		"value": _t(value_key, value_fallback) if bool(value)
			else _t("base.ui.maintenance.export.value.no", "No"),
		"missing": "",
	}


func _export_int_value(
		keys: Array, missing_key: String, missing_fallback: String) -> Dictionary:
	if not _available:
		return {
			"value": DASH,
			"missing": _missing_export("unavailable", "Preview unavailable."),
		}
	for key in keys:
		if _state.has(key) and _state.get(key) != null:
			var value = _int_or_null(_state.get(key))
			if value != null:
				return {"value": _fmt_int(int(value)), "missing": ""}
			break
	return {
		"value": DASH,
		"missing": _missing_export(missing_key, missing_fallback),
	}


func _export_float_value(
		keys: Array, missing_key: String, missing_fallback: String) -> Dictionary:
	if not _available:
		return {
			"value": DASH,
			"missing": _missing_export("unavailable", "Preview unavailable."),
		}
	for key in keys:
		if _state.has(key) and _state.get(key) != null:
			var value = _number_or_null(_state.get(key))
			if value != null:
				return {"value": _fmt_float(float(value), 2), "missing": ""}
			break
	return {
		"value": DASH,
		"missing": _missing_export(missing_key, missing_fallback),
	}


func _export_skip_count(key: String) -> Dictionary:
	if not _available:
		return {
			"value": DASH,
			"missing": _missing_export("unavailable", "Preview unavailable."),
		}
	var skips_value = _state.get("skips", null)
	if not (skips_value is Dictionary):
		return {
			"value": DASH,
			"missing": _missing_export(
				"skip_count", "Skip count not provided."),
		}
	var skips: Dictionary = skips_value
	if not skips.has(key) or skips.get(key) == null:
		return {
			"value": DASH,
			"missing": _missing_export(
				"skip_count", "Skip count not provided."),
		}
	var value = _int_or_null(skips.get(key))
	if value == null:
		return {
			"value": DASH,
			"missing": _missing_export(
				"skip_count", "Skip count not provided."),
		}
	return {"value": _fmt_int(int(value)), "missing": ""}


func _item_sort_less(a, b) -> bool:
	var item_a: Dictionary = a.get("item", {})
	var item_b: Dictionary = b.get("item", {})
	var id_a = _int_or_null(item_a.get("id", null))
	var id_b = _int_or_null(item_b.get("id", null))
	var valid_a := id_a != null
	var valid_b := id_b != null
	if valid_a != valid_b:
		return valid_a
	if valid_a and int(id_a) != int(id_b):
		return int(id_a) < int(id_b)
	return int(a.get("order", 0)) < int(b.get("order", 0))


func _item_name(item: Dictionary) -> String:
	var raw = item.get("name", null)
	if raw is String:
		return str(raw).strip_edges()
	return ""


## Same condition source as the export rows: `condition_before` first, then
## the legacy `condition`; invalid/non-finite values are unavailable.
func _item_condition(item: Dictionary) -> Variant:
	var value = null
	if item.has("condition_before"):
		value = _number_or_null(item.get("condition_before"))
	if value == null and item.has("condition"):
		value = _number_or_null(item.get("condition"))
	return value


## Case-insensitive natural comparison: digit runs compare numerically, so
## "Depot 2" sorts before "Depot 10". Returns -1, 0, or 1.
func _natural_compare(a: String, b: String) -> int:
	var left := a.to_lower()
	var right := b.to_lower()
	var i := 0
	var j := 0
	while i < left.length() and j < right.length():
		var ch_a := left.substr(i, 1)
		var ch_b := right.substr(j, 1)
		if ch_a.is_valid_int() and ch_b.is_valid_int():
			var start_a := i
			while i < left.length() and left.substr(i, 1).is_valid_int():
				i += 1
			var start_b := j
			while j < right.length() and right.substr(j, 1).is_valid_int():
				j += 1
			var digits_a := left.substr(start_a, i - start_a).lstrip("0")
			var digits_b := right.substr(start_b, j - start_b).lstrip("0")
			if digits_a.length() != digits_b.length():
				return -1 if digits_a.length() < digits_b.length() else 1
			if digits_a != digits_b:
				return -1 if digits_a < digits_b else 1
			continue
		if ch_a != ch_b:
			return -1 if ch_a < ch_b else 1
		i += 1
		j += 1
	if i < left.length():
		return 1
	if j < right.length():
		return -1
	return 0


## Deterministic non-Default ordering (placement id ascending is always the
## final tie-breaker through `_item_sort_less`):
##   Cost      - repair cost descending; unavailable costs last.
##   Condition - condition ascending (worst first); unavailable last.
##   Name      - natural case-insensitive name ascending; empty names last.
func _entry_sort_less(a, b) -> bool:
	var item_a: Dictionary = a.get("item", {})
	var item_b: Dictionary = b.get("item", {})
	match _sort_mode:
		SORT_COST:
			var cost_a = _number_or_null(item_a.get("cost", null))
			var cost_b = _number_or_null(item_b.get("cost", null))
			var cost_valid_a := cost_a != null
			var cost_valid_b := cost_b != null
			if cost_valid_a != cost_valid_b:
				return cost_valid_a
			if cost_valid_a and float(cost_a) != float(cost_b):
				return float(cost_a) > float(cost_b)
		SORT_CONDITION:
			var cond_a = _item_condition(item_a)
			var cond_b = _item_condition(item_b)
			var cond_valid_a := cond_a != null
			var cond_valid_b := cond_b != null
			if cond_valid_a != cond_valid_b:
				return cond_valid_a
			if cond_valid_a and float(cond_a) != float(cond_b):
				return float(cond_a) < float(cond_b)
		SORT_NAME:
			var name_a := _item_name(item_a)
			var name_b := _item_name(item_b)
			var name_has_a := not name_a.is_empty()
			var name_has_b := not name_b.is_empty()
			if name_has_a != name_has_b:
				return name_has_a
			if name_has_a:
				var compared := _natural_compare(name_a, name_b)
				if compared != 0:
					return compared < 0
	return _item_sort_less(a, b)


func _item_count() -> int:
	var items_value = _state.get("items", null)
	if not _available or not (items_value is Array):
		return 0
	var total := 0
	for raw in items_value:
		if raw is Dictionary:
			total += 1
	return total


## One ordered item list for every consumer (display cap, a11y labels, Copy,
## Export). Default is the historical export order; other modes sort after the
## bridge's eligibility filter and before any cap.
func _ordered_item_entries() -> Array:
	var entries: Array = []
	var items_value = _state.get("items", null)
	if _available and items_value is Array:
		var order := 0
		for raw in items_value:
			if raw is Dictionary:
				entries.append({"item": raw, "order": order})
			order += 1
		if _sort_mode == SORT_DEFAULT:
			entries.sort_custom(_item_sort_less)
		else:
			entries.sort_custom(_entry_sort_less)
	return entries


## All modeled maintenance preview fields as deterministic localized TSV rows.
## Summary metrics come first in a fixed schema order, then every eligible item
## ascending by placement id (input order tie; missing ids last) as its own
## Name / condition / cost rows, independent of any UI confirmation state.
## Missing or non-finite values stay `—` with a localized Missing reason.
func export_rows() -> Array:
	var rows: Array = []
	if not _has_preview_data():
		return rows
	var section_summary := _t(
		"base.ui.maintenance.export.section.summary", "Summary")
	var section_item := _t(
		"base.ui.maintenance.export.section.item", "Eligible building")

	_export_add(
		rows, section_summary, DASH,
		_t("base.ui.maintenance.export.field.availability", "Availability"),
		_t("base.ui.maintenance.export.value.available", "Available"))
	var found := _export_flag(
		"found", "base.ui.maintenance.export.value.yes", "Yes",
		"found", "Preview found state not provided.")
	_export_add(
		rows, section_summary, DASH,
		_t("base.ui.maintenance.export.field.found", "Preview found"),
		str(found["value"]), str(found["missing"]))
	var count_value := _export_int_value(
		["count", "eligible"], "count",
		"Eligible count not provided.")
	_export_add(
		rows, section_summary, DASH,
		_t("base.ui.maintenance.export.field.count", "Eligible buildings"),
		str(count_value["value"]), str(count_value["missing"]))
	var cost_value := _export_float_value(
		["cost", "total_cost"], "cost", "Total cost not provided.")
	_export_add(
		rows, section_summary, DASH,
		_t("base.ui.maintenance.export.field.cost", "Total repair cost"),
		str(cost_value["value"]), str(cost_value["missing"]))
	var can_repair := _export_flag(
		"can_repair", "base.ui.maintenance.export.value.yes", "Yes",
		"can_repair", "Repair eligibility not provided.")
	_export_add(
		rows, section_summary, DASH,
		_t(
			"base.ui.maintenance.export.field.can_repair",
			"Repair all available"),
		str(can_repair["value"]), str(can_repair["missing"]))

	var code_text := DASH
	var code_missing := ""
	if not _available:
		code_missing = _missing_export("unavailable", "Preview unavailable.")
	elif _state.has("code") or _state.has("error_code"):
		var raw_code = _state.get("code", _state.get("error_code", null))
		if raw_code == null:
			raw_code = ""
		code_text = str(raw_code)
		if code_text.strip_edges().is_empty():
			code_text = DASH
			if bool(_state.get("can_repair", false)):
				code_missing = _t(
					"base.ui.maintenance.export.missing.no_refusal",
					"No refusal.")
			else:
				code_missing = _missing_export(
					"code", "Refusal code not provided.")
	else:
		if not bool(_state.get("can_repair", false)):
			code_missing = _missing_export(
				"code", "Refusal code not provided.")
		else:
			code_missing = _missing_export("code", "Refusal code not provided.")
	_export_add(
		rows, section_summary, DASH,
		_t("base.ui.maintenance.export.field.code", "Refusal code"),
		code_text, code_missing)

	var reason_text := DASH
	var reason_missing := ""
	if not _available:
		reason_missing = _missing_export(
			"unavailable", "Preview unavailable.")
	elif code_text != DASH:
		reason_text = _reason_text_for(code_text)
		if reason_text.is_empty():
			reason_text = DASH
			reason_missing = _missing_export(
				"reason", "Refusal reason not provided.")
	else:
		if bool(_state.get("can_repair", false)) \
				and _state.has("code") \
				and str(_state.get("code", "")).strip_edges().is_empty():
			reason_missing = _t(
				"base.ui.maintenance.export.missing.no_refusal", "No refusal.")
		else:
			reason_missing = _missing_export(
				"reason", "Refusal reason not provided.")
	_export_add(
		rows, section_summary, DASH,
		_t("base.ui.maintenance.export.field.reason", "Refusal reason"),
		reason_text, reason_missing)

	var skipped_total := _export_int_value(
		["skipped"], "skipped", "Skip total not provided.")
	_export_add(
		rows, section_summary, DASH,
		_t("base.ui.maintenance.export.field.skipped_total", "Skipped total"),
		str(skipped_total["value"]), str(skipped_total["missing"]))
	var skip_full := _export_skip_count("at_full_condition")
	_export_add(
		rows, section_summary, DASH,
		_t(
			"base.ui.maintenance.export.field.skip_full",
			"Skipped: full condition"),
		str(skip_full["value"]), str(skip_full["missing"]))
	var skip_not_complete := _export_skip_count("not_complete")
	_export_add(
		rows, section_summary, DASH,
		_t(
			"base.ui.maintenance.export.field.skip_not_complete",
			"Skipped: under construction"),
		str(skip_not_complete["value"]), str(skip_not_complete["missing"]))
	var treasury_open := _export_flag(
		"treasury_open", "base.ui.maintenance.export.value.yes", "Yes",
		"treasury_open", "Treasury state not provided.")
	_export_add(
		rows, section_summary, DASH,
		_t("base.ui.maintenance.export.field.treasury_open", "Treasury open"),
		str(treasury_open["value"]), str(treasury_open["missing"]))
	var affordable := _export_flag(
		"affordable", "base.ui.maintenance.export.value.yes", "Yes",
		"affordable", "Affordability not provided.")
	_export_add(
		rows, section_summary, DASH,
		_t("base.ui.maintenance.export.field.affordable", "Affordable"),
		str(affordable["value"]), str(affordable["missing"]))
	var balance := _export_float_value(
		["balance"], "balance", "Treasury balance not provided.")
	_export_add(
		rows, section_summary, DASH,
		_t("base.ui.maintenance.export.field.balance", "Treasury balance"),
		str(balance["value"]), str(balance["missing"]))
	var income := _export_float_value(
		["monthly_income_gain"], "income_gain",
		"Monthly income gain not provided.")
	_export_add(
		rows, section_summary, DASH,
		_t(
			"base.ui.maintenance.export.field.monthly_income_gain",
			"Monthly income gain"),
		str(income["value"]), str(income["missing"]))

	var items_value = _state.get("items", null)
	var entries: Array = _ordered_item_entries()
	if _available and items_value is Array:
		var item_count := _fmt_int(entries.size())
		_export_add(
			rows, section_summary, DASH,
			_t(
				"base.ui.maintenance.export.field.item_count",
				"Eligible item count"),
			item_count)
	else:
		_export_add(
			rows, section_summary, DASH,
			_t(
				"base.ui.maintenance.export.field.item_count",
				"Eligible item count"),
			DASH,
			_missing_export(
				"items" if _available else "unavailable",
				"Eligible items not provided."
					if _available else "Preview unavailable."))

	for entry in entries:
		var item: Dictionary = entry["item"]
		var id_value = _int_or_null(item.get("id", null))
		var id_text := _fmt_int(int(id_value)) if id_value != null else DASH
		if id_value == null:
			_export_add(
				rows, section_item, DASH,
				_t("base.ui.maintenance.export.field.id", "Placement ID"),
				DASH,
				_missing_export("id", "Placement ID not provided."))
		var name_text := DASH
		var name_missing := ""
		var raw_name = item.get("name", null)
		if raw_name is String and not str(raw_name).strip_edges().is_empty():
			name_text = str(raw_name)
		else:
			name_missing = _missing_export(
				"name", "Building name not provided.")
		_export_add(
			rows, section_item, id_text,
			_t("base.ui.maintenance.export.field.item_name", "Name"),
			name_text, name_missing)
		var condition_text := DASH
		var condition_missing := ""
		var condition_value = null
		if item.has("condition_before"):
			condition_value = _number_or_null(item.get("condition_before"))
		if condition_value == null and item.has("condition"):
			condition_value = _number_or_null(item.get("condition"))
		if condition_value != null:
			condition_text = _fmt_int(int(roundf(float(condition_value) * 100.0))) + "%"
		else:
			condition_missing = _missing_export(
				"condition", "Condition not provided.")
		_export_add(
			rows, section_item, id_text,
			_t(
				"base.ui.maintenance.export.field.item_condition",
				"Condition before"),
			condition_text, condition_missing)
		var item_cost_text := DASH
		var item_cost_missing := ""
		var item_cost = _number_or_null(item.get("cost", null))
		if item_cost != null:
			item_cost_text = _fmt_float(float(item_cost), 2)
		else:
			item_cost_missing = _missing_export(
				"item_cost", "Item repair cost not provided.")
		_export_add(
			rows, section_item, id_text,
			_t("base.ui.maintenance.export.field.item_cost", "Repair cost"),
			item_cost_text, item_cost_missing)
	return rows


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes using
## standard double-quote escaping so column shape survives round trips.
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
	if not _has_preview_data():
		return ""
	var title := _title.text if _title != null else _t(
		"base.ui.maintenance.title", "Maintenance")
	var header := ""
	if _available:
		var count_value := _export_int_value(
			["count", "eligible"], "count",
			"Eligible count not provided.")
		var cost_value := _export_float_value(
			["cost", "total_cost"], "cost", "Total cost not provided.")
		header = _t(
			"base.ui.maintenance.export.summary_available",
			"{title} — Eligible buildings: {count} · Repair cost: {cost}",
			{
				"title": title,
				"count": str(count_value["value"]),
				"cost": str(cost_value["value"]),
			}
		)
	else:
		header = _t(
			"base.ui.maintenance.export.summary_unavailable",
			"{title} — Unavailable",
			{"title": title}
		)
	var lines: PackedStringArray = PackedStringArray()
	lines.append("# " + header.replace("\n", " "))
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	if not table.is_empty():
		lines.append(table)
	return "\n".join(lines) + "\n"


func export_within_bounds() -> bool:
	if not _has_preview_data():
		return false
	var rows := export_rows()
	if rows.is_empty() or rows.size() > _export_max_rows:
		return false
	return export_text().to_utf8_buffer().size() <= _export_max_bytes


func _write_clipboard(text: String) -> Dictionary:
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


## Record the full modeled maintenance preview as TSV in the clipboard
## (headless reports the unavailable clipboard instead of pretending it wrote).
## Unavailable/empty/closed states refuse with explicit status and no text.
func copy_maintenance() -> Dictionary:
	_copy_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"text": "",
		"clipboard": false,
		"written": false,
		"rows": 0,
		"filtered": false,
		"reason": "",
	}
	var missing_status := _missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["reason"] = missing_status
		_last_copy_result = result.duplicate(true)
		var missing_msg := _missing_message(missing_status, "copy")
		_set_status(missing_msg)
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
	_last_copy_result = result.duplicate(true)
	var msg: String
	if result["status"] == "copied":
		msg = _t(
			"base.ui.maintenance.copied",
			"Copied {rows} maintenance rows.",
			{"rows": _fmt_int(rows)}
		)
	else:
		msg = _t(
			"base.ui.maintenance.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} maintenance rows recorded.",
			{"rows": _fmt_int(rows)}
		)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled maintenance preview as deterministic TSV. Writes
## through a `.tmp` sibling plus rename so a partial file never appears under
## the final name. Unavailable/empty/closed/oversized panels refuse before any
## filesystem write. `path` overrides `user://exports/maintenance.tsv`.
func export_maintenance(path: String = "") -> Dictionary:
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
	var missing_status := _missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["error"] = missing_status
		_last_export_result = result.duplicate(true)
		var missing_msg := _missing_message(missing_status, "export")
		_set_status(missing_msg)
		_announce(missing_msg, "export")
		return result
	var rows := export_rows().size()
	result["rows"] = rows
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		_last_export_result = result.duplicate(true)
		var large_msg := _t(
			"base.ui.maintenance.export_too_large",
			"Maintenance preview too large to export."
		)
		_set_status(large_msg)
		_announce(large_msg, "export")
		return result
	var content := export_text()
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
		_last_export_result = result.duplicate(true)
		var failed_msg := _t(
			"base.ui.maintenance.export_failed",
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
	_last_export_result = result.duplicate(true)
	var msg := _t(
		"base.ui.maintenance.exported",
		"Exported {rows} maintenance rows to {file}.",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce(msg, "export")
	return result


func _on_copy_pressed() -> void:
	copy_maintenance()


func _on_export_pressed() -> void:
	export_maintenance()


func _sort_available() -> bool:
	if _sort_button == null or _sort_button.disabled:
		return false
	if not _available or not _has_preview_data() or _item_count() <= 0:
		return false
	return is_visible_in_tree()


func _on_sort_pressed() -> void:
	if _sort_button == null or _sort_button.disabled:
		return
	if not _sort_button.has_focus():
		_sort_button.grab_focus()
	cycle_sort(1)


func _after_sort_change(announce_change: bool) -> void:
	_refresh_sort_label()
	if announce_change:
		_announce(_sort_announcement(), "sort")


func _sort_mode_text(mode: String) -> String:
	match mode:
		SORT_COST:
			return _t("base.ui.maintenance.sort.cost", "Cost")
		SORT_CONDITION:
			return _t("base.ui.maintenance.sort.condition", "Condition")
		SORT_NAME:
			return _t("base.ui.maintenance.sort.name", "Name")
	return _t("base.ui.maintenance.sort.default", "Default")


func _refresh_sort_label() -> void:
	if _sort_button == null:
		return
	var mode_text := _sort_mode_text(_sort_mode)
	var count_text := _fmt_int(_item_count())
	_sort_button.text = _clip(
		_t(
			"base.ui.maintenance.sort.label",
			"Sort: {mode} ({count})",
			{"mode": mode_text, "count": count_text}),
		A11Y_NAME_LIMIT)
	_sort_button.accessibility_name = _clip(
		_t(
			"base.ui.maintenance.sort.a11y_name",
			"Sort maintenance items: {mode}, {count} eligible",
			{"mode": mode_text, "count": count_text}),
		A11Y_NAME_LIMIT)
	_sort_button.accessibility_description = _clip(
		_t(
			"base.ui.maintenance.sort.a11y_desc",
			"Press Enter, Space, A, Left, or Right to change the item sort order."),
		A11Y_DESCRIPTION_LIMIT)


func _sort_announcement() -> String:
	var mode_text := _sort_mode_text(_sort_mode)
	var count_text := _fmt_int(_item_count())
	if _item_count() <= 0:
		return _t(
			"base.ui.maintenance.sort.announce_empty",
			"Sorted by {mode}. No eligible buildings.",
			{"mode": mode_text})
	return _t(
		"base.ui.maintenance.sort.announce",
		"Sorted by {mode}. {count} eligible buildings.",
		{"mode": mode_text, "count": count_text})


func _switch_action(step: int) -> void:
	var actions: Array = [_copy_button, _export_button, _sort_button]
	var index := 0
	for i in actions.size():
		if actions[i] != null and (actions[i] as Button).has_focus():
			index = i
			break
	var next := posmod(index + step, actions.size())
	(actions[next] as Button).grab_focus()


func _activate_action() -> void:
	if _sort_button != null and _sort_button.has_focus():
		cycle_sort(1)
	elif _copy_button != null and _copy_button.has_focus():
		copy_maintenance()
	elif _export_button != null and _export_button.has_focus():
		export_maintenance()


func _update_action_availability() -> void:
	if _action_bar == null:
		return
	var populated := _has_preview_data()
	_action_bar.visible = populated
	var open := is_visible_in_tree()
	if _copy_button != null:
		_copy_button.disabled = not populated or not open
	if _export_button != null:
		_export_button.disabled = not populated or not open
	if _sort_button != null:
		_sort_button.disabled = not populated or not open \
			or _item_count() <= 0
	if (not populated or not open) and has_action_focus():
		if _copy_button != null and _copy_button.has_focus():
			_copy_button.release_focus()
		if _export_button != null and _export_button.has_focus():
			_export_button.release_focus()
		if _sort_button != null and _sort_button.has_focus():
			_sort_button.release_focus()


func _set_status(text: String) -> void:
	_status_text = _clip(text, A11Y_LIVE_LIMIT)
	if _status != null:
		_status.text = _status_text
		_status.visible = not _status_text.is_empty()
		_status.accessibility_name = _clip(_status_text, A11Y_NAME_LIMIT)
		_status.accessibility_description = _clip(
			_status_text, A11Y_DESCRIPTION_LIMIT)


func _announce(text: String, kind: String = "summary") -> void:
	var clipped := _clip(text, A11Y_NAME_LIMIT)
	_last_announcement = clipped
	_last_announcement_kind = kind
	_announce_count += 1
	if _live != null:
		_live.text = clipped
		_live.accessibility_name = _clip(
			_t(
				"base.ui.maintenance.a11y.live",
				"Maintenance announcements"),
			A11Y_NAME_LIMIT)
		_live.accessibility_description = clipped
		_live.accessibility_live = A11Y_LIVE_POLITE


func _make_action_button(fallback: String, node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = fallback
	button.focus_mode = Control.FOCUS_ALL
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.custom_minimum_size = Vector2(112.0, 28.0)
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_apply_button_chrome(button)
	button.accessibility_name = fallback
	button.accessibility_description = fallback
	return button


# --- widget helpers --------------------------------------------------------

func _make_detail_label(node_name: String) -> Label:
	var label := Label.new()
	label.name = node_name
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(label, &"font_color", DETAIL_ROLE)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.focus_mode = Control.FOCUS_NONE
	return label


func _make_confirm_button(node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.focus_mode = Control.FOCUS_ALL
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size = Vector2(0.0, 30.0)
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_apply_button_chrome(button)
	return button


func _apply_button_chrome(button: Button, kind: String = Design.BUTTON_SECONDARY) -> void:
	Design.set_refresh_role(button, "button_chrome", _render_button_chrome.bind(button, kind))
	_render_button_chrome(button, kind)


func _render_button_chrome(button: Button, kind: String) -> void:
	var styles := Design.button_styles(kind)
	for state in styles:
		button.add_theme_stylebox_override(state, styles[state])
	var colors := Design.button_colors(kind)
	for item in colors:
		button.add_theme_color_override(item, colors[item])


func _wire_focus_ring() -> void:
	if _repair_button != null:
		_repair_button.focus_neighbor_top = _repair_button.get_path()
		_repair_button.focus_neighbor_bottom = _repair_button.get_path()
	if _copy_button != null and _export_button != null:
		var action_top := _repair_button.get_path() if _repair_button != null \
			else _copy_button.get_path()
		if _sort_button != null:
			if is_layout_rtl():
				_copy_button.focus_neighbor_left = _export_button.get_path()
				_copy_button.focus_neighbor_right = _sort_button.get_path()
				_export_button.focus_neighbor_left = _sort_button.get_path()
				_export_button.focus_neighbor_right = _copy_button.get_path()
				_sort_button.focus_neighbor_left = _copy_button.get_path()
				_sort_button.focus_neighbor_right = _export_button.get_path()
			else:
				_copy_button.focus_neighbor_left = _sort_button.get_path()
				_copy_button.focus_neighbor_right = _export_button.get_path()
				_export_button.focus_neighbor_left = _copy_button.get_path()
				_export_button.focus_neighbor_right = _sort_button.get_path()
				_sort_button.focus_neighbor_left = _export_button.get_path()
				_sort_button.focus_neighbor_right = _copy_button.get_path()
			_sort_button.focus_neighbor_top = action_top
			_sort_button.focus_neighbor_bottom = _copy_button.get_path()
		else:
			_copy_button.focus_neighbor_left = _export_button.get_path()
			_copy_button.focus_neighbor_right = _export_button.get_path()
			_export_button.focus_neighbor_left = _copy_button.get_path()
			_export_button.focus_neighbor_right = _copy_button.get_path()
		_copy_button.focus_neighbor_top = action_top
		_copy_button.focus_neighbor_bottom = action_top
		_export_button.focus_neighbor_top = action_top
		_export_button.focus_neighbor_bottom = action_top
	if _confirm_button != null and _cancel_button != null:
		_confirm_button.focus_neighbor_left = _cancel_button.get_path()
		_confirm_button.focus_neighbor_right = _cancel_button.get_path()
		_cancel_button.focus_neighbor_left = _confirm_button.get_path()
		_cancel_button.focus_neighbor_right = _confirm_button.get_path()


func _reveal_settle_confirm() -> void:
	if _confirm_tween != null:
		UiMotion.cancel(_confirm_tween, _confirm_box, 1.0)
		_confirm_tween = null
	if _confirm_box != null:
		_confirm_box.modulate.a = 1.0


func _int_or_null(value) -> Variant:
	if value is int:
		return value
	if value is float and is_finite(value) \
			and absf(value - roundf(value)) < 0.000001:
		return int(roundf(value))
	if value is String and value.strip_edges().is_valid_int():
		return int(value.strip_edges())
	return null


func _number_or_null(value) -> Variant:
	if value is bool or value == null:
		return null
	if value is int:
		return float(value)
	if value is float and is_finite(value):
		return value
	if value is String and value.strip_edges().is_valid_float():
		var parsed := float(value.strip_edges())
		return parsed if is_finite(parsed) else null
	return null


func _bool_or_null(value) -> Variant:
	if value is bool:
		return value
	if value is int and (value == 0 or value == 1):
		return value == 1
	return null


func _fmt_int(value: int) -> String:
	if _i18n != null:
		return _i18n.format_int(value)
	return str(value)


func _fmt_float(value: float, decimals: int) -> String:
	if _i18n != null:
		return _i18n.format_float(value, decimals)
	return ("%." + str(decimals) + "f") % value


func _t(key: String, fallback: String, params: Dictionary = {}) -> String:
	if _i18n == null:
		var text := fallback
		for name in params:
			text = text.replace("{%s}" % name, str(params[name]))
		return text
	var value := str(_i18n.t(key, params))
	if value.begins_with("!") and value.ends_with("!"):
		var text := fallback
		for name in params:
			text = text.replace("{%s}" % name, str(params[name]))
		return text
	return value


func _clip(text: String, limit: int) -> String:
	var clipped := text.strip_edges()
	if clipped.length() > limit:
		clipped = clipped.substr(0, limit)
	return clipped
