extends Node3D

## Headless smoke for `godot/construction_visuals.gd`.
##
## Creates the deterministic acceptance-house fixture, places two concurrent
## sites, and drives the bridge construction tick through foundation and
## structure to completion. It asserts the phase overlay is empty before a
## placement, appears at foundation, changes between phases, is a no-op while
## paused, disappears on completion, and never changes the world checksum.
##
## It then drives the presentation-only distance cull and deterministic site
## budget with synthetic bridge readers: boundary/near/far sites, modest lists
## drawn in full, camera-move updates, nearest-first selection with
## placement-id tie-break, completed/removed site cleanup, repeated-rebuild
## leak checks, and a 5,120 site set proving only the budget is materialized
## while input state and checksums stay unchanged.
##
## Prints one stable `CONSTRUCTION_VISUALS status=...` line, one
## `CONSTRUCTION_VISUALS_BUDGET status=...` line, one `CONSTRUCTION_BUDGET
## status=...` line, and `CONSTRUCTION_VISUALS_SMOKE status=...`. No display or
## input is required.

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const SECOND_X := 193.0
const SECOND_Z := 125.0
const TICK_SECONDS := 0.5
const ConstructionVisuals = preload("res://construction_visuals.gd")

class SyntheticCore:
	var site_records: Array = []
	var placement_records: Array = []
	var site_reads := 0
	var placement_reads := 0
	var near_reads := 0
	var full_reads := 0

	func world_placements() -> Dictionary:
		placement_reads += 1
		full_reads += 1
		return {
			"ok": true,
			"open": true,
			"count": placement_records.size(),
			"placements": placement_records,
		}

	func world_placements_near(
		center: Vector3, radius_m: float, limit: int
	) -> Dictionary:
		placement_reads += 1
		near_reads += 1
		var radius := maxf(0.0, radius_m)
		var radius_sq := radius * radius
		var matched: Array = []
		for placement in placement_records:
			var values: PackedFloat32Array = placement.get(
				"center", PackedFloat32Array()
			)
			if values.size() != 3:
				continue
			var dx := center.x - float(values[0])
			var dz := center.z - float(values[2])
			var distance_sq := dx * dx + dz * dz
			if not is_finite(distance_sq) or distance_sq > radius_sq:
				continue
			matched.append({
				"id": int(placement.get("id", 0)),
				"distance_sq": distance_sq,
				"placement": placement,
			})
		matched.sort_custom(_near_before)
		var cap := clampi(limit, 0, 8192)
		var items: Array = []
		for index in mini(cap, matched.size()):
			items.append(matched[index]["placement"])
		return {
			"ok": true,
			"open": true,
			"count": placement_records.size(),
			"total": placement_records.size(),
			"matched": matched.size(),
			"returned": items.size(),
			"truncated": matched.size() > items.size(),
			"limit": cap,
			"radius_m": radius,
			"placements": items,
		}

	func _near_before(a: Dictionary, b: Dictionary) -> bool:
		var da := float(a.get("distance_sq", 0.0))
		var db := float(b.get("distance_sq", 0.0))
		if da != db:
			return da < db
		return int(a.get("id", 0)) < int(b.get("id", 0))

	func construction_sites() -> Dictionary:
		site_reads += 1
		return {
			"ok": true,
			"count": site_records.size(),
			"sites": site_records,
		}

var core
var visuals
var synthetic_camera: Node3D
var checks := 0
var budget_checks := 0
var failures: Array[String] = []
var foundation_meshes := 0
var structure_meshes := 0
var placement_checksum := ""
var construction_checksum := ""

func _ready() -> void:
	core = TownsmithCore.new()
	visuals = ConstructionVisuals.new()
	add_child(visuals)
	visuals.bind(core)
	synthetic_camera = Node3D.new()
	synthetic_camera.name = "SmokeCamera"
	add_child(synthetic_camera)
	synthetic_camera.position = Vector3(FIXTURE_X, 41.0, FIXTURE_Z)
	visuals.bind_camera(synthetic_camera)
	var path := _ensure_blueprint()
	if path == "":
		_finish("blueprint")
		return
	_run(path)
	if failures.is_empty():
		_run_budget_checks()
	_finish("")

func _finish(reason: String) -> void:
	if reason == "" and failures.is_empty():
		print(
			"CONSTRUCTION_VISUALS status=ok checks=%d sites=%d foundation_meshes=%d structure_meshes=%d placement_checksum=%s"
			% [checks, 2, foundation_meshes, structure_meshes, placement_checksum]
		)
		print(
			"CONSTRUCTION_VISUALS_BUDGET status=ok checks=%d distance=1 budget=1 nearest=1 tie=1 truncated=1 readonly=1"
			% budget_checks
		)
		print(
			"CONSTRUCTION_BUDGET status=ok checks=%d budget=%d distance=1 modest=1 nearest=1 tie=1 truncated=1 camera=1 stale=1 leak=1 readonly=1"
			% [budget_checks, ConstructionVisuals.DEFAULT_SITE_BUDGET]
		)
		print("CONSTRUCTION_VISUALS_SMOKE status=ok")
		get_tree().quit(0)
		return
	var detail := reason if reason != "" else ",".join(failures)
	print("CONSTRUCTION_VISUALS status=failed checks=%d reason=%s" % [checks, detail])
	print("CONSTRUCTION_VISUALS_BUDGET status=failed checks=%d reason=%s" % [budget_checks, detail])
	print("CONSTRUCTION_BUDGET status=failed checks=%d reason=%s" % [budget_checks, detail])
	print("CONSTRUCTION_VISUALS_SMOKE status=failed")
	get_tree().quit(1)

func _check(name: String, condition: bool) -> bool:
	checks += 1
	if not condition:
		failures.append(name)
	return condition

func _bcheck(name: String, condition: bool) -> bool:
	budget_checks += 1
	return _check("budget:" + name, condition)

func _ensure_blueprint() -> String:
	var root := OS.get_user_data_dir().path_join("construction_visuals_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	var path := root.path_join("acceptance_house.tsbp")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	if not core.create_editor_volume(0, 0, 0):
		return ""
	if not core.editor_build_acceptance_house():
		return ""
	var saved: Dictionary = core.editor_save_blueprint(
		path, "local:acceptance_house", "Acceptance House"
	)
	if not bool(saved.get("ok", false)):
		return ""
	return path

func _run(path: String) -> void:
	# Empty world: nothing to draw and no stored state to leak in.
	visuals.refresh()
	_check("no_visuals_before_place", visuals.visual_count() == 0)
	_check("no_meshes_before_place", visuals.mesh_count() == 0)

	var first: Dictionary = core.world_place_blueprint(SEED, path, FIXTURE_X, FIXTURE_Z, 0)
	_check("first_placed", bool(first.get("ok", false)))
	var second: Dictionary = core.world_place_blueprint(SEED, path, SECOND_X, SECOND_Z, 0)
	var second_code := str(second.get("error_code", second.get("error", "unknown")))
	_check("second_placed:%s" % second_code, bool(second.get("ok", false)))
	placement_checksum = str(core.world_placement_checksum())

	# A fresh site is in survey, which draws nothing yet.
	var survey: Dictionary = _site()
	_check("survey_phase", str(survey.get("phase", "")) == "survey")
	visuals.refresh()
	_check("no_visuals_at_survey", visuals.visual_count() == 0)
	_check("sites_tracked", int(core.construction_sites().get("count", -1)) == 2)

	core.construction_set_trades(SEED)
	_check("reached_foundation", _advance_to_phase("foundation", 400))
	visuals.refresh()
	foundation_meshes = visuals.mesh_count()
	var foundation_signature: String = str(visuals.signature())
	_check("visuals_at_foundation", visuals.visual_count() == 2)
	_check("meshes_at_foundation", foundation_meshes > 0)

	_check("reached_structure", _advance_to_phase("structure", 800))
	visuals.refresh()
	structure_meshes = visuals.mesh_count()
	_check("visuals_still_two_sites", visuals.visual_count() == 2)
	_check("visuals_change_between_phases", visuals.signature() != foundation_signature)
	_check("structure_has_more_parts", structure_meshes > foundation_meshes)

	# Paused simulation: repeated refreshes must be a visual and state no-op.
	construction_checksum = str(core.construction_checksum())
	var paused_signature: String = str(visuals.signature())
	visuals.refresh()
	visuals.refresh()
	_check("paused_refresh_refreshes_nothing", visuals.signature() == paused_signature)
	_check("paused_refresh_keeps_meshes", visuals.mesh_count() == structure_meshes)
	_check("visuals_do_not_write_world", str(core.world_placement_checksum()) == placement_checksum)
	_check("visuals_do_not_write_construction", str(core.construction_checksum()) == construction_checksum)

	_check("all_sites_complete", _advance_until_complete(4000))
	visuals.refresh()
	_check("visuals_removed_on_complete", visuals.visual_count() == 0)
	_check("meshes_removed_on_complete", visuals.mesh_count() == 0)
	_check("world_checksum_unchanged", str(core.world_placement_checksum()) == placement_checksum)

func _site() -> Dictionary:
	var state: Dictionary = core.construction_sites()
	var sites: Array = state.get("sites", [])
	if sites.is_empty():
		return {}
	return sites[0]

func _advance_to_phase(phase: String, max_steps: int) -> bool:
	for _step in max_steps:
		if str(_site().get("phase", "")) == phase:
			return true
		core.construction_tick(TICK_SECONDS)
	return str(_site().get("phase", "")) == phase

func _advance_until_complete(max_steps: int) -> bool:
	for _step in max_steps:
		if _all_complete():
			return true
		core.construction_tick(1.0)
	return _all_complete()

func _all_complete() -> bool:
	var state: Dictionary = core.construction_sites()
	var sites: Array = state.get("sites", [])
	if sites.is_empty():
		return false
	for site in sites:
		if not bool(site.get("complete", false)):
			return false
	return true

# --- distance cull and deterministic site budget ---------------------------

func _run_budget_checks() -> void:
	# The real bridge checksums still hold across a budgeted refresh path.
	visuals.clear()
	visuals.configure(
		ConstructionVisuals.DEFAULT_VISIBLE_DISTANCE_M,
		ConstructionVisuals.DEFAULT_SITE_BUDGET
	)
	visuals.bind(core)
	synthetic_camera.position = Vector3(FIXTURE_X, 41.0, FIXTURE_Z)
	var placement_before := str(core.world_placement_checksum())
	var construction_before := str(core.construction_checksum())
	visuals.refresh()
	_bcheck("readonly_placement_checksum", str(core.world_placement_checksum()) == placement_before)
	_bcheck("readonly_placement_matches_run", placement_before == placement_checksum)
	_bcheck("readonly_construction_checksum", str(core.construction_checksum()) == construction_before)
	_bcheck("near_query_field_parity", _near_parity_ok())
	_run_distance_checks()
	_run_modest_budget_checks()
	_run_nearest_and_tie_checks()
	_run_large_budget_checks()
	_run_stale_and_leak_checks()
	visuals.clear()
	visuals.configure(
		ConstructionVisuals.DEFAULT_VISIBLE_DISTANCE_M,
		ConstructionVisuals.DEFAULT_SITE_BUDGET
	)

func _near_parity_ok() -> bool:
	var full: Dictionary = core.world_placements()
	var near: Dictionary = core.world_placements_near(
		Vector3(FIXTURE_X, 41.0, FIXTURE_Z), 240.0, 8192
	)
	if not bool(near.get("ok", false)):
		return false
	var full_rows: Array = full.get("placements", [])
	var near_rows: Array = near.get("placements", [])
	if near_rows.size() != full_rows.size():
		return false
	if int(near.get("total", -1)) != int(full.get("count", -2)):
		return false
	if int(near.get("returned", -1)) != near_rows.size():
		return false
	var full_by_id := {}
	for row in full_rows:
		full_by_id[int(row.get("id", -1))] = row
	for row in near_rows:
		var id := int(row.get("id", -1))
		if not full_by_id.has(id):
			return false
		if not _deep_equal(row, full_by_id[id]):
			return false
	return true


func _deep_equal(left, right) -> bool:
	if typeof(left) != typeof(right):
		return false
	if typeof(left) == TYPE_DICTIONARY:
		if left.size() != right.size():
			return false
		for key in left.keys():
			if not right.has(key) or not _deep_equal(left[key], right[key]):
				return false
		return true
	if typeof(left) == TYPE_ARRAY:
		if left.size() != right.size():
			return false
		for index in left.size():
			if not _deep_equal(left[index], right[index]):
				return false
		return true
	return left == right


func _run_distance_checks() -> void:
	visuals.clear()
	visuals.configure(
		ConstructionVisuals.DEFAULT_VISIBLE_DISTANCE_M,
		ConstructionVisuals.DEFAULT_SITE_BUDGET
	)
	var fake := SyntheticCore.new()
	fake.site_records = [
		_site_record(1, "foundation"),
		_site_record(2, "structure"),
		_site_record(3, "foundation"),
		_site_record(4, "foundation"),
		_site_record(5, "survey"),
		_site_record(6, "complete"),
	]
	fake.placement_records = [
		_placement_record(1, 10.0, 0.0),
		_placement_record(2, 240.0, 0.0),
		_placement_record(3, 241.0, 0.0),
		_placement_record(4, -100.0, 0.0),
		_placement_record(5, 1.0, 0.0),
		_placement_record(6, 1.0, 0.0),
	]
	visuals.bind(fake)
	synthetic_camera.position = Vector3.ZERO
	var result: Dictionary = visuals.refresh()
	_bcheck("distance_ok", bool(result.get("ok", false)))
	_bcheck("distance_total", int(result.get("total", -1)) == 4)
	_bcheck("distance_in_range", int(result.get("in_range", -1)) == 3)
	_bcheck("distance_selected", int(result.get("selected", -1)) == 3)
	_bcheck("distance_culled", int(result.get("culled", -1)) == 1)
	_bcheck("distance_truncated", int(result.get("truncated", -1)) == 0)
	_bcheck("distance_dropped", int(result.get("dropped", -1)) == 1 and visuals.dropped_count() == 1)
	_bcheck("distance_boundary_drawn", visuals.node_for(2) != null)
	_bcheck("distance_far_culled", visuals.node_for(3) == null)
	_bcheck("distance_live_count", visuals.visual_count() == 3 and visuals.visible_count() == 3)
	_bcheck("distance_accessors", visuals.budget() == ConstructionVisuals.DEFAULT_SITE_BUDGET and visuals.retained_ids() == visuals.selected_ids())
	var state: Dictionary = visuals.status()
	_bcheck(
		"distance_state_counts",
		int(state.get("total", -1)) == 4
		and int(state.get("selected", -1)) == 3
		and int(state.get("culled", -1)) == 1
		and int(state.get("truncated", -1)) == 0
		and int(state.get("dropped", -1)) == 1
		and int(state.get("budget", -1)) == ConstructionVisuals.DEFAULT_SITE_BUDGET
		and is_equal_approx(float(state.get("radius_m", 0.0)), ConstructionVisuals.DEFAULT_VISIBLE_DISTANCE_M)
	)
	# Moving the bound camera past the far sites updates the cull immediately.
	var old_1 = visuals.node_for(1)
	var old_4 = visuals.node_for(4)
	_bcheck("distance_camera_move_had_nodes", old_1 != null and old_4 != null)
	synthetic_camera.position = Vector3(300.0, 0.0, 0.0)
	result = visuals.refresh()
	_bcheck("distance_camera_move_selected", visuals.visual_count() == 2 and int(result.get("selected", -1)) == 2)
	_bcheck("distance_camera_move_culled", int(result.get("culled", -1)) == 2 and int(result.get("in_range", -1)) == 2)
	_bcheck(
		"distance_camera_move_nodes",
		visuals.node_for(2) != null and visuals.node_for(3) != null and visuals.node_for(1) == null and visuals.node_for(4) == null
	)
	_bcheck(
		"distance_camera_move_frees",
		not is_instance_valid(old_1) and not is_instance_valid(old_4)
	)
	_bcheck("distance_readonly_inputs", fake.site_records.size() == 6 and fake.placement_records.size() == 6)
	_bcheck("distance_near_query_only", fake.near_reads > 0 and fake.full_reads == 0)
	visuals.clear()

func _run_modest_budget_checks() -> void:
	# A modest city (well under the default 256 budget and inside 240 m) draws
	# every active site, with no drops and ids retained in sorted order.
	visuals.clear()
	visuals.configure(
		ConstructionVisuals.DEFAULT_VISIBLE_DISTANCE_M,
		ConstructionVisuals.DEFAULT_SITE_BUDGET
	)
	var modest_count := 16
	var modest := SyntheticCore.new()
	for index in range(modest_count, 0, -1):
		modest.site_records.append(_site_record(100 + index, "foundation"))
		modest.placement_records.append(_placement_record(100 + index, float(index) * 2.0, 1.0))
	visuals.bind(modest)
	synthetic_camera.position = Vector3.ZERO
	var result: Dictionary = visuals.refresh()
	_bcheck("modest_ok", bool(result.get("ok", false)))
	_bcheck("modest_all_shown", int(result.get("selected", -1)) == modest_count and visuals.visible_count() == modest_count)
	_bcheck(
		"modest_no_drops",
		int(result.get("culled", -1)) == 0
		and int(result.get("truncated", -1)) == 0
		and int(result.get("dropped", -1)) == 0
		and visuals.dropped_count() == 0
	)
	_bcheck("modest_children", visuals.get_child_count() == modest_count)
	var ids: Array = visuals.retained_ids()
	_bcheck(
		"modest_retained_ids",
		ids == visuals.selected_ids()
		and ids.size() == modest_count
		and int(ids[0]) == 101
		and int(ids[modest_count - 1]) == 100 + modest_count
	)
	_bcheck(
		"modest_accessors",
		visuals.budget() == ConstructionVisuals.DEFAULT_SITE_BUDGET
		and int(result.get("budget", -1)) == ConstructionVisuals.DEFAULT_SITE_BUDGET
	)
	_bcheck(
		"modest_readonly_inputs",
		modest.site_records.size() == modest_count
		and modest.placement_records.size() == modest_count
	)
	visuals.clear()

func _run_nearest_and_tie_checks() -> void:
	# Nearest wins over a lower id when the budget is smaller than the in-range set.
	visuals.clear()
	visuals.configure(ConstructionVisuals.DEFAULT_VISIBLE_DISTANCE_M, 1)
	var nearest := SyntheticCore.new()
	nearest.site_records = [_site_record(10), _site_record(20)]
	nearest.placement_records = [_placement_record(10, 10.0, 0.0), _placement_record(20, 5.0, 0.0)]
	visuals.bind(nearest)
	synthetic_camera.position = Vector3.ZERO
	var result: Dictionary = visuals.refresh()
	_bcheck("nearest_selected", visuals.node_for(20) != null and visuals.node_for(10) == null)
	_bcheck("nearest_counts", int(result.get("selected", -1)) == 1 and int(result.get("truncated", -1)) == 1)
	_bcheck("nearest_materialized", visuals.get_child_count() == 1 and visuals.visual_count() == 1)

	# Equal squared distance breaks the tie by placement id ascending.
	visuals.clear()
	visuals.configure(ConstructionVisuals.DEFAULT_VISIBLE_DISTANCE_M, 1)
	var tie := SyntheticCore.new()
	# Records deliberately out of id order: tie means id 9 must win over id 10.
	tie.site_records = [_site_record(10), _site_record(11), _site_record(9)]
	tie.placement_records = [
		_placement_record(10, 5.0, 0.0),
		_placement_record(11, 50.0, 0.0),
		_placement_record(9, 0.0, 5.0),
	]
	visuals.bind(tie)
	result = visuals.refresh()
	_bcheck("tie_selected_low_id", visuals.node_for(9) != null and visuals.node_for(10) == null and visuals.node_for(11) == null)
	_bcheck("tie_truncated", int(result.get("truncated", -1)) == 2 and int(result.get("culled", -1)) == 0)
	_bcheck("tie_materialized", visuals.get_child_count() == 1 and visuals.visual_count() == 1)
	var tie_signature := str(visuals.signature())
	result = visuals.refresh()
	_bcheck(
		"tie_deterministic_repeat",
		str(visuals.signature()) == tie_signature
		and visuals.visual_count() == 1
		and visuals.selected_ids().size() == 1
		and int(visuals.selected_ids()[0]) == 9
	)
	visuals.set_site_budget(2)
	result = visuals.refresh()
	var ids: Array = visuals.selected_ids()
	_bcheck(
		"tie_budget_two",
		ids.size() == 2 and int(ids[0]) == 9 and int(ids[1]) == 10
		and int(result.get("selected", -1)) == 2 and int(result.get("truncated", -1)) == 1
	)
	visuals.clear()

func _run_large_budget_checks() -> void:
	visuals.clear()
	visuals.configure(
		ConstructionVisuals.DEFAULT_VISIBLE_DISTANCE_M,
		ConstructionVisuals.DEFAULT_SITE_BUDGET
	)
	var large_count := 5120
	var fake := SyntheticCore.new()
	for index in range(1, large_count + 1):
		fake.site_records.append(_site_record(index, "foundation"))
		fake.placement_records.append(_placement_record(index, float(index) * 0.04, 0.0))
	visuals.bind(fake)
	synthetic_camera.position = Vector3.ZERO
	var result: Dictionary = visuals.refresh()
	var budget: int = ConstructionVisuals.DEFAULT_SITE_BUDGET
	_bcheck("large_ok", bool(result.get("ok", false)))
	_bcheck("large_total", int(result.get("total", -1)) == large_count)
	_bcheck("large_in_range", int(result.get("in_range", -1)) == large_count)
	_bcheck("large_selected", int(result.get("selected", -1)) == budget and visuals.visual_count() == budget)
	_bcheck("large_truncated", int(result.get("truncated", -1)) == large_count - budget)
	_bcheck("large_culled_zero", int(result.get("culled", -1)) == 0)
	_bcheck("large_dropped", int(result.get("dropped", -1)) == large_count - budget and visuals.dropped_count() == large_count - budget)
	_bcheck("large_nodes_budget_only", visuals.get_child_count() == budget)
	_bcheck("large_nearest_first", visuals.node_for(1) != null and visuals.node_for(budget) != null)
	_bcheck(
		"large_far_not_materialized",
		visuals.node_for(budget + 1) == null and visuals.node_for(large_count) == null
	)
	var state: Dictionary = visuals.state()
	_bcheck(
		"large_state_counts",
		int(state.get("total", -1)) == large_count
		and int(state.get("in_range", -1)) == large_count
		and int(state.get("selected", -1)) == budget
		and int(state.get("truncated", -1)) == large_count - budget
		and int(state.get("culled", -1)) == 0
		and int(state.get("dropped", -1)) == large_count - budget
		and int(state.get("budget", -1)) == budget
		and is_equal_approx(float(state.get("radius_m", 0.0)), ConstructionVisuals.DEFAULT_VISIBLE_DISTANCE_M)
	)
	var first_ids: Array = visuals.selected_ids()
	_bcheck("large_selected_ids", first_ids.size() == budget and visuals.retained_ids() == first_ids)
	var large_signature := str(visuals.signature())
	var large_meshes: int = int(visuals.mesh_count())
	result = visuals.refresh()
	_bcheck(
		"large_repeat_noop",
		str(visuals.signature()) == large_signature
		and visuals.visual_count() == budget
		and visuals.mesh_count() == large_meshes
		and visuals.get_child_count() == budget
		and visuals.selected_ids() == first_ids
	)
	# Camera pan within the large set re-selects the nearest window and frees
	# the nodes that left the retained set.
	var first_window_node = visuals.node_for(1)
	_bcheck("large_camera_had_old", first_window_node != null)
	synthetic_camera.position = Vector3(float(large_count) * 0.04, 0.0, 0.0)
	result = visuals.refresh()
	var moved_ids: Array = visuals.selected_ids()
	_bcheck(
		"large_camera_move",
		visuals.visual_count() == budget
		and visuals.node_for(large_count) != null
		and visuals.node_for(1) == null
		and int(result.get("selected", -1)) == budget
		and int(result.get("truncated", -1)) == large_count - budget
	)
	_bcheck(
		"large_camera_changes_retained",
		moved_ids != first_ids and moved_ids.size() == budget and moved_ids == visuals.retained_ids()
	)
	_bcheck(
		"large_camera_frees_old",
		not is_instance_valid(first_window_node)
		and visuals.get_child_count() == budget
	)
	# Repeating the moved state is deterministic; moving back restores the exact
	# nearest window, proving the selection is a pure function of camera + ids.
	var moved_signature := str(visuals.signature())
	result = visuals.refresh()
	_bcheck(
		"large_camera_repeat_deterministic",
		str(visuals.signature()) == moved_signature and visuals.selected_ids() == moved_ids
	)
	synthetic_camera.position = Vector3.ZERO
	result = visuals.refresh()
	_bcheck("large_camera_return_deterministic", visuals.selected_ids() == first_ids)
	_bcheck(
		"large_readonly_inputs",
		fake.site_records.size() == large_count
		and fake.placement_records.size() == large_count
		and float(fake.site_records[0].get("progress", -1.0)) == 0.25
		and fake.site_reads > 0 and fake.placement_reads > 0
		and fake.near_reads > 0 and fake.full_reads == 0
	)
	visuals.clear()

func _run_stale_and_leak_checks() -> void:
	# Completed, survey, or removed sites clear their nodes; live sites keep or
	# rebuild exactly as their key requires.
	visuals.clear()
	visuals.configure(
		ConstructionVisuals.DEFAULT_VISIBLE_DISTANCE_M,
		ConstructionVisuals.DEFAULT_SITE_BUDGET
	)
	var fake := SyntheticCore.new()
	for id in [1, 2, 3, 4]:
		fake.site_records.append(_site_record(id, "foundation"))
		fake.placement_records.append(_placement_record(id, float(id) * 3.0, 0.0))
	visuals.bind(fake)
	synthetic_camera.position = Vector3.ZERO
	visuals.refresh()
	var old_nodes := {}
	for id in [1, 2, 3, 4]:
		old_nodes[id] = visuals.node_for(id)
	_bcheck("stale_initial", visuals.visible_count() == 4 and visuals.get_child_count() == 4)
	fake.site_records = [
		_site_record(1, "complete"),
		_site_record(2, "survey"),
		_site_record(4, "structure"),
		_site_record(5, "foundation"),
	]
	fake.placement_records.append(_placement_record(5, 15.0, 0.0))
	var result: Dictionary = visuals.refresh()
	var ids: Array = visuals.retained_ids()
	_bcheck("stale_retains_live", ids.size() == 2 and int(ids[0]) == 4 and int(ids[1]) == 5)
	_bcheck("stale_completed_cleared", visuals.node_for(1) == null and not is_instance_valid(old_nodes[1]))
	_bcheck("stale_survey_cleared", visuals.node_for(2) == null and not is_instance_valid(old_nodes[2]))
	_bcheck("stale_removed_cleared", visuals.node_for(3) == null and not is_instance_valid(old_nodes[3]))
	_bcheck(
		"stale_changed_rebuilt",
		visuals.node_for(4) != null
		and visuals.node_for(4) != old_nodes[4]
		and not is_instance_valid(old_nodes[4])
	)
	_bcheck(
		"stale_children_match",
		visuals.get_child_count() == 2
		and visuals.visual_count() == 2
		and int(result.get("selected", -1)) == 2
		and visuals.mesh_count() > 0
	)
	# No active sites (or no matching placements) clears every stale node/mesh.
	fake.site_records = []
	result = visuals.refresh()
	_bcheck(
		"stale_empty_clears",
		visuals.visible_count() == 0
		and visuals.get_child_count() == 0
		and visuals.mesh_count() == 0
		and int(result.get("selected", -1)) == 0
	)

	# Repeated rebuilds + camera movement must never accumulate nodes or meshes.
	visuals.clear()
	visuals.configure(ConstructionVisuals.DEFAULT_VISIBLE_DISTANCE_M, 8)
	var leak := SyntheticCore.new()
	var leak_count := 96
	for index in range(1, leak_count + 1):
		leak.site_records.append(_site_record(index, "foundation"))
		leak.placement_records.append(_placement_record(index, float(index), 0.0))
	visuals.bind(leak)
	synthetic_camera.position = Vector3.ZERO
	visuals.refresh()
	var expected_meshes: int = int(visuals.mesh_count())
	_bcheck(
		"leak_initial_bounded",
		visuals.visible_count() == 8
		and visuals.get_child_count() == 8
		and expected_meshes > 0
	)
	var previous_nodes := {}
	for id in visuals.retained_ids():
		previous_nodes[int(id)] = visuals.node_for(int(id))
	var leak_ok := true
	for step in range(1, 13):
		# Progress changes rebuild every selected node; camera pans rotate the
		# selected window so old nodes also leave the selection.
		for record in leak.site_records:
			record["progress"] = 0.05 * float(step)
		synthetic_camera.position = Vector3(float(step % 4) * 40.0, 0.0, 0.0)
		visuals.refresh()
		var step_ids: Array = visuals.retained_ids()
		if visuals.visible_count() != 8 \
				or visuals.get_child_count() != 8 \
				or visuals.mesh_count() != expected_meshes \
				or step_ids.size() != 8:
			leak_ok = false
			break
		for id in previous_nodes.keys():
			if is_instance_valid(previous_nodes[id]):
				leak_ok = false
		if not leak_ok:
			break
		previous_nodes = {}
		for id in step_ids:
			var node = visuals.node_for(int(id))
			if node == null or not is_instance_valid(node):
				leak_ok = false
				break
			previous_nodes[int(id)] = node
		if not leak_ok:
			break
	_bcheck("leak_repeat_rebuilds", leak_ok)
	_bcheck(
		"leak_children_bounded",
		visuals.get_child_count() == 8
		and visuals.visible_count() == 8
		and visuals.mesh_count() == expected_meshes
	)
	# A no-op refresh reuses the same node instances rather than rebuilding.
	var stable_ids: Array = visuals.retained_ids()
	var stable_ok := true
	var before_nodes := {}
	for id in stable_ids:
		before_nodes[int(id)] = visuals.node_for(int(id))
	visuals.refresh()
	for id in stable_ids:
		if visuals.node_for(int(id)) != before_nodes[int(id)] or not is_instance_valid(before_nodes[int(id)]):
			stable_ok = false
	_bcheck("leak_noop_reuses_nodes", stable_ok and visuals.selected_ids() == stable_ids)
	# Moving far away clears every node/mesh and frees the last set.
	synthetic_camera.position = Vector3(1000.0, 0.0, 0.0)
	result = visuals.refresh()
	var freed_ok := true
	for id in stable_ids:
		if is_instance_valid(before_nodes[int(id)]):
			freed_ok = false
	_bcheck(
		"leak_far_clears",
		freed_ok
		and visuals.visible_count() == 0
		and visuals.get_child_count() == 0
		and visuals.mesh_count() == 0
		and int(result.get("culled", -1)) == leak_count
	)
	visuals.clear()

func _site_record(id: int, phase: String = "foundation") -> Dictionary:
	return {
		"id": id,
		"phase": phase,
		"progress": 0.25,
		"materials_required": 100.0,
		"materials_delivered": 40.0,
	}

func _placement_record(id: int, x: float, z: float = 0.0) -> Dictionary:
	return {
		"id": id,
		"center": PackedFloat32Array([x, 0.0, z]),
		"bounds": PackedFloat32Array([6.0, 6.0, 6.0]),
		"rotation_deg": 0,
	}
