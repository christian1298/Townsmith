extends Node

## Headless contract for save-slot preview repair (docs/97, docs/101).
##
## The pure scan in `save_slots.gd` is exercised against an isolated
## `user://thumb_repair_smoke/` directory:
##
##   slot 1: readable save, missing preview      -> generated
##   slot 2: readable save, corrupt preview      -> regenerated + `.corrupt`
##   slot 3: readable save, valid preview        -> bytes untouched
##
## It then proves determinism (a second scan repairs nothing and leaves every
## byte identical), that a directory with no saves is skipped, and that the
## real picker's **Repair previews** action shows the regenerated rows. Prints:
##
##   THUMB_REPAIR status=ok checks=N slots=3 repaired=2 skipped=1 corrupt=1 stable=1

const SaveSlots = preload("res://save_slots.gd")
const MainMenuScene = preload("res://main_menu.tscn")

const ROOT_NAME := "thumb_repair_smoke"
const UI_ROOT_NAME := "thumb_repair_smoke_ui"
const NO_SAVE_ROOT_NAME := "thumb_repair_smoke_empty"

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	var root := ProjectSettings.globalize_path("user://" + ROOT_NAME)
	var ui_root := ProjectSettings.globalize_path("user://" + UI_ROOT_NAME)
	var empty_root := ProjectSettings.globalize_path("user://" + NO_SAVE_ROOT_NAME)
	for dir in [root, ui_root, empty_root]:
		_remove_tree(dir)
	var slots_dir := root.path_join(SaveSlots.SLOT_DIR)
	DirAccess.make_dir_recursive_absolute(slots_dir)

	var save1 := "{\"format_version\":1,\"fixture\":\"missing\"}"
	var save2 := "{\"format_version\":1,\"fixture\":\"corrupt\"}"
	var save3 := "{\"format_version\":1,\"fixture\":\"valid\"}"
	_check(_write_text(SaveSlots.slot_path(root, 1), save1), "save1_write")
	_check(_write_text(SaveSlots.slot_path(root, 2), save2), "save2_write")
	_check(_write_text(SaveSlots.slot_path(root, 3), save3), "save3_write")
	_check(
		_write_text(
			SaveSlots.info_path(root, 1),
			JSON.stringify({"population": 1234, "age_days": 12}),
		),
		"info1_write",
	)
	_check(
		_write_text(
			SaveSlots.info_path(root, 2),
			JSON.stringify({"population": 987, "age_days": 34}),
		),
		"info2_write",
	)

	var old_corrupt := "not a png at all".to_utf8_buffer()
	_check(_write_bytes(SaveSlots.thumb_path(root, 2), old_corrupt), "corrupt_write")
	var valid_image := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	valid_image.fill(Color(0.2, 0.6, 0.9))
	_check(valid_image.save_png(SaveSlots.thumb_path(root, 3)) == OK, "valid_write")
	var valid_before := FileAccess.get_file_as_bytes(SaveSlots.thumb_path(root, 3))

	var first := SaveSlots.repair_previews(root)
	_check(int(first.get("repaired", -1)) == 2, "repaired")
	_check(int(first.get("skipped", -1)) == 1, "skipped")
	_check(int(first.get("corrupt", -1)) == 1, "corrupt")

	var thumb1 := SaveSlots.thumb_path(root, 1)
	var thumb2 := SaveSlots.thumb_path(root, 2)
	var thumb3 := SaveSlots.thumb_path(root, 3)
	var image1 := Image.load_from_file(thumb1)
	_check(image1 != null and not image1.is_empty(), "missing_generated")
	_check(image1 != null and image1.get_width() == 128 and image1.get_height() == 72, "preview_size")
	_check(image1 != null and image1.get_format() == Image.FORMAT_RGBA8, "preview_format")
	var image2 := Image.load_from_file(thumb2)
	_check(image2 != null and not image2.is_empty(), "corrupt_regenerated")
	var aside := thumb2 + SaveSlots.CORRUPT_SUFFIX
	_check(FileAccess.file_exists(aside), "corrupt_aside")
	_check(FileAccess.get_file_as_bytes(aside) == old_corrupt, "corrupt_bytes")
	_check(FileAccess.get_file_as_bytes(thumb3) == valid_before, "valid_untouched")

	# Same save facts -> same PNG bytes, even through an independent generator
	# call, and a second full scan must not rewrite anything.
	var save_hash := SaveSlots._sha256(SaveSlots.slot_path(root, 1))
	var generated_a := slots_dir.path_join("generated-a.png")
	var generated_b := slots_dir.path_join("generated-b.png")
	var preview_a := SaveSlots.generate_preview(1, 1234, 12, save_hash)
	var preview_b := SaveSlots.generate_preview(1, 1234, 12, save_hash)
	_check(preview_a.save_png(generated_a) == OK, "generated_a")
	_check(preview_b.save_png(generated_b) == OK, "generated_b")
	_check(
		FileAccess.get_file_as_bytes(generated_a) == FileAccess.get_file_as_bytes(generated_b),
		"deterministic_png",
	)
	DirAccess.remove_absolute(generated_a)
	DirAccess.remove_absolute(generated_b)

	var thumb1_before := FileAccess.get_file_as_bytes(thumb1)
	var thumb2_before := FileAccess.get_file_as_bytes(thumb2)
	var second := SaveSlots.repair_previews(root)
	_check(int(second.get("repaired", -1)) == 0, "second_repaired")
	_check(int(second.get("skipped", -1)) == 3, "second_skipped")
	_check(int(second.get("corrupt", -1)) == 0, "second_corrupt")
	_check(FileAccess.get_file_as_bytes(thumb1) == thumb1_before, "second_stable_1")
	_check(FileAccess.get_file_as_bytes(thumb2) == thumb2_before, "second_stable_2")

	var empty := SaveSlots.repair_previews(empty_root)
	_check(int(empty.get("repaired", -1)) == 0, "empty_repaired")
	_check(int(empty.get("skipped", -1)) == 3, "empty_skipped")

	# Picker integration: a fresh missing/corrupt pair, then the real footer
	# action. The status line reports the count and the rows gain previews.
	var ui_slots := ui_root.path_join(SaveSlots.SLOT_DIR)
	DirAccess.make_dir_recursive_absolute(ui_slots)
	_check(_write_text(SaveSlots.slot_path(ui_root, 1), save1), "ui_save1")
	_check(_write_text(SaveSlots.slot_path(ui_root, 2), save2), "ui_save2")
	_write_text(
		SaveSlots.info_path(ui_root, 1),
		JSON.stringify({"population": 50, "age_days": 2}),
	)
	_check(_write_bytes(SaveSlots.thumb_path(ui_root, 2), old_corrupt), "ui_corrupt")
	var ui_save_before := FileAccess.get_file_as_bytes(SaveSlots.slot_path(ui_root, 1))

	var menu = MainMenuScene.instantiate()
	menu._slot_root = ui_root
	add_child(menu)
	menu._i18n.set_locale("en")
	menu._refresh_slots_locale()
	menu._open_slot_picker()
	_check(menu._slots_overlay.visible, "picker_open")
	_check(menu._slots_repair != null, "repair_button")
	_check(
		menu._slots_repair != null and menu._slots_repair.focus_mode == Control.FOCUS_ALL,
		"repair_focusable",
	)
	_check(
		menu._slots_repair != null and not menu._slots_repair.accessibility_name.is_empty(),
		"repair_a11y",
	)
	var en_a11y: String = menu._slots_repair.accessibility_name
	menu._i18n.set_locale("de")
	menu._refresh_slots_locale()
	_check(
		menu._slots_repair.accessibility_name != en_a11y
		and not menu._slots_repair.accessibility_name.contains("!base.ui."),
		"repair_a11y_de",
	)
	menu._i18n.set_locale("en")
	menu._refresh_slots_locale()
	var row1 = menu._slot_rows_box.get_node_or_null("SlotRow1")
	var row2 = menu._slot_rows_box.get_node_or_null("SlotRow2")
	_check(row1 != null and row1.get_node_or_null("SlotThumb1") == null, "missing_before")
	_check(row2 != null and row2.get_node_or_null("SlotThumb2") == null, "corrupt_before")
	menu._slots_repair.pressed.emit()
	_check(
		menu._slots_status_label.visible
		and menu._slots_status_label.text.contains("Repaired 2 previews"),
		"repair_status",
	)
	row1 = menu._slot_rows_box.get_node_or_null("SlotRow1")
	row2 = menu._slot_rows_box.get_node_or_null("SlotRow2")
	_check(row1 != null and row1.get_node_or_null("SlotThumb1") != null, "repaired_row_1")
	_check(row2 != null and row2.get_node_or_null("SlotThumb2") != null, "repaired_row_2")
	_check(
		FileAccess.get_file_as_bytes(SaveSlots.slot_path(ui_root, 1)) == ui_save_before,
		"repair_keeps_save",
	)
	menu.queue_free()

	for dir in [root, ui_root, empty_root]:
		_remove_tree(dir)
	if _failures.is_empty():
		print(
			"THUMB_REPAIR status=ok checks=%d slots=3 repaired=2 skipped=1 corrupt=1 stable=1"
			% _checks
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("THUMB_REPAIR_FAIL %s" % failure)
		print("THUMB_REPAIR status=error checks=%d" % _checks)
		get_tree().quit(1)


func _check(condition: bool, name: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(name)


func _write_text(path: String, text: String) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()
	return true


func _write_bytes(path: String, bytes: PackedByteArray) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(bytes)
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
	var name := dir.get_next()
	while not name.is_empty():
		if name != "." and name != "..":
			var child := path.path_join(name)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)
