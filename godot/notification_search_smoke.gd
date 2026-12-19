extends Node

## Headless contract for live text search in the pause overlay's Notifications
## panel (docs/102, docs/100 B-126). Boots the real world scene with an
## isolated profile so the developer profile is never touched.
##
## Covered:
##   query    - live case-insensitive trimmed match over localized message,
##              category, severity, anchor present/absent copy, and raw
##              canonical row fields; chronological order preserved
##   combine  - search AND category AND severity intersect deterministically;
##              no-match uses the search-specific localized empty copy
##   empty    - true no-history copy stays distinct from filter/search no-match
##   clear    - Clear search restores filter-only behavior; whitespace query is
##              inactive; focus returns to the search field; Clear all works
##   keys     - typed keys while search is focused are left to the LineEdit and
##              never leak to world hotkeys or activate rows
##   focus    - closed ring includes search and conditional Clear search;
##              keyboard/pad traversal, Esc/B close, session persistence on
##              reopen, focus restore, and reduced-motion open
##   i18n     - EN/DE search labels/copy/status differ with no raw keys;
##              pseudo-expanded search a11y/status copy stays <= 120 chars
##   readonly - search/filter/clear-search operations leave world stores,
##              saves, profile ack bytes, legacy profile, and stored history
##              unchanged; a fresh world starts with an empty session query
##
## Run with `--headless`; prints:
##
##   NOTIFICATION_SEARCH status=ok checks=<n> query=1 combine=1 empty=1 clear=1 keys=1 focus=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const ToastCenter = preload("res://toast_center.gd")
const MenuSettings = preload("res://menu_settings.gd")
const WorldI18n = preload("res://world_i18n.gd")
const Profile = preload("res://profile.gd")
const UiMotion = preload("res://ui_motion.gd")

const A11Y_LIMIT := 120
const PROFILE := "notification_search_smoke"
const EMPTY_FILTER_EN := "No notifications match these filters."
const EMPTY_SEARCH_EN := "No notifications match this search."
const EMPTY_HISTORY_EN := "No notifications yet."
const EMPTY_SEARCH_DE := "Keine Benachrichtigungen passen zu dieser Suche."
const SEARCH_I18N_KEYS := [
	"base.ui.notifications.empty_search",
	"base.ui.notifications.filter.result_search",
	"base.ui.notifications.search.placeholder",
	"base.ui.notifications.search.a11y_name",
	"base.ui.notifications.search.a11y",
	"base.ui.notifications.search.clear",
	"base.ui.notifications.search.clear_a11y",
	"base.ui.notifications.search.anchor_present",
	"base.ui.notifications.search.anchor_absent",
]
const ANCHOR_FOCUS := {
	"x": 171.0,
	"y": 4.0,
	"z": 127.0,
	"radius": 3.0,
	"cell_x": 171,
	"cell_z": 127,
}

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _menu
var _center
var _legacy_before := PackedByteArray()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	MenuSettings.apply_reduced_motion(false)
	_legacy_before = _file_bytes("user://notifications.cfg")
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_menu = _world.pause_menu
	_center = _world.toast_center
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table({})
	_menu._apply_labels()
	_menu.set_photo_mode_active(false)
	_check(_menu != null and _center != null, "setup.world")
	_check(Profile.active_profile() == PROFILE, "setup.profile")
	_center.clear()
	_world._game_seconds = 50.0
	_world._show_campaign_toast(
		"Cottage complete", 3.0, "info", "construction", ANCHOR_FOCUS
	)
	_world._game_seconds = 51.0
	_world._show_campaign_toast("Road blocked", 3.0, "warning", "construction")
	_world._game_seconds = 52.0
	_world._show_campaign_toast("Treasury low", 3.0, "warning", "economy")
	_world._game_seconds = 53.0
	_world._show_campaign_toast("Resident moved in", 3.0, "info", "citizens")
	_world._game_seconds = 54.0
	_world._show_campaign_toast("Chat muted", 3.0, "info", "multiplayer")
	_world._game_seconds = 55.0
	_world._show_campaign_toast("Build blocked", 3.0, "error", "construction")
	_world._game_seconds = 56.0
	_world._show_campaign_toast("Scaffold check", 3.0, "warning", "construction")
	_world._show_campaign_toast("Scaffold check", 3.0, "warning", "construction")
	var history_before: Array = _center.entries()
	_check(history_before.size() == 7, "history.count")
	_check(_center.has_focus(history_before[6]), "history.anchor_oldest")
	_check(not _center.has_focus(history_before[0]), "history.no_anchor_newest")
	var stored_before := JSON.stringify(history_before)
	var state_before := _state_snapshot()
	var save_before := _save_snapshot()
	var profile_path := Profile.notifications_path()

	# --- open: defaults, labels, focus, search control ---------------------
	_check(_menu.open(), "panel.open")
	_check(_menu.open_notifications(), "panel.notifications")
	_check(_menu.notifications_open() and get_tree().paused, "panel.modal")
	_check(_menu.notification_search_text() == "", "search.default_empty")
	_check(not _menu.notification_search_active(), "search.default_inactive")
	_check(not _menu.notification_search_clear_enabled(), "search.default_clear_disabled")
	_check(_menu.notification_search_node() is LineEdit, "search.node")
	_check(
		_menu.notification_search_node().focus_mode == Control.FOCUS_ALL,
		"search.focusable"
	)
	_check(_menu.notification_shown_count() == 7, "search.default_rows")
	_check(_menu.notification_focus_id() == "notification_0", "search.initial_focus")
	var profile_after_open := _file_bytes(profile_path)
	var snap: Dictionary = _menu.notifications_snapshot()
	var filters: Dictionary = snap.get("filters", {}) as Dictionary
	var search_entry: Dictionary = filters.get("search", {}) as Dictionary
	var clear_search_entry: Dictionary = filters.get("search_clear", {}) as Dictionary
	_check(
		str(search_entry.get("name", "")) == "Search notifications"
			and not str(search_entry.get("description", "")).is_empty()
			and str(search_entry.get("description", "")).length() <= A11Y_LIMIT,
		"search.a11y_default"
	)
	_check(
		str(clear_search_entry.get("name", "")) == "Clear search"
			and not str(clear_search_entry.get("description", "")).is_empty(),
		"search.clear_a11y_default"
	)

	# --- query: case, trim, localized + raw + anchor fields ---------------
	_menu.set_notification_search_text("  SCAFFOLD  ")
	_check(_menu.notification_search_text() == "  SCAFFOLD  ", "query.raw_preserved")
	_check(_menu.notification_search_active(), "query.active")
	_check(_menu.notification_search_clear_enabled(), "query.clear_enabled")
	_check(
		_menu.notification_shown_count() == 1
			and _menu.notification_row_text(0).contains("Scaffold check")
			and _menu.notification_row_text(0).contains("×2"),
		"query.trim_case_message"
	)
	_check(_menu.notification_history_count() == 7, "query.history_kept")
	_menu.set_notification_search_text("TREASURY")
	_check(
		_menu.notification_shown_count() == 1
			and _menu.notification_row_text(0).contains("Treasury low"),
		"query.case_message"
	)
	_menu.set_notification_search_text("warn")
	_check(_menu.notification_shown_count() == 3, "query.severity_count")
	_check(
		_menu.notification_row_text(0).contains("Scaffold check")
			and _menu.notification_row_text(1).contains("Treasury low")
			and _menu.notification_row_text(2).contains("Road blocked"),
		"query.severity_order"
	)
	_menu.set_notification_search_text("construction")
	_check(_menu.notification_shown_count() == 3, "query.category_count")
	_check(
		_menu.notification_row_text(0).contains("Scaffold check")
			and _menu.notification_row_text(1).contains("Road blocked")
			and _menu.notification_row_text(2).contains("Cottage complete"),
		"query.category_order"
	)
	_menu.set_notification_search_text("error")
	_check(
		_menu.notification_shown_count() == 1
			and _menu.notification_row_text(0).contains("Build blocked"),
		"query.error_raw_localized"
	)
	_menu.set_notification_search_text("anchored")
	_check(
		_menu.notification_shown_count() == 1
			and _menu.notification_row_text(0).contains("Cottage complete"),
		"query.anchor_present"
	)
	_menu.set_notification_search_text("look")
	_check(
		_menu.notification_shown_count() == 1
			and _menu.notification_row_text(0).contains("Cottage complete"),
		"query.anchor_action_indicator"
	)
	_menu.set_notification_search_text("recorded")
	_check(_menu.notification_shown_count() == 6, "query.anchor_absent_count")
	var absent_ok := true
	for index in _menu.notification_shown_count():
		if _menu.notification_row_actionable(index):
			absent_ok = false
	_check(absent_ok, "query.anchor_absent_rows")
	_check(
		str(history_before[0].get("ack_key", "")).contains("t560"),
		"query.ack_key_fixture"
	)
	_menu.set_notification_search_text("t560")
	_check(
		_menu.notification_shown_count() == 1
			and _menu.notification_row_text(0).contains("Scaffold check"),
		"query.raw_known_field"
	)
	_menu.set_notification_search_text("×2")
	_check(
		_menu.notification_shown_count() == 1
			and _menu.notification_row_text(0).contains("Scaffold check"),
		"query.formatted_count"
	)
	_menu.set_notification_search_text("   ")
	_check(not _menu.notification_search_active(), "query.whitespace_inactive")
	_check(_menu.notification_shown_count() == 7, "query.whitespace_restores_rows")
	_check(
		_menu.notification_status_text() == "Category: All · Severity: All · 7 shown",
		"query.whitespace_existing_status"
	)

	# --- clear action + focus return ---------------------------------------
	_menu.set_notification_search_text("treasury")
	_check(_focus_until("notifications_search_clear"), "clear.focus_button")
	_check(_menu.handle_key(KEY_ENTER), "clear.enter")
	_check(_menu.notification_search_text() == "", "clear.query")
	_check(not _menu.notification_search_active(), "clear.inactive")
	_check(not _menu.notification_search_clear_enabled(), "clear.disabled")
	_check(_menu.notification_shown_count() == 7, "clear.rows_restored")
	_check(_menu.notification_focus_id() == "notifications_search", "clear.focus_returns_search")
	_check(
		_menu.notification_status_text() == "Category: All · Severity: All · 7 shown",
		"clear.existing_status"
	)

	# --- combined search AND category AND severity -------------------------
	_menu.set_notification_search_text("warn")
	_menu._notifications_category_filter_button.grab_focus()
	_check(_menu.handle_key(KEY_RIGHT), "combine.category")
	_check(_menu.notification_category_filter() == "construction", "combine.category_value")
	_menu._notifications_severity_filter_button.grab_focus()
	_check(_menu.handle_key(KEY_RIGHT), "combine.severity_info")
	_check(_menu.notification_severity_filter() == "info", "combine.severity_info_value")
	_check(_menu.notification_shown_count() == 0, "combine.info_no_match")
	_check(_menu.handle_key(KEY_RIGHT), "combine.severity_warning")
	_check(_menu.notification_severity_filter() == "warning", "combine.severity_warning_value")
	_check(_menu.notification_shown_count() == 2, "combine.count")
	_check(
		_menu.notification_row_text(0).contains("Scaffold check")
			and _menu.notification_row_text(1).contains("Road blocked"),
		"combine.order"
	)
	var combined_snap: Dictionary = _menu.notifications_snapshot()
	var combined_filters: Dictionary = combined_snap.get("filters", {}) as Dictionary
	_check(
		str(combined_filters.get("search_value", "")) == "warn"
			and bool(combined_filters.get("search_active", false))
			and int(combined_filters.get("shown", -1)) == 2
			and int(combined_filters.get("history", -1)) == 7,
		"combine.snapshot"
	)
	_check(
		_menu.notification_status_text().contains("Search: warn")
			and _menu.notification_status_text().contains("2 shown"),
		"combine.status"
	)
	_check(_menu.handle_key(KEY_RIGHT), "combine.severity_error")
	_check(_menu.notification_severity_filter() == "error", "combine.severity_error_value")
	_check(_menu.notification_shown_count() == 0, "combine.no_rows")
	_check(_menu.notification_filter_empty(), "combine.filter_empty")
	_check(_menu.notification_history_count() == 7, "combine.history_kept")
	_check(_menu.notification_empty_visible(), "combine.empty_visible")
	_check(_menu.notification_empty_text() == EMPTY_SEARCH_EN, "combine.empty_search_copy")
	_check(_menu.notification_status_text() == EMPTY_SEARCH_EN, "combine.empty_status")
	_check(EMPTY_SEARCH_EN != EMPTY_FILTER_EN, "combine.empty_distinct_filter")
	_check(EMPTY_SEARCH_EN != EMPTY_HISTORY_EN, "combine.empty_distinct_history")
	_check(_menu.notification_clear_enabled(), "combine.clear_all_enabled")
	_check(_menu.notification_search_clear_enabled(), "combine.clear_search_enabled")
	var empty_snap: Dictionary = _menu.notifications_snapshot()
	var empty_label: Dictionary = empty_snap.get("empty_label", {}) as Dictionary
	_check(
		str(empty_label.get("name", "")) == EMPTY_SEARCH_EN
			and str(empty_label.get("name", "")).length() <= A11Y_LIMIT,
		"combine.empty_a11y"
	)
	# Reset filters via keys while the query stays active.
	_menu._notifications_severity_filter_button.grab_focus()
	_menu.handle_key(KEY_RIGHT) # all
	_check(_menu.notification_severity_filter() == "all", "combine.severity_all")
	_menu._notifications_category_filter_button.grab_focus()
	while _menu.notification_category_filter() != "all":
		_menu.handle_key(KEY_RIGHT)
	_check(
		_menu.notification_category_filter() == "all"
			and _menu.notification_shown_count() == 3,
		"combine.filters_reset"
	)
	_menu.set_notification_search_text("nomatch")
	_check(_menu.notification_shown_count() == 0, "empty.search_no_match")
	_check(_menu.notification_filter_empty(), "empty.search_flag")
	_check(_menu.notification_empty_text() == EMPTY_SEARCH_EN, "empty.search_copy")
	_menu.set_notification_search_text("")
	_check(_menu.notification_shown_count() == 7, "empty.clear_restores")
	_check(not _menu.notification_filter_empty(), "empty.clear_flag")

	# --- typed-key isolation while search owns focus ----------------------
	_menu.set_notification_search_text("warn")
	_check(_focus_until("notifications_search"), "keys.focus_search")
	var before_keys := _state_snapshot()
	for code in [KEY_H, KEY_A, KEY_SPACE, KEY_BACKSPACE, KEY_LEFT, KEY_RIGHT, KEY_B, KEY_1, KEY_SLASH]:
		_check(not _menu.handle_key(code), "keys.unhandled_%d" % code)
	_check(_menu.notifications_open() and _menu.is_open() and get_tree().paused, "keys.panel_open")
	_check(_menu.notification_focus_id() == "notifications_search", "keys.focus_kept")
	_check(_menu.notification_search_text() == "warn", "keys.query_kept")
	_check(_menu.notification_category_filter() == "all", "keys.category_kept")
	_check(_menu.notification_severity_filter() == "all", "keys.severity_kept")
	_check(_menu.notification_shown_count() == 3, "keys.rows_kept")
	var key_event := InputEventKey.new()
	key_event.keycode = KEY_H
	key_event.physical_keycode = KEY_H
	key_event.pressed = true
	_menu._input(key_event)
	_world._input(key_event)
	_world._unhandled_input(key_event)
	_check(_menu.notifications_open() and _menu.is_open() and get_tree().paused, "keys.world_no_hotkey")
	_check(_state_matches(before_keys), "keys.world_state")
	_check(_menu.handle_key(KEY_ENTER), "keys.enter_consumed")
	_check(_menu.notification_focus_id() == "notifications_search", "keys.enter_no_activate")
	_check(_menu.notifications_open(), "keys.enter_still_open")

	# --- keyboard/pad ring, focus restore, Esc/B, reopen persistence ------
	_check(_menu.handle_key(KEY_UP), "ring.up")
	_check(_menu.notification_focus_id() == "notifications_severity", "ring.up_severity")
	_check(_menu.handle_key(KEY_DOWN), "ring.down")
	_check(_menu.notification_focus_id() == "notifications_search", "ring.down_search")
	_check(_menu.handle_key(KEY_TAB), "ring.tab_clear_search")
	_check(_menu.notification_focus_id() == "notifications_search_clear", "ring.tab_clear_search_focus")
	_check(_menu.handle_key(KEY_TAB), "ring.tab_copy")
	_check(_menu.notification_focus_id() == "notifications_copy", "ring.tab_copy_focus")
	_check(_menu.handle_key(KEY_TAB), "ring.tab_export")
	_check(_menu.notification_focus_id() == "notifications_export", "ring.tab_export_focus")
	_check(_menu.handle_key(KEY_TAB), "ring.tab_clear_all")
	_check(_menu.notification_focus_id() == "notifications_clear", "ring.tab_clear_all_focus")
	_check(_menu.handle_key(KEY_TAB), "ring.tab_close")
	_check(_menu.notification_focus_id() == "notifications_close", "ring.tab_close_focus")
	_check(_menu.handle_key(KEY_TAB), "ring.tab_wrap")
	_check(_menu.notification_focus_id() == "notification_0", "ring.tab_wrap_row")
	_check(_menu.handle_key(KEY_TAB, true), "ring.shift_tab_wrap")
	_check(_menu.notification_focus_id() == "notifications_close", "ring.shift_tab_wrap_close")
	_check(_focus_until("notifications_search"), "pad.focus_search")
	_check(_menu.handle_joy_button(JOY_BUTTON_DPAD_UP), "pad.up")
	_check(_menu.notification_focus_id() == "notifications_severity", "pad.up_severity")
	_check(_menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN), "pad.down")
	_check(_menu.notification_focus_id() == "notifications_search", "pad.down_search")
	_check(_menu.handle_joy_button(JOY_BUTTON_A), "pad.a")
	_check(_menu.notifications_open(), "pad.a_no_activate")
	_check(_menu.notification_focus_id() == "notifications_search", "pad.a_focus_kept")
	_check(_menu.handle_joy_button(JOY_BUTTON_B), "pad.b_close")
	_check(
		not _menu.notifications_open() and _menu.is_open() and get_tree().paused,
		"pad.b_panel_only"
	)
	_check(_menu.focused_id() == "notifications", "pad.b_focus_return")
	_check(_menu.notification_search_text() == "warn", "reopen.search_persists")
	_check(_menu.open_notifications(), "reopen.open")
	_check(_menu.notification_search_text() == "warn", "reopen.search_kept")
	_check(_menu.notification_shown_count() == 3, "reopen.rows_filtered")
	_check(_menu.notification_focus_id() == "notification_0", "reopen.focus_row")
	_check(_focus_until("notifications_search"), "reopen.focus_search")
	_check(_menu.handle_key(KEY_ESCAPE), "esc.search_focus")
	_check(
		not _menu.notifications_open() and _menu.is_open() and get_tree().paused,
		"esc.panel_only"
	)
	_check(_menu.focused_id() == "notifications", "esc.focus_return")
	_check(_menu.notification_search_text() == "warn", "esc.query_kept")
	_check(_menu.open_notifications(), "esc.reopen")
	_check(_menu.notification_search_text() == "warn", "esc.reopen_query_kept")
	# Reduced motion opens the panel instantly with search intact.
	MenuSettings.apply_reduced_motion(true)
	_check(_menu.close_notifications(), "reduced.close_panel")
	_check(_menu.open_notifications(), "reduced.open_panel")
	_check(not UiMotion.is_active(_menu._notifications_root), "reduced.no_tween")
	_check(_menu._notifications_tween == null and _menu._notifications_panel_tween == null, "reduced.no_tween_ref")
	_check(_menu.notification_search_text() == "warn", "reduced.search_kept")
	_check(_menu.notification_shown_count() == 3, "reduced.rows")
	MenuSettings.apply_reduced_motion(false)
	_menu.set_notification_search_text("")
	_check(_menu.notification_shown_count() == 7, "reduced.cleared")

	# --- EN / DE copy, localized matching, bounded pseudo a11y ------------
	_menu.close_notifications()
	_world.i18n.set_locale("de")
	_menu._apply_labels()
	_check(_menu.open_notifications(), "i18n.de_open")
	var de_snap: Dictionary = _menu.notifications_snapshot()
	var de_filters: Dictionary = de_snap.get("filters", {}) as Dictionary
	var de_search: Dictionary = de_filters.get("search", {}) as Dictionary
	var de_clear: Dictionary = de_filters.get("search_clear", {}) as Dictionary
	_check(
		str(de_search.get("name", "")) == "Benachrichtigungen durchsuchen"
			and str(de_search.get("name", "")) != str(search_entry.get("name", "")),
		"i18n.de_search_name"
	)
	_check(
		str(de_search.get("description", "")) != str(search_entry.get("description", ""))
			and str(de_search.get("description", "")) != ""
			and not str(de_search.get("description", "")).contains("!base."),
		"i18n.de_search_desc"
	)
	_check(
		str(de_clear.get("name", "")) == "Suche leeren"
			and str(de_clear.get("name", "")) != str(clear_search_entry.get("name", "")),
		"i18n.de_clear"
	)
	_menu.set_notification_search_text("bau")
	_check(_menu.notification_shown_count() == 3, "i18n.de_localized_category")
	_check(
		_menu.notification_status_text() == "Suche: bau · Kategorie: Alle · Schweregrad: Alle · 3 angezeigt",
		"i18n.de_result_status"
	)
	_menu.set_notification_search_text("verankert")
	_check(
		_menu.notification_shown_count() == 1
			and _menu.notification_row_text(0).contains("Cottage complete"),
		"i18n.de_localized_anchor"
	)
	_menu.set_notification_search_text("zzz")
	_check(
		_menu.notification_empty_text() == EMPTY_SEARCH_DE
			and _menu.notification_status_text() == EMPTY_SEARCH_DE,
		"i18n.de_empty_search"
	)
	_check(not _menu.notification_empty_text().contains("!base."), "i18n.de_no_raw")
	_menu.set_notification_search_text("")
	_menu.close_notifications()
	_world.i18n.set_locale("en")
	_menu._apply_labels()
	_menu.open_notifications()
	var en_i18n = WorldI18n.new("en")
	var pseudo_table: Dictionary = {}
	var pseudo_templates_ok := true
	for raw_key in SEARCH_I18N_KEYS:
		var key := str(raw_key)
		var raw_en: String = str(en_i18n.raw(key, "en"))
		var pseudo_value := _pseudo_text(raw_en)
		if raw_en.is_empty() or pseudo_value.length() > A11Y_LIMIT:
			pseudo_templates_ok = false
		pseudo_table[key] = pseudo_value
	_check(pseudo_templates_ok, "i18n.pseudo_templates")
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table(pseudo_table)
	_menu._apply_labels()
	_menu.set_notification_search_text("warn")
	var pseudo_snap: Dictionary = _menu.notifications_snapshot()
	var pseudo_filters: Dictionary = pseudo_snap.get("filters", {}) as Dictionary
	var pseudo_ok := true
	for part in ["search", "search_clear"]:
		var entry: Dictionary = pseudo_filters.get(part, {}) as Dictionary
		var entry_name := str(entry.get("name", ""))
		var entry_desc := str(entry.get("description", ""))
		if entry_name.is_empty() or entry_name.length() > A11Y_LIMIT:
			pseudo_ok = false
		if entry_desc.is_empty() or entry_desc.length() > A11Y_LIMIT:
			pseudo_ok = false
		if entry_name.contains("!base.") or entry_desc.contains("!base."):
			pseudo_ok = false
		if not entry_name.contains("«") and not entry_desc.contains("«"):
			pseudo_ok = false
	var pseudo_status: Dictionary = pseudo_snap.get("status", {}) as Dictionary
	if str(pseudo_status.get("description", "")).is_empty() \
			or str(pseudo_status.get("description", "")).length() > A11Y_LIMIT \
			or not str(pseudo_status.get("description", "")).contains("«") \
			or str(pseudo_status.get("description", "")).contains("!base."):
		pseudo_ok = false
	_check(pseudo_ok, "i18n.pseudo_a11y")
	_menu.set_notification_search_text("zzz")
	var pseudo_empty: Dictionary = _menu.notifications_snapshot().get("empty_label", {}) as Dictionary
	_check(
		not str(pseudo_empty.get("name", "")).is_empty()
			and str(pseudo_empty.get("name", "")).length() <= A11Y_LIMIT
			and str(pseudo_empty.get("name", "")).contains("«")
			and not str(pseudo_empty.get("name", "")).contains("!base."),
		"i18n.pseudo_empty"
	)
	_menu.set_notification_search_text("")
	_menu.close_notifications()
	_menu.resume()
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	_menu._apply_labels()

	# --- readonly: search/filter/clear-search never mutate stores/save ----
	_check(_state_matches(state_before), "readonly.state")
	_check(_save_snapshot() == save_before, "readonly.save")
	_check(_file_bytes(profile_path) == profile_after_open, "readonly.profile")
	_check(_file_bytes("user://notifications.cfg") == _legacy_before, "readonly.legacy")
	_check(not FileAccess.file_exists(profile_path + ".tmp"), "readonly.no_temp")
	_check(JSON.stringify(_center.entries()) == stored_before, "readonly.history")
	# A fresh world on the same profile starts with an empty session query.
	var fresh_world = WorldScene.instantiate()
	add_child(fresh_world)
	await get_tree().process_frame
	_check(
		fresh_world.pause_menu.notification_search_text() == ""
			and not fresh_world.pause_menu.notification_search_active(),
		"readonly.session_only"
	)
	_check(_file_bytes(profile_path) == profile_after_open, "readonly.fresh_profile")
	_check(_save_snapshot() == save_before, "readonly.fresh_save")
	fresh_world.free()

	# --- empty history vs no-match; Clear all keeps session search --------
	_check(_menu.open() and _menu.open_notifications(), "empty.open")
	_menu.set_notification_search_text("foo")
	_check(_menu.notification_shown_count() == 0 and _menu.notification_filter_empty(), "empty.search_empty")
	_check(_menu.notification_empty_text() == EMPTY_SEARCH_EN, "empty.before_clear_copy")
	_check(_focus_until("notifications_clear"), "empty.clear_focus")
	_check(_menu.handle_key(KEY_ENTER), "empty.clear_enter")
	_check(_center.size() == 0 and _menu.notification_history_count() == 0, "empty.model")
	_check(_menu.notification_shown_count() == 0, "empty.rows")
	_check(not _menu.notification_filter_empty(), "empty.no_history_flag")
	_check(_menu.notification_empty_visible(), "empty.no_history_visible")
	_check(_menu.notification_empty_text() == EMPTY_HISTORY_EN, "empty.no_history_copy")
	_check(_menu.notification_status_text() == "Notifications cleared.", "empty.cleared_status")
	_check(_menu.notification_search_text() == "foo", "empty.search_persists_clear_all")
	_check(_menu.notification_search_clear_enabled(), "empty.search_clear_enabled")
	_check(not _menu.notification_clear_enabled(), "empty.clear_all_disabled")
	_check(_menu.notifications_open() and _menu.is_open() and get_tree().paused, "empty.modal")
	_menu.set_notification_search_text("")
	_check(_menu.notification_empty_text() == EMPTY_HISTORY_EN, "empty.still_no_history")
	_check(not _menu.notification_filter_empty(), "empty.still_no_history_flag")
	_check(_menu.handle_key(KEY_ESCAPE), "empty.close_panel")
	_check(_menu.handle_key(KEY_ESCAPE), "empty.resume")
	_check(not _menu.is_open() and not get_tree().paused, "empty.resumed")

	if _failures.is_empty():
		print(
			"NOTIFICATION_SEARCH status=ok checks=%d query=1 combine=1 empty=1 clear=1 keys=1 focus=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Notification search smoke failed: " + ", ".join(_failures))
	print("NOTIFICATION_SEARCH status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)


func _focus_until(target: String) -> bool:
	for _step in 40:
		if _menu.notification_focus_id() == target:
			return true
		if not _menu.handle_key(KEY_DOWN):
			return false
	return _menu.notification_focus_id() == target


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


func _save_snapshot() -> Dictionary:
	var path := str(_world.save_path)
	return {
		"path": path,
		"exists": FileAccess.file_exists(path),
		"bytes": _file_bytes(path),
	}


func _file_bytes(path: String) -> PackedByteArray:
	if path.is_empty() or not FileAccess.file_exists(path):
		return PackedByteArray()
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return PackedByteArray()
	var data := file.get_buffer(file.get_length())
	file.close()
	return data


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


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok
