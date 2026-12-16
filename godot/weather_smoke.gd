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
##   * `[gameplay] weather_visuals` sanitizes, persists, and reloads;
##   * the deterministic wind vector is pure, bounded, non-vertical, changes
##     with day/season/seed, stays neutral when clear, and slants rain and
##     snow in the real emitters without touching the world checksum.
##
## Prints one stable `WEATHER status=...` line, `WEATHER_WIND status=...`,
## `WEATHER_FORECAST status=...`, and `WEATHER_SMOKE status=ok`.
## Run it with:
##   godot --headless --path godot res://weather_smoke.tscn

const Weather = preload("res://weather.gd")
const WeatherForecast = preload("res://weather_forecast.gd")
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

	# 12. Compact HUD forecast line: the next days match the schedule, the
	#     visuals-off path hides and clears it, EN/DE and a11y read cleanly,
	#     the per-frame cache is stable, and two builds agree.
	var forecast_checks := 0
	var forecast_start := checks
	var forecast_ok := true
	var forecast_day := 40
	var rows := WeatherForecast.entries(forecast_day, SEED)
	forecast_ok = _check(
		"forecast_count", rows.size() == WeatherForecast.DAYS
	) and forecast_ok
	var schedule_ok := rows.size() == WeatherForecast.DAYS
	for index in rows.size():
		var expected_row := Weather.forecast_for(forecast_day + index + 1, SEED)
		schedule_ok = schedule_ok \
			and int(rows[index]["day"]) == forecast_day + index + 1 \
			and str(rows[index]["type"]) == str(expected_row["type"]) \
			and is_equal_approx(
				float(rows[index]["intensity"]), float(expected_row["intensity"])
			) \
			and int(rows[index]["season"]) == int(expected_row["season"])
	forecast_ok = _check(
		"forecast_matches_schedule", schedule_ok
	) and forecast_ok
	# The list is a copy: mutating it never reaches the pure model.
	rows[0]["type"] = "mutated"
	forecast_ok = _check(
		"forecast_is_a_copy",
		str(WeatherForecast.entries(forecast_day, SEED)[0]["type"]) \
			== str(Weather.forecast_for(forecast_day + 1, SEED)["type"])
	) and forecast_ok

	var en_table = locales[0]
	var de_table = locales[1]
	var line_en := WeatherForecast.line_for(forecast_day, SEED, en_table)
	var line_de := WeatherForecast.line_for(forecast_day, SEED, de_table)
	var a11y_en := WeatherForecast.a11y_for(forecast_day, SEED, en_table)
	var a11y_de := WeatherForecast.a11y_for(forecast_day, SEED, de_table)
	var names_ok := true
	var marks_ok := true
	for row in WeatherForecast.entries(forecast_day, SEED):
		var type := str(row["type"])
		var name_en: String = en_table.t(Weather.label_key(type))
		var name_de: String = de_table.t(Weather.label_key(type))
		var mark := str(WeatherForecast.MARKS.get(type, "*"))
		names_ok = names_ok and line_en.contains(name_en) and line_de.contains(name_de) \
			and a11y_en.contains(name_en) and a11y_de.contains(name_de)
		marks_ok = marks_ok \
			and line_en.contains("%s %s" % [mark, name_en]) \
			and line_de.contains("%s %s" % [mark, name_de])
	var label_en: String = en_table.t(
		"base.ui.weather.forecast.label", {"days": en_table.format_int(3)}
	)
	var label_de: String = de_table.t(
		"base.ui.weather.forecast.label", {"days": de_table.format_int(3)}
	)
	var i18n_forecast_ok := (
		line_en != line_de
		and a11y_en != a11y_de
		and line_en.begins_with(label_en)
		and line_de.begins_with(label_de)
		and not line_en.contains("!base.ui.")
		and not line_de.contains("!")
		and not a11y_de.contains("!")
	)
	forecast_ok = _check(
		"forecast_i18n", i18n_forecast_ok and names_ok and marks_ok
	) and forecast_ok
	var a11y_ok := (
		not a11y_en.is_empty()
		and not a11y_de.is_empty()
		and not a11y_en.contains("°")
		and not a11y_en.contains("~")
		and not a11y_en.contains("*")
		and a11y_en.contains(en_table.format_int(3))
	)
	forecast_ok = _check("forecast_a11y_names_states", a11y_ok and names_ok) and forecast_ok

	# The label itself: visible with the visuals on, hidden and cleared with
	# them off, rebuilt when the locale changes, and byte-identical twice.
	var forecast_label := WeatherForecast.new()
	add_child(forecast_label)
	forecast_label.configure(en_table)
	forecast_label.refresh(forecast_day, SEED, true)
	var shown := forecast_label.snapshot()
	var first_text := str(shown["text"])
	var first_a11y := str(shown["a11y"])
	forecast_ok = _check(
		"forecast_shows",
		bool(shown["visible"])
		and first_text == line_en
		and first_a11y == a11y_en
	) and forecast_ok
	var repeat_label := WeatherForecast.new()
	add_child(repeat_label)
	repeat_label.configure(en_table)
	repeat_label.refresh(forecast_day, SEED, true)
	var repeat_snapshot := repeat_label.snapshot()
	var stable_ok := (
		str(repeat_snapshot["text"]) == first_text
		and str(repeat_snapshot["a11y"]) == first_a11y
		and bool(repeat_snapshot["visible"]) == bool(shown["visible"])
	)
	forecast_ok = _check(
		"forecast_stable_twice",
		stable_ok
		and WeatherForecast.line_for(forecast_day, SEED, en_table) == line_en
		and WeatherForecast.a11y_for(forecast_day, SEED, en_table) == a11y_en
	) and forecast_ok
	# A per-frame refresh with the same inputs writes nothing.
	var same_refresh := forecast_label.refresh(forecast_day, SEED, true)
	var cached := forecast_label.snapshot()
	forecast_ok = _check(
		"forecast_cache_idle",
		not same_refresh
		and str(cached["text"]) == first_text
		and str(cached["a11y"]) == first_a11y
	) and forecast_ok
	# Weather visuals off hides the line and clears both surfaces.
	forecast_label.refresh(forecast_day, SEED, false)
	var disabled := forecast_label.snapshot()
	var disabled_ok := (
		not bool(disabled["visible"])
		and str(disabled["text"]).is_empty()
		and str(disabled["a11y"]).is_empty()
	)
	forecast_ok = _check("forecast_disabled_hides", disabled_ok) and forecast_ok
	# Re-enabling restores the same line, and a locale switch rebuilds it.
	forecast_label.refresh(forecast_day, SEED, true)
	forecast_ok = _check(
		"forecast_reenable_restores",
		bool(forecast_label.snapshot()["visible"])
		and str(forecast_label.snapshot()["text"]) == first_text
	) and forecast_ok
	forecast_label.configure(de_table)
	forecast_label.refresh(forecast_day, SEED, true)
	var german := forecast_label.snapshot()
	forecast_ok = _check(
		"forecast_locale_rebuilds",
		str(german["text"]) == line_de
		and str(german["a11y"]) == a11y_de
		and str(german["locale"]) == "de"
	) and forecast_ok
	forecast_label.queue_free()
	repeat_label.queue_free()
	forecast_checks = checks - forecast_start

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

	# 13. Deterministic wind-driven weather particles: the horizontal wind
	#     comes only from day/season/seed, stays bounded, changes across days
	#     and seasons, is neutral when clear, and tilts rain/snow directions
	#     plus horizontal gravity in the real process materials. Freeze keeps
	#     the applied wind while holding the field in place, and the core world
	#     checksum stays untouched across the sweep.
	var wind_checks := 0
	var wind_start := checks
	var wind_ok := true
	var deterministic_ok_wind := true
	var bounded_ok := true
	var neutral_ok := true
	var rain_wind_ok := true
	var snow_wind_ok := true
	var day_ok := true
	var season_ok := true
	var seed_ok := true
	var wind_freeze_ok := true
	var wind_readonly_ok := true
	var wind_checksum_before := (
		str(core.world_placement_checksum()) if core != null else ""
	)

	var sample_wind := Weather.wind_vector(7, Weather.SEASON_SPRING, SEED)
	var repeat_wind := Weather.wind_vector(7, Weather.SEASON_SPRING, SEED)
	deterministic_ok_wind = _check(
		"wind_same_inputs",
		sample_wind.is_equal_approx(repeat_wind)
		and is_equal_approx(sample_wind.y, 0.0)
		and Weather.wind_for(7, SEED).is_equal_approx(sample_wind)
	) and deterministic_ok_wind
	day_ok = _check(
		"wind_changes_with_day",
		sample_wind.distance_to(Weather.wind_vector(8, Weather.SEASON_SPRING, SEED)) > 0.001
		and Weather.wind_for(7, SEED).distance_to(Weather.wind_for(8, SEED)) > 0.001
	) and day_ok
	season_ok = _check(
		"wind_changes_with_season",
		sample_wind.distance_to(Weather.wind_vector(7, Weather.SEASON_SUMMER, SEED)) > 0.001
		and sample_wind.distance_to(Weather.wind_vector(7, Weather.SEASON_WINTER, SEED)) > 0.001
	) and season_ok
	seed_ok = _check(
		"wind_changes_with_seed",
		sample_wind.distance_to(Weather.wind_vector(7, Weather.SEASON_SPRING, SEED + 1)) > 0.001
	) and seed_ok
	for day in 365:
		for season in Weather.SEASONS:
			for wind_seed in [SEED, SEED + 1, 0, -1]:
				var candidate := Weather.wind_vector(day, season, wind_seed)
				var strength := candidate.length()
				bounded_ok = bounded_ok \
					and is_finite(candidate.x) and is_finite(candidate.z) \
					and is_equal_approx(candidate.y, 0.0) \
					and strength <= Weather.WIND_MAX_SPEED + 0.0001
	bounded_ok = _check("wind_bounded", bounded_ok) and bounded_ok

	# Clear weather is neutral: zero wind and straight-down default materials.
	weather.set_weather("clear", 0.8)
	weather.update(7.0 * DAY_SECONDS, camera, NEAR_DISTANCE, true)
	state = weather.weather_state()
	var rain_process := weather.rain_particles.process_material as ParticleProcessMaterial
	var snow_process := weather.snow_particles.process_material as ParticleProcessMaterial
	neutral_ok = _check(
		"wind_clear_neutral",
		(weather.current_wind() as Vector3).is_equal_approx(Vector3.ZERO)
		and (state["wind"] as Vector3).is_equal_approx(Vector3.ZERO)
		and is_equal_approx(float(state["wind_strength"]), 0.0)
		and (state["wind_direction"] as Vector3).is_equal_approx(Vector3.ZERO)
		and rain_process != null and snow_process != null
		and rain_process.direction.is_equal_approx(Vector3(0.0, -1.0, 0.0))
		and snow_process.direction.is_equal_approx(Vector3(0.0, -1.0, 0.0))
		and is_equal_approx(rain_process.gravity.x, 0.0)
		and is_equal_approx(rain_process.gravity.z, 0.0)
		and is_equal_approx(snow_process.gravity.x, 0.0)
		and is_equal_approx(snow_process.gravity.z, 0.0)
	) and neutral_ok

	# Rain: streaks tilt with the wind, align to velocity, and add gravity drag.
	var wind_day := 7
	weather.set_weather("rain", 0.7)
	weather.update(float(wind_day) * DAY_SECONDS, camera, NEAR_DISTANCE, true)
	state = weather.weather_state()
	var expected_wind := Weather.wind_for(wind_day, SEED)
	rain_process = weather.rain_particles.process_material as ParticleProcessMaterial
	var rain_dir := rain_process.direction
	var rain_dir_h := Vector2(rain_dir.x, rain_dir.z)
	rain_wind_ok = _check(
		"wind_rain_applied",
		str(state["type"]) == "rain"
		and bool(state["rain_visible"])
		and (state["wind"] as Vector3).is_equal_approx(expected_wind)
		and is_equal_approx(float(state["wind_strength"]), expected_wind.length())
		and (state["wind_direction"] as Vector3).is_equal_approx(expected_wind.normalized())
		and rain_dir.y < -0.5
		and is_equal_approx(rain_dir.length(), 1.0)
		and rain_dir_h.length() > 0.05
		and rain_process.direction.distance_to(Vector3(0.0, -1.0, 0.0)) > 0.05
		and is_equal_approx(rain_process.gravity.x, expected_wind.x * Weather.RAIN_GRAVITY_DRAG)
		and is_equal_approx(rain_process.gravity.z, expected_wind.z * Weather.RAIN_GRAVITY_DRAG)
		and is_equal_approx(rain_process.gravity.y, Weather.RAIN_GRAVITY)
		and rain_process.particle_flag_align_y
	) and rain_wind_ok
	var rain_material := weather.rain_particles.draw_pass_1.material as StandardMaterial3D
	rain_wind_ok = _check(
		"wind_rain_streak_aligned",
		rain_material != null
		and rain_material.billboard_mode == BaseMaterial3D.BILLBOARD_PARTICLES
	) and rain_wind_ok

	# Snow: flakes drift more horizontally than rain for the same wind.
	weather.set_weather("snow", 0.6)
	weather.update(float(wind_day) * DAY_SECONDS, camera, NEAR_DISTANCE, true)
	state = weather.weather_state()
	snow_process = weather.snow_particles.process_material as ParticleProcessMaterial
	var snow_dir := snow_process.direction
	var snow_dir_h := Vector2(snow_dir.x, snow_dir.z)
	snow_wind_ok = _check(
		"wind_snow_applied",
		str(state["type"]) == "snow"
		and bool(state["snow_visible"])
		and (state["wind"] as Vector3).is_equal_approx(expected_wind)
		and snow_dir.y < -0.1
		and is_equal_approx(snow_dir.length(), 1.0)
		and snow_dir_h.length() > rain_dir_h.length() * 1.5
		and is_equal_approx(snow_process.gravity.x, expected_wind.x * Weather.SNOW_GRAVITY_DRAG)
		and is_equal_approx(snow_process.gravity.z, expected_wind.z * Weather.SNOW_GRAVITY_DRAG)
		and is_equal_approx(snow_process.gravity.y, Weather.SNOW_GRAVITY)
	) and snow_wind_ok

	# The applied wind follows the simulated day across all four seasons while
	# manual snow stays pinned, and each sample matches the pure function.
	var previous_wind := weather.current_wind()
	var day_changes := 0
	var season_changes := 0
	var sweep_ok := true
	for sample_day in [3, 34, 65, 96]:
		weather.update(float(sample_day) * DAY_SECONDS, camera, NEAR_DISTANCE, true)
		var expected_sample := Weather.wind_for(sample_day, SEED)
		sweep_ok = sweep_ok \
			and str(weather.current_type()) == "snow" \
			and weather.current_wind().is_equal_approx(expected_sample)
		if not weather.current_wind().is_equal_approx(previous_wind):
			if sample_day == 34 or sample_day == 65 or sample_day == 96:
				season_changes += 1
			else:
				day_changes += 1
		previous_wind = weather.current_wind()
	wind_ok = _check("wind_applied_follows_clock", sweep_ok) and wind_ok
	season_ok = _check("wind_applied_season_change", season_changes >= 3 and day_changes >= 1) and season_ok

	# Freeze keeps the applied wind direction/strength but stops motion.
	weather.update(float(wind_day) * DAY_SECONDS, camera, NEAR_DISTANCE, true, true)
	state = weather.weather_state()
	wind_freeze_ok = _check(
		"wind_freeze_holds",
		bool(state["frozen"])
		and not bool(state["emitting"])
		and weather.snow_particles.speed_scale == 0.0
		and (state["wind"] as Vector3).is_equal_approx(expected_wind)
		and snow_process.direction.is_equal_approx(
			Vector3(expected_wind.x, -Weather.SNOW_WIND_TERMINAL_MPS, expected_wind.z).normalized()
		)
	) and wind_freeze_ok
	weather.update(float(wind_day) * DAY_SECONDS, camera, NEAR_DISTANCE, true, false)
	wind_freeze_ok = _check(
		"wind_after_freeze",
		not bool(weather.weather_state()["frozen"])
		and bool(weather.weather_state()["emitting"])
		and weather.snow_particles.speed_scale == 1.0
	) and wind_freeze_ok

	if core != null:
		wind_readonly_ok = _check(
			"wind_world_checksum_unchanged",
			str(core.world_placement_checksum()) == wind_checksum_before
		)
	else:
		wind_readonly_ok = _check("wind_core_available", false)
	wind_ok = deterministic_ok_wind and bounded_ok and neutral_ok and rain_wind_ok \
		and snow_wind_ok and day_ok and season_ok and seed_ok and wind_freeze_ok \
		and wind_ok
	wind_checks = checks - wind_start

	var status := "ok"
	if not (clear_ok and rain_ok and snow_ok and clamp_ok and toggle_ok
			and frozen_ok and deterministic_ok and readonly_ok and i18n_ok
			and forecast_ok and wind_ok and wind_readonly_ok):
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
	print(
		(
			"WEATHER_FORECAST status=%s checks=%d next=%d disabled=%d "
			+ "i18n=%d a11y=%d stable=%d"
		) % [
			"ok" if forecast_ok else "fail",
			forecast_checks,
			WeatherForecast.DAYS,
			1 if disabled_ok else 0,
			1 if i18n_forecast_ok and names_ok and marks_ok else 0,
			1 if a11y_ok and names_ok else 0,
			1 if stable_ok else 0,
		]
	)
	print(
		(
			"WEATHER_WIND status=%s checks=%d deterministic=%d bounded=%d "
			+ "neutral=%d rain=%d snow=%d day=%d season=%d seed=%d "
			+ "freeze=%d readonly=%d max_speed=%.1f"
		) % [
			"ok" if wind_ok and wind_readonly_ok else "fail",
			wind_checks,
			1 if deterministic_ok_wind else 0,
			1 if bounded_ok else 0,
			1 if neutral_ok else 0,
			1 if rain_wind_ok else 0,
			1 if snow_wind_ok else 0,
			1 if day_ok else 0,
			1 if season_ok else 0,
			1 if seed_ok else 0,
			1 if wind_freeze_ok else 0,
			1 if wind_readonly_ok else 0,
			Weather.WIND_MAX_SPEED,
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
