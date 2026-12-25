extends Node3D

## Presentation-only night window overlay.
##
## One pooled `MultiMeshInstance3D` of small unshaded quads draws lit windows
## on completed residential, commercial/workplace, civic/service/public, and
## industrial buildings. The overlay reads the bridge, never writes it, and
## adds no save field or checksum: every `refresh()` rebuilds the pool from the
## near-camera `world_placements_near` query, `construction_sites`, and
## `population_state`; `update()` only dims the shared material and toggles
## visibility from the simulated clock. Placements beyond `visible_distance_m`
## (default 240 m, matching the weather and other world overlays) stay dark.
##
## Classification precedence is stable and uses placement payload fields only
## (`resident_capacity`, `job_slots`, plus whole-word tokens from `blueprint_id`,
## `name`, and optional `category`/`kind`/`service_kind`/`tags` payload fields):
## 1. residential: `resident_capacity > 0` (an empty home is dimmed to
##    `UNOCCUPIED_DIM`);
## 2. park/road/non-building tokens stay dark;
## 3. civic/service/public/landmark tokens are civic;
## 4. industrial/production/worker tokens are industrial;
## 5. remaining workplaces (`job_slots > 0`) keep the existing commercial kind;
## 6. everything else is dark.
##
## Colours:
## - residential and commercial keep the warm `WARM_COLOR`;
## - civic/service/public buildings use cool white `CIVIC_COLOR`;
## - industrial buildings use amber `INDUSTRIAL_COLOR`;
## - construction sites stay dark; parks, roads, and non-buildings stay dark.
##
## Light fades in from dusk (0.75) to midnight (0.0) and out toward dawn (0.25),
## using the same day fraction as `day_night.gd`; `day_night = false` turns the
## overlay fully off; rain and snow dim the shared material by type/intensity.
##
## Caps stay bounded by `MAX_BUILDINGS` and `MAX_WINDOWS`. Eligible near
## buildings are sorted deterministically by kind priority (residential,
## commercial, civic, industrial) then placement id, so overflow is stable
## across refreshes and never thrashes. The default caps are unchanged;
## `set_caps()` only exists for the headless contract.
##
## The overlay is a world node, not a HUD item, so photo-mode filters still
## render it and simply tint it with the rest of the frame.
##
## The window mesh and material are built in code; there is no texture, `.tres`,
## or imported asset.

const DayNight = preload("res://day_night.gd")

const WARM_COLOR := Color(1.0, 0.72, 0.38)
const CIVIC_COLOR := Color(0.72, 0.86, 1.0)
const INDUSTRIAL_COLOR := Color(1.0, 0.52, 0.18)
const UNOCCUPIED_DIM := 0.35
const RAIN_DIM := 0.65
const SNOW_DIM := 0.80
const DUSK_FRACTION := 0.75
const DAWN_FRACTION := 0.25
const WINDOWS_PER_BUILDING := 4
const MAX_BUILDINGS := 4096
const MAX_WINDOWS := MAX_BUILDINGS * WINDOWS_PER_BUILDING
const WINDOW_OFFSET_M := 0.06
const MIN_LEVEL := 0.0001
## Default near-camera radius in metres, matching the construction/condition
## overlays and the weather layer visibility cutoff.
const DEFAULT_VISIBLE_DISTANCE_M := 240.0
## Bridge-side cap on one near-placement query (must cover eligible buildings
## plus ineligible near buildings before the MAX_BUILDINGS cap applies).
const NEAR_QUERY_LIMIT := 8192

const PARK_ROAD_TOKENS := [
	"park", "garden", "green", "playground", "plaza", "square", "parking",
	"road", "street", "bridge", "highway", "rail", "railway", "track", "path",
	"trail", "avenue", "boulevard", "lane", "sidewalk",
]
const CIVIC_TOKENS := [
	"civic", "service", "public", "school", "clinic", "hospital", "university",
	"college", "library", "museum", "town", "hall", "courthouse", "court",
	"police", "fire", "landmark", "monument", "cathedral", "memorial", "obelisk",
	"castle", "government", "administration", "station", "sanitation", "welfare",
]
const INDUSTRIAL_TOKENS := [
	"industrial", "industry", "factory", "sawmill", "mill", "mine", "quarry",
	"refinery", "foundry", "smelter", "warehouse", "production", "worker",
	"workers", "plant", "power", "data", "manufacturing", "manufacturer",
	"dock", "shipyard", "works", "lumberyard", "lumber", "logging",
]

var core
var multimesh: MultiMesh
var multimesh_instance: MultiMeshInstance3D
var material: StandardMaterial3D

## CPU-side mirror, because headless MultiMesh reads back black.
var building_levels: Dictionary = {}
var building_kinds: Dictionary = {}
var building_colors: Dictionary = {}
var current_strength := 0.0
var last_night_factor := 0.0
var last_weather_dim := 1.0
var enabled := true
## Defaults are the exported caps; `set_caps()` lets the headless contract
## exercise overflow deterministically without allocating thousands of rows.
var max_buildings := MAX_BUILDINGS
var max_windows := MAX_WINDOWS
var visible_distance_m := DEFAULT_VISIBLE_DISTANCE_M
var _camera: Node3D

var _window_count := 0
var _lit := false
var _window_levels: PackedFloat32Array = PackedFloat32Array()
var _window_building_ids: PackedInt64Array = PackedInt64Array()
var _window_colors: Array[Color] = []
var _transforms: Array[Transform3D] = []
var _signature_parts: PackedStringArray = PackedStringArray()
var _signature_digest := "0"


func _init() -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	material = StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	material.albedo_color = WARM_COLOR
	quad.material = material

	multimesh = MultiMesh.new()
	multimesh.mesh = quad
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.instance_count = 0
	multimesh.visible_instance_count = 0

	multimesh_instance = MultiMeshInstance3D.new()
	multimesh_instance.name = "NightWindowLights"
	multimesh_instance.multimesh = multimesh
	multimesh_instance.material_override = material
	multimesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	multimesh_instance.visible = false
	add_child(multimesh_instance)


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


## Override the deterministic pool caps for tests. Normal gameplay keeps
## `MAX_BUILDINGS` and `MAX_WINDOWS`.
func set_caps(buildings: int, windows: int) -> void:
	max_buildings = maxi(0, buildings)
	max_windows = maxi(0, windows)


## Stable kind colour before occupancy and clock/weather strength.
static func kind_color(kind: String) -> Color:
	match kind:
		"civic":
			return CIVIC_COLOR
		"industrial":
			return INDUSTRIAL_COLOR
		_:
			return WARM_COLOR


static func _kind_priority(kind: String) -> int:
	match kind:
		"residential":
			return 0
		"commercial":
			return 1
		"civic":
			return 2
		"industrial":
			return 3
		_:
			return 4


static func _placement_tokens(placement: Dictionary) -> PackedStringArray:
	var parts: PackedStringArray = PackedStringArray()
	for key in ["blueprint_id", "name", "category", "kind", "service_kind", "type"]:
		var value = placement.get(key, "")
		if typeof(value) == TYPE_STRING or typeof(value) == TYPE_STRING_NAME:
			var text := str(value).to_lower()
			if text != "":
				parts.append(text)
	var tags = placement.get("tags", [])
	if typeof(tags) == TYPE_ARRAY or typeof(tags) == TYPE_PACKED_STRING_ARRAY:
		for tag in tags:
			if typeof(tag) == TYPE_STRING or typeof(tag) == TYPE_STRING_NAME:
				var text := str(tag).to_lower()
				if text != "":
					parts.append(text)
	var normalized := " ".join(parts)
	for separator in [":", "_", "-", "/", ".", ",", ";", "|", "(", ")", "[", "]", "{", "}"]:
		normalized = normalized.replace(separator, " ")
	return normalized.split(" ", false)


static func _has_any_token(tokens: PackedStringArray, wanted: Array) -> bool:
	for token in tokens:
		if wanted.has(token):
			return true
	return false


## Classify one placement payload into a stable kind (`residential`,
## `commercial`, `civic`, `industrial`, or `other`).
static func building_kind(placement: Dictionary) -> String:
	if int(placement.get("resident_capacity", 0)) > 0:
		return "residential"
	var tokens := _placement_tokens(placement)
	if _has_any_token(tokens, PARK_ROAD_TOKENS):
		return "other"
	if _has_any_token(tokens, CIVIC_TOKENS):
		return "civic"
	if _has_any_token(tokens, INDUSTRIAL_TOKENS):
		return "industrial"
	if int(placement.get("job_slots", 0)) > 0:
		return "commercial"
	return "other"


## Light strength in [0, 1] for a day fraction: 0 at noon, ramping up from
## dusk to midnight, then down from midnight to dawn. Smoothstep avoids a hard
## pop at the horizon.
static func night_factor(sim_seconds: float, cycle_enabled: bool) -> float:
	if not cycle_enabled:
		return 0.0
	var fraction := DayNight.fraction_for(sim_seconds)
	if fraction >= DUSK_FRACTION:
		return smoothstep(0.0, 1.0, (fraction - DUSK_FRACTION) / (1.0 - DUSK_FRACTION))
	if fraction <= DAWN_FRACTION:
		return smoothstep(0.0, 1.0, 1.0 - fraction / DAWN_FRACTION)
	return 0.0


## Weather dimming multiplier: clear is 1.0, rain drops to 0.65, snow to 0.80,
## lerped by the current intensity. Unknown types are neutral.
static func weather_dim(weather_type, intensity) -> float:
	var token := str(weather_type).strip_edges().to_lower()
	var clamped := 0.0
	if typeof(intensity) == TYPE_INT or typeof(intensity) == TYPE_FLOAT:
		var value := float(intensity)
		if is_finite(value):
			clamped = clampf(value, 0.0, 1.0)
	var dimmed := 1.0
	if token == "rain":
		dimmed = RAIN_DIM
	elif token == "snow":
		dimmed = SNOW_DIM
	return lerpf(1.0, dimmed, clamped)


## Rebuild the window pool from authoritative bridge state. Returns
## `snapshot()`. Missing bridge clears the overlay. Never writes the bridge.
func refresh(origin_override = null) -> Dictionary:
	_clear_windows()
	if core == null:
		return snapshot()

	var query_origin := _resolve_origin(origin_override)
	var radius := maxf(0.0, visible_distance_m)
	var placement_state = core.world_placements_near(
		query_origin, radius, NEAR_QUERY_LIMIT
	)
	if typeof(placement_state) != TYPE_DICTIONARY \
			or not bool(placement_state.get("ok", false)):
		return snapshot()
	var placements: Array = []
	if typeof(placement_state.get("placements", [])) == TYPE_ARRAY:
		placements = placement_state.get("placements", [])
	var sites := {}
	var site_state = core.construction_sites()
	if typeof(site_state) == TYPE_DICTIONARY:
		for site in site_state.get("sites", []):
			sites[int(site.get("id", -1))] = site
	var residents_by_id := {}
	var population_state = core.population_state()
	if typeof(population_state) == TYPE_DICTIONARY:
		for household in population_state.get("households", []):
			residents_by_id[int(household.get("placement_id", -1))] = \
				int(household.get("residents", 0))

	var candidates: Array[Dictionary] = []
	for placement in placements:
		if typeof(placement) != TYPE_DICTIONARY:
			continue
		var id := int(placement.get("id", -1))
		if id < 0:
			continue
		var kind := building_kind(placement)
		if kind == "other":
			continue
		var site: Dictionary = sites.get(id, {})
		# An open construction site is dark; a missing record is a legacy
		# completed placement and stays eligible.
		if not site.is_empty() and not bool(site.get("complete", false)):
			continue
		var level := 1.0
		if kind == "residential":
			level = 1.0 if int(residents_by_id.get(id, 0)) > 0 else UNOCCUPIED_DIM
		candidates.append({
			"id": id,
			"kind": kind,
			"level": level,
			"placement": placement,
			"priority": _kind_priority(kind),
		})
	candidates.sort_custom(_candidate_before)

	var building_total := 0
	var building_limit := maxi(0, max_buildings)
	var window_limit := maxi(0, max_windows)
	for candidate in candidates:
		if building_total >= building_limit or _window_count >= window_limit:
			break
		var id := int(candidate["id"])
		var kind := str(candidate["kind"])
		var level := float(candidate["level"])
		var placement: Dictionary = candidate["placement"]
		var transforms := _window_transforms(placement)
		if transforms.is_empty():
			continue
		var color := kind_color(kind)
		building_levels[id] = level
		building_kinds[id] = kind
		building_colors[id] = color
		_signature_parts.append("%d:%s:%d" % [id, kind, roundi(level * 100.0)])
		for index in transforms.size():
			var transform: Transform3D = transforms[index]
			_transforms.append(transform)
			_window_levels.append(level)
			_window_colors.append(color)
			_window_building_ids.append(id)
			_window_count += 1
			_signature_parts.append("%d:%d:%d:%d:%d:%d" % [
				roundi(transform.origin.x * 100.0),
				roundi(transform.origin.y * 100.0),
				roundi(transform.origin.z * 100.0),
				roundi(transform.basis.x.length() * 100.0),
				roundi(transform.basis.y.length() * 100.0),
				roundi(atan2(transform.basis.z.x, transform.basis.z.z) * 1000.0),
			])
			if _window_count >= window_limit:
				break
		building_total += 1

	if _signature_parts.is_empty():
		_signature_digest = "0"
	else:
		_signature_digest = ";".join(_signature_parts).sha256_text().substr(0, 16)

	if _window_count > 0:
		if multimesh.instance_count < _window_count:
			multimesh.instance_count = _window_count
		var min_point := Vector3(INF, INF, INF)
		var max_point := Vector3(-INF, -INF, -INF)
		for index in _window_count:
			var transform := _transforms[index]
			multimesh.set_instance_transform(index, transform)
			var level := _window_levels[index]
			var color := _window_colors[index]
			multimesh.set_instance_color(index, Color(
				color.r * level, color.g * level, color.b * level, 1.0
			))
			var origin := transform.origin
			min_point = min_point.min(origin)
			max_point = max_point.max(origin)
		var half := 1.5
		multimesh.custom_aabb = AABB(
			min_point - Vector3(half, half, half),
			(max_point - min_point) + Vector3(half * 2.0, half * 2.0, half * 2.0)
		)
	else:
		multimesh.custom_aabb = AABB()
	_apply_strength()
	return snapshot()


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


func _candidate_before(left: Dictionary, right: Dictionary) -> bool:
	var left_priority := int(left["priority"])
	var right_priority := int(right["priority"])
	if left_priority != right_priority:
		return left_priority < right_priority
	return int(left["id"]) < int(right["id"])


func _clear_windows() -> void:
	building_levels.clear()
	building_kinds.clear()
	building_colors.clear()
	_window_levels = PackedFloat32Array()
	_window_colors.clear()
	_window_building_ids = PackedInt64Array()
	_transforms.clear()
	_signature_parts = PackedStringArray()
	_signature_digest = "0"
	_window_count = 0
	_lit = false
	if multimesh != null:
		multimesh.visible_instance_count = 0
		multimesh.custom_aabb = AABB()
	if multimesh_instance != null:
		multimesh_instance.visible = false


## Drop every window and release the pooled MultiMesh buffer. Safe to call
## with no core; a later `refresh()` rebuilds the overlay deterministically.
func clear() -> Dictionary:
	_clear_windows()
	if multimesh != null:
		multimesh.instance_count = 0
	_apply_strength()
	return snapshot()


## Apply the simulated clock and weather. Returns true when a value changed.
## `force` skips the same-input short circuit (setup/smoke).
func update(
	sim_seconds: float,
	cycle_enabled: bool,
	weather_type: String = "clear",
	weather_intensity: float = 0.0,
	force := false
) -> bool:
	var night := night_factor(sim_seconds, cycle_enabled)
	var dim := weather_dim(weather_type, weather_intensity)
	var strength := night * dim
	if not force and enabled == cycle_enabled \
			and is_equal_approx(night, last_night_factor) \
			and is_equal_approx(dim, last_weather_dim) \
			and is_equal_approx(strength, current_strength):
		return false
	enabled = cycle_enabled
	last_night_factor = night
	last_weather_dim = dim
	current_strength = strength
	_apply_strength()
	return true


func _apply_strength() -> void:
	_lit = current_strength > MIN_LEVEL and _window_count > 0
	if material != null:
		# The shared material carries clock/weather strength as white; per-window
		# kind colour and occupancy ride on the MultiMesh vertex colours.
		material.albedo_color = Color(
			current_strength, current_strength, current_strength, 1.0
		)
	if multimesh != null:
		multimesh.visible_instance_count = _window_count if _lit else 0
	if multimesh_instance != null:
		multimesh_instance.visible = _lit


func is_lit() -> bool:
	return _lit


func window_count() -> int:
	return _window_count


func lit_window_count() -> int:
	return _window_count if _lit else 0


func building_level(id: int) -> float:
	return float(building_levels.get(id, 0.0))


func building_strength(id: int) -> float:
	return building_level(id) * current_strength


func building_color(id: int) -> Color:
	if not building_colors.has(id):
		return Color(0.0, 0.0, 0.0, 1.0)
	return building_colors[id]


## Kind-tinted colour of one pooled window after occupancy and current strength.
func window_color(index: int) -> Color:
	if index < 0 or index >= _window_count:
		return Color(0.0, 0.0, 0.0, 1.0)
	var base := _window_colors[index]
	var level := _window_levels[index] * current_strength
	return Color(
		base.r * level, base.g * level, base.b * level, 1.0
	)


func window_building_id(index: int) -> int:
	if index < 0 or index >= _window_count:
		return -1
	return int(_window_building_ids[index])


## Stable digest of the drawn windows, kinds, and occupancy levels.
func signature() -> String:
	return _signature_digest


## Copy of the current state; used by the headless contract and debug overlays.
func snapshot() -> Dictionary:
	return {
		"ok": core != null,
		"enabled": enabled,
		"lit": _lit,
		"night_factor": last_night_factor,
		"weather_dim": last_weather_dim,
		"strength": current_strength,
		"buildings": building_levels.size(),
		"windows": _window_count,
		"visible_windows": _window_count if _lit else 0,
		"building_levels": building_levels.duplicate(true),
		"building_kinds": building_kinds.duplicate(true),
		"building_colors": building_colors.duplicate(true),
		"signature": signature(),
	}


func _window_transforms(placement: Dictionary) -> Array[Transform3D]:
	var bounds: PackedFloat32Array = placement.get("bounds", PackedFloat32Array())
	var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	if bounds.size() != 3 or center.size() != 3:
		return []
	var width := float(bounds[0])
	var height := float(bounds[1])
	var depth := float(bounds[2])
	if not (is_finite(width) and is_finite(height) and is_finite(depth)):
		return []
	width = maxf(width, 0.5)
	height = maxf(height, 0.5)
	depth = maxf(depth, 0.5)
	if not (is_finite(center[0]) and is_finite(center[1]) and is_finite(center[2])):
		return []
	var window_w := clampf(minf(width, depth) * 0.22, 0.4, 1.1)
	var window_h := clampf(height * 0.24, 0.5, 1.3)
	var window_y := clampf(
		height * 0.55,
		window_h * 0.5 + 0.3,
		maxf(height - window_h * 0.5, window_h * 0.5 + 0.3)
	)
	var building_basis := Basis(
		Vector3.UP, deg_to_rad(float(placement.get("rotation_deg", 0)))
	)
	var building_origin := Vector3(center[0], center[1], center[2])
	var scale_basis := Basis(
		Vector3.RIGHT * window_w, Vector3.UP * window_h, Vector3.BACK
	)
	var sides := [
		[0.0, Vector3(0.0, window_y, depth * 0.5 + WINDOW_OFFSET_M)],
		[PI, Vector3(0.0, window_y, -depth * 0.5 - WINDOW_OFFSET_M)],
		[PI * 0.5, Vector3(width * 0.5 + WINDOW_OFFSET_M, window_y, 0.0)],
		[-PI * 0.5, Vector3(-width * 0.5 - WINDOW_OFFSET_M, window_y, 0.0)],
	]
	var out: Array[Transform3D] = []
	for side in sides:
		var side_basis := Basis(Vector3.UP, float(side[0])) * scale_basis
		var local := Transform3D(side_basis, side[1])
		out.append(Transform3D(building_basis, building_origin) * local)
	return out
