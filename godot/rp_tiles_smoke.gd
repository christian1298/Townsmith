extends SceneTree

## Headless contract for resource-pack voxel tile overrides (docs/17 §10.1,
## docs/101).
##
## Asserts that a pack's `voxel/tiles` document overrides exactly the targeted
## palette layers, that a malformed entry is rejected while the layer keeps its
## procedural tile, that two builds are byte-identical, and that the no-pack
## path still builds the original five-layer array. Stable rejection codes are
## checked for unknown ids, bad colours, malformed patterns, and malformed
## rows.
##
## Prints exactly:
##   RP_TILES status=ok tiles=5 override=1 fallback=1 reject=1 stable=1
##
## Run it with:
##   godot --headless --path godot --script res://rp_tiles_smoke.gd

const VoxelMaterials = preload("res://voxel_materials.gd")
const ResourcePacks = preload("res://resource_packs.gd")
const VoxelSurfaceShader = preload("res://voxel_surface.gdshader")

const FIXTURE_ROOT := "res://tests/resource_packs/tiles"


func _init() -> void:
	var problem := _check()
	if not problem.is_empty():
		print("RP_TILES status=error problem=%s" % problem)
		quit(1)
		return
	print("RP_TILES status=ok tiles=5 override=1 fallback=1 reject=1 stable=1")
	quit(0)


func _check() -> String:
	var baseline := _procedural_bytes()
	if baseline.size() != VoxelMaterials.MATERIAL_IDS.size():
		return "baseline"

	var packs := ResourcePacks.new()
	var status := packs.load_stack([FIXTURE_ROOT])
	if not bool(status.get("ok", false)):
		return "pack_load_%s" % str(status.get("error_code", "unknown"))
	if int(status.get("tiles", 0)) != 2:
		return "pack_tiles_%d" % int(status.get("tiles", 0))
	if int(status.get("tiles_rejected", 0)) != 1:
		return "pack_rejected_%d" % int(status.get("tiles_rejected", 0))
	var overrides := packs.tile_overrides()
	if overrides.size() != 2 or not overrides.has(1) or not overrides.has(3) or overrides.has(2):
		return "override_ids"
	if not String(packs.tile_status().get("error_code", "")).begins_with("voxel.tile_"):
		return "reject_code"

	var first := VoxelMaterials.build_texture_array("off", overrides)
	var second := VoxelMaterials.build_texture_array("off", overrides)
	if first.get_layers() != VoxelMaterials.tile_count():
		return "layers_first"
	if second.get_layers() != VoxelMaterials.tile_count():
		return "layers_second"

	var changed: Array = []
	var stable: Dictionary = {}
	for material_id in VoxelMaterials.MATERIAL_IDS:
		var id := int(material_id)
		var a := VoxelMaterials.tile_image(id, "off", overrides.get(id, {})).get_data()
		var b := VoxelMaterials.tile_image(id, "off", overrides.get(id, {})).get_data()
		if a != b:
			return "stable_%d" % id
		stable[id] = a
		if a != baseline[id]:
			changed.append(id)
	if changed != [1, 3]:
		return "changed_%s" % str(changed)

	# Material 2's pack entry was malformed, so it must keep the procedural tile.
	if stable[2] != baseline[2]:
		return "fallback"
	if overrides.has(2):
		return "fallback_override"

	# Renderer-side validation is the second gate and owns the stable codes.
	if VoxelMaterials.tile_override_error(99, {"pattern": "solid", "color": [0.5, 0.5, 0.5]}) \
			!= VoxelMaterials.ERR_UNKNOWN_MATERIAL:
		return "error_unknown"
	if VoxelMaterials.tile_override_error(1, {"pattern": "solid", "color": [2.0, 0.5, 0.5]}) \
			!= VoxelMaterials.ERR_INVALID_COLOR:
		return "error_color"
	if VoxelMaterials.tile_override_error(1, {"pattern": "fuzzy", "color": [0.5, 0.5, 0.5]}) \
			!= VoxelMaterials.ERR_INVALID_PATTERN:
		return "error_pattern"
	if VoxelMaterials.tile_override_error(1, {"rows": ["0"], "color": [0.5, 0.5, 0.5]}) \
			!= VoxelMaterials.ERR_INVALID_SPEC:
		return "error_rows"
	if VoxelMaterials.tile_override_error(1, {"cells": "0", "color": [0.5, 0.5, 0.5]}) \
			!= VoxelMaterials.ERR_INVALID_SPEC:
		return "error_cells"

	var validation := VoxelMaterials.validate_overrides({
		"1": {"pattern": "solid", "color": [0.5, 0.5, 0.5]},
		"9": {"pattern": "solid", "color": [0.5, 0.5, 0.5]},
	})
	if int(validation.get("rejected", 0)) != 1 \
			or String(validation.get("error_code", "")) != VoxelMaterials.ERR_UNKNOWN_MATERIAL:
		return "validate_overrides"

	# Every closed-set pattern is accepted, and a full cells spec is stable.
	for pattern in VoxelMaterials.TILE_PATTERNS:
		if not VoxelMaterials.tile_override_error(1, {
			"pattern": pattern, "color": [0.5, 0.5, 0.5],
		}).is_empty():
			return "pattern_%s" % pattern
	var cells_spec := {
		"material": 4,
		"color": [0.5, 0.5, 0.5],
		"cells": "f".repeat(VoxelMaterials.TILE_SIZE * VoxelMaterials.TILE_SIZE),
	}
	if not VoxelMaterials.tile_override_error(4, cells_spec).is_empty():
		return "cells_spec"
	if VoxelMaterials.tile_image(4, "off", cells_spec).get_data() \
			!= VoxelMaterials.tile_image(4, "off", cells_spec).get_data():
		return "cells_stable"
	if VoxelMaterials.tile_image(4, "off", cells_spec).get_data() == baseline[4]:
		return "cells_unchanged"

	# No pack: the original procedural array is unchanged and shippable.
	var plain := VoxelMaterials.build_texture_array("off")
	if plain.get_layers() != VoxelMaterials.tile_count():
		return "plain_layers"
	for material_id in VoxelMaterials.MATERIAL_IDS:
		var id := int(material_id)
		if VoxelMaterials.tile_image(id, "off").get_data() != baseline[id]:
			return "plain_%d" % id

	var code := VoxelSurfaceShader.code
	if not code.contains("sampler2DArray atlas") or not code.contains("filter_nearest"):
		return "shader"
	return ""


func _procedural_bytes() -> Dictionary:
	var bytes: Dictionary = {}
	for material_id in VoxelMaterials.MATERIAL_IDS:
		var id := int(material_id)
		bytes[id] = VoxelMaterials.tile_image(id, "off").get_data()
	return bytes
