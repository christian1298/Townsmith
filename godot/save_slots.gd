extends RefCounted

## Shared three-slot file layout for the campaign (docs/86, docs/97).
##
## The main-menu picker and the in-game Save As dialog must agree on the exact
## paths and sidecar shape: `slots/slot-N.json`, `slot-N.meta.json` (player
## name), `slot-N.info.json` (population/day), and `slot-N.thumb.png`. Keeping
## the atomic name write and both readers here means rename, Save As, and the
## picker cannot drift apart.
##
## The helper is stateless: every function takes the campaign root directory
## (Godot's `user://world_placement`, or an isolated smoke fixture) so callers
## own their own path policy.

const SLOT_DIR := "slots"
const SLOT_FILE_TEMPLATE := "slot-%d.json"
const SLOT_META_TEMPLATE := "slot-%d.meta.json"
const SLOT_INFO_TEMPLATE := "slot-%d.info.json"
const SLOT_THUMB_SUFFIX := ".thumb.png"
const SLOT_COUNT := 3
## A name is a short label, not a description: trim it and bound it.
const SLOT_NAME_MAX := 24
## Above this size the sidecar is ignored rather than parsed.
const SLOT_META_LIMIT := 4 * 1024
const POPULATION_MAX := 10_000_000
const AGE_DAYS_MAX := 100_000


static func clamp_slot(slot: int) -> int:
	return clampi(slot, 1, SLOT_COUNT)


static func slot_path(root: String, slot: int) -> String:
	return root.path_join(SLOT_DIR).path_join(SLOT_FILE_TEMPLATE % clamp_slot(slot))


static func meta_path(root: String, slot: int) -> String:
	return root.path_join(SLOT_DIR).path_join(SLOT_META_TEMPLATE % clamp_slot(slot))


static func info_path(root: String, slot: int) -> String:
	return root.path_join(SLOT_DIR).path_join(SLOT_INFO_TEMPLATE % clamp_slot(slot))


static func thumb_path(root: String, slot: int) -> String:
	return slot_path(root, slot).get_basename() + SLOT_THUMB_SUFFIX


## Size in bytes, or -1 when the file is missing/unreadable.
static func file_size(path: String) -> int:
	if not FileAccess.file_exists(path):
		return -1
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return -1
	var size := file.get_length()
	file.close()
	return size


## A missing or zero-byte save is free. A present but unreadable file still
## counts as occupied, so Save As asks before replacing it.
static func is_occupied(root: String, slot: int) -> bool:
	return file_size(slot_path(root, slot)) > 0


## Trim, then bound to `SLOT_NAME_MAX`. Whitespace-only means "no name".
static func normalize_name(text: String) -> String:
	var trimmed := text.strip_edges()
	return trimmed.substr(0, SLOT_NAME_MAX).strip_edges()


## `{name, updated_unix}` or `{}` when missing, malformed, or oversized. A bad
## sidecar must never stop a picker or dialog from opening.
static func read_meta(root: String, slot: int) -> Dictionary:
	var path := meta_path(root, slot)
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	if file.get_length() > SLOT_META_LIMIT:
		file.close()
		return {}
	var text := file.get_as_text()
	file.close()
	if text.is_empty():
		return {}
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	return parsed


## `{population, age_days}` or `{}`. Values outside the accepted range are
## dropped, so a hand-edited or corrupted sidecar never renders as `-1`.
static func read_info(root: String, slot: int) -> Dictionary:
	var path := info_path(root, slot)
	if not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	if file.get_length() > SLOT_META_LIMIT:
		file.close()
		return {}
	var text := file.get_as_text()
	file.close()
	if text.is_empty():
		return {}
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	var data: Dictionary = parsed
	var result := {}
	if data.has("population"):
		var population := int(data.get("population", -1))
		if population >= 0 and population <= POPULATION_MAX:
			result["population"] = population
	if data.has("age_days"):
		var age_days := int(data.get("age_days", -1))
		if age_days >= 0 and age_days <= AGE_DAYS_MAX:
			result["age_days"] = age_days
	return result


## Persist a name atomically (temp file + rename). `name` is normalized here so
## every caller gets the same 24-character bound. Returns false when the
## sidecar could not be written; the save itself is never rolled back.
static func write_meta(root: String, slot: int, name: String) -> bool:
	var path := meta_path(root, slot)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var temp := path + ".tmp"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify({
		"name": normalize_name(name),
		"updated_unix": int(Time.get_unix_time_from_system()),
	}))
	file.close()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	return DirAccess.rename_absolute(temp, path) == OK
