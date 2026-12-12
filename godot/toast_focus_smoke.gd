extends Node

## Headless contract for camera focus from a notification (docs/100, docs/101,
## docs/102). It boots the real world scene so the assertions drive the actual
## toast sink (`world._show_campaign_toast`), the actual pause overlay, and the
## actual Mayor-camera easing path.
##
## Covered:
##   target   - an anchored row stores its cell/position/radius, advertises the
##              action, and activating it closes the panel, unpauses, and eases
##              the camera onto the recorded cell
##   noTarget - a row without a world anchor stays read-only: no action text,
##              no modal change, no camera movement
##   pad      - D-pad reaches the row and the A button activates it
##   restore  - after the fly-to the overlay is closed, the tree is unpaused,
##              and gameplay focus is back on the world
##   persist  - a serialized/restored history still focuses the same cell; the
##              payload is bounded (text cap, fixed six-field anchor)
##   instant  - Reduced motion snaps to the final pose with no Tween
##
## Run with `--headless`; prints exactly:
##
##   TOAST_FOCUS status=ok checks=<n> target=1 noTarget=1 camera=1 pad=1 restore=1 persist=1 instant=1

const WorldScene = preload("res://world_placement.tscn")
const ToastCenter = preload("res://toast_center.gd")
const MenuSettings = preload("res://menu_settings.gd")

const FOCUS_POSITION := Vector3(171.4, 12.5, 127.6)
const FOCUS_CELL := Vector2i(171, 127)
const FOCUS_RADIUS := 6.0
const AWAY_POSITION := Vector3(620.0, 0.0, 620.0)
const MAX_EASE_FRAMES := 900

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _menu
var _center


func _ready() -> void:
	# The pause overlay pauses the tree; the contract keeps running.
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	MenuSettings.apply_reduced_motion(false)
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_menu = _world.pause_menu
	_center = _world.toast_center
	# Deterministic English copy even on a German desktop.
	_world.i18n.set_locale("en")
	_check(_menu != null and _center != null, "setup.world")
	_center.clear()
	_world.mayor_camera.focus(AWAY_POSITION, 80.0)
	_world._last_toast_focus = {}

	# --- model: an anchored row and a read-only row ------------------------
	_world._game_seconds = 100.0
	_world._show_campaign_toast("Cottage ready", 3.0, "info", "construction", {
		"x": FOCUS_POSITION.x,
		"y": FOCUS_POSITION.y,
		"z": FOCUS_POSITION.z,
		"radius": FOCUS_RADIUS,
	})
	_world._game_seconds = 101.0
	_world._show_campaign_toast("Treasury low", 3.0, "warning", "economy")
	_check(_center.size() == 2, "model.size")
	var entries: Array = _center.entries()
	_check(_center.has_focus(entries[1]), "model.anchored")
	_check(not _center.has_focus(entries[0]), "model.read_only")
	_check(ToastCenter.focus_cell(entries[1]) == FOCUS_CELL, "model.cell")
	_check(ToastCenter.focus_position(entries[1]).is_equal_approx(FOCUS_POSITION), "model.position")
	var focus: Dictionary = _center.focus_target(entries[1])
	_check(focus.size() == ToastCenter.FOCUS_KEYS.size(), "model.payload_keys")
	_check(is_equal_approx(float(focus.get("radius", 0.0)), FOCUS_RADIUS), "model.radius")
	# A cell-only anchor is legal; malformed input is dropped, never guessed.
	_check(ToastCenter.focus_cell({"focus": {"cell_x": 10, "cell_z": -3}}) == Vector2i(10, -3), "model.cell_only")
	_check(ToastCenter.sanitize_focus("bogus").is_empty(), "model.reject_type")
	_check(ToastCenter.sanitize_focus({"x": INF, "z": 0.0}).is_empty(), "model.reject_infinite")
	_check(ToastCenter.sanitize_focus({}).is_empty(), "model.reject_empty")
	_check(_center.size() == 2, "model.no_extra_rows")

	# --- panel: action text only on the anchored row ----------------------
	_check(_menu.open(), "panel.open")
	_check(_menu.open_notifications(), "panel.list")
	_check(_menu.notifications_open() and get_tree().paused, "panel.modal")
	_check(not _menu.notification_row_actionable(0), "panel.no_action")
	_check(_menu.notification_row_actionable(1), "panel.action")
	_check(_menu.notification_row_text(0) == "Warning · Treasury low · just now", "panel.read_only_text")
	_check(_menu.notification_row_text(1).ends_with("· Look"), "panel.action_text")

	# --- noTarget: activating a read-only row is a strict no-op -----------
	var before: Vector3 = _world.mayor_camera.target
	_check(_menu.handle_joy_button(JOY_BUTTON_A), "no_target.consumed")
	_check(_menu.notifications_open(), "no_target.still_open")
	_check(_menu.is_open() and get_tree().paused, "no_target.still_paused")
	_check(_world.mayor_camera.target.is_equal_approx(before), "no_target.camera")
	_check(_world.last_toast_focus().is_empty(), "no_target.no_focus")
	_check(not _menu.activate_notification(0), "no_target.click")

	# --- pad: D-pad to the anchored row, A activates ----------------------
	_check(_menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN), "pad.move")
	_check(_menu.notification_focus_id() == "notification_1", "pad.focus")
	_check(_menu.handle_joy_button(JOY_BUTTON_A), "pad.activate")
	_check(not _menu.notifications_open() and not _menu.is_open(), "pad.closed")
	_check(not get_tree().paused, "pad.resumed")
	var recorded: Dictionary = _world.last_toast_focus()
	_check(int(recorded.get("cell_x", -1)) == FOCUS_CELL.x, "target.cell_x")
	_check(int(recorded.get("cell_z", -1)) == FOCUS_CELL.y, "target.cell_z")
	_check(not bool(recorded.get("instant", true)), "target.eased")
	# The ease keeps the target moving for its short span; wait it out.
	await _settle_camera()
	_check(not _world.mayor_camera.is_view_easing(), "camera.finished")
	_check(_world.mayor_camera.target.distance_to(FOCUS_POSITION) <= 0.01, "camera.target")
	_check(
		Vector2i(floori(_world.mayor_camera.target.x), floori(_world.mayor_camera.target.z))
			== FOCUS_CELL,
		"camera.cell"
	)

	# --- restore: overlay closed, gameplay focus back on the world --------
	_check(not _menu.is_open() and not get_tree().paused, "restore.state")
	var snapshot: Dictionary = _world.gamepad_snapshot()
	_check(bool(snapshot.get("focus_ok", false)), "restore.focus_ok")
	_check(str(snapshot.get("focus", "")) == "BuildPad", "restore.gameplay_focus")

	# --- persist: a serialized/restored history focuses the same cell -----
	var payload: Dictionary = _center.to_payload()
	_check(int(payload.get("capacity", 0)) == ToastCenter.MAX_ENTRIES, "persist.capacity")
	var json := JSON.stringify(payload)
	var parsed = JSON.parse_string(json)
	_check(parsed is Dictionary, "persist.json")
	var restored = ToastCenter.new()
	_check(restored.restore(parsed), "persist.restore")
	_check(restored.size() == 2, "persist.size")
	var restored_entry: Dictionary = restored.entries()[1]
	_check(ToastCenter.focus_cell(restored_entry) == FOCUS_CELL, "persist.cell")
	_check(
		ToastCenter.focus_position(restored_entry).is_equal_approx(FOCUS_POSITION),
		"persist.position"
	)
	# A long message and a malformed anchor stay bounded and non-actionable.
	var model = ToastCenter.new()
	model.record("x".repeat(ToastCenter.MAX_TEXT_LENGTH + 80), "info", 0.0, {"x": 1.0, "z": 2.0})
	model.record("bad", "info", 1.0, {"x": "nope"})
	var model_entries: Array = model.entries()
	_check(str(model_entries[1].get("text", "")).length() == ToastCenter.MAX_TEXT_LENGTH, "persist.text_cap")
	_check(not model.has_focus(model_entries[0]), "persist.bad_anchor")
	_check(model.size() == 2, "persist.bounded_rows")

	# Restore in place, move the camera away, and fly through the real panel.
	_center.restore(parsed)
	_world._last_toast_focus = {}
	_world.mayor_camera.focus(AWAY_POSITION, 80.0)
	_check(_menu.open(), "persist.open")
	_check(_menu.open_notifications(), "persist.list")
	_check(_menu.notification_row_actionable(1), "persist.actionable")
	# Emitting the row's own `pressed` signal is the mouse-click path.
	_menu._notifications_rows[1].pressed.emit()
	_check(not _menu.notifications_open(), "persist.click_closed")
	await _settle_camera()
	var reloaded_focus: Dictionary = _world.last_toast_focus()
	_check(int(reloaded_focus.get("cell_x", -1)) == FOCUS_CELL.x, "persist.reloaded_x")
	_check(int(reloaded_focus.get("cell_z", -1)) == FOCUS_CELL.y, "persist.reloaded_z")
	_check(_world.mayor_camera.target.distance_to(FOCUS_POSITION) <= 0.01, "persist.reloaded_camera")

	# --- instant: Reduced motion snaps with no Tween ----------------------
	MenuSettings.apply_reduced_motion(true)
	_world.mayor_camera.focus(AWAY_POSITION, 80.0)
	_world._last_toast_focus = {}
	_check(_menu.open(), "instant.open")
	_check(_menu.open_notifications(), "instant.list")
	_menu._set_notifications_focus(1)
	_check(_menu.handle_key(KEY_ENTER), "instant.enter")
	_check(not _world.mayor_camera.is_view_easing(), "instant.no_tween")
	_check(_world.mayor_camera.target.distance_to(FOCUS_POSITION) <= 0.001, "instant.target")
	_check(bool(_world.last_toast_focus().get("instant", false)), "instant.flag")
	_check(not get_tree().paused, "instant.resumed")
	MenuSettings.apply_reduced_motion(false)

	# --- report ------------------------------------------------------------
	if _failures.is_empty():
		print(
			"TOAST_FOCUS status=ok checks=%d target=1 noTarget=1 camera=1 pad=1 restore=1 persist=1 instant=1" % _checks
		)
		get_tree().quit(0)
		return
	push_error("Toast focus smoke failed: " + ", ".join(_failures))
	print("TOAST_FOCUS status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)


## Wait out the camera ease without a wall-clock sleep. The tween's own state
## is the stop condition, so the contract is deterministic on a loaded runner.
func _settle_camera() -> void:
	for _step in MAX_EASE_FRAMES:
		if not _world.mayor_camera.is_view_easing():
			return
		await get_tree().process_frame


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(label)
