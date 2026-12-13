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

const MenuSettings = preload("res://menu_settings.gd")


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
	a11y_ok = a11y_ok and (snapshot.get("rows", []) as Array).size() == 11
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

	# 6. EN/DE parity of the card chrome, rows, phase, kind, and trade.
	checks += 1
	var en_title: String = panel.title_text()
	var en_kind: String = panel.row_value("kind")
	world.i18n.set_locale("de")
	panel.configure(world.i18n)
	world._update_building_detail()
	var de_title: String = panel.title_text()
	var de_kind: String = panel.row_value("kind")
	var de_phase: String = panel.row_value("phase")
	if de_title == en_title or de_kind == en_kind or de_phase == phase_value \
			or de_title != "Gebäudedetails" or de_kind != "Wohngebäude" \
			or not de_phase.contains("Vermessung"):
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
	missing_ok = missing_ok and panel.row_missing("services") and panel.row_reason("services") != ""
	missing_ok = missing_ok and panel.row_value("inspection") == "—" and panel.row_value("services") == "—"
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

	if status != "ok":
		failure = status
	if failure == "":
		print(
			"BUILDING_DETAIL status=ok checks=%d phases=1 crew=1 materials=1 occupancy=1 missing=1 pad=1 focus=1"
			% checks)
		world.get_tree().quit(0)
	else:
		_print_failure(checks, failure, world)


func _print_failure(checks: int, reason: String, world) -> void:
	print("BUILDING_DETAIL status=error checks=%d reason=%s" % [checks, reason])
	world.get_tree().quit(1)
