extends Node

## Headless RTL mirroring contract for the standalone developer mod/pack
## manager (`godot/mod_manager.tscn`; docs/16 §11c, docs/06).
##
## The mod manager is English-only developer text (GD-03), so no localized
## keys are invented here. Language packs still supply direction: install an
## isolated RTL pack (`ar`, explicit `"direction": "rtl"`) plus an explicit LTR
## pack (`fr`) and drive the real scene with the real two-pack fixture and an
## isolated `mods.cfg`.
##
## Checks:
## - EN baseline: LTR root/columns/toolbar/footer/rows/errors, exact geometry,
##   fixture values, and a baseline selection;
## - DE and unsupported neutral locales stay LTR; an explicit LTR pack wins;
## - RTL pack (`ar`): full-rect root, columns, toolbar/footer rows, list/detail
##   panels, rows, buttons, status, and error sections mirror exactly; path and
##   config strings stay LTR-layout; pack ids/versions/namespaces, row/detail
##   text, and config values stay verbatim;
## - keyboard/gamepad focus moves, focus ring owner, and focus labels stay
##   functional under RTL;
## - Save/Reset/Reload buttons, row toggles, and selection persistence work
##   under RTL with isolated config files;
## - world-save mismatch refusal still opens the existing ContentMismatch child
##   overlay, mirrored by the active direction, with bridge code/message raw;
## - BACK to EN restores exact LTR geometry and unchanged labels/values.
##
## Run with:
##   godot --headless --fixed-fps 60 --path godot res://rtl_mod_manager_smoke.tscn \
##     -- --mods-json /abs/packs.json --mods-cfg /tmp/opencode/.../mods.cfg
##
## `scripts/smoke_rtl_mod_manager.sh` runs this contract and asserts:
##   RTL_MOD_MANAGER status=ok checks=<n> en=1 rtl=1 values=1 mirror=1 \
##     focus=1 selection=1 mismatch=1 restore=1 i18n=1
## plus `RTL_MOD_MANAGER_SMOKE OK`.

const ModManagerScene = preload("res://mod_manager.tscn")
const WorldI18n = preload("res://world_i18n.gd")

const PACK_DIR_NAME := "rtl_mod_manager_packs"
const VIEWPORT := Vector2i(1920, 1080)

const INHERITED_CONTROLS := [
	"root_box", "toolbar_panel", "toolbar_row", "payload_label",
	"save", "reset", "check", "reload", "focus_label", "state",
	"columns", "list_panel", "list_scroll", "list_box", "rows_box",
	"detail_scroll", "detail_panel", "detail_box", "detail_title",
	"detail_id", "detail_version", "detail_namespace", "detail_requires",
	"detail_provides", "detail_path", "detail_status", "errors_title",
	"errors_list", "footer_row", "footer", "message",
]
const MIRROR_KEYS := [
	"root_box", "toolbar_panel", "toolbar_row", "payload_label", "path",
	"save", "reset", "check", "reload", "focus_label", "state",
	"columns", "list_panel", "list_scroll", "list_box", "rows_box",
	"detail_scroll", "detail_panel", "detail_box", "detail_title",
	"detail_id", "detail_version", "detail_namespace", "detail_requires",
	"detail_provides", "detail_path", "detail_status", "errors_title",
	"errors_list", "footer_row", "footer", "message",
]
const TEXT_KEYS := [
	"title", "subtitle", "path", "save", "reset", "check", "reload",
	"focus_label", "state", "detail_title", "detail_id", "detail_version",
	"detail_namespace", "detail_requires", "detail_provides", "detail_path",
	"detail_status", "errors_title", "footer", "message",
]

var _checks := 0
var _failures: PackedStringArray = PackedStringArray()
var _panel
var _pack_dir := ""
var _cfg := ""
var _fixture := ""

var _baseline_rects: Dictionary = {}
var _baseline_row_rects: Array = []
var _baseline_texts: Dictionary = {}
var _baseline_rows: Array = []
var _baseline_errors: Array = []
var _baseline_a11y: Dictionary = {}
var _baseline_width := 0.0


func _ready() -> void:
	get_window().size = VIEWPORT
	await get_tree().process_frame
	await _run()


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _arg_value(args: PackedStringArray, prefix: String) -> String:
	for arg in args:
		if arg.begins_with(prefix):
			return arg.trim_prefix(prefix)
	return ""


func _parse_args() -> void:
	var args := OS.get_cmdline_user_args()
	var index := 0
	while index < args.size():
		var arg: String = args[index]
		if arg == "--mods-json" and index + 1 < args.size():
			index += 1
			_fixture = args[index]
		elif arg == "--mods-cfg" and index + 1 < args.size():
			index += 1
			_cfg = args[index]
		index += 1


func _frames(count: int = 2) -> void:
	for _index in count:
		await get_tree().process_frame


func _rect(control) -> Rect2:
	if control == null or not (control is Control) or not is_instance_valid(control):
		return Rect2()
	return (control as Control).get_global_rect()


func _mirrored_x(en: Rect2, rtl: Rect2, width: float, tolerance := 1.0) -> bool:
	return absf(rtl.position.x - (width - en.end.x)) <= tolerance \
		and absf(rtl.size.x - en.size.x) <= tolerance


func _inside_horizontal(rect: Rect2, width: float, tolerance := 1.0) -> bool:
	return rect.position.x >= -tolerance and rect.end.x <= width + tolerance


func _has_bidi(text: String) -> bool:
	return text.contains("\u2067") and text.contains("\u2069")


func _write_file(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(text)
	file.close()


func _write_pack(path: String, data: Dictionary) -> void:
	_write_file(path, JSON.stringify(data))


func _remove_dir_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		var child := path.path_join(name)
		if dir.current_is_dir():
			_remove_dir_tree(child)
		else:
			DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _setup_isolated_state() -> void:
	if _fixture.is_empty():
		_fixture = "res://tests/mod_manager/packs.json"
	if _cfg.is_empty():
		_cfg = OS.get_user_data_dir().path_join(PACK_DIR_NAME).path_join("mods.cfg")
	var cfg_abs := ProjectSettings.globalize_path(_cfg)
	var cfg_dir := cfg_abs.get_base_dir()
	DirAccess.make_dir_recursive_absolute(cfg_dir)
	for name in ["mods.cfg", "world.json"]:
		var path := cfg_dir.path_join(name)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)

	_pack_dir = OS.get_user_data_dir().path_join(PACK_DIR_NAME)
	_remove_dir_tree(_pack_dir)
	DirAccess.make_dir_recursive_absolute(_pack_dir)
	# Explicit RTL pack direction drives mirroring while English labels fall
	# back verbatim; the fr pack proves an explicit LTR override stays LTR.
	_write_pack(_pack_dir.path_join("ar.json"), {
		"code": "ar",
		"name": "RTL mod manager smoke",
		"version": 1,
		"direction": "rtl",
		"keys": {"base.ui.menu.title": "RTL mod manager smoke"},
	})
	_write_pack(_pack_dir.path_join("fr.json"), {
		"code": "fr",
		"name": "LTR mod manager override",
		"version": 1,
		"direction": "ltr",
		"keys": {"base.ui.menu.title": "LTR mod manager smoke"},
	})
	WorldI18n.set_language_pack_dir(_pack_dir, true)


func _controls() -> Dictionary:
	var rows_box: Control = _panel._rows_box
	var list_scroll: Control = rows_box.get_parent()
	var list_box: Control = list_scroll.get_parent()
	var list_panel: Control = list_box.get_parent()
	var columns: Control = list_panel.get_parent()
	var detail_box: Control = _panel._detail_title.get_parent()
	var detail_panel: Control = detail_box.get_parent()
	var detail_scroll: Control = detail_panel.get_parent()
	var toolbar_row: Control = _panel._save_button.get_parent()
	var toolbar_panel: Control = toolbar_row.get_parent()
	var footer_row: Control = _panel._footer_label.get_parent()
	var payload_label: Control = _panel._path_label.get_parent().get_child(0)
	return {
		"root": _panel,
		"root_box": _panel._title_label.get_parent(),
		"toolbar_panel": toolbar_panel,
		"toolbar_row": toolbar_row,
		"payload_label": payload_label,
		"path": _panel._path_label,
		"save": _panel._save_button,
		"reset": _panel._reset_button,
		"check": _panel._check_button,
		"reload": _panel._reload_button,
		"focus_label": _panel._focus_label,
		"state": _panel._state_label,
		"columns": columns,
		"list_panel": list_panel,
		"list_scroll": list_scroll,
		"list_box": list_box,
		"rows_box": rows_box,
		"detail_scroll": detail_scroll,
		"detail_panel": detail_panel,
		"detail_box": detail_box,
		"detail_title": _panel._detail_title,
		"detail_id": _panel._detail_id,
		"detail_version": _panel._detail_version,
		"detail_namespace": _panel._detail_namespace,
		"detail_requires": _panel._detail_requires,
		"detail_provides": _panel._detail_provides,
		"detail_path": _panel._detail_path,
		"detail_status": _panel._detail_status,
		"errors_title": _panel._errors_title,
		"errors_list": _panel._errors_list,
		"footer_row": footer_row,
		"footer": _panel._footer_label,
		"message": _panel._message_label,
	}


func _capture_rects() -> Dictionary:
	var rects := {}
	var controls := _controls()
	for key in MIRROR_KEYS:
		rects[key] = _rect(controls[key])
	return rects


func _capture_row_rects() -> Array:
	var rects: Array = []
	for row in _panel._rows:
		rects.append(_rect(row))
	return rects


func _capture_texts() -> Dictionary:
	var texts := {}
	texts["title"] = str(_panel._title_label.text)
	texts["subtitle"] = str(_panel._subtitle_label.text)
	texts["path"] = str(_panel._path_label.text)
	texts["save"] = str(_panel._save_button.text)
	texts["reset"] = str(_panel._reset_button.text)
	texts["check"] = str(_panel._check_button.text)
	texts["reload"] = str(_panel._reload_button.text)
	texts["focus_label"] = str(_panel._focus_label.text)
	texts["state"] = str(_panel._state_label.text)
	texts["detail_title"] = str(_panel._detail_title.text)
	texts["detail_id"] = str(_panel._detail_id.text)
	texts["detail_version"] = str(_panel._detail_version.text)
	texts["detail_namespace"] = str(_panel._detail_namespace.text)
	texts["detail_requires"] = str(_panel._detail_requires.text)
	texts["detail_provides"] = str(_panel._detail_provides.text)
	texts["detail_path"] = str(_panel._detail_path.text)
	texts["detail_status"] = str(_panel._detail_status.text)
	texts["errors_title"] = str(_panel._errors_title.text)
	texts["footer"] = str(_panel._footer_label.text)
	texts["message"] = str(_panel._message_label.text)
	return texts


func _capture_a11y() -> Dictionary:
	var snap: Dictionary = _panel.accessibility_snapshot()
	var out := {}
	for key in ["title", "subtitle", "path", "focus", "list", "detail_title",
		"detail_id", "detail_version", "detail_namespace", "detail_requires",
		"detail_provides", "detail_path", "detail_status", "errors_title",
		"errors", "save_selection", "reset_selection", "check_world",
		"reload", "footer", "state", "message"]:
		var entry: Dictionary = snap["entries"].get(key, {})
		out[key] = {
			"name": str(entry.get("name", "")),
			"description": str(entry.get("description", "")),
		}
	var toggles: Array = []
	for entry in snap.get("toggles", []):
		toggles.append({
			"name": str((entry as Dictionary).get("name", "")),
			"description": str((entry as Dictionary).get("description", "")),
		})
	out["toggles"] = toggles
	return out


func _check_texts_match_baseline(phase: String, keys: Array = [], skip_message := false) -> void:
	var texts := _capture_texts()
	var check_keys: Array = keys if not keys.is_empty() else TEXT_KEYS
	for key in check_keys:
		if skip_message and key == "message":
			continue
		_check(
			str(texts[key]) == str(_baseline_texts[key]),
			"%s.text_%s" % [phase, str(key)]
		)
	_check(_panel._row_texts() == _baseline_rows, phase + ".rows_text")
	_check(_panel._error_texts() == _baseline_errors, phase + ".errors_text")


func _check_direction(phase: String, expect_rtl: bool) -> void:
	var expected_layout := (
		Control.LAYOUT_DIRECTION_RTL if expect_rtl else Control.LAYOUT_DIRECTION_LTR
	)
	_check(_panel.layout_direction == expected_layout, phase + ".root_layout")
	_check(_panel.is_layout_rtl() == expect_rtl, phase + ".root_effective")
	_check(
		_panel.ui_direction() == ("rtl" if expect_rtl else "ltr"),
		phase + ".ui_direction"
	)
	var controls := _controls()
	for key in INHERITED_CONTROLS:
		var control = controls[key]
		if not (control is Control) or not is_instance_valid(control):
			_check(false, "%s.%s_missing" % [phase, str(key)])
			continue
		_check(
			(control as Control).is_layout_rtl() == expect_rtl,
			"%s.%s_dir" % [phase, str(key)]
		)
	# Path stays LTR-layout in every direction.
	var path: Label = _panel._path_label
	_check(
		path.layout_direction == Control.LAYOUT_DIRECTION_LTR
			and not path.is_layout_rtl()
			and path.text_direction == Control.TEXT_DIRECTION_LTR,
		phase + ".path_ltr"
	)
	# Rows inherit the mirrored layout but keep LTR text flow for ids/versions.
	for index in _panel._rows.size():
		var row: CheckButton = _panel._rows[index]
		_check(row.is_layout_rtl() == expect_rtl, "%s.row_%d_dir" % [phase, index])
		_check(
			row.text_direction == Control.TEXT_DIRECTION_LTR,
			"%s.row_%d_text_ltr" % [phase, index]
		)
	# Data/status labels keep explicit LTR text flow while their boxes mirror.
	for key in [
		"_detail_title", "_detail_id", "_detail_version", "_detail_namespace",
		"_detail_requires", "_detail_provides", "_detail_path", "_detail_status",
		"_state_label", "_message_label", "_errors_title", "_focus_label",
	]:
		var control = _panel.get(key)
		if control is Control:
			_check(
				(control as Control).text_direction == Control.TEXT_DIRECTION_LTR,
				"%s.%s_text_ltr" % [phase, key]
			)


func _check_order(phase: String, expect_ltr: bool) -> void:
	var controls := _controls()
	var list_x := _rect(controls["list_panel"]).position.x
	var detail_x := _rect(controls["detail_scroll"]).position.x
	var payload_x := _rect(controls["payload_label"]).position.x
	var path_x := _rect(controls["path"]).position.x
	var save_x := _rect(controls["save"]).position.x
	var reset_x := _rect(controls["reset"]).position.x
	var reload_x := _rect(controls["reload"]).position.x
	var state_x := _rect(controls["state"]).position.x
	var footer_x := _rect(controls["footer"]).position.x
	var message_x := _rect(controls["message"]).position.x
	var row0 := _rect(_panel._rows[0])
	var row1 := _rect(_panel._rows[1])
	if expect_ltr:
		_check(list_x < detail_x, phase + ".columns_ltr")
		_check(payload_x < path_x and path_x < save_x, phase + ".toolbar_ltr")
		_check(save_x < reset_x and reset_x < reload_x and reload_x < state_x,
			phase + ".buttons_ltr")
		_check(footer_x < message_x, phase + ".footer_ltr")
	else:
		_check(list_x > detail_x, phase + ".columns_rtl")
		_check(payload_x > path_x and path_x > save_x, phase + ".toolbar_rtl")
		_check(save_x > reset_x and reset_x > reload_x and reload_x > state_x,
			phase + ".buttons_rtl")
		_check(footer_x > message_x, phase + ".footer_rtl")
	# Discovered row order never reverses vertically.
	_check(row0.position.y < row1.position.y, phase + ".row_order")
	var title_y := _rect(_panel._detail_title).position.y
	var status_y := _rect(_panel._detail_status).position.y
	_check(title_y < status_y, phase + ".detail_order")


func _check_geometry_matches_baseline(
	phase: String, skip_keys: Array = []
) -> void:
	var controls := _controls()
	for key in MIRROR_KEYS:
		if skip_keys.has(key):
			continue
		var now := _rect(controls[key])
		var en: Rect2 = _baseline_rects[key]
		_check(
			absf(now.position.x - en.position.x) <= 0.75
				and absf(now.position.y - en.position.y) <= 0.75
				and absf(now.size.x - en.size.x) <= 0.75
				and absf(now.size.y - en.size.y) <= 0.75,
			"%s.%s_geometry" % [phase, str(key)]
		)
	var rows := _capture_row_rects()
	_check(rows.size() == _baseline_row_rects.size(), phase + ".row_rect_count")
	if rows.size() == _baseline_row_rects.size():
		for index in rows.size():
			var now: Rect2 = rows[index]
			var en: Rect2 = _baseline_row_rects[index]
			_check(
				absf(now.position.x - en.position.x) <= 0.75
					and absf(now.position.y - en.position.y) <= 0.75
					and absf(now.size.x - en.size.x) <= 0.75
					and absf(now.size.y - en.size.y) <= 0.75,
				"%s.row_%d_geometry" % [phase, index]
			)


func _check_mirrored_geometry(phase: String) -> void:
	var controls := _controls()
	for key in MIRROR_KEYS:
		var now := _rect(controls[key])
		var en: Rect2 = _baseline_rects[key]
		_check(now.size.x > 0.0, "%s.%s_visible" % [phase, str(key)])
		_check(
			absf(now.position.y - en.position.y) <= 0.75
				and absf(now.size.y - en.size.y) <= 0.75,
			"%s.%s_height" % [phase, str(key)]
		)
		_check(
			_mirrored_x(en, now, _baseline_width)
				and _inside_horizontal(now, _baseline_width),
			"%s.%s_mirrored" % [phase, str(key)]
		)
	var rows := _capture_row_rects()
	_check(rows.size() == _baseline_row_rects.size(), phase + ".row_rect_count")
	if rows.size() == _baseline_row_rects.size():
		for index in rows.size():
			var now: Rect2 = rows[index]
			var en: Rect2 = _baseline_row_rects[index]
			_check(
				absf(now.position.y - en.position.y) <= 0.75
					and absf(now.size.y - en.size.y) <= 0.75,
				"%s.row_%d_height" % [phase, index]
			)
			_check(
				_mirrored_x(en, now, _baseline_width)
					and _inside_horizontal(now, _baseline_width),
				"%s.row_%d_mirrored" % [phase, index]
			)
	# Side-specific spot checks.
	_check(_rect(controls["list_panel"]).position.x > _baseline_width * 0.5,
		phase + ".list_right")
	_check(_rect(controls["detail_scroll"]).position.x < _baseline_width * 0.5,
		phase + ".detail_left")
	_check(_rect(controls["save"]).position.x > _baseline_width * 0.5,
		phase + ".save_right")
	_check(_rect(controls["state"]).position.x < _baseline_width * 0.5,
		phase + ".state_left")
	_check(
		_rect(controls["footer"]).end.x > _baseline_width * 0.5,
		phase + ".footer_right"
	)
	_check(_rect(controls["message"]).position.x < _baseline_width * 0.5,
		phase + ".message_left")


func _check_ltr_values(phase: String) -> void:
	var path_text := str(_panel._path_label.text)
	_check(path_text == str(_baseline_texts["path"]), phase + ".path_verbatim")
	_check(path_text.contains(_fixture), phase + ".path_fixture")
	_check(path_text.contains(_cfg), phase + ".path_config")
	_check(path_text.contains("source fixture"), phase + ".path_source")
	_check(_panel._path_label.text_direction == Control.TEXT_DIRECTION_LTR,
		phase + ".path_text_ltr")
	_check(
		_panel._path_label.layout_direction == Control.LAYOUT_DIRECTION_LTR
			and not _panel._path_label.is_layout_rtl(),
		phase + ".path_layout_ltr"
	)

	var rows: Array = _panel._row_texts()
	_check(rows.size() == 2, phase + ".row_count")
	if rows.size() == 2:
		var row0 := str(rows[0])
		var row1 := str(rows[1])
		for token in [
			"#1", "copper:age", "v0.1.0", "namespace copper",
			"requires —", "provides copper:demo", "enabled",
		]:
			_check(row0.contains(token), "%s.row0_%s" % [phase, token])
		for token in [
			"#2", "example:copper_age", "v0.1.0", "namespace example",
			"requires copper:age", "provides —", "enabled",
		]:
			_check(row1.contains(token), "%s.row1_%s" % [phase, token])
	_check(_panel._detail_title.text == "#1 copper:age", phase + ".detail_title")
	_check(_panel._detail_id.text == "Id: copper:age", phase + ".detail_id")
	_check(_panel._detail_version.text == "Version: 0.1.0", phase + ".detail_version")
	_check(_panel._detail_namespace.text == "Namespace: copper",
		phase + ".detail_namespace")
	_check(_panel._detail_requires.text == "Requires: —",
		phase + ".detail_requires")
	_check(_panel._detail_provides.text == "Provides: copper:demo",
		phase + ".detail_provides")
	_check(_panel._detail_path.text == "Path: content/mods/copper-age",
		phase + ".detail_path")
	_check(
		_panel._detail_status.text == "Status: ok · selection: enabled",
		phase + ".detail_status"
	)
	for key in [
		"_detail_title", "_detail_id", "_detail_version", "_detail_namespace",
		"_detail_requires", "_detail_provides", "_detail_path", "_detail_status",
	]:
		var label = _panel.get(key)
		_check(
			(label as Label).text_direction == Control.TEXT_DIRECTION_LTR,
			"%s.%s_ltr" % [phase, key]
		)
	_check(_panel._state_label.text.contains("order copper:age → example:copper_age"),
		phase + ".state_order")
	_check(_panel._state_label.text_direction == Control.TEXT_DIRECTION_LTR,
		phase + ".state_ltr")
	_check(_panel._errors_title.text == "Load errors (0)", phase + ".errors_title")
	_check(_panel._errors_list.item_count == 1, phase + ".errors_count")
	_check(_panel._errors_list.get_item_text(0) == "No errors.",
		phase + ".errors_item")
	_check(_panel._errors_title.text_direction == Control.TEXT_DIRECTION_LTR,
		phase + ".errors_title_ltr")


func _check_a11y(phase: String, compare_baseline: bool) -> void:
	var snap: Dictionary = _panel.accessibility_snapshot()
	_check(_panel._a11y_no_leak(snap), phase + ".no_leak")
	var entries: Dictionary = snap["entries"]
	var counts: Dictionary = snap["counts"]
	_check(int(counts["total"]) == 43, phase + ".entry_count")
	_check((counts["unlabelled"] as Array).is_empty(), phase + ".all_labelled")
	_check(int(counts["max_description"]) <= 200, phase + ".bound")
	if compare_baseline:
		var captured := _capture_a11y()
		for key in _baseline_a11y:
			if key == "toggles":
				_check(captured[key] == _baseline_a11y[key], phase + ".a11y_toggles")
			else:
				_check(
					captured[key] == _baseline_a11y[key],
					"%s.a11y_same_%s" % [phase, str(key)]
				)


func _key_event(keycode: Key) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.pressed = true
	return event


func _stored_value() -> String:
	var config := ConfigFile.new()
	if config.load(ProjectSettings.globalize_path(_cfg)) != OK:
		return ""
	return str(config.get_value("packs", "enabled", ""))


func _write_world(pack_id: String) -> String:
	var world_path := ProjectSettings.globalize_path(_cfg).get_base_dir().path_join("world.json")
	var save := {
		"format_version": 2,
		"seed": 2026,
		"next_id": 1,
		"placements": [],
		"content": {
			"format_version": 1,
			"pack_id": pack_id,
			"pack_checksum": "ad4c645869a411ed",
			"registry_checksum": "330a538d07805b50",
		},
	}
	_write_file(world_path, JSON.stringify(save))
	return world_path


func _check_focus_and_pad() -> void:
	_panel._select_index(0)
	_panel._set_focus("list")
	await _frames(1)
	_check(_panel._focus == "list", "focus.list")
	_check(_panel.get_viewport().gui_get_focus_owner() == _panel._rows[0],
		"focus.row_owner")
	_check(_panel._focus_label.text == "Focus: Packs", "focus.label_list")

	var pad: Dictionary = _panel.gamepad_action("ui_down")
	_check(int(pad["selected"]) == 1 and str(pad["selected_id"]) == "example:copper_age",
		"focus.pad_down")
	_check(_panel.get_viewport().gui_get_focus_owner() == _panel._rows[1],
		"focus.pad_down_owner")
	pad = _panel.gamepad_action("ui_up")
	_check(int(pad["selected"]) == 0, "focus.pad_up")
	pad = _panel.gamepad_action("ui_left")
	_check(str(pad["focus"]) == "clear", "focus.pad_left_clear")
	_check(_panel._focus_label.text == "Focus: Clear filter", "focus.label_clear")
	_check(_panel.get_viewport().gui_get_focus_owner() == _panel._clear_button,
		"focus.clear_owner")
	pad = _panel.gamepad_action("ui_right")
	_check(str(pad["focus"]) == "list", "focus.pad_right_list")
	_check(_panel.get_viewport().gui_get_focus_owner() == _panel._rows[0],
		"focus.list_owner_again")
	# Detail action ring entries (copy, export) sit between list and errors.
	_panel.gamepad_action("ui_right")
	_panel.gamepad_action("ui_right")
	pad = _panel.gamepad_action("ui_right")
	_check(str(pad["focus"]) == "errors", "focus.pad_right_errors")
	_check(_panel._focus_label.text == "Focus: Load errors", "focus.label_errors")
	_check(_panel.get_viewport().gui_get_focus_owner() == _panel._errors_list,
		"focus.errors_owner")
	pad = _panel.gamepad_action("ui_accept")
	_check(str(pad["focus"]) == "errors", "focus.pad_accept_errors")
	pad = _panel.gamepad_action("ui_unknown")
	_check(str(pad["focus"]) == "errors" and str(pad["last_action"]) != "ui_unknown",
		"focus.pad_unknown_ignored")
	pad = _panel.gamepad_action("ui_cancel")
	_check(str(pad["focus"]) == "list" and not bool(pad["active"]),
		"focus.pad_cancel")

	# Keyboard key events dispatch the same focus/selection model under RTL.
	_panel._unhandled_input(_key_event(KEY_DOWN))
	_check(_panel._selected_index == 1 and _panel._last_action == "ui_down",
		"focus.key_down")
	_check(_panel.get_viewport().gui_get_focus_owner() == _panel._rows[1],
		"focus.key_down_owner")
	_panel._unhandled_input(_key_event(KEY_UP))
	_check(_panel._selected_index == 0 and _panel._last_action == "ui_up",
		"focus.key_up")
	_panel._unhandled_input(_key_event(KEY_ESCAPE))
	_check(_panel._focus == "list" and not _panel._gamepad_active,
		"focus.key_escape")
	_check(_panel.get_viewport().gui_get_focus_owner() == _panel._rows[0],
		"focus.key_escape_owner")
	_panel._last_action = ""


func _check_selection_and_mismatch() -> void:
	# Toggle one pack off under RTL; applied/order update and text stays LTR.
	_check(_panel.set_pack_enabled("example:copper_age", false),
		"selection.toggle_off")
	_check(_panel.enabled_ids() == ["copper:age"], "selection.enabled_one")
	_check(_panel.applied_order() == ["copper:age"], "selection.applied_one")
	_check(not _panel._rows[1].button_pressed, "selection.row_off")
	_check(_panel._rows[1].text.contains("disabled"), "selection.row_text_off")
	_check(_panel._rows[1].text.contains("example:copper_age"),
		"selection.row_id_verbatim")
	_check(_panel._rows[1].text_direction == Control.TEXT_DIRECTION_LTR,
		"selection.row_text_ltr")
	_check(_panel._selected_index == 0, "selection.selected_index")

	# Save selection through the real button; persisted ids stay verbatim.
	_panel._save_button.pressed.emit()
	await _frames(1)
	_check(_stored_value() == "copper:age", "save.file_value")
	_check(_panel._message_label.text.contains("Saved selection to"),
		"save.message")
	_check(_panel._message_label.text.contains(_cfg), "save.message_path")
	_check(_panel._message_label.text_direction == Control.TEXT_DIRECTION_LTR,
		"save.message_ltr")

	# Reload re-reads the fixture and isolated cfg without changing order.
	_panel._reload_button.pressed.emit()
	await _frames(2)
	_check(_panel.enabled_ids() == ["copper:age"], "reload.enabled_one")
	_check(_panel.applied_order() == ["copper:age"], "reload.applied_one")
	_check(_panel._message_label.text == "Reloaded pack payload and selection.",
		"reload.message")
	_check(_panel._rows.size() == 2, "reload.rows")
	_check(_panel._rows[1].text.contains("disabled"), "reload.row_disabled")
	_check(_panel._rows[1].is_layout_rtl(), "reload.row_inherits_rtl")
	_check(_panel._rows[1].text_direction == Control.TEXT_DIRECTION_LTR,
		"reload.row_text_ltr")
	_check(_panel._order_marker() == "copper:age,example:copper_age",
		"reload.order_verbatim")

	# Reset to all re-enables both and writes both ids in discovered order.
	_panel._reset_button.pressed.emit()
	await _frames(1)
	_check(_panel.enabled_ids() == ["copper:age", "example:copper_age"],
		"reset.enabled_all")
	_check(_panel.applied_order() == ["copper:age", "example:copper_age"],
		"reset.applied_all")
	_check(_stored_value() == "copper:age,example:copper_age",
		"reset.file_value")
	_check(_panel._message_label.text.contains("Selection reset to all packs"),
		"reset.message")
	_check(_panel._message_label.text.contains(_cfg), "reset.message_path")

	# Saved-world mismatch refusal still opens the existing child overlay.
	_check(_panel.set_pack_enabled("example:copper_age", false),
		"mismatch.disable_pack")
	var world_path := _write_world("example:copper_age")
	_panel._check_path = world_path
	_panel._check_button.pressed.emit()
	await _frames(2)
	var refusal: Dictionary = _panel._world_refusal
	_check(not bool(refusal.get("match", true)), "mismatch.refused")
	_check(str(refusal.get("code", "")) == "content_pack_missing",
		"mismatch.code")
	_check(refusal.get("missing", []) == ["example:copper_age"],
		"mismatch.missing")
	_check(refusal.get("extra", []) == ["copper:age"], "mismatch.extra")
	_check(_panel._message_label.text.contains("Refused world"), "mismatch.message")
	_check(_panel._message_label.text.contains(world_path), "mismatch.message_path")
	_check(_panel._message_label.text.contains("example:copper_age"),
		"mismatch.message_missing")
	_check(_panel._message_label.text_direction == Control.TEXT_DIRECTION_LTR,
		"mismatch.message_ltr")

	var overlay = _panel.get_node_or_null("ContentMismatch")
	_check(overlay != null, "mismatch.overlay_exists")
	if overlay != null:
		var snap: Dictionary = overlay.snapshot()
		_check(bool(snap.get("visible", false)), "mismatch.overlay_visible")
		_check(str(snap.get("code", "")) == "content_pack_missing",
			"mismatch.overlay_code")
		_check(str(snap.get("message", "")).contains("example:copper_age"),
			"mismatch.overlay_message_missing")
		_check(str(snap.get("message", "")).contains("copper:age"),
			"mismatch.overlay_message_extra")
		_check(str(overlay.ui_direction()) == "rtl", "mismatch.overlay_rtl")
		_check(overlay.layout_direction == Control.LAYOUT_DIRECTION_RTL,
			"mismatch.overlay_root_layout")
		_check(overlay._panel.is_layout_rtl(), "mismatch.overlay_panel_rtl")
		_check(overlay._code_label.text.contains("content_pack_missing"),
			"mismatch.overlay_code_label")
		_check(overlay._code_label.text_direction == Control.TEXT_DIRECTION_LTR,
			"mismatch.overlay_code_ltr")
		_check(overlay._message_label.text.contains("example:copper_age"),
			"mismatch.overlay_message_label")
		_check(overlay._message_label.text_direction == Control.TEXT_DIRECTION_LTR,
			"mismatch.overlay_message_ltr")
		_check(overlay._hash_label.text_direction == Control.TEXT_DIRECTION_LTR,
			"mismatch.overlay_hash_ltr")
		_check(
			_rect(overlay._quit_button).position.x < _rect(overlay._retry_button).position.x,
			"mismatch.overlay_buttons_mirrored"
		)
		_check(overlay._retry_button.is_layout_rtl() and overlay._quit_button.is_layout_rtl(),
			"mismatch.overlay_buttons_inherit_rtl")
		overlay.queue_free()
		await _frames(1)
	_check(_panel.get_node_or_null("ContentMismatch") == null,
		"mismatch.overlay_removed")

	# Leave the selection restored to all before the final EN restore phase.
	_panel._reset_button.pressed.emit()
	await _frames(1)
	_check(_panel.enabled_ids() == ["copper:age", "example:copper_age"],
		"mismatch.reset_after")
	_panel._select_index(0)
	_panel._set_focus("list")
	_panel._gamepad_active = false
	_panel._last_action = ""
	await _frames(1)


func _run() -> void:
	_parse_args()
	_setup_isolated_state()
	_panel = ModManagerScene.instantiate()
	_panel.configure(true, _cfg)
	add_child(_panel)
	await _frames(3)
	_panel._i18n.set_override_table({})
	_panel.set_locale("en")
	await _frames(2)
	if _panel._rows.size() != 2:
		_check(false, "setup.rows")
		return _report()
	_baseline_width = float(_panel.size.x)
	_check(_baseline_width >= 1900.0, "setup.width")
	_check(_panel._source == "fixture", "setup.source")

	# --- EN baseline ---------------------------------------------------------
	_check(_panel._i18n.locale() == "en", "en.locale")
	_check(_panel.ui_direction() == "ltr", "en.ui_direction")
	_check_direction("en", false)
	_check_order("en", true)
	_baseline_texts = _capture_texts()
	_baseline_rows = _panel._row_texts()
	_baseline_errors = _panel._error_texts()
	_baseline_rects = _capture_rects()
	_baseline_row_rects = _capture_row_rects()
	_baseline_a11y = _capture_a11y()
	_check_ltr_values("en")
	_check_a11y("en", false)
	_check_geometry_matches_baseline("en")

	# --- DE and neutral stay LTR; explicit LTR pack override stays LTR -------
	_check(_panel.set_locale("de") == "de", "de.locale")
	await _frames(2)
	_check(_panel.ui_direction() == "ltr", "de.direction")
	_check_direction("de", false)
	_check_order("de", true)
	_check_texts_match_baseline("de")
	_check_geometry_matches_baseline("de")
	_check(_panel.set_locale("ja") == "en", "neutral.locale")
	await _frames(2)
	_check(_panel.ui_direction() == "ltr", "neutral.direction")
	_check_direction("neutral", false)
	_check_order("neutral", true)
	_check_texts_match_baseline("neutral")
	_check_geometry_matches_baseline("neutral")
	_check(_panel.set_locale("fr") == "fr", "ltr_pack.locale")
	await _frames(2)
	_check(_panel.ui_direction() == "ltr", "ltr_pack.direction")
	_check_direction("ltr_pack", false)
	_check_order("ltr_pack", true)
	_check_texts_match_baseline("ltr_pack")
	_check_geometry_matches_baseline("ltr_pack")

	# --- RTL pack (direction-only) mirrors and keeps values verbatim ---------
	_check(_panel.set_locale("en") == "en", "pre_rtl.en")
	await _frames(2)
	_check(_panel.set_locale("ar") == "ar", "rtl.locale")
	await _frames(2)
	_check(_panel.ui_direction() == "rtl", "rtl.direction")
	_check_direction("rtl", true)
	_check_order("rtl", false)
	_check_mirrored_geometry("rtl")
	_check_texts_match_baseline("rtl")
	_check_ltr_values("rtl")
	_check_a11y("rtl", true)
	for text in [_panel._path_label.text, _panel._state_label.text,
		_panel._message_label.text, _panel._detail_status.text]:
		_check(not str(text).contains("!base.ui."), "rtl.no_key_leak")

	# Direction-only EN restore: exact geometry and labels.
	_check(_panel.set_locale("en") == "en", "direction_restore.locale")
	await _frames(2)
	_check(_panel.ui_direction() == "ltr", "direction_restore.direction")
	_check_direction("direction_restore", false)
	_check_order("direction_restore", true)
	_check_geometry_matches_baseline("direction_restore")
	_check_texts_match_baseline("direction_restore")

	# --- RTL interactions: focus/pad/keyboard, selection, mismatch ----------
	_check(_panel.set_locale("ar") == "ar", "rtl_actions.locale")
	await _frames(2)
	await _check_focus_and_pad()
	await _check_selection_and_mismatch()
	_check(_panel.ui_direction() == "rtl", "rtl_actions.still_rtl")
	_check_direction("rtl_actions", true)
	for text in [_panel._path_label.text, _panel._state_label.text,
		_panel._message_label.text]:
		_check(not str(text).contains("!base.ui."), "rtl_actions.no_key_leak")

	# Final EN restore: LTR geometry and stable labels/values restored. The
	# mutable status message keeps the action result, so compare it separately.
	_check(_panel.set_locale("en") == "en", "restore.locale")
	await _frames(2)
	_check(_panel.ui_direction() == "ltr", "restore.direction")
	_check_direction("restore", false)
	_check_order("restore", true)
	_check_texts_match_baseline("restore", [], true)
	_check_ltr_values("restore")
	_check(_panel._message_label.text.length() > 0, "restore.message_present")
	_check(not _has_bidi(_panel._message_label.text), "restore.message_no_bidi")
	_check(_panel.get_node_or_null("ContentMismatch") == null,
		"restore.overlay_absent")
	# Restore the baseline status line only so footer wrapping matches the EN
	# geometry capture exactly after the action messages.
	_panel._set_message(str(_baseline_texts["message"]), false)
	await _frames(2)
	_check_geometry_matches_baseline("restore")
	_check_texts_match_baseline("restore")

	_report()


func _report() -> void:
	if not _pack_dir.is_empty():
		_remove_dir_tree(_pack_dir)
	if _panel != null and is_instance_valid(_panel):
		_panel.queue_free()
	if _failures.is_empty():
		print(
			"RTL_MOD_MANAGER status=ok checks=%d en=1 rtl=1 values=1 mirror=1 focus=1 selection=1 mismatch=1 restore=1 i18n=1"
				% _checks
		)
		get_tree().quit(0)
		return
	push_error("RTL mod manager smoke failed: " + ", ".join(_failures))
	print(
		"RTL_MOD_MANAGER status=error checks=%d failures=%s"
			% [_checks, ",".join(_failures)]
	)
	get_tree().quit(1)
