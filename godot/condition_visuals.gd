extends Node3D

## Read-only condition wear overlay for completed buildings.
##
## Presentation only. Every `refresh()` derives the overlay from the
## authoritative near-camera `world_placements_near` query (live age-decayed
## `condition`) plus `construction_sites` (to skip open sites). It never writes
## to the bridge, so it cannot change a placement, construction site, treasury,
## population, world checksum, or save.
##
## Thresholds:
## - `condition > 0.75`: pristine, drawn with no overlay at all (no pool node,
##   no instances, no extra draw call; the placement mesh stays untouched).
## - `0.40 < condition <= 0.75`: worn, deterministic damp/stain wall patches.
## - `condition <= 0.40`: damaged, denser wall patches plus cracks and
##   roof-damage slabs.
##
## Patch/mark counts, size, darkness, and opacity step monotonically as
## condition falls. Placement id seeds every offset deterministically, so a
## reload or repeated refresh produces the same transforms and colors. There is
## no animation (Reduced motion adds no branch).
##
## Two presentation-only bounds keep a late-game city cheap:
## - Distance cull: the bridge near query returns only placements within
##   `visible_distance_m` (default 240 m) of the active camera (or explicit
##   origin override) in the world XZ plane, so a 250k-placement city no longer
##   crosses the full placement payload into GDScript. State counts below cover
##   this near query set.
## - Building budget: at most `building_budget` (default 256) in-range degraded
##   buildings are drawn, nearest first with placement id as the tie-break.
## Pristine buildings never consume overlay budget. All selected buildings share
## one pooled `MultiMeshInstance3D` (`BoxMesh` + unshaded vertex-color material).
## When nothing is drawn the pool node is freed, not merely hidden.

const PRISTINE_THRESHOLD := 0.75
const DAMAGED_THRESHOLD := 0.40
const DEFAULT_VISIBLE_DISTANCE_M := 240.0
const DEFAULT_BUILDING_BUDGET := 256
## Bridge-side cap on one near-placement query. Large enough that overlays can
## still apply their own smaller budgets after filtering degraded sites.
const NEAR_QUERY_LIMIT := 8192

const STAIN_COLOR := Color(0.20, 0.17, 0.12)
const CRACK_COLOR := Color(0.05, 0.04, 0.04)
const ROOF_COLOR := Color(0.28, 0.21, 0.15)

var core
var visible_distance_m := DEFAULT_VISIBLE_DISTANCE_M
var building_budget := DEFAULT_BUILDING_BUDGET
var _camera: Node3D
var _visuals: Dictionary = {}
var _signature_digest := "0"
var _last_plan := ""
var _instance_count := 0
var _state: Dictionary = {}
var _multimesh: MultiMesh
var _multimesh_instance: MultiMeshInstance3D
var _mesh: BoxMesh
var _material: StandardMaterial3D

func _init() -> void:
	_state = _empty_state(false)


## Attach the bridge object. Does not read or draw until `refresh()`.
func bind(source) -> void:
	core = source


## Attach the active world camera. A null or freed camera leaves the origin at
## `Vector3.ZERO` (or at an explicit `refresh(origin)` override).
func bind_camera(value) -> void:
	if value is Node3D:
		_camera = value as Node3D
	else:
		_camera = null


## Set the camera-distance cull radius in metres. Non-finite values fall back to
## the default; below zero clamps to zero.
func set_visible_distance_m(value: float) -> void:
	if not is_finite(value):
		visible_distance_m = DEFAULT_VISIBLE_DISTANCE_M
		return
	visible_distance_m = maxf(0.0, value)


## Set the deterministic in-range building budget. Negative values clamp to 0.
func set_building_budget(value: int) -> void:
	building_budget = maxi(0, value)


## Set both bounds at once (`radius_m`, `budget`).
func configure(
	radius_m: float = DEFAULT_VISIBLE_DISTANCE_M,
	budget: int = DEFAULT_BUILDING_BUDGET
) -> void:
	set_visible_distance_m(radius_m)
	set_building_budget(budget)


## Drop every visual and free the pooled MultiMesh. Safe to call with no core.
func clear() -> void:
	_release_pool()
	_visuals.clear()
	_signature_digest = "0"
	_last_plan = ""
	_instance_count = 0
	_state = _empty_state(false)


## Last refresh's counts, bounds, and culling outcome (a copy).
func state() -> Dictionary:
	return _state.duplicate()


## Alias of `state()` for status readers.
func status() -> Dictionary:
	return state()


## Condition class for one value: `pristine`, `worn`, or `damaged`.
static func condition_class(condition: float) -> String:
	if not is_finite(condition):
		return "pristine"
	if condition > PRISTINE_THRESHOLD:
		return "pristine"
	if condition > DAMAGED_THRESHOLD:
		return "worn"
	return "damaged"


## Sorted placement ids currently drawn by the overlay.
func selected_ids() -> Array:
	var ids: Array = _visuals.keys()
	ids.sort()
	return ids


## Number of drawn degraded buildings.
func visual_count() -> int:
	return _visuals.size()


## Total overlay instances in the pooled MultiMesh.
func instance_count() -> int:
	return _instance_count


## True while the pooled MultiMesh node is materialized.
func has_pool() -> bool:
	return _multimesh_instance != null and is_instance_valid(_multimesh_instance)


## Per-building presentation summary for a drawn placement, or `{}` when that
## placement is pristine, incomplete, culled, truncated, or absent.
func building_state(id: int) -> Dictionary:
	var entry = _visuals.get(id)
	if typeof(entry) != TYPE_DICTIONARY:
		return {}
	return (entry as Dictionary).duplicate()


## Stable digest of the drawn degradation state. `"0"` when nothing is drawn.
func signature() -> String:
	return _signature_digest


## Recompute the overlay from bridge state.
##
## Returns `{ ok, buildings, visible, instances, signature, total, incomplete,
## pristine, worn, damaged, degraded, in_range, selected, culled, truncated,
## radius_m, budget }`. A missing bridge clears the overlay and reports
## `ok=false`; it never throws.
func refresh(origin_override = null) -> Dictionary:
	if core == null:
		clear()
		return _result(false)

	var sites := {}
	var site_state = core.construction_sites()
	if typeof(site_state) == TYPE_DICTIONARY:
		for site in site_state.get("sites", []):
			if typeof(site) == TYPE_DICTIONARY:
				sites[int(site.get("id", -1))] = site

	var origin := _resolve_origin(origin_override)
	var radius := maxf(0.0, visible_distance_m)
	var radius_sq := radius * radius
	var placement_state = core.world_placements_near(origin, radius, NEAR_QUERY_LIMIT)
	if typeof(placement_state) != TYPE_DICTIONARY \
			or not bool(placement_state.get("ok", false)):
		clear()
		return _result(false)
	var placements := []
	if typeof(placement_state.get("placements", [])) == TYPE_ARRAY:
		placements = placement_state.get("placements", [])

	var total := 0
	var incomplete := 0
	var pristine := 0
	var worn := 0
	var damaged := 0
	var degraded := 0
	var culled := 0
	var candidates: Array = []
	for raw in placements:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var placement: Dictionary = raw
		var id := int(placement.get("id", -1))
		if id < 0:
			continue
		var site: Dictionary = sites.get(id, {})
		if not site.is_empty() and not bool(site.get("complete", false)):
			incomplete += 1
			continue
		var condition := 1.0
		var raw_condition = placement.get("condition", 1.0)
		if typeof(raw_condition) == TYPE_FLOAT or typeof(raw_condition) == TYPE_INT:
			condition = float(raw_condition)
		if not is_finite(condition):
			condition = 1.0
		condition = clampf(condition, 0.0, 1.0)
		var klass := condition_class(condition)
		total += 1
		if klass == "pristine":
			pristine += 1
			continue
		if klass == "worn":
			worn += 1
		else:
			damaged += 1
		degraded += 1
		var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
		if center.size() != 3:
			culled += 1
			continue
		var center_pos := Vector3(center[0], center[1], center[2])
		var distance_sq := _xz_distance_sq(origin, center_pos)
		if not is_finite(distance_sq) or distance_sq > radius_sq:
			culled += 1
			continue
		candidates.append({
			"id": id,
			"distance_sq": distance_sq,
			"placement": placement,
			"condition": condition,
			"class": klass,
		})

	candidates.sort_custom(_nearest_first)
	var in_range := candidates.size()
	var selected_count := mini(building_budget, in_range)
	var truncated := maxi(0, in_range - selected_count)
	var selected: Array = candidates.slice(0, selected_count)
	selected.sort_custom(_by_id)

	var plan_parts: Array[String] = []
	var keys: Array[String] = []
	for candidate in selected:
		var key := _building_key(candidate)
		keys.append(key)
		plan_parts.append(key)
	var plan := ";".join(plan_parts)
	if plan == _last_plan and has_pool():
		# Same selected set and same quantized conditions/geometry: reuse the
		# pooled MultiMesh (no transform rewrite), but refresh the state counts.
		_update_state(total, incomplete, pristine, worn, damaged, degraded,
			in_range, selected.size(), culled, truncated, radius)
		return _result(true)

	if selected.is_empty():
		_release_pool()
		_visuals.clear()
		_signature_digest = "0"
		_last_plan = ""
		_instance_count = 0
		_update_state(total, incomplete, pristine, worn, damaged, degraded,
			in_range, 0, culled, truncated, radius)
		return _result(true)

	_build_selected(selected, keys, plan)
	_update_state(total, incomplete, pristine, worn, damaged, degraded,
		in_range, selected.size(), culled, truncated, radius)
	return _result(true)


func _update_state(
	total: int, incomplete: int, pristine: int, worn: int, damaged: int,
	degraded: int, in_range: int, visible: int, culled: int, truncated: int,
	radius: float
) -> void:
	_state = {
		"ok": true,
		"total": total,
		"incomplete": incomplete,
		"pristine": pristine,
		"worn": worn,
		"damaged": damaged,
		"degraded": degraded,
		"in_range": in_range,
		"visible": visible,
		"selected": visible,
		"culled": culled,
		"truncated": truncated,
		"instances": _instance_count,
		"radius_m": radius,
		"budget": building_budget,
	}


func _empty_state(ok: bool) -> Dictionary:
	return {
		"ok": ok,
		"total": 0,
		"incomplete": 0,
		"pristine": 0,
		"worn": 0,
		"damaged": 0,
		"degraded": 0,
		"in_range": 0,
		"visible": 0,
		"selected": 0,
		"culled": 0,
		"truncated": 0,
		"instances": 0,
		"radius_m": visible_distance_m,
		"budget": building_budget,
	}


func _result(ok: bool) -> Dictionary:
	var visible := int(_state.get("visible", 0))
	return {
		"ok": ok,
		"buildings": visible,
		"visible": visible,
		"instances": _instance_count,
		"signature": signature(),
		"total": int(_state.get("total", 0)),
		"incomplete": int(_state.get("incomplete", 0)),
		"pristine": int(_state.get("pristine", 0)),
		"worn": int(_state.get("worn", 0)),
		"damaged": int(_state.get("damaged", 0)),
		"degraded": int(_state.get("degraded", 0)),
		"in_range": int(_state.get("in_range", 0)),
		"selected": visible,
		"culled": int(_state.get("culled", 0)),
		"truncated": int(_state.get("truncated", 0)),
		"radius_m": float(_state.get("radius_m", visible_distance_m)),
		"budget": int(_state.get("budget", building_budget)),
	}


static func _xz_distance_sq(origin: Vector3, center: Vector3) -> float:
	var dx := origin.x - center.x
	var dz := origin.z - center.z
	return dx * dx + dz * dz

func _resolve_origin(origin_override) -> Vector3:
	if origin_override is Vector3:
		return origin_override
	if origin_override is Node3D:
		var node := origin_override as Node3D
		if is_instance_valid(node):
			return node.global_position
	if _camera != null:
		if is_instance_valid(_camera):
			return _camera.global_position
		_camera = null
	return Vector3.ZERO


func _nearest_first(a: Dictionary, b: Dictionary) -> bool:
	var da := float(a.get("distance_sq", 0.0))
	var db := float(b.get("distance_sq", 0.0))
	if da != db:
		return da < db
	return int(a.get("id", 0)) < int(b.get("id", 0))


func _by_id(a: Dictionary, b: Dictionary) -> bool:
	return int(a.get("id", 0)) < int(b.get("id", 0))


func _building_key(candidate: Dictionary) -> String:
	var id := int(candidate.get("id", -1))
	var placement: Dictionary = candidate.get("placement", {})
	var bounds: PackedFloat32Array = placement.get("bounds", PackedFloat32Array())
	var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	var width := float(bounds[0]) if bounds.size() == 3 else 0.0
	var height := float(bounds[1]) if bounds.size() == 3 else 0.0
	var depth := float(bounds[2]) if bounds.size() == 3 else 0.0
	var cx := float(center[0]) if center.size() == 3 else 0.0
	var cy := float(center[1]) if center.size() == 3 else 0.0
	var cz := float(center[2]) if center.size() == 3 else 0.0
	var condition := float(candidate.get("condition", 1.0))
	return "%d:%s:%d:%d:%d:%d:%d:%d:%d:%d:%d" % [
		id,
		str(candidate.get("class", "worn")),
		roundi(condition * 1000.0),
		roundi(width * 100.0),
		roundi(height * 100.0),
		roundi(depth * 100.0),
		roundi(cx * 100.0),
		roundi(cy * 100.0),
		roundi(cz * 100.0),
		clampi(int(placement.get("upgrade_tier", 0)), 0, 6),
		roundi(float(placement.get("rotation_deg", 0.0)) * 10.0),
	]


func _build_selected(selected: Array, keys: Array[String], plan: String) -> void:
	_ensure_pool()
	var transforms: Array[Transform3D] = []
	var colors: Array[Color] = []
	_visuals.clear()
	for index in selected.size():
		var candidate: Dictionary = selected[index]
		var id := int(candidate.get("id", -1))
		var overlay := _overlay_for(
			id,
			candidate.get("placement", {}),
			float(candidate.get("condition", 1.0)),
			str(candidate.get("class", "worn"))
		)
		var start := transforms.size()
		var building_transforms: Array = overlay.get("transforms", [])
		var building_colors: Array = overlay.get("colors", [])
		for i in building_transforms.size():
			transforms.append(building_transforms[i])
			colors.append(building_colors[i])
		_visuals[id] = {
			"id": id,
			"class": str(candidate.get("class", "worn")),
			"condition": float(candidate.get("condition", 1.0)),
			"severity": float(overlay.get("severity", 0.0)),
			"wall_patches": int(overlay.get("wall_patches", 0)),
			"cracks": int(overlay.get("cracks", 0)),
			"roof_slabs": int(overlay.get("roof_slabs", 0)),
			"instances": transforms.size() - start,
			"signature": str(overlay.get("signature", "")),
		}
	_instance_count = transforms.size()
	_apply_pool(transforms, colors)
	_last_plan = plan
	if keys.is_empty():
		_signature_digest = "0"
	else:
		_signature_digest = ";".join(keys).sha256_text().substr(0, 16)


func _overlay_for(
	id: int, placement: Dictionary, condition: float, klass: String
) -> Dictionary:
	var bounds: PackedFloat32Array = placement.get("bounds", PackedFloat32Array())
	var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	if bounds.size() != 3 or center.size() != 3:
		return {"transforms": [], "colors": []}
	var width := maxf(float(bounds[0]), 0.5)
	var height := maxf(float(bounds[1]), 0.5)
	var depth := maxf(float(bounds[2]), 0.5)
	var severity := clampf(
		(PRISTINE_THRESHOLD - condition) / PRISTINE_THRESHOLD, 0.0, 1.0
	)
	var tier := clampi(int(placement.get("upgrade_tier", 0)), 0, 6)
	var body_height := height * (1.0 + 0.12 * float(tier))
	var band_height := maxf(0.5, height * 0.10 * float(tier)) if tier > 0 else 0.0
	var eff_height := maxf(body_height + band_height, height)
	var building := Transform3D(
		Basis(Vector3.UP, deg_to_rad(float(placement.get("rotation_deg", 0.0)))),
		Vector3(center[0], center[1], center[2])
	)
	var transforms: Array[Transform3D] = []
	var colors: Array[Color] = []
	var is_damaged := klass == "damaged"

	var wall_patches := (
		5 + floori(severity * 5.0) if is_damaged else 2 + floori(severity * 4.0)
	)
	for i in wall_patches:
		_add_wall_mark(
			id, i, 1, building, width, depth, eff_height, severity, 0.0,
			STAIN_COLOR, transforms, colors
		)

	var cracks := 0
	if is_damaged:
		cracks = 1 + floori(severity * 3.0)
		for i in cracks:
			_add_wall_mark(
				id, i, 20, building, width, depth, eff_height, severity,
				0.32 * (1.0 if i % 2 == 0 else -1.0), CRACK_COLOR,
				transforms, colors
			)

	var roof_slabs := 0
	if is_damaged:
		roof_slabs = 1 + floori(severity * 2.0)
		for i in roof_slabs:
			var sx := clampf(
				width * lerpf(0.18, 0.38, severity)
					* lerpf(0.75, 1.25, _hash01(id, 60 + i * 7)),
				0.3, width * 0.6
			)
			var sz := clampf(
				depth * lerpf(0.18, 0.38, severity)
					* lerpf(0.75, 1.25, _hash01(id, 61 + i * 7)),
				0.3, depth * 0.6
			)
			var max_x := maxf(width * 0.5 - sx * 0.5 - 0.08, 0.0)
			var max_z := maxf(depth * 0.5 - sz * 0.5 - 0.08, 0.0)
			var x := lerpf(-max_x, max_x, _hash01(id, 62 + i * 7))
			var z := lerpf(-max_z, max_z, _hash01(id, 63 + i * 7))
			var yaw := (_hash01(id, 64 + i * 7) - 0.5) * 0.5
			var local_basis := Basis(Vector3.UP, yaw) * Basis.from_scale(
				Vector3(sx, 0.08, sz)
			)
			var pos := Vector3(x, eff_height + 0.02, z)
			transforms.append(_to_world(building, local_basis, pos))
			var brightness := lerpf(0.85, 0.45, severity) \
				* lerpf(0.85, 1.15, _hash01(id, 65 + i * 7))
			var alpha := clampf(lerpf(0.72, 0.95, severity), 0.0, 1.0)
			colors.append(Color(
				ROOF_COLOR.r * brightness,
				ROOF_COLOR.g * brightness,
				ROOF_COLOR.b * brightness,
				alpha
			))

	return {
		"transforms": transforms,
		"colors": colors,
		"severity": severity,
		"wall_patches": wall_patches,
		"cracks": cracks,
		"roof_slabs": roof_slabs,
		"signature": "%s:%d:%d:%d:%d" % [
			klass, wall_patches, cracks, roof_slabs, roundi(severity * 100.0)
		],
	}


func _add_wall_mark(
	id: int, index: int, salt: int, building: Transform3D, width: float,
	depth: float, eff_height: float, severity: float, tilt: float,
	base_color: Color, transforms: Array[Transform3D], colors: Array[Color]
) -> void:
	var face := mini(int(_hash01(id, salt + index * 7) * 4.0), 3)
	var span := width if face <= 1 else depth
	var is_crack := base_color == CRACK_COLOR
	var size_u := 0.0
	var size_v := 0.0
	if is_crack:
		size_u = clampf(0.06 + 0.05 * severity, 0.04, 0.12)
		size_v = clampf(
			eff_height * lerpf(0.35, 0.70, severity)
				* lerpf(0.8, 1.15, _hash01(id, salt + 3 + index * 7)),
			0.35, maxf(eff_height - 0.25, 0.35)
		)
	else:
		size_u = clampf(
			span * lerpf(0.10, 0.18, severity)
				* lerpf(0.75, 1.25, _hash01(id, salt + 3 + index * 7)),
			0.25, span * 0.45
		)
		size_v = clampf(
			eff_height * lerpf(0.05, 0.10, severity)
				* lerpf(0.75, 1.25, _hash01(id, salt + 4 + index * 7)),
			0.18, maxf(eff_height * 0.35, 0.18)
		)
	var max_u := maxf(span * 0.5 - size_u * 0.5 - 0.05, 0.0)
	var u := lerpf(-max_u, max_u, _hash01(id, salt + 1 + index * 7))
	var y_min := minf(size_v * 0.5 + 0.12, eff_height * 0.5)
	var y_max := maxf(eff_height - size_v * 0.5 - 0.12, y_min)
	var y := lerpf(y_min, y_max, _hash01(id, salt + 2 + index * 7))
	var offset := 0.035
	var pos := Vector3.ZERO
	var local_basis: Basis
	if face == 0:
		pos = Vector3(u, y, depth * 0.5 + offset)
		local_basis = Basis(Vector3(0, 0, 1), tilt) * Basis.from_scale(
			Vector3(size_u, size_v, 0.05)
		)
	elif face == 1:
		pos = Vector3(u, y, -depth * 0.5 - offset)
		local_basis = Basis(Vector3(0, 0, 1), -tilt) * Basis.from_scale(
			Vector3(size_u, size_v, 0.05)
		)
	elif face == 2:
		pos = Vector3(width * 0.5 + offset, y, u)
		local_basis = Basis(Vector3(1, 0, 0), tilt) * Basis.from_scale(
			Vector3(0.05, size_v, size_u)
		)
	else:
		pos = Vector3(-width * 0.5 - offset, y, u)
		local_basis = Basis(Vector3(1, 0, 0), -tilt) * Basis.from_scale(
			Vector3(0.05, size_v, size_u)
		)
	transforms.append(_to_world(building, local_basis, pos))
	var brightness := lerpf(0.85, 0.42, severity) \
		* lerpf(0.85, 1.15, _hash01(id, salt + 5 + index * 7))
	var alpha := 0.0
	if is_crack:
		alpha = clampf(lerpf(0.65, 0.95, severity), 0.0, 1.0)
	else:
		alpha = clampf(
			lerpf(0.32, 0.78, severity)
				* lerpf(0.85, 1.15, _hash01(id, salt + 6 + index * 7)),
			0.18, 0.92
		)
	colors.append(Color(
		base_color.r * brightness,
		base_color.g * brightness,
		base_color.b * brightness,
		alpha
	))


func _to_world(building: Transform3D, local_basis: Basis, pos: Vector3) -> Transform3D:
	return Transform3D(
		building.basis * local_basis,
		building.origin + building.basis * pos
	)


func _hash01(id: int, salt: int) -> float:
	var value := ((id + 1) * 73856093) & 0x7fffffff
	value = (value ^ (((salt + 1) * 19349663) & 0x7fffffff)) & 0x7fffffff
	value = (value * 1274126177) & 0x7fffffff
	value = (value ^ (value >> 13)) & 0x7fffffff
	return float(value) / 2147483647.0


func _ensure_pool() -> void:
	if has_pool():
		return
	_mesh = BoxMesh.new()
	_mesh.size = Vector3.ONE
	_material = StandardMaterial3D.new()
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_material.vertex_color_use_as_albedo = true
	_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_material.albedo_color = Color.WHITE
	_mesh.material = _material
	_multimesh = MultiMesh.new()
	_multimesh.mesh = _mesh
	_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_multimesh.use_colors = true
	_multimesh.instance_count = 0
	_multimesh.visible_instance_count = 0
	_multimesh_instance = MultiMeshInstance3D.new()
	_multimesh_instance.name = "ConditionWearInstances"
	_multimesh_instance.multimesh = _multimesh
	_multimesh_instance.material_override = _material
	_multimesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_multimesh_instance.visible = false
	add_child(_multimesh_instance)


func _apply_pool(transforms: Array[Transform3D], colors: Array[Color]) -> void:
	if not has_pool() or transforms.is_empty():
		_release_pool()
		_instance_count = 0
		return
	var count := transforms.size()
	if _multimesh.instance_count < count:
		_multimesh.instance_count = count
	var min_point := Vector3(INF, INF, INF)
	var max_point := Vector3(-INF, -INF, -INF)
	for index in count:
		var transform := transforms[index]
		_multimesh.set_instance_transform(index, transform)
		_multimesh.set_instance_color(index, colors[index])
		var origin := transform.origin
		min_point = min_point.min(origin)
		max_point = max_point.max(origin)
	_multimesh.visible_instance_count = count
	var pad := 3.0
	_multimesh.custom_aabb = AABB(
		min_point - Vector3(pad, pad, pad),
		(max_point - min_point) + Vector3(pad * 2.0, pad * 2.0, pad * 2.0)
	)
	_multimesh_instance.visible = true


func _release_pool() -> void:
	if _multimesh_instance != null and is_instance_valid(_multimesh_instance):
		_multimesh_instance.free()
	_multimesh_instance = null
	_multimesh = null
	_mesh = null
	_material = null
	_instance_count = 0
