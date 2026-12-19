extends Node3D

## Costed terrain flatten/level brush HUD tool (docs/101, docs/102).
##
## Mirrors `building_move.gd`: the tool owns a translucent ground disc and
## recomputes a bridge plan (`terraform_preview`) only when the centre cell,
## radius, target height, or mode changes. Confirming sends one
## `terraform_apply`, which charges the treasury; the bridge keeps a bounded
## LIFO history (depth 8) of exact delta inverses plus each charged cost.
## `undo` reverts the latest successful edit, restores the exact previous delta
## checksum, and refunds exactly that edit's charge. Failed, cancelled, and
## no-change confirms push nothing. A stale top entry (terrain changed outside
## the brush) is refused by the bridge with `stale_undo` without mutation.
##
## The bridge is the single source of truth for water, slope, height, and
## placement refusals; the tool never pre-empts them, so the chip can name the
## stable `reason` code.

const MIN_RADIUS_M := 4.0
const MAX_RADIUS_M := 32.0
const RADIUS_STEP_M := 2.0
const TARGET_STEP_M := 1.0
const MIN_TARGET_M := 1.0
const MAX_TARGET_M := 255.0
const MODES := ["flatten", "level"]
## Mirrors the bridge history cap; read-only state reports the bridge value.
const UNDO_CAP := 8
## Same valid/invalid palette as the placement ghost and move tool.
const VALID_COLOR := Color(0.25, 0.85, 0.42, 0.34)
const INVALID_COLOR := Color(0.95, 0.25, 0.2, 0.40)
const OVERLAY_LIFT_M := 0.18

var _world
var _i18n
var _seed := 0

var _armed := false
var _center := Vector2.ZERO
var _radius_m := 8.0
var _target_height_m := 40.0
var _mode := "flatten"
var _plan: Dictionary = {}
var _valid := false
var _reason := ""
var _cost := 0.0
var _cut_m3 := 0.0
var _fill_m3 := 0.0
var _cell_count := 0
var _last_error := ""
var _last_token := 0
var _last_refund := 0.0
var _undo_checksum_ok := false
var _applied := 0
var _undos := 0

var _overlay: MeshInstance3D
var _overlay_mesh: CylinderMesh
var _overlay_material: StandardMaterial3D


func configure(world, i18n, seed: int) -> void:
	_world = world
	_i18n = i18n
	_seed = seed
	_overlay = MeshInstance3D.new()
	_overlay.name = "TerraformOverlay"
	_overlay_mesh = CylinderMesh.new()
	_overlay_mesh.radial_segments = 32
	_overlay_mesh.rings = 1
	_overlay_mesh.height = 0.2
	_overlay_mesh.top_radius = _radius_m
	_overlay_mesh.bottom_radius = _radius_m
	_overlay.mesh = _overlay_mesh
	_overlay_material = StandardMaterial3D.new()
	_overlay_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_overlay_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_overlay_material.albedo_color = VALID_COLOR
	_overlay.material_override = _overlay_material
	_overlay.visible = false
	add_child(_overlay)


func is_armed() -> bool:
	return _armed


func has_undo() -> bool:
	return undo_depth() > 0


func undo_depth() -> int:
	return int(_bridge_undo_state().get("depth", 0))


func undo_cap() -> int:
	return int(_bridge_undo_state().get("cap", UNDO_CAP))


func next_undo_status() -> String:
	if _world == null or _world.core == null:
		return "unavailable"
	return str(_bridge_undo_state().get("next_status", "unavailable"))


func last_refund() -> float:
	if _world != null and _world.core != null:
		return float(_bridge_undo_state().get("last_refund", _last_refund))
	return _last_refund


func last_token() -> int:
	if _world != null and _world.core != null:
		return int(_bridge_undo_state().get("top_token", _last_token))
	return _last_token


func last_error() -> String:
	return _last_error


func mode() -> String:
	return _mode


func radius_m() -> float:
	return _radius_m


func target_height_m() -> float:
	return _target_height_m


func center() -> Vector2:
	return _center


func overlay_visible() -> bool:
	return _overlay != null and _overlay.visible


func overlay_color() -> Color:
	return _overlay_material.albedo_color if _overlay_material != null else Color()


func overlay_radius_m() -> float:
	return _overlay_mesh.top_radius if _overlay_mesh != null else 0.0


## Arm the brush at the world's current cursor cell. Refuses outside Mayor
## view and while photo mode blocks edits.
func arm() -> bool:
	if _world == null or _world.mode != "mayor" or _world._editing_blocked():
		_last_error = "unavailable"
		return false
	_armed = true
	_center = Vector2(floorf(_world.target_x), floorf(_world.target_z))
	_mode = "flatten"
	_radius_m = clampf(_radius_m, MIN_RADIUS_M, MAX_RADIUS_M)
	var ground := _height_at(_center.x, _center.y)
	_target_height_m = clampf(
		roundf(ground) if ground >= 0.0 else 40.0,
		MIN_TARGET_M,
		MAX_TARGET_M
	)
	_plan = {}
	_valid = false
	_reason = ""
	_cost = 0.0
	_cut_m3 = 0.0
	_fill_m3 = 0.0
	_cell_count = 0
	_last_error = ""
	_recompute()
	return true


## Cancel the armed brush without touching the last undo token.
func cancel() -> bool:
	if not _armed:
		return false
	_armed = false
	_plan = {}
	_valid = false
	_reason = ""
	_cost = 0.0
	_cut_m3 = 0.0
	_fill_m3 = 0.0
	_cell_count = 0
	if _overlay != null:
		_overlay.visible = false
	return true


## Drop the armed brush and local undo mirrors (world load/clear). The bridge
## clears its own stack on load/clear; state accessors read it directly.
func clear() -> void:
	cancel()
	_last_token = 0
	_last_refund = 0.0
	_undo_checksum_ok = false
	_last_error = ""


## Move the brush to a new cell. Returns true when the centre changed.
func set_center(x: float, z: float) -> bool:
	var next := Vector2(floorf(x), floorf(z))
	if next == _center:
		return false
	_center = next
	if _armed:
		_recompute()
	return true


func set_radius_m(value: float) -> void:
	_radius_m = clampf(value, MIN_RADIUS_M, MAX_RADIUS_M)
	if _armed:
		_recompute()


func adjust_radius(delta_m: float) -> void:
	set_radius_m(_radius_m + delta_m)


## Pad-friendly stepper: advance one step, wrapping 32 -> 4 at the limit.
func cycle_radius() -> void:
	var next := _radius_m + RADIUS_STEP_M
	if next > MAX_RADIUS_M + 0.001:
		next = MIN_RADIUS_M
	set_radius_m(next)


func set_target_height_m(value: float) -> void:
	_target_height_m = clampf(roundf(value), MIN_TARGET_M, MAX_TARGET_M)
	if _armed:
		_recompute()


func adjust_target(delta_m: float) -> void:
	set_target_height_m(_target_height_m + delta_m)


func set_mode(next_mode: String) -> void:
	if not MODES.has(next_mode):
		return
	_mode = next_mode
	if _armed:
		_recompute()


func toggle_mode() -> void:
	set_mode("level" if _mode == "flatten" else "flatten")


## Apply the current preview. Charges the treasury through the bridge; the
## bridge pushes the edit onto its bounded undo history and returns the token
## (`0` for a no-change confirmation, which pushes nothing).
func confirm() -> Dictionary:
	if not _armed:
		_last_error = "not_armed"
		return {"ok": false, "reason": "not_armed"}
	if not _valid:
		_last_error = _reason if _reason != "" else "blocked"
		return {"ok": false, "reason": _last_error}
	var result: Dictionary = _world.core.terraform_apply(
		_seed,
		_center.x,
		_center.y,
		_radius_m,
		_target_height_m,
		_mode
	)
	if not bool(result.get("ok", false)):
		_reason = _result_reason(result)
		_last_error = _reason
		_cost = 0.0
		_valid = false
		_refresh_overlay()
		_sync_undo_mirror()
		return result
	_last_error = ""
	_applied += 1
	var token := int(result.get("token", 0))
	if token > 0:
		_last_token = token
		_undo_checksum_ok = false
	_sync_undo_mirror()
	_recompute()
	return result


## Undo the latest successful edit. Refreshes the bridge history so repeated
## calls walk back LIFO until the stack is empty; stale/blocked refusals leave
## the stack intact and report `last_error`.
func undo() -> bool:
	if _world == null or _world.core == null:
		return false
	_sync_undo_mirror()
	var token := _last_token
	if token <= 0:
		return false
	var result: Dictionary = _world.core.terraform_undo(token)
	if not bool(result.get("ok", false)):
		_last_error = _result_reason(result)
		_sync_undo_mirror()
		return false
	_undo_checksum_ok = bool(result.get("checksum_ok", false))
	_last_refund = float(result.get("refund", 0.0))
	_last_error = ""
	_undos += 1
	_sync_undo_mirror()
	if _armed:
		_recompute()
	return true


## Read-only state for the HUD chip, a11y line, and headless smoke.
func state() -> Dictionary:
	var bridge := _bridge_undo_state()
	var depth := int(bridge.get("depth", 0))
	var top_token := int(bridge.get("top_token", _last_token))
	return {
		"armed": _armed,
		"center": [_center.x, _center.y],
		"radius_m": _radius_m,
		"target_height_m": _target_height_m,
		"mode": _mode,
		"valid": _valid,
		"reason": _reason,
		"cost": _cost,
		"cut_m3": _cut_m3,
		"fill_m3": _fill_m3,
		"cell_count": _cell_count,
		"applied": _applied,
		"undos": _undos,
		"has_undo": depth > 0,
		"undo_depth": depth,
		"undo_cap": int(bridge.get("cap", UNDO_CAP)),
		"next_undo_status": str(bridge.get("next_status", "unavailable")),
		"last_refund": float(bridge.get("last_refund", _last_refund)),
		"last_token": top_token,
		"undo_checksum_ok": _undo_checksum_ok,
		"last_error": _last_error,
		"plan": _plan.duplicate(),
	}


func _bridge_undo_state() -> Dictionary:
	if _world == null or _world.core == null:
		return {
			"depth": 1 if _last_token > 0 else 0,
			"cap": UNDO_CAP,
			"top_token": _last_token,
			"next_status": "ready" if _last_token > 0 else "unavailable",
			"last_refund": _last_refund,
		}
	if _world.core.has_method("terraform_undo_state"):
		var result = _world.core.terraform_undo_state()
		if result is Dictionary:
			return result
	return {
		"depth": 1 if _last_token > 0 else 0,
		"cap": UNDO_CAP,
		"top_token": _last_token,
		"next_status": "ready" if _last_token > 0 else "unavailable",
		"last_refund": _last_refund,
	}


func _sync_undo_mirror() -> void:
	var bridge := _bridge_undo_state()
	_last_token = int(bridge.get("top_token", 0))


func _recompute() -> void:
	if _world == null or _world.core == null:
		return
	_plan = _world.core.terraform_preview(
		_seed,
		_center.x,
		_center.y,
		_radius_m,
		_target_height_m,
		_mode
	)
	_valid = bool(_plan.get("ok", false))
	_reason = _result_reason(_plan) if not _valid else ""
	_cost = float(_plan.get("cost", 0.0)) if _valid else 0.0
	_cut_m3 = float(_plan.get("cut_m3", 0.0)) if _valid else 0.0
	_fill_m3 = float(_plan.get("fill_m3", 0.0)) if _valid else 0.0
	_cell_count = int(_plan.get("cell_count", 0)) if _valid else 0
	if _valid:
		_last_error = ""
	_refresh_overlay()


func _refresh_overlay() -> void:
	if _overlay == null or _overlay_mesh == null or _overlay_material == null:
		return
	_overlay.visible = _armed
	if not _armed:
		return
	_overlay_mesh.top_radius = _radius_m
	_overlay_mesh.bottom_radius = _radius_m
	var ground := _height_at(_center.x, _center.y)
	if ground < 0.0:
		ground = 0.0
	_overlay.position = Vector3(_center.x, ground + OVERLAY_LIFT_M, _center.y)
	_overlay_material.albedo_color = VALID_COLOR if _valid else INVALID_COLOR


func _height_at(x: float, z: float) -> float:
	if _world == null or _world.core == null:
		return -1.0
	return float(_world.core.world_height_at(_seed, x, z))


func _result_reason(result: Dictionary) -> String:
	var reason := str(result.get("reason", ""))
	if reason == "":
		reason = str(result.get("error_code", ""))
	if reason == "":
		reason = str(result.get("error", ""))
	return reason
