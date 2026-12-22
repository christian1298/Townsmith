extends RefCounted

## Photo-mode gallery: a read-only browser over the local screenshot folder.
##
## Contract (docs/102 §4, docs/101, docs/100 B-32):
## - Lists the newest `MAX_ENTRIES` (24) readable PNGs in `user://screenshots/`,
##   each as a focusable thumbnail button. The candidate set is always selected
##   with the existing newest-first order (capture stamp, modified time, `-N`
##   collision sequence, filename) before applying the session sort mode:
##   Newest (default), Oldest (exact reverse of newest with its deterministic
##   tie-break), or Name A-Z (case-insensitive filename, raw filename then
##   newest-first tie-break). Sorting only reorders the capped candidate set,
##   never decodes or recaches; opening resets the mode to Newest.
## - The Sort control is a focusable cycle button above the grid (focus ring,
##   Tab/Shift+Tab or Up at the top row). Enter/Space/A cycles forward,
##   Left/Right while Sort owns focus cycles backward/forward, and Down returns
##   to the grid. Every sort swap is immediate (no tween, so reduced motion has
##   nothing to shorten) and announces a bounded polite update.
## - The focus ring is `grid → Sort → Copy path → Copy metadata → Export TSV
##   → Delete all → grid` (`FOCUS_RING`). **Copy path** is a focusable action in
##   the same action bar between Sort and Delete all, visible/enabled/focusable
##   only while the gallery is open on a readable selected entry (hidden/disabled
##   when empty, missing, or with no selection; focus falls back to the grid or
##   root). It writes nothing: activating it (click, Enter/Space/A, or Ctrl+C
##   while the gallery owns input) copies the selected photo's exact absolute OS
##   filesystem path (`ProjectSettings.globalize_path(selected_path())`, no
##   quotes or trailing newline) to the OS clipboard through a headless/
##   injectable seam that records the exact text, request count, and result.
##   Headless/no-clipboard runs report the unavailable clipboard honestly in
##   localized bounded status/live copy while still recording the exact text.
##   The button lives in the gallery action bar (covered by the preview
##   overlay); Ctrl+C during a preview copies the active preview photo's path
##   because the grid selection stays synced with the slideshow, and Enter/A
##   in a preview still closes it.
## - **Copy metadata** and **Export TSV** are focusable read-only actions beside
##   Copy path. They export the full modeled gallery list (sorted by stable
##   path/name identity, independent of active sort, selection, slideshow, and
##   preview) as deterministic localized TSV with escaped fields, summary
##   rows, and `—` plus explicit Missing reasons for absent fields. Copy records
##   the exact TSV in the clipboard seam; export writes atomically via `.tmp` +
##   rename to `user://exports/photo_gallery.tsv` (injectable directory and
##   1,024-row / 1 MiB limits) without mutating photos, cache, saves, or stores.
## - Owns no input: the world scene routes keys and pads here, so the module
##   stays testable headless. Arrows move the selection, Enter previews, Delete
##   asks for a confirmation whose default is Cancel, Back closes the preview
##   first and the gallery second.
## - Everything is local files and presentation. It never writes, renames, or
##   opens a world/save/simulation store, and deleting a photo touches only the
##   PNG the player picked. Delete all uses the same Cancel-default dialog and
##   removes only the currently listed readable PNG entries inside the gallery
##   directory, reporting removed/failed/total counts and keeping failed or
##   unreadable files in place.
## - A missing folder, an empty folder, and a corrupt PNG are normal states:
##   the folder reads as zero photos, a corrupt file is counted and skipped,
##   and neither raises, crashes, or shows a broken thumbnail.
## - A preview is a slideshow over the same visible list: Left/Right (pad
##   left/right/LB/RB) step previous/next and wrap at both ends, while
##   Home/End clamp to the first/last visible photo. Unreadable neighbors are
##   skipped and dropped on refresh, the grid selection stays synced, and
##   each move updates the texture, caption, and polite preview announcement.
##   Delete during a preview removes only that PNG and keeps the preview on
##   the adjacent neighbor, closing it only when the list becomes empty.
## - The overlay lives on its own CanvasLayer above photo mode (88) and below
##   the pause overlay (90), and it is hidden unless opened.
## - Thumbnail textures come from a two-level bounded cache keyed by path +
##   modification time + file size + load settings, so reopening or refreshing
##   the 24-photo grid reuses decoded textures. L1 is the in-memory LRU
##   (24 entries / 8 MiB); L2 is a persistent PNG thumbnail store under
##   `user://photo_thumb_cache/<folder-hash>/`, so a new gallery session (or
##   the next app launch) does not re-decode unchanged photos either. L2 is
##   bounded by entry count and bytes with deterministic oldest-write-first
##   eviction and a filename tie-break, is pruned when photos are deleted,
##   renamed, or replaced (mtime + size identity), and never writes into the
##   photo folder. A corrupt or unreadable L2 entry is deleted, counted, and
##   replaced by a fresh decode; a failed L2 read/write degrades to a normal
##   decode and never crashes. `clear_disk_cache()` removes every L2 file
##   safely. The sharded store is also globally bounded (8 shards / 32 MiB
##   default): cache initialization sweeps shards whose source folder vanished,
##   drops corrupt shard files, and evicts oldest-write-first across shards
##   with a stable shard/filename tie-break; `clear_all_thumbnails()` removes
##   every shard.

const UiDirection = preload("res://ui_direction.gd")
const MAX_ENTRIES := 24
const GRID_COLUMNS := 6
## Above photo mode (88), below the pause overlay (90).
const LAYER := 89
const THUMB_SIZE := Vector2(112, 63)
const EXT := ".png"
const A11Y_LIVE_POLITE := 1
## The grid displays THUMB_SIZE, so decoding to a 2x bounded thumbnail keeps a
## 24-photo grid's cache small even for full-resolution captures.
const CACHE_THUMB_WIDTH := 224
const CACHE_THUMB_HEIGHT := 126
const CACHE_LOAD_KEY := "v1:png:224x126:bilinear"
const SORT_NEWEST := "newest"
const SORT_OLDEST := "oldest"
const SORT_NAME := "name"
const SORT_MODES: Array[String] = [SORT_NEWEST, SORT_OLDEST, SORT_NAME]
const CONFIRM_ACTION_DELETE := "delete"
const CONFIRM_ACTION_DELETE_ALL := "delete_all"
const FOCUS_RING: Array[String] = [
	"grid", "sort", "copy_path", "copy_metadata", "export_tsv", "delete_all",
]
const A11Y_MAX := 120
const A11Y_STATUS_MAX := 160
const A11Y_DESC_MAX := 240
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "photo_gallery.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1_048_576
const EXPORT_DASH := "—"
## One cache slot per grid entry, plus an approximate-memory ceiling. Each
## entry's bytes are its pixel data plus a small texture/metadata overhead.
const CACHE_MAX_ENTRIES := MAX_ENTRIES
const CACHE_MAX_BYTES := 8 * 1024 * 1024
const CACHE_ENTRY_OVERHEAD_BYTES := 512
## L2: persistent encoded thumbnails under the user data directory, keyed by
## the same identity as L1. Four grids' worth of entries and a small byte
## ceiling keep the folder cheap to scan; eviction is oldest-write-first with
## a filename tie-break so the same inputs always leave the same files.
const CACHE_DISK_DIR := "user://photo_thumb_cache"
const CACHE_DISK_PREFIX := "thumb-"
const CACHE_DISK_EXT := ".png"
const CACHE_DISK_MAX_ENTRIES := 96
const CACHE_DISK_MAX_BYTES := 16 * 1024 * 1024
## The store is sharded per photo folder, so the shard count grows with
## distinct folders. A sweep on cache initialization prunes shards whose
## source folder vanished and enforces this global budget: eight shards and
## 32 MiB (two full per-shard stores) by default. Eviction is oldest-write-
## first across every shard, with a shard name then filename tie-break, so the
## same file set always yields the same victims. `source.txt` in a shard maps
## its sha256 name back to the folder; shards written by an older build have no
## marker, are never existence-pruned, but still count toward the budget.
const CACHE_DISK_GLOBAL_MAX_SHARDS := 8
const CACHE_DISK_GLOBAL_MAX_BYTES := 32 * 1024 * 1024
const CACHE_DISK_SOURCE_FILE := "source.txt"

var _host: Node
var _i18n
var _directory := "user://screenshots"
var _layer: CanvasLayer
var _root: Control
var _title: Label
var _count_label: Label
var _empty_label: Label
var _sort_row: HBoxContainer
var _sort_button: Button
var _copy_path_button: Button
var _copy_metadata_button: Button
var _export_tsv_button: Button
var _grid: GridContainer
var _hint: Label
var _a11y: Label
var _preview_root: Control
var _preview_rect: TextureRect
var _preview_caption: Label
var _preview_hint: Label
var _preview_close: Button
var _confirm_root: Control
var _confirm_label: Label
var _cancel_button: Button
var _delete_button: Button
var _delete_all_button: Button
var _status_label: Label
var _confirm_title: Label
var _confirm_action := CONFIRM_ACTION_DELETE
var _status := ""
var _last_delete_result: Dictionary = {}
var _buttons: Array = []
var _entries: Array = []
var _index := 0
var _sort_mode := SORT_NEWEST
var _focus_area := "grid"
var _preview_index := -1
var _confirm := false
var _confirm_focus := "cancel"
var _corrupt := 0
var _last_deleted := ""
var _announce_count := 0
var _open := false
var _last_copied_text := ""
var _copy_requests := 0
var _last_copy_result: Dictionary = {}
var _clipboard_writer: Callable
var _metadata_copy_requests := 0
var _export_requests := 0
var _last_copied_metadata_text := ""
var _last_metadata_copy_result: Dictionary = {}
var _last_exported_text := ""
var _last_export_path := ""
var _last_export_result: Dictionary = {}
var _export_dir := ""
var _export_max_rows := MAX_EXPORT_ROWS
var _export_max_bytes := MAX_EXPORT_BYTES
## path -> {key, modified, size, bytes, texture}; _cache_order is LRU -> MRU.
var _cache: Dictionary = {}
var _cache_order: Array = []
var _cache_bytes := 0
var _cache_hits := 0
var _cache_misses := 0
var _cache_decodes := 0
var _cache_evictions := 0
var _cache_invalidations := 0
## L2 persistent store state. _disk_names is the sorted on-disk file list and
## _disk_bytes its total size, refreshed after every write/delete/scan.
var _disk_enabled := true
var _disk_max_entries := CACHE_DISK_MAX_ENTRIES
var _disk_max_bytes := CACHE_DISK_MAX_BYTES
var _disk_names: Array = []
var _disk_bytes := 0
var _disk_hits := 0
var _disk_misses := 0
var _disk_writes := 0
var _disk_evictions := 0
var _disk_deletes := 0
var _disk_corrupt := 0
var _disk_write_failures := 0
## Global sweep state: the explicit budget (test-tightenable), the once-per-
## instance automatic sweep guard, cumulative counters, and the last post-sweep
## totals across every shard.
var _sweep_max_shards := CACHE_DISK_GLOBAL_MAX_SHARDS
var _sweep_max_bytes := CACHE_DISK_GLOBAL_MAX_BYTES
var _sweep_done := false
var _sweep_runs := 0
var _sweep_stale_shards := 0
var _sweep_evicted := 0
var _sweep_corrupt := 0
var _sweep_shards := 0
var _sweep_bytes := 0
var _sweep_last: Dictionary = {}


## Build the overlay on the host scene. `directory` is a Godot path
## (`user://screenshots`) so every file operation stays inside the user data
## directory; the module never accepts an absolute override.
func setup(host: Node, i18n, directory: String = "user://screenshots") -> void:
	_host = host
	_i18n = i18n
	_directory = directory if directory.begins_with("user://") else "user://screenshots"
	_build_ui()
	apply_direction(str(_i18n.direction()) if _i18n != null and _i18n.has_method("direction") else "ltr")


## Mirror/unmirror the gallery modal root (docs/16 §11c).
func apply_direction(direction: String) -> void:
	if _root != null and is_instance_valid(_root):
		UiDirection.apply_root(_root, direction)


func is_open() -> bool:
	return _open


func visible_count() -> int:
	return _entries.size()


func corrupt_count() -> int:
	return _corrupt


func focused_index() -> int:
	return _index if not _entries.is_empty() else -1


func focused_button() -> Button:
	if _index < 0 or _index >= _buttons.size():
		return null
	return _buttons[_index]


func selected_path() -> String:
	if _entries.is_empty():
		return ""
	return str(_entries[_index]["path"])


func selected_name() -> String:
	if _entries.is_empty():
		return ""
	return str(_entries[_index]["name"])


func preview_visible() -> bool:
	return _preview_index >= 0


func preview_index() -> int:
	return _preview_index if _preview_index >= 0 else -1


func preview_name() -> String:
	if _preview_index < 0 or _preview_caption == null:
		return ""
	return str(_preview_caption.text)


func preview_texture() -> Texture2D:
	if _preview_index < 0 or _preview_rect == null:
		return null
	return _preview_rect.texture


func preview_hint_text() -> String:
	if _preview_hint == null:
		return ""
	return str(_preview_hint.text)


func preview_hint_node() -> Label:
	return _preview_hint


func preview_close_button() -> Button:
	return _preview_close


func confirm_visible() -> bool:
	return _confirm


## `cancel` is the default: the confirmation always opens on Cancel.
func confirm_focus() -> String:
	return _confirm_focus


func cancel_button() -> Button:
	return _cancel_button


func delete_button() -> Button:
	return _delete_button


func delete_all_button() -> Button:
	return _delete_all_button


func delete_all_enabled() -> bool:
	return _delete_all_button != null and not _delete_all_button.disabled \
		and not _entries.is_empty()


func delete_all_focused() -> bool:
	return _open and _focus_area == "delete_all" and not _confirm \
		and _preview_index < 0 and delete_all_enabled()


func confirm_action() -> String:
	return _confirm_action


func confirm_title_text() -> String:
	return str(_confirm_title.text) if _confirm_title != null else ""


func confirm_text() -> String:
	return str(_confirm_label.text) if _confirm_label != null else ""


func status_text() -> String:
	return _status


func status_label() -> Label:
	return _status_label


func last_delete_result() -> Dictionary:
	return _last_delete_result.duplicate(true)


func last_deleted() -> String:
	return _last_deleted


func announce_count() -> int:
	return _announce_count


func live_region() -> Label:
	return _a11y


func sort_mode() -> String:
	return _sort_mode


func sort_modes() -> Array:
	return SORT_MODES.duplicate()


func sort_button() -> Button:
	return _sort_button


func sort_label_text() -> String:
	return str(_sort_button.text) if _sort_button != null else ""


func sort_focused() -> bool:
	return _open and _focus_area == "sort" and not _confirm and _preview_index < 0


func copy_path_button() -> Button:
	return _copy_path_button


func copy_path_label_text() -> String:
	return str(_copy_path_button.text) if _copy_path_button != null else ""


## True only while the gallery is open on a readable selected entry; the
## button is enabled/focusable only then (hidden/disabled otherwise).
func copy_path_enabled() -> bool:
	return _open and _root != null and not _entries.is_empty() \
		and _selected_entry_readable()


func copy_path_focused() -> bool:
	return _open and _focus_area == "copy_path" and not _confirm \
		and _preview_index < 0 and copy_path_enabled()


func last_copied_text() -> String:
	return _last_copied_text


func last_copy_result() -> Dictionary:
	return _last_copy_result.duplicate(true)


func copy_requests() -> int:
	return _copy_requests


func copy_metadata_button() -> Button:
	return _copy_metadata_button


func export_tsv_button() -> Button:
	return _export_tsv_button


## Canonical aliases matching the other panel Copy / Export controls.
func copy_button() -> Button:
	return _copy_metadata_button


func export_button() -> Button:
	return _export_tsv_button


func copy_metadata_label_text() -> String:
	return str(_copy_metadata_button.text) if _copy_metadata_button != null else ""


func export_tsv_label_text() -> String:
	return str(_export_tsv_button.text) if _export_tsv_button != null else ""


func copy_metadata_enabled() -> bool:
	return _metadata_actions_ready()


func export_tsv_enabled() -> bool:
	return _metadata_actions_ready()


func metadata_actions_enabled() -> bool:
	return _metadata_actions_ready()


func copy_metadata_focused() -> bool:
	return _open and _focus_area == "copy_metadata" and not _confirm \
		and _preview_index < 0 and copy_metadata_enabled()


func export_tsv_focused() -> bool:
	return _open and _focus_area == "export_tsv" and not _confirm \
		and _preview_index < 0 and export_tsv_enabled()


func metadata_focused_action() -> String:
	if copy_metadata_focused():
		return "copy_metadata"
	if export_tsv_focused():
		return "export_tsv"
	return ""


func last_copied_metadata_text() -> String:
	return _last_copied_metadata_text


func last_metadata_copy_result() -> Dictionary:
	return _last_metadata_copy_result.duplicate(true)


func last_exported_text() -> String:
	return _last_exported_text


func last_export_path() -> String:
	return _last_export_path


func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


func metadata_copy_requests() -> int:
	return _metadata_copy_requests


func export_requests() -> int:
	return _export_requests


## Override the export directory for tests; empty restores `user://exports`.
func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds; non-positive values restore defaults.
func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


func export_filename() -> String:
	return EXPORT_FILENAME


func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(export_filename())


## Injectable clipboard seam for tests: `writer` receives the exact text and
## returns a Dictionary `{clipboard, written, reason}` or a bool (written).
## Pass an invalid Callable to restore the real DisplayServer behavior.
func set_clipboard_writer(writer: Callable) -> void:
	_clipboard_writer = writer


func focus_area() -> String:
	if _confirm:
		return "confirm"
	if _preview_index >= 0:
		return "preview"
	if _entries.is_empty() or not _open:
		return "root"
	return _focus_area


func focus_ring_style_ok() -> bool:
	if _sort_button == null or not _sort_button.has_theme_stylebox_override("focus"):
		return false
	if _copy_path_button == null \
			or not _copy_path_button.has_theme_stylebox_override("focus"):
		return false
	for action in [_copy_metadata_button, _export_tsv_button]:
		if action == null or not action.has_theme_stylebox_override("focus"):
			return false
	if _delete_all_button == null \
			or not _delete_all_button.has_theme_stylebox_override("focus"):
		return false
	for button in _buttons:
		if button == null or not button.has_theme_stylebox_override("focus"):
			return false
	return true


## Read-only thumbnail cache diagnostics for tests.
func cache_hits() -> int:
	return _cache_hits


func cache_misses() -> int:
	return _cache_misses


func cache_decode_count() -> int:
	return _cache_decodes


func cache_entries() -> int:
	return _cache.size()


func cache_bytes() -> int:
	return _cache_bytes


func cache_limit_entries() -> int:
	return CACHE_MAX_ENTRIES


func cache_limit_bytes() -> int:
	return CACHE_MAX_BYTES


func cache_evictions() -> int:
	return _cache_evictions


func cache_invalidations() -> int:
	return _cache_invalidations


## L2 persistent-cache diagnostics and test hooks.
func cache_dir() -> String:
	return _disk_dir()


func cache_disk_enabled() -> bool:
	return _disk_enabled


func cache_disk_hits() -> int:
	return _disk_hits


func cache_disk_misses() -> int:
	return _disk_misses


func cache_disk_writes() -> int:
	return _disk_writes


func cache_disk_evictions() -> int:
	return _disk_evictions


func cache_disk_deletes() -> int:
	return _disk_deletes


func cache_disk_corrupt() -> int:
	return _disk_corrupt


func cache_disk_write_failures() -> int:
	return _disk_write_failures


func cache_disk_entries() -> int:
	return _disk_names.size()


func cache_disk_bytes() -> int:
	return _disk_bytes


func cache_disk_limit_entries() -> int:
	return _disk_max_entries


func cache_disk_limit_bytes() -> int:
	return _disk_max_bytes


## Sorted file names currently in this gallery's L2 folder.
func cache_disk_names() -> Array:
	return _disk_names.duplicate()


## Global sweep diagnostics: runs, pruned stale shards, evicted files, corrupt
## files removed, and the post-sweep shard/byte totals across every shard.
func cache_sweep_runs() -> int:
	return _sweep_runs


func cache_sweep_stale_shards() -> int:
	return _sweep_stale_shards


func cache_sweep_evicted() -> int:
	return _sweep_evicted


func cache_sweep_corrupt() -> int:
	return _sweep_corrupt


func cache_sweep_shards() -> int:
	return _sweep_shards


func cache_sweep_bytes() -> int:
	return _sweep_bytes


func cache_sweep_limit_shards() -> int:
	return _sweep_max_shards


func cache_sweep_limit_bytes() -> int:
	return _sweep_max_bytes


## Last sweep's full result (counts, limits, totals, and removed names).
func cache_sweep_last() -> Dictionary:
	return _sweep_last.duplicate(true)


## Test hook: tighten/restore the global L2 budget; non-positive values restore
## the shipped defaults. The next automatic or explicit sweep enforces it.
func set_sweep_bounds(max_shards: int, max_bytes: int) -> void:
	_sweep_max_shards = max_shards if max_shards > 0 \
		else CACHE_DISK_GLOBAL_MAX_SHARDS
	_sweep_max_bytes = max_bytes if max_bytes > 0 \
		else CACHE_DISK_GLOBAL_MAX_BYTES


## Test hook: disable L2 (a normal decode still succeeds) or re-enable it.
func set_disk_cache_enabled(enabled: bool) -> void:
	_disk_enabled = enabled
	if enabled:
		_refresh_disk_index()
	else:
		_disk_names.clear()
		_disk_bytes = 0


## Test hook: tighten/restore the L2 bounds; non-positive values restore the
## shipped defaults. Trims immediately so bounds hold before the next write.
func set_disk_cache_bounds(max_entries: int, max_bytes: int) -> void:
	_disk_max_entries = max_entries if max_entries > 0 else CACHE_DISK_MAX_ENTRIES
	_disk_max_bytes = max_bytes if max_bytes > 0 else CACHE_DISK_MAX_BYTES
	_refresh_disk_index()
	_trim_disk_cache()


## Remove every L2 file for this gallery folder. The folder itself, photos,
## saves, and the L1 memory cache are untouched; the next open re-decodes.
func clear_disk_cache() -> int:
	var removed := 0
	_refresh_disk_index()
	for name in _disk_names.duplicate():
		var size := _disk_file_size(str(name))
		if _disk_remove_file(_disk_absolute(str(name))):
			_disk_drop_name(str(name), size)
			removed += 1
			_disk_deletes += 1
	var absolute_dir := ProjectSettings.globalize_path(_disk_dir())
	if DirAccess.dir_exists_absolute(absolute_dir):
		var source := absolute_dir.path_join(CACHE_DISK_SOURCE_FILE)
		if FileAccess.file_exists(source):
			DirAccess.remove_absolute(source)
		DirAccess.remove_absolute(absolute_dir)
	return removed


## Remove every L2 shard under `user://photo_thumb_cache` (all photo folders),
## not just this gallery's. Returns the number of thumbnail files removed.
## Photos, saves, the L1 memory cache, and the shard root itself are kept; the
## next open re-decodes. Works even while L2 is disabled.
func clear_all_thumbnails() -> int:
	var removed := 0
	for shard in _shard_dirs():
		var absolute_dir := ProjectSettings.globalize_path(
			CACHE_DISK_DIR.path_join(shard)
		)
		var dir := DirAccess.open(absolute_dir)
		if dir != null:
			for file in dir.get_files():
				var name := str(file)
				if DirAccess.remove_absolute(
						absolute_dir.path_join(name)) != OK:
					continue
				if _is_disk_cache_name(name):
					removed += 1
		DirAccess.remove_absolute(absolute_dir)
	_disk_names.clear()
	_disk_bytes = 0
	_sweep_shards = 0
	_sweep_bytes = 0
	return removed


## One read-only snapshot of the cache counters, limits, and LRU order.
func cache_snapshot() -> Dictionary:
	return {
		"entries": _cache.size(),
		"limit_entries": CACHE_MAX_ENTRIES,
		"bytes": _cache_bytes,
		"limit_bytes": CACHE_MAX_BYTES,
		"hits": _cache_hits,
		"misses": _cache_misses,
		"decodes": _cache_decodes,
		"evictions": _cache_evictions,
		"invalidations": _cache_invalidations,
		"load_key": CACHE_LOAD_KEY,
		"paths": _cache_order.duplicate(),
		"disk_enabled": _disk_enabled,
		"disk_dir": _disk_dir(),
		"disk_entries": _disk_names.size(),
		"disk_limit_entries": _disk_max_entries,
		"disk_bytes": _disk_bytes,
		"disk_limit_bytes": _disk_max_bytes,
		"disk_hits": _disk_hits,
		"disk_misses": _disk_misses,
		"disk_writes": _disk_writes,
		"disk_evictions": _disk_evictions,
		"disk_deletes": _disk_deletes,
		"disk_corrupt": _disk_corrupt,
		"disk_write_failures": _disk_write_failures,
		"disk_names": _disk_names.duplicate(),
		"sweep_runs": _sweep_runs,
		"sweep_stale_shards": _sweep_stale_shards,
		"sweep_evicted": _sweep_evicted,
		"sweep_corrupt": _sweep_corrupt,
		"sweep_shards": _sweep_shards,
		"sweep_bytes": _sweep_bytes,
		"sweep_limit_shards": _sweep_max_shards,
		"sweep_limit_bytes": _sweep_max_bytes,
	}


## Scan the folder and rebuild the grid. Returns the number of listed photos.
## A missing folder, an unreadable folder, and a corrupt PNG are all quiet:
## the first two list zero photos and the corrupt file is counted, skipped.
func refresh() -> int:
	_free_buttons()
	_entries.clear()
	_corrupt = 0
	var files := _scan_photo_files()
	_prune_cache(files)
	_prune_disk_cache(files)
	var pending: Array = []
	for item in files:
		var path := str(item["path"])
		var name := str(item["name"])
		var modified := int(item["modified"])
		var size := int(item["size"])
		var thumb := _thumbnail_for(path, modified, size)
		if thumb.is_empty():
			_corrupt += 1
			continue
		pending.append({
			"path": path,
			"name": name,
			"modified": modified,
			"size": size,
			"texture": thumb["texture"],
			"_cache_key": str(thumb["key"]),
			"_cache_hit": bool(thumb["hit"]),
			"_cache_bytes": int(thumb.get("bytes", 0)),
			"_cache_size": size,
		})
	pending.sort_custom(_newest_first)
	if pending.size() > MAX_ENTRIES:
		pending.resize(MAX_ENTRIES)
	_finalize_cache(pending)
	for entry in pending:
		entry.erase("_cache_key")
		entry.erase("_cache_hit")
		entry.erase("_cache_bytes")
		entry.erase("_cache_size")
	_entries = pending
	_sort_entries_for_mode()
	_build_buttons()
	_index = clampi(_index, 0, maxi(_entries.size() - 1, 0))
	if _entries.is_empty() and (_focus_area == "sort" \
			or _focus_area == "copy_path" \
			or _focus_area == "copy_metadata" \
			or _focus_area == "export_tsv" \
			or _focus_area == "delete_all"):
		_focus_area = "grid"
	_apply_labels()
	_sync_empty_state()
	return _entries.size()


## Open the overlay on the current folder, selecting the newest photo.
func open() -> bool:
	if _open or _root == null:
		return false
	_index = 0
	_sort_mode = SORT_NEWEST
	_focus_area = "grid"
	_set_status("")
	_last_delete_result = {}
	refresh()
	_open = true
	_root.visible = true
	_sync_empty_state()
	_sync_focus()
	_announce(_t("base.ui.photo.gallery.a11y", "Photo gallery"))
	return true


## Close the overlay, its preview, and any pending confirmation.
func close() -> bool:
	if not _open:
		return false
	_close_preview_state()
	_close_confirm_state()
	_root.visible = false
	_open = false
	_sync_copy_path_state()
	_sync_metadata_actions_state()
	var owner := _host.get_viewport().gui_get_focus_owner() if _host != null else null
	if owner != null and _root.is_ancestor_of(owner):
		owner.release_focus()
	return true


## Release the overlay's nodes. The world scene calls this only for a
## throwaway instance; the main gallery lives as long as the world.
func dispose() -> void:
	if _layer != null and is_instance_valid(_layer):
		_layer.queue_free()
	_layer = null
	_root = null
	_buttons.clear()
	_entries.clear()
	_clear_cache()
	_open = false


## Move the grid selection by `step`, wrapping. Left/Right pass 1, Up/Down
## pass `GRID_COLUMNS`. While the confirmation is open the same arrows move
## its focus instead, so one handler covers both states. While a preview is
## open the slideshow owns Left/Right/Home/End via `preview_step`, so this
## grid selection call stays a quiet no-op.
func move_selection(step: int) -> int:
	if _confirm:
		focus_confirm(step)
		return focused_index()
	if _preview_index >= 0 or _entries.is_empty() or step == 0:
		return focused_index()
	_focus_area = "grid"
	_index = posmod(_index + step, _entries.size())
	_sync_focus()
	return _index


## Enter/A: confirm the delete when the confirmation is up, close the preview
## when one is showing, otherwise preview the selected photo.
func activate() -> bool:
	if _confirm:
		return activate_confirm()
	if _preview_index >= 0:
		close_preview()
		return true
	if sort_focused():
		return cycle_sort(1, true) != ""
	if copy_path_focused():
		copy_selected_path()
		return true
	if copy_metadata_focused():
		copy_photo_metadata()
		return true
	if export_tsv_focused():
		export_photo_metadata()
		return true
	if delete_all_focused():
		return request_delete_all()
	return preview()


## Copy the selected photo's exact absolute OS filesystem path
## (`ProjectSettings.globalize_path(selected_path())`) to the clipboard. The
## gallery stays read-only: nothing is written, renamed, or deleted, and the
## path always comes from the screened `_entries` snapshot inside the gallery
## directory. Works for the grid selection and, because the slideshow keeps
## `_index` synced, the active preview photo. Empty/missing/closed calls
## refuse with localized bounded status/live copy and no clipboard write.
## Headless/no-clipboard runs record the exact text in `_last_copied_text`/
## result but report `status=unavailable` honestly. An injectable writer
## (`set_clipboard_writer`) overrides the DisplayServer seam for tests.
func copy_selected_path() -> Dictionary:
	_copy_requests += 1
	_sync_copy_path_state()
	var result := {
		"ok": false,
		"status": "closed",
		"reason": "closed",
		"text": "",
		"clipboard": false,
		"written": false,
		"name": "",
		"path": "",
		"message": "",
	}
	var reason := ""
	var name := selected_name()
	if _root == null or not _open:
		reason = "closed"
	elif _entries.is_empty():
		reason = "unavailable" if _directory_unavailable() else "empty"
	elif _index < 0 or _index >= _entries.size():
		reason = "no_selection"
	elif not _selected_entry_readable():
		reason = "missing"
	if not reason.is_empty():
		var refusal := _bounded(_copy_refusal_message(reason, name))
		result["status"] = reason
		result["reason"] = reason
		result["name"] = name
		result["message"] = refusal
		_last_copy_result = result
		_set_status(refusal)
		_announce(refusal)
		if _open and _focus_area == "copy_path" and not copy_path_focused():
			_sync_focus()
		return result
	var entry: Dictionary = _entries[_index]
	var path := str(entry["path"])
	name = str(entry["name"])
	var absolute := ProjectSettings.globalize_path(path)
	if absolute.is_empty():
		var refusal := _bounded(_copy_refusal_message("missing", name))
		result["status"] = "missing"
		result["reason"] = "missing"
		result["name"] = name
		result["message"] = refusal
		_last_copy_result = result
		_set_status(refusal)
		_announce(refusal)
		if _open and _focus_area == "copy_path" and not copy_path_focused():
			_sync_focus()
		return result
	result["ok"] = true
	result["name"] = name
	result["path"] = path
	result["text"] = absolute
	var clip := _write_clipboard(absolute)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["status"] = "copied" if bool(clip.get("written", false)) else "unavailable"
	result["reason"] = str(clip.get("reason", ""))
	_last_copied_text = absolute
	var msg: String
	if str(result["status"]) == "copied":
		msg = _t(
			"base.ui.photo.gallery.copied",
			"Copied path for {name}",
			{"name": name}
		)
	else:
		msg = _t(
			"base.ui.photo.gallery.copy_clipboard_unavailable",
			"Clipboard unavailable; path for {name} recorded",
			{"name": name}
		)
	msg = _bounded(msg)
	result["message"] = msg
	_last_copy_result = result
	_set_status(msg)
	_announce(msg)
	return result


func _selected_entry_readable() -> bool:
	if _entries.is_empty() or _index < 0 or _index >= _entries.size():
		return false
	var entry: Dictionary = _entries[_index]
	if not _is_allowed_gallery_entry(entry):
		return false
	return FileAccess.file_exists(str(entry["path"]))


func _copy_refusal_message(reason: String, name: String) -> String:
	match reason:
		"closed":
			return _t(
				"base.ui.photo.gallery.copy_closed",
				"Photo gallery is closed"
			)
		"unavailable":
			return _t(
				"base.ui.photo.gallery.copy_folder_unavailable",
				"Photo folder unavailable"
			)
		"missing":
			return _t(
				"base.ui.photo.gallery.copy_missing",
				"Photo not found: {name}",
				{"name": name}
			)
		_:
			return _t(
				"base.ui.photo.gallery.copy_empty",
				"No photo to copy"
			)


## Headless/injectable clipboard seam. In normal play this writes through
## `DisplayServer.clipboard_set`; headless (and no-clipboard) runs report the
## unavailable outcome without pretending the OS clipboard was written.
func _write_clipboard(text: String) -> Dictionary:
	if _clipboard_writer.is_valid():
		var injected = _clipboard_writer.call(text)
		if injected is Dictionary:
			var injected_dict: Dictionary = injected
			var written := bool(injected_dict.get(
				"written", injected_dict.get("clipboard", false)
			))
			return {
				"clipboard": bool(injected_dict.get("clipboard", written)),
				"written": written,
				"reason": str(injected_dict.get(
					"reason", "" if written else "no_clipboard"
				)),
			}
		var accepted := bool(injected)
		return {
			"clipboard": accepted,
			"written": accepted,
			"reason": "" if accepted else "no_clipboard",
		}
	var headless := DisplayServer.get_name() == "headless"
	var has_clipboard := DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD)
	if not headless and has_clipboard:
		DisplayServer.clipboard_set(text)
		return {"clipboard": true, "written": true, "reason": ""}
	return {
		"clipboard": false,
		"written": false,
		"reason": "headless" if headless else "no_clipboard",
	}


# --- metadata copy / export ------------------------------------------------

func _metadata_actions_ready() -> bool:
	if not _open or _root == null:
		return false
	if not _root.visible or not _root.is_visible_in_tree():
		return false
	if _directory_unavailable():
		return false
	return not _modeled_export_entries().is_empty()


func _metadata_missing_status() -> String:
	if _root == null or not _open:
		return "closed"
	if not _root.visible or not _root.is_visible_in_tree():
		return "hidden"
	if _directory_unavailable():
		return "unavailable"
	if _modeled_export_entries().is_empty():
		return "empty"
	return ""


func _metadata_missing_message(status: String, kind: String) -> String:
	var is_copy := kind == "copy"
	var prefix := "base.ui.photo.gallery.metadata_copy_" if is_copy \
		else "base.ui.photo.gallery.metadata_export_"
	var fallback := ""
	match status:
		"empty":
			fallback = "No photos to copy" if is_copy else "No photos to export"
		"closed":
			fallback = "Photo gallery is closed"
		"hidden":
			fallback = "Photo gallery is hidden"
		_:
			fallback = "Photo folder unavailable"
	return _bounded(_t(prefix + status, fallback))


## Every modeled gallery entry, sorted by stable path/name identity so the
## export is independent of the active UI sort mode, grid selection, and any
## open preview slideshow.
func _modeled_export_entries() -> Array:
	var out: Array = []
	for raw in _entries:
		if raw is Dictionary:
			out.append(raw)
	out.sort_custom(_export_entry_before)
	return out


func _export_entry_before(a: Dictionary, b: Dictionary) -> bool:
	var a_path := _export_entry_identity(a, "path")
	var b_path := _export_entry_identity(b, "path")
	if a_path != b_path:
		return a_path < b_path
	var a_name := _export_entry_identity(a, "name")
	var b_name := _export_entry_identity(b, "name")
	if a_name != b_name:
		return a_name < b_name
	return _export_entry_signature(a) < _export_entry_signature(b)


func _export_entry_identity(entry: Dictionary, key: String) -> String:
	var value = entry.get(key, null)
	if value is String or value is StringName:
		return str(value)
	if value == null:
		return ""
	return str(value)


func _export_entry_signature(entry: Dictionary) -> String:
	var parts := PackedStringArray()
	for key in ["path", "name", "size", "modified"]:
		parts.append("%s=%s" % [
			key, _export_entry_identity(entry, key),
		])
	return "|".join(parts)


func _export_valid_text(value) -> String:
	if not (value is String or value is StringName):
		return ""
	var text := str(value)
	if text.strip_edges().is_empty():
		return ""
	return text


func _export_valid_nonneg_int(value):
	if value is bool:
		return null
	if value is int:
		return value if value >= 0 else null
	if value is float:
		if not is_finite(value):
			return null
		if value < 0.0 or floor(value) != value \
				or value > 9007199254740992.0:
			return null
		return int(value)
	return null


func _export_path_readable(path: String) -> bool:
	var absolute := ProjectSettings.globalize_path(path)
	if absolute.is_empty() or not FileAccess.file_exists(absolute):
		return false
	var file := FileAccess.open(absolute, FileAccess.READ)
	if file == null:
		return false
	file.close()
	return true


func _export_missing_reason(key: String) -> String:
	match key:
		"name":
			return _t(
				"base.ui.photo.gallery.export.missing.name",
				"name unavailable"
			)
		"path":
			return _t(
				"base.ui.photo.gallery.export.missing.path",
				"path unavailable"
			)
		"size":
			return _t(
				"base.ui.photo.gallery.export.missing.size",
				"size unavailable"
			)
		"availability":
			return _t(
				"base.ui.photo.gallery.export.missing.availability",
				"availability unavailable"
			)
		"file":
			return _t(
				"base.ui.photo.gallery.export.missing.file",
				"file unavailable"
			)
	return "value unavailable"


func _add_export_reason(reasons: Array, key: String) -> void:
	if not reasons.has(key):
		reasons.append(key)


func export_columns() -> Array:
	return [
		_t("base.ui.photo.gallery.export.column.index", "Index"),
		_t("base.ui.photo.gallery.export.column.name", "Name"),
		_t("base.ui.photo.gallery.export.column.path", "Path"),
		_t("base.ui.photo.gallery.export.column.size", "Size (bytes)"),
		_t("base.ui.photo.gallery.export.column.availability", "Availability"),
		_t("base.ui.photo.gallery.export.column.missing", "Missing"),
		_t("base.ui.photo.gallery.export.column.reason", "Reason"),
	]


## Fixed columns/rows for every modeled gallery entry in stable identity order.
## Absent or invalid fields render `—` with explicit localized Missing reasons;
## no values are fabricated and no wall-clock fields are included.
func export_rows() -> Array:
	var rows: Array = []
	var entries := _modeled_export_entries()
	var available_label := _t(
		"base.ui.photo.gallery.export.availability.available", "Available"
	)
	var unavailable_label := _t(
		"base.ui.photo.gallery.export.availability.unavailable", "Unavailable"
	)
	var yes_label := _t("base.ui.photo.gallery.export.missing.yes", "Yes")
	var no_label := _t("base.ui.photo.gallery.export.missing.no", "No")
	for position in entries.size():
		var entry: Dictionary = entries[position]
		var reasons: Array = []
		var name_v := _export_valid_text(entry.get("name", null))
		var name_text := EXPORT_DASH
		if name_v.is_empty():
			_add_export_reason(reasons, "name")
		else:
			name_text = name_v
		var path_v := _export_valid_text(entry.get("path", null))
		var path_text := EXPORT_DASH
		if path_v.is_empty():
			_add_export_reason(reasons, "path")
		else:
			path_text = path_v
		var size_v = _export_valid_nonneg_int(entry.get("size", null))
		var size_text := EXPORT_DASH
		if size_v == null:
			_add_export_reason(reasons, "size")
		else:
			size_text = _fmt_int(int(size_v))
		var availability_text := EXPORT_DASH
		if path_v.is_empty():
			_add_export_reason(reasons, "availability")
		elif not _is_allowed_gallery_entry(entry) \
				or not _export_path_readable(path_v):
			availability_text = unavailable_label
			_add_export_reason(reasons, "file")
		else:
			availability_text = available_label
		var missing_text := no_label
		var reason_text := ""
		if not reasons.is_empty():
			missing_text = yes_label
			var parts := PackedStringArray()
			for key in reasons:
				parts.append(_export_missing_reason(str(key)))
			reason_text = " · ".join(parts)
		rows.append([
			_fmt_int(position + 1),
			name_text,
			path_text,
			size_text,
			availability_text,
			missing_text,
			reason_text,
		])
	return rows


func _export_has_model() -> bool:
	return not _modeled_export_entries().is_empty()


func _one_line(text: String) -> String:
	return text.replace("\r", " ").replace("\n", " ").replace("\t", " ")


func _export_summary_text(rows: Array) -> String:
	var available_label := _t(
		"base.ui.photo.gallery.export.availability.available", "Available"
	)
	var available := 0
	for row in rows:
		var cells: Array = row
		if cells.size() > 4 and str(cells[4]) == available_label:
			available += 1
	return _t(
		"base.ui.photo.gallery.export.summary",
		"Photo gallery — {total} photos · {available} available",
		{"total": _fmt_int(rows.size()), "available": _fmt_int(available)}
	)


func _export_missing_summary_text(rows: Array) -> String:
	var yes_label := _t("base.ui.photo.gallery.export.missing.yes", "Yes")
	var count := 0
	for row in rows:
		var cells: Array = row
		if cells.size() > 5 and str(cells[5]) == yes_label:
			count += 1
	return _t(
		"base.ui.photo.gallery.export.missing_summary",
		"Missing values: {count}",
		{"count": _fmt_int(count)}
	)


## Quote TSV fields containing tabs, newlines, carriage returns, or quotes
## using standard double-quote escaping so column shape survives round trips.
func tsv_escape(value: String) -> String:
	if not (
		value.contains("\t") or value.contains("\n")
		or value.contains("\r") or value.contains("\"")
	):
		return value
	return "\"" + value.replace("\"", "\"\"") + "\""


func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines := PackedStringArray()
	var header := PackedStringArray()
	for column in columns:
		header.append(tsv_escape(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts := PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(tsv_escape(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines) + "\n"


func export_text() -> String:
	if not _export_has_model():
		return ""
	var rows := export_rows()
	var lines := PackedStringArray()
	lines.append("# " + _one_line(_export_summary_text(rows)))
	lines.append("# " + _one_line(_export_missing_summary_text(rows)))
	var table := format_tsv(export_columns(), rows)
	if table.ends_with("\n"):
		table = table.substr(0, table.length() - 1)
	if not table.is_empty():
		lines.append(table)
	return "\n".join(lines) + "\n"


func export_within_bounds() -> bool:
	if not _export_has_model():
		return false
	var rows := export_rows()
	if rows.is_empty() or rows.size() > _export_max_rows:
		return false
	return export_text().to_utf8_buffer().size() <= _export_max_bytes


## Record the full modeled gallery metadata as localized TSV in the clipboard.
## Headless runs report the unavailable clipboard honestly while recording the
## exact text; closed/hidden/empty/unavailable galleries refuse with no text.
func copy_photo_metadata() -> Dictionary:
	_metadata_copy_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"reason": "",
		"text": "",
		"rows": 0,
		"clipboard": false,
		"written": false,
		"message": "",
	}
	var missing_status := _metadata_missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["reason"] = missing_status
		_last_metadata_copy_result = result
		var missing_msg := _metadata_missing_message(missing_status, "copy")
		result["message"] = missing_msg
		_last_metadata_copy_result = result
		_set_status(missing_msg)
		_announce(missing_msg)
		if _open and (_focus_area == "copy_metadata" \
				or _focus_area == "export_tsv") and metadata_focused_action().is_empty():
			_sync_focus()
		return result
	var text := export_text()
	var rows := export_rows().size()
	result["ok"] = true
	result["rows"] = rows
	result["text"] = text
	var clip := _write_clipboard(text)
	result["clipboard"] = bool(clip.get("clipboard", false))
	result["written"] = bool(clip.get("written", false))
	result["status"] = "copied" if bool(clip.get("written", false)) \
		else "unavailable"
	result["reason"] = str(clip.get("reason", ""))
	_last_copied_metadata_text = text
	var msg := ""
	if str(result["status"]) == "copied":
		msg = _t(
			"base.ui.photo.gallery.metadata_copied",
			"Copied metadata for {rows} photos",
			{"rows": _fmt_int(rows)}
		)
	else:
		msg = _t(
			"base.ui.photo.gallery.metadata_copy_clipboard_unavailable",
			"Clipboard unavailable; metadata for {rows} photos recorded",
			{"rows": _fmt_int(rows)}
		)
	msg = _bounded(msg)
	result["message"] = msg
	_last_metadata_copy_result = result
	_set_status(msg)
	_announce(msg)
	return result


func copy_metadata() -> Dictionary:
	return copy_photo_metadata()


func copy_gallery_metadata() -> Dictionary:
	return copy_photo_metadata()


## Export the full modeled gallery metadata as deterministic localized TSV to
## `user://exports/photo_gallery.tsv` (or `path`). Writes atomically through a
## `.tmp` sibling plus rename; refusals never touch the final file and failed
## writes clean up the temporary sibling.
func export_photo_metadata(path: String = "") -> Dictionary:
	_export_requests += 1
	var result := {
		"ok": false,
		"status": "unavailable",
		"path": "",
		"file": "",
		"rows": 0,
		"bytes": 0,
		"written": false,
		"text": "",
		"error": "",
		"message": "",
	}
	var missing_status := _metadata_missing_status()
	if missing_status != "":
		result["status"] = missing_status
		result["error"] = missing_status
		var missing_msg := _metadata_missing_message(missing_status, "export")
		result["message"] = missing_msg
		_last_export_result = result
		_set_status(missing_msg)
		_announce(missing_msg)
		return result
	var rows := export_rows().size()
	result["rows"] = rows
	if not export_within_bounds():
		result["status"] = "too_large"
		result["error"] = "too_large"
		var large_msg := _bounded(_t(
			"base.ui.photo.gallery.metadata_export_too_large",
			"Photo metadata too large to export"
		))
		result["message"] = large_msg
		_last_export_result = result
		_set_status(large_msg)
		_announce(large_msg)
		return result
	var content := export_text()
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(target)):
		target = target.path_join(export_filename())
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var fail_reason := ""
	if DirAccess.dir_exists_absolute(abs_path):
		fail_reason = "target_is_directory"
	else:
		var make_error := DirAccess.make_dir_recursive_absolute(abs_dir)
		if make_error != OK and not DirAccess.dir_exists_absolute(abs_dir):
			fail_reason = "mkdir_failed"
		else:
			var tmp_path := abs_path + ".tmp"
			var file := FileAccess.open(tmp_path, FileAccess.WRITE)
			if file == null:
				fail_reason = "open_failed"
			else:
				file.store_string(content)
				file.flush()
				var write_error := file.get_error()
				file.close()
				if write_error != OK:
					fail_reason = "write_failed"
					DirAccess.remove_absolute(tmp_path)
				elif DirAccess.rename_absolute(tmp_path, abs_path) != OK:
					fail_reason = "rename_failed"
					DirAccess.remove_absolute(tmp_path)
	if not fail_reason.is_empty():
		result["status"] = "failed"
		result["error"] = fail_reason
		var failed_msg := _bounded(_t(
			"base.ui.photo.gallery.metadata_export_failed",
			"Export failed: {reason}",
			{"reason": fail_reason}
		))
		result["message"] = failed_msg
		_last_export_result = result
		_set_status(failed_msg)
		_announce(failed_msg)
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["written"] = true
	result["path"] = abs_path
	result["file"] = target
	result["bytes"] = content.to_utf8_buffer().size()
	result["text"] = content
	_last_export_path = abs_path
	_last_exported_text = content
	var msg := _bounded(_t(
		"base.ui.photo.gallery.metadata_exported",
		"Exported metadata for {rows} photos to {file}",
		{"rows": _fmt_int(rows), "file": abs_path.get_file()}
	))
	result["message"] = msg
	_last_export_result = result
	_set_status(msg)
	_announce(msg)
	return result


func export_tsv(path: String = "") -> Dictionary:
	return export_photo_metadata(path)


func export_gallery_metadata(path: String = "") -> Dictionary:
	return export_photo_metadata(path)


## Show the selected photo full-frame. A file that vanished or turned corrupt
## after the list was built is dropped from the list instead of previewed.
func preview() -> bool:
	if _entries.is_empty() or _preview_index >= 0:
		return false
	var entry: Dictionary = _entries[_index]
	var image := _load_image(str(entry["path"]))
	if image == null:
		_corrupt += 1
		refresh()
		_sync_focus()
		return false
	return _show_preview_entry(_index, image, true)


## Move an open preview by `step` through the visible list, wrapping at both
## ends. Missing or corrupt neighbors are skipped and pruned on refresh.
func preview_step(step: int) -> bool:
	if _preview_index < 0 or _entries.is_empty() or step == 0:
		return false
	var count := _entries.size()
	var direction := 1 if step > 0 else -1
	var first := posmod(_index + step, count)
	var sequence: Array = []
	for offset in count:
		sequence.append(posmod(first + direction * offset, count))
	return _navigate_preview(sequence)


## Jump an open preview to the first visible photo, skipping unreadable ones.
func preview_first() -> bool:
	if _preview_index < 0 or _entries.is_empty():
		return false
	var sequence: Array = []
	for index in _entries.size():
		sequence.append(index)
	return _navigate_preview(sequence)


## Jump an open preview to the last visible photo, skipping unreadable ones.
func preview_last() -> bool:
	if _preview_index < 0 or _entries.is_empty():
		return false
	var sequence: Array = []
	for offset in _entries.size():
		sequence.append(_entries.size() - 1 - offset)
	return _navigate_preview(sequence)


func _navigate_preview(sequence: Array) -> bool:
	var chosen_index := -1
	var chosen_image: Image = null
	var skipped := false
	for candidate in sequence:
		var index := int(candidate)
		if index < 0 or index >= _entries.size():
			continue
		var entry: Dictionary = _entries[index]
		var image := _load_image(str(entry["path"]))
		if image == null:
			skipped = true
			continue
		chosen_index = index
		chosen_image = image
		break
	if chosen_index < 0:
		_corrupt += 1
		refresh()
		if _entries.is_empty():
			_close_preview_state()
			_sync_focus()
			return false
		var entry: Dictionary = _entries[0]
		var image := _load_image(str(entry["path"]))
		if image == null:
			_close_preview_state()
			_sync_focus()
			return false
		chosen_index = 0
		chosen_image = image
	elif skipped:
		var chosen_path := str(_entries[chosen_index]["path"])
		refresh()
		var new_index := -1
		for index in _entries.size():
			if str(_entries[index]["path"]) == chosen_path:
				new_index = index
				break
		if new_index < 0:
			if _entries.is_empty():
				_close_preview_state()
				_sync_focus()
				return false
			new_index = clampi(_index, 0, _entries.size() - 1)
			chosen_image = _load_image(str(_entries[new_index]["path"]))
			if chosen_image == null:
				_close_preview_state()
				_sync_focus()
				return false
		chosen_index = new_index
	return _show_preview_entry(chosen_index, chosen_image, true)


func _show_preview_entry(index: int, image: Image, announce: bool) -> bool:
	if index < 0 or index >= _entries.size() or image == null:
		return false
	var entry: Dictionary = _entries[index]
	_index = index
	_focus_area = "grid"
	_preview_index = index
	_preview_rect.texture = ImageTexture.create_from_image(image)
	_preview_caption.text = str(entry["name"])
	_preview_caption.accessibility_name = _preview_caption.text
	_preview_root.visible = true
	_sync_focus()
	if announce:
		_announce(_t(
			"base.ui.photo.gallery.preview_a11y", "Preview: {name}",
			{"name": str(entry["name"])}
		))
	return true


func close_preview() -> bool:
	if _preview_index < 0:
		return false
	_close_preview_state()
	_sync_focus()
	return true


## Ask before deleting. The confirmation always opens on Cancel, so a stray
## Enter/A removes nothing. A previewed photo can be deleted too; confirming
## keeps the preview on the adjacent neighbor or closes it when empty.
func request_delete() -> bool:
	if _entries.is_empty() or _confirm:
		return false
	_confirm = true
	_confirm_action = CONFIRM_ACTION_DELETE
	_confirm_focus = "cancel"
	_apply_confirm_labels()
	_confirm_label.text = _t(
		"base.ui.photo.gallery.confirm",
		"Delete {name}? This cannot be undone.",
		{"name": selected_name()}
	)
	_confirm_root.visible = true
	_cancel_button.grab_focus()
	_announce(_confirm_label.text)
	return true


## Ask before deleting every currently listed readable photo. Entries are the
## same screened list the grid shows; a missing folder/unreadable root or an
## empty gallery refuses with a localized status and never opens a dialog.
func request_delete_all() -> bool:
	if _confirm:
		return false
	if not _open or _root == null or _entries.is_empty():
		var reason := "empty"
		if not _open or _root == null or _directory_unavailable():
			reason = "unavailable"
		_refuse_delete_all(reason)
		return false
	_confirm = true
	_confirm_action = CONFIRM_ACTION_DELETE_ALL
	_confirm_focus = "cancel"
	if _preview_index < 0:
		_focus_area = "delete_all"
	_apply_confirm_labels()
	_confirm_label.text = _t(
		"base.ui.photo.gallery.delete_all_confirm",
		"Delete all {count} photos? This cannot be undone.",
		{"count": _entries.size()}
	)
	_confirm_root.visible = true
	_cancel_button.grab_focus()
	_announce(_confirm_label.text)
	return true


## Move the confirmation focus (any non-zero step toggles Cancel/Delete).
func focus_confirm(step: int) -> String:
	if not _confirm or step == 0:
		return _confirm_focus
	_confirm_focus = "delete" if _confirm_focus == "cancel" else "cancel"
	var target := _delete_button if _confirm_focus == "delete" else _cancel_button
	target.grab_focus()
	return _confirm_focus


## Activate whichever confirmation button has focus.
func activate_confirm() -> bool:
	if not _confirm:
		return false
	if _confirm_focus == "cancel":
		cancel_delete()
		return true
	if _confirm_action == CONFIRM_ACTION_DELETE_ALL:
		return confirm_delete_all()
	return confirm_delete()


## Delete the selected PNG, then re-list. Only the picked file is removed; a
## failed removal reports it and leaves the row in place.
func confirm_delete() -> bool:
	if not _confirm or _confirm_action != CONFIRM_ACTION_DELETE \
			or _entries.is_empty():
		return false
	var name := selected_name()
	var deleted_path := selected_path()
	var absolute := ProjectSettings.globalize_path(deleted_path)
	var removed := DirAccess.remove_absolute(absolute) == OK
	var was_preview := _preview_index >= 0
	var keep_index := _index
	_close_confirm_state()
	if was_preview:
		_close_preview_state()
	if removed:
		_invalidate_cache_path(deleted_path)
		_last_deleted = name
		_announce(_t(
			"base.ui.photo.gallery.deleted", "Deleted {name}", {"name": name}
		))
	else:
		_announce(_t(
			"base.ui.photo.gallery.delete_failed", "Could not delete {name}",
			{"name": name}
		))
	refresh()
	if was_preview and not _entries.is_empty():
		_index = clampi(keep_index, 0, _entries.size() - 1)
		var entry: Dictionary = _entries[_index]
		var image := _load_image(str(entry["path"]))
		if image != null:
			_show_preview_entry(_index, image, false)
		else:
			_close_preview_state()
	_sync_focus()
	return removed


## Delete every currently listed gallery entry, deterministically best-effort.
## Only paths in the screened `_entries` snapshot that stay inside the gallery
## directory are touched; missing files are ignored safely, failures stay on
## disk, deleted paths invalidate their cached thumbnail, and the list/empty
## state/summary/focus are rebuilt from a fresh scan afterwards.
func confirm_delete_all() -> bool:
	if not _confirm or _confirm_action != CONFIRM_ACTION_DELETE_ALL:
		return false
	if _entries.is_empty():
		_close_confirm_state()
		refresh()
		_sync_focus()
		var empty_reason := "unavailable" if _directory_unavailable() else "empty"
		_refuse_delete_all(empty_reason)
		return false
	var targets: Array = _entries.duplicate(true)
	var was_preview := _preview_index >= 0
	var keep_index := _index
	var selected_before := selected_path()
	_close_confirm_state()
	if was_preview:
		_close_preview_state()
	var total := targets.size()
	var removed := 0
	var failed := 0
	var failed_paths: Array = []
	var last_removed := ""
	for target in targets:
		var entry: Dictionary = target if target is Dictionary else {}
		if not _is_allowed_gallery_entry(entry):
			failed += 1
			if entry.has("path"):
				failed_paths.append(str(entry["path"]))
			continue
		var path := str(entry["path"])
		var name := str(entry["name"])
		var absolute := ProjectSettings.globalize_path(path)
		if not FileAccess.file_exists(path) \
				and not DirAccess.dir_exists_absolute(absolute):
			removed += 1
			_invalidate_cache_path(path)
			last_removed = name
			continue
		var err := DirAccess.remove_absolute(absolute)
		if err == OK:
			removed += 1
			_invalidate_cache_path(path)
			last_removed = name
		elif not FileAccess.file_exists(path) \
				and not DirAccess.dir_exists_absolute(absolute):
			removed += 1
			_invalidate_cache_path(path)
			last_removed = name
		else:
			failed += 1
			failed_paths.append(path)
	if not last_removed.is_empty():
		_last_deleted = last_removed
	refresh()
	if not _entries.is_empty():
		var restored := -1
		if not selected_before.is_empty():
			for index in _entries.size():
				if str(_entries[index]["path"]) == selected_before:
					restored = index
					break
		if restored < 0:
			restored = clampi(keep_index, 0, _entries.size() - 1)
		_index = restored
	_sync_focus()
	var status_text := ""
	var status_kind := "success"
	if failed == 0:
		status_text = _t(
			"base.ui.photo.gallery.delete_all_success",
			"Deleted {removed} of {total} photos",
			{"removed": removed, "total": total}
		)
	else:
		status_kind = "partial"
		status_text = _t(
			"base.ui.photo.gallery.delete_all_partial",
			"Deleted {removed} of {total} photos · {failed} failed",
			{"removed": removed, "failed": failed, "total": total}
		)
	_set_status(status_text)
	var live_text := _t(
		"base.ui.photo.gallery.delete_all_live",
		"Delete all: {removed} removed, {failed} failed, {total} total",
		{"removed": removed, "failed": failed, "total": total}
	)
	_announce(live_text)
	_last_delete_result = {
		"removed": removed,
		"failed": failed,
		"total": total,
		"failed_paths": failed_paths,
		"status": status_kind,
		"message": status_text,
	}
	return failed == 0 and total > 0


func cancel_delete() -> bool:
	if not _confirm:
		return false
	_close_confirm_state()
	_sync_focus()
	_announce(_t("base.ui.photo.gallery.cancelled", "Delete cancelled"))
	return true


## Back/Esc/B. Closes the topmost layer and reports which one it was:
## `confirm`, `preview`, `gallery`, or an empty string when nothing was open.
func back() -> String:
	if _confirm:
		cancel_delete()
		return "confirm"
	if _preview_index >= 0:
		close_preview()
		return "preview"
	if _open:
		close()
		return "gallery"
	return ""


## Cycle the session sort mode by `step` (Newest -> Oldest -> Name A-Z),
## wrapping. Unknown modes are rejected; the default is Newest.
func set_sort_mode(mode: String, announce: bool = true) -> bool:
	if not _open or _root == null:
		return false
	var normalized := str(mode).strip_edges().to_lower()
	if normalized.is_empty():
		normalized = SORT_NEWEST
	if not SORT_MODES.has(normalized):
		return false
	if normalized == _sort_mode:
		return true
	var selected_path_before := selected_path()
	var preview_path_before := ""
	if _preview_index >= 0 and _preview_index < _entries.size():
		preview_path_before = str(_entries[_preview_index]["path"])
	_sort_mode = normalized
	_sort_entries_for_mode()
	_restore_selection_after_sort(selected_path_before, preview_path_before)
	if not _entries.is_empty():
		_free_buttons()
		_build_buttons()
	_apply_labels()
	_sync_empty_state()
	_sync_focus()
	if announce:
		_announce_sort_change()
	return true


func cycle_sort(step: int = 1, announce: bool = true) -> String:
	if not _open or _root == null or step == 0:
		return ""
	var index := SORT_MODES.find(_sort_mode)
	if index < 0:
		index = 0
	var next_mode := str(SORT_MODES[posmod(index + step, SORT_MODES.size())])
	if not set_sort_mode(next_mode, announce):
		return ""
	return _sort_mode


func focus_sort() -> bool:
	if not _open or _confirm or _preview_index >= 0 or _entries.is_empty():
		return false
	_focus_area = "sort"
	_sync_focus()
	return true


func focus_copy_path() -> bool:
	if not _open or _confirm or _preview_index >= 0 \
			or not copy_path_enabled():
		return false
	_focus_area = "copy_path"
	_sync_focus()
	return true


func focus_copy_metadata() -> bool:
	if not _open or _confirm or _preview_index >= 0 \
			or not copy_metadata_enabled():
		return false
	_focus_area = "copy_metadata"
	_sync_focus()
	return true


func focus_export_tsv() -> bool:
	if not _open or _confirm or _preview_index >= 0 \
			or not export_tsv_enabled():
		return false
	_focus_area = "export_tsv"
	_sync_focus()
	return true


func focus_delete_all() -> bool:
	if not _open or _confirm or _preview_index >= 0 \
			or not delete_all_enabled():
		return false
	_focus_area = "delete_all"
	_sync_focus()
	return true


func focus_grid() -> bool:
	if not _open or _confirm or _preview_index >= 0 or _entries.is_empty():
		return false
	_focus_area = "grid"
	_sync_focus()
	return true


## Tab/Shift+Tab focus ring stop over Sort, Copy path, Delete all, and the
## selected grid thumbnail in that deterministic order.
func cycle_focus(step: int = 1) -> String:
	if not _open or step == 0 or _confirm or _preview_index >= 0 or _entries.is_empty():
		return ""
	var current := _focus_area if FOCUS_RING.has(_focus_area) else "grid"
	var current_index := FOCUS_RING.find(current)
	var next := str(FOCUS_RING[
		posmod(current_index + step, FOCUS_RING.size())
	])
	match next:
		"sort":
			focus_sort()
		"copy_path":
			if not focus_copy_path():
				focus_grid()
		"copy_metadata":
			if not focus_copy_metadata():
				focus_grid()
		"export_tsv":
			if not focus_export_tsv():
				focus_grid()
		"delete_all":
			if not focus_delete_all():
				focus_grid()
		_:
			focus_grid()
	return _focus_area


func _restore_selection_after_sort(
		selected_path_before: String, preview_path_before: String) -> void:
	var restored := -1
	if not selected_path_before.is_empty():
		for index in _entries.size():
			if str(_entries[index]["path"]) == selected_path_before:
				restored = index
				break
	if restored < 0 and not _entries.is_empty():
		restored = clampi(_index, 0, _entries.size() - 1)
	_index = restored if restored >= 0 else 0
	if _preview_index >= 0:
		var preview_index := -1
		if not preview_path_before.is_empty():
			for index in _entries.size():
				if str(_entries[index]["path"]) == preview_path_before:
					preview_index = index
					break
		if preview_index >= 0:
			_index = preview_index
			_preview_index = preview_index
			var preview_name := str(_entries[preview_index]["name"])
			if _preview_caption != null:
				_preview_caption.text = preview_name
				_preview_caption.accessibility_name = preview_name
		else:
			_close_preview_state()


func _sort_entries_for_mode() -> void:
	match _sort_mode:
		SORT_OLDEST:
			_entries.sort_custom(_oldest_first)
		SORT_NAME:
			_entries.sort_custom(_name_ascending)
		_:
			_entries.sort_custom(_newest_first)


func _announce_sort_change() -> void:
	var message := _t(
		"base.ui.photo.gallery.sort.announce",
		"Sorted by {mode}. Showing {count} photos.",
		{"mode": _sort_mode_label(), "count": _entries.size()}
	)
	_announce(_bounded(message))


func _on_sort_focus_entered() -> void:
	if not _open or _sort_button == null:
		return
	_focus_area = "sort"


func _on_sort_pressed() -> void:
	if not _open:
		return
	if not _sort_button.has_focus():
		_sort_button.grab_focus()
	cycle_sort(1, true)


func _on_copy_path_focus_entered() -> void:
	if not _open or _copy_path_button == null or _copy_path_button.disabled:
		return
	_focus_area = "copy_path"


func _on_copy_path_pressed() -> void:
	if not _open or _copy_path_button == null or _copy_path_button.disabled:
		return
	_focus_area = "copy_path"
	if not _copy_path_button.has_focus():
		_copy_path_button.grab_focus()
	copy_selected_path()


func _on_copy_metadata_focus_entered() -> void:
	if not _open or _copy_metadata_button == null \
			or _copy_metadata_button.disabled:
		return
	_focus_area = "copy_metadata"


func _on_copy_metadata_pressed() -> void:
	if not _open or _copy_metadata_button == null \
			or _copy_metadata_button.disabled:
		return
	_focus_area = "copy_metadata"
	if not _copy_metadata_button.has_focus():
		_copy_metadata_button.grab_focus()
	copy_photo_metadata()


func _on_export_tsv_focus_entered() -> void:
	if not _open or _export_tsv_button == null or _export_tsv_button.disabled:
		return
	_focus_area = "export_tsv"


func _on_export_tsv_pressed() -> void:
	if not _open or _export_tsv_button == null \
			or _export_tsv_button.disabled:
		return
	_focus_area = "export_tsv"
	if not _export_tsv_button.has_focus():
		_export_tsv_button.grab_focus()
	export_photo_metadata()


func _on_delete_all_focus_entered() -> void:
	if not _open or _delete_all_button == null or _delete_all_button.disabled:
		return
	_focus_area = "delete_all"


func _on_delete_all_pressed() -> void:
	if not _open or _delete_all_button == null or _delete_all_button.disabled:
		return
	if not _delete_all_button.has_focus():
		_delete_all_button.grab_focus()
	request_delete_all()


func _sort_mode_label() -> String:
	match _sort_mode:
		SORT_OLDEST:
			return _t("base.ui.photo.gallery.sort.oldest", "Oldest")
		SORT_NAME:
			return _t("base.ui.photo.gallery.sort.name", "Name A-Z")
		_:
			return _t("base.ui.photo.gallery.sort.newest", "Newest")


## Everything the smoke needs in one place.
func snapshot() -> Dictionary:
	return {
		"open": _open,
		"count": _entries.size(),
		"corrupt": _corrupt,
		"index": focused_index(),
		"selected_name": selected_name(),
		"selected_path": selected_path(),
		"sort": _sort_mode,
		"sort_label": sort_label_text(),
		"sort_focused": sort_focused(),
		"sort_visible": _sort_row != null and _sort_row.visible,
		"copy_path_enabled": copy_path_enabled(),
		"copy_path_focused": copy_path_focused(),
		"copy_path_visible": _copy_path_button != null and _copy_path_button.visible,
		"copy_path_label": copy_path_label_text(),
		"copy_metadata_enabled": copy_metadata_enabled(),
		"copy_metadata_focused": copy_metadata_focused(),
		"copy_metadata_visible": _copy_metadata_button != null \
			and _copy_metadata_button.visible,
		"copy_metadata_label": copy_metadata_label_text(),
		"export_tsv_enabled": export_tsv_enabled(),
		"export_tsv_focused": export_tsv_focused(),
		"export_tsv_visible": _export_tsv_button != null \
			and _export_tsv_button.visible,
		"export_tsv_label": export_tsv_label_text(),
		"last_copied_metadata_text": _last_copied_metadata_text,
		"last_metadata_copy_result": _last_metadata_copy_result.duplicate(true),
		"metadata_copy_requests": _metadata_copy_requests,
		"last_exported_text": _last_exported_text,
		"last_export_path": _last_export_path,
		"last_export_result": _last_export_result.duplicate(true),
		"export_requests": _export_requests,
		"last_copied_text": _last_copied_text,
		"last_copy_result": _last_copy_result.duplicate(true),
		"copy_requests": _copy_requests,
		"focus_area": focus_area(),
		"count_text": str(_count_label.text) if _count_label != null else "",
		"preview": preview_visible(),
		"preview_index": preview_index(),
		"preview_name": preview_name(),
		"preview_hint": preview_hint_text(),
		"confirm": _confirm,
		"confirm_action": _confirm_action,
		"confirm_focus": _confirm_focus,
		"confirm_title": confirm_title_text(),
		"confirm_text": confirm_text(),
		"delete_all_enabled": delete_all_enabled(),
		"delete_all_focused": delete_all_focused(),
		"status": _status,
		"last_delete_result": _last_delete_result.duplicate(true),
		"empty_visible": _empty_label != null and _empty_label.visible,
		"last_deleted": _last_deleted,
		"columns": GRID_COLUMNS,
		"announce_count": _announce_count,
		"directory": _directory,
	}


# --- ui --------------------------------------------------------------------

func _build_ui() -> void:
	_layer = CanvasLayer.new()
	_layer.name = "PhotoGallery"
	_layer.layer = LAYER
	_host.add_child(_layer)

	_root = Control.new()
	_root.name = "GalleryRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# The modal swallows pointer input instead of letting it reach the terrain.
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.focus_mode = Control.FOCUS_ALL
	_root.visible = false
	_layer.add_child(_root)

	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.0, 0.0, 0.0, 0.62)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(center)

	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.custom_minimum_size = Vector2(860.0, 0.0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.07, 0.09, 0.12, 0.96)
	style.border_color = Color(0.98, 0.78, 0.25, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(24)
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 10)
	panel.add_child(column)

	_title = Label.new()
	_title.name = "Title"
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.add_theme_font_size_override("font_size", 26)
	_title.add_theme_color_override("font_color", Color(0.92, 0.95, 1.0))
	column.add_child(_title)

	_count_label = Label.new()
	_count_label.name = "Count"
	_count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_count_label.add_theme_font_size_override("font_size", 13)
	_count_label.add_theme_color_override("font_color", Color(0.62, 0.68, 0.76))
	column.add_child(_count_label)

	_sort_row = HBoxContainer.new()
	_sort_row.name = "SortRow"
	_sort_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_sort_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(_sort_row)
	_sort_button = Button.new()
	_sort_button.name = "SortMode"
	_sort_button.focus_mode = Control.FOCUS_ALL
	_sort_button.custom_minimum_size = Vector2(176.0, 34.0)
	_sort_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_style_sort_button(_sort_button)
	_sort_button.pressed.connect(_on_sort_pressed)
	_sort_button.focus_entered.connect(_on_sort_focus_entered)
	_sort_row.add_child(_sort_button)
	_copy_path_button = Button.new()
	_copy_path_button.name = "CopyPath"
	_copy_path_button.focus_mode = Control.FOCUS_NONE
	_copy_path_button.disabled = true
	_copy_path_button.visible = false
	_copy_path_button.custom_minimum_size = Vector2(128.0, 34.0)
	_copy_path_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_style_sort_button(_copy_path_button)
	_copy_path_button.pressed.connect(_on_copy_path_pressed)
	_copy_path_button.focus_entered.connect(_on_copy_path_focus_entered)
	_sort_row.add_child(_copy_path_button)
	_copy_metadata_button = Button.new()
	_copy_metadata_button.name = "CopyMetadata"
	_copy_metadata_button.focus_mode = Control.FOCUS_NONE
	_copy_metadata_button.disabled = true
	_copy_metadata_button.visible = false
	_copy_metadata_button.custom_minimum_size = Vector2(128.0, 34.0)
	_copy_metadata_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_style_sort_button(_copy_metadata_button)
	_copy_metadata_button.pressed.connect(_on_copy_metadata_pressed)
	_copy_metadata_button.focus_entered.connect(
		_on_copy_metadata_focus_entered
	)
	_sort_row.add_child(_copy_metadata_button)
	_export_tsv_button = Button.new()
	_export_tsv_button.name = "ExportTSV"
	_export_tsv_button.focus_mode = Control.FOCUS_NONE
	_export_tsv_button.disabled = true
	_export_tsv_button.visible = false
	_export_tsv_button.custom_minimum_size = Vector2(128.0, 34.0)
	_export_tsv_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_style_sort_button(_export_tsv_button)
	_export_tsv_button.pressed.connect(_on_export_tsv_pressed)
	_export_tsv_button.focus_entered.connect(_on_export_tsv_focus_entered)
	_sort_row.add_child(_export_tsv_button)
	_delete_all_button = Button.new()
	_delete_all_button.name = "DeleteAll"
	_delete_all_button.focus_mode = Control.FOCUS_NONE
	_delete_all_button.disabled = true
	_delete_all_button.custom_minimum_size = Vector2(128.0, 34.0)
	_delete_all_button.mouse_filter = Control.MOUSE_FILTER_STOP
	_style_sort_button(_delete_all_button)
	_delete_all_button.pressed.connect(_on_delete_all_pressed)
	_delete_all_button.focus_entered.connect(_on_delete_all_focus_entered)
	_sort_row.add_child(_delete_all_button)
	_sort_row.add_theme_constant_override("separation", 8)

	_status_label = Label.new()
	_status_label.name = "Status"
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.add_theme_font_size_override("font_size", 13)
	_status_label.add_theme_color_override("font_color", Color(0.98, 0.82, 0.46))
	_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_label.focus_mode = Control.FOCUS_NONE
	_status_label.visible = false
	column.add_child(_status_label)

	_empty_label = Label.new()
	_empty_label.name = "Empty"
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.add_theme_font_size_override("font_size", 16)
	_empty_label.add_theme_color_override("font_color", Color(0.72, 0.78, 0.86))
	_empty_label.custom_minimum_size = Vector2(0.0, 72.0)
	_empty_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	column.add_child(_empty_label)

	_grid = GridContainer.new()
	_grid.name = "Grid"
	_grid.columns = GRID_COLUMNS
	_grid.add_theme_constant_override("h_separation", 8)
	_grid.add_theme_constant_override("v_separation", 8)
	column.add_child(_grid)

	_hint = Label.new()
	_hint.name = "Hint"
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint.add_theme_font_size_override("font_size", 13)
	_hint.add_theme_color_override("font_color", Color(0.62, 0.68, 0.76))
	column.add_child(_hint)

	# Preview: the picked photo full-frame with a Back button as the focus stop.
	_preview_root = Control.new()
	_preview_root.name = "Preview"
	_preview_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_preview_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_preview_root.focus_mode = Control.FOCUS_ALL
	_preview_root.visible = false
	_root.add_child(_preview_root)
	var preview_dim := ColorRect.new()
	preview_dim.name = "Dim"
	preview_dim.color = Color(0.0, 0.0, 0.0, 0.86)
	preview_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	preview_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_preview_root.add_child(preview_dim)
	_preview_rect = TextureRect.new()
	_preview_rect.name = "Image"
	_preview_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_preview_rect.offset_left = 48.0
	_preview_rect.offset_top = 36.0
	_preview_rect.offset_right = -48.0
	_preview_rect.offset_bottom = -96.0
	_preview_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_preview_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_preview_root.add_child(_preview_rect)
	_preview_caption = Label.new()
	_preview_caption.name = "Caption"
	_preview_caption.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_preview_caption.offset_top = -88.0
	_preview_caption.offset_bottom = -56.0
	_preview_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_preview_caption.add_theme_font_size_override("font_size", 14)
	_preview_caption.add_theme_color_override("font_color", Color(0.92, 0.94, 0.98))
	_preview_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_preview_root.add_child(_preview_caption)
	_preview_hint = Label.new()
	_preview_hint.name = "PreviewHint"
	_preview_hint.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_preview_hint.offset_left = 24.0
	_preview_hint.offset_right = -24.0
	_preview_hint.offset_top = 10.0
	_preview_hint.offset_bottom = 34.0
	_preview_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_preview_hint.add_theme_font_size_override("font_size", 12)
	_preview_hint.add_theme_color_override("font_color", Color(0.78, 0.84, 0.9))
	_preview_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_preview_hint.focus_mode = Control.FOCUS_NONE
	_preview_root.add_child(_preview_hint)
	_preview_close = Button.new()
	_preview_close.name = "PreviewClose"
	_preview_close.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_preview_close.offset_left = -70.0
	_preview_close.offset_right = 70.0
	_preview_close.offset_top = -52.0
	_preview_close.offset_bottom = -12.0
	_preview_close.focus_mode = Control.FOCUS_ALL
	_preview_close.pressed.connect(close_preview)
	_preview_root.add_child(_preview_close)

	# Delete confirmation. Cancel is the default focus and the first button.
	_confirm_root = Control.new()
	_confirm_root.name = "Confirm"
	_confirm_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_confirm_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_confirm_root.focus_mode = Control.FOCUS_ALL
	_confirm_root.visible = false
	_root.add_child(_confirm_root)
	var confirm_dim := ColorRect.new()
	confirm_dim.name = "Dim"
	confirm_dim.color = Color(0.0, 0.0, 0.0, 0.7)
	confirm_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	confirm_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_confirm_root.add_child(confirm_dim)
	var confirm_center := CenterContainer.new()
	confirm_center.name = "Center"
	confirm_center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	confirm_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_confirm_root.add_child(confirm_center)
	var confirm_panel := PanelContainer.new()
	confirm_panel.name = "Panel"
	confirm_panel.custom_minimum_size = Vector2(520.0, 0.0)
	var confirm_style := StyleBoxFlat.new()
	confirm_style.bg_color = Color(0.09, 0.11, 0.14, 0.98)
	confirm_style.border_color = Color(0.98, 0.45, 0.35, 0.7)
	confirm_style.set_border_width_all(1)
	confirm_style.set_corner_radius_all(8)
	confirm_style.set_content_margin_all(22)
	confirm_panel.add_theme_stylebox_override("panel", confirm_style)
	confirm_center.add_child(confirm_panel)
	var confirm_column := VBoxContainer.new()
	confirm_column.name = "Column"
	confirm_column.add_theme_constant_override("separation", 16)
	confirm_panel.add_child(confirm_column)
	_confirm_title = Label.new()
	_confirm_title.name = "Title"
	_confirm_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_confirm_title.add_theme_font_size_override("font_size", 17)
	_confirm_title.add_theme_color_override("font_color", Color(1.0, 0.86, 0.55))
	confirm_column.add_child(_confirm_title)
	_confirm_label = Label.new()
	_confirm_label.name = "Question"
	_confirm_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_confirm_label.add_theme_font_size_override("font_size", 16)
	_confirm_label.add_theme_color_override("font_color", Color(0.94, 0.95, 0.98))
	confirm_column.add_child(_confirm_label)
	var confirm_row := HBoxContainer.new()
	confirm_row.name = "Buttons"
	confirm_row.alignment = BoxContainer.ALIGNMENT_CENTER
	confirm_row.add_theme_constant_override("separation", 12)
	confirm_column.add_child(confirm_row)
	_cancel_button = Button.new()
	_cancel_button.name = "Cancel"
	_cancel_button.custom_minimum_size = Vector2(150.0, 40.0)
	_cancel_button.focus_mode = Control.FOCUS_ALL
	_cancel_button.pressed.connect(cancel_delete)
	confirm_row.add_child(_cancel_button)
	_delete_button = Button.new()
	_delete_button.name = "Delete"
	_delete_button.custom_minimum_size = Vector2(150.0, 40.0)
	_delete_button.focus_mode = Control.FOCUS_ALL
	_delete_button.pressed.connect(confirm_delete)
	confirm_row.add_child(_delete_button)

	# Zero-alpha polite live region: in the accessibility tree, never drawn.
	_a11y = Label.new()
	_a11y.name = "GalleryA11y"
	_a11y.modulate = Color(1.0, 1.0, 1.0, 0.0)
	_a11y.custom_minimum_size = Vector2(1.0, 1.0)
	_a11y.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_a11y.focus_mode = Control.FOCUS_NONE
	_root.add_child(_a11y)

	_apply_labels()


func _apply_labels() -> void:
	if _root == null:
		return
	var title := _t("base.ui.photo.gallery.title", "Photo gallery")
	_title.text = title
	_root.accessibility_name = title
	_title.accessibility_name = title
	if _entries.is_empty():
		_count_label.text = ""
	elif _sort_mode == SORT_NEWEST:
		_count_label.text = _t(
			"base.ui.photo.gallery.count", "{count} photos · newest first",
			{"count": _entries.size()}
		)
	else:
		_count_label.text = _t(
			"base.ui.photo.gallery.count_sorted", "{count} photos · {mode}",
			{"count": _entries.size(), "mode": _sort_mode_label()}
		)
	_count_label.accessibility_name = _bounded(_count_label.text)
	if _sort_button != null:
		var sort_mode_label := _sort_mode_label()
		_sort_button.text = _t(
			"base.ui.photo.gallery.sort.button", "Sort: {mode}",
			{"mode": sort_mode_label}
		)
		_sort_button.tooltip_text = _sort_button.text
		_sort_button.accessibility_name = _bounded(_t(
			"base.ui.photo.gallery.sort.a11y", "Sort photos: {mode}",
			{"mode": sort_mode_label}
		))
		_sort_button.accessibility_description = _bounded(_t(
			"base.ui.photo.gallery.sort.a11y_desc",
			"Press Enter, Space, or A to cycle sort. Left/Right change the order."
		))
	if _copy_path_button != null:
		_copy_path_button.text = _t(
			"base.ui.photo.gallery.copy_path", "Copy path"
		)
		_copy_path_button.tooltip_text = _copy_path_button.text
		_copy_path_button.accessibility_name = _bounded(_t(
			"base.ui.photo.gallery.copy_path_a11y", "Copy photo path"
		))
		_copy_path_button.accessibility_description = _bounded_desc(_t(
			"base.ui.photo.gallery.copy_path_a11y_desc",
			"Copies the selected photo's full file path. Never changes files."
		))
	if _copy_metadata_button != null:
		_copy_metadata_button.text = _t(
			"base.ui.photo.gallery.copy_metadata", "Copy metadata"
		)
		_copy_metadata_button.tooltip_text = _copy_metadata_button.text
		_copy_metadata_button.accessibility_name = _bounded(_t(
			"base.ui.photo.gallery.copy_metadata_a11y",
			"Copy photo metadata"
		))
		_copy_metadata_button.accessibility_description = _bounded_desc(_t(
			"base.ui.photo.gallery.copy_metadata_a11y_desc",
			"Copies metadata for listed photos as TSV. Never changes files."
		))
	if _export_tsv_button != null:
		_export_tsv_button.text = _t(
			"base.ui.photo.gallery.export_tsv", "Export TSV"
		)
		_export_tsv_button.tooltip_text = _export_tsv_button.text
		_export_tsv_button.accessibility_name = _bounded(_t(
			"base.ui.photo.gallery.export_tsv_a11y",
			"Export photo metadata"
		))
		_export_tsv_button.accessibility_description = _bounded_desc(_t(
			"base.ui.photo.gallery.export_tsv_a11y_desc",
			"Exports metadata for listed photos as a TSV file. Never changes photos."
		))
	_empty_label.text = _t("base.ui.photo.gallery.empty", "No photos yet")
	_empty_label.accessibility_name = _empty_label.text
	_hint.text = _t(
		"base.ui.photo.gallery.hint",
		"Arrows: select · Enter: preview · Delete: remove · Esc: close"
	)
	_hint.accessibility_name = _hint.text
	_a11y.accessibility_name = _t(
		"base.ui.photo.gallery.a11y", "Photo gallery"
	)
	_a11y.accessibility_description = _t(
		"base.ui.photo.gallery.a11y_desc",
		"Photo thumbnails. Arrows select, Enter previews, Delete, Escape closes."
	)
	var preview_hint_text := _t(
		"base.ui.photo.gallery.preview_hint",
		"Left/Right: previous/next · Home/End: first/last · Enter/Esc: close"
	)
	_preview_hint.text = preview_hint_text
	_preview_hint.accessibility_name = _t(
		"base.ui.photo.gallery.preview_hint_a11y", "Preview navigation"
	)
	_preview_hint.accessibility_description = preview_hint_text
	_preview_close.text = _t("base.ui.photo.gallery.close", "Close")
	_preview_close.accessibility_name = _preview_close.text
	_cancel_button.text = _t("base.ui.photo.gallery.cancel", "Cancel")
	_cancel_button.accessibility_name = _cancel_button.text
	_apply_confirm_labels()
	_delete_all_button.text = _t(
		"base.ui.photo.gallery.delete_all", "Delete all"
	)
	_delete_all_button.tooltip_text = _delete_all_button.text
	_delete_all_button.accessibility_name = _bounded(_t(
		"base.ui.photo.gallery.delete_all_a11y", "Delete all photos"
	))
	_delete_all_button.accessibility_description = _bounded(_t(
		"base.ui.photo.gallery.delete_all_a11y_desc",
		"Asks first, then deletes all readable photos in this gallery."
	))
	# Localized names travel with the thumbnail buttons, so a locale switch
	# keeps the list readable without a rebuild.
	for index in _buttons.size():
		var button: Button = _buttons[index]
		if index >= _entries.size():
			continue
		var name := str(_entries[index]["name"])
		button.tooltip_text = name
		button.accessibility_name = _t(
			"base.ui.photo.gallery.thumb_a11y", "{name}, photo {index}",
			{"name": name, "index": index + 1}
		)


func _apply_confirm_labels() -> void:
	if _confirm_title != null:
		if _confirm_action == CONFIRM_ACTION_DELETE_ALL:
			_confirm_title.text = _t(
				"base.ui.photo.gallery.delete_all_confirm_title",
				"Delete all photos?"
			)
		else:
			_confirm_title.text = _t(
				"base.ui.photo.gallery.confirm_title", "Delete photo?"
			)
		_confirm_title.accessibility_name = _confirm_title.text
	if _delete_button != null:
		if _confirm_action == CONFIRM_ACTION_DELETE_ALL:
			_delete_button.text = _t(
				"base.ui.photo.gallery.delete_all_confirm_action",
				"Delete all"
			)
		else:
			_delete_button.text = _t(
				"base.ui.photo.gallery.delete", "Delete"
			)
		_delete_button.accessibility_name = _delete_button.text


func _build_buttons() -> void:
	for entry in _entries:
		var button := Button.new()
		button.name = "Thumb%d" % (_buttons.size() + 1)
		button.custom_minimum_size = THUMB_SIZE
		button.expand_icon = true
		button.icon = entry["texture"]
		button.focus_mode = Control.FOCUS_ALL
		button.add_theme_stylebox_override("focus", _focus_style())
		# Keyboard and pad own this overlay; a pointer click would fight the
		# camera behind it, so thumbnails never take mouse input.
		button.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.pressed.connect(_on_thumb_pressed.bind(_buttons.size()))
		_grid.add_child(button)
		_buttons.append(button)
	var count := _buttons.size()
	for index in count:
		var button: Button = _buttons[index]
		button.focus_neighbor_left = _buttons[posmod(index - 1, count)].get_path()
		button.focus_neighbor_right = _buttons[(index + 1) % count].get_path()
		if index - GRID_COLUMNS >= 0:
			button.focus_neighbor_top = _buttons[index - GRID_COLUMNS].get_path()
		elif _sort_button != null:
			button.focus_neighbor_top = _sort_button.get_path()
		if index + GRID_COLUMNS < count:
			button.focus_neighbor_bottom = _buttons[index + GRID_COLUMNS].get_path()
	var actions: Array = []
	if _sort_button != null:
		actions.append(_sort_button)
	if _copy_path_button != null:
		actions.append(_copy_path_button)
	if _copy_metadata_button != null:
		actions.append(_copy_metadata_button)
	if _export_tsv_button != null:
		actions.append(_export_tsv_button)
	if _delete_all_button != null:
		actions.append(_delete_all_button)
	for index in actions.size():
		var action: Button = actions[index]
		action.focus_neighbor_left = actions[
			posmod(index - 1, actions.size())
		].get_path()
		action.focus_neighbor_right = actions[
			posmod(index + 1, actions.size())
		].get_path()
		if count > 0:
			action.focus_neighbor_bottom = _buttons[0].get_path()
			action.focus_neighbor_top = _buttons[count - 1].get_path()


func _free_buttons() -> void:
	for button in _buttons:
		if button != null and is_instance_valid(button):
			button.queue_free()
	_buttons.clear()


func _on_thumb_pressed(index: int) -> void:
	if index < 0 or index >= _entries.size():
		return
	_index = index
	preview()


func _sync_focus() -> void:
	_sync_copy_path_state()
	_sync_metadata_actions_state()
	if _root == null or not _root.visible or not _root.is_visible_in_tree():
		_focus_area = "grid"
		if _host != null and _host.get_viewport() != null:
			var hidden_owner := _host.get_viewport().gui_get_focus_owner()
			if hidden_owner != null and _root != null \
					and _root.is_ancestor_of(hidden_owner):
				hidden_owner.release_focus()
		return
	if _confirm:
		(_cancel_button if _confirm_focus == "cancel" else _delete_button).grab_focus()
		return
	if _preview_index >= 0:
		_preview_close.grab_focus()
		return
	if _entries.is_empty():
		if _root != null:
			_root.grab_focus()
		return
	if _focus_area == "sort" and _sort_button != null and _sort_button.visible:
		_sort_button.grab_focus()
		return
	if _focus_area == "copy_path":
		if copy_path_enabled() and _copy_path_button != null \
				and _copy_path_button.visible:
			_copy_path_button.grab_focus()
			return
		_focus_area = "grid"
	if _focus_area == "copy_metadata":
		if copy_metadata_enabled() and _copy_metadata_button != null \
				and _copy_metadata_button.visible:
			_copy_metadata_button.grab_focus()
			return
		_focus_area = "grid"
	if _focus_area == "export_tsv":
		if export_tsv_enabled() and _export_tsv_button != null \
				and _export_tsv_button.visible:
			_export_tsv_button.grab_focus()
			return
		_focus_area = "grid"
	if _focus_area == "delete_all" and delete_all_enabled() \
			and _delete_all_button != null and _delete_all_button.visible:
		_delete_all_button.grab_focus()
		return
	_focus_area = "grid"
	var button := focused_button()
	if button != null:
		button.grab_focus()
	elif _root != null:
		_root.grab_focus()


func _sync_copy_path_state() -> void:
	if _copy_path_button == null:
		return
	var can_copy := copy_path_enabled()
	_copy_path_button.visible = can_copy
	_copy_path_button.disabled = not can_copy
	_copy_path_button.focus_mode = (
		Control.FOCUS_ALL if can_copy else Control.FOCUS_NONE
	)


func _sync_metadata_actions_state() -> void:
	var can_export := _metadata_actions_ready()
	for button in [_copy_metadata_button, _export_tsv_button]:
		if button == null:
			continue
		button.visible = can_export
		button.disabled = not can_export
		button.focus_mode = (
			Control.FOCUS_ALL if can_export else Control.FOCUS_NONE
		)
	if not can_export and (_focus_area == "copy_metadata" \
			or _focus_area == "export_tsv"):
		_focus_area = "grid"


func _sync_empty_state() -> void:
	if _empty_label == null:
		return
	var has_entries := not _entries.is_empty()
	if not has_entries and (_focus_area == "sort" \
			or _focus_area == "copy_path" \
			or _focus_area == "copy_metadata" \
			or _focus_area == "export_tsv" \
			or _focus_area == "delete_all"):
		_focus_area = "grid"
	_empty_label.visible = not has_entries
	_grid.visible = has_entries
	if _sort_row != null:
		_sort_row.visible = has_entries
	if _delete_all_button != null:
		_delete_all_button.disabled = not has_entries
		_delete_all_button.focus_mode = (
			Control.FOCUS_ALL if has_entries else Control.FOCUS_NONE
		)
	_sync_copy_path_state()
	_sync_metadata_actions_state()


func _close_preview_state() -> void:
	_preview_index = -1
	if _preview_root != null:
		_preview_root.visible = false
	if _preview_rect != null:
		_preview_rect.texture = null


func _close_confirm_state() -> void:
	_confirm = false
	_confirm_focus = "cancel"
	_confirm_action = CONFIRM_ACTION_DELETE
	if _confirm_root != null:
		_confirm_root.visible = false
	if _delete_button != null and is_instance_valid(_delete_button):
		_apply_confirm_labels()


func _set_status(text: String) -> void:
	_status = text
	if _status_label != null:
		_status_label.text = text
		_status_label.visible = not text.is_empty()
		_status_label.accessibility_name = _bounded(text)


func _refuse_delete_all(reason: String) -> void:
	var text := ""
	if reason == "unavailable":
		text = _t(
			"base.ui.photo.gallery.delete_all_unavailable",
			"Photo folder unavailable"
		)
	else:
		text = _t("base.ui.photo.gallery.delete_all_empty", "No photos to delete")
	_last_delete_result = {
		"removed": 0,
		"failed": 0,
		"total": 0,
		"failed_paths": [],
		"status": reason,
		"message": text,
	}
	_set_status(text)
	_announce(text)


func _directory_unavailable() -> bool:
	if not _directory.begins_with("user://"):
		return true
	var absolute := ProjectSettings.globalize_path(_directory)
	if absolute.is_empty() or not DirAccess.dir_exists_absolute(absolute):
		return true
	return DirAccess.open(absolute) == null


func _is_allowed_gallery_entry(entry: Dictionary) -> bool:
	var path := str(entry.get("path", ""))
	var name := str(entry.get("name", ""))
	if path.is_empty() or name.is_empty():
		return false
	if not _directory.begins_with("user://"):
		return false
	if name.get_file() != name or name.contains("/") or name.contains("\\") \
			or name.contains(".."):
		return false
	if not name.to_lower().ends_with(EXT):
		return false
	var base := _directory.trim_suffix("/")
	if path.get_base_dir() != base or path != base.path_join(name):
		return false
	var root_absolute := ProjectSettings.globalize_path(base).trim_suffix("/")
	var absolute := ProjectSettings.globalize_path(path)
	if root_absolute.is_empty() or absolute.is_empty():
		return false
	if absolute == root_absolute:
		return false
	if not absolute.begins_with(root_absolute + "/"):
		return false
	return absolute.get_base_dir() == root_absolute


func _oldest_first(a: Dictionary, b: Dictionary) -> bool:
	var left_name := str(a["name"])
	var right_name := str(b["name"])
	# Exact reverse of `_newest_first`: oldest stamp, mtime, collision sequence,
	# and filename first, so the order is the deterministic newest reversal.
	var left_stamp := _effective_stamp(left_name)
	var right_stamp := _effective_stamp(right_name)
	if left_stamp != right_stamp:
		return left_stamp < right_stamp
	var left_modified := int(a["modified"])
	var right_modified := int(b["modified"])
	if left_modified != right_modified:
		return left_modified < right_modified
	var left_sequence := _sequence_of(left_name)
	var right_sequence := _sequence_of(right_name)
	if left_sequence != right_sequence:
		return left_sequence < right_sequence
	return left_name < right_name


func _name_ascending(a: Dictionary, b: Dictionary) -> bool:
	var left_raw := str(a["name"])
	var right_raw := str(b["name"])
	var left_name := left_raw.to_lower()
	var right_name := right_raw.to_lower()
	if left_name != right_name:
		return left_name < right_name
	# Case-insensitive ties fall back to the raw filename, then the existing
	# newest-first order, keeping the comparator total and deterministic.
	if left_raw != right_raw:
		return left_raw < right_raw
	return _newest_first(a, b)


func _style_sort_button(button: Button) -> void:
	if button == null:
		return
	button.add_theme_font_size_override("font_size", 13)
	button.add_theme_color_override("font_color", Color(0.90, 0.93, 0.97))
	button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82))
	button.add_theme_color_override("font_pressed_color", Color(0.98, 0.86, 0.50))
	button.add_theme_color_override("font_focus_color", Color(1.0, 0.96, 0.82))
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.10, 0.13, 0.17, 0.92)
	normal.border_color = Color(0.30, 0.36, 0.44, 0.7)
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(5)
	normal.set_content_margin_all(6)
	button.add_theme_stylebox_override("normal", normal)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.14, 0.18, 0.23, 0.96)
	hover.border_color = Color(0.98, 0.78, 0.25, 0.85)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", hover)
	button.add_theme_stylebox_override("focus", _focus_style())


func _focus_style() -> StyleBoxFlat:
	var ring := StyleBoxFlat.new()
	ring.bg_color = Color(0.16, 0.20, 0.24, 0.98)
	ring.border_color = Color(0.98, 0.78, 0.25, 0.95)
	ring.set_border_width_all(2)
	ring.set_corner_radius_all(5)
	ring.set_content_margin_all(6)
	return ring


func _newest_first(a: Dictionary, b: Dictionary) -> bool:
	var left_name := str(a["name"])
	var right_name := str(b["name"])
	# The 15-character filename stamp is the capture order the player sees; a
	# one-second mtime is too coarse for two shots of the same tick, and a
	# name-descending fallback would put `x.png` before `x-2.png`.
	var left_stamp := _effective_stamp(left_name)
	var right_stamp := _effective_stamp(right_name)
	if left_stamp != right_stamp:
		return left_stamp > right_stamp
	var left_modified := int(a["modified"])
	var right_modified := int(b["modified"])
	if left_modified != right_modified:
		return left_modified > right_modified
	var left_sequence := _sequence_of(left_name)
	var right_sequence := _sequence_of(right_name)
	if left_sequence != right_sequence:
		return left_sequence > right_sequence
	return left_name > right_name


## `YYYYMMDD-HHMMSS` at the end of a file stem, or an empty string.
static func _stamp_of(file_name: String) -> String:
	var stem := file_name.get_basename()
	if stem.length() <= 15:
		return ""
	var stamp := stem.substr(stem.length() - 15, 15)
	return stamp if _is_stamp(stamp) else ""


## The stamp a `-N` sibling still carries before its collision suffix, so the
## plain file and its `-2` sibling compare on the same capture second.
static func _effective_stamp(file_name: String) -> String:
	var stamp := _stamp_of(file_name)
	if stamp != "":
		return stamp
	var stem := file_name.get_basename()
	var dash := stem.rfind("-")
	if dash <= 15:
		return ""
	var prefix := stem.substr(0, dash)
	var candidate := prefix.substr(prefix.length() - 15, 15)
	return candidate if _is_stamp(candidate) else ""


## Trailing `-N` never-overwrite counter, but only when it follows a stamp.
static func _sequence_of(file_name: String) -> int:
	if _stamp_of(file_name) != "" or _effective_stamp(file_name) == "":
		return 0
	var stem := file_name.get_basename()
	var tail := stem.substr(stem.rfind("-") + 1)
	if tail.is_empty() or not tail.is_valid_int():
		return 0
	return int(tail)


static func _is_stamp(stamp: String) -> bool:
	if stamp.length() != 15 or stamp[8] != "-":
		return false
	for index in stamp.length():
		if index == 8:
			continue
		var code := stamp.unicode_at(index)
		if code < 48 or code > 57:
			return false
	return true


func _scan_photo_files() -> Array:
	var files: Array = []
	var absolute := ProjectSettings.globalize_path(_directory)
	if DirAccess.dir_exists_absolute(absolute):
		var dir := DirAccess.open(absolute)
		if dir != null:
			var names: Array = []
			for file in dir.get_files():
				var name := str(file)
				if name.to_lower().ends_with(EXT):
					names.append(name)
			names.sort()
			for name in names:
				var path := _directory.path_join(name)
				files.append({
					"path": path,
					"name": name,
					"modified": int(FileAccess.get_modified_time(path)),
					"size": _photo_size(path),
				})
	return files


func _photo_size(path: String) -> int:
	if path.is_empty() or not FileAccess.file_exists(path):
		return -1
	var file := FileAccess.open(ProjectSettings.globalize_path(path), FileAccess.READ)
	if file == null:
		return -1
	return file.get_length()


static func _cache_key(path: String, modified: int, size: int) -> String:
	return "%s|%d|%d|%s" % [path, modified, size, CACHE_LOAD_KEY]


func _thumbnail_for(path: String, modified: int, size: int) -> Dictionary:
	var key := _cache_key(path, modified, size)
	if _cache.has(path):
		var cached: Dictionary = _cache[path]
		if str(cached.get("key", "")) == key:
			_cache_hits += 1
			return {"texture": cached["texture"], "key": key, "hit": true}
		_invalidate_cache_path(path)
	_cache_misses += 1
	var image := _disk_load(key)
	if image == null:
		image = _load_image(path)
		if image == null:
			return {}
		_make_cache_thumbnail(image)
		_disk_store(key, image)
		_cache_decodes += 1
	var bytes := image.get_data().size() + CACHE_ENTRY_OVERHEAD_BYTES
	var texture := ImageTexture.create_from_image(image)
	return {"texture": texture, "key": key, "bytes": bytes, "hit": false}


func _make_cache_thumbnail(image: Image) -> void:
	if image.is_empty():
		return
	var width := image.get_width()
	var height := image.get_height()
	if width <= CACHE_THUMB_WIDTH and height <= CACHE_THUMB_HEIGHT:
		return
	var scale := minf(
		float(CACHE_THUMB_WIDTH) / float(width),
		float(CACHE_THUMB_HEIGHT) / float(height)
	)
	var target_width := clampi(int(round(width * scale)), 1, CACHE_THUMB_WIDTH)
	var target_height := clampi(int(round(height * scale)), 1, CACHE_THUMB_HEIGHT)
	image.resize(target_width, target_height, Image.INTERPOLATE_BILINEAR)


## Drop cached entries for files that vanished, were renamed/replaced, or no
## longer match the current folder listing (changed contents).
func _prune_cache(files: Array) -> void:
	var current: Dictionary = {}
	for item in files:
		var path := str(item["path"])
		var modified := int(item["modified"])
		var size := int(item["size"])
		current[path] = {
			"modified": modified,
			"size": size,
			"key": _cache_key(path, modified, size),
		}
	for path in _cache_order.duplicate():
		var cached: Dictionary = _cache.get(path, {})
		if cached.is_empty():
			_cache_order.erase(path)
			continue
		if not current.has(path):
			_invalidate_cache_path(path)
			continue
		var meta: Dictionary = current[path]
		if int(cached.get("modified", 0)) != int(meta["modified"]) \
				or int(cached.get("size", 0)) != int(meta["size"]) \
				or str(cached.get("key", "")) != str(meta["key"]):
			_invalidate_cache_path(path)


## Commit only the listed grid entries to the cache, oldest first so the
## newest stays most-recently-used and displaced older entries are evicted.
func _finalize_cache(entries: Array) -> void:
	for index in range(entries.size() - 1, -1, -1):
		var entry: Dictionary = entries[index]
		var path := str(entry["path"])
		if bool(entry.get("_cache_hit", false)) and _cache.has(path):
			_touch_cache_path(path)
			continue
		if _cache.has(path):
			_invalidate_cache_path(path)
		var bytes := int(entry.get("_cache_bytes", 0))
		_cache[path] = {
			"key": str(entry["_cache_key"]),
			"modified": int(entry["modified"]),
			"size": int(entry.get("_cache_size", -1)),
			"bytes": bytes,
			"texture": entry["texture"],
		}
		_cache_order.append(path)
		_cache_bytes += bytes
		_trim_cache()


func _touch_cache_path(path: String) -> void:
	if not _cache.has(path):
		return
	_cache_order.erase(path)
	_cache_order.append(path)


func _invalidate_cache_path(path: String) -> void:
	if _cache.has(path):
		var cached: Dictionary = _cache[path]
		if _disk_remove_key(str(cached.get("key", ""))):
			_disk_deletes += 1
	if _remove_cache_path(path):
		_cache_invalidations += 1


func _remove_cache_path(path: String) -> bool:
	if not _cache.has(path):
		return false
	var cached: Dictionary = _cache[path]
	_cache_bytes = maxi(0, _cache_bytes - int(cached.get("bytes", 0)))
	_cache.erase(path)
	_cache_order.erase(path)
	return true


func _trim_cache() -> void:
	while not _cache_order.is_empty() \
			and (_cache.size() > CACHE_MAX_ENTRIES or _cache_bytes > CACHE_MAX_BYTES):
		var victim := str(_cache_order[0])
		if not _remove_cache_path(victim):
			_cache_order.pop_front()
			continue
		_cache_evictions += 1


func _clear_cache() -> void:
	_cache.clear()
	_cache_order.clear()
	_cache_bytes = 0


# --- persistent thumbnail cache (L2) ---------------------------------------

## Per-folder L2 directory: `user://photo_thumb_cache/<sha256(folder)>`. The
## folder shard keeps galleries over different folders from pruning or
## evicting each other's entries.
func _disk_dir() -> String:
	return CACHE_DISK_DIR.path_join(_directory.sha256_text())


func _disk_file(key: String) -> String:
	return _disk_dir().path_join(
		CACHE_DISK_PREFIX + key.sha256_text() + CACHE_DISK_EXT
	)


func _disk_absolute(name: String) -> String:
	return ProjectSettings.globalize_path(_disk_dir().path_join(name))


func _disk_absolute_for_key(key: String) -> String:
	return ProjectSettings.globalize_path(_disk_file(key))


## L2 lookup: returns the encoded thumbnail image or null. A missing file is a
## miss; a non-PNG, oversized, or unreadable file is counted corrupt, removed,
## and treated as a miss so the caller decodes the source and replaces it.
func _disk_load(key: String) -> Image:
	if not _disk_enabled or key.is_empty():
		return null
	var absolute := _disk_absolute_for_key(key)
	if not FileAccess.file_exists(absolute):
		_disk_misses += 1
		return null
	var image := _load_cache_png(absolute)
	if image == null:
		_disk_corrupt += 1
		_disk_misses += 1
		if _disk_remove_file(absolute):
			_disk_deletes += 1
		return null
	_disk_hits += 1
	return image


## Read an L2 PNG quietly: check the signature before the loader can log an
## error on text/truncated files, then bound the decoded dimensions.
func _load_cache_png(absolute: String) -> Image:
	var file := FileAccess.open(absolute, FileAccess.READ)
	if file == null:
		return null
	var magic := file.get_buffer(8)
	file.close()
	if magic.size() != 8:
		return null
	if magic != PackedByteArray([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]):
		return null
	var image := Image.new()
	if image.load(absolute) != OK or image.is_empty():
		return null
	if image.get_width() <= 0 or image.get_height() <= 0 \
			or image.get_width() > CACHE_THUMB_WIDTH \
			or image.get_height() > CACHE_THUMB_HEIGHT:
		return null
	return image


## L2 write: atomic `.tmp` + rename of the bounded PNG. Failures are silent
## (counted) and never affect the in-memory thumbnail or the photo folder.
func _disk_store(key: String, image: Image) -> void:
	if not _disk_enabled or key.is_empty() or image == null or image.is_empty():
		return
	var absolute := _disk_absolute_for_key(key)
	DirAccess.make_dir_recursive_absolute(absolute.get_base_dir())
	var temp := absolute + ".tmp"
	var name := absolute.get_file()
	var previous := _disk_file_size(name) if _disk_names.has(name) else -1
	if image.save_png(temp) != OK:
		if FileAccess.file_exists(temp):
			DirAccess.remove_absolute(temp)
		_disk_write_failures += 1
		return
	if FileAccess.file_exists(absolute):
		DirAccess.remove_absolute(absolute)
	if DirAccess.rename_absolute(temp, absolute) != OK:
		DirAccess.remove_absolute(temp)
		_disk_write_failures += 1
		return
	_disk_writes += 1
	_write_shard_source(_directory.sha256_text())
	if not _disk_names.has(name):
		_disk_names.append(name)
		_disk_names.sort()
	_disk_bytes = maxi(0, _disk_bytes - maxi(previous, 0)) \
		+ maxi(_disk_file_size(name), 0)
	_trim_disk_cache()


## Re-scan the L2 folder into the sorted file index and total byte size.
func _refresh_disk_index() -> void:
	_disk_names.clear()
	_disk_bytes = 0
	if not _disk_enabled:
		return
	var dir := DirAccess.open(ProjectSettings.globalize_path(_disk_dir()))
	if dir == null:
		return
	var names: Array = []
	for file in dir.get_files():
		var name := str(file)
		if name.begins_with(CACHE_DISK_PREFIX) and name.ends_with(CACHE_DISK_EXT):
			names.append(name)
	names.sort()
	for name in names:
		var size := _disk_file_size(str(name))
		if size < 0:
			continue
		_disk_names.append(str(name))
		_disk_bytes += size


func _disk_file_size(name: String) -> int:
	return _file_length_abs(_disk_absolute(name))


func _file_length_abs(absolute: String) -> int:
	var file := FileAccess.open(absolute, FileAccess.READ)
	if file == null:
		return -1
	return file.get_length()


func _disk_remove_file(absolute: String) -> bool:
	if not FileAccess.file_exists(absolute):
		return false
	return DirAccess.remove_absolute(absolute) == OK


func _disk_remove_key(key: String) -> bool:
	if not _disk_enabled or key.is_empty():
		return false
	var name := _disk_file(key).get_file()
	var size := _disk_file_size(name)
	var removed := _disk_remove_file(_disk_absolute_for_key(key))
	if removed:
		_disk_drop_name(name, size)
	return removed


## Keep the in-memory index in step with one removed file.
func _disk_drop_name(name: String, bytes: int) -> void:
	_disk_names.erase(name)
	_disk_bytes = maxi(0, _disk_bytes - maxi(bytes, 0))


## Drop L2 entries whose source identity is no longer in the folder listing
## (deleted, renamed, or replaced with a changed mtime/size). Scoped to this
## gallery folder's own shard, so other galleries are never pruned.
func _prune_disk_cache(files: Array) -> void:
	if not _disk_enabled:
		return
	_ensure_disk_sweep()
	var current: Dictionary = {}
	for item in files:
		var key := _cache_key(
			str(item["path"]), int(item["modified"]), int(item["size"])
		)
		current[CACHE_DISK_PREFIX + key.sha256_text() + CACHE_DISK_EXT] = true
	_refresh_disk_index()
	for name in _disk_names.duplicate():
		if current.has(str(name)):
			continue
		var size := _disk_file_size(str(name))
		if _disk_remove_file(_disk_absolute(str(name))):
			_disk_drop_name(str(name), size)
			_disk_deletes += 1


# --- global shard sweep ---------------------------------------------------

## Run the automatic sweep once per gallery instance, on cache initialization
## (the first refresh that touches L2). An explicit `sweep_disk_cache()` call
## always runs, so tests can re-enforce tightened bounds deterministically.
func _ensure_disk_sweep() -> void:
	if _sweep_done or not _disk_enabled:
		return
	sweep_disk_cache()


## Sorted shard directory names under `user://photo_thumb_cache`.
func _shard_dirs() -> Array:
	var shards: Array = []
	var dir := DirAccess.open(ProjectSettings.globalize_path(CACHE_DISK_DIR))
	if dir == null:
		return shards
	for sub in dir.get_directories():
		shards.append(str(sub))
	shards.sort()
	return shards


static func _is_disk_cache_name(name: String) -> bool:
	return name.begins_with(CACHE_DISK_PREFIX) and name.ends_with(CACHE_DISK_EXT)


## `source.txt` maps a sha256 shard name back to its photo folder. It is
## written before a shard's first entry and never counted as a thumbnail.
func _write_shard_source(shard: String) -> void:
	var path := CACHE_DISK_DIR.path_join(shard).path_join(CACHE_DISK_SOURCE_FILE)
	if FileAccess.file_exists(path):
		return
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(CACHE_DISK_DIR.path_join(shard))
	)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(_directory)
	file.close()


func _read_shard_source(shard: String) -> String:
	var path := CACHE_DISK_DIR.path_join(shard).path_join(CACHE_DISK_SOURCE_FILE)
	if not FileAccess.file_exists(path):
		return ""
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var text := file.get_as_text().strip_edges()
	file.close()
	return text


func _png_magic_ok(absolute: String) -> bool:
	var file := FileAccess.open(absolute, FileAccess.READ)
	if file == null:
		return false
	var magic := file.get_buffer(8)
	file.close()
	return magic == PackedByteArray(
		[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
	)


func _remove_shard_dir(shard: String) -> bool:
	var absolute_dir := ProjectSettings.globalize_path(
		CACHE_DISK_DIR.path_join(shard)
	)
	var source := absolute_dir.path_join(CACHE_DISK_SOURCE_FILE)
	if FileAccess.file_exists(source):
		DirAccess.remove_absolute(source)
	DirAccess.remove_absolute(absolute_dir)
	return not DirAccess.dir_exists_absolute(absolute_dir)


## Bound the whole sharded store: prune shards whose recorded source folder no
## longer exists (never the active shard), remove corrupt/unreadable cache
## files, then evict oldest-write-first (mtime, shard, filename) until the
## global shard/byte ceilings hold. Under the ceilings nothing needed by an
## existing photo is touched; over them the deterministic victims are the
## oldest writes. Corrupt files and unreadable shards are counted and skipped,
## never fatal. No-op (and no scan) while L2 is disabled.
func sweep_disk_cache() -> Dictionary:
	if not _disk_enabled:
		var disabled := {
			"enabled": false,
			"shards": 0,
			"bytes": 0,
			"limit_shards": _sweep_max_shards,
			"limit_bytes": _sweep_max_bytes,
			"stale_shards": 0,
			"evicted": 0,
			"corrupt": 0,
			"evicted_names": [],
			"stale_names": [],
			"corrupt_names": [],
		}
		_sweep_last = disabled
		return disabled
	_sweep_done = true
	_sweep_runs += 1
	var active := _directory.sha256_text()
	var kept: Array = []
	var shard_remaining: Dictionary = {}
	var stale_names: Array = []
	var corrupt_names: Array = []
	for shard in _shard_dirs():
		var absolute_dir := ProjectSettings.globalize_path(
			CACHE_DISK_DIR.path_join(shard)
		)
		var dir := DirAccess.open(absolute_dir)
		if dir == null:
			# Unreadable shard: counted, left in place, never fatal.
			corrupt_names.append(shard + "/*")
			continue
		var files: Array = []
		for file in dir.get_files():
			var name := str(file)
			if not _is_disk_cache_name(name):
				continue
			var absolute_file := absolute_dir.path_join(name)
			var size := _file_length_abs(absolute_file)
			# The active shard is validated lazily by `_disk_load`, which owns
			# its `_disk_corrupt`/`_disk_deletes` counters; the sweep only
			# inspects shards nothing else visits this session.
			if shard != active and (size <= 0 or not _png_magic_ok(absolute_file)):
				if DirAccess.remove_absolute(absolute_file) == OK:
					corrupt_names.append(shard + "/" + name)
				continue
			files.append({
				"shard": shard,
				"name": name,
				"bytes": maxi(size, 0),
				"modified": int(FileAccess.get_modified_time(absolute_file)),
			})
		var source := _read_shard_source(shard)
		var stale: bool = shard != active and not source.is_empty() \
			and not DirAccess.dir_exists_absolute(
				ProjectSettings.globalize_path(source)
			)
		if stale:
			for file in dir.get_files():
				DirAccess.remove_absolute(absolute_dir.path_join(str(file)))
			DirAccess.remove_absolute(absolute_dir)
			stale_names.append(shard)
			continue
		if files.is_empty():
			# Nothing left to keep: drop a manifest-only shard quietly.
			_remove_shard_dir(shard)
			continue
		shard_remaining[shard] = files.size()
		kept.append_array(files)
	kept.sort_custom(_sweep_eviction_before)
	var total := 0
	for item in kept:
		total += int(item["bytes"])
	var shard_count := shard_remaining.size()
	var evicted_names: Array = []
	var cursor := 0
	while (shard_count > _sweep_max_shards or total > _sweep_max_bytes) \
			and cursor < kept.size():
		var victim: Dictionary = kept[cursor]
		cursor += 1
		var shard := str(victim["shard"])
		var absolute_file := ProjectSettings.globalize_path(
			CACHE_DISK_DIR.path_join(shard).path_join(str(victim["name"]))
		)
		if DirAccess.remove_absolute(absolute_file) != OK:
			continue
		evicted_names.append(shard + "/" + str(victim["name"]))
		total -= int(victim["bytes"])
		shard_remaining[shard] = int(shard_remaining[shard]) - 1
		if int(shard_remaining[shard]) <= 0:
			shard_remaining.erase(shard)
			shard_count -= 1
			_remove_shard_dir(shard)
	_sweep_stale_shards += stale_names.size()
	_sweep_evicted += evicted_names.size()
	_sweep_corrupt += corrupt_names.size()
	_sweep_shards = shard_count
	_sweep_bytes = total
	var result := {
		"enabled": true,
		"shards": shard_count,
		"bytes": total,
		"limit_shards": _sweep_max_shards,
		"limit_bytes": _sweep_max_bytes,
		"stale_shards": stale_names.size(),
		"evicted": evicted_names.size(),
		"corrupt": corrupt_names.size(),
		"evicted_names": evicted_names,
		"stale_names": stale_names,
		"corrupt_names": corrupt_names,
	}
	_sweep_last = result
	_refresh_disk_index()
	return result


func _sweep_eviction_before(a: Dictionary, b: Dictionary) -> bool:
	if int(a["modified"]) != int(b["modified"]):
		return int(a["modified"]) < int(b["modified"])
	if str(a["shard"]) != str(b["shard"]):
		return str(a["shard"]) < str(b["shard"])
	return str(a["name"]) < str(b["name"])


## Evict oldest-written entries first (mtime, then filename) until both the
## entry and byte ceilings hold. Deterministic for a fixed file set.
func _trim_disk_cache() -> void:
	if not _disk_enabled:
		return
	var entries: Array = []
	for name in _disk_names:
		var size := _disk_file_size(str(name))
		if size < 0:
			continue
		entries.append({
			"name": str(name),
			"bytes": size,
			"modified": int(FileAccess.get_modified_time(
				_disk_absolute(str(name))
			)),
		})
	entries.sort_custom(_disk_eviction_before)
	var total := _disk_bytes
	while (entries.size() > _disk_max_entries or total > _disk_max_bytes) \
			and not entries.is_empty():
		var victim: Dictionary = entries.pop_front()
		if not _disk_remove_file(_disk_absolute(str(victim["name"]))):
			continue
		_disk_drop_name(str(victim["name"]), int(victim["bytes"]))
		total -= int(victim["bytes"])
		_disk_evictions += 1


func _disk_eviction_before(a: Dictionary, b: Dictionary) -> bool:
	if int(a["modified"]) != int(b["modified"]):
		return int(a["modified"]) < int(b["modified"])
	return str(a["name"]) < str(b["name"])


func _load_image(path: String) -> Image:
	if path.is_empty() or not FileAccess.file_exists(path):
		return null
	var image := Image.new()
	if image.load(ProjectSettings.globalize_path(path)) != OK or image.is_empty():
		return null
	return image


func _announce(text: String) -> void:
	if _a11y == null:
		return
	_a11y.accessibility_live = A11Y_LIVE_POLITE
	_a11y.text = _bounded(text)
	_announce_count += 1


func _bounded(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_MAX:
		return trimmed.substr(0, A11Y_MAX).strip_edges()
	return trimmed


func _fmt_int(value: int) -> String:
	if _i18n != null and _i18n.has_method("format_int"):
		return str(_i18n.format_int(value))
	return str(value)


func _bounded_status(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_STATUS_MAX:
		return trimmed.substr(0, A11Y_STATUS_MAX).strip_edges()
	return trimmed


func _bounded_desc(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() > A11Y_DESC_MAX:
		return trimmed.substr(0, A11Y_DESC_MAX).strip_edges()
	return trimmed


func _t(key: String, fallback: String, params := {}) -> String:
	if _i18n == null:
		return fallback if params.is_empty() else fallback.format(params)
	var value := str(_i18n.t(key, params))
	if value.is_empty() or value == "!%s!" % key:
		return fallback if params.is_empty() else fallback.format(params)
	return value
