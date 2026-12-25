extends Node

## Deterministic headless audit of text-input/hotkey isolation across the
## world-scene search fields and modal text inputs (docs/100 B-312, docs/101,
## docs/102).
##
## Boots the real `world_placement.tscn`, focuses each audited LineEdit, and
## injects real `InputEventKey` events through the viewport input pipeline:
##   - world-shortcut letters (M L B F R U T H G V plus W A S D Q E), Shift+
##     letter, and unicode-only/IME text type into the field without toggling
##     world tools, overlays, placement rotation, camera, or focus;
##   - Ctrl+A/C/X/V/Z and world modifier chords (Ctrl+R/B/F/H/E/T/1, F1/F12)
##     stay in/around the input and never open modals or mutate stores;
##   - Left/Right/Home/End/Backspace/Delete move the caret and edit the field;
##   - Enter applies the panel's search/confirm convention without leaking;
##   - Escape closes/clears per panel convention without opening pause or
##     falling through to a world action;
##   - Tab moves focus to a visible control and back without world changes;
##   - polled Mayor camera movement (WASD/QE) stops while text is focused and
##     resumes when no text field owns focus;
##   - ordinary unfocused hotkeys (F1, Ctrl+F, Escape) still work.
##
## Prints exactly:
##   INPUT_ISOLATION status=ok checks=<n> fields=<n> letters=1 chords=1 caret=1 enter=1 escape=1 tab=1 camera=1 unfocused=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const SHORTCUT_LETTERS := "mlbfruthgvwasdqe"

var _checks := 0
var _fields := 0
var _failures: PackedStringArray = []
var _world
var _flags := {
	"letters": true,
	"chords": true,
	"caret": true,
	"enter": true,
	"escape": true,
	"tab": true,
	"camera": true,
	"unfocused": true,
	"readonly": true,
}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String, flag: String = "") -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
		if _flags.has(flag):
			_flags[flag] = false
	return condition


func _finish() -> void:
	var ok := _failures.is_empty()
	var digest := JSON.stringify(_core_checksums()).sha256_text().substr(0, 8)
	if ok:
		print("INPUT_ISOLATION status=ok checks=%d fields=%d letters=1 chords=1 caret=1 enter=1 escape=1 tab=1 camera=1 unfocused=1 readonly=1 checksum=%s" % [_checks, _fields, digest])
	else:
		print("INPUT_ISOLATION status=error checks=%d fields=%d checksum=%s failures=%s" % [
			_checks, _fields, digest, ",".join(_failures)
		])
	get_tree().quit(0 if ok else 1)


func _key_event(code: int, unicode: int = 0, ctrl: bool = false,
		shift: bool = false, pressed: bool = true) -> InputEventKey:
	var event := InputEventKey.new()
	if code != 0:
		event.keycode = code
		event.physical_keycode = code
	event.pressed = pressed
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	if unicode != 0:
		event.unicode = unicode
	return event


func _push(event: InputEventKey) -> void:
	get_viewport().push_input(event)
	await get_tree().process_frame


func _press_key(code: int, unicode: int = 0, ctrl: bool = false,
		shift: bool = false) -> void:
	await _push(_key_event(code, unicode, ctrl, shift, true))
	await _push(_key_event(code, unicode, ctrl, shift, false))


func _type_char(ch: String) -> void:
	if ch.length() != 1:
		return
	var code: int = KEY_A + (ch.to_upper().unicode_at(0) - 65)
	await _press_key(code, ch.unicode_at(0))


func _push_unicode_only(ch: String) -> void:
	var press := _key_event(0, ch.unicode_at(0), false, false, true)
	await _push(press)
	await _push(_key_event(0, 0, false, false, false))


func _set_text(field: LineEdit, text: String) -> void:
	field.text = text
	field.text_changed.emit(text)
	field.caret_column = text.length()
	await get_tree().process_frame


func _clear_field(field: LineEdit) -> void:
	await _set_text(field, "")


func _core_checksums() -> Dictionary:
	return {
		"world": str(_world.core.world_placement_checksum()),
		"construction": str(_world.core.construction_checksum()),
		"population": str(_world.core.population_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"services": str(_world.core.services_checksum()),
		"utilities": str(_world.core.utilities_checksum()),
		"roads": str(_world.core.road_checksum()),
		"signature": str(_world.core.world_state_signature()),
	}


func _world_snapshot() -> Dictionary:
	var cam: Camera3D = _world.mayor_camera
	var move_armed: bool = _world.building_move != null and _world.building_move.is_armed()
	var terraform_armed: bool = _world.terraform_tool != null \
		and _world.terraform_tool.is_armed()
	var pedestrian_armed: bool = _world.pedestrian_tool != null \
		and _world.pedestrian_tool.is_armed()
	return {
		"core": _core_checksums(),
		"dashboard": _world.dashboard_visible,
		"selected_id": _world.selected_id,
		"selected_settlement": _world.selected_settlement_id,
		"district_focus_selection": _world.district_focus_selection,
		"photo": _world.photo_mode.is_active(),
		"time_paused": _world.time_paused,
		"tree_paused": get_tree().paused,
		"mode": str(_world.mode),
		"rotation": float(_world.rotation_deg),
		"target_x": float(_world.target_x),
		"target_z": float(_world.target_z),
		"starter_index": int(_world.starter_index),
		"camera": cam.capture_view(),
		"road_mode": bool(_world.road_mode),
		"zone_mode": bool(_world.zone_mode),
		"bulldoze_mode": bool(_world.bulldoze_mode),
		"lot_mode": bool(_world.lot_mode),
		"stamp_mode": bool(_world.stamp_mode),
		"bus_mode": bool(_world.bus_mode),
		"zone_overlay": bool(_world.zone_overlay_visible),
		"service_coverage": bool(_world.service_coverage_visible),
		"materialization": bool(_world.materialization_visible),
		"heatmap": bool(_world.heatmap_visible),
		"land_value_overlay": bool(_world.land_value_overlay_visible),
		"minimap_open": _world.minimap != null and _world.minimap.is_open(),
		"move_armed": move_armed,
		"terraform_armed": terraform_armed,
		"pedestrian_armed": pedestrian_armed,
		"research_open": _world.research_panel.is_open(),
		"catalog_open": _world.build_catalog.is_open(),
		"locate_open": _world.locate_panel.is_open(),
		"data_table_open": _world.data_table.is_open(),
		"events_open": _world.events_panel.is_open(),
		"land_value_open": _world.land_value_panel.is_open(),
		"pause_open": _world.pause_menu.is_open(),
		"controls_open": _world.pause_menu.controls_open(),
		"notifications_open": _world.pause_menu.notifications_open(),
		"save_as_open": _world.pause_menu.save_as_open(),
		"loans_confirm": _world.loans_panel.confirm_open(),
		"loans_borrow": _world.loans_panel.borrow_open(),
		"loan_repay_calls": int(_world._loan_repay_calls),
		"loan_borrow_calls": int(_world._loan_borrow_calls),
	}


func _focus_field(field: LineEdit, label: String) -> bool:
	field.grab_focus()
	await get_tree().process_frame
	return _check(field.has_focus(), label + ".focus")


func _close_modals() -> void:
	if _world == null:
		return
	if _world.pause_menu != null and _world.pause_menu.is_open():
		_world.pause_menu.resume()
	if _world.locate_panel.is_open():
		_world.locate_panel.close()
	if _world.build_catalog.is_open():
		_world.build_catalog.close()
	if _world.research_panel.is_open():
		_world.research_panel.close()
	if _world.data_table.is_open():
		_world.data_table.close()
	if _world.events_panel.is_open():
		_world.events_panel.close()
	if _world.land_value_panel.is_open():
		_world.land_value_panel.close()
	if _world.district_policy_panel != null and _world.district_policy_panel.is_open():
		_world.district_policy_panel.close()
	if _world.achievements_panel != null and _world.achievements_panel.is_open():
		_world.achievements_panel.close()
	if _world.photo_mode.is_active():
		_world._toggle_photo_mode()
	if _world.dashboard_visible:
		_world._toggle_dashboard()
	await get_tree().process_frame
	await get_tree().process_frame


func _common_field_checks(field: LineEdit, label: String) -> void:
	_fields += 1
	_clear_field(field)
	await _focus_field(field, label)
	# Letters that collide with every world shortcut.
	var before_letters := _world_snapshot()
	for index in SHORTCUT_LETTERS.length():
		await _type_char(SHORTCUT_LETTERS.substr(index, 1))
	_check(
		field.text == SHORTCUT_LETTERS,
		label + ".letters_typed",
		"letters"
	)
	_check(field.has_focus(), label + ".letters_keep_focus", "letters")
	_check(
		_world_snapshot() == before_letters,
		label + ".letters_no_world_mutation",
		"letters"
	)
	# Shift+letter (shifted world shortcuts) also stays in the field.
	await _clear_field(field)
	await _press_key(KEY_M, "M".unicode_at(0), false, true)
	_check(field.text == "M", label + ".shift_letter_typed", "letters")
	_check(
		_world_snapshot() == before_letters,
		label + ".shift_letter_no_world_mutation",
		"letters"
	)
	await _clear_field(field)
	# IME/unicode-only key event (no physical keycode) types without hotkeys.
	await _push_unicode_only("ä")
	_check(field.text == "ä", label + ".unicode_sample_typed", "letters")
	await _push_unicode_only("m")
	_check(field.text == "äm", label + ".unicode_shortcut_letter_typed", "letters")
	_check(
		_world_snapshot() == before_letters,
		label + ".unicode_no_world_mutation",
		"letters"
	)

	# Ctrl editing shortcuts and world modifier chords.
	await _clear_field(field)
	await _set_text(field, "abcd")
	var before_chords := _world_snapshot()
	await _press_key(KEY_A, 0, true)
	_check(
		field.has_selection()
			and field.get_selection_from_column() == 0
			and field.get_selection_to_column() == 4,
		label + ".ctrl_a_selects_all",
		"chords"
	)
	_check(
		_world_snapshot() == before_chords and field.has_focus(),
		label + ".ctrl_a_no_world_mutation",
		"chords"
	)
	await _press_key(KEY_C, 0, true)
	_check(field.has_selection(), label + ".ctrl_c_keeps_selection", "chords")
	_check(field.text == "abcd", label + ".ctrl_c_keeps_text", "chords")
	_check(
		_world_snapshot() == before_chords and field.has_focus(),
		label + ".ctrl_c_no_world_mutation",
		"chords"
	)
	await _press_key(KEY_X, 0, true)
	_check(field.text == "", label + ".ctrl_x_cuts_selection", "chords")
	_check(
		_world_snapshot() == before_chords and field.has_focus(),
		label + ".ctrl_x_no_world_mutation",
		"chords"
	)
	await _press_key(KEY_Z, 0, true)
	_check(field.text == "abcd", label + ".ctrl_z_undoes_cut", "chords")
	_check(
		_world_snapshot() == before_chords and field.has_focus(),
		label + ".ctrl_z_no_world_mutation",
		"chords"
	)
	if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		await _press_key(KEY_V, 0, true)
		_check(
			_world_snapshot() == before_chords and field.has_focus()
				and field.text == "abcd",
			label + ".ctrl_v_no_world_mutation",
			"chords"
		)
	else:
		# Headless has no clipboard; a unicode-only paste-shaped event must
		# still insert without triggering a world chord.
		await _clear_field(field)
		await _push_unicode_only("p")
		_check(
			_world_snapshot() == before_chords and field.has_focus()
				and field.text == "p",
			label + ".paste_event_no_world_mutation",
			"chords"
		)
		await _set_text(field, "abcd")
	for code in [KEY_R, KEY_B, KEY_F, KEY_H, KEY_E, KEY_T, KEY_1]:
		await _press_key(code, 0, true)
		if not _check(
			_world_snapshot() == before_chords and field.has_focus(),
			label + ".ctrl_%s_no_world_mutation" % OS.get_keycode_string(code),
			"chords"
		):
			await _focus_field(field, label)
	for code in [KEY_F1, KEY_F12]:
		await _press_key(code)
		if not _check(
			_world_snapshot() == before_chords and field.has_focus(),
			label + ".%s_no_world_mutation" % OS.get_keycode_string(code),
			"chords"
		):
			await _focus_field(field, label)

	# Caret navigation and deletion keys stay in the field.
	await _clear_field(field)
	await _set_text(field, "abcd")
	field.caret_column = 4
	await get_tree().process_frame
	var before_caret := _world_snapshot()
	await _press_key(KEY_LEFT)
	_check(field.caret_column == 3, label + ".caret_left", "caret")
	await _press_key(KEY_HOME)
	_check(field.caret_column == 0, label + ".caret_home", "caret")
	await _press_key(KEY_RIGHT)
	_check(field.caret_column == 1, label + ".caret_right", "caret")
	await _press_key(KEY_END)
	_check(field.caret_column == 4, label + ".caret_end", "caret")
	await _press_key(KEY_BACKSPACE)
	_check(
		field.text == "abc" and field.caret_column == 3,
		label + ".backspace_edits",
		"caret"
	)
	await _press_key(KEY_HOME)
	await _press_key(KEY_DELETE)
	_check(
		field.text == "bc" and field.caret_column == 0,
		label + ".delete_edits",
		"caret"
	)
	_check(field.has_focus(), label + ".caret_keep_focus", "caret")
	_check(
		_world_snapshot() == before_caret,
		label + ".caret_no_world_mutation",
		"caret"
	)

	# Tab moves focus to a visible control without world changes.
	await _clear_field(field)
	await _focus_field(field, label)
	var before_tab := _world_snapshot()
	await _press_key(KEY_TAB)
	var owner := get_viewport().gui_get_focus_owner()
	_check(
		owner != null and owner != field and owner.is_visible_in_tree(),
		label + ".tab_moves_focus",
		"tab"
	)
	_check(
		_world_snapshot() == before_tab,
		label + ".tab_no_world_mutation",
		"tab"
	)
	await _focus_field(field, label)
	await _clear_field(field)


func _run() -> void:
	MenuSettings.apply_reduced_motion(true)
	_world = WorldScene.instantiate()
	add_child(_world)
	_world.set_process(false)
	_world.set_physics_process(false)
	_world.mayor_camera.set_process(false)
	await get_tree().process_frame
	await get_tree().process_frame
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table({})
	_world.reset_notification_history()
	_world.core.construction_add_materials(10000)
	await get_tree().process_frame
	if not _check(_place_locate_fixture(), "setup.place_locate_fixture"):
		_finish()
		return
	await get_tree().process_frame

	await _audit_production_search()
	await _audit_data_table_filter()
	await _audit_build_catalog_search()
	await _audit_research_search()
	await _audit_locate_search()
	await _audit_loans_borrow_amount()
	await _close_modals()

	var baseline_after_borrow := _core_checksums()
	await _audit_pause_text_fields()
	await _audit_camera_polling()
	await _audit_unfocused_hotkeys()
	_check(
		_core_checksums() == baseline_after_borrow,
		"readonly.final_checksums",
		"readonly"
	)
	await _close_modals()
	_finish()


func _audit_production_search() -> void:
	var panel = _world.production_panel
	_world._toggle_dashboard()
	await get_tree().process_frame
	panel.refresh(_production_payload())
	await get_tree().process_frame
	_check(panel.focus_search(), "production.focus_search")
	await get_tree().process_frame
	var field: LineEdit = panel.search_edit()
	await _common_field_checks(field, "production")
	# Enter moves focus to the first visible site row.
	await _focus_field(field, "production.enter_pre")
	await _clear_field(field)
	var before: Dictionary = _core_checksums()
	await _press_key(KEY_ENTER)
	_check(
		panel.has_row_focus() and panel.focused_index() == 0
			and not field.has_focus(),
		"production.enter_focus_row",
		"enter"
	)
	_check(_core_checksums() == before, "production.enter_readonly", "readonly")
	await _focus_field(field, "production.escape_pre")
	await _clear_field(field)
	before = _core_checksums()
	await _press_key(KEY_ESCAPE)
	_check(not _world.dashboard_visible, "production.escape_closes_dashboard", "escape")
	_check(not get_tree().paused, "production.escape_no_pause", "escape")
	_check(_core_checksums() == before, "production.escape_readonly", "readonly")


func _audit_data_table_filter() -> void:
	var panel = _world.data_table
	_check(panel.open(_city_state(), "city"), "data_table.open")
	await get_tree().process_frame
	var field: LineEdit = panel.filter_node()
	await _focus_field(field, "data_table.open_focus")
	await _common_field_checks(field, "data_table")
	await _focus_field(field, "data_table.enter_pre")
	await _clear_field(field)
	var before: Dictionary = _core_checksums()
	await _press_key(KEY_ENTER)
	_check(
		not panel.filter_has_focus() and panel.focused_row() == 0
			and panel.focused_column() == 0 and panel.is_open(),
		"data_table.enter_focus_cell",
		"enter"
	)
	_check(_core_checksums() == before, "data_table.enter_readonly", "readonly")
	await _focus_field(field, "data_table.escape_pre")
	before = _core_checksums()
	await _press_key(KEY_ESCAPE)
	_check(not panel.is_open(), "data_table.escape_closes", "escape")
	_check(not get_tree().paused, "data_table.escape_no_pause", "escape")
	_check(_core_checksums() == before, "data_table.escape_readonly", "readonly")


func _audit_build_catalog_search() -> void:
	var panel = _world.build_catalog
	_check(_world._toggle_build_catalog(), "build_catalog.open")
	await get_tree().process_frame
	_check(panel._focus_search(false), "build_catalog.focus_search")
	await get_tree().process_frame
	var field: LineEdit = panel.search_node()
	await _common_field_checks(field, "build_catalog")
	await _focus_field(field, "build_catalog.enter_pre")
	await _clear_field(field)
	var before: Dictionary = _core_checksums()
	await _press_key(KEY_ENTER)
	_check(
		panel.focused_kind() == "row" and not field.has_focus()
			and panel.is_open(),
		"build_catalog.enter_focus_row",
		"enter"
	)
	_check(_core_checksums() == before, "build_catalog.enter_readonly", "readonly")
	await _focus_field(field, "build_catalog.escape_pre")
	before = _core_checksums()
	await _press_key(KEY_ESCAPE)
	_check(not panel.is_open(), "build_catalog.escape_closes", "escape")
	_check(not get_tree().paused, "build_catalog.escape_no_pause", "escape")
	_check(_core_checksums() == before, "build_catalog.escape_readonly", "readonly")


func _audit_research_search() -> void:
	var panel = _world.research_panel
	_check(_world._open_research_panel(), "research.open")
	await get_tree().process_frame
	_check(panel._focus_search(false), "research.focus_search")
	await get_tree().process_frame
	var field: LineEdit = panel.search_node()
	await _common_field_checks(field, "research")
	await _focus_field(field, "research.enter_pre")
	await _clear_field(field)
	var before: Dictionary = _core_checksums()
	await _press_key(KEY_ENTER)
	_check(
		panel.focused_kind() == "row" and not field.has_focus()
			and panel.is_open(),
		"research.enter_focus_row",
		"enter"
	)
	_check(_core_checksums() == before, "research.enter_readonly", "readonly")
	await _focus_field(field, "research.escape_pre")
	before = _core_checksums()
	await _press_key(KEY_ESCAPE)
	_check(not panel.is_open(), "research.escape_closes", "escape")
	_check(not get_tree().paused, "research.escape_no_pause", "escape")
	_check(_core_checksums() == before, "research.escape_readonly", "readonly")


func _audit_locate_search() -> void:
	var panel = _world.locate_panel
	_check(panel.open(_locate_state()), "locate.open")
	await get_tree().process_frame
	_check(panel._focus_search(false), "locate.focus_search")
	await get_tree().process_frame
	var field: LineEdit = panel.search_node()
	await _common_field_checks(field, "locate")
	await _focus_field(field, "locate.enter_pre")
	await _clear_field(field)
	var before: Dictionary = _core_checksums()
	await _press_key(KEY_ENTER)
	var jump: Dictionary = _world.last_locate_jump()
	_check(
		not panel.is_open() and bool(jump.get("ok", false)),
		"locate.enter_jumps",
		"enter"
	)
	_check(not get_tree().paused, "locate.enter_no_pause", "enter")
	_check(_core_checksums() == before, "locate.enter_readonly", "readonly")
	_check(panel.open(_locate_state()), "locate.reopen_for_escape")
	await get_tree().process_frame
	_check(panel._focus_search(false), "locate.focus_search_again")
	await get_tree().process_frame
	before = _core_checksums()
	await _press_key(KEY_ESCAPE)
	_check(not panel.is_open(), "locate.escape_closes", "escape")
	_check(not get_tree().paused, "locate.escape_no_pause", "escape")
	_check(_core_checksums() == before, "locate.escape_readonly", "readonly")


func _audit_loans_borrow_amount() -> void:
	var panel = _world.loans_panel
	_world._toggle_dashboard()
	await get_tree().process_frame
	_world._update_dashboard()
	await get_tree().process_frame
	_check(panel.press_borrow(), "loans.borrow_open")
	await get_tree().process_frame
	_check(panel.focus_borrow_amount(), "loans.focus_borrow_amount")
	await get_tree().process_frame
	var field: LineEdit = panel.borrow_input_node()
	await _common_field_checks(field, "loans_borrow")
	await _focus_field(field, "loans_borrow.enter_pre")
	await _clear_field(field)
	var before: Dictionary = _core_checksums()
	var calls_before: int = _world._loan_borrow_calls
	await _press_key(KEY_ENTER)
	_check(
		panel.borrow_open() and _world._loan_borrow_calls == calls_before,
		"loans_borrow.enter_stays_open",
		"enter"
	)
	_check(_core_checksums() == before, "loans_borrow.enter_readonly", "readonly")
	await _focus_field(field, "loans_borrow.escape_pre")
	before = _core_checksums()
	await _press_key(KEY_ESCAPE)
	_check(not panel.borrow_open(), "loans_borrow.escape_cancels", "escape")
	_check(_world.dashboard_visible, "loans_borrow.escape_keeps_dashboard", "escape")
	_check(_core_checksums() == before, "loans_borrow.escape_readonly", "readonly")
	_world._toggle_dashboard()
	await get_tree().process_frame


func _audit_pause_text_fields() -> void:
	if _world.dashboard_visible:
		_world._toggle_dashboard()
		await get_tree().process_frame
	_world._game_seconds = 70.0
	_world._show_campaign_toast("Input audit toast", 3.0, "info", "construction")
	_check(_world._open_pause_menu(), "pause.open")
	await get_tree().process_frame
	var menu = _world.pause_menu

	# Notifications live search.
	_check(menu.open_notifications(), "notifications.open")
	await get_tree().process_frame
	var notif_field: LineEdit = menu.notification_search_node()
	await _focus_field(notif_field, "notifications")
	await _common_field_checks(notif_field, "notifications")
	await _focus_field(notif_field, "notifications.enter_pre")
	await _clear_field(notif_field)
	var before: Dictionary = _core_checksums()
	await _press_key(KEY_ENTER)
	_check(
		menu.notifications_open() and notif_field.has_focus()
			and menu.notification_focus_id() == "notifications_search",
		"notifications.enter_kept",
		"enter"
	)
	_check(_core_checksums() == before, "notifications.enter_readonly", "readonly")
	await _focus_field(notif_field, "notifications.escape_pre")
	before = _core_checksums()
	await _press_key(KEY_ESCAPE)
	_check(
		not menu.notifications_open() and menu.is_open()
			and get_tree().paused,
		"notifications.escape_closes_panel",
		"escape"
	)
	_check(_core_checksums() == before, "notifications.escape_readonly", "readonly")

	# Controls reference filter.
	_check(menu.open_controls(), "controls.open")
	await get_tree().process_frame
	var overlay = menu.controls_overlay()
	var controls_field: LineEdit = overlay.filter_node()
	await _focus_field(controls_field, "controls")
	await _common_field_checks(controls_field, "controls")
	await _focus_field(controls_field, "controls.enter_pre")
	await _clear_field(controls_field)
	before = _core_checksums()
	await _press_key(KEY_ENTER)
	_check(
		menu.controls_open() and controls_field.has_focus(),
		"controls.enter_kept",
		"enter"
	)
	_check(_core_checksums() == before, "controls.enter_readonly", "readonly")
	await _focus_field(controls_field, "controls.escape_pre")
	before = _core_checksums()
	await _press_key(KEY_ESCAPE)
	_check(
		not menu.controls_open() and menu.is_open() and get_tree().paused,
		"controls.escape_closes_panel",
		"escape"
	)
	_check(_core_checksums() == before, "controls.escape_readonly", "readonly")

	# Save As name field.
	_check(menu.open_save_as(), "save_as.open")
	await get_tree().process_frame
	var save_field: LineEdit = menu._save_as_name
	await _focus_field(save_field, "save_as")
	await _common_field_checks(save_field, "save_as")
	await _focus_field(save_field, "save_as.enter_pre")
	await _clear_field(save_field)
	before = _core_checksums()
	var calls_before: int = menu._save_as_calls
	await _press_key(KEY_ENTER)
	_check(
		menu.save_as_open() and menu._save_as_calls == calls_before
			and menu._save_as_focus_id() == "save",
		"save_as.enter_moves_to_save",
		"enter"
	)
	_check(_core_checksums() == before, "save_as.enter_readonly", "readonly")
	await _focus_field(save_field, "save_as.escape_pre")
	before = _core_checksums()
	await _press_key(KEY_ESCAPE)
	_check(
		not menu.save_as_open() and menu.is_open() and get_tree().paused,
		"save_as.escape_closes_panel",
		"escape"
	)
	_check(_core_checksums() == before, "save_as.escape_readonly", "readonly")
	menu.resume()
	await get_tree().process_frame
	_check(not menu.is_open() and not get_tree().paused, "pause.resumed")


func _audit_camera_polling() -> void:
	var panel = _world.production_panel
	if not _world.dashboard_visible:
		_world._toggle_dashboard()
		await get_tree().process_frame
	panel.refresh(_production_payload())
	await get_tree().process_frame
	_check(panel.focus_search(), "camera.focus_search")
	var field: LineEdit = panel.search_edit()
	await _focus_field(field, "camera")
	var cam = _world.mayor_camera
	var view_before: Dictionary = cam.capture_view()
	for item in [["W", KEY_W], ["A", KEY_A], ["S", KEY_S], ["D", KEY_D], ["Q", KEY_Q], ["E", KEY_E]]:
		var press := _key_event(int(item[1]), 0, false, false, true)
		Input.parse_input_event(press)
		await get_tree().process_frame
		cam._process(0.5)
		await get_tree().process_frame
		_check(
			cam.capture_view() == view_before,
			"camera.%s_blocked_by_text_focus" % str(item[0]),
			"camera"
		)
		var release := _key_event(int(item[1]), 0, false, false, false)
		Input.parse_input_event(release)
		await get_tree().process_frame
	# Blur the field and confirm normal polled movement still works.
	field.release_focus()
	_world._toggle_dashboard()
	await get_tree().process_frame
	_world._build_pad.grab_focus()
	await get_tree().process_frame
	var before_move: Dictionary = cam.capture_view()
	var w_press := _key_event(KEY_W, 0, false, false, true)
	Input.parse_input_event(w_press)
	await get_tree().process_frame
	cam._process(0.5)
	await get_tree().process_frame
	var moved: Dictionary = cam.capture_view()
	_check(
		moved != before_move and moved.get("target", Vector3.ZERO) != before_move.get("target", Vector3.ZERO),
		"camera.unfocused_w_moves",
		"camera"
	)
	Input.parse_input_event(_key_event(KEY_W, 0, false, false, false))
	await get_tree().process_frame


func _audit_unfocused_hotkeys() -> void:
	await _close_modals()
	_world._build_pad.grab_focus()
	await get_tree().process_frame
	# F1 toggles the dashboard when no text field is focused.
	var dash_before: bool = _world.dashboard_visible
	await _press_key(KEY_F1)
	_check(_world.dashboard_visible != dash_before, "unfocused.f1_toggles_dashboard", "unfocused")
	if _world.dashboard_visible:
		await _press_key(KEY_F1)
		_check(not _world.dashboard_visible, "unfocused.f1_closes_dashboard", "unfocused")
	# Ctrl+F opens and Escape closes the locate modal.
	_world._build_pad.grab_focus()
	await get_tree().process_frame
	await _press_key(KEY_F, 0, true)
	_check(_world.locate_panel.is_open(), "unfocused.ctrl_f_opens_locate", "unfocused")
	await _press_key(KEY_ESCAPE)
	_check(not _world.locate_panel.is_open(), "unfocused.escape_closes_locate", "unfocused")
	# Ctrl+B opens the catalog; Escape closes it.
	_world._build_pad.grab_focus()
	await get_tree().process_frame
	await _press_key(KEY_B, 0, true)
	_check(_world.build_catalog.is_open(), "unfocused.ctrl_b_opens_catalog", "unfocused")
	await _press_key(KEY_ESCAPE)
	_check(not _world.build_catalog.is_open(), "unfocused.escape_closes_catalog", "unfocused")


func _production_payload() -> Dictionary:
	return {
		"ok": true, "seed": SEED, "open": true, "empty": false,
		"site_count": 1, "shown_sites": 1, "overflow_sites": 0,
		"working_sites": 1, "stalled_sites": 0,
		"total_workers": 4, "total_slots": 6,
		"stockpile": [],
		"sites": [{
			"placement_id": 1, "name": "Valley Farm",
			"blueprint_id": "test:farm", "kind": "farm",
			"workers": 4, "slots": 6, "condition": 0.9,
			"status": "working", "reason": null,
			"output_per_worker_day": {}, "output_per_day": {},
			"produced_per_day": 0.0, "lifetime_produced": 0.0,
			"stock": null, "stock_tracked": false,
			"recipe_id": "base:grain_bread", "input_per_day": {},
			"storage_capacity": 0.0, "storage_kind": "granary",
		}],
		"supplies": {}, "waste": {"open": false},
	}


func _city_state() -> Dictionary:
	return {
		"city": {
			"ok": true,
			"population": 14,
			"housing_capacity": 20,
			"employed": 5,
			"jobs": 10,
			"unemployed": 1,
		},
	}


func _place_locate_fixture() -> bool:
	var blueprint: Dictionary = _world.core.starter_blueprint(SEED, "base:cottage")
	if not bool(blueprint.get("ok", false)):
		return false
	var path := str(blueprint.get("path", ""))
	if path.is_empty():
		return false
	var spot := Vector2(160.0, 180.0)
	var found := Vector2(NAN, NAN)
	for ring in range(0, 17):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(spot.x + float(dx) * 4.0, spot.y + float(dz) * 4.0)
				var probe: Dictionary = _world.core.world_validate_placement(
					SEED, path, candidate.x, candidate.y, 0.0
				)
				if bool(probe.get("ok", false)):
					found = candidate
					break
			if not is_nan(found.x):
				break
		if not is_nan(found.x):
			break
	if is_nan(found.x):
		return false
	var placed: Dictionary = _world.core.world_place_blueprint(
		SEED, path, found.x, found.y, 0.0
	)
	return bool(placed.get("ok", false))


func _locate_state() -> Dictionary:
	return _world._locate_building_state()
