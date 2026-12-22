extends Node

## Headless contract for the placement preview **Copy** / **Export TSV**
## actions (docs/100 B-115, docs/101).
##
## Covers:
##   - the focusable Copy/Export pair: hidden and non-focusable without a
##     model, visible with the shared gold focus style once the card is shown
##     with an applied state, a closed Left/Right ring, and release on hide;
##   - the full 11-row modeled table in fixed ROWS order, independent of
##     state dictionary insertion order, focus, or hide/show, with localized
##     headers, labels, values, and `None`/Missing reasons;
##   - `—` plus an explicit localized Missing reason for every absent row;
##   - TSV escaping of backslashes, tabs, carriage returns, and newlines;
##   - Copy through the injectable clipboard seam (success, refusal, and the
##     honest headless fallback), with the exact text always recorded;
##   - Export through a `.tmp` sibling plus rename to the injectable
##     `user://exports` directory, deterministic overwrite, file and directory
##     targets, and absent/empty/hidden/row-cap/byte-cap/IO refusals that never
##     clobber the final file;
##   - keyboard/pad activation while the pair owns focus;
##   - EN/DE parity plus pseudo-expanded a11y/status bounds;
##   - read-only behavior: no row, state, or refresh-count mutation.
##
## Prints:
##   PLACEMENT_STATS_EXPORT status=ok checks=<n> copy=1 export=1 full=1 order=1 escape=1 missing=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1

const PlacementStats = preload("res://placement_stats.gd")
const WorldI18n = preload("res://world_i18n.gd")

const EXPORT_DIR := "user://placement_stats_export_smoke"
const A11Y_LIMIT := 120
const A11Y_DESC_LIMIT := 240
const STATUS_LIMIT := 160
const EXPECTED_ROWS := 11
const ROW_ORDER := [
	"blueprint", "category", "age", "footprint", "cost", "materials",
	"capacity", "effect", "upkeep", "structure", "requirement",
]
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _clipboard_log: Array[String] = []
var _clipboard_accept := true


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _record_clipboard(text: String) -> bool:
	_clipboard_log.append(text)
	return _clipboard_accept


func _full_state() -> Dictionary:
	return {
		"blueprint_id": "base:cottage",
		"name": "Cottage",
		"category": "residential",
		"age": "wood",
		"age_available": true,
		"city_age": "wood",
		"footprint": [6.4, 6.4],
		"material_cost": 12000.0,
		"first_payment": 360.0,
		"solid_voxels": 480,
		"resident_capacity": 4,
		"job_slots": 0,
		"structure": {
			"present": true,
			"valid": true,
			"system": "timber_frame",
			"system_name": "timber frame",
			"stories": 1,
			"height_m": 3.2,
			"effective_max_stories": 3,
			"effective_max_height_m": 12.0,
		},
		"requirement": {"kind": "none"},
		"missing": {
			"effect": "base.ui.placement_stats.missing.no_effect",
			"upkeep": "base.ui.placement_stats.missing.no_upkeep",
		},
	}


func _partial_state() -> Dictionary:
	return {
		"blueprint_id": "local:partial",
		"name": "",
		"city_age": "wood",
		"missing": {
			"blueprint": "base.ui.placement_stats.missing.name",
			"category": "base.ui.placement_stats.missing.category",
			"age": "base.ui.placement_stats.missing.age",
			"footprint": "base.ui.placement_stats.missing.footprint",
			"cost": "base.ui.placement_stats.missing.cost",
			"materials": "base.ui.placement_stats.missing.materials",
			"capacity": "base.ui.placement_stats.missing.capacity",
			"effect": "base.ui.placement_stats.missing.no_effect",
			"upkeep": "base.ui.placement_stats.missing.no_upkeep",
			"structure": "base.ui.placement_stats.missing.no_structure",
			"requirement": "base.ui.placement_stats.missing.no_requirement",
		},
	}


## Same modeled facts with the dictionary keys inserted in reverse order; the
## export must not depend on insertion order.
func _reversed_state(state: Dictionary) -> Dictionary:
	var keys: Array = state.keys()
	var reversed := {}
	for index in range(keys.size() - 1, -1, -1):
		reversed[keys[index]] = state[keys[index]]
	return reversed


func _state_with(field: String, value) -> Dictionary:
	var state := _full_state()
	state[field] = value
	return state


func _row_cells(rows: Array, index: int) -> Array:
	if index < 0 or index >= rows.size():
		return []
	return rows[index] if rows[index] is Array else []


func _tsv_lines(text: String) -> PackedStringArray:
	return text.split("\n", false)


func _table_lines(text: String) -> PackedStringArray:
	var lines := PackedStringArray()
	for line in _tsv_lines(text):
		if not line.begins_with("# "):
			lines.append(line)
	return lines


func _read_file(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_string(path)


func _remove_dir(path: String) -> void:
	var abs_path := path if path.is_absolute_path() else ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs_path):
		return
	var dir := DirAccess.open(abs_path)
	if dir != null:
		dir.list_dir_begin()
		var entry := dir.get_next()
		while not entry.is_empty():
			if entry != "." and entry != "..":
				var child := abs_path.path_join(entry)
				if dir.current_is_dir():
					_remove_dir(child)
				else:
					DirAccess.remove_absolute(child)
			entry = dir.get_next()
		dir.list_dir_end()
	DirAccess.remove_absolute(abs_path)


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var order_ok := true
	var escape_ok := true
	var missing_ok := true
	var empty_ok := true
	var bounds_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	_remove_dir(EXPORT_DIR)
	var i18n = WorldI18n.new("en")
	var panel = PlacementStats.new()
	panel.name = "PlacementStatsExport"
	add_child(panel)
	await get_tree().process_frame
	panel.configure(i18n)
	panel.set_export_dir(EXPORT_DIR)

	# --- defaults before any populated state --------------------------------
	focus_ok = _check(
		panel.copy_button() != null
			and panel.copy_button().focus_mode == Control.FOCUS_NONE
			and not panel.copy_button().visible
			and panel.copy_button().disabled,
		"ui.copy_hidden_empty"
	) and focus_ok
	focus_ok = _check(
		panel.export_button() != null
			and panel.export_button().focus_mode == Control.FOCUS_NONE
			and not panel.export_button().visible
			and panel.export_button().disabled,
		"ui.export_hidden_empty"
	) and focus_ok
	export_ok = _check(
		panel.export_filename() == "placement_stats.tsv"
			and panel.export_path() == EXPORT_DIR.path_join("placement_stats.tsv")
			and ProjectSettings.globalize_path(panel.export_path()).is_absolute_path(),
		"path.isolated"
	) and export_ok
	export_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.defaults"
	) and export_ok
	empty_ok = _check(
		panel.export_text().is_empty()
			and panel.export_rows().is_empty()
			and not panel.export_within_bounds(),
		"empty.no_model"
	) and empty_ok

	# --- absent/empty/hidden refusals ---------------------------------------
	var absent_copy: Dictionary = panel.copy_stats()
	empty_ok = _check(
		not bool(absent_copy.get("ok", true))
			and str(absent_copy.get("status", "")) == "unavailable"
			and str(absent_copy.get("reason", "")) == "absent"
			and str(absent_copy.get("text", "x")).is_empty()
			and panel.last_copied_text().is_empty()
			and panel.status_text() == "Placement stats unavailable; nothing to copy.",
		"empty.absent_copy"
	) and empty_ok
	var absent_export: Dictionary = panel.export_stats()
	empty_ok = _check(
		not bool(absent_export.get("ok", true))
			and str(absent_export.get("status", "")) == "unavailable"
			and str(absent_export.get("error", "")) == "absent"
			and not bool(absent_export.get("written", true))
			and str(absent_export.get("path", "x")).is_empty()
			and panel.status_text() == "Placement stats unavailable; nothing to export."
			and not DirAccess.dir_exists_absolute(
				ProjectSettings.globalize_path(EXPORT_DIR)),
		"empty.absent_export"
	) and empty_ok

	# --- full modeled table ------------------------------------------------
	panel.refresh(_full_state())
	full_ok = _check(panel.row_count() == EXPECTED_ROWS, "full.row_count") and full_ok
	var header: Array = panel.export_columns()
	full_ok = _check(
		header.size() == 4
			and str(header[0]) == "Field"
			and str(header[1]) == "Label"
			and str(header[2]) == "Value"
			and str(header[3]) == "Missing",
		"full.header_en"
	) and full_ok
	var rows: Array = panel.export_rows()
	full_ok = _check(rows.size() == EXPECTED_ROWS, "full.rows") and full_ok
	var table_lines := _table_lines(panel.export_text())
	full_ok = _check(
		table_lines.size() == EXPECTED_ROWS + 1
			and table_lines[0] == "Field\tLabel\tValue\tMissing",
		"full.table_shape"
	) and full_ok
	var all_order := true
	var all_cells := true
	for index in EXPECTED_ROWS:
		var cells := _row_cells(rows, index)
		all_order = all_order and cells.size() == 4 \
			and str(cells[0]) == str(ROW_ORDER[index])
		if cells.size() == 4:
			all_cells = all_cells and str(cells[1]) == panel.row_label(str(ROW_ORDER[index]))
			all_cells = all_cells and str(cells[2]) == panel.row_value(str(ROW_ORDER[index]))
			var expected_missing := "None"
			if panel.row_missing(str(ROW_ORDER[index])):
				expected_missing = panel.row_reason(str(ROW_ORDER[index]))
			all_cells = all_cells and str(cells[3]) == expected_missing
	full_ok = _check(all_order, "full.row_order") and full_ok
	full_ok = _check(all_cells, "full.row_cells") and full_ok
	full_ok = _check(
		panel.row_value("blueprint") == "Cottage"
			and panel.row_value("footprint") == "6.4 × 6.4 m"
			and panel.row_missing("effect")
			and panel.row_missing("upkeep"),
		"full.modeled_values"
	) and full_ok
	var hidden_missing := 0
	for index in EXPECTED_ROWS:
		var cells := _row_cells(rows, index)
		if cells.size() == 4 and str(cells[2]) == "—":
			hidden_missing += 1
	full_ok = _check(hidden_missing == 2, "full.missing_count") and full_ok
	full_ok = _check(
		panel.export_text().begins_with("# Placement preview — 11 rows · 2 missing\n"),
		"full.summary_en"
	) and full_ok
	full_ok = _check(
		panel.export_text().ends_with("\n")
			and not panel.export_text().contains("\n\n"),
		"full.line_endings"
	) and full_ok

	# --- deterministic order independent of insertion order/focus/show ------
	var en_text: String = panel.export_text()
	panel.refresh(_reversed_state(_full_state()))
	order_ok = _check(panel.export_text() == en_text, "order.reversed_state") and order_ok
	panel.refresh(_full_state())
	focus_ok = _check(panel.focus_copy(), "focus.copy") and focus_ok
	order_ok = _check(panel.export_text() == en_text, "order.focus") and order_ok
	panel.release_action_focus()
	panel.set_shown(false)
	panel.set_shown(true)
	order_ok = _check(panel.export_text() == en_text, "order.hide_show") and order_ok

	# --- TSV escaping ------------------------------------------------------
	escape_ok = _check(
		panel.tsv_escape("plain") == "plain"
			and panel.tsv_escape("a\\b\tc\nd\re") == "a\\\\b\\tc\\nd\\re",
		"escape.direct"
	) and escape_ok
	panel.refresh(_state_with("effect", "A\tB\nC\\D"))
	var escaped_rows: Array = panel.export_rows()
	var escaped_cells := _row_cells(escaped_rows, ROW_ORDER.find("effect"))
	escape_ok = _check(
		escaped_cells.size() == 4
			and panel.tsv_escape(str(escaped_cells[2])) == "A\\tB\\nC\\\\D"
			and not panel.tsv_escape(str(escaped_cells[2])).contains("\t")
			and not panel.tsv_escape(str(escaped_cells[2])).contains("\n"),
		"escape.row_value"
	) and escape_ok
	var escaped_lines := _table_lines(panel.export_text())
	var escaped_columns_ok := escaped_lines.size() == EXPECTED_ROWS + 1
	for line in escaped_lines:
		escaped_columns_ok = escaped_columns_ok and line.split("\t", true).size() == 4
	escape_ok = _check(escaped_columns_ok, "escape.keeps_columns") and escape_ok
	panel.refresh(_full_state())

	# --- missing rows: `—` plus a localized reason -------------------------
	panel.refresh(_partial_state())
	missing_ok = _check(panel.export_rows().size() == EXPECTED_ROWS, "missing.rows") and missing_ok
	var all_missing := true
	for index in EXPECTED_ROWS:
		var cells := _row_cells(panel.export_rows(), index)
		all_missing = all_missing and cells.size() == 4 \
			and str(cells[2]) == "—" and not str(cells[3]).is_empty() \
			and str(cells[3]) != "None"
	missing_ok = _check(all_missing, "missing.all_rows") and missing_ok
	missing_ok = _check(
		panel.export_text().contains("# Placement preview — 11 rows · 11 missing\n"),
		"missing.summary"
	) and missing_ok
	panel.refresh(_full_state())

	# --- Copy: seam success, seam refusal, honest headless fallback --------
	panel.set_clipboard_writer(Callable(self, "_record_clipboard"))
	_clipboard_accept = true
	_clipboard_log.clear()
	var copy_result: Dictionary = panel.copy_stats()
	copy_ok = _check(
		bool(copy_result.get("ok", false))
			and str(copy_result.get("status", "")) == "copied"
			and bool(copy_result.get("written", false))
			and int(copy_result.get("rows", 0)) == EXPECTED_ROWS
			and _clipboard_log.size() == 1
			and _clipboard_log[0] == en_text
			and panel.last_copied_text() == en_text
			and panel.status_text() == "Copied 11 placement rows.",
		"copy.seam_ok"
	) and copy_ok
	_clipboard_accept = false
	var refused_copy: Dictionary = panel.copy_stats()
	copy_ok = _check(
		bool(refused_copy.get("ok", false))
			and str(refused_copy.get("status", "")) == "unavailable"
			and str(refused_copy.get("reason", "")) == "refused"
			and not bool(refused_copy.get("written", true))
			and _clipboard_log.size() == 2
			and panel.last_copied_text() == en_text
			and panel.status_text() == "Clipboard unavailable; 11 placement rows recorded.",
		"copy.seam_refused"
	) and copy_ok
	panel.clear_clipboard_writer()
	var headless_copy: Dictionary = panel.copy_stats()
	copy_ok = _check(
		bool(headless_copy.get("ok", false))
			and str(headless_copy.get("status", "")) == "unavailable"
			and str(headless_copy.get("reason", "")) == "headless"
			and not bool(headless_copy.get("written", true))
			and panel.last_copied_text() == en_text,
		"copy.headless"
	) and copy_ok
	copy_ok = _check(panel.copy_requests() == 4, "copy.requests") and copy_ok

	# --- Export: atomic write, overwrite, targets ---------------------------
	var export_result: Dictionary = panel.export_stats()
	export_ok = _check(
		bool(export_result.get("ok", false))
			and str(export_result.get("status", "")) == "exported"
			and bool(export_result.get("written", false))
			and int(export_result.get("rows", 0)) == EXPECTED_ROWS
			and str(export_result.get("path", "")) == ProjectSettings.globalize_path(
				EXPORT_DIR.path_join("placement_stats.tsv"))
			and _read_file(str(export_result.get("path", ""))) == en_text
			and not FileAccess.file_exists(str(export_result.get("path", "")) + ".tmp"),
		"export.atomic"
	) and export_ok
	panel.refresh(_state_with("effect", "A\tB"))
	var changed_text: String = panel.export_text()
	var overwrite: Dictionary = panel.export_stats()
	export_ok = _check(
		bool(overwrite.get("ok", false))
			and _read_file(str(overwrite.get("path", ""))) == changed_text
			and changed_text != en_text,
		"export.overwrite"
	) and export_ok
	panel.refresh(_full_state())
	var custom_target := EXPORT_DIR.path_join("custom.tsv")
	var custom_result: Dictionary = panel.export_stats(custom_target)
	export_ok = _check(
		bool(custom_result.get("ok", false))
			and _read_file(ProjectSettings.globalize_path(custom_target))
				== panel.export_text(),
		"export.custom_target"
	) and export_ok
	var dir_target: Dictionary = panel.export_stats(EXPORT_DIR + "/")
	export_ok = _check(
		bool(dir_target.get("ok", false))
			and str(dir_target.get("file", "")) == EXPORT_DIR.path_join("placement_stats.tsv"),
		"export.directory_target"
	) and export_ok

	# --- Export bounds and refusals preserve the final file ----------------
	var final_path := str(dir_target.get("path", ""))
	var final_text := _read_file(final_path)
	panel.set_export_bounds(5, 0)
	var rows_cap: Dictionary = panel.export_stats()
	bounds_ok = _check(
		not bool(rows_cap.get("ok", true))
			and str(rows_cap.get("status", "")) == "too_large"
			and str(rows_cap.get("error", "")) == "rows_cap"
			and bool(panel.export_button().visible)
			and panel.status_text() == "Placement stats too large to export."
			and _read_file(final_path) == final_text
			and not FileAccess.file_exists(final_path + ".tmp"),
		"bounds.rows_cap"
	) and bounds_ok
	panel.set_export_bounds(0, 10)
	var bytes_cap: Dictionary = panel.export_stats()
	bounds_ok = _check(
		not bool(bytes_cap.get("ok", true))
			and str(bytes_cap.get("status", "")) == "too_large"
			and str(bytes_cap.get("error", "")) == "bytes_cap"
			and _read_file(final_path) == final_text,
		"bounds.bytes_cap"
	) and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.restored"
	) and bounds_ok

	# IO failure: a regular file blocks the target directory.
	var blocked := ProjectSettings.globalize_path(EXPORT_DIR).path_join("blocked")
	var blocker := FileAccess.open(blocked, FileAccess.WRITE)
	if blocker != null:
		blocker.store_string("x")
		blocker.close()
	var failed: Dictionary = panel.export_stats(EXPORT_DIR.path_join("blocked").path_join("out.tsv"))
	export_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and ["mkdir_failed", "open_failed"].has(str(failed.get("error", "")))
			and panel.status_text().begins_with("Export failed: "),
		"export.io_failure"
	) and export_ok
	export_ok = _check(panel.export_requests() > 0, "export.requests") and export_ok

	# --- hidden/empty refusals release focus and skip the writer -----------
	_clipboard_log.clear()
	panel.set_clipboard_writer(Callable(self, "_record_clipboard"))
	panel.focus_export()
	panel.set_shown(false)
	empty_ok = _check(
		not panel.has_action_focus()
			and panel.copy_button().focus_mode == Control.FOCUS_NONE
			and panel.export_button().focus_mode == Control.FOCUS_NONE
			and not panel.copy_button().visible
			and not panel.export_button().visible,
		"empty.hidden_controls"
	) and empty_ok
	var hidden_copy: Dictionary = panel.copy_stats()
	empty_ok = _check(
		str(hidden_copy.get("status", "")) == "unavailable"
			and str(hidden_copy.get("reason", "")) == "hidden"
			and _clipboard_log.is_empty()
			and panel.status_text() == "Placement preview hidden; nothing to copy.",
		"empty.hidden_copy"
	) and empty_ok
	var hidden_export: Dictionary = panel.export_stats()
	empty_ok = _check(
		str(hidden_export.get("status", "")) == "unavailable"
			and str(hidden_export.get("error", "")) == "hidden"
			and panel.status_text() == "Placement preview hidden; nothing to export.",
		"empty.hidden_export"
	) and empty_ok
	panel.set_shown(true)
	panel.refresh({})
	var empty_copy: Dictionary = panel.copy_stats()
	empty_ok = _check(
		str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and panel.status_text() == "No placement stats to copy.",
		"empty.empty_copy"
	) and empty_ok
	var empty_export: Dictionary = panel.export_stats()
	empty_ok = _check(
		str(empty_export.get("status", "")) == "empty"
			and str(empty_export.get("error", "")) == "empty"
			and panel.status_text() == "No placement stats to export.",
		"empty.empty_export"
	) and empty_ok
	panel.refresh(_full_state())
	panel.clear_clipboard_writer()

	# --- focus ring, keyboard, and pad -------------------------------------
	focus_ok = _check(
		panel.copy_button().visible
			and not panel.copy_button().disabled
			and panel.copy_button().focus_mode == Control.FOCUS_ALL
			and panel.export_button().visible
			and not panel.export_button().disabled
			and panel.export_button().focus_mode == Control.FOCUS_ALL
			and panel.action_focus_neighbors_ok(),
		"focus.ring"
	) and focus_ok
	var requests_before := panel.copy_requests() + panel.export_requests()
	focus_ok = _check(panel.focus_copy() and panel.focused_action() == "copy", "focus.copy_owner") and focus_ok
	pad_ok = _check(panel.handle_pad("ui_right") and panel.focused_action() == "export", "pad.switch_right") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_accept") and panel.export_requests() > 0, "pad.accept_export") and pad_ok
	pad_ok = _check(panel.handle_pad("ui_left") and panel.focused_action() == "copy", "pad.switch_left") and pad_ok
	pad_ok = _check(panel.handle_key(KEY_ENTER) and panel.copy_requests() > 1, "pad.accept_copy") and pad_ok
	pad_ok = _check(panel.handle_key(KEY_C, false, true), "pad.ctrl_c") and pad_ok
	pad_ok = _check(panel.handle_key(KEY_B), "pad.cancel") and pad_ok
	pad_ok = _check(
		not panel.has_action_focus() and not panel.handle_key(KEY_ENTER),
		"pad.unfocused_falls_through"
	) and pad_ok
	pad_ok = _check(
		panel.copy_requests() + panel.export_requests() > requests_before,
		"pad.requests"
	) and pad_ok

	# --- EN/DE parity and bounded pseudo strings ---------------------------
	var en_header := "\t".join(PackedStringArray(header))
	var en_label: String = panel.row_label("blueprint")
	i18n.set_locale("de")
	panel.configure(i18n)
	var de_header: Array = panel.export_columns()
	i18n_ok = _check(
		"\t".join(PackedStringArray(de_header)) != en_header
			and str(de_header[0]) == "Feld"
			and str(de_header[1]) == "Bezeichnung"
			and str(de_header[2]) == "Wert"
			and str(de_header[3]) == "Fehlend",
		"i18n.header_de"
	) and i18n_ok
	i18n_ok = _check(
		panel.row_label("blueprint") == "Bauplan"
			and panel.row_label("blueprint") != en_label
			and panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren",
		"i18n.labels_de"
	) and i18n_ok
	i18n_ok = _check(
		panel.export_text() != en_text
			and panel.export_text().contains("# Platzierungsvorschau"),
		"i18n.text_de"
	) and i18n_ok

	var long_text := "«" + "Pseudo expanded placement stats text ".repeat(4) + "»"
	var pseudo_keys := [
		"base.ui.placement_stats.title",
		"base.ui.placement_stats.a11y.title",
		"base.ui.placement_stats.a11y.description",
		"base.ui.placement_stats.copy",
		"base.ui.placement_stats.copy_a11y",
		"base.ui.placement_stats.copy_desc",
		"base.ui.placement_stats.export",
		"base.ui.placement_stats.export_a11y",
		"base.ui.placement_stats.export_desc",
		"base.ui.placement_stats.status_a11y",
		"base.ui.placement_stats.export.column.field",
		"base.ui.placement_stats.export.column.label",
		"base.ui.placement_stats.export.column.value",
		"base.ui.placement_stats.export.column.missing",
		"base.ui.placement_stats.export.none",
		"base.ui.placement_stats.export.summary",
		"base.ui.placement_stats.copied",
		"base.ui.placement_stats.exported",
		"base.ui.placement_stats.missing.no_effect",
		"base.ui.placement_stats.missing.no_upkeep",
		"base.ui.placement_stats.system.timber_frame",
	]
	var pseudo_table := {}
	for key in pseudo_keys:
		pseudo_table[str(key)] = long_text
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.set_clipboard_writer(Callable(self, "_record_clipboard"))
	_clipboard_accept = true
	panel.copy_stats()
	var snapshot: Dictionary = panel.accessibility_snapshot()
	var a11y_ok := true
	for field in ["title", "panel", "description", "title_node", "copy", "export", "status_name"]:
		var value := str(snapshot.get(field, ""))
		a11y_ok = a11y_ok and value.length() <= A11Y_LIMIT and not value.contains("!base.")
	for field in ["copy_desc", "export_desc"]:
		var value := str(snapshot.get(field, ""))
		a11y_ok = a11y_ok and value.length() <= A11Y_DESC_LIMIT and not value.contains("!base.")
	for row in snapshot.get("rows", []):
		for field in ["label", "name", "description"]:
			var value := str((row as Dictionary).get(field, ""))
			a11y_ok = a11y_ok and value.length() <= A11Y_LIMIT \
				and not value.contains("!base.")
	i18n_ok = _check(a11y_ok, "i18n.pseudo_a11y_bounds") and i18n_ok
	i18n_ok = _check(
		panel.status_text().length() <= STATUS_LIMIT
			and not panel.status_text().contains("!base."),
		"i18n.pseudo_status_bounds"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(_full_state())
	panel.clear_clipboard_writer()
	i18n_ok = _check(panel.export_text() == en_text, "i18n.restore") and i18n_ok

	# --- read-only: no row/state/refresh mutation --------------------------
	var refreshes_before := panel.refresh_count()
	var values_before: Array = []
	for field in ROW_ORDER:
		values_before.append(panel.row_value(str(field)))
	var text_before: String = panel.export_text()
	panel.copy_stats()
	panel.export_stats()
	var values_after: Array = []
	for field in ROW_ORDER:
		values_after.append(panel.row_value(str(field)))
	readonly_ok = _check(
		values_after == values_before
			and panel.export_text() == text_before
			and panel.refresh_count() == refreshes_before,
		"readonly.unchanged"
	) and readonly_ok
	readonly_ok = _check(
		not DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(EXPORT_DIR).path_join("blocked")
				.path_join("out.tsv").get_base_dir()),
		"readonly.no_failed_dir"
	) and readonly_ok

	# A hidden panel refuses again and the final file still holds the export.
	panel.set_shown(false)
	var after_hide: Dictionary = panel.copy_stats()
	readonly_ok = _check(
		str(after_hide.get("status", "")) == "unavailable"
			and _read_file(final_path) == final_text,
		"readonly.hidden_refusal"
	) and readonly_ok
	panel.set_shown(true)

	_remove_dir(EXPORT_DIR)
	_report({
		"copy": copy_ok,
		"export": export_ok,
		"full": full_ok,
		"order": order_ok,
		"escape": escape_ok,
		"missing": missing_ok,
		"empty": empty_ok,
		"bounds": bounds_ok,
		"focus": focus_ok,
		"pad": pad_ok,
		"i18n": i18n_ok,
		"readonly": readonly_ok,
	})


func _flag(value: bool) -> int:
	return 1 if value else 0


func _report(flags: Dictionary) -> void:
	var all_ok := _failures.is_empty()
	for key in flags.keys():
		if not bool(flags[key]):
			all_ok = false
	var line := "PLACEMENT_STATS_EXPORT status=%s checks=%d copy=%d export=%d full=%d order=%d escape=%d missing=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d" % [
		"ok" if all_ok else "failed",
		_checks,
		_flag(flags["copy"]), _flag(flags["export"]), _flag(flags["full"]),
		_flag(flags["order"]), _flag(flags["escape"]), _flag(flags["missing"]),
		_flag(flags["empty"]), _flag(flags["bounds"]), _flag(flags["focus"]),
		_flag(flags["pad"]), _flag(flags["i18n"]), _flag(flags["readonly"]),
	]
	if all_ok:
		print(line)
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("PLACEMENT_STATS_EXPORT_FAIL %s" % failure)
	print(line)
	get_tree().quit(1)
