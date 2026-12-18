extends Node

## Headless contract for the Ctrl+E city events calendar (docs/100 B-53).
##
## Boots the real `world_placement.tscn` with two completed cottages so move-in
## gives a population large enough for deterministic festival attendance, then
## drives the real events bridge and panel:
##   - Ctrl+E opens the calendar; empty state, city-centre default target, and
##     schedule quotes are shown;
##   - the focusable Pick location control arms map picking, Esc/B cancels and
##     restores focus without changing the target, and out-of-range picks are
##     refused with localized feedback while picking stays armed (no bridge
##     mutation until scheduling);
##   - pad navigation moves the focus ring and A schedules a market at the
##     default city-centre cell, charging exactly its quoted cost;
##   - DE/EN row, summary, button, location, and a11y labels differ and never
##     leak keys;
##   - pad A on the upcoming Cancel refunds the event and clears the row;
##   - Enter on the focused Pick location + a terrain click picks a valid cell,
##     shows X/Z, and Enter on Festival schedules it at that bridged cell;
##   - modal swallowing blocks F1/P; Esc/B close and return focus;
##   - save/load keeps the scheduled event, its cell, and its checksum, and the
##     1 Hz refresh re-reads the bridge;
##   - day ticks show the active event in the HUD, toast start/finish, complete
##     the row, and announce the happiness delta through the polite live region;
##   - photo mode hides the panel and restores it on exit.
##
## Run with `--headless`; prints exactly:
##   EVENTS_PANEL status=ok checks=<n> schedule=1 cancel=1 active=1 pad=1 persist=1 i18n=1
##   EVENT_LOCATION status=ok checks=<n> default=1 pick=1 cancel=1 focus=1 invalid=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")

const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const DAY_SECONDS := 60.0

var _checks := 0
var _failures: PackedStringArray = []
var _location_checks := 0
var _location_failures: PackedStringArray = []
var _world


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _check_location(condition: bool, label: String) -> bool:
	_location_checks += 1
	if not _check(condition, label):
		_location_failures.append(label)
		return false
	return true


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
	if not _check(_world.events_panel != null, "setup.panel"):
		return _report()
	var panel = _world.events_panel
	if not _check(not panel.is_open(), "setup.closed"):
		return _report()

	if not _ensure_city():
		return _report()
	var population := int(_world.core.city_summary().get("population", 0))
	_check(population >= 6, "setup.population")

	# --- Ctrl+E opens the empty calendar with three schedule quotes ---------
	_smoke_key(KEY_E, true)
	_check(panel.is_open(), "open.ctrl_e")
	_check(panel.title_text() == "Events calendar", "open.title")
	_check(panel.row_count() == 0 and panel.empty_visible(), "open.empty")
	_check(panel.empty_text() == "No events scheduled.", "open.empty_text")
	_check(
		not panel.action_ids().is_empty()
		and panel.action_ids().has("pick_location")
		and panel.action_ids().has("schedule:festival")
		and panel.action_ids().has("schedule:market")
		and panel.action_ids().has("schedule:fair")
		and panel.action_ids().has("close"),
		"open.actions"
	)
	_check(panel.action_text("schedule:festival").contains("Festival"), "open.festival_quote")
	_check(panel.action_text("schedule:market").contains("800"), "open.market_quote")
	_check(not panel.action_disabled("schedule:festival"), "open.enabled")
	_check(panel.focused_action_id() == "pick_location", "open.focus_first")
	_check_location(panel.action_text("pick_location") == "Pick location", "default.button")
	_check_location(panel.location_is_city_centre(), "default.centre")
	_check_location(panel.target_cell().is_equal_approx(Vector2.ZERO), "default.cell")
	_check_location(
		panel.location_text() == "Target: City centre · X 0, Z 0",
		"default.label"
	)
	_check_location(panel.last_announcement_kind() == "open", "default.no_mutation")
	var live: Label = panel.live_region()
	_check(
		live != null
		and live.modulate.a == 0.0
		and live.custom_minimum_size == Vector2(1.0, 1.0)
		and live.focus_mode == Control.FOCUS_NONE
		and live.mouse_filter == Control.MOUSE_FILTER_IGNORE
		and live.accessibility_live == 1,
		"open.live"
	)
	var a11y: Dictionary = panel.accessibility_snapshot()
	var a11y_ok := not str(a11y.get("title", "")).is_empty() \
		and not str(a11y.get("description", "")).is_empty() \
		and str(a11y.get("description", "")).length() <= 160 \
		and not str(a11y.get("summary", "")).is_empty() \
		and str(a11y.get("summary", "")).length() <= 160 \
		and not str(a11y.get("hint", "")).is_empty() \
		and not str(a11y.get("close", {})).is_empty()
	for action in a11y.get("actions", []):
		if str((action as Dictionary).get("name", "")).is_empty() \
				or str((action as Dictionary).get("description", "")).is_empty() \
				or str((action as Dictionary).get("description", "")).length() > 160:
			a11y_ok = false
	_check(a11y_ok, "open.a11y_bounds")
	var pick_a11y: Dictionary = panel.action_accessibility("pick_location")
	_check_location(
		not str(pick_a11y.get("name", "")).is_empty()
		and not str(pick_a11y.get("description", "")).is_empty()
		and str(pick_a11y.get("description", "")).length() <= 160
		and int(pick_a11y.get("focus_mode", 0)) == Control.FOCUS_ALL,
		"default.a11y"
	)

	# --- location picker: pad arm/cancel, keyboard Esc, invalid refusal ----
	var events_before_pick := int(_world.events_state_cache.get("event_count", 0))
	var balance_before_pick := float(_world.core.economy_state().get("balance", 0.0))
	_pad(_world, JOY_BUTTON_A)
	_check_location(panel.is_picking_location(), "pad.arm")
	_check_location(
		not panel._modal.visible and panel.pick_banner_visible(),
		"pad.overlay"
	)
	_check_location(
		panel.pick_prompt_text().contains("Pick event location")
		and panel._pick_prompt.accessibility_name.length() <= 160
		and panel.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"pad.prompt"
	)
	_pad(_world, JOY_BUTTON_B)
	_check_location(not panel.is_picking_location() and panel.is_open(), "pad.cancel")
	_check_location(
		panel._modal.visible and not panel.pick_banner_visible()
		and panel.mouse_filter == Control.MOUSE_FILTER_STOP,
		"pad.modal_restore"
	)
	_check_location(panel.focused_action_id() == "pick_location", "pad.focus_restore")
	_check_location(
		panel.last_announcement_kind() == "location_pick_cancel"
		and panel.status_text() == "Location picking cancelled.",
		"pad.cancel_announce"
	)
	_check_location(
		panel.location_is_city_centre()
		and panel.target_cell().is_equal_approx(Vector2.ZERO),
		"pad.target_unchanged"
	)

	_smoke_key(KEY_ENTER)
	_check_location(panel.is_picking_location(), "key.arm")
	_smoke_key(KEY_ESCAPE)
	_check_location(
		not panel.is_picking_location() and panel.is_open(),
		"key.esc_cancel"
	)
	_check_location(panel.focused_action_id() == "pick_location", "key.focus_restore")

	_smoke_key(KEY_ENTER)
	_check_location(panel.is_picking_location(), "invalid.arm")
	var saved_target_x: float = _world.target_x
	_world.target_x = 1000001.0
	_pad(_world, JOY_BUTTON_A)
	_world.target_x = saved_target_x
	_check_location(panel.is_picking_location(), "invalid.stays_armed")
	_check_location(
		panel.status_text() == "Location unavailable: outside the world bounds.",
		"invalid.message"
	)
	_check_location(
		panel.last_announcement_kind() == "location_error"
		and panel.last_announcement().contains("outside the world bounds"),
		"invalid.announce"
	)
	_check_location(
		panel.location_is_city_centre()
		and panel.target_cell().is_equal_approx(Vector2.ZERO),
		"invalid.unchanged"
	)
	_check_location(
		not panel.pick_location(NAN, 0.0) and panel.is_picking_location(),
		"invalid.nan"
	)
	_smoke_key(KEY_ESCAPE)
	_check_location(
		not panel.is_picking_location()
		and panel.focused_action_id() == "pick_location",
		"invalid.esc_restore"
	)
	_check_location(
		int(_world.events_state_cache.get("event_count", 0)) == events_before_pick
		and absf(float(_world.core.economy_state().get("balance", 0.0)) - balance_before_pick) < 0.01,
		"pick.readonly"
	)

	# --- pad: D-pad moves to Market and A schedules it (charges 800) --------
	var balance_before := float(_world.core.economy_state().get("balance", 0.0))
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(panel.focused_action_id() == "schedule:festival", "pad.focus_festival")
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(panel.focused_action_id() == "schedule:market", "pad.focus_market")
	_pad(_world, JOY_BUTTON_A)
	var balance_after := float(_world.core.economy_state().get("balance", 0.0))
	_check(absf((balance_before - balance_after) - 800.0) < 0.01, "schedule.charge")
	var upcoming: Array = panel.rows_for("upcoming")
	_check(upcoming.size() == 1, "schedule.row_count")
	var market_row: Dictionary = upcoming[0] if not upcoming.is_empty() else {}
	_check(str(market_row.get("kind", "")) == "market", "schedule.kind")
	_check(str(market_row.get("status", "")) == "upcoming", "schedule.status")
	_check(int(market_row.get("start_day", -1)) == 1, "schedule.day")
	_check(absf(float(market_row.get("cost", 0.0)) - 800.0) < 0.01, "schedule.cost")
	var market_cached: Array = _world.events_state_cache.get("upcoming", [])
	var market_event: Dictionary = market_cached[0] if not market_cached.is_empty() else {}
	_check_location(
		absf(float(market_event.get("x", 99.0))) < 0.01
		and absf(float(market_event.get("z", 99.0))) < 0.01,
		"schedule.default_cell"
	)
	var market_text := str(market_row.get("text", ""))
	_check(
		market_text.contains("Market")
		and market_text.contains("Upcoming")
		and market_text.contains("cost 800"),
		"schedule.row_text"
	)
	_check(panel.last_announcement_kind() == "schedule", "schedule.announce_kind")
	_check(
		panel.last_announcement().contains("Market scheduled for day 1")
		and panel.last_announcement().contains("Charged 800"),
		"schedule.announce_text"
	)
	var market_id := int(market_row.get("id", -1))
	_check(panel.action_ids().has("cancel:%d" % market_id), "schedule.cancel_action")

	# --- EN/DE calendar rows, summary, buttons, and a11y names --------------
	var en_row: String = market_text
	var en_title: String = panel.title_text()
	var en_summary: String = panel.summary_text()
	var en_button: String = panel.action_text("schedule:festival")
	var en_location: String = panel.location_text()
	var en_pick: String = panel.action_text("pick_location")
	var en_prompt: String = panel.pick_prompt_text()
	_world.i18n.set_locale("de")
	panel.configure(_world.i18n)
	panel.refresh(_world._events_panel_state())
	var de_upcoming: Array = panel.rows_for("upcoming")
	var de_row := str((de_upcoming[0] as Dictionary).get("text", "")) if not de_upcoming.is_empty() else ""
	_check(panel.title_text() != en_title and panel.title_text() == "Veranstaltungskalender", "i18n.title")
	_check(de_row != en_row and de_row.contains("Markt") and de_row.contains("Geplant"), "i18n.row")
	_check(de_row.contains("Kosten 800"), "i18n.row_cost")
	_check(panel.summary_text() != en_summary and panel.summary_text().contains("geplant"), "i18n.summary")
	_check(panel.action_text("schedule:festival") != en_button, "i18n.button")
	_check(panel.action_text("schedule:festival").contains("planen"), "i18n.button_de")
	_check_location(
		panel.action_text("pick_location") != en_pick
		and panel.action_text("pick_location") == "Ort wählen",
		"i18n.pick"
	)
	_check_location(
		panel.location_text() != en_location
		and panel.location_text() == "Ziel: Stadtzentrum · X 0, Z 0",
		"i18n.location"
	)
	_check_location(
		panel.pick_prompt_text() != en_prompt
		and panel.pick_prompt_text().contains("Veranstaltungsort"),
		"i18n.prompt"
	)
	var cancel_a11y: Dictionary = panel.action_accessibility("cancel:%d" % market_id)
	_check(
		str(cancel_a11y.get("name", "")).contains("Markt")
		and str(cancel_a11y.get("name", "")).contains("Tag 1"),
		"i18n.cancel_a11y"
	)
	_check(not panel.title_text().contains("!base.ui.") and not de_row.contains("!base.ui."), "i18n.raw")
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	panel.refresh(_world._events_panel_state())
	var restored_row = panel.rows_for("upcoming")[0] if not panel.rows_for("upcoming").is_empty() else {}
	_check(
		panel.title_text() == en_title
		and str((restored_row as Dictionary).get("text", "")) == en_row
		and panel.location_text() == en_location
		and panel.action_text("pick_location") == en_pick
		and panel.pick_prompt_text() == en_prompt,
		"i18n.restore"
	)

	# --- pad: navigate to Cancel, A refunds, B closes and returns focus -----
	balance_after = float(_world.core.economy_state().get("balance", 0.0))
	balance_before = balance_after
	var cancel_id := "cancel:%d" % market_id
	var reached_cancel := false
	for _step in 8:
		if panel.focused_action_id() == cancel_id:
			reached_cancel = true
			break
		_pad(_world, JOY_BUTTON_DPAD_DOWN)
	if not reached_cancel:
		panel.focus_action(cancel_id)
	_check(panel.focused_action_id() == cancel_id, "pad.focus_cancel")
	_pad(_world, JOY_BUTTON_A)
	balance_after = float(_world.core.economy_state().get("balance", 0.0))
	_check(absf((balance_after - balance_before) - 800.0) < 0.01, "cancel.refund")
	_check(panel.row_count() == 0 and panel.empty_visible(), "cancel.row_gone")
	_check(not panel.action_ids().has(cancel_id), "cancel.action_gone")
	_check(panel.last_announcement_kind() == "cancel", "cancel.announce_kind")
	_check(
		panel.last_announcement().contains("Market on day 1 cancelled")
		and panel.last_announcement().contains("Refunded 800"),
		"cancel.announce_text"
	)
	_pad(_world, JOY_BUTTON_B)
	_check(not panel.is_open(), "pad.close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "pad.no_pause")
	var owner: Control = _world.get_viewport().gui_get_focus_owner()
	_check(owner == _world._build_pad, "pad.focus_return")

	# --- keyboard Enter picks a valid cell; Festival schedules at that cell --
	_smoke_key(KEY_E, true)
	_check(panel.is_open(), "keyboard.open")
	_check(panel.focused_action_id() == "pick_location", "pick.focus")
	_smoke_key(KEY_ENTER)
	_check_location(panel.is_picking_location(), "pick.arm")
	_check_location(
		not panel._modal.visible and panel.pick_banner_visible(),
		"pick.overlay"
	)
	var ground_y := float(_world.core.world_height_at(
		_world.SEED, _world.target_x, _world.target_z
	))
	var click_world := Vector3(
		_world.target_x, ground_y if ground_y >= 0.0 else 41.0, _world.target_z
	)
	var click_screen: Vector2 = _world.camera.unproject_position(click_world)
	var pick_click := InputEventMouseButton.new()
	pick_click.button_index = MOUSE_BUTTON_LEFT
	pick_click.pressed = true
	pick_click.position = click_screen
	_world._unhandled_input(pick_click)
	var picked_cell: Vector2 = panel.target_cell()
	_check_location(not panel.is_picking_location(), "pick.committed")
	_check_location(
		panel._modal.visible and not panel.pick_banner_visible()
		and panel.mouse_filter == Control.MOUSE_FILTER_STOP,
		"pick.modal_restore"
	)
	_check_location(panel.focused_action_id() == "pick_location", "pick.focus_restore")
	_check_location(not panel.location_is_city_centre(), "pick.custom")
	_check_location(
		picked_cell != Vector2.ZERO
		and absf(picked_cell.x - _world.target_x) <= 6.0
		and absf(picked_cell.y - _world.target_z) <= 6.0,
		"pick.cell_valid"
	)
	_check_location(
		panel.location_text() == "Target: X %s, Z %s" % [
			str(roundi(picked_cell.x)), str(roundi(picked_cell.y)),
		],
		"pick.label_xy"
	)
	_check_location(
		panel.last_announcement_kind() == "location_pick"
		and panel.last_announcement().contains(
			"X %s, Z %s" % [str(roundi(picked_cell.x)), str(roundi(picked_cell.y))]
		),
		"pick.announce"
	)
	_smoke_key(KEY_SPACE)
	_check_location(panel.is_picking_location(), "pick.cancel_arm")
	_smoke_key(KEY_ESCAPE)
	_check_location(
		not panel.is_picking_location()
		and panel.focused_action_id() == "pick_location",
		"pick.cancel_focus"
	)
	_check_location(
		panel.target_cell().is_equal_approx(picked_cell)
		and not panel.location_is_city_centre()
		and panel.last_announcement_kind() == "location_pick_cancel",
		"pick.cancel_keeps_target"
	)
	var festival_balance := float(_world.core.economy_state().get("balance", 0.0))
	_check(panel.focus_action("schedule:festival"), "keyboard.focus_festival")
	_smoke_key(KEY_ENTER)
	var after_festival := float(_world.core.economy_state().get("balance", 0.0))
	_check(absf((festival_balance - after_festival) - 2500.0) < 0.01, "keyboard.charge")
	var festival_rows: Array = panel.rows_for("upcoming")
	_check(festival_rows.size() == 1, "keyboard.festival_row")
	var festival_row: Dictionary = festival_rows[0] if not festival_rows.is_empty() else {}
	var festival_id := int(festival_row.get("id", -1))
	_check(str(festival_row.get("kind", "")) == "festival", "keyboard.festival_kind")
	_check(int(festival_row.get("start_day", -1)) == 1, "keyboard.festival_day")
	_check(absf(float(festival_row.get("cost", 0.0)) - 2500.0) < 0.01, "keyboard.festival_cost")
	var festival_cached: Array = _world.events_state_cache.get("upcoming", [])
	var festival_event: Dictionary = festival_cached[0] if not festival_cached.is_empty() else {}
	_check_location(
		absf(float(festival_event.get("x", 0.0)) - picked_cell.x) < 0.01
		and absf(float(festival_event.get("z", 0.0)) - picked_cell.y) < 0.01,
		"schedule.picked_cell"
	)
	var dashboard_before: bool = _world.dashboard_visible
	var photo_before: bool = _world.photo_mode.is_active()
	_smoke_key(KEY_F1)
	_smoke_key(KEY_P)
	_check(_world.dashboard_visible == dashboard_before, "modal.swallow_f1")
	_check(_world.photo_mode.is_active() == photo_before, "modal.swallow_p")
	_smoke_key(KEY_ESCAPE)
	_check(not panel.is_open(), "keyboard.esc_close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "keyboard.no_pause")
	owner = _world.get_viewport().gui_get_focus_owner()
	_check(owner == _world._build_pad, "keyboard.focus_return")

	# --- save/load persistence and 1 Hz refresh -----------------------------
	var saved_state: Dictionary = _world.events_state_cache.duplicate(true)
	var saved_checksum := str(saved_state.get("checksum", ""))
	var saved_balance := float(_world.core.economy_state().get("balance", 0.0))
	_check(_world._save_world(false), "persist.save")
	var saved_text := FileAccess.get_file_as_string(_world.save_path)
	_check(
		saved_text.contains("\"events\"")
		and saved_text.contains("festival")
		and not saved_text.contains("event_location"),
		"persist.file"
	)
	_world._on_events_cancel_requested(festival_id)
	_check(_world.events_state_cache.get("upcoming", []).is_empty(), "persist.preload_cancelled")
	_check(_world._load_world(), "persist.load")
	_world._update_hud()
	var loaded_state: Dictionary = _world.events_state_cache
	var loaded_rows: Array = loaded_state.get("upcoming", [])
	_check(loaded_rows.size() == 1, "persist.upcoming")
	var loaded_row: Dictionary = loaded_rows[0] if not loaded_rows.is_empty() else {}
	_check(str(loaded_row.get("kind", "")) == "festival", "persist.kind")
	_check(int(loaded_row.get("id", -1)) == festival_id, "persist.id")
	_check(int(loaded_row.get("start_day", -1)) == 1, "persist.day")
	_check_location(
		absf(float(loaded_row.get("x", 0.0)) - picked_cell.x) < 0.01
		and absf(float(loaded_row.get("z", 0.0)) - picked_cell.y) < 0.01,
		"persist.cell"
	)
	_check(str(loaded_state.get("checksum", "")) == saved_checksum, "persist.checksum")
	_check(absf(float(_world.core.economy_state().get("balance", 0.0)) - saved_balance) < 0.01, "persist.balance")
	_world.events_state_cache = {}
	_world.events_refresh_accum = 0.0
	_world._process(1.01)
	_check(bool(_world.events_state_cache.get("open", false)), "refresh.1hz")
	_check(int(_world.events_state_cache.get("event_count", 0)) == 1, "refresh.count")

	# --- ticks: active HUD line, start toast, delta announcement, completion -
	_smoke_key(KEY_E, true)
	_check(panel.is_open(), "tick.open")
	_world.campaign_toast.visible = false
	_world.campaign_toast_remaining = 0.0
	_world._advance_construction(DAY_SECONDS)
	var hud_line: String = _world.events_hud_line()
	_check(hud_line.contains("Events:") and hud_line.contains("Festival"), "active.hud")
	_check(_world.status_label.text.contains(hud_line), "active.hud_visible")
	_check(_world.campaign_toast.visible, "active.start_toast_visible")
	_check(
		_world.campaign_toast.text.contains("Event started: Festival")
		and _world.campaign_toast.text.contains("days 1–3"),
		"active.start_toast"
	)
	var active_rows: Array = panel.rows_for("active")
	_check(active_rows.size() == 1, "active.row")
	var active_row: Dictionary = active_rows[0] if not active_rows.is_empty() else {}
	_check(str(active_row.get("status", "")) == "active", "active.status")
	_check(
		str(active_row.get("text", "")).contains("Festival")
		and str(active_row.get("text", "")).contains("Active")
		and str(active_row.get("text", "")).contains("2,500"),
		"active.row_text"
	)
	_check(not panel.action_ids().has("cancel:%d" % festival_id), "active.no_cancel")

	var announce_before := int(panel.announce_count())
	_world._advance_construction(DAY_SECONDS)
	var tick_announcement: String = panel.last_announcement()
	_check(int(panel.announce_count()) > announce_before, "tick.announced")
	_check(panel.last_announcement_kind() == "tick", "tick.announce_kind")
	_check(
		tick_announcement.contains("Event day 2")
		and tick_announcement.contains("+0.15")
		and tick_announcement.contains("happiness"),
		"tick.happiness_delta"
	)
	_check(_world.events_hud_line().contains("Festival"), "tick.still_active")

	_world._advance_construction(DAY_SECONDS)
	_check(panel.rows_for("active").size() == 1, "tick.day3_active")
	_check(_world.campaign_toast.text.contains("Event started: Festival"), "tick.no_early_finish")
	_world._advance_construction(DAY_SECONDS)
	_check(_world.campaign_toast.visible, "finish.toast_visible")
	_check(_world.campaign_toast.text == "Event finished: Festival", "finish.toast")
	_check(not _world.events_hud_line().contains("Festival"), "finish.hud_cleared")
	_check(_world.events_hud_line() == "Events: none", "finish.hud_none")
	var completed_rows: Array = panel.rows_for("completed")
	_check(completed_rows.size() == 1, "finish.completed_row")
	var completed_row: Dictionary = completed_rows[0] if not completed_rows.is_empty() else {}
	_check(
		str(completed_row.get("text", "")).contains("Festival")
		and str(completed_row.get("text", "")).contains("Completed")
		and str(completed_row.get("text", "")).contains("2,500"),
		"finish.completed_text"
	)
	_check(panel.summary_text().contains("1 completed"), "finish.summary")
	_check(int(_world.events_snapshot().get("completed", []).size()) == 1, "finish.history")

	# --- photo mode hides the panel and buttons; exit restores --------------
	_smoke_key(KEY_ESCAPE)
	_check(not panel.is_open(), "photo.panel_closed")
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(not panel.visible, "photo.hidden")
	_check(_world._exit_photo_mode(), "photo.exit")
	_check(panel.visible, "photo.restored")

	_report()


func _ensure_city() -> bool:
	var road_ok: bool = bool(_world._add_road(180, 125, 200, 125).get("ok", false))
	if not _check(road_ok, "city.road"):
		return false
	if not _check(_world._refresh_starter_order(), "city.starter_order"):
		return false
	var cottage_index: int = _world.starter_ids.find("base:cottage")
	if not _check(cottage_index >= 0 and _world._select_starter(cottage_index, false), "city.cottage_select"):
		return false
	_world.target_x = FIXTURE_X
	_world.target_z = FIXTURE_Z
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if not _check(_world.preview_valid and _world._place_at_target(), "city.first_place"):
		return false
	_world._advance_construction(1000.0)
	var second_placed := false
	for cell in [Vector2i(181, 139), Vector2i(155, 125), Vector2i(169, 111), Vector2i(183, 153)]:
		_world.target_x = float(cell.x)
		_world.target_z = float(cell.y)
		_world.rotation_deg = 0
		_world._refresh_preview(true)
		if _world.preview_valid and _world._place_at_target():
			second_placed = true
			break
	if not _check(second_placed, "city.second_place"):
		return false
	_world._advance_construction(1000.0)
	for _step in 12:
		if int(_world.core.city_summary().get("population", 0)) >= 6:
			break
		_world.core.population_tick(_world.SEED, 120.0)
	return true


func _smoke_key(code: int, ctrl: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	_world._unhandled_input(event)


func _pad(world, button: int) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	world._input(event)


func _report() -> void:
	if _failures.is_empty():
		print(
			"EVENTS_PANEL status=ok checks=%d schedule=1 cancel=1 active=1 pad=1 persist=1 i18n=1"
			% _checks
		)
		print(
			"EVENT_LOCATION status=ok checks=%d default=1 pick=1 cancel=1 focus=1 invalid=1 i18n=1"
			% _location_checks
		)
		get_tree().quit(0)
		return
	push_error("Events panel smoke failed: " + ", ".join(_failures))
	print("EVENTS_PANEL status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	var loc_failures := _location_failures if not _location_failures.is_empty() else _failures
	print("EVENT_LOCATION status=error checks=%d failures=%s" % [
		_location_checks, ",".join(loc_failures),
	])
	get_tree().quit(1)
