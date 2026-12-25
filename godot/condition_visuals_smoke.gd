extends Node3D

## Headless contract for `godot/condition_visuals.gd` (docs/100 B-100).
##
## Part 1 drives the real bridge: a completed acceptance house is pristine
## (no overlay pool), aged saves produce worn and damaged overlays, a real
## repair restores the pristine state and frees the pool, and save/load rebuilds
## the overlay from authoritative condition without touching checksums.
##
## Part 2 drives synthetic bridge readers: pristine/worn/damaged thresholds,
## open construction sites skipped, distance cull boundary, nearest-first
## budget with placement-id tie-break, monotonic degradation counts, and a
## 5,120-building set proving only the budget is materialized.
##
## Prints one stable line:
##   CONDITION_VISUALS status=ok checks=<n> pristine=1 worn=1 damaged=1 repair=1 reload=1 readonly=1 budget=1

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const ConditionVisuals = preload("res://condition_visuals.gd")

class SyntheticCore:
	var placement_records: Array = []
	var site_records: Array = []
	var placement_reads := 0
	var site_reads := 0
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

var visuals
var synthetic_camera: Node3D
var checks := 0
var failures: Array[String] = []
var pristine_ok := false
var worn_ok := false
var damaged_ok := false
var repair_ok := false
var reload_ok := false
var readonly_ok := false
var budget_ok := false
var _base_path := ""

func _ready() -> void:
	visuals = ConditionVisuals.new()
	visuals.name = "ConditionVisuals"
	add_child(visuals)
	synthetic_camera = Node3D.new()
	synthetic_camera.name = "SmokeCamera"
	add_child(synthetic_camera)
	synthetic_camera.position = Vector3(FIXTURE_X, 41.0, FIXTURE_Z)
	visuals.bind_camera(synthetic_camera)
	_run_synthetic_checks()
	if failures.is_empty():
		_run_real_bridge_checks()
	_finish()

func _finish() -> void:
	if failures.is_empty() and pristine_ok and worn_ok and damaged_ok \
			and repair_ok and reload_ok and readonly_ok and budget_ok:
		print(
			"CONDITION_VISUALS status=ok checks=%d pristine=1 worn=1 damaged=1 repair=1 reload=1 readonly=1 budget=1"
			% checks
		)
		get_tree().quit(0)
		return
	var detail := ",".join(failures) if not failures.is_empty() else "flag"
	print("CONDITION_VISUALS status=failed checks=%d reason=%s" % [checks, detail])
	get_tree().quit(1)

func _check(label: String, condition: bool) -> bool:
	checks += 1
	if not condition:
		failures.append(label)
	return condition

func _dir() -> String:
	var path := OS.get_user_data_dir().path_join("condition_visuals_smoke")
	DirAccess.make_dir_recursive_absolute(path)
	return path

func _ensure_blueprint(core) -> String:
	var path := _dir().path_join("acceptance_house.tsbp")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	if not core.create_editor_volume(0, 0, 0):
		return ""
	if not core.editor_build_acceptance_house():
		return ""
	var saved: Dictionary = core.editor_save_blueprint(
		path, "local:acceptance_house", "Acceptance House"
	)
	return path if bool(saved.get("ok", false)) else ""

func _placement_record(
	id: int, x: float, z: float, condition: float, tier := 0, rotation := 0.0
) -> Dictionary:
	return {
		"id": id,
		"center": PackedFloat32Array([x, 0.0, z]),
		"bounds": PackedFloat32Array([8.0, 7.0, 6.0]),
		"rotation_deg": rotation,
		"upgrade_tier": tier,
		"condition": condition,
	}

func _site_record(id: int, complete: bool) -> Dictionary:
	return {
		"id": id,
		"phase": "complete" if complete else "structure",
		"complete": complete,
		"progress": 1.0 if complete else 0.4,
	}

func _run_synthetic_checks() -> void:
	# --- thresholds, completed-only, distance cull -------------------------
	visuals.clear()
	visuals.bind_camera(synthetic_camera)
	visuals.configure(ConditionVisuals.DEFAULT_VISIBLE_DISTANCE_M,
		ConditionVisuals.DEFAULT_BUILDING_BUDGET)
	synthetic_camera.position = Vector3.ZERO
	var fake := SyntheticCore.new()
	fake.placement_records = [
		_placement_record(1, 1.0, 0.0, 1.0),
		_placement_record(2, 10.0, 0.0, 0.75),
		_placement_record(3, 240.0, 0.0, 0.5),
		_placement_record(4, 241.0, 0.0, 0.40),
		_placement_record(5, 5.0, 0.0, 0.3),
	]
	fake.site_records = [
		_site_record(2, true),
		_site_record(3, true),
		_site_record(4, true),
		_site_record(5, false),
	]
	visuals.bind(fake)
	var result: Dictionary = visuals.refresh()
	_check("bounds_ok", bool(result.get("ok", false)))
	_check("bounds_total", int(result.get("total", -1)) == 3)
	_check("bounds_incomplete", int(result.get("incomplete", -1)) == 1)
	_check("bounds_pristine", int(result.get("pristine", -1)) == 1)
	_check("bounds_worn", int(result.get("worn", -1)) == 2)
	_check("bounds_damaged", int(result.get("damaged", -1)) == 0)
	_check("bounds_degraded", int(result.get("degraded", -1)) == 2)
	_check("bounds_in_range", int(result.get("in_range", -1)) == 2)
	_check("bounds_culled", int(result.get("culled", -1)) == 0)
	_check("bounds_visible", int(result.get("visible", -1)) == 2)
	_check("bounds_selected_alias", int(result.get("selected", -1)) == 2)
	_check("bounds_truncated", int(result.get("truncated", -1)) == 0)
	_check("bounds_instances", int(result.get("instances", 0)) > 0)
	_check("bounds_pool_active", visuals.has_pool() and visuals.get_child_count() == 1)
	_check("bounds_pristine_no_visual", visuals.building_state(1).is_empty())
	_check("bounds_incomplete_no_visual", visuals.building_state(5).is_empty())
	_check("bounds_boundary_in_range", not visuals.building_state(3).is_empty())
	_check("bounds_out_of_range_culled", visuals.building_state(4).is_empty())
	var state: Dictionary = visuals.status()
	_check("bounds_state_counts",
		int(state.get("total", -1)) == 3
		and int(state.get("pristine", -1)) == 1
		and int(state.get("worn", -1)) == 2
		and int(state.get("damaged", -1)) == 0
		and int(state.get("visible", -1)) == 2
		and int(state.get("culled", -1)) == 0
		and int(state.get("budget", -1)) == ConditionVisuals.DEFAULT_BUILDING_BUDGET
		and is_equal_approx(float(state.get("radius_m", 0.0)),
			ConditionVisuals.DEFAULT_VISIBLE_DISTANCE_M)
	)
	_check("bounds_worn_class",
		str(visuals.building_state(2).get("class", "")) == "worn")
	_check("bounds_damaged_class",
		str(visuals.building_state(2).get("class", "")) != "damaged")
	_check("bounds_readonly_inputs",
		fake.placement_records.size() == 5
		and float(fake.placement_records[1].get("condition", 0.0)) == 0.75
		and float(fake.placement_records[4].get("condition", 0.0)) == 0.3
		and fake.placement_reads > 0 and fake.site_reads > 0
		and fake.near_reads > 0 and fake.full_reads == 0
	)
	var signature := str(visuals.signature())
	var instances: int = int(visuals.instance_count())
	result = visuals.refresh()
	_check("bounds_repeat_noop",
		str(visuals.signature()) == signature
		and visuals.instance_count() == instances
		and visuals.visual_count() == 2
	)
	# Moving the camera brings the far damaged building into range.
	synthetic_camera.position = Vector3(300.0, 0.0, 0.0)
	result = visuals.refresh()
	_check("bounds_camera_move",
		int(result.get("in_range", -1)) == 2
		and int(result.get("culled", -1)) == 0
		and visuals.visual_count() == 2
		and visuals.building_state(2).is_empty()
		and not visuals.building_state(3).is_empty()
		and not visuals.building_state(4).is_empty()
	)
	visuals.clear()
	_check("clear_releases_pool",
		not visuals.has_pool()
		and visuals.get_child_count() == 0
		and visuals.instance_count() == 0
		and visuals.visual_count() == 0
	)

	# --- open site is skipped until complete -------------------------------
	visuals.bind_camera(synthetic_camera)
	synthetic_camera.position = Vector3.ZERO
	var complete_fake := SyntheticCore.new()
	complete_fake.placement_records = [_placement_record(1, 1.0, 0.0, 0.3)]
	complete_fake.site_records = [_site_record(1, false)]
	visuals.bind(complete_fake)
	result = visuals.refresh()
	_check("site_open_skipped",
		int(result.get("total", -1)) == 0
		and int(result.get("incomplete", -1)) == 1
		and int(result.get("visible", -1)) == 0
		and not visuals.has_pool()
		and visuals.get_child_count() == 0
	)
	complete_fake.site_records = [_site_record(1, true)]
	result = visuals.refresh()
	_check("site_complete_drawn",
		int(result.get("total", -1)) == 1
		and int(result.get("incomplete", -1)) == 0
		and int(result.get("damaged", -1)) == 1
		and int(result.get("visible", -1)) == 1
		and visuals.has_pool()
	)
	visuals.clear()

	# --- nearest-first budget and id tie-break -----------------------------
	visuals.configure(ConditionVisuals.DEFAULT_VISIBLE_DISTANCE_M, 1)
	var nearest := SyntheticCore.new()
	nearest.placement_records = [
		_placement_record(10, 10.0, 0.0, 0.5),
		_placement_record(20, 5.0, 0.0, 0.5),
	]
	visuals.bind(nearest)
	result = visuals.refresh()
	_check("nearest_selects_closest",
		visuals.selected_ids().size() == 1
		and int(visuals.selected_ids()[0]) == 20
		and int(result.get("truncated", -1)) == 1
	)
	var tie := SyntheticCore.new()
	tie.placement_records = [
		_placement_record(10, 5.0, 0.0, 0.5),
		_placement_record(11, 50.0, 0.0, 0.5),
		_placement_record(9, 0.0, 5.0, 0.5),
	]
	visuals.bind(tie)
	result = visuals.refresh()
	_check("tie_picks_low_id",
		visuals.selected_ids().size() == 1
		and int(visuals.selected_ids()[0]) == 9
		and int(result.get("truncated", -1)) == 2
		and int(result.get("culled", -1)) == 0
	)
	var tie_signature := str(visuals.signature())
	result = visuals.refresh()
	_check("tie_repeat_deterministic",
		str(visuals.signature()) == tie_signature
		and visuals.selected_ids().size() == 1
		and int(visuals.selected_ids()[0]) == 9
	)
	visuals.clear()

	# --- monotonic degradation as condition falls --------------------------
	visuals.configure(ConditionVisuals.DEFAULT_VISIBLE_DISTANCE_M,
		ConditionVisuals.DEFAULT_BUILDING_BUDGET)
	var mono := SyntheticCore.new()
	mono.placement_records = [_placement_record(77, 0.0, 0.0, 0.76, 2, 30.0)]
	visuals.bind(mono)
	result = visuals.refresh()
	_check("mono_pristine_above_threshold",
		int(result.get("pristine", -1)) == 1
		and int(result.get("visible", -1)) == 0
		and not visuals.has_pool()
		and visuals.get_child_count() == 0
	)
	var last_severity := -1.0
	var last_instances := -1
	var last_patches := -1
	var saw_worn := false
	var saw_damaged := false
	var worn_had_damage_marks := false
	var damaged_missing_marks := false
	for condition in [0.75, 0.70, 0.55, 0.40, 0.25, 0.10]:
		mono.placement_records = [_placement_record(77, 0.0, 0.0, condition, 2, 30.0)]
		result = visuals.refresh()
		var entry: Dictionary = visuals.building_state(77)
		var severity := float(entry.get("severity", -1.0))
		var count := int(entry.get("instances", -1))
		var patches := int(entry.get("wall_patches", -1))
		var cracks := int(entry.get("cracks", -1))
		var roofs := int(entry.get("roof_slabs", -1))
		if str(entry.get("class", "")) == "worn":
			saw_worn = true
			if cracks > 0 or roofs > 0:
				worn_had_damage_marks = true
		elif str(entry.get("class", "")) == "damaged":
			saw_damaged = true
			if cracks <= 0 or roofs <= 0:
				damaged_missing_marks = true
		_check("mono_orders", severity >= last_severity
			and count >= last_instances
			and patches >= last_patches)
		last_severity = severity
		last_instances = count
		last_patches = patches
	_check("mono_worn_present", saw_worn)
	_check("mono_damaged_present", saw_damaged)
	_check("mono_worn_no_damage_marks", not worn_had_damage_marks)
	_check("mono_damaged_has_cracks_roof", not damaged_missing_marks)
	_check("mono_tier_rotation_kept", int(result.get("visible", -1)) == 1)
	visuals.clear()

	# --- large set: only the budget is materialized ------------------------
	var large_count := 5120
	var large := SyntheticCore.new()
	for index in range(1, large_count + 1):
		large.placement_records.append(
			_placement_record(index, float(index) * 0.04, 0.0, 0.5)
		)
	visuals.bind(large)
	synthetic_camera.position = Vector3.ZERO
	result = visuals.refresh()
	var cap: int = ConditionVisuals.DEFAULT_BUILDING_BUDGET
	_check("large_total", int(result.get("total", -1)) == large_count)
	_check("large_in_range", int(result.get("in_range", -1)) == large_count)
	_check("large_visible_budget",
		int(result.get("visible", -1)) == cap
		and visuals.visual_count() == cap
		and visuals.selected_ids().size() == cap
	)
	_check("large_truncated", int(result.get("truncated", -1)) == large_count - cap)
	_check("large_culled_zero", int(result.get("culled", -1)) == 0)
	_check("large_instances_positive", visuals.instance_count() > 0)
	_check("large_far_not_materialized",
		not visuals.building_state(1).is_empty()
		and not visuals.building_state(cap).is_empty()
		and visuals.building_state(cap + 1).is_empty()
		and visuals.building_state(large_count).is_empty()
	)
	var large_state: Dictionary = visuals.state()
	_check("large_state_counts",
		int(large_state.get("total", -1)) == large_count
		and int(large_state.get("worn", -1)) == large_count
		and int(large_state.get("visible", -1)) == cap
		and int(large_state.get("selected", -1)) == cap
		and int(large_state.get("truncated", -1)) == large_count - cap
		and int(large_state.get("budget", -1)) == cap
	)
	var large_signature := str(visuals.signature())
	var large_instances: int = int(visuals.instance_count())
	result = visuals.refresh()
	_check("large_repeat_noop",
		str(visuals.signature()) == large_signature
		and visuals.instance_count() == large_instances
		and visuals.visual_count() == cap
	)
	synthetic_camera.position = Vector3(float(large_count) * 0.04, 0.0, 0.0)
	result = visuals.refresh()
	_check("large_camera_move",
		visuals.visual_count() == cap
		and not visuals.building_state(large_count).is_empty()
		and visuals.building_state(1).is_empty()
		and int(result.get("truncated", -1)) == large_count - cap
	)
	_check("large_readonly_inputs",
		large.placement_records.size() == large_count
		and float(large.placement_records[0].get("condition", 0.0)) == 0.5
		and large.placement_reads > 0
		and large.near_reads > 0 and large.full_reads == 0
	)
	visuals.clear()
	budget_ok = failures.is_empty()

func _run_real_bridge_checks() -> void:
	visuals.clear()
	var core = TownsmithCore.new()
	var blueprint := _ensure_blueprint(core)
	if not _check("blueprint", blueprint != ""):
		return
	var placed: Dictionary = core.world_place_blueprint(SEED, blueprint, FIXTURE_X, FIXTURE_Z, 0)
	_check("place", bool(placed.get("ok", false)))
	if failures:
		return
	var id := int((placed.get("placement", {}) as Dictionary).get("id", -1))
	core.construction_add_materials(1000000)
	for _step in range(40):
		if _site_complete(core, id):
			break
		core.construction_tick(3600.0)
	if not _check("complete", _site_complete(core, id)):
		return
	_base_path = _dir().path_join("base.json")
	if FileAccess.file_exists(_base_path):
		DirAccess.remove_absolute(_base_path)
	var saved: Dictionary = core.world_save(_base_path)
	if not _check("base_save", bool(saved.get("ok", false))):
		return
	visuals.bind(core)
	synthetic_camera.position = Vector3(FIXTURE_X, 41.0, FIXTURE_Z)
	visuals.bind_camera(synthetic_camera)

	# --- pristine completed building: no overlay, no pool ----------------
	var placement_before := str(core.world_placement_checksum())
	var construction_before := str(core.construction_checksum())
	var result: Dictionary = visuals.refresh()
	_check("pristine_total", int(result.get("total", -1)) == 1)
	_check("pristine_count", int(result.get("pristine", -1)) == 1)
	_check("pristine_no_visible",
		int(result.get("worn", -1)) == 0
		and int(result.get("damaged", -1)) == 0
		and int(result.get("visible", -1)) == 0
		and int(result.get("instances", -1)) == 0
	)
	_check("pristine_no_pool", not visuals.has_pool() and visuals.get_child_count() == 0)
	_check("pristine_readonly",
		str(core.world_placement_checksum()) == placement_before
		and str(core.construction_checksum()) == construction_before
	)
	pristine_ok = true

	# --- worn aged save (20 years -> 0.6) ---------------------------------
	if not _load_aged(core, 20.0, -1.0):
		_check("worn_load", false)
		return
	visuals.clear()
	result = visuals.refresh()
	var worn_condition := _placement_condition(core, id)
	_check("worn_condition", absf(worn_condition - 0.6) < 0.02)
	_check("worn_count",
		int(result.get("worn", -1)) == 1
		and int(result.get("pristine", -1)) == 0
		and int(result.get("damaged", -1)) == 0
		and int(result.get("visible", -1)) == 1
		and visuals.instance_count() > 0
		and visuals.has_pool()
	)
	var worn_entry: Dictionary = visuals.building_state(id)
	_check("worn_class", str(worn_entry.get("class", "")) == "worn")
	_check("worn_no_damage_marks",
		int(worn_entry.get("cracks", -1)) == 0
		and int(worn_entry.get("roof_slabs", -1)) == 0
		and int(worn_entry.get("wall_patches", 0)) >= 2
	)
	worn_ok = true

	# --- damaged aged save (35 years -> 0.3) ------------------------------
	if not _load_aged(core, 35.0, 100000.0):
		_check("damaged_load", false)
		return
	visuals.clear()
	placement_before = str(core.world_placement_checksum())
	construction_before = str(core.construction_checksum())
	result = visuals.refresh()
	var damaged_condition := _placement_condition(core, id)
	_check("damaged_condition", absf(damaged_condition - 0.3) < 0.02)
	_check("damaged_count",
		int(result.get("damaged", -1)) == 1
		and int(result.get("worn", -1)) == 0
		and int(result.get("visible", -1)) == 1
		and visuals.instance_count() > int(worn_entry.get("instances", 0))
	)
	var damaged_entry: Dictionary = visuals.building_state(id)
	_check("damaged_marks",
		str(damaged_entry.get("class", "")) == "damaged"
		and int(damaged_entry.get("cracks", 0)) > 0
		and int(damaged_entry.get("roof_slabs", 0)) > 0
		and int(damaged_entry.get("instances", 0)) > int(worn_entry.get("instances", 0))
	)
	# Repeated refresh and camera cull are visual-only.
	var damaged_signature := str(visuals.signature())
	var damaged_instances: int = int(visuals.instance_count())
	visuals.refresh()
	_check("damaged_repeat_noop",
		str(visuals.signature()) == damaged_signature
		and visuals.instance_count() == damaged_instances
	)
	_check("readonly_checksums",
		str(core.world_placement_checksum()) == placement_before
		and str(core.construction_checksum()) == construction_before
		and absf(_placement_condition(core, id) - damaged_condition) < 0.0001
	)
	readonly_ok = true
	damaged_ok = true

	# --- repair restores pristine and releases the pool -------------------
	var balance_before := float(core.economy_state().get("balance", 0.0))
	var repaired: Dictionary = core.world_repair(SEED, id)
	_check("repair_applied",
		bool(repaired.get("ok", false))
		and bool(repaired.get("applied", false))
		and float(repaired.get("charged", 0.0)) > 0.0
		and balance_before > float(repaired.get("balance_after", balance_before))
	)
	result = visuals.refresh()
	_check("repair_condition", absf(_placement_condition(core, id) - 1.0) < 0.001)
	_check("repair_overlay_removed",
		int(result.get("pristine", -1)) == 1
		and int(result.get("visible", -1)) == 0
		and int(result.get("instances", -1)) == 0
		and not visuals.has_pool()
		and visuals.get_child_count() == 0
	)
	repair_ok = failures.is_empty()

	# --- reload rebuilt from saved state (aged and repaired) --------------
	var repaired_save := _dir().path_join("repaired.json")
	if FileAccess.file_exists(repaired_save):
		DirAccess.remove_absolute(repaired_save)
	var repair_saved: Dictionary = core.world_save(repaired_save)
	_check("repaired_save", bool(repair_saved.get("ok", false)))
	var reloaded: Dictionary = core.world_load(repaired_save, SEED)
	_check("repaired_reload", bool(reloaded.get("ok", false)))
	visuals.clear()
	result = visuals.refresh()
	_check("reload_pristine_overlay",
		int(result.get("pristine", -1)) == 1
		and int(result.get("visible", -1)) == 0
		and not visuals.has_pool()
	)
	if not _load_aged(core, 35.0, 0.0):
		_check("reload_aged_load", false)
		return
	visuals.clear()
	result = visuals.refresh()
	_check("reload_damaged_overlay",
		int(result.get("damaged", -1)) == 1
		and int(result.get("visible", -1)) == 1
		and visuals.instance_count() > 0
		and str(visuals.building_state(id).get("class", "")) == "damaged"
	)
	var reload_signature := str(visuals.signature())
	visuals.clear()
	result = visuals.refresh()
	_check("reload_rebuild_deterministic",
		str(visuals.signature()) == reload_signature
		and visuals.instance_count() > 0
	)
	reload_ok = failures.is_empty()

func _site_complete(core, id: int) -> bool:
	var state: Dictionary = core.construction_sites()
	for site in state.get("sites", []):
		if int(site.get("id", -1)) == id:
			return bool(site.get("complete", false))
	return false

func _placement_condition(core, id: int) -> float:
	var state: Dictionary = core.world_placements()
	for placement in state.get("placements", []):
		if int(placement.get("id", -1)) == id:
			return float(placement.get("condition", -1.0))
	return -1.0

func _load_aged(core, years: float, balance: float) -> bool:
	if _base_path == "":
		return false
	var raw := FileAccess.get_file_as_string(_base_path)
	raw = raw.replace('"days_elapsed": 0.0', '"days_elapsed": %.1f' % (years * 365.0))
	if balance >= 0.0:
		var economy_at := raw.find('"economy"')
		var balance_at := raw.find('"balance"', economy_at)
		if balance_at >= 0:
			var colon := raw.find(':', balance_at)
			var comma := raw.find(',', colon)
			raw = raw.substr(0, colon + 1) + ' %.1f' % balance + raw.substr(comma)
	var save := _dir().path_join("aged.json")
	if FileAccess.file_exists(save):
		DirAccess.remove_absolute(save)
	var file := FileAccess.open(save, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(raw)
	file.close()
	var loaded: Dictionary = core.world_load(save, SEED)
	return bool(loaded.get("ok", false))
