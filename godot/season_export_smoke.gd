extends Control

## Headless contract for F1 Season & weather Copy / Export TSV.
## Covers full modeled current + three forecast rows independent of expansion
## and payload key order; localized schema and summary; TSV escaping; missing/
## invalid fields and absent forecast slots with localized reasons (never
## fabricated values); atomic export/overwrite/directory target; empty,
## unavailable, closed, oversized, and IO-failure refusals; focusable actions,
## focus/ring restoration, keyboard and pad routing; photo-mode hiding/refusal;
## EN/DE/pseudo labels and bounded a11y; and unchanged world checksums/save.

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")
const SeasonPanel = preload("res://season_panel.gd")
const Weather = preload("res://weather.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const EXPECTED_COLUMNS := [
	"Row", "Day offset", "Day", "Day of season", "Season", "Next season",
	"Progress %", "Days to next", "Condition", "Intensity %",
	"Weather affects simulation", "Construction speed %",
	"Heating demand %", "Wind direction", "Wind speed (m/s)",
	"Wind X (m/s)", "Wind Z (m/s)", "Seed", "Detail", "Missing",
]

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _forecast_rows(core, day: int, seed: int, enabled: bool) -> Array:
	var rows: Array = []
	for offset in range(1, 4):
		rows.append(core.weather_sim_for_day(day + offset, seed, enabled))
	return rows


func _reversed(source: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	var keys: Array = source.keys()
	keys.reverse()
	for key in keys:
		out[key] = source[key]
	return out


func _full_payload(core) -> Dictionary:
	var current: Dictionary = core.weather_sim_for_day(0, SEED, true)
	return {
		"current": current,
		"forecast": _forecast_rows(core, 0, SEED, true),
	}


func _row_cells(rows: Array, offset: int) -> Array:
	for raw in rows:
		if raw is Array and int(str((raw as Array)[1])) == offset:
			return raw
	return []


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var escape_ok := true
	var absent_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var core = TownsmithCore.new()
	var i18n = WorldI18n.new("en")
	var en = WorldI18n.new("en")
	var de = WorldI18n.new("de")
	var panel = SeasonPanel.new()
	panel.name = "SeasonPanelExportSmoke"
	add_child(panel)
	panel.configure(i18n)
	await get_tree().process_frame
	var base := OS.get_user_data_dir().path_join("season_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	panel.set_export_dir(base.path_join("default"))

	var fixture := _full_payload(core)
	var current: Dictionary = fixture["current"]
	var forecast: Array = fixture["forecast"]
	panel.refresh(current, forecast, true)
	await get_tree().process_frame

	# --- full modeled schema, deterministic order, summary, mapping ----------
	full_ok = _check(panel.export_columns() == EXPECTED_COLUMNS, "full.columns") and full_ok
	full_ok = _check(panel.actions_visible(), "full.actions_visible") and full_ok
	full_ok = _check(
		not panel.copy_button().disabled and not panel.export_button().disabled
			and panel.copy_button().text == "Copy"
			and panel.export_button().text == "Export TSV",
		"full.actions_enabled_labels"
	) and full_ok
	var rows: Array = panel.export_rows()
	full_ok = _check(rows.size() == 4, "full.row_count") and full_ok
	full_ok = _check(
		str((rows[0] as Array)[0]) == "Current"
			and str((rows[0] as Array)[1]) == "0"
			and str((rows[1] as Array)[0]) == "Forecast +1"
			and str((rows[1] as Array)[1]) == "1"
			and str((rows[2] as Array)[0]) == "Forecast +2"
			and str((rows[2] as Array)[1]) == "2"
			and str((rows[3] as Array)[0]) == "Forecast +3"
			and str((rows[3] as Array)[1]) == "3",
		"full.row_order"
	) and full_ok
	for row in rows:
		full_ok = _check((row as Array).size() == 20, "full.row_width") and full_ok

	var wind_vector: Vector3 = Weather.wind_for(0, SEED)
	var wind_desc: Dictionary = Weather.wind_descriptor(wind_vector)
	var expected_current := [
		"Current",
		"0",
		en.format_int(int(current.get("day", 0))),
		en.format_int(posmod(int(current.get("day", 0)), int(Weather.DAYS_PER_SEASON)) + 1),
		str(en.t("base.ui.weather.spring")),
		str(en.t("base.ui.weather.summer")),
		"0%",
		"30",
		str(en.t("base.ui.weather.rain")),
		"%s%%" % en.format_int(roundi(float(current.get("intensity", 0.0)) * 100.0)),
		str(en.t("base.ui.season.export.yes")),
		"75%",
		"100%",
		str(en.t("base.ui.weather.compass.%s" % str(wind_desc["direction"]))),
		en.format_float(clampf(float(current.get("wind_speed", 0.0)), 0.0, Weather.WIND_MAX_SPEED), 1),
		en.format_float(float(current.get("wind_x", 0.0)), 2),
		en.format_float(float(current.get("wind_z", 0.0)), 2),
		en.format_int(SEED),
		"Next: Summer in 30 days",
		"—",
	]
	full_ok = _check((rows[0] as Array) == expected_current, "full.current_values") and full_ok
	var forecast_ok := true
	for offset in range(1, 4):
		var raw: Dictionary = forecast[offset - 1]
		var row := _row_cells(rows, offset)
		var wind: Vector3 = Vector3(
			float(raw.get("wind_x", 0.0)), 0.0, float(raw.get("wind_z", 0.0))
		)
		var descriptor: Dictionary = Weather.wind_descriptor(wind)
		var day := int(raw.get("day", 0))
		var offset_in_season := posmod(day, int(Weather.DAYS_PER_SEASON))
		var expected_detail := "Day %d · intensity %s%% · %s" % [
			day,
			en.format_int(roundi(float(raw.get("intensity", 0.0)) * 100.0)),
			str(en.t("base.ui.weather.%s" % str(raw.get("condition", "")))),
		]
		forecast_ok = _check(
			str(row[2]) == en.format_int(day)
				and str(row[3]) == en.format_int(offset_in_season + 1)
				and str(row[4]) == str(en.t("base.ui.weather.%s" % str(raw.get("season", ""))))
				and str(row[6]) == "%s%%" % en.format_int(
					roundi(float(offset_in_season) / float(Weather.DAYS_PER_SEASON) * 100.0)
				)
				and str(row[7]) == en.format_int(
					int(Weather.DAYS_PER_SEASON) - offset_in_season)
				and str(row[8]) == str(en.t("base.ui.weather.%s" % str(raw.get("condition", ""))))
				and str(row[9]) == "%s%%" % en.format_int(
					roundi(float(raw.get("intensity", 0.0)) * 100.0))
				and str(row[10]) == str(en.t("base.ui.season.export.yes"))
				and str(row[11]) == "%s%%" % en.format_int(
					roundi(float(raw.get("construction_speed", 0.0)) * 100.0))
				and str(row[12]) == "%s%%" % en.format_int(
					roundi(float(raw.get("heating_demand", 0.0)) * 100.0))
				and str(row[13]) == str(en.t(
					"base.ui.weather.compass.%s" % str(descriptor["direction"])))
				and str(row[14]) == en.format_float(
					clampf(float(raw.get("wind_speed", 0.0)), 0.0, Weather.WIND_MAX_SPEED), 1)
				and str(row[15]) == en.format_float(float(raw.get("wind_x", 0.0)), 2)
				and str(row[16]) == en.format_float(float(raw.get("wind_z", 0.0)), 2)
				and str(row[18]) == expected_detail
				and str(row[19]) == "—",
			"full.forecast_row_%d" % offset
		) and forecast_ok
	full_ok = forecast_ok and full_ok
	var text_before: String = panel.export_text()
	var expected_header := "\t".join(EXPECTED_COLUMNS)
	var expected_summary := "# %s — %s · day %s · %s · %s%%" % [
		str(en.t("base.ui.season.title")),
		str(en.t("base.ui.weather.spring")),
		en.format_int(int(current.get("day", 0))),
		str(en.t("base.ui.weather.rain")),
		en.format_int(roundi(float(current.get("intensity", 0.0)) * 100.0)),
	]
	full_ok = _check(
		text_before.begins_with(expected_summary + "\n" + expected_header + "\n")
			and text_before.ends_with("\n")
			and not text_before.contains("\r"),
		"full.text_shape"
	) and full_ok
	full_ok = _check(text_before.split("\n").size() == 7, "full.text_line_count") and full_ok
	# Expansion state and payload key order do not change the export text.
	panel.toggle("forecast_1")
	full_ok = _check(panel.export_text() == text_before, "full.export_independent_expansion") and full_ok
	panel.toggle("forecast_1")
	panel.refresh(_reversed(current), forecast.map(func(item): return _reversed(item)), true)
	full_ok = _check(panel.export_text() == text_before, "full.export_independent_key_order") and full_ok
	panel.refresh(current, forecast, true)

	# Off winter fixture: enabled No and neutral modifiers, localized detail.
	var off_current: Dictionary = core.weather_sim_for_day(90, SEED, false)
	var off_forecast := _forecast_rows(core, 90, SEED, false)
	panel.refresh(off_current, off_forecast, true)
	var off_rows: Array = panel.export_rows()
	var off_row: Array = off_rows[0]
	full_ok = _check(
		str(off_row[4]) == str(en.t("base.ui.weather.winter"))
			and str(off_row[5]) == str(en.t("base.ui.weather.spring"))
			and str(off_row[10]) == str(en.t("base.ui.season.export.no"))
			and str(off_row[11]) == "100%"
			and str(off_row[12]) == "100%"
			and str((_row_cells(off_rows, 1))[18]).contains("neutral")
			and str((_row_cells(off_rows, 1))[18]).contains("off"),
		"full.off_winter_modifiers"
	) and full_ok
	panel.refresh(current, forecast, true)
	await get_tree().process_frame

	# --- TSV escaping --------------------------------------------------------
	escape_ok = _check(
		panel.tsv_escape("plain") == "plain"
			and panel.tsv_escape("a\\b") == "a\\b"
			and panel.tsv_escape("a\tb") == "\"a\tb\""
			and panel.tsv_escape("a\"b") == "\"a\"\"b\""
			and panel.tsv_escape("a\nb") == "\"a\nb\""
			and panel.tsv_escape("a\rb") == "\"a\rb\"",
		"escape.helper"
	) and escape_ok
	i18n.set_override_table({"base.ui.weather.spring": "Spr\t\"ing\"\nLine"})
	panel.configure(i18n)
	panel.refresh(current, forecast, true)
	var tricky_text: String = panel.export_text()
	escape_ok = _check(
		tricky_text.contains("\"Spr\t\"\"ing\"\"\nLine\"")
			and not tricky_text.contains("!base.ui."),
		"escape.exported_cell"
	) and escape_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(current, forecast, true)

	# --- missing optional fields, invalid values, absent/partial forecasts ---
	var missing_current: Dictionary = current.duplicate(true)
	missing_current.erase("enabled")
	missing_current["seed"] = "bad"
	missing_current["wind_x"] = "bad"
	missing_current.erase("wind_z")
	missing_current["wind_speed"] = -1.0
	panel.refresh(missing_current, forecast, true)
	var missing_rows: Array = panel.export_rows()
	var missing_row: Array = missing_rows[0]
	absent_ok = _check(panel.actions_visible(), "absent.optional_current_available") and absent_ok
	absent_ok = _check(
		str(missing_row[10]) == "—"
			and str(missing_row[13]) == "—"
			and str(missing_row[14]) == "—"
			and str(missing_row[15]) == "—"
			and str(missing_row[16]) == "—"
			and str(missing_row[17]) == "—"
			and str(missing_row[19]).contains(
				str(en.t("base.ui.season.export.missing.enabled")))
			and str(missing_row[19]).contains(
				str(en.t("base.ui.season.export.missing.seed")))
			and str(missing_row[19]).contains(
				str(en.t("base.ui.season.export.missing.wind_x")))
			and str(missing_row[19]).contains(
				str(en.t("base.ui.season.export.missing.wind_z")))
			and str(missing_row[19]).contains(
				str(en.t("base.ui.season.export.missing.wind_speed")))
			and str(missing_row[19]).contains(
				str(en.t("base.ui.season.export.missing.wind_direction"))),
		"absent.optional_current_dashes_and_reasons"
	) and absent_ok
	absent_ok = _check(
		not str(missing_row[10]).contains("No")
			and str(missing_row[14]) != "0.0",
		"absent.no_fabricated_values"
	) and absent_ok

	panel.refresh(current, [], true)
	var no_forecast_rows: Array = panel.export_rows()
	absent_ok = _check(
		no_forecast_rows.size() == 4 and panel.actions_visible(),
		"absent.missing_forecast_rows_kept"
	) and absent_ok
	for offset in range(1, 4):
		var missing_fc := _row_cells(no_forecast_rows, offset)
		absent_ok = _check(
			str(missing_fc[2]) == "—" and str(missing_fc[4]) == "—"
				and str(missing_fc[9]) == "—" and str(missing_fc[13]) == "—"
				and str(missing_fc[19]) == str(en.t(
					"base.ui.season.export.missing.forecast")),
			"absent.forecast_slot_%d" % offset
		) and absent_ok

	var partial_two: Dictionary = forecast[1].duplicate(true)
	partial_two.erase("enabled")
	partial_two["intensity"] = "bad"
	partial_two.erase("wind_x")
	partial_two["wind_speed"] = -2.0
	var partial_forecast := [
		forecast[0].duplicate(true), partial_two, {"ok": false, "reason": "closed"}
	]
	panel.refresh(current, partial_forecast, true)
	var partial_rows: Array = panel.export_rows()
	var partial_row := _row_cells(partial_rows, 2)
	var closed_row := _row_cells(partial_rows, 3)
	absent_ok = _check(
		str(partial_row[9]) == "—"
			and str(partial_row[10]) == "—"
			and str(partial_row[14]) == "—"
			and str(partial_row[15]) == "—"
			and str(partial_row[18]) == "—"
			and str(partial_row[19]).contains(
				str(en.t("base.ui.season.export.missing.intensity")))
			and str(partial_row[19]).contains(
				str(en.t("base.ui.season.export.missing.enabled")))
			and str(partial_row[19]).contains(
				str(en.t("base.ui.season.export.missing.wind_x")))
			and str(partial_row[19]).contains(
				str(en.t("base.ui.season.export.missing.wind_speed")))
			and str(partial_row[19]).contains(
				str(en.t("base.ui.season.export.missing.detail"))),
		"absent.partial_forecast_fields"
	) and absent_ok
	absent_ok = _check(
		str(closed_row[2]) == "—"
			and str(closed_row[19]) == str(en.t("base.ui.season.reason.closed")),
		"absent.closed_forecast_slot"
	) and absent_ok
	panel.refresh(current, forecast, true)
	await get_tree().process_frame

	# --- copy seam and non-mutation -----------------------------------------
	var state_before := JSON.stringify(panel.state())
	var copy_before: int = panel.copy_requests()
	var copy_result: Dictionary = panel.copy_season()
	copy_ok = _check(panel.copy_requests() == copy_before + 1, "copy.requests") and copy_ok
	copy_ok = _check(
		bool(copy_result.get("ok", false))
			and str(copy_result.get("status", "")) == "unavailable"
			and str(copy_result.get("reason", "")) == "headless"
			and DisplayServer.get_name() == "headless"
			and not bool(copy_result.get("clipboard", true))
			and not bool(copy_result.get("written", true))
			and int(copy_result.get("rows", -1)) == 4
			and str(copy_result.get("text", "")) == text_before
			and panel.last_copied_text() == text_before,
		"copy.headless_recorded"
	) and copy_ok
	copy_ok = _check(
		panel.status_text() == "Clipboard unavailable; 4 season rows recorded."
			and panel.status_visible()
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement_kind() == "copy"
			and panel.live_text().length() <= A11Y_NAME_LIMIT,
		"copy.status_live"
	) and copy_ok
	copy_ok = _check(
		panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_before + 2,
		"copy.ctrl_c"
	) and copy_ok
	copy_ok = _check(JSON.stringify(panel.state()) == state_before, "copy.state_unchanged") and copy_ok

	# --- atomic export, overwrite, directory/default targets ----------------
	var target := base.path_join("out").path_join("season.tsv")
	var export_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_season(target)
	export_ok = _check(
		bool(exported.get("ok", false))
			and bool(exported.get("written", false))
			and str(exported.get("status", "")) == "exported"
			and int(exported.get("rows", -1)) == 4
			and int(exported.get("bytes", 0)) == text_before.to_utf8_buffer().size()
			and panel.export_requests() == export_before + 1,
		"export.ok"
	) and export_ok
	export_ok = _check(
		FileAccess.file_exists(target)
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp"),
		"export.atomic_content"
	) and export_ok
	export_ok = _check(
		panel.last_exported_text() == text_before
			and panel.last_export_path() == ProjectSettings.globalize_path(target)
			and panel.last_announcement_kind() == "export"
			and panel.status_text() == "Exported 4 season rows to season.tsv.",
		"export.accessors_status"
	) and export_ok
	var junk := FileAccess.open(target, FileAccess.WRITE)
	if junk != null:
		junk.store_string("stale")
		junk.close()
	var overwritten: Dictionary = panel.export_season(target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == text_before
			and not FileAccess.file_exists(target + ".tmp"),
		"export.overwrite"
	) and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = panel.export_season(dir_target)
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and FileAccess.file_exists(dir_target.path_join("season.tsv"))
			and FileAccess.get_file_as_string(dir_target.path_join("season.tsv")) == text_before,
		"export.directory_target"
	) and export_ok
	panel.set_export_dir(base.path_join("injected"))
	export_ok = _check(
		panel.export_filename() == "season.tsv"
			and panel.export_path() == base.path_join("injected").path_join("season.tsv"),
		"export.filename_path"
	) and export_ok
	var default_export: Dictionary = panel.export_season()
	export_ok = _check(
		bool(default_export.get("ok", false))
			and FileAccess.file_exists(base.path_join("injected").path_join("season.tsv")),
		"export.default_path"
	) and export_ok
	export_ok = _check(JSON.stringify(panel.state()) == state_before, "export.state_unchanged") and export_ok

	# --- empty/unavailable/closed/invalid refusals ---------------------------
	panel.refresh({})
	empty_ok = _check(
		not panel.actions_visible()
			and panel.copy_button().disabled and panel.export_button().disabled
			and panel.export_rows().is_empty() and panel.export_text() == "",
		"empty.actions_hidden"
	) and empty_ok
	var empty_copy: Dictionary = panel.copy_season()
	var empty_export: Dictionary = panel.export_season(base.path_join("empty.tsv"))
	empty_ok = _check(
		str(empty_copy.get("status", "")) == "empty"
			and str(empty_export.get("status", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and not FileAccess.file_exists(base.path_join("empty.tsv"))
			and panel.status_text() == str(en.t("base.ui.season.export_empty")),
		"empty.refusal"
	) and empty_ok
	panel.refresh({"ok": false}, [])
	var unavailable_export: Dictionary = panel.export_season(base.path_join("unavailable.tsv"))
	empty_ok = _check(
		not panel.actions_visible()
			and str(unavailable_export.get("status", "")) == "unavailable"
			and not FileAccess.file_exists(base.path_join("unavailable.tsv")),
		"empty.unavailable_refusal"
	) and empty_ok
	panel.refresh({"ok": false, "reason": "closed"}, [])
	var closed_copy: Dictionary = panel.copy_season()
	var closed_export: Dictionary = panel.export_season(base.path_join("closed.tsv"))
	empty_ok = _check(
		not panel.actions_visible()
			and str(closed_copy.get("status", "")) == "closed"
			and str(closed_export.get("status", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and not FileAccess.file_exists(base.path_join("closed.tsv")),
		"empty.closed_refusal"
	) and empty_ok
	panel.refresh({"ok": true, "day": 0}, [])
	var invalid_copy: Dictionary = panel.copy_season()
	empty_ok = _check(
		not panel.actions_visible()
			and str(invalid_copy.get("status", "")) == "unavailable",
		"empty.invalid_refusal"
	) and empty_ok
	panel.refresh(current, forecast, true)
	await get_tree().process_frame

	# --- bounds and IO failure refusals --------------------------------------
	panel.set_export_dir(base.path_join("bounds"))
	var keep_path := base.path_join("bounds").path_join("season.tsv")
	DirAccess.make_dir_recursive_absolute(keep_path.get_base_dir())
	var keep := FileAccess.open(keep_path, FileAccess.WRITE)
	if keep != null:
		keep.store_string("keep")
		keep.close()
	panel.set_export_bounds(3, 1_048_576)
	var too_many: Dictionary = panel.export_season(keep_path)
	bounds_ok = _check(
		str(too_many.get("status", "")) == "too_large"
			and str(too_many.get("error", "")) == "too_large"
			and not bool(too_many.get("written", true))
			and FileAccess.get_file_as_string(keep_path) == "keep"
			and not FileAccess.file_exists(keep_path + ".tmp"),
		"bounds.rows_refusal_non_destructive"
	) and bounds_ok
	panel.set_export_bounds(0, 8)
	var too_big: Dictionary = panel.export_season(base.path_join("bounds").path_join("big.tsv"))
	bounds_ok = _check(
		str(too_big.get("status", "")) == "too_large"
			and not FileAccess.file_exists(base.path_join("bounds").path_join("big.tsv")),
		"bounds.bytes_refusal"
	) and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		panel.export_limits() == {"rows": 1024, "bytes": 1_048_576},
		"bounds.reset"
	) and bounds_ok
	var blocked_parent := base.path_join("blocked_parent")
	var block_file := FileAccess.open(blocked_parent, FileAccess.WRITE)
	if block_file != null:
		block_file.store_string("not a directory")
		block_file.close()
	var failed: Dictionary = panel.export_season(blocked_parent.path_join("x.tsv"))
	bounds_ok = _check(
		str(failed.get("status", "")) == "failed"
			and not str(failed.get("error", "")).is_empty()
			and not bool(failed.get("written", true))
			and not FileAccess.file_exists(blocked_parent.path_join("x.tsv")),
		"bounds.io_failure_refusal"
	) and bounds_ok
	panel.set_export_dir(base.path_join("actions"))
	await get_tree().process_frame

	# --- focus, keyboard, and pad ring ---------------------------------------
	focus_ok = _check(panel.focus_copy() and panel.focused_action() == "copy",
		"focus.copy") and focus_ok
	focus_ok = _check(
		panel.action_focus_neighbors_ok()
			and panel.copy_button().has_theme_stylebox_override("focus")
			and panel.export_button().has_theme_stylebox_override("focus"),
		"focus.neighbors_style"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_RIGHT) and panel.focused_action() == "export"
			and panel.handle_key(KEY_LEFT) and panel.focused_action() == "copy",
		"focus.key_pair_switch"
	) and focus_ok
	focus_ok = _check(
		panel.handle_pad("ui_right") and panel.focused_action() == "export"
			and panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"focus.pad_pair_switch"
	) and focus_ok
	var req_copy: int = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.copy_requests() == req_copy + 1
			and panel.handle_key(KEY_SPACE) and panel.copy_requests() == req_copy + 2
			and panel.handle_key(KEY_A) and panel.copy_requests() == req_copy + 3,
		"focus.key_activate"
	) and focus_ok
	panel.focus_export()
	var req_export: int = panel.export_requests()
	focus_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.export_requests() == req_export + 1
			and FileAccess.file_exists(panel.export_path()),
		"focus.key_export"
	) and focus_ok
	panel.focus_export()
	req_export = panel.export_requests()
	focus_ok = _check(
		panel.handle_pad("ui_accept") and panel.export_requests() == req_export + 1,
		"focus.pad_accept_export"
	) and focus_ok
	focus_ok = _check(
		panel.handle_pad("ui_up") and panel.has_row_focus() and panel.focused_index() == 7,
		"focus.action_up_to_last_row"
	) and focus_ok
	focus_ok = _check(
		panel.handle_pad("ui_right") and panel.focused_action() == "copy",
		"focus.last_row_right_to_copy"
	) and focus_ok
	focus_ok = _check(
		panel.focus_first() and panel.handle_pad("ui_left")
			and panel.focused_action() == "export",
		"focus.first_row_left_to_export"
	) and focus_ok
	focus_ok = _check(
		not panel.handle_key(KEY_ESCAPE) and not panel.handle_key(KEY_B),
		"focus.esc_b_pass_through"
	) and focus_ok
	panel.focus_copy()
	panel.refresh({})
	focus_ok = _check(
		not panel.has_action_focus() and not panel.focus_copy(),
		"focus.release_on_unavailable"
	) and focus_ok
	panel.refresh(current, forecast, true)
	await get_tree().process_frame

	# Existing row focus/expand/collapse ring stays intact.
	pad_ok = _check(
		panel.focus_first() and panel.focused_index() == 0
			and panel.rows().size() == 8,
		"pad.row_ring_first"
	) and pad_ok
	for index in range(1, 8):
		pad_ok = _check(
			panel.handle_pad("ui_down") and panel.focused_index() == index,
			"pad.row_ring_down_%d" % index
		) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_down") and panel.focused_index() == 0,
		"pad.row_ring_wrap_down"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_up") and panel.focused_index() == 7,
		"pad.row_ring_wrap_up"
	) and pad_ok
	panel.focus_first()
	for _step in range(4):
		panel.handle_pad("ui_down")
	pad_ok = _check(
		panel.focused_index() == 4 and not panel.is_expanded("forecast_1")
			and panel.handle_pad("ui_accept") and panel.is_expanded("forecast_1")
			and panel.row_detail_visible("forecast_1")
			and panel.handle_pad("ui_accept") and not panel.is_expanded("forecast_1"),
		"pad.row_accept_toggle"
	) and pad_ok
	pad_ok = _check(
		panel.focus_style_present() and panel.focus_neighbors_ok(),
		"pad.row_style_neighbors"
	) and pad_ok

	# --- EN/DE labels, summary, status, a11y, parity, pseudo bounds ----------
	var en_snapshot: Dictionary = panel.accessibility_snapshot()
	var en_copy_label := panel.copy_button().text
	var en_export_label := panel.export_button().text
	var en_columns: Array = panel.export_columns()
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(current, forecast, true)
	await get_tree().process_frame
	var de_text: String = panel.export_text()
	i18n_ok = _check(
		panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren"
			and panel.title_text() == "Jahreszeit & Wetter"
			and panel.copy_button().text != en_copy_label
			and panel.export_button().text != en_export_label,
		"i18n.de_labels"
	) and i18n_ok
	i18n_ok = _check(
		panel.export_columns() != en_columns
			and panel.export_columns()[0] == "Zeile"
			and panel.export_columns()[10] == "Wetter beeinflusst Simulation"
			and panel.export_columns()[19] == "Fehlend"
			and de_text != text_before
			and de_text.begins_with(
				"# Jahreszeit & Wetter — Frühling · Tag 0 · Regen · 66 %\n")
			and de_text.contains("\tFrühling\t")
			and not de_text.contains("!base.ui."),
		"i18n.de_export_text"
	) and i18n_ok
	var de_copy_result: Dictionary = panel.copy_season()
	var de_copy_status := panel.status_text()
	var de_export: Dictionary = panel.export_season(base.path_join("de.tsv"))
	var de_snapshot: Dictionary = panel.accessibility_snapshot()
	i18n_ok = _check(
		str(de_copy_result.get("status", "")) == "unavailable"
			and de_copy_status.contains("Zwischenablage")
			and bool(de_export.get("ok", false))
			and panel.status_text().contains("exportiert")
			and not panel.status_text().contains("!base.ui.")
			and str(de_snapshot.get("copy", "")) == "Kopieren"
			and str(de_snapshot.get("export", "")) == "TSV exportieren"
			and not str(de_snapshot.get("copy_desc", "")).is_empty()
			and not str(de_snapshot.get("export_desc", "")).is_empty()
			and str(de_snapshot.get("copy_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(de_snapshot.get("export_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(de_snapshot.get("copy_desc", "")) != str(
				en_snapshot.get("copy_desc", ""))
			and str(de_snapshot.get("export_desc", "")) != str(
				en_snapshot.get("export_desc", "")),
		"i18n.de_status_a11y"
	) and i18n_ok
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(current, forecast, true)
	await get_tree().process_frame
	i18n_ok = _check(
		panel.copy_button().text == en_copy_label
			and panel.export_button().text == en_export_label
			and panel.export_columns() == en_columns,
		"i18n.en_restore"
	) and i18n_ok
	var en_table: Dictionary = WorldI18n.TABLES.get("en", {})
	var de_table: Dictionary = WorldI18n.TABLES.get("de", {})
	var keys_ok := true
	var export_key_count := 0
	for key in en_table.keys():
		var key_text := str(key)
		if not (
			key_text.begins_with("base.ui.season.")
			or key_text.begins_with("base.ui.weather.compass.")
		):
			continue
		var raw_en := str(en_table.get(key, ""))
		var raw_de := str(de_table.get(key, ""))
		if key_text.begins_with("base.ui.season.export.column.") \
				or key_text.begins_with("base.ui.season.export.missing."):
			export_key_count += 1
		keys_ok = _check(
			not raw_en.is_empty() and not raw_de.is_empty()
				and not raw_en.begins_with("!") and not raw_de.begins_with("!"),
			"i18n.key_%s" % key_text
		) and keys_ok
	i18n_ok = _check(export_key_count >= 34, "i18n.export_keys_present") and i18n_ok
	i18n_ok = keys_ok and i18n_ok
	var pseudo_table: Dictionary = {}
	var pseudo_template_ok := true
	for key in en_table.keys():
		var key_text := str(key)
		if key_text.begins_with("base.ui.season."):
			var pseudo_template := _pseudo_text(str(en_table[key]))
			pseudo_table[key] = pseudo_template
			pseudo_template_ok = _check(
				pseudo_template.length() <= A11Y_NAME_LIMIT,
				"i18n.pseudo_template_%s" % key_text
			) and pseudo_template_ok
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(current, forecast, true)
	await get_tree().process_frame
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	var pseudo_copy: Dictionary = panel.copy_season()
	var pseudo_status := panel.status_text()
	var pseudo_export_path := base.path_join("pseudo.tsv")
	var pseudo_export: Dictionary = panel.export_season(pseudo_export_path)
	var pseudo_file := FileAccess.get_file_as_string(pseudo_export_path)
	i18n_ok = _check(
		pseudo_template_ok
			and panel.copy_button().text.contains("«")
			and panel.export_button().text.contains("«")
			and not panel.copy_button().text.contains("!base.ui.")
			and str(pseudo_snapshot.get("copy", "")).contains("«")
			and str(pseudo_snapshot.get("export", "")).contains("«")
			and str(pseudo_snapshot.get("copy", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("export", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("export_desc", "")).length()
				<= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("status", "")).length()
				<= A11Y_NAME_LIMIT,
		"i18n.pseudo_labels_a11y_bounds"
	) and i18n_ok
	i18n_ok = _check(
		pseudo_status.length() <= A11Y_STATUS_LIMIT
			and panel.live_text().length() <= A11Y_NAME_LIMIT
			and panel.last_announcement().length() <= A11Y_DESCRIPTION_LIMIT
			and not pseudo_status.contains("!base.ui.")
			and bool(pseudo_export.get("ok", false))
			and pseudo_file == panel.export_text()
			and pseudo_file == panel.last_copied_text()
			and str(pseudo_copy.get("text", "")) == pseudo_file,
		"i18n.pseudo_status_export"
	) and i18n_ok
	var pseudo_columns: Array = panel.export_columns()
	for column in pseudo_columns:
		i18n_ok = _check(
			not str(column).contains("!base.ui.")
				and str(column).length() <= A11Y_NAME_LIMIT,
			"i18n.pseudo_column_bound"
		) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(current, forecast, true)
	await get_tree().process_frame
	panel.queue_free()
	await get_tree().process_frame

	# --- real world wiring: Ctrl+C, keyboard, pad, photo, Esc, readonly ------
	var reduced_before: bool = MenuSettings.ensure_reduced_motion_loaded()
	var visuals_before: bool = MenuSettings.ensure_weather_visuals_loaded()
	var affects_before: bool = MenuSettings.ensure_weather_affects_sim_loaded()
	MenuSettings.apply_reduced_motion(true)
	MenuSettings.apply_weather_visuals(true)
	MenuSettings.apply_weather_affects_sim(true)
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var world_panel = world.season_panel
	readonly_ok = _check(world_panel != null, "world.panel") and readonly_ok
	if world_panel != null:
		world_panel.set_export_dir(base.path_join("world"))
		var init_edit: Dictionary = world.core.terrain_edit_height(SEED, 1000, 1000, 30)
		readonly_ok = _check(
			bool(init_edit.get("ok", false)), "world.init_store"
		) and readonly_ok
		var init_edit2: Dictionary = world.core.terrain_edit_height(SEED, 1008, 1008, 30)
		readonly_ok = _check(
			bool(init_edit2.get("ok", false)), "world.init_store2"
		) and readonly_ok
		world.core.weather_sim_configure(0.0, SEED, true)
		var before_checks := _world_checksums(world.core)
		var before_selected: int = world.selected_id
		var before_paused: bool = world.time_paused
		var before_rate: int = world.time_rate
		var save_path := base.path_join("world.json")
		var save_before: Dictionary = world.core.world_save(save_path)
		readonly_ok = _check(
			bool(save_before.get("ok", false)), "world.save_before"
		) and readonly_ok
		var save_bytes_before := FileAccess.get_file_as_bytes(save_path)
		world._toggle_dashboard()
		await get_tree().process_frame
		world._update_dashboard()
		await get_tree().process_frame
		readonly_ok = _check(
			world.dashboard_panel.visible and world_panel.is_visible_in_tree()
				and world_panel.actions_visible()
				and not world_panel.copy_button().disabled
				and not world_panel.export_button().disabled,
			"world.actions_visible"
		) and readonly_ok
		readonly_ok = _check(
			world_panel.row_text("weather").contains("Rain")
				and world_panel.row_text("build").contains("75%"),
			"world.real_bridge_payload"
		) and readonly_ok
		var world_text: String = world_panel.export_text()
		readonly_ok = _check(
			world_panel.export_rows().size() == 4 and world_text.ends_with("\n"),
			"world.export_model"
		) and readonly_ok
		world_panel.focus_copy()
		var world_copy_req: int = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_C, true))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1
				and world_panel.last_copied_text() == world_text
				and world_panel.focused_action() == "copy",
			"world.ctrl_c_copy"
		) and pad_ok
		world_copy_req = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_A))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1
				and world_panel.has_action_focus(),
			"world.key_a_copy"
		) and pad_ok
		world_panel.focus_export()
		world._unhandled_input(_key(KEY_LEFT))
		pad_ok = _check(
			world_panel.focused_action() == "copy",
			"world.key_left_pair"
		) and pad_ok
		world._unhandled_input(_key(KEY_RIGHT))
		pad_ok = _check(
			world_panel.focused_action() == "export",
			"world.key_right_pair"
		) and pad_ok
		var world_export_req: int = world_panel.export_requests()
		world._unhandled_input(_key(KEY_SPACE))
		pad_ok = _check(
			world_panel.export_requests() == world_export_req + 1
				and FileAccess.file_exists(world_panel.export_path())
				and not world.time_paused,
			"world.space_export"
		) and pad_ok
		world_panel.focus_export()
		world._unhandled_input(_key(KEY_ENTER))
		pad_ok = _check(
			world_panel.export_requests() == world_export_req + 2,
			"world.enter_export"
		) and pad_ok
		world_panel.focus_export()
		world_export_req = world_panel.export_requests()
		pad_ok = _check(
			world._dispatch_gamepad("ui_accept")
				and world_panel.export_requests() == world_export_req + 1,
			"world.pad_accept_export"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_left")
				and world_panel.focused_action() == "copy",
			"world.pad_left_pair"
		) and pad_ok
		world._unhandled_input(_key(KEY_UP))
		pad_ok = _check(
			world_panel.has_row_focus()
				and world_panel.focused_index() == 7,
			"world.key_action_up_row"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_right")
				and world_panel.focused_action() == "copy",
			"world.pad_last_row_right_action"
		) and pad_ok
		world_panel.focus_first()
		world._unhandled_input(_key(KEY_DOWN))
		pad_ok = _check(
			world_panel.focused_index() == 1,
			"world.key_down_row"
		) and pad_ok
		world._unhandled_input(_key(KEY_UP))
		pad_ok = _check(
			world_panel.focused_index() == 0,
			"world.key_up_row"
		) and pad_ok
		for _step in range(4):
			world._dispatch_gamepad("ui_down")
		world._unhandled_input(_key(KEY_ENTER))
		pad_ok = _check(
			world_panel.focused_index() == 4 and world_panel.is_expanded("forecast_1"),
			"world.key_enter_expand"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_accept")
				and not world_panel.is_expanded("forecast_1"),
			"world.pad_collapse_forecast"
		) and pad_ok
		# Photo mode hides/disables actions and refuses without writing.
		pad_ok = _check(world._toggle_photo_mode(), "world.photo_enter") and pad_ok
		await get_tree().process_frame
		pad_ok = _check(
			world.photo_mode != null and world.photo_mode.is_active()
				and not world_panel.actions_visible()
				and world_panel.copy_button().disabled
				and world_panel.export_button().disabled,
			"world.photo_hides_actions"
		) and pad_ok
		var photo_copy: Dictionary = world_panel.copy_season()
		var photo_export: Dictionary = world_panel.export_season(
			base.path_join("photo.tsv"))
		pad_ok = _check(
			str(photo_copy.get("status", "")) == "closed"
				and str(photo_copy.get("text", "x")).is_empty()
				and str(photo_export.get("status", "")) == "closed"
				and not bool(photo_export.get("written", true))
				and not FileAccess.file_exists(base.path_join("photo.tsv")),
			"world.photo_refuses_actions"
		) and pad_ok
		pad_ok = _check(world._toggle_photo_mode(), "world.photo_exit") and pad_ok
		await get_tree().process_frame
		pad_ok = _check(
			world_panel.actions_visible()
				and not world_panel.copy_button().disabled
				and not world_panel.export_button().disabled,
			"world.photo_restores_actions"
		) and pad_ok
		# Esc closes the dashboard unchanged; hidden actions refuse.
		world_panel.focus_copy()
		world._unhandled_input(_key(KEY_ESCAPE))
		pad_ok = _check(not world.dashboard_visible, "world.esc_close") and pad_ok
		var closed_world_export: Dictionary = world_panel.export_season(
			base.path_join("closed_world.tsv"))
		pad_ok = _check(
			not world_panel.actions_visible()
				and world_panel.copy_button().disabled
				and world_panel.export_button().disabled
				and str(closed_world_export.get("status", "")) == "closed"
				and not FileAccess.file_exists(base.path_join("closed_world.tsv")),
			"world.closed_refuses_actions"
		) and pad_ok
		await get_tree().process_frame
		readonly_ok = _check(
			_world_checksums(world.core) == before_checks
				and world.selected_id == before_selected
				and world.time_paused == before_paused
				and world.time_rate == before_rate,
			"world.readonly_checksums"
		) and readonly_ok
		var save_after: Dictionary = world.core.world_save(save_path)
		readonly_ok = _check(
			bool(save_after.get("ok", false))
				and FileAccess.get_file_as_bytes(save_path) == save_bytes_before,
			"world.readonly_save_bytes"
		) and readonly_ok
	world.queue_free()
	await get_tree().process_frame
	MenuSettings.apply_reduced_motion(reduced_before)
	MenuSettings.apply_weather_visuals(visuals_before)
	MenuSettings.apply_weather_affects_sim(affects_before)
	_remove_tree(base)
	_report(copy_ok, export_ok, full_ok, escape_ok, absent_ok, empty_ok,
		bounds_ok, focus_ok, pad_ok, i18n_ok, readonly_ok)


func _report(
	copy_ok: bool,
	export_ok: bool,
	full_ok: bool,
	escape_ok: bool,
	absent_ok: bool,
	empty_ok: bool,
	bounds_ok: bool,
	focus_ok: bool,
	pad_ok: bool,
	i18n_ok: bool,
	readonly_ok: bool
) -> void:
	var flags := {
		"copy": copy_ok, "export": export_ok, "full": full_ok,
		"escape": escape_ok, "absent": absent_ok, "empty": empty_ok,
		"bounds": bounds_ok, "focus": focus_ok, "pad": pad_ok,
		"i18n": i18n_ok, "readonly": readonly_ok,
	}
	var all_ok := true
	for value in flags.values():
		if not bool(value):
			all_ok = false
	if _failures.is_empty() and all_ok:
		print(
			(
				"SEASON_EXPORT status=ok checks=%d copy=%d export=%d full=%d "
				+ "escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d "
				+ "i18n=%d readonly=%d"
			) % [
				_checks,
				_flag(flags["copy"]), _flag(flags["export"]),
				_flag(flags["full"]), _flag(flags["escape"]),
				_flag(flags["absent"]), _flag(flags["empty"]),
				_flag(flags["bounds"]), _flag(flags["focus"]),
				_flag(flags["pad"]), _flag(flags["i18n"]),
				_flag(flags["readonly"]),
			]
		)
		print("SEASON_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("SEASON_EXPORT_FAIL %s" % failure)
	print("SEASON_EXPORT status=failed checks=%d" % _checks)
	print("SEASON_EXPORT_SMOKE status=failed")
	get_tree().quit(1)


func _flag(value: bool) -> int:
	return 1 if value else 0


func _key(code: int, ctrl: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	return event


func _world_checksums(core) -> Dictionary:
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


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := path.path_join(entry)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)
