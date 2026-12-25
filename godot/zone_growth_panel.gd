extends VBoxContainer

## F1 "Zone growth" section: readiness summary, the player-triggered
## **Grow next** action, and the per-profile **Auto-grow** toggle
## (docs/57 §5.12, docs/100 B-103, B-123).
##
## Consumes one `zone_growth_readiness(seed)` payload and one deterministic
## `zone_growth_plan(seed)` payload from the bridge. It renders painted/ready/
## blocked counts, the four blocker reasons, the next valid starter candidate
## (blueprint, snapped cell, rotation, first installment), localized refusal
## reasons, and an inline Cancel-default confirmation. Confirming emits
## `grow_requested(candidate)` once so the world calls the normal authoritative
## placement path with exactly the previewed blueprint, centre, and rotation.
##
## `auto_grow_toggled(enabled)` asks the world to persist the opt-in per-profile
## toggle (default Off) and apply it live; the panel only renders the state and
## announces changes through its polite live region. The toggle is always
## focusable, including empty/refused plans, so keyboard and pad users can arm
## automatic growth before painting cells.
##
## Layout is built once in `_init()`; `refresh()` only rewrites text,
## visibility, and accessibility properties, so the dashboard's 0.5 s cadence
## allocates no nodes. When no candidate is growable the Grow button and hidden
## confirmation buttons have `FOCUS_NONE`; the Auto-grow toggle remains the
## section's single focus stop.

signal grow_requested(candidate: Dictionary)
signal auto_grow_toggled(enabled: bool)

const ContentI18n = preload("res://content_i18n.gd")
const UiMotion = preload("res://ui_motion.gd")
const Design = preload("res://ui_theme.gd")

const REVEAL_SECONDS := 0.10
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "zone_growth.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const EXPORT_COLUMN_COUNT := 36
const COL_TYPE := 0
const COL_X := 1
const COL_Z := 2
const COL_KIND := 3
const COL_READY := 4
const COL_REASON := 5
const COL_ROAD_DISTANCE := 6
const COL_ROAD_ACCESS := 7
const COL_DEMAND := 8
const COL_WATER := 9
const COL_POWER := 10
const COL_SERVICE := 11
const COL_SCORE := 12
const COL_TOTAL := 13
const COL_READY_CELLS := 14
const COL_BLOCKED := 15
const COL_TRUNCATED := 16
const COL_NO_ROAD := 17
const COL_NO_DEMAND := 18
const COL_NO_WATER := 19
const COL_NO_POWER := 20
const COL_STATUS := 21
const COL_CAN_GROW := 22
const COL_PLACEMENT_ERROR := 23
const COL_SEED := 24
const COL_CELL_M := 25
const COL_STARTER_ID := 26
const COL_BLUEPRINT := 27
const COL_CENTER_X := 28
const COL_CENTER_Z := 29
const COL_ROTATION := 30
const COL_FOOTPRINT := 31
const COL_BOUNDS := 32
const COL_MATERIAL_COST := 33
const COL_INSTALLMENT_COST := 34
const COL_MISSING := 35
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_LIMIT := 120
const A11Y_STATUS_LIMIT := 160
const A11Y_LIVE_POLITE := 1
const NOT_AVAILABLE := "—"

const TEXT_ROLE := "text"
const DETAIL_ROLE := "text_muted"
const REASON_ROLE := "accent"
const CONFIRM_ROLE := "accent"

var _i18n
var _title: Label
var _summary: Label
var _reasons: Label
var _candidate_label: Label
var _reason_label: Label
var _grow_button: Button
var _auto_grow_button: Button
var _action_bar: HBoxContainer
var _copy_button: Button
var _export_button: Button
var _status: Label
var _live: Label
var _confirm_box: VBoxContainer
var _confirm_label: Label
var _confirm_row: HBoxContainer
var _confirm_button: Button
var _cancel_button: Button

var _state: Dictionary = {}
var _readiness: Dictionary = {}
var _empty := true
var _plan: Dictionary = {}
var _plan_available := false
var _can_grow := false
var _plan_status := ""
var _plan_candidate: Dictionary = {}
var _confirm_open := false
var _confirm_candidate: Dictionary = {}
var _auto_grow_state := false
var _last_announcement := ""
var _last_announcement_kind := ""
var _announce_count := 0
var _last_reveal_instant := true
var _reveal_tween = null
var _confirm_tween = null
var _status_text := ""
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


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 2)

	_title = Label.new()
	_title.name = "ZoneGrowthTitle"
	_title.add_theme_font_size_override("font_size", 15)
	Design.set_color_role(_title, &"font_color", TEXT_ROLE)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_summary = Label.new()
	_summary.name = "ZoneGrowthSummary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", 13)
	Design.set_color_role(_summary, &"font_color", TEXT_ROLE)
	_summary.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_summary.focus_mode = Control.FOCUS_NONE
	add_child(_summary)

	_reasons = Label.new()
	_reasons.name = "ZoneGrowthReasons"
	_reasons.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_reasons.add_theme_font_size_override("font_size", 12)
	Design.set_color_role(_reasons, &"font_color", DETAIL_ROLE)
	_reasons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reasons.focus_mode = Control.FOCUS_NONE
	add_child(_reasons)

	_candidate_label = _make_detail_label("ZoneGrowthCandidate")
	Design.set_color_role(_candidate_label, &"font_color", TEXT_ROLE)
	_candidate_label.visible = false
	add_child(_candidate_label)

	_reason_label = _make_detail_label("ZoneGrowthPlanReason")
	Design.set_color_role(_reason_label, &"font_color", REASON_ROLE)
	_reason_label.visible = false
	add_child(_reason_label)

	_grow_button = Button.new()
	_grow_button.name = "GrowNext"
	_grow_button.focus_mode = Control.FOCUS_NONE
	_grow_button.flat = true
	_grow_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_grow_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_grow_button.custom_minimum_size = Vector2(0.0, 28.0)
	_grow_button.clip_text = true
	_grow_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_grow_button.add_theme_font_size_override("font_size", 13)
	Design.set_color_role(_grow_button, &"font_color", TEXT_ROLE)
	Design.set_color_role(_grow_button, &"font_focus_color", TEXT_ROLE)
	Design.set_color_role(_grow_button, &"font_hover_color", TEXT_ROLE)
	Design.set_color_role(_grow_button, &"font_disabled_color", DETAIL_ROLE)
	_grow_button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	_grow_button.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
	_grow_button.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
	_grow_button.add_theme_stylebox_override("disabled", StyleBoxEmpty.new())
	Design.set_style_role(_grow_button, &"focus", func() -> StyleBox: return _make_focus_ring())
	_grow_button.pressed.connect(_on_grow_pressed)
	add_child(_grow_button)

	_auto_grow_button = Button.new()
	_auto_grow_button.name = "AutoGrowToggle"
	_auto_grow_button.focus_mode = Control.FOCUS_ALL
	_auto_grow_button.flat = true
	_auto_grow_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_auto_grow_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_auto_grow_button.custom_minimum_size = Vector2(0.0, 28.0)
	_auto_grow_button.clip_text = true
	_auto_grow_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_auto_grow_button.add_theme_font_size_override("font_size", 13)
	Design.set_color_role(_auto_grow_button, &"font_color", TEXT_ROLE)
	Design.set_color_role(_auto_grow_button, &"font_focus_color", TEXT_ROLE)
	Design.set_color_role(_auto_grow_button, &"font_hover_color", TEXT_ROLE)
	Design.set_color_role(_auto_grow_button, &"font_disabled_color", DETAIL_ROLE)
	_auto_grow_button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	_auto_grow_button.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
	_auto_grow_button.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
	_auto_grow_button.add_theme_stylebox_override("disabled", StyleBoxEmpty.new())
	Design.set_style_role(_auto_grow_button, &"focus", func() -> StyleBox: return _make_focus_ring())
	_auto_grow_button.pressed.connect(_on_auto_grow_pressed)
	add_child(_auto_grow_button)

	_action_bar = HBoxContainer.new()
	_action_bar.name = "ZoneGrowthActions"
	_action_bar.add_theme_constant_override("separation", 6)
	_action_bar.visible = false
	add_child(_action_bar)

	_copy_button = _make_action_button("Copy", "ZoneGrowthCopy")
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export TSV", "ZoneGrowthExport")
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_status = Label.new()
	_status.name = "ZoneGrowthStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 11)
	Design.set_color_role(_status, &"font_color", DETAIL_ROLE)
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.visible = false
	add_child(_status)

	_live = Label.new()
	_live.name = "ZoneGrowthLive"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.clip_text = true
	_live.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	_confirm_box = VBoxContainer.new()
	_confirm_box.name = "ZoneGrowthConfirm"
	_confirm_box.visible = false
	_confirm_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_confirm_box.add_theme_constant_override("separation", 4)
	add_child(_confirm_box)

	_confirm_label = Label.new()
	_confirm_label.name = "ConfirmLabel"
	_confirm_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm_label.add_theme_font_size_override("font_size", 12)
	Design.set_color_role(_confirm_label, &"font_color", CONFIRM_ROLE)
	_confirm_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_confirm_label.focus_mode = Control.FOCUS_NONE
	_confirm_box.add_child(_confirm_label)

	_confirm_row = HBoxContainer.new()
	_confirm_row.name = "ConfirmButtons"
	_confirm_row.add_theme_constant_override("separation", 6)
	_confirm_box.add_child(_confirm_row)

	_confirm_button = _make_confirm_button("ConfirmGrow")
	_confirm_button.pressed.connect(_on_confirm_pressed)
	_confirm_row.add_child(_confirm_button)

	_cancel_button = _make_confirm_button("CancelGrow")
	_cancel_button.pressed.connect(_on_cancel_pressed)
	_confirm_row.add_child(_cancel_button)

	visibility_changed.connect(_on_visibility_changed)
	# Numeric summary/reasons/candidate/plan/status and confirm cost lines stay
	# explicitly LTR while the section mirrors as a unit (docs/16 §11c).
	for label in [
		_summary, _reasons, _candidate_label, _reason_label, _grow_button,
		_status, _live, _confirm_label,
	]:
		(label as Control).text_direction = Control.TEXT_DIRECTION_LTR
	_refresh_titles()
	_apply_empty()


func _ready() -> void:
	if not get_tree().root.theme_changed.is_connected(apply_theme):
		get_tree().root.theme_changed.connect(apply_theme)
	_wire_focus_ring()
	_sync_actions()


## Re-resolve every recorded semantic role from the active theme mode. The
## dashboard panels live under the HUD CanvasLayer, outside the root theme's
## reach; visual only and safe to call repeatedly.
func apply_theme() -> void:
	Design.replay_roles(self)


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_titles()
	if _empty:
		_apply_empty()
	else:
		_apply_values()
		_apply_plan()
	_sync_actions()
	_wire_focus_ring()


## Rewrite the section from one `zone_growth_readiness(seed)` payload and,
## optionally, one `zone_growth_plan(seed)` payload.
## Returns the normalized counts for callers and the smoke.
func refresh(data: Dictionary, plan: Dictionary = {}) -> Dictionary:
	_refresh_titles()
	_readiness = data.duplicate(true) if data is Dictionary else {}
	var ok := bool(data.get("ok", false))
	var total := int(data.get("total", 0)) if ok else 0
	var ready := int(data.get("ready", 0)) if ok else 0
	var blocked := int(data.get("blocked", 0)) if ok else 0
	var raw_reasons = data.get("reasons", {})
	var reasons: Dictionary = raw_reasons if raw_reasons is Dictionary else {}
	_state = {
		"ok": ok,
		"total": total,
		"ready": ready,
		"blocked": blocked,
		"truncated": bool(data.get("truncated", false)),
		"no_road": int(reasons.get("no_road", 0)),
		"no_demand": int(reasons.get("no_demand", 0)),
		"no_water": int(reasons.get("no_water", 0)),
		"no_power": int(reasons.get("no_power", 0)),
	}
	_empty = (not ok) or total <= 0
	_plan = plan.duplicate(true) if plan is Dictionary else {}
	_plan_available = bool(_plan.get("ok", false)) and not _plan.is_empty()
	_plan_status = ""
	if _plan_available:
		_plan_status = str(_plan.get("status", _plan.get("reason", "")))
	elif not _plan.is_empty():
		_plan_status = str(_plan.get("error_code", "unknown"))
	var raw_candidate = _plan.get("candidate", null)
	_plan_candidate = (
		(raw_candidate as Dictionary).duplicate(true)
		if raw_candidate is Dictionary else {})
	_can_grow = _plan_available and bool(_plan.get("can_grow", false)) \
		and not _plan_candidate.is_empty()
	if not _can_grow:
		_can_grow = false
	if _confirm_open:
		if not _can_grow or not _same_candidate(_confirm_candidate, _plan_candidate):
			_reset_confirm()
	if _empty:
		_apply_empty()
	else:
		_apply_values()
		_apply_plan()
	_sync_actions()
	_wire_focus_ring()
	return {
		"ok": ok,
		"total": total,
		"ready": ready,
		"blocked": blocked,
		"empty": _empty,
		"can_grow": _can_grow,
		"status": _plan_status,
	}


func reveal() -> void:
	_reveal_tween = UiMotion.fade_in(self, REVEAL_SECONDS)
	_last_reveal_instant = UiMotion.duration(REVEAL_SECONDS) <= 0.0
	if _last_reveal_instant:
		modulate.a = 1.0


func last_reveal_instant() -> bool:
	return _last_reveal_instant


# --- smoke / integration interface -----------------------------------------

func title_text() -> String:
	return _title.text


func summary_text() -> String:
	return _summary.text


func reasons_text() -> String:
	return _reasons.text


func candidate_text() -> String:
	if _candidate_label == null or not _candidate_label.visible:
		return ""
	return _candidate_label.text


func reason_text() -> String:
	if _reason_label == null or not _reason_label.visible:
		return ""
	return _reason_label.text


func grow_button_text() -> String:
	return _grow_button.text if _grow_button != null else ""


func grow_button_enabled() -> bool:
	return _grow_button != null and not _grow_button.disabled \
		and _grow_button.focus_mode != Control.FOCUS_NONE


func plan_status() -> String:
	return _plan_status


func previewed_candidate() -> Dictionary:
	return _plan_candidate.duplicate(true)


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


func auto_grow_text() -> String:
	return _auto_grow_button.text if _auto_grow_button != null else ""


func auto_grow_enabled() -> bool:
	return _auto_grow_state


func auto_grow_focusable() -> bool:
	return _auto_grow_button != null and not _auto_grow_button.disabled \
		and _auto_grow_button.focus_mode != Control.FOCUS_NONE


func set_auto_grow(enabled: bool, announce := false) -> void:
	_auto_grow_state = enabled
	_apply_auto_grow()
	if announce:
		_announce(_t(
			"base.ui.zone_growth.auto_grow.announce.on"
				if enabled else "base.ui.zone_growth.auto_grow.announce.off",
			"Auto-grow on: one ready cell per game day."
				if enabled else "Auto-grow off."),
			"auto_grow_on" if enabled else "auto_grow_off")


func press_auto_grow() -> bool:
	if _auto_grow_button == null or not _auto_grow_button.is_visible_in_tree():
		return false
	_on_auto_grow_pressed()
	return true


func focus_grow() -> bool:
	if _grow_button == null or not _grow_button.is_visible_in_tree():
		return false
	if _grow_button.disabled or _grow_button.focus_mode == Control.FOCUS_NONE:
		return false
	_grow_button.grab_focus()
	return _grow_button.has_focus()


func focus_auto_grow() -> bool:
	if _auto_grow_button == null or not _auto_grow_button.is_visible_in_tree():
		return false
	if _auto_grow_button.disabled or _auto_grow_button.focus_mode == Control.FOCUS_NONE:
		return false
	_auto_grow_button.grab_focus()
	return _auto_grow_button.has_focus()


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func live_label() -> Label:
	return _live


func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func actions_visible() -> bool:
	return _populated() and is_visible_in_tree() \
		and _action_bar != null and _action_bar.visible \
		and _copy_button != null and _copy_button.visible \
		and _export_button != null and _export_button.visible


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


func has_action_focus() -> bool:
	if _copy_button != null and _copy_button.has_focus():
		return true
	return _export_button != null and _export_button.has_focus()


func focused_action() -> String:
	if _copy_button != null and _copy_button.has_focus():
		return "copy"
	if _export_button != null and _export_button.has_focus():
		return "export"
	return ""


func focus_copy() -> bool:
	if _copy_button == null or not _copy_button.is_visible_in_tree() \
			or _copy_button.disabled \
			or _copy_button.focus_mode == Control.FOCUS_NONE:
		return false
	_copy_button.grab_focus()
	return _copy_button.has_focus()


func focus_export() -> bool:
	if _export_button == null or not _export_button.is_visible_in_tree() \
			or _export_button.disabled \
			or _export_button.focus_mode == Control.FOCUS_NONE:
		return false
	_export_button.grab_focus()
	return _export_button.has_focus()


func action_focus_neighbors_ok() -> bool:
	if _copy_button == null or _export_button == null:
		return false
	for button in [_copy_button, _export_button]:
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


func focus_first() -> bool:
	if focus_grow():
		return true
	return focus_auto_grow()


func has_control_focus() -> bool:
	if _grow_button != null and _grow_button.has_focus():
		return true
	if _auto_grow_button != null and _auto_grow_button.has_focus():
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
	if _grow_button != null and _grow_button.has_focus():
		return "grow"
	if _auto_grow_button != null and _auto_grow_button.has_focus():
		return "auto_grow"
	if has_action_focus():
		return focused_action()
	if _confirm_open:
		if _confirm_button != null and _confirm_button.has_focus():
			return "confirm"
		if _cancel_button != null and _cancel_button.has_focus():
			return "cancel"
	return ""


func press_grow_next() -> bool:
	if not _can_grow or _grow_button == null or _grow_button.disabled:
		return false
	_on_grow_pressed()
	return confirm_open()


func confirm_grow() -> bool:
	if not confirm_open():
		return false
	_on_confirm_pressed()
	return true


func cancel_grow() -> bool:
	if not _confirm_open:
		return false
	_on_cancel_pressed()
	return not _confirm_open


## Cancel an open confirmation and restore focus to Grow next. Returns true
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
	if has_action_focus():
		_activate_action()
		return true
	return handle_pad("ui_accept")


## Handle keyboard keys while a Copy/Export action or the section is focused.
## Ctrl+C copies from any focused section control; Enter/Space/A activate the
## focused action, Left/Right switch the pair, and Esc/B fall through unchanged.
func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if not is_visible_in_tree():
		return false
	if is_layout_rtl():
		if code == KEY_LEFT:
			code = KEY_RIGHT
		elif code == KEY_RIGHT:
			code = KEY_LEFT
	if ctrl and not shift and code == KEY_C:
		copy_zone_growth()
		return true
	if has_action_focus():
		if not shift and code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
			_activate_action()
			return true
		if not shift and not ctrl and code == KEY_LEFT:
			_switch_action(-1)
			return true
		if not shift and not ctrl and code == KEY_RIGHT:
			_switch_action(1)
			return true
	return false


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
				_switch_action(-1)
				return true
			"ui_right":
				_switch_action(1)
				return true
			"ui_accept":
				_activate_action()
				return true
			"ui_up":
				return focus_auto_grow()
		return false
	if _auto_grow_button != null and _auto_grow_button.has_focus():
		match action:
			"ui_accept", "ui_left", "ui_right":
				_on_auto_grow_pressed()
				return true
		return false
	if action in ["ui_left", "ui_right"]:
		return true
	if action == "ui_accept":
		if _grow_button != null and _grow_button.has_focus():
			if not _grow_button.disabled:
				_on_grow_pressed()
			return true
	return false


func is_empty_state() -> bool:
	return _empty


func state() -> Dictionary:
	return _state.duplicate()


func a11y_names() -> Dictionary:
	return {
		"title": _title.accessibility_name,
		"summary": _summary.accessibility_name,
		"reasons": _reasons.accessibility_name,
		"auto_grow": (
			_auto_grow_button.accessibility_name
			if _auto_grow_button != null else ""),
		"copy": (
			_copy_button.accessibility_name
			if _copy_button != null else ""),
		"export": (
			_export_button.accessibility_name
			if _export_button != null else ""),
	}


func a11y_descriptions() -> Dictionary:
	return {
		"title": _title.accessibility_description,
		"summary": _summary.accessibility_description,
		"reasons": _reasons.accessibility_description,
		"auto_grow": (
			_auto_grow_button.accessibility_description
			if _auto_grow_button != null else ""),
		"copy": (
			_copy_button.accessibility_description
			if _copy_button != null else ""),
		"export": (
			_export_button.accessibility_description
			if _export_button != null else ""),
	}


func accessibility_snapshot() -> Dictionary:
	return {
		"copy": str(_copy_button.accessibility_name) if _copy_button != null else "",
		"copy_desc": str(_copy_button.accessibility_description) if _copy_button != null else "",
		"export": str(_export_button.accessibility_name) if _export_button != null else "",
		"export_desc": str(_export_button.accessibility_description) if _export_button != null else "",
		"status": str(_status.accessibility_name) if _status != null else "",
		"title": {
			"name": _title.accessibility_name,
			"description": _title.accessibility_description,
		},
		"summary": {
			"name": _summary.accessibility_name,
			"description": _summary.accessibility_description,
		},
		"reasons": {
			"name": _reasons.accessibility_name,
			"description": _reasons.accessibility_description,
		},
		"candidate": {
			"name": _candidate_label.accessibility_name,
			"description": _candidate_label.accessibility_description,
		},
		"reason": {
			"name": _reason_label.accessibility_name,
			"description": _reason_label.accessibility_description,
		},
		"button": {
			"text": grow_button_text(),
			"name": _grow_button.accessibility_name,
			"description": _grow_button.accessibility_description,
		},
		"auto_grow": {
			"text": auto_grow_text(),
			"enabled": _auto_grow_state,
			"name": (
				_auto_grow_button.accessibility_name
				if _auto_grow_button != null else ""),
			"description": (
				_auto_grow_button.accessibility_description
				if _auto_grow_button != null else ""),
			"live": (
				_live.accessibility_live
				if _live != null else 0),
		},
		"confirm": {
			"open": confirm_open(),
			"text": confirm_text(),
			"label": {
				"name": _confirm_label.accessibility_name,
				"description": _confirm_label.accessibility_description,
			},
			"confirm_button": {
				"text": confirm_button_text(),
				"name": _confirm_button.accessibility_name,
				"description": _confirm_button.accessibility_description,
			},
			"cancel_button": {
				"text": cancel_button_text(),
				"name": _cancel_button.accessibility_name,
				"description": _cancel_button.accessibility_description,
			},
		},
	}


func focusable_control_count() -> int:
	var count := 0
	if focus_mode != Control.FOCUS_NONE:
		count += 1
	for child in get_children():
		if child is Control:
			var node: Control = child
			if node.focus_mode != Control.FOCUS_NONE:
				count += 1
			if node.get_child_count() > 0:
				for grandchild in node.get_children():
					if grandchild is Control and (grandchild as Control).focus_mode != Control.FOCUS_NONE:
						count += 1
	return count


# --- state application -----------------------------------------------------

func _refresh_titles() -> void:
	_title.text = _t("base.ui.zone_growth.title", "Zone growth")
	var a11y_title := _t("base.ui.zone_growth.a11y.name", "Zone growth readiness")
	_title.accessibility_name = _clip(a11y_title, A11Y_NAME_LIMIT)
	if _copy_button != null:
		_copy_button.text = _t("base.ui.zone_growth.copy", "Copy")
		_copy_button.accessibility_name = _clip(
			_copy_button.text, A11Y_NAME_LIMIT)
		_copy_button.accessibility_description = _clip(_t(
			"base.ui.zone_growth.copy_desc",
			"Copy all zone growth data as TSV."
		), A11Y_DESCRIPTION_LIMIT)
	if _export_button != null:
		_export_button.text = _t(
			"base.ui.zone_growth.export", "Export TSV")
		_export_button.accessibility_name = _clip(
			_export_button.text, A11Y_NAME_LIMIT)
		_export_button.accessibility_description = _clip(_t(
			"base.ui.zone_growth.export_desc",
			"Save all zone growth data as a TSV file."
		), A11Y_DESCRIPTION_LIMIT)
	if _status != null and not _status_text.is_empty():
		_status.accessibility_name = _clip(_status_text, A11Y_NAME_LIMIT)
		_status.accessibility_description = _clip(
			_status_text, A11Y_DESCRIPTION_LIMIT)
	if _live != null:
		_live.accessibility_name = _clip(
			_t("base.ui.zone_growth.a11y.live", "Zone growth announcements"),
			A11Y_NAME_LIMIT)
		_live.accessibility_description = _clip(
			_t(
				"base.ui.zone_growth.a11y.live_desc",
				"Zone growth copy, export, and auto-grow announcements."),
			A11Y_DESCRIPTION_LIMIT)


func _apply_empty() -> void:
	var empty_text := _t(
		"base.ui.zone_growth.empty",
		"No painted residential, commercial, or industrial cells."
	)
	_summary.text = NOT_AVAILABLE
	_reasons.text = empty_text
	_set_a11y(_summary, empty_text)
	_set_a11y(_reasons, empty_text)
	_apply_plan()


func _apply_values() -> void:
	var values := {
		"total": _fmt_int(int(_state.get("total", 0))),
		"ready": _fmt_int(int(_state.get("ready", 0))),
		"blocked": _fmt_int(int(_state.get("blocked", 0))),
		"no_road": _fmt_int(int(_state.get("no_road", 0))),
		"no_demand": _fmt_int(int(_state.get("no_demand", 0))),
		"no_water": _fmt_int(int(_state.get("no_water", 0))),
		"no_power": _fmt_int(int(_state.get("no_power", 0))),
	}
	_summary.text = _t(
		"base.ui.zone_growth.summary",
		"{total} painted cells · {ready} ready · {blocked} blocked",
		{
			"total": values["total"],
			"ready": values["ready"],
			"blocked": values["blocked"],
		}
	)
	_reasons.text = _t(
		"base.ui.zone_growth.reasons",
		"No road {no_road} · No demand {no_demand} · No water {no_water} · No power {no_power}",
		{
			"no_road": values["no_road"],
			"no_demand": values["no_demand"],
			"no_water": values["no_water"],
			"no_power": values["no_power"],
		}
	)
	_set_a11y(_summary, _summary.text)
	_set_a11y(_reasons, _reasons.text)


func _apply_plan() -> void:
	if _grow_button == null:
		return
	_refresh_confirm_buttons_text()
	_apply_auto_grow()
	if _empty:
		_candidate_label.text = ""
		_candidate_label.visible = false
		_set_a11y(_candidate_label, "")
		_reason_label.text = ""
		_reason_label.visible = false
		_set_a11y(_reason_label, "")
		_set_grow_state(false, false, _t("base.ui.zone_growth.grow_button_idle", "Grow next"), {})
		if _confirm_open:
			_reset_confirm()
		return

	var candidate := _plan_candidate
	var has_candidate := not candidate.is_empty()
	var candidate_text := ""
	var name := ""
	var x_text := ""
	var z_text := ""
	var rotation := 0
	var cost_text := ""
	var params: Dictionary = {}
	if has_candidate:
		name = _starter_display(
			str(candidate.get("starter_id", "")),
			str(candidate.get("blueprint_name", "")))
		x_text = _fmt_int(int(candidate.get("x", 0)))
		z_text = _fmt_int(int(candidate.get("z", 0)))
		rotation = int(candidate.get("rotation_deg", 0))
		cost_text = _fmt_float(float(candidate.get("installment_cost", 0.0)), 2)
		params = {
			"name": name,
			"x": x_text,
			"z": z_text,
			"rotation": _fmt_int(rotation),
			"cost": cost_text,
		}
		candidate_text = _t(
			"base.ui.zone_growth.next",
			"Next: {name} at cell ({x}, {z}) · rotation {rotation}° · {cost}",
			params)
		_candidate_label.text = candidate_text
		_candidate_label.visible = true
		_candidate_label.accessibility_name = _clip(candidate_text, A11Y_NAME_LIMIT)
		_candidate_label.accessibility_description = _clip(
			_t(
				"base.ui.zone_growth.a11y.next",
				"Next growth: {name} at cell {x}, {z}, {cost}",
				params),
			A11Y_DESCRIPTION_LIMIT)
	else:
		_candidate_label.text = ""
		_candidate_label.visible = false
		_set_a11y(_candidate_label, "")

	var reason := _plan_reason_text()
	_reason_label.text = reason
	_reason_label.visible = reason != ""
	_set_a11y(_reason_label, reason)

	if _can_grow and has_candidate:
		var button_text := _t(
			"base.ui.zone_growth.grow_button",
			"Grow next · {cost}",
			{"cost": cost_text})
		var button_a11y := _t(
			"base.ui.zone_growth.a11y.grow",
			"Grow {name} at cell {x}, {z} for {cost}",
			params)
		_set_grow_state(true, true, button_text, {
			"name": button_a11y,
			"description": _t(
				"base.ui.zone_growth.a11y.description",
				"Grow the next ready painted zone cell through normal construction."),
		})
	else:
		var idle_text := _t("base.ui.zone_growth.grow_button_idle", "Grow next")
		var idle_a11y := _t(
			"base.ui.zone_growth.a11y.grow_idle",
			"Grow next: unavailable")
		_set_grow_state(false, false, idle_text, {
			"name": idle_a11y,
			"description": reason if reason != "" else _t(
				"base.ui.zone_growth.a11y.description",
				"Grow the next ready painted zone cell through normal construction."),
		})
	if _confirm_open:
		if not _can_grow or not _same_candidate(_confirm_candidate, _plan_candidate):
			_reset_confirm()
		else:
			_apply_confirm()


func _set_grow_state(enabled: bool, focusable: bool, text: String, a11y: Dictionary) -> void:
	if _grow_button == null:
		return
	_grow_button.text = text
	_grow_button.disabled = not enabled
	_grow_button.focus_mode = Control.FOCUS_ALL if focusable else Control.FOCUS_NONE
	if _grow_button.has_focus() and not focusable:
		_grow_button.release_focus()
	_grow_button.accessibility_name = _clip(
		str(a11y.get("name", text)), A11Y_NAME_LIMIT)
	_grow_button.accessibility_description = _clip(
		str(a11y.get("description", "")), A11Y_DESCRIPTION_LIMIT)


func _apply_auto_grow() -> void:
	if _auto_grow_button == null:
		return
	if _auto_grow_state:
		_auto_grow_button.text = _t(
			"base.ui.zone_growth.auto_grow.on",
			"Auto-grow: On (1/game day)")
		_auto_grow_button.accessibility_name = _clip(
			_t(
				"base.ui.zone_growth.auto_grow.a11y.on",
				"Auto-grow: on, one ready cell per game day"),
			A11Y_NAME_LIMIT)
		_auto_grow_button.accessibility_description = _clip(
			_t(
				"base.ui.zone_growth.auto_grow.on_desc",
				"Auto-grow is on. Attempts one ready cell per game day."),
			A11Y_DESCRIPTION_LIMIT)
	else:
		_auto_grow_button.text = _t(
			"base.ui.zone_growth.auto_grow.off",
			"Auto-grow: Off")
		_auto_grow_button.accessibility_name = _clip(
			_t(
				"base.ui.zone_growth.auto_grow.a11y.off",
				"Auto-grow: off, one ready cell per game day when on"),
			A11Y_NAME_LIMIT)
		_auto_grow_button.accessibility_description = _clip(
			_t(
				"base.ui.zone_growth.auto_grow.off_desc",
				"Auto-grow is off. Grows one ready cell per game day when enabled."),
			A11Y_DESCRIPTION_LIMIT)


func _announce(text: String, kind: String = "summary") -> void:
	var message := _clip(text, A11Y_LIVE_LIMIT)
	if _live == null:
		return
	_live.text = message
	_live.accessibility_name = _clip(
		_t("base.ui.zone_growth.a11y.live", "Zone growth announcements"),
		A11Y_NAME_LIMIT)
	_live.accessibility_description = message
	_live.accessibility_live = A11Y_LIVE_POLITE
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


func _apply_confirm() -> void:
	var candidate := _confirm_candidate
	if candidate.is_empty():
		_reset_confirm()
		return
	var params := _candidate_params(candidate)
	_confirm_label.text = _t(
		"base.ui.zone_growth.confirm",
		"Grow {name} at cell ({x}, {z}) · rotation {rotation}° · {cost}?",
		params)
	_confirm_label.accessibility_name = _clip(_confirm_label.text, A11Y_NAME_LIMIT)
	_confirm_label.accessibility_description = _clip(
		_t(
			"base.ui.zone_growth.a11y.confirm",
			"Grow {name} at cell {x}, {z} for {cost}? Confirm to charge.",
			params),
		A11Y_DESCRIPTION_LIMIT)
	_refresh_confirm_buttons_text()
	_confirm_button.accessibility_name = _clip(
		_confirm_button.text, A11Y_NAME_LIMIT)
	_confirm_button.accessibility_description = _clip(
		_t(
			"base.ui.zone_growth.a11y.confirm",
			"Grow {name} at cell {x}, {z} for {cost}? Confirm to charge.",
			params),
		A11Y_DESCRIPTION_LIMIT)
	_cancel_button.accessibility_name = _clip(
		_cancel_button.text, A11Y_NAME_LIMIT)
	_cancel_button.accessibility_description = _clip(
		_t(
			"base.ui.zone_growth.a11y.cancel",
			"Cancel growth and return to Grow next."),
		A11Y_DESCRIPTION_LIMIT)


func _refresh_confirm_buttons_text() -> void:
	if _confirm_button != null:
		_confirm_button.text = _t(
			"base.ui.zone_growth.confirm_button", "Confirm grow")
		_confirm_button.accessibility_name = _clip(
			_confirm_button.text, A11Y_NAME_LIMIT)
		_confirm_button.accessibility_description = _clip(
			_confirm_button.text, A11Y_DESCRIPTION_LIMIT)
	if _cancel_button != null:
		_cancel_button.text = _t(
			"base.ui.zone_growth.cancel_button", "Cancel")
		_cancel_button.accessibility_name = _clip(
			_cancel_button.text, A11Y_NAME_LIMIT)
		_cancel_button.accessibility_description = _clip(
			_cancel_button.text, A11Y_DESCRIPTION_LIMIT)


func _candidate_params(candidate: Dictionary) -> Dictionary:
	var name := _starter_display(
		str(candidate.get("starter_id", "")),
		str(candidate.get("blueprint_name", "")))
	return {
		"name": name,
		"x": _fmt_int(int(candidate.get("x", 0))),
		"z": _fmt_int(int(candidate.get("z", 0))),
		"rotation": _fmt_int(int(candidate.get("rotation_deg", 0))),
		"cost": _fmt_float(float(candidate.get("installment_cost", 0.0)), 2),
	}


func _plan_reason_text() -> String:
	if not _plan_available:
		if _plan.is_empty():
			return ""
		return _t("base.ui.zone_growth.reason.unknown", "Zone growth unavailable.")
	match _plan_status:
		"ready":
			return ""
		"no_ready_cells":
			return _t("base.ui.zone_growth.reason.no_ready_cells", "No ready zone cells to grow.")
		"no_blueprint":
			return _t(
				"base.ui.zone_growth.reason.no_blueprint",
				"No matching starter blueprint for this age.")
		"no_valid_placement":
			return _t(
				"base.ui.zone_growth.reason.no_valid_placement",
				"Next ready cell is blocked.")
		"insufficient_funds":
			return _t("base.ui.zone_growth.reason.insufficient_funds", "Not enough funds.")
		"bankrupt":
			return _t("base.ui.zone_growth.reason.bankrupt", "The city is bankrupt.")
		_:
			return _t("base.ui.zone_growth.reason.unknown", "Zone growth unavailable.")


func _reset_confirm() -> void:
	_confirm_open = false
	_confirm_candidate = {}
	if _confirm_box != null:
		_confirm_box.visible = false
		_reveal_settle_confirm()
	_set_confirm_focusable(false)


func _set_confirm_focusable(enabled: bool) -> void:
	var mode := Control.FOCUS_ALL if enabled else Control.FOCUS_NONE
	if _confirm_button != null:
		_confirm_button.focus_mode = mode
	if _cancel_button != null:
		_cancel_button.focus_mode = mode


func _on_auto_grow_pressed() -> void:
	auto_grow_toggled.emit(not _auto_grow_state)


func _on_grow_pressed() -> void:
	if not _can_grow or _grow_button == null or _grow_button.disabled:
		return
	if _plan_candidate.is_empty():
		return
	_confirm_open = true
	_confirm_candidate = _plan_candidate.duplicate(true)
	_confirm_box.visible = true
	_set_confirm_focusable(true)
	_apply_confirm()
	_confirm_tween = UiMotion.fade_in(_confirm_box, REVEAL_SECONDS)
	_last_reveal_instant = UiMotion.duration(REVEAL_SECONDS) <= 0.0
	if _last_reveal_instant:
		_confirm_box.modulate.a = 1.0
	# Safe default: focus Cancel so a stray A/Enter cannot confirm a charge.
	# Confirm is one D-pad Right / Tab away.
	_cancel_button.grab_focus()


func _on_cancel_pressed() -> void:
	_reset_confirm()
	if _can_grow and _grow_button != null and not _grow_button.disabled \
			and _grow_button.is_visible_in_tree():
		_grow_button.grab_focus()


func _on_confirm_pressed() -> void:
	if not _confirm_open:
		return
	if not _can_grow or not _same_candidate(_confirm_candidate, _plan_candidate):
		_reset_confirm()
		return
	var candidate := _confirm_candidate.duplicate(true)
	_reset_confirm()
	grow_requested.emit(candidate)
	if _can_grow and _grow_button != null and not _grow_button.disabled \
			and _grow_button.is_visible_in_tree():
		_grow_button.grab_focus()
	elif _grow_button != null and _grow_button.has_focus():
		_grow_button.release_focus()


func _same_candidate(left: Dictionary, right: Dictionary) -> bool:
	if left.is_empty() or right.is_empty():
		return false
	return str(left.get("starter_id", "")) == str(right.get("starter_id", "")) \
		and int(left.get("x", -999999)) == int(right.get("x", 999999)) \
		and int(left.get("z", -999999)) == int(right.get("z", 999999)) \
		and int(left.get("rotation_deg", -1)) == int(right.get("rotation_deg", -2)) \
		and absf(float(left.get("center_x", 0.0)) - float(right.get("center_x", 999999.0))) < 0.001 \
		and absf(float(left.get("center_z", 0.0)) - float(right.get("center_z", 999999.0))) < 0.001


func _starter_display(id: String, fallback: String) -> String:
	if not id.begins_with("base:"):
		return fallback
	var key := "base.content.starter.%s" % id.get_slice(":", 1)
	var locale := "en"
	if _i18n != null and _i18n.has_method("locale"):
		locale = str(_i18n.locale())
	var localized := ContentI18n.display(key, locale)
	return fallback if localized == key else localized


func _set_a11y(label: Label, text: String) -> void:
	label.accessibility_name = _clip(text, A11Y_NAME_LIMIT)
	label.accessibility_description = _clip(text, A11Y_DESCRIPTION_LIMIT)


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _fmt_float(value: float, decimals: int) -> String:
	if _i18n != null and _i18n.has_method("format_float"):
		return str(_i18n.format_float(value, decimals))
	return ("%." + str(decimals) + "f") % value


func _t(key: String, fallback: String, params := {}) -> String:
	if _i18n != null:
		var localized := str(_i18n.t(key, params))
		if not localized.is_empty() and not localized.begins_with("!"):
			return localized
	if params.is_empty():
		return fallback
	var text := fallback
	for name in params:
		text = text.replace("{%s}" % name, str(params[name]))
	return text


func _clip(text: String, limit: int) -> String:
	var clipped := text.strip_edges()
	if clipped.length() > limit:
		clipped = clipped.substr(0, limit)
	return clipped


# --- copy / export ---------------------------------------------------------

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


func _raw_cells() -> Array:
	var raw = _readiness.get("cells", [])
	return raw if raw is Array else []


func _populated() -> bool:
	if not bool(_state.get("ok", false)):
		return false
	if not _raw_cells().is_empty() or int(_state.get("total", 0)) > 0:
		return true
	return not _plan_candidate.is_empty()


func _missing_status() -> String:
	if not bool(_state.get("ok", false)):
		return "unavailable"
	if not _populated():
		return "empty"
	if not is_visible_in_tree():
		return "closed"
	return ""


func _missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	if status == "empty":
		return _t(
			"base.ui.zone_growth.copy_empty" if is_copy \
			else "base.ui.zone_growth.export_empty",
			"No zone growth data to copy." if is_copy \
			else "No zone growth data to export."
		)
	if status == "closed":
		return _t(
			"base.ui.zone_growth.copy_closed" if is_copy \
			else "base.ui.zone_growth.export_closed",
			"Zone growth closed; nothing to copy." if is_copy \
			else "Zone growth closed; nothing to export."
		)
	return _t(
		"base.ui.zone_growth.copy_unavailable" if is_copy \
		else "base.ui.zone_growth.export_unavailable",
		"Zone growth unavailable; nothing to copy." if is_copy \
		else "Zone growth unavailable; nothing to export."
	)


func _missing_reason(code: String) -> String:
	var fallback := code
	match code:
		"seed":
			fallback = "Seed unavailable."
		"cell_m":
			fallback = "Cell size unavailable."
		"total":
			fallback = "Total cell count unavailable."
		"ready_cells":
			fallback = "Ready cell count unavailable."
		"blocked":
			fallback = "Blocked cell count unavailable."
		"truncated":
			fallback = "Truncated flag unavailable."
		"no_road":
			fallback = "No-road count unavailable."
		"no_demand":
			fallback = "No-demand count unavailable."
		"no_water":
			fallback = "No-water count unavailable."
		"no_power":
			fallback = "No-power count unavailable."
		"x":
			fallback = "X coordinate unavailable."
		"z":
			fallback = "Z coordinate unavailable."
		"kind":
			fallback = "Zone kind unavailable."
		"ready":
			fallback = "Ready state unavailable."
		"reason":
			fallback = "Blocker reason unavailable."
		"road_distance":
			fallback = "Road distance unavailable."
		"road_access":
			fallback = "Road access unavailable."
		"demand":
			fallback = "Demand coverage unavailable."
		"water":
			fallback = "Water coverage unavailable."
		"power":
			fallback = "Power coverage unavailable."
		"service":
			fallback = "Service coverage unavailable."
		"score":
			fallback = "Readiness score unavailable."
		"status":
			fallback = "Plan status unavailable."
		"can_grow":
			fallback = "Can-grow state unavailable."
		"placement_error":
			fallback = "Placement error unavailable."
		"starter_id":
			fallback = "Starter ID unavailable."
		"blueprint":
			fallback = "Blueprint name unavailable."
		"center_x":
			fallback = "Center X unavailable."
		"center_z":
			fallback = "Center Z unavailable."
		"rotation":
			fallback = "Rotation unavailable."
		"footprint":
			fallback = "Footprint unavailable."
		"bounds":
			fallback = "Bounds unavailable."
		"material_cost":
			fallback = "Material cost unavailable."
		"installment_cost":
			fallback = "Installment cost unavailable."
	return _t(
		"base.ui.zone_growth.export.missing.%s" % code, fallback)


func _join_missing(reasons: Array[String]) -> String:
	if reasons.is_empty():
		return NOT_AVAILABLE
	return " ".join(reasons)


func _int_or_null(value) -> Variant:
	if value is int:
		return value
	if value is float and is_finite(value):
		return int(value)
	if value is String and value.is_valid_int():
		return int(value)
	return null


func _nonneg_int_or_null(value) -> Variant:
	var parsed = _int_or_null(value)
	if parsed == null or int(parsed) < 0:
		return null
	return parsed


func _float_or_null(value) -> Variant:
	if value is float and is_finite(value):
		return value
	if value is int:
		return float(value)
	if value is String and value.is_valid_float():
		var parsed := float(value)
		if is_finite(parsed):
			return parsed
	return null


func _bool_or_null(value) -> Variant:
	if value is bool:
		return value
	if value is int and (value == 0 or value == 1):
		return value != 0
	return null


func _text_or_null(value) -> Variant:
	if value is String:
		return value
	if value is StringName:
		return str(value)
	return null


func _field_or_null(source: Dictionary, key: String) -> Variant:
	if not source.has(key):
		return null
	return source.get(key)


func _number_list_or_null(value) -> Variant:
	var raw: Array = []
	if value is Array:
		raw = value
	elif value is PackedFloat32Array:
		for item in value:
			raw.append(item)
	elif value is PackedFloat64Array:
		for item in value:
			raw.append(item)
	else:
		return null
	if raw.is_empty():
		return null
	var out: Array = []
	for item in raw:
		var parsed = _float_or_null(item)
		if parsed == null:
			return null
		out.append(float(parsed))
	return out


func _fmt_number_list(values: Array) -> String:
	var parts: PackedStringArray = PackedStringArray()
	for value in values:
		parts.append(_fmt_float(float(value), 2))
	return " × ".join(parts)


func _yes_no(value: bool) -> String:
	return _t(
		"base.ui.zone_growth.export.yes" if value \
		else "base.ui.zone_growth.export.no",
		"Yes" if value else "No"
	)


func _kind_label(kind: String) -> String:
	return _t(
		"base.ui.zone_growth.export.kind.%s" % kind, kind.capitalize())


func _cell_reason_label(code: String) -> String:
	return _t(
		"base.ui.zone_growth.export.reason.%s" % code, code.capitalize())


func _plan_status_label(code: String) -> String:
	return _t(
		"base.ui.zone_growth.export.status.%s" % code, code.capitalize())


func _empty_export_row() -> Array:
	var row: Array = []
	for _index in EXPORT_COLUMN_COUNT:
		row.append(NOT_AVAILABLE)
	return row


func _int_sort_key(value) -> int:
	var parsed = _int_or_null(value)
	return 9223372036854775807 if parsed == null else int(parsed)


func _cell_export_less(a: Dictionary, b: Dictionary) -> bool:
	var a_x := _int_sort_key(a.get("x", null))
	var b_x := _int_sort_key(b.get("x", null))
	if a_x != b_x:
		return a_x < b_x
	var a_z := _int_sort_key(a.get("z", null))
	var b_z := _int_sort_key(b.get("z", null))
	if a_z != b_z:
		return a_z < b_z
	var a_kind_raw = _text_or_null(a.get("kind"))
	var b_kind_raw = _text_or_null(b.get("kind"))
	var a_kind := "" if a_kind_raw == null else str(a_kind_raw)
	var b_kind := "" if b_kind_raw == null else str(b_kind_raw)
	if a_kind != b_kind:
		return a_kind < b_kind
	return JSON.stringify(a) < JSON.stringify(b)


func _ordered_export_cells() -> Array:
	var ordered: Array = []
	for raw in _raw_cells():
		if raw is Dictionary:
			ordered.append((raw as Dictionary).duplicate(true))
	ordered.sort_custom(_cell_export_less)
	return ordered


func _summary_export_row() -> Array:
	var row := _empty_export_row()
	row[COL_TYPE] = _t(
		"base.ui.zone_growth.export.type.summary", "Summary")
	var missing: Array[String] = []
	var parsed_seed = _nonneg_int_or_null(
		_field_or_null(_readiness, "seed"))
	if parsed_seed == null:
		missing.append(_missing_reason("seed"))
	else:
		row[COL_SEED] = _fmt_int(int(parsed_seed))
	var parsed_cell_m = _float_or_null(
		_field_or_null(_readiness, "cell_m"))
	if parsed_cell_m == null or float(parsed_cell_m) <= 0.0:
		missing.append(_missing_reason("cell_m"))
	else:
		row[COL_CELL_M] = _fmt_float(float(parsed_cell_m), 1)
	var parsed_total = _nonneg_int_or_null(
		_field_or_null(_readiness, "total"))
	if parsed_total == null:
		missing.append(_missing_reason("total"))
	else:
		row[COL_TOTAL] = _fmt_int(int(parsed_total))
	var parsed_ready = _nonneg_int_or_null(
		_field_or_null(_readiness, "ready"))
	if parsed_ready == null:
		missing.append(_missing_reason("ready_cells"))
	else:
		row[COL_READY_CELLS] = _fmt_int(int(parsed_ready))
	var parsed_blocked = _nonneg_int_or_null(
		_field_or_null(_readiness, "blocked"))
	if parsed_blocked == null:
		missing.append(_missing_reason("blocked"))
	else:
		row[COL_BLOCKED] = _fmt_int(int(parsed_blocked))
	var parsed_truncated = _bool_or_null(
		_field_or_null(_readiness, "truncated"))
	if parsed_truncated == null:
		missing.append(_missing_reason("truncated"))
	else:
		row[COL_TRUNCATED] = _yes_no(bool(parsed_truncated))
	var raw_reasons = _field_or_null(_readiness, "reasons")
	var reasons: Dictionary = raw_reasons if raw_reasons is Dictionary else {}
	var reason_columns := {
		"no_road": COL_NO_ROAD,
		"no_demand": COL_NO_DEMAND,
		"no_water": COL_NO_WATER,
		"no_power": COL_NO_POWER,
	}
	for code in reason_columns.keys():
		var count_value = _nonneg_int_or_null(
			_field_or_null(reasons, str(code))) \
			if raw_reasons is Dictionary else null
		if count_value == null:
			missing.append(_missing_reason(str(code)))
		else:
			row[int(reason_columns[code])] = _fmt_int(int(count_value))
	row[COL_MISSING] = _join_missing(missing)
	return row


func _cell_export_row(cell: Dictionary) -> Array:
	var row := _empty_export_row()
	row[COL_TYPE] = _t("base.ui.zone_growth.export.type.cell", "Cell")
	var missing: Array[String] = []
	var parsed_x = _int_or_null(_field_or_null(cell, "x"))
	if parsed_x == null:
		missing.append(_missing_reason("x"))
	else:
		row[COL_X] = _fmt_int(int(parsed_x))
	var parsed_z = _int_or_null(_field_or_null(cell, "z"))
	if parsed_z == null:
		missing.append(_missing_reason("z"))
	else:
		row[COL_Z] = _fmt_int(int(parsed_z))
	var raw_kind = _text_or_null(_field_or_null(cell, "kind"))
	if raw_kind == null or str(raw_kind).strip_edges().is_empty():
		missing.append(_missing_reason("kind"))
	else:
		row[COL_KIND] = _kind_label(str(raw_kind))
	var parsed_ready = _bool_or_null(_field_or_null(cell, "ready"))
	if parsed_ready == null:
		missing.append(_missing_reason("ready"))
	else:
		row[COL_READY] = _yes_no(bool(parsed_ready))
	var raw_reason = _text_or_null(_field_or_null(cell, "reason"))
	if raw_reason == null or str(raw_reason).strip_edges().is_empty():
		missing.append(_missing_reason("reason"))
	else:
		row[COL_REASON] = _cell_reason_label(str(raw_reason))
	var parsed_distance = _float_or_null(
		_field_or_null(cell, "road_distance_m"))
	if parsed_distance == null or float(parsed_distance) < 0.0:
		missing.append(_missing_reason("road_distance"))
	else:
		row[COL_ROAD_DISTANCE] = _fmt_float(float(parsed_distance), 1)
	var parsed_access = _bool_or_null(
		_field_or_null(cell, "road_access"))
	if parsed_access == null:
		missing.append(_missing_reason("road_access"))
	else:
		row[COL_ROAD_ACCESS] = _yes_no(bool(parsed_access))
	var parsed_demand = _bool_or_null(_field_or_null(cell, "demand"))
	if parsed_demand == null:
		missing.append(_missing_reason("demand"))
	else:
		row[COL_DEMAND] = _yes_no(bool(parsed_demand))
	var parsed_water = _bool_or_null(_field_or_null(cell, "water"))
	if parsed_water == null:
		missing.append(_missing_reason("water"))
	else:
		row[COL_WATER] = _yes_no(bool(parsed_water))
	var parsed_power = _bool_or_null(_field_or_null(cell, "power"))
	if parsed_power == null:
		missing.append(_missing_reason("power"))
	else:
		row[COL_POWER] = _yes_no(bool(parsed_power))
	var parsed_service = _bool_or_null(_field_or_null(cell, "service"))
	if parsed_service == null:
		missing.append(_missing_reason("service"))
	else:
		row[COL_SERVICE] = _yes_no(bool(parsed_service))
	var parsed_score = _float_or_null(_field_or_null(cell, "score"))
	if parsed_score == null:
		missing.append(_missing_reason("score"))
	else:
		row[COL_SCORE] = _fmt_float(float(parsed_score), 2)
	row[COL_MISSING] = _join_missing(missing)
	return row


func _plan_export_row() -> Array:
	var row := _empty_export_row()
	row[COL_TYPE] = _t("base.ui.zone_growth.export.type.plan", "Plan")
	var missing: Array[String] = []
	var raw_status = _text_or_null(_field_or_null(_plan, "status"))
	if raw_status == null or str(raw_status).strip_edges().is_empty():
		raw_status = _text_or_null(_field_or_null(_plan, "reason"))
	if raw_status == null or str(raw_status).strip_edges().is_empty():
		missing.append(_missing_reason("status"))
	else:
		row[COL_STATUS] = _plan_status_label(str(raw_status))
	var parsed_can_grow = _bool_or_null(
		_field_or_null(_plan, "can_grow"))
	if parsed_can_grow == null:
		missing.append(_missing_reason("can_grow"))
	else:
		row[COL_CAN_GROW] = _yes_no(bool(parsed_can_grow))
	var parsed_total = _nonneg_int_or_null(
		_field_or_null(_plan, "total"))
	if parsed_total == null:
		missing.append(_missing_reason("total"))
	else:
		row[COL_TOTAL] = _fmt_int(int(parsed_total))
	var parsed_ready = _nonneg_int_or_null(
		_field_or_null(_plan, "ready"))
	if parsed_ready == null:
		missing.append(_missing_reason("ready_cells"))
	else:
		row[COL_READY_CELLS] = _fmt_int(int(parsed_ready))
	var parsed_blocked = _nonneg_int_or_null(
		_field_or_null(_plan, "blocked"))
	if parsed_blocked == null:
		missing.append(_missing_reason("blocked"))
	else:
		row[COL_BLOCKED] = _fmt_int(int(parsed_blocked))
	var parsed_truncated = _bool_or_null(
		_field_or_null(_plan, "truncated"))
	if parsed_truncated == null:
		missing.append(_missing_reason("truncated"))
	else:
		row[COL_TRUNCATED] = _yes_no(bool(parsed_truncated))
	var raw_error = _text_or_null(
		_field_or_null(_plan, "placement_error"))
	if raw_error == null:
		missing.append(_missing_reason("placement_error"))
	elif not str(raw_error).is_empty():
		row[COL_PLACEMENT_ERROR] = str(raw_error)
	var parsed_seed = _nonneg_int_or_null(_field_or_null(_plan, "seed"))
	if parsed_seed == null:
		missing.append(_missing_reason("seed"))
	else:
		row[COL_SEED] = _fmt_int(int(parsed_seed))
	var parsed_cell_m = _float_or_null(_field_or_null(_plan, "cell_m"))
	if parsed_cell_m == null or float(parsed_cell_m) <= 0.0:
		missing.append(_missing_reason("cell_m"))
	else:
		row[COL_CELL_M] = _fmt_float(float(parsed_cell_m), 1)
	row[COL_MISSING] = _join_missing(missing)
	return row


func _candidate_export_row(candidate: Dictionary) -> Array:
	var row := _empty_export_row()
	row[COL_TYPE] = _t(
		"base.ui.zone_growth.export.type.candidate", "Candidate")
	var missing: Array[String] = []
	var parsed_x = _int_or_null(_field_or_null(candidate, "x"))
	if parsed_x == null:
		missing.append(_missing_reason("x"))
	else:
		row[COL_X] = _fmt_int(int(parsed_x))
	var parsed_z = _int_or_null(_field_or_null(candidate, "z"))
	if parsed_z == null:
		missing.append(_missing_reason("z"))
	else:
		row[COL_Z] = _fmt_int(int(parsed_z))
	var raw_kind = _text_or_null(_field_or_null(candidate, "kind"))
	if raw_kind == null or str(raw_kind).strip_edges().is_empty():
		missing.append(_missing_reason("kind"))
	else:
		row[COL_KIND] = _kind_label(str(raw_kind))
	var parsed_score = _float_or_null(
		_field_or_null(candidate, "score"))
	if parsed_score == null:
		missing.append(_missing_reason("score"))
	else:
		row[COL_SCORE] = _fmt_float(float(parsed_score), 2)
	var raw_starter = _text_or_null(
		_field_or_null(candidate, "starter_id"))
	if raw_starter == null or str(raw_starter).strip_edges().is_empty():
		missing.append(_missing_reason("starter_id"))
	else:
		row[COL_STARTER_ID] = str(raw_starter)
	var raw_blueprint = _text_or_null(
		_field_or_null(candidate, "blueprint_name"))
	if raw_blueprint == null or str(raw_blueprint).strip_edges().is_empty():
		missing.append(_missing_reason("blueprint"))
	else:
		row[COL_BLUEPRINT] = str(raw_blueprint)
	var parsed_center_x = _float_or_null(
		_field_or_null(candidate, "center_x"))
	if parsed_center_x == null:
		missing.append(_missing_reason("center_x"))
	else:
		row[COL_CENTER_X] = _fmt_float(float(parsed_center_x), 2)
	var parsed_center_z = _float_or_null(
		_field_or_null(candidate, "center_z"))
	if parsed_center_z == null:
		missing.append(_missing_reason("center_z"))
	else:
		row[COL_CENTER_Z] = _fmt_float(float(parsed_center_z), 2)
	var parsed_rotation = _int_or_null(
		_field_or_null(candidate, "rotation_deg"))
	if parsed_rotation == null:
		missing.append(_missing_reason("rotation"))
	else:
		row[COL_ROTATION] = _fmt_int(int(parsed_rotation))
	var parsed_footprint = _number_list_or_null(
		_field_or_null(candidate, "footprint"))
	if parsed_footprint == null:
		missing.append(_missing_reason("footprint"))
	else:
		row[COL_FOOTPRINT] = _fmt_number_list(parsed_footprint)
	var parsed_bounds = _number_list_or_null(
		_field_or_null(candidate, "bounds"))
	if parsed_bounds == null:
		missing.append(_missing_reason("bounds"))
	else:
		row[COL_BOUNDS] = _fmt_number_list(parsed_bounds)
	var parsed_material = _float_or_null(
		_field_or_null(candidate, "material_cost"))
	if parsed_material == null or float(parsed_material) < 0.0:
		missing.append(_missing_reason("material_cost"))
	else:
		row[COL_MATERIAL_COST] = _fmt_float(float(parsed_material), 2)
	var parsed_installment = _float_or_null(
		_field_or_null(candidate, "installment_cost"))
	if parsed_installment == null or float(parsed_installment) < 0.0:
		missing.append(_missing_reason("installment_cost"))
	else:
		row[COL_INSTALLMENT_COST] = _fmt_float(
			float(parsed_installment), 2)
	row[COL_MISSING] = _join_missing(missing)
	return row


func export_columns() -> Array:
	return [
		_t("base.ui.zone_growth.export.column.type", "Type"),
		_t("base.ui.zone_growth.export.column.x", "X"),
		_t("base.ui.zone_growth.export.column.z", "Z"),
		_t("base.ui.zone_growth.export.column.kind", "Kind"),
		_t("base.ui.zone_growth.export.column.ready", "Ready"),
		_t("base.ui.zone_growth.export.column.reason", "Reason"),
		_t("base.ui.zone_growth.export.column.road_distance", "Road distance (m)"),
		_t("base.ui.zone_growth.export.column.road_access", "Road access"),
		_t("base.ui.zone_growth.export.column.demand", "Demand"),
		_t("base.ui.zone_growth.export.column.water", "Water"),
		_t("base.ui.zone_growth.export.column.power", "Power"),
		_t("base.ui.zone_growth.export.column.service", "Service"),
		_t("base.ui.zone_growth.export.column.score", "Score"),
		_t("base.ui.zone_growth.export.column.total", "Total cells"),
		_t("base.ui.zone_growth.export.column.ready_cells", "Ready cells"),
		_t("base.ui.zone_growth.export.column.blocked", "Blocked cells"),
		_t("base.ui.zone_growth.export.column.truncated", "Truncated"),
		_t("base.ui.zone_growth.export.column.no_road", "No road"),
		_t("base.ui.zone_growth.export.column.no_demand", "No demand"),
		_t("base.ui.zone_growth.export.column.no_water", "No water"),
		_t("base.ui.zone_growth.export.column.no_power", "No power"),
		_t("base.ui.zone_growth.export.column.status", "Plan status"),
		_t("base.ui.zone_growth.export.column.can_grow", "Can grow"),
		_t("base.ui.zone_growth.export.column.placement_error", "Placement error"),
		_t("base.ui.zone_growth.export.column.seed", "Seed"),
		_t("base.ui.zone_growth.export.column.cell_m", "Cell size (m)"),
		_t("base.ui.zone_growth.export.column.starter_id", "Starter ID"),
		_t("base.ui.zone_growth.export.column.blueprint", "Blueprint"),
		_t("base.ui.zone_growth.export.column.center_x", "Center X"),
		_t("base.ui.zone_growth.export.column.center_z", "Center Z"),
		_t("base.ui.zone_growth.export.column.rotation", "Rotation (deg)"),
		_t("base.ui.zone_growth.export.column.footprint", "Footprint (m)"),
		_t("base.ui.zone_growth.export.column.bounds", "Bounds (m)"),
		_t("base.ui.zone_growth.export.column.material_cost", "Material cost"),
		_t("base.ui.zone_growth.export.column.installment_cost", "Installment cost"),
		_t("base.ui.zone_growth.export.column.missing", "Missing"),
	]


## Full modeled payload: a Summary row, then every evaluated cell in
## deterministic (x, z, kind) model order, then the Plan row when a plan
## payload is present, then the Candidate row when a candidate is present.
## Independent of UI caps, focus, confirmation state, and payload order.
func export_rows() -> Array:
	var rows: Array = []
	if not _populated():
		return rows
	rows.append(_summary_export_row())
	for cell in _ordered_export_cells():
		rows.append(_cell_export_row(cell))
	if not _plan.is_empty():
		rows.append(_plan_export_row())
	if not _plan_candidate.is_empty():
		rows.append(_candidate_export_row(_plan_candidate))
	return rows


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes
## using standard double-quote escaping so column shape survives round trips.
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


func _export_summary_text() -> String:
	var summary := _summary.text if _summary != null else ""
	if summary.is_empty() or summary == NOT_AVAILABLE:
		summary = _t(
			"base.ui.zone_growth.summary",
			"{total} painted cells · {ready} ready · {blocked} blocked",
			{
				"total": _fmt_int(int(_state.get("total", 0))),
				"ready": _fmt_int(int(_state.get("ready", 0))),
				"blocked": _fmt_int(int(_state.get("blocked", 0))),
			}
		)
	return _t(
		"base.ui.zone_growth.export.summary",
		"{title} — {summary}",
		{"title": _title.text, "summary": summary}
	)


func export_text() -> String:
	if not _populated():
		return ""
	var summary_line := _export_summary_text().replace("\n", " ")
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	return "# " + summary_line + "\n" + table + "\n"


func export_within_bounds() -> bool:
	if not _populated():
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


## Copy the full modeled zone growth data as TSV to the clipboard (headless
## reports the unavailable clipboard and still records the text). Unavailable,
## closed, and empty states refuse with explicit localized status.
func copy_zone_growth() -> Dictionary:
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
			"base.ui.zone_growth.copied",
			"Copied {rows} zone growth rows.",
			{"rows": _fmt_int(rows)}
		)
	else:
		msg = _t(
			"base.ui.zone_growth.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} zone growth rows recorded.",
			{"rows": _fmt_int(rows)}
		)
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled zone growth data as deterministic TSV. Writes
## through a `.tmp` sibling plus rename so a partial file never appears under
## the final name. Unavailable/closed/empty/oversized panels refuse before any
## filesystem write. `path` overrides `user://exports/zone_growth.tsv`.
func export_zone_growth(path: String = "") -> Dictionary:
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
			"base.ui.zone_growth.export_too_large",
			"Zone growth data too large to export."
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
			"base.ui.zone_growth.export_failed",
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
		"base.ui.zone_growth.exported",
		"Exported {rows} zone growth rows to {file}.",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	)
	_set_status(msg)
	_announce(msg, "export")
	return result


func copy_growth() -> Dictionary:
	return copy_zone_growth()


func export_growth(path: String = "") -> Dictionary:
	return export_zone_growth(path)


func _on_copy_pressed() -> void:
	copy_zone_growth()


func _on_export_pressed() -> void:
	export_zone_growth()


func _set_status(text: String) -> void:
	_status_text = _clip(text, A11Y_STATUS_LIMIT)
	if _status != null:
		_status.text = _status_text
		_status.visible = not _status_text.is_empty()
		_status.accessibility_name = _clip(_status_text, A11Y_NAME_LIMIT)
		_status.accessibility_description = _clip(
			_status_text, A11Y_DESCRIPTION_LIMIT)


# --- widget helpers --------------------------------------------------------

func _make_detail_label(node_name: String) -> Label:
	var label := Label.new()
	label.name = node_name
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 12)
	Design.set_color_role(label, &"font_color", DETAIL_ROLE)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.focus_mode = Control.FOCUS_NONE
	return label


func _make_confirm_button(node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.focus_mode = Control.FOCUS_NONE
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size = Vector2(0.0, 30.0)
	button.add_theme_font_size_override("font_size", 12)
	Design.set_style_role(button, &"focus", func() -> StyleBox: return _make_focus_ring())
	return button


func _make_action_button(fallback: String, node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = fallback
	button.focus_mode = Control.FOCUS_NONE
	button.disabled = true
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.custom_minimum_size = Vector2(112.0, 28.0)
	button.add_theme_font_size_override("font_size", 12)
	Design.set_refresh_role(button, "panel_action", _render_action_button.bind(button))
	_render_action_button(button)
	button.accessibility_name = fallback
	button.accessibility_description = fallback
	return button


func _sync_actions() -> void:
	var enabled := _populated() and is_inside_tree() and is_visible_in_tree()
	if _action_bar != null:
		_action_bar.visible = enabled
	if _copy_button != null:
		_copy_button.disabled = not enabled
		_copy_button.focus_mode = (
			Control.FOCUS_ALL if enabled else Control.FOCUS_NONE)
	if _export_button != null:
		_export_button.disabled = not enabled
		_export_button.focus_mode = (
			Control.FOCUS_ALL if enabled else Control.FOCUS_NONE)
	if not enabled and has_action_focus():
		_release_action_focus()


func _on_visibility_changed() -> void:
	if not is_inside_tree():
		return
	_sync_actions()


func _release_action_focus() -> void:
	if _copy_button != null and _copy_button.has_focus():
		_copy_button.release_focus()
	if _export_button != null and _export_button.has_focus():
		_export_button.release_focus()


func _switch_action(step: int) -> void:
	var actions: Array = [_copy_button, _export_button]
	var index := 0
	for i in actions.size():
		if (actions[i] as Button).has_focus():
			index = i
			break
	var next := posmod(index + step, actions.size())
	(actions[next] as Button).grab_focus()


func _activate_action() -> void:
	if _copy_button != null and _copy_button.has_focus():
		copy_zone_growth()
	elif _export_button != null and _export_button.has_focus():
		export_zone_growth()


## A control is a focus stop only while it is visible, enabled, and FOCUS_ALL.
## Ring links must skip anything else or arrows land on dead controls.
func _focus_stop(control: Control) -> bool:
	return control != null and is_instance_valid(control) and control.is_inside_tree() \
		and control.is_visible_in_tree() and control.focus_mode != Control.FOCUS_NONE \
		and not (control is BaseButton and (control as BaseButton).disabled)


func _wire_focus_ring() -> void:
	if not is_inside_tree():
		return
	if _grow_button != null:
		_grow_button.focus_neighbor_top = _grow_button.get_path()
		_grow_button.focus_neighbor_bottom = (
			_auto_grow_button.get_path()
			if _focus_stop(_auto_grow_button) else _grow_button.get_path())
	if _auto_grow_button != null:
		_auto_grow_button.focus_neighbor_top = (
			_grow_button.get_path()
			if _focus_stop(_grow_button) else _auto_grow_button.get_path())
		_auto_grow_button.focus_neighbor_bottom = (
			_copy_button.get_path()
			if _focus_stop(_copy_button) else _auto_grow_button.get_path())
	if _confirm_button != null and _cancel_button != null:
		_confirm_button.focus_neighbor_left = _cancel_button.get_path()
		_confirm_button.focus_neighbor_right = _cancel_button.get_path()
		_cancel_button.focus_neighbor_left = _confirm_button.get_path()
		_cancel_button.focus_neighbor_right = _confirm_button.get_path()
	_wire_action_neighbors()


func _wire_action_neighbors() -> void:
	if _copy_button == null or _export_button == null or not is_inside_tree():
		return
	_copy_button.focus_neighbor_left = _export_button.get_path()
	_copy_button.focus_neighbor_right = _export_button.get_path()
	_export_button.focus_neighbor_left = _copy_button.get_path()
	_export_button.focus_neighbor_right = _copy_button.get_path()
	var anchor: Control = _auto_grow_button
	if anchor == null:
		anchor = _copy_button
	_copy_button.focus_neighbor_top = anchor.get_path()
	_export_button.focus_neighbor_top = anchor.get_path()
	_copy_button.focus_neighbor_bottom = anchor.get_path()
	_export_button.focus_neighbor_bottom = anchor.get_path()


func _make_focus_ring() -> StyleBoxFlat:
	return Design.box(Color(Design.accent(), 0.14), Design.focus(), 2, 5, Vector4.ZERO)



func _render_action_button(button: Button) -> void:
	var normal := Design.box(
		Color(Design.surface_alt(), 0.72),
		Color(Design.border_strong(), 0.8),
		1, 4, Vector4(4, 4, 4, 4)
	)
	button.add_theme_stylebox_override("normal", normal)
	var hover := Design.box(
		Color(Design.surface_raised(), 0.85),
		Color(Design.accent(), 0.7),
		1, 4, Vector4(4, 4, 4, 4)
	)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", hover)
	button.add_theme_stylebox_override("focus", _make_focus_ring())
	for item in ["font_color", "font_focus_color", "font_hover_color", "font_pressed_color"]:
		button.add_theme_color_override(item, Design.text())


func _reveal_settle_confirm() -> void:
	if _confirm_tween != null:
		UiMotion.cancel(_confirm_tween, _confirm_box, 1.0)
		_confirm_tween = null
	if _confirm_box != null:
		_confirm_box.modulate.a = 1.0
