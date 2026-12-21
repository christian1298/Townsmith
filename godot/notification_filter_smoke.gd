extends Node

## Headless contract for notification-history category and severity filters
## inside the pause overlay's Notifications panel (docs/102, docs/100 B-126).
##
## Covered:
##   model     - additive category recorded/sanitized/restored, dedupe includes
##               category, legacy rows default to system
##   category  - focusable category control cycles All + the five authoritative
##               categories by Enter/Right/A/click, preserves chronological order
##   severity  - focusable severity control cycles All + info/warning/error
##   combined  - category + severity intersect deterministically, including the
##               error-always-system rule
##   empty     - filtered no-match shows a distinct localized empty-filter state
##               while no-history keeps its own state; Clear all still works
##   focus     - closed ring includes both filters; D-pad/Tab traverse; focus
##               stays on the activated filter through refresh; Esc/B return
##   readonly  - filtering, opening, closing, cycling, and clearing touch no
##               world store checksum and never alter the stored history
##   i18n      - EN/DE copy differs with no raw keys; pseudo-expanded a11y copy
##               stays within 120 characters for labels, descriptions, status
##               and empty states
##
## Run with `--headless`; prints exactly:
##
##   NOTIFICATION_FILTER status=ok checks=<n> category=1 severity=1 empty=1 pad=1 focus=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const ToastCenter = preload("res://toast_center.gd")
const MenuSettings = preload("res://menu_settings.gd")
const WorldI18n = preload("res://world_i18n.gd")

const A11Y_LIMIT := 120
const EMPTY_FILTER_EN := "No notifications match these filters."
const EMPTY_HISTORY_EN := "No notifications yet."
const EMPTY_FILTER_DE := "Keine Benachrichtigungen passen zu diesen Filtern."

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _menu
var _center


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	MenuSettings.apply_reduced_motion(false)
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_menu = _world.pause_menu
	_center = _world.toast_center
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table({})
	_menu._apply_labels()
	_check(_menu != null and _center != null, "setup.world")
	_center.clear()
	var state_before := _state_snapshot()

	# --- model: additive category, sanitize, dedupe, legacy default --------
	var model := ToastCenter.new()
	var first: Dictionary = model.record("Same", "warning", 10.0, {}, "construction")
	_check(str(first.get("category", "")) == "construction", "model.category")
	var duplicate: Dictionary = model.record("Same", "warning", 10.0, {}, "construction")
	_check(int(duplicate.get("count", 0)) == 2 and model.size() == 1, "model.dedupe_same_category")
	var economy: Dictionary = model.record("Same", "warning", 10.0, {}, "economy")
	_check(str(economy.get("category", "")) == "economy" and model.size() == 2, "model.dedupe_separates_category")
	_check(str(model.record("Bad cat", "info", 11.0, {}, "bogus").get("category", "")) == "system", "model.bad_category")
	_check(str(model.record("Legacy", "info", 12.0).get("category", "")) == "system", "model.default_category")
	var payload: Dictionary = model.to_payload()
	var legacy_payload: Dictionary = payload.duplicate(true)
	var rows: Array = legacy_payload.get("entries", [])
	for row in rows:
		(row as Dictionary).erase("category")
	var restored := ToastCenter.new()
	_check(restored.restore(legacy_payload), "model.restore_legacy")
	var restored_ok := restored.size() == 4
	for row in restored.entries():
		restored_ok = restored_ok and str((row as Dictionary).get("category", "")) == "system"
	_check(restored_ok, "model.legacy_default_system")

	# --- world history across categories and severities --------------------
	_center.clear()
	_world._game_seconds = 50.0
	_world._show_campaign_toast("Cottage complete", 3.0, "info", "construction")
	_world._game_seconds = 51.0
	_world._show_campaign_toast("Road blocked", 3.0, "warning", "construction")
	_world._game_seconds = 52.0
	_world._show_campaign_toast("Treasury low", 3.0, "warning", "economy")
	_world._game_seconds = 53.0
	_world._show_campaign_toast("Resident moved in", 3.0, "info", "citizens")
	_world._game_seconds = 54.0
	_world._show_campaign_toast("Chat muted", 3.0, "info", "multiplayer")
	_world._game_seconds = 55.0
	# Errors fold into the System category even from another flavour.
	_world._show_campaign_toast("Build blocked", 3.0, "error", "construction")
	_world._game_seconds = 56.0
	_world._show_campaign_toast("Scaffold check", 3.0, "warning", "construction")
	_world._show_campaign_toast("Scaffold check", 3.0, "warning", "construction")
	var history_before: Array = _center.entries()
	_check(history_before.size() == 7, "history.count")
	_check(str(history_before[0].get("category", "")) == "construction", "history.category_first")
	_check(int(history_before[0].get("count", 0)) == 2, "history.dedupe_count")
	_check(str(history_before[1].get("severity", "")) == "error", "history.error_severity")
	_check(str(history_before[1].get("category", "")) == "system", "history.error_category")
	var stored_before := JSON.stringify(history_before)

	# --- open panel: defaults, labels, focus, order ------------------------
	_check(_menu.open(), "panel.open")
	_check(_menu.open_notifications(), "panel.notifications")
	_check(_menu.notifications_open() and get_tree().paused, "panel.modal")
	_check(_menu.notification_category_filter() == "all", "panel.category_default")
	_check(_menu.notification_severity_filter() == "all", "panel.severity_default")
	_check(_menu.notification_shown_count() == 7 and _menu.notification_row_count() == 7, "panel.rows")
	_check(_menu.notification_history_count() == 7, "panel.history_count")
	_check(not _menu.notification_filter_empty(), "panel.not_empty_filter")
	_check(_menu.notification_focus_id() == "notification_0", "panel.initial_focus")
	_check(_menu.notification_row_text(0).contains("Scaffold check") and _menu.notification_row_text(0).contains("×2"), "panel.newest_first")
	_check(_menu.notification_row_text(6).contains("Cottage complete"), "panel.oldest_last")
	var snap: Dictionary = _menu.notifications_snapshot()
	var filters: Dictionary = snap.get("filters", {}) as Dictionary
	var category_entry: Dictionary = filters.get("category", {}) as Dictionary
	var severity_entry: Dictionary = filters.get("severity", {}) as Dictionary
	_check(str(category_entry.get("name", "")) == "Category: All", "panel.category_label")
	_check(str(severity_entry.get("name", "")) == "Severity: All", "panel.severity_label")
	_check(not str(category_entry.get("description", "")).is_empty(), "panel.category_desc")
	_check(not str(severity_entry.get("description", "")).is_empty(), "panel.severity_desc")
	_check(str(category_entry.get("description", "")).length() <= A11Y_LIMIT, "panel.category_desc_bound")

	# --- category cycling (keyboard + wrap + chronological order) ---------
	_check(_focus_until("notifications_category"), "category.focus")
	_check(_menu.handle_key(KEY_ENTER), "category.enter")
	_check(_menu.notification_category_filter() == "construction", "category.enter_cycle")
	_check(_menu.notification_severity_filter() == "all", "category.severity_untouched")
	_check(_menu.notification_shown_count() == 3, "category.construction_count")
	_check(_menu.notification_row_text(0).contains("Scaffold check"), "category.order_0")
	_check(_menu.notification_row_text(1).contains("Road blocked"), "category.order_1")
	_check(_menu.notification_row_text(2).contains("Cottage complete"), "category.order_2")
	_check(_menu.notification_focus_id() == "notifications_category", "category.focus_kept")
	_check(str(((_menu.notifications_snapshot().get("filters", {}) as Dictionary).get("category", {}) as Dictionary).get("name", "")) == "Category: Construction", "category.label_updated")
	_check(_menu.handle_key(KEY_RIGHT), "category.right")
	_check(_menu.notification_category_filter() == "economy", "category.right_cycle")
	_check(_menu.notification_shown_count() == 1 and _menu.notification_row_text(0).contains("Treasury low"), "category.economy_rows")
	_check(_menu.handle_key(KEY_RIGHT), "category.right2")
	_check(_menu.notification_category_filter() == "citizens", "category.citizens")
	_check(_menu.handle_key(KEY_RIGHT), "category.right3")
	_check(_menu.notification_category_filter() == "multiplayer", "category.multiplayer")
	_check(_menu.notification_shown_count() == 1 and _menu.notification_row_text(0).contains("Chat muted"), "category.multiplayer_rows")
	_check(_menu.handle_key(KEY_RIGHT), "category.right4")
	_check(_menu.notification_category_filter() == "system", "category.system")
	_check(_menu.notification_shown_count() == 1 and _menu.notification_row_text(0).contains("Build blocked"), "category.system_error")
	_check(_menu.handle_key(KEY_RIGHT), "category.right5")
	_check(_menu.notification_category_filter() == "all" and _menu.notification_shown_count() == 7, "category.wrap_all")
	_check(_menu.handle_key(KEY_LEFT), "category.left_wrap")
	_check(_menu.notification_category_filter() == "system", "category.wrap_system")
	_check(_menu.handle_key(KEY_LEFT), "category.left")
	_check(_menu.notification_category_filter() == "multiplayer", "category.left_prev")
	# Pad D-pad and A cycle the focused filter; focus stays put.
	_check(_menu.handle_joy_button(JOY_BUTTON_DPAD_RIGHT), "category.pad_right")
	_check(_menu.notification_category_filter() == "system", "category.pad_right_state")
	_check(_menu.handle_joy_button(JOY_BUTTON_A), "category.pad_a")
	_check(_menu.notification_category_filter() == "all" and _menu.notification_shown_count() == 7, "category.pad_a_state")
	# Button click path cycles forward too.
	_menu._notifications_category_filter_button.pressed.emit()
	_check(_menu.notification_category_filter() == "construction", "category.click")
	_check(_menu.notification_focus_id() == "notifications_category", "category.click_focus")
	# Return to All for severity tests.
	while _menu.notification_category_filter() != "all":
		_menu.handle_key(KEY_RIGHT)
	_check(_menu.notification_category_filter() == "all" and _menu.notification_shown_count() == 7, "category.reset_all")

	# --- severity cycling (keyboard, wrap, pad, click) ---------------------
	_check(_menu.handle_key(KEY_DOWN), "severity.down")
	_check(_menu.notification_focus_id() == "notifications_severity", "severity.focus")
	_check(_menu.handle_key(KEY_SPACE), "severity.space")
	_check(_menu.notification_severity_filter() == "info", "severity.info")
	_check(_menu.notification_category_filter() == "all", "severity.category_untouched")
	_check(_menu.notification_shown_count() == 3, "severity.info_count")
	_check(_menu.handle_key(KEY_RIGHT), "severity.right")
	_check(_menu.notification_severity_filter() == "warning", "severity.warning")
	_check(_menu.notification_shown_count() == 3, "severity.warning_count")
	_check(_menu.notification_row_text(0).contains("Scaffold check"), "severity.warning_order_0")
	_check(_menu.notification_row_text(1).contains("Treasury low"), "severity.warning_order_1")
	_check(_menu.notification_row_text(2).contains("Road blocked"), "severity.warning_order_2")
	_check(_menu.handle_key(KEY_RIGHT), "severity.right2")
	_check(_menu.notification_severity_filter() == "error", "severity.error")
	_check(_menu.notification_shown_count() == 1 and _menu.notification_row_text(0).contains("Build blocked"), "severity.error_rows")
	_check(_menu.handle_key(KEY_RIGHT), "severity.right3")
	_check(_menu.notification_severity_filter() == "all" and _menu.notification_shown_count() == 7, "severity.wrap_all")
	_check(_menu.handle_joy_button(JOY_BUTTON_DPAD_LEFT), "severity.pad_left")
	_check(_menu.notification_severity_filter() == "error", "severity.pad_left_state")
	_check(_menu.handle_joy_button(JOY_BUTTON_A), "severity.pad_a")
	_check(_menu.notification_severity_filter() == "all", "severity.pad_a_state")
	_menu._notifications_severity_filter_button.pressed.emit()
	_check(_menu.notification_severity_filter() == "info", "severity.click")
	# Set severity warning via keys.
	_menu.handle_key(KEY_RIGHT)
	_check(_menu.notification_severity_filter() == "warning", "severity.set_warning")

	# --- combined category + severity --------------------------------------
	_check(_menu.handle_key(KEY_UP), "combined.up")
	_check(_menu.notification_focus_id() == "notifications_category", "combined.focus_category")
	_menu.handle_key(KEY_RIGHT) # construction
	_check(_menu.notification_category_filter() == "construction", "combined.category_construction")
	_check(_menu.notification_severity_filter() == "warning", "combined.severity_warning")
	_check(_menu.notification_shown_count() == 2, "combined.count")
	_check(_menu.notification_row_text(0).contains("Scaffold check") and _menu.notification_row_text(1).contains("Road blocked"), "combined.order")
	var combined_snap: Dictionary = _menu.notifications_snapshot()
	var combined_filters: Dictionary = combined_snap.get("filters", {}) as Dictionary
	_check(int(combined_filters.get("shown", -1)) == 2 and int(combined_filters.get("history", -1)) == 7, "combined.snapshot_counts")
	_check(JSON.stringify(_center.entries()) == stored_before, "combined.model_unchanged")
	# construction + error has no match (errors always fold into system).
	_menu._notifications_severity_filter_button.grab_focus()
	_check(_menu.notification_focus_id() == "notifications_severity", "combined.severity_focus")
	_menu.handle_key(KEY_RIGHT) # warning -> error
	_check(_menu.notification_severity_filter() == "error", "combined.error_filter")
	_check(_menu.notification_shown_count() == 0 and _menu.notification_row_count() == 0, "empty.no_rows")
	_check(_menu.notification_history_count() == 7, "empty.history_kept")
	_check(_menu.notification_filter_empty(), "empty.flag")
	_check(_menu.notification_empty_visible(), "empty.visible")
	_check(_menu.notification_empty_text() == EMPTY_FILTER_EN, "empty.filter_text")
	_check(_menu.notification_status_text() == EMPTY_FILTER_EN, "empty.status")
	_check(_menu.notification_clear_enabled(), "empty.clear_still_enabled")
	var empty_snap: Dictionary = _menu.notifications_snapshot()
	_check(bool((empty_snap.get("filters", {}) as Dictionary).get("empty_filter", false)), "empty.snapshot")
	_check(str((empty_snap.get("empty_label", {}) as Dictionary).get("name", "")) == EMPTY_FILTER_EN, "empty.label_a11y")
	_check(EMPTY_FILTER_EN != EMPTY_HISTORY_EN, "empty.distinct_history")
	_check(JSON.stringify(_center.entries()) == stored_before, "empty.model_unchanged")
	_check(_menu.notifications_open() and _menu.is_open() and get_tree().paused, "empty.still_modal")

	# --- close/reopen preserves filters and closed ring/traversal ----------
	_check(_menu.handle_key(KEY_ESCAPE), "focus.esc")
	_check(not _menu.notifications_open() and _menu.is_open() and get_tree().paused, "focus.esc_panel_only")
	_check(_menu.focused_id() == "notifications", "focus.esc_return")
	_check(_menu.notification_category_filter() == "construction", "focus.filter_category_kept")
	_check(_menu.notification_severity_filter() == "error", "focus.filter_severity_kept")
	_check(_menu.open_notifications(), "focus.reopen")
	_check(_menu.notification_shown_count() == 0 and _menu.notification_filter_empty(), "focus.reopen_empty")
	_check(_menu.notification_focus_id() == "notifications_category", "focus.reopen_first_filter")
	# Ring order: category -> severity -> Sort -> search -> Copy -> Export -> Clear all -> Close -> category when empty.
	_check(
		_menu.handle_key(KEY_TAB)
			and _menu.notification_focus_id() == "notifications_severity",
		"ring.tab_severity"
	)
	_check(_menu.handle_key(KEY_TAB), "ring.tab_sort")
	_check(_menu.notification_focus_id() == "notifications_sort", "ring.tab_sort_focus")
	_check(
		_menu.handle_key(KEY_TAB)
			and _menu.notification_focus_id() == "notifications_search",
		"ring.tab_search_focus"
	)
	_check(_menu.handle_key(KEY_TAB), "ring.tab_copy")
	_check(_menu.notification_focus_id() == "notifications_copy", "ring.tab_copy_focus")
	_check(_menu.handle_key(KEY_TAB), "ring.tab_export")
	_check(_menu.notification_focus_id() == "notifications_export", "ring.tab_export_focus")
	_check(_menu.handle_key(KEY_TAB), "ring.tab2")
	_check(_menu.notification_focus_id() == "notifications_clear", "ring.tab_clear")
	_check(_menu.handle_key(KEY_TAB), "ring.tab3")
	_check(_menu.notification_focus_id() == "notifications_close", "ring.tab_close")
	_check(_menu.handle_key(KEY_TAB), "ring.tab4")
	_check(_menu.notification_focus_id() == "notifications_category", "ring.tab_wrap")
	_check(_menu.handle_key(KEY_TAB, true), "ring.shift_tab")
	_check(_menu.notification_focus_id() == "notifications_close", "ring.shift_tab_wrap")
	_check(_menu.handle_joy_button(JOY_BUTTON_B), "focus.pad_b")
	_check(not _menu.notifications_open() and _menu.focused_id() == "notifications", "focus.pad_b_return")

	# --- Clear all while a filter hides every row --------------------------
	_check(_menu.open_notifications(), "clear.open")
	_check(_menu.notification_focus_id() == "notifications_category", "clear.reopen_focus")
	_check(_focus_until("notifications_clear"), "clear.focus")
	_check(_menu.handle_key(KEY_ENTER), "clear.enter")
	_check(_center.size() == 0 and _menu.notification_history_count() == 0, "clear.model")
	_check(_menu.notification_shown_count() == 0, "clear.rows")
	_check(not _menu.notification_filter_empty(), "clear.not_filter_empty")
	_check(_menu.notification_empty_visible(), "clear.empty_visible")
	_check(_menu.notification_empty_text() == EMPTY_HISTORY_EN, "clear.empty_history_text")
	_check(_menu.notification_status_text() == "Notifications cleared.", "clear.status")
	_check(not _menu.notification_clear_enabled(), "clear.disabled")
	_check(_menu.notification_category_filter() == "construction" and _menu.notification_severity_filter() == "error", "clear.filters_kept")
	_check(_menu.notifications_open() and _menu.is_open() and get_tree().paused, "clear.still_modal")
	_menu.handle_key(KEY_TAB) # severity
	_menu.handle_key(KEY_TAB) # sort
	_menu.handle_key(KEY_TAB) # search
	_menu.handle_key(KEY_TAB) # copy
	_menu.handle_key(KEY_TAB) # export
	_menu.handle_key(KEY_TAB) # close (clear disabled)
	_check(_menu.notification_focus_id() == "notifications_close", "clear.ring_skips_disabled")
	_check(_menu.handle_joy_button(JOY_BUTTON_B), "clear.close_panel")
	_check(not _menu.notifications_open() and _menu.is_open() and get_tree().paused, "clear.overlay_still_open")
	# Reset filters through the live panel for i18n checks.
	_menu.handle_key(KEY_ESCAPE) # close pause overlay
	_check(not _menu.is_open() and not get_tree().paused, "clear.resumed")

	# --- EN / DE labels, status, and empty-filter copy ---------------------
	_center.clear()
	_world._game_seconds = 100.0
	_world._show_campaign_toast("Cottage complete", 3.0, "info", "construction")
	_world._game_seconds = 101.0
	_world._show_campaign_toast("Treasury low", 3.0, "warning", "economy")
	_menu.open()
	_menu.open_notifications()
	# Filters survived Clear all: construction + error -> no match in EN.
	_check(_menu.notification_shown_count() == 0 and _menu.notification_empty_text() == EMPTY_FILTER_EN, "i18n.en_empty")
	var en_snap: Dictionary = _menu.notifications_snapshot()
	var en_filters: Dictionary = en_snap.get("filters", {}) as Dictionary
	var en_category: Dictionary = en_filters.get("category", {}) as Dictionary
	var en_severity: Dictionary = en_filters.get("severity", {}) as Dictionary
	_check(str(en_category.get("name", "")) == "Category: Construction", "i18n.en_category")
	_check(str(en_severity.get("name", "")) == "Severity: Error", "i18n.en_severity")
	_check(str(en_category.get("description", "")).contains("Activate or Left/Right"), "i18n.en_category_desc")
	# Cycle severity error -> all and category construction -> all via values.
	_menu._notifications_severity_filter_button.grab_focus()
	_menu.handle_key(KEY_RIGHT) # all
	_check(_menu.notification_severity_filter() == "all", "i18n.en_severity_all")
	_check(_menu.notification_shown_count() == 1, "i18n.en_construction_only")
	_menu._notifications_category_filter_button.grab_focus()
	_menu.handle_key(KEY_RIGHT) # economy
	_menu.handle_key(KEY_RIGHT) # citizens
	_menu.handle_key(KEY_RIGHT) # multiplayer
	_menu.handle_key(KEY_RIGHT) # system
	_menu.handle_key(KEY_RIGHT) # all
	_check(_menu.notification_category_filter() == "all" and _menu.notification_shown_count() == 2, "i18n.en_all")
	_check(_menu.notification_status_text() == "Category: All · Severity: All · 2 shown", "i18n.en_result_status")
	_menu.close_notifications()
	_world.i18n.set_locale("de")
	_menu._apply_labels()
	_menu.open_notifications()
	var de_snap: Dictionary = _menu.notifications_snapshot()
	var de_filters: Dictionary = de_snap.get("filters", {}) as Dictionary
	var de_category: Dictionary = de_filters.get("category", {}) as Dictionary
	var de_severity: Dictionary = de_filters.get("severity", {}) as Dictionary
	_check(str(de_category.get("name", "")) == "Kategorie: Alle" and str(de_category.get("name", "")) != str(en_category.get("name", "")), "i18n.de_category")
	_check(str(de_severity.get("name", "")) == "Schweregrad: Alle" and str(de_severity.get("name", "")) != str(en_severity.get("name", "")), "i18n.de_severity")
	_check(str(de_category.get("description", "")) != str(en_category.get("description", "")), "i18n.de_category_desc")
	_check(not str(de_category.get("name", "")).contains("!base."), "i18n.de_no_raw")
	# DE result status on cycle, then DE empty-filter status/state.
	_menu._notifications_category_filter_button.grab_focus()
	_menu.handle_key(KEY_RIGHT) # construction in DE
	_check(_menu.notification_status_text() == "Kategorie: Bau · Schweregrad: Alle · 1 angezeigt", "i18n.de_result_status")
	_menu._notifications_severity_filter_button.grab_focus()
	_menu.handle_key(KEY_LEFT) # all -> error
	_check(_menu.notification_severity_filter() == "error", "i18n.de_error_filter")
	_check(_menu.notification_status_text() == EMPTY_FILTER_DE, "i18n.de_empty_status")
	_check(_menu.notification_empty_text() == EMPTY_FILTER_DE, "i18n.de_empty_text")
	_check(EMPTY_FILTER_DE != EMPTY_FILTER_EN, "i18n.de_empty_differs")
	var de_empty_snap: Dictionary = _menu.notifications_snapshot()
	_check(str((de_empty_snap.get("empty_label", {}) as Dictionary).get("name", "")) == EMPTY_FILTER_DE, "i18n.de_empty_a11y")
	_check(not _menu.notification_empty_text().contains("!base."), "i18n.de_empty_no_raw")
	_menu.close_notifications()
	_menu.resume()

	# --- pseudo expansion: all notification filter copy stays <= 120 ------
	var en_i18n = WorldI18n.new("en")
	var pseudo_table: Dictionary = {}
	var pseudo_templates_ok := true
	for key in en_i18n.keys("en"):
		var raw_key := str(key)
		if not raw_key.begins_with("base.ui.notifications."):
			continue
		var raw_value: String = str(en_i18n.raw(raw_key, "en"))
		var pseudo_value := _pseudo_text(raw_value)
		pseudo_table[raw_key] = pseudo_value
		if raw_key.contains(".filter.") and pseudo_value.length() > A11Y_LIMIT:
			pseudo_templates_ok = false
	_check(pseudo_templates_ok, "i18n.pseudo_templates")
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table(pseudo_table)
	_menu._apply_labels()
	_menu.open()
	_menu.open_notifications()
	# Filters are construction + error -> no match; cycle the focused category
	# so the pseudo live status and empty-filter copy render through the table.
	_check(_menu.notification_filter_empty(), "i18n.pseudo_empty_state")
	_menu._notifications_category_filter_button.grab_focus()
	_menu.handle_key(KEY_RIGHT)
	_check(_menu.notification_filter_empty(), "i18n.pseudo_empty_after_cycle")
	var pseudo_snap: Dictionary = _menu.notifications_snapshot()
	var pseudo_filters: Dictionary = pseudo_snap.get("filters", {}) as Dictionary
	var pseudo_ok := true
	for part in ["category", "severity"]:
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
	for part in ["title", "panel", "hint", "status", "clear", "close"]:
		var entry: Dictionary = pseudo_snap.get(part, {}) as Dictionary
		if str(entry.get("name", "")).length() > A11Y_LIMIT:
			pseudo_ok = false
		if str(entry.get("description", "")).length() > A11Y_LIMIT:
			pseudo_ok = false
		if str(entry.get("description", "")).contains("!base."):
			pseudo_ok = false
	var pseudo_empty: Dictionary = pseudo_snap.get("empty_label", {}) as Dictionary
	if str(pseudo_empty.get("name", "")).is_empty() \
			or str(pseudo_empty.get("name", "")).length() > A11Y_LIMIT \
			or not str(pseudo_empty.get("name", "")).contains("«") \
			or str(pseudo_empty.get("name", "")).contains("!base."):
		pseudo_ok = false
	var pseudo_status_entry: Dictionary = pseudo_snap.get("status", {}) as Dictionary
	if str(pseudo_status_entry.get("description", "")).is_empty() \
			or str(pseudo_status_entry.get("description", "")).length() > A11Y_LIMIT \
			or not str(pseudo_status_entry.get("description", "")).contains("«") \
			or str(pseudo_status_entry.get("description", "")).contains("!base."):
		pseudo_ok = false
	_check(pseudo_ok, "i18n.pseudo_a11y")
	_menu.close_notifications()
	_menu.resume()
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	_menu._apply_labels()

	# --- readonly: every world store checksum and save signature unchanged -
	_check(_state_matches(state_before), "readonly.state")
	_check(JSON.stringify(_center.entries()) != "", "readonly.model_json")
	_check(_center.size() == 2, "readonly.history_rows")
	_check(_world.toast_center.size() == 2, "readonly.world_history")

	if _failures.is_empty():
		print(
			"NOTIFICATION_FILTER status=ok checks=%d category=1 severity=1 empty=1 pad=1 focus=1 i18n=1" % _checks
		)
		get_tree().quit(0)
		return
	push_error("Notification filter smoke failed: " + ", ".join(_failures))
	print("NOTIFICATION_FILTER status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)


func _focus_until(target: String) -> bool:
	for _step in 20:
		if _menu.notification_focus_id() == target:
			return true
		_menu.handle_key(KEY_DOWN)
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
