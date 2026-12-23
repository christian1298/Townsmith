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
## A color is either hex or an array of numbers: the prefix, digit count,
## component counts, and 0..1 range come from the schema.
##
## Every rule above comes from the shared machine-readable schema
## `res://ui_theme_schema.json`: the token allowlist, the field names, the
## format version, the size cap, the diagnostic bound, and the hex/array
## shapes. The content CLI (`crates/content_cli/src/theme.rs`) embeds the same
## file, so the runtime and the offline validator cannot drift apart. A
## missing or malformed schema fails closed and rejects every document.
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

## Shared validation schema (docs/06 §6.5). The content CLI embeds this exact
## file; edit it here and both validators change together.
const SCHEMA_PATH := "res://ui_theme_schema.json"

## Normalized schema rules, cached per process. Empty means the schema is
## missing or invalid and every document is rejected.
static var _schema: Dictionary = {}
static var _schema_loaded := false


## Normalized validation rules from the shared schema. Keys:
## `format_version`, `max_bytes`, `max_error`, `allowed_fields`,
## `required_fields`, `allowed_colors`, `hex {prefix, digits, label}`, and
## `array {lengths, min, max}`. Empty when the schema cannot be used.
static func schema() -> Dictionary:
	if not _schema_loaded:
		_schema = _read_schema()
		_schema_loaded = true
	return _schema


## Token names a pack may override, in canonical (alphabetical) order.
static func allowed_colors() -> Array:
	var names: Array = schema().get("allowed_colors", []).duplicate()
	names.sort()
	return names


## Test hook: use `text` as the schema until `reset_schema()`. Returns false
## (and fails closed) when the fixture schema is invalid.
static func set_schema_for_test(text: String) -> bool:
	_schema = _parse_schema(text)
	_schema_loaded = true
	return not _schema.is_empty()


## Test hook: drop the cache so the next call re-reads `SCHEMA_PATH`.
static func reset_schema() -> void:
	_schema = {}
	_schema_loaded = false


static func _read_schema() -> Dictionary:
	if not FileAccess.file_exists(SCHEMA_PATH):
		return {}
	var file := FileAccess.open(SCHEMA_PATH, FileAccess.READ)
	if file == null:
		return {}
	var text := file.get_as_text()
	file.close()
	return _parse_schema(text)


## Validate the schema document itself and normalize it. Any missing field,
## wrong type, or inconsistent rule returns `{}` so validation fails closed.
static func _parse_schema(text: String) -> Dictionary:
	var parser := JSON.new()
	if parser.parse(text) != OK or typeof(parser.data) != TYPE_DICTIONARY:
		return {}
	var data: Dictionary = parser.data
	for field in [
		"format_version",
		"max_bytes",
		"max_error",
		"allowed_fields",
		"required_fields",
		"allowed_colors",
		"hex",
		"array",
	]:
		if not data.has(field):
			return {}
	var format_version := _schema_int(data["format_version"])
	var max_bytes := _schema_int(data["max_bytes"])
	var max_error := _schema_int(data["max_error"])
	var allowed_fields := _schema_strings(data["allowed_fields"])
	var required_fields := _schema_strings(data["required_fields"])
	var allowed_colors := _schema_strings(data["allowed_colors"])
	if format_version < 1 or max_bytes < 1 or max_error < 1:
		return {}
	if allowed_fields.is_empty() or required_fields.is_empty() or allowed_colors.is_empty():
		return {}
	if typeof(data["hex"]) != TYPE_DICTIONARY or typeof(data["array"]) != TYPE_DICTIONARY:
		return {}
	var hex: Dictionary = data["hex"]
	var prefix := str(hex.get("prefix", ""))
	var digits := _schema_int(hex.get("digits", -1))
	var label := str(hex.get("label", ""))
	if prefix.is_empty() or digits < 1 or digits % 2 != 0:
		return {}
	if not label.begins_with(prefix) or label.length() != prefix.length() + digits:
		return {}
	var array: Dictionary = data["array"]
	var lengths: Array = []
	var raw_lengths: Variant = array.get("lengths", [])
	if typeof(raw_lengths) != TYPE_ARRAY:
		return {}
	for raw in raw_lengths:
		var length := _schema_int(raw)
		if length < 1:
			return {}
		lengths.append(length)
	var minimum := _schema_float(array.get("min", NAN))
	var maximum := _schema_float(array.get("max", NAN))
	if lengths.is_empty() or is_nan(minimum) or is_nan(maximum) or minimum > maximum:
		return {}
	return {
		"format_version": format_version,
		"max_bytes": max_bytes,
		"max_error": max_error,
		"allowed_fields": allowed_fields,
		"required_fields": required_fields,
		"allowed_colors": allowed_colors,
		"hex": {"prefix": prefix, "digits": digits, "label": label},
		"array": {"lengths": lengths, "min": minimum, "max": maximum},
	}


static func _schema_int(value: Variant) -> int:
	if typeof(value) != TYPE_INT and typeof(value) != TYPE_FLOAT:
		return -1
	var number := float(value)
	if not is_finite(number) or number != floor(number):
		return -1
	return int(number)


static func _schema_float(value: Variant) -> float:
	if typeof(value) != TYPE_INT and typeof(value) != TYPE_FLOAT:
		return NAN
	var number := float(value)
	return number if is_finite(number) else NAN


static func _schema_strings(value: Variant) -> Array:
	if typeof(value) != TYPE_ARRAY:
		return []
	var out: Array = []
	for raw in value:
		if typeof(raw) != TYPE_STRING or String(raw).is_empty():
			return []
		out.append(String(raw))
	return out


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
	var rules := schema()
	if rules.is_empty():
		return _invalid("pack_theme.invalid", "ui theme schema is unavailable")
	if not path.begins_with("res://"):
		return _invalid("pack_theme.io", "document path must use res://")
	if not FileAccess.file_exists(path):
		return _invalid("pack_theme.io", "cannot read %s" % _bounded(path))
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _invalid("pack_theme.io", "cannot open %s" % _bounded(path))
	var max_bytes := int(rules["max_bytes"])
	if file.get_length() > max_bytes:
		var size := int(file.get_length())
		file.close()
		return _invalid(
			"pack_theme.too_large",
			"document is %d bytes; the limit is %d" % [size, max_bytes]
		)
	var text := file.get_as_text()
	file.close()

	var parser := JSON.new()
	if parser.parse(text) != OK:
		return _invalid("pack_theme.invalid", "malformed JSON: %s" % parser.get_error_message())
	if typeof(parser.data) != TYPE_DICTIONARY:
		return _invalid("pack_theme.invalid", "document root must be a JSON object")
	var data: Dictionary = parser.data

	var allowed_fields: Array = rules["allowed_fields"]
	var fields: Array = data.keys()
	fields.sort()
	for raw_field in fields:
		var field := str(raw_field)
		if not allowed_fields.has(field):
			return _invalid("pack_theme.invalid", "unknown field %s" % _bounded(field))
	for required in rules["required_fields"]:
		if not data.has(required):
			return _invalid("pack_theme.invalid", "missing field %s" % required)

	var format_version := int(rules["format_version"])
	var raw_version: Variant = data["format_version"]
	if typeof(raw_version) != TYPE_INT and typeof(raw_version) != TYPE_FLOAT:
		return _invalid("pack_theme.invalid", "format_version must be an integer")
	if float(raw_version) != float(format_version):
		return _invalid(
			"pack_theme.invalid",
			"unsupported format_version %s; expected %d" % [str(raw_version), format_version]
		)

	if typeof(data["colors"]) != TYPE_DICTIONARY:
		return _invalid("pack_theme.invalid", "colors must be an object")
	var raw_colors: Dictionary = data["colors"]
	if raw_colors.is_empty():
		return _invalid("pack_theme.invalid", "colors must not be empty")
	var allowed_colors: Array = rules["allowed_colors"]
	if raw_colors.size() > allowed_colors.size():
		return _invalid(
			"pack_theme.invalid",
			"colors has %d entries; the limit is %d" % [raw_colors.size(), allowed_colors.size()]
		)

	var colors: Dictionary = {}
	var tokens: Array = raw_colors.keys()
	tokens.sort()
	for raw_token in tokens:
		var token := str(raw_token)
		if not allowed_colors.has(token):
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
## - a string must match the schema's hex prefix and digit count;
## - an array must use one of the schema's component counts, with finite
##   numbers inside its range (out of range fails);
## - anything else is a type error.
static func parse_color(value: Variant) -> Dictionary:
	var rules := schema()
	var hex: Dictionary = rules.get("hex", {})
	var array: Dictionary = rules.get("array", {})
	if typeof(value) == TYPE_STRING:
		var text := str(value)
		var prefix := str(hex.get("prefix", ""))
		var digits := int(hex.get("digits", 0))
		if (
			prefix.is_empty()
			or digits < 1
			or text.length() != prefix.length() + digits
			or not text.begins_with(prefix)
			or not text.substr(prefix.length()).is_valid_hex_number()
		):
			return {
				"ok": false,
				"error": "must be a %s hex color" % str(hex.get("label", "")),
				"color": Color.TRANSPARENT,
			}
		return {"ok": true, "error": "", "color": Color.html(text)}
	if typeof(value) == TYPE_ARRAY:
		var parts: Array = value
		var lengths: Array = array.get("lengths", [])
		if not lengths.has(parts.size()):
			return {
				"ok": false,
				"error": "color arrays need %s components" % _lengths_text(lengths),
				"color": Color.TRANSPARENT,
			}
		var minimum := float(array.get("min", 0.0))
		var maximum := float(array.get("max", 1.0))
		var channels: Array = []
		for part in parts:
			if typeof(part) != TYPE_INT and typeof(part) != TYPE_FLOAT:
				return {
					"ok": false,
					"error": "color components must be numbers",
					"color": Color.TRANSPARENT,
				}
			var number := float(part)
			if not is_finite(number) or number < minimum or number > maximum:
				return {
					"ok": false,
					"error": "color components must be within %s..%s" % [
						_number_text(minimum), _number_text(maximum)
					],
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


static func _lengths_text(lengths: Array) -> String:
	var parts := PackedStringArray()
	for length in lengths:
		parts.append(str(int(length)))
	return " or ".join(parts)


static func _number_text(value: float) -> String:
	return str(int(value)) if value == floor(value) else str(value)


## Keep a diagnostic short and on one line.
static func _bounded(text: String) -> String:
	var trimmed := text.strip_edges().replace("\n", " ").replace("\r", " ")
	var limit := int(schema().get("max_error", 0))
	if limit <= 0 or trimmed.length() <= limit:
		return trimmed
	if limit <= 3:
		return trimmed.substr(0, limit)
	return trimmed.substr(0, limit - 3) + "..."


static func _invalid(code: String, reason: String) -> Dictionary:
	return {
		"ok": false,
		"error_code": code,
		"error": _bounded(reason),
		"colors": {},
	}
