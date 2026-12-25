extends Node3D

## Headless contract for the warm night-window overlay (`night_lights.gd`).
##
## Builds a completed starter home, a completed workplace, and one site still
## under construction, then drives the real overlay controller:
##
##   * noon draws no windows; midnight lights every eligible completed building
##     with warm unshaded colour;
##   * the under-construction site contributes no windows;
##   * an unoccupied completed home is dimmer than the occupied home;
##   * `day_night = false` turns the overlay fully off;
##   * the dusk->midnight->dawn fade is smooth and bounded;
##   * rain and snow dim the lights by type and intensity;
##   * photo-mode filters leave the lit overlay visible;
##   * two controllers agree, and repeated refreshes are stable;
##   * world, construction, and population checksums are unchanged.
##
## Prints one `NIGHT_LIGHTS status=...` line and exits non-zero on failure.
## Run it with:
##   godot --headless --path godot res://night_lights_smoke.tscn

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

const HOME_SPOTS := [Vector2(169.0, 125.0), Vector2(169.0, 135.0), Vector2(175.0, 135.0)]
const WORK_SPOTS := [Vector2(193.0, 125.0), Vector2(189.0, 135.0), Vector2(181.0, 135.0)]
const SITE_SPOTS := [Vector2(169.0, 145.0), Vector2(175.0, 145.0), Vector2(193.0, 145.0)]

var core
var lights
var checks := 0
var failures: Array[String] = []


func _ready() -> void:
	core = TownsmithCore.new()
	var smoke_camera := Node3D.new()
	smoke_camera.name = "NightLightsSmokeCamera"
	add_child(smoke_camera)
	smoke_camera.position = Vector3(181.0, 41.0, 135.0)
	lights = NightLights.new()
	lights.name = "NightLightsSmoke"
	add_child(lights)
	lights.bind(core)
	lights.bind_camera(smoke_camera)

	var home: Dictionary = _place_starter("base:cottage", HOME_SPOTS)
	var work: Dictionary = _place_starter("base:workshop", WORK_SPOTS)
	if home.is_empty() or work.is_empty():
		_finish("place")
		return
	var home_id := int(home.get("id", -1))
	var work_id := int(work.get("id", -1))
	core.construction_add_materials(1_000_000)
	if not _complete([home_id, work_id]):
		_finish("complete")
		return
	# A fresh site placed after the pair completes stays under construction.
	var site: Dictionary = _place_starter("base:cottage", SITE_SPOTS)
	if site.is_empty():
		_finish("construction_site")
		return
	var site_id := int(site.get("id", -1))
	if site_id < 0:
		_finish("construction_id")
		return

	lights.refresh()
	var noon_ok := false
	var midnight_ok := false
	var construction_ok := true
	var off_ok := true
	var weather_ok := false
	var photo_ok := false

	# 1. Construction is skipped and completed buildings each own four windows.
	construction_ok = _check(
		"construction_dark",
		not lights.building_levels.has(site_id)
		and lights.window_count() == 8
		and not _has_window_for(site_id)
	) and construction_ok
	construction_ok = _check(
		"completed_buildings",
		lights.building_levels.has(home_id)
		and lights.building_levels.has(work_id)
		and str(lights.building_kinds.get(home_id, "")) == "residential"
		and str(lights.building_kinds.get(work_id, "")) == "commercial"
	) and construction_ok

	# 2. Noon: fully off, no visible instances, black material.
	lights.update(NOON_SECONDS, true, "clear", 0.0, true)
	var noon: Dictionary = lights.snapshot()
	noon_ok = _check(
		"noon_off",
		not bool(noon["lit"])
		and is_equal_approx(float(noon["strength"]), 0.0)
		and is_equal_approx(float(noon["night_factor"]), 0.0)
		and int(noon["visible_windows"]) == 0
		and lights.lit_window_count() == 0
		and lights.multimesh.visible_instance_count == 0
		and not lights.multimesh_instance.visible
		and is_zero_approx(lights.material.albedo_color.r)
	)

	# 3. Midnight: every window is lit in warm colour.
	lights.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	var midnight: Dictionary = lights.snapshot()
	var dim_warm: Color = lights.window_color(0)
	var full_warm: Color = lights.window_color(4)
	midnight_ok = _check(
		"midnight_on",
		bool(midnight["lit"])
		and is_equal_approx(float(midnight["strength"]), 1.0)
		and int(midnight["visible_windows"]) == 8
		and lights.lit_window_count() == 8
		and lights.multimesh.visible_instance_count == 8
		and lights.multimesh_instance.visible
		and full_warm.r > full_warm.g and full_warm.g > full_warm.b
		and full_warm.r > 0.9
		and dim_warm.r > 0.0 and dim_warm.r < full_warm.r * 0.5
		and lights.material.albedo_color.r > 0.9
	)

	# 4. Fade in from dusk to midnight and out toward dawn.
	var dusk_factor := NightLights.night_factor(DUSK_SECONDS, true)
	var slope_factor := NightLights.night_factor(DUSK_SLOPE_SECONDS, true)
	var dawn_factor := NightLights.night_factor(DAWN_SECONDS, true)
	var fade_ok := _check(
		"fade_bounds",
		dusk_factor < 0.001
		and slope_factor > 0.2 and slope_factor < 0.8
		and dawn_factor < 0.001
		and is_equal_approx(
			NightLights.night_factor(NOON_SECONDS, true), 0.0
		)
		and is_equal_approx(
			NightLights.night_factor(MIDNIGHT_SECONDS, true), 1.0
		)
	)
	if not fade_ok:
		failures.append("fade")

	# 5. Weather dimming: rain 0.65, snow 0.80, lerped by intensity; clear 1.
	lights.update(MIDNIGHT_SECONDS, true, "rain", 1.0, true)
	var rain_strength := float(lights.snapshot()["strength"])
	var rain_dim := float(lights.snapshot()["weather_dim"])
	lights.update(MIDNIGHT_SECONDS, true, "rain", 0.5, true)
	var half_rain := float(lights.snapshot()["strength"])
	lights.update(MIDNIGHT_SECONDS, true, "snow", 1.0, true)
	var snow_strength := float(lights.snapshot()["strength"])
	lights.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	var clear_strength := float(lights.snapshot()["strength"])
	weather_ok = _check(
		"weather_dim",
		is_equal_approx(rain_dim, NightLights.RAIN_DIM)
		and is_equal_approx(rain_strength, NightLights.RAIN_DIM)
		and is_equal_approx(half_rain, (1.0 + NightLights.RAIN_DIM) * 0.5)
		and is_equal_approx(snow_strength, NightLights.SNOW_DIM)
		and is_equal_approx(clear_strength, 1.0)
		and rain_strength < snow_strength and snow_strength < clear_strength
		and lights.is_lit()
	)

	# 6. Disabled pins everything off, then re-enabling restores the same look.
	lights.update(MIDNIGHT_SECONDS, false, "clear", 0.0, true)
	var disabled: Dictionary = lights.snapshot()
	off_ok = _check(
		"disabled_off",
		not bool(disabled["enabled"])
		and not bool(disabled["lit"])
		and is_equal_approx(float(disabled["strength"]), 0.0)
		and int(disabled["visible_windows"]) == 0
		and not lights.multimesh_instance.visible
		and is_zero_approx(lights.material.albedo_color.r)
	) and off_ok
	lights.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	off_ok = _check(
		"reenabled_on",
		lights.is_lit() and lights.lit_window_count() == 8
	) and off_ok

	# 7. Unoccupied home is dimmer; moving a household in brings it to full.
	var unoccupied_level: float = lights.building_level(home_id)
	var unoccupied_strength: float = lights.building_strength(home_id)
	off_ok = _check(
		"unoccupied_dim_initial",
		is_equal_approx(unoccupied_level, NightLights.UNOCCUPIED_DIM)
		and unoccupied_level < lights.building_level(work_id)
		and is_equal_approx(lights.building_level(work_id), 1.0)
	) and off_ok
	var moved_in := false
	for _step in 20:
		core.population_tick(SEED, 120.0)
		if _home_residents(home_id) > 0:
			moved_in = true
			break
	off_ok = _check("population_moved_in", moved_in) and off_ok
	var dim_ok := false
	if moved_in:
		lights.refresh()
		var occupied_level: float = lights.building_level(home_id)
		var occupied_strength: float = lights.building_strength(home_id)
		dim_ok = _check(
			"unoccupied_dimmer",
			is_equal_approx(unoccupied_level, NightLights.UNOCCUPIED_DIM)
			and is_equal_approx(occupied_level, 1.0)
			and occupied_strength > unoccupied_strength
			and is_equal_approx(occupied_strength, 1.0)
		)
	else:
		failures.append("unoccupied_dimmer")
		checks += 1

	# 8. Photo-mode filters leave the lit overlay rendered.
	var photo_mode = PhotoMode.new()
	photo_mode.setup(self, WorldI18n.new("en"), [], [], [], null, null)
	var entered: bool = photo_mode.enter()
	photo_mode.cycle_filter()
	photo_ok = _check(
		"photo_filter_keeps_lights",
		entered
		and photo_mode.filter_id() == "warm"
		and lights.multimesh_instance.visible
		and lights.lit_window_count() == 8
		and lights.material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED
	)
	photo_mode.exit()
	if photo_mode._root != null and is_instance_valid(photo_mode._root):
		photo_mode._root.queue_free()

	# 9. Read-only presentation: checksums stay byte-identical across refresh
	#    and update churn, and the module exposes no save/load/checksum surface.
	var checksums_before := _checksums()
	for index in 60:
		if index % 7 == 0:
			lights.refresh()
		lights.update(
			float(index) * 1.0,
			index % 11 != 0,
			["clear", "rain", "snow"][index % 3],
			float(index % 5) * 0.2
		)
	var checksums_after := _checksums()
	var readonly_ok := _check(
		"checksums_unchanged",
		checksums_before == checksums_after
	)
	readonly_ok = _check(
		"no_save_surface",
		not lights.has_method("save")
		and not lights.has_method("load")
		and not lights.has_method("checksum")
	) and readonly_ok
	if not readonly_ok:
		failures.append("readonly")

	# 10. Deterministic: a second controller on the same state draws the same
	#     layout and colours, and a repeated refresh is idempotent.
	lights.refresh()
	lights.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	var stable_ok := true
	var first_sig: String = lights.signature()
	var first_snapshot: Dictionary = lights.snapshot()
	var first_colors: Array[Color] = []
	for index in lights.window_count():
		first_colors.append(lights.window_color(index))
	var second = NightLights.new()
	second.name = "NightLightsSmokeSecond"
	add_child(second)
	second.bind(core)
	second.bind_camera(lights._camera)
	second.refresh()
	second.update(MIDNIGHT_SECONDS, true, "clear", 0.0, true)
	stable_ok = _check(
		"second_controller_matches",
		second.signature() == first_sig
		and int(second.snapshot()["windows"]) == int(first_snapshot["windows"])
		and bool(second.snapshot()["lit"]) == bool(first_snapshot["lit"])
		and is_equal_approx(
			float(second.snapshot()["strength"]),
			float(first_snapshot["strength"])
		)
		and second.building_levels == lights.building_levels
		and second.building_kinds == lights.building_kinds
		and _same_colors(second, first_colors)
	)
	lights.update(NOON_SECONDS, true, "clear", 0.0)
	lights.update(MIDNIGHT_SECONDS, true, "clear", 0.0)
	lights.refresh()
	var repeat_ok := _check(
		"refresh_idempotent",
		lights.signature() == first_sig
		and lights.window_count() == int(first_snapshot["windows"])
		and lights.snapshot()["building_levels"] == first_snapshot["building_levels"]
	)
	stable_ok = stable_ok and repeat_ok
	second.queue_free()

	var status := "ok" if failures.is_empty() else "error"
	if failures.is_empty():
		print(
			"NIGHT_LIGHTS status=ok checks=%d noon=%d midnight=%d construction=%d dim=%d off=%d stable=%d"
			% [
				checks,
				1 if noon_ok else 0,
				1 if midnight_ok else 0,
				1 if construction_ok else 0,
				1 if dim_ok else 0,
				1 if off_ok else 0,
				1 if stable_ok else 0,
			]
		)
	else:
		print(
			"NIGHT_LIGHTS status=error checks=%d problem=%s"
			% [checks, failures[0]]
		)
	_finish_quit(status == "ok")


func _finish(reason: String) -> void:
	failures.append(reason)
	print("NIGHT_LIGHTS status=error checks=%d problem=%s" % [checks, reason])
	_finish_quit(false)


func _finish_quit(ok: bool) -> void:
	if ok:
		get_tree().quit(0)
	else:
		for failure in failures:
			printerr("NIGHT_LIGHTS_FAIL %s" % failure)
		get_tree().quit(1)


func _check(label: String, condition: bool) -> bool:
	checks += 1
	if not condition:
		failures.append(label)
	return condition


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
	for index in lights.window_count():
		if lights.window_building_id(index) == placement_id:
			return true
	return false


func _same_colors(controller, expected: Array[Color]) -> bool:
	if controller.window_count() != expected.size():
		return false
	for index in expected.size():
		if not controller.window_color(index).is_equal_approx(expected[index]):
			return false
	return true


func _checksums() -> Dictionary:
	return {
		"world": str(core.world_placement_checksum()),
		"construction": str(core.construction_checksum()),
		"population": str(core.population_checksum()),
	}
