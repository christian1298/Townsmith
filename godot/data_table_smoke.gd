extends Node

## Headless contract for the Ctrl+T overlay data table (docs/100 B-52,
## docs/101, docs/102, docs/57 §5.16).
##
## Boots the real `world_placement.tscn`, builds a real fixture city (road,
## Cottage, Workshop, water/power/school coverage), and drives the real panel:
##   - empty state: no rows, localized empty line, Copy/Export disabled, Close
##     focused, copy/export refused honestly without touching the filesystem;
##   - populated city table: Housing / Jobs / Utilities (plus Fire when open);
##   - populated service table: summary rows and coverage sites with served
##     counts, opened for the active service overlay via Ctrl+T;
##   - header navigation: arrows move rows/columns and announce the column
##     header plus row label and value; a11y names/descriptions stay bounded;
##   - copy: Tab reaches Copy, Enter copies TSV with header and rows; headless
##     reports an unavailable clipboard status without claiming a write;
##   - export: keyboard/D-pad reaches Export TSV and activates it; writes an
##     atomic deterministic `data_table_<overlay>.tsv` under the injected
##     export directory with quoted TSV escaping, visible header, `\n` newlines,
##     trailing newline, bounded size, empty refusal, and overwrite safety;
##   - active city/service/traffic/zones tables export matching headers;
##   - EN/DE labels, headers, status copy, and bounded a11y differ with no raw
##     keys;
##   - 150% UI scale keeps the panel inside the logical viewport;
##   - no store checksum or deterministic terrain render checksum changes.
##
## Run with `--headless`; prints exactly:
##   DATA_TABLE status=ok checks=<n> empty=1 rows=1 nav=1 copy=1 pad=1 i18n=1 bench=1
##   DATA_TABLE_EXPORT status=ok checks=<n> copy=1 export=1 header=1 escape=1 empty=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const PanelScript = preload("res://data_table_panel.gd")
const EXPORT_SMOKE_DIR := "user://data_table_smoke_exports"

var _checks := 0
var _failures: PackedStringArray = []
var _world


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
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	var panel = _world.data_table
	if not _check(panel != null, "setup.panel"):
		return _report()
	if not _check(_world.data_table_state() is Dictionary, "setup.state"):
		return _report()
	_remove_dir(EXPORT_SMOKE_DIR)
	var default_export: String = panel.export_path("service")
	_check(default_export == "user://exports/data_table_service.tsv", "export.default_path")
	_check(ProjectSettings.globalize_path(default_export).is_absolute_path(), "export.default_abs")
	panel.set_export_dir(EXPORT_SMOKE_DIR)
	var bare_panel = PanelScript.new()
	var unavailable: Dictionary = bare_panel.export_table()
	_check(
		not bool(unavailable.get("ok", true))
		and str(unavailable.get("status", "")) == "unavailable"
		and str(unavailable.get("path", "x")).is_empty(),
		"export.unavailable"
	)

	# --- empty state -------------------------------------------------------
	_check(panel.open({}, "city"), "empty.open")
	_check(panel.is_open(), "empty.is_open")
	_check(panel.row_count() == 0, "empty.rows")
	_check(panel.empty_visible() and not panel.grid_visible(), "empty.visible")
	var empty_text: String = panel.empty_text()
	_check(not empty_text.is_empty() and not empty_text.contains("!base."), "empty.text")
	_check(panel.copy_button().disabled, "empty.copy_disabled")
	_check(panel.export_button().disabled, "empty.export_disabled")
	_check(panel.close_button().has_focus(), "empty.close_focus")
	var empty_copy: Dictionary = panel.copy_table()
	_check(not bool(empty_copy.get("ok", true)) and panel.copy_requests() == 1, "empty.copy_refused")
	_check(str(empty_copy.get("status", "")) == "empty", "empty.copy_status")
	_check(panel.last_announcement_kind() == "copy", "empty.copy_announce")
	var empty_export: Dictionary = panel.export_table()
	_check(
		not bool(empty_export.get("ok", true))
		and str(empty_export.get("status", "")) == "empty"
		and not bool(empty_export.get("written", true))
		and str(empty_export.get("path", "x")).is_empty(),
		"empty.export_refused"
	)
	_check(panel.export_requests() == 1, "empty.export_requests")
	_check(not DirAccess.dir_exists_absolute(
		ProjectSettings.globalize_path(EXPORT_SMOKE_DIR)
	), "empty.export_no_dir")
	_check(panel.status_text() == "No rows to export.", "empty.export_status")
	_check(panel.last_announcement_kind() == "export", "empty.export_announce")
	var empty_live: Label = panel.live_region()
	_check(empty_live != null, "empty.live")
	if empty_live != null:
		_check(empty_live.modulate.a == 0.0, "empty.live_alpha")
		_check(empty_live.focus_mode == Control.FOCUS_NONE, "empty.live_focus")
		_check(empty_live.mouse_filter == Control.MOUSE_FILTER_IGNORE, "empty.live_mouse")
		_check(empty_live.custom_minimum_size == Vector2(1.0, 1.0), "empty.live_size")
		_check(empty_live.accessibility_live == 1, "empty.live_polite")
		_check(empty_live.text == "No rows to export.", "empty.live_text")
	_check(panel.handle_key(KEY_ESCAPE) and not panel.is_open(), "empty.esc_close")

	# --- fixture city ------------------------------------------------------
	if not _check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "fixture.road"):
		return _report()
	_world._refresh_starter_order()
	var home_index: int = _world.starter_ids.find("base:cottage")
	if not _check(home_index >= 0, "fixture.cottage_id"):
		return _report()
	_world._select_starter(home_index, false)
	_world.target_x = 169.0
	_world.target_z = 125.0
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if not _check(_world.preview_valid and _world._place_at_target(), "fixture.cottage"):
		return _report()
	var workshop_index: int = _world.starter_ids.find("base:workshop")
	if not _check(workshop_index >= 0, "fixture.workshop_id"):
		return _report()
	_world._select_starter(workshop_index, false)
	var placed := false
	for cell in [Vector2i(181, 139), Vector2i(155, 125), Vector2i(183, 153)]:
		_world.target_x = float(cell.x)
		_world.target_z = float(cell.y)
		_world.rotation_deg = 0
		_world._refresh_preview(true)
		if _world.preview_valid and _world._place_at_target():
			placed = true
			break
	if not _check(placed, "fixture.workshop"):
		return _report()
	_world._advance_construction(1000.0)
	_world._advance_construction(1000.0)
	var workshop_id := _find_job_id(_world)
	if not _check(workshop_id >= 0, "fixture.job_id"):
		return _report()
	_check(_world._select_placement(workshop_id), "fixture.select")
	_world._cycle_utility()
	_world._cycle_utility()
	_world._cycle_service()
	_world._toggle_service_coverage()
	_check(_world.service_coverage_visible, "fixture.service_overlay")
	_check(_world._active_data_table_overlay() == "service", "rows.active_service")

	var before := _checksums()

	# --- Ctrl+T opens the populated service table for the active overlay ---
	_smoke_key(KEY_T, true)
	_check(panel.is_open(), "rows.ctrl_t_open")
	_check(panel.overlay_id() == "service", "rows.overlay_service")
	_check(panel.row_count() >= 4, "rows.count")
	_check(panel.column_count() == 4, "rows.columns")
	var headers: Array = panel.header_names()
	_check(headers == ["Site", "Kind", "Radius", "Served"], "rows.headers")
	_check(panel.title_text() == "Data table", "rows.title")
	_check(panel.subtitle_text().contains("Service coverage"), "rows.subtitle")
	var served_summary := ""
	var site_rows := 0
	var served_values: Array = []
	for index in panel.row_count():
		var cells: Array = panel.row_cells(index)
		if str(cells[0]) == "Served homes":
			served_summary = str(cells[3])
		if str(cells[1]) in ["Water", "Power", "School", "Clinic", "Fire", "Police"]:
			site_rows += 1
			served_values.append(str(cells[3]))
	_check(served_summary == "1", "rows.served_summary")
	_check(site_rows >= 3, "rows.sites")
	_check(not served_values.is_empty() and served_values.has("1"), "rows.site_served")
	_check(panel.focused_row() == 0 and panel.focused_column() == 0, "rows.focus_start")

	# --- header navigation and announcements ------------------------------
	_check(panel.handle_key(KEY_RIGHT), "nav.right")
	_check(panel.focused_column() == 1, "nav.col")
	var announced: String = panel.last_announcement()
	_check(announced.contains(headers[1]), "nav.header_name")
	_check(announced.contains("Served homes"), "nav.row_label")
	_check(panel.handle_key(KEY_DOWN), "nav.down")
	_check(panel.focused_row() == 1, "nav.row")
	_check(panel.handle_key(KEY_END), "nav.end")
	_check(panel.focused_column() == panel.column_count() - 1, "nav.end_col")
	_check(panel.handle_key(KEY_HOME), "nav.home")
	_check(panel.focused_column() == 0, "nav.home_col")
	var snapshot: Dictionary = panel.accessibility_snapshot()
	var a11y_ok := not str(snapshot.get("panel", "")).is_empty() \
		and not str(snapshot.get("description", "")).is_empty() \
		and str(snapshot.get("description", "")).length() <= 160 \
		and not str(snapshot.get("hint", "")).is_empty() \
		and not str(snapshot.get("copy", "")).is_empty() \
		and not str(snapshot.get("close", "")).is_empty()
	for header in snapshot.get("headers", []):
		if str((header as Dictionary).get("name", "")).is_empty() \
				or str((header as Dictionary).get("description", "")).length() > 160:
			a11y_ok = false
	for cell in snapshot.get("cells", []):
		if str((cell as Dictionary).get("name", "")).is_empty() \
				or str((cell as Dictionary).get("description", "")).is_empty() \
				or str((cell as Dictionary).get("description", "")).length() > 160:
			a11y_ok = false
	_check(a11y_ok, "nav.a11y")

	# --- copy via Tab + Enter ---------------------------------------------
	var reached_copy := false
	for _step in 128:
		if panel.copy_button().has_focus():
			reached_copy = true
			break
		panel.handle_key(KEY_TAB)
	_check(reached_copy, "copy.tab_reach")
	var copy_before: int = panel.copy_requests()
	_check(panel.handle_key(KEY_ENTER), "copy.enter")
	var result: Dictionary = panel.last_copy_result()
	_check(panel.copy_requests() == copy_before + 1, "copy.requests")
	_check(bool(result.get("ok", false)), "copy.ok")
	_check(not bool(result.get("written", true)), "copy.headless")
	_check(
		str(result.get("status", "")) == "unavailable"
		and str(result.get("reason", "")) == "headless"
		and not bool(result.get("clipboard", true)),
		"copy.status_unavailable"
	)
	var copied: String = panel.last_copied_text()
	_check(copied == panel.table_tsv(), "copy.text_match")
	_check(copied.contains("Site\tKind\tRadius\tServed"), "copy.header_line")
	_check(copied.contains("Served homes"), "copy.rows")
	_check(panel.status_text().contains("Clipboard unavailable"), "copy.status")
	_check(panel.last_announcement_kind() == "copy", "copy.announce")
	_check(panel.handle_key(KEY_C, false, true), "copy.ctrl_c")
	_check(panel.copy_requests() == copy_before + 2, "copy.ctrl_c_count")
	_check(
		str(panel.last_copy_result().get("status", "")) == "unavailable",
		"copy.ctrl_c_status"
	)
	_check(panel.copy_button().has_focus(), "copy.focus_post")
	_check(panel.handle_key(KEY_TAB) and panel.export_button().has_focus(), "export.tab_reach")
	_check(panel.handle_key(KEY_TAB, true) and panel.copy_button().has_focus(), "export.shift_tab")

	# --- export via keyboard focus ring, atomic TSV, header, newline ------
	var service_rows_before: int = panel.row_count()
	var service_headers: Array = panel.header_names()
	var service_cells_before: Array = panel.row_cells(0)
	var export_before: int = panel.export_requests()
	_check(panel.copy_button().has_focus(), "export.copy_focus_pre")
	_check(panel.handle_key(KEY_RIGHT) and panel.export_button().has_focus(), "export.key_right")
	_check(panel.handle_key(KEY_ENTER), "export.enter")
	_check(panel.export_requests() == export_before + 1, "export.requests")
	var exported: Dictionary = panel.last_export_result()
	_check(bool(exported.get("ok", false)) and str(exported.get("status", "")) == "exported", "export.ok")
	_check(bool(exported.get("written", false)), "export.written")
	var export_abs: String = str(exported.get("path", ""))
	var expected_abs := ProjectSettings.globalize_path(
		EXPORT_SMOKE_DIR.path_join("data_table_service.tsv")
	)
	_check(export_abs == expected_abs and export_abs.is_absolute_path(), "export.path")
	_check(str(exported.get("overlay", "")) == "service", "export.overlay")
	_check(int(exported.get("rows", -1)) == service_rows_before, "export.rows")
	_check(FileAccess.file_exists(export_abs), "export.file_exists")
	var service_text: String = FileAccess.get_file_as_string(export_abs)
	_check(service_text == panel.export_text(), "export.text_match")
	_check(service_text == panel.table_tsv() + "\n", "export.table_match")
	_check(service_text.begins_with("\t".join(service_headers) + "\n"), "export.header")
	_check(service_text.ends_with("\n") and not service_text.contains("\r"), "export.newline")
	_check(service_text.count("\n") == service_rows_before + 1, "export.line_count")
	_check(service_text == panel.last_exported_text(), "export.accessor_text")
	_check(export_abs == panel.last_export_path(), "export.accessor_path")
	_check(
		int(exported.get("bytes", -1)) == service_text.to_utf8_buffer().size(),
		"export.bytes"
	)
	_check(not FileAccess.file_exists(export_abs + ".tmp"), "export.no_tmp")
	_check(
		panel.status_text().contains("Exported")
		and panel.status_text().contains("data_table_service.tsv"),
		"export.status"
	)
	_check(
		panel.last_announcement_kind() == "export"
		and panel.last_announcement().contains("Exported")
		and panel.live_region().text.length() <= 160
		and panel.live_region().accessibility_live == 1,
		"export.announce"
	)
	_check(
		panel.row_count() == service_rows_before
		and panel.row_cells(0) == service_cells_before
		and panel.header_names() == service_headers,
		"export.rows_unchanged"
	)
	var snap_export: Dictionary = panel.accessibility_snapshot()
	_check(
		not str(snap_export.get("export", "")).is_empty()
		and not str(snap_export.get("export_desc", "")).is_empty()
		and str(snap_export.get("export_desc", "")).length() <= 160
		and not str(snap_export.get("copy_desc", "")).is_empty()
		and not str(snap_export.get("close_desc", "")).is_empty(),
		"export.a11y"
	)
	_check(panel.handle_key(KEY_RIGHT) and panel.close_button().has_focus(), "export.right_close")
	_check(panel.handle_key(KEY_RIGHT) and panel.copy_button().has_focus(), "export.wrap_copy")
	_check(panel.handle_key(KEY_LEFT) and panel.close_button().has_focus(), "export.wrap_close")

	# --- TSV escaping and bounded export helpers --------------------------
	_check(panel.tsv_escape("plain") == "plain", "escape.plain")
	_check(panel.tsv_escape("a\tb") == "\"a\tb\"", "escape.tab")
	_check(panel.tsv_escape("q\"r") == "\"q\"\"r\"", "escape.quote")
	_check(panel.tsv_escape("line\nbreak") == "\"line\nbreak\"", "escape.newline")
	_check(panel.tsv_escape("cr\rhere") == "\"cr\rhere\"", "escape.cr")
	var formatted: String = panel.format_tsv(
		["H\t1", "H2"],
		[["a\tb", "q\"r"], ["line\nbreak", ""]]
	)
	_check(
		formatted == "\"H\t1\"\tH2\n\"a\tb\"\t\"q\"\"r\"\n\"line\nbreak\"\t",
		"escape.format"
	)
	var limits: Dictionary = panel.export_limits()
	_check(int(limits.get("rows", 0)) > 0 and int(limits.get("bytes", 0)) > 0, "export.limits")
	_check(panel.export_within_bounds(["A"], [["x"]]), "export.bound_ok")
	var too_many_rows: Array = []
	for _index in int(limits.get("rows", 0)) + 1:
		too_many_rows.append(["x"])
	_check(not panel.export_within_bounds(["A"], too_many_rows), "export.bound_rows")
	var huge_row: Array = [["x".repeat(int(limits.get("bytes", 0)) + 1)]]
	_check(not panel.export_within_bounds(["A"], huge_row), "export.bound_bytes")

	# --- Esc closes the modal only ----------------------------------------
	_check(panel.handle_key(KEY_ESCAPE), "esc.close")
	_check(not panel.is_open(), "esc.closed")
	_check(_world.service_coverage_visible, "esc.keeps_overlay")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "esc.no_pause")
	_check(panel.last_announcement_kind() == "close", "esc.announce")
	_check(panel.handle_key(KEY_ESCAPE) == false, "closed.ignores_key")
	_check(panel.handle_pad("ui_cancel") == false, "closed.ignores_pad")

	# --- empty export refuses without clobbering an existing file ---------
	var service_bytes_before := FileAccess.get_file_as_bytes(export_abs)
	_check(panel.open({}, "service"), "empty_service.open")
	_check(panel.row_count() == 0, "empty_service.rows")
	var refused_existing: Dictionary = panel.export_table()
	_check(
		not bool(refused_existing.get("ok", true))
		and str(refused_existing.get("status", "")) == "empty"
		and panel.status_text() == "No rows to export.",
		"empty_service.refused"
	)
	_check(
		FileAccess.file_exists(export_abs)
		and FileAccess.get_file_as_bytes(export_abs) == service_bytes_before
		and not FileAccess.file_exists(export_abs + ".tmp"),
		"empty_service.preserve"
	)
	panel.close()

	# --- city table via Ctrl+T with no active overlay ---------------------
	_world._toggle_service_coverage()
	_check(_world._active_data_table_overlay() == "city", "city.active")
	_smoke_key(KEY_T, true)
	_check(panel.is_open() and panel.overlay_id() == "city", "city.open")
	var housing_found := false
	var jobs_found := false
	var utilities_found := false
	for index in panel.row_count():
		var cells: Array = panel.row_cells(index)
		if str(cells[0]) == "Housing":
			housing_found = true
		elif str(cells[0]) == "Jobs":
			jobs_found = true
		elif str(cells[0]) == "Utilities":
			utilities_found = true
	_check(housing_found and jobs_found and utilities_found, "city.rows")
	_check(panel.header_names() == ["Metric", "Value", "Detail"], "city.headers")

	# --- pad: D-pad moves, reaches Copy, A copies, B closes --------------
	var col_before: int = panel.focused_column()
	var pad_right := InputEventJoypadButton.new()
	pad_right.button_index = JOY_BUTTON_DPAD_RIGHT
	pad_right.pressed = true
	_world._input(pad_right)
	_check(panel.focused_column() == col_before + 1, "pad.move_right")
	var reached_pad_copy := false
	for _step in 64:
		if panel.copy_button().has_focus():
			reached_pad_copy = true
			break
		var pad_down := InputEventJoypadButton.new()
		pad_down.button_index = JOY_BUTTON_DPAD_DOWN
		pad_down.pressed = true
		_world._input(pad_down)
	_check(reached_pad_copy, "pad.copy_reach")
	var pad_copy_before: int = panel.copy_requests()
	var pad_a := InputEventJoypadButton.new()
	pad_a.button_index = JOY_BUTTON_A
	pad_a.pressed = true
	_world._input(pad_a)
	_check(panel.copy_requests() == pad_copy_before + 1, "pad.copy_activate")
	var pad_right_action := InputEventJoypadButton.new()
	pad_right_action.button_index = JOY_BUTTON_DPAD_RIGHT
	pad_right_action.pressed = true
	_world._input(pad_right_action)
	_check(panel.export_button().has_focus(), "pad.export_focus")
	var pad_export_before: int = panel.export_requests()
	var pad_a_export := InputEventJoypadButton.new()
	pad_a_export.button_index = JOY_BUTTON_A
	pad_a_export.pressed = true
	_world._input(pad_a_export)
	_check(panel.export_requests() == pad_export_before + 1, "pad.export_activate")
	var pad_export_result: Dictionary = panel.last_export_result()
	var city_export_path := ProjectSettings.globalize_path(
		EXPORT_SMOKE_DIR.path_join("data_table_city.tsv")
	)
	_check(
		bool(pad_export_result.get("ok", false))
		and str(pad_export_result.get("overlay", "")) == "city"
		and str(pad_export_result.get("path", "")) == city_export_path,
		"pad.export_result"
	)
	_check(
		FileAccess.get_file_as_string(city_export_path).begins_with("Metric\tValue\tDetail\n"),
		"pad.export_header"
	)
	_check(panel.handle_pad("ui_right") and panel.close_button().has_focus(), "pad.close_focus")
	var pad_b := InputEventJoypadButton.new()
	pad_b.button_index = JOY_BUTTON_B
	pad_b.pressed = true
	_world._input(pad_b)
	_check(not panel.is_open(), "pad.close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "pad.no_pause")

	# --- active overlay modes, deterministic headers, and overwrite -------
	var city_first_text: String = FileAccess.get_file_as_string(city_export_path)
	_check(panel.open(_city_state(10), "city"), "export.city_open")
	_check(panel.header_names() == ["Metric", "Value", "Detail"], "export.city_headers")
	var city_export_one: Dictionary = panel.export_table()
	_check(
		bool(city_export_one.get("ok", false))
		and str(city_export_one.get("path", "")) == city_export_path,
		"export.city_path"
	)
	var city_text_one: String = FileAccess.get_file_as_string(city_export_path)
	_check(city_text_one != city_first_text, "export.city_overwrite_real")
	_check(city_text_one == panel.export_text(), "export.city_content")
	_check(city_text_one.begins_with("Metric\tValue\tDetail\n"), "export.city_header")
	_check(
		city_text_one.contains("Housing") and city_text_one.contains("10 residents"),
		"export.city_rows"
	)
	panel.refresh(_city_state(15), "city")
	_check(
		panel.row_cells(0)[0] == "Housing"
		and str(panel.row_cells(0)[2]).contains("15 residents"),
		"export.city_update"
	)
	var city_export_two: Dictionary = panel.export_table()
	_check(
		bool(city_export_two.get("ok", false))
		and str(city_export_two.get("path", "")) == city_export_path,
		"export.overwrite_path"
	)
	var city_text_two: String = FileAccess.get_file_as_string(city_export_path)
	_check(
		city_text_two != city_text_one and city_text_two == panel.export_text(),
		"export.overwrite_content"
	)
	_check(
		city_text_two.contains("15 residents") and not city_text_two.contains("10 residents"),
		"export.overwrite_replaced"
	)
	_check(not FileAccess.file_exists(city_export_path + ".tmp"), "export.overwrite_no_tmp")
	panel.close()

	var traffic_state := {
		"traffic": {
			"ok": true,
			"open": true,
			"roads": 7,
			"nodes": 8,
			"edges": 9,
			"components": 1,
			"connected": true,
			"total_length_m": 123.0,
		},
	}
	_check(panel.open(traffic_state, "traffic"), "export.traffic_open")
	_check(panel.overlay_id() == "traffic", "export.traffic_overlay")
	_check(panel.header_names() == ["Metric", "Value"], "export.traffic_headers")
	var traffic_export: Dictionary = panel.export_table()
	var traffic_path := ProjectSettings.globalize_path(
		EXPORT_SMOKE_DIR.path_join("data_table_traffic.tsv")
	)
	_check(
		bool(traffic_export.get("ok", false))
		and str(traffic_export.get("path", "")) == traffic_path,
		"export.traffic_path"
	)
	var traffic_text: String = FileAccess.get_file_as_string(traffic_path)
	_check(traffic_text.begins_with("Metric\tValue\n"), "export.traffic_header")
	_check(
		traffic_text == panel.export_text()
		and traffic_text.contains("Roads\t7")
		and traffic_text.contains("Connected\tYes"),
		"export.traffic_content"
	)
	panel.close()

	var zones_state := {
		"zones": {
			"ok": true,
			"counts": {
				"total": 10,
				"residential": 6,
				"commercial": 4,
			},
		},
	}
	_check(panel.open(zones_state, "zones"), "export.zones_open")
	_check(panel.overlay_id() == "zones", "export.zones_overlay")
	_check(panel.header_names() == ["Zone", "Cells", "Share"], "export.zones_headers")
	var zones_export: Dictionary = panel.export_table()
	var zones_path := ProjectSettings.globalize_path(
		EXPORT_SMOKE_DIR.path_join("data_table_zones.tsv")
	)
	_check(
		bool(zones_export.get("ok", false))
		and str(zones_export.get("path", "")) == zones_path,
		"export.zones_path"
	)
	var zones_text: String = FileAccess.get_file_as_string(zones_path)
	_check(zones_text.begins_with("Zone\tCells\tShare\n"), "export.zones_header")
	_check(
		zones_text == panel.export_text()
		and zones_text.contains("Residential") and zones_text.contains("Commercial"),
		"export.zones_content"
	)
	panel.close()

	# --- EN/DE labels, headers, statuses, and bounded a11y ---------------
	var en_title: String = panel.title_text()
	var en_empty: String = panel.empty_text()
	var en_export_label: String = panel.export_button().text
	var en_export_desc: String = str(
		panel.accessibility_snapshot().get("export_desc", "")
	)
	_world.i18n.set_locale("de")
	panel.configure(_world.i18n)
	_check(panel.open({}, "city"), "i18n.open")
	var de_title: String = panel.title_text()
	var de_empty: String = panel.empty_text()
	var de_export_label: String = panel.export_button().text
	_check(de_title != en_title and not de_title.is_empty(), "i18n.title")
	_check(de_empty != en_empty and not de_empty.is_empty(), "i18n.empty")
	_check(
		de_export_label != en_export_label
		and not de_export_label.is_empty()
		and not de_export_label.contains("!base."),
		"i18n.export_label"
	)
	_check(not de_title.contains("!base.") and not de_empty.contains("!base."), "i18n.raw")
	var de_empty_export: Dictionary = panel.export_table()
	var de_empty_export_status: String = panel.status_text()
	_check(
		not bool(de_empty_export.get("ok", true))
		and str(de_empty_export.get("status", "")) == "empty"
		and de_empty_export_status != "No rows to export."
		and not de_empty_export_status.contains("!base."),
		"i18n.export_empty"
	)
	_check(panel.handle_key(KEY_ESCAPE), "i18n.close")
	panel.open(_world.data_table_state(), "city")
	var de_headers: Array = panel.header_names()
	_check(de_headers != ["Metric", "Value", "Detail"], "i18n.headers")
	_check(str(panel.row_cells(0)[0]) != "Housing", "i18n.rows")
	var de_snapshot: Dictionary = panel.accessibility_snapshot()
	var de_a11y_ok := true
	if str(de_snapshot.get("description", "")).length() > 160:
		de_a11y_ok = false
	for key in ["copy_desc", "export", "export_desc", "close_desc"]:
		var value := str(de_snapshot.get(key, ""))
		if value.is_empty() or value.length() > 160 or value.contains("!base."):
			de_a11y_ok = false
	if str(de_snapshot.get("export", "")) == en_export_label \
			or str(de_snapshot.get("export_desc", "")) == en_export_desc:
		de_a11y_ok = false
	for cell in de_snapshot.get("cells", []):
		if str((cell as Dictionary).get("description", "")).length() > 160 \
				or str((cell as Dictionary).get("name", "")).contains("!base."):
			de_a11y_ok = false
	_check(de_a11y_ok, "i18n.a11y")
	var de_export: Dictionary = panel.export_table()
	var de_export_status: String = panel.status_text()
	_check(
		bool(de_export.get("ok", false))
		and str(de_export.get("status", "")) == "exported"
		and str(de_export.get("path", "")) == city_export_path,
		"i18n.export_ok"
	)
	_check(
		de_export_status.contains("exportiert") and not de_export_status.contains("!base."),
		"i18n.export_status"
	)
	_check(
		panel.last_announcement_kind() == "export"
		and panel.live_region().text.length() <= 160
		and not panel.live_region().text.contains("!base."),
		"i18n.export_announce"
	)
	var de_copy: Dictionary = panel.copy_table()
	var de_copy_status: String = panel.status_text()
	_check(
		bool(de_copy.get("ok", false))
		and str(de_copy.get("status", "")) == "unavailable"
		and str(de_copy.get("reason", "")) == "headless",
		"i18n.copy_status_value"
	)
	_check(
		de_copy_status.contains("Zwischenablage") and not de_copy_status.contains("!base."),
		"i18n.copy_status"
	)
	panel.close()
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)

	# --- 150% UI scale sanity --------------------------------------------
	var window := get_window()
	var original_size := window.size
	var original_scale := float(window.content_scale_factor)
	window.size = Vector2i(1280, 720)
	get_tree().root.content_scale_factor = 1.5
	await get_tree().process_frame
	await get_tree().process_frame
	panel.open(_world.data_table_state(), "service")
	await get_tree().process_frame
	await get_tree().process_frame
	var layout: Dictionary = panel.layout_snapshot()
	var panel_min: Vector2 = layout.get("panel_min", Vector2.ZERO)
	var viewport: Vector2 = layout.get("viewport", Vector2.ZERO)
	_check(panel_min.x > 0.0 and panel_min.x <= viewport.x, "scale.width")
	_check(panel_min.y <= viewport.y, "scale.height")
	_check(int(layout.get("columns", 0)) == 4, "scale.columns")
	panel.close()
	window.content_scale_factor = original_scale
	window.size = original_size
	await get_tree().process_frame

	# --- read-only checksums and deterministic render checksum -----------
	var after := _checksums()
	var readonly_ok := true
	for key in before.keys():
		if str(after.get(key, "")) != str(before.get(key, "")):
			readonly_ok = false
	_check(readonly_ok, "bench.checksums")
	var first_checksum: String = await _world._photo_render_checksum()
	var second_checksum: String = await _world._photo_render_checksum()
	_check(
		not first_checksum.is_empty() and first_checksum == second_checksum,
		"bench.checksum"
	)

	_report()


func _smoke_key(code: int, ctrl: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	_world._unhandled_input(event)


func _checksums() -> Dictionary:
	return {
		"services": str(_world.core.services_checksum()),
		"utilities": str(_world.core.utilities_checksum()),
		"placements": str(_world.core.world_placement_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"traffic": str(_world.core.traffic_state(_world.SEED).get("checksum", "")),
		"zones": str(_world.core.zone_state(_world.SEED).get("checksum", "")),
	}


func _find_job_id(world) -> int:
	var placements: Dictionary = world.core.world_placements()
	for placement in placements.get("placements", []):
		if int(placement.get("job_slots", 0)) > 0:
			return int(placement.get("id", -1))
	return -1


func _city_state(population: int) -> Dictionary:
	return {
		"city": {
			"ok": true,
			"population": population,
			"housing_capacity": 20,
			"employed": 5,
			"jobs": 10,
			"unemployed": 1,
		},
	}


func _remove_dir(path: String) -> void:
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
					_remove_dir(child)
				else:
					DirAccess.remove_absolute(child)
			name = dir.get_next()
		dir.list_dir_end()
	DirAccess.remove_absolute(abs_path)


func _report() -> void:
	_remove_dir(EXPORT_SMOKE_DIR)
	if _failures.is_empty():
		print(
			"DATA_TABLE status=ok checks=%d empty=1 rows=1 nav=1 copy=1 pad=1 i18n=1 bench=1"
			% _checks
		)
		print(
			"DATA_TABLE_EXPORT status=ok checks=%d copy=1 export=1 header=1 escape=1 empty=1 pad=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Data table smoke failed: " + ", ".join(_failures))
	print("DATA_TABLE status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
