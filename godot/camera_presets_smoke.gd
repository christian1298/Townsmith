extends SceneTree

## Headless contract for savable Mayor-camera views (docs/102 §2, docs/100 F-4k).
##
## Runs the real world scene with a private `user://camera_presets_smoke`
## directory, saves four distinct poses, reloads them from disk, recalls each
## one with easing, and proves the empty/Reduced-motion/pad paths:
##
##   CAMERA_PRESETS status=ok checks=<n> save=1 recall=1 empty=1 persist=1 pad=1 instant=1
##
## Usage (wrapped by scripts/smoke_camera_presets.sh):
##   godot --headless --fixed-fps 60 --path godot -s res://camera_presets_smoke.gd \
##     -- --camera-presets-smoke

const MenuSettings = preload("res://menu_settings.gd")
const CameraPresets = preload("res://camera_presets.gd")
const UiMotion = preload("res://ui_motion.gd")

const SLOT := 1
const TARGET_TOLERANCE_M := 1.0
const ANGLE_TOLERANCE_DEG := 0.25
const DISTANCE_TOLERANCE_M := 0.5
## One 250 ms recall at 60 fps, with slack for the first frame.
const EASE_FRAMES := 20

var _checks := 0
var _failures: PackedStringArray = []
var _completed := false
var _world


func _initialize() -> void:
	await _run()
	if not _completed and _failures.is_empty():
		_failures.append("run_incomplete")
	if _failures.is_empty():
		print(
			"CAMERA_PRESETS status=ok checks=%d save=1 recall=1 empty=1 persist=1 pad=1 instant=1"
			% _checks
		)
		quit(0)
	else:
		printerr("CAMERA_PRESETS_FAIL " + ", ".join(_failures))
		print("CAMERA_PRESETS status=error checks=%d problem=%s" % [
			_checks, _failures[0],
		])
		quit(1)


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _run() -> void:
	var root_dir := OS.get_user_data_dir().path_join("camera_presets_smoke")
	_remove_tree(root_dir)
	DirAccess.make_dir_recursive_absolute(root_dir)

	if not _check_actions():
		return

	_world = load("res://world_placement.tscn").instantiate()
	root.add_child(_world)
	current_scene = _world
	await process_frame
	await process_frame
	await process_frame
	if not _check(_world != null and _world.has_method("_recall_camera_preset"), "world_script"):
		return
	if not _check(is_instance_valid(_world.mayor_camera), "world_camera"):
		return
	# Force a deterministic toast/locale and the animated camera path.
	_world.i18n.set_locale("en")
	MenuSettings.apply_reduced_motion(false)
	_world.mayor_camera.set_reduced_motion(false)
	if not _check(UiMotion.camera_duration(0.25) > 0.0, "duration_nonzero"):
		return
	if not _check(is_equal_approx(UiMotion.camera_duration(CameraPresets.EASE_SECONDS), CameraPresets.EASE_SECONDS), "duration_250"):
		return

	var camera = _world.mayor_camera
	var poses := [
		{"target": Vector3(169.0, 41.0, 125.0), "yaw": 0.0, "pitch": 55.0, "distance": 90.0},
		{"target": Vector3(268.0, 44.0, 188.0), "yaw": 37.0, "pitch": 35.0, "distance": 45.0},
		{"target": Vector3(82.0, 38.0, 64.0), "yaw": -120.0, "pitch": 72.0, "distance": 300.0},
		{"target": Vector3(391.0, 49.0, 407.0), "yaw": 179.0, "pitch": 25.0, "distance": 20.0},
	]

	# --- save: all four slots, fresh and overwrite -------------------------
	var captured: Array = []
	var save_ok := true
	for index in CameraPresets.SLOT_COUNT:
		_apply_pose(camera, poses[index])
		await process_frame
		var view: Dictionary = camera.capture_view()
		captured.append(view)
		save_ok = _check(_world._store_camera_preset(index), "save_%d" % (index + 1)) and save_ok
		save_ok = _check(_world.campaign_toast.visible, "toast_%d" % (index + 1)) and save_ok
		save_ok = _check(
			_world.campaign_toast.text == "View %d saved" % (index + 1),
			"toast_text_%d" % (index + 1)
		) and save_ok
		save_ok = _check(
			_world.camera_presets[index] is Dictionary and not _world.camera_presets[index].is_empty(),
			"slot_state_%d" % (index + 1)
		) and save_ok
	# Overwriting an occupied slot needs no confirmation and rewrites the key.
	_apply_pose(camera, poses[0])
	camera.distance = 110.0
	camera.refresh()
	await process_frame
	var overwrite: Dictionary = camera.capture_view()
	save_ok = _check(_world._store_camera_preset(0), "overwrite") and save_ok
	save_ok = _check(
		_views_close(_world.camera_presets[0], overwrite),
		"overwrite_value"
	) and save_ok
	captured[0] = overwrite
	if not save_ok:
		return

	# --- keyboard: named actions reach the real world handler --------------
	# Ctrl+2 stores pose 2 through `_unhandled_input`; Shift+2 recalls it.
	_apply_pose(camera, poses[1])
	await process_frame
	_world._unhandled_input(_key_event(KEY_2, true, false))
	await process_frame
	save_ok = _check(_views_close(_world.camera_presets[1], camera.capture_view()), "key_store") and save_ok
	save_ok = _check(_world.campaign_toast.text == "View 2 saved", "key_store_toast") and save_ok
	captured[1] = _world.camera_presets[1]
	_apply_pose(camera, poses[2])
	await process_frame
	_world._unhandled_input(_key_event(KEY_2, false, true))
	save_ok = _check(camera.is_view_easing(), "key_recall_easing") and save_ok
	await _wait_frames(EASE_FRAMES)
	save_ok = _check(_views_close(camera.capture_view(), captured[1]), "key_recall") and save_ok
	if not save_ok:
		return

	# --- persist: read the same slot back from `world_settings.cfg` --------
	var persisted: Array = CameraPresets.load_all(_world.world_root, SLOT)
	var persist_ok := true
	for index in CameraPresets.SLOT_COUNT:
		persist_ok = _check(
			_views_close(persisted[index], captured[index]),
			"persist_%d" % (index + 1)
		) and persist_ok
	# Decode again through a fresh camera to prove the file is the only source.
	var probe = load("res://mayor_camera.gd").new()
	root.add_child(probe)
	await process_frame
	for index in CameraPresets.SLOT_COUNT:
		persist_ok = _check(probe.apply_view(persisted[index]), "probe_apply_%d" % (index + 1)) and persist_ok
		persist_ok = _check(
			_views_close(probe.capture_view(), captured[index]),
			"probe_view_%d" % (index + 1)
		) and persist_ok
	probe.queue_free()
	if not persist_ok:
		return

	# --- recall: eased round-trip, never a same-frame teleport -------------
	var recall_ok := true
	for index in CameraPresets.SLOT_COUNT:
		# Start somewhere clearly different from the stored pose.
		_apply_pose(camera, {
			"target": Vector3(600.0 + index * 25.0, 60.0, 600.0),
			"yaw": 90.0 + index * 10.0,
			"pitch": 30.0,
			"distance": 350.0,
		})
		await process_frame
		var before: Dictionary = camera.capture_view()
		recall_ok = _check(_world._recall_camera_preset(index), "recall_%d" % (index + 1)) and recall_ok
		recall_ok = _check(camera.is_view_easing(), "easing_%d" % (index + 1)) and recall_ok
		recall_ok = _check(
			not _views_close(camera.capture_view(), captured[index]),
			"no_teleport_%d" % (index + 1)
		) and recall_ok
		await process_frame
		recall_ok = _check(
			not _views_close(camera.capture_view(), before),
			"moved_from_%d" % (index + 1)
		) and recall_ok
		await _wait_frames(EASE_FRAMES)
		recall_ok = _check(
			_views_close(camera.capture_view(), captured[index]),
			"recall_value_%d" % (index + 1)
		) and recall_ok
		recall_ok = _check(not camera.is_view_easing(), "recall_done_%d" % (index + 1)) and recall_ok
	if not recall_ok:
		return

	# --- empty: a cleared slot returns false and changes nothing ------------
	CameraPresets.clear(_world.world_root, SLOT, 3)
	_world._reload_camera_presets()
	_apply_pose(camera, poses[2])
	await process_frame
	var empty_before: Dictionary = camera.capture_view()
	var empty_ok := true
	empty_ok = _check(not _world._recall_camera_preset(3), "empty_false") and empty_ok
	await _wait_frames(4)
	empty_ok = _check(
		_views_close(camera.capture_view(), empty_before),
		"empty_unchanged"
	) and empty_ok
	empty_ok = _check(not camera.is_view_easing(), "empty_no_tween") and empty_ok
	if not empty_ok:
		return

	# --- instant: Reduced motion applies the pose in the calling frame -----
	MenuSettings.apply_reduced_motion(true)
	_world.mayor_camera.set_reduced_motion(true)
	var instant_ok := true
	instant_ok = _check(UiMotion.camera_duration(CameraPresets.EASE_SECONDS) == 0.0, "instant_duration") and instant_ok
	_apply_pose(camera, poses[1])
	await process_frame
	instant_ok = _check(_world._recall_camera_preset(0), "instant_recall") and instant_ok
	instant_ok = _check(not camera.is_view_easing(), "instant_no_tween") and instant_ok
	instant_ok = _check(
		_views_close(camera.capture_view(), captured[0]),
		"instant_value"
	) and instant_ok
	# Hand-edited or future values cannot escape the camera's own bounds.
	camera.apply_view({
		"target": camera.target, "yaw": camera.yaw_deg, "pitch": 200.0, "distance": 9999.0,
	})
	instant_ok = _check(
		camera.pitch_deg <= camera.max_pitch_deg + 0.001
			and camera.distance <= camera.max_distance_m + 0.001,
		"bounds_max"
	) and instant_ok
	camera.apply_view({
		"target": camera.target, "yaw": camera.yaw_deg, "pitch": -100.0, "distance": 0.001,
	})
	instant_ok = _check(
		camera.pitch_deg >= camera.min_pitch_deg - 0.001
			and camera.distance >= camera.min_distance_m - 0.001,
		"bounds_min"
	) and instant_ok
	MenuSettings.apply_reduced_motion(false)
	_world.mayor_camera.set_reduced_motion(false)
	if not instant_ok:
		return

	# --- pad: shoulder + D-pad recall with focus outside the camera --------
	_world._build_pad.grab_focus()
	var pad_ok := _check(
		_world.get_viewport().gui_get_focus_owner() == _world._build_pad,
		"pad_focus_elsewhere"
	)
	_apply_pose(camera, poses[0])
	await process_frame
	var pad_before: Dictionary = camera.capture_view()
	# A plain D-pad press is not a preset chord (and still belongs to the
	# existing ghost movement; the pure dispatcher proves it is not claimed).
	pad_ok = _check(
		not _world._dispatch_camera_preset_pad(JOY_BUTTON_DPAD_DOWN, false, false),
		"pad_plain_no_recall"
	) and pad_ok
	pad_ok = _check(
		_views_close(camera.capture_view(), pad_before),
		"pad_plain_unchanged"
	) and pad_ok
	# RB + D-pad Down recalls view 2 through the live `_input` path, no keys.
	_shoulder_event(CameraPresets.RECALL_MODIFIER, true)
	await process_frame
	_dpad_event(JOY_BUTTON_DPAD_DOWN, true)
	await process_frame
	pad_ok = _check(camera.is_view_easing(), "pad_easing") and pad_ok
	_dpad_event(JOY_BUTTON_DPAD_DOWN, false)
	_shoulder_event(CameraPresets.RECALL_MODIFIER, false)
	await _wait_frames(EASE_FRAMES)
	pad_ok = _check(
		_views_close(camera.capture_view(), captured[1]),
		"pad_value"
	) and pad_ok
	pad_ok = _check(
		CameraPresets.pad_index(JOY_BUTTON_DPAD_RIGHT) == 3,
		"pad_map"
	) and pad_ok
	if not pad_ok:
		return
	_completed = true


func _check_actions() -> bool:
	CameraPresets.ensure_actions()
	var ok := true
	for index in CameraPresets.SLOT_COUNT:
		var store := str(CameraPresets.STORE_ACTIONS[index])
		var recall := str(CameraPresets.RECALL_ACTIONS[index])
		ok = _check(InputMap.has_action(store), "action_store_%d" % (index + 1)) and ok
		ok = _check(InputMap.has_action(recall), "action_recall_%d" % (index + 1)) and ok
		ok = _check(
			_has_key(store, KEY_1 + index, true, false),
			"key_store_%d" % (index + 1)
		) and ok
		ok = _check(
			_has_key(recall, KEY_1 + index, false, true),
			"key_recall_%d" % (index + 1)
		) and ok
	# Idempotent: a second call never duplicates an event.
	var before := 0
	for action in CameraPresets.STORE_ACTIONS + CameraPresets.RECALL_ACTIONS:
		before += InputMap.action_get_events(str(action)).size()
	CameraPresets.ensure_actions()
	var after := 0
	for action in CameraPresets.STORE_ACTIONS + CameraPresets.RECALL_ACTIONS:
		after += InputMap.action_get_events(str(action)).size()
	ok = _check(before == after, "actions_idempotent") and ok
	return ok


func _has_key(action: String, keycode: int, ctrl: bool, shift: bool) -> bool:
	for event in InputMap.action_get_events(action):
		if event is InputEventKey:
			var key := event as InputEventKey
			if key.physical_keycode == keycode \
				and key.ctrl_pressed == ctrl and key.shift_pressed == shift:
				return true
	return false


func _key_event(keycode: int, ctrl: bool, shift: bool) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	event.pressed = true
	return event


func _dpad_event(button: int, pressed: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.device = 0
	event.button_index = button
	event.pressed = pressed
	Input.parse_input_event(event)


func _shoulder_event(button: int, pressed: bool) -> void:
	_dpad_event(button, pressed)


func _apply_pose(camera, pose: Dictionary) -> void:
	camera.focus(pose.get("target", Vector3.ZERO), float(pose.get("distance", 90.0)))
	camera.yaw_deg = float(pose.get("yaw", 0.0))
	camera.pitch_deg = float(pose.get("pitch", 55.0))
	camera.refresh()


func _views_close(a: Dictionary, b: Dictionary) -> bool:
	if a.is_empty() or b.is_empty():
		return false
	var target_a: Vector3 = a.get("target", Vector3.ZERO)
	var target_b: Vector3 = b.get("target", Vector3.ZERO)
	if target_a.distance_to(target_b) > TARGET_TOLERANCE_M:
		return false
	if absf(float(a.get("yaw", 0.0)) - float(b.get("yaw", 0.0))) > ANGLE_TOLERANCE_DEG:
		return false
	if absf(float(a.get("pitch", 0.0)) - float(b.get("pitch", 0.0))) > ANGLE_TOLERANCE_DEG:
		return false
	if absf(float(a.get("distance", 0.0)) - float(b.get("distance", 0.0))) > DISTANCE_TOLERANCE_M:
		return false
	return true


func _wait_frames(count: int) -> void:
	for _index in count:
		await process_frame


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name != "." and name != "..":
			var child := path.path_join(name)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)
