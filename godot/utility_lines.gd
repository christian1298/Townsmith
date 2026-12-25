extends Node3D

## Read-only utility line overlay (docs/100 B-26, docs/101).
##
## The F1 dashboard says how much water and power the city has. This overlay
## answers "who is connected to what": for every operational water or power
## site it draws one thin line from the site centre to each placement inside the
## site radius, coloured by kind (water blue, power gold). It reads only the
## dictionaries the bridge already exposes (`utilities_state()`,
## `world_placements_compact()`) and never calls a bridge mutator, so it cannot change
## the simulation, an economy tick, a save, or a checksum.
##
## Links are the same predicate the utility store uses for coverage: squared XZ
## distance from the site centre is <= `radius_m^2`. A site still under
## construction (`build_days_remaining > 0`) draws nothing; that is also the
## store's own `is_operational()` rule.
##
## Two bounds keep a late-game city cheap:
## - `MAX_SEGMENTS` caps drawn lines. Everything past the cap is counted in the
##   returned `aggregated` field (never silently dropped), so the legend can
##   state the real total.
## - `MAX_SITES_SCANNED` / `MAX_PLACEMENTS_SCANNED` bound the read.
##
## Everything is ordered by bridge id (sites, then placements), so the same
## city always yields the same lines and the same instance order. Lines are
## static: no pulse, no fade, so Reduced motion (docs/102) needs no branch and
## the overlay never pulls attention from the build ghost.

const OverlayPalette = preload("res://overlay_palette.gd")
const COLOR_WATER := Color(0.25, 0.65, 0.95)
const COLOR_POWER := Color(0.95, 0.8, 0.25)

## Per-refresh draw budget. Past this the links are aggregated, not drawn.
const MAX_SEGMENTS := 2000
## Bounded read budget for one refresh.
const MAX_SITES_SCANNED := 64
const MAX_PLACEMENTS_SCANNED := 4096

## Segment cross-section in metres and the height a line is lifted above the
## site/placement centres, so it reads as a service connection rather than a
## ground decal.
const LINE_THICKNESS_M := 0.22
const LINE_LIFT_M := 0.4
const MIN_LINK_M := 0.5

const STATE_OFF := "off"
const STATE_OK := "ok"
const STATE_EMPTY := "empty"
const STATE_UNAVAILABLE := "unavailable"

const LEGEND_KEY := "base.ui.utility_lines.legend"
const EMPTY_KEY := "base.ui.utility_lines.empty"
const OFF_KEY := "base.ui.utility_lines.off"
const UNAVAILABLE_KEY := "base.ui.utility_lines.unavailable"

var _i18n
var _enabled := false
var _state: Dictionary = {}
## CPU-side mirror. Headless MultiMesh reads back black, so the smoke and the
## legend inspect this list instead of the GPU buffers.
var _segments: Array[Dictionary] = []
## Colours written to the pooled instances; headless MultiMesh reads back
## black, so the smoke checks this CPU-side mirror of the real draw colours.
var _colors: Array[Color] = []
var _pool: MultiMeshInstance3D
var _material: StandardMaterial3D
var _mesh: BoxMesh
var _palette_mode := "off"


func configure(i18n) -> void:
	_i18n = i18n


## Re-skin existing line instances and legend for a colour mode without
## reading or writing any bridge store.
func set_palette_mode(mode) -> String:
	_palette_mode = OverlayPalette.sanitize_mode(mode)
	if not _segments.is_empty():
		_apply_pool()
	return _palette_mode


func palette_mode() -> String:
	return _palette_mode


func is_enabled() -> bool:
	return _enabled


func set_enabled(value: bool) -> bool:
	_enabled = value
	visible = value
	if not value:
		_clear_pool()
	return _enabled


func toggle() -> bool:
	return set_enabled(not _enabled)


func state() -> Dictionary:
	return _state.duplicate()


func segments() -> Array[Dictionary]:
	return _segments.duplicate()


## Instance colours actually written this refresh, in the same order as
## `segments()`. Empty whenever nothing is drawn.
func colors() -> Array[Color]:
	return _colors.duplicate()


## Drawn line count, split by kind. `Vector2i(water, power)`.
func counts() -> Vector2i:
	return Vector2i(
		int(_state.get("water_lines", 0)),
		int(_state.get("power_lines", 0)),
	)


func segment_count() -> int:
	return _segments.size()


## Localized one-line legend: the drawn counts per kind plus the aggregated
## remainder. Never invented: an off/empty/unavailable overlay names that state
## instead of printing zeros.
func legend_text() -> String:
	if _i18n == null:
		return ""
	var state_code := str(_state.get("state", STATE_UNAVAILABLE))
	if state_code == STATE_OFF:
		return _i18n.t(OFF_KEY)
	if state_code == STATE_UNAVAILABLE:
		return _i18n.t(UNAVAILABLE_KEY)
	if state_code == STATE_EMPTY:
		return _i18n.t(EMPTY_KEY)
	return _i18n.t(LEGEND_KEY, {
		"water": _i18n.format_int(int(_state.get("water_lines", 0))),
		"power": _i18n.format_int(int(_state.get("power_lines", 0))),
		"aggregated": _i18n.format_int(int(_state.get("aggregated", 0))),
	})


## Rebuild the overlay from bridge dictionaries. Safe to call while hidden: the
## counts still reach the legend, but no instance is generated.
func refresh(
	utilities: Dictionary,
	placements: Dictionary,
	construction := {}
) -> Dictionary:
	var utilities_open := bool(utilities.get("ok", false)) and bool(utilities.get("open", false))
	var placements_open := bool(placements.get("ok", false)) and bool(placements.get("open", false))
	var available := utilities_open and placements_open
	var state := {
		"ok": true,
		"enabled": _enabled,
		"available": available,
		"state": STATE_UNAVAILABLE,
		"water_sites": 0,
		"power_sites": 0,
		"skipped_sites": 0,
		"water_lines": 0,
		"power_lines": 0,
		"aggregated": 0,
		"placements": 0,
	}

	if not _enabled:
		_segments.clear()
		state["state"] = STATE_OFF
		_state = state
		_apply_pool()
		return _state.duplicate()

	if not available:
		_state = state
		_segments.clear()
		_apply_pool()
		return _state.duplicate()

	var placement_list: Array = placements.get("placements", [])
	var construction_index := _construction_index(construction)
	var sites := _sorted_sites(utilities.get("sites", []))
	var targets := _served_targets(placement_list, construction_index)
	state["placements"] = targets.size()

	var segments: Array[Dictionary] = []
	var water_lines := 0
	var power_lines := 0
	var aggregated := 0
	var skipped_sites := 0
	for site in sites:
		var kind := str(site.get("kind", ""))
		if kind != "water" and kind != "power":
			continue
		if float(site.get("build_days_remaining", 0.0)) > 0.0:
			skipped_sites += 1
			continue
		var radius := float(site.get("radius_m", 0.0))
		if radius <= 0.0:
			skipped_sites += 1
			continue
		if kind == "water":
			state["water_sites"] = int(state.get("water_sites", 0)) + 1
		else:
			state["power_sites"] = int(state.get("power_sites", 0)) + 1
		var origin := Vector3(
			float(site.get("center_x", 0.0)),
			float(site.get("center_y", 0.0)) + LINE_LIFT_M,
			float(site.get("center_z", 0.0))
		)
		var site_id := int(site.get("placement_id", -1))
		for target in targets:
			# A site's own building is not a connection; a zero-length link
			# would draw a stub on top of the site marker.
			if int(target.get("id", -1)) == site_id:
				continue
			var point: Vector3 = target.get("point", Vector3.ZERO)
			if _distance_sq(origin, point) > radius * radius:
				continue
			if not _is_finite(origin) or not _is_finite(point):
				continue
			if segments.size() >= MAX_SEGMENTS:
				aggregated += 1
				continue
			segments.append({
				"kind": kind,
				"site_id": site_id,
				"target_id": int(target.get("id", -1)),
				"from": origin,
				"to": point,
			})
			if kind == "water":
				water_lines += 1
			else:
				power_lines += 1

	_segments = segments
	state["water_lines"] = water_lines
	state["power_lines"] = power_lines
	state["aggregated"] = aggregated
	state["skipped_sites"] = skipped_sites
	state["state"] = (
		STATE_OK if water_lines > 0 or power_lines > 0 or aggregated > 0 else STATE_EMPTY
	)
	_state = state
	_apply_pool()
	return _state.duplicate()


## Completed placements only, id-sorted. A placement still under construction
## is not served yet, so it draws nothing; a missing construction row (older
## save, smoke fixture) counts as completed, matching `_first_hour_coverage_state`.
func _served_targets(placement_list: Array, construction_index: Dictionary) -> Array[Dictionary]:
	var sorted := placement_list.duplicate()
	sorted.sort_custom(func(a, b) -> bool:
		return int(a.get("id", 0)) < int(b.get("id", 0)))
	if sorted.size() > MAX_PLACEMENTS_SCANNED:
		sorted = sorted.slice(0, MAX_PLACEMENTS_SCANNED)
	var result: Array[Dictionary] = []
	for placement in sorted:
		var id := int(placement.get("id", -1))
		if id < 0:
			continue
		var site: Dictionary = construction_index.get(id, {})
		if not site.is_empty() and not bool(site.get("complete", false)):
			continue
		var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
		if center.size() != 3:
			continue
		result.append({
			"id": id,
			"point": Vector3(
				float(center[0]),
				float(center[1]) + LINE_LIFT_M,
				float(center[2])
			),
		})
	return result


## Sites in a stable order: kind first, then bridge id. The utility payload
## emits water before power, so the drawn order is identical to the payload.
func _sorted_sites(sites: Array) -> Array:
	var sorted := sites.duplicate()
	sorted.sort_custom(func(a, b) -> bool:
		var kind_a := str(a.get("kind", ""))
		var kind_b := str(b.get("kind", ""))
		if kind_a != kind_b:
			return kind_a < kind_b
		return int(a.get("placement_id", 0)) < int(b.get("placement_id", 0)))
	if sorted.size() > MAX_SITES_SCANNED:
		sorted = sorted.slice(0, MAX_SITES_SCANNED)
	return sorted


## `{placement_id: {complete: bool}}` from `construction_sites()`. An absent or
## closed payload is empty, which means "treat placements as completed".
func _construction_index(construction: Dictionary) -> Dictionary:
	var index: Dictionary = {}
	if not bool(construction.get("ok", false)):
		return index
	for site in construction.get("sites", []):
		var id := int(site.get("placement_id", site.get("id", -1)))
		if id < 0:
			continue
		index[id] = {"complete": bool(site.get("complete", false))}
	return index


func _distance_sq(a: Vector3, b: Vector3) -> float:
	var dx := a.x - b.x
	var dz := a.z - b.z
	return dx * dx + dz * dz


func _is_finite(value: Vector3) -> bool:
	return is_finite(value.x) and is_finite(value.y) and is_finite(value.z)


func _color_for(kind: String) -> Color:
	var colors := OverlayPalette.utility_lines(_palette_mode)
	return colors["power"] if kind == "power" else colors["water"]


func _ensure_material() -> void:
	if _material != null:
		return
	_material = StandardMaterial3D.new()
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.vertex_color_use_as_albedo = true
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED


## One unit box reused for every link: the instance transform scales it to the
## link length along X and to `LINE_THICKNESS_M` on Y/Z, so a 2000-segment
## overlay still costs one mesh and one draw.
func _ensure_pool() -> MultiMeshInstance3D:
	if _pool != null and is_instance_valid(_pool):
		return _pool
	_ensure_material()
	_mesh = BoxMesh.new()
	_mesh.size = Vector3(1.0, LINE_THICKNESS_M, LINE_THICKNESS_M)
	var multimesh := MultiMesh.new()
	multimesh.mesh = _mesh
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.instance_count = 0
	multimesh.visible_instance_count = 0
	_pool = MultiMeshInstance3D.new()
	_pool.name = "UtilityLines"
	_pool.multimesh = multimesh
	_pool.material_override = _material
	_pool.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_pool)
	return _pool


func _clear_pool() -> void:
	_colors.clear()
	if _pool == null or not is_instance_valid(_pool):
		return
	_pool.visible = false
	_pool.multimesh.visible_instance_count = 0


func _apply_pool() -> void:
	if _segments.is_empty():
		_clear_pool()
		return
	var pool := _ensure_pool()
	pool.visible = _enabled
	var multimesh := pool.multimesh
	if multimesh.instance_count < _segments.size():
		multimesh.instance_count = _segments.size()
	multimesh.visible_instance_count = _segments.size()
	_colors.clear()
	for index in _segments.size():
		var segment: Dictionary = _segments[index]
		var from: Vector3 = segment.get("from", Vector3.ZERO)
		var to: Vector3 = segment.get("to", Vector3.ZERO)
		var length := maxf(from.distance_to(to), MIN_LINK_M)
		var basis := Basis.IDENTITY.scaled(Vector3(length, 1.0, 1.0))
		# Aim the box's local X axis along the link, then sit it at the midpoint.
		var direction := (to - from).normalized()
		if direction.length_squared() > 0.0:
			var axis := Vector3.RIGHT.cross(direction)
			if axis.length_squared() > 0.000001:
				basis = Basis(axis.normalized(), Vector3.RIGHT.angle_to(direction)) \
					* Basis.IDENTITY.scaled(Vector3(length, 1.0, 1.0))
		var midpoint := (from + to) * 0.5
		multimesh.set_instance_transform(
			index, Transform3D(basis, midpoint)
		)
		multimesh.set_instance_color(
			index, _color_for(str(segment.get("kind", "")))
		)
		_colors.append(_color_for(str(segment.get("kind", ""))))
