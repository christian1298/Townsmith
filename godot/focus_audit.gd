extends Node

## Generic focus-ring integrity audit across the major UI panels (docs/102).
##
## One fixed list of panels/scenes is instantiated from the real scenes and
## scripts, every focusable Control in each panel is collected, and for each
## one the audit asserts:
##   - focus_neighbor_top/bottom/left/right is empty or resolves to a Control
##     that can actually receive focus (visible in tree, FOCUS_ALL, enabled);
##   - walking focus_next / focus_previous from the first focusable control
##     visits every focusable control and returns to the start: a closed ring,
##     no orphans, no infinite loop over N steps;
##   - no focusable control is unreachable from the first one.
##
## The walk follows an explicit focus_next / focus_previous path when the
## control sets one, and the panel-scoped scene-tree order (the engine's
## default) otherwise, wrapping at the end. Working in panel scope keeps the
## audit independent of unrelated HUD controls around the panel.
##
## Run headless; prints exactly one marker:
##   FOCUS_AUDIT status=ok scenes=<n> controls=<n> rings=1 orphans=0
## On failure it lists `scene:control reason=...` lines and exits 1.

const MainMenuScene = preload("res://main_menu.tscn")
const WorldScene = preload("res://world_placement.tscn")
const DistrictScene = preload("res://district_panel.tscn")
const ModManagerScene = preload("res://mod_manager.tscn")
const ChatScene = preload("res://chat_panel.tscn")

const AUDITED_SCENES: Array[String] = [
	"main_menu",
	"pause_menu",
	"dashboard",
	"advisor",
	"district",
	"events",
	"build_catalog",
	"data_table",
	"mod_manager",
	"settings",
	"controls_help",
	"bus_lines",
	"loans",
	"locate",
	"maintenance",
	"land_value",
	"achievements",
	"first_hour",
	"chat",
	"photo_mode",
]

var _world
var _menu
var _standalone: Array[Node] = []
var _scenes := 0
var _controls := 0
var _orphans := 0
var _ring_failed := false
var _failures: PackedStringArray = []
var _dashboard_open := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()
	_report()


func _run() -> void:
	_menu = MainMenuScene.instantiate()
	add_child(_menu)
	await get_tree().process_frame
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_build_fixture_city()

	for scene_name in AUDITED_SCENES:
		await _prepare(scene_name)
		await get_tree().process_frame
		for root in _roots(scene_name):
			_audit(scene_name, root)
		await _cleanup(scene_name)
		await get_tree().process_frame


## A road plus two completed cottages gives the dashboard and its sections a
## real, populated city without touching a save slot.
func _build_fixture_city() -> void:
	if not bool(_world._add_road(180, 125, 200, 125).get("ok", false)):
		_fail("fixture", "world", "road placement failed")
		return
	_world._refresh_starter_order()
	var cottage_index: int = _world.starter_ids.find("base:cottage")
	if cottage_index < 0 or not _world._select_starter(cottage_index, false):
		_fail("fixture", "world", "starter cottage unavailable")
		return
	_world.target_x = 169.0
	_world.target_z = 125.0
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if _world.preview_valid and _world._place_at_target():
		_world._advance_construction(1000.0)
	else:
		_fail("fixture", "world", "first cottage placement failed")
	var second_placed := false
	for cell in [Vector2i(181, 139), Vector2i(155, 125), Vector2i(169, 111), Vector2i(183, 153)]:
		_world.target_x = float(cell.x)
		_world.target_z = float(cell.y)
		_world.rotation_deg = 0
		_world._refresh_preview(true)
		if _world.preview_valid and _world._place_at_target():
			second_placed = true
			break
	if second_placed:
		_world._advance_construction(1000.0)
	else:
		_fail("fixture", "world", "second cottage placement failed")
	for _step in 12:
		if int(_world.core.city_summary().get("population", 0)) >= 6:
			break
		_world.core.population_tick(_world.SEED, 120.0)


func _prepare(scene_name: String) -> void:
	match scene_name:
		"main_menu":
			pass
		"pause_menu":
			_world.pause_menu.open()
			get_tree().paused = false
		"dashboard", "advisor", "loans", "maintenance":
			if not _dashboard_open:
				_dashboard_open = bool(_world._toggle_dashboard())
		"district":
			_add_standalone(DistrictScene.instantiate())
		"events":
			_world.events_panel.open({})
		"build_catalog":
			_world._open_build_catalog()
		"data_table":
			_world.data_table.open(_world.data_table_state(), "city")
		"mod_manager":
			var mods := ModManagerScene.instantiate()
			mods.configure(true)
			_add_standalone(mods)
		"settings":
			_menu._open_settings()
		"controls_help":
			_world.controls_help.open()
		"bus_lines":
			_world.bus_overlay.open_overview()
		"locate":
			_world._open_locate_panel()
		"land_value":
			_world._open_land_value_panel()
		"achievements":
			_world._refresh_achievements()
			_world.achievements_panel.open(_world.achievements_last_state)
		"first_hour":
			_world.first_hour_guide.open()
		"chat":
			var chat := ChatScene.instantiate()
			chat.embed_mode = true
			_add_standalone(chat)
		"photo_mode":
			_world._enter_photo_mode()


func _cleanup(scene_name: String) -> void:
	match scene_name:
		"pause_menu":
			_world.pause_menu.resume()
		"events":
			_world.events_panel.close()
		"build_catalog":
			_world._close_build_catalog()
		"data_table":
			_world.data_table.close()
		"settings":
			_menu._close_settings()
		"controls_help":
			_world.controls_help.close()
		"bus_lines":
			_world.bus_overlay.close_overview()
		"locate":
			_world._close_locate_panel()
		"land_value":
			_world._close_land_value_panel()
		"achievements":
			_world.achievements_panel.close()
		"first_hour":
			_world.first_hour_guide.close()
		"photo_mode":
			_world._exit_photo_mode()
		"district", "mod_manager", "chat":
			_free_standalone()
	# The dashboard and the main menu stay open for the entries that share them.
	if scene_name == "maintenance" and _dashboard_open:
		_world._toggle_dashboard()
		_dashboard_open = false


func _add_standalone(node: Node) -> void:
	add_child(node)
	_standalone.append(node)


func _free_standalone() -> void:
	for node in _standalone:
		if is_instance_valid(node):
			node.queue_free()
	_standalone.clear()


func _roots(scene_name: String) -> Array:
	match scene_name:
		"main_menu":
			return [_menu]
		"pause_menu":
			return [_world.pause_menu._root]
		"dashboard":
			return [_world.dashboard_panel]
		"advisor":
			return [_world.advisor_panel]
		"district", "mod_manager", "chat":
			return [_standalone[0]] if not _standalone.is_empty() else []
		"events":
			return [_world.events_panel]
		"build_catalog":
			return [_world.build_catalog]
		"data_table":
			return [_world.data_table._root]
		"settings":
			return [_menu._settings_overlay]
		"controls_help":
			return [_world.controls_help._root]
		"bus_lines":
			return [_world.bus_overlay._overview_root]
		"loans":
			return [_world.loans_panel]
		"locate":
			return [_world.locate_panel]
		"maintenance":
			return [_world.maintenance_panel]
		"land_value":
			return [_world.land_value_panel]
		"achievements":
			return [_world.achievements_panel]
		"first_hour":
			return [_world.first_hour_guide]
		"photo_mode":
			return [_world.photo_mode._root]
	return []


# --- audit ---------------------------------------------------------------


func _audit(scene_name: String, root: Node) -> void:
	_scenes += 1
	if root == null or not is_instance_valid(root):
		_fail(scene_name, "<root>", "missing panel root")
		return
	var focusables := _collect_focusables(root)
	_controls += focusables.size()
	if focusables.is_empty():
		_fail(scene_name, str(root.name), "no focusable controls")
		return
	for control in focusables:
		_check_neighbor(scene_name, control, "top", control.focus_neighbor_top)
		_check_neighbor(scene_name, control, "bottom", control.focus_neighbor_bottom)
		_check_neighbor(scene_name, control, "left", control.focus_neighbor_left)
		_check_neighbor(scene_name, control, "right", control.focus_neighbor_right)
		_check_neighbor(scene_name, control, "next", control.focus_next)
		_check_neighbor(scene_name, control, "previous", control.focus_previous)
	_check_ring(scene_name, focusables, true)
	_check_ring(scene_name, focusables, false)


func _collect_focusables(root: Node) -> Array[Control]:
	var found: Array[Control] = []
	_collect_into(root, found)
	return found


func _collect_into(node: Node, found: Array[Control]) -> void:
	if node is Control and _is_focusable(node):
		found.append(node)
	for child in node.get_children():
		_collect_into(child, found)


func _is_focusable(control: Control) -> bool:
	if control == null or not is_instance_valid(control):
		return false
	if control.focus_mode != Control.FOCUS_ALL:
		return false
	if not control.is_visible_in_tree():
		return false
	if control is BaseButton and (control as BaseButton).disabled:
		return false
	return true


func _check_neighbor(
	scene_name: String, control: Control, side: String, path: NodePath
) -> void:
	if path.is_empty():
		return
	var target := control.get_node_or_null(path)
	if target == null:
		_fail(scene_name, _label(control), "focus_neighbor_%s points to a missing node" % side)
		return
	if not (target is Control):
		_fail(scene_name, _label(control), "focus_neighbor_%s is not a Control" % side)
		return
	var target_control := target as Control
	if not _is_focusable(target_control):
		_fail(
			scene_name,
			_label(control),
			"focus_neighbor_%s points to a non-focusable control (%s)" % [side, _label(target_control)]
		)


func _check_ring(scene_name: String, focusables: Array[Control], forward: bool) -> void:
	var first := focusables[0]
	var order := {}
	for index in focusables.size():
		order[focusables[index]] = index
	var seen := {}
	var current := first
	for step in focusables.size():
		if seen.has(current):
			_ring_failed = true
			_fail(
				scene_name,
				_label(current),
				"ring repeats after %d of %d controls" % [step, focusables.size()]
			)
			_report_unreachable(scene_name, focusables, seen)
			return
		seen[current] = step
		var next := _ring_step(current, focusables, order, forward)
		if next == null:
			_ring_failed = true
			_fail(
				scene_name,
				_label(current),
				"ring dead end after %d of %d controls" % [step, focusables.size()]
			)
			_report_unreachable(scene_name, focusables, seen)
			return
		if not order.has(next):
			_ring_failed = true
			_fail(
				scene_name,
				_label(current),
				"ring leaves the panel to %s" % _label(next)
			)
			_report_unreachable(scene_name, focusables, seen)
			return
		current = next
	if current != first:
		_ring_failed = true
		_fail(
			scene_name,
			_label(first),
			"ring does not return to the first control after %d steps" % focusables.size()
		)
	_report_unreachable(scene_name, focusables, seen)


func _ring_step(
	control: Control, focusables: Array[Control], order: Dictionary, forward: bool
) -> Control:
	var explicit: NodePath = control.focus_next if forward else control.focus_previous
	if not explicit.is_empty():
		var target := control.get_node_or_null(explicit)
		if target is Control:
			return target as Control
		return null
	var index: int = order[control]
	var next_index: int = (index + 1) % focusables.size() if forward \
		else (index - 1 + focusables.size()) % focusables.size()
	return focusables[next_index]


func _report_unreachable(scene_name: String, focusables: Array[Control], seen: Dictionary) -> void:
	var missed := 0
	for control in focusables:
		if not seen.has(control):
			missed += 1
			_fail(scene_name, _label(control), "unreachable from the first focusable control")
	_orphans += missed


func _label(control: Control) -> String:
	if control == null or not is_instance_valid(control):
		return "<freed>"
	var parent := control.get_parent()
	var path := str(control.name)
	while parent != null and parent is Control:
		path = str(parent.name) + "/" + path
		parent = parent.get_parent()
	return path


func _fail(scene_name: String, control_label: String, reason: String) -> void:
	_failures.append("%s:%s reason=%s" % [scene_name, control_label, reason])


func _report() -> void:
	for line in _failures:
		print("FOCUS_AUDIT_FAIL ", line)
	var rings := 0 if _ring_failed else 1
	if _failures.is_empty():
		print(
			"FOCUS_AUDIT status=ok scenes=%d controls=%d rings=1 orphans=0"
			% [_scenes, _controls]
		)
		get_tree().quit(0)
		return
	print(
		"FOCUS_AUDIT status=error scenes=%d controls=%d rings=%d orphans=%d failures=%d"
		% [_scenes, _controls, rings, _orphans, _failures.size()]
	)
	get_tree().quit(1)
