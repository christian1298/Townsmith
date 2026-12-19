extends Node

## Headless contract for live search in the Ctrl+R research tree modal
## (docs/61, docs/100, docs/101, docs/102).
##
## Boots the real `world_placement.tscn` and drives the real panel, world
## handler, and bridge:
##   - live case-insensitive trimmed matching across localized node name, raw
##     name, node id, localized/raw unlock names and ids, prerequisite names
##     and ids, age label/id, cost value/text, and status label/code/key;
##   - deterministic age/cost/id order with honest per-group visible/total
##     counts, hidden empty groups, and a distinct no-match vs true-empty state;
##   - Clear search, whitespace-only queries, and session reset on reopen;
##   - focus/selection preservation, Up/Down/Tab/Page keys, scrolling clamps,
##     keyboard/pad navigation, reduced motion, RTL mirroring, a11y bounds;
##   - typed text while the search field is focused never leaks to world
##     hotkeys or closes the modal;
##   - available rows still confirm Cancel-first and emit `unlock_requested`
##     only on explicit confirmation; completed, age-locked, and unaffordable
##     filtered rows refuse locally and never mutate the bridge;
##   - EN/DE search strings differ without raw keys, pseudo-expanded copy stays
##     <=120 chars, photo mode hides/blocks, and search is presentation-only.
##
## Run with `--headless`; prints exactly:
##   RESEARCH_SEARCH status=ok checks=<n> query=1 counts=1 empty=1 clear=1 keys=1 focus=1 pad=1 confirm=1 refuse=1 i18n=1 rtl=1 photo=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const ResearchPanel = preload("res://research_panel.gd")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")

const A11Y_LIMIT := 120
const EXPECTED_ROWS := 14
const SEED := 2026
const EMPTY_EN := "No technologies in the research tree."
const NO_MATCH_EN := "No technologies match this search."
const NO_MATCH_DE := "Keine Technologien passen zu dieser Suche."
const SEARCH_I18N_KEYS := [
	"base.ui.research.group_count_filtered",
	"base.ui.research.search.label",
	"base.ui.research.search.placeholder",
	"base.ui.research.search.a11y_name",
	"base.ui.research.search.a11y_desc",
	"base.ui.research.search.clear",
	"base.ui.research.search.clear_desc",
	"base.ui.research.search.result",
	"base.ui.research.search.announce",
	"base.ui.research.search.announce_empty",
	"base.ui.research.no_match",
	"base.ui.research.hint_search",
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

	# --- open with empty query shows every node exactly as before ----------
	_world._build_pad.grab_focus()
	_smoke_key(KEY_R, true)
	await get_tree().process_frame
	_check(_panel.is_open(), "open.ctrl_r")
	_check(_panel.row_count() == EXPECTED_ROWS, "open.rows_14")
	_check(_panel.total_count() == EXPECTED_ROWS, "open.total_14")
	_check(_panel.group_ids() == ["wood", "masonry", "industrial", "modern", "information"], "open.groups")
	_check(str(_panel.group_labels()[0]).contains("Wood (3)"), "open.group_unfiltered")
	_check(_panel.search_text() == "", "open.search_empty")
	_check(not _panel.search_active(), "open.search_inactive")
	_check(_panel.filter_bar_visible(), "open.filter_bar")
	_check(_panel.search_node() != null, "open.search_node")
	_check(
		_panel.search_node().focus_mode == Control.FOCUS_ALL
		and _panel.search_node().max_length == 64
		and not _panel.search_node().placeholder_text.is_empty(),
		"open.search_field"
	)
	_check(_panel.clear_button() != null and _panel.clear_button().disabled, "open.clear_disabled")
	_check(not _panel.search_status_visible(), "open.status_hidden")
	_check(not _panel.empty_visible(), "open.no_empty")
	_check(not _panel.is_no_match(), "open.not_nomatch")
	_check(_panel.focused_kind() == "row" and _panel.focused_id() == "construction.timber_frame", "open.focus_first")
	_check(_panel.last_reveal_instant(), "reduced.instant")
	_check(not UiMotion.is_active(_panel.panel_node()), "reduced.no_tween")
	_check(_panel.focus_ring_style_ok(), "open.focus_ring")
	_check(_a11y_bounded(_panel.accessibility_snapshot()), "open.a11y_bounds")

	# --- Ctrl+F focuses the search field; typed filter changes live --------
	_smoke_key(KEY_F, true)
	_check(_panel.focused_kind() == "search", "focus.ctrl_f")
	_check(_focus_is(_panel.search_node()), "focus.owner_search")
	_check(_panel.hint_text().contains("filter"), "focus.search_hint")

	# Localized node name, case-insensitive, with outer whitespace trimmed.
	_type_query("  TIMBER FRAMING  ")
	_check(_panel.search_text() == "  TIMBER FRAMING  ", "name.raw_text")
	_check(_panel.search_active(), "name.active")
	_check(_panel.row_ids() == ["construction.timber_frame", "construction.masonry"], "name.ids")
	_check(_panel.group_ids() == ["wood", "masonry"], "name.groups")
	_check(_panel.group_labels()[0] == "Wood (1 of 3)", "name.group_count")
	_check(_panel.search_status_visible() and _panel.search_status_text() == "2 of 14 technologies", "name.result_count")
	_check(not _panel.clear_button().disabled, "name.clear_enabled")
	_check(_panel.last_announcement_kind() == "search", "name.announce_kind")
	_check(_panel.last_announcement() == "Showing 2 of 14 technologies.", "name.announce_text")
	_check(_panel.focused_kind() == "search", "name.focus_stays")
	_check(_a11y_bounded(_panel.accessibility_snapshot()), "name.a11y_bounds")

	# Node id.
	_type_query("INDUSTRY.FARM")
	_check(_panel.row_ids() == ["industry.farming"], "id.ids")
	_check(_panel.group_labels()[0] == "Wood (1 of 3)", "id.group_count")

	# Localized unlock name and raw unlock id.
	_type_query("half-timbering")
	_check(_panel.row_ids() == ["construction.masonry"], "unlock_name.ids")
	_check(_panel.group_labels()[0] == "Masonry (1 of 3)", "unlock_name.group_count")
	_type_query("STRUCTURE:HALF_TIMBER")
	_check(_panel.row_ids() == ["construction.masonry"], "unlock_id.ids")

	# Localized prerequisite name and raw prerequisite id.
	_type_query("COMMUNITY WELLS")
	_check(_panel.row_ids() == ["utilities.well", "utilities.aqueduct"], "prereq_name.ids")
	_type_query("utilities.well")
	_check(_panel.row_ids() == ["utilities.well", "utilities.aqueduct"], "prereq_id.ids")

	# Age localized label and raw age id, deterministic cost/id order.
	_type_query("  Industrial ")
	_check(
		_panel.row_ids() == [
			"industry.factory", "construction.concrete",
			"utilities.power", "construction.steel",
		],
		"age.ids_order"
	)
	_check(_panel.group_ids() == ["industrial"], "age.group_hidden_others")
	_check(_panel.group_labels()[0] == "Industrial (4 of 4)", "age.group_count")
	_check(_panel.search_status_text() == "4 of 14 technologies", "age.result_count")

	# Cost value/text.
	_type_query("2500")
	_check(_panel.row_ids() == ["construction.steel"], "cost.ids")
	_check(_panel.group_labels()[0] == "Industrial (1 of 4)", "cost.group_count")

	# Status label, status code, and status key already present in rows.
	var locked_ids := [
		"utilities.aqueduct", "construction.masonry", "services.school",
		"industry.factory", "construction.concrete", "utilities.power",
		"construction.steel", "services.hospital",
		"utilities.solar", "services.university", "construction.composite",
	]
	_type_query("AGE LOCKED")
	_check(_panel.row_ids() == locked_ids, "status_label.ids")
	_check(_panel.row_count() == 11, "status_label.count")
	_check(_panel.group_ids() == ["masonry", "industrial", "modern", "information"], "status_label.groups")
	_check(_panel.group_labels()[0] == "Masonry (3 of 3)", "status_label.group_count")
	_check(_panel.search_status_text() == "11 of 14 technologies", "status_label.result")
	_type_query("age_locked")
	_check(_panel.row_ids() == locked_ids, "status_code.ids")
	_type_query("base.ui.research.status.age_locked")
	_check(_panel.row_ids() == locked_ids, "status_key.ids")

	# Page keys and wheel scrolling still clamp while the search field owns focus.
	await get_tree().process_frame
	_check(_panel.scroll_limit() > 0, "scroll.filtered_overflow")
	_panel.scroll_to_start()
	_check(_panel.handle_key(KEY_PAGEDOWN) and _panel.scroll_offset() > 0, "scroll.page_down")
	_check(_panel.handle_key(KEY_PAGEUP) and _panel.scroll_offset() == 0, "scroll.page_up")
	_panel.scroll_to_end()
	var limit_before: int = _panel.scroll_limit()
	_panel.handle_wheel(MOUSE_BUTTON_WHEEL_DOWN)
	_check(_panel.scroll_offset() == limit_before, "scroll.wheel_clamp")
	_panel.scroll_to_start()
	_panel.handle_wheel(MOUSE_BUTTON_WHEEL_UP)
	_check(_panel.scroll_offset() == 0, "scroll.wheel_up_clamp")

	# --- no-match state is distinct from a true empty tree ----------------
	_type_query("zzzz-no-such-node")
	_check(_panel.row_count() == 0, "nomatch.zero_rows")
	_check(not _panel.rows_visible(), "nomatch.scroll_hidden")
	_check(_panel.empty_visible(), "nomatch.empty_visible")
	_check(_panel.is_no_match(), "nomatch.flag")
	_check(_panel.empty_text() == NO_MATCH_EN, "nomatch.copy")
	_check(_panel.empty_text() != EMPTY_EN, "nomatch.distinct_empty")
	_check(_panel.group_ids().is_empty() and _panel.group_labels().is_empty(), "nomatch.no_groups")
	_check(_panel.search_status_text() == "0 of 14 technologies", "nomatch.result_count")
	_check(_panel.announce_count() > 0 and _panel.last_announcement_kind() == "search", "nomatch.announce_kind")
	_check(_panel.last_announcement() == "No matches. Showing 0 of 14 technologies.", "nomatch.announce_text")
	_check(_panel.focused_kind() == "search", "nomatch.focus_search")
	_check(_a11y_bounded(_panel.accessibility_snapshot()), "nomatch.a11y_bounds")

	var empty_panel = ResearchPanel.new()
	add_child(empty_panel)
	await get_tree().process_frame
	empty_panel.configure(_world.i18n)
	_check(empty_panel.open({"ok": true, "nodes": []}), "empty.open")
	_check(empty_panel.row_count() == 0 and empty_panel.total_count() == 0, "empty.no_rows")
	_check(empty_panel.empty_visible(), "empty.visible")
	_check(empty_panel.empty_text() == EMPTY_EN, "empty.copy")
	_check(empty_panel.empty_text() != NO_MATCH_EN, "empty.distinct_nomatch")
	_check(not empty_panel.is_no_match(), "empty.not_nomatch")
	_check(not empty_panel.filter_bar_visible(), "empty.filter_bar_hidden")
	_check(empty_panel.focused_kind() == "close", "empty.focus_close")
	_check(empty_panel.clear_button().disabled, "empty.clear_disabled")
	empty_panel.close()
	empty_panel.queue_free()

	# --- Clear action, whitespace-only query, focus restore ---------------
	_type_query("solar")
	_check(_panel.row_ids() == ["utilities.solar"], "clear.before_ids")
	_smoke_key(KEY_TAB)
	_check(_panel.focused_kind() == "clear", "clear.tab_focus")
	_check(_focus_is(_panel.clear_button()), "clear.owner_clear")
	_check(_panel.hint_text().contains("filter"), "clear.hint")
	_smoke_key(KEY_ENTER)
	_check(_panel.search_text() == "" and _panel.search_node().text == "", "clear.cleared")
	_check(_panel.row_count() == EXPECTED_ROWS, "clear.all_rows")
	_check(_panel.group_ids().size() == 5, "clear.all_groups")
	_check(_panel.group_labels()[0] == "Wood (3)", "clear.group_unfiltered")
	_check(not _panel.search_status_visible(), "clear.status_hidden")
	_check(_panel.clear_button().disabled, "clear.disabled")
	_check(_panel.focused_kind() == "search", "clear.focus_search")
	_check(_focus_is(_panel.search_node()), "clear.owner_search")

	_type_query("   ")
	_check(_panel.search_text() == "   ", "whitespace.raw_text")
	_check(not _panel.search_active(), "whitespace.inactive")
	_check(_panel.row_count() == EXPECTED_ROWS, "whitespace.all_rows")
	_check(_panel.group_labels()[0] == "Wood (3)", "whitespace.group_unfiltered")
	_check(not _panel.search_status_visible(), "whitespace.status_hidden")
	_check(not _panel.clear_button().disabled, "whitespace.clear_enabled")
	_smoke_key(KEY_TAB)
	_smoke_key(KEY_ENTER)
	_check(_panel.search_node().text == "" and _panel.row_count() == EXPECTED_ROWS, "whitespace.clear")

	# --- typed keys while search is focused never leak to world hotkeys ---
	_type_query("solar")
	var dashboard_before: bool = _world.dashboard_visible
	var photo_before: bool = _world.photo_mode.is_active()
	for code in [KEY_P, KEY_B, KEY_Y, KEY_F1]:
		_check(not _panel.handle_key(code), "keys.unclaimed_%d" % code)
		_smoke_key(code)
		_check(_panel.is_open(), "keys.stays_open_%d" % code)
		_check(_panel.focused_kind() == "search", "keys.focus_stays_%d" % code)
		_check(_panel.search_text() == "solar", "keys.query_unchanged_%d" % code)
	_check(_world.dashboard_visible == dashboard_before, "keys.dashboard")
	_check(_world.photo_mode.is_active() == photo_before, "keys.photo")
	_check(int(_world.core.research_state(SEED).get("completed_count", 0)) == 0, "keys.no_unlock")
	_check(str(_world.core.research_checksum()) == research_before, "keys.research_checksum")
	_check(_panel.unlock_requests() == 0, "keys.no_request")

	# Search/filter/clear/no-match alone never touch a bridge store or save.
	_check(str(_world.core.world_placement_checksum()) == placement_before, "readonly.placements")
	_check(str(_world.core.construction_checksum()) == construction_before, "readonly.construction")
	_check(str(_world.core.population_checksum()) == population_before, "readonly.population")
	_check(str(_world.core.economy_checksum()) == economy_before, "readonly.economy")
	_check(str(_world.core.services_checksum()) == services_before, "readonly.services")
	_check(str(_world.core.utilities_checksum()) == utilities_before, "readonly.utilities")
	_check(FileAccess.file_exists(save_path) == save_existed_before, "readonly.no_save")

	# --- available filtered row still confirms Cancel-first and unlocks ---
	_type_query("timber")
	_smoke_key(KEY_DOWN)
	_check(_panel.focused_kind() == "row" and _panel.focused_id() == "construction.timber_frame", "confirm.focus_row")
	_smoke_key(KEY_ENTER)
	_check(_panel.confirm_open() and _panel.confirm_node_id() == "construction.timber_frame", "confirm.open")
	_check(_panel.confirm_focus() == "cancel", "confirm.default_cancel")
	_check(_panel.confirm_text() == "Unlock Timber framing for 20 points?", "confirm.text_cost")
	_check(_panel.unlock_requests() == 0 and _panel.confirm_opens() == 1, "confirm.no_request_yet")
	_check(str(_world.core.research_checksum()) == research_before, "confirm.readonly_open")
	_smoke_key(KEY_ESCAPE)
	_check(not _panel.confirm_open() and _panel.is_open(), "cancel.stays_open")
	_check(_panel.focused_id() == "construction.timber_frame", "cancel.focus_row")
	_check(
		_panel.search_text() == "timber"
		and _panel.row_ids() == ["construction.timber_frame", "construction.masonry"],
		"cancel.query_kept"
	)
	_check(_panel.unlock_requests() == 0, "cancel.no_request")
	_check(str(_world.core.research_checksum()) == research_before, "cancel.readonly")
	_smoke_key(KEY_ENTER)
	_smoke_key(KEY_RIGHT)
	_check(_panel.confirm_focus() == "confirm", "confirm.right_focus")
	_smoke_key(KEY_ENTER)
	_check(_panel.unlock_requests() == 1, "confirm.request_once")
	_check(not _panel.confirm_open(), "confirm.closed")
	_check(int(_world.core.research_state(SEED).get("completed_count", 0)) == 1, "confirm.completed_1")
	_check(absf(float(_world.core.research_state(SEED).get("points", 0.0)) - 30.0) < 0.001, "confirm.points_30")
	_check(_panel.row_status_code("construction.timber_frame") == "completed", "confirm.row_completed")
	_check(
		_panel.row_ids() == ["construction.timber_frame", "construction.masonry"],
		"confirm.query_preserved"
	)
	_check(_panel.focused_id() == "construction.timber_frame", "confirm.focus_row_after")

	# Second authorized confirmation while another query is active.
	_type_query("farming")
	_smoke_key(KEY_DOWN)
	_check(_panel.focused_id() == "industry.farming", "confirm2.focus_row")
	_smoke_key(KEY_ENTER)
	_check(_panel.confirm_open() and _panel.confirm_node_id() == "industry.farming", "confirm2.open")
	_check(_panel.confirm_text() == "Unlock Crop farming for 25 points?", "confirm2.text")
	_smoke_key(KEY_RIGHT)
	_smoke_key(KEY_ENTER)
	_check(_panel.unlock_requests() == 2, "confirm2.request_once")
	_check(int(_world.core.research_state(SEED).get("completed_count", 0)) == 2, "confirm2.completed_2")
	_check(absf(float(_world.core.research_state(SEED).get("points", 0.0)) - 5.0) < 0.001, "confirm2.points_5")
	_check(_panel.row_ids() == ["industry.farming"], "confirm2.query_preserved")
	_check(_panel.row_status_code("industry.farming") == "completed", "confirm2.row_completed")

	# --- filtered refusal states never confirm or emit a request ----------
	_type_query("not enough points")
	_check(_panel.row_ids() == ["utilities.well"], "refuse.points_ids")
	_check(_panel.group_labels()[0] == "Wood (1 of 3)", "refuse.points_group")
	_smoke_key(KEY_DOWN)
	_check(_panel.focused_id() == "utilities.well", "refuse.points_focus")
	var refusals_before: int = _panel.refusal_attempts()
	_smoke_key(KEY_ENTER)
	_check(not _panel.confirm_open(), "refuse.points_no_confirm")
	_check(_panel.unlock_requests() == 2, "refuse.points_no_request")
	_check(_panel.refusal_attempts() == refusals_before + 1, "refuse.points_counted")
	_check(_panel.last_announcement_kind() == "refused", "refuse.points_announce")
	_check(
		_panel.status_text().contains("Not enough points for Community wells")
		and _panel.status_text().contains("30 needed")
		and _panel.status_text().contains("5 available"),
		"refuse.points_reason"
	)
	_type_query("not_enough_points")
	_check(_panel.row_ids() == ["utilities.well"], "refuse.points_code_ids")
	_type_query("completed")
	_check(_panel.row_ids() == ["construction.timber_frame", "industry.farming"], "refuse.completed_ids")
	_smoke_key(KEY_DOWN)
	_check(_panel.focused_id() == "construction.timber_frame", "refuse.completed_focus")
	_smoke_key(KEY_ENTER)
	_check(not _panel.confirm_open() and _panel.unlock_requests() == 2, "refuse.completed_no_request")
	_check(_panel.status_text().contains("Already completed: Timber framing"), "refuse.completed_reason")
	_type_query("age locked")
	_smoke_key(KEY_DOWN)
	_check(_panel.focused_id() == "utilities.aqueduct", "refuse.locked_focus")
	_smoke_key(KEY_ENTER)
	_check(not _panel.confirm_open() and _panel.unlock_requests() == 2, "refuse.locked_no_request")
	_check(_panel.last_announcement_kind() == "refused", "refuse.locked_kind")
	_check(
		_panel.status_text().contains("Age locked: Aqueducts")
		and _panel.status_text().contains("Masonry age"),
		"refuse.locked_reason"
	)
	_check(int(_world.core.research_state(SEED).get("completed_count", 0)) == 2, "refuse.bridge_unchanged")

	# --- selection preservation and focus ring / keyboard navigation -----
	_type_query("solar")
	_smoke_key(KEY_DOWN)
	_check(_panel.focused_id() == "utilities.solar", "select.focus_solar")
	_panel.set_search_text("timber", true)
	_check(_panel.focused_kind() == "row" and _panel.focused_id() == "construction.timber_frame", "select.hidden_falls_to_first")
	_panel.clear_search(true)
	_check(_panel.search_text() == "" and _panel.row_count() == EXPECTED_ROWS, "select.clear_all")
	_check(_panel.focused_id() == "construction.timber_frame", "select.row_kept")
	_smoke_key(KEY_HOME)
	_check(_panel.focused_id() == "construction.timber_frame", "nav.home")
	_smoke_key(KEY_UP)
	_check(_panel.focused_kind() == "search", "nav.up_from_first_search")
	_smoke_key(KEY_DOWN)
	_check(_panel.focused_kind() == "row" and _panel.focused_id() == "construction.timber_frame", "nav.down_from_search")
	_type_query("masonry")
	_check(_panel.focused_kind() == "search", "nav.type_search")
	_smoke_key(KEY_TAB)
	_check(_panel.focused_kind() == "clear", "nav.tab_search_clear")
	_smoke_key(KEY_TAB)
	_check(_panel.focused_kind() == "row", "nav.tab_clear_row")
	_smoke_key(KEY_UP)
	_check(_panel.focused_kind() == "search", "nav.up_first_search")
	_smoke_key(KEY_TAB)
	_check(_panel.focused_kind() == "clear", "nav.tab_search_clear_again")
	_smoke_key(KEY_LEFT)
	_check(_panel.focused_kind() == "search", "nav.left_clear_search")
	_smoke_key(KEY_TAB)
	_check(_panel.focused_kind() == "clear", "nav.tab_search_clear_third")
	_smoke_key(KEY_TAB, false, true)
	_check(_panel.focused_kind() == "search", "nav.shift_tab_clear_search")
	_smoke_key(KEY_TAB, false, true)
	_check(_panel.focused_kind() == "close", "nav.shift_tab_search_close")
	_smoke_key(KEY_TAB)
	_check(_panel.focused_kind() == "row", "nav.tab_close_row")
	_smoke_key(KEY_ESCAPE)
	_check(not _panel.is_open(), "close.esc")
	var owner: Control = _world.get_viewport().gui_get_focus_owner()
	_check(owner == _world._build_pad, "close.focus_return")

	# Reopen resets the session query and restores first-row focus.
	_smoke_key(KEY_R, true)
	_check(_panel.is_open(), "reopen.ctrl_r")
	_check(_panel.search_text() == "" and _panel.search_node().text == "", "reopen.query_reset")
	_check(_panel.row_count() == EXPECTED_ROWS and _panel.group_labels()[0] == "Wood (3)", "reopen.all_rows")
	_check(_panel.focused_kind() == "row" and _panel.focused_id() == "construction.timber_frame", "reopen.focus_first")

	# --- RTL bounds and mirrored search/clear arrow navigation ------------
	_smoke_key(KEY_F, true)
	_type_query("solar")
	_panel.layout_direction = Control.LAYOUT_DIRECTION_RTL
	await get_tree().process_frame
	_check(_panel.is_layout_rtl(), "rtl.layout")
	var panel_rect: Rect2 = _panel.panel_node().get_global_rect()
	var rtl_ok := true
	for control in [_panel.search_node(), _panel.clear_button()]:
		var rect: Rect2 = control.get_global_rect()
		if rect.size.x <= 0.0 or rect.position.x < panel_rect.position.x - 0.5 \
				or rect.end.x > panel_rect.end.x + 0.5:
			rtl_ok = false
	_check(rtl_ok, "rtl.search_bounded")
	_check(_panel.focused_kind() == "search", "rtl.search_focus")
	_pad(_world, JOY_BUTTON_DPAD_LEFT)
	_check(_panel.focused_kind() == "clear", "rtl.left_mirrors_to_clear")
	_smoke_key(KEY_RIGHT)
	_check(_panel.focused_kind() == "search", "rtl.right_mirrors_to_search")
	_panel.layout_direction = Control.LAYOUT_DIRECTION_LTR
	await get_tree().process_frame
	_check(not _panel.is_layout_rtl(), "rtl.restored_ltr")
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(_panel.focused_kind() == "clear", "ltr.right_to_clear")
	_pad(_world, JOY_BUTTON_DPAD_LEFT)
	_check(_panel.focused_kind() == "search", "ltr.left_to_search")

	# --- EN/DE localized matching and bounded copy ------------------------
	var en_title: String = _panel.title_text()
	var en_search_label: String = _panel._search_label.text
	var en_placeholder: String = _panel.search_node().placeholder_text
	var en_clear: String = _panel.clear_button().text
	var en_result: String = _panel.search_status_text()
	var en_group: String = str(_panel.group_labels()[0])
	var en_hint_search: String = _panel.hint_text()
	_check(en_search_label == "Search" and en_clear == "Clear search", "i18n.en_labels")
	_check(en_result == "1 of 14 technologies" and en_group == "Information (1 of 3)", "i18n.en_counts")
	_world.i18n.set_locale("de")
	_panel.configure(_world.i18n)
	_check(_panel.title_text() == "Forschung" and _panel.title_text() != en_title, "i18n.de_title")
	_check(_panel._search_label.text == "Suche" and _panel._search_label.text != en_search_label, "i18n.de_search_label")
	_check(_panel.search_node().placeholder_text != en_placeholder and not _panel.search_node().placeholder_text.contains("!base."), "i18n.de_placeholder")
	_check(_panel.clear_button().text == "Suche leeren" and _panel.clear_button().text != en_clear, "i18n.de_clear")
	_type_query("Holzbauweise")
	_check(
		_panel.row_ids() == ["construction.timber_frame", "construction.masonry"],
		"de.name_ids"
	)
	_check(_panel.group_labels()[0] == "Holz (1 von 3)", "de.group_count")
	_check(_panel.search_status_text() == "2 von 14 Technologien", "de.result_count")
	_check(_panel.last_announcement() == "Zeige 2 von 14 Technologien.", "de.announce")
	_type_query("Fachwerk")
	_check(_panel.row_ids() == ["construction.masonry"], "de.unlock_name_ids")
	_type_query("Gemeindebrunnen")
	_check(_panel.row_ids() == ["utilities.well", "utilities.aqueduct"], "de.prereq_ids")
	_type_query("Industrie")
	_check(_panel.row_ids() == ["industry.factory", "construction.concrete", "utilities.power", "construction.steel"], "de.age_ids")
	_type_query("Zeitalter gesperrt")
	_check(_panel.row_count() == 11, "de.status_label_count")
	_type_query("zzzz")
	_check(_panel.empty_text() == NO_MATCH_DE and _panel.empty_text() != NO_MATCH_EN, "de.nomatch_copy")
	_check(_panel.search_status_text() == "0 von 14 Technologien", "de.nomatch_result")
	_check(_panel.last_announcement() == "Keine Treffer. Zeige 0 von 14 Technologien.", "de.nomatch_announce")
	var de_hint_search: String = _panel.hint_text()
	_check(de_hint_search != en_hint_search and not de_hint_search.contains("!base."), "i18n.de_hint_search")
	_check(_a11y_bounded(_panel.accessibility_snapshot()), "de.a11y_bounds")
	_world.i18n.set_locale("en")
	_panel.configure(_world.i18n)
	_check(_panel.title_text() == en_title, "i18n.en_restore")

	# Pseudo-expanded new strings stay bounded and never leak raw keys.
	var long_text := "«" + "Long pseudo expanded research search text ".repeat(5) + "»"
	var pseudo_table := {}
	for key in SEARCH_I18N_KEYS:
		pseudo_table[str(key)] = long_text
	_world.i18n.set_override_table(pseudo_table)
	_panel.configure(_world.i18n)
	_type_query("zzzz")
	_smoke_key(KEY_F, true)
	_check(_panel.search_node().placeholder_text.length() <= A11Y_LIMIT, "pseudo.placeholder")
	_check(_panel._search_label.text.length() <= A11Y_LIMIT, "pseudo.label")
	_check(_panel.clear_button().text.length() <= A11Y_LIMIT, "pseudo.clear")
	_check(_panel.search_status_text().length() <= A11Y_LIMIT, "pseudo.result")
	_check(_panel.empty_text().length() <= A11Y_LIMIT, "pseudo.empty")
	_check(_panel.hint_text().length() <= A11Y_LIMIT, "pseudo.hint")
	_check(_panel.last_announcement().length() <= A11Y_LIMIT, "pseudo.announce")
	_check(_a11y_bounded(_panel.accessibility_snapshot()), "pseudo.a11y_bounds")
	_world.i18n.set_override_table({})
	_panel.configure(_world.i18n)
	_check(_panel.title_text() == en_title, "pseudo.restore")
	_panel.clear_search(false)
	_check(_panel.row_count() == EXPECTED_ROWS, "pseudo.clear_rows")

	# --- photo mode hides/blocks and reopening resets search --------------
	_smoke_key(KEY_F, true)
	_type_query("solar")
	_check(_panel.row_ids() == ["utilities.solar"], "photo.before_query")
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(not _panel.is_open() and not _panel.visible, "photo.closed_hidden")
	_check(not _world.research_button.visible, "photo.button_hidden")
	_smoke_key(KEY_R, true)
	_check(not _panel.is_open(), "photo.ctrl_r_blocked")
	_pad(_world, JOY_BUTTON_MISC3)
	_check(not _panel.is_open(), "photo.pad_blocked")
	_check(not _world._toggle_research_panel(), "photo.toggle_blocked")
	_check(_world._exit_photo_mode(), "photo.exit")
	_check(_panel.visible and not _panel.is_open(), "photo.restored_closed")
	_world._build_pad.grab_focus()
	_smoke_key(KEY_R, true)
	_check(_panel.is_open(), "photo.reopen")
	_check(_panel.search_text() == "" and _panel.row_count() == EXPECTED_ROWS, "photo.query_reset")
	_check(_panel.focused_id() == "construction.timber_frame", "photo.focus_first")

	# --- pad navigation and focus restore ---------------------------------
	_smoke_key(KEY_F, true)
	_type_query("solar")
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(_panel.focused_kind() == "clear", "pad.right_clear")
	_pad(_world, JOY_BUTTON_DPAD_LEFT)
	_check(_panel.focused_kind() == "search", "pad.left_search")
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(_panel.focused_kind() == "row" and _panel.focused_id() == "utilities.solar", "pad.down_row")
	_pad(_world, JOY_BUTTON_B)
	_check(not _panel.is_open(), "pad.b_close")
	owner = _world.get_viewport().gui_get_focus_owner()
	_check(owner == _world._build_pad, "pad.focus_return")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "pad.no_pause")
	_check(not get_tree().paused, "pad.not_paused")

	# --- final readonly sweep (only the two confirmed unlocks changed) ----
	_check(str(_world.core.world_placement_checksum()) == placement_before, "final.readonly_placements")
	_check(str(_world.core.construction_checksum()) == construction_before, "final.readonly_construction")
	_check(str(_world.core.population_checksum()) == population_before, "final.readonly_population")
	_check(str(_world.core.economy_checksum()) == economy_before, "final.readonly_economy")
	_check(str(_world.core.services_checksum()) == services_before, "final.readonly_services")
	_check(str(_world.core.utilities_checksum()) == utilities_before, "final.readonly_utilities")
	_check(FileAccess.file_exists(save_path) == save_existed_before, "final.readonly_no_save")
	var research_after := str(_world.core.research_checksum())
	_check(research_after != research_before, "final.research_changed_by_confirmed_unlocks")
	_check(_panel.unlock_requests() == 2, "final.request_count")
	_check(int(_world.core.research_state(SEED).get("completed_count", 0)) == 2, "final.completed_2")

	_restore_and_report()


func _type_query(text: String) -> void:
	if _panel.focused_kind() != "search":
		_smoke_key(KEY_F, true)
	var edit: LineEdit = _panel.search_node()
	edit.text = text
	edit.text_changed.emit(text)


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
			"RESEARCH_SEARCH status=ok checks=%d query=1 counts=1 empty=1 clear=1 keys=1 focus=1 pad=1 confirm=1 refuse=1 i18n=1 rtl=1 photo=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Research search smoke failed: " + ", ".join(_failures))
	print("RESEARCH_SEARCH status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in [
		"title", "panel", "description", "subtitle", "hint", "empty",
		"status", "live", "close", "search", "search_placeholder",
		"search_desc", "clear", "clear_desc", "search_status",
	]:
		var value := str(snapshot.get(field, ""))
		if value.length() > A11Y_LIMIT or value.contains("!base."):
			return false
	for field in ["search", "search_placeholder", "search_desc", "clear", "clear_desc"]:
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
