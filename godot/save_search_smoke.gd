extends Node

## Headless contract for the save-slot picker search.
##
## Runs against an isolated `user://save_search_smoke/` root and proves:
##   - `SaveSlots.fold_text` / `matches_query` are case- and diacritic-insensitive
##   - the picker filters rows, keeps the unfiltered model for Duplicate, and
##     shows a localized no-match line instead of a blank list
##   - an empty query shows every slot again
##   - Esc clears the query first and only closes the picker on the second press
##   - search ⇄ sort ⇄ rows ⇄ footer form one reachable focus ring (pad/Tab)
##   - EN and DE labels are present and differ
##   - the four sorts (including the added saved sort) and `name` default
##
## Prints exactly:
##   SAVE_SEARCH status=ok checks=<n> search=1 nomatch=1 fold=1 escape=1 i18n=1 pad=1

const SaveSlots = preload("res://save_slots.gd")
const MenuSettings = preload("res://menu_settings.gd")
const MainMenuScene = preload("res://main_menu.tscn")

const ROOT_NAME := "save_search_smoke"

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	await _run()
	if _failures.is_empty():
		print((
			"SAVE_SEARCH status=ok checks=%d search=1 nomatch=1 fold=1 "
			+ "escape=1 i18n=1 pad=1"
		) % _checks)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("SAVE_SEARCH_FAIL %s" % failure)
		print("SAVE_SEARCH status=error checks=%d" % _checks)
		get_tree().quit(1)


func _run() -> void:
	var root := OS.get_user_data_dir().path_join(ROOT_NAME)
	_remove_tree(root)
	DirAccess.make_dir_recursive_absolute(root.path_join(SaveSlots.SLOT_DIR))

	# --- fold / match: pure helpers, no scene needed -------------------------
	_check(SaveSlots.fold_text("Müller Straße") == "muller strasse", "fold_umlaut_eszett")
	_check(SaveSlots.fold_text("Café Ça") == "cafe ca", "fold_accent")
	_check(SaveSlots.fold_text("Œuvre Æther Ñ") == "oeuvre aether n", "fold_ligature")
	_check(SaveSlots.matches_query(SaveSlots.fold_text("Müllerstadt"), ""), "match_empty_query")
	_check(SaveSlots.matches_query(SaveSlots.fold_text("Müllerstadt"), "muller"), "match_case")
	_check(
		SaveSlots.matches_query(SaveSlots.fold_text("Riverton slot 3"), "3 riv"),
		"match_token_order",
	)
	_check(
		not SaveSlots.matches_query(SaveSlots.fold_text("Riverton"), "riverton zzz"),
		"match_all_tokens",
	)
	_check(
		SaveSlots.search_haystack({"slot": 2, "name": "Grün", "detail": "Riverton"})
		== "grun riverton 2 #2",
		"haystack_parts",
	)

	# --- fixtures: two readable saves with fixed names and stats -------------
	var save_body := "{\"format_version\":1,\"fixture\":\"search\"}"
	_write_text(SaveSlots.slot_path(root, 1), save_body)
	_write_text(SaveSlots.slot_path(root, 2), save_body)
	_write_text(SaveSlots.slot_path(root, 3), save_body)
	_write_text(
		SaveSlots.meta_path(root, 1), JSON.stringify({"name": "Müllerstadt"}))
	_write_text(SaveSlots.meta_path(root, 2), JSON.stringify({"name": "Riverton"}))
	_write_text(SaveSlots.meta_path(root, 3), JSON.stringify({"name": "Hafen"}))
	_write_text(
		SaveSlots.info_path(root, 1), JSON.stringify({"population": 4321, "age_days": 9}))
	_write_text(
		SaveSlots.info_path(root, 2), JSON.stringify({"population": 5000, "age_days": 4}))
	_write_text(
		SaveSlots.info_path(root, 3), JSON.stringify({"population": 10, "age_days": 40}))

	var menu = MainMenuScene.instantiate()
	menu._slot_root = root
	menu._settings_path = root.path_join("settings.cfg")
	add_child(menu)
	await get_tree().process_frame
	menu._i18n.set_locale("en")
	menu._open_slot_picker()

	# --- search: filters rows, keeps the full model, shows no-match ----------
	_check(_row_slots(menu) == [1, 2, 3], "pickup_all_rows")
	_type(menu, "muller")
	_check(_row_slots(menu) == [1], "search_filters")
	_check(menu._slot_all_entries.size() == 3, "search_keeps_model")
	_type(menu, "RIVERTON")
	_check(_row_slots(menu) == [2], "search_case_insensitive")
	_type(menu, "zzz")
	_check(_row_slots(menu).is_empty(), "search_no_rows")
	_check(menu._slots_no_match.visible, "nomatch_visible")
	_check(
		str(menu._slots_no_match.text).contains("zzz")
		and not str(menu._slots_no_match.text).is_empty(),
		"nomatch_text",
	)
	_type(menu, "")
	_check(_row_slots(menu) == [1, 2, 3], "search_cleared_shows_all")
	_check(not menu._slots_no_match.visible, "nomatch_hidden")

	# --- escape: clear first, close second ---------------------------------
	_type(menu, "hafen")
	_check(_row_slots(menu) == [3], "escape_seeded")
	menu._unhandled_input(_cancel_event())
	_check(menu._slots_overlay.visible, "escape_keeps_overlay")
	_check(menu._slot_search_query.is_empty(), "escape_clears_query")
	_check(str(menu._slots_search.text).is_empty(), "escape_clears_field")
	_check(_row_slots(menu) == [1, 2, 3], "escape_restores_rows")
	menu._unhandled_input(_cancel_event())
	_check(not menu._slots_overlay.visible, "escape_closes_when_clean")

	# --- pad / Tab: one ring, search ⇄ sort ⇄ rows ⇄ footer ---------------
	menu._open_slot_picker()
	await get_tree().process_frame
	_check(
		menu._slots_search.focus_mode == Control.FOCUS_ALL
		and menu._slots_search.focus_neighbor_bottom == menu._slots_sort.get_path()
		and menu._slots_sort.focus_neighbor_top == menu._slots_search.get_path()
		and menu._slots_search.focus_neighbor_top == menu._slots_cancel.get_path()
		and menu._slots_cancel.focus_neighbor_bottom == menu._slots_search.get_path(),
		"pad_search_sort_footer",
	)
	var first_row = menu._slot_buttons[int(menu._slot_all_entries[0]["slot"])]
	_check(
		first_row.focus_neighbor_top == menu._slots_sort.get_path()
		and menu._slots_sort.focus_neighbor_bottom == first_row.get_path(),
		"pad_sort_rows",
	)

	# --- sorts: legacy modes untouched, saved mode appended ---------------
	_check(
		MenuSettings.SLOT_SORTS == ["name", "population", "age", "saved"],
		"sorts_unchanged",
	)
	_check(MenuSettings.DEFAULT_SLOT_SORT == "name", "sort_default_unchanged")
	_check(menu._slot_sort == "name" and menu._slots_sort.item_count == 4, "sort_ui")
	menu._on_slot_sort_selected(1)
	_check(_row_slots(menu) == [2, 1, 3], "sort_population_still_works")
	_check(menu._slot_entries.size() == menu._slot_all_entries.size(), "sort_not_filtered")
	menu._on_slot_sort_selected(0)

	# --- i18n: EN and DE are present and differ ----------------------------
	var en_label := str(menu._slots_search_label.text)
	var en_hint := str(menu._slots_search.placeholder_text)
	var en_a11y := str(menu._slots_search.accessibility_name)
	var en_a11y_hint := str(menu._slots_search.accessibility_description)
	_type(menu, "zzz")
	var en_nomatch := str(menu._slots_no_match.text)
	menu._i18n.set_locale("de")
	menu._refresh_slots_locale()
	var de_label := str(menu._slots_search_label.text)
	var de_hint := str(menu._slots_search.placeholder_text)
	var de_a11y := str(menu._slots_search.accessibility_name)
	var de_a11y_hint := str(menu._slots_search.accessibility_description)
	var de_nomatch := str(menu._slots_no_match.text)
	_check(
		not en_label.is_empty() and not de_label.is_empty() and en_label != de_label,
		"i18n_label",
	)
	_check(not en_hint.is_empty() and not de_hint.is_empty() and en_hint != de_hint, "i18n_hint")
	_check(
		not en_a11y.is_empty() and not de_a11y.is_empty() and en_a11y != de_a11y,
		"i18n_a11y",
	)
	_check(
		not en_a11y_hint.is_empty()
		and not de_a11y_hint.is_empty()
		and en_a11y_hint != de_a11y_hint,
		"i18n_a11y_hint",
	)
	_check(
		en_nomatch.contains("zzz")
		and de_nomatch.contains("zzz")
		and en_nomatch != de_nomatch,
		"i18n_nomatch",
	)
	_check(
		not en_label.begins_with("!") and not de_label.begins_with("!"),
		"i18n_keys_present",
	)
	menu._i18n.set_locale("en")

	menu.queue_free()
	await get_tree().process_frame
	_remove_tree(root)


## A LineEdit's `text` setter does not emit `text_changed` (that is user input
## only), so the smoke drives the handler the field is wired to.
func _type(menu, text: String) -> void:
	menu._slots_search.text = text
	menu._on_slot_search_changed(text)


func _cancel_event() -> InputEventAction:
	var event := InputEventAction.new()
	event.action = "ui_cancel"
	event.pressed = true
	return event


## Slot numbers of the rows currently in `SlotRows`, top to bottom.
func _row_slots(menu) -> Array:
	var slots: Array = []
	for child in menu._slot_rows_box.get_children():
		var node_name := str(child.name)
		if not node_name.begins_with("SlotRow"):
			continue
		var suffix := node_name.substr(7)
		if suffix.is_valid_int():
			slots.append(int(suffix))
	return slots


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
