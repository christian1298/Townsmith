extends Node

## Headless contract for the deterministic wind row appended to the F1
## Season & weather section (docs/101, docs/102).
##
## Drives the real bridge weather payloads and the read-only panel:
##   direction - compass mapping for all eight points, calm/strong bounds
##   speed     - payload wind_x/wind_z/wind_speed match Weather.wind_for
##   calm      - explicit calm payload and near-zero descriptor render calm
##   off       - effects-off / visuals-off / both-off copy is honest; the
##               closed/missing/invalid payloads render `—` with a reason
##   focus     - eight rows keep the seven existing rows first, wind appended,
##               focus ring/neighbors, pad navigation, forecast expand and live
##   pad       - world pad chain, photo mode, reduced motion, locale rebuild
##   i18n      - EN/DE labels and number formatting, bounded pseudo a11y
##   readonly  - world refresh and interaction leave checksums/saves unchanged
##
## Prints exactly:
##   WEATHER_WIND_ROW status=ok checks=<n> direction=1 speed=1 calm=1 off=1 focus=1 pad=1 i18n=1 readonly=1
##   WEATHER_WIND_ROW_SMOKE status=ok

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const SeasonPanel = preload("res://season_panel.gd")
const MenuSettings = preload("res://menu_settings.gd")
const Weather = preload("res://weather.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const ROW_KEYS := [
	"season", "weather", "build", "heating",
	"forecast_1", "forecast_2", "forecast_3", "wind",
]
const I18N_KEYS := [
	"base.ui.season.title",
	"base.ui.season.a11y.title",
	"base.ui.season.a11y.description",
	"base.ui.season.a11y.live",
	"base.ui.season.a11y.collapsed",
	"base.ui.season.label.season",
	"base.ui.season.label.weather",
	"base.ui.season.label.build",
	"base.ui.season.label.heating",
	"base.ui.season.label.forecast",
	"base.ui.season.label.wind",
	"base.ui.season.season_row",
	"base.ui.season.season_next_one",
	"base.ui.season.season_next_many",
	"base.ui.season.weather_row",
	"base.ui.season.weather_on",
	"base.ui.season.weather_off",
	"base.ui.season.build_row",
	"base.ui.season.build_active",
	"base.ui.season.build_neutral",
	"base.ui.season.heating_row",
	"base.ui.season.heating_active",
	"base.ui.season.heating_neutral",
	"base.ui.season.effect_off",
	"base.ui.season.forecast_row",
	"base.ui.season.forecast_detail",
	"base.ui.season.forecast_detail_off",
	"base.ui.season.forecast_empty",
	"base.ui.season.wind_row",
	"base.ui.season.wind_normal",
	"base.ui.season.wind_calm_detail",
	"base.ui.season.wind_visuals_off",
	"base.ui.season.wind_effects_off",
	"base.ui.season.wind_both_off",
	"base.ui.season.unavailable",
	"base.ui.season.reason.closed",
	"base.ui.season.reason.invalid",
	"base.ui.season.reason.unknown",
	"base.ui.weather.clear",
	"base.ui.weather.rain",
	"base.ui.weather.snow",
	"base.ui.weather.spring",
	"base.ui.weather.summer",
	"base.ui.weather.autumn",
	"base.ui.weather.winter",
	"base.ui.weather.compass.calm",
	"base.ui.weather.compass.n",
	"base.ui.weather.compass.ne",
	"base.ui.weather.compass.e",
	"base.ui.weather.compass.se",
	"base.ui.weather.compass.s",
	"base.ui.weather.compass.sw",
	"base.ui.weather.compass.w",
	"base.ui.weather.compass.nw",
]
const COMPASS_VECTORS := {
	"n": Vector3(0.0, 0.0, -1.0),
	"ne": Vector3(1.0, 0.0, -1.0),
	"e": Vector3(1.0, 0.0, 0.0),
	"se": Vector3(1.0, 0.0, 1.0),
	"s": Vector3(0.0, 0.0, 1.0),
	"sw": Vector3(-1.0, 0.0, 1.0),
	"w": Vector3(-1.0, 0.0, 0.0),
	"nw": Vector3(-1.0, 0.0, -1.0),
}
const COMPASS_LABELS_EN := {
	"n": "N", "ne": "NE", "e": "E", "se": "SE",
	"s": "S", "sw": "SW", "w": "W", "nw": "NW",
}
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _world


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	var direction_ok := true
	var speed_ok := true
	var calm_ok := true
	var off_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var core = TownsmithCore.new()
	var en = WorldI18n.new("en")
	var de = WorldI18n.new("de")
	var panel = SeasonPanel.new()
	panel.name = "WeatherWindRowSmoke"
	add_child(panel)
	panel.configure(en)
	await get_tree().process_frame

	# 1. Compass mapping: all eight points, calm floor, and strong bounds.
	for code in ["n", "ne", "e", "se", "s", "sw", "w", "nw"]:
		var unit: Vector3 = (COMPASS_VECTORS[code] as Vector3).normalized()
		var desc: Dictionary = Weather.wind_descriptor(unit * 2.5)
		direction_ok = _check(
			"direction.%s" % code,
			not bool(desc["calm"])
				and str(desc["direction"]) == code
				and is_equal_approx(float(desc["speed"]), 2.5)
				and en.t("base.ui.weather.compass.%s" % code) == COMPASS_LABELS_EN[code]
		) and direction_ok
	var calm_desc: Dictionary = Weather.wind_descriptor(Vector3.ZERO)
	calm_ok = _check(
		"calm.zero_descriptor",
		bool(calm_desc["calm"])
			and str(calm_desc["direction"]) == "calm"
			and int(calm_desc["index"]) == -1
			and is_equal_approx(float(calm_desc["speed"]), 0.0)
			and en.t("base.ui.weather.compass.calm") == "Calm"
			and de.t("base.ui.weather.compass.calm") == "Windstille"
	) and calm_ok
	calm_ok = _check(
		"calm.near_zero_descriptor",
		bool(Weather.wind_descriptor(Vector3(0.02, 0.0, 0.01))["calm"])
	) and calm_ok
	var strong_desc: Dictionary = Weather.wind_descriptor(Vector3(3.0, 0.0, 4.0))
	speed_ok = _check(
		"speed.strong_descriptor",
		str(strong_desc["direction"]) == "se"
			and is_equal_approx(float(strong_desc["speed"]), Weather.WIND_MAX_SPEED)
			and is_equal_approx(Weather.wind_speed(Vector3(3.0, 2.0, 4.0)), 5.0)
	) and speed_ok

	# 2. Bridge payload parity with Weather.wind_for across a year, plus a
	#    different seed; every value is bounded and the wind is independent of
	#    the simulation-effects toggle.
	var seen_directions := {}
	var parity_ok := true
	var bounded_ok := true
	for day in range(0, 120):
		var probe: Dictionary = core.weather_sim_for_day(day, SEED, true)
		var repeat: Dictionary = core.weather_sim_for_day(day, SEED, true)
		var expected: Vector3 = Weather.wind_for(day, SEED)
		if (
			not probe.has("wind_x")
			or not probe.has("wind_z")
			or not probe.has("wind_speed")
			or not repeat.has("wind_x")
		):
			parity_ok = false
			continue
		var px := float(probe.get("wind_x", 0.0))
		var pz := float(probe.get("wind_z", 0.0))
		var ps := float(probe.get("wind_speed", 0.0))
		var actual := Vector3(px, 0.0, pz)
		parity_ok = parity_ok \
			and actual.distance_to(expected) < 0.000001 \
			and is_equal_approx(ps, expected.length()) \
			and is_equal_approx(px, float(repeat.get("wind_x", 0.0))) \
			and is_equal_approx(pz, float(repeat.get("wind_z", 0.0)))
		bounded_ok = bounded_ok \
			and ps > 0.0 \
			and ps <= Weather.WIND_MAX_SPEED + 0.0001
		seen_directions[str(Weather.wind_descriptor(actual)["direction"])] = true
	var seed_shift: Dictionary = core.weather_sim_for_day(7, SEED + 1, true)
	speed_ok = _check(
		"speed.payload_parity_120_days",
		parity_ok and bounded_ok and seen_directions.size() == 8
	) and speed_ok
	speed_ok = _check(
		"speed.payload_seed_sensitive",
		absf(float(seed_shift.get("wind_x", 0.0)) - float(core.weather_sim_for_day(7, SEED, true).get("wind_x", 0.0))) > 0.001
			or absf(float(seed_shift.get("wind_z", 0.0)) - float(core.weather_sim_for_day(7, SEED, true).get("wind_z", 0.0))) > 0.001
	) and speed_ok
	var enabled_probe: Dictionary = core.weather_sim_for_day(0, SEED, true)
	var disabled_probe: Dictionary = core.weather_sim_for_day(0, SEED, false)
	off_ok = _check(
		"off.payload_wind_independent_of_effects",
		is_equal_approx(float(enabled_probe.get("wind_x", 0.0)), float(disabled_probe.get("wind_x", 0.0)))
			and is_equal_approx(float(enabled_probe.get("wind_z", 0.0)), float(disabled_probe.get("wind_z", 0.0)))
			and is_equal_approx(float(enabled_probe.get("wind_speed", 0.0)), float(disabled_probe.get("wind_speed", 0.0)))
	) and off_ok

	# Pick a day/seed with a localized compass difference (E/NE/SE -> O/NO/SO)
	# and a visible decimal so EN uses "." and DE uses ",".
	var format_day := -1
	var format_seed := SEED
	for candidate_seed in [SEED, 7, 8, 11]:
		for candidate_day in range(0, 400):
			var vector := Weather.wind_for(candidate_day, candidate_seed)
			var desc := Weather.wind_descriptor(vector)
			var code := str(desc["direction"])
			if code in ["e", "ne", "se"]:
				var tenths := roundi(float(desc["speed"]) * 10.0)
				if tenths % 10 != 0:
					format_day = candidate_day
					format_seed = candidate_seed
					break
		if format_day >= 0:
			break
	i18n_ok = _check("i18n.format_fixture", format_day >= 0) and i18n_ok

	# 3. Panel rendering from the real bridge payload at day 0, then fallback
	#    when a payload predates the additive wind fields.
	var day0: Dictionary = core.weather_sim_for_day(0, SEED, true)
	var forecast0 := _forecast_rows(core, 0, SEED, true)
	var state0: Dictionary = panel.refresh(day0, forecast0, true)
	var wind0: Vector3 = Weather.wind_for(0, SEED)
	var desc0: Dictionary = Weather.wind_descriptor(wind0)
	var dir0_en: String = str(en.t("base.ui.weather.compass.%s" % str(desc0["direction"])))
	var speed0_en: String = str(en.format_float(float(desc0["speed"]), 1))
	speed_ok = _check(
		"speed.panel_day0_row",
		panel.row_text("wind") == "Wind · %s · %s m/s" % [dir0_en, speed0_en]
			and is_equal_approx(float(state0.get("wind_speed", -1.0)), float(desc0["speed"]))
			and str(state0.get("wind_direction", "")) == str(desc0["direction"])
			and not bool(state0.get("wind_calm", true))
	) and speed_ok
	speed_ok = _check(
		"speed.panel_day0_detail",
		panel.row_detail_visible("wind")
			and panel.row_detail_text("wind") == "Deterministic from the simulated day and seed."
			and panel.row_a11y_name("wind") == panel.row_text("wind")
			and not panel.row_a11y_name("wind").is_empty()
	) and speed_ok
	var no_wind_fields: Dictionary = day0.duplicate(true)
	no_wind_fields.erase("wind_x")
	no_wind_fields.erase("wind_z")
	no_wind_fields.erase("wind_speed")
	var fallback_state: Dictionary = panel.refresh(no_wind_fields, forecast0, true)
	speed_ok = _check(
		"speed.panel_fallback_without_payload_wind",
		panel.row_text("wind") == "Wind · %s · %s m/s" % [dir0_en, speed0_en]
			and is_equal_approx(float(fallback_state.get("wind_speed", -1.0)), float(desc0["speed"]))
	) and speed_ok
	panel.refresh(core.weather_sim_for_day(90, SEED, true), _forecast_rows(core, 90, SEED, true), true)
	var winter_text := panel.row_text("wind")
	var winter_expected: Vector3 = Weather.wind_for(90, SEED)
	direction_ok = _check(
		"direction.winter_changes_value",
		winter_text != "Wind · %s · %s m/s" % [dir0_en, speed0_en]
			and winter_text.contains(
				str(en.t("base.ui.weather.compass.%s" % str(Weather.wind_descriptor(winter_expected)["direction"])))
			)
	) and direction_ok

	# 4. Calm and strong payload cases render explicitly.
	var calm_payload: Dictionary = day0.duplicate(true)
	calm_payload["wind_x"] = 0.0
	calm_payload["wind_z"] = 0.0
	calm_payload["wind_speed"] = 0.0
	var calm_state: Dictionary = panel.refresh(calm_payload, forecast0, true)
	calm_ok = _check(
		"calm.panel_row",
		panel.row_text("wind") == "Wind · Calm · 0.0 m/s"
			and bool(calm_state.get("wind_calm", false))
			and str(calm_state.get("wind_direction", "")) == "calm"
			and panel.row_detail_text("wind").contains("Calm")
	) and calm_ok
	var strong_payload: Dictionary = day0.duplicate(true)
	strong_payload["wind_x"] = 3.0
	strong_payload["wind_z"] = 4.0
	strong_payload["wind_speed"] = 9.0
	var strong_state: Dictionary = panel.refresh(strong_payload, forecast0, true)
	speed_ok = _check(
		"speed.panel_strong_clamped",
		panel.row_text("wind") == "Wind · SE · 5.0 m/s"
			and is_equal_approx(float(strong_state.get("wind_speed", -1.0)), Weather.WIND_MAX_SPEED)
	) and speed_ok

	# 5. Honest off states and unavailable/closed payloads.
	var off_payload: Dictionary = core.weather_sim_for_day(0, SEED, false)
	var off_forecast := _forecast_rows(core, 0, SEED, false)
	panel.refresh(off_payload, off_forecast, true)
	off_ok = _check(
		"off.effects_off_keeps_deterministic_wind",
		panel.row_text("wind") == "Wind · %s · %s m/s" % [dir0_en, speed0_en]
			and panel.row_detail_text("wind").contains("Weather affects simulation: Off")
			and panel.row_detail_text("wind").contains("presentation only")
			and panel.row_text("build").contains("100%")
			and panel.row_text("heating").contains("100%")
	) and off_ok
	panel.refresh(day0, forecast0, false)
	off_ok = _check(
		"off.visuals_off_keeps_deterministic_wind",
		panel.row_text("wind") == "Wind · %s · %s m/s" % [dir0_en, speed0_en]
			and panel.row_detail_text("wind").contains("Weather visuals: Off")
			and panel.row_detail_text("wind").contains("deterministic wind still shown")
	) and off_ok
	panel.refresh(off_payload, off_forecast, false)
	off_ok = _check(
		"off.both_off_copy",
		panel.row_detail_text("wind").contains("Weather visuals: Off")
			and panel.row_detail_text("wind").contains("Weather affects simulation: Off")
			and panel.row_detail_text("wind").contains("deterministic")
	) and off_ok
	panel.refresh({"ok": false, "reason": "closed"}, [])
	off_ok = _check(
		"off.closed_dash",
		not bool(panel.state().get("available", true))
			and panel.reason_text().contains("closed")
			and panel.row_text("wind") == "Wind · —"
			and panel.row_detail_text("wind") == "—"
			and panel.row_detail_visible("wind")
	) and off_ok
	for key in ROW_KEYS:
		off_ok = _check(
			"off.closed_all_dash_%s" % key,
			panel.row_text(key).contains("—") and panel.row_detail_text(key).contains("—")
		) and off_ok
	panel.refresh({}, [])
	off_ok = _check(
		"off.missing_unavailable",
		panel.reason_text().contains("unavailable")
			and panel.row_text("wind") == "Wind · —"
			and panel.row_detail_text("wind") == "—"
	) and off_ok

	# 6. i18n EN/DE/pseudo with localized compass and decimal formatting.
	if format_day >= 0:
		var fmt_probe: Dictionary = core.weather_sim_for_day(format_day, format_seed, true)
		var fmt_forecast := _forecast_rows(core, format_day, format_seed, true)
		panel.configure(en)
		panel.refresh(fmt_probe, fmt_forecast, true)
		var fmt_vec: Vector3 = Weather.wind_for(format_day, format_seed)
		var fmt_desc: Dictionary = Weather.wind_descriptor(fmt_vec)
		var fmt_code := str(fmt_desc["direction"])
		var en_row := panel.row_text("wind")
		i18n_ok = _check(
			"i18n.en_row_format",
			en_row == "Wind · %s · %s m/s" % [
				str(en.t("base.ui.weather.compass.%s" % fmt_code)),
				str(en.format_float(float(fmt_desc["speed"]), 1)),
			]
				and en_row.contains(".")
				and not en_row.contains(",0")
				and not en_row.contains("!base.ui.")
		) and i18n_ok
		panel.configure(de)
		panel.refresh(fmt_probe, fmt_forecast, true)
		var de_row := panel.row_text("wind")
		var de_speed: String = str(de.format_float(float(fmt_desc["speed"]), 1))
		i18n_ok = _check(
			"i18n.de_row_format",
			de_row == "Wind · %s · %s m/s" % [
				str(de.t("base.ui.weather.compass.%s" % fmt_code)),
				de_speed,
			]
				and de_row.contains(",")
				and str(de.t("base.ui.weather.compass.%s" % fmt_code))
					!= str(en.t("base.ui.weather.compass.%s" % fmt_code))
				and panel.row_detail_text("wind").contains("Deterministisch")
				and not de_row.contains("!base.ui.")
		) and i18n_ok
	var keys_ok := true
	for key in I18N_KEYS:
		var raw_en: String = str(en.raw(key, "en"))
		var raw_de: String = str(de.raw(key, "de"))
		keys_ok = _check(
			"i18n.key_%s" % key,
			not raw_en.is_empty()
				and not raw_de.is_empty()
				and not raw_en.begins_with("!")
				and not raw_de.begins_with("!")
				and _pseudo_text(raw_en).length() <= A11Y_NAME_LIMIT
		) and keys_ok
	i18n_ok = keys_ok and i18n_ok
	panel.configure(en)
	panel.refresh(day0, forecast0, true)
	var normal_wind_row := panel.row_text("wind")
	var en_table = WorldI18n.new("en")
	var pseudo_table := {}
	for key in I18N_KEYS:
		pseudo_table[key] = _pseudo_text(str(en_table.raw(key, "en")))
	en.set_override_table(pseudo_table)
	panel.configure(en)
	panel.refresh(day0, forecast0, true)
	var pseudo_row := panel.row_text("wind")
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	var pseudo_rows: Dictionary = pseudo_snapshot.get("rows", {})
	var wind_a11y: Dictionary = pseudo_rows.get("wind", {})
	i18n_ok = _check(
		"i18n.pseudo_wind_row",
		not pseudo_row.contains("!base.ui.")
			and pseudo_row.contains("«")
			and pseudo_row != normal_wind_row
	) and i18n_ok
	var pseudo_name := str(wind_a11y.get("name", ""))
	var pseudo_desc := str(wind_a11y.get("description", ""))
	i18n_ok = _check(
		"i18n.pseudo_wind_a11y_bounds",
		not pseudo_name.is_empty()
			and not pseudo_name.contains("!base.ui.")
			and pseudo_name.length() <= A11Y_NAME_LIMIT
			and pseudo_desc.length() <= A11Y_DESCRIPTION_LIMIT
			and pseudo_row.length() <= A11Y_DESCRIPTION_LIMIT
	) and i18n_ok
	panel.toggle("forecast_1")
	i18n_ok = _check(
		"i18n.pseudo_live_bound",
		not panel.live_text().is_empty() and panel.live_text().length() <= A11Y_NAME_LIMIT
	) and i18n_ok
	panel.toggle("forecast_1")
	en.set_override_table({})
	panel.configure(en)
	panel.refresh(day0, forecast0, true)

	# 7. Row order/count, focus ring, pad navigation, expansion, bounded a11y,
	#    and Reduced motion.
	focus_ok = _check("focus.row_count", panel.rows().size() == 8) and focus_ok
	var order_ok := true
	for index in ROW_KEYS.size():
		order_ok = order_ok \
			and str(panel.rows()[index].get_meta("season_key", "")) == str(ROW_KEYS[index])
	focus_ok = _check("focus.row_order", order_ok) and focus_ok
	focus_ok = _check(
		"focus.wind_last",
		str(panel.rows()[7].get_meta("season_key", "")) == "wind"
			and panel.rows()[7].focus_mode == Control.FOCUS_ALL
			and panel.focus_style_present()
			and panel.focus_neighbors_ok()
	) and focus_ok
	focus_ok = _check(
		"focus.first_and_last",
		panel.focus_first() and panel.focused_index() == 0
			and panel.focus_last() and panel.focused_index() == 7
	) and focus_ok
	panel.focus_first()
	focus_ok = _check(
		"focus.accept_on_wind_is_inert",
		panel.handle_pad("ui_accept")
			and panel.focused_index() == 0
			and not panel.is_expanded("wind")
			and panel.row_detail_visible("wind")
	) and focus_ok
	focus_ok = _check(
		"focus.wind_a11y_bounded",
		not panel.row_a11y_name("wind").is_empty()
			and panel.row_a11y_name("wind").length() <= A11Y_NAME_LIMIT
			and panel.row_a11y_description("wind").length() <= A11Y_DESCRIPTION_LIMIT
			and panel.row_a11y_description("wind") == panel.row_detail_text("wind")
	) and focus_ok
	panel.focus_first()
	for _step in range(4):
		panel.handle_pad("ui_down")
	focus_ok = _check(
		"focus.forecast_still_expandable",
		panel.focused_index() == 4
			and panel.handle_pad("ui_accept")
			and panel.is_expanded("forecast_1")
			and panel.row_detail_visible("forecast_1")
			and not panel.live_text().is_empty()
			and panel.live_text().length() <= A11Y_NAME_LIMIT
			and panel.live_region().accessibility_live == 1
	) and focus_ok
	focus_ok = _check(
		"focus.forecast_collapse",
		panel.handle_pad("ui_accept")
			and not panel.is_expanded("forecast_1")
			and panel.live_text().is_empty()
	) and focus_ok
	panel.focus_last()
	focus_ok = _check(
		"focus.wind_down_wraps",
		panel.handle_pad("ui_down") and panel.focused_index() == 0
	) and focus_ok
	focus_ok = _check(
		"focus.up_from_first_to_wind",
		panel.handle_pad("ui_up") and panel.focused_index() == 7
	) and focus_ok
	MenuSettings.apply_reduced_motion(true)
	panel.reveal()
	focus_ok = _check(
		"focus.reduced_motion_reveal_instant", panel.last_reveal_instant()
	) and focus_ok
	MenuSettings.apply_reduced_motion(false)
	panel.queue_free()

	# 8. Real world scene integration, live refresh, pad, photo mode, locale,
	#    Reduced motion, and unchanged saves/checksums.
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	MenuSettings.apply_weather_visuals(true)
	MenuSettings.apply_weather_affects_sim(true)
	var panel_node = _world.season_panel
	pad_ok = _check(
		panel_node != null
			and panel_node.rows().size() == 8
			and str(panel_node.rows()[7].get_meta("season_key", "")) == "wind",
		"pad.world_panel_rows"
	) and pad_ok
	if panel_node == null:
		_report(direction_ok, speed_ok, calm_ok, off_ok, focus_ok, pad_ok, i18n_ok, readonly_ok)
		return

	var spot := _find_spot(_world, 169.0, 125.0)
	var fixture_place: Dictionary = _world.core.world_place_blueprint(
		SEED, _world.blueprint_path, spot.x, spot.y, 0
	)
	pad_ok = _check(
		bool(fixture_place.get("ok", false)), "pad.world_fixture_place"
	) and pad_ok
	_world.core.weather_sim_configure(0.0, SEED, true)
	var save_root := OS.get_user_data_dir().path_join("weather_wind_row_smoke")
	DirAccess.make_dir_recursive_absolute(save_root)
	var save_path := save_root.path_join("save.json")
	if FileAccess.file_exists(save_path):
		DirAccess.remove_absolute(save_path)
	var saved_before: Dictionary = _world.core.world_save(save_path)
	readonly_ok = _check(bool(saved_before.get("ok", false)), "readonly.save_before") and readonly_ok
	var bytes_before: PackedByteArray = FileAccess.get_file_as_bytes(save_path)
	var checks_before := _checksums(_world.core)
	readonly_ok = _check(checks_before != "", "readonly.checksums_nonempty") and readonly_ok
	readonly_ok = _check(
		not FileAccess.get_file_as_string(save_path).contains("\"wind"),
		"readonly.no_save_wind_field"
	) and readonly_ok

	pad_ok = _check(_world._toggle_dashboard(), "pad.world_dashboard_open") and pad_ok
	pad_ok = _check(
		_world.dashboard_panel.visible and panel_node.is_visible_in_tree(),
		"pad.world_dashboard_visible"
	) and pad_ok
	var world_day0_row := str(panel_node.row_text("wind"))
	var world_desc0: Dictionary = Weather.wind_descriptor(Weather.wind_for(0, SEED))
	pad_ok = _check(
		world_day0_row == "Wind · %s · %s m/s" % [
			str(en.t("base.ui.weather.compass.%s" % str(world_desc0["direction"]))),
			str(en.format_float(float(world_desc0["speed"]), 1)),
		]
			and panel_node.row_detail_text("wind") == "Deterministic from the simulated day and seed."
			and panel_node.row_detail_visible("wind"),
		"pad.world_real_bridge_row"
	) and pad_ok

	# Real pad chain reaches Season, then walks through to the wind row and back.
	_world.budget_panel.focus_last()
	var season_reached := false
	for _step in range(256):
		if not _world._dispatch_gamepad("ui_down"):
			break
		if panel_node.has_row_focus() and panel_node.focused_index() == 0:
			season_reached = true
			break
	pad_ok = _check(season_reached, "pad.world_to_season") and pad_ok
	var down_ok := true
	for index in range(1, 8):
		down_ok = _world._dispatch_gamepad("ui_down") \
			and panel_node.focused_index() == index \
			and down_ok
	pad_ok = _check(down_ok, "pad.world_down_to_wind") and pad_ok
	pad_ok = _check(
		panel_node.focused_index() == 7
			and _world._dispatch_gamepad("ui_accept")
			and not panel_node.is_expanded("wind"),
		"pad.world_accept_wind_inert"
	) and pad_ok
	pad_ok = _check(
		_world._dispatch_gamepad("ui_up") and panel_node.focused_index() == 6,
		"pad.world_wind_up_to_forecast"
	) and pad_ok
	panel_node.focus_first()
	for _step in range(4):
		panel_node.handle_pad("ui_down")
	pad_ok = _check(
		_world._dispatch_gamepad("ui_accept")
			and panel_node.is_expanded("forecast_1")
			and panel_node.row_detail_visible("forecast_1"),
		"pad.world_expand_forecast"
	) and pad_ok
	pad_ok = _check(
		_world._dispatch_gamepad("ui_accept")
			and not panel_node.is_expanded("forecast_1"),
		"pad.world_collapse_forecast"
	) and pad_ok

	# Live bridge cadence refresh moves to winter day 90 and updates the wind.
	_world.core.weather_sim_configure(90.0 * 60.0, SEED, true)
	_world._update_dashboard()
	var winter_weather: Vector3 = Weather.wind_for(90, SEED)
	var winter_desc: Dictionary = Weather.wind_descriptor(winter_weather)
	var winter_row_en := "Wind · %s · %s m/s" % [
		str(en.t("base.ui.weather.compass.%s" % str(winter_desc["direction"]))),
		str(en.format_float(float(winter_desc["speed"]), 1)),
	]
	pad_ok = _check(
		panel_node.row_text("season").contains("Winter")
			and panel_node.row_text("wind") != world_day0_row
			and panel_node.row_text("wind") == winter_row_en
			and bool(panel_node.state().get("wind_calm", true)) == false,
		"pad.world_winter_refresh"
	) and pad_ok

	# Live Settings toggles: visuals off and effects off keep the deterministic
	# wind but name the off state honestly.
	MenuSettings.apply_weather_visuals(false)
	_world._update_dashboard()
	pad_ok = _check(
		panel_node.row_text("wind") == winter_row_en
			and panel_node.row_detail_text("wind").contains("Weather visuals: Off")
			and panel_node.row_detail_text("wind").contains("deterministic wind still shown"),
		"pad.world_visuals_off_live"
	) and pad_ok
	MenuSettings.apply_weather_visuals(true)
	_world.core.weather_sim_configure(90.0 * 60.0, SEED, false)
	MenuSettings.apply_weather_affects_sim(false)
	_world._update_dashboard()
	pad_ok = _check(
		panel_node.row_detail_text("wind").contains("Weather affects simulation: Off")
			and panel_node.row_detail_text("wind").contains("presentation only")
			and panel_node.row_detail_visible("wind"),
		"pad.world_effects_off_live"
	) and pad_ok
	MenuSettings.apply_weather_affects_sim(true)
	_world.core.weather_sim_configure(90.0 * 60.0, SEED, true)
	_world._update_dashboard()

	# Locale switch rebuilds the wind row with DE compass and decimal formatting.
	_world.i18n.set_locale("de")
	_world._update_dashboard()
	var de_winter_row := str(panel_node.row_text("wind"))
	pad_ok = _check(
		de_winter_row == "Wind · %s · %s m/s" % [
			str(de.t("base.ui.weather.compass.%s" % str(winter_desc["direction"]))),
			str(de.format_float(float(winter_desc["speed"]), 1)),
		]
			and de_winter_row.contains(",")
			and panel_node.row_detail_text("wind").contains("Deterministisch")
			and not de_winter_row.contains("!base.ui."),
		"pad.world_de_wind_row"
	) and pad_ok
	_world.i18n.set_locale("en")
	_world._update_dashboard()

	# Photo mode hides and restores the section with the dashboard.
	pad_ok = _check(_world._toggle_photo_mode(), "pad.photo_enter") and pad_ok
	pad_ok = _check(
		_world.photo_mode != null
			and _world.photo_mode.is_active()
			and not panel_node.is_visible_in_tree(),
		"pad.photo_hidden"
	) and pad_ok
	pad_ok = _check(_world._toggle_photo_mode(), "pad.photo_exit") and pad_ok
	pad_ok = _check(
		_world.dashboard_panel.visible
			and panel_node.is_visible_in_tree()
			and panel_node.row_text("wind") == winter_row_en,
		"pad.photo_restored"
	) and pad_ok

	# Reduced motion: dashboard reopen reveals instantly.
	MenuSettings.apply_reduced_motion(true)
	if _world.dashboard_visible:
		_world._toggle_dashboard()
	_world._toggle_dashboard()
	pad_ok = _check(
		_world.dashboard_visible and panel_node.last_reveal_instant(),
		"pad.world_reduced_reveal_instant"
	) and pad_ok
	MenuSettings.apply_reduced_motion(false)

	# Readonly: repeated refreshes, locale changes, photo mode, and toggles
	# leave every store checksum and save byte identical.
	for _refresh in range(3):
		_world._update_dashboard()
	var checks_after := _checksums(_world.core)
	var saved_after: Dictionary = _world.core.world_save(save_path)
	readonly_ok = _check(bool(saved_after.get("ok", false)), "readonly.save_after") and readonly_ok
	var bytes_after: PackedByteArray = FileAccess.get_file_as_bytes(save_path)
	readonly_ok = _check(checks_before == checks_after, "readonly.checksums") and readonly_ok
	readonly_ok = _check(bytes_before == bytes_after, "readonly.save_bytes") and readonly_ok

	MenuSettings.apply_weather_visuals(true)
	MenuSettings.apply_weather_affects_sim(true)
	MenuSettings.apply_reduced_motion(false)
	_report(direction_ok, speed_ok, calm_ok, off_ok, focus_ok, pad_ok, i18n_ok, readonly_ok)


func _find_spot(world, x: float, z: float) -> Vector2:
	for ring in range(0, 12):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(x + float(dx) * 8.0, z + float(dz) * 8.0)
				var probe: Dictionary = world.core.world_validate_placement(
					SEED, world.blueprint_path, candidate.x, candidate.y, 0
				)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(x, z)


func _forecast_rows(core, day: int, seed: int, enabled: bool) -> Array:
	var rows: Array = []
	for offset in range(1, 4):
		rows.append(core.weather_sim_for_day(day + offset, seed, enabled))
	return rows


func _checksums(core) -> String:
	return "%s|%s|%s|%s|%s|%s|%s" % [
		str(core.world_placement_checksum()),
		str(core.construction_checksum()),
		str(core.population_checksum()),
		str(core.economy_checksum()),
		str(core.road_checksum()),
		str(core.settlement_checksum()),
		str(core.terrain_delta_checksum()),
	]


func _pseudo_text(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var body := ""
	var cursor := 0
	for match in re.search_all(text):
		body += _accent(text.substr(cursor, match.get_start() - cursor))
		body += match.get_string()
		cursor = match.get_end()
	body += _accent(text.substr(cursor))
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _accent(text: String) -> String:
	var out := ""
	for index in text.length():
		var ch := text.substr(index, 1)
		out += str(PSEUDO_ACCENTS.get(ch, ch))
	return out


func _check(first, second) -> bool:
	var label := ""
	var condition := false
	if typeof(first) == TYPE_BOOL:
		condition = bool(first)
		label = str(second)
	else:
		label = str(first)
		condition = bool(second)
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _report(
	direction_ok: bool,
	speed_ok: bool,
	calm_ok: bool,
	off_ok: bool,
	focus_ok: bool,
	pad_ok: bool,
	i18n_ok: bool,
	readonly_ok: bool
) -> void:
	var flags := [
		direction_ok, speed_ok, calm_ok, off_ok,
		focus_ok, pad_ok, i18n_ok, readonly_ok,
	]
	if _failures.is_empty() and flags.all(func(value): return value):
		print(
			(
				"WEATHER_WIND_ROW status=ok checks=%d direction=1 speed=1 calm=1 "
				+ "off=1 focus=1 pad=1 i18n=1 readonly=1"
			) % _checks
		)
		print("WEATHER_WIND_ROW_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("WEATHER_WIND_ROW_FAIL %s" % failure)
	print(
		(
			"WEATHER_WIND_ROW status=failed checks=%d direction=%d speed=%d "
			+ "calm=%d off=%d focus=%d pad=%d i18n=%d readonly=%d"
		) % [
			_checks,
			1 if direction_ok else 0,
			1 if speed_ok else 0,
			1 if calm_ok else 0,
			1 if off_ok else 0,
			1 if focus_ok else 0,
			1 if pad_ok else 0,
			1 if i18n_ok else 0,
			1 if readonly_ok else 0,
		]
	)
	print("WEATHER_WIND_ROW_SMOKE status=failed")
	get_tree().quit(1)
