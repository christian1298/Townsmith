extends SceneTree

## Headless contract for in-game content-pack hot reload (docs/06 §6.4).
##
## Composes the real reload controller with a real `WorldI18n` HUD label, the
## real resource-pack loader, the real voxel atlas builder and the real voxel
## surface shader. The "visible chunk" is a textured quad in the scene tree
## whose shader atlas is replaced exactly once per successful tile change.
##
## Proves:
## - a tile-only change inside the same pack set applies to the visible chunk
##   with a single remesh pass;
## - a string change in the language pack updates the HUD;
## - a malformed pack, a missing tile document, a bad font, and malformed
##   language JSON fail with one status and a reasons list, leaving the active
##   atlas, HUD, pack set, remesh count and simulated tick untouched;
## - a changed pack-id set is refused with the existing `content_pack_*`
##   identity code and changes nothing;
## - the simulated tick never moves across a reload.
##
## Prints exactly:
##   PACK_HOT_RELOAD status=ok checks=<n> tiles=1 strings=1 atomic=1 identity=1 remesh=1 noclockskip=1
##
## Run:
##   godot --headless --path godot --script res://pack_hot_reload_smoke.gd

const ContentHotReload = preload("res://content_hot_reload.gd")
const VoxelMaterials = preload("res://voxel_materials.gd")
const VoxelSurfaceShader = preload("res://voxel_surface.gdshader")
const WorldI18n = preload("res://world_i18n.gd")
const PauseMenuScript = preload("res://pause_menu.gd")

const PACK_ROOT := "res://tests/resource_packs/hot_reload"
const BASE_ROOT := PACK_ROOT + "/base"
const UPDATED_ROOT := PACK_ROOT + "/updated"
const SWAPPED_ROOT := PACK_ROOT + "/swapped"
const BROKEN_ROOT := PACK_ROOT + "/broken"
const MISSING_TILE_ROOT := PACK_ROOT + "/missing_tile"

const LANG_ROOT := "res://tests/language_packs/hot_reload"
const BASE_LANG := LANG_ROOT + "/base"
const UPDATED_LANG := LANG_ROOT + "/updated"
const BAD_FONT_LANG := LANG_ROOT + "/bad_font"
const BROKEN_LANG := LANG_ROOT + "/broken_json"

const HUD_KEY := "base.ui.menu.title"

var _checks := 0
var _i18n
var _reloader
var _chunk: MeshInstance3D
var _hud: Label
var _tile_applies := 0
var _sim_tick := 4242
var _active_overrides: Dictionary = {}
var _atlas_assignments := 0
var _stub_calls := 0


func _init() -> void:
	# Let the tree reach its first idle frame before touching `_ready` UI and
	# the language pack statics; a scene tree script's `_init` is too early.
	call_deferred("_deferred_run")


func _deferred_run() -> void:
	var problem := _run()
	if not problem.is_empty():
		print("PACK_HOT_RELOAD status=error problem=%s" % problem)
		quit(1)
		return
	print(
		"PACK_HOT_RELOAD status=ok checks=%d tiles=1 strings=1 atomic=1 identity=1 remesh=1 noclockskip=1"
		% _checks
	)
	quit(0)


func _run() -> String:
	_i18n = WorldI18n.new()
	# The controller's prime deliberately does not reset fonts/strings; the
	# startup path is `WorldI18n.new()`. Point discovery at the fixture here.
	WorldI18n.set_language_pack_dir(BASE_LANG, true)
	_build_chunk()
	_hud = Label.new()
	_hud.name = "HotReloadHud"
	root.add_child(_hud)

	_reloader = ContentHotReload.new()
	_reconfigure([BASE_ROOT], BASE_LANG)
	var primed: Dictionary = _reloader.prime()
	if not bool(primed.get("ok", false)):
		return "prime_%s" % str(primed.get("code", "failed"))
	_i18n.set_locale("fr")
	_refresh_hud()
	if _hud.text != "Villeforge de base":
		return "prime_string_%s" % _hud.text
	var primed_identity: Dictionary = _reloader.identity()
	if primed_identity.get("pack_ids", []) != ["hot:ui"]:
		return "prime_identity"
	var base_overrides := {
		1: {"material": 1.0, "pattern": "planks", "color": [0.62, 0.44, 0.26]},
		3: {"material": 3.0, "pattern": "solid", "color": [0.40, 0.50, 0.60]},
	}
	var updated_overrides := {
		1: {
			"material": 1.0,
			"pattern": "bricks",
			"color": [0.22, 0.55, 0.34],
			"roughness": 0.4,
			"emissive": {"color": [0.1, 0.2, 0.3], "energy": 2.0},
		},
		3: {"material": 3.0, "pattern": "solid", "color": [0.40, 0.50, 0.60]},
	}
	var base_bytes := _bytes_for(base_overrides)
	if _active_overrides != base_overrides:
		return "prime_overrides"
	if _bytes_for(_active_overrides) != base_bytes:
		return "prime_atlas"
	if _atlas_assignments != 1:
		return "prime_atlas_assignments_%d" % _atlas_assignments
	if not is_equal_approx(_chunk_roughness(0), 1.0) \
			or not _chunk_emissive(0).is_equal_approx(Vector3.ZERO):
		return "prime_material_defaults"
	_checks += 7

	# 1. Same pack set, tile + string change: both apply, one remesh pass.
	var applies_before := _tile_applies
	var tick_before := _sim_tick
	_reconfigure([UPDATED_ROOT], UPDATED_LANG)
	var updated: Dictionary = _reloader.reload()
	if not bool(updated.get("ok", false)):
		return "reload_%s_%s" % [str(updated.get("code", "")), str(updated.get("reasons", []))]
	if int(updated.get("tiles", 0)) != 1 or int(updated.get("strings", 0)) != 1:
		return "reload_counts_%d_%d" % [int(updated.get("tiles", 0)), int(updated.get("strings", 0))]
	if int(updated.get("remesh", 0)) != 1:
		return "reload_remesh_%d" % int(updated.get("remesh", 0))
	if _tile_applies - applies_before != 1:
		return "reload_apply_count_%d" % (_tile_applies - applies_before)
	if _hud.text != "Villeforge rechargée":
		return "reload_hud_%s" % _hud.text
	if not _chunk.is_visible_in_tree():
		return "reload_chunk_hidden"
	if _atlas_assignments != 2:
		return "reload_atlas_assignments_%d" % _atlas_assignments
	if _active_overrides != updated_overrides:
		return "reload_overrides"
	if _bytes_for(_active_overrides) == base_bytes:
		return "reload_atlas_unchanged"
	if not is_equal_approx(_chunk_roughness(0), 0.4) \
			or not _chunk_emissive(0).is_equal_approx(Vector3(0.2, 0.4, 0.6)):
		return "reload_material_params"
	if _sim_tick != tick_before:
		return "reload_tick_%d" % _sim_tick
	_checks += 11

	var good_hud := _hud.text
	var good_bytes := _bytes_for(_active_overrides)
	var good_applies := _tile_applies
	var good_ids: Array = _reloader.pack_ids()

	# 2. Bad pack: malformed manifest JSON fails, nothing changes.
	_reconfigure([BROKEN_ROOT], UPDATED_LANG)
	var broken: Dictionary = _reloader.reload()
	var broken_problem := _expect_failure(broken, good_hud, good_bytes, good_applies, good_ids, tick_before)
	if not broken_problem.is_empty():
		return "broken_%s" % broken_problem
	if not str(broken.get("code", "")).begins_with("resource."):
		return "broken_code_%s" % str(broken.get("code", ""))
	_checks += 2

	# 3. Missing tile document fails and keeps the previous tiles.
	_reconfigure([MISSING_TILE_ROOT], UPDATED_LANG)
	var missing: Dictionary = _reloader.reload()
	var missing_problem := _expect_failure(missing, good_hud, good_bytes, good_applies, good_ids, tick_before)
	if not missing_problem.is_empty():
		return "missing_%s" % missing_problem
	if str(missing.get("code", "")) != "resource.tile_io":
		return "missing_code_%s" % str(missing.get("code", ""))
	_checks += 2

	# 4. Bad font: loader reports font_valid=false; the reload refuses.
	_reconfigure([UPDATED_ROOT], BAD_FONT_LANG)
	var font: Dictionary = _reloader.reload()
	var font_problem := _expect_failure(font, good_hud, good_bytes, good_applies, good_ids, tick_before)
	if not font_problem.is_empty():
		return "font_%s" % font_problem
	if str(font.get("code", "")) != "language.font_invalid":
		return "font_code_%s" % str(font.get("code", ""))
	_checks += 2

	# 5. Malformed language JSON: skipped with a reason, previous stack stays.
	_reconfigure([UPDATED_ROOT], BROKEN_LANG)
	var language: Dictionary = _reloader.reload()
	var language_problem := _expect_failure(language, good_hud, good_bytes, good_applies, good_ids, tick_before)
	if not language_problem.is_empty():
		return "language_%s" % language_problem
	if not str(language.get("code", "")).begins_with("language."):
		return "language_code_%s" % str(language.get("code", ""))
	_checks += 2

	# 6. Identity violation: a different pack id is the existing D-034 refusal.
	_reconfigure([SWAPPED_ROOT], UPDATED_LANG)
	var identity: Dictionary = _reloader.reload()
	var identity_problem := _expect_failure(identity, good_hud, good_bytes, good_applies, good_ids, tick_before)
	if not identity_problem.is_empty():
		return "identity_%s" % identity_problem
	if str(identity.get("code", "")) != "content_pack_missing":
		return "identity_code_%s" % str(identity.get("code", ""))
	if not bool(identity.get("clock_unchanged", false)):
		return "identity_clock"
	_checks += 3

	# The controller records the refused attempt as its last status while the
	# active stack stays on the last successful reload.
	if str(_reloader.status().get("code", "")) != str(identity.get("code", "")):
		return "status_tracking"
	_checks += 1

	# 7. Clock never moves across any reload attempt.
	if _sim_tick != tick_before:
		return "final_tick_%d" % _sim_tick
	_checks += 1

	var menu_problem := _check_pause_action()
	if not menu_problem.is_empty():
		return menu_problem

	WorldI18n.set_language_pack_dir("")
	WorldI18n.reload_language_packs()
	return ""


## The pause-menu surface: a dirty world arms the action and states that the
## reload does not save, a second press performs it, and the reasons panel
## stays hidden on success.
func _check_pause_action() -> String:
	var menu = PauseMenuScript.new()
	root.add_child(menu)
	menu.configure(
		_i18n,
		Callable(),
		"res://main_menu.tscn",
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(self, "_dirty_true"),
		null,
		Callable(),
		Callable(),
		Callable(),
		Callable(self, "_stub_reload")
	)
	if not menu.open():
		return "menu_open"
	menu._on_button_pressed("reload_packs")
	if not menu.reload_pending():
		return "menu_not_armed"
	if menu.reload_call_count() != 0:
		return "menu_early_call"
	if not menu.reload_status_text().contains("Unsaved changes"):
		return "menu_dirty_message_%s" % menu.reload_status_text()
	menu._on_button_pressed("reload_packs")
	if menu.reload_pending() or menu.reload_call_count() != 1:
		return "menu_confirm_%d" % menu.reload_call_count()
	if not menu.reload_reasons().is_empty():
		return "menu_success_reasons"
	if not menu.reload_status_text().contains("reloaded"):
		return "menu_success_text_%s" % menu.reload_status_text()
	# Failure path shows the bounded reasons list in the panel.
	menu._on_button_pressed("reload_packs")
	menu._on_button_pressed("reload_packs")
	if menu.reload_call_count() != 2:
		return "menu_failure_call_%d" % menu.reload_call_count()
	if menu.reload_reasons().size() != 2:
		return "menu_failure_reasons_%d" % menu.reload_reasons().size()
	if not menu.reload_status_text().contains("refused"):
		return "menu_failure_text_%s" % menu.reload_status_text()
	menu.resume()
	menu.queue_free()
	_checks += 8
	return ""


func _dirty_true() -> bool:
	return true


func _stub_reload() -> Dictionary:
	_stub_calls += 1
	if _stub_calls > 1:
		return {
			"ok": false,
			"packs": 1,
			"tiles": 1,
			"strings": 1,
			"code": "content_pack_mismatch",
			"reasons": ["pack hot:ui: removed", "language/fr.json: invalid_json"],
		}
	return {
		"ok": true,
		"packs": 1,
		"tiles": 1,
		"strings": 1,
		"code": "",
		"reasons": [],
	}


func _reconfigure(roots: Array, language_dir: String) -> void:	_reloader.configure({
		"roots": roots,
		"language_dir": language_dir,
		"hooks": {
			"apply_tiles": Callable(self, "_apply_tiles"),
			"refresh_hud": Callable(self, "_refresh_hud"),
			"clock": Callable(self, "_clock"),
		},
	})


func _apply_tiles(overrides: Dictionary) -> int:
	_tile_applies += 1
	_active_overrides = overrides.duplicate(true)
	var atlas := VoxelMaterials.build_texture_array("off", overrides)
	var material := _chunk.material_override as ShaderMaterial
	if material != null:
		material.set_shader_parameter("atlas", atlas)
		material.set_shader_parameter("atlas_layers", atlas.get_layers())
		VoxelMaterials.apply_shader_parameters(material, overrides)
		if material.get_shader_parameter("atlas") is Texture2DArray:
			_atlas_assignments += 1
	_chunk.set_meta("atlas", atlas)
	return 1


func _chunk_roughness(layer: int) -> float:
	var material := _chunk.material_override as ShaderMaterial
	if material == null:
		return -1.0
	var values: Variant = material.get_shader_parameter("tile_roughness")
	if typeof(values) != TYPE_PACKED_FLOAT32_ARRAY:
		return -1.0
	var layers: PackedFloat32Array = values
	return layers[layer] if layer >= 0 and layer < layers.size() else -1.0


func _chunk_emissive(layer: int) -> Vector3:
	var material := _chunk.material_override as ShaderMaterial
	if material == null:
		return Vector3(-1.0, -1.0, -1.0)
	var values: Variant = material.get_shader_parameter("tile_emissive")
	if typeof(values) != TYPE_PACKED_VECTOR3_ARRAY:
		return Vector3(-1.0, -1.0, -1.0)
	var layers: PackedVector3Array = values
	if layer < 0 or layer >= layers.size():
		return Vector3(-1.0, -1.0, -1.0)
	return layers[layer]


func _refresh_hud() -> void:
	_hud.text = _i18n.t(HUD_KEY)


func _clock() -> int:
	return _sim_tick


func _build_chunk() -> void:
	var mesh := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(0.0, 0.0, 0.0), Vector3(1.0, 0.0, 0.0),
		Vector3(1.0, 1.0, 0.0), Vector3(0.0, 1.0, 0.0),
	])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([
		Vector2(0.0, 1.0), Vector2(1.0, 1.0), Vector2(1.0, 0.0), Vector2(0.0, 0.0),
	])
	arrays[Mesh.ARRAY_TEX_UV2] = PackedVector2Array([
		Vector2(0.0, 0.0), Vector2(0.0, 0.0), Vector2(0.0, 0.0), Vector2(0.0, 0.0),
	])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var material := ShaderMaterial.new()
	material.shader = VoxelSurfaceShader
	material.set_shader_parameter("atlas", VoxelMaterials.build_texture_array("off"))
	material.set_shader_parameter("atlas_layers", VoxelMaterials.tile_count())

	_chunk = MeshInstance3D.new()
	_chunk.name = "VisibleVoxelChunk"
	_chunk.mesh = mesh
	_chunk.material_override = material
	_chunk.set_meta("atlas", material.get_shader_parameter("atlas"))
	root.add_child(_chunk)


## Concatenated RGBA bytes for every palette layer under `overrides`. The
## dummy headless renderer cannot read a Texture2DArray layer back, so the
## accepted spec is rebuilt through the same `tile_image` function the atlas
## uses; this is the exact pixel source.
func _bytes_for(overrides: Dictionary) -> PackedByteArray:
	var bytes := PackedByteArray()
	for material_id in VoxelMaterials.MATERIAL_IDS:
		var id := int(material_id)
		bytes.append_array(
			VoxelMaterials.tile_image(id, "off", overrides.get(id, {})).get_data()
		)
	return bytes


func _expect_failure(
	status: Dictionary, hud: String, bytes: PackedByteArray, applies: int, ids: Array, tick: int
) -> String:
	if bool(status.get("ok", true)):
		return "unexpected_ok"
	if (status.get("reasons", []) as Array).is_empty():
		return "no_reasons"
	if _hud.text != hud:
		return "hud_changed"
	if _bytes_for(_active_overrides) != bytes:
		return "atlas_changed"
	if _tile_applies != applies:
		return "applies_changed_%d" % _tile_applies
	if _reloader.pack_ids() != ids:
		return "ids_changed"
	if _sim_tick != tick:
		return "tick_changed"
	if not bool(status.get("clock_unchanged", false)):
		return "clock_flag"
	return ""
