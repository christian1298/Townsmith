extends RefCounted

## Headless contract for the read-only selected-citizen detail card (docs/100
## B-27, B-61, B-88).
##
## Drives the real `world_placement.tscn`: builds a deterministic fixture city
## (road, Cottage, Workshop), completes construction, materializes the movement
## pool, opens the F2 citizen list, selects the first resident row, and reads the
## card the world actually shows. It checks identity/home/workplace/activity,
## the household needs rows, the missing-field reasons, bounded screen-reader
## labels, EN/DE copy, Reduced-motion instant reveal and camera focus, the
## Esc/B and pad close paths, and the Focus home / Focus workplace actions.
## Focus moves the Mayor camera to each real placement centre, stays open,
## disables with a reason when an id is absent, refuses a placement that
## disappeared, and never changes a world, construction, population, named, or
## economy checksum.
##
## Prints exactly:
##   CITIZEN_DETAIL status=ok checks=<n> hidden=1 select=1 fields=1 missing=1 close=1 pad=1 readonly=1 i18n=1
##   CITIZEN_ASSIGN status=ok checks=<n> job=1 commute=1 unassigned=1 pad=1 i18n=1
##   CITIZEN_FOCUS status=ok checks=<n> home=1 work=1 missing=1 refuse=1 readonly=1 pad=1 i18n=1

const MenuSettings = preload("res://menu_settings.gd")
const WORKSHOP_SPOTS := [
	Vector2i(181, 139), Vector2i(155, 125), Vector2i(183, 153),
	Vector2i(155, 153), Vector2i(181, 109), Vector2i(169, 141),
]
const A11Y_DESCRIPTION_MAX := 200
const A11Y_LIVE_MAX := 120

var _focus_checks := 0
var _focus_status := "ok"


func _fcheck(condition: bool, label: String) -> bool:
	_focus_checks += 1
	if not condition and _focus_status == "ok":
		_focus_status = label
	return condition


func _pseudo_length(text: String) -> int:
	var length := text.length()
	return maxi(length + 2, int(ceil(float(length) * 1.3)))


func _checksums(world) -> Dictionary:
	return {
		"world": str(world.core.world_placement_checksum()),
		"construction": str(world.core.construction_sites().get("checksum", "")),
		"population": str(world.core.population_state().get("checksum", "")),
		"named": str(world.core.named_citizens_state(world.SEED).get("checksum", "")),
		"economy": str(world.core.economy_checksum()),
	}


func _same_checksums(before: Dictionary, after: Dictionary) -> bool:
	for key in ["world", "construction", "population", "named", "economy"]:
		if str(before.get(key, "")) != str(after.get(key, "")):
			return false
	return true


func _center_close(camera_target: Vector3, center: PackedFloat32Array) -> bool:
	if center.size() != 3:
		return false
	var expected := Vector3(center[0], center[1], center[2])
	return camera_target.distance_to(expected) <= 0.002


func run(world) -> void:
	var checks := 0
	var status := "ok"
	_focus_checks = 0
	_focus_status = "ok"
	var card = world.citizen_detail
	if card == null:
		print("CITIZEN_DETAIL status=error checks=0 reason=card")
		world.get_tree().quit(1)
		return

	# 1. Nothing selected: the card stays hidden.
	checks += 1
	if card.is_open() or card.visible:
		status = "hidden"

	# 2. Deterministic fixture: the same acceptance road, Cottage (home), and
	# Workshop (distinct workplace) the other headless smokes use, so the
	# selected resident has distinct home and workplace placement ids/centres.
	checks += 1
	var road: Dictionary = world._add_road(180, 125, 200, 125)
	if not bool(road.get("ok", false)):
		status = "road"
	checks += 1
	if not world._refresh_starter_order():
		status = "starter_order"
	var cottage_index: int = world.starter_ids.find("base:cottage")
	checks += 1
	if cottage_index < 0 or not world._select_starter(cottage_index, false):
		status = "starter_select"
	world.target_x = world.FIXTURE_X
	world.target_z = world.FIXTURE_Z
	world.rotation_deg = 0
	world._refresh_preview(true)
	checks += 1
	if not world.preview_valid or not world._place_at_target():
		status = "place_home"
	var workshop_index: int = world.starter_ids.find("base:workshop")
	checks += 1
	if workshop_index < 0 or not world._select_starter(workshop_index, false):
		status = "workshop_select"
	var workshop_placed := false
	for cell in WORKSHOP_SPOTS:
		world.target_x = float(cell.x)
		world.target_z = float(cell.y)
		world.rotation_deg = 0
		world._refresh_preview(true)
		if world.preview_valid and world._place_at_target():
			workshop_placed = true
			break
	checks += 1
	if not workshop_placed:
		status = "place_workplace"

	# 3. Complete both sites, then move the first residents in on the real tick.
	world._advance_construction(1000.0)
	world._advance_construction(1000.0)
	world.core.population_set_rate(1.0)
	world.core.population_clear()
	world._advance_construction(0.25)
	world._advance_construction(2.0)
	var house_id := -1
	var workplace_id := -1
	for placement in world.core.world_placements().get("placements", []):
		var pid := int(placement.get("id", -1))
		if int(placement.get("resident_capacity", 0)) > 0 and house_id < 0:
			house_id = pid
		elif int(placement.get("job_slots", 0)) > 0 and workplace_id < 0:
			workplace_id = pid
	checks += 1
	if house_id < 0 or workplace_id < 0 or house_id == workplace_id:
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
	# and a commute matching the bridge and household payload.
	checks += 1
	var selected_citizen: Dictionary = citizens[world.citizen_selected_index]
	var bridge_workplace_id := int(selected_citizen.get("workplace_id", -1))
	var bridge_job_slot := int(selected_citizen.get("job_slot", -1))
	var bridge_workplace_name := str(selected_citizen.get("workplace_name", "")).strip_edges()
	var job_ok: bool = bool(selected_citizen.get("employed", false)) \
		and bridge_workplace_id == workplace_id and bridge_job_slot >= 0 \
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
	var baseline_checksums := _checksums(world)
	for _i in range(3):
		world._update_citizen_detail()
	checks += 1
	if not _same_checksums(baseline_checksums, _checksums(world)):
		status = "readonly"

	# 9. Bounded screen-reader labels for the title, rows, actions, live
	# region, and Close control.
	checks += 1
	var snapshot: Dictionary = card.accessibility_snapshot()
	var a11y_ok: bool = str((snapshot.get("title", {}) as Dictionary).get("name", "")) != ""
	a11y_ok = a11y_ok and str((snapshot.get("title", {}) as Dictionary).get("description", "")).length() <= A11Y_DESCRIPTION_MAX
	a11y_ok = a11y_ok and str((snapshot.get("close", {}) as Dictionary).get("name", "")) != ""
	a11y_ok = a11y_ok and (snapshot.get("rows", []) as Array).size() == 8
	for row in snapshot.get("rows", []):
		var entry: Dictionary = row
		if str(entry.get("name", "")).is_empty():
			a11y_ok = false
		if str(entry.get("description", "")).length() > A11Y_DESCRIPTION_MAX:
			a11y_ok = false
		if str(entry.get("reason", "")).length() > A11Y_DESCRIPTION_MAX:
			a11y_ok = false
	var action_snapshot: Dictionary = snapshot.get("actions", {})
	for action_id in ["home", "workplace"]:
		var action_entry: Dictionary = action_snapshot.get(action_id, {})
		if str(action_entry.get("name", "")).is_empty():
			a11y_ok = false
		if str(action_entry.get("description", "")).length() > A11Y_DESCRIPTION_MAX:
			a11y_ok = false
		if str(action_entry.get("reason", "")).length() > A11Y_DESCRIPTION_MAX:
			a11y_ok = false
	var live_snapshot: Dictionary = snapshot.get("live", {})
	if str(live_snapshot.get("name", "")).is_empty():
		a11y_ok = false
	if str(live_snapshot.get("description", "")).length() > A11Y_DESCRIPTION_MAX:
		a11y_ok = false
	if int(live_snapshot.get("level", 0)) != 1:
		a11y_ok = false
	if not a11y_ok:
		status = "a11y"

	# 10. EN/DE parity of the title, rows, job slot, absent label, actions,
	# disabled reasons, and focus status, then restore.
	checks += 1
	var en_title: String = card.title_text()
	var en_activity: String = card.row_value("activity")
	var en_workplace: String = card.row_value("workplace")
	var en_hint: String = card.hint_text()
	var en_action_title: String = card.actions_title_text()
	var en_home_action: String = card.action_text("home")
	var en_work_action: String = card.action_text("workplace")
	card.refresh(unassigned_state)
	var en_unassigned_reason: String = card.action_reason("workplace")
	world._update_citizen_detail()
	world.i18n.set_locale("de")
	card.configure(world.i18n)
	world._update_citizen_detail()
	var de_title: String = card.title_text()
	var de_activity: String = card.row_value("activity")
	var de_workplace: String = card.row_value("workplace")
	var de_hint: String = card.hint_text()
	var de_action_title: String = card.actions_title_text()
	var de_home_action: String = card.action_text("home")
	var de_work_action: String = card.action_text("workplace")
	if de_title == en_title or de_title != "Bürgerdetails" \
			or de_activity == en_activity or de_workplace == en_workplace \
			or not de_workplace.contains("Platz") \
			or de_hint == en_hint or de_action_title == en_action_title \
			or de_home_action == en_home_action or de_work_action == en_work_action \
			or de_home_action.begins_with("!") or de_work_action.begins_with("!"):
		status = "locale"
	checks += 1
	var de_absent_state: Dictionary = world._citizen_detail_state(selected_citizen)
	de_absent_state["absent"] = true
	card.refresh(de_absent_state)
	var de_absent: String = card.row_value("activity")
	world._update_citizen_detail()
	card.refresh(unassigned_state)
	var de_unassigned_reason: String = card.action_reason("workplace")
	world._update_citizen_detail()
	world.i18n.set_locale("en")
	card.configure(world.i18n)
	world._update_citizen_detail()
	if de_absent != "Abwesend":
		status = "locale_absent"
	if en_unassigned_reason == "" or de_unassigned_reason == "" \
			or de_unassigned_reason == en_unassigned_reason \
			or de_unassigned_reason.begins_with("!"):
		status = "locale_reason"
	checks += 1
	if card.title_text() != "Citizen details" or card.row_value("activity") != en_activity \
			or card.row_value("workplace") != en_workplace \
			or card.action_text("home") != en_home_action \
			or card.action_text("workplace") != en_work_action:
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

	# 14. Focus actions: state ids, labels, focusability, Enter/Space/A/click
	# activation, camera target at the real placement centres, live region
	# bounds, missing reasons, and placement-disappearance refusal.
	var home_placement: Dictionary = world._placement_by_id(house_id)
	var work_placement: Dictionary = world._placement_by_id(workplace_id)
	var home_center: PackedFloat32Array = home_placement.get("center", PackedFloat32Array())
	var work_center: PackedFloat32Array = work_placement.get("center", PackedFloat32Array())
	_fcheck(home_placement.size() > 0 and work_placement.size() > 0
		and home_center.size() == 3 and work_center.size() == 3, "placements")
	var focus_state: Dictionary = card.get_state()
	_fcheck(int(focus_state.get("home_id", -1)) == house_id, "home_id")
	_fcheck(int(focus_state.get("workplace_id", -1)) == workplace_id, "workplace_id")
	_fcheck(house_id != workplace_id
		and home_center.size() == 3 and work_center.size() == 3
		and not Vector3(home_center[0], home_center[1], home_center[2]).is_equal_approx(
			Vector3(work_center[0], work_center[1], work_center[2])), "distinct")
	_fcheck(card.action_text("home") == "Focus home", "home_label")
	_fcheck(card.action_text("workplace") == "Focus workplace", "workplace_label")
	_fcheck(card.actions_title_text() == "Actions", "actions_title")
	_fcheck(card.action_enabled("home") and card.action_enabled("workplace"), "enabled")
	_fcheck(card.action_reason("home") == "" and card.action_reason("workplace") == "",
		"no_reason")
	# Buttons are focusable and the wired ring reaches them from Close.
	_fcheck(card.focus_panel() and card._close_button.has_focus(), "close_focus")
	var home_button: Button = card.action_button("home")
	var work_button: Button = card.action_button("workplace")
	_fcheck(home_button != null and work_button != null, "buttons")
	_fcheck(card._close_button.focus_next == home_button.get_path()
		and card._close_button.focus_neighbor_top == work_button.get_path(),
		"close_ring")
	_fcheck(card.focus_action("home") and home_button.has_focus(), "home_focusable")
	_fcheck(card.focus_action("workplace") and work_button.has_focus(),
		"work_focusable")
	# Real Tab and D-pad Up from Close reach the focusable action buttons.
	card.focus_panel()
	var tab_key := InputEventKey.new()
	tab_key.physical_keycode = KEY_TAB
	tab_key.keycode = KEY_TAB
	tab_key.pressed = true
	world.get_viewport().push_input(tab_key)
	_fcheck(home_button.has_focus(), "tab_from_close")
	card.focus_panel()
	var dpad_up := InputEventJoypadButton.new()
	dpad_up.button_index = JOY_BUTTON_DPAD_UP
	dpad_up.pressed = true
	world.get_viewport().push_input(dpad_up)
	var dpad_release := InputEventJoypadButton.new()
	dpad_release.button_index = JOY_BUTTON_DPAD_UP
	dpad_release.pressed = false
	world.get_viewport().push_input(dpad_release)
	_fcheck(work_button.has_focus(), "dpad_from_close")

	# Non-reduced motion: Enter on the focused button starts the existing
	# eased camera fly-to and records the resolved target.
	var away := Vector3(620.0, 0.0, 620.0)
	MenuSettings.apply_reduced_motion(false)
	world.mayor_camera.set_reduced_motion(false)
	world.mayor_camera.focus(away, 80.0)
	_fcheck(card.focus_action("home"), "enter_focus")
	var enter_key := InputEventKey.new()
	enter_key.physical_keycode = KEY_ENTER
	enter_key.pressed = true
	world._unhandled_input(enter_key)
	var enter_record: Dictionary = world.last_citizen_focus()
	_fcheck(bool(enter_record.get("ok", false))
		and str(enter_record.get("target", "")) == "home"
		and int(enter_record.get("placement_id", -1)) == house_id, "enter_home")
	_fcheck(not bool(enter_record.get("instant", true))
		and world.mayor_camera.is_view_easing(), "enter_eases")
	_fcheck(card.is_open() and card.visible, "enter_keeps_open")
	_fcheck(world.selected_id == house_id, "enter_keeps_selection")
	_fcheck(card.status_text().length() <= A11Y_LIVE_MAX
		and card.status_text() != "", "enter_status")
	_fcheck(_pseudo_length(card.status_text()) <= A11Y_LIVE_MAX, "enter_status_pseudo")
	world.mayor_camera.cancel_view_ease()
	world.mayor_camera.focus(away, 80.0)

	# Reduced motion: pad A on the focused Focus home button snaps instantly to
	# the home centre. The card stays open and live.
	MenuSettings.apply_reduced_motion(true)
	world.mayor_camera.set_reduced_motion(true)
	_fcheck(card.focus_action("home"), "pad_focus_home")
	_fcheck(world._dispatch_gamepad("ui_accept"), "pad_accept_home")
	var pad_record: Dictionary = world.last_citizen_focus()
	_fcheck(bool(pad_record.get("ok", false))
		and str(pad_record.get("target", "")) == "home"
		and int(pad_record.get("placement_id", -1)) == house_id
		and bool(pad_record.get("instant", false)), "pad_home_record")
	_fcheck(not world.mayor_camera.is_view_easing(), "pad_no_tween")
	_fcheck(_center_close(world.mayor_camera.target, home_center), "pad_home_center")
	_fcheck(card.is_open() and card.visible and world.selected_id == house_id,
		"pad_keeps_open")

	# Space on the focused Focus workplace button snaps to the distinct real
	# workplace centre; then a click on Focus home returns to the home centre.
	_fcheck(card.focus_action("workplace"), "space_focus_work")
	var space_key := InputEventKey.new()
	space_key.physical_keycode = KEY_SPACE
	space_key.pressed = true
	world._unhandled_input(space_key)
	var work_record: Dictionary = world.last_citizen_focus()
	_fcheck(bool(work_record.get("ok", false))
		and str(work_record.get("target", "")) == "workplace"
		and int(work_record.get("placement_id", -1)) == workplace_id
		and bool(work_record.get("instant", false)), "space_work_record")
	_fcheck(_center_close(world.mayor_camera.target, work_center), "space_work_center")
	_fcheck(card.is_open() and card.visible
		and card.get_state().get("id", -1) == selected_citizen.get("id", -2),
		"space_keeps_open")
	_fcheck(card.press_action("home"), "click_home")
	var click_record: Dictionary = world.last_citizen_focus()
	_fcheck(bool(click_record.get("ok", false))
		and str(click_record.get("target", "")) == "home"
		and _center_close(world.mayor_camera.target, home_center), "click_home_center")
	_fcheck(card.is_open() and card.visible, "click_keeps_open")
	var focus_checksums := _checksums(world)
	_fcheck(card.focus_action("workplace") and card.press_action("workplace"), "click_work")
	_fcheck(_center_close(world.mayor_camera.target, work_center), "click_work_center")
	_fcheck(_same_checksums(focus_checksums, _checksums(world)), "focus_readonly")

	# Missing/unresolved ids disable the action with a clear localized reason
	# and never move the camera.
	var before_missing: Vector3 = world.mayor_camera.target
	card.refresh(unassigned_state)
	_fcheck(not card.action_enabled("workplace"), "unassigned_disabled")
	_fcheck(card.action_reason("workplace") != "" and not card.action_reason("workplace").begins_with("!"),
		"unassigned_reason")
	_fcheck(not card.press_action("workplace") and world.mayor_camera.target.is_equal_approx(before_missing),
		"unassigned_no_move")
	_fcheck(card.action_enabled("home"), "unassigned_home_kept")
	world._update_citizen_detail()
	var no_home_state: Dictionary = world._citizen_detail_state(selected_citizen)
	no_home_state.erase("home_id")
	var no_home_missing: Dictionary = no_home_state.get("missing", {})
	no_home_missing["home"] = "base.ui.citizen_detail.missing.no_home"
	no_home_state["missing"] = no_home_missing
	var no_home_actions: Dictionary = no_home_state.get("action_missing", {})
	no_home_actions["home"] = "base.ui.citizen_detail.missing.no_home"
	no_home_state["action_missing"] = no_home_actions
	card.refresh(no_home_state)
	_fcheck(not card.action_enabled("home"), "no_home_disabled")
	_fcheck(card.action_reason("home") != ""
		and card.action_reason("home") != card.action_reason("workplace")
		and not card.action_reason("home").begins_with("!"), "no_home_reason")
	_fcheck(card.action_enabled("workplace"), "no_home_workplace_kept")
	_fcheck(not card.press_action("home") and world.mayor_camera.target.is_equal_approx(before_missing),
		"no_home_no_move")
	world._update_citizen_detail()

	# Placement disappearance: the stale enabled button refuses without moving
	# the camera, then the refresh disables it with a reason. The card stays
	# open and the home action remains usable.
	world.mayor_camera.focus(away, 80.0)
	before_missing = world.mayor_camera.target
	var removed: bool = bool(world.core.world_remove_placement(workplace_id))
	_fcheck(removed, "removed")
	_fcheck(card.action_enabled("workplace"), "stale_enabled")
	_fcheck(card.press_action("workplace"), "stale_pressed")
	var refuse_record: Dictionary = world.last_citizen_focus()
	_fcheck(not bool(refuse_record.get("ok", true))
		and str(refuse_record.get("target", "")) == "workplace"
		and int(refuse_record.get("placement_id", -1)) == workplace_id
		and str(refuse_record.get("reason", "")) != "", "refuse_record")
	_fcheck(world.mayor_camera.target.is_equal_approx(before_missing), "refuse_no_move")
	_fcheck(card.is_open() and card.visible and world.selected_id == house_id,
		"refuse_keeps_open")
	_fcheck(not card.action_enabled("workplace"), "refuse_disabled")
	_fcheck(card.action_reason("workplace") != ""
		and not card.action_reason("workplace").begins_with("!"), "refuse_reason")
	_fcheck(card.action_enabled("home"), "refuse_home_kept")
	_fcheck(card.focus_inside(), "refuse_keeps_focus")
	world._update_citizen_detail()
	_fcheck(not card.action_enabled("workplace") and card.action_reason("workplace") != "",
		"refresh_disabled")
	_fcheck(card.focus_action("home") and card.press_action("home")
		and _center_close(world.mayor_camera.target, home_center), "home_after_refuse")
	_fcheck(card.status_text().length() <= A11Y_LIVE_MAX
		and _pseudo_length(card.status_text()) <= A11Y_LIVE_MAX, "status_bounds")
	_fcheck((snapshot.get("actions", {}) as Dictionary).size() == 2, "snapshot_actions")
	MenuSettings.apply_reduced_motion(false)
	world.mayor_camera.set_reduced_motion(false)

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

	if status == "ok" and _focus_status == "ok":
		print(
			"CITIZEN_DETAIL status=ok checks=%d hidden=1 select=1 fields=1 missing=1 close=1 pad=1 readonly=1 i18n=1"
			% checks)
		print(
			"CITIZEN_ASSIGN status=ok checks=%d job=1 commute=1 unassigned=1 pad=1 i18n=1"
			% checks)
		print(
			"CITIZEN_FOCUS status=ok checks=%d home=1 work=1 missing=1 refuse=1 readonly=1 pad=1 i18n=1"
			% _focus_checks)
		world.get_tree().quit(0)
	else:
		if status != "ok":
			print("CITIZEN_DETAIL status=error checks=%d reason=%s" % [checks, status])
		if _focus_status != "ok":
			print("CITIZEN_FOCUS status=error checks=%d reason=%s" % [_focus_checks, _focus_status])
		world.get_tree().quit(1)
