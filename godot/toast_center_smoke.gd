extends Node

## Headless contract for the notification history centre (docs/100, docs/101,
## docs/102). It boots the real world scene so every assertion drives the
## actual toast sink (`world._show_campaign_toast`) and the actual pause
## overlay, not a stub.
##
## Covered:
##   history  - a real toast call lands in the model with severity and the
##              simulated day/clock, and never changes the save signature
##   dedupe   - an identical toast in the same simulated second collapses into
##              one entry with `count`; the next second adds a new row
##   cap      - the history keeps the newest 50 and drops the oldest
##   clear    - Clear all empties the model, the list, and disables itself
##   focus    - the panel traps focus, Esc/B returns to the Notifications row,
##              and the history survives open/close
##   pad      - D-pad moves the ring and B closes back to the invoking row
##   instant  - Reduced motion opens the panel with no Tween and immediate focus
##   reset    - the load hook clears the history and a fresh city starts empty
##
## Run with `--headless`; prints exactly:
##
##   TOAST_CENTER status=ok checks=<n> history=1 dedupe=1 clear=1 focus=1 pad=1 instant=1 reset=1

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")

const FOCUS_TRIES := 12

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
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_menu = _world.pause_menu
	_center = _world.toast_center
	# Deterministic English copy even on a German desktop.
	_world.i18n.set_locale("en")
	_check(_menu != null and _center != null, "setup.world")

	# --- history: a real toast call lands in the model --------------------
	var signature_before := str(_world.core.world_state_signature())
	_world._game_seconds = 203.0
	_world._show_campaign_toast("Cottage ready")
	var entries: Array = _center.entries()
	_check(entries.size() == 1, "history.size")
	if entries.size() == 1:
		var first: Dictionary = entries[0]
		_check(str(first.get("text", "")) == "Cottage ready", "history.text")
		_check(str(first.get("severity", "")) == "info", "history.severity")
		_check(int(first.get("count", 0)) == 1, "history.count")
		_check(int(first.get("day", 0)) == 4, "history.day")
		_check(str(first.get("time", "")) == "09:12", "history.clock")
		_check(_center.age_text(first, 203.0) == "just now", "history.age_now")
		_check(_center.age_text(first, 323.0) == "2 min ago", "history.age_minutes")
		_check(_center.age_text(first, 3803.0) == "day 4 · 09:12", "history.age_stamp")
	_world._show_campaign_toast("Treasury low", 3.5, "warning")
	entries = _center.entries()
	_check(entries.size() == 2 and str(entries[0].get("severity", "")) == "warning", "history.severity_arg")
	_check(
		str(_world.core.world_state_signature()) == signature_before,
		"history.not_in_save"
	)

	# --- dedupe: same second collapses, next second does not ---------------
	_world._game_seconds = 500.0
	_world._show_campaign_toast("Repeated warning")
	_world._show_campaign_toast("Repeated warning")
	entries = _center.entries()
	_check(entries.size() == 3, "dedupe.size")
	_check(int(entries[0].get("count", 0)) == 2, "dedupe.count")
	_world._game_seconds = 501.0
	_world._show_campaign_toast("Repeated warning")
	entries = _center.entries()
	_check(entries.size() == 4 and int(entries[0].get("count", 0)) == 1, "dedupe.second")

	# --- cap: newest 50, oldest dropped -----------------------------------
	for index in 60:
		_world._game_seconds = 600.0 + float(index)
		_world._show_campaign_toast("cap %d" % index)
	entries = _center.entries()
	_check(_center.size() == 50, "cap.size")
	_check(str(entries[0].get("text", "")) == "cap 59", "cap.newest")
	_check(str(entries[49].get("text", "")) == "cap 10", "cap.oldest")

	# --- panel: open from the real row, while paused ----------------------
	_check(_menu.open(), "panel.pause_open")
	_check(get_tree().paused, "panel.paused")
	_focus_row("notifications")
	_check(_menu.focused_id() == "notifications", "panel.row")
	var paused_before := get_tree().paused
	_check(_menu.handle_key(KEY_ENTER), "panel.enter")
	_check(_menu.notifications_open(), "panel.open")
	_check(get_tree().paused == paused_before, "panel.same_pause")
	_check(_menu.notification_row_count() == 50, "panel.rows")
	_check(_menu.notification_panel_has_scroll(), "panel.scroll")
	_check(_menu.focused_id() == "notification_0", "panel.focus_first")
	var snapshot: Dictionary = _menu.notifications_snapshot()
	var title: Dictionary = snapshot.get("title", {}) as Dictionary
	var hint: Dictionary = snapshot.get("hint", {}) as Dictionary
	_check(not str(title.get("name", "")).is_empty(), "panel.title")
	_check(not str(hint.get("description", "")).is_empty(), "panel.hint")
	_check((snapshot.get("rows", []) as Array).size() == 50, "panel.snapshot_rows")
	var row_a11y: String = _menu.notification_row_a11y(0)
	_check(row_a11y == "Info, cap 59, just now", "panel.a11y")
	_check(row_a11y.length() <= 160, "panel.a11y_bound")

	# --- focus trap and pad navigation ------------------------------------
	_check(_menu.handle_key(KEY_TAB), "focus.tab")
	_check(_menu.focused_id() == "notification_1", "focus.tab_next")
	_check(_menu.handle_key(KEY_TAB, true), "focus.shift_tab")
	_check(_menu.focused_id() == "notification_0", "focus.shift_back")
	_check(_menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN), "pad.down")
	_check(_menu.focused_id() == "notification_1", "pad.down_focus")
	_check(_menu.handle_joy_button(JOY_BUTTON_DPAD_UP), "pad.up")
	_check(_menu.focused_id() == "notification_0", "pad.up_focus")
	_check(_menu.handle_joy_button(JOY_BUTTON_B), "pad.close")
	_check(
		not _menu.notifications_open() and _menu.focused_id() == "notifications",
		"focus.return"
	)
	_check(_center.size() == 50, "focus.survives")
	_check(_menu.handle_key(KEY_ENTER), "pad.reopen")
	_check(_menu.notifications_open(), "pad.reopen_state")
	_check(_menu.handle_key(KEY_ESCAPE), "focus.esc")
	_check(
		not _menu.notifications_open() and _menu.focused_id() == "notifications",
		"focus.esc_return"
	)

	# --- Reduced motion: instant open, no Tween ---------------------------
	MenuSettings.apply_reduced_motion(true)
	_check(_menu.open_notifications(), "instant.open")
	_check(not UiMotion.is_active(_menu._notifications_root), "instant.no_tween")
	_check(
		is_equal_approx(_menu._notifications_root.modulate.a, 1.0),
		"instant.alpha"
	)
	_check(_menu.focused_id() == "notification_0", "instant.focus")
	MenuSettings.apply_reduced_motion(false)
	_check(_menu.close_notifications(), "instant.close")

	# --- reset: load hook and a fresh city start empty --------------------
	_check(_center.size() == 50, "reset.before")
	_world.reset_notification_history()
	_check(_center.size() == 0, "reset.cleared")
	var fresh = WorldScene.instantiate()
	add_child(fresh)
	await get_tree().process_frame
	_check(fresh.toast_center.size() == 0, "reset.new_city")
	fresh.queue_free()
	await get_tree().process_frame

	# --- clear all ---------------------------------------------------------
	_world._game_seconds = 700.0
	_world._show_campaign_toast("One")
	_world._game_seconds = 701.0
	_world._show_campaign_toast("Two", 3.5, "warning")
	_check(_menu.open_notifications(), "clear.open")
	_check(_menu.notification_row_count() == 2, "clear.rows")
	_check(_menu.notification_clear_enabled(), "clear.enabled")
	_focus_row("notifications_clear")
	_check(_menu.focused_id() == "notifications_clear", "clear.focus")
	_check(_menu.handle_key(KEY_ENTER), "clear.enter")
	_check(_center.size() == 0, "clear.model")
	_check(_menu.notification_row_count() == 0, "clear.list")
	_check(not _menu.notification_clear_enabled(), "clear.disabled")
	_check(_menu.notification_empty_visible(), "clear.empty_state")
	_check(
		_menu.notification_status_text() == "Notifications cleared.",
		"clear.status"
	)
	_check(_menu.handle_key(KEY_ESCAPE), "clear.close")
	_check(_menu.focused_id() == "notifications", "clear.return")

	# --- report ------------------------------------------------------------
	if _failures.is_empty():
		print(
			"TOAST_CENTER status=ok checks=%d history=1 dedupe=1 clear=1 focus=1 pad=1 instant=1 reset=1" % _checks
		)
		get_tree().quit(0)
		return
	push_error("Toast center smoke failed: " + ", ".join(_failures))
	print("TOAST_CENTER status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)


func _focus_row(id: String) -> void:
	for _step in FOCUS_TRIES:
		if _menu.focused_id() == id:
			return
		_menu.handle_key(KEY_DOWN)


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures.append(label)
