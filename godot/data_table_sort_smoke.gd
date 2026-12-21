extends Node

## Headless contract for the Ctrl+T overlay data table deterministic column
## sort modes (docs/100 B-52, docs/101, docs/102, docs/57 §5.16).
##
## Boots the real `world_placement.tscn` and drives the real data table panel
## with deterministic states across overlays:
##   - focusable Sort button cycling Default -> each visible column ascending
##     -> descending; columns/headers come from the current table and fall
##     back to Default when an overlay refresh removes the active column;
##   - numeric-aware ascending/descending (plain signed decimal numerals and
##     trailing `%`) with case-insensitive lexicographic fallback and original
##     model row index ascending as the stable tie-breaker in both directions;
##   - sort applies after the 64-char filter and before grid rows, row/cell
##     a11y labels, focus/navigation indices, Copy TSV, and Export TSV bounds;
##   - keyboard/pad/mouse activation, filter/caret key isolation, Tab ring,
##     RTL layout, bounded a11y/polite announcements, and reset on Open;
##   - empty/unavailable datasets disable the control cleanly; EN/DE/pseudo
##     copy differs and stays bounded; store checksums, world view, and render
##     checksum are unchanged.
##
## Prints exactly:
##   DATA_TABLE_SORT status=ok checks=<n> column=1 asc=1 desc=1 filter=1 export=1 tie=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const EXPORT_SMOKE_DIR := "user://data_table_sort_smoke_exports"
const A11Y_MAX := 160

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

	# --- control basics + default order on the city overlay ---------------
	_check(panel.open(_city_state(), "city"), "city.open")
	_check(panel.row_count() == 2 and panel.total_row_count() == 2, "city.rows")
	_check(panel.header_names() == ["Metric", "Value", "Detail"], "city.headers")
	_check(panel.row_cells(0)[0] == "Housing" and panel.row_cells(1)[0] == "Jobs",
		"city.default_order")
	_check(panel.sort_column() == -1 and panel.sort_ascending(), "city.sort_default")
	var sort_button: Button = panel.sort_button()
	_check(sort_button != null and sort_button.focus_mode == Control.FOCUS_ALL
		and not sort_button.disabled, "city.sort_button")
	_check(panel.sort_text() == "Sort: Default", "city.sort_text")
	_check(not panel.sort_status_visible() and panel.sort_status_text() == "",
		"city.sort_status_hidden")
	var base_snapshot: Dictionary = panel.accessibility_snapshot()
	_check(_a11y_bounded(base_snapshot), "city.a11y_bounds")
	_check(
		not str(base_snapshot.get("sort", "")).is_empty()
		and not str(base_snapshot.get("sort_desc", "")).is_empty()
		and not str(base_snapshot.get("sort_text", "")).is_empty(),
		"city.sort_a11y"
	)

	# --- chosen column ascending/descending + equal-value tie ---------------
	panel.sort_button().grab_focus()
	await get_tree().process_frame
	_check(panel.sort_has_focus(), "column.sort_focus")
	_check(panel.handle_key(KEY_RIGHT), "column.right_asc")
	_check(panel.sort_column() == 0 and panel.sort_ascending(), "column.mode_0_asc")
	_check(panel.sort_text() == "Sort: Metric ↑", "column.text_0_asc")
	_check(panel.sort_status_visible()
		and panel.sort_status_text() == "Sorted by Metric (ascending)",
		"column.status_0_asc")
	_check(panel.last_announcement_kind() == "sort"
		and panel.last_announcement()
			== "Sorted by Metric (ascending). Showing 2 of 2 rows.",
		"column.announce_0_asc")
	_check(panel.row_cells(0)[0] == "Housing" and panel.row_cells(1)[0] == "Jobs",
		"column.asc_rows")
	_check(panel.sort_has_focus(), "column.focus_kept")
	_check(panel.handle_key(KEY_RIGHT), "column.right_desc")
	_check(panel.sort_column() == 0 and not panel.sort_ascending(),
		"column.mode_0_desc")
	_check(panel.sort_text() == "Sort: Metric ↓", "column.text_0_desc")
	_check(panel.sort_status_text() == "Sorted by Metric (descending)",
		"column.status_0_desc")
	_check(panel.row_cells(0)[0] == "Jobs" and panel.row_cells(1)[0] == "Housing",
		"column.desc_rows")
	_check(panel.handle_key(KEY_LEFT), "column.left_asc_again")
	_check(panel.sort_column() == 0 and panel.sort_ascending(), "column.mode_back")
	_check(panel.handle_key(KEY_ENTER), "column.enter_desc")
	_check(panel.sort_column() == 0 and not panel.sort_ascending(),
		"column.mode_0_desc_again")
	_check(panel.handle_key(KEY_ENTER), "column.enter_next")
	_check(panel.sort_column() == 1 and panel.sort_ascending(), "column.mode_1_asc")
	# Both city rows share Value "Over capacity": ties keep original order in
	# both ascending and descending directions.
	_check(panel.row_cells(0)[1] == "Over capacity"
		and panel.row_cells(1)[1] == "Over capacity", "tie.equal_values")
	_check(panel.row_cells(0)[0] == "Housing" and panel.row_cells(1)[0] == "Jobs",
		"tie.asc_stable")
	_check(panel.handle_key(KEY_SPACE), "column.space_desc")
	_check(panel.sort_column() == 1 and not panel.sort_ascending(),
		"column.mode_1_desc")
	_check(panel.row_cells(0)[0] == "Housing" and panel.row_cells(1)[0] == "Jobs",
		"tie.desc_stable")
	_check(panel.set_sort(2, true), "column.set_2_asc")
	_check(panel.sort_column() == 2 and panel.sort_ascending(), "column.mode_2_asc")
	_check(panel.row_cells(0)[0] == "Housing" and panel.row_cells(1)[0] == "Jobs",
		"column.detail_asc")
	_check(panel.set_sort(2, false), "column.set_2_desc")
	_check(panel.row_cells(0)[0] == "Jobs" and panel.row_cells(1)[0] == "Housing",
		"column.detail_desc")
	_check(panel.set_sort(9, true) == false and panel.sort_column() == 2,
		"column.invalid_refused")
	_check(panel.set_sort(-1), "column.reset_default")
	_check(panel.sort_column() == -1 and panel.sort_text() == "Sort: Default"
		and not panel.sort_status_visible(), "column.default_restored")
	_check(panel.row_cells(0)[0] == "Housing" and panel.row_cells(1)[0] == "Jobs",
		"column.default_order")
	_check(panel.last_announcement_kind() == "sort"
		and panel.last_announcement()
			== "Default row order. Showing 2 of 2 rows.", "column.announce_default")
	panel.close()

	# --- numeric-aware ascending/descending + refresh/reset on open --------
	_check(panel.open(_traffic_state(), "traffic"), "numeric.open")
	_check(panel.header_names() == ["Metric", "Value"], "numeric.headers")
	_check(panel.row_count() == 6, "numeric.rows")
	_check(panel.set_sort(1, true), "numeric.set_asc")
	var numeric_asc: Array = _first_column(panel)
	_check(numeric_asc == [
		"Components", "Nodes", "Edges", "Roads", "Total length", "Connected",
	], "numeric.asc_order")
	_check(panel.sort_text() == "Sort: Value ↑", "numeric.asc_text")
	_check(panel.set_sort(1, false), "numeric.set_desc")
	var numeric_desc: Array = _first_column(panel)
	_check(numeric_desc == [
		"Connected", "Total length", "Roads", "Edges", "Nodes", "Components",
	], "numeric.desc_order")
	_check(panel.sort_text() == "Sort: Value ↓", "numeric.desc_text")
	_check(panel.set_sort(-1), "numeric.default")
	_check(_first_column(panel) == [
		"Roads", "Nodes", "Edges", "Components", "Connected", "Total length",
	], "numeric.default_order")
	panel.close()

	# --- tie determinism on the service overlay (repeated Kind values) -----
	_check(panel.open(_service_state(), "service"), "tie.open")
	_check(panel.row_count() == 6 and panel.total_row_count() == 6, "tie.rows")
	_check(_first_column(panel) == [
		"Served homes", "Unserved homes", "No coverage homes",
		"Water #1", "Power #2", "School #3",
	], "tie.baseline_order")
	_check(panel.set_sort(1, true), "tie.kind_asc_set")
	_check(_first_column(panel) == [
		"Served homes", "Unserved homes", "No coverage homes",
		"Power #2", "School #3", "Water #1",
	], "tie.kind_asc_order")
	_check(panel.set_sort(1, false), "tie.kind_desc_set")
	_check(_first_column(panel) == [
		"Water #1", "School #3", "Power #2",
		"Served homes", "Unserved homes", "No coverage homes",
	], "tie.kind_desc_order")
	_check(panel.cell_accessibility_name(0, 0) == "Site: Water #1",
		"tie.a11y_first_cell")
	_check(panel.cell_accessibility_name(0, 1) == "Water #1, Kind: Water",
		"tie.a11y_row_label")
	_check(panel.focused_row() == 0 and panel.focused_column() == 0,
		"tie.cursor_start")
	_check(panel.handle_key(KEY_DOWN) and panel.focused_row() == 1
		and panel.last_announcement().contains("School #3"), "tie.nav_sorted")
	_check(panel.handle_key(KEY_HOME) and panel.focused_row() == 1
		and panel.focused_column() == 0, "tie.home_row_kept")
	_check(panel.handle_key(KEY_UP) and panel.focused_row() == 0,
		"tie.up_sorted")
	var tie_snap: Dictionary = panel.accessibility_snapshot()
	var tie_cells: Array = tie_snap.get("cells", [])
	_check(tie_cells.size() == 24
		and str((tie_cells[0] as Dictionary).get("name", "")) == "Site: Water #1"
		and str((tie_cells[1] as Dictionary).get("name", ""))
			== "Water #1, Kind: Water", "tie.a11y_grid_order")
	_check(_a11y_bounded(tie_snap), "tie.a11y_bounds")

	# --- filter + sort + grid/a11y/Copy/Export consistency ------------------
	_check(panel.set_sort(0, false), "filter_sort.set")
	panel.set_filter_text("homes")
	_check(panel.row_count() == 3 and panel.total_row_count() == 6,
		"filter_sort.counts")
	_check(panel.is_filter_active() and panel.filter_status_visible()
		and panel.filter_status_text() == "Showing 3 of 6 rows",
		"filter_sort.filter_status")
	_check(panel.sort_status_visible()
		and panel.sort_status_text() == "Sorted by Site (descending)",
		"filter_sort.sort_status")
	_check(panel.subtitle_text() == "Service coverage · 3 of 6 rows",
		"filter_sort.subtitle")
	var expected_filtered: Array = [
		"Unserved homes", "Served homes", "No coverage homes",
	]
	_check(_first_column(panel) == expected_filtered, "filter_sort.order")
	var filtered_snap: Dictionary = panel.accessibility_snapshot()
	var filtered_cells: Array = filtered_snap.get("cells", [])
	_check(filtered_cells.size() == 12
		and str((filtered_cells[0] as Dictionary).get("name", ""))
			== "Site: Unserved homes"
		and str((filtered_cells[4] as Dictionary).get("name", ""))
			== "Site: Served homes"
		and str((filtered_cells[8] as Dictionary).get("name", ""))
			== "Site: No coverage homes", "filter_sort.a11y_order")
	var rows_desc_ok := true
	for cell in filtered_cells:
		var desc := str((cell as Dictionary).get("description", ""))
		if desc.is_empty() or desc.length() > A11Y_MAX or not desc.contains("of 3"):
			rows_desc_ok = false
	_check(rows_desc_ok, "filter_sort.a11y_indices")
	_check(panel.focused_row() == 0 and panel.focused_column() == 0,
		"filter_sort.cursor_clamped")
	_check(panel.handle_key(KEY_DOWN) and panel.focused_row() == 1
		and panel.last_announcement().contains("Served homes"),
		"filter_sort.nav_sorted")
	# Copy / Ctrl+C / Export all follow the filtered+sorted visible order.
	var copied: Dictionary = panel.copy_table()
	_check(bool(copied.get("ok", false))
		and int(copied.get("rows", -1)) == 3
		and int(copied.get("total_rows", -1)) == 6
		and bool(copied.get("filtered", false)), "filter_sort.copy_result")
	var copied_text: String = panel.last_copied_text()
	_check(copied_text == panel.table_tsv(), "filter_sort.copy_table")
	var lines: PackedStringArray = copied_text.split("\n")
	_check(lines.size() == 4
		and lines[0] == "Site\tKind\tRadius\tServed"
		and lines[1].begins_with("Unserved homes\t")
		and lines[2].begins_with("Served homes\t")
		and lines[3].begins_with("No coverage homes\t"),
		"filter_sort.copy_order")
	var copy_requests: int = panel.copy_requests()
	_check(panel.handle_key(KEY_C, false, true)
		and panel.copy_requests() == copy_requests + 1
		and panel.last_copied_text() == copied_text, "filter_sort.ctrl_c")
	var exported: Dictionary = panel.export_table()
	var service_path := ProjectSettings.globalize_path(
		EXPORT_SMOKE_DIR.path_join("data_table_service.tsv")
	)
	_check(bool(exported.get("ok", false))
		and str(exported.get("status", "")) == "exported"
		and int(exported.get("rows", -1)) == 3
		and int(exported.get("total_rows", -1)) == 6
		and bool(exported.get("filtered", false))
		and str(exported.get("path", "")) == service_path,
		"filter_sort.export_result")
	var exported_file: String = FileAccess.get_file_as_string(service_path)
	_check(exported_file == copied_text + "\n", "filter_sort.export_text")
	var export_lines: PackedStringArray = exported_file.split("\n")
	_check(export_lines.size() == 5
		and export_lines[0] == "Site\tKind\tRadius\tServed"
		and export_lines[1].begins_with("Unserved homes\t")
		and export_lines[2].begins_with("Served homes\t")
		and export_lines[3].begins_with("No coverage homes\t")
		and export_lines[4] == "", "filter_sort.export_order")
	# Filtering does not disturb the active sort; typed keys stay in the field.
	panel.filter_node().grab_focus()
	await get_tree().process_frame
	_check(panel.filter_has_focus(), "filter_sort.filter_focus")
	_check(panel.handle_key(KEY_RIGHT) == false
		and panel.handle_key(KEY_HOME) == false, "filter_sort.caret_unhandled")
	_check(panel.sort_column() == 0 and not panel.sort_ascending(),
		"filter_sort.sort_kept")
	panel.filter_node().text = "homes"
	panel.filter_node().text_changed.emit(panel.filter_node().text)
	_check(panel.row_count() == 3 and panel.sort_column() == 0
		and not panel.sort_ascending(), "filter_sort.typed_kept")
	panel.clear_filter(true)
	_check(panel.row_count() == 6 and panel.sort_column() == 0
		and not panel.sort_ascending(), "filter_sort.clear_keeps_sort")
	_check(_first_column(panel) == [
		"Water #1", "Unserved homes", "Served homes",
		"School #3", "Power #2", "No coverage homes",
	], "filter_sort.clear_order")
	# No-match keeps the sort state and refuses copy/export cleanly.
	panel.set_filter_text("zzzz")
	_check(panel.row_count() == 0 and panel.sort_column() == 0
		and panel.sort_status_visible(), "filter_sort.nomatch_sort_kept")
	var nomatch_copy: Dictionary = panel.copy_table()
	var nomatch_export: Dictionary = panel.export_table()
	_check(str(nomatch_copy.get("status", "")) == "empty"
		and str(nomatch_export.get("status", "")) == "empty"
		and panel.sort_column() == 0, "filter_sort.nomatch_refuse")
	panel.clear_filter(false)

	# --- overlay refresh with fewer columns + empty/unavailable states -----
	_check(panel.set_sort(3, true), "overlay.wide_column")
	_check(panel.sort_column() == 3, "overlay.wide_active")
	panel.refresh(_traffic_state(), "traffic")
	_check(panel.overlay_id() == "traffic" and panel.column_count() == 2,
		"overlay.refresh_columns")
	_check(panel.sort_column() == -1 and panel.sort_text() == "Sort: Default"
		and not panel.sort_status_visible(), "overlay.column_reset")
	_check(_first_column(panel) == [
		"Roads", "Nodes", "Edges", "Components", "Connected", "Total length",
	], "overlay.default_order")
	panel.close()
	_check(panel.open({}, "city"), "empty.open")
	_check(panel.row_count() == 0 and panel.sort_button().disabled,
		"empty.sort_disabled")
	_check(panel.sort_column() == -1 and panel.sort_text() == "Sort: Default",
		"empty.sort_default")
	_check(panel.cycle_sort(1) == false and panel.set_sort(0, true) == false,
		"empty.sort_refused")
	panel.close()
	_check(panel.open(_zones_state(), "zones"), "zones.open")
	_check(panel.header_names() == ["Zone", "Cells", "Share"], "zones.headers")
	_check(panel.set_sort(1, true) and _first_column(panel)
		== ["Commercial", "Residential"], "zones.numeric_asc")
	_check(panel.set_sort(1, false) and _first_column(panel)
		== ["Residential", "Commercial"], "zones.numeric_desc")
	panel.close()

	# --- focus ring, keyboard/pad/mouse, RTL --------------------------------
	_check(panel.open(_service_state(), "service"), "focus.open")
	panel.filter_node().grab_focus()
	await get_tree().process_frame
	_check(panel.handle_key(KEY_TAB) and panel.sort_has_focus(),
		"focus.tab_filter_sort")
	_check(panel.handle_key(KEY_TAB, true) and panel.filter_has_focus(),
		"focus.shift_tab_sort_filter")
	panel.set_filter_text("homes")
	panel.filter_node().grab_focus()
	await get_tree().process_frame
	_check(panel.handle_key(KEY_TAB) and panel.clear_has_focus(),
		"focus.tab_clear")
	_check(panel.handle_key(KEY_TAB) and panel.sort_has_focus(),
		"focus.tab_sort")
	_check(panel.handle_key(KEY_TAB) and panel.focused_row() == 0
		and panel.focused_column() == 0, "focus.tab_grid")
	_check(panel.handle_key(KEY_TAB, true) and panel.sort_has_focus(),
		"focus.shift_tab_sort")
	panel.sort_button().grab_focus()
	await get_tree().process_frame
	_check(panel.sort_has_focus(), "pad.sort_focus")
	_check(panel.handle_pad("ui_right") and panel.sort_column() == 0
		and panel.sort_ascending(), "pad.right_asc")
	_check(panel.handle_pad("ui_right") and panel.sort_column() == 0
		and not panel.sort_ascending(), "pad.right_desc")
	_check(panel.handle_pad("ui_left") and panel.sort_column() == 0
		and panel.sort_ascending(), "pad.left_asc")
	_check(panel.handle_pad("ui_accept") and panel.sort_column() == 0
		and not panel.sort_ascending(), "pad.accept_desc")
	_check(panel.handle_pad("ui_down") and panel.focused_row() == 0
		and panel.focused_column() == 0 and not panel.sort_has_focus(),
		"pad.down_grid")
	_check(panel.handle_pad("ui_up") and panel.filter_has_focus(),
		"pad.up_filter")
	_check(panel.handle_pad("ui_right") and panel.clear_has_focus(),
		"pad.filter_to_clear")
	_check(panel.handle_pad("ui_right") and panel.sort_has_focus(),
		"pad.clear_to_sort")
	_check(panel.handle_key(KEY_DOWN) and panel.focused_row() == 0
		and panel.focused_column() == 0, "focus.down_grid")
	panel.sort_button().grab_focus()
	await get_tree().process_frame
	var before_press_col: int = panel.sort_column()
	panel.sort_button().pressed.emit()
	_check(panel.sort_has_focus() and panel.sort_column() != before_press_col,
		"focus.mouse_press_cycles")
	_check(panel.handle_key(KEY_SPACE), "focus.space_cycles")
	panel.close()
	# RTL mirrors the bar while sorting stays active and bounded.
	panel.apply_direction("rtl")
	_check(panel.open(_service_state(), "service"), "rtl.open")
	_check(panel.set_sort(0, false), "rtl.sort_set")
	_check(panel._root.layout_direction == Control.LAYOUT_DIRECTION_RTL,
		"rtl.root")
	var panel_rect: Rect2 = panel.panel_node().get_global_rect()
	var sort_rect: Rect2 = panel.sort_button().get_global_rect()
	_check(sort_rect.size.x > 0.0
		and sort_rect.position.x >= panel_rect.position.x - 0.5
		and sort_rect.end.x <= panel_rect.end.x + 0.5, "rtl.sort_bounded")
	_check(_first_column(panel) == [
		"Water #1", "Unserved homes", "Served homes",
		"School #3", "Power #2", "No coverage homes",
	], "rtl.sorted_order")
	panel.apply_direction("ltr")
	_check(panel._root.layout_direction == Control.LAYOUT_DIRECTION_LTR,
		"rtl.restored")
	panel.close()

	# --- open resets sort; EN/DE and pseudo bounds --------------------------
	_check(panel.open(_service_state(), "service"), "reset.open")
	_check(panel.set_sort(2, false), "reset.set")
	panel.close()
	_check(panel.open(_service_state(), "service"), "reset.reopen")
	_check(panel.sort_column() == -1 and panel.sort_ascending()
		and panel.sort_text() == "Sort: Default"
		and not panel.sort_status_visible(), "reset.open_default")
	_check(_first_column(panel) == [
		"Served homes", "Unserved homes", "No coverage homes",
		"Water #1", "Power #2", "School #3",
	], "reset.open_order")
	_check(panel.set_sort(1, true), "i18n.set")
	var en_snapshot: Dictionary = panel.accessibility_snapshot()
	var en_text: String = panel.sort_text()
	var en_status: String = panel.sort_status_text()
	var en_name: String = str(en_snapshot.get("sort", ""))
	var en_desc: String = str(en_snapshot.get("sort_desc", ""))
	var en_announce: String = panel.last_announcement()
	_check(_world.i18n.set_locale("de") == "de", "i18n.de")
	panel.configure(_world.i18n)
	_check(panel.sort_column() == 1 and panel.sort_ascending(),
		"i18n.de_sort_preserved")
	var de_snapshot: Dictionary = panel.accessibility_snapshot()
	var de_text: String = panel.sort_text()
	var de_status: String = panel.sort_status_text()
	var de_name: String = str(de_snapshot.get("sort", ""))
	var de_desc: String = str(de_snapshot.get("sort_desc", ""))
	_check(de_text != en_text and not de_text.contains("!base."),
		"i18n.de_text")
	_check(de_status != en_status and de_status.contains("Sortiert")
		and not de_status.contains("!base."), "i18n.de_status")
	_check(de_name != en_name and not de_name.contains("!base."),
		"i18n.de_name")
	_check(de_desc != en_desc and not de_desc.contains("!base."),
		"i18n.de_desc")
	_check(panel.set_sort(1, false), "i18n.de_cycle")
	var de_announce: String = panel.last_announcement()
	_check(de_announce != en_announce and de_announce.contains("Sortiert")
		and de_announce.contains("Zeilen") and not de_announce.contains("!base.")
		and de_announce.length() <= A11Y_MAX, "i18n.de_announce")
	_check(_a11y_bounded(de_snapshot)
		and _a11y_bounded(panel.accessibility_snapshot()), "i18n.de_bounds")
	# Pseudo-expanded long text stays bounded in a11y fields.
	_check(_world.i18n.set_locale("en") == "en", "pseudo.en")
	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.data_table."):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	_world.i18n.set_override_table(pseudo_table)
	panel.configure(_world.i18n)
	panel.set_sort(0, true)
	var pseudo_snapshot: Dictionary = panel.accessibility_snapshot()
	_check(_a11y_bounded(pseudo_snapshot), "pseudo.a11y_bounds")
	_check(panel.live_region().text.length() <= A11Y_MAX,
		"pseudo.live_bound")
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	panel.close()

	# --- read-only checks + deterministic render checksum -------------------
	_check(_checksums() == before, "readonly.checksums")
	_check(_world_view() == world_view_before, "readonly.world_view")
	var first_checksum: String = await _world._photo_render_checksum()
	var second_checksum: String = await _world._photo_render_checksum()
	_check(not first_checksum.is_empty() and first_checksum == second_checksum,
		"readonly.render_checksum")

	_report()


func _first_column(panel) -> Array:
	var values: Array = []
	for index in panel.row_count():
		var cells: Array = panel.row_cells(index)
		values.append(str(cells[0]) if not cells.is_empty() else "")
	return values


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


func _city_state() -> Dictionary:
	return {
		"city": {
			"ok": true,
			"population": 14,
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
			"roads": 10,
			"nodes": 2,
			"edges": 3,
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
			"DATA_TABLE_SORT status=ok checks=%d column=1 asc=1 desc=1 filter=1 export=1 tie=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Data table sort smoke failed: " + ", ".join(_failures))
	print("DATA_TABLE_SORT status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
