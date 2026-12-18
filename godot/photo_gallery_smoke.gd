extends Node

## Headless contract for the photo-gallery thumbnail cache (docs/102 §4).
##
## Drives the real `photo_gallery.gd` module against private `user://` folders:
##   - a fresh 24-photo grid decodes 24 thumbnails, then reopening and
##     refreshing reuse all 24 with zero new decodes and the same texture;
##   - the cache stays bounded at 24 entries / its byte ceiling and evicts the
##     least-recently-used (oldest dropped) entry deterministically;
##   - changing mtime alone, replacing a file with the same mtime but a new
##     size, and deleting a photo all invalidate only that path;
##   - a corrupt PNG is counted/skipped without being cached, and a missing
##     folder or a folder that disappears clears cached entries cleanly;
##   - diagnostics/accessors match the read-only cache snapshot.
##
## Prints:
##   PHOTO_GALLERY_CACHE status=ok checks=<n> grid24=1 reopen=1 bound=1 mtime=1 size=1 delete=1 corrupt=1 missing=1 access=1 hits=<n> decodes=<n> entries=<n> limit=<n> bytes=<n> limit_bytes=<n>

const PhotoGallery = preload("res://photo_gallery.gd")
const ROOT_DIR := "user://photo_gallery_cache_smoke"
const CORRUPT_DIR := "user://photo_gallery_cache_corrupt"
const MISSING_DIR := "user://photo_gallery_cache_missing"

var _checks := 0
var _failures: PackedStringArray = []
var _gallery
var _corrupt_gallery
var _missing_gallery


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()
	_report()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _report() -> void:
	if not _failures.is_empty():
		printerr("PHOTO_GALLERY_CACHE_FAIL " + ", ".join(_failures))
		print("PHOTO_GALLERY_CACHE status=error checks=%d problem=%s" % [
			_checks, _failures[0],
		])
		get_tree().quit(1)
		return
	var snap: Dictionary = _gallery.cache_snapshot()
	print(
		"PHOTO_GALLERY_CACHE status=ok checks=%d grid24=1 reopen=1 bound=1 mtime=1 size=1 delete=1 corrupt=1 missing=1 access=1 hits=%d decodes=%d entries=%d limit=%d bytes=%d limit_bytes=%d"
		% [
			_checks, int(snap["hits"]), int(snap["decodes"]),
			int(snap["entries"]), int(snap["limit_entries"]),
			int(snap["bytes"]), int(snap["limit_bytes"]),
		]
	)
	get_tree().quit(0)


func _run() -> void:
	var grid_ok := true
	var reopen_ok := true
	var bound_ok := true
	var mtime_ok := true
	var size_ok := true
	var delete_ok := true
	var corrupt_ok := true
	var missing_ok := true
	var access_ok := true

	_remove_dir(ROOT_DIR)
	_remove_dir(CORRUPT_DIR)
	_remove_dir(MISSING_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ROOT_DIR))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(CORRUPT_DIR))

	_gallery = PhotoGallery.new()
	_gallery.setup(self, null, ROOT_DIR)
	_corrupt_gallery = PhotoGallery.new()
	_corrupt_gallery.setup(self, null, CORRUPT_DIR)
	_missing_gallery = PhotoGallery.new()
	_missing_gallery.setup(self, null, MISSING_DIR)
	await get_tree().process_frame

	# --- missing folder is a normal empty state with an empty cache --------
	_remove_dir(MISSING_DIR)
	var miss_before: Dictionary = _missing_gallery.cache_snapshot()
	missing_ok = _check(_missing_gallery.open(), "missing.open") and missing_ok
	missing_ok = _check(
		_missing_gallery.visible_count() == 0
		and bool(_missing_gallery.snapshot().get("empty_visible", false))
		and _missing_gallery.corrupt_count() == 0,
		"missing.empty"
	) and missing_ok
	missing_ok = _check(
		_missing_gallery.refresh() == 0
		and int(_missing_gallery.cache_snapshot()["entries"]) == 0
		and int(miss_before["limit_entries"]) == 24
		and int(miss_before["limit_bytes"]) > 0,
		"missing.refresh"
	) and missing_ok
	_missing_gallery.dispose()

	# --- 24-photo grid: first open decodes, reopen/refresh reuse ------------
	for index in 24:
		_write_fixture(ROOT_DIR, _photo_name(index), 8, 8, index)
	var newest_name := _photo_name(23)
	var s0: Dictionary = _gallery.cache_snapshot()
	var first_open: bool = _gallery.open()
	var s1: Dictionary = _gallery.cache_snapshot()
	grid_ok = _check(
		first_open and _gallery.visible_count() == 24
		and _gallery.corrupt_count() == 0
		and _gallery.selected_name() == newest_name
		and _gallery.focused_button() != null
		and _gallery.focused_button().icon != null,
		"grid.open"
	) and grid_ok
	grid_ok = _check(
		_delta(s0, s1, "decodes") == 24
		and _delta(s0, s1, "hits") == 0
		and _delta(s0, s1, "misses") == 24
		and _delta(s0, s1, "evictions") == 0
		and _delta(s0, s1, "invalidations") == 0,
		"grid.first_decode"
	) and grid_ok
	grid_ok = _check(
		int(s1["entries"]) == 24
		and int(s1["limit_entries"]) == 24
		and int(s1["bytes"]) > 0
		and int(s1["bytes"]) <= int(s1["limit_bytes"])
		and s1["paths"].size() == 24,
		"grid.cache_state"
	) and grid_ok
	var first_texture_id: int = _gallery.focused_button().icon.get_instance_id()
	_gallery.close()

	var s2a: Dictionary = _gallery.cache_snapshot()
	var second_open: bool = _gallery.open()
	var s2b: Dictionary = _gallery.cache_snapshot()
	var second_texture = _gallery.focused_button().icon
	reopen_ok = _check(
		second_open and _gallery.visible_count() == 24
		and _gallery.selected_name() == newest_name,
		"reopen.open"
	) and reopen_ok
	reopen_ok = _check(
		_delta(s2a, s2b, "hits") == 24
		and _delta(s2a, s2b, "misses") == 0
		and _delta(s2a, s2b, "decodes") == 0
		and _delta(s2a, s2b, "evictions") == 0
		and _delta(s2a, s2b, "invalidations") == 0,
		"reopen.reuse"
	) and reopen_ok
	reopen_ok = _check(
		second_texture != null
		and second_texture.get_instance_id() == first_texture_id,
		"reopen.same_texture"
	) and reopen_ok
	var s2c: Dictionary = _gallery.cache_snapshot()
	var refreshed: int = _gallery.refresh()
	var s2d: Dictionary = _gallery.cache_snapshot()
	reopen_ok = _check(
		refreshed == 24 and _gallery.visible_count() == 24
		and _delta(s2c, s2d, "hits") == 24
		and _delta(s2c, s2d, "misses") == 0
		and _delta(s2c, s2d, "decodes") == 0,
		"reopen.refresh"
	) and reopen_ok

	# --- mtime invalidation: same file/size, new modification time ----------
	var target_path := _photo_path(10)
	mtime_ok = _check(_set_mtime(target_path, "203001010000"), "mtime.touch")
	var s3a: Dictionary = _gallery.cache_snapshot()
	var mtime_refreshed: int = _gallery.refresh()
	var s3b: Dictionary = _gallery.cache_snapshot()
	mtime_ok = _check(
		mtime_refreshed == 24 and _gallery.corrupt_count() == 0
		and _delta(s3a, s3b, "invalidations") == 1
		and _delta(s3a, s3b, "hits") == 23
		and _delta(s3a, s3b, "misses") == 1
		and _delta(s3a, s3b, "decodes") == 1
		and _delta(s3a, s3b, "evictions") == 0
		and int(s3b["entries"]) == 24
		and _snapshot_has_path(s3b, target_path),
		"mtime.invalidate"
	) and mtime_ok

	# --- size invalidation: same mtime, replaced bytes/size -----------------
	var old_mtime := int(FileAccess.get_modified_time(target_path))
	var old_size := _file_size(target_path)
	_write_fixture(ROOT_DIR, _photo_name(10), 32, 32, 4)
	_set_mtime(target_path, "203001010000")
	var new_mtime := int(FileAccess.get_modified_time(target_path))
	var new_size := _file_size(target_path)
	size_ok = _check(
		new_size != old_size and new_size > 0 and new_mtime == old_mtime,
		"size.fixture"
	) and size_ok
	var s4a: Dictionary = _gallery.cache_snapshot()
	var size_refreshed: int = _gallery.refresh()
	var s4b: Dictionary = _gallery.cache_snapshot()
	size_ok = _check(
		size_refreshed == 24 and _gallery.corrupt_count() == 0
		and _delta(s4a, s4b, "invalidations") == 1
		and _delta(s4a, s4b, "hits") == 23
		and _delta(s4a, s4b, "misses") == 1
		and _delta(s4a, s4b, "decodes") == 1
		and _delta(s4a, s4b, "evictions") == 0
		and int(s4b["entries"]) == 24
		and _snapshot_has_path(s4b, target_path),
		"size.invalidate"
	) and size_ok

	# --- delete invalidation through the gallery confirmation ---------------
	var delete_name: String = _gallery.selected_name()
	var delete_path: String = _gallery.selected_path()
	var s5a: Dictionary = _gallery.cache_snapshot()
	var asked: bool = _gallery.request_delete()
	_gallery.focus_confirm(1)
	var deleted: bool = _gallery.activate()
	var s5b: Dictionary = _gallery.cache_snapshot()
	delete_ok = _check(
		asked and deleted and _gallery.visible_count() == 23
		and _gallery.last_deleted() == delete_name
		and not FileAccess.file_exists(ProjectSettings.globalize_path(delete_path)),
		"delete.result"
	) and delete_ok
	delete_ok = _check(
		_delta(s5a, s5b, "invalidations") == 1
		and _delta(s5a, s5b, "hits") == 23
		and _delta(s5a, s5b, "misses") == 0
		and _delta(s5a, s5b, "decodes") == 0
		and _delta(s5a, s5b, "evictions") == 0
		and int(s5b["entries"]) == 23
		and not _snapshot_has_path(s5b, delete_path),
		"delete.invalidate"
	) and delete_ok

	# --- bounded cache eviction: adding newer photos evicts the LRU oldest --
	_write_fixture(ROOT_DIR, _photo_name(24), 8, 8, 5)
	_write_fixture(ROOT_DIR, _photo_name(25), 8, 8, 6)
	var s6a: Dictionary = _gallery.cache_snapshot()
	var bound_refreshed: int = _gallery.refresh()
	var s6b: Dictionary = _gallery.cache_snapshot()
	bound_ok = _check(
		bound_refreshed == 24 and _gallery.visible_count() == 24
		and _gallery.selected_name() == _photo_name(25),
		"bound.count"
	) and bound_ok
	bound_ok = _check(
		_delta(s6a, s6b, "hits") == 23
		and _delta(s6a, s6b, "misses") == 2
		and _delta(s6a, s6b, "decodes") == 2
		and _delta(s6a, s6b, "invalidations") == 0,
		"bound.decode"
	) and bound_ok
	bound_ok = _check(
		_delta(s6a, s6b, "evictions") == 1
		and int(s6b["entries"]) == 24
		and int(s6b["entries"]) <= int(s6b["limit_entries"])
		and int(s6b["bytes"]) <= int(s6b["limit_bytes"])
		and int(s6b["bytes"]) > 0,
		"bound.limit"
	) and bound_ok
	bound_ok = _check(
		not _snapshot_has_path(s6b, _photo_path(0))
		and _snapshot_has_path(s6b, _photo_path(24))
		and _snapshot_has_path(s6b, _photo_path(25)),
		"bound.eviction_order"
	) and bound_ok

	# --- read-only diagnostics match the snapshot ----------------------------
	access_ok = _check(
		_gallery.cache_hits() == int(s6b["hits"])
		and _gallery.cache_misses() == int(s6b["misses"])
		and _gallery.cache_decode_count() == int(s6b["decodes"])
		and _gallery.cache_entries() == int(s6b["entries"])
		and _gallery.cache_bytes() == int(s6b["bytes"])
		and _gallery.cache_limit_entries() == int(s6b["limit_entries"])
		and _gallery.cache_limit_bytes() == int(s6b["limit_bytes"])
		and _gallery.cache_evictions() == int(s6b["evictions"])
		and _gallery.cache_invalidations() == int(s6b["invalidations"])
		and str(s6b["load_key"]) == PhotoGallery.CACHE_LOAD_KEY,
		"accessors"
	) and access_ok

	# --- corrupt PNG and changed/vanish folder on a fresh gallery -----------
	_write_fixture(CORRUPT_DIR, "city-1-100-20260102-000001.png", 8, 8, 1)
	_write_fixture(CORRUPT_DIR, "city-1-100-20260102-000002.png", 8, 8, 2)
	var corrupt_path := CORRUPT_DIR.path_join("corrupt.png")
	_write_text(corrupt_path, "not a png")
	var c0: Dictionary = _corrupt_gallery.cache_snapshot()
	var corrupt_open: bool = _corrupt_gallery.open()
	var c1: Dictionary = _corrupt_gallery.cache_snapshot()
	corrupt_ok = _check(
		corrupt_open and _corrupt_gallery.visible_count() == 2
		and _corrupt_gallery.corrupt_count() == 1
		and _corrupt_gallery.selected_name() == "city-1-100-20260102-000002.png",
		"corrupt.first"
	) and corrupt_ok
	corrupt_ok = _check(
		_delta(c0, c1, "decodes") == 2
		and _delta(c0, c1, "misses") == 3
		and _delta(c0, c1, "hits") == 0
		and int(c1["entries"]) == 2
		and not _snapshot_has_path(c1, corrupt_path),
		"corrupt.first_cache"
	) and corrupt_ok
	_corrupt_gallery.close()
	var c2a: Dictionary = _corrupt_gallery.cache_snapshot()
	var corrupt_reopen: bool = _corrupt_gallery.open()
	var c2b: Dictionary = _corrupt_gallery.cache_snapshot()
	corrupt_ok = _check(
		corrupt_reopen and _corrupt_gallery.visible_count() == 2
		and _corrupt_gallery.corrupt_count() == 1
		and _delta(c2a, c2b, "hits") == 2
		and _delta(c2a, c2b, "misses") == 1
		and _delta(c2a, c2b, "decodes") == 0
		and _delta(c2a, c2b, "evictions") == 0,
		"corrupt.reuse"
	) and corrupt_ok
	_remove_dir(CORRUPT_DIR)
	var c3a: Dictionary = _corrupt_gallery.cache_snapshot()
	var vanished_refresh: int = _corrupt_gallery.refresh()
	var c3b: Dictionary = _corrupt_gallery.cache_snapshot()
	corrupt_ok = _check(
		vanished_refresh == 0 and _corrupt_gallery.visible_count() == 0
		and _corrupt_gallery.corrupt_count() == 0
		and _delta(c3a, c3b, "invalidations") == 2
		and int(c3b["entries"]) == 0
		and int(c3b["bytes"]) == 0,
		"corrupt.folder_pruned"
	) and corrupt_ok
	_corrupt_gallery.dispose()

	# Every group must be clean; flags above are kept for readable failures.
	if not (grid_ok and reopen_ok and bound_ok and mtime_ok and size_ok
			and delete_ok and corrupt_ok and missing_ok and access_ok):
		if _failures.is_empty():
			_failures.append("group_flag")


func _delta(before: Dictionary, after: Dictionary, key: String) -> int:
	return int(after.get(key, 0)) - int(before.get(key, 0))


func _snapshot_has_path(snapshot: Dictionary, path: String) -> bool:
	var paths: Array = snapshot.get("paths", [])
	return paths.has(path)


func _photo_name(index: int) -> String:
	return "city-1-100-20260101-0000%02d.png" % index


func _photo_path(index: int) -> String:
	return ROOT_DIR.path_join(_photo_name(index))


func _write_fixture(
		directory: String, name: String, width: int = 8, height: int = 8,
		shade: int = 0) -> String:
	var path := directory.path_join(name)
	var image := Image.create(width, height, false, Image.FORMAT_RGBA8)
	image.fill(Color(float(shade % 7) / 7.0, 0.3, 0.5, 1.0))
	var err := image.save_png(ProjectSettings.globalize_path(path))
	if err != OK:
		_failures.append("fixture_save:" + name)
	return path


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(ProjectSettings.globalize_path(path), FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


func _file_size(path: String) -> int:
	var file := FileAccess.open(ProjectSettings.globalize_path(path), FileAccess.READ)
	if file == null:
		return 0
	return file.get_length()


func _set_mtime(path: String, stamp: String) -> bool:
	var touch := "/usr/bin/touch" if FileAccess.file_exists("/usr/bin/touch") else "touch"
	var code := OS.execute(touch, ["-t", stamp, ProjectSettings.globalize_path(path)])
	return code == 0 and int(FileAccess.get_modified_time(path)) > 0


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
