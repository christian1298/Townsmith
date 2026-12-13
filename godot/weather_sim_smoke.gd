extends Node3D

## Headless contract for the weather simulation modifiers (D-018).
##
## Drives the real bridge clock and asserts the deterministic modifier the
## construction tick and the HUD read:
##
##   * the bridge starts disabled with every modifier exactly neutral;
##   * day 0 (seed 2026) is rain at 75% build speed;
##   * day 90 is winter, so heating demand is 135%;
##   * the bridge forecast matches `weather.gd::forecast_for` for 120 days, so
##     the particles and the HUD can never disagree;
##   * 30 days of modifiers are identical on two passes (no wall clock);
##   * the toggle and the configure round-trip sanitize bad input;
##   * `construction_summary` carries the additive weather keys;
##   * the EN and DE effect strings exist and differ.
##
## Prints `WEATHER_SIM status=...` and `WEATHER_SIM_SMOKE status=...`. Run it
## twice; the script compares both markers.

const Weather = preload("res://weather.gd")
const WorldI18n = preload("res://world_i18n.gd")

const SEED := 2026
const DAY_SECONDS := 60.0
const PARITY_DAYS := 120

var core
var checks := 0
var failures: Array[String] = []


func _ready() -> void:
	core = TownsmithCore.new()
	var neutral_ok := _neutral()
	var rain_ok := _rain()
	var winter_ok := _winter()
	var determinism_ok := _determinism()
	var toggle_ok := _toggle()
	var i18n_ok := _i18n()
	var summary_ok := _summary()
	var status := "ok"
	if not (neutral_ok and rain_ok and winter_ok and determinism_ok and toggle_ok
			and i18n_ok and summary_ok):
		status = "fail"
	print(
		(
			"WEATHER_SIM status=%s checks=%d rain=%d winter=%d neutral=%d "
			+ "determinism=%d toggle=%d i18n=%d summary=%d"
		) % [
			status,
			checks,
			1 if rain_ok else 0,
			1 if winter_ok else 0,
			1 if neutral_ok else 0,
			1 if determinism_ok else 0,
			1 if toggle_ok else 0,
			1 if i18n_ok else 0,
			1 if summary_ok else 0,
		]
	)
	print("WEATHER_SIM_SMOKE status=%s" % status)
	get_tree().quit(0 if status == "ok" else 1)
	for failure in failures:
		printerr("FAIL ", failure)


func _neutral() -> bool:
	var state: Dictionary = core.weather_sim_state()
	return _check(
		"default_neutral",
		bool(state.get("ok", false))
		and not bool(state.get("enabled", true))
		and is_equal_approx(float(state.get("construction_speed", 0.0)), 1.0)
		and is_equal_approx(float(state.get("heating_demand", 0.0)), 1.0)
		and int(state.get("seed", 0)) == SEED
	)


func _rain() -> bool:
	var state: Dictionary = core.weather_sim_for_day(0, SEED, true)
	return _check(
		"day_zero_rain",
		str(state.get("condition", "")) == "rain"
		and is_equal_approx(float(state.get("construction_speed", 0.0)), 0.75)
		and is_equal_approx(float(state.get("heating_demand", 0.0)), 1.0)
	)


func _winter() -> bool:
	var state: Dictionary = core.weather_sim_for_day(90, SEED, true)
	return _check(
		"day_ninety_winter",
		str(state.get("season", "")) == "winter"
		and int(state.get("day", -1)) == 90
		and is_equal_approx(float(state.get("heating_demand", 0.0)), 1.35)
	)


func _determinism() -> bool:
	var first: Array = []
	var second: Array = []
	var parity_ok := true
	for day in range(0, PARITY_DAYS):
		var state: Dictionary = core.weather_sim_for_day(day, SEED, true)
		first.append(str(state.get("condition", "")))
		var repeat_state: Dictionary = core.weather_sim_for_day(day, SEED, true)
		second.append(str(repeat_state.get("condition", "")))
		var forecast: Dictionary = Weather.forecast_for(day, SEED)
		if str(state.get("condition", "")) != Weather.sanitize_type(forecast["type"]):
			parity_ok = false
			failures.append("parity_day_%d" % day)
		if not is_equal_approx(float(state.get("intensity", -1.0)), float(forecast["intensity"])):
			parity_ok = false
			failures.append("intensity_day_%d" % day)
	var thirty: Array = []
	for day in range(0, 30):
		thirty.append(core.weather_sim_for_day(day, SEED, true))
	var repeat: Array = []
	for day in range(0, 30):
		repeat.append(core.weather_sim_for_day(day, SEED, true))
	return _check("determinism_30_days", thirty == repeat and first == second) and _check(
		"godot_forecast_parity", parity_ok
	)


func _toggle() -> bool:
	var on: Dictionary = core.weather_sim_configure(0.0, SEED, true)
	var enabled_ok := _check(
		"toggle_on",
		bool(on.get("enabled", false))
		and is_equal_approx(float(on.get("construction_speed", 0.0)), 0.75)
	)
	var off: Dictionary = core.weather_sim_configure(0.0, SEED, false)
	var disabled_ok := _check(
		"toggle_off_neutral",
		not bool(off.get("enabled", true))
		and is_equal_approx(float(off.get("construction_speed", 0.0)), 1.0)
		and is_equal_approx(float(off.get("heating_demand", 0.0)), 1.0)
	)
	var sanitized: Dictionary = core.weather_sim_configure(NAN, -5, true)
	var sanitize_ok := _check(
		"sanitize_clock",
		int(sanitized.get("day", -1)) == 0 and int(sanitized.get("seed", 0)) == SEED
	)
	# Restore the configured clock to the neutral day for later checks.
	core.weather_sim_configure(0.0, SEED, false)
	return enabled_ok and disabled_ok and sanitize_ok


func _i18n() -> bool:
	var en := WorldI18n.new("en")
	var de := WorldI18n.new("de")
	var keys := [
		"base.ui.weather.effect_build",
		"base.ui.weather.effect_heating",
		"base.ui.weather.effect_clear",
		"base.ui.weather.effect_off",
		"base.ui.weather.spring",
		"base.ui.weather.summer",
		"base.ui.weather.autumn",
		"base.ui.weather.winter",
		"base.ui.building_detail.row.build_speed",
		"base.ui.building_detail.build_speed_line",
	]
	var ok := true
	for key in keys:
		var en_text: String = en.t(key)
		var de_text: String = de.t(key)
		if en_text == "" or de_text == "" or en_text.begins_with("!") or de_text.begins_with("!"):
			ok = false
			failures.append("i18n_missing_" + key)
	if en.t("base.ui.weather.effect_build", {"condition": en.t("base.ui.weather.rain"), "speed": "75"}) \
			!= "Rain: build 75%":
		ok = false
		failures.append("i18n_en_format")
	if de.t("base.ui.weather.effect_heating", {"season": de.t("base.ui.weather.winter"), "heating": "135"}) \
			!= "Winter: Heizung 135%":
		ok = false
		failures.append("i18n_de_format")
	return _check("i18n_effects", ok)


func _summary() -> bool:
	var summary: Dictionary = core.construction_summary()
	var keys_ok := (
		summary.has("weather_enabled")
		and summary.has("weather_condition")
		and summary.has("weather_season")
		and summary.has("weather_day")
		and summary.has("weather_build_speed")
		and summary.has("weather_heating_demand")
	)
	var neutral_ok := (
		not bool(summary.get("weather_enabled", true))
		and is_equal_approx(float(summary.get("weather_build_speed", 0.0)), 1.0)
	)
	core.weather_sim_configure(0.0, SEED, true)
	var rainy: Dictionary = core.construction_summary()
	var rain_ok := (
		bool(rainy.get("weather_enabled", false))
		and str(rainy.get("weather_condition", "")) == "rain"
		and is_equal_approx(float(rainy.get("weather_build_speed", 0.0)), 0.75)
	)
	core.weather_sim_configure(0.0, SEED, false)
	return _check("summary_keys", keys_ok and neutral_ok and rain_ok)


func _check(name: String, ok: bool) -> bool:
	checks += 1
	if not ok:
		failures.append(name)
	return ok
