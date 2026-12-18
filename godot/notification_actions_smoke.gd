extends Node

## Headless contract for actionable notification history (docs/100 B-126,
## docs/101, docs/102). It boots the real world scene and drives the real
## toast sink, pause overlay, and Mayor camera path.
##
## Covered:
##   anchor   - an anchored toast stores its fixed six-field world target and
##              its row advertises the Look action; malformed or missing
##              anchors are dropped, never invented
##   activate - Enter/Space/A and a row click close the panel through the
##              normal modal flow, resume the overlay, restore gameplay focus,
##              and ease the camera onto the recorded cell
##   disabled - rows without a usable anchor stay visible but muted and
##              non-actionable; activating one keeps the panel open/paused and
##              shows the localized reason
##   stale    - a history replaced under the open panel, an out-of-range row,
##              a missing callback, or a refused callback stays open with a
##              stale reason and never moves the camera
##   pad      - D-pad moves the ring and A activates the anchored row
##   reduced  - Reduced motion opens the panel and snaps the camera instantly
##   readonly - pause/panel open, refusals, activation, and Clear all leave
##              every world store checksum unchanged
##   i18n     - EN/DE action/reason copy differs with no raw keys; pseudo-
##              expanded notification a11y copy stays within 120 characters
##
## Run with `--headless`; prints exactly:
##
##   NOTIFICATION_ACTIONS status=ok checks=<n> anchor=1 activate=1 disabled=1 stale=1 pad=1 reduced=1 readonly=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const ToastCenter = preload("res://toast_center.gd")
const MenuSettings = preload("res://menu_settings.gd")
const UiMotion = preload("res://ui_motion.gd")
const WorldI18n = preload("res://world_i18n.gd")

const FOCUS_POSITION := Vector3(171.4, 12.5, 127.6)
const FOCUS_CELL := Vector2i(171, 127)
const AWAY_POSITION := Vector3(620.0, 0.0, 620.0)
const MAX_EASE_FRAMES := 900
const A11Y_LIMIT := 120
const NO_LOCATION_EN := "No camera location is recorded for this notification."
const STALE_EN := "This location is no longer available."
const NO_LOCATION_DE := "Für diese Benachrichtigung ist kein Kameraort gespeichert."
const NOTIFICATION_I18N_KEYS := [
	"base.ui.notifications.button",
	"base.ui.notifications.title",
	"base.ui.notifications.a11y.button",
	"base.ui.notifications.a11y.panel",
	"base.ui.notifications.a11y.hint",
	"base.ui.notifications.a11y.status",
	"base.ui.notifications.a11y.clear",
	"base.ui.notifications.a11y.close",
	"base.ui.notifications.hint",
	"base.ui.notifications.no_location",
	"base.ui.notifications.stale",
	"base.ui.notifications.clear",
	"base.ui.notifications.close",
	"base.ui.notifications.cleared",
	"base.ui.notifications.empty",
	"base.ui.notifications.row",
	"base.ui.notifications.row_count",
	"base.ui.notifications.a11y.row",
	"base.ui.notifications.a11y.row_count",
	"base.ui.notifications.row_action",
	"base.ui.notifications.a11y.row_action",
	"base.ui.notifications.age.now",
	"base.ui.notifications.age.minutes",
	"base.ui.notifications.age.stamp",
	"base.ui.notifications.severity.info",
	"base.ui.notifications.severity.warning",
	"base.ui.notifications.severity.error",
]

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
	_world.i18n.set_override_table({})
	_menu._apply_labels()
	_check(_menu != null and _center != null, "setup.world")
	_center.clear()
	_world._last_toast_focus = {}
	_world.mayor_camera.focus(AWAY_POSITION, 80.0)

	# --- anchor metadata: real placement focus arrives through the sink ---
	var placement := {
		"center": PackedFloat32Array([
			FOCUS_POSITION.x, FOCUS_POSITION.y, FOCUS_POSITION.z,
		]),
		"bounds": PackedFloat32Array([8.0, 8.0, 12.0]),
	}
	var placement_focus: Dictionary = _world._placement_toast_focus(placement)
	var expected_radius := 0.5 * Vector2(8.0, 12.0).length()
	_check(not placement_focus.is_empty(), "anchor.metadata")
	_check(
		is_equal_approx(float(placement_focus.get("radius", -1.0)), expected_radius),
		"anchor.radius"
	)
	_world._game_seconds = 100.0
	_world._show_campaign_toast("Treasury low", 3.0, "warning", "economy")
	_world._game_seconds = 101.0
	_world._show_campaign_toast("Bad anchor", 3.0, "info", "system", {
		"x": INF,
		"z": 0.0,
	})
	_world._game_seconds = 102.0
	_world._show_campaign_toast(
		"Cottage ready", 3.0, "info", "construction", placement_focus
	)
	_check(_center.size() == 3, "anchor.count")
	var entries: Array = _center.entries()
	_check(_center.has_focus(entries[0]), "anchor.stored")
	_check(not _center.has_focus(entries[1]), "anchor.malformed_dropped")
	_check(not _center.has_focus(entries[2]), "anchor.missing_disabled")
	_check(ToastCenter.focus_cell(entries[0]) == FOCUS_CELL, "anchor.cell")
	_check(
		ToastCenter.focus_position(entries[0]).is_equal_approx(FOCUS_POSITION),
		"anchor.position"
	)
	var focus_payload: Dictionary = _center.focus_target(entries[0])
	_check(focus_payload.size() == ToastCenter.FOCUS_KEYS.size(), "anchor.payload_keys")
	var state_before := _state_snapshot()

	# --- open panel: actions advertised, disabled rows explained ----------
	_check(_menu.open(), "panel.pause_open")
	_check(get_tree().paused, "panel.paused")
	_check(_menu.open_notifications(), "panel.list")
	_check(_menu.notifications_open() and _menu.is_open() and get_tree().paused, "panel.modal")
	_check(_state_matches(state_before), "readonly.open")
	_check(_menu.notification_row_actionable(0), "anchor.actionable")
	_check(_menu.notification_row_text(0).ends_with("· Look"), "anchor.look_text")
	_check(not _menu.notification_row_actionable(1), "disabled.bad_anchor")
	_check(not _menu.notification_row_actionable(2), "disabled.plain")
	var reason_en: String = _menu.notification_row_reason(1)
	_check(reason_en == NO_LOCATION_EN, "disabled.reason_en")
	_check(reason_en == _menu.notification_row_reason(2), "disabled.reason_same")
	_check(not _menu.notification_row_text(1).ends_with("· Look"), "disabled.no_look")
	_check(_menu.notification_row_count() == 3, "panel.rows")
	var panel_snap: Dictionary = _menu.notifications_snapshot()
	var panel_rows: Array = panel_snap.get("rows", [])
	_check(panel_rows.size() == 3, "panel.snapshot_rows")
	_check(
		str((panel_rows[1] as Dictionary).get("description", "")) == reason_en,
		"disabled.description"
	)
	_check(not bool((panel_rows[1] as Dictionary).get("actionable", true)), "disabled.snapshot")
	_check(
		str((panel_snap.get("hint", {}) as Dictionary).get("description", "")).contains("look"),
		"panel.hint"
	)
	var away_target: Vector3 = _world.mayor_camera.target
	_check(away_target.is_equal_approx(AWAY_POSITION), "setup.away")
	_check(_state_matches(state_before), "readonly.panel")

	# --- disabled: activating a row without an anchor refuses honestly ----
	_check(_menu.handle_key(KEY_DOWN), "disabled.down")
	_check(_menu.notification_focus_id() == "notification_1", "disabled.focus")
	_check(_menu.handle_key(KEY_ENTER), "disabled.enter")
	_check(
		_menu.notifications_open() and _menu.is_open() and get_tree().paused,
		"disabled.still_paused"
	)
	_check(_world.mayor_camera.target.is_equal_approx(away_target), "disabled.camera")
	_check(_world.last_toast_focus().is_empty(), "disabled.no_focus")
	_check(_menu.notification_status_text() == reason_en, "disabled.status")
	_check(not _menu.activate_notification(1), "disabled.direct")
	_check(not _menu.activate_notification(2), "disabled.direct_plain")
	_check(_state_matches(state_before), "readonly.disabled")

	# --- stale: replacing history under the panel refuses the old row -----
	var payload_original: Dictionary = _center.to_payload()
	var payload_changed: Dictionary = payload_original.duplicate(true)
	var changed_entries: Array = payload_changed.get("entries", [])
	var changed_entry: Dictionary = changed_entries[0]
	var changed_focus: Dictionary = changed_entry.get("focus", {})
	changed_focus["x"] = float(changed_focus.get("x", 0.0)) + 50.0
	changed_entry["focus"] = changed_focus
	changed_entries[0] = changed_entry
	_check(_center.restore(payload_changed), "stale.tamper")
	_check(_menu.notification_row_actionable(0), "stale.snapshot_still_claims_action")
	_check(not _menu.activate_notification(0), "stale.refuse")
	_check(
		_menu.notifications_open() and _menu.is_open() and get_tree().paused,
		"stale.still_paused"
	)
	_check(_menu.notification_status_text() == STALE_EN, "stale.status")
	_check(_world.mayor_camera.target.is_equal_approx(away_target), "stale.camera")
	_check(_world.last_toast_focus().is_empty(), "stale.no_focus")
	_check(not _menu.activate_notification(99), "stale.index")
	_check(_center.restore(payload_original), "stale.restore_model")
	_menu.close_notifications()
	_check(_menu.open_notifications(), "stale.reopen")
	_check(_menu.notification_row_actionable(0), "stale.reopened_actionable")
	var original_callback: Callable = _menu._notification_focus_callback
	_menu._notification_focus_callback = Callable()
	_check(not _menu.activate_notification(0), "stale.no_callback")
	_check(
		_menu.notifications_open() and _menu.is_open() and get_tree().paused,
		"stale.no_callback_state"
	)
	_check(_menu.notification_status_text() == STALE_EN, "stale.no_callback_status")
	_menu._notification_focus_callback = Callable(self, "_reject_focus")
	_check(not _menu.activate_notification(0), "stale.callback_refusal")
	_check(
		_menu.notifications_open() and _menu.is_open() and get_tree().paused,
		"stale.callback_state"
	)
	_check(_world.mayor_camera.target.is_equal_approx(away_target), "stale.callback_camera")
	_check(_world.last_toast_focus().is_empty(), "stale.callback_no_focus")
	_check(_menu.notification_status_text() == STALE_EN, "stale.callback_status")
	_menu._notification_focus_callback = original_callback
	_check(_state_matches(state_before), "readonly.stale")

	# --- activate: Enter/Space/click/pad close panel + overlay and fly ----
	_check(_menu.resume(), "activate.cleanup_resume")
	_check(_activate_enter(), "activate.enter")
	await _settle_camera()
	_check(_camera_landed("activate.enter"), "activate.enter_target")
	_check(_activate_space(), "activate.space")
	await _settle_camera()
	_check(_camera_landed("activate.space"), "activate.space_target")
	_check(_activate_click(), "activate.click")
	await _settle_camera()
	_check(_camera_landed("activate.click"), "activate.click_target")
	_check(_activate_pad(), "activate.pad")
	await _settle_camera()
	_check(_camera_landed("activate.pad"), "activate.pad_target")
	var state_settled := _state_snapshot()

	# --- reduced motion: instant reveal and instant camera snap -----------
	MenuSettings.apply_reduced_motion(true)
	_world._last_toast_focus = {}
	_world.mayor_camera.focus(AWAY_POSITION, 80.0)
	_check(_menu.open(), "reduced.open")
	_check(_menu.open_notifications(), "reduced.list")
	_check(not UiMotion.is_active(_menu._notifications_root), "reduced.panel_no_tween")
	_check(_menu.notification_focus_id() == "notification_0", "reduced.focus")
	_check(_menu.handle_key(KEY_ENTER), "reduced.activate")
	_check(not _menu.notifications_open() and not _menu.is_open(), "reduced.closed")
	_check(not get_tree().paused, "reduced.resumed")
	_check(not _world.mayor_camera.is_view_easing(), "reduced.no_ease")
	_check(
		_world.mayor_camera.target.distance_to(FOCUS_POSITION) <= 0.001,
		"reduced.target"
	)
	var reduced_record: Dictionary = _world.last_toast_focus()
	_check(bool(reduced_record.get("instant", false)), "reduced.instant")
	_check(int(reduced_record.get("cell_x", -1)) == FOCUS_CELL.x, "reduced.cell_x")
	_check(int(reduced_record.get("cell_z", -1)) == FOCUS_CELL.y, "reduced.cell_z")
	_check(_state_matches(state_settled), "readonly.reduced")
	MenuSettings.apply_reduced_motion(false)

	# --- Close, Esc/B, and Clear all keep their existing behavior ---------
	_check(_menu.open(), "close.open")
	_check(_menu.open_notifications(), "close.panel")
	_check(_menu.handle_key(KEY_ESCAPE), "close.esc")
	_check(
		not _menu.notifications_open() and _menu.is_open() and get_tree().paused,
		"close.esc_panel_only"
	)
	_check(_menu.focused_id() == "notifications", "close.esc_focus")
	_check(_center.size() == 3, "close.history_kept")
	_check(_menu.open_notifications(), "close.reopen_btn")
	var close_guard := 0
	while _menu.notification_focus_id() != "notifications_close" and close_guard < 12:
		_menu.handle_key(KEY_DOWN)
		close_guard += 1
	_check(close_guard < 12 and _menu.notification_focus_id() == "notifications_close", "close.focus")
	_check(_menu.handle_key(KEY_ENTER), "close.button")
	_check(
		not _menu.notifications_open() and _menu.is_open() and get_tree().paused,
		"close.button_panel_only"
	)
	_check(_menu.focused_id() == "notifications", "close.button_focus")
	_check(_center.size() == 3, "close.button_history")
	_check(_menu.open_notifications(), "close.reopen_b")
	_check(_menu.handle_joy_button(JOY_BUTTON_B), "close.pad_b")
	_check(
		not _menu.notifications_open() and _menu.is_open() and get_tree().paused,
		"close.b_panel_only"
	)
	_check(_menu.focused_id() == "notifications", "close.b_focus")
	_check(_menu.open_notifications(), "clear.open_panel")
	var clear_guard := 0
	while _menu.notification_focus_id() != "notifications_clear" and clear_guard < 12:
		_menu.handle_key(KEY_DOWN)
		clear_guard += 1
	_check(clear_guard < 12 and _menu.notification_focus_id() == "notifications_clear", "clear.focus")
	_check(_menu.handle_key(KEY_ENTER), "clear.activate")
	_check(_center.size() == 0, "clear.model")
	_check(_menu.notification_row_count() == 0, "clear.rows")
	_check(not _menu.notification_clear_enabled(), "clear.disabled")
	_check(_menu.notification_empty_visible(), "clear.empty")
	_check(_menu.notification_status_text() == "Notifications cleared.", "clear.status")
	_check(_menu.notifications_open() and _menu.is_open() and get_tree().paused, "clear.still_open")
	_check(_menu.handle_key(KEY_ESCAPE), "clear.close_panel")
	_check(not _menu.notifications_open() and _menu.is_open() and get_tree().paused, "clear.overlay_open")
	_check(_menu.handle_key(KEY_ESCAPE), "clear.close_overlay")
	_check(not _menu.is_open() and not get_tree().paused, "clear.resumed")
	_check(_state_matches(state_settled), "readonly.clear")

	# --- EN/DE and bounded pseudo a11y -----------------------------------
	_world._game_seconds = 200.0
	_world._show_campaign_toast("Treasury low", 3.0, "warning", "economy")
	_world._game_seconds = 201.0
	_world._show_campaign_toast(
		"Cottage ready", 3.0, "info", "construction", placement_focus
	)
	_world.i18n.set_locale("en")
	_menu._apply_labels()
	_check(_menu.open(), "i18n.en_open")
	_check(_menu.open_notifications(), "i18n.en_panel")
	var en_action: String = _menu.notification_row_text(0)
	var en_reason: String = _menu.notification_row_reason(1)
	var en_a11y: String = _menu.notification_row_a11y(0)
	var en_hint: String = str(
		(_menu.notifications_snapshot().get("hint", {}) as Dictionary).get("description", "")
	)
	_check(en_action.ends_with("· Look"), "i18n.en_action")
	_check(en_reason == NO_LOCATION_EN, "i18n.en_reason")
	_menu.close_notifications()
	_menu.resume()
	_world.i18n.set_locale("de")
	_menu._apply_labels()
	_check(_menu.open(), "i18n.de_open")
	_check(_menu.open_notifications(), "i18n.de_panel")
	var de_action: String = _menu.notification_row_text(0)
	var de_reason: String = _menu.notification_row_reason(1)
	var de_a11y: String = _menu.notification_row_a11y(0)
	var de_hint: String = str(
		(_menu.notifications_snapshot().get("hint", {}) as Dictionary).get("description", "")
	)
	_check(de_action.ends_with("· Ansehen") and de_action != en_action, "i18n.de_action")
	_check(de_reason == NO_LOCATION_DE and de_reason != en_reason, "i18n.de_reason")
	_check(de_a11y != en_a11y and not de_a11y.contains("!base."), "i18n.de_a11y")
	_check(de_hint != en_hint and de_hint.contains("blättern"), "i18n.de_hint")
	_check(_menu.handle_key(KEY_DOWN), "i18n.de_down")
	_check(_menu.notification_focus_id() == "notification_1", "i18n.de_disabled_focus")
	_check(_menu.handle_key(KEY_SPACE), "i18n.de_space")
	_check(_menu.notification_status_text() == de_reason, "i18n.de_status")
	_check(_menu.notifications_open() and _menu.is_open() and get_tree().paused, "i18n.de_stay")
	_menu.close_notifications()
	_menu.resume()

	# Pseudo expansion: templates and rendered a11y copy stay within 120.
	var en_i18n = WorldI18n.new("en")
	var pseudo_table: Dictionary = {}
	var pseudo_keys_ok := true
	for raw_key in NOTIFICATION_I18N_KEYS:
		var key := str(raw_key)
		var raw_en: String = str(en_i18n.raw(key, "en"))
		var pseudo_value := _pseudo_text(raw_en)
		if raw_en.is_empty() or pseudo_value.length() > A11Y_LIMIT:
			pseudo_keys_ok = false
		pseudo_table[key] = pseudo_value
	_check(pseudo_keys_ok, "i18n.pseudo_templates")
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table(pseudo_table)
	_menu._apply_labels()
	_check(_menu.open(), "i18n.pseudo_open")
	_check(_menu.open_notifications(), "i18n.pseudo_panel")
	var pseudo_snap: Dictionary = _menu.notifications_snapshot()
	var pseudo_ok := true
	for raw_row in pseudo_snap.get("rows", []):
		var row: Dictionary = raw_row
		var row_name := str(row.get("name", ""))
		var row_desc := str(row.get("description", ""))
		if row_name.is_empty() or row_name.length() > A11Y_LIMIT:
			pseudo_ok = false
		if row_desc.length() > A11Y_LIMIT:
			pseudo_ok = false
		if row_name.contains("!base.") or row_desc.contains("!base."):
			pseudo_ok = false
		if not row_name.contains("«") and not row_desc.contains("«"):
			pseudo_ok = false
	for part in ["title", "panel", "hint", "clear", "close", "status"]:
		var entry: Dictionary = pseudo_snap.get(part, {})
		var entry_name := str(entry.get("name", ""))
		var entry_desc := str(entry.get("description", ""))
		if entry_name.length() > A11Y_LIMIT or entry_desc.length() > A11Y_LIMIT:
			pseudo_ok = false
		if entry_name.contains("!base.") or entry_desc.contains("!base."):
			pseudo_ok = false
	var pseudo_row_text: String = _menu.notification_row_text(0)
	if not pseudo_row_text.contains("«") or pseudo_row_text.length() > A11Y_LIMIT:
		pseudo_ok = false
	_check(pseudo_ok, "i18n.pseudo_a11y")
	_check(_menu.handle_key(KEY_DOWN), "i18n.pseudo_down")
	_check(_menu.handle_key(KEY_SPACE), "i18n.pseudo_refuse")
	var pseudo_status: String = _menu.notification_status_text()
	_check(
		not pseudo_status.is_empty() and pseudo_status.length() <= A11Y_LIMIT
			and pseudo_status.contains("«") and not pseudo_status.contains("!base."),
		"i18n.pseudo_status"
	)
	_menu.close_notifications()
	_menu.resume()
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	_menu._apply_labels()
	_check(_state_matches(state_settled), "readonly.i18n")

	# --- report ------------------------------------------------------------
	if _failures.is_empty():
		print(
			"NOTIFICATION_ACTIONS status=ok checks=%d anchor=1 activate=1 disabled=1 stale=1 pad=1 reduced=1 readonly=1 i18n=1" % _checks
		)
		get_tree().quit(0)
		return
	push_error("Notification actions smoke failed: " + ", ".join(_failures))
	print("NOTIFICATION_ACTIONS status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)


func _reject_focus(_focus) -> bool:
	return false


func _state_snapshot() -> Dictionary:
	return {
		"world": str(_world.core.world_placement_checksum()),
		"construction": str(_world.core.construction_checksum()),
		"population": str(_world.core.population_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"services": str(_world.core.services_checksum()),
		"utilities": str(_world.core.utilities_checksum()),
		"signature": str(_world.core.world_state_signature()),
	}


func _state_matches(before: Dictionary) -> bool:
	var after := _state_snapshot()
	for key in before.keys():
		if str(before[key]) != str(after.get(key, "")):
			return false
	return true


func _prep_activation() -> void:
	if _menu.is_open():
		_menu.resume()
	_world._last_toast_focus = {}
	_world.mayor_camera.focus(AWAY_POSITION, 80.0)


func _open_action_panel() -> bool:
	if not _menu.open():
		return false
	return _menu.open_notifications() \
		and _menu.notification_focus_id() == "notification_0"


func _check_activation_closed(label: String) -> bool:
	if _menu.notifications_open() or _menu.is_open() or get_tree().paused:
		return false
	var recorded: Dictionary = _world.last_toast_focus()
	if recorded.is_empty():
		return false
	if int(recorded.get("cell_x", -1)) != FOCUS_CELL.x:
		return false
	if int(recorded.get("cell_z", -1)) != FOCUS_CELL.y:
		return false
	var instant := bool(recorded.get("instant", true))
	if instant:
		return false
	var focus: Dictionary = _world.gamepad_snapshot()
	if not bool(focus.get("focus_ok", false)):
		return false
	if str(focus.get("focus", "")) != "BuildPad":
		return false
	return true


func _activate_enter() -> bool:
	_prep_activation()
	var before := _state_snapshot()
	if not _check(_open_action_panel(), "enter.open"):
		return false
	if not _check(_menu.handle_key(KEY_ENTER), "enter.key"):
		return false
	var ok := _check(_check_activation_closed("enter"), "enter.closed")
	ok = _check(_state_matches(before), "enter.readonly") and ok
	ok = _check(_center.size() == 3, "enter.history_kept") and ok
	return ok


func _activate_space() -> bool:
	_prep_activation()
	var before := _state_snapshot()
	if not _check(_open_action_panel(), "space.open"):
		return false
	if not _check(_menu.handle_key(KEY_SPACE), "space.key"):
		return false
	var ok := _check(_check_activation_closed("space"), "space.closed")
	ok = _check(_state_matches(before), "space.readonly") and ok
	ok = _check(_center.size() == 3, "space.history_kept") and ok
	return ok


func _activate_click() -> bool:
	_prep_activation()
	var before := _state_snapshot()
	if not _check(_open_action_panel(), "click.open"):
		return false
	if _menu._notifications_rows.size() != 3:
		return _check(false, "click.row")
	_menu._notifications_rows[0].pressed.emit()
	var ok := _check(_check_activation_closed("click"), "click.closed")
	ok = _check(_state_matches(before), "click.readonly") and ok
	return ok


func _activate_pad() -> bool:
	_prep_activation()
	var before := _state_snapshot()
	if not _check(_open_action_panel(), "pad.open"):
		return false
	if not _check(_menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN), "pad.down"):
		return false
	if not _check(_menu.notification_focus_id() == "notification_1", "pad.move"):
		return false
	if not _check(_menu.handle_joy_button(JOY_BUTTON_DPAD_UP), "pad.up"):
		return false
	if not _check(_menu.notification_focus_id() == "notification_0", "pad.focus"):
		return false
	if not _check(_menu.handle_joy_button(JOY_BUTTON_A), "pad.a"):
		return false
	var ok := _check(_check_activation_closed("pad"), "pad.closed")
	ok = _check(_state_matches(before), "pad.readonly") and ok
	ok = _check(_center.size() == 3, "pad.history_kept") and ok
	return ok


func _camera_landed(label: String) -> bool:
	var recorded: Dictionary = _world.last_toast_focus()
	var ok := _check(bool(recorded.get("instant", true)) == false, label + ".eased")
	ok = _check(not _world.mayor_camera.is_view_easing(), label + ".settled") and ok
	ok = _check(
		_world.mayor_camera.target.distance_to(FOCUS_POSITION) <= 0.01,
		label + ".position"
	) and ok
	ok = _check(
		Vector2i(
			floori(_world.mayor_camera.target.x),
			floori(_world.mayor_camera.target.z)
		) == FOCUS_CELL,
		label + ".cell"
	) and ok
	return ok


## Wait out the camera ease without a wall-clock sleep.
func _settle_camera() -> void:
	for _step in MAX_EASE_FRAMES:
		if not _world.mayor_camera.is_view_easing():
			return
		await get_tree().process_frame


func _pseudo_text(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var body := ""
	var cursor := 0
	for match in re.search_all(text):
		body += _accent(text.substr(cursor, match.get_start() - cursor))
		body += match.get_string()
		cursor = match.get_end()
	body += _accent(text.substr(cursor))
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _accent(text: String) -> String:
	var accents := {
		"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
		"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
	}
	var out := ""
	for index in text.length():
		var ch := text.substr(index, 1)
		out += str(accents.get(ch, ch))
	return out


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok
