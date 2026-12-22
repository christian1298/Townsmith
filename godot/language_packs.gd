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
##       "number_format": {"group": ",", "decimal": ".", "group_size": 3},
##       "formats": {
##         "date": "{day}/{month}/{year}",
##         "time": "{hour}h{minute}",
##         "datetime": "{day}.{month}.{year} {hour}:{minute}"
##       },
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
## Number formats (docs/16 §11f): a pack may declare `number_format` with
## `group`, `decimal`, and `group_size` (1..4; omitted fields keep `,`, `.`,
## `3`). Separators are one printable, non-digit, non-sign character or one of
## the documented tokens (`none`/`space`/`nbsp`/`narrow_nbsp`/`apostrophe`/
## `comma`/`dot`); `decimal` cannot be `none`, and the two resolved separators
## must differ. Any invalid field rejects the whole `number_format` object
## with a warning and leaves the pack's strings loaded: the pack reports
## `number_format_valid: false`, `number_format_errors: ["<field>:<reason>"]`,
## and an empty `number_format`, so formatting falls back to the locale
## default with no partial application. A pack without `number_format` keeps
## `number_format_valid: true`.
##
## Date/clock formats (docs/16 §11g): a pack may declare a `formats` object
## with `date`, `time`, and/or `datetime` pattern strings. Tokens are named
## (`{year}`, `{month}`, `{day}` for dates; `{hour}`, `{minute}`, `{second}`
## for times; both sets for `datetime`) and are substituted with zero-padded
## ASCII digits. A pattern is 1..`MAX_FORMAT_LENGTH` characters with at least
## one allowed token, no control characters, and no malformed, unclosed, or
## unknown `{...}` tokens.
## Omitted fields keep the locale default (`datetime` composes the resolved
## date and time patterns when omitted). Any invalid pattern rejects the whole
## `formats` object with a warning and leaves the pack's strings loaded: the
## pack reports `formats_valid: false`, `formats_errors:
## ["formats.<field>:<reason>"]`, and an empty `formats`, so formatting falls
## back to the locale default with no partial application. A pack without
## `formats` keeps `formats_valid: true`.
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
const NUMBER_FORMAT_FIELDS := ["group", "decimal", "group_size"]
const MIN_GROUP_SIZE := 1
const MAX_GROUP_SIZE := 4
const DEFAULT_GROUP := ","
const DEFAULT_DECIMAL := "."
const DEFAULT_GROUP_SIZE := 3
## Built-in defaults; a pack `number_format` overrides them for its locale.
const DEFAULT_NUMBER_FORMATS := {
	"en": {"group": ",", "decimal": ".", "group_size": 3},
	"de": {"group": ".", "decimal": ",", "group_size": 3},
}
## Closed separator token vocabulary. `none` is only valid for `group`.
const NUMBER_SEPARATOR_TOKENS := {
	"none": "",
	"space": " ",
	"nbsp": "\u00a0",
	"narrow_nbsp": "\u202f",
	"apostrophe": "'",
	"comma": ",",
	"dot": ".",
}
const FORMAT_FIELDS := ["date", "time", "datetime"]
const MAX_FORMAT_LENGTH := 80
const DATE_FORMAT_TOKENS := ["year", "month", "day"]
const TIME_FORMAT_TOKENS := ["hour", "minute", "second"]
const DATETIME_FORMAT_TOKENS := ["year", "month", "day", "hour", "minute", "second"]
const DEFAULT_DATE_FORMAT := "{year}-{month}-{day}"
const DEFAULT_TIME_FORMAT := "{hour}:{minute}"
const DEFAULT_DATETIME_FORMAT := "{year}-{month}-{day} {hour}:{minute}"
## Built-in defaults; a pack `formats` object overrides them for its locale.
## Both launch locales keep the pre-pack ISO date and 24-hour clock output.
const DEFAULT_FORMATS := {
	"en": {
		"date": "{year}-{month}-{day}",
		"time": "{hour}:{minute}",
		"datetime": "{year}-{month}-{day} {hour}:{minute}",
	},
	"de": {
		"date": "{year}-{month}-{day}",
		"time": "{hour}:{minute}",
		"datetime": "{year}-{month}-{day} {hour}:{minute}",
	},
}

## Copy / Export TSV (docs/16 §11h). Read-only presentation over every
## modeled pack row; `NOT_AVAILABLE` marks an absent field and the cell also
## carries a localized Missing reason.
const NOT_AVAILABLE := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "language_packs.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1048576
## Bounded a11y names/descriptions, including after pseudo expansion.
const A11Y_MAX := 120
const BUILTIN_CODES := ["en", "de"]
const BUILTIN_SOURCE_PATH := "res://world_i18n.gd"
const SKIP_REASON_FALLBACK := {
	"invalid_json": "Invalid JSON",
	"invalid_code": "Invalid locale code",
	"invalid_keys": "Invalid keys",
	"invalid_value": "Invalid value",
	"duplicate_code": "Duplicate locale code",
	"too_many_packs": "Too many packs",
	"unreadable": "Unreadable file",
}

## Test-only override used by `--language-pack-smoke`. Empty means
## `DEFAULT_DIR`. `WorldI18n.set_language_pack_dir` uses its own instance
## copy, so a smoke never leaks into another scene.
static var _dir_override := ""

static var _export_dir := ""
static var _export_max_rows := MAX_EXPORT_ROWS
static var _export_max_bytes := MAX_EXPORT_BYTES
static var _last_copied_text := ""
static var _last_exported_text := ""
static var _last_export_path := ""
static var _last_copy_result: Dictionary = {}
static var _last_export_result: Dictionary = {}


static func set_dir_override(dir: String) -> void:
	_dir_override = dir.strip_edges()


static func pack_dir() -> String:
	return _dir_override if not _dir_override.is_empty() else DEFAULT_DIR


## Read every `*.json` in `dir` (default: `pack_dir()`). Returns
## `{packs: [{code, name, version, direction, file, font, fallbacks,
## font_valid, font_errors, number_format, number_format_valid,
## number_format_errors, formats, formats_valid, formats_errors, keys}],
## skipped: [{file, reason}]}`; both arrays are sorted. A missing
## directory is an empty result, not an error: a fresh installation simply
## has no packs.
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
		# Keep the winning file name with the pack so diagnostics and the
		# read-only TSV export can name its source path without a rescan.
		pack["file"] = file_name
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


## Resolve the number format for a locale code.
##
## `packs` is the loaded pack array from `load_all()` (or `WorldI18n`'s
## discovered packs). A matching pack (exact code first, then language) with
## a valid `number_format` wins; an invalid declaration is ignored as a whole
## and the locale default applies. Built-in `de` keeps `.`/`,`, everything
## else keeps `,`/`.`, so EN/DE output is unchanged.
static func number_format(locale: String, packs: Array = []) -> Dictionary:
	var code := _normalize_locale(locale)
	var language := code.get_slice("_", 0)
	var exact: Dictionary = {}
	var language_match: Dictionary = {}
	for pack in packs:
		if typeof(pack) != TYPE_DICTIONARY:
			continue
		var entry: Dictionary = pack
		var pack_code := _normalize_locale(str(entry.get("code", "")))
		if pack_code == code and exact.is_empty():
			exact = entry
		elif pack_code == language and language_match.is_empty():
			language_match = entry
	var chosen: Dictionary = exact if not exact.is_empty() else language_match
	if not chosen.is_empty() and bool(chosen.get("number_format_valid", true)):
		var raw_spec = chosen.get("number_format", {})
		if typeof(raw_spec) == TYPE_DICTIONARY and not (raw_spec as Dictionary).is_empty():
			var spec: Dictionary = raw_spec
			return {
				"group": str(spec.get("group", DEFAULT_GROUP)),
				"decimal": str(spec.get("decimal", DEFAULT_DECIMAL)),
				"group_size": clampi(
					int(spec.get("group_size", DEFAULT_GROUP_SIZE)),
					MIN_GROUP_SIZE,
					MAX_GROUP_SIZE,
				),
			}
	var fallback_key := "de" if language == "de" else "en"
	return (DEFAULT_NUMBER_FORMATS[fallback_key] as Dictionary).duplicate()


## Resolve the date/clock format patterns for a locale code.
##
## `packs` is the loaded pack array from `load_all()` (or `WorldI18n`'s
## discovered packs). A matching pack (exact code first, then language) with a
## valid `formats` object wins; an invalid declaration is ignored as a whole
## and the locale default applies. Built-in EN/DE keep the existing ISO date
## and 24-hour clock output.
static func formats(locale: String, packs: Array = []) -> Dictionary:
	var code := _normalize_locale(locale)
	var language := code.get_slice("_", 0)
	var exact: Dictionary = {}
	var language_match: Dictionary = {}
	for pack in packs:
		if typeof(pack) != TYPE_DICTIONARY:
			continue
		var entry: Dictionary = pack
		var pack_code := _normalize_locale(str(entry.get("code", "")))
		if pack_code == code and exact.is_empty():
			exact = entry
		elif pack_code == language and language_match.is_empty():
			language_match = entry
	var chosen: Dictionary = exact if not exact.is_empty() else language_match
	if not chosen.is_empty() and bool(chosen.get("formats_valid", true)):
		var raw_spec = chosen.get("formats", {})
		if typeof(raw_spec) == TYPE_DICTIONARY and not (raw_spec as Dictionary).is_empty():
			var spec: Dictionary = raw_spec
			return {
				"date": str(spec.get("date", DEFAULT_DATE_FORMAT)),
				"time": str(spec.get("time", DEFAULT_TIME_FORMAT)),
				"datetime": str(spec.get("datetime", DEFAULT_DATETIME_FORMAT)),
			}
	var fallback_key := "de" if language == "de" else "en"
	return (DEFAULT_FORMATS[fallback_key] as Dictionary).duplicate()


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
	var number_spec := _read_number_format(data, code)
	var formats_spec := _read_formats(data, code)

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
			"number_format": number_spec["number_format"],
			"number_format_valid": number_spec["number_format_valid"],
			"number_format_errors": number_spec["number_format_errors"],
			"formats": formats_spec["formats"],
			"formats_valid": formats_spec["formats_valid"],
			"formats_errors": formats_spec["formats_errors"],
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


## Validate the optional `number_format` object. Returns `{number_format,
## number_format_valid, number_format_errors}`. A malformed declaration is
## ignored wholesale (empty dictionary) so no partial format is applied.
static func _read_number_format(data: Dictionary, code: String) -> Dictionary:
	var format := {}
	var errors := PackedStringArray()
	if not data.has("number_format"):
		return {
			"number_format": format,
			"number_format_valid": true,
			"number_format_errors": errors,
		}
	var raw_format = data["number_format"]
	if typeof(raw_format) != TYPE_DICTIONARY:
		errors.append("number_format:invalid_type")
	else:
		var source: Dictionary = raw_format
		var keys := source.keys()
		keys.sort()
		for raw_key in keys:
			var key := str(raw_key)
			if not NUMBER_FORMAT_FIELDS.has(key):
				errors.append("number_format.%s:unknown_field" % key)
		var group := DEFAULT_GROUP
		var decimal := DEFAULT_DECIMAL
		var group_size := DEFAULT_GROUP_SIZE
		if source.has("group"):
			var result := _validate_separator(source["group"], "number_format.group", true)
			if result.has("error"):
				errors.append(str(result["error"]))
			else:
				group = str(result["value"])
		if source.has("decimal"):
			var result := _validate_separator(source["decimal"], "number_format.decimal", false)
			if result.has("error"):
				errors.append(str(result["error"]))
			else:
				decimal = str(result["value"])
		if source.has("group_size"):
			var result := _validate_group_size(source["group_size"], "number_format.group_size")
			if result.has("error"):
				errors.append(str(result["error"]))
			else:
				group_size = int(result["value"])
		if errors.is_empty() and group == decimal:
			errors.append("number_format.group:same_as_decimal")
		if errors.is_empty():
			format = {"group": group, "decimal": decimal, "group_size": group_size}
	if not errors.is_empty():
		for error in errors:
			push_warning(
				"language pack '%s': %s; number formatting falls back to the locale default"
				% [code, error]
			)
	return {
		"number_format": format,
		"number_format_valid": errors.is_empty(),
		"number_format_errors": errors,
	}


## Validate the optional `formats` object. Returns `{formats, formats_valid,
## formats_errors}`. Omitted fields keep defaults; a malformed declaration is
## ignored wholesale (empty dictionary) so no partial format is applied.
static func _read_formats(data: Dictionary, code: String) -> Dictionary:
	var format := {}
	var errors := PackedStringArray()
	if not data.has("formats"):
		return {
			"formats": format,
			"formats_valid": true,
			"formats_errors": errors,
		}
	var raw_formats = data["formats"]
	if typeof(raw_formats) != TYPE_DICTIONARY:
		errors.append("formats:invalid_type")
	else:
		var source: Dictionary = raw_formats
		var keys := source.keys()
		keys.sort()
		for raw_key in keys:
			var key := str(raw_key)
			if not FORMAT_FIELDS.has(key):
				errors.append("formats.%s:unknown_field" % key)
		var date_pattern := DEFAULT_DATE_FORMAT
		var time_pattern := DEFAULT_TIME_FORMAT
		var datetime_pattern := ""
		if source.has("date"):
			var result := _validate_format_pattern(
				source["date"], "formats.date", DATE_FORMAT_TOKENS
			)
			if result.has("error"):
				errors.append(str(result["error"]))
			else:
				date_pattern = str(result["value"])
		if source.has("time"):
			var result := _validate_format_pattern(
				source["time"], "formats.time", TIME_FORMAT_TOKENS
			)
			if result.has("error"):
				errors.append(str(result["error"]))
			else:
				time_pattern = str(result["value"])
		if source.has("datetime"):
			var result := _validate_format_pattern(
				source["datetime"], "formats.datetime", DATETIME_FORMAT_TOKENS
			)
			if result.has("error"):
				errors.append(str(result["error"]))
			else:
				datetime_pattern = str(result["value"])
		else:
			datetime_pattern = date_pattern + " " + time_pattern
		if errors.is_empty():
			format = {
				"date": date_pattern,
				"time": time_pattern,
				"datetime": datetime_pattern,
			}
	if not errors.is_empty():
		for error in errors:
			push_warning(
				"language pack '%s': %s; date/time formatting falls back to the locale default"
				% [code, error]
			)
	return {
		"formats": format,
		"formats_valid": errors.is_empty(),
		"formats_errors": errors,
	}


## Validate one date/clock pattern: non-empty bounded text with no control
## characters, at least one allowed `{token}`, and no malformed or unknown
## token. Returns `{value}` or `{error}`.
static func _validate_format_pattern(raw, field: String, allowed_tokens: Array) -> Dictionary:
	if typeof(raw) != TYPE_STRING:
		return {"error": "%s:invalid_type" % field}
	var text := str(raw)
	if text.strip_edges().is_empty():
		return {"error": "%s:empty" % field}
	if text.length() > MAX_FORMAT_LENGTH:
		return {"error": "%s:too_long" % field}
	var token_count := 0
	var index := 0
	while index < text.length():
		var code := text.unicode_at(index)
		if code < 32 or code == 127:
			return {"error": "%s:control" % field}
		var character := text[index]
		if character == "{":
			var close_index := text.find("}", index + 1)
			if close_index < 0:
				return {"error": "%s:unclosed_token" % field}
			var token_name := text.substr(index + 1, close_index - index - 1)
			if token_name.is_empty() or not _valid_token_name(token_name):
				return {"error": "%s:malformed_token" % field}
			if not allowed_tokens.has(token_name):
				return {"error": "%s:unknown_token" % field}
			token_count += 1
			index = close_index + 1
		elif character == "}":
			return {"error": "%s:malformed_token" % field}
		else:
			index += 1
	if token_count == 0:
		return {"error": "%s:no_tokens" % field}
	return {"value": text}


## Token names are lowercase ASCII letters/underscores; unknown names get their
## own reason rather than masquerading as a malformed brace.
static func _valid_token_name(name: String) -> bool:
	if name.is_empty():
		return false
	for index in name.length():
		var code := name.unicode_at(index)
		if not ((code >= 97 and code <= 122) or code == 95):
			return false
	return true


## Validate one separator: a documented token or a single printable non-digit,
## non-sign character. The `none` token resolves to empty. Returns `{value}` or
## `{error}`.
static func _validate_separator(raw, field: String, allow_none: bool) -> Dictionary:
	if typeof(raw) != TYPE_STRING:
		return {"error": "%s:invalid_type" % field}
	var text := str(raw)
	if text.is_empty():
		return {"error": "%s:empty" % field}
	if NUMBER_SEPARATOR_TOKENS.has(text):
		var mapped := str(NUMBER_SEPARATOR_TOKENS[text])
		if mapped.is_empty() and not allow_none:
			return {"error": "%s:none_not_allowed" % field}
		return {"value": mapped}
	if text.length() != 1:
		return {"error": "%s:unknown_token" % field}
	var point := text.unicode_at(0)
	if point < 32 or point == 127:
		return {"error": "%s:control" % field}
	if point >= 48 and point <= 57:
		return {"error": "%s:digit" % field}
	if text == "-" or text == "+":
		return {"error": "%s:sign" % field}
	return {"value": text}


## Validate a grouping size: an integer-valued number in `MIN_GROUP_SIZE`..
## `MAX_GROUP_SIZE`. Returns `{value}` or `{error}`.
static func _validate_group_size(raw, field: String) -> Dictionary:
	var size := 0
	if typeof(raw) == TYPE_INT:
		size = int(raw)
	elif typeof(raw) == TYPE_FLOAT:
		if not is_finite(float(raw)) or floorf(float(raw)) != float(raw):
			return {"error": "%s:invalid_type" % field}
		size = int(raw)
	else:
		return {"error": "%s:invalid_type" % field}
	if size < MIN_GROUP_SIZE or size > MAX_GROUP_SIZE:
		return {"error": "%s:out_of_range" % field}
	return {"value": size}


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


# --- Copy / Export TSV ------------------------------------------------------
#
# Read-only presentation over every modeled language-pack row: the two
# built-in locales, each discovered pack in code order, and each skipped file
# in file-name order. The active locale only marks a row Enabled; it never
# filters the table. Nothing here writes a pack, changes the locale, or touches
# a settings file - the only write is the explicit atomic TSV export.
#
# `reference_keys` is the English key set used for completeness. A row without
# a key table (a skipped file, or a caller that did not pass built-in keys)
# renders `NOT_AVAILABLE` plus a localized Missing reason instead of a
# fabricated zero.

static func _t(i18n, key: String, fallback: String, values: Dictionary = {}) -> String:
	if i18n != null and i18n.has_method("t"):
		return str(i18n.t(key, values))
	return fallback


static func _language_name(i18n, code: String, fallback: String) -> String:
	if i18n != null and i18n.has_method("language_name"):
		var name := str(i18n.language_name(code)).strip_edges()
		if not name.is_empty():
			return name
	return fallback


static func _number_text(i18n, value: int) -> String:
	if i18n != null and i18n.has_method("format_int"):
		return str(i18n.format_int(value))
	return str(value)


## Escape one TSV cell so the column shape always survives: a backslash becomes
## `\\`, a tab `\t`, carriage return `\r`, and newline `\n`. Plain text stays
## byte-identical.
static func escape_tsv(value: String) -> String:
	return value.replace("\\", "\\\\").replace("\t", "\\t").replace(
		"\r", "\\r"
	).replace("\n", "\\n")


static func format_tsv(columns: Array, rows: Array) -> String:
	if columns.is_empty():
		return ""
	var lines: PackedStringArray = PackedStringArray()
	var header: PackedStringArray = PackedStringArray()
	for column in columns:
		header.append(escape_tsv(str(column)))
	lines.append("\t".join(header))
	for row in rows:
		var cells: Array = row if row is Array else []
		var parts: PackedStringArray = PackedStringArray()
		for column in columns.size():
			var cell := str(cells[column]) if column < cells.size() else ""
			parts.append(escape_tsv(cell))
		lines.append("\t".join(parts))
	return "\n".join(lines)


static func export_columns(i18n) -> Array:
	return [
		_t(i18n, "base.ui.language_packs.export.column.id", "ID"),
		_t(i18n, "base.ui.language_packs.export.column.name", "Name"),
		_t(i18n, "base.ui.language_packs.export.column.code", "Code"),
		_t(i18n, "base.ui.language_packs.export.column.source", "Source"),
		_t(i18n, "base.ui.language_packs.export.column.path", "Path"),
		_t(i18n, "base.ui.language_packs.export.column.version", "Version"),
		_t(i18n, "base.ui.language_packs.export.column.direction", "Direction"),
		_t(i18n, "base.ui.language_packs.export.column.keys", "Keys"),
		_t(i18n, "base.ui.language_packs.export.column.complete", "Complete"),
		_t(i18n, "base.ui.language_packs.export.column.missing", "Missing"),
		_t(i18n, "base.ui.language_packs.export.column.state", "State"),
		_t(i18n, "base.ui.language_packs.export.column.reason", "Reason"),
	]


## One `{mark} [Missing: {reason}]` cell.
static func missing_cell(i18n, reason_key: String, reason_fallback: String) -> String:
	return _t(
		i18n,
		"base.ui.language_packs.export.missing_cell",
		"{mark} [Missing: {reason}]",
		{
			"mark": NOT_AVAILABLE,
			"reason": _t(i18n, reason_key, reason_fallback),
		}
	)


static func _percent_text(i18n, percent: int) -> String:
	return _t(
		i18n,
		"base.ui.language_packs.export.percent",
		"{percent}%",
		{"percent": _number_text(i18n, percent)}
	)


static func _state_text(i18n, enabled: bool) -> String:
	return _t(
		i18n,
		"base.ui.language_packs.export.state.enabled" if enabled
		else "base.ui.language_packs.export.state.disabled",
		"Enabled" if enabled else "Disabled"
	)


## Normalize a key container (pack dictionary, built-in array, or plain list)
## to a lookup set. Anything else is "no key table".
static func _key_set(raw) -> Dictionary:
	var out := {}
	if raw is Dictionary:
		for key in (raw as Dictionary).keys():
			out[str(key)] = true
	elif raw is Array or raw is PackedStringArray:
		for key in raw:
			out[str(key)] = true
	return out


static func _has_key_table(raw) -> bool:
	return raw is Dictionary or raw is Array or raw is PackedStringArray


## `[completeness, missing]` cells against the English reference set. Missing
## inputs render `NOT_AVAILABLE` with the matching reason.
static func _completeness_cells(i18n, reference: Dictionary, raw_keys) -> Array:
	if not _has_key_table(raw_keys):
		var no_keys := missing_cell(
			i18n,
			"base.ui.language_packs.export.reason.no_keys",
			"No key table"
		)
		return [no_keys, no_keys]
	if reference.is_empty():
		var no_reference := missing_cell(
			i18n,
			"base.ui.language_packs.export.reason.no_reference",
			"No reference keys"
		)
		return [no_reference, no_reference]
	var provided := _key_set(raw_keys)
	var missing := 0
	for key in reference.keys():
		if not provided.has(key):
			missing += 1
	var total := reference.size()
	var percent := int(round(100.0 * float(total - missing) / float(total)))
	return [_percent_text(i18n, percent), _number_text(i18n, missing)]


static func _key_count_cell(i18n, raw_keys) -> String:
	if not _has_key_table(raw_keys):
		return missing_cell(
			i18n,
			"base.ui.language_packs.export.reason.no_keys",
			"No key table"
		)
	return _number_text(i18n, _key_set(raw_keys).size())


static func _path_cell(i18n, root: String, file: String) -> String:
	if file.is_empty():
		return missing_cell(
			i18n,
			"base.ui.language_packs.export.reason.unknown_path",
			"Unknown path"
		)
	var trimmed := root.strip_edges()
	return file if trimmed.is_empty() else trimmed.path_join(file)


static func _enabled_set(codes) -> Dictionary:
	var out := {}
	if codes is Array or codes is PackedStringArray:
		for raw in codes:
			var code := _normalize_locale(str(raw))
			if not code.is_empty():
				out[code] = true
	return out


static func _sorted_packs(packs: Array) -> Array:
	var out: Array = []
	for raw in packs:
		if raw is Dictionary:
			out.append(raw)
	out.sort_custom(func(a, b):
		var a_code := str(a.get("code", ""))
		var b_code := str(b.get("code", ""))
		if a_code != b_code:
			return a_code < b_code
		return str(a.get("file", "")) < str(b.get("file", ""))
	)
	return out


static func _sorted_skipped(skipped: Array) -> Array:
	var out: Array = []
	for raw in skipped:
		if raw is Dictionary:
			out.append(raw)
	out.sort_custom(func(a, b):
		var a_file := str(a.get("file", ""))
		var b_file := str(b.get("file", ""))
		if a_file != b_file:
			return a_file < b_file
		return str(a.get("reason", "")) < str(b.get("reason", ""))
	)
	return out


## Every modeled row in fixed order: built-in EN, built-in DE, packs by code,
## skipped files by file name. `enabled_codes` marks the active locale(s);
## `options` accepts `include_builtins` (default true), `builtin_keys` (code ->
## key table), and `pack_dir` (default `pack_dir()`).
static func export_rows(
	i18n,
	packs: Array,
	skipped: Array,
	reference_keys,
	enabled_codes := [],
	options := {}
) -> Array:
	var settings: Dictionary = options if options is Dictionary else {}
	var include_builtins := bool(settings.get("include_builtins", true))
	var raw_builtin = settings.get("builtin_keys", {})
	var builtin_keys: Dictionary = raw_builtin if raw_builtin is Dictionary else {}
	var root := str(settings.get("pack_dir", pack_dir())).strip_edges()
	var reference := _key_set(reference_keys)
	var enabled := _enabled_set(enabled_codes)
	var ordered := _sorted_packs(packs)
	var rows: Array = []
	if include_builtins:
		for code in BUILTIN_CODES:
			rows.append(_builtin_row(i18n, code, builtin_keys, reference, enabled))
	for pack in ordered:
		rows.append(_pack_row(i18n, pack, reference, enabled, root, ordered))
	for skip in _sorted_skipped(skipped):
		rows.append(_skipped_row(i18n, skip, root))
	return rows


static func _builtin_row(
	i18n,
	code: String,
	builtin_keys: Dictionary,
	reference: Dictionary,
	enabled: Dictionary
) -> Array:
	var raw_keys = builtin_keys.get(code, null)
	var completeness := _completeness_cells(i18n, reference, raw_keys)
	return [
		"builtin:" + code,
		_language_name(i18n, code, "English" if code == "en" else "Deutsch"),
		code,
		_t(i18n, "base.ui.language_packs.export.source.builtin", "Built-in"),
		BUILTIN_SOURCE_PATH,
		"1",
		DEFAULT_DIRECTION,
		_key_count_cell(i18n, raw_keys),
		completeness[0],
		completeness[1],
		_state_text(i18n, enabled.has(_normalize_locale(code))),
		"",
	]


static func _pack_row(
	i18n,
	pack: Dictionary,
	reference: Dictionary,
	enabled: Dictionary,
	root: String,
	packs: Array
) -> Array:
	var code := str(pack.get("code", "")).strip_edges()
	var file := str(pack.get("file", "")).strip_edges()
	var name := str(pack.get("name", "")).strip_edges()
	if name.is_empty():
		name = _language_name(i18n, code, code)
	var raw_keys = pack.get("keys", null)
	var completeness := _completeness_cells(i18n, reference, raw_keys)

	var version_cell := missing_cell(
		i18n,
		"base.ui.language_packs.export.reason.no_version",
		"No version"
	)
	var raw_version = pack.get("version", null)
	if raw_version is int or raw_version is float:
		version_cell = str(int(raw_version))

	var direction_text := str(pack.get("direction", "")).strip_edges()
	if direction_text.is_empty():
		direction_text = direction(code, packs)

	var reasons: Array = []
	if not bool(pack.get("font_valid", true)):
		reasons.append(_t(
			i18n,
			"base.ui.language_packs.export.reason.font",
			"Font invalid"
		))
	if not bool(pack.get("number_format_valid", true)):
		reasons.append(_t(
			i18n,
			"base.ui.language_packs.export.reason.number_format",
			"Number format invalid"
		))
	if not bool(pack.get("formats_valid", true)):
		reasons.append(_t(
			i18n,
			"base.ui.language_packs.export.reason.formats",
			"Date formats invalid"
		))

	return [
		"pack:" + code,
		name,
		code,
		_t(i18n, "base.ui.language_packs.export.source.user", "User pack"),
		_path_cell(i18n, root, file),
		version_cell,
		direction_text,
		_key_count_cell(i18n, raw_keys),
		completeness[0],
		completeness[1],
		_state_text(i18n, enabled.has(_normalize_locale(code))),
		" · ".join(PackedStringArray(reasons)),
	]


static func _skipped_row(i18n, skip: Dictionary, root: String) -> Array:
	var file := str(skip.get("file", "")).strip_edges()
	var reason_code := str(skip.get("reason", "")).strip_edges()
	var no_pack := missing_cell(
		i18n,
		"base.ui.language_packs.export.reason.not_loaded",
		"Pack did not load"
	)
	var reason := _t(
		i18n,
		"base.ui.language_packs.export.skip." + reason_code,
		str(SKIP_REASON_FALLBACK.get(reason_code, reason_code))
	)
	return [
		"skipped:" + file,
		no_pack,
		no_pack,
		_t(i18n, "base.ui.language_packs.export.source.skipped", "Skipped"),
		_path_cell(i18n, root, file),
		no_pack,
		no_pack,
		no_pack,
		no_pack,
		no_pack,
		_state_text(i18n, false),
		reason,
	]


static func export_summary(
	i18n, packs: Array, skipped: Array, include_builtins: bool = true
) -> String:
	var locales := packs.size() + (BUILTIN_CODES.size() if include_builtins else 0)
	return _t(
		i18n,
		"base.ui.language_packs.export.summary",
		"Language packs — {locales} locales · {packs} packs · {skipped} skipped",
		{
			"locales": _number_text(i18n, locales),
			"packs": _number_text(i18n, packs.size()),
			"skipped": _number_text(i18n, skipped.size()),
		}
	)


## Fold control characters so a summary stays one comment line.
static func export_header_safe(value: String) -> String:
	return value.replace("\t", " ").replace("\r", " ").replace("\n", " ").strip_edges()


## Summary comment plus localized header and every modeled row, LF endings,
## trailing newline. Empty when there is nothing modeled to export.
static func build_export_text(
	i18n,
	packs: Array,
	skipped: Array,
	reference_keys,
	enabled_codes := [],
	options := {}
) -> String:
	var columns := export_columns(i18n)
	var rows := export_rows(
		i18n, packs, skipped, reference_keys, enabled_codes, options
	)
	if columns.is_empty() or rows.is_empty():
		return ""
	var settings: Dictionary = options if options is Dictionary else {}
	var summary := export_header_safe(export_summary(
		i18n,
		packs,
		skipped,
		bool(settings.get("include_builtins", true))
	))
	return "# " + summary + "\n" + format_tsv(columns, rows) + "\n"


static func export_text(
	i18n,
	packs: Array,
	skipped: Array,
	reference_keys,
	enabled_codes := [],
	options := {}
) -> String:
	return build_export_text(
		i18n, packs, skipped, reference_keys, enabled_codes, options
	)


## Override the export directory for tests; empty restores `user://exports`.
static func set_export_dir(dir: String) -> void:
	_export_dir = dir.strip_edges()


## Test hook: tighten export bounds; non-positive values restore the shipped
## constants.
static func set_export_bounds(max_rows: int, max_bytes: int) -> void:
	_export_max_rows = max_rows if max_rows > 0 else MAX_EXPORT_ROWS
	_export_max_bytes = max_bytes if max_bytes > 0 else MAX_EXPORT_BYTES


static func export_limits() -> Dictionary:
	return {"rows": _export_max_rows, "bytes": _export_max_bytes}


static func export_filename() -> String:
	return EXPORT_FILENAME


static func export_path() -> String:
	var root := EXPORT_DIR if _export_dir.is_empty() else _export_dir
	return root.path_join(EXPORT_FILENAME)


static func last_copied_text() -> String:
	return _last_copied_text


static func last_exported_text() -> String:
	return _last_exported_text


static func last_export_path() -> String:
	return _last_export_path


static func last_copy_result() -> Dictionary:
	return _last_copy_result.duplicate(true)


static func last_export_result() -> Dictionary:
	return _last_export_result.duplicate(true)


static func reset_export_state() -> void:
	_export_dir = ""
	_export_max_rows = MAX_EXPORT_ROWS
	_export_max_bytes = MAX_EXPORT_BYTES
	_last_copied_text = ""
	_last_exported_text = ""
	_last_export_path = ""
	_last_copy_result = {}
	_last_export_result = {}


## Copy every modeled row as TSV. The exact text is always recorded locally;
## the injectable `clipboard_seam(text) -> bool` is the headless test hook, and
## the real DisplayServer clipboard is used only when available. A headless or
## refused clipboard reports an honest unavailable status instead of
## pretending the write happened.
static func copy_export(
	i18n,
	packs: Array,
	skipped: Array,
	reference_keys,
	enabled_codes := [],
	options := {},
	clipboard_seam := Callable()
) -> Dictionary:
	var rows := export_rows(
		i18n, packs, skipped, reference_keys, enabled_codes, options
	)
	var result := {
		"ok": false,
		"status": "empty",
		"reason": "",
		"text": "",
		"rows": rows.size(),
		"clipboard": false,
		"written": false,
	}
	if rows.is_empty():
		result["reason"] = "no_rows"
		_last_copy_result = result.duplicate(true)
		return result
	var text := build_export_text(
		i18n, packs, skipped, reference_keys, enabled_codes, options
	)
	result["ok"] = true
	result["text"] = text
	_last_copied_text = text
	var headless := DisplayServer.get_name() == "headless"
	if clipboard_seam.is_valid():
		var accepted = clipboard_seam.call(text)
		if accepted == null or bool(accepted):
			result["clipboard"] = true
			result["written"] = true
			result["status"] = "copied"
		else:
			result["status"] = "unavailable"
			result["reason"] = "seam_refused"
	elif not headless and DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		DisplayServer.clipboard_set(text)
		result["clipboard"] = true
		result["written"] = true
		result["status"] = "copied"
	else:
		result["status"] = "unavailable"
		result["reason"] = "headless" if headless else "no_clipboard"
	_last_copy_result = result.duplicate(true)
	return result


## Export every modeled row through a sibling `.tmp` plus rename so a partial
## file never appears under the final name. `path` overrides the configured
## target (a directory or trailing slash joins the filename). Refusal statuses
## are `empty` (no modeled rows), `too_large` (`rows_cap` / `bytes_cap`), and
## `failed` (`mkdir_failed` / `open_failed` / `write_failed` /
## `rename_failed`).
static func export_tsv(
	i18n,
	packs: Array,
	skipped: Array,
	reference_keys,
	enabled_codes := [],
	options := {},
	path := ""
) -> Dictionary:
	var rows := export_rows(
		i18n, packs, skipped, reference_keys, enabled_codes, options
	)
	var result := {
		"ok": false,
		"status": "empty",
		"reason": "",
		"path": "",
		"file": "",
		"rows": rows.size(),
		"bytes": 0,
		"written": false,
		"text": "",
	}
	if rows.is_empty():
		result["reason"] = "no_rows"
		_last_export_result = result.duplicate(true)
		return result
	var content := build_export_text(
		i18n, packs, skipped, reference_keys, enabled_codes, options
	)
	if rows.size() > _export_max_rows:
		result["status"] = "too_large"
		result["reason"] = "rows_cap"
		_last_export_result = result.duplicate(true)
		return result
	if content.to_utf8_buffer().size() > _export_max_bytes:
		result["status"] = "too_large"
		result["reason"] = "bytes_cap"
		_last_export_result = result.duplicate(true)
		return result
	var target := path.strip_edges()
	if target.is_empty():
		target = export_path()
	elif target.ends_with("/") or DirAccess.dir_exists_absolute(
		ProjectSettings.globalize_path(target)
	):
		target = target.path_join(EXPORT_FILENAME)
	var abs_path := ProjectSettings.globalize_path(target)
	var abs_dir := abs_path.get_base_dir()
	var fail_reason := ""
	var make_error := DirAccess.make_dir_recursive_absolute(abs_dir)
	# A file where the directory belongs is a directory failure even though
	# Godot may report the path as existing.
	if FileAccess.file_exists(abs_dir):
		fail_reason = "mkdir_failed"
	elif make_error != OK and not DirAccess.dir_exists_absolute(abs_dir):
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
		result["reason"] = fail_reason
		_last_export_result = result.duplicate(true)
		return result
	result["ok"] = true
	result["status"] = "exported"
	result["path"] = abs_path
	result["file"] = target
	result["bytes"] = content.to_utf8_buffer().size()
	result["written"] = true
	result["text"] = content
	_last_exported_text = content
	_last_export_path = abs_path
	_last_export_result = result.duplicate(true)
	return result


## Localized, bounded status copy for a Copy result.
static func copy_status_text(i18n, result: Dictionary) -> String:
	var rows := _number_text(i18n, int(result.get("rows", 0)))
	match str(result.get("status", "")):
		"copied":
			return _t(
				i18n,
				"base.ui.language_packs.export.copied",
				"Copied {rows} language-pack rows.",
				{"rows": rows}
			)
		"unavailable":
			return _t(
				i18n,
				"base.ui.language_packs.export.copy_unavailable",
				"Clipboard unavailable; {rows} language-pack rows recorded.",
				{"rows": rows}
			)
	return _t(
		i18n,
		"base.ui.language_packs.export.copy_empty",
		"No language packs to copy."
	)


## Localized, bounded status copy for an Export result.
static func export_status_text(i18n, result: Dictionary) -> String:
	var rows := _number_text(i18n, int(result.get("rows", 0)))
	match str(result.get("status", "")):
		"exported":
			return _t(
				i18n,
				"base.ui.language_packs.export.exported",
				"Exported {rows} language-pack rows to {file}.",
				{
					"rows": rows,
					"file": str(result.get("path", "")).get_file(),
				}
			)
		"too_large":
			return _t(
				i18n,
				"base.ui.language_packs.export.export_too_large",
				"Language packs too large to export."
			)
		"failed":
			return _t(
				i18n,
				"base.ui.language_packs.export.export_failed",
				"Export failed: {reason}.",
				{"reason": str(result.get("reason", ""))}
			)
	return _t(
		i18n,
		"base.ui.language_packs.export.export_empty",
		"No language packs to export."
	)


## Bounded a11y name/description for the Copy and Export actions.
static func action_a11y(i18n) -> Dictionary:
	return {
		"copy": {
			"name": _bounded_a11y(_t(
				i18n,
				"base.ui.language_packs.export.a11y.copy",
				"Copy language packs as TSV."
			)),
			"description": _bounded_a11y(_t(
				i18n,
				"base.ui.language_packs.export.a11y.copy_desc",
				"Copies every language-pack row as TSV text."
			)),
		},
		"export": {
			"name": _bounded_a11y(_t(
				i18n,
				"base.ui.language_packs.export.a11y.export",
				"Export language packs as TSV."
			)),
			"description": _bounded_a11y(_t(
				i18n,
				"base.ui.language_packs.export.a11y.export_desc",
				"Writes every language-pack row to a TSV file."
			)),
		},
	}


static func _bounded_a11y(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= A11Y_MAX:
		return trimmed
	return trimmed.substr(0, A11Y_MAX - 1) + "…"
