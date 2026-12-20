extends Node

## Headless contract for the focusable status filter in the Ctrl+A
## achievements modal (docs/100 B-58, docs/100 B-94, docs/101).
##
## Boots the real `world_placement.tscn` and drives the real bridge + panel:
##   - deterministic All / Earned / Claimed / Locked counts derived from the
##     actual state rows, localized chip labels, bounded a11y names/descriptions
##   - each filter: visible rows/groups/counts, stable row ids and group order
##   - no-match state distinct from the true empty achievement list
##   - keyboard/pad: arrow cycle, Tab order, Enter/Space/A activation, focus
##     ring, Up/Down crossing between filter chips and rows, focus restore
##   - session-only filter resets to All on open/close and preserves through
##     the 1 Hz refresh; claim and claim-all stay authoritative while filtered
##   - EN/DE strings differ without raw keys and stay <=120 characters
##   - RTL chip bounds/arrow mirroring, photo-mode hide/restore, close/focus
##   - filtering alone mutates no bridge store checksum, achievement state, or
##     saved world bytes
##
## Run with `--headless`; prints exactly:
##   ACHIEVEMENTS_FILTER status=ok checks=<n> counts=1 filters=1 nomatch=1 empty=1 keyboard=1 pad=1 focus=1 claim=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const AchievementsPanel = preload("res://achievements_panel.gd")
const WorldI18n = preload("res://world_i18n.gd")

const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const A11Y_LIMIT := 120
const FILTER_ORDER := ["all", "earned", "claimed", "locked"]
const NO_MATCH_EN := "No achievements match this filter."
const NO_MATCH_DE := "Keine Erfolge für diesen Filter."
const EMPTY_EN := "No achievements available."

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
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table({})
	_world.reset_notification_history()
	_world._refresh_achievements()
	if not _check(_world.achievements_panel != null, "setup.panel"):
		return _report()
	_panel = _world.achievements_panel
	if not _check(not _panel.is_open(), "setup.closed"):
		return _report()

	if not await _baseline_filters():
		return _report()
	if not _ensure_city():
		return _report()
	if not await _post_build_filters_and_claims():
		return _report()
	if not await _empty_and_i18n_checks():
		return _report()

	_report()


# --- baseline (all locked, no earned rows yet) ------------------------------

func _baseline_filters() -> bool:
	var state: Dictionary = _world.core.achievements_state()
	var rows: Array = state.get("rows", []) as Array
	var expected := _expected_counts(rows)
	var state_sig := JSON.stringify(state)

	_smoke_key(KEY_A, true, false)
	if not _check(_panel.is_open(), "base.open"):
		return false
	_check(_panel.filter_mode() == "all", "base.default_all")
	_check(_panel.filter_count("all") == expected["all"], "base.count_all")
	_check(_panel.filter_count("earned") == expected["earned"], "base.count_earned")
	_check(_panel.filter_count("claimed") == expected["claimed"], "base.count_claimed")
	_check(_panel.filter_count("locked") == expected["locked"], "base.count_locked")
	_check(_panel.filter_text("all") == "All (%d)" % int(expected["all"]), "base.chip_all")
	_check(_panel.filter_text("earned") == "Earned (%d)" % int(expected["earned"]), "base.chip_earned")
	_check(_panel.filter_text("claimed") == "Claimed (%d)" % int(expected["claimed"]), "base.chip_claimed")
	_check(_panel.filter_text("locked") == "Locked (%d)" % int(expected["locked"]), "base.chip_locked")
	_check(_panel.row_count() == int(expected["all"]), "base.rows_all")
	_check(_panel.row_ids() == _expected_ids(rows, "all"), "base.order_all")
	_check(_panel.focus_ring_style_ok(), "base.focus_ring")
	_check(_panel.live_region() != null and _panel.live_region().accessibility_live == 1,
		"base.live_polite")
	_check(_panel.accessibility_snapshot().get("filters", []).size() == 4, "base.a11y_filters")
	_check(_a11y_bounded(_panel.accessibility_snapshot()), "base.a11y_bounds")

	# Up from the first row crosses into the sort row, then the filter bar
	# (All selected).
	_smoke_key(KEY_UP)
	_check(_panel.focused_kind() == "sort" and _panel.focused_id() == "default",
		"base.up_to_sort")
	_smoke_key(KEY_UP)
	_check(_panel.focused_kind() == "filter" and _panel.focused_id() == "all",
		"base.up_to_filter")
	_check(_panel.has_filter_focus(), "base.filter_focus")
	_check(
		_panel.focus_owner_path() == str(_panel.filter_button("all").get_path()),
		"base.focus_owner_filter"
	)

	# Arrow cycle through every chip, including wraps and no-match states.
	var en_no_match = null
	_smoke_key(KEY_RIGHT)
	_check(_panel.filter_mode() == "earned" and _panel.focused_id() == "earned",
		"base.right_earned")
	_check(_panel.row_count() == int(expected["earned"]), "base.earned_rows")
	_check(_panel.focused_kind() == "filter", "base.earned_focus_kept")
	if int(expected["earned"]) == 0:
		_check(_panel.is_no_match() and _panel.empty_visible(), "base.earned_nomatch")
		_check(not _panel.rows_visible(), "base.earned_scroll_hidden")
		_check(_panel.empty_text() == NO_MATCH_EN, "base.nomatch_text")
		_check(_panel.empty_text() != EMPTY_EN, "base.nomatch_distinct")
		_check(_panel.last_announcement_kind() == "filter", "base.nomatch_announce_kind")
		_check(_panel.last_announcement().contains("no matching"), "base.nomatch_announce")
		en_no_match = _panel.last_announcement()
	_smoke_key(KEY_RIGHT)
	_check(_panel.filter_mode() == "claimed" and _panel.focused_id() == "claimed",
		"base.right_claimed")
	_check(_panel.row_count() == int(expected["claimed"]), "base.claimed_rows")
	_smoke_key(KEY_RIGHT)
	_check(_panel.filter_mode() == "locked" and _panel.focused_id() == "locked",
		"base.right_locked")
	_check(_panel.row_count() == int(expected["locked"]), "base.locked_rows")
	_check(_panel.row_ids() == _expected_ids(rows, "locked"), "base.locked_order")
	_check(_panel.group_labels().size() == 1 and str(_panel.group_labels()[0]) ==
		"Locked (%d)" % int(expected["locked"]), "base.locked_group")
	_check(_panel.rows_visible() and not _panel.empty_visible() and not _panel.is_no_match(),
		"base.locked_visible")
	_check(_panel.last_announcement_kind() == "filter", "base.filter_announce_kind")
	_check(_panel.last_announcement() == "Filter Locked: %d achievements." % int(expected["locked"]),
		"base.filter_announce_text")
	_smoke_key(KEY_RIGHT)
	_check(_panel.filter_mode() == "all" and _panel.focused_id() == "all",
		"base.right_wrap_all")
	_check(_panel.row_count() == int(expected["all"]), "base.wrap_rows")

	# Tab moves focus across chips without changing the active filter.
	_smoke_key(KEY_TAB)
	_check(_panel.focused_kind() == "filter" and _panel.focused_id() == "earned",
		"base.tab_filter_earned")
	_check(_panel.filter_mode() == "all", "base.tab_keeps_mode")
	_smoke_key(KEY_TAB)
	_check(_panel.focused_id() == "claimed", "base.tab_filter_claimed")
	_smoke_key(KEY_TAB)
	_check(_panel.focused_id() == "locked", "base.tab_filter_locked")
	# Tab then traverses the sort chips before entering the first visible row.
	_smoke_key(KEY_TAB)
	_check(_panel.focused_kind() == "sort" and _panel.focused_id() == "default",
		"base.tab_sort_default")
	_check(_panel.sort_mode() == "default", "base.tab_sort_keeps_mode")
	_smoke_key(KEY_TAB)
	_check(_panel.focused_kind() == "sort" and _panel.focused_id() == "name",
		"base.tab_sort_name")
	_smoke_key(KEY_TAB)
	_check(_panel.focused_id() == "progress", "base.tab_sort_progress")
	_smoke_key(KEY_TAB)
	_check(_panel.focused_id() == "status", "base.tab_sort_status")
	_smoke_key(KEY_TAB)
	_check(_panel.focused_kind() == "row", "base.tab_into_rows")
	# Shift+Tab walks back through the sort chips to the last filter chip.
	_smoke_key(KEY_TAB, false, true)
	_check(_panel.focused_kind() == "sort" and _panel.focused_id() == "status",
		"base.shift_tab_back_to_sort")
	for _back in 4:
		_smoke_key(KEY_TAB, false, true)
	_check(_panel.focused_kind() == "filter" and _panel.focused_id() == "locked",
		"base.shift_tab_back_to_chip")

	# Enter activates the focused chip without changing mode on focus alone.
	_panel.filter_button("earned").grab_focus()
	_check(_panel.focused_kind() == "filter" and _panel.focused_id() == "earned",
		"base.focus_earned_chip")
	_check(_panel.filter_mode() == "all", "base.focus_only_keeps_mode")
	_smoke_key(KEY_ENTER)
	_check(_panel.filter_mode() == "earned", "base.enter_activates_chip")
	_check(_panel.focused_kind() == "filter" and _panel.focused_id() == "earned",
		"base.enter_focus_stays")
	_check(_panel.last_announcement_kind() == "filter", "base.enter_announce_kind")

	# Pad D-pad/right cycles and A activates the focused chip.
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(_panel.filter_mode() == "claimed" and _panel.focused_id() == "claimed",
		"base.pad_right")
	_pad(_world, JOY_BUTTON_A)
	_check(_panel.filter_mode() == "claimed", "base.pad_a_reselect")
	_check(_panel.last_announcement_kind() == "filter", "base.pad_a_announce")
	_panel.filter_button("locked").grab_focus()
	_check(_panel.focused_kind() == "filter" and _panel.focused_id() == "locked",
		"base.focus_locked_chip")
	_check(_panel.filter_mode() == "claimed", "base.grab_focus_no_select")
	_pad(_world, JOY_BUTTON_A)
	_check(_panel.filter_mode() == "locked", "base.pad_a_activates")
	_check(_panel.row_count() == int(expected["locked"]), "base.pad_a_rows")

	# Space activates a focused chip too.
	_panel.filter_button("earned").grab_focus()
	_smoke_key(KEY_SPACE)
	_check(_panel.filter_mode() == "earned", "base.space_activates")
	_check(_panel.last_announcement_kind() == "filter", "base.space_announce")

	# DE locale while a no-match filter is active.
	var en_chip_all: String = _panel.filter_text("all")
	var en_desc_all: String = _panel.filter_description_text("all")
	var en_filtered_announce: String = _panel.last_announcement()
	_world.i18n.set_locale("de")
	_panel.configure(_world.i18n)
	_panel.refresh(_world.core.achievements_state())
	_check(_panel.filter_mode() == "earned", "base.de_mode_kept")
	_check(_panel.filter_text("all") == "Alle (%d)" % int(expected["all"]) and
		_panel.filter_text("all") != en_chip_all, "base.de_chip_all")
	_check(_panel.filter_text("earned") == "Erreicht (%d)" % int(expected["earned"]),
		"base.de_chip_earned")
	_check(_panel.filter_text("claimed") == "Abgeholt (%d)" % int(expected["claimed"]),
		"base.de_chip_claimed")
	_check(_panel.filter_text("locked") == "Gesperrt (%d)" % int(expected["locked"]),
		"base.de_chip_locked")
	_check(_panel.empty_text() == NO_MATCH_DE and _panel.empty_text() != NO_MATCH_EN,
		"base.de_nomatch_text")
	_check(_panel.filter_description_text("all") != en_desc_all, "base.de_filter_desc")
	_check(_panel.select_filter("earned"), "base.de_reselect")
	_check(_panel.last_announcement_kind() == "filter", "base.de_announce_kind")
	_check(_panel.last_announcement() == "Filter Erreicht: keine passenden Erfolge.",
		"base.de_announce_text")
	_check(not _panel.last_announcement().contains("!base."), "base.de_no_raw")
	_check(_a11y_bounded(_panel.accessibility_snapshot()), "base.de_a11y_bounds")
	_world.i18n.set_locale("en")
	_panel.configure(_world.i18n)
	_panel.refresh(_world.core.achievements_state())
	_check(_panel.filter_text("all") == en_chip_all, "base.en_restored")
	_check(_panel.last_announcement() == "" or not _panel.last_announcement().contains("!base."),
		"base.en_no_raw")
	if en_no_match != null:
		_check(str(en_no_match) != NO_MATCH_DE, "base.nomatch_locale_differs")
	_check(_panel.last_announcement_kind() != "filter" or
		_panel.last_announcement() != en_filtered_announce, "base.en_announce_restored")

	# Refresh preserves the active filter and focused row.
	_check(_panel.select_filter("locked"), "base.refresh_select_locked")
	_panel.filter_button("locked").grab_focus()
	_smoke_key(KEY_DOWN)
	_check(_panel.focused_kind() == "sort" and _panel.focused_id() == "default",
		"base.down_to_sort")
	_smoke_key(KEY_DOWN)
	_check(_panel.focused_kind() == "row" and
		_panel.focused_id() == str(_panel.row_ids()[0]), "base.down_to_row")
	var focused_row: String = _panel.focused_id()
	_check(
		_panel.focus_owner_path() == str(_panel.row_button(focused_row).get_path()),
		"base.row_focus_owner"
	)
	_panel.refresh(_world.core.achievements_state())
	_check(_panel.filter_mode() == "locked", "base.refresh_mode_kept")
	_check(_panel.focused_kind() == "row" and _panel.focused_id() == focused_row,
		"base.refresh_focus_restored")
	_check(_panel.row_count() == int(expected["locked"]), "base.refresh_rows")
	# Up from the top locked row crosses the sort row back to the filter bar.
	_smoke_key(KEY_UP)
	_check(_panel.focused_kind() == "sort" and _panel.focused_id() == "default",
		"base.up_from_top_sort")
	_smoke_key(KEY_UP)
	_check(_panel.focused_kind() == "filter" and _panel.focused_id() == "locked",
		"base.up_from_top_row")
	# World 1 Hz refresh path leaves the filter intact.
	_world._refresh_achievements()
	_check(_panel.filter_mode() == "locked", "base.world_refresh_mode_kept")
	_check(JSON.stringify(_world.core.achievements_state()) == state_sig,
		"base.filtering_no_bridge_mutation")

	# Close and reopen resets the session-only filter to All.
	_smoke_key(KEY_ESCAPE)
	_check(not _panel.is_open(), "base.esc_close")
	_smoke_key(KEY_A, true, false)
	_check(_panel.is_open(), "base.reopen")
	_check(_panel.filter_mode() == "all", "base.reopen_resets_all")
	_check(_panel.row_count() == int(expected["all"]), "base.reopen_rows")
	_smoke_key(KEY_B)
	_check(not _panel.is_open(), "base.b_close")
	return true


# --- after earning rows: readonly sweep, claims, claim-all, RTL, photo ------

func _post_build_filters_and_claims() -> bool:
	var state: Dictionary = _world._refresh_achievements()
	var rows: Array = state.get("rows", []) as Array
	var expected := _expected_counts(rows)
	if not _check(int(expected["earned"]) >= 2, "post.earned_at_least_two"):
		return false
	_check(int(expected["claimed"]) == 0, "post.claimed_zero")

	# Save + state checkpoint for the pure-filter readonly sweep.
	_check(_world._save_world(false), "readonly.save")
	var saved_before := FileAccess.get_file_as_string(_world.save_path)
	var snapshot_before := _state_snapshot()
	var state_json := JSON.stringify(state)

	_smoke_key(KEY_A, true, false)
	_check(_panel.is_open(), "post.open")
	_check(_panel.filter_mode() == "all", "post.default_all")
	_check(_panel.filter_count("all") == 12, "post.count_all_12")
	_check(_panel.filter_count("earned") == int(expected["earned"]), "post.count_earned")
	_check(_panel.filter_count("claimed") == int(expected["claimed"]), "post.count_claimed")
	_check(_panel.filter_count("locked") == int(expected["locked"]), "post.count_locked")
	_check(_panel.filter_text("all") == "All (12)", "post.chip_all")
	_check(_panel.filter_text("earned") == "Earned (%d)" % int(expected["earned"]),
		"post.chip_earned")
	_check(_panel.filter_text("claimed") == "Claimed (0)", "post.chip_claimed")
	_check(_panel.filter_text("locked") == "Locked (%d)" % int(expected["locked"]),
		"post.chip_locked")
	_check(_panel.row_count() == 12, "post.rows_12")
	_check(_panel.row_ids() == _expected_ids(rows, "all"), "post.stable_order_all")
	_check(_panel.group_labels().size() == 2, "post.groups_two")
	_check(str(_panel.group_labels()[0]) == "Earned & claimed (%d)" % int(expected["earned"]),
		"post.group_earned_label")
	_check(str(_panel.group_labels()[1]) == "Locked (%d)" % int(expected["locked"]),
		"post.group_locked_label")

	# Every filter through select_filter + a no-match check.
	_check(_panel.select_filter("earned"), "post.select_earned")
	_check(_panel.row_ids() == _expected_ids(rows, "earned"), "post.earned_order")
	_check(_panel.group_labels().size() == 1 and
		str(_panel.group_labels()[0]) == "Earned & claimed (%d)" % int(expected["earned"]),
		"post.earned_group")
	_check(_panel.row_ids().size() == int(expected["earned"]), "post.earned_rows")
	_check(_panel.select_filter("claimed"), "post.select_claimed")
	_check(_panel.row_count() == 0 and _panel.is_no_match(), "post.claimed_nomatch")
	_check(_panel.empty_visible() and not _panel.rows_visible(), "post.claimed_empty_visible")
	_check(_panel.empty_text() == NO_MATCH_EN, "post.claimed_nomatch_text")
	_check(_panel.last_announcement_kind() == "filter" and
		_panel.last_announcement() == "Filter Claimed: no matching achievements.",
		"post.claimed_nomatch_announce")
	_check(_panel.select_filter("locked"), "post.select_locked")
	_check(_panel.row_ids() == _expected_ids(rows, "locked"), "post.locked_order")
	_check(_panel.group_labels().size() == 1 and
		str(_panel.group_labels()[0]) == "Locked (%d)" % int(expected["locked"]),
		"post.locked_group")
	for id in _panel.row_ids():
		if _panel.has_claim_button(str(id)) or _panel.row_group(str(id)) != "locked":
			_check(false, "post.locked_no_claim")
			break
	_check(_panel.select_filter("all"), "post.select_all")
	_check(_panel.row_ids() == _expected_ids(rows, "all"), "post.order_restored")
	_panel.refresh(state)
	_check(_panel.filter_mode() == "all", "post.refresh_keeps_filter")
	_smoke_key(KEY_ESCAPE)
	_check(not _panel.is_open(), "post.readonly_close")
	_check(JSON.stringify(_world.core.achievements_state()) == state_json,
		"readonly.state_unchanged")
	_check(FileAccess.get_file_as_string(_world.save_path) == saved_before,
		"readonly.save_unchanged")
	_check(_state_matches(snapshot_before), "readonly.stores_unchanged")

	# Reopen at All, claim one earned row with Enter (existing semantics).
	_smoke_key(KEY_A, true, false)
	_check(_panel.is_open() and _panel.filter_mode() == "all", "claim.open_all")
	_check(_panel.focused_kind() == "claim" and _panel.focused_id() == "first_road",
		"claim.initial_focus")
	var claim_before: int = _panel.claim_requests()
	_smoke_key(KEY_ENTER)
	_check(_panel.claim_requests() == claim_before + 1, "claim.request_count")
	_check(bool(_panel.row_value("first_road", "claimed")), "claim.claimed_row")
	_check(_panel.filter_mode() == "all", "claim.filter_preserved")
	_check(_panel.filter_count("claimed") == 1, "claim.count_claimed_one")
	_check(_panel.filter_text("claimed") == "Claimed (1)", "claim.chip_claimed_one")
	_check(_panel.filter_text("all") == "All (12)", "claim.chip_all_12")
	_check(_panel.focused_kind() == "row" and _panel.focused_id() == "first_road",
		"claim.focus_restore_row")
	_check(_panel.last_announcement_kind() == "claim", "claim.announce_kind")
	_check(_panel.last_announcement() == "Claimed: First road", "claim.announce_text")
	var second_earned := ""
	for id in _expected_ids(rows, "earned"):
		var sid := str(id)
		if sid == "first_road":
			continue
		if bool(_panel.row_value(sid, "earned")) and not bool(_panel.row_value(sid, "claimed")):
			second_earned = sid
			break
	_check(not second_earned.is_empty(), "claim.second_unclaimed")

	# Filter Earned still shows the claimed row and the remaining claim.
	_panel.filter_button("earned").grab_focus()
	_smoke_key(KEY_ENTER)
	_check(_panel.filter_mode() == "earned", "claim.earned_filter")
	_check(_panel.row_ids() == _expected_ids(rows, "earned"), "claim.earned_order")
	_check(not _panel.has_claim_button("first_road"), "claim.claimed_no_button")
	_check(_panel.row_status("first_road") == "Claimed", "claim.claimed_status")
	_check(_panel.has_claim_button(second_earned), "claim.second_has_button")
	_check(_panel.filter_text("earned") == "Earned (%d)" % int(expected["earned"]),
		"claim.earned_chip_unchanged")
	_check(_panel.filter_text("locked") == "Locked (%d)" % int(expected["locked"]),
		"claim.locked_chip_unchanged")

	# Newly claimed rows appear under Claimed in stable order.
	_check(_panel.select_filter("claimed"), "claim.claimed_filter")
	_check(_panel.row_ids().size() == 1 and _panel.row_ids()[0] == "first_road",
		"claim.claimed_filter_row")
	_check(str(_panel.group_labels()[0]) == "Earned & claimed (1)",
		"claim.claimed_filter_group")

	# Claim all while filtered Locked still claims globally (never locked).
	_check(_panel.select_filter("locked"), "all.locked_filter")
	var locked_ids := _expected_ids(rows, "locked")
	_check(_panel.row_ids() == locked_ids, "all.locked_order_before")
	_check(not _panel.claim_all_button().disabled, "all.enabled_under_locked_filter")
	_panel.claim_all_button().grab_focus()
	_check(_panel.focused_kind() == "claim_all", "all.focus_claim_all")
	var claim_all_before: int = _panel.claim_all_requests()
	_smoke_key(KEY_ENTER)
	_check(_panel.claim_all_requests() == claim_all_before + 1, "all.request_count")
	var remaining_claims := int(expected["earned"]) - 1
	var earned_total := int(expected["earned"])
	_check(_panel.last_announcement_kind() == "claim_all", "all.announce_kind")
	_check(_panel.last_announcement() == "Claimed %d achievements." % remaining_claims,
		"all.announce_text")
	_check(_panel.filter_mode() == "locked", "all.filter_preserved")
	_check(_panel.row_ids() == locked_ids, "all.locked_rows_preserved")
	_check(_panel.filter_count("claimed") == earned_total, "all.count_claimed_total")
	_check(_panel.filter_count("earned") == earned_total, "all.count_earned_same")
	_check(_panel.filter_count("locked") == int(expected["locked"]), "all.count_locked_same")
	_check(_panel.filter_text("claimed") == "Claimed (%d)" % earned_total,
		"all.chip_claimed_total")
	_check(_panel.filter_text("locked") == "Locked (%d)" % int(expected["locked"]),
		"all.chip_locked_same")
	_check(_panel.claim_all_button().disabled, "all.disabled_after_claim_all")
	var core_after: Dictionary = _world.core.achievements_state()
	_check(int(core_after.get("claimed", -1)) == earned_total, "all.core_claimed_total")
	var locked_claimed := 0
	for row in (core_after.get("rows", []) as Array):
		if row is Dictionary and not bool((row as Dictionary).get("earned", false)) \
				and bool((row as Dictionary).get("claimed", false)):
			locked_claimed += 1
	_check(locked_claimed == 0, "all.locked_never_claimed")
	_check(bool((core_after.get("rows", []) as Array).filter(
		func(row): return row is Dictionary and str(row.get("id", "")) == second_earned \
			and bool(row.get("claimed", false))).size() == 1
	), "all.second_core_claimed")

	# Refusals keep their existing localized semantics under a filter.
	_panel.filter_button("locked").grab_focus()
	var locked_row_id := str(locked_ids[0])
	_check(_panel.request_claim(locked_row_id) == false, "refuse.locked_false")
	_check(_panel.last_announcement_kind() == "refused" and
		_panel.last_announcement() == "Not earned yet.", "refuse.locked_text")
	_check(str(_panel.last_claim_result().get("error_code", "")) == "not_earned",
		"refuse.locked_code")
	_check(_panel.select_filter("claimed"), "refuse.claimed_filter")
	_check(_panel.request_claim("first_road") == false, "refuse.duplicate_false")
	_check(_panel.last_announcement() == "Already claimed.", "refuse.duplicate_text")
	_check(str(_panel.last_claim_result().get("error_code", "")) == "already_claimed",
		"refuse.duplicate_code")
	_check(_panel.row_ids() == _expected_ids(core_after.get("rows", []), "claimed"),
		"claimed.filter_rows")
	_check(_panel.row_ids()[0] == "first_road", "claimed.order_first")
	_check(str(_panel.group_labels()[0]) == "Earned & claimed (%d)" % earned_total,
		"claimed.group_total")
	for id in _panel.row_ids():
		_check(not _panel.has_claim_button(str(id)), "claimed.no_claim_buttons")

	# All rows show claimed earned first then locked; no claim buttons remain.
	_check(_panel.select_filter("all"), "all.select_final")
	_check(_panel.row_ids() == _expected_ids(core_after.get("rows", []), "all"),
		"all.final_order")
	_check(_panel.filter_count("claimed") == earned_total and
		_panel.filter_count("earned") == earned_total, "all.final_counts")
	_check(_panel.group_labels().size() == 2, "all.final_groups")
	_check(_panel.claim_all_button().disabled, "all.final_claim_all_disabled")

	# RTL layout: chips stay bounded and filter arrows mirror.
	_panel.layout_direction = Control.LAYOUT_DIRECTION_RTL
	await get_tree().process_frame
	var rtl_ok: bool = _panel.is_layout_rtl()
	var panel_rect: Rect2 = _panel.panel_node().get_global_rect()
	for mode in FILTER_ORDER:
		var chip: Button = _panel.filter_button(mode)
		var rect := chip.get_global_rect()
		if rect.size.x <= 0.0 or rect.position.x < panel_rect.position.x - 0.5 \
				or rect.end.x > panel_rect.end.x + 0.5:
			rtl_ok = false
	_check(rtl_ok, "rtl.chips_bounded")
	_panel.filter_button("all").grab_focus()
	_smoke_key(KEY_LEFT)
	_check(_panel.filter_mode() == "earned", "rtl.left_mirrors_to_next")
	_smoke_key(KEY_RIGHT)
	_check(_panel.filter_mode() == "all", "rtl.right_mirrors_to_prev")
	_panel.layout_direction = Control.LAYOUT_DIRECTION_LTR
	await get_tree().process_frame
	_check(not _panel.is_layout_rtl(), "rtl.restored_ltr")

	# Photo mode hides/closes the filtered panel; exit restores closed, and
	# reopening resets the filter to All.
	_check(_panel.select_filter("locked"), "photo.filter_locked")
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(not _panel.is_open() and not _panel.visible, "photo.hidden")
	_check(_world._exit_photo_mode(), "photo.exit")
	_check(_panel.visible and not _panel.is_open(), "photo.restored_closed")
	_smoke_key(KEY_A, true, false)
	_check(_panel.is_open() and _panel.filter_mode() == "all", "photo.reopen_reset_all")
	_check(_panel.row_count() == 12, "photo.reopen_rows")
	# Pad B closes and returns focus to the build strip.
	_pad(_world, JOY_BUTTON_DPAD_UP) # row -> filter? first claimable none, so row top
	_panel.filter_button("all").grab_focus()
	_pad(_world, JOY_BUTTON_B)
	_check(not _panel.is_open(), "close.pad_b")
	var owner: Control = _world.get_viewport().gui_get_focus_owner()
	_check(owner == _world._build_pad, "close.focus_return")
	return true


# --- true empty state, standalone panel, EN/DE and bounds -------------------

func _empty_and_i18n_checks() -> bool:
	var panel := AchievementsPanel.new()
	add_child(panel)
	await get_tree().process_frame
	panel.configure(_world.i18n)
	_check(panel.open({}), "empty.open")
	_check(panel.row_count() == 0 and not panel.rows_visible(), "empty.no_rows")
	_check(panel.empty_visible(), "empty.visible")
	_check(not panel.is_no_match(), "empty.not_nomatch")
	_check(panel.empty_text() == EMPTY_EN, "empty.text")
	_check(panel.empty_text() != NO_MATCH_EN, "empty.distinct_nomatch")
	_check(panel.filter_mode() == "all", "empty.filter_all")
	for mode in FILTER_ORDER:
		_check(panel.filter_count(str(mode)) == 0, "empty.count_%s" % str(mode))
	_check(panel.filter_text("all") == "All (0)", "empty.chip_all")
	_check(panel.filter_text("locked") == "Locked (0)", "empty.chip_locked")
	_check(panel.select_filter("locked"), "empty.select_locked")
	_check(not panel.is_no_match(), "empty.still_true_empty")
	_check(panel.empty_text() == EMPTY_EN, "empty.text_unchanged")
	_check(panel.last_announcement_kind() == "filter" and
		panel.last_announcement() == EMPTY_EN, "empty.announce")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "empty.a11y_bounds")

	# Locale strings for every new filter key exist in EN/DE, differ, and stay
	# within the 120-character accessibility bound.
	var en_i18n := WorldI18n.new("en")
	var de_i18n := WorldI18n.new("de")
	var keys_ok := true
	for key in [
		"base.ui.achievements.no_match",
		"base.ui.achievements.filter.label.all",
		"base.ui.achievements.filter.label.earned",
		"base.ui.achievements.filter.label.claimed",
		"base.ui.achievements.filter.label.locked",
		"base.ui.achievements.filter_chip",
		"base.ui.achievements.filter_a11y",
		"base.ui.achievements.filter_desc.all",
		"base.ui.achievements.filter_desc.earned",
		"base.ui.achievements.filter_desc.claimed",
		"base.ui.achievements.filter_desc.locked",
		"base.ui.achievements.filtered",
		"base.ui.achievements.filtered_none",
	]:
		var en_value: String = en_i18n.t(key)
		var de_value: String = de_i18n.t(key)
		if en_value.is_empty() or de_value.is_empty():
			keys_ok = false
		if en_value.begins_with("!") or de_value.begins_with("!"):
			keys_ok = false
		if en_value.length() > A11Y_LIMIT or de_value.length() > A11Y_LIMIT:
			keys_ok = false
	_check(keys_ok, "i18n.keys_bounded")
	_check(de_i18n.t("base.ui.achievements.no_match") == NO_MATCH_DE, "i18n.de_nomatch")
	_check(de_i18n.t("base.ui.achievements.no_match") != en_i18n.t("base.ui.achievements.no_match"),
		"i18n.nomatch_differs")
	_check(de_i18n.t("base.ui.achievements.filter.label.earned") !=
		en_i18n.t("base.ui.achievements.filter.label.earned"), "i18n.de_label_differs")
	_check(de_i18n.t("base.ui.achievements.a11y.desc") !=
		en_i18n.t("base.ui.achievements.a11y.desc"), "i18n.desc_differs")

	panel.close()
	remove_child(panel)
	panel.queue_free()
	return true


# --- helpers -----------------------------------------------------------------

func _expected_counts(rows: Array) -> Dictionary:
	var counts := {"all": 0, "earned": 0, "claimed": 0, "locked": 0}
	for row in rows:
		if not (row is Dictionary):
			continue
		var entry: Dictionary = row
		if str(entry.get("id", "")).is_empty():
			continue
		var claimed := bool(entry.get("claimed", false))
		var earned := bool(entry.get("earned", false)) or claimed
		counts["all"] = int(counts["all"]) + 1
		if earned:
			counts["earned"] = int(counts["earned"]) + 1
		if claimed:
			counts["claimed"] = int(counts["claimed"]) + 1
		if not earned:
			counts["locked"] = int(counts["locked"]) + 1
	return counts


func _expected_ids(rows: Array, mode: String) -> Array:
	var earned_ids: Array = []
	var claimed_ids: Array = []
	var locked_ids: Array = []
	for row in rows:
		if not (row is Dictionary):
			continue
		var entry: Dictionary = row
		var id := str(entry.get("id", ""))
		if id.is_empty():
			continue
		var claimed := bool(entry.get("claimed", false))
		var earned := bool(entry.get("earned", false)) or claimed
		if earned:
			earned_ids.append(id)
		else:
			locked_ids.append(id)
		if claimed:
			claimed_ids.append(id)
	match mode:
		"earned":
			return earned_ids
		"claimed":
			return claimed_ids
		"locked":
			return locked_ids
	return earned_ids + locked_ids


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in ["panel", "description", "title", "subtitle", "hint", "empty", "live", "claim_all", "close"]:
		var value := str(snapshot.get(field, ""))
		if value.length() > A11Y_LIMIT or value.contains("!base."):
			return false
	if str(snapshot.get("panel", "")).is_empty() or str(snapshot.get("description", "")).is_empty():
		return false
	for row in snapshot.get("rows", []):
		var entry: Dictionary = row
		for field in ["name", "progress", "status", "row_name", "row_description", "claim_name", "claim_description"]:
			var value := str(entry.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base."):
				return false
	for filter_entry in snapshot.get("filters", []):
		var entry: Dictionary = filter_entry
		for field in ["text", "name", "description"]:
			var value := str(entry.get(field, ""))
			if value.is_empty() or value.length() > A11Y_LIMIT or value.contains("!base."):
				return false
	return true


func _state_snapshot() -> Dictionary:
	return {
		"world": str(_world.core.world_placement_checksum()),
		"construction": str(_world.core.construction_checksum()),
		"population": str(_world.core.population_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"services": str(_world.core.services_checksum()),
		"utilities": str(_world.core.utilities_checksum()),
		"signature": str(_world.core.world_state_signature()),
	}


func _state_matches(before: Dictionary) -> bool:
	var after := _state_snapshot()
	for key in before.keys():
		if str(before[key]) != str(after.get(key, "")):
			return false
	return true


func _ensure_city() -> bool:
	if not _check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "city.road"):
		return false
	if not _check(_world._refresh_starter_order(), "city.starter_order"):
		return false
	var cottage_index: int = _world.starter_ids.find("base:cottage")
	if not _check(
		cottage_index >= 0 and _world._select_starter(cottage_index, false),
		"city.cottage_select"
	):
		return false
	_world.target_x = FIXTURE_X
	_world.target_z = FIXTURE_Z
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if not _check(_world.preview_valid and _world._place_at_target(), "city.place"):
		return false
	_world._advance_construction(1000.0)
	_world._advance_construction(1000.0)
	return true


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


func _report() -> void:
	if _failures.is_empty():
		print(
			"ACHIEVEMENTS_FILTER status=ok checks=%d counts=1 filters=1 nomatch=1 empty=1 keyboard=1 pad=1 focus=1 claim=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Achievements filter smoke failed: " + ", ".join(_failures))
	print("ACHIEVEMENTS_FILTER status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
