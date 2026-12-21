extends Node

## Headless contract for the Ctrl+T overlay data table live row filter
## (docs/100 B-52, docs/101, docs/102, docs/57 §5.16).
##
## Boots the real `world_placement.tscn` and drives the real data table panel
## with deterministic states across every overlay:
##   - focusable filter LineEdit with Clear action; live matching is
##     case-insensitive and trims outer whitespace across every displayed cell
##     (including the first-column row header);
##   - filtered cursor/grid navigation, Home/End/Page keys, action ring, Up from
##     the first row / Down from the filter bar, and Tab/Shift+Tab ring;
##   - true empty dataset vs no filter matches have distinct localized copy;
##     Clear restores all rows and falls focus back to the filter field;
##   - Copy, Ctrl+C, and Export TSV use only the filtered visible rows with the
##     visible column headers and report filtered vs total counts; empty query
##     preserves the existing full-table copy/export behavior;
##   - keyboard and pad clear/navigate/activate/close, focus restore to the
##     world build strip, open resets the filter;
##   - typed keys while the filter field is focused never move the cell cursor
##     or leak into world hotkeys;
##   - EN/DE labels, no-match/empty copy, counts, and announcements differ and
##     stay bounded; pseudo-expanded a11y text stays bounded;
##   - RTL root direction still filters/clears; 64-char filter cap, bounded live
##     region, and unchanged store checksums/seeded render checksum.
##
## Prints exactly:
##   DATA_TABLE_FILTER status=ok checks=<n> match=1 nav=1 nomatch=1 empty=1 clear=1 copy=1 export=1 typed=1 pad=1 focus=1 i18n=1 bounds=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const EXPORT_SMOKE_DIR := "user://data_table_filter_smoke_exports"
const A11Y_MAX := 160
const FILTER_MAX := 64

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
	_remove_dir(EXPORT_SMOKE_DIR)
	panel.set_export_dir(EXPORT_SMOKE_DIR)
	var before := _checksums()
	var world_view_before := _world_view()

	# --- control basics + filtered state on the city overlay --------------
	_check(panel.open(_city_state(14), "city"), "city.open")
	_check(panel.total_row_count() == 2 and panel.row_count() == 2, "city.baseline_rows")
	_check(panel.filter_text() == "" and not panel.is_filter_active(), "city.filter_empty")
	_check(panel.filter_node() != null, "city.filter_node")
	var field: LineEdit = panel.filter_node()
	_check(
		field.focus_mode == Control.FOCUS_ALL
		and field.max_length == FILTER_MAX
		and not panel.filter_placeholder().is_empty(),
		"city.filter_field"
	)
	_check(panel.clear_filter_button() != null and panel.clear_filter_button().disabled,
		"city.clear_disabled")
	_check(not panel.filter_status_visible(), "city.filter_status_hidden")
	_check(panel.empty_text() == "No rows for this overlay.", "city.empty_copy")
	_check(panel.subtitle_text() == "City overview · 2 rows", "city.subtitle")
	var base_snapshot: Dictionary = panel.accessibility_snapshot()
	_check(_a11y_bounded(base_snapshot), "city.a11y_bounds")
	_check(
		not str(base_snapshot.get("filter", "")).is_empty()
		and not str(base_snapshot.get("filter_desc", "")).is_empty()
		and not str(base_snapshot.get("filter_placeholder", "")).is_empty()
		and not str(base_snapshot.get("clear", "")).is_empty()
		and not str(base_snapshot.get("clear_desc", "")).is_empty(),
		"city.filter_a11y"
	)

	# Typed live filter across cell text, case-insensitive with trimmed query.
	field.grab_focus()
	await get_tree().process_frame
	_check(panel.filter_has_focus(), "city.filter_focus_pre")
	field.text = "  HOuSiNg  "
	field.text_changed.emit(field.text)
	_check(panel.filter_text() == "  HOuSiNg  ", "match.raw_text")
	_check(panel.is_filter_active(), "match.active")
	_check(panel.row_count() == 1 and panel.total_row_count() == 2, "match.counts")
	_check(panel.row_cells(0)[0] == "Housing", "match.housing")
	_check(panel.header_names() == ["Metric", "Value", "Detail"], "match.headers")
	_check(panel.filter_status_visible()
		and panel.filter_status_text() == "Showing 1 of 2 rows", "match.status")
	_check(panel.subtitle_text() == "City overview · 1 of 2 rows", "match.subtitle")
	_check(not panel.clear_filter_button().disabled, "match.clear_enabled")
	_check(not panel.empty_visible() and panel.grid_visible(), "match.visible")
	_check(panel.last_announcement_kind() == "filter"
		and panel.last_announcement() == "Showing 1 of 2 rows.", "match.announce")
	_check(panel.filter_has_focus(), "match.focus_kept")
	# Match any displayed cell, not just the first column.
	panel.set_filter_text("10 jobs")
	_check(panel.total_row_count() == 2 and panel.row_count() == 1
		and panel.row_cells(0)[0] == "Jobs", "match.cell_value")
	# Case-insensitive trimmed match on the second row.
	panel.set_filter_text("  jObS ")
	_check(panel.row_count() == 1 and panel.row_cells(0)[0] == "Jobs", "match.case_trim")
	# Whitespace-only query behaves like empty for matching, but keeps Clear.
	panel.set_filter_text("   ")
	_check(not panel.is_filter_active(), "match.whitespace_inactive")
	_check(panel.row_count() == 2 and panel.total_row_count() == 2, "match.whitespace_rows")
	_check(panel.subtitle_text() == "City overview · 2 rows", "match.whitespace_subtitle")
	_check(not panel.filter_status_visible(), "match.whitespace_status_hidden")
	_check(not panel.clear_filter_button().disabled, "match.whitespace_clear_enabled")
	panel.set_filter_text("Housing")
	_check(panel.row_count() == 1, "match.recreate")

	# --- no-match vs true empty state --------------------------------------
	var empty_dataset = _world.data_table
	empty_dataset.close()
	_check(empty_dataset.open({}, "city"), "empty.open")
	_check(empty_dataset.total_row_count() == 0 and empty_dataset.row_count() == 0,
		"empty.rows")
	_check(empty_dataset.empty_visible() and not empty_dataset.grid_visible(), "empty.visible")
	var true_empty_text: String = empty_dataset.empty_text()
	_check(true_empty_text == "No rows for this overlay.", "empty.copy")
	_check(empty_dataset.close_button().has_focus(), "empty.close_focus")
	empty_dataset.set_filter_text("x")
	_check(empty_dataset.filter_status_visible()
		and empty_dataset.filter_status_text() == "Showing 0 of 0 rows", "empty.filter_status")
	_check(empty_dataset.empty_text() == true_empty_text, "empty.still_true_empty")
	var empty_copy: Dictionary = empty_dataset.copy_table()
	_check(str(empty_copy.get("status", "")) == "empty"
		and empty_dataset.status_text() == "No rows to copy.", "empty.copy_copy")
	var empty_export: Dictionary = empty_dataset.export_table()
	_check(str(empty_export.get("status", "")) == "empty"
		and empty_dataset.status_text() == "No rows to export.", "empty.copy_export")
	_check(empty_dataset.open(_city_state(14), "city") == false, "empty.open_guard")
	empty_dataset.close()

	_check(panel.open(_city_state(14), "city"), "nomatch.open")
	panel.set_filter_text("zzzz")
	_check(panel.total_row_count() == 2 and panel.row_count() == 0, "nomatch.counts")
	_check(panel.empty_visible() and not panel.grid_visible(), "nomatch.visible")
	var no_match_text: String = panel.empty_text()
	_check(no_match_text != true_empty_text
		and no_match_text.contains("No rows match")
		and not no_match_text.contains("!base."), "nomatch.copy")
	_check(panel.subtitle_text() == "City overview · 0 of 2 rows", "nomatch.subtitle")
	_check(panel.filter_status_visible()
		and panel.filter_status_text() == "Showing 0 of 2 rows", "nomatch.status")
	_check(panel.copy_button().disabled and panel.export_button().disabled,
		"nomatch.buttons_disabled")
	_check(panel.filter_has_focus(), "nomatch.focus_filter")
	_check(panel.last_announcement_kind() == "filter"
		and panel.last_announcement() == "No rows match. Showing 0 of 2 rows.",
		"nomatch.announce")
	var no_match_copy: Dictionary = panel.copy_table()
	_check(not bool(no_match_copy.get("ok", true))
		and str(no_match_copy.get("status", "")) == "empty"
		and int(no_match_copy.get("rows", -1)) == 0
		and int(no_match_copy.get("total_rows", -1)) == 2
		and bool(no_match_copy.get("filtered", false))
		and panel.status_text() == "No matching rows to copy.", "nomatch.copy_copy")
	var no_match_export: Dictionary = panel.export_table()
	_check(not bool(no_match_export.get("ok", true))
		and str(no_match_export.get("status", "")) == "empty"
		and panel.status_text() == "No matching rows to export.", "nomatch.copy_export")
	_check(not DirAccess.dir_exists_absolute(
		ProjectSettings.globalize_path(EXPORT_SMOKE_DIR)), "nomatch.no_export_dir")

	# --- Clear / focus fallback / caps -------------------------------------
	panel.clear_filter_button().grab_focus()
	await get_tree().process_frame
	_check(panel.clear_has_focus(), "clear.focus_pre")
	_check(panel.handle_key(KEY_ENTER), "clear.enter")
	_check(panel.filter_text() == "" and not panel.is_filter_active(), "clear.text")
	_check(panel.row_count() == 2 and panel.total_row_count() == 2, "clear.rows")
	_check(panel.subtitle_text() == "City overview · 2 rows", "clear.subtitle")
	_check(not panel.filter_status_visible(), "clear.status_hidden")
	_check(panel.clear_filter_button().disabled, "clear.disabled_again")
	_check(panel.filter_has_focus(), "clear.focus_fallback")
	_check(panel.last_announcement_kind() == "filter"
		and panel.last_announcement() == "Showing all 2 rows.", "clear.announce")
	_check(panel.empty_text() == "No rows for this overlay.", "clear.empty_copy")
	var long_query := "Q".repeat(200)
	panel.set_filter_text(long_query)
	_check(panel.filter_text().length() == FILTER_MAX, "caps.filter_text_len")
	_check(panel.filter_node().text.length() <= FILTER_MAX, "caps.field_len")
	_check(panel.row_count() == 0, "caps.no_match")
	panel.clear_filter(true)
	_check(panel.row_count() == 2 and panel.filter_text() == "", "caps.clear")
	panel.close()

	# --- combined grid navigation on filtered rows -------------------------
	_check(panel.open(_service_state(), "service"), "nav.open")
	_check(panel.total_row_count() == 6 and panel.row_count() == 6, "nav.baseline")
	panel.set_filter_text("homes")
	_check(panel.row_count() == 3 and panel.total_row_count() == 6, "nav.filtered_rows")
	_check(panel.focused_row() == 0 and panel.focused_column() == 0, "nav.start")
	_check(panel.handle_key(KEY_RIGHT) and panel.focused_column() == 1, "nav.right")
	_check(panel.handle_key(KEY_DOWN) and panel.focused_row() == 1, "nav.down")
	_check(panel.last_announcement().contains("Kind")
		and panel.last_announcement().contains("Unserved homes"), "nav.announce")
	_check(panel.handle_key(KEY_DOWN) and panel.focused_row() == 2, "nav.down2")
	_check(panel.handle_key(KEY_HOME) and panel.focused_column() == 0, "nav.home_col")
	_check(panel.handle_key(KEY_PAGEUP) and panel.focused_row() == 0, "nav.pageup_clamp")
	_check(panel.handle_key(KEY_PAGEDOWN) and panel.focused_row() == 2, "nav.pagedown_clamp")
	_check(panel.handle_key(KEY_END)
		and panel.focused_column() == panel.column_count() - 1, "nav.end_col")
	_check(panel.handle_key(KEY_HOME) and panel.focused_column() == 0, "nav.home_again")
	var filtered_snap: Dictionary = panel.accessibility_snapshot()
	_check((filtered_snap.get("cells", []) as Array).size() == 12, "nav.cell_count")
	var rows_ok := true
	for cell in filtered_snap.get("cells", []):
		var desc := str((cell as Dictionary).get("description", ""))
		if desc.is_empty() or desc.length() > A11Y_MAX or not desc.contains("of 3"):
			rows_ok = false
	_check(rows_ok, "nav.row_indices_updated")
	_check(panel.handle_key(KEY_DOWN) and panel.copy_button().has_focus(),
		"nav.down_to_actions")
	_check(panel.handle_key(KEY_UP) and panel.focused_row() == 2
		and panel.focused_column() == 0, "nav.up_to_grid")
	_check(panel.handle_key(KEY_UP) and panel.focused_row() == 1, "nav.up1")
	_check(panel.handle_key(KEY_UP) and panel.focused_row() == 0, "nav.up2")
	_check(panel.handle_key(KEY_UP) and panel.filter_has_focus(), "nav.up_to_filter")
	_check(panel.handle_key(KEY_DOWN) and panel.focused_row() == 0
		and panel.focused_column() == 0, "nav.down_from_filter")
	_check(panel.handle_key(KEY_UP) and panel.filter_has_focus(), "nav.filter_again")
	# While the filter field owns focus, caret keys stay unhandled.
	_check(panel.handle_key(KEY_LEFT) == false, "nav.caret_left_unhandled")
	_check(panel.handle_key(KEY_RIGHT) == false, "nav.caret_right_unhandled")
	_check(panel.handle_key(KEY_HOME) == false, "nav.caret_home_unhandled")
	_check(panel.handle_key(KEY_END) == false, "nav.caret_end_unhandled")
	_check(panel.filter_has_focus() and panel.focused_row() == 0
		and panel.focused_column() == 0, "nav.caret_no_move")
	# Tab ring includes filter, clear, cells, and actions; Shift+Tab reverses.
	panel.filter_node().grab_focus()
	await get_tree().process_frame
	_check(panel.handle_key(KEY_TAB) and panel.clear_has_focus(), "nav.tab_clear")
	_check(panel.handle_key(KEY_TAB, true) and panel.filter_has_focus(),
		"nav.shift_tab_filter")
	_check(panel.handle_key(KEY_TAB, true) and panel.close_button().has_focus(),
		"nav.shift_tab_wrap_close")
	_check(panel.handle_key(KEY_TAB) and panel.filter_has_focus(),
		"nav.tab_wrap_filter")
	_check(panel.handle_key(KEY_DOWN) and panel.focused_row() == 0
		and panel.focused_column() == 0, "nav.tab_grid_focus")
	_check(panel.handle_key(KEY_TAB, true) and panel.sort_has_focus()
		and panel.handle_key(KEY_TAB, true) and panel.clear_has_focus(),
		"nav.shift_tab_from_grid_clear")
	panel.filter_node().grab_focus()
	_check(panel.handle_key(KEY_TAB) and panel.clear_has_focus(), "nav.tab_clear_2")
	_check(panel.handle_key(KEY_ENTER), "nav.clear_enter")
	_check(panel.row_count() == 6 and panel.filter_text() == ""
		and panel.filter_has_focus(), "nav.clear_restores")
	panel.close()

	# --- Copy / Export filtered vs unfiltered ------------------------------
	_check(panel.open(_service_state(), "service"), "copy.open")
	var service_headers: Array = panel.header_names()
	var expected_header := "\t".join(service_headers)
	var full_copy: Dictionary = panel.copy_table()
	_check(bool(full_copy.get("ok", false))
		and int(full_copy.get("rows", -1)) == 6
		and int(full_copy.get("total_rows", -1)) == 6
		and not bool(full_copy.get("filtered", true))
		and panel.status_text() == "Clipboard unavailable; 6 rows recorded.",
		"copy.full_result")
	_check(panel.last_copied_text().contains("Water #1")
		and panel.last_copied_text().contains("School #3"), "copy.full_text")
	var full_export: Dictionary = panel.export_table()
	var service_path := ProjectSettings.globalize_path(
		EXPORT_SMOKE_DIR.path_join("data_table_service.tsv")
	)
	_check(bool(full_export.get("ok", false))
		and int(full_export.get("rows", -1)) == 6
		and int(full_export.get("total_rows", -1)) == 6
		and not bool(full_export.get("filtered", true))
		and str(full_export.get("path", "")) == service_path, "export.full_result")
	var full_file: String = FileAccess.get_file_as_string(service_path)
	_check(full_file == panel.export_text(), "export.full_equals_api")
	_check(full_file.begins_with(expected_header + "\n")
		and full_file.count("\n") == 7
		and full_file.contains("Water #1"), "export.full_content")
	_check(panel.status_text().contains("Exported 6 rows"), "export.full_status")

	panel.set_filter_text("homes")
	_check(panel.row_count() == 3, "copy.filtered_rows")
	var filtered_copy: Dictionary = panel.copy_table()
	_check(bool(filtered_copy.get("ok", false))
		and int(filtered_copy.get("rows", -1)) == 3
		and int(filtered_copy.get("total_rows", -1)) == 6
		and bool(filtered_copy.get("filtered", false)), "copy.filtered_result")
	var filtered_text: String = panel.last_copied_text()
	_check(filtered_text == panel.table_tsv(), "copy.filtered_table")
	_check(filtered_text.begins_with(expected_header + "\n")
		and filtered_text.count("\n") == 3
		and filtered_text.contains("Served homes")
		and filtered_text.contains("Unserved homes")
		and filtered_text.contains("No coverage homes")
		and not filtered_text.contains("Water #1"), "copy.filtered_content")
	_check(panel.status_text() == "Clipboard unavailable; 3 of 6 rows recorded.",
		"copy.filtered_status")
	var copy_requests: int = panel.copy_requests()
	_check(panel.handle_key(KEY_C, false, true), "copy.ctrl_c")
	_check(panel.copy_requests() == copy_requests + 1
		and panel.last_copy_result().get("text", "") == filtered_text
		and int(panel.last_copy_result().get("rows", -1)) == 3
		and bool(panel.last_copy_result().get("filtered", false)), "copy.ctrl_c_result")
	var filtered_export: Dictionary = panel.export_table()
	_check(bool(filtered_export.get("ok", false))
		and str(filtered_export.get("status", "")) == "exported"
		and int(filtered_export.get("rows", -1)) == 3
		and int(filtered_export.get("total_rows", -1)) == 6
		and bool(filtered_export.get("filtered", false))
		and str(filtered_export.get("path", "")) == service_path, "export.filtered_result")
	var filtered_file: String = FileAccess.get_file_as_string(service_path)
	_check(filtered_file == filtered_text + "\n", "export.filtered_text")
	_check(filtered_file.begins_with(expected_header + "\n")
		and filtered_file.count("\n") == 4
		and not filtered_file.contains("Water #1"), "export.filtered_content")
	_check(panel.status_text().contains("Exported 3 of 6 rows")
		and panel.status_text().contains("data_table_service.tsv"), "export.filtered_status")
	_check(panel.last_announcement_kind() == "export"
		and panel.last_announcement().length() <= A11Y_MAX, "export.filtered_announce")
	panel.clear_filter(true)
	_check(panel.row_count() == 6 and not panel.is_filter_active(), "copy.clear_restores")
	var restored_copy: Dictionary = panel.copy_table()
	_check(int(restored_copy.get("rows", -1)) == 6
		and not bool(restored_copy.get("filtered", true))
		and panel.last_copied_text().contains("Water #1"), "copy.restored_unfiltered")
	var restored_export: Dictionary = panel.export_table()
	_check(int(restored_export.get("rows", -1)) == 6
		and not bool(restored_export.get("filtered", true))
		and FileAccess.get_file_as_string(service_path) == full_file,
		"export.restored_unfiltered")
	# No-match export refuses without clobbering the existing file.
	var bytes_before := FileAccess.get_file_as_bytes(service_path)
	panel.set_filter_text("zzzz")
	var refused_export: Dictionary = panel.export_table()
	_check(not bool(refused_export.get("ok", true))
		and str(refused_export.get("status", "")) == "empty"
		and panel.status_text() == "No matching rows to export.", "export.nomatch_refused")
	_check(FileAccess.file_exists(service_path)
		and FileAccess.get_file_as_bytes(service_path) == bytes_before
		and not FileAccess.file_exists(service_path + ".tmp"), "export.nomatch_preserve")
	panel.close()

	# --- multi-overlay queries + reset on open ------------------------------
	_check(panel.open(_service_state(), "service"), "multi.service_open")
	panel.set_filter_text("  WATER  ")
	_check(panel.overlay_id() == "service" and panel.row_count() == 1
		and panel.row_cells(0)[0].contains("Water")
		and panel.header_names() == ["Site", "Kind", "Radius", "Served"], "multi.service_match")
	panel.close()
	_check(panel.open(_traffic_state(), "traffic"), "multi.traffic_open")
	_check(panel.filter_text() == "" and panel.row_count() == 6, "multi.open_resets")
	panel.set_filter_text("  CONNECTED  ")
	_check(panel.overlay_id() == "traffic" and panel.row_count() == 1
		and panel.row_cells(0)[0] == "Connected"
		and panel.header_names() == ["Metric", "Value"], "multi.traffic_match")
	panel.set_filter_text("  ")
	_check(panel.row_count() == 6 and not panel.is_filter_active(), "multi.traffic_trim_all")
	panel.close()
	_check(panel.open(_zones_state(), "zones"), "multi.zones_open")
	panel.set_filter_text("cOmMeRcIaL")
	_check(panel.overlay_id() == "zones" and panel.row_count() == 1
		and panel.row_cells(0)[0] == "Commercial"
		and panel.header_names() == ["Zone", "Cells", "Share"], "multi.zones_match")
	var zone_export: Dictionary = panel.export_table()
	var zone_path := ProjectSettings.globalize_path(
		EXPORT_SMOKE_DIR.path_join("data_table_zones.tsv")
	)
	var zone_text: String = FileAccess.get_file_as_string(zone_path)
	_check(bool(zone_export.get("ok", false))
		and int(zone_export.get("rows", -1)) == 1
		and zone_text.begins_with("Zone\tCells\tShare\n")
		and zone_text.contains("Commercial")
		and not zone_text.contains("Residential")
		and zone_text.count("\n") == 2, "multi.zones_export_filtered")
	panel.clear_filter(false)
	_check(panel.row_count() == 2 and panel.header_names() == ["Zone", "Cells", "Share"],
		"multi.zones_clear")
	panel.close()
	_check(panel.open(_city_state(14), "city"), "multi.city_open")
	panel.set_filter_text("  HOUSING ")
	_check(panel.overlay_id() == "city" and panel.row_count() == 1
		and panel.row_cells(0)[0] == "Housing"
		and panel.header_names() == ["Metric", "Value", "Detail"], "multi.city_match")
	panel.close()

	# --- keyboard/pad focus and clear behavior -----------------------------
	_check(panel.open(_service_state(), "service"), "pad.open")
	panel.set_filter_text("homes")
	_check(panel.focused_row() == 0 and panel.focused_column() == 0, "pad.grid_start")
	_check(panel.handle_pad("ui_right") and panel.focused_column() == 1, "pad.right")
	_check(panel.handle_pad("ui_down") and panel.focused_row() == 1, "pad.down")
	_check(panel.handle_pad("ui_left") and panel.focused_column() == 0, "pad.left")
	_check(panel.handle_pad("ui_down") and panel.focused_row() == 2, "pad.down2")
	_check(panel.handle_pad("ui_down") and panel.copy_button().has_focus(),
		"pad.down_actions")
	_check(panel.handle_pad("ui_right") and panel.export_button().has_focus(),
		"pad.action_right")
	_check(panel.handle_pad("ui_left") and panel.copy_button().has_focus(),
		"pad.action_left")
	_check(panel.handle_pad("ui_down") and panel.focused_row() == 0
		and panel.focused_column() == 0, "pad.action_down_grid")
	_check(panel.handle_pad("ui_up") and panel.filter_has_focus(), "pad.up_filter")
	_check(panel.handle_pad("ui_right") and panel.clear_has_focus(), "pad.right_clear")
	_check(panel.handle_pad("ui_left") and panel.filter_has_focus(), "pad.left_filter")
	_check(panel.handle_pad("ui_accept") and panel.focused_row() == 0
		and panel.focused_column() == 0, "pad.accept_filter_grid")
	_check(panel.handle_pad("ui_up") and panel.filter_has_focus(), "pad.filter_again")
	_check(panel.handle_pad("ui_right") and panel.clear_has_focus(), "pad.clear_again")
	_check(panel.handle_pad("ui_accept"), "pad.clear_accept")
	_check(panel.row_count() == 6 and panel.filter_text() == ""
		and panel.filter_has_focus(), "pad.clear_rows_focus")
	panel.close()

	# --- typed-key isolation + world read-only -----------------------------
	_check(panel.open(_city_state(14), "city"), "typed.open")
	panel.filter_node().grab_focus()
	await get_tree().process_frame
	_check(panel.filter_has_focus(), "typed.focus_filter")
	var world_checksums_pre := _checksums()
	var world_view_pre := _world_view()
	var panel_announce_before: int = panel.announce_count()
	panel.filter_node().text = "housing"
	panel.filter_node().text_changed.emit(panel.filter_node().text)
	_check(panel.row_count() == 1 and panel.filter_text() == "housing", "typed.filter_live")
	var announce_after_filter: int = panel.announce_count()
	_check(panel.handle_key(KEY_R) == false, "typed.key_r_unhandled")
	_check(panel.handle_key(KEY_HOME) == false, "typed.home_unhandled")
	for key in [KEY_R, KEY_B, KEY_G, KEY_U, KEY_H, KEY_1, KEY_F5]:
		var event := InputEventKey.new()
		event.physical_keycode = key
		event.pressed = true
		_world._unhandled_input(event)
		_world._input(event)
	_check(panel.is_open() and panel.filter_text() == "housing"
		and panel.row_count() == 1 and panel.filter_has_focus(), "typed.panel_kept")
	_check(panel.focused_row() == 0 and panel.focused_column() == 0, "typed.cursor_kept")
	_check(_checksums() == world_checksums_pre, "typed.world_checksums")
	_check(_world_view() == world_view_pre, "typed.world_view")
	_check(panel.announce_count() == announce_after_filter, "typed.announce_quiet")
	panel.close()

	# Open via the real Ctrl+T path, then close with pad B and restore focus.
	_check(_world._toggle_data_table(), "world.toggle_open")
	_check(panel.is_open(), "world.open")
	panel.filter_node().grab_focus()
	await get_tree().process_frame
	_check(panel.filter_has_focus(), "world.filter_focus")
	panel.set_filter_text("zzzz")
	_check(panel.row_count() == 0 or panel.total_row_count() == 0, "world.filter_no_rows")
	panel.close()
	_check(_world._toggle_data_table() and panel.is_open(), "world.reopen")
	_check(panel.filter_text() == "" and panel.row_count() == panel.total_row_count(),
		"world.reopen_reset")
	panel.filter_node().grab_focus()
	await get_tree().process_frame
	var pad_b := InputEventJoypadButton.new()
	pad_b.button_index = JOY_BUTTON_B
	pad_b.pressed = true
	_world._input(pad_b)
	_check(not panel.is_open(), "world.pad_b_close")
	await get_tree().process_frame
	_check(_world.get_viewport().gui_get_focus_owner() == _world._build_pad,
		"world.focus_restore")

	# --- EN / DE and pseudo bounds -----------------------------------------
	_check(panel.open(_service_state(), "service"), "i18n.open")
	panel.set_filter_text("10")
	var en_snapshot: Dictionary = panel.accessibility_snapshot()
	var en_placeholder: String = panel.filter_placeholder()
	var en_clear: String = panel.clear_filter_button().text
	var en_filter_name: String = str(en_snapshot.get("filter", ""))
	var en_filter_desc: String = str(en_snapshot.get("filter_desc", ""))
	var en_status: String = panel.filter_status_text()
	var en_no_match: String
	var en_copy_no_match: String
	var en_empty_text: String = panel.empty_text()
	panel.set_filter_text("zzzz")
	en_no_match = panel.empty_text()
	_check(en_no_match != en_empty_text, "i18n.en_distinct_nomatch")
	panel.copy_table()
	en_copy_no_match = panel.status_text()
	panel.set_filter_text("10")
	_check(_world.i18n.set_locale("de") == "de", "i18n.de")
	panel.configure(_world.i18n)
	_check(panel.filter_node().text == "10" and panel.row_count() == 3,
		"i18n.de_filter_preserved")
	var de_snapshot: Dictionary = panel.accessibility_snapshot()
	var de_placeholder: String = panel.filter_placeholder()
	var de_clear: String = panel.clear_filter_button().text
	var de_filter_name: String = str(de_snapshot.get("filter", ""))
	var de_filter_desc: String = str(de_snapshot.get("filter_desc", ""))
	var de_status: String = panel.filter_status_text()
	var de_no_match: String = ""
	panel.set_filter_text("zzzz")
	de_no_match = panel.empty_text()
	var de_copy: Dictionary = panel.copy_table()
	var de_copy_status: String = panel.status_text()
	var de_export: Dictionary = panel.export_table()
	var de_export_status: String = panel.status_text()
	_check(de_placeholder != en_placeholder and not de_placeholder.contains("!base."),
		"i18n.de_placeholder")
	_check(de_clear != en_clear and not de_clear.contains("!base."), "i18n.de_clear")
	_check(de_filter_name != en_filter_name and not de_filter_name.contains("!base."),
		"i18n.de_filter_name")
	_check(de_filter_desc != en_filter_desc and not de_filter_desc.contains("!base."),
		"i18n.de_filter_desc")
	_check(de_status != en_status and de_status.contains("von")
		and de_status.contains("Zeilen") and not de_status.contains("!base."),
		"i18n.de_status")
	_check(de_no_match != en_no_match and not de_no_match.contains("!base."),
		"i18n.de_no_match")
	_check(str(de_copy.get("status", "")) == "empty"
		and de_copy_status != en_copy_no_match
		and de_copy_status.contains("Zeilen") and not de_copy_status.contains("!base."),
		"i18n.de_copy_no_match")
	_check(str(de_export.get("status", "")) == "empty"
		and de_export_status != en_copy_no_match
		and de_export_status.contains("Zeilen") and not de_export_status.contains("!base."),
		"i18n.de_export_no_match")
	panel.set_filter_text("10")
	var de_filtered_export: Dictionary = panel.export_table()
	var de_export_filtered_status: String = panel.status_text()
	_check(bool(de_filtered_export.get("ok", false))
		and int(de_filtered_export.get("rows", -1)) == 3
		and int(de_filtered_export.get("total_rows", -1)) == 6
		and de_export_filtered_status.contains("exportiert")
		and de_export_filtered_status.contains("Zeilen")
		and not de_export_filtered_status.contains("!base."),
		"i18n.de_export_filtered")
	_check(_a11y_bounded(de_snapshot) and _a11y_bounded(panel.accessibility_snapshot()),
		"i18n.de_a11y_bounds")
	_check(panel.last_announcement_kind() == "export"
		and panel.live_region().text.length() <= A11Y_MAX
		and not panel.live_region().text.contains("!base."), "i18n.de_live")

	# Pseudo-expanded long text stays bounded in a11y fields.
	_check(_world.i18n.set_locale("en") == "en", "pseudo.en")
	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.data_table."):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	_world.i18n.set_override_table(pseudo_table)
	panel.configure(_world.i18n)
	panel.set_filter_text("10")
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	_check(_a11y_bounded(pseudo_snapshot), "pseudo.a11y_bounds")
	_check(panel.live_region().text.length() <= A11Y_MAX, "pseudo.live_bound")
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	panel.close()

	# --- RTL direction still filters and clears ----------------------------
	panel.apply_direction("rtl")
	_check(panel.open(_service_state(), "service"), "rtl.open")
	panel.set_filter_text("HOMES")
	panel.filter_node().grab_focus()
	await get_tree().process_frame
	_check(panel._root.layout_direction == Control.LAYOUT_DIRECTION_RTL, "rtl.root")
	_check(panel.row_count() == 3 and panel.total_row_count() == 6, "rtl.filtered_rows")
	var panel_rect: Rect2 = panel.panel_node().get_global_rect()
	var edit_rect: Rect2 = panel.filter_node().get_global_rect()
	var clear_rect: Rect2 = panel.clear_filter_button().get_global_rect()
	_check(edit_rect.size.x > 0.0 and edit_rect.position.x >= panel_rect.position.x - 0.5
		and edit_rect.end.x <= panel_rect.end.x + 0.5, "rtl.edit_bounded")
	_check(clear_rect.size.x > 0.0 and clear_rect.position.x >= panel_rect.position.x - 0.5
		and clear_rect.end.x <= panel_rect.end.x + 0.5, "rtl.clear_bounded")
	_check(panel.handle_key(KEY_TAB) and panel.clear_has_focus(), "rtl.tab_clear")
	_check(panel.handle_key(KEY_ENTER) and panel.row_count() == 6
		and panel.filter_has_focus(), "rtl.clear")
	panel.apply_direction("ltr")
	_check(panel._root.layout_direction == Control.LAYOUT_DIRECTION_LTR, "rtl.restored")
	panel.close()

	# --- final read-only checks + deterministic render checksum ------------
	_check(_checksums() == before, "readonly.checksums")
	_check(_world_view() == world_view_before, "readonly.world_view")
	var first_checksum: String = await _world._photo_render_checksum()
	var second_checksum: String = await _world._photo_render_checksum()
	_check(not first_checksum.is_empty() and first_checksum == second_checksum,
		"readonly.render_checksum")

	_report()


func _checksums() -> Dictionary:
	return {
		"services": str(_world.core.services_checksum()),
		"utilities": str(_world.core.utilities_checksum()),
		"placements": str(_world.core.world_placement_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"traffic": str(_world.core.traffic_state(_world.SEED).get("checksum", "")),
		"zones": str(_world.core.zone_state(_world.SEED).get("checksum", "")),
	}


func _world_view() -> Dictionary:
	return {
		"rotation": float(_world.rotation_deg),
		"target_x": float(_world.target_x),
		"target_z": float(_world.target_z),
		"service_visible": bool(_world.service_coverage_visible),
		"overlay": str(_world._active_data_table_overlay()),
		"pause_open": bool(_world.pause_menu != null and _world.pause_menu.is_open()),
		"photo_active": bool(_world.photo_mode != null and _world.photo_mode.is_active()),
	}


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


func _service_state() -> Dictionary:
	var site := func(kind: String, id: int) -> Dictionary:
		return {
			"kind": kind,
			"placement_id": id,
			"center_x": 0.0,
			"center_z": 0.0,
			"radius_m": 10.0,
			"build_days_remaining": 0.0,
		}
	return {
		"utilities": {
			"sites": [site.call("water", 1), site.call("power", 2)],
		},
		"services": {
			"sites": [site.call("school", 3)],
		},
		"placements": {
			"placements": [
				{"id": 11, "resident_capacity": 4, "center": [0.0, 0.0, 0.0]},
				{"id": 12, "resident_capacity": 4, "center": [2.0, 0.0, 2.0]},
			],
		},
	}


func _traffic_state() -> Dictionary:
	return {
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


func _zones_state() -> Dictionary:
	return {
		"zones": {
			"ok": true,
			"counts": {
				"total": 10,
				"residential": 6,
				"commercial": 4,
			},
		},
	}


func _a11y_bounded(snapshot: Dictionary) -> bool:
	if snapshot.is_empty():
		return false
	for key in snapshot.keys():
		var value = snapshot[key]
		if value is String:
			var text := str(value)
			if text.length() > A11Y_MAX or text.contains("!base."):
				return false
		elif value is Array:
			for item in value:
				if item is Dictionary:
					for field in (item as Dictionary).keys():
						var text := str((item as Dictionary)[field])
						if text.length() > A11Y_MAX or text.contains("!base."):
							return false
	return true


func _pseudo_text(text: String) -> String:
	var accents := {
		"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
		"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
	}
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
		body += str(accents.get(ch, ch))
		i += 1
	var target := maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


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
			"DATA_TABLE_FILTER status=ok checks=%d match=1 nav=1 nomatch=1 empty=1 clear=1 copy=1 export=1 typed=1 pad=1 focus=1 i18n=1 bounds=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Data table filter smoke failed: " + ", ".join(_failures))
	print("DATA_TABLE_FILTER status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
