extends Node

## Headless contract for deterministic photo-gallery sort modes
## (Newest default, Oldest, Name A-Z) layered on the existing read-only gallery.
##
## Prints:
##   PHOTO_GALLERY_SORT status=ok checks=<n> newest=1 oldest=1 name=1 cap=1 corrupt=1 focus=1 keys=1 pad=1 slideshow=1 delete=1 cache=1 empty=1 writes=1 i18n=1 reduced=1

const PhotoGallery = preload("res://photo_gallery.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")
const WorldScene = preload("res://world_placement.tscn")

const SORT_DIR := "user://photo_gallery_sort_smoke"
const REUSE_DIR := "user://photo_gallery_sort_reuse"
const EMPTY_DIR := "user://photo_gallery_sort_empty"
const SHOT_DIR := "user://screenshots"
const SORT_KEYS := [
	"base.ui.photo.gallery.count_sorted",
	"base.ui.photo.gallery.sort.button",
	"base.ui.photo.gallery.sort.newest",
	"base.ui.photo.gallery.sort.oldest",
	"base.ui.photo.gallery.sort.name",
	"base.ui.photo.gallery.sort.a11y",
	"base.ui.photo.gallery.sort.a11y_desc",
	"base.ui.photo.gallery.sort.announce",
]

var _checks := 0
var _failures: PackedStringArray = []
var _groups := {
	"newest": true, "oldest": true, "name": true, "cap": true,
	"corrupt": true, "focus": true, "keys": true, "pad": true,
	"slideshow": true, "delete": true, "cache": true, "empty": true,
	"writes": true, "i18n": true, "reduced": true,
}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()
	_report()


func _check(group, condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
		if group is Array:
			for item in group:
				_groups[str(item)] = false
		else:
			_groups[str(group)] = false
	return condition


func _report() -> void:
	if not _failures.is_empty():
		printerr("PHOTO_GALLERY_SORT_FAIL " + ", ".join(_failures))
		print("PHOTO_GALLERY_SORT status=error checks=%d problem=%s" % [
			_checks, _failures[0],
		])
		get_tree().quit(1)
		return
	var values: Array = [_checks]
	for key in [
		"newest", "oldest", "name", "cap", "corrupt", "focus", "keys",
		"pad", "slideshow", "delete", "cache", "empty", "writes", "i18n",
		"reduced",
	]:
		values.append(int(_groups[key]))
	print(
		"PHOTO_GALLERY_SORT status=ok checks=%d newest=%d oldest=%d name=%d cap=%d corrupt=%d focus=%d keys=%d pad=%d slideshow=%d delete=%d cache=%d empty=%d writes=%d i18n=%d reduced=%d"
		% values
	)
	get_tree().quit(0)


func _run() -> void:
	MenuSettings.apply_reduced_motion(true)
	_check("reduced", bool(MenuSettings.reduced_motion), "reduced.flag")
	await _run_main_sort_and_cap()
	await _run_reuse_focus_slideshow_delete()
	await _run_empty()
	await _run_world_keys_and_pad()


func _main_newest_expected() -> Array:
	var names: Array = []
	names.append(_city_name(25))
	names.append(_city_name(24))
	names.append(_city_name(23))
	names.append(_city_collision(22, 10))
	names.append(_city_collision(22, 2))
	names.append(_city_name(22))
	names.append("alpha-1-100-20260101-000021.png")
	names.append("Alpha-1-100-20260101-000021.png")
	for stamp in range(20, 4, -1):
		names.append(_city_name(stamp))
	return names


func _main_oldest_expected() -> Array:
	var names: Array = []
	for stamp in range(5, 21):
		names.append(_city_name(stamp))
	names.append("Alpha-1-100-20260101-000021.png")
	names.append("alpha-1-100-20260101-000021.png")
	names.append(_city_name(22))
	names.append(_city_collision(22, 2))
	names.append(_city_collision(22, 10))
	names.append(_city_name(23))
	names.append(_city_name(24))
	names.append(_city_name(25))
	return names


func _main_name_expected() -> Array:
	var names: Array = [
		"Alpha-1-100-20260101-000021.png",
		"alpha-1-100-20260101-000021.png",
	]
	for stamp in range(5, 21):
		names.append(_city_name(stamp))
	names.append(_city_collision(22, 10))
	names.append(_city_collision(22, 2))
	names.append(_city_name(22))
	names.append(_city_name(23))
	names.append(_city_name(24))
	names.append(_city_name(25))
	return names


func _city_name(stamp: int) -> String:
	return "city-1-100-20260101-0000%02d.png" % stamp


func _city_collision(stamp: int, sequence: int) -> String:
	return "city-1-100-20260101-0000%02d-%d.png" % [stamp, sequence]


func _run_main_sort_and_cap() -> void:
	_remove_dir(SORT_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SORT_DIR))
	var mtime := "203001010000"
	for stamp in range(1, 5):
		_write_fixture(SORT_DIR, "Aaa-old-1-100-20260101-0000%02d.png" % stamp, stamp, mtime)
	for stamp in range(5, 21):
		_write_fixture(SORT_DIR, _city_name(stamp), stamp, mtime)
	_write_fixture(SORT_DIR, "Alpha-1-100-20260101-000021.png", 21, mtime)
	_write_fixture(SORT_DIR, "alpha-1-100-20260101-000021.png", 22, mtime)
	for stamp in range(22, 26):
		_write_fixture(SORT_DIR, _city_name(stamp), stamp, mtime)
	_write_fixture(SORT_DIR, _city_collision(22, 2), 31, mtime)
	_write_fixture(SORT_DIR, _city_collision(22, 10), 32, mtime)
	_write_text(SORT_DIR.path_join(_city_name(99)), "not a png")
	var files_before := _snapshot_files(SORT_DIR)
	var en = WorldI18n.new("en")
	var gallery = PhotoGallery.new()
	gallery.setup(self, en, SORT_DIR)
	await get_tree().process_frame
	var cache0: Dictionary = gallery.cache_snapshot()
	var opened: bool = gallery.open()
	var cache1: Dictionary = gallery.cache_snapshot()
	_check("newest", opened and gallery.visible_count() == 24 \
		and gallery.corrupt_count() == 1 \
		and gallery.sort_mode() == PhotoGallery.SORT_NEWEST, "newest.open")
	_check("newest", _names(gallery) == _main_newest_expected(), "newest.order")
	_check(["newest", "cap"], gallery.visible_count() == 24 \
		and _names(gallery) == _main_newest_expected(), "cap.newest24_candidate")
	_check("corrupt", gallery.corrupt_count() == 1 \
		and not _names(gallery).has(_city_name(99)) \
		and not _names(gallery).has("Aaa-old-1-100-20260101-000001.png"), "corrupt.skip")
	_check("newest", gallery.selected_name() == _main_newest_expected()[0] \
		and gallery.focused_index() == 0 \
		and gallery.focused_button() != null \
		and gallery.focused_button().has_focus(), "newest.selection")
	_check("newest", gallery.snapshot().get("count_text", "") \
		== en.t("base.ui.photo.gallery.count", {"count": 24}), "newest.count_label")
	_check("cache", _delta(cache0, cache1, "decodes") == 28 \
		and _delta(cache0, cache1, "misses") == 29 \
		and _delta(cache0, cache1, "hits") == 0 \
		and int(cache1["entries"]) == 24 \
		and not _snapshot_has_path(cache1, SORT_DIR.path_join(_city_name(99))) \
		and not _snapshot_has_path(cache1, SORT_DIR.path_join("Aaa-old-1-100-20260101-000001.png")), \
		"cap.cache_newest24")

	var sort_button: Button = gallery.sort_button()
	_check(["focus", "newest"], sort_button != null \
		and sort_button.focus_mode == Control.FOCUS_ALL \
		and sort_button.visible and bool(gallery.snapshot().get("sort_visible", false)) \
		and gallery.focus_ring_style_ok(), "focus.sort_control")
	_check(["focus", "newest"], gallery.sort_label_text() == en.t(
		"base.ui.photo.gallery.sort.button",
		{"mode": en.t("base.ui.photo.gallery.sort.newest")}
	), "newest.sort_label")
	_check("i18n", str(sort_button.accessibility_name).length() <= 120 \
		and str(sort_button.accessibility_name) == en.t(
			"base.ui.photo.gallery.sort.a11y",
			{"mode": en.t("base.ui.photo.gallery.sort.newest")}
		) \
		and not str(sort_button.accessibility_name).is_empty() \
		and not str(sort_button.accessibility_description).is_empty() \
		and str(sort_button.accessibility_description).length() <= 120, "i18n.sort_a11y")

	var cache_before_sort := gallery.cache_snapshot()
	var changed_oldest: bool = gallery.set_sort_mode("oldest")
	var cache_after_oldest: Dictionary = gallery.cache_snapshot()
	_check("oldest", changed_oldest and gallery.sort_mode() == PhotoGallery.SORT_OLDEST, "oldest.set")
	_check("oldest", _names(gallery) == _main_oldest_expected(), "oldest.order")
	_check(["oldest", "focus"], gallery.selected_name() == _main_newest_expected()[0] \
		and gallery.focused_index() == 23 \
		and gallery.focused_button() != null \
		and gallery.focused_button().has_focus(), "oldest.selection_preserved")
	_check(["oldest", "newest"], gallery.sort_label_text() == en.t(
		"base.ui.photo.gallery.sort.button",
		{"mode": en.t("base.ui.photo.gallery.sort.oldest")}
	) and gallery.snapshot().get("count_text", "") == en.t(
		"base.ui.photo.gallery.count_sorted", {"count": 24, "mode": en.t("base.ui.photo.gallery.sort.oldest")}
	), "oldest.labels")
	_check("cache", _snapshot_equal(cache_before_sort, cache_after_oldest), "cache.oldest_no_decode")
	_check("i18n", gallery.live_region().text == en.t(
		"base.ui.photo.gallery.sort.announce",
		{"mode": en.t("base.ui.photo.gallery.sort.oldest"), "count": 24}
	) and gallery.live_region().text.length() <= 120, "oldest.announce")

	gallery.set_sort_mode("name", false)
	var cache_after_name: Dictionary = gallery.cache_snapshot()
	_check("name", gallery.sort_mode() == PhotoGallery.SORT_NAME \
		and _names(gallery) == _main_name_expected(), "name.order")
	_check(["name", "cap"], gallery._entries.size() == 24 \
		and not _names(gallery).has("Aaa-old-1-100-20260101-000001.png"), "cap.name_newest24_only")
	_check(["name", "focus"], gallery.focused_index() == 23 \
		and gallery.selected_name() == _main_newest_expected()[0] \
		and gallery.focused_button() != null \
		and gallery.focused_button().has_focus(), "name.selection_preserved")
	_check("cache", _snapshot_equal(cache_before_sort, cache_after_name), "cache.name_no_decode")
	_check("name", not gallery.set_sort_mode("bogus") and gallery.sort_mode() == PhotoGallery.SORT_NAME, "name.reject_unknown")
	_check("writes", _snapshot_files(SORT_DIR) == files_before, "writes.sort_only")
	gallery.close()

	# Reopen resets the session sort mode to Newest and reuses cached textures.
	var cache_reopen_a: Dictionary = gallery.cache_snapshot()
	gallery.open()
	var cache_reopen_b: Dictionary = gallery.cache_snapshot()
	_check(["newest", "focus"], gallery.sort_mode() == PhotoGallery.SORT_NEWEST \
		and _names(gallery) == _main_newest_expected() \
		and gallery.selected_name() == _main_newest_expected()[0] \
		and gallery.focused_index() == 0 \
		and gallery.focused_button().has_focus(), "newest.reopen_reset")
	_check("cache", _delta(cache_reopen_a, cache_reopen_b, "hits") == 24 \
		and _delta(cache_reopen_a, cache_reopen_b, "misses") == 5 \
		and _delta(cache_reopen_a, cache_reopen_b, "decodes") == 0 \
		and _delta(cache_reopen_a, cache_reopen_b, "disk_hits") == 4 \
		and int(cache_reopen_b["entries"]) == 24, "cache.reopen_newest24")
	gallery.close()

	# EN/DE copy is distinct, placeholders match, and pseudo stays <= 120.
	var german = WorldI18n.new("de")
	var de_gallery = PhotoGallery.new()
	de_gallery.setup(self, german, SORT_DIR)
	await get_tree().process_frame
	var de_open: bool = de_gallery.open()
	_check("i18n", de_open and de_gallery.sort_label_text() == german.t(
		"base.ui.photo.gallery.sort.button",
		{"mode": german.t("base.ui.photo.gallery.sort.newest")}
	) and de_gallery.sort_label_text() != gallery.sort_label_text(), "i18n.de_label")
	de_gallery.set_sort_mode("oldest", false)
	_check("i18n", de_gallery.sort_label_text() == german.t(
		"base.ui.photo.gallery.sort.button",
		{"mode": german.t("base.ui.photo.gallery.sort.oldest")}
	) and str(de_gallery.sort_button().accessibility_name).length() <= 120 \
		and str(de_gallery.sort_button().accessibility_description).length() <= 120, "i18n.de_a11y")
	de_gallery.set_sort_mode("oldest") # no-op; announce
	de_gallery.cycle_sort(1, true) # oldest -> name announce
	_check("i18n", de_gallery.live_region().text == german.t(
		"base.ui.photo.gallery.sort.announce",
		{"mode": german.t("base.ui.photo.gallery.sort.name"), "count": 24}
	) and de_gallery.live_region().text.length() <= 120, "i18n.de_announce")
	var keys_ok := true
	for key in SORT_KEYS:
		var template_en: String = en.raw(key, "en")
		var template_de: String = german.raw(key, "de")
		if template_en.is_empty() or template_de.is_empty() or template_en == template_de:
			keys_ok = false
			continue
		var en_placeholders := _placeholders(template_en)
		var de_placeholders := _placeholders(template_de)
		if en_placeholders != de_placeholders:
			keys_ok = false
		var params := {"count": 24, "mode": "X"}
		var text_en: String = en.t(key, params)
		var text_de: String = german.t(key, params)
		if text_en.is_empty() or text_de.is_empty() or text_en == text_de \
				or text_en.contains("!") or text_de.contains("!"):
			keys_ok = false
		for template in [template_en, template_de]:
			var pseudo_len := maxi(template.length() + 2, int(ceil(float(template.length()) * 1.3)))
			if pseudo_len > 120:
				keys_ok = false
	_check("i18n", keys_ok, "i18n.keys_bounds")
	de_gallery.dispose()
	gallery.dispose()
	_remove_dir(SORT_DIR)


func _reuse_newest_expected() -> Array:
	return [
		"alpha-1-100-20260102-000004.png",
		"charlie-1-100-20260102-000003.png",
		"charlie-1-100-20260102-000003-2.png",
		"bravo-1-100-20260102-000002.png",
		"delta-1-100-20260102-000001.png",
	]


func _reuse_oldest_expected() -> Array:
	return [
		"delta-1-100-20260102-000001.png",
		"bravo-1-100-20260102-000002.png",
		"charlie-1-100-20260102-000003-2.png",
		"charlie-1-100-20260102-000003.png",
		"alpha-1-100-20260102-000004.png",
	]


func _reuse_name_expected() -> Array:
	return [
		"alpha-1-100-20260102-000004.png",
		"bravo-1-100-20260102-000002.png",
		"charlie-1-100-20260102-000003-2.png",
		"charlie-1-100-20260102-000003.png",
		"delta-1-100-20260102-000001.png",
	]


func _run_reuse_focus_slideshow_delete() -> void:
	_remove_dir(REUSE_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(REUSE_DIR))
	_write_fixture(REUSE_DIR, "alpha-1-100-20260102-000004.png", 1, "203001010000")
	_write_fixture(REUSE_DIR, "bravo-1-100-20260102-000002.png", 2, "203001010000")
	_write_fixture(REUSE_DIR, "charlie-1-100-20260102-000003.png", 3, "203001010010")
	_write_fixture(REUSE_DIR, "charlie-1-100-20260102-000003-2.png", 4, "203001010005")
	_write_fixture(REUSE_DIR, "delta-1-100-20260102-000001.png", 5, "203001010000")
	var files_before := _snapshot_files(REUSE_DIR)
	var en = WorldI18n.new("en")
	var gallery = PhotoGallery.new()
	gallery.setup(self, en, REUSE_DIR)
	await get_tree().process_frame
	var c0: Dictionary = gallery.cache_snapshot()
	var opened: bool = gallery.open()
	var c1: Dictionary = gallery.cache_snapshot()
	_check(["newest", "cache"], opened and gallery.visible_count() == 5 \
		and gallery.corrupt_count() == 0 \
		and gallery.sort_mode() == PhotoGallery.SORT_NEWEST \
		and _names(gallery) == _reuse_newest_expected() \
		and _delta(c0, c1, "decodes") == 5 \
		and int(c1["entries"]) == 5, "reuse.open_newest_mtime")
	_check("reduced", gallery.sort_mode() == PhotoGallery.SORT_NEWEST \
		and _names(gallery) == _reuse_newest_expected(), "reduced.immediate")
	var first_texture_id: int = gallery.focused_button().icon.get_instance_id()
	_check("focus", gallery.focused_index() == 0 \
		and gallery.focused_button().has_focus() \
		and gallery.focus_ring_style_ok(), "focus.initial_grid")
	_check(["focus", "keys"], gallery.cycle_focus(1) == "sort" \
		and gallery.sort_focused() \
		and gallery.sort_button().has_focus() \
		and gallery.focus_area() == "sort", "focus.tab_to_sort")

	var cache_before := gallery.cache_snapshot()
	var ann := gallery.announce_count()
	var activated: bool = gallery.activate()
	var cache_after := gallery.cache_snapshot()
	_check(["focus", "keys", "oldest"], activated \
		and gallery.sort_mode() == PhotoGallery.SORT_OLDEST \
		and _names(gallery) == _reuse_oldest_expected() \
		and gallery.selected_name() == "alpha-1-100-20260102-000004.png" \
		and gallery.focused_index() == 4 \
		and gallery.sort_focused() \
		and gallery.sort_button().has_focus(), "keys.enter_cycles_oldest")
	_check("focus", gallery.live_region().text == en.t(
		"base.ui.photo.gallery.sort.announce",
		{"mode": en.t("base.ui.photo.gallery.sort.oldest"), "count": 5}
	) and gallery.announce_count() == ann + 1 \
		and gallery.live_region().text.length() <= 120, "oldest.announce_bounded")
	_check("cache", _snapshot_equal(cache_before, cache_after), "cache.sort_no_decode")

	ann = gallery.announce_count()
	_check(["focus", "keys", "name"], gallery.cycle_sort(1) \
		and gallery.sort_mode() == PhotoGallery.SORT_NAME \
		and _names(gallery) == _reuse_name_expected() \
		and gallery.selected_name() == "alpha-1-100-20260102-000004.png" \
		and gallery.focused_index() == 0 \
		and gallery.live_region().text == en.t(
			"base.ui.photo.gallery.sort.announce",
			{"mode": en.t("base.ui.photo.gallery.sort.name"), "count": 5}
		) and gallery.announce_count() == ann + 1, "keys.right_cycles_name")
	ann = gallery.announce_count()
	_check("keys", gallery.cycle_sort(-1) \
		and gallery.sort_mode() == PhotoGallery.SORT_OLDEST \
		and _names(gallery) == _reuse_oldest_expected() \
		and gallery.announce_count() == ann + 1, "keys.left_cycles_back")
	_check("keys", gallery.cycle_sort(1) == PhotoGallery.SORT_NAME \
		and gallery.cycle_sort(1) == PhotoGallery.SORT_NEWEST \
		and _names(gallery) == _reuse_newest_expected(), "keys.cycle_wrap")
	_check("cache", _snapshot_equal(cache_before, gallery.cache_snapshot()), "cache.cycle_no_decode")
	_check(["focus", "keys"], gallery.cycle_focus(1) == "copy_path" \
		and gallery.copy_path_focused() \
		and gallery.copy_path_button().has_focus() \
		and gallery.focus_area() == "copy_path" \
		and gallery.cycle_focus(1) == "copy_metadata" \
		and gallery.copy_metadata_focused() \
		and gallery.copy_metadata_button().has_focus() \
		and gallery.focus_area() == "copy_metadata" \
		and gallery.cycle_focus(1) == "export_tsv" \
		and gallery.export_tsv_focused() \
		and gallery.export_tsv_button().has_focus() \
		and gallery.focus_area() == "export_tsv", "keys.tab_to_copy_path")
	_check(["focus", "keys"], gallery.cycle_focus(1) == "delete_all" \
		and gallery.delete_all_focused() \
		and gallery.delete_all_button().has_focus() \
		and gallery.focus_area() == "delete_all", "keys.tab_to_delete_all")
	_check(["focus", "keys"], gallery.cycle_focus(1) == "grid" \
		and not gallery.sort_focused() \
		and not gallery.delete_all_focused() \
		and gallery.focused_button().has_focus(), "keys.tab_back_grid")
	_check("focus", gallery.focus_sort() and gallery.sort_focused() \
		and gallery.sort_button().has_focus() \
		and gallery.focus_copy_path() and gallery.copy_path_focused() \
		and gallery.copy_path_button().has_focus() \
		and gallery.focus_copy_metadata() and gallery.copy_metadata_focused() \
		and gallery.copy_metadata_button().has_focus() \
		and gallery.focus_export_tsv() and gallery.export_tsv_focused() \
		and gallery.export_tsv_button().has_focus() \
		and gallery.focus_delete_all() and gallery.delete_all_focused() \
		and gallery.delete_all_button().has_focus() \
		and gallery.focus_grid() and gallery.focused_button().has_focus(), "focus.ring_toggle")
	_check("writes", _snapshot_files(REUSE_DIR) == files_before, "writes.sort_noop")

	# Reopen resets to Newest and reuses all 5 cached thumbnails, zero decodes.
	gallery.close()
	var c_reopen_a: Dictionary = gallery.cache_snapshot()
	gallery.open()
	var c_reopen_b: Dictionary = gallery.cache_snapshot()
	_check(["newest", "cache"], gallery.sort_mode() == PhotoGallery.SORT_NEWEST \
		and _names(gallery) == _reuse_newest_expected() \
		and gallery.focused_index() == 0 \
		and gallery.focused_button().icon.get_instance_id() == first_texture_id \
		and _delta(c_reopen_a, c_reopen_b, "hits") == 5 \
		and _delta(c_reopen_a, c_reopen_b, "decodes") == 0 \
		and _delta(c_reopen_a, c_reopen_b, "misses") == 0, "cache.reopen_zero_decode")

	# Sorted slideshow: Oldest step/wrap/Home/End follows the sorted list.
	gallery.set_sort_mode("oldest", false)
	var c_slideshow_a: Dictionary = gallery.cache_snapshot()
	var selected_before_preview := gallery.selected_name()
	_check("slideshow", selected_before_preview == "alpha-1-100-20260102-000004.png" \
		and gallery.focused_index() == 4, "slideshow.oldest_selection")
	var preview_open: bool = gallery.preview()
	_check(["slideshow", "focus"], preview_open \
		and gallery.preview_visible() and gallery.preview_index() == 4 \
		and gallery.preview_name() == "alpha-1-100-20260102-000004.png" \
		and gallery.focused_index() == 4 \
		and gallery.preview_close_button().has_focus(), "slideshow.preview_open")
	_check("slideshow", gallery.preview_step(-1) \
		and gallery.preview_index() == 3 \
		and gallery.selected_name() == "charlie-1-100-20260102-000003.png", "slideshow.oldest_prev")
	_check("slideshow", gallery.preview_step(-1) \
		and gallery.preview_index() == 2 \
		and gallery.preview_name() == "charlie-1-100-20260102-000003-2.png", "slideshow.oldest_prev2")
	_check("slideshow", gallery.preview_step(-1) and gallery.preview_step(-1) \
		and gallery.preview_index() == 0 \
		and gallery.preview_name() == "delta-1-100-20260102-000001.png", "slideshow.oldest_to_first")
	_check("slideshow", gallery.preview_step(-1) \
		and gallery.preview_index() == 4 \
		and gallery.preview_name() == "alpha-1-100-20260102-000004.png", "slideshow.oldest_wrap_prev")
	_check("slideshow", gallery.preview_step(1) \
		and gallery.preview_index() == 0 \
		and gallery.preview_name() == "delta-1-100-20260102-000001.png", "slideshow.oldest_wrap_next")
	_check("slideshow", gallery.preview_first() and gallery.preview_index() == 0 \
		and gallery.preview_last() and gallery.preview_index() == 4 \
		and gallery.preview_name() == "alpha-1-100-20260102-000004.png", "slideshow.oldest_home_end")
	_check("cache", _snapshot_equal(c_slideshow_a, gallery.cache_snapshot()), "cache.slideshow_static")
	_check("writes", _snapshot_files(REUSE_DIR) == files_before, "writes.slideshow_noop")

	# Name order slideshow step/wrap as well.
	_check("slideshow", gallery.back() == "preview" and not gallery.preview_visible() \
		and gallery.focused_index() == 4, "slideshow.close_oldest")
	gallery.set_sort_mode("name", false)
	_check("slideshow", gallery.selected_name() == "alpha-1-100-20260102-000004.png" \
		and gallery.focused_index() == 0 and gallery.preview(), "slideshow.name_open")
	_check("slideshow", gallery.preview_step(1) \
		and gallery.preview_index() == 1 \
		and gallery.preview_name() == "bravo-1-100-20260102-000002.png" \
		and gallery.focused_index() == 1, "slideshow.name_next")
	_check("slideshow", gallery.preview_last() \
		and gallery.preview_index() == 4 \
		and gallery.preview_name() == "delta-1-100-20260102-000001.png", "slideshow.name_end")
	_check("slideshow", gallery.preview_step(1) \
		and gallery.preview_index() == 0 \
		and gallery.preview_name() == "alpha-1-100-20260102-000004.png", "slideshow.name_wrap")
	_check("cache", _snapshot_equal(c_slideshow_a, gallery.cache_snapshot()), "cache.slideshow_name_static")

	# Preview delete on the last sorted entry keeps the preview on its neighbor.
	gallery.set_sort_mode("oldest", false)
	_check("delete", gallery.selected_name() == "alpha-1-100-20260102-000004.png" \
		and gallery.preview_index() == 4, "delete.fixture_selection")
	var c_del_a: Dictionary = gallery.cache_snapshot()
	var alpha_path := REUSE_DIR.path_join("alpha-1-100-20260102-000004.png")
	_check("delete", gallery.request_delete() and gallery.confirm_focus() == "cancel" \
		and gallery.cancel_button().has_focus(), "delete.ask_cancel_default")
	gallery.focus_confirm(1)
	var deleted_preview: bool = gallery.activate()
	var c_del_b: Dictionary = gallery.cache_snapshot()
	_check("delete", deleted_preview \
		and not FileAccess.file_exists(ProjectSettings.globalize_path(alpha_path)) \
		and gallery.last_deleted() == "alpha-1-100-20260102-000004.png" \
		and gallery.visible_count() == 4 \
		and gallery.sort_mode() == PhotoGallery.SORT_OLDEST \
		and _names(gallery) == [
			"delta-1-100-20260102-000001.png",
			"bravo-1-100-20260102-000002.png",
			"charlie-1-100-20260102-000003-2.png",
			"charlie-1-100-20260102-000003.png",
		], "delete.preview_neighbor_list")
	_check(["delete", "slideshow", "focus"], gallery.preview_visible() \
		and gallery.preview_index() == 3 \
		and gallery.preview_name() == "charlie-1-100-20260102-000003.png" \
		and gallery.selected_name() == "charlie-1-100-20260102-000003.png" \
		and gallery.focused_index() == 3 \
		and gallery.preview_close_button().has_focus(), "delete.preview_neighbor_state")
	_check("cache", _delta(c_del_a, c_del_b, "invalidations") == 1 \
		and _delta(c_del_a, c_del_b, "decodes") == 0 \
		and int(c_del_b["entries"]) == 4 \
		and not _snapshot_has_path(c_del_b, alpha_path), "delete.preview_cache")

	# Grid delete after sorting keeps the sorted mode and moves to the neighbor.
	_check("delete", gallery.back() == "preview" and not gallery.preview_visible(), "delete.close_preview")
	_check("delete", gallery.move_selection(-2) == 1 \
		and gallery.selected_name() == "bravo-1-100-20260102-000002.png", "delete.fixture_bravo")
	var c_del2_a: Dictionary = gallery.cache_snapshot()
	var bravo_path := REUSE_DIR.path_join("bravo-1-100-20260102-000002.png")
	gallery.request_delete()
	gallery.focus_confirm(1)
	var deleted_grid: bool = gallery.activate()
	var c_del2_b: Dictionary = gallery.cache_snapshot()
	_check("delete", deleted_grid \
		and not FileAccess.file_exists(ProjectSettings.globalize_path(bravo_path)) \
		and gallery.visible_count() == 3 \
		and gallery.sort_mode() == PhotoGallery.SORT_OLDEST \
		and _names(gallery) == [
			"delta-1-100-20260102-000001.png",
			"charlie-1-100-20260102-000003-2.png",
			"charlie-1-100-20260102-000003.png",
		], "delete.grid_neighbor_list")
	_check(["delete", "focus"], gallery.focused_index() == 1 \
		and gallery.selected_name() == "charlie-1-100-20260102-000003-2.png" \
		and gallery.focused_button() != null \
		and gallery.focused_button().has_focus() \
		and not gallery.preview_visible(), "delete.grid_neighbor_state")
	_check("cache", _delta(c_del2_a, c_del2_b, "invalidations") == 1 \
		and _delta(c_del2_a, c_del2_b, "decodes") == 0 \
		and int(c_del2_b["entries"]) == 3, "delete.grid_cache")
	var files_after := _snapshot_files(REUSE_DIR)
	var files_expected := files_before.duplicate(true)
	files_expected.erase("alpha-1-100-20260102-000004.png")
	files_expected.erase("bravo-1-100-20260102-000002.png")
	_check("writes", files_after == files_expected, "writes.only_deleted_pngs")
	gallery.dispose()
	_remove_dir(REUSE_DIR)


func _run_empty() -> void:
	_remove_dir(EMPTY_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(EMPTY_DIR))
	_write_text(EMPTY_DIR.path_join("corrupt.png"), "not a png")
	var en = WorldI18n.new("en")
	var gallery = PhotoGallery.new()
	gallery.setup(self, en, EMPTY_DIR)
	await get_tree().process_frame
	var opened: bool = gallery.open()
	_check("empty", opened and gallery.visible_count() == 0 \
		and gallery.corrupt_count() == 1 \
		and bool(gallery.snapshot().get("empty_visible", false)) \
		and not bool(gallery.snapshot().get("sort_visible", true)) \
		and gallery.focused_index() == -1 \
		and gallery.focus_area() == "root" \
		and not gallery.sort_focused(), "empty.open")
	_check("empty", gallery.move_selection(1) == -1 \
		and not gallery.activate() and not gallery.preview() \
		and not gallery.request_delete() and not gallery.focus_sort() \
		and not gallery.focus_grid() and gallery.cycle_focus(1).is_empty(), "empty.actions_noop")
	_check("empty", gallery.cycle_sort(1) == PhotoGallery.SORT_OLDEST \
		and gallery.sort_mode() == PhotoGallery.SORT_OLDEST \
		and gallery.sort_label_text() == en.t(
			"base.ui.photo.gallery.sort.button",
			{"mode": en.t("base.ui.photo.gallery.sort.oldest")}
		) and gallery.live_region().text == en.t(
			"base.ui.photo.gallery.sort.announce",
			{"mode": en.t("base.ui.photo.gallery.sort.oldest"), "count": 0}
		), "empty.sort_state")
	gallery.close()
	gallery.open()
	_check("empty", gallery.sort_mode() == PhotoGallery.SORT_NEWEST, "empty.reopen_reset")
	_write_text(EMPTY_DIR.path_join("corrupt.png"), "still not a png")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(EMPTY_DIR.path_join("corrupt.png")))
	_check("empty", gallery.refresh() == 0 and gallery.corrupt_count() == 0 \
		and gallery.visible_count() == 0 \
		and bool(gallery.snapshot().get("empty_visible", false)), "empty.remove_corrupt")
	gallery.dispose()
	_remove_dir(EMPTY_DIR)


func _run_world_keys_and_pad() -> void:
	_remove_dir(SHOT_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SHOT_DIR))
	_write_fixture(SHOT_DIR, "shot-1-100-20260104-000001.png", 1, "203001010000")
	_write_fixture(SHOT_DIR, "shot-1-100-20260104-000002.png", 2, "203001010000")
	_write_fixture(SHOT_DIR, "shot-1-100-20260104-000003.png", 3, "203001010000")
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var gallery = world.photo_gallery
	_check("keys", gallery != null, "world.gallery_present")
	if gallery == null:
		world.queue_free()
		return
	gallery.open()
	_check("keys", gallery.sort_mode() == PhotoGallery.SORT_NEWEST \
		and gallery.focused_index() == 0 \
		and gallery.focused_button().has_focus(), "world.open_grid")
	_check(["keys", "focus"], world._handle_photo_gallery_event(_key(KEY_TAB)) \
		and gallery.sort_focused() and gallery.sort_button().has_focus(), "world.tab_sort")
	_check("keys", world._handle_photo_gallery_event(_key(KEY_RIGHT)) \
		and gallery.sort_mode() == PhotoGallery.SORT_OLDEST, "world.key_right_oldest")
	_check("keys", world._handle_photo_gallery_event(_key(KEY_ENTER)) \
		and gallery.sort_mode() == PhotoGallery.SORT_NAME, "world.key_enter_name")
	_check("keys", world._handle_photo_gallery_event(_key(KEY_SPACE)) \
		and gallery.sort_mode() == PhotoGallery.SORT_NEWEST, "world.key_space_newest")
	_check("keys", world._handle_photo_gallery_event(_key(KEY_LEFT)) \
		and gallery.sort_mode() == PhotoGallery.SORT_NAME, "world.key_left_name")
	_check("keys", world._handle_photo_gallery_event(_pad(JOY_BUTTON_A)) \
		and gallery.sort_mode() == PhotoGallery.SORT_NEWEST, "world.pad_a_newest")
	_check("pad", world._handle_photo_gallery_event(_pad(JOY_BUTTON_DPAD_RIGHT)) \
		and gallery.sort_mode() == PhotoGallery.SORT_OLDEST, "pad.right_oldest")
	_check("pad", world._handle_photo_gallery_event(_pad(JOY_BUTTON_DPAD_LEFT)) \
		and gallery.sort_mode() == PhotoGallery.SORT_NEWEST, "pad.left_newest")
	_check(["keys", "focus"], world._handle_photo_gallery_event(_key(KEY_DOWN)) \
		and not gallery.sort_focused() \
		and gallery.focused_button().has_focus(), "world.down_grid")
	_check(["keys", "focus"], world._handle_photo_gallery_event(_key(KEY_UP)) \
		and gallery.sort_focused() \
		and gallery.sort_button().has_focus(), "world.up_sort_from_top")
	_check(["pad", "focus"], world._handle_photo_gallery_event(_pad(JOY_BUTTON_DPAD_DOWN)) \
		and not gallery.sort_focused() \
		and gallery.focused_button().has_focus(), "pad.down_grid")
	var before_move: int = gallery.focused_index()
	_check("pad", world._handle_photo_gallery_event(_pad(JOY_BUTTON_DPAD_RIGHT)) \
		and gallery.focused_index() != before_move, "pad.right_grid_move")
	_check("pad", world._handle_photo_gallery_event(_key(KEY_TAB)) \
		and gallery.sort_focused() \
		and world._handle_photo_gallery_event(_pad(JOY_BUTTON_A)) \
		and gallery.sort_mode() == PhotoGallery.SORT_OLDEST, "pad.a_sort_toggle")
	_check("pad", world._handle_photo_gallery_event(_pad(JOY_BUTTON_B)) \
		and not gallery.is_open(), "pad.b_closes_gallery")
	gallery.close()
	world.queue_free()
	await get_tree().process_frame
	_remove_dir(SHOT_DIR)


func _key(keycode: int, shift: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	event.pressed = true
	event.echo = false
	event.shift_pressed = shift
	return event


func _pad(button: int) -> InputEventJoypadButton:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	return event


func _names(gallery) -> Array:
	var names: Array = []
	for entry in gallery._entries:
		names.append(str(entry["name"]))
	return names


func _delta(before: Dictionary, after: Dictionary, key: String) -> int:
	return int(after.get(key, 0)) - int(before.get(key, 0))


func _snapshot_equal(left: Dictionary, right: Dictionary) -> bool:
	return var_to_str(left) == var_to_str(right)


func _snapshot_has_path(snapshot: Dictionary, path: String) -> bool:
	var paths: Array = snapshot.get("paths", [])
	return paths.has(path)


func _placeholders(template: String) -> Array:
	var found: Array = []
	var cursor := 0
	while true:
		var start := template.find("{", cursor)
		if start < 0:
			break
		var end := template.find("}", start)
		if end < 0:
			break
		found.append(template.substr(start + 1, end - start - 1))
		cursor = end + 1
	found.sort()
	return found


func _snapshot_files(directory: String) -> Dictionary:
	var result := {}
	var absolute := ProjectSettings.globalize_path(directory)
	if not DirAccess.dir_exists_absolute(absolute):
		return result
	var dir := DirAccess.open(absolute)
	if dir == null:
		return result
	for raw in dir.get_files():
		var name := str(raw)
		var path := directory.path_join(name)
		var st := FileAccess.open(ProjectSettings.globalize_path(path), FileAccess.READ)
		var size := st.get_length() if st != null else -1
		if st != null:
			st.close()
		result[name] = {
			"size": size,
			"md5": FileAccess.get_md5(ProjectSettings.globalize_path(path)),
			"mtime": int(FileAccess.get_modified_time(path)),
		}
	return result


func _write_fixture(directory: String, name: String, shade: int, mtime: String) -> String:
	var path := directory.path_join(name)
	var image := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	image.fill(Color(float(shade % 11) / 11.0, 0.3, 0.5, 1.0))
	var err := image.save_png(ProjectSettings.globalize_path(path))
	if err != OK:
		_failures.append("fixture_save:" + name)
	if not mtime.is_empty():
		_set_mtime(path, mtime)
	return path


func _set_mtime(path: String, stamp: String) -> bool:
	var touch := "/usr/bin/touch" if FileAccess.file_exists("/usr/bin/touch") else "touch"
	var code := OS.execute(touch, ["-t", stamp, ProjectSettings.globalize_path(path)])
	return code == 0 and int(FileAccess.get_modified_time(path)) > 0


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(ProjectSettings.globalize_path(path), FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


func _remove_dir(uri: String) -> void:
	var absolute := ProjectSettings.globalize_path(uri)
	if not DirAccess.dir_exists_absolute(absolute):
		return
	var dir := DirAccess.open(absolute)
	if dir != null:
		for file in dir.get_files():
			dir.remove(file)
		for sub in dir.get_directories():
			_remove_dir(uri.path_join(str(sub)))
	DirAccess.remove_absolute(absolute)
