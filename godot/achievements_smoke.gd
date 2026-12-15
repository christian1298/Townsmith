extends Node

## Headless contract for the Ctrl+A achievements modal (docs/100 B-58,
## docs/101, docs/02).
##
## Boots the real `world_placement.tscn`, builds a road and a completed cottage
## so `first_road` and `first_home` are earned, then drives the real bridge and
## panel:
##   - Ctrl+A opens a 12-row list grouped earned/claimed vs locked with
##     localized names, `progress / target`, and a polite live region;
##   - pad D-pad/A claims an earned row, updates the row, summary, live region,
##     and focus; keyboard Enter claims another earned row;
##   - locked and duplicate refusals leave the claim unchanged, and the bridge
##     names `unknown_id` for an unknown id;
##   - Esc/B closes, swallows world keys, and returns focus to the build strip;
##   - EN/DE labels differ and never leak raw keys, with bounded a11y names;
##   - the claim persists through save/load (including the `achievements`
##     section) and a 1 Hz refresh re-reads the bridge while open;
##   - photo mode hides the panel and restores it on exit.
##
## Run with `--headless`; prints exactly:
##   ACHIEVEMENTS status=ok checks=<n> earn=1 claim=1 locked=1 persist=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")

const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const A11Y_LIMIT := 120

var _checks := 0
var _failures: PackedStringArray = []
var _world


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.reset_notification_history()
	# Seed the empty baseline before any building exists, so the fixture earns
	# genuinely new achievements and raises the new-earned toast.
	_world._refresh_achievements()
	if not _check(_world.achievements_panel != null, "setup.panel"):
		return _report()
	var panel = _world.achievements_panel
	if not _check(not panel.is_open(), "setup.closed"):
		return _report()

	if not _ensure_city():
		return _report()
	var state: Dictionary = _world._refresh_achievements()
	_check(bool(state.get("ok", false)), "earn.state_ok")
	_check(int(state.get("total", 0)) == 12, "earn.total_12")
	_check(int(state.get("earned", 0)) >= 2, "earn.at_least_two")
	_check(_world.achievements_toast_count >= 1, "earn.toast_count")
	_check(
		_world.campaign_toast.visible
		and _world.campaign_toast.text.contains("Achievement earned:"),
		"earn.toast"
	)
	var toasts_before: int = _world.achievements_toast_count
	_check(_world.apply_achievements_state(state) == 0, "earn.dedupe_return")
	_check(_world.achievements_toast_count == toasts_before, "earn.dedupe_count")

	# --- Ctrl+A opens the modal with all 12 rows ---------------------------
	_smoke_key(KEY_A, true, false)
	_check(panel.is_open(), "open.ctrl_a")
	_check(panel.title_text() == "Achievements", "open.title")
	_check(panel.subtitle_text().contains("earned"), "open.subtitle")
	_check(panel.hint_text().contains("Enter/A"), "open.hint")
	_check(panel.row_count() == 12, "open.rows_12")
	var ids: Array = panel.row_ids()
	var id_set := {}
	for id in ids:
		id_set[str(id)] = true
	_check(id_set.size() == 12, "open.unique_rows")
	var groups: Array = panel.group_labels()
	_check(
		groups.size() == 2
		and str(groups[0]).begins_with("Earned")
		and str(groups[1]).begins_with("Locked"),
		"open.groups"
	)
	# Earned/claimed rows come before locked rows.
	var seen_locked := false
	var order_ok := true
	for id in ids:
		if panel.row_group(str(id)) == "locked":
			seen_locked = true
		elif seen_locked:
			order_ok = false
	_check(order_ok, "open.group_order")
	_check(bool(panel.row_value("first_road", "earned")), "open.first_road_earned")
	_check(not bool(panel.row_value("first_road", "claimed")), "open.first_road_unclaimed")
	_check(int(panel.row_value("first_road", "progress")) == 1, "open.progress")
	_check(int(panel.row_value("first_road", "target")) == 1, "open.target")
	_check(panel.row_progress_text("first_road") == "1 / 1", "open.progress_text")
	_check(panel.has_claim_button("first_road"), "open.claim_button")
	_check(
		not bool(panel.row_value("population_1000", "earned")),
		"open.locked_row"
	)
	_check(not panel.has_claim_button("population_1000"), "open.locked_no_claim")
	_check(panel.row_status("population_1000") == "Locked", "open.locked_status")
	var live: Label = panel.live_region()
	_check(
		live != null
		and live.modulate.a == 0.0
		and live.custom_minimum_size == Vector2(1.0, 1.0)
		and live.focus_mode == Control.FOCUS_NONE
		and live.mouse_filter == Control.MOUSE_FILTER_IGNORE
		and live.accessibility_live == 1,
		"open.live_polite"
	)
	_check(panel.focus_ring_style_ok(), "open.focus_ring")
	var a11y: Dictionary = panel.accessibility_snapshot()
	var a11y_ok := _a11y_bounded(a11y)
	_check(a11y_ok, "open.a11y_bounds")
	_check(panel.focused_kind() == "claim" and panel.focused_id() == "first_road",
		"open.focus_first_claim")

	# --- modal key swallowing ----------------------------------------------
	var dashboard_before: bool = _world.dashboard_visible
	var photo_before: bool = _world.photo_mode.is_active()
	_smoke_key(KEY_F1)
	_smoke_key(KEY_P)
	_check(_world.dashboard_visible == dashboard_before, "modal.swallow_f1")
	_check(_world.photo_mode.is_active() == photo_before, "modal.swallow_p")

	# --- pad: D-pad navigation and A claims the earned row ------------------
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(panel.focused_id() != "first_road" or panel.focused_kind() == "row",
		"pad.move_down")
	_pad(_world, JOY_BUTTON_DPAD_UP)
	_check(panel.focused_kind() == "row" and panel.focused_id() == "first_road",
		"pad.move_up")
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_check(panel.focused_kind() == "claim" and panel.focused_id() == "first_road",
		"pad.focus_claim")
	_pad(_world, JOY_BUTTON_A)
	_check(bool(panel.row_value("first_road", "claimed")), "claim.row_claimed")
	_check(not panel.has_claim_button("first_road"), "claim.button_gone")
	_check(panel.row_status("first_road") == "Claimed", "claim.status_text")
	_check(panel.last_announcement_kind() == "claim", "claim.announce_kind")
	_check(panel.last_announcement().contains("Claimed: First road"), "claim.announce_text")
	_check(bool(panel.last_claim_result().get("ok", false)), "claim.result_ok")
	_check(panel.focused_kind() == "row" and panel.focused_id() == "first_road",
		"claim.focus_stays")
	_check(panel.subtitle_text().contains("1 claimed"), "claim.subtitle")

	# --- keyboard Enter claims the second earned row ------------------------
	var second_id := ""
	for id in ids:
		if str(id) != "first_road" and bool(panel.row_value(str(id), "earned")) \
				and not bool(panel.row_value(str(id), "claimed")):
			second_id = str(id)
			break
	_check(not second_id.is_empty(), "claim.second_earned")
	if not second_id.is_empty():
		var reached := false
		for _step in 16:
			if panel.focused_kind() == "claim" and panel.focused_id() == second_id:
				reached = true
				break
			if panel.focused_id() != second_id or panel.focused_kind() != "row":
				_smoke_key(KEY_DOWN)
			if panel.focused_id() == second_id and panel.focused_kind() == "row":
				_smoke_key(KEY_RIGHT)
		if not reached and panel.focused_kind() == "claim" \
				and panel.focused_id() == second_id:
			reached = true
		_check(reached, "claim.keyboard_focus")
		if reached:
			_smoke_key(KEY_ENTER)
			_check(bool(panel.row_value(second_id, "claimed")), "claim.keyboard_claim")
			_check(panel.last_announcement_kind() == "claim", "claim.keyboard_announce")

	# --- duplicate and locked refusals leave the claim unchanged ------------
	var claimed_now := int(_world.core.achievements_state().get("claimed", 0))
	var duplicate: Dictionary = _world.core.achievement_claim("first_road")
	_check(str(duplicate.get("error_code", "")) == "already_claimed", "duplicate.code")
	var locked_result: Dictionary = _world.core.achievement_claim("population_1000")
	_check(bool(locked_result.get("ok", true)) == false, "locked.bridge_ok_false")
	_check(str(locked_result.get("error_code", "")) == "not_earned", "locked.code")
	var unknown_result: Dictionary = _world.core.achievement_claim("not_an_id")
	_check(str(unknown_result.get("error_code", "")) == "unknown_id", "unknown.code")
	panel.request_claim("population_1000")
	_check(panel.last_announcement_kind() == "refused", "locked.announce_kind")
	_check(panel.last_announcement() == "Not earned yet.", "locked.announce_text")
	_check(
		str(panel.last_claim_result().get("error_code", "")) == "not_earned",
		"locked.result_code"
	)
	_check(int(_world.core.achievements_state().get("claimed", 0)) == claimed_now,
		"refusals.no_claim")

	# --- EN/DE labels, status text, buttons, a11y bounds --------------------
	var en_title: String = panel.title_text()
	var en_row: String = panel.row_name("first_road")
	var en_locked: String = panel.row_status("population_1000")
	var en_hint: String = panel.hint_text()
	var en_claim_all: String = panel.claim_all_button().text
	_world.i18n.set_locale("de")
	panel.configure(_world.i18n)
	panel.refresh(_world.core.achievements_state())
	var de_title: String = panel.title_text()
	var de_row: String = panel.row_name("first_road")
	var de_locked: String = panel.row_status("population_1000")
	_check(de_title == "Erfolge" and de_title != en_title, "i18n.title")
	_check(de_row == "Erste Straße" and de_row != en_row, "i18n.row")
	_check(de_locked != en_locked and de_locked == "Gesperrt", "i18n.locked")
	_check(panel.hint_text() != en_hint and not panel.hint_text().contains("!base."),
		"i18n.hint")
	_check(panel.claim_all_button().text != en_claim_all, "i18n.claim_all")
	_check(not de_title.contains("!base.") and not de_row.contains("!base."), "i18n.raw")
	var de_a11y: Dictionary = panel.accessibility_snapshot()
	_check(_a11y_bounded(de_a11y), "i18n.a11y")
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	panel.refresh(_world.core.achievements_state())
	_check(panel.title_text() == en_title, "i18n.restore")

	# --- pad B closes, returns focus; 1 Hz refresh while open --------------
	_pad(_world, JOY_BUTTON_B)
	_check(not panel.is_open(), "pad.close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "pad.no_pause")
	var owner: Control = _world.get_viewport().gui_get_focus_owner()
	_check(owner == _world._build_pad, "pad.focus_return")
	_smoke_key(KEY_A, true, false)
	_check(panel.is_open(), "refresh.open")
	_world.achievements_last_state = {}
	_world.achievements_refresh_accum = 0.0
	_world._tick_achievements(1.01)
	_check(
		int(_world.achievements_last_state.get("total", 0)) == 12,
		"refresh.1hz"
	)
	_check(panel.row_count() == 12, "refresh.rows")
	_smoke_key(KEY_ESCAPE)
	_check(not panel.is_open(), "keyboard.esc_close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()),
		"keyboard.no_pause")

	# --- save/load persistence through the claimed row ----------------------
	_world._refresh_achievements()
	var saved_state: Dictionary = _world.achievements_last_state
	var saved_checksum := str(saved_state.get("checksum", ""))
	var saved_claimed := int(saved_state.get("claimed", 0))
	_check(saved_claimed >= 1, "persist.saved_claimed")
	_check(_world._save_world(false), "persist.save")
	var saved_text := FileAccess.get_file_as_string(_world.save_path)
	_check(
		saved_text.contains("\"achievements\"") and saved_text.contains("first_road"),
		"persist.file"
	)
	_world._clear_placements()
	_world._refresh_achievements()
	_check(int(_world.achievements_last_state.get("claimed", 0)) == 0, "persist.cleared")
	_check(_world._load_world(), "persist.load")
	_world._refresh_achievements()
	_check(
		int(_world.achievements_last_state.get("claimed", 0)) == saved_claimed,
		"persist.claimed"
	)
	var persisted := {}
	for row in _world.achievements_last_state.get("rows", []):
		if row is Dictionary and str(row.get("id", "")) == "first_road":
			persisted = row
			break
	_check(bool(persisted.get("claimed", false)), "persist.row_claimed")
	_check(
		str(_world.achievements_last_state.get("checksum", "")) == saved_checksum,
		"persist.checksum"
	)
	var after_load_dup: Dictionary = _world.core.achievement_claim("first_road")
	_check(str(after_load_dup.get("error_code", "")) == "already_claimed",
		"persist.duplicate_refused")

	# --- photo mode hides the panel and restores it on exit -----------------
	_smoke_key(KEY_A, true, false)
	_check(panel.is_open(), "photo.open")
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(not panel.is_open(), "photo.closed")
	_check(not panel.visible, "photo.hidden")
	_smoke_key(KEY_A, true, false)
	_check(not panel.is_open(), "photo.ctrl_a_blocked")
	_check(_world._exit_photo_mode(), "photo.exit")
	_check(panel.visible, "photo.restored")
	_check(not panel.is_open(), "photo.stays_closed")

	_report()


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for field in ["panel", "description", "title", "subtitle", "hint", "empty", "live", "claim_all", "close"]:
		var value := str(snapshot.get(field, ""))
		if value.length() > A11Y_LIMIT or value.contains("!base."):
			return false
	if str(snapshot.get("panel", "")).is_empty() or str(snapshot.get("description", "")).is_empty():
		return false
	if str(snapshot.get("close", "")).is_empty() or str(snapshot.get("claim_all", "")).is_empty():
		return false
	for row in snapshot.get("rows", []):
		var entry: Dictionary = row
		for field in ["name", "progress", "status", "row_name", "row_description", "claim_name", "claim_description"]:
			var value := str(entry.get(field, ""))
			if value.length() > A11Y_LIMIT or value.contains("!base."):
				return false
		if str(entry.get("row_name", "")).is_empty():
			return false
	return true


func _ensure_city() -> bool:
	if not _check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "city.road"):
		return false
	if not _check(_world._refresh_starter_order(), "city.starter_order"):
		return false
	var cottage_index: int = _world.starter_ids.find("base:cottage")
	if not _check(
		cottage_index >= 0 and _world._select_starter(cottage_index, false),
		"city.cottage_select"
	):
		return false
	_world.target_x = FIXTURE_X
	_world.target_z = FIXTURE_Z
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if not _check(_world.preview_valid and _world._place_at_target(), "city.place"):
		return false
	_world._advance_construction(1000.0)
	_world._advance_construction(1000.0)
	return true


func _smoke_key(code: int, ctrl: bool = false, shift: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	event.shift_pressed = shift
	_world._unhandled_input(event)


func _pad(world, button: int) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	world._input(event)


func _report() -> void:
	if _failures.is_empty():
		print(
			"ACHIEVEMENTS status=ok checks=%d earn=1 claim=1 locked=1 persist=1 pad=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Achievements smoke failed: " + ", ".join(_failures))
	print("ACHIEVEMENTS status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
