extends Node

## Headless contract for the save-slot picker's Duplicate and Delete actions.
##
## Runs against an isolated `user://save_actions_smoke/` root and proves:
##   - Duplicate copies the whole slot: save bytes, name/info sidecars, preview
##   - Duplicate refuses an occupied, partial, or same-slot target and leaves
##     the target bytes untouched
##   - Delete asks for confirmation, defaults to Cancel, and cancelling changes
##     no file
##   - Confirm removes every artifact (save, meta, info, thumb, `.corrupt`)
##   - A corrupt source is never duplicated and can still be deleted; the picker
##     stays open with the row disabled
##   - the row actions and footer sit on one keyboard/pad ring, and the confirm
##     row focuses Cancel
##   - EN and DE labels are present and differ
##
## Prints exactly:
##   SAVE_ACTIONS status=ok checks=<n> dup=1 dup_guard=1 del=1 del_cancel=1 corrupt=1 pad=1 i18n=1

const SaveSlots = preload("res://save_slots.gd")
const MainMenuScene = preload("res://main_menu.tscn")

const ROOT_NAME := "save_actions_smoke"
const SAVE_ONE := "{\"format_version\":1,\"fixture\":\"actions\"}"
const SAVE_CORRUPT := "{not json"

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	await _run()
	if _failures.is_empty():
		print((
			"SAVE_ACTIONS status=ok checks=%d dup=1 dup_guard=1 del=1 "
			+ "del_cancel=1 corrupt=1 pad=1 i18n=1"
		) % _checks)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("SAVE_ACTIONS_FAIL %s" % failure)
		print("SAVE_ACTIONS status=error checks=%d" % _checks)
		get_tree().quit(1)


func _run() -> void:
	var root := OS.get_user_data_dir().path_join(ROOT_NAME)
	_remove_tree(root)
	DirAccess.make_dir_recursive_absolute(root.path_join(SaveSlots.SLOT_DIR))

	# --- fixtures: slot 1 complete, slots 2 and 3 free ----------------------
	_write_text(SaveSlots.slot_path(root, 1), SAVE_ONE)
	_write_text(SaveSlots.meta_path(root, 1), JSON.stringify({"name": "Harbor"}))
	_write_text(
		SaveSlots.info_path(root, 1),
		JSON.stringify({"population": 1200, "age_days": 30}),
	)
	var source_thumb := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	source_thumb.fill(Color(0.2, 0.6, 0.9))
	_check(source_thumb.save_png(SaveSlots.thumb_path(root, 1)) == OK, "thumb_fixture")

	_check(SaveSlots.slot_is_free(root, 2), "free_before_copy")
	_check(not SaveSlots.slot_is_free(root, 1), "occupied_not_free")

	# --- helpers: byte-exact copy of every artifact ------------------------
	_check(SaveSlots.copy_slot_artifacts(root, 1, 2), "copy_ok")
	_check(
		_bytes(SaveSlots.slot_path(root, 2)) == SAVE_ONE.to_utf8_buffer(),
		"copy_save_bytes",
	)
	_check(
		_bytes(SaveSlots.meta_path(root, 2)) == _bytes(SaveSlots.meta_path(root, 1)),
		"copy_meta_bytes",
	)
	_check(
		_bytes(SaveSlots.info_path(root, 2)) == _bytes(SaveSlots.info_path(root, 1)),
		"copy_info_bytes",
	)
	_check(
		_bytes(SaveSlots.thumb_path(root, 2)) == _bytes(SaveSlots.thumb_path(root, 1)),
		"copy_thumb_bytes",
	)
	_check(not SaveSlots.slot_is_free(root, 2), "copy_target_occupied")

	# --- guards: same slot, occupied target, partial target ---------------
	var occupied_before := _bytes(SaveSlots.slot_path(root, 2))
	_check(not SaveSlots.copy_slot_artifacts(root, 1, 2), "guard_occupied")
	_check(_bytes(SaveSlots.slot_path(root, 2)) == occupied_before, "guard_occupied_unchanged")
	_check(not SaveSlots.copy_slot_artifacts(root, 1, 1), "guard_same_slot")
	# A lone preview with no save is a partial slot, not a free one.
	_write_text(SaveSlots.info_path(root, 3), JSON.stringify({"population": 5}))
	_check(not SaveSlots.slot_is_free(root, 3), "partial_not_free")
	_check(not SaveSlots.copy_slot_artifacts(root, 1, 3), "guard_partial")
	_check(not FileAccess.file_exists(SaveSlots.slot_path(root, 3)), "guard_partial_no_save")
	DirAccess.remove_absolute(SaveSlots.info_path(root, 3))

	# --- picker: Duplicate copies the preview and stats, not just the save --
	var menu = MainMenuScene.instantiate()
	menu._slot_root = root
	menu._settings_path = root.path_join("settings.cfg")
	add_child(menu)
	await get_tree().process_frame
	menu._i18n.set_locale("en")
	menu._open_slot_picker()
	await get_tree().process_frame

	# Slot 2 already holds the helper copy; clear it so the picker starts from
	# the same one-save fixture and targets slot 2 itself.
	SaveSlots.delete_slot_artifacts(root, 2)
	menu._refresh_slot_rows()
	menu._slot_focus_slot = 1
	var copy: Dictionary = menu._duplicate_focused_slot()
	_check(bool(copy.get("ok", false)), "picker_copy_ok")
	_check(int(copy.get("target", 0)) == 2, "picker_copy_target")
	_check(
		_bytes(SaveSlots.slot_path(root, 2)) == SAVE_ONE.to_utf8_buffer(),
		"picker_copy_bytes",
	)
	_check(
		_bytes(SaveSlots.thumb_path(root, 2)) == _bytes(SaveSlots.thumb_path(root, 1)),
		"picker_copy_thumb",
	)
	var copy_info := SaveSlots.read_info(root, 2)
	_check(
		int(copy_info.get("population", -1)) == 1200
		and int(copy_info.get("age_days", -1)) == 30,
		"picker_copy_info",
	)
	var suffix: String = menu._i18n.t("base.ui.menu.slots.copy_suffix")
	var copy_name := str(SaveSlots.read_meta(root, 2).get("name", ""))
	_check(not copy_name.is_empty() and copy_name.ends_with(suffix), "picker_copy_name")
	_check(str(SaveSlots.read_meta(root, 1).get("name", "")) == "Harbor", "picker_source_name")

	# --- cancel: confirmation defaults to Cancel, nothing changes ----------
	menu._begin_delete(2)
	await get_tree().process_frame
	_check(menu._confirm_delete_slot == 2, "cancel_armed")
	_check(
		menu._confirm_cancel_button != null
		and menu._confirm_cancel_button.has_focus(),
		"cancel_focused",
	)
	_check(
		menu._confirm_delete_button != null and menu._confirm_delete_button != menu._confirm_cancel_button,
		"confirm_has_delete",
	)
	var thumb_before := _bytes(SaveSlots.thumb_path(root, 2))
	menu._cancel_delete(2)
	await get_tree().process_frame
	_check(menu._confirm_delete_slot == 0, "cancel_cleared")
	_check(
		FileAccess.file_exists(SaveSlots.slot_path(root, 2))
		and FileAccess.file_exists(SaveSlots.meta_path(root, 2))
		and FileAccess.file_exists(SaveSlots.info_path(root, 2))
		and _bytes(SaveSlots.thumb_path(root, 2)) == thumb_before,
		"cancel_unchanged",
	)

	# --- confirm: every artifact goes -------------------------------------
	menu._begin_delete(2)
	await get_tree().process_frame
	menu._confirm_delete(2)
	await get_tree().process_frame
	var leftovers: Array[String] = []
	for path in SaveSlots.slot_artifact_paths(root, 2):
		if FileAccess.file_exists(path):
			leftovers.append(path.get_file())
	_check(leftovers.is_empty(), "delete_all_artifacts:" + ",".join(leftovers))
	_check(SaveSlots.slot_is_free(root, 2), "delete_slot_free")
	_check(menu._slots_overlay.visible, "delete_keeps_picker")
	_check(
		menu._slot_buttons[2].disabled
		and str(menu._slot_buttons[2].text).contains(
			menu._i18n.t("base.ui.menu.slots.empty")),
		"delete_row_rebuilt",
	)

	# --- corrupt slot: never duplicated, still deletable -------------------
	_write_text(SaveSlots.slot_path(root, 3), SAVE_CORRUPT)
	_write_text(SaveSlots.meta_path(root, 3), JSON.stringify({"name": "Broken"}))
	menu._refresh_slot_rows()
	var corrupt_state: Dictionary = menu._slot_state(3)
	_check(bool(corrupt_state.get("corrupt", false)), "corrupt_probe")
	_check(not bool(corrupt_state.get("readable", false)), "corrupt_not_readable")
	SaveSlots.delete_slot_artifacts(root, 1)
	menu._refresh_slot_rows()
	menu._slot_focus_slot = 3
	var refused: Dictionary = menu._duplicate_focused_slot()
	_check(not bool(refused.get("ok", true)), "corrupt_copy_refused")
	_check(str(refused.get("reason", "")) == "source", "corrupt_copy_reason")
	_check(
		not FileAccess.file_exists(SaveSlots.slot_path(root, 2)),
		"corrupt_copy_no_target",
	)
	menu._begin_delete(3)
	await get_tree().process_frame
	menu._confirm_delete(3)
	await get_tree().process_frame
	_check(not FileAccess.file_exists(SaveSlots.slot_path(root, 3)), "corrupt_delete_save")
	_check(not FileAccess.file_exists(SaveSlots.meta_path(root, 3)), "corrupt_delete_meta")
	_check(menu._slots_overlay.visible and menu._slot_buttons[3].disabled, "corrupt_picker_stable")

	# --- pad: row actions and footer share one ring -----------------------
	_write_text(SaveSlots.slot_path(root, 1), SAVE_ONE)
	menu._refresh_slot_rows()
	await get_tree().process_frame
	var delete_button: Button = menu._slot_delete_buttons.get(1)
	var main_button: Button = menu._slot_buttons.get(1)
	_check(delete_button != null and delete_button.focus_mode == Control.FOCUS_ALL, "pad_delete_focusable")
	_check(
		delete_button != null
		and main_button != null
		and not delete_button.focus_neighbor_left.is_empty()
		and not delete_button.focus_neighbor_right.is_empty(),
		"pad_delete_neighbor",
	)
	_check(
		menu._slots_duplicate.focus_mode == Control.FOCUS_ALL
		and not menu._slots_duplicate.focus_neighbor_top.is_empty()
		and not menu._slots_cancel.focus_neighbor_bottom.is_empty(),
		"pad_footer_ring",
	)
	_check(
		menu._slots_duplicate.accessibility_name != ""
		and delete_button.accessibility_name != ""
		and main_button.accessibility_name != "",
		"pad_a11y_names",
	)

	# --- i18n: EN and DE differ -------------------------------------------
	var en_delete := str(delete_button.text)
	var en_duplicate := str(menu._slots_duplicate.text)
	var en_confirm := str(menu._i18n.t("base.ui.menu.slots.confirm", {"slot": 1}))
	menu._i18n.set_locale("de")
	menu._refresh_slots_locale()
	await get_tree().process_frame
	var de_delete := str(menu._slot_delete_buttons[1].text)
	var de_duplicate := str(menu._slots_duplicate.text)
	var de_confirm := str(menu._i18n.t("base.ui.menu.slots.confirm", {"slot": 1}))
	menu._i18n.set_locale("en")
	_check(
		not en_delete.is_empty() and not de_delete.is_empty() and en_delete != de_delete,
		"i18n_delete",
	)
	_check(
		not en_duplicate.is_empty()
		and not de_duplicate.is_empty()
		and en_duplicate != de_duplicate,
		"i18n_duplicate",
	)
	_check(
		not en_confirm.is_empty()
		and not de_confirm.is_empty()
		and en_confirm != de_confirm
		and en_confirm.contains("1")
		and de_confirm.contains("1"),
		"i18n_confirm",
	)

	menu._close_slot_picker()
	menu.queue_free()
	await get_tree().process_frame
	_remove_tree(root)


func _check(condition: bool, name: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(name)


func _bytes(path: String) -> PackedByteArray:
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(path)


func _write_text(path: String, text: String) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()
	return true


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		var child := path.path_join(entry)
		if dir.current_is_dir():
			_remove_tree(child)
		else:
			DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)
