extends Node

## Headless contract for real save-slot thumbnails (docs/100 C-17, docs/101).
##
## Runs against an isolated `user://save_thumb_smoke/` campaign root and proves:
##   - two captures of the same source/pose are byte-identical
##   - the capture records the camera pose in the info sidecar
##   - the capture never changes the save bytes or its SHA-256
##   - the main-menu row and the Save As row show the image
##   - a corrupt image falls back to the placeholder row
##   - Repair fills a missing preview for a readable save and skips a corrupt one
##   - Clear thumbnails asks for confirmation, removes real and `.corrupt` files,
##     and the list falls back to placeholders
##
## Prints exactly:
##   SAVE_THUMBS status=ok checks=<n> capture=1 show=1 fallback=1 repair=1 clear=1 stable=1
##
## The save SHA-256 is printed to stderr as `SAVE_THUMBS_SAVE sha256=<hex>` so the
## shell wrapper can compare two independent runs.

const SaveSlots = preload("res://save_slots.gd")
const MainMenuScene = preload("res://main_menu.tscn")
const PauseMenuScene = preload("res://pause_menu.tscn")

const ROOT_NAME := "save_thumb_smoke"
const SAVE_FIXTURE := "{\"format_version\":1,\"fixture\":\"thumb\"}"
const CORRUPT_SAVE := "{not json"
const POSE := {
	"mode": "mayor",
	"position": [12.5, 41.75, -8.25],
	"rotation": [0.125, 0.5, 0.0],
	"fov": 60.0,
}

var _checks := 0
var _failures: PackedStringArray = []
var _smoke_root := ""


func _ready() -> void:
	await _run()
	if _failures.is_empty():
		print((
			"SAVE_THUMBS status=ok checks=%d capture=1 show=1 fallback=1 "
			+ "repair=1 clear=1 stable=1"
		) % _checks)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("SAVE_THUMBS_FAIL %s" % failure)
		print("SAVE_THUMBS status=error checks=%d" % _checks)
		get_tree().quit(1)


func _run() -> void:
	var root := OS.get_user_data_dir().path_join(ROOT_NAME)
	_smoke_root = root
	_remove_tree(root)
	DirAccess.make_dir_recursive_absolute(root.path_join(SaveSlots.SLOT_DIR))

	var save1 := SaveSlots.slot_path(root, 1)
	var save2 := SaveSlots.slot_path(root, 2)
	_check(_write_text(save1, SAVE_FIXTURE), "save1_write")
	_check(_write_text(save2, CORRUPT_SAVE), "corrupt_save_write")
	_check(_write_text(
		SaveSlots.info_path(root, 1),
		JSON.stringify({"population": 4321, "age_days": 9}),
	), "info_write")
	var save_hash_before := SaveSlots._sha256(save1)

	# --- capture: deterministic bytes, pose metadata, untouched save ---------
	var source := _source_image()
	var thumb1 := SaveSlots.thumb_path(root, 1)
	_check(SaveSlots.write_thumbnail(root, 1, source, POSE), "capture_write")
	_check(FileAccess.file_exists(thumb1), "capture_file")
	var captured := SaveSlots.load_thumbnail(thumb1)
	_check(
		captured != null
		and captured.get_width() == SaveSlots.THUMB_WIDTH
		and captured.get_height() == SaveSlots.THUMB_HEIGHT,
		"capture_size",
	)
	var pose: Variant = SaveSlots.read_info(root, 1).get(SaveSlots.THUMB_POSE_KEY, {})
	_check(
		typeof(pose) == TYPE_DICTIONARY
		and str((pose as Dictionary).get("mode", "")) == "mayor"
		and (pose as Dictionary).get("position", []) == POSE["position"],
		"capture_pose",
	)
	var bytes_a := FileAccess.get_file_as_bytes(thumb1)
	_check(SaveSlots.write_thumbnail(root, 1, source, POSE), "capture_again")
	var bytes_b := FileAccess.get_file_as_bytes(thumb1)
	_check(bytes_a == bytes_b and not bytes_a.is_empty(), "capture_stable")
	_check(SaveSlots._sha256(save1) == save_hash_before, "capture_keeps_save")

	# --- show: the picker row and the Save As row both render the image ------
	var menu = MainMenuScene.instantiate()
	menu._slot_root = root
	add_child(menu)
	await get_tree().process_frame
	menu._i18n.set_locale("en")
	menu._refresh_slots_locale()
	menu._open_slot_picker()
	menu._refresh_slot_rows()
	var row1 = menu._slot_rows_box.get_node_or_null("SlotRow1")
	var thumb_node = row1.get_node_or_null("SlotThumb1") if row1 != null else null
	_check(
		thumb_node != null
		and thumb_node.texture != null
		and thumb_node.texture.get_width() == SaveSlots.THUMB_WIDTH,
		"list_shows",
	)

	var pause = PauseMenuScene.instantiate()
	add_child(pause)
	await get_tree().process_frame
	pause.configure(
		null,
		Callable(),
		"res://main_menu.tscn",
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(self, "_pause_slot_states"),
	)
	pause._refresh_save_as_rows()
	_check(
		pause._save_as_rows.size() == 3
		and pause._save_as_rows[0].icon != null,
		"save_as_shows",
	)

	# --- fallback: a corrupt image never breaks the row ----------------------
	_check(_write_bytes(thumb1, "not a png at all".to_utf8_buffer()), "corrupt_thumb_write")
	_check(SaveSlots.load_thumbnail(thumb1) == null, "fallback_loader")
	menu._refresh_slot_rows()
	row1 = menu._slot_rows_box.get_node_or_null("SlotRow1")
	_check(row1 != null and row1.get_node_or_null("SlotThumb1") == null, "fallback_row")

	# --- repair: fills the readable slot and skips the corrupt save -----------
	var corrupt_save_before := FileAccess.get_file_as_bytes(save2)
	menu._slots_repair.pressed.emit()
	row1 = menu._slot_rows_box.get_node_or_null("SlotRow1")
	var row2 = menu._slot_rows_box.get_node_or_null("SlotRow2")
	_check(row1 != null and row1.get_node_or_null("SlotThumb1") != null, "repair_fills")
	_check(
		row2 != null
		and row2.get_node_or_null("SlotThumb2") == null
		and not FileAccess.file_exists(SaveSlots.thumb_path(root, 2)),
		"repair_skips_corrupt",
	)
	_check(
		FileAccess.get_file_as_bytes(save2) == corrupt_save_before,
		"repair_keeps_corrupt_save",
	)

	# --- clear: confirmation first, then every cache file falls back ---------
	_check(SaveSlots.write_thumbnail(root, 1, source, POSE), "clear_seed_thumb")
	_check(
		_write_bytes(
			SaveSlots.thumb_path(root, 2) + SaveSlots.CORRUPT_SUFFIX,
			"quarantine".to_utf8_buffer(),
		),
		"clear_seed_corrupt",
	)
	menu._on_settings_clear_thumbnails()
	_check(
		menu._clear_thumbs_dialog != null
		and not str(menu._clear_thumbs_dialog.dialog_text).is_empty(),
		"clear_confirm",
	)
	_check(
		FileAccess.file_exists(thumb1)
		and FileAccess.file_exists(
			SaveSlots.thumb_path(root, 2) + SaveSlots.CORRUPT_SUFFIX
		),
		"clear_waits",
	)
	menu._clear_thumbs_dialog.confirmed.emit()
	_check(
		not FileAccess.file_exists(thumb1)
		and not FileAccess.file_exists(
			SaveSlots.thumb_path(root, 2) + SaveSlots.CORRUPT_SUFFIX
		),
		"clear_removes",
	)
	row1 = menu._slot_rows_box.get_node_or_null("SlotRow1")
	_check(row1 != null and row1.get_node_or_null("SlotThumb1") == null, "clear_fallback")
	_check(SaveSlots.clear_thumbnails(root) == 0, "clear_idempotent")

	# The save is never part of the cache purge.
	_check(SaveSlots._sha256(save1) == save_hash_before, "clear_keeps_save")

	menu.queue_free()
	pause.queue_free()
	await get_tree().process_frame
	_remove_tree(root)
	printerr("SAVE_THUMBS_SAVE sha256=%s" % save_hash_before)


func _source_image() -> Image:
	var image := Image.create(480, 270, false, Image.FORMAT_RGBA8)
	for y in image.get_height():
		for x in image.get_width():
			image.set_pixel(
				x,
				y,
				Color8((x * 255) / 479, (y * 255) / 269, (x + y) % 256, 255),
			)
	return image


func _check(condition: bool, name: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(name)


func _pause_slot_states() -> Array:
	return [{
		"slot": 1,
		"present": true,
		"name": "Harbor",
		"population": 4321,
		"age_days": 9,
		"thumb_path": SaveSlots.thumb_path(_smoke_root, 1),
	}]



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
