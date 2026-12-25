extends RefCounted

## Client-side application of resource-pack presentation overrides.
##
## This is the Godot half of `core_city::resource_pack`. The manifest shape,
## field validation, ID grammar, version grammar, logical-key grammar, the
## 2,048-entry cap, and the precedence rule are the same as the core loader:
## packs are ordered by ID regardless of the order they are passed in, duplicate
## IDs are rejected, and the last pack in ID order wins each logical key.
## `suppliers(key)` returns every pack that declared the key, sorted by ID.
##
## The difference is failure handling. Core discovery rejects a pack whose
## override names a file that is not a regular file (`resource.asset_missing`);
## this application layer is deliberately fail-soft. It validates the manifest
## and the logical keys, then resolves each asset independently: a `res://` path
## that Godot cannot load becomes a deterministic checker placeholder and is
## reported as missing. A broken pack therefore renders visibly instead of
## taking the UI down.
##
## Only `res://` pack roots and assets are accepted. Pack-relative override
## values are joined to the pack root; absolute paths, `..`, `.`, empty
## components, `:` and `\` are rejected with the same rules as core. Nothing is
## read outside the Godot resource filesystem, and nothing is written.
##
## `effective` here means "resolved to a real Texture2D". `all_keys()` is the
## union of every declared key, including keys that fell back to a placeholder.
##
## `voxel/tiles` is the one non-texture presentation key: it names a JSON tile
## document inside the pack. `tile_overrides()` returns its validated entries
## keyed by editor palette material id (docs/17 §10.1), including optional
## per-tile `roughness`/`emissive`. A malformed entry is rejected individually,
## so the targeted layer keeps its procedural tile.
##
## Usage:
##   var packs := preload("res://resource_packs.gd").new()
##   var status := packs.load_stack(["res://packs/alpha", "res://packs/beta"])
##   var icon := packs.resolve("icon/build")
##   var tiles := packs.tile_overrides()
##
## See `docs/06 - Modding and Resource Packs.md` §6.

const VoxelMaterials = preload("res://voxel_materials.gd")
const PackTheme = preload("res://pack_theme.gd")

const MANIFEST_FILE := "resource_pack.json"
const FORMAT_VERSION := 1
const MAX_OVERRIDES := 2048

## Sort modes for the resource-pack list, in cycle order. `default` keeps the
## loader's ID order; the rest are presentation-only reorderings of the same
## set. The list models loaded packs only, so there is no enabled-state mode.
const SORT_MODES := ["default", "name", "source", "files", "size"]
const DEFAULT_SORT := "default"

## Logical key for the optional voxel tile document.
const TILES_KEY := "voxel/tiles"
const TILE_DOC_FORMAT_VERSION := 1
const MAX_TILE_DOC_ENTRIES := 16
const MAX_TILE_DOC_BYTES := 65536

## Logical key for the optional UI theme document (docs/06 §6.5). It is a
## non-texture key: its value is a JSON document merged by `pack_theme.gd`.
const THEME_KEY := "ui/theme"

const ALLOWED_FIELDS := ["format_version", "id", "version", "namespace", "name", "overrides"]
const TILE_ALLOWED_FIELDS := ["format_version", "tiles"]
const TILE_ENTRY_FIELDS := [
	"material", "pattern", "color", "rows", "cells", "roughness", "emissive",
]

const PLACEHOLDER_SIZE := 8
const PLACEHOLDER_A := Color(0.55, 0.20, 0.55, 1.0)
const PLACEHOLDER_B := Color(0.22, 0.08, 0.22, 1.0)

var _packs: Array = []
var _effective: Dictionary = {}
var _suppliers: Dictionary = {}
var _status: Dictionary = {}
var _placeholder: Texture2D = null
var _tiles: Dictionary = {}
var _tile_rejected := 0
var _tile_error := ""
var _theme: Dictionary = {}
var _theme_sources: Dictionary = {}
var _theme_status: Dictionary = _empty_theme_status()

## Load and stack manifests from pack root directories (`res://...`).
##
## Returns a stable status dictionary:
## `{ok, error_code, error, packs, keys, effective, missing}`. On failure all
## counts are zero and every previous stack is dropped.
func load_stack(paths: Array) -> Dictionary:
	_reset()
	var loaded: Array = []
	var seen_ids: Dictionary = {}
	for raw in paths:
		if typeof(raw) != TYPE_STRING or String(raw).is_empty():
			return _fail("resource.invalid_manifest", "pack root must be a non-empty string")
		var root := String(raw)
		if not root.begins_with("res://"):
			return _fail("resource.asset_unsafe", "pack root %s must use a res:// path" % root)
		var relative := root.substr(6)
		if relative.is_empty() or _validate_relative_path(relative) != "":
			return _fail("resource.asset_unsafe", "pack root %s is not a safe res:// directory" % root)
		var manifest_path := root.path_join(MANIFEST_FILE)
		if not FileAccess.file_exists(manifest_path):
			return _fail(
				"resource.manifest_missing",
				"no %s in %s" % [MANIFEST_FILE, root],
			)
		var parsed := _load_manifest(root, manifest_path)
		if not parsed.get("ok", false):
			return _fail(String(parsed.get("error_code", "resource.invalid_manifest")), String(parsed.get("error", "")))
		var pack: Dictionary = parsed["pack"]
		var id := String(pack["id"])
		if seen_ids.has(id):
			return _fail("resource.duplicate_id", "duplicate resource pack id %s" % id)
		seen_ids[id] = true
		loaded.append(pack)

	loaded.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		return String(left["id"]) < String(right["id"])
	)

	for pack in loaded:
		var root := String(pack["root"])
		var overrides: Dictionary = pack["overrides"]
		var keys: Array = overrides.keys()
		keys.sort()
		for key in keys:
			var relative := String(overrides[key])
			var path := root.path_join(relative)
			if not _suppliers.has(key):
				_suppliers[key] = []
			_suppliers[key].append(String(pack["id"]))
			_effective[key] = {
				"pack_id": String(pack["id"]),
				"relative": relative,
				"path": path,
				"texture": null,
				"missing": true,
			}

	var missing := 0
	_tiles = {}
	_tile_rejected = 0
	_tile_error = ""
	_theme = {}
	_theme_sources = {}
	_theme_status = _empty_theme_status()
	var keys: Array = _effective.keys()
	keys.sort()
	for key in keys:
		var entry: Dictionary = _effective[key]
		if key == THEME_KEY:
			# A theme document is JSON, not a texture; it is merged below.
			entry["texture"] = null
			entry["missing"] = false
			continue
		if key == TILES_KEY:
			var loaded_tiles := _load_tiles(String(entry["path"]))
			_tiles = loaded_tiles["tiles"]
			_tile_rejected = int(loaded_tiles["rejected"])
			_tile_error = String(loaded_tiles["error_code"])
			entry["texture"] = null
			entry["missing"] = not bool(loaded_tiles["loaded"])
			if bool(entry["missing"]):
				missing += 1
			continue
		var texture := _load_texture(String(entry["path"]))
		if texture == null:
			missing += 1
			entry["texture"] = _placeholder_texture()
			entry["missing"] = true
		else:
			entry["texture"] = texture
			entry["missing"] = false

	var theme_result := PackTheme.load_for_packs(loaded)
	_theme = theme_result["colors"]
	_theme_sources = theme_result["sources"]
	_theme_status = {
		"ok": bool(theme_result["ok"]),
		"error_code": String(theme_result["error_code"]),
		"error": String(theme_result["error"]),
		"tokens": _theme.size(),
		"documents": int(theme_result["documents"]),
	}
	if _effective.has(THEME_KEY):
		_effective[THEME_KEY]["missing"] = not bool(_theme_status["ok"])
		if not bool(_theme_status["ok"]):
			missing += 1

	_packs = loaded
	_status = {
		"ok": true,
		"error_code": "",
		"error": "",
		"packs": _packs.size(),
		"keys": _effective.size(),
		"effective": _effective.size() - missing,
		"missing": missing,
		"tiles": _tiles.size(),
		"tiles_rejected": _tile_rejected,
		"tile_error": _tile_error,
		"theme": _theme.size(),
		"theme_error": String(_theme_status["error_code"]),
	}
	return _status.duplicate(true)

## Return the texture for `key`, or a checker placeholder for an unknown or
## missing key. The placeholder is deterministic and shared per instance.
func resolve(key: String) -> Texture2D:
	if _effective.has(key):
		var texture: Texture2D = _effective[key]["texture"]
		if texture != null:
			return texture
	return _placeholder_texture()

## Validated voxel tile overrides for the last stack, keyed by integer editor
## palette material id. Deep-copied so a caller cannot mutate loader state.
func tile_overrides() -> Dictionary:
	return _tiles.duplicate(true)

## Tile-document status from the last stack load.
func tile_status() -> Dictionary:
	return {
		"tiles": _tiles.size(),
		"rejected": _tile_rejected,
		"error_code": _tile_error,
	}

## Merged, validated UI theme overrides for the last stack, keyed by the
## `UiTheme` design token names from `pack_theme.gd`. Empty when no pack
## declares `ui/theme` or when a document was rejected (fail closed).
func theme_overrides() -> Dictionary:
	return _theme.duplicate(true)

## Pack IDs that supplied each merged theme token.
func theme_sources() -> Dictionary:
	return _theme_sources.duplicate(true)

## Theme-document status from the last stack load:
## `{ok, error_code, error, tokens, documents}`.
func theme_status() -> Dictionary:
	return _theme_status.duplicate(true)

static func _empty_theme_status() -> Dictionary:
	return {
		"ok": true,
		"error_code": "",
		"error": "",
		"tokens": 0,
		"documents": 0,
	}

## True when `key` is declared but its asset could not be loaded. Unknown keys
## are also reported missing because they resolve to the placeholder.
func is_missing(key: String) -> bool:
	if _effective.has(key):
		return bool(_effective[key]["missing"])
	return true

## Sorted IDs of every key that resolved to a real texture.
func effective_keys() -> Array:
	var keys: Array = []
	for key in _effective:
		if not bool(_effective[key]["missing"]):
			keys.append(key)
	keys.sort()
	return keys

## Sorted union of every declared key, including placeholder fallbacks.
func all_keys() -> Array:
	var keys: Array = _effective.keys()
	keys.sort()
	return keys

## Sorted pack IDs that declared `key`; empty for an unknown key.
func suppliers(key: String) -> Array:
	if not _suppliers.has(key):
		return []
	return _suppliers[key].duplicate()

## Sorted IDs of the loaded packs.
func pack_ids() -> Array:
	var ids: Array = []
	for pack in _packs:
		ids.append(String(pack["id"]))
	return ids

## Display rows for the loaded packs, in loader (ID) order.
##
## Each row is a copy of the manifest summary plus the declared override count,
## its sorted logical keys, and the summed byte size of the override files that
## exist on disk (missing assets count zero and are already reported by
## `status()`). Nothing here reads outside the validated pack root or writes.
func pack_sort_rows() -> Array:
	var rows: Array = []
	for pack in _packs:
		var overrides: Dictionary = pack["overrides"]
		var keys: Array = overrides.keys()
		keys.sort()
		var bytes := 0
		for key in keys:
			var path := String(pack["root"]).path_join(String(overrides[key]))
			if not FileAccess.file_exists(path):
				continue
			var file := FileAccess.open(path, FileAccess.READ)
			if file != null:
				bytes += file.get_length()
				file.close()
		rows.append({
			"id": String(pack["id"]),
			"name": String(pack["name"]),
			"version": String(pack["version"]),
			"namespace": String(pack["namespace"]),
			"root": String(pack["root"]),
			"files": keys.size(),
			"size": bytes,
			"keys": keys,
		})
	return rows

## Pack IDs in the active display order. `default` is exactly `pack_ids()`.
func sorted_pack_ids(mode: String = DEFAULT_SORT) -> Array:
	var ids: Array = []
	for row in sorted_pack_rows(mode):
		ids.append(String(row["id"]))
	return ids

## Display rows in the active sort order. This is the one order shared by the
## list and any copy/export surface built on it.
func sorted_pack_rows(mode: String = DEFAULT_SORT) -> Array:
	return sort_pack_rows(pack_sort_rows(), mode)

## Copy of the last `load_stack` status.
func status() -> Dictionary:
	return _status.duplicate(true)

## Read-only copy of the loaded pack models in ID order. Used by the preview
## list and the TSV export; mutating the copy never changes loader state.
func pack_models() -> Array:
	var out: Array = []
	for pack in _packs:
		out.append((pack as Dictionary).duplicate(true))
	return out

## Display shorthand used by the preview: `icon/build` -> `icon:build`.
static func display_key(key: String) -> String:
	return key.replace("/", ":")

## i18n key for one sort mode's short label (shared by the sort indicator).
static func sort_label_key(mode: String) -> String:
	return "base.ui.resource_packs.sort." + sanitize_sort_mode(mode)

## Unknown or non-string modes fall back to `default`.
static func sanitize_sort_mode(mode) -> String:
	var value := str(mode)
	return value if SORT_MODES.has(value) else DEFAULT_SORT

## Next mode in the fixed cycle, wrapping back to `default`.
static func next_sort_mode(mode: String) -> String:
	var index := SORT_MODES.find(sanitize_sort_mode(mode))
	return str(SORT_MODES[(index + 1) % SORT_MODES.size()])

## Reorder display rows without changing the set. `default` returns the exact
## loader order. Name compares case-insensitively ascending, Source compares the
## namespace ascending, and Files/Size compare descending. Every mode finishes
## on pack ID then name, so equal primary keys never depend on input order.
static func sort_pack_rows(rows: Array, mode: String) -> Array:
	var result: Array = rows.duplicate(true)
	var active := sanitize_sort_mode(mode)
	if active == DEFAULT_SORT:
		return result
	result.sort_custom(func(left, right): return _sort_row_less(left, right, active))
	return result

static func _sort_row_less(left, right, mode: String) -> bool:
	var a: Dictionary = left
	var b: Dictionary = right
	var primary := 0
	match mode:
		"name":
			primary = _compare_text(
				str(a.get("name", "")).to_lower(),
				str(b.get("name", "")).to_lower(),
			)
		"source":
			primary = _compare_text(
				str(a.get("namespace", "")),
				str(b.get("namespace", "")),
			)
		"files":
			primary = int(b.get("files", 0)) - int(a.get("files", 0))
		"size":
			primary = int(b.get("size", 0)) - int(a.get("size", 0))
	if primary != 0:
		return primary < 0
	var by_id := _compare_text(str(a.get("id", "")), str(b.get("id", "")))
	if by_id != 0:
		return by_id < 0
	return _compare_text(str(a.get("name", "")), str(b.get("name", ""))) < 0

static func _compare_text(a: String, b: String) -> int:
	if a == b:
		return 0
	return -1 if a < b else 1

func _reset() -> void:
	_packs = []
	_effective = {}
	_suppliers = {}
	_tiles = {}
	_tile_rejected = 0
	_tile_error = ""
	_theme = {}
	_theme_sources = {}
	_theme_status = _empty_theme_status()
	_status = {
		"ok": false,
		"error_code": "",
		"error": "",
		"packs": 0,
		"keys": 0,
		"effective": 0,
		"missing": 0,
		"tiles": 0,
		"tiles_rejected": 0,
		"tile_error": "",
		"theme": 0,
		"theme_error": "",
	}

func _fail(code: String, message: String) -> Dictionary:
	_reset()
	_status["error_code"] = code
	_status["error"] = message
	return _status.duplicate(true)

func _load_manifest(root: String, manifest_path: String) -> Dictionary:
	var file := FileAccess.open(manifest_path, FileAccess.READ)
	if file == null:
		return {
			"ok": false,
			"error_code": "resource.io",
			"error": "cannot read %s" % manifest_path,
		}
	var text := file.get_as_text()
	file.close()

	var parser := JSON.new()
	if parser.parse(text) != OK:
		return {
			"ok": false,
			"error_code": "resource.invalid_manifest",
			"error": "malformed JSON in %s: %s" % [manifest_path, parser.get_error_message()],
		}
	if typeof(parser.data) != TYPE_DICTIONARY:
		return _invalid(root, "manifest root must be a JSON object")
	var data: Dictionary = parser.data

	for field in data.keys():
		if not ALLOWED_FIELDS.has(String(field)):
			return _invalid(root, "unknown field %s" % String(field))

	for required in ["format_version", "id", "version", "namespace", "name", "overrides"]:
		if not data.has(required):
			return _invalid(root, "missing field %s" % required)

	var format_version: Variant = data["format_version"]
	if typeof(format_version) != TYPE_INT and typeof(format_version) != TYPE_FLOAT:
		return _invalid(root, "format_version must be an integer")
	if float(format_version) != float(FORMAT_VERSION):
		return _invalid(root, "unsupported format_version %s; expected %d" % [str(format_version), FORMAT_VERSION])

	for field in ["id", "version", "namespace", "name"]:
		if typeof(data[field]) != TYPE_STRING:
			return _invalid(root, "%s must be a string" % field)

	var id := String(data["id"])
	var version := String(data["version"])
	var pack_namespace := String(data["namespace"])
	var name := String(data["name"])
	if not _is_valid_mod_id(id):
		return _invalid(root, "pack id %s must match ^[a-z0-9_]+(:[a-z0-9_]+)?$" % id)
	if not _is_valid_mod_id(pack_namespace) or pack_namespace.contains(":"):
		return _invalid(root, "namespace %s must be a bare namespace matching ^[a-z0-9_]+$" % pack_namespace)
	if pack_namespace != _namespace_of(id):
		return _invalid(root, "declared namespace %s does not match pack id namespace %s" % [pack_namespace, _namespace_of(id)])
	if not _is_semver_like(version):
		return _invalid(root, "version %s must be semver-like (MAJOR.MINOR.PATCH with an optional suffix)" % version)
	if name.strip_edges().is_empty():
		return _invalid(root, "name must not be empty")

	if typeof(data["overrides"]) != TYPE_DICTIONARY:
		return _invalid(root, "overrides must be an object")
	var raw_overrides: Dictionary = data["overrides"]
	if raw_overrides.is_empty():
		return _invalid(root, "overrides must not be empty")
	if raw_overrides.size() > MAX_OVERRIDES:
		return _invalid(root, "overrides has %d entries; the limit is %d" % [raw_overrides.size(), MAX_OVERRIDES])

	var overrides: Dictionary = {}
	var keys: Array = raw_overrides.keys()
	keys.sort()
	for key_value in keys:
		var key := String(key_value)
		var key_error := _validate_relative_path(key)
		if key_error != "":
			return _invalid(root, "override key %s %s" % [key, key_error])
		if typeof(raw_overrides[key_value]) != TYPE_STRING:
			return _invalid(root, "override %s must map to a string path" % key)
		var relative := String(raw_overrides[key_value])
		var path_error := _validate_relative_path(relative)
		if path_error != "":
			return {
				"ok": false,
				"error_code": "resource.asset_unsafe",
				"error": "resource pack %s override %s path %s %s" % [id, key, relative, path_error],
			}
		overrides[key] = relative

	return {
		"ok": true,
		"pack": {
			"id": id,
			"version": version,
			"namespace": pack_namespace,
			"name": name,
			"root": root,
			"overrides": overrides,
		},
	}

func _invalid(root: String, reason: String) -> Dictionary:
	return {
		"ok": false,
		"error_code": "resource.invalid_manifest",
		"error": "invalid resource pack manifest %s: %s" % [root, reason],
	}

func _load_texture(path: String) -> Texture2D:
	if not path.begins_with("res://"):
		return null
	if not ResourceLoader.exists(path):
		return null
	var resource: Resource = load(path)
	if resource is Texture2D:
		return resource
	return null

## Read and validate a `voxel/tiles` document. The path was already validated
## by the manifest override rules (relative, no traversal, joined to a
## `res://` pack root), so this only reads the resolved file.
##
## Returns `{ok, loaded, tiles, rejected, error_code, error}`. A malformed
## document loads no entries; a malformed entry is skipped and counted, leaving
## the rest of the document usable.
func _load_tiles(path: String) -> Dictionary:
	var result := {
		"ok": false,
		"loaded": false,
		"tiles": {},
		"rejected": 0,
		"error_code": "",
		"error": "",
	}
	if not path.begins_with("res://") or not FileAccess.file_exists(path):
		result["error_code"] = "resource.tile_io"
		result["error"] = "cannot read tile document %s" % path
		return result
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		result["error_code"] = "resource.tile_io"
		result["error"] = "cannot open tile document %s" % path
		return result
	var text := file.get_as_text()
	file.close()
	if text.length() > MAX_TILE_DOC_BYTES:
		result["error_code"] = "resource.tile_too_large"
		result["error"] = "tile document %s is %d bytes; the limit is %d" % [
			path, text.length(), MAX_TILE_DOC_BYTES]
		return result
	var parser := JSON.new()
	if parser.parse(text) != OK:
		result["error_code"] = "resource.tile_invalid"
		result["error"] = "malformed JSON in %s: %s" % [path, parser.get_error_message()]
		return result
	if typeof(parser.data) != TYPE_DICTIONARY:
		result["error_code"] = "resource.tile_invalid"
		result["error"] = "tile document %s must be a JSON object" % path
		return result
	var data: Dictionary = parser.data
	for field in data.keys():
		if not TILE_ALLOWED_FIELDS.has(String(field)):
			result["error_code"] = "resource.tile_invalid"
			result["error"] = "tile document %s has unknown field %s" % [path, String(field)]
			return result
	var raw_version: Variant = data.get("format_version", null)
	if typeof(raw_version) != TYPE_INT and typeof(raw_version) != TYPE_FLOAT:
		result["error_code"] = "resource.tile_invalid"
		result["error"] = "tile document %s must use format_version %d" % [
			path, TILE_DOC_FORMAT_VERSION]
		return result
	if int(raw_version) != TILE_DOC_FORMAT_VERSION or float(raw_version) != float(int(raw_version)):
		result["error_code"] = "resource.tile_invalid"
		result["error"] = "tile document %s must use format_version %d" % [
			path, TILE_DOC_FORMAT_VERSION]
		return result
	var raw: Variant = data.get("tiles", null)
	if typeof(raw) != TYPE_ARRAY:
		result["error_code"] = "resource.tile_invalid"
		result["error"] = "tile document %s needs a tiles array" % path
		return result
	var entries: Array = raw
	if entries.size() > MAX_TILE_DOC_ENTRIES:
		result["error_code"] = "resource.tile_too_many"
		result["error"] = "tile document %s has %d entries; the limit is %d" % [
			path, entries.size(), MAX_TILE_DOC_ENTRIES]
		return result

	result["loaded"] = true
	var tiles: Dictionary = {}
	var rejected := 0
	var first_code := ""
	var first_error := ""
	for index in entries.size():
		var entry: Variant = entries[index]
		var code := ""
		var material_id := -1
		if typeof(entry) != TYPE_DICTIONARY:
			code = VoxelMaterials.ERR_INVALID_SPEC
		else:
			var spec: Dictionary = entry
			for field in spec.keys():
				if not TILE_ENTRY_FIELDS.has(String(field)):
					code = VoxelMaterials.ERR_INVALID_SPEC
					break
			if code.is_empty():
				var raw_material: Variant = spec.get("material", null)
				if typeof(raw_material) != TYPE_INT and typeof(raw_material) != TYPE_FLOAT:
					code = VoxelMaterials.ERR_UNKNOWN_MATERIAL
				elif float(raw_material) != floor(float(raw_material)):
					code = VoxelMaterials.ERR_UNKNOWN_MATERIAL
				else:
					material_id = int(raw_material)
					code = VoxelMaterials.tile_override_error(material_id, spec)
			if code.is_empty() and tiles.has(material_id):
				code = "resource.tile_duplicate"
		if code.is_empty():
			var accepted: Dictionary = entry
			tiles[material_id] = accepted.duplicate(true)
			continue
		rejected += 1
		if first_code.is_empty():
			first_code = code
			first_error = "tile entry %d in %s rejected: %s" % [index, path, code]

	result["ok"] = rejected == 0
	result["tiles"] = tiles
	result["rejected"] = rejected
	result["error_code"] = first_code
	result["error"] = first_error
	return result

func _placeholder_texture() -> Texture2D:
	if _placeholder != null:
		return _placeholder
	var image := Image.create(PLACEHOLDER_SIZE, PLACEHOLDER_SIZE, false, Image.FORMAT_RGBA8)
	for y in PLACEHOLDER_SIZE:
		for x in PLACEHOLDER_SIZE:
			var even := ((x / 2) + (y / 2)) % 2 == 0
			image.set_pixel(x, y, PLACEHOLDER_A if even else PLACEHOLDER_B)
	var texture: Texture2D = ImageTexture.create_from_image(image)
	if texture == null:
		var fallback := PlaceholderTexture2D.new()
		fallback.size = Vector2(PLACEHOLDER_SIZE, PLACEHOLDER_SIZE)
		texture = fallback
	_placeholder = texture
	return _placeholder

static func _namespace_of(id: String) -> String:
	var index := id.find(":")
	return id if index < 0 else id.substr(0, index)

static func _is_valid_mod_id(value: String) -> bool:
	var parts := value.split(":", true, 1)
	if parts.is_empty() or parts.size() > 2:
		return false
	for part in parts:
		if part.is_empty():
			return false
		for index in part.length():
			var code := part.unicode_at(index)
			if not _is_ascii_lower(code) and not _is_ascii_digit(code) and code != 95:
				return false
	return true

static func _is_semver_like(version: String) -> bool:
	if version.is_empty():
		return false
	var core := version
	var suffix := ""
	var split := -1
	for index in version.length():
		var code := version.unicode_at(index)
		if code == 45 or code == 43:
			split = index
			break
	if split >= 0:
		core = version.substr(0, split)
		suffix = version.substr(split + 1)
	var parts := core.split(".", true)
	if parts.size() != 3:
		return false
	for part in parts:
		if part.is_empty():
			return false
		for index in part.length():
			if not _is_ascii_digit(part.unicode_at(index)):
				return false
	if split < 0:
		return true
	if suffix.is_empty() or suffix.begins_with(".") or suffix.ends_with(".") or suffix.contains(".."):
		return false
	for index in suffix.length():
		var code := suffix.unicode_at(index)
		if not _is_ascii_digit(code) and not _is_ascii_lower(code) and not _is_ascii_upper(code) and code != 46 and code != 45 and code != 43:
			return false
	return true

static func _validate_relative_path(value: String) -> String:
	if value.is_empty():
		return "must not be empty"
	if value.begins_with("/"):
		return "must be relative"
	if value.contains("\\"):
		return "must use '/' separators"
	if value.contains(":"):
		return "must not contain ':'"
	for component in value.split("/", true):
		if component.is_empty():
			return "must not contain empty components"
		if component == "." or component == "..":
			return "must not contain '.' or '..' components"
		if not _is_asset_component(component):
			return "must use ASCII letters, digits, '_', '-', and '.'"
	return ""

static func _is_asset_component(component: String) -> bool:
	if component.is_empty():
		return false
	var first := component.unicode_at(0)
	if not _is_ascii_alnum(first) and first != 95 and first != 45:
		return false
	for index in range(1, component.length()):
		var code := component.unicode_at(index)
		if not _is_ascii_alnum(code) and code != 95 and code != 45 and code != 46:
			return false
	return true

static func _is_ascii_lower(code: int) -> bool:
	return code >= 97 and code <= 122

static func _is_ascii_upper(code: int) -> bool:
	return code >= 65 and code <= 90

static func _is_ascii_digit(code: int) -> bool:
	return code >= 48 and code <= 57

static func _is_ascii_alnum(code: int) -> bool:
	return _is_ascii_lower(code) or _is_ascii_upper(code) or _is_ascii_digit(code)


# --- Copy / Export TSV ------------------------------------------------------
#
# Read-only presentation over every modeled resource-pack row: one row per
# loaded pack in ID order. Selection, scroll, and the order the caller passed
# roots in never filter or reorder the table. Nothing here writes a pack or
# changes the loaded stack - the only write is the explicit atomic TSV export.
#
# Missing values render `NOT_AVAILABLE` plus a localized Missing reason instead
# of a fabricated value.

const NOT_AVAILABLE := "—"
const EXPORT_DIR := "user://exports"
const EXPORT_FILENAME := "resource_packs.tsv"
const MAX_EXPORT_ROWS := 1024
const MAX_EXPORT_BYTES := 1048576
## Bounded a11y names/descriptions, including after pseudo expansion.
const A11Y_MAX := 120

static var _export_dir := ""
static var _export_max_rows := MAX_EXPORT_ROWS
static var _export_max_bytes := MAX_EXPORT_BYTES
static var _last_copied_text := ""
static var _last_exported_text := ""
static var _last_export_path := ""
static var _last_copy_result: Dictionary = {}
static var _last_export_result: Dictionary = {}


static func _t(i18n, key: String, fallback: String, values: Dictionary = {}) -> String:
	if i18n != null and i18n.has_method("t"):
		return str(i18n.t(key, values))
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


## One `{mark} [Missing: {reason}]` cell.
static func missing_cell(i18n, reason_key: String, reason_fallback: String) -> String:
	return _t(
		i18n,
		"base.ui.resource_packs.export.missing_cell",
		"{mark} [Missing: {reason}]",
		{
			"mark": NOT_AVAILABLE,
			"reason": _t(i18n, reason_key, reason_fallback),
		}
	)


## Fold control characters so a summary stays one comment line.
static func export_header_safe(value: String) -> String:
	return value.replace("\t", " ").replace("\r", " ").replace("\n", " ").strip_edges()


## Localized header row. The column set is fixed and independent of the stack.
static func export_columns(i18n) -> Array:
	return [
		_t(i18n, "base.ui.resource_packs.export.column.id", "ID"),
		_t(i18n, "base.ui.resource_packs.export.column.name", "Name"),
		_t(i18n, "base.ui.resource_packs.export.column.version", "Version"),
		_t(i18n, "base.ui.resource_packs.export.column.namespace", "Namespace"),
		_t(i18n, "base.ui.resource_packs.export.column.source", "Source"),
		_t(i18n, "base.ui.resource_packs.export.column.root", "Root"),
		_t(i18n, "base.ui.resource_packs.export.column.overrides", "Overrides"),
		_t(i18n, "base.ui.resource_packs.export.column.wins", "Wins"),
		_t(i18n, "base.ui.resource_packs.export.column.missing", "Missing"),
		_t(i18n, "base.ui.resource_packs.export.column.bytes", "Bytes"),
		_t(i18n, "base.ui.resource_packs.export.column.state", "State"),
		_t(i18n, "base.ui.resource_packs.export.column.reason", "Reason"),
	]


func _enabled_set(enabled_ids) -> Dictionary:
	var provided: Array = []
	if enabled_ids is Array:
		provided = enabled_ids
	elif enabled_ids is PackedStringArray:
		for raw in enabled_ids:
			provided.append(raw)
	var out := {}
	if provided.is_empty():
		# No selection was passed: the whole loaded stack is applied, so every
		# loaded pack is enabled. This is the only state the preview can be in.
		for pack in _packs:
			out[String(pack["id"])] = true
		return out
	for raw in provided:
		out[str(raw)] = true
	return out


func _scalar_cell(i18n, value: String, reason_key: String, reason_fallback: String) -> String:
	var trimmed := value.strip_edges()
	if trimmed.is_empty():
		return missing_cell(i18n, reason_key, reason_fallback)
	return trimmed


func _pack_export_row(i18n, pack: Dictionary, enabled: Dictionary) -> Array:
	var id := String(pack.get("id", "")).strip_edges()
	var root := String(pack.get("root", "")).strip_edges()
	var overrides: Dictionary = pack.get("overrides", {})
	var wins := 0
	var missing := 0
	var effective_keys: Array = _effective.keys()
	effective_keys.sort()
	for key in effective_keys:
		var entry: Dictionary = _effective[key]
		if String(entry.get("pack_id", "")) != id:
			continue
		wins += 1
		if bool(entry.get("missing", false)):
			missing += 1

	var readable := 0
	var unreadable := 0
	var bytes := 0
	var override_keys: Array = overrides.keys()
	override_keys.sort()
	for key in override_keys:
		var path := root.path_join(String(overrides[key]))
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null:
			unreadable += 1
			continue
		bytes += int(file.get_length())
		file.close()
		readable += 1

	var reasons: Array = []
	var absent := maxi(missing, unreadable)
	if absent > 0:
		reasons.append(_t(
			i18n,
			"base.ui.resource_packs.export.reason.missing_assets",
			"{count} missing assets",
			{"count": _number_text(i18n, absent)}
		))
	if overrides.has(TILES_KEY) and not _tile_error.is_empty():
		reasons.append(_t(
			i18n,
			"base.ui.resource_packs.export.reason.tiles",
			"Tile document rejected: {code}",
			{"code": _tile_error}
		))

	var bytes_cell := _number_text(i18n, bytes)
	if readable == 0 and not override_keys.is_empty():
		bytes_cell = missing_cell(
			i18n,
			"base.ui.resource_packs.export.reason.no_files",
			"No readable files"
		)

	return [
		id,
		_scalar_cell(
			i18n, String(pack.get("name", "")),
			"base.ui.resource_packs.export.reason.no_name", "No name"
		),
		_scalar_cell(
			i18n, String(pack.get("version", "")),
			"base.ui.resource_packs.export.reason.no_version", "No version"
		),
		_scalar_cell(
			i18n, String(pack.get("namespace", "")),
			"base.ui.resource_packs.export.reason.no_namespace", "No namespace"
		),
		_t(i18n, "base.ui.resource_packs.export.source.pack", "Resource pack"),
		_scalar_cell(
			i18n, root,
			"base.ui.resource_packs.export.reason.no_root", "No root"
		),
		_number_text(i18n, override_keys.size()),
		_number_text(i18n, wins),
		_number_text(i18n, missing),
		bytes_cell,
		_t(
			i18n,
			"base.ui.resource_packs.export.state.enabled" if enabled.has(id)
			else "base.ui.resource_packs.export.state.disabled",
			"Enabled" if enabled.has(id) else "Disabled"
		),
		" · ".join(PackedStringArray(reasons)),
	]


## Every modeled row. `enabled_ids` marks the local selection; an empty list
## means the whole loaded stack is enabled. `order_ids` is an optional
## presentation order (the UI's active sort): listed IDs come first in that
## sequence, and any remaining pack follows in ID order, so the table always
## carries the full set. Payload order, selection, and scroll never reach it.
func export_rows(i18n, enabled_ids := [], order_ids := []) -> Array:
	var packs: Array = _packs.duplicate()
	packs.sort_custom(func(left: Dictionary, right: Dictionary) -> bool:
		return String(left["id"]) < String(right["id"])
	)
	var ordered: Array = []
	var requested: Array = []
	var raw_order: Variant = order_ids
	if raw_order is Array or raw_order is PackedStringArray:
		for raw in raw_order:
			requested.append(str(raw))
	if not requested.is_empty():
		var by_id := {}
		for pack in packs:
			by_id[String(pack["id"])] = pack
		for id in requested:
			if by_id.has(id):
				ordered.append(by_id[id])
				by_id.erase(id)
		for pack in packs:
			if by_id.has(String(pack["id"])):
				ordered.append(pack)
	else:
		ordered = packs
	var enabled := _enabled_set(enabled_ids)
	var rows: Array = []
	for pack in ordered:
		rows.append(_pack_export_row(i18n, pack, enabled))
	return rows


func export_summary(i18n) -> String:
	return _t(
		i18n,
		"base.ui.resource_packs.export.summary",
		"Resource packs — {packs} packs · {effective} effective · {missing} missing",
		{
			"packs": _number_text(i18n, _packs.size()),
			"effective": _number_text(i18n, int(_status.get("effective", 0))),
			"missing": _number_text(i18n, int(_status.get("missing", 0))),
		}
	)


## Summary comment plus localized header and every modeled row, LF endings,
## trailing newline. Empty when the stack has no modeled packs.
func build_export_text(i18n, enabled_ids := [], order_ids := []) -> String:
	var columns := export_columns(i18n)
	var rows := export_rows(i18n, enabled_ids, order_ids)
	if columns.is_empty() or rows.is_empty():
		return ""
	var summary := export_header_safe(export_summary(i18n))
	return "# " + summary + "\n" + format_tsv(columns, rows) + "\n"


func export_text(i18n, enabled_ids := [], order_ids := []) -> String:
	return build_export_text(i18n, enabled_ids, order_ids)


## Test hook: override the export directory; empty restores `user://exports`.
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
## refused clipboard reports an honest unavailable status.
func copy_export(
	i18n,
	clipboard_seam := Callable(),
	enabled_ids := [],
	order_ids := []
) -> Dictionary:
	var rows := export_rows(i18n, enabled_ids, order_ids)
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
	var text := build_export_text(i18n, enabled_ids, order_ids)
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
## `failed` (`mkdir_failed` / `open_failed` / `write_failed` / `rename_failed`).
func export_tsv(
	i18n,
	path := "",
	enabled_ids := [],
	order_ids := []
) -> Dictionary:
	var rows := export_rows(i18n, enabled_ids, order_ids)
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
	var content := build_export_text(i18n, enabled_ids, order_ids)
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
				"base.ui.resource_packs.export.copied",
				"Copied {rows} resource-pack rows.",
				{"rows": rows}
			)
		"unavailable":
			return _t(
				i18n,
				"base.ui.resource_packs.export.copy_unavailable",
				"Clipboard unavailable; {rows} resource-pack rows recorded.",
				{"rows": rows}
			)
	return _t(
		i18n,
		"base.ui.resource_packs.export.copy_empty",
		"No resource packs to copy."
	)


## Localized, bounded status copy for an Export result.
static func export_status_text(i18n, result: Dictionary) -> String:
	var rows := _number_text(i18n, int(result.get("rows", 0)))
	match str(result.get("status", "")):
		"exported":
			return _t(
				i18n,
				"base.ui.resource_packs.export.exported",
				"Exported {rows} resource-pack rows to {file}.",
				{
					"rows": rows,
					"file": str(result.get("path", "")).get_file(),
				}
			)
		"too_large":
			return _t(
				i18n,
				"base.ui.resource_packs.export.export_too_large",
				"Resource packs too large to export."
			)
		"failed":
			return _t(
				i18n,
				"base.ui.resource_packs.export.export_failed",
				"Export failed: {reason}.",
				{"reason": str(result.get("reason", ""))}
			)
	return _t(
		i18n,
		"base.ui.resource_packs.export.export_empty",
		"No resource packs to export."
	)


static func _bounded_a11y(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.length() <= A11Y_MAX:
		return trimmed
	return trimmed.substr(0, A11Y_MAX - 1) + "…"


## Bounded a11y name/description for the Copy and Export actions.
static func action_a11y(i18n) -> Dictionary:
	return {
		"copy": {
			"name": _bounded_a11y(_t(
				i18n,
				"base.ui.resource_packs.export.a11y.copy",
				"Copy resource packs as TSV."
			)),
			"description": _bounded_a11y(_t(
				i18n,
				"base.ui.resource_packs.export.a11y.copy_desc",
				"Copies every resource-pack row as TSV text."
			)),
		},
		"export": {
			"name": _bounded_a11y(_t(
				i18n,
				"base.ui.resource_packs.export.a11y.export",
				"Export resource packs as TSV."
			)),
			"description": _bounded_a11y(_t(
				i18n,
				"base.ui.resource_packs.export.a11y.export_desc",
				"Writes every resource-pack row to a TSV file."
			)),
		},
	}
