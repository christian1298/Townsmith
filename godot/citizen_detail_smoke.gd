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

	# 7. Missing fields stay honest: with no movement payload, workplace and
	# activity render `—` with a reason, then restore.
	checks += 1
	var saved_movement: Dictionary = world.last_movement_state
	world.last_movement_state = {}
	world._update_citizen_detail()
	var missing_ok: bool = card.row_value("workplace") == "—" \
		and card.row_reason("workplace") != ""
	missing_ok = missing_ok and card.row_value("activity") == "—" \
		and card.row_reason("activity") != ""
	world.last_movement_state = saved_movement
	world._update_citizen_detail()
	if not missing_ok:
		status = "missing"
	checks += 1
	if card.row_value("workplace") == "—" or card.row_value("activity") == "—":
		status = "missing_restore"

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

	# 10. EN/DE parity of the title, rows, and route leg, then restore.
	checks += 1
	var en_title: String = card.title_text()
	var en_activity: String = card.row_value("activity")
	world.i18n.set_locale("de")
	card.configure(world.i18n)
	world._update_citizen_detail()
	var de_title: String = card.title_text()
	var de_activity: String = card.row_value("activity")
	if de_title == en_title or de_title != "Bürgerdetails" \
			or de_activity == en_activity:
		status = "locale"
	world.i18n.set_locale("en")
	card.configure(world.i18n)
	world._update_citizen_detail()
	checks += 1
	if card.title_text() != "Citizen details" or card.row_value("activity") != en_activity:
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
		world.get_tree().quit(0)
	else:
		print("CITIZEN_DETAIL status=error checks=%d reason=%s" % [checks, status])
		world.get_tree().quit(1)
