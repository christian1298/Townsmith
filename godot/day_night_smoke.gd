extends SceneTree

## Headless contract for the visual day/night cycle (docs/102, docs/100).
##
## Drives the real `day_night.gd` controller over one sun/moon light and the
## cheap colour environment, at noon, dusk, and midnight. It asserts:
##
##   * the celestial elevation, light energy, and warm/cool colour ordering;
##   * the night ambient floor stays above the readable minimum;
##   * `day_night = false` pins every visual value at noon;
##   * a frozen (paused) clock leaves the light untouched and resumes on the
##     next simulated second;
##   * `[gameplay] day_night` sanitizes, persists, and reloads.
##
## It also times 20,000 applies to prove the per-frame path is small, and
## reports the light/draw-call/VRAM expectation. Nothing here touches the
## simulation clock, save data, or a checksum.
##
## Run it with:
##   godot --headless --path godot --script res://day_night_smoke.gd

const DayNight = preload("res://day_night.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SETTINGS_PATH := "user://settings_day_night_smoke.cfg"
const NOON_SECONDS := 30.0
## 0.70 of a day: the sun is low but still above the horizon.
const DUSK_SECONDS := 44.0
const MIDNIGHT_SECONDS := 0.0
const COST_UPDATES := 20000


func _init() -> void:
	var checks := 0
	var status := "ok"
	var noon_ok := false
	var dusk_ok := false
	var night_ok := false
	var floor_ok := false
	var off_ok := false
	var frozen_ok := false
	var persist_ok := false
	_remove(SETTINGS_PATH)

	var light := DirectionalLight3D.new()
	light.name = "SunMoon"
	var environment := Environment.new()
	var cycle := DayNight.new()
	cycle.setup(light, environment)

	# 1. Three clock points, applied through the real controller.
	cycle.apply(NOON_SECONDS, true, true)
	var noon := cycle.snapshot()
	checks += 1
	var noon_light_energy := float(noon["light_energy"])
	var noon_elevation := float(noon["body_elevation_deg"])
	var noon_ambient := float(noon["ambient_energy"])
	var noon_color: Color = noon["light_color"]

	cycle.apply(DUSK_SECONDS, true, true)
	var dusk := cycle.snapshot()
	checks += 1
	var dusk_light_energy := float(dusk["light_energy"])
	var dusk_elevation := float(dusk["body_elevation_deg"])
	var dusk_ambient := float(dusk["ambient_energy"])
	var dusk_color: Color = dusk["light_color"]

	cycle.apply(MIDNIGHT_SECONDS, true, true)
	var night := cycle.snapshot()
	checks += 1
	var night_light_energy := float(night["light_energy"])
	var night_elevation := float(night["body_elevation_deg"])
	var night_ambient := float(night["ambient_energy"])
	var night_color: Color = night["light_color"]

	# 2. Angles and energy fall from noon through dusk to midnight; the dusk
	#    light is warm and the moonlight is cool.
	noon_ok = (
		noon_elevation > dusk_elevation
		and dusk_elevation > night_elevation
		and noon_light_energy > dusk_light_energy
		and dusk_light_energy > night_light_energy
		and noon_ambient > dusk_ambient
		and noon_color.r >= noon_color.b
	)
	if not noon_ok:
		status = "noon"
	checks += 1

	dusk_ok = (
		dusk_elevation > 0.0
		and dusk_elevation < noon_elevation
		and dusk_color.r > dusk_color.b
		and dusk_light_energy > night_light_energy
	)
	if not dusk_ok:
		status = "dusk"
	checks += 1

	night_ok = (
		night_elevation < 0.0
		and night_color.b > night_color.r
		and night_light_energy > 0.0
	)
	if not night_ok:
		status = "night"
	checks += 1

	# 3. Night stays readable: ambient energy never drops below the floor and
	#    the moon still lights the city.
	floor_ok = (
		night_ambient >= DayNight.NIGHT_AMBIENT_FLOOR
		and night_ambient > 0.0
		and (night["ambient_color"] as Color).v > 0.0
		and night_light_energy >= DayNight.NIGHT_LIGHT_ENERGY
	)
	if not floor_ok:
		status = "floor"
	checks += 1
	if night_ambient < DayNight.NIGHT_AMBIENT_FLOOR:
		status = "floor"

	# 4. Off pins noon, at every clock point.
	var off_midnight := DayNight.sample(MIDNIGHT_SECONDS, false)
	var off_dusk := DayNight.sample(DUSK_SECONDS, false)
	off_ok = (
		_same_visual(off_midnight, noon)
		and _same_visual(off_dusk, noon)
		and float(off_midnight["day_fraction"]) == DayNight.NOON_FRACTION
	)
	cycle.apply(MIDNIGHT_SECONDS, false, true)
	off_ok = off_ok and _same_visual(cycle.snapshot(), noon)
	if not off_ok:
		status = "off"
	checks += 1

	# 5. A paused clock (the world passes the same `_game_seconds` every frame)
	#    changes nothing; the next simulated second moves the light again.
	cycle.apply(NOON_SECONDS, true, true)
	var frozen := cycle.snapshot()
	var frozen_rotation: Vector3 = light.rotation_degrees
	var advanced_while_frozen := false
	for _frame in 5:
		advanced_while_frozen = cycle.apply(NOON_SECONDS, true) \
			or advanced_while_frozen
	var still_frozen := _same_visual(cycle.snapshot(), frozen) \
		and light.rotation_degrees.is_equal_approx(frozen_rotation)
	var resumed := cycle.apply(NOON_SECONDS + 2.0, true)
	frozen_ok = (
		not advanced_while_frozen
		and still_frozen
		and resumed
		and not light.rotation_degrees.is_equal_approx(frozen_rotation)
	)
	if not frozen_ok:
		status = "frozen"
	checks += 1

	# 6. Sanitize, persist, and reload `[gameplay] day_night`.
	persist_ok = (
		bool(MenuSettings.defaults()["day_night"])
		and MenuSettings.sanitize_day_night(null)
		and MenuSettings.sanitize_day_night("off")
		and MenuSettings.sanitize_day_night(true)
		and not MenuSettings.sanitize_day_night(false)
	)
	checks += 1
	var saved := MenuSettings.save_to(
		SETTINGS_PATH, 50, false, null, null, null, null, null, null, null,
		null, null, null, null, null, null, null, false
	)
	checks += 1
	if saved != OK:
		persist_ok = false
		status = "persist_write"
	else:
		var loaded := MenuSettings.load_from(SETTINGS_PATH)
		checks += 1
		if bool(loaded["day_night"]):
			persist_ok = false
			status = "persist_off"
		if MenuSettings.load_day_night(SETTINGS_PATH):
			persist_ok = false
			status = "persist_load"
		if MenuSettings.apply_day_night(true) != true:
			persist_ok = false
			status = "persist_apply"
		if MenuSettings.load_day_night(SETTINGS_PATH) != false:
			persist_ok = false
			status = "persist_reload"
		MenuSettings.apply_day_night(true)
	if not persist_ok:
		status = "persist"
	# A hand-edited unknown value falls back to On.
	var config := ConfigFile.new()
	config.set_value("settings", "version", MenuSettings.VERSION)
	config.set_value("gameplay", "day_night", "sometimes")
	checks += 1
	if config.save(SETTINGS_PATH) != OK:
		persist_ok = false
		status = "persist_invalid_write"
	else:
		var invalid := MenuSettings.load_from(SETTINGS_PATH)
		checks += 1
		if not bool(invalid["day_night"]):
			persist_ok = false
			status = "persist_invalid"
	if not persist_ok:
		status = "persist"

	# 7. Per-frame cost. The world path builds no Dictionary and allocates no
	#    objects; this loop only re-samples and writes the existing nodes.
	var started := Time.get_ticks_usec()
	for index in COST_UPDATES:
		cycle.apply(float(index) * 0.001, true)
	var elapsed_us := Time.get_ticks_usec() - started
	var per_update_us := float(elapsed_us) / float(COST_UPDATES)
	checks += 1
	var cost_ok := per_update_us < 100.0
	if not cost_ok:
		status = "cost"
	printerr(
		"DAY_NIGHT_COST updates=%d us_per_update=%.3f lights=1 draw_calls=0 vram=unchanged"
		% [COST_UPDATES, per_update_us]
	)

	if not cost_ok:
		status = "cost"
	# A failed group wins over an earlier status, but an ok run is unchanged.
	if status == "ok" and not (noon_ok and dusk_ok and night_ok and floor_ok
			and off_ok and frozen_ok and persist_ok and cost_ok):
		status = "checks"

	light.free()
	_remove(SETTINGS_PATH)
	print(
		"DAY_NIGHT status=%s checks=%d noon=%d dusk=%d night=%d floor=%d off=%d frozen=%d persist=%d"
		% [
			"ok" if status == "ok" else status,
			checks,
			1 if noon_ok else 0,
			1 if dusk_ok else 0,
			1 if night_ok else 0,
			1 if floor_ok else 0,
			1 if off_ok else 0,
			1 if frozen_ok else 0,
			1 if persist_ok else 0,
		]
	)
	quit(0 if status == "ok" else 1)


func _same_visual(first: Dictionary, second: Dictionary) -> bool:
	for key in ["light_pitch_deg", "light_yaw_deg", "light_energy",
			"ambient_energy", "day_fraction"]:
		if not is_equal_approx(float(first[key]), float(second[key])):
			return false
	for key in ["light_color", "ambient_color", "sky_color"]:
		if not (first[key] as Color).is_equal_approx(second[key] as Color):
			return false
	return true


func _remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
