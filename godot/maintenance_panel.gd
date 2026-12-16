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

const REVEAL_SECONDS := 0.10
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const NOT_AVAILABLE := "—"

const TEXT_COLOR := Color(0.88, 0.91, 0.95)
const HEADER_COLOR := Color(0.7, 0.76, 0.85)
const DETAIL_COLOR := Color(0.66, 0.71, 0.78)
const REASON_COLOR := Color(0.94, 0.78, 0.58)
const CONFIRM_COLOR := Color(0.98, 0.88, 0.55)
const FOCUS_BORDER := Color(0.98, 0.78, 0.25, 0.85)
const FOCUS_FILL := Color(0.08, 0.1, 0.14, 0.86)

var _i18n
var _title: Label
var _eligible_label: Label
var _cost_label: Label
var _skips_label: Label
var _reason_label: Label
var _repair_button: Button
var _confirm_box: VBoxContainer
var _confirm_label: Label
var _confirm_row: HBoxContainer
var _confirm_button: Button
var _cancel_button: Button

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
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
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
	_reason_label.add_theme_color_override("font_color", REASON_COLOR)
	_reason_label.visible = false
	add_child(_reason_label)

	_repair_button = Button.new()
	_repair_button.name = "RepairAll"
	_repair_button.focus_mode = Control.FOCUS_ALL
	_repair_button.flat = true
	_repair_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_repair_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_repair_button.custom_minimum_size = Vector2(0.0, 28.0)
	_repair_button.add_theme_font_size_override("font_size", 13)
	_repair_button.add_theme_color_override("font_color", TEXT_COLOR)
	_repair_button.add_theme_color_override("font_focus_color", TEXT_COLOR)
	_repair_button.add_theme_color_override("font_hover_color", TEXT_COLOR)
	_repair_button.add_theme_color_override("font_disabled_color", DETAIL_COLOR)
	_repair_button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	_repair_button.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
	_repair_button.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
	_repair_button.add_theme_stylebox_override("disabled", StyleBoxEmpty.new())
	_repair_button.add_theme_stylebox_override("focus", _make_focus_ring())
	_repair_button.pressed.connect(_on_repair_pressed)
	add_child(_repair_button)

	_confirm_box = VBoxContainer.new()
	_confirm_box.name = "MaintenanceConfirm"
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

	_confirm_button = _make_confirm_button("ConfirmRepairAll")
	_confirm_button.pressed.connect(_on_confirm_pressed)
	_confirm_row.add_child(_confirm_button)

	_cancel_button = _make_confirm_button("CancelRepairAll")
	_cancel_button.pressed.connect(_on_cancel_pressed)
	_confirm_row.add_child(_cancel_button)

	_refresh_labels()


func _ready() -> void:
	_wire_focus_ring()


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
	_reveal_tween = UiMotion.fade_in(self, REVEAL_SECONDS)
	_last_reveal_instant = UiMotion.duration(REVEAL_SECONDS) <= 0.0
	if _last_reveal_instant:
		modulate.a = 1.0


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
	if _repair_button == null or not _repair_button.is_visible_in_tree():
		return false
	if _repair_button.disabled:
		return false
	_repair_button.grab_focus()
	return _repair_button.has_focus()


func has_control_focus() -> bool:
	if _repair_button != null and _repair_button.has_focus():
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
	if action == "ui_accept":
		if _repair_button != null and _repair_button.has_focus():
			if not _repair_button.disabled:
				_on_repair_pressed()
			return true
	return false


func accessibility_snapshot() -> Dictionary:
	return {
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
	button.focus_mode = Control.FOCUS_ALL
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size = Vector2(0.0, 30.0)
	button.add_theme_font_size_override("font_size", 12)
	button.add_theme_stylebox_override("focus", _make_focus_ring())
	return button


func _wire_focus_ring() -> void:
	if _repair_button != null:
		_repair_button.focus_neighbor_top = _repair_button.get_path()
		_repair_button.focus_neighbor_bottom = _repair_button.get_path()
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
