extends RefCounted

## Headless contract for the read-only selected-building detail card
## (docs/100, docs/101).
##
## Drives the real `world_placement.tscn`: selects the Cottage starter, places
## it through `_place_at_target()`, selects the new placement, and reads the
## card the world actually shows. It checks the D-023 phase list, the real
## construction crew/material record, the missing-field reasons, the
## population-derived occupancy after the site completes, EN/DE copy, bounded
## screen-reader labels, Reduced-motion instant reveal, and the keyboard/pad
## close-and-return-to-selection path.
##
## The card is read-only: the smoke compares world, construction, and population
## checksums across repeated refreshes.
##
## Prints exactly:
##   BUILDING_DETAIL status=ok checks=<n> phases=1 crew=1 materials=1 occupancy=1 missing=1 pad=1 focus=1
##   BUILDING_SERVICES status=ok checks=<n> water=1 power=1 waste=1 school=1 clinic=1 police=1 fire=1 missing=1 readonly=1 pad=1 i18n=1

const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const SERVICE_NETWORKS := ["water", "power", "waste", "school", "clinic", "police", "fire"]
const SERVICE_A11Y_LIMIT := 120
const WORKSHOP_SPOTS := [
	Vector2i(181, 139), Vector2i(155, 125), Vector2i(183, 153), Vector2i(155, 153),
	Vector2i(181, 109), Vector2i(157, 109), Vector2i(169, 141), Vector2i(169, 109),
]
var _service_checks := 0
var _service_failure := ""


func _service_ok(condition: bool, label: String) -> bool:
	_service_checks += 1
	if not condition and _service_failure == "":
		_service_failure = label
	return condition


func run(world) -> void:
	var checks := 0
	var status := "ok"
	var failure := ""

	var panel = world.building_detail
	if panel == null:
		print("BUILDING_DETAIL status=error checks=0 problem=panel")
		world.get_tree().quit(1)
		return

	# 1. Place the real Cottage starter and select it. Placement does not select
	# on its own, so the right-click path is represented by `_select_placement`.
	checks += 1
	if not world._refresh_starter_order():
		status = "starter_order"
	var cottage: int = world.starter_ids.find("base:cottage")
	checks += 1
	if cottage < 0 or not world._select_starter(cottage, false):
		status = "starter_select"
	world.target_x = 169.0
	world.target_z = 125.0
	world.rotation_deg = 0
	world._refresh_preview(true)
	checks += 1
	if not world.preview_valid or not world._place_at_target():
		status = "place"
	var placements: Array = world.core.world_placements().get("placements", [])
	checks += 1
	if placements.size() != 1:
		status = "placement_count"
		_print_failure(checks, failure if failure != "" else status, world)
		return
	var id := int(placements[0].get("id", -1))
	checks += 1
	if id < 0 or not world._select_placement(id) or not panel.is_open():
		status = "select"
		_print_failure(checks, status, world)
		return

	# 2. Identity, footprint, and the full D-023 phase list.
	checks += 1
	if not panel.heading_text().contains("Cottage") or panel.row_value("kind") != "Residential":
		status = "identity"
	checks += 1
	if panel.row_value("footprint") != "6.4 × 6.4 m":
		status = "footprint"
	checks += 1
	var phase_value: String = panel.row_value("phase")
	if not phase_value.begins_with("Phase 1 of 7") or not phase_value.contains("Survey"):
		status = "phase"
	checks += 1
	var strip: String = panel.phase_strip_text()
	for label in ["Survey", "Foundation", "Structure", "Envelope", "Utilities", "Finish", "Inspection", "Complete"]:
		if not strip.contains(label):
			status = "phase_list"
	checks += 1
	if not strip.contains("[Survey]"):
		status = "phase_current"

	# 3. Real construction state: trade/headcount and outstanding materials.
	checks += 1
	var crew: String = panel.row_value("crew")
	if crew == "—" or not crew.contains("·") or not crew.contains("/"):
		status = "crew"
	checks += 1
	var materials: String = panel.row_value("materials")
	if materials == "—" or not materials.contains("L delivered") \
			or not materials.contains("L outstanding"):
		status = "materials"
	checks += 1
	if panel.row_missing("crew") or panel.row_missing("materials"):
		status = "construction_present"

	# 4. Read-only: repeated card refreshes do not move any store checksum.
	checks += 1
	var world_checksum := str(world.core.world_placement_checksum())
	var construction_checksum := str(world.core.construction_sites().get("checksum", ""))
	var population_checksum := str(world.core.population_state().get("checksum", ""))
	for _i in range(3):
		world._update_building_detail()
	checks += 1
	if str(world.core.world_placement_checksum()) != world_checksum \
			or str(world.core.construction_sites().get("checksum", "")) != construction_checksum \
			or str(world.core.population_state().get("checksum", "")) != population_checksum:
		status = "read_only"

	# 5. Bounded screen-reader labels for the title, rows, and Close control.
	checks += 1
	var snapshot: Dictionary = panel.accessibility_snapshot()
	var a11y_ok: bool = str((snapshot.get("title", {}) as Dictionary).get("name", "")) != ""
	a11y_ok = a11y_ok and str((snapshot.get("title", {}) as Dictionary).get("description", "")).length() <= 200
	a11y_ok = a11y_ok and str((snapshot.get("close", {}) as Dictionary).get("name", "")) != ""
	a11y_ok = a11y_ok and (snapshot.get("rows", []) as Array).size() == 19
	for row in snapshot.get("rows", []):
		var entry: Dictionary = row
		if str(entry.get("name", "")).is_empty():
			a11y_ok = false
		if str(entry.get("name", "")).length() > SERVICE_A11Y_LIMIT:
			a11y_ok = false
		if str(entry.get("description", "")).length() > 200:
			a11y_ok = false
		if str(entry.get("reason", "")).length() > 200:
			a11y_ok = false
	if not a11y_ok:
		status = "a11y"

	# 6. EN/DE parity of the card chrome, rows, phase, kind, and trade.
	checks += 1
	var en_title: String = panel.title_text()
	var en_kind: String = panel.row_value("kind")
	var en_service_reason: String = panel.row_reason("service_water")
	world.i18n.set_locale("de")
	panel.configure(world.i18n)
	world._update_building_detail()
	var de_title: String = panel.title_text()
	var de_kind: String = panel.row_value("kind")
	var de_phase: String = panel.row_value("phase")
	var de_service_reason: String = panel.row_reason("service_water")
	if de_title == en_title or de_kind == en_kind or de_phase == phase_value \
			or de_title != "Gebäudedetails" or de_kind != "Wohngebäude" \
			or not de_phase.contains("Vermessung") \
			or en_service_reason == "" or de_service_reason == "" \
			or en_service_reason == de_service_reason:
		status = "locale"
	world.i18n.set_locale("en")
	panel.configure(world.i18n)
	world._update_building_detail()
	checks += 1
	if panel.title_text() != "Building details" or panel.row_value("kind") != "Residential":
		status = "locale_restore"

	# 7. Reduced motion: close and reopen creates no Tween.
	checks += 1
	MenuSettings.apply_reduced_motion(true)
	panel.close()
	var reopened: bool = world._show_building_detail()
	var instant: bool = panel.last_reveal_instant()
	MenuSettings.apply_reduced_motion(false)
	if not reopened or not instant:
		status = "reduced_motion"

	# 8. Occupancy and missing reasons on a finished building.
	checks += 1
	world._advance_construction(1000.0)
	for _step in range(4):
		if bool(world._construction_site_for(id).get("complete", false)):
			break
		world._advance_construction(1000.0)
	checks += 1
	if not bool(world._construction_site_for(id).get("complete", false)):
		status = "finish"
	checks += 1
	world._update_building_detail()
	var occupancy: String = panel.row_value("occupancy")
	if panel.row_missing("occupancy") or occupancy == "—" or not occupancy.contains("Residents"):
		status = "occupancy"
	checks += 1
	if panel.row_value("phase") != "Complete" or not panel.phase_strip_text().contains("[Complete]"):
		status = "complete_phase"
	checks += 1
	var missing_ok: bool = panel.row_missing("inspection") and panel.row_reason("inspection") != ""
	missing_ok = missing_ok and panel.row_value("inspection") == "—"
	for network in SERVICE_NETWORKS:
		var field := "service_%s" % network
		missing_ok = missing_ok and panel.row_missing(field) \
			and panel.row_reason(field) != "" and panel.row_value(field) == "—"
	if not missing_ok:
		status = "missing"

	# 9. Keyboard/pad focus, close, and return to the building selection. The
	# selection stays live; only focus and the card visibility change.
	checks += 1
	if not world._dispatch_gamepad("detail") or not panel.focus_inside():
		status = "pad_focus"
	checks += 1
	if not world._dispatch_gamepad("ui_cancel") or panel.is_open():
		status = "pad_close"
	checks += 1
	if world.selected_id != id or not world.selection_box.visible:
		status = "selection_kept"
	checks += 1
	var owner: Control = world.get_viewport().gui_get_focus_owner()
	if owner == null or owner != world._build_pad:
		status = "focus_return"
	checks += 1
	world._show_building_detail()
	world._focus_building_detail()
	var esc := InputEventKey.new()
	esc.physical_keycode = KEY_ESCAPE
	esc.pressed = true
	world._unhandled_input(esc)
	if panel.is_open() or world.selected_id != id or not world.selection_box.visible:
		status = "esc_close"
	checks += 1
	world._show_building_detail()
	var e_key := InputEventKey.new()
	e_key.physical_keycode = KEY_E
	e_key.pressed = true
	world._unhandled_input(e_key)
	if not panel.focus_inside():
		status = "e_focus"
	checks += 1
	var b := InputEventKey.new()
	b.physical_keycode = KEY_B
	b.pressed = true
	world._unhandled_input(b)
	if panel.is_open():
		status = "b_close"
	checks += 1
	if world.selected_id != id:
		status = "selection_after_close"

	# 10. Per-building service connections: tracked uncovered and covered rows
	# for waste, utilities, and every civic service, with source names/counts,
	# EN/DE copy, bounded a11y names, Reduced-motion instant reveal, pad focus,
	# and unchanged store checksums.
	var service_status := _check_service_connections(world, panel, id)
	if service_status != "":
		if status == "ok":
			status = service_status

	if status != "ok":
		failure = status
	if failure == "":
		print(
			"BUILDING_DETAIL status=ok checks=%d phases=1 crew=1 materials=1 occupancy=1 missing=1 pad=1 focus=1"
			% checks)
		print(
			"BUILDING_SERVICES status=ok checks=%d water=1 power=1 waste=1 school=1 clinic=1 police=1 fire=1 missing=1 readonly=1 pad=1 i18n=1"
			% _service_checks)
		world.get_tree().quit(0)
	else:
		_print_failure(checks, failure, world)


func _print_failure(checks: int, reason: String, world) -> void:
	print("BUILDING_DETAIL status=error checks=%d reason=%s" % [checks, reason])
	world.get_tree().quit(1)


func _check_service_connections(world, panel, home_id: int) -> String:
	_service_checks = 0
	_service_failure = ""
	if not _service_ok(world._show_building_detail() and panel.is_open(), "services.open"):
		return _service_failure

	# A completed job building can host utility and civic service sites.
	var job_ids: Array = []
	for spot in WORKSHOP_SPOTS:
		if job_ids.size() >= 4:
			break
		var placed: Dictionary = _place_starter(world, "base:workshop", spot.x, spot.y)
		if bool(placed.get("ok", false)):
			job_ids.append(int((placed.get("placement", {}) as Dictionary).get("id", -1)))
	if not _service_ok(job_ids.size() == 4, "services.job_buildings"):
		return _service_failure
	world.core.construction_add_materials(1_000_000)
	for _step in range(8):
		world._advance_construction(1000.0)
		var all_done := true
		for job_id in job_ids:
			if not bool(world._construction_site_for(int(job_id)).get("complete", false)):
				all_done = false
		if all_done:
			break
	for job_id in job_ids:
		if not _service_ok(bool(world._construction_site_for(int(job_id)).get("complete", false)),
				"services.job_complete"):
			return _service_failure

	# Waste: a store with a policy but no landfill is tracked and uncovered; a
	# landfill at the home makes it connected with a source count but no name.
	var policy: Dictionary = world.core.waste_set_policy(SEED, 0.1)
	if not _service_ok(bool(policy.get("ok", false)), "services.waste_policy"):
		return _service_failure
	world._update_building_detail()
	if not _service_ok(panel.row_value("service_waste") == "Not covered"
			and not panel.row_missing("service_waste")
			and panel.row_reason("service_waste") == "", "services.waste_uncovered"):
		return _service_failure
	var landfill: Dictionary = world.core.waste_add_site(SEED, "landfill", 169.0, 125.0, 0)
	if not _service_ok(bool(landfill.get("ok", false)), "services.landfill"):
		return _service_failure
	world._update_building_detail()
	if not _service_ok(panel.row_value("service_waste") == "Connected · 1"
			and not panel.row_missing("service_waste"), "services.waste_connected"):
		return _service_failure

	# Utilities: adding water opens the utility store, so power is tracked and
	# uncovered until its own site exists; both then name the source building.
	var water: Dictionary = world.core.utility_add_site(SEED, int(job_ids[0]), "water")
	if not _service_ok(bool(water.get("ok", false)), "services.water_add"):
		return _service_failure
	world._update_building_detail()
	var water_name := _placement_name(world, int(job_ids[0]))
	if not _service_ok(water_name != ""
			and panel.row_value("service_water") == "Connected · %s" % water_name
			and panel.row_value("service_power") == "Not covered"
			and not panel.row_missing("service_power"), "services.water_power_uncovered"):
		return _service_failure
	var power: Dictionary = world.core.utility_add_site(SEED, int(job_ids[0]), "power")
	if not _service_ok(bool(power.get("ok", false)), "services.power_add"):
		return _service_failure
	world._update_building_detail()
	if not _service_ok(panel.row_value("service_power") == "Connected · %s" % water_name,
			"services.power_connected"):
		return _service_failure

	# Civic services: the first school site opens the store, so clinic/fire/
	# police are tracked and uncovered until each gets its own completed job
	# building; every connected row names its source building.
	var service_order := [
		["school", int(job_ids[0])],
		["clinic", int(job_ids[1])],
		["fire", int(job_ids[2])],
		["police", int(job_ids[3])],
	]
	for order_index in service_order.size():
		var entry: Array = service_order[order_index]
		var network: String = str(entry[0])
		var source_id: int = int(entry[1])
		var added: Dictionary = world.core.service_add_site(SEED, source_id, network)
		if not _service_ok(bool(added.get("ok", false)), "services.%s_add" % network):
			return _service_failure
		world._update_building_detail()
		var source_name := _placement_name(world, source_id)
		if not _service_ok(source_name != ""
				and panel.row_value("service_%s" % network) == "Connected · %s" % source_name
				and not panel.row_missing("service_%s" % network),
				"services.%s_connected" % network):
			return _service_failure
		for pending_index in range(order_index + 1, service_order.size()):
			var pending := str((service_order[pending_index] as Array)[0])
			var pending_field := "service_%s" % pending
			if not _service_ok(not panel.row_missing(pending_field)
					and panel.row_value(pending_field) == "Not covered"
					and panel.row_reason(pending_field) == "",
					"services.%s_tracked" % pending):
				return _service_failure

	# All seven rows are connected simultaneously and stay bounded.
	var snapshot: Dictionary = panel.accessibility_snapshot()
	var rows_by_id := {}
	for row in snapshot.get("rows", []):
		rows_by_id[str((row as Dictionary).get("id", ""))] = row
	for network in SERVICE_NETWORKS:
		var field := "service_%s" % network
		var row: Dictionary = rows_by_id.get(field, {})
		if not _service_ok(not panel.row_missing(field)
				and panel.row_value(field).begins_with("Connected")
				and panel.row_reason(field) == ""
				and str(row.get("name", "")) != ""
				and str(row.get("name", "")).length() <= SERVICE_A11Y_LIMIT
				and str(row.get("description", "")).length() <= 200,
				"services.%s_row" % network):
			return _service_failure

	# EN/DE copy differs and never leaks raw keys.
	var en_water: String = panel.row_value("service_water")
	var en_waste: String = panel.row_value("service_waste")
	world.i18n.set_locale("de")
	panel.configure(world.i18n)
	world._update_building_detail()
	var de_water: String = panel.row_value("service_water")
	var de_waste: String = panel.row_value("service_waste")
	if not _service_ok(de_water != en_water and de_waste != en_waste \
			and de_water.contains("Verbunden") and de_waste.contains("Verbunden") \
			and not de_water.contains("!base.ui.") \
			and not de_waste.contains("!base.ui."), "services.i18n"):
		world.i18n.set_locale("en")
		panel.configure(world.i18n)
		world._update_building_detail()
		return _service_failure
	world.i18n.set_locale("en")
	panel.configure(world.i18n)
	world._update_building_detail()

	# Read-only: repeated bridge queries and card refreshes leave every store
	# and placement checksum unchanged.
	var before := {
		"world": str(world.core.world_placement_checksum()),
		"construction": str(world.core.construction_sites().get("checksum", "")),
		"population": str(world.core.population_state().get("checksum", "")),
		"utilities": str(world.core.utilities_checksum()),
		"services": str(world.core.services_checksum()),
		"waste": str(world.core.waste_state().get("checksum", 0)),
	}
	for _i in range(3):
		world.core.building_service_connections(SEED, home_id)
		world._update_building_detail()
	var unchanged := true
	for key in before.keys():
		var after := ""
		match key:
			"world":
				after = str(world.core.world_placement_checksum())
			"construction":
				after = str(world.core.construction_sites().get("checksum", ""))
			"population":
				after = str(world.core.population_state().get("checksum", ""))
			"utilities":
				after = str(world.core.utilities_checksum())
			"services":
				after = str(world.core.services_checksum())
			"waste":
				after = str(world.core.waste_state().get("checksum", 0))
		if after != str(before[key]):
			unchanged = false
	if not _service_ok(unchanged, "services.readonly"):
		return _service_failure

	# Reduced motion: closing and reopening still reveals instantly with the
	# connected rows intact.
	MenuSettings.apply_reduced_motion(true)
	panel.close()
	var reopened: bool = world._show_building_detail()
	var instant: bool = panel.last_reveal_instant()
	MenuSettings.apply_reduced_motion(false)
	if not _service_ok(reopened and instant
			and panel.is_open() and panel.row_value("service_water").begins_with("Connected"),
			"services.reduced_motion"):
		return _service_failure

	# Pad/keyboard focus is preserved after the service rows are populated.
	if not _service_ok(world._dispatch_gamepad("detail") and panel.focus_inside(),
			"services.pad_focus"):
		return _service_failure
	if not _service_ok(world._dispatch_gamepad("ui_cancel") and not panel.is_open()
			and world.selected_id == home_id and world.selection_box.visible,
			"services.pad_close"):
		return _service_failure
	return _service_failure


func _place_starter(world, starter_id: String, x: float, z: float) -> Dictionary:
	var blueprint: Dictionary = world.core.starter_blueprint(SEED, starter_id)
	if not bool(blueprint.get("ok", false)):
		return {}
	return world.core.world_place_blueprint(
		SEED, str(blueprint.get("path", "")), x, z, 0.0)


func _placement_name(world, placement_id: int) -> String:
	for placement in world.core.world_placements().get("placements", []):
		if int((placement as Dictionary).get("id", -1)) == placement_id:
			return str((placement as Dictionary).get("name", ""))
	return ""
