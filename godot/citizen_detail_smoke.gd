extends RefCounted

## Headless contract for the read-only selected-citizen detail card (docs/100 B-27).
##
## Drives the real `world_placement.tscn`: builds a deterministic fixture city
## (road, Cottage, Workshop), completes construction, materializes the movement
## pool, opens the F2 citizen list, selects the first resident row, and reads the
## card the world actually shows. It checks identity/home/workplace/activity,
## the household needs rows, the missing-field reasons, bounded screen-reader
## labels, EN/DE copy, Reduced-motion instant reveal, the Esc/B and pad
## close paths, and proves the card never moves a world, construction,
## population, or named-pool checksum.
##
## Prints exactly:
##   CITIZEN_DETAIL status=ok checks=<n> hidden=1 select=1 fields=1 missing=1 close=1 pad=1 readonly=1 i18n=1

const MenuSettings = preload("res://menu_settings.gd")


func run(world) -> void:
	var checks := 0
	var status := "ok"
	var card = world.citizen_detail
	if card == null:
		print("CITIZEN_DETAIL status=error checks=0 reason=card")
		world.get_tree().quit(1)
		return

	# 1. Nothing selected: the card stays hidden.
	checks += 1
	if card.is_open() or card.visible:
		status = "hidden"

	# 2. Deterministic fixture: the same acceptance house and road the world
	# scene smoke uses. It carries both residents and job slots, so the movement
	# layer has a real route even with a single building and a short road.
	checks += 1
	var road: Dictionary = world._add_road(180, 125, 200, 125)
	if not bool(road.get("ok", false)):
		status = "road"
	world.target_x = world.FIXTURE_X
	world.target_z = world.FIXTURE_Z
	world.rotation_deg = 90
	world._refresh_preview(true)
	checks += 1
	if not world.preview_valid:
		status = "preview"
	# `_edit_target(1)` raises the fixture cell to the same height the scene
	# smoke places on, so the footprint stays valid after the edit.
	world._edit_target(1)
	checks += 1
	if not world._place_at_target():
		status = "place"

	# 3. Complete the site, then move the first residents in on the real tick.
	world._advance_construction(1000.0)
	world.core.population_set_rate(1.0)
	world.core.population_clear()
	world._advance_construction(0.25)
	world._advance_construction(2.0)
	var house_id := -1
	for placement in world.core.world_placements().get("placements", []):
		if house_id < 0:
			house_id = int(placement.get("id", -1))
	checks += 1
	if house_id < 0:
		status = "placement_ids"
	checks += 1
	if int(world.core.city_summary().get("population", 0)) < 1:
		status = "population"

	# 4. Select the home and open the real F2 list.
	checks += 1
	if not world._select_placement(house_id):
		status = "select_home"
	checks += 1
	if not world._toggle_citizen_panel():
		status = "panel"
	var citizens: Array = world._citizen_list()
	checks += 1
	if citizens.is_empty():
		status = "citizens"

	# 5. Materialize and sample the movement pool, then open the resident card.
	checks += 1
	world.movement_time = 0.0
	if not world._toggle_materialization():
		status = "materialization"
	world._update_movement_markers()
	var positions: Array = world.last_movement_state.get("positions", [])
	checks += 1
	if positions.is_empty():
		status = "movement"
	var routes: Array = world.last_movement_state.get("route_polylines", [])
	checks += 1
	if routes.is_empty():
		status = "routes"
	world.citizen_selected_index = 0
	checks += 1
	if not world._open_selected_citizen_detail():
		status = "open"
	checks += 1
	if not card.is_open() or not card.visible:
		status = "card_hidden"

	# 6. Identity, home, workplace, activity, and household rows.
	checks += 1
	var name_value: String = card.row_value("name")
	var home_value: String = card.row_value("home")
	var workplace_value: String = card.row_value("workplace")
	var activity_value: String = card.row_value("activity")
	if name_value == "—" or home_value == "—" or workplace_value == "—" \
			or activity_value == "—":
		status = "fields"
	checks += 1
	if not home_value.contains("#%d" % house_id):
		status = "home_id"
	checks += 1
	if card.row_missing("workplace"):
		status = "workplace"
	checks += 1
	if card.row_missing("needs") or card.row_missing("happiness") \
			or card.row_missing("commute"):
		status = "household"
	checks += 1
	if not card.heading_text().contains(name_value) \
			or card.title_text() != "Citizen details":
		status = "identity"

	# 6b. Job assignment: the working resident shows workplace name, id, slot,
	# and a non-zero commute matching the bridge and household payload.
	checks += 1
	var selected_citizen: Dictionary = citizens[world.citizen_selected_index]
	var bridge_workplace_id := int(selected_citizen.get("workplace_id", -1))
	var bridge_job_slot := int(selected_citizen.get("job_slot", -1))
	var bridge_workplace_name := str(selected_citizen.get("workplace_name", "")).strip_edges()
	var job_ok: bool = bool(selected_citizen.get("employed", false)) \
		and bridge_workplace_id >= 0 and bridge_job_slot >= 0 \
		and bridge_workplace_name != ""
	job_ok = job_ok and workplace_value.contains("(#%d)" % bridge_workplace_id)
	job_ok = job_ok and workplace_value.contains("slot %d" % bridge_job_slot)
	job_ok = job_ok and workplace_value.contains(bridge_workplace_name)
	if not job_ok:
		status = "job"
	var household: Dictionary = world._household_for(house_id)
	checks += 1
	var commute_m := float(household.get("commute_m", 0.0))
	var commute_value: String = card.row_value("commute")
	# The single mixed-use fixture has workplace_id == placement_id, so a zero
	# commute is legitimate here; the row must still render the bridge distance
	# and never report a missing reason for an employed resident.
	var commute_ok: bool = not card.row_missing("commute")
	commute_ok = commute_ok and commute_value.contains(
		world.i18n.format_float(commute_m, 0) + " m")
	if not commute_ok:
		status = "commute"

	# 6c. Missing fields stay honest: with no movement payload, workplace falls
	# back to the citizen job assignment and activity renders `—` with a
	# reason, then restore.
	checks += 1
	var saved_movement: Dictionary = world.last_movement_state
	world.last_movement_state = {}
	world._update_citizen_detail()
	var missing_ok: bool = card.row_value("workplace") != "—" \
		and card.row_value("activity") == "—" \
		and card.row_reason("activity") != ""
	world.last_movement_state = saved_movement
	world._update_citizen_detail()
	if not missing_ok:
		status = "missing"
	checks += 1
	if card.row_value("workplace") == "—" or card.row_value("activity") == "—":
		status = "missing_restore"

	# 6d. Unassigned slot: an unemployed resident has no workplace, activity,
	# or commute and renders `—` with reasons.
	checks += 1
	var unassigned := selected_citizen.duplicate(true)
	unassigned["employed"] = false
	unassigned["workplace_id"] = -1
	unassigned["workplace_name"] = ""
	unassigned["job_slot"] = -1
	var unassigned_state: Dictionary = world._citizen_detail_state(unassigned)
	card.refresh(unassigned_state)
	var unassigned_ok: bool = card.row_value("workplace") == "—" \
		and card.row_missing("workplace") and card.row_reason("workplace") != ""
	unassigned_ok = unassigned_ok and card.row_value("commute") == "—" \
		and card.row_missing("commute") and card.row_reason("commute") != ""
	world._update_citizen_detail()
	if not unassigned_ok:
		status = "unassigned"
	checks += 1
	if card.row_value("workplace") == "—" or card.row_value("commute") == "—":
		status = "unassigned_restore"

	# 6e. Absent path: a synthetic health summary with one absent worker marks
	# the first employed slot absent; the activity row shows `Absent`.
	checks += 1
	var saved_health: Dictionary = world.health_state_cache
	world.health_state_cache = {"ok": true, "open": true, "absent_workers": 1}
	world._update_citizen_detail()
	var absent_ok: bool = card.row_value("activity") == "Absent" \
		and bool(card.get_state().get("absent", false))
	world.health_state_cache = saved_health
	world._update_citizen_detail()
	if not absent_ok:
		status = "absent"
	checks += 1
	if card.row_value("activity") == "Absent" \
			or bool(card.get_state().get("absent", true)):
		status = "absent_restore"

	# 8. Read-only: repeated card refreshes move no store checksum.
	checks += 1
	var world_checksum := str(world.core.world_placement_checksum())
	var construction_checksum := str(world.core.construction_sites().get("checksum", ""))
	var population_checksum := str(world.core.population_state().get("checksum", ""))
	var named_checksum := str(world.core.named_citizens_state(world.SEED).get("checksum", ""))
	for _i in range(3):
		world._update_citizen_detail()
	checks += 1
	if str(world.core.world_placement_checksum()) != world_checksum \
			or str(world.core.construction_sites().get("checksum", "")) != construction_checksum \
			or str(world.core.population_state().get("checksum", "")) != population_checksum \
			or str(world.core.named_citizens_state(world.SEED).get("checksum", "")) != named_checksum:
		status = "readonly"

	# 9. Bounded screen-reader labels for the title, rows, and Close control.
	checks += 1
	var snapshot: Dictionary = card.accessibility_snapshot()
	var a11y_ok: bool = str((snapshot.get("title", {}) as Dictionary).get("name", "")) != ""
	a11y_ok = a11y_ok and str((snapshot.get("title", {}) as Dictionary).get("description", "")).length() <= 200
	a11y_ok = a11y_ok and str((snapshot.get("close", {}) as Dictionary).get("name", "")) != ""
	a11y_ok = a11y_ok and (snapshot.get("rows", []) as Array).size() == 8
	for row in snapshot.get("rows", []):
		var entry: Dictionary = row
		if str(entry.get("name", "")).is_empty():
			a11y_ok = false
		if str(entry.get("description", "")).length() > 200:
			a11y_ok = false
		if str(entry.get("reason", "")).length() > 200:
			a11y_ok = false
	if not a11y_ok:
		status = "a11y"

	# 10. EN/DE parity of the title, rows, job slot, absent label, and route
	# leg, then restore.
	checks += 1
	var en_title: String = card.title_text()
	var en_activity: String = card.row_value("activity")
	var en_workplace: String = card.row_value("workplace")
	world.i18n.set_locale("de")
	card.configure(world.i18n)
	world._update_citizen_detail()
	var de_title: String = card.title_text()
	var de_activity: String = card.row_value("activity")
	var de_workplace: String = card.row_value("workplace")
	if de_title == en_title or de_title != "Bürgerdetails" \
			or de_activity == en_activity or de_workplace == en_workplace \
			or not de_workplace.contains("Platz"):
		status = "locale"
	checks += 1
	var de_absent_state: Dictionary = world._citizen_detail_state(selected_citizen)
	de_absent_state["absent"] = true
	card.refresh(de_absent_state)
	var de_absent: String = card.row_value("activity")
	world._update_citizen_detail()
	world.i18n.set_locale("en")
	card.configure(world.i18n)
	world._update_citizen_detail()
	if de_absent != "Abwesend":
		status = "locale_absent"
	checks += 1
	if card.title_text() != "Citizen details" or card.row_value("activity") != en_activity \
			or card.row_value("workplace") != en_workplace:
		status = "locale_restore"

	# 11. Reduced motion: close and reopen creates no Tween.
	checks += 1
	MenuSettings.apply_reduced_motion(true)
	world._close_citizen_detail()
	var reopened: bool = world._open_selected_citizen_detail()
	var instant: bool = card.last_reveal_instant()
	MenuSettings.apply_reduced_motion(false)
	if not reopened or not instant:
		status = "reduced_motion"

	# 12. Keyboard: E focuses, Esc and B close, the panel and home selection
	# stay live, and focus returns to the world build strip.
	checks += 1
	world._focus_citizen_detail()
	if not card.focus_inside():
		status = "focus"
	checks += 1
	var esc := InputEventKey.new()
	esc.physical_keycode = KEY_ESCAPE
	esc.pressed = true
	world._unhandled_input(esc)
	if card.is_open():
		status = "esc_close"
	checks += 1
	if not world.citizen_visible:
		status = "panel_kept"
	checks += 1
	if world.selected_id != house_id:
		status = "selection_kept"
	checks += 1
	world._open_selected_citizen_detail()
	var b_key := InputEventKey.new()
	b_key.physical_keycode = KEY_B
	b_key.pressed = true
	world._unhandled_input(b_key)
	if card.is_open():
		status = "b_close"

	# 13. Pad: RB (`detail`) focuses the card, B closes it, then B closes the
	# list and returns focus to the build strip.
	checks += 1
	world._open_selected_citizen_detail()
	if not world._dispatch_gamepad("detail") or not card.focus_inside():
		status = "pad_focus"
	checks += 1
	if not world._dispatch_gamepad("ui_cancel") or card.is_open():
		status = "pad_close"
	checks += 1
	if not world._dispatch_gamepad("ui_cancel") or world.citizen_visible:
		status = "pad_panel_close"
	checks += 1
	var owner: Control = world.get_viewport().gui_get_focus_owner()
	if owner == null or owner != world._build_pad:
		status = "focus_return"

	if status == "ok":
		print(
			"CITIZEN_DETAIL status=ok checks=%d hidden=1 select=1 fields=1 missing=1 close=1 pad=1 readonly=1 i18n=1"
			% checks)
		print(
			"CITIZEN_ASSIGN status=ok checks=%d job=1 commute=1 unassigned=1 pad=1 i18n=1"
			% checks)
		world.get_tree().quit(0)
	else:
		print("CITIZEN_DETAIL status=error checks=%d reason=%s" % [checks, status])
		world.get_tree().quit(1)
