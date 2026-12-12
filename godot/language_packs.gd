extends RefCounted

## Data-only loader for community language packs (docs/16 §11, D-022).
##
## A pack is one JSON file in `user://languages/`:
##
##     {
##       "code": "fr",
##       "name": "Français",
##       "version": 1,
##       "direction": "ltr",
##       "font": "res://fonts/PackSans-Regular.ttf",
##       "fallbacks": ["res://fonts/PackSans-Symbols.ttf"],
##       "keys": {
##         "base.ui.menu.title": "Villeforge"
##       }
##     }
##
## This file is pure: it never touches the scene tree, the locale table, the
## settings file, or the filesystem outside the pack directory. `WorldI18n`
## owns the resolved tables and the active locale; this module only turns
## files into validated data. Font entries are checked with `ResourceLoader`
## (existence and FontFile type) but never applied here.
##
## Fonts (docs/16 §11): a pack may declare a single `font` string, a
## `fonts` object with `body` / `display` roles, and an optional `fallbacks`
## list. Every path must start with `res://`, exist, and load as a `FontFile`.
## An invalid entry is dropped with a warning, the rest of the declaration is
## kept when possible, and the pack is reported with `font_valid: false` plus
## `font_errors: ["<field>:<reason>"]`; the pack's strings still load. A pack
## without a font keeps `font_valid: true` and an empty declaration.
##
## Rules:
## - `code` matches `^[a-z]{2,3}(_[A-Z]{2})?$` and is not `en` or `de`;
## - `name` is optional (defaults to the code), a string of 1..64 visible chars;
## - `version` is optional; a non-number is ignored and becomes 1;
## - `direction` is optional (`ltr` / `rtl`); an unknown value is rejected;
## - `keys` is a non-empty object of string key to non-empty string value;
## - unknown top-level fields are ignored, so later pack revisions stay
##   loadable by an older client;
## - at most `MAX_PACKS` packs are accepted per directory;
## - a file above `MAX_FILE_BYTES` is not read at all;
## - control characters (except tab and newline) are rejected;
## - packs are sorted by code; skipped files by file name.
##
## Reason codes: `invalid_json`, `invalid_code`, `invalid_keys`,
## `invalid_value`, `duplicate_code`, `too_many_packs`, `unreadable`.
##
## The loader is deliberately deterministic: directory order, UTF-8 bytes, and
## the duplicate winner (first file name wins) never depend on the filesystem.

const DEFAULT_DIR := "user://languages"
const MAX_PACKS := 16
const MAX_KEYS := 5000
const MAX_FILE_BYTES := 524288
const MAX_VALUE_LENGTH := 200
const MAX_KEY_LENGTH := 120
const MAX_NAME_LENGTH := 64
const DEFAULT_VERSION := 1
const RESERVED_CODES := ["en", "de"]
## Closed list of right-to-left primary language subtags. Regions inherit the
## script (`ar_SA`, `he_IL`, `fa_IR`, `ur_PK`, ...). A pack `direction` field
## always wins over this table; unknown locales resolve to `ltr`.
const RTL_LANGUAGES := ["ar", "he", "fa", "ur"]
const DIRECTIONS := ["ltr", "rtl"]
const DEFAULT_DIRECTION := "ltr"
const FONT_ROLES := ["body", "display"]
const MAX_FONT_PATH_LENGTH := 256
const MAX_FALLBACKS := 4

## Test-only override used by `--language-pack-smoke`. Empty means
## `DEFAULT_DIR`. `WorldI18n.set_language_pack_dir` uses its own instance
## copy, so a smoke never leaks into another scene.
static var _dir_override := ""


static func set_dir_override(dir: String) -> void:
	_dir_override = dir.strip_edges()


static func pack_dir() -> String:
	return _dir_override if not _dir_override.is_empty() else DEFAULT_DIR


## Read every `*.json` in `dir` (default: `pack_dir()`). Returns
## `{packs: [{code, name, direction, font, fallbacks, font_valid,
## font_errors, keys}], skipped: [{file, reason}]}`; both arrays are sorted. A
## missing directory is an empty result, not an error: a fresh installation
## simply has no packs.
static func load_all(dir: String = "") -> Dictionary:
	var trimmed := dir.strip_edges()
	var root := trimmed if not trimmed.is_empty() else pack_dir()
	var packs: Array = []
	var skipped: Array = []
	for file_name in _json_files(root):
		if packs.size() >= MAX_PACKS:
			skipped.append({"file": file_name, "reason": "too_many_packs"})
			continue
		var outcome := _read_pack(root.path_join(file_name))
		if outcome.has("reason"):
			skipped.append({"file": file_name, "reason": str(outcome["reason"])})
			continue
		var pack: Dictionary = outcome["pack"]
		if _has_code(packs, str(pack["code"])):
			skipped.append({"file": file_name, "reason": "duplicate_code"})
			continue
		packs.append(pack)
	packs.sort_custom(func(a, b): return str(a["code"]) < str(b["code"]))
	skipped.sort_custom(func(a, b): return str(a["file"]) < str(b["file"]))
	return {"packs": packs, "skipped": skipped}


## Whether `code` is a well-formed pack code: two or three lowercase letters,
## optionally followed by `_` and two uppercase region letters.
static func valid_code(code: String) -> bool:
	var parts := code.split("_")
	if parts.size() < 1 or parts.size() > 2:
		return false
	var primary := parts[0]
	if primary.length() < 2 or primary.length() > 3:
		return false
	for index in primary.length():
		if primary[index] < "a" or primary[index] > "z":
			return false
	if parts.size() == 2:
		var region := parts[1]
		if region.length() != 2:
			return false
		for index in region.length():
			if region[index] < "A" or region[index] > "Z":
				return false
	return true


## Resolve the text/layout direction for a locale code.
##
## `packs` is the loaded pack array from `load_all()` (or `WorldI18n`'s
## discovered packs). An explicit pack `direction` field wins, so a pack can
## ship an RTL locale with `ltr` content or override a table default. Without a
## match, the closed `RTL_LANGUAGES` table decides, and unknown codes are ltr.
static func direction(locale: String, packs: Array = []) -> String:
	var code := _normalize_locale(locale)
	var language := code.get_slice("_", 0)
	for pack in packs:
		if typeof(pack) != TYPE_DICTIONARY:
			continue
		var entry: Dictionary = pack
		var pack_code := _normalize_locale(str(entry.get("code", "")))
		if pack_code != code and pack_code != language:
			continue
		var pack_direction := str(entry.get("direction", "")).strip_edges().to_lower()
		if DIRECTIONS.has(pack_direction):
			return pack_direction
	if RTL_LANGUAGES.has(language):
		return "rtl"
	return DEFAULT_DIRECTION


static func _normalize_locale(locale: String) -> String:
	return locale.strip_edges().to_lower().replace("-", "_")


static func _json_files(root: String) -> PackedStringArray:
	var dir := DirAccess.open(root)
	if dir == null:
		return PackedStringArray()
	var files := PackedStringArray()
	for file_name in dir.get_files():
		if str(file_name).to_lower().ends_with(".json"):
			files.append(str(file_name))
	files.sort()
	return files


static func _read_pack(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"reason": "unreadable"}
	# Refuse before reading: a pack is a small table, not a data blob.
	if file.get_length() > MAX_FILE_BYTES:
		file.close()
		return {"reason": "unreadable"}
	var text := file.get_as_text()
	file.close()
	var parsed = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {"reason": "invalid_json"}
	var data: Dictionary = parsed

	var raw_code = data.get("code", null)
	if typeof(raw_code) != TYPE_STRING:
		return {"reason": "invalid_code"}
	var code := str(raw_code)
	if not valid_code(code) or RESERVED_CODES.has(code):
		return {"reason": "invalid_code"}

	var name := code
	if data.has("name"):
		var raw_name = data["name"]
		if typeof(raw_name) != TYPE_STRING:
			return {"reason": "invalid_value"}
		name = str(raw_name).strip_edges()
		if name.is_empty() or name.length() > MAX_NAME_LENGTH or _has_control(name):
			return {"reason": "invalid_value"}

	var version := DEFAULT_VERSION
	var raw_version = data.get("version", DEFAULT_VERSION)
	if typeof(raw_version) == TYPE_INT or typeof(raw_version) == TYPE_FLOAT:
		version = int(raw_version)

	# Optional per-pack direction. Omitted means "use the locale table"; an
	# explicit value is validated so a typo cannot silently mirror the wrong UI.
	var direction := ""
	if data.has("direction"):
		var raw_direction = data["direction"]
		if typeof(raw_direction) != TYPE_STRING:
			return {"reason": "invalid_value"}
		direction = str(raw_direction).strip_edges().to_lower()
		if not direction.is_empty() and not DIRECTIONS.has(direction):
			return {"reason": "invalid_value"}

	# Optional per-pack fonts. A bad font never rejects the pack: its strings
	# still load, the unusable entries are dropped, and `font_valid` reports the
	# problem so diagnostics and the smoke can see it.
	var font_spec := _read_fonts(data, code)

	var raw_keys = data.get("keys", null)
	if typeof(raw_keys) != TYPE_DICTIONARY:
		return {"reason": "invalid_keys"}
	var source: Dictionary = raw_keys
	if source.is_empty() or source.size() > MAX_KEYS:
		return {"reason": "invalid_keys"}
	var keys := {}
	for raw_key in source.keys():
		if typeof(raw_key) != TYPE_STRING:
			return {"reason": "invalid_keys"}
		var key := str(raw_key)
		if key.is_empty() or key.length() > MAX_KEY_LENGTH or _has_control(key):
			return {"reason": "invalid_keys"}
		var raw_value = source[raw_key]
		if typeof(raw_value) != TYPE_STRING:
			return {"reason": "invalid_value"}
		var value := str(raw_value)
		if value.is_empty() or value.length() > MAX_VALUE_LENGTH or _has_control(value):
			return {"reason": "invalid_value"}
		keys[key] = value
	return {
		"pack": {
			"code": code,
			"name": name,
			"version": version,
			"direction": direction,
			"font": font_spec["font"],
			"fallbacks": font_spec["fallbacks"],
			"font_valid": font_spec["font_valid"],
			"font_errors": font_spec["font_errors"],
			"keys": keys,
		}
	}


## Validate the optional `font` / `fonts` / `fallbacks` fields. Returns
## `{font: {body, display}, fallbacks, font_valid, font_errors}`. Invalid
## entries are dropped and recorded; the caller decides how loudly to warn.
static func _read_fonts(data: Dictionary, code: String) -> Dictionary:
	var fonts := {"body": "", "display": ""}
	var fallbacks: Array = []
	var errors: PackedStringArray = PackedStringArray()

	if data.has("font"):
		var single := _validate_font_path(data["font"], "font")
		if single.has("error"):
			errors.append(str(single["error"]))
		else:
			fonts["body"] = str(single["path"])
			fonts["display"] = str(single["path"])

	if data.has("fonts"):
		var raw_fonts = data["fonts"]
		if typeof(raw_fonts) != TYPE_DICTIONARY:
			errors.append("fonts:invalid_type")
		else:
			var role_map: Dictionary = raw_fonts
			for raw_role in role_map.keys():
				var role := str(raw_role).strip_edges().to_lower()
				if not FONT_ROLES.has(role):
					errors.append("fonts.%s:unknown_role" % str(raw_role))
					continue
				var role_result := _validate_font_path(role_map[raw_role], "fonts." + role)
				if role_result.has("error"):
					errors.append(str(role_result["error"]))
				else:
					fonts[role] = str(role_result["path"])
			if fonts["display"].is_empty() and not fonts["body"].is_empty():
				fonts["display"] = fonts["body"]

	if data.has("fallbacks"):
		var raw_fallbacks = data["fallbacks"]
		if typeof(raw_fallbacks) != TYPE_ARRAY:
			errors.append("fallbacks:invalid_type")
		else:
			var items: Array = raw_fallbacks
			if items.size() > MAX_FALLBACKS:
				errors.append("fallbacks:too_many")
			for index in mini(items.size(), MAX_FALLBACKS):
				var fallback := _validate_font_path(
					items[index], "fallbacks[%d]" % index
				)
				if fallback.has("error"):
					errors.append(str(fallback["error"]))
				elif not fallbacks.has(str(fallback["path"])):
					fallbacks.append(str(fallback["path"]))

	if not errors.is_empty():
		for error in errors:
			push_warning(
				"language pack '%s': %s; the entry is ignored and the default font is used"
				% [code, error]
			)
	return {
		"font": fonts,
		"fallbacks": fallbacks,
		"font_valid": errors.is_empty(),
		"font_errors": errors,
	}


## One `res://` font path must exist and load as a FontFile. Returns
## `{path}` or `{error}`; never loads anything else and never crashes.
static func _validate_font_path(raw, field: String) -> Dictionary:
	if typeof(raw) != TYPE_STRING:
		return {"error": "%s:invalid_type" % field}
	var path := str(raw).strip_edges()
	if path.is_empty():
		return {"error": "%s:empty" % field}
	if path.length() > MAX_FONT_PATH_LENGTH:
		return {"error": "%s:too_long" % field}
	if not path.begins_with("res://") or path.contains(".."):
		return {"error": "%s:not_res" % field}
	if not ResourceLoader.exists(path):
		return {"error": "%s:missing" % field}
	var resource = load(path)
	if not (resource is FontFile):
		return {"error": "%s:not_font" % field}
	return {"path": path}


static func _has_code(packs: Array, code: String) -> bool:
	for pack in packs:
		if str(pack["code"]) == code:
			return true
	return false


## C0 controls and DEL are rejected; tab and newline stay, so a pack value can
## still wrap a hint across two lines.
static func _has_control(text: String) -> bool:
	for index in text.length():
		var code := text.unicode_at(index)
		if code < 32 or code == 127:
			if code != 9 and code != 10:
				return true
	return false
