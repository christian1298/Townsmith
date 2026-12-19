extends Node

## Headless contract for the main-menu save-slot cards (docs/100, docs/101).
##
## Builds an isolated `user://slot_cards_smoke/` campaign root and drives the
## real picker:
##
##   slot 1: save + name + population/day sidecar + thumbnail   -> full card
##   slot 2: save + `city_name` only                            -> `—` fields
##   slot 3: no files                                           -> Empty card
##
## It proves the card text and the screen-reader name carry the city, day,
## population, and a local save stamp; a missing sidecar value renders as `—`
## (never a fake zero); the thumbnail appears only where a valid PNG exists;
## occupied and empty cards are distinguishable by text; and the card is a
## keyboard/pad focus stop whose activation keeps the existing load hand-off.
##
## Prints exactly:
##   SLOT_CARDS status=ok checks=<n> name=1 day=1 population=1 date=1 thumb=1 empty=1 pad=1

const SaveSlots = preload("res://save_slots.gd")
const MainMenuScene = preload("res://main_menu.tscn")

const ROOT_NAME := "slot_cards_smoke"
## Mirrors `main_menu.gd::MISSING_FIELD`; kept local so the contract asserts
## the rendered character, not the menu's own constant.
const MISSING_FIELD := "—"

var _checks := 0
var _meta_checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	var root := ProjectSettings.globalize_path("user://" + ROOT_NAME)
	_remove_tree(root)
	var slots_dir := root.path_join(SaveSlots.SLOT_DIR)
	DirAccess.make_dir_recursive_absolute(slots_dir)

	var save1 := "{\"format_version\":1,\"fixture\":\"full\"}"
	var save2 := "{\"format_version\":1,\"fixture\":\"sparse\"}"
	_check(_write_text(SaveSlots.slot_path(root, 1), save1), "save1_write")
	_check(_write_text(SaveSlots.slot_path(root, 2), save2), "save2_write")
	_check(
		_write_text(SaveSlots.meta_path(root, 1), JSON.stringify({"name": "Harbor"})),
		"meta1_write",
	)
	_check(
		_write_text(
			SaveSlots.info_path(root, 1),
			JSON.stringify({
				"version": 1,
				"population": 1234,
				"age_days": 12,
				"city_age": "industrial",
				"city_tier": 3,
				"completed_buildings": 42,
				"placement_count": 45,
			}),
		),
		"info1_write",
	)
	# No name sidecar: the city label falls back to the info sidecar. Day and
	# population are absent, so both must render as the missing marker.
	_check(
		_write_text(
			SaveSlots.info_path(root, 2),
			JSON.stringify({"version": 1, "city_name": "Sparse"}),
		),
		"info2_write",
	)
	var thumb := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	thumb.fill(Color(0.2, 0.6, 0.9))
	_check(thumb.save_png(SaveSlots.thumb_path(root, 1)) == OK, "thumb_write")

	# Reader aliases: `day` and `name` are accepted so a save-header writer can
	# extend the sidecar without a new reader.
	var alias_root := root.path_join("alias")
	DirAccess.make_dir_recursive_absolute(alias_root.path_join(SaveSlots.SLOT_DIR))
	_check(
		_write_text(
			SaveSlots.info_path(alias_root, 1),
			JSON.stringify({"day": 34, "name": "Alias"}),
		),
		"alias_write",
	)
	var alias := SaveSlots.read_info(alias_root, 1)
	_check(int(alias.get("age_days", -1)) == 34, "alias_day")
	_check(str(alias.get("city_name", "")) == "Alias", "alias_name")
	# A non-numeric value is absent, not coerced to 0.
	var bad_root := root.path_join("bad")
	DirAccess.make_dir_recursive_absolute(bad_root.path_join(SaveSlots.SLOT_DIR))
	_check(
		_write_text(
			SaveSlots.info_path(bad_root, 1),
			JSON.stringify({"population": "many", "age_days": "old"}),
		),
		"bad_write",
	)
	var bad := SaveSlots.read_info(bad_root, 1)
	_check(not bad.has("population") and not bad.has("age_days"), "bad_dropped")

	# --- additive metadata reader: valid, wrong-type, range, mismatch -------
	var meta_root := root.path_join("meta")
	DirAccess.make_dir_recursive_absolute(meta_root.path_join(SaveSlots.SLOT_DIR))
	_write_text(
		SaveSlots.info_path(meta_root, 1),
		JSON.stringify({
			"city_age": "modern",
			"city_tier": 4,
			"completed_buildings": 7,
			"placement_count": 9,
		}),
	)
	var good_meta := SaveSlots.read_info(meta_root, 1)
	_meta_check(str(good_meta.get("city_age", "")) == "modern", "read_age")
	_meta_check(int(good_meta.get("city_tier", -1)) == 4, "read_tier")
	_meta_check(int(good_meta.get("completed_buildings", -1)) == 7, "read_buildings")
	_meta_check(int(good_meta.get("placement_count", -1)) == 9, "read_placements")
	_write_text(
		SaveSlots.info_path(meta_root, 2),
		JSON.stringify({
			"city_age": 123,
			"city_tier": "three",
			"completed_buildings": "many",
			"placement_count": true,
		}),
	)
	var wrong_meta := SaveSlots.read_info(meta_root, 2)
	_meta_check(
		not wrong_meta.has("city_age")
		and not wrong_meta.has("city_tier")
		and not wrong_meta.has("completed_buildings")
		and not wrong_meta.has("placement_count"),
		"wrong_types_dropped",
	)
	_write_text(
		SaveSlots.info_path(meta_root, 3),
		JSON.stringify({
			"city_age": "lava",
			"city_tier": 1.5,
			"completed_buildings": -1,
			"placement_count": 999999999999,
		}),
	)
	var range_meta := SaveSlots.read_info(meta_root, 3)
	_meta_check(
		not range_meta.has("city_age")
		and not range_meta.has("city_tier")
		and not range_meta.has("completed_buildings")
		and not range_meta.has("placement_count"),
		"range_fraction_dropped",
	)
	_write_text(
		SaveSlots.info_path(meta_root, 1),
		JSON.stringify({"city_age": "wood", "city_tier": 4}),
	)
	var mismatch_meta := SaveSlots.read_info(meta_root, 1)
	_meta_check(
		not mismatch_meta.has("city_age") and not mismatch_meta.has("city_tier"),
		"mismatch_dropped",
	)
	_write_text(SaveSlots.info_path(meta_root, 2), "{not json")
	_meta_check(SaveSlots.read_info(meta_root, 2).is_empty(), "malformed_empty")
	# Atomic merge preserves thumbnail/camera pose and unknown future keys.
	var pose := {
		"mode": "mayor",
		"position": [1.0, 2.0, 3.0],
		"rotation": [0.0, 0.5, 0.0],
		"fov": 60.0,
	}
	_write_text(
		SaveSlots.info_path(meta_root, 1),
		JSON.stringify({
			"thumbnail_pose": pose,
			"future_key": {"kept": true},
			"population": 10,
		}),
	)
	_meta_check(
		SaveSlots.merge_info(meta_root, 1, {
			"city_age": "masonry",
			"city_tier": 2,
			"completed_buildings": 5,
			"placement_count": 6,
		}),
		"merge_ok",
	)
	var merged_raw := SaveSlots.read_info_raw(meta_root, 1)
	var merged_info := SaveSlots.read_info(meta_root, 1)
	_meta_check(
		str(merged_info.get("city_age", "")) == "masonry"
		and int(merged_info.get("city_tier", -1)) == 2
		and int(merged_info.get("completed_buildings", -1)) == 5
		and int(merged_info.get("population", -1)) == 10,
		"merge_added_fields",
	)
	_meta_check(
		merged_raw.get("future_key", {}) == {"kept": true}
		and typeof(merged_raw.get("thumbnail_pose", null)) == TYPE_DICTIONARY
		and merged_raw["thumbnail_pose"].get("position", []) == pose["position"],
		"merge_preserves_unknown_pose",
	)
	_meta_check(
		not FileAccess.file_exists(SaveSlots.info_path(meta_root, 1) + ".tmp"),
		"merge_atomic_clean",
	)

	var menu = MainMenuScene.instantiate()
	menu._slot_root = root
	add_child(menu)
	menu._i18n.set_locale("en")
	menu._refresh_slots_locale()
	menu._open_slot_picker()

	var row1 = menu._slot_rows_box.get_node_or_null("SlotRow1")
	var row2 = menu._slot_rows_box.get_node_or_null("SlotRow2")
	var row3 = menu._slot_rows_box.get_node_or_null("SlotRow3")
	_check(menu._slots_overlay.visible, "picker_open")
	_check(row1 != null and row2 != null and row3 != null, "rows")

	var card1: Button = menu._slot_buttons.get(1)
	var card2: Button = menu._slot_buttons.get(2)
	var card3: Button = menu._slot_buttons.get(3)
	_check(card1 != null and card2 != null and card3 != null, "cards")

	var date1: String = menu._save_date_label(FileAccess.get_modified_time(
		ProjectSettings.globalize_path(SaveSlots.slot_path(root, 1))
	))
	var date2: String = menu._save_date_label(FileAccess.get_modified_time(
		ProjectSettings.globalize_path(SaveSlots.slot_path(root, 2))
	))

	# --- full card: city, day, population, local date -----------------------
	_check(card1.text.contains("Harbor"), "name")
	_check(
		card1.text.contains(menu._i18n.t("base.ui.menu.slots.meta", {
			"population": menu._i18n.format_int(1234),
			"day": menu._i18n.format_int(12),
		})),
		"day_population",
	)
	_check(card1.text.contains(date1) and date1.length() == 16, "date")
	var card1_expected: String = menu._i18n.t("base.ui.menu.slots.a11y.card", {
		"city": "Harbor",
		"day": menu._i18n.format_int(12),
		"population": menu._i18n.format_int(1234),
		"date": date1,
	})
	_check(card1.accessibility_name == card1_expected, "a11y_full")
	_check(card1.accessibility_name.contains("day 12"), "a11y_day")
	_check(card1.accessibility_name.contains("population 1,234"), "a11y_population")
	_check(card1.accessibility_name.contains("saved " + date1), "a11y_date")

	# --- additive city age/tier/building metadata on the full card -----------
	var en_age = menu._i18n.t("base.ui.build_catalog.age.industrial")
	var city_meta_args := {
		"age": en_age,
		"tier": menu._i18n.format_int(3),
		"buildings": menu._i18n.format_int(42),
	}
	var city_meta_expected: String = menu._i18n.t(
		"base.ui.menu.slots.city_meta", city_meta_args)
	_meta_check(card1.text.contains(city_meta_expected), "card_age_tier_buildings")
	_meta_check(card1.text.contains("Industrial") and card1.text.contains("42"), "card_values")
	var details_expected: String = menu._i18n.t(
		"base.ui.menu.slots.a11y.details", city_meta_args)
	_meta_check(
		card1.accessibility_description.contains(details_expected)
		and card1.accessibility_description.contains("Age Industrial")
		and card1.accessibility_description.contains("buildings 42"),
		"a11y_details_full",
	)

	# --- thumbnail present/absent ------------------------------------------
	_check(row1.get_node_or_null("SlotThumb1") != null, "thumb_present")
	_check(row2.get_node_or_null("SlotThumb2") == null, "thumb_absent")
	var thumb_node = row1.get_node_or_null("SlotThumb1") as TextureRect
	_check(
		thumb_node != null
		and thumb_node.texture != null
		and thumb_node.focus_mode == Control.FOCUS_NONE,
		"thumb_not_focusable",
	)

	# --- missing day/population render as `—` -------------------------------
	_check(card2.text.contains("Sparse"), "fallback_name")
	_check(card2.text.contains(MISSING_FIELD), "missing_marker")
	_check(not card2.text.contains("1234"), "missing_no_fake")
	var card2_expected: String = menu._i18n.t("base.ui.menu.slots.a11y.card", {
		"city": "Sparse",
		"day": MISSING_FIELD,
		"population": MISSING_FIELD,
		"date": date2,
	})
	_check(card2.accessibility_name == card2_expected, "a11y_missing")
	_check(card2.accessibility_name.count(MISSING_FIELD) == 2, "a11y_missing_twice")

	# --- legacy info lacking new fields shows `—`, never fake zeros ----------
	var legacy_args := {
		"age": MISSING_FIELD,
		"tier": MISSING_FIELD,
		"buildings": MISSING_FIELD,
	}
	var legacy_meta: String = menu._i18n.t(
		"base.ui.menu.slots.city_meta", legacy_args)
	_meta_check(card2.text.contains(legacy_meta), "legacy_card_dashes")
	_meta_check(card2.text.contains("Age — · Tier — · Buildings —"), "legacy_en_dashes")
	_meta_check(
		card2.accessibility_description.contains(
			menu._i18n.t("base.ui.menu.slots.a11y.details", legacy_args)),
		"legacy_a11y_dashes",
	)
	_meta_check(
		not card2.text.contains("Buildings 0") and not card2.text.contains("Tier 1"),
		"legacy_no_fake_zero",
	)

	# --- occupied vs empty by text -----------------------------------------
	_check(card1.text.contains(menu._i18n.t("base.ui.menu.slots.occupied")), "occupied_text")
	_check(card3.text.contains(menu._i18n.t("base.ui.menu.slots.empty")), "empty_text")
	_check(card3.disabled and not card1.disabled, "empty_disabled")
	_check(
		card3.accessibility_name
		== menu._i18n.t("base.ui.menu.slots.a11y.empty_card", {"slot": 3}),
		"a11y_empty",
	)
	_meta_check(
		card3.text == menu._i18n.t("base.ui.menu.slots.row", {
			"slot": 3,
			"detail": menu._i18n.t("base.ui.menu.slots.empty"),
		})
		and card3.accessibility_description
			== menu._i18n.t("base.ui.menu.slots.a11y.row", {"slot": 3}),
		"empty_unchanged",
	)

	# --- keyboard/pad focus order ------------------------------------------
	var rename1: Button = menu._slot_rename_buttons.get(1)
	var delete1: Button = menu._slot_delete_buttons.get(1)
	_check(card1.focus_mode == Control.FOCUS_ALL, "pad_focusable")
	_check(
		rename1 != null
		and card1.focus_neighbor_right == rename1.get_path()
		and rename1.focus_neighbor_right == delete1.get_path()
		and delete1.focus_neighbor_right == card1.get_path(),
		"pad_row_order",
	)
	_check(
		card1.focus_neighbor_top == menu._slots_sort.get_path()
		and menu._slots_sort.focus_neighbor_bottom == card1.get_path(),
		"pad_sort_entry",
	)
	_check(
		card1.focus_neighbor_bottom == card2.get_path()
		and card2.focus_neighbor_bottom == card3.get_path(),
		"pad_row_down",
	)
	card1.grab_focus()
	_check(get_viewport().gui_get_focus_owner() == card1, "pad_grab_focus")

	# --- activation keeps the existing load path ---------------------------
	menu._smoke_mode = true
	AppState.resume_requested = false
	AppState.set_slot(1)
	card1.pressed.emit()
	_check(
		AppState.selected_slot == 1 and AppState.resume_requested,
		"load_handoff",
	)
	_check(not menu._slots_overlay.visible, "load_closed")
	AppState.resume_requested = false
	AppState.set_slot(1)

	# --- EN/DE strings -----------------------------------------------------
	menu._i18n.set_locale("de")
	menu._refresh_slots_locale()
	var de_card = menu._slot_buttons[1] as Button
	var de_name: String = de_card.accessibility_name
	_check(
		not de_name.is_empty()
		and not de_name.contains("!base.ui.")
		and de_name != card1_expected
		and de_name.contains("Tag"),
		"a11y_de",
	)
	var de_age = menu._i18n.t("base.ui.build_catalog.age.industrial")
	var de_meta_expected: String = menu._i18n.t(
		"base.ui.menu.slots.city_meta", {
			"age": de_age,
			"tier": menu._i18n.format_int(3),
			"buildings": menu._i18n.format_int(42),
		})
	_meta_check(
		de_meta_expected != city_meta_expected
		and de_card.text.contains(de_meta_expected)
		and de_card.text.contains("Stufe")
		and de_card.text.contains("Gebäude")
		and not de_card.text.contains("!base.ui."),
		"i18n_card_de",
	)
	_meta_check(
		de_card.accessibility_description.contains("Zeitalter")
		and de_card.accessibility_description.contains("Stufe")
		and de_card.accessibility_description.contains("Gebäude")
		and not de_card.accessibility_description.contains("!base.ui."),
		"i18n_a11y_de",
	)
	_meta_check(
		(menu._slot_buttons[2] as Button).text.contains(
			menu._i18n.t("base.ui.menu.slots.city_meta", legacy_args)),
		"i18n_legacy_de_dashes",
	)
	menu._i18n.set_locale("en")
	menu._refresh_slots_locale()

	remove_child(menu)
	menu.free()

	# --- sorting stays on age_days/population; new metadata never changes ---
	var sort_root := root.path_join("sort")
	DirAccess.make_dir_recursive_absolute(sort_root.path_join(SaveSlots.SLOT_DIR))
	for slot in [1, 2, 3]:
		_write_text(
			SaveSlots.slot_path(sort_root, slot),
			"{\"format_version\":1,\"fixture\":\"sort%d\"}" % slot,
		)
	_write_text(
		SaveSlots.info_path(sort_root, 1),
		JSON.stringify({
			"population": 100,
			"age_days": 5,
			"city_age": "information",
			"city_tier": 5,
			"completed_buildings": 99,
			"placement_count": 120,
		}),
	)
	_write_text(
		SaveSlots.info_path(sort_root, 2),
		JSON.stringify({
			"population": 10,
			"age_days": 25,
			"city_age": "wood",
			"city_tier": 1,
			"completed_buildings": 1,
			"placement_count": 2,
		}),
	)
	_write_text(
		SaveSlots.info_path(sort_root, 3),
		JSON.stringify({
			"city_age": "modern",
			"city_tier": 4,
			"completed_buildings": 7,
		}),
	)
	var sort_menu = MainMenuScene.instantiate()
	sort_menu._slot_root = sort_root
	add_child(sort_menu)
	sort_menu._i18n.set_locale("en")
	sort_menu._refresh_slots_locale()
	sort_menu._open_slot_picker()
	_meta_check(
		sort_menu._slot_order(
			sort_menu._slot_sort_entries(sort_menu._slot_states(), "age")
		) == [2, 1, 3],
		"sort_age_unchanged",
	)
	_meta_check(
		sort_menu._slot_order(
			sort_menu._slot_sort_entries(sort_menu._slot_states(), "population")
		) == [1, 2, 3],
		"sort_population_unchanged",
	)
	_meta_check(
		sort_menu._slot_order(
			sort_menu._slot_sort_entries(sort_menu._slot_states(), "name")
		) == [1, 2, 3],
		"sort_name_unchanged",
	)
	var sort_card3 = sort_menu._slot_buttons[3] as Button
	_meta_check(
		sort_card3.text.contains("Age Modern · Tier 4 · Buildings 7")
		and sort_card3.text.contains(
			sort_menu._i18n.t("base.ui.menu.slots.meta", {
				"population": MISSING_FIELD,
				"day": MISSING_FIELD,
			}))
		and sort_card3.focus_mode == Control.FOCUS_ALL,
		"metadata_only_card",
	)
	remove_child(sort_menu)
	sort_menu.free()

	_remove_tree(root)

	if _failures.is_empty():
		print(
			"SLOT_CARDS status=ok checks=%d name=1 day=1 population=1 date=1 thumb=1 empty=1 pad=1"
			% _checks
		)
		print(
			(
				"SLOT_METADATA status=ok checks=%d age=1 tier=1 buildings=1 "
				+ "legacy=1 fallback=1 a11y=1 pad=1 i18n=1"
			) % _meta_checks
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("SLOT_CARDS_FAIL %s" % failure)
		print("SLOT_CARDS status=error checks=%d" % _checks)
		print("SLOT_METADATA status=error checks=%d" % _meta_checks)
		get_tree().quit(1)


func _check(condition: bool, name: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(name)


func _meta_check(condition: bool, name: String) -> void:
	_meta_checks += 1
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
