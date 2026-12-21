extends Node

## Headless contract for the persistent (L2) photo-gallery thumbnail cache
## (docs/102 §4).
##
## Drives the real `photo_gallery.gd` module against a private `user://` photo
## folder plus its `user://photo_thumb_cache/<folder-hash>/` shard:
##   - a first session decodes every photo once and persists one bounded PNG
##     thumbnail per photo (misses, writes, entry/byte limits);
##   - a second session (a fresh gallery instance, i.e. the next open) loads
##     every unchanged thumbnail from disk with zero decodes;
##   - a changed mtime and a replaced size (same mtime) re-decode exactly that
##     photo and replace only its entry;
##   - a corrupt L2 file is counted, deleted, and replaced by a fresh decode
##     without crashing;
##   - a confirmed delete drops that photo's L2 entry and the rest of the
##     folder stays untouched;
##   - a tightened bound evicts deterministically (pinned oldest mtime goes
##     first) and the entry/byte ceilings always hold;
##   - clearing the L2 folder is safe and the next open re-decodes;
##   - nothing is ever written into the photo folder (read-only check).
##
## Prints:
##   PHOTO_THUMB_CACHE status=ok checks=<n> hit=1 miss=1 invalidate=1 corrupt=1 evict=1 delete=1 bounded=1 readonly=1

const PhotoGallery = preload("res://photo_gallery.gd")
const ROOT_DIR := "user://photo_thumb_cache_smoke"

var _checks := 0
var _failures: PackedStringArray = []
var _groups := {
	"hit": true, "miss": true, "invalidate": true, "corrupt": true,
	"evict": true, "delete": true, "bounded": true, "readonly": true,
}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()
	_report()


func _check(group: String, condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
		_groups[group] = false
	return condition


func _report() -> void:
	if not _failures.is_empty():
		printerr("PHOTO_THUMB_CACHE_FAIL " + ", ".join(_failures))
		print("PHOTO_THUMB_CACHE status=error checks=%d problem=%s" % [
			_checks, _failures[0],
		])
		get_tree().quit(1)
		return
	print(
		"PHOTO_THUMB_CACHE status=ok checks=%d hit=%d miss=%d invalidate=%d corrupt=%d evict=%d delete=%d bounded=%d readonly=%d"
		% [
			_checks, int(_groups["hit"]), int(_groups["miss"]),
			int(_groups["invalidate"]), int(_groups["corrupt"]),
			int(_groups["evict"]), int(_groups["delete"]),
			int(_groups["bounded"]), int(_groups["readonly"]),
		]
	)
	get_tree().quit(0)


func _run() -> void:
	_remove_dir(ROOT_DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(ROOT_DIR))
	# Only this smoke folder's L2 shard is cleared, so a direct (non-isolated)
	# run starts from the same state as the sandboxed script run.
	var probe = _new_gallery()
	probe.clear_disk_cache()
	probe.dispose()
	for index in 6:
		_write_fixture(_photo_name(index), 8, 8, index)
	var baseline := _folder_state(ROOT_DIR)

	# --- first session: misses decode once and persist -------------------
	var first = _new_gallery()
	await get_tree().process_frame
	var first_open: bool = first.open()
	var first_snap: Dictionary = first.cache_snapshot()
	var cache_uri: String = first.cache_dir()
	_check("miss", first_open and first.visible_count() == 6 \
		and first.corrupt_count() == 0 \
		and int(first_snap["decodes"]) == 6 \
		and int(first_snap["disk_hits"]) == 0 \
		and int(first_snap["disk_misses"]) == 6 \
		and int(first_snap["disk_writes"]) == 6 \
		and int(first_snap["disk_entries"]) == 6, "first.miss")
	_check("bounded", int(first_snap["disk_entries"]) \
			<= int(first_snap["disk_limit_entries"]) \
		and int(first_snap["disk_bytes"]) > 0 \
		and int(first_snap["disk_bytes"]) <= int(first_snap["disk_limit_bytes"]),
		"first.bounded")
	first.close()
	first.dispose()

	# --- second session: disk hits, zero decodes ------------------------
	var second = _new_gallery()
	await get_tree().process_frame
	var second_open: bool = second.open()
	var second_snap: Dictionary = second.cache_snapshot()
	_check("hit", second_open and second.visible_count() == 6 \
		and int(second_snap["decodes"]) == 0 \
		and int(second_snap["disk_hits"]) == 6 \
		and int(second_snap["disk_misses"]) == 0 \
		and int(second_snap["disk_writes"]) == 0 \
		and int(second_snap["disk_entries"]) == 6, "second.hit")
	second.close()
	second.dispose()
	# Opening the gallery twice wrote nothing into the photo folder.
	_check("readonly", _folder_state(ROOT_DIR) == baseline, "photos.untouched")

	# --- mtime change invalidates exactly one entry ---------------------
	var touched := _photo_path(2)
	_set_mtime(touched, "203001010000")
	var third = _new_gallery()
	await get_tree().process_frame
	var third_open: bool = third.open()
	var third_snap: Dictionary = third.cache_snapshot()
	_check("invalidate", third_open \
		and int(third_snap["decodes"]) == 1 \
		and int(third_snap["disk_hits"]) == 5 \
		and int(third_snap["disk_misses"]) == 1 \
		and int(third_snap["disk_writes"]) == 1 \
		and int(third_snap["disk_entries"]) == 6, "mtime.invalidate")
	third.close()
	third.dispose()

	# --- replaced bytes with the same mtime but a new size --------------
	var replaced := _photo_path(2)
	var old_size := _file_size(replaced)
	_write_fixture(_photo_name(2), 16, 16, 1)
	_set_mtime(replaced, "203001010000")
	_check("invalidate", _file_size(replaced) != old_size, "size.fixture")
	var sized = _new_gallery()
	await get_tree().process_frame
	var sized_open: bool = sized.open()
	var sized_snap: Dictionary = sized.cache_snapshot()
	_check("invalidate", sized_open \
		and int(sized_snap["decodes"]) == 1 \
		and int(sized_snap["disk_hits"]) == 5 \
		and int(sized_snap["disk_misses"]) == 1 \
		and int(sized_snap["disk_entries"]) == 6, "size.invalidate")
	sized.close()
	sized.dispose()
	# The replacement above was deliberate; rebase the folder snapshot.
	baseline = _folder_state(ROOT_DIR)

	# --- corrupt L2 entry: counted, replaced, never crashes -------------
	var cache_absolute := ProjectSettings.globalize_path(cache_uri)
	var names := _sorted_files(cache_absolute)
	var corrupt_name := str(names[0]) if not names.is_empty() else ""
	if not corrupt_name.is_empty():
		_write_text(cache_absolute.path_join(corrupt_name), "not a png")
	var fourth = _new_gallery()
	await get_tree().process_frame
	var fourth_open: bool = fourth.open()
	var fourth_snap: Dictionary = fourth.cache_snapshot()
	_check("corrupt", not corrupt_name.is_empty() and fourth_open \
		and fourth.visible_count() == 6 \
		and int(fourth_snap["disk_corrupt"]) == 1 \
		and int(fourth_snap["decodes"]) == 1 \
		and int(fourth_snap["disk_hits"]) == 5 \
		and _is_png(cache_absolute.path_join(corrupt_name)), "cache.corrupt")

	# --- read-only: the photo folder is untouched and holds no cache ----
	_check("readonly", cache_uri.begins_with("user://") \
		and cache_uri != ROOT_DIR \
		and not cache_uri.begins_with(ROOT_DIR + "/") \
		and _folder_state(ROOT_DIR) == baseline, "photos.untouched")
	fourth.close()
	fourth.dispose()

	# --- confirmed delete drops the L2 entry ---------------------------
	var fifth = _new_gallery()
	await get_tree().process_frame
	fifth.open()
	var delete_name: String = fifth.selected_name()
	var entries_before: int = fifth.cache_disk_entries()
	var deletes_before: int = fifth.cache_disk_deletes()
	var asked: bool = fifth.request_delete()
	fifth.focus_confirm(1)
	var deleted: bool = fifth.activate()
	var entries_after: int = fifth.cache_disk_entries()
	var deletes_after: int = fifth.cache_disk_deletes()
	_check("delete", asked and deleted \
		and not FileAccess.file_exists(ROOT_DIR.path_join(delete_name)) \
		and entries_after == entries_before - 1 \
		and deletes_after > deletes_before, "cache.delete")
	fifth.close()
	fifth.dispose()
	var expected := baseline.duplicate()
	expected.erase(delete_name)
	_check("readonly", _folder_state(ROOT_DIR) == expected, "delete.only")

	# --- deterministic bounded eviction --------------------------------
	_write_fixture(_photo_name(6), 8, 8, 3)
	_write_fixture(_photo_name(7), 8, 8, 4)
	var sixth = _new_gallery()
	sixth.set_disk_cache_bounds(2, 1_048_576)
	await get_tree().process_frame
	var sixth_open: bool = sixth.open()
	var sixth_snap: Dictionary = sixth.cache_snapshot()
	_check("evict", sixth_open \
		and int(sixth_snap["disk_entries"]) <= 2 \
		and int(sixth_snap["disk_evictions"]) > 0 \
		and int(sixth_snap["disk_bytes"]) <= int(sixth_snap["disk_limit_bytes"]),
		"bounded.evict")
	# Pin the two survivors and force one more write: the 2020 entry is the
	# deterministic victim regardless of wall-clock timing.
	var survivors := _sorted_files(ProjectSettings.globalize_path(sixth.cache_dir()))
	var pinned_victim := ""
	if survivors.size() >= 2:
		_touch(ProjectSettings.globalize_path(sixth.cache_dir()).path_join(
			str(survivors[0])), "203001010000")
		pinned_victim = str(survivors[1])
		_touch(ProjectSettings.globalize_path(sixth.cache_dir()).path_join(
			pinned_victim), "202001010000")
	_write_fixture(_photo_name(8), 8, 8, 5)
	sixth.refresh()
	var sixth_after: Dictionary = sixth.cache_snapshot()
	_check("evict", not pinned_victim.is_empty() \
		and not FileAccess.file_exists(
			ProjectSettings.globalize_path(sixth.cache_dir()).path_join(
				pinned_victim)) \
		and int(sixth_after["disk_entries"]) <= 2, "bounded.victim")
	sixth.set_disk_cache_bounds(0, 0)
	sixth.close()
	sixth.dispose()

	# --- clearing is safe: no files left, the next open re-decodes ------
	var seventh = _new_gallery()
	await get_tree().process_frame
	var cleared: int = seventh.clear_disk_cache()
	var cleared_snap: Dictionary = seventh.cache_snapshot()
	var reopened: bool = seventh.open()
	var reopened_snap: Dictionary = seventh.cache_snapshot()
	_check("bounded", cleared > 0 \
		and int(cleared_snap["disk_entries"]) == 0 \
		and reopened \
		and int(reopened_snap["decodes"]) == 8 \
		and int(reopened_snap["disk_entries"]) > 0 \
		and int(reopened_snap["disk_entries"]) \
			<= int(reopened_snap["disk_limit_entries"]), "clear.safe")
	seventh.dispose()
	_remove_dir(ROOT_DIR)


func _new_gallery():
	var gallery = PhotoGallery.new()
	gallery.setup(self, null, ROOT_DIR)
	return gallery


func _photo_name(index: int) -> String:
	return "city-1-100-20260105-0000%02d.png" % index


func _photo_path(index: int) -> String:
	return ROOT_DIR.path_join(_photo_name(index))


func _write_fixture(
		name: String, width: int = 8, height: int = 8, shade: int = 0) -> String:
	var path := ROOT_DIR.path_join(name)
	var image := Image.create(width, height, false, Image.FORMAT_RGBA8)
	image.fill(Color(float(shade % 7) / 7.0, 0.3, 0.5, 1.0))
	if image.save_png(ProjectSettings.globalize_path(path)) != OK:
		_failures.append("fixture_save:" + name)
	return path


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


func _is_png(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	var magic := file.get_buffer(8)
	file.close()
	return magic == PackedByteArray([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])


func _sorted_files(directory: String) -> Array:
	var names: Array = []
	var dir := DirAccess.open(directory)
	if dir != null:
		for file in dir.get_files():
			names.append(str(file))
	names.sort()
	return names


## name -> sha256 of the bytes, for the read-only photo folder check.
func _folder_state(directory: String) -> Dictionary:
	var state: Dictionary = {}
	var absolute := ProjectSettings.globalize_path(directory)
	for name in _sorted_files(absolute):
		state[str(name)] = FileAccess.get_sha256(absolute.path_join(str(name)))
	return state


func _file_size(path: String) -> int:
	var file := FileAccess.open(ProjectSettings.globalize_path(path), FileAccess.READ)
	if file == null:
		return 0
	return file.get_length()


func _touch(absolute: String, stamp: String) -> bool:
	var touch := "/usr/bin/touch" if FileAccess.file_exists("/usr/bin/touch") else "touch"
	return OS.execute(touch, ["-t", stamp, absolute]) == 0


func _set_mtime(path: String, stamp: String) -> bool:
	return _touch(ProjectSettings.globalize_path(path), stamp) \
		and int(FileAccess.get_modified_time(path)) > 0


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
