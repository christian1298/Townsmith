extends RefCounted

## Local single-player content-pack selection and world-identity comparison.
##
## The selection is stored at `user://mods.cfg` as one comma-separated string:
##
## ```ini
## [packs]
## enabled="copper:age,example:copper_age"
## ```
##
## Rules:
##
## - A missing file, a missing `[packs] enabled` key, or an unreadable file
##   means "all discovered packs are enabled"; an unreadable file also records a
##   warning.
## - Ids are trimmed, deduplicated, and written in discovered (`order`) order so
##   the file is stable across toggles.
## - An id that is not in the discovered set is ignored with a warning line. It
##   never raises and is never written back.
## - An existing key with an empty value is an explicit empty selection.
##
## This module never loads, merges, or activates content. It only answers which
## discovered packs a single-player session should use, and whether a saved
## world's D-034 identity is compatible with that set. Multiplayer stays
## server-authoritative: nothing here reorders or selects packs for a session.

const CONFIG_PATH := "user://mods.cfg"
const SECTION := "packs"
const KEY := "enabled"

## Split, trim, and deduplicate a comma-separated id list. Order is the order of
## first appearance.
static func parse_ids(raw: String) -> Array:
	var ids: Array = []
	for part in raw.split(","):
		var id := part.strip_edges()
		if id.is_empty() or ids.has(id):
			continue
		ids.append(id)
	return ids


## Deduplicate an id array without changing the first-seen order.
static func _dedupe(values) -> Array:
	var ids: Array = []
	for value in values:
		var id := str(value).strip_edges()
		if id.is_empty() or ids.has(id):
			continue
		ids.append(id)
	return ids


## Every discovered id, deduplicated, in the discovered order.
static func all_ids(discovered: Array) -> Array:
	return _dedupe(discovered)


## Restrict an id list to the discovered set.
##
## Returns `{"enabled": [...], "unknown": [...]}`. `enabled` is always in the
## discovered order, so a toggled selection serializes deterministically.
static func sanitize(ids, discovered: Array) -> Dictionary:
	var known := {}
	for value in all_ids(discovered):
		known[value] = true
	var seen := {}
	var unknown: Array = []
	for value in _dedupe(ids):
		if known.has(value):
			seen[value] = true
		elif not unknown.has(value):
			unknown.append(value)
	var enabled: Array = []
	for value in all_ids(discovered):
		if seen.has(value):
			enabled.append(value)
	return {"enabled": enabled, "unknown": unknown}


## Read the persisted selection.
##
## Returns `{"enabled": [...], "unknown": [...], "configured": bool,
## "warnings": [...]}`. `configured` is false when no key was present, which the
## panel reports as "all packs enabled". Warnings are stable English lines for
## the load-error list.
static func load_selection(discovered: Array, path: String = CONFIG_PATH) -> Dictionary:
	var everything := all_ids(discovered)
	var result := {
		"enabled": everything.duplicate(),
		"unknown": [],
		"configured": false,
		"warnings": [],
	}
	if not FileAccess.file_exists(path):
		return result
	var config := ConfigFile.new()
	var status := config.load(path)
	if status != OK:
		result["warnings"].append(
			"could not read `%s` (error %d); all packs are enabled" % [path, status]
		)
		return result
	if not config.has_section_key(SECTION, KEY):
		return result
	var raw := str(config.get_value(SECTION, KEY, ""))
	var cleaned := sanitize(parse_ids(raw), everything)
	result["enabled"] = cleaned["enabled"]
	result["unknown"] = cleaned["unknown"]
	result["configured"] = true
	for id in cleaned["unknown"]:
		result["warnings"].append("unknown pack id `%s` is ignored" % id)
	return result


## Persist a selection. Only discovered ids are written; unknown ids are
## dropped. Writes in discovered order and keeps any unrelated cfg sections.
static func save_selection(
	enabled, discovered: Array, path: String = CONFIG_PATH
) -> Dictionary:
	var everything := all_ids(discovered)
	var cleaned := sanitize(enabled, everything)
	var ids: Array = cleaned["enabled"]
	var config := ConfigFile.new()
	if FileAccess.file_exists(path):
		config.load(path)
	config.set_value(SECTION, KEY, _join(ids))
	var status := config.save(path)
	return {
		"ok": status == OK,
		"ids": ids,
		"unknown": cleaned["unknown"],
		"error": status,
	}


static func _join(ids: Array) -> String:
	var parts := PackedStringArray()
	for id in ids:
		parts.append(str(id))
	return ",".join(parts)


## Compare a parsed world-save header with the active selection.
##
## `content` is the save's top-level `content` member (or `null`). Only pack ids
## are compared here: the local panel cannot compute a pack checksum without
## loading content, so the bridge still verifies both checksums on a real load.
## The rules follow D-034:
##
## - no `content`, outer v1: base-only world, compatible with any selection
##   (packs are additive and the load is a `legacy_unbound` warning);
## - `content` present, recorded pack enabled: compatible;
## - `content` present, recorded pack disabled: `content_pack_missing` with the
##   missing pack and the extra enabled packs;
## - malformed or contradictory header: `content_identity_*`.
##
## Returns `{"match", "code", "missing", "extra", "saved_pack_id", "message"}`.
static func compare_identity(
	content, enabled: Array, outer_version: int = 0
) -> Dictionary:
	var active := _dedupe(enabled)
	if content == null:
		if outer_version >= 2:
			return _mismatch("content_identity_required", [], active, "")
		return {
			"match": true,
			"code": "content_identity_absent",
			"missing": [],
			"extra": [],
			"saved_pack_id": "",
			"message": "base-only world; no pack identity is recorded",
		}
	if not (content is Dictionary):
		return _mismatch("content_identity_invalid", [], active, "")
	var identity: Dictionary = content
	var version = identity.get("format_version", null)
	if not (version is int or version is float):
		return _mismatch("content_identity_invalid", [], active, "")
	if int(version) != 1:
		return _mismatch("content_identity_unsupported", [], active, "")
	var pack_id := str(identity.get("pack_id", "")).strip_edges()
	if pack_id.is_empty():
		return _mismatch("content_identity_invalid", [], active, "")
	if outer_version < 2:
		return _mismatch("content_identity_unexpected", [pack_id], [], pack_id)
	if active.has(pack_id):
		return {
			"match": true,
			"code": "content_identity_match",
			"missing": [],
			"extra": [],
			"saved_pack_id": pack_id,
			"message": "recorded pack `%s` is enabled" % pack_id,
		}
	var extra: Array = []
	for id in active:
		if id != pack_id:
			extra.append(id)
	return _mismatch("content_pack_missing", [pack_id], extra, pack_id)


static func _mismatch(
	code: String, missing: Array, extra: Array, saved_pack_id: String
) -> Dictionary:
	var parts := PackedStringArray()
	if not missing.is_empty():
		parts.append("missing packs: " + _join(missing))
	if not extra.is_empty():
		parts.append("extra packs: " + _join(extra))
	var message := "; ".join(parts)
	if message.is_empty():
		message = "content identity does not match the active selection"
	return {
		"match": false,
		"code": code,
		"missing": missing,
		"extra": extra,
		"saved_pack_id": saved_pack_id,
		"message": message,
	}


## Read a world save and compare its header with `enabled`.
##
## The save is only parsed; nothing is loaded, migrated, or written. Returns
## `{"ok", "match", "code", "missing", "extra", "saved_pack_id", "message",
## "path", "outer_format_version"}`. A missing or unreadable file reports
## `ok=false` and `world_missing` / `corrupt_save`, which callers must also
## treat as a refusal.
static func inspect_world_save(path: String, enabled: Array) -> Dictionary:
	var result := {
		"ok": false,
		"match": false,
		"code": "world_missing",
		"missing": [],
		"extra": [],
		"saved_pack_id": "",
		"message": "world save not found: %s" % path,
		"path": path,
		"outer_format_version": 0,
	}
	if not FileAccess.file_exists(path):
		return result
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		result["code"] = "world_unreadable"
		result["message"] = "cannot open world save (error %d)" % FileAccess.get_open_error()
		return result
	var text := file.get_as_text()
	file.close()
	var parser := JSON.new()
	if parser.parse(text) != OK:
		result["code"] = "corrupt_save"
		result["message"] = "world save is not valid JSON"
		return result
	if not (parser.data is Dictionary):
		result["code"] = "corrupt_save"
		result["message"] = "world save is not a JSON object"
		return result
	var data: Dictionary = parser.data
	var outer := int(data.get("format_version", 0))
	result["ok"] = true
	result["outer_format_version"] = outer
	var compared := compare_identity(data.get("content", null), enabled, outer)
	result["match"] = compared["match"]
	result["code"] = compared["code"]
	result["missing"] = compared["missing"]
	result["extra"] = compared["extra"]
	result["saved_pack_id"] = compared["saved_pack_id"]
	result["message"] = compared["message"]
	return result
