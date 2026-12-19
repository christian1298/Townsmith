extends Node

## Headless contract for the F1 Season & weather effects panel
## (docs/101, docs/100 B-100).
##
## Drives the real deterministic bridge payloads and the read-only dashboard
## section:
##   season   - current season/day/progress and next-season countdown
##   effect   - exact rain/snow/winter/clear/off modifiers
##   forecast - three forecast rows with seasons, weather, effects, expansion
##   next     - next-season wrap including the 1-day singular countdown
##   off      - Weather affects simulation off renders neutral and names toggle
##   empty    - missing/closed/empty payloads show `—` with a reason
##   readonly - checksums and save bytes are unchanged by refresh/open/expand
##   pad      - eight focusable rows, shared focus ring, pad navigation/accept
##   i18n     - EN/DE labels differ, pseudo templates/a11y names stay <=120
##
## Prints exactly:
##   SEASON_PANEL status=ok checks=<n> season=1 effect=1 forecast=1 next=1 off=1 empty=1 readonly=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const SeasonPanel = preload("res://season_panel.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const ROW_KEYS := [
	"season", "weather", "build", "heating",
	"forecast_1", "forecast_2", "forecast_3", "wind",
]
const FORECAST_KEYS := ["forecast_1", "forecast_2", "forecast_3"]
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
	"base.ui.season.unavailable",
	"base.ui.season.reason.closed",
	"base.ui.season.reason.invalid",
	"base.ui.season.reason.unknown",
	"base.ui.season.label.wind",
	"base.ui.season.wind_row",
	"base.ui.season.wind_normal",
	"base.ui.season.wind_calm_detail",
	"base.ui.season.wind_visuals_off",
	"base.ui.season.wind_effects_off",
	"base.ui.season.wind_both_off",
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
	var season_ok := true
	var effect_ok := true
	var forecast_ok := true
	var next_ok := true
	var off_ok := true
	var empty_ok := true
	var readonly_ok := true
	var pad_ok := true
	var i18n_ok := true

	var core = TownsmithCore.new()
	var i18n = WorldI18n.new("en")
	var panel = SeasonPanel.new()
	panel.name = "SeasonPanelSmoke"
	add_child(panel)
	panel.configure(i18n)
	await get_tree().process_frame

	# 1. Current day 0 (seed 2026 spring rain): season/progress, weather,
	# exact modifiers, and three forecast rows from the real bridge probes.
	var current: Dictionary = core.weather_sim_for_day(0, SEED, true)
	var forecast := _forecast_rows(core, int(current.get("day", 0)), true)
	var state: Dictionary = panel.refresh(current, forecast)
	season_ok = _check(
		panel.row_text("season").contains("Spring")
			and panel.row_text("season").contains("day 1")
			and panel.row_text("season").contains("30")
			and panel.row_text("season").contains("0%"),
		"season.spring_day_zero"
	) and season_ok
	season_ok = _check(
		panel.row_detail_text("season").contains("Summer")
			and panel.row_detail_text("season").contains("30 days"),
		"season.next_summer"
	) and season_ok
	season_ok = _check(
		bool(state.get("available", false))
			and str(state.get("season", "")) == "spring"
			and int(state.get("next_season", -1)) >= 0
			and str(state.get("next_season", "")) == "summer"
			and int(state.get("days_to_next", -1)) == 30
			and int(state.get("progress_percent", -1)) == 0,
		"season.snapshot"
	) and season_ok

	effect_ok = _check(
		panel.row_text("weather").contains("Rain")
			and panel.row_text("weather").contains("66%")
			and panel.row_detail_text("weather").contains("On"),
		"effect.weather_rain"
	) and effect_ok
	effect_ok = _check(
		panel.row_text("build").contains("75%")
			and panel.row_detail_text("build").contains("Rain")
			and panel.row_detail_text("build").contains("75%"),
		"effect.rain_build_75"
	) and effect_ok
	effect_ok = _check(
		panel.row_text("heating").contains("100%")
			and panel.row_detail_text("heating").contains("Neutral")
			and panel.row_detail_text("heating").contains("outside winter"),
		"effect.heating_neutral"
	) and effect_ok

	# Forecast rows are collapsed until expanded; each names season, weather,
	# and exact effects from the bridge probe.
	for index in FORECAST_KEYS.size():
		var key := str(FORECAST_KEYS[index])
		var probe: Dictionary = forecast[index]
		var expected_day := int(current.get("day", 0)) + index + 1
		forecast_ok = _check(
			panel.row_text(key).contains("Forecast +%d" % (index + 1))
				and panel.row_text(key).contains(
					i18n.t("base.ui.weather.%s" % str(probe.get("season", "")))
				)
				and panel.row_text(key).contains(
					i18n.t("base.ui.weather.%s" % str(probe.get("condition", "")))
				)
				and panel.row_text(key).contains(
					"build %d%%" % roundi(float(probe.get("construction_speed", 0.0)) * 100.0)
				)
				and panel.row_text(key).contains(
					"heat %d%%" % roundi(float(probe.get("heating_demand", 0.0)) * 100.0)
				)
				and not panel.is_expanded(key)
				and not panel.row_detail_visible(key),
			"forecast.row_%s" % key
		) and forecast_ok
		if index == 0:
			_check(
				panel.row_text(key).contains("Forecast +1")
					and expected_day == 1,
				"forecast.first_offset"
			)
			# The row still carries its detail text for screen readers while
			# hidden visually; expanding reveals it and announces politely.
			forecast_ok = _check(
				not panel.row_detail_text(key).is_empty()
					and panel.live_region().accessibility_live == 1,
				"forecast.collapsed_a11y"
			) and forecast_ok
			forecast_ok = _check(panel.toggle(key), "forecast.expand") and forecast_ok
			forecast_ok = _check(
				panel.is_expanded(key)
					and panel.row_detail_visible(key)
					and panel.row_detail_text(key).contains("Day 1")
					and panel.row_detail_text(key).contains("intensity"),
				"forecast.expanded_detail"
			) and forecast_ok
			var live_text := panel.live_text()
			forecast_ok = _check(
				not live_text.is_empty()
					and live_text.length() <= A11Y_NAME_LIMIT
					and panel.live_region().accessibility_live == 1,
				"forecast.live_polite"
			) and forecast_ok
			forecast_ok = _check(
				not panel.toggle(key) and not panel.is_expanded(key)
					and panel.live_text().is_empty(),
				"forecast.collapse"
			) and forecast_ok

	# 2. Next-season countdown and wrap: winter day 90, day 119 singular,
	# plus off/clear/winter/snow modifier fixtures.
	var winter: Dictionary = core.weather_sim_for_day(90, SEED, true)
	panel.refresh(winter, _forecast_rows(core, 90, true))
	next_ok = _check(
		panel.row_text("season").contains("Winter")
			and panel.row_text("season").contains("day 1")
			and panel.row_detail_text("season").contains("Spring")
			and panel.row_detail_text("season").contains("30 days")
			and panel.row_text("heating").contains("135%")
			and panel.row_detail_text("heating").contains("Winter")
			and panel.row_detail_text("heating").contains("135%"),
		"next.winter_day_90"
	) and next_ok
	var last_winter: Dictionary = core.weather_sim_for_day(119, SEED, true)
	panel.refresh(last_winter, _forecast_rows(core, 119, true))
	next_ok = _check(
		panel.row_text("season").contains("Winter")
			and panel.row_text("season").contains("day 30")
			and panel.row_text("season").contains("97%")
			and panel.row_detail_text("season").contains("Next: Spring in 1 day"),
		"next.singular_day_119"
	) and next_ok
	if last_winter.get("condition", "") != "clear":
		# Day 119 fixture is clear for seed 2026; the explicit clear check
		# below still pins neutral build and heating detail.
		next_ok = _check(panel.row_text("build").contains("100%"), "next.winter_build_100") and next_ok

	var clear_day := core.weather_sim_for_day(1, SEED, true)
	panel.refresh(clear_day, _forecast_rows(core, 1, true))
	effect_ok = _check(
		panel.row_text("weather").contains("Clear")
			and panel.row_text("build").contains("100%")
			and panel.row_detail_text("build").contains("Neutral")
			and panel.row_detail_text("build").contains("clear weather"),
		"effect.clear_neutral"
	) and effect_ok

	var snow_day := -1
	for candidate in range(0, 400):
		var probe: Dictionary = core.weather_sim_for_day(candidate, SEED, true)
		if str(probe.get("condition", "")) == "snow":
			snow_day = candidate
			break
	effect_ok = _check(snow_day >= 0, "effect.snow_fixture") and effect_ok
	if snow_day >= 0:
		var snow: Dictionary = core.weather_sim_for_day(snow_day, SEED, true)
		panel.refresh(snow, _forecast_rows(core, snow_day, true))
		effect_ok = _check(
			panel.row_text("weather").contains("Snow")
				and panel.row_text("build").contains("60%")
				and panel.row_detail_text("build").contains("Snow")
				and panel.row_detail_text("build").contains("60%"),
			"effect.snow_build_60"
		) and effect_ok

	# 3. Weather affects simulation off: neutral 100% and toggle named.
	var off_current: Dictionary = core.weather_sim_for_day(0, SEED, false)
	panel.refresh(off_current, _forecast_rows(core, 0, false))
	off_ok = _check(
		panel.row_detail_text("weather").contains("Weather affects simulation")
			and panel.row_detail_text("weather").contains("Off")
			and panel.row_text("weather").contains("Rain"),
		"off.weather_toggle_named"
	) and off_ok
	off_ok = _check(
		panel.row_text("build").contains("100%")
			and panel.row_detail_text("build").contains("off")
			and panel.row_text("heating").contains("100%")
			and panel.row_detail_text("heating").contains("off"),
		"off.effects_neutral"
	) and off_ok
	off_ok = _check(
		panel.row_text("forecast_1").contains("build 100%")
			and panel.row_text("forecast_1").contains("heat 100%")
			and panel.toggle("forecast_1")
			and panel.row_detail_text("forecast_1").contains("neutral")
			and panel.row_detail_text("forecast_1").contains("off"),
		"off.forecast_neutral"
	) and off_ok
	panel.toggle("forecast_1")

	# 4. Empty/missing/closed payloads render `—` with a reason; missing
	# forecast slots stay `—` without fabricating values.
	panel.refresh({}, [])
	empty_ok = _check(
		not bool(panel.state().get("available", true))
			and panel.reason_text().contains("unavailable"),
		"empty.missing_reason"
	) and empty_ok
	for key in ROW_KEYS:
		empty_ok = _check(
			panel.row_text(key).contains("—")
				and panel.row_detail_text(key).contains("—")
				and panel.row_detail_visible(key),
			"empty.dash_%s" % key
		) and empty_ok
	panel.refresh({"ok": false, "reason": "closed"}, [])
	empty_ok = _check(
		panel.reason_text().contains("closed")
			and panel.row_text("season").contains("—")
			and panel.row_text("forecast_1").contains("—"),
		"empty.closed_reason"
	) and empty_ok
	var valid_dict := {
		"ok": true, "enabled": true, "day": 0, "season": "spring",
		"condition": "rain", "intensity": 0.66005,
		"construction_speed": 0.75, "heating_demand": 1.0, "seed": SEED,
	}
	panel.refresh(valid_dict, [])
	empty_ok = _check(
		panel.reason_text().is_empty()
			and panel.row_text("season").contains("Spring")
			and panel.row_text("forecast_1").contains("—")
			and panel.row_detail_text("forecast_1").contains("No forecast data"),
		"empty.missing_forecast"
	) and empty_ok

	# 5. Node reuse and pad focus ring / expansion on the populated state.
	var populated: Dictionary = core.weather_sim_for_day(0, SEED, true)
	var populated_forecast := _forecast_rows(core, 0, true)
	panel.refresh(populated, populated_forecast)
	var children_before := panel.get_child_count()
	for _index in 20:
		panel.refresh(populated, populated_forecast)
	forecast_ok = _check(
		panel.get_child_count() == children_before, "refresh.no_new_nodes"
	) and forecast_ok
	pad_ok = _check(panel.focused_index() == -1, "pad.no_focus_initially") and pad_ok
	pad_ok = _check(panel.focus_first() and panel.focused_index() == 0, "pad.focus_first") and pad_ok
	var down_ok := true
	for index in range(1, panel.rows().size()):
		down_ok = panel.handle_pad("ui_down") and panel.focused_index() == index and down_ok
	pad_ok = _check(
		down_ok and panel.rows().size() == 8, "pad.down_all_rows"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_down") and panel.focused_index() == 0,
		"pad.down_wrap"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_up") and panel.focused_index() == 7,
		"pad.up_wrap"
	) and pad_ok
	pad_ok = _check(panel.focus_style_present(), "pad.focus_style") and pad_ok
	pad_ok = _check(panel.focus_neighbors_ok(), "pad.focus_neighbors") and pad_ok
	pad_ok = _check(
		(panel.rows()[0] as Button).focus_mode == Control.FOCUS_ALL,
		"pad.focus_mode"
	) and pad_ok
	pad_ok = _check(panel.focus_first(), "pad.focus_accept_setup") and pad_ok
	for _step in range(4):
		panel.handle_pad("ui_down")
	pad_ok = _check(panel.focused_index() == 4, "pad.focus_forecast_row") and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_accept")
			and panel.is_expanded("forecast_1")
			and panel.row_detail_visible("forecast_1"),
		"pad.accept_expands"
	) and pad_ok
	MenuSettings.apply_reduced_motion(true)
	panel.reveal()
	pad_ok = _check(panel.last_reveal_instant(), "pad.reduced_reveal_instant") and pad_ok
	MenuSettings.apply_reduced_motion(false)
	panel.toggle("forecast_1")

	# 6. EN/DE labels and bounded pseudo a11y names/descriptions.
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(populated, populated_forecast)
	i18n_ok = _check(
		panel.title_text() == "Jahreszeit & Wetter",
		"i18n.de_title"
	) and i18n_ok
	i18n_ok = _check(
		panel.row_text("season").contains("Jahreszeit")
			and panel.row_text("season").contains("Frühling")
			and panel.row_text("weather").contains("Wetter")
			and panel.row_text("weather").contains("Regen")
			and panel.row_text("build").contains("Baugeschwindigkeit")
			and panel.row_text("heating").contains("Heizbedarf"),
		"i18n.de_rows"
	) and i18n_ok
	var de_clean := true
	for key in ROW_KEYS:
		if panel.row_text(key).contains("!base.ui.") \
				or panel.row_detail_text(key).contains("!base.ui."):
			de_clean = false
	i18n_ok = _check(de_clean, "i18n.de_no_missing_keys") and i18n_ok

	i18n.set_locale("en")
	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	var pseudo_table := {}
	var keys_ok := true
	for key in I18N_KEYS:
		var raw_en: String = str(en_table.raw(key, "en"))
		var raw_de: String = str(de_table.raw(key, "de"))
		keys_ok = _check(
			not raw_en.is_empty()
				and not raw_de.is_empty()
				and not raw_en.begins_with("!")
				and not raw_de.begins_with("!"),
			"i18n.key_%s" % key
		) and keys_ok
		var pseudo_en := _pseudo_text(raw_en)
		keys_ok = _check(
			pseudo_en.length() <= A11Y_NAME_LIMIT,
			"i18n.pseudo_template_%s" % key
		) and keys_ok
		pseudo_table[key] = pseudo_en
	i18n_ok = keys_ok and i18n_ok
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(populated, populated_forecast)
	var snapshot: Dictionary = panel.accessibility_snapshot()
	var pseudo_ok := true
	var title_entry: Dictionary = snapshot.get("title", {})
	pseudo_ok = _bounded_entry(title_entry, "title", pseudo_ok)
	var rows_snapshot: Dictionary = snapshot.get("rows", {})
	for key in ROW_KEYS:
		var entry: Dictionary = rows_snapshot.get(key, {})
		pseudo_ok = _bounded_entry(entry, "row_%s" % key, pseudo_ok)
	var live_entry: Dictionary = snapshot.get("live", {})
	pseudo_ok = _bounded_entry(live_entry, "live", pseudo_ok, true)
	panel.toggle("forecast_1")
	pseudo_ok = _check(
		not panel.live_text().is_empty()
			and panel.live_text().length() <= A11Y_NAME_LIMIT,
		"i18n.pseudo_live_text_bound"
	) and pseudo_ok
	panel.toggle("forecast_1")
	i18n.set_override_table({})
	panel.configure(i18n)
	panel.refresh(populated, populated_forecast)
	i18n_ok = _check(pseudo_ok, "i18n.pseudo_a11y_bounds") and i18n_ok
	panel.queue_free()

	# 7. World scene integration: dashboard layout, pad chain, bridge cadence,
	# photo mode hiding, Reduced motion, locale, and readonly checks.
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	var panel_node = _world.season_panel
	var world_ok := _check(panel_node != null, "world.panel") and _check(
		_world.budget_panel != null and _world.maintenance_panel != null,
		"world.sections"
	)
	if panel_node == null:
		_report(season_ok, effect_ok, forecast_ok, next_ok, off_ok, empty_ok, readonly_ok, pad_ok, i18n_ok)
		return

	# Place one fixture site so the bridge opens a real world placement store;
	# empty cores have no store to save or checksum yet.
	var spot := _find_spot(_world, 169.0, 125.0)
	var fixture_place: Dictionary = _world.core.world_place_blueprint(
		SEED, _world.blueprint_path, spot.x, spot.y, 0
	)
	world_ok = _check(
		bool(fixture_place.get("ok", false)), "world.fixture_place"
	) and world_ok

	# Save bytes and store checksums before any view interaction. `world_save`
	# requires an absolute path, so use an isolated user-data directory.
	var save_root := OS.get_user_data_dir().path_join("season_panel_smoke")
	DirAccess.make_dir_recursive_absolute(save_root)
	var save_path := save_root.path_join("save.json")
	if FileAccess.file_exists(save_path):
		DirAccess.remove_absolute(save_path)
	_world.core.weather_sim_configure(0.0, SEED, true)
	var saved_before: Dictionary = _world.core.world_save(save_path)
	world_ok = _check(bool(saved_before.get("ok", false)), "readonly.save_before") and world_ok
	var bytes_before: PackedByteArray = FileAccess.get_file_as_bytes(save_path)
	var checks_before := _checksums(_world.core)
	world_ok = _check(checks_before != "", "readonly.checksums_nonempty") and world_ok

	world_ok = _check(_world._toggle_dashboard(), "world.dashboard_open") and world_ok
	world_ok = _check(
		_world.dashboard_panel.visible and panel_node.is_visible_in_tree(),
		"world.dashboard_panel_visible"
	) and world_ok
	world_ok = _check(
		_world.demand_panel.focused_index() == 0,
		"world.existing_focus_chain"
	) and world_ok
	world_ok = _check(
		panel_node.row_text("weather").contains("Rain")
			and panel_node.row_text("build").contains("75%")
			and panel_node.row_text("season").contains("Spring"),
		"world.bridge_payload"
	) and world_ok

	# Season section is reachable after Maintenance when its repair button is
	# disabled in an empty world, and Up returns to Budget breakdown.
	_world.budget_panel.focus_last()
	var season_reached := false
	for _step in range(256):
		if not _world._dispatch_gamepad("ui_down"):
			break
		if panel_node.has_row_focus() and panel_node.focused_index() == 0:
			season_reached = true
			break
	world_ok = _check(season_reached, "world.pad_to_season") and world_ok
	world_ok = _check(
		_world._dispatch_gamepad("ui_up")
			and (
				_world.budget_panel.has_row_focus()
				or (_world.loans_panel != null and _world.loans_panel.has_control_focus())
				or (_world.advisor_panel != null and _world.advisor_panel.has_row_focus())
			),
		"world.pad_up_to_previous"
	) and world_ok
	panel_node.focus_first()
	for _step in range(4):
		panel_node.handle_pad("ui_down")
	world_ok = _check(
		_world._dispatch_gamepad("ui_accept")
			and panel_node.is_expanded("forecast_1")
			and panel_node.row_detail_visible("forecast_1"),
		"world.pad_expand_forecast"
	) and world_ok
	world_ok = _check(
		not panel_node.live_text().is_empty()
			and panel_node.live_region().accessibility_live == 1
			and panel_node.live_text().length() <= A11Y_NAME_LIMIT,
		"world.polite_live"
	) and world_ok
	world_ok = _check(
		_world._dispatch_gamepad("ui_accept")
			and not panel_node.is_expanded("forecast_1"),
		"world.pad_collapse_forecast"
	) and world_ok

	# Bridge cadence refresh (dashboard rebuild) keeps the same values and
	# photo mode hides/restores the section with the dashboard.
	_world.core.weather_sim_configure(90.0 * 60.0, SEED, true)
	_world._update_dashboard()
	world_ok = _check(
		panel_node.row_text("season").contains("Winter")
			and panel_node.row_text("heating").contains("135%"),
		"world.refresh_cadence"
	) and world_ok
	world_ok = _check(_world._toggle_photo_mode(), "world.photo_enter") and world_ok
	world_ok = _check(
		_world.photo_mode != null and _world.photo_mode.is_active(),
		"world.photo_active"
	) and world_ok
	world_ok = _check(not panel_node.is_visible_in_tree(), "world.photo_hidden") and world_ok
	world_ok = _check(_world._toggle_photo_mode(), "world.photo_exit") and world_ok
	world_ok = _check(
		_world.dashboard_panel.visible and panel_node.is_visible_in_tree(),
		"world.photo_restored"
	) and world_ok

	# Reduced motion: dashboard reopen reveals instantly.
	MenuSettings.apply_reduced_motion(true)
	if _world.dashboard_visible:
		_world._toggle_dashboard()
	_world._toggle_dashboard()
	world_ok = _check(
		_world.dashboard_visible and panel_node.last_reveal_instant(),
		"world.reduced_reveal_instant"
	) and world_ok
	MenuSettings.apply_reduced_motion(false)

	# Locale change on the live dashboard.
	_world.i18n.set_locale("de")
	_world._update_dashboard()
	world_ok = _check(
		panel_node.title_text() == "Jahreszeit & Wetter"
			and panel_node.row_text("season").contains("Winter")
			and panel_node.row_text("heating").contains("Heizbedarf")
			and not panel_node.row_text("season").contains("!base.ui."),
		"world.de_locale"
	) and world_ok
	_world.i18n.set_locale("en")
	_world._update_dashboard()

	# Readonly: repeated rebuilds, pad expansion, photo mode, and locale
	# changes keep every store checksum and save bytes identical.
	for _refresh in range(3):
		_world._update_dashboard()
	var checks_after := _checksums(_world.core)
	var saved_after: Dictionary = _world.core.world_save(save_path)
	world_ok = _check(bool(saved_after.get("ok", false)), "readonly.save_after") and world_ok
	var bytes_after: PackedByteArray = FileAccess.get_file_as_bytes(save_path)
	readonly_ok = _check(checks_before == checks_after, "readonly.checksums") and readonly_ok
	readonly_ok = _check(bytes_before == bytes_after, "readonly.save_bytes") and readonly_ok
	empty_ok = _check(world_ok, "world.integration") and empty_ok

	_report(season_ok, effect_ok, forecast_ok, next_ok, off_ok, empty_ok, readonly_ok, pad_ok, i18n_ok)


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


func _forecast_rows(core, day: int, enabled: bool) -> Array:
	var rows: Array = []
	for offset in range(1, 4):
		rows.append(core.weather_sim_for_day(day + offset, SEED, enabled))
	return rows


func _bounded_entry(
	entry: Dictionary,
	label: String,
	current_ok: bool,
	allow_empty_name := false
) -> bool:
	var name := str(entry.get("name", ""))
	var description := str(entry.get("description", ""))
	var ok := current_ok
	if not allow_empty_name:
		ok = _check(
			not name.is_empty() and not name.contains("!base.ui."),
			"pseudo.%s_name" % label
		) and ok
	ok = _check(name.length() <= A11Y_NAME_LIMIT, "pseudo.%s_name_bound" % label) and ok
	ok = _check(
		description.length() <= A11Y_DESCRIPTION_LIMIT,
		"pseudo.%s_desc_bound" % label
	) and ok
	return ok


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


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _report(
	season_ok: bool,
	effect_ok: bool,
	forecast_ok: bool,
	next_ok: bool,
	off_ok: bool,
	empty_ok: bool,
	readonly_ok: bool,
	pad_ok: bool,
	i18n_ok: bool
) -> void:
	var flags := [
		season_ok, effect_ok, forecast_ok, next_ok, off_ok,
		empty_ok, readonly_ok, pad_ok, i18n_ok,
	]
	if _failures.is_empty() and flags.all(func(value): return value):
		print(
			(
				"SEASON_PANEL status=ok checks=%d season=1 effect=1 forecast=1 "
				+ "next=1 off=1 empty=1 readonly=1 pad=1 i18n=1"
			) % _checks
		)
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("SEASON_PANEL_FAIL %s" % failure)
	print(
		(
			"SEASON_PANEL status=failed checks=%d season=%d effect=%d forecast=%d "
			+ "next=%d off=%d empty=%d readonly=%d pad=%d i18n=%d"
		) % [
			_checks,
			1 if season_ok else 0,
			1 if effect_ok else 0,
			1 if forecast_ok else 0,
			1 if next_ok else 0,
			1 if off_ok else 0,
			1 if empty_ok else 0,
			1 if readonly_ok else 0,
			1 if pad_ok else 0,
			1 if i18n_ok else 0,
		]
	)
	get_tree().quit(1)
