extends Node

## Headless contract for the three environment Settings rows (docs/102,
## docs/100 B-81): Day/night cycle, Weather visuals, Weather affects simulation.
##
##   ENV_SETTINGS_ROWS status=ok checks=<n> daynight=1 weather=1 sim=1 live=1
##       persist=1 cancel=1 reset=1 pad=1 i18n=1
##   ENV_SETTINGS_ROWS_SMOKE status=ok
##
## Drives the real `main_menu.tscn` Settings panel over an isolated profile,
## the real `day_night.gd`, `weather.gd`, and weather-sim bridge, and a real
## `pause_menu.tscn` audio save. Proves: defaults On/On/On, sanitized fallback,
## live preview of all three, Cancel restores without writing, Save persists
## all three alongside the existing camera/toast values, the pause menu's
## audio save preserves them, reload reflects the saved rows, Reset defaults
## restores all three live and (after Save) on disk, EN/DE labels and bounded
## a11y descriptions, and the closed keyboard/pad focus chain.
##
## Usage (wrapped by scripts/smoke_env_settings.sh):
##   godot --headless --path godot res://env_settings_rows_smoke.tscn \
##     -- --profile env_settings_rows_smoke

const MenuSettings = preload("res://menu_settings.gd")
const DayNight = preload("res://day_night.gd")
const Weather = preload("res://weather.gd")

const PROFILE := "env_settings_rows_smoke"
const SEED := 2026
const DAY_SECONDS := 60.0
## Day 0 for seed 2026 is rainy (the bridge modifier is exercised on rain).
const SIM_SECONDS := 0.0
## Midnight in simulated seconds; cycle Off pins the same noon visuals.
const MIDNIGHT_SECONDS := 0.0
const NOON_SECONDS := 30.0
const NEAR_DISTANCE := 80.0

var _checks := 0
var _failures := PackedStringArray()


func _ready() -> void:
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _run() -> void:
	_check(MenuSettings.active_profile() == PROFILE, "profile")
	var path := MenuSettings.active_settings_path()
	_remove(path)
	var profile_dir := str(MenuSettings.profile_paths(PROFILE)["settings"]).get_base_dir()
	var absolute_dir := ProjectSettings.globalize_path(profile_dir)
	if DirAccess.dir_exists_absolute(absolute_dir):
		_remove_tree(absolute_dir)

	# Defaults and sanitize fallbacks: On/On/On, never coerced from strings.
	var defaults := MenuSettings.defaults()
	_check(
		bool(defaults["day_night"])
		and bool(defaults["weather_visuals"])
		and bool(defaults["weather_affects_sim"]),
		"defaults_on"
	)
	_check(
		MenuSettings.sanitize_day_night("off")
		and MenuSettings.sanitize_weather_visuals(null)
		and MenuSettings.sanitize_weather_affects_sim(0),
		"sanitize_fallback"
	)

	# Real main menu: the three rows reflect the default live values.
	var menu = load("res://main_menu.tscn").instantiate()
	add_child(menu)
	for _index in 3:
		await get_tree().process_frame
	_check(
		menu._settings_path == path
		and menu._day_night == true
		and menu._weather_visuals == true
		and menu._weather_affects_sim == true,
		"menu_defaults"
	)
	_check(
		menu._settings_day_night != null
		and menu._settings_weather_visuals != null
		and menu._settings_weather_affects_sim != null
		and menu._settings_day_night.item_count == 2
		and menu._settings_weather_visuals.item_count == 2
		and menu._settings_weather_affects_sim.item_count == 2,
		"menu_rows"
	)
	_check(
		menu._settings_day_night.focus_mode == Control.FOCUS_ALL
		and menu._settings_weather_visuals.focus_mode == Control.FOCUS_ALL
		and menu._settings_weather_affects_sim.focus_mode == Control.FOCUS_ALL,
		"pad_focusable"
	)

	# Panel opens with all three selected On and the ring chained between
	# Reduced motion and the announcement rows.
	menu._open_settings()
	await get_tree().process_frame
	_check(
		menu._settings_day_night.selected == 0
		and menu._settings_weather_visuals.selected == 0
		and menu._settings_weather_affects_sim.selected == 0
		and menu._settings_day_night.get_item_text(0) == "On"
		and menu._settings_day_night.get_item_text(1) == "Off"
		and menu._settings_weather_visuals.get_item_text(0) == "On"
		and menu._settings_weather_affects_sim.get_item_text(1) == "Off",
		"menu_selected_on"
	)
	_check(
		menu._settings_motion.focus_neighbor_bottom
			== menu._settings_day_night.get_path()
		and menu._settings_day_night.focus_neighbor_top
			== menu._settings_motion.get_path()
		and menu._settings_day_night.focus_neighbor_bottom
			== menu._settings_weather_visuals.get_path()
		and menu._settings_weather_visuals.focus_neighbor_top
			== menu._settings_day_night.get_path()
		and menu._settings_weather_visuals.focus_neighbor_bottom
			== menu._settings_weather_affects_sim.get_path()
		and menu._settings_weather_affects_sim.focus_neighbor_top
			== menu._settings_weather_visuals.get_path()
		and menu._settings_weather_affects_sim.focus_neighbor_bottom
			== menu._settings_announcements.get_path()
		and menu._settings_announcements.focus_neighbor_top
			== menu._settings_weather_affects_sim.get_path(),
		"focus_chain"
	)
	var snapshot: Dictionary = menu.accessibility_snapshot()
	var settings_a11y: Dictionary = snapshot["settings"]
	_check(
		settings_a11y.has("day_night")
		and settings_a11y.has("weather_visuals")
		and settings_a11y.has("weather_affects_sim")
		and menu._a11y_no_leak(snapshot)
		and menu._a11y_descriptions_bounded(snapshot),
		"a11y_entries"
	)
	for key in ["day_night", "weather_visuals", "weather_affects_sim"]:
		var entry: Dictionary = settings_a11y[key]
		var label: Label = menu.get("_settings_" + key + "_label")
		_check(
			str(entry["role"]) == "option"
			and bool(entry["reachable"])
			and str(entry["name"]) == str(label.text)
			and not str(entry["description"]).is_empty()
			and str(entry["description"]).length() <= 160,
			"a11y_" + key
		)

	# --- live preview: day/night pins noon, weather hides/shows, sim neutral.
	var light := DirectionalLight3D.new()
	add_child(light)
	var environment := Environment.new()
	var cycle := DayNight.new()
	cycle.setup(light, environment)
	cycle.apply(NOON_SECONDS, true, true)
	var noon_visual := cycle.snapshot()
	var weather := Weather.new()
	add_child(weather)
	weather.setup(SEED)
	var camera := Camera3D.new()
	add_child(camera)
	camera.position = Vector3(12.0, 30.0, -8.0)
	weather.set_weather("rain", 0.9)
	weather.update(
		DAY_SECONDS, camera, NEAR_DISTANCE,
		MenuSettings.ensure_weather_visuals_loaded()
	)
	_check(
		bool(weather.weather_state()["visible"])
		and bool(weather.weather_state()["rain_visible"]),
		"weather_live_default"
	)
	var core = TownsmithCore.new()
	var on_state: Dictionary = core.weather_sim_configure(
		SIM_SECONDS, SEED, MenuSettings.ensure_weather_affects_sim_loaded()
	)
	_check(
		bool(on_state.get("enabled", false))
		and is_equal_approx(float(on_state.get("construction_speed", 0.0)), 0.75),
		"sim_live_default"
	)

	menu._settings_day_night.select(1)
	menu._on_day_night_selected(1)
	menu._settings_weather_visuals.select(1)
	menu._on_weather_visuals_selected(1)
	menu._settings_weather_affects_sim.select(1)
	menu._on_weather_affects_sim_selected(1)
	await get_tree().process_frame
	cycle.apply(MIDNIGHT_SECONDS, MenuSettings.ensure_day_night_loaded(), true)
	var cycle_off := cycle.snapshot()
	_check(
		menu._day_night == false
		and MenuSettings.day_night == false
		and MenuSettings.ensure_day_night_loaded() == false
		and _same_visual(cycle_off, noon_visual),
		"daynight_live"
	)
	weather.update(
		DAY_SECONDS, camera, NEAR_DISTANCE,
		MenuSettings.ensure_weather_visuals_loaded()
	)
	var hidden_state: Dictionary = weather.weather_state()
	_check(
		menu._weather_visuals == false
		and MenuSettings.weather_visuals == false
		and MenuSettings.ensure_weather_visuals_loaded() == false
		and not bool(hidden_state["visible"])
		and int(hidden_state["particles"]) == 0,
		"weather_live"
	)
	weather.update(
		DAY_SECONDS, camera, NEAR_DISTANCE,
		MenuSettings.apply_weather_visuals(true)
	)
	_check(
		bool(weather.weather_state()["visible"])
		and bool(weather.weather_state()["rain_visible"]),
		"weather_live_restore"
	)
	MenuSettings.apply_weather_visuals(false)
	var off_state: Dictionary = core.weather_sim_configure(
		SIM_SECONDS, SEED, MenuSettings.ensure_weather_affects_sim_loaded()
	)
	_check(
		menu._weather_affects_sim == false
		and MenuSettings.weather_affects_sim == false
		and MenuSettings.ensure_weather_affects_sim_loaded() == false
		and not bool(off_state.get("enabled", true))
		and is_equal_approx(float(off_state.get("construction_speed", 0.0)), 1.0)
		and is_equal_approx(float(off_state.get("heating_demand", 0.0)), 1.0),
		"sim_live"
	)

	# Cancel restores the opening On/On/On snapshot and writes nothing.
	menu._on_settings_cancel()
	await get_tree().process_frame
	_check(
		not menu._settings_overlay.visible
		and menu._day_night == true
		and menu._weather_visuals == true
		and menu._weather_affects_sim == true
		and MenuSettings.day_night == true
		and MenuSettings.weather_visuals == true
		and MenuSettings.weather_affects_sim == true
		and MenuSettings.ensure_day_night_loaded() == true
		and MenuSettings.ensure_weather_visuals_loaded() == true
		and MenuSettings.ensure_weather_affects_sim_loaded() == true
		and not FileAccess.file_exists(path),
		"cancel_restore"
	)

	# Save persists Off/Off/Off alongside the existing camera/toast rows,
	# proving the positional save arguments did not shift.
	menu._open_settings()
	menu._settings_edge_scroll.select(0)
	menu._on_camera_edge_scroll_selected(0)
	menu._settings_zoom_cursor.select(0)
	menu._on_camera_zoom_cursor_selected(0)
	menu._settings_verbosity.select(2)
	menu._on_toast_verbosity_selected(2)
	menu._settings_day_night.select(1)
	menu._on_day_night_selected(1)
	menu._settings_weather_visuals.select(1)
	menu._on_weather_visuals_selected(1)
	menu._settings_weather_affects_sim.select(1)
	menu._on_weather_affects_sim_selected(1)
	menu._on_settings_save()
	_check(not menu._settings_overlay.visible and FileAccess.file_exists(path), "save_write")
	var saved: Dictionary = MenuSettings.load_from(path)
	_check(
		bool(saved["day_night"]) == false
		and bool(saved["weather_visuals"]) == false
		and bool(saved["weather_affects_sim"]) == false
		and bool(saved["camera_edge_scroll"]) == true
		and bool(saved["camera_zoom_to_cursor"]) == true
		and str(saved["toast_verbosity"]) == "verbose",
		"save_values"
	)
	_check(
		MenuSettings.day_night == false
		and MenuSettings.weather_visuals == false
		and MenuSettings.weather_affects_sim == false
		and MenuSettings.ensure_day_night_loaded() == false
		and MenuSettings.ensure_weather_visuals_loaded() == false
		and MenuSettings.ensure_weather_affects_sim_loaded() == false,
		"save_live"
	)

	# The pause menu's audio save keeps the environment rows and other settings.
	var pause = load("res://pause_menu.tscn").instantiate()
	add_child(pause)
	await get_tree().process_frame
	pause.set_settings_path(path)
	pause._load_settings()
	pause._volume = 37
	pause._muted = true
	pause._settings_dirty = true
	pause._persist_settings()
	var after_pause: Dictionary = MenuSettings.load_from(path)
	_check(
		int(after_pause["volume"]) == 37
		and bool(after_pause["muted"]) == true
		and bool(after_pause["day_night"]) == false
		and bool(after_pause["weather_visuals"]) == false
		and bool(after_pause["weather_affects_sim"]) == false
		and bool(after_pause["camera_edge_scroll"]) == true
		and bool(after_pause["camera_zoom_to_cursor"]) == true
		and str(after_pause["toast_verbosity"]) == "verbose",
		"pause_preserve"
	)
	pause.queue_free()
	await get_tree().process_frame

	# Reload reflects the saved Off values in the rows and live statics.
	menu._load_settings()
	_check(
		menu._day_night == false
		and menu._weather_visuals == false
		and menu._weather_affects_sim == false,
		"reload_fields"
	)
	menu._open_settings()
	await get_tree().process_frame
	_check(
		menu._settings_day_night.selected == 1
		and menu._settings_weather_visuals.selected == 1
		and menu._settings_weather_affects_sim.selected == 1,
		"reload_rows"
	)

	# Cancel after toggling On restores the saved Off snapshot byte-for-byte.
	var before_bytes: PackedByteArray = FileAccess.get_file_as_bytes(path)
	menu._settings_day_night.select(0)
	menu._on_day_night_selected(0)
	menu._settings_weather_visuals.select(0)
	menu._on_weather_visuals_selected(0)
	menu._settings_weather_affects_sim.select(0)
	menu._on_weather_affects_sim_selected(0)
	_check(
		MenuSettings.day_night == true
		and MenuSettings.weather_visuals == true
		and MenuSettings.weather_affects_sim == true,
		"preview_on"
	)
	menu._on_settings_cancel()
	var after_cancel: PackedByteArray = FileAccess.get_file_as_bytes(path)
	_check(
		menu._day_night == false
		and menu._weather_visuals == false
		and menu._weather_affects_sim == false
		and MenuSettings.day_night == false
		and MenuSettings.weather_visuals == false
		and MenuSettings.weather_affects_sim == false
		and after_cancel == before_bytes,
		"cancel_no_write"
	)

	# Reset defaults restores all three live; Cancel still restores the saved
	# snapshot; Reset + Save writes the defaults to disk.
	menu._open_settings()
	menu._on_settings_reset()
	_check(
		menu._day_night == true
		and menu._weather_visuals == true
		and menu._weather_affects_sim == true
		and MenuSettings.day_night == true
		and MenuSettings.weather_visuals == true
		and MenuSettings.weather_affects_sim == true
		and menu._settings_day_night.selected == 0
		and menu._settings_weather_visuals.selected == 0
		and menu._settings_weather_affects_sim.selected == 0
		and FileAccess.get_file_as_bytes(path) == before_bytes,
		"reset_live"
	)
	menu._on_settings_cancel()
	_check(
		menu._day_night == false
		and menu._weather_visuals == false
		and menu._weather_affects_sim == false
		and MenuSettings.day_night == false
		and MenuSettings.weather_visuals == false
		and MenuSettings.weather_affects_sim == false,
		"reset_cancel_restore"
	)
	menu._open_settings()
	menu._on_settings_reset()
	menu._on_settings_save()
	var reset_saved: Dictionary = MenuSettings.load_from(path)
	_check(
		bool(reset_saved["day_night"]) == true
		and bool(reset_saved["weather_visuals"]) == true
		and bool(reset_saved["weather_affects_sim"]) == true,
		"reset_save"
	)

	# EN/DE labels and On/Off item text differ and stay bounded.
	menu._apply_locale("de")
	_check(
		str(menu._settings_day_night_label.text) == "Tag-Nacht-Zyklus"
		and str(menu._settings_weather_visuals_label.text) == "Wetterdarstellung"
		and str(menu._settings_weather_affects_sim_label.text)
			== "Wetter beeinflusst Simulation"
		and menu._settings_day_night.get_item_text(1) == "Aus"
		and menu._settings_weather_visuals.get_item_text(0) == "Ein"
		and menu._settings_weather_affects_sim.get_item_text(1) == "Aus",
		"i18n_de"
	)
	var de_snapshot: Dictionary = menu.accessibility_snapshot()
	var de_settings: Dictionary = de_snapshot["settings"]
	_check(
		menu._a11y_no_leak(de_snapshot)
		and menu._a11y_descriptions_bounded(de_snapshot)
		and str(de_settings["weather_visuals"]["name"]) == "Wetterdarstellung"
		and str(de_settings["weather_affects_sim"]["name"])
			== "Wetter beeinflusst Simulation",
		"i18n_de_a11y"
	)
	menu._apply_locale("en")
	_check(
		str(menu._settings_day_night_label.text) == "Day/night cycle"
		and str(menu._settings_weather_visuals_label.text) == "Weather visuals"
		and str(menu._settings_weather_affects_sim_label.text)
			== "Weather affects simulation"
		and menu._settings_weather_visuals.get_item_text(1) == "Off",
		"i18n_en"
	)

	# Cleanup: drop the isolated profile and controllers; leave defaults live.
	_remove(path)
	var input_path := str(MenuSettings.profile_paths(PROFILE)["input_bindings"])
	_remove(input_path)
	if DirAccess.dir_exists_absolute(absolute_dir):
		_remove_tree(absolute_dir)
	MenuSettings.apply_day_night(MenuSettings.DEFAULT_DAY_NIGHT)
	MenuSettings.apply_weather_visuals(MenuSettings.DEFAULT_WEATHER_VISUALS)
	MenuSettings.apply_weather_affects_sim(MenuSettings.DEFAULT_WEATHER_AFFECTS_SIM)
	weather.queue_free()
	camera.queue_free()
	light.queue_free()
	menu.queue_free()
	await get_tree().process_frame

	if _failures.is_empty():
		print(
			(
				"ENV_SETTINGS_ROWS status=ok checks=%d daynight=1 weather=1 "
				+ "sim=1 live=1 persist=1 cancel=1 reset=1 pad=1 i18n=1"
			) % _checks
		)
		print("ENV_SETTINGS_ROWS_SMOKE status=ok")
		get_tree().quit(0)
	else:
		printerr("ENV_SETTINGS_ROWS_FAIL " + ", ".join(_failures))
		print(
			"ENV_SETTINGS_ROWS status=error checks=%d problem=%s"
			% [_checks, _failures[0]]
		)
		get_tree().quit(1)


func _same_visual(a: Dictionary, b: Dictionary) -> bool:
	return (
		is_equal_approx(float(a["light_energy"]), float(b["light_energy"]))
		and is_equal_approx(float(a["ambient_energy"]), float(b["ambient_energy"]))
		and is_equal_approx(float(a["day_fraction"]), float(b["day_fraction"]))
		and (a["light_color"] as Color).is_equal_approx(b["light_color"] as Color)
		and (a["ambient_color"] as Color).is_equal_approx(b["ambient_color"] as Color)
		and (a["sky_color"] as Color).is_equal_approx(b["sky_color"] as Color)
	)


func _remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _remove_tree(absolute: String) -> void:
	var dir := DirAccess.open(absolute)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		var child := absolute.path_join(name)
		if dir.current_is_dir():
			_remove_tree(child)
		else:
			DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(absolute)
