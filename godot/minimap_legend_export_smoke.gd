extends SceneTree

## Headless contract for the minimap legend key's Copy / Export TSV actions
## (docs/57 §5.14, docs/102 minimap row).
##
## Drives the real `minimap.gd` panel and its `minimap_legend.gd` export model:
##   copy    - injectable clipboard seam records the exact TSV; the headless
##             and seam-refused paths report an honest unavailable status
##   export  - atomic `minimap_legend.tsv` write under an injected directory,
##             deterministic overwrite, directory target, IO refusal
##   full    - every modeled symbol row in model order, including entries the
##             two-row display cap clips, independent of width and focus
##   escape  - tabs, newlines, carriage returns, quotes, and backslashes
##             round-trip through TSV without breaking the column count
##   absent  - malformed/missing symbol, label, kind, colors, outline, and
##             palette keys render `—` with a localized Missing reason
##   empty   - an empty/unavailable legend refuses Copy/Export and creates no
##             file
##   bounds  - 1,024-row / 1 MiB caps, tightened through the test hook, refuse
##             with honest `rows_cap` / `bytes_cap` reasons
##   focus   - the legend Copy/Export pair joins the minimap focus ring
##   pad     - D-pad moves/switches the ring and A/Enter/Space/click activate
##   i18n    - EN/DE headers and status differ with no raw keys; the pseudo
##             expansion stays within the 120-character a11y bound
##   readonly- copy/export never mutate the entries, legend, layer, view, or
##             source call counts
##
## Prints:
##   MINIMAP_LEGEND_EXPORT status=ok checks=<n> copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1

const WorldI18n = preload("res://world_i18n.gd")
const Minimap = preload("res://minimap.gd")
const MinimapLegend = preload("res://minimap_legend.gd")

const EXPORT_DIR := "user://minimap_legend_export_smoke_exports"
const FAILURE_DIR := "user://minimap_legend_export_smoke_fail"
const A11Y_NAME_MAX := 120
const A11Y_DESC_MAX := 240
const STATUS_MAX := 160
const EN_COLUMNS := [
	"Layer", "Symbol", "Label", "Kind", "Colors", "Outline", "Palette keys",
	"Visible", "Enabled", "Missing",
]
const DE_COLUMNS := [
	"Ebene", "Symbol", "Bezeichnung", "Art", "Farben", "Umrandung",
	"Palettenschlüssel", "Sichtbar", "Aktiv", "Fehlt",
]
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _failures: PackedStringArray = []
var _calls := {}
var _clipboard_text := ""
var _roads: Dictionary = {}
var _placements: Dictionary = {}
var _services: Dictionary = {}
var _utilities: Dictionary = {}
var _camera := {"x": 180.0, "z": 130.0, "yaw_deg": 35.0}
var _recentre_calls := 0


func _initialize() -> void:
	await _run()
	if _failures.is_empty():
		print(
			"MINIMAP_LEGEND_EXPORT status=ok checks=%d copy=1 export=1 full=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1"
			% _checks
		)
		quit(0)
		return
	for failure in _failures:
		printerr("MINIMAP_LEGEND_EXPORT_FAIL %s" % failure)
	print(
		"MINIMAP_LEGEND_EXPORT status=error checks=%d problem=%s"
		% [_checks, _failures[0]]
	)
	quit(1)


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _pseudo_len(text: String) -> int:
	return maxi(text.length() + 2, ceili(float(text.length()) * 1.3))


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


func _key_event(code: int, ctrl: bool = false, shift: bool = false) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	return event


func _pad_button(button_index: int) -> InputEventJoypadButton:
	var button := InputEventJoypadButton.new()
	button.button_index = button_index
	button.pressed = true
	return button


func _abs(path: String) -> String:
	return ProjectSettings.globalize_path(path)


func _dir_exists(path: String) -> bool:
	return DirAccess.dir_exists_absolute(_abs(path))


func _remove_dir(path: String) -> void:
	var abs_path := _abs(path)
	if not DirAccess.dir_exists_absolute(abs_path):
		return
	var dir := DirAccess.open(abs_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name != "." and name != "..":
			var child := abs_path.path_join(name)
			if DirAccess.dir_exists_absolute(child):
				_remove_dir(child)
			else:
				DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(abs_path)


func _write_text(path: String, text: String) -> void:
	var abs_path := _abs(path)
	DirAccess.make_dir_recursive_absolute(abs_path.get_base_dir())
	var file := FileAccess.open(abs_path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


func _hex(color: Color) -> String:
	return "#" + color.to_html(true)


func _placement(
	id: int, center: Vector3, width: float, depth: float, residents: int, jobs: int
) -> Dictionary:
	return {
		"id": id,
		"center": PackedFloat32Array([center.x, center.y, center.z]),
		"footprint": PackedFloat32Array([width, depth]),
		"resident_capacity": residents,
		"job_slots": jobs,
	}


func _build_fixtures() -> void:
	_roads = {
		"open": true,
		"count": 2,
		"roads": [
			{
				"id": 1,
				"start": PackedInt32Array([160, 125]),
				"end": PackedInt32Array([210, 125]),
				"width_m": 8,
			},
			{
				"id": 2,
				"start": PackedInt32Array([180, 100]),
				"end": PackedInt32Array([180, 150]),
				"width_m": 8,
			},
		],
	}
	_placements = {
		"open": true,
		"count": 2,
		"placements": [
			_placement(1, Vector3(170.0, 40.0, 130.0), 6.0, 5.0, 6, 0),
			_placement(2, Vector3(190.0, 40.0, 130.0), 8.0, 6.0, 0, 12),
		],
	}
	_services = {
		"ok": true,
		"open": true,
		"sites": [
			{
				"placement_id": 14, "kind": "school", "center_x": 170.0,
				"center_z": 130.0, "radius_m": 40.0, "build_days_remaining": 0.0,
			},
			{
				"placement_id": 15, "kind": "clinic", "center_x": 180.0,
				"center_z": 130.0, "radius_m": 40.0, "build_days_remaining": 0.0,
			},
		],
	}
	_utilities = {
		"ok": true,
		"open": true,
		"sites": [
			{
				"placement_id": 11, "kind": "water", "center_x": 170.0,
				"center_z": 130.0, "radius_m": 40.0, "build_days_remaining": 0.0,
			},
			{
				"placement_id": 12, "kind": "power", "center_x": 172.0,
				"center_z": 130.0, "radius_m": 40.0, "build_days_remaining": 0.0,
			},
		],
	}
	_calls = {"roads": 0, "placements": 0, "services": 0, "utilities": 0, "camera": 0}


func _roads_state() -> Dictionary:
	_calls["roads"] = int(_calls.get("roads", 0)) + 1
	return _roads


func _placements_state(_limit: int = Minimap.MAX_PLACEMENTS) -> Dictionary:
	_calls["placements"] = int(_calls.get("placements", 0)) + 1
	return _placements


func _services_state() -> Dictionary:
	_calls["services"] = int(_calls.get("services", 0)) + 1
	return _services


func _utilities_state() -> Dictionary:
	_calls["utilities"] = int(_calls.get("utilities", 0)) + 1
	return _utilities


func _camera_state() -> Dictionary:
	_calls["camera"] = int(_calls.get("camera", 0)) + 1
	return _camera


func _recentre_target(_point: Vector2) -> void:
	_recentre_calls += 1


func _calls_sig() -> String:
	return JSON.stringify(_calls)


func _symbol_rows(rows: Array) -> Array:
	var out: Array = []
	for row in rows:
		out.append(str((row as Array)[1]))
	return out


func _expected_visible_ids(panel) -> Array:
	var ids: Array = []
	for item in panel.legend_layout().get("entries", []):
		ids.append(str((item as Dictionary).get("id", "")))
	return ids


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

	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)
	_build_fixtures()

	var i18n = WorldI18n.new()
	i18n.set_locale("en")
	var panel = Minimap.new()
	panel.name = "MinimapLegendExportPanel"
	panel.size = Vector2(200.0, 200.0)
	root.add_child(panel)
	await process_frame
	panel.configure(
		i18n,
		Callable(self, "_roads_state"),
		Callable(self, "_placements_state"),
		Callable(self, "_camera_state"),
		Callable(self, "_recentre_target"),
		Callable(self, "_services_state"),
		Callable(self, "_utilities_state")
	)
	panel.set_legend_export_dir(EXPORT_DIR)
	var target_abs := _abs(panel.legend_export_path())

	# --- defaults and closed refusals ---------------------------------------
	focus_ok = _check(
		panel.legend_copy_button() != null and panel.legend_export_button() != null
			and panel.legend_copy_button().focus_mode == Control.FOCUS_ALL
			and panel.legend_export_button().focus_mode == Control.FOCUS_ALL
			and not panel.legend_copy_button().visible
			and panel.legend_copy_button().disabled
			and not panel.legend_export_button().visible
			and panel.legend_export_button().disabled,
		"ui.hidden_closed"
	) and focus_ok
	export_ok = _check(
		panel.legend_export_model().export_filename() == "minimap_legend.tsv"
			and panel.legend_export_path() == EXPORT_DIR.path_join("minimap_legend.tsv")
			and panel.legend_export_limits().get("rows", -1) == 1024
			and panel.legend_export_limits().get("bytes", -1) == 1048576,
		"path.defaults"
	) and export_ok
	var closed_copy: Dictionary = panel.copy_minimap_legend()
	empty_ok = _check(
		not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "unavailable"
			and str(closed_copy.get("reason", "")) == "closed"
			and panel.status_text() == "Minimap closed; nothing to copy."
			and panel.last_announcement_kind() == "copy",
		"empty.closed_copy"
	) and empty_ok
	var closed_export: Dictionary = panel.export_minimap_legend()
	empty_ok = _check(
		not bool(closed_export.get("ok", true))
			and str(closed_export.get("status", "")) == "unavailable"
			and str(closed_export.get("reason", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and panel.status_text() == "Minimap closed; nothing to export."
			and not _dir_exists(EXPORT_DIR),
		"empty.closed_export"
	) and empty_ok

	# --- open: actions, full model, copy/export ------------------------------
	panel.set_open(true)
	await process_frame
	focus_ok = _check(
		panel.legend_copy_button().visible
			and not panel.legend_copy_button().disabled
			and panel.legend_export_button().visible
			and not panel.legend_export_button().disabled
			and panel.legend_copy_button().text == "Copy"
			and panel.legend_export_button().text == "Export TSV",
		"ui.visible_enabled"
	) and focus_ok
	var entries_before: Array = panel.legend_control().legend_entries()
	var text: String = panel.legend_export_text()
	var rows: Array = panel.legend_export_rows()
	full_ok = _check(
		text.begins_with("# Base legend key — OK · ")
			and text.contains("\t".join(EN_COLUMNS) + "\n")
			and text.ends_with("\n") and not text.contains("\r"),
		"full.header"
	) and full_ok
	full_ok = _check(rows.size() == entries_before.size(), "full.row_count") and full_ok
	full_ok = _check(
		_symbol_rows(rows) == _symbol_ids(entries_before), "full.model_order"
	) and full_ok
	var first_entry: Dictionary = entries_before[0]
	var first_row: Array = rows[0]
	full_ok = _check(
		str(first_row[0]) == "Base"
			and str(first_row[2]) == str(first_entry.get("label", ""))
			and str(first_row[3]) == str(first_entry.get("kind", ""))
			and str(first_row[4]) == _hex(first_entry["colors"][0])
			and str(first_row[6]) == ", ".join(first_entry.get("palette_keys", []))
			and str(first_row[8]) == "Yes"
			and str(first_row[9]) == "—",
		"full.first_row"
	) and full_ok
	for row in rows:
		full_ok = _check((row as Array).size() == EN_COLUMNS.size(),
			"full.row_width") and full_ok

	# Multi-color symbols keep every color and their outline in the export.
	var legend = panel.legend_control()
	var saved_multi: Array = legend.legend_entries()
	legend.set_legend([
		{
			"id": "multi", "label": "Multi", "kind": "multi",
			"color": Color(1, 0, 0, 1),
			"colors": [Color(1, 0, 0, 1), Color(0, 1, 0, 1)],
			"outline": Color(0, 0, 1, 1), "palette_keys": ["a", "b"],
		},
	], "ok", "")
	var multi_rows: Array = legend.export_rows()
	full_ok = _check(
		multi_rows.size() == 1
			and str((multi_rows[0] as Array)[4])
				== _hex(Color(1, 0, 0, 1)) + ", " + _hex(Color(0, 1, 0, 1))
			and str((multi_rows[0] as Array)[5]) == _hex(Color(0, 0, 1, 1))
			and str((multi_rows[0] as Array)[6]) == "a, b",
		"full.multi_colors"
	) and full_ok
	legend.set_legend(saved_multi, "ok", "")

	# The two-row display cap clips entries on a narrow panel, but never the
	# exported model.
	panel.size = Vector2(40.0, 200.0)
	await process_frame
	var narrow_visible: Array = _expected_visible_ids(panel)
	var narrow_rows: Array = panel.legend_export_rows()
	full_ok = _check(
		_symbol_rows(narrow_rows) == _symbol_rows(rows)
			and narrow_rows.size() == rows.size(),
		"full.independent_of_width"
	) and full_ok
	full_ok = _check(narrow_visible.size() < entries_before.size(),
		"full.clipped_display") and full_ok
	for index in narrow_rows.size():
		var symbol := str((narrow_rows[index] as Array)[1])
		full_ok = _check(
			str((narrow_rows[index] as Array)[7]) == (
				"Yes" if narrow_visible.has(symbol) else "No"
			),
			"full.visible_flag"
		) and full_ok
	panel.size = Vector2(200.0, 200.0)
	await process_frame
	full_ok = _check(panel.legend_export_rows() == rows, "full.restored") and full_ok

	# Focus never changes the exported bytes.
	panel.focus_control("copy")
	var focus_text: String = panel.legend_export_text()
	panel.focus_control("legend_export")
	var legend_focus_text: String = panel.legend_export_text()
	panel.focus_control("panel")
	full_ok = _check(
		focus_text == text and legend_focus_text == text, "full.independent_of_focus"
	) and full_ok

	# Services layer exports its own modeled key.
	panel.set_layer("services")
	await process_frame
	var services_entries: Array = panel.legend_control().legend_entries()
	var services_rows: Array = panel.legend_export_rows()
	full_ok = _check(
		not services_entries.is_empty()
			and _symbol_rows(services_rows) == _symbol_ids(services_entries)
			and panel.legend_export_text().begins_with("# Services legend key — OK · ")
			and str((services_rows[0] as Array)[0]) == "Services",
		"full.services_layer"
	) and full_ok
	panel.set_layer("base")
	await process_frame
	full_ok = _check(panel.legend_export_rows() == rows, "full.base_restored") and full_ok

	# Copy: seam records the exact text; headless and refused seams stay honest.
	var copy_before: int = panel.legend_copy_requests()
	var seam_result: Dictionary = panel.copy_minimap_legend(
		Callable(self, "_record_clipboard")
	)
	copy_ok = _check(panel.legend_copy_requests() == copy_before + 1,
		"copy.requests") and copy_ok
	copy_ok = _check(
		bool(seam_result.get("ok", false))
			and str(seam_result.get("status", "")) == "copied"
			and bool(seam_result.get("written", false))
			and bool(seam_result.get("clipboard", false))
			and _clipboard_text == text
			and panel.legend_export_model().last_copied_text() == text,
		"copy.seam"
	) and copy_ok
	var headless_copy: Dictionary = panel.copy_minimap_legend()
	copy_ok = _check(
		bool(headless_copy.get("ok", false))
			and str(headless_copy.get("status", "")) == "unavailable"
			and str(headless_copy.get("reason", "")) == "headless"
			and not bool(headless_copy.get("written", true)),
		"copy.headless"
	) and copy_ok
	var refused_copy: Dictionary = panel.copy_minimap_legend(
		Callable(self, "_refuse_clipboard")
	)
	copy_ok = _check(
		str(refused_copy.get("status", "")) == "unavailable"
			and str(refused_copy.get("reason", "")) == "seam_refused",
		"copy.seam_refused"
	) and copy_ok

	# Export: atomic write, deterministic overwrite, directory target, IO refusal.
	var export_result: Dictionary = panel.export_minimap_legend()
	export_ok = _check(
		bool(export_result.get("ok", false))
			and str(export_result.get("status", "")) == "exported"
			and bool(export_result.get("written", false))
			and export_result.get("path", "") == target_abs
			and FileAccess.get_file_as_string(target_abs) == text
			and not FileAccess.file_exists(target_abs + ".tmp"),
		"export.atomic"
	) and export_ok
	_write_text(target_abs, "stale")
	panel.export_minimap_legend()
	export_ok = _check(FileAccess.get_file_as_string(target_abs) == text,
		"export.overwrite") and export_ok
	var dir_result: Dictionary = panel.export_minimap_legend(EXPORT_DIR + "/")
	export_ok = _check(
		bool(dir_result.get("ok", false))
			and str(dir_result.get("file", "")).ends_with("minimap_legend.tsv")
			and FileAccess.get_file_as_string(target_abs) == text,
		"export.directory_target"
	) and export_ok
	var keep := "keep"
	_write_text(FAILURE_DIR, keep)
	var failed: Dictionary = panel.export_minimap_legend(FAILURE_DIR + "/nested.tsv")
	export_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and ["mkdir_failed", "open_failed"].has(str(failed.get("reason", "")))
			and FileAccess.get_file_as_string(_abs(FAILURE_DIR)) == keep,
		"export.io_refusal"
	) and export_ok
	DirAccess.remove_absolute(_abs(FAILURE_DIR))

	# Bounds: row and byte caps refuse without touching the final file.
	var file_before := FileAccess.get_file_as_string(target_abs)
	panel.set_legend_export_bounds(1, 1_048_576)
	var rows_cap: Dictionary = panel.export_minimap_legend()
	panel.set_legend_export_bounds(1024, 8)
	var bytes_cap: Dictionary = panel.export_minimap_legend()
	panel.set_legend_export_bounds(0, 0)
	bounds_ok = _check(
		str(rows_cap.get("status", "")) == "too_large"
			and str(rows_cap.get("reason", "")) == "rows_cap"
			and str(bytes_cap.get("status", "")) == "too_large"
			and str(bytes_cap.get("reason", "")) == "bytes_cap"
			and FileAccess.get_file_as_string(target_abs) == file_before
			and panel.legend_export_limits().get("rows", -1) == 1024
			and panel.legend_export_limits().get("bytes", -1) == 1048576,
		"bounds.caps"
	) and bounds_ok

	# Escape: tabs/newlines/quotes/backslashes never break the table shape.
	var saved_entries: Array = legend.legend_entries()
	var messy_label := "A\tB \"q\"\nC\rD\\E"
	legend.set_legend([
		{
			"id": "messy", "label": messy_label, "kind": "rect",
			"color": Color(1, 0, 0, 1), "colors": [Color(1, 0, 0, 1)],
			"outline": null, "palette_keys": ["k\t1"],
		},
	], "ok", "")
	var escaped: String = MinimapLegend.escape_tsv(messy_label)
	var messy_table: String = MinimapLegend.format_tsv(["H"], [[messy_label]])
	escape_ok = _check(
		escaped == "\"A\tB \"\"q\"\"\nC\rD\\\\E\""
			and messy_table == "H\n" + escaped + "\n"
			and legend.export_text().contains(escaped),
		"escape.roundtrip"
	) and escape_ok

	# Absent: every malformed field is `—` with a localized reason.
	legend.set_legend([
		"not a dictionary",
		{
			"id": "bad_extra", "label": "Fine label", "kind": "rect",
			"colors": [Color(0, 1, 0, 1)], "outline": "bad",
			"palette_keys": "bad",
		},
		{"id": 5, "label": 7, "kind": 3, "colors": []},
	], "ok", "")
	var absent_rows: Array = legend.export_rows()
	absent_ok = _check(
		absent_rows.size() == 3
			and str((absent_rows[0] as Array)[1]) == "—"
			and str((absent_rows[0] as Array)[9]).to_lower().contains("symbol")
			and str((absent_rows[1] as Array)[1]) == "bad_extra"
			and str((absent_rows[1] as Array)[5]) == "—"
			and str((absent_rows[1] as Array)[6]) == "—"
			and str((absent_rows[1] as Array)[9]).contains("outline")
			and str((absent_rows[1] as Array)[9]).contains("palette")
			and str((absent_rows[2] as Array)[1]) == "—"
			and str((absent_rows[2] as Array)[4]) == "—"
			and str((absent_rows[2] as Array)[7]) == "No"
			and str((absent_rows[2] as Array)[8]) == "No"
			and not str((absent_rows[2] as Array)[9]).is_empty(),
		"absent.reasons"
	) and absent_ok

	# Empty: no modeled symbols refuse and create no file.
	var empty_target := EXPORT_DIR.path_join("empty.tsv")
	DirAccess.remove_absolute(_abs(empty_target))
	legend.set_legend([], "unavailable", "No data")
	panel._refresh_action_buttons()
	empty_ok = _check(
		not legend.export_available()
			and legend.export_text() == ""
			and str(legend.copy_export().get("status", "")) == "empty"
			and str(legend.export_tsv(empty_target).get("status", "")) == "empty"
			and not FileAccess.file_exists(_abs(empty_target))
			and not panel.legend_copy_button().visible
			and panel.legend_copy_button().disabled
			and not panel.legend_export_button().visible
			and panel.legend_export_button().disabled,
		"empty.model"
	) and empty_ok
	legend.set_legend(saved_entries, "ok", "")
	panel.refresh()
	await process_frame

	# --- focus / keyboard / pad / click --------------------------------------
	panel.set_layer("base")
	await process_frame
	var calls_before_actions = _calls.duplicate(true)
	var entries_before_actions: Array = panel.legend_control().legend_entries()
	var legend_status_before: String = panel.legend_status()
	var layer_before: String = str(panel.layer())
	var zoom_before: float = float(panel.zoom())
	for button in [
		panel.copy_button(), panel.export_button(),
		panel.legend_copy_button(), panel.legend_export_button(),
	]:
		button.release_focus()
	focus_ok = _check(panel.focus_control("legend_copy"),
		"focus.legend_copy_grab") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "legend_copy",
		"focus.legend_copy_id") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_RIGHT))
		and panel.focused_control_id() == "legend_export",
		"focus.right_switch") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_LEFT))
		and panel.focused_control_id() == "legend_copy",
		"focus.left_switch") and focus_ok
	var legend_copy_req: int = panel.legend_copy_requests()
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_ENTER))
		and panel.legend_copy_requests() == legend_copy_req + 1,
		"focus.enter_copy") and focus_ok
	var minimap_copy_req: int = panel.copy_requests()
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_C, true))
		and panel.legend_copy_requests() == legend_copy_req + 2
		and panel.copy_requests() == minimap_copy_req,
		"focus.ctrl_c_legend") and focus_ok
	panel.focus_control("export")
	minimap_copy_req = panel.copy_requests()
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_C, true))
		and panel.copy_requests() == minimap_copy_req + 1,
		"focus.ctrl_c_minimap") and focus_ok
	var export_req: int = panel.export_requests()
	panel.focus_control("export")
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_SPACE))
		and panel.export_requests() == export_req + 1,
		"focus.space_export") and focus_ok
	panel.legend_copy_button().pressed.emit()
	var legend_export_req: int = panel.legend_export_requests()
	panel.legend_export_button().pressed.emit()
	focus_ok = _check(panel.legend_export_requests() == legend_export_req + 1,
		"focus.click_export") and focus_ok

	pad_ok = _check(panel.focus_control("legend_copy"), "pad.grab") and pad_ok
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_DPAD_RIGHT))
		and panel.focused_control_id() == "legend_export",
		"pad.right") and pad_ok
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_DPAD_LEFT))
		and panel.focused_control_id() == "legend_copy",
		"pad.left") and pad_ok
	legend_copy_req = panel.legend_copy_requests()
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_A))
		and panel.legend_copy_requests() == legend_copy_req + 1,
		"pad.a_copy") and pad_ok
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_DPAD_DOWN))
		and panel.focused_control_id() == "legend_export",
		"pad.down") and pad_ok
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_DPAD_UP))
		and panel.focused_control_id() == "legend_copy",
		"pad.up") and pad_ok

	# --- readonly ------------------------------------------------------------
	readonly_ok = _check(
		_calls == calls_before_actions
			and panel.legend_control().legend_entries() == entries_before_actions
			and panel.legend_status() == legend_status_before
			and str(panel.layer()) == layer_before
			and is_equal_approx(float(panel.zoom()), zoom_before)
			and _recentre_calls == 0
			and panel.legend_export_text() == text,
		"readonly.unchanged"
	) and readonly_ok

	# --- EN / DE / pseudo bounds ---------------------------------------------
	panel.set_layer("base")
	panel.refresh()
	await process_frame
	var en_text: String = panel.legend_export_text()
	i18n.set_locale("de")
	panel._apply_text()
	await process_frame
	var de_text: String = panel.legend_export_text()
	var de_columns: Array = panel.legend_export_columns()
	var de_copy_status := ""
	panel.copy_minimap_legend()
	de_copy_status = panel.status_text()
	i18n_ok = _check(
		de_columns == DE_COLUMNS
			and de_text != en_text
			and de_text.begins_with("# Basis-Legende — ")
			and de_text.contains("\t".join(DE_COLUMNS) + "\n")
			and not de_text.contains("!base.ui.")
			and de_copy_status != ""
			and de_copy_status.contains("Zwischenablage"),
		"i18n.de"
	) and i18n_ok
	i18n.set_locale("en")
	panel._apply_text()
	await process_frame
	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.minimap"):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	i18n.set_override_table(pseudo_table)
	panel._apply_text()
	await process_frame
	var pseudo_copy_status := ""
	panel.copy_minimap_legend()
	pseudo_copy_status = panel.status_text()
	var pseudo_name: String = panel.legend_copy_button().accessibility_name
	var pseudo_desc: String = panel.legend_copy_button().accessibility_description
	var pseudo_export_name: String = panel.legend_export_button().accessibility_name
	var pseudo_export_desc: String = panel.legend_export_button().accessibility_description
	i18n_ok = _check(
		pseudo_name.contains("«") and pseudo_desc.contains("«")
			and pseudo_export_name.contains("«") and pseudo_export_desc.contains("«")
			and _pseudo_len(pseudo_name) <= A11Y_NAME_MAX
			and _pseudo_len(pseudo_export_name) <= A11Y_NAME_MAX
			and _pseudo_len(pseudo_desc) <= A11Y_DESC_MAX
			and _pseudo_len(pseudo_export_desc) <= A11Y_DESC_MAX
			and not pseudo_name.contains("!base.ui.")
			and not pseudo_desc.contains("!base.ui.")
			and pseudo_copy_status.length() <= STATUS_MAX
			and not pseudo_copy_status.contains("!base.ui."),
		"i18n.pseudo"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel._apply_text()
	panel.refresh()
	await process_frame

	panel.set_open(false)
	panel.queue_free()
	await process_frame

	_check(copy_ok, "copy_aggregate")
	_check(export_ok, "export_aggregate")
	_check(full_ok, "full_aggregate")
	_check(escape_ok, "escape_aggregate")
	_check(absent_ok, "absent_aggregate")
	_check(empty_ok, "empty_aggregate")
	_check(bounds_ok, "bounds_aggregate")
	_check(focus_ok, "focus_aggregate")
	_check(pad_ok, "pad_aggregate")
	_check(i18n_ok, "i18n_aggregate")
	_check(readonly_ok, "readonly_aggregate")


func _symbol_ids(entries: Array) -> Array:
	var ids: Array = []
	for entry in entries:
		ids.append(str((entry as Dictionary).get("id", "")))
	return ids


func _record_clipboard(text: String) -> bool:
	_clipboard_text = text
	return true


func _refuse_clipboard(_text: String) -> bool:
	return false
