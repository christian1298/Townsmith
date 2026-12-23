extends RefCounted

## Data-only UI theme overrides from resource packs (docs/06 §6.5).
##
## A resource pack opts in with the logical presentation key `ui/theme`
## pointing at a JSON document inside the pack:
##
##   "overrides": { "ui/theme": "ui_theme.json" }
##
## The document may override a small allowlist of `UiTheme` design tokens.
## It is data only: colors, no code, no fonts, no spacing, no styleboxes.
##
##   {
##     "format_version": 1,
##     "colors": {
##       "accent": "#d0662b",
##       "surface": [0.10, 0.13, 0.17]
##     }
##   }
##
## A color is either `#RRGGBB` hex or an array of 3 (`[r, g, b]`) or 4
## (`[r, g, b, a]`) numbers in 0..1.
##
## Validation is strict and fails closed: one unknown field or token, wrong
## type, invalid hex, or out-of-range component rejects the whole theme layer
## and the base `UiTheme` stays intact. Diagnostics are bounded.
##
## Precedence: packs merge in resource-stack order (pack ID ascending), so a
## later pack overrides an earlier one token by token, and every pack sits
## above the base `UiTheme` palette. Missing `ui/theme` documents are skipped;
## a malformed one rejects the layer instead of applying a partial theme.
##
## The merge is pure (no scene tree, no clock, no RNG). `UiTheme` owns the
## live application; `resource_packs.gd` feeds it from a loaded stack.

const KEY := "ui/theme"
const FORMAT_VERSION := 1
const MAX_BYTES := 16384
const MAX_ERROR := 200

const ALLOWED_FIELDS := ["format_version", "colors"]

## Design tokens a pack may override. Colors only: these are the palette keys
## `UiTheme.palette_for()` exposes, and the light token set uses the same keys.
const ALLOWED_COLORS := [
	"accent",
	"accent_hover",
	"accent_pressed",
	"on_accent",
	"surface",
	"border",
]


## Token names a pack may override, in canonical (alphabetical) order.
static func allowed_colors() -> Array:
	var names: Array = ALLOWED_COLORS.duplicate()
	names.sort()
	return names


## Load and merge every `ui/theme` document in `packs` (resource-pack models
## with `id`, `root`, and `overrides`, already in ID order).
##
## Returns `{ok, error_code, error, colors, sources, documents}`. `colors` is
## keyed by token and `sources` maps each token to the pack ID that supplied
## its winning value. On any invalid document `ok` is false, `colors` is empty,
## and `error` names the pack and the bounded reason.
static func load_for_packs(packs: Array) -> Dictionary:
	var merged: Dictionary = {}
	var sources: Dictionary = {}
	var documents := 0
	for pack in packs:
		if typeof(pack) != TYPE_DICTIONARY:
			continue
		var entry: Dictionary = pack
		var overrides: Dictionary = entry.get("overrides", {})
		if not overrides.has(KEY):
			continue
		var id := str(entry.get("id", ""))
		var root := str(entry.get("root", ""))
		var relative := str(overrides[KEY])
		var parsed := load_document(root.path_join(relative))
		if not bool(parsed.get("ok", false)):
			return {
				"ok": false,
				"error_code": str(parsed.get("error_code", "pack_theme.invalid")),
				"error": _bounded("%s ui/theme %s: %s" % [
					id, relative, str(parsed.get("error", "")),
				]),
				"colors": {},
				"sources": {},
				"documents": documents,
			}
		documents += 1
		var colors: Dictionary = parsed.get("colors", {})
		for token in colors:
			merged[token] = colors[token]
			sources[token] = id
	return {
		"ok": true,
		"error_code": "",
		"error": "",
		"colors": merged,
		"sources": sources,
		"documents": documents,
	}


## Read and validate one theme document. Returns
## `{ok, error_code, error, colors}`; `colors` is empty on failure.
static func load_document(path: String) -> Dictionary:
	if not path.begins_with("res://"):
		return _invalid("pack_theme.io", "document path must use res://")
	if not FileAccess.file_exists(path):
		return _invalid("pack_theme.io", "cannot read %s" % _bounded(path))
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _invalid("pack_theme.io", "cannot open %s" % _bounded(path))
	if file.get_length() > MAX_BYTES:
		var size := int(file.get_length())
		file.close()
		return _invalid(
			"pack_theme.too_large",
			"document is %d bytes; the limit is %d" % [size, MAX_BYTES]
		)
	var text := file.get_as_text()
	file.close()

	var parser := JSON.new()
	if parser.parse(text) != OK:
		return _invalid("pack_theme.invalid", "malformed JSON: %s" % parser.get_error_message())
	if typeof(parser.data) != TYPE_DICTIONARY:
		return _invalid("pack_theme.invalid", "document root must be a JSON object")
	var data: Dictionary = parser.data

	var fields: Array = data.keys()
	fields.sort()
	for raw_field in fields:
		var field := str(raw_field)
		if not ALLOWED_FIELDS.has(field):
			return _invalid("pack_theme.invalid", "unknown field %s" % _bounded(field))
	for required in ["format_version", "colors"]:
		if not data.has(required):
			return _invalid("pack_theme.invalid", "missing field %s" % required)

	var raw_version: Variant = data["format_version"]
	if typeof(raw_version) != TYPE_INT and typeof(raw_version) != TYPE_FLOAT:
		return _invalid("pack_theme.invalid", "format_version must be an integer")
	if float(raw_version) != float(FORMAT_VERSION):
		return _invalid(
			"pack_theme.invalid",
			"unsupported format_version %s; expected %d" % [str(raw_version), FORMAT_VERSION]
		)

	if typeof(data["colors"]) != TYPE_DICTIONARY:
		return _invalid("pack_theme.invalid", "colors must be an object")
	var raw_colors: Dictionary = data["colors"]
	if raw_colors.is_empty():
		return _invalid("pack_theme.invalid", "colors must not be empty")
	if raw_colors.size() > ALLOWED_COLORS.size():
		return _invalid(
			"pack_theme.invalid",
			"colors has %d entries; the limit is %d" % [raw_colors.size(), ALLOWED_COLORS.size()]
		)

	var colors: Dictionary = {}
	var tokens: Array = raw_colors.keys()
	tokens.sort()
	for raw_token in tokens:
		var token := str(raw_token)
		if not ALLOWED_COLORS.has(token):
			return _invalid("pack_theme.invalid", "unknown token %s" % _bounded(token))
		var parsed := parse_color(raw_colors[raw_token])
		if not bool(parsed.get("ok", false)):
			return _invalid(
				"pack_theme.invalid",
				"%s %s" % [token, str(parsed.get("error", "invalid color"))]
			)
		colors[token] = parsed.get("color", Color.TRANSPARENT)
	return {"ok": true, "error_code": "", "error": "", "colors": colors}


## Validate one color value. Returns `{ok, error, color}`:
## - a string must be exactly `#RRGGBB` hex;
## - an array must hold 3 or 4 finite numbers in 0..1 (out of range fails);
## - anything else is a type error.
static func parse_color(value: Variant) -> Dictionary:
	if typeof(value) == TYPE_STRING:
		var text := str(value)
		if text.length() != 7 or not text.begins_with("#") or not text.substr(1).is_valid_hex_number():
			return {
				"ok": false,
				"error": "must be a #RRGGBB hex color",
				"color": Color.TRANSPARENT,
			}
		return {"ok": true, "error": "", "color": Color.html(text)}
	if typeof(value) == TYPE_ARRAY:
		var parts: Array = value
		if parts.size() != 3 and parts.size() != 4:
			return {
				"ok": false,
				"error": "color arrays need 3 or 4 components",
				"color": Color.TRANSPARENT,
			}
		var channels: Array = []
		for part in parts:
			if typeof(part) != TYPE_INT and typeof(part) != TYPE_FLOAT:
				return {
					"ok": false,
					"error": "color components must be numbers",
					"color": Color.TRANSPARENT,
				}
			var number := float(part)
			if not is_finite(number) or number < 0.0 or number > 1.0:
				return {
					"ok": false,
					"error": "color components must be within 0..1",
					"color": Color.TRANSPARENT,
				}
			channels.append(number)
		return {
			"ok": true,
			"error": "",
			"color": Color(
				channels[0],
				channels[1],
				channels[2],
				channels[3] if channels.size() == 4 else 1.0
			),
		}
	return {
		"ok": false,
		"error": "must be a hex string or an array of numbers",
		"color": Color.TRANSPARENT,
	}


## Keep a diagnostic short and on one line.
static func _bounded(text: String) -> String:
	var trimmed := text.strip_edges().replace("\n", " ").replace("\r", " ")
	if trimmed.length() <= MAX_ERROR:
		return trimmed
	return trimmed.substr(0, MAX_ERROR - 3) + "..."


static func _invalid(code: String, reason: String) -> Dictionary:
	return {
		"ok": false,
		"error_code": code,
		"error": _bounded(reason),
		"colors": {},
	}
