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
## font_errors, number_format, number_format_valid, number_format_errors,
## formats, formats_valid, formats_errors, keys}], skipped:
## [{file, reason}]}`; both arrays are sorted. A missing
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
