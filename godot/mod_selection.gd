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


## Split one `requires` entry into its ID and optional exact version pin.
##
## Returns `{"ok": true, "id": "...", "version": "", "pinned": false}`, or
## `{"ok": false, "reason": "..."}` for an empty, malformed, or multi-`@`
## token. IDs use the same grammar as pack IDs.
static func parse_requirement(token: String) -> Dictionary:
	var trimmed := token.strip_edges()
	if trimmed.is_empty():
		return {"ok": false, "reason": "requirement must not be empty"}
	var id := trimmed
	var version := ""
	var at := trimmed.find("@")
	if at >= 0:
		id = trimmed.substr(0, at)
		version = trimmed.substr(at + 1)
		if version.is_empty():
			return {"ok": false, "reason": "version pin after '@' must not be empty"}
		if version.find("@") >= 0:
			return {"ok": false, "reason": "requirement must contain at most one '@'"}
	if not _is_valid_pack_id(id):
		return {"ok": false, "reason": "id must match ^[a-z0-9_]+(:[a-z0-9_]+)?$"}
	return {"ok": true, "id": id, "version": version, "pinned": not version.is_empty()}


static func _is_valid_pack_id(id: String) -> bool:
	var parts := id.split(":")
	if parts.size() < 1 or parts.size() > 2:
		return false
	for part in parts:
		if str(part).is_empty():
			return false
		for index in range(str(part).length()):
			var code := str(part).unicode_at(index)
			var valid := (
				(code >= 97 and code <= 122)
				or (code >= 48 and code <= 57)
				or code == 95
			)
			if not valid:
				return false
	return true


static func _namespace_of(id: String) -> String:
	var parts := id.split(":")
	return str(parts[0])


static func _closure_error(
	code: String,
	pack: String,
	dependency: String,
	required: String,
	found: String,
	message: String,
	cycle: Array = []
) -> Dictionary:
	var missing: Array = []
	if not dependency.is_empty():
		missing.append(dependency)
	return {
		"ok": false,
		"code": code,
		"enabled": [],
		"closure": [],
		"order": [],
		"added": [],
		"missing": missing,
		"pack": pack,
		"dependency": dependency,
		"required": required,
		"found": found,
		"cycle": cycle,
		"message": message,
	}


## Build the ID and `provides` provider map for a payload's packs.
##
## Returns `{"by_id": {...}, "providers": {...}, "error": {...}}`. A token
## provided by two different packs is `content.duplicate_id`.
static func _pack_lookup(packs: Array) -> Dictionary:
	var by_id := {}
	for value in packs:
		if not (value is Dictionary):
			continue
		var pack: Dictionary = value
		var id := str(pack.get("id", "")).strip_edges()
		if id.is_empty():
			continue
		by_id[id] = pack
	var providers := {}
	for id in by_id:
		providers[id] = id
		var raw = (by_id[id] as Dictionary).get("provides", [])
		if not (raw is Array):
			continue
		for value in raw:
			var token := str(value).strip_edges()
			if token.is_empty():
				continue
			if providers.has(token) and providers[token] != id:
				return {
					"by_id": by_id,
					"providers": providers,
					"error": _closure_error(
						"content.duplicate_id",
						str(id),
						token,
						"",
						"",
						"provided id `%s` is claimed by more than one pack" % token,
					),
				}
			providers[token] = id
	return {"by_id": by_id, "providers": providers, "error": {}}


## Resolve the transitive closure of a requested enabled selection.
##
## `packs` is the payload's pack array (each with `id`, `version`, optional
## `provides` and `requires`). Requirements are exact IDs with an optional
## `@version` pin; the `base` namespace is always present and is a no-op.
## Required packs are pulled in automatically, cycles and self-requirements are
## `content.dependency_cycle`, a missing provider is
## `content.dependency_missing`, and a mismatched pin is
## `content.dependency_version`; every error names the requiring pack and the
## dependency.
##
## Returns:
## `{"ok", "code", "enabled", "closure", "order", "added", "missing", "pack",
## "dependency", "required", "found", "cycle", "message"}`. `enabled`,
## `closure`, and `added` are in payload (discovered) order, so repeated calls
## and reversed input produce the same arrays.
static func resolve_closure(packs: Array, enabled: Array) -> Dictionary:
	var lookup := _pack_lookup(packs)
	var lookup_error: Dictionary = lookup["error"]
	if not lookup_error.is_empty():
		return lookup_error
	var by_id: Dictionary = lookup["by_id"]
	var providers: Dictionary = lookup["providers"]

	var requested_set := {}
	for value in enabled:
		var requested := str(value).strip_edges()
		if requested.is_empty() or not by_id.has(requested):
			continue
		requested_set[requested] = true
	var enabled_order: Array = []
	for value in packs:
		if not (value is Dictionary):
			continue
		var id := str((value as Dictionary).get("id", "")).strip_edges()
		if requested_set.has(id):
			enabled_order.append(id)

	# 1 = on the DFS stack, 2 = complete. Iterative so a hostile chain cannot
	# exhaust the GDScript call stack.
	var state := {}
	var closure_set := {}
	var stack: Array = []
	var failure := {}
	var push := func(id: String) -> void:
		state[id] = 1
		var requirements: Array = []
		var raw = (by_id[id] as Dictionary).get("requires", [])
		if raw is Array:
			for value in raw:
				requirements.append(str(value))
		stack.append({"id": id, "requires": requirements, "index": 0})

	for id in enabled_order:
		if state.has(id):
			continue
		push.call(id)
		while not stack.is_empty() and failure.is_empty():
			var frame: Dictionary = stack[stack.size() - 1]
			var requirements: Array = frame["requires"]
			var index: int = int(frame["index"])
			if index >= requirements.size():
				stack.pop_back()
				state[frame["id"]] = 2
				closure_set[frame["id"]] = true
				continue
			frame["index"] = index + 1
			var token: String = requirements[index]
			var parsed := parse_requirement(token)
			if not bool(parsed["ok"]):
				failure = _closure_error(
					"content.invalid_manifest",
					str(frame["id"]),
					"",
					"",
					"",
					"pack %s has invalid requirement %s" % [frame["id"], token],
				)
				break
			var dependency: String = parsed["id"]
			if _namespace_of(dependency) == "base":
				continue
			if not providers.has(dependency):
				failure = _closure_error(
					"content.dependency_missing",
					str(frame["id"]),
					dependency,
					"",
					"",
					"pack %s requires missing pack %s" % [frame["id"], dependency],
				)
				break
			var provider_id: String = str(providers[dependency])
			var provider: Dictionary = by_id[provider_id]
			var found := str(provider.get("version", "")).strip_edges()
			if bool(parsed["pinned"]) and found != str(parsed["version"]):
				failure = _closure_error(
					"content.dependency_version",
					str(frame["id"]),
					dependency,
					str(parsed["version"]),
					found,
					"pack %s requires %s %s but found %s"
					% [frame["id"], dependency, parsed["version"], found],
				)
				break
			var dependency_state := int(state.get(provider_id, 0))
			if dependency_state == 1:
				var start := -1
				for stack_index in range(stack.size()):
					if str(stack[stack_index]["id"]) == provider_id:
						start = stack_index
						break
				var cycle: Array = []
				if start >= 0:
					for cycle_index in range(start, stack.size()):
						cycle.append(str(stack[cycle_index]["id"]))
				cycle.append(provider_id)
				failure = _closure_error(
					"content.dependency_cycle",
					str(frame["id"]),
					provider_id,
					"",
					"",
					"dependency cycle: " + " -> ".join(cycle),
					cycle,
				)
				break
			if dependency_state == 0:
				push.call(provider_id)

	if not failure.is_empty():
		return failure

	# Dependency-first order with an ascending-ID tie-break, matching the core
	# loader. This keeps the closure independent of the payload array order.
	var dependencies := {}
	var dependents := {}
	for value in packs:
		if not (value is Dictionary):
			continue
		var id := str((value as Dictionary).get("id", "")).strip_edges()
		if not closure_set.has(id):
			continue
		var required: Array = []
		var raw = (value as Dictionary).get("requires", [])
		if raw is Array:
			for raw_value in raw:
				var parsed_requirement := parse_requirement(str(raw_value))
				if not bool(parsed_requirement["ok"]):
					continue
				var dependency: String = parsed_requirement["id"]
				if _namespace_of(dependency) == "base" or not providers.has(dependency):
					continue
				var provider_id: String = str(providers[dependency])
				if provider_id != id and closure_set.has(provider_id) and not required.has(provider_id):
					required.append(provider_id)
					if not dependents.has(provider_id):
						dependents[provider_id] = []
					if not (dependents[provider_id] as Array).has(id):
						(dependents[provider_id] as Array).append(id)
		dependencies[id] = required

	var in_degree := {}
	var ready: Array = []
	for id in closure_set:
		in_degree[id] = (dependencies.get(id, []) as Array).size()
		if int(in_degree[id]) == 0:
			ready.append(str(id))
	ready.sort()
	var closure_order: Array = []
	while not ready.is_empty():
		var id: String = str(ready.pop_front())
		closure_order.append(id)
		for dependent in dependents.get(id, []):
			var dependent_id := str(dependent)
			in_degree[dependent_id] = int(in_degree.get(dependent_id, 0)) - 1
			if int(in_degree[dependent_id]) == 0:
				ready.append(dependent_id)
		ready.sort()
	var added: Array = []
	for id in closure_order:
		if not requested_set.has(id):
			added.append(id)
	return {
		"ok": true,
		"code": "",
		"enabled": enabled_order,
		"closure": closure_order,
		"order": closure_order,
		"added": added,
		"missing": [],
		"pack": "",
		"dependency": "",
		"required": "",
		"found": "",
		"cycle": [],
		"message": "",
	}


## Packs in `enabled`'s closure that require `target` directly or transitively.
##
## Used by the panel to ask before disabling a required pack. Returns an empty
## array when `target` is not part of a resolvable closure.
static func required_by(packs: Array, enabled: Array, target: String) -> Array:
	var resolved := resolve_closure(packs, enabled)
	if not bool(resolved["ok"]):
		return []
	var closure: Array = resolved["closure"]
	if not closure.has(target):
		return []
	var dependents: Array = []
	for id in closure:
		if str(id) == target:
			continue
		var single := resolve_closure(packs, [id])
		if bool(single["ok"]) and (single["closure"] as Array).has(target):
			dependents.append(str(id))
	return dependents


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
##
## When `packs` is supplied, the resolved requirement closure is written instead
## of the raw toggles, so a required pack enabled on a dependent's behalf is
## recorded. A resolvable `packs` set that produces an error (missing or
## version-incompatible requirement, cycle) writes nothing and returns
## `ok=false` with the stable `code`/`message`.
static func save_selection(
	enabled, discovered: Array, path: String = CONFIG_PATH, packs: Array = []
) -> Dictionary:
	var everything := all_ids(discovered)
	var cleaned := sanitize(enabled, everything)
	var ids: Array = cleaned["enabled"]
	if not packs.is_empty():
		var resolved := resolve_closure(packs, ids)
		if not bool(resolved["ok"]):
			return {
				"ok": false,
				"ids": [],
				"unknown": cleaned["unknown"],
				"error": -1,
				"code": str(resolved["code"]),
				"message": str(resolved["message"]),
			}
		ids = (resolved["closure"] as Array).duplicate()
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
## - `content` present, recorded pack enabled and no other pack enabled:
##   compatible;
## - `content` present, recorded pack enabled plus another pack (for example a
##   newly required pack pulled into the closure): `content_pack_mismatch`,
##   because D-034 records one pack and the world's pack set changed;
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
		var extra: Array = []
		for id in active:
			if id != pack_id:
				extra.append(id)
		if not extra.is_empty():
			return _mismatch("content_pack_mismatch", [], extra, pack_id)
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


# --- Selection table Copy / Export TSV (docs/91 §8) --------------------------
#
# Read-only presentation of every discovered pack and the local single-player
# selection. Rows keep the payload `order`, never the filtered/visible rows or
# the selected index, so the table is independent of selection and scroll.
# Fields the payload does not model render `NOT_AVAILABLE` plus a localized
# Missing reason instead of a fabricated value. Nothing here reads a pack
# directory or writes `mods.cfg`; the caller owns the clipboard seam and the
# one explicit atomic export.

const NOT_AVAILABLE := "—"
const EXPORT_FILENAME := "mod_selection.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1048576


## Localized text with a stable English fallback when no i18n object is passed.
static func _t(i18n, key: String, fallback: String, values: Dictionary = {}) -> String:
	if i18n != null and i18n.has_method("t"):
		return str(i18n.t(key, values))
	if values.is_empty():
		return fallback
	return fallback.format(values)


static func _number_text(i18n, value: int) -> String:
	if i18n != null and i18n.has_method("format_int"):
		return str(i18n.format_int(value))
	return str(value)


## Escape one TSV cell so the column shape always survives: a backslash becomes
## `\\`, a tab `\t`, a carriage return `\r`, and a newline `\n`. Plain text
## stays byte-identical.
static func escape_tsv(value: String) -> String:
	return value.replace("\\", "\\\\").replace("\t", "\\t").replace(
		"\r", "\\r"
	).replace("\n", "\\n")


static func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines := PackedStringArray()
	var header := PackedStringArray()
	for column in columns:
		header.append(escape_tsv(str(column)))
	lines.append("\t".join(header))
	for raw in rows:
		var cells: Array = raw if raw is Array else []
		var parts := PackedStringArray()
		for index in columns.size():
			var cell := str(cells[index]) if index < cells.size() else ""
			parts.append(escape_tsv(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines)


## One `{mark} [Missing: {reason}]` cell with a localized reason.
static func missing_cell(i18n, reason_key: String, reason_fallback: String) -> String:
	return _t(
		i18n,
		"base.ui.mod_selection.export.missing_cell",
		"{mark} [Missing: {reason}]",
		{"mark": NOT_AVAILABLE, "reason": _t(i18n, reason_key, reason_fallback)}
	)


## Localized header row. Thirteen columns cover the modeled pack and selection
## fields; `Kind` is included even though the bridge payload does not model it,
## so its cells render an explicit Missing reason.
static func export_columns(i18n) -> Array:
	return [
		_t(i18n, "base.ui.mod_selection.export.column.id", "ID"),
		_t(i18n, "base.ui.mod_selection.export.column.name", "Name"),
		_t(i18n, "base.ui.mod_selection.export.column.version", "Version"),
		_t(i18n, "base.ui.mod_selection.export.column.kind", "Kind"),
		_t(i18n, "base.ui.mod_selection.export.column.enabled", "Enabled"),
		_t(i18n, "base.ui.mod_selection.export.column.selected", "Selected"),
		_t(i18n, "base.ui.mod_selection.export.column.state", "State"),
		_t(i18n, "base.ui.mod_selection.export.column.requires", "Requires"),
		_t(i18n, "base.ui.mod_selection.export.column.provides", "Provides"),
		_t(i18n, "base.ui.mod_selection.export.column.path", "Path"),
		_t(i18n, "base.ui.mod_selection.export.column.status", "Status"),
		_t(i18n, "base.ui.mod_selection.export.column.error", "Error"),
		_t(i18n, "base.ui.mod_selection.export.column.missing_from_packs", "Missing from packs"),
	]


static func _yes_no(i18n, value: bool) -> String:
	if value:
		return _t(i18n, "base.ui.mod_selection.export.yes", "Yes")
	return _t(i18n, "base.ui.mod_selection.export.no", "No")


static func _scalar_cell(
	i18n, pack: Dictionary, key: String, reason_key: String, reason: String
) -> String:
	if not pack.has(key) or pack[key] == null:
		return missing_cell(i18n, reason_key, reason)
	var raw = pack[key]
	if raw is String or raw is StringName:
		var text := str(raw).strip_edges()
		if text.is_empty():
			return missing_cell(i18n, reason_key, reason)
		return text
	if raw is bool:
		return _yes_no(i18n, raw)
	if raw is int or raw is float:
		return str(raw)
	return missing_cell(i18n, reason_key, reason)


static func _list_cell(
	i18n, pack: Dictionary, key: String, reason_key: String, reason: String
) -> String:
	if not pack.has(key) or pack[key] == null:
		return missing_cell(i18n, reason_key, reason)
	var raw = pack[key]
	if raw is Array or raw is PackedStringArray:
		var sorted: Array = []
		for item in raw:
			var text := str(item).strip_edges()
			if not text.is_empty() and not sorted.has(text):
				sorted.append(text)
		sorted.sort()
		if sorted.is_empty():
			return _t(i18n, "base.ui.mod_selection.export.none", "None")
		var parts := PackedStringArray()
		for item in sorted:
			parts.append(str(item))
		return ", ".join(parts)
	if raw is String or raw is StringName:
		var text := str(raw).strip_edges()
		if text.is_empty():
			return missing_cell(i18n, reason_key, reason)
		return text
	return missing_cell(i18n, reason_key, reason)


## One pack row in payload order. `enabled` is the saved selection set and
## `applied` is the enabled subset of the resolved order; neither depends on the
## selected index or the visible/filtered rows.
static func export_row(
	i18n, pack: Dictionary, enabled: bool, applied: bool, errors: Array
) -> Array:
	var pack_id := str(pack.get("id", "")).strip_edges()
	var missing_from_packs := bool(pack.get("_missing", false))
	var state := _t(i18n, "base.ui.mod_selection.export.state.disabled", "Disabled")
	if missing_from_packs:
		state = _t(i18n, "base.ui.mod_selection.export.state.missing", "Missing from packs")
	elif enabled:
		state = _t(i18n, "base.ui.mod_selection.export.state.enabled", "Enabled")
	var status := ""
	if missing_from_packs:
		status = _t(i18n, "base.ui.mod_selection.export.state.missing", "Missing from packs")
	else:
		var raw_status := str(pack.get("status", "ok")).strip_edges()
		if raw_status.is_empty():
			raw_status = "ok"
		var message := str(pack.get("message", "")).strip_edges()
		if raw_status == "ok":
			status = "ok"
		elif message.is_empty():
			status = raw_status
		else:
			status = "%s · %s" % [raw_status, message]
	var related := PackedStringArray()
	for error in errors:
		if not pack_id.is_empty() and str(error).contains(pack_id):
			related.append(str(error))
	var error_text := _t(i18n, "base.ui.mod_selection.export.none", "None")
	if not related.is_empty():
		error_text = " | ".join(related)
	return [
		_scalar_cell(
			i18n, pack, "id", "base.ui.mod_selection.export.reason.id",
			"Pack id unavailable."
		),
		_scalar_cell(
			i18n, pack, "name", "base.ui.mod_selection.export.reason.name",
			"Pack name unavailable."
		),
		_scalar_cell(
			i18n, pack, "version", "base.ui.mod_selection.export.reason.version",
			"Pack version unavailable."
		),
		_scalar_cell(
			i18n, pack, "kind", "base.ui.mod_selection.export.reason.kind",
			"Pack kind unavailable."
		),
		_yes_no(i18n, enabled),
		_yes_no(i18n, applied),
		state,
		_list_cell(
			i18n, pack, "requires", "base.ui.mod_selection.export.reason.requires",
			"Requirements unavailable."
		),
		_list_cell(
			i18n, pack, "provides", "base.ui.mod_selection.export.reason.provides",
			"Provided ids unavailable."
		),
		_scalar_cell(
			i18n, pack, "path", "base.ui.mod_selection.export.reason.path",
			"Pack path unavailable."
		),
		status,
		error_text,
		_yes_no(i18n, missing_from_packs),
	]


## Every pack in payload order. Non-dictionary entries are skipped rather than
## invented as rows.
static func export_rows(
	i18n, packs: Array, enabled_ids: Array, applied_ids: Array, errors: Array
) -> Array:
	var rows: Array = []
	for value in packs:
		if not (value is Dictionary):
			continue
		var pack: Dictionary = value
		var id := str(pack.get("id", "")).strip_edges()
		rows.append(export_row(i18n, pack, enabled_ids.has(id), applied_ids.has(id), errors))
	return rows


static func export_summary(
	i18n, pack_count: int, enabled_count: int, applied_count: int, error_count: int
) -> String:
	return _t(
		i18n,
		"base.ui.mod_selection.export.summary",
		"Mod selection — {packs} packs · {enabled} enabled · {applied} applied · {errors} errors",
		{
			"packs": _number_text(i18n, pack_count),
			"enabled": _number_text(i18n, enabled_count),
			"applied": _number_text(i18n, applied_count),
			"errors": _number_text(i18n, error_count),
		}
	)


## Localized summary plus the localized header and one row per pack. Ends with
## exactly one LF; empty when there is nothing to export.
static func build_export_text(
	i18n, packs: Array, enabled_ids: Array, applied_ids: Array, errors: Array
) -> String:
	var rows := export_rows(i18n, packs, enabled_ids, applied_ids, errors)
	if rows.is_empty():
		return ""
	var lines := PackedStringArray()
	lines.append(
		"# "
		+ export_summary(
			i18n, rows.size(), enabled_ids.size(), applied_ids.size(), errors.size()
		)
	)
	lines.append(format_tsv(export_columns(i18n), rows))
	return "\n".join(lines) + "\n"


## Row and UTF-8 byte caps for one export. An empty table is never within bounds.
static func within_bounds(
	text: String,
	row_count: int,
	max_rows: int = MAX_EXPORT_ROWS,
	max_bytes: int = MAX_EXPORT_BYTES
) -> bool:
	if text.is_empty() or row_count <= 0:
		return false
	if row_count > max_rows:
		return false
	return text.to_utf8_buffer().size() <= max_bytes
