extends Node

## Headless contract for the in-editor controls help live filter
## (docs/98 §11, docs/99).
##
## Boots the real `editor.tscn` under an isolated XDG_DATA_HOME and drives the
## real `editor_help.gd` overlay through its public/input paths:
##   - localized filter LineEdit and Clear action at the top of the overlay,
##     enabled on open with an empty filter and filter-field focus;
##   - live trimmed case-insensitive substring matching over localized action
##     labels, literal key tokens, and localized group titles, preserving row
##     and group order while hiding empty groups;
##   - localized result count, explicit no-match empty state distinct from
##     empty data, Clear via button/Enter/Space/pad A, and announcement copy;
##   - Esc/B clear a non-empty filter first and close on the next press,
##     preserving Esc-closes when the filter is empty;
##   - Tab/Shift+Tab and D-pad Left/Right move through filter/Clear/Show/Reset,
##     Enter/Space/A activate the focused control, and Up/Down/Page/Home/End
##     still scroll with clamps and reset on filter changes;
##   - typing/printable keys in the focused filter edit text without closing
##     the overlay or triggering editor hotkeys;
##   - Ctrl+F opens/focuses the filter and `/` focuses it from the list;
##   - EN/DE strings differ with parity and bounded pseudo-expanded a11y copy;
##   - RTL direction mirrors the overlay root and still filters/clears;
##   - the existing 19 rows stay intact and volume/history/editor state is
##     never mutated by filtering, clearing, or footer actions.
##
## Prints:
##   EDITOR_HELP_FILTER status=ok checks=<n> filter=1 key=1 action=1 group=1 clear=1 nomatch=1 esc=1 pad=1 a11y=1 i18n=1 readonly=1

const EditorScene = preload("res://editor.tscn")
const EditorI18n = preload("res://editor_i18n.gd")
const A11Y_MAX := 160
const PSEUDO_MAX := 120
const FILTER_MAX := 64
const FILTER_KEYS := [
	"base.editor.controls.filter.label",
	"base.editor.controls.filter.placeholder",
	"base.editor.controls.filter.a11y_name",
	"base.editor.controls.filter.a11y_desc",
	"base.editor.controls.filter.clear",
	"base.editor.controls.filter.clear_desc",
	"base.editor.controls.filter.showing",
	"base.editor.controls.filter.empty",
	"base.editor.controls.filter.announce",
	"base.editor.controls.filter.announce_empty",
	"base.editor.controls.filter.announce_all",
	"base.editor.controls.filter.a11y_live",
]

var _checks := 0
var _failures: PackedStringArray = PackedStringArray()
var _editor
var _help


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _frames(count: int = 1) -> void:
	for _index in count:
		await get_tree().process_frame


func _run() -> void:
	_editor = EditorScene.instantiate()
	add_child(_editor)
	await _frames(2)
	if _editor._onboarding != null and _editor._onboarding.is_open():
		_editor._onboarding.close()
		await _frames(1)
	if _editor._objectives != null and _editor._objectives.is_open():
		_editor._objectives.close()
		await _frames(1)
	_editor._i18n.set_override_table({})
	_editor._i18n.set_direction_override("")
	_editor._i18n.set_locale("en")
	_editor._apply_locale(false)
	_help = _editor._help
	if not _check(_help != null, "setup.help"):
		_report()
		return
	_help.close()
	var state_before := _state_snapshot()
	var i18n := EditorI18n.new()
	_check(i18n.missing_keys("en", "de").is_empty()
		and i18n.missing_keys("de", "en").is_empty(), "i18n.parity")
	for key in FILTER_KEYS:
		_check(i18n.has_key(str(key), "en") and i18n.has_key(str(key), "de"),
			"i18n.key_" + str(key))

	# --- open via Ctrl+F: reset filter, focus field, footer visible --------
	var open_event := InputEventKey.new()
	open_event.keycode = KEY_F
	open_event.physical_keycode = KEY_F
	open_event.ctrl_pressed = true
	open_event.pressed = true
	_editor._unhandled_input(open_event)
	_check(_help.is_open(), "open.ctrl_f")
	_check(_help.filter_has_focus(), "open.focus_filter")
	_check(_help.filter_text() == "" and not _help.is_filter_active(), "open.filter_empty")
	var field: LineEdit = _help.filter_node()
	_check(field != null and field.focus_mode == Control.FOCUS_ALL
		and field.max_length == FILTER_MAX and not _help.filter_placeholder().is_empty(),
		"open.filter_field")
	_check(_help.clear_button() != null and _help.clear_button().disabled,
		"open.clear_disabled")
	_check(_help.row_count() == 19 and _help.visible_row_count() == 19, "open.rows")
	_check(_help.visible_group_ids() == _help.group_ids()
		and _help.visible_group_ids() == ["move", "build", "selection", "system"],
		"open.groups")
	_check(not _help.filter_status_visible() and _help.filter_status_text() == "",
		"open.status_hidden")
	_check(not _help.empty_visible() and _help.empty_text() == "", "open.no_empty")
	_check(_help.action_count() == 2
		and _help._show_objectives.visible and _help._reset_objectives.visible
		and not _help.show_objectives_text().strip_edges().is_empty()
		and not _help.reset_objectives_text().strip_edges().is_empty(),
		"open.footer_actions")
	var en_snapshot: Dictionary = _help.accessibility_snapshot()
	_check(_a11y_bounded(en_snapshot, false, false), "open.a11y_bounds")
	_check(_help.key_tokens().size() == 19, "open.key_tokens")
	var full_rows: Array = (en_snapshot.get("rows", []) as Array).duplicate(true)

	# --- live match by localized action label --------------------------------
	_help.focus_filter_field()
	await _frames(1)
	field.text = "  WALK FORWARD  "
	field.text_changed.emit(field.text)
	_check(_help.filter_text() == "  WALK FORWARD  ", "action.raw_text")
	_check(_help.is_filter_active(), "action.active")
	_check(_help.visible_row_count() == 1, "action.count")
	_check(_help.visible_group_ids() == ["move"] and not _help.group_visible("build"),
		"action.groups_hidden")
	_check(_help.filter_status_visible()
		and _help.filter_status_text() == "Showing 1 of 19 shortcuts", "action.status")
	_check(not _help.clear_button().disabled, "action.clear_enabled")
	_check(_help.key_tokens() == ["WASD"], "action.key_tokens")
	_check(_help.last_announcement_kind() == "filter"
		and _help.last_announcement() == "Showing 1 of 19 shortcuts.", "action.announce")
	_check(_help.filter_has_focus(), "action.focus_kept")
	var filtered_snapshot: Dictionary = _help.accessibility_snapshot()
	_check(bool(filtered_snapshot.get("filter_active", false))
		and int(filtered_snapshot.get("filter_visible_count", -1)) == 1
		and int(filtered_snapshot.get("filter_total_count", -1)) == 19
		and (filtered_snapshot.get("rows", []) as Array).size() == 1,
		"action.snapshot")
	_check(_a11y_bounded(filtered_snapshot, true, false), "action.a11y_bounds")

	# --- matching by literal key token ---------------------------------------
	_help.set_filter_text("  SHIFT+Y  ", true)
	_check(_help.visible_row_count() == 1, "key.count")
	_check(_help.key_tokens() == ["Y / Shift+Y"], "key.tokens")
	_check(_help.visible_group_ids() == ["build"], "key.group")
	_check(_help.filter_status_text() == "Showing 1 of 19 shortcuts", "key.status")
	_help.set_filter_text("wasd", true)
	_check(_help.visible_row_count() == 1 and _help.key_tokens() == ["WASD"], "key.wasd")

	# --- matching by group title, preserving original row/group order --------
	_help.set_filter_text("SELECTION", true)
	_check(_help.visible_row_count() == 3, "group.count")
	_check(_help.visible_group_ids() == ["selection"], "group.visible")
	_check(_help.key_tokens() == ["R", "[ / ]", "H"], "group.order")
	_check(_help.filter_status_text() == "Showing 3 of 19 shortcuts", "group.status")
	_check(_help.last_announcement() == "Showing 3 of 19 shortcuts.", "group.announce")
	_help.set_filter_text("door", true)
	var door_snapshot: Dictionary = _help.accessibility_snapshot()
	var door_rows: Array = door_snapshot.get("rows", [])
	_check(_help.visible_row_count() == 4
		and _help.key_tokens() == ["1-5", "X", "E", "Y / Shift+Y"], "order.door")
	_check(_is_ordered_subset(door_rows, full_rows), "order.subset")
	_check(door_snapshot.get("filter_status", "") == "Showing 4 of 19 shortcuts",
		"order.status")

	# --- Clear via Tab + Enter, Space, and pad A -----------------------------
	_help.focus_filter_field()
	await _frames(1)
	_check(_help.handle_key(KEY_TAB) and _help.focused_target() == "clear",
		"clear.tab_to_clear")
	_check(_help.clear_has_focus(), "clear.focus_clear")
	_check(_help.handle_key(KEY_ENTER), "clear.enter")
	_check(_help.filter_text() == "" and _help.visible_row_count() == 19
		and _help.visible_group_ids() == _help.group_ids()
		and not _help.filter_status_visible() and not _help.empty_visible()
		and _help.clear_button().disabled and _help.filter_has_focus(),
		"clear.restored_state")
	_check(_help.last_announcement_kind() == "filter"
		and _help.last_announcement() == "Showing all 19 shortcuts.", "clear.announce")
	_help.set_filter_text("wasd", true)
	_help.focus_filter_field()
	await _frames(1)
	_check(_help.handle_key(KEY_TAB) and _help.clear_has_focus(), "clear.space_focus")
	_check(_help.handle_key(KEY_SPACE), "clear.space")
	_check(_help.filter_text() == "" and _help.visible_row_count() == 19, "clear.space_done")
	_help.set_filter_text("wasd", true)
	_help.focus_filter_field()
	await _frames(1)
	_check(_help.handle_joy_button(JOY_BUTTON_DPAD_RIGHT) and _help.clear_has_focus(),
		"pad.clear_focus")
	_check(_help.handle_joy_button(JOY_BUTTON_A), "pad.clear_activate")
	_check(_help.filter_text() == "" and _help.visible_row_count() == 19
		and _help.filter_has_focus(), "pad.clear_done")

	# --- no-match state remains distinct and announcements stay bounded ------
	_help.set_filter_text("zzzz-no-match", true)
	_check(_help.visible_row_count() == 0 and _help.visible_group_ids().is_empty(),
		"nomatch.empty_list")
	_check(_help.is_filter_active() and _help.is_no_match(), "nomatch.flags")
	_check(_help.filter_status_visible()
		and _help.filter_status_text() == "Showing 0 of 19 shortcuts", "nomatch.status")
	var no_match_text: String = _help.empty_text()
	_check(_help.empty_visible()
		and no_match_text == "No shortcuts match. Clear the filter to show all.",
		"nomatch.empty_text")
	_check(_help.last_announcement()
		== "No shortcuts match. Showing 0 of 19 shortcuts.", "nomatch.announce")
	var no_match_snapshot: Dictionary = _help.accessibility_snapshot()
	_check(bool(no_match_snapshot.get("no_match", false))
		and bool(no_match_snapshot.get("empty_visible", false))
		and int(no_match_snapshot.get("filter_visible_count", -1)) == 0
		and (no_match_snapshot.get("rows", []) as Array).is_empty(),
		"nomatch.snapshot")
	_check(_a11y_bounded(no_match_snapshot, true, true), "nomatch.a11y_bounds")
	_check(_help.action_count() == 2
		and _help._show_objectives.visible and _help._reset_objectives.visible,
		"nomatch.footer_visible")

	# --- Esc/B two-step clears first, then closes ---------------------------
	_help.clear_filter(false)
	_help.set_filter_text("build", true)
	_help.focus_filter_field()
	await _frames(1)
	_check(_help.handle_key(KEY_ESCAPE), "esc.first_consumed")
	_check(_help.is_open() and _help.filter_text() == ""
		and _help.visible_row_count() == 19 and _help.filter_has_focus(),
		"esc.first_clears")
	_check(_help.handle_key(KEY_ESCAPE) and not _help.is_open(), "esc.second_closes")
	_check(_help.handle_key(KEY_ESCAPE) == false, "esc.closed_inert")
	_editor._open_help()
	_check(_help.is_open() and _help.filter_has_focus() and _help.filter_text() == "",
		"reopen.resets_filter")
	_help.set_filter_text("build", true)
	_check(_help.handle_joy_button(JOY_BUTTON_B) and _help.is_open()
		and _help.filter_text() == "" and _help.visible_row_count() == 19,
		"pad.b_clears")
	_check(_help.handle_joy_button(JOY_BUTTON_B) and not _help.is_open(),
		"pad.b_closes")

	# --- focus ring, keyboard/pad activation, scrolling ---------------------
	_editor._open_help()
	await _frames(1)
	_check(_help.filter_has_focus(), "ring.start_filter")
	_check(_help.handle_key(KEY_TAB) and _help.focused_target() == "show",
		"ring.tab_show")
	_check(_help.handle_key(KEY_TAB) and _help.focused_target() == "reset",
		"ring.tab_reset")
	_check(_help.handle_key(KEY_TAB) and _help.focused_target() == "root",
		"ring.tab_root")
	_check(_help.handle_key(KEY_TAB) and _help.focused_target() == "filter",
		"ring.tab_filter")
	_check(_help.handle_key(KEY_TAB, true) and _help.focused_target() == "root",
		"ring.shift_root")
	_check(_help.handle_key(KEY_TAB, true) and _help.focused_target() == "reset",
		"ring.shift_reset")
	_check(_help.handle_key(KEY_TAB, true) and _help.focused_target() == "show",
		"ring.shift_show")
	_check(_help.handle_key(KEY_TAB, true) and _help.focused_target() == "filter",
		"ring.shift_filter")
	_help.set_filter_text("wasd", true)
	_help.focus_filter_field()
	await _frames(1)
	_check(_help.handle_key(KEY_TAB) and _help.focused_target() == "clear",
		"ring.active_tab_clear")
	_check(_help.handle_key(KEY_TAB) and _help.focused_target() == "show",
		"ring.active_tab_show")
	_check(_help.handle_key(KEY_TAB) and _help.focused_target() == "reset",
		"ring.active_tab_reset")
	_check(_help.handle_key(KEY_TAB) and _help.focused_target() == "root",
		"ring.active_tab_root")
	_check(_help.handle_key(KEY_TAB) and _help.focused_target() == "filter",
		"ring.active_tab_wrap")
	_check(_help.handle_key(KEY_TAB, true) and _help.focused_target() == "root",
		"ring.active_shift_root")
	_check(_help.handle_key(KEY_TAB, true) and _help.focused_target() == "reset",
		"ring.active_shift_reset")
	_check(_help.handle_key(KEY_TAB, true) and _help.focused_target() == "show",
		"ring.active_shift_show")
	_check(_help.handle_key(KEY_TAB, true) and _help.focused_target() == "clear",
		"ring.active_shift_clear")
	_check(_help.handle_key(KEY_TAB, true) and _help.focused_target() == "filter",
		"ring.active_shift_filter")
	# `/` focuses the filter from the list; D-pad cycles the same ring.
	_help.clear_filter(false)
	_help._show_objectives.grab_focus()
	await _frames(1)
	_check(_help.handle_key(KEY_SLASH) and _help.filter_has_focus(), "focus.slash")
	_check(_help.handle_action("ui_right") and _help.focused_target() == "show",
		"pad.ring_show")
	_check(_help.handle_joy_button(JOY_BUTTON_DPAD_LEFT) and _help.focused_target() == "filter",
		"pad.ring_filter")
	_check(_help.handle_joy_button(JOY_BUTTON_DPAD_RIGHT) and _help.focused_target() == "show",
		"pad.ring_right_show")
	_check(_help.handle_joy_button(JOY_BUTTON_DPAD_RIGHT) and _help.focused_target() == "reset",
		"pad.ring_reset")
	_check(_help.handle_joy_button(JOY_BUTTON_DPAD_RIGHT) and _help.focused_target() == "root",
		"pad.ring_root")
	_check(_help.handle_joy_button(JOY_BUTTON_A) and _help.filter_has_focus(),
		"pad.ring_a_filter")
	_check(_help.handle_key(KEY_F, false, true) and _help.filter_has_focus(),
		"focus.ctrl_f")

	# Scroll with the list/root owning focus; filter changes reset/clamp.
	_help._root.grab_focus()
	await _frames(2)
	var limit: int = _help.scroll_limit()
	_check(limit > 0, "scroll.limit")
	_check(_help.scroll_offset() == 0, "scroll.start")
	_check(_help.handle_key(KEY_DOWN) and _help.scroll_offset() > 0, "scroll.down")
	_check(_help.handle_key(KEY_UP) and _help.scroll_offset() == 0, "scroll.up_clamp")
	_check(_help.handle_key(KEY_PAGEDOWN) and _help.scroll_offset() > 0, "scroll.page_down")
	_check(_help.handle_key(KEY_END) and _help.scroll_offset() == limit, "scroll.end")
	_check(_help.handle_key(KEY_PAGEDOWN) and _help.scroll_offset() == limit,
		"scroll.page_clamp")
	_check(_help.handle_key(KEY_PAGEUP) and _help.scroll_offset() < limit, "scroll.page_up")
	_check(_help.handle_key(KEY_HOME) and _help.scroll_offset() == 0, "scroll.home")
	_check(_help.handle_joy_button(JOY_BUTTON_DPAD_DOWN) and _help.scroll_offset() > 0,
		"scroll.pad_down")
	_check(_help.handle_action("ui_page_down"), "scroll.action_page_down")
	_help.set_filter_text("wasd", true)
	_check(_help.scroll_offset() == 0, "scroll.filter_reset")
	_help.set_filter_text("", false)
	_help._root.grab_focus()
	await _frames(2)
	limit = _help.scroll_limit()
	_check(limit > 0 and _help.scroll_offset() == 0, "scroll.restore_limit")
	_check(_help.handle_key(KEY_END) and _help.scroll_offset() == limit, "scroll.end_again")
	_help.set_filter_text("selection", true)
	_check(_help.scroll_offset() == 0 and _help.scroll_offset() <= _help.scroll_limit(),
		"scroll.clamp_after_filter")
	_help.clear_filter(false)

	# --- filter-focused navigation keys stay with the LineEdit (UI-01) -----
	_help._root.grab_focus()
	await _frames(2)
	_check(_help.handle_key(KEY_PAGEDOWN) and _help.scroll_offset() > 0,
		"filterkeys.scroll_seed")
	var held_scroll: int = _help.scroll_offset()
	_help.focus_filter_field()
	await _frames(1)
	for key in [KEY_HOME, KEY_END, KEY_UP, KEY_DOWN, KEY_PAGEUP, KEY_PAGEDOWN]:
		_check(not _help.handle_key(key), "filterkeys.handle_%d" % key)
	_check(_help.scroll_offset() == held_scroll, "filterkeys.handle_scroll_unchanged")
	_check(_help.filter_has_focus(), "filterkeys.focus_kept")
	_help.set_filter_text("wasd", true)
	_help.focus_filter_field()
	await _frames(1)
	field.caret_column = 2
	var caret_scroll: int = _help.scroll_offset()
	var home_event := InputEventKey.new()
	home_event.keycode = KEY_HOME
	home_event.physical_keycode = KEY_HOME
	home_event.pressed = true
	get_viewport().push_input(home_event)
	await _frames(1)
	_check(field.caret_column == 0, "filterkeys.home_caret")
	_check(_help.scroll_offset() == caret_scroll, "filterkeys.home_scroll")
	_check(_help.filter_text() == "wasd", "filterkeys.home_filter_unchanged")
	var end_event := InputEventKey.new()
	end_event.keycode = KEY_END
	end_event.physical_keycode = KEY_END
	end_event.pressed = true
	get_viewport().push_input(end_event)
	await _frames(1)
	_check(field.caret_column == 4, "filterkeys.end_caret")
	_check(_help.scroll_offset() == caret_scroll, "filterkeys.end_scroll")
	_check(_help.filter_text() == "wasd", "filterkeys.end_filter_unchanged")
	_help.clear_filter(false)

	# --- typed keys edit the filter, never close or trigger editor hotkeys --
	_help.focus_filter_field()
	await _frames(1)
	var typed := ""
	for spec in [
		[KEY_G, "g", false, false],
		[KEY_R, "r", false, false],
		[KEY_H, "h", false, false],
		[KEY_X, "x", false, false],
		[KEY_L, "l", false, false],
		[KEY_E, "e", false, false],
		[KEY_Y, "y", false, false],
		[KEY_M, "m", false, false],
		[KEY_V, "v", false, false],
		[KEY_2, "2", false, false],
	]:
		await _type_key(int(spec[0]), str(spec[1]), bool(spec[2]), bool(spec[3]))
		typed += str(spec[1])
		_check(_help.is_open(), "typed.open_%s" % str(spec[1]))
		_check(_help.filter_has_focus(), "typed.focus_%s" % str(spec[1]))
	_check(_help.filter_text() == typed, "typed.filter_text")
	_check(_state_matches(state_before), "typed.no_hotkey_state")
	# `?` and `/` are printable while the filter owns focus.
	await _type_key(KEY_SLASH, "?", true, false)
	typed += "?"
	_check(_help.is_open(), "typed.question_keeps_open")
	_check(_help.filter_text() == typed, "typed.question_text")
	await _type_key(KEY_SLASH, "/", false, false)
	typed += "/"
	_check(_help.is_open(), "typed.slash_keeps_open")
	_check(_help.filter_text() == typed, "typed.slash_text")
	# Direct unhandled hotkey path is also inert while help is open.
	var hotkey := InputEventKey.new()
	hotkey.keycode = KEY_G
	hotkey.physical_keycode = KEY_G
	hotkey.pressed = true
	_editor._unhandled_input(hotkey)
	_check(_help.is_open() and _state_matches(state_before), "typed.unhandled_blocked")
	_check(_help.filter_has_focus(), "typed.focus_after_typing")
	_help.clear_filter(false)

	# --- footer actions remain functional from the filtered/no-match list ---
	_help.set_filter_text("zzzz-no-match", true)
	_help.focus_filter_field()
	await _frames(1)
	_check(_help.handle_key(KEY_TAB) and _help.clear_has_focus(), "footer.tab_clear")
	_check(_help.handle_key(KEY_TAB) and _help.show_has_focus(), "footer.tab_show")
	_check(_help.handle_key(KEY_ENTER), "footer.activate_show")
	_check(not _help.is_open() and _editor._objectives.is_open()
		and _state_matches(state_before), "footer.show_objectives")
	if _editor._objectives.is_open():
		_editor._objectives.close()
		await _frames(1)
	_editor._open_help()
	await _frames(1)
	_check(_help.filter_text() == "" and _help.filter_has_focus(), "footer.reopen_reset")
	_check(_help.handle_key(KEY_TAB) and _help.focused_target() == "show",
		"footer.reset_tab_show")
	_check(_help.handle_key(KEY_TAB) and _help.reset_has_focus(),
		"footer.reset_tab_reset")
	_check(_help.handle_key(KEY_SPACE), "footer.activate_reset")
	_check(not _help.is_open() and _editor._objectives.is_open()
		and _state_matches(state_before), "footer.reset_objectives")
	if _editor._objectives.is_open():
		_editor._objectives.close()
		await _frames(1)

	# --- EN/DE copy and localized matching ----------------------------------
	_editor._open_help()
	_editor._i18n.set_locale("en")
	_editor._apply_locale(false)
	await _frames(1)
	var en_live: Dictionary = _help.accessibility_snapshot()
	_editor._i18n.set_locale("de")
	_editor._apply_locale(false)
	await _frames(1)
	var de_live: Dictionary = _help.accessibility_snapshot()
	_check(str(de_live.get("locale", "")) == "de", "i18n.de_locale")
	_check(str(de_live.get("title", {}).get("name", ""))
		!= str(en_live.get("title", {}).get("name", "")), "i18n.de_title")
	_check(_help.filter_placeholder() != str(en_live.get("filter_placeholder", "")),
		"i18n.de_placeholder")
	_check(str(de_live.get("filter_name", "")) != str(en_live.get("filter_name", "")),
		"i18n.de_filter_name")
	_check(str(de_live.get("filter_desc", "")) != str(en_live.get("filter_desc", "")),
		"i18n.de_filter_desc")
	_check(_help.clear_button().text != str(en_live.get("clear", "")), "i18n.de_clear")
	_check(_help.group_text("move") != "Move", "i18n.de_group")
	_help.set_filter_text("  VORWÄRTS  ", true)
	_check(_help.visible_row_count() == 1 and _help.key_tokens() == ["WASD"]
		and _help.visible_group_ids() == ["move"], "i18n.de_action_match")
	_check(_help.filter_status_text() == "Zeige 1 von 19 Kurzbefehlen", "i18n.de_status")
	_check(_help.last_announcement() == "Zeige 1 von 19 Kurzbefehlen.",
		"i18n.de_announce")
	_check(_help.filter_status_text() != "Showing 1 of 19 shortcuts",
		"i18n.de_status_differs")
	_help.set_filter_text("wasd", true)
	_check(_help.visible_row_count() == 1 and _help.visible_group_ids() == ["move"],
		"i18n.de_key_match")
	_help.set_filter_text("auswahl", true)
	_check(_help.visible_row_count() == 3 and _help.key_tokens() == ["R", "[ / ]", "H"]
		and _help.visible_group_ids() == ["selection"], "i18n.de_group_match")
	_help.set_filter_text("zzzz", true)
	_check(_help.empty_visible()
		and _help.empty_text().contains("Keine Kurzbefehle passen")
		and not _help.empty_text().contains("!base."), "i18n.de_empty")
	_check(_help.filter_status_text() == "Zeige 0 von 19 Kurzbefehlen",
		"i18n.de_empty_status")
	var de_snapshot: Dictionary = _help.accessibility_snapshot()
	_check(_a11y_bounded(de_snapshot, true, true), "i18n.de_a11y_bounds")

	# Pseudo-expanded copy for the filter/overlay keys stays bounded.
	_editor._i18n.set_override_table({})
	_editor._i18n.set_locale("en")
	_editor._apply_locale(false)
	var en_rows: Dictionary = EditorI18n.TABLES.get("en", {})
	var pseudo_table := {}
	for key in en_rows.keys():
		var key_text := str(key)
		if key_text.begins_with("base.editor.controls") \
				or key_text.begins_with("base.editor.objectives"):
			pseudo_table[key_text] = _pseudo_text(str(en_rows[key]))
	for key in FILTER_KEYS:
		_check(_pseudo_text(str(en_rows.get(str(key), ""))).length() <= PSEUDO_MAX,
			"i18n.pseudo_key_" + str(key))
	_editor._i18n.set_override_table(pseudo_table)
	_editor._apply_locale(false)
	_help.clear_filter(false)
	_help.set_filter_text("zzzz", true)
	await _frames(1)
	var pseudo_snapshot: Dictionary = _help.accessibility_snapshot()
	_check(_a11y_bounded(pseudo_snapshot, true, true), "i18n.pseudo_a11y_bounds")
	_check(_help._a11y.text.length() <= A11Y_MAX and not _help._a11y.text.contains("!base."),
		"i18n.pseudo_live")
	_editor._i18n.set_override_table({})
	_editor._i18n.set_locale("en")
	_editor._apply_locale(false)
	await _frames(1)

	# --- RTL mirroring still filters and clears -----------------------------
	_help.clear_filter(false)
	_editor._i18n.set_direction_override("rtl")
	_editor._apply_locale(false)
	_help.apply_direction("rtl")
	await _frames(1)
	_check(_help._root.layout_direction == Control.LAYOUT_DIRECTION_RTL, "rtl.root")
	_help.set_filter_text("WALK FORWARD", true)
	await _frames(1)
	_check(_help.visible_row_count() == 1 and _help.visible_group_ids() == ["move"],
		"rtl.filter")
	var panel_rect: Rect2 = _help._panel.get_global_rect()
	var edit_rect: Rect2 = field.get_global_rect()
	var clear_rect: Rect2 = _help.clear_button().get_global_rect()
	_check(edit_rect.size.x > 0.0 and edit_rect.position.x >= panel_rect.position.x - 0.5
		and edit_rect.end.x <= panel_rect.end.x + 0.5, "rtl.edit_bounded")
	_check(clear_rect.size.x > 0.0 and clear_rect.position.x >= panel_rect.position.x - 0.5
		and clear_rect.end.x <= panel_rect.end.x + 0.5, "rtl.clear_bounded")
	_help.focus_filter_field()
	await _frames(1)
	_check(_help.handle_key(KEY_TAB) and _help.clear_has_focus(), "rtl.tab_clear")
	_check(_help.handle_key(KEY_ENTER) and _help.filter_text() == ""
		and _help.visible_row_count() == 19 and _help.filter_has_focus(), "rtl.clear")
	_editor._i18n.set_direction_override("")
	_editor._i18n.set_locale("en")
	_editor._apply_locale(false)
	_help.apply_direction("ltr")
	await _frames(1)
	_check(_help._root.layout_direction == Control.LAYOUT_DIRECTION_LTR, "rtl.restored")
	_help.close()

	# --- read-only: no volume/history/editor mutation -----------------------
	_check(_state_matches(state_before), "readonly.state")
	_check(_editor._history.size() == 0 and _editor._redo.size() == 0,
		"readonly.history")
	_check(not _help.is_open(), "readonly.closed")
	_report()


func _type_key(code: int, text: String, shift: bool, ctrl: bool) -> void:
	var press := InputEventKey.new()
	press.keycode = code
	press.physical_keycode = code
	press.pressed = true
	press.echo = false
	press.shift_pressed = shift
	press.ctrl_pressed = ctrl
	if not text.is_empty():
		press.unicode = text.unicode_at(0)
	get_viewport().push_input(press)
	var release := InputEventKey.new()
	release.keycode = code
	release.physical_keycode = code
	release.pressed = false
	release.shift_pressed = shift
	release.ctrl_pressed = ctrl
	get_viewport().push_input(release)
	await get_tree().process_frame


func _state_snapshot() -> Dictionary:
	var stats: Dictionary = _editor._core.editor_volume_stats()
	return {
		"solid": int(stats.get("solid_voxels", -1)),
		"quads": int(stats.get("mesh_quads", stats.get("last_mesh_quads", -1))),
		"history": _editor._history.size(),
		"redo": _editor._redo.size(),
		"grid": _editor._grid_on,
		"room": _editor._room_overlay_on,
		"selection": _editor._selection_mode,
		"material": _editor._active_material,
		"brush": _editor._active_brush,
		"mirror_x": _editor._mirror_x,
		"mirror_z": _editor._mirror_z,
		"line": _editor._line_mode,
		"locale": _editor._i18n.locale(),
		"direction": _editor.ui_direction(),
		"status": _editor._status_label.text,
		"error": _editor._status_is_error,
	}


func _state_matches(before: Dictionary) -> bool:
	if before.is_empty():
		return false
	var now := _state_snapshot()
	if now.size() != before.size():
		return false
	for key in before:
		if now.get(key) != before[key]:
			return false
	return true


func _is_ordered_subset(rows: Array, full_rows: Array) -> bool:
	var cursor := 0
	for row in rows:
		var row_data: Dictionary = row
		var found := -1
		for index in range(cursor, full_rows.size()):
			var candidate: Dictionary = full_rows[index]
			if str(candidate.get("keys", "")) == str(row_data.get("keys", "")) \
					and str(candidate.get("name", "")) == str(row_data.get("name", "")):
				found = index
				break
		if found < 0:
			return false
		cursor = found + 1
	return true


func _a11y_bounded(snapshot: Dictionary, expect_status: bool, expect_empty: bool) -> bool:
	if snapshot.is_empty():
		return false
	var string_fields := [
		"filter_label", "filter_placeholder", "filter_name",
		"filter_desc", "clear", "clear_desc", "live", "live_desc",
	]
	for field in string_fields:
		var text := str(snapshot.get(field, "")).strip_edges()
		if text.is_empty() or text.length() > A11Y_MAX or text.contains("!base."):
			return false
	# title/hint are nested dictionaries in the original snapshot.
	for block_key in ["title", "hint"]:
		var block: Dictionary = snapshot.get(block_key, {}) as Dictionary
		for field in ["name", "description"]:
			var text := str(block.get(field, "")).strip_edges()
			if text.is_empty() or text.length() > A11Y_MAX or text.contains("!base."):
				return false
	if expect_status:
		var status_text := str(snapshot.get("filter_status", "")).strip_edges()
		if status_text.is_empty() or status_text.length() > A11Y_MAX \
				or status_text.contains("!base."):
			return false
	if expect_empty:
		var empty_text := str(snapshot.get("empty", "")).strip_edges()
		if empty_text.is_empty() or empty_text.length() > A11Y_MAX \
				or empty_text.contains("!base."):
			return false
	for entry in snapshot.get("groups", []):
		var group: Dictionary = entry
		if str(group.get("name", "")).strip_edges().is_empty() \
				or str(group.get("description", "")).strip_edges().is_empty() \
				or str(group.get("description", "")).length() > A11Y_MAX:
			return false
	for entry in snapshot.get("rows", []):
		var row: Dictionary = entry
		if str(row.get("name", "")).strip_edges().is_empty() \
				or str(row.get("description", "")).strip_edges().is_empty() \
				or str(row.get("description", "")).length() > A11Y_MAX:
			return false
	return true


func _pseudo_text(text: String) -> String:
	var accents := {
		"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
		"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
	}
	var body := ""
	var i := 0
	while i < text.length():
		var ch := text.substr(i, 1)
		if ch == "{":
			var end := text.find("}", i)
			if end >= 0:
				body += text.substr(i, end - i + 1)
				i = end + 1
				continue
		body += str(accents.get(ch, ch))
		i += 1
	var target := maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _report() -> void:
	if _failures.is_empty():
		print(
			"EDITOR_HELP_FILTER status=ok checks=%d filter=1 key=1 action=1 group=1 clear=1 nomatch=1 esc=1 pad=1 a11y=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
	else:
		printerr("EDITOR_HELP_FILTER problems: " + ",".join(_failures))
		print(
			"EDITOR_HELP_FILTER status=error checks=%d filter=0 key=0 action=0 group=0 clear=0 nomatch=0 esc=0 pad=0 a11y=0 i18n=0 readonly=0"
			% _checks
		)
		get_tree().quit(1)
