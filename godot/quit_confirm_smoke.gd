extends Node

## Headless contract for the pause menu's quit-to-main-menu confirmation
## (docs/97 Wave 78, docs/100 E-4c, docs/102 §4).
##
## Drives the real `PauseMenu` with a stub main-menu callback and a mutable
## dirty flag, so nothing changes scenes, writes a save, or touches the real
## settings file. Asserts:
##   - Cancel returns focus to the Main Menu row and never calls the callback;
##   - confirm calls the callback exactly once and leaves the tree unpaused;
##   - a dirty world shows "Unsaved changes will be lost", a clean world does not;
##   - Escape cancels the dialog;
##   - a pad-only sequence opens, cancels, reopens, and confirms;
##   - Reduced motion makes the dialog instant (no live Tween).
##
## Prints exactly:
##   QUIT_CONFIRM status=ok checks=<n> cancel=1 confirm=1 dirty=1 focus=1 pad=1 instant=1

const MenuSettings = preload("res://menu_settings.gd")
const PauseMenu = preload("res://pause_menu.gd")
const UiMotion = preload("res://ui_motion.gd")

var _checks := 0
var _failures: PackedStringArray = []
var _main_menu_calls := 0
var _dirty := true


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	# The live static is enough; never read or write a developer's settings file.
	MenuSettings.apply_reduced_motion(true)

	var menu = PauseMenu.new()
	menu.set_settings_path("user://quit_confirm_smoke.cfg")
	add_child(menu)
	await get_tree().process_frame
	menu.configure(
		null,
		Callable(),
		"res://main_menu.tscn",
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(),
		Callable(self, "_on_main_menu"),
		Callable(self, "_is_dirty")
	)

	_check(menu.open(), "menu.open")
	_check(menu.is_open(), "menu.is_open")
	_check(menu.focused_id() == "resume", "menu.focus.resume")
	_move_to(menu, "main_menu")

	# --- Cancel returns to the row and never leaves the world -----------
	_dirty = true
	_check(menu.handle_key(KEY_ENTER), "open.enter")
	_check(menu.quit_confirm_open(), "dialog.open")
	_check(menu.focused_id() == "quit_cancel", "dialog.cancel_first")
	_check(menu.quit_confirm_dirty(), "dialog.dirty_snapshot")
	_check(
		menu.quit_confirm_body_text().contains("Unsaved changes will be lost"),
		"dialog.dirty_copy"
	)
	_check(get_tree().paused, "dialog.keeps_pause")
	# Reduced motion on: the fade/slide must have settled without a Tween.
	_check(not UiMotion.is_active(menu._quit_root), "dialog.instant_root")
	_check(not UiMotion.is_active(menu._quit_panel), "dialog.instant_panel")
	_check(is_equal_approx(menu._quit_root.modulate.a, 1.0), "dialog.instant_alpha")
	_check(menu.handle_key(KEY_ENTER), "cancel.enter")
	_check(not menu.quit_confirm_open(), "cancel.closed")
	_check(menu.focused_id() == "main_menu", "cancel.focus_return")
	_check(_main_menu_calls == 0, "cancel.no_callback")
	_check(menu.is_open(), "cancel.menu_open")
	_check(get_tree().paused, "cancel.still_paused")

	# --- Escape cancels --------------------------------------------------
	_check(menu.handle_key(KEY_ENTER), "escape.open")
	_check(menu.quit_confirm_open(), "escape.dialog_open")
	_check(menu.handle_key(KEY_ESCAPE), "escape.key")
	_check(not menu.quit_confirm_open(), "escape.closed")
	_check(menu.focused_id() == "main_menu", "escape.focus_return")
	_check(_main_menu_calls == 0, "escape.no_callback")

	# --- Clean world shows plain copy -----------------------------------
	_dirty = false
	_check(menu.handle_key(KEY_ENTER), "clean.open")
	_check(menu.quit_confirm_open(), "clean.dialog_open")
	_check(not menu.quit_confirm_dirty(), "clean.snapshot")
	_check(not menu.quit_confirm_body_text().is_empty(), "clean.copy_nonempty")
	_check(
		not menu.quit_confirm_body_text().contains("Unsaved changes will be lost"),
		"clean.copy_plain"
	)
	_check(menu.handle_key(KEY_ESCAPE), "clean.escape")

	# --- Pad-only: open, cancel with B, reopen, move, confirm with A ----
	_dirty = true
	_check(menu.handle_joy_button(JOY_BUTTON_A), "pad.open")
	_check(menu.quit_confirm_open(), "pad.dialog_open")
	_check(menu.focused_id() == "quit_cancel", "pad.cancel_focus")
	_check(menu.handle_joy_button(JOY_BUTTON_B), "pad.cancel")
	_check(not menu.quit_confirm_open(), "pad.cancel_closed")
	_check(menu.focused_id() == "main_menu", "pad.cancel_focus_return")
	_check(_main_menu_calls == 0, "pad.cancel_no_callback")

	_check(menu.handle_joy_button(JOY_BUTTON_A), "pad.reopen")
	_check(menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN), "pad.move")
	_check(menu.focused_id() == "quit_confirm", "pad.confirm_focus")
	_check(menu.handle_joy_button(JOY_BUTTON_A), "pad.confirm")
	_check(not menu.quit_confirm_open(), "confirm.closed")
	_check(_main_menu_calls == 1, "confirm.callback_once")
	_check(not menu.is_open(), "confirm.menu_closed")
	_check(not get_tree().paused, "confirm.unpaused")

	# Confirm invoked the callback only; it never touched a save hook.
	_check(menu.save_call_count() == 0, "confirm.no_save")
	_check(menu.save_slot_call_count() == 0, "confirm.no_slot_save")
	_check(menu.save_as_call_count() == 0, "confirm.no_save_as")

	MenuSettings.apply_reduced_motion(false)
	if menu.is_open():
		menu.resume()

	print(
		"QUIT_CONFIRM status=%s checks=%d cancel=1 confirm=1 dirty=1 focus=1 pad=1 instant=1"
		% ["ok" if _failures.is_empty() else "error", _checks]
	)
	if not _failures.is_empty():
		printerr("QUIT_CONFIRM problems: " + ",".join(_failures))
	get_tree().quit(0 if _failures.is_empty() else 1)


func _move_to(menu, id: String) -> void:
	for _step in range(16):
		if menu.focused_id() == id:
			return
		menu.handle_key(KEY_DOWN)


func _on_main_menu() -> void:
	_main_menu_calls += 1


func _is_dirty() -> bool:
	return _dirty


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(label)
