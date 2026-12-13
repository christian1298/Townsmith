extends Node3D

## Move tool for completed placements (docs/100, docs/101).
##
## Arming takes one completed placement and draws a translucent footprint ghost
## at the grid-snapped cursor cell. Moving is one bridge edit
## (`world_move_placement`) that rewrites only the record's anchor, rotation,
## footprint, and foundation: the id, blueprint, condition, repair stamp, and
## construction site stay untouched, so a completed building stays completed and
## the move is always free (`charge = 0`). The bridge revalidates terrain, water,
## slope, overlap, and district policy, so `world_validate_move` is used only for
## the ghost's readout.
##
## Undo is the mirror move back to `previous`: the tool compares the placement
## checksum with the one captured before the move and reports whether it matched
## exactly. Cancel never reaches the bridge.
##
## The ghost mirrors the build ghost's valid/invalid palette instead of inventing
## a second colour language.

## Same colours as `_update_ghost_color` in `world_placement.gd`.
const VALID_COLOR := Color(0.2, 0.9, 0.4, 0.35)
const INVALID_COLOR := Color(0.9, 0.2, 0.15, 0.35)
const GHOST_LIFT_M := 0.05

var _world
var _i18n
var _seed := 0

var _armed := false
var _id := -1
var _cell := Vector2i(-999999, -999999)
var _anchor := Vector2i(-999999, -999999)
var _anchor_rotation := 0
var _rotation := 0
var _valid := false
var _reason := ""
var _plan: Dictionary = {}
var _previous: Dictionary = {}
var _moves := 0
var _undos := 0
var _undo_checksum_ok := false
var _last_error := ""

var _ghost: MeshInstance3D
var _material: StandardMaterial3D


func configure(world, i18n, seed: int) -> void:
	_world = world
	_i18n = i18n
	_seed = seed
	_ghost = MeshInstance3D.new()
	_ghost.name = "MoveGhost"
	_material = StandardMaterial3D.new()
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.albedo_color = VALID_COLOR
	_ghost.material_override = _material
	_ghost.visible = false
	add_child(_ghost)


func is_armed() -> bool:
	return _armed


func placement_id() -> int:
	return _id


func charge() -> float:
	return 0.0


## Arm on one completed placement. Returns false (with `last_error` set) for an
## unknown id, a site still under construction, or a non-Mayor/photo state.
func arm(id: int) -> bool:
	if _world == null or _world.mode != "mayor" or _world._editing_blocked():
		_last_error = "mode"
		return false
	var placement: Dictionary = _world._placement_by_id(id)
	if placement.is_empty():
		_last_error = "not_found"
		return false
	var site: Dictionary = _world._construction_site_for(id)
	if not site.is_empty() and not bool(site.get("complete", false)):
		_last_error = "incomplete"
		return false
	var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	if center.size() != 3:
		_last_error = "geometry"
		return false
	_armed = true
	_id = id
	_rotation = int(placement.get("rotation_deg", 0))
	_anchor_rotation = _rotation
	_anchor = Vector2i(floori(center[0]), floori(center[2]))
	_cell = _anchor
	_previous = {}
	_last_error = ""
	_ghost.visible = true
	set_cell(_cell, true)
	return true


func cancel() -> bool:
	if not _armed:
		return false
	_armed = false
	_id = -1
	_cell = Vector2i(-999999, -999999)
	_previous = {}
	_ghost.visible = false
	return true


func rotate_ghost() -> bool:
	if not _armed:
		return false
	_rotation = (_rotation + 90) % 360
	set_cell(_cell, true)
	return true


## Revalidate and place the ghost at one grid cell. `force` mirrors the world's
## preview refresh: it re-centres on the anchor after arming or rotation.
func set_cell(cell: Vector2i, force := false) -> void:
	if not _armed:
		return
	if not force and cell == _cell:
		return
	_cell = cell
	_plan = _world.core.world_validate_move(
		_seed, _id, float(cell.x), float(cell.y), _rotation
	)
	_valid = bool(_plan.get("ok", false))
	_reason = str(_plan.get("reason", _plan.get("error_code", "")))
	var bounds: PackedFloat32Array = _placement_bounds()
	var footprint := Vector2(1.0, 1.0)
	var y := 0.0
	if _valid:
		var plan_center: PackedFloat32Array = _plan.get("center", PackedFloat32Array())
		var plan_footprint: PackedFloat32Array = _plan.get("footprint", PackedFloat32Array())
		if plan_center.size() == 3:
			y = float(plan_center[1])
		if plan_footprint.size() == 2:
			footprint = Vector2(plan_footprint[0], plan_footprint[1])
	elif bounds.size() == 3:
		footprint = Vector2(bounds[0], bounds[2])
		if _rotation % 180 != 0:
			footprint = Vector2(bounds[2], bounds[0])
		var ground: float = _world.core.world_height_at(_seed, float(cell.x), float(cell.y))
		if ground >= 0.0:
			y = ground
	var height := bounds[1] if bounds.size() == 3 else 1.0
	var box := BoxMesh.new()
	box.size = Vector3(footprint.x, maxf(height, 0.2), footprint.y)
	_ghost.mesh = box
	_ghost.position = Vector3(
		float(cell.x), y + maxf(height, 0.2) * 0.5 + GHOST_LIFT_M, float(cell.y)
	)
	_ghost.rotation_degrees = Vector3(0.0, float(_rotation), 0.0)
	_material.albedo_color = VALID_COLOR if _valid else INVALID_COLOR


## Apply the move. `previous` carries the anchor, rotation, and the placement
## checksum captured before the edit, which is what undo compares against.
func confirm() -> Dictionary:
	if not _armed:
		return {"ok": false, "reason": "not_armed"}
	if not _valid:
		_last_error = _reason if _reason != "" else "invalid"
		return {"ok": false, "reason": _last_error}
	var before := str(_world.core.world_placement_checksum())
	var result: Dictionary = _world.core.world_move_placement(
		_seed, _id, float(_cell.x), float(_cell.y), _rotation
	)
	if not bool(result.get("ok", false)):
		_last_error = str(result.get("reason", result.get("error_code", "failed")))
		return {"ok": false, "reason": _last_error}
	_previous = {
		"id": _id,
		"x": float(_anchor.x),
		"z": float(_anchor.y),
		"rotation": _anchor_rotation,
		"checksum": before,
	}
	_apply_visuals(result)
	_anchor = _cell
	_anchor_rotation = _rotation
	_last_error = ""
	_moves += 1
	return result


## Move back to `previous`. Returns true only when the bridge accepted it; the
## exact-restore result is in `move_state()["undo_checksum_ok"]`.
func undo() -> bool:
	if not _armed or _previous.is_empty():
		return false
	var previous := _previous
	var result: Dictionary = _world.core.world_move_placement(
		_seed,
		int(previous.get("id", _id)),
		float(previous.get("x", 0.0)),
		float(previous.get("z", 0.0)),
		int(previous.get("rotation", 0))
	)
	if not bool(result.get("ok", false)):
		_last_error = str(result.get("reason", result.get("error_code", "failed")))
		return false
	_undo_checksum_ok = str(_world.core.world_placement_checksum()) \
		== str(previous.get("checksum", ""))
	_apply_visuals(result)
	_anchor = Vector2i(int(previous.get("x", 0.0)), int(previous.get("z", 0.0)))
	_anchor_rotation = int(previous.get("rotation", 0))
	_rotation = _anchor_rotation
	_previous = {}
	_undos += 1
	set_cell(_anchor, true)
	return true


func _apply_visuals(result: Dictionary) -> void:
	var placement = result.get("placement", {})
	if not (placement is Dictionary) or (placement as Dictionary).is_empty():
		return
	_world._remove_placement_visual(_id)
	_world._add_placement_visual(placement)
	_world._refresh_construction_visuals()
	_world._refresh_industry_visuals()
	_world._refresh_utility_visuals()
	_world._refresh_service_visuals()
	if _world.selected_id == _id:
		_world._select_placement(_id)
	_world._update_hud()


func _placement_bounds() -> PackedFloat32Array:
	var placement: Dictionary = _world._placement_by_id(_id)
	return placement.get("bounds", PackedFloat32Array())


## Read-only state for the HUD chip, the a11y line, and the headless smoke.
func move_state() -> Dictionary:
	return {
		"armed": _armed,
		"id": _id,
		"cell": [_cell.x, _cell.y],
		"anchor": [_anchor.x, _anchor.y],
		"rotation": _rotation,
		"valid": _valid,
		"reason": _reason,
		"charge": 0.0,
		"moves": _moves,
		"undos": _undos,
		"undo_checksum_ok": _undo_checksum_ok,
		"has_undo": not _previous.is_empty(),
		"last_error": _last_error,
	}
