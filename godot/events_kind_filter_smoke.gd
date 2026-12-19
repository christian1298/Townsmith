extends Node

## Headless contract for the focusable kind filter in the Ctrl+E city events
## calendar (All / Festival / Market / Fair).
##
## Boots the real `world_placement.tscn`, drives the real events bridge and
## panel, and adds a standalone synthetic panel pass:
##   - deterministic All/Festival/Market/Fair counts from upcoming, active,
##     and session completed rows; chip labels and bounded a11y copy in EN/DE
##   - explicit upcoming/active/completed grouping with chronological
##     start_day/end_day/id ordering inside every status group
##   - true empty calendar vs filter no-match copy and polite announcements
##   - session-only filter resets to All on open/close/photo reopen; refresh
##     keeps the active filter and focused control
##   - keyboard/pad focus ring through chips, rows, actions, and controls:
##     Tab/arrows, Left/Right chip cycling, Enter/Space/A activation, RTL
##     chip mirroring, bounded focus names, and selected chip styling
##   - scheduling/cancelling updates counts/rows without changing quote,
##     refund, or bridge logic; hiding the focused row restores focus to a
##     valid control; location picker arm/cancel keeps the filter and restores
##     focus to Pick location
##   - filtering alone mutates no bridge store checksum, save bytes, or
##     event/economy state
##   - photo mode closes/hides the panel and reopening resets to All
##
## Run with `--headless`; prints exactly:
##   EVENTS_KIND_FILTER status=ok checks=<n> counts=1 kinds=1 order=1 statuses=1 empty=1 nomatch=1 updates=1 focus=1 picker=1 keyboard=1 pad=1 photo=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const EventsPanel = preload("res://events_panel.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const DAY_SECONDS := 60.0
const A11Y_LIMIT := 120
const TRUE_EMPTY_EN := "No events scheduled."
const NO_MATCH_EN := "No events match this filter."
const NO_MATCH_DE := "Keine Veranstaltungen für diesen Filter."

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
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	if not _check(_world.events_panel != null, "setup.panel"):
		return _report()
	var panel = _world.events_panel
	if not _check(not panel.is_open(), "setup.closed"):
		return _report()
	if not _ensure_city():
		return _report()

	if not await _check_empty_and_keyboard_pad(panel):
		return _report()
	if not _check_scheduled_and_ticks(panel):
		return _report()
	if not _check_filters_order_and_locale(panel):
		return _report()
	if not _check_picker_photo_and_readonly(panel):
		return _report()
	if not await _check_synthetic_panel():
		return _report()
	_report()


# --- true empty, chips, keyboard/pad, RTL, reset on open -------------------

func _check_empty_and_keyboard_pad(panel) -> bool:
	_smoke_key(KEY_E, true)
	if not _check(panel.is_open(), "empty.open"):
		return false
	_check(panel.filter_mode() == "all", "empty.default_all")
	_check(panel.kind_filter() == "all", "empty.kind_alias")
	_check(panel.filter_count("all") == 0, "empty.count_all")
	_check(panel.filter_count("festival") == 0, "empty.count_festival")
	_check(panel.filter_count("market") == 0, "empty.count_market")
	_check(panel.filter_count("fair") == 0, "empty.count_fair")
	_check(panel.filter_text("all") == "All (0)", "empty.chip_all")
	_check(panel.filter_text("festival") == "Festival (0)", "empty.chip_festival")
	_check(panel.filter_text("market") == "Market (0)", "empty.chip_market")
	_check(panel.filter_text("fair") == "Fair (0)", "empty.chip_fair")
	_check(panel.row_count() == 0 and panel.empty_visible(), "empty.visible")
	_check(panel.empty_text() == TRUE_EMPTY_EN and not panel.is_no_match(), "empty.true_empty")
	_check(not panel.rows_visible(), "empty.scroll_hidden")
	_check(panel.overflow_count() == 0 and panel.overflow_text() == "", "empty.no_overflow")
	_check(panel.focused_action_id() == "pick_location", "empty.focus_pick")
	_check(panel.focus_ring_style_ok(), "empty.focus_ring_style")
	var snapshot: Dictionary = panel.accessibility_snapshot()
	_check(snapshot.get("filters", []).size() == 4, "empty.snapshot_filters")
	_check(_a11y_bounded(snapshot), "empty.a11y_bounded")
	_check(panel.is_no_match() == false and bool(snapshot.get("no_match", true)) == false,
		"empty.snapshot_no_match")
	_check(int(snapshot.get("overflow", -1)) == 0, "empty.snapshot_overflow")

	# True empty under every kind keeps the true-empty copy, not no-match.
	for mode in ["festival", "market", "fair", "all"]:
		_check(panel.select_filter(mode), "empty.select_%s" % mode)
		_check(panel.filter_mode() == mode, "empty.mode_%s" % mode)
		_check(panel.row_count() == 0 and panel.empty_visible(), "empty.rows_%s" % mode)
		_check(panel.empty_text() == TRUE_EMPTY_EN, "empty.text_%s" % mode)
		_check(not panel.is_no_match(), "empty.not_nomatch_%s" % mode)
		_check(panel.last_announcement_kind() == "filter", "empty.announce_kind_%s" % mode)
		_check(panel.last_announcement() == TRUE_EMPTY_EN, "empty.announce_text_%s" % mode)

	# Keyboard Left/Right cycles and wraps chips while focused; Tab moves to
	# the next ring control without changing the active filter.
	panel.focus_action("filter:all")
	_check(panel.focused_action_id() == "filter:all" and panel.has_filter_focus(),
		"keys.focus_filter_all")
	_smoke_key(KEY_RIGHT)
	_check(panel.filter_mode() == "festival" and panel.focused_filter_mode() == "festival",
		"keys.right_festival")
	_smoke_key(KEY_RIGHT)
	_check(panel.filter_mode() == "market" and panel.focused_filter_mode() == "market",
		"keys.right_market")
	_smoke_key(KEY_RIGHT)
	_check(panel.filter_mode() == "fair" and panel.focused_filter_mode() == "fair",
		"keys.right_fair")
	_smoke_key(KEY_RIGHT)
	_check(panel.filter_mode() == "all" and panel.focused_filter_mode() == "all",
		"keys.right_wrap_all")
	_smoke_key(KEY_LEFT)
	_check(panel.filter_mode() == "fair" and panel.focused_filter_mode() == "fair",
		"keys.left_wrap_fair")
	panel.select_filter("all")
	panel.focus_action("filter:all")
	_check(panel.filter_mode() == "all", "keys.tab_mode_all")
	_smoke_key(KEY_TAB)
	_check(panel.focused_action_id() == "filter:festival", "keys.tab_next_chip")
	_check(panel.filter_mode() == "all", "keys.tab_keeps_mode")
	_smoke_key(KEY_TAB, false, true)
	_check(panel.focused_action_id() == "filter:all", "keys.shift_tab_prev_chip")

	# Enter/Space/A activate a focused chip (focus alone never changes mode).
	panel.focus_action("filter:market")
	_check(panel.focused_action_id() == "filter:market", "keys.focus_market_chip")
	_check(panel.filter_mode() == "all", "keys.focus_only_keeps_mode")
	_smoke_key(KEY_ENTER)
	_check(panel.filter_mode() == "market", "keys.enter_activates")
	_check(panel.last_announcement_kind() == "filter", "keys.enter_announce")
	panel.focus_action("filter:festival")
	_smoke_key(KEY_SPACE)
	_check(panel.filter_mode() == "festival", "keys.space_activates")
	panel.focus_action("filter:fair")
	_smoke_key(KEY_A)
	_check(panel.filter_mode() == "fair", "keys.a_activates")
	_check(panel.action_accessibility("filter:fair").get("focus_mode", 0) == Control.FOCUS_ALL,
		"keys.chip_focusable")

	# Pad D-pad cycles chips and A activates; Up/Down traverse the ring.
	panel.select_filter("all")
	panel.focus_action("filter:all")
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(panel.filter_mode() == "festival", "pad.right_festival")
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(panel.filter_mode() == "market", "pad.right_market")
	_pad(_world, JOY_BUTTON_A)
	_check(panel.filter_mode() == "market", "pad.a_reselect")
	_check(panel.last_announcement_kind() == "filter", "pad.a_announce")
	_pad(_world, JOY_BUTTON_DPAD_LEFT)
	_check(panel.filter_mode() == "festival", "pad.left_festival")
	panel.focus_action("filter:all")
	_smoke_key(KEY_DOWN)
	_check(panel.focused_action_id() == "filter:festival", "keys.down_ring")
	_check(panel.filter_mode() == "festival", "keys.down_keeps_mode")
	_smoke_key(KEY_UP)
	_check(panel.focused_action_id() == "filter:all", "keys.up_ring")

	# RTL: chips stay inside the panel and Left/Right mirror.
	panel.layout_direction = Control.LAYOUT_DIRECTION_RTL
	await get_tree().process_frame
	var rtl_ok: bool = panel.is_layout_rtl()
	var panel_rect: Rect2 = panel._panel.get_global_rect()
	for mode in ["all", "festival", "market", "fair"]:
		var chip: Button = panel.filter_button(mode)
		var rect := chip.get_global_rect()
		if rect.size.x <= 0.0 or rect.position.x < panel_rect.position.x - 0.5 \
				or rect.end.x > panel_rect.end.x + 0.5:
			rtl_ok = false
	_check(rtl_ok, "rtl.chips_bounded")
	panel.select_filter("all")
	panel.focus_action("filter:all")
	_smoke_key(KEY_LEFT)
	_check(panel.filter_mode() == "festival", "rtl.left_mirrors_next")
	_smoke_key(KEY_RIGHT)
	_check(panel.filter_mode() == "all", "rtl.right_mirrors_prev")
	_pad(_world, JOY_BUTTON_DPAD_LEFT)
	_check(panel.filter_mode() == "festival", "rtl.pad_left_mirrors")
	panel.layout_direction = Control.LAYOUT_DIRECTION_LTR
	await get_tree().process_frame
	_check(not panel.is_layout_rtl(), "rtl.restored_ltr")

	# Session-only: closing and reopening resets to All, focus Pick location.
	panel.select_filter("fair")
	_check(panel.filter_mode() == "fair", "reset.select_fair")
	_smoke_key(KEY_ESCAPE)
	_check(not panel.is_open(), "reset.esc_close")
	_smoke_key(KEY_E, true)
	_check(panel.is_open() and panel.filter_mode() == "all", "reset.reopen_all")
	_check(panel.focused_action_id() == "pick_location", "reset.focus_pick")
	_check(panel.empty_text() == TRUE_EMPTY_EN, "reset.empty_copy")
	return true


# --- real scheduling, cancellation, day ticks, combined statuses -----------

func _check_scheduled_and_ticks(panel) -> bool:
	# Schedule festival day 1, market day 2, fair day 3 via focused actions.
	_check(_schedule_focused(panel, "festival"), "schedule.festival")
	_check(_schedule_focused(panel, "market"), "schedule.market")
	_check(_schedule_focused(panel, "fair"), "schedule.fair")
	_check(panel.filter_mode() == "all", "schedule.filter_all_kept")
	_check(panel.filter_count("all") == 3, "schedule.count_all_3")
	_check(panel.filter_count("festival") == 1, "schedule.count_festival_1")
	_check(panel.filter_count("market") == 1, "schedule.count_market_1")
	_check(panel.filter_count("fair") == 1, "schedule.count_fair_1")
	_check(panel.filter_text("all") == "All (3)", "schedule.chip_all_3")
	_check(panel.filter_text("festival") == "Festival (1)", "schedule.chip_festival_1")
	_check(panel.filter_text("market") == "Market (1)", "schedule.chip_market_1")
	_check(panel.filter_text("fair") == "Fair (1)", "schedule.chip_fair_1")
	_check(panel.row_count() == 3 and panel.rows_visible() and not panel.empty_visible(),
		"schedule.rows_all")
	_check(not panel.is_no_match(), "schedule.not_nomatch")
	var upcoming: Array = panel.rows_for("upcoming")
	_check(upcoming.size() == 3, "schedule.upcoming_3")
	_check(str(upcoming[0].get("kind", "")) == "festival"
		and str(upcoming[1].get("kind", "")) == "market"
		and str(upcoming[2].get("kind", "")) == "fair",
		"schedule.upcoming_chronological")
	var festival_id := int(upcoming[0].get("id", -1))
	var market_id := int(upcoming[1].get("id", -1))
	var fair_id := int(upcoming[2].get("id", -1))

	# Filter just one kind while scheduling: counts update globally, rows stay
	# filtered, focus stays on the schedule action, and the new row is hidden.
	_check(panel.select_filter("market"), "hidden.select_market")
	_check(panel.row_count() == 1 and panel.rows_for("upcoming").size() == 1,
		"hidden.market_rows")
	_check(str(panel.rows_for("upcoming")[0].get("kind", "")) == "market",
		"hidden.market_kind")
	_check(panel.last_announcement_kind() == "filter"
		and panel.last_announcement() == "Filter Market: 1 events.",
		"hidden.filter_announce")
	_check(_schedule_focused(panel, "festival"), "hidden.schedule_festival")
	_check(panel.focused_action_id() == "schedule:festival", "hidden.schedule_focus_kept")
	_check(panel.filter_mode() == "market", "hidden.filter_kept")
	_check(panel.row_count() == 1, "hidden.still_market_rows")
	_check(panel.filter_count("all") == 4 and panel.filter_count("festival") == 2,
		"hidden.counts_updated")
	_check(panel.filter_text("all") == "All (4)"
		and panel.filter_text("festival") == "Festival (2)",
		"hidden.chips_updated")
	var upcoming_after: Array = panel.rows_for("upcoming")
	_check(upcoming_after.size() == 1, "hidden.visible_upcoming_one")
	# The hidden second festival row exists in bridge state but not panel rows.
	var bridge_upcoming: Array = _world.events_state_cache.get("upcoming", [])
	_check(bridge_upcoming.size() == 4, "hidden.bridge_four")
	var hidden_festival_id := -1
	for row in bridge_upcoming:
		if row is Dictionary and str(row.get("kind", "")) == "festival" \
				and int(row.get("id", -1)) != festival_id:
			hidden_festival_id = int(row.get("id", -1))
	_check(hidden_festival_id >= 0, "hidden.festival_id")

	# Switching to Festival reveals both festivals in chronological order.
	_check(panel.select_filter("festival"), "hidden.reveal_festival")
	check_rows(panel, "reveal", ["upcoming", "upcoming"])
	_check(panel.row_ids() == [festival_id, hidden_festival_id], "reveal.festival_order")
	_check(panel.filter_text("festival") == "Festival (2)", "reveal.chip_festival_2")

	# Focused Cancel row hidden by a filter: focus falls back to selected chip.
	var cancel_hidden := "cancel:%d" % hidden_festival_id
	_check(panel.focus_action(cancel_hidden), "focus.cancel_hidden_focus")
	_check(panel.focused_action_id() == cancel_hidden, "focus.cancel_hidden_active")
	_check(panel.select_filter("fair"), "focus.filter_hides_cancel")
	_check(panel.row_count() == 1 and panel.row_ids() == [fair_id], "focus.fair_row_only")
	_check(panel.focused_action_id() == "filter:fair", "focus.hidden_row_fallback_chip")
	_check(not panel.action_ids().has(cancel_hidden), "focus.cancel_action_hidden")
	_check(panel.action_accessibility("filter:fair").get("focus_mode", 0) == Control.FOCUS_ALL,
		"focus.fallback_focusable")

	# Cancel the hidden festival row through the real focused Cancel action.
	_check(panel.select_filter("festival"), "cancel.select_festival")
	check_rows(panel, "cancel.pre", ["upcoming", "upcoming"])
	_check(panel.focus_action(cancel_hidden), "cancel.focus_cancel")
	var balance_before := float(_world.core.economy_state().get("balance", 0.0))
	_smoke_key(KEY_ENTER)
	var balance_after := float(_world.core.economy_state().get("balance", 0.0))
	_check(absf((balance_after - balance_before) - 2500.0) < 0.01, "cancel.refund_2500")
	_check(panel.filter_mode() == "festival", "cancel.filter_kept")
	_check(panel.row_count() == 1 and panel.row_ids() == [festival_id], "cancel.row_removed")
	_check(panel.filter_count("all") == 3 and panel.filter_count("festival") == 1,
		"cancel.counts_back")
	_check(panel.filter_text("all") == "All (3)"
		and panel.filter_text("festival") == "Festival (1)",
		"cancel.chips_back")
	_check(not panel.action_ids().has(cancel_hidden), "cancel.action_gone")
	_check(panel.focused_action_id() == "filter:festival", "cancel.focus_fallback_chip")
	_check(panel.last_announcement_kind() == "cancel", "cancel.announce_kind")
	_check(panel.last_announcement().contains("Festival on day 24 cancelled")
		and panel.last_announcement().contains("Refunded 2,500"),
		"cancel.announce_text")

	# Advance four simulated days: festival and market complete (session
	# completed rows), fair is active, ready for new upcoming events.
	_check(panel.select_filter("all"), "ticks.select_all")
	for _day in 4:
		_world._advance_construction(DAY_SECONDS)
	_check(int(panel.all_row_count()) == 3, "ticks.total_3")
	var completed: Array = panel.rows_for("completed")
	_check(completed.size() == 2, "ticks.completed_2")
	_check(int(completed[0].get("id", -1)) == festival_id
		and int(completed[1].get("id", -1)) == market_id,
		"ticks.completed_order")
	var active: Array = panel.rows_for("active")
	_check(active.size() == 1 and int(active[0].get("id", -1)) == fair_id,
		"ticks.active_fair")
	_check(panel.filter_count("all") == 3 and panel.filter_count("festival") == 1
		and panel.filter_count("market") == 1 and panel.filter_count("fair") == 1,
		"ticks.counts_include_completed")
	_check(panel.summary_text().contains("2 completed"), "ticks.summary_completed")

	# Schedule upcoming festival first (day 24), then market (day 14) so id
	# order differs from chronological order.
	_check(_schedule_focused(panel, "festival"), "ticks.schedule_festival_future")
	_check(_schedule_focused(panel, "market"), "ticks.schedule_market_future")
	var all_rows: Array = panel.rows_for("upcoming")
	_check(all_rows.size() == 2, "ticks.upcoming_2")
	var future_festival_id := int(all_rows[1].get("id", -1))
	var future_market_id := int(all_rows[0].get("id", -1))
	_check(future_festival_id > 0 and future_market_id > future_festival_id,
		"ticks.id_order_reversed")
	_check(str(all_rows[0].get("kind", "")) == "market"
		and str(all_rows[1].get("kind", "")) == "festival",
		"ticks.chronological_over_id")
	_check(int(all_rows[0].get("start_day", 0)) == 14
		and int(all_rows[1].get("start_day", 0)) == 24,
		"ticks.start_days")
	_check(panel.row_ids() == [
		future_market_id, future_festival_id, fair_id, festival_id, market_id,
	], "ticks.all_group_order")
	check_rows(panel, "ticks.all", [
		"upcoming", "upcoming", "active", "completed", "completed",
	])
	_check(panel.filter_count("all") == 5 and panel.filter_count("festival") == 2
		and panel.filter_count("market") == 2 and panel.filter_count("fair") == 1,
		"ticks.combined_counts")
	_check(panel.filter_text("all") == "All (5)"
		and panel.filter_text("festival") == "Festival (2)"
		and panel.filter_text("market") == "Market (2)"
		and panel.filter_text("fair") == "Fair (1)",
		"ticks.combined_chips")

	_check(panel.select_filter("festival"), "ticks.festival_filter")
	_check(panel.row_ids() == [future_festival_id, festival_id], "ticks.festival_rows")
	check_rows(panel, "ticks.festival", ["upcoming", "completed"])
	_check(panel.filter_text("festival") == "Festival (2)", "ticks.festival_chip")
	_check(panel.last_announcement() == "Filter Festival: 2 events.",
		"ticks.festival_announce")
	_check(panel.select_filter("market"), "ticks.market_filter")
	_check(panel.row_ids() == [future_market_id, market_id], "ticks.market_rows")
	check_rows(panel, "ticks.market", ["upcoming", "completed"])
	_check(panel.select_filter("fair"), "ticks.fair_filter")
	_check(panel.row_ids() == [fair_id], "ticks.fair_rows")
	check_rows(panel, "ticks.fair", ["active"])
	_check(panel.last_announcement() == "Filter Fair: 1 events.",
		"ticks.fair_announce")
	_check(panel.select_filter("all"), "ticks.back_all")
	_check(panel.row_count() == 5, "ticks.back_rows")
	return true


func check_rows(panel, prefix: String, expected: Array) -> void:
	var actual: Array = []
	for index in panel.row_count():
		actual.append(str(panel.row_info(index).get("status", "")))
	_check(actual == expected, "%s.statuses" % prefix)


# --- locale, picker/action focus, photo, readonly --------------------------

func _check_filters_order_and_locale(panel) -> bool:
	# Row buttons are focusable and announce read-only row text; A activates.
	_check(panel.select_filter("all"), "row.select_all")
	var fair_id := int(panel.rows_for("active")[0].get("id", -1))
	var row_action := "row:%d" % fair_id
	_check(panel.focus_action(row_action), "row.focus")
	_check(panel.focused_action_id() == row_action, "row.focus_active")
	_check(panel.action_text(row_action).contains("Fair")
		and panel.action_text(row_action).contains("Active"),
		"row.action_text")
	_smoke_key(KEY_A)
	_check(panel.last_announcement_kind() == "row"
		and panel.last_announcement().contains("Fair"),
		"row.a_announce")
	_check(panel.last_announcement().length() <= A11Y_LIMIT, "row.a_announce_bounded")

	# EN chips/labels snapshot before switching to DE while filtered.
	_check(panel.select_filter("market"), "i18n.select_market")
	panel.focus_action("filter:market")
	var en_all_chip: String = panel.filter_text("all")
	var en_market_chip: String = panel.filter_text("market")
	var en_fair_chip: String = panel.filter_text("fair")
	var en_all_desc: String = panel.filter_description_text("all")
	var en_all_name: String = panel.action_accessibility("filter:all").get("name", "")
	var en_mode: String = panel.filter_mode()
	_world.i18n.set_locale("de")
	panel.configure(_world.i18n)
	panel.refresh(_world._events_panel_state())
	_check(panel.filter_mode() == "market" and en_mode == "market", "i18n.mode_kept")
	_check(panel.focused_action_id() == "filter:market", "i18n.focus_kept")
	_check(panel.filter_text("all") == "Alle (5)"
		and panel.filter_text("all") != en_all_chip, "i18n.chip_all_de")
	_check(panel.filter_text("festival") == "Festival (2)", "i18n.chip_festival_de")
	_check(panel.filter_text("market") == "Markt (2)"
		and panel.filter_text("market") != en_market_chip, "i18n.chip_market_de")
	_check(panel.filter_text("fair") == "Jahrmarkt (1)"
		and panel.filter_text("fair") != en_fair_chip, "i18n.chip_fair_de")
	_check(panel.filter_description_text("all") != en_all_desc, "i18n.desc_all_de")
	_check(panel.action_accessibility("filter:all").get("name", "") != en_all_name,
		"i18n.a11y_name_de")
	_check(panel.filter_button("market").button_pressed, "i18n.selected_pressed_de")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "i18n.de_a11y_bounded")
	_check(panel.select_filter("market"), "i18n.de_reselect_market")
	_check(panel.last_announcement_kind() == "filter"
		and panel.last_announcement() == "Filter Markt: 2 Veranstaltungen.",
		"i18n.de_filter_announce")
	_check(not panel.last_announcement().contains("!base."), "i18n.de_no_raw")
	var de_rows: Array = panel.rows_for("completed")
	_check(de_rows.size() == 1 and str(de_rows[0].get("text", "")).contains("Markt")
		and str(de_rows[0].get("text", "")).contains("Beendet"),
		"i18n.de_row")
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	panel.refresh(_world._events_panel_state())
	_check(panel.filter_text("all") == en_all_chip
		and panel.filter_text("market") == en_market_chip
		and panel.filter_text("fair") == en_fair_chip,
		"i18n.en_chips_restored")
	_check(panel.filter_description_text("all") == en_all_desc, "i18n.en_desc_restored")
	_check(panel.filter_mode() == "market", "i18n.en_mode_kept")
	_check(not panel.last_announcement().contains("!base."), "i18n.en_no_raw")
	return true


func _check_picker_photo_and_readonly(panel) -> bool:
	# Picker arm/cancel under active filter restores focus and keeps filter.
	_check(panel.select_filter("fair"), "picker.select_fair")
	panel.focus_action("filter:fair")
	_smoke_key(KEY_HOME)
	_check(panel.focused_action_id() == "pick_location", "picker.home_pick")
	_smoke_key(KEY_ENTER)
	_check(panel.is_picking_location(), "picker.arm")
	_check(not panel._modal.visible and panel.pick_banner_visible(), "picker.overlay")
	_check(panel.filter_mode() == "fair", "picker.filter_kept")
	_smoke_key(KEY_ESCAPE)
	_check(not panel.is_picking_location() and panel.is_open(), "picker.cancel")
	_check(panel._modal.visible and not panel.pick_banner_visible(), "picker.restore")
	_check(panel.focused_action_id() == "pick_location", "picker.focus_restored")
	_check(panel.filter_mode() == "fair" and panel.row_count() == 1,
		"picker.rows_kept")

	# Pure filter sweep is read-only for bridge stores, cache, and save bytes.
	_check(panel.select_filter("all"), "readonly.select_all")
	_check(_world._save_world(false), "readonly.save_setup")
	var save_before: PackedByteArray = FileAccess.get_file_as_bytes(_world.save_path)
	var snapshot_before := _state_snapshot()
	var events_before := JSON.stringify(_world._events_panel_state())
	var announce_before := int(panel.announce_count())
	_check(panel.select_filter("festival"), "readonly.select_festival")
	_check(panel.select_filter("market"), "readonly.select_market")
	_check(panel.select_filter("fair"), "readonly.select_fair")
	_check(panel.select_filter("all"), "readonly.select_all_again")
	panel.focus_action("filter:all")
	_smoke_key(KEY_RIGHT)
	_smoke_key(KEY_LEFT)
	_smoke_key(KEY_TAB)
	_smoke_key(KEY_TAB, false, true)
	panel.focus_action("row:%d" % int(panel.rows_for("active")[0].get("id", -1)))
	_smoke_key(KEY_A)
	_check(panel.filter_mode() == "all" and panel.row_count() == 5, "readonly.state_kept")
	_check(int(panel.announce_count()) > announce_before, "readonly.announced")
	_check(_state_matches(snapshot_before), "readonly.stores_unchanged")
	_check(JSON.stringify(_world._events_panel_state()) == events_before,
		"readonly.events_cache_unchanged")
	_check(FileAccess.get_file_as_bytes(_world.save_path) == save_before,
		"readonly.save_bytes_unchanged")

	# Reduced motion keeps the filter open/close/reset instant and intact.
	var motion_before: bool = MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	_check(panel.select_filter("festival") and panel.filter_mode() == "festival",
		"reduced.filter")
	_smoke_key(KEY_ESCAPE)
	_check(not panel.is_open(), "reduced.close")
	_smoke_key(KEY_E, true)
	_check(panel.is_open() and panel.filter_mode() == "all", "reduced.reopen_reset")
	_check(panel.focused_action_id() == "pick_location", "reduced.focus")
	MenuSettings.apply_reduced_motion(motion_before)

	# Photo mode closes/hides the panel; exit restores closed, reopen resets.
	_check(panel.select_filter("fair"), "photo.select_fair")
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(not panel.is_open() and not panel.visible, "photo.hidden_closed")
	_check(_world._exit_photo_mode(), "photo.exit")
	_check(panel.visible and not panel.is_open(), "photo.restored_closed")
	_smoke_key(KEY_E, true)
	_check(panel.is_open() and panel.filter_mode() == "all", "photo.reopen_all")
	_check(panel.row_count() == 5, "photo.reopen_rows")
	_check(panel.focused_action_id() == "pick_location", "photo.reopen_focus")
	_smoke_key(KEY_ESCAPE)
	_check(not panel.is_open(), "photo.final_close")
	return true


# --- standalone synthetic panel: order, no-match, true empty, DE -----------

func _check_synthetic_panel() -> bool:
	var panel := EventsPanel.new()
	add_child(panel)
	await get_tree().process_frame
	var i18n := WorldI18n.new()
	i18n.set_locale("en")
	panel.configure(i18n)
	var empty_state := {
		"ok": true, "open": true, "day": 0, "event_count": 0,
		"completed_events": 0, "kinds": [],
		"upcoming": [], "active": [], "completed": [],
	}
	_check(panel.open(empty_state), "syn.empty_open")
	_check(panel.filter_mode() == "all" and panel.row_count() == 0, "syn.empty_default")
	_check(panel.empty_text() == TRUE_EMPTY_EN and not panel.is_no_match(),
		"syn.empty_copy")
	_check(panel.select_filter("market"), "syn.empty_select_market")
	_check(panel.empty_text() == TRUE_EMPTY_EN and not panel.is_no_match(),
		"syn.empty_market_still_true_empty")
	_check(panel.last_announcement() == TRUE_EMPTY_EN
		and panel.last_announcement_kind() == "filter",
		"syn.empty_announce")
	panel.close()

	var combined := {
		"ok": true, "open": true, "day": 5, "event_count": 9,
		"completed_events": 3, "kinds": [],
		"upcoming": [
			{"id": 8, "kind": "fair", "start_day": 9, "end_day": 13},
			{"id": 9, "kind": "festival", "start_day": 7, "end_day": 10},
			{"id": 6, "kind": "market", "start_day": 6, "end_day": 8},
			{"id": 7, "kind": "festival", "start_day": 7, "end_day": 10},
		],
		"active": [
			{"id": 5, "kind": "fair", "start_day": 5, "end_day": 9},
			{"id": 4, "kind": "market", "start_day": 4, "end_day": 6},
		],
		"completed": [
			{"id": 3, "kind": "market", "start_day": 3, "end_day": 5},
			{"id": 2, "kind": "fair", "start_day": 2, "end_day": 6},
			{"id": 1, "kind": "festival", "start_day": 1, "end_day": 4},
		],
	}
	_check(panel.open(combined), "syn.combined_open")
	_check(panel.row_count() == 9 and panel.all_row_count() == 9, "syn.combined_rows")
	_check(panel.row_ids() == [6, 7, 9, 8, 4, 5, 1, 2, 3], "syn.combined_order")
	check_rows(panel, "syn.combined", [
		"upcoming", "upcoming", "upcoming", "upcoming",
		"active", "active",
		"completed", "completed", "completed",
	])
	_check(panel.filter_count("all") == 9
		and panel.filter_count("festival") == 3
		and panel.filter_count("market") == 3
		and panel.filter_count("fair") == 3,
		"syn.combined_counts")
	_check(panel.filter_text("all") == "All (9)"
		and panel.filter_text("festival") == "Festival (3)"
		and panel.filter_text("market") == "Market (3)"
		and panel.filter_text("fair") == "Fair (3)",
		"syn.combined_chips")
	_check(panel.overflow_count() == 0 and panel.overflow_text() == "",
		"syn.combined_no_overflow")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "syn.combined_a11y")
	_check(panel.select_filter("festival"), "syn.select_festival")
	_check(panel.row_ids() == [7, 9, 1], "syn.festival_order")
	check_rows(panel, "syn.festival", ["upcoming", "upcoming", "completed"])
	_check(panel.filter_count("all") == 9 and panel.filter_count("festival") == 3,
		"syn.festival_counts_unchanged")
	_check(panel.select_filter("market"), "syn.select_market")
	_check(panel.row_ids() == [6, 4, 3], "syn.market_order")
	check_rows(panel, "syn.market", ["upcoming", "active", "completed"])
	_check(panel.select_filter("fair"), "syn.select_fair")
	_check(panel.row_ids() == [8, 5, 2], "syn.fair_order")
	check_rows(panel, "syn.fair", ["upcoming", "active", "completed"])
	_check(panel.select_filter("all"), "syn.select_all")
	_check(panel.row_ids() == [6, 7, 9, 8, 4, 5, 1, 2, 3], "syn.order_restored")
	_check(not panel.is_no_match() and not panel.empty_visible(),
		"syn.all_visible")

	# Only-festival state under Market filter: distinct no-match copy.
	var only_festival := {
		"ok": true, "open": true, "day": 2, "event_count": 1,
		"completed_events": 0, "kinds": [],
		"upcoming": [
			{"id": 20, "kind": "festival", "start_day": 3, "end_day": 6},
		],
		"active": [], "completed": [],
	}
	panel.close()
	_check(panel.open(only_festival), "syn.only_open")
	_check(panel.filter_count("all") == 1 and panel.filter_count("festival") == 1
		and panel.filter_count("market") == 0 and panel.filter_count("fair") == 0,
		"syn.only_counts")
	_check(panel.filter_text("market") == "Market (0)", "syn.only_chip_market")
	_check(panel.select_filter("market"), "syn.only_select_market")
	_check(panel.row_count() == 0 and panel.empty_visible() and not panel.rows_visible(),
		"syn.only_nomatch_visible")
	_check(panel.is_no_match(), "syn.only_nomatch_flag")
	_check(panel.empty_text() == NO_MATCH_EN, "syn.only_nomatch_text")
	_check(panel.empty_text() != TRUE_EMPTY_EN, "syn.only_distinct_from_empty")
	_check(panel.last_announcement_kind() == "filter"
		and panel.last_announcement() == "Filter Market: no matching events.",
		"syn.only_nomatch_announce")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "syn.only_a11y")
	# DE no-match copy and announcements differ and stay bounded.
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(only_festival)
	_check(panel.filter_mode() == "market", "syn.de_mode_kept")
	_check(panel.is_no_match() and panel.empty_text() == NO_MATCH_DE
		and panel.empty_text() != NO_MATCH_EN,
		"syn.de_nomatch_text")
	_check(panel.filter_text("market") == "Markt (0)", "syn.de_chip_market")
	_check(panel.filter_text("all") == "Alle (1)", "syn.de_chip_all")
	_check(panel.select_filter("market"), "syn.de_reselect_market")
	_check(panel.last_announcement_kind() == "filter"
		and panel.last_announcement() == "Filter Markt: keine passenden Veranstaltungen.",
		"syn.de_nomatch_announce")
	_check(_a11y_bounded(panel.accessibility_snapshot()), "syn.de_a11y")
	# Typed non-navigation keys do not change the filter or mutate state.
	_check(not panel.handle_key(KEY_Z), "syn.typed_z_ignored")
	_check(panel.filter_mode() == "market" and panel.is_no_match(),
		"syn.typed_state_kept")
	_check(panel.select_filter("festival"), "syn.de_reselect_festival")
	_check(panel.row_ids() == [20] and panel.filter_mode() == "festival",
		"syn.de_festival_rows")
	_check(not panel.is_no_match(), "syn.de_not_nomatch")
	_check(panel.last_announcement() == "Filter Festival: 1 Veranstaltungen.",
		"syn.de_filter_announce")
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.close()
	remove_child(panel)
	panel.queue_free()
	return true


# --- helpers ---------------------------------------------------------------

func _schedule_focused(panel, kind: String) -> bool:
	if not panel.focus_action("schedule:%s" % kind):
		return false
	_smoke_key(KEY_ENTER)
	return panel.focused_action_id() == "schedule:%s" % kind


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in ["title", "description", "summary", "summary_description", "hint", "close", "live"]:
		var value = snapshot.get(field, "")
		if value is Dictionary:
			for key in ["name", "description"]:
				var text := str((value as Dictionary).get(key, ""))
				if text.length() > A11Y_LIMIT or text.contains("!base."):
					return false
		else:
			var text := str(value)
			if text.length() > A11Y_LIMIT or text.contains("!base."):
				return false
	if str(snapshot.get("title", "")).is_empty() \
			or str(snapshot.get("description", "")).is_empty():
		return false
	for action in snapshot.get("actions", []):
		var entry: Dictionary = action
		for field in ["name", "description"]:
			var text := str(entry.get(field, ""))
			if text.is_empty() or text.length() > A11Y_LIMIT or text.contains("!base."):
				return false
	for row in snapshot.get("rows", []):
		var entry: Dictionary = row
		for field in ["name", "description"]:
			var text := str(entry.get(field, ""))
			if text.length() > A11Y_LIMIT or text.contains("!base."):
				return false
	for filter_entry in snapshot.get("filters", []):
		var entry: Dictionary = filter_entry
		for field in ["text", "name", "description"]:
			var text := str(entry.get(field, ""))
			if text.is_empty() or text.length() > A11Y_LIMIT or text.contains("!base."):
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
		"events": str(_world.core.events_state().get("checksum", "")),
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
	if not _check(_world.preview_valid and _world._place_at_target(), "city.first_place"):
		return false
	_world._advance_construction(1000.0)
	var second_placed := false
	for cell in [Vector2i(181, 139), Vector2i(155, 125), Vector2i(169, 111), Vector2i(183, 153)]:
		_world.target_x = float(cell.x)
		_world.target_z = float(cell.y)
		_world.rotation_deg = 0
		_world._refresh_preview(true)
		if _world.preview_valid and _world._place_at_target():
			second_placed = true
			break
	if not _check(second_placed, "city.second_place"):
		return false
	_world._advance_construction(1000.0)
	for _step in 12:
		if int(_world.core.city_summary().get("population", 0)) >= 6:
			break
		_world.core.population_tick(_world.SEED, 120.0)
	return int(_world.core.city_summary().get("population", 0)) >= 6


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
			"EVENTS_KIND_FILTER status=ok checks=%d counts=1 kinds=1 order=1 statuses=1 empty=1 nomatch=1 updates=1 focus=1 picker=1 keyboard=1 pad=1 photo=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Events kind filter smoke failed: " + ", ".join(_failures))
	print("EVENTS_KIND_FILTER status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
