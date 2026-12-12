extends RefCounted

## Headless contract for the post-build first-hour guide (docs/94, docs/100).
##
## Drives the real `world_placement.tscn` instance: a bridge road, a real
## Cottage placement and construction, a real Workshop placement, the actual
## utility cycle that adds water and power, the actual service cycle that adds a
## school, and the real dashboard that renders the treasury. No step is
## satisfied by a stubbed flag: water/power/school are read from the live
## utility/service stores and their radii, and the budget step from the
## dashboard's treasury block (there is no separate monthly-budget panel on this
## branch).
##
## Also asserts per-slot completion persistence, Reset, EN/DE copy, the bounded
## per-step screen-reader labels with a live progress region, and pad focus.
##
## Prints exactly:
##   FIRST_HOUR_SERVICE status=ok checks=<n> steps=8 water=1 service=1 budget=1 persist=1 reset=1 pad=1

const FirstHourGuide = preload("res://first_hour_guide.gd")


func run(world) -> void:
	var checks := 0
	var status := "ok"
	var water_ok := false
	var service_ok := false
	var budget_ok := false
	var persist_ok := false
	var reset_ok := false
	var pad_ok := false
	var guide = world.first_hour_guide
	if guide == null:
		push_error("First-hour service smoke failed: guide")
		print("FIRST_HOUR_SERVICE status=error checks=0 problem=guide")
		world.get_tree().quit(1)
		return

	# Deterministic profile: a fresh guide, no dismissal, no stored steps.
	FirstHourGuide.clear_dismissal()
	FirstHourGuide.clear_stored(0)
	AppState.selected_slot = 1
	guide.set_slot(1)
	checks += 1
	if not world._start_first_hour_guide() or not guide.is_open():
		status = "start"
	checks += 1
	if guide.step_count() != 8 \
			or guide.step_id(5) != "water" \
			or guide.step_id(6) != "service" \
			or guide.step_id(7) != "budget":
		status = "steps"

	# A real road, the real Cottage starter, and one completed home.
	checks += 1
	if not world._add_road(180, 125, 200, 125):
		status = "road"
	checks += 1
	if not world._refresh_starter_order():
		status = "starter_order"
	var cottage_index: int = world.starter_ids.find("base:cottage")
	checks += 1
	if cottage_index < 0 or not world._select_starter(cottage_index, false):
		status = "hut_select"
	world.target_x = 169.0
	world.target_z = 125.0
	world.rotation_deg = 0
	world._refresh_preview(true)
	checks += 1
	if not world.preview_valid or not world._place_at_target():
		status = "hut_place"

	# A real Workshop near the home: utilities and civic sites attach to a
	# completed job building, and their radii cover the home.
	checks += 1
	var workshop_index: int = world.starter_ids.find("base:workshop")
	if workshop_index < 0 or not world._select_starter(workshop_index, false):
		status = "workshop_select"
	var workshop_placed := false
	for cell in [Vector2i(181, 139), Vector2i(155, 125), Vector2i(183, 153)]:
		world.target_x = float(cell.x)
		world.target_z = float(cell.y)
		world.rotation_deg = 0
		world._refresh_preview(true)
		if world.preview_valid and world._place_at_target():
			workshop_placed = true
			break
	checks += 1
	if not workshop_placed:
		status = "workshop_place"

	# The real construction and household tick: both buildings complete and
	# the cottage fills with residents.
	checks += 1
	world._advance_construction(1000.0)
	world._advance_construction(1000.0)
	world._refresh_first_hour_guide()
	if int(world.core.city_summary().get("population", 0)) < 1:
		status = "population"

	# Select the completed workshop and run the real U shortcut twice.
	var workshop_id := _find_job_id(world)
	checks += 1
	if workshop_id < 0 or not world._select_placement(workshop_id):
		status = "workshop_select_live"
	# Show me has a stable target here: it selects the nearest job building.
	checks += 1
	world._clear_selection()
	if not guide.press_action(5) or world.selected_id != workshop_id:
		status = "show_me"
	world._select_placement(workshop_id)
	world._cycle_utility()
	world._cycle_utility()
	world._refresh_first_hour_guide()
	var coverage: Dictionary = world._first_hour_coverage_state()
	water_ok = bool(coverage.get("water", false)) and bool(coverage.get("power", false)) \
		and (coverage.get("homes", []) as Array).size() > 0
	checks += 1
	if not water_ok or not guide.step_done(5):
		status = "water_step"

	# The real K shortcut attaches a school to the same job building.
	world._select_placement(workshop_id)
	world._cycle_service()
	world._refresh_first_hour_guide()
	coverage = world._first_hour_coverage_state()
	service_ok = bool(coverage.get("service", false)) \
		and (coverage.get("homes", []) as Array).size() > 0
	checks += 1
	if not service_ok or not guide.step_done(6):
		status = "service_step"

	# The budget row's Show me opens the real dashboard, whose treasury block
	# (F1) is this branch's finance surface. There is no separate monthly panel.
	checks += 1
	if not guide.press_action(7):
		status = "budget_show_me"
	var treasury_heading: String = world.i18n.t("base.ui.dashboard.section.treasury")
	budget_ok = world.dashboard_visible and world.dashboard_text != null \
		and world.dashboard_text.text.contains(treasury_heading) \
		and guide.step_done(7)
	if not budget_ok:
		status = "budget_step"
	world._toggle_dashboard()

	# Completion is stored per save slot in the objective store.
	checks += 1
	var stored: Array = FirstHourGuide.load_completed(1)
	persist_ok = stored.has("water") and stored.has("service") and stored.has("budget")
	if not persist_ok:
		status = "persist"

	# A second card on the same slot starts from the stored completions even
	# with an all-false live snapshot. Reset then clears them.
	var clone = FirstHourGuide.new()
	clone.configure(world.i18n)
	clone.set_slot(1)
	world.ui_layer.add_child(clone)
	clone.open()
	var false_state := {
		"road": false,
		"hut": false,
		"commit": false,
		"finish": false,
		"residents": false,
		"water": false,
		"service": false,
		"budget": false,
	}
	clone.refresh(false_state)
	checks += 1
	if not clone.step_done(5) or not clone.step_done(6) or not clone.step_done(7):
		status = "persist_reload"
	clone.reset()
	reset_ok = not clone.step_done(5) and not clone.step_done(6) \
		and not clone.step_done(7) and FirstHourGuide.load_completed(1).is_empty()
	checks += 1
	if not reset_ok:
		status = "reset"
	clone.queue_free()

	# Reset on the live card re-derives only real simulation truth: water and
	# the school still exist, the treasury acknowledgement is gone.
	guide.reset()
	world._refresh_first_hour_guide()
	checks += 1
	if not guide.step_done(5) or not guide.step_done(6) or guide.step_done(7):
		status = "reset_live"

	# Screen-reader labels: eight rows, a live progress region, bounded text.
	checks += 1
	var snapshot: Dictionary = guide.accessibility_snapshot()
	var a11y_ok: bool = str((snapshot.get("title", {}) as Dictionary).get("name", "")) != ""
	a11y_ok = a11y_ok and (snapshot.get("rows", []) as Array).size() == 8
	a11y_ok = a11y_ok \
		and int((snapshot.get("progress", {}) as Dictionary).get("live", 0)) == 1
	for row in snapshot.get("rows", []):
		var entry: Dictionary = row
		if str(entry.get("name", "")).is_empty():
			a11y_ok = false
		if str(entry.get("description", "")).length() > 160:
			a11y_ok = false
	if str((snapshot.get("reset", {}) as Dictionary).get("name", "")).is_empty():
		a11y_ok = false
	if not a11y_ok:
		status = "a11y"

	# EN/DE parity on the three new steps.
	checks += 1
	var en_title: String = guide.step_title(5)
	var en_hint: String = guide.step_hint(5)
	world.i18n.set_locale("de")
	guide.configure(world.i18n)
	var de_title: String = guide.step_title(5)
	var de_hint: String = guide.step_hint(5)
	world.i18n.set_locale("en")
	guide.configure(world.i18n)
	if de_title.is_empty() or de_title == en_title or de_hint.is_empty() or de_hint == en_hint:
		status = "locale"

	# Pad/keyboard: the guide dispatcher focuses the card, a Show me link is
	# focusable, and B/Esc releases focus without dismissing or pausing.
	checks += 1
	if not world._dispatch_gamepad("guide") or not guide.focus_inside():
		status = "pad_focus"
	checks += 1
	pad_ok = guide.focus_action("budget") and guide.focus_owner_path() != ""
	pad_ok = pad_ok and guide.handle_action("ui_cancel")
	if not pad_ok:
		status = "pad_action"
	checks += 1
	if world.get_tree().paused:
		status = "paused"

	if status == "ok":
		print(
			"FIRST_HOUR_SERVICE status=ok checks=%d steps=%d water=%d service=%d budget=%d persist=%d reset=%d pad=%d"
			% [
				checks,
				guide.step_count(),
				1 if water_ok else 0,
				1 if service_ok else 0,
				1 if budget_ok else 0,
				1 if persist_ok else 0,
				1 if reset_ok else 0,
				1 if pad_ok else 0,
			]
		)
		world.get_tree().quit(0)
	else:
		push_error("First-hour service smoke failed: %s" % status)
		print("FIRST_HOUR_SERVICE status=error checks=%d problem=%s" % [checks, status])
		world.get_tree().quit(1)


func _find_job_id(world) -> int:
	var placements: Dictionary = world.core.world_placements()
	for placement in placements.get("placements", []):
		if int(placement.get("job_slots", 0)) > 0:
			return int(placement.get("id", -1))
	return -1
