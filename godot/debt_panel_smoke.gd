extends Node3D

## Headless contract for the F1 Loans & debt section and early repayment
## bridge (docs/53, docs/57 §5.14, docs/101, docs/100 B-100).
##
## Boots the real world scene, opens a seed world with one placement and no
## debt, then drives:
##   rows     - active loan fields: original, remaining, daily interest/payment,
##              next payment, remaining days, total remaining, payoff day
##   repay    - confirmation calls `economy_repay_loan(seed, index, amount)`
##              once and announces through the existing toast/history/live
##   partial  - partial repayment reduces principal and keeps the loan active
##   input    - repay confirmation exposes a focusable numeric amount field
##              (default full remaining), +/- step controls, exact live quote,
##              local bounds validation, bridge refusal stays open/unchanged,
##              Cancel restores the default/focus, and a partial UI repayment
##              persists through save/load
##   payoff   - full payoff removes the loan and the next tick charges no
##              loan interest or principal
##   confirm  - inline confirmation names exact amount/treasury/principal and
##              focuses Cancel by default; Reduced motion reveals instantly
##   cancel   - Cancel, Esc, B, and pad B cancel without mutation and restore
##              focus to Repay; dashboard stays open
##   funds    - insufficient-funds refusal names the reason, changes nothing
##   empty    - a no-loan treasury shows the localized empty state
##   readonly - browsing/refresh saves no bytes and changes no checksum; the
##              save JSON has no projection fields
##   pad      - D-pad focus ring reaches section/confirm; A/Left/Right/B work
##   i18n     - EN/DE labels and numbers differ; pseudo a11y names <=120
##
## Prints two stable lines:
##   DEBT_PANEL status=ok checks=<n> rows=1 repay=1 partial=1 payoff=1 confirm=1 cancel=1 funds=1 empty=1 readonly=1 pad=1 i18n=1
##   LOAN_PARTIAL status=ok checks=<n> partial=1 default=1 refuse=1 persist=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const BUILDING_NAME := "Acceptance House"
const SPOT_STEP := 8.0
const SPOT_RINGS := 18
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const DEBT_KEYS := [
	"base.ui.debt.title",
	"base.ui.debt.summary",
	"base.ui.debt.empty",
	"base.ui.debt.unavailable",
	"base.ui.debt.loan.title",
	"base.ui.debt.loan.service",
	"base.ui.debt.loan.term",
	"base.ui.debt.loan.total",
	"base.ui.debt.repay",
	"base.ui.debt.confirm",
	"base.ui.debt.confirm_treasury",
	"base.ui.debt.confirm_principal",
	"base.ui.debt.amount_label",
	"base.ui.debt.confirm_button",
	"base.ui.debt.cancel_button",
	"base.ui.debt.reason.insufficient_funds",
	"base.ui.debt.reason.no_active_loan",
	"base.ui.debt.reason.invalid_amount",
	"base.ui.debt.reason.exceeds_balance",
	"base.ui.debt.reason.bankrupt",
	"base.ui.debt.reason.unknown",
	"base.ui.debt.done",
	"base.ui.debt.failed",
	"base.ui.debt.a11y.title",
	"base.ui.debt.a11y.description",
	"base.ui.debt.a11y.repay",
	"base.ui.debt.a11y.repay_desc",
	"base.ui.debt.a11y.confirm",
	"base.ui.debt.a11y.confirm_desc",
	"base.ui.debt.a11y.amount",
	"base.ui.debt.a11y.amount_desc",
	"base.ui.debt.a11y.amount_dec",
	"base.ui.debt.a11y.amount_dec_desc",
	"base.ui.debt.a11y.amount_inc",
	"base.ui.debt.a11y.amount_inc_desc",
	"base.ui.debt.a11y.cancel",
	"base.ui.debt.a11y.cancel_desc",
]

var _world
var _checks := 0
var _failures: PackedStringArray = []
var _blueprint_path := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.reset_notification_history()
	_blueprint_path = _ensure_blueprint()
	if _blueprint_path.is_empty():
		_report("blueprint")
		return
	var spot := _find_spot(FIXTURE_X, FIXTURE_Z)
	var placed: Dictionary = _world.core.world_place_blueprint(
		SEED, _blueprint_path, spot.x, spot.y, 0)
	if not _check(bool(placed.get("ok", false)), "place_fixture"):
		_report("place:%s" % str(placed.get("error_code", "?")))
		return
	if not _open_dashboard():
		_report("dashboard_open")
		return
	var panel = _world.loans_panel
	if panel == null:
		_report("panel")
		return
	var en := WorldI18n.new("en")

	# --- empty: open treasury, no loans -> localized empty state -----------
	var initial_state: Dictionary = _world.core.economy_state()
	if not _check(bool(initial_state.get("open", false)), "initial_treasury_open"):
		_report("initial_treasury")
		return
	var start_balance := float(initial_state.get("balance", 0.0))
	_check(panel.row_count() == 0, "empty_row_count")
	_check(panel.empty_visible(), "empty_visible")
	_check(panel.empty_text() == "No active loans.", "empty_copy")
	_check(panel.summary_text() == en.t("base.ui.debt.summary", {
		"debt": en.format_float(0.0, 2),
		"count": en.format_int(0),
	}), "empty_summary")
	_check(panel.title_text() == "Loans & debt", "panel_title")
	_check(panel.borrow_button_visible() and panel.borrow_button_enabled(),
		"empty_borrow_action")
	_check(panel.focus_first() and panel.focused_control_id() == "borrow",
		"empty_borrow_focus")

	# --- readonly: opening/refreshing never mutates stores or save bytes ----
	var empty_checksum := str(_world.core.world_placement_checksum())
	var empty_construction := str(_world.core.construction_sites().get("checksum", ""))
	var empty_economy := str(_world.core.economy_checksum())
	var empty_bytes := _write_save("debt_empty.json")
	_check(not empty_bytes.is_empty(), "empty_save_bytes")
	for _refresh in range(4):
		_world._update_dashboard()
	_check(str(_world.core.world_placement_checksum()) == empty_checksum, "readonly_world")
	_check(str(_world.core.construction_sites().get("checksum", "")) == empty_construction,
		"readonly_construction")
	_check(str(_world.core.economy_checksum()) == empty_economy, "readonly_economy")
	_check(_read_bytes("debt_empty.json") == empty_bytes, "readonly_save_bytes")

	# --- bridge refusals on an empty treasury do not write ------------------
	var no_loan: Dictionary = _world.core.economy_repay_loan(SEED, 0, 100.0)
	_check(not bool(no_loan.get("ok", true)), "bridge_no_loan_ok")
	_check(str(no_loan.get("error_code", "")) == "no_active_loan", "bridge_no_loan_code")
	var bad_amount: Dictionary = _world.core.economy_repay_loan(SEED, 0, 0.0)
	_check(str(bad_amount.get("error_code", "")) == "invalid_amount", "bridge_invalid_amount")
	_check(str(_world.core.economy_checksum()) == empty_economy, "bridge_refusal_readonly")

	# --- rows: borrow 50,000 and inspect all loan fields --------------------
	var borrowed: Dictionary = _world.core.economy_borrow(SEED, 50_000.0)
	if not _check(bool(borrowed.get("ok", false)), "borrow_ok"):
		_report("borrow")
		return
	_world._update_dashboard()
	_check(panel.row_count() == 1, "rows_count")
	_check(not panel.empty_visible(), "rows_empty_hidden")
	var row: Dictionary = panel.row_data(0)
	_check(int(row.get("index", -1)) == 0, "row_index")
	_check(_near(float(row.get("principal", 0.0)), 50_000.0), "row_principal")
	_check(_near(float(row.get("balance", 0.0)), 50_000.0), "row_balance")
	_check(_near(float(row.get("interest_per_day", 0.0)), 25.0), "row_interest")
	var payment := float(row.get("payment_per_day", 0.0))
	_check(_near(payment, 50_000.0 / 365.0), "row_payment")
	_check(_near(float(row.get("remaining_days", 0.0)), 365.0), "row_remaining_days")
	_check(_near(float(row.get("next_payment", 0.0)), 25.0 + payment), "row_next_payment")
	_check(_near(float(row.get("total_remaining", 0.0)), 50_000.0 + 4_575.0), "row_total_remaining")
	_check(int(row.get("payoff_day", -1)) == 365, "row_payoff_day")
	var row_text: String = panel.row_text(0)
	_check(row_text.contains("Loan 1"), "row_text_title")
	_check(row_text.contains(en.format_float(50_000.0, 2)), "row_text_principal")
	_check(row_text.contains(en.format_float(25.0, 2)), "row_text_interest")
	_check(row_text.contains(en.format_int(365)), "row_text_days")
	_check(panel.repay_button_text(0) == en.t("base.ui.debt.repay", {
		"amount": en.format_float(50_000.0, 2),
	}), "row_repay_button")
	_check(panel.focus_first() and panel.focused_control_id() == "repay_0", "row_focus")
	# Save shape: persisted Loan keeps only its four fields.
	var loan_bytes := _write_save("debt_loan.json")
	var loan_raw := FileAccess.get_file_as_string(_smoke_dir().path_join("debt_loan.json"))
	_check(loan_raw.contains("\"loans\""), "save_has_loans")
	_check(not loan_raw.contains("\"remaining_principal\""), "save_no_remaining_field")
	_check(not loan_raw.contains("\"projected_interest\""), "save_no_projection_field")
	_check(not loan_raw.contains("\"payoff_day\""), "save_no_payoff_field")

	# --- partial: bridge partial repayment keeps loan active ----------------
	var partial: Dictionary = _world.core.economy_repay_loan(SEED, 0, 20_000.0)
	_check(bool(partial.get("ok", false)), "partial_ok")
	_check(_near(float(partial.get("charged", 0.0)), 20_000.0), "partial_charged")
	_check(_near(float(partial.get("remaining_principal", 0.0)), 30_000.0), "partial_remaining")
	_check(int(partial.get("loan_count", -1)) == 1, "partial_loan_count")
	_check(not bool(partial.get("paid_off", true)), "partial_not_paid_off")
	_check(_near(float(partial.get("balance", 0.0)), start_balance + 30_000.0), "partial_balance")
	_world._update_dashboard()
	_check(panel.row_count() == 1, "partial_row_count")
	_check(_near(float(panel.row_data(0).get("balance", 0.0)), 30_000.0), "partial_panel_balance")
	_check(panel.row_text(0).contains(en.format_float(30_000.0, 2)), "partial_row_text")
	_check(panel.repay_button_text(0).contains(en.format_float(30_000.0, 2)),
		"partial_button_text")

	# --- confirm/cancel: inline cancel default and exact quoted values ------
	var before_confirm_balance := float(_world.core.economy_state().get("balance", 0.0))
	var before_confirm_checksum := str(_world.core.world_placement_checksum())
	var before_confirm_economy := str(_world.core.economy_checksum())
	var before_confirm_bytes := _write_save("debt_readonly.json")
	_check(panel.focus_first(), "confirm_focus_first")
	_check(panel.press_repay_at(0), "confirm_opens")
	_check(panel.confirm_open(), "confirm_visible")
	_check(panel.focused_control_id() == "cancel", "confirm_cancel_default")
	_check(panel.confirm_text() == en.t("base.ui.debt.confirm", {
		"index": en.format_int(1),
		"amount": en.format_float(30_000.0, 2),
	}), "confirm_copy")
	_check(panel.confirm_treasury_text() == en.t("base.ui.debt.confirm_treasury", {
		"before": en.format_float(before_confirm_balance, 2),
		"after": en.format_float(before_confirm_balance - 30_000.0, 2),
	}), "confirm_treasury_copy")
	_check(panel.confirm_principal_text() == en.t("base.ui.debt.confirm_principal", {
		"before": en.format_float(30_000.0, 2),
		"after": en.format_float(0.0, 2),
	}), "confirm_principal_copy")
	_check(panel.confirm_button_text() == "Confirm repayment", "confirm_button_copy")
	_check(panel.cancel_button_text() == "Cancel", "cancel_button_copy")
	_check(panel.cancel_repay(), "cancel_btn_closes")
	_check(not panel.confirm_open(), "cancel_btn_hidden")
	_check(panel.focused_control_id() == "repay_0", "cancel_btn_refocus")
	_check(_unchanged(before_confirm_checksum, before_confirm_economy,
		before_confirm_balance, before_confirm_bytes), "cancel_btn_readonly")

	# Keyboard Esc and B cancel only the confirmation, keep the dashboard.
	_check(panel.press_repay_at(0), "esc_confirm_opens")
	_world._unhandled_input(_key(KEY_ESCAPE))
	_check(not panel.confirm_open() and _world.dashboard_visible, "esc_cancel_keeps_dashboard")
	_check(panel.focused_control_id() == "repay_0", "esc_refocus")
	_check(panel.press_repay_at(0), "b_confirm_opens")
	_world._unhandled_input(_key(KEY_B))
	_check(not panel.confirm_open() and _world.dashboard_visible, "b_cancel_keeps_dashboard")
	_check(panel.focused_control_id() == "repay_0", "b_refocus")
	_check(_unchanged(before_confirm_checksum, before_confirm_economy,
		before_confirm_balance, before_confirm_bytes), "keyboard_cancel_readonly")

	# --- pad: D-pad reaches confirm, Left/Right switch, B cancels -----------
	_check(panel.focus_neighbors_ok(), "pad_neighbors")
	_check(_world._dispatch_gamepad("ui_accept"), "pad_accept_opens")
	_check(panel.confirm_open() and panel.focused_control_id() == "cancel", "pad_default_cancel")
	_check(_world._dispatch_gamepad("ui_right"), "pad_right")
	_check(panel.focused_control_id() == "confirm", "pad_confirm_focus")
	_check(_world._dispatch_gamepad("ui_left"), "pad_left")
	_check(panel.focused_control_id() == "cancel", "pad_cancel_focus")
	_check(_world._dispatch_gamepad("ui_cancel"), "pad_b_cancel")
	_check(not panel.confirm_open() and _world.dashboard_visible, "pad_b_keeps_dashboard")
	_check(panel.focused_control_id() == "repay_0", "pad_b_refocus")
	_check(_world._loan_repay_calls == 0, "pad_cancel_no_bridge_call")
	_check(_unchanged(before_confirm_checksum, before_confirm_economy,
		before_confirm_balance, before_confirm_bytes), "pad_cancel_readonly")

	# --- reduced motion and photo mode block/hide ---------------------------
	MenuSettings.apply_reduced_motion(true)
	_check(panel.press_repay_at(0), "reduced_confirm_opens")
	_check(panel.last_reveal_instant(), "reduced_confirm_instant")
	panel.cancel_confirm()
	MenuSettings.apply_reduced_motion(false)
	_world._toggle_dashboard()
	_world._toggle_dashboard()
	_check(panel.last_reveal_instant() == false, "normal_panel_reveal_animated")
	_check(panel.press_repay_at(0), "photo_confirm_opens")
	panel.cancel_confirm()
	_world.reset_notification_history()
	_world._toggle_photo_mode()
	_check(_world.photo_mode != null and _world.photo_mode.is_active(), "photo_active")
	_check(not _world.dashboard_panel.is_visible_in_tree(), "photo_hides_dashboard")
	_check(not panel.is_visible_in_tree(), "photo_hides_loans")
	var calls_before_photo: int = _world._loan_repay_calls
	_world._on_loan_repay_requested(0, 30_000.0)
	_check(_world._loan_repay_calls == calls_before_photo, "photo_blocks_repay")
	_check(_unchanged(before_confirm_checksum, before_confirm_economy,
			before_confirm_balance, before_confirm_bytes), "photo_readonly")
	_world._toggle_photo_mode()
	_check(not _world.photo_mode.is_active()
		and _world.dashboard_panel.is_visible_in_tree(), "photo_restores_dashboard")
	_world._update_dashboard()

	# --- input: partial amount field, bounds, quote, refusal, cancel --------
	var ui_state_before: Dictionary = _world.core.economy_state()
	var ui_balance_before := float(ui_state_before.get("balance", 0.0))
	_check(_near(float(panel.row_data(0).get("balance", 0.0)), 30_000.0),
		"ui_start_loan_balance")
	_check(panel.focus_first(), "ui_focus_first")
	_check(panel.press_repay_at(0), "ui_confirm_default_open")
	_check(_near(panel.confirm_amount(), 30_000.0), "ui_default_amount_full")
	_check(panel.amount_input_text() == en.format_float(30_000.0, 2),
		"ui_default_input_text")
	_check(panel.amount_label_text() == "Repay amount", "ui_amount_label")
	_check(panel.focused_control_id() == "cancel", "ui_default_cancel_focus")
	_check(not panel.confirm_error_visible() and panel.confirm_error_text() == "",
		"ui_default_no_error")
	var ui_edit: LineEdit = panel.amount_input_node()
	_check(ui_edit != null, "ui_input_node")
	_world._unhandled_input(_key(KEY_UP))
	_check(panel.focused_control_id() == "amount", "ui_keyboard_up_amount_focus")
	ui_edit.text = "12000"
	ui_edit.text_changed.emit(ui_edit.text)
	_check(_near(panel.confirm_amount(), 12_000.0), "ui_edit_partial_amount")
	_check(panel.confirm_text() == en.t("base.ui.debt.confirm", {
		"index": en.format_int(1),
		"amount": en.format_float(12_000.0, 2),
	}), "ui_edit_confirm_copy")
	_check(panel.confirm_treasury_text() == en.t("base.ui.debt.confirm_treasury", {
		"before": en.format_float(ui_balance_before, 2),
		"after": en.format_float(ui_balance_before - 12_000.0, 2),
	}), "ui_edit_treasury_copy")
	_check(panel.confirm_principal_text() == en.t("base.ui.debt.confirm_principal", {
		"before": en.format_float(30_000.0, 2),
		"after": en.format_float(18_000.0, 2),
	}), "ui_edit_principal_copy")
	_check(not panel.confirm_error_visible(), "ui_edit_valid_no_error")
	_check(_world._dispatch_gamepad("ui_left"), "ui_pad_left_dec_focus")
	_check(panel.focused_control_id() == "amount_dec", "ui_pad_dec_focused")
	_check(_world._dispatch_gamepad("ui_accept"), "ui_pad_step_down")
	_check(_near(panel.confirm_amount(), 11_000.0), "ui_step_down_value")
	_check(panel.amount_input_text() == en.format_float(11_000.0, 2),
		"ui_step_down_text")
	_check(_world._dispatch_gamepad("ui_right"), "ui_pad_right_amount_focus")
	_check(panel.focused_control_id() == "amount", "ui_pad_amount_focused")
	_check(_world._dispatch_gamepad("ui_right"), "ui_pad_right_inc_focus")
	_check(panel.focused_control_id() == "amount_inc", "ui_pad_inc_focused")
	_check(_world._dispatch_gamepad("ui_accept"), "ui_pad_step_up")
	_check(_near(panel.confirm_amount(), 12_000.0), "ui_step_up_value")
	_check(_world._dispatch_gamepad("ui_down"), "ui_pad_down_cancel_focus")
	_check(panel.focused_control_id() == "cancel", "ui_pad_cancel_refocus")

	# Local validation refuses without a bridge call, mutation, or closing.
	var ui_calls_local: int = _world._loan_repay_calls
	var ui_economy_local := str(_world.core.economy_checksum())
	var ui_world_local := str(_world.core.world_placement_checksum())
	var ui_balance_local := float(_world.core.economy_state().get("balance", 0.0))
	var ui_bytes_local := _write_save("debt_ui_local.json")
	_check(not ui_bytes_local.is_empty(), "ui_local_save_bytes")
	for bad_case in [
		["0", "invalid_amount", "Invalid repayment amount."],
		["-100", "invalid_amount", "Invalid repayment amount."],
		["NaN", "invalid_amount", "Invalid repayment amount."],
		["Inf", "invalid_amount", "Invalid repayment amount."],
		["abc", "invalid_amount", "Invalid repayment amount."],
		["30000.01", "exceeds_balance", "Amount exceeds remaining principal."],
	]:
		var bad_text := str(bad_case[0])
		var bad_code := str(bad_case[1])
		var bad_message := str(bad_case[2])
		ui_edit.text = bad_text
		ui_edit.text_changed.emit(ui_edit.text)
		_check(panel.confirm_open(), "ui_invalid_%s_open" % bad_code)
		_check(panel.amount_error_code() == bad_code, "ui_invalid_%s_code" % bad_text)
		_check(panel.confirm_error_text() == bad_message, "ui_invalid_%s_text" % bad_text)
		_check(panel.confirm_error_visible(), "ui_invalid_%s_visible" % bad_text)
	_check(_world._loan_repay_calls == ui_calls_local, "ui_invalid_no_bridge_call")
	_check(panel.focus_confirm(), "ui_invalid_focus_confirm")
	_check(_world._dispatch_gamepad("ui_accept"), "ui_invalid_confirm_press")
	_check(panel.confirm_open(), "ui_invalid_confirm_stays_open")
	_check(panel.confirm_error_code() == "exceeds_balance", "ui_invalid_confirm_code")
	_check(_world._loan_repay_calls == ui_calls_local, "ui_invalid_press_no_bridge")
	ui_edit.text = "abc"
	ui_edit.text_changed.emit(ui_edit.text)
	_check(panel.focus_confirm(), "ui_syntax_focus_confirm")
	_check(_world._dispatch_gamepad("ui_accept"), "ui_syntax_confirm_press")
	_check(panel.confirm_open() and panel.amount_error_code() == "invalid_amount",
		"ui_syntax_confirm_stays_open")
	_check(_world._loan_repay_calls == ui_calls_local, "ui_syntax_press_no_bridge")
	_check(_near(float(_world.core.economy_state().get("balance", 0.0)), ui_balance_local),
		"ui_invalid_balance_unchanged")
	_check(_near(float(_world.core.economy_state().get("debt", 0.0)), 30_000.0),
		"ui_invalid_debt_unchanged")
	_check(str(_world.core.economy_checksum()) == ui_economy_local,
		"ui_invalid_economy_unchanged")
	_check(str(_world.core.world_placement_checksum()) == ui_world_local,
		"ui_invalid_world_unchanged")
	_check(_read_bytes("debt_ui_local.json") == ui_bytes_local,
		"ui_invalid_save_unchanged")

	# Cancel discards the edited amount, keeps state, and restores focus.
	ui_edit.text = "12000"
	ui_edit.text_changed.emit(ui_edit.text)
	_world._unhandled_input(_key(KEY_ESCAPE))
	_check(not panel.confirm_open(), "ui_cancel_closes")
	_check(panel.focused_control_id() == "repay_0", "ui_cancel_refocus")
	_check(_world._loan_repay_calls == ui_calls_local, "ui_cancel_no_bridge")
	_check(_near(float(_world.core.economy_state().get("balance", 0.0)), ui_balance_local),
		"ui_cancel_balance_unchanged")
	_check(panel.press_repay_at(0), "ui_reopen_after_cancel")
	_check(_near(panel.confirm_amount(), 30_000.0), "ui_reopen_restores_full")
	_check(panel.amount_input_text() == en.format_float(30_000.0, 2),
		"ui_reopen_restores_text")
	_check(panel.focused_control_id() == "cancel", "ui_reopen_cancel_focus")

	# Successful partial repayment through the world/bridge.
	ui_edit.text = "12000"
	ui_edit.text_changed.emit(ui_edit.text)
	_check(_world._dispatch_gamepad("ui_right"), "ui_partial_focus_confirm")
	_check(panel.focused_control_id() == "confirm", "ui_partial_confirm_focused")
	var ui_calls_before_partial: int = _world._loan_repay_calls
	_check(_world._dispatch_gamepad("ui_accept"), "ui_partial_confirm_press")
	_check(not panel.confirm_open(), "ui_partial_confirm_closes")
	_check(_world._loan_repay_calls == ui_calls_before_partial + 1,
		"ui_partial_bridge_once")
	_check(panel.focused_control_id() == "repay_0", "ui_partial_refocus")
	var ui_partial_result: Dictionary = _world.last_loan_repay_result
	_check(bool(ui_partial_result.get("ok", false)), "ui_partial_ok")
	_check(_near(float(ui_partial_result.get("charged", 0.0)), 12_000.0),
		"ui_partial_charged")
	_check(_near(float(ui_partial_result.get("remaining_principal", -1.0)), 18_000.0),
		"ui_partial_remaining")
	_check(not bool(ui_partial_result.get("paid_off", true)), "ui_partial_not_paid_off")
	_check(int(ui_partial_result.get("loan_count", -1)) == 1, "ui_partial_loan_count")
	var ui_after_balance := ui_balance_before - 12_000.0
	_check(_near(float(ui_partial_result.get("balance", 0.0)), ui_after_balance),
		"ui_partial_treasury")
	_check(panel.row_count() == 1, "ui_partial_row_count")
	_check(_near(float(panel.row_data(0).get("balance", 0.0)), 18_000.0),
		"ui_partial_panel_balance")
	_check(panel.row_text(0).contains(en.format_float(18_000.0, 2)),
		"ui_partial_row_text")
	_check(panel.repay_button_text(0).contains(en.format_float(18_000.0, 2)),
		"ui_partial_button_text")
	_check(panel.summary_text() == en.t("base.ui.debt.summary", {
		"debt": en.format_float(18_000.0, 2),
		"count": en.format_int(1),
	}), "ui_partial_summary")
	_check(panel.refusal_code() == "" and panel.reason_text() == "", "ui_partial_refusal_cleared")
	var ui_done_text: String = _world.i18n.t("base.ui.debt.done", {
		"index": _world.i18n.format_int(1),
		"amount": _world.i18n.format_float(12_000.0, 2),
		"balance": _world.i18n.format_float(ui_after_balance, 2),
	})
	_check(_world.campaign_toast != null and _world.campaign_toast.visible
		and _world.campaign_toast.text == ui_done_text, "ui_partial_toast")
	_check(str(_world.toast_center.entries()[0].get("text", "")) == ui_done_text,
		"ui_partial_history")
	_world._tick_toast_a11y(0.0)
	_check(_world.campaign_toast_a11y != null
		and _world.campaign_toast_a11y.text == ui_done_text
		and _world.campaign_toast_a11y.accessibility_live != 0,
		"ui_partial_live_region")
	_world._tick_toast_a11y(3.0)

	# The partial repayment persists through the existing save/load shape.
	var partial_bytes := _write_save("debt_partial.json")
	_check(not partial_bytes.is_empty(), "ui_partial_save_bytes")
	var partial_raw := FileAccess.get_file_as_string(_smoke_dir().path_join("debt_partial.json"))
	_check(partial_raw.contains("\"loans\""), "ui_partial_save_loans")
	_check(not partial_raw.contains("\"remaining_principal\""), "ui_partial_save_no_projection")
	_check(not partial_raw.contains("\"payoff_day\""), "ui_partial_save_no_payoff")
	var partial_loaded: Dictionary = _world.core.world_load(
		_smoke_dir().path_join("debt_partial.json"), SEED)
	_check(bool(partial_loaded.get("ok", false)), "ui_partial_reload_ok")
	var partial_reloaded: Dictionary = _world.core.economy_state()
	_check(int(partial_reloaded.get("loan_count", -1)) == 1, "ui_partial_reload_loan_count")
	_check(_near(float(partial_reloaded.get("debt", 0.0)), 18_000.0),
		"ui_partial_reload_debt")
	_check(_near(float(partial_reloaded.get("balance", 0.0)), ui_after_balance),
		"ui_partial_reload_balance")
	_world.i18n.set_locale("en")
	_world._update_dashboard()
	_check(panel.row_count() == 1
		and _near(float(panel.row_data(0).get("balance", 0.0)), 18_000.0),
		"ui_partial_reload_panel")

	# --- payoff: pad confirm calls the bridge once and removes the loan -----
	_check(panel.focus_first(), "payoff_focus_first")
	_check(_world._dispatch_gamepad("ui_accept"), "payoff_confirm_open")
	_check(_world._dispatch_gamepad("ui_right"), "payoff_confirm_focus")
	_check(panel.focused_control_id() == "confirm", "payoff_confirm_focused")
	var calls_before_payoff: int = _world._loan_repay_calls
	_check(_world._dispatch_gamepad("ui_accept"), "payoff_confirm_press")
	_check(not panel.confirm_open(), "payoff_confirm_closes")
	_check(_world._loan_repay_calls == calls_before_payoff + 1, "payoff_bridge_once")
	var payoff_result: Dictionary = _world.last_loan_repay_result
	_check(bool(payoff_result.get("ok", false)), "payoff_ok")
	_check(_near(float(payoff_result.get("charged", 0.0)), 18_000.0), "payoff_charged")
	_check(_near(float(payoff_result.get("remaining_principal", -1.0)), 0.0), "payoff_remaining")
	_check(bool(payoff_result.get("paid_off", false)), "payoff_flag")
	_check(int(payoff_result.get("loan_count", -1)) == 0, "payoff_loan_count")
	_check(_near(float(payoff_result.get("balance", 0.0)), start_balance), "payoff_balance")
	_check(panel.row_count() == 0 and panel.empty_visible(), "payoff_panel_empty")
	var after_state: Dictionary = _world.core.economy_state()
	_check(_near(float(after_state.get("balance", 0.0)), start_balance), "payoff_state_balance")
	_check(_near(float(after_state.get("debt", 0.0)), 0.0), "payoff_debt_zero")
	_check(int(after_state.get("loan_count", -1)) == 0, "payoff_state_loans")
	var done_text: String = _world.i18n.t("base.ui.debt.done", {
		"index": _world.i18n.format_int(1),
		"amount": _world.i18n.format_float(18_000.0, 2),
		"balance": _world.i18n.format_float(start_balance, 2),
	})
	_check(_world.campaign_toast != null and _world.campaign_toast.visible
		and _world.campaign_toast.text == done_text, "payoff_toast")
	_world._tick_toast_a11y(0.0)
	_check(_world.campaign_toast_a11y != null
		and _world.campaign_toast_a11y.text == done_text
		and _world.campaign_toast_a11y.accessibility_live != 0, "payoff_live_region")
	var history: Array = _world.toast_center.entries()
	_check(not history.is_empty() and str(history[0].get("text", "")) == done_text,
		"payoff_history")
	var next_tick: Dictionary = _world.core.economy_tick(SEED, 86_400.0)
	_check(_near(float(next_tick.get("loan_interest", -1.0)), 0.0), "payoff_next_interest")
	_check(_near(float(next_tick.get("loan_principal", -1.0)), 0.0), "payoff_next_principal")
	_check(_near(float(_world.core.economy_state().get("balance", 0.0)), start_balance),
		"payoff_next_balance")
	_world._update_dashboard()

	# --- funds refusal and EN/DE/pseudo copy --------------------------------
	var borrowed_again: Dictionary = _world.core.economy_borrow(SEED, 50_000.0)
	_check(bool(borrowed_again.get("ok", false)), "funds_borrow_ok")
	if not _load_low_balance(1_000.0):
		_report("low_balance_load")
		return
	_world.i18n.set_locale("en")
	_world._update_dashboard()
	_check(panel.row_count() == 1, "funds_row_count")
	_check(_near(float(panel.row_data(0).get("balance", 0.0)), 50_000.0), "funds_row_balance")
	var funds_balance := float(_world.core.economy_state().get("balance", 0.0))
	var funds_economy := str(_world.core.economy_checksum())
	var funds_world := str(_world.core.world_placement_checksum())
	var funds_construction := str(_world.core.construction_sites().get("checksum", ""))
	var funds_bytes := _read_bytes("debt_low.json")
	_check(panel.focus_first(), "funds_focus")
	_check(_world._dispatch_gamepad("ui_accept"), "funds_confirm_open")
	_check(_world._dispatch_gamepad("ui_right"), "funds_confirm_focus")
	var calls_before_funds: int = _world._loan_repay_calls
	_check(_world._dispatch_gamepad("ui_accept"), "funds_confirm_press")
	_check(_world._loan_repay_calls == calls_before_funds + 1, "funds_bridge_once")
	var refused: Dictionary = _world.last_loan_repay_result
	_check(not bool(refused.get("ok", true)), "funds_refused")
	_check(str(refused.get("error_code", "")) == "insufficient_funds", "funds_code")
	_check(panel.reason_text() == "Not enough funds.", "funds_reason_panel")
	_check(panel.confirm_open(), "funds_confirm_stays_open")
	_check(panel.confirm_error_code() == "insufficient_funds", "funds_confirm_error_code")
	_check(panel.confirm_error_text() == "Not enough funds.", "funds_confirm_error_text")
	_check(panel.focused_control_id() == "confirm", "funds_confirm_focus_stays")
	_check(_world.campaign_toast.text == "Repayment failed: Not enough funds.", "funds_toast")
	_check(str(_world.toast_center.entries()[0].get("text", ""))
		== "Repayment failed: Not enough funds.", "funds_history")
	_check(_near(float(_world.core.economy_state().get("balance", 0.0)), funds_balance),
		"funds_balance_unchanged")
	_check(_near(float(_world.core.economy_state().get("debt", 0.0)), 50_000.0),
		"funds_debt_unchanged")
	_check(int(_world.core.economy_state().get("loan_count", -1)) == 1, "funds_loan_unchanged")
	_check(str(_world.core.economy_checksum()) == funds_economy, "funds_economy_checksum")
	_check(str(_world.core.world_placement_checksum()) == funds_world, "funds_world_checksum")
	_check(str(_world.core.construction_sites().get("checksum", "")) == funds_construction,
		"funds_construction_checksum")
	_check(_read_bytes("debt_low.json") == funds_bytes, "funds_save_bytes")
	_check(_world._dispatch_gamepad("ui_cancel"), "funds_cancel_refused_holds")
	_check(not panel.confirm_open(), "funds_cancel_closes")
	_check(panel.focused_control_id() == "repay_0", "funds_cancel_refocus")
	_check(panel.reason_text() == "Not enough funds.", "funds_cancel_keeps_reason")
	_check(_world._loan_repay_calls == calls_before_funds + 1, "funds_cancel_no_bridge")
	_check(_near(float(_world.core.economy_state().get("balance", 0.0)), funds_balance),
		"funds_cancel_balance_unchanged")
	_check(_read_bytes("debt_low.json") == funds_bytes, "funds_cancel_save_unchanged")

	var i18n_ok := _check_i18n(panel, en)
	_report("", i18n_ok, true)


func _check_i18n(panel, en: WorldI18n) -> bool:
	var ok := true
	var de := WorldI18n.new("de")
	var en_title: String = panel.title_text()
	var en_row: String = panel.row_text(0)
	var en_reason: String = panel.reason_text()
	ok = _check(en_title == "Loans & debt" and not en_title.contains("!base.ui."),
		"i18n_en_title") and ok
	ok = _check(en_reason == "Not enough funds.", "i18n_en_reason") and ok
	ok = _check(panel.press_repay_at(0), "i18n_en_confirm_opens") and ok
	var en_confirm: String = panel.confirm_text()
	var en_amount_label: String = panel.amount_label_text()
	var en_amount_text: String = panel.amount_input_text()
	ok = _check(en_confirm == en.t("base.ui.debt.confirm", {
		"index": en.format_int(1),
		"amount": en.format_float(50_000.0, 2),
	}), "i18n_en_confirm") and ok
	ok = _check(en_amount_label == "Repay amount", "i18n_en_amount_label") and ok
	ok = _check(en_amount_text == en.format_float(50_000.0, 2),
		"i18n_en_amount_input") and ok
	panel.cancel_confirm()
	# German labels and localized number format on the same loan state.
	_world.i18n.set_locale("de")
	_world._update_dashboard()
	ok = _check(panel.title_text() == "Kredite & Schulden", "i18n_de_title") and ok
	ok = _check(panel.title_text() != en_title, "i18n_de_title_differs") and ok
	ok = _check(panel.row_text(0) != en_row, "i18n_de_row_differs") and ok
	ok = _check(panel.row_text(0).contains(de.format_float(50_000.0, 2)), "i18n_de_number") and ok
	ok = _check(panel.row_text(0).contains(de.format_int(365)), "i18n_de_days") and ok
	ok = _check(panel.reason_text() == "Nicht genug Geld.", "i18n_de_reason") and ok
	ok = _check(panel.reason_text() != en_reason, "i18n_de_reason_differs") and ok
	ok = _check(panel.press_repay_at(0), "i18n_de_confirm_opens") and ok
	ok = _check(panel.confirm_text() != en_confirm
		and panel.confirm_text().contains(de.format_float(50_000.0, 2)), "i18n_de_confirm") and ok
	ok = _check(panel.amount_label_text() == "Tilgungsbetrag"
		and panel.amount_label_text() != en_amount_label, "i18n_de_amount_label") and ok
	ok = _check(panel.amount_input_text() == de.format_float(50_000.0, 2)
		and panel.amount_input_text() != en_amount_text, "i18n_de_amount_input") and ok
	var de_edit: LineEdit = panel.amount_input_node()
	de_edit.text = "12000,50"
	de_edit.text_changed.emit(de_edit.text)
	ok = _check(_near(panel.confirm_amount(), 12_000.5), "i18n_de_partial_parse") and ok
	ok = _check(panel.confirm_text().contains(de.format_float(12_000.5, 2)),
		"i18n_de_partial_quote") and ok
	ok = _check(panel.confirm_error_text() == "", "i18n_de_partial_valid") and ok
	de_edit.text = "50000,01"
	de_edit.text_changed.emit(de_edit.text)
	ok = _check(panel.amount_error_code() == "exceeds_balance", "i18n_de_exceeds_code") and ok
	ok = _check(panel.confirm_error_text() == "Betrag übersteigt die Restschuld.",
		"i18n_de_exceeds_text") and ok
	ok = _check(panel.confirm_button_text() == "Tilgung bestätigen", "i18n_de_confirm_button") and ok
	ok = _check(panel.cancel_button_text() == "Abbrechen", "i18n_de_cancel_button") and ok
	panel.cancel_confirm()

	# Pseudo locale: every template fits 120 characters and every runtime
	# a11y name/description on the active loan and confirmation is bounded.
	var pseudo_table: Dictionary = {}
	for key in DEBT_KEYS:
		var raw_en: String = str(en.raw(key, "en"))
		var raw_de: String = str(de.raw(key, "de"))
		ok = _check(not raw_en.is_empty() and not raw_de.is_empty(), "i18n_key_%s" % key) and ok
		ok = _check(raw_de != raw_en, "i18n_de_differs_%s" % key) and ok
		var pseudo := _pseudo_text(raw_en)
		ok = _check(pseudo.length() <= A11Y_NAME_LIMIT, "i18n_pseudo_len_%s" % key) and ok
		pseudo_table[key] = pseudo
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table(pseudo_table)
	panel.configure(_world.i18n)
	_world._update_dashboard()
	ok = _check(panel.press_repay_at(0), "pseudo_confirm_opens") and ok
	var pseudo_edit: LineEdit = panel.amount_input_node()
	ok = _check(pseudo_edit != null, "pseudo_amount_node") and ok
	pseudo_edit.text = "bad"
	pseudo_edit.text_changed.emit(pseudo_edit.text)
	ok = _check(panel.confirm_error_visible(), "pseudo_error_visible") and ok
	var snapshot: Dictionary = panel.accessibility_snapshot()
	for part in ["title", "summary", "empty", "confirm"]:
		if part == "confirm":
			var confirm_entry: Dictionary = snapshot.get("confirm", {})
			for sub in [
				"label", "treasury", "principal", "amount_label", "amount",
				"amount_dec", "amount_inc", "confirm_button", "cancel_button",
			]:
				var entry: Dictionary = confirm_entry.get(sub, {})
				ok = _check(_bounded_name(entry, true), "pseudo_confirm_%s_name" % sub) and ok
				if entry.has("description"):
					ok = _check(_bounded_desc(entry), "pseudo_confirm_%s_desc" % sub) and ok
			var error_entry: Dictionary = confirm_entry.get("error", {})
			if bool(error_entry.get("visible", false)):
				ok = _check(_bounded_name(error_entry, true),
					"pseudo_confirm_error_name") and ok
				ok = _check(_bounded_desc(error_entry),
					"pseudo_confirm_error_desc") and ok
			continue
		ok = _check(_bounded_entry(snapshot.get(part, {})), "pseudo_%s_bound" % part) and ok
	var rows: Array = snapshot.get("rows", [])
	ok = _check(rows.size() == 1, "pseudo_rows_count") and ok
	if rows.size() == 1:
		for part in ["title", "detail1", "detail2", "detail3", "button"]:
			ok = _check(_bounded_entry((rows[0] as Dictionary).get(part, {})),
				"pseudo_row_%s_bound" % part) and ok
	panel.cancel_confirm()
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	_world._update_dashboard()
	return ok

func _bounded_entry(entry: Dictionary) -> bool:
	var name := str(entry.get("name", ""))
	var description := str(entry.get("description", ""))
	if name.is_empty() or name.contains("!base.ui."):
		return false
	if name.length() > A11Y_NAME_LIMIT:
		return false
	if description.length() > A11Y_DESC_LIMIT:
		return false
	return true


func _bounded_name(entry: Dictionary, require_name: bool) -> bool:
	var name := str(entry.get("name", ""))
	if require_name and (name.is_empty() or name.contains("!base.ui.")):
		return false
	return name.length() <= A11Y_NAME_LIMIT


func _bounded_desc(entry: Dictionary) -> bool:
	return str(entry.get("description", "")).length() <= A11Y_DESC_LIMIT


func _pseudo_text(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var body := ""
	var cursor := 0
	for match in re.search_all(text):
		body += _accent(text.substr(cursor, match.get_start() - cursor))
		body += match.get_string()
		cursor = match.get_end()
	body += _accent(text.substr(cursor))
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _accent(text: String) -> String:
	var accents := {
		"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
		"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
	}
	var out := ""
	for index in text.length():
		var ch := text.substr(index, 1)
		out += str(accents.get(ch, ch))
	return out


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _near(a: float, b: float, tolerance := 0.01) -> bool:
	return absf(a - b) <= tolerance


func _key(code: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	return event


func _open_dashboard() -> bool:
	if not _world.dashboard_visible:
		_world._toggle_dashboard()
	else:
		_world._update_dashboard()
	return _world.dashboard_visible


func _smoke_dir() -> String:
	var root := OS.get_user_data_dir().path_join("debt_panel_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	return root


func _write_save(name: String) -> PackedByteArray:
	var path := _smoke_dir().path_join(name)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	var saved: Dictionary = _world.core.world_save(path)
	if not bool(saved.get("ok", false)):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(path)


func _read_bytes(name: String) -> PackedByteArray:
	var path := _smoke_dir().path_join(name)
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(path)


func _unchanged(checksum: String, economy: String, balance: float,
		save_bytes: PackedByteArray) -> bool:
	var ok := str(_world.core.world_placement_checksum()) == checksum
	ok = ok and str(_world.core.economy_checksum()) == economy
	ok = ok and _near(float(_world.core.economy_state().get("balance", 0.0)), balance)
	ok = ok and _read_bytes("debt_readonly.json") == save_bytes
	return ok


func _load_low_balance(balance: float) -> bool:
	var path := _smoke_dir().path_join("debt_low.json")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	var saved: Dictionary = _world.core.world_save(path)
	if not bool(saved.get("ok", false)):
		return false
	var raw := FileAccess.get_file_as_string(path)
	var economy_at := raw.find("\"economy\"")
	var balance_at := raw.find("\"balance\"", economy_at)
	if economy_at < 0 or balance_at < 0:
		return false
	var colon := raw.find(":", balance_at)
	var comma := raw.find(",", colon)
	if colon < 0 or comma < 0:
		return false
	raw = raw.substr(0, colon + 1) + " %.2f" % balance + raw.substr(comma)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(raw)
	file.close()
	var loaded: Dictionary = _world.core.world_load(path, SEED)
	return bool(loaded.get("ok", false))


func _ensure_blueprint() -> String:
	var path := _smoke_dir().path_join("acceptance_house.tsbp")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	if not _world.core.create_editor_volume(0, 0, 0):
		return ""
	if not _world.core.editor_build_acceptance_house():
		return ""
	var saved: Dictionary = _world.core.editor_save_blueprint(
		path, "local:acceptance_house", BUILDING_NAME
	)
	return path if bool(saved.get("ok", false)) else ""


func _find_spot(x: float, z: float) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var spot := Vector2(x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP)
				var result: Dictionary = _world.core.world_validate_placement(
					SEED, _blueprint_path, spot.x, spot.y, 0
				)
				if bool(result.get("ok", false)):
					return spot
	return Vector2(x, z)


func _report(reason: String, i18n_ok := true, pad_ok := true) -> void:
	if reason == "" and _failures.is_empty():
		print(
			"DEBT_PANEL status=ok checks=%d rows=1 repay=1 partial=1 payoff=1 confirm=1 cancel=1 funds=1 empty=1 readonly=1 pad=1 i18n=1"
			% _checks
		)
		print(
			"LOAN_PARTIAL status=ok checks=%d partial=1 default=1 refuse=1 persist=1 pad=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	var detail := reason if reason != "" else ",".join(_failures)
	print("DEBT_PANEL status=failed checks=%d reason=%s" % [_checks, detail])
	get_tree().quit(1)
