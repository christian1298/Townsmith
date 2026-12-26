extends Node3D

## Move tool for completed placements (docs/100, docs/101).
##
## Arming takes one completed placement and draws a translucent footprint ghost
## at the grid-snapped cursor cell. Shift-click toggles another completed
## placement into the selection, and a drag box replaces the selection with
## the completed placements whose projected screen centres fall inside it
## (sorted by id, with under-construction placements counted as skipped).
##
## With one selected placement the tool uses the existing single bridge edit
## (`world_move_placement` / `world_validate_move`). With several selected it
## previews every footprint together through `world_validate_moves_batch` and
## commits one atomic `world_move_placements_batch`. The group pivot is the
## lowest-id selected placement: the ghost cursor targets that placement's new
## anchor, the other selected anchors keep their relative grid offsets rotated
## around it by the chosen quarter turns, and each placement's rotation turns
## by the same amount. Changing the selection re-anchors the ghost on the new
## pivot before any translation is applied.
##
## Moving rewrites only the records' anchors, rotations, footprints, and
## foundations: ids, order, blueprint fields, names, costs, condition/repair
## stamps, and construction sites stay untouched, so a completed building stays
## completed and every move is free (`charge = 0`). The bridge revalidates
## terrain, water, slope, overlap (pairwise final footprints for a batch), and
## district policy.
##
## Undo is the mirror call back to `previous`: the tool compares the placement
## checksum with the one captured before the move and reports whether it
## matched exactly. A whole batch is one undo entry; cancel never reaches the
## bridge.
##
## The ghosts mirror the build ghost's valid/invalid palette instead of
## inventing a second colour language.

## Same colours as `_update_ghost_color` in `world_placement.gd`.
const VALID_COLOR := Color(0.2, 0.9, 0.4, 0.35)
const INVALID_COLOR := Color(0.9, 0.2, 0.15, 0.35)
const GHOST_LIFT_M := 0.05
const DRAG_THRESHOLD_PX := 6.0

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
var _previous_moves: Array[Dictionary] = []
var _undo_checksum_before := ""
var _moves := 0
var _undos := 0
var _undo_checksum_ok := false
var _undo_count := 0
var _last_error := ""
var _last_batch := false

## Selected placement ids in ascending order; the first id is the pivot.
var _selection: Array[int] = []
## id -> { anchor: Vector2i, rotation: int } captured when selected/last moved.
var _sources: Dictionary = {}
## One drawable ghost record per selected id in selection order.
var _ghost_plans: Array[Dictionary] = []
var _skipped_incomplete := 0

## Screen-space marquee state. A press that never crosses DRAG_THRESHOLD_PX
## keeps the existing click-to-confirm behaviour.
var _pointer_pressed := false
var _drag_active := false
var _drag_start_screen := Vector2.ZERO
var _drag_current_screen := Vector2.ZERO

var _ghost: MeshInstance3D
var _extra_ghosts: Array[MeshInstance3D] = []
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


func selection_ids() -> Array:
	return _selection.duplicate()


func is_pointer_pressed() -> bool:
	return _pointer_pressed


func is_pointer_dragging() -> bool:
	return _drag_active


func drag_rect() -> Rect2:
	return Rect2(_drag_start_screen, _drag_current_screen - _drag_start_screen).abs()


## Arm on one completed placement. Returns false (with `last_error` set) for an
## unknown id, a site still under construction, or a non-Mayor/photo state.
func arm(id: int) -> bool:
	if _world == null or _world.mode != "mayor" or _world._editing_blocked():
		_last_error = "mode"
		return false
	var snapshot := _placement_snapshot(id)
	if not bool(snapshot.get("ok", false)):
		_last_error = str(snapshot.get("reason", "not_found"))
		return false
	_armed = true
	_selection = [id]
	_sources = {id: snapshot.get("source", {})}
	_previous_moves.clear()
	_last_batch = false
	_undo_count = 0
	_skipped_incomplete = 0
	_clear_pointer()
	_last_error = ""
	_reset_primary(false)
	set_cell(_cell, true)
	return true


func cancel() -> bool:
	if not _armed:
		return false
	_armed = false
	_id = -1
	_selection.clear()
	_sources.clear()
	_cell = Vector2i(-999999, -999999)
	_anchor = Vector2i(-999999, -999999)
	_rotation = 0
	_anchor_rotation = 0
	_plan = {}
	_valid = false
	_reason = ""
	_previous_moves.clear()
	_last_batch = false
	_undo_count = 0
	_skipped_incomplete = 0
	_pointer_pressed = false
	_drag_active = false
	_ghost_plans.clear()
	_hide_ghosts()
	return true


## Toggle one completed placement in the current selection. Under-construction
## or unknown placements are refused with their stable reason and change
## nothing. Removing the last selection leaves the tool armed with no target.
func toggle_selection(id: int) -> Dictionary:
	if not _armed:
		return {"ok": false, "reason": "not_armed", "count": _selection.size()}
	if _selection.has(id):
		var old_primary := _id
		var kept_cell := _cell
		_selection.erase(id)
		_sources.erase(id)
		_skipped_incomplete = 0
		if _selection.is_empty():
			_id = -1
			_anchor = Vector2i(-999999, -999999)
			_anchor_rotation = 0
			_cell = Vector2i(-999999, -999999)
			_rotation = 0
			_plan = {}
			_valid = false
			_reason = ""
			_ghost_plans.clear()
			_hide_ghosts()
			return {"ok": true, "selected": false, "count": 0, "reason": ""}
		_selection.sort()
		if int(_selection[0]) == old_primary:
			_id = old_primary
			set_cell(kept_cell, true)
		else:
			_reset_primary(false)
			set_cell(_cell, true)
		return {
			"ok": true,
			"selected": false,
			"count": _selection.size(),
			"reason": "",
		}
	var snapshot := _placement_snapshot(id)
	if not bool(snapshot.get("ok", false)):
		return {
			"ok": false,
			"reason": str(snapshot.get("reason", "not_found")),
			"count": _selection.size(),
		}
	var previous_primary := _id
	var kept_cell := _cell
	_selection.append(id)
	_selection.sort()
	_sources[id] = snapshot.get("source", {})
	_skipped_incomplete = 0
	if int(_selection[0]) == previous_primary:
		# The pivot is unchanged: keep the current ghost translation/rotation
		# so adding a building never jumps the group.
		_id = previous_primary
		set_cell(kept_cell, true)
	else:
		_reset_primary(false)
		set_cell(_cell, true)
	return {
		"ok": true,
		"selected": true,
		"count": _selection.size(),
		"reason": "",
	}


## Replace the selection with the completed placements in `ids` (sorted by id
## for determinism). `skipped_incomplete` counts box hits still under
## construction; the tool also counts any incomplete id passed directly. An
## empty completed set leaves the existing selection unchanged.
func select_ids(ids: Array, skipped_incomplete := 0) -> Dictionary:
	if not _armed:
		return {"ok": false, "reason": "not_armed", "count": _selection.size()}
	var completed: Array[int] = []
	var sources: Dictionary = {}
	var skipped := maxi(skipped_incomplete, 0)
	var invalid_reason := ""
	for raw_id in ids:
		var id := int(raw_id)
		if completed.has(id):
			continue
		var snapshot := _placement_snapshot(id)
		if not bool(snapshot.get("ok", false)):
			var reason := str(snapshot.get("reason", "not_found"))
			if reason == "incomplete":
				skipped += 1
			elif invalid_reason == "" and reason != "not_found":
				invalid_reason = reason
			continue
		completed.append(id)
		sources[id] = snapshot.get("source", {})
	if completed.is_empty():
		var reason := invalid_reason
		if reason == "":
			reason = "incomplete" if skipped > 0 else "not_found"
		return {
			"ok": false,
			"reason": reason,
			"count": _selection.size(),
			"skipped_incomplete": skipped,
		}
	completed.sort()
	_selection = completed
	_sources = sources
	_skipped_incomplete = skipped
	_reset_primary(false)
	set_cell(_cell, true)
	return {
		"ok": true,
		"selected": true,
		"count": _selection.size(),
		"skipped_incomplete": skipped,
		"reason": "",
	}


func pointer_down(screen: Vector2) -> bool:
	if not _armed:
		return false
	_pointer_pressed = true
	_drag_active = false
	_drag_start_screen = screen
	_drag_current_screen = screen
	return true


func pointer_move(screen: Vector2) -> bool:
	if not _armed or not _pointer_pressed:
		return false
	_drag_current_screen = screen
	if not _drag_active and _drag_start_screen.distance_to(screen) >= DRAG_THRESHOLD_PX:
		_drag_active = true
	return _drag_active


func pointer_up(screen: Vector2) -> Dictionary:
	if not _armed or not _pointer_pressed:
		return {"pressed": false, "was_drag": false}
	var was_drag := _drag_active
	var start := _drag_start_screen
	_pointer_pressed = false
	_drag_active = false
	_drag_current_screen = screen
	return {
		"pressed": true,
		"was_drag": was_drag,
		"start": start,
		"end": screen,
	}


func rotate_ghost() -> bool:
	if not _armed:
		return false
	_rotation = (_rotation + 90) % 360
	set_cell(_cell, true)
	return true


## Revalidate and place the ghosts at one grid cell. `force` re-centres on the
## pivot anchor after arming, rotation, or selection changes.
func set_cell(cell: Vector2i, force := false) -> void:
	if not _armed:
		return
	if not force and cell == _cell:
		return
	_cell = cell
	_recompute_plan()
	_update_ghosts()


## Apply the move. A single selection uses `world_move_placement`; multiple
## selected placements use one atomic `world_move_placements_batch`. `previous`
## records carry exact anchors, rotations, and the pre-move placement checksum
## for one-entry undo.
func confirm() -> Dictionary:
	if not _armed:
		return {"ok": false, "reason": "not_armed"}
	if _selection.is_empty():
		_last_error = "no_selection"
		return {"ok": false, "reason": _last_error}
	if not _valid:
		_last_error = _reason if _reason != "" else "invalid"
		return {"ok": false, "reason": _last_error}
	var before := str(_world.core.world_placement_checksum())
	var selection_snapshot: Array[int] = []
	for selected_id in _selection:
		selection_snapshot.append(int(selected_id))
	var targets: Array[Dictionary] = []
	for id in selection_snapshot:
		targets.append(_target_for(id))
	var result: Dictionary
	var previous_entries: Array[Dictionary] = []
	var is_batch := selection_snapshot.size() > 1
	if not is_batch:
		var single_target: Dictionary = targets[0]
		var target_cell: Vector2i = single_target.get("cell", _cell)
		result = _world.core.world_move_placement(
			_seed,
			int(selection_snapshot[0]),
			float(target_cell.x),
			float(target_cell.y),
			int(single_target.get("rotation", _rotation))
		)
		if bool(result.get("ok", false)):
			var previous = result.get("previous", {})
			if previous is Dictionary and not (previous as Dictionary).is_empty():
				previous_entries.append(_previous_entry_from_placement(previous))
	else:
		var ids := PackedInt64Array()
		var xs := PackedFloat64Array()
		var zs := PackedFloat64Array()
		var rotations := PackedInt64Array()
		for index in selection_snapshot.size():
			var target: Dictionary = targets[index]
			var target_cell: Vector2i = target.get("cell", _cell)
			ids.append(int(selection_snapshot[index]))
			xs.append(float(target_cell.x))
			zs.append(float(target_cell.y))
			rotations.append(int(target.get("rotation", _rotation)))
		result = _world.core.world_move_placements_batch(
			_seed, ids, xs, zs, rotations
		)
		if bool(result.get("ok", false)):
			var previous_list = result.get("previous", [])
			if previous_list is Array:
				for previous in previous_list:
					if previous is Dictionary:
						previous_entries.append(
							_previous_entry_from_placement(previous)
						)
	if not bool(result.get("ok", false)):
		_last_error = str(result.get("reason", result.get("error_code", "failed")))
		return {"ok": false, "reason": _last_error}
	_previous_moves = previous_entries
	_last_batch = is_batch
	_undo_checksum_before = before
	_undo_checksum_ok = false
	_undo_count = selection_snapshot.size()
	if is_batch:
		_apply_batch_visuals(_result_placements(result))
	else:
		_apply_visuals(result)
	for index in selection_snapshot.size():
		var id: int = selection_snapshot[index]
		var target: Dictionary = targets[index]
		var target_cell: Vector2i = target.get("cell", _cell)
		_sources[id] = {
			"anchor": target_cell,
			"rotation": int(target.get("rotation", _rotation)),
		}
	var primary_target: Dictionary = targets[0]
	_anchor = primary_target.get("cell", _cell)
	_anchor_rotation = int(primary_target.get("rotation", _rotation))
	_last_error = ""
	_moves += 1
	return result


## Move back to `previous` in one mirror call (single call for a single move,
## one atomic batch call for a multi move). Returns true only when the bridge
## accepted it; the exact-restore result is in `move_state()["undo_checksum_ok"]`.
func undo() -> bool:
	if not _armed or _previous_moves.is_empty():
		return false
	var previous_moves: Array[Dictionary] = []
	for entry in _previous_moves:
		previous_moves.append((entry as Dictionary).duplicate(true))
	var result: Dictionary
	if _last_batch:
		var ids := PackedInt64Array()
		var xs := PackedFloat64Array()
		var zs := PackedFloat64Array()
		var rotations := PackedInt64Array()
		for previous in previous_moves:
			ids.append(int(previous.get("id", -1)))
			xs.append(float(previous.get("x", 0.0)))
			zs.append(float(previous.get("z", 0.0)))
			rotations.append(int(previous.get("rotation", 0)))
		result = _world.core.world_move_placements_batch(
			_seed, ids, xs, zs, rotations
		)
	else:
		var previous: Dictionary = previous_moves[0]
		result = _world.core.world_move_placement(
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
		== _undo_checksum_before
	_apply_batch_visuals(_result_placements(result))
	for previous in previous_moves:
		var id := int(previous.get("id", -1))
		if not _sources.has(id):
			continue
		_sources[id] = {
			"anchor": Vector2i(
				floori(float(previous.get("x", 0.0))),
				floori(float(previous.get("z", 0.0)))
			),
			"rotation": int(previous.get("rotation", 0)),
		}
	_previous_moves.clear()
	_last_batch = false
	if not _selection.is_empty():
		_reset_primary(false)
		set_cell(_cell, true)
	_undos += 1
	return true


func _placement_snapshot(id: int) -> Dictionary:
	var placement: Dictionary = _world._placement_by_id(id)
	if placement.is_empty():
		return {"ok": false, "reason": "not_found"}
	var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	if center.size() != 3:
		return {"ok": false, "reason": "geometry"}
	var site: Dictionary = _world._construction_site_for(id)
	if not site.is_empty() and not bool(site.get("complete", false)):
		return {"ok": false, "reason": "incomplete"}
	var anchor := Vector2i(floori(center[0]), floori(center[2]))
	var rotation := int(placement.get("rotation_deg", 0))
	return {
		"ok": true,
		"reason": "",
		"placement": placement,
		"source": {"anchor": anchor, "rotation": rotation},
	}


func _reset_primary(validate := true) -> void:
	if _selection.is_empty():
		_id = -1
		_anchor = Vector2i(-999999, -999999)
		_anchor_rotation = 0
		_cell = Vector2i(-999999, -999999)
		_rotation = 0
		_plan = {}
		_valid = false
		_reason = ""
		_ghost_plans.clear()
		_hide_ghosts()
		return
	_selection.sort()
	_id = int(_selection[0])
	var source: Dictionary = _sources.get(_id, {})
	_anchor = source.get("anchor", Vector2i(-999999, -999999))
	_anchor_rotation = int(source.get("rotation", 0))
	_cell = _anchor
	_rotation = _anchor_rotation
	if _armed and validate:
		set_cell(_cell, true)


func _target_for(id: int) -> Dictionary:
	var primary_id := int(_selection[0])
	var primary_source: Dictionary = _sources.get(primary_id, {})
	var source: Dictionary = _sources.get(id, {})
	var primary_anchor: Vector2i = primary_source.get("anchor", Vector2i.ZERO)
	var primary_rotation := int(primary_source.get("rotation", 0))
	var source_anchor: Vector2i = source.get("anchor", Vector2i.ZERO)
	var source_rotation := int(source.get("rotation", 0))
	var steps := int(posmod(_rotation - primary_rotation, 360) / 90)
	var offset := source_anchor - primary_anchor
	offset = _rotate_offset(offset, steps)
	return {
		"id": id,
		"cell": _cell + offset,
		"rotation": (source_rotation + steps * 90) % 360,
		"anchor": source_anchor,
		"source_rotation": source_rotation,
	}


## Rotate a grid offset with the same Y-axis quarter turns as the buildings.
func _rotate_offset(offset: Vector2i, steps: int) -> Vector2i:
	if steps == 0:
		return offset
	var rotated := Vector3(float(offset.x), 0.0, float(offset.y)).rotated(
		Vector3.UP, deg_to_rad(90.0 * float(steps))
	)
	return Vector2i(roundi(rotated.x), roundi(rotated.z))


func _recompute_plan() -> void:
	if _selection.is_empty():
		_plan = {}
		_valid = false
		_reason = ""
		_ghost_plans.clear()
		return
	if _selection.size() == 1:
		var target := _target_for(_id)
		var target_cell: Vector2i = target.get("cell", _cell)
		_plan = _world.core.world_validate_move(
			_seed,
			_id,
			float(target_cell.x),
			float(target_cell.y),
			int(target.get("rotation", _rotation))
		)
		_valid = bool(_plan.get("ok", false))
		_reason = str(_plan.get("reason", _plan.get("error_code", "")))
		_ghost_plans = []
		_ghost_plans.append(
			_ghost_plan_for(_id, target, _plan if _valid else {})
		)
		return
	var ids := PackedInt64Array()
	var xs := PackedFloat64Array()
	var zs := PackedFloat64Array()
	var rotations := PackedInt64Array()
	var targets: Array[Dictionary] = []
	for id in _selection:
		var target := _target_for(id)
		targets.append(target)
		var target_cell: Vector2i = target.get("cell", _cell)
		ids.append(id)
		xs.append(float(target_cell.x))
		zs.append(float(target_cell.y))
		rotations.append(int(target.get("rotation", _rotation)))
	_plan = _world.core.world_validate_moves_batch(_seed, ids, xs, zs, rotations)
	_valid = bool(_plan.get("ok", false))
	_reason = str(_plan.get("reason", _plan.get("error_code", "")))
	var validated: Array = _plan.get("plans", []) if _valid else []
	_ghost_plans = []
	for index in _selection.size():
		var plan_entry: Dictionary = {}
		if index < validated.size() and validated[index] is Dictionary:
			plan_entry = validated[index]
		_ghost_plans.append(
			_ghost_plan_for(int(_selection[index]), targets[index], plan_entry)
		)


func _ghost_plan_for(id: int, target: Dictionary, plan: Dictionary) -> Dictionary:
	var placement: Dictionary = _world._placement_by_id(id)
	var bounds: PackedFloat32Array = placement.get("bounds", PackedFloat32Array())
	var height := bounds[1] if bounds.size() == 3 else 1.0
	var footprint := Vector2(
		bounds[0] if bounds.size() == 3 else 1.0,
		bounds[2] if bounds.size() == 3 else 1.0
	)
	var target_cell: Vector2i = target.get("cell", _cell)
	var target_rotation := int(target.get("rotation", _rotation))
	var y := -INF
	if not plan.is_empty():
		var center: PackedFloat32Array = plan.get("center", PackedFloat32Array())
		var plan_footprint: PackedFloat32Array = plan.get("footprint", PackedFloat32Array())
		if center.size() == 3:
			y = float(center[1])
		if plan_footprint.size() == 2:
			footprint = Vector2(plan_footprint[0], plan_footprint[1])
	if y == -INF:
		if target_rotation % 180 != 0:
			footprint = Vector2(footprint.y, footprint.x)
		var ground: float = _world.core.world_height_at(
			_seed, float(target_cell.x), float(target_cell.y)
		)
		y = ground if ground >= 0.0 else 0.0
	return {
		"id": id,
		"cell": target_cell,
		"rotation": target_rotation,
		"position": Vector3(
			float(target_cell.x),
			y + maxf(height, 0.2) * 0.5 + GHOST_LIFT_M,
			float(target_cell.y)
		),
		"size": Vector3(footprint.x, maxf(height, 0.2), footprint.y),
	}


func _ensure_ghost_nodes(count: int) -> void:
	while _extra_ghosts.size() < count - 1:
		var node := MeshInstance3D.new()
		node.name = "MoveGhostExtra%d" % (_extra_ghosts.size() + 1)
		node.material_override = _material
		node.visible = false
		add_child(node)
		_extra_ghosts.append(node)


func _ghost_node(index: int) -> MeshInstance3D:
	if index == 0:
		return _ghost
	return _extra_ghosts[index - 1]


func _update_ghosts() -> void:
	var count := _ghost_plans.size()
	if count == 0:
		_hide_ghosts()
		return
	_ensure_ghost_nodes(count)
	for index in count:
		var data: Dictionary = _ghost_plans[index]
		var node := _ghost_node(index)
		var box := BoxMesh.new()
		box.size = data.get("size", Vector3.ONE)
		node.mesh = box
		node.position = data.get("position", Vector3.ZERO)
		node.rotation_degrees = Vector3(0.0, float(data.get("rotation", 0)), 0.0)
		node.visible = true
	for index in range(count, _extra_ghosts.size() + 1):
		var node := _ghost_node(index)
		if is_instance_valid(node):
			node.visible = false
	_material.albedo_color = VALID_COLOR if _valid else INVALID_COLOR


func _hide_ghosts() -> void:
	if _ghost != null and is_instance_valid(_ghost):
		_ghost.visible = false
	for node in _extra_ghosts:
		if is_instance_valid(node):
			node.visible = false


func _clear_pointer() -> void:
	_pointer_pressed = false
	_drag_active = false
	_drag_start_screen = Vector2.ZERO
	_drag_current_screen = Vector2.ZERO


func _previous_entry_from_placement(previous: Dictionary) -> Dictionary:
	var id := int(previous.get("id", -1))
	var center: PackedFloat32Array = previous.get("center", PackedFloat32Array())
	var source: Dictionary = _sources.get(id, {})
	var anchor: Vector2i = source.get("anchor", Vector2i.ZERO)
	var x := float(anchor.x)
	var z := float(anchor.y)
	if center.size() == 3:
		x = float(center[0])
		z = float(center[2])
	return {
		"id": id,
		"x": x,
		"z": z,
		"rotation": int(previous.get("rotation_deg", 0)),
	}


func _result_placements(result: Dictionary) -> Array:
	var placements = result.get("placements", [])
	if placements is Array and not (placements as Array).is_empty():
		return placements
	var placement = result.get("placement", {})
	if placement is Dictionary and not (placement as Dictionary).is_empty():
		return [placement]
	return []


func _apply_visuals(result: Dictionary) -> void:
	_apply_batch_visuals(_result_placements(result))


func _apply_batch_visuals(placements: Array) -> void:
	if placements.is_empty():
		return
	for placement in placements:
		if not (placement is Dictionary):
			continue
		var id := int(placement.get("id", -1))
		if id < 0:
			continue
		_world._remove_placement_visual(id)
		_world._add_placement_visual(placement)
	_world._refresh_construction_visuals()
	_world._refresh_industry_visuals()
	_world._refresh_utility_visuals()
	_world._refresh_service_visuals()
	if _world.selected_id >= 0 and _selection.has(_world.selected_id):
		_world._select_placement(_world.selected_id)
	_world._update_hud()


## Read-only state for the HUD chip, the a11y line, and the headless smoke.
func move_state() -> Dictionary:
	var targets: Array[Dictionary] = []
	for target in _ghost_plans:
		var cell: Vector2i = target.get("cell", Vector2i.ZERO)
		targets.append({
			"id": int(target.get("id", -1)),
			"cell": [cell.x, cell.y],
			"rotation": int(target.get("rotation", 0)),
		})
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
		"has_undo": not _previous_moves.is_empty(),
		"last_error": _last_error,
		"selection": _selection.duplicate(),
		"count": _selection.size(),
		"skipped_incomplete": _skipped_incomplete,
		"undo_count": _undo_count,
		"batch": _last_batch,
		"drag_active": _drag_active,
		"drag_start": [_drag_start_screen.x, _drag_start_screen.y],
		"drag_current": [_drag_current_screen.x, _drag_current_screen.y],
		"targets": targets,
	}
