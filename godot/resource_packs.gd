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
## keyed by editor palette material id (docs/17 §10.1). A malformed entry is
## rejected individually, so the targeted layer keeps its procedural tile.
##
## Usage:
##   var packs := preload("res://resource_packs.gd").new()
##   var status := packs.load_stack(["res://packs/alpha", "res://packs/beta"])
##   var icon := packs.resolve("icon/build")
##   var tiles := packs.tile_overrides()
##
## See `docs/06 - Modding and Resource Packs.md` §6.

const VoxelMaterials = preload("res://voxel_materials.gd")

const MANIFEST_FILE := "resource_pack.json"
const FORMAT_VERSION := 1
const MAX_OVERRIDES := 2048

## Logical key for the optional voxel tile document.
const TILES_KEY := "voxel/tiles"
const TILE_DOC_FORMAT_VERSION := 1
const MAX_TILE_DOC_ENTRIES := 16
const MAX_TILE_DOC_BYTES := 65536

const ALLOWED_FIELDS := ["format_version", "id", "version", "namespace", "name", "overrides"]
const TILE_ALLOWED_FIELDS := ["format_version", "tiles"]
const TILE_ENTRY_FIELDS := ["material", "pattern", "color", "rows", "cells"]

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
	var keys: Array = _effective.keys()
	keys.sort()
	for key in keys:
		var entry: Dictionary = _effective[key]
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

## Copy of the last `load_stack` status.
func status() -> Dictionary:
	return _status.duplicate(true)

## Display shorthand used by the preview: `icon/build` -> `icon:build`.
static func display_key(key: String) -> String:
	return key.replace("/", ":")

func _reset() -> void:
	_packs = []
	_effective = {}
	_suppliers = {}
	_tiles = {}
	_tile_rejected = 0
	_tile_error = ""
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
