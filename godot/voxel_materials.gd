extends RefCounted

## Procedural voxel material atlas (docs/03 §6, docs/101).
##
## Five 16x16 RGBA8 tiles, one per editor palette material, built in code so no
## binary art asset is committed. Each tile is the material's palette colour
## with an authored pattern (timber boards, stone courses, roof shingles, a
## glass pane, a door leaf) plus a fixed-seed, zero-sum grain. The pattern field
## is normalised to mean 1 and every grain channel has exactly as many
## `+amplitude` texels as `-amplitude` ones, so the tile average equals the flat
## colour: a nearest-filtered surface keeps the shipped palette tone while
## reading as a distinct material. `ColorMode` owns the palette itself; this
## file only lays it out as a `Texture2DArray`.
##
## Resource packs may override a palette tile with a data-only spec (docs/17
## §10.1). `build_texture_array(mode, overrides)` validates each entry, uses a
## valid override for that layer, and keeps the procedural tile for every
## missing, unknown, or malformed entry. Optional `roughness`/`emissive`
## fields never touch tile pixels; `tile_shader_parameters` and
## `apply_shader_parameters` bind them to the surface shader's per-layer
## uniforms with default values when absent.
##
## Pure static: no scene, node, display, or file dependency. The editor builds
## one array at load and shares it across every chunk material.

const ColorMode = preload("res://color_mode.gd")

## Same ids and order as `godot/color_mode.gd`. Layer index is the position in
## this list, so id 1 is layer 0 and id 5 is layer 4.
const MATERIAL_IDS := [1, 2, 3, 4, 5]
## Authored pattern per palette material: timber boards, stone courses, roof
## shingles, a glass pane, and a door leaf. Each entry is a `TILE_PATTERNS`
## name; a resource-pack override may name any pattern instead.
const MATERIAL_PATTERNS := {
	1: "planks",
	2: "bricks",
	3: "shingles",
	4: "glass",
	5: "door",
}
const TILE_SIZE := 16
## Closed set of named tile patterns. `rows`/`cells` are the deterministic
## string alternative to a named pattern.
const TILE_PATTERNS := [
	"solid", "checker", "noise", "bricks", "planks", "shingles", "glass", "door",
]
const HEX_DIGITS := "0123456789abcdef"
## `rows`/`cells` characters map `0..f` to this fraction of the base colour,
## so a zero texel stays visible instead of collapsing to black.
const TILE_SHADE_MIN := 0.25
const TILE_ENTRY_FIELDS := [
	"material", "pattern", "color", "rows", "cells", "roughness", "emissive",
]
## Optional per-tile material fields. `roughness` is a finite number in
## `0.0..=1.0`; `emissive` is `{color: [r, g, b], energy: 0.0..=8.0}` with the
## same RGB range as `color`. Absent fields keep the shipped look exactly:
## roughness 1.0 and no emission.
const DEFAULT_ROUGHNESS := 1.0
const MAX_EMISSIVE_ENERGY := 8.0
const EMISSIVE_FIELDS := ["color", "energy"]
## Stable rejection codes shared by the loader and the renderer.
const ERR_UNKNOWN_MATERIAL := "voxel.tile_unknown_material"
const ERR_INVALID_COLOR := "voxel.tile_invalid_color"
const ERR_INVALID_PATTERN := "voxel.tile_invalid_pattern"
const ERR_INVALID_SPEC := "voxel.tile_invalid_spec"
const ERR_INVALID_ROUGHNESS := "voxel.tile_invalid_roughness"
const ERR_INVALID_EMISSIVE := "voxel.tile_invalid_emissive"
## Per-texel grain. Small enough that no channel of any palette colour clamps
## at 0 or 1, and the exact zero sum keeps the tile mean equal to the base.
const GRAIN_AMPLITUDE := 0.035
## Fixed seed for the balanced sign pattern; never random at runtime.
const GRAIN_SEED := 0x5EED4A7

## Three balanced sign maps, one per channel, flattened as
## `channel * TILE_SIZE * TILE_SIZE + texel`. Built once per process.
static var _grain_signs: PackedFloat32Array = PackedFloat32Array()


## Number of tiles in the array; currently one per palette material.
static func tile_count() -> int:
	return MATERIAL_IDS.size()


## Array layer for a palette material id. Unknown ids return -1 so a caller can
## reject a tile instead of silently sampling layer 0.
static func layer_for(material_id: int) -> int:
	return MATERIAL_IDS.find(material_id)


## Flat palette colour the tile averages back to. Delegates to `ColorMode` so
## the atlas and the UI accent palette cannot drift apart.
static func tile_base_color(material_id: int, mode: String = "off") -> Color:
	return ColorMode.editor_material_color(mode, material_id)


## Authored pattern name for a palette material. Unknown ids use `solid`, the
## same neutral tile an unrecognised override falls back to.
static func material_pattern(material_id: int) -> String:
	return String(MATERIAL_PATTERNS.get(material_id, "solid"))


## Build the deterministic texture array for `mode`. The array has one layer per
## `MATERIAL_IDS` entry and every texel is RGBA8. Nearest filtering and
## repeat are declared by the consuming shader (`voxel_surface.gdshader`).
##
## `overrides` is a dictionary keyed by palette material id (integer or numeric
## string). A valid entry replaces that one layer; an unknown id, bad colour,
## malformed pattern, or malformed rows/cells spec is ignored and the
## procedural tile stays in place. Use `validate_overrides` to inspect the
## rejection before building.
static func build_texture_array(mode: String = "off", overrides: Variant = {}) -> Texture2DArray:
	var accepted: Dictionary = validate_overrides(overrides)["accepted"]
	var images: Array[Image] = []
	for material_id in MATERIAL_IDS:
		images.append(tile_image(material_id, mode, accepted.get(material_id, {})))
	var array := Texture2DArray.new()
	array.create_from_images(images)
	return array


## Validate an override map without building any images.
##
## Returns `{ok, accepted, rejected, error_code, error}`. `accepted` is keyed by
## integer palette material id and holds a deep copy of each valid spec. The
## first rejection in stable key order supplies `error_code`.
static func validate_overrides(overrides: Variant = {}) -> Dictionary:
	var result := {
		"ok": true,
		"accepted": {},
		"rejected": 0,
		"error_code": "",
		"error": "",
	}
	if typeof(overrides) != TYPE_DICTIONARY:
		result["ok"] = false
		result["error_code"] = ERR_INVALID_SPEC
		result["error"] = "tile overrides must be a dictionary"
		return result
	var data: Dictionary = overrides
	var keys: Array = data.keys()
	keys.sort_custom(func(left: Variant, right: Variant) -> bool:
		return str(left) < str(right)
	)
	for raw_key in keys:
		var material_id := _material_id_from_key(raw_key)
		var code := tile_override_error(material_id, data[raw_key])
		if code.is_empty():
			var accepted: Dictionary = data[raw_key]
			result["accepted"][material_id] = accepted.duplicate(true)
			continue
		result["rejected"] = int(result["rejected"]) + 1
		if String(result["error_code"]).is_empty():
			result["error_code"] = code
			result["error"] = "tile override %s rejected: %s" % [str(raw_key), code]
	if int(result["rejected"]) > 0:
		result["ok"] = false
	return result


## Empty when `spec` is a valid override for `material_id`, otherwise one of the
## stable `voxel.tile_*` codes. Validation is closed: unknown keys are rejected.
static func tile_override_error(material_id: int, spec: Variant) -> String:
	if not MATERIAL_IDS.has(material_id):
		return ERR_UNKNOWN_MATERIAL
	if typeof(spec) != TYPE_DICTIONARY:
		return ERR_INVALID_SPEC
	var data: Dictionary = spec
	for key in data.keys():
		if not TILE_ENTRY_FIELDS.has(String(key)):
			return ERR_INVALID_SPEC
	if not _is_color(data.get("color", null)):
		return ERR_INVALID_COLOR
	if data.has("roughness") and not _is_bounded_number(data["roughness"], 0.0, 1.0):
		return ERR_INVALID_ROUGHNESS
	if data.has("emissive") and not _is_emissive(data["emissive"]):
		return ERR_INVALID_EMISSIVE
	var forms := 0
	if data.has("pattern"):
		forms += 1
	if data.has("rows"):
		forms += 1
	if data.has("cells"):
		forms += 1
	if forms != 1:
		return ERR_INVALID_SPEC
	if data.has("pattern"):
		if not TILE_PATTERNS.has(str(data["pattern"])):
			return ERR_INVALID_PATTERN
		return ""
	if data.has("rows"):
		var rows: Variant = data["rows"]
		if typeof(rows) != TYPE_ARRAY:
			return ERR_INVALID_SPEC
		var row_list: Array = rows
		if row_list.size() != TILE_SIZE:
			return ERR_INVALID_SPEC
		for row in row_list:
			if not _is_hex(row, TILE_SIZE):
				return ERR_INVALID_SPEC
		return ""
	if not _is_hex(data.get("cells", null), TILE_SIZE * TILE_SIZE):
		return ERR_INVALID_SPEC
	return ""


## Roughness for a palette layer: the accepted override's optional value, or
## 1.0 when absent or invalid. Pure, so tests and callers can inspect it
## without a GPU or a material.
static func tile_roughness(material_id: int, override: Variant = {}) -> float:
	return _roughness_from_spec(_accepted_tile_spec(material_id, override))


## Emission (colour * energy) for a palette layer, or black when absent or
## invalid. Emission stays black at energy 0.
static func tile_emissive(material_id: int, override: Variant = {}) -> Vector3:
	return _emissive_from_spec(_accepted_tile_spec(material_id, override))


## Per-layer shader arrays for `voxel_surface.gdshader`, ordered like
## `MATERIAL_IDS`. Invalid overrides fall back to the default layer values.
static func tile_shader_parameters(overrides: Variant = {}) -> Dictionary:
	var accepted: Dictionary = validate_overrides(overrides)["accepted"]
	var roughness := PackedFloat32Array()
	roughness.resize(MATERIAL_IDS.size())
	var emissive := PackedVector3Array()
	emissive.resize(MATERIAL_IDS.size())
	for layer in MATERIAL_IDS.size():
		var id: int = MATERIAL_IDS[layer]
		var spec: Dictionary = accepted.get(id, {})
		roughness[layer] = _roughness_from_spec(spec)
		emissive[layer] = _emissive_from_spec(spec)
	return {
		"tile_roughness": roughness,
		"tile_emissive": emissive,
	}


## Bind the per-layer roughness/emissive uniforms on a voxel surface material.
## Callers bind `atlas`/`atlas_layers` separately; default/absent fields keep
## the exact shipped render values (roughness 1, emission 0).
static func apply_shader_parameters(material: ShaderMaterial, overrides: Variant = {}) -> void:
	var parameters := tile_shader_parameters(overrides)
	material.set_shader_parameter("tile_material_overrides", 1)
	material.set_shader_parameter("tile_roughness", parameters["tile_roughness"])
	material.set_shader_parameter("tile_emissive", parameters["tile_emissive"])


static func _accepted_tile_spec(material_id: int, override: Variant) -> Dictionary:
	if typeof(override) == TYPE_DICTIONARY:
		var spec: Dictionary = override
		if not spec.is_empty() and tile_override_error(material_id, spec).is_empty():
			return spec
	return {}


static func _roughness_from_spec(spec: Dictionary) -> float:
	if spec.is_empty() or not spec.has("roughness"):
		return DEFAULT_ROUGHNESS
	return float(spec["roughness"])


static func _emissive_from_spec(spec: Dictionary) -> Vector3:
	if spec.is_empty() or not spec.has("emissive"):
		return Vector3.ZERO
	var emissive: Dictionary = spec["emissive"]
	var color: Array = emissive["color"]
	var energy := float(emissive["energy"])
	return Vector3(
		float(color[0]) * energy,
		float(color[1]) * energy,
		float(color[2]) * energy)


## One RGBA8 tile for `material_id`: a validated pack override when present,
## otherwise the material's authored pattern plus the balanced grain. The
## pattern is normalised to mean 1, so the tile average stays the palette
## colour. `build_texture_array` uses exactly these images, and the headless
## smoke checks their means because the dummy renderer cannot read layers back.
static func tile_image(material_id: int, mode: String = "off", override: Variant = {}) -> Image:
	if typeof(override) == TYPE_DICTIONARY:
		var spec: Dictionary = override
		if not spec.is_empty() and tile_override_error(material_id, spec).is_empty():
			return tile_override_image(material_id, spec)
	var base := tile_base_color(material_id, mode)
	var image := Image.create(TILE_SIZE, TILE_SIZE, false, Image.FORMAT_RGBA8)
	var signs := _balanced_signs()
	var texels := TILE_SIZE * TILE_SIZE
	var factors := _pattern_factors(material_pattern(material_id), material_id)
	var mean := 0.0
	for factor in factors:
		mean += factor
	mean /= float(texels)
	for y in TILE_SIZE:
		for x in TILE_SIZE:
			var index := y * TILE_SIZE + x
			var shade := factors[index] / mean
			var color := Color(
				base.r * shade + signs[index] * GRAIN_AMPLITUDE,
				base.g * shade + signs[texels + index] * GRAIN_AMPLITUDE,
				base.b * shade + signs[texels * 2 + index] * GRAIN_AMPLITUDE,
				1.0)
			image.set_pixel(x, y, color)
	return image


## Fixed-seed balanced signs in `[-1, 1]`. Each channel is a Fisher-Yates
## shuffle of 256 values with exactly half +1 and half -1, so the per-channel
## sum is zero and the tile mean is the base colour regardless of the pattern.
static func _balanced_signs() -> PackedFloat32Array:
	var texels := TILE_SIZE * TILE_SIZE
	if _grain_signs.size() == texels * 3:
		return _grain_signs
	_grain_signs.resize(texels * 3)
	var state := GRAIN_SEED
	for channel in 3:
		var values := PackedFloat32Array()
		values.resize(texels)
		values.fill(-1.0)
		for i in range(texels - 1, 0, -1):
			state = (state * 1664525 + 1013904223) & 0xFFFFFFFF
			var j := state % (i + 1)
			var swap := values[i]
			values[i] = values[j]
			values[j] = swap
		for i in (texels >> 1):
			values[i] = 1.0
		var offset := channel * texels
		for i in texels:
			_grain_signs[offset + i] = values[i]
	return _grain_signs


## Deterministic RGBA8 tile for one validated override spec. Pattern tiles are
## generated from the base colour; `rows` and `cells` map lowercase hex digits
## `0..f` to 25%..100% of the base colour.
static func tile_override_image(material_id: int, spec: Dictionary) -> Image:
	var base := Color(
		float(spec["color"][0]),
		float(spec["color"][1]),
		float(spec["color"][2]),
		1.0)
	var image := Image.create(TILE_SIZE, TILE_SIZE, false, Image.FORMAT_RGBA8)
	if spec.has("pattern"):
		var pattern := String(spec["pattern"])
		for y in TILE_SIZE:
			for x in TILE_SIZE:
				image.set_pixel(x, y, _pattern_color(base, pattern, x, y, material_id))
		return image
	var cells := _cells_string(spec)
	for y in TILE_SIZE:
		for x in TILE_SIZE:
			var index := y * TILE_SIZE + x
			var value := float(HEX_DIGITS.find(cells.substr(index, 1))) / 15.0
			image.set_pixel(x, y, _shade(base, TILE_SHADE_MIN + (1.0 - TILE_SHADE_MIN) * value))
	return image


static func _pattern_color(base: Color, pattern: String, x: int, y: int, material_id: int) -> Color:
	return _shade(base, _pattern_factor(pattern, x, y, material_id))


## Flattened 16x16 pattern field, `y * TILE_SIZE + x`. Values are multipliers
## around 1.0; `tile_image` divides them by their mean before shading.
static func _pattern_factors(pattern: String, material_id: int) -> PackedFloat32Array:
	var factors := PackedFloat32Array()
	factors.resize(TILE_SIZE * TILE_SIZE)
	for y in TILE_SIZE:
		for x in TILE_SIZE:
			factors[y * TILE_SIZE + x] = _pattern_factor(pattern, x, y, material_id)
	return factors


## Deterministic pattern multiplier for one texel. The shapes stay small and
## explicit so the same field feeds both the palette tiles and pack overrides.
static func _pattern_factor(pattern: String, x: int, y: int, material_id: int) -> float:
	match pattern:
		"checker":
			var even := ((x >> 1) + (y >> 1)) % 2 == 0
			return 1.0 if even else 0.82
		"noise":
			return 0.86 + _tile_hash(x, y, material_id) * 0.28
		"bricks":
			var row := y >> 2
			var mortar := y % 4 == 0 or (x + (row & 1) * 4) % 8 == 0
			if mortar:
				return 0.72
			return 0.92 if ((x >> 2) + row) % 2 == 0 else 1.0
		"planks":
			if y % 4 == 3:
				return 0.78
			var grain := (_tile_hash(x, y, material_id) - 0.5) * 0.10
			return (0.94 if (y >> 2) % 2 == 0 else 1.0) + grain
		"shingles":
			var shingle_row := y >> 2
			if y % 4 == 3:
				return 0.74
			if (x + (shingle_row & 1) * 4) % 8 == 0:
				return 0.80
			var lift := 0.05 if y % 4 == 0 else 0.0
			return (0.90 if (shingle_row & 1) == 0 else 1.0) + lift
		"glass":
			var edge := x == 0 or y == 0 or x == TILE_SIZE - 1 or y == TILE_SIZE - 1
			if edge:
				return 0.78
			if x == (TILE_SIZE >> 1) or y == (TILE_SIZE >> 1):
				return 0.84
			if x == y:
				return 1.05
			return 0.94 + 0.04 * float(y) / float(TILE_SIZE - 1)
		"door":
			if x == 0 or y == 0 or x == TILE_SIZE - 1 or y == TILE_SIZE - 1:
				return 0.70
			if x == (TILE_SIZE >> 1) or y == 4 or y == 11:
				return 0.82
			if y >= 6 and y <= 9 and ((x >= 2 and x <= 6) or (x >= 10 and x <= 14)):
				return 0.90
			if y == 8 and (x == 12 or x == 13):
				return 1.18
			return 1.0
	return 1.0


static func _cells_string(spec: Dictionary) -> String:
	if spec.has("cells"):
		return String(spec["cells"])
	var text := ""
	for row in spec["rows"]:
		text += String(row)
	return text


static func _shade(base: Color, factor: float) -> Color:
	return Color(
		clampf(base.r * factor, 0.0, 1.0),
		clampf(base.g * factor, 0.0, 1.0),
		clampf(base.b * factor, 0.0, 1.0),
		1.0)


## Cheap deterministic per-texel hash. Small explicit masks keep it identical
## across integer widths and avoid trig in the tile builder.
static func _tile_hash(x: int, y: int, material_id: int) -> float:
	var state := (x * 73856093) ^ (y * 19349663) ^ (material_id * 83492791)
	state = (state * 1664525 + 1013904223) & 0xFFFFFFFF
	state = (state * 1664525 + 1013904223) & 0xFFFFFFFF
	return float(state & 0xFFFF) / 65535.0


static func _material_id_from_key(raw_key: Variant) -> int:
	if typeof(raw_key) == TYPE_INT:
		return int(raw_key)
	if typeof(raw_key) == TYPE_STRING:
		var text := String(raw_key)
		if text.is_valid_int():
			return int(text)
	return -1


static func _is_color(value: Variant) -> bool:
	if typeof(value) != TYPE_ARRAY:
		return false
	var channels: Array = value
	if channels.size() != 3:
		return false
	for channel in channels:
		if not _is_bounded_number(channel, 0.0, 1.0):
			return false
	return true


static func _is_emissive(value: Variant) -> bool:
	if typeof(value) != TYPE_DICTIONARY:
		return false
	var spec: Dictionary = value
	for key in spec.keys():
		if not EMISSIVE_FIELDS.has(String(key)):
			return false
	if not spec.has("color") or not spec.has("energy"):
		return false
	if not _is_color(spec["color"]):
		return false
	return _is_bounded_number(spec["energy"], 0.0, MAX_EMISSIVE_ENERGY)


static func _is_bounded_number(value: Variant, minimum: float, maximum: float) -> bool:
	if typeof(value) != TYPE_INT and typeof(value) != TYPE_FLOAT:
		return false
	var number := float(value)
	if not is_finite(number):
		return false
	return number >= minimum and number <= maximum


static func _is_hex(value: Variant, length: int) -> bool:
	if typeof(value) != TYPE_STRING:
		return false
	var text := String(value)
	if text.length() != length:
		return false
	for index in length:
		if HEX_DIGITS.find(text.substr(index, 1)) < 0:
			return false
	return true
