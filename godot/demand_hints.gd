extends Node3D

## Read-only spatial demand hints overlay.
##
## The F1 dashboard already compares demand with capacity in text. This overlay
## answers "where" without running a second simulation: it reads the dictionaries
## the bridge already exposes and draws flat markers on the terrain.
## - Housing demand: large cells on free land with road frontage, plus free
##   residential lots. Roads and lots are the two shapes the player can build on
##   today.
## - Jobs demand: small cells in a ring beside placements that report job slots
##   and beside industry sites.
##
## Nothing here mutates the world, the simulation, or a save: `refresh()` takes
## the dictionaries the caller read from the bridge, and the module never calls a
## bridge mutator. Marker counts are capped by the missing quantity, so a city
## with a gap of 12 draws at most 12 markers, and the panel can state the exact
## gap it came from.
##
## Reading is bounded (`MAX_ROADS_SCANNED`, `MAX_PLACEMENTS_SCANNED`): a 250k
## placement save must not stall the 0.5 s dashboard cadence. Candidates are
## ordered by bridge id, so the same city always draws the same cells.
##
## Both kinds share one luminance-ordered, colourblind-safe ramp and are told
## apart by size, not hue: housing markers are 9 m boxes, jobs markers are 4 m
## boxes. The ramp runs dark purple (low) to bright yellow (high), so intensity
## survives red-green and blue-yellow deficiency. Brighter means a better
## candidate (closer to the top of the deterministic priority list).
##
## The overlay is static: it never pulses or fades, so Reduced motion (docs/102)
## needs no extra branch, and the markers cannot draw attention away from the
## build ghost.

const OverlayPalette = preload("res://overlay_palette.gd")

const RAMP_STOPS: Array[Color] = [
	Color(0.267, 0.004, 0.329, 0.66),
	Color(0.255, 0.267, 0.529, 0.68),
	Color(0.165, 0.471, 0.557, 0.70),
	Color(0.133, 0.659, 0.518, 0.72),
	Color(0.478, 0.820, 0.318, 0.74),
	Color(0.992, 0.906, 0.145, 0.76),
]

## Per-kind marker budget. The gap is the real cap; this only keeps a runaway
## number from growing the MultiMesh buffer.
const MAX_HOUSING_CELLS := 192
const MAX_JOB_CELLS := 128
## Bounded read budget for one refresh.
const MAX_ROADS_SCANNED := 64
const MAX_PLACEMENTS_SCANNED := 512
const MAX_LOTS_SCANNED := 256
const MAX_OCCUPANCY_CELLS := 4096
const MAX_GROUND_CACHE := 1024

const ROAD_STEP_M := 12.0
const ROAD_SETBACK_M := 1.0
const WORK_RING_M := 10.0
const OCCUPANCY_CELL_M := 8.0
const PLACEMENT_PAD_M := 1.5

const HOUSING_CELL_M := 9.0
const JOB_CELL_M := 4.0
const CELL_HEIGHT_M := 0.06
const LIFT_M := 0.2
const MIN_INTENSITY := 0.2

const STATE_OFF := "off"
const STATE_OK := "ok"
const STATE_EMPTY := "empty"
const STATE_UNAVAILABLE := "unavailable"

const LARGEST_HOUSING := "housing"
const LARGEST_JOBS := "jobs"
const LARGEST_NONE := "none"

var _i18n
var _height_source := Callable()
var _enabled := false
var _state: Dictionary = {}
var _cells: Array[Dictionary] = []
var _ground_cache: Dictionary = {}
var _housing_pool: MultiMeshInstance3D
var _jobs_pool: MultiMeshInstance3D
var _material: StandardMaterial3D
var _palette_mode := "off"
var _ramp_stops: Array[Color] = []


func _init() -> void:
	_ramp_stops = OverlayPalette.demand_ramp(_palette_mode)


func configure(i18n, height_source := Callable()) -> void:
	_i18n = i18n
	_height_source = height_source


## Re-skin the marker ramp without touching geometry or stores.
func set_palette_mode(mode) -> String:
	_palette_mode = OverlayPalette.sanitize_mode(mode)
	_ramp_stops = OverlayPalette.demand_ramp(_palette_mode)
	_apply_pools()
	return _palette_mode


func palette_mode() -> String:
	return _palette_mode


## Current six-stop ramp (exact off table by default).
func ramp_stops() -> Array[Color]:
	return _ramp_stops.duplicate()


func is_enabled() -> bool:
	return _enabled


func set_enabled(value: bool) -> bool:
	_enabled = value
	visible = value
	if not value:
		_cells.clear()
		if _housing_pool != null:
			_housing_pool.visible = false
		if _jobs_pool != null:
			_jobs_pool.visible = false
	return _enabled


func toggle() -> bool:
	return set_enabled(not _enabled)


func state() -> Dictionary:
	return _state.duplicate()


func counts() -> Vector2i:
	return Vector2i(
		int(_state.get("housing_cells", 0)),
		int(_state.get("jobs_cells", 0)),
	)


## CPU-side marker list. Headless MultiMesh reads back black, so the smoke and
## the panel inspect this mirror instead of the GPU buffers.
func hint_cells() -> Array[Dictionary]:
	return _cells.duplicate()


## Rebuild the hint set from bridge dictionaries. Safe to call while the
## overlay is off: the gap numbers still flow to the panel, but no marker is
## generated and nothing is drawn.
## Shared housing/jobs gap math: the demand hints overlay, the F1 panel, and the
## zone heat tint all read the same numbers from one `city_summary()` payload.
static func gaps_from_city(city: Dictionary) -> Dictionary:
	var population := int(city.get("population", 0))
	var housing_capacity := int(city.get("housing_capacity", 0))
	var jobs_capacity := int(city.get("jobs", 0))
	var workers := int(city.get("employed", 0)) + int(city.get("unemployed", 0))
	var city_open := bool(city.get("ok", false))
	var housing_known := city_open and (population > 0 or housing_capacity > 0)
	var jobs_known := city_open and (jobs_capacity > 0 or workers > 0)
	return {
		"available": housing_known or jobs_known,
		"housing_known": housing_known,
		"jobs_known": jobs_known,
		"housing_gap": maxi(population - housing_capacity, 0) if housing_known else 0,
		"jobs_gap": maxi(workers - jobs_capacity, 0) if jobs_known else 0,
		"housing_over": maxi(housing_capacity - population, 0) if housing_known else 0,
		"jobs_over": maxi(jobs_capacity - workers, 0) if jobs_known else 0,
	}


func refresh(
	city: Dictionary,
	roads: Dictionary,
	placements: Dictionary,
	lots := {},
	industry := {}
) -> Dictionary:
	var gaps := gaps_from_city(city)
	var housing_known := bool(gaps["housing_known"])
	var jobs_known := bool(gaps["jobs_known"])
	var housing_gap := int(gaps["housing_gap"])
	var jobs_gap := int(gaps["jobs_gap"])
	var available := bool(gaps["available"])
	var state := {
		"ok": true,
		"enabled": _enabled,
		"available": available,
		"housing_known": housing_known,
		"jobs_known": jobs_known,
		"housing_gap": housing_gap,
		"jobs_gap": jobs_gap,
		"housing_over": int(gaps["housing_over"]),
		"jobs_over": int(gaps["jobs_over"]),
		"housing_cells": 0,
		"jobs_cells": 0,
		"largest": LARGEST_NONE,
		"roads": 0,
		"workplaces": 0,
		"state": STATE_UNAVAILABLE,
	}

	if not available:
		_state = state
		_cells.clear()
		_apply_pools()
		return _state.duplicate()

	if housing_gap > 0:
		state["largest"] = LARGEST_HOUSING
	if jobs_gap > housing_gap:
		state["largest"] = LARGEST_JOBS

	var road_list: Array = roads.get("roads", []) if bool(roads.get("ok", false)) else []
	var placement_list: Array = \
		placements.get("placements", []) if bool(placements.get("ok", false)) else []
	var lot_list: Array = lots.get("lots", []) if bool(lots.get("ok", false)) else []
	var industry_sites: Array = \
		industry.get("sites", []) if bool(industry.get("ok", false)) else []
	state["roads"] = road_list.size()

	if not _enabled or (housing_gap <= 0 and jobs_gap <= 0):
		_cells.clear()
		if _enabled:
			state["state"] = STATE_EMPTY
		else:
			state["state"] = STATE_OFF
		_state = state
		_apply_pools()
		return _state.duplicate()

	_ground_cache.clear()
	var occupancy := _build_occupancy(placement_list)
	var cells: Array[Dictionary] = []
	if housing_gap > 0:
		var housing_limit := mini(housing_gap, MAX_HOUSING_CELLS)
		for cell in _housing_candidates(road_list, lot_list, occupancy, housing_limit):
			cells.append(cell)
	if jobs_gap > 0:
		var jobs_limit := mini(jobs_gap, MAX_JOB_CELLS)
		var anchors := _workplace_anchors(placement_list, industry_sites)
		state["workplaces"] = anchors.size()
		for cell in _job_candidates(anchors, occupancy, jobs_limit):
			cells.append(cell)

	_cells = cells
	var housing_cells := 0
	var jobs_cells := 0
	for cell in cells:
		if str(cell.get("kind", "")) == "housing":
			housing_cells += 1
		else:
			jobs_cells += 1
	state["housing_cells"] = housing_cells
	state["jobs_cells"] = jobs_cells
	state["state"] = STATE_OK if housing_cells > 0 or jobs_cells > 0 else STATE_EMPTY
	_state = state
	_apply_pools()
	return _state.duplicate()


func _housing_candidates(
	road_list: Array,
	lot_list: Array,
	occupancy: Dictionary,
	limit: int
) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var seen: Dictionary = {}
	# Free residential lots are already zoned land, so they come first.
	var lots_sorted := _sorted_by_id(lot_list, MAX_LOTS_SCANNED)
	for lot in lots_sorted:
		if result.size() >= limit:
			break
		if str(lot.get("zone", "")) != "residential":
			continue
		var center: PackedFloat32Array = lot.get("center", PackedFloat32Array())
		if center.size() != 2:
			continue
		var x := float(center[0])
		var z := float(center[1])
		if not _is_free(x, z, occupancy):
			continue
		var key := Vector2i(roundi(x), roundi(z))
		if seen.has(key):
			continue
		seen[key] = true
		result.append(_make_cell("housing", x, z, result.size(), limit))
	# Road frontage: sample each centreline, then both sides of the carriageway.
	var roads_sorted := _sorted_by_id(road_list, MAX_ROADS_SCANNED)
	for road in roads_sorted:
		if result.size() >= limit:
			break
		var start: PackedInt32Array = road.get("start", PackedInt32Array())
		var end: PackedInt32Array = road.get("end", PackedInt32Array())
		if start.size() != 2 or end.size() != 2:
			continue
		var width := float(int(road.get("width_m", 4))) * 0.5
		var setback := width + ROAD_SETBACK_M + HOUSING_CELL_M * 0.5
		var length := absf(float(end[0] - start[0])) + absf(float(end[1] - start[1]))
		if length <= 0.0:
			continue
		var steps := maxi(floori(length / ROAD_STEP_M) + 1, 1)
		for step in steps:
			if result.size() >= limit:
				break
			var t := float(step) / float(maxi(steps - 1, 1))
			var cx := lerpf(float(start[0]), float(end[0]), t)
			var cz := lerpf(float(start[1]), float(end[1]), t)
			var run_x := start[0] != end[0]
			for side in [-1.0, 1.0]:
				if result.size() >= limit:
					break
				var x := cx
				var z := cz
				if run_x:
					z = cz + setback * side
				else:
					x = cx + setback * side
				var key := Vector2i(roundi(x), roundi(z))
				if seen.has(key) or not _is_free(x, z, occupancy):
					continue
				seen[key] = true
				result.append(_make_cell("housing", x, z, result.size(), limit))
	return result


func _job_candidates(
	anchors: Array[Vector2],
	occupancy: Dictionary,
	limit: int
) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var seen: Dictionary = {}
	# Eight compass offsets around each anchor; the radius already clears the
	# anchor footprint, so the markers read as "build jobs next to this".
	var offsets: Array[Vector2] = [
		Vector2(1.0, 0.0), Vector2(-1.0, 0.0), Vector2(0.0, 1.0), Vector2(0.0, -1.0),
		Vector2(0.7071, 0.7071), Vector2(-0.7071, 0.7071),
		Vector2(0.7071, -0.7071), Vector2(-0.7071, -0.7071),
	]
	for anchor in anchors:
		if result.size() >= limit:
			break
		for offset in offsets:
			if result.size() >= limit:
				break
			var x := anchor.x + offset.x * (WORK_RING_M + JOB_CELL_M * 0.5)
			var z := anchor.y + offset.y * (WORK_RING_M + JOB_CELL_M * 0.5)
			var key := Vector2i(roundi(x), roundi(z))
			if seen.has(key) or not _is_free(x, z, occupancy):
				continue
			seen[key] = true
			result.append(_make_cell("jobs", x, z, result.size(), limit))
	return result


func _make_cell(kind: String, x: float, z: float, index: int, limit: int) -> Dictionary:
	var rank := float(index) / float(maxi(limit, 1))
	return {
		"kind": kind,
		"x": x,
		"z": z,
		"intensity": clampf(1.0 - rank, MIN_INTENSITY, 1.0),
	}


func _workplace_anchors(placement_list: Array, industry_sites: Array) -> Array[Vector2]:
	var anchors: Array[Vector2] = []
	var seen: Dictionary = {}
	var placements_sorted := _sorted_by_id(placement_list, MAX_PLACEMENTS_SCANNED)
	for placement in placements_sorted:
		if int(placement.get("job_slots", 0)) <= 0:
			continue
		var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
		if center.size() != 3:
			continue
		_append_anchor(anchors, seen, float(center[0]), float(center[2]))
	# Industry sites are workplaces even when the placement payload is trimmed.
	for site in industry_sites:
		_append_anchor(
			anchors,
			seen,
			float(site.get("center_x", 0.0)),
			float(site.get("center_z", 0.0))
		)
	return anchors


func _append_anchor(anchors: Array[Vector2], seen: Dictionary, x: float, z: float) -> void:
	var key := Vector2i(roundi(x), roundi(z))
	if seen.has(key):
		return
	seen[key] = true
	anchors.append(Vector2(x, z))


## Rounded 8 m occupancy cells covered by committed footprints. Lots stay out:
## a zoned lot is exactly the free space a housing hint should point at.
func _build_occupancy(placement_list: Array) -> Dictionary:
	var occupancy: Dictionary = {}
	var placements_sorted := _sorted_by_id(placement_list, MAX_PLACEMENTS_SCANNED)
	for placement in placements_sorted:
		if occupancy.size() >= MAX_OCCUPANCY_CELLS:
			break
		var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
		var footprint: PackedFloat32Array = \
			placement.get("footprint", PackedFloat32Array())
		if center.size() != 3 or footprint.size() != 2:
			continue
		var half_x := absf(float(footprint[0])) * 0.5 + PLACEMENT_PAD_M
		var half_z := absf(float(footprint[1])) * 0.5 + PLACEMENT_PAD_M
		var min_x := floori((float(center[0]) - half_x) / OCCUPANCY_CELL_M)
		var max_x := floori((float(center[0]) + half_x) / OCCUPANCY_CELL_M)
		var min_z := floori((float(center[2]) - half_z) / OCCUPANCY_CELL_M)
		var max_z := floori((float(center[2]) + half_z) / OCCUPANCY_CELL_M)
		for cx in range(min_x, max_x + 1):
			for cz in range(min_z, max_z + 1):
				occupancy[Vector2i(cx, cz)] = true
	return occupancy


func _is_free(x: float, z: float, occupancy: Dictionary) -> bool:
	return not occupancy.has(_occupancy_key(x, z))


func _occupancy_key(x: float, z: float) -> Vector2i:
	return Vector2i(
		floori(x / OCCUPANCY_CELL_M),
		floori(z / OCCUPANCY_CELL_M)
	)


## Bridge dictionaries carry stable integer ids; a sort keeps the drawn set
## independent of dictionary iteration order.
func _sorted_by_id(items: Array, limit: int) -> Array:
	var sorted := items.duplicate()
	sorted.sort_custom(func(a, b) -> bool:
		return int(a.get("id", 0)) < int(b.get("id", 0)))
	if sorted.size() > limit:
		sorted = sorted.slice(0, limit)
	return sorted


func _ground_at(x: float, z: float) -> float:
	var key := Vector2i(roundi(x), roundi(z))
	if _ground_cache.has(key):
		return float(_ground_cache[key])
	var ground := 0.0
	if _height_source.is_valid():
		var value = _height_source.call(x, z)
		if value is float and is_finite(value) and float(value) >= 0.0:
			ground = float(value)
	if _ground_cache.size() >= MAX_GROUND_CACHE:
		_ground_cache.clear()
	_ground_cache[key] = ground
	return ground


func _ramp_color(intensity: float) -> Color:
	if _ramp_stops.is_empty():
		_ramp_stops = OverlayPalette.demand_ramp(_palette_mode)
	return OverlayPalette.sample_ramp(_ramp_stops, intensity)


func _ensure_material() -> void:
	if _material != null:
		return
	_material = StandardMaterial3D.new()
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.vertex_color_use_as_albedo = true
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED


func _ensure_pool(kind: String) -> MultiMeshInstance3D:
	if kind == "housing" and _housing_pool != null and is_instance_valid(_housing_pool):
		return _housing_pool
	if kind == "jobs" and _jobs_pool != null and is_instance_valid(_jobs_pool):
		return _jobs_pool
	_ensure_material()
	var mesh := BoxMesh.new()
	var cell := HOUSING_CELL_M if kind == "housing" else JOB_CELL_M
	mesh.size = Vector3(cell, CELL_HEIGHT_M, cell)
	var multimesh := MultiMesh.new()
	multimesh.mesh = mesh
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.instance_count = 0
	multimesh.visible_instance_count = 0
	var pool := MultiMeshInstance3D.new()
	pool.name = "HousingDemandHints" if kind == "housing" else "JobsDemandHints"
	pool.multimesh = multimesh
	pool.material_override = _material
	pool.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(pool)
	if kind == "housing":
		_housing_pool = pool
	else:
		_jobs_pool = pool
	return pool


func _apply_pools() -> void:
	if _cells.is_empty():
		if _housing_pool != null:
			_housing_pool.visible = false
		if _jobs_pool != null:
			_jobs_pool.visible = false
		return
	_write_pool("housing")
	_write_pool("jobs")


func _write_pool(kind: String) -> void:
	var transforms: Array[Transform3D] = []
	var colors: Array[Color] = []
	for cell in _cells:
		if str(cell.get("kind", "")) != kind:
			continue
		var x := float(cell.get("x", 0.0))
		var z := float(cell.get("z", 0.0))
		var y := _ground_at(x, z) + LIFT_M
		transforms.append(Transform3D(Basis.IDENTITY, Vector3(x, y, z)))
		colors.append(_ramp_color(float(cell.get("intensity", 0.0))))
	if transforms.is_empty():
		if kind == "housing" and _housing_pool != null:
			_housing_pool.visible = false
		elif kind == "jobs" and _jobs_pool != null:
			_jobs_pool.visible = false
		return
	var pool := _ensure_pool(kind)
	pool.visible = _enabled
	var multimesh := pool.multimesh
	if multimesh.instance_count < transforms.size():
		multimesh.instance_count = transforms.size()
	multimesh.visible_instance_count = transforms.size()
	for index in transforms.size():
		multimesh.set_instance_transform(index, transforms[index])
		multimesh.set_instance_color(index, colors[index])
