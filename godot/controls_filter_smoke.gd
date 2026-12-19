extends Node

## Deterministic headless contract for the read-only controls reference's live
## action filter (docs/102 §2.2, docs/100 F-3c).
##
## Drives the real `PauseMenu` and `ControlsOverlay` with an isolated settings
## file and asserts:
##   - a focusable LineEdit focuses on open and filters live as text changes;
##   - matching covers localized label, raw action id, live key text, live pad
##     button text, and group id/title, case-insensitively with trimmed input;
##   - results keep deterministic group/action order, hide empty groups, show a
##     localized count, and show a distinct localized no-match state;
##   - whitespace-only queries are inactive, Clear restores the full list, and
##     focus falls back to the filter field;
##   - Tab/Shift+Tab, D-pad Left/Right, and A cycle/activate the modal ring;
##     Up/Down/Page/Home/End/wheel/D-pad scroll still clamp after filtering;
##   - Esc/B, pad B close and restore pause-menu focus; reopening resets the
##     filter and pause state is unchanged;
##   - EN/DE labels, counts, empty copy, and live announcements differ, stay
##     bounded, and never leak raw keys;
##   - filtering, clearing, focus moves, and pad toggles never mutate
##     InputBindings, InputMap, settings, or pause state.
##
## Prints:
##   CONTROLS_FILTER status=ok checks=<n> label=1 id=1 key=1 group=1 empty=1 clear=1 focus=1 pad=1 i18n=1

const MenuSettings = preload("res://menu_settings.gd")
const PauseMenu = preload("res://pause_menu.gd")
const InputBindings = preload("res://input_bindings.gd")
const WorldI18n = preload("res://world_i18n.gd")
const UiMotion = preload("res://ui_motion.gd")

const SETTINGS_PATH := "user://controls_filter_smoke.cfg"
const EXPECTED_TOTAL := 93

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	MenuSettings.apply_reduced_motion(true)
	_remove_test_settings()

	var menu = PauseMenu.new()
	menu.set_settings_path(SETTINGS_PATH)
	add_child(menu)
	await get_tree().process_frame

	_check(menu.open(), "menu.open")
	_check(menu.is_open(), "menu.is_open")
	_check(get_tree().paused, "menu.paused")
	_move_to(menu, "controls")
	_check(menu.focused_id() == "controls", "menu.controls_row")
	_check(menu.handle_key(KEY_ENTER), "overlay.open_enter")

	var overlay = menu.controls_overlay()
	_check(overlay != null, "overlay.exists")
	_check(menu.controls_open(), "overlay.open")
	_check(overlay.is_open(), "overlay.is_open")
	_check(get_tree().paused, "overlay.keeps_pause")
	_check(menu.is_open(), "overlay.menu_open")
	_check(not UiMotion.is_active(overlay), "overlay.instant_root")
	_check(not UiMotion.is_active(overlay._panel), "overlay.instant_panel")
	await get_tree().process_frame
	await get_tree().process_frame

	var input_sig := _input_signature()
	var settings_sig := _settings_signature(SETTINGS_PATH)
	var settings_file := _settings_file_text(SETTINGS_PATH)
	var total: int = int(overlay.total_action_count())
	_check(total == EXPECTED_TOTAL, "open.total")
	_check(overlay.action_count() == EXPECTED_TOTAL, "open.all_rows")
	_check(overlay.filter_text() == "", "open.filter_empty")
	_check(not overlay.is_filter_active(), "open.filter_inactive")
	_check(overlay.filter_status_visible() == false, "open.status_hidden")
	_check(overlay.filter_status_text() == "", "open.status_empty")
	_check(overlay.empty_visible() == false, "open.no_empty")
	_check(overlay.clear_button() != null and overlay.clear_button().disabled, "open.clear_disabled")
	_check(overlay.filter_node() != null, "open.filter_node")
	var filter_field: LineEdit = overlay.filter_node()
	_check(
		filter_field.focus_mode == Control.FOCUS_ALL
		and filter_field.max_length > 0
		and not filter_field.placeholder_text.is_empty(),
		"open.filter_field"
	)
	_check(overlay.focused_target() == "filter", "open.focus_filter")
	_check(overlay.filter_has_focus(), "open.filter_has_focus")
	_check(overlay.visible_group_ids() == overlay.group_ids(), "open.all_groups_visible")
	_check(overlay.group_ids() == ["camera", "build", "time", "ui", "world", "photo"], "open.group_order")
	_check(_a11y_ok(overlay.accessibility_snapshot(), false, false), "open.a11y_bounds")
	var full_order: Array = overlay.action_ids().duplicate()
	_check(_is_ordered_subset(full_order, full_order), "open.order_baseline")

	# --- live typing by localized label, case and outer whitespace -------
	overlay.focus_filter_field()
	await get_tree().process_frame
	filter_field.text = "  PAUSE / RESUME  "
	filter_field.text_changed.emit(filter_field.text)
	_check(overlay.filter_text() == "  PAUSE / RESUME  ", "label.typed_text")
	_check(overlay.action_count() == 1, "label.count")
	_check(overlay.action_ids() == ["time_pause"], "label.ids")
	_check(overlay.visible_group_ids() == ["time"], "label.group")
	_check(overlay.is_filter_active(), "label.active")
	_check(overlay.filter_status_visible(), "label.status_visible")
	_check(overlay.filter_status_text() == "Showing 1 of 93 actions", "label.status_text")
	_check(not overlay.empty_visible(), "label.no_empty")
	_check(not overlay.clear_button().disabled, "label.clear_enabled")
	_check(overlay.last_announcement_kind() == "filter", "label.announce_kind")
	_check(
		overlay.last_announcement() == "Showing 1 of 93 actions.",
		"label.announce_text"
	)
	_check(_is_ordered_subset(overlay.action_ids(), full_order), "label.order")
	_check(_a11y_ok(overlay.accessibility_snapshot(), true, false), "label.a11y_bounds")
	# While the field owns focus, B is text-entry rather than close.
	_check(not overlay.handle_key(KEY_B), "label.b_unclaimed")
	_check(not menu.handle_key(KEY_B), "label.menu_b_unclaimed")
	_check(menu.controls_open(), "label.b_keeps_open")
	_check(overlay.focused_target() == "filter", "label.focus_stays")

	# --- action id --------------------------------------------------------
	overlay.set_filter_text("photo_fov", true)
	_check(overlay.action_ids() == ["photo_fov_decrease", "photo_fov_increase"], "id.ids")
	_check(overlay.visible_group_ids() == ["photo"], "id.group")
	_check(overlay.filter_status_text() == "Showing 2 of 93 actions", "id.status")
	_check(overlay.last_announcement() == "Showing 2 of 93 actions.", "id.announce")
	_check(_is_ordered_subset(overlay.action_ids(), full_order), "id.order")

	# --- bound key (fixed catalog slot) ----------------------------------
	overlay.set_filter_text("ctrl+f3", true)
	_check(overlay.action_ids() == ["perf_hud_page"], "key.ids")
	_check(overlay.visible_group_ids() == ["world"], "key.group")
	_check(overlay.filter_status_text() == "Showing 1 of 93 actions", "key.status")
	_check(overlay.last_announcement().contains("1 of 93"), "key.announce")
	_check(_is_ordered_subset(overlay.action_ids(), full_order), "key.order")

	# --- group/category matching (case-insensitive) ----------------------
	overlay.set_filter_text("  CAMERA  ", true)
	var camera_ids := [
		"forward", "back", "left", "right",
		"camera_preset_1", "camera_preset_2",
	]
	_check(overlay.action_ids() == camera_ids, "group.ids")
	_check(overlay.visible_group_ids() == ["camera"], "group.visible")
	_check(overlay.filter_status_text() == "Showing 6 of 93 actions", "group.status")
	_check(overlay.last_announcement() == "Showing 6 of 93 actions.", "group.announce")
	_check(_is_ordered_subset(overlay.action_ids(), full_order), "group.order")

	# --- pad button text only while the pad column is present ------------
	overlay.set_pad_connected(false)
	overlay.set_filter_text("misc5", true)
	_check(overlay.action_count() == 0, "pad.off_count")
	_check(overlay.visible_group_ids().is_empty(), "pad.off_groups")
	_check(overlay.empty_visible(), "pad.off_empty")
	_check(overlay.filter_status_text() == "Showing 0 of 93 actions", "pad.off_status")
	overlay.set_pad_connected(true)
	_check(overlay.action_ids() == ["delete"], "pad.on_ids")
	_check(overlay.visible_group_ids() == ["build"], "pad.on_group")
	_check(overlay.displayed_pad("delete") == "MISC5", "pad.on_label")
	_check(overlay.filter_status_text() == "Showing 1 of 93 actions", "pad.on_status")
	_check(not overlay.empty_visible(), "pad.on_no_empty")
	overlay.set_filter_text("back, then a", true)
	_check(overlay.action_ids() == ["time_pause"], "pad.phrase_ids")
	overlay.set_filter_text("left stick", true)
	_check(overlay.action_ids() == ["forward", "back", "left", "right"], "pad.stick_ids")
	_check(overlay.visible_group_ids() == ["camera"], "pad.stick_group")
	overlay.set_pad_connected(false)
	_check(overlay.action_count() == 0, "pad.off_refresh_count")

	# --- honest no-match state, whitespace-only behavior, scroll --------
	overlay.set_filter_text("zzzz-no-match", true)
	_check(overlay.action_count() == 0, "empty.count")
	_check(overlay.action_ids().is_empty(), "empty.ids")
	_check(overlay.visible_group_ids().is_empty(), "empty.groups")
	_check(overlay.filter_status_visible(), "empty.status_visible")
	_check(overlay.filter_status_text() == "Showing 0 of 93 actions", "empty.status_text")
	_check(overlay.empty_visible(), "empty.visible")
	_check(overlay.empty_text().contains("No actions match"), "empty.text")
	_check(overlay.empty_text().contains("Clear the filter"), "empty.clear_hint")
	_check(not overlay.empty_text().contains("!base."), "empty.no_raw_key")
	_check(overlay.last_announcement_kind() == "filter", "empty.announce_kind")
	_check(
		overlay.last_announcement() == "No actions match. Showing 0 of 93 actions.",
		"empty.announce_text"
	)
	_check(_a11y_ok(overlay.accessibility_snapshot(), true, true), "empty.a11y_bounds")

	overlay.set_filter_text("   ", true)
	_check(overlay.filter_text() == "   ", "space.text_kept")
	_check(not overlay.is_filter_active(), "space.inactive")
	_check(overlay.action_count() == EXPECTED_TOTAL, "space.all_rows")
	_check(overlay.visible_group_ids() == overlay.group_ids(), "space.all_groups")
	_check(not overlay.filter_status_visible(), "space.status_hidden")
	_check(not overlay.empty_visible(), "space.no_empty")
	_check(not overlay.clear_button().disabled, "space.clear_enabled")
	_check(overlay.last_announcement_kind() == "filter", "space.announce_kind")
	_check(
		overlay.last_announcement() == "Showing all 93 actions.",
		"space.announce_all"
	)
	overlay.clear_filter(true)
	_check(overlay.filter_text() == "", "space.clear_text")
	_check(overlay.action_count() == EXPECTED_TOTAL, "space.clear_rows")
	_check(overlay.clear_button().disabled, "space.clear_disabled_again")

	# Filtered scroll: query the World group, verify ordering and clamps.
	overlay.set_filter_text("world", true)
	_check(overlay.action_count() > 20, "scroll.filtered_rows")
	_check(overlay.visible_group_ids().has("world"), "scroll.world_group")
	_check(_is_ordered_subset(overlay.action_ids(), full_order), "scroll.filtered_order")
	_check(overlay.filter_status_text().contains(" of 93 actions"), "scroll.filtered_status")
	_check(overlay.scroll_offset() == 0, "scroll.reset_on_filter")
	var limit: int = overlay.scroll_limit()
	_check(limit > 0, "scroll.filtered_overflow")
	_check(menu.handle_key(KEY_END), "scroll.end_key")
	_check(overlay.scroll_offset() == limit, "scroll.end_clamp")
	_check(menu.handle_key(KEY_PAGEDOWN), "scroll.pagedown_consumed")
	_check(overlay.scroll_offset() == limit, "scroll.pagedown_clamp")
	_check(menu.handle_key(KEY_PAGEUP), "scroll.pageup_key")
	_check(overlay.scroll_offset() < limit, "scroll.pageup_moved")
	_check(menu.handle_key(KEY_HOME), "scroll.home_key")
	_check(overlay.scroll_offset() == 0, "scroll.home_clamp")
	_check(menu.handle_key(KEY_DOWN), "scroll.down_key")
	_check(overlay.scroll_offset() > 0, "scroll.down_moved")
	_check(menu.handle_key(KEY_UP), "scroll.up_key")
	_check(overlay.scroll_offset() == 0, "scroll.up_clamp")
	_check(menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN), "scroll.pad_down")
	_check(overlay.scroll_offset() > 0, "scroll.pad_down_moved")
	_check(overlay.handle_action("ui_page_down"), "scroll.action_pagedown")
	_check(overlay.handle_action("ui_page_up"), "scroll.action_pageup")
	_check(menu.handle_key(KEY_END), "scroll.end_again")
	_check(overlay.handle_wheel(MOUSE_BUTTON_WHEEL_DOWN), "scroll.wheel_down")
	_check(overlay.scroll_offset() == limit, "scroll.wheel_clamp")
	_check(overlay.handle_wheel(MOUSE_BUTTON_WHEEL_UP), "scroll.wheel_up")
	_check(overlay.scroll_offset() < limit, "scroll.wheel_moved")
	_check(overlay.filter_text() == "world", "scroll.filter_kept")
	_check(overlay.action_count() > 20, "scroll.rows_kept")

	# --- Clear via Tab + Enter restores the full ordered list ------------
	overlay.focus_filter_field()
	await get_tree().process_frame
	_check(menu.handle_key(KEY_TAB), "clear.tab_to_clear")
	_check(overlay.focused_target() == "clear", "clear.focus_clear")
	_check(menu.handle_key(KEY_ENTER), "clear.enter")
	_check(overlay.filter_text() == "", "clear.field_empty")
	_check(overlay.action_count() == EXPECTED_TOTAL, "clear.all_rows")
	_check(overlay.action_ids() == full_order, "clear.full_order")
	_check(overlay.visible_group_ids() == overlay.group_ids(), "clear.groups_back")
	_check(not overlay.filter_status_visible(), "clear.status_hidden")
	_check(not overlay.empty_visible(), "clear.no_empty")
	_check(overlay.clear_button().disabled, "clear.disabled_again")
	_check(overlay.focused_target() == "filter", "clear.focus_fallback")
	_check(overlay.scroll_offset() == 0, "clear.scroll_reset")
	_check(overlay.last_announcement_kind() == "filter", "clear.announce_kind")
	_check(overlay.last_announcement() == "Showing all 93 actions.", "clear.announce")

	# --- Tab / Shift+Tab and action/pad ring when clear is disabled ------
	overlay.focus_filter_field()
	await get_tree().process_frame
	_check(overlay.focused_target() == "filter", "ring.start_filter")
	_check(menu.handle_key(KEY_TAB), "ring.tab_copy")
	_check(overlay.focused_target() == "copy", "ring.at_copy")
	_check(menu.handle_key(KEY_TAB), "ring.tab_export")
	_check(overlay.focused_target() == "export", "ring.at_export")
	_check(menu.handle_key(KEY_TAB), "ring.tab_root")
	_check(overlay.focused_target() == "root", "ring.at_root")
	_check(menu.handle_key(KEY_TAB), "ring.tab_filter_again")
	_check(overlay.focused_target() == "filter", "ring.back_filter")
	_check(menu.handle_key(KEY_TAB, true), "ring.shift_tab_root")
	_check(overlay.focused_target() == "root", "ring.shift_root")
	_check(menu.handle_key(KEY_TAB, true), "ring.shift_tab_export")
	_check(overlay.focused_target() == "export", "ring.shift_export")
	_check(menu.handle_key(KEY_TAB, true), "ring.shift_tab_copy")
	_check(overlay.focused_target() == "copy", "ring.shift_copy")
	_check(menu.handle_key(KEY_TAB, true), "ring.shift_tab_filter")
	_check(overlay.focused_target() == "filter", "ring.shift_filter")
	# Pad ring: filter -> copy -> export -> root; A on root focuses filter.
	_check(menu.handle_joy_button(JOY_BUTTON_DPAD_RIGHT), "ring.pad_filter_next")
	_check(overlay.focused_target() == "copy", "ring.pad_copy")
	_check(menu.handle_joy_button(JOY_BUTTON_DPAD_RIGHT), "ring.pad_copy_next")
	_check(overlay.focused_target() == "export", "ring.pad_export")
	_check(menu.handle_joy_button(JOY_BUTTON_DPAD_RIGHT), "ring.pad_export_next")
	_check(overlay.focused_target() == "root", "ring.pad_root")
	_check(menu.handle_joy_button(JOY_BUTTON_A), "ring.pad_activate_root")
	_check(overlay.focused_target() == "filter", "ring.pad_root_to_filter")

	# Ring with an active filter includes Clear.
	overlay.set_filter_text("build", true)
	overlay.focus_filter_field()
	await get_tree().process_frame
	_check(menu.handle_key(KEY_TAB), "ring.active_tab_clear")
	_check(overlay.focused_target() == "clear", "ring.active_clear")
	_check(menu.handle_key(KEY_TAB), "ring.active_tab_copy")
	_check(overlay.focused_target() == "copy", "ring.active_copy")
	_check(menu.handle_key(KEY_TAB), "ring.active_tab_export")
	_check(overlay.focused_target() == "export", "ring.active_export")
	_check(menu.handle_key(KEY_TAB), "ring.active_tab_root")
	_check(overlay.focused_target() == "root", "ring.active_root")
	_check(menu.handle_key(KEY_TAB), "ring.active_tab_filter")
	_check(overlay.focused_target() == "filter", "ring.active_filter")
	_check(menu.handle_key(KEY_TAB, true), "ring.active_shift_root")
	_check(overlay.focused_target() == "root", "ring.active_shift_root_state")
	_check(menu.handle_key(KEY_TAB, true), "ring.active_shift_export")
	_check(overlay.focused_target() == "export", "ring.active_shift_export_state")
	_check(menu.handle_key(KEY_TAB, true), "ring.active_shift_copy")
	_check(overlay.focused_target() == "copy", "ring.active_shift_copy_state")
	_check(menu.handle_key(KEY_TAB, true), "ring.active_shift_clear")
	_check(overlay.focused_target() == "clear", "ring.active_shift_clear_state")
	_check(menu.handle_key(KEY_TAB, true), "ring.active_shift_filter")
	_check(overlay.focused_target() == "filter", "ring.active_shift_filter_state")
	_check(overlay.handle_action("ui_right"), "ring.action_right")
	_check(overlay.focused_target() == "clear", "ring.action_right_clear")
	_check(overlay.handle_action("ui_left"), "ring.action_left")
	_check(overlay.focused_target() == "filter", "ring.action_left_filter")
	_check(menu.handle_joy_button(JOY_BUTTON_DPAD_RIGHT), "ring.pad_right")
	_check(overlay.focused_target() == "clear", "ring.pad_clear")
	_check(menu.handle_joy_button(JOY_BUTTON_DPAD_LEFT), "ring.pad_left")
	_check(overlay.focused_target() == "filter", "ring.pad_filter")
	_check(menu.handle_joy_button(JOY_BUTTON_DPAD_RIGHT), "ring.pad_right_again")
	_check(overlay.focused_target() == "clear", "ring.pad_clear_again")
	_check(menu.handle_joy_button(JOY_BUTTON_A), "ring.pad_activate_clear")
	_check(overlay.action_count() == EXPECTED_TOTAL, "ring.pad_cleared_rows")
	_check(overlay.filter_text() == "", "ring.pad_cleared_text")
	_check(overlay.focused_target() == "filter", "ring.pad_clear_fallback")

	# --- B / Esc / pad B close and restore pause-menu focus -------------
	overlay.focus_filter_field()
	await get_tree().process_frame
	_check(menu.handle_key(KEY_TAB), "close_b.tab_copy")
	_check(menu.handle_key(KEY_TAB), "close_b.tab_export")
	_check(menu.handle_key(KEY_TAB), "close_b.tab_root")
	_check(overlay.focused_target() == "root", "close_b.root")
	_check(menu.handle_key(KEY_B), "close_b.key")
	_check(not menu.controls_open(), "close_b.closed")
	_check(menu.is_open(), "close_b.menu_open")
	_check(menu.focused_id() == "controls", "close_b.focus_return")
	_check(get_tree().paused, "close_b.still_paused")
	_check(not overlay.handle_key(KEY_DOWN), "close_b.closed_ignores_key")
	_check(not overlay.handle_joy_button(JOY_BUTTON_A), "close_b.closed_ignores_pad")

	_check(menu.handle_key(KEY_ENTER), "reopen_after_b.enter")
	_check(menu.controls_open(), "reopen_after_b.open")
	await get_tree().process_frame
	_check(overlay.action_count() == EXPECTED_TOTAL, "reopen_after_b.full_rows")
	_check(overlay.filter_text() == "", "reopen_after_b.filter_reset")
	_check(overlay.focused_target() == "filter", "reopen_after_b.focus_filter")

	overlay.set_filter_text("camera", true)
	_check(overlay.action_count() == 6, "esc.active_rows")
	_check(menu.handle_key(KEY_ESCAPE), "esc.close")
	_check(not menu.controls_open(), "esc.closed")
	_check(menu.is_open(), "esc.menu_open")
	_check(menu.focused_id() == "controls", "esc.focus_return")
	_check(get_tree().paused, "esc.still_paused")

	_check(menu.handle_joy_button(JOY_BUTTON_A), "reopen_pad.a")
	_check(menu.controls_open(), "reopen_pad.open")
	await get_tree().process_frame
	_check(overlay.filter_text() == "", "reopen_pad.filter_reset")
	_check(overlay.action_count() == EXPECTED_TOTAL, "reopen_pad.full_rows")
	overlay.set_filter_text("camera", true)
	_check(menu.handle_joy_button(JOY_BUTTON_B), "close_pad.b")
	_check(not menu.controls_open(), "close_pad.closed")
	_check(menu.is_open(), "close_pad.menu_open")
	_check(menu.focused_id() == "controls", "close_pad.focus_return")
	_check(get_tree().paused, "close_pad.still_paused")

	# --- EN/DE labels, counts, empty copy, announcements, a11y bounds ----
	var i18n = WorldI18n.new()
	_check(i18n.set_locale("en") == "en", "i18n.en")
	menu.configure(i18n)
	_check(menu.handle_key(KEY_ENTER), "i18n.reopen_en")
	_check(menu.controls_open(), "i18n.open_en")
	await get_tree().process_frame
	overlay.clear_filter(false)
	overlay.set_filter_text("camera", true)
	_check(overlay.action_count() == 6, "i18n.en_rows")
	var en_status: String = overlay.filter_status_text()
	var en_announce: String = overlay.last_announcement()
	var en_snapshot: Dictionary = overlay.accessibility_snapshot()
	_check(en_status == "Showing 6 of 93 actions", "i18n.en_status")
	_check(en_announce == "Showing 6 of 93 actions.", "i18n.en_announce")
	_check(_a11y_ok(en_snapshot, true, false), "i18n.en_a11y_bounds")
	overlay.set_filter_text("zzzz", true)
	var en_empty: String = overlay.empty_text()
	var en_empty_announce: String = overlay.last_announcement()
	_check(en_empty.contains("No actions match"), "i18n.en_empty")
	_check(en_empty_announce == "No actions match. Showing 0 of 93 actions.", "i18n.en_empty_announce")
	overlay.clear_filter(false)

	i18n.set_locale("de")
	menu.configure(i18n)
	overlay.clear_filter(false)
	_check(overlay.title_text() != str(en_snapshot.get("title", "")), "i18n.de_title")
	_check(overlay.filter_placeholder() != str(en_snapshot.get("filter_placeholder", "")), "i18n.de_placeholder")
	_check(
		str(overlay.accessibility_snapshot().get("filter_name", ""))
		!= str(en_snapshot.get("filter_name", "")),
		"i18n.de_filter_name"
	)
	_check(
		str(overlay.accessibility_snapshot().get("filter_desc", ""))
		!= str(en_snapshot.get("filter_desc", "")),
		"i18n.de_filter_desc"
	)
	_check(
		overlay.clear_button().text != str(en_snapshot.get("clear", "")),
		"i18n.de_clear"
	)
	_check(overlay.group_title("camera") != "Camera", "i18n.de_group_camera")
	_check(not overlay.filter_placeholder().contains("!base."), "i18n.de_placeholder_raw")
	_check(overlay.filter_placeholder() == "Aktion, Taste, Pad oder Gruppe", "i18n.de_placeholder_text")
	overlay.set_filter_text("  PAUSE / FORTSETZEN  ", true)
	_check(overlay.action_ids() == ["time_pause"], "i18n.de_label_ids")
	_check(overlay.visible_group_ids() == ["time"], "i18n.de_label_group")
	_check(overlay.filter_status_text() == "Zeige 1 von 93 Aktionen", "i18n.de_label_status")
	_check(overlay.last_announcement() == "Zeige 1 von 93 Aktionen.", "i18n.de_label_announce")
	_check(overlay.filter_status_text() != en_status, "i18n.de_status_differs")
	_check(overlay.last_announcement() != en_announce, "i18n.de_announce_differs")
	_replace_snapshot_check(overlay.accessibility_snapshot(), "i18n.de_label", true, false)
	overlay.set_filter_text("zzzz", true)
	_check(overlay.empty_visible(), "i18n.de_empty_visible")
	_check(overlay.empty_text().contains("Keine Aktionen passen"), "i18n.de_empty")
	_check(overlay.empty_text() != en_empty, "i18n.de_empty_differs")
	_check(overlay.empty_text().contains("Filter leeren"), "i18n.de_empty_clear_hint")
	_check(not overlay.empty_text().contains("!base."), "i18n.de_no_raw_key")
	_check(overlay.filter_status_text() == "Zeige 0 von 93 Aktionen", "i18n.de_empty_status")
	_check(
		overlay.last_announcement() == "Keine Aktionen passen. Zeige 0 von 93 Aktionen.",
		"i18n.de_empty_announce"
	)
	_replace_snapshot_check(overlay.accessibility_snapshot(), "i18n.de_empty", true, true)
	overlay.clear_filter(true)
	_check(overlay.action_count() == EXPECTED_TOTAL, "i18n.de_clear_rows")
	_check(overlay.filter_status_visible() == false, "i18n.de_clear_status_hidden")
	_check(overlay.last_announcement() == "Zeige alle 93 Aktionen.", "i18n.de_clear_announce")

	i18n.set_locale("en")
	menu.configure(i18n)
	_check(overlay.filter_placeholder() == str(en_snapshot.get("filter_placeholder", "")), "i18n.en_restored")

	# --- read-only guarantee --------------------------------------------
	_check(_input_signature() == input_sig, "readonly.input_signature")
	_check(_settings_signature(SETTINGS_PATH) == settings_sig, "readonly.settings_signature")
	_check(_settings_file_text(SETTINGS_PATH) == settings_file, "readonly.settings_file")
	_check(get_tree().paused, "readonly.paused")
	_check(menu.is_open(), "readonly.menu_open")
	_check(overlay.action_count() == EXPECTED_TOTAL, "readonly.full_list")

	if menu.controls_open():
		menu.close_controls()
	if menu.is_open():
		menu.resume()
	_check(not get_tree().paused, "end.unpaused")
	i18n.set_locale("en")
	MenuSettings.apply_reduced_motion(false)
	_remove_test_settings()

	var status := "ok" if _failures.is_empty() else "error"
	print(
		"CONTROLS_FILTER status=%s checks=%d label=1 id=1 key=1 group=1 empty=1 clear=1 focus=1 pad=1 i18n=1"
		% [status, _checks]
	)
	if not _failures.is_empty():
		printerr("CONTROLS_FILTER problems: " + ",".join(_failures))
	get_tree().quit(0 if _failures.is_empty() else 1)


func _replace_snapshot_check(snapshot: Dictionary, tag: String, expect_status: bool, expect_empty: bool) -> void:
	_check(_a11y_ok(snapshot, expect_status, expect_empty), tag + "_a11y_bounds")


func _a11y_ok(snapshot: Dictionary, expect_status: bool, expect_empty: bool) -> bool:
	var string_fields := [
		"title", "panel", "hint", "filter_label", "filter_placeholder",
		"filter_name", "filter_desc", "clear", "clear_desc", "live", "live_desc",
	]
	for field in string_fields:
		var text := str(snapshot.get(field, "")).strip_edges()
		if text.is_empty() or text.length() > 160 or text.contains("!base."):
			return false
	if expect_status:
		var status_text := str(snapshot.get("filter_status", "")).strip_edges()
		if status_text.is_empty() or status_text.length() > 160 \
				or status_text.contains("!base."):
			return false
	if expect_empty:
		var empty_text := str(snapshot.get("empty", "")).strip_edges()
		if empty_text.is_empty() or empty_text.length() > 160 \
				or empty_text.contains("!base."):
			return false
	for group in snapshot.get("groups", []):
		var entry: Dictionary = group
		if str(entry.get("name", "")).is_empty() \
				or str(entry.get("description", "")).is_empty() \
				or str(entry.get("description", "")).length() > 160:
			return false
	for row in snapshot.get("rows", []):
		var entry: Dictionary = row
		if str(entry.get("name", "")).is_empty() \
				or str(entry.get("description", "")).is_empty() \
				or str(entry.get("description", "")).length() > 160:
			return false
	return true


func _is_ordered_subset(ids: Array, full_order: Array) -> bool:
	var cursor := 0
	for id in ids:
		var found := full_order.find(id, cursor)
		if found < 0:
			return false
		cursor = found + 1
	return true


func _input_signature() -> String:
	var parts := PackedStringArray()
	var snapshot: Dictionary = InputBindings.snapshot()
	parts.append("scheme=" + str(snapshot.get("scheme", "")))
	for action in InputBindings.ACTIONS:
		parts.append("move:%s=%d" % [str(action), InputBindings.key_for(str(action))])
	for action in InputBindings.ACTION_SET:
		parts.append("act:%s=%d" % [str(action), InputBindings.key_for_action(str(action))])
	for action in InputBindings.PAD_ACTION_SET:
		parts.append("pad:%s=%d" % [str(action), InputBindings.pad_action_button(str(action))])
	var actions: Array = []
	for action in InputMap.get_actions():
		actions.append(str(action))
	actions.sort()
	for action in actions:
		var events := PackedStringArray()
		for event in InputMap.action_get_events(str(action)):
			if event is InputEventKey:
				var key_event := event as InputEventKey
				events.append("k:%d:%d" % [int(key_event.physical_keycode), int(key_event.keycode)])
			elif event is InputEventJoypadButton:
				events.append("j:%d" % int((event as InputEventJoypadButton).button_index))
		events.sort()
		parts.append("map:%s=%s" % [str(action), ",".join(events)])
	return "|".join(parts)


func _settings_signature(path: String) -> String:
	var state: Dictionary = MenuSettings.load_from(path)
	var keys: Array = []
	for key in state.keys():
		keys.append(str(key))
	keys.sort()
	var parts := PackedStringArray()
	for key in keys:
		var value = state[key]
		if value is Dictionary:
			var subkeys: Array = []
			for subkey in (value as Dictionary).keys():
				subkeys.append(str(subkey))
			subkeys.sort()
			var pairs := PackedStringArray()
			for subkey in subkeys:
				pairs.append("%s=%s" % [str(subkey), str((value as Dictionary)[subkey])])
			parts.append("%s={%s}" % [str(key), ",".join(pairs)])
		else:
			parts.append("%s=%s" % [str(key), str(value)])
	return "|".join(parts)


func _settings_file_text(path: String) -> String:
	var absolute := ProjectSettings.globalize_path(path)
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(absolute)


func _remove_test_settings() -> void:
	var absolute := ProjectSettings.globalize_path(SETTINGS_PATH)
	if FileAccess.file_exists(SETTINGS_PATH):
		DirAccess.remove_absolute(absolute)


func _move_to(menu, id: String) -> void:
	for _step in range(16):
		if menu.focused_id() == id:
			return
		menu.handle_key(KEY_DOWN)


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(label)
