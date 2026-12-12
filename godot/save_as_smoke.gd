extends RefCounted

## Headless contract for the pause-menu **Save As** dialog (docs/97).
##
## Run by `world_placement.tscn` with `--save-as-smoke`. The harness drives the
## same public keyboard/gamepad path the player uses, against the isolated
## `user://world_save_as_smoke/` campaign root. It owns no save logic: the
## dialog calls the world's normal save, sidecar, info, and thumbnail path.
##
## Prints exactly:
##   SAVE_AS status=ok checks=<n> empty=1 occupied=1 confirm=1 cancel=1 focus=1

const SaveSlots = preload("res://save_slots.gd")

var _checks := 0
var _failures: PackedStringArray = []


func run(world) -> void:
	var menu = world.pause_menu
	var i18n = world.i18n
	var root: String = world.world_root
	if menu == null:
		_print_result("menu")
		return
	i18n.set_locale("en")
	if menu.is_open():
		menu.resume()

	# The world store opens on the first successful placement, exactly like a
	# played session; without it every save reports `no_world`.
	var placed: Dictionary = world.core.world_place_blueprint(
		world.SEED, world.blueprint_path, world.FIXTURE_X, world.FIXTURE_Z, 0.0
	)
	_check(bool(placed.get("ok", false)), "world.place")

	# --- row and dialog contract ------------------------------------------
	_check(menu.open(), "menu.open")
	_check(_focus_menu(menu, "save_as"), "row.focus")
	_check(not menu.save_as_text().is_empty(), "row.label")
	var snapshot: Dictionary = menu.accessibility_snapshot()
	var row_a11y := ""
	for entry in snapshot.get("buttons", []):
		var button: Dictionary = entry
		if str(button.get("id", "")) == "save_as":
			row_a11y = str(button.get("name", "")) + "|" + str(button.get("description", ""))
	_check(not row_a11y.strip_edges().is_empty() and not row_a11y.ends_with("|"), "row.a11y")

	_check(menu.handle_key(KEY_ENTER), "dialog.key")
	_check(menu.save_as_open(), "dialog.open")
	_check(menu.save_as_row_count() == 3, "dialog.rows")
	_check(menu.save_as_selected_slot() == 1, "dialog.first_empty")
	_check(menu.save_as_row_text(1).contains("Empty"), "dialog.empty_row")

	# --- empty-slot save: save + name sidecar + thumbnail -------------------
	menu.save_as_set_name("Harbor")
	_check(menu.save_as_focus_control("save"), "dialog.save_focus")
	menu.handle_key(KEY_ENTER)
	_check(not menu.save_as_open(), "empty.closed")
	_check(menu.focused_id() == "save_as", "empty.focus_return")
	_check(menu.save_as_call_count() == 1, "empty.calls")
	var save_path := SaveSlots.slot_path(root, 1)
	var meta_path := SaveSlots.meta_path(root, 1)
	var thumb_path := SaveSlots.thumb_path(root, 1)
	_check(FileAccess.file_exists(save_path), "empty.save_file")
	_check(FileAccess.file_exists(meta_path), "empty.meta_file")
	_check(FileAccess.file_exists(thumb_path), "empty.thumb_file")
	var meta := SaveSlots.read_meta(root, 1)
	_check(str(meta.get("name", "")) == "Harbor", "empty.meta_name")
	_check(int(meta.get("updated_unix", 0)) > 0, "empty.meta_time")
	_check(_is_png(thumb_path), "empty.thumb_png")
	_check(FileAccess.file_exists(SaveSlots.info_path(root, 1)), "empty.info_file")

	# Reopen: the occupied row now carries the name and the population/day line.
	_check(_focus_menu(menu, "save_as"), "row.focus_again")
	menu.handle_key(KEY_ENTER)
	_check(menu.save_as_open(), "reopen.open")
	var occupied_row: String = menu.save_as_row_text(1)
	_check(occupied_row.contains("Harbor"), "occupied.row_name")
	_check(occupied_row.contains("Occupied"), "occupied.row_marker")
	_check(occupied_row.contains("Pop"), "occupied.row_meta")
	_check(menu.save_as_selected_slot() == 2, "occupied.defaults_empty")

	# --- occupied save is refused until the overwrite is confirmed ----------
	var bytes_before := FileAccess.get_file_as_string(save_path)
	var meta_before := FileAccess.get_file_as_string(meta_path)
	menu.save_as_select_slot(1)
	menu.save_as_set_name("Harbor Two")
	_check(menu.save_as_focus_control("save"), "overwrite.save_focus")
	menu.handle_key(KEY_ENTER)
	_check(menu.save_as_confirm_open(), "overwrite.confirm")
	_check(menu.focused_id() == "overwrite_cancel", "overwrite.safe_default")
	_check(FileAccess.get_file_as_string(save_path) == bytes_before, "overwrite.no_save_write")
	_check(FileAccess.get_file_as_string(meta_path) == meta_before, "overwrite.no_meta_write")
	_check(menu.save_as_call_count() == 1, "overwrite.no_call")
	menu.handle_key(KEY_ESCAPE)
	_check(menu.save_as_open() and not menu.save_as_confirm_open(), "overwrite.cancel_stays")
	_check(menu.focused_id() == "save", "overwrite.cancel_focus")
	_check(FileAccess.get_file_as_string(save_path) == bytes_before, "overwrite.cancel_no_write")

	# Confirm the second attempt: Down moves from Cancel to Overwrite.
	menu.handle_key(KEY_ENTER)
	_check(menu.save_as_confirm_open(), "overwrite.confirm_again")
	menu.handle_key(KEY_DOWN)
	_check(menu.focused_id() == "overwrite", "overwrite.confirm_focus")
	menu.handle_key(KEY_ENTER)
	_check(not menu.save_as_open(), "overwrite.closed")
	_check(menu.focused_id() == "save_as", "overwrite.focus_return")
	_check(menu.save_as_call_count() == 2, "overwrite.calls")
	var meta_after := SaveSlots.read_meta(root, 1)
	_check(str(meta_after.get("name", "")) == "Harbor Two", "overwrite.meta_name")

	# --- Cancel and Escape write nothing ------------------------------------
	var slot2_before := _snapshot(root, 2)
	_check(_focus_menu(menu, "save_as"), "cancel.row_focus")
	menu.handle_key(KEY_ENTER)
	menu.save_as_select_slot(2)
	menu.save_as_set_name("Never Written")
	menu.handle_key(KEY_ESCAPE)
	_check(not menu.save_as_open(), "cancel.escape_closed")
	_check(menu.focused_id() == "save_as", "cancel.escape_focus")
	_check(_snapshot(root, 2) == slot2_before, "cancel.escape_no_write")
	_check(_focus_menu(menu, "save_as"), "cancel.row_focus_again")
	menu.handle_key(KEY_ENTER)
	menu.save_as_select_slot(2)
	menu.save_as_set_name("Still Never")
	_check(menu.save_as_focus_control("cancel"), "cancel.button_focus")
	menu.handle_key(KEY_ENTER)
	_check(not menu.save_as_open(), "cancel.button_closed")
	_check(menu.focused_id() == "save_as", "cancel.button_focus_return")
	_check(_snapshot(root, 2) == slot2_before, "cancel.button_no_write")
	_check(menu.save_as_call_count() == 2, "cancel.no_calls")

	# --- pad-only save ------------------------------------------------------
	if not menu.is_open():
		menu.open()
	_check(_focus_menu_joy(menu, "save_as"), "pad.row_focus")
	_check(menu.handle_joy_button(JOY_BUTTON_A), "pad.open")
	_check(menu.save_as_open(), "pad.dialog")
	for _step in range(8):
		if menu.focused_id() == "save":
			break
		menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN)
	_check(menu.focused_id() == "save", "pad.save_focus")
	var pad_slot: int = menu.save_as_selected_slot()
	_check(menu.handle_joy_button(JOY_BUTTON_A), "pad.activate")
	_check(not menu.save_as_open(), "pad.closed")
	_check(menu.focused_id() == "save_as", "pad.focus_return")
	_check(FileAccess.file_exists(SaveSlots.slot_path(root, pad_slot)), "pad.save_file")
	var pad_meta := SaveSlots.read_meta(root, pad_slot)
	_check(int(pad_meta.get("updated_unix", 0)) > 0, "pad.meta")
	if menu.is_open():
		menu.resume()

	_print_result("")


func _focus_menu(menu, id: String) -> bool:
	for _step in range(24):
		if menu.focused_id() == id:
			return true
		menu.handle_key(KEY_DOWN)
	return false


func _focus_menu_joy(menu, id: String) -> bool:
	for _step in range(24):
		if menu.focused_id() == id:
			return true
		menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN)
	return false


## Existence, size, and modification time for every file a slot can own. Cancel
## must leave this dictionary identical.
func _snapshot(root: String, slot: int) -> String:
	var parts := PackedStringArray()
	for path in [
		SaveSlots.slot_path(root, slot),
		SaveSlots.meta_path(root, slot),
		SaveSlots.info_path(root, slot),
		SaveSlots.thumb_path(root, slot),
	]:
		if not FileAccess.file_exists(path):
			parts.append("%s=-" % path)
			continue
		parts.append("%s=%d/%d" % [
			path,
			SaveSlots.file_size(path),
			FileAccess.get_modified_time(path),
		])
	return "|".join(parts)


func _is_png(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var bytes := FileAccess.get_file_as_bytes(path)
	var magic := PackedByteArray([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
	return bytes.size() > magic.size() and bytes.slice(0, magic.size()) == magic


func _check(condition: bool, name: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(name)


func _print_result(problem: String) -> void:
	if problem.is_empty() and _failures.is_empty():
		print("SAVE_AS status=ok checks=%d empty=1 occupied=1 confirm=1 cancel=1 focus=1" % _checks)
		get_tree_quit(0)
		return
	var detail := problem if not problem.is_empty() else ",".join(_failures)
	printerr("SAVE_AS_FAIL %s" % detail)
	print("SAVE_AS status=error checks=%d problems=%s" % [_checks, detail])
	get_tree_quit(1)


func get_tree_quit(code: int) -> void:
	# The harness receives the world node; a RefCounted has no tree. The world
	# injects itself via `run`, so quit through the main loop singleton.
	var tree := Engine.get_main_loop()
	if tree is SceneTree:
		(tree as SceneTree).quit(code)
