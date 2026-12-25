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
##   RP_TILES status=ok tiles=5 override=1 fallback=1 reject=1 stable=1 roughness=1 emissive=1
##
## Run it with:
##   godot --headless --path godot --script res://rp_tiles_smoke.gd

const VoxelMaterials = preload("res://voxel_materials.gd")
const ResourcePacks = preload("res://resource_packs.gd")
const VoxelSurfaceShader = preload("res://voxel_surface.gdshader")

const FIXTURE_ROOT := "res://tests/resource_packs/tiles"
const BAD_MATERIAL_ROOT := FIXTURE_ROOT + "/bad_material"


func _init() -> void:
	var problem := _check()
	if not problem.is_empty():
		print("RP_TILES status=error problem=%s" % problem)
		quit(1)
		return
	print("RP_TILES status=ok tiles=5 override=1 fallback=1 reject=1 stable=1 roughness=1 emissive=1")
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

	# Optional per-tile material fields survive the pack loader; material 3 has
	# none, so its defaults stay untouched.
	if not overrides[1].has("roughness") or not overrides[1].has("emissive"):
		return "pack_material_fields"
	if overrides[3].has("roughness") or overrides[3].has("emissive"):
		return "pack_material_defaults"
	if absf(VoxelMaterials.tile_roughness(1, overrides[1]) - 0.35) > 0.0001:
		return "roughness_value"
	var expected_emission := Vector3(0.9 * 2.5, 0.2 * 2.5, 0.1 * 2.5)
	if not VoxelMaterials.tile_emissive(1, overrides[1]).is_equal_approx(expected_emission):
		return "emissive_value"
	if not is_equal_approx(VoxelMaterials.tile_roughness(3, overrides[3]), VoxelMaterials.DEFAULT_ROUGHNESS):
		return "default_roughness"
	if not VoxelMaterials.tile_emissive(3, overrides[3]).is_equal_approx(Vector3.ZERO):
		return "default_emissive"

	var params := VoxelMaterials.tile_shader_parameters(overrides)
	var roughness_layers: Variant = params.get("tile_roughness", null)
	var emissive_layers: Variant = params.get("tile_emissive", null)
	if typeof(roughness_layers) != TYPE_PACKED_FLOAT32_ARRAY \
			or typeof(emissive_layers) != TYPE_PACKED_VECTOR3_ARRAY:
		return "params_types"
	var roughness_array: PackedFloat32Array = roughness_layers
	var emissive_array: PackedVector3Array = emissive_layers
	if roughness_array.size() != VoxelMaterials.tile_count() \
			or emissive_array.size() != VoxelMaterials.tile_count():
		return "params_size"
	if absf(roughness_array[0] - 0.35) > 0.0001 \
			or not emissive_array[0].is_equal_approx(expected_emission):
		return "params_override_layer"
	for layer in range(1, VoxelMaterials.tile_count()):
		if not is_equal_approx(roughness_array[layer], VoxelMaterials.DEFAULT_ROUGHNESS):
			return "params_default_roughness_%d" % layer
		if not emissive_array[layer].is_equal_approx(Vector3.ZERO):
			return "params_default_emissive_%d" % layer
	var default_params := VoxelMaterials.tile_shader_parameters({})
	var default_roughness: PackedFloat32Array = default_params["tile_roughness"]
	var default_emissive: PackedVector3Array = default_params["tile_emissive"]
	for layer in VoxelMaterials.tile_count():
		if not is_equal_approx(default_roughness[layer], VoxelMaterials.DEFAULT_ROUGHNESS):
			return "no_override_roughness_%d" % layer
		if not default_emissive[layer].is_equal_approx(Vector3.ZERO):
			return "no_override_emissive_%d" % layer

	var surface_material := ShaderMaterial.new()
	surface_material.shader = VoxelSurfaceShader
	VoxelMaterials.apply_shader_parameters(surface_material, overrides)
	var bound_roughness: Variant = surface_material.get_shader_parameter("tile_roughness")
	var bound_emissive: Variant = surface_material.get_shader_parameter("tile_emissive")
	if int(surface_material.get_shader_parameter("tile_material_overrides")) != 1:
		return "apply_flag"
	if typeof(bound_roughness) != TYPE_PACKED_FLOAT32_ARRAY \
			or typeof(bound_emissive) != TYPE_PACKED_VECTOR3_ARRAY:
		return "apply_params"
	var bound_roughness_array: PackedFloat32Array = bound_roughness
	var bound_emissive_array: PackedVector3Array = bound_emissive
	if absf(bound_roughness_array[0] - 0.35) > 0.0001 \
			or not bound_emissive_array[0].is_equal_approx(expected_emission):
		return "apply_values"

	# Schema bounds: roughness finite 0..1, emissive colour [0..1] and finite
	# energy 0..8. Malformed/out-of-range/non-finite/unknown fields are rejected.
	var base_color := [0.5, 0.5, 0.5]
	if not VoxelMaterials.tile_override_error(1, {
		"pattern": "solid", "color": base_color, "roughness": 0.0,
	}).is_empty():
		return "roughness_zero"
	if not VoxelMaterials.tile_override_error(1, {
		"pattern": "solid", "color": base_color, "roughness": 1.0,
	}).is_empty():
		return "roughness_one"
	for bad_roughness in [-0.01, 1.01, NAN, INF, "smooth"]:
		if VoxelMaterials.tile_override_error(1, {
			"pattern": "solid", "color": base_color, "roughness": bad_roughness,
		}) != VoxelMaterials.ERR_INVALID_ROUGHNESS:
			return "bad_roughness_%s" % str(bad_roughness)
	if not VoxelMaterials.tile_override_error(1, {
		"pattern": "solid", "color": base_color,
		"emissive": {"color": [1.0, 0.5, 0.0], "energy": 0.0},
	}).is_empty():
		return "emissive_zero"
	if not VoxelMaterials.tile_override_error(1, {
		"pattern": "solid", "color": base_color,
		"emissive": {"color": [1.0, 0.5, 0.0], "energy": 8.0},
	}).is_empty():
		return "emissive_max"
	for bad_energy in [-0.01, 8.01, NAN, INF, "bright"]:
		if VoxelMaterials.tile_override_error(1, {
			"pattern": "solid", "color": base_color,
			"emissive": {"color": [1.0, 0.5, 0.0], "energy": bad_energy},
		}) != VoxelMaterials.ERR_INVALID_EMISSIVE:
			return "bad_energy_%s" % str(bad_energy)
	for bad_emissive in [
		null,
		[],
		{"color": [1.0, 0.5, 0.0]},
		{"energy": 1.0},
		{"color": [1.2, 0.5, 0.0], "energy": 1.0},
		{"color": [1.0, 0.5, 0.0], "energy": 1.0, "glow": true},
	]:
		if VoxelMaterials.tile_override_error(1, {
			"pattern": "solid", "color": base_color, "emissive": bad_emissive,
		}) != VoxelMaterials.ERR_INVALID_EMISSIVE:
			return "bad_emissive_%s" % str(bad_emissive)
	if VoxelMaterials.tile_override_error(1, {
		"pattern": "solid", "color": base_color, "shiny": true,
	}) != VoxelMaterials.ERR_INVALID_SPEC:
		return "unknown_field"
	if VoxelMaterials.tile_override_error(1, {
		"pattern": "solid", "color": [NAN, 0.5, 0.5],
	}) != VoxelMaterials.ERR_INVALID_COLOR:
		return "non_finite_color"

	var bad_validation := VoxelMaterials.validate_overrides({
		"1": {"pattern": "solid", "color": base_color, "roughness": 2.0},
		"2": {"pattern": "solid", "color": base_color,
			"emissive": {"color": [1.0, 0.0, 0.0], "energy": 9.0}},
	})
	var bad_accepted: Dictionary = bad_validation.get("accepted", {})
	if int(bad_validation.get("rejected", 0)) != 2 \
			or not bad_accepted.is_empty() \
			or String(bad_validation.get("error_code", "")) != VoxelMaterials.ERR_INVALID_ROUGHNESS:
		return "validate_material_reject"

	# A pack whose tile entries all fail material validation keeps the
	# procedural array and reports the first stable rejection code.
	var bad_packs := ResourcePacks.new()
	var bad_status := bad_packs.load_stack([BAD_MATERIAL_ROOT])
	if not bool(bad_status.get("ok", false)):
		return "bad_pack_load"
	if int(bad_status.get("tiles", -1)) != 0 \
			or int(bad_status.get("tiles_rejected", 0)) != 5 \
			or String(bad_status.get("tile_error", "")) != VoxelMaterials.ERR_INVALID_ROUGHNESS:
		return "bad_pack_status"
	if not bad_packs.tile_overrides().is_empty():
		return "bad_pack_overrides"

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
	if not code.contains("tile_roughness") or not code.contains("tile_emissive") \
			or not code.contains("ROUGHNESS = roughness") or not code.contains("EMISSION = emission"):
		return "material_shader"
	return ""


func _procedural_bytes() -> Dictionary:
	var bytes: Dictionary = {}
	for material_id in VoxelMaterials.MATERIAL_IDS:
		var id := int(material_id)
		bytes[id] = VoxelMaterials.tile_image(id, "off").get_data()
	return bytes
