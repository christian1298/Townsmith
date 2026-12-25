extends Node3D

## Procedural in-world construction phase visuals (D-023).
##
## Presentation only. Every `refresh()` recomputes the scene from the
## authoritative bridge state (`construction_sites` + the near-camera
## `world_placements_near` query), so a pause, a reload, or a save/load round
## trip cannot desync the overlay from the simulation: there is no stored ghost
## geometry to restore. The module never writes to the bridge, so it cannot
## change a site, placement, treasury, population, world checksum, or save.
##
## Phase coverage: `survey` draws nothing; `foundation` through `inspection` add
## a foundation slab, a rising shell, material piles, a scaffold frame, and a
## crane mast; `complete` draws nothing so the finished building is left to the
## existing placement mesh.
##
## A site node is rebuilt only when its derived key (phase, quantized progress,
## delivered-material ratio, footprint) changes. A refresh while the simulation
## is paused is therefore a no-op, and a construction tick only pays for sites
## that actually moved. Geometry is offset slightly inside the existing
## progress-scaled blueprint mesh to avoid z-fighting with it.
##
## Two presentation-only bounds keep a late-game city cheap:
## - Distance cull: the bridge near query returns only placements whose centre
##   is within `visible_distance_m` (default 240 m, matching the weather
##   layer's `MAX_VISIBLE_DISTANCE_M`) of the active camera position in the
##   world XZ plane, so a 250k-placement city no longer crosses the full
##   placement payload into GDScript.
## - Site budget: at most `site_budget` (default 256) in-range sites are drawn,
##   nearest first; equal distances break ties by placement id ascending. Only
##   selected sites build/keep nodes; the rest are counted, never silently
##   dropped. `refresh()` and `state()` report `total`, `in_range`, `selected`,
##   `culled`, `truncated`, and `dropped` so tests and HUD/debug readouts can
##   see the real counts (`total == selected + culled + truncated`,
##   `dropped == culled + truncated`).

const PHASE_RANK := {
	"survey": 0,
	"foundation": 1,
	"structure": 2,
	"envelope": 3,
	"utilities": 4,
	"finish": 5,
	"inspection": 6,
	"complete": 7,
}

const SLAB_HEIGHT := 0.12
const WALL_THICKNESS := 0.12
const WALL_INSET := 0.08
const SCAFFOLD_OFFSET := 0.12
const PILE_MIN_SCALE := 0.15
const PILE_CLEAR_RATIO := 0.05
## Default camera-distance radius in metres. Matches `weather.gd`'s aggregate
## visibility cutoff so both world overlays switch off at the same zoom scale.
const DEFAULT_VISIBLE_DISTANCE_M := 240.0
## Default cap on simultaneously drawn active sites. Nearest in-range sites win
## so a dense city keeps the sites the player can actually read.
const DEFAULT_SITE_BUDGET := 256
## Bridge-side cap on one near-placement query. Large enough that overlays can
## still apply their own smaller budgets after filtering active/degraded sites.
const NEAR_QUERY_LIMIT := 8192

var core
var visible_distance_m := DEFAULT_VISIBLE_DISTANCE_M
var site_budget := DEFAULT_SITE_BUDGET
var _camera: Node3D
var _sites: Dictionary = {}
var _keys: Dictionary = {}
var _signature := ""
var _materials: Dictionary = {}
var _state: Dictionary = {}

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

## Set the deterministic in-range draw budget. Negative values clamp to zero.
func set_site_budget(value: int) -> void:
	site_budget = maxi(0, value)

## Set both bounds at once (`radius_m`, `budget`).
func configure(radius_m: float = DEFAULT_VISIBLE_DISTANCE_M, budget: int = DEFAULT_SITE_BUDGET) -> void:
	set_visible_distance_m(radius_m)
	set_site_budget(budget)

## Drop every visual. Safe to call with no core.
func clear() -> void:
	for node in _sites.values():
		if is_instance_valid(node):
			node.free()
	_sites.clear()
	_keys.clear()
	_signature = ""
	_state = _empty_state(false)

## Last refresh's counts, bounds, and camera culling outcome. A copy, so callers
## (tests, HUD, debug) cannot mutate the overlay's recorded state.
func state() -> Dictionary:
	return _state.duplicate()

## Alias of `state()` for status readers.
func status() -> Dictionary:
	return state()

## Sorted placement ids currently drawn.
func selected_ids() -> Array:
	var ids: Array = _sites.keys()
	ids.sort()
	return ids

## Read-only alias of `selected_ids()` for callers that describe the overlay
## as a retained set.
func retained_ids() -> Array:
	return selected_ids()

## Number of drawn construction sites (at most `budget()`).
func visible_count() -> int:
	return _sites.size()

## Configured maximum number of simultaneously drawn sites.
func budget() -> int:
	return site_budget

## Sites present in the bridge but not drawn this refresh (`culled` far sites
## plus `truncated` in-range sites beyond the budget).
func dropped_count() -> int:
	return int(_state.get("culled", 0)) + int(_state.get("truncated", 0))

func _nearest_first(a: Dictionary, b: Dictionary) -> bool:
	var da := float(a.get("distance_sq", 0.0))
	var db := float(b.get("distance_sq", 0.0))
	if da != db:
		return da < db
	return int(a.get("id", 0)) < int(b.get("id", 0))

func _by_id(a: Dictionary, b: Dictionary) -> bool:
	return int(a.get("id", 0)) < int(b.get("id", 0))

## Recompute the visible sites from bridge state.
##
## Draws at most `site_budget` active sites within `visible_distance_m` of the
## bound camera (or `origin_override` when supplied as a Vector3/Node3D), nearest
## first with placement id as the tie-break. The placement scan only retains
## entries for active site ids, so a 250k-placement city does not allocate a
## full placement map on every refresh. Returns
## `{ ok, sites, meshes, signature, total, in_range, selected, culled,
##    truncated, dropped, radius_m, budget }`. A missing bridge or a failed read
## clears the overlay and reports `ok=false`; it never throws.
func refresh(origin_override = null) -> Dictionary:
	if core == null:
		clear()
		return _result(false)

	var site_state = core.construction_sites()
	var active_sites := {}
	if typeof(site_state) == TYPE_DICTIONARY:
		for site in site_state.get("sites", []):
			var id := int(site.get("id", -1))
			var phase := str(site.get("phase", "survey"))
			var rank := int(PHASE_RANK.get(phase, 0))
			# Survey has no visible work yet; complete removes the overlay.
			if id < 0 or rank < 1 or rank > 6:
				continue
			active_sites[id] = site

	var origin := _resolve_origin(origin_override)
	var radius := maxf(0.0, visible_distance_m)
	var radius_sq := radius * radius
	var placement_state = core.world_placements_near(origin, radius, NEAR_QUERY_LIMIT)
	if typeof(placement_state) != TYPE_DICTIONARY \
			or not bool(placement_state.get("ok", false)):
		clear()
		return _result(false)

	# Total tracks every active site; the bridge already removed placements
	# beyond the radius, so the remainder is counted as culled below.
	var total := active_sites.size()
	var candidates: Array = []
	if not active_sites.is_empty():
		var placements = placement_state.get("placements", [])
		if typeof(placements) == TYPE_ARRAY:
			for placement in placements:
				if typeof(placement) != TYPE_DICTIONARY:
					continue
				var id := int(placement.get("id", -1))
				if not active_sites.has(id):
					continue
				var site: Dictionary = active_sites[id]
				var phase := str(site.get("phase", "survey"))
				var center: PackedFloat32Array = placement.get(
					"center", PackedFloat32Array()
				)
				var center_pos := Vector3.ZERO
				if center.size() == 3:
					center_pos = Vector3(center[0], center[1], center[2])
				var distance_sq := _xz_distance_sq(origin, center_pos)
				if not is_finite(distance_sq) or distance_sq > radius_sq:
					continue
				candidates.append({
					"id": id,
					"distance_sq": distance_sq,
					"site": site,
					"placement": placement,
					"phase": phase,
				})
	var culled := maxi(0, total - candidates.size())

	# Deterministic nearest-first ordering: squared distance, then placement id.
	# Only the in-range candidates are ordered; sites outside the radius were
	# already counted and never become nodes.
	candidates.sort_custom(_nearest_first)
	var in_range := candidates.size()
	var selected_count := mini(site_budget, in_range)
	var truncated := maxi(0, in_range - selected_count)
	var selected: Array = candidates.slice(0, selected_count)
	# Build/sign in placement-id order so the signature depends on the selected
	# set, not on the camera-dependent distance order.
	selected.sort_custom(_by_id)

	var seen := {}
	var keys: Array[String] = []
	var meshes := 0
	for candidate in selected:
		var id: int = int(candidate.get("id", -1))
		var placement: Dictionary = candidate.get("placement", {})
		var site: Dictionary = candidate.get("site", {})
		var phase: String = str(candidate.get("phase", "survey"))
		var key := _site_key(id, placement, site, phase)
		seen[id] = true
		keys.append(key)
		if _sites.has(id) and str(_keys.get(id, "")) == key and is_instance_valid(_sites[id]):
			meshes += _mesh_count(_sites[id])
			continue
		if _sites.has(id) and is_instance_valid(_sites[id]):
			(_sites[id] as Node).free()
		var node := _build_site(id, placement, site, phase)
		_sites[id] = node
		_keys[id] = key
		meshes += _mesh_count(node)

	for id in _sites.keys().duplicate():
		if seen.has(id):
			continue
		if is_instance_valid(_sites[id]):
			(_sites[id] as Node).free()
		_sites.erase(id)
		_keys.erase(id)

	_signature = ";".join(keys)
	var drawn := _sites.size()
	_state = {
		"ok": true,
		"total": total,
		"in_range": in_range,
		"selected": drawn,
		"culled": culled,
		"truncated": truncated,
		"dropped": culled + truncated,
		"radius_m": radius,
		"budget": site_budget,
	}
	return _result(true, meshes)

func _empty_state(ok: bool) -> Dictionary:
	return {
		"ok": ok,
		"total": 0,
		"in_range": 0,
		"selected": 0,
		"culled": 0,
		"truncated": 0,
		"dropped": 0,
		"radius_m": visible_distance_m,
		"budget": site_budget,
	}

func _result(ok: bool, meshes := 0) -> Dictionary:
	var drawn := int(_state.get("selected", 0))
	return {
		"ok": ok,
		"sites": drawn,
		"meshes": meshes,
		"signature": signature(),
		"total": int(_state.get("total", 0)),
		"in_range": int(_state.get("in_range", 0)),
		"selected": drawn,
		"culled": int(_state.get("culled", 0)),
		"truncated": int(_state.get("truncated", 0)),
		"dropped": int(_state.get("dropped", 0)),
		"radius_m": float(_state.get("radius_m", visible_distance_m)),
		"budget": int(_state.get("budget", site_budget)),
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

## The site pivot for one placement id, or null.
func node_for(id: int) -> Node3D:
	var node = _sites.get(id)
	if node == null or not is_instance_valid(node):
		return null
	return node

## Number of drawn construction sites.
func visual_count() -> int:
	return _sites.size()

## Total `MeshInstance3D` parts across every site.
func mesh_count() -> int:
	var total := 0
	for node in _sites.values():
		if is_instance_valid(node):
			total += _mesh_count(node)
	return total

## Stable digest of the drawn state (phase + quantized progress per site).
func signature() -> String:
	if _signature == "":
		return "0"
	return _signature.sha256_text().substr(0, 16)

func _site_key(id: int, placement: Dictionary, site: Dictionary, phase: String) -> String:
	var bounds: PackedFloat32Array = placement.get("bounds", PackedFloat32Array())
	var width := float(bounds[0]) if bounds.size() == 3 else 0.0
	var height := float(bounds[1]) if bounds.size() == 3 else 0.0
	var depth := float(bounds[2]) if bounds.size() == 3 else 0.0
	var progress := clampf(float(site.get("progress", 0.0)), 0.0, 1.0)
	var required := maxf(float(site.get("materials_required", 0)), 1.0)
	var ratio := clampf(float(site.get("materials_delivered", 0)) / required, 0.0, 1.0)
	return "%d:%s:%d:%d:%d:%d:%d" % [
		id,
		phase,
		roundi(progress * 1000.0),
		roundi(ratio * 100.0),
		roundi(width * 10.0),
		roundi(height * 10.0),
		roundi(depth * 10.0),
	]

func _build_site(id: int, placement: Dictionary, site: Dictionary, phase: String) -> Node3D:
	var bounds: PackedFloat32Array = placement.get("bounds", PackedFloat32Array())
	var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	var width := maxf(float(bounds[0]) if bounds.size() == 3 else 6.0, 0.5)
	var height := maxf(float(bounds[1]) if bounds.size() == 3 else 6.0, 0.5)
	var depth := maxf(float(bounds[2]) if bounds.size() == 3 else 6.0, 0.5)
	var progress := clampf(float(site.get("progress", 0.0)), 0.0, 1.0)
	var rank := int(PHASE_RANK.get(phase, 0))

	var root := Node3D.new()
	root.name = "ConstructionSite%d" % id
	if center.size() == 3:
		root.position = Vector3(center[0], center[1], center[2])
	root.rotation_degrees = Vector3(0.0, float(placement.get("rotation_deg", 0)), 0.0)
	root.set_meta("placement_id", id)
	root.set_meta("phase", phase)

	var shell_fraction := _shell_fraction(rank, progress)
	var shell_height := clampf(height * shell_fraction, 0.25, height)

	# Foundation slab, sitting on the placement foundation.
	_add_box(
		root,
		"FoundationSlab",
		Vector3(width * 0.98, SLAB_HEIGHT, depth * 0.98),
		Vector3(0.0, SLAB_HEIGHT * 0.5, 0.0),
		_material("shell")
	)

	# Rising shell walls, held just inside the progress-scaled placement mesh.
	var shell := Node3D.new()
	shell.name = "Shell"
	root.add_child(shell)
	var inner_width := maxf(width - WALL_INSET * 2.0, 0.2)
	var inner_depth := maxf(depth - WALL_INSET * 2.0, 0.2)
	var wall_z := maxf(depth * 0.5 - WALL_INSET, 0.1)
	var wall_x := maxf(width * 0.5 - WALL_INSET, 0.1)
	_add_box(
		shell, "WallNorth",
		Vector3(inner_width, shell_height, WALL_THICKNESS),
		Vector3(0.0, shell_height * 0.5, -wall_z), _material("shell")
	)
	_add_box(
		shell, "WallSouth",
		Vector3(inner_width, shell_height, WALL_THICKNESS),
		Vector3(0.0, shell_height * 0.5, wall_z), _material("shell")
	)
	_add_box(
		shell, "WallWest",
		Vector3(WALL_THICKNESS, shell_height, inner_depth),
		Vector3(-wall_x, shell_height * 0.5, 0.0), _material("shell")
	)
	_add_box(
		shell, "WallEast",
		Vector3(WALL_THICKNESS, shell_height, inner_depth),
		Vector3(wall_x, shell_height * 0.5, 0.0), _material("shell")
	)

	# Delivered material pile: shrinks as the site consumes its stockpile.
	var required := maxf(float(site.get("materials_required", 0)), 1.0)
	var outstanding := clampf(
		1.0 - float(site.get("materials_delivered", 0)) / required, 0.0, 1.0
	)
	if rank <= 3 and outstanding > PILE_CLEAR_RATIO:
		var piles := Node3D.new()
		piles.name = "MaterialPiles"
		root.add_child(piles)
		var pile_x := width * 0.5 + 0.75
		var pile_z := maxf(depth * 0.5 - 0.6, 0.3)
		var sand := lerpf(PILE_MIN_SCALE, 0.9, outstanding)
		var brick := lerpf(PILE_MIN_SCALE, 0.7, outstanding)
		_add_box(
			piles, "SandPile", Vector3(sand, sand * 0.55, sand),
			Vector3(pile_x, sand * 0.275, pile_z), _material("pile_sand")
		)
		_add_box(
			piles, "BrickPile", Vector3(brick, brick * 0.45, brick * 0.8),
			Vector3(pile_x + sand + 0.35, brick * 0.225, pile_z), _material("pile_brick")
		)
		_add_box(
			piles, "TimberPile", Vector3(brick * 0.5, brick * 0.3, brick * 1.4),
			Vector3(pile_x + 0.2, brick * 0.15, pile_z - sand - 0.55), _material("scaffold")
		)

	# Scaffold frame, one bay taller than the shell.
	if rank >= 2:
		var scaffold := Node3D.new()
		scaffold.name = "Scaffold"
		root.add_child(scaffold)
		var post_height := minf(height + 0.8, maxf(shell_height + 0.6, 1.2))
		var post_x := width * 0.5 + SCAFFOLD_OFFSET
		var post_z := depth * 0.5 + SCAFFOLD_OFFSET
		for side_x in [-1.0, 1.0]:
			for side_z in [-1.0, 1.0]:
				_add_box(
					scaffold, "Post", Vector3(0.12, post_height, 0.12),
					Vector3(side_x * post_x, post_height * 0.5, side_z * post_z),
					_material("scaffold")
				)
		for level in [0.45, 0.9]:
			var rail_y := post_height * float(level)
			_add_box(
				scaffold, "Rail", Vector3(post_x * 2.0 + 0.12, 0.09, 0.09),
				Vector3(0.0, rail_y, post_z), _material("scaffold")
			)
			_add_box(
				scaffold, "Rail", Vector3(post_x * 2.0 + 0.12, 0.09, 0.09),
				Vector3(0.0, rail_y, -post_z), _material("scaffold")
			)
			_add_box(
				scaffold, "Rail", Vector3(0.09, 0.09, post_z * 2.0 + 0.12),
				Vector3(post_x, rail_y, 0.0), _material("scaffold")
			)
			_add_box(
				scaffold, "Rail", Vector3(0.09, 0.09, post_z * 2.0 + 0.12),
				Vector3(-post_x, rail_y, 0.0), _material("scaffold")
			)

	# Crane mast and jib while the frame and envelope are erected.
	if rank >= 2 and rank <= 4:
		var crane := Node3D.new()
		crane.name = "Crane"
		root.add_child(crane)
		var mast_height := minf(height + 3.0, 14.0)
		var mast_x := -(width * 0.5 + 1.5)
		var mast_z := -(depth * 0.5 + 1.0)
		var jib_length := clampf(width * 0.75, 2.5, 8.0)
		_add_box(
			crane, "Mast", Vector3(0.26, mast_height, 0.26),
			Vector3(mast_x, mast_height * 0.5, mast_z), _material("crane")
		)
		_add_box(
			crane, "Jib", Vector3(jib_length, 0.16, 0.16),
			Vector3(mast_x + jib_length * 0.5, mast_height, mast_z),
			_material("crane")
		)
		_add_box(
			crane, "CounterJib", Vector3(1.4, 0.14, 0.14),
			Vector3(mast_x - 0.7, mast_height, mast_z), _material("crane")
		)
		var hook_y := mast_height - minf(mast_height * 0.35, 4.0)
		var hook_x := mast_x + jib_length * 0.6
		_add_box(
			crane, "HookLine", Vector3(0.05, mast_height - hook_y, 0.05),
			Vector3(hook_x, (mast_height + hook_y) * 0.5, mast_z), _material("crane")
		)
		_add_box(
			crane, "HookBlock", Vector3(0.28, 0.3, 0.28),
			Vector3(hook_x, hook_y, mast_z), _material("crane")
		)

	add_child(root)
	return root

## Share of the building height the shell has reached at a phase.
func _shell_fraction(rank: int, progress: float) -> float:
	match rank:
		1:
			return 0.08 + 0.06 * progress
		2:
			return 0.16 + 0.40 * progress
		3:
			return 0.58 + 0.22 * progress
		4:
			return 0.80 + 0.12 * progress
		5:
			return 0.92 + 0.06 * progress
		6:
			return 0.99
	return 0.0

func _add_box(
	parent: Node3D,
	node_name: String,
	size: Vector3,
	position: Vector3,
	material: StandardMaterial3D
) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var instance := MeshInstance3D.new()
	instance.name = node_name
	instance.mesh = mesh
	instance.position = position
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(instance)
	return instance

func _mesh_count(node: Node) -> int:
	var total := 1 if node is MeshInstance3D else 0
	for child in node.get_children():
		total += _mesh_count(child)
	return total

func _material(kind: String) -> StandardMaterial3D:
	if _materials.has(kind):
		return _materials[kind]
	var material := StandardMaterial3D.new()
	material.roughness = 1.0
	material.metallic = 0.0
	match kind:
		"shell":
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			material.albedo_color = Color(0.78, 0.72, 0.60, 0.82)
			material.cull_mode = BaseMaterial3D.CULL_DISABLED
		"scaffold":
			material.albedo_color = Color(0.52, 0.38, 0.22)
		"crane":
			material.albedo_color = Color(0.92, 0.66, 0.12)
			material.emission_enabled = true
			material.emission = Color(0.35, 0.22, 0.02)
		"pile_sand":
			material.albedo_color = Color(0.80, 0.72, 0.46)
		"pile_brick":
			material.albedo_color = Color(0.62, 0.30, 0.22)
		_:
			material.albedo_color = Color(0.7, 0.7, 0.7)
	_materials[kind] = material
	return material
