extends Node

## Headless contract for deterministic sort modes in the F1 Season & weather
## section (docs/57 §5.14, docs/102).
##
## Drives the real SeasonPanel, world scene, and bridge:
##   - Default preserves the exact legacy current + forecast row order,
##     expansion display, and Copy/Export bytes;
##   - Day (ascending, numeric-aware), Weather type (canonical clear/rain/snow),
##     Intensity (strongest first), Construction effect (slowest first), and
##     Heating demand (highest first) reorder only the three forecast rows;
##     the current-conditions rows stay pinned;
##   - stable forecast-day then row-kind then original-offset tie-breakers,
##     independent of payload order and repeated refreshes;
##   - display, a11y labels, expansion identity, and Copy/Export all consume
##     the same sorted order;
##   - empty/unavailable/closed states reset and refuse without crashing;
##   - Sort focus, pad/keyboard cycling, RTL-independent wrap, reveal reset,
##     Reduced-motion instant behavior, photo-mode hiding/refusal;
##   - EN/DE labels differ without raw keys and pseudo-expanded a11y stays
##     bounded (name <=120, description <=240, announcement <=120);
##   - read-only: sorting never mutates bridge stores, checksums, or saves.
##
## Run with `--headless`; prints exactly:
##   SEASON_SORT status=ok checks=<n> day=1 weather=1 intensity=1 effect=1 heat=1 tie=1 default=1 export=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const SeasonPanel = preload("res://season_panel.gd")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const SORT_I18N_KEYS := [
	"base.ui.season.sort.label",
	"base.ui.season.sort.default",
	"base.ui.season.sort.day",
	"base.ui.season.sort.weather",
	"base.ui.season.sort.intensity",
	"base.ui.season.sort.effect",
	"base.ui.season.sort.heat",
	"base.ui.season.sort.a11y_name",
	"base.ui.season.sort.a11y_desc",
	"base.ui.season.sort.announce",
	"base.ui.season.sort.announce_empty",
]
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	var day_ok := true
	var weather_ok := true
	var intensity_ok := true
	var effect_ok := true
	var heat_ok := true
	var tie_ok := true
	var default_ok := true
	var export_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var reduced_before: bool = MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)

	var core = TownsmithCore.new()
	var i18n = WorldI18n.new("en")
	var panel = SeasonPanel.new()
	panel.name = "SeasonSortPanel"
	add_child(panel)
	panel.configure(i18n)
	await get_tree().process_frame
	panel.set_export_dir(OS.get_user_data_dir().path_join("season_sort_exports"))

	var current: Dictionary = core.weather_sim_for_day(0, SEED, true)
	var forecast: Array = _forecast_rows(core, int(current.get("day", 0)), true)
	panel.refresh(current, forecast, true)

	# --- Default: exact legacy order, labels, and bytes ---------------------
	var baseline_offsets: Array = _export_offsets(panel)
	default_ok = _check(panel.sort_mode() == "default", "default.mode") and default_ok
	default_ok = _check(not panel.sort_active(), "default.inactive") and default_ok
	default_ok = _check(panel.sort_text() == "Sort: Default", "default.label") and default_ok
	default_ok = _check(panel.forecast_order() == [0, 1, 2], "default.order") and default_ok
	default_ok = _check(
		panel.row_text("forecast_1").contains("Forecast +1")
			and panel.row_text("forecast_2").contains("Forecast +2")
			and panel.row_text("forecast_3").contains("Forecast +3"),
		"default.row_labels"
	) and default_ok
	default_ok = _check(baseline_offsets == [0, 1, 2, 3], "default.export_offsets") and default_ok
	default_ok = _check(
		panel.sort_button() != null
			and panel.sort_button().focus_mode == Control.FOCUS_ALL
			and panel.sort_button().has_theme_stylebox_override("focus"),
		"default.focusable"
	) and default_ok
	default_ok = _check(
		panel.sort_a11y_name() == "Sort forecast rows: Default"
			and panel.sort_a11y_name().length() <= A11Y_NAME_LIMIT
			and panel.sort_a11y_description().length() <= A11Y_DESCRIPTION_LIMIT,
		"default.a11y"
	) and default_ok
	default_ok = _check(_a11y_bounded(panel.accessibility_snapshot()), "default.a11y_bounds") and default_ok
	default_ok = _check(not panel.select_sort("bogus"), "default.reject_unknown") and default_ok
	default_ok = _check(panel.sort_mode() == "default", "default.unknown_unchanged") and default_ok

	# --- Each mode reorders the forecast rows deterministically ------------
	var synthetic: Array = [
		_forecast_payload(100, "rain", 0.2, 0.75, 1.0),
		_forecast_payload(2, "clear", 0.9, 1.0, 1.35),
		_forecast_payload(10, "snow", 0.5, 0.6, 0.5),
	]
	panel.refresh(current, synthetic, true)
	var synthetic_text: String = panel.export_text()
	var synthetic_rows := JSON.stringify(panel.export_rows())
	var synthetic_row_text := {}
	for key in ["forecast_1", "forecast_2", "forecast_3"]:
		synthetic_row_text[key] = panel.row_text(key)
	var expected_labels := {
		"day": "Sort: Day",
		"weather": "Sort: Weather type",
		"intensity": "Sort: Intensity",
		"effect": "Sort: Construction effect",
		"heat": "Sort: Heating demand",
	}
	var expected_orders := {
		"day": [1, 2, 0],
		"weather": [1, 0, 2],
		"intensity": [1, 2, 0],
		"effect": [2, 0, 1],
		"heat": [1, 0, 2],
	}
	for mode in ["day", "weather", "intensity", "effect", "heat"]:
		var selected := panel.select_sort(mode)
		var mode_ok := _check(selected, "%s.select" % mode)
		mode_ok = _check(panel.sort_mode() == mode, "%s.mode" % mode) and mode_ok
		mode_ok = _check(panel.sort_text() == str(expected_labels[mode]), "%s.label" % mode) and mode_ok
		mode_ok = _check(panel.forecast_order() == expected_orders[mode], "%s.order" % mode) and mode_ok
		mode_ok = _check(
			panel.forecast_order().duplicate().size() == 3
				and panel.forecast_order().duplicate().find(0) >= 0
				and panel.forecast_order().duplicate().find(1) >= 0
				and panel.forecast_order().duplicate().find(2) >= 0,
			"%s.permutation" % mode
		) and mode_ok
		mode_ok = _check(
			panel.last_announcement_kind() == "sort"
				and not panel.last_announcement().is_empty()
				and panel.last_announcement().length() <= A11Y_NAME_LIMIT
				and panel.live_region().accessibility_live == 1,
			"%s.announce" % mode
		) and mode_ok
		mode_ok = _check(_a11y_bounded(panel.accessibility_snapshot()), "%s.a11y" % mode) and mode_ok
		match mode:
			"day":
				day_ok = mode_ok and day_ok
			"weather":
				weather_ok = mode_ok and weather_ok
			"intensity":
				intensity_ok = mode_ok and intensity_ok
			"effect":
				effect_ok = mode_ok and effect_ok
			"heat":
				heat_ok = mode_ok and heat_ok

	# Day is numeric-aware: 2 < 10 < 100, not the string 10 < 100 < 2.
	panel.select_sort("day", false)
	day_ok = _check(_ordered_days(panel) == [2, 10, 100], "day.numeric_order") and day_ok
	day_ok = _check(panel.row_text("forecast_1").contains("Forecast +2"),
		"day.slot_identity") and day_ok

	# Display, a11y, and export all read the same sorted order.
	var sorted_offsets: Array = _export_offsets(panel)
	var expected_offsets: Array = [0]
	for index in panel.forecast_order():
		expected_offsets.append(int(index) + 1)
	export_ok = _check(sorted_offsets == expected_offsets, "export.sorted_offsets") and export_ok
	var slot_ok := true
	for slot in 3:
		var identity := int(panel.forecast_order()[slot])
		slot_ok = panel.row_text("forecast_%d" % (slot + 1)).contains(
			"Forecast +%d" % (identity + 1)
		) and slot_ok
		slot_ok = panel.row_a11y_name("forecast_%d" % (slot + 1)).contains(
			"Forecast +%d" % (identity + 1)
		) and slot_ok
	export_ok = _check(slot_ok, "export.display_matches_order") and export_ok
	var copy_result: Dictionary = panel.copy_season()
	export_ok = _check(
		str(copy_result.get("text", "")) == panel.export_text()
			and panel.last_copied_text() == panel.export_text(),
		"export.copy_sorted"
	) and export_ok
	var export_path: String = panel.export_path()
	var export_result: Dictionary = panel.export_season()
	export_ok = _check(
		bool(export_result.get("ok", false))
			and FileAccess.get_file_as_string(export_path) == panel.export_text(),
		"export.file_sorted"
	) and export_ok

	# Expansion follows the forecast identity across reorderings.
	panel.select_sort("day", false)
	export_ok = _check(panel.toggle("forecast_2"), "export.expand_identity") and export_ok
	export_ok = _check(
		panel.is_expanded("forecast_2") and panel.row_detail_visible("forecast_1"),
		"export.expand_sorted_slot"
	) and export_ok
	panel.select_sort("default", false)
	export_ok = _check(
		panel.is_expanded("forecast_2") and panel.row_detail_visible("forecast_2")
			and not panel.row_detail_visible("forecast_1"),
		"export.expand_follows_identity"
	) and export_ok
	panel.toggle("forecast_2")

	# Default restore is byte-identical to the baseline.
	panel.select_sort("default", false)
	default_ok = _check(panel.forecast_order() == [0, 1, 2], "default.restored_order") and default_ok
	var restored_text := true
	for key in ["forecast_1", "forecast_2", "forecast_3"]:
		restored_text = panel.row_text(key) == str(synthetic_row_text[key]) and restored_text
	default_ok = _check(restored_text, "default.restored_rows") and default_ok
	default_ok = _check(panel.export_text() == synthetic_text, "default.restored_text") and default_ok
	default_ok = _check(JSON.stringify(panel.export_rows()) == synthetic_rows, "default.restored_rows_json") and default_ok

	# --- Tie-breakers: primary, then day, then kind, then offset ------------
	var tie_forecast: Array = [
		_forecast_payload(9, "rain", 0.5, 0.75, 1.0),
		{},
		_forecast_payload(3, "rain", 0.5, 0.75, 1.0),
	]
	panel.refresh(current, tie_forecast, true)
	panel.select_sort("intensity", false)
	tie_ok = _check(panel.forecast_order() == [2, 0, 1], "tie.day_then_missing") and tie_ok
	var reversed: Array = tie_forecast.duplicate(true)
	reversed.reverse()
	panel.refresh(current, reversed, true)
	panel.select_sort("intensity", false)
	tie_ok = _check(_ordered_days(panel) == [3, 9], "tie.reversed_same_day_order") and tie_ok
	tie_ok = _check(
		(panel._forecast[int(panel.forecast_order()[2])] as Dictionary).is_empty(),
		"tie.missing_last"
	) and tie_ok
	panel.refresh(current, forecast, true)
	panel.select_sort("weather", false)
	tie_ok = _check(_weather_rank_monotonic(panel), "tie.weather_canonical") and tie_ok

	# --- Empty/unavailable/closed states reset and refuse ------------------
	panel.select_sort("heat", false)
	panel.refresh({}, [])
	default_ok = _check(panel.sort_mode() == "default", "empty.reset") and default_ok
	default_ok = _check(not panel.select_sort("day"), "empty.refuse_select") and default_ok
	default_ok = _check(not panel.cycle_sort(1), "empty.refuse_cycle") and default_ok
	panel.refresh({"ok": false, "reason": "closed"}, [])
	default_ok = _check(not panel.select_sort("day"), "empty.closed_refuse") and default_ok
	panel.refresh(current, [], true)
	default_ok = _check(panel.select_sort("day"), "empty.selectable_without_forecast") and default_ok
	default_ok = _check(
		panel.last_announcement().contains("No forecast rows"),
		"empty.announce_no_rows"
	) and default_ok
	panel.refresh(current, forecast, true)

	# --- Focus ring, pad, keyboard, legacy edges ---------------------------
	panel.select_sort("default", false)
	focus_ok = _check(panel.focus_sort(), "focus.grab") and focus_ok
	focus_ok = _check(
		panel.has_sort_focus() and panel.has_control_focus()
			and not panel.has_row_focus() and panel.focused_action() == "sort",
		"focus.state"
	) and focus_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.sort_mode() == "day",
		"pad.right"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_left") and panel.sort_mode() == "default",
		"pad.left"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_accept") and panel.sort_mode() == "day",
		"pad.accept"
	) and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_RIGHT) and panel.sort_mode() == "weather"
			and panel.handle_key(KEY_LEFT) and panel.sort_mode() == "day",
		"pad.key_pair"
	) and pad_ok
	pad_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.sort_mode() == "weather"
			and panel.handle_key(KEY_SPACE) and panel.sort_mode() == "intensity"
			and panel.handle_key(KEY_A) and panel.sort_mode() == "effect",
		"pad.key_activate"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_down") and panel.focused_action() == "copy",
		"pad.down_copy"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_up") and panel.has_row_focus()
			and panel.focused_index() == 7,
		"pad.up_last_row"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_right") and panel.focused_action() == "copy",
		"pad.legacy_last_row_right"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_left") and panel.has_sort_focus(),
		"pad.copy_left_sort"
	) and pad_ok
	pad_ok = _check(not panel.handle_pad("ui_cancel"), "pad.cancel_passthrough") and pad_ok
	pad_ok = _check(
		panel.sort_button().focus_neighbor_top != NodePath()
			and panel.sort_button().focus_neighbor_bottom != NodePath(),
		"pad.sort_neighbors"
	) and pad_ok

	# Reveal is the section's open hook: it resets to Default and stays instant
	# under Reduced motion.
	panel.select_sort("heat", false)
	panel.reveal()
	focus_ok = _check(panel.sort_mode() == "default", "focus.reveal_reset") and focus_ok
	focus_ok = _check(panel.last_reveal_instant(), "focus.reduced_instant") and focus_ok
	focus_ok = _check(not UiMotion.is_active(panel), "focus.no_tween") and focus_ok

	# --- EN/DE labels and pseudo-expanded bounds ---------------------------
	panel.select_sort("default", false)
	i18n_ok = _check(
		panel.sort_text() == "Sort: Default"
			and panel.sort_a11y_name() == "Sort forecast rows: Default",
		"i18n.en"
	) and i18n_ok
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(current, forecast, true)
	i18n_ok = _check(panel.sort_text() == "Sortierung: Standard", "i18n.de_default") and i18n_ok
	panel.select_sort("heat", true)
	i18n_ok = _check(panel.sort_text() == "Sortierung: Heizbedarf", "i18n.de_heat") and i18n_ok
	i18n_ok = _check(
		panel.last_announcement().contains("Sortiert nach")
			and not panel.last_announcement().contains("!base.ui."),
		"i18n.de_announce"
	) and i18n_ok
	i18n.set_locale("en")
	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	var pseudo_table := {}
	var keys_ok := true
	for key in SORT_I18N_KEYS:
		var raw_en: String = str(en_table.raw(key, "en"))
		var raw_de: String = str(de_table.raw(key, "de"))
		keys_ok = _check(
			not raw_en.is_empty() and not raw_de.is_empty()
				and not raw_en.begins_with("!") and not raw_de.begins_with("!"),
			"i18n.key_%s" % key
		) and keys_ok
		pseudo_table[key] = _pseudo_text(raw_en)
	i18n_ok = keys_ok and i18n_ok
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(current, forecast, true)
	panel.select_sort("weather", true)
	var pseudo_snap: Dictionary = panel.accessibility_snapshot()
	i18n_ok = _check(
		panel.sort_text().length() <= A11Y_NAME_LIMIT
			and panel.sort_a11y_name().length() <= A11Y_NAME_LIMIT
			and panel.sort_a11y_description().length() <= A11Y_NAME_LIMIT
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and str(pseudo_snap.get("sort", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snap.get("sort_desc", "")).length() <= A11Y_NAME_LIMIT
			and not panel.sort_text().contains("!base.ui."),
		"i18n.pseudo_bounds"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(current, forecast, true)
	panel.queue_free()
	await get_tree().process_frame

	# --- Real world wiring: pad/key, photo hiding, reopen reset, readonly --
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var road_added: Dictionary = world._add_road(180, 125, 200, 125)
	readonly_ok = _check(bool(road_added.get("ok", false)), "world.road_fixture") and readonly_ok
	world.core.weather_sim_configure(0.0, SEED, true)
	var checksums_before := _checksums(world.core)
	var save_dir := OS.get_user_data_dir().path_join("season_sort_smoke_save")
	DirAccess.make_dir_recursive_absolute(save_dir)
	var save_path := save_dir.path_join("save.json")
	var save_before: Dictionary = world.core.world_save(save_path)
	readonly_ok = _check(bool(save_before.get("ok", false)), "world.save_before") and readonly_ok
	var bytes_before := FileAccess.get_file_as_bytes(save_path)
	if not world.dashboard_visible:
		world._toggle_dashboard()
	await get_tree().process_frame
	var world_panel = world.season_panel
	readonly_ok = _check(world_panel != null, "world.panel") and readonly_ok
	if world_panel != null:
		pad_ok = _check(world_panel.sort_mode() == "default", "world.open_default") and pad_ok
		pad_ok = _check(world_panel.focus_sort(), "world.focus_sort") and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_right") and world_panel.sort_mode() == "day",
			"world.pad_right"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_accept") and world_panel.sort_mode() == "weather",
			"world.pad_accept"
		) and pad_ok
		world._unhandled_input(_key(KEY_RIGHT))
		pad_ok = _check(world_panel.sort_mode() == "intensity", "world.key_right") and pad_ok
		world._unhandled_input(_key(KEY_LEFT))
		pad_ok = _check(world_panel.sort_mode() == "weather", "world.key_left") and pad_ok
		pad_ok = _check(world._toggle_photo_mode(), "world.photo_enter") and pad_ok
		await get_tree().process_frame
		var photo_mode: String = world_panel.sort_mode()
		pad_ok = _check(
			world.photo_mode != null and world.photo_mode.is_active()
				and not world_panel.sort_button().is_visible_in_tree(),
			"world.photo_hidden"
		) and pad_ok
		world._unhandled_input(_key(KEY_RIGHT))
		pad_ok = _check(world_panel.sort_mode() == photo_mode, "world.photo_key_refused") and pad_ok
		pad_ok = _check(
			not world._dispatch_gamepad("ui_right")
				and world_panel.sort_mode() == photo_mode,
			"world.photo_pad_refused"
		) and pad_ok
		pad_ok = _check(world._toggle_photo_mode(), "world.photo_exit") and pad_ok
		await get_tree().process_frame
		pad_ok = _check(
			world_panel.sort_button().is_visible_in_tree(),
			"world.photo_restored"
		) and pad_ok
		world_panel.select_sort("heat", false)
		world._toggle_dashboard()
		world._toggle_dashboard()
		await get_tree().process_frame
		focus_ok = _check(
			world.dashboard_visible and world_panel.sort_mode() == "default",
			"focus.world_reopen_reset"
		) and focus_ok
		var checksums_after := _checksums(world.core)
		var save_after: Dictionary = world.core.world_save(save_path)
		readonly_ok = _check(checksums_before == checksums_after, "readonly.checksums") and readonly_ok
		readonly_ok = _check(
			bool(save_after.get("ok", false))
				and FileAccess.get_file_as_bytes(save_path) == bytes_before,
			"readonly.save_bytes"
		) and readonly_ok
	else:
		pad_ok = _check(false, "world.panel_present") and pad_ok
	world.queue_free()
	await get_tree().process_frame
	MenuSettings.apply_reduced_motion(reduced_before)

	var flags := {
		"day": day_ok, "weather": weather_ok, "intensity": intensity_ok,
		"effect": effect_ok, "heat": heat_ok, "tie": tie_ok,
		"default": default_ok, "export": export_ok, "focus": focus_ok,
		"pad": pad_ok, "i18n": i18n_ok, "readonly": readonly_ok,
	}
	var all_ok := _failures.is_empty()
	for key in flags.keys():
		if not bool(flags[key]):
			all_ok = false
	if all_ok:
		print(
			(
				"SEASON_SORT status=ok checks=%d day=1 weather=1 intensity=1 "
				+ "effect=1 heat=1 tie=1 default=1 export=1 focus=1 pad=1 "
				+ "i18n=1 readonly=1"
			) % _checks
		)
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("SEASON_SORT_FAIL %s" % failure)
	print(
		(
			"SEASON_SORT status=failed checks=%d day=%d weather=%d intensity=%d "
			+ "effect=%d heat=%d tie=%d default=%d export=%d focus=%d pad=%d "
			+ "i18n=%d readonly=%d"
		) % [
			_checks, _flag(day_ok), _flag(weather_ok), _flag(intensity_ok),
			_flag(effect_ok), _flag(heat_ok), _flag(tie_ok), _flag(default_ok),
			_flag(export_ok), _flag(focus_ok), _flag(pad_ok), _flag(i18n_ok),
			_flag(readonly_ok),
		]
	)
	get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0


func _forecast_rows(core, day: int, enabled: bool) -> Array:
	var rows: Array = []
	for offset in range(1, 4):
		rows.append(core.weather_sim_for_day(day + offset, SEED, enabled))
	return rows


func _forecast_payload(
	day: int, condition: String, intensity: float, speed: float, heat: float
) -> Dictionary:
	return {
		"ok": true, "enabled": true, "day": day, "season": "spring",
		"condition": condition, "intensity": intensity,
		"construction_speed": speed, "heating_demand": heat,
		"seed": SEED, "wind_x": 1.0, "wind_z": 0.0, "wind_speed": 1.0,
	}


func _ordered_days(panel) -> Array:
	var days: Array = []
	for raw_index in panel.forecast_order():
		var index := int(raw_index)
		if index < panel._forecast.size() and panel._forecast[index] is Dictionary \
				and not (panel._forecast[index] as Dictionary).is_empty():
			days.append(int((panel._forecast[index] as Dictionary).get("day", -1)))
	return days


func _ordered_conditions(panel) -> Array:
	var conditions: Array = []
	for raw_index in panel.forecast_order():
		var index := int(raw_index)
		if index < panel._forecast.size() and panel._forecast[index] is Dictionary:
			conditions.append(str((panel._forecast[index] as Dictionary).get("condition", "")))
	return conditions


func _weather_rank_monotonic(panel) -> bool:
	var rank := {"clear": 0, "rain": 1, "snow": 2}
	var previous := -1
	for condition in _ordered_conditions(panel):
		var value := int(rank.get(str(condition), 3))
		if value < previous:
			return false
		previous = value
	return true


func _export_offsets(panel) -> Array:
	var offsets: Array = []
	for row in panel.export_rows():
		offsets.append(int(str((row as Array)[1])))
	return offsets


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in ["sort", "sort_desc", "sort_text"]:
		var value := str(snapshot.get(field, ""))
		if value.length() > A11Y_NAME_LIMIT or value.contains("!base."):
			return false
	var rows: Dictionary = snapshot.get("rows", {})
	for key in rows.keys():
		var entry: Dictionary = rows[key]
		if str(entry.get("name", "")).length() > A11Y_NAME_LIMIT:
			return false
		if str(entry.get("description", "")).length() > A11Y_DESCRIPTION_LIMIT:
			return false
	var live: Dictionary = snapshot.get("live", {})
	if str(live.get("text", "")).length() > A11Y_NAME_LIMIT:
		return false
	if str(live.get("name", "")).length() > A11Y_NAME_LIMIT:
		return false
	return true


func _pseudo_text(text: String) -> String:
	var body := ""
	var i := 0
	while i < text.length():
		var ch := text.substr(i, 1)
		if ch == "{":
			var end := text.find("}", i)
			if end >= 0:
				body += text.substr(i, end - i + 1)
				i = end + 1
				continue
		body += str(PSEUDO_ACCENTS.get(ch, ch))
		i += 1
	var target := maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _key(code: int, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


func _checksums(core) -> Dictionary:
	var population: Dictionary = core.population_state()
	var economy: Dictionary = core.economy_state()
	var construction: Dictionary = core.construction_sites()
	return {
		"world": str(core.world_placement_checksum()),
		"construction": str(construction.get("checksum", "")),
		"population": str(population.get("checksum", "")),
		"economy": str(economy.get("checksum", "")),
		"utilities": str(core.utilities_checksum()),
		"services": str(core.services_checksum()),
	}
