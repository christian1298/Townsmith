extends Node

## Headless contract for status filtering in the Ctrl+R research tree modal
## (docs/61, docs/100, docs/101, docs/102).
##
## Boots the real `world_placement.tscn` and drives the real panel, world
## handler, and bridge:
##   - focusable All / Available / Completed / Locked chips with deterministic
##     counts derived from every unique node in the actual research state;
##   - every status filter and combination with the live search query, with
##     Locked mapping age_locked, prerequisites_missing, and not_enough_points;
##   - age grouping/order, honest visible/total headers and result status,
##     query/filter no-match vs true-empty copy, and hidden focused-row fallback;
##   - status filter reset on open, preserved across open refreshes, with empty
##     query + All preserving the exact unfiltered tree;
##   - confirm/unlock only for visible available rows; filtered-out rows cannot
##     be triggered; completed/age-locked/prerequisites-missing/unaffordable
##     refusal reasons stay exact and never emit an unlock request;
##   - keyboard/pad focus ring across Search, Clear, chips, rows, Close with
##     Left/Right/Enter/Space/A activation, RTL mirroring, typed-key isolation,
##     bounded live announcements, reduced motion, and photo hide/block;
##   - EN/DE strings, bounded pseudo-expanded copy, and no unauthorized bridge
##     mutation (only two explicit confirmed unlocks change the pool).
##
## Run with `--headless`; prints exactly:
##   RESEARCH_STATUS_FILTER status=ok checks=<n> all=1 available=1 completed=1 locked=1 search=1 counts=1 nomatch=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const ResearchPanel = preload("res://research_panel.gd")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")

const A11Y_LIMIT := 120
const EXPECTED_ROWS := 14
const SEED := 2026
const FILTER_NO_MATCH_EN := "No technologies match this status filter."
const FILTER_NO_MATCH_DE := "Keine Technologien passen zu diesem Statusfilter."
const SEARCH_NO_MATCH_EN := "No technologies match this search."
const EMPTY_EN := "No technologies in the research tree."
const LOCKED_CODES := ["age_locked", "prerequisites_missing", "not_enough_points"]
const FILTER_I18N_KEYS := [
	"base.ui.research.filter.label",
	"base.ui.research.filter.a11y_name",
	"base.ui.research.filter.a11y_desc",
	"base.ui.research.filter.all",
	"base.ui.research.filter.available",
	"base.ui.research.filter.completed",
	"base.ui.research.filter.locked",
	"base.ui.research.filter.chip",
	"base.ui.research.filter.chip_a11y",
	"base.ui.research.filter.chip_desc",
	"base.ui.research.filter_no_match",
	"base.ui.research.hint_filter",
	"base.ui.research.search.result",
	"base.ui.research.search.announce",
	"base.ui.research.search.announce_empty",
	"base.ui.research.no_match",
]

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _panel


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
	_world.i18n.set_override_table({})
	_world.reset_notification_history()

	_panel = _world.research_panel
	if not _check(_panel != null, "setup.panel"):
		_restore_and_report()
		return
	if not _check(not _panel.is_open(), "setup.closed"):
		_restore_and_report()
		return

	var state0: Dictionary = _world.core.research_state(SEED)
	_check(bool(state0.get("ok", false)), "baseline.state_ok")
	_check(int(state0.get("node_count", 0)) == EXPECTED_ROWS, "baseline.tree_14")
	_check(int(state0.get("completed_count", 0)) == 0, "baseline.completed_0")
	var placement_before := str(_world.core.world_placement_checksum())
	var construction_before := str(_world.core.construction_checksum())
	var population_before := str(_world.core.population_checksum())
	var economy_before := str(_world.core.economy_checksum())
	var services_before := str(_world.core.services_checksum())
	var utilities_before := str(_world.core.utilities_checksum())
	var research_before := str(_world.core.research_checksum())
	var save_path: String = _world.save_path
	var save_existed_before := FileAccess.file_exists(save_path)

	# --- open: empty query + All is the exact unfiltered tree ------------
	_world._build_pad.grab_focus()
	_smoke_key(KEY_R, true)
	await get_tree().process_frame
	_check(_panel.is_open(), "open.ctrl_r")
	_check(_panel.row_count() == EXPECTED_ROWS, "open.rows_14")
	_check(_panel.total_count() == EXPECTED_ROWS, "open.total_14")
	_check(_panel.status_filter() == "all", "open.filter_all")
	_check(not _panel.status_filter_active(), "open.filter_inactive")
	_check(not _panel.filter_active(), "open.not_filtered")
	_check(_panel.status_chip_ids() == ["all", "available", "completed", "locked"], "open.chip_order")
	_check(_panel.status_chip_counts() == {
		"all": 14, "available": 3, "completed": 0, "locked": 11,
	}, "open.counts")
	_check(_panel.status_chip_text("all") == "All (14)", "open.chip_all")
	_check(_panel.status_chip_text("available") == "Available (3)", "open.chip_available")
	_check(_panel.status_chip_text("completed") == "Completed (0)", "open.chip_completed")
	_check(_panel.status_chip_text("locked") == "Locked (11)", "open.chip_locked")
	_check(_panel.status_filter_label_text() == "Status", "open.filter_label")
	_check(_panel.status_chip_selected("all"), "open.chip_selected_all")
	_check(not _panel.status_chip_selected("locked"), "open.chip_unselected_locked")
	_check(_panel.status_chip_node("all").focus_mode == Control.FOCUS_ALL, "open.chip_focus_mode")
	_check(_panel.filter_bar_visible(), "open.filter_bar")
	_check(_panel.group_ids() == ["wood", "masonry", "industrial", "modern", "information"], "open.groups")
	_check(_panel.group_labels()[0] == "Wood (3)", "open.group_unfiltered")
	_check(not _panel.filter_status_visible(), "open.result_hidden")
	_check(not _panel.empty_visible(), "open.no_empty")
	_check(not _panel.is_no_match(), "open.not_nomatch")
	_check(_panel.focused_kind() == "row" and _panel.focused_id() == "construction.timber_frame", "open.focus_first")
	_check(_panel.focus_ring_style_ok(), "open.focus_ring")
	_check(_panel.last_reveal_instant(), "open.reduced_instant")
	_check(not UiMotion.is_active(_panel.panel_node()), "open.no_tween")
	_check(_a11y_bounded(_panel.accessibility_snapshot()), "open.a11y_bounds")

	# --- pad reaches chips from Search and activates Available ------------
	_smoke_key(KEY_F, true)
	_check(_panel.focused_kind() == "search", "pad.seed_search")
	_check(_panel.clear_button().disabled, "pad.clear_disabled")
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(_panel.focused_kind() == "status_chip", "pad.right_to_chip")
	_check(_panel.focused_chip() == "all", "pad.right_first_chip")
	_check(_focus_is(_panel.status_chip_node("all")), "pad.chip_owner")
	_check(_panel.hint_text().contains("filter"), "pad.chip_hint")
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(_panel.focused_chip() == "available", "pad.right_available")
	_pad(_world, JOY_BUTTON_A)
	_check(_panel.status_filter() == "available", "available.activated_pad")
	_check(_panel.status_chip_selected("available") and not _panel.status_chip_selected("all"), "available.selected")
	_check(_panel.row_ids() == [
		"construction.timber_frame", "industry.farming", "utilities.well",
	], "available.rows")
	_check(_panel.group_ids() == ["wood"], "available.groups")
	_check(_panel.group_labels()[0] == "Wood (3 of 3)", "available.group_count")
	_check(_panel.filter_status_visible() and _panel.filter_status_text() == "3 of 14 technologies", "available.result")
	_check(_panel.status_chip_counts() == {
		"all": 14, "available": 3, "completed": 0, "locked": 11,
	}, "available.counts_all_nodes")
	_check(_panel.last_announcement_kind() == "filter", "available.announce_kind")
	_check(_panel.last_announcement() == "Showing 3 of 14 technologies.", "available.announce_text")
	_check(_panel.focused_kind() == "status_chip" and _panel.focused_chip() == "available", "available.focus_kept")
	_check(_a11y_bounded(_panel.accessibility_snapshot()), "available.a11y_bounds")

	# --- Completed with zero nodes is a distinct filter no-match ----------
	_smoke_key(KEY_RIGHT)
	_check(_panel.focused_kind() == "status_chip" and _panel.focused_chip() == "completed", "completed.focus_right")
	_check(_panel.status_filter() == "available", "completed.focus_does_not_apply")
	_smoke_key(KEY_ENTER)
	_check(_panel.status_filter() == "completed", "completed.activated_key")
	_check(_panel.row_count() == 0 and not _panel.rows_visible(), "completed.no_rows")
	_check(_panel.empty_visible() and _panel.empty_text() == FILTER_NO_MATCH_EN, "completed.filter_nomatch_copy")
	_check(_panel.empty_text() != EMPTY_EN and _panel.empty_text() != SEARCH_NO_MATCH_EN, "completed.copy_distinct")
	_check(_panel.is_no_match(), "completed.nomatch_flag")
	_check(_panel.group_ids().is_empty(), "completed.no_groups")
	_check(_panel.filter_status_text() == "0 of 14 technologies", "completed.result")
	_check(_panel.last_announcement_kind() == "filter", "completed.announce_kind")
	_check(_panel.last_announcement() == "No matches. Showing 0 of 14 technologies.", "completed.announce_text")
	_check(_panel.focused_chip() == "completed", "completed.focus_kept")

	# --- Locked groups all three locked statuses (initial age_locked) -----
	_smoke_key(KEY_A)
	_check(_panel.status_filter() == "completed", "completed.key_a_idempotent")
	_smoke_key(KEY_RIGHT)
	_check(_panel.focused_chip() == "locked", "locked.focus_right")
	_smoke_key(KEY_SPACE)
	_check(_panel.status_filter() == "locked", "locked.activated_space")
	_check(_panel.row_count() == 11, "locked.rows_11")
	_check(_panel.group_ids() == ["masonry", "industrial", "modern", "information"], "locked.groups")
	_check(_panel.group_labels()[0] == "Masonry (3 of 3)", "locked.group_count")
	_check(_panel.filter_status_text() == "11 of 14 technologies", "locked.result")
	var locked_ok := true
	for id in _panel.row_ids():
		if not LOCKED_CODES.has(_panel.row_status_code(str(id))):
			locked_ok = false
	_check(locked_ok, "locked.only_locked_codes")
	_check(_panel.last_announcement() == "Showing 11 of 14 technologies.", "locked.announce")
	_smoke_key(KEY_LEFT)
	_check(_panel.focused_chip() == "completed" and _panel.status_filter() == "locked", "locked.left_focus_only")
	_smoke_key(KEY_LEFT)
	_check(_panel.focused_chip() == "available", "locked.left_available")
	_smoke_key(KEY_LEFT)
	_check(_panel.focused_chip() == "all", "locked.left_all")
	_smoke_key(KEY_ENTER)
	_check(_panel.status_filter() == "all", "all.restored_key")
	_check(_panel.row_count() == EXPECTED_ROWS, "all.rows_14")
	_check(_panel.group_ids() == ["wood", "masonry", "industrial", "modern", "information"], "all.groups_restored")
	_check(_panel.group_labels()[0] == "Wood (3)", "all.group_unfiltered")
	_check(not _panel.filter_status_visible(), "all.result_hidden")
	_check(not _panel.is_no_match() and not _panel.empty_visible(), "all.no_nomatch")

	# --- programmatic setter validation and combination with search -------
	_panel.set_status_filter("bogus", false)
	_check(_panel.status_filter() == "all", "setter.invalid_ignored")
	_panel.set_status_filter("available", true)
	_check(_panel.status_filter() == "available" and _panel.row_count() == 3, "setter.available")
	_smoke_key(KEY_F, true)
	_type_query("timber")
	_check(_panel.row_ids() == ["construction.timber_frame"], "combo.timber_available")
	_check(_panel.group_labels()[0] == "Wood (1 of 3)", "combo.timber_group")
	_check(_panel.filter_status_text() == "1 of 14 technologies", "combo.timber_result")
	_check(_panel.status_chip_counts() == {
		"all": 14, "available": 3, "completed": 0, "locked": 11,
	}, "combo.counts_unfiltered")
	_panel.set_status_filter("locked", true)
	_check(_panel.row_ids() == ["construction.masonry"], "combo.timber_locked")
	_check(_panel.group_labels()[0] == "Masonry (1 of 3)", "combo.timber_locked_group")
	_panel.set_status_filter("completed", true)
	_check(_panel.row_count() == 0 and _panel.is_no_match(), "combo.timber_completed_empty")
	_check(_panel.empty_text() == SEARCH_NO_MATCH_EN, "combo.search_nomatch_copy")
	_check(_panel.filter_status_text() == "0 of 14 technologies", "combo.empty_result")
	_panel.clear_search(true)
	_check(_panel.status_filter() == "completed" and _panel.row_count() == 0, "combo.clear_keeps_filter")
	_check(_panel.empty_text() == FILTER_NO_MATCH_EN, "combo.filter_nomatch_after_clear")
	_type_query("solar")
	_panel.set_status_filter("locked", true)
	_check(_panel.row_ids() == ["utilities.solar"], "combo.solar_locked")
	_panel.set_status_filter("available", true)
	_check(_panel.row_count() == 0 and _panel.empty_text() == SEARCH_NO_MATCH_EN, "combo.solar_available_empty")
	_panel.set_status_filter("all", true)
	_check(_panel.row_ids() == ["utilities.solar"], "combo.solar_all")
	_panel.clear_search(true)
	_check(_panel.row_count() == EXPECTED_ROWS, "combo.clear_all_rows")

	# --- Locked subtype mapping, counts, refusals, refresh preservation ----
	var synthetic: Dictionary = _world.core.research_state(SEED).duplicate(true)
	for raw in synthetic.get("nodes", []):
		if not (raw is Dictionary):
			continue
		var entry: Dictionary = raw
		match str(entry.get("id", "")):
			"utilities.aqueduct":
				entry["age_locked"] = false
				entry["prerequisites_met"] = false
				entry["affordable"] = true
				entry["available"] = false
			"utilities.well":
				entry["affordable"] = false
				entry["available"] = false
	_panel.set_status_filter("locked", true)
	_panel.refresh(synthetic)
	_check(_panel.status_filter() == "locked", "refresh.filter_preserved")
	_check(_panel.status_chip_counts() == {
		"all": 14, "available": 2, "completed": 0, "locked": 12,
	}, "synthetic.counts")
	_check(_panel.status_chip_text("available") == "Available (2)", "synthetic.chip_available")
	_check(_panel.status_chip_text("locked") == "Locked (12)", "synthetic.chip_locked")
	_check(_panel.row_status_code("utilities.aqueduct") == "prerequisites_missing", "synthetic.prereq_code")
	_check(_panel.row_status_code("utilities.well") == "not_enough_points", "synthetic.points_code")
	_check(_panel.row_status_code("construction.masonry") == "age_locked", "synthetic.locked_code")
	_check(_panel.row_status_code("construction.masonry") == "age_locked", "synthetic.age_locked_in_locked")
	_check(_panel.row_count() == 12, "synthetic.locked_rows_12")
	_check(_panel.filter_status_text() == "12 of 14 technologies", "synthetic.result")
	_check(_panel.row_ids().has("utilities.aqueduct") and _panel.row_ids().has("utilities.well"), "synthetic.locked_includes_subtypes")
	_check(not _panel.row_ids().has("construction.timber_frame"), "synthetic.available_excluded")
	# Prerequisites-missing refusal while filtered.
	_type_query("aqueduct")
	_smoke_key(KEY_DOWN)
	_check(_panel.focused_id() == "utilities.aqueduct", "synthetic.prereq_focus")
	var refusals_before: int = _panel.refusal_attempts()
	_smoke_key(KEY_ENTER)
	_check(not _panel.confirm_open(), "synthetic.prereq_no_confirm")
	_check(_panel.unlock_requests() == 0, "synthetic.prereq_no_request")
	_check(_panel.refusal_attempts() == refusals_before + 1, "synthetic.prereq_refused_count")
	_check(_panel.last_announcement_kind() == "refused", "synthetic.prereq_kind")
	_check(
		_panel.status_text().contains("Prerequisites missing for Aqueducts")
		and _panel.status_text().contains("Community wells"),
		"synthetic.prereq_reason"
	)
	_clear_query_keep_focus()
	# Real refresh restores states while keeping the Locked filter.
	_world._refresh_research_panel()
	_check(_panel.status_filter() == "locked", "realrefresh.filter_preserved")
	_check(_panel.status_chip_counts() == {
		"all": 14, "available": 3, "completed": 0, "locked": 11,
	}, "realrefresh.counts")
	_check(_panel.row_count() == 11, "realrefresh.rows_11")
	_check(_panel.row_status_code("utilities.aqueduct") == "age_locked", "realrefresh.aqueduct_restored")
	_check(_panel.row_status_code("utilities.well") == "available", "realrefresh.well_restored")
	_check(_panel.focused_kind() == "status_chip" or _panel.focused_kind() == "search" \
		or _panel.focused_kind() == "row", "realrefresh.focus_valid")

	# --- filtered age-locked refusal stays exact ---------------------------
	_type_query("aqueduct")
	_smoke_key(KEY_DOWN)
	_check(_panel.focused_id() == "utilities.aqueduct", "refuse.locked_focus")
	refusals_before = _panel.refusal_attempts()
	_smoke_key(KEY_ENTER)
	_check(not _panel.confirm_open() and _panel.unlock_requests() == 0, "refuse.locked_no_confirm")
	_check(_panel.refusal_attempts() == refusals_before + 1, "refuse.locked_counted")
	_check(_panel.last_announcement_kind() == "refused", "refuse.locked_kind")
	_check(
		_panel.status_text() == "Age locked: Aqueducts requires the Masonry age.",
		"refuse.locked_exact_reason"
	)
	_check(str(_world.core.research_checksum()) == research_before, "refuse.locked_readonly")

	# --- confirm cancelled by hiding node with a status filter ------------
	_clear_query_keep_focus()
	_panel.set_status_filter("available", false)
	_type_query("timber")
	_smoke_key(KEY_DOWN)
	_check(_panel.focused_id() == "construction.timber_frame", "confirm.focus_timber")
	_smoke_key(KEY_ENTER)
	_check(_panel.confirm_open() and _panel.confirm_node_id() == "construction.timber_frame", "confirm.open")
	_check(_panel.confirm_focus() == "cancel", "confirm.default_cancel")
	_check(_panel.confirm_text() == "Unlock Timber framing for 20 points?", "confirm.text_cost")
	_check(_panel.unlock_requests() == 0, "confirm.no_request_yet")
	_panel.set_status_filter("completed", true)
	_check(not _panel.confirm_open(), "confirm.closed_when_filtered_out")
	_check(_panel.status_filter() == "completed" and _panel.row_count() == 0, "confirm.filter_applied")
	_check(_panel.unlock_requests() == 0, "confirm.filtered_no_request")
	_check(str(_world.core.research_checksum()) == research_before, "confirm.filtered_readonly")
	var refusals_frozen: int = _panel.refusal_attempts()
	_panel._activate_row("construction.timber_frame")
	_panel._open_confirm("construction.timber_frame")
	_check(not _panel.confirm_open(), "filtered_out.cannot_confirm")
	_check(_panel.unlock_requests() == 0 and _panel.refusal_attempts() == refusals_frozen, "filtered_out.no_effect")
	_check(_panel.focused_kind() == "search", "filtered_out.focus_fallback_search")

	# --- explicit confirmed unlocks only for visible available rows -------
	_panel.set_status_filter("available", false)
	_type_query("timber")
	_smoke_key(KEY_DOWN)
	_check(_panel.focused_id() == "construction.timber_frame", "unlock.focus_timber")
	_smoke_key(KEY_ENTER)
	_check(_panel.confirm_open() and _panel.confirm_focus() == "cancel", "unlock.confirm_cancel_default")
	_smoke_key(KEY_ESCAPE)
	_check(not _panel.confirm_open() and _panel.is_open(), "unlock.cancel_keeps_modal")
	_check(_panel.unlock_requests() == 0, "unlock.cancel_no_request")
	_smoke_key(KEY_ENTER)
	_check(_panel.confirm_open(), "unlock.reopen_confirm")
	_smoke_key(KEY_RIGHT)
	_check(_panel.confirm_focus() == "confirm", "unlock.confirm_focus")
	_smoke_key(KEY_ENTER)
	_check(_panel.unlock_requests() == 1, "unlock.request_once")
	_check(not _panel.confirm_open(), "unlock.confirm_closed")
	_check(int(_world.core.research_state(SEED).get("completed_count", 0)) == 1, "unlock.completed_1")
	_check(absf(float(_world.core.research_state(SEED).get("points", 0.0)) - 30.0) < 0.001, "unlock.points_30")
	_check(_panel.status_filter() == "available", "unlock.filter_preserved")
	_check(_panel.status_chip_counts() == {
		"all": 14, "available": 2, "completed": 1, "locked": 11,
	}, "unlock.counts_after_timber")
	_check(_panel.status_chip_text("completed") == "Completed (1)", "unlock.chip_completed")
	_check(_panel.row_ids() == [], "unlock.search_hides_completed")
	_check(_panel.empty_text() == SEARCH_NO_MATCH_EN, "unlock.search_nomatch_copy")
	_check(_panel.focused_kind() == "search", "unlock.focus_fallback_search")
	_check(_panel.status_text().contains("Researched Timber framing"), "unlock.status")
	_check(_panel.last_announcement_kind() == "unlock", "unlock.announce_kind")
	_clear_query_keep_focus()
	_check(_panel.row_ids() == ["industry.farming", "utilities.well"], "unlock.available_rows")
	_check(_panel.focused_kind() == "search", "unlock.focus_search_after_clear")
	_smoke_key(KEY_DOWN)
	_check(_panel.focused_kind() == "row" and _panel.focused_id() == "industry.farming", "unlock.focus_first_visible")

	# Second unlock: farming from the Available + search combination.
	_type_query("farming")
	_smoke_key(KEY_DOWN)
	_check(_panel.focused_id() == "industry.farming", "unlock2.focus")
	_smoke_key(KEY_ENTER)
	_check(_panel.confirm_open() and _panel.confirm_text() == "Unlock Crop farming for 25 points?", "unlock2.confirm")
	_smoke_key(KEY_RIGHT)
	_smoke_key(KEY_ENTER)
	_check(_panel.unlock_requests() == 2, "unlock2.request_once")
	_check(int(_world.core.research_state(SEED).get("completed_count", 0)) == 2, "unlock2.completed_2")
	_check(absf(float(_world.core.research_state(SEED).get("points", 0.0)) - 5.0) < 0.001, "unlock2.points_5")
	_check(_panel.status_chip_counts() == {
		"all": 14, "available": 0, "completed": 2, "locked": 12,
	}, "unlock2.counts")
	_check(_panel.status_chip_text("available") == "Available (0)", "unlock2.chip_available")
	_check(_panel.status_chip_text("completed") == "Completed (2)", "unlock2.chip_completed")
	_check(_panel.status_chip_text("locked") == "Locked (12)", "unlock2.chip_locked")
	_check(_panel.row_count() == 0 and _panel.is_no_match(), "unlock2.available_empty")
	_check(_panel.empty_text() == SEARCH_NO_MATCH_EN, "unlock2.search_nomatch_copy")
	_clear_query_keep_focus()
	_check(_panel.empty_text() == FILTER_NO_MATCH_EN, "unlock2.filter_nomatch_copy")

	# Refusals exact under filters after unlocks.
	_panel.set_status_filter("locked", false)
	_type_query("well")
	_smoke_key(KEY_DOWN)
	_check(_panel.focused_id() == "utilities.well", "refuse.points_focus")
	_check(_panel.row_status_code("utilities.well") == "not_enough_points", "refuse.points_code")
	refusals_before = _panel.refusal_attempts()
	_smoke_key(KEY_ENTER)
	_check(not _panel.confirm_open() and _panel.unlock_requests() == 2, "refuse.points_no_request")
	_check(_panel.refusal_attempts() == refusals_before + 1, "refuse.points_counted")
	_check(
		_panel.status_text() == "Not enough points for Community wells: 30 needed, 5 available.",
		"refuse.points_exact_reason"
	)
	_panel.set_status_filter("completed", false)
	_check(_panel.row_ids() == [], "refuse.completed_filtered_out")
	_panel.clear_search(false)
	_check(_panel.row_ids() == ["construction.timber_frame", "industry.farming"], "refuse.completed_rows")
	_type_query("timber")
	_smoke_key(KEY_DOWN)
	_check(_panel.focused_id() == "construction.timber_frame", "refuse.completed_focus")
	_smoke_key(KEY_ENTER)
	_check(not _panel.confirm_open() and _panel.unlock_requests() == 2, "refuse.completed_no_request")
	_check(_panel.status_text() == "Already completed: Timber framing.", "refuse.completed_exact_reason")
	_clear_query_keep_focus()

	# --- focus/pad/RTL/chip ring and hidden focused row fallback ----------
	_panel.set_status_filter("all", false)
	_check(_panel.row_count() == EXPECTED_ROWS, "focus.all_rows")
	_check(_panel.focus_ring_style_ok(), "focus.ring_includes_chips")
	_smoke_key(KEY_F, true)
	_check(_panel.focused_kind() == "search", "focus.search")
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(_panel.focused_chip() == "all", "focus.pad_right_chip")
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(_panel.focused_chip() == "available", "focus.pad_right_chip2")
	_pad(_world, JOY_BUTTON_DPAD_LEFT)
	_check(_panel.focused_chip() == "all", "focus.pad_left_chip")
	_pad(_world, JOY_BUTTON_DPAD_LEFT)
	_check(_panel.focused_kind() == "search", "focus.pad_left_search")
	_smoke_key(KEY_TAB)
	_check(_panel.focused_kind() == "status_chip" and _panel.focused_chip() == "all", "focus.tab_to_chip")
	_smoke_key(KEY_TAB)
	_check(_panel.focused_chip() == "available", "focus.tab_chip_next")
	_smoke_key(KEY_TAB)
	_check(_panel.focused_chip() == "completed", "focus.tab_chip_next2")
	_smoke_key(KEY_TAB)
	_check(_panel.focused_chip() == "locked", "focus.tab_chip_next3")
	_smoke_key(KEY_TAB)
	_check(_panel.focused_kind() == "sort_chip" and _panel.focused_sort_chip() == "default", "focus.tab_to_sort")
	for _i in 5:
		_smoke_key(KEY_TAB)
	_smoke_key(KEY_UP)
	_check(_panel.focused_kind() == "search", "focus.up_row_search")
	_smoke_key(KEY_DOWN)
	_check(_panel.focused_kind() == "row" and _panel.focused_id() == _panel.row_ids()[0], "focus.down_search_row")

	# Hidden focused row fallback under status filter changes.
	_check(_panel._focus_row("construction.masonry", false), "focus.masonry")
	_panel.set_status_filter("locked", false)
	_check(_panel.focused_kind() == "row" and _panel.focused_id() == "construction.masonry", "focus.kept_visible")
	_panel.set_status_filter("completed", false)
	_check(_panel.focused_kind() == "row", "focus.hidden_falls_row")
	_check(_panel.focused_id() == _panel.row_ids()[0], "focus.hidden_falls_first_visible")
	_panel.set_status_filter("available", false)
	_check(_panel.row_count() == 0, "focus.available_no_rows")
	_check(_panel.focused_kind() == "search", "focus.hidden_falls_search")
	_check(_focus_is(_panel.search_node()), "focus.hidden_owner_search")
	_panel.set_status_filter("locked", false)
	_check(_panel._focus_status_chip("locked", false), "focus.chip_locked")
	_world._refresh_research_panel()
	_check(_panel.status_filter() == "locked", "focus.refresh_filter_preserved")
	_check(_panel.focused_kind() == "status_chip" and _panel.focused_chip() == "locked", "focus.refresh_chip_preserved")

	# RTL mirroring and chip bounds.
	_panel.set_status_filter("all", false)
	_panel.layout_direction = Control.LAYOUT_DIRECTION_RTL
	await get_tree().process_frame
	_check(_panel.is_layout_rtl(), "rtl.layout")
	var panel_rect: Rect2 = _panel.panel_node().get_global_rect()
	var rtl_ok := true
	for control in [
		_panel.search_node(), _panel.clear_button(), _panel.status_chip_node("all"),
		_panel.status_chip_node("available"), _panel.status_chip_node("completed"),
		_panel.status_chip_node("locked"),
	]:
		var rect: Rect2 = control.get_global_rect()
		if rect.size.x <= 0.0 or rect.position.x < panel_rect.position.x - 0.5 \
				or rect.end.x > panel_rect.end.x + 0.5:
			rtl_ok = false
	_check(rtl_ok, "rtl.chips_bounded")
	_smoke_key(KEY_F, true)
	_pad(_world, JOY_BUTTON_DPAD_LEFT)
	_check(_panel.focused_chip() == "all", "rtl.pad_left_mirrors_to_all")
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(_panel.focused_kind() == "search", "rtl.pad_right_mirrors_back")
	_pad(_world, JOY_BUTTON_DPAD_LEFT)
	_check(_panel.focused_chip() == "all", "rtl.pad_left_again")
	_smoke_key(KEY_LEFT)
	_check(_panel.focused_chip() == "available", "rtl.key_left_mirrors_next")
	_smoke_key(KEY_RIGHT)
	_check(_panel.focused_chip() == "all", "rtl.key_right_mirrors_prev")
	_panel.layout_direction = Control.LAYOUT_DIRECTION_LTR
	await get_tree().process_frame
	_check(not _panel.is_layout_rtl(), "rtl.restored_ltr")
	_smoke_key(KEY_RIGHT)
	_check(_panel.focused_chip() == "available", "ltr.key_right_next")
	_smoke_key(KEY_LEFT)
	_check(_panel.focused_chip() == "all", "ltr.key_left_prev")

	# Typed-key isolation while search owns focus.
	_smoke_key(KEY_F, true)
	_type_query("timber")
	_check(_panel.row_ids() == ["construction.timber_frame", "construction.masonry"], "keys.timber_rows")
	for code in [KEY_A, KEY_B, KEY_SPACE, KEY_P, KEY_Y, KEY_F1]:
		_check(not _panel.handle_key(code), "keys.unclaimed_%d" % code)
		_smoke_key(code)
		_check(_panel.is_open(), "keys.stays_open_%d" % code)
		_check(_panel.focused_kind() == "search", "keys.focus_%d" % code)
		_check(_panel.status_filter() == "all", "keys.filter_unchanged_%d" % code)
		_check(_panel.search_text() == "timber", "keys.query_unchanged_%d" % code)
	_check(_panel.unlock_requests() == 2, "keys.no_request")
	_panel.clear_search(false)

	# --- EN/DE, pseudo expansion, and bounded a11y ------------------------
	var en_chip_all: String = _panel.status_chip_text("all")
	var en_chip_available: String = _panel.status_chip_text("available")
	var en_chip_completed: String = _panel.status_chip_text("completed")
	var en_chip_locked: String = _panel.status_chip_text("locked")
	var en_label: String = _panel.status_filter_label_text()
	var en_hint: String = _panel.hint_text()
	_world.i18n.set_locale("de")
	_panel.configure(_world.i18n)
	_check(_panel.status_filter_label_text() == "Status", "i18n.de_label")
	_check(_panel.status_chip_text("all") == "Alle (14)" and _panel.status_chip_text("all") != en_chip_all, "i18n.de_chip_all")
	_check(_panel.status_chip_text("available") == "Verfügbar (0)" and _panel.status_chip_text("available") != en_chip_available, "i18n.de_chip_available")
	_check(_panel.status_chip_text("completed") == "Abgeschlossen (2)" and _panel.status_chip_text("completed") != en_chip_completed, "i18n.de_chip_completed")
	_check(_panel.status_chip_text("locked") == "Gesperrt (12)" and _panel.status_chip_text("locked") != en_chip_locked, "i18n.de_chip_locked")
	_panel.set_status_filter("available", true)
	_check(_panel.empty_text() == FILTER_NO_MATCH_DE and _panel.empty_text() != FILTER_NO_MATCH_EN, "i18n.de_filter_nomatch")
	_check(_panel.filter_status_text() == "0 von 14 Technologien", "i18n.de_result")
	_check(_panel.last_announcement() == "Keine Treffer. Zeige 0 von 14 Technologien.", "i18n.de_announce")
	_check(_panel._focus_status_chip("available", false), "i18n.de_focus_chip")
	_check(_panel.hint_text() != en_hint and not _panel.hint_text().contains("!base."), "i18n.de_hint_filter")
	_check(_a11y_bounded(_panel.accessibility_snapshot()), "i18n.de_a11y")
	_world.i18n.set_locale("en")
	_panel.configure(_world.i18n)
	_check(_panel.status_chip_text("all") == en_chip_all, "i18n.en_restore")
	_check(_panel.status_filter_label_text() == en_label, "i18n.en_label_restore")

	var long_text := "«" + "Long pseudo expanded research filter text ".repeat(5) + "»"
	var pseudo_table := {}
	for key in FILTER_I18N_KEYS:
		pseudo_table[str(key)] = long_text
	_world.i18n.set_override_table(pseudo_table)
	_panel.configure(_world.i18n)
	_panel.set_status_filter("available", true)
	_panel._focus_status_chip("available", false)
	_check(not _panel.status_chip_text("all").is_empty() and _panel.status_chip_text("all").length() <= A11Y_LIMIT, "pseudo.chip_text")
	_check(_panel.status_filter_label_text().length() <= A11Y_LIMIT, "pseudo.label")
	_check(_panel.empty_text().length() <= A11Y_LIMIT, "pseudo.empty")
	_check(_panel.hint_text().length() <= A11Y_LIMIT, "pseudo.hint")
	_check(_panel.last_announcement().length() <= A11Y_LIMIT, "pseudo.announce")
	for chip in _panel.accessibility_snapshot().get("status_chips", []):
		var entry: Dictionary = chip
		for field in ["text", "name", "description"]:
			var value := str(entry.get(field, ""))
			if value.length() > A11Y_LIMIT or value.is_empty() or value.contains("!base."):
				_check(false, "pseudo.chip_%s_%s" % [str(entry.get("id", "")), field])
	_check(_panel.status_filter_label_text().length() <= A11Y_LIMIT, "pseudo.label_desc")
	_check(_a11y_bounded(_panel.accessibility_snapshot()), "pseudo.a11y")
	_world.i18n.set_override_table({})
	_panel.configure(_world.i18n)
	_check(_panel.status_chip_text("all") == en_chip_all, "pseudo.restore")

	# --- true empty tree is distinct from filter no-match ------------------
	var empty_panel = ResearchPanel.new()
	add_child(empty_panel)
	await get_tree().process_frame
	empty_panel.configure(_world.i18n)
	_check(empty_panel.open({"ok": true, "nodes": []}), "empty.open")
	_check(empty_panel.row_count() == 0 and empty_panel.total_count() == 0, "empty.no_rows")
	_check(empty_panel.empty_visible() and empty_panel.empty_text() == EMPTY_EN, "empty.copy")
	_check(empty_panel.empty_text() != FILTER_NO_MATCH_EN \
		and empty_panel.empty_text() != SEARCH_NO_MATCH_EN, "empty.distinct_nomatch")
	_check(not empty_panel.is_no_match(), "empty.not_nomatch")
	_check(not empty_panel.filter_bar_visible(), "empty.filter_bar_hidden")
	_check(empty_panel.status_filter() == "all", "empty.filter_all")
	_check(empty_panel.status_chip_node("all").disabled, "empty.chip_disabled")
	_check(empty_panel.status_chip_counts() == {
		"all": 0, "available": 0, "completed": 0, "locked": 0,
	}, "empty.counts_zero")
	_check(empty_panel.focused_kind() == "close", "empty.focus_close")
	empty_panel.close()
	empty_panel.queue_free()

	# --- photo mode hides/blocks; reopen resets filter to All ------------
	_panel.set_status_filter("locked", false)
	_smoke_key(KEY_F, true)
	_type_query("solar")
	_check(_panel.row_ids() == ["utilities.solar"], "photo.before_filtered")
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(not _panel.is_open() and not _panel.visible, "photo.closed_hidden")
	_smoke_key(KEY_R, true)
	_check(not _panel.is_open(), "photo.ctrl_r_blocked")
	_pad(_world, JOY_BUTTON_MISC3)
	_check(not _panel.is_open(), "photo.pad_blocked")
	_check(not _world._toggle_research_panel(), "photo.toggle_blocked")
	_check(_world._exit_photo_mode(), "photo.exit")
	_world._build_pad.grab_focus()
	_smoke_key(KEY_R, true)
	_check(_panel.is_open(), "photo.reopen")
	_check(_panel.status_filter() == "all", "photo.filter_reset_all")
	_check(_panel.search_text() == "" and _panel.row_count() == EXPECTED_ROWS, "photo.tree_reset")
	_check(_panel.group_labels()[0] == "Wood (3)", "photo.group_unfiltered")
	_check(_panel.focused_kind() == "row" and _panel.focused_id() == "construction.timber_frame", "photo.focus_first")
	_check(_panel.handle_key(KEY_ESCAPE) and not _panel.is_open(), "photo.close")

	# --- final readonly sweep (only two confirmed unlocks changed) --------
	_check(str(_world.core.world_placement_checksum()) == placement_before, "readonly.placements")
	_check(str(_world.core.construction_checksum()) == construction_before, "readonly.construction")
	_check(str(_world.core.population_checksum()) == population_before, "readonly.population")
	_check(str(_world.core.economy_checksum()) == economy_before, "readonly.economy")
	_check(str(_world.core.services_checksum()) == services_before, "readonly.services")
	_check(str(_world.core.utilities_checksum()) == utilities_before, "readonly.utilities")
	_check(FileAccess.file_exists(save_path) == save_existed_before, "readonly.no_save")
	var research_after := str(_world.core.research_checksum())
	_check(research_after != research_before, "readonly.research_only_confirmed_changed")
	_check(_panel.unlock_requests() == 2, "readonly.request_count")
	_check(int(_world.core.research_state(SEED).get("completed_count", 0)) == 2, "readonly.completed_2")

	_restore_and_report()


func _type_query(text: String) -> void:
	if _panel.focused_kind() != "search":
		_smoke_key(KEY_F, true)
	var edit: LineEdit = _panel.search_node()
	edit.text = text
	edit.text_changed.emit(text)


func _clear_query_keep_focus() -> void:
	_panel.clear_search(false)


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


func _focus_is(control: Control) -> bool:
	return _panel.get_viewport().gui_get_focus_owner() == control


func _restore_and_report() -> void:
	MenuSettings.apply_reduced_motion(false)
	if _world != null and _world.i18n != null:
		_world.i18n.set_override_table({})
	_report()


func _report() -> void:
	if _failures.is_empty():
		print(
			"RESEARCH_STATUS_FILTER status=ok checks=%d all=1 available=1 completed=1 locked=1 search=1 counts=1 nomatch=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Research status filter smoke failed: " + ", ".join(_failures))
	print("RESEARCH_STATUS_FILTER status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in [
		"title", "panel", "description", "subtitle", "hint", "empty",
		"status", "live", "close", "search", "search_placeholder",
		"search_desc", "clear", "clear_desc", "search_status",
		"status_filter_label", "status_filter_label_desc",
	]:
		var value := str(snapshot.get(field, ""))
		if value.length() > A11Y_LIMIT or value.contains("!base."):
			return false
	for chip in snapshot.get("status_chips", []):
		var entry: Dictionary = chip
		for field in ["text", "name", "description"]:
			var value := str(entry.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base."):
				return false
		if str(entry.get("name", "")).is_empty() \
				or str(entry.get("description", "")).is_empty():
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
