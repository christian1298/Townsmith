extends Node3D

## Headless contract for expanded night window lights (`night_lights.gd`).
##
## Phase A drives the real bridge with fixed Wood-age starters: an occupied
## cottage (residential), an unoccupied completed cottage (residential dimmed),
## a workshop (commercial/workplace), a sawmill (industrial), and an open
## construction site. Phase B drives a deterministic fake bridge with fixed
## placement rows covering civic/service/public landmarks, parks, roads,
## unknown non-buildings, construction sites, kind precedence, distinct
## colours, deterministic caps/overflow, day/night/weather, snapshot/signature
## determinism, lifecycle clear/refresh/rebuild, and photo-mode visibility.
##
## Prints one `NIGHT_LIGHTS_EXPANDED status=...` line and exits non-zero on
## failure. Run it with:
##   godot --headless --path godot res://night_lights_expanded_smoke.tscn

const NightLights = preload("res://night_lights.gd")
const PhotoMode = preload("res://photo_mode.gd")
const WorldI18n = preload("res://world_i18n.gd")

const SEED := 2026
const TICK_SECONDS := 3600.0
const NOON_SECONDS := 30.0
const MIDNIGHT_SECONDS := 60.0
const DUSK_SECONDS := 45.0
const DUSK_SLOPE_SECONDS := 52.5
const DAWN_SECONDS := 15.0

const HOME_SPOTS := [Vector2(169.0, 125.0), Vector2(169.0, 135.0)]
const WORK_SPOTS := [Vector2(193.0, 125.0), Vector2(189.0, 135.0)]
const INDUSTRY_SPOTS := [
	Vector2(217.0, 125.0), Vector2(217.0, 145.0), Vector2(169.0, 155.0),
	Vector2(205.0, 165.0), Vector2(181.0, 165.0),
]
const SITE_SPOTS := [
	Vector2(175.0, 145.0), Vector2(169.0, 145.0), Vector2(193.0, 145.0),
	Vector2(181.0, 165.0),
]


class FakeCore:
	extends RefCounted
	var placements: Array = []
	var sites: Array = []
	var households: Array = []
	var near_reads := 0
	var full_reads := 0

	func world_placements() -> Dictionary:
		full_reads += 1
		return {"placements": placements}

	func world_placements_near(
		center: Vector3, radius_m: float, limit: int
	) -> Dictionary:
		near_reads += 1
		var radius := maxf(0.0, radius_m)
		var radius_sq := radius * radius
		var matched: Array = []
		for placement in placements:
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
			"count": placements.size(),
			"total": placements.size(),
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
		return {"sites": sites}

	func population_state() -> Dictionary:
		return {"open": true, "households": households}


var core
var lights
var checks := 0
var failures: Array[String] = []


func _ready() -> void:
	core = TownsmithCore.new()
	var smoke_camera := Node3D.new()
	smoke_camera.name = "NightLightsSmokeCamera"
	add_child(smoke_camera)
	smoke_camera.position = Vector3(185.0, 41.0, 135.0)
	lights = NightLights.new()
	lights.name = "NightLightsExpandedSmoke"
	add_child(lights)
	lights.bind(core)
	lights.bind_camera(smoke_camera)

	var real_ok := _run_real_bridge_phase()
	var fake_flags := _run_fake_bridge_phase()

	var status := "ok" if failures.is_empty() else "error"
	if failures.is_empty():
		print(
			"NIGHT_LIGHTS_EXPANDED status=ok checks=%d real=%d residential=%d commercial=%d industrial=%d civic=%d construction=%d park=%d caps=%d daynight=%d weather=%d lifecycle=%d snapshot=%d readonly=%d photo=%d"
			% [
				checks,
				1 if real_ok else 0,
				1 if fake_flags["residential"] else 0,
				1 if fake_flags["commercial"] else 0,
				1 if fake_flags["industrial"] else 0,
				1 if fake_flags["civic"] else 0,
				1 if fake_flags["construction"] else 0,
				1 if fake_flags["park"] else 0,
				1 if fake_flags["caps"] else 0,
				1 if fake_flags["daynight"] else 0,
				1 if fake_flags["weather"] else 0,
				1 if fake_flags["lifecycle"] else 0,
				1 if fake_flags["snapshot"] else 0,
				1 if fake_flags["readonly"] else 0,
				1 if fake_flags["photo"] else 0,
			]
		)
	else:
		print(
			"NIGHT_LIGHTS_EXPANDED status=error checks=%d problem=%s"
			% [checks, failures[0]]
		)
	_finish_quit(status == "ok")


func _run_real_bridge_phase() -> bool:
	var ok := true
	var home_a: Dictionary = _place_starter("base:cottage", HOME_SPOTS)
	var work: Dictionary = _place_starter("base:workshop", WORK_SPOTS)
	var industry: Dictionary = _place_starter("base:sawmill", INDUSTRY_SPOTS)
	if home_a.is_empty() or work.is_empty() or industry.is_empty():
		failures.append("real_place")
		checks += 1
		return false
	var home_a_id := int(home_a.get("id", -1))
	var work_id := int(work.get("id", -1))
	var industry_id := int(industry.get("id", -1))
	core.construction_add_materials(1_000_000)
	if not _complete([home_a_id, work_id, industry_id]):
		failures.append("real_complete")
		checks += 1
		return false
	var moved_in := false
	for _step in 20:
		core.population_tick(SEED, 120.0)
		if _home_residents(home_a_id) > 0:
			moved_in = true
			break
	ok = _check("real_population_moved_in", moved_in) and ok
	if not moved_in:
		return false
	# A fresh site placed after the completed pair stays under construction.
	var site: Dictionary = _place_starter("base:cottage", SITE_SPOTS)
	if site.is_empty():
		failures.append("real_construction_site")
		checks += 1
		return false
	var site_id := int(site.get("id", -1))

	var checksums_before := _real_checksums()
	lights.refresh()
	ok = _check(
		"real_construction_dark",
		not lights.building_levels.has(site_id) and not _has_window_for(site_id)
	) and ok
	ok = _check(
		"real_counts",
		lights.window_count() == 12
		and int(lights.snapshot()["buildings"]) == 3
		and lights.building_levels.has(home_a_id)
		and lights.building_levels.has(work_id)
		and lights.building_levels.has(industry_id)
	) and ok
	ok = _check(
		"real_kinds",
		str(lights.building_kinds.get(home_a_id, "")) == "residential"
		and str(lights.building_kinds.get(work_id, "")) == "commercial"
		and str(lights.building_kinds.get(industry_id, "")) == "industrial"
	) and ok
	ok = _check(
		"real_levels",
		is_equal_approx(lights.building_level(home_a_id), 1.0)
		and is_equal_approx(lights.building_level(work_id), 1.0)
		and is_equal_approx(lights.building_level(industry_id), 1.0)
	) and ok

	lights.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	var home_a_index := _first_window_for(home_a_id)
	var work_index := _first_window_for(work_id)
	var industry_index := _first_window_for(industry_id)
	ok = _check(
		"real_colors",
		home_a_index >= 0 and work_index >= 0 and industry_index >= 0
		and lights.window_color(home_a_index).is_equal_approx(NightLights.WARM_COLOR)
		and lights.window_color(work_index).is_equal_approx(NightLights.WARM_COLOR)
		and lights.window_color(industry_index).is_equal_approx(NightLights.INDUSTRIAL_COLOR)
		and lights.building_color(industry_id).is_equal_approx(NightLights.INDUSTRIAL_COLOR)
	) and ok

	var signature: String = lights.signature()
	for index in 20:
		if index % 5 == 0:
			lights.refresh()
		lights.update(
			float(index) * 3.0,
			index % 7 != 0,
			["clear", "rain", "snow"][index % 3],
			float(index % 4) * 0.25
		)
	ok = _check(
		"real_checksums_unchanged",
		checksums_before == _real_checksums()
	) and ok
	lights.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	lights.refresh()
	ok = _check("real_signature_stable", lights.signature() == signature) and ok
	return ok


func _run_fake_bridge_phase() -> Dictionary:
	var flags := {
		"residential": true,
		"commercial": true,
		"industrial": true,
		"civic": true,
		"construction": true,
		"park": true,
		"caps": true,
		"daynight": true,
		"weather": true,
		"lifecycle": true,
		"snapshot": true,
		"readonly": true,
		"photo": true,
	}

	# --- Static classification/token contract -----------------------------
	var static_ok := true
	static_ok = _check(
		"class_residential_precedence",
		NightLights.building_kind({
			"blueprint_id": "base:farmhouse", "name": "Farmhouse",
			"resident_capacity": 2, "job_slots": 4,
		}) == "residential"
	) and static_ok
	static_ok = _check(
		"class_civic",
		NightLights.building_kind({
			"blueprint_id": "base:town_hall", "name": "Town Hall",
			"resident_capacity": 0, "job_slots": 8,
		}) == "civic"
		and NightLights.building_kind({
			"blueprint_id": "base:school", "name": "School",
			"resident_capacity": 0, "job_slots": 4,
		}) == "civic"
		and NightLights.building_kind({
			"blueprint_id": "local:old_castle", "name": "Old Castle",
			"resident_capacity": 0, "job_slots": 0,
		}) == "civic"
	) and static_ok
	static_ok = _check(
		"class_industrial",
		NightLights.building_kind({
			"blueprint_id": "base:sawmill", "name": "Sawmill",
			"resident_capacity": 0, "job_slots": 6,
		}) == "industrial"
		and NightLights.building_kind({
			"blueprint_id": "base:factory", "name": "Factory",
			"resident_capacity": 0, "job_slots": 12,
		}) == "industrial"
		and NightLights.building_kind({
			"blueprint_id": "base:workshop", "name": "Workshop",
			"resident_capacity": 0, "job_slots": 4,
		}) == "commercial"
	) and static_ok
	static_ok = _check(
		"class_park_road_unknown_dark",
		NightLights.building_kind({
			"blueprint_id": "base:town_park", "name": "Town Park",
			"resident_capacity": 0, "job_slots": 2,
		}) == "other"
		and NightLights.building_kind({
			"blueprint_id": "base:road", "name": "Road",
			"resident_capacity": 0, "job_slots": 0,
		}) == "other"
		and NightLights.building_kind({
			"blueprint_id": "local:barn", "name": "Barn",
			"resident_capacity": 0, "job_slots": 0,
		}) == "other"
		and NightLights.building_kind({
			"blueprint_id": "base:parking_lot", "name": "Parking Lot",
			"resident_capacity": 0, "job_slots": 0,
		}) == "other"
	) and static_ok
	flags["residential"] = static_ok and flags["residential"]
	flags["commercial"] = static_ok and flags["commercial"]

	# --- Fixed fake layout ------------------------------------------------
	var fake := FakeCore.new()
	fake.placements = [
		_fake_placement(1, "base:cottage", "Cottage", 4, 0, 10.0),
		_fake_placement(2, "base:cottage", "Cottage", 4, 0, 20.0),
		_fake_placement(3, "base:workshop", "Workshop", 0, 4, 30.0),
		_fake_placement(4, "base:factory", "Factory", 0, 12, 40.0),
		_fake_placement(5, "base:town_hall", "Town Hall", 0, 8, 50.0),
		_fake_placement(6, "base:school", "School", 0, 4, 60.0),
		_fake_placement(7, "base:clinic", "Clinic", 0, 4, 70.0),
		_fake_placement(8, "local:old_castle", "Old Castle", 0, 0, 80.0),
		_fake_placement(9, "base:market", "Market", 0, 6, 90.0),
		_fake_placement(10, "local:lumberyard", "Lumber Yard", 0, 8, 100.0),
		_fake_placement(11, "base:town_park", "Town Park", 0, 2, 110.0),
		_fake_placement(12, "base:road", "Road", 0, 0, 120.0),
		_fake_placement(13, "local:barn", "Barn", 0, 0, 130.0),
		_fake_placement(14, "base:sawmill", "Sawmill", 0, 6, 140.0),
		_fake_placement(15, "base:factory", "Factory Site", 0, 12, 150.0),
		_fake_placement(16, "base:farmhouse", "Farmhouse", 2, 4, 160.0),
		_fake_placement(17, "local:civic_center", "Civic Center", 0, 0, 170.0),
		_fake_placement(18, "local:worker_barracks", "Worker Barracks", 0, 4, 180.0),
	]
	fake.sites = _fake_sites({15: false})
	fake.households = [
		{"placement_id": 1, "residents": 3},
		{"placement_id": 16, "residents": 2},
	]

	var controller = NightLights.new()
	controller.name = "ExpandedFakeLights"
	add_child(controller)
	controller.bind(fake)
	controller.refresh()
	controller.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)

	var expected_kinds := {
		1: "residential", 2: "residential", 3: "commercial", 4: "industrial",
		5: "civic", 6: "civic", 7: "civic", 8: "civic", 9: "commercial",
		10: "industrial", 14: "industrial", 16: "residential", 17: "civic",
		18: "industrial",
	}
	var kinds_ok: bool = controller.building_kinds.size() == expected_kinds.size()
	if kinds_ok:
		for id in expected_kinds:
			if str(controller.building_kinds.get(id, "")) != str(expected_kinds[id]):
				kinds_ok = false
				break
	flags["residential"] = _check(
		"fake_residential",
		kinds_ok
		and controller.building_levels.has(1)
		and controller.building_levels.has(2)
		and controller.building_levels.has(16)
		and is_equal_approx(controller.building_level(1), 1.0)
		and is_equal_approx(controller.building_level(2), NightLights.UNOCCUPIED_DIM)
		and is_equal_approx(controller.building_level(16), 1.0)
	) and flags["residential"]
	flags["commercial"] = _check(
		"fake_commercial",
		str(controller.building_kinds.get(3, "")) == "commercial"
		and str(controller.building_kinds.get(9, "")) == "commercial"
		and controller.building_color(3).is_equal_approx(NightLights.WARM_COLOR)
		and controller.building_color(9).is_equal_approx(NightLights.WARM_COLOR)
	) and flags["commercial"]
	flags["industrial"] = _check(
		"fake_industrial",
		str(controller.building_kinds.get(4, "")) == "industrial"
		and str(controller.building_kinds.get(10, "")) == "industrial"
		and str(controller.building_kinds.get(14, "")) == "industrial"
		and str(controller.building_kinds.get(18, "")) == "industrial"
		and controller.building_color(4).is_equal_approx(NightLights.INDUSTRIAL_COLOR)
		and NightLights.INDUSTRIAL_COLOR.r > NightLights.INDUSTRIAL_COLOR.g
		and NightLights.INDUSTRIAL_COLOR.g > NightLights.INDUSTRIAL_COLOR.b
		and NightLights.INDUSTRIAL_COLOR.g < NightLights.WARM_COLOR.g
		and NightLights.INDUSTRIAL_COLOR.b < NightLights.WARM_COLOR.b
	) and flags["industrial"]
	flags["civic"] = _check(
		"fake_civic",
		str(controller.building_kinds.get(5, "")) == "civic"
		and str(controller.building_kinds.get(6, "")) == "civic"
		and str(controller.building_kinds.get(7, "")) == "civic"
		and str(controller.building_kinds.get(8, "")) == "civic"
		and str(controller.building_kinds.get(17, "")) == "civic"
		and controller.building_color(5).is_equal_approx(NightLights.CIVIC_COLOR)
		and NightLights.CIVIC_COLOR.b > NightLights.CIVIC_COLOR.g
		and NightLights.CIVIC_COLOR.g > NightLights.CIVIC_COLOR.r
		and NightLights.CIVIC_COLOR.b > 0.95
	) and flags["civic"]
	flags["construction"] = _check(
		"fake_construction_dark",
		not controller.building_levels.has(15)
		and not _has_window_for_controller(controller, 15)
		and controller.window_count() == expected_kinds.size() * 4
	) and flags["construction"]
	flags["park"] = _check(
		"fake_park_road_unknown_dark",
		not controller.building_levels.has(11)
		and not controller.building_levels.has(12)
		and not controller.building_levels.has(13)
		and not _has_window_for_controller(controller, 11)
		and not _has_window_for_controller(controller, 12)
		and not _has_window_for_controller(controller, 13)
		and controller.building_kinds.size() == expected_kinds.size()
	) and flags["park"]

	var window_colors_ok := true
	for id in expected_kinds:
		var first := _first_window_for_controller(controller, id)
		if first < 0 or _count_windows_for_controller(controller, id) != 4:
			window_colors_ok = false
			break
		var expected_color: Color = _tint(
			NightLights.kind_color(str(expected_kinds[id])),
			float(controller.building_level(id))
		)
		if not controller.window_color(first).is_equal_approx(expected_color):
			window_colors_ok = false
			break
	flags["snapshot"] = _check(
		"fake_window_colors_per_kind",
		window_colors_ok
	) and flags["snapshot"]

	# --- Day/night, weather, toggle, signature/snapshot -------------------
	var full_sig: String = controller.signature()
	var full_kinds: Dictionary = controller.building_kinds.duplicate(true)
	var full_colors: Dictionary = controller.building_colors.duplicate(true)
	var full_snapshot: Dictionary = controller.snapshot()
	var snapshot_keys_ok := full_snapshot.has("building_levels") \
		and full_snapshot.has("building_kinds") \
		and full_snapshot.has("building_colors") \
		and full_snapshot.has("signature") \
		and full_snapshot.has("visible_windows") \
		and int(full_snapshot["buildings"]) == expected_kinds.size() \
		and int(full_snapshot["windows"]) == expected_kinds.size() * 4
	controller.update(NOON_SECONDS, true, "clear", 0.0, true)
	var noon: Dictionary = controller.snapshot()
	var daynight_ok := _check(
		"fake_noon_off",
		not bool(noon["lit"])
		and is_equal_approx(float(noon["strength"]), 0.0)
		and int(noon["visible_windows"]) == 0
		and controller.multimesh.visible_instance_count == 0
		and not controller.multimesh_instance.visible
		and is_zero_approx(controller.material.albedo_color.r)
	)
	daynight_ok = _check(
		"fake_fade_bounds",
		NightLights.night_factor(DUSK_SECONDS, true) < 0.001
		and NightLights.night_factor(DUSK_SLOPE_SECONDS, true) > 0.2
		and NightLights.night_factor(DUSK_SLOPE_SECONDS, true) < 0.8
		and NightLights.night_factor(DAWN_SECONDS, true) < 0.001
		and is_equal_approx(NightLights.night_factor(NOON_SECONDS, true), 0.0)
		and is_equal_approx(NightLights.night_factor(MIDNIGHT_SECONDS, true), 1.0)
	) and daynight_ok
	controller.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	daynight_ok = _check(
		"fake_midnight_on",
		controller.is_lit()
		and controller.lit_window_count() == expected_kinds.size() * 4
		and controller.multimesh.visible_instance_count == controller.window_count()
		and controller.multimesh_instance.visible
		and is_equal_approx(controller.material.albedo_color.r, 1.0)
		and is_equal_approx(controller.material.albedo_color.g, 1.0)
		and is_equal_approx(controller.material.albedo_color.b, 1.0)
		and controller.signature() == full_sig
	) and daynight_ok
	controller.update(MIDNIGHT_SECONDS, false, "clear", 0.0, true)
	daynight_ok = _check(
		"fake_disabled_off",
		not controller.is_lit()
		and controller.lit_window_count() == 0
		and not controller.multimesh_instance.visible
		and is_zero_approx(controller.material.albedo_color.r)
	) and daynight_ok
	controller.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	daynight_ok = _check(
		"fake_reenabled_on",
		controller.is_lit()
		and controller.lit_window_count() == expected_kinds.size() * 4
		and controller.signature() == full_sig
	) and daynight_ok
	flags["daynight"] = daynight_ok and flags["daynight"]

	var civic_index := _first_window_for_controller(controller, 5)
	controller.update(MIDNIGHT_SECONDS, true, "rain", 1.0, true)
	var rain_strength := float(controller.snapshot()["strength"])
	var rain_civic := controller.window_color(civic_index)
	controller.update(MIDNIGHT_SECONDS, true, "rain", 0.5, true)
	var half_rain := float(controller.snapshot()["strength"])
	controller.update(MIDNIGHT_SECONDS, true, "snow", 1.0, true)
	var snow_strength := float(controller.snapshot()["strength"])
	controller.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	var clear_strength := float(controller.snapshot()["strength"])
	flags["weather"] = _check(
		"fake_weather_dim",
		is_equal_approx(rain_strength, NightLights.RAIN_DIM)
		and is_equal_approx(half_rain, (1.0 + NightLights.RAIN_DIM) * 0.5)
		and is_equal_approx(snow_strength, NightLights.SNOW_DIM)
		and is_equal_approx(clear_strength, 1.0)
		and rain_strength < snow_strength and snow_strength < clear_strength
		and rain_civic.is_equal_approx(_tint(NightLights.CIVIC_COLOR, NightLights.RAIN_DIM))
		and controller.is_lit()
	) and flags["weather"]

	var snap_copy: Dictionary = controller.snapshot()
	snap_copy["building_kinds"][5] = "tampered"
	snap_copy["building_levels"][5] = 0.0
	flags["snapshot"] = _check(
		"fake_snapshot_copy_and_stable",
		str(controller.building_kinds.get(5, "")) == "civic"
		and is_equal_approx(controller.building_level(5), 1.0)
		and snapshot_keys_ok
		and controller.signature() == full_sig
		and controller.building_levels == full_snapshot["building_levels"]
		and controller.building_kinds == full_snapshot["building_kinds"]
		and controller.building_colors == full_snapshot["building_colors"]
	) and flags["snapshot"]

	# Second controller and repeated refresh are byte-identical.
	var second = NightLights.new()
	second.name = "ExpandedFakeLightsSecond"
	add_child(second)
	second.bind(fake)
	second.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	second.refresh()
	second.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	flags["snapshot"] = _check(
		"fake_second_controller_matches",
		second.signature() == full_sig
		and second.building_kinds == full_kinds
		and second.building_colors == full_colors
		and second.window_count() == controller.window_count()
		and _same_controller_colors(second, controller)
	) and flags["snapshot"]
	second.queue_free()

	# Read-only: no save/load/checksum surface.
	flags["readonly"] = _check(
		"fake_no_save_surface",
		not controller.has_method("save")
		and not controller.has_method("load")
		and not controller.has_method("checksum")
		and fake.near_reads > 0 and fake.full_reads == 0
	) and flags["readonly"]

	# --- Caps / overflow determinism -------------------------------------
	var cap_core := FakeCore.new()
	cap_core.placements = [
		_fake_placement(6, "base:sawmill", "Sawmill", 0, 6, 60.0),
		_fake_placement(1, "base:factory", "Factory", 0, 4, 10.0),
		_fake_placement(4, "base:school", "School", 0, 4, 40.0),
		_fake_placement(2, "base:workshop", "Workshop", 0, 4, 20.0),
		_fake_placement(5, "base:cottage", "Cottage", 4, 0, 50.0),
		_fake_placement(3, "base:cottage", "Cottage", 4, 0, 30.0),
	]
	cap_core.households = [
		{"placement_id": 1, "residents": 0},
		{"placement_id": 5, "residents": 2},
	]
	var cap_lights = NightLights.new()
	cap_lights.name = "ExpandedCapsLights"
	add_child(cap_lights)
	cap_lights.bind(cap_core)
	cap_lights.set_caps(3, 100)
	cap_lights.refresh()
	cap_lights.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	var cap_sig: String = cap_lights.signature()
	var cap_ids_ok: bool = cap_lights.building_levels.keys().size() == 3 \
		and cap_lights.building_levels.has(3) \
		and cap_lights.building_levels.has(5) \
		and cap_lights.building_levels.has(2)
	var caps_ok := _check(
		"caps_priority_and_count",
		cap_ids_ok
		and cap_lights.window_count() == 12
		and is_equal_approx(cap_lights.building_level(3), NightLights.UNOCCUPIED_DIM)
		and is_equal_approx(cap_lights.building_level(5), 1.0)
		and str(cap_lights.building_kinds.get(2, "")) == "commercial"
	)
	for _repeat in 3:
		cap_lights.refresh()
		cap_lights.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	caps_ok = _check(
		"caps_repeat_no_thrash",
		cap_lights.signature() == cap_sig
		and cap_lights.building_levels.keys().size() == 3
		and cap_ids_ok
	) and caps_ok
	cap_lights.set_caps(10, 6)
	cap_lights.refresh()
	cap_lights.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	var window_cap_sig: String = cap_lights.signature()
	caps_ok = _check(
		"caps_window_limit",
		cap_lights.building_levels.keys().size() == 2
		and cap_lights.building_levels.has(3)
		and cap_lights.building_levels.has(5)
		and cap_lights.window_count() == 6
		and _count_windows_for_controller(cap_lights, 3) == 4
		and _count_windows_for_controller(cap_lights, 5) == 2
	) and caps_ok
	for _repeat in 3:
		cap_lights.refresh()
		cap_lights.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	caps_ok = _check(
		"caps_window_repeat_no_thrash",
		cap_lights.signature() == window_cap_sig
		and cap_lights.window_count() == 6
	) and caps_ok
	cap_lights.set_caps(10, 0)
	cap_lights.refresh()
	caps_ok = _check(
		"caps_zero_window_limit",
		cap_lights.window_count() == 0
		and cap_lights.building_levels.is_empty()
		and cap_lights.signature() == "0"
	) and caps_ok
	cap_lights.set_caps(NightLights.MAX_BUILDINGS, NightLights.MAX_WINDOWS)
	caps_ok = _check(
		"caps_defaults_restored",
		cap_lights.max_buildings == NightLights.MAX_BUILDINGS
		and cap_lights.max_windows == NightLights.MAX_WINDOWS
		and NightLights.MAX_BUILDINGS == 4096
		and NightLights.MAX_WINDOWS == 16384
	) and caps_ok
	cap_lights.queue_free()
	flags["caps"] = caps_ok and flags["caps"]

	# --- Lifecycle clear/refresh/rebind/free -----------------------------
	var lifecycle_ok := true
	controller.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	var cleared: Dictionary = controller.clear()
	lifecycle_ok = _check(
		"lifecycle_clear_releases",
		int(cleared["buildings"]) == 0
		and int(cleared["windows"]) == 0
		and int(cleared["visible_windows"]) == 0
		and str(cleared["signature"]) == "0"
		and controller.multimesh.instance_count == 0
		and controller.multimesh.visible_instance_count == 0
		and not controller.multimesh_instance.visible
	) and lifecycle_ok
	controller.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	controller.refresh()
	lifecycle_ok = _check(
		"lifecycle_refresh_rebuilds",
		controller.signature() == full_sig
		and controller.building_kinds == full_kinds
		and controller.building_colors == full_colors
		and controller.window_count() == expected_kinds.size() * 4
		and controller.is_lit()
	) and lifecycle_ok
	controller.bind(null)
	var missing: Dictionary = controller.refresh()
	lifecycle_ok = _check(
		"lifecycle_missing_bridge_clears",
		not bool(missing["ok"])
		and int(missing["windows"]) == 0
		and int(missing["buildings"]) == 0
		and str(missing["signature"]) == "0"
		and not controller.is_lit()
	) and lifecycle_ok
	controller.bind(fake)
	controller.refresh()
	controller.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	lifecycle_ok = _check(
		"lifecycle_rebind_rebuilds",
		controller.signature() == full_sig
		and controller.window_count() == expected_kinds.size() * 4
	) and lifecycle_ok
	var temp = NightLights.new()
	temp.name = "ExpandedTempLights"
	add_child(temp)
	temp.bind(fake)
	temp.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	temp.refresh()
	temp.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	var temp_ok: bool = temp.signature() == full_sig
	remove_child(temp)
	temp.free()
	lifecycle_ok = _check(
		"lifecycle_free_and_recreate",
		temp_ok
		and controller.signature() == full_sig
		and controller.window_count() == expected_kinds.size() * 4
	) and lifecycle_ok
	flags["lifecycle"] = lifecycle_ok and flags["lifecycle"]

	# --- Photo mode keeps the world-node overlay visible -----------------
	var photo_mode = PhotoMode.new()
	photo_mode.setup(self, WorldI18n.new("en"), [], [], [], null, null)
	var entered: bool = photo_mode.enter()
	photo_mode.cycle_filter()
	flags["photo"] = _check(
		"photo_filter_keeps_lights",
		entered
		and photo_mode.filter_id() == "warm"
		and controller.multimesh_instance.visible
		and controller.lit_window_count() == expected_kinds.size() * 4
		and controller.material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED
	) and flags["photo"]
	photo_mode.exit()
	if photo_mode._root != null and is_instance_valid(photo_mode._root):
		photo_mode._root.queue_free()

	controller.queue_free()
	return flags


func _tint(color: Color, factor: float) -> Color:
	return Color(color.r * factor, color.g * factor, color.b * factor, 1.0)


func _fake_placement(
	id: int,
	blueprint_id: String,
	display_name: String,
	resident_capacity: int,
	job_slots: int,
	x: float
) -> Dictionary:
	return {
		"id": id,
		"blueprint_id": blueprint_id,
		"name": display_name,
		"resident_capacity": resident_capacity,
		"job_slots": job_slots,
		"center": PackedFloat32Array([x, 0.0, 0.0]),
		"bounds": PackedFloat32Array([6.0, 4.0, 6.0]),
		"rotation_deg": 0.0,
	}


func _fake_sites(incomplete: Dictionary) -> Array:
	var rows: Array = []
	for id in incomplete:
		rows.append({"id": id, "complete": bool(incomplete[id])})
	return rows


func _place_starter(starter_id: String, spots: Array) -> Dictionary:
	var blueprint: Dictionary = core.starter_blueprint(SEED, starter_id)
	if not bool(blueprint.get("ok", false)):
		return {}
	var path := str(blueprint.get("path", ""))
	for spot in spots:
		var placed: Dictionary = core.world_place_blueprint(
			SEED, path, spot.x, spot.y, 0.0
		)
		if bool(placed.get("ok", false)):
			return placed.get("placement", {})
	return {}


func _complete(ids: Array) -> bool:
	core.construction_set_trades(SEED)
	var state: Dictionary = {}
	for _step in 64:
		state = core.construction_sites()
		var all_done := true
		var seen := 0
		for site in state.get("sites", []):
			if ids.has(int(site.get("id", -1))):
				seen += 1
				if not bool(site.get("complete", false)):
					all_done = false
		if all_done and seen == ids.size():
			return true
		core.construction_tick(TICK_SECONDS)
	state = core.construction_sites()
	var complete_count := 0
	for site in state.get("sites", []):
		if ids.has(int(site.get("id", -1))) and bool(site.get("complete", false)):
			complete_count += 1
	return complete_count == ids.size()


func _home_residents(placement_id: int) -> int:
	var state: Dictionary = core.population_state()
	if not bool(state.get("open", false)):
		return 0
	for household in state.get("households", []):
		if int(household.get("placement_id", -1)) == placement_id:
			return int(household.get("residents", 0))
	return 0


func _has_window_for(placement_id: int) -> bool:
	return _has_window_for_controller(lights, placement_id)


func _has_window_for_controller(controller, placement_id: int) -> bool:
	for index in controller.window_count():
		if controller.window_building_id(index) == placement_id:
			return true
	return false


func _first_window_for(placement_id: int) -> int:
	return _first_window_for_controller(lights, placement_id)


func _first_window_for_controller(controller, placement_id: int) -> int:
	for index in controller.window_count():
		if controller.window_building_id(index) == placement_id:
			return index
	return -1


func _count_windows_for_controller(controller, placement_id: int) -> int:
	var count := 0
	for index in controller.window_count():
		if controller.window_building_id(index) == placement_id:
			count += 1
	return count


func _same_controller_colors(left, right) -> bool:
	if left.window_count() != right.window_count():
		return false
	for index in left.window_count():
		if not left.window_color(index).is_equal_approx(right.window_color(index)):
			return false
	return true


func _real_checksums() -> Dictionary:
	return {
		"world": str(core.world_placement_checksum()),
		"construction": str(core.construction_checksum()),
		"population": str(core.population_checksum()),
	}


func _check(label: String, condition: bool) -> bool:
	checks += 1
	if not condition:
		failures.append(label)
	return condition


func _finish_quit(ok: bool) -> void:
	if ok:
		get_tree().quit(0)
	else:
		for failure in failures:
			printerr("NIGHT_LIGHTS_EXPANDED_FAIL %s" % failure)
		get_tree().quit(1)
