extends Node3D

## Headless contract for the F1 Loans & debt custom Borrow flow
## (docs/53 §5, docs/57 §5.14, docs/101, docs/100 B-116/B-149).
##
## Boots the real world scene, opens a seed world with one placement and no
## debt, then drives:
##   borrow  - focusable Borrow action when allowed; explicit disabled reason
##             (max loans, max debt, bankrupt) and dashboard index truth
##   amount  - default amount, numeric LineEdit, +/- step clamps, deterministic
##             local validation (zero/negative/NaN/Inf/malformed/overflow/limits)
##   quote   - live financing terms from additive economy_state fields using
##             the same authoritative defaults as economy_borrow
##   cancel  - Cancel, Esc, B, pad B cancel with no mutation and restore focus
##   confirm - confirm calls economy_borrow once, updates treasury/loans/checksums,
##             closes the form, announces toast/history/live region
##   refuse  - bridge refusals keep the form open or restore consistent focus
##             with localized reason + authoritative code and no state change
##   focus   - Cancel-first open, keyboard/pad form ring, safe return focus
##   pad     - D-pad/accept/cancel drive the form and dashboard chain
##   i18n    - EN/DE labels/numbers differ; pseudo a11y names bounded
##   readonly- opening/refresh/cancel/validation/photo change no store or save
##
## Prints:
##   LOAN_BORROW status=ok checks=<n> borrow=1 amount=1 quote=1 cancel=1 confirm=1 refuse=1 focus=1 pad=1 i18n=1 readonly=1
##   LOAN_BORROW_SMOKE status=ok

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
const BORROW_KEYS := [
	"base.ui.debt.borrow",
	"base.ui.debt.borrow.disabled",
	"base.ui.debt.borrow.confirm",
	"base.ui.debt.borrow.rate",
	"base.ui.debt.borrow.payment",
	"base.ui.debt.borrow.total",
	"base.ui.debt.borrow.limit",
	"base.ui.debt.borrow.treasury",
	"base.ui.debt.borrow.amount_label",
	"base.ui.debt.borrow.confirm_button",
	"base.ui.debt.borrow.cancel_button",
	"base.ui.debt.borrow.error_code",
	"base.ui.debt.borrow.reason.invalid_amount",
	"base.ui.debt.borrow.reason.exceeds_max_loan",
	"base.ui.debt.borrow.reason.exceeds_debt_limit",
	"base.ui.debt.borrow.reason.bankrupt",
	"base.ui.debt.borrow.reason.too_many_loans",
	"base.ui.debt.borrow.reason.max_debt",
	"base.ui.debt.borrow.reason.loan_rejected",
	"base.ui.debt.borrow.reason.treasury_unavailable",
	"base.ui.debt.borrow.reason.borrow_unavailable",
	"base.ui.debt.borrow.reason.unknown",
	"base.ui.debt.borrow.done",
	"base.ui.debt.borrow.failed",
	"base.ui.debt.a11y.borrow",
	"base.ui.debt.a11y.borrow_desc",
	"base.ui.debt.a11y.borrow_disabled",
	"base.ui.debt.borrow.status_desc",
	"base.ui.debt.a11y.borrow_label",
	"base.ui.debt.a11y.borrow_amount",
	"base.ui.debt.a11y.borrow_amount_desc",
	"base.ui.debt.a11y.borrow_dec",
	"base.ui.debt.a11y.borrow_dec_desc",
	"base.ui.debt.a11y.borrow_inc",
	"base.ui.debt.a11y.borrow_inc_desc",
	"base.ui.debt.a11y.borrow_confirm",
	"base.ui.debt.a11y.borrow_confirm_desc",
	"base.ui.debt.a11y.borrow_cancel",
	"base.ui.debt.a11y.borrow_cancel_desc",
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
	var de := WorldI18n.new("de")

	# --- bridge read-only terms --------------------------------------------
	var initial_state: Dictionary = _world.core.economy_state()
	_check(bool(initial_state.get("open", false)), "initial_treasury_open")
	_check(bool(initial_state.get("can_borrow", false)), "initial_can_borrow")
	_check(_near(float(initial_state.get("loan_rate_per_day", -1.0)), 0.0005),
		"bridge_rate_default")
	_check(_near(float(initial_state.get("loan_term_days", -1.0)), 365.0),
		"bridge_term_default")
	_check(_near(float(initial_state.get("max_loan", -1.0)), 250_000.0),
		"bridge_max_loan")
	_check(_near(float(initial_state.get("max_total_debt", -1.0)), 500_000.0),
		"bridge_max_total_debt")
	_check(int(initial_state.get("max_loans", -1)) == 8, "bridge_max_loans")
	_check(int(initial_state.get("loan_count", -1)) == 0, "initial_loan_count")
	_check(_near(float(initial_state.get("debt", -1.0)), 0.0), "initial_debt")
	var start_balance := float(initial_state.get("balance", 0.0))
	var base_world_checksum := str(_world.core.world_placement_checksum())
	var base_construction := str(_world.core.construction_sites().get("checksum", ""))
	var base_economy := str(_world.core.economy_checksum())
	var base_bytes := _write_save("loan_borrow_base.json")
	_check(not base_bytes.is_empty(), "base_save_bytes")
	_check(panel.row_count() == 0, "initial_row_count")
	_check(panel.empty_visible(), "initial_empty_visible")

	# --- borrow allowed, focus, dashboard index, readonly refresh ----------
	_check(panel.borrow_button_visible(), "borrow_button_visible")
	_check(panel.borrow_button_enabled(), "borrow_button_enabled")
	_check(panel.borrow_button_text() == "Borrow", "borrow_button_text")
	_check(panel.borrow_disabled_reason_code() == "", "borrow_no_disabled_code")
	_check(panel.borrow_disabled_text() == "", "borrow_no_disabled_text")
	_check(panel.can_focus_section(), "borrow_section_can_focus")
	_check(panel.focus_first() and panel.focused_control_id() == "borrow",
		"empty_focus_reaches_borrow")
	_check(_world._jump_to_dashboard_section("loans")
		and panel.focused_control_id() == "borrow", "index_jump_loans_borrow")
	var loans_entry := _dashboard_entry("loans")
	_check(bool(loans_entry.get("enabled", false))
		and str(loans_entry.get("reason", "")) == "", "index_loans_enabled")
	for _refresh in range(4):
		_world._update_dashboard()
	_check(str(_world.core.world_placement_checksum()) == base_world_checksum,
		"refresh_world_readonly")
	_check(str(_world.core.construction_sites().get("checksum", "")) == base_construction,
		"refresh_construction_readonly")
	_check(str(_world.core.economy_checksum()) == base_economy,
		"refresh_economy_readonly")
	_check(_read_bytes("loan_borrow_base.json") == base_bytes, "refresh_save_readonly")

	# --- normal reveal is animated; reduced motion opens instantly ---------
	MenuSettings.apply_reduced_motion(false)
	_check(panel.press_borrow(), "normal_form_open")
	_check(panel.last_reveal_instant() == false, "normal_form_animated")
	_check(panel.cancel_borrow(), "normal_form_cancel")
	MenuSettings.apply_reduced_motion(true)
	_check(panel.press_borrow(), "reduced_form_open")
	_check(panel.last_reveal_instant(), "reduced_form_instant")
	_check(panel.focused_control_id() == "borrow_cancel",
		"reduced_form_cancel_default")
	_check(panel.cancel_borrow(), "reduced_form_cancel")
	MenuSettings.apply_reduced_motion(false)

	# --- quote, terms, limits, default focus -------------------------------
	_check(panel.focus_neighbors_ok(), "focus_neighbors_wired")
	_check(panel.press_borrow(), "form_open")
	_check(panel.borrow_open(), "form_visible")
	_check(panel.focused_control_id() == "borrow_cancel", "form_cancel_default")
	_check(_near(panel.borrow_amount(), 50_000.0), "form_default_amount")
	_check(panel.borrow_input_text() == en.format_float(50_000.0, 2),
		"form_default_input_text")
	_check(panel.borrow_amount_label_text() == "Loan amount", "form_amount_label")
	_check(not panel.borrow_error_visible() and panel.borrow_error_text() == "",
		"form_default_no_error")
	_check(panel.borrow_confirm_button_text() == "Confirm borrow",
		"form_confirm_button")
	_check(panel.borrow_cancel_button_text() == "Cancel", "form_cancel_button")
	var terms: Dictionary = panel.borrow_terms()
	_check(bool(terms.get("can_borrow", false)), "terms_can_borrow")
	_check(_near(float(terms.get("rate_per_day", 0.0)), 0.0005), "terms_rate")
	_check(_near(float(terms.get("term_days", 0.0)), 365.0), "terms_term")
	_check(_near(float(terms.get("max_loan", 0.0)), 250_000.0), "terms_max_loan")
	_check(_near(float(terms.get("max_total_debt", 0.0)), 500_000.0),
		"terms_max_total_debt")
	_check(int(terms.get("max_loans", 0)) == 8, "terms_max_loans")
	_check(_near(float(terms.get("capacity", 0.0)), 250_000.0), "terms_capacity")
	_check_quote(panel, en, 50_000.0, start_balance, 0.0005, 365.0, 250_000.0,
		250_000.0, "quote_default")
	# Keep the panel focused after the quote checks.

	# --- input, step, validation -------------------------------------------
	_world._unhandled_input(_key(KEY_UP))
	_check(panel.focused_control_id() == "borrow_amount",
		"keyboard_up_reaches_amount")
	var edit: LineEdit = panel.borrow_input_node()
	_check(edit != null, "input_node")
	edit.text = "12000"
	edit.text_changed.emit(edit.text)
	_check(_near(panel.borrow_amount(), 12_000.0), "input_amount_updates")
	_check_quote(panel, en, 12_000.0, start_balance, 0.0005, 365.0, 250_000.0,
		250_000.0, "quote_edited")
	_check(not panel.borrow_error_visible(), "input_valid_no_error")
	edit.text = "12,000.50"
	edit.text_changed.emit(edit.text)
	_check(_near(panel.borrow_amount(), 12_000.5), "input_grouped_decimal")
	edit.text = "12000"
	edit.text_changed.emit(edit.text)
	_check(_world._dispatch_gamepad("ui_left"), "pad_left_dec")
	_check(panel.focused_control_id() == "borrow_amount_dec", "pad_dec_focus")
	_check(_world._dispatch_gamepad("ui_accept"), "pad_step_down")
	_check(_near(panel.borrow_amount(), 11_000.0), "step_down_value")
	_check(panel.borrow_input_text() == en.format_float(11_000.0, 2),
		"step_down_text")
	_check(_world._dispatch_gamepad("ui_right"), "pad_right_amount")
	_check(panel.focused_control_id() == "borrow_amount", "pad_amount_focus")
	_check(_world._dispatch_gamepad("ui_right"), "pad_right_inc")
	_check(panel.focused_control_id() == "borrow_amount_inc", "pad_inc_focus")
	_check(_world._dispatch_gamepad("ui_accept"), "pad_step_up")
	_check(_near(panel.borrow_amount(), 12_000.0), "step_up_value")
	_check(_world._dispatch_gamepad("ui_down"), "pad_down_cancel")
	_check(panel.focused_control_id() == "borrow_cancel", "pad_cancel_focus")
	edit.text = "249999"
	edit.text_changed.emit(edit.text)
	_check(panel.step_borrow_amount_up(), "step_to_capacity")
	_check(_near(panel.borrow_amount(), 250_000.0), "step_clamps_max")
	edit.text = "500"
	edit.text_changed.emit(edit.text)
	_check(panel.step_borrow_amount_down(), "step_to_minimum")
	_check(_near(panel.borrow_amount(), 1_000.0), "step_clamps_min")

	var calls_local: int = _world._loan_borrow_calls
	var bytes_local := _read_bytes("loan_borrow_base.json")
	for bad_case in [
		["0", "invalid_amount"],
		["-100", "invalid_amount"],
		["NaN", "invalid_amount"],
		["Inf", "invalid_amount"],
		["abc", "invalid_amount"],
		["", "invalid_amount"],
		["0.001", "invalid_amount"],
		["250000.01", "exceeds_max_loan"],
		["250001", "exceeds_max_loan"],
		["999999999999999999", "exceeds_max_loan"],
	]:
		var bad_text := str(bad_case[0])
		var bad_code := str(bad_case[1])
		edit.text = bad_text
		edit.text_changed.emit(edit.text)
		_check(panel.borrow_open(), "invalid_%s_open" % bad_code)
		_check(panel.borrow_error_code() == bad_code,
			"invalid_%s_code" % bad_text)
		_check(panel.borrow_error_text() == en.t(
			"base.ui.debt.borrow.reason.%s" % bad_code,
			str(en.raw("base.ui.debt.borrow.reason.%s" % bad_code, "en"))),
			"invalid_%s_text" % bad_text)
		_check(panel.borrow_error_visible(), "invalid_%s_visible" % bad_text)
	_check(_world._loan_borrow_calls == calls_local, "invalid_no_bridge_call")
	_check(panel.focus_borrow_confirm(), "invalid_focus_confirm")
	_check(_world._dispatch_gamepad("ui_accept"), "invalid_confirm_press")
	_check(panel.borrow_open() and panel.borrow_error_code() == "exceeds_max_loan",
		"invalid_confirm_stays_open")
	_check(_world._loan_borrow_calls == calls_local, "invalid_press_no_bridge")
	_check(_unchanged(base_world_checksum, base_construction, base_economy,
		start_balance, bytes_local), "invalid_readonly")

	# --- cancel paths: button, Esc, B, pad B; no mutation/focus restore ----
	edit.text = "12000"
	edit.text_changed.emit(edit.text)
	_check(panel.cancel_borrow(), "cancel_button_closes")
	_check(not panel.borrow_open(), "cancel_button_hidden")
	_check(panel.focused_control_id() == "borrow", "cancel_button_refocus")
	_check(_world._loan_borrow_calls == calls_local, "cancel_button_no_bridge")
	_check(_unchanged(base_world_checksum, base_construction, base_economy,
		start_balance, bytes_local), "cancel_button_readonly")

	_check(panel.press_borrow(), "esc_form_open")
	edit.text = "13000"
	edit.text_changed.emit(edit.text)
	_world._unhandled_input(_key(KEY_ESCAPE))
	_check(not panel.borrow_open() and _world.dashboard_visible,
		"esc_cancel_keeps_dashboard")
	_check(panel.focused_control_id() == "borrow", "esc_refocus")
	_check(_world._loan_borrow_calls == calls_local, "esc_no_bridge")
	_check(_unchanged(base_world_checksum, base_construction, base_economy,
		start_balance, bytes_local), "esc_readonly")

	_check(panel.press_borrow(), "b_form_open")
	edit.text = "14000"
	edit.text_changed.emit(edit.text)
	_world._unhandled_input(_key(KEY_B))
	_check(not panel.borrow_open() and _world.dashboard_visible,
		"b_cancel_keeps_dashboard")
	_check(panel.focused_control_id() == "borrow", "b_refocus")
	_check(_world._loan_borrow_calls == calls_local, "b_no_bridge")
	_check(_unchanged(base_world_checksum, base_construction, base_economy,
		start_balance, bytes_local), "b_readonly")

	_check(panel.press_borrow(), "pad_b_form_open")
	edit.text = "15000"
	edit.text_changed.emit(edit.text)
	_check(_world._dispatch_gamepad("ui_cancel"), "pad_b_cancel")
	_check(not panel.borrow_open() and _world.dashboard_visible,
		"pad_b_keeps_dashboard")
	_check(panel.focused_control_id() == "borrow", "pad_b_refocus")
	_check(_world._loan_borrow_calls == calls_local, "pad_b_no_bridge")
	_check(_unchanged(base_world_checksum, base_construction, base_economy,
		start_balance, bytes_local), "pad_b_readonly")

	_check(panel.press_borrow(), "reopen_after_cancel")
	_check(_near(panel.borrow_amount(), 50_000.0), "reopen_default_amount")
	_check(panel.borrow_input_text() == en.format_float(50_000.0, 2),
		"reopen_default_text")
	_check(panel.focused_control_id() == "borrow_cancel", "reopen_cancel_focus")
	# Photo mode dismisses/refuses the flow and keeps state untouched.
	_world.reset_notification_history()
	_world._toggle_photo_mode()
	_check(_world.photo_mode != null and _world.photo_mode.is_active(),
		"photo_active")
	_check(not panel.borrow_open(), "photo_dismisses_borrow")
	_check(not _world.dashboard_panel.is_visible_in_tree(), "photo_hides_dashboard")
	_check(not panel.is_visible_in_tree(), "photo_hides_loans")
	_world._on_loan_borrow_requested(10_000.0)
	_check(_world._loan_borrow_calls == calls_local, "photo_blocks_borrow")
	_check(_unchanged(base_world_checksum, base_construction, base_economy,
		start_balance, bytes_local), "photo_readonly")
	_world._toggle_photo_mode()
	_check(not _world.photo_mode.is_active()
		and _world.dashboard_panel.is_visible_in_tree(), "photo_restores_dashboard")
	_world._update_dashboard()

	# --- confirm success: one bridge call, state/checksum/UI/announcements -
	_world.reset_notification_history()
	_check(panel.focus_first() and panel.focused_control_id() == "borrow",
		"confirm_focus_borrow")
	_check(_world._dispatch_gamepad("ui_accept"), "pad_opens_borrow")
	_check(panel.borrow_open() and panel.focused_control_id() == "borrow_cancel",
		"pad_borrow_cancel_default")
	edit.text = "40000"
	edit.text_changed.emit(edit.text)
	_check(_world._dispatch_gamepad("ui_right"), "pad_confirm_focus")
	_check(panel.focused_control_id() == "borrow_confirm", "pad_confirm_focused")
	var calls_before: int = _world._loan_borrow_calls
	_check(_world._dispatch_gamepad("ui_accept"), "pad_confirm_press")
	_check(not panel.borrow_open(), "confirm_closes_form")
	_check(_world._loan_borrow_calls == calls_before + 1, "confirm_bridge_once")
	var borrowed_result: Dictionary = _world.last_loan_borrow_result
	_check(bool(borrowed_result.get("ok", false)), "confirm_result_ok")
	var after_balance := start_balance + 40_000.0
	_check(_near(float(borrowed_result.get("balance", 0.0)), after_balance),
		"confirm_result_balance")
	_check(_near(float(borrowed_result.get("debt", 0.0)), 40_000.0),
		"confirm_result_debt")
	_check(int(borrowed_result.get("loan_count", -1)) == 1, "confirm_result_loans")
	_check(panel.focused_control_id() == "borrow", "confirm_refocus_borrow")
	_check(panel.row_count() == 1, "confirm_row_count")
	var row: Dictionary = panel.row_data(0)
	_check(_near(float(row.get("principal", 0.0)), 40_000.0), "row_principal")
	_check(_near(float(row.get("balance", 0.0)), 40_000.0), "row_balance")
	_check(_near(float(row.get("interest_per_day", 0.0)), 20.0), "row_interest")
	_check(_near(float(row.get("payment_per_day", 0.0)), 40_000.0 / 365.0),
		"row_payment")
	_check(_near(float(row.get("remaining_days", 0.0)), 365.0), "row_days")
	_check(_near(float(row.get("projected_interest", 0.0)), 3_660.0),
		"row_projected")
	_check(_near(float(row.get("total_remaining", 0.0)), 43_660.0),
		"row_total")
	_check(panel.summary_text() == en.t("base.ui.debt.summary", {
		"debt": en.format_float(40_000.0, 2),
		"count": en.format_int(1),
	}), "confirm_summary")
	_check(not panel.empty_visible(), "confirm_empty_hidden")
	var done_text: String = _world.i18n.t("base.ui.debt.borrow.done", {
		"amount": _world.i18n.format_float(40_000.0, 2),
		"balance": _world.i18n.format_float(after_balance, 2),
		"debt": _world.i18n.format_float(40_000.0, 2),
	})
	_check(_world.campaign_toast != null and _world.campaign_toast.visible
		and _world.campaign_toast.text == done_text, "confirm_toast")
	_check(str(_world.toast_center.entries()[0].get("text", "")) == done_text,
		"confirm_history")
	_world._tick_toast_a11y(0.0)
	_check(_world.campaign_toast_a11y != null
		and _world.campaign_toast_a11y.text == done_text
		and _world.campaign_toast_a11y.accessibility_live != 0,
		"confirm_live_region")
	_world._tick_toast_a11y(3.0)
	_check(str(_world.core.world_placement_checksum()) == base_world_checksum,
		"confirm_world_checksum_unchanged")
	_check(str(_world.core.economy_checksum()) != base_economy,
		"confirm_economy_checksum_changed")
	var success_bytes := _write_save("loan_borrow_success.json")
	_check(not success_bytes.is_empty(), "confirm_save_bytes")
	_check(success_bytes != base_bytes, "confirm_save_changed")
	var success_raw := FileAccess.get_file_as_string(
		_smoke_dir().path_join("loan_borrow_success.json"))
	_check(success_raw.contains("\"loans\""), "confirm_save_has_loans")
	_check(not success_raw.contains("loan_rate_per_day")
		and not success_raw.contains("loan_term_days")
		and not success_raw.contains("max_loan")
		and not success_raw.contains("max_total_debt")
		and not success_raw.contains("max_loans")
		and not success_raw.contains("can_borrow")
		and not success_raw.contains("\"borrow_"), "confirm_save_no_new_fields")
	_check(not success_raw.contains("\"projected_interest\"")
		and not success_raw.contains("\"payoff_day\""), "confirm_save_no_projection")

	# Reload the pre-borrow snapshot for the remaining limit scenarios.
	if not _reload_snapshot("loan_borrow_base.json"):
		_report("reload_base")
		return
	_world.i18n.set_locale("en")
	_world._update_dashboard()
	panel = _world.loans_panel
	_check(str(_world.core.economy_checksum()) == base_economy,
		"base_reload_checksum")
	_check(_near(float(_world.core.economy_state().get("balance", 0.0)),
		start_balance), "base_reload_balance")

	# --- remaining borrowing room and max debt refusal ---------------------
	var loan_a: Dictionary = _world.core.economy_borrow(SEED, 250_000.0)
	var loan_b: Dictionary = _world.core.economy_borrow(SEED, 50_000.0)
	_check(bool(loan_a.get("ok", false)) and bool(loan_b.get("ok", false)),
		"limits_setup_loans")
	_world._update_dashboard()
	_check(panel.borrow_button_enabled(), "limits_still_borrow_allowed")
	_check(_near(float(panel.borrow_terms().get("capacity", 0.0)), 200_000.0),
		"limits_capacity")
	_check(panel.press_borrow(), "limits_form_open")
	_check(_near(panel.borrow_amount(), 50_000.0), "limits_default_amount")
	_check(panel.borrow_limit_text() == en.t("base.ui.debt.borrow.limit", {
		"limit": en.format_float(250_000.0, 2),
		"available": en.format_float(200_000.0, 2),
	}), "limits_limit_copy")
	edit = panel.borrow_input_node()
	edit.text = "200000.01"
	edit.text_changed.emit(edit.text)
	_check(panel.borrow_error_code() == "exceeds_debt_limit",
		"limits_exceeds_debt_code")
	_check(panel.borrow_error_text() == "Amount exceeds remaining borrowing room.",
		"limits_exceeds_debt_text")
	edit.text = "200000"
	edit.text_changed.emit(edit.text)
	_check(not panel.borrow_error_visible()
		and _near(panel.borrow_amount(), 200_000.0), "limits_max_valid")
	_check(panel.cancel_borrow(), "limits_cancel")
	var max_debt_setup: Dictionary = _world.core.economy_borrow(SEED, 200_000.0)
	_check(bool(max_debt_setup.get("ok", false)), "max_debt_setup")
	_world._update_dashboard()
	_check(_near(float(_world.core.economy_state().get("debt", 0.0)), 500_000.0),
		"max_debt_reached")
	_check(not bool(_world.core.economy_state().get("can_borrow", true)),
		"max_debt_can_borrow_false")
	_check(panel.borrow_button_visible(), "max_debt_button_visible")
	_check(not panel.borrow_button_enabled(), "max_debt_button_disabled")
	_check(panel.borrow_disabled_reason_code() == "max_debt",
		"max_debt_disabled_code")
	_check(panel.borrow_disabled_text()
		== "Borrowing unavailable: Total debt limit reached.",
		"max_debt_disabled_text")
	_check(not panel.press_borrow(), "max_debt_press_refused")
	_check(panel.focus_first() and panel.focused_control_id() == "repay_0",
		"max_debt_focus_row")
	_check(bool(_dashboard_entry("loans").get("enabled", false)),
		"max_debt_index_enabled")
	var max_debt_econ := str(_world.core.economy_checksum())
	var max_debt_balance := float(_world.core.economy_state().get("balance", 0.0))
	var max_debt_refuse: Dictionary = _world.core.economy_borrow(SEED, 1_000.0)
	_check(not bool(max_debt_refuse.get("ok", true)), "max_debt_bridge_refused")
	_check(str(max_debt_refuse.get("error_code", "")) == "max_debt",
		"max_debt_bridge_code")
	_check(str(_world.core.economy_checksum()) == max_debt_econ,
		"max_debt_bridge_checksum")
	_check(_near(float(_world.core.economy_state().get("balance", 0.0)),
		max_debt_balance), "max_debt_bridge_balance")

	if not _reload_snapshot("loan_borrow_base.json"):
		_report("reload_max_loans")
		return
	_world.i18n.set_locale("en")
	_world._update_dashboard()
	panel = _world.loans_panel

	# --- max loans disabled state and bridge refusal -----------------------
	for index in 7:
		var loan: Dictionary = _world.core.economy_borrow(SEED, 1_000.0)
		_check(bool(loan.get("ok", false)), "max_loans_setup_%d" % index)
	_world._update_dashboard()
	_check(panel.borrow_button_enabled(), "max_loans_still_allowed")
	_check(panel.press_borrow(), "max_loans_form_open")
	edit = panel.borrow_input_node()
	edit.text = "1000"
	edit.text_changed.emit(edit.text)
	var eighth: Dictionary = _world.core.economy_borrow(SEED, 1_000.0)
	_check(bool(eighth.get("ok", false)), "max_loans_eighth_direct")
	var calls_before_race: int = _world._loan_borrow_calls
	var race_state: Dictionary = _world.core.economy_state()
	var race_checksum := str(_world.core.economy_checksum())
	var race_balance := float(race_state.get("balance", 0.0))
	var race_debt := float(race_state.get("debt", 0.0))
	_world.reset_notification_history()
	_world._on_loan_borrow_requested(1_000.0)
	_check(_world._loan_borrow_calls == calls_before_race + 1,
		"max_loans_refusal_bridge_once")
	var max_loans_refused: Dictionary = _world.last_loan_borrow_result
	_check(not bool(max_loans_refused.get("ok", true)),
		"max_loans_refusal_not_ok")
	_check(str(max_loans_refused.get("error_code", "")) == "too_many_loans",
		"max_loans_refusal_code")
	_check(str(_world.core.economy_checksum()) == race_checksum,
		"max_loans_refusal_checksum")
	_check(_near(float(_world.core.economy_state().get("balance", 0.0)),
		race_balance), "max_loans_refusal_balance")
	_check(_near(float(_world.core.economy_state().get("debt", 0.0)), race_debt),
		"max_loans_refusal_debt")
	var max_loans_toast: String = _world.i18n.t("base.ui.debt.borrow.failed", {
		"reason": panel.borrow_refusal_text_for("too_many_loans"),
		"code": "too_many_loans",
	})
	_check(_world.campaign_toast != null and _world.campaign_toast.text
		== max_loans_toast, "max_loans_refusal_toast")
	_check(str(_world.toast_center.entries()[0].get("text", ""))
		== max_loans_toast, "max_loans_refusal_history")
	_check(not panel.borrow_open(), "max_loans_stale_form_closed")
	_check(not panel.borrow_button_enabled(), "max_loans_button_disabled")
	_check(panel.borrow_disabled_reason_code() == "too_many_loans",
		"max_loans_disabled_code")
	_check(panel.borrow_disabled_text()
		== "Borrowing unavailable: Maximum active loans reached.",
		"max_loans_disabled_text")
	_check(not panel.press_borrow(), "max_loans_press_refused")
	_check(panel.focus_first() and panel.focused_control_id() == "repay_0",
		"max_loans_focus_row")
	var max_loans_refuse: Dictionary = _world.core.economy_borrow(SEED, 1_000.0)
	_check(str(max_loans_refuse.get("error_code", "")) == "too_many_loans",
		"max_loans_direct_code")
	_check(str(_world.core.economy_checksum()) == race_checksum,
		"max_loans_direct_checksum")

	# --- bankrupt disabled/refusal -----------------------------------------
	if not _load_bankrupt_base():
		_report("bankrupt_load")
		return
	_world.i18n.set_locale("en")
	_world._update_dashboard()
	panel = _world.loans_panel
	var bankrupt_state: Dictionary = _world.core.economy_state()
	_check(bool(bankrupt_state.get("bankrupt", false)), "bankrupt_flag")
	_check(not bool(bankrupt_state.get("can_borrow", true)),
		"bankrupt_can_borrow_false")
	_check(panel.borrow_button_visible(), "bankrupt_button_visible")
	_check(not panel.borrow_button_enabled(), "bankrupt_button_disabled")
	_check(panel.borrow_disabled_reason_code() == "bankrupt",
		"bankrupt_disabled_code")
	_check(panel.borrow_disabled_text()
		== "Borrowing unavailable: Bankrupt city cannot borrow.",
		"bankrupt_disabled_text")
	_check(not panel.press_borrow(), "bankrupt_press_refused")
	_check(not panel.can_focus_section(), "bankrupt_section_not_focusable")
	_check(not panel.focus_first(), "bankrupt_no_focus_stop")
	var bankrupt_entry := _dashboard_entry("loans")
	_check(not bool(bankrupt_entry.get("enabled", true))
		and str(bankrupt_entry.get("reason", "")).contains(
			"Bankrupt city cannot borrow."), "bankrupt_index_disabled_reason")
	var bankrupt_econ := str(_world.core.economy_checksum())
	var bankrupt_balance := float(_world.core.economy_state().get("balance", 0.0))
	var bankrupt_refuse: Dictionary = _world.core.economy_borrow(SEED, 1_000.0)
	_check(not bool(bankrupt_refuse.get("ok", true)),
		"bankrupt_bridge_refused")
	_check(str(bankrupt_refuse.get("error_code", "")) == "bankrupt",
		"bankrupt_bridge_code")
	_check(str(_world.core.economy_checksum()) == bankrupt_econ,
		"bankrupt_bridge_checksum")
	_check(_near(float(_world.core.economy_state().get("balance", 0.0)),
		bankrupt_balance), "bankrupt_bridge_balance")

	if not _reload_snapshot("loan_borrow_base.json"):
		_report("reload_refusal")
		return
	_world.i18n.set_locale("en")
	_world._update_dashboard()
	panel = _world.loans_panel

	# --- stable bridge refusal keeps form open, focus, and state -----------
	_world.reset_notification_history()
	_check(panel.press_borrow(), "refuse_form_open")
	edit = panel.borrow_input_node()
	edit.text = "10000"
	edit.text_changed.emit(edit.text)
	_check(panel.focus_borrow_confirm(), "refuse_focus_confirm")
	var calls_refuse: int = _world._loan_borrow_calls
	var refuse_econ := str(_world.core.economy_checksum())
	var refuse_world := str(_world.core.world_placement_checksum())
	var refuse_bytes := _read_bytes("loan_borrow_base.json")
	_world._on_loan_borrow_requested(0.0)
	_check(_world._loan_borrow_calls == calls_refuse + 1,
		"refuse_bridge_once")
	_check(not bool(_world.last_loan_borrow_result.get("ok", true)),
		"refuse_bridge_not_ok")
	_check(str(_world.last_loan_borrow_result.get("error_code", ""))
		== "invalid_amount", "refuse_bridge_code")
	_check(panel.borrow_open(), "refuse_form_stays_open")
	_check(panel.borrow_error_code() == "invalid_amount", "refuse_form_code")
	_check(panel.borrow_error_text() == "Invalid loan amount. (invalid_amount)",
		"refuse_form_text")
	_check(panel.borrow_error_visible(), "refuse_form_error_visible")
	_check(panel.focused_control_id() == "borrow_confirm",
		"refuse_focus_stays_safe")
	_check(_world.campaign_toast != null and _world.campaign_toast.visible
		and _world.campaign_toast.text
			== "Borrowing failed: Invalid loan amount. (invalid_amount)",
		"refuse_toast")
	_check(str(_world.toast_center.entries()[0].get("text", ""))
		== "Borrowing failed: Invalid loan amount. (invalid_amount)",
		"refuse_history")
	_check(str(_world.core.economy_checksum()) == refuse_econ,
		"refuse_economy_unchanged")
	_check(str(_world.core.world_placement_checksum()) == refuse_world,
		"refuse_world_unchanged")
	_check(_read_bytes("loan_borrow_base.json") == refuse_bytes,
		"refuse_save_unchanged")
	_check(_near(float(_world.core.economy_state().get("debt", 0.0)), 0.0),
		"refuse_debt_unchanged")
	_check(_near(float(_world.core.economy_state().get("balance", 0.0)),
		start_balance), "refuse_balance_unchanged")
	# Unknown refusal codes localize honestly and surface the raw code.
	panel.set_borrow_refusal("weird_backend_code")
	_check(panel.borrow_error_code() == "weird_backend_code",
		"unknown_refusal_code")
	_check(panel.borrow_refusal_text_for("weird_backend_code")
		== "Borrowing unavailable.", "unknown_refusal_text_helper")
	_check(panel.borrow_error_text()
		== "Borrowing unavailable. (weird_backend_code)",
		"unknown_refusal_display")
	edit.text = "20000"
	edit.text_changed.emit(edit.text)
	_check(panel.borrow_error_code() == "", "edit_clears_refusal")
	_check(panel.cancel_borrow() and panel.focused_control_id() == "borrow",
		"refuse_cancel_refocus")
	var seed_mismatch: Dictionary = _world.core.economy_borrow(SEED + 1, 1_000.0)
	_check(str(seed_mismatch.get("error_code", "")) == "seed_mismatch",
		"seed_mismatch_code")
	_check(str(_world.core.economy_checksum()) == refuse_econ,
		"seed_mismatch_readonly")

	# --- EN/DE and pseudo a11y bounds --------------------------------------
	var i18n_ok := _check_i18n(panel, en, de, base_world_checksum, base_economy)
	_report("", i18n_ok)


func _check_quote(panel, en: WorldI18n, amount: float, treasury_before: float,
		rate: float, term: float, max_loan: float, available: float,
		label: String) -> void:
	var amount_text := en.format_float(amount, 2)
	var payment := amount / term
	var interest := amount * rate
	var whole_days := ceilf(amount / payment)
	var projected := rate * (
		whole_days * amount - payment * whole_days * (whole_days - 1.0) * 0.5)
	projected = maxf(projected, 0.0)
	var total := amount + projected
	_check(panel.borrow_label_text() == en.t("base.ui.debt.borrow.confirm", {
		"amount": amount_text,
	}), "%s_label" % label)
	_check(panel.borrow_rate_text() == en.t("base.ui.debt.borrow.rate", {
		"rate": en.format_float(rate * 100.0, 2),
		"days": en.format_int(roundi(term)),
	}), "%s_rate" % label)
	_check(panel.borrow_payment_text() == en.t("base.ui.debt.borrow.payment", {
		"interest": en.format_float(interest, 2),
		"payment": en.format_float(payment, 2),
	}), "%s_payment" % label)
	_check(panel.borrow_total_text() == en.t("base.ui.debt.borrow.total", {
		"interest": en.format_float(projected, 2),
		"total": en.format_float(total, 2),
	}), "%s_total" % label)
	_check(panel.borrow_limit_text() == en.t("base.ui.debt.borrow.limit", {
		"limit": en.format_float(max_loan, 2),
		"available": en.format_float(available, 2),
	}), "%s_limit" % label)
	_check(panel.borrow_treasury_text() == en.t("base.ui.debt.borrow.treasury", {
		"before": en.format_float(treasury_before, 2),
		"after": en.format_float(treasury_before + amount, 2),
	}), "%s_treasury" % label)


func _check_i18n(panel, en: WorldI18n, de: WorldI18n,
		base_world_checksum: String, base_economy: String) -> bool:
	var ok := true
	# Key table: EN/DE present and pseudo-expanded values fit 120 characters.
	for key in BORROW_KEYS:
		var raw_en: String = str(en.raw(key, "en"))
		var raw_de: String = str(de.raw(key, "de"))
		ok = _check(not raw_en.is_empty() and not raw_de.is_empty(),
			"i18n_key_%s" % key) and ok
		ok = _check(_pseudo_text(raw_en).length() <= A11Y_NAME_LIMIT,
			"i18n_pseudo_len_%s" % key) and ok
	for key in [
		"base.ui.debt.borrow",
		"base.ui.debt.borrow.confirm",
		"base.ui.debt.borrow.rate",
		"base.ui.debt.borrow.payment",
		"base.ui.debt.borrow.amount_label",
		"base.ui.debt.borrow.confirm_button",
		"base.ui.debt.borrow.cancel_button",
		"base.ui.debt.borrow.done",
		"base.ui.debt.borrow.failed",
		"base.ui.debt.a11y.borrow",
	]:
		ok = _check(str(en.raw(key, "en")) != str(de.raw(key, "de")),
			"i18n_de_differs_%s" % key) and ok
	# EN form state.
	_world.i18n.set_locale("en")
	_world._update_dashboard()
	ok = _check(panel.borrow_button_text() == "Borrow", "i18n_en_button") and ok
	ok = _check(panel.press_borrow(), "i18n_en_form_open") and ok
	var en_label: String = panel.borrow_label_text()
	var en_rate: String = panel.borrow_rate_text()
	var en_limit: String = panel.borrow_limit_text()
	var en_input: String = panel.borrow_input_text()
	ok = _check(en_label == en.t("base.ui.debt.borrow.confirm", {
		"amount": en.format_float(50_000.0, 2),
	}), "i18n_en_label") and ok
	ok = _check(panel.borrow_cancel_button_text() == "Cancel"
		and panel.borrow_confirm_button_text() == "Confirm borrow",
		"i18n_en_buttons") and ok
	panel.cancel_borrow()

	# DE form state and localized number parsing.
	_world.i18n.set_locale("de")
	_world._update_dashboard()
	ok = _check(panel.borrow_button_text() == "Kredit aufnehmen"
		and panel.borrow_button_text() != "Borrow", "i18n_de_button") and ok
	ok = _check(panel.press_borrow(), "i18n_de_form_open") and ok
	ok = _check(panel.borrow_label_text() != en_label
		and panel.borrow_label_text().contains(de.format_float(50_000.0, 2)),
		"i18n_de_label") and ok
	ok = _check(panel.borrow_rate_text() != en_rate
		and panel.borrow_rate_text().contains(de.format_float(0.05, 2)),
		"i18n_de_rate") and ok
	ok = _check(panel.borrow_limit_text() != en_limit
		and panel.borrow_limit_text().contains(de.format_float(250_000.0, 2)),
		"i18n_de_limit") and ok
	ok = _check(panel.borrow_input_text() == de.format_float(50_000.0, 2)
		and panel.borrow_input_text() != en_input, "i18n_de_input") and ok
	var de_edit: LineEdit = panel.borrow_input_node()
	de_edit.text = "12000,50"
	de_edit.text_changed.emit(de_edit.text)
	ok = _check(_near(panel.borrow_amount(), 12_000.5), "i18n_de_parse") and ok
	ok = _check(panel.borrow_label_text().contains(
		de.format_float(12_000.5, 2)), "i18n_de_quote_update") and ok
	de_edit.text = "abc"
	de_edit.text_changed.emit(de_edit.text)
	ok = _check(panel.borrow_error_code() == "invalid_amount"
		and panel.borrow_error_text() == "Ungültiger Kreditbetrag.",
		"i18n_de_error") and ok
	ok = _check(panel.borrow_confirm_button_text() == "Kredit bestätigen"
		and panel.borrow_cancel_button_text() == "Abbrechen",
		"i18n_de_buttons") and ok
	panel.cancel_borrow()

	# Pseudo locale: runtime a11y names/descriptions on the borrow action,
	# form, disabled reason, and error stay bounded and never leak raw keys.
	var pseudo_table: Dictionary = {}
	for key in en.keys("en"):
		var key_text := str(key)
		if key_text.begins_with("base.ui.debt."):
			var raw := str(en.raw(key_text, "en"))
			if not raw.is_empty():
				pseudo_table[key_text] = _pseudo_text(raw)
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table(pseudo_table)
	panel.configure(_world.i18n)
	_world._update_dashboard()
	ok = _check(panel.borrow_button_text().contains("«"), "pseudo_applied") and ok
	ok = _check(panel.press_borrow(), "pseudo_form_open") and ok
	var pseudo_edit: LineEdit = panel.borrow_input_node()
	pseudo_edit.text = "bad"
	pseudo_edit.text_changed.emit(pseudo_edit.text)
	ok = _check(panel.borrow_error_visible(), "pseudo_error_visible") and ok
	var snapshot: Dictionary = panel.accessibility_snapshot()
	for part in ["title", "summary", "empty", "confirm"]:
		if part == "confirm":
			continue
		ok = _check(_bounded_entry(snapshot.get(part, {})),
			"pseudo_%s_bound" % part) and ok
	var borrow_entry: Dictionary = snapshot.get("borrow", {})
	for sub in [
		"action", "label", "rate", "payment", "total", "limit", "treasury",
		"amount_label", "amount", "amount_dec", "amount_inc",
		"confirm_button", "cancel_button",
	]:
		ok = _check(_bounded_entry(borrow_entry.get(sub, {})),
			"pseudo_borrow_%s_bound" % sub) and ok
	var err_entry: Dictionary = borrow_entry.get("error", {})
	if bool(err_entry.get("visible", false)):
		ok = _check(_bounded_name(err_entry) and _bounded_desc(err_entry),
			"pseudo_borrow_error_bound") and ok
	panel.cancel_borrow()
	# Disabled reason under pseudo is bounded too.
	var synthetic: Dictionary = _world.core.economy_state().duplicate(true)
	synthetic["bankrupt"] = true
	synthetic["can_borrow"] = false
	panel.refresh(synthetic)
	var disabled_entry: Dictionary = panel.accessibility_snapshot().get(
		"borrow", {}).get("disabled", {})
	ok = _check(bool(disabled_entry.get("visible", false))
		and _bounded_name(disabled_entry) and _bounded_desc(disabled_entry),
		"pseudo_borrow_disabled_bound") and ok
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	_world._update_dashboard()
	# Final read-only recheck after all locale/pseudo refreshes.
	ok = _check(str(_world.core.economy_checksum()) == base_economy
		and str(_world.core.world_placement_checksum()) == base_world_checksum,
		"i18n_final_readonly") and ok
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


func _bounded_name(entry: Dictionary) -> bool:
	var name := str(entry.get("name", ""))
	if name.is_empty() or name.contains("!base.ui."):
		return false
	return name.length() <= A11Y_NAME_LIMIT


func _bounded_desc(entry: Dictionary) -> bool:
	return str(entry.get("description", "")).length() <= A11Y_DESC_LIMIT


func _dashboard_entry(section_id: String) -> Dictionary:
	_world._update_dashboard()
	for raw in _world._dashboard_index_entries():
		if not (raw is Dictionary):
			continue
		var entry: Dictionary = raw
		if str(entry.get("id", "")) == section_id:
			return entry
	return {}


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
	var root := OS.get_user_data_dir().path_join("loan_borrow_smoke")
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


func _reload_snapshot(name: String) -> bool:
	var path := _smoke_dir().path_join(name)
	var loaded: Dictionary = _world.core.world_load(path, SEED)
	return bool(loaded.get("ok", false))


func _load_bankrupt_base() -> bool:
	var src := _smoke_dir().path_join("loan_borrow_base.json")
	if not FileAccess.file_exists(src):
		return false
	var raw := FileAccess.get_file_as_string(src)
	var economy_at := raw.find("\"economy\"")
	var balance_at := raw.find("\"balance\"", economy_at)
	if economy_at < 0 or balance_at < 0:
		return false
	var colon := raw.find(":", balance_at)
	var comma := raw.find(",", colon)
	if colon < 0 or comma < 0:
		return false
	raw = raw.substr(0, colon + 1) + " -60000.00" + raw.substr(comma)
	var bankrupt_at := raw.find("\"bankrupt\"", economy_at)
	if bankrupt_at < 0:
		return false
	var bankrupt_colon := raw.find(":", bankrupt_at)
	var value_at := bankrupt_colon + 1
	while value_at < raw.length() and raw.substr(value_at, 1) == " ":
		value_at += 1
	if raw.substr(value_at, 5) != "false":
		return false
	raw = raw.substr(0, value_at) + "true" + raw.substr(value_at + 5)
	var path := _smoke_dir().path_join("loan_borrow_bankrupt.json")
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(raw)
	file.close()
	var loaded: Dictionary = _world.core.world_load(path, SEED)
	return bool(loaded.get("ok", false))


func _unchanged(world_checksum: String, construction: String, economy: String,
		balance: float, save_bytes: PackedByteArray) -> bool:
	var ok := str(_world.core.world_placement_checksum()) == world_checksum
	ok = ok and str(_world.core.construction_sites().get("checksum", "")) == construction
	ok = ok and str(_world.core.economy_checksum()) == economy
	ok = ok and _near(float(_world.core.economy_state().get("balance", 0.0)), balance)
	ok = ok and _near(float(_world.core.economy_state().get("debt", 0.0)), 0.0)
	ok = ok and int(_world.core.economy_state().get("loan_count", -1)) == 0
	ok = ok and _read_bytes("loan_borrow_base.json") == save_bytes
	return ok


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


func _report(reason: String, i18n_ok := true) -> void:
	if reason == "" and _failures.is_empty() and i18n_ok:
		print(
			"LOAN_BORROW status=ok checks=%d borrow=1 amount=1 quote=1 cancel=1 confirm=1 refuse=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		print("LOAN_BORROW_SMOKE status=ok")
		get_tree().quit(0)
		return
	var detail := reason if reason != "" else ",".join(_failures)
	print("LOAN_BORROW status=failed checks=%d reason=%s" % [_checks, detail])
	get_tree().quit(1)
