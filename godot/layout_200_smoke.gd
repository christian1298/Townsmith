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
##   LAYOUT_200_PANELS status=ok panels=16 checks=N en=1 de=1 pseudo=1 \
##     scroll=1 focus=1 actions=1 footers=1 restore=1 overflow=0
##   LAYOUT_200_DISTRICT status=ok checks=N stacked=1 list=1 detail=1 en=1 \
##     de=1 pseudo=1
##   LAYOUT_200_MENU status=ok buttons=N focus=quit scroll=1
##   LAYOUT_200_WAVE106 status=ok panels=4 checks=N en=1 de=1 pseudo=1 \
##     focus=1 actions=1 overflow=0

const WorldScene = preload("res://world_placement.tscn")
const DistrictPanelScene = preload("res://district_panel.tscn")
const MainMenuScene = preload("res://main_menu.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const ContentBrowserScene = preload("res://content_browser.tscn")
const RecipeUIPanel = preload("res://recipe_ui_panel.gd")
const RoadWidthUIPanel = preload("res://road_width_ui_panel.gd")
const MoveUIPanel = preload("res://mp_move_ui_panel.gd")

const VIEWPORT := Vector2i(1920, 1080)
## 1920x1080 at 200% is a 960x540 logical viewport.
const LOGICAL_VIEWPORT := Vector2(960.0, 540.0)
const PROBE_SCALE := 2.0
## Bounded inventory in the log; a clean run prints nothing per surface.
const MAX_REPORT := 12
const TEXT_TYPES := [
	"Label", "Button", "CheckBox", "CheckButton", "OptionButton",
]
const SURFACES := ["hud", "pause", "dashboard", "panels"]
const PANEL_NAMES := [
	"dashboard_index", "demand_panel", "production_panel", "zone_mix_panel",
	"district_budget_panel", "budget_panel", "happiness_panel",
	"zone_growth_panel", "maintenance_panel", "advisor_panel", "loans_panel",
	"season_panel", "service_staffing_panel", "age_roadmap_panel",
	"events_summary_panel", "construction_queue_panel",
]
const SORT_PANELS := [
	"demand_panel", "production_panel", "budget_panel", "happiness_panel",
	"maintenance_panel", "loans_panel", "season_panel", "age_roadmap_panel",
	"events_summary_panel", "construction_queue_panel",
]
const MIN_HIT_TARGET := 18.0

var _world
var _pseudo: Dictionary = {}
var _checks := 0
var _results: Dictionary = {}
var _save_path := ""
var _save_text := ""
var _save_existed := false
var _panel_checks := 0
var _panel_problem_count := 0
var _panel_phase := {"en": true, "de": true, "pseudo": true}
var _panel_flags := {
	"scroll": true, "focus": true, "actions": true, "footers": true,
	"restore": false,
}
var _wave106_checks := 0
var _wave106_problem_count := 0
var _wave106_flags := {
	"en": true, "de": true, "pseudo": true, "focus": true,
	"actions": true, "overflow": true,
}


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

	# Wave 106 screens at the same 200% scale: the read-only content browser
	# with a seeded live pack and the three multiplayer debug panels.
	var wave106_ok := await _audit_wave106_ui()
	_results["wave106"] = wave106_ok
	print("LAYOUT_200_WAVE106 status=%s panels=4 checks=%d en=%s de=%s pseudo=%s focus=%s actions=%s overflow=%s" % [
		"ok" if wave106_ok else "layout",
		_wave106_checks,
		_flag_of(bool(_wave106_flags.get("en", false))),
		_flag_of(bool(_wave106_flags.get("de", false))),
		_flag_of(bool(_wave106_flags.get("pseudo", false))),
		_flag_of(bool(_wave106_flags.get("focus", false))),
		_flag_of(bool(_wave106_flags.get("actions", false))),
		"0" if bool(_wave106_flags.get("overflow", false)) else "1",
	])

	# Main menu at the same 200% scale: every button reachable in the menu
	# scroll and the focus chain able to reach Quit.
	_results["menu"] = await _audit_main_menu()

	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	_world._update_hud()
	_world._update_dashboard()
	MenuSettings.apply_ui_scale(original_scale)
	await _frames(2)

	var restore_viewport := get_viewport().get_visible_rect()
	var restore_ok := restore_viewport.size.is_equal_approx(Vector2(VIEWPORT)) \
		and is_equal_approx(float(get_window().content_scale_factor), float(original_scale)) \
		and _audit_surface(_world.hud_root, "restore.hud", restore_viewport)
	_panel_flags["restore"] = restore_ok
	if not restore_ok:
		_panel_problem_count += 1
		if _panel_problem_count <= MAX_REPORT:
			printerr("LAYOUT_200_PANEL_PROBLEM phase=restore kind=layout detail=default_scale_viewport=%s" % [
				str(restore_viewport.size)])

	var readonly := true
	if _save_existed:
		readonly = FileAccess.file_exists(_save_path) \
			and FileAccess.get_file_as_string(_save_path) == _save_text
	else:
		readonly = not FileAccess.file_exists(_save_path)

	var world_clean := viewport_ok and readonly and restore_ok and wave106_ok
	for key in _results:
		if key != "menu" and key != "wave106":
			world_clean = world_clean and bool(_results[key])
	var panel_status := "ok" if _panel_clean() else "layout"
	print("LAYOUT_200_PANELS status=%s panels=%d checks=%d en=%s de=%s pseudo=%s scroll=%s focus=%s actions=%s footers=%s restore=%s overflow=%d" % [
		panel_status,
		PANEL_NAMES.size(),
		_panel_checks,
		_flag_of(bool(_panel_phase.get("en", false))),
		_flag_of(bool(_panel_phase.get("de", false))),
		_flag_of(bool(_panel_phase.get("pseudo", false))),
		_flag_of(bool(_panel_flags.get("scroll", false))),
		_flag_of(bool(_panel_flags.get("focus", false))),
		_flag_of(bool(_panel_flags.get("actions", false))),
		_flag_of(bool(_panel_flags.get("footers", false))),
		_flag_of(bool(_panel_flags.get("restore", false))),
		_panel_problem_count,
	])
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


## Wave 106 200% audit: the standalone content browser (with the committed
## copper:age live pack seeded in-process and cleared afterwards) and the three
## multiplayer debug panels mounted from their real scripts at the same
## top-right anchor the client uses. Checks every phase in EN/DE/pseudo for
## viewport/container fit, wrapped-label clipping, tiny hit targets, focusable
## action reachability, and no horizontal overflow.
func _audit_wave106_ui() -> bool:
	_wave106_checks = 0
	_wave106_problem_count = 0
	_wave106_flags = {
		"en": true, "de": true, "pseudo": true, "focus": true,
		"actions": true, "overflow": true,
	}
	var viewport := get_viewport().get_visible_rect()
	var ok := viewport.size.is_equal_approx(LOGICAL_VIEWPORT)
	_wave_expect(ok, "viewport=%s" % str(viewport.size))

	var browser = ContentBrowserScene.instantiate()
	browser.configure({"page_size": 3})
	add_child(browser)
	await _frames(2)
	browser.set_locale("en")
	var repo := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	var mods_dir := repo.path_join("content/mods")
	var seeded := false
	if browser._core != null:
		var parsed = JSON.parse_string(str(browser._core.load_live_content(mods_dir, "copper:age")))
		seeded = parsed is Dictionary and str(parsed.get("status", "")) == "ok"
	_wave_expect(browser._core != null and seeded, "content_browser.seed_live")
	browser.refresh()
	await _frames(2)

	var recipe := RecipeUIPanel.new()
	recipe.name = "RecipeUIPanel"
	add_child(recipe)
	_anchor_mp_panel(recipe)
	await _frames(1)
	var road := RoadWidthUIPanel.new()
	road.name = "RoadWidthUIPanel"
	add_child(road)
	_anchor_mp_panel(road)
	await _frames(1)
	var move := MoveUIPanel.new()
	move.name = "MoveUIPanel"
	add_child(move)
	_anchor_mp_panel(move)
	await _frames(1)

	var mp_panels := [
		["mp_recipe_panel", recipe, 4],
		["mp_road_width_panel", road, 6],
		["mp_move_panel", move, 9],
	]
	for phase in ["en", "de", "pseudo"]:
		var table: Dictionary = _pseudo if phase == "pseudo" else {}
		var locale := "de" if phase == "de" else "en"
		var phase_ok := true

		# --- Content browser ---
		browser.set_override_table(table)
		browser.set_locale(locale)
		browser.set_kind("")
		browser.set_page_size(3)
		browser.select_row(0)
		await _frames(2)
		var cb_ok: bool = await _audit_wave106_content_browser(browser, viewport, phase)
		phase_ok = cb_ok and phase_ok

		# --- MP panels (one visible at a time; the client opens one mode) ---
		for entry in mp_panels:
			var panel_name: String = entry[0]
			var panel = entry[1]
			var expected_buttons: int = entry[2]
			recipe.visible = panel == recipe
			road.visible = panel == road
			move.visible = panel == move
			panel.set_override_table(table)
			panel.set_locale(locale)
			_seed_mp_panel(panel_name, panel)
			await _frames(2)
			var panel_ok: bool = await _audit_wave106_mp_panel(
				panel, panel_name, expected_buttons, viewport, phase
			)
			phase_ok = panel_ok and phase_ok
		_wave106_flags[phase] = bool(_wave106_flags.get(phase, true)) and phase_ok

	# Clear the in-process live slot and remove the standalone panels/scene.
	if browser._core != null:
		browser._core.clear_live_content()
	browser.set_override_table({})
	browser.set_locale("en")
	await _frames(1)
	for node in [browser, recipe, road, move]:
		if node != null and is_instance_valid(node):
			node.queue_free()
	await _frames(1)

	for key in _wave106_flags:
		ok = ok and bool(_wave106_flags[key])
	ok = ok and _wave106_problem_count == 0
	for problem in _wave106_problems.slice(0, MAX_REPORT):
		printerr("LAYOUT_200_WAVE106_PROBLEM %s" % str(problem))
	return ok


var _wave106_problems: Array = []


func _wave_expect(condition: bool, detail: String) -> bool:
	_wave106_checks += 1
	if not condition:
		_wave106_problem_count += 1
		if _wave106_problems.size() < MAX_REPORT:
			_wave106_problems.append(detail)
	return condition


func _anchor_mp_panel(panel: Control) -> void:
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_top = 0.0
	panel.anchor_bottom = 0.0
	panel.offset_left = -420.0 - 12.0
	panel.offset_right = -12.0
	panel.offset_top = 12.0
	panel.offset_bottom = 12.0
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.grow_vertical = Control.GROW_DIRECTION_END


func _seed_mp_panel(panel_name: String, panel) -> void:
	match panel_name:
		"mp_recipe_panel":
			panel.set_state(1, "Fixture workshop", "planks", "Planks", "clothing")
			panel.set_status("refused", "clothing", "unknown_recipe", "unknown workshop recipe")
		"mp_road_width_panel":
			panel.set_state(7, "(0, 0)", "(4, 0)", 8, 10)
			panel.set_status("refused", 8, "role.forbidden", "Mayor or admin role required.")
		"mp_move_panel":
			panel.set_state(
				1, "Fixture cottage", Vector2(16.0, 16.0), 90, true, "",
				18.0, 20.0, 90, 0, 2
			)
			panel.set_status(
				"refused", 1, 18.0, 20.0, 90, "MOVE_NOT_COMPLETED",
				"placement has an incomplete construction site"
			)


func _inside_rect(inner: Rect2, outer: Rect2, tolerance := 1.0) -> bool:
	return inner.position.x >= outer.position.x - tolerance \
		and inner.position.y >= outer.position.y - tolerance \
		and inner.end.x <= outer.end.x + tolerance \
		and inner.end.y <= outer.end.y + tolerance


func _audit_wave106_content_browser(browser, viewport: Rect2, phase: String) -> bool:
	var ok := true
	var root_rect: Rect2 = browser.get_global_rect()
	ok = _wave_expect(
		absf(root_rect.size.x - viewport.size.x) <= 1.0
			and absf(root_rect.size.y - viewport.size.y) <= 1.0,
		"content_browser.%s.root=%s" % [phase, str(root_rect)]
	) and ok
	ok = _wave_expect(
		browser._list_scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED
			and browser._detail_scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED,
		"content_browser.%s.hscroll" % phase
	) and ok
	ok = _wave_expect(
		browser._columns.get_global_rect().end.y <= viewport.end.y + 1.0
			and browser._footer_row.get_global_rect().end.y <= viewport.end.y + 1.0
			and browser._kind_panel.get_global_rect().end.y <= viewport.end.y + 1.0
			and browser._search_panel.get_global_rect().end.y <= viewport.end.y + 1.0,
		"content_browser.%s.vertical_fit" % phase
	) and ok
	ok = _wave_expect(
		browser._rows.size() > 0
			and not str(browser._detail_definition_label.text).is_empty(),
		"content_browser.%s.content_present" % phase
	) and ok

	var overflow := 0
	var tiny := 0
	var controls: Array = [browser]
	controls.append_array(browser.find_children("*", "Control", true, false))
	var focusables: Array = []
	for value in controls:
		if not (value is Control) or not is_instance_valid(value):
			continue
		var control: Control = value
		if not control.is_visible_in_tree():
			continue
		var cls := str(control.get_class())
		if cls.contains("ScrollBar"):
			continue
		var rect := control.get_global_rect()
		if rect.size.x <= 0.0 or rect.size.y <= 0.0:
			continue
		if rect.position.x < viewport.position.x - 1.0 \
				or rect.end.x > viewport.end.x + 1.0:
			overflow += 1
			if overflow <= 4:
				_wave_expect(false, "content_browser.%s.overflow_%s=%s" % [
					phase, str(control.name), str(rect)])
		if not _inside_any_vscroll(control, browser) \
				and (rect.position.y < viewport.position.y - 1.0
					or rect.end.y > viewport.end.y + 1.0):
			overflow += 1
			if overflow <= 4:
				_wave_expect(false, "content_browser.%s.voverflow_%s=%s" % [
					phase, str(control.name), str(rect)])
		if (control is BaseButton or control is LineEdit) \
				and control.focus_mode == Control.FOCUS_ALL:
			if control is BaseButton and (control as BaseButton).disabled:
				continue
			focusables.append(control)
			if rect.size.y < MIN_HIT_TARGET - 0.5:
				tiny += 1
	ok = _wave_expect(overflow == 0, "content_browser.%s.overflow=%d" % [phase, overflow]) and ok
	ok = _wave_expect(tiny == 0, "content_browser.%s.tiny_hit=%d" % [phase, tiny]) and ok

	var focus_ok := true
	for value in focusables:
		var control: Control = value
		control.grab_focus()
		await _frames(1)
		var scroll := _ancestor_vscroll(control, browser)
		if scroll != null:
			scroll.ensure_control_visible(control)
			await _frames(1)
		var rect := control.get_global_rect()
		var inside_viewport := _inside_rect(rect, viewport, 1.0)
		var focused_ok := control.has_focus() and inside_viewport
		if scroll != null:
			focused_ok = focused_ok and _inside_rect(rect, scroll.get_global_rect(), 1.0)
		focus_ok = _wave_expect(
			focused_ok,
			"content_browser.%s.focus_%s=%s rect=%s" % [
				phase, str(control.name), str(control.has_focus()), str(rect)]
		) and focus_ok
	_wave106_flags["focus"] = bool(_wave106_flags.get("focus", true)) and focus_ok
	ok = focus_ok and ok
	if overflow != 0:
		_wave106_flags["overflow"] = false
	return ok


func _ancestor_vscroll(control: Control, stop: Control) -> ScrollContainer:
	var node: Node = control.get_parent()
	while node != null and node != stop:
		if node is ScrollContainer:
			var scroll := node as ScrollContainer
			if scroll.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
				return scroll
		node = node.get_parent()
	return null


func _inside_any_vscroll(control: Control, stop: Control) -> bool:
	return _ancestor_vscroll(control, stop) != null


func _audit_wave106_mp_panel(
	panel, panel_name: String, expected_buttons: int, viewport: Rect2, phase: String
) -> bool:
	var ok := true
	var rect: Rect2 = panel.get_global_rect()
	var min_size: Vector2 = panel.get_combined_minimum_size()
	ok = _wave_expect(
		panel.is_visible_in_tree() and rect.size.x > 0.0 and rect.size.y > 0.0
			and _inside_rect(rect, viewport, 1.0)
			and min_size.x <= rect.size.x + 0.5
			and min_size.y <= rect.size.y + 0.5,
		"%s.%s.rect=%s min=%s" % [panel_name, phase, str(rect), str(min_size)]
	) and ok
	var overflow := 0
	var clipped := 0
	var tiny := 0
	var buttons: Array = []
	var focusables: Array = []
	var controls: Array = panel.find_children("*", "Control", true, false)
	controls.append(panel)
	for value in controls:
		if not (value is Control) or not is_instance_valid(value):
			continue
		var control: Control = value
		if not control.is_visible_in_tree():
			continue
		var cr := control.get_global_rect()
		if cr.size.x <= 0.0 or cr.size.y <= 0.0:
			continue
		if not _inside_rect(cr, viewport, 1.0) or not _inside_rect(cr, rect, 1.0):
			overflow += 1
			if overflow <= 4:
				_wave_expect(false, "%s.%s.overflow_%s=%s" % [
					panel_name, phase, str(control.name), str(cr)])
		var cmin := control.get_combined_minimum_size()
		if TEXT_TYPES.has(control.get_class()) and not _text_clip_opt_out(control):
			if cmin.x > cr.size.x + 0.5 or cmin.y > cr.size.y + 0.5:
				clipped += 1
				if clipped <= 4:
					_wave_expect(false, "%s.%s.clip_%s rect=%s min=%s" % [
						panel_name, phase, str(control.name), str(cr), str(cmin)])
		if control.focus_mode == Control.FOCUS_ALL:
			if control is BaseButton and (control as BaseButton).disabled:
				continue
			focusables.append(control)
			if cr.size.y < MIN_HIT_TARGET - 0.5:
				tiny += 1
			if control is Button:
				buttons.append(control)
	ok = _wave_expect(
		overflow == 0, "%s.%s.overflow=%d" % [panel_name, phase, overflow]) and ok
	ok = _wave_expect(
		clipped == 0, "%s.%s.clipped=%d" % [panel_name, phase, clipped]) and ok
	ok = _wave_expect(
		tiny == 0, "%s.%s.tiny_hit=%d" % [panel_name, phase, tiny]) and ok

	var actions_ok := buttons.size() == expected_buttons
	for button in buttons:
		var b: Button = button
		if str(b.text).strip_edges().is_empty() \
				or str(b.tooltip_text).strip_edges().is_empty() \
				or b.focus_mode != Control.FOCUS_ALL:
			actions_ok = false
	_wave_expect(
		actions_ok,
		"%s.%s.actions=%d expected=%d" % [
			panel_name, phase, buttons.size(), expected_buttons]
	)
	_wave106_flags["actions"] = bool(_wave106_flags.get("actions", true)) and actions_ok
	ok = actions_ok and ok

	var focus_ok := true
	for value in focusables:
		var control: Control = value
		control.grab_focus()
		await _frames(1)
		var fr := control.get_global_rect()
		var focused_ok := control.has_focus() and _inside_rect(fr, viewport, 1.0) \
			and _inside_rect(fr, rect, 1.0)
		focus_ok = _wave_expect(
			focused_ok,
			"%s.%s.focus_%s=%s rect=%s" % [
				panel_name, phase, str(control.name), str(control.has_focus()), str(fr)]
		) and focus_ok
	_wave106_flags["focus"] = bool(_wave106_flags.get("focus", true)) and focus_ok
	ok = focus_ok and ok
	if overflow != 0:
		_wave106_flags["overflow"] = false
	return ok


func _flag(key: String) -> String:
	return "1" if bool(_results.get(key, false)) else "0"


func _flag_of(value: bool) -> String:
	return "1" if value else "0"


func _panel_clean() -> bool:
	if _panel_problem_count != 0:
		return false
	for key in ["en", "de", "pseudo"]:
		if not bool(_panel_phase.get(key, false)):
			return false
	for key in _panel_flags:
		if not bool(_panel_flags[key]):
			return false
	return true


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
	var result := {"hud": true, "pause": true, "dashboard": true, "panels": true}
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
	result["panels"] = await _audit_f1_panels(phase)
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


func _panel_expect(
	ok: bool, phase: String, panel_name: String, kind: String,
	detail: String, flag: String = ""
) -> bool:
	_panel_checks += 1
	if not ok:
		_panel_problem_count += 1
		if not flag.is_empty():
			_panel_flags[flag] = false
		if _panel_problem_count <= MAX_REPORT:
			printerr("LAYOUT_200_PANEL_PROBLEM phase=%s panel=%s kind=%s detail=%s" % [
				phase, panel_name, kind, detail])
	return ok


func _audit_panel_scroll_frame(phase: String) -> bool:
	var vp := get_viewport().get_visible_rect()
	var scroll: ScrollContainer = _world.dashboard_scroll
	var ok := true
	if scroll == null or not is_instance_valid(scroll):
		return _panel_expect(false, phase, "dashboard", "scroll", "missing_scroll", "scroll")
	var scroll_rect := scroll.get_global_rect()
	var panel_rect := (_world.dashboard_panel as Control).get_global_rect()
	var content := scroll.get_child(0) as Control
	if content == null:
		return _panel_expect(false, phase, "dashboard", "scroll", "missing_scroll_content", "scroll")
	var content_rect := content.get_global_rect()
	ok = _panel_expect(
		scroll_rect.position.x >= vp.position.x - 0.5
			and scroll_rect.end.x <= vp.end.x + 0.5
			and scroll_rect.position.y >= vp.position.y - 0.5
			and scroll_rect.end.y <= vp.end.y + 0.5,
		phase, "dashboard", "scroll",
		"scroll_outside_viewport scroll=%s vp=%s" % [str(scroll_rect), str(vp)],
		"scroll") and ok
	ok = _panel_expect(
		panel_rect.position.x >= scroll_rect.position.x - 0.5
			and panel_rect.end.x <= scroll_rect.end.x + 0.5
			and content_rect.position.x >= scroll_rect.position.x - 0.5
			and content_rect.end.x <= scroll_rect.end.x + 0.5,
		phase, "dashboard", "scroll",
		"panel_or_content_overflow panel=%s content=%s scroll=%s" % [
			str(panel_rect), str(content_rect), str(scroll_rect)],
		"scroll") and ok
	ok = _panel_expect(
		scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED
			and scroll.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED,
		phase, "dashboard", "scroll", "scroll_modes", "scroll") and ok
	var bar := scroll.get_v_scroll_bar()
	ok = _panel_expect(
		bar.visible and bar.max_value > float(bar.page) + 0.5,
		phase, "dashboard", "scroll",
		"scrollbar_not_scrollable max=%s page=%s" % [
			str(bar.max_value), str(bar.page)],
		"scroll") and ok
	scroll.scroll_vertical = int(bar.max_value) + 1000
	await _frames(2)
	var last_rect := (_world.dashboard_policy_hint as Control).get_global_rect()
	var bottom_ok := scroll.scroll_vertical > 0 \
		and scroll_rect.encloses(last_rect) \
		and scroll.get_global_rect().encloses(last_rect)
	ok = _panel_expect(
		bottom_ok, phase, "dashboard", "scroll",
		"bottom_not_reachable hint=%s scroll=%s y=%s" % [
			str(last_rect), str(scroll.get_global_rect()),
			str(scroll.scroll_vertical)],
		"scroll") and ok
	scroll.scroll_vertical = 0
	await _frames(1)
	return ok


func _audit_f1_panels(phase: String) -> bool:
	var live_ok: bool = await _audit_panel_scroll_frame(phase)
	await _frames(1)
	for panel_name in PANEL_NAMES:
		var panel = _world.get(panel_name)
		live_ok = await _audit_panel_state(
			panel, panel_name, phase, "live", true) and live_ok

	_populate_panel_fixtures()
	await _frames(2)
	var populated_ok: bool = await _audit_panel_scroll_frame(phase)
	await _frames(1)
	for panel_name in PANEL_NAMES:
		var panel = _world.get(panel_name)
		populated_ok = await _audit_panel_state(
			panel, panel_name, phase, "fixture", true) and populated_ok
		populated_ok = _audit_panel_actions(
			panel, panel_name, phase, "fixture") and populated_ok

	var sorts_ok := await _audit_panel_sorts(phase)
	var filters_ok := await _audit_panel_filters(phase)
	var copy_ok := await _audit_panel_copy_states(phase)
	var footers_ok := await _audit_panel_footers(phase)

	_dismiss_panel_action_states()
	await _frames(1)
	if _world.dashboard_visible:
		_world._toggle_dashboard()
		await _frames(1)
	_world._toggle_dashboard()
	await _frames(2)
	_world._update_dashboard()
	await _frames(1)
	var restored_ok: bool = await _audit_panel_scroll_frame(phase)
	await _frames(1)

	var phase_ok := live_ok and populated_ok and sorts_ok \
		and filters_ok and copy_ok and footers_ok and restored_ok
	_panel_phase[phase] = bool(_panel_phase.get(phase, true)) and phase_ok
	return phase_ok


func _audit_panel_state(
	panel, panel_name: String, phase: String, tag: String, do_focus: bool
) -> bool:
	if panel == null or not is_instance_valid(panel) or not (panel is Control):
		return _panel_expect(
			false, phase, panel_name, "layout", tag + ".missing", "scroll")
	var control := panel as Control
	var ok := _panel_expect(
		control.is_visible_in_tree(), phase, panel_name, "layout",
		tag + ".hidden", "scroll")
	var scroll_rect: Rect2 = _world.dashboard_scroll.get_global_rect()
	var content := _world.dashboard_scroll.get_child(0) as Control
	var rect := control.get_global_rect()
	var min_size := control.get_combined_minimum_size()
	ok = _panel_expect(
		rect.size.x > 0.0 and rect.size.y > 0.0
			and rect.position.x >= scroll_rect.position.x - 0.5
			and rect.end.x <= scroll_rect.end.x + 0.5
			and min_size.x <= content.size.x + 0.5,
		phase, panel_name, "layout",
		"%s.rect rect=%s min=%s scroll=%s avail_x=%s" % [
			tag, str(rect), str(min_size), str(scroll_rect),
			str(content.size.x)],
		"scroll") and ok
	var found: Array = []
	var items: Array = []
	_scan_panel(control, control, scroll_rect, found, items)
	_scan_panel_overlaps(items, found)
	_panel_checks += 1
	if not found.is_empty():
		ok = false
		for entry in found:
			_panel_fail_entry(phase, panel_name, tag, entry)
	if do_focus:
		ok = await _audit_panel_focus(control, panel_name, phase, tag) and ok
	return ok


func _panel_fail_entry(phase: String, panel_name: String, tag: String, entry: Dictionary) -> void:
	_panel_problem_count += 1
	if _panel_problem_count <= MAX_REPORT:
		printerr("LAYOUT_200_PANEL_PROBLEM phase=%s panel=%s kind=layout detail=%s.%s %s rect=%s min=%s" % [
			phase, panel_name, tag, str(entry.get("kind", "issue")),
			str(entry.get("path", "")), str(entry.get("rect", Rect2())),
			str(entry.get("min", Vector2.ZERO))])


func _scan_panel(
	control: Control, surface: Control, scroll_rect: Rect2,
	found: Array, items: Array
) -> void:
	if not control.is_visible_in_tree():
		return
	if control != surface:
		var rect := control.get_global_rect()
		var min_size := control.get_combined_minimum_size()
		if rect.size.x > 0.0 and rect.size.y > 0.0:
			if rect.position.x < scroll_rect.position.x - 0.5:
				found.append({
					"kind": "overflow_left",
					"path": _path(control, surface),
					"rect": rect, "min": min_size,
				})
			elif rect.end.x > scroll_rect.end.x + 0.5:
				found.append({
					"kind": "overflow_right",
					"path": _path(control, surface),
					"rect": rect, "min": min_size,
				})
			if TEXT_TYPES.has(control.get_class()) and not _text_clip_opt_out(control):
				if min_size.x > rect.size.x + 0.5:
					found.append({
						"kind": "clip_x",
						"path": _path(control, surface),
						"rect": rect, "min": min_size,
					})
				if min_size.y > rect.size.y + 0.5:
					found.append({
						"kind": "clip_y",
						"path": _path(control, surface),
						"rect": rect, "min": min_size,
					})
			if control is BaseButton or control is LineEdit:
				if rect.size.x < MIN_HIT_TARGET - 0.5 \
						or rect.size.y < MIN_HIT_TARGET - 0.5:
					found.append({
						"kind": "tiny_hit_target",
						"path": _path(control, surface),
						"rect": rect, "min": min_size,
					})
			if control is Label:
				var label := control as Label
				if not label.text.is_empty() \
						and label.autowrap_mode != TextServer.AUTOWRAP_OFF \
						and (rect.size.x < 16.0 or rect.size.y < 12.0):
					found.append({
						"kind": "collapsed_wrap",
						"path": _path(control, surface),
						"rect": rect, "min": min_size,
					})
			if control is BaseButton or control is Label or control is LineEdit:
				items.append({
					"control": control,
					"path": _path(control, surface),
					"rect": rect,
				})
	for child in control.get_children():
		if child is Control:
			_scan_panel(child as Control, surface, scroll_rect, found, items)


func _scan_panel_overlaps(items: Array, found: Array) -> void:
	for i in items.size():
		var a: Dictionary = items[i]
		for j in range(i + 1, items.size()):
			var b: Dictionary = items[j]
			if (a["control"] as Control).is_ancestor_of(b["control"] as Control) \
					or (b["control"] as Control).is_ancestor_of(a["control"] as Control):
				continue
			var inter: Rect2 = (a["rect"] as Rect2).intersection(b["rect"] as Rect2)
			if inter.size.x > 2.0 and inter.size.y > 2.0:
				found.append({
					"kind": "overlap",
					"path": "%s <> %s" % [str(a["path"]), str(b["path"])],
					"rect": inter, "min": Vector2.ZERO,
				})


func _audit_panel_focus(
	surface: Control, panel_name: String, phase: String, tag: String
) -> bool:
	var ok := true
	var controls: Array = []
	_collect_panel_focusables(surface, controls)
	for item in controls:
		var control := item as Control
		if not control.is_visible_in_tree():
			continue
		if control is BaseButton and (control as BaseButton).disabled:
			continue
		if control.focus_mode == Control.FOCUS_NONE:
			ok = _panel_expect(
				false, phase, panel_name, "focus",
				"%s.not_focusable %s" % [tag, _path(control, surface)],
				"focus") and ok
			continue
		var rect := control.get_global_rect()
		if rect.size.x < MIN_HIT_TARGET - 0.5 \
				or rect.size.y < MIN_HIT_TARGET - 0.5:
			ok = _panel_expect(
				false, phase, panel_name, "focus",
				"%s.small_hit %s rect=%s" % [
					tag, _path(control, surface), str(rect)],
				"focus") and ok
		control.grab_focus()
		await _frames(1)
		var scroll: ScrollContainer = _world.dashboard_scroll
		var scroll_rect := scroll.get_global_rect()
		var cr := control.get_global_rect()
		var inside := cr.position.x >= scroll_rect.position.x - 1.0 \
			and cr.end.x <= scroll_rect.end.x + 1.0 \
			and cr.position.y >= scroll_rect.position.y - 1.0 \
			and cr.end.y <= scroll_rect.end.y + 1.0
		ok = _panel_expect(
			control.has_focus() and inside,
			phase, panel_name, "focus",
			"%s.focus %s focused=%s rect=%s scroll=%s" % [
				tag, _path(control, surface), str(control.has_focus()),
				str(cr), str(scroll_rect)],
			"focus") and ok
	return ok


func _collect_panel_focusables(control: Control, out: Array) -> void:
	if not control.is_visible_in_tree():
		return
	if control is BaseButton or control is LineEdit or control is TextEdit:
		out.append(control)
	for child in control.get_children():
		if child is Control:
			_collect_panel_focusables(child as Control, out)


func _audit_panel_actions(
	panel, panel_name: String, phase: String, tag: String
) -> bool:
	if panel == null or not is_instance_valid(panel):
		return _panel_expect(false, phase, panel_name, "actions", tag + ".missing", "actions")
	var ok := true
	if panel.has_method("actions_visible"):
		ok = _panel_expect(
			bool(panel.call("actions_visible")), phase, panel_name, "actions",
			tag + ".actions_visible", "actions") and ok
	for method in ["copy_button", "export_button"]:
		if not panel.has_method(method):
			continue
		var button = panel.call(method)
		var good := button is BaseButton \
			and (button as BaseButton).is_visible_in_tree() \
			and not (button as BaseButton).disabled \
			and (button as BaseButton).focus_mode != Control.FOCUS_NONE
		ok = _panel_expect(
			good, phase, panel_name, "actions",
			"%s.%s" % [tag, method], "actions") and ok
	if SORT_PANELS.has(panel_name):
		var sort_button = _panel_sort_button(panel, panel_name)
		var sort_good := sort_button is BaseButton \
			and (sort_button as BaseButton).is_visible_in_tree() \
			and not (sort_button as BaseButton).disabled \
			and (sort_button as BaseButton).focus_mode != Control.FOCUS_NONE
		ok = _panel_expect(
			sort_good, phase, panel_name, "actions",
			"%s.sort_button" % tag, "actions") and ok
	return ok


func _panel_sort_button(panel, panel_name: String) -> BaseButton:
	if panel == null or not is_instance_valid(panel):
		return null
	if panel.has_method("sort_button"):
		var value = panel.call("sort_button")
		return value as BaseButton if value is BaseButton else null
	if panel_name == "construction_queue_panel":
		return panel.find_child("ConstructionQueueSort", true, false) as BaseButton
	return null


func _audit_panel_sorts(phase: String) -> bool:
	var ok := true
	for panel_name in SORT_PANELS:
		var panel = _world.get(panel_name)
		var button: BaseButton = _panel_sort_button(panel, panel_name)
		if button == null or not button.is_visible_in_tree() or button.disabled:
			ok = _panel_expect(
				false, phase, panel_name, "actions",
				"sort_unavailable", "actions") and ok
			continue
		for _step in 6:
			button.pressed.emit()
			await _frames(1)
			ok = await _audit_panel_state(panel, panel_name, phase, "sort", false) and ok
			ok = _panel_expect(
				button.is_visible_in_tree() and not button.disabled,
				phase, panel_name, "actions", "sort_after_press", "actions") and ok
	return ok


func _audit_panel_filters(phase: String) -> bool:
	var ok := true
	var production = _world.production_panel
	if production == null:
		ok = _panel_expect(false, phase, "production_panel", "actions", "filter_missing", "actions") and ok
	else:
		var search = production.search_edit()
		var clear_button = production.clear_button()
		var sort_button = production.sort_button()
		ok = _panel_expect(
			search is LineEdit and (search as LineEdit).is_visible_in_tree()
				and (search as LineEdit).focus_mode != Control.FOCUS_NONE,
			phase, "production_panel", "actions", "search_field", "actions") and ok
		ok = _panel_expect(
			clear_button is BaseButton and (clear_button as BaseButton).is_visible_in_tree()
				and not (clear_button as BaseButton).disabled,
			phase, "production_panel", "actions", "clear_button", "actions") and ok
		ok = _panel_expect(
			sort_button is BaseButton and (sort_button as BaseButton).is_visible_in_tree()
				and not (sort_button as BaseButton).disabled,
			phase, "production_panel", "actions", "sort_button", "actions") and ok
		if search is LineEdit:
			(search as LineEdit).grab_focus()
			await _frames(1)
			ok = _panel_expect(
				(search as LineEdit).has_focus(), phase, "production_panel",
				"focus", "search_focus", "focus") and ok
		production.set_filter("no-match-query-for-layout")
		await _frames(2)
		ok = _panel_expect(
			production.filter_query() == "no-match-query-for-layout",
			phase, "production_panel", "actions", "filter_applied", "actions") and ok
		ok = await _audit_panel_state(
			production, "production_panel", phase, "filter", false) and ok
		production.clear_filter(false)
		await _frames(2)
		ok = _panel_expect(
			production.filter_query().is_empty(), phase, "production_panel",
			"actions", "filter_cleared", "actions") and ok
		ok = await _audit_panel_state(
			production, "production_panel", phase, "filter_clear", false) and ok

	var staffing = _world.service_staffing_panel
	if staffing == null:
		ok = _panel_expect(false, phase, "service_staffing_panel", "actions", "filter_missing", "actions") and ok
	else:
		for mode in ["all", "staffed", "short", "empty"]:
			staffing.select_filter(mode)
			await _frames(1)
			ok = _panel_expect(
				staffing.filter_mode() == mode, phase, "service_staffing_panel",
				"actions", "staffing_filter_%s" % mode, "actions") and ok
			ok = await _audit_panel_state(
				staffing, "service_staffing_panel", phase, "filter", false) and ok
		staffing.select_filter("all")
		await _frames(1)

	var queue = _world.construction_queue_panel
	if queue == null:
		ok = _panel_expect(false, phase, "construction_queue_panel", "actions", "filter_missing", "actions") and ok
	else:
		for mode in ["all", "active", "stalled"]:
			queue.select_filter(mode)
			await _frames(1)
			ok = _panel_expect(
				queue.filter_mode() == mode, phase, "construction_queue_panel",
				"actions", "queue_filter_%s" % mode, "actions") and ok
			ok = await _audit_panel_state(
				queue, "construction_queue_panel", phase, "filter", false) and ok
		queue.select_filter("all")
		await _frames(1)
	return ok


func _audit_panel_copy_states(phase: String) -> bool:
	var ok := true
	for panel_name in PANEL_NAMES:
		var panel = _world.get(panel_name)
		if panel == null or not panel.has_method("copy_button"):
			continue
		var button = panel.call("copy_button")
		if not (button is BaseButton) or not (button as BaseButton).is_visible_in_tree() \
				or (button as BaseButton).disabled:
			continue
		(button as BaseButton).pressed.emit()
		await _frames(2)
		ok = await _audit_panel_state(
			panel, panel_name, phase, "copy", false) and ok
	return ok


func _audit_panel_footers(phase: String) -> bool:
	var ok := true
	var zone_growth = _world.zone_growth_panel
	if zone_growth == null:
		ok = _panel_expect(false, phase, "zone_growth_panel", "footers", "missing", "footers") and ok
	else:
		var opened: bool = zone_growth.press_grow_next()
		await _frames(2)
		ok = _panel_expect(
			opened and zone_growth.confirm_open(), phase, "zone_growth_panel",
			"footers", "grow_confirm_open", "footers") and ok
		ok = await _audit_panel_state(
			zone_growth, "zone_growth_panel", phase, "footer", true) and ok
		for node_name in ["ConfirmGrow", "CancelGrow"]:
			var button := zone_growth.find_child(node_name, true, false) as BaseButton
			ok = _panel_expect(
				button != null and button.is_visible_in_tree() and not button.disabled,
				phase, "zone_growth_panel", "footers",
				"%s_button" % node_name, "footers") and ok
		ok = _panel_expect(
			zone_growth.cancel_grow(), phase, "zone_growth_panel",
			"footers", "grow_confirm_cancel", "footers") and ok
		await _frames(1)

	var maintenance = _world.maintenance_panel
	if maintenance == null:
		ok = _panel_expect(false, phase, "maintenance_panel", "footers", "missing", "footers") and ok
	else:
		var opened: bool = maintenance.press_repair_all()
		await _frames(2)
		ok = _panel_expect(
			opened and maintenance.confirm_open(), phase, "maintenance_panel",
			"footers", "repair_confirm_open", "footers") and ok
		ok = await _audit_panel_state(
			maintenance, "maintenance_panel", phase, "footer", true) and ok
		for node_name in ["ConfirmRepairAll", "CancelRepairAll"]:
			var button := maintenance.find_child(node_name, true, false) as BaseButton
			ok = _panel_expect(
				button != null and button.is_visible_in_tree() and not button.disabled,
				phase, "maintenance_panel", "footers",
				"%s_button" % node_name, "footers") and ok
		ok = _panel_expect(
			maintenance.cancel_repair_all(), phase, "maintenance_panel",
			"footers", "repair_confirm_cancel", "footers") and ok
		await _frames(1)

	var loans = _world.loans_panel
	if loans == null:
		ok = _panel_expect(false, phase, "loans_panel", "footers", "missing", "footers") and ok
	else:
		var borrow_opened: bool = loans.press_borrow()
		await _frames(2)
		ok = _panel_expect(
			borrow_opened and loans.borrow_open(), phase, "loans_panel",
			"footers", "borrow_form_open", "footers") and ok
		ok = await _audit_panel_state(
			loans, "loans_panel", phase, "borrow_footer", true) and ok
		var borrow_input = loans.borrow_input_node()
		ok = _panel_expect(
			borrow_input is LineEdit and (borrow_input as LineEdit).is_visible_in_tree()
				and (borrow_input as LineEdit).focus_mode != Control.FOCUS_NONE,
			phase, "loans_panel", "footers", "borrow_input", "footers") and ok
		ok = _panel_expect(
			loans.cancel_borrow(), phase, "loans_panel",
			"footers", "borrow_form_cancel", "footers") and ok
		await _frames(1)
		var repay_opened: bool = loans.press_repay_at(0)
		await _frames(2)
		ok = _panel_expect(
			repay_opened and loans.confirm_open(), phase, "loans_panel",
			"footers", "repay_confirm_open", "footers") and ok
		ok = await _audit_panel_state(
			loans, "loans_panel", phase, "repay_footer", true) and ok
		for node_name in ["ConfirmRepay", "CancelRepay"]:
			var button := loans.find_child(node_name, true, false) as BaseButton
			ok = _panel_expect(
				button != null and button.is_visible_in_tree() and not button.disabled,
				phase, "loans_panel", "footers",
				"%s_button" % node_name, "footers") and ok
		ok = _panel_expect(
			loans.cancel_repay(), phase, "loans_panel",
			"footers", "repay_confirm_cancel", "footers") and ok
		await _frames(1)
	return ok


func _dismiss_panel_action_states() -> void:
	if _world == null:
		return
	if _world.zone_growth_panel != null and _world.zone_growth_panel.confirm_open():
		_world.zone_growth_panel.cancel_grow()
	if _world.maintenance_panel != null and _world.maintenance_panel.confirm_open():
		_world.maintenance_panel.cancel_repair_all()
	if _world.loans_panel != null:
		if _world.loans_panel.confirm_open():
			_world.loans_panel.cancel_repay()
		if _world.loans_panel.borrow_open():
			_world.loans_panel.cancel_borrow()


func _populate_panel_fixtures() -> void:
	_world.production_panel.refresh(_fixture_production())
	_world.zone_mix_panel.refresh(_fixture_zone_mix())
	_world.district_budget_panel.refresh(_fixture_district_budget())
	_world.happiness_panel.refresh(_fixture_happiness())
	_world.zone_growth_panel.refresh(_fixture_zone_growth(), _fixture_zone_growth_plan())
	_world.maintenance_panel.refresh(_fixture_maintenance())
	_world.loans_panel.refresh(_fixture_loans())
	_world.service_staffing_panel.refresh(_fixture_service_staffing())
	_world.events_summary_panel.refresh(_fixture_events())
	var queue: Array = _fixture_construction_queue()
	_world.construction_queue_panel.refresh(queue[0], queue[1])
	_world.budget_panel.refresh(_fixture_budget())


func _fixture_production() -> Dictionary:
	return {
		"ok": true, "seed": 2026, "open": true, "empty": false,
		"site_count": 3, "shown_sites": 3, "overflow_sites": 0,
		"working_sites": 1, "stalled_sites": 1, "no_worker_sites": 1,
		"total_workers": 6, "total_slots": 12, "materials_stock": 50000,
		"stockpile": [
			{
				"id": "wood", "key": "wood",
				"name_key": "base.ui.production.resource.wood", "name": "Wood",
				"unit": "units", "available": true, "missing": false,
				"status": "surplus", "amount": 120.0, "produced_per_day": 16.0,
				"consumed_per_day": 0.0, "net_per_day": 16.0,
			},
			{
				"id": "food", "key": "food",
				"name_key": "base.ui.production.resource.food", "name": "Food",
				"unit": "units", "available": true, "missing": false,
				"status": "surplus", "amount": 80.0, "produced_per_day": 30.0,
				"consumed_per_day": 20.0, "net_per_day": 10.0,
			},
			{
				"id": "hides", "key": "hides",
				"name_key": "base.ui.production.resource.hides", "name": "Hides",
				"unit": "units", "available": true, "missing": false,
				"status": "balanced", "amount": 5.0, "produced_per_day": 4.0,
				"consumed_per_day": 4.0, "net_per_day": 0.0,
			},
			{
				"id": "materials", "key": "materials",
				"name_key": "base.ui.production.resource.materials",
				"name": "Materials", "unit": "litres", "available": true,
				"missing": false, "status": "not_modeled",
				"reason": "rates_not_modeled", "amount": 50000.0,
			},
		],
		"sites": [
			{
				"placement_id": 1, "name": "Valley Farm",
				"blueprint_id": "test:farm", "kind": "farm",
				"workers": 4, "slots": 6, "condition": 0.9,
				"status": "working", "reason": null,
				"output_per_worker_day": {"wood": 0.0, "food": 12.0, "hides": 0.0},
				"output_per_day": {"wood": 0.0, "food": 48.0, "hides": 0.0},
				"produced_per_day": 48.0, "lifetime_produced": 240.0,
				"stock": null, "stock_tracked": false,
			},
			{
				"placement_id": 2, "name": "Hunting Lodge",
				"blueprint_id": "test:hunt", "kind": "hunt",
				"workers": 2, "slots": 4, "condition": 0.75,
				"status": "stalled", "reason": "under_construction",
				"output_per_worker_day": {"wood": 0.0, "food": 6.0, "hides": 2.0},
				"output_per_day": {"wood": 0.0, "food": 12.0, "hides": 4.0},
				"produced_per_day": 16.0, "lifetime_produced": 30.0,
				"stock": null, "stock_tracked": false,
			},
			{
				"placement_id": 3, "name": "Lumber Camp",
				"blueprint_id": "test:lumber", "kind": "lumberjack",
				"workers": 0, "slots": 2, "condition": 1.0,
				"status": "no_workers", "reason": "no_workers",
				"output_per_worker_day": {"wood": 8.0, "food": 0.0, "hides": 0.0},
				"output_per_day": {"wood": 0.0, "food": 0.0, "hides": 0.0},
				"produced_per_day": 0.0, "lifetime_produced": 0.0,
				"stock": null, "stock_tracked": false,
			},
		],
		"supplies": {
			"food_available": true, "food_supply": 0.9,
			"water_available": true, "water_supply": 1.0,
			"power_available": true, "power_supply": 0.8,
		},
		"waste": {
			"open": true, "generated": 12.0, "collected": 9.0,
			"diverted": 3.0, "landfilled": 6.0, "uncollected": 0.0,
			"landfill_fill_percent": 25.0, "recycling_share": 0.25,
			"recycling_capacity": 500.0, "blocked_sites": 0,
		},
	}


func _fixture_zone_mix() -> Dictionary:
	return {
		"ok": true,
		"counts": {
			"residential": 6, "commercial": 2, "industrial": 3, "park": 2,
		},
		"mix": {},
		"settlements": [
			{
				"id": 1, "name": "Alpha",
				"counts": {
					"residential": 4, "commercial": 1,
					"industrial": 1, "park": 1,
				},
				"mix": {},
			},
		],
	}


func _fixture_district_budget() -> Dictionary:
	return {
		"ok": true, "open": true, "month_days": 30, "day_of_month": 10,
		"days_elapsed": 9.0, "reconciles": true,
		"rows": [
			{
				"ok": true, "kind": "district", "id": 1, "name": "Alpha",
				"net_contribution": 1500.0, "income_total": 3000.0,
				"expense_total": 1500.0,
				"cells": {"residential": 4, "total": 4},
			},
			{
				"ok": true, "kind": "settlement", "id": 2, "name": "Beta",
				"net_contribution": -250.0, "income_total": 1000.0,
				"expense_total": 1250.0,
				"cells": {"industrial": 2, "total": 2},
			},
			{
				"ok": true, "kind": "outside", "id": 0,
				"name": "Outside districts", "net_contribution": 10.0,
				"income_total": 10.0, "expense_total": 0.0,
				"cells": {"park": 1, "total": 1},
			},
		],
	}


func _fixture_happiness() -> Dictionary:
	var factors: Array = []
	for key in [
		"budget", "clinic", "commute", "condition", "employment", "fire",
		"food", "health", "housing", "land_value", "police", "power_service",
		"rest", "safety", "school", "taxes", "water", "water_service",
	]:
		factors.append({
			"id": key, "available": true, "status": "good", "unit": "share",
			"value": 0.82, "weight": 0.15, "contribution": 0.12,
			"label": str(key).capitalize(), "reason": "",
			"reason_key": "", "reason_label": "",
		})
	return {
		"ok": true, "available": true, "empty": false, "happiness": 0.78,
		"factors": factors,
		"top_driver": {
			"id": "food", "available": true, "status": "good",
			"unit": "share", "value": 0.82, "weight": 0.2,
			"contribution": 0.16, "label": "Food",
		},
		"top_driver_id": "food", "factor_count": 18, "exact_count": 5,
		"diagnostic_count": 13, "population": 1234, "households": 432,
		"contribution_sum": 0.78, "reconcile_delta": 0.0,
		"reconcile_tolerance": 0.01, "reconcile": true,
	}


func _fixture_zone_growth() -> Dictionary:
	return {
		"ok": true, "total": 4, "ready": 1, "blocked": 3,
		"truncated": false,
		"reasons": {
			"no_road": 1, "no_demand": 1, "no_water": 1,
			"no_power": 0, "ready": 1,
		},
		"cells": [],
	}


func _fixture_zone_growth_plan() -> Dictionary:
	return {
		"ok": true, "status": "ready", "can_grow": true,
		"candidate": {
			"starter_id": "base:cottage", "blueprint_name": "Cottage",
			"x": 12, "z": 34, "rotation_deg": 90,
			"installment_cost": 120.0,
		},
	}


func _fixture_maintenance() -> Dictionary:
	return {
		"ok": true, "found": true, "count": 3, "eligible": 3,
		"cost": 365.75, "total_cost": 365.75, "balance": 1200.5,
		"treasury_open": true, "affordable": true, "can_repair": true,
		"code": "", "monthly_income_gain": 12.25,
		"skips": {"not_complete": 3, "at_full_condition": 4},
		"skipped": 7,
		"items": [
			{
				"id": 2, "name": "Cottage", "condition": 0.6,
				"condition_before": 0.6, "cost": 100.5,
			},
			{
				"id": 5, "name": "Workshop", "condition": 0.4,
				"condition_before": 0.4, "cost": 15.25,
			},
			{
				"id": 1, "name": "Clinic", "condition": 0.25,
				"condition_before": 0.25, "cost": 250.0,
			},
		],
	}


func _fixture_loan(
	index: int, principal: float, balance: float, payment: float,
	interest: float, next_payment: float, days: float,
	proj_interest: float, total: float, payoff: int
) -> Dictionary:
	return {
		"index": index, "principal": principal, "balance": balance,
		"rate_per_day": 0.0005, "payment_per_day": payment,
		"interest_per_day": interest, "next_payment": next_payment,
		"remaining_days": days, "projected_interest": proj_interest,
		"total_remaining": total, "payoff_day": payoff,
	}


func _fixture_loans() -> Dictionary:
	return {
		"ok": true, "open": true, "balance": 120_000.0,
		"bankrupt": false, "can_borrow": true,
		"loan_rate_per_day": 0.0005, "loan_term_days": 365.0,
		"max_loan": 250_000.0, "max_total_debt": 500_000.0,
		"max_loans": 8, "debt": 50_000.0, "loan_count": 2,
		"loan_interest_per_day": 25.0, "loan_payment_per_day": 300.0,
		"loans": [
			_fixture_loan(
				0, 50_000.0, 40_000.0, 200.0, 20.0, 220.0, 200.0,
				1_234.5, 41_234.5, 200),
			_fixture_loan(
				1, 30_000.0, 10_000.0, 100.0, 5.0, 105.0, 100.0,
				500.0, 10_500.0, 150),
		],
	}


func _fixture_service_staffing() -> Dictionary:
	var names := ["school", "clinic", "fire", "police"]
	var statuses := ["staffed", "short", "empty", "incomplete"]
	var sites_counts := [1, 1, 1, 1]
	var operational := [1, 1, 1, 0]
	var incomplete := [0, 0, 0, 1]
	var required := [2, 3, 4, 0]
	var assigned := [2, 1, 0, 0]
	var ratios := [1.0, 1.0 / 3.0, 0.0, 0.0]
	var supplies := [1.0, 0.5, 0.0, 0.0]
	var uncovered := [1, 2, 3, 0]
	var site_ids := [10, 20, 30, 40]
	var kinds: Array = []
	var sites: Array = []
	for index in 4:
		kinds.append({
			"kind": names[index], "available": true,
			"sites": sites_counts[index], "operational": operational[index],
			"incomplete": incomplete[index],
			"required_staff": required[index],
			"assigned_staff": assigned[index], "ratio": ratios[index],
			"status": statuses[index],
			"reason": "site_building" if index == 3 else (
				"understaffed" if statuses[index] == "short" else (
					"no_workers" if statuses[index] == "empty" else "")),
			"supply": supplies[index], "coverage": supplies[index],
			"demand": 4.0, "capacity": 200.0,
			"covered_buildings": 1,
			"uncovered_buildings": uncovered[index],
		})
		if index == 3:
			sites.append({
				"placement_id": site_ids[index], "kind": names[index],
				"tier": "basic", "operational": false,
				"required_staff": 4, "assigned_staff": 0, "ratio": 0.0,
				"status": "incomplete", "reason": "site_building",
				"build_days_remaining": 1.5,
			})
		else:
			sites.append({
				"placement_id": site_ids[index], "kind": names[index],
				"tier": "basic", "operational": true,
				"required_staff": required[index],
				"assigned_staff": assigned[index], "ratio": ratios[index],
				"status": statuses[index],
				"reason": "understaffed" if statuses[index] == "short" else (
					"no_workers" if statuses[index] == "empty" else ""),
				"build_days_remaining": 0.0,
			})
	return {
		"ok": true, "seed": 2026, "open": true, "workers_available": true,
		"available": true, "reason": "", "population": 5, "city_workers": 5,
		"counts": {
			"sites": 4, "operational": 3, "incomplete": 1,
			"required_staff": 9, "assigned_staff": 3, "staffed_kinds": 1,
			"short_kinds": 1, "empty_kinds": 1, "uncovered_buildings": 6,
			"shortage_kinds": ["clinic", "fire"],
		},
		"kinds": kinds, "sites": sites, "checksum": "0000000000000000",
	}


func _fixture_events() -> Dictionary:
	return {
		"ok": true, "open": true, "day": 4,
		"active": [
			{
				"id": 10, "kind": "festival", "start_day": 2, "end_day": 8,
				"happiness_per_day": 0.15, "happiness_total": 0.9,
				"attendance_total": 1200, "cost": 500,
			},
			{
				"id": 3, "kind": "market", "start_day": 1, "end_day": 5,
				"happiness_per_day": 0.08, "happiness_total": 0.32,
				"attendance_total": 300, "cost": 100,
			},
		],
		"upcoming": [
			{
				"id": 20, "kind": "fair", "start_day": 9, "end_day": 13,
				"happiness_per_day": 0.12, "cost": 200,
			},
			{
				"id": 2, "kind": "market", "start_day": 6, "end_day": 9,
				"happiness_per_day": 0.08, "cost": 100,
			},
		],
	}


func _fixture_construction_queue() -> Array:
	var sites := [
		{
			"id": 9, "phase": "complete", "phase_progress": 1.0,
			"progress": 1.0, "complete": true,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 0, "crew_assigned": 0, "trade": "engineer",
		},
		{
			"id": 7, "phase": "envelope", "phase_progress": 0.1,
			"progress": 0.1, "complete": false, "stall_reason": "materials",
			"eta_s": 99.0, "materials_required": 200,
			"materials_delivered": 0, "crew_required": 3,
			"crew_assigned": 0, "trade": "carpenter",
		},
		{
			"id": 4, "phase": "structure", "phase_progress": 0.75,
			"progress": 0.75, "complete": false,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 4, "crew_assigned": 4, "trade": "carpenter",
		},
		{
			"id": 5, "phase": "foundation", "phase_progress": 0.25,
			"progress": 0.25, "complete": false, "stall_reason": "payment",
			"payment_stalled": true, "materials_required": 100,
			"materials_delivered": 20, "crew_required": 3,
			"crew_assigned": 2, "trade": "mason",
		},
		{
			"id": 2, "phase": "survey", "phase_progress": 0.5,
			"progress": 0.5, "complete": false, "eta_s": 65.0,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 1, "crew_assigned": 1, "trade": "laborer",
		},
	]
	var placements := [
		{"id": 2, "blueprint_id": "base:cottage", "name": "Cottage"},
		{"id": 4, "blueprint_id": "base:workshop", "name": "Workshop"},
		{"id": 5, "blueprint_id": "base:cottage", "name": "Cottage"},
		{"id": 7, "blueprint_id": "base:workshop", "name": "Workshop"},
		{"id": 9, "blueprint_id": "base:cottage", "name": "Cottage"},
	]
	return [
		{"ok": true, "count": sites.size(), "sites": sites,
			"checksum": "0000000000000000"},
		{"ok": true, "placements": placements},
	]


func _fixture_budget() -> Dictionary:
	return {
		"ok": true, "open": true, "complete": false,
		"period": {"month_days": 30, "day_of_month": 11, "days_elapsed": 10.5},
		"lines": [
			{"category": "resident_tax", "kind": "income",
				"available": true, "amount": 4800.0, "contributors": []},
			{"category": "business_tax", "kind": "income",
				"available": true, "amount": 1200.0, "contributors": []},
			{"category": "settlement_tax", "kind": "income",
				"available": true, "amount": 300.0, "contributors": []},
			{"category": "refunds", "kind": "income",
				"available": false, "contributors": []},
			{"category": "wages", "kind": "expense",
				"available": true, "amount": 6000.0, "contributors": []},
			{"category": "building_upkeep", "kind": "expense",
				"available": true, "amount": 500.0, "contributors": []},
			{
				"category": "utility_upkeep", "kind": "expense",
				"available": true, "amount": 90.0,
				"contributors": [
					{"id": 7, "label": "power", "amount": 30.0},
					{"id": 3, "label": "water", "amount": 60.0},
				],
			},
			{
				"category": "service_funding", "kind": "expense",
				"available": true, "amount": 240.0,
				"contributors": [
					{"id": 9, "label": "school", "amount": 120.0},
					{"id": 10, "label": "fire", "amount": 60.0},
					{"id": 11, "label": "clinic", "amount": 60.0},
				],
			},
			{
				"category": "loan_service", "kind": "expense",
				"available": true, "amount": 400.0,
				"contributors": [{"id": 1, "label": "loan", "amount": 400.0}],
			},
			{"category": "construction", "kind": "expense",
				"available": false, "contributors": []},
		],
		"income_total": 6300.0, "expense_total": 7230.0, "total": -930.0,
	}
