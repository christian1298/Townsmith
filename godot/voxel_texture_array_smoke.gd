extends SceneTree

## Headless contract for the procedural voxel texture array (docs/03 §6,
## docs/101).
##
## Asserts the five palette ids map to distinct layers, the built array has one
## layer per material, every tile averages back to its flat palette colour
## within 0.02 per channel, unknown ids are rejected, a CVD mode changes at
## least one tile, and the consuming shader declares a nearest-filtered
## `sampler2DArray`.
##
## Run it with:
##   godot --headless --path godot --script res://voxel_texture_array_smoke.gd

const VoxelMaterials = preload("res://voxel_materials.gd")
const VoxelSurfaceShader = preload("res://voxel_surface.gdshader")

const CVD_MODES := ["high_contrast", "protanopia", "deuteranopia", "tritanopia"]
const COLOR_TOLERANCE := 0.02


func _init() -> void:
	var problem := _check()
	if not problem.is_empty():
		print("VOXEL_TEXTURE_ARRAY status=error problem=%s" % problem)
		quit(1)
		return
	var array := VoxelMaterials.build_texture_array("off")
	print("VOXEL_TEXTURE_ARRAY status=ok tiles=%d layers=%d nearest=1 mode=off cvd=1" % [
		VoxelMaterials.tile_count(), array.get_layers()])
	quit(0)


func _check() -> String:
	if VoxelMaterials.MATERIAL_IDS.size() != 5:
		return "material_ids"
	if VoxelMaterials.tile_count() != 5:
		return "tile_count"

	var seen := {}
	for id in VoxelMaterials.MATERIAL_IDS:
		var layer := VoxelMaterials.layer_for(int(id))
		if layer < 0 or layer >= 5:
			return "layer_range"
		if seen.has(layer):
			return "layer_duplicate"
		seen[layer] = true
	if VoxelMaterials.layer_for(99) != -1:
		return "unknown_layer"

	var array := VoxelMaterials.build_texture_array("off")
	if array.get_layers() != VoxelMaterials.tile_count():
		return "array_layers"

	for layer in VoxelMaterials.tile_count():
		var id: int = VoxelMaterials.MATERIAL_IDS[layer]
		var base := VoxelMaterials.tile_base_color(id, "off")
		# The dummy headless renderer has no layer readback, so assert the
		# exact image `build_texture_array` uploads for this layer.
		var image := VoxelMaterials.tile_image(id, "off")
		if image == null:
			return "tile_image_%d" % layer
		if image.get_width() != VoxelMaterials.TILE_SIZE \
				or image.get_height() != VoxelMaterials.TILE_SIZE:
			return "tile_size_%d" % layer
		var average := _average(image)
		if absf(average.r - base.r) > COLOR_TOLERANCE \
				or absf(average.g - base.g) > COLOR_TOLERANCE \
				or absf(average.b - base.b) > COLOR_TOLERANCE:
			return "tile_average_%d" % id

	var changed := false
	for mode in CVD_MODES:
		for id in VoxelMaterials.MATERIAL_IDS:
			if not VoxelMaterials.tile_base_color(int(id), mode).is_equal_approx(
					VoxelMaterials.tile_base_color(int(id), "off")):
				changed = true
	if not changed:
		return "cvd_unchanged"

	var code := VoxelSurfaceShader.code
	if not code.contains("sampler2DArray atlas"):
		return "no_sampler"
	if not code.contains("filter_nearest"):
		return "not_nearest"
	return ""


func _average(image: Image) -> Color:
	var total := Color(0.0, 0.0, 0.0, 0.0)
	var count := image.get_width() * image.get_height()
	for y in image.get_height():
		for x in image.get_width():
			total += image.get_pixel(x, y)
	return total / float(count)
