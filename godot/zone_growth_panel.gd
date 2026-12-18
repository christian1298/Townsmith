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

const REVEAL_SECONDS := 0.10
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_LIMIT := 120
const A11Y_LIVE_POLITE := 1
const NOT_AVAILABLE := "—"

const TEXT_COLOR := Color(0.88, 0.91, 0.95)
const DETAIL_COLOR := Color(0.66, 0.71, 0.78)
const REASON_COLOR := Color(0.94, 0.78, 0.58)
const CONFIRM_COLOR := Color(0.98, 0.88, 0.55)
const FOCUS_BORDER := Color(0.98, 0.78, 0.25, 0.85)
const FOCUS_FILL := Color(0.08, 0.1, 0.14, 0.86)

var _i18n
var _title: Label
var _summary: Label
var _reasons: Label
var _candidate_label: Label
var _reason_label: Label
var _grow_button: Button
var _auto_grow_button: Button
var _live: Label
var _confirm_box: VBoxContainer
var _confirm_label: Label
var _confirm_row: HBoxContainer
var _confirm_button: Button
var _cancel_button: Button

var _state: Dictionary = {}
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
var _announce_count := 0
var _last_reveal_instant := true
var _reveal_tween = null
var _confirm_tween = null


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 2)

	_title = Label.new()
	_title.name = "ZoneGrowthTitle"
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_summary = Label.new()
	_summary.name = "ZoneGrowthSummary"
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", 13)
	_summary.add_theme_color_override("font_color", TEXT_COLOR)
	_summary.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_summary.focus_mode = Control.FOCUS_NONE
	add_child(_summary)

	_reasons = Label.new()
	_reasons.name = "ZoneGrowthReasons"
	_reasons.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_reasons.add_theme_font_size_override("font_size", 12)
	_reasons.add_theme_color_override("font_color", DETAIL_COLOR)
	_reasons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reasons.focus_mode = Control.FOCUS_NONE
	add_child(_reasons)

	_candidate_label = _make_detail_label("ZoneGrowthCandidate")
	_candidate_label.add_theme_color_override("font_color", TEXT_COLOR)
	_candidate_label.visible = false
	add_child(_candidate_label)

	_reason_label = _make_detail_label("ZoneGrowthPlanReason")
	_reason_label.add_theme_color_override("font_color", REASON_COLOR)
	_reason_label.visible = false
	add_child(_reason_label)

	_grow_button = Button.new()
	_grow_button.name = "GrowNext"
	_grow_button.focus_mode = Control.FOCUS_NONE
	_grow_button.flat = true
	_grow_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_grow_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_grow_button.custom_minimum_size = Vector2(0.0, 28.0)
	_grow_button.add_theme_font_size_override("font_size", 13)
	_grow_button.add_theme_color_override("font_color", TEXT_COLOR)
	_grow_button.add_theme_color_override("font_focus_color", TEXT_COLOR)
	_grow_button.add_theme_color_override("font_hover_color", TEXT_COLOR)
	_grow_button.add_theme_color_override("font_disabled_color", DETAIL_COLOR)
	_grow_button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	_grow_button.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
	_grow_button.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
	_grow_button.add_theme_stylebox_override("disabled", StyleBoxEmpty.new())
	_grow_button.add_theme_stylebox_override("focus", _make_focus_ring())
	_grow_button.pressed.connect(_on_grow_pressed)
	add_child(_grow_button)

	_auto_grow_button = Button.new()
	_auto_grow_button.name = "AutoGrowToggle"
	_auto_grow_button.focus_mode = Control.FOCUS_ALL
	_auto_grow_button.flat = true
	_auto_grow_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_auto_grow_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_auto_grow_button.custom_minimum_size = Vector2(0.0, 28.0)
	_auto_grow_button.add_theme_font_size_override("font_size", 13)
	_auto_grow_button.add_theme_color_override("font_color", TEXT_COLOR)
	_auto_grow_button.add_theme_color_override("font_focus_color", TEXT_COLOR)
	_auto_grow_button.add_theme_color_override("font_hover_color", TEXT_COLOR)
	_auto_grow_button.add_theme_color_override("font_disabled_color", DETAIL_COLOR)
	_auto_grow_button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	_auto_grow_button.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
	_auto_grow_button.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
	_auto_grow_button.add_theme_stylebox_override("disabled", StyleBoxEmpty.new())
	_auto_grow_button.add_theme_stylebox_override("focus", _make_focus_ring())
	_auto_grow_button.pressed.connect(_on_auto_grow_pressed)
	add_child(_auto_grow_button)

	_live = Label.new()
	_live.name = "ZoneGrowthLive"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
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
	_confirm_label.add_theme_color_override("font_color", CONFIRM_COLOR)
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

	_refresh_titles()
	_apply_empty()


func _ready() -> void:
	_wire_focus_ring()


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_titles()
	if _empty:
		_apply_empty()
	else:
		_apply_values()
		_apply_plan()


## Rewrite the section from one `zone_growth_readiness(seed)` payload and,
## optionally, one `zone_growth_plan(seed)` payload.
## Returns the normalized counts for callers and the smoke.
func refresh(data: Dictionary, plan: Dictionary = {}) -> Dictionary:
	_refresh_titles()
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


func announce_count() -> int:
	return _announce_count


func live_label() -> Label:
	return _live


func focus_first() -> bool:
	if focus_grow():
		return true
	return focus_auto_grow()


func has_control_focus() -> bool:
	if _grow_button != null and _grow_button.has_focus():
		return true
	if _auto_grow_button != null and _auto_grow_button.has_focus():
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
	return handle_pad("ui_accept")


## Handle the pad actions the section owns while its controls have focus.
## Up/Down cross-section movement is owned by the world; Cancel when no
## confirmation is open falls through so B closes the dashboard normally.
func handle_pad(action: String) -> bool:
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
	}


func a11y_descriptions() -> Dictionary:
	return {
		"title": _title.accessibility_description,
		"summary": _summary.accessibility_description,
		"reasons": _reasons.accessibility_description,
		"auto_grow": (
			_auto_grow_button.accessibility_description
			if _auto_grow_button != null else ""),
	}


func accessibility_snapshot() -> Dictionary:
	return {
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
	if _live != null:
		_live.accessibility_name = _clip(
			_t("base.ui.zone_growth.auto_grow.a11y.live", "Auto-grow announcements"),
			A11Y_NAME_LIMIT)
		_live.accessibility_description = _clip(
			_t(
				"base.ui.zone_growth.auto_grow.a11y.live_desc",
				"Auto-grow toggle and automatic growth announcements."),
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


func _announce(text: String, kind: String) -> void:
	var message := _clip(text, A11Y_LIVE_LIMIT)
	if _live == null:
		return
	_live.text = message
	_live.accessibility_name = _clip(
		_t("base.ui.zone_growth.auto_grow.a11y.live", "Auto-grow announcements"),
		A11Y_NAME_LIMIT)
	_live.accessibility_description = message
	_live.accessibility_live = A11Y_LIVE_POLITE
	_last_announcement = message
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


# --- widget helpers --------------------------------------------------------

func _make_detail_label(node_name: String) -> Label:
	var label := Label.new()
	label.name = node_name
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 12)
	label.add_theme_color_override("font_color", DETAIL_COLOR)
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
	button.add_theme_stylebox_override("focus", _make_focus_ring())
	return button


func _wire_focus_ring() -> void:
	if _grow_button != null:
		_grow_button.focus_neighbor_top = _grow_button.get_path()
		_grow_button.focus_neighbor_bottom = (
			_auto_grow_button.get_path()
			if _auto_grow_button != null else _grow_button.get_path())
	if _auto_grow_button != null:
		_auto_grow_button.focus_neighbor_top = (
			_grow_button.get_path()
			if _grow_button != null else _auto_grow_button.get_path())
		_auto_grow_button.focus_neighbor_bottom = _auto_grow_button.get_path()
	if _confirm_button != null and _cancel_button != null:
		_confirm_button.focus_neighbor_left = _cancel_button.get_path()
		_confirm_button.focus_neighbor_right = _cancel_button.get_path()
		_cancel_button.focus_neighbor_left = _confirm_button.get_path()
		_cancel_button.focus_neighbor_right = _confirm_button.get_path()


func _make_focus_ring() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = FOCUS_FILL
	ring.border_color = FOCUS_BORDER
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	return ring


func _reveal_settle_confirm() -> void:
	if _confirm_tween != null:
		UiMotion.cancel(_confirm_tween, _confirm_box, 1.0)
		_confirm_tween = null
	if _confirm_box != null:
		_confirm_box.modulate.a = 1.0
