extends Node

## Headless contract for the interactive research tree modal (Ctrl+R /
## Research HUD button / pad MISC3, docs/61, docs/100 B-100, docs/101).
##
## Boots the real `world_placement.tscn` and drives the real panel, world
## handler, and bridge:
##   - Ctrl+R opens a 14-row tree grouped by age in stable order with localized
##     names, costs, prerequisites, unlocks, and the five statuses; opening
##     and browsing only read `research_state`;
##   - keyboard and D-pad navigation, scroll clamps, polite live announcements,
##     bounded a11y names/descriptions under pseudo expansion, and Reduced
##     motion instant open;
##   - an available row opens a Cancel-default confirmation naming the node and
##     exact point cost; cancel spends nothing, and only confirming calls the
##     existing `research_unlock(seed, id)` bridge and spends the exact cost;
##   - completed, age-locked, prerequisites-missing, not-enough-points, and
##     stale bridge refusals name the reason and never mutate the pool;
##   - the existing `Y` quick-unlock cheapest shortcut still works;
##   - Esc/B closes only the modal and returns focus; modal keys never reach
##     the world; photo mode hides and blocks the panel and HUD button;
##   - EN/DE labels differ and never leak keys; placement, construction,
##     population, economy, services, and utilities checksums stay unchanged
##     and no save file is written.
##
## Run with `--headless`; prints exactly:
##   RESEARCH_UI status=ok checks=<n> open=1 rows=14 nav=1 locked=1 confirm=1 cancel=1 unlock=1 spend=1 pad=1 readonly=1 i18n=1 restrict=1

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")

const A11Y_LIMIT := 120
const EXPECTED_ROWS := 14
const SEED := 2026
const PSEUDO_KEYS := [
	"base.ui.research.title",
	"base.ui.research.close",
	"base.ui.research.close_desc",
	"base.ui.research.subtitle",
	"base.ui.research.group_count",
	"base.ui.research.hint",
	"base.ui.research.hint_confirm",
	"base.ui.research.row",
	"base.ui.research.prereq_none",
	"base.ui.research.status.completed",
	"base.ui.research.status.available",
	"base.ui.research.status.age_locked",
	"base.ui.research.status.prerequisites_missing",
	"base.ui.research.status.not_enough_points",
	"base.ui.research.row_desc_available",
	"base.ui.research.row_desc_completed",
	"base.ui.research.row_desc_age_locked",
	"base.ui.research.row_desc_prereq",
	"base.ui.research.row_desc_points",
	"base.ui.research.confirm",
	"base.ui.research.confirm_a11y_desc",
	"base.ui.research.confirm_button",
	"base.ui.research.confirm_button_a11y",
	"base.ui.research.confirm_button_desc",
	"base.ui.research.cancel_button",
	"base.ui.research.cancel_desc",
	"base.ui.research.empty",
	"base.ui.research.error",
	"base.ui.research.opened",
	"base.ui.research.opened_empty",
	"base.ui.research.closed",
	"base.ui.research.unlocked",
	"base.ui.research.cancelled",
	"base.ui.research.refused.completed",
	"base.ui.research.refused.age_locked",
	"base.ui.research.refused.prerequisites_missing",
	"base.ui.research.refused.not_enough_points",
	"base.ui.research.refused.unknown",
	"base.ui.research.a11y.title",
	"base.ui.research.a11y.description",
	"base.ui.research.a11y.group",
	"base.ui.research.a11y.live",
	"base.ui.research.age.wood",
	"base.ui.research.age.masonry",
	"base.ui.research.age.industrial",
	"base.ui.research.age.modern",
	"base.ui.research.age.information",
	"base.ui.research.node.construction.timber_frame",
	"base.ui.research.node.industry.farming",
	"base.ui.research.node.utilities.well",
	"base.ui.research.node.construction.masonry",
	"base.ui.research.node.utilities.aqueduct",
	"base.ui.research.node.services.school",
	"base.ui.research.node.industry.factory",
	"base.ui.research.node.construction.concrete",
	"base.ui.research.node.utilities.power",
	"base.ui.research.node.services.hospital",
	"base.ui.research.node.construction.steel",
	"base.ui.research.node.utilities.solar",
	"base.ui.research.node.services.university",
	"base.ui.research.node.construction.composite",
	"base.ui.research.unlock.structure_timber_frame",
	"base.ui.research.unlock.building_farm",
	"base.ui.research.unlock.utility_water",
	"base.ui.research.unlock.structure_load_bearing_stone",
	"base.ui.research.unlock.structure_half_timber",
	"base.ui.research.unlock.structure_load_bearing_brick",
	"base.ui.research.unlock.utility_water_large",
	"base.ui.research.unlock.service_school",
	"base.ui.research.unlock.building_factory",
	"base.ui.research.unlock.structure_reinforced_concrete",
	"base.ui.research.unlock.utility_power",
	"base.ui.research.unlock.service_hospital",
	"base.ui.research.unlock.structure_steel_frame",
	"base.ui.research.unlock.utility_solar",
	"base.ui.research.unlock.service_university",
	"base.ui.research.unlock.structure_composite_core",
	"base.ui.world.research_button",
	"base.ui.world.research_button_a11y",
	"base.ui.world.research_button_desc",
]

var _checks := 0
var _failures: PackedStringArray = []
var _world


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	MenuSettings.apply_reduced_motion(true)
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.reset_notification_history()

	if not _check(_world.research_panel != null, "setup.panel"):
		_restore_and_report()
		return
	var panel = _world.research_panel
	if not _check(not panel.is_open(), "setup.closed"):
		_restore_and_report()
		return
	if not _check(_world.research_button != null, "setup.button"):
		_restore_and_report()
		return
	_check(_world.research_button.focus_mode == Control.FOCUS_ALL, "setup.button_focus")
	_check(
		_world.research_button.mouse_filter == Control.MOUSE_FILTER_STOP,
		"setup.button_mouse"
	)
	_check(
		not str(_world.research_button.accessibility_name).is_empty()
		and not str(_world.research_button.accessibility_description).is_empty(),
		"setup.button_a11y"
	)
	_check(not panel.visible or not panel.is_open(), "setup.panel_hidden_content")

	# --- baseline state and checksums --------------------------------------
	var state0: Dictionary = _world.core.research_state(SEED)
	_check(bool(state0.get("ok", false)), "baseline.state_ok")
	_check(not bool(state0.get("open", false)), "baseline.store_closed")
	_check(absf(float(state0.get("points", 0.0)) - 50.0) < 0.001, "baseline.points_50")
	_check(int(state0.get("node_count", 0)) == EXPECTED_ROWS, "baseline.tree_14")
	_check(str(state0.get("age", "")) == "wood", "baseline.age_wood")
	var placement_before := str(_world.core.world_placement_checksum())
	var construction_before := str(_world.core.construction_checksum())
	var population_before := str(_world.core.population_checksum())
	var economy_before := str(_world.core.economy_checksum())
	var services_before := str(_world.core.services_checksum())
	var utilities_before := str(_world.core.utilities_checksum())
	var research_before := str(_world.core.research_checksum())
	var save_path: String = _world.save_path
	var save_existed_before := FileAccess.file_exists(save_path)

	# --- keyboard shortcut opens the 14-row tree, grouped by age -----------
	_world._build_pad.grab_focus()
	_check(_world.get_viewport().gui_get_focus_owner() == _world._build_pad, "open.focus_seed")
	_smoke_key(KEY_R, true)
	_check(panel.is_open(), "open.ctrl_r")
	await get_tree().process_frame
	_check(panel.title_text() == "Research", "open.title")
	_check(
		panel.subtitle_text().contains("50")
		and panel.subtitle_text().contains("0 of 14")
		and panel.subtitle_text().contains("Wood"),
		"open.subtitle"
	)
	_check(panel.row_count() == EXPECTED_ROWS, "open.rows_14")
	var ids: Array = panel.row_ids()
	var unique_ids := {}
	for id in ids:
		unique_ids[str(id)] = true
	_check(unique_ids.size() == EXPECTED_ROWS, "open.unique_rows")
	var all_ids_present := true
	for raw_id in ids:
		if not str(raw_id).is_empty() and panel.row_info(str(raw_id)).size() > 0:
			continue
		all_ids_present = false
	_check(all_ids_present, "open.ids")
	_check(
		ids.has("construction.timber_frame") and ids.has("industry.farming")
		and ids.has("utilities.well") and ids.has("construction.masonry")
		and ids.has("utilities.aqueduct") and ids.has("services.school")
		and ids.has("industry.factory") and ids.has("construction.concrete")
		and ids.has("utilities.power") and ids.has("services.hospital")
		and ids.has("construction.steel") and ids.has("utilities.solar")
		and ids.has("services.university") and ids.has("construction.composite"),
		"open.all_tree_ids"
	)
	_check(
		panel.group_ids() == ["wood", "masonry", "industrial", "modern", "information"],
		"open.groups"
	)
	var group_labels: Array = panel.group_labels()
	_check(
		group_labels.size() == 5
		and str(group_labels[0]).contains("Wood (3)")
		and str(group_labels[1]).contains("Masonry (3)")
		and str(group_labels[2]).contains("Industrial (4)")
		and str(group_labels[3]).contains("Modern (1)")
		and str(group_labels[4]).contains("Information (3)"),
		"open.group_counts"
	)
	_check(
		str(ids[0]) == "construction.timber_frame"
		and str(ids[1]) == "industry.farming"
		and str(ids[2]) == "utilities.well"
		and str(ids[ids.size() - 1]) == "construction.composite",
		"open.stable_order"
	)
	_check(panel.focused_kind() == "row", "open.focus_row")
	_check(panel.focused_id() == "construction.timber_frame", "open.focus_first")
	_check(panel.focus_owner_path() != "", "open.focus_owner")
	_check(panel.focus_ring_style_ok(), "open.focus_ring")
	_check(panel.last_reveal_instant(), "reduced.instant")
	_check(not UiMotion.is_active(panel.panel_node()), "reduced.no_tween")
	_check(is_equal_approx(panel.panel_node().modulate.a, 1.0), "reduced.alpha")
	var live: Label = panel.live_region()
	_check(
		live != null
		and live.modulate.a == 0.0
		and live.custom_minimum_size == Vector2(1.0, 1.0)
		and live.focus_mode == Control.FOCUS_NONE
		and live.mouse_filter == Control.MOUSE_FILTER_IGNORE
		and live.accessibility_live == 1,
		"a11y.live_polite"
	)
	_check(panel.last_announcement_kind() == "open", "a11y.open_kind")
	_check(panel.last_announcement().contains("Research opened"), "a11y.open_text")
	_check(panel.announce_count() >= 1, "a11y.announce_count")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "a11y.bounds_en")

	# --- row fields and statuses -------------------------------------------
	var timber_text: String = panel.row_text("construction.timber_frame")
	_check(
		timber_text.contains("Timber framing")
		and timber_text.contains("Wood")
		and timber_text.contains("20")
		and timber_text.contains("Available")
		and timber_text.contains("Prerequisites: None")
		and timber_text.contains("Unlocks: Timber frame"),
		"row.available_fields"
	)
	_check(panel.row_status_code("construction.timber_frame") == "available", "row.available_code")
	_check(panel.row_status("construction.timber_frame") == "Available", "row.available_label")
	_check(panel.row_available("construction.timber_frame"), "row.available_flag")
	_check(panel.row_cost_text("construction.timber_frame") == "20", "row.cost_20")
	_check(panel.row_name("construction.timber_frame") == "Timber framing", "row.name")
	var masonry_text: String = panel.row_text("construction.masonry")
	_check(
		masonry_text.contains("Masonry construction")
		and masonry_text.contains("100")
		and masonry_text.contains("Age locked")
		and masonry_text.contains("Prerequisites: Timber framing")
		and masonry_text.contains("Load-bearing stone")
		and masonry_text.contains("Half-timbering")
		and masonry_text.contains("Load-bearing brick"),
		"row.age_locked_fields"
	)
	_check(panel.row_status_code("construction.masonry") == "age_locked", "row.age_locked_code")
	_check(panel.row_status("construction.masonry") == "Age locked", "row.age_locked_label")
	_check(not panel.row_available("construction.masonry"), "row.age_locked_unavailable")
	_check(
		panel.row_prerequisite_text("utilities.aqueduct") == "Community wells"
		and panel.row_unlock_text("utilities.aqueduct") == "Large water",
		"row.prereq_unlock_text"
	)

	# --- modal swallowing, keyboard navigation, scroll clamp ---------------
	var dashboard_before: bool = _world.dashboard_visible
	var photo_before: bool = _world.photo_mode.is_active()
	_smoke_key(KEY_F1)
	_smoke_key(KEY_P)
	_smoke_key(KEY_Y)
	_check(_world.dashboard_visible == dashboard_before, "modal.swallow_f1")
	_check(_world.photo_mode.is_active() == photo_before, "modal.swallow_p")
	_check(panel.is_open(), "modal.stays_open")
	_check(not get_tree().paused, "modal.no_pause")
	var state_after_swallow: Dictionary = _world.core.research_state(SEED)
	_check(int(state_after_swallow.get("completed_count", -1)) == 0, "modal.y_swallowed")
	_check(str(panel.focused_id()) == "construction.timber_frame", "modal.focus_kept")

	_smoke_key(KEY_DOWN)
	_check(panel.focused_id() == "industry.farming", "nav.down")
	_smoke_key(KEY_DOWN)
	_check(panel.focused_id() == "utilities.well", "nav.down_twice")
	_smoke_key(KEY_UP)
	_check(panel.focused_id() == "industry.farming", "nav.up")
	_smoke_key(KEY_HOME)
	_check(panel.focused_id() == "construction.timber_frame", "nav.home")
	_smoke_key(KEY_END)
	_check(panel.focused_id() == "construction.composite", "nav.end")
	_check(panel.last_announcement_kind() == "focus", "nav.focus_announce")
	_smoke_key(KEY_END)
	_smoke_key(KEY_TAB)
	_check(panel.focused_kind() == "close", "nav.tab_to_close")
	_smoke_key(KEY_TAB)
	_check(panel.focused_kind() == "row", "nav.tab_wrap_row")

	var limit: int = panel.scroll_limit()
	_check(limit > 0, "scroll.overflow")
	panel.scroll_to_end()
	_check(panel.scroll_offset() == limit, "scroll.end")
	_check(panel.handle_wheel(MOUSE_BUTTON_WHEEL_DOWN), "scroll.wheel_down")
	_check(panel.scroll_offset() == limit, "scroll.end_clamp")
	panel.scroll_to_start()
	_check(panel.scroll_offset() == 0, "scroll.start")
	_check(panel.handle_wheel(MOUSE_BUTTON_WHEEL_UP), "scroll.wheel_up")
	_check(panel.scroll_offset() == 0, "scroll.start_clamp")
	_check(panel.handle_key(KEY_PAGEDOWN) and panel.scroll_offset() > 0, "scroll.page_down")
	_check(panel.handle_key(KEY_PAGEUP), "scroll.page_up")
	_smoke_key(KEY_HOME)
	_check(panel.focused_id() == "construction.timber_frame", "nav.home_after_scroll")

	# --- confirmation opens Cancel-default, cancel spends nothing ----------
	_smoke_key(KEY_ENTER)
	_check(panel.confirm_open(), "confirm.open")
	_check(panel.confirm_node_id() == "construction.timber_frame", "confirm.node")
	_check(panel.confirm_focus() == "cancel", "confirm.default_cancel")
	_check(
		panel.confirm_text() == "Unlock Timber framing for 20 points?",
		"confirm.text_cost"
	)
	_check(
		panel.confirm_button_text() == "Confirm unlock"
		and panel.cancel_button_text() == "Cancel",
		"confirm.buttons"
	)
	_check(panel.hint_text().contains("confirm"), "confirm.hint")
	_check(panel.unlock_requests() == 0, "confirm.no_request_yet")
	_check(not UiMotion.is_active(panel.panel_node()), "confirm.no_extra_tween")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "confirm.a11y_bounds")
	_smoke_key(KEY_ESCAPE)
	_check(not panel.confirm_open(), "cancel.esc_closes_confirm")
	_check(panel.is_open(), "cancel.panel_stays_open")
	_check(panel.last_announcement_kind() == "cancel", "cancel.kind")
	_check(panel.status_text().contains("Unlock cancelled: Timber framing"), "cancel.status")
	_check(panel.focused_id() == "construction.timber_frame", "cancel.focus_row")
	_check(panel.unlock_requests() == 0, "cancel.no_request")
	_check(str(_world.core.research_checksum()) == research_before, "cancel.checksum")
	_check(not bool(_world.core.research_state(SEED).get("open", false)), "cancel.store_closed")

	# Re-open confirmation and cancel with pad B; panel stays open.
	_smoke_key(KEY_ENTER)
	_check(panel.confirm_open(), "padcancel.open")
	_pad(_world, JOY_BUTTON_B)
	_check(not panel.confirm_open(), "padcancel.b_closes_confirm")
	_check(panel.is_open(), "padcancel.panel_open")
	_check(panel.unlock_requests() == 0, "padcancel.no_request")
	_check(str(_world.core.research_checksum()) == research_before, "padcancel.checksum")

	# Esc closes only the modal and returns focus to the invoking build pad.
	_check(not panel.confirm_open(), "esc.confirm_closed")
	_check(_check_esc(panel), "esc.closes_panel")
	_check(not panel.is_open(), "esc.panel_closed")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "esc.no_pause")
	_check(not get_tree().paused, "esc.not_paused")
	var owner: Control = _world.get_viewport().gui_get_focus_owner()
	_check(owner == _world._build_pad, "esc.focus_return")
	_check(str(_world.core.research_checksum()) == research_before, "esc.readonly")
	_check(not bool(_world.core.research_state(SEED).get("open", false)), "esc.store_closed")

	# --- HUD button opens; focus returns to the focused triggering button ---
	_world.research_button.grab_focus()
	_world.research_button.pressed.emit()
	_check(panel.is_open(), "button.open")
	_check(_world.get_viewport().gui_get_focus_owner() != null, "button.initial_focus")
	_check(panel.row_count() == EXPECTED_ROWS, "button.rows_14")
	_check(panel.handle_key(KEY_ESCAPE), "button.esc")
	_check(not panel.is_open(), "button.closed")
	owner = _world.get_viewport().gui_get_focus_owner()
	_check(owner == _world.research_button, "button.focus_return")
	_check(str(_world.core.research_checksum()) == research_before, "button.readonly")

	# --- existing Y quick-unlock cheapest shortcut still works --------------
	_world._build_pad.grab_focus()
	_smoke_key(KEY_Y)
	var y_state: Dictionary = _world.core.research_state(SEED)
	_check(bool(y_state.get("open", false)), "y.store_open")
	_check(int(y_state.get("completed_count", 0)) == 1, "y.completed_1")
	_check(float(y_state.get("points", 0.0)) <= 30.001, "y.spent_cheapest")
	var completed_after_y: Array = y_state.get("completed", [])
	_check(completed_after_y.has("construction.timber_frame"), "y.timber_unlocked")
	var research_after_y := str(_world.core.research_checksum())
	_check(research_after_y != research_before, "y.checksum_changed")

	# --- reopen: refresh is read-only; unlock farming with confirmation -----
	_smoke_key(KEY_R, true)
	_check(panel.is_open(), "unlock.open")
	_check(panel.row_status_code("construction.timber_frame") == "completed", "unlock.timber_completed")
	_check(panel.row_status("construction.timber_frame") == "Completed", "unlock.timber_completed_label")
	_check(panel.row_text("construction.timber_frame").contains("Completed"), "unlock.timber_text")
	_check(panel.row_status_code("industry.farming") == "available", "unlock.farming_available")
	_check(panel.focused_id() == "construction.timber_frame", "unlock.focus_timber")
	_smoke_key(KEY_DOWN)
	_check(panel.focused_id() == "industry.farming", "unlock.focus_farming")
	var state_30: Dictionary = _world.core.research_state(SEED)
	var points_before_spend := float(state_30.get("points", 0.0))
	_check(absf(points_before_spend - 30.0) < 0.001, "unlock.points_30")
	_check(
		_world._refresh_research_panel().size() > 0
		and str(_world.core.research_checksum()) == research_after_y
		and absf(float(_world.core.research_state(SEED).get("points", 0.0)) - points_before_spend) < 0.001,
		"unlock.refresh_readonly"
	)
	_smoke_key(KEY_ENTER)
	_check(panel.confirm_open() and panel.confirm_node_id() == "industry.farming", "unlock.confirm_open")
	_check(
		panel.confirm_text() == "Unlock Crop farming for 25 points?",
		"unlock.confirm_exact_cost"
	)
	_check(panel.confirm_focus() == "cancel", "unlock.confirm_cancel_focus")
	_check(panel.focused_kind() == "row" or panel.confirm_focus() == "cancel", "unlock.confirm_focus_inside")
	_smoke_key(KEY_ENTER)
	_check(not panel.confirm_open(), "unlock.cancel_confirm_closed")
	_check(panel.is_open(), "unlock.cancel_stays_open")
	_check(panel.unlock_requests() == 0, "unlock.cancel_no_send")
	_check(absf(float(_world.core.research_state(SEED).get("points", 0.0)) - points_before_spend) < 0.001, "unlock.cancel_no_spend")
	_check(str(_world.core.research_checksum()) == research_after_y, "unlock.cancel_no_checksum")

	# Open again, move focus to Confirm with the keyboard, and confirm.
	_smoke_key(KEY_ENTER)
	_check(panel.confirm_open() and panel.confirm_focus() == "cancel", "unlock.reopen_default_cancel")
	_smoke_key(KEY_RIGHT)
	_check(panel.confirm_focus() == "confirm", "unlock.focus_confirm")
	_check(panel.last_announcement_kind() == "focus", "unlock.confirm_focus_announce")
	_check(str(_world.core.research_checksum()) == research_after_y, "unlock.confirm_still_readonly")
	_smoke_key(KEY_ENTER)
	_check(panel.unlock_requests() == 1, "unlock.request_sent_once")
	_check(not panel.confirm_open(), "unlock.confirm_closed_after")
	var state_after_unlock: Dictionary = _world.core.research_state(SEED)
	_check(int(state_after_unlock.get("completed_count", 0)) == 2, "unlock.completed_2")
	var completed_after_unlock: Array = state_after_unlock.get("completed", [])
	_check(completed_after_unlock.has("industry.farming"), "unlock.farming_completed")
	_check(absf((points_before_spend - float(state_after_unlock.get("points", 0.0))) - 25.0) < 0.001, "spend.exact_25")
	var points_after_unlock := float(state_after_unlock.get("points", 0.0))
	_check(absf(points_after_unlock - 5.0) < 0.001, "spend.points_5")
	var research_after_unlock := str(_world.core.research_checksum())
	_check(research_after_unlock != research_after_y, "unlock.checksum_changed")
	_check(
		str(state_after_unlock.get("checksum", "")) == research_after_unlock,
		"unlock.bridge_checksum_matches"
	)
	_check(panel.row_status_code("industry.farming") == "completed", "unlock.row_completed")
	_check(panel.row_status("industry.farming") == "Completed", "unlock.row_completed_label")
	_check(panel.status_text().contains("Researched Crop farming"), "unlock.status")
	_check(panel.status_text().contains("25"), "unlock.status_cost")
	_check(panel.last_announcement_kind() == "unlock", "unlock.announce_kind")
	_check(panel.focused_id() == "industry.farming", "unlock.focus_row_after")

	# --- insufficient points, completed, and age-locked refusals ------------
	_smoke_key(KEY_HOME)
	_smoke_key(KEY_DOWN)
	_smoke_key(KEY_DOWN)
	_check(panel.focused_id() == "utilities.well", "refuse.focus_well")
	_check(panel.row_status_code("utilities.well") == "not_enough_points", "refuse.well_code")
	_check(panel.row_status("utilities.well") == "Not enough points", "refuse.well_label")
	_check(panel.row_text("utilities.well").contains("Not enough points"), "refuse.well_text")
	var refusals_before: int = panel.refusal_attempts()
	_smoke_key(KEY_ENTER)
	_check(not panel.confirm_open(), "refuse.well_no_confirm")
	_check(panel.unlock_requests() == 1, "refuse.well_no_request")
	_check(panel.refusal_attempts() == refusals_before + 1, "refuse.well_counted")
	_check(panel.last_announcement_kind() == "refused", "refuse.well_announce")
	_check(panel.status_text().contains("Not enough points for Community wells"), "refuse.well_reason")
	_check(panel.status_text().contains("30 needed") and panel.status_text().contains("5 available"), "refuse.well_numbers")
	_check(str(_world.core.research_checksum()) == research_after_unlock, "refuse.well_checksum")
	_check(absf(float(_world.core.research_state(SEED).get("points", 0.0)) - 5.0) < 0.001, "refuse.well_no_spend")

	_smoke_key(KEY_HOME)
	_check(panel.focused_id() == "construction.timber_frame", "refuse.focus_timber")
	_smoke_key(KEY_ENTER)
	_check(panel.unlock_requests() == 1, "refuse.completed_no_request")
	_check(panel.last_announcement_kind() == "refused", "refuse.completed_kind")
	_check(panel.status_text().contains("Already completed: Timber framing"), "refuse.completed_reason")
	_check(str(_world.core.research_checksum()) == research_after_unlock, "refuse.completed_checksum")

	while str(panel.focused_id()) != "construction.masonry":
		_smoke_key(KEY_DOWN)
	_check(panel.focused_id() == "construction.masonry", "refuse.focus_masonry")
	_smoke_key(KEY_ENTER)
	_check(panel.unlock_requests() == 1, "refuse.locked_no_request")
	_check(panel.last_announcement_kind() == "refused", "refuse.locked_kind")
	_check(
		panel.status_text().contains("Age locked: Masonry construction")
		and panel.status_text().contains("Masonry age"),
		"refuse.locked_reason"
	)
	_check(str(_world.core.research_checksum()) == research_after_unlock, "refuse.locked_checksum")

	# Synthetic prerequisites-missing state (presentation refresh only).
	var synthetic: Dictionary = _world.core.research_state(SEED).duplicate(true)
	var synthetic_nodes: Array = synthetic.get("nodes", [])
	var aqueduct_seen := false
	for raw in synthetic_nodes:
		if not (raw is Dictionary):
			continue
		var entry: Dictionary = raw
		if str(entry.get("id", "")) == "utilities.aqueduct":
			entry["age_locked"] = false
			entry["prerequisites_met"] = false
			entry["affordable"] = true
			entry["available"] = false
			aqueduct_seen = true
			break
	_check(aqueduct_seen, "prereq.fixture")
	panel.refresh(synthetic)
	_check(panel.row_status_code("utilities.aqueduct") == "prerequisites_missing", "prereq.code")
	_check(panel.row_status("utilities.aqueduct") == "Prerequisites missing", "prereq.label")
	_check(panel.row_text("utilities.aqueduct").contains("Prerequisites missing"), "prereq.text")
	_smoke_key(KEY_HOME)
	for _step in 3:
		_smoke_key(KEY_DOWN)
	_check(panel.focused_id() == "utilities.aqueduct", "prereq.focus")
	_smoke_key(KEY_ENTER)
	_check(panel.unlock_requests() == 1, "prereq.no_request")
	_check(panel.last_announcement_kind() == "refused", "prereq.kind")
	_check(
		panel.status_text().contains("Prerequisites missing for Aqueducts")
		and panel.status_text().contains("Community wells"),
		"prereq.reason"
	)
	_check(str(_world.core.research_checksum()) == research_after_unlock, "prereq.checksum")
	_check(
		int(_world.core.research_state(SEED).get("completed_count", 0)) == 2,
		"prereq.bridge_unchanged"
	)
	_world._refresh_research_panel()
	_check(panel.row_status_code("utilities.aqueduct") == "age_locked", "prereq.restored_real")

	# Direct bridge refusals leave the pool unchanged with stable codes.
	var duplicate: Dictionary = _world.core.research_unlock(SEED, "construction.timber_frame")
	_check(not bool(duplicate.get("ok", true)), "bridge.duplicate_ok_false")
	_check(str(duplicate.get("error_code", "")) == "already_unlocked", "bridge.duplicate_code")
	var locked: Dictionary = _world.core.research_unlock(SEED, "construction.masonry")
	_check(not bool(locked.get("ok", true)), "bridge.locked_ok_false")
	_check(str(locked.get("error_code", "")) == "age_locked", "bridge.locked_code")
	var poor: Dictionary = _world.core.research_unlock(SEED, "utilities.well")
	_check(not bool(poor.get("ok", true)), "bridge.poor_ok_false")
	_check(str(poor.get("error_code", "")) == "insufficient_research", "bridge.poor_code")
	_check(str(_world.core.research_checksum()) == research_after_unlock, "bridge.refusals_readonly")

	# --- EN/DE labels and pseudo-expanded a11y bounds -----------------------
	var en_title: String = panel.title_text()
	var en_hint: String = panel.hint_text()
	var en_close: String = panel.close_button().text
	var en_group: String = str(panel.group_labels()[0])
	var en_timber: String = panel.row_text("construction.timber_frame")
	var en_farming: String = panel.row_text("industry.farming")
	var en_well: String = panel.row_text("utilities.well")
	var en_masonry: String = panel.row_text("construction.masonry")
	var en_a11y: Dictionary = panel.accessibility_snapshot()
	_check(_a11y_bounded(en_a11y), "i18n.en_a11y")
	_world.i18n.set_locale("de")
	panel.configure(_world.i18n)
	var de_title: String = panel.title_text()
	var de_hint: String = panel.hint_text()
	var de_close: String = panel.close_button().text
	var de_group: String = str(panel.group_labels()[0])
	var de_timber: String = panel.row_text("construction.timber_frame")
	var de_farming: String = panel.row_text("industry.farming")
	var de_well: String = panel.row_text("utilities.well")
	var de_masonry: String = panel.row_text("construction.masonry")
	_check(de_title == "Forschung" and de_title != en_title, "i18n.title")
	_check(de_hint != en_hint and not de_hint.contains("!base."), "i18n.hint")
	_check(de_close == "Schließen" and de_close != en_close, "i18n.close")
	_check(de_group == "Holz (3)" and de_group != en_group, "i18n.group")
	_check(de_timber.contains("Holzbauweise") and de_timber.contains("Abgeschlossen"), "i18n.completed")
	_check(de_farming.contains("Ackerbau") and de_farming.contains("Abgeschlossen"), "i18n.farming")
	_check(de_well.contains("Nicht genug Punkte"), "i18n.points")
	_check(de_masonry.contains("Mauerwerksbau") and de_masonry.contains("Zeitalter gesperrt"), "i18n.age_locked")
	_check(de_masonry.contains("Voraussetzungen: Holzbauweise"), "i18n.prereq")
	_check(de_masonry.contains("Tragender Ziegel"), "i18n.unlock")
	_check(
		not de_title.contains("!base.")
		and not de_hint.contains("!base.")
		and not de_timber.contains("!base.ui.")
		and not de_masonry.contains("!base.ui."),
		"i18n.raw"
	)
	_check(_a11y_bounded(panel.accessibility_snapshot()), "i18n.de_a11y")
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	_check(panel.title_text() == en_title, "i18n.restore")

	var long_text := "«" + "Long pseudo expanded research text ".repeat(5) + "»"
	var pseudo_table := {}
	for key in PSEUDO_KEYS:
		pseudo_table[str(key)] = long_text
	_world.i18n.set_override_table(pseudo_table)
	panel.configure(_world.i18n)
	_check(not panel.title_text().is_empty(), "pseudo.title")
	_check(
		panel.title_text().length() <= A11Y_LIMIT
		and panel.subtitle_text().length() <= A11Y_LIMIT
		and panel.hint_text().length() <= A11Y_LIMIT
		and panel.close_button().text.length() <= A11Y_LIMIT
		and str(panel.group_labels()[0]).length() <= A11Y_LIMIT
		and panel.status_text().length() <= A11Y_LIMIT
		and panel.row_prerequisite_text("construction.masonry").length() <= A11Y_LIMIT
		and panel.row_unlock_text("construction.masonry").length() <= A11Y_LIMIT,
		"pseudo.labels_bounded"
	)
	_check(_a11y_bounded(panel.accessibility_snapshot()), "i18n.pseudo_a11y")
	_world.i18n.set_override_table({})
	panel.configure(_world.i18n)
	_check(panel.title_text() == en_title, "pseudo.restore")

	# --- pad opens, navigates, refuses, and closes; toggle also closes ------
	_smoke_key(KEY_ESCAPE)
	_check(not panel.is_open(), "pad.closed_before")
	_world._build_pad.grab_focus()
	_pad(_world, JOY_BUTTON_MISC3)
	_check(panel.is_open(), "pad.misc3_open")
	_check(panel.focused_id() == "construction.timber_frame", "pad.initial_focus")
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(panel.focused_id() == "industry.farming", "pad.dpad_down")
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(panel.focused_id() == "utilities.well", "pad.dpad_down_well")
	_pad(_world, JOY_BUTTON_A)
	_check(not panel.confirm_open(), "pad.a_refuses_unavailable")
	_check(panel.unlock_requests() == 1, "pad.a_no_request")
	_check(panel.status_text().contains("Not enough points for Community wells"), "pad.a_reason")
	_pad(_world, JOY_BUTTON_DPAD_UP)
	_check(panel.focused_id() == "industry.farming", "pad.dpad_up")
	_pad(_world, JOY_BUTTON_B)
	_check(not panel.is_open(), "pad.b_close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "pad.no_pause")
	_pad(_world, JOY_BUTTON_MISC3)
	_check(panel.is_open(), "pad.toggle_reopen")
	_pad(_world, JOY_BUTTON_MISC3)
	_check(not panel.is_open(), "pad.toggle_close")
	owner = _world.get_viewport().gui_get_focus_owner()
	_check(owner == _world._build_pad, "pad.focus_return")

	# --- photo mode hides and blocks the panel and HUD button --------------
	_smoke_key(KEY_R, true)
	_check(panel.is_open(), "photo.open_before")
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(not panel.is_open(), "photo.closed")
	_check(not panel.visible, "photo.panel_hidden")
	_check(not _world.research_button.visible, "photo.button_hidden")
	_smoke_key(KEY_R, true)
	_check(not panel.is_open(), "photo.ctrl_r_blocked")
	_pad(_world, JOY_BUTTON_MISC3)
	_check(not panel.is_open(), "photo.pad_blocked")
	_check(not _world._toggle_research_panel(), "photo.toggle_blocked")
	_check(_world._exit_photo_mode(), "photo.exit")
	_check(panel.visible, "photo.panel_visible_restored")
	_check(_world.research_button.visible, "photo.button_restored")
	_check(not panel.is_open(), "photo.stays_closed")
	_smoke_key(KEY_R, true)
	_check(panel.is_open(), "photo.reopen_after")
	_check(_check_esc(panel), "photo.final_close")

	# --- readonly across the whole browse flow ------------------------------
	var readonly_ok := true
	readonly_ok = _check(
		str(_world.core.world_placement_checksum()) == placement_before,
		"readonly.placements"
	) and readonly_ok
	readonly_ok = _check(
		str(_world.core.construction_checksum()) == construction_before,
		"readonly.construction"
	) and readonly_ok
	readonly_ok = _check(
		str(_world.core.population_checksum()) == population_before,
		"readonly.population"
	) and readonly_ok
	readonly_ok = _check(
		str(_world.core.economy_checksum()) == economy_before,
		"readonly.economy"
	) and readonly_ok
	readonly_ok = _check(
		str(_world.core.services_checksum()) == services_before,
		"readonly.services"
	) and readonly_ok
	readonly_ok = _check(
		str(_world.core.utilities_checksum()) == utilities_before,
		"readonly.utilities"
	) and readonly_ok
	readonly_ok = _check(
		FileAccess.file_exists(save_path) == save_existed_before,
		"readonly.no_save"
	) and readonly_ok
	_check(readonly_ok, "marker.readonly")
	_check(_world.core.research_checksum() == research_after_unlock, "marker.final_checksum")

	_restore_and_report()


func _restore_and_report() -> void:
	MenuSettings.apply_reduced_motion(false)
	if _world != null and _world.i18n != null:
		_world.i18n.set_override_table({})
	_report()


func _report() -> void:
	if _failures.is_empty():
		print(
			"RESEARCH_UI status=ok checks=%d open=1 rows=%d nav=1 locked=1 confirm=1 cancel=1 unlock=1 spend=1 pad=1 readonly=1 i18n=1 restrict=1"
			% [_checks, EXPECTED_ROWS]
		)
		get_tree().quit(0)
		return
	push_error("Research UI smoke failed: " + ", ".join(_failures))
	print("RESEARCH_UI status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)


func _smoke_key(code: int, ctrl: bool = false, shift: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	_world._unhandled_input(event)


func _pad(world, button: int) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	world._input(event)


func _check_esc(panel) -> bool:
	_check(panel.handle_key(KEY_ESCAPE), "close.key")
	return not panel.is_open()


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in [
		"title", "panel", "description", "subtitle", "hint", "empty",
		"status", "live", "close",
	]:
		var value := str(snapshot.get(field, ""))
		if value.length() > A11Y_LIMIT or value.contains("!base."):
			return false
	for field in ["title", "panel", "description", "hint", "live", "close"]:
		if str(snapshot.get(field, "")).is_empty():
			return false
	for group in snapshot.get("groups", []):
		var entry: Dictionary = group
		for field in ["name", "description"]:
			var value := str(entry.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base.") or value.is_empty():
				return false
	for row in snapshot.get("rows", []):
		var entry: Dictionary = row
		for field in ["name", "description", "status", "cost_text", "unlock_text"]:
			var value := str(entry.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base.") or value.is_empty():
				return false
		if str(entry.get("name", "")).is_empty() \
				or str(entry.get("description", "")).is_empty():
			return false
	var confirm: Dictionary = snapshot.get("confirm", {})
	if bool(confirm.get("open", false)):
		for field in [
			"text", "description", "cancel", "cancel_description",
			"confirm", "confirm_description",
		]:
			var value := str(confirm.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base.") or value.is_empty():
				return false
	return true
