extends Node3D

## Headless contract for the F1 Maintenance batch repair workflow
## (docs/100 B-83, docs/101).
##
## Boots the real world scene, completes two acceptance houses, leaves a third
## site under construction, and ages the save to 20 years. Covered:
##   preview - read-only preview reports the two damaged houses, their unique
##             ids, the summed single-repair cost, and the under-construction
##             skip; no placement/construction/economy/save byte moves
##   count   - two eligible buildings are shown in the F1 Maintenance section
##   confirm - Repair all opens a Cancel-default inline confirmation naming the
##             exact count and cost; confirming calls the batch bridge once,
##             charges once, restores both conditions and anchors, refreshes
##             the dashboard/HUD, and announces through toast + live region
##   charge  - the charged total equals the previewed total and the balance
##             moves by exactly that amount
##   atomic  - an unaffordable batch and a zero-eligible batch refuse with the
##             existing code and leave placements, treasury, and save unchanged
##   funds   - the preview names insufficient_funds, disables the action, and
##             shows the localized reason until the treasury can pay
##   persist - repaired conditions and anchors survive save/load; a repeat
##             plan is empty
##   cancel  - Cancel, Esc, and B close the inline confirmation without
##             mutation, keep the dashboard open, and restore Repair all focus
##   pad     - pad focus reaches the section, A opens confirm defaulting to
##             Cancel, Left/Right switches buttons, B cancels, and A confirms
##   i18n    - EN/DE labels and localized numbers differ; pseudo-expanded
##             labels and a11y names stay within 120 characters
##
## Prints one stable line:
##   REPAIR_ALL status=ok checks=<n> preview=1 count=2 confirm=1 charge=1 atomic=1 funds=1 persist=1 cancel=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const BUILDING_NAME := "Acceptance House"
const SPOT_STEP := 8.0
const SPOT_RINGS := 18
const AGED_DAYS := 20.0 * 365.0
const A11Y_NAME_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const MAINTENANCE_KEYS := [
	"base.ui.maintenance.title",
	"base.ui.maintenance.a11y.title",
	"base.ui.maintenance.eligible",
	"base.ui.maintenance.cost",
	"base.ui.maintenance.skips",
	"base.ui.maintenance.button",
	"base.ui.maintenance.button_idle",
	"base.ui.maintenance.confirm",
	"base.ui.maintenance.confirm_button",
	"base.ui.maintenance.cancel_button",
	"base.ui.maintenance.a11y.button",
	"base.ui.maintenance.a11y.button_idle",
	"base.ui.maintenance.a11y.confirm",
	"base.ui.maintenance.a11y.cancel",
	"base.ui.maintenance.a11y.description",
	"base.ui.maintenance.reason.insufficient_funds",
	"base.ui.maintenance.reason.at_full_condition",
	"base.ui.maintenance.reason.not_complete",
	"base.ui.maintenance.reason.treasury_closed",
	"base.ui.maintenance.reason.no_world",
	"base.ui.maintenance.reason.unknown",
	"base.ui.maintenance.unavailable",
	"base.ui.maintenance.done",
	"base.ui.maintenance.failed",
]

var _world
var _checks := 0
var _failures: PackedStringArray = []
var _blueprint_path := ""
var _ids: Array[int] = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	# Every tick is driven below, so no construction or economy progress lands
	# between an assertion and its observation.
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.reset_notification_history()
	_blueprint_path = _ensure_blueprint()
	if _blueprint_path.is_empty():
		_report("blueprint")
		return

	# Complete two houses, then place a third site and leave it under way.
	var first_id := _place_and_complete(_find_spot(FIXTURE_X, FIXTURE_Z))
	if first_id < 0:
		_report("place_first")
		return
	var second_id := _place_and_complete(
		_find_spot(FIXTURE_X + 28.0, FIXTURE_Z + 12.0))
	if second_id < 0:
		_report("place_second")
		return
	var third_spot := _find_spot(FIXTURE_X - 28.0, FIXTURE_Z - 12.0)
	var third_result: Dictionary = _world.core.world_place_blueprint(
		SEED, _blueprint_path, third_spot.x, third_spot.y, 0)
	_check(
		bool(third_result.get("ok", false)),
		"place_third:%s" % str(third_result.get("error_code", "?"))
	)
	if third_result.get("ok", false):
		var third_placement = third_result.get("placement", {})
		if third_placement is Dictionary:
			_ids = [first_id, second_id, int((third_placement as Dictionary).get("id", -1))]
	var under_construction_id := int(_ids[2]) if _ids.size() == 3 else -1

	# --- preview: zero-eligible pristine batch is refused and read-only ----
	var full_preview: Dictionary = _world.core.world_repair_all_preview(SEED)
	_check(bool(full_preview.get("ok", false)), "full_preview_ok")
	_check(int(full_preview.get("count", -1)) == 0, "full_preview_count")
	_check(float(full_preview.get("cost", -1.0)) == 0.0, "full_preview_cost")
	_check(not bool(full_preview.get("can_repair", true)), "full_preview_can")
	_check(str(full_preview.get("code", "")) == "at_full_condition", "full_preview_code")
	var full_skips: Dictionary = full_preview.get("skips", {})
	_check(int(full_skips.get("at_full_condition", -1)) == 2, "full_skip_full")
	_check(int(full_skips.get("not_complete", -1)) == 1, "full_skip_building")
	var full_balance_before := float(_world.core.economy_state().get("balance", 0.0))
	var full_checksum := str(_world.core.world_placement_checksum())
	var full_construction := str(_world.core.construction_sites().get("checksum", ""))
	var full_bytes := _write_save("zero_eligible.json")
	_check(not full_bytes.is_empty(), "full_save")
	var full_refused: Dictionary = _world.core.world_repair_all(SEED)
	_check(str(full_refused.get("code", "")) == "at_full_condition", "full_refused_code")
	_check(not bool(full_refused.get("applied", true)), "full_refused_applied")
	_check(float(full_refused.get("charged", -1.0)) == 0.0, "full_refused_charge")
	_check(absf(float(_world.core.economy_state().get("balance", 0.0)) - full_balance_before) < 0.001,
		"full_refused_balance")
	_check(str(_world.core.world_placement_checksum()) == full_checksum, "full_refused_checksum")
	_check(str(_world.core.construction_sites().get("checksum", "")) == full_construction,
		"full_refused_construction")
	_check(_read_bytes("zero_eligible.json") == full_bytes, "full_refused_bytes")

	# --- funds/atomic: aged save with an empty treasury ----------------------
	_check(_load_aged(0.0, AGED_DAYS), "poor_load")
	var poor: Dictionary = _world.core.world_repair_all_preview(SEED)
	_check(bool(poor.get("ok", false)), "poor_preview_ok")
	_check(int(poor.get("count", -1)) == 2, "poor_preview_count")
	_check(float(poor.get("cost", 0.0)) > 0.0, "poor_preview_cost")
	_check(not bool(poor.get("can_repair", true)), "poor_preview_can")
	_check(str(poor.get("code", "")) == "insufficient_funds", "poor_preview_code")
	var poor_skips: Dictionary = poor.get("skips", {})
	_check(int(poor_skips.get("not_complete", -1)) == 1, "poor_skip_building")
	_check(int(poor_skips.get("at_full_condition", -1)) == 0, "poor_skip_full")
	_check(_items_match_single_previews(poor), "poor_items_match_single")
	_check(_open_dashboard(), "poor_dashboard_open")
	var panel = _world.maintenance_panel
	if panel == null:
		_report("panel")
		return
	var en: WorldI18n = WorldI18n.new("en")
	var poor_cost_text := str(en.format_float(float(poor.get("cost", 0.0)), 2))
	_check(panel.title_text() == "Maintenance", "poor_panel_title")
	_check(panel.eligible_count_text() == "Damaged buildings: 2", "poor_panel_count")
	_check(panel.cost_text() == "Repair cost: %s" % poor_cost_text, "poor_panel_cost")
	_check(panel.skips_text().contains("1 under construction"), "poor_panel_skips")
	_check(panel.reason_text() == "Not enough funds.", "poor_panel_reason")
	_check(not panel.repair_button_enabled(), "poor_panel_disabled")
	_check(not panel.press_repair_all() and not panel.confirm_open(), "poor_press_disabled")

	var poor_balance_before := float(_world.core.economy_state().get("balance", 0.0))
	var poor_checksum := str(_world.core.world_placement_checksum())
	var poor_construction := str(_world.core.construction_sites().get("checksum", ""))
	var poor_conditions := _conditions_by_id()
	var poor_bytes := _write_save("poor.json")
	_check(not poor_bytes.is_empty(), "poor_save")
	for _refresh in range(3):
		_world._update_dashboard()
	_check(str(_world.core.world_placement_checksum()) == poor_checksum, "poor_refresh_readonly_world")
	_check(_read_bytes("poor.json") == poor_bytes, "poor_refresh_readonly_bytes")
	var poor_refused: Dictionary = _world.core.world_repair_all(SEED)
	_check(bool(poor_refused.get("ok", false)), "poor_refused_ok")
	_check(str(poor_refused.get("code", "")) == "insufficient_funds", "poor_refused_code")
	_check(not bool(poor_refused.get("applied", true)), "poor_refused_applied")
	_check(float(poor_refused.get("charged", -1.0)) == 0.0, "poor_refused_charge")
	_check(absf(float(_world.core.economy_state().get("balance", 0.0)) - poor_balance_before) < 0.001,
		"poor_refused_balance")
	_check(str(_world.core.world_placement_checksum()) == poor_checksum, "poor_refused_world")
	_check(str(_world.core.construction_sites().get("checksum", "")) == poor_construction,
		"poor_refused_construction")
	_check(_conditions_by_id() == poor_conditions, "poor_refused_conditions")
	_check(_world.core.world_placements().get("placements", [])[0].get("condition_at_s", null) == null,
		"poor_refused_stamp")
	_check(_read_bytes("poor.json") == poor_bytes, "poor_refused_bytes")

	# --- funds/count: aged save with a healthy treasury ----------------------
	_check(_load_aged(100000.0, AGED_DAYS), "rich_load")
	_world.i18n.set_locale("en")
	_world._update_dashboard()
	var rich: Dictionary = _world.core.world_repair_all_preview(SEED)
	_check(bool(rich.get("ok", false)), "rich_preview_ok")
	_check(int(rich.get("count", -1)) == 2, "rich_preview_count")
	var rich_cost := float(rich.get("cost", 0.0))
	_check(rich_cost > 0.0, "rich_preview_cost")
	_check(bool(rich.get("can_repair", false)), "rich_preview_can")
	_check(str(rich.get("code", "")) == "", "rich_preview_code")
	_check(panel.repair_button_enabled(), "rich_button_enabled")
	var rich_cost_text := str(en.format_float(rich_cost, 2))
	_check(panel.cost_text() == "Repair cost: %s" % rich_cost_text, "rich_panel_cost")
	_check(panel.repair_button_text() == "Repair all · %s" % rich_cost_text, "rich_button_text")
	_check(panel.reason_text() == "", "rich_no_reason")

	var rich_balance_before := float(_world.core.economy_state().get("balance", 0.0))
	var rich_checksum := str(_world.core.world_placement_checksum())
	var rich_construction := str(_world.core.construction_sites().get("checksum", ""))
	var rich_bytes := _write_save("readonly.json")
	_check(not rich_bytes.is_empty(), "rich_save")
	for _refresh in range(4):
		_world._update_dashboard()
	_check(str(_world.core.world_placement_checksum()) == rich_checksum, "preview_readonly_world")
	_check(str(_world.core.construction_sites().get("checksum", "")) == rich_construction,
		"preview_readonly_construction")
	_check(absf(float(_world.core.economy_state().get("balance", 0.0)) - rich_balance_before) < 0.001,
		"preview_readonly_balance")
	_check(_read_bytes("readonly.json") == rich_bytes, "preview_readonly_bytes")

	# --- i18n: EN/DE labels, localized numbers, pseudo a11y bounds -----------
	var i18n_ok := _check_rich_i18n(panel, rich_cost, rich_cost_text)
	# Keep English and restore the live preview for the interactive checks.
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	_world._update_dashboard()

	# --- confirm/cancel: inline copy names count + cost, Cancel default ------
	_check(panel.focus_first(), "cancel_focus_first")
	_check(panel.press_repair_all(), "confirm_opens")
	_check(panel.confirm_open(), "confirm_visible")
	var confirm_copy := str(panel.confirm_text())
	_check(confirm_copy == "Repair 2 buildings for %s?" % rich_cost_text, "confirm_copy")
	_check(panel.confirm_button_text() == "Confirm repair", "confirm_button_text")
	_check(panel.cancel_button_text() == "Cancel", "cancel_button_text")
	_check(panel.focused_control_id() == "cancel", "confirm_defaults_cancel")
	_check(panel.cancel_repair_all(), "cancel_closes")
	_check(not panel.confirm_open(), "cancel_hidden")
	_check(panel.focused_control_id() == "repair", "cancel_refocuses_repair")
	_check(_unchanged(rich_checksum, rich_balance_before, rich_bytes), "cancel_readonly")

	# Keyboard Esc and B cancel only the confirmation and keep the dashboard.
	_check(panel.press_repair_all(), "esc_confirm_opens")
	_world._unhandled_input(_key(KEY_ESCAPE))
	_check(not panel.confirm_open() and _world.dashboard_visible, "esc_cancel_keeps_dashboard")
	_check(panel.focused_control_id() == "repair", "esc_refocuses_repair")
	_check(_unchanged(rich_checksum, rich_balance_before, rich_bytes), "esc_readonly")
	_check(panel.press_repair_all(), "b_confirm_opens")
	_world._unhandled_input(_key(KEY_B))
	_check(not panel.confirm_open() and _world.dashboard_visible, "b_cancel_keeps_dashboard")
	_check(panel.focused_control_id() == "repair", "b_refocuses_repair")
	_check(_unchanged(rich_checksum, rich_balance_before, rich_bytes), "b_readonly")

	# --- pad: reach the section, open confirm, Cancel default, B cancels -----
	var pad_ok := _check_pad_cancel(_world, panel, rich_cost_text)
	pad_ok = pad_ok and _check_pad_focus_ring(panel)

	# --- reduced motion and photo mode --------------------------------------
	MenuSettings.apply_reduced_motion(true)
	_check(panel.press_repair_all(), "reduced_confirm_opens")
	_check(panel.last_reveal_instant(), "reduced_confirm_instant")
	panel.cancel_repair_all()
	_world._toggle_dashboard()
	_world._toggle_dashboard()
	_check(panel.last_reveal_instant(), "reduced_panel_instant")
	MenuSettings.apply_reduced_motion(false)
	_check(_open_dashboard(), "dashboard_reopen")
	_check(panel.press_repair_all(), "photo_confirm_opens")
	panel.cancel_repair_all()
	_world._update_dashboard()
	_world.reset_notification_history()
	_world._toggle_photo_mode()
	_check(_world.photo_mode != null and _world.photo_mode.is_active(), "photo_active")
	_check(not _world.dashboard_panel.is_visible_in_tree(), "photo_hides_panel")
	_check(not panel.is_visible_in_tree(), "photo_hides_maintenance")
	var calls_before_photo: int = _world._repair_all_calls
	_world._on_repair_all_requested()
	_check(_world._repair_all_calls == calls_before_photo, "photo_blocks_action")
	_check(_unchanged(rich_checksum, rich_balance_before, rich_bytes), "photo_blocks_mutation")
	_world._toggle_photo_mode()
	_check(not _world.photo_mode.is_active() and _world.dashboard_panel.is_visible_in_tree(),
		"photo_restores_dashboard")
	_world._update_dashboard()

	# --- confirm/charge: pad A on Confirm calls the bridge once --------------
	_check(panel.focus_first(), "apply_focus_first")
	_check(_world._dispatch_gamepad("ui_accept"), "apply_open_pad")
	_check(panel.focused_control_id() == "cancel", "apply_default_cancel")
	_check(_world._dispatch_gamepad("ui_right"), "apply_move_confirm")
	_check(panel.focused_control_id() == "confirm", "apply_confirm_focus")
	var calls_before_confirm: int = _world._repair_all_calls
	var before_conditions := _conditions_by_id()
	_check(_world._dispatch_gamepad("ui_accept"), "apply_confirm_pad")
	_check(not panel.confirm_open(), "apply_confirm_closes")
	_check(_world._repair_all_calls == calls_before_confirm + 1, "apply_bridge_once")
	var result: Dictionary = _world.last_repair_all_result
	_check(bool(result.get("ok", false)) and bool(result.get("applied", false)), "apply_ok")
	_check(int(result.get("repaired", -1)) == 2, "apply_repaired_count")
	_check(absf(float(result.get("charged", -1.0)) - rich_cost) < 0.01, "apply_charged")
	_check(absf(float(result.get("balance_before", -1.0)) - rich_balance_before) < 0.01,
		"apply_balance_before")
	_check(absf(float(result.get("balance_after", -1.0)) - (rich_balance_before - rich_cost)) < 0.01,
		"apply_balance_after")
	var balance_after := float(_world.core.economy_state().get("balance", 0.0))
	_check(absf(balance_after - (rich_balance_before - rich_cost)) < 0.01, "apply_charge_once")
	var after_conditions := _conditions_by_id()
	_check(_check_repaired_conditions(before_conditions, after_conditions), "apply_restored")
	_check(panel.repair_button_enabled() == false, "apply_button_disabled")
	_check(panel.eligible_count_text() == "Damaged buildings: 0", "apply_count_refreshed")
	_check(panel.reason_text() == "All completed buildings are in full condition.",
		"apply_reason_refreshed")
	var after_preview: Dictionary = _world.core.world_repair_all_preview(SEED)
	_check(int(after_preview.get("count", -1)) == 0, "apply_preview_empty")
	_check(str(after_preview.get("code", "")) == "at_full_condition", "apply_preview_code")
	_check(str(_world.core.construction_sites().get("checksum", "")) == rich_construction,
		"apply_construction_unchanged")
	var under_construction_stamp_before: Variant = before_conditions.get(under_construction_id, {}).get("condition_at_s", null)
	var under_construction_stamp_after: Variant = after_conditions.get(under_construction_id, {}).get("condition_at_s", null)
	_check(under_construction_stamp_before == null and under_construction_stamp_after == null,
		"apply_skips_under_construction")
	var second_refused: Dictionary = _world.core.world_repair_all(SEED)
	_check(not bool(second_refused.get("applied", true)), "apply_second_noop")
	_check(float(second_refused.get("charged", 0.0)) == 0.0, "apply_second_no_charge")
	_check(str(second_refused.get("code", "")) == "at_full_condition", "apply_second_code")
	_check(absf(float(_world.core.economy_state().get("balance", 0.0)) - balance_after) < 0.001,
		"apply_second_balance")
	var toast_line := str(_world.i18n.t("base.ui.maintenance.done", {
		"count": _world.i18n.format_int(2),
		"cost": rich_cost_text,
	}))
	_check(_world.campaign_toast != null and _world.campaign_toast.visible
		and _world.campaign_toast.text == toast_line, "apply_toast")
	_world._tick_toast_a11y(0.0)
	_check(_world.campaign_toast_a11y != null
		and _world.campaign_toast_a11y.text == toast_line
		and _world.campaign_toast_a11y.accessibility_live != 0, "apply_live_region")

	# --- persist: repaired conditions/anchors survive save/load --------------
	var persist_path := _smoke_dir().path_join("repair_all_persist.json")
	if FileAccess.file_exists(persist_path):
		DirAccess.remove_absolute(persist_path)
	var persisted: Dictionary = _world.core.world_save(persist_path)
	_check(bool(persisted.get("ok", false)), "persist_save")
	var loaded: Dictionary = _world.core.world_load(persist_path, SEED)
	_check(bool(loaded.get("ok", false)), "persist_load")
	var loaded_preview: Dictionary = _world.core.world_repair_all_preview(SEED)
	_check(int(loaded_preview.get("count", -1)) == 0, "persist_preview_empty")
	_check(str(loaded_preview.get("code", "")) == "at_full_condition", "persist_preview_code")
	var loaded_conditions := _conditions_by_id()
	var persist_ok := true
	for id in [first_id, second_id]:
		var entry: Dictionary = loaded_conditions.get(id, {})
		if absf(float(entry.get("condition", 0.0)) - 1.0) > 0.001:
			persist_ok = false
		if entry.get("condition_at_s", null) == null:
			persist_ok = false
	var loaded_under: Dictionary = loaded_conditions.get(under_construction_id, {})
	persist_ok = persist_ok and loaded_under.get("condition_at_s", null) == null
	_check(persist_ok, "persist_conditions")
	_check(absf(float(_world.core.economy_state().get("balance", 0.0)) - balance_after) < 0.01,
		"persist_balance")

	_report("", i18n_ok, pad_ok)


func _check_pad_cancel(world, panel, cost_text: String) -> bool:
	var ok := true
	_check(world.budget_panel != null, "pad_budget_exists")
	if world.budget_panel == null:
		return false
	world.budget_panel.focus_last()
	var maintenance_reached := false
	for _step in range(64):
		if not world._dispatch_gamepad("ui_down"):
			break
		if panel.focused_control_id() == "repair":
			maintenance_reached = true
			break
	ok = _check(maintenance_reached, "pad_down_to_maintenance") and ok
	ok = _check(panel.focused_control_id() == "repair", "pad_maintenance_focus") and ok
	ok = _check(world._dispatch_gamepad("ui_accept"), "pad_open_confirm") and ok
	ok = _check(panel.confirm_open(), "pad_confirm_visible") and ok
	ok = _check(panel.confirm_text() == "Repair 2 buildings for %s?" % cost_text,
		"pad_confirm_copy") and ok
	ok = _check(panel.focused_control_id() == "cancel", "pad_default_cancel") and ok
	ok = _check(world._dispatch_gamepad("ui_right"), "pad_move_confirm") and ok
	ok = _check(panel.focused_control_id() == "confirm", "pad_confirm_focus") and ok
	ok = _check(world._dispatch_gamepad("ui_left"), "pad_move_cancel") and ok
	ok = _check(panel.focused_control_id() == "cancel", "pad_cancel_focus") and ok
	ok = _check(world._dispatch_gamepad("ui_cancel"), "pad_cancel") and ok
	ok = _check(not panel.confirm_open() and world.dashboard_visible,
		"pad_cancel_keeps_dashboard") and ok
	ok = _check(panel.focused_control_id() == "repair", "pad_cancel_refocuses") and ok
	ok = _check(world._dispatch_gamepad("ui_up"), "pad_up_to_previous") and ok
	ok = _check(
		world.budget_panel.has_row_focus()
			or (world.happiness_panel != null and world.happiness_panel.has_row_focus())
			or (world.zone_growth_panel != null and world.zone_growth_panel.has_control_focus()),
		"pad_previous_focus"
	) and ok
	var refocus := false
	for _step in range(64):
		if not world._dispatch_gamepad("ui_down"):
			break
		if panel.focused_control_id() == "repair":
			refocus = true
			break
	ok = _check(refocus, "pad_down_back") and ok
	ok = _check(panel.focused_control_id() == "repair", "pad_maintenance_refocus") and ok
	return ok


func _check_pad_focus_ring(panel) -> bool:
	var ok := true
	ok = _check(panel._repair_button.focus_mode == Control.FOCUS_ALL, "pad_repair_focus_mode") and ok
	ok = _check(panel._confirm_button.focus_mode == Control.FOCUS_ALL, "pad_confirm_focus_mode") and ok
	ok = _check(panel._cancel_button.focus_mode == Control.FOCUS_ALL, "pad_cancel_focus_mode") and ok
	ok = _check(panel._repair_button.has_theme_stylebox_override("focus"), "pad_focus_style") and ok
	var repair_path: String = str(panel._repair_button.focus_neighbor_top)
	ok = _check(repair_path == str(panel._repair_button.get_path()), "pad_focus_neighbors") and ok
	return ok


func _check_rich_i18n(panel, cost: float, en_cost_text: String) -> bool:
	var ok := true
	var en := WorldI18n.new("en")
	var de := WorldI18n.new("de")
	var en_title: String = panel.title_text()
	var en_eligible: String = panel.eligible_count_text()
	var en_cost: String = panel.cost_text()
	var en_button: String = panel.repair_button_text()
	ok = _check(en_title == "Maintenance" and not en_title.contains("!"), "i18n_en_title") and ok
	ok = _check(en_eligible == "Damaged buildings: 2", "i18n_en_count") and ok
	ok = _check(en_cost == "Repair cost: %s" % en_cost_text, "i18n_en_cost") and ok
	ok = _check(en_button == "Repair all · %s" % en_cost_text, "i18n_en_button") and ok
	_world.i18n.set_locale("de")
	panel.configure(_world.i18n)
	_world._update_dashboard()
	var de_cost_text := str(de.format_float(cost, 2))
	ok = _check(panel.title_text() == "Instandhaltung", "i18n_de_title") and ok
	ok = _check(panel.eligible_count_text() == "Beschädigte Gebäude: 2", "i18n_de_count") and ok
	ok = _check(panel.cost_text() == "Reparaturkosten: %s" % de_cost_text, "i18n_de_cost") and ok
	ok = _check(panel.cost_text() != en_cost, "i18n_de_number_format") and ok
	ok = _check(panel.repair_button_text() == "Alle reparieren · %s" % de_cost_text,
		"i18n_de_button") and ok
	ok = _check(panel.press_repair_all(), "i18n_de_confirm_opens") and ok
	ok = _check(panel.confirm_text() == "%s Gebäude für %s reparieren?" % [
		de.format_int(2), de_cost_text], "i18n_de_confirm") and ok
	ok = _check(panel.confirm_button_text() == "Reparatur bestätigen", "i18n_de_confirm_button") and ok
	ok = _check(panel.cancel_button_text() == "Abbrechen", "i18n_de_cancel_button") and ok
	panel.cancel_repair_all()

	# Pseudo locale: every maintenance template and runtime a11y name stays
	# within the 120-character bound after expansion.
	var pseudo_table: Dictionary = {}
	for key in MAINTENANCE_KEYS:
		var raw_en: String = str(en.raw(key, "en"))
		ok = _check(not raw_en.is_empty(), "i18n_key_%s" % key) and ok
		var pseudo_len := maxi(raw_en.length() + 2, ceili(float(raw_en.length()) * 1.3))
		ok = _check(pseudo_len <= A11Y_NAME_LIMIT, "i18n_pseudo_len_%s" % key) and ok
		var raw_de: String = str(de.raw(key, "de"))
		var de_differs: bool = key == "base.ui.maintenance.unavailable" or raw_de != raw_en
		ok = _check(not raw_de.is_empty() and de_differs, "i18n_de_key_%s" % key) and ok
		pseudo_table[key] = _pseudo_text(raw_en)
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table(pseudo_table)
	panel.configure(_world.i18n)
	panel.refresh(_world.core.world_repair_all_preview(SEED))
	ok = _check(panel.press_repair_all(), "pseudo_confirm_opens") and ok
	var snapshot: Dictionary = panel.accessibility_snapshot()
	for part in ["title", "eligible", "cost", "skips", "button", "confirm"]:
		if part == "confirm":
			var confirm_entry: Dictionary = snapshot.get("confirm", {})
			var label_entry: Dictionary = confirm_entry.get("label", {})
			var confirm_button: Dictionary = confirm_entry.get("confirm_button", {})
			var cancel_button: Dictionary = confirm_entry.get("cancel_button", {})
			ok = _check(_bounded_entry(label_entry, false), "pseudo_confirm_label_bound") and ok
			ok = _check(_bounded_entry(confirm_button, false), "pseudo_confirm_button_bound") and ok
			ok = _check(_bounded_entry(cancel_button, false), "pseudo_cancel_button_bound") and ok
			continue
		var entry: Dictionary = snapshot.get(part, {})
		ok = _check(_bounded_entry(entry, part == "reason" and panel.reason_text() == ""),
			"pseudo_%s_bound" % part) and ok
	panel.cancel_repair_all()
	_world.i18n.set_override_table({})
	panel.configure(_world.i18n)
	_world.i18n.set_locale("en")
	_world._update_dashboard()
	return ok


func _bounded_entry(entry: Dictionary, allow_empty_name := false) -> bool:
	var name := str(entry.get("name", ""))
	var description := str(entry.get("description", ""))
	if not allow_empty_name:
		if name.is_empty() or name.contains("!base.ui."):
			return false
	if name.length() > A11Y_NAME_LIMIT:
		return false
	if description.length() > A11Y_DESC_LIMIT:
		return false
	return true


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


func _unchanged(checksum: String, balance_before: float, save_bytes: PackedByteArray) -> bool:
	var ok := str(_world.core.world_placement_checksum()) == checksum
	ok = ok and absf(float(_world.core.economy_state().get("balance", 0.0)) - balance_before) < 0.001
	ok = ok and _read_bytes(_last_save_name()) == save_bytes
	return ok


func _last_save_name() -> String:
	return "readonly.json"


func _check_repaired_conditions(before: Dictionary, after: Dictionary) -> bool:
	if before.size() != after.size() or before.size() != 3:
		return false
	var stamps: Dictionary = {}
	for id in _ids:
		var entry_before: Dictionary = before.get(id, {})
		var entry_after: Dictionary = after.get(id, {})
		if entry_before.is_empty() or entry_after.is_empty():
			return false
		if id == int(_ids[2]):
			if entry_after.get("condition_at_s", null) != null:
				return false
			continue
		if absf(float(entry_after.get("condition", 0.0)) - 1.0) > 0.001:
			return false
		if entry_after.get("condition_at_s", null) == null:
			return false
		if absf(float(entry_before.get("condition", 1.0)) - 0.6) > 0.02:
			return false
		stamps[entry_after.get("condition_at_s")] = true
	return stamps.size() == 1


func _conditions_by_id() -> Dictionary:
	var out: Dictionary = {}
	var state: Dictionary = _world.core.world_placements()
	for placement in state.get("placements", []):
		if placement is Dictionary:
			var entry: Dictionary = placement
			var id := int(entry.get("id", -1))
			out[id] = {
				"condition": float(entry.get("condition", -1.0)),
				"condition_at_s": entry.get("condition_at_s", null),
			}
	return out


func _items_match_single_previews(preview: Dictionary) -> bool:
	var items: Array = preview.get("items", [])
	var total := float(preview.get("cost", 0.0))
	var sum := 0.0
	var ids: Dictionary = {}
	for entry in items:
		if not (entry is Dictionary):
			return false
		var item: Dictionary = entry
		var id := int(item.get("id", -1))
		if id < 0 or ids.has(id):
			return false
		ids[id] = true
		var single: Dictionary = _world.core.repair_preview(SEED, id)
		if not bool(single.get("ok", false)):
			return false
		if absf(float(single.get("cost", 0.0)) - float(item.get("cost", -1.0))) > 0.01:
			return false
		if absf(float(single.get("condition", 0.0)) - float(item.get("condition", -1.0))) > 0.001:
			return false
		if absf(float(single.get("cost", 0.0)) - float(item.get("cost", 0.0))) > 0.001:
			return false
		sum += float(item.get("cost", 0.0))
	return ids.size() == 2 and absf(sum - total) < 0.01


func _open_dashboard() -> bool:
	if not _world.dashboard_visible:
		_world._toggle_dashboard()
	else:
		_world._update_dashboard()
	return _world.dashboard_visible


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


func _replace_number(raw: String, key: String, value: float) -> String:
	var at := raw.find("\"%s\"" % key)
	if at < 0:
		return raw
	var colon := raw.find(":", at)
	if colon < 0:
		return raw
	var comma := raw.find(",", colon)
	if comma < 0:
		comma = raw.find("\n", colon)
	if comma < 0:
		return raw
	return raw.substr(0, colon + 1) + " %.1f" % value + raw.substr(comma)


func _load_aged(balance: float, days: float) -> bool:
	var save := _smoke_dir().path_join("repair_all_world.json")
	if FileAccess.file_exists(save):
		DirAccess.remove_absolute(save)
	var saved: Dictionary = _world.core.world_save(save)
	if not bool(saved.get("ok", false)):
		return false
	var raw := FileAccess.get_file_as_string(save)
	raw = _replace_number(raw, "days_elapsed", days)
	var economy_at := raw.find("\"economy\"")
	var balance_at := raw.find("\"balance\"", economy_at)
	if economy_at < 0 or balance_at < 0:
		return false
	var colon := raw.find(":", balance_at)
	var comma := raw.find(",", colon)
	if colon < 0 or comma < 0:
		return false
	raw = raw.substr(0, colon + 1) + " %.1f" % balance + raw.substr(comma)
	var file := FileAccess.open(save, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(raw)
	file.close()
	var loaded: Dictionary = _world.core.world_load(save, SEED)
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


func _place_and_complete(spot: Vector2) -> int:
	var result: Dictionary = _world.core.world_place_blueprint(
		SEED, _blueprint_path, spot.x, spot.y, 0
	)
	if not bool(result.get("ok", false)):
		_check(false, "place:%s" % str(result.get("error_code", result.get("error", "?"))))
		return -1
	var placement = result.get("placement", {})
	if not (placement is Dictionary):
		return -1
	var id := int((placement as Dictionary).get("id", -1))
	_world.core.construction_add_materials(1000000)
	for _step in range(8):
		if bool(_world._construction_site_for(id).get("complete", false)):
			break
		_world.core.construction_tick(3600.0)
	return id if bool(_world._construction_site_for(id).get("complete", false)) else -1


func _smoke_dir() -> String:
	var root := OS.get_user_data_dir().path_join("repair_all_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	return root


func _key(code: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	return event


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok


func _report(reason: String, i18n_ok := true, pad_ok := true) -> void:
	if reason == "" and _failures.is_empty():
		print(
			"REPAIR_ALL status=ok checks=%d preview=1 count=2 confirm=1 charge=1 atomic=1 funds=1 persist=1 cancel=1 pad=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	var detail := reason if reason != "" else ",".join(_failures)
	print("REPAIR_ALL status=failed checks=%d reason=%s" % [_checks, detail])
	get_tree().quit(1)
