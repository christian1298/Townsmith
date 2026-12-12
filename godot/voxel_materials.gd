extends RefCounted

## Procedural voxel material atlas (docs/03 §6, docs/101).
##
## Five 16x16 RGBA tiles, one per editor palette material, built in code so no
## binary art asset is committed. Each tile is the material's palette colour
## plus a fixed-seed, zero-sum grain: every channel has exactly as many
## `+amplitude` texels as `-amplitude` ones, so the tile average equals the
## flat colour and a nearest-filtered surface stays within 0.02 of the old
## look. `ColorMode` owns the palette itself; this file only lays it out as a
## `Texture2DArray`.
##
## Pure static: no scene, node, display, or file dependency. The editor builds
## one array at load and shares it across every chunk material.

const ColorMode = preload("res://color_mode.gd")

## Same ids and order as `godot/color_mode.gd`. Layer index is the position in
## this list, so id 1 is layer 0 and id 5 is layer 4.
const MATERIAL_IDS := [1, 2, 3, 4, 5]
const TILE_SIZE := 16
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


## Build the deterministic texture array for `mode`. The array has one layer per
## `MATERIAL_IDS` entry and every texel is RGBA8. Nearest filtering and
## repeat are declared by the consuming shader (`voxel_surface.gdshader`).
static func build_texture_array(mode: String = "off") -> Texture2DArray:
	var images: Array[Image] = []
	for material_id in MATERIAL_IDS:
		images.append(tile_image(material_id, mode))
	var array := Texture2DArray.new()
	array.create_from_images(images)
	return array


## One RGBA8 tile for `material_id`: the base colour plus the balanced grain.
## `build_texture_array` uses exactly these images, and the headless smoke
## checks their means because the dummy renderer cannot read layers back.
static func tile_image(material_id: int, mode: String = "off") -> Image:
	var base := tile_base_color(material_id, mode)
	var image := Image.create(TILE_SIZE, TILE_SIZE, false, Image.FORMAT_RGBA8)
	var signs := _balanced_signs()
	var texels := TILE_SIZE * TILE_SIZE
	for y in TILE_SIZE:
		for x in TILE_SIZE:
			var index := y * TILE_SIZE + x
			var color := Color(
				base.r + signs[index] * GRAIN_AMPLITUDE,
				base.g + signs[texels + index] * GRAIN_AMPLITUDE,
				base.b + signs[texels * 2 + index] * GRAIN_AMPLITUDE,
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
