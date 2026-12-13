extends Node3D

## Headless smoke for `godot/construction_visuals.gd`.
##
## Creates the deterministic acceptance-house fixture, places two concurrent
## sites, and drives the bridge construction tick through foundation and
## structure to completion. It asserts the phase overlay is empty before a
## placement, appears at foundation, changes between phases, is a no-op while
## paused, disappears on completion, and never changes the world checksum.
##
## Prints one stable `CONSTRUCTION_VISUALS status=...` line plus
## `CONSTRUCTION_VISUALS_SMOKE status=...`. No display or input is required.

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const SECOND_X := 193.0
const SECOND_Z := 125.0
const TICK_SECONDS := 0.5
const ConstructionVisuals = preload("res://construction_visuals.gd")

var core
var visuals
var checks := 0
var failures: Array[String] = []
var foundation_meshes := 0
var structure_meshes := 0
var placement_checksum := ""

func _ready() -> void:
	core = TownsmithCore.new()
	visuals = ConstructionVisuals.new()
	add_child(visuals)
	visuals.bind(core)
	var path := _ensure_blueprint()
	if path == "":
		_finish("blueprint")
		return
	_run(path)
	_finish("")

func _finish(reason: String) -> void:
	if reason == "" and failures.is_empty():
		print(
			"CONSTRUCTION_VISUALS status=ok checks=%d sites=%d foundation_meshes=%d structure_meshes=%d placement_checksum=%s"
			% [checks, 2, foundation_meshes, structure_meshes, placement_checksum]
		)
		print("CONSTRUCTION_VISUALS_SMOKE status=ok")
		get_tree().quit(0)
		return
	var detail := reason if reason != "" else ",".join(failures)
	print("CONSTRUCTION_VISUALS status=failed checks=%d reason=%s" % [checks, detail])
	print("CONSTRUCTION_VISUALS_SMOKE status=failed")
	get_tree().quit(1)

func _check(name: String, condition: bool) -> bool:
	checks += 1
	if not condition:
		failures.append(name)
	return condition

func _ensure_blueprint() -> String:
	var root := OS.get_user_data_dir().path_join("construction_visuals_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	var path := root.path_join("acceptance_house.tsbp")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	if not core.create_editor_volume(0, 0, 0):
		return ""
	if not core.editor_build_acceptance_house():
		return ""
	var saved: Dictionary = core.editor_save_blueprint(
		path, "local:acceptance_house", "Acceptance House"
	)
	if not bool(saved.get("ok", false)):
		return ""
	return path

func _run(path: String) -> void:
	# Empty world: nothing to draw and no stored state to leak in.
	visuals.refresh()
	_check("no_visuals_before_place", visuals.visual_count() == 0)
	_check("no_meshes_before_place", visuals.mesh_count() == 0)

	var first: Dictionary = core.world_place_blueprint(SEED, path, FIXTURE_X, FIXTURE_Z, 0)
	_check("first_placed", bool(first.get("ok", false)))
	var second: Dictionary = core.world_place_blueprint(SEED, path, SECOND_X, SECOND_Z, 0)
	var second_code := str(second.get("error_code", second.get("error", "unknown")))
	_check("second_placed:%s" % second_code, bool(second.get("ok", false)))
	placement_checksum = str(core.world_placement_checksum())

	# A fresh site is in survey, which draws nothing yet.
	var survey: Dictionary = _site()
	_check("survey_phase", str(survey.get("phase", "")) == "survey")
	visuals.refresh()
	_check("no_visuals_at_survey", visuals.visual_count() == 0)
	_check("sites_tracked", int(core.construction_sites().get("count", -1)) == 2)

	core.construction_set_trades(SEED)
	_check("reached_foundation", _advance_to_phase("foundation", 400))
	visuals.refresh()
	foundation_meshes = visuals.mesh_count()
	var foundation_signature: String = str(visuals.signature())
	_check("visuals_at_foundation", visuals.visual_count() == 2)
	_check("meshes_at_foundation", foundation_meshes > 0)

	_check("reached_structure", _advance_to_phase("structure", 800))
	visuals.refresh()
	structure_meshes = visuals.mesh_count()
	_check("visuals_still_two_sites", visuals.visual_count() == 2)
	_check("visuals_change_between_phases", visuals.signature() != foundation_signature)
	_check("structure_has_more_parts", structure_meshes > foundation_meshes)

	# Paused simulation: repeated refreshes must be a visual and state no-op.
	var construction_checksum := str(core.construction_checksum())
	var paused_signature: String = str(visuals.signature())
	visuals.refresh()
	visuals.refresh()
	_check("paused_refresh_refreshes_nothing", visuals.signature() == paused_signature)
	_check("paused_refresh_keeps_meshes", visuals.mesh_count() == structure_meshes)
	_check("visuals_do_not_write_world", str(core.world_placement_checksum()) == placement_checksum)
	_check("visuals_do_not_write_construction", str(core.construction_checksum()) == construction_checksum)

	_check("all_sites_complete", _advance_until_complete(4000))
	visuals.refresh()
	_check("visuals_removed_on_complete", visuals.visual_count() == 0)
	_check("meshes_removed_on_complete", visuals.mesh_count() == 0)
	_check("world_checksum_unchanged", str(core.world_placement_checksum()) == placement_checksum)

func _site() -> Dictionary:
	var state: Dictionary = core.construction_sites()
	var sites: Array = state.get("sites", [])
	if sites.is_empty():
		return {}
	return sites[0]

func _advance_to_phase(phase: String, max_steps: int) -> bool:
	for _step in max_steps:
		if str(_site().get("phase", "")) == phase:
			return true
		core.construction_tick(TICK_SECONDS)
	return str(_site().get("phase", "")) == phase

func _advance_until_complete(max_steps: int) -> bool:
	for _step in max_steps:
		if _all_complete():
			return true
		core.construction_tick(1.0)
	return _all_complete()

func _all_complete() -> bool:
	var state: Dictionary = core.construction_sites()
	var sites: Array = state.get("sites", [])
	if sites.is_empty():
		return false
	for site in sites:
		if not bool(site.get("complete", false)):
			return false
	return true
