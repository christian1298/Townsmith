extends Node3D

## Headless contract for the visual weather layer (`godot/weather.gd`).
##
## Drives the real controller over a camera and the two GPU emitters and
## asserts:
##
##   * clear draws nothing, rain and snow emit and are visible;
##   * intensity clamps (and wrong tokens fall back to clear);
##   * the visuals toggle hides every particle and re-enabling restores them;
##   * the forecast is deterministic per simulated day and seed, never the
##     wall clock, and matches `forecast_for`;
##   * the layer follows the camera and hides when zoomed out;
##   * D-021 freeze stops motion in place without changing the chosen weather;
##   * the core world checksum is untouched (read-only presentation);
##   * the EN and DE labels exist for every type;
##   * `[gameplay] weather_visuals` sanitizes, persists, and reloads.
##
## Prints one stable `WEATHER status=...` line plus `WEATHER_SMOKE status=ok`.
## Run it with:
##   godot --headless --path godot res://weather_smoke.tscn

const Weather = preload("res://weather.gd")
const MenuSettings = preload("res://menu_settings.gd")
const WorldI18n = preload("res://world_i18n.gd")

const SETTINGS_PATH := "user://settings_weather_smoke.cfg"
const SEED := 2026
const DAY_SECONDS := 60.0
const NEAR_DISTANCE := 80.0
const FAR_DISTANCE := Weather.MAX_VISIBLE_DISTANCE_M + 60.0

var checks := 0
var failures: Array[String] = []


func _ready() -> void:
	_remove(SETTINGS_PATH)

	var weather := Weather.new()
	weather.name = "WeatherSmoke"
	add_child(weather)
	weather.setup(SEED)
	var camera := Camera3D.new()
	camera.name = "SmokeCamera"
	add_child(camera)
	camera.position = Vector3(12.0, 30.0, -8.0)

	# 1. Clear draws nothing at all.
	weather.set_weather("clear", 0.8)
	weather.update(0.0, camera, NEAR_DISTANCE, true)
	var state := weather.weather_state()
	var clear_ok := _check(
		"clear_draws_nothing",
		str(state["type"]) == "clear"
		and int(state["particles"]) == 0
		and not bool(state["visible"])
		and not bool(state["emitting"])
		and not bool(state["rain_visible"])
		and not bool(state["snow_visible"])
	)

	# 2. Rain emits thin billboarded streaks and is visible.
	weather.set_weather("rain", 0.7)
	weather.update(0.0, camera, NEAR_DISTANCE, true)
	state = weather.weather_state()
	var rain_ok := _check(
		"rain_visible_and_emitting",
		str(state["type"]) == "rain"
		and bool(state["visible"])
		and bool(state["rain_visible"])
		and not bool(state["snow_visible"])
		and bool(state["emitting"])
		and int(state["particles"]) > 0
		and is_equal_approx(float(state["intensity"]), 0.7)
		and weather.rain_particles != null
		and weather.rain_particles.amount > 0
		and weather.rain_particles.amount_ratio > 0.0
	)

	# 3. Snow emits soft points and switches the rain emitter off.
	weather.set_weather("snow", 0.6)
	weather.update(0.0, camera, NEAR_DISTANCE, true)
	state = weather.weather_state()
	var snow_ok := _check(
		"snow_visible_and_emitting",
		str(state["type"]) == "snow"
		and bool(state["visible"])
		and bool(state["snow_visible"])
		and not bool(state["rain_visible"])
		and bool(state["emitting"])
		and int(state["particles"]) > 0
		and weather.snow_particles != null
		and weather.snow_particles.amount > 0
	)

	# 4. Intensity clamps, and wrong tokens fall back to clear.
	var clamp_ok := true
	weather.set_weather("rain", 1.7)
	weather.update(0.0, camera, NEAR_DISTANCE, true)
	clamp_ok = _check(
		"clamp_high", is_equal_approx(float(weather.weather_state()["intensity"]), 1.0)
	) and clamp_ok
	weather.set_weather("snow", -0.4)
	weather.update(0.0, camera, NEAR_DISTANCE, true)
	state = weather.weather_state()
	clamp_ok = _check(
		"clamp_low",
		is_equal_approx(float(state["intensity"]), 0.0)
		and not bool(state["visible"])
		and int(state["particles"]) == 0
	) and clamp_ok
	weather.set_weather("rain", NAN)
	weather.update(0.0, camera, NEAR_DISTANCE, true)
	clamp_ok = _check(
		"clamp_nan", is_equal_approx(float(weather.weather_state()["intensity"]), 0.0)
	) and clamp_ok
	weather.set_weather("hail", 0.5)
	weather.update(0.0, camera, NEAR_DISTANCE, true)
	state = weather.weather_state()
	clamp_ok = _check(
		"unknown_type_clears",
		str(state["type"]) == "clear"
		and not bool(state["visible"])
		and int(state["particles"]) == 0
	) and clamp_ok

	# 5. Toggle off hides every emitter; on restores the same weather.
	weather.set_weather("rain", 0.9)
	weather.update(0.0, camera, NEAR_DISTANCE, false)
	state = weather.weather_state()
	var toggle_ok := _check(
		"toggle_off_hides",
		not bool(state["visible"])
		and not bool(state["emitting"])
		and not bool(state["rain_visible"])
		and not bool(state["snow_visible"])
		and int(state["particles"]) == 0
	)
	weather.update(0.0, camera, NEAR_DISTANCE, true)
	state = weather.weather_state()
	toggle_ok = _check(
		"toggle_on_restores",
		bool(state["visible"]) and bool(state["emitting"])
		and bool(state["rain_visible"])
	) and toggle_ok

	# 6. Distance gate and camera follow: the layer hides past the zoom limit
	#    and re-centres its recycled volume on the camera every update.
	weather.update(0.0, camera, FAR_DISTANCE, true)
	toggle_ok = _check(
		"far_camera_hides",
		not bool(weather.weather_state()["visible"])
		and not bool(weather.weather_state()["in_range"])
	) and toggle_ok
	camera.position = Vector3(120.0, 30.0, -80.0)
	weather.update(0.0, camera, NEAR_DISTANCE, true)
	toggle_ok = _check(
		"follows_camera",
		bool(weather.weather_state()["visible"])
		and weather.global_position.is_equal_approx(camera.global_position)
	) and toggle_ok

	# 7. D-021 freeze stops emission and motion without changing the weather.
	weather.update(0.0, camera, NEAR_DISTANCE, true, true)
	state = weather.weather_state()
	var frozen_ok := _check(
		"freeze_holds_weather",
		bool(state["visible"])
		and not bool(state["emitting"])
		and bool(state["frozen"])
		and weather.rain_particles.speed_scale == 0.0
	)
	weather.update(0.0, camera, NEAR_DISTANCE, true, false)
	frozen_ok = _check(
		"freeze_resumes",
		bool(weather.weather_state()["emitting"])
		and not bool(weather.weather_state()["frozen"])
		and weather.rain_particles.speed_scale == 1.0
	) and frozen_ok

	# 8. Deterministic forecast per simulated day and seed, never wall clock.
	var deterministic_ok := true
	var sample := Weather.forecast_for(7, SEED)
	var repeat := Weather.forecast_for(7, SEED)
	deterministic_ok = _check(
		"forecast_same_day_seed",
		str(sample["type"]) == str(repeat["type"])
		and is_equal_approx(
			float(sample["intensity"]), float(repeat["intensity"])
		)
		and int(sample["season"]) == int(repeat["season"])
	) and deterministic_ok
	deterministic_ok = _check(
		"day_boundaries",
		Weather.day_for(59.9) == 0
		and Weather.day_for(DAY_SECONDS) == 1
		and Weather.day_for(-5.0) == 0
		and Weather.day_for(NAN) == 0
	) and deterministic_ok
	# The same day inside the day maps to one forecast, and the state matches
	# the pure sample; a second controller with the same seed agrees.
	weather.set_auto()
	weather.update(7.0 * DAY_SECONDS + 1.0, camera, NEAR_DISTANCE, true)
	var first_day := weather.weather_state()
	weather.update(7.0 * DAY_SECONDS + 59.0, camera, NEAR_DISTANCE, true)
	var same_day := weather.weather_state()
	var other := Weather.new()
	other.setup(SEED)
	other.set_auto()
	add_child(other)
	other.update(7.0 * DAY_SECONDS + 30.0, camera, NEAR_DISTANCE, true)
	var other_state := other.weather_state()
	deterministic_ok = _check(
		"auto_forecast_matches_day",
		int(first_day["day"]) == 7
		and str(first_day["type"]) == str(sample["type"])
		and is_equal_approx(
			float(first_day["intensity"]), float(sample["intensity"])
		)
		and str(same_day["type"]) == str(first_day["type"])
		and is_equal_approx(
			float(same_day["intensity"]), float(first_day["intensity"])
		)
		and str(other_state["type"]) == str(first_day["type"])
	) and deterministic_ok
	weather.update(8.0 * DAY_SECONDS, camera, NEAR_DISTANCE, true)
	var next_day := weather.weather_state()
	var expected := Weather.forecast_for(8, SEED)
	deterministic_ok = _check(
		"next_day_forecast",
		int(next_day["day"]) == 8
		and str(next_day["type"]) == str(expected["type"])
		and is_equal_approx(
			float(next_day["intensity"]), float(expected["intensity"])
		)
	) and deterministic_ok
	# A year of days is not a constant: clear, rain, and snow all appear and a
	# different seed eventually diverges.
	var seen := {}
	var diverged := false
	for day in 365:
		var forecast := Weather.forecast_for(day, SEED)
		seen[str(forecast["type"])] = true
		var alternate := Weather.forecast_for(day, SEED + 1)
		if str(alternate["type"]) != str(forecast["type"]) \
				or not is_equal_approx(
					float(alternate["intensity"]), float(forecast["intensity"])
				):
			diverged = true
	deterministic_ok = _check(
		"forecast_varies",
		seen.has("clear") and seen.has("rain") and seen.has("snow") and diverged
	) and deterministic_ok
	other.queue_free()

	# 9. Read-only: the weather layer never touches the authoritative world.
	var readonly_ok := true
	var core = null
	if ClassDB.class_exists("TownsmithCore"):
		core = TownsmithCore.new()
		var checksum_before := str(core.world_placement_checksum())
		weather.set_weather("snow", 1.0)
		for index in 50:
			weather.update(
				float(index), camera, NEAR_DISTANCE, index % 2 == 0, index % 3 == 0
			)
		weather.set_weather("rain", 0.5)
		weather.update(0.0, camera, NEAR_DISTANCE, true)
		readonly_ok = _check(
			"world_checksum_unchanged",
			str(core.world_placement_checksum()) == checksum_before
		)
		readonly_ok = _check(
			"no_save_surface",
			not weather.has_method("save")
			and not weather.has_method("load")
			and not weather.has_method("checksum")
		) and readonly_ok
	else:
		readonly_ok = _check("core_available", false)
	# `weather_state` is a copy, so a caller cannot mutate the controller.
	state = weather.weather_state()
	state["type"] = "mutated"
	state["intensity"] = 9.0
	readonly_ok = _check(
		"state_is_a_copy",
		str(weather.weather_state()["type"]) == "rain"
		and float(weather.weather_state()["intensity"]) <= 1.0
	) and readonly_ok

	# 10. EN and DE labels for every type and the section label.
	var i18n_ok := true
	var locales := [WorldI18n.new("en"), WorldI18n.new("de")]
	for type in Weather.TYPES:
		var key := Weather.label_key(type)
		var en: String = locales[0].t(key)
		var de: String = locales[1].t(key)
		i18n_ok = _check(
			"label_%s" % type,
			not en.is_empty() and not en.begins_with("!")
			and not de.is_empty() and not de.begins_with("!")
			and en != de
		) and i18n_ok
	var section_en: String = locales[0].t("base.ui.weather.label")
	var section_de: String = locales[1].t("base.ui.weather.label")
	i18n_ok = _check(
		"label_section",
		section_en == "Weather" and section_de == "Wetter"
	) and i18n_ok

	# 11. `[gameplay] weather_visuals`: sanitize, persist, reload.
	var persist_ok := (
		bool(MenuSettings.defaults()["weather_visuals"])
		and MenuSettings.sanitize_weather_visuals(null)
		and MenuSettings.sanitize_weather_visuals("off")
		and MenuSettings.sanitize_weather_visuals(true)
		and not MenuSettings.sanitize_weather_visuals(false)
	)
	checks += 1
	var saved := MenuSettings.save_to(
		SETTINGS_PATH, 50, false, null, null, null, null, null, null, null,
		null, null, null, null, null, null, null, null, false
	)
	checks += 1
	if saved != OK:
		persist_ok = false
		failures.append("persist_write")
	else:
		var loaded := MenuSettings.load_from(SETTINGS_PATH)
		checks += 1
		if bool(loaded["weather_visuals"]):
			persist_ok = false
			failures.append("persist_off")
		if MenuSettings.load_weather_visuals(SETTINGS_PATH):
			persist_ok = false
			failures.append("persist_load")
		if MenuSettings.apply_weather_visuals(true) != true:
			persist_ok = false
			failures.append("persist_apply")
		if MenuSettings.load_weather_visuals(SETTINGS_PATH) != false:
			persist_ok = false
			failures.append("persist_reload")
		MenuSettings.apply_weather_visuals(true)
	# A hand-edited unknown value falls back to On.
	var config := ConfigFile.new()
	config.set_value("settings", "version", MenuSettings.VERSION)
	config.set_value("gameplay", "weather_visuals", "sometimes")
	checks += 1
	if config.save(SETTINGS_PATH) != OK:
		persist_ok = false
		failures.append("persist_invalid_write")
	else:
		var invalid := MenuSettings.load_from(SETTINGS_PATH)
		checks += 1
		if not bool(invalid["weather_visuals"]):
			persist_ok = false
			failures.append("persist_invalid")
	toggle_ok = persist_ok and toggle_ok

	var status := "ok"
	if not (clear_ok and rain_ok and snow_ok and clamp_ok and toggle_ok
			and frozen_ok and deterministic_ok and readonly_ok and i18n_ok):
		status = "fail"
	print(
		(
			"WEATHER status=%s checks=%d clear=%d rain=%d snow=%d clamp=%d "
			+ "toggle=%d deterministic=%d readonly=%d i18n=%d"
		) % [
			status,
			checks,
			1 if clear_ok else 0,
			1 if rain_ok else 0,
			1 if snow_ok else 0,
			1 if clamp_ok else 0,
			1 if toggle_ok else 0,
			1 if deterministic_ok else 0,
			1 if readonly_ok else 0,
			1 if i18n_ok else 0,
		]
	)
	if not failures.is_empty():
		printerr("WEATHER failures: %s" % ", ".join(failures))
	print("WEATHER_SMOKE status=%s" % status)

	if core != null:
		core = null
	weather.queue_free()
	camera.queue_free()
	_remove(SETTINGS_PATH)
	get_tree().quit(0 if status == "ok" else 1)


func _check(name: String, ok: bool) -> bool:
	checks += 1
	if not ok:
		failures.append(name)
	return ok


func _remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
