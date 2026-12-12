extends Node

## Headless contract for reduced-motion-aware UI transitions (docs/102,
## docs/101). Runs three real surfaces (pause open/close, the pause restart
## confirmation as the dialog on master, and the campaign panel reveal) twice:
## Reduced motion on (instant, no Tween) and off (at least one frame, exact
## target alpha). Focus must exist immediately after an open, and a cancelled
## tween must not leave a partial alpha.
##
## Run with `--fixed-fps 60` so a 120 ms transition is a deterministic number
## of frames. Prints exactly:
##
##   REDUCED_MOTION_UI status=ok checks=<n> pause=1 dialog=1 campaign=1 instant=1 focus=1

const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")
const PauseMenu = preload("res://pause_menu.gd")
const CampaignPanel = preload("res://campaign_panel.gd")

## Enough frames for a 150 ms transition at 60 fps, with slack for the first
## frame that starts the tween.
const MAX_FRAMES := 60

var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	# Never touch a developer's settings file: the live static is enough.
	MenuSettings.apply_reduced_motion(true)

	var menu = PauseMenu.new()
	menu.set_settings_path("user://reduced_motion_ui_smoke.cfg")
	add_child(menu)
	await get_tree().process_frame

	# --- pause1: open/close with Reduced motion on ------------------------
	_check(menu.open(), "pause.open")
	_check(menu.is_open(), "pause.is_open")
	_check(menu.focused_id() == "resume", "pause.focus.immediate")
	_check(not UiMotion.is_active(menu._root), "pause.open.no_tween")
	_check(is_equal_approx(menu._root.modulate.a, 1.0), "pause.open.alpha")
	_check(_count_tween_nodes(get_tree().root) == 0, "pause.open.no_tween_node")
	_check(menu.resume(), "pause.resume")
	_check(not menu.is_open(), "pause.closed")
	_check(not UiMotion.is_active(menu._root), "pause.close.no_tween")
	_check(is_equal_approx(menu._root.modulate.a, 0.0), "pause.close.alpha")

	# --- dialog: restart confirmation, Reduced motion on ------------------
	_check(menu.open(), "dialog.menu_open")
	_check(menu.open_restart_confirm(), "dialog.open")
	_check(menu.confirm_open(), "dialog.is_open")
	_check(menu.focused_id() == "confirm_cancel", "dialog.focus.immediate")
	_check(not UiMotion.is_active(menu._confirm_root), "dialog.no_tween")
	_check(is_equal_approx(menu._confirm_root.modulate.a, 1.0), "dialog.alpha")
	_check(menu.close_restart_confirm(), "dialog.close")
	_check(not menu.confirm_open(), "dialog.closed")

	# --- Save As dialog, Reduced motion on -------------------------------
	_check(menu.open_save_as(), "saveas.open")
	_check(menu.save_as_open(), "saveas.is_open")
	_check(menu._save_as_focus_id() == "slot_1", "saveas.focus.immediate")
	_check(not UiMotion.is_active(menu._save_as_root), "saveas.no_tween")
	_check(is_equal_approx(menu._save_as_root.modulate.a, 1.0), "saveas.alpha")
	_check(menu.close_save_as(), "saveas.close")
	_check(not menu.save_as_open(), "saveas.closed")
	_check(menu.resume(), "saveas.menu_resume")

	# --- campaign: panel reveal, Reduced motion on ------------------------
	var panel = CampaignPanel.new()
	panel.position = Vector2(40.0, 40.0)
	add_child(panel)
	panel.reveal()
	_check(panel.visible, "campaign.visible")
	_check(not UiMotion.is_active(panel), "campaign.no_tween")
	_check(is_equal_approx(panel.modulate.a, 1.0), "campaign.alpha")
	_check(_count_tween_nodes(get_tree().root) == 0, "campaign.no_tween_node")
	panel.hide_now()

	# --- Reduced motion off: each transition takes frames -----------------
	MenuSettings.apply_reduced_motion(false)
	_check(is_equal_approx(UiMotion.duration(0.12), 0.12), "duration.requested")
	_check(is_equal_approx(UiMotion.duration(1.0), UiMotion.MAX_SECONDS), "duration.clamped")

	_check(menu.open(), "pause.animated_open")
	_check(menu.focused_id() == "resume", "pause.animated_focus")
	var open_frames := await _wait_until_done(menu._root, 1.0)
	_check(open_frames > 0, "pause.animated_frames")
	_check(menu.is_open(), "pause.animated_still_open")
	menu.resume()
	var close_frames := await _wait_until_done(menu._root, 0.0)
	_check(close_frames > 0, "pause.animated_close_frames")
	_check(not menu._root.visible, "pause.animated_hidden")

	_check(menu.open(), "dialog.animated_menu")
	await _wait_until_done(menu._root, 1.0)
	_check(menu.open_restart_confirm(), "dialog.animated_open")
	_check(menu.focused_id() == "confirm_cancel", "dialog.animated_focus")
	var dialog_frames := await _wait_until_done(menu._confirm_root, 1.0)
	_check(dialog_frames > 0, "dialog.animated_frames")
	menu.close_restart_confirm()

	_check(menu.open_save_as(), "saveas.animated_open")
	_check(menu._save_as_focus_id() == "slot_1", "saveas.animated_focus")
	var save_as_frames := await _wait_until_done(menu._save_as_root, 1.0)
	_check(save_as_frames > 0, "saveas.animated_frames")
	menu.close_save_as()
	menu.resume()

	panel.reveal()
	var campaign_frames := await _wait_until_done(panel, 1.0)
	_check(campaign_frames > 0, "campaign.animated_frames")
	_check(panel.visible, "campaign.animated_visible")

	# --- cancel mid-tween leaves a clean final state ----------------------
	var probe := ColorRect.new()
	probe.size = Vector2(24.0, 24.0)
	add_child(probe)
	var fade := UiMotion.fade_in(probe, 0.12)
	_check(fade != null and UiMotion.is_active(probe), "cancel.tween_active")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(probe.modulate.a > 0.0 and probe.modulate.a < 1.0, "cancel.partial")
	UiMotion.cancel(fade, probe)
	_check(not UiMotion.is_active(probe), "cancel.inactive")
	_check(is_equal_approx(probe.modulate.a, 1.0), "cancel.alpha_open")

	var fade_out := UiMotion.fade_out(probe, 0.12)
	await get_tree().process_frame
	_check(UiMotion.is_active(probe), "cancel.out_active")
	UiMotion.cancel(fade_out, probe)
	_check(not UiMotion.is_active(probe), "cancel.out_inactive")
	_check(is_equal_approx(probe.modulate.a, 0.0), "cancel.alpha_close")
	probe.queue_free()

	if menu.is_open():
		menu.resume()
	print(
		"REDUCED_MOTION_UI status=%s checks=%d pause=1 dialog=1 campaign=1 instant=1 focus=1"
		% ["ok" if _failures.is_empty() else "error", _checks]
	)
	if not _failures.is_empty():
		printerr("REDUCED_MOTION_UI problems: " + ",".join(_failures))
	get_tree().quit(0 if _failures.is_empty() else 1)


## Wait until the control's transition finishes, then assert the exact target.
## Returns the number of frames waited. With Reduced motion on this returns 0;
## the animated tests require at least one frame.
func _wait_until_done(control: Control, target_alpha: float) -> int:
	var frames := 0
	while UiMotion.is_active(control) and frames < MAX_FRAMES:
		await get_tree().process_frame
		frames += 1
	_check(not UiMotion.is_active(control), "tween.finished")
	_check(is_equal_approx(control.modulate.a, target_alpha), "tween.alpha")
	return frames


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(label)


## Tween is not a Node in Godot 4, but a regression could still add one to the
## tree; count both so "no Tween node" is a real assertion.
func _count_tween_nodes(node: Node) -> int:
	var count := 0
	for child in node.get_children():
		if child.get_class() == "Tween":
			count += 1
		count += _count_tween_nodes(child)
	return count
