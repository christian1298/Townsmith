extends Node

## Headless contract for actionable F1 advisor rows (docs/57, docs/100 B-101).
##
## Boots the real world scene, builds a deterministic road/home/workshop city
## with residents, and drives the real F1 dashboard rows and world action
## handler. Checks:
##   - every current advisor message has a focusable row with a localized
##     title and deterministic context action;
##   - the code-family mapping resolves nearest sites/placements with a lower-id
##     tie-break, budget rows, overlays, the land-value panel, and `—` for a
##     missing target (never fabricating one);
##   - activating an action focuses the real placement camera (instant under
##     Reduced motion), focuses a budget/demand row, toggles the related
##     read-only overlay, or opens/returns from the land-value modal;
##   - Up/Down, Enter/A, Esc/B, photo-mode refusal, focus ring, and the F1 pad
##     chain work; EN/DE labels differ and a11y names stay <=120 after pseudo
##     expansion;
##   - world/construction/population/economy/road/utility/service/industry/
##     settlement/policy/zone/land-value checksums and save bytes never change;
##   - session-only warning dismissal via keyboard X and pad Y hides only the
##     chosen stable-key row, preserves other rows/actions, moves focus to the
##     replacement row or next dashboard control, re-arms after the warning
##     clears and retriggers, resets on the new-session hook, stays keyed across
##     EN/DE locale switches, announces politely, and leaves save/checksums
##     unchanged;
##   - explicit persisted acknowledgement (keyboard A / pad X / focusable row
##     Acknowledge control) writes stable sanitized keys + bounded history to
##     the active profile's atomic `advisor_history.cfg` (cap 32, deterministic
##     order), survives a fresh panel reload, isolates profiles, prunes stale/
##     unknown or missing/corrupt/oversized data safely, re-arms when a warning
##     leaves the report, supports clear/New City reset, photo refusal, and
##     EN/DE a11y bounds.
##   - persisted per-warning mutes (keyboard M / pad MISC5 / per-row Mute
##     control) write the same stable keys separately from acks/history to the
##     atomic bounded profile file (cap 64, additive v1 schema with v1/corrupt
##     compatibility), hide warnings across refreshes/absence/reload, keep an
##     all-muted empty state, expose bounded Muted warnings rows with per-row
##     Unmute and Unmute all (preserving acks/history), reset on Clear
##     history/New City, isolate profiles, refuse in photo mode, and localize
##     EN/DE/Reduced-motion/a11y/pad behavior.
##
## Prints exactly:
##   ADVISOR_ACTIONS status=ok checks=<n> rows=1 act=1 focus=1 missing=1 readonly=1 pad=1 i18n=1
##   ADVISOR_DISMISS status=ok checks=<n> dismiss=1 isolate=1 rearm=1 focus=1 pad=1 i18n=1
##   ADVISOR_HISTORY status=ok checks=<n> persist=1 reload=1 isolate=1 history=1 rearm=1 clear=1 pad=1 i18n=1
##   ADVISOR_MUTE status=ok checks=<n> mute=1 persist=1 reload=1 isolate=1 history=1 clear=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const AdvisorHistory = preload("res://advisor_history.gd")
const Profile = preload("res://profile.gd")

const SEED := 2026
const SPOT_STEP := 8.0
const SPOT_RINGS := 12
const ADVANCE_STEP := 60.0
const MAX_COMPLETE_CALLS := 200
const SAVE_PATH := "user://advisor_actions_smoke.json"
const A11Y_NAME_LIMIT := 120

var _world
var _checks := 0
var _failures: PackedStringArray = []
var _home_id := -1
var _work_id := -1
var _farm_id := -1
var _baseline := {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _pseudo_length(text: String) -> int:
	var length := text.length()
	return maxi(length + 2, int(ceil(float(length) * 1.3)))


func _run() -> void:
	_remove(SAVE_PATH)
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	MenuSettings.apply_notification_prefs(MenuSettings.DEFAULT_NOTIFICATION_PREFS)
	_world.reset_notification_history()
	var panel = _world.advisor_panel
	if not _check(panel != null, "setup.panel"):
		return _report()
	if not _check(_world.dashboard_policy_button != null and _world.budget_panel != null, "setup.dashboard"):
		return _report()
	if not _ensure_city():
		return _report()
	_farm_id = _add_farm()
	if not _check(_farm_id >= 0, "fixture.farm"):
		return _report()

	# --- Baseline real dashboard rows ---------------------------------------
	_key(_world, KEY_F1)
	if not _check(_world.dashboard_visible and panel.visible, "dashboard.open"):
		return _report()
	_world._update_dashboard()
	var rows_ok := _check_real_rows(panel)
	var before_actions := _checksums(_world)
	_save_world_snapshot("baseline")
	var baseline_bytes := _saved_text()

	# --- Deterministic code-family mapping (synthetic context) --------------
	var map_ok := _check_mapping(panel)
	var missing_ok := _check_missing(panel)

	# --- Real placement focus action via panel row + pad A ------------------
	_world._update_dashboard()
	var act_ok := false
	var focus_ok := false
	var pad_ok := false
	var readonly_ok := true
	var motion_before := MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	panel.refresh([_msg("city.vacant_homes", "warning")], _real_context([_msg("city.vacant_homes", "warning")]))
	if not _check(panel.count() == 1 and panel.row_enabled(0) and str(panel.row_target(0).get("kind", "")) == "focus_placement", "act.target_home"):
		return _report()
	if not _check(panel.focus_first(), "act.focus_row"):
		return _report()
	var home_target := int(panel.row_target(0).get("placement_id", -1))
	_pad(_world, JOY_BUTTON_A)
	var home_center := _placement_center(_home_id)
	var camera_ok := _center_close(_world.mayor_camera.target, home_center)
	var last_focus: Dictionary = _world.last_advisor_action()
	act_ok = _check(
		home_target == _home_id
		and _world.selected_id == _home_id
		and camera_ok
		and bool(last_focus.get("ok", false))
		and bool(last_focus.get("instant", false)),
		"act.home_focus_reduced"
	)
	focus_ok = act_ok
	# Restore normal motion and prove the same action succeeds through pad A.
	MenuSettings.apply_reduced_motion(false)
	_world._update_dashboard()
	panel.refresh([_msg("city.vacant_homes", "warning")], _real_context([_msg("city.vacant_homes", "warning")]))
	panel.focus_first()
	_pad(_world, JOY_BUTTON_A)
	act_ok = _check(
		bool(_world.last_advisor_action().get("ok", false))
		and _world.selected_id == _home_id,
		"act.home_focus_eased"
	) and act_ok

	# --- Overlay action: power shortage -> utility lines --------------------
	var overlay_ok := _activate_code(panel, "city.power_shortage", "warning", false)
	var utility_on: bool = overlay_ok and _world.utility_lines != null and _world.utility_lines.is_enabled()
	act_ok = _check(
		str(panel.row_target(0).get("overlay", "")) == "utility_lines" and utility_on,
		"act.utility_lines"
	) and act_ok
	if _world.utility_lines != null and _world.utility_lines.is_enabled():
		_world._toggle_utility_lines()
	# Service shortage with no site -> service coverage overlay; B dismisses.
	overlay_ok = _activate_code(panel, "city.school_shortage", "warning", true)
	var service_on: bool = overlay_ok and _world.service_coverage_visible \
		and _world.service_coverage_overlay != null \
		and _world.service_coverage_overlay.mode() == "service"
	act_ok = _check(
		str(panel.row_target(0).get("overlay", "")) == "service_overlay" and service_on,
		"act.service_overlay"
	) and act_ok
	# Pad B dismisses the coverage overlay first, keeping the dashboard open.
	_pad(_world, JOY_BUTTON_B)
	var overlay_dismissed := _check(
		not _world.service_coverage_visible and _world.dashboard_visible and panel.has_row_focus(),
		"pad.b_dismiss_overlay"
	)
	act_ok = overlay_dismissed and act_ok
	# Demand hints overlay.
	overlay_ok = _activate_code(panel, "city.no_roads", "warning", true)
	var demand_on: bool = overlay_ok and _world.demand_hints != null and _world.demand_hints.is_enabled()
	act_ok = _check(
		str(panel.row_target(0).get("overlay", "")) == "demand_hints" and demand_on,
		"act.demand_hints"
	) and act_ok
	if _world.demand_hints != null and _world.demand_hints.is_enabled():
		_world._toggle_demand_hints()
	# Traffic overlay: heatmap opens on congestion.
	overlay_ok = _activate_code(panel, "city.long_commutes", "warning", true)
	var traffic_on: bool = overlay_ok and _world.heatmap_visible and _world.heatmap_metric == "congestion"
	act_ok = _check(
		str(panel.row_target(0).get("overlay", "")) == "traffic_overlay" and traffic_on,
		"act.traffic_overlay"
	) and act_ok
	if _world.heatmap_visible:
		_world._toggle_heatmap()

	# --- Budget row focus ---------------------------------------------------
	overlay_ok = _activate_code(panel, "city.budget_deficit", "warning", false)
	var budget_row_ok: bool = overlay_ok and _world.budget_panel.has_row_focus() \
		and str((_world.budget_panel.rows()[_world.budget_panel.focused_index()] as Button).get_meta("budget_key", "")) == "resident_tax"
	act_ok = _check(
		overlay_ok and budget_row_ok,
		"act.budget_row"
	) and act_ok
	# Debt focuses the loan service row directly.
	overlay_ok = _activate_code(panel, "city.debt", "info", false)
	var loan_ok: bool = overlay_ok and _world.budget_panel.has_row_focus() \
		and str((_world.budget_panel.rows()[_world.budget_panel.focused_index()] as Button).get_meta("budget_key", "")) == "loan_service"
	act_ok = _check(loan_ok, "act.loan_row") and act_ok
	if _world.budget_panel.focus_first():
		_world.budget_panel.rows()[0].release_focus()

	# --- Land value modal: open, Esc returns focus to the advisor row --------
	var land_before := str(_world.core.land_value_state().get("checksum", ""))
	overlay_ok = _activate_code(panel, "city.unhappy", "warning", false)
	var land_open: bool = overlay_ok and _world.land_value_panel != null and _world.land_value_panel.is_open()
	var land_action_focus := _check(land_open, "act.land_value_open")
	_key(_world, KEY_ESCAPE)
	var land_closed := _check(
		not _world.land_value_panel.is_open()
		and _world.dashboard_visible
		and panel.has_row_focus()
		and panel.focused_index() == 0
		and str(_world.core.land_value_state().get("checksum", "")) == land_before,
		"act.land_value_esc_return"
	)
	act_ok = land_action_focus and land_closed and act_ok

	# --- Focus chain, keyboard Enter, pad D-pad, B close --------------------
	_world._update_dashboard()
	panel.focus_first()
	pad_ok = _check(
		panel.has_row_focus()
		and panel.focused_index() == 0
		and panel.focus_style_present()
		and panel.focus_neighbors_ok()
		and (panel.row_button(0) as Button).focus_mode == Control.FOCUS_ALL,
		"pad.focus_ring"
	)
	if panel.count() > 1:
		_pad(_world, JOY_BUTTON_DPAD_DOWN)
		pad_ok = _check(panel.focused_index() == 1, "pad.down") and pad_ok
		_pad(_world, JOY_BUTTON_DPAD_UP)
		pad_ok = _check(panel.focused_index() == 0, "pad.up") and pad_ok
	else:
		# Synthetic two-row refresh proves Up/Down movement deterministically.
		panel.refresh([
			_msg("city.power_shortage", "warning"),
			_msg("city.school_shortage", "warning"),
		], _real_context([]))
		panel.focus_first()
		_pad(_world, JOY_BUTTON_DPAD_DOWN)
		pad_ok = _check(panel.focused_index() == 1, "pad.down") and pad_ok
		_pad(_world, JOY_BUTTON_DPAD_UP)
		pad_ok = _check(panel.focused_index() == 0, "pad.up") and pad_ok
	# Cross-section Up at the first advisor row lands on a valid dashboard
	# control (Maintenance when focusable, otherwise Budget last).
	_pad(_world, JOY_BUTTON_DPAD_UP)
	var up_owner: Control = _world.get_viewport().gui_get_focus_owner()
	pad_ok = _check(
		up_owner != null and (up_owner == (_world.budget_panel.rows() as Array)[(_world.budget_panel.rows() as Array).size() - 1]
			or (_world.maintenance_panel != null and _world.maintenance_panel.has_control_focus())),
		"pad.chain_up"
	) and pad_ok
	# Keyboard Enter activates the focused row (Backspace path uses world input).
	_world._update_dashboard()
	panel.refresh([_msg("city.no_roads", "warning")], _real_context([_msg("city.no_roads", "warning")]))
	panel.focus_first()
	_key(_world, KEY_ENTER)
	var key_act := _check(
		_world.demand_hints != null and _world.demand_hints.is_enabled()
		and _world.dashboard_visible,
		"focus.keyboard_enter"
	)
	pad_ok = key_act and pad_ok
	if _world.demand_hints != null and _world.demand_hints.is_enabled():
		_world._toggle_demand_hints()
	# B closes the dashboard from an advisor row and returns to the build strip.
	panel.focus_first()
	_pad(_world, JOY_BUTTON_B)
	pad_ok = _check(
		not _world.dashboard_visible
		and not _world.dashboard_panel.visible
		and _world.get_viewport().gui_get_focus_owner() == _world._build_pad,
		"pad.b_close"
	) and pad_ok
	focus_ok = focus_ok and pad_ok

	# --- Photo mode blocks every action -------------------------------------
	_key(_world, KEY_F1)
	_world._update_dashboard()
	var photo_before := _checksums(_world)
	var entered_photo: bool = _world._enter_photo_mode()
	var photo_blocked := _check(
		entered_photo
		and not _world.dashboard_panel.visible
		and not _world._on_advisor_action_requested({"kind": "overlay", "overlay": "demand_hints", "code": "city.no_roads"})
		and not _world._on_advisor_action_requested({"kind": "focus_placement", "placement_id": _home_id, "code": "city.vacant_homes"})
		and not _world._on_advisor_action_requested({"kind": "panel", "panel": "land_value", "code": "city.unhappy"})
		and not _world.service_coverage_visible
		and (_world.demand_hints == null or not _world.demand_hints.is_enabled())
		and not _world.land_value_panel.is_open()
		and _same_checksums(photo_before, _checksums(_world)),
		"photo.block"
	)
	_world._exit_photo_mode()
	var restored_after_photo := _check(
		_world.dashboard_panel.visible and _world.dashboard_visible and _world.advisor_panel.visible,
		"photo.restore"
	)
	act_ok = photo_blocked and restored_after_photo and act_ok

	# --- Stale target refused + disabled row is a strict no-op ---------------
	missing_ok = _check(
		not _world._on_advisor_action_requested({"kind": "focus_placement", "placement_id": 999999, "code": "city.vacant_homes"})
		and not _world._on_advisor_action_requested({"kind": "budget_row", "row": "not_a_row", "code": "city.debt"}),
		"missing.stale_refused"
	) and missing_ok

	# --- EN/DE labels, a11y bounds, live region -----------------------------
	var i18n_ok := _check_i18n(panel)

	# --- Session-only warning dismissal / re-arm / focus / a11y / i18n ------
	var dismiss_ok := _check_dismiss(panel)
	var history_ok := _check_history(panel)
	var mute_ok := _check_mute(panel)

	# --- Readonly: checksums + save bytes unchanged -------------------------
	_world._update_dashboard()
	if _world.land_value_panel.is_open():
		_world._close_land_value_panel()
	if _world.service_coverage_visible:
		_world._dismiss_service_coverage()
	if _world.heatmap_visible:
		_world._toggle_heatmap()
	if _world.utility_lines != null and _world.utility_lines.is_enabled():
		_world._toggle_utility_lines()
	if _world.demand_hints != null and _world.demand_hints.is_enabled():
		_world._toggle_demand_hints()
	_save_world_snapshot("after")
	var after_bytes := _saved_text()
	readonly_ok = _check(
		_same_checksums(before_actions, _checksums(_world))
		and after_bytes == baseline_bytes
		and str(_world.core.land_value_state().get("checksum", "")) == land_before,
		"readonly.checksums_and_save"
	)

	MenuSettings.apply_reduced_motion(motion_before)
	_remove(SAVE_PATH)
	_remove(SAVE_PATH + ".bak")

	var all_flags := _check(
		rows_ok and map_ok and act_ok and focus_ok and missing_ok
		and readonly_ok and pad_ok and i18n_ok and dismiss_ok and history_ok
		and mute_ok,
		"flags"
	)
	if all_flags and _failures.is_empty():
		print(
			"ADVISOR_ACTIONS status=ok checks=%d rows=1 act=1 focus=1 missing=1 readonly=1 pad=1 i18n=1"
			% _checks
		)
		print(
			"ADVISOR_DISMISS status=ok checks=%d dismiss=1 isolate=1 rearm=1 focus=1 pad=1 i18n=1"
			% _checks
		)
		print(
			"ADVISOR_HISTORY status=ok checks=%d persist=1 reload=1 isolate=1 history=1 rearm=1 clear=1 pad=1 i18n=1"
			% _checks
		)
		print(
			"ADVISOR_MUTE status=ok checks=%d mute=1 persist=1 reload=1 isolate=1 history=1 clear=1 pad=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	_report()


func _check_dismiss(panel) -> bool:
	var ok := true
	_world.i18n.set_locale("en")
	panel.reset_dismissals()
	var messages := [
		_msg("city.vacant_homes", "warning"),
		_msg("city.budget_deficit", "warning"),
		_msg("city.no_roads", "warning"),
	]
	var context := _real_context(messages)
	panel.refresh(messages, context)
	ok = _check(
		panel.count() == 3
		and panel.row_enabled(0) and panel.row_enabled(1) and panel.row_enabled(2),
		"dismiss.fixture"
	) and ok
	if not ok:
		panel.reset_dismissals()
		return false
	var keys_before: Array[String] = []
	var targets_before: Array = []
	var codes_before: Array[String] = []
	for index in panel.count():
		keys_before.append(panel.row_warning_key(index))
		targets_before.append(panel.row_target(index).duplicate(true))
		codes_before.append(str(panel.row_info(index).get("code", "")))
	ok = _check(
		codes_before == ["city.vacant_homes", "city.budget_deficit", "city.no_roads"]
		and keys_before[0] != "" and keys_before[1] != "" and keys_before[2] != ""
		and keys_before[0] != keys_before[1] and keys_before[1] != keys_before[2]
		and keys_before[0].contains("city.vacant_homes")
		and not keys_before[0].contains(str(panel.row_info(0).get("title", "")))
		and panel.row_dismissible(0) and panel.row_dismissible(1) and panel.row_dismissible(2)
		and panel.hint_text().contains("X")
		and panel.dismiss_hint() != ""
		and not panel.dismiss_hint().contains("!base.ui.")
		and panel.row_text(0).contains(panel.dismiss_hint())
		and panel.row_a11y_description(0).contains("dismiss"),
		"dismiss.keys_hint_a11y"
	) and ok
	if not _check(panel.focus_first() and panel.focused_index() == 0, "dismiss.focus_initial"):
		panel.reset_dismissals()
		return false
	var motion_before := MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	var before_checksums := _checksums(_world)
	var selected_before: int = _world.selected_id
	_key(_world, KEY_X)
	MenuSettings.apply_reduced_motion(motion_before)
	ok = _check(
		panel.count() == 2
		and str(panel.row_info(0).get("code", "")) == "city.budget_deficit"
		and str(panel.row_info(1).get("code", "")) == "city.no_roads"
		and panel.hidden_count() == 1
		and panel.dismissed_count() == 1
		and panel.dismissed_keys().size() == 1
		and panel.is_dismissed_key(keys_before[0])
		and not panel.is_dismissed_key(keys_before[1])
		and panel.row_warning_key(0) == keys_before[1]
		and panel.row_warning_key(1) == keys_before[2]
		and panel.row_target(0) == targets_before[1]
		and panel.row_target(1) == targets_before[2]
		and panel.row_enabled(0) and panel.row_enabled(1)
		and _same_checksums(before_checksums, _checksums(_world))
		and _world.selected_id == selected_before,
		"dismiss.keyboard_hides_only_selected"
	) and ok
	var last: Dictionary = _world.last_advisor_dismissal()
	ok = _check(
		bool(last.get("ok", false))
		and str(last.get("key", "")) == keys_before[0]
		and str(last.get("code", "")) == "city.vacant_homes"
		and int(last.get("index", -1)) == 0
		and int(last.get("remaining", -1)) == 2,
		"dismiss.last_record"
	) and ok
	ok = _check(
		panel.has_row_focus()
		and panel.focused_index() == 0
		and panel.focus_style_present(),
		"dismiss.focus_retained"
	) and ok
	ok = _check(
		panel.live_region() != null
		and panel.live_region().accessibility_live == 1
		and not panel.live_text().is_empty()
		and not panel.live_text().contains("!base.ui.")
		and panel.live_text().length() <= 80
		and _pseudo_length(panel.live_text()) <= A11Y_NAME_LIMIT
		and panel.live_region().accessibility_description == panel.live_text()
		and panel.live_text().contains("Dismissed"),
		"dismiss.live_announcement"
	) and ok
	# Refresh with the same report keeps only the chosen warning suppressed;
	# the other rows retain their targets and actions.
	panel.refresh(messages, context)
	ok = _check(
		panel.count() == 2
		and panel.dismissed_count() == 1
		and str(panel.row_info(0).get("code", "")) == "city.budget_deficit"
		and panel.row_warning_key(0) == keys_before[1]
		and panel.row_target(1) == targets_before[2],
		"dismiss.persists_while_active"
	) and ok
	if panel.focus_index(1):
		_pad(_world, JOY_BUTTON_A)
		var demand_on: bool = _world.demand_hints != null and _world.demand_hints.is_enabled()
		ok = _check(
			demand_on and panel.focused_index() == 1
			and bool(_world.last_advisor_action().get("ok", false)),
			"dismiss.other_action_intact"
		) and ok
		if demand_on:
			_world._toggle_demand_hints()
	# Clearing the warning prunes its key; retrigger shows it again.
	panel.refresh(messages.slice(1), context)
	ok = _check(
		panel.count() == 2
		and panel.dismissed_count() == 0
		and panel.hidden_count() == 0
		and panel.dismissed_keys().is_empty(),
		"dismiss.pruned_on_clear"
	) and ok
	panel.refresh(messages, context)
	ok = _check(
		panel.count() == 3
		and str(panel.row_info(0).get("code", "")) == "city.vacant_homes"
		and panel.row_warning_key(0) == keys_before[0]
		and panel.dismissed_count() == 0,
		"dismiss.rearm_retrigger"
	) and ok
	# Pad Y dismisses the last row and keeps focus on the previous remaining
	# row; dismissing down to zero moves focus to a visible dashboard control.
	if not _check(panel.focus_last() and panel.focused_index() == 2, "dismiss.pad_initial_focus"):
		panel.reset_dismissals()
		return false
	_pad(_world, JOY_BUTTON_Y)
	ok = _check(
		panel.count() == 2
		and panel.dismissed_count() == 1
		and panel.is_dismissed_key(keys_before[2])
		and str(panel.row_info(0).get("code", "")) == "city.vacant_homes"
		and str(panel.row_info(1).get("code", "")) == "city.budget_deficit"
		and panel.has_row_focus()
		and panel.focused_index() == 1
		and panel.live_region().accessibility_live == 1,
		"dismiss.pad_last_row_focus"
	) and ok
	if panel.focus_index(1):
		_pad(_world, JOY_BUTTON_Y)
	ok = _check(
		panel.count() == 1
		and panel.focused_index() == 0
		and panel.has_row_focus(),
		"dismiss.focus_same_index_after_pad"
	) and ok
	if panel.has_row_focus():
		_key(_world, KEY_X)
	var focus_owner: Control = _world.get_viewport().gui_get_focus_owner()
	ok = _check(
		panel.count() == 0
		and panel.hidden_count() == 3
		and panel.dismissed_count() == 3
		and not panel.has_row_focus()
		and _world.dashboard_visible
		and focus_owner != null and focus_owner.is_visible_in_tree(),
		"dismiss.focus_fallback_when_empty"
	) and ok
	ok = _check(
		panel.live_region().accessibility_live == 1
		and not panel.live_text().is_empty()
		and not panel.live_text().contains("!base.ui.")
		and panel.live_text().length() <= 80,
		"dismiss.live_empty"
	) and ok
	_world._reset_advisor_dismissals()
	ok = _check(
		panel.count() == 3
		and panel.dismissed_count() == 0
		and panel.hidden_count() == 0,
		"dismiss.reset_new_session"
	) and ok
	# Suppression keys are locale independent; copy and dismissal live text
	# differ in EN/DE and a11y bounds still hold.
	panel.reset_dismissals()
	panel.refresh(messages, context)
	var hint_en: String = panel.hint_text()
	var dismiss_en: String = panel.dismiss_hint()
	var row_en: String = panel.row_text(0)
	var desc_en: String = panel.row_a11y_description(0)
	panel.focus_first()
	_pad(_world, JOY_BUTTON_Y)
	var live_en: String = panel.live_text()
	var dismissed_key: String = keys_before[0]
	_world.i18n.set_locale("de")
	panel.refresh(messages, context)
	ok = _check(
		panel.count() == 2
		and panel.is_dismissed_key(dismissed_key)
		and panel.hint_text() != hint_en
		and panel.dismiss_hint() != dismiss_en
		and panel.row_text(0) != row_en
		and panel.row_a11y_description(0) != desc_en
		and not panel.hint_text().contains("!base.ui.")
		and not panel.dismiss_hint().contains("!base.ui.")
		and not panel.row_text(0).contains("!base.ui.")
		and not panel.row_a11y_description(0).contains("!base.ui.")
		and not panel.live_text().contains("!base.ui."),
		"dismiss.i18n_key_stable"
	) and ok
	ok = _check_i18n_snapshot(panel, "de") and ok
	if panel.focus_index(0):
		_pad(_world, JOY_BUTTON_Y)
	var live_de: String = panel.live_text()
	ok = _check(
		live_de != live_en
		and not live_de.is_empty()
		and not live_de.contains("!base.ui.")
		and live_de.length() <= 80
		and live_de.contains("verworfen"),
		"dismiss.i18n_live"
	) and ok
	_world.i18n.set_locale("en")
	panel.reset_dismissals()
	_world._update_dashboard()
	ok = _check(
		panel.hint_text() == hint_en
		and panel.dismissed_count() == 0
		and panel.hidden_count() == 0,
		"dismiss.restore_en"
	) and ok
	if _world.demand_hints != null and _world.demand_hints.is_enabled():
		_world._toggle_demand_hints()
	return ok


func _write_text(path: String, text: String) -> bool:
	var absolute := ProjectSettings.globalize_path(path)
	var base_dir := absolute.get_base_dir()
	if not base_dir.is_empty():
		DirAccess.make_dir_recursive_absolute(base_dir)
	var handle := FileAccess.open(path, FileAccess.WRITE)
	if handle == null:
		return false
	handle.store_string(text)
	handle.close()
	return true


func _check_history(panel) -> bool:
	var ok := true
	_world.i18n.set_locale("en")
	panel.reset_dismissals()
	panel.reset_history_for_new_city()
	var active_path := str(Profile.advisor_history_path())
	_remove(active_path)
	panel.reload_history()
	var messages := [
		_msg("city.vacant_homes", "warning"),
		_msg("city.budget_deficit", "warning"),
		_msg("city.no_roads", "warning"),
	]
	var context := _real_context(messages)
	ok = _check(
		str(Profile.profile_paths("default").get("advisor_history", "")) == "user://advisor_history.cfg"
		and str(Profile.profile_paths("Work_1").get("advisor_history", ""))
			== "user://profiles/work_1/advisor_history.cfg"
		and panel.history_path() == active_path
		and active_path == str(Profile.profile_paths(Profile.active_profile()).get("advisor_history", "")),
		"history.profile_paths"
	) and ok

	# --- Missing/corrupt/oversized fallbacks + unknown-key pruning --------
	var temp_missing := "user://advisor_history_missing_smoke.cfg"
	var temp_corrupt := "user://advisor_history_corrupt_smoke.cfg"
	var temp_oversize := "user://advisor_history_oversize_smoke.cfg"
	var temp_prune := "user://advisor_history_prune_smoke.cfg"
	var temp_bounds := "user://advisor_history_bounds_smoke.cfg"
	for path in [temp_missing, temp_corrupt, temp_oversize, temp_prune, temp_bounds]:
		_remove(path)
	var missing_load: Dictionary = AdvisorHistory.load_state(temp_missing)
	ok = _check(
		not bool(missing_load.get("ok", false))
		and str(missing_load.get("status", "")) == "missing"
		and (missing_load.get("acknowledged", []) as Array).is_empty()
		and (missing_load.get("history", []) as Array).is_empty()
		and not FileAccess.file_exists(ProjectSettings.globalize_path(temp_missing)),
		"history.missing_fallback"
	) and ok
	_write_text(temp_corrupt, "[[[not a config file")
	var corrupt_load: Dictionary = AdvisorHistory.load_state(temp_corrupt)
	ok = _check(
		not bool(corrupt_load.get("ok", false))
		and str(corrupt_load.get("status", "")) == "corrupt"
		and (corrupt_load.get("acknowledged", []) as Array).is_empty()
		and (corrupt_load.get("history", []) as Array).is_empty(),
		"history.corrupt_fallback"
	) and ok
	_write_text(temp_oversize, "x".repeat(int(AdvisorHistory.MAX_FILE_BYTES) + 64))
	var oversize_load: Dictionary = AdvisorHistory.load_state(temp_oversize)
	ok = _check(
		not bool(oversize_load.get("ok", false))
		and str(oversize_load.get("status", "")) == "oversized"
		and (oversize_load.get("acknowledged", []) as Array).is_empty()
		and (oversize_load.get("history", []) as Array).is_empty(),
		"history.oversized_fallback"
	) and ok
	_remove(temp_corrupt)
	_remove(temp_oversize)

	panel.refresh(messages, context)
	var keys: Array[String] = []
	for index in panel.count():
		keys.append(panel.row_warning_key(index))
	ok = _check(
		panel.count() == 3 and keys.size() == 3
		and keys[0] != "" and keys[1] != "" and keys[2] != ""
		and keys[0] != keys[1] and keys[1] != keys[2],
		"history.fixture_keys"
	) and ok
	var prune_config := ConfigFile.new()
	prune_config.set_value("advisor", "version", 1)
	prune_config.set_value("advisor", "ack_count", 4)
	prune_config.set_value("advisor", "ack_0", keys[0])
	prune_config.set_value("advisor", "ack_1", "city.unknown|warning|overlay:foo")
	prune_config.set_value("advisor", "ack_2", "city.vacant_homes|bogus|overlay:foo")
	prune_config.set_value("advisor", "ack_3", keys[0])
	prune_config.set_value("advisor", "history_count", 5)
	prune_config.set_value("advisor", "history_action_0", "ack")
	prune_config.set_value("advisor", "history_key_0", keys[1])
	prune_config.set_value("advisor", "history_action_1", "bogus")
	prune_config.set_value("advisor", "history_key_1", keys[0])
	prune_config.set_value("advisor", "history_action_2", "dismiss")
	prune_config.set_value("advisor", "history_key_2", "city.unknown|warning|none")
	prune_config.set_value("advisor", "history_action_3", "dismiss")
	prune_config.set_value("advisor", "history_key_3", "not a key")
	prune_config.set_value("advisor", "history_action_4", "ack")
	prune_config.set_value("advisor", "history_key_4", keys[1])
	var prune_error := prune_config.save(temp_prune)
	var pruned: Dictionary = AdvisorHistory.load_state(temp_prune)
	var pruned_history: Array = pruned.get("history", [])
	ok = _check(
		prune_error == OK
		and bool(pruned.get("ok", false))
		and (pruned.get("acknowledged", []) as Array) == [keys[0]]
		and pruned_history.size() == 1
		and str((pruned_history[0] as Dictionary).get("action", "")) == "ack"
		and str((pruned_history[0] as Dictionary).get("key", "")) == keys[1],
		"history.prune_unknown_and_duplicates"
	) and ok
	_remove(temp_prune)

	var ack_many: Array = []
	var hist_many: Array = []
	for index in 40:
		var key := "city.vacant_homes|warning|focus_placement:%d" % (index + 1)
		ack_many.append(key)
		hist_many.append({
			"action": "ack" if index % 2 == 0 else "dismiss",
			"key": key,
		})
	var bounds_saved: Dictionary = AdvisorHistory.save_state(ack_many, hist_many, temp_bounds)
	var bounds_loaded: Dictionary = AdvisorHistory.load_state(temp_bounds)
	var bounded_ack: Array = bounds_loaded.get("acknowledged", [])
	var bounded_hist: Array = bounds_loaded.get("history", [])
	ok = _check(
		bool(bounds_saved.get("ok", false))
		and int(bounds_saved.get("acknowledged_count", 0)) == 32
		and int(bounds_saved.get("history_count", 0)) == 32
		and bool(bounds_loaded.get("ok", false))
		and bounded_ack.size() == 32
		and bounded_hist.size() == 32
		and str(bounded_ack[0]) == "city.vacant_homes|warning|focus_placement:1"
		and str(bounded_ack[31]) == "city.vacant_homes|warning|focus_placement:32"
		and str((bounded_hist[0] as Dictionary).get("action", "")) == "ack"
		and str((bounded_hist[0] as Dictionary).get("key", "")) == "city.vacant_homes|warning|focus_placement:1"
		and str((bounded_hist[31] as Dictionary).get("action", "")) == "dismiss"
		and str((bounded_hist[31] as Dictionary).get("key", "")) == "city.vacant_homes|warning|focus_placement:32",
		"history.bounded_order"
	) and ok
	_remove(temp_bounds)

	# --- Missing active file: panel starts empty and writes nothing on load -
	ok = _check(
		panel.acknowledged_count() == 0
		and panel.history_count() == 0
		and panel.hidden_count() == 0
		and panel.history_load_status() == "missing"
		and panel.ack_hint() != ""
		and not panel.ack_hint().contains("!base.ui.")
		and panel.ack_label() == panel.ack_hint()
		and panel.ack_button(0) != null and panel.ack_button(0).visible
		and panel.ack_button(0).focus_mode == Control.FOCUS_ALL
		and panel.row_text(0).contains(panel.ack_hint())
		and panel.row_text(0).contains(panel.dismiss_hint())
		and panel.history_title_text() != ""
		and panel.history_summary_text() != ""
		and panel.history_empty_text() != ""
		and panel.clear_button() != null and panel.clear_button().visible
		and panel.clear_button().focus_mode == Control.FOCUS_ALL
		and panel.clear_button_text() != ""
		and panel.history_visible_count() == 0
		and not FileAccess.file_exists(active_path),
		"history.labels_controls_missing"
	) and ok

	# --- Explicit acknowledge persists across reload (keyboard A) ----------
	if not _check(panel.focus_first() and panel.focused_index() == 0, "history.focus_initial"):
		return false
	var motion_before := MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	var before_checksums := _checksums(_world)
	_key(_world, KEY_A)
	MenuSettings.apply_reduced_motion(motion_before)
	var loaded_after: Dictionary = AdvisorHistory.load_state(active_path)
	var file_text := FileAccess.get_file_as_string(active_path) \
		if FileAccess.file_exists(active_path) else ""
	var last_ack: Dictionary = _world.last_advisor_acknowledgement()
	var entries_after: Array = panel.history_entries()
	var en_title: String = str(_world.i18n.advisor_title("city.vacant_homes", ""))
	ok = _check(
		panel.count() == 2
		and panel.hidden_count() == 1
		and panel.acknowledged_count() == 1
		and panel.is_acknowledged_key(keys[0])
		and panel.dismissed_count() == 0
		and panel.has_row_focus() and panel.focused_index() == 0
		and panel.live_text().contains("Acknowledged")
		and not panel.live_text().contains("!base.ui.")
		and panel.live_text().length() <= 80
		and bool(last_ack.get("ok", false))
		and bool(last_ack.get("persisted", false))
		and str(last_ack.get("key", "")) == keys[0]
		and int(last_ack.get("remaining", -1)) == 2
		and panel.history_count() == 1
		and entries_after.size() == 1
		and str((entries_after[0] as Dictionary).get("action", "")) == "ack"
		and str((entries_after[0] as Dictionary).get("key", "")) == keys[0]
		and panel.history_visible_count() == 1
		and panel.history_row_text(0).contains(
			str(_world.i18n.t("base.ui.advisor.history.action.ack"))
		)
		and not panel.history_row_text(0).contains("!base.ui.")
		and FileAccess.file_exists(active_path)
		and not FileAccess.file_exists(active_path + ".tmp")
		and bool(loaded_after.get("ok", false))
		and (loaded_after.get("acknowledged", []) as Array) == [keys[0]]
		and (loaded_after.get("history", []) as Array).size() == 1
		and file_text.contains(keys[0])
		and file_text.contains("ack")
		and not en_title.is_empty()
		and not file_text.contains(en_title)
		and panel.history_persist_status() == "ok"
		and _same_checksums(before_checksums, _checksums(_world)),
		"history.keyboard_persist_file_readonly"
	) and ok
	panel.refresh(messages, context)
	ok = _check(
		panel.count() == 2 and panel.acknowledged_count() == 1
		and panel.is_acknowledged_key(keys[0]),
		"history.persists_while_active"
	) and ok

	# --- Fresh panel instance reloads persisted acknowledgement ------------
	var reloaded = panel.get_script().new()
	add_child(reloaded)
	reloaded.configure(_world.i18n)
	reloaded.refresh(messages, context)
	ok = _check(
		reloaded.history_path() == active_path
		and reloaded.history_load_status() == "ok"
		and reloaded.acknowledged_count() == 1
		and reloaded.is_acknowledged_key(keys[0])
		and reloaded.count() == 2
		and reloaded.history_count() == 1
		and reloaded.history_visible_count() == 1
		and reloaded.history_row_text(0).contains(
			str(_world.i18n.t("base.ui.advisor.history.action.ack"))
		)
		and not reloaded.history_row_text(0).contains("!base.ui.")
		and reloaded.live_region() != null
		and reloaded.live_region().accessibility_live == 1,
		"history.reload_survives"
	) and ok
	remove_child(reloaded)
	reloaded.queue_free()

	# --- Re-arm when the warning leaves the report -------------------------
	panel.refresh(messages.slice(1), context)
	var pruned_active: Dictionary = AdvisorHistory.load_state(active_path)
	ok = _check(
		panel.acknowledged_count() == 0
		and not panel.is_acknowledged_key(keys[0])
		and not (pruned_active.get("acknowledged", []) as Array).has(keys[0])
		and bool(pruned_active.get("ok", false))
		and panel.history_count() == 1,
		"history.pruned_on_clear_rearm"
	) and ok
	panel.refresh(messages, context)
	ok = _check(
		panel.count() == 3
		and not panel.is_acknowledged_key(keys[0])
		and str(panel.row_info(0).get("code", "")) == "city.vacant_homes"
		and panel.row_warning_key(0) == keys[0],
		"history.rearm_visible"
	) and ok

	# --- Pad X acknowledges, pad Right/Left reaches focusable Ack/A/Enter --
	if not _check(panel.focus_index(1) and panel.focused_index() == 1, "history.pad_focus"):
		return false
	_pad(_world, JOY_BUTTON_X)
	ok = _check(
		panel.count() == 2
		and panel.acknowledged_count() == 1
		and panel.is_acknowledged_key(keys[1])
		and panel.has_row_focus() and panel.focused_index() == 1
		and panel.history_count() == 2
		and str((panel.history_entries()[0] as Dictionary).get("key", "")) == keys[1]
		and str((panel.history_entries()[1] as Dictionary).get("key", "")) == keys[0],
		"history.pad_x_ack_focus_order"
	) and ok
	panel.focus_first()
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	ok = _check(
		panel.has_ack_focus() and panel.focused_ack_index() == 0
		and panel.focused_index() == 0,
		"history.pad_right_ack_control"
	) and ok
	_pad(_world, JOY_BUTTON_DPAD_LEFT)
	ok = _check(
		not panel.has_ack_focus() and panel.has_row_focus()
		and panel.focused_index() == 0,
		"history.pad_left_main_row"
	) and ok
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_pad(_world, JOY_BUTTON_A)
	ok = _check(
		panel.count() == 1
		and panel.acknowledged_count() == 2
		and panel.is_acknowledged_key(keys[0])
		and panel.is_acknowledged_key(keys[1])
		and panel.has_row_focus()
		and panel.history_count() == 2
		and str((panel.history_entries()[0] as Dictionary).get("key", "")) == keys[0]
		and _world.last_advisor_acknowledgement().get("persisted", false),
		"history.ack_control_pad_accept"
	) and ok

	# --- Read-only history rows are focusable and activate as no-ops -------
	var file_before_history := FileAccess.get_file_as_string(active_path)
	var ack_before_history: int = int(panel.acknowledged_count())
	var hist_before_history: int = int(panel.history_count())
	ok = _check(
		panel.focus_history_first() and panel.has_history_row_focus()
		and not panel.has_clear_focus() and panel.focused_index() == -1,
		"history.readonly_row_focus"
	) and ok
	_pad(_world, JOY_BUTTON_A)
	ok = _check(
		panel.has_history_row_focus()
		and panel.acknowledged_count() == ack_before_history
		and panel.history_count() == hist_before_history
		and FileAccess.get_file_as_string(active_path) == file_before_history
		and panel.count() == 1,
		"history.readonly_row_noop"
	) and ok

	# --- Panel shows a bounded recent slice of a longer history ------------
	var six_history: Array = []
	for index in 6:
		var key := "city.no_roads|warning|overlay:hist%d" % index
		six_history.append({"action": "dismiss", "key": key})
	AdvisorHistory.save_state([], six_history, active_path)
	panel.reload_history()
	panel.refresh(messages, context)
	ok = _check(
		panel.history_count() == 6
		and panel.history_visible_count() == panel.MAX_HISTORY_ROWS
		and panel.history_row_button(panel.MAX_HISTORY_ROWS) == null
		and panel.history_summary_text().contains("6")
		and panel.acknowledged_count() == 0
		and panel.count() == 3,
		"history.bounded_display_slice"
	) and ok

	# --- Per-profile isolation ---------------------------------------------
	var original_pref_exists := FileAccess.file_exists(Profile.PREFERENCE_PATH)
	var original_pref := Profile.load_preference() if original_pref_exists else ""
	var iso_a := "advisor_history_iso_a"
	var iso_b := "advisor_history_iso_b"
	var iso_a_path := str(Profile.profile_paths(iso_a).get("advisor_history", ""))
	var iso_b_path := str(Profile.profile_paths(iso_b).get("advisor_history", ""))
	_remove(iso_a_path)
	_remove(iso_b_path)
	panel.clear_history()
	Profile.save_preference(iso_a)
	panel.reload_history()
	panel.refresh(messages, context)
	ok = _check(
		Profile.active_profile() == iso_a
		and panel.history_path() == iso_a_path
		and panel.acknowledged_count() == 0
		and panel.history_count() == 0
		and panel.count() == 3
		and not FileAccess.file_exists(iso_a_path),
		"history.isolate_profile_a_start"
	) and ok
	panel.focus_first()
	_key(_world, KEY_A)
	var iso_a_loaded: Dictionary = AdvisorHistory.load_state(iso_a_path)
	ok = _check(
		FileAccess.file_exists(iso_a_path)
		and bool(iso_a_loaded.get("ok", false))
		and (iso_a_loaded.get("acknowledged", []) as Array) == [keys[0]]
		and not FileAccess.file_exists(iso_b_path),
		"history.isolate_profile_a_writes_only_a"
	) and ok
	Profile.save_preference(iso_b)
	panel.reload_history()
	panel.refresh(messages, context)
	ok = _check(
		Profile.active_profile() == iso_b
		and panel.history_path() == iso_b_path
		and panel.acknowledged_count() == 0
		and panel.history_count() == 0
		and panel.count() == 3
		and not FileAccess.file_exists(iso_b_path),
		"history.isolate_profile_b_clean"
	) and ok
	panel.focus_index(1)
	_key(_world, KEY_A)
	var iso_b_loaded: Dictionary = AdvisorHistory.load_state(iso_b_path)
	ok = _check(
		FileAccess.file_exists(iso_b_path)
		and bool(iso_b_loaded.get("ok", false))
		and (iso_b_loaded.get("acknowledged", []) as Array) == [keys[1]]
		and (AdvisorHistory.load_state(iso_a_path).get("acknowledged", []) as Array)
			== [keys[0]],
		"history.isolate_profile_b_writes_only_b"
	) and ok
	Profile.save_preference(iso_a)
	panel.reload_history()
	panel.refresh(messages, context)
	ok = _check(
		panel.history_path() == iso_a_path
		and panel.acknowledged_count() == 1
		and panel.is_acknowledged_key(keys[0])
		and not panel.is_acknowledged_key(keys[1])
		and panel.count() == 2
		and (AdvisorHistory.load_state(iso_b_path).get("acknowledged", []) as Array)
			== [keys[1]],
		"history.isolate_profile_a_restored"
	) and ok
	if original_pref_exists:
		Profile.save_preference(original_pref)
	else:
		_remove(Profile.PREFERENCE_PATH)
	panel.reload_history()
	panel.refresh(messages, context)
	_remove(iso_a_path)
	_remove(iso_b_path)
	ok = _check(
		Profile.active_profile() == Profile.DEFAULT_PROFILE
		and panel.history_path() == active_path
		and panel.acknowledged_count() == 0
		and panel.history_count() == 0,
		"history.isolate_restore_default"
	) and ok

	# --- Clear path (pad A on focusable clear) + focus restoration --------
	panel.reset_dismissals()
	_remove(active_path)
	panel.reload_history()
	panel.refresh(messages, context)
	panel.focus_first()
	_key(_world, KEY_A)
	panel.refresh(messages, context)
	_key(_world, KEY_X)
	var before_clear_loaded: Dictionary = AdvisorHistory.load_state(active_path)
	ok = _check(
		panel.acknowledged_count() == 1
		and panel.dismissed_count() == 1
		and panel.history_count() == 2
		and bool(before_clear_loaded.get("ok", false))
		and (before_clear_loaded.get("acknowledged", []) as Array).size() == 1,
		"history.clear_precondition"
	) and ok
	ok = _check(
		panel.focus_clear() and panel.has_clear_focus(),
		"history.clear_focus"
	) and ok
	_pad(_world, JOY_BUTTON_A)
	ok = _check(
		not FileAccess.file_exists(active_path)
		and panel.acknowledged_count() == 0
		and panel.dismissed_count() == 0
		and panel.hidden_count() == 0
		and panel.history_count() == 0
		and panel.count() == 3
		and panel.has_clear_focus()
		and panel.live_text().contains("cleared")
		and not panel.live_text().contains("!base.ui.")
		and panel.live_text().length() <= 80,
		"history.clear_removes_file_and_focus"
	) and ok

	# --- Photo mode refuses acknowledge/clear/pad and changes nothing ------
	panel.refresh(messages, context)
	panel.focus_first()
	_key(_world, KEY_A)
	var photo_ack_before: int = int(panel.acknowledged_count())
	var photo_hist_before: int = int(panel.history_count())
	var photo_bytes_before := FileAccess.get_file_as_string(active_path)
	if not _world.dashboard_visible:
		_key(_world, KEY_F1)
		_world._update_dashboard()
		panel.refresh(messages, context)
	var entered_photo: bool = _world._enter_photo_mode()
	var photo_refused := _check(
		entered_photo
		and not _world._acknowledge_focused_advisor()
		and not _world._clear_advisor_history()
		and not _world._dispatch_gamepad("rotate")
		and not _world._on_advisor_action_requested({
			"kind": "overlay", "overlay": "demand_hints", "code": "city.no_roads",
		})
		and FileAccess.get_file_as_string(active_path) == photo_bytes_before
		and panel.acknowledged_count() == photo_ack_before
		and panel.history_count() == photo_hist_before,
		"history.photo_refusal"
	)
	_world._exit_photo_mode()
	ok = photo_refused and _check(
		_world.dashboard_panel.visible and _world.dashboard_visible
		and _world.advisor_panel.visible,
		"history.photo_restore"
	) and ok

	# --- New City isolation clears persisted history/acks ------------------
	panel.refresh(messages, context)
	panel.focus_first()
	_key(_world, KEY_A)
	_world._reset_advisor_history_for_new_city()
	ok = _check(
		not FileAccess.file_exists(active_path)
		and panel.acknowledged_count() == 0
		and panel.dismissed_count() == 0
		and panel.history_count() == 0
		and panel.count() == 3,
		"history.new_city_isolation"
	) and ok

	# --- EN/DE labels, a11y bounds, live announcement, history persistence -
	_world.i18n.set_locale("en")
	panel.reset_dismissals()
	panel.refresh(messages, context)
	panel.focus_first()
	_key(_world, KEY_A)
	var i18n_ok := _check_i18n_snapshot(panel, "en")
	var title_en: String = str(panel.history_title_text())
	var summary_en: String = str(panel.history_summary_text())
	var clear_en: String = str(panel.clear_button_text())
	var ack_en: String = str(panel.ack_label())
	var history_row_en: String = str(panel.history_row_text(0))
	var live_en: String = str(panel.live_text())
	ok = _check(
		history_row_en != "" and not history_row_en.contains("!base.ui.")
		and live_en.contains("Acknowledged")
		and panel.history_row_a11y_name(0) != ""
		and _pseudo_length(panel.history_row_a11y_name(0)) <= A11Y_NAME_LIMIT
		and panel.history_row_a11y_description(0) != ""
		and panel.history_row_a11y_description(0).length() <= 160,
		"history.en_labels"
	) and ok
	_world.i18n.set_locale("de")
	panel.refresh(messages, context)
	i18n_ok = _check_i18n_snapshot(panel, "de") and i18n_ok
	panel.focus_first()
	_key(_world, KEY_A)
	var live_de: String = str(panel.live_text())
	ok = _check(
		panel.history_title_text() != title_en
		and panel.history_summary_text() != summary_en
		and panel.clear_button_text() != clear_en
		and panel.ack_label() != ack_en
		and panel.history_row_text(0) != history_row_en
		and not panel.history_row_text(0).contains("!base.ui.")
		and not panel.history_title_text().contains("!base.ui.")
		and live_de != live_en
		and live_de.contains("vorgemerkt")
		and not live_de.contains("!base.ui.")
		and live_de.length() <= 80
		and _pseudo_length(panel.history_row_text(0)) <= 160,
		"history.de_i18n"
	) and ok
	_world.i18n.set_locale("en")
	panel.clear_history()
	_world._update_dashboard()
	ok = _check(
		panel.history_title_text() == title_en
		and panel.clear_button_text() == clear_en
		and panel.ack_label() == ack_en
		and not FileAccess.file_exists(active_path),
		"history.restore_en_clean"
	) and ok

	for path in [
		temp_missing, temp_corrupt, temp_oversize, temp_prune, temp_bounds,
		iso_a_path, iso_b_path,
	]:
		_remove(path)
	_remove(active_path)
	return ok and i18n_ok



func _check_mute(panel) -> bool:
	var ok := true
	_world.i18n.set_locale("en")
	panel.reset_dismissals()
	panel.reset_history_for_new_city()
	var active_path := str(Profile.advisor_history_path())
	_remove(active_path)
	panel.reload_history()
	var messages := [
		_msg("city.vacant_homes", "warning"),
		_msg("city.budget_deficit", "warning"),
		_msg("city.no_roads", "warning"),
	]
	var context := _real_context(messages)
	panel.refresh(messages, context)
	var keys: Array[String] = []
	for index in panel.count():
		keys.append(panel.row_warning_key(index))
	ok = _check(
		panel.count() == 3 and keys.size() == 3
		and panel.muted_count() == 0
		and panel.mute_hint() != ""
		and not panel.mute_hint().contains("!base.ui.")
		and panel.mute_label() == panel.mute_hint()
		and panel.mute_button(0) != null and panel.mute_button(0).visible
		and panel.mute_button(0).focus_mode == Control.FOCUS_ALL
		and panel.row_text(0).contains(panel.mute_hint())
		and panel.row_mutable(0)
		and panel.muted_title_text() != ""
		and panel.muted_summary_text() != ""
		and panel.muted_empty_text() != ""
		and panel.unmute_all_button() != null and panel.unmute_all_button().visible
		and panel.unmute_all_button().focus_mode == Control.FOCUS_ALL
		and panel.unmute_all_button_text() != ""
		and panel.muted_visible_count() == 0
		and not panel.is_muted_empty_state()
		and not FileAccess.file_exists(active_path),
		"mute.labels_controls_missing"
	) and ok
	if keys.size() != 3:
		return false
	if not _check(panel.focus_first() and panel.focused_index() == 0, "mute.focus_initial"):
		return false

	# --- Keyboard M persists a stable-key mute separately from acks/history -
	var motion_before := MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	var before_checksums := _checksums(_world)
	_key(_world, KEY_M)
	MenuSettings.apply_reduced_motion(motion_before)
	var loaded_after: Dictionary = AdvisorHistory.load_state(active_path)
	var file_text := FileAccess.get_file_as_string(active_path) \
		if FileAccess.file_exists(active_path) else ""
	var last_mute: Dictionary = _world.last_advisor_mute()
	var en_title: String = str(_world.i18n.advisor_title("city.vacant_homes", ""))
	ok = _check(
		panel.count() == 2
		and panel.hidden_count() == 1
		and panel.muted_count() == 1
		and panel.is_muted_key(keys[0])
		and panel.acknowledged_count() == 0
		and panel.dismissed_count() == 0
		and panel.history_count() == 0
		and panel.has_row_focus() and panel.focused_index() == 0
		and panel.live_text().contains("Muted")
		and not panel.live_text().contains("!base.ui.")
		and panel.live_text().length() <= 80
		and bool(last_mute.get("ok", false))
		and bool(last_mute.get("persisted", false))
		and str(last_mute.get("key", "")) == keys[0]
		and int(last_mute.get("remaining", -1)) == 2
		and panel.muted_visible_count() == 1
		and panel.muted_row_key(0) == keys[0]
		and panel.muted_row_text(0).contains(str(_world.i18n.t("base.ui.advisor.muted.unmute")))
		and not panel.muted_row_text(0).contains("!base.ui.")
		and panel.muted_row_a11y_name(0) != ""
		and _pseudo_length(panel.muted_row_a11y_name(0)) <= A11Y_NAME_LIMIT
		and panel.muted_row_a11y_description(0) != ""
		and panel.muted_summary_text().contains("1")
		and FileAccess.file_exists(active_path)
		and not FileAccess.file_exists(active_path + ".tmp")
		and bool(loaded_after.get("ok", false))
		and (loaded_after.get("muted", []) as Array) == [keys[0]]
		and (loaded_after.get("acknowledged", []) as Array).is_empty()
		and (loaded_after.get("history", []) as Array).is_empty()
		and file_text.contains(keys[0])
		and file_text.contains("mute")
		and not file_text.contains(en_title)
		and panel.history_persist_status() == "ok"
		and _same_checksums(before_checksums, _checksums(_world)),
		"mute.keyboard_persist_file_readonly"
	) and ok
	panel.refresh(messages, context)
	ok = _check(
		panel.count() == 2 and panel.muted_count() == 1
		and panel.is_muted_key(keys[0])
		and panel.acknowledged_count() == 0 and panel.dismissed_count() == 0
		and panel.history_count() == 0,
		"mute.persists_while_active"
	) and ok

	# --- Fresh panel reloads persisted mutes -------------------------------
	var reloaded = panel.get_script().new()
	add_child(reloaded)
	reloaded.configure(_world.i18n)
	reloaded.refresh(messages, context)
	ok = _check(
		reloaded.history_path() == active_path
		and reloaded.history_load_status() == "ok"
		and reloaded.muted_count() == 1
		and reloaded.is_muted_key(keys[0])
		and reloaded.acknowledged_count() == 0 and reloaded.dismissed_count() == 0
		and reloaded.history_count() == 0
		and reloaded.count() == 2 and reloaded.muted_visible_count() == 1
		and reloaded.muted_row_text(0).contains("Unmute")
		and reloaded.unmute_all_button().focus_mode == Control.FOCUS_ALL
		and reloaded.live_region() != null
		and reloaded.live_region().accessibility_live == 1,
		"mute.reload_survives"
	) and ok
	remove_child(reloaded)
	reloaded.queue_free()

	# --- Mutes survive report absence and reapply on retrigger -------------
	panel.refresh(messages.slice(1), context)
	ok = _check(
		panel.muted_count() == 1
		and panel.is_muted_key(keys[0])
		and panel.count() == 2
		and (AdvisorHistory.load_state(active_path).get("muted", []) as Array) == [keys[0]],
		"mute.survives_report_absence"
	) and ok
	panel.refresh(messages, context)
	ok = _check(
		panel.count() == 2 and panel.is_muted_key(keys[0]),
		"mute.reapplies_when_retriggered"
	) and ok

	# --- Pad MISC5 (bindable delete/bulldoze) mutes focused warning --------
	if not _check(panel.focus_index(0) and panel.focused_index() == 0, "mute.pad_focus"):
		return false
	_pad(_world, JOY_BUTTON_MISC5)
	ok = _check(
		panel.count() == 1
		and panel.muted_count() == 2
		and panel.is_muted_key(keys[0]) and panel.is_muted_key(keys[1])
		and panel.focused_index() == 0 and panel.has_row_focus()
		and str(panel.row_info(0).get("code", "")) == "city.no_roads"
		and panel.acknowledged_count() == 0 and panel.dismissed_count() == 0
		and panel.history_count() == 0
		and str(_world.last_advisor_mute().get("key", "")) == keys[1]
		and bool(_world.last_advisor_mute().get("persisted", false)),
		"mute.pad_misc5"
	) and ok

	# --- Per-row Mute control, all-muted empty state, bounded list ---------
	panel.focus_first()
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	ok = _check(
		panel.has_ack_focus() and panel.focused_ack_index() == 0,
		"mute.pad_right_ack"
	) and ok
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	ok = _check(
		panel.has_mute_focus() and panel.focused_mute_index() == 0
		and panel.focused_index() == 0,
		"mute.pad_right_mute_control"
	) and ok
	_pad(_world, JOY_BUTTON_DPAD_LEFT)
	ok = _check(
		panel.has_ack_focus() and panel.focused_ack_index() == 0,
		"mute.pad_left_ack"
	) and ok
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_pad(_world, JOY_BUTTON_A)
	ok = _check(
		panel.count() == 0
		and panel.hidden_count() == 3
		and panel.muted_count() == 3
		and panel.is_muted_key(keys[2])
		and panel.is_muted_empty_state()
		and panel.empty_label_visible()
		and panel.empty_text() == str(_world.i18n.t("base.ui.advisor.mute_all_empty"))
		and panel.empty_text() != str(_world.i18n.t("base.ui.dashboard.body.no_advice"))
		and not panel.empty_text().contains("!base.ui.")
		and panel.muted_visible_count() == 3
		and panel.has_muted_control_focus()
		and panel.muted_control_position() == 0
		and panel.live_text().contains("Muted")
		and panel.live_text().length() <= 80
		and panel.acknowledged_count() == 0 and panel.dismissed_count() == 0
		and panel.history_count() == 0
		and not FileAccess.file_exists(active_path + ".tmp")
		and (AdvisorHistory.load_state(active_path).get("muted", []) as Array).size() == 3,
		"mute.all_muted_empty_state_pad_ui"
	) and ok

	# --- Per-warning Unmute re-shows the warning, keeps other mutes --------
	var unmute_key: String = panel.muted_row_key(0)
	_pad(_world, JOY_BUTTON_A)
	ok = _check(
		panel.muted_count() == 2
		and not panel.is_muted_key(unmute_key)
		and panel.count() == 1
		and panel.row_warning_key(0) == unmute_key
		and panel.muted_visible_count() == 2
		and panel.has_muted_control_focus()
		and not panel.is_muted_empty_state()
		and panel.live_text().contains("Unmuted")
		and not panel.live_text().contains("!base.ui.")
		and panel.live_text().length() <= 80
		and panel.acknowledged_count() == 0 and panel.dismissed_count() == 0
		and panel.history_count() == 0,
		"mute.per_row_unmute_pad"
	) and ok

	# --- Muted section pad ring -------------------------------------------
	panel.focus_muted_first()
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	ok = _check(panel.muted_control_position() == 1, "mute.pad_down_muted") and ok
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	ok = _check(
		panel.has_unmute_all_focus()
		and panel.muted_control_position() == panel.muted_visible_count(),
		"mute.pad_down_unmute_all"
	) and ok
	_pad(_world, JOY_BUTTON_DPAD_UP)
	ok = _check(panel.muted_control_position() == 1, "mute.pad_up_muted") and ok

	# --- Unmute all preserves saved acknowledgements and history -----------
	var active_key: String = panel.row_warning_key(0)
	panel.focus_first()
	_key(_world, KEY_A)
	ok = _check(
		panel.acknowledged_count() == 1
		and panel.is_acknowledged_key(active_key)
		and panel.count() == 0
		and panel.muted_count() == 2
		and panel.history_count() == 1
		and not panel.is_muted_empty_state(),
		"mute.ack_coexists"
	) and ok
	ok = _check(
		panel.focus_unmute_all() and panel.has_unmute_all_focus(),
		"mute.unmute_all_focus"
	) and ok
	_pad(_world, JOY_BUTTON_A)
	var unmute_loaded: Dictionary = AdvisorHistory.load_state(active_path)
	ok = _check(
		panel.muted_count() == 0
		and not panel.is_muted_key(keys[0]) and not panel.is_muted_key(keys[1])
		and not panel.is_muted_key(keys[2])
		and panel.acknowledged_count() == 1
		and panel.is_acknowledged_key(active_key)
		and panel.history_count() == 1
		and panel.count() == 2
		and panel.live_text().contains("unmuted")
		and panel.history_persist_status() == "ok"
		and bool(unmute_loaded.get("ok", false))
		and (unmute_loaded.get("acknowledged", []) as Array) == [active_key]
		and (unmute_loaded.get("muted", []) as Array).is_empty()
		and (unmute_loaded.get("history", []) as Array).size() == 1
		and bool(_world.last_advisor_unmute_all().get("ok", false))
		and bool(_world.last_advisor_unmute_all().get("persisted", false))
		and int(_world.last_advisor_unmute_all().get("count", 0)) == 2
		and panel.has_unmute_all_focus(),
		"mute.unmute_all_preserves_ack_history"
	) and ok

	# --- Clear history resets mutes too ------------------------------------
	panel.focus_first()
	_key(_world, KEY_M)
	ok = _check(
		panel.muted_count() == 1
		and panel.count() == 1
		and panel.acknowledged_count() == 1
		and panel.history_count() == 1,
		"mute.clear_precondition"
	) and ok
	ok = _check(panel.focus_clear() and panel.has_clear_focus(), "mute.clear_focus") and ok
	_pad(_world, JOY_BUTTON_A)
	ok = _check(
		not FileAccess.file_exists(active_path)
		and panel.muted_count() == 0
		and panel.acknowledged_count() == 0
		and panel.dismissed_count() == 0
		and panel.history_count() == 0
		and panel.count() == 3
		and panel.has_clear_focus()
		and panel.live_text().contains("cleared"),
		"mute.clear_history_resets_mutes"
	) and ok

	# --- Profile isolation for mutes ---------------------------------------
	var original_pref_exists := FileAccess.file_exists(Profile.PREFERENCE_PATH)
	var original_pref := Profile.load_preference() if original_pref_exists else ""
	var iso_a := "advisor_mute_iso_a"
	var iso_b := "advisor_mute_iso_b"
	var iso_a_path := str(Profile.profile_paths(iso_a).get("advisor_history", ""))
	var iso_b_path := str(Profile.profile_paths(iso_b).get("advisor_history", ""))
	_remove(iso_a_path)
	_remove(iso_b_path)
	panel.clear_history()
	Profile.save_preference(iso_a)
	panel.reload_history()
	panel.refresh(messages, context)
	panel.focus_first()
	_key(_world, KEY_M)
	var iso_a_loaded: Dictionary = AdvisorHistory.load_state(iso_a_path)
	ok = _check(
		Profile.active_profile() == iso_a
		and panel.history_path() == iso_a_path
		and panel.muted_count() == 1
		and panel.is_muted_key(keys[0])
		and FileAccess.file_exists(iso_a_path)
		and bool(iso_a_loaded.get("ok", false))
		and (iso_a_loaded.get("muted", []) as Array) == [keys[0]]
		and (iso_a_loaded.get("acknowledged", []) as Array).is_empty()
		and not FileAccess.file_exists(iso_b_path),
		"mute.isolate_profile_a"
	) and ok
	Profile.save_preference(iso_b)
	panel.reload_history()
	panel.refresh(messages, context)
	ok = _check(
		Profile.active_profile() == iso_b
		and panel.history_path() == iso_b_path
		and panel.muted_count() == 0
		and panel.count() == 3
		and not FileAccess.file_exists(iso_b_path),
		"mute.isolate_profile_b_clean"
	) and ok
	panel.focus_index(1)
	_key(_world, KEY_M)
	var iso_b_loaded: Dictionary = AdvisorHistory.load_state(iso_b_path)
	ok = _check(
		bool(iso_b_loaded.get("ok", false))
		and (iso_b_loaded.get("muted", []) as Array) == [keys[1]]
		and (AdvisorHistory.load_state(iso_a_path).get("muted", []) as Array) == [keys[0]]
		and panel.count() == 2
		and panel.is_muted_key(keys[1])
		and not panel.is_muted_key(keys[0]),
		"mute.isolate_profile_b_writes_only_b"
	) and ok
	Profile.save_preference(iso_a)
	panel.reload_history()
	panel.refresh(messages, context)
	ok = _check(
		panel.muted_count() == 1
		and panel.is_muted_key(keys[0])
		and not panel.is_muted_key(keys[1])
		and panel.count() == 2,
		"mute.isolate_profile_a_restored"
	) and ok
	if original_pref_exists:
		Profile.save_preference(original_pref)
	else:
		_remove(Profile.PREFERENCE_PATH)
	panel.reload_history()
	panel.refresh(messages, context)
	_remove(iso_a_path)
	_remove(iso_b_path)
	ok = _check(
		Profile.active_profile() == Profile.DEFAULT_PROFILE
		and panel.history_path() == active_path
		and panel.muted_count() == 0
		and panel.acknowledged_count() == 0
		and panel.history_count() == 0
		and panel.count() == 3,
		"mute.isolate_restore_default"
	) and ok

	# --- v1 compatibility, corrupt/unknown sanitize, cap 64, display slice --
	var temp_v1 := "user://advisor_mute_v1_smoke.cfg"
	var temp_mutes := "user://advisor_mute_prune_smoke.cfg"
	var temp_bounds := "user://advisor_mute_bounds_smoke.cfg"
	for path in [temp_v1, temp_mutes, temp_bounds]:
		_remove(path)
	var v1 := ConfigFile.new()
	v1.set_value("advisor", "version", 1)
	v1.set_value("advisor", "ack_count", 1)
	v1.set_value("advisor", "ack_0", keys[0])
	v1.set_value("advisor", "history_count", 1)
	v1.set_value("advisor", "history_action_0", "ack")
	v1.set_value("advisor", "history_key_0", keys[0])
	ok = _check(v1.save(temp_v1) == OK, "mute.v1_fixture") and ok
	var v1_loaded: Dictionary = AdvisorHistory.load_state(temp_v1)
	ok = _check(
		bool(v1_loaded.get("ok", false))
		and (v1_loaded.get("acknowledged", []) as Array) == [keys[0]]
		and (v1_loaded.get("muted", []) as Array).is_empty()
		and (v1_loaded.get("history", []) as Array).size() == 1,
		"mute.v1_file_compatible"
	) and ok
	var prune := ConfigFile.new()
	prune.set_value("advisor", "version", 1)
	prune.set_value("advisor", "ack_count", 0)
	prune.set_value("advisor", "mute_count", 6)
	prune.set_value("advisor", "mute_0", keys[0])
	prune.set_value("advisor", "mute_1", "city.unknown|warning|overlay:foo")
	prune.set_value("advisor", "mute_2", "city.vacant_homes|bogus|overlay:foo")
	prune.set_value("advisor", "mute_3", keys[0])
	prune.set_value("advisor", "mute_4", "not a key")
	prune.set_value("advisor", "mute_5", keys[1])
	prune.set_value("advisor", "history_count", 0)
	ok = _check(prune.save(temp_mutes) == OK, "mute.prune_fixture") and ok
	var pruned: Dictionary = AdvisorHistory.load_state(temp_mutes)
	ok = _check(
		bool(pruned.get("ok", false))
		and (pruned.get("muted", []) as Array) == [keys[0], keys[1]],
		"mute.prune_unknown_duplicates"
	) and ok
	var corrupt_mute := ConfigFile.new()
	corrupt_mute.set_value("advisor", "version", 1)
	corrupt_mute.set_value("advisor", "ack_count", 0)
	corrupt_mute.set_value("advisor", "history_count", 0)
	corrupt_mute.set_value("advisor", "mute_count", "bogus")
	corrupt_mute.set_value("advisor", "mute_0", keys[0])
	ok = _check(corrupt_mute.save(temp_mutes) == OK, "mute.corrupt_count_fixture") and ok
	var corrupt_loaded: Dictionary = AdvisorHistory.load_state(temp_mutes)
	ok = _check(
		bool(corrupt_loaded.get("ok", false))
		and (corrupt_loaded.get("muted", []) as Array).is_empty(),
		"mute.corrupt_count_sanitized"
	) and ok
	var many_mutes: Array = []
	for index in 80:
		many_mutes.append("city.vacant_homes|warning|focus_placement:%d" % (index + 1))
	var bounds_saved: Dictionary = AdvisorHistory.save_state([], [], temp_bounds, many_mutes)
	var bounds_loaded: Dictionary = AdvisorHistory.load_state(temp_bounds)
	var bounded_mutes: Array = bounds_loaded.get("muted", [])
	ok = _check(
		bool(bounds_saved.get("ok", false))
		and int(bounds_saved.get("muted_count", 0)) == AdvisorHistory.MAX_MUTED
		and int(bounds_saved.get("acknowledged_count", -1)) == 0
		and int(bounds_saved.get("history_count", -1)) == 0
		and bool(bounds_loaded.get("ok", false))
		and bounded_mutes.size() == 64
		and str(bounded_mutes[0]) == "city.vacant_homes|warning|focus_placement:1"
		and str(bounded_mutes[63]) == "city.vacant_homes|warning|focus_placement:64",
		"mute.bounded_cap_64"
	) and ok
	var six_mutes: Array = [
		keys[0], keys[1], keys[2],
		"city.no_roads|warning|overlay:mut1",
		"city.no_roads|warning|overlay:mut2",
		"city.no_roads|warning|overlay:mut3",
	]
	AdvisorHistory.save_state([], [], active_path, six_mutes)
	panel.reload_history()
	panel.refresh(messages, context)
	ok = _check(
		panel.muted_count() == 6
		and panel.muted_visible_count() == panel.MAX_MUTED_ROWS
		and panel.muted_row_button(panel.MAX_MUTED_ROWS) == null
		and panel.muted_summary_text().contains("6")
		and panel.count() == 0
		and panel.is_muted_empty_state(),
		"mute.bounded_display_slice"
	) and ok

	# --- Photo mode refuses mute/unmute-all and changes nothing -------------
	panel.clear_history()
	panel.refresh(messages, context)
	panel.focus_first()
	_key(_world, KEY_M)
	var photo_mutes_before: int = int(panel.muted_count())
	var photo_bytes_before := FileAccess.get_file_as_string(active_path)
	if not _world.dashboard_visible:
		_key(_world, KEY_F1)
		_world._update_dashboard()
		panel.refresh(messages, context)
	var entered_photo: bool = _world._enter_photo_mode()
	var photo_refused := _check(
		entered_photo
		and not _world._mute_focused_advisor()
		and not _world._unmute_all_advisor()
		and not _world._dispatch_gamepad("bulldoze")
		and FileAccess.get_file_as_string(active_path) == photo_bytes_before
		and panel.muted_count() == photo_mutes_before
		and panel.acknowledged_count() == 0,
		"mute.photo_refusal"
	)
	_world._exit_photo_mode()
	ok = photo_refused and _check(
		_world.dashboard_panel.visible and _world.dashboard_visible
		and _world.advisor_panel.visible,
		"mute.photo_restore"
	) and ok

	# --- New City clears persisted mutes -----------------------------------
	panel.refresh(messages, context)
	panel.focus_first()
	_key(_world, KEY_M)
	ok = _check(panel.muted_count() >= 1, "mute.new_city_precondition") and ok
	_world._reset_advisor_history_for_new_city()
	ok = _check(
		not FileAccess.file_exists(active_path)
		and panel.muted_count() == 0
		and panel.acknowledged_count() == 0
		and panel.dismissed_count() == 0
		and panel.history_count() == 0
		and panel.count() == 3,
		"mute.new_city_reset"
	) and ok

	# --- EN/DE labels, muted rows, all-muted empty state, a11y bounds ------
	_world.i18n.set_locale("en")
	panel.reset_dismissals()
	panel.refresh(messages, context)
	panel.focus_first()
	_key(_world, KEY_M)
	var i18n_ok := _check_i18n_snapshot(panel, "en")
	var hint_en: String = str(panel.hint_text())
	var mute_en: String = str(panel.mute_hint())
	var muted_title_en: String = str(panel.muted_title_text())
	var muted_summary_en: String = str(panel.muted_summary_text())
	var muted_row_en: String = str(panel.muted_row_text(0))
	var live_mute_en: String = str(panel.live_text())
	ok = _check(
		panel.muted_row_a11y_name(0) != ""
		and _pseudo_length(panel.muted_row_a11y_name(0)) <= A11Y_NAME_LIMIT
		and panel.muted_row_a11y_description(0) != ""
		and panel.muted_row_a11y_description(0).length() <= 160
		and panel.muted_row_a11y_description(0).contains(keys[0])
		and live_mute_en.contains("Muted") and live_mute_en.length() <= 80
		and muted_row_en.contains(str(_world.i18n.t("base.ui.advisor.muted.unmute")))
		and not muted_row_en.contains("!base.ui."),
		"mute.en_labels"
	) and ok
	_key(_world, KEY_M)
	_key(_world, KEY_M)
	var empty_en: String = str(panel.empty_text())
	ok = _check(
		panel.is_muted_empty_state()
		and panel.muted_count() == 3
		and empty_en == str(_world.i18n.t("base.ui.advisor.mute_all_empty"))
		and not empty_en.contains("!base.ui.")
		and panel.live_text().length() <= 80,
		"mute.en_all_muted_empty"
	) and ok
	_world.i18n.set_locale("de")
	panel.refresh(messages, context)
	i18n_ok = _check_i18n_snapshot(panel, "de") and i18n_ok
	ok = _check(
		panel.hint_text() != hint_en
		and panel.mute_hint() != mute_en
		and panel.muted_title_text() != muted_title_en
		and panel.muted_summary_text() != muted_summary_en
		and panel.muted_row_text(0) != muted_row_en
		and panel.empty_text() != empty_en
		and not panel.hint_text().contains("!base.ui.")
		and not panel.muted_row_text(0).contains("!base.ui.")
		and not panel.empty_text().contains("!base.ui.")
		and _pseudo_length(panel.muted_row_a11y_name(0)) <= A11Y_NAME_LIMIT,
		"mute.de_i18n_differs"
	) and ok
	if panel.focus_muted_first():
		_pad(_world, JOY_BUTTON_A)
		var live_de: String = str(panel.live_text())
		ok = _check(
			live_de != live_mute_en
			and not live_de.contains("!base.ui.")
			and live_de.length() <= 80,
			"mute.de_unmute_live"
		) and ok
	_world.i18n.set_locale("en")
	panel.clear_history()
	_world._update_dashboard()
	ok = _check(
		panel.hint_text() == hint_en
		and panel.mute_hint() == mute_en
		and panel.muted_title_text() == muted_title_en
		and panel.clear_button_text() != ""
		and panel.muted_count() == 0
		and not FileAccess.file_exists(active_path),
		"mute.restore_en_clean"
	) and ok

	for path in [temp_v1, temp_mutes, temp_bounds, iso_a_path, iso_b_path]:
		_remove(path)
	_remove(active_path)
	return ok and i18n_ok


func _check_real_rows(panel) -> bool:
	var advice: Dictionary = _world.core.city_advisor(SEED)
	var messages: Array = advice.get("messages", [])
	var expected := mini(messages.size(), 12)
	var ok := _check(
		expected >= 1 and panel.count() == expected and panel.visible,
		"rows.count_matches_advisor"
	)
	ok = _check(panel.title_text() != "" and panel.hint_text() != "", "rows.labels") and ok
	for index in panel.count():
		var info: Dictionary = panel.row_info(index)
		var code := str(info.get("code", ""))
		var title := str(info.get("title", ""))
		var button: Button = panel.row_button(index)
		var row_ok := _check(
			button != null and button.visible and button.focus_mode == Control.FOCUS_ALL
			and not code.is_empty() and not title.is_empty()
			and panel.row_text(index).contains(title)
			and not panel.row_text(index).contains("!base.ui.")
			and panel.row_text(index).contains(str(info.get("action_label", "")))
			and panel.row_a11y_name(index) != ""
			and _pseudo_length(panel.row_a11y_name(index)) <= A11Y_NAME_LIMIT,
			"rows.row_%d_%s" % [index, code]
		)
		ok = ok and row_ok
	ok = _check(
		panel.live_region() != null
		and panel.live_region().accessibility_live == 1
		and _pseudo_length(panel.live_region().accessibility_description) <= A11Y_NAME_LIMIT,
		"rows.live"
	) and ok
	return ok


func _check_mapping(panel) -> bool:
	var context := {
		"focus": Vector2.ZERO,
		"placements": [
			{"id": 1, "center": PackedFloat32Array([10.0, 0.0, 0.0]), "job_slots": 0, "resident_capacity": 4},
			{"id": 2, "center": PackedFloat32Array([0.0, 0.0, 10.0]), "job_slots": 3, "resident_capacity": 0},
			{"id": 3, "center": PackedFloat32Array([0.0, 0.0, -10.0]), "job_slots": 3, "resident_capacity": 0},
			{"id": 4, "center": PackedFloat32Array([-10.0, 0.0, 0.0]), "job_slots": 0, "resident_capacity": 4},
			{"id": 6, "center": PackedFloat32Array([5.0, 0.0, 5.0]), "job_slots": 0, "resident_capacity": 0},
			{"id": 7, "center": PackedFloat32Array([2.0, 0.0, 0.0]), "job_slots": 0, "resident_capacity": 0},
		],
		"construction_sites": [
			{"id": 6, "complete": false, "stall_reason": "crew"},
			{"id": 7, "complete": false, "stall_reason": ""},
		],
		"utility_sites": [
			{"placement_id": 8, "kind": "water", "center_x": 10.0, "center_z": 0.0},
			{"placement_id": 5, "kind": "water", "center_x": -10.0, "center_z": 0.0},
		],
		"service_sites": [
			{"placement_id": 11, "kind": "school", "center_x": 0.0, "center_z": 4.0},
			{"placement_id": 12, "kind": "clinic", "center_x": 0.0, "center_z": -4.0},
		],
		"industry_sites": [
			{"placement_id": 14, "kind": "farm", "center_x": 2.0, "center_z": 0.0},
			{"placement_id": 13, "kind": "hunt", "center_x": -8.0, "center_z": 0.0},
		],
	}
	var batch_a := [
		_msg("city.food_shortage", "critical"),
		_msg("city.water_shortage", "critical"),
		_msg("city.power_shortage", "warning"),
		_msg("city.school_shortage", "critical"),
		_msg("city.clinic_shortage", "warning"),
		_msg("city.fire_shortage", "critical"),
		_msg("city.police_shortage", "warning"),
		_msg("city.budget_deficit", "warning"),
		_msg("city.bankrupt", "critical"),
		_msg("city.debt", "info"),
		_msg("city.unemployment", "warning"),
		_msg("city.vacant_homes", "warning"),
	]
	panel.refresh(batch_a, context)
	var ok := _check(panel.count() == 12, "map.count")
	ok = _expect_target(panel, 0, "focus_placement", "placement_id", 14, "map.food_site") and ok
	ok = _expect_target(panel, 1, "focus_placement", "placement_id", 5, "map.water_tie_lower_id") and ok
	ok = _expect_target(panel, 2, "overlay", "overlay", "utility_lines", "map.power_fallback") and ok
	ok = _expect_target(panel, 3, "focus_placement", "placement_id", 11, "map.school_site") and ok
	ok = _expect_target(panel, 4, "focus_placement", "placement_id", 12, "map.clinic_site") and ok
	ok = _expect_target(panel, 5, "overlay", "overlay", "service_overlay", "map.fire_fallback") and ok
	ok = _expect_target(panel, 6, "overlay", "overlay", "service_overlay", "map.police_fallback") and ok
	ok = _expect_target(panel, 7, "budget_row", "row", "resident_tax", "map.deficit_budget") and ok
	ok = _expect_target(panel, 8, "budget_row", "row", "loan_service", "map.bankrupt_budget") and ok
	ok = _expect_target(panel, 9, "budget_row", "row", "loan_service", "map.debt_budget") and ok
	ok = _expect_target(panel, 10, "focus_placement", "placement_id", 2, "map.job_tie_lower_id") and ok
	ok = _expect_target(panel, 11, "focus_placement", "placement_id", 1, "map.home_tie_lower_id") and ok

	var batch_b := [
		_msg("city.no_residents", "info"),
		_msg("city.unhappy", "warning"),
		_msg("city.long_commutes", "warning"),
		_msg("city.traffic_disconnected", "warning"),
		_msg("city.no_roads", "warning"),
		_msg("city.construction_stalled", "warning"),
		_msg("city.construction_active", "info"),
		_msg("city.healthy", "info"),
		_msg("city.services_healthy", "info"),
		_msg("city.quiet", "info"),
		_msg("city.unknown", "info"),
	]
	panel.refresh(batch_b, context)
	ok = _check(panel.count() == batch_b.size(), "map.batch_b_count") and ok
	ok = _expect_target(panel, 0, "focus_placement", "placement_id", 1, "map.no_residents_home") and ok
	ok = _expect_target(panel, 1, "panel", "panel", "land_value", "map.unhappy_panel") and ok
	ok = _expect_target(panel, 2, "overlay", "overlay", "traffic_overlay", "map.long_commutes") and ok
	ok = _expect_target(panel, 3, "overlay", "overlay", "traffic_overlay", "map.traffic_disconnected") and ok
	ok = _expect_target(panel, 4, "overlay", "overlay", "demand_hints", "map.no_roads") and ok
	ok = _expect_target(panel, 5, "focus_placement", "placement_id", 6, "map.stalled_site") and ok
	ok = _expect_target(panel, 6, "focus_placement", "placement_id", 7, "map.active_site") and ok
	for index in range(7, panel.count()):
		ok = _expect_missing(panel, index, "map.missing_%d" % index) and ok
	return ok


func _check_missing(panel) -> bool:
	var context := {
		"focus": Vector2.ZERO,
		"placements": [],
		"construction_sites": [],
		"utility_sites": [],
		"service_sites": [],
		"industry_sites": [],
	}
	panel.refresh([
		_msg("city.food_shortage", "critical"),
		_msg("city.healthy", "info"),
	], context)
	var ok := _expect_missing(panel, 0, "missing.food_no_site")
	ok = _expect_missing(panel, 1, "missing.healthy") and ok
	panel.focus_first()
	panel.move_focus(1)
	var before := _checksums(_world)
	var activated: bool = panel.activate_focused()
	ok = _check(
		not activated
		and _world.service_coverage_visible == false
		and (_world.demand_hints == null or not _world.demand_hints.is_enabled())
		and _same_checksums(before, _checksums(_world)),
		"missing.activation_noop"
	) and ok
	return ok


func _check_i18n(panel) -> bool:
	var ok := _check_i18n_snapshot(panel, "en")
	var en_title: String = panel.title_text()
	var en_hint: String = panel.hint_text()
	var en_row: String = panel.row_text(0)
	_world.i18n.set_locale("de")
	_world._update_dashboard()
	ok = _check_i18n_snapshot(panel, "de") and ok
	var de_ok := _check(
		panel.title_text() != en_title
		and panel.hint_text() != en_hint
		and panel.row_text(0) != en_row
		and not panel.row_text(0).contains("!base.ui.")
		and not panel.title_text().contains("!base.ui."),
		"i18n.de_differs"
	)
	ok = de_ok and ok
	_world.i18n.set_locale("en")
	_world._update_dashboard()
	ok = _check(
		panel.title_text() == en_title and panel.hint_text() == en_hint and panel.row_text(0) == en_row,
		"i18n.en_restore"
	) and ok
	return ok


func _check_i18n_snapshot(panel, locale: String) -> bool:
	var ok := true
	var names: Array[String] = [
		panel.title_text(),
		panel.hint_text(),
		panel.live_region().accessibility_description,
	]
	for index in panel.count():
		names.append(panel.row_a11y_name(index))
		var desc: String = panel.row_a11y_description(index)
		if desc.is_empty() or desc.contains("!base.ui.") or desc.length() > 160:
			ok = false
			_failures.append("i18n.%s.row_desc_%d" % [locale, index])
	for name_text in names:
		if name_text.is_empty() or name_text.contains("!base.ui."):
			ok = false
			_failures.append("i18n.%s.name_empty" % locale)
		if _pseudo_length(name_text) > A11Y_NAME_LIMIT:
			ok = false
			_failures.append("i18n.%s.name_bound" % locale)
	var snapshot: Dictionary = panel.accessibility_snapshot()
	if str(snapshot.get("live", "")) != "polite":
		ok = false
		_failures.append("i18n.%s.live_polite" % locale)
	for key in snapshot.get("entries", {}).keys():
		var entry: Dictionary = snapshot["entries"][key]
		var entry_name := str(entry.get("name", ""))
		if entry_name.is_empty() or entry_name.contains("!base.ui."):
			ok = false
			_failures.append("i18n.%s.entry_%s" % [locale, key])
		if _pseudo_length(entry_name) > A11Y_NAME_LIMIT:
			ok = false
			_failures.append("i18n.%s.entry_bound_%s" % [locale, key])
	_checks += 1
	return ok


func _activate_code(panel, code: String, severity: String, keep_dashboard_focus: bool) -> bool:
	# Refresh synthetic one-row model with the same real read-only context, then
	# activate through pad A so the full input path is exercised.
	_world._update_dashboard()
	var messages := [_msg(code, severity)]
	panel.refresh(messages, _real_context(messages))
	if not _check(panel.count() == 1 and panel.row_enabled(0), "activate.enabled_%s" % code):
		return false
	if not _check(panel.focus_first(), "activate.focus_%s" % code):
		return false
	_pad(_world, JOY_BUTTON_A)
	var ok := bool(_world.last_advisor_action().get("ok", false))
	if keep_dashboard_focus and _world.dashboard_visible \
			and not panel.has_row_focus() and panel.row_button(0) != null:
		# The overlay action itself never moves focus.
		ok = ok and panel.has_row_focus()
	return _check(ok, "activate.ok_%s" % code)


func _real_context(messages: Array) -> Dictionary:
	var utilities: Dictionary = _world.core.utilities_state()
	var services: Dictionary = _world.core.services_state()
	var industry: Dictionary = _world.core.industry_state()
	return _world._advisor_action_context(messages, utilities, services, industry)


func _expect_target(panel, index: int, kind: String, key: String, expected, label: String) -> bool:
	if not _check(panel.row_enabled(index), label + ".enabled"):
		return false
	var target: Dictionary = panel.row_target(index)
	var actual = target.get(key, null)
	var ok := _check(
		str(target.get("kind", "")) == kind and actual == expected
		and panel.row_disabled_reason(index).is_empty(),
		label
	)
	return ok


func _expect_missing(panel, index: int, label: String) -> bool:
	return _check(
		not panel.row_enabled(index)
		and panel.row_disabled_reason(index) == "—"
		and panel.row_action_label(index) == "—"
		and panel.row_text(index).contains("—")
		and panel.row_target(index).is_empty(),
		label
	)


func _msg(code: String, severity: String) -> Dictionary:
	return {
		"code": code,
		"severity": severity,
		"title": code,
		"detail": "detail " + code,
		"params": {},
	}


func _ensure_city() -> bool:
	_world._refresh_starter_order()
	var home := _place_starter("base:cottage", 169.0, 125.0)
	var workshop := _place_starter("base:workshop", 195.0, 139.0)
	if not _check(home >= 0 and workshop >= 0, "fixture.place"):
		return false
	_home_id = home
	_work_id = workshop
	if not _check(_advance_until_complete([home, workshop]), "fixture.complete"):
		return false
	for _step in 12:
		if int(_world.core.city_summary().get("population", 0)) > 0:
			break
		_world.core.population_tick(SEED, 120.0)
	return _check(int(_world.core.city_summary().get("population", 0)) > 0, "fixture.residents")


func _add_farm() -> int:
	var added: Dictionary = _world.core.industry_add_site(SEED, _work_id, "farm")
	if not bool(added.get("ok", false)):
		return -1
	return _work_id


func _place_starter(kind: String, x: float, z: float) -> int:
	var index: int = _world.starter_ids.find(kind)
	if index < 0:
		return -1
	if not _world._select_starter(index, false):
		return -1
	var spot := _find_spot(x, z)
	_world.target_x = spot.x
	_world.target_z = spot.y
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if not _world.preview_valid:
		return -1
	if not _world._place_at_target():
		return -1
	return _newest_id()


func _find_spot(x: float, z: float) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP)
				var probe: Dictionary = _world.core.world_validate_placement(
					SEED, _world.blueprint_path, candidate.x, candidate.y, 0
				)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(x, z)


func _newest_id() -> int:
	var best := -1
	var state = _world.core.world_placements()
	if typeof(state) != TYPE_DICTIONARY:
		return best
	for placement in (state as Dictionary).get("placements", []):
		if placement is Dictionary:
			best = maxi(best, int(placement.get("id", -1)))
	return best


func _all_complete(ids: Array) -> bool:
	var sites := {}
	var state: Dictionary = _world.core.construction_sites()
	for site in state.get("sites", []):
		if site is Dictionary:
			sites[int(site.get("id", -1))] = site
	for raw_id in ids:
		var site: Dictionary = sites.get(int(raw_id), {})
		if site.is_empty() or not bool(site.get("complete", false)):
			return false
	return true


func _advance_until_complete(ids: Array) -> bool:
	for _call in MAX_COMPLETE_CALLS:
		if _all_complete(ids):
			return true
		_world._advance_construction(ADVANCE_STEP, true)
	return _all_complete(ids)


func _placement_center(id: int) -> PackedFloat32Array:
	var state: Dictionary = _world.core.world_placements()
	for placement in state.get("placements", []):
		if placement is Dictionary and int(placement.get("id", -1)) == id:
			return placement.get("center", PackedFloat32Array())
	return PackedFloat32Array()


func _center_close(camera_target: Vector3, center: PackedFloat32Array) -> bool:
	if center.size() != 3:
		return false
	return camera_target.distance_to(Vector3(center[0], center[1], center[2])) <= 0.002


func _checksums(world) -> Dictionary:
	return {
		"world": str(world.core.world_placement_checksum()),
		"construction": str(world.core.construction_sites().get("checksum", "")),
		"population": str(world.core.population_state().get("checksum", "")),
		"economy": str(world.core.economy_checksum()),
		"roads": str(world.core.road_checksum()),
		"utilities": str(world.core.utilities_checksum()),
		"services": str(world.core.services_checksum()),
		"industry": str(world.core.industry_state().get("checksum", "")),
		"settlements": str(world.core.settlements().get("checksum", "")),
		"policies": str(world.core.district_policies_state(SEED).get("checksum", "")),
		"zones": str(world.core.zone_state(SEED).get("checksum", "")),
		"land_value": str(world.core.land_value_state().get("checksum", "")),
	}


func _same_checksums(before: Dictionary, after: Dictionary) -> bool:
	for key in before.keys():
		if str(before.get(key, "")) != str(after.get(key, "")):
			return false
	return true


func _save_world_snapshot(tag: String) -> void:
	var result: Dictionary = _world.core.world_save(ProjectSettings.globalize_path(SAVE_PATH))
	_check(bool(result.get("ok", false)), "readonly.save_%s" % tag)


func _saved_text() -> String:
	if not FileAccess.file_exists(SAVE_PATH):
		return ""
	return FileAccess.get_file_as_string(SAVE_PATH)


func _key(world, code: int, shift: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.shift_pressed = shift
	world._unhandled_input(event)


func _pad(world, button: int) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	world._input(event)


func _remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _report() -> void:
	if _failures.is_empty():
		print(
			"ADVISOR_ACTIONS status=ok checks=%d rows=1 act=1 focus=1 missing=1 readonly=1 pad=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Advisor actions smoke failed: " + ", ".join(_failures))
	print("ADVISOR_ACTIONS status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
