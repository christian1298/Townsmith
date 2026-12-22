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
##   - the global sweep prunes a shard whose source folder vanished, evicts
##     oldest-write-first across shards under a tightened global cap with the
##     same victim on a replay, enforces the global byte cap, removes and
##     counts a corrupt shard file, and `clear_all_thumbnails()` empties every
##     shard;
##   - nothing is ever written into the photo folder (read-only check).
##
## Prints:
##   PHOTO_THUMB_CACHE status=ok checks=<n> hit=1 miss=1 invalidate=1 corrupt=1 evict=1 delete=1 bounded=1 readonly=1 sweep=1 global=1

const PhotoGallery = preload("res://photo_gallery.gd")
const ROOT_DIR := "user://photo_thumb_cache_smoke"

var _checks := 0
var _failures: PackedStringArray = []
var _groups := {
	"hit": true, "miss": true, "invalidate": true, "corrupt": true,
	"evict": true, "delete": true, "bounded": true, "readonly": true,
	"sweep": true, "global": true,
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
		"PHOTO_THUMB_CACHE status=ok checks=%d hit=%d miss=%d invalidate=%d corrupt=%d evict=%d delete=%d bounded=%d readonly=%d sweep=%d global=%d"
		% [
			_checks, int(_groups["hit"]), int(_groups["miss"]),
			int(_groups["invalidate"]), int(_groups["corrupt"]),
			int(_groups["evict"]), int(_groups["delete"]),
			int(_groups["bounded"]), int(_groups["readonly"]),
			int(_groups["sweep"]), int(_groups["global"]),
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
	var names := _cache_files(cache_absolute)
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
	var survivors := _cache_files(ProjectSettings.globalize_path(sixth.cache_dir()))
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

	# --- global sweep: clear-all empties every shard -------------------
	var extra_a := "user://photo_sweep_a"
	_remove_dir(extra_a)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(extra_a))
	_write_fixture_at(extra_a, "a-1-100-20260105-000001.png")
	var gallery_a = _new_gallery_in(extra_a)
	await get_tree().process_frame
	gallery_a.open()
	var shard_root := ProjectSettings.globalize_path("user://photo_thumb_cache")
	var root_shard := shard_root.path_join(ROOT_DIR.sha256_text())
	var a_shard := shard_root.path_join(extra_a.sha256_text())
	var two_shards := not _cache_files(root_shard).is_empty() \
		and not _cache_files(a_shard).is_empty()
	var cleared_all: int = gallery_a.clear_all_thumbnails()
	_check("sweep", two_shards and cleared_all > 0 \
		and gallery_a.cache_sweep_shards() == 0 \
		and gallery_a.cache_sweep_bytes() == 0 \
		and _cache_files(root_shard).is_empty() \
		and _cache_files(a_shard).is_empty(), "sweep.clear_all")
	gallery_a.close()
	gallery_a.dispose()

	# --- global sweep: vanished source folder prunes its shard ---------
	var stale_dir := "user://photo_sweep_stale"
	_remove_dir(stale_dir)
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(stale_dir)
	)
	_write_fixture_at(stale_dir, "stale-1-100-20260105-000001.png")
	var stale_gallery = _new_gallery_in(stale_dir)
	await get_tree().process_frame
	stale_gallery.open()
	stale_gallery.close()
	stale_gallery.dispose()
	var stale_shard := shard_root.path_join(stale_dir.sha256_text())
	var stale_seeded := not _cache_files(stale_shard).is_empty()
	_remove_dir(stale_dir)
	var sweeper = _new_gallery()
	sweeper.set_sweep_bounds(8, 32 * 1024 * 1024)
	var stale_result: Dictionary = sweeper.sweep_disk_cache()
	_check("sweep", stale_seeded \
		and not DirAccess.dir_exists_absolute(stale_shard) \
		and int(stale_result["stale_shards"]) >= 1 \
		and int(stale_result["shards"]) <= 8, "sweep.stale_prune")

	# --- global sweep: deterministic oldest-first cap across shards ----
	var group_dirs := [
		"user://photo_sweep_g1", "user://photo_sweep_g2", "user://photo_sweep_g3",
	]
	var group_stamps := ["202001010000", "202501010000", "203001010000"]
	var group_shards: Array = []
	for group in group_dirs.size():
		var group_dir := str(group_dirs[group])
		_remove_dir(group_dir)
		DirAccess.make_dir_recursive_absolute(
			ProjectSettings.globalize_path(group_dir)
		)
		_write_fixture_at(group_dir, "g%d-100-20260105-000001.png" % group)
		var group_gallery = _new_gallery_in(group_dir)
		await get_tree().process_frame
		group_gallery.open()
		group_gallery.close()
		group_gallery.dispose()
		var group_shard := shard_root.path_join(group_dir.sha256_text())
		group_shards.append(group_shard)
		for name in _cache_files(group_shard):
			_touch(group_shard.path_join(str(name)), str(group_stamps[group]))
	sweeper.set_sweep_bounds(2, 1024 * 1024 * 1024)
	var global_first: Dictionary = sweeper.sweep_disk_cache()
	_check("global", int(global_first["shards"]) <= 2 \
		and int(global_first["evicted"]) >= 1 \
		and not DirAccess.dir_exists_absolute(str(group_shards[0])) \
		and DirAccess.dir_exists_absolute(str(group_shards[2])) \
		and int(global_first["bytes"]) <= 1024 * 1024 * 1024,
		"global.oldest_first")
	var victim_first := str(global_first["evicted_names"][0]) \
		if int(global_first["evicted"]) > 0 else ""
	# Recreate the same oldest shard and pin the same stamp: same victim.
	var replay_gallery = _new_gallery_in(str(group_dirs[0]))
	await get_tree().process_frame
	replay_gallery.open()
	replay_gallery.close()
	replay_gallery.dispose()
	for name in _cache_files(str(group_shards[0])):
		_touch(str(group_shards[0]).path_join(str(name)), "202001010000")
	var global_second: Dictionary = sweeper.sweep_disk_cache()
	var victim_second := str(global_second["evicted_names"][0]) \
		if int(global_second["evicted"]) > 0 else ""
	_check("global", not victim_first.is_empty() \
		and victim_first == victim_second, "global.deterministic")

	# --- global sweep: byte cap and corrupt shard file -----------------
	sweeper.set_sweep_bounds(8, 1)
	var byte_result: Dictionary = sweeper.sweep_disk_cache()
	_check("global", int(byte_result["bytes"]) == 0 \
		and int(byte_result["shards"]) == 0, "global.byte_cap")
	var corrupt_shard := shard_root.path_join("sweep-corrupt")
	DirAccess.make_dir_recursive_absolute(corrupt_shard)
	_write_text(corrupt_shard.path_join("thumb-corrupt.png"), "not a png")
	_write_text(corrupt_shard.path_join("source.txt"), ROOT_DIR)
	var corrupt_before := int(sweeper.cache_sweep_corrupt())
	var corrupt_result: Dictionary = sweeper.sweep_disk_cache()
	_check("sweep", int(corrupt_result["corrupt"]) >= 1 \
		and int(sweeper.cache_sweep_corrupt()) == corrupt_before + 1 \
		and not FileAccess.file_exists(
			corrupt_shard.path_join("thumb-corrupt.png")), "sweep.corrupt")
	sweeper.set_sweep_bounds(0, 0)
	for group_dir in group_dirs:
		_remove_dir(str(group_dir))
	_remove_dir(extra_a)
	_remove_dir(ROOT_DIR)


func _new_gallery():
	return _new_gallery_in(ROOT_DIR)


func _new_gallery_in(directory: String):
	var gallery = PhotoGallery.new()
	gallery.setup(self, null, directory)
	return gallery


func _photo_name(index: int) -> String:
	return "city-1-100-20260105-0000%02d.png" % index


func _photo_path(index: int) -> String:
	return ROOT_DIR.path_join(_photo_name(index))


func _write_fixture(
		name: String, width: int = 8, height: int = 8, shade: int = 0) -> String:
	return _write_fixture_at(ROOT_DIR, name, width, height, shade)


func _write_fixture_at(
		directory: String, name: String, width: int = 8, height: int = 8,
		shade: int = 0) -> String:
	var path := directory.path_join(name)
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


## Thumbnail PNGs only: a shard also carries its `source.txt` folder marker.
func _cache_files(directory: String) -> Array:
	var names: Array = []
	for name in _sorted_files(directory):
		var text := str(name)
		if text.begins_with("thumb-") and text.ends_with(".png"):
			names.append(text)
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
