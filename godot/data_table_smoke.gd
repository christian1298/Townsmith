extends Node

## Headless contract for the Ctrl+T overlay data table (docs/100 B-52,
## docs/101, docs/102).
##
## Boots the real `world_placement.tscn`, builds a real fixture city (road,
## Cottage, Workshop, water/power/school coverage), and drives the real panel:
##   - empty state: no rows, localized empty line, Copy disabled, Close focused;
##   - populated city table: Housing / Jobs / Utilities (plus Fire when open);
##   - populated service table: summary rows and coverage sites with served
##     counts, opened for the active service overlay via Ctrl+T;
##   - header navigation: arrows move rows/columns and announce the column
##     header plus row label and value; a11y names/descriptions stay bounded;
##   - copy: Tab reaches Copy, Enter copies TSV with header and rows; headless
##     records the result without claiming a clipboard write;
##   - pad: D-pad moves cells, reaches Copy, A activates it, B closes and does
##     not dismiss the active overlay or leak to the world;
##   - Esc closes the modal without opening pause;
##   - EN/DE labels/headers differ and never leak a raw key;
##   - 150% UI scale keeps the panel inside the logical viewport;
##   - no store checksum or deterministic terrain render checksum changes.
##
## Run with `--headless`; prints exactly:
##   DATA_TABLE status=ok checks=<n> empty=1 rows=1 nav=1 copy=1 pad=1 i18n=1 bench=1

const WorldScene = preload("res://world_placement.tscn")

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

	# --- empty state -------------------------------------------------------
	_check(panel.open({}, "city"), "empty.open")
	_check(panel.is_open(), "empty.is_open")
	_check(panel.row_count() == 0, "empty.rows")
	_check(panel.empty_visible() and not panel.grid_visible(), "empty.visible")
	var empty_text: String = panel.empty_text()
	_check(not empty_text.is_empty() and not empty_text.contains("!base."), "empty.text")
	_check(panel.copy_button().disabled, "empty.copy_disabled")
	_check(panel.close_button().has_focus(), "empty.close_focus")
	var empty_copy: Dictionary = panel.copy_table()
	_check(not bool(empty_copy.get("ok", true)) and panel.copy_requests() == 1, "empty.copy_refused")
	_check(panel.last_announcement_kind() == "copy", "empty.copy_announce")
	var live: Label = panel.live_region()
	_check(live != null, "empty.live")
	if live != null:
		_check(live.modulate.a == 0.0, "empty.live_alpha")
		_check(live.focus_mode == Control.FOCUS_NONE, "empty.live_focus")
		_check(live.mouse_filter == Control.MOUSE_FILTER_IGNORE, "empty.live_mouse")
		_check(live.custom_minimum_size == Vector2(1.0, 1.0), "empty.live_size")
		_check(live.accessibility_live == 1, "empty.live_polite")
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
	var copied: String = panel.last_copied_text()
	_check(copied.contains("Site\tKind\tRadius\tServed"), "copy.header_line")
	_check(copied.contains("Served homes"), "copy.rows")
	_check(panel.status_text().contains("Copied"), "copy.status")
	_check(panel.last_announcement_kind() == "copy", "copy.announce")
	_check(panel.handle_key(KEY_C, false, true), "copy.ctrl_c")
	_check(panel.copy_requests() == copy_before + 2, "copy.ctrl_c_count")

	# --- Esc closes the modal only ----------------------------------------
	_check(panel.handle_key(KEY_ESCAPE), "esc.close")
	_check(not panel.is_open(), "esc.closed")
	_check(_world.service_coverage_visible, "esc.keeps_overlay")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "esc.no_pause")
	_check(panel.last_announcement_kind() == "close", "esc.announce")
	_check(panel.handle_key(KEY_ESCAPE) == false, "closed.ignores_key")
	_check(panel.handle_pad("ui_cancel") == false, "closed.ignores_pad")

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
	var pad_b := InputEventJoypadButton.new()
	pad_b.button_index = JOY_BUTTON_B
	pad_b.pressed = true
	_world._input(pad_b)
	_check(not panel.is_open(), "pad.close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "pad.no_pause")

	# --- EN/DE labels, headers, and bounded a11y --------------------------
	var en_title: String = panel.title_text()
	var en_empty: String = panel.empty_text()
	_world.i18n.set_locale("de")
	panel.configure(_world.i18n)
	_check(panel.open({}, "city"), "i18n.open")
	var de_title: String = panel.title_text()
	var de_empty: String = panel.empty_text()
	_check(de_title != en_title and not de_title.is_empty(), "i18n.title")
	_check(de_empty != en_empty and not de_empty.is_empty(), "i18n.empty")
	_check(not de_title.contains("!base.") and not de_empty.contains("!base."), "i18n.raw")
	_check(panel.handle_key(KEY_ESCAPE), "i18n.close")
	panel.open(_world.data_table_state(), "city")
	var de_headers: Array = panel.header_names()
	_check(de_headers != ["Metric", "Value", "Detail"], "i18n.headers")
	_check(str(panel.row_cells(0)[0]) != "Housing", "i18n.rows")
	var de_snapshot: Dictionary = panel.accessibility_snapshot()
	var de_a11y_ok := true
	if str(de_snapshot.get("description", "")).length() > 160:
		de_a11y_ok = false
	for cell in de_snapshot.get("cells", []):
		if str((cell as Dictionary).get("description", "")).length() > 160 \
				or str((cell as Dictionary).get("name", "")).contains("!base."):
			de_a11y_ok = false
	_check(de_a11y_ok, "i18n.a11y")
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


func _report() -> void:
	if _failures.is_empty():
		print(
			"DATA_TABLE status=ok checks=%d empty=1 rows=1 nav=1 copy=1 pad=1 i18n=1 bench=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Data table smoke failed: " + ", ".join(_failures))
	print("DATA_TABLE status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
