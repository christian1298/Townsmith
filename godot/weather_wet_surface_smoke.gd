extends Node3D

## Headless contract for deterministic wet-surface shading (`wet_surface.gd`
## wired into `world_placement.gd`; docs/02, docs/57, docs/102).
##
## Drives the pure wetness rule and the live world's real road + terrain
## materials and asserts:
##   * dry baseline: zero wetness, every target at its exact captured base;
##   * rain ramps wetness monotonically with simulated time/intensity, snow
##     wets slower, and sustained rain caps at exactly 1.0;
##   * clear/negligible-precipitation drying decays gradually to exactly 0
##     and restores the base materials exactly;
##   * Weather visuals Off clears wetness and restores exact base materials
##     (and hides particles) with no wall clock or RNG;
##   * photo mode freezes wetness while existing particles keep animating,
##     and D-021 pause freezes wetness/particles; resuming continues cleanly;
##   * Reduced motion does not change the deterministic ramp/dry rule;
##   * reset/exit restores base materials exactly; materials stay bounded;
##   * the core store checksums and save surface are untouched;
##   * EN/DE weather labels still exist (no new locale keys).
##
## Prints:
##   WET_SURFACE status=ok checks=<n> dry=1 wet=1 ramp=1 dryout=1 off=1
##     photo=1 restore=1 readonly=1 i18n=1
##   WET_SURFACE_SMOKE status=ok

const WetSurface = preload("res://wet_surface.gd")
const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const Weather = preload("res://weather.gd")
const WorldI18n = preload("res://world_i18n.gd")

var checks := 0
var failures: Array[String] = []


func _check(name: String, ok: bool) -> bool:
	checks += 1
	if not ok:
		failures.append(name)
	return ok


func _ready() -> void:
	# Deterministic defaults for the live statics (never written to disk).
	MenuSettings.apply_weather_visuals(true)
	MenuSettings.apply_reduced_motion(false)

	# 1. Pure wetness rule and shading bounds.
	var pure_ok := _check(
		"pure_dry_zero",
		is_equal_approx(WetSurface.wetness_step(0.0, "clear", 0.8, 10.0), 0.0)
		and is_equal_approx(WetSurface.wetness_step(0.0, "clear", 0.0, 10.0), 0.0)
	)
	var rain_1: float = WetSurface.wetness_step(0.0, "rain", 1.0, 1.0)
	var rain_2: float = WetSurface.wetness_step(rain_1, "rain", 1.0, 1.0)
	var rain_half: float = WetSurface.wetness_step(0.0, "rain", 0.5, 1.0)
	var ramp_ok := _check(
		"pure_rain_ramp",
		is_equal_approx(rain_1, WetSurface.RAIN_WET_RATE)
		and rain_2 > rain_1
		and rain_half > 0.0 and rain_half < rain_1
		and is_equal_approx(
			WetSurface.wetness_step(0.0, "snow", 1.0, 1.0),
			WetSurface.SNOW_WET_RATE
		)
		and WetSurface.SNOW_WET_RATE < WetSurface.RAIN_WET_RATE
	)
	var cap_ok := _check(
		"pure_rain_cap",
		is_equal_approx(
			WetSurface.wetness_step(0.9, "rain", 1.0, 10.0), 1.0
		)
		and is_equal_approx(
			WetSurface.wetness_step(1.0, "rain", 1.0, 5.0), 1.0
		)
	)
	var dry_1: float = WetSurface.wetness_step(1.0, "clear", 0.8, 1.0)
	var dry_2: float = WetSurface.wetness_step(dry_1, "clear", 0.8, 1.0)
	var dryout_ok := _check(
		"pure_drying",
		dry_1 < 1.0 and dry_1 > 0.0
		and dry_2 < dry_1 and dry_2 > 0.0
		and is_equal_approx(
			WetSurface.wetness_step(0.1, "clear", 0.0, 10.0), 0.0
		)
		and is_equal_approx(
			WetSurface.wetness_step(0.1, "snow", 0.0, 10.0), 0.0
		)
		and is_equal_approx(
			WetSurface.wetness_step(0.5, "rain", WetSurface.CLEAR_THRESHOLD, 5.0),
			maxf(0.0, 0.5 - WetSurface.DRY_RATE * 5.0)
		)
	)
	var edge_ok := _check(
		"pure_edges",
		is_equal_approx(WetSurface.wetness_step(0.4, "rain", 1.0, 0.0), 0.4)
		and is_equal_approx(WetSurface.wetness_step(0.4, "clear", 0.0, 0.0), 0.4)
		and is_equal_approx(WetSurface.wetness_step(0.8, "rain", 1.0, 5.0, false), 0.0)
		and WetSurface.wetness_step(NAN, "rain", 1.0, 1.0) <= 1.0
		and WetSurface.wetness_step(INF, "rain", 1.0, 1.0) <= 1.0
		and WetSurface.wetness_step(0.0, "rain", NAN, 1.0) == 0.0
		and WetSurface.wetness_step(0.5, "rain", 1.0, -3.0) == 0.5
		and WetSurface.wetness_step(0.5, "rain", 1.0, NAN) == 0.5
	)
	var base_color := Color(0.48, 0.36, 0.24, 0.75)
	var shaded := WetSurface.shaded_albedo(base_color, 1.0)
	var shade_ok := _check(
		"pure_shading",
		shaded.r < base_color.r and shaded.g < base_color.g
		and shaded.b < base_color.b
		and is_equal_approx(shaded.a, base_color.a)
		and WetSurface.shaded_albedo(base_color, 0.0) == base_color
		and WetSurface.shaded_roughness(1.0, 1.0)
			< WetSurface.shaded_roughness(1.0, 0.5)
		and WetSurface.shaded_roughness(1.0, 1.0)
			>= WetSurface.WET_ROUGHNESS
		and WetSurface.shaded_metallic(0.0, 1.0) > 0.0
		and WetSurface.shaded_metallic(0.0, 1.0) <= 1.0
		and WetSurface.shaded_metallic(0.95, 1.0) == 0.95
	)

	# 2. Live world binding: real road tier + avenue line + terrain materials.
	var world = WorldScene.instantiate()
	add_child(world)
	world.set_process(false)
	var materials: Array[StandardMaterial3D] = []
	for tier in world.ROAD_TIERS:
		var tier_material = world.road_tier_materials.get(tier)
		if tier_material is StandardMaterial3D:
			materials.append(tier_material)
	if world.road_avenue_line_material != null:
		materials.append(world.road_avenue_line_material)
	if world.streamer != null and world.streamer.terrain_material != null:
		materials.append(world.streamer.terrain_material)
	var bases: Array[Dictionary] = []
	for material in materials:
		bases.append({
			"albedo": material.albedo_color,
			"roughness": material.roughness,
			"metallic": material.metallic,
		})
	var target_ok := _check(
		"world_targets_bound",
		materials.size() == 5
		and world.wet_surface != null
		and world.wet_surface.target_count() == materials.size()
	)
	var baseline_ok := _check(
		"dry_baseline",
		is_equal_approx(float(world.wet_surface_state()["wetness"]), 0.0)
		and not bool(world.wet_surface_state()["shaded"])
		and _all_base(materials, bases)
	)
	# Duplicate target guard: binding the same material cannot grow the list.
	var no_dup_ok := _check(
		"targets_unique",
		not world.wet_surface.add_target(materials[0])
		and world.wet_surface.target_count() == materials.size()
	)

	# 3. Retain the core and store checksums before any visual weather updates.
	var core = world.core
	var before_placement := str(core.world_placement_checksum())
	var before_road := str(core.road_checksum())
	var before_lot := str(core.lot_checksum())
	var before_terrain := str(core.terrain_delta_checksum())
	var before_signature := str(core.world_state_signature())
	var save_surface_ok := _check(
		"no_save_surface",
		world.wet_surface != null
		and not world.wet_surface.has_method("save")
		and not world.wet_surface.has_method("load")
		and not world.wet_surface.has_method("checksum")
	)

	# 4. Rain ramp on the live shared materials.
	world.weather.set_weather("rain", 1.0)
	world._update_weather(false, 1.0)
	var wet_state_a: Dictionary = world.wet_surface_state()
	var wet_ok := _check(
		"rain_wet",
		is_equal_approx(float(wet_state_a["wetness"]), WetSurface.RAIN_WET_RATE)
		and bool(wet_state_a["shaded"])
		and _all_shaded(materials, bases, float(wet_state_a["wetness"]))
	)
	var snap_a := _snapshots(materials)
	world._update_weather(false, 1.0)
	var wet_state_b: Dictionary = world.wet_surface_state()
	var ramp_live_ok := _check(
		"rain_ramp",
		float(wet_state_b["wetness"]) > float(wet_state_a["wetness"])
		and _all_shaded(materials, bases, float(wet_state_b["wetness"]))
		and _darker_than(materials, snap_a)
	)
	world._update_weather(false, 100.0)
	var cap_state: Dictionary = world.wet_surface_state()
	var cap_live_ok := _check(
		"sustained_rain_cap",
		is_equal_approx(float(cap_state["wetness"]), 1.0)
		and _all_shaded(materials, bases, 1.0)
		and _bounded(materials, bases)
	)
	var full_snap := _snapshots(materials)
	world._update_weather(false, 10.0)
	var cap_stable_ok := _check(
		"cap_holds",
		is_equal_approx(float(world.wet_surface_state()["wetness"]), 1.0)
		and _snapshots_equal(materials, full_snap)
	)

	# 5. Clear/dry decay gradually back to the exact baseline.
	world.weather.set_weather("clear", 0.0)
	world._update_weather(false, 1.0)
	var dry_state_a: Dictionary = world.wet_surface_state()
	var dry_live_ok := _check(
		"dryout_decays",
		is_equal_approx(
			float(dry_state_a["wetness"]), 1.0 - WetSurface.DRY_RATE
		)
		and _all_shaded(materials, bases, float(dry_state_a["wetness"]))
		and _lighter_than(materials, full_snap)
	)
	var steps := 0
	while float(world.wet_surface_state()["wetness"]) > 0.0 and steps < 20:
		world._update_weather(false, 1.0)
		steps += 1
	var dryout_live_ok := _check(
		"dryout_restores_baseline",
		steps <= 10
		and float(world.wet_surface_state()["wetness"]) == 0.0
		and _all_base(materials, bases)
	)
	world._update_weather(false, 5.0)
	var dry_stable_ok := _check(
		"dry_stays_base",
		float(world.wet_surface_state()["wetness"]) == 0.0
		and _all_base(materials, bases)
	)

	# 6. Snow wets (slower) and dry/clear rules still apply.
	world.weather.set_weather("snow", 1.0)
	world._update_weather(false, 1.0)
	var snow_state: Dictionary = world.wet_surface_state()
	var snow_ok := _check(
		"snow_wets",
		is_equal_approx(
			float(snow_state["wetness"]), WetSurface.SNOW_WET_RATE
		)
		and _all_shaded(materials, bases, WetSurface.SNOW_WET_RATE)
	)
	world.weather.set_weather("clear", 0.0)
	world._update_weather(false, 5.0)
	var snow_dry_ok := _check(
		"snow_dryout_restores",
		float(world.wet_surface_state()["wetness"]) == 0.0
		and _all_base(materials, bases)
	)

	# 7. Weather visuals Off suppresses and restores exact baseline.
	world.weather.set_weather("rain", 1.0)
	world._update_weather(false, 2.0)
	var wet_before_off := float(world.wet_surface_state()["wetness"])
	var off_wet_ok := _check(
		"pre_off_wet",
		wet_before_off > 0.0
		and _all_shaded(materials, bases, wet_before_off)
	)
	MenuSettings.apply_weather_visuals(false)
	world._update_weather(false, 1.0)
	var off_state: Dictionary = world.wet_surface_state()
	var off_ok := _check(
		"off_restores_baseline",
		not bool(off_state["enabled"])
		and float(off_state["wetness"]) == 0.0
		and not bool(off_state["shaded"])
		and _all_base(materials, bases)
		and not bool(world.weather.weather_state()["visible"])
		and int(world.weather.weather_state()["particles"]) == 0
	)
	world._update_weather(false, 10.0)
	var off_stays_ok := _check(
		"off_stays_base",
		float(world.wet_surface_state()["wetness"]) == 0.0
		and _all_base(materials, bases)
	)
	MenuSettings.apply_weather_visuals(true)
	world.weather.set_weather("clear", 0.0)
	world._update_weather(false, 1.0)
	var reenable_ok := _check(
		"reenable_dry_baseline",
		bool(world.wet_surface_state()["enabled"])
		and float(world.wet_surface_state()["wetness"]) == 0.0
		and _all_base(materials, bases)
	)

	# 8. Photo mode freezes wetness while live particles keep animating.
	world.weather.set_weather("rain", 1.0)
	world._update_weather(false, 2.0)
	var photo_wet := float(world.wet_surface_state()["wetness"])
	var photo_snap := _snapshots(materials)
	var entered: bool = world._enter_photo_mode()
	var in_photo: bool = world.photo_mode != null and world.photo_mode.is_active()
	# Match the real photo branch and also prove a nonzero delta cannot move it.
	world._update_weather(false, 0.0, true)
	world._update_weather(false, 5.0, true)
	var photo_state: Dictionary = world.wet_surface_state()
	var photo_weather: Dictionary = world.weather.weather_state()
	var photo_ok := _check(
		"photo_freezes_wetness",
		entered and in_photo
		and photo_wet > 0.0
		and is_equal_approx(float(photo_state["wetness"]), photo_wet)
		and _snapshots_equal(materials, photo_snap)
		and not bool(photo_weather["frozen"])
		and bool(photo_weather["emitting"])
	)
	var exited: bool = world._exit_photo_mode()
	var exit_holds_ok := _check(
		"photo_exit_keeps_state",
		exited
		and not world.photo_mode.is_active()
		and is_equal_approx(
			float(world.wet_surface_state()["wetness"]), photo_wet
		)
		and _snapshots_equal(materials, photo_snap)
	)

	# 9. D-021 pause freezes wetness and particles; resuming continues.
	world._apply_time_pause(true, "manual")
	var pause_wet := float(world.wet_surface_state()["wetness"])
	world.weather.set_weather("clear", 0.0)
	world._update_weather(true, 0.0)
	world._update_weather(true, 5.0)
	var pause_state: Dictionary = world.wet_surface_state()
	var pause_weather: Dictionary = world.weather.weather_state()
	var pause_ok := _check(
		"pause_freezes",
		world.time_paused
		and is_equal_approx(float(pause_state["wetness"]), pause_wet)
		and _snapshots_equal(materials, photo_snap)
		and bool(pause_weather["frozen"])
		and not bool(pause_weather["emitting"])
	)
	world._apply_time_pause(false)
	world._update_weather(false, 1.0)
	var resume_ok := _check(
		"pause_resume_dries",
		not world.time_paused
		and float(world.wet_surface_state()["wetness"]) < pause_wet
	)
	world._update_weather(false, 20.0)
	var pause_restore_ok := _check(
		"pause_resume_baseline",
		float(world.wet_surface_state()["wetness"]) == 0.0
		and _all_base(materials, bases)
	)

	# 10. Reduced motion does not change the deterministic rule or materials.
	MenuSettings.apply_reduced_motion(true)
	world.weather.set_weather("rain", 1.0)
	world._update_weather(false, 1.0)
	var rm_state: Dictionary = world.wet_surface_state()
	var reduced_motion_ok := _check(
		"reduced_motion_ok",
		MenuSettings.ensure_reduced_motion_loaded()
		and is_equal_approx(
			float(rm_state["wetness"]), WetSurface.RAIN_WET_RATE
		)
		and _all_shaded(materials, bases, WetSurface.RAIN_WET_RATE)
	)
	world.weather.set_weather("clear", 0.0)
	world._update_weather(false, 5.0)
	reduced_motion_ok = _check(
		"reduced_motion_dry_baseline",
		float(world.wet_surface_state()["wetness"]) == 0.0
		and _all_base(materials, bases)
	) and reduced_motion_ok
	MenuSettings.apply_reduced_motion(false)

	# 11. Reset restores baseline immediately; exit also restores baseline.
	world.weather.set_weather("rain", 1.0)
	world._update_weather(false, 2.0)
	var reset_wet_ok := _check(
		"pre_reset_wet",
		float(world.wet_surface_state()["wetness"]) > 0.0
		and not _all_base(materials, bases)
	)
	world._reset_wet_surface()
	var reset_ok := _check(
		"reset_restores_baseline",
		float(world.wet_surface_state()["wetness"]) == 0.0
		and str(world.wet_surface_state()["condition"]) == "clear"
		and _all_base(materials, bases)
	)
	# Wet again, then destroy the world and verify `_exit_tree` restored base.
	world.weather.set_weather("rain", 1.0)
	world._update_weather(false, 2.0)
	var pre_exit_ok := _check(
		"pre_exit_wet",
		float(world.wet_surface_state()["wetness"]) > 0.0
		and not _all_base(materials, bases)
	)
	world.free()
	var exit_restore_ok := _check(
		"exit_restores_baseline",
		_all_base(materials, bases)
	)

	# 12. Read-only world checksums after all visual sweeps.
	var readonly_ok := _check(
		"readonly_checksums",
		str(core.world_placement_checksum()) == before_placement
		and str(core.road_checksum()) == before_road
		and str(core.lot_checksum()) == before_lot
		and str(core.terrain_delta_checksum()) == before_terrain
		and str(core.world_state_signature()) == before_signature
		and before_signature != ""
	)

	# 13. EN/DE weather labels remain available without new keys.
	var en := WorldI18n.new("en")
	var de := WorldI18n.new("de")
	var i18n_ok := true
	for type in Weather.TYPES:
		var key := Weather.label_key(type)
		var en_value: String = en.t(key)
		var de_value: String = de.t(key)
		i18n_ok = i18n_ok and not en_value.is_empty() \
			and not de_value.is_empty() and not en_value.begins_with("!") \
			and not de_value.begins_with("!") and en_value != de_value
	i18n_ok = i18n_ok and en.t("base.ui.menu.settings.weather_visuals") \
		!= de.t("base.ui.menu.settings.weather_visuals")

	var status := "ok"
	if not (pure_ok and ramp_ok and cap_ok and dryout_ok
			and edge_ok and shade_ok and target_ok and baseline_ok
			and no_dup_ok and save_surface_ok and wet_ok and ramp_live_ok
			and cap_live_ok and cap_stable_ok and dry_live_ok
			and dryout_live_ok and dry_stable_ok and snow_ok
			and snow_dry_ok and off_wet_ok and off_ok and off_stays_ok
			and reenable_ok and photo_ok and exit_holds_ok and pause_ok
			and resume_ok and pause_restore_ok and reduced_motion_ok
			and reset_wet_ok and reset_ok and pre_exit_ok and exit_restore_ok
			and readonly_ok and i18n_ok):
		status = "fail"
	if not failures.is_empty():
		printerr("WET_SURFACE failures: %s" % ", ".join(failures))
	print(
		(
			"WET_SURFACE status=%s checks=%d dry=%d wet=%d ramp=%d dryout=%d "
			+ "off=%d photo=%d restore=%d readonly=%d i18n=%d"
		) % [
			status,
			checks,
			1 if baseline_ok and dry_stable_ok else 0,
			1 if wet_ok and snow_ok else 0,
			1 if ramp_ok and ramp_live_ok and cap_live_ok and cap_stable_ok else 0,
			1 if dryout_ok and dry_live_ok and dryout_live_ok and snow_dry_ok else 0,
			1 if off_ok and off_stays_ok and reenable_ok and off_wet_ok else 0,
			1 if photo_ok and exit_holds_ok else 0,
			1 if reset_ok and exit_restore_ok and pause_restore_ok else 0,
			1 if readonly_ok and save_surface_ok else 0,
			1 if i18n_ok else 0,
		]
	)
	print("WET_SURFACE_SMOKE status=%s" % status)
	get_tree().quit(0 if status == "ok" else 1)


func _all_base(materials: Array[StandardMaterial3D], bases: Array[Dictionary]) -> bool:
	if materials.size() != bases.size():
		return false
	for index in materials.size():
		var material := materials[index]
		var base: Dictionary = bases[index]
		if material.albedo_color != base["albedo"]:
			return false
		if material.roughness != float(base["roughness"]):
			return false
		if material.metallic != float(base["metallic"]):
			return false
	return true


func _all_shaded(
	materials: Array[StandardMaterial3D], bases: Array[Dictionary], wetness: float
) -> bool:
	if materials.size() != bases.size() or wetness <= 0.0:
		return false
	for index in materials.size():
		var material := materials[index]
		var base: Dictionary = bases[index]
		var base_color: Color = base["albedo"]
		if not is_equal_approx(material.albedo_color.r, WetSurface.shaded_albedo(base_color, wetness).r):
			return false
		if not is_equal_approx(material.albedo_color.g, WetSurface.shaded_albedo(base_color, wetness).g):
			return false
		if not is_equal_approx(material.albedo_color.b, WetSurface.shaded_albedo(base_color, wetness).b):
			return false
		if not is_equal_approx(material.albedo_color.a, base_color.a):
			return false
		if not is_equal_approx(material.roughness, WetSurface.shaded_roughness(float(base["roughness"]), wetness)):
			return false
		if not is_equal_approx(material.metallic, WetSurface.shaded_metallic(float(base["metallic"]), wetness)):
			return false
	return true


func _bounded(
	materials: Array[StandardMaterial3D], bases: Array[Dictionary]
) -> bool:
	for index in materials.size():
		var material := materials[index]
		var base: Dictionary = bases[index]
		var base_color: Color = base["albedo"]
		if material.albedo_color.r < 0.0 or material.albedo_color.r > base_color.r + 0.0001:
			return false
		if material.albedo_color.g < 0.0 or material.albedo_color.g > base_color.g + 0.0001:
			return false
		if material.albedo_color.b < 0.0 or material.albedo_color.b > base_color.b + 0.0001:
			return false
		if not is_equal_approx(material.albedo_color.a, base_color.a):
			return false
		if material.roughness < WetSurface.WET_ROUGHNESS - 0.0001 or material.roughness > 1.0:
			return false
		if material.metallic < 0.0 or material.metallic > 1.0:
			return false
	return true


func _snapshots(materials: Array[StandardMaterial3D]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for material in materials:
		result.append({
			"albedo": material.albedo_color,
			"roughness": material.roughness,
			"metallic": material.metallic,
		})
	return result


func _snapshots_equal(
	materials: Array[StandardMaterial3D], snapshots: Array[Dictionary]
) -> bool:
	if materials.size() != snapshots.size():
		return false
	for index in materials.size():
		var material := materials[index]
		var snap: Dictionary = snapshots[index]
		if material.albedo_color != snap["albedo"]:
			return false
		if material.roughness != float(snap["roughness"]):
			return false
		if material.metallic != float(snap["metallic"]):
			return false
	return true


func _darker_than(
	materials: Array[StandardMaterial3D], snapshots: Array[Dictionary]
) -> bool:
	var changed := false
	for index in materials.size():
		var material := materials[index]
		var previous: Color = snapshots[index]["albedo"]
		if material.albedo_color.r >= previous.r:
			return false
		changed = true
	return changed


func _lighter_than(
	materials: Array[StandardMaterial3D], snapshots: Array[Dictionary]
) -> bool:
	var changed := false
	for index in materials.size():
		var material := materials[index]
		var previous: Color = snapshots[index]["albedo"]
		if material.albedo_color.r <= previous.r:
			return false
		changed = true
	return changed
