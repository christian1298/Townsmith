extends VBoxContainer

## "Loans & debt" section for the F1 city dashboard (docs/53, docs/57 §5.14,
## docs/101, docs/100 B-100).
##
## The section consumes the treasury state payload (`economy_state()`), which
## carries the additive `loans` array. It never writes a store or a save: every
## active loan is listed read-only with original amount, remaining principal,
## daily interest and payment, next payment, remaining term, projected total,
## and projected payoff day. Pressing **Repay** opens an inline confirmation
## with a numeric amount field (defaulting to the full remaining principal),
## decrease/increase step buttons, and a live quote of the exact charge and
## resulting treasury/principal with focus on **Cancel**. Invalid input stays
## open with a localized error and changes nothing; confirming emits
## `repay_requested` once for the world to call
## `economy_repay_loan(seed, index, amount)`.

signal repay_requested(index: int, amount: float)

const UiMotion = preload("res://ui_motion.gd")

const MAX_ROWS := 8
const REVEAL_SECONDS := 0.10
const REPAY_STEP := 1_000.0
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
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
var _empty: Label
var _reason: Label
var _row_widgets: Array[Dictionary] = []
var _loans: Array[Dictionary] = []
var _available := false
var _open_economy := false
var _balance := 0.0
var _confirm_box: VBoxContainer
var _confirm_label: Label
var _confirm_treasury: Label
var _confirm_principal: Label
var _amount_label: Label
var _amount_row: HBoxContainer
var _amount_dec_button: Button
var _amount_edit: LineEdit
var _amount_inc_button: Button
var _confirm_error: Label
var _confirm_button: Button
var _cancel_button: Button
var _confirm_open := false
var _confirm_row := -1
var _confirm_index := -1
var _confirm_amount := 0.0
var _confirm_balance_before := 0.0
var _confirm_principal_before := 0.0
var _amount_seen_text := ""
var _amount_error_code := ""
var _confirm_refusal_code := ""
var _last_refusal := ""
var _last_reveal_instant := true
var _reveal_tween = null
var _confirm_tween = null


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	add_theme_constant_override("separation", 3)
	accessibility_name = _t("base.ui.debt.a11y.title", "Loans & debt")
	accessibility_description = _clip(
		_t("base.ui.debt.a11y.description", "Active loans and early repayment."),
		A11Y_DESCRIPTION_LIMIT)

	_title = Label.new()
	_title.name = "LoansTitle"
	_title.add_theme_font_size_override("font_size", 15)
	_title.add_theme_color_override("font_color", TEXT_COLOR)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_summary = _make_detail_label("LoansSummary")
	add_child(_summary)

	_empty = _make_detail_label("LoansEmpty")
	_empty.visible = false
	add_child(_empty)

	_reason = _make_detail_label("LoansReason")
	_reason.add_theme_color_override("font_color", REASON_COLOR)
	_reason.visible = false
	add_child(_reason)

	for row_index in MAX_ROWS:
		_add_row_widget(row_index)

	_confirm_box = VBoxContainer.new()
	_confirm_box.name = "LoansConfirm"
	_confirm_box.visible = false
	_confirm_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_confirm_box.add_theme_constant_override("separation", 2)
	add_child(_confirm_box)

	_confirm_label = Label.new()
	_confirm_label.name = "ConfirmLabel"
	_confirm_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm_label.add_theme_font_size_override("font_size", 12)
	_confirm_label.add_theme_color_override("font_color", CONFIRM_COLOR)
	_confirm_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_confirm_label.focus_mode = Control.FOCUS_NONE
	_confirm_box.add_child(_confirm_label)

	_confirm_treasury = _make_detail_label("ConfirmTreasury")
	_confirm_box.add_child(_confirm_treasury)

	_confirm_principal = _make_detail_label("ConfirmPrincipal")
	_confirm_box.add_child(_confirm_principal)

	_amount_label = _make_detail_label("AmountLabel")
	_amount_label.add_theme_color_override("font_color", TEXT_COLOR)
	_confirm_box.add_child(_amount_label)

	_amount_row = HBoxContainer.new()
	_amount_row.name = "AmountControls"
	_amount_row.add_theme_constant_override("separation", 4)
	_confirm_box.add_child(_amount_row)

	_amount_dec_button = _make_step_button("AmountDecrease")
	_amount_dec_button.text = "−"
	_amount_dec_button.pressed.connect(_on_amount_step_pressed.bind(-1))
	_amount_row.add_child(_amount_dec_button)

	_amount_edit = LineEdit.new()
	_amount_edit.name = "AmountInput"
	_amount_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_amount_edit.custom_minimum_size = Vector2(110.0, 30.0)
	_amount_edit.max_length = 24
	_amount_edit.select_all_on_focus = true
	_amount_edit.add_theme_font_size_override("font_size", 12)
	_amount_edit.add_theme_color_override("font_color", TEXT_COLOR)
	_amount_edit.add_theme_color_override("font_placeholder_color", DETAIL_COLOR)
	_amount_edit.add_theme_stylebox_override("normal", _make_input_box())
	_amount_edit.add_theme_stylebox_override("focus", _make_input_focus_ring())
	_amount_edit.text_changed.connect(_on_amount_text_changed)
	_amount_edit.text_submitted.connect(_on_amount_submitted)
	_amount_edit.gui_input.connect(_on_amount_gui_input)
	_amount_row.add_child(_amount_edit)

	_amount_inc_button = _make_step_button("AmountIncrease")
	_amount_inc_button.text = "+"
	_amount_inc_button.pressed.connect(_on_amount_step_pressed.bind(1))
	_amount_row.add_child(_amount_inc_button)

	_confirm_error = Label.new()
	_confirm_error.name = "ConfirmError"
	_confirm_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm_error.add_theme_font_size_override("font_size", 12)
	_confirm_error.add_theme_color_override("font_color", REASON_COLOR)
	_confirm_error.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_confirm_error.focus_mode = Control.FOCUS_NONE
	_confirm_error.accessibility_live = 1
	_confirm_error.visible = false
	_confirm_box.add_child(_confirm_error)

	var confirm_row := HBoxContainer.new()
	confirm_row.name = "ConfirmButtons"
	confirm_row.add_theme_constant_override("separation", 6)
	_confirm_box.add_child(confirm_row)

	_confirm_button = _make_confirm_button("ConfirmRepay")
	_confirm_button.pressed.connect(_on_confirm_pressed)
	confirm_row.add_child(_confirm_button)

	_cancel_button = _make_confirm_button("CancelRepay")
	_cancel_button.pressed.connect(_on_cancel_pressed)
	confirm_row.add_child(_cancel_button)

	_refresh_labels()
	_apply_state()


func _ready() -> void:
	_wire_focus_ring()


func configure(i18n) -> void:
	_i18n = i18n
	_refresh_labels()
	_apply_state()


## Rewrite the section from one `economy_state()` payload. Returns a normalized
## snapshot for callers and the smoke. Never mutates the payload or bridge.
func refresh(data: Dictionary) -> Dictionary:
	var state: Dictionary = data.duplicate(true) if data is Dictionary else {}
	_available = bool(state.get("ok", false))
	_open_economy = _available and bool(state.get("open", false))
	_balance = float(state.get("balance", 0.0)) if _open_economy else 0.0
	var parsed: Array[Dictionary] = []
	if _open_economy:
		var raw_loans = state.get("loans", [])
		if raw_loans is Array:
			for raw in raw_loans:
				if not (raw is Dictionary):
					continue
				var loan: Dictionary = raw
				var entry := _parse_loan(loan, parsed.size())
				parsed.append(entry)
	_loans = parsed
	# A stale confirmation names values that no longer match the treasury or
	# the loan it quoted (including a partial amount edited by the player).
	if _confirm_open:
		if not _row_confirmable(_confirm_row) \
				or int(_loans[_confirm_row].get("index", -1)) != _confirm_index \
				or absf(float(_loans[_confirm_row].get("balance", 0.0)) - _confirm_principal_before) > 0.001 \
				or absf(_balance - _confirm_balance_before) > 0.001:
			_reset_confirm()
	if _last_refusal != "" and not _open_economy:
		_last_refusal = ""
	_apply_state()
	return _snapshot()


func reveal() -> void:
	_reveal_tween = UiMotion.fade_in(self, REVEAL_SECONDS)
	_last_reveal_instant = UiMotion.duration(REVEAL_SECONDS) <= 0.0
	if _last_reveal_instant:
		modulate.a = 1.0


func last_reveal_instant() -> bool:
	return _last_reveal_instant


func set_refusal(code: String) -> void:
	_last_refusal = code
	if confirm_open():
		_confirm_refusal_code = code
		_apply_confirm()
	_refresh_reason()


func clear_refusal() -> void:
	_last_refusal = ""
	if confirm_open():
		_confirm_refusal_code = ""
		_apply_confirm()
	_refresh_reason()


func refusal_code() -> String:
	return _last_refusal


func refusal_text_for(code: String) -> String:
	return _reason_text_for(code)


# --- smoke / integration interface -----------------------------------------

func title_text() -> String:
	return _title.text if _title != null else ""


func summary_text() -> String:
	return _summary.text if _summary != null else ""


func empty_text() -> String:
	return _empty.text if _empty != null else ""


func empty_visible() -> bool:
	return _empty != null and _empty.visible


func reason_text() -> String:
	return _reason.text if _reason != null and _reason.visible else ""


func available() -> bool:
	return _available and _open_economy


func row_count() -> int:
	return _loans.size()


func row_data(row_index: int) -> Dictionary:
	if row_index < 0 or row_index >= _loans.size():
		return {}
	return _loans[row_index].duplicate(true)


func row_text(row_index: int) -> String:
	if row_index < 0 or row_index >= _row_widgets.size():
		return ""
	var widget: Dictionary = _row_widgets[row_index]
	return "%s\n%s\n%s\n%s" % [
		str((widget["title"] as Label).text),
		str((widget["detail1"] as Label).text),
		str((widget["detail2"] as Label).text),
		str((widget["detail3"] as Label).text),
	]


func repay_button_text(row_index: int) -> String:
	if row_index < 0 or row_index >= _row_widgets.size():
		return ""
	return str((_row_widgets[row_index]["button"] as Button).text)


func row_a11y_snapshot(row_index: int) -> Dictionary:
	if row_index < 0 or row_index >= _row_widgets.size():
		return {}
	var widget: Dictionary = _row_widgets[row_index]
	var button: Button = widget["button"]
	return {
		"title": {
			"name": (widget["title"] as Label).accessibility_name,
			"description": (widget["title"] as Label).accessibility_description,
		},
		"detail1": {
			"name": (widget["detail1"] as Label).accessibility_name,
			"description": (widget["detail1"] as Label).accessibility_description,
		},
		"detail2": {
			"name": (widget["detail2"] as Label).accessibility_name,
			"description": (widget["detail2"] as Label).accessibility_description,
		},
		"detail3": {
			"name": (widget["detail3"] as Label).accessibility_name,
			"description": (widget["detail3"] as Label).accessibility_description,
		},
		"button": {
			"name": button.accessibility_name,
			"description": button.accessibility_description,
		},
	}


func accessibility_snapshot() -> Dictionary:
	var rows: Array = []
	for index in _loans.size():
		rows.append(row_a11y_snapshot(index))
	return {
		"title": {
			"name": accessibility_name,
			"description": accessibility_description,
		},
		"summary": {
			"name": _summary.accessibility_name if _summary != null else "",
			"description": _summary.accessibility_description if _summary != null else "",
		},
		"empty": {
			"name": _empty.accessibility_name if _empty != null else "",
			"description": _empty.accessibility_description if _empty != null else "",
		},
		"rows": rows,
		"confirm": {
			"open": confirm_open(),
			"label": {
				"name": _confirm_label.accessibility_name if _confirm_label != null else "",
				"description": _confirm_label.accessibility_description if _confirm_label != null else "",
			},
			"treasury": {
				"name": _confirm_treasury.accessibility_name if _confirm_treasury != null else "",
			},
			"principal": {
				"name": _confirm_principal.accessibility_name if _confirm_principal != null else "",
			},
			"amount_label": {
				"name": _amount_label.accessibility_name if _amount_label != null else "",
				"description": _amount_label.accessibility_description if _amount_label != null else "",
			},
			"amount": {
				"name": _amount_edit.accessibility_name if _amount_edit != null else "",
				"description": _amount_edit.accessibility_description if _amount_edit != null else "",
			},
			"amount_dec": {
				"name": _amount_dec_button.accessibility_name if _amount_dec_button != null else "",
				"description": _amount_dec_button.accessibility_description if _amount_dec_button != null else "",
			},
			"amount_inc": {
				"name": _amount_inc_button.accessibility_name if _amount_inc_button != null else "",
				"description": _amount_inc_button.accessibility_description if _amount_inc_button != null else "",
			},
			"error": {
				"visible": _confirm_error.visible if _confirm_error != null else false,
				"name": _confirm_error.accessibility_name if _confirm_error != null else "",
				"description": _confirm_error.accessibility_description if _confirm_error != null else "",
			},
			"confirm_button": {
				"name": _confirm_button.accessibility_name if _confirm_button != null else "",
				"description": _confirm_button.accessibility_description if _confirm_button != null else "",
			},
			"cancel_button": {
				"name": _cancel_button.accessibility_name if _cancel_button != null else "",
				"description": _cancel_button.accessibility_description if _cancel_button != null else "",
			},
		},
	}


func confirm_open() -> bool:
	return _confirm_open and _confirm_box != null and _confirm_box.visible


func confirm_text() -> String:
	if not confirm_open():
		return ""
	return _confirm_label.text if _confirm_label != null else ""


func confirm_treasury_text() -> String:
	if not confirm_open():
		return ""
	return _confirm_treasury.text if _confirm_treasury != null else ""


func confirm_principal_text() -> String:
	if not confirm_open():
		return ""
	return _confirm_principal.text if _confirm_principal != null else ""


func confirm_button_text() -> String:
	return _confirm_button.text if _confirm_button != null else ""


func cancel_button_text() -> String:
	return _cancel_button.text if _cancel_button != null else ""


func confirm_index() -> int:
	return _confirm_index if _confirm_open else -1


func confirm_amount() -> float:
	return _confirm_amount if _confirm_open else 0.0


func amount_label_text() -> String:
	return _amount_label.text if _amount_label != null else ""


func amount_input_text() -> String:
	return _amount_edit.text if _amount_edit != null else ""


func amount_input_node() -> LineEdit:
	return _amount_edit


func amount_error_code() -> String:
	return _amount_error_code if _confirm_open else ""


func confirm_error_code() -> String:
	if not _confirm_open:
		return ""
	if _amount_error_code != "":
		return _amount_error_code
	return _confirm_refusal_code


func confirm_error_text() -> String:
	if not confirm_open() or _confirm_error == null or not _confirm_error.visible:
		return ""
	return _confirm_error.text


func confirm_error_visible() -> bool:
	return confirm_open() and _confirm_error != null and _confirm_error.visible


func step_amount_up() -> bool:
	if not confirm_open():
		return false
	_on_amount_step_pressed(1)
	return true


func step_amount_down() -> bool:
	if not confirm_open():
		return false
	_on_amount_step_pressed(-1)
	return true


func focused_row() -> int:
	for index in _loans.size():
		var button: Button = _row_widgets[index]["button"]
		if button.has_focus():
			return index
	return -1


func has_control_focus() -> bool:
	if focused_row() >= 0:
		return true
	if _confirm_open:
		if _confirm_button != null and _confirm_button.has_focus():
			return true
		if _cancel_button != null and _cancel_button.has_focus():
			return true
		if _amount_edit != null and _amount_edit.has_focus():
			return true
		if _amount_dec_button != null and _amount_dec_button.has_focus():
			return true
		if _amount_inc_button != null and _amount_inc_button.has_focus():
			return true
	return false


func focused_control_id() -> String:
	var row := focused_row()
	if row >= 0:
		return "repay_%d" % row
	if _confirm_open:
		if _amount_dec_button != null and _amount_dec_button.has_focus():
			return "amount_dec"
		if _amount_edit != null and _amount_edit.has_focus():
			return "amount"
		if _amount_inc_button != null and _amount_inc_button.has_focus():
			return "amount_inc"
		if _confirm_button != null and _confirm_button.has_focus():
			return "confirm"
		if _cancel_button != null and _cancel_button.has_focus():
			return "cancel"
	return ""


func focus_first() -> bool:
	for index in _loans.size():
		if _focus_row(index):
			return true
	return false


func focus_last() -> bool:
	for index in range(_loans.size() - 1, -1, -1):
		if _focus_row(index):
			return true
	return false


func focus_cancel() -> bool:
	if not confirm_open() or _cancel_button == null:
		return false
	_cancel_button.grab_focus()
	return _cancel_button.has_focus()


func focus_confirm() -> bool:
	if not confirm_open() or _confirm_button == null:
		return false
	_confirm_button.grab_focus()
	return _confirm_button.has_focus()


func focus_amount() -> bool:
	if not confirm_open() or _amount_edit == null:
		return false
	_amount_edit.grab_focus()
	return _amount_edit.has_focus()


func focus_amount_dec() -> bool:
	if not confirm_open() or _amount_dec_button == null:
		return false
	_amount_dec_button.grab_focus()
	return _amount_dec_button.has_focus()


func focus_amount_inc() -> bool:
	if not confirm_open() or _amount_inc_button == null:
		return false
	_amount_inc_button.grab_focus()
	return _amount_inc_button.has_focus()


func press_repay_at(row_index: int) -> bool:
	if not _row_confirmable(row_index):
		return false
	var button: Button = _row_widgets[row_index]["button"]
	if button.disabled or not button.is_visible_in_tree():
		return false
	_open_confirm(row_index)
	return confirm_open()


func confirm_repay() -> bool:
	if not confirm_open():
		return false
	_on_confirm_pressed()
	return true


func cancel_repay() -> bool:
	if not confirm_open():
		return false
	_on_cancel_pressed()
	return not confirm_open()


func cancel_confirm() -> bool:
	if not confirm_open():
		return false
	_on_cancel_pressed()
	return true


func dismiss_confirm() -> void:
	_reset_confirm()


func handle_accept() -> bool:
	if not has_control_focus():
		return false
	return handle_pad("ui_accept")


func handle_pad(action: String) -> bool:
	if _confirm_open:
		var on_amount := _amount_control_focused()
		match action:
			"ui_left":
				if on_amount:
					_move_amount_focus(-1)
				else:
					focus_cancel()
				return true
			"ui_right":
				if on_amount:
					_move_amount_focus(1)
				else:
					focus_confirm()
				return true
			"ui_up", "ui_down":
				if on_amount:
					focus_cancel()
				else:
					focus_amount()
				return true
			"ui_accept":
				if _cancel_button.has_focus():
					_on_cancel_pressed()
				elif _confirm_button.has_focus():
					_on_confirm_pressed()
				elif _amount_dec_button.has_focus():
					_on_amount_step_pressed(-1)
				elif _amount_inc_button.has_focus():
					_on_amount_step_pressed(1)
				elif _amount_edit.has_focus():
					_on_amount_submitted(_amount_edit.text)
				return true
			"ui_cancel":
				_on_cancel_pressed()
				return true
		return false
	var row := focused_row()
	if action == "ui_accept":
		if row >= 0:
			_open_confirm(row)
			return confirm_open()
		return false
	if action == "ui_down":
		if _loans.is_empty():
			return false
		var next_row := (row + 1) % _loans.size() if row >= 0 else 0
		return _focus_row(next_row)
	if action == "ui_up":
		if row <= 0:
			return false
		return _focus_row(row - 1)
	return false


func focus_neighbors_ok() -> bool:
	var ok := true
	for index in _loans.size():
		var button: Button = _row_widgets[index]["button"]
		if button.focus_neighbor_top.is_empty() or button.focus_neighbor_bottom.is_empty():
			ok = false
		if not button.has_theme_stylebox_override("focus"):
			ok = false
	if _confirm_button == null or _cancel_button == null \
			or _amount_edit == null or _amount_dec_button == null \
			or _amount_inc_button == null:
		return false
	for control in [_confirm_button, _cancel_button]:
		if control.focus_neighbor_left.is_empty() or control.focus_neighbor_right.is_empty():
			ok = false
		if control.focus_neighbor_top.is_empty() or control.focus_neighbor_bottom.is_empty():
			ok = false
	for control in [_amount_edit, _amount_dec_button, _amount_inc_button]:
		if control.focus_neighbor_left.is_empty() or control.focus_neighbor_right.is_empty():
			ok = false
		if control.focus_neighbor_top.is_empty() or control.focus_neighbor_bottom.is_empty():
			ok = false
		if not control.has_theme_stylebox_override("focus"):
			ok = false
	return ok


# --- state application -----------------------------------------------------

func _parse_loan(raw: Dictionary, row_index: int) -> Dictionary:
	var principal := float(raw.get("principal", 0.0))
	var balance := float(raw.get("balance", 0.0))
	var rate := float(raw.get("rate_per_day", 0.0))
	var payment := float(raw.get("payment_per_day", 0.0))
	var interest := float(raw.get("interest_per_day", balance * rate))
	var next_principal := minf(payment, balance) if payment > 0.0 else balance
	var next_payment := float(raw.get("next_payment", interest + next_principal))
	var remaining_days := float(raw.get("remaining_days", 0.0))
	if remaining_days <= 0.0 and payment > 0.0:
		remaining_days = balance / payment
	var whole_days := ceilf(maxf(remaining_days, 0.0))
	var projected_interest := float(raw.get("projected_interest", 0.0))
	var total_remaining := float(raw.get("total_remaining", balance + projected_interest))
	var payoff_day := int(raw.get("payoff_day", 0))
	if payoff_day <= 0 and payment > 0.0:
		payoff_day = int(ceilf(maxf(float(raw.get("days_elapsed", 0.0)) + remaining_days, 0.0)))
	return {
		"row": row_index,
		"index": int(raw.get("index", row_index)),
		"principal": principal,
		"balance": balance,
		"rate_per_day": rate,
		"payment_per_day": payment,
		"interest_per_day": interest,
		"next_payment": next_payment,
		"remaining_days": remaining_days,
		"whole_days": whole_days,
		"projected_interest": projected_interest,
		"total_remaining": total_remaining,
		"payoff_day": payoff_day,
	}


func _apply_state() -> void:
	if _title == null:
		return
	_refresh_labels()
	for index in MAX_ROWS:
		var widget: Dictionary = _row_widgets[index]
		var box: VBoxContainer = widget["box"]
		var active := _open_economy and index < _loans.size()
		box.visible = active
		var button: Button = widget["button"]
		button.disabled = not active
		if active:
			_apply_row(index)
		else:
			button.text = ""
			button.accessibility_name = ""
			button.accessibility_description = ""
	var count := _loans.size() if _open_economy else 0
	var debt := 0.0
	for loan in _loans:
		debt += float(loan.get("balance", 0.0))
	if not _available or not _open_economy:
		_summary.text = NOT_AVAILABLE
		_empty.text = _t("base.ui.debt.unavailable", "Treasury unavailable.")
		_empty.visible = true
	else:
		_summary.text = _t(
			"base.ui.debt.summary",
			"Outstanding debt: {debt} · Active loans: {count}",
			{"debt": _fmt_float(debt, 2), "count": _fmt_int(count)})
		_empty.text = _t("base.ui.debt.empty", "No active loans.")
		_empty.visible = count == 0
	for label in [_summary, _empty]:
		label.accessibility_name = _clip(label.text, A11Y_NAME_LIMIT)
		label.accessibility_description = _clip(label.text, A11Y_DESCRIPTION_LIMIT)
	_refresh_reason()
	if _confirm_open:
		_apply_confirm()


func _apply_row(row_index: int) -> void:
	var loan: Dictionary = _loans[row_index]
	var widget: Dictionary = _row_widgets[row_index]
	var title_label: Label = widget["title"]
	var detail1: Label = widget["detail1"]
	var detail2: Label = widget["detail2"]
	var detail3: Label = widget["detail3"]
	var button: Button = widget["button"]
	var index_number := int(loan.get("index", row_index)) + 1
	var principal_text := _fmt_float(float(loan.get("principal", 0.0)), 2)
	var balance_text := _fmt_float(float(loan.get("balance", 0.0)), 2)
	var interest_text := _fmt_float(float(loan.get("interest_per_day", 0.0)), 2)
	var payment_text := _fmt_float(
		minf(float(loan.get("payment_per_day", 0.0)), float(loan.get("balance", 0.0))), 2)
	var next_text := _fmt_float(float(loan.get("next_payment", 0.0)), 2)
	var days_text := _fmt_int(int(loan.get("whole_days", 0)))
	var total_text := _fmt_float(float(loan.get("total_remaining", 0.0)), 2)
	var payoff_text := _fmt_int(int(loan.get("payoff_day", 0)))
	title_label.text = _t(
		"base.ui.debt.loan.title",
		"Loan {index} · Original {principal}",
		{"index": _fmt_int(index_number), "principal": principal_text})
	detail1.text = _t(
		"base.ui.debt.loan.service",
		"Remaining {balance} · Interest/day {interest} · Payment/day {payment}",
		{"balance": balance_text, "interest": interest_text, "payment": payment_text})
	detail2.text = _t(
		"base.ui.debt.loan.term",
		"Next payment {next} · Remaining {days} days",
		{"next": next_text, "days": days_text})
	detail3.text = _t(
		"base.ui.debt.loan.total",
		"Total remaining {total} · Payoff day {day}",
		{"total": total_text, "day": payoff_text})
	for label in [title_label, detail1, detail2, detail3]:
		label.accessibility_name = _clip(label.text, A11Y_NAME_LIMIT)
		label.accessibility_description = _clip(label.text, A11Y_DESCRIPTION_LIMIT)
	button.text = _t(
		"base.ui.debt.repay",
		"Repay {amount}",
		{"amount": balance_text})
	button.accessibility_name = _clip(
		_t(
			"base.ui.debt.a11y.repay",
			"Repay loan {index} early for {amount}",
			{"index": _fmt_int(index_number), "amount": balance_text}),
		A11Y_NAME_LIMIT)
	button.accessibility_description = _clip(
		_t(
			"base.ui.debt.a11y.repay_desc",
			"Charges the treasury and lowers remaining principal."),
		A11Y_DESCRIPTION_LIMIT)


func _apply_confirm() -> void:
	if not _confirm_open or not _row_confirmable(_confirm_row):
		return
	var loan: Dictionary = _loans[_confirm_row]
	var index_number := int(loan.get("index", _confirm_row)) + 1
	var amount_text := _fmt_float(_confirm_amount, 2)
	var treasury_before := _fmt_float(_confirm_balance_before, 2)
	var treasury_after := _fmt_float(_confirm_balance_before - _confirm_amount, 2)
	var principal_before := _fmt_float(_confirm_principal_before, 2)
	var principal_after := _fmt_float(
		maxf(_confirm_principal_before - _confirm_amount, 0.0), 2)
	var step_text := _fmt_float(REPAY_STEP, 2)
	_confirm_label.text = _t(
		"base.ui.debt.confirm",
		"Repay loan {index} for {amount}?",
		{"index": _fmt_int(index_number), "amount": amount_text})
	_confirm_treasury.text = _t(
		"base.ui.debt.confirm_treasury",
		"Treasury {before} → {after}",
		{"before": treasury_before, "after": treasury_after})
	_confirm_principal.text = _t(
		"base.ui.debt.confirm_principal",
		"Remaining principal {before} → {after}",
		{"before": principal_before, "after": principal_after})
	for label in [_confirm_label, _confirm_treasury, _confirm_principal]:
		label.accessibility_name = _clip(label.text, A11Y_NAME_LIMIT)
		label.accessibility_description = _clip(label.text, A11Y_DESCRIPTION_LIMIT)
	_amount_label.text = _t("base.ui.debt.amount_label", "Repay amount")
	_amount_label.accessibility_name = _clip(_amount_label.text, A11Y_NAME_LIMIT)
	_amount_label.accessibility_description = _clip(
		_t("base.ui.debt.a11y.amount_desc",
			"Up to {amount}; step buttons adjust by {step}.",
			{"amount": principal_before, "step": step_text}),
		A11Y_DESCRIPTION_LIMIT)
	_amount_edit.accessibility_name = _clip(
		_t("base.ui.debt.a11y.amount", "Amount for loan {index}",
			{"index": _fmt_int(index_number)}),
		A11Y_NAME_LIMIT)
	_amount_edit.accessibility_description = _clip(
		_t("base.ui.debt.a11y.amount_desc",
			"Up to {amount}; step buttons adjust by {step}.",
			{"amount": principal_before, "step": step_text}),
		A11Y_DESCRIPTION_LIMIT)
	_amount_dec_button.accessibility_name = _clip(
		_t("base.ui.debt.a11y.amount_dec", "Decrease amount"),
		A11Y_NAME_LIMIT)
	_amount_dec_button.accessibility_description = _clip(
		_t("base.ui.debt.a11y.amount_dec_desc",
			"Lowers the repayment amount by {step}.",
			{"step": step_text}),
		A11Y_DESCRIPTION_LIMIT)
	_amount_inc_button.accessibility_name = _clip(
		_t("base.ui.debt.a11y.amount_inc", "Increase amount"),
		A11Y_NAME_LIMIT)
	_amount_inc_button.accessibility_description = _clip(
		_t("base.ui.debt.a11y.amount_inc_desc",
			"Raises the repayment amount by {step}.",
			{"step": step_text}),
		A11Y_DESCRIPTION_LIMIT)
	var error_code := _confirm_error_code()
	var error_text := _reason_text_for(error_code) if error_code != "" else ""
	_confirm_error.text = error_text
	_confirm_error.visible = error_text != ""
	_confirm_error.accessibility_name = _clip(error_text, A11Y_NAME_LIMIT)
	_confirm_error.accessibility_description = _clip(error_text, A11Y_DESCRIPTION_LIMIT)
	_confirm_button.text = _t("base.ui.debt.confirm_button", "Confirm repayment")
	_confirm_button.accessibility_name = _clip(
		_t(
			"base.ui.debt.a11y.confirm",
			"Confirm early repayment of loan {index} for {amount}",
			{"index": _fmt_int(index_number), "amount": amount_text}),
		A11Y_NAME_LIMIT)
	_confirm_button.accessibility_description = _clip(
		_t(
			"base.ui.debt.a11y.confirm_desc",
			"Charges the treasury once and removes the loan when paid off."),
		A11Y_DESCRIPTION_LIMIT)
	_cancel_button.text = _t("base.ui.debt.cancel_button", "Cancel")
	_cancel_button.accessibility_name = _clip(
		_t("base.ui.debt.a11y.cancel", "Cancel repayment and return focus."),
		A11Y_NAME_LIMIT)
	_cancel_button.accessibility_description = _clip(
		_t("base.ui.debt.a11y.cancel_desc", "Leaves the treasury and loans unchanged."),
		A11Y_DESCRIPTION_LIMIT)


func _refresh_labels() -> void:
	accessibility_name = _clip(_t("base.ui.debt.a11y.title", "Loans & debt"), A11Y_NAME_LIMIT)
	accessibility_description = _clip(
		_t(
			"base.ui.debt.a11y.description",
			"Active loans and early repayment."),
		A11Y_DESCRIPTION_LIMIT)
	if _title != null:
		_title.text = _t("base.ui.debt.title", "Loans & debt")
		_title.accessibility_name = _clip(_title.text, A11Y_NAME_LIMIT)
		_title.accessibility_description = _clip(
			_t(
				"base.ui.debt.a11y.description",
				"Active loans and early repayment."),
			A11Y_DESCRIPTION_LIMIT)


func _refresh_reason() -> void:
	if _reason == null:
		return
	var text := _reason_text_for(_last_refusal) if _last_refusal != "" else ""
	_reason.text = text
	_reason.visible = text != ""
	_reason.accessibility_name = _clip(text, A11Y_NAME_LIMIT)
	_reason.accessibility_description = _clip(text, A11Y_DESCRIPTION_LIMIT)


func _reason_text_for(code: String) -> String:
	match code:
		"insufficient_funds":
			return _t("base.ui.debt.reason.insufficient_funds", "Not enough funds.")
		"no_active_loan":
			return _t("base.ui.debt.reason.no_active_loan", "Loan is no longer active.")
		"invalid_amount":
			return _t("base.ui.debt.reason.invalid_amount", "Invalid repayment amount.")
		"exceeds_balance":
			return _t(
				"base.ui.debt.reason.exceeds_balance",
				"Amount exceeds remaining principal.")
		"bankrupt":
			return _t("base.ui.debt.reason.bankrupt", "Bankrupt city cannot repay.")
		"seed_mismatch":
			return _t("base.ui.debt.unavailable", "Treasury unavailable.")
		_:
			if code == "":
				return ""
			return _t("base.ui.debt.reason.unknown", "Repayment unavailable.")


# --- interaction -----------------------------------------------------------

func _confirm_error_code() -> String:
	if _amount_error_code != "":
		return _amount_error_code
	return _confirm_refusal_code


func _amount_control_focused() -> bool:
	if _amount_edit != null and _amount_edit.has_focus():
		return true
	if _amount_dec_button != null and _amount_dec_button.has_focus():
		return true
	if _amount_inc_button != null and _amount_inc_button.has_focus():
		return true
	return false


func _move_amount_focus(direction: int) -> bool:
	var current := 1
	if _amount_dec_button != null and _amount_dec_button.has_focus():
		current = 0
	elif _amount_inc_button != null and _amount_inc_button.has_focus():
		current = 2
	match clampi(current + direction, 0, 2):
		0:
			return focus_amount_dec()
		1:
			return focus_amount()
		_:
			return focus_amount_inc()


func _on_amount_text_changed(text: String) -> void:
	if not confirm_open():
		return
	_amount_seen_text = text
	_confirm_refusal_code = ""
	var check := _validate_amount_text(text)
	if bool(check.get("ok", false)):
		_amount_error_code = ""
		_confirm_amount = float(check.get("amount", 0.0))
	else:
		_amount_error_code = str(check.get("code", "invalid_amount"))
	_apply_confirm()


func _on_amount_submitted(text: String) -> void:
	if not confirm_open():
		return
	if text != _amount_seen_text:
		_on_amount_text_changed(text)
	if _amount_error_code == "":
		focus_confirm()


func _on_amount_gui_input(event: InputEvent) -> void:
	if not confirm_open() or not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	if key.physical_keycode == KEY_ESCAPE:
		_amount_edit.accept_event()
		_on_cancel_pressed()
	elif key.physical_keycode == KEY_UP:
		_amount_edit.accept_event()
		handle_pad("ui_up")
	elif key.physical_keycode == KEY_DOWN:
		_amount_edit.accept_event()
		handle_pad("ui_down")


func _on_amount_step_pressed(direction: int) -> void:
	if not confirm_open():
		return
	var balance := _confirm_principal_before
	if not is_finite(balance) or balance <= 0.0:
		return
	var current := _confirm_amount
	var next := current + float(direction) * REPAY_STEP
	var minimum := minf(REPAY_STEP, balance)
	next = clampf(next, minimum, balance)
	if direction > 0 and next >= balance - 0.0001:
		next = balance
	else:
		next = snappedf(next, 0.01)
		if next > balance:
			next = balance
	var text := _fmt_float(next, 2)
	_amount_error_code = ""
	_confirm_refusal_code = ""
	_confirm_amount = next
	_amount_seen_text = text
	_amount_edit.text = text
	_apply_confirm()


func _parse_amount_text(raw: String) -> Dictionary:
	var text := raw.strip_edges()
	if text.is_empty():
		return {"ok": false}
	for index in text.length():
		var ch := text.substr(index, 1)
		if not ((ch >= "0" and ch <= "9") or ch == "." or ch == ","):
			return {"ok": false}
	var decimal := "."
	var group := ","
	if _i18n != null and _i18n.has_method("number_format"):
		var fmt: Dictionary = _i18n.number_format()
		decimal = str(fmt.get("decimal", "."))
		group = str(fmt.get("group", ","))
	if decimal != "":
		var strict := _parse_locale_amount(text, group, decimal)
		if bool(strict.get("ok", false)):
			return strict
	return _parse_plain_amount(text)


func _parse_locale_amount(text: String, group: String, decimal: String) -> Dictionary:
	var decimal_count := text.count(decimal)
	if decimal_count > 1:
		return {"ok": false}
	var int_part := text
	var frac_part := ""
	if decimal_count == 1:
		var at := text.find(decimal)
		int_part = text.substr(0, at)
		frac_part = text.substr(at + decimal.length())
		if int_part.is_empty() or frac_part.is_empty():
			return {"ok": false}
		if not frac_part.is_valid_int() or frac_part.length() > 2:
			return {"ok": false}
	if int_part.is_empty() or not _is_grouped_integer(int_part, group):
		return {"ok": false}
	var digits := int_part.replace(group, "") if group != "" else int_part
	if digits.is_empty() or not digits.is_valid_int():
		return {"ok": false}
	var normalized := digits
	if not frac_part.is_empty():
		normalized += "." + frac_part
	var value := normalized.to_float()
	if not is_finite(value):
		return {"ok": false}
	return {"ok": true, "amount": value}


func _is_grouped_integer(text: String, group: String) -> bool:
	if group.is_empty() or not text.contains(group):
		return text.is_valid_int()
	var parts := text.split(group, true)
	if parts.is_empty():
		return false
	for part_index in parts.size():
		var part := parts[part_index]
		if part.is_empty() or not part.is_valid_int():
			return false
		if part_index == 0:
			if part.length() < 1 or part.length() > 3:
				return false
		elif part.length() != 3:
			return false
	return true


func _parse_plain_amount(text: String) -> Dictionary:
	var has_dot := text.contains(".")
	var has_comma := text.contains(",")
	if has_dot and has_comma:
		return {"ok": false}
	var separator := ""
	if has_dot:
		separator = "."
	elif has_comma:
		separator = ","
	var normalized := text
	if separator != "":
		if text.count(separator) > 1:
			return {"ok": false}
		var at := text.find(separator)
		var int_part := text.substr(0, at)
		var frac_part := text.substr(at + 1)
		if int_part.is_empty() or frac_part.is_empty():
			return {"ok": false}
		if not int_part.is_valid_int() or not frac_part.is_valid_int():
			return {"ok": false}
		if frac_part.length() > 2:
			return {"ok": false}
		normalized = int_part + "." + frac_part
	elif not text.is_valid_int():
		return {"ok": false}
	var value := normalized.to_float()
	if not is_finite(value):
		return {"ok": false}
	return {"ok": true, "amount": value}


func _validate_amount_text(text: String) -> Dictionary:
	var parsed := _parse_amount_text(text)
	if not bool(parsed.get("ok", false)):
		return {"ok": false, "code": "invalid_amount"}
	var amount := float(parsed.get("amount", 0.0))
	if not is_finite(amount) or amount <= 0.0:
		return {"ok": false, "code": "invalid_amount"}
	if amount > _confirm_principal_before + 0.000001:
		return {"ok": false, "code": "exceeds_balance"}
	return {"ok": true, "code": "", "amount": snappedf(amount, 0.01)}


func _open_confirm(row_index: int) -> void:
	if not _row_confirmable(row_index):
		return
	_confirm_open = true
	_confirm_row = row_index
	_confirm_index = int(_loans[row_index].get("index", row_index))
	_confirm_principal_before = float(_loans[row_index].get("balance", 0.0))
	_confirm_amount = _confirm_principal_before
	_confirm_balance_before = _balance
	_amount_error_code = ""
	_confirm_refusal_code = ""
	_amount_seen_text = _fmt_float(_confirm_amount, 2)
	_amount_edit.text = _amount_seen_text
	_confirm_box.visible = true
	_apply_confirm()
	_confirm_tween = UiMotion.fade_in(_confirm_box, REVEAL_SECONDS)
	_last_reveal_instant = UiMotion.duration(REVEAL_SECONDS) <= 0.0
	if _last_reveal_instant:
		_confirm_box.modulate.a = 1.0
	_cancel_button.grab_focus()


func _reset_confirm() -> void:
	if _amount_edit != null and _amount_edit.has_focus():
		_amount_edit.release_focus()
	_confirm_open = false
	_confirm_row = -1
	_confirm_index = -1
	_confirm_amount = 0.0
	_confirm_principal_before = 0.0
	_confirm_balance_before = 0.0
	_amount_seen_text = ""
	_amount_error_code = ""
	_confirm_refusal_code = ""
	if _confirm_error != null:
		_confirm_error.text = ""
		_confirm_error.visible = false
	if _confirm_box != null:
		_confirm_box.visible = false
		_reveal_confirm_settle()


func _on_cancel_pressed() -> void:
	if not _confirm_open:
		return
	var row := _confirm_row
	_reset_confirm()
	if _row_confirmable(row):
		_focus_row(row)


func _on_confirm_pressed() -> void:
	if not _confirm_open:
		return
	if _amount_edit != null and _amount_edit.text != _amount_seen_text:
		_on_amount_text_changed(_amount_edit.text)
	if _amount_error_code != "":
		_apply_confirm()
		return
	var row := _confirm_row
	var index := _confirm_index
	var amount := _confirm_amount
	_confirm_refusal_code = ""
	repay_requested.emit(index, amount)
	if _last_refusal != "":
		_confirm_refusal_code = _last_refusal
		_apply_confirm()
		return
	_reset_confirm()
	if _row_confirmable(row):
		_focus_row(row)
	elif _loans.size() > 0:
		_focus_row(0)


func _row_confirmable(row_index: int) -> bool:
	return _open_economy and row_index >= 0 and row_index < _loans.size()


func _focus_row(row_index: int) -> bool:
	if not _row_confirmable(row_index):
		return false
	var button: Button = _row_widgets[row_index]["button"]
	if not button.is_visible_in_tree():
		return false
	button.grab_focus()
	return button.has_focus()


func _reveal_confirm_settle() -> void:
	if _confirm_tween != null:
		UiMotion.cancel(_confirm_tween, _confirm_box, 1.0)
		_confirm_tween = null
	if _confirm_box != null:
		_confirm_box.modulate.a = 1.0


func _snapshot() -> Dictionary:
	return {
		"available": _available and _open_economy,
		"open": _open_economy,
		"balance": _balance,
		"row_count": _loans.size(),
		"empty": _open_economy and _loans.is_empty(),
		"confirm_open": _confirm_open,
		"confirm_index": _confirm_index,
		"confirm_amount": _confirm_amount,
		"refusal": _last_refusal,
	}


# --- widget helpers --------------------------------------------------------

func _add_row_widget(row_index: int) -> void:
	var box := VBoxContainer.new()
	box.name = "LoanRow%d" % row_index
	box.visible = false
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 1)
	add_child(box)
	var title := Label.new()
	title.name = "LoanTitle%d" % row_index
	title.add_theme_font_size_override("font_size", 13)
	title.add_theme_color_override("font_color", TEXT_COLOR)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title.focus_mode = Control.FOCUS_NONE
	box.add_child(title)
	var detail1 := _make_detail_label("LoanService%d" % row_index)
	box.add_child(detail1)
	var detail2 := _make_detail_label("LoanTerm%d" % row_index)
	box.add_child(detail2)
	var detail3 := _make_detail_label("LoanTotal%d" % row_index)
	box.add_child(detail3)
	var button := Button.new()
	button.name = "RepayLoan%d" % row_index
	button.focus_mode = Control.FOCUS_ALL
	button.flat = true
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.custom_minimum_size = Vector2(0.0, 28.0)
	button.add_theme_font_size_override("font_size", 13)
	button.add_theme_color_override("font_color", TEXT_COLOR)
	button.add_theme_color_override("font_focus_color", TEXT_COLOR)
	button.add_theme_color_override("font_hover_color", TEXT_COLOR)
	button.add_theme_color_override("font_disabled_color", DETAIL_COLOR)
	button.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	button.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
	button.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
	button.add_theme_stylebox_override("disabled", StyleBoxEmpty.new())
	button.add_theme_stylebox_override("focus", _make_focus_ring())
	button.pressed.connect(_on_repay_pressed.bind(row_index))
	box.add_child(button)
	_row_widgets.append({
		"box": box,
		"title": title,
		"detail1": detail1,
		"detail2": detail2,
		"detail3": detail3,
		"button": button,
	})


func _on_repay_pressed(row_index: int) -> void:
	_open_confirm(row_index)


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


func _make_step_button(node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.focus_mode = Control.FOCUS_ALL
	button.custom_minimum_size = Vector2(30.0, 30.0)
	button.add_theme_font_size_override("font_size", 13)
	button.add_theme_stylebox_override("focus", _make_focus_ring())
	return button


func _make_input_box() -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = FOCUS_FILL
	box.border_color = Color(0.3, 0.36, 0.44, 0.7)
	box.set_border_width_all(1)
	box.set_corner_radius_all(4)
	box.set_content_margin_all(5)
	return box


func _make_input_focus_ring() -> StyleBoxFlat:
	var ring := _make_focus_ring()
	ring.set_content_margin_all(5)
	return ring


func _wire_focus_ring() -> void:
	for index in MAX_ROWS:
		var button: Button = _row_widgets[index]["button"]
		button.focus_neighbor_top = button.get_path()
		button.focus_neighbor_bottom = button.get_path()
	if _confirm_button != null and _cancel_button != null:
		_confirm_button.focus_neighbor_left = _cancel_button.get_path()
		_confirm_button.focus_neighbor_right = _cancel_button.get_path()
		_cancel_button.focus_neighbor_left = _confirm_button.get_path()
		_cancel_button.focus_neighbor_right = _confirm_button.get_path()
	if _amount_edit != null and _amount_dec_button != null and _amount_inc_button != null:
		var cancel_path := _cancel_button.get_path() if _cancel_button != null else NodePath("")
		_amount_dec_button.focus_neighbor_left = _amount_dec_button.get_path()
		_amount_dec_button.focus_neighbor_right = _amount_edit.get_path()
		_amount_dec_button.focus_neighbor_top = cancel_path
		_amount_dec_button.focus_neighbor_bottom = cancel_path
		_amount_edit.focus_neighbor_left = _amount_dec_button.get_path()
		_amount_edit.focus_neighbor_right = _amount_inc_button.get_path()
		_amount_edit.focus_neighbor_top = cancel_path
		_amount_edit.focus_neighbor_bottom = cancel_path
		_amount_inc_button.focus_neighbor_left = _amount_edit.get_path()
		_amount_inc_button.focus_neighbor_right = _amount_inc_button.get_path()
		_amount_inc_button.focus_neighbor_top = cancel_path
		_amount_inc_button.focus_neighbor_bottom = cancel_path
		if _confirm_button != null and _cancel_button != null:
			_confirm_button.focus_neighbor_top = _amount_edit.get_path()
			_confirm_button.focus_neighbor_bottom = _amount_edit.get_path()
			_cancel_button.focus_neighbor_top = _amount_edit.get_path()
			_cancel_button.focus_neighbor_bottom = _amount_edit.get_path()


func _make_focus_ring() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = FOCUS_FILL
	ring.border_color = FOCUS_BORDER
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	return ring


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
