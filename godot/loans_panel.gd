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
##
## The same section carries a custom **Borrow** action when the treasury allows
## borrowing (and a localized disabled reason otherwise). It opens an inline,
## Cancel-first form with a numeric amount field, step buttons, deterministic
## bounds validation, and a live quote of the financing terms read from the
## additive `economy_state()` fields (rate, term, per-loan limit, total debt
## limit, loan limit). Confirming emits `borrow_requested(amount)` once for the
## world to call `economy_borrow(seed, amount)`; bridge refusals stay open with
## the localized reason and authoritative error code.

signal repay_requested(index: int, amount: float)
signal borrow_requested(amount: float)

const UiMotion = preload("res://ui_motion.gd")
const Design = preload("res://ui_theme.gd")
const UiDirection = preload("res://ui_direction.gd")

const MAX_ROWS := 8
const REVEAL_SECONDS := 0.10
const SORT_DEFAULT := "default"
const SORT_BALANCE := "balance"
const SORT_INTEREST := "interest"
const SORT_PAYOFF := "payoff"
const SORT_ORIGINAL := "original"
const SORT_ORDER: Array[String] = [
	SORT_DEFAULT, SORT_BALANCE, SORT_INTEREST, SORT_PAYOFF, SORT_ORIGINAL,
]
const SORT_KEYS := {
	"default": "base.ui.debt.sort.default",
	"balance": "base.ui.debt.sort.balance",
	"interest": "base.ui.debt.sort.interest",
	"payoff": "base.ui.debt.sort.payoff",
	"original": "base.ui.debt.sort.original",
}
const SORT_FALLBACKS := {
	"default": "Default",
	"balance": "Remaining principal",
	"interest": "Interest/day",
	"payoff": "Payoff day",
	"original": "Original amount",
}
const REPAY_STEP := 1_000.0
const BORROW_STEP := 1_000.0
const BORROW_DEFAULT_AMOUNT := 50_000.0
const MIN_BORROW_AMOUNT := 0.01
const DEFAULT_LOAN_RATE_PER_DAY := 0.0005
const DEFAULT_LOAN_TERM_DAYS := 365.0
const DEFAULT_MAX_LOAN := 250_000.0
const DEFAULT_MAX_TOTAL_DEBT := 500_000.0
const DEFAULT_MAX_LOANS := 8
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_LIVE_LIMIT := 120
const A11Y_STATUS_LIMIT := 160
const A11Y_LIVE_POLITE := 1
const NOT_AVAILABLE := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "loans.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const EXPORT_COLUMN_COUNT := 15
const COL_ROW := 0
const COL_ID := 1
const COL_NAME := 2
const COL_VALUE := 3
const COL_PRINCIPAL := 4
const COL_BALANCE := 5
const COL_INTEREST := 6
const COL_PAYMENT := 7
const COL_NEXT_PAYMENT := 8
const COL_TERM := 9
const COL_PROJECTED_INTEREST := 10
const COL_TOTAL := 11
const COL_PAYOFF_DAY := 12
const COL_TREASURY := 13
const COL_MISSING := 14

const TEXT_ROLE := "text"
const DETAIL_ROLE := "text_muted"
const REASON_ROLE := "accent"
const CONFIRM_ROLE := "accent"
const ERROR_ROLE := "danger"

var _i18n
var _title: Label
var _summary: Label
var _empty: Label
var _reason: Label
var _row_widgets: Array[Dictionary] = []
var _loans: Array[Dictionary] = []
var _state: Dictionary = {}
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
## Additive borrow form and authoritative financing terms.
var _can_borrow := false
var _bankrupt := false
var _debt := 0.0
var _loan_count := 0
var _loan_rate_per_day := DEFAULT_LOAN_RATE_PER_DAY
var _loan_term_days := DEFAULT_LOAN_TERM_DAYS
var _max_loan := DEFAULT_MAX_LOAN
var _max_total_debt := DEFAULT_MAX_TOTAL_DEBT
var _max_loans := DEFAULT_MAX_LOANS
var _borrow_button: Button
var _borrow_unavailable: Label
var _borrow_box: VBoxContainer
var _borrow_label: Label
var _borrow_rate: Label
var _borrow_payment: Label
var _borrow_total: Label
var _borrow_limit: Label
var _borrow_treasury: Label
var _borrow_amount_label: Label
var _borrow_amount_row: HBoxContainer
var _borrow_amount_dec: Button
var _borrow_amount_edit: LineEdit
var _borrow_amount_inc: Button
var _borrow_error: Label
var _borrow_confirm_button: Button
var _borrow_cancel_button: Button
var _borrow_open := false
var _borrow_amount := 0.0
var _borrow_balance_before := 0.0
var _borrow_debt_before := 0.0
var _borrow_capacity_before := 0.0
var _borrow_loan_count_before := 0
var _borrow_amount_seen_text := ""
var _borrow_amount_error_code := ""
var _borrow_refusal_code := ""
var _borrow_tween = null
var _action_bar: HBoxContainer
var _sort_button: Button
var _sort_mode := SORT_DEFAULT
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
	_title.add_theme_font_size_override("font_size", Design.TYPE_TITLE)
	Design.set_color_role(_title, &"font_color", TEXT_ROLE)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.focus_mode = Control.FOCUS_NONE
	add_child(_title)

	_summary = _make_detail_label("LoansSummary")
	add_child(_summary)

	_empty = _make_detail_label("LoansEmpty")
	_empty.visible = false
	add_child(_empty)

	_reason = _make_detail_label("LoansReason")
	Design.set_color_role(_reason, &"font_color", REASON_ROLE)
	_reason.visible = false
	add_child(_reason)

	for row_index in MAX_ROWS:
		_add_row_widget(row_index)

	_borrow_button = Button.new()
	_borrow_button.name = "BorrowLoanButton"
	_borrow_button.focus_mode = Control.FOCUS_ALL
	_borrow_button.flat = true
	_borrow_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_borrow_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_borrow_button.custom_minimum_size = Vector2(0.0, 28.0)
	_borrow_button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_apply_button_chrome(_borrow_button, Design.BUTTON_GHOST)
	_borrow_button.pressed.connect(_on_borrow_pressed)
	_borrow_button.visible = false
	add_child(_borrow_button)

	_borrow_unavailable = _make_detail_label("BorrowUnavailable")
	Design.set_color_role(_borrow_unavailable, &"font_color", REASON_ROLE)
	_borrow_unavailable.visible = false
	add_child(_borrow_unavailable)

	_borrow_box = VBoxContainer.new()
	_borrow_box.name = "BorrowForm"
	_borrow_box.visible = false
	_borrow_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_borrow_box.add_theme_constant_override("separation", 2)
	add_child(_borrow_box)

	_borrow_label = Label.new()
	_borrow_label.name = "BorrowConfirmLabel"
	_borrow_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_borrow_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_borrow_label, &"font_color", CONFIRM_ROLE)
	_borrow_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_borrow_label.focus_mode = Control.FOCUS_NONE
	_borrow_box.add_child(_borrow_label)

	_borrow_rate = _make_detail_label("BorrowRate")
	_borrow_box.add_child(_borrow_rate)

	_borrow_payment = _make_detail_label("BorrowPayment")
	_borrow_box.add_child(_borrow_payment)

	_borrow_total = _make_detail_label("BorrowTotal")
	_borrow_box.add_child(_borrow_total)

	_borrow_limit = _make_detail_label("BorrowLimit")
	_borrow_box.add_child(_borrow_limit)

	_borrow_treasury = _make_detail_label("BorrowTreasury")
	_borrow_box.add_child(_borrow_treasury)

	_borrow_amount_label = _make_detail_label("BorrowAmountLabel")
	Design.set_color_role(_borrow_amount_label, &"font_color", TEXT_ROLE)
	_borrow_box.add_child(_borrow_amount_label)

	_borrow_amount_row = HBoxContainer.new()
	_borrow_amount_row.name = "BorrowAmountControls"
	_borrow_amount_row.add_theme_constant_override("separation", 4)
	_borrow_box.add_child(_borrow_amount_row)

	_borrow_amount_dec = _make_step_button("BorrowAmountDecrease")
	_borrow_amount_dec.text = "−"
	_borrow_amount_dec.pressed.connect(_on_borrow_amount_step_pressed.bind(-1))
	_borrow_amount_row.add_child(_borrow_amount_dec)

	_borrow_amount_edit = LineEdit.new()
	_borrow_amount_edit.name = "BorrowAmountInput"
	_borrow_amount_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_borrow_amount_edit.custom_minimum_size = Vector2(110.0, 30.0)
	_borrow_amount_edit.max_length = 24
	_borrow_amount_edit.select_all_on_focus = true
	_borrow_amount_edit.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_borrow_amount_edit, &"font_color", TEXT_ROLE)
	Design.set_color_role(_borrow_amount_edit, &"font_placeholder_color", DETAIL_ROLE)
	Design.set_style_role(_borrow_amount_edit, &"normal", func() -> StyleBox: return _make_input_box())
	Design.set_style_role(_borrow_amount_edit, &"focus", func() -> StyleBox: return _make_input_focus_ring())
	_borrow_amount_edit.text_changed.connect(_on_borrow_amount_text_changed)
	_borrow_amount_edit.text_submitted.connect(_on_borrow_amount_submitted)
	_borrow_amount_edit.gui_input.connect(_on_borrow_amount_gui_input)
	_borrow_amount_row.add_child(_borrow_amount_edit)

	_borrow_amount_inc = _make_step_button("BorrowAmountIncrease")
	_borrow_amount_inc.text = "+"
	_borrow_amount_inc.pressed.connect(_on_borrow_amount_step_pressed.bind(1))
	_borrow_amount_row.add_child(_borrow_amount_inc)

	_borrow_error = Label.new()
	_borrow_error.name = "BorrowError"
	_borrow_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_borrow_error.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_borrow_error, &"font_color", ERROR_ROLE)
	_borrow_error.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_borrow_error.focus_mode = Control.FOCUS_NONE
	_borrow_error.accessibility_live = 1
	_borrow_error.visible = false
	_borrow_box.add_child(_borrow_error)

	var borrow_buttons := HBoxContainer.new()
	borrow_buttons.name = "BorrowButtons"
	borrow_buttons.add_theme_constant_override("separation", 6)
	_borrow_box.add_child(borrow_buttons)

	_borrow_confirm_button = _make_confirm_button("ConfirmBorrow")
	_borrow_confirm_button.pressed.connect(_on_borrow_confirm_pressed)
	borrow_buttons.add_child(_borrow_confirm_button)

	_borrow_cancel_button = _make_confirm_button("CancelBorrow")
	_borrow_cancel_button.pressed.connect(_on_borrow_cancel_pressed)
	borrow_buttons.add_child(_borrow_cancel_button)

	_action_bar = HBoxContainer.new()
	_action_bar.name = "LoansActions"
	_action_bar.add_theme_constant_override("separation", 6)
	_action_bar.visible = false
	add_child(_action_bar)

	_copy_button = _make_action_button("Copy", "LoansCopy")
	_copy_button.pressed.connect(_on_copy_pressed)
	_action_bar.add_child(_copy_button)

	_export_button = _make_action_button("Export TSV", "LoansExport")
	_export_button.pressed.connect(_on_export_pressed)
	_action_bar.add_child(_export_button)

	_sort_button = _make_action_button("Sort: Default", "LoansSort")
	_sort_button.pressed.connect(_on_sort_pressed)
	add_child(_sort_button)

	_status = Label.new()
	_status.name = "LoansStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", Design.TYPE_CAPTION)
	Design.set_color_role(_status, &"font_color", DETAIL_ROLE)
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status.focus_mode = Control.FOCUS_NONE
	_status.visible = false
	add_child(_status)

	_live = Label.new()
	_live.name = "LoansLive"
	_live.custom_minimum_size = Vector2(1.0, 1.0)
	_live.clip_text = true
	_live.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_live.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_live.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_live.focus_mode = Control.FOCUS_NONE
	_live.accessibility_live = A11Y_LIVE_POLITE
	add_child(_live)

	_confirm_box = VBoxContainer.new()
	_confirm_box.name = "LoansConfirm"
	_confirm_box.visible = false
	_confirm_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_confirm_box.add_theme_constant_override("separation", 2)
	add_child(_confirm_box)

	_confirm_label = Label.new()
	_confirm_label.name = "ConfirmLabel"
	_confirm_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm_label.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_confirm_label, &"font_color", CONFIRM_ROLE)
	_confirm_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_confirm_label.focus_mode = Control.FOCUS_NONE
	_confirm_box.add_child(_confirm_label)

	_confirm_treasury = _make_detail_label("ConfirmTreasury")
	_confirm_box.add_child(_confirm_treasury)

	_confirm_principal = _make_detail_label("ConfirmPrincipal")
	_confirm_box.add_child(_confirm_principal)

	_amount_label = _make_detail_label("AmountLabel")
	Design.set_color_role(_amount_label, &"font_color", TEXT_ROLE)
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
	_amount_edit.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_amount_edit, &"font_color", TEXT_ROLE)
	Design.set_color_role(_amount_edit, &"font_placeholder_color", DETAIL_ROLE)
	Design.set_style_role(_amount_edit, &"normal", func() -> StyleBox: return _make_input_box())
	Design.set_style_role(_amount_edit, &"focus", func() -> StyleBox: return _make_input_focus_ring())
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
	_confirm_error.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(_confirm_error, &"font_color", ERROR_ROLE)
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

	visibility_changed.connect(_on_visibility_changed)
	# Numeric loan/confirm forms, rows, and inputs stay explicitly LTR while
	# the section mirrors as a unit (docs/16 §11c).
	UiDirection.apply_ltr_value(_amount_edit)
	UiDirection.apply_ltr_value(_borrow_amount_edit)
	for label in [
		_summary, _reason, _status, _live, _confirm_label, _confirm_treasury,
		_confirm_principal, _amount_label, _confirm_error, _borrow_unavailable,
		_borrow_label, _borrow_rate, _borrow_payment, _borrow_total,
		_borrow_limit, _borrow_treasury, _borrow_amount_label, _borrow_error,
	]:
		(label as Control).text_direction = Control.TEXT_DIRECTION_LTR
	for widget in _row_widgets:
		for key in ["title", "detail1", "detail2", "detail3", "button"]:
			var control: Control = widget.get(key, null)
			if control != null:
				control.text_direction = Control.TEXT_DIRECTION_LTR
	_refresh_labels()
	_apply_state()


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
	_refresh_labels()
	_apply_state()
	if is_inside_tree():
		_wire_focus_ring()


## Rewrite the section from one `economy_state()` payload. Returns a normalized
## snapshot for callers and the smoke. Never mutates the payload or bridge.
func refresh(data: Dictionary) -> Dictionary:
	var state: Dictionary = data.duplicate(true) if data is Dictionary else {}
	_state = state
	_available = bool(state.get("ok", false))
	var was_open := _open_economy
	_open_economy = _available and bool(state.get("open", false))
	# Session-only sort: a closed section or a fresh open starts at Default.
	if not _open_economy or not was_open:
		_sort_mode = SORT_DEFAULT
	_balance = _finite_or(state.get("balance", 0.0), 0.0) if _open_economy else 0.0
	_bankrupt = _open_economy and bool(state.get("bankrupt", false))
	_can_borrow = _open_economy and bool(state.get("can_borrow", false))
	_loan_rate_per_day = _nonnegative_or(
		state.get("loan_rate_per_day", DEFAULT_LOAN_RATE_PER_DAY), DEFAULT_LOAN_RATE_PER_DAY)
	_loan_term_days = _positive_or(
		state.get("loan_term_days", DEFAULT_LOAN_TERM_DAYS), DEFAULT_LOAN_TERM_DAYS)
	_max_loan = _nonnegative_or(state.get("max_loan", DEFAULT_MAX_LOAN), DEFAULT_MAX_LOAN)
	_max_total_debt = _nonnegative_or(
		state.get("max_total_debt", DEFAULT_MAX_TOTAL_DEBT), DEFAULT_MAX_TOTAL_DEBT)
	_max_loans = maxi(0, int(state.get("max_loans", DEFAULT_MAX_LOANS)))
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
	_apply_sort()
	_loan_count = maxi(0, int(state.get("loan_count", parsed.size()))) if _open_economy else 0
	var computed_debt := 0.0
	for loan in parsed:
		computed_debt += float(loan.get("balance", 0.0))
	_debt = maxf(0.0, _finite_or(state.get("debt", computed_debt), computed_debt)) \
		if _open_economy else 0.0
	# A stale confirmation names values that no longer match the treasury or
	# the loan it quoted (including a partial amount edited by the player).
	if _confirm_open:
		if not _row_confirmable(_confirm_row) \
				or int(_loans[_confirm_row].get("index", -1)) != _confirm_index \
				or absf(float(_loans[_confirm_row].get("balance", 0.0)) - _confirm_principal_before) > 0.001 \
				or absf(_balance - _confirm_balance_before) > 0.001:
			_reset_confirm()
	# The borrow quote is only valid while the treasury, debt, loan count, and
	# available borrowing room still match what the form opened with.
	if _borrow_open:
		if not _borrow_allowed() \
				or absf(_balance - _borrow_balance_before) > 0.001 \
				or absf(_debt - _borrow_debt_before) > 0.001 \
				or _loan_count != _borrow_loan_count_before \
				or absf(_borrow_capacity() - _borrow_capacity_before) > 0.001:
			_reset_borrow()
	if _last_refusal != "" and not _open_economy:
		_last_refusal = ""
	if not _open_economy:
		_borrow_refusal_code = ""
	_apply_state()
	return _snapshot()


func reveal() -> void:
	# Sort is session-only presentation state; opening the dashboard section
	# always returns to the canonical Default order.
	reset_sort(false)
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


func set_borrow_refusal(code: String) -> void:
	_borrow_refusal_code = code
	if borrow_open():
		_borrow_amount_error_code = ""
		_apply_borrow()


func clear_borrow_refusal() -> void:
	_borrow_refusal_code = ""
	if borrow_open():
		_apply_borrow()


func borrow_refusal_code() -> String:
	return _borrow_refusal_code if borrow_open() else ""


func borrow_refusal_text_for(code: String) -> String:
	return _borrow_reason_text_for(code)


# --- sort interface --------------------------------------------------------

func sort_mode() -> String:
	return _sort_mode


func sort_button() -> Button:
	return _sort_button


func sort_text() -> String:
	return _sort_button.text if _sort_button != null else ""


func sort_a11y_name() -> String:
	return str(_sort_button.accessibility_name) if _sort_button != null else ""


func sort_a11y_description() -> String:
	return str(_sort_button.accessibility_description) if _sort_button != null else ""


func has_sort_focus() -> bool:
	return _sort_button != null and _sort_button.has_focus()


func sort_available() -> bool:
	return _sort_enabled()


func focus_sort() -> bool:
	if not _sort_enabled() or not _sort_button.is_visible_in_tree():
		return false
	_sort_button.grab_focus()
	return _sort_button.has_focus()


## Select a deterministic presentation sort mode. Unknown modes and a closed,
## unavailable, hidden, or form-blocked section are refused without changing
## state; the mode is session-only and never writes a store or save.
func select_sort(mode: String, announce_change: bool = true) -> bool:
	if not SORT_ORDER.has(mode) or not _sort_enabled() or any_form_open():
		return false
	_sort_mode = mode
	_apply_sort()
	_apply_state()
	if announce_change:
		_announce(_sort_announcement(), "sort")
	return true


func set_sort_mode(mode: String, announce_change: bool = true) -> bool:
	return select_sort(mode, announce_change)


func cycle_sort(step: int = 1, announce_change: bool = true) -> bool:
	if not _sort_enabled() or any_form_open():
		return false
	var current := maxi(0, SORT_ORDER.find(_sort_mode))
	return select_sort(
		str(SORT_ORDER[posmod(current + step, SORT_ORDER.size())]),
		announce_change)


## Reset to Default; returns true only when the mode actually changed.
func reset_sort(announce_change: bool = false) -> bool:
	var changed := _sort_mode != SORT_DEFAULT
	_sort_mode = SORT_DEFAULT
	_apply_sort()
	if _title != null:
		_apply_state()
	if announce_change and changed:
		_announce(_sort_announcement(), "sort")
	return changed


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
		"copy": _copy_button.accessibility_name if _copy_button != null else "",
		"copy_desc": _copy_button.accessibility_description if _copy_button != null else "",
		"export": _export_button.accessibility_name if _export_button != null else "",
		"export_desc": _export_button.accessibility_description if _export_button != null else "",
		"sort": {
			"text": sort_text(),
			"name": sort_a11y_name(),
			"description": sort_a11y_description(),
			"mode": _sort_mode,
			"enabled": _sort_enabled(),
		},
		"status": _status.accessibility_name if _status != null else "",
		"status_desc": _status.accessibility_description if _status != null else "",
		"live": {
			"name": _live.accessibility_name if _live != null else "",
			"description": _live.accessibility_description if _live != null else "",
			"text": _live.text if _live != null else "",
			"level": int(_live.accessibility_live) if _live != null else 0,
		},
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
		"borrow": {
			"open": borrow_open(),
			"action": {
				"name": _borrow_button.accessibility_name if _borrow_button != null else "",
				"description": _borrow_button.accessibility_description if _borrow_button != null else "",
			},
			"disabled": {
				"visible": _borrow_unavailable.visible if _borrow_unavailable != null else false,
				"name": _borrow_unavailable.accessibility_name if _borrow_unavailable != null else "",
				"description": _borrow_unavailable.accessibility_description if _borrow_unavailable != null else "",
			},
			"label": {
				"name": _borrow_label.accessibility_name if _borrow_label != null else "",
				"description": _borrow_label.accessibility_description if _borrow_label != null else "",
			},
			"rate": {
				"name": _borrow_rate.accessibility_name if _borrow_rate != null else "",
				"description": _borrow_rate.accessibility_description if _borrow_rate != null else "",
			},
			"payment": {
				"name": _borrow_payment.accessibility_name if _borrow_payment != null else "",
				"description": _borrow_payment.accessibility_description if _borrow_payment != null else "",
			},
			"total": {
				"name": _borrow_total.accessibility_name if _borrow_total != null else "",
				"description": _borrow_total.accessibility_description if _borrow_total != null else "",
			},
			"limit": {
				"name": _borrow_limit.accessibility_name if _borrow_limit != null else "",
				"description": _borrow_limit.accessibility_description if _borrow_limit != null else "",
			},
			"treasury": {
				"name": _borrow_treasury.accessibility_name if _borrow_treasury != null else "",
				"description": _borrow_treasury.accessibility_description if _borrow_treasury != null else "",
			},
			"amount_label": {
				"name": _borrow_amount_label.accessibility_name if _borrow_amount_label != null else "",
				"description": _borrow_amount_label.accessibility_description if _borrow_amount_label != null else "",
			},
			"amount": {
				"name": _borrow_amount_edit.accessibility_name if _borrow_amount_edit != null else "",
				"description": _borrow_amount_edit.accessibility_description if _borrow_amount_edit != null else "",
			},
			"amount_dec": {
				"name": _borrow_amount_dec.accessibility_name if _borrow_amount_dec != null else "",
				"description": _borrow_amount_dec.accessibility_description if _borrow_amount_dec != null else "",
			},
			"amount_inc": {
				"name": _borrow_amount_inc.accessibility_name if _borrow_amount_inc != null else "",
				"description": _borrow_amount_inc.accessibility_description if _borrow_amount_inc != null else "",
			},
			"error": {
				"visible": _borrow_error.visible if _borrow_error != null else false,
				"name": _borrow_error.accessibility_name if _borrow_error != null else "",
				"description": _borrow_error.accessibility_description if _borrow_error != null else "",
			},
			"confirm_button": {
				"name": _borrow_confirm_button.accessibility_name if _borrow_confirm_button != null else "",
				"description": _borrow_confirm_button.accessibility_description if _borrow_confirm_button != null else "",
			},
			"cancel_button": {
				"name": _borrow_cancel_button.accessibility_name if _borrow_cancel_button != null else "",
				"description": _borrow_cancel_button.accessibility_description if _borrow_cancel_button != null else "",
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
	if _borrow_button != null and _borrow_button.has_focus():
		return true
	if has_action_focus():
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
	if _borrow_open:
		if _borrow_confirm_button != null and _borrow_confirm_button.has_focus():
			return true
		if _borrow_cancel_button != null and _borrow_cancel_button.has_focus():
			return true
		if _borrow_amount_edit != null and _borrow_amount_edit.has_focus():
			return true
		if _borrow_amount_dec != null and _borrow_amount_dec.has_focus():
			return true
		if _borrow_amount_inc != null and _borrow_amount_inc.has_focus():
			return true
	return false


func focused_control_id() -> String:
	if _borrow_open:
		if _borrow_amount_dec != null and _borrow_amount_dec.has_focus():
			return "borrow_amount_dec"
		if _borrow_amount_edit != null and _borrow_amount_edit.has_focus():
			return "borrow_amount"
		if _borrow_amount_inc != null and _borrow_amount_inc.has_focus():
			return "borrow_amount_inc"
		if _borrow_confirm_button != null and _borrow_confirm_button.has_focus():
			return "borrow_confirm"
		if _borrow_cancel_button != null and _borrow_cancel_button.has_focus():
			return "borrow_cancel"
	var row := focused_row()
	if row >= 0:
		return "repay_%d" % row
	if _borrow_button != null and _borrow_button.has_focus():
		return "borrow"
	if _sort_button != null and _sort_button.has_focus():
		return "sort"
	if _copy_button != null and _copy_button.has_focus():
		return "copy"
	if _export_button != null and _export_button.has_focus():
		return "export"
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
	if _borrow_allowed() and focus_borrow():
		return true
	return false


func focus_last() -> bool:
	if _export_enabled() and focus_export():
		return true
	if _sort_enabled() and focus_sort():
		return true
	if _borrow_allowed() and focus_borrow():
		return true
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
	if confirm_open():
		_on_cancel_pressed()
		return true
	if borrow_open():
		return cancel_borrow()
	return false


func dismiss_confirm() -> void:
	_reset_confirm()
	_reset_borrow()


func copy_button() -> Button:
	return _copy_button


func export_button() -> Button:
	return _export_button


func actions_visible() -> bool:
	return _export_has_model() and is_inside_tree() and is_visible_in_tree() \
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


func last_announcement() -> String:
	return _last_announcement


func last_announcement_kind() -> String:
	return _last_announcement_kind


func announce_count() -> int:
	return _announce_count


func live_region() -> Label:
	return _live


func live_text() -> String:
	return _live.text if _live != null else ""


func has_action_focus() -> bool:
	return not focused_action().is_empty()


func focused_action() -> String:
	if _sort_button != null and _sort_button.has_focus():
		return "sort"
	if _copy_button != null and _copy_button.has_focus():
		return "copy"
	if _export_button != null and _export_button.has_focus():
		return "export"
	return ""


func focus_copy() -> bool:
	if not _copy_enabled():
		return false
	_copy_button.grab_focus()
	return _copy_button.has_focus()


func focus_export() -> bool:
	if not _export_enabled():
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


## Handle keyboard keys while a Copy/Export action or the section owns focus.
## Ctrl+C copies from any focused section control; Enter/Space/A activate the
## focused action and Left/Right switch the pair. Existing Repay/Borrow/form
## keys stay with their handlers.
func handle_key(code: int, shift: bool = false, ctrl: bool = false) -> bool:
	if not is_visible_in_tree():
		return false
	if is_layout_rtl():
		if code == KEY_LEFT:
			code = KEY_RIGHT
		elif code == KEY_RIGHT:
			code = KEY_LEFT
	if ctrl and not shift and code == KEY_C:
		copy_loans()
		return true
	if has_sort_focus():
		if not shift and not ctrl:
			if code == KEY_LEFT:
				return _cycle_sort_focus(-1)
			if code == KEY_RIGHT \
					or code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
				return _cycle_sort_focus(1)
		return false
	if has_action_focus():
		if not shift and code in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_A]:
			_activate_action()
			return true
		if not shift and not ctrl and code == KEY_LEFT:
			_switch_action(-1)
			return true
		if not shift and not ctrl and code == KEY_RIGHT:
			if _export_button != null and _export_button.has_focus() \
					and _sort_enabled() and focus_sort():
				return true
			_switch_action(1)
			return true
	return false


# --- borrow interface -------------------------------------------------------

func borrow_open() -> bool:
	return _borrow_open and _borrow_box != null and _borrow_box.visible


func borrow_button_visible() -> bool:
	return _borrow_button != null and _borrow_button.visible


func borrow_button_enabled() -> bool:
	return _borrow_allowed() and _borrow_button != null \
		and not _borrow_button.disabled and _borrow_button.is_visible_in_tree()


func borrow_button_text() -> String:
	return _borrow_button.text if _borrow_button != null else ""


func borrow_disabled_reason_code() -> String:
	return _borrow_disabled_code() if (_available and _open_economy) else ""


func borrow_disabled_text() -> String:
	if _borrow_unavailable == null or not _borrow_unavailable.visible:
		return ""
	return _borrow_unavailable.text


func borrow_terms() -> Dictionary:
	return {
		"can_borrow": _can_borrow,
		"bankrupt": _bankrupt,
		"debt": _debt,
		"loan_count": _loan_count,
		"rate_per_day": _loan_rate_per_day,
		"term_days": _loan_term_days,
		"max_loan": _max_loan,
		"max_total_debt": _max_total_debt,
		"max_loans": _max_loans,
		"capacity": _borrow_capacity(),
		"disabled_code": _borrow_disabled_code(),
	}


func borrow_label_text() -> String:
	return _borrow_label.text if _borrow_open and _borrow_label != null else ""


func borrow_rate_text() -> String:
	return _borrow_rate.text if _borrow_open and _borrow_rate != null else ""


func borrow_payment_text() -> String:
	return _borrow_payment.text if _borrow_open and _borrow_payment != null else ""


func borrow_total_text() -> String:
	return _borrow_total.text if _borrow_open and _borrow_total != null else ""


func borrow_limit_text() -> String:
	return _borrow_limit.text if _borrow_open and _borrow_limit != null else ""


func borrow_treasury_text() -> String:
	return _borrow_treasury.text if _borrow_open and _borrow_treasury != null else ""


func borrow_amount_label_text() -> String:
	return _borrow_amount_label.text if _borrow_amount_label != null else ""


func borrow_input_text() -> String:
	return _borrow_amount_edit.text if _borrow_open and _borrow_amount_edit != null else ""


func borrow_input_node() -> LineEdit:
	return _borrow_amount_edit


func borrow_amount() -> float:
	return _borrow_amount if borrow_open() else 0.0


func borrow_error_code() -> String:
	if not borrow_open():
		return ""
	if _borrow_amount_error_code != "":
		return _borrow_amount_error_code
	return _borrow_refusal_code


func borrow_error_text() -> String:
	if not borrow_open() or _borrow_error == null or not _borrow_error.visible:
		return ""
	return _borrow_error.text


func borrow_error_visible() -> bool:
	return borrow_open() and _borrow_error != null and _borrow_error.visible


func borrow_confirm_button_text() -> String:
	return _borrow_confirm_button.text if _borrow_confirm_button != null else ""


func borrow_cancel_button_text() -> String:
	return _borrow_cancel_button.text if _borrow_cancel_button != null else ""


func step_borrow_amount_up() -> bool:
	if not borrow_open():
		return false
	_on_borrow_amount_step_pressed(1)
	return true


func step_borrow_amount_down() -> bool:
	if not borrow_open():
		return false
	_on_borrow_amount_step_pressed(-1)
	return true


func press_borrow() -> bool:
	if not _borrow_allowed():
		return false
	if _borrow_button == null or _borrow_button.disabled \
			or not _borrow_button.is_visible_in_tree():
		return false
	_open_borrow_form()
	return borrow_open()


func confirm_borrow() -> bool:
	if not borrow_open():
		return false
	_on_borrow_confirm_pressed()
	return true


func cancel_borrow() -> bool:
	if not borrow_open():
		return false
	_on_borrow_cancel_pressed()
	return not borrow_open()


func focus_borrow() -> bool:
	if not _borrow_allowed() or _borrow_button == null \
			or not _borrow_button.is_visible_in_tree():
		return false
	_borrow_button.grab_focus()
	return _borrow_button.has_focus()


func focus_borrow_cancel() -> bool:
	if not borrow_open() or _borrow_cancel_button == null:
		return false
	_borrow_cancel_button.grab_focus()
	return _borrow_cancel_button.has_focus()


func focus_borrow_confirm() -> bool:
	if not borrow_open() or _borrow_confirm_button == null:
		return false
	_borrow_confirm_button.grab_focus()
	return _borrow_confirm_button.has_focus()


func focus_borrow_amount() -> bool:
	if not borrow_open() or _borrow_amount_edit == null:
		return false
	_borrow_amount_edit.grab_focus()
	return _borrow_amount_edit.has_focus()


func focus_borrow_amount_dec() -> bool:
	if not borrow_open() or _borrow_amount_dec == null:
		return false
	_borrow_amount_dec.grab_focus()
	return _borrow_amount_dec.has_focus()


func focus_borrow_amount_inc() -> bool:
	if not borrow_open() or _borrow_amount_inc == null:
		return false
	_borrow_amount_inc.grab_focus()
	return _borrow_amount_inc.has_focus()


func any_form_open() -> bool:
	return confirm_open() or borrow_open()


func can_focus_section() -> bool:
	if not _available or not _open_economy:
		return false
	if _loans.size() > 0:
		return true
	return _borrow_allowed()


func section_unavailable_reason() -> String:
	if _open_economy:
		var code := _borrow_disabled_code()
		if code != "":
			return borrow_disabled_text()
		if _loans.is_empty():
			return _empty.text if _empty != null else ""
	if _reason != null and _reason.visible:
		return _reason.text
	return _empty.text if _empty != null else _t(
		"base.ui.debt.unavailable", "Treasury unavailable.")


func is_first_control_focused() -> bool:
	if _loans.size() > 0:
		var button: Button = _row_widgets[0]["button"]
		return button.has_focus()
	return _borrow_button != null and _borrow_button.has_focus()


func is_last_control_focused() -> bool:
	if _actions_enabled():
		return has_action_focus()
	if _sort_enabled() and has_sort_focus():
		return true
	if _borrow_button != null and _borrow_button.has_focus():
		return true
	if _loans.size() > 0:
		var button: Button = _row_widgets[_loans.size() - 1]["button"]
		return button.has_focus()
	return false


func handle_accept() -> bool:
	if not has_control_focus():
		return false
	return handle_pad("ui_accept")


func handle_pad(action: String) -> bool:
	if is_layout_rtl():
		if action == "ui_left":
			action = "ui_right"
		elif action == "ui_right":
			action = "ui_left"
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
	if _borrow_open:
		var on_borrow_amount := _borrow_amount_control_focused()
		match action:
			"ui_left":
				if on_borrow_amount:
					_move_borrow_amount_focus(-1)
				else:
					focus_borrow_cancel()
				return true
			"ui_right":
				if on_borrow_amount:
					_move_borrow_amount_focus(1)
				else:
					focus_borrow_confirm()
				return true
			"ui_up", "ui_down":
				if on_borrow_amount:
					focus_borrow_cancel()
				else:
					focus_borrow_amount()
				return true
			"ui_accept":
				if _borrow_cancel_button.has_focus():
					_on_borrow_cancel_pressed()
				elif _borrow_confirm_button.has_focus():
					_on_borrow_confirm_pressed()
				elif _borrow_amount_dec.has_focus():
					_on_borrow_amount_step_pressed(-1)
				elif _borrow_amount_inc.has_focus():
					_on_borrow_amount_step_pressed(1)
				elif _borrow_amount_edit.has_focus():
					_on_borrow_amount_submitted(_borrow_amount_edit.text)
				return true
			"ui_cancel":
				_on_borrow_cancel_pressed()
				return true
		return false
	if has_sort_focus():
		match action:
			"ui_left":
				return _cycle_sort_focus(-1)
			"ui_right":
				return _cycle_sort_focus(1)
			"ui_accept":
				return cycle_sort(1)
			"ui_up":
				if _export_enabled() and focus_export():
					return true
				if _borrow_allowed() and focus_borrow():
					return true
				if _loans.size() > 0:
					return _focus_row(_loans.size() - 1)
				return false
			"ui_down":
				if _copy_enabled() and focus_copy():
					return true
				if _borrow_allowed() and focus_borrow():
					return true
				if _loans.size() > 0:
					return _focus_row(0)
				return false
		return false
	if has_action_focus():
		match action:
			"ui_left":
				_switch_action(-1)
				return true
			"ui_right":
				if _export_button != null and _export_button.has_focus() \
						and _sort_enabled() and focus_sort():
					return true
				_switch_action(1)
				return true
			"ui_accept":
				_activate_action()
				return true
			"ui_up":
				if _borrow_allowed() and focus_borrow():
					return true
				if _loans.size() > 0:
					return _focus_row(_loans.size() - 1)
				return false
			"ui_down":
				if _export_button != null and _export_button.has_focus() \
						and _sort_enabled() and focus_sort():
					return true
				return false
		return false
	var row := focused_row()
	var borrow_focused := _borrow_button != null and _borrow_button.has_focus()
	if action == "ui_accept":
		if row >= 0:
			_open_confirm(row)
			return confirm_open()
		if borrow_focused:
			_open_borrow_form()
			return borrow_open()
		return false
	if action == "ui_down":
		if row >= 0:
			if row + 1 < _loans.size():
				return _focus_row(row + 1)
			if _borrow_allowed() and focus_borrow():
				return true
			if _actions_enabled() and focus_copy():
				return true
			if _loans.is_empty():
				return false
			return _focus_row(0)
		if borrow_focused:
			if _actions_enabled() and focus_copy():
				return true
			if _loans.size() > 0:
				return _focus_row(0)
			return false
		return focus_first()
	if action == "ui_up":
		if row > 0:
			return _focus_row(row - 1)
		if row == 0:
			return false
		if borrow_focused:
			if _loans.size() > 0:
				return _focus_row(_loans.size() - 1)
			return false
		return false
	return false


func focus_neighbors_ok() -> bool:
	var ok := true
	for index in _loans.size():
		var button: Button = _row_widgets[index]["button"]
		if button.focus_neighbor_top.is_empty() or button.focus_neighbor_bottom.is_empty():
			ok = false
		if not button.has_theme_stylebox_override("focus"):
			ok = false
	if _borrow_button == null or _borrow_button.focus_neighbor_top.is_empty() \
			or _borrow_button.focus_neighbor_bottom.is_empty() \
			or not _borrow_button.has_theme_stylebox_override("focus"):
		ok = false
	if _sort_button == null \
			or _sort_button.focus_neighbor_left.is_empty() \
			or _sort_button.focus_neighbor_right.is_empty() \
			or _sort_button.focus_neighbor_top.is_empty() \
			or _sort_button.focus_neighbor_bottom.is_empty() \
			or not _sort_button.has_theme_stylebox_override("focus"):
		ok = false
	if _copy_button == null or _export_button == null \
			or _copy_button.focus_neighbor_left.is_empty() \
			or _copy_button.focus_neighbor_right.is_empty() \
			or _copy_button.focus_neighbor_top.is_empty() \
			or _copy_button.focus_neighbor_bottom.is_empty() \
			or _export_button.focus_neighbor_left.is_empty() \
			or _export_button.focus_neighbor_right.is_empty() \
			or _export_button.focus_neighbor_top.is_empty() \
			or _export_button.focus_neighbor_bottom.is_empty() \
			or not _copy_button.has_theme_stylebox_override("focus") \
			or not _export_button.has_theme_stylebox_override("focus"):
		ok = false
	if _confirm_button == null or _cancel_button == null \
			or _amount_edit == null or _amount_dec_button == null \
			or _amount_inc_button == null:
		return false
	if _borrow_confirm_button == null or _borrow_cancel_button == null \
			or _borrow_amount_edit == null or _borrow_amount_dec == null \
			or _borrow_amount_inc == null:
		return false
	for control in [_confirm_button, _cancel_button,
			_borrow_confirm_button, _borrow_cancel_button]:
		if control.focus_neighbor_left.is_empty() or control.focus_neighbor_right.is_empty():
			ok = false
		if control.focus_neighbor_top.is_empty() or control.focus_neighbor_bottom.is_empty():
			ok = false
	for control in [_amount_edit, _amount_dec_button, _amount_inc_button,
			_borrow_amount_edit, _borrow_amount_dec, _borrow_amount_inc]:
		if control.focus_neighbor_left.is_empty() or control.focus_neighbor_right.is_empty():
			ok = false
		if control.focus_neighbor_top.is_empty() or control.focus_neighbor_bottom.is_empty():
			ok = false
		if not control.has_theme_stylebox_override("focus"):
			ok = false
	return ok


# --- state application -----------------------------------------------------

func _parse_loan(raw: Dictionary, row_index: int) -> Dictionary:
	var principal := _safe_float(raw.get("principal", 0.0), 0.0)
	var balance := _safe_float(raw.get("balance", 0.0), 0.0)
	var rate := _safe_float(raw.get("rate_per_day", 0.0), 0.0)
	var payment := _safe_float(raw.get("payment_per_day", 0.0), 0.0)
	var interest := _safe_float(raw.get("interest_per_day", balance * rate), balance * rate)
	var next_principal := minf(payment, balance) if payment > 0.0 else balance
	var next_payment := _safe_float(
		raw.get("next_payment", interest + next_principal), interest + next_principal)
	var remaining_days := _safe_float(raw.get("remaining_days", 0.0), 0.0)
	if remaining_days <= 0.0 and payment > 0.0:
		remaining_days = balance / payment
	var whole_days := ceilf(maxf(remaining_days, 0.0))
	var projected_interest := _safe_float(raw.get("projected_interest", 0.0), 0.0)
	var total_remaining := _safe_float(
		raw.get("total_remaining", balance + projected_interest),
		balance + projected_interest)
	var payoff_day := _safe_int(raw.get("payoff_day", 0), 0)
	if payoff_day <= 0 and payment > 0.0:
		payoff_day = int(ceilf(maxf(
			_safe_float(raw.get("days_elapsed", 0.0), 0.0) + remaining_days, 0.0)))
	return {
		"row": row_index,
		"index": _safe_int(raw.get("index", row_index), row_index),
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
		"raw": raw,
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
	_apply_borrow_action()
	_refresh_reason()
	if _confirm_open:
		_apply_confirm()
	if _borrow_open:
		if _borrow_allowed():
			_apply_borrow()
		else:
			_reset_borrow()
	_sync_actions()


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


func _borrow_allowed() -> bool:
	return _available and _open_economy and _borrow_disabled_code() == ""


func _borrow_capacity() -> float:
	if not _open_economy:
		return 0.0
	return maxf(minf(_max_loan, _max_total_debt - _debt), 0.0)


func _borrow_disabled_code() -> String:
	if not _available or not _open_economy:
		return "treasury_unavailable"
	if _bankrupt:
		return "bankrupt"
	if _loan_count >= _max_loans:
		return "too_many_loans"
	if _debt >= _max_total_debt - 0.000001 \
			or _borrow_capacity() < MIN_BORROW_AMOUNT - 0.000001:
		return "max_debt"
	if not _can_borrow:
		return "borrow_unavailable"
	return ""


func _borrow_reason_text_for(code: String) -> String:
	match code:
		"invalid_amount":
			return _t("base.ui.debt.borrow.reason.invalid_amount", "Invalid loan amount.")
		"exceeds_max_loan":
			return _t(
				"base.ui.debt.borrow.reason.exceeds_max_loan",
				"Amount exceeds the per-loan limit.")
		"exceeds_debt_limit":
			return _t(
				"base.ui.debt.borrow.reason.exceeds_debt_limit",
				"Amount exceeds remaining borrowing room.")
		"bankrupt":
			return _t(
				"base.ui.debt.borrow.reason.bankrupt",
				"Bankrupt city cannot borrow.")
		"too_many_loans":
			return _t(
				"base.ui.debt.borrow.reason.too_many_loans",
				"Maximum active loans reached.")
		"max_debt":
			return _t(
				"base.ui.debt.borrow.reason.max_debt",
				"Total debt limit reached.")
		"loan_rejected":
			return _t("base.ui.debt.borrow.reason.loan_rejected", "Loan rejected.")
		"treasury_unavailable", "seed_mismatch", "invalid_seed":
			return _t(
				"base.ui.debt.borrow.reason.treasury_unavailable",
				"Treasury unavailable.")
		"borrow_unavailable":
			return _t(
				"base.ui.debt.borrow.reason.borrow_unavailable",
				"Borrowing unavailable.")
		_:
			if code == "":
				return ""
			return _t(
				"base.ui.debt.borrow.reason.unknown", "Borrowing unavailable.")


func _apply_borrow_action() -> void:
	if _borrow_button == null or _borrow_unavailable == null:
		return
	var visible := _available and _open_economy
	var allowed := _borrow_allowed()
	var code := _borrow_disabled_code() if visible else ""
	_borrow_button.visible = visible
	_borrow_button.disabled = not allowed
	_borrow_button.focus_mode = Control.FOCUS_ALL if allowed else Control.FOCUS_NONE
	_borrow_button.text = _t("base.ui.debt.borrow", "Borrow")
	_borrow_button.accessibility_name = _clip(
		_t("base.ui.debt.a11y.borrow", "Borrow a custom loan amount"),
		A11Y_NAME_LIMIT)
	_borrow_button.accessibility_description = _clip(
		_t(
			"base.ui.debt.a11y.borrow_desc",
			"Opens the loan form with a live repayment quote."),
		A11Y_DESCRIPTION_LIMIT)
	var disabled_text := ""
	if visible and code != "":
		var reason := _borrow_reason_text_for(code)
		disabled_text = _t(
			"base.ui.debt.borrow.disabled",
			"Borrowing unavailable: {reason}",
			{"reason": reason})
		_borrow_button.accessibility_name = _clip(
			_t(
				"base.ui.debt.a11y.borrow_disabled",
				"Borrowing unavailable: {reason}",
				{"reason": reason}),
			A11Y_NAME_LIMIT)
		_borrow_button.accessibility_description = _clip(
			_t(
				"base.ui.debt.borrow.status_desc",
				"Borrowing is blocked; no loan changes can be made."),
			A11Y_DESCRIPTION_LIMIT)
	_borrow_unavailable.text = disabled_text
	_borrow_unavailable.visible = disabled_text != ""
	_borrow_unavailable.accessibility_name = _clip(disabled_text, A11Y_NAME_LIMIT)
	_borrow_unavailable.accessibility_description = _clip(
		disabled_text, A11Y_DESCRIPTION_LIMIT)


func _borrow_quote(amount: float) -> Dictionary:
	var rate := _loan_rate_per_day
	var term := _loan_term_days
	var payment := amount / term if term > 0.0 else 0.0
	var interest_per_day := amount * rate
	var remaining_days := amount / payment if payment > 0.0 else 0.0
	var whole_days := ceilf(maxf(remaining_days, 0.0))
	var projected_interest := 0.0
	if whole_days > 0.0:
		projected_interest = rate * (
			whole_days * amount
			- payment * whole_days * (whole_days - 1.0) * 0.5)
	projected_interest = maxf(projected_interest, 0.0)
	return {
		"amount": amount,
		"rate_per_day": rate,
		"term_days": term,
		"payment_per_day": payment,
		"interest_per_day": interest_per_day,
		"projected_interest": projected_interest,
		"total_repayment": amount + projected_interest,
		"treasury_before": _borrow_balance_before,
		"treasury_after": _borrow_balance_before + amount,
	}


func _borrow_error_text() -> String:
	if _borrow_amount_error_code != "":
		return _borrow_reason_text_for(_borrow_amount_error_code)
	if _borrow_refusal_code != "":
		var reason := _borrow_reason_text_for(_borrow_refusal_code)
		return _t(
			"base.ui.debt.borrow.error_code",
			"{reason} ({code})",
			{"reason": reason, "code": _borrow_refusal_code})
	return ""


func _apply_borrow() -> void:
	if not _borrow_open or _borrow_box == null:
		return
	var amount_text := _fmt_float(_borrow_amount, 2)
	var quote := _borrow_quote(_borrow_amount)
	var rate_text := _fmt_float(_loan_rate_per_day * 100.0, 2)
	var days_text := _fmt_int(roundi(_loan_term_days))
	var interest_text := _fmt_float(float(quote.get("interest_per_day", 0.0)), 2)
	var payment_text := _fmt_float(float(quote.get("payment_per_day", 0.0)), 2)
	var projected_text := _fmt_float(
		float(quote.get("projected_interest", 0.0)), 2)
	var total_text := _fmt_float(float(quote.get("total_repayment", 0.0)), 2)
	var limit_text := _fmt_float(_max_loan, 2)
	var available_text := _fmt_float(_borrow_capacity(), 2)
	var treasury_before := _fmt_float(_borrow_balance_before, 2)
	var treasury_after := _fmt_float(
		float(quote.get("treasury_after", _borrow_balance_before)), 2)
	var step_text := _fmt_float(BORROW_STEP, 2)
	var cap_text := _fmt_float(_borrow_capacity(), 2)
	_borrow_label.text = _t(
		"base.ui.debt.borrow.confirm",
		"Borrow {amount}?",
		{"amount": amount_text})
	_borrow_rate.text = _t(
		"base.ui.debt.borrow.rate",
		"Rate {rate}%/day · Term {days} days",
		{"rate": rate_text, "days": days_text})
	_borrow_payment.text = _t(
		"base.ui.debt.borrow.payment",
		"Interest/day {interest} · Payment/day {payment}",
		{"interest": interest_text, "payment": payment_text})
	_borrow_total.text = _t(
		"base.ui.debt.borrow.total",
		"Projected interest {interest} · Total repayment {total}",
		{"interest": projected_text, "total": total_text})
	_borrow_limit.text = _t(
		"base.ui.debt.borrow.limit",
		"Per-loan limit {limit} · Available {available}",
		{"limit": limit_text, "available": available_text})
	_borrow_treasury.text = _t(
		"base.ui.debt.borrow.treasury",
		"Treasury {before} → {after}",
		{"before": treasury_before, "after": treasury_after})
	for label in [
		_borrow_label, _borrow_rate, _borrow_payment, _borrow_total,
		_borrow_limit, _borrow_treasury,
	]:
		label.accessibility_name = _clip(label.text, A11Y_NAME_LIMIT)
		label.accessibility_description = _clip(label.text, A11Y_DESCRIPTION_LIMIT)
	_borrow_label.accessibility_name = _clip(
		_t(
			"base.ui.debt.a11y.borrow_label",
			"Borrow {amount} with the quoted terms",
			{"amount": amount_text}),
		A11Y_NAME_LIMIT)
	_borrow_amount_label.text = _t(
		"base.ui.debt.borrow.amount_label", "Loan amount")
	_borrow_amount_label.accessibility_name = _clip(
		_borrow_amount_label.text, A11Y_NAME_LIMIT)
	_borrow_amount_label.accessibility_description = _clip(
		_t(
			"base.ui.debt.a11y.borrow_amount_desc",
			"Up to {amount}; step buttons adjust by {step}.",
			{"amount": cap_text, "step": step_text}),
		A11Y_DESCRIPTION_LIMIT)
	_borrow_amount_edit.accessibility_name = _clip(
		_t("base.ui.debt.a11y.borrow_amount", "Loan amount"),
		A11Y_NAME_LIMIT)
	_borrow_amount_edit.accessibility_description = _clip(
		_t(
			"base.ui.debt.a11y.borrow_amount_desc",
			"Up to {amount}; step buttons adjust by {step}.",
			{"amount": cap_text, "step": step_text}),
		A11Y_DESCRIPTION_LIMIT)
	_borrow_amount_dec.accessibility_name = _clip(
		_t("base.ui.debt.a11y.borrow_dec", "Decrease loan amount"),
		A11Y_NAME_LIMIT)
	_borrow_amount_dec.accessibility_description = _clip(
		_t(
			"base.ui.debt.a11y.borrow_dec_desc",
			"Lowers the loan amount by {step}.",
			{"step": step_text}),
		A11Y_DESCRIPTION_LIMIT)
	_borrow_amount_inc.accessibility_name = _clip(
		_t("base.ui.debt.a11y.borrow_inc", "Increase loan amount"),
		A11Y_NAME_LIMIT)
	_borrow_amount_inc.accessibility_description = _clip(
		_t(
			"base.ui.debt.a11y.borrow_inc_desc",
			"Raises the loan amount by {step}.",
			{"step": step_text}),
		A11Y_DESCRIPTION_LIMIT)
	var error_text := _borrow_error_text()
	_borrow_error.text = error_text
	_borrow_error.visible = error_text != ""
	_borrow_error.accessibility_name = _clip(error_text, A11Y_NAME_LIMIT)
	_borrow_error.accessibility_description = _clip(
		error_text, A11Y_DESCRIPTION_LIMIT)
	_borrow_confirm_button.text = _t(
		"base.ui.debt.borrow.confirm_button", "Confirm borrow")
	_borrow_confirm_button.accessibility_name = _clip(
		_t(
			"base.ui.debt.a11y.borrow_confirm",
			"Confirm borrowing {amount}",
			{"amount": amount_text}),
		A11Y_NAME_LIMIT)
	_borrow_confirm_button.accessibility_description = _clip(
		_t(
			"base.ui.debt.a11y.borrow_confirm_desc",
			"Adds the principal to the treasury once and creates a loan."),
		A11Y_DESCRIPTION_LIMIT)
	_borrow_cancel_button.text = _t(
		"base.ui.debt.borrow.cancel_button", "Cancel")
	_borrow_cancel_button.accessibility_name = _clip(
		_t("base.ui.debt.a11y.borrow_cancel", "Cancel borrowing and return focus."),
		A11Y_NAME_LIMIT)
	_borrow_cancel_button.accessibility_description = _clip(
		_t(
			"base.ui.debt.a11y.borrow_cancel_desc",
			"Leaves the treasury and loans unchanged."),
		A11Y_DESCRIPTION_LIMIT)


func _sort_enabled() -> bool:
	return _sort_button != null and _available and _open_economy \
		and is_inside_tree() and is_visible_in_tree()


func _apply_sort() -> void:
	if _loans.size() < 2:
		return
	_loans.sort_custom(_loan_sort_less)


## Default keeps the persisted payload order; every other mode compares the
## numeric primary key ascending, then loan index, then payload position.
func _loan_sort_less(a: Dictionary, b: Dictionary) -> bool:
	if _sort_mode == SORT_DEFAULT:
		return int(a.get("row", 0)) < int(b.get("row", 0))
	var key_a = _loan_sort_key(a)
	var key_b = _loan_sort_key(b)
	var has_a := key_a != null
	var has_b := key_b != null
	if has_a != has_b:
		return has_a
	if has_a and float(key_a) != float(key_b):
		return float(key_a) < float(key_b)
	var index_a := _loan_sort_index(a)
	var index_b := _loan_sort_index(b)
	if index_a != index_b:
		return index_a < index_b
	return int(a.get("row", 0)) < int(b.get("row", 0))


## Numeric-aware primary key for the active mode; null (sorted last) for
## absent, non-finite, or non-positive values.
func _loan_sort_key(loan: Dictionary) -> Variant:
	var value := 0.0
	match _sort_mode:
		SORT_BALANCE:
			value = float(loan.get("balance", 0.0))
		SORT_INTEREST:
			value = float(loan.get("interest_per_day", 0.0))
		SORT_PAYOFF:
			value = float(loan.get("payoff_day", 0))
		SORT_ORIGINAL:
			value = float(loan.get("principal", 0.0))
		_:
			return null
	if not is_finite(value) or value <= 0.0:
		return null
	return value


func _loan_sort_index(loan: Dictionary) -> int:
	var index := int(loan.get("index", -1))
	return index if index >= 0 else 0x7fffffff


func _sort_mode_text(mode: String) -> String:
	if SORT_KEYS.has(mode):
		return _t(str(SORT_KEYS[mode]), str(SORT_FALLBACKS.get(mode, "Default")))
	return _t("base.ui.debt.sort.default", "Default")


func _refresh_sort_label() -> void:
	if _sort_button == null:
		return
	var mode_text := _sort_mode_text(_sort_mode)
	_sort_button.text = _clip(
		_t("base.ui.debt.sort.label", "Sort: {mode}", {"mode": mode_text}),
		A11Y_NAME_LIMIT)
	_sort_button.accessibility_name = _clip(
		_t("base.ui.debt.sort.a11y_name", "Sort loans: {mode}", {"mode": mode_text}),
		A11Y_NAME_LIMIT)
	_sort_button.accessibility_description = _clip(
		_t(
			"base.ui.debt.sort.desc",
			"Press Enter, Space, A, Left, or Right to change the loan sort order."),
		A11Y_DESCRIPTION_LIMIT)


func _sort_announcement() -> String:
	var mode_text := _sort_mode_text(_sort_mode)
	if _loans.is_empty():
		return _t(
			"base.ui.debt.sort.announce_empty", "Sorted by {mode}. No loans.",
			{"mode": mode_text})
	return _t(
		"base.ui.debt.sort.announce", "Sorted by {mode}. {count} loans.",
		{"mode": mode_text, "count": _fmt_int(_loans.size())})


func _on_sort_pressed() -> void:
	if _sort_button != null and not _sort_button.has_focus() and is_inside_tree():
		_sort_button.grab_focus()
	cycle_sort(1)


func _cycle_sort_focus(step: int) -> bool:
	if not has_sort_focus():
		return false
	return cycle_sort(step)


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
	_refresh_sort_label()
	if _copy_button != null:
		_copy_button.text = _t("base.ui.debt.copy", "Copy")
		_copy_button.accessibility_name = _clip(
			_copy_button.text, A11Y_NAME_LIMIT)
		_copy_button.accessibility_description = _clip(_t(
			"base.ui.debt.copy_desc",
			"Copy the full loans and debt section as TSV."),
			A11Y_DESCRIPTION_LIMIT)
	if _export_button != null:
		_export_button.text = _t("base.ui.debt.export", "Export TSV")
		_export_button.accessibility_name = _clip(
			_export_button.text, A11Y_NAME_LIMIT)
		_export_button.accessibility_description = _clip(_t(
			"base.ui.debt.export_desc",
			"Save the full loans and debt section as a TSV file."),
			A11Y_DESCRIPTION_LIMIT)
	if _live != null:
		_live.accessibility_name = _clip(_t(
			"base.ui.debt.a11y.live", "Loans and debt announcements"),
			A11Y_NAME_LIMIT)
		if str(_live.accessibility_description).is_empty():
			_live.accessibility_description = _live.accessibility_name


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


func _borrow_amount_control_focused() -> bool:
	if _borrow_amount_edit != null and _borrow_amount_edit.has_focus():
		return true
	if _borrow_amount_dec != null and _borrow_amount_dec.has_focus():
		return true
	if _borrow_amount_inc != null and _borrow_amount_inc.has_focus():
		return true
	return false


func _borrow_control_focused() -> bool:
	if _borrow_amount_control_focused():
		return true
	if _borrow_confirm_button != null and _borrow_confirm_button.has_focus():
		return true
	if _borrow_cancel_button != null and _borrow_cancel_button.has_focus():
		return true
	return false


func _move_borrow_amount_focus(direction: int) -> bool:
	var current := 1
	if _borrow_amount_dec != null and _borrow_amount_dec.has_focus():
		current = 0
	elif _borrow_amount_inc != null and _borrow_amount_inc.has_focus():
		current = 2
	match clampi(current + direction, 0, 2):
		0:
			return focus_borrow_amount_dec()
		1:
			return focus_borrow_amount()
		_:
			return focus_borrow_amount_inc()


func _on_borrow_pressed() -> void:
	_open_borrow_form()


func _on_borrow_amount_text_changed(text: String) -> void:
	if not borrow_open():
		return
	_borrow_amount_seen_text = text
	_borrow_refusal_code = ""
	var check := _validate_borrow_amount_text(text)
	if bool(check.get("ok", false)):
		_borrow_amount_error_code = ""
		_borrow_amount = float(check.get("amount", 0.0))
	else:
		_borrow_amount_error_code = str(check.get("code", "invalid_amount"))
	_apply_borrow()


func _on_borrow_amount_submitted(text: String) -> void:
	if not borrow_open():
		return
	if text != _borrow_amount_seen_text:
		_on_borrow_amount_text_changed(text)
	if _borrow_amount_error_code == "":
		focus_borrow_confirm()
	else:
		_apply_borrow()


func _on_borrow_amount_gui_input(event: InputEvent) -> void:
	if not borrow_open() or not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	if key.physical_keycode == KEY_ESCAPE:
		_borrow_amount_edit.accept_event()
		_on_borrow_cancel_pressed()
	elif key.physical_keycode == KEY_UP:
		_borrow_amount_edit.accept_event()
		handle_pad("ui_up")
	elif key.physical_keycode == KEY_DOWN:
		_borrow_amount_edit.accept_event()
		handle_pad("ui_down")


func _on_borrow_amount_step_pressed(direction: int) -> void:
	if not borrow_open():
		return
	var capacity := _borrow_capacity()
	if not is_finite(capacity) or capacity < MIN_BORROW_AMOUNT:
		return
	var current := _borrow_amount
	if not is_finite(current) or current <= 0.0:
		current = minf(BORROW_DEFAULT_AMOUNT, capacity)
	var next := current + float(direction) * BORROW_STEP
	var minimum := minf(BORROW_STEP, capacity)
	next = clampf(next, minimum, capacity)
	if direction > 0 and next >= capacity - 0.0001:
		next = capacity
	else:
		next = snappedf(next, 0.01)
		next = clampf(next, minimum, capacity)
	var text := _fmt_float(next, 2)
	_borrow_amount_error_code = ""
	_borrow_refusal_code = ""
	_borrow_amount = next
	_borrow_amount_seen_text = text
	_borrow_amount_edit.text = text
	_apply_borrow()


func _validate_borrow_amount_text(text: String) -> Dictionary:
	var parsed := _parse_amount_text(text)
	if not bool(parsed.get("ok", false)):
		return {"ok": false, "code": "invalid_amount"}
	var amount := float(parsed.get("amount", 0.0))
	if not is_finite(amount) or amount < MIN_BORROW_AMOUNT - 0.000001:
		return {"ok": false, "code": "invalid_amount"}
	if not is_finite(_max_loan) or amount > _max_loan + 0.000001:
		return {"ok": false, "code": "exceeds_max_loan"}
	if not is_finite(_borrow_capacity()) \
			or amount > _borrow_capacity() + 0.000001:
		return {"ok": false, "code": "exceeds_debt_limit"}
	var snapped := snappedf(amount, 0.01)
	if not is_finite(snapped) or snapped < MIN_BORROW_AMOUNT:
		return {"ok": false, "code": "invalid_amount"}
	if snapped > _borrow_capacity() + 0.000001:
		return {"ok": false, "code": "exceeds_debt_limit"}
	return {"ok": true, "code": "", "amount": snapped}


func _open_borrow_form() -> void:
	if not _borrow_allowed():
		return
	if _confirm_open:
		_reset_confirm()
	var capacity := _borrow_capacity()
	if not is_finite(capacity) or capacity < MIN_BORROW_AMOUNT:
		return
	var default_amount := minf(BORROW_DEFAULT_AMOUNT, capacity)
	default_amount = clampf(
		snappedf(default_amount, 0.01), MIN_BORROW_AMOUNT, capacity)
	_borrow_open = true
	_borrow_balance_before = _balance
	_borrow_debt_before = _debt
	_borrow_loan_count_before = _loan_count
	_borrow_capacity_before = capacity
	_borrow_amount = default_amount
	_borrow_amount_error_code = ""
	_borrow_refusal_code = ""
	_borrow_amount_seen_text = _fmt_float(default_amount, 2)
	_borrow_amount_edit.text = _borrow_amount_seen_text
	_borrow_box.visible = true
	_apply_borrow()
	_borrow_tween = UiMotion.fade_in(_borrow_box, REVEAL_SECONDS)
	_last_reveal_instant = UiMotion.duration(REVEAL_SECONDS) <= 0.0
	if _last_reveal_instant:
		_borrow_box.modulate.a = 1.0
	_borrow_cancel_button.grab_focus()


func _reset_borrow() -> void:
	if _borrow_amount_edit != null and _borrow_amount_edit.has_focus():
		_borrow_amount_edit.release_focus()
	_borrow_open = false
	_borrow_amount = 0.0
	_borrow_balance_before = 0.0
	_borrow_debt_before = 0.0
	_borrow_capacity_before = 0.0
	_borrow_loan_count_before = 0
	_borrow_amount_seen_text = ""
	_borrow_amount_error_code = ""
	_borrow_refusal_code = ""
	if _borrow_error != null:
		_borrow_error.text = ""
		_borrow_error.visible = false
	if _borrow_box != null:
		_borrow_box.visible = false
		_reveal_borrow_settle()


func _on_borrow_cancel_pressed() -> void:
	if not _borrow_open:
		return
	_reset_borrow()
	_focus_after_borrow()


func _on_borrow_confirm_pressed() -> void:
	if not _borrow_open:
		return
	if _borrow_amount_edit != null \
			and _borrow_amount_edit.text != _borrow_amount_seen_text:
		_on_borrow_amount_text_changed(_borrow_amount_edit.text)
	if _borrow_amount_error_code != "":
		_apply_borrow()
		return
	var amount := _borrow_amount
	_borrow_refusal_code = ""
	borrow_requested.emit(amount)
	if _borrow_refusal_code != "":
		_apply_borrow()
		if not _borrow_control_focused():
			focus_borrow_confirm()
		return
	if borrow_open():
		_reset_borrow()
	_focus_after_borrow()


func _focus_after_borrow() -> void:
	if _borrow_allowed() and focus_borrow():
		return
	for index in _loans.size():
		if _focus_row(index):
			return


func _reveal_borrow_settle() -> void:
	if _borrow_tween != null:
		UiMotion.cancel(_borrow_tween, _borrow_box, 1.0)
		_borrow_tween = null
	if _borrow_box != null:
		_borrow_box.modulate.a = 1.0


func _open_confirm(row_index: int) -> void:
	if not _row_confirmable(row_index):
		return
	if _borrow_open:
		_reset_borrow()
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


func _export_has_model() -> bool:
	return _available and _open_economy and _raw_loan_entries().size() > 0


func _raw_loan_entries() -> Array:
	var result: Array = []
	if not _available or not _open_economy:
		return result
	var raw = _state.get("loans", [])
	if raw is Array:
		for item in raw:
			if item is Dictionary:
				result.append(item)
	return result


func _actions_enabled() -> bool:
	return _export_has_model() and is_inside_tree() and is_visible_in_tree()


func _copy_enabled() -> bool:
	return _actions_enabled() and _copy_button != null \
		and is_instance_valid(_copy_button) and not _copy_button.disabled \
		and _copy_button.focus_mode == Control.FOCUS_ALL


func _export_enabled() -> bool:
	return _actions_enabled() and _export_button != null \
		and is_instance_valid(_export_button) and not _export_button.disabled \
		and _export_button.focus_mode == Control.FOCUS_ALL


func _sync_actions() -> void:
	var enabled := _actions_enabled()
	if _action_bar != null:
		_action_bar.visible = enabled
	if _copy_button != null:
		_copy_button.visible = enabled
		_copy_button.disabled = not enabled
		_copy_button.focus_mode = (
			Control.FOCUS_ALL if enabled else Control.FOCUS_NONE)
	if _export_button != null:
		_export_button.visible = enabled
		_export_button.disabled = not enabled
		_export_button.focus_mode = (
			Control.FOCUS_ALL if enabled else Control.FOCUS_NONE)
	var sort_enabled := _sort_enabled()
	if _sort_button != null:
		_sort_button.visible = _available and _open_economy
		_sort_button.disabled = not sort_enabled
		_sort_button.focus_mode = (
			Control.FOCUS_ALL if sort_enabled else Control.FOCUS_NONE)
	if not enabled:
		_release_action_focus()
	if not sort_enabled and has_sort_focus() and _sort_button != null:
		_sort_button.release_focus()
	_wire_action_neighbors()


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
		var control = actions[i]
		if control != null and (control as Control).has_focus():
			index = i
			break
	var next := posmod(index + step, actions.size())
	var target = actions[next]
	if target != null:
		(target as Control).grab_focus()


func _activate_action() -> void:
	if _copy_button != null and _copy_button.has_focus():
		copy_loans()
	elif _export_button != null and _export_button.has_focus():
		export_loans()
	elif _sort_button != null and _sort_button.has_focus():
		cycle_sort(1)


func _on_copy_pressed() -> void:
	copy_loans()


func _on_export_pressed() -> void:
	export_loans()


func export_columns() -> Array:
	return [
		_t("base.ui.debt.export.column.row", "Row type"),
		_t("base.ui.debt.export.column.id", "ID"),
		_t("base.ui.debt.export.column.name", "Name / metric"),
		_t("base.ui.debt.export.column.value", "Value"),
		_t("base.ui.debt.export.column.principal", "Original amount"),
		_t("base.ui.debt.export.column.balance", "Remaining principal"),
		_t("base.ui.debt.export.column.interest", "Daily interest"),
		_t("base.ui.debt.export.column.payment", "Payment per day"),
		_t("base.ui.debt.export.column.next_payment", "Next payment"),
		_t("base.ui.debt.export.column.term", "Remaining term (days)"),
		_t("base.ui.debt.export.column.projected_interest", "Projected interest"),
		_t("base.ui.debt.export.column.total", "Projected total"),
		_t("base.ui.debt.export.column.payoff_day", "Projected payoff day"),
		_t("base.ui.debt.export.column.treasury", "Treasury balance"),
		_t("base.ui.debt.export.column.missing", "Missing"),
	]


func _int_or_null(value) -> Variant:
	if value is int:
		return value
	if value is float and is_finite(value):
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
	return null


func _nonneg_float_or_null(value) -> Variant:
	var parsed = _float_or_null(value)
	if parsed == null or float(parsed) < 0.0:
		return null
	return parsed


func _blank_export_row() -> Array:
	var row: Array = []
	for _index in EXPORT_COLUMN_COUNT:
		row.append("")
	return row


func _missing_reason(code: String) -> String:
	var fallback := code
	match code:
		"index":
			fallback = "Loan index unavailable."
		"principal":
			fallback = "Original amount unavailable."
		"balance":
			fallback = "Remaining principal unavailable."
		"interest":
			fallback = "Daily interest unavailable."
		"payment":
			fallback = "Daily payment unavailable."
		"next_payment":
			fallback = "Next payment unavailable."
		"term":
			fallback = "Remaining term unavailable."
		"projected_interest":
			fallback = "Projected interest unavailable."
		"total":
			fallback = "Projected total unavailable."
		"payoff_day":
			fallback = "Projected payoff day unavailable."
		"loan_count":
			fallback = "Active loan count unavailable."
		"debt":
			fallback = "Total remaining principal unavailable."
		"treasury":
			fallback = "Treasury balance unavailable."
	return _t("base.ui.debt.export.missing.%s" % code, fallback)


func _join_missing(reasons: Array) -> String:
	if reasons.is_empty():
		return ""
	var parts: PackedStringArray = PackedStringArray()
	for reason in reasons:
		parts.append(str(reason))
	return " · ".join(parts)


func _loan_export_less(a: Dictionary, b: Dictionary) -> bool:
	var a_index = a.get("index", null)
	var b_index = b.get("index", null)
	var a_ok := a_index != null
	var b_ok := b_index != null
	if a_ok != b_ok:
		return a_ok
	if a_ok and int(a_index) != int(b_index):
		return int(a_index) < int(b_index)
	return int(a.get("order", 0)) < int(b.get("order", 0))


func _ordered_export_loans() -> Array:
	var ordered: Array = []
	# Non-Default modes share the exact presentation order of the visible rows
	# (already filtered and sorted) so display, a11y, and Copy/Export agree.
	if _sort_mode != SORT_DEFAULT:
		for loan in _loans:
			ordered.append({
				"order": int(loan.get("row", 0)),
				"index": loan.get("index", null),
				"raw": loan.get("raw", {}),
			})
		return ordered
	var entries := _raw_loan_entries()
	for order in entries.size():
		var raw: Dictionary = entries[order]
		ordered.append({
			"order": order,
			"index": _nonneg_int_or_null(raw.get("index", null)),
			"raw": raw,
		})
	ordered.sort_custom(_loan_export_less)
	return ordered


func _summary_export_row(
		metric_key: String, metric_fallback: String, value_text: String,
		missing_code: String) -> Array:
	var row := _blank_export_row()
	row[COL_ROW] = _t("base.ui.debt.export.row.summary", "Summary")
	row[COL_NAME] = _t(metric_key, metric_fallback)
	if missing_code.is_empty():
		row[COL_VALUE] = value_text
	else:
		row[COL_VALUE] = NOT_AVAILABLE
		row[COL_MISSING] = _missing_reason(missing_code)
	return row


func _summary_aggregate(
		entries: Array, key: String, code: String, as_int: bool) -> Dictionary:
	var total := 0.0
	var max_int := 0
	for item in entries:
		var value = (
			_nonneg_int_or_null((item as Dictionary).get(key, null))
			if as_int
			else _nonneg_float_or_null((item as Dictionary).get(key, null))
		)
		if value == null:
			return {"ok": false, "code": code}
		if as_int:
			max_int = maxi(max_int, int(value))
		else:
			total += float(value)
	if entries.is_empty():
		return {"ok": false, "code": code}
	if as_int:
		return {"ok": true, "text": _fmt_int(max_int)}
	return {"ok": true, "text": _fmt_float(total, 2)}


func _float_export_cell(
		row: Array, column: int, raw: Dictionary, key: String, code: String,
		reasons: Array) -> void:
	var value = _nonneg_float_or_null(raw.get(key, null))
	if value == null:
		row[column] = NOT_AVAILABLE
		reasons.append(_missing_reason(code))
	else:
		row[column] = _fmt_float(float(value), 2)


func _loan_export_row(raw: Dictionary) -> Array:
	var row := _blank_export_row()
	row[COL_ROW] = _t("base.ui.debt.export.row.loan", "Loan")
	var reasons: Array = []
	var parsed_index = _nonneg_int_or_null(raw.get("index", null))
	if parsed_index == null:
		row[COL_ID] = NOT_AVAILABLE
		row[COL_NAME] = NOT_AVAILABLE
		reasons.append(_missing_reason("index"))
	else:
		var id_text := _fmt_int(int(parsed_index))
		row[COL_ID] = id_text
		row[COL_NAME] = _t(
			"base.ui.debt.export.loan_name", "Loan {index}",
			{"index": id_text})
	_float_export_cell(row, COL_PRINCIPAL, raw, "principal", "principal", reasons)
	_float_export_cell(row, COL_BALANCE, raw, "balance", "balance", reasons)
	_float_export_cell(row, COL_INTEREST, raw, "interest_per_day", "interest", reasons)
	_float_export_cell(row, COL_PAYMENT, raw, "payment_per_day", "payment", reasons)
	_float_export_cell(
		row, COL_NEXT_PAYMENT, raw, "next_payment", "next_payment", reasons)
	var days = _nonneg_float_or_null(raw.get("remaining_days", null))
	if days == null:
		row[COL_TERM] = NOT_AVAILABLE
		reasons.append(_missing_reason("term"))
	else:
		row[COL_TERM] = _fmt_int(int(ceilf(float(days))))
	_float_export_cell(
		row, COL_PROJECTED_INTEREST, raw, "projected_interest",
		"projected_interest", reasons)
	_float_export_cell(row, COL_TOTAL, raw, "total_remaining", "total", reasons)
	var payoff = _nonneg_int_or_null(raw.get("payoff_day", null))
	if payoff == null:
		row[COL_PAYOFF_DAY] = NOT_AVAILABLE
		reasons.append(_missing_reason("payoff_day"))
	else:
		row[COL_PAYOFF_DAY] = _fmt_int(int(payoff))
	row[COL_MISSING] = _join_missing(reasons)
	return row


## Full modeled loan section: fixed summary rows first, then one row per active
## loan in deterministic ascending index order (missing indices last, ties by
## payload position), independent of focus, confirmation/form state, UI caps,
## and payload order. Absent/invalid/non-finite/negative fields render `—` with
## explicit localized Missing reasons; nothing is fabricated.
func export_rows() -> Array:
	var rows: Array = []
	if not _export_has_model():
		return rows
	var entries := _raw_loan_entries()
	var count_val = _nonneg_int_or_null(_state.get("loan_count", null))
	rows.append(_summary_export_row(
		"base.ui.debt.export.metric.active_loans", "Active loans",
		_fmt_int(int(count_val)) if count_val != null else NOT_AVAILABLE,
		"" if count_val != null else "loan_count"))
	var debt_val = _nonneg_float_or_null(_state.get("debt", null))
	rows.append(_summary_export_row(
		"base.ui.debt.export.metric.remaining_principal",
		"Total remaining principal",
		_fmt_float(float(debt_val), 2) if debt_val != null else NOT_AVAILABLE,
		"" if debt_val != null else "debt"))
	var interest_val = _nonneg_float_or_null(
		_state.get("loan_interest_per_day", null))
	rows.append(_summary_export_row(
		"base.ui.debt.export.metric.daily_interest", "Daily interest",
		_fmt_float(float(interest_val), 2) if interest_val != null else NOT_AVAILABLE,
		"" if interest_val != null else "interest"))
	var daily_payment_val = _nonneg_float_or_null(
		_state.get("loan_payment_per_day", null))
	rows.append(_summary_export_row(
		"base.ui.debt.export.metric.daily_payment", "Daily payment",
		_fmt_float(float(daily_payment_val), 2) \
			if daily_payment_val != null else NOT_AVAILABLE,
		"" if daily_payment_val != null else "payment"))
	var projected_interest := _summary_aggregate(
		entries, "projected_interest", "projected_interest", false)
	rows.append(_summary_export_row(
		"base.ui.debt.export.metric.projected_interest",
		"Total projected interest",
		str(projected_interest.get("text", NOT_AVAILABLE)),
		"" if bool(projected_interest.get("ok", false)) \
			else str(projected_interest.get("code", "projected_interest"))))
	var next_payment := _summary_aggregate(
		entries, "next_payment", "next_payment", false)
	rows.append(_summary_export_row(
		"base.ui.debt.export.metric.next_payment", "Total next payment",
		str(next_payment.get("text", NOT_AVAILABLE)),
		"" if bool(next_payment.get("ok", false)) \
			else str(next_payment.get("code", "next_payment"))))
	var projected_total := _summary_aggregate(
		entries, "total_remaining", "total", false)
	rows.append(_summary_export_row(
		"base.ui.debt.export.metric.projected_total", "Projected total remaining",
		str(projected_total.get("text", NOT_AVAILABLE)),
		"" if bool(projected_total.get("ok", false)) \
			else str(projected_total.get("code", "total"))))
	var payoff_day := _summary_aggregate(entries, "payoff_day", "payoff_day", true)
	rows.append(_summary_export_row(
		"base.ui.debt.export.metric.payoff_day", "Projected payoff day",
		str(payoff_day.get("text", NOT_AVAILABLE)),
		"" if bool(payoff_day.get("ok", false)) \
			else str(payoff_day.get("code", "payoff_day"))))
	var balance_val = _nonneg_float_or_null(_state.get("balance", null))
	rows.append(_summary_export_row(
		"base.ui.debt.export.metric.treasury_balance", "Treasury balance",
		_fmt_float(float(balance_val), 2) if balance_val != null else NOT_AVAILABLE,
		"" if balance_val != null else "treasury"))
	for entry in _ordered_export_loans():
		rows.append(_loan_export_row((entry as Dictionary).get("raw", {})))
	return rows


func _export_summary_text() -> String:
	var count_val = _nonneg_int_or_null(_state.get("loan_count", null))
	var debt_val = _nonneg_float_or_null(_state.get("debt", null))
	var count_text := _fmt_int(int(count_val)) if count_val != null else NOT_AVAILABLE
	var debt_text := _fmt_float(float(debt_val), 2) if debt_val != null else NOT_AVAILABLE
	var title_text := _title.text if _title != null \
		else _t("base.ui.debt.title", "Loans & debt")
	return _t(
		"base.ui.debt.export.summary",
		"{title} — {count} active loans · {debt} remaining principal",
		{"title": title_text, "count": count_text, "debt": debt_text})


func export_text() -> String:
	if not _export_has_model():
		return ""
	var summary_line := _export_summary_text().replace("\n", " ")
	var table := format_tsv(export_columns(), export_rows())
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	return "# " + summary_line + "\n" + table + "\n"


func export_within_bounds() -> bool:
	if not _export_has_model():
		return false
	var rows := export_rows()
	if rows.is_empty() or rows.size() > _export_max_rows:
		return false
	return export_text().to_utf8_buffer().size() <= _export_max_bytes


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


func _export_missing_status() -> String:
	if not _available or not _open_economy:
		return "unavailable"
	if _raw_loan_entries().is_empty():
		return "empty"
	if not is_inside_tree() or not is_visible_in_tree():
		return "closed"
	return ""


func _export_missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	if status == "empty":
		return _t(
			"base.ui.debt.copy_empty" if is_copy
			else "base.ui.debt.export_empty",
			"No active loans to copy." if is_copy
			else "No active loans to export.")
	if status == "closed":
		return _t(
			"base.ui.debt.copy_closed" if is_copy
			else "base.ui.debt.export_closed",
			"Loans & debt closed; nothing to copy." if is_copy
			else "Loans & debt closed; nothing to export.")
	return _t(
		"base.ui.debt.copy_unavailable" if is_copy
		else "base.ui.debt.export_unavailable",
		"Treasury unavailable; nothing to copy." if is_copy
		else "Treasury unavailable; nothing to export.")


## Record the full modeled loan section as TSV in the clipboard (headless
## reports the unavailable clipboard and still records the exact text).
## Unavailable/empty/closed states refuse with explicit localized status.
func copy_loans() -> Dictionary:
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
		result["reason"] = missing_status
		_last_copy_result = result.duplicate(true)
		var missing_msg := _export_missing_message(missing_status, "copy")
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
	var msg := ""
	if result["status"] == "copied":
		msg = _t(
			"base.ui.debt.copied", "Copied {rows} rows.",
			{"rows": _fmt_int(rows)})
	else:
		msg = _t(
			"base.ui.debt.copy_clipboard_unavailable",
			"Clipboard unavailable; {rows} rows recorded.",
			{"rows": _fmt_int(rows)})
	_set_status(msg)
	_announce(msg, "copy")
	return result


## Export the full modeled loan section as deterministic TSV. Writes through a
## `.tmp` sibling plus rename so a partial file never appears under the final
## name. Empty/unavailable/closed/oversized/directory-target/IO-failure states
## refuse before touching the final file. `path` overrides the default
## `user://exports/loans.tsv`.
func export_loans(path: String = "") -> Dictionary:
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
		result["error"] = missing_status
		_last_export_result = result.duplicate(true)
		var missing_msg := _export_missing_message(missing_status, "export")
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
			"base.ui.debt.export_too_large",
			"Loans and debt too large to export.")
		_set_status(large_msg)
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
	if DirAccess.dir_exists_absolute(abs_path):
		fail_reason = "directory_target"
	else:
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
			"base.ui.debt.export_failed",
			"Export failed: {reason}.",
			{"reason": fail_reason})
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
		"base.ui.debt.exported", "Exported {rows} rows to {file}.",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()})
	_set_status(msg)
	_announce(msg, "export")
	return result


func _set_status(text: String) -> void:
	_status_text = _clip(text, A11Y_STATUS_LIMIT)
	if _status != null:
		_status.text = _status_text
		_status.visible = not _status_text.is_empty()
		_status.accessibility_name = _clip(_status_text, A11Y_NAME_LIMIT)
		_status.accessibility_description = _clip(
			_status_text, A11Y_DESCRIPTION_LIMIT)


func _announce(text: String, kind: String) -> void:
	var message := _clip(text, A11Y_LIVE_LIMIT)
	if _live == null:
		return
	_live.text = message
	_live.accessibility_name = _clip(_t(
		"base.ui.debt.a11y.live", "Loans and debt announcements"),
		A11Y_NAME_LIMIT)
	_live.accessibility_description = _clip(message, A11Y_DESCRIPTION_LIMIT)
	_live.accessibility_live = A11Y_LIVE_POLITE
	_last_announcement = message
	_last_announcement_kind = kind
	_announce_count += 1


func _snapshot() -> Dictionary:
	return {
		"available": _available and _open_economy,
		"open": _open_economy,
		"balance": _balance,
		"row_count": _loans.size(),
		"empty": _open_economy and _loans.is_empty(),
		"sort": _sort_mode,
		"confirm_open": _confirm_open,
		"confirm_index": _confirm_index,
		"confirm_amount": _confirm_amount,
		"refusal": _last_refusal,
		"borrow_open": _borrow_open,
		"borrow_amount": _borrow_amount,
		"borrow_capacity": _borrow_capacity(),
		"borrow_disabled_code": _borrow_disabled_code(),
		"borrow_refusal": _borrow_refusal_code,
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
	title.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(title, &"font_color", TEXT_ROLE)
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
	button.clip_text = true
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	Design.set_color_role(button, &"font_color", TEXT_ROLE)
	Design.set_color_role(button, &"font_focus_color", TEXT_ROLE)
	Design.set_color_role(button, &"font_hover_color", TEXT_ROLE)
	Design.set_color_role(button, &"font_disabled_color", "text_faint")
	_apply_row_chrome(button)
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


func _make_action_button(fallback: String, node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.text = fallback
	button.focus_mode = Control.FOCUS_NONE
	button.disabled = true
	button.visible = false
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	button.custom_minimum_size = Vector2(112.0, 28.0)
	button.add_theme_font_size_override("font_size", Design.TYPE_SMALL)
	_apply_button_chrome(button)
	button.accessibility_name = fallback
	button.accessibility_description = fallback
	return button


func _make_step_button(node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.focus_mode = Control.FOCUS_ALL
	button.custom_minimum_size = Vector2(30.0, 30.0)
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


func _apply_row_chrome(button: Button) -> void:
	Design.set_style_role(button, &"normal", func() -> StyleBox: return Design.row_style(Design.ROW_NORMAL))
	Design.set_style_role(button, &"hover", func() -> StyleBox: return Design.row_style(Design.ROW_HOVER))
	Design.set_style_role(button, &"pressed", func() -> StyleBox: return Design.row_style(Design.ROW_SELECTED))
	Design.set_style_role(button, &"disabled", func() -> StyleBox: return Design.row_style(Design.ROW_NORMAL))
	Design.set_style_role(button, &"focus", func() -> StyleBox: return Design.row_style(Design.ROW_FOCUS))


func _make_input_box() -> StyleBoxFlat:
	return Design.input()


func _make_input_focus_ring() -> StyleBoxFlat:
	return Design.input_focus()


func _wire_focus_ring() -> void:
	for index in MAX_ROWS:
		var button: Button = _row_widgets[index]["button"]
		button.focus_neighbor_top = button.get_path()
		button.focus_neighbor_bottom = button.get_path()
	if _borrow_button != null:
		_borrow_button.focus_neighbor_top = _borrow_button.get_path()
		_borrow_button.focus_neighbor_bottom = _borrow_button.get_path()
	if _borrow_confirm_button != null and _borrow_cancel_button != null:
		_borrow_confirm_button.focus_neighbor_left = _borrow_cancel_button.get_path()
		_borrow_confirm_button.focus_neighbor_right = _borrow_cancel_button.get_path()
		_borrow_cancel_button.focus_neighbor_left = _borrow_confirm_button.get_path()
		_borrow_cancel_button.focus_neighbor_right = _borrow_confirm_button.get_path()
	if _borrow_amount_edit != null and _borrow_amount_dec != null \
			and _borrow_amount_inc != null:
		var borrow_cancel_path := _borrow_cancel_button.get_path() \
			if _borrow_cancel_button != null else NodePath("")
		var borrow_dec_left: NodePath = _borrow_amount_dec.get_path()
		var borrow_dec_right: NodePath = _borrow_amount_edit.get_path()
		var borrow_edit_left: NodePath = _borrow_amount_dec.get_path()
		var borrow_edit_right: NodePath = _borrow_amount_inc.get_path()
		var borrow_inc_left: NodePath = _borrow_amount_edit.get_path()
		var borrow_inc_right: NodePath = _borrow_amount_inc.get_path()
		if is_layout_rtl():
			borrow_dec_left = _borrow_amount_edit.get_path()
			borrow_dec_right = _borrow_amount_dec.get_path()
			borrow_edit_left = _borrow_amount_inc.get_path()
			borrow_edit_right = _borrow_amount_dec.get_path()
			borrow_inc_left = _borrow_amount_inc.get_path()
			borrow_inc_right = _borrow_amount_edit.get_path()
		_borrow_amount_dec.focus_neighbor_left = borrow_dec_left
		_borrow_amount_dec.focus_neighbor_right = borrow_dec_right
		_borrow_amount_dec.focus_neighbor_top = borrow_cancel_path
		_borrow_amount_dec.focus_neighbor_bottom = borrow_cancel_path
		_borrow_amount_edit.focus_neighbor_left = borrow_edit_left
		_borrow_amount_edit.focus_neighbor_right = borrow_edit_right
		_borrow_amount_edit.focus_neighbor_top = borrow_cancel_path
		_borrow_amount_edit.focus_neighbor_bottom = borrow_cancel_path
		_borrow_amount_inc.focus_neighbor_left = borrow_inc_left
		_borrow_amount_inc.focus_neighbor_right = borrow_inc_right
		_borrow_amount_inc.focus_neighbor_top = borrow_cancel_path
		_borrow_amount_inc.focus_neighbor_bottom = borrow_cancel_path
		if _borrow_confirm_button != null and _borrow_cancel_button != null:
			_borrow_confirm_button.focus_neighbor_top = _borrow_amount_edit.get_path()
			_borrow_confirm_button.focus_neighbor_bottom = _borrow_amount_edit.get_path()
			_borrow_cancel_button.focus_neighbor_top = _borrow_amount_edit.get_path()
			_borrow_cancel_button.focus_neighbor_bottom = _borrow_amount_edit.get_path()
	if _confirm_button != null and _cancel_button != null:
		_confirm_button.focus_neighbor_left = _cancel_button.get_path()
		_confirm_button.focus_neighbor_right = _cancel_button.get_path()
		_cancel_button.focus_neighbor_left = _confirm_button.get_path()
		_cancel_button.focus_neighbor_right = _confirm_button.get_path()
	if _amount_edit != null and _amount_dec_button != null and _amount_inc_button != null:
		var cancel_path := _cancel_button.get_path() if _cancel_button != null else NodePath("")
		var dec_left: NodePath = _amount_dec_button.get_path()
		var dec_right: NodePath = _amount_edit.get_path()
		var edit_left: NodePath = _amount_dec_button.get_path()
		var edit_right: NodePath = _amount_inc_button.get_path()
		var inc_left: NodePath = _amount_edit.get_path()
		var inc_right: NodePath = _amount_inc_button.get_path()
		if is_layout_rtl():
			dec_left = _amount_edit.get_path()
			dec_right = _amount_dec_button.get_path()
			edit_left = _amount_inc_button.get_path()
			edit_right = _amount_dec_button.get_path()
			inc_left = _amount_inc_button.get_path()
			inc_right = _amount_edit.get_path()
		_amount_dec_button.focus_neighbor_left = dec_left
		_amount_dec_button.focus_neighbor_right = dec_right
		_amount_dec_button.focus_neighbor_top = cancel_path
		_amount_dec_button.focus_neighbor_bottom = cancel_path
		_amount_edit.focus_neighbor_left = edit_left
		_amount_edit.focus_neighbor_right = edit_right
		_amount_edit.focus_neighbor_top = cancel_path
		_amount_edit.focus_neighbor_bottom = cancel_path
		_amount_inc_button.focus_neighbor_left = inc_left
		_amount_inc_button.focus_neighbor_right = inc_right
		_amount_inc_button.focus_neighbor_top = cancel_path
		_amount_inc_button.focus_neighbor_bottom = cancel_path
		if _confirm_button != null and _cancel_button != null:
			_confirm_button.focus_neighbor_top = _amount_edit.get_path()
			_confirm_button.focus_neighbor_bottom = _amount_edit.get_path()
			_cancel_button.focus_neighbor_top = _amount_edit.get_path()
			_cancel_button.focus_neighbor_bottom = _amount_edit.get_path()
	_wire_action_neighbors()


## A control is a focus stop only while it is visible, enabled, and FOCUS_ALL.
## Ring links must skip anything else or arrows land on dead controls.
func _focus_stop(control: Control) -> bool:
	return control != null and is_instance_valid(control) and control.is_inside_tree() \
		and control.is_visible_in_tree() and control.focus_mode != Control.FOCUS_NONE \
		and not (control is BaseButton and (control as BaseButton).disabled)


func _wire_action_neighbors() -> void:
	if _copy_button == null or _export_button == null or not is_inside_tree():
		return
	if not _copy_button.is_inside_tree() or not _export_button.is_inside_tree():
		return
	_copy_button.focus_neighbor_left = _export_button.get_path()
	_copy_button.focus_neighbor_right = _export_button.get_path()
	_export_button.focus_neighbor_left = _copy_button.get_path()
	_export_button.focus_neighbor_right = _copy_button.get_path()
	var anchor: Control = null
	if _borrow_allowed() and _borrow_button != null \
			and _borrow_button.is_visible_in_tree():
		anchor = _borrow_button
	elif _loans.size() > 0:
		var visible_rows := mini(_loans.size(), MAX_ROWS)
		if visible_rows > 0:
			anchor = _row_widgets[visible_rows - 1]["button"]
	if anchor == null or not is_instance_valid(anchor) or not anchor.is_inside_tree():
		anchor = _copy_button
	var sort_control: Control = null
	if _sort_button != null and _sort_button.is_inside_tree():
		sort_control = _sort_button
	if sort_control != null:
		if not _focus_stop(anchor):
			anchor = sort_control
		if _copy_enabled() and _export_enabled():
			# Copy -> Export -> Sort -> Copy is one closed action ring.
			if is_layout_rtl():
				_copy_button.focus_neighbor_left = _export_button.get_path()
				_copy_button.focus_neighbor_right = sort_control.get_path()
				_export_button.focus_neighbor_left = sort_control.get_path()
				_export_button.focus_neighbor_right = _copy_button.get_path()
				_sort_button.focus_neighbor_left = _copy_button.get_path()
				_sort_button.focus_neighbor_right = _export_button.get_path()
			else:
				_copy_button.focus_neighbor_left = sort_control.get_path()
				_copy_button.focus_neighbor_right = _export_button.get_path()
				_export_button.focus_neighbor_left = _copy_button.get_path()
				_export_button.focus_neighbor_right = sort_control.get_path()
				_sort_button.focus_neighbor_left = _export_button.get_path()
				_sort_button.focus_neighbor_right = _copy_button.get_path()
			_sort_button.focus_neighbor_top = anchor.get_path()
			_sort_button.focus_neighbor_bottom = _copy_button.get_path()
			_copy_button.focus_neighbor_top = sort_control.get_path()
			_export_button.focus_neighbor_top = sort_control.get_path()
			_copy_button.focus_neighbor_bottom = sort_control.get_path()
			_export_button.focus_neighbor_bottom = sort_control.get_path()
		else:
			# The read-only actions are disabled: Sort owns its own edges so
			# arrows never land on a dead Copy/Export.
			_sort_button.focus_neighbor_left = sort_control.get_path()
			_sort_button.focus_neighbor_right = sort_control.get_path()
			_sort_button.focus_neighbor_top = anchor.get_path()
			_sort_button.focus_neighbor_bottom = sort_control.get_path()
			_copy_button.focus_neighbor_top = sort_control.get_path()
			_export_button.focus_neighbor_top = sort_control.get_path()
			_copy_button.focus_neighbor_bottom = sort_control.get_path()
			_export_button.focus_neighbor_bottom = sort_control.get_path()
	else:
		_copy_button.focus_neighbor_top = anchor.get_path()
		_export_button.focus_neighbor_top = anchor.get_path()
		_copy_button.focus_neighbor_bottom = anchor.get_path()
		_export_button.focus_neighbor_bottom = anchor.get_path()
	if _borrow_button != null and _borrow_button.is_inside_tree():
		if anchor == _borrow_button and _actions_enabled():
			_borrow_button.focus_neighbor_bottom = _copy_button.get_path()
		else:
			_borrow_button.focus_neighbor_bottom = _borrow_button.get_path()


func _safe_float(value, fallback: float) -> float:
	if value is float and is_finite(value):
		return float(value)
	if value is int:
		return float(value)
	return fallback


func _safe_int(value, fallback: int) -> int:
	if value is int:
		return value
	if value is float and is_finite(value):
		return int(value)
	return fallback


func _finite_or(value, fallback: float) -> float:
	return _safe_float(value, fallback)


func _nonnegative_or(value, fallback: float) -> float:
	var number := _finite_or(value, fallback)
	return number if number >= 0.0 else fallback


func _positive_or(value, fallback: float) -> float:
	var number := _finite_or(value, fallback)
	return number if number > 0.0 else fallback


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
