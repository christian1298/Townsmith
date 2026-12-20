extends Control

## Headless contract for F1 Demand & capacity Copy / Export TSV.
## Covers full modeled payload (41 deterministic rows + summary header lines)
## independent of focus and payload key order, EN/DE TSV, escaping, absent /
## invalid / negative / closed fields, empty/unavailable/closed refusals,
## atomic export / overwrite / directory targets / bounds / IO failure,
## focus/pad/Ctrl+C/click actions, photo-mode hiding/refusal, a11y bounds, and
## unchanged world checksums/save bytes.

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const DemandPanel = preload("res://demand_panel.gd")

const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const A11Y_STATUS_LIMIT := 160
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const EXPECTED_COLUMNS := [
	"Section", "Metric", "Value", "Unit", "Status", "Reason", "Missing",
]
const DE_COLUMNS := [
	"Abschnitt", "Kennzahl", "Wert", "Einheit", "Status", "Grund", "Fehlend",
]

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _city() -> Dictionary:
	return {
		"ok": true, "population": 120, "housing_capacity": 100,
		"jobs": 100, "employed": 100, "unemployed": 0,
		"school_covered": 40.0, "school_capacity": 60.0,
		"qualified_share": 0.75,
	}


func _utilities() -> Dictionary:
	return {
		"ok": true, "open": true,
		"water_demand": 300.0, "water_capacity": 300.0,
		"water_served": 300.0,
		"power_demand": 45.0, "power_capacity": 300.0,
		"power_served": 45.0,
	}


func _health() -> Dictionary:
	return {
		"ok": true, "open": true, "sick": 2.0, "sick_share": 0.05,
		"health": 0.9, "absent_workers": 1,
	}


func _crime() -> Dictionary:
	return {
		"ok": true, "open": true, "rate": 0.02, "safety": 0.95,
		"tax_penalty": 0.98,
	}


func _waste() -> Dictionary:
	return {
		"ok": true, "open": true, "landfill_fill_percent": 40.0,
		"landfill_fill": 40.0, "landfill_capacity": 100.0,
		"hygiene_average": 0.9, "blocked_sites": 0,
	}


func _tourism() -> Dictionary:
	return {
		"ok": true, "open": true, "attractions": 2,
		"visitors": 30.0, "overnight": 12.0, "capacity": 20.0,
		"spend_per_day": 500.0,
	}


func _hints() -> Dictionary:
	return {
		"ok": true, "enabled": true, "available": true,
		"housing_gap": 20, "jobs_gap": 0, "housing_over": 0, "jobs_over": 0,
		"housing_cells": 12, "jobs_cells": 0, "largest": "housing",
		"state": "ok",
	}


func _reversed(source: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	var keys: Array = source.keys()
	keys.reverse()
	for key in keys:
		var value = source[key]
		if value is Dictionary:
			out[key] = _reversed(value)
		else:
			out[key] = value
	return out


func _row(rows: Array, metric: String) -> Array:
	for raw in rows:
		if raw is Array and str((raw as Array)[1]) == metric:
			return raw
	return []


func _feed(panel, city: Dictionary, utilities: Dictionary) -> void:
	panel.set_waste_state(_waste())
	panel.set_hints_state(_hints())
	panel.refresh(city, utilities, _health(), _crime(), _tourism())


func _key(code: int, ctrl: bool = false, shift: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	return event


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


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
	var abs_path := path if path.is_absolute_path() else ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs_path):
		return
	var dir := DirAccess.open(abs_path)
	if dir != null:
		dir.list_dir_begin()
		var name := dir.get_next()
		while not name.is_empty():
			if name != "." and name != "..":
				var child := abs_path.path_join(name)
				if dir.current_is_dir():
					_remove_tree(child)
				else:
					DirAccess.remove_absolute(child)
			name = dir.get_next()
		dir.list_dir_end()
	DirAccess.remove_absolute(abs_path)


func _world_checksums(core) -> Dictionary:
	return {
		"placement": str(core.world_placement_checksum()),
		"construction": str(core.construction_checksum()),
		"population": str(core.population_checksum()),
		"economy": str(core.economy_checksum()),
		"services": str(core.services_checksum()),
		"utilities": str(core.utilities_checksum()),
		"research": str(core.research_checksum()),
	}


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

	var en = WorldI18n.new("en")
	var i18n = WorldI18n.new("en")
	var panel = DemandPanel.new()
	panel.name = "DemandExportPanel"
	add_child(panel)
	panel.configure(i18n)
	var base := OS.get_user_data_dir().path_join("demand_export_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	panel.set_export_dir(base.path_join("default"))
	await get_tree().process_frame

	# --- defaults and empty refusal before any payload ----------------------
	full_ok = _check(
		panel.copy_button() != null and panel.export_button() != null
			and panel.copy_button().focus_mode == Control.FOCUS_NONE
			and panel.export_button().focus_mode == Control.FOCUS_NONE
			and not panel.actions_visible(),
		"default.actions_hidden"
	) and full_ok
	full_ok = _check(
		panel.export_filename() == "demand.tsv"
			and panel.export_path() == base.path_join("default").path_join("demand.tsv")
			and panel.export_limits() == {"rows": 1024, "bytes": 1_048_576},
		"default.path_bounds"
	) and full_ok

	# --- full fixture: 41 deterministic rows + 3 summary lines --------------
	_feed(panel, _city(), _utilities())
	await get_tree().process_frame
	full_ok = _check(panel.actions_visible(), "full.actions_visible") and full_ok
	full_ok = _check(
		not panel.copy_button().disabled and not panel.export_button().disabled
			and panel.copy_button().text == "Copy"
			and panel.export_button().text == "Export TSV",
		"full.actions_enabled"
	) and full_ok
	full_ok = _check(panel.export_columns() == EXPECTED_COLUMNS, "full.columns") and full_ok
	var rows: Array = panel.export_rows()
	full_ok = _check(rows.size() == 41, "full.row_count") and full_ok
	for raw in rows:
		full_ok = _check((raw as Array).size() == 7, "full.row_width") and full_ok
	var metrics: Array = []
	for raw in rows:
		metrics.append(str((raw as Array)[1]))
	full_ok = _check(
		metrics.slice(0, 2) == ["Housing demand", "Housing capacity"]
			and metrics.slice(2, 7) == [
				"Jobs demand", "Jobs capacity", "Jobs filled", "Unemployed",
				"Vacant jobs",
			]
			and metrics.slice(7, 13) == [
				"Water demand", "Water capacity", "Water served",
				"Power demand", "Power capacity", "Power served",
			]
			and metrics.slice(32, 41) == [
				"Hints state", "Hints enabled", "Housing hint cells",
				"Jobs hint cells", "Housing gap", "Jobs gap", "Largest gap",
				"Legend", "Why",
			],
		"full.section_order"
	) and full_ok
	var housing := _row(rows, "Housing demand")
	full_ok = _check(
		housing == ["Housing", "Housing demand", "120", "residents", "Short", "20 short", "—"],
		"full.housing_row"
	) and full_ok
	var jobs := _row(rows, "Jobs demand")
	full_ok = _check(
		jobs == ["Jobs", "Jobs demand", "100", "workers", "Balanced", "—", "—"],
		"full.jobs_row"
	) and full_ok
	var water := _row(rows, "Water demand")
	full_ok = _check(
		water == ["Utilities", "Water demand", "300", "units", "Balanced", "0 headroom", "—"],
		"full.water_row"
	) and full_ok
	var power := _row(rows, "Power demand")
	full_ok = _check(
		str(power[4]) == "Over capacity" and str(power[5]) == "255 headroom",
		"full.power_row"
	) and full_ok
	var hint_cells := _row(rows, "Housing hint cells")
	full_ok = _check(
		hint_cells == ["Demand hints", "Housing hint cells", "12", "cells", "On", "—", "—"],
		"full.hints_row"
	) and full_ok
	var largest := _row(rows, "Largest gap")
	full_ok = _check(str(largest[2]) == "Housing", "full.hints_largest") and full_ok
	var why := _row(rows, "Why")
	full_ok = _check(
		str(why[2]).contains("Why: housing 20 short")
			and str(why[2]).contains("12 spots"),
		"full.hints_why"
	) and full_ok

	var text: String = panel.export_text()
	var summary_head := (
		"# Demand & capacity — 120 residents · 100 homes · 100 jobs\n"
		+ "# Utilities — Water 300/300 · Power 45/300\n"
		+ "# Demand hints — On · housing 20 short · jobs 0 short\n"
		+ "\t".join(EXPECTED_COLUMNS) + "\n"
	)
	full_ok = _check(text.begins_with(summary_head), "full.summary_header") and full_ok
	full_ok = _check(
		text.ends_with("\n") and not text.contains("\r")
			and text.count("\n") == 3 + 1 + 41,
		"full.text_lines"
	) and full_ok
	full_ok = _check(
		text.contains(
			"Housing\tHousing demand\t120\tresidents\tShort\t20 short\t—\n"
		) and text.contains(
			"Demand hints\tHints state\tOn\t—\tOn\t—\t—\n"
		),
		"full.tsv_rows"
	) and full_ok
	# Focus and payload key order never change the export.
	panel.focus_copy()
	full_ok = _check(panel.export_text() == text, "full.independent_focus") and full_ok
	panel.set_waste_state(_reversed(_waste()))
	panel.set_hints_state(_reversed(_hints()))
	panel.refresh(
		_reversed(_city()), _reversed(_utilities()), _reversed(_health()),
		_reversed(_crime()), _reversed(_tourism())
	)
	full_ok = _check(panel.export_text() == text, "full.independent_key_order") and full_ok
	_feed(panel, _city(), _utilities())
	await get_tree().process_frame

	# --- copy seam, status, live, Ctrl+C ------------------------------------
	var copy_before: int = panel.copy_requests()
	var copied: Dictionary = panel.copy_demand()
	copy_ok = _check(panel.copy_requests() == copy_before + 1, "copy.requests") and copy_ok
	copy_ok = _check(
		bool(copied.get("ok", false))
			and str(copied.get("status", "")) == "unavailable"
			and str(copied.get("reason", "")) == "headless"
			and DisplayServer.get_name() == "headless"
			and not bool(copied.get("clipboard", true))
			and not bool(copied.get("written", true))
			and int(copied.get("rows", -1)) == 41
			and str(copied.get("text", "")) == text
			and panel.last_copied_text() == text,
		"copy.headless_recorded"
	) and copy_ok
	copy_ok = _check(
		panel.status_text() == "Clipboard unavailable; 41 demand rows recorded."
			and panel.status_text().length() <= A11Y_STATUS_LIMIT
			and panel.status_visible()
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement_kind() == "copy"
			and panel.live_region().accessibility_live == 1
			and panel.live_text().length() <= A11Y_NAME_LIMIT
			and not FileAccess.file_exists(panel.export_path()),
		"copy.status_live"
	) and copy_ok
	copy_ok = _check(
		panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == copy_before + 2,
		"copy.ctrl_c"
	) and copy_ok

	# --- atomic export, overwrite, directory/default targets, failures ------
	var target := base.path_join("out").path_join("demand.tsv")
	var export_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_demand(target)
	export_ok = _check(
		bool(exported.get("ok", false))
			and bool(exported.get("written", false))
			and str(exported.get("status", "")) == "exported"
			and int(exported.get("rows", -1)) == 41
			and int(exported.get("bytes", 0)) == text.to_utf8_buffer().size()
			and panel.export_requests() == export_before + 1,
		"export.ok"
	) and export_ok
	export_ok = _check(
		FileAccess.file_exists(target)
			and FileAccess.get_file_as_string(target) == text
			and not FileAccess.file_exists(target + ".tmp"),
		"export.atomic_content"
	) and export_ok
	export_ok = _check(
		panel.last_exported_text() == text
			and panel.last_export_path() == ProjectSettings.globalize_path(target)
			and panel.last_announcement_kind() == "export"
			and panel.status_text() == "Exported 41 demand rows to demand.tsv.",
		"export.accessors_status"
	) and export_ok
	_write_text(target, "stale")
	var overwritten: Dictionary = panel.export_demand(target)
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(target) == text
			and not FileAccess.file_exists(target + ".tmp"),
		"export.overwrite"
	) and export_ok
	var dir_target := base.path_join("dir_target")
	DirAccess.make_dir_recursive_absolute(dir_target)
	var dir_result: Dictionary = panel.export_demand(dir_target)
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and FileAccess.get_file_as_string(dir_target.path_join("demand.tsv")) == text,
		"export.dir_target"
	) and export_ok
	panel.set_export_dir(base.path_join("injected"))
	var default_export: Dictionary = panel.export_demand()
	export_ok = _check(
		bool(default_export.get("ok", false))
			and FileAccess.file_exists(base.path_join("injected").path_join("demand.tsv")),
		"export.default_path"
	) and export_ok
	var blocker := base.path_join("blocker")
	_write_text(blocker, "x")
	var failed: Dictionary = panel.export_demand(blocker.path_join("demand.tsv"))
	export_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and not bool(failed.get("written", true))
			and not FileAccess.file_exists(blocker.path_join("demand.tsv"))
			and not FileAccess.file_exists(blocker.path_join("demand.tsv.tmp"))
			and panel.status_text().begins_with("Export failed:"),
		"export.failure_cleanup"
	) and export_ok

	# --- TSV escaping --------------------------------------------------------
	escape_ok = _check(
		panel.tsv_escape("Quote \"q\"\ttab\nline\rret")
			== "\"Quote \"\"q\"\"\ttab\nline\rret\"",
		"escape.tsv_field"
	) and escape_ok
	escape_ok = _check(
		panel.format_tsv(["A", "B"], [["x\ty", "he said \"hi\""], ["l1\nl2", "z"]])
			== "A\tB\n\"x\ty\"\t\"he said \"\"hi\"\"\"\n\"l1\nl2\"\tz\n",
		"escape.tsv_table"
	) and escape_ok
	i18n.set_override_table({
		"base.ui.demand.export.metric.housing_demand": "A\tB \"q\"\nC",
	})
	panel.configure(i18n)
	_feed(panel, _city(), _utilities())
	var tricky_text: String = panel.export_text()
	var escaped_name: String = panel.tsv_escape("A\tB \"q\"\nC")
	escape_ok = _check(
		escaped_name.contains("\"\"") and tricky_text.contains("\t%s\t" % escaped_name)
			and not tricky_text.contains("!base.ui."),
		"escape.export_roundtrip"
	) and escape_ok
	i18n.set_override_table({})
	panel.configure(i18n)
	_feed(panel, _city(), _utilities())

	# --- absent / invalid / negative / closed fields -------------------------
	var bad_city := {
		"ok": true, "population": -5, "housing_capacity": NAN, "jobs": "bad",
		"employed": 10, "unemployed": 0,
	}
	panel.set_waste_state({})
	panel.set_hints_state({"ok": true, "available": false})
	panel.refresh(
		bad_city, {"ok": true, "open": false},
		{"ok": false}, {}, {}
	)
	var bad_rows: Array = panel.export_rows()
	absent_ok = _check(
		panel.actions_visible() and bad_rows.size() == 41,
		"absent.rows_kept"
	) and absent_ok
	var bad_housing := _row(bad_rows, "Housing demand")
	var bad_capacity := _row(bad_rows, "Housing capacity")
	var bad_jobs := _row(bad_rows, "Jobs capacity")
	var bad_water := _row(bad_rows, "Water demand")
	var bad_hints := _row(bad_rows, "Hints state")
	absent_ok = _check(
		str(bad_housing[2]) == "—"
			and str(bad_housing[4]) == "—"
			and str(bad_housing[6]).contains("Housing demand negative."),
		"absent.negative_reason"
	) and absent_ok
	absent_ok = _check(
		str(bad_capacity[2]) == "—"
			and str(bad_capacity[6]).contains("Housing capacity invalid."),
		"absent.non_finite_reason"
	) and absent_ok
	absent_ok = _check(
		str(bad_jobs[2]) == "—"
			and str(bad_jobs[6]).contains("Jobs capacity invalid."),
		"absent.wrong_type_reason"
	) and absent_ok
	absent_ok = _check(
		str(bad_water[2]) == "—"
			and str(bad_water[6]).contains("Water demand closed."),
		"absent.closed_reason"
	) and absent_ok
	absent_ok = _check(
		str(bad_hints[2]) == "—"
			and str(bad_hints[6]).contains("Hints state unavailable."),
		"absent.hints_unavailable"
	) and absent_ok
	absent_ok = _check(
		panel.export_text().contains("# Unavailable:"),
		"absent.summary_unavailable"
	) and absent_ok

	# --- empty / unavailable / closed refusals -------------------------------
	panel.set_waste_state({})
	panel.set_hints_state({})
	panel.refresh({}, {})
	empty_ok = _check(
		not panel.actions_visible()
			and panel.copy_button().disabled and panel.export_button().disabled
			and panel.export_rows().is_empty() and panel.export_text() == "",
		"empty.actions_hidden"
	) and empty_ok
	var empty_copy: Dictionary = panel.copy_demand()
	var empty_export: Dictionary = panel.export_demand(base.path_join("empty.tsv"))
	empty_ok = _check(
		str(empty_copy.get("status", "")) == "empty"
			and str(empty_export.get("status", "")) == "empty"
			and not bool(empty_export.get("written", true))
			and not FileAccess.file_exists(base.path_join("empty.tsv"))
			and panel.status_text() == str(en.t("base.ui.demand.export_empty")),
		"empty.refusal"
	) and empty_ok
	panel.refresh({"ok": false, "error_code": "boom"}, {"ok": false})
	var unavailable_copy: Dictionary = panel.copy_demand()
	var unavailable_export: Dictionary = panel.export_demand(
		base.path_join("unavailable.tsv"))
	empty_ok = _check(
		not panel.actions_visible()
			and str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_export.get("status", "")) == "unavailable"
			and not FileAccess.file_exists(base.path_join("unavailable.tsv")),
		"empty.unavailable_refusal"
	) and empty_ok
	_feed(panel, _city(), _utilities())
	await get_tree().process_frame
	panel.visible = false
	var hidden_copy: Dictionary = panel.copy_demand()
	var hidden_export: Dictionary = panel.export_demand(base.path_join("hidden.tsv"))
	empty_ok = _check(
		not panel.actions_visible()
			and str(hidden_copy.get("status", "")) == "closed"
			and str(hidden_copy.get("text", "x")).is_empty()
			and str(hidden_export.get("status", "")) == "closed"
			and not FileAccess.file_exists(base.path_join("hidden.tsv")),
		"empty.hidden_refusal"
	) and empty_ok
	panel.visible = true
	await get_tree().process_frame

	# --- bounds and non-destructive refusals ---------------------------------
	var keep_path := base.path_join("bounds").path_join("demand.tsv")
	DirAccess.make_dir_recursive_absolute(keep_path.get_base_dir())
	_write_text(keep_path, "keep")
	panel.set_export_bounds(5, 0)
	var too_many: Dictionary = panel.export_demand(keep_path)
	bounds_ok = _check(
		str(too_many.get("status", "")) == "too_large"
			and str(too_many.get("error", "")) == "too_large"
			and not bool(too_many.get("written", true))
			and FileAccess.get_file_as_string(keep_path) == "keep"
			and not FileAccess.file_exists(keep_path + ".tmp"),
		"bounds.rows_refusal"
	) and bounds_ok
	panel.set_export_bounds(0, 20)
	var too_big: Dictionary = panel.export_demand(keep_path)
	bounds_ok = _check(
		str(too_big.get("status", "")) == "too_large"
			and FileAccess.get_file_as_string(keep_path) == "keep",
		"bounds.bytes_refusal"
	) and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		panel.export_limits() == {"rows": 1024, "bytes": 1_048_576},
		"bounds.reset"
	) and bounds_ok
	panel.set_export_dir(base.path_join("actions"))

	# --- focus, keyboard, click, and pad ring --------------------------------
	focus_ok = _check(panel.focus_copy() and panel.focused_action() == "copy",
		"focus.copy") and focus_ok
	focus_ok = _check(
		panel.action_focus_neighbors_ok()
			and panel.copy_button().has_theme_stylebox_override("focus")
			and panel.export_button().has_theme_stylebox_override("focus")
			and panel.copy_button().focus_mode == Control.FOCUS_ALL,
		"focus.neighbors_style"
	) and focus_ok
	focus_ok = _check(
		panel.handle_key(KEY_RIGHT) and panel.focused_action() == "export"
			and panel.handle_key(KEY_LEFT) and panel.focused_action() == "copy",
		"focus.key_pair"
	) and focus_ok
	focus_ok = _check(
		panel.handle_pad("ui_right") and panel.focused_action() == "export"
			and panel.handle_pad("ui_left") and panel.focused_action() == "copy",
		"focus.pad_pair"
	) and focus_ok
	var req_copy: int = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_ENTER) and panel.copy_requests() == req_copy + 1
			and panel.handle_key(KEY_SPACE) and panel.copy_requests() == req_copy + 2
			and panel.handle_key(KEY_A) and panel.copy_requests() == req_copy + 3,
		"focus.key_activate"
	) and focus_ok
	panel.focus_copy()
	req_copy = panel.copy_requests()
	panel.copy_button().pressed.emit()
	focus_ok = _check(panel.copy_requests() == req_copy + 1, "focus.click_copy") and focus_ok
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
		"focus.pad_accept"
	) and focus_ok
	focus_ok = _check(
		panel.handle_pad("ui_up") and panel.has_row_focus()
			and panel.focused_index() == panel.rows().size() - 1,
		"focus.action_up_last_row"
	) and focus_ok
	focus_ok = _check(
		panel.handle_pad("ui_right") and panel.focused_action() == "copy",
		"focus.last_row_right_copy"
	) and focus_ok
	focus_ok = _check(
		panel.focus_first() and panel.handle_pad("ui_left")
			and panel.focused_action() == "export",
		"focus.first_row_left_export"
	) and focus_ok
	panel.focus_first()
	var row_copy_req: int = panel.copy_requests()
	focus_ok = _check(
		panel.handle_key(KEY_C, false, true)
			and panel.copy_requests() == row_copy_req + 1
			and panel.has_row_focus(),
		"focus.row_ctrl_c"
	) and focus_ok
	panel.focus_copy()
	panel.set_waste_state({})
	panel.set_hints_state({})
	panel.set_tourism_state({})
	panel.refresh({}, {})
	focus_ok = _check(
		not panel.has_action_focus() and not panel.focus_copy(),
		"focus.release_unavailable"
	) and focus_ok
	_feed(panel, _city(), _utilities())
	await get_tree().process_frame
	pad_ok = _check(
		panel.rows().size() == 11 and panel.focus_first()
			and panel.focused_index() == 0,
		"pad.row_count_first"
	) and pad_ok
	for index in range(1, 11):
		pad_ok = _check(
			panel.handle_pad("ui_down") and panel.focused_index() == index,
			"pad.row_down_%d" % index
		) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_down") and panel.focused_index() == 0,
		"pad.row_wrap_down"
	) and pad_ok
	pad_ok = _check(
		panel.handle_pad("ui_up") and panel.focused_index() == 10,
		"pad.row_wrap_up"
	) and pad_ok
	pad_ok = _check(
		panel.focus_style_present() and panel.focus_neighbors_ok(),
		"pad.row_style_neighbors"
	) and pad_ok

	# --- EN/DE TSV, labels, pseudo bounds ------------------------------------
	var en_text: String = panel.export_text()
	var en_columns: Array = panel.export_columns()
	i18n.set_locale("de")
	panel.configure(i18n)
	_feed(panel, _city(), _utilities())
	await get_tree().process_frame
	var de_text: String = panel.export_text()
	i18n_ok = _check(
		panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren"
			and panel.export_columns() == DE_COLUMNS
			and panel.export_columns() != en_columns,
		"i18n.de_labels_columns"
	) and i18n_ok
	i18n_ok = _check(
		de_text != en_text
			and de_text.begins_with(
				"# Nachfrage & Kapazität — 120 Bewohner · 100 Wohnungen · 100 Arbeitsplätze\n"
				+ "# Versorgung — Wasser 300/300 · Strom 45/300\n"
				+ "# Nachfragehinweise — An · Wohnungen 20 zu wenig · Arbeitsplätze 0 zu wenig\n"
				+ "\t".join(DE_COLUMNS) + "\n")
			and de_text.contains("Wohnungen\tWohnungsbedarf\t120\tBewohner\tKnapp\t20 zu wenig\t—\n")
			and de_text.contains("Nachfragehinweise\tHinweisstatus\tAn\t—\tAn\t—\t—\n")
			and not de_text.contains("!base.ui."),
		"i18n.de_export_text"
	) and i18n_ok
	var de_copy: Dictionary = panel.copy_demand()
	var de_copy_status := panel.status_text()
	var de_export: Dictionary = panel.export_demand(base.path_join("de.tsv"))
	i18n_ok = _check(
		bool(de_copy.get("ok", false))
			and de_copy_status.contains("Zwischenablage")
			and de_copy_status.contains("41 Nachfragezeilen")
			and de_copy_status != "Clipboard unavailable; 41 demand rows recorded."
			and bool(de_export.get("ok", false))
			and panel.status_text().contains("exportiert")
			and FileAccess.get_file_as_string(base.path_join("de.tsv")) == de_text,
		"i18n.de_status_export"
	) and i18n_ok
	var de_snapshot: Dictionary = panel.accessibility_snapshot()
	i18n_ok = _check(
		str(de_snapshot.get("copy", "")) == "Kopieren"
			and str(de_snapshot.get("export", "")) == "TSV exportieren"
			and not str(de_snapshot.get("copy_desc", "")).is_empty()
			and not str(de_snapshot.get("export_desc", "")).is_empty(),
		"i18n.de_a11y"
	) and i18n_ok
	i18n.set_locale("en")
	panel.configure(i18n)
	_feed(panel, _city(), _utilities())
	await get_tree().process_frame
	var en_table: Dictionary = WorldI18n.TABLES.get("en", {})
	var de_table: Dictionary = WorldI18n.TABLES.get("de", {})
	var keys_ok := true
	var key_count := 0
	for key in en_table.keys():
		var key_text := str(key)
		if not key_text.begins_with("base.ui.demand."):
			continue
		key_count += 1
		keys_ok = _check(
			not str(en_table.get(key, "")).is_empty()
				and not str(de_table.get(key, "")).is_empty()
				and not str(en_table.get(key, "")).begins_with("!")
				and not str(de_table.get(key, "")).begins_with("!"),
			"i18n.key_%s" % key_text
		) and keys_ok
	i18n_ok = _check(key_count >= 180, "i18n.demand_key_parity") and i18n_ok
	i18n_ok = keys_ok and i18n_ok
	var pseudo_table: Dictionary = {}
	var pseudo_templates_ok := true
	for key in en_table.keys():
		var key_text := str(key)
		if not key_text.begins_with("base.ui.demand."):
			continue
		var pseudo_template := _pseudo_text(str(en_table[key]))
		pseudo_table[key] = pseudo_template
		pseudo_templates_ok = _check(
			pseudo_template.length() <= A11Y_NAME_LIMIT,
			"i18n.pseudo_template_%s" % key_text
		) and pseudo_templates_ok
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	_feed(panel, _city(), _utilities())
	await get_tree().process_frame
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	panel.copy_demand()
	var pseudo_status := panel.status_text()
	panel.export_demand(base.path_join("pseudo.tsv"))
	i18n_ok = _check(
		pseudo_templates_ok
			and panel.copy_button().text.contains("«")
			and panel.export_button().text.contains("«")
			and str(pseudo_snapshot.get("copy", "")).contains("«")
			and str(pseudo_snapshot.get("export", "")).contains("«")
			and str(pseudo_snapshot.get("copy", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("export", "")).length() <= A11Y_NAME_LIMIT
			and str(pseudo_snapshot.get("copy_desc", "")).length() <= A11Y_DESCRIPTION_LIMIT
			and str(pseudo_snapshot.get("export_desc", "")).length() <= A11Y_DESCRIPTION_LIMIT
			and pseudo_status.length() <= A11Y_STATUS_LIMIT
			and panel.live_text().length() <= A11Y_NAME_LIMIT
			and not pseudo_status.contains("!base.ui.")
			and FileAccess.file_exists(base.path_join("pseudo.tsv")),
		"i18n.pseudo_bounds"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	_feed(panel, _city(), _utilities())
	await get_tree().process_frame
	panel.queue_free()
	await get_tree().process_frame

	# --- real world wiring: actions, Ctrl+C, pad, photo, Esc, readonly --------
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	world.i18n.set_locale("en")
	var world_panel = world.demand_panel
	readonly_ok = _check(world_panel != null, "world.panel") and readonly_ok
	if world_panel != null:
		world_panel.set_export_dir(base.path_join("world"))
		var init_edit: Dictionary = world.core.terrain_edit_height(2026, 1000, 1000, 30)
		readonly_ok = _check(bool(init_edit.get("ok", false)), "world.init_store") and readonly_ok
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
		pad_ok = _check(
			world.dashboard_panel.visible and world_panel.is_visible_in_tree()
				and world_panel.actions_visible()
				and not world_panel.copy_button().disabled
				and not world_panel.export_button().disabled
				and world_panel.export_rows().size() == 41,
			"world.actions_visible"
		) and pad_ok
		world_panel.focus_copy()
		var world_copy_req: int = world_panel.copy_requests()
		world._unhandled_input(_key(KEY_C, true))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 1
				and world_panel.last_copied_text() == world_panel.export_text()
				and world_panel.focused_action() == "copy",
			"world.ctrl_c_copy"
		) and pad_ok
		world._unhandled_input(_key(KEY_A))
		pad_ok = _check(
			world_panel.copy_requests() == world_copy_req + 2
				and world_panel.has_action_focus(),
			"world.key_a_copy"
		) and pad_ok
		world_panel.focus_export()
		world._unhandled_input(_key(KEY_LEFT))
		pad_ok = _check(world_panel.focused_action() == "copy",
			"world.key_left_pair") and pad_ok
		world._unhandled_input(_key(KEY_RIGHT))
		pad_ok = _check(world_panel.focused_action() == "export",
			"world.key_right_pair") and pad_ok
		var world_export_req: int = world_panel.export_requests()
		world._unhandled_input(_key(KEY_SPACE))
		pad_ok = _check(
			world_panel.export_requests() == world_export_req + 1
				and FileAccess.file_exists(world_panel.export_path())
				and not world.time_paused,
			"world.space_export"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_left")
				and world_panel.focused_action() == "copy",
			"world.pad_left_pair"
		) and pad_ok
		world._unhandled_input(_key(KEY_UP))
		pad_ok = _check(
			world_panel.has_row_focus() and world_panel.focused_index() == 10,
			"world.key_action_up_row"
		) and pad_ok
		pad_ok = _check(
			world._dispatch_gamepad("ui_right")
				and world_panel.focused_action() == "copy",
			"world.pad_last_row_right_action"
		) and pad_ok
		world_panel.focus_export()
		world_export_req = world_panel.export_requests()
		pad_ok = _check(
			world._dispatch_gamepad("ui_accept")
				and world_panel.export_requests() == world_export_req + 1,
			"world.pad_accept_export"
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
		var photo_copy: Dictionary = world_panel.copy_demand()
		var photo_export: Dictionary = world_panel.export_demand(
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
		world_panel.focus_copy()
		world._unhandled_input(_key(KEY_ESCAPE))
		pad_ok = _check(not world.dashboard_visible, "world.esc_close") and pad_ok
		var closed_export: Dictionary = world_panel.export_demand(
			base.path_join("closed_world.tsv"))
		pad_ok = _check(
			not world_panel.actions_visible()
				and world_panel.copy_button().disabled
				and world_panel.export_button().disabled
				and str(closed_export.get("status", "")) == "closed"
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
	_remove_tree(base)

	var flags := {
		"copy": copy_ok,
		"export": export_ok,
		"full": full_ok,
		"escape": escape_ok,
		"absent": absent_ok,
		"empty": empty_ok,
		"bounds": bounds_ok,
		"focus": focus_ok,
		"pad": pad_ok,
		"i18n": i18n_ok,
		"readonly": readonly_ok,
	}
	var all_ok := _failures.is_empty()
	for key in flags.keys():
		if not bool(flags[key]):
			all_ok = false
	if all_ok:
		print(
			"DEMAND_EXPORT status=ok checks=%d copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		print("DEMAND_EXPORT_SMOKE status=ok")
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("DEMAND_EXPORT_FAIL %s" % failure)
		print(
			"DEMAND_EXPORT status=failed checks=%d copy=%d export=%d full=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks, int(copy_ok), int(export_ok), int(full_ok),
				int(escape_ok), int(absent_ok), int(empty_ok),
				int(bounds_ok), int(focus_ok), int(pad_ok), int(i18n_ok),
				int(readonly_ok),
			]
		)
		get_tree().quit(1)
