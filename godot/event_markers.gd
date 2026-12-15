extends Node3D

## Procedural in-world markers for scheduled city events.
##
## Presentation only. Every `sync()` rebuilds the markers from the event rows
## the bridge projects in `events_state()`, so a 1 Hz refresh is a no-op when
## the rows are unchanged, a completed event loses its marker, and loading a
## save rebuilds the same markers from the authoritative state. Nothing here
## writes to the bridge or simulation.
##
## Each upcoming/active event gets one warm pole + banner + beacon at its
## world cell. Festival, Market, and Fair use distinct warm banner colors. The
## beacon pulses only while Reduced motion is off; `tick()` reads
## `MenuSettings.ensure_reduced_motion_loaded()` fresh so a settings edit
## applies without a reload.

const MenuSettings = preload("res://menu_settings.gd")

const KIND_COLORS := {
	"festival": Color(0.95, 0.30, 0.42),
	"market": Color(0.98, 0.62, 0.18),
	"fair": Color(0.98, 0.84, 0.25),
}
const FALLBACK_COLOR := Color(0.98, 0.62, 0.18)
const POLE_HEIGHT := 8.0
const POLE_RADIUS := 0.14
const BANNER_SIZE := Vector3(2.6, 1.2, 0.12)
const BEACON_RADIUS := 0.45
const STACK_OFFSET := 2.4
const PULSE_HZ := 0.6
const PULSE_AMPLITUDE := 0.14

var core
var seed := 0
var pulse_phase := 0.0
var pulse_value := 0.0

var _markers: Dictionary = {}
var _keys: Dictionary = {}
var _signature := ""
var _materials: Dictionary = {}
var _pole_mat: StandardMaterial3D


## Attach the bridge and seed used only for the ground height under a cell.
func bind(source, world_seed: int = 0) -> void:
	core = source
	seed = world_seed


## Rebuild markers from `{id, kind, status, x, z, start_day, end_day}` rows.
## Unchanged rows keep their existing nodes; removed events lose their nodes.
func sync(rows: Array) -> void:
	var seen := {}
	var keys: Array[String] = []
	var cell_stacks := {}
	for row in rows:
		if not (row is Dictionary):
			continue
		var id := int(row.get("id", -1))
		if id < 0:
			continue
		var kind := str(row.get("kind", ""))
		var status := str(row.get("status", "upcoming"))
		var x := float(row.get("x", 0.0))
		var z := float(row.get("z", 0.0))
		var start_day := int(row.get("start_day", 0))
		var end_day := int(row.get("end_day", start_day + 1))
		var cell_key := "%.2f:%.2f" % [x, z]
		var stack_index := int(cell_stacks.get(cell_key, 0))
		cell_stacks[cell_key] = stack_index + 1
		var key := "%d|%s|%s|%.2f|%.2f|%d|%d|%d" % [
			id, kind, status, x, z, start_day, end_day, stack_index,
		]
		seen[id] = true
		keys.append(key)
		if _markers.has(id) and str(_keys.get(id, "")) == key \
				and is_instance_valid(_markers[id]):
			continue
		_remove_marker(id)
		var node := _build_marker(
			id, kind, status, x, z, start_day, end_day, stack_index
		)
		_markers[id] = node
		_keys[id] = key
		add_child(node)
	for id in _markers.keys().duplicate():
		if not seen.has(id):
			_remove_marker(id)
	_signature = ";".join(keys)


## Drop every marker node and reset the pulse phase. Safe to call repeatedly.
func clear() -> void:
	for id in _markers.keys().duplicate():
		_remove_marker(id)
	_markers.clear()
	_keys.clear()
	_signature = ""
	pulse_phase = 0.0
	pulse_value = 0.0


## Advance the beacon pulse. Reduced motion pins the pulse at its rest scale.
func tick(delta: float) -> void:
	if MenuSettings.ensure_reduced_motion_loaded():
		if pulse_phase != 0.0 or pulse_value != 0.0:
			pulse_phase = 0.0
			pulse_value = 0.0
			_apply_pulse(0.0)
		return
	pulse_phase = fmod(pulse_phase + maxf(delta, 0.0), 1000.0)
	pulse_value = sin(pulse_phase * TAU * PULSE_HZ)
	_apply_pulse(pulse_value)


func marker_count() -> int:
	var count := 0
	for node in _markers.values():
		if is_instance_valid(node):
			count += 1
	return count


## Deterministic summary of the currently drawn markers, sorted by event id.
func marker_state() -> Array:
	var ids: Array = _markers.keys()
	ids.sort()
	var result: Array = []
	for id in ids:
		var node = _markers[id]
		if node == null or not is_instance_valid(node):
			continue
		var beacon := (node as Node).get_node_or_null("Beacon") as MeshInstance3D
		result.append({
			"id": int(id),
			"kind": str((node as Node).get_meta("kind", "")),
			"status": str((node as Node).get_meta("status", "")),
			"cell": (node as Node).get_meta("cell", Vector2.ZERO),
			"start_day": int((node as Node).get_meta("start_day", 0)),
			"end_day": int((node as Node).get_meta("end_day", 0)),
			"color": (node as Node).get_meta("color", Color.WHITE),
			"beacon_scale": float(beacon.scale.x) if beacon != null else 0.0,
		})
	return result


func kind_color(kind: String) -> Color:
	return KIND_COLORS.get(kind, FALLBACK_COLOR)


func _build_marker(
	id: int,
	kind: String,
	status: String,
	x: float,
	z: float,
	start_day: int,
	end_day: int,
	stack_index: int,
) -> Node3D:
	var root := Node3D.new()
	root.name = "EventMarker%d" % id
	var color := kind_color(kind)
	root.position = Vector3(x, _ground_height(x, z) + STACK_OFFSET * stack_index, z)
	root.set_meta("event_id", id)
	root.set_meta("kind", kind)
	root.set_meta("status", status)
	root.set_meta("cell", Vector2(x, z))
	root.set_meta("start_day", start_day)
	root.set_meta("end_day", end_day)
	root.set_meta("color", color)

	var material := _material_for(kind)
	var pole := MeshInstance3D.new()
	pole.name = "Pole"
	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = POLE_RADIUS
	pole_mesh.bottom_radius = POLE_RADIUS * 1.25
	pole_mesh.height = POLE_HEIGHT
	pole.mesh = pole_mesh
	pole.material_override = _pole_material()
	pole.position = Vector3(0.0, POLE_HEIGHT * 0.5, 0.0)
	root.add_child(pole)

	var banner := MeshInstance3D.new()
	banner.name = "Banner"
	var banner_mesh := BoxMesh.new()
	banner_mesh.size = BANNER_SIZE
	banner.mesh = banner_mesh
	banner.material_override = material
	banner.position = Vector3(BANNER_SIZE.x * 0.5, POLE_HEIGHT - 0.7, 0.0)
	root.add_child(banner)

	var beacon := MeshInstance3D.new()
	beacon.name = "Beacon"
	var beacon_mesh := SphereMesh.new()
	beacon_mesh.radius = BEACON_RADIUS
	beacon_mesh.height = BEACON_RADIUS * 2.0
	beacon.mesh = beacon_mesh
	beacon.material_override = material
	beacon.position = Vector3(0.0, POLE_HEIGHT + BEACON_RADIUS + 0.1, 0.0)
	root.add_child(beacon)
	return root


func _material_for(kind: String) -> StandardMaterial3D:
	if _materials.has(kind):
		return _materials[kind]
	var color := kind_color(kind)
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.55
	material.emission_enabled = true
	material.emission = color
	material.emission_energy_multiplier = 1.8
	_materials[kind] = material
	return material


func _pole_material() -> StandardMaterial3D:
	if _pole_mat != null:
		return _pole_mat
	_pole_mat = StandardMaterial3D.new()
	_pole_mat.albedo_color = Color(0.27, 0.19, 0.14)
	_pole_mat.roughness = 0.8
	return _pole_mat


func _ground_height(x: float, z: float) -> float:
	if core == null:
		return 0.0
	var ground = core.world_height_at(seed, x, z)
	if ground == null:
		return 0.0
	return maxf(float(ground), 0.0)


func _remove_marker(id: int) -> void:
	var node = _markers.get(id)
	if node != null and is_instance_valid(node):
		(node as Node).free()
	_markers.erase(id)
	_keys.erase(id)


func _apply_pulse(value: float) -> void:
	var scale_factor := 1.0 + PULSE_AMPLITUDE * value
	for node in _markers.values():
		if node == null or not is_instance_valid(node):
			continue
		var beacon = (node as Node).get_node_or_null("Beacon")
		if beacon is Node3D:
			(beacon as Node3D).scale = Vector3.ONE * scale_factor
