extends Node

## Headless contract for the read-only minimap Copy / Export TSV actions
## (docs/57 §5.14, docs/102 minimap row).
##
## Prints:
##   MINIMAP_EXPORT status=ok checks=<n> copy=1 export=1 full=1 layers=1 escape=1 absent=1 empty=1 bounds=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const Minimap = preload("res://minimap.gd")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const EXPORT_DIR := "user://minimap_export_smoke_exports"
const FAILURE_DIR := "user://minimap_export_smoke_fail"
const A11Y_NAME_MAX := 120
const A11Y_DESC_MAX := 240
const LIVE_MAX := 120
const STATUS_MAX := 160
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}
const EN_COLUMNS := [
	"Layer", "Section", "Field", "Value", "Unit", "Status", "Reason", "Missing",
]
const DE_COLUMNS := [
	"Ebene", "Abschnitt", "Feld", "Wert", "Einheit", "Status", "Grund", "Fehlt",
]

var _checks := 0
var _failures: PackedStringArray = []
var _roads: Dictionary = {}
var _placements: Dictionary = {}
var _services: Dictionary = {}
var _utilities: Dictionary = {}
var _traffic: Dictionary = {}
var _zones: Dictionary = {}
var _districts: Dictionary = {}
var _transit: Dictionary = {}
var _events: Dictionary = {}
var _camera := {"x": 180.0, "z": 130.0, "yaw_deg": 35.0}
var _calls := {}
var _recentre_calls := 0
var _world


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _flag(value: bool) -> int:
	return 1 if value else 0


func _pseudo_len(text: String) -> int:
	return maxi(text.length() + 2, ceili(float(text.length()) * 1.3))


func _near(a: float, b: float) -> bool:
	return absf(a - b) <= 0.001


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
		"count": 4,
		"placements": [
			_placement(1, Vector3(170.0, 40.0, 130.0), 6.0, 5.0, 6, 0),
			_placement(2, Vector3(300.0, 40.0, 130.0), 6.0, 5.0, 4, 0),
			_placement(3, Vector3(190.0, 40.0, 120.0), 8.0, 6.0, 0, 12),
			_placement(4, Vector3(200.0, 40.0, 140.0), 10.0, 8.0, 0, 0),
		],
	}
	_utilities = {
		"ok": true,
		"open": true,
		"sites": [
			{"kind": "water", "center_x": 170.0, "center_z": 130.0, "radius_m": 40.0, "build_days_remaining": 0.0},
			{"kind": "power", "center_x": 170.0, "center_z": 130.0, "radius_m": 40.0, "build_days_remaining": 0.0},
		],
	}
	_services = {
		"ok": true,
		"open": true,
		"sites": [
			{"kind": "school", "center_x": 170.0, "center_z": 130.0, "radius_m": 40.0, "build_days_remaining": 0.0},
		],
	}
	_traffic = {
		"ok": true,
		"flows": 3,
		"routed_flows": 3,
		"road_edges": [
			{"from": PackedInt32Array([170, 125]), "to": PackedInt32Array([210, 125]), "load": 200, "capacity": 1000},
			{"from": PackedInt32Array([180, 100]), "to": PackedInt32Array([180, 150]), "load": 800, "capacity": 1000},
			{"from": PackedInt32Array([160, 140]), "to": PackedInt32Array([200, 140]), "load": 1500, "capacity": 1000},
		],
	}
	_zones = {
		"ok": true,
		"cell_m": 4.0,
		"count": 4,
		"cells": [
			{"x": 42, "z": 31, "kind": "residential"},
			{"x": 43, "z": 31, "kind": "commercial"},
			{"x": 42, "z": 32, "kind": "industrial"},
			{"x": 44, "z": 32, "kind": "park"},
		],
		"counts": {"residential": 1, "commercial": 1, "industrial": 1, "park": 1},
	}
	_districts = {
		"ok": true,
		"districts_count": 2,
		"settlements_count": 2,
		"policies": [
			{"id": 1, "name": "Market", "center": PackedFloat32Array([185.0, 130.0]), "radius_m": 36.0},
			{"id": 2, "name": "North", "center": PackedFloat32Array([169.0, 125.0]), "radius_m": 48.0},
		],
		"settlements": [
			{"id": 1, "name": "Old Town", "center": PackedFloat32Array([169.0, 125.0]), "radius_m": 64.0},
			{"id": 2, "name": "Harbour", "center": PackedFloat32Array([190.0, 135.0]), "radius_m": 58.0},
		],
	}
	_transit = {
		"ok": true,
		"open": true,
		"count": 2,
		"riders": 14,
		"lines": [
			{"id": 2, "stops": PackedInt32Array([190, 125, 200, 125, 210, 130]), "capacity": 40, "headway_s": 600, "fare": 2.0, "checksum": "b"},
			{"id": 1, "stops": PackedInt32Array([170, 125, 180, 125]), "capacity": 40, "headway_s": 600, "fare": 2.0, "checksum": "a"},
		],
	}
	_events = {
		"ok": true,
		"open": true,
		"day": 3,
		"active": [
			{"id": 1, "kind": "market", "x": 170.0, "z": 125.0, "start_day": 1, "end_day": 4},
		],
		"upcoming": [
			{"id": 2, "kind": "festival", "cell": [190.0, 125.0], "start_day": 5, "end_day": 7},
		],
	}
	_calls = {
		"roads": 0, "placements": 0, "services": 0, "utilities": 0,
		"traffic": 0, "zones": 0, "districts": 0, "transit": 0, "events": 0,
		"camera": 0, "construction": 0,
	}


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


func _traffic_state(_cx: float, _cz: float, _radius: float) -> Dictionary:
	_calls["traffic"] = int(_calls.get("traffic", 0)) + 1
	return _traffic


func _zones_state() -> Dictionary:
	_calls["zones"] = int(_calls.get("zones", 0)) + 1
	return _zones


func _districts_state() -> Dictionary:
	_calls["districts"] = int(_calls.get("districts", 0)) + 1
	return _districts


func _transit_state() -> Dictionary:
	_calls["transit"] = int(_calls.get("transit", 0)) + 1
	return _transit


func _events_state() -> Dictionary:
	_calls["events"] = int(_calls.get("events", 0)) + 1
	return _events


func _zero_state() -> Dictionary:
	_calls["construction"] = int(_calls.get("construction", 0)) + 1
	return {"ok": false, "open": false}


func _camera_state() -> Dictionary:
	_calls["camera"] = int(_calls.get("camera", 0)) + 1
	return _camera


func _recentre_target(_point: Vector2) -> void:
	_recentre_calls += 1


func _configure_panel(panel, i18n) -> void:
	panel.size = Vector2(200.0, 200.0)
	panel.configure(
		i18n,
		Callable(self, "_roads_state"),
		Callable(self, "_placements_state"),
		Callable(self, "_camera_state"),
		Callable(self, "_recentre_target"),
		Callable(self, "_services_state"),
		Callable(self, "_utilities_state"),
		Callable(self, "_traffic_state"),
		Callable(self, "_zones_state"),
		Callable(self, "_districts_state"),
		Callable(self, "_transit_state"),
		Callable(self, "_zero_state"),
		Callable(self, "_events_state")
	)


func _row_for(rows: Array, section: String, field: String) -> Array:
	for raw in rows:
		var row: Array = raw
		if row.size() >= 8 and str(row[1]) == section and str(row[2]) == field:
			return row
	return []


func _dir_exists_abs(path: String) -> bool:
	return DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path))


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


func _reversed_dict(source: Dictionary) -> Dictionary:
	var out := {}
	var keys := source.keys()
	for index in range(keys.size() - 1, -1, -1):
		out[keys[index]] = source[keys[index]]
	return out


func _world_checksums(world) -> Dictionary:
	var core = world.core
	return {
		"placements": str(core.world_placement_checksum()),
		"roads": str(core.road_checksum()),
		"construction": str(core.construction_checksum()),
		"population": str(core.population_checksum()),
		"services": str(core.services_checksum()),
		"utilities": str(core.utilities_checksum()),
		"zones": str(core.zone_state(SEED).get("checksum", "")),
		"economy": str(core.economy_checksum()),
		"settlements": str(core.settlement_checksum()),
	}


func _run() -> void:
	var copy_ok := true
	var export_ok := true
	var full_ok := true
	var layers_ok := true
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
	MenuSettings.apply_reduced_motion(true)
	_build_fixtures()

	var i18n = WorldI18n.new()
	i18n.set_locale("en")
	var panel = Minimap.new()
	panel.name = "MinimapExportPanel"
	add_child(panel)
	await get_tree().process_frame
	_configure_panel(panel, i18n)
	panel.set_export_dir(EXPORT_DIR)
	var export_abs := ProjectSettings.globalize_path(panel.export_path())

	# --- defaults and closed refusals ----------------------------------------
	focus_ok = _check(
		panel.copy_button() != null and panel.export_button() != null
			and panel.copy_button().focus_mode == Control.FOCUS_ALL
			and panel.export_button().focus_mode == Control.FOCUS_ALL
			and not panel.copy_button().visible and panel.copy_button().disabled
			and not panel.export_button().visible and panel.export_button().disabled,
		"ui.hidden_closed"
	) and focus_ok
	export_ok = _check(
		panel.export_filename() == "minimap.tsv"
			and panel.export_path() == EXPORT_DIR.path_join("minimap.tsv")
			and export_abs.is_absolute_path()
			and panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"path.defaults"
	) and export_ok
	var closed_copy: Dictionary = panel.copy_minimap()
	empty_ok = _check(
		not bool(closed_copy.get("ok", true))
			and str(closed_copy.get("status", "")) == "unavailable"
			and str(closed_copy.get("reason", "")) == "closed"
			and str(closed_copy.get("text", "x")).is_empty()
			and panel.status_text() == "Minimap closed; nothing to copy."
			and panel.last_announcement_kind() == "copy",
		"empty.closed_copy"
	) and empty_ok
	var closed_export: Dictionary = panel.export_minimap()
	empty_ok = _check(
		not bool(closed_export.get("ok", true))
			and str(closed_export.get("status", "")) == "unavailable"
			and str(closed_export.get("error", "")) == "closed"
			and not bool(closed_export.get("written", true))
			and panel.status_text() == "Minimap closed; nothing to export."
			and not _dir_exists_abs(EXPORT_DIR),
		"empty.closed_export"
	) and empty_ok
	focus_ok = _check(not panel.focus_control("copy") and not panel.focus_control("export"),
		"focus.hidden_not_focusable") and focus_ok

	# --- open: actions, full model, copy/export ------------------------------
	panel.set_open(true)
	await get_tree().process_frame
	focus_ok = _check(
		panel.copy_button().visible and not panel.copy_button().disabled
			and panel.export_button().visible and not panel.export_button().disabled
			and panel.copy_button().text == "Copy"
			and panel.export_button().text == "Export TSV",
		"ui.visible_enabled"
	) and focus_ok
	var calls_before_export: Dictionary = _calls.duplicate(true)
	var text: String = panel.export_text()
	var rows: Array = panel.export_rows()
	var fx := i18n.format_float(180.0, 2)
	var fz := i18n.format_float(130.0, 2)
	var fz2 := i18n.format_float(1.0, 2)
	var f0 := i18n.format_float(0.0, 2)
	full_ok = _check(
		text.begins_with("# Minimap — Base · 2 roads · 4 buildings")
			and text.ends_with("\n") and not text.contains("\r")
			and text.contains(
				"# Map — camera %s, %s m · zoom %s× · pan %s, %s m · view " % [fx, fz, fz2, f0, f0]
			)
			and text.contains("# Legend — OK · ")
			and text.contains("\t".join(EN_COLUMNS) + "\n"),
		"full.summary_header"
	) and full_ok
	full_ok = _check(rows.size() > 20, "full.row_count") and full_ok
	var layer_id_row := _row_for(rows, "Map", "Layer ID")
	var layer_label_row := _row_for(rows, "Map", "Layer label")
	var camera_x_row := _row_for(rows, "Camera", "Camera X")
	var view_span_row := _row_for(rows, "View", "View span")
	var zoom_row := _row_for(rows, "View", "Zoom")
	var roads_row := _row_for(rows, "Counts", "Roads")
	var buildings_row := _row_for(rows, "Counts", "Buildings")
	var legend_row := _row_for(rows, "Legend", "road")
	full_ok = _check(
		str(layer_id_row[3]) == "base" and str(layer_label_row[3]) == "Base"
			and (str(camera_x_row[3]) == "180.00" or str(camera_x_row[3]) == "180,00"),
		"full.layer_meta"
	) and full_ok
	full_ok = _check(
		not str(view_span_row[3]).is_empty()
			and (str(zoom_row[3]) == "1.00" or str(zoom_row[3]) == "1,00"),
		"full.view_meta"
	) and full_ok
	full_ok = _check(
		str(roads_row[3]) == "2" and str(buildings_row[3]) == "4"
			and str(legend_row[3]) == "Road" and str(legend_row[4]) == "line",
		"full.counts_legend"
	) and full_ok
	full_ok = _check(_calls == calls_before_export, "full.no_source_reads") and full_ok

	var copy_before: int = panel.copy_requests()
	var copy_result: Dictionary = panel.copy_minimap()
	copy_ok = _check(panel.copy_requests() == copy_before + 1, "copy.requests") and copy_ok
	copy_ok = _check(
		bool(copy_result.get("ok", false))
			and str(copy_result.get("status", "")) == "unavailable"
			and not bool(copy_result.get("written", true))
			and not bool(copy_result.get("clipboard", true))
			and str(copy_result.get("reason", "")) == "headless"
			and DisplayServer.get_name() == "headless",
		"copy.headless_fallback"
	) and copy_ok
	copy_ok = _check(
		int(copy_result.get("rows", -1)) == rows.size()
			and str(copy_result.get("text", "")) == text
			and panel.last_copied_text() == text
			and panel.status_text() == "Clipboard unavailable; minimap legend recorded (%d rows)." % rows.size()
			and panel.status_text().length() <= STATUS_MAX
			and panel.last_announcement() == panel.status_text()
			and panel.last_announcement_kind() == "copy"
			and panel.live_region().accessibility_live == Minimap.A11Y_LIVE_POLITE
			and panel.live_region().modulate.a == 0.0,
		"copy.text_status_live"
	) and copy_ok
	copy_ok = _check(not FileAccess.file_exists(export_abs), "copy.no_file") and copy_ok

	var export_before: int = panel.export_requests()
	var exported: Dictionary = panel.export_minimap()
	export_ok = _check(panel.export_requests() == export_before + 1, "export.requests") and export_ok
	export_ok = _check(
		bool(exported.get("ok", false))
			and str(exported.get("status", "")) == "exported"
			and bool(exported.get("written", false))
			and int(exported.get("rows", -1)) == rows.size()
			and str(exported.get("path", "")) == export_abs
			and int(exported.get("bytes", -1)) == text.to_utf8_buffer().size()
			and str(exported.get("text", "")) == text,
		"export.result"
	) and export_ok
	export_ok = _check(
		FileAccess.file_exists(export_abs)
			and FileAccess.get_file_as_string(export_abs) == text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.file"
	) and export_ok
	export_ok = _check(
		panel.status_text() == "Exported minimap legend to minimap.tsv (%d rows)." % rows.size()
			and panel.status_text().length() <= STATUS_MAX
			and panel.last_announcement_kind() == "export"
			and panel.last_exported_text() == text
			and panel.last_export_path() == export_abs,
		"export.status"
	) and export_ok
	_write_text(export_abs, "OLD CONTENT\n")
	var overwritten: Dictionary = panel.export_minimap()
	export_ok = _check(
		bool(overwritten.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.overwrite"
	) and export_ok

	# Directory target refusal leaves the existing file untouched.
	var dir_target: Dictionary = panel.export_minimap(EXPORT_DIR + "/")
	export_ok = _check(
		not bool(dir_target.get("ok", true))
			and str(dir_target.get("status", "")) == "failed"
			and str(dir_target.get("error", "")) == "dir_target"
			and not bool(dir_target.get("written", true))
			and panel.status_text().begins_with("Export failed:")
			and panel.status_text().length() <= STATUS_MAX
			and FileAccess.get_file_as_string(export_abs) == text
			and not FileAccess.file_exists(export_abs + ".tmp"),
		"export.dir_target"
	) and export_ok
	var failure_abs := ProjectSettings.globalize_path(FAILURE_DIR)
	DirAccess.make_dir_recursive_absolute(failure_abs)
	var blocker := failure_abs.path_join("blocker")
	_write_text(blocker, "x")
	var failed: Dictionary = panel.export_minimap(blocker.path_join("minimap.tsv"))
	export_ok = _check(
		not bool(failed.get("ok", true))
			and str(failed.get("status", "")) == "failed"
			and str(failed.get("error", "")) in ["mkdir_failed", "open_failed"]
			and not FileAccess.file_exists(blocker.path_join("minimap.tsv"))
			and not FileAccess.file_exists(blocker.path_join("minimap.tsv.tmp"))
			and FileAccess.get_file_as_string(export_abs) == text,
		"export.failure_cleanup"
	) and export_ok
	var invalid_target: Dictionary = panel.export_minimap(blocker.path_join("nested").path_join("minimap.tsv"))
	export_ok = _check(
		not bool(invalid_target.get("ok", true))
			and str(invalid_target.get("error", "")) == "mkdir_failed"
			and not FileAccess.file_exists(blocker.path_join("nested")),
		"export.invalid_dir"
	) and export_ok
	DirAccess.remove_absolute(blocker)

	# --- payload key-order and focus independence ----------------------------
	var reordered_panel = Minimap.new()
	add_child(reordered_panel)
	await get_tree().process_frame
	var saved_roads := _roads
	var saved_placements := _placements
	var saved_camera := _camera
	_roads = _reversed_dict(_roads)
	_placements = _reversed_dict(_placements)
	_camera = _reversed_dict(_camera)
	_configure_panel(reordered_panel, i18n)
	reordered_panel.set_open(true)
	await get_tree().process_frame
	var reordered_text: String = reordered_panel.export_text()
	full_ok = _check(
		reordered_text == text, "full.key_order_independent"
	) and full_ok
	reordered_panel.queue_free()
	_roads = saved_roads
	_placements = saved_placements
	_camera = saved_camera
	await get_tree().process_frame
	panel.focus_control("export")
	var focus_text: String = panel.export_text()
	panel.focus_control("panel")
	var panel_text: String = panel.export_text()
	full_ok = _check(focus_text == text and panel_text == text, "full.focus_independent") and full_ok

	# --- all active layers ---------------------------------------------------
	var layer_markers := {
		"services": ["Counts", "Service sites", "3"],
		"traffic": ["Counts", "Loaded edges", "3"],
		"zones": ["Counts", "Residential", "1"],
		"districts": ["Counts", "Districts", "2"],
		"transit": ["Counts", "Transit lines", "2"],
		"events": ["Counts", "Active events", "1"],
	}
	for layer_name in Minimap.LAYER_ORDER:
		panel.set_layer(layer_name)
		var layer_rows: Array = panel.export_rows()
		var layer_text: String = panel.export_text()
		var id_row := _row_for(layer_rows, "Map", "Layer ID")
		var label_row := _row_for(layer_rows, "Map", "Layer label")
		layers_ok = _check(
			str(id_row[3]) == layer_name
				and not str(label_row[3]).is_empty()
				and bool(panel.copy_button().visible) and not panel.copy_button().disabled
				and bool(panel.export_button().visible) and not panel.export_button().disabled
				and not layer_text.contains("!base.ui."),
			"layers.active:%s" % layer_name
		) and layers_ok
		if layer_markers.has(layer_name):
			var spec: Array = layer_markers[layer_name]
			var marker_row := _row_for(layer_rows, spec[0], spec[1])
			layers_ok = _check(
				marker_row.size() >= 4 and str(marker_row[3]) == spec[2],
				"layers.count:%s" % layer_name
			) and layers_ok
		# Legend section has one row per modeled entry.
		var legend_count := 0
		for raw in layer_rows:
			if str((raw as Array)[1]) == "Legend":
				legend_count += 1
		layers_ok = _check(
			legend_count == panel.legend_entries().size() and legend_count > 0,
			"layers.legend:%s" % layer_name
		) and layers_ok
	panel.set_layer("base")

	# --- TSV escaping --------------------------------------------------------
	escape_ok = _check(
		panel.tsv_escape("Quote \"q\"\ttab\nline\rret")
			== "\"Quote \"\"q\"\"\ttab\nline\rret\"",
		"escape.field"
	) and escape_ok
	escape_ok = _check(
		panel.format_tsv(["A", "B"], [["x\ty", "he said \"hi\""], ["l1\nl2", "z\rw"]])
			== "A\tB\n\"x\ty\"\t\"he said \"\"hi\"\"\"\n\"l1\nl2\"\t\"z\rw\"\n",
		"escape.table"
	) and escape_ok
	var saved_entries: Array = panel._legend_entries.duplicate(true)
	var special_entries: Array = panel._legend_entries.duplicate(true)
	if not special_entries.is_empty():
		special_entries[0]["label"] = "A\tB \"q\"\nC\rD"
	panel._legend_entries = special_entries
	var escaped_text: String = panel.export_text()
	var escaped_label: String = panel.tsv_escape("A\tB \"q\"\nC\rD")
	escape_ok = _check(
		escaped_label.contains("\"\"") and escaped_text.contains("\t%s\t" % escaped_label)
			and escaped_text.ends_with("\n"),
		"escape.export_roundtrip"
	) and escape_ok
	panel._legend_entries = saved_entries
	panel.refresh()

	# --- absent / invalid / non-finite / wrong-type fields -------------------
	panel.set_layer("traffic")
	panel.refresh()
	var saved_state: Dictionary = panel._layer_state.duplicate(true)
	panel._layer_state = {
		"layer": "traffic",
		"available": true,
		"empty": false,
		"reason": "",
		"truncated": 0,
		"edges": "bad",
		"overloaded": -1,
		"peak": INF,
		"peak_text": 123,
		"legend": "Traffic: test",
	}
	var absent_rows: Array = panel.export_rows()
	var absent_text: String = panel.export_text()
	var edges_bad := _row_for(absent_rows, "Counts", "Traffic edges drawn")
	var loaded_missing := _row_for(absent_rows, "Counts", "Loaded edges")
	var overload_bad := _row_for(absent_rows, "Counts", "Overloaded edges")
	var peak_bad := _row_for(absent_rows, "Counts", "Peak ratio")
	var peak_text_bad := _row_for(absent_rows, "Counts", "Peak text")
	absent_ok = _check(
		edges_bad.size() >= 8 and str(edges_bad[3]) == "—"
			and str(edges_bad[7]).contains("wrong type"),
		"absent.wrong_type"
	) and absent_ok
	absent_ok = _check(
		loaded_missing.size() >= 8 and str(loaded_missing[3]) == "—"
			and str(loaded_missing[7]).contains("field absent"),
		"absent.absent"
	) and absent_ok
	absent_ok = _check(
		overload_bad.size() >= 8 and str(overload_bad[3]) == "—"
			and str(overload_bad[7]).contains("invalid value"),
		"absent.invalid"
	) and absent_ok
	absent_ok = _check(
		peak_bad.size() >= 8 and str(peak_bad[3]) == "—"
			and str(peak_bad[7]).contains("non-finite value"),
		"absent.non_finite"
	) and absent_ok
	absent_ok = _check(
		peak_text_bad.size() >= 8 and str(peak_text_bad[3]) == "—"
			and str(peak_text_bad[7]).contains("wrong type"),
		"absent.wrong_type_2"
	) and absent_ok
	absent_ok = _check(
		absent_text.contains("# Missing — ") and absent_text.contains("—"),
		"absent.summary"
	) and absent_ok
	panel._camera = {}
	var no_cam_rows: Array = panel.export_rows()
	var no_cam_x := _row_for(no_cam_rows, "Camera", "Camera X")
	absent_ok = _check(
		no_cam_x.size() >= 8 and str(no_cam_x[3]) == "—"
			and str(no_cam_x[7]).contains("camera unavailable"),
		"absent.camera"
	) and absent_ok
	panel._layer_state = saved_state
	_camera = saved_camera
	panel.refresh()

	# --- empty / unavailable / hidden refusals -------------------------------
	panel.set_layer("base")
	await get_tree().process_frame
	var file_before_refusal := FileAccess.get_file_as_string(export_abs)
	var saved_events := _events
	_events = {"ok": true, "open": true, "day": 3, "active": [], "upcoming": []}
	panel.set_layer("events")
	await get_tree().process_frame
	empty_ok = _check(
		panel.legend_status() == "empty"
			and not panel.copy_button().visible and panel.copy_button().disabled
			and not panel.export_button().visible and panel.export_button().disabled,
		"empty.buttons_hidden"
	) and empty_ok
	var empty_copy: Dictionary = panel.copy_minimap()
	var empty_copy_status: String = panel.status_text()
	var empty_export: Dictionary = panel.export_minimap()
	var empty_export_status: String = panel.status_text()
	empty_ok = _check(
		not bool(empty_copy.get("ok", true))
			and str(empty_copy.get("status", "")) == "empty"
			and str(empty_copy.get("reason", "")) == "empty"
			and empty_copy_status == "No modeled minimap legend to copy."
			and not bool(empty_export.get("ok", true))
			and str(empty_export.get("status", "")) == "empty"
			and str(empty_export.get("error", "")) == "empty"
			and empty_export_status == "No modeled minimap legend to export."
			and FileAccess.get_file_as_string(export_abs) == file_before_refusal,
		"empty.refusals"
	) and empty_ok
	_events = saved_events
	var saved_zones := _zones
	_zones = {"ok": false}
	panel.set_layer("zones")
	await get_tree().process_frame
	empty_ok = _check(
		panel.legend_status() == "unavailable"
			and not panel.copy_button().visible and panel.copy_button().disabled,
		"empty.unavailable_buttons"
	) and empty_ok
	var unavailable_copy: Dictionary = panel.copy_minimap()
	var unavailable_export: Dictionary = panel.export_minimap()
	empty_ok = _check(
		not bool(unavailable_copy.get("ok", true))
			and str(unavailable_copy.get("status", "")) == "unavailable"
			and str(unavailable_copy.get("reason", "")) == "unavailable"
			and not bool(unavailable_export.get("ok", true))
			and str(unavailable_export.get("error", "")) == "unavailable"
			and panel.status_text() == "Minimap legend unavailable; nothing to export."
			and FileAccess.get_file_as_string(export_abs) == file_before_refusal,
		"empty.unavailable_refusals"
	) and empty_ok
	_zones = saved_zones
	panel.set_layer("base")
	await get_tree().process_frame
	panel.visible = false
	await get_tree().process_frame
	var hidden_copy: Dictionary = panel.copy_minimap()
	var hidden_export: Dictionary = panel.export_minimap()
	empty_ok = _check(
		not bool(hidden_copy.get("ok", true))
			and str(hidden_copy.get("reason", "")) == "hidden"
			and panel.status_text() == "Minimap hidden; nothing to export."
			and not bool(hidden_export.get("ok", true))
			and str(hidden_export.get("error", "")) == "hidden"
			and FileAccess.get_file_as_string(export_abs) == file_before_refusal,
		"empty.hidden_refusals"
	) and empty_ok
	panel.visible = true
	await get_tree().process_frame
	empty_ok = _check(
		panel.copy_button().visible and not panel.copy_button().disabled
			and panel.export_button().visible and not panel.export_button().disabled,
		"empty.hidden_restore"
	) and empty_ok

	# --- bounds --------------------------------------------------------------
	panel.set_export_bounds(5, 0)
	var row_bounded: Dictionary = panel.export_minimap()
	bounds_ok = _check(
		not bool(row_bounded.get("ok", true))
			and str(row_bounded.get("status", "")) == "too_large"
			and str(row_bounded.get("error", "")) == "too_large"
			and panel.status_text() == "Minimap legend too large to export."
			and FileAccess.get_file_as_string(export_abs) == file_before_refusal,
		"bounds.rows_hook"
	) and bounds_ok
	panel.set_export_bounds(0, 20)
	var byte_bounded: Dictionary = panel.export_minimap()
	bounds_ok = _check(
		not bool(byte_bounded.get("ok", true))
			and str(byte_bounded.get("status", "")) == "too_large"
			and FileAccess.get_file_as_string(export_abs) == file_before_refusal,
		"bounds.bytes_hook"
	) and bounds_ok
	panel.set_export_bounds(0, 0)
	bounds_ok = _check(
		panel.export_limits().get("rows", -1) == 1024
			and panel.export_limits().get("bytes", -1) == 1048576,
		"bounds.restore"
	) and bounds_ok
	var many_entries: Array = []
	for index in 1100:
		many_entries.append({"id": "e%d" % index, "label": "Entry %d" % index, "kind": "rect"})
	var saved_legend_entries: Array = panel._legend_entries.duplicate(true)
	panel._legend_entries = many_entries
	var many_export: Dictionary = panel.export_minimap()
	bounds_ok = _check(
		not bool(many_export.get("ok", true))
			and str(many_export.get("status", "")) == "too_large"
			and FileAccess.get_file_as_string(export_abs) == file_before_refusal,
		"bounds.default_1024_rows"
	) and bounds_ok
	panel._legend_entries = saved_legend_entries

	# --- focus / keyboard / pad / click --------------------------------------
	panel.set_layer("base")
	await get_tree().process_frame
	panel.copy_button().release_focus()
	panel.export_button().release_focus()
	focus_ok = _check(panel.focus_control("panel"), "focus.panel_grab") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB)), "focus.tab_layer") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB)), "focus.tab_in") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB)), "focus.tab_out") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB)), "focus.tab_reset") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_TAB)), "focus.tab_copy") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "copy", "focus.copy_id") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_RIGHT)), "focus.right_switch") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "export", "focus.export_id") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_LEFT)), "focus.left_switch") and focus_ok
	focus_ok = _check(panel.focused_control_id() == "copy", "focus.copy_id_2") and focus_ok
	var copy_req: int = panel.copy_requests()
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_ENTER))
		and panel.copy_requests() == copy_req + 1 and panel.focused_control_id() == "copy",
		"focus.enter_copy") and focus_ok
	focus_ok = _check(panel.focus_control("export"), "focus.export_grab") and focus_ok
	var export_req: int = panel.export_requests()
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_SPACE))
		and panel.export_requests() == export_req + 1, "focus.space_export") and focus_ok
	export_req = panel.export_requests()
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_A))
		and panel.export_requests() == export_req + 1, "focus.a_export") and focus_ok
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_LEFT))
		and panel.focused_control_id() == "copy", "focus.left_back") and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_C, true))
		and panel.copy_requests() == copy_req + 1, "focus.ctrl_c_copy_button") and focus_ok
	focus_ok = _check(panel.focus_control("panel"), "focus.panel_for_ctrl_c") and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(panel.handle_key(KEY_C, false, true)
		and panel.copy_requests() == copy_req + 1, "focus.ctrl_c_panel") and focus_ok
	copy_req = panel.copy_requests()
	focus_ok = _check(panel.handle_focused_key(_key_event(KEY_C, true))
		and panel.copy_requests() == copy_req + 1, "focus.ctrl_c_panel_event") and focus_ok
	# Click activation through the real button signal.
	panel.focus_control("copy")
	copy_req = panel.copy_requests()
	panel.copy_button().pressed.emit()
	focus_ok = _check(panel.copy_requests() == copy_req + 1, "focus.click_copy") and focus_ok
	export_req = panel.export_requests()
	panel.export_button().pressed.emit()
	focus_ok = _check(panel.export_requests() == export_req + 1, "focus.click_export") and focus_ok
	# Focused pad navigation/activation.
	pad_ok = _check(panel.focus_control("copy"), "pad.copy_grab") and pad_ok
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_DPAD_RIGHT))
		and panel.focused_control_id() == "export", "pad.right_export") and pad_ok
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_DPAD_LEFT))
		and panel.focused_control_id() == "copy", "pad.left_copy") and pad_ok
	copy_req = panel.copy_requests()
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_A))
		and panel.copy_requests() == copy_req + 1, "pad.a_copy") and pad_ok
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_DPAD_RIGHT))
		and panel.handle_pad(_pad_button(JOY_BUTTON_A))
		and panel.export_requests() > export_req, "pad.a_export") and pad_ok
	focus_ok = _check(not panel.handle_key(KEY_F1) and not panel.handle_key(KEY_M),
		"focus.no_hotkey_leak") and focus_ok

	# --- EN/DE and pseudo-expanded bounds ------------------------------------
	panel.set_layer("base")
	panel.refresh()
	var en_copy_status := ""
	panel.copy_minimap()
	en_copy_status = panel.status_text()
	var en_export: Dictionary = panel.export_minimap()
	var en_export_status := panel.status_text()
	var en_text := str(en_export.get("text", ""))
	i18n_ok = _check(
		bool(en_export.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == en_text
			and en_text.begins_with("# Minimap — Base · ")
			and en_copy_status.contains("Clipboard")
			and en_export_status.begins_with("Exported minimap legend"),
		"i18n.en"
	) and i18n_ok
	i18n.set_locale("de")
	panel._apply_text()
	await get_tree().process_frame
	var de_copy: Dictionary = panel.copy_minimap()
	var de_copy_status: String = panel.status_text()
	var de_export: Dictionary = panel.export_minimap()
	var de_export_status: String = panel.status_text()
	var de_text := str(de_export.get("text", ""))
	i18n_ok = _check(
		panel.copy_button().text == "Kopieren"
			and panel.export_button().text == "TSV exportieren"
			and bool(de_copy.get("ok", false)) and bool(de_export.get("ok", false))
			and de_copy_status != en_copy_status
			and de_copy_status.contains("Zwischenablage")
			and de_export_status.contains("exportiert")
			and de_export_status != en_export_status
			and de_text.begins_with("# Minikarte — Basis · ")
			and de_text.contains("\t".join(DE_COLUMNS) + "\n")
			and not de_text.contains("!base.ui.")
			and FileAccess.get_file_as_string(export_abs) == de_text,
		"i18n.de"
	) and i18n_ok
	i18n.set_locale("en")
	var pseudo_table := {}
	var en_rows: Dictionary = WorldI18n.TABLES.get("en", {})
	for key in en_rows.keys():
		if str(key).begins_with("base.ui.minimap"):
			pseudo_table[key] = _pseudo_text(str(en_rows[key]))
	i18n.set_override_table(pseudo_table)
	panel._apply_text()
	await get_tree().process_frame
	var pseudo_copy: Dictionary = panel.copy_minimap()
	var pseudo_status: String = panel.status_text()
	var pseudo_export: Dictionary = panel.export_minimap()
	var pseudo_name: String = panel.copy_button().accessibility_name
	var pseudo_desc: String = panel.copy_button().accessibility_description
	var pseudo_export_name: String = panel.export_button().accessibility_name
	var pseudo_export_desc: String = panel.export_button().accessibility_description
	i18n_ok = _check(
		panel.copy_button().text.contains("«")
			and panel.export_button().text.contains("«")
			and pseudo_name.contains("«") and pseudo_desc.contains("«")
			and pseudo_export_name.contains("«") and pseudo_export_desc.contains("«")
			and pseudo_name.length() <= A11Y_NAME_MAX
			and pseudo_export_name.length() <= A11Y_NAME_MAX
			and pseudo_desc.length() <= A11Y_DESC_MAX
			and pseudo_export_desc.length() <= A11Y_DESC_MAX
			and not panel.copy_button().text.contains("!base.ui.")
			and not pseudo_name.contains("!base.ui."),
		"i18n.pseudo_labels"
	) and i18n_ok
	i18n_ok = _check(
		pseudo_status.length() <= LIVE_MAX
			and panel.last_announcement().length() <= LIVE_MAX
			and panel.live_region().text.length() <= LIVE_MAX
			and pseudo_status.length() <= STATUS_MAX
			and not pseudo_status.contains("!base.ui.")
			and bool(pseudo_copy.get("ok", false)) and bool(pseudo_export.get("ok", false))
			and FileAccess.get_file_as_string(export_abs) == panel.export_text(),
		"i18n.pseudo_bounds"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel._apply_text()
	panel.refresh()
	await get_tree().process_frame

	# --- real world: photo hide/refuse, hotkey routing, readonly -------------
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table({})
	_world._add_road(180, 125, 200, 125)
	var w_minimap = _world.minimap
	w_minimap.set_export_dir(EXPORT_DIR)
	w_minimap.set_open(true)
	await get_tree().process_frame
	w_minimap.refresh()
	var baseline_checksums := _world_checksums(_world)
	var save_path: String = _world.save_path
	var save_existed_before := FileAccess.file_exists(save_path)
	var save_before := save_path
	var save_before_bytes := FileAccess.get_file_as_string(save_before) if save_existed_before else ""
	var w_export_abs: String = ProjectSettings.globalize_path(w_minimap.export_path())
	focus_ok = _check(
		w_minimap.copy_button().visible and not w_minimap.copy_button().disabled
			and w_minimap.export_button().visible and not w_minimap.export_button().disabled,
		"world.actions_visible"
	) and focus_ok
	var w_layer: String = str(w_minimap.layer())
	var w_zoom: float = float(w_minimap.zoom())
	var w_pan: Vector2 = w_minimap.pan_offset()
	var w_view: Rect2 = w_minimap.view_rect()
	var w_legend_state: Array = w_minimap.legend_entries()
	var w_export: Dictionary = w_minimap.export_minimap()
	readonly_ok = _check(
		bool(w_export.get("ok", false))
			and FileAccess.get_file_as_string(w_export_abs) == w_minimap.export_text()
			and w_minimap.layer() == w_layer
			and is_equal_approx(w_minimap.zoom(), w_zoom)
			and w_minimap.pan_offset().is_equal_approx(w_pan)
			and w_minimap.view_rect() == w_view
			and w_minimap.legend_entries() == w_legend_state,
		"readonly.world_export_state"
	) and readonly_ok
	# Ctrl+C while the minimap owns focus copies and is consumed before world hotkeys.
	w_minimap.focus_control("panel")
	var w_copy_req: int = int(w_minimap.copy_requests())
	var ctrl_event := InputEventKey.new()
	ctrl_event.physical_keycode = KEY_C
	ctrl_event.keycode = KEY_C
	ctrl_event.pressed = true
	ctrl_event.ctrl_pressed = true
	_world._unhandled_input(ctrl_event)
	readonly_ok = _check(
		w_minimap.copy_requests() == w_copy_req + 1
			and w_minimap.last_copied_text() == w_minimap.export_text(),
		"readonly.world_ctrl_c_routed"
	) and readonly_ok
	# Photo mode hides and refuses Copy/Export without touching the final file.
	var photo_file_before: String = FileAccess.get_file_as_string(w_export_abs)
	readonly_ok = _check(_world._enter_photo_mode() and _world.photo_mode.is_active(),
		"world.photo_enter") and readonly_ok
	readonly_ok = _check(not w_minimap.visible, "world.photo_hidden") and readonly_ok
	var photo_copy: Dictionary = w_minimap.copy_minimap()
	var photo_export: Dictionary = w_minimap.export_minimap()
	readonly_ok = _check(
		not bool(photo_copy.get("ok", true))
			and str(photo_copy.get("reason", "")) == "hidden"
			and not bool(photo_export.get("ok", true))
			and str(photo_export.get("error", "")) == "hidden"
			and FileAccess.get_file_as_string(w_export_abs) == photo_file_before,
		"world.photo_refused"
	) and readonly_ok
	readonly_ok = _check(_world._exit_photo_mode() and not _world.photo_mode.is_active()
		and w_minimap.visible and w_minimap.layer() == w_layer,
		"world.photo_restored") and readonly_ok
	readonly_ok = _check(_world_checksums(_world) == baseline_checksums
		and FileAccess.file_exists(save_path) == save_existed_before
		and (not save_existed_before or FileAccess.get_file_as_string(save_path) == save_before_bytes),
		"readonly.world_checksums_save") and readonly_ok
	# Repeated copies/exports stay deterministic and read-only.
	var deterministic_text: String = panel.export_text()
	for _index in 4:
		panel.focus_control("export")
		panel.export_minimap()
		panel.focus_control("panel")
		panel.copy_minimap()
	readonly_ok = _check(
		panel.export_text() == deterministic_text
			and FileAccess.get_file_as_string(export_abs) == deterministic_text
			and _world_checksums(_world) == baseline_checksums,
		"readonly.deterministic"
	) and readonly_ok
	# Focused minimap local keys do not leak to the world.
	var world_layer_before: String = str(w_minimap.layer())
	w_minimap.focus_control("panel")
	var l_event := InputEventKey.new()
	l_event.physical_keycode = KEY_L
	l_event.keycode = KEY_L
	l_event.pressed = true
	_world._unhandled_input(l_event)
	readonly_ok = _check(w_minimap.layer() != world_layer_before,
		"readonly.world_l_routed") and readonly_ok
	w_minimap.set_layer(world_layer_before)
	w_minimap.set_open(false)

	# --- report --------------------------------------------------------------
	panel.queue_free()
	_world.queue_free()
	await get_tree().process_frame
	_remove_dir(EXPORT_DIR)
	_remove_dir(FAILURE_DIR)
	var flags := {
		"copy": copy_ok, "export": export_ok, "full": full_ok, "layers": layers_ok,
		"escape": escape_ok, "absent": absent_ok, "empty": empty_ok,
		"bounds": bounds_ok, "focus": focus_ok, "pad": pad_ok,
		"i18n": i18n_ok, "readonly": readonly_ok,
	}
	var all_ok := _failures.is_empty()
	for key in flags.keys():
		if not bool(flags[key]):
			all_ok = false
	if all_ok:
		print(
			"MINIMAP_EXPORT status=ok checks=%d copy=%d export=%d full=%d layers=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks, _flag(flags["copy"]), _flag(flags["export"]),
				_flag(flags["full"]), _flag(flags["layers"]), _flag(flags["escape"]),
				_flag(flags["absent"]), _flag(flags["empty"]), _flag(flags["bounds"]),
				_flag(flags["focus"]), _flag(flags["pad"]), _flag(flags["i18n"]),
				_flag(flags["readonly"]),
			]
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("MINIMAP_EXPORT_FAIL %s" % failure)
		print(
			"MINIMAP_EXPORT status=failed checks=%d copy=%d export=%d full=%d layers=%d escape=%d absent=%d empty=%d bounds=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks, _flag(flags["copy"]), _flag(flags["export"]),
				_flag(flags["full"]), _flag(flags["layers"]), _flag(flags["escape"]),
				_flag(flags["absent"]), _flag(flags["empty"]), _flag(flags["bounds"]),
				_flag(flags["focus"]), _flag(flags["pad"]), _flag(flags["i18n"]),
				_flag(flags["readonly"]),
			]
		)
		get_tree().quit(1)
