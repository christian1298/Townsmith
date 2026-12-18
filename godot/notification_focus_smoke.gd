extends Node3D

## Headless contract for expanded notification camera-focus anchors
## (docs/02, docs/17, docs/57, docs/100 B-126/B-129, docs/102).
##
## Boots the real world scene and drives the real emitters, toast sink, pause
## overlay, and Mayor-camera focus path:
##   target  - event start/finish (cell), settlement land-value drop, service
##             staffing warning (site placement), full-landfill warning,
##             repair/upgrade (building id), road tier (road centre), zone
##             growth result, and first-hour Show me target all carry anchors
##   missing - malformed/stale ids and missing centres drop to a targetless row
##             instead of guessing a position
##   global  - achievement, milestone, age transition, aggregate city/outside
##             land value, hygiene-only waste, and batch/global notices stay
##             targetless with honest non-actionable rows
##   pad     - D-pad moves to an anchored row; Enter/A activate it; Esc/B close
##             only the panel; focus returns to the gameplay build strip
##   readonly- emitters, panel open, activations, refusals, and close leave
##             every core checksum unchanged
##   i18n    - EN/DE row action/reason copy differs with no raw keys; photo
##             mode refuses focus without moving the camera
##
## Run with `--headless`; prints exactly:
##   NOTIFICATION_FOCUS status=ok checks=<n> target=1 missing=1 global=1 pad=1 readonly=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const ToastCenter = preload("res://toast_center.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const SPOT_STEP := 8.0
const SPOT_RINGS := 12
const AWAY_POSITION := Vector3(620.0, 0.0, 620.0)
const MAX_EASE_FRAMES := 900
const EVENT_X := 180.25
const EVENT_Z := 140.5
const EVENT_CELL := Vector2i(180, 140)
const SETTLEMENT_CELL := Vector2i(185, 145)
const WASTE_CELL := Vector2i(190, 150)

var _world
var _menu
var _center
var _checks := 0
var _failures: PackedStringArray = []
var _road_id := -1
var _road_center := PackedFloat32Array()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	MenuSettings.apply_reduced_motion(false)
	MenuSettings.apply_notification_prefs(MenuSettings.DEFAULT_NOTIFICATION_PREFS)
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_menu = _world.pause_menu
	_center = _world.toast_center
	_world.i18n.set_locale("en")
	_world.i18n.set_override_table({})
	_menu._apply_labels()
	if not _check(_menu != null and _center != null, "setup.world"):
		_report()
		return
	_world.reset_notification_history()
	_world.mayor_camera.focus(AWAY_POSITION, 80.0)

	if not _build_city_fixture():
		_report()
		return
	var workshop_id := _first_job_id()
	var workshop: Dictionary = _placement_for(workshop_id)
	if not _check(workshop_id >= 0 and not workshop.is_empty(), "setup.workshop"):
		_report()
		return

	# --- event cell anchors (started and finished) --------------------------
	var scheduled: Dictionary = _world.core.event_schedule_at(
		SEED, "market", EVENT_X, EVENT_Z
	)
	if not _check(bool(scheduled.get("ok", false)), "event.schedule"):
		_report()
		return
	_world._apply_events_state(_world.core.events_state())
	_world._game_seconds = 20.0
	_world._tick_events_day()
	var event_started := _check_focus("event.started", EVENT_CELL, "event_started")
	_check(event_started, "target.event_started")
	var event_finished := false
	for _step in 8:
		_world._game_seconds += 1.0
		_world._tick_events_day()
		var current: Dictionary = _world.last_notification_focus()
		if str(current.get("source", "")) == "event_finished":
			event_finished = _check_focus(
				"event.finished", EVENT_CELL, "event_finished"
			)
			break
	_check(event_finished, "target.event_finished")
	_check(_missing_focus(
		_world._event_row_toast_focus({"x": INF, "z": 0.0}),
		_world._event_row_toast_focus({}),
		_world._event_row_toast_focus({"x": 1.0}),
	), "missing.event_row")

	# --- settlement centre land-value drop ---------------------------------
	_world._land_value_settlements = [{
		"id": 7,
		"name": "Focus Hamlet",
		"center": PackedInt32Array([SETTLEMENT_CELL.x, SETTLEMENT_CELL.y]),
		"radius": 25.0,
	}]
	_world._land_value_band_last = {"s7": "fair"}
	_world._land_value_band_announced.clear()
	_world._game_seconds += 1.0
	_world._land_value_apply_bands({
		"rows": [{
			"key": "s7", "settlement_id": 7, "name": "Focus Hamlet",
			"band": "low", "name_key": "",
		}],
	})
	var land_focus := _check_focus(
		"land_value.settlement", SETTLEMENT_CELL, "land_value_drop"
	)
	_check(land_focus, "target.land_value")
	var land_last: Dictionary = _world.last_notification_focus()
	_check(
		is_equal_approx(float((land_last.get("focus", {}) as Dictionary).get("radius", -1.0)), 25.0),
		"target.land_value_radius"
	)
	# City-wide, outside-settlements, and stale settlement id stay targetless.
	_world._land_value_band_last = {"city": "fair", "outside": "fair"}
	_world._game_seconds += 1.0
	_world._land_value_apply_bands({
		"rows": [
			{"key": "city", "settlement_id": -1, "name": "", "band": "low",
				"name_key": "base.ui.land_value.city"},
			{"key": "outside", "settlement_id": -1, "name": "", "band": "low",
				"name_key": "base.ui.land_value.outside"},
		],
	})
	_check(_last_is_targetless("global.land_value_city"), "global.land_value")
	_world._land_value_band_last = {"s99": "fair"}
	_world._game_seconds += 1.0
	_world._land_value_apply_bands({
		"rows": [{
			"key": "s99", "settlement_id": 99, "name": "", "band": "low",
			"name_key": "base.ui.land_value.settlement_fallback",
		}],
	})
	_check(_last_is_targetless("missing.land_value_settlement"), "missing.land_value")
	_check(_missing_focus(
		_world._land_value_row_toast_focus({"settlement_id": 99}),
		_world._land_value_row_toast_focus({"settlement_id": -1}),
	), "missing.land_value_row")

	# --- service staffing site placement ------------------------------------
	var staff_state := {
		"ok": true, "available": true, "population": 12,
		"kinds": [{"kind": "clinic", "status": "short", "operational": 1}],
		"sites": [{
			"placement_id": workshop_id, "kind": "clinic",
			"operational": true, "status": "short",
		}],
	}
	_world._service_staffing_warning_key = ""
	_world._game_seconds += 1.0
	_world._maybe_warn_service_staffing(staff_state)
	_check(
		_check_placement_focus(
			"service_staffing", workshop, "service_staffing"
		),
		"target.service_staffing"
	)
	staff_state["sites"] = [{
		"placement_id": 999999, "kind": "clinic",
		"operational": true, "status": "empty",
	}]
	_world._service_staffing_warning_key = ""
	_world._game_seconds += 1.0
	_world._maybe_warn_service_staffing(staff_state)
	_check(
		_last_is_targetless("missing.service_site"),
		"missing.service_staffing"
	)

	# --- full landfill site (hygiene-only stays targetless) ----------------
	var waste_state := _waste_fixture(true)
	_world.demand_panel.set_waste_state(waste_state)
	_world._waste_warning_last = ""
	_world._game_seconds += 1.0
	_check(_world._maybe_warn_waste_state(waste_state), "waste.emitted")
	_check(_check_focus("waste.full", WASTE_CELL, "waste_warning"), "target.waste")
	var waste_hygiene := _waste_fixture(false)
	_world.demand_panel.set_waste_state(waste_hygiene)
	_world._waste_warning_last = ""
	_world._game_seconds += 1.0
	_check(_world._maybe_warn_waste_state(waste_hygiene), "waste.hygiene_emitted")
	_check(_last_is_targetless("global.waste_hygiene"), "global.waste_hygiene")
	var waste_missing := _waste_fixture(true)
	waste_missing["sites"] = []
	_world.demand_panel.set_waste_state(waste_missing)
	_world._waste_warning_last = ""
	_world._game_seconds += 1.0
	_check(_world._maybe_warn_waste_state(waste_missing), "waste.missing_emitted")
	_check(_last_is_targetless("missing.waste_site"), "missing.waste")

	# --- repair/upgrade building id -----------------------------------------
	_world._game_seconds += 1.0
	_world._on_building_repair_requested(workshop_id)
	_check(
		_check_placement_focus("repair", workshop, "building_repair"),
		"target.repair"
	)
	_world._game_seconds += 1.0
	_world._on_building_repair_requested(999999)
	_check(_last_is_targetless("missing.repair"), "missing.repair")
	_world._game_seconds += 1.0
	_world._on_building_upgrade_requested(workshop_id, 0)
	_check(
		_check_placement_focus("upgrade", workshop, "building_upgrade"),
		"target.upgrade"
	)
	_world._game_seconds += 1.0
	_world._on_building_upgrade_requested(999999, 1)
	_check(_last_is_targetless("missing.upgrade"), "missing.upgrade")

	# --- road/tile centre ---------------------------------------------------
	var road_before := _road_segment(_road_id)
	_world._game_seconds += 1.0
	_world._change_road_tier(_road_id, "not_a_tier")
	var road_focus: Dictionary = _world.last_notification_focus()
	var road_ok := _check(
		str(road_focus.get("source", "")) == "road_tier", "road.source"
	)
	var road_f: Dictionary = road_focus.get("focus", {})
	road_ok = _check(
		road_f is Dictionary and not (road_f as Dictionary).is_empty(),
		"road.focus"
	) and road_ok
	if road_ok:
		var expected_road_cell := Vector2i(
			floori(float(_road_center[0])), floori(float(_road_center[1]))
		)
		road_ok = _check(
			ToastCenter.focus_cell(road_focus) == expected_road_cell,
			"road.cell"
		) and road_ok
	_check(road_ok, "target.road")
	_world._game_seconds += 1.0
	_world._change_road_tier(999999, "paved")
	_check(_last_is_targetless("missing.road"), "missing.road")
	_check(_missing_focus(
		_world._road_toast_focus({}),
		_world._road_toast_focus({"center": PackedFloat32Array()}),
	), "missing.road_row")
	_check(_road_segment(_road_id).size() == road_before.size(), "road.unchanged")

	# --- zone growth success carries the new placement anchor ---------------
	var plan: Dictionary = _world.core.zone_growth_plan(SEED)
	var raw_candidate = plan.get("candidate", null)
	if _check(
		bool(plan.get("can_grow", false)) and raw_candidate is Dictionary,
		"zone.ready"
	):
		var candidate: Dictionary = (raw_candidate as Dictionary).duplicate(true)
		var placement_count_before: int = int(
			_world.core.world_placement_count()
		)
		_world._game_seconds += 1.0
		_world._on_zone_growth_requested(candidate)
		var growth_focus: Dictionary = _world.last_notification_focus()
		var growth_ok := _check(
			str(growth_focus.get("source", "")) == "zone_growth",
			"zone.source"
		)
		var growth_raw = growth_focus.get("focus", {})
		growth_ok = _check(
			growth_raw is Dictionary and not (growth_raw as Dictionary).is_empty(),
			"zone.focus"
		) and growth_ok
		growth_ok = _check(
			int(_world.core.world_placement_count()) == placement_count_before + 1,
			"zone.placed"
		) and growth_ok
		if growth_raw is Dictionary and not (growth_raw as Dictionary).is_empty():
			var expected_growth_cell := Vector2i(
				floori(float(candidate.get("center_x", 0.0))),
				floori(float(candidate.get("center_z", 0.0)))
			)
			growth_ok = _check(
				ToastCenter.focus_cell(growth_focus) == expected_growth_cell,
				"zone.cell"
			) and growth_ok
		_check(growth_ok, "target.zone_growth")
		# No second ready cell: stale request fails without inventing a target.
		_world._game_seconds += 1.0
		_world._on_zone_growth_requested(candidate)
		_check(_last_is_targetless("missing.zone_growth"), "missing.zone_growth")
	_check(_missing_focus(
		_world._zone_candidate_toast_focus({}),
		_world._zone_candidate_toast_focus({"center_x": INF, "center_z": 0.0}),
	), "missing.zone_candidate")

	# --- first-hour Show me targets -----------------------------------------
	_world._game_seconds += 1.0
	_world._on_first_hour_show_me("water")
	var show_focus: Dictionary = _world.last_notification_focus()
	var show_ok := _check(
		str(show_focus.get("source", "")) == "first_hour_show", "show.source"
	)
	var show_raw = show_focus.get("focus", {})
	show_ok = _check(
		show_raw is Dictionary and not (show_raw as Dictionary).is_empty(),
		"show.focus"
	) and show_ok
	if show_raw is Dictionary and not (show_raw as Dictionary).is_empty():
		var selected: Dictionary = _placement_for(_world.selected_id)
		if not selected.is_empty():
			var sc: PackedFloat32Array = selected.get("center", PackedFloat32Array())
			if sc.size() == 3:
				show_ok = _check(
					ToastCenter.focus_cell(show_focus)
						== Vector2i(floori(sc[0]), floori(sc[2])),
					"show.cell"
				) and show_ok
	_check(show_ok, "target.first_hour_show")
	if _world.building_detail != null:
		_world.building_detail.close()

	# --- global/non-spatial notices stay targetless -------------------------
	_world._game_seconds += 1.0
	_world._announce_age_transition(1)
	_check(_last_is_targetless("global.age_transition"), "global.age")
	_world._milestones_announced.clear()
	_world._game_seconds += 1.0
	_world.apply_milestones_state({
		"milestones": [{
			"id": "focus_m1", "claimed": true,
			"name_key": "base.ui.milestone.unknown", "reward": 100.0,
		}],
	})
	_check(_last_is_targetless("global.milestone"), "global.milestone")
	_world._achievements_seen.clear()
	_world._game_seconds += 1.0
	_world.apply_achievements_state({
		"rows": [{
			"id": "focus_a1", "earned": true, "claimed": false,
			"name": "base.ui.achievement.focus_probe", "progress": 1, "target": 1,
		}],
	})
	_check(_last_is_targetless("global.achievement"), "global.achievement")
	_world._game_seconds += 1.0
	_world._show_campaign_toast("Batch summary", 3.0, "info", "system", {}, "batch")
	_check(_last_is_targetless("global.batch"), "global.batch")

	# --- UI actions + read-only contract ------------------------------------
	var settled := _state_snapshot()
	_center.clear()
	_world._game_seconds += 1.0
	_world._on_building_repair_requested(workshop_id)
	_world._game_seconds += 1.0
	_world._announce_age_transition(2)
	_check(_center.size() == 2, "ui.history")
	_check(_state_matches(settled), "readonly.emitters")
	_world._last_toast_focus = {}
	_world.mayor_camera.focus(AWAY_POSITION, 80.0)
	_check(_menu.open(), "ui.open_pause")
	_check(_menu.open_notifications(), "ui.open_list")
	var expected_center: PackedFloat32Array = workshop.get(
		"center", PackedFloat32Array()
	)
	var expected_cell := Vector2i(
		floori(expected_center[0]), floori(expected_center[2])
	)
	_check(_menu.notification_row_count() == 2, "ui.rows")
	_check(not _menu.notification_row_actionable(0), "ui.global_disabled")
	_check(_menu.notification_row_actionable(1), "ui.anchored_actionable")
	_check(_menu.notification_row_text(1).ends_with("· Look"), "ui.en_look")
	_check(_state_matches(settled), "readonly.panel")
	# D-pad to anchored row, Enter closes panel+overlay and eases to target.
	_check(_menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN), "ui.pad_down")
	_check(_menu.notification_focus_id() == "notification_1", "ui.pad_focus")
	_check(_menu.handle_key(KEY_ENTER), "ui.enter")
	_check(
		not _menu.notifications_open() and not _menu.is_open()
			and not get_tree().paused,
		"ui.enter_closed"
	)
	await _settle_camera()
	var landed: Dictionary = _world.last_toast_focus()
	_check(int(landed.get("cell_x", -1)) == expected_cell.x, "ui.enter_x")
	_check(int(landed.get("cell_z", -1)) == expected_cell.y, "ui.enter_z")
	_check(
		_world.mayor_camera.target.distance_to(
			Vector3(expected_center[0], expected_center[1], expected_center[2])
		) <= 0.01,
		"ui.enter_target"
	)
	_check(
		_world.gamepad_snapshot().get("focus", "") == "BuildPad",
		"ui.focus_return"
	)
	_check(_state_matches(settled), "readonly.enter")
	# Pad A activation.
	_world._last_toast_focus = {}
	_world.mayor_camera.focus(AWAY_POSITION, 80.0)
	_check(_menu.open(), "ui.pad_open")
	_check(_menu.open_notifications(), "ui.pad_list")
	_check(_menu.handle_joy_button(JOY_BUTTON_DPAD_DOWN), "ui.pad_a_down")
	_check(_menu.handle_joy_button(JOY_BUTTON_A), "ui.pad_a")
	_check(
		not _menu.notifications_open() and not _menu.is_open()
			and not get_tree().paused,
		"ui.pad_closed"
	)
	await _settle_camera()
	_check(
		_world.mayor_camera.target.distance_to(
			Vector3(expected_center[0], expected_center[1], expected_center[2])
		) <= 0.01,
		"ui.pad_target"
	)
	_check(_state_matches(settled), "readonly.pad")
	# Esc and B close only the panel, keeping the pause overlay and history.
	_check(_menu.open(), "ui.esc_open")
	_check(_menu.open_notifications(), "ui.esc_list")
	_check(_menu.handle_key(KEY_ESCAPE), "ui.esc")
	_check(
		not _menu.notifications_open() and _menu.is_open()
			and get_tree().paused and _menu.focused_id() == "notifications",
		"ui.esc_panel_only"
	)
	_check(_menu.open_notifications(), "ui.b_list")
	_check(_menu.handle_joy_button(JOY_BUTTON_B), "ui.b")
	_check(
		not _menu.notifications_open() and _menu.is_open()
			and get_tree().paused and _menu.focused_id() == "notifications",
		"ui.b_panel_only"
	)
	_check(_center.size() == 2, "ui.history_kept")
	_menu.close_notifications()
	_menu.resume()
	_check(not _menu.is_open() and not get_tree().paused, "ui.cleanup")
	_check(_state_matches(settled), "readonly.esc_b")

	# --- EN/DE copy ---------------------------------------------------------
	_world.i18n.set_locale("en")
	_menu._apply_labels()
	_check(_menu.open(), "i18n.en_open")
	_check(_menu.open_notifications(), "i18n.en_list")
	var en_action: String = _menu.notification_row_text(1)
	var en_reason: String = _menu.notification_row_reason(0)
	var en_a11y: String = _menu.notification_row_a11y(1)
	_check(en_action.ends_with("· Look"), "i18n.en_action")
	_check(not en_reason.is_empty(), "i18n.en_reason")
	_menu.close_notifications()
	_menu.resume()
	_world.i18n.set_locale("de")
	_menu._apply_labels()
	_check(_menu.open(), "i18n.de_open")
	_check(_menu.open_notifications(), "i18n.de_list")
	var de_action: String = _menu.notification_row_text(1)
	var de_reason: String = _menu.notification_row_reason(0)
	var de_a11y: String = _menu.notification_row_a11y(1)
	_check(de_action.ends_with("· Ansehen") and de_action != en_action, "i18n.de_action")
	_check(
		de_reason != en_reason and not de_reason.contains("!base."),
		"i18n.de_reason"
	)
	_check(
		de_a11y != en_a11y and not de_a11y.contains("!base."),
		"i18n.de_a11y"
	)
	_menu.close_notifications()
	_menu.resume()
	_world.i18n.set_locale("en")
	_menu._apply_labels()
	_check(_state_matches(settled), "readonly.i18n")

	# --- photo mode refuses focus without moving the camera -----------------
	_world.mayor_camera.focus(AWAY_POSITION, 80.0)
	_world._last_toast_focus = {}
	_check(_world._enter_photo_mode(), "photo.enter")
	var photo_target: Vector3 = _world.mayor_camera.target
	var photo_focus := {"x": expected_center[0], "y": expected_center[1],
		"z": expected_center[2], "radius": 4.0}
	_check(not _world.focus_notification(photo_focus), "photo.refuse")
	_check(_world.last_notification_focus_refusal() == "photo_mode", "photo.reason")
	_check(_world.mayor_camera.target.is_equal_approx(photo_target), "photo.camera")
	_check(_world.last_toast_focus().is_empty(), "photo.no_landing")
	_check(
		bool(_world.notification_focus_state().get("photo_blocked", false)),
		"photo.state"
	)
	_check(_world._exit_photo_mode(), "photo.exit")
	_check(_state_matches(settled), "readonly.photo")
	# Stale/invalid anchors still refuse honestly after exiting photo mode.
	_check(not _world.focus_notification({"x": INF, "z": 0.0}), "stale.invalid")
	_check(
		_world.last_notification_focus_refusal() == "invalid_target",
		"stale.invalid_reason"
	)
	_check(_state_matches(settled), "readonly.stale")

	_report()


func _build_city_fixture() -> bool:
	var ok := true
	var road_a: Dictionary = _world._add_road(180, 125, 200, 125)
	var road_b: Dictionary = _world._add_road(480, 125, 520, 125)
	ok = _check(bool(road_a.get("ok", false)), "fixture.road_a") and ok
	ok = _check(bool(road_b.get("ok", false)), "fixture.road_b") and ok
	if not ok:
		return false
	var raw_road = road_a.get("road", {})
	if raw_road is Dictionary and not (raw_road as Dictionary).is_empty():
		_road_id = int((raw_road as Dictionary).get("id", -1))
		_road_center = (raw_road as Dictionary).get(
			"center", PackedFloat32Array()
		)
	if _road_id < 0:
		for road in _world.core.roads().get("roads", []):
			if road is Dictionary:
				_road_id = int(road.get("id", -1))
				_road_center = road.get("center", PackedFloat32Array())
				break
	ok = _check(_road_id >= 0 and _road_center.size() == 2, "fixture.road_id") and ok
	if not ok or not _world._refresh_starter_order():
		return false
	var home_one := _place_starter("base:cottage", 169.0, 125.0)
	var home_two := _place_starter("base:cottage", 169.0, 141.0)
	var home_three := _place_starter("base:cottage", 169.0, 157.0)
	var workshop := _place_starter("base:workshop", 195.0, 139.0)
	ok = _check(
		home_one >= 0 and home_two >= 0 and home_three >= 0 and workshop >= 0,
		"fixture.place"
	) and ok
	if not ok:
		return false
	ok = _check(
		_advance_until_complete([home_one, home_two, home_three, workshop]),
		"fixture.complete"
	) and ok
	for _step in 40:
		if int(_world.core.city_summary().get("population", 0)) > 4:
			break
		_world.core.population_tick(SEED, 3600.0)
	var summary: Dictionary = _world.core.city_summary()
	ok = _check(int(summary.get("population", 0)) > 4, "fixture.population") and ok
	ok = _check(int(summary.get("jobs", 0)) > 0, "fixture.jobs") and ok
	var job_id := _first_job_id()
	ok = _check(job_id >= 0, "fixture.job_id") and ok
	if not ok:
		return false
	ok = _check(
		bool(_world.core.utility_add_site(SEED, job_id, "water").get("ok", false)),
		"fixture.water"
	) and ok
	ok = _check(
		bool(_world.core.utility_add_site(SEED, job_id, "power").get("ok", false)),
		"fixture.power"
	) and ok
	ok = _check(
		bool(_world.core.service_add_site(SEED, job_id, "clinic").get("ok", false)),
		"fixture.clinic"
	) and ok
	ok = _check(
		bool(_world.core.zone_paint(SEED, _packed([[45, 30]]), "commercial").get("ok", false)),
		"fixture.paint"
	) and ok
	return ok


func _packed(cells: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	for cell in cells:
		out.append(int(cell[0]))
		out.append(int(cell[1]))
	return out


func _first_job_id() -> int:
	for placement in _world.core.world_placements().get("placements", []):
		if int(placement.get("job_slots", 0)) > 0:
			return int(placement.get("id", -1))
	return -1


func _placement_for(id: int) -> Dictionary:
	for placement in _world.core.world_placements().get("placements", []):
		if int(placement.get("id", -1)) == id:
			return placement
	return {}


func _road_segment(id: int) -> Dictionary:
	for road in _world.core.roads().get("roads", []):
		if int(road.get("id", -1)) == id:
			return road
	return {}


func _place_starter(kind: String, x: float, z: float) -> int:
	var index: int = _world.starter_ids.find(kind)
	if index < 0 or not _world._select_starter(index, false):
		return -1
	var spot := _find_spot(x, z)
	_world.target_x = spot.x
	_world.target_z = spot.y
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if not _world.preview_valid or not _world._place_at_target():
		return -1
	var best := -1
	for placement in _world.core.world_placements().get("placements", []):
		best = maxi(best, int(placement.get("id", -1)))
	return best


func _find_spot(x: float, z: float) -> Vector2:
	for ring in range(SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(
					x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP
				)
				var probe: Dictionary = _world.core.world_validate_placement(
					SEED, _world.blueprint_path, candidate.x, candidate.y, 0
				)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(x, z)


func _advance_until_complete(ids: Array) -> bool:
	for _call in 200:
		if _all_complete(ids):
			return true
		_world._advance_construction(60.0, true)
	return _all_complete(ids)


func _all_complete(ids: Array) -> bool:
	var seen := 0
	for site in _world.core.construction_sites().get("sites", []):
		if ids.has(int(site.get("id", -1))):
			seen += 1
			if not bool(site.get("complete", false)):
				return false
	return seen == ids.size()


func _waste_fixture(full: bool) -> Dictionary:
	if not full:
		return {
			"ok": true, "open": true, "blocked_sites": 0,
			"landfill_fill_percent": 20.0, "landfill_fill": 200.0,
			"landfill_capacity": 1000.0, "landfill_sites": 1,
			"recycling_sites": 0, "hygiene_average": 0.2, "homes": 5,
			"low_hygiene_homes": 3, "site_count": 1, "sites": [],
		}
	return {
		"ok": true, "open": true, "blocked_sites": 1,
		"landfill_fill_percent": 100.0, "landfill_fill": 1000.0,
		"landfill_capacity": 1000.0, "landfill_sites": 1,
		"recycling_sites": 0, "hygiene_average": 1.0, "homes": 0,
		"low_hygiene_homes": 0, "site_count": 1,
		"sites": [{
			"id": 1, "kind": "landfill",
			"x": float(WASTE_CELL.x) + 0.25, "z": float(WASTE_CELL.y) + 0.5,
			"radius_m": 20.0, "capacity": 1000.0, "fill": 1000.0,
			"room": 0.0, "full": true,
		}],
	}


func _missing_focus(a, b, c = null) -> bool:
	var ok := true
	for value in [a, b, c]:
		if value == null:
			continue
		ok = _check(value is Dictionary and (value as Dictionary).is_empty(), "missing.shape") and ok
	return ok


func _check_focus(label: String, cell: Vector2i, source: String) -> bool:
	var last: Dictionary = _world.last_notification_focus()
	var ok := _check(str(last.get("source", "")) == source, label + ".source")
	var focus = last.get("focus", {})
	ok = _check(
		focus is Dictionary and not (focus as Dictionary).is_empty(),
		label + ".focus"
	) and ok
	if focus is Dictionary and not (focus as Dictionary).is_empty():
		ok = _check(ToastCenter.focus_cell(last) == cell, label + ".cell") and ok
	return ok


func _check_placement_focus(
	label: String, placement: Dictionary, source: String
) -> bool:
	var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	if not _check(center.size() == 3, label + ".center"):
		return false
	var cell := Vector2i(floori(center[0]), floori(center[2]))
	var ok := _check_focus(label, cell, source)
	var last: Dictionary = _world.last_notification_focus()
	var focus: Dictionary = last.get("focus", {})
	ok = _check(
		absf(float(focus.get("x", 0.0)) - float(center[0])) < 0.01
			and absf(float(focus.get("z", 0.0)) - float(center[2])) < 0.01,
		label + ".position"
	) and ok
	return ok


func _last_is_targetless(label: String) -> bool:
	var last: Dictionary = _world.last_notification_focus()
	var focus = last.get("focus", {})
	return _check(
		focus is Dictionary and (focus as Dictionary).is_empty(), label
	)


func _state_snapshot() -> Dictionary:
	var core = _world.core
	return {
		"world": str(core.world_placement_checksum()),
		"construction": str(core.construction_checksum()),
		"population": str(core.population_checksum()),
		"economy": str(core.economy_checksum()),
		"services": str(core.services_checksum()),
		"utilities": str(core.utilities_checksum()),
		"roads": str(core.road_checksum()),
		"zones": str(core.zone_state(SEED).get("checksum", "")),
		"signature": str(core.world_state_signature()),
	}


func _state_matches(before: Dictionary) -> bool:
	var after := _state_snapshot()
	for key in before.keys():
		if str(before[key]) != str(after.get(key, "")):
			return false
	return true


func _settle_camera() -> void:
	for _step in MAX_EASE_FRAMES:
		if not _world.mayor_camera.is_view_easing():
			return
		await get_tree().process_frame


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok


func _report() -> void:
	if _failures.is_empty():
		print(
			"NOTIFICATION_FOCUS status=ok checks=%d target=1 missing=1 global=1 pad=1 readonly=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Notification focus smoke failed: " + ", ".join(_failures))
	print("NOTIFICATION_FOCUS status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
