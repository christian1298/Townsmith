extends Node

## Headless contract for the opt-in next-steps guide track (docs/100, docs/101,
## docs/102).
##
## Boots the real `world_placement.tscn`, completes the eight first-hour rows
## with real state changes, opens Next steps through the card's page button,
## and drives each of the five newer-tool rows through its Show me handler and
## live state: services overlay toggled, real building upgrade applied, real
## one-way road drawn, real terrain edit confirmed, and real bus line committed.
## Also checks persistence across a cloned card, Reset, the manual checkbox
## fallback, pad focus, bounded EN/DE copy, and that the first-hour contract is
## unchanged.
##
## Prints exactly:
##   TUTORIAL_TOOLS status=ok checks=<n> steps=5 show_me=1 done=1 persist=1 reset=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const FirstHourGuide = preload("res://first_hour_guide.gd")

const SEED := 2026

var _checks := 0
var _status := "ok"


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.set_process(false)
	run(world)


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition and _status == "ok":
		_status = label
	return condition


func run(world) -> void:
	var guide = world.first_hour_guide
	if guide == null:
		push_error("Tutorial tools smoke failed: guide")
		print("TUTORIAL_TOOLS status=error checks=0 problem=guide")
		world.get_tree().quit(1)
		return

	# Fresh slot 1 and fresh guide store.
	FirstHourGuide.clear_dismissal()
	FirstHourGuide.clear_stored(0)
	AppState.selected_slot = 1
	guide.set_slot(1)
	world.i18n.set_locale("en")
	world.reset_notification_history()
	_check(world._start_first_hour_guide() and guide.is_open(), "start")
	_check(guide.page() == "first_hour" and guide.step_count() == 8, "first_page")
	_check(not guide.page_button_visible(), "next_hidden_until_complete")
	_check(not guide.show_next_steps(), "next_gated")

	# --- complete the eight first-hour rows with real simulation state ------
	_check(bool(world._add_road(180, 125, 200, 125).get("ok", false)), "road")
	_check(world._refresh_starter_order(), "starter_order")
	var cottage_index: int = world.starter_ids.find("base:cottage")
	_check(cottage_index >= 0 and world._select_starter(cottage_index, false), "hut_select")
	world.target_x = 169.0
	world.target_z = 125.0
	world.rotation_deg = 0
	world._refresh_preview(true)
	_check(world.preview_valid and world._place_at_target(), "hut_place")
	var workshop_index: int = world.starter_ids.find("base:workshop")
	_check(workshop_index >= 0 and world._select_starter(workshop_index, false), "workshop_select")
	var workshop_placed := false
	for cell in [Vector2i(181, 139), Vector2i(155, 125), Vector2i(183, 153)]:
		world.target_x = float(cell.x)
		world.target_z = float(cell.y)
		world.rotation_deg = 0
		world._refresh_preview(true)
		if world.preview_valid and world._place_at_target():
			workshop_placed = true
			break
	_check(workshop_placed, "workshop_place")
	# A second cottage fills the 5-resident first-hour row.
	_check(world._select_starter(cottage_index, false), "second_hut_select")
	var second_placed := false
	for rz in range(101, 170, 4):
		if second_placed:
			break
		for rx in range(133, 217, 4):
			world.target_x = float(rx)
			world.target_z = float(rz)
			world.rotation_deg = 0
			world._refresh_preview(true)
			if world.preview_valid and world._place_at_target():
				second_placed = true
				break
	_check(second_placed, "second_hut_place")
	world._advance_construction(1000.0)
	world._advance_construction(1000.0)
	world._advance_construction(1000.0)
	world._refresh_first_hour_guide()
	_check(int(world.core.city_summary().get("population", 0)) >= 5, "population")
	var workshop_id := -1
	for placement in world.core.world_placements().get("placements", []):
		if int(placement.get("job_slots", 0)) > 0:
			workshop_id = int(placement.get("id", -1))
			break
	_check(workshop_id >= 0 and world._select_placement(workshop_id), "workshop_select_live")
	world._cycle_utility()
	world._cycle_utility()
	world._refresh_first_hour_guide()
	world._select_placement(workshop_id)
	world._cycle_service()
	world._refresh_first_hour_guide()
	_check(guide.press_action(7), "budget_show_me")
	world._refresh_first_hour_guide()
	if world.dashboard_visible:
		world._toggle_dashboard()
	_check(guide.step_count() == 8 and guide.is_complete(), "first_complete")
	_check(guide.page_button_visible(), "next_button_visible")

	# --- open Next steps: 5 rows plus the page/continue control -------------
	_check(guide.press_page_button(), "next_open")
	_check(guide.is_next_steps() and guide.page() == "next_steps", "next_page")
	_check(guide.step_count() == 5, "next_rows")
	_check(guide.step_id(0) == "services" and guide.step_id(1) == "upgrade" \
		and guide.step_id(2) == "one_way" and guide.step_id(3) == "terraform" \
		and guide.step_id(4) == "bus", "next_ids")
	_check(guide.page_button_visible() and guide.page_button_text() == "First hour",
		"next_continue_control")
	world._refresh_first_hour_guide()
	var dbg_state: Dictionary = world._first_hour_state()
	for index in 5:
		_check(guide.step_has_action(index), "show_me_visible_%d" % index)

	# --- Show me: services overlay toggles and counts the step ---------------
	if world.service_coverage_visible:
		world._dismiss_service_coverage()
	if world.building_detail != null and world.building_detail.is_open():
		world._close_building_detail()
	_check(guide.press_action(0), "show_me_services")
	_check(world.service_coverage_visible \
		and world.service_coverage_overlay != null \
		and world.service_coverage_overlay.mode() == "service", "services_handler")
	world._refresh_first_hour_guide()
	_check(guide.step_done(0), "services_done")

	# --- Show me: upgrade selects a completed building and opens upgrade -----
	world._clear_selection()
	_check(guide.press_action(1), "show_me_upgrade")
	_check(world.building_detail != null and world.building_detail.is_open() \
		and world.building_detail.upgrade_section_visible(), "upgrade_handler")
	_check(world.selected_id >= 0, "upgrade_target")
	var upgraded_id: int = int(world.selected_id)
	_check(world.building_detail.press_upgrade(), "upgrade_confirm_open")
	_check(world.building_detail.confirm_upgrade(), "upgrade_confirm")
	_check(_placement_upgrade_tier(world, upgraded_id) > 0, "upgrade_applied")
	world._refresh_first_hour_guide()
	_check(guide.step_done(1), "upgrade_done")
	if world.building_detail != null and world.building_detail.is_open():
		world._close_building_detail()

	# --- Show me: one-way road mode; real Q direction + committed run --------
	if world.road_mode:
		world._toggle_road_mode()
	_check(guide.press_action(2), "show_me_one_way")
	_check(world.road_mode, "one_way_handler")
	world._smoke_press_key(KEY_Q)
	_check(world.road_direction != 0, "one_way_q_direction")
	var one_way_placed := false
	for line in [
		[180, 110, 200, 110],
		[180, 112, 200, 112],
		[180, 145, 200, 145],
		[180, 150, 200, 150],
	]:
		var road_result: Dictionary = world._add_road(
			int(line[0]), int(line[1]), int(line[2]), int(line[3]), true
		)
		if bool(road_result.get("ok", false)):
			one_way_placed = true
			break
	_check(one_way_placed, "one_way_place")
	_check(_has_one_way_road(world), "one_way_exists")
	world._refresh_first_hour_guide()
	_check(guide.step_done(2), "one_way_done")
	if world.road_mode:
		world._toggle_road_mode()

	# --- Show me: terrain closes dashboard, arms the brush, real edit --------
	if not world.dashboard_visible:
		world._toggle_dashboard()
	_check(world.dashboard_visible, "dashboard_open")
	_check(guide.press_action(3), "show_me_terraform")
	_check(not world.dashboard_visible, "terraform_closes_dashboard")
	_check(world.terraform_tool != null and world.terraform_tool.is_armed(), "terraform_handler")
	world._cancel_terraform()
	var terraformed := false
	for spot in [Vector2(155, 150), Vector2(175, 150), Vector2(150, 110), Vector2(200, 100), Vector2(169, 145)]:
		world.target_x = spot.x
		world.target_z = spot.y
		if not world._toggle_terraform():
			continue
		var ground: float = world.core.world_height_at(SEED, spot.x, spot.y)
		if ground < 0.0:
			world._cancel_terraform()
			continue
		world.terraform_tool.set_center(spot.x, spot.y)
		world.terraform_tool.set_radius_m(4.0)
		world.terraform_tool.set_target_height_m(clampf(roundf(ground) + 2.0, 1.0, 255.0))
		var plan: Dictionary = world.terraform_tool.state()
		if not bool(plan.get("valid", false)):
			world._cancel_terraform()
			continue
		if world._confirm_terraform():
			terraformed = true
			break
		world._cancel_terraform()
	_check(terraformed, "terraform_apply")
	if world.terraform_tool != null and world.terraform_tool.is_armed():
		world._cancel_terraform()
	_check(int(world.core.terrain_delta_count()) > 0, "terraform_exists")
	world._refresh_first_hour_guide()
	_check(guide.step_done(3), "terraform_done")

	# --- Show me: bus tool arms and a real line commits ----------------------
	if world.bus_mode:
		world._toggle_bus_mode()
	_check(guide.press_action(4), "show_me_bus")
	_check(world.bus_mode, "bus_handler")
	var stop_a: Vector2i = world._bus_snap_to_road(Vector2i(180, 125))
	var stop_b: Vector2i = world._bus_snap_to_road(Vector2i(200, 125))
	if stop_a == stop_b:
		stop_a = world._bus_snap_to_road(Vector2i(181, 125))
	_check(stop_a.x != -999999 and stop_b.x != -999999 and stop_a != stop_b, "bus_stops")
	_check(world._bus_add_stop(stop_a), "bus_stop_a")
	_check(world._bus_add_stop(stop_b), "bus_stop_b")
	world._smoke_press_key(KEY_ENTER)
	_check(int(world.core.transit_state().get("lines", 0)) == 1, "bus_commit")
	world._refresh_first_hour_guide()
	_check(guide.step_done(4), "bus_done")
	if world.bus_mode:
		world._toggle_bus_mode()

	var done_ok: bool = guide.step_done(0) and guide.step_done(1) and guide.step_done(2) \
		and guide.step_done(3) and guide.step_done(4) \
		and _placement_upgrade_tier(world, upgraded_id) > 0 \
		and _has_one_way_road(world) and int(world.core.terrain_delta_count()) > 0 \
		and int(world.core.transit_state().get("lines", 0)) > 0
	_check(done_ok, "done_live")
	_check(guide.is_complete(), "next_complete")

	# --- persistence across a cloned card and Reset -------------------------
	var stored: Array = FirstHourGuide.load_completed(1)
	var persist_ok: bool = stored.has("road") and stored.has("budget") \
		and stored.has("services") and stored.has("upgrade") and stored.has("one_way") \
		and stored.has("terraform") and stored.has("bus")
	_check(persist_ok, "persist_store")
	var clone = FirstHourGuide.new()
	clone.configure(world.i18n)
	clone.set_slot(1)
	world.ui_layer.add_child(clone)
	clone.open()
	var false_state := {}
	for key in guide.get_state().keys():
		false_state[key] = false
	clone.refresh(false_state)
	_check(clone.page() == "first_hour" and clone.step_count() == 8 and clone.is_complete(),
		"persist_main")
	_check(clone.show_next_steps() and clone.step_count() == 5, "persist_next_open")
	for index in 5:
		_check(clone.step_done(index), "persist_next_done_%d" % index)
	var clone_reset_ok: bool = true
	clone.reset()
	if clone.page() != "first_hour" or not FirstHourGuide.load_completed(1).is_empty():
		clone_reset_ok = false
	# Manual tick fallback: finish the main page by hand, open next steps, tick.
	for main_step in FirstHourGuide.STEPS:
		clone.set_step_done(str(main_step["id"]), true)
	if not clone.show_next_steps():
		clone_reset_ok = false
	if not clone.toggle_check(0) or not clone.step_done(0):
		clone_reset_ok = false
	if not FirstHourGuide.load_completed(1).has("services"):
		clone_reset_ok = false
	clone.toggle_check(0)
	if clone.step_done(0) or FirstHourGuide.load_completed(1).has("services"):
		clone_reset_ok = false
	clone.reset()
	if not FirstHourGuide.load_completed(1).is_empty():
		clone_reset_ok = false
	_check(clone_reset_ok, "reset")
	clone.queue_free()

	# Live Reset returns to the first-hour page and re-derives real truth.
	if world.service_coverage_visible:
		world._dismiss_service_coverage()
	guide.reset()
	_check(guide.page() == "first_hour" and guide.step_count() == 8, "live_reset_page")
	_check(not world._first_hour_coverage_seen, "live_reset_coverage_flag")
	world._refresh_first_hour_guide()
	# Reset forgot the budget shortcut acknowledgement; reopening it restores
	# the final first-hour row from live truth as a player would.
	_check(guide.press_action(7), "reset_budget_show_me")
	world._refresh_first_hour_guide()
	if world.dashboard_visible:
		world._toggle_dashboard()
	_check(guide.step_done(0) and guide.step_done(1) and guide.step_done(2) \
		and guide.step_done(3) and guide.step_done(4) and guide.step_done(7),
		"live_reset_rederive")
	# Leave a next-steps page active for pad, a11y, and locale checks.
	_check(guide.show_next_steps() and guide.step_count() == 5, "next_reopen")

	# --- pad navigation / focus --------------------------------------------
	var pad_ok: bool = world._dispatch_gamepad("guide") and guide.focus_inside()
	pad_ok = pad_ok and guide.focus_page_button() and guide.focus_owner_path() != ""
	pad_ok = pad_ok and guide.focus_check("services") and guide.focus_owner_path() != ""
	pad_ok = pad_ok and guide.handle_action("ui_cancel")
	pad_ok = pad_ok and not world.get_tree().paused
	_check(pad_ok, "pad")

	# --- a11y snapshot and EN/DE -------------------------------------------
	var snapshot: Dictionary = guide.accessibility_snapshot()
	var rows: Array = snapshot.get("rows", [])
	var a11y_ok: bool = rows.size() == 5 \
		and str((snapshot.get("title", {}) as Dictionary).get("name", "")) != "" \
		and str(snapshot.get("page", "")) == "next_steps"
	for row in rows:
		var entry: Dictionary = row
		if str(entry.get("name", "")).is_empty() \
				or str(entry.get("description", "")).length() > 160 \
				or not bool(entry.get("check", false)):
			a11y_ok = false
	var page_button: Dictionary = snapshot.get("page_button", {})
	if str(page_button.get("name", "")).is_empty() \
			or int(page_button.get("focus_mode", 0)) != Control.FOCUS_ALL:
		a11y_ok = false
	_check(a11y_ok, "a11y")

	var en_title: String = guide.title_text()
	var en_step: String = guide.step_title(0)
	var en_hint: String = guide.step_hint(0)
	var en_button: String = guide.page_button_text()
	world.i18n.set_locale("de")
	guide.configure(world.i18n)
	var de_title: String = guide.title_text()
	var de_step: String = guide.step_title(0)
	var de_hint: String = guide.step_hint(0)
	var de_button: String = guide.page_button_text()
	var i18n_ok: bool = de_title != "" and de_title != en_title \
		and de_step != "" and de_step != en_step \
		and de_hint != "" and de_hint != en_hint \
		and de_button != "" and de_button != en_button
	world.i18n.set_locale("en")
	guide.configure(world.i18n)
	_check(i18n_ok, "i18n")

	if _status == "ok":
		print(
			"TUTORIAL_TOOLS status=ok checks=%d steps=5 show_me=1 done=%d persist=%d reset=%d pad=%d i18n=%d"
			% [
				_checks,
				1 if done_ok else 0,
				1 if persist_ok else 0,
				1 if clone_reset_ok else 0,
				1 if pad_ok else 0,
				1 if i18n_ok else 0,
			]
		)
		world.get_tree().quit(0)
	else:
		push_error("Tutorial tools smoke failed: %s" % _status)
		print("TUTORIAL_TOOLS status=error checks=%d problem=%s" % [_checks, _status])
		world.get_tree().quit(1)


func _placement_upgrade_tier(world, id: int) -> int:
	for placement in world.core.world_placements().get("placements", []):
		if int(placement.get("id", -1)) == id:
			return int(placement.get("upgrade_tier", 0))
	return 0


func _has_one_way_road(world) -> bool:
	var roads: Dictionary = world.core.roads()
	if not bool(roads.get("ok", false)):
		return false
	for road in roads.get("roads", []):
		if bool(road.get("one_way", false)):
			return true
	return false
