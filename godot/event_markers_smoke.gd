extends Node

## Headless contract for in-world city event markers and the HUD countdown.
##
## Boots the real `world_placement.tscn`, schedules a Market and a Festival at
## two distinct cells through the bridge, then drives the real refresh/tick
## paths:
##   - upcoming markers appear at the payload cells with pole/banner/beacon and
##     distinct Festival/Market/Fair colors;
##   - the HUD countdown names the next event and matches the calendar day;
##   - EN/DE countdown text, HUD line, and zero-alpha polite a11y proxy differ;
##   - tick to active updates marker status and countdown ("N days left");
##   - completion past the end removes the marker and clears the countdown;
##   - save/load rebuilds markers from `events_state()`;
##   - Reduced motion pins the pulse, while motion pulses the beacon;
##   - opening/closing the events panel with keys and pad leaves markers intact;
##   - photo mode hides and restores the dedicated marker parent.
##
## Run with `--headless`; prints exactly:
##   EVENT_MARKERS status=ok checks=<n> upcoming=1 active=1 countdown=1 clear=1 persist=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")

const MARKET_CELL := Vector2(160.0, 125.0)
const FESTIVAL_CELL := Vector2(180.0, 125.0)
const DAY_SECONDS := 60.0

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
	if not _check(_world.event_markers != null, "setup.markers"):
		return _report()
	if not _check(_world.events_countdown_a11y != null, "setup.a11y"):
		return _report()
	if not _check(_world.event_markers_root != null, "setup.parent"):
		return _report()
	_check(_world.event_markers.marker_count() == 0, "setup.empty_markers")
	_check(_world.events_countdown_line() == "Next event: none", "setup.countdown_none")
	_check(_world.status_label.text.contains("Next event: none"), "setup.hud_none")

	# --- schedule Market and Festival at distinct cells via the bridge -------
	var market: Dictionary = _world.core.event_schedule_at(
		_world.SEED, "market", MARKET_CELL.x, MARKET_CELL.y
	)
	if not _check(bool(market.get("ok", false)), "schedule.market"):
		return _report()
	var festival: Dictionary = _world.core.event_schedule_at(
		_world.SEED, "festival", FESTIVAL_CELL.x, FESTIVAL_CELL.y
	)
	if not _check(bool(festival.get("ok", false)), "schedule.festival"):
		return _report()
	_world._refresh_events_state()
	_world._update_hud()

	var upcoming: Array = _world.events_state_cache.get("upcoming", [])
	_check(upcoming.size() == 2, "schedule.count")
	var market_row: Dictionary = _row_for_kind(upcoming, "market")
	var festival_row: Dictionary = _row_for_kind(upcoming, "festival")
	_check(not market_row.is_empty() and not festival_row.is_empty(), "schedule.rows")
	var market_id := int(market_row.get("id", -1))
	var festival_id := int(festival_row.get("id", -1))
	_check(market_id >= 0 and festival_id >= 0 and market_id != festival_id, "schedule.ids")

	# --- markers appear at the payload cells with distinct kinds ------------
	_check(_world.event_markers.marker_count() == 2, "markers.count")
	var states: Array = _world.event_markers.marker_state()
	_check(states.size() == 2, "markers.state_count")
	var market_state: Dictionary = _state_for_kind(states, "market")
	var festival_state: Dictionary = _state_for_kind(states, "festival")
	_check(str(market_state.get("status", "")) == "upcoming", "markers.market_status")
	_check(str(festival_state.get("status", "")) == "upcoming", "markers.festival_status")
	_check((market_state.get("cell", Vector2.ZERO) as Vector2).is_equal_approx(MARKET_CELL), "markers.market_cell")
	_check((festival_state.get("cell", Vector2.ZERO) as Vector2).is_equal_approx(FESTIVAL_CELL), "markers.festival_cell")
	_check(
		int(market_state.get("start_day", -1)) == 1
		and int(festival_state.get("start_day", -1)) == 2,
		"markers.start_days"
	)
	var market_color: Color = market_state.get("color", Color.BLACK)
	var festival_color: Color = festival_state.get("color", Color.BLACK)
	var fair_color: Color = _world.event_markers.kind_color("fair")
	_check(market_color != festival_color and market_color != fair_color and festival_color != fair_color, "markers.colors")
	var market_node: Node3D = _world.event_markers.get_node_or_null("EventMarker%d" % market_id)
	var festival_node: Node3D = _world.event_markers.get_node_or_null("EventMarker%d" % festival_id)
	_check(market_node != null and festival_node != null, "markers.nodes")
	if market_node != null:
		_check(
			absf(market_node.position.x - MARKET_CELL.x) < 0.001
			and absf(market_node.position.z - MARKET_CELL.y) < 0.001
			and market_node.position.y >= float(_world.core.world_height_at(
				_world.SEED, MARKET_CELL.x, MARKET_CELL.y
			)) - 0.001,
			"markers.market_position"
		)
		_check(
			market_node.get_node_or_null("Pole") is MeshInstance3D
			and market_node.get_node_or_null("Banner") is MeshInstance3D
			and market_node.get_node_or_null("Beacon") is MeshInstance3D,
			"markers.parts"
		)
		var banner := market_node.get_node_or_null("Banner") as MeshInstance3D
		_check(
			banner != null
			and banner.material_override is StandardMaterial3D
			and (banner.material_override as StandardMaterial3D).albedo_color == market_color,
			"markers.banner_color"
		)
	if festival_node != null:
		_check(
			absf(festival_node.position.x - FESTIVAL_CELL.x) < 0.001
			and absf(festival_node.position.z - FESTIVAL_CELL.y) < 0.001,
			"markers.festival_position"
		)

	# --- countdown HUD line, snapshot, and polite a11y proxy ----------------
	var en_line: String = _world.events_countdown_line()
	_check(en_line == "Next event: Market in 1 day", "countdown.upcoming_en")
	_check(_world.status_label.text.contains(en_line), "countdown.hud_en")
	_check(str(_world.events_snapshot().get("countdown", "")) == en_line, "countdown.snapshot")
	_check((_world.events_snapshot().get("markers", []) as Array).size() == 2, "countdown.snapshot_markers")
	var a11y: Label = _world.events_countdown_a11y
	_check(
		a11y.modulate.a == 0.0
		and a11y.custom_minimum_size == Vector2(1.0, 1.0)
		and a11y.mouse_filter == Control.MOUSE_FILTER_IGNORE
		and a11y.focus_mode == Control.FOCUS_NONE
		and a11y.accessibility_live == 1,
		"countdown.a11y_proxy"
	)
	_check(a11y.accessibility_name == "Event countdown", "countdown.a11y_name")
	_check(a11y.accessibility_description == en_line, "countdown.a11y_desc")
	_check(a11y.accessibility_description.length() <= 160, "countdown.a11y_bounded")

	# --- EN/DE labels differ and never leak raw keys ------------------------
	_world.i18n.set_locale("de")
	_world._update_hud()
	var de_line: String = _world.events_countdown_line()
	_check(de_line != en_line and de_line.contains("Markt") and de_line.contains("1 Tag"), "i18n.upcoming_de")
	_check(_world.status_label.text.contains(de_line), "i18n.hud_de")
	_check(a11y.accessibility_name != "Event countdown", "i18n.a11y_name_de")
	_check(a11y.accessibility_description == de_line, "i18n.a11y_desc_de")
	_check(not de_line.contains("!base.ui.") and not _world.status_label.text.contains("!base.ui."), "i18n.no_raw")
	_world.i18n.set_locale("en")
	_world._update_hud()
	_check(_world.events_countdown_line() == en_line, "i18n.restore")

	# --- Reduced motion pins the beacon pulse; motion pulses it -------------
	MenuSettings.apply_reduced_motion(true)
	_world._tick_event_markers(0.25)
	_check(_world.event_markers.pulse_value == 0.0, "motion.reduced_value")
	_check(_world.event_markers.pulse_phase == 0.0, "motion.reduced_phase")
	var reduced_states: Array = _world.event_markers.marker_state()
	_check(
		not reduced_states.is_empty()
		and is_equal_approx(float((reduced_states[0] as Dictionary).get("beacon_scale", 0.0)), 1.0),
		"motion.reduced_scale"
	)
	MenuSettings.apply_reduced_motion(false)
	_world._tick_event_markers(0.25)
	var phase_a: float = _world.event_markers.pulse_phase
	var pulse_a: float = _world.event_markers.pulse_value
	_check(phase_a > 0.0 and not is_zero_approx(pulse_a), "motion.pulse_phase")
	_world._tick_event_markers(0.25)
	_check(_world.event_markers.pulse_phase > phase_a, "motion.pulse_advances")
	var pulse_states: Array = _world.event_markers.marker_state()
	_check(
		not pulse_states.is_empty()
		and not is_equal_approx(float((pulse_states[0] as Dictionary).get("beacon_scale", 1.0)), 1.0),
		"motion.pulse_scale"
	)
	MenuSettings.apply_reduced_motion(true)
	_world._tick_event_markers(0.25)
	_check(_world.event_markers.pulse_value == 0.0 and _world.event_markers.pulse_phase == 0.0, "motion.pulse_reset")
	MenuSettings.apply_reduced_motion(false)

	# --- keys/pad and photo mode do not break the markers -------------------
	_smoke_key(KEY_E, true)
	_check(_world.events_panel != null and _world.events_panel.is_open(), "pad.panel_open")
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_pad(_world, JOY_BUTTON_DPAD_UP)
	_pad(_world, JOY_BUTTON_B)
	_check(_world.events_panel != null and not _world.events_panel.is_open(), "pad.panel_closed")
	_check(_world.event_markers.marker_count() == 2, "pad.markers_intact")
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(not _world.event_markers_root.visible, "photo.hidden")
	_check(_world._exit_photo_mode(), "photo.exit")
	_check(_world.event_markers_root.visible, "photo.restored")
	_check(_world.event_markers.marker_count() == 2, "photo.markers_intact")

	# --- save/load rebuilds markers from events_state() ---------------------
	_check(_ensure_world(), "persist.world_ready")
	_check(_world._save_world(false), "persist.save")
	var saved_text := FileAccess.get_file_as_string(_world.save_path)
	_check(saved_text.contains("\"events\"") and saved_text.contains("market"), "persist.file")
	_world.event_markers.clear()
	_check(_world.event_markers.marker_count() == 0, "persist.cleared")
	_world.events_state_cache = {}
	_check(_world._load_world(), "persist.load")
	_check(_world.event_markers.marker_count() == 2, "persist.marker_count")
	var loaded_states: Array = _world.event_markers.marker_state()
	var loaded_market: Dictionary = _state_for_kind(loaded_states, "market")
	var loaded_festival: Dictionary = _state_for_kind(loaded_states, "festival")
	_check(
		(loaded_market.get("cell", Vector2.ZERO) as Vector2).is_equal_approx(MARKET_CELL)
		and (loaded_festival.get("cell", Vector2.ZERO) as Vector2).is_equal_approx(FESTIVAL_CELL),
		"persist.cells"
	)
	_check(
		int(loaded_market.get("id", -1)) == market_id
		and int(loaded_festival.get("id", -1)) == festival_id,
		"persist.ids"
	)
	_check(_world.events_countdown_line() == en_line, "persist.countdown")
	_world._update_hud()

	# --- ticks: active countdown/status, completion clears markers ----------
	_world._advance_construction(DAY_SECONDS)
	var active_line: String = _world.events_countdown_line()
	_check(active_line == "Active event: Market · 2 days left", "active.countdown_day1")
	_check(_world.status_label.text.contains(active_line), "active.hud_visible")
	_check(_world.events_countdown_a11y.accessibility_description == active_line, "active.a11y")
	var active_states: Array = _world.event_markers.marker_state()
	_check(str(_state_for_kind(active_states, "market").get("status", "")) == "active", "active.market_status")
	_check(str(_state_for_kind(active_states, "festival").get("status", "")) == "upcoming", "active.festival_status")

	_world._advance_construction(DAY_SECONDS)
	_check(_world.events_countdown_line() == "Active event: Market · 1 day left", "active.countdown_day2")
	_check(_world.status_label.text.contains("1 day left"), "active.hud_day2")

	_world._advance_construction(DAY_SECONDS)
	_check(_world.event_markers.marker_count() == 1, "clear.market_removed")
	_check(
		_world.event_markers.get_node_or_null("EventMarker%d" % market_id) == null,
		"clear.market_node_gone"
	)
	_check(
		_world.event_markers.get_node_or_null("EventMarker%d" % festival_id) != null,
		"clear.festival_stays"
	)
	var day3_states: Array = _world.event_markers.marker_state()
	_check(str(_state_for_kind(day3_states, "festival").get("status", "")) == "active", "clear.festival_active")
	_check(_world.events_countdown_line() == "Active event: Festival · 2 days left", "clear.countdown_day3")

	for _step in 3:
		_world._advance_construction(DAY_SECONDS)
	_check(_world.event_markers.marker_count() == 0, "clear.all_removed")
	_check(_world.events_countdown_line() == "Next event: none", "clear.countdown_none")
	_check(_world.status_label.text.contains("Next event: none"), "clear.hud_none")
	_check(
		str(_world.events_snapshot().get("countdown", "")) == "Next event: none"
		and (_world.events_snapshot().get("markers", []) as Array).is_empty(),
		"clear.snapshot"
	)
	_world.i18n.set_locale("de")
	_world._update_hud()
	_check(_world.events_countdown_line() == "Nächstes Event: keines", "i18n.none_de")
	_world.i18n.set_locale("en")
	_world._update_hud()

	_report()


func _ensure_world() -> bool:
	if not bool(_world._add_road(180, 125, 200, 125).get("ok", false)):
		return false
	if not _world._refresh_starter_order():
		return false
	var cottage_index: int = _world.starter_ids.find("base:cottage")
	if cottage_index < 0 or not _world._select_starter(cottage_index, false):
		return false
	_world.target_x = 169.0
	_world.target_z = 125.0
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	return _world.preview_valid and _world._place_at_target()


func _row_for_kind(rows: Array, kind: String) -> Dictionary:
	for row in rows:
		if row is Dictionary and str((row as Dictionary).get("kind", "")) == kind:
			return row
	return {}


func _state_for_kind(states: Array, kind: String) -> Dictionary:
	for state in states:
		if state is Dictionary and str((state as Dictionary).get("kind", "")) == kind:
			return state
	return {}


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
			"EVENT_MARKERS status=ok checks=%d upcoming=1 active=1 countdown=1 clear=1 persist=1 pad=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Event markers smoke failed: " + ", ".join(_failures))
	print("EVENT_MARKERS status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
