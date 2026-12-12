extends SceneTree

## Pad-only build-loop contract (docs/101 "Gamepad coverage").
##
## Runs the real main menu and world-placement scenes, drives them only with
## synthetic `InputEventJoypadButton` / `InputEventJoypadMotion` events, and
## checks that focus never end-dead between steps:
##
##   menu     D-pad moves the menu ring and A opens New City
##   library  Y opens the blueprint library, A loads a seeded package
##   place    the left stick moves the ghost target
##   rotate   X rotates the ghost
##   build    A commits the placement
##   save     Start opens pause, D-pad Down + A save, B resumes
##   focus    a visible, focused Control exists after every transition
##
## Final marker:
##   GAMEPAD_PLAYTHROUGH status=ok steps=7 menu=1 library=1 place=1 rotate=1 \
##     build=1 save=1 focus=1
##
## Usage (wrapped by scripts/smoke_gamepad_playthrough.sh):
##   godot --headless --path godot -s res://gamepad_playthrough_smoke.gd -- \
##     --library-root /abs/lib --world-save /abs/save/world.json

const SCENE_FRAMES := 240

var _steps := 0
var _menu_ok := 0
var _library_ok := 0
var _place_ok := 0
var _rotate_ok := 0
var _build_ok := 0
var _save_ok := 0
var _focus_ok := 0
var _focus_checks := 0
var _key_events := 0
var _problem := ""


func _initialize() -> void:
	await _run()
	if _problem.is_empty() and _steps == 7 and _focus_ok == 1:
		print("GAMEPAD_PLAYTHROUGH status=ok steps=%d menu=%d library=%d place=%d rotate=%d build=%d save=%d focus=%d" % [
			_steps, _menu_ok, _library_ok, _place_ok, _rotate_ok, _build_ok, _save_ok, _focus_ok])
		quit(0)
	else:
		printerr("GAMEPAD_PLAYTHROUGH_FAIL %s steps=%d focus_checks=%d keys=%d" % [
			_problem, _steps, _focus_checks, _key_events])
		print("GAMEPAD_PLAYTHROUGH status=error steps=%d menu=%d library=%d place=%d rotate=%d build=%d save=%d focus=%d problem=%s" % [
			_steps, _menu_ok, _library_ok, _place_ok, _rotate_ok, _build_ok, _save_ok, _focus_ok, _problem])
		quit(1)


func _fail(code: String) -> void:
	if _problem.is_empty():
		_problem = code


func _run() -> void:
	# 1. Main menu: real scene, real focus ring, pad navigation only.
	var menu = load("res://main_menu.tscn").instantiate()
	root.add_child(menu)
	current_scene = menu
	await process_frame
	await process_frame
	_steps += 1
	if not _expect_focus("menu_open"):
		return
	var focus := _focus_name()
	if focus != "Item_new_city":
		_fail("menu_focus=" + focus)
		return
	await _tap_button(JOY_BUTTON_DPAD_DOWN)
	if _focus_name() != "Item_blueprints":
		_fail("menu_down")
		return
	await _tap_button(JOY_BUTTON_DPAD_UP)
	if _focus_name() != "Item_new_city":
		_fail("menu_up")
		return
	_menu_ok = 1

	# A is the built-in `ui_accept` binding added by InputBindings.
	await _tap_button(JOY_BUTTON_A)
	var world = await _wait_for_world()
	if world == null:
		_fail("menu_transition")
		return
	await process_frame
	await process_frame
	if not _expect_focus("world_open"):
		return

	# Seed the same content-addressed library the editor uses, then load it
	# through the world picker.
	var library_root := str(world._library_root)
	DirAccess.make_dir_recursive_absolute(library_root)
	var source := ProjectSettings.globalize_path(str(world.blueprint_path))
	var inserted: Dictionary = world.core.blueprint_library_insert(library_root, source)
	if not bool(inserted.get("ok", false)):
		_fail("library_seed=" + str(inserted.get("error_code", "?")))
		return

	# 2. Library: Y opens the modal, focus lands on a row, A loads it.
	await _tap_button(JOY_BUTTON_Y)
	await process_frame
	if not bool(world._library_picker_open):
		_fail("library_open")
		return
	if int(world._library_rows.size()) < 1:
		_fail("library_rows")
		return
	if not _expect_focus("library_open"):
		return
	_steps += 1
	var library_path := str(world._library_rows[0].get_meta("path", ""))
	await _tap_button(JOY_BUTTON_A)
	await process_frame
	if bool(world._library_picker_open):
		_fail("library_close")
		return
	if not str(world.blueprint_path).begins_with(library_root) \
		or str(world.blueprint_path) != library_path:
		_fail("library_load")
		return
	if not _expect_focus("library_closed"):
		return
	_library_ok = 1

	# 3. Place: the left stick moves the ghost target.
	_steps += 1
	var target_before := float(world.target_x)
	var motion := InputEventJoypadMotion.new()
	motion.axis = JOY_AXIS_LEFT_X
	motion.axis_value = 1.0
	root.push_input(motion)
	await process_frame
	var neutral := InputEventJoypadMotion.new()
	neutral.axis = JOY_AXIS_LEFT_X
	neutral.axis_value = 0.0
	root.push_input(neutral)
	await process_frame
	if float(world.target_x) <= target_before:
		_fail("place_move")
		return
	if not _expect_focus("place"):
		return
	_place_ok = 1

	# 4. Rotate: X mirrors the R shortcut.
	_steps += 1
	var rotation_before := int(world.rotation_deg)
	await _tap_button(JOY_BUTTON_X)
	await process_frame
	if int(world.rotation_deg) != posmod(rotation_before + 90, 360):
		_fail("rotate")
		return
	if not _expect_focus("rotate"):
		return
	_rotate_ok = 1

	# 5. Build: A commits through the same `_place_at_target` the mouse uses.
	_steps += 1
	var placements_before := int(world.core.world_placement_count())
	await _tap_button(JOY_BUTTON_A)
	await process_frame
	if int(world.core.world_placement_count()) != placements_before + 1:
		_fail("build")
		return
	if not _expect_focus("build"):
		return
	_build_ok = 1

	# 6. Save: Start opens pause, Down moves to Save Now, A writes the file,
	# B resumes. The pause menu owns its own pad handler.
	_steps += 1
	await _tap_button(JOY_BUTTON_START)
	await process_frame
	if world.pause_menu == null or not world.pause_menu.is_open():
		_fail("save_pause_open")
		return
	if not _expect_focus("save_pause"):
		return
	await _tap_button(JOY_BUTTON_DPAD_DOWN)
	await process_frame
	if str(world.pause_menu.focused_id()) != "save":
		_fail("save_focus=" + str(world.pause_menu.focused_id()))
		return
	await _tap_button(JOY_BUTTON_A)
	await process_frame
	var save_path := str(world.save_path)
	if save_path.is_empty() or not FileAccess.file_exists(save_path):
		_fail("save_file")
		return
	await _tap_button(JOY_BUTTON_B)
	await process_frame
	await process_frame
	if world.pause_menu.is_open():
		_fail("save_resume")
		return
	if not _expect_focus("save_resumed"):
		return
	_save_ok = 1

	# 7. Focus: every transition above already checked, and this step records
	# that the contract exists as its own marker component.
	_steps += 1
	if _focus_checks < 8:
		_fail("focus_checks=%d" % _focus_checks)
		return
	_focus_ok = 1


func _expect_focus(label: String) -> bool:
	_focus_checks += 1
	var owner := root.gui_get_focus_owner()
	if owner == null or not is_instance_valid(owner) or not owner.is_inside_tree() \
		or not owner.is_visible_in_tree() or owner.focus_mode == Control.FOCUS_NONE:
		_fail("focus:" + label)
		return false
	return true


func _focus_name() -> String:
	var owner := root.gui_get_focus_owner()
	return str(owner.name) if owner != null else ""


func _tap_button(button: int) -> void:
	var pressed := InputEventJoypadButton.new()
	pressed.button_index = button
	pressed.pressed = true
	root.push_input(pressed)
	await process_frame
	var released := InputEventJoypadButton.new()
	released.button_index = button
	released.pressed = false
	root.push_input(released)
	await process_frame


func _wait_for_world() -> Node:
	for _index in range(SCENE_FRAMES):
		await process_frame
		if current_scene != null and current_scene.name == "WorldPlacement":
			return current_scene
	return null
