extends Node

## Headless contract for deterministic read-only sort modes in the pause
## overlay's Notifications panel (docs/102, docs/100 B-126).
##
## Boots the real world scene with an isolated profile so the developer
## profile is never touched. Covered:
##   time     - default/newest preserves the existing newest-first arrival
##              order and header contract
##   oldest   - oldest reverses chronological order deterministically
##   severity - Error > Warning > Info with deterministic newer-first ties
##   category - canonical category grouping with deterministic ties
##   name     - case-folded message A-Z with deterministic newer-first ties
##   tie      - equal primary keys never reorder arbitrarily; day/time/seq/
##              arrival tie-breaking is stable across refresh and reopen
##   filter   - category AND severity filtering runs before sorting
##   export   - search/filter + sort match displayed and Copy/Export TSV order
##              while keeping the existing summary/filter header contract
##   focus    - sort joins the closed ring and keeps focus across refresh;
##              session state survives close/reopen and Esc/B return focus
##   pad      - keyboard, D-pad, A, and click cycle the sort control
##   i18n     - EN/DE sort labels/status differ with no raw keys; pseudo
##              expanded a11y/status copy stays <= 120 characters
##   readonly - sorting never mutates history, world stores, saves, profile
##              acknowledgements, or the legacy profile; fresh world resets
##
## Run with `--headless`; prints:
##
##   NOTIFICATION_SORT status=ok checks=<n> time=1 oldest=1 severity=1 category=1 name=1 tie=1 filter=1 export=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const ToastCenter = preload("res://toast_center.gd")
const MenuSettings = preload("res://menu_settings.gd")
const WorldI18n = preload("res://world_i18n.gd")
const Profile = preload("res://profile.gd")
const UiMotion = preload("res://ui_motion.gd")

const A11Y_LIMIT := 120
const PROFILE := "notification_sort_smoke"
const EXPORT_DIR := "user://notification_sort_smoke_exports"
const SORT_I18N_KEYS := [
	"base.ui.notifications.sort.label",
	"base.ui.notifications.sort.a11y",
	"base.ui.notifications.sort.value.newest",
	"base.ui.notifications.sort.value.oldest",
	"base.ui.notifications.sort.value.severity",
	"base.ui.notifications.sort.value.category",
	"base.ui.notifications.sort.value.name",
	"base.ui.notifications.sort.result",
	"base.ui.notifications.sort.result_search",
]
const EXPECTED_NEWEST := [
	["Repeat note", 10], ["Repeat note", 9], ["Tie note", 8], ["Tie note", 7],
	["Charlie chat", 6], ["Echo road", 5], ["Zulu failure", 4],
	["Bravo move", 3], ["Delta tax", 2], ["Alpha cottage", 1],
]
const EXPECTED_OLDEST := [
	["Alpha cottage", 1], ["Delta tax", 2], ["Bravo move", 3],
	["Zulu failure", 4], ["Echo road", 5], ["Charlie chat", 6],
	["Tie note", 7], ["Tie note", 8], ["Repeat note", 9], ["Repeat note", 10],
]
const EXPECTED_SEVERITY := [
	["Zulu failure", 4], ["Tie note", 8], ["Echo road", 5], ["Delta tax", 2],
	["Repeat note", 10], ["Repeat note", 9], ["Tie note", 7],
	["Charlie chat", 6], ["Bravo move", 3], ["Alpha cottage", 1],
]
const EXPECTED_CATEGORY := [
	["Bravo move", 3], ["Repeat note", 10], ["Repeat note", 9],
	["Tie note", 8], ["Tie note", 7], ["Echo road", 5],
	["Alpha cottage", 1], ["Delta tax", 2], ["Charlie chat", 6],
	["Zulu failure", 4],
]
const EXPECTED_NAME := [
	["Alpha cottage", 1], ["Bravo move", 3], ["Charlie chat", 6],
	["Delta tax", 2], ["Echo road", 5], ["Repeat note", 10],
	["Repeat note", 9], ["Tie note", 8], ["Tie note", 7],
	["Zulu failure", 4],
]
const EXPECTED_CONSTRUCTION_NAME := [
	["Alpha cottage", 1], ["Echo road", 5], ["Repeat note", 10],
	["Repeat note", 9], ["Tie note", 8], ["Tie note", 7],
]
const EXPECTED_CONSTRUCTION_WARNING_OLDEST := [
	["Echo road", 5], ["Tie note", 8],
]
const EXPECTED_NOTE_OLDEST := [
	["Tie note", 7], ["Tie note", 8], ["Repeat note", 9], ["Repeat note", 10],
]
const EXPECTED_NOTE_NAME := [
	["Repeat note", 10], ["Repeat note", 9], ["Tie note", 8], ["Tie note", 7],
]

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _menu
var _center
var _legacy_before := PackedByteArray()
var _export_abs := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	MenuSettings.apply_reduced_motion(false)
	_remove_dir(EXPORT_DIR)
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
	_menu.notification_set_export_dir(EXPORT_DIR)
	_export_abs = ProjectSettings.globalize_path(_menu.notification_export_path())
	_check(_export_abs.is_absolute_path(), "setup.export_path")

	# --- deterministic fixture with days/seqs and equal-key ties -----------
	_center.clear()
	_world._game_seconds = 50.0
	_world._show_campaign_toast("Alpha cottage", 3.0, "info", "construction")
	_world._game_seconds = 55.0
	_world._show_campaign_toast("Delta tax", 3.0, "warning", "economy")
	_world._game_seconds = 60.0
	_world._show_campaign_toast("Bravo move", 3.0, "info", "citizens")
	_world._game_seconds = 65.0
	_world._show_campaign_toast("Zulu failure", 3.0, "error", "construction")
	_world._game_seconds = 70.0
	_world._show_campaign_toast("Echo road", 3.0, "warning", "construction")
	_world._game_seconds = 75.0
	_world._show_campaign_toast("Charlie chat", 3.0, "info", "multiplayer")
	# Same day/time/message/category with different severities: same-second
	# dedupe does not collapse them; equal-name/equal-category ties resolve by
	# the deterministic sequence/arrival order.
	_world._game_seconds = 80.0
	_world._show_campaign_toast("Tie note", 3.0, "info", "construction")
	_world._show_campaign_toast("Tie note", 3.0, "warning", "construction")
	_world._game_seconds = 85.0
	_world._show_campaign_toast("Repeat note", 3.0, "info", "construction")
	_world._game_seconds = 95.0
	_world._show_campaign_toast("Repeat note", 3.0, "info", "construction")
	_check(_center.size() == 10, "fixture.count")
	_check(str(_center.entries()[0].get("text", "")) == "Repeat note", "fixture.newest")
	_check(int(_center.entries()[0].get("seq", 0)) == 10, "fixture.seq10")
	_check(str(_center.entries()[6].get("category", "")) == "system", "fixture.error_system")
	var history_before: Array = _center.entries()
	var stored_before := JSON.stringify(history_before)
	var state_before := _state_snapshot()
	var save_before := _save_snapshot()
	var profile_path := Profile.notifications_path()

	# --- default/newest mode matches existing arrival order -----------------
	_check(_menu.open(), "panel.open")
	_check(_menu.open_notifications(), "panel.notifications")
	_check(_menu.notifications_open() and get_tree().paused, "panel.modal")
	var profile_after_open := _file_bytes(profile_path)
	_check(_menu.notification_sort_mode() == "newest", "time.default_mode")
	_check(_menu.notification_focus_id() == "notification_0", "time.initial_focus")
	_check(_menu.notification_shown_count() == 10, "time.row_count")
	_check(_expect_order(EXPECTED_NEWEST), "time.order")
	_check(_menu.notification_status_text() == "", "time.status")
	var en_snap: Dictionary = _menu.notifications_snapshot()
	var en_filters: Dictionary = en_snap.get("filters", {}) as Dictionary
	var en_sort: Dictionary = en_filters.get("sort", {}) as Dictionary
	var en_sort_name := str(en_sort.get("name", ""))
	var en_sort_desc := str(en_sort.get("description", ""))
	_check(
		en_sort_name == "Sort: Newest"
			and str(en_filters.get("sort_value", "")) == "newest",
		"time.label"
	)
	_check(
		not en_sort_desc.is_empty()
			and en_sort_desc != en_sort_name
			and en_sort_desc.length() <= A11Y_LIMIT
			and str(_menu.notification_sort_button().accessibility_description) == en_sort_desc,
		"time.a11y"
	)
	_check(
		_menu.notification_sort_button() != null
			and _menu.notification_sort_button().focus_mode == Control.FOCUS_ALL,
		"time.focusable"
	)
	_check(_menu.notification_visible_export_rows().size() == 10, "time.export_rows")
	_check(_menu.copy_notifications().get("text", "").begins_with(
		"# Notifications — showing all 10 notifications\n"
		+ "# Category: All · Severity: All · Search: none\n"
		+ "Day\tTime\tCategory\tSeverity\tAnchor\tMessage\tCount\tSeq\tAck key\n"
	), "time.header")

	# --- keyboard/pad/click cycling and labels ------------------------------
	_check(_focus_until("notifications_sort"), "pad.focus_sort")
	_check(_menu.handle_key(KEY_RIGHT), "pad.right")
	_check(_menu.notification_sort_mode() == "oldest", "oldest.mode")
	_check(_menu.notification_focus_id() == "notifications_sort", "oldest.focus_kept")
	_check(_menu.notification_sort_button().text == "Sort: Oldest", "oldest.label")
	_check(
		_menu.notification_status_text() == "Sort: Oldest · Category: All · Severity: All · 10 shown",
		"oldest.status"
	)
	_check(
		_menu._notifications_status.accessibility_live == 1
			and _menu.notification_status_text().length() <= A11Y_LIMIT
			and str(_menu.notifications_snapshot().get("status", {}).get("description", "")).length() <= A11Y_LIMIT,
		"oldest.polite_status"
	)
	_check(_expect_order(EXPECTED_OLDEST), "oldest.order")
	_check(_menu.handle_joy_button(JOY_BUTTON_DPAD_RIGHT), "pad.dpad_right")
	_check(_menu.notification_sort_mode() == "severity", "severity.mode")
	_check(_menu.handle_joy_button(JOY_BUTTON_A), "pad.a_cycle")
	_check(_menu.notification_sort_mode() == "category", "category.mode")
	_check(_menu.handle_key(KEY_ENTER), "pad.enter_cycle")
	_check(_menu.notification_sort_mode() == "name", "name.mode")
	_check(_menu.handle_key(KEY_LEFT), "pad.left")
	_check(_menu.notification_sort_mode() == "category", "category.left_mode")
	_check(_menu.handle_key(KEY_SPACE), "pad.space_cycle")
	_check(_menu.notification_sort_mode() == "name", "name.space_mode")
	_menu.notification_sort_button().pressed.emit()
	_check(_menu.notification_sort_mode() == "newest", "time.wrap_newest")
	_menu.notification_sort_button().pressed.emit()
	_check(_menu.notification_sort_mode() == "oldest", "oldest.click_mode")
	_check(_menu.handle_key(KEY_LEFT), "pad.left_wrap")
	_check(_menu.notification_sort_mode() == "newest", "time.left_wrap")

	# --- severity mode + deterministic ties ---------------------------------
	_select_sort("severity")
	_check(_expect_order(EXPECTED_SEVERITY), "severity.order")
	_check(_displayed_seqs_slice(4, 7) == [10, 9, 7], "severity.info_tie")
	_check(_displayed_seqs_slice(1, 4) == [8, 5, 2], "severity.warning_tie")
	_check(_menu.notification_status_text().begins_with("Sort: Severity"), "severity.status")
	_check(_verify_row_severity_monotonic(), "severity.rank")

	# --- category mode + ties ------------------------------------------------
	_select_sort("category")
	_check(_expect_order(EXPECTED_CATEGORY), "category.order")
	_check(_displayed_seqs_slice(1, 7) == [10, 9, 8, 7, 5, 1], "category.construction_tie")
	var categories := _displayed_categories()
	var sorted_categories := true
	for index in range(1, categories.size()):
		if str(categories[index - 1]) > str(categories[index]):
			sorted_categories = false
	_check(sorted_categories, "category.grouping")
	_check(_menu.notification_sort_button().text == "Sort: Category", "category.label")

	# --- name mode + ties ----------------------------------------------------
	_select_sort("name")
	_check(_expect_order(EXPECTED_NAME), "name.order")
	_check(_displayed_seqs_slice(5, 7) == [10, 9], "name.repeat_tie")
	_check(_displayed_seqs_slice(7, 9) == [8, 7], "name.tie_tie")
	_check(_menu.notification_sort_button().text == "Sort: Name", "name.label")
	# Reopen preserves the session sort and produces the identical order.
	_check(_menu.close_notifications(), "tie.close")
	_check(_menu.open_notifications(), "tie.reopen")
	_check(_menu.notification_sort_mode() == "name", "tie.mode_kept")
	_check(_expect_order(EXPECTED_NAME), "tie.reopen_order")
	_check(_menu.notification_sort_mode() == "name", "tie.export_mode")

	# --- filter first, then sort --------------------------------------------
	_set_category("construction")
	_check(_menu.notification_category_filter() == "construction", "filter.category")
	_check(_menu.notification_shown_count() == 6, "filter.count")
	_check(_expect_order(EXPECTED_CONSTRUCTION_NAME), "filter.sort_order")
	_check(
		_menu.notification_status_text()
			== "Sort: Name · Category: Construction · Severity: All · 6 shown",
		"filter.status"
	)
	_set_severity("warning")
	_check(_menu.notification_shown_count() == 2, "filter.combined_count")
	_check(_expect_order([["Echo road", 5], ["Tie note", 8]]), "filter.combined_name")
	_select_sort("oldest")
	_check(_expect_order(EXPECTED_CONSTRUCTION_WARNING_OLDEST), "filter.combined_oldest")
	_set_category("all")
	_set_severity("all")
	_check(_menu.notification_shown_count() == 10, "filter.reset")

	# --- search + sort -------------------------------------------------------
	_menu.set_notification_search_text("note")
	_check(_menu.notification_shown_count() == 4, "filter.search_count")
	_check(_expect_order(EXPECTED_NOTE_OLDEST), "filter.search_oldest")
	_check(
		_menu.notification_status_text()
			== "Search: note · Sort: Oldest · 4 shown",
		"filter.search_status"
	)
	_select_sort("name")
	_check(_expect_order(EXPECTED_NOTE_NAME), "filter.search_name")
	_menu.set_notification_search_text("zzz")
	_check(_menu.notification_shown_count() == 0 and _menu.notification_filter_empty(), "filter.search_empty")
	_check(_menu.notification_status_text() == "No notifications match this search.", "filter.search_empty_copy")
	_menu.set_notification_search_text("")
	_select_sort("name")
	_check(_menu.notification_shown_count() == 10, "filter.search_clear")
	_check(_expect_order(EXPECTED_NAME), "filter.search_clear_order")

	# --- Copy/Export TSV order matches visible filtered/sorted rows ---------
	var name_copy: Dictionary = _menu.copy_notifications()
	var name_text := str(name_copy.get("text", ""))
	_check(
		bool(name_copy.get("ok", false))
			and str(name_copy.get("status", "")) == "unavailable"
			and int(name_copy.get("rows", -1)) == 10
			and not bool(name_copy.get("filtered", true)),
		"export.copy_contract"
	)
	_check(
		name_text.begins_with(
			"# Notifications — showing all 10 notifications\n"
			+ "# Category: All · Severity: All · Search: none\n"
			+ "Day\tTime\tCategory\tSeverity\tAnchor\tMessage\tCount\tSeq\tAck key\n"
		),
		"export.header_default"
	)
	_check(_text_matches_order(name_text, EXPECTED_NAME), "export.name_order")
	_check(
		_menu.notification_visible_export_rows().size() == 10
			and str(_menu.notification_visible_export_rows()[0][5]) == "Alpha cottage",
		"export.visible_rows"
	)
	var first_export: Dictionary = _menu.export_notifications()
	var file_text := FileAccess.get_file_as_string(_export_abs)
	_check(
		bool(first_export.get("ok", false))
			and str(first_export.get("status", "")) == "exported"
			and file_text == name_text
			and FileAccess.get_file_as_bytes(_export_abs).size() == int(first_export.get("bytes", -1))
			and not FileAccess.file_exists(_export_abs + ".tmp"),
		"export.atomic_equal"
	)
	var second_export: Dictionary = _menu.export_notifications()
	_check(
		bool(second_export.get("ok", false))
			and FileAccess.get_file_as_string(_export_abs) == file_text
			and str(second_export.get("text", "")) == name_text,
		"export.deterministic"
	)
	_set_category("construction")
	var filtered_copy: Dictionary = _menu.copy_notifications()
	var filtered_text := str(filtered_copy.get("text", ""))
	_check(
		bool(filtered_copy.get("filtered", false))
			and int(filtered_copy.get("rows", -1)) == 6
			and int(filtered_copy.get("total_rows", -1)) == 10
			and filtered_text.begins_with(
				"# Notifications — showing 6 of 10 notifications\n"
				+ "# Category: Construction · Severity: All · Search: none\n"
			)
			and _text_matches_order(filtered_text, EXPECTED_CONSTRUCTION_NAME),
		"export.filtered_sort"
	)
	var filtered_export: Dictionary = _menu.export_notifications()
	_check(
		bool(filtered_export.get("ok", false))
			and FileAccess.get_file_as_string(_export_abs) == filtered_text,
		"export.filtered_equal"
	)
	_set_category("all")
	_menu.set_notification_search_text("note")
	_select_sort("oldest")
	var search_copy: Dictionary = _menu.copy_notifications()
	var search_text := str(search_copy.get("text", ""))
	_check(
		int(search_copy.get("rows", -1)) == 4
			and search_text.begins_with(
				"# Notifications — showing 4 of 10 notifications\n"
				+ "# Category: All · Severity: All · Search: note\n"
			)
			and _text_matches_order(search_text, EXPECTED_NOTE_OLDEST),
		"export.search_sort"
	)
	var search_export: Dictionary = _menu.export_notifications()
	_check(
		bool(search_export.get("ok", false))
			and FileAccess.get_file_as_string(_export_abs) == search_text
			and not FileAccess.file_exists(_export_abs + ".tmp"),
		"export.search_equal"
	)
	_menu.set_notification_search_text("")
	_select_sort("newest")
	_check(_expect_order(EXPECTED_NEWEST), "export.default_restored")

	# --- focus ring, Esc/B, reduced motion, pad close ----------------------
	_check(_focus_until("notifications_sort"), "focus.sort_focus")
	_check(_menu.handle_key(KEY_TAB), "focus.tab_search")
	_check(_menu.notification_focus_id() == "notifications_search", "focus.at_search")
	_check(_menu.handle_key(KEY_TAB, true), "focus.shift_tab_sort")
	_check(_menu.notification_focus_id() == "notifications_sort", "focus.back_sort")
	_check(_menu.handle_key(KEY_UP), "focus.up_severity")
	_check(_menu.notification_focus_id() == "notifications_severity", "focus.at_severity")
	_check(_menu.handle_key(KEY_DOWN), "focus.down_sort")
	_check(_menu.notification_focus_id() == "notifications_sort", "focus.at_sort")
	_check(_menu.handle_key(KEY_DOWN), "focus.down_search")
	_check(_menu.notification_focus_id() == "notifications_search", "focus.at_search_down")
	_check(_menu.handle_key(KEY_UP), "focus.up_sort")
	_check(_menu.notification_focus_id() == "notifications_sort", "focus.at_sort_up")
	_select_sort("category")
	_check(_menu.handle_key(KEY_ESCAPE), "focus.esc")
	_check(
		not _menu.notifications_open() and _menu.is_open() and get_tree().paused
		and _menu.focused_id() == "notifications",
		"focus.esc_panel_only"
	)
	_check(_menu.open_notifications(), "focus.reopen")
	_check(_menu.notification_sort_mode() == "category", "focus.sort_kept")
	_check(_menu.notification_focus_id() == "notification_0", "focus.reopen_row")
	_check(_menu.handle_joy_button(JOY_BUTTON_B), "focus.pad_b")
	_check(
		not _menu.notifications_open() and _menu.is_open() and get_tree().paused
		and _menu.focused_id() == "notifications",
		"focus.pad_b_return"
	)
	MenuSettings.apply_reduced_motion(true)
	_check(_menu.open_notifications(), "focus.reduced_open")
	_check(not UiMotion.is_active(_menu._notifications_root), "focus.reduced_no_tween")
	_check(_menu.notification_sort_mode() == "category", "focus.reduced_mode_kept")
	MenuSettings.apply_reduced_motion(false)
	_menu.apply_direction("rtl")
	await get_tree().process_frame
	var panel_rect: Rect2 = _menu._notifications_panel.get_global_rect()
	_check(
		_menu._root.layout_direction == Control.LAYOUT_DIRECTION_RTL
			and _rect_inside(
				_menu.notification_sort_button().get_global_rect(), panel_rect
			),
		"focus.rtl_sort_bounded"
	)
	_menu.apply_direction("ltr")
	_check(
		_menu._root.layout_direction == Control.LAYOUT_DIRECTION_LTR,
		"focus.rtl_restored"
	)
	_check(_menu.close_notifications(), "focus.close_before_i18n")

	# --- EN / DE copy, labels, status, pseudo bounds -----------------------
	_world.i18n.set_locale("de")
	_menu._apply_labels()
	_check(_menu.open_notifications(), "i18n.de_open")
	_select_sort("newest")
	var de_snap: Dictionary = _menu.notifications_snapshot()
	var de_filters: Dictionary = de_snap.get("filters", {}) as Dictionary
	var de_sort: Dictionary = de_filters.get("sort", {}) as Dictionary
	_check(
		str(de_sort.get("name", "")) == "Sortierung: Neueste"
			and str(de_sort.get("name", "")) != en_sort_name,
		"i18n.de_label"
	)
	_check(
		str(de_sort.get("description", "")) != en_sort_desc
			and str(de_sort.get("description", "")) != ""
			and not str(de_sort.get("description", "")).contains("!base."),
		"i18n.de_desc"
	)
	_focus_until("notifications_sort")
	_check(_menu.handle_key(KEY_RIGHT), "i18n.de_cycle")
	_check(
		_menu.notification_sort_button().text == "Sortierung: Älteste"
			and _menu.notification_status_text().contains("Sortierung: Älteste")
			and _menu.notification_status_text().contains("10 angezeigt")
			and not _menu.notification_status_text().contains("!base.")
			and _menu.notification_status_text().length() <= A11Y_LIMIT,
		"i18n.de_status"
	)
	_check(_expect_order(EXPECTED_OLDEST), "i18n.de_order")
	_menu.close_notifications()
	_world.i18n.set_locale("en")
	_menu._apply_labels()
	var en_i18n = WorldI18n.new("en")
	var pseudo_table: Dictionary = {}
	var pseudo_templates_ok := true
	for raw_key in SORT_I18N_KEYS:
		var key := str(raw_key)
		var raw_en: String = str(en_i18n.raw(key, "en"))
		var pseudo_value := _pseudo_text(raw_en)
		if raw_en.is_empty() or pseudo_value.length() > A11Y_LIMIT:
			pseudo_templates_ok = false
		pseudo_table[key] = pseudo_value
	_check(pseudo_templates_ok, "i18n.pseudo_templates")
	_world.i18n.set_override_table(pseudo_table)
	_menu._apply_labels()
	_check(_menu.open_notifications(), "i18n.pseudo_open")
	_menu.set_notification_search_text("note")
	_select_sort("name")
	var pseudo_snap: Dictionary = _menu.notifications_snapshot()
	var pseudo_filters: Dictionary = pseudo_snap.get("filters", {}) as Dictionary
	var pseudo_sort: Dictionary = pseudo_filters.get("sort", {}) as Dictionary
	var pseudo_ok := true
	for part in [pseudo_sort]:
		var entry_name := str(part.get("name", ""))
		var entry_desc := str(part.get("description", ""))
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
	_menu.set_notification_search_text("")
	_menu.close_notifications()
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	_menu._apply_labels()

	# --- readonly: no history/world/save/profile mutation -------------------
	_check(_menu.open_notifications(), "readonly.open")
	_select_sort("name")
	_check(_state_matches(state_before), "readonly.state")
	_check(_save_snapshot() == save_before, "readonly.save")
	_check(_file_bytes(profile_path) == profile_after_open, "readonly.profile")
	_check(_file_bytes("user://notifications.cfg") == _legacy_before, "readonly.legacy")
	_check(not FileAccess.file_exists(profile_path + ".tmp"), "readonly.no_profile_tmp")
	_check(JSON.stringify(_center.entries()) == stored_before, "readonly.history")
	_menu.close_notifications()
	_menu.resume()
	var fresh_world = WorldScene.instantiate()
	add_child(fresh_world)
	await get_tree().process_frame
	_check(
		fresh_world.pause_menu.notification_sort_mode() == "newest"
			and fresh_world.pause_menu.notification_category_filter() == "all"
			and fresh_world.pause_menu.notification_severity_filter() == "all",
		"readonly.session_only"
	)
	_check(_file_bytes(profile_path) == profile_after_open, "readonly.fresh_profile")
	_check(_save_snapshot() == save_before, "readonly.fresh_save")
	fresh_world.free()
	_remove_dir(EXPORT_DIR)

	if _failures.is_empty():
		print(
			"NOTIFICATION_SORT status=ok checks=%d time=1 oldest=1 severity=1 category=1 name=1 tie=1 filter=1 export=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Notification sort smoke failed: " + ", ".join(_failures))
	print("NOTIFICATION_SORT status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)


func _select_sort(mode: String) -> void:
	_check(_focus_until("notifications_sort"), "select.focus_" + mode)
	var guard := 0
	while _menu.notification_sort_mode() != mode and guard < 8:
		_menu.handle_key(KEY_RIGHT)
		guard += 1
	if _menu.notification_sort_mode() != mode:
		_check(false, "select.mode_" + mode)


func _set_category(target: String) -> void:
	for _step in 8:
		if _menu.notification_category_filter() == target:
			return
		_menu._notifications_category_filter_button.grab_focus()
		_menu.handle_key(KEY_RIGHT)


func _set_severity(target: String) -> void:
	for _step in 8:
		if _menu.notification_severity_filter() == target:
			return
		_menu._notifications_severity_filter_button.grab_focus()
		_menu.handle_key(KEY_RIGHT)


func _focus_until(target: String) -> bool:
	for _step in 60:
		if _menu.notification_focus_id() == target:
			return true
		if not _menu.handle_key(KEY_DOWN):
			return false
	return _menu.notification_focus_id() == target


func _displayed_messages() -> Array:
	var messages: Array = []
	for row_entry in _menu._notifications_row_entries:
		messages.append(str((row_entry as Dictionary).get("text", "")))
	return messages


func _displayed_seqs() -> Array:
	var seqs: Array = []
	var history: Array = _center.entries()
	for row_entry in _menu._notifications_row_entries:
		var history_index := int((row_entry as Dictionary).get("history_index", -1))
		if history_index >= 0 and history_index < history.size():
			seqs.append(int(history[history_index].get("seq", 0)))
		else:
			seqs.append(-1)
	return seqs


func _displayed_seqs_slice(start: int, end: int) -> Array:
	var seqs := _displayed_seqs()
	return seqs.slice(start, end)


func _displayed_categories() -> Array:
	var categories: Array = []
	var history: Array = _center.entries()
	for row_entry in _menu._notifications_row_entries:
		var history_index := int((row_entry as Dictionary).get("history_index", -1))
		if history_index >= 0 and history_index < history.size():
			categories.append(str(history[history_index].get("category", "system")))
	return categories


func _expect_order(expected: Array) -> bool:
	if _menu.notification_row_count() != expected.size():
		return false
	var messages := _displayed_messages()
	var seqs := _displayed_seqs()
	var export_rows: Array = _menu.notification_visible_export_rows()
	if export_rows.size() != expected.size():
		return false
	for index in expected.size():
		var pair: Array = expected[index]
		if str(messages[index]) != str(pair[0]):
			return false
		if int(seqs[index]) != int(pair[1]):
			return false
		if not _menu.notification_row_text(index).contains(str(pair[0])):
			return false
		if str(export_rows[index][5]) != str(pair[0]):
			return false
		if int(str(export_rows[index][7])) != int(pair[1]):
			return false
	return true


func _text_matches_order(text: String, expected: Array) -> bool:
	var lines := text.split("\n")
	var start := 3
	if lines.size() < start + expected.size():
		return false
	for index in expected.size():
		var pair: Array = expected[index]
		var cells := str(lines[start + index]).split("\t")
		if cells.size() < 8:
			return false
		if str(cells[5]) != str(pair[0]):
			return false
		if int(str(cells[7])) != int(pair[1]):
			return false
	return true


func _verify_row_severity_monotonic() -> bool:
	var ranks := {"info": 1, "warning": 2, "error": 3}
	var history: Array = _center.entries()
	var previous := 99
	for row_entry in _menu._notifications_row_entries:
		var history_index := int((row_entry as Dictionary).get("history_index", -1))
		if history_index < 0 or history_index >= history.size():
			return false
		var severity := str(history[history_index].get("severity", "info"))
		var rank := int(ranks.get(severity, 0))
		if rank > previous:
			return false
		previous = rank
	return true


func _rect_inside(inner: Rect2, outer: Rect2) -> bool:
	return (
		inner.position.x >= outer.position.x - 1.0
		and inner.position.y >= outer.position.y - 1.0
		and inner.end.x <= outer.end.x + 1.0
		and inner.end.y <= outer.end.y + 1.0
	)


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


func _remove_dir(path: String) -> void:
	var abs_path := ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs_path):
		return
	var dir := DirAccess.open(abs_path)
	if dir == null:
		return
	for name in dir.get_files():
		dir.remove(name)
	for child in dir.get_directories():
		_remove_dir(abs_path.path_join(child))
	DirAccess.remove_absolute(abs_path)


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
