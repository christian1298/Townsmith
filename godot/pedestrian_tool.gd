extends Node3D

## Two-point pedestrian path drawing tool (docs/100, docs/101).
##
## Mirrors the road drag-run shape: the tool owns the start cell, hover cell,
## live length/cost preview, and one preview ribbon. It validates terrain and
## public cells locally so the preview is green on grass and red with a named
## reason on water, steep ground, a blocked shortcut, or out-of-range cells;
## the bridge revalidates atomically on `pedestrian_add_path` and owns the
## charge/rollback. Committed paths draw as thin ground ribbons (footpath beige,
## shortcut amber) and the network line reports walking time from
## `pedestrian_state()`.
##
## The bridge exposes no path preview call, so the preview cost mirrors the
## bridge's per-metre constant and the terrain/public checks mirror the core
## rules. The commit path never trusts the preview: it always calls the bridge.
## Successful adds/removals push a bounded deterministic undo entry (exact
## path data, charge/refund, and before/after checksums); `undo()` reverses it
## in LIFO order through the bridge and refuses stale history without mutation.

const WIDTH_M := 2
const COST_PER_METRE := 40.0
const WATER_LEVEL_M := 24.0
const MAX_SLOPE_M := 4.0
const MAX_LENGTH_M := 512
const KINDS := ["footpath", "shortcut"]
## Bounded deterministic undo history for successful adds and removals.
const UNDO_LIMIT := 8
## Same green/red palette as the placement ghost and move tool.
const VALID_COLOR := Color(0.25, 0.85, 0.42, 0.58)
const INVALID_COLOR := Color(0.95, 0.25, 0.20, 0.66)
## Ribbon colours: footpath light beige, shortcut amber.
const FOOTPATH_COLOR := Color(0.88, 0.82, 0.66, 0.95)
const SHORTCUT_COLOR := Color(1.0, 0.68, 0.15, 0.95)
const RIBBON_THICKNESS_M := 0.10
const RIBBON_LIFT_M := 0.12
const PREVIEW_LIFT_M := 0.16

var _world
var _i18n
var _seed := 0

var _armed := false
var _kind := "footpath"
var _has_start := false
var _start := Vector2i(-999999, -999999)
var _hover := Vector2i(-999999, -999999)
var _end := Vector2i(-999999, -999999)
var _length_m := 0
var _cost := 0.0
var _valid := false
var _reason := ""
var _last_error := ""
var _last_path_id := -1
var _last_result: Dictionary = {}
var _committed := 0
var _removed := 0
var _undos := 0
var _undo_stack: Array = []
var _last_undo: Dictionary = {}
var _last_undo_error := ""
var _remove_mode := false
var _focused_id := -1
var _focused_kind := "footpath"
var _focused_refund := 0.0
var _focus_valid := false

var _network_state: Dictionary = {}
var _network_paths: Array = []
var _public_roads: Array = []
var _public_lots: Array = []
var _walk_time_s := 0.0
var _shortcut_share := 0.0
var _trips := 0

var _preview: MeshInstance3D
var _preview_mesh: BoxMesh
var _preview_material: StandardMaterial3D
var _ribbon_root: Node3D
var _foot_instance: MultiMeshInstance3D
var _short_instance: MultiMeshInstance3D
var _foot_multimesh: MultiMesh
var _short_multimesh: MultiMesh
var _ribbon_mesh: BoxMesh
var _foot_material: StandardMaterial3D
var _short_material: StandardMaterial3D


func configure(world, i18n, seed: int) -> void:
	_world = world
	_i18n = i18n
	_seed = seed
	_preview = MeshInstance3D.new()
	_preview.name = "PedestrianPreview"
	_preview_mesh = BoxMesh.new()
	_preview_mesh.size = Vector3(1.0, RIBBON_THICKNESS_M, float(WIDTH_M))
	_preview.mesh = _preview_mesh
	_preview_material = StandardMaterial3D.new()
	_preview_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_preview_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_preview_material.albedo_color = VALID_COLOR
	_preview.material_override = _preview_material
	_preview.visible = false
	add_child(_preview)

	_ribbon_root = Node3D.new()
	_ribbon_root.name = "PedestrianRibbons"
	add_child(_ribbon_root)
	_ribbon_mesh = BoxMesh.new()
	_ribbon_mesh.size = Vector3.ONE
	_foot_material = StandardMaterial3D.new()
	_foot_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_foot_material.albedo_color = FOOTPATH_COLOR
	_short_material = StandardMaterial3D.new()
	_short_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_short_material.albedo_color = SHORTCUT_COLOR
	_foot_multimesh = _make_multimesh(_foot_material)
	_short_multimesh = _make_multimesh(_short_material)
	_foot_instance = MultiMeshInstance3D.new()
	_foot_instance.name = "PedestrianRibbonsFootpath"
	_foot_instance.multimesh = _foot_multimesh
	_foot_instance.material_override = _foot_material
	_foot_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ribbon_root.add_child(_foot_instance)
	_short_instance = MultiMeshInstance3D.new()
	_short_instance.name = "PedestrianRibbonsShortcut"
	_short_instance.multimesh = _short_multimesh
	_short_instance.material_override = _short_material
	_short_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ribbon_root.add_child(_short_instance)
	refresh_network()


func _make_multimesh(_material: StandardMaterial3D) -> MultiMesh:
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.mesh = _ribbon_mesh
	multimesh.instance_count = 1
	multimesh.visible_instance_count = 0
	return multimesh


func is_armed() -> bool:
	return _armed


func has_run() -> bool:
	return _armed and _has_start


func kind() -> String:
	return _kind


func remove_mode() -> bool:
	return _remove_mode


func focused_id() -> int:
	return _focused_id


func focused_refund() -> float:
	return _focused_refund


func focus_valid() -> bool:
	return _focus_valid


func length_m() -> int:
	return _length_m


func cost() -> float:
	return _cost


func preview_valid() -> bool:
	return _valid


func preview_reason() -> String:
	return _reason


func preview_visible() -> bool:
	return _preview != null and _preview.visible


func preview_color() -> Color:
	return _preview_material.albedo_color if _preview_material != null else Color()


func walk_time_s() -> float:
	return _walk_time_s


func shortcut_share() -> float:
	return _shortcut_share


func paths_count() -> int:
	return _network_paths.size()


func last_path_id() -> int:
	return _last_path_id


func last_result() -> Dictionary:
	return _last_result


func has_undo() -> bool:
	return not _undo_stack.is_empty()


func undo_depth() -> int:
	return _undo_stack.size()


func undo_limit() -> int:
	return UNDO_LIMIT


func last_undo() -> Dictionary:
	return _last_undo.duplicate(true)


func last_undo_error() -> String:
	return _last_undo_error


## Read-only copy of the bounded undo history, oldest first. Each entry records
## action, id, exact path data, charged/refunded amount, and before/after path
## store checksums for deterministic smoke checks.
func undo_entries() -> Array:
	var out: Array = []
	for entry in _undo_stack:
		if entry is Dictionary:
			out.append((entry as Dictionary).duplicate(true))
	return out


func ribbon_count() -> int:
	var count := 0
	if _foot_multimesh != null:
		count += _foot_multimesh.visible_instance_count
	if _short_multimesh != null:
		count += _short_multimesh.visible_instance_count
	return count


func has_ribbon_node() -> bool:
	return _ribbon_root != null and _ribbon_root.is_inside_tree() \
		and _foot_instance != null and _short_instance != null


## Arm the tool at the world cursor cell. Refuses outside Mayor view/photo mode.
func arm() -> bool:
	if _world == null or _world.mode != "mayor" or _world._editing_blocked():
		_last_error = "unavailable"
		return false
	_armed = true
	_remove_mode = false
	_has_start = false
	_kind = "footpath"
	_start = Vector2i(-999999, -999999)
	_hover = Vector2i(floori(_world.target_x), floori(_world.target_z))
	_end = _hover
	_length_m = 0
	_cost = 0.0
	_valid = false
	_reason = ""
	_last_error = ""
	_focused_id = -1
	_focused_kind = "footpath"
	_focused_refund = 0.0
	_focus_valid = false
	_hide_preview()
	refresh_network()
	return true


## Cancel the tool without removing committed paths or their ribbons.
func cancel() -> bool:
	if not _armed:
		return false
	_cancel_run_state()
	_armed = false
	_remove_mode = false
	_focused_id = -1
	_focused_kind = "footpath"
	_focused_refund = 0.0
	_focus_valid = false
	_hide_preview()
	return true


## Cancel only the in-progress run, keeping the tool armed.
func cancel_run() -> bool:
	if not has_run():
		return false
	_cancel_run_state()
	_hide_preview()
	_length_m = 0
	_cost = 0.0
	_valid = false
	_reason = ""
	return true


func clear() -> void:
	cancel()
	_last_error = ""
	_undo_stack.clear()
	_last_undo = {}
	_last_undo_error = ""
	refresh_network()


func _cancel_run_state() -> void:
	_has_start = false
	_start = Vector2i(-999999, -999999)
	_end = _hover
	_length_m = 0
	_cost = 0.0
	_valid = false
	_reason = ""


func set_kind(next_kind: String) -> bool:
	if not KINDS.has(next_kind):
		return false
	_kind = next_kind
	if has_run():
		_evaluate_preview()
	return true


func cycle_kind() -> String:
	_kind = "shortcut" if _kind == "footpath" else "footpath"
	if has_run():
		_evaluate_preview()
	return _kind


## Toggle between draw and remove modes. Switching drops any in-progress run.
func toggle_remove_mode() -> bool:
	if not _armed:
		return false
	_remove_mode = not _remove_mode
	_cancel_run_state()
	_hide_preview()
	if _remove_mode:
		_refresh_remove_focus()
	else:
		_focused_id = -1
		_focused_kind = "footpath"
		_focused_refund = 0.0
		_focus_valid = false
	return _remove_mode


func set_hover(cell: Vector2i) -> bool:
	_hover = cell
	if not _armed:
		return false
	if _remove_mode:
		_refresh_remove_focus()
	elif has_run():
		_evaluate_preview()
	return true


func start_run(cell: Vector2i) -> bool:
	if not _armed:
		return false
	_has_start = true
	_start = cell
	_hover = cell
	_evaluate_preview()
	return true


func pointer_down(cell: Vector2i) -> bool:
	if not _armed:
		return false
	if _remove_mode:
		set_hover(cell)
		return bool(confirm_remove().get("ok", false))
	if has_run():
		return pointer_up(cell)
	return start_run(cell)


func pointer_move(cell: Vector2i) -> bool:
	if not _armed:
		return false
	if cell == _hover:
		return false
	_hover = cell
	if _remove_mode:
		_refresh_remove_focus()
		return true
	if not has_run():
		return false
	_evaluate_preview()
	return true


func pointer_up(cell: Vector2i) -> bool:
	if not has_run():
		return false
	_hover = cell
	_evaluate_preview()
	var snapped := _snap_end(_start, _hover)
	if snapped == _start:
		return false
	var result: Dictionary = confirm()
	return bool(result.get("ok", false))


## Pad/keyboard primary action: start a run at `cell`, or commit at `cell`.
func accept_at(cell: Vector2i) -> Dictionary:
	if not _armed:
		return {"ok": false, "reason": "not_armed"}
	if _remove_mode:
		set_hover(cell)
		return confirm_remove()
	if has_run():
		_hover = cell
		_evaluate_preview()
		return confirm()
	start_run(cell)
	return {"ok": true, "started": true, "length_m": _length_m, "reason": _reason}


## Commit the current preview through the bridge. The bridge revalidates and
## charges; a refusal leaves the run armed and the treasury untouched.
func confirm() -> Dictionary:
	if not _armed:
		_last_error = "not_armed"
		return {"ok": false, "reason": "not_armed"}
	if not _has_start:
		_last_error = "no_start"
		return {"ok": false, "reason": "no_start"}
	var end := _snap_end(_start, _hover)
	_end = end
	_evaluate_preview()
	if not _valid:
		_last_error = _reason if _reason != "" else "blocked"
		return {"ok": false, "reason": _last_error, "error_code": _last_error}
	var before: Dictionary = _world.core.pedestrian_state()
	var before_economy: Dictionary = _world.core.economy_state()
	var result: Dictionary = _world.core.pedestrian_add_path(
		_seed, _start.x, _start.y, end.x, end.y, _kind, WIDTH_M
	)
	if not bool(result.get("ok", false)):
		_last_error = str(result.get("error_code", result.get("reason", "failed")))
		_reason = _last_error
		_valid = false
		_refresh_preview_mesh()
		return result
	var path = result.get("path", {})
	if path is Dictionary:
		_last_path_id = int((path as Dictionary).get("id", -1))
		_last_result = result
		_last_error = ""
		_committed += 1
		_push_undo({
			"action": "add",
			"id": int((path as Dictionary).get("id", -1)),
			"path": (path as Dictionary).duplicate(true),
			"amount": float(result.get("cost", 0.0)),
			"before_checksum": str(before.get("checksum", "")),
			"after_checksum": str(result.get("checksum", "")),
			"before_open": bool(before.get("open", false)),
			"before_economy_open": bool(before_economy.get("open", false)),
		})
	else:
		_last_result = result
		_last_error = ""
		_committed += 1
	_cancel_run_state()
	_hide_preview()
	refresh_network()
	return result


## Remove the focused path through the bridge, refunding the bridge share.
func confirm_remove() -> Dictionary:
	if not _armed:
		_last_error = "not_armed"
		return {"ok": false, "reason": "not_armed"}
	if not _remove_mode:
		_last_error = "not_remove_mode"
		return {"ok": false, "reason": "not_remove_mode"}
	if _focused_id < 0:
		_last_error = "no_path"
		return {"ok": false, "reason": "no_path", "error_code": "no_path"}
	var before: Dictionary = _world.core.pedestrian_state()
	var before_economy: Dictionary = _world.core.economy_state()
	var row := _path_row_from_state(before, _focused_id)
	var result: Dictionary = _world.core.pedestrian_remove_path(_seed, _focused_id)
	if not bool(result.get("ok", false)):
		_last_error = str(result.get("error_code", result.get("reason", "failed")))
		return result
	_last_result = result
	_last_error = ""
	_removed += 1
	if not row.is_empty():
		_push_undo({
			"action": "remove",
			"id": _focused_id,
			"path": row,
			"amount": float(result.get("refund", 0.0)),
			"before_checksum": str(before.get("checksum", "")),
			"after_checksum": str(result.get("checksum", "")),
			"before_open": bool(before.get("open", false)),
			"before_economy_open": bool(before_economy.get("open", false)),
		})
	refresh_network()
	_refresh_remove_focus()
	return result


## Remove one committed path through the bridge and refresh the ribbons.
func remove_path(id: int) -> Dictionary:
	if _world == null or _world.core == null:
		return {"ok": false, "error_code": "unavailable"}
	var before: Dictionary = _world.core.pedestrian_state()
	var before_economy: Dictionary = _world.core.economy_state()
	var row := _path_row_from_state(before, id)
	var result: Dictionary = _world.core.pedestrian_remove_path(_seed, id)
	if bool(result.get("ok", false)):
		_removed += 1
		_last_result = result
		_last_error = ""
		if not row.is_empty():
			_push_undo({
				"action": "remove",
				"id": id,
				"path": row,
				"amount": float(result.get("refund", 0.0)),
				"before_checksum": str(before.get("checksum", "")),
				"after_checksum": str(result.get("checksum", "")),
				"before_open": bool(before.get("open", false)),
				"before_economy_open": bool(before_economy.get("open", false)),
			})
		refresh_network()
	return result


## Revert the newest successful add or removal in LIFO order. Records the exact
## pre/post checksums, path data, and charge/refund; stale history refuses
## without mutating the path store or treasury. Photo mode blocks undo.
func undo() -> Dictionary:
	if _world == null or _world.core == null:
		_last_undo_error = "unavailable"
		return {"ok": false, "error_code": "unavailable", "undo_depth": _undo_stack.size()}
	if _world.mode != "mayor" or _world._editing_blocked():
		_last_undo_error = "unavailable"
		return {"ok": false, "error_code": "unavailable", "undo_depth": _undo_stack.size()}
	if _undo_stack.is_empty():
		_last_undo_error = "undo_empty"
		_last_undo = {}
		return {"ok": false, "error_code": "undo_empty", "undo_depth": 0}
	var entry: Dictionary = _undo_stack.back()
	var action := str(entry.get("action", ""))
	var result: Dictionary
	if action == "add":
		result = _world.core.pedestrian_undo_add(
			_seed,
			int(entry.get("id", -1)),
			str(entry.get("after_checksum", "")),
			str(entry.get("before_checksum", "")),
			bool(entry.get("before_open", false))
		)
	elif action == "remove":
		var row: Dictionary = entry.get("path", {})
		var start: PackedInt32Array = row.get("start", PackedInt32Array())
		var end: PackedInt32Array = row.get("end", PackedInt32Array())
		if start.size() != 2 or end.size() != 2:
			_last_undo_error = "stale_undo"
			_last_undo = {"ok": false, "error_code": "stale_undo", "undo_depth": _undo_stack.size()}
			return _last_undo
		result = _world.core.pedestrian_undo_remove(
			_seed,
			int(entry.get("id", -1)),
			start[0], start[1], end[0], end[1],
			str(row.get("kind", "footpath")),
			int(row.get("width_m", WIDTH_M)),
			str(entry.get("after_checksum", "")),
			str(entry.get("before_checksum", "")),
			bool(entry.get("before_economy_open", false))
		)
	else:
		_last_undo_error = "stale_undo"
		_last_undo = {"ok": false, "error_code": "stale_undo", "undo_depth": _undo_stack.size()}
		return _last_undo
	if not bool(result.get("ok", false)):
		_last_undo_error = str(result.get("error_code", result.get("reason", "failed")))
		_last_error = _last_undo_error
		_last_undo = result.duplicate(true)
		_last_undo["undo_depth"] = _undo_stack.size()
		return _last_undo
	_undo_stack.pop_back()
	_undos += 1
	_last_undo = result.duplicate(true)
	_last_undo["undo_depth"] = _undo_stack.size()
	_last_undo_error = ""
	_last_error = ""
	_last_result = result
	_cancel_run_state()
	_hide_preview()
	refresh_network()
	if _remove_mode:
		_refresh_remove_focus()
	return _last_undo


func _push_undo(entry: Dictionary) -> void:
	_undo_stack.append(entry)
	while _undo_stack.size() > UNDO_LIMIT:
		_undo_stack.pop_front()


func _path_row_from_state(state: Dictionary, id: int) -> Dictionary:
	var rows = state.get("paths", [])
	if rows is Array:
		for row in rows:
			if row is Dictionary and int((row as Dictionary).get("id", -1)) == id:
				return (row as Dictionary).duplicate(true)
	return {}


## Read `pedestrian_state()` and rebuild the ribbon pool and network line.
func refresh_network() -> Dictionary:
	if _world == null or _world.core == null:
		return {}
	_network_state = _world.core.pedestrian_state()
	var paths = _network_state.get("paths", [])
	_network_paths = paths if paths is Array else []
	var roads_state: Dictionary = _world.core.roads()
	var road_rows = roads_state.get("roads", [])
	_public_roads = road_rows if road_rows is Array else []
	var lots_state: Dictionary = _world.core.lots()
	var lot_rows = lots_state.get("lots", [])
	_public_lots = lot_rows if lot_rows is Array else []
	var trips := int(_network_state.get("trips", 0))
	_trips = trips
	var walk_s := float(_network_state.get("walk_s", 0.0))
	_walk_time_s = walk_s / float(trips) if trips > 0 else 0.0
	_shortcut_share = float(_network_state.get("shortcut_share", 0.0))
	_rebuild_ribbons()
	return _network_state


func network_state() -> Dictionary:
	return _network_state


func state() -> Dictionary:
	return {
		"armed": _armed,
		"kind": _kind,
		"has_start": _has_start,
		"start": [_start.x, _start.y],
		"hover": [_hover.x, _hover.y],
		"end": [_end.x, _end.y],
		"length_m": _length_m,
		"cost": _cost,
		"valid": _valid,
		"reason": _reason,
		"last_error": _last_error,
		"last_path_id": _last_path_id,
		"remove_mode": _remove_mode,
		"focused_id": _focused_id,
		"focused_kind": _focused_kind,
		"focused_refund": _focused_refund,
		"focus_valid": _focus_valid,
		"paths": _network_paths.size(),
		"walk_s": float(_network_state.get("walk_s", 0.0)),
		"walk_time_s": _walk_time_s,
		"shortcut_share": _shortcut_share,
		"trips": _trips,
		"coverage": float(_network_state.get("coverage", 0.0)),
		"ribbons": ribbon_count(),
		"has_ribbon_node": has_ribbon_node(),
		"preview_visible": preview_visible(),
		"committed": _committed,
		"removed": _removed,
		"undos": _undos,
		"undo_depth": _undo_stack.size(),
		"undo_limit": UNDO_LIMIT,
		"can_undo": not _undo_stack.is_empty(),
		"last_undo_error": _last_undo_error,
	}


func _snap_end(anchor: Vector2i, cell: Vector2i) -> Vector2i:
	var end := cell
	if absi(end.x - anchor.x) >= absi(end.y - anchor.y):
		end.y = anchor.y
	else:
		end.x = anchor.x
	return end


func _evaluate_preview() -> void:
	if not _armed or not _has_start:
		_length_m = 0
		_cost = 0.0
		_valid = false
		_reason = ""
		_hide_preview()
		return
	var end := _snap_end(_start, _hover)
	_end = end
	_length_m = absi(end.x - _start.x) + absi(end.y - _start.y)
	var quote: Dictionary = _world.core.pedestrian_quote(
		_seed, _start.x, _start.y, end.x, end.y, _kind, WIDTH_M
	)
	if not bool(quote.get("ok", false)):
		_cost = 0.0
		_valid = false
		_reason = str(quote.get("error_code", "blocked"))
	else:
		_cost = float(quote.get("cost", 0.0))
		_valid = bool(quote.get("valid", false))
		_reason = str(quote.get("reason", ""))
	_refresh_preview_mesh()


func _refresh_remove_focus() -> void:
	_focused_id = -1
	_focused_kind = "footpath"
	_focused_refund = 0.0
	_focus_valid = false
	var best := INF
	var best_row: Dictionary = {}
	for row in _network_paths:
		if not (row is Dictionary):
			continue
		var dict: Dictionary = row
		if not _corridor_contains(dict, _hover.x, _hover.y):
			continue
		var center: PackedFloat32Array = dict.get("center", PackedFloat32Array())
		var distance := 0.0
		if center.size() == 2:
			distance = Vector2(center[0], center[1]).distance_to(Vector2(_hover))
		if distance < best:
			best = distance
			best_row = dict
	if not best_row.is_empty():
		_focused_id = int(best_row.get("id", -1))
		_focused_kind = str(best_row.get("kind", "footpath"))
		_focused_refund = float(int(best_row.get("length_m", 0))) * COST_PER_METRE * 0.5
		_focus_valid = _focused_id >= 0
	_refresh_remove_preview(best_row)


func _refresh_remove_preview(row: Dictionary) -> void:
	if _preview == null or _preview_mesh == null or _preview_material == null:
		return
	if not _armed or not _remove_mode or row.is_empty():
		_hide_preview()
		return
	var start: PackedInt32Array = row.get("start", PackedInt32Array())
	var end: PackedInt32Array = row.get("end", PackedInt32Array())
	var center: PackedFloat32Array = row.get("center", PackedFloat32Array())
	if start.size() != 2 or end.size() != 2:
		_hide_preview()
		return
	var cx := center[0] if center.size() == 2 else float(start[0] + end[0]) * 0.5
	var cz := center[1] if center.size() == 2 else float(start[1] + end[1]) * 0.5
	var length := float(maxi(absi(end[0] - start[0]) + absi(end[1] - start[1]), 1))
	var width := float(int(row.get("width_m", WIDTH_M)))
	var along_x := bool(row.get("runs_along_x", start[1] == end[1]))
	_preview_mesh.size = (
		Vector3(length + 0.2, RIBBON_THICKNESS_M, width) if along_x
		else Vector3(width, RIBBON_THICKNESS_M, length + 0.2)
	)
	var ground := _height(int(roundf(cx)), int(roundf(cz)))
	if ground < 0.0:
		ground = 0.0
	_preview.position = Vector3(cx, ground + PREVIEW_LIFT_M, cz)
	_preview_material.albedo_color = INVALID_COLOR
	_preview.visible = true


func _preview_reason(start: Vector2i, end: Vector2i) -> String:
	var dx := end.x - start.x
	var dz := end.y - start.y
	if dx == 0 and dz == 0:
		return "zero_length"
	if dx != 0 and dz != 0:
		return "not_axis_aligned"
	var length := absi(dx) + absi(dz)
	if length > MAX_LENGTH_M:
		return "too_long"
	if absi(start.x) > 1_000_000 or absi(start.y) > 1_000_000 \
			or absi(end.x) > 1_000_000 or absi(end.y) > 1_000_000:
		return "coordinate_out_of_range"
	for row in _network_paths:
		if not (row is Dictionary):
			continue
		var reason := _path_conflict_reason(row, start, end)
		if reason != "":
			return reason
	if _kind == "shortcut":
		if not _public_cell(start.x, start.y):
			return "shortcut_not_public"
		if not _public_cell(end.x, end.y):
			return "shortcut_not_public"
	return _terrain_reason(start, end)


func _path_conflict_reason(row: Dictionary, start: Vector2i, end: Vector2i) -> String:
	var row_start: PackedInt32Array = row.get("start", PackedInt32Array())
	var row_end: PackedInt32Array = row.get("end", PackedInt32Array())
	if row_start.size() != 2 or row_end.size() != 2:
		return ""
	var along_x := start.y == end.y
	if (row_start[1] == row_end[1]) != along_x:
		return ""
	var line := start.y if along_x else start.x
	var row_line := row_start[1] if along_x else row_start[0]
	if line != row_line:
		return ""
	var low := mini(start.x, end.x) if along_x else mini(start.y, end.y)
	var high := maxi(start.x, end.x) if along_x else maxi(start.y, end.y)
	var row_low := mini(row_start[0], row_end[0]) if along_x else mini(row_start[1], row_end[1])
	var row_high := maxi(row_start[0], row_end[0]) if along_x else maxi(row_start[1], row_end[1])
	if low == row_low and high == row_high:
		return "duplicate"
	if mini(high, row_high) > maxi(low, row_low):
		return "overlap"
	return ""


func _terrain_reason(start: Vector2i, end: Vector2i) -> String:
	var dx := signi(end.x - start.x)
	var dz := signi(end.y - start.y)
	var length := absi(end.x - start.x) + absi(end.y - start.y)
	var perpendicular := Vector2i(0, 1) if dx != 0 else Vector2i(1, 0)
	var half := WIDTH_M / 2
	var min_height := 255.0
	var max_height := -1.0
	for step in length + 1:
		var x := start.x + dx * step
		var z := start.y + dz * step
		for offset in [-half, 0, half]:
			var sx: int = x + perpendicular.x * int(offset)
			var sz: int = z + perpendicular.y * int(offset)
			var height := _height(sx, sz)
			if height < 0.0:
				return "coordinate_out_of_range"
			if height <= WATER_LEVEL_M:
				return "water"
			min_height = minf(min_height, height)
			max_height = maxf(max_height, height)
	if max_height - min_height > MAX_SLOPE_M:
		return "slope_too_steep"
	return ""


func _height(x: int, z: int) -> float:
	if _world == null or _world.core == null:
		return -1.0
	return float(_world.core.world_height_at(_seed, float(x), float(z)))


func _public_cell(x: int, z: int) -> bool:
	for row in _public_roads:
		if row is Dictionary and _corridor_contains(row, x, z):
			return true
	for row in _network_paths:
		if row is Dictionary and _corridor_contains(row, x, z):
			return true
	for row in _public_lots:
		if not (row is Dictionary):
			continue
		var bounds: PackedInt32Array = (row as Dictionary).get("bounds", PackedInt32Array())
		if bounds.size() == 4 and x >= bounds[0] and x <= bounds[2] \
				and z >= bounds[1] and z <= bounds[3]:
			return true
	return false


func _corridor_contains(row: Dictionary, x: int, z: int) -> bool:
	var start: PackedInt32Array = row.get("start", PackedInt32Array())
	var end: PackedInt32Array = row.get("end", PackedInt32Array())
	if start.size() != 2 or end.size() != 2:
		return false
	var half := (int(row.get("width_m", 2)) + 1) / 2
	if start[1] == end[1]:
		var low := mini(start[0], end[0])
		var high := maxi(start[0], end[0])
		return x >= low and x <= high and absi(z - start[1]) <= half
	if start[0] == end[0]:
		var low := mini(start[1], end[1])
		var high := maxi(start[1], end[1])
		return z >= low and z <= high and absi(x - start[0]) <= half
	return false


func _refresh_preview_mesh() -> void:
	if _preview == null or _preview_mesh == null or _preview_material == null:
		return
	if not _armed or not _has_start or _length_m <= 0:
		_hide_preview()
		return
	var along_x := _start.y == _end.y
	var length := float(_length_m)
	var width := float(WIDTH_M)
	_preview_mesh.size = (
		Vector3(length + 0.2, RIBBON_THICKNESS_M, width) if along_x
		else Vector3(width, RIBBON_THICKNESS_M, length + 0.2)
	)
	var cx := float(_start.x + _end.x) * 0.5
	var cz := float(_start.y + _end.y) * 0.5
	var ground := _height(int(roundf(cx)), int(roundf(cz)))
	if ground < 0.0:
		ground = 0.0
	_preview.position = Vector3(cx, ground + PREVIEW_LIFT_M, cz)
	_preview_material.albedo_color = VALID_COLOR if _valid else INVALID_COLOR
	_preview.visible = true


func _hide_preview() -> void:
	if _preview != null:
		_preview.visible = false


func _rebuild_ribbons() -> void:
	var foot_rows: Array = []
	var short_rows: Array = []
	for row in _network_paths:
		if not (row is Dictionary):
			continue
		if str((row as Dictionary).get("kind", "footpath")) == "shortcut":
			short_rows.append(row)
		else:
			foot_rows.append(row)
	_apply_ribbons(_foot_multimesh, _foot_instance, foot_rows)
	_apply_ribbons(_short_multimesh, _short_instance, short_rows)


func _apply_ribbons(
	multimesh: MultiMesh,
	instance: MultiMeshInstance3D,
	rows: Array
) -> void:
	if multimesh == null or instance == null:
		return
	var count := rows.size()
	multimesh.instance_count = maxi(count, 1)
	multimesh.visible_instance_count = count
	instance.visible = count > 0
	var index := 0
	for row in rows:
		var start: PackedInt32Array = row.get("start", PackedInt32Array())
		var end: PackedInt32Array = row.get("end", PackedInt32Array())
		var center: PackedFloat32Array = row.get("center", PackedFloat32Array())
		if start.size() != 2 or end.size() != 2:
			continue
		var cx := center[0] if center.size() == 2 else float(start[0] + end[0]) * 0.5
		var cz := center[1] if center.size() == 2 else float(start[1] + end[1]) * 0.5
		var length := float(maxi(absi(end[0] - start[0]) + absi(end[1] - start[1]), 1))
		var width := float(int(row.get("width_m", WIDTH_M)))
		var along_x := bool(row.get("runs_along_x", start[1] == end[1]))
		var scale := (
			Vector3(length + 0.2, RIBBON_THICKNESS_M, width) if along_x
			else Vector3(width, RIBBON_THICKNESS_M, length + 0.2)
		)
		var ground := _height(int(roundf(cx)), int(roundf(cz)))
		if ground < 0.0:
			ground = 0.0
		var transform := Transform3D(
			Basis.IDENTITY.scaled(scale),
			Vector3(cx, ground + RIBBON_LIFT_M, cz)
		)
		multimesh.set_instance_transform(index, transform)
		index += 1
