extends RefCounted

## Headless contract for the guided first hour (docs/94, docs/100).
##
## Drives the real `world_placement.tscn` instance: a bridge road, a real
## starter-blueprint selection and `_place_at_target()` commit, the construction
## tick to completion, a second real hut placement, and the actual household
## tick that moves residents in. No step is satisfied by a stubbed flag.
##
## Also asserts the New City-only gate, per-profile Skip persistence, EN/DE
## copy, bounded screen-reader labels, Reduced-motion instant reveal, the
## collapse control, and F11-style focus reachability.
##
## Prints exactly:
##   FIRST_HOUR status=ok checks=<n> steps=5 road=1 hut=1 commit=1 finish=1 residents=1 skip=1 pad=1

const FirstHourGuide = preload("res://first_hour_guide.gd")
const MenuSettings = preload("res://menu_settings.gd")


func run(world) -> void:
	var checks := 0
	var status := "ok"
	var failure := ""
	var guide = world.first_hour_guide
	if guide == null:
		push_error("First-hour guide smoke failed: guide")
		print("FIRST_HOUR status=error checks=0 problem=guide")
		world.get_tree().quit(1)
		return

	# The gate: New City yes, Resume no, a dismissed profile no.
	checks += 1
	var gate_ok: bool = world._first_hour_should_start(true, false, false)
	gate_ok = gate_ok and not world._first_hour_should_start(true, true, false)
	gate_ok = gate_ok and not world._first_hour_should_start(false, false, false)
	gate_ok = gate_ok and not world._first_hour_should_start(true, false, true)
	if not gate_ok:
		status = "gate"

	# Fresh profile, real guide start.
	FirstHourGuide.clear_dismissal()
	FirstHourGuide.clear_stored(0)
	checks += 1
	if not world._start_first_hour_guide() or not guide.is_open():
		status = "start"
	checks += 1
	if guide.step_count() != 8 or guide.step_id(0) != "road" or guide.step_done(0):
		status = "steps"

	# 1. Road: the real bridge road count.
	checks += 1
	if not world._add_road(180, 125, 200, 125):
		status = "road_place"
	world._refresh_first_hour_guide()
	checks += 1
	if not guide.step_done(0) or guide.active_index() != 1:
		status = "road_step"

	# 2. Hut: select the real Cottage starter package.
	checks += 1
	if not world._refresh_starter_order():
		status = "starter_order"
	var cottage_index: int = world.starter_ids.find("base:cottage")
	checks += 1
	if cottage_index < 0 or not world._select_starter(cottage_index, false):
		status = "hut_select"
	world._refresh_first_hour_guide()
	checks += 1
	if not guide.step_done(1):
		status = "hut_step"

	# 3. Commit: a real placement creates the construction site.
	world.target_x = 169.0
	world.target_z = 125.0
	world.rotation_deg = 0
	world._refresh_preview(true)
	checks += 1
	if not world.preview_valid or not world._place_at_target():
		status = "commit_place"
	world._refresh_first_hour_guide()
	checks += 1
	if not guide.step_done(2) or world._first_hour_hut_id < 0:
		status = "commit_step"

	# 4. Finish: the real construction tick completes the site.
	checks += 1
	world._advance_construction(1000.0)
	world._refresh_first_hour_guide()
	if not guide.step_done(3):
		status = "finish_step"

	# 5. Residents: one cottage holds 4, so place a real second hut and let the
	# household tick fill both homes to at least five.
	checks += 1
	if cottage_index < 0 or not world._select_starter(cottage_index, false):
		status = "second_hut_select"
	var second_placed := false
	for cell in [Vector2i(181, 139), Vector2i(155, 125), Vector2i(169, 111), Vector2i(183, 153)]:
		world.target_x = float(cell.x)
		world.target_z = float(cell.y)
		world.rotation_deg = 0
		world._refresh_preview(true)
		if world.preview_valid and world._place_at_target():
			second_placed = true
			break
	checks += 1
	if not second_placed:
		status = "second_hut_place"
	checks += 1
	world._advance_construction(1000.0)
	world._refresh_first_hour_guide()
	if not guide.step_done(4):
		status = "residents_step"
	checks += 1
	var population := int(world.core.city_summary().get("population", 0))
	if population < FirstHourGuide.RESIDENT_TARGET:
		status = "population"
	checks += 1
	if guide.is_complete() or not guide.progress_text().contains("5 of 8"):
		status = "complete"
	checks += 1
	if world._first_hour_toast_calls < 5:
		status = "toasts"

	# Screen-reader labels: eight rows, names present, every description bounded.
	checks += 1
	var snapshot: Dictionary = guide.accessibility_snapshot()
	var a11y_ok: bool = str((snapshot.get("title", {}) as Dictionary).get("name", "")) != ""
	a11y_ok = a11y_ok and (snapshot.get("rows", []) as Array).size() == 8
	for row in snapshot.get("rows", []):
		var entry: Dictionary = row
		if str(entry.get("name", "")).is_empty():
			a11y_ok = false
		if str(entry.get("description", "")).length() > 160:
			a11y_ok = false
	if str((snapshot.get("skip", {}) as Dictionary).get("name", "")).is_empty():
		a11y_ok = false
	if not a11y_ok:
		status = "a11y"

	# Funds dead-end: an unaffordable hut names the L loan and the cheaper Tent;
	# an affordable one stays silent. The real card renders the warning.
	checks += 1
	var unaffordable: String = world._first_hour_funds_advice({
		"id": "base:cottage",
		"resident_capacity": 4,
		"material_cost": 10000000.0,
	})
	var affordable: String = world._first_hour_funds_advice({
		"id": "base:cottage",
		"resident_capacity": 4,
		"material_cost": 12000.0,
	})
	if unaffordable.is_empty() or not unaffordable.contains("Press L") \
			or not unaffordable.contains("Tent") or not affordable.is_empty():
		status = "funds"
	guide.refresh({"advice": unaffordable})
	checks += 1
	if not guide.advice_visible() or not guide.advice_text().contains("Tent"):
		status = "funds_card"
	guide.refresh(world._first_hour_state())

	# EN/DE parity: the same surface renders different copy in each locale.
	checks += 1
	var en_title: String = guide.title_text()
	var en_hint: String = guide.step_hint(0)
	world.i18n.set_locale("de")
	guide.configure(world.i18n)
	var de_title: String = guide.title_text()
	var de_hint: String = guide.step_hint(0)
	world.i18n.set_locale("en")
	guide.configure(world.i18n)
	if de_title.is_empty() or de_title == en_title or de_hint.is_empty() or de_hint == en_hint:
		status = "locale"

	# Reduced motion: closing and reopening the card creates no Tween.
	checks += 1
	MenuSettings.apply_reduced_motion(true)
	guide.close()
	var reopened: bool = guide.open()
	var instant: bool = guide.last_reveal_instant()
	MenuSettings.apply_reduced_motion(false)
	if not reopened or not instant:
		status = "reduced_motion"

	# Pad/keyboard reachability: the pad dispatcher focuses the card, then
	# B/Esc releases it without dismissing.
	checks += 1
	if not world._dispatch_gamepad("guide") or not guide.focus_inside():
		status = "pad_focus"
	checks += 1
	if guide.focus_owner_path() == "" or not guide.handle_action("ui_cancel"):
		status = "pad_cancel"
	checks += 1
	guide.toggle_collapsed()
	var collapsed: bool = guide.is_collapsed() and not guide.step_hint(0).is_empty()
	guide.toggle_collapsed()
	if not collapsed or guide.is_collapsed():
		status = "collapse"

	# Skip guide writes the per-profile dismissal and closes permanently.
	checks += 1
	if not guide.skip():
		status = "skip"
	checks += 1
	if guide.is_open() or not FirstHourGuide.is_dismissed():
		status = "skip_persist"
	checks += 1
	if world._first_hour_should_start(true, false, FirstHourGuide.is_dismissed()):
		status = "skip_gate"

	# Next-steps Show me toasts use the existing next.show.* keys in EN and DE.
	checks += 1
	var show_ok := true
	for locale in ["en", "de"]:
		world.i18n.set_locale(str(locale))
		for id in ["services", "upgrade", "one_way", "terraform", "bus"]:
			world._on_first_hour_show_me(str(id))
			var expected_show: String = world.i18n.t(
				"base.ui.first_hour.next.show.%s" % str(id)
			)
			var shown: String = (
				world.campaign_toast.text
				if world.campaign_toast != null else ""
			)
			if shown != expected_show or shown.contains("!base.ui."):
				show_ok = false
	world.i18n.set_locale("en")
	if not show_ok:
		status = "next_show"

	if not failure.is_empty() and status == "ok":
		status = failure
	if status == "ok":
		print(
			"FIRST_HOUR status=ok checks=%d steps=5 road=1 hut=1 commit=1 finish=1 residents=1 skip=1 pad=1"
			% checks
		)
		world.get_tree().quit(0)
	else:
		push_error("First-hour guide smoke failed: %s" % status)
		print("FIRST_HOUR status=error checks=%d problem=%s" % [checks, status])
		world.get_tree().quit(1)
