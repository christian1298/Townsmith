extends Node

## 200% UI-scale layout contract for the world surfaces (docs/13, docs/102).
##
## Boots the real `world_placement.tscn` at 1920x1080, applies the real 200%
## UI-scale option, and asserts the HUD, the F1 dashboard, and the pause
## overlay stay inside the viewport with no clipped text in EN, DE, and
## pseudo-locale. It then boots the standalone district overview at the same
## 960x540 logical viewport and asserts its settlement list and detail column
## stay reachable without horizontal clipping. Finally it boots the real main
## menu at the same scale and asserts every menu button is reachable in the
## menu scroll and that focus can reach Quit.
##
## Run with:
##   godot --headless --path godot res://layout_200_smoke.tscn \
##     -- --pseudo-locale=/path/to/pseudo.json
##
## `scripts/smoke_layout_200.sh` asserts:
##   LAYOUT_200_WORLD status=ok checks=N hud=1 pause=1 dashboard=1 en=1 de=1 \
##     pseudo=1 readonly=1
##   LAYOUT_200_DISTRICT status=ok checks=N stacked=1 list=1 detail=1 en=1 \
##     de=1 pseudo=1
##   LAYOUT_200_MENU status=ok buttons=N focus=quit scroll=1

const WorldScene = preload("res://world_placement.tscn")
const DistrictPanelScene = preload("res://district_panel.tscn")
const MainMenuScene = preload("res://main_menu.tscn")
const MenuSettings = preload("res://menu_settings.gd")

const VIEWPORT := Vector2i(1920, 1080)
## 1920x1080 at 200% is a 960x540 logical viewport.
const LOGICAL_VIEWPORT := Vector2(960.0, 540.0)
const PROBE_SCALE := 2.0
## Bounded inventory in the log; a clean run prints nothing per surface.
const MAX_REPORT := 12
const TEXT_TYPES := [
	"Label", "Button", "CheckBox", "CheckButton", "OptionButton",
]
const SURFACES := ["hud", "pause", "dashboard"]

var _world
var _pseudo: Dictionary = {}
var _checks := 0
var _results: Dictionary = {}
var _save_path := ""
var _save_text := ""
var _save_existed := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_window().size = VIEWPORT
	await get_tree().process_frame
	await _run()


func _frames(count: int = 2) -> void:
	for _index in count:
		await get_tree().process_frame


func _arg_value(prefix: String) -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with(prefix):
			return arg.trim_prefix(prefix)
	return ""


func _load_pseudo() -> void:
	var path := _arg_value("--pseudo-locale=")
	if path.is_empty() or not FileAccess.file_exists(path):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Dictionary:
		_pseudo = parsed


func _run() -> void:
	_load_pseudo()
	MenuSettings.apply_reduced_motion(true)
	_world = WorldScene.instantiate()
	add_child(_world)
	await _frames(3)
	_world.set_process(false)
	_save_path = str(_world.save_path)
	_save_existed = FileAccess.file_exists(_save_path)
	if _save_existed:
		_save_text = FileAccess.get_file_as_string(_save_path)

	# Use the shipped 200% option end to end rather than assigning the window
	# factor directly, so the smoke covers the setting's own apply path.
	var original_scale := float(get_window().content_scale_factor)
	var applied_scale := MenuSettings.apply_ui_scale(PROBE_SCALE)
	await _frames(3)

	if _world.dashboard_visible:
		_world._toggle_dashboard()
	if _world.pause_menu.is_open():
		_world.pause_menu.resume()
	await _frames(1)

	var viewport_ok := get_viewport().get_visible_rect().size.is_equal_approx(LOGICAL_VIEWPORT) \
		and is_equal_approx(applied_scale, PROBE_SCALE)
	_checks += 1
	for surface in SURFACES:
		_results[surface] = true
	for phase in ["en", "de", "pseudo"]:
		_results[phase] = false
		_set_phase_locale(phase)
		await _frames(2)
		var phase_results: Dictionary = await _audit_phase(phase)
		var phase_clean := true
		for surface in SURFACES:
			_results[surface] = bool(_results[surface]) and bool(phase_results.get(surface, false))
			phase_clean = phase_clean and bool(phase_results.get(surface, false))
		_results[phase] = phase_clean and viewport_ok

	var district: Dictionary = await _audit_district()
	for phase in ["en", "de", "pseudo"]:
		_results[phase] = bool(_results[phase]) and bool(district.get(phase, false))
	_results["district"] = bool(district.get("ok", false))
	print("LAYOUT_200_DISTRICT status=%s checks=%d stacked=%s list=%s detail=%s en=%s de=%s pseudo=%s" % [
		"ok" if bool(district.get("ok", false)) else "layout",
		int(district.get("checks", 0)),
		_flag_of(bool(district.get("stacked", false))),
		_flag_of(bool(district.get("list", false))),
		_flag_of(bool(district.get("detail", false))),
		_flag_of(bool(district.get("en", false))),
		_flag_of(bool(district.get("de", false))),
		_flag_of(bool(district.get("pseudo", false))),
	])

	# Main menu at the same 200% scale: every button reachable in the menu
	# scroll and the focus chain able to reach Quit.
	_results["menu"] = await _audit_main_menu()

	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	_world._update_hud()
	_world._update_dashboard()
	MenuSettings.apply_ui_scale(original_scale)
	await _frames(1)

	var readonly := true
	if _save_existed:
		readonly = FileAccess.file_exists(_save_path) \
			and FileAccess.get_file_as_string(_save_path) == _save_text
	else:
		readonly = not FileAccess.file_exists(_save_path)

	var world_clean := viewport_ok and readonly
	for key in _results:
		if key != "menu":
			world_clean = world_clean and bool(_results[key])
	var menu_clean := bool(_results.get("menu", false))
	var status := "ok" if world_clean else "layout"
	print("LAYOUT_200_WORLD status=%s checks=%d hud=%s pause=%s dashboard=%s en=%s de=%s pseudo=%s readonly=%s" % [
		status,
		_checks,
		_flag("hud"),
		_flag("pause"),
		_flag("dashboard"),
		_flag("en"),
		_flag("de"),
		_flag("pseudo"),
		"1" if readonly else "0",
	])
	get_tree().quit(0 if status == "ok" and menu_clean else 1)


## Boot the real main menu at 200% and audit it. The menu applies its persisted
## UI scale on `_ready`, so re-apply the probe scale once it is in the tree, then
## reuse the menu's own reachability contract (buttons inside the menu scroll,
## focus can reach Quit).
func _audit_main_menu() -> bool:
	var menu = MainMenuScene.instantiate()
	add_child(menu)
	await _frames(2)
	MenuSettings.apply_ui_scale(PROBE_SCALE)
	await _frames(3)
	var problem: String = await menu._menu_layout_problem(PROBE_SCALE)
	var button_count: int = menu._buttons.size()
	menu.queue_free()
	await _frames(1)
	var ok := problem.is_empty()
	print("LAYOUT_200_MENU status=%s buttons=%d focus=%s scroll=%s" % [
		"ok" if ok else "error",
		button_count,
		"quit" if ok else "missing",
		"1" if ok else "0",
	])
	if not ok:
		printerr("LAYOUT_200_MENU_PROBLEM %s" % problem)
	return ok


func _flag(key: String) -> String:
	return "1" if bool(_results.get(key, false)) else "0"


func _flag_of(value: bool) -> String:
	return "1" if value else "0"


## Audit the standalone district overview at the same 200% logical viewport.
## The page must keep every label inside its container (no horizontal clip),
## and both the settlement list and the scrollable detail column must stay
## fully reachable inside the viewport in EN, DE, and pseudo-locale.
func _audit_district() -> Dictionary:
	var result := {
		"list": true, "detail": true, "stacked": true,
		"en": true, "de": true, "pseudo": true,
		"checks": 0, "ok": false,
	}
	var panel = DistrictPanelScene.instantiate()
	add_child(panel)
	await _frames(3)
	panel._load_fixture()
	await _frames(2)
	for phase in ["en", "de", "pseudo"]:
		if phase == "pseudo":
			panel._i18n.set_override_table(_pseudo)
			panel._i18n.set_locale("en")
		else:
			panel._i18n.set_override_table({})
			panel._i18n.set_locale(phase)
		panel._refresh()
		await _frames(2)
		var surface_ok := _audit_surface(
			panel, phase + ".district", get_viewport().get_visible_rect()
		)
		var detail := panel.summary_panel() as ScrollContainer
		var list_ok := _reachable(panel.list_panel())
		var detail_ok := _reachable(detail) \
			and detail.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
		result["stacked"] = bool(result["stacked"]) and panel.columns_stacked()
		result["list"] = bool(result["list"]) and list_ok
		result["detail"] = bool(result["detail"]) and detail_ok
		result[phase] = surface_ok and list_ok and detail_ok and panel.columns_stacked()
		result["checks"] = int(result["checks"]) + 1
	panel.queue_free()
	await _frames(1)
	var ok := true
	for phase in ["en", "de", "pseudo"]:
		ok = ok and bool(result[phase])
	result["ok"] = ok
	return result


## A control counts as reachable when it is visible and its whole rect sits
## inside the viewport.
func _reachable(control: Control) -> bool:
	if control == null or not is_instance_valid(control) or not control.is_visible_in_tree():
		return false
	var viewport := get_viewport().get_visible_rect()
	var rect := control.get_global_rect()
	return rect.size.x > 0.0 and rect.size.y > 0.0 \
		and rect.position.x >= viewport.position.x - 0.5 \
		and rect.end.x <= viewport.end.x + 0.5 \
		and rect.position.y >= viewport.position.y - 0.5 \
		and rect.end.y <= viewport.end.y + 0.5


func _set_phase_locale(phase: String) -> void:
	if phase == "pseudo":
		_world.i18n.set_override_table(_pseudo)
		_world.i18n.set_locale("en")
	else:
		_world.i18n.set_override_table({})
		_world.i18n.set_locale(phase)
	_world._update_hud()
	_world._update_dashboard()


func _audit_phase(phase: String) -> Dictionary:
	var result := {"hud": true, "pause": true, "dashboard": true}
	var viewport := get_viewport().get_visible_rect()

	# HUD (dashboard closed): the always-on stats panel, chips, minimap,
	# time controls, and bottom build strip.
	if _world.dashboard_visible:
		_world._toggle_dashboard()
	await _frames(2)
	_world._update_hud()
	await _frames(1)
	result["hud"] = _audit_surface(_world.hud_root, phase + ".hud", viewport)

	# F1 dashboard: the panel and every section it lays out.
	_world._toggle_dashboard()
	await _frames(2)
	_world._update_dashboard()
	await _frames(1)
	result["dashboard"] = _audit_surface(_world.dashboard_panel, phase + ".dashboard", viewport)
	_world._toggle_dashboard()
	await _frames(1)

	# Pause overlay: the menu column and the settings rows inside it.
	_world.pause_menu.open()
	await _frames(2)
	result["pause"] = _audit_surface(_world.pause_menu._root, phase + ".pause", viewport)
	_world.pause_menu.resume()
	await _frames(2)
	return result


## Walk a visible Control subtree and record controls that leave the viewport
## or whose text is squeezed below its combined minimum size. Descendants of a
## ScrollContainer are exempt on the axis that scrolls, because that content is
## reachable by scrolling rather than clipped.
func _audit_surface(surface: Control, phase: String, viewport: Rect2) -> bool:
	var found: Array = []
	if surface != null and is_instance_valid(surface):
		_scan(surface, surface, viewport, false, false, found)
	var clean := found.is_empty()
	_checks += 1
	if not clean:
		var shown := mini(found.size(), MAX_REPORT)
		for index in shown:
			var entry: Dictionary = found[index]
			printerr("LAYOUT_200_PROBLEM phase=%s kind=%s control=%s rect=%s min=%s" % [
				phase,
				str(entry["kind"]),
				str(entry["path"]),
				str(entry["rect"]),
				str(entry["min"]),
			])
		if found.size() > shown:
			printerr("LAYOUT_200_PROBLEM phase=%s truncated=%d" % [
				phase, found.size() - shown])
	return clean


func _scan(
	control: Control,
	surface: Control,
	viewport: Rect2,
	scroll_v: bool,
	scroll_h: bool,
	found: Array
) -> void:
	if not control.is_visible_in_tree():
		return
	var next_scroll_v := scroll_v
	var next_scroll_h := scroll_h
	if control is ScrollContainer:
		var container := control as ScrollContainer
		next_scroll_v = scroll_v or container.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
		next_scroll_h = scroll_h or container.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
	if control != surface:
		var rect := control.get_global_rect()
		if rect.size.x > 0.0 and rect.size.y > 0.0:
			var overflow := ""
			if not scroll_h and rect.position.x < viewport.position.x - 0.5:
				overflow = "left"
			elif not scroll_h and rect.end.x > viewport.end.x + 0.5:
				overflow = "right"
			elif not scroll_v and rect.position.y < viewport.position.y - 0.5:
				overflow = "top"
			elif not scroll_v and rect.end.y > viewport.end.y + 0.5:
				overflow = "bottom"
			if overflow != "":
				found.append({
					"kind": "overflow_" + overflow,
					"path": _path(control, surface),
					"rect": rect,
					"min": control.get_combined_minimum_size(),
				})
			var min_size := control.get_combined_minimum_size()
			if TEXT_TYPES.has(control.get_class()) and not _text_clip_opt_out(control):
				if not scroll_h and min_size.x > rect.size.x + 0.5:
					found.append({
						"kind": "clip_x",
						"path": _path(control, surface),
						"rect": rect,
						"min": min_size,
					})
				if not scroll_v and min_size.y > rect.size.y + 0.5:
					found.append({
						"kind": "clip_y",
						"path": _path(control, surface),
						"rect": rect,
						"min": min_size,
					})
	for child in control.get_children():
		if child is Control:
			_scan(child, surface, viewport, next_scroll_v, next_scroll_h, found)


## Ellipsis/trim labels and `clip_text` controls clip on purpose; they are not
## layout regressions.
func _text_clip_opt_out(control: Control) -> bool:
	if "clip_text" in control and bool(control.get("clip_text")):
		return true
	if "text_overrun_behavior" in control:
		return int(control.get("text_overrun_behavior")) != 0
	return false


func _path(control: Control, surface: Control) -> String:
	var parts: Array = []
	var node: Node = control
	while node != null and node != surface:
		parts.push_front(str(node.name))
		node = node.get_parent()
	return str(surface.name) + "/" + "/".join(parts)
