extends Node

## Deterministic headless audit of text-input/hotkey isolation across all
## player-facing LineEdit/TextEdit controls, including the world-scene search
## fields, modal inputs, and remaining standalone panels (docs/100 B-326,
## docs/101, docs/102).
##
## Boots the real `world_placement.tscn` and each remaining standalone panel
## surface, focuses each audited LineEdit/TextEdit, and injects real
## `InputEventKey` events through the viewport input pipeline:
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
##   INPUT_ISOLATION status=ok checks=<n> fields=<n> letters=1 chords=1 caret=1 enter=1 escape=1 tab=1 camera=1 unfocused=1 readonly=1 checksum=<8 hex>

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const SaveSlots = preload("res://save_slots.gd")
const InputBindings = preload("res://input_bindings.gd")
const ChatScene = preload("res://chat_panel.tscn")
const MainMenuScene = preload("res://main_menu.tscn")
const ModManagerScene = preload("res://mod_manager.tscn")
const PolicyEditorScene = preload("res://policy_editor.tscn")
const DistrictPanelScene = preload("res://district_panel.tscn")
const SettlementEditorScene = preload("res://settlement_editor.tscn")
const SettlementScreenScene = preload("res://settlement_screen.tscn")
const BlueprintBrowserScene = preload("res://blueprint_browser.tscn")
const EditorScene = preload("res://editor.tscn")
const PlaytestCaptureScene = preload("res://playtest_capture.tscn")
const VoxelEditorScene = preload("res://voxel_editor.tscn")

const SEED := 2026
const SHORTCUT_LETTERS := "mlbfruthgvwasdqe"

var _checks := 0
var _fields := 0
var _failures: PackedStringArray = []
var _world
var _extra_snapshot: Callable
var _surface_checksums: Dictionary = {}
var _settlement_fixture_id := -1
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
	var digest := JSON.stringify({
		"world": _core_checksums(),
		"surfaces": _surface_checksums,
	}).sha256_text().substr(0, 8)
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


func _snapshot() -> Dictionary:
	var extra := {}
	if _extra_snapshot.is_valid():
		extra = _extra_snapshot.call()
	return {
		"world": _world_snapshot(),
		"surface": extra,
	}


func _record_surface(name: String, snapshot: Dictionary) -> void:
	_surface_checksums[name] = JSON.stringify(snapshot).sha256_text().substr(0, 8)


func _focus_field(field: Control, label: String) -> bool:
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


func _common_field_checks(field: LineEdit, label: String,
		allow_virtual_tab: bool = false) -> void:
	_fields += 1
	_clear_field(field)
	await _focus_field(field, label)
	# Letters that collide with every world shortcut.
	var before_letters := _snapshot()
	for index in SHORTCUT_LETTERS.length():
		await _type_char(SHORTCUT_LETTERS.substr(index, 1))
	_check(
		field.text == SHORTCUT_LETTERS,
		label + ".letters_typed",
		"letters"
	)
	_check(field.has_focus(), label + ".letters_keep_focus", "letters")
	_check(
		_snapshot() == before_letters,
		label + ".letters_no_world_mutation",
		"letters"
	)
	# Shift+letter (shifted world shortcuts) also stays in the field.
	await _clear_field(field)
	await _press_key(KEY_M, "M".unicode_at(0), false, true)
	_check(field.text == "M", label + ".shift_letter_typed", "letters")
	_check(
		_snapshot() == before_letters,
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
		_snapshot() == before_letters,
		label + ".unicode_no_world_mutation",
		"letters"
	)

	# Ctrl editing shortcuts and world modifier chords.
	await _clear_field(field)
	await _set_text(field, "abcd")
	var before_chords := _snapshot()
	await _press_key(KEY_A, 0, true)
	_check(
		field.has_selection()
			and field.get_selection_from_column() == 0
			and field.get_selection_to_column() == 4,
		label + ".ctrl_a_selects_all",
		"chords"
	)
	_check(
		_snapshot() == before_chords and field.has_focus(),
		label + ".ctrl_a_no_world_mutation",
		"chords"
	)
	await _press_key(KEY_C, 0, true)
	_check(field.has_selection(), label + ".ctrl_c_keeps_selection", "chords")
	_check(field.text == "abcd", label + ".ctrl_c_keeps_text", "chords")
	_check(
		_snapshot() == before_chords and field.has_focus(),
		label + ".ctrl_c_no_world_mutation",
		"chords"
	)
	await _press_key(KEY_X, 0, true)
	_check(field.text == "", label + ".ctrl_x_cuts_selection", "chords")
	_check(
		_snapshot() == before_chords and field.has_focus(),
		label + ".ctrl_x_no_world_mutation",
		"chords"
	)
	await _press_key(KEY_Z, 0, true)
	_check(field.text == "abcd", label + ".ctrl_z_undoes_cut", "chords")
	_check(
		_snapshot() == before_chords and field.has_focus(),
		label + ".ctrl_z_no_world_mutation",
		"chords"
	)
	if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		await _press_key(KEY_V, 0, true)
		_check(
			_snapshot() == before_chords and field.has_focus()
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
			_snapshot() == before_chords and field.has_focus()
				and field.text == "p",
			label + ".paste_event_no_world_mutation",
			"chords"
		)
		await _set_text(field, "abcd")
	for code in [KEY_R, KEY_B, KEY_F, KEY_H, KEY_E, KEY_T, KEY_1]:
		await _press_key(code, 0, true)
		if not _check(
			_snapshot() == before_chords and field.has_focus(),
			label + ".ctrl_%s_no_world_mutation" % OS.get_keycode_string(code),
			"chords"
		):
			await _focus_field(field, label)
	for code in [KEY_F1, KEY_F12]:
		await _press_key(code)
		if not _check(
			_snapshot() == before_chords and field.has_focus(),
			label + ".%s_no_world_mutation" % OS.get_keycode_string(code),
			"chords"
		):
			await _focus_field(field, label)

	# Caret navigation and deletion keys stay in the field.
	await _clear_field(field)
	await _set_text(field, "abcd")
	field.caret_column = 4
	await get_tree().process_frame
	var before_caret := _snapshot()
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
		_snapshot() == before_caret,
		label + ".caret_no_world_mutation",
		"caret"
	)

	# Tab moves focus to a visible control without world changes.
	await _clear_field(field)
	await _focus_field(field, label)
	var before_tab := _snapshot()
	await _press_key(KEY_TAB)
	var owner := get_viewport().gui_get_focus_owner()
	var tab_ok := false
	if allow_virtual_tab:
		tab_ok = owner == null or (
			owner != null and owner != field and owner.is_visible_in_tree())
	else:
		tab_ok = owner != null and owner != field and owner.is_visible_in_tree()
	_check(tab_ok, label + ".tab_moves_focus", "tab")
	_check(
		_snapshot() == before_tab,
		label + ".tab_no_world_mutation",
		"tab"
	)
	await _focus_field(field, label)
	await _clear_field(field)


func _set_text_edit(field: TextEdit, text: String) -> void:
	field.text = text
	field.text_changed.emit()
	field.set_caret_line(0)
	field.set_caret_column(text.length())
	await get_tree().process_frame


func _clear_text_edit(field: TextEdit) -> void:
	await _set_text_edit(field, "")


func _common_text_edit_checks(field: TextEdit, label: String) -> void:
	_fields += 1
	await _clear_text_edit(field)
	await _focus_field(field, label)
	var before_letters := _snapshot()
	for index in SHORTCUT_LETTERS.length():
		await _type_char(SHORTCUT_LETTERS.substr(index, 1))
	_check(
		field.text == SHORTCUT_LETTERS,
		label + ".letters_typed",
		"letters"
	)
	_check(field.has_focus(), label + ".letters_keep_focus", "letters")
	_check(
		_snapshot() == before_letters,
		label + ".letters_no_world_mutation",
		"letters"
	)
	await _clear_text_edit(field)
	await _press_key(KEY_M, "M".unicode_at(0), false, true)
	_check(field.text == "M", label + ".shift_letter_typed", "letters")
	_check(
		_snapshot() == before_letters,
		label + ".shift_letter_no_world_mutation",
		"letters"
	)
	await _clear_text_edit(field)
	await _push_unicode_only("ä")
	_check(field.text == "ä", label + ".unicode_sample_typed", "letters")
	await _push_unicode_only("m")
	_check(field.text == "äm", label + ".unicode_shortcut_letter_typed", "letters")
	_check(
		_snapshot() == before_letters,
		label + ".unicode_no_world_mutation",
		"letters"
	)

	await _clear_text_edit(field)
	await _set_text_edit(field, "abcd")
	var before_chords := _snapshot()
	await _press_key(KEY_A, 0, true)
	_check(
		field.has_selection()
			and field.get_selection_from_line() == 0
			and field.get_selection_to_line() == 0
			and field.get_selection_from_column() == 0
			and field.get_selection_to_column() == 4,
		label + ".ctrl_a_selects_all",
		"chords"
	)
	_check(
		_snapshot() == before_chords and field.has_focus(),
		label + ".ctrl_a_no_world_mutation",
		"chords"
	)
	await _press_key(KEY_C, 0, true)
	_check(field.has_selection(), label + ".ctrl_c_keeps_selection", "chords")
	_check(field.text == "abcd", label + ".ctrl_c_keeps_text", "chords")
	_check(
		_snapshot() == before_chords and field.has_focus(),
		label + ".ctrl_c_no_world_mutation",
		"chords"
	)
	await _press_key(KEY_X, 0, true)
	_check(field.text == "", label + ".ctrl_x_cuts_selection", "chords")
	_check(
		_snapshot() == before_chords and field.has_focus(),
		label + ".ctrl_x_no_world_mutation",
		"chords"
	)
	await _press_key(KEY_Z, 0, true)
	_check(field.text == "abcd", label + ".ctrl_z_undoes_cut", "chords")
	_check(
		_snapshot() == before_chords and field.has_focus(),
		label + ".ctrl_z_no_world_mutation",
		"chords"
	)
	if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		await _press_key(KEY_V, 0, true)
		_check(
			_snapshot() == before_chords and field.has_focus()
				and field.text == "abcd",
			label + ".ctrl_v_no_world_mutation",
			"chords"
		)
	else:
		await _clear_text_edit(field)
		await _push_unicode_only("p")
		_check(
			_snapshot() == before_chords and field.has_focus()
				and field.text == "p",
			label + ".paste_event_no_world_mutation",
			"chords"
		)
		await _set_text_edit(field, "abcd")
	for code in [KEY_R, KEY_B, KEY_F, KEY_H, KEY_E, KEY_T, KEY_1]:
		await _press_key(code, 0, true)
		if not _check(
			_snapshot() == before_chords and field.has_focus(),
			label + ".ctrl_%s_no_world_mutation" % OS.get_keycode_string(code),
			"chords"
		):
			await _focus_field(field, label)
	for code in [KEY_F1, KEY_F12]:
		await _press_key(code)
		if not _check(
			_snapshot() == before_chords and field.has_focus(),
			label + ".%s_no_world_mutation" % OS.get_keycode_string(code),
			"chords"
		):
			await _focus_field(field, label)

	await _clear_text_edit(field)
	await _set_text_edit(field, "abcd")
	field.set_caret_column(4)
	await get_tree().process_frame
	var before_caret := _snapshot()
	await _press_key(KEY_LEFT)
	_check(field.get_caret_column() == 3, label + ".caret_left", "caret")
	await _press_key(KEY_HOME)
	_check(field.get_caret_column() == 0, label + ".caret_home", "caret")
	await _press_key(KEY_RIGHT)
	_check(field.get_caret_column() == 1, label + ".caret_right", "caret")
	await _press_key(KEY_END)
	_check(field.get_caret_column() == 4, label + ".caret_end", "caret")
	await _press_key(KEY_BACKSPACE)
	_check(
		field.text == "abc" and field.get_caret_column() == 3,
		label + ".backspace_edits",
		"caret"
	)
	await _press_key(KEY_HOME)
	await _press_key(KEY_DELETE)
	_check(
		field.text == "bc" and field.get_caret_column() == 0,
		label + ".delete_edits",
		"caret"
	)
	_check(field.has_focus(), label + ".caret_keep_focus", "caret")
	_check(
		_snapshot() == before_caret,
		label + ".caret_no_world_mutation",
		"caret"
	)

	await _clear_text_edit(field)
	await _focus_field(field, label)
	var before_tab := _snapshot()
	await _press_key(KEY_TAB)
	var owner := get_viewport().gui_get_focus_owner()
	_check(
		(owner != null and owner != field and owner.is_visible_in_tree())
			or field.text.begins_with("\t"),
		label + ".tab_contained",
		"tab"
	)
	_check(
		_snapshot() == before_tab,
		label + ".tab_no_world_mutation",
		"tab"
	)
	await _focus_field(field, label)
	await _clear_text_edit(field)


func _stable_slot_states(menu) -> Array:
	var stable: Array = []
	for state in menu._slot_states():
		stable.append({
			"slot": int(state.get("slot", 0)),
			"present": bool(state.get("present", false)),
			"readable": bool(state.get("readable", false)),
			"name": str(state.get("name", "")),
		})
	return stable


func _write_file_text(path: String, text: String) -> bool:
	var abs_path := ProjectSettings.globalize_path(path)
	var dir := abs_path.get_base_dir()
	DirAccess.make_dir_recursive_absolute(dir)
	var file := FileAccess.open(abs_path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()
	return true


func _set_world_input_enabled(enabled: bool) -> void:
	if _world == null:
		return
	_world.set_process_input(enabled)
	_world.set_process_unhandled_input(enabled)


func _add_surface(node: Node) -> void:
	add_child(node)
	await get_tree().process_frame
	await get_tree().process_frame


func _remove_surface(node: Node) -> void:
	var owner := get_viewport().gui_get_focus_owner()
	if owner != null:
		owner.release_focus()
	_extra_snapshot = Callable()
	if node != null and is_instance_valid(node):
		if node.get_parent() == self:
			remove_child(node)
		node.free()
	await get_tree().process_frame
	await get_tree().process_frame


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
	await _audit_loans_repay_amount()
	await _audit_settlement_rename_field()
	await _audit_bus_line_editor_fields()
	await _close_modals()

	var baseline_after_borrow := _core_checksums()
	await _audit_pause_text_fields()
	await _audit_camera_polling()
	await _audit_unfocused_hotkeys()
	# Standalone surfaces are separate scenes in the real game; isolate them
	# from the world scene's input handlers while still comparing the world's
	# read-only core checksums for accidental shared-state mutation.
	_set_world_input_enabled(false)
	await _audit_chat_draft()
	await _audit_main_menu_fields()
	await _audit_mod_manager_search()
	await _audit_policy_editor_fields()
	await _audit_district_panel_seed()
	await _audit_settlement_editor_name()
	await _audit_settlement_screen_rename()
	await _audit_blueprint_browser_fields()
	await _audit_playtest_capture_fields()
	await _audit_voxel_editor_placement()
	await _audit_editor_fields()
	_set_world_input_enabled(true)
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


func _audit_loans_repay_amount() -> void:
	var panel = _world.loans_panel
	if not _world.dashboard_visible:
		_world._toggle_dashboard()
		await get_tree().process_frame
	var borrowed: Dictionary = _world.core.economy_borrow(SEED, 5000.0)
	_check(bool(borrowed.get("ok", false)), "loans_repay.fixture_loan")
	_world._update_dashboard()
	await get_tree().process_frame
	await get_tree().process_frame
	_check(panel.press_repay_at(0), "loans_repay.open")
	await get_tree().process_frame
	_check(panel.focus_amount(), "loans_repay.focus_amount")
	await get_tree().process_frame
	var field: LineEdit = panel.amount_input_node()
	_extra_snapshot = func() -> Dictionary:
		return {
			"confirm": panel.confirm_open(),
			"borrow": panel.borrow_open(),
			"repay_calls": int(_world._loan_repay_calls),
			"borrow_calls": int(_world._loan_borrow_calls),
			"economy": str(_world.core.economy_checksum()),
		}
	await _common_field_checks(field, "loans_repay")
	await _focus_field(field, "loans_repay.enter_pre")
	await _clear_field(field)
	var before: Dictionary = _core_checksums()
	var calls_before: int = _world._loan_repay_calls
	await _press_key(KEY_ENTER)
	_check(
		panel.confirm_open() and _world._loan_repay_calls == calls_before,
		"loans_repay.enter_stays_open",
		"enter"
	)
	_check(_core_checksums() == before, "loans_repay.enter_readonly", "readonly")
	await _focus_field(field, "loans_repay.escape_pre")
	before = _core_checksums()
	await _press_key(KEY_ESCAPE)
	_check(not panel.confirm_open(), "loans_repay.escape_cancels", "escape")
	_check(_world.dashboard_visible, "loans_repay.escape_keeps_dashboard", "escape")
	_check(_core_checksums() == before, "loans_repay.escape_readonly", "readonly")
	_record_surface("loans_repay", _snapshot())
	_extra_snapshot = Callable()
	if _world.dashboard_visible:
		_world._toggle_dashboard()
		await get_tree().process_frame


func _audit_settlement_rename_field() -> void:
	var found: Dictionary = _world.core.settlement_found(
		SEED, "Input Audit", "player", 0, 0, 64
	)
	var record: Dictionary = found.get("settlement", {}) if found.get("settlement", {}) is Dictionary else {}
	var id := int(record.get("id", -1))
	var fixture_ok := bool(found.get("ok", false)) and id > 0
	_check(fixture_ok, "settlement_rename.fixture_found")
	_settlement_fixture_id = id
	var registered: Dictionary = _world.core.players_register("Input Mayor")
	var player: Dictionary = registered.get("player", {}) if registered.get("player", {}) is Dictionary else {}
	var player_id := int(player.get("id", -1))
	var claimed: Dictionary = _world.core.settlement_claim(id, player_id, 0) if fixture_ok and player_id > 0 else {}
	_check(bool(claimed.get("ok", false)), "settlement_rename.fixture_claimed")
	if not _world.dashboard_visible:
		_world._toggle_dashboard()
		await get_tree().process_frame
	_check(_world._select_settlement(id), "settlement_rename.select")
	_world._update_dashboard()
	await get_tree().process_frame
	_check(_world._open_settlement_rename(), "settlement_rename.open")
	await get_tree().process_frame
	var field: LineEdit = _world.settlement_rename_input
	_extra_snapshot = func() -> Dictionary:
		return {
			"settlement_checksum": str(_world.core.settlement_checksum()),
			"rename_visible": _world.settlement_rename_visible,
			"rename_target": _world.settlement_rename_target_id,
			"selected": _world.selected_settlement_id,
			"settlement_count": int(_world.core.settlement_count()),
		}
	_check(field.has_focus(), "settlement_rename.autofocus")
	await _common_field_checks(field, "settlement_rename")
	await _focus_field(field, "settlement_rename.enter_pre")
	await _clear_field(field)
	var before: Dictionary = _core_checksums()
	var settlement_before := str(_world.core.settlement_checksum())
	await _press_key(KEY_ENTER)
	_check(
		_world.settlement_rename_visible
			and str(_world.core.settlement_checksum()) == settlement_before,
		"settlement_rename.enter_empty_rejected",
		"enter"
	)
	_check(_core_checksums() == before, "settlement_rename.enter_readonly", "readonly")
	await _focus_field(field, "settlement_rename.escape_pre")
	before = _core_checksums()
	await _press_key(KEY_ESCAPE)
	_check(not _world.settlement_rename_visible, "settlement_rename.escape_cancels", "escape")
	_check(_world.dashboard_visible, "settlement_rename.escape_keeps_dashboard", "escape")
	_check(_core_checksums() == before, "settlement_rename.escape_readonly", "readonly")
	_record_surface("settlement_rename", _snapshot())
	_extra_snapshot = Callable()
	if _world.dashboard_visible:
		_world._toggle_dashboard()
		await get_tree().process_frame


func _audit_bus_line_editor_fields() -> void:
	var panel = _world.bus_line_editor
	_check(panel != null, "bus.setup_panel")
	if panel == null:
		return
	var road: Dictionary = _world._add_road(180, 125, 200, 125)
	_check(bool(road.get("ok", false)), "bus.fixture_road")
	var add_one: Dictionary = _world.core.transit_add_line(
		SEED, PackedFloat32Array([182.0, 125.0, 198.0, 125.0]), 40, 600, 2.0
	)
	var add_two: Dictionary = _world.core.transit_add_line(
		SEED, PackedFloat32Array([186.0, 125.0, 194.0, 125.0]), 40, 600, 2.0
	)
	_check(
		bool(add_one.get("ok", false)) and bool(add_two.get("ok", false)),
		"bus.fixture_lines"
	)
	_check(_world._open_bus_line_editor(), "bus.open")
	await get_tree().process_frame
	_check(panel.is_open(), "bus.is_open")
	_check(panel.select_line(1), "bus.select_line")
	await get_tree().process_frame
	_extra_snapshot = func() -> Dictionary:
		var lines: Dictionary = _world.core.transit_lines()
		return {
			"panel_open": panel.is_open(),
			"selected_line": panel.selected_line_id(),
			"transit_checksum": str(lines.get("checksum", "")),
			"line_count": int(panel.line_ids().size()),
			"copy_requests": panel.copy_requests(),
			"export_requests": panel.export_requests(),
			"last_copied": panel.last_copied_text(),
			"last_exported": panel.last_exported_text(),
			"game_seconds": float(_world._game_seconds),
		}
	var fields := [
		["name", panel.field_control("name")],
		["headway", panel.field_control("headway")],
		["capacity", panel.field_control("capacity")],
		["fare", panel.field_control("fare")],
		["service_start", panel.field_control("service_start")],
		["service_end", panel.field_control("service_end")],
	]
	for item in fields:
		var field := item[1] as LineEdit
		_check(field != null and field.is_visible_in_tree(), "bus.%s_visible" % str(item[0]))
		if field != null:
			await _common_field_checks(field, "bus." + str(item[0]))
	var headway := panel.field_control("headway") as LineEdit
	await _focus_field(headway, "bus.enter_pre")
	await _clear_field(headway)
	var before: Dictionary = _core_checksums()
	var transit_before := str(_world.core.transit_lines().get("checksum", ""))
	await _press_key(KEY_ENTER)
	_check(
		panel.is_open()
			and str(_world.core.transit_lines().get("checksum", "")) == transit_before,
		"bus.enter_invalid_stays_open",
		"enter"
	)
	_check(_core_checksums() == before, "bus.enter_readonly", "readonly")
	await _focus_field(headway, "bus.escape_pre")
	before = _core_checksums()
	await _press_key(KEY_ESCAPE)
	_check(not panel.is_open(), "bus.escape_cancels", "escape")
	_check(
		str(_world.core.transit_lines().get("checksum", "")) == transit_before,
		"bus.escape_keeps_transit",
		"escape"
	)
	_check(_core_checksums() == before, "bus.escape_readonly", "readonly")
	_record_surface("bus_editor", _snapshot())
	_extra_snapshot = Callable()


func _audit_chat_draft() -> void:
	var panel = ChatScene.instantiate()
	panel.embed_mode = true
	await _add_surface(panel)
	panel.set_identity(7, "alice")
	panel.set_log([])
	panel.set_status("")
	await get_tree().process_frame
	var commands: Array = []
	panel.command_issued.connect(func(command: Dictionary) -> void:
		commands.append(command.duplicate(true))
	)
	var field: LineEdit = panel._draft_edit
	_check(field != null, "chat_draft.field")
	if field == null:
		await _remove_surface(panel)
		return
	_extra_snapshot = func() -> Dictionary:
		return {
			"snapshot": panel.snapshot(),
			"commands": commands.size(),
			"copy_requests": panel.copy_requests(),
			"export_requests": panel.export_requests(),
			"last_copied": panel.last_copied_transcript(),
			"last_exported": panel.last_exported_text(),
		}
	await _common_field_checks(field, "chat_draft")
	await _focus_field(field, "chat_draft.enter_pre")
	await _clear_field(field)
	await _set_text(field, "hello town")
	await get_tree().process_frame
	var before: Dictionary = _core_checksums()
	var commands_before := commands.size()
	await _press_key(KEY_ENTER)
	_check(
		commands.size() == commands_before + 1 and field.text == ""
			and field.has_focus(),
		"chat_draft.enter_submits",
		"enter"
	)
	_check(_core_checksums() == before, "chat_draft.enter_readonly", "readonly")
	await _focus_field(field, "chat_draft.escape_pre")
	await _set_text(field, "unsent")
	await get_tree().process_frame
	before = _core_checksums()
	await _press_key(KEY_ESCAPE)
	_check(
		field.text == "" and panel._focus_id == "draft"
			and panel.is_visible_in_tree(),
		"chat_draft.escape_clears_draft",
		"escape"
	)
	_check(_core_checksums() == before, "chat_draft.escape_clear_readonly", "readonly")
	await _press_key(KEY_ESCAPE)
	_check(
		not field.has_focus() and panel._focus_id == "",
		"chat_draft.escape_releases_focus",
		"escape"
	)
	_check(_core_checksums() == before, "chat_draft.escape_release_readonly", "readonly")
	_record_surface("chat_draft", _snapshot())
	await _remove_surface(panel)


func _audit_main_menu_fields() -> void:
	var root := OS.get_user_data_dir().path_join("input_isolation_menu_slots")
	var menu = MainMenuScene.instantiate()
	menu._slot_root = root
	_check(
		_write_file_text(
			SaveSlots.slot_path(root, 1),
			"{\"format_version\":1,\"fixture\":\"input_isolation\"}"
		),
		"main_menu.fixture_save"
	)
	_check(
		_write_file_text(SaveSlots.meta_path(root, 1), "{\"name\":\"Audit Harbor\"}"),
		"main_menu.fixture_meta"
	)
	await _add_surface(menu)
	var save_path_abs := ProjectSettings.globalize_path(SaveSlots.slot_path(root, 1))
	var meta_path_abs := ProjectSettings.globalize_path(SaveSlots.meta_path(root, 1))
	var save_before := FileAccess.get_file_as_string(save_path_abs)
	var meta_before := FileAccess.get_file_as_string(meta_path_abs)

	# Settings search.
	menu._open_settings()
	await get_tree().process_frame
	await get_tree().process_frame
	var settings_field: LineEdit = menu._settings_search
	_extra_snapshot = func() -> Dictionary:
		return {
			"settings_open": menu._settings_overlay.visible,
			"volume": menu._volume,
			"muted": menu._muted,
			"window_mode": menu._window_mode,
			"vsync": menu._vsync,
			"fps_cap": menu._fps_cap,
			"language": menu._language,
			"color_mode": menu._color_mode,
			"theme_mode": menu._theme_mode,
			"bindings": InputBindings.snapshot(),
			"slot_copy": menu._last_copied_text,
			"slot_copy_requests": menu.copy_requests(),
			"slot_export_requests": menu.export_requests(),
			"settings_copy": menu._settings_export_last_copied_text,
		}
	await _common_field_checks(settings_field, "main_menu.settings_search")
	await _focus_field(settings_field, "main_menu.settings_search.enter_pre")
	await _clear_field(settings_field)
	var before: Dictionary = _snapshot()
	await _press_key(KEY_ENTER)
	_check(
		menu._settings_overlay.visible and settings_field.has_focus()
			and _snapshot() == before,
		"main_menu.settings_search.enter_kept",
		"enter"
	)
	_check(_core_checksums() == before["world"]["core"], "main_menu.settings_search.enter_readonly", "readonly")
	before = _snapshot()
	await _press_key(KEY_ESCAPE)
	_check(
		not menu._settings_overlay.visible
			and _snapshot()["surface"]["volume"] == before["surface"]["volume"]
			and _snapshot()["surface"]["window_mode"] == before["surface"]["window_mode"]
			and _snapshot()["surface"]["language"] == before["surface"]["language"],
		"main_menu.settings_search.escape_closes",
		"escape"
	)
	_check(
		FileAccess.file_exists(menu._settings_path) == false,
		"main_menu.settings_search.no_write",
		"readonly"
	)

	# Save slots search.
	menu._open_slot_picker()
	await get_tree().process_frame
	await get_tree().process_frame
	var slots_field: LineEdit = menu._slots_search
	var slot_snapshot := func() -> Dictionary:
		return {
			"slots_open": menu._slots_overlay.visible,
			"slot_states": _stable_slot_states(menu),
			"slot_export_requests": menu.export_requests(),
			"last_exported": menu.last_exported_text(),
		}
	_extra_snapshot = slot_snapshot
	await _common_field_checks(slots_field, "main_menu.slots_search")
	await _focus_field(slots_field, "main_menu.slots_search.copy_pre")
	await _set_text(slots_field, "abcd")
	await get_tree().process_frame
	var copy_before: int = menu.copy_requests()
	await _press_key(KEY_C, 0, true)
	_check(
		menu.copy_requests() == copy_before + 1
			and slots_field.text == "abcd" and slots_field.has_focus()
			and menu._slots_overlay.visible,
		"main_menu.slots_search.ctrl_c_documented_slot_copy",
		"chords"
	)
	await _focus_field(slots_field, "main_menu.slots_search.enter_pre")
	await _clear_field(slots_field)
	before = _snapshot()
	await _press_key(KEY_ENTER)
	_check(
		menu._slots_overlay.visible and slots_field.has_focus()
			and _snapshot() == before,
		"main_menu.slots_search.enter_kept",
		"enter"
	)
	_check(_core_checksums() == before["world"]["core"], "main_menu.slots_search.enter_readonly", "readonly")
	await _focus_field(slots_field, "main_menu.slots_search.escape_pre")
	await _set_text(slots_field, "harbor")
	await get_tree().process_frame
	await _press_key(KEY_ESCAPE)
	_check(
		slots_field.text == "" and menu._slots_overlay.visible
			and menu._slot_search_query == "",
		"main_menu.slots_search.escape_clears",
		"escape"
	)
	await _press_key(KEY_ESCAPE)
	_check(not menu._slots_overlay.visible, "main_menu.slots_search.escape_closes", "escape")
	_check(
		FileAccess.get_file_as_string(save_path_abs) == save_before
			and FileAccess.get_file_as_string(meta_path_abs) == meta_before,
		"main_menu.slots_search.files_unchanged",
		"readonly"
	)

	# Inline slot rename field.
	menu._open_slot_picker()
	await get_tree().process_frame
	menu._begin_rename(1)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(menu._rename_slot == 1, "main_menu.slot_rename.begin")
	var rename_field: LineEdit = menu._rename_edit
	_check(rename_field != null and rename_field.has_focus(), "main_menu.slot_rename.focus")
	_extra_snapshot = func() -> Dictionary:
		return {
			"slots_open": menu._slots_overlay.visible,
			"rename_slot": menu._rename_slot,
			"slot_states": _stable_slot_states(menu),
			"slot_export_requests": menu.export_requests(),
			"last_exported": menu.last_exported_text(),
		}
	await _common_field_checks(rename_field, "main_menu.slot_rename")
	await _focus_field(rename_field, "main_menu.slot_rename.enter_pre")
	await _clear_field(rename_field)
	before = _snapshot()
	await _press_key(KEY_ENTER)
	_check(
		menu._rename_slot == 1 and menu._slots_overlay.visible
			and rename_field.has_focus() and _snapshot() == before,
		"main_menu.slot_rename.enter_empty_rejected",
		"enter"
	)
	_check(_core_checksums() == before["world"]["core"], "main_menu.slot_rename.enter_readonly", "readonly")
	await _press_key(KEY_ESCAPE)
	_check(
		menu._rename_slot == 0 and menu._slots_overlay.visible,
		"main_menu.slot_rename.escape_cancels_edit",
		"escape"
	)
	_check(
		FileAccess.get_file_as_string(save_path_abs) == save_before
			and FileAccess.get_file_as_string(meta_path_abs) == meta_before,
		"main_menu.slot_rename.files_unchanged",
		"readonly"
	)
	menu._close_slot_picker()
	await get_tree().process_frame

	# Profile name / rename fields.
	menu._open_profile_picker()
	await get_tree().process_frame
	await get_tree().process_frame
	_check(menu._profile_overlay.visible, "main_menu.profile.open")
	_check(
		menu._profile_rename_name.focus_mode == Control.FOCUS_ALL,
		"main_menu.profile.rename_enabled"
	)
	var profile_snapshot := func() -> Dictionary:
		return {
			"profile_open": menu._profile_overlay.visible,
			"profile_confirm": menu._profile_confirm_open(),
			"profile_names": menu._profile_names.duplicate(),
			"profile_active": menu._profile_active_id,
			"profile_rename_target": menu._profile_rename_target,
			"profile_delete_target": menu._profile_delete_target,
			"profile_locked": menu._profile_locked,
			"profile_status_key": menu._profile_status_key,
			"profile_confirm_kind": menu._profile_confirm_kind,
			"profile_confirm_to": menu._profile_confirm_rename_to,
			"slot_copy": menu._last_copied_text,
			"slot_copy_requests": menu.copy_requests(),
			"settings_copy": menu._settings_export_last_copied_text,
		}
	_extra_snapshot = profile_snapshot
	await _common_field_checks(menu._profile_rename_name, "main_menu.profile_rename")
	await _focus_field(menu._profile_rename_name, "main_menu.profile_rename.enter_pre")
	await _clear_field(menu._profile_rename_name)
	before = _snapshot()
	await _press_key(KEY_ENTER)
	_check(
		menu._profile_overlay.visible and not menu._profile_confirm_open()
			and menu._profile_names == before["surface"]["profile_names"],
		"main_menu.profile_rename.enter_empty_rejected",
		"enter"
	)
	_check(_core_checksums() == before["world"]["core"], "main_menu.profile_rename.enter_readonly", "readonly")
	await _press_key(KEY_ESCAPE)
	_check(
		not menu._profile_overlay.visible
			and menu._profile_names == before["surface"]["profile_names"],
		"main_menu.profile_rename.escape_closes",
		"escape"
	)
	_check(_core_checksums() == before["world"]["core"], "main_menu.profile_rename.escape_readonly", "readonly")

	menu._open_profile_picker()
	await get_tree().process_frame
	await get_tree().process_frame
	_extra_snapshot = profile_snapshot
	await _common_field_checks(menu._profile_name, "main_menu.profile_name")
	await _focus_field(menu._profile_name, "main_menu.profile_name.enter_pre")
	await _clear_field(menu._profile_name)
	before = _snapshot()
	await _press_key(KEY_ENTER)
	_check(
		menu._profile_overlay.visible and not menu._profile_confirm_open()
			and menu._profile_names == before["surface"]["profile_names"],
		"main_menu.profile_name.enter_empty_rejected",
		"enter"
	)
	_check(_core_checksums() == before["world"]["core"], "main_menu.profile_name.enter_readonly", "readonly")
	await _press_key(KEY_ESCAPE)
	_check(
		not menu._profile_overlay.visible
			and menu._profile_names == before["surface"]["profile_names"],
		"main_menu.profile_name.escape_closes",
		"escape"
	)
	_check(_core_checksums() == before["world"]["core"], "main_menu.profile_name.escape_readonly", "readonly")
	_record_surface("main_menu", {
		"names": menu._profile_names.duplicate(),
		"slot_states": _stable_slot_states(menu),
		"slot_copy_requests": menu.copy_requests(),
		"slot_export_requests": menu.export_requests(),
		"save_unchanged": FileAccess.get_file_as_string(save_path_abs) == save_before,
		"meta_unchanged": FileAccess.get_file_as_string(meta_path_abs) == meta_before,
	})
	_extra_snapshot = Callable()
	await _remove_surface(menu)


func _audit_mod_manager_search() -> void:
	var cfg := ProjectSettings.globalize_path("user://input_isolation_mods/mods.cfg")
	DirAccess.make_dir_recursive_absolute(cfg.get_base_dir())
	if FileAccess.file_exists(cfg):
		DirAccess.remove_absolute(cfg)
	var panel = ModManagerScene.instantiate()
	panel._payload_explicit = true
	panel._payload_path = "res://tests/mod_manager/packs.json"
	panel.configure(true, cfg)
	await _add_surface(panel)
	var field: LineEdit = panel.search_node()
	_check(field != null, "mod_manager.field")
	if field == null:
		await _remove_surface(panel)
		return
	_extra_snapshot = func() -> Dictionary:
		return {
			"rows": panel._rows.size(),
			"order": panel._order.duplicate(),
			"enabled": panel.enabled_ids().duplicate(),
			"applied": panel.applied_order().duplicate(),
			"config_exists": FileAccess.file_exists(cfg),
			"copy_requests": panel.copy_requests(),
			"export_requests": panel.export_requests(),
			"selection_copy": panel.selection_copy_requests(),
			"selection_export": panel.selection_export_requests(),
		}
	await _common_field_checks(field, "mod_manager.search")
	await _focus_field(field, "mod_manager.search.enter_pre")
	await _clear_field(field)
	var before: Dictionary = _snapshot()
	await _press_key(KEY_ENTER)
	_check(panel._focus == "list", "mod_manager.search.enter_focus_list", "enter")
	_check(not field.has_focus(), "mod_manager.search.enter_releases_field", "enter")
	_check(_snapshot() == before, "mod_manager.search.enter_no_mutation", "enter")
	_check(_core_checksums() == before["world"]["core"], "mod_manager.search.enter_readonly", "readonly")
	await _focus_field(field, "mod_manager.search.escape_pre")
	await _set_text(field, "zzzz-no-match")
	await get_tree().process_frame
	await _press_key(KEY_ESCAPE)
	_check(
		field.text == "" and panel.filter_query() == ""
			and panel.search_node() != null,
		"mod_manager.search.escape_clears",
		"escape"
	)
	_check(_snapshot() == before, "mod_manager.search.escape_readonly", "readonly")
	_record_surface("mod_manager", _snapshot())
	await _remove_surface(panel)


func _audit_policy_editor_fields() -> void:
	var panel = PolicyEditorScene.instantiate()
	await _add_surface(panel)
	_extra_snapshot = func() -> Dictionary:
		return {
			"open": panel._open,
			"checksum": str(panel.gamepad_snapshot().get("checksum", "")),
			"policies": panel._policies.size(),
			"copy_requests": panel.copy_requests(),
			"export_requests": panel.export_requests(),
			"last_copied": panel.last_copied_text(),
			"last_exported": panel.last_exported_text(),
			"message": panel._message_label.text if panel._message_label != null else "",
			"last_announcement": panel._last_announcement,
			"announcement_kind": panel._last_announcement_kind,
			"seed": panel._seed,
			"saved_presets": panel._saved_presets.size(),
		}
	var fields := [
		["seed", panel._seed_edit],
		["name", panel._name_edit],
		["allowlist", panel._allowlist_edit],
		["saved_preset", panel._saved_preset_name_edit],
	]
	for item in fields:
		var field := item[1] as LineEdit
		_check(field != null and field.is_visible_in_tree(), "policy_editor.%s_visible" % str(item[0]))
		if field != null:
			await _common_field_checks(field, "policy_editor." + str(item[0]))
	var seed_field: LineEdit = panel._seed_edit
	await _focus_field(seed_field, "policy_editor.ctrl_c_pre")
	await _clear_field(seed_field)
	var before: Dictionary = _snapshot()
	await _press_key(KEY_C, 0, true)
	_check(_snapshot() == before, "policy_editor.ctrl_c_no_selection_no_copy", "chords")
	await _focus_field(seed_field, "policy_editor.enter_pre")
	await _clear_field(seed_field)
	before = _snapshot()
	await _press_key(KEY_ENTER)
	_check(panel._open and seed_field.has_focus() and _snapshot() == before,
		"policy_editor.enter_kept", "enter")
	_check(_core_checksums() == before["world"]["core"], "policy_editor.enter_readonly", "readonly")
	await _press_key(KEY_ESCAPE)
	_check(panel._open and _snapshot() == before, "policy_editor.escape_kept", "escape")
	_check(_core_checksums() == before["world"]["core"], "policy_editor.escape_readonly", "readonly")
	_record_surface("policy_editor", _snapshot())
	await _remove_surface(panel)


func _audit_district_panel_seed() -> void:
	var panel = DistrictPanelScene.instantiate()
	panel.fixture_mode = true
	await _add_surface(panel)
	var field: LineEdit = panel._seed_edit
	_check(field != null and field.is_visible_in_tree(), "district_panel.seed_visible")
	if field == null:
		await _remove_surface(panel)
		return
	_extra_snapshot = func() -> Dictionary:
		return {
			"checksum": str(panel.gamepad_snapshot().get("checksum", "")),
			"selected": panel._selected_id,
			"settlements": panel._settlements.size(),
			"policies": panel._policies.size(),
			"seed": panel._seed,
			"message": panel._message_label.text if panel._message_label != null else "",
			"copy_requests": panel.copy_requests(),
			"export_requests": panel.export_requests(),
			"last_copied": panel.last_copied_text(),
			"last_exported": panel.last_exported_text(),
		}
	await _common_field_checks(field, "district_panel.seed")
	await _focus_field(field, "district_panel.enter_pre")
	await _clear_field(field)
	var before: Dictionary = _snapshot()
	await _press_key(KEY_ENTER)
	_check(field.has_focus() and _snapshot() == before, "district_panel.enter_kept", "enter")
	_check(_core_checksums() == before["world"]["core"], "district_panel.enter_readonly", "readonly")
	await _press_key(KEY_ESCAPE)
	_check(_snapshot() == before, "district_panel.escape_kept", "escape")
	_check(_core_checksums() == before["world"]["core"], "district_panel.escape_readonly", "readonly")
	_record_surface("district_panel", _snapshot())
	await _remove_surface(panel)


func _audit_settlement_editor_name() -> void:
	var panel = SettlementEditorScene.instantiate()
	await _add_surface(panel)
	panel._on_fixture_pressed()
	await get_tree().process_frame
	await get_tree().process_frame
	var field: LineEdit = panel._name_edit
	_check(field != null and field.is_visible_in_tree(), "settlement_editor.name_visible")
	if field == null:
		await _remove_surface(panel)
		return
	_extra_snapshot = func() -> Dictionary:
		return {
			"checksum": str(panel.gamepad_snapshot().get("checksum", "")),
			"settlements": panel._settlements.size(),
			"selected": panel._selected_id,
			"page": panel._page,
			"message": panel._message_label.text if panel._message_label != null else "",
			"copy_requests": panel.copy_requests(),
			"export_requests": panel.export_requests(),
			"last_copied": panel.last_copied_text(),
			"last_exported": panel.last_exported_text(),
			"pending_release": panel._pending_release_id,
		}
	await _common_field_checks(field, "settlement_editor.name")
	await _focus_field(field, "settlement_editor.enter_pre")
	await _clear_field(field)
	var before: Dictionary = _snapshot()
	await _press_key(KEY_ENTER)
	_check(_snapshot() == before, "settlement_editor.enter_no_action", "enter")
	_check(_core_checksums() == before["world"]["core"], "settlement_editor.enter_readonly", "readonly")
	await _focus_field(field, "settlement_editor.escape_pre")
	await _press_key(KEY_ESCAPE)
	_check(_snapshot() == before, "settlement_editor.escape_no_action", "escape")
	_check(_core_checksums() == before["world"]["core"], "settlement_editor.escape_readonly", "readonly")
	_record_surface("settlement_editor", _snapshot())
	await _remove_surface(panel)


func _audit_settlement_screen_rename() -> void:
	if _settlement_fixture_id <= 0:
		_check(false, "settlement_screen.setup_fixture")
		return
	var panel = SettlementScreenScene.instantiate()
	panel.configure_shared(_world.core, SEED)
	await _add_surface(panel)
	panel.refresh()
	await get_tree().process_frame
	_check(panel.focus_settlement(_settlement_fixture_id), "settlement_screen.select_fixture")
	panel._open_rename()
	await get_tree().process_frame
	_check(panel._rename_open, "settlement_screen.rename_open")
	var field: LineEdit = panel._rename_edit
	_check(field != null and field.has_focus(), "settlement_screen.rename_focus")
	if field == null:
		await _remove_surface(panel)
		return
	_extra_snapshot = func() -> Dictionary:
		return {
			"shared": panel.is_shared(),
			"rename_open": panel._rename_open,
			"rename_target": panel._rename_target_id,
			"selected": panel._selected_id,
			"checksum": str(panel._checksum),
			"status": panel._status_text,
			"status_error": panel._status_error,
			"copy_requests": panel.copy_requests(),
			"export_requests": panel.export_requests(),
			"last_copied": panel.last_copied_text(),
			"last_exported": panel.last_exported_text(),
			"world_settlement_checksum": str(_world.core.settlement_checksum()),
		}
	await _common_field_checks(field, "settlement_screen_rename", true)
	panel._set_modal_focus(0)
	await _focus_field(field, "settlement_screen_rename.enter_pre")
	await _clear_field(field)
	var before: Dictionary = _core_checksums()
	var settlement_before := str(_world.core.settlement_checksum())
	await _press_key(KEY_ENTER)
	_check(
		panel._rename_open
			and str(_world.core.settlement_checksum()) == settlement_before
			and panel._rename_error.text != "",
		"settlement_screen_rename.enter_empty_rejected",
		"enter"
	)
	_check(_core_checksums() == before, "settlement_screen_rename.enter_readonly", "readonly")
	panel._set_modal_focus(0)
	await _focus_field(field, "settlement_screen_rename.escape_pre")
	before = _core_checksums()
	await _press_key(KEY_ESCAPE)
	_check(not panel._rename_open, "settlement_screen_rename.escape_cancels", "escape")
	_check(
		str(_world.core.settlement_checksum()) == settlement_before,
		"settlement_screen_rename.escape_unchanged",
		"escape"
	)
	_check(_core_checksums() == before, "settlement_screen_rename.escape_readonly", "readonly")
	_record_surface("settlement_screen", {
		"shared": panel.is_shared(),
		"rename_open": panel._rename_open,
		"selected": panel._selected_id,
		"checksum": str(panel._checksum),
		"copy_requests": panel.copy_requests(),
		"export_requests": panel.export_requests(),
		"world_settlement_checksum": str(_world.core.settlement_checksum()),
	})
	await _remove_surface(panel)


func _audit_blueprint_browser_fields() -> void:
	var panel = BlueprintBrowserScene.instantiate()
	await _add_surface(panel)
	var root_field: LineEdit = panel._root_edit
	var filter_field: LineEdit = panel._filter_edit
	_check(root_field != null and filter_field != null, "blueprint_browser.fields")
	if root_field == null or filter_field == null:
		await _remove_surface(panel)
		return
	var browser_snapshot := func() -> Dictionary:
		return {
			"ok": panel._ok,
			"count": panel._count,
			"error": panel._error,
			"entries": panel._entries.size(),
			"root_valid": not panel._root_resolved.is_empty(),
			"root_name": panel._root_resolved.get_file(),
			"active_root_matches": panel._root_resolved == panel._active_library_root,
			"leaves": panel._leave_requests,
			"copy_requests": panel._copy_requests,
			"copy_details_requests": panel._copy_details_requests,
			"export_requests": panel._export_requests,
			"last_copied": panel._last_copied_hash,
			"last_copied_details": panel._last_copied_details,
			"last_exported": panel._last_exported_text,
		}
	_extra_snapshot = browser_snapshot
	var root_original := root_field.text
	await _common_field_checks(root_field, "blueprint_browser.root")
	await _focus_field(root_field, "blueprint_browser.root.enter_pre")
	await _clear_field(root_field)
	await _set_text(root_field, root_original)
	await get_tree().process_frame
	var before: Dictionary = _snapshot()
	var core_before: Dictionary = _core_checksums()
	await _press_key(KEY_ENTER)
	_check(root_field.has_focus(), "blueprint_browser.root.enter_keeps_focus", "enter")
	_check(_snapshot()["surface"] == before["surface"], "blueprint_browser.root.enter_no_mutation", "enter")
	_check(_core_checksums() == core_before, "blueprint_browser.root.enter_readonly", "readonly")
	await _press_key(KEY_ESCAPE)
	_check(root_field.has_focus(), "blueprint_browser.root.escape_keeps_focus", "escape")
	_check(_snapshot()["surface"] == before["surface"], "blueprint_browser.root.escape_kept", "escape")
	_check(_core_checksums() == core_before, "blueprint_browser.root.escape_readonly", "readonly")
	panel._focus_filter()
	await get_tree().process_frame
	await _common_field_checks(filter_field, "blueprint_browser.filter")
	panel._focus_filter()
	await _focus_field(filter_field, "blueprint_browser.filter.enter_pre")
	await _clear_field(filter_field)
	before = _snapshot()
	core_before = _core_checksums()
	await _press_key(KEY_ENTER)
	_check(filter_field.has_focus(), "blueprint_browser.filter.enter_keeps_focus", "enter")
	_check(_snapshot()["surface"] == before["surface"], "blueprint_browser.filter.enter_kept", "enter")
	_check(_core_checksums() == core_before, "blueprint_browser.filter.enter_readonly", "readonly")
	panel._focus_filter()
	await _focus_field(filter_field, "blueprint_browser.filter.escape_pre")
	await _set_text(filter_field, "alpha")
	await get_tree().process_frame
	before = _snapshot()
	core_before = _core_checksums()
	await _press_key(KEY_ESCAPE)
	_check(
		panel._filter_text == "" and filter_field.text == "",
		"blueprint_browser.filter.escape_clears",
		"escape"
	)
	_check(_snapshot()["surface"] == before["surface"], "blueprint_browser.filter.escape_kept_surface", "escape")
	_check(_core_checksums() == core_before, "blueprint_browser.filter.escape_readonly", "readonly")
	_record_surface("blueprint_browser", _snapshot()["surface"])
	await _remove_surface(panel)


func _playtest_snapshot(capture) -> Dictionary:
	var areas: Array = []
	for select in capture._issue_area:
		areas.append(capture._selected_id(select))
	var severities: Array = []
	for select in capture._issue_severity:
		severities.append(capture._selected_id(select))
	var reproducible: Array = []
	for check in capture._issue_repro:
		reproducible.append(bool(check.button_pressed))
	return {
		"running": capture._running,
		"started": capture._started,
		"elapsed": capture._elapsed_s,
		"current_stage": capture._current_stage,
		"stage_complete": capture._stage_complete.duplicate(),
		"stage_completed_at": capture._stage_completed_at.duplicate(),
		"friction": capture._friction_value.duplicate(),
		"friction_at": capture._friction_at.duplicate(),
		"friction_marks": capture._friction_marks.size(),
		"help_count": capture._help_count.duplicate(),
		"help_first_at": capture._help_first_at.duplicate(),
		"area": areas,
		"severity": severities,
		"reproducible": reproducible,
		"experience": capture._experience_select.selected,
	}


func _audit_playtest_capture_fields() -> void:
	var capture = PlaytestCaptureScene.instantiate()
	await _add_surface(capture)
	var fields: Array = [
		["tester_name", capture._tester_name],
		["tester_build", capture._tester_build],
		["tester_seed", capture._tester_seed],
		["tester_hardware", capture._tester_hardware],
		["tester_display", capture._tester_display],
		["tester_fps_notes", capture._tester_fps_notes],
	]
	for index in capture._issue_description.size():
		fields.append(["issue_description_%d" % index, capture._issue_description[index]])
	for index in capture._stage_note.size():
		fields.append(["stage_note_%d" % index, capture._stage_note[index]])
	_extra_snapshot = func() -> Dictionary:
		return _playtest_snapshot(capture)
	for item in fields:
		var field := item[1] as LineEdit
		_check(field != null and field.is_visible_in_tree(), "playtest_capture.%s_visible" % str(item[0]))
		if field != null:
			await _common_field_checks(field, "playtest_capture." + str(item[0]))
	var tester_name: LineEdit = capture._tester_name
	await _focus_field(tester_name, "playtest_capture.fkeys_pre")
	await _clear_field(tester_name)
	var before: Dictionary = _snapshot()
	for code in [KEY_F5, KEY_F6, KEY_F7, KEY_F8, KEY_F11]:
		await _press_key(code)
		if not _check(
			_snapshot() == before and tester_name.has_focus(),
			"playtest_capture.%s_no_mutation" % OS.get_keycode_string(code),
			"chords"
		):
			await _focus_field(tester_name, "playtest_capture.fkeys_pre")
	_check(_core_checksums() == before["world"]["core"], "playtest_capture.fkeys_readonly", "readonly")
	await _focus_field(tester_name, "playtest_capture.enter_pre")
	await _clear_field(tester_name)
	before = _snapshot()
	await _press_key(KEY_ENTER)
	_check(tester_name.has_focus() and _snapshot() == before, "playtest_capture.enter_kept", "enter")
	_check(_core_checksums() == before["world"]["core"], "playtest_capture.enter_readonly", "readonly")
	await _press_key(KEY_ESCAPE)
	_check(capture.is_visible_in_tree() and _snapshot() == before, "playtest_capture.escape_kept", "escape")
	_check(_core_checksums() == before["world"]["core"], "playtest_capture.escape_readonly", "readonly")
	var notes: TextEdit = capture._notes
	_check(notes != null and notes.is_visible_in_tree(), "playtest_capture.notes_visible")
	if notes != null:
		await _common_text_edit_checks(notes, "playtest_capture.notes")
		await _focus_field(notes, "playtest_capture.notes.enter_pre")
		await _clear_text_edit(notes)
		before = _snapshot()
		await _press_key(KEY_ENTER)
		_check(
			notes.text.contains("\n") and notes.has_focus() and _snapshot() == before,
			"playtest_capture.notes.enter_newline",
			"enter"
		)
		_check(_core_checksums() == before["world"]["core"], "playtest_capture.notes.enter_readonly", "readonly")
		await _clear_text_edit(notes)
	_record_surface("playtest_capture", _snapshot())
	await _remove_surface(capture)


func _audit_voxel_editor_placement() -> void:
	var panel = VoxelEditorScene.instantiate()
	await _add_surface(panel)
	var field: LineEdit = panel._placement_edit
	_check(field != null and field.is_visible_in_tree(), "voxel_editor.placement_visible")
	if field == null:
		await _remove_surface(panel)
		return
	_extra_snapshot = func() -> Dictionary:
		return {
			"revisions": panel._revisions.duplicate(),
			"history": panel._history.size(),
			"last_kind": panel._last_kind.duplicate(),
			"status": panel._status_label.text,
			"undo_disabled": panel._undo_button.disabled,
			"apply_disabled": panel._apply_button.disabled,
		}
	await _common_field_checks(field, "voxel_editor.placement")
	await _focus_field(field, "voxel_editor.enter_pre")
	await _clear_field(field)
	var before: Dictionary = _snapshot()
	var core_before: Dictionary = _core_checksums()
	await _press_key(KEY_ENTER)
	_check(field.has_focus(), "voxel_editor.enter_keeps_focus", "enter")
	_check(_snapshot()["surface"] == before["surface"], "voxel_editor.enter_kept", "enter")
	_check(_core_checksums() == core_before, "voxel_editor.enter_readonly", "readonly")
	await _press_key(KEY_ESCAPE)
	_check(field.has_focus(), "voxel_editor.escape_keeps_focus", "escape")
	_check(_snapshot()["surface"] == before["surface"], "voxel_editor.escape_kept", "escape")
	_check(_core_checksums() == core_before, "voxel_editor.escape_readonly", "readonly")
	_record_surface("voxel_editor", _snapshot()["surface"])
	await _remove_surface(panel)


func _editor_snapshot(editor) -> Dictionary:
	return {
		"camera_position": editor._camera.position,
		"camera_rotation": editor._camera.rotation,
		"active_material": editor._active_material,
		"active_brush": editor._active_brush,
		"selection_mode": editor._selection_mode,
		"shape_has_a": editor._shape_has_a,
		"mirror_x": editor._mirror_x,
		"mirror_z": editor._mirror_z,
		"grid_on": editor._grid_on,
		"room_overlay_on": editor._room_overlay_on,
		"active_prop": editor._active_prop,
		"library_enabled": editor._library_enabled,
		"history": editor._history.size(),
		"redo": editor._redo.size(),
		"help_open": editor._help.is_open(),
		"onboarding_open": editor._onboarding.is_open(),
		"objectives_open": editor._objectives.is_open(),
	}


func _audit_editor_fields() -> void:
	var world_before_editor: Dictionary = _core_checksums()
	var editor = EditorScene.instantiate()
	await _add_surface(editor)
	if editor._onboarding != null and editor._onboarding.is_open():
		editor._onboarding.close()
	if editor._objectives != null and editor._objectives.is_open():
		editor._objectives.close()
	await get_tree().process_frame
	editor._i18n.set_override_table({})
	editor._i18n.set_direction_override("")
	editor._i18n.set_locale("en")
	editor._apply_locale(false)
	await get_tree().process_frame
	var metadata_fields := [
		["blueprint_name", editor._blueprint_name],
		["blueprint_author", editor._blueprint_author],
		["blueprint_tags", editor._blueprint_tags],
	]
	_extra_snapshot = func() -> Dictionary:
		return _editor_snapshot(editor)
	for item in metadata_fields:
		var field := item[1] as LineEdit
		_check(field != null and field.is_visible_in_tree(), "editor.%s_visible" % str(item[0]))
		if field != null:
			await _common_field_checks(field, "editor." + str(item[0]))
	var name_field: LineEdit = editor._blueprint_name
	await _focus_field(name_field, "editor.metadata_enter_pre")
	await _clear_field(name_field)
	var before: Dictionary = _snapshot()
	var core_before: Dictionary = _core_checksums()
	await _press_key(KEY_ENTER)
	_check(name_field.has_focus(), "editor.metadata_enter_keeps_focus", "enter")
	_check(_snapshot()["surface"] == before["surface"], "editor.metadata_enter_kept", "enter")
	_check(_core_checksums() == core_before, "editor.metadata_enter_readonly", "readonly")
	await _press_key(KEY_ESCAPE)
	_check(_snapshot()["surface"] == before["surface"], "editor.metadata_escape_kept", "escape")
	_check(_core_checksums() == core_before, "editor.metadata_escape_readonly", "readonly")
	editor._open_help()
	await get_tree().process_frame
	await get_tree().process_frame
	_check(editor._help.is_open(), "editor_help.open")
	var help_field: LineEdit = editor._help.filter_node()
	_check(help_field != null and help_field.is_visible_in_tree(), "editor_help.filter_visible")
	if help_field != null:
		before = _snapshot()
		await _common_field_checks(help_field, "editor_help.filter")
		_check(_snapshot()["surface"] == before["surface"], "editor_help.filter_no_editor_mutation", "readonly")
		await _focus_field(help_field, "editor_help.filter.enter_pre")
		await _clear_field(help_field)
		before = _snapshot()
		core_before = _core_checksums()
		await _press_key(KEY_ENTER)
		_check(editor._help.is_open(), "editor_help.filter.enter_keeps_open", "enter")
		_check(help_field.has_focus(), "editor_help.filter.enter_keeps_focus", "enter")
		_check(_snapshot()["surface"] == before["surface"], "editor_help.filter.enter_kept", "enter")
		_check(_core_checksums() == core_before, "editor_help.filter.enter_readonly", "readonly")
		await _focus_field(help_field, "editor_help.filter.escape_pre")
		await _set_text(help_field, "wasd")
		await get_tree().process_frame
		await _press_key(KEY_ESCAPE)
		_check(
			editor._help.is_open() and help_field.text == ""
				and editor._help.filter_text() == "",
			"editor_help.filter.escape_clears",
			"escape"
		)
		await _press_key(KEY_ESCAPE)
		_check(not editor._help.is_open(), "editor_help.filter.escape_closes", "escape")
	_check(_core_checksums() == world_before_editor, "editor_help.filter_readonly_world", "readonly")
	await _focus_field(name_field, "editor.final")
	before = _snapshot()
	await _press_key(KEY_F11)
	_check(_snapshot() == before, "editor.f11_no_mutation", "chords")
	_check(_core_checksums() == world_before_editor, "editor.f11_readonly_world", "readonly")
	_record_surface("editor", _snapshot())
	await _remove_surface(editor)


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
