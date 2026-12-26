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
##
## Duplicate and delete act on the whole slot, not just the save: the four
## artifacts (`slot-N.json`, `.meta.json`, `.info.json`, `.thumb.png`) are one
## unit. `copy_slot_artifacts` refuses a same-slot or occupied target and copies
## every artifact byte-exactly, while `delete_slot_artifacts` removes them all.
## Keeping both here means the picker, its smoke, and any future dialog cannot
## disagree about what a slot owns.
##
## Real thumbnails are captured by the world after a successful save and written
## beside the slot as `slot-N.thumb.png` (320x180 by default). The camera pose
## that produced the image is merged into the display-side `slot-N.info.json`
## sidecar as `thumbnail_pose`; no save byte or save checksum changes. Capture
## and repair are best effort: a missing, unreadable, or unwritable image never
## fails the save.
##
## Preview repair for the picker is also here: `repair_previews(root)` scans the
## three slots without touching a save. A missing thumbnail is generated from
## stable save facts; an unreadable PNG is copied to `<thumb>.corrupt` and
## regenerated; a readable PNG keeps its exact bytes; a free slot is skipped.
## Generation is procedural and deterministic (128x72 RGBA, derived from the
## slot number, population, age, and a SHA-256 digest of the save bytes), so the
## same save and facts always produce byte-identical PNGs. Repair only runs for
## slots whose save is a readable JSON object; a corrupt save is left alone.

const Design = preload("res://ui_theme.gd")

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
## City age ids in progression order (`progression_state.age` / `age_index`).
## Stored in the display-only info sidecar so legacy files without them read
## as unavailable instead of a fabricated zero.
const CITY_AGE_IDS := ["wood", "masonry", "industrial", "modern", "information"]
const BUILDING_COUNT_MAX := 10_000_000
## Suffix for the read-only copy kept beside a replaced, unreadable preview.
const CORRUPT_SUFFIX := ".corrupt"
const PREVIEW_WIDTH := 128
const PREVIEW_HEIGHT := 72
const PREVIEW_FORMAT := Image.FORMAT_RGBA8
const PREVIEW_VERSION := "townsmith-slot-preview-v1"
## Real capture size for a slot preview. The picker scales it down to a row.
const THUMB_WIDTH := 320
const THUMB_HEIGHT := 180
## Saves above this size are treated as readable without a JSON parse, matching
## the picker's probe so Repair never second-guesses a large valid save.
const SAVE_PARSE_LIMIT := 4 * 1024 * 1024
## Sidecar key holding the camera pose that produced the real thumbnail.
const THUMB_POSE_KEY := "thumbnail_pose"
## Display-only info-sidecar keys for the live content pack recorded from the
## save header. Base-only saves omit all three keys so their sidecar shape (and
## bytes) stay unchanged; these fields never enter the save JSON itself.
const INFO_CONTENT_PACK_ID_KEY := "content_pack_id"
const INFO_CONTENT_PACK_VERSION_KEY := "content_pack_version"
const INFO_CONTENT_PACK_CHECKSUM_KEY := "content_pack_checksum"
## Bounds for the display-only pack identity copied from a save header.
const CONTENT_PACK_ID_MAX := 128
const CONTENT_PACK_VERSION_MAX := 64
const CONTENT_PACK_CHECKSUM_MAX := 96

## Latin fold table for the picker search. Deliberately small and explicit: the
## save list is name/city text, and a fixed table keeps the match deterministic
## (no locale collation) and testable. Lowercasing happens first, so only
## lowercase pairs are needed.
const FOLD_PAIRS := [
	["ä", "a"],
	["ö", "o"],
	["ü", "u"],
	["ß", "ss"],
	["é", "e"],
	["è", "e"],
	["à", "a"],
	["ç", "c"],
	["ñ", "n"],
	["æ", "ae"],
	["œ", "oe"],
]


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


## Every file the picker may read or write for one slot, in copy/delete order.
## A partial slot (a stray sidecar or preview without a save) is still a slot
## with bytes on disk, so the action layer treats all four as one unit.
static func slot_artifact_paths(root: String, slot: int) -> Array:
	return [
		slot_path(root, slot),
		meta_path(root, slot),
		info_path(root, slot),
		thumb_path(root, slot),
	]


## True when the slot holds no artifact at all, save included. A zero-byte or
## unreadable save still counts as occupied, matching `is_occupied`, so a
## duplicate never replaces something the picker cannot even read.
static func slot_is_free(root: String, slot: int) -> bool:
	if is_occupied(root, slot):
		return false
	for path in slot_artifact_paths(root, slot):
		if FileAccess.file_exists(path):
			return false
	return true


## Copy every artifact of `source` into `target`: the save byte-for-byte through
## a temp file and an atomic rename, then the name/info sidecars and the preview
## (each byte-exact, best effort). The target must be free, so an occupied or
## partial slot is never replaced; `source == target` is refused.
##
## `source_save` overrides the file the save bytes come from. The main menu uses
## it for the slot-1 legacy `world.json`, whose sidecars still live beside the
## numbered slot. A failure copying the save writes nothing; a failure copying a
## sidecar rolls back only what this call created.
static func copy_slot_artifacts(
	root: String, source: int, target: int, source_save := ""
) -> bool:
	if source == target:
		return false
	if not slot_is_free(root, target):
		return false
	var source_path := source_save if not source_save.is_empty() else slot_path(root, source)
	if not FileAccess.file_exists(source_path):
		return false
	var target_path := slot_path(root, target)
	DirAccess.make_dir_recursive_absolute(target_path.get_base_dir())
	if not _copy_exact_atomic(source_path, target_path):
		return false
	var written: Array = []
	var targets := slot_artifact_paths(root, target)
	var sources := slot_artifact_paths(root, source)
	for index in range(1, sources.size()):
		var from_path := str(sources[index])
		var to_path := str(targets[index])
		if not FileAccess.file_exists(from_path):
			continue
		if not _copy_exact_atomic(from_path, to_path):
			_remove_paths([target_path] + written)
			return false
		written.append(to_path)
	return true


## Remove every artifact of `slot`. The legacy `world.json` beside `slots/` is
## not a slot artifact and is left alone. Returns the number of files removed.
static func delete_slot_artifacts(root: String, slot: int) -> int:
	var removed := 0
	for path in slot_artifact_paths(root, slot):
		if DirAccess.remove_absolute(path) == OK:
			removed += 1
	# A quarantined preview belongs to the same slot; dropping the save would
	# otherwise leave a stale `.corrupt` copy behind.
	var corrupt := thumb_path(root, slot) + CORRUPT_SUFFIX
	if DirAccess.remove_absolute(corrupt) == OK:
		removed += 1
	return removed


## Byte-exact copy in bounded chunks through `<path>.tmp`, then an atomic
## rename. The source is never parsed or rewritten, so a copied save stays
## byte-identical to its origin.
static func _copy_exact_atomic(source_path: String, target_path: String) -> bool:
	var source := FileAccess.open(source_path, FileAccess.READ)
	if source == null:
		return false
	var temp_path := target_path + ".tmp"
	var target := FileAccess.open(temp_path, FileAccess.WRITE)
	if target == null:
		source.close()
		return false
	var remaining := source.get_length()
	while remaining > 0:
		var chunk := source.get_buffer(mini(remaining, 64 * 1024))
		if chunk.is_empty():
			break
		target.store_buffer(chunk)
		remaining -= chunk.size()
	source.close()
	target.close()
	if remaining != 0:
		DirAccess.remove_absolute(temp_path)
		return false
	if FileAccess.file_exists(target_path):
		DirAccess.remove_absolute(temp_path)
		return false
	return DirAccess.rename_absolute(temp_path, target_path) == OK


static func _remove_paths(paths: Array) -> void:
	for path in paths:
		if FileAccess.file_exists(str(path)):
			DirAccess.remove_absolute(str(path))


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


## `{population, age_days, city_name, city_age, city_tier, completed_buildings,
## placement_count, thumbnail_pose}` or `{}`. Values outside the accepted
## range are dropped, so a hand-edited or corrupted sidecar never renders as
## `-1`. `day` is accepted as an alias for `age_days` and `city_name`/`name`
## carry the city label, so a save-header writer can extend the sidecar
## without a new reader. The picker still prefers the rename sidecar for the
## displayed name. New city age/tier/building metadata is additive: missing,
## wrong-typed, fractional, out-of-range, or age/tier-mismatched fields are
## omitted so the picker shows the localized `—` marker.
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
	var parser := JSON.new()
	if parser.parse(text) != OK or typeof(parser.data) != TYPE_DICTIONARY:
		return {}
	var data: Dictionary = parser.data
	var result := {}
	var population_value = data.get("population")
	if typeof(population_value) == TYPE_INT or typeof(population_value) == TYPE_FLOAT:
		var population := int(population_value)
		if population >= 0 and population <= POPULATION_MAX:
			result["population"] = population
	var day_key := "age_days" if data.has("age_days") else "day"
	var day_value = data.get(day_key)
	if typeof(day_value) == TYPE_INT or typeof(day_value) == TYPE_FLOAT:
		var age_days := int(day_value)
		if age_days >= 0 and age_days <= AGE_DAYS_MAX:
			result["age_days"] = age_days
	var city_key := "city_name" if data.has("city_name") else "name"
	if data.has(city_key):
		var city_name := normalize_name(str(data.get(city_key, "")))
		if not city_name.is_empty():
			result["city_name"] = city_name
	# Additive city age/tier/building metadata. Accept only a known age id and
	# whole-number counts in range; drop a coherent-looking pair that disagrees.
	var raw_age = data.get("city_age")
	if typeof(raw_age) == TYPE_STRING:
		var city_age := str(raw_age).strip_edges().to_lower()
		if CITY_AGE_IDS.has(city_age):
			result["city_age"] = city_age
	var city_tier := _info_whole_number(data.get("city_tier"), 1, CITY_AGE_IDS.size())
	if result.has("city_age") and city_tier >= 1 \
			and str(CITY_AGE_IDS[city_tier - 1]) != str(result["city_age"]):
		result.erase("city_age")
		city_tier = -1
	if city_tier >= 1:
		result["city_tier"] = city_tier
	var completed_buildings := _info_whole_number(
		data.get("completed_buildings"), 0, BUILDING_COUNT_MAX)
	if completed_buildings >= 0:
		result["completed_buildings"] = completed_buildings
	var placement_count := _info_whole_number(
		data.get("placement_count"), 0, BUILDING_COUNT_MAX)
	if placement_count >= 0:
		result["placement_count"] = placement_count
	if data.has("thumbnail_pose") and typeof(data.get("thumbnail_pose")) == TYPE_DICTIONARY:
		result[THUMB_POSE_KEY] = data.get(THUMB_POSE_KEY)
	# Display-only live-pack identity. A partial or malformed identity is
	# dropped as a unit so the picker renders the localized missing marker.
	var pack_id := valid_content_pack_id(data.get(INFO_CONTENT_PACK_ID_KEY))
	if not pack_id.is_empty():
		result[INFO_CONTENT_PACK_ID_KEY] = pack_id
		var pack_version := valid_content_pack_version(
			data.get(INFO_CONTENT_PACK_VERSION_KEY))
		if not pack_version.is_empty():
			result[INFO_CONTENT_PACK_VERSION_KEY] = pack_version
		var pack_checksum := valid_content_pack_checksum(
			data.get(INFO_CONTENT_PACK_CHECKSUM_KEY))
		if not pack_checksum.is_empty():
			result[INFO_CONTENT_PACK_CHECKSUM_KEY] = pack_checksum
	return result


## Bounded printable single-line text, or "" when wrong-typed, blank,
## over-long, or carrying control characters. Shared by the save-header reader
## and the read_info validator so both sides agree on what is renderable.
static func _bounded_pack_text(value: Variant, max_length: int) -> String:
	if typeof(value) != TYPE_STRING and typeof(value) != TYPE_STRING_NAME:
		return ""
	var raw := str(value)
	if raw != raw.strip_edges():
		return ""
	if raw.is_empty() or raw.length() > max_length:
		return ""
	for index in raw.length():
		var code := raw.unicode_at(index)
		if code < 0x20 or code == 0x7f:
			return ""
	return raw


## A valid live pack id, or "" for absent/base/malformed values.
static func valid_content_pack_id(value: Variant) -> String:
	var text := _bounded_pack_text(value, CONTENT_PACK_ID_MAX)
	if text.is_empty() or text.to_lower() == "base":
		return ""
	return text


## A valid pack version string, or "" when absent/malformed.
static func valid_content_pack_version(value: Variant) -> String:
	return _bounded_pack_text(value, CONTENT_PACK_VERSION_MAX)


## A valid pack/registry/documents checksum token (hex, `blake3:...`, etc.),
## or "" when absent/malformed.
static func valid_content_pack_checksum(value: Variant) -> String:
	var text := _bounded_pack_text(value, CONTENT_PACK_CHECKSUM_MAX)
	if text.is_empty():
		return ""
	for index in text.length():
		var code := text.unicode_at(index)
		var allowed := (
			(code >= 0x30 and code <= 0x39)
			or (code >= 0x41 and code <= 0x5a)
			or (code >= 0x61 and code <= 0x7a)
			or code == 0x3a
			or code == 0x5f
			or code == 0x2d
		)
		if not allowed:
			return ""
	return text


## Read-only, bounded pack identity from a save header, or `{}` for a
## base-only/malformed/missing/oversized save. Never writes or normalizes the
## save file. Recognizes the bridge D-034 v2 envelope (`pack_id`,
## `pack_checksum`, `registry_checksum`) and the server v3 envelope
## (`pack_id`, `pack_version`, `documents_checksum`) plus mirroring aliases.
## Base-only saves have no `content` object, so an empty result is the normal
## base case.
static func read_save_content_pack(path: String) -> Dictionary:
	if path.is_empty() or not FileAccess.file_exists(path):
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var size := file.get_length()
	if size <= 0 or size > SAVE_PARSE_LIMIT:
		file.close()
		return {}
	var text := file.get_as_text()
	file.close()
	if text.is_empty():
		return {}
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	var content = (parsed as Dictionary).get("content")
	if typeof(content) != TYPE_DICTIONARY:
		return {}
	var content_data: Dictionary = content
	var pack_id := ""
	for key in ["pack_id", "content_pack_id"]:
		pack_id = valid_content_pack_id(content_data.get(key))
		if not pack_id.is_empty():
			break
	if pack_id.is_empty():
		return {}
	var identity := {INFO_CONTENT_PACK_ID_KEY: pack_id}
	var version := ""
	for key in ["pack_version", "content_pack_version", "version"]:
		version = valid_content_pack_version(content_data.get(key))
		if not version.is_empty():
			break
	if not version.is_empty():
		identity[INFO_CONTENT_PACK_VERSION_KEY] = version
	var checksum := ""
	for key in [
		"pack_checksum", "documents_checksum", "registry_checksum",
		"content_pack_checksum", "checksum",
	]:
		checksum = valid_content_pack_checksum(content_data.get(key))
		if not checksum.is_empty():
			break
	if not checksum.is_empty():
		identity[INFO_CONTENT_PACK_CHECKSUM_KEY] = checksum
	return identity


## Apply `identity` to a raw info-sidecar dictionary in place. An empty
## identity (base-only save or invalid header) leaves a clean sidecar alone
## and removes stale pack keys so a badge can never outlive the saved identity.
## Returns true when any key in `data` changed.
static func _apply_content_pack_keys(data: Dictionary, identity: Dictionary) -> bool:
	var changed := false
	var pack_id := str(identity.get(INFO_CONTENT_PACK_ID_KEY, ""))
	if pack_id.is_empty():
		for key in [
			INFO_CONTENT_PACK_ID_KEY,
			INFO_CONTENT_PACK_VERSION_KEY,
			INFO_CONTENT_PACK_CHECKSUM_KEY,
		]:
			if data.has(key):
				data.erase(key)
				changed = true
		return changed
	if not data.has(INFO_CONTENT_PACK_ID_KEY) \
			or str(data.get(INFO_CONTENT_PACK_ID_KEY, "")) != pack_id:
		data[INFO_CONTENT_PACK_ID_KEY] = pack_id
		changed = true
	for key in [
		INFO_CONTENT_PACK_VERSION_KEY,
		INFO_CONTENT_PACK_CHECKSUM_KEY,
	]:
		var desired := str(identity.get(key, ""))
		if desired.is_empty():
			if data.has(key):
				data.erase(key)
				changed = true
		elif not data.has(key) or str(data.get(key, "")) != desired:
			data[key] = desired
			changed = true
	return changed


## Refresh the display-only content-pack keys in `slot-N.info.json` from the
## save header without touching the save. Base-only/missing sidecars with no
## pack keys are left byte-identical (no write at all); a matching identity is
## also a no-op. Atomic on change.
static func refresh_info_content_pack(root: String, slot: int) -> bool:
	var path := info_path(root, slot)
	var data := read_info_raw(root, slot)
	var identity := read_save_content_pack(slot_path(root, slot))
	if not _apply_content_pack_keys(data, identity):
		return true
	return _write_json_atomic(path, data)


## Whole JSON number in `[min_value, max_value]`, or -1 when missing, a wrong
## type, non-finite, fractional, or out of range. Godot parses JSON numbers as
## floats, so both int and integral float are accepted.
static func _info_whole_number(value: Variant, min_value: int, max_value: int) -> int:
	if typeof(value) != TYPE_INT and typeof(value) != TYPE_FLOAT:
		return -1
	var number := float(value)
	if not is_finite(number) or number != floor(number):
		return -1
	if number < float(min_value) or number > float(max_value):
		return -1
	return int(number)


## Persist a name atomically (temp file + rename). `name` is normalized here so
## every caller gets the same 24-character bound. Unknown keys already present
## (for example a future sidecar field) are preserved. Returns false when the
## sidecar could not be written; the save itself is never rolled back.
static func write_meta(root: String, slot: int, name: String) -> bool:
	var path := meta_path(root, slot)
	var data := read_meta(root, slot)
	data["name"] = normalize_name(name)
	data["updated_unix"] = int(Time.get_unix_time_from_system())
	return _write_json_atomic(path, data)


## Merge the real thumbnail's camera pose into the display-side info sidecar.
## Unknown fields (age, population, future keys) are preserved. Best effort:
## a failed write only loses the pose, never the image or the save.
static func record_thumbnail_pose(root: String, slot: int, pose: Dictionary) -> bool:
	if pose.is_empty():
		return true
	return merge_info(root, slot, {THUMB_POSE_KEY: pose})


## Read the raw info sidecar (all keys), or `{}`. Used for read-modify-write so
## `_touch_slot_info` and thumbnail capture cannot drop each other's fields.
static func read_info_raw(root: String, slot: int) -> Dictionary:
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
	return parsed if typeof(parsed) == TYPE_DICTIONARY else {}


## Read-modify-write the info sidecar atomically. Existing values are kept
## unless `values` replaces them; a bad file is treated as empty. The
## display-only content-pack identity is refreshed from the save header on
## every write (base-only saves add no pack keys) without parsing or writing
## the save itself.
static func merge_info(root: String, slot: int, values: Dictionary) -> bool:
	var data := read_info_raw(root, slot)
	for key in values.keys():
		data[key] = values[key]
	var pack_changed := _apply_content_pack_keys(
		data, read_save_content_pack(slot_path(root, slot)))
	if values.is_empty() and not pack_changed:
		return true
	return _write_json_atomic(info_path(root, slot), data)


## True when the slot holds a save the game should be able to load: a non-empty
## JSON object. Oversized saves are accepted without parsing, matching the
## picker's probe. Repair uses this gate so a corrupt save is never touched.
static func save_is_readable(root: String, slot: int) -> bool:
	var path := slot_path(root, slot)
	if not FileAccess.file_exists(path):
		return false
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	var size := file.get_length()
	file.close()
	if size <= 0:
		return false
	if size > SAVE_PARSE_LIMIT:
		return true
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		return false
	var parsed = JSON.parse_string(text)
	return typeof(parsed) == TYPE_DICTIONARY


## Scan all three slots in `root` (the campaign directory holding `slots/`).
## Returns `{repaired, skipped, corrupt}`. `corrupt` counts unreadable previews
## found and preserved; they are also included in `repaired` when regenerated.
## A slot whose save is not loadable is skipped without touching its save or
## preview: Repair must never rewrite anything beside a corrupt save.
static func repair_previews(root: String) -> Dictionary:
	var repaired := 0
	var skipped := 0
	var corrupt := 0
	for slot in range(1, SLOT_COUNT + 1):
		if not is_occupied(root, slot):
			skipped += 1
			continue
		if not save_is_readable(root, slot):
			skipped += 1
			continue
		# Refresh only the display-side pack identity from the save header; an
		# already-correct sidecar is not rewritten, so existing bytes survive.
		refresh_info_content_pack(root, slot)
		var thumb := thumb_path(root, slot)
		var had_corrupt := false
		if FileAccess.file_exists(thumb):
			if load_thumbnail(thumb) != null:
				skipped += 1
				continue
			had_corrupt = true
			corrupt += 1
			_keep_corrupt_copy(thumb)
		var info := read_info(root, slot)
		var save_hash := _sha256(slot_path(root, slot))
		if save_hash.is_empty():
			# The save disappeared between the probe and the hash.
			skipped += 1
			if had_corrupt:
				corrupt -= 1
			continue
		var image := generate_preview(
			slot,
			int(info.get("population", 0)),
			int(info.get("age_days", 0)),
			save_hash,
		)
		if _write_png_atomic(image, thumb):
			repaired += 1
	return {"repaired": repaired, "skipped": skipped, "corrupt": corrupt}


## Deterministic 128x72 RGBA skyline. `save_hash` is the SHA-256 hex digest of
## the save bytes; population and age only bias height and palette, so a
## metadata edit still yields a stable, distinct image for the same save.
static func generate_preview(
	slot: int,
	population: int,
	age_days: int,
	save_hash: String
) -> Image:
	var seed_bytes := _seed_bytes(slot, population, age_days, save_hash)
	var image := Image.create(PREVIEW_WIDTH, PREVIEW_HEIGHT, false, PREVIEW_FORMAT)
	var horizon := 40 + int(seed_bytes[0]) % 9
	# Data-encoding palette, not chrome: the skyline still varies with the save
	# hash, population, and age, but every tone is drawn from the design-system
	# palette so generated previews sit beside the picker's cards.
	var sky_top := Design.BG.lerp(
		Design.SURFACE, float(seed_bytes[1] % 64) / 63.0)
	var sky_bottom := Design.SURFACE_ALT.lerp(
		Design.BORDER_STRONG, float(seed_bytes[4] % 96) / 95.0)
	var ground_top := Design.SURFACE.lerp(
		Design.SURFACE_ALT, float(seed_bytes[7] % 48) / 47.0)
	var ground_bottom := Design.BG.lerp(
		Design.SURFACE_ALT, float(seed_bytes[10] % 32) / 31.0)
	for y in PREVIEW_HEIGHT:
		var color: Color
		if y < horizon:
			color = sky_top.lerp(sky_bottom, float(y) / float(maxi(horizon - 1, 1)))
		else:
			color = ground_top.lerp(
				ground_bottom,
				float(y - horizon) / float(maxi(PREVIEW_HEIGHT - horizon - 1, 1)),
			)
		for x in PREVIEW_WIDTH:
			image.set_pixel(x, y, color)

	# A handful of hash-derived blocks reads as a settlement silhouette and is
	# still stable: block i uses only fixed indices into the 32-byte digest.
	var population_boost := clampi(population / 250, 0, 14)
	var block_count := 14
	var block_width := PREVIEW_WIDTH / block_count
	for block in block_count:
		var h0 := int(seed_bytes[(block * 5 + 13) % 32])
		var h1 := int(seed_bytes[(block * 5 + 14) % 32])
		var h2 := int(seed_bytes[(block * 5 + 15) % 32])
		var width := block_width + h1 % 4
		var x0 := block * block_width - h2 % 3
		var height := 8 + int(h0 % 16) + population_boost + int(age_days % 7)
		height = mini(height, horizon - 2)
		var top := horizon - height
		var wall := Design.SURFACE_RAISED.lerp(
			Design.TEXT_FAINT, float(h0 % 40) / 79.0)
		var lit := Design.ACCENT.lerp(
			Design.ACCENT_HOVER, float(h2 % 52) / 103.0)
		for y in range(top, horizon):
			for x in range(maxi(x0, 0), mini(x0 + width, PREVIEW_WIDTH)):
				image.set_pixel(x, y, wall)
				if (x + y + block) % 7 == 0 and y > top + 1:
					image.set_pixel(x, y, lit)
	return image


## Resize and center-crop any image to the slot thumbnail size. Returning a new
## `Image` makes the writer independent of the caller's buffer and keeps PNG
## bytes identical for identical pixels.
static func fit_thumbnail(image: Image) -> Image:
	if image == null or image.is_empty():
		return null
	var work: Image = image.duplicate()
	if work.is_empty():
		return null
	work.convert(Image.FORMAT_RGBA8)
	var width: int = work.get_width()
	var height: int = work.get_height()
	if width <= 0 or height <= 0:
		return null
	var target_ratio := float(THUMB_WIDTH) / float(THUMB_HEIGHT)
	var ratio := float(width) / float(height)
	if ratio > target_ratio:
		var crop_width := maxi(1, int(round(float(height) * target_ratio)))
		work = work.get_region(Rect2i((width - crop_width) / 2, 0, crop_width, height))
	elif ratio < target_ratio:
		var crop_height := maxi(1, int(round(float(width) / target_ratio)))
		work = work.get_region(Rect2i(0, (height - crop_height) / 2, width, crop_height))
	if work.get_width() != THUMB_WIDTH or work.get_height() != THUMB_HEIGHT:
		work.resize(THUMB_WIDTH, THUMB_HEIGHT, Image.INTERPOLATE_BILINEAR)
	return work


## Grab the current viewport and normalize it to a slot thumbnail. Returns null
## in a headless run or when the texture readback is empty, so callers can keep
## the save successful and fall back to a placeholder.
static func capture_viewport(viewport: Viewport) -> Image:
	if viewport == null:
		return null
	if DisplayServer.get_name() == "headless":
		return null
	var texture := viewport.get_texture()
	if texture == null:
		return null
	return fit_thumbnail(texture.get_image())


## Write a real slot thumbnail atomically and record the camera pose that
## produced it in the info sidecar. A capture/write failure returns false and
## never touches the save; callers may ignore it.
static func write_thumbnail(
	root: String,
	slot: int,
	image: Image,
	pose: Dictionary = {},
) -> bool:
	var fitted := fit_thumbnail(image)
	if fitted == null:
		return false
	if not _write_png_atomic(fitted, thumb_path(root, slot)):
		return false
	if not pose.is_empty():
		record_thumbnail_pose(root, slot, pose)
	return true


## Same write path for a legacy `world.thumb.png` beside `world.json`.
static func write_thumbnail_at(path: String, image: Image) -> bool:
	var fitted := fit_thumbnail(image)
	if fitted == null:
		return false
	return _write_png_atomic(fitted, path)


## Remove every cached slot preview (including `.corrupt` quarantine copies)
## under `root/slots`, plus a legacy `world.thumb.png` beside `world.json`.
## Saves, names, info sidecars, and sort settings are untouched; the picker
## falls back to its placeholder. Returns the file count.
static func clear_thumbnails(root: String) -> int:
	var removed := 0
	for dir_path in [root, root.path_join(SLOT_DIR)]:
		if not DirAccess.dir_exists_absolute(dir_path):
			continue
		var dir := DirAccess.open(dir_path)
		if dir == null:
			continue
		for name in dir.get_files():
			if not name.ends_with(SLOT_THUMB_SUFFIX) and not name.ends_with(
				SLOT_THUMB_SUFFIX + CORRUPT_SUFFIX
			):
				continue
			if DirAccess.remove_absolute(dir_path.path_join(name)) == OK:
				removed += 1
	return removed


static func _seed_bytes(slot: int, population: int, age_days: int, save_hash: String) -> PackedByteArray:
	var ctx := HashingContext.new()
	var started := ctx.start(HashingContext.HASH_SHA256)
	if started != OK:
		return PackedByteArray()
	ctx.update(
		(
			"%s|%d|%d|%d|%s"
			% [PREVIEW_VERSION, slot, maxi(population, 0), maxi(age_days, 0), save_hash]
		).to_utf8_buffer()
	)
	return ctx.finish()


static func _sha256(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var ctx := HashingContext.new()
	if ctx.start(HashingContext.HASH_SHA256) != OK:
		file.close()
		return ""
	var remaining := file.get_length()
	while remaining > 0:
		var chunk := file.get_buffer(mini(remaining, 64 * 1024))
		if chunk.is_empty():
			break
		ctx.update(chunk)
		remaining -= chunk.size()
	file.close()
	return ctx.finish().hex_encode()


## Load a slot thumbnail only when the file starts with the PNG signature.
## This keeps the picker's corrupt-image path quiet: a text or truncated file
## is reported as unreadable without making the PNG loader log an error.
static func load_thumbnail(path: String) -> Image:
	if not FileAccess.file_exists(path):
		return null
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return null
	var magic := file.get_buffer(8)
	file.close()
	if magic.size() != 8:
		return null
	if magic != PackedByteArray([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]):
		return null
	var image := Image.new()
	if image.load(path) != OK or image.is_empty():
		return null
	return image


static func _keep_corrupt_copy(thumb: String) -> void:
	var bytes := FileAccess.get_file_as_bytes(thumb)
	var aside := thumb + CORRUPT_SUFFIX
	DirAccess.make_dir_recursive_absolute(aside.get_base_dir())
	var file := FileAccess.open(aside, FileAccess.WRITE)
	if file == null:
		return
	file.store_buffer(bytes)
	file.close()


static func _write_png_atomic(image: Image, path: String) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var temp := path + ".tmp"
	if image.save_png(temp) != OK:
		if FileAccess.file_exists(temp):
			DirAccess.remove_absolute(temp)
		return false
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	return DirAccess.rename_absolute(temp, path) == OK


static func _write_json_atomic(path: String, data: Dictionary) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var temp := path + ".tmp"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(data))
	file.close()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	return DirAccess.rename_absolute(temp, path) == OK


## Lowercase plus Latin fold, so `Müller` matches `muller` and `Straße`
## matches `strasse`. Stateless on purpose: the picker search is display-only
## and must never touch the save.
static func fold_text(text: String) -> String:
	var folded := text.to_lower()
	for pair in FOLD_PAIRS:
		folded = folded.replace(str(pair[0]), str(pair[1]))
	return folded


## Everything a picker row shows, folded into one searchable string: the
## player's name, the header city, the slot number, and the visible detail
## line (`entry["detail"]`, supplied by the caller because it is localized).
static func search_haystack(entry: Dictionary) -> String:
	var parts := PackedStringArray()
	for key in ["name", "city", "detail"]:
		var value := str(entry.get(key, "")).strip_edges()
		if not value.is_empty():
			parts.append(value)
	var slot := int(entry.get("slot", 0))
	if slot > 0:
		parts.append(str(slot))
		parts.append("#%d" % slot)
	return fold_text(" ".join(parts))


## Every whitespace-separated token must appear; an empty query matches all.
## Token order does not matter, so `riv 3` finds `Riverton` in slot 3.
static func matches_query(haystack: String, query: String) -> bool:
	var normalized := fold_text(query).strip_edges()
	for space in ["\t", "\n", "\r"]:
		normalized = normalized.replace(space, " ")
	var tokens := normalized.split(" ", false)
	if tokens.is_empty():
		return true
	for token in tokens:
		if not haystack.contains(token):
			return false
	return true
