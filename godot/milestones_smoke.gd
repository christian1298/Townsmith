extends RefCounted

## Headless contract for automatic population milestone rewards and the
## read-only F1 "Next milestone" progress row.
##
## Injects synthetic `milestones_state` payloads through the real world
## `apply_milestones_state` path, so the assertions cover the same toast,
## once-only guard, and EN/DE strings a live tick uses. It never grows a real
## population for the toast checks. The progress row is exercised with the
## real bridge payload (empty and populated), synthetic partial/ready/all-claimed
## states, unavailable/absent states, EN/DE copy, the dashboard open/close/photo
## hide lifecycle, pad focus-chain behavior, and unchanged checksums.
##
## Prints exactly:
##   MILESTONES status=ok checks=<n> once=1 empty=1 toast=1 i18n=1
##   MILESTONE_PROGRESS status=ok checks=<n> next=1 ready=1 complete=1 empty=1 readonly=1 pad=1 i18n=1

const MenuSettings = preload("res://menu_settings.gd")

const MILESTONE_ROWS := [
	["pop_100", 100, 500.0],
	["pop_500", 500, 2000.0],
	["pop_2000", 2000, 10000.0],
	["pop_10000", 10000, 50000.0],
	["pop_50000", 50000, 250000.0],
	["pop_250000", 250000, 1000000.0],
]


func _entry(id: String, threshold: int, claimed: bool, reward: float, available := false) -> Dictionary:
	return {
		"id": id,
		"threshold": threshold,
		"claimed": claimed,
		"available": available,
		"reward": reward,
		"name_key": "base.ui.milestone.%s" % id,
	}


func _state(entries: Array, population := 0, open := true) -> Dictionary:
	return {
		"ok": true,
		"open": open,
		"population": population,
		"milestones": entries,
	}


func _six_entries(claimed_count: int, available_id := "", reverse := false) -> Array:
	var entries: Array = []
	for index in MILESTONE_ROWS.size():
		var row: Array = MILESTONE_ROWS[index]
		var id := str(row[0])
		var claimed := index < claimed_count
		entries.append(_entry(
			id,
			int(row[1]),
			claimed,
			float(row[2]),
			not claimed and id == available_id
		))
	if reverse:
		entries.reverse()
	return entries


func _checksums(world) -> Dictionary:
	return {
		"world": str(world.core.world_placement_checksum()),
		"population": str(world.core.population_checksum()),
		"construction": str(world.core.construction_checksum()),
		"economy": str(world.core.economy_checksum()),
		"road": str(world.core.road_checksum()),
		"settlement": str(world.core.settlement_checksum()),
		"terrain": str(world.core.terrain_delta_checksum()),
	}


func _run_progress(world) -> Dictionary:
	var checks := 0
	var failure := ""
	var next_ok := false
	var ready_ok := false
	var complete_ok := false
	var empty_ok := false
	var readonly_ok := false
	var pad_ok := false
	var i18n_ok := false
	var previous_locale: String = world.i18n.locale()
	world.i18n.set_locale("en")
	var section_title: String = world.i18n.t("base.ui.dashboard.section.milestones")

	# Real bridge state with no population runtime is an honest empty state.
	checks += 1
	var real_empty: Dictionary = world.core.milestones_state(world.SEED)
	var real_empty_section: String = world._milestones_section(real_empty)
	if not bool(real_empty.get("ok", false)) \
			or bool(real_empty.get("open", true)) \
			or int(real_empty.get("population", -1)) != 0 \
			or (real_empty.get("milestones", []) as Array).size() != 6 \
			or not real_empty_section.contains("[b]%s[/b]" % section_title) \
			or not real_empty_section.contains("—") \
			or real_empty_section.contains("residents") \
			or real_empty_section.contains("claimed") \
			or real_empty_section.contains("!base.ui."):
		if failure.is_empty():
			failure = "real_empty"
	empty_ok = bool(real_empty.get("ok", false)) \
		and not bool(real_empty.get("open", true)) \
		and real_empty_section.contains("—") \
		and not real_empty_section.contains("residents") \
		and not real_empty_section.contains("!base.ui.")

	# Dashboard open/close/photo hide with the live read-only section. The
	# milestone row is a RichTextLabel info row, so it joins no focus control
	# and the existing pad focus chain stays on the Demand panel.
	var before_ui := _checksums(world)
	checks += 1
	var opened: bool = world._toggle_dashboard()
	var empty_dashboard_text: String = world.dashboard_text.text
	if not opened or not world.dashboard_panel.visible \
			or not empty_dashboard_text.contains("[b]%s[/b]\n—" % section_title) \
			or not empty_dashboard_text.contains("Next milestone") \
			or empty_dashboard_text.contains("!base.ui.") \
			or not world.demand_panel.has_row_focus() \
			or world.demand_panel.focused_index() != 0:
		if failure.is_empty():
			failure = "dashboard_empty"
	empty_ok = empty_ok and opened \
		and world.dashboard_panel.visible \
		and empty_dashboard_text.contains("[b]%s[/b]\n—" % section_title) \
		and not empty_dashboard_text.contains("!base.ui.")

	# Photo mode hides the whole dashboard (and its milestone row), then exit
	# restores the prior open dashboard.
	checks += 1
	var entered_photo: bool = world._toggle_photo_mode()
	var hidden_in_photo: bool = entered_photo \
		and world.photo_mode.is_active() \
		and not world.dashboard_panel.visible
	if not hidden_in_photo:
		if failure.is_empty():
			failure = "photo_hide"
	var exited_photo: bool = world._toggle_photo_mode()
	var restored_after_photo: bool = exited_photo \
		and not world.photo_mode.is_active() \
		and world.dashboard_panel.visible \
		and world.dashboard_text.text.contains(section_title)
	if not restored_after_photo:
		if failure.is_empty():
			failure = "photo_restore"
	pad_ok = hidden_in_photo and restored_after_photo

	# The info row is an added RichTextLabel section with no new nodes or
	# focusable control; the existing Demand panel still owns initial pad
	# focus, and pad cancel still closes the dashboard.
	checks += 1
	pad_ok = pad_ok \
		and not world.dashboard_text.has_focus() \
		and world.dashboard_text.get_child_count() == 0
	if not world.demand_panel.has_row_focus():
		world.demand_panel.focus_first()
	world._dispatch_gamepad("ui_cancel")
	pad_ok = pad_ok \
		and not world.dashboard_visible \
		and not world.dashboard_panel.visible
	if not pad_ok and failure.is_empty():
		failure = "pad"
	readonly_ok = _checksums(world) == before_ui
	checks += 1
	if not readonly_ok and failure.is_empty():
		failure = "readonly_ui"

	# Synthetic partial claimed: next unclaimed in threshold order, localized
	# name, threshold, clamped percent, remaining, and reward formatting.
	checks += 1
	var partial_state := _state(_six_entries(2), 750)
	var partial_section: String = world._milestones_section(partial_state)
	next_ok = partial_section.contains("[b]%s[/b]" % section_title) \
		and partial_section.contains("750 residents · 2 / 6 claimed") \
		and partial_section.contains("Small city (2,000)") \
		and partial_section.contains("2,000 residents") \
		and partial_section.contains("38%") \
		and partial_section.contains("1,250 to go") \
		and partial_section.contains("+10,000 funds") \
		and not partial_section.contains("!base.ui.")
	# Unordered payload still picks the lowest unclaimed threshold first.
	var reversed_section: String = world._milestones_section(
		_state(_six_entries(2, "", true), 750)
	)
	next_ok = next_ok and reversed_section == partial_section
	if not next_ok and failure.is_empty():
		failure = "next"
	checks += 1

	# Ready: both the bridge `available` flag and population >= threshold show
	# the clear Ready state without changing the claim.
	var ready_flagged_state := _state(_six_entries(0, "pop_100"), 120)
	var ready_flagged: String = world._milestones_section(ready_flagged_state)
	ready_ok = ready_flagged.contains("120 residents · 0 / 6 claimed") \
		and ready_flagged.contains("First hundred residents") \
		and ready_flagged.contains("100 residents") \
		and ready_flagged.contains("Ready") \
		and ready_flagged.contains("100%") \
		and ready_flagged.contains("+500 funds") \
		and not bool(ready_flagged_state["milestones"][0].get("claimed", true)) \
		and not ready_flagged.contains("!base.ui.")
	var ready_threshold_state := _state(_six_entries(0), 100)
	var ready_threshold: String = world._milestones_section(ready_threshold_state)
	ready_ok = ready_ok \
		and ready_threshold.contains("100 residents · 0 / 6 claimed") \
		and ready_threshold.contains("First hundred residents") \
		and ready_threshold.contains("100 residents") \
		and ready_threshold.contains("Ready") \
		and ready_threshold.contains("100%") \
		and not bool(ready_threshold_state["milestones"][0].get("claimed", true))
	if not ready_ok and failure.is_empty():
		failure = "ready"

	# All six claimed shows the all-reached state with no next line.
	checks += 1
	var complete_section: String = world._milestones_section(
		_state(_six_entries(6), 300000)
	)
	complete_ok = complete_section.contains("300,000 residents · 6 / 6 claimed") \
		and complete_section.contains("All milestones claimed.") \
		and not complete_section.contains("to go") \
		and not complete_section.contains("Ready") \
		and not complete_section.contains("!base.ui.")
	if not complete_ok and failure.is_empty():
		failure = "complete"

	# Absent/unloaded/empty/malformed payloads render `—`, never fabricated.
	checks += 1
	var empty_sections: Array = [
		world._milestones_section({}),
		world._milestones_section({"ok": false}),
		world._milestones_section({"ok": true, "open": false, "population": 0, "milestones": _six_entries(0)}),
		world._milestones_section(_state([], 5)),
		world._milestones_section({"ok": true, "open": true, "population": "bad", "milestones": _six_entries(0)}),
		world._milestones_section({"ok": true, "open": true, "population": 5, "milestones": [{"id": "", "threshold": 0}]}),
	]
	for empty_section in empty_sections:
		var text := str(empty_section)
		empty_ok = empty_ok \
			and text.contains("[b]%s[/b]" % section_title) \
			and text.contains("—") \
			and not text.contains("residents") \
			and not text.contains("claimed") \
			and not text.contains("+500") \
			and not text.contains("!base.ui.")
	if not empty_ok and failure.is_empty():
		failure = "empty"

	# Real populated bridge state: place and complete one house, move residents
	# in, and read the real milestone payload through the same section builder
	# and the live dashboard.
	checks += 1
	if not world._ensure_blueprint():
		if failure.is_empty():
			failure = "blueprint"
	else:
		var placed: Dictionary = world.core.world_place_blueprint(
			world.SEED, world.blueprint_path, world.FIXTURE_X, world.FIXTURE_Z, 0.0
		)
		var placed_id := int((placed.get("placement", {}) as Dictionary).get("id", -1))
		if not bool(placed.get("ok", false)) or placed_id < 0:
			if failure.is_empty():
				failure = "populated_place"
		else:
			world.core.construction_add_materials(100000)
			var completed := false
			for _step in 8:
				world.core.construction_tick(3600.0)
				if bool(world._construction_site_for(placed_id).get("complete", false)):
					completed = true
					break
			world.core.economy_tick(world.SEED, 1.0)
			for _step in 4:
				world.core.population_tick(world.SEED, 120.0)
				if int(world.core.population_state().get("population", 0)) > 0:
					break
			checks += 1
			var real_populated: Dictionary = world.core.milestones_state(world.SEED)
			var populated_population := int(real_populated.get("population", 0))
			var populated_section: String = world._milestones_section(real_populated)
			var populated_ok: bool = completed \
				and bool(real_populated.get("ok", false)) \
				and bool(real_populated.get("open", false)) \
				and populated_population > 0 \
				and not populated_section.contains("—") \
				and populated_section.contains(
					"%s residents · 0 / 6 claimed" % world.i18n.format_int(populated_population)
				) \
				and populated_section.contains("First hundred residents") \
				and populated_section.contains("100 residents") \
				and populated_section.contains("to go") \
				and populated_section.contains("+500 funds") \
				and not populated_section.contains("!base.ui.")
			if not populated_ok and failure.is_empty():
				failure = "real_populated"
			next_ok = next_ok and populated_ok

			# Live dashboard picks up the real populated payload as well.
			var before_live_ui := _checksums(world)
			var live_opened: bool = world._toggle_dashboard()
			var live_text: String = world.dashboard_text.text
			var live_ok: bool = live_opened \
				and live_text.contains("[b]%s[/b]" % section_title) \
				and live_text.contains("First hundred residents") \
				and live_text.contains(
					"%s residents · 0 / 6 claimed" % world.i18n.format_int(populated_population)
				) \
				and not live_text.contains("!base.ui.")
			world._toggle_dashboard()
			live_ok = live_ok and not world.dashboard_panel.visible
			live_ok = live_ok and _checksums(world) == before_live_ui
			next_ok = next_ok and live_ok
			if not live_ok and failure.is_empty():
				failure = "dashboard_populated"
			readonly_ok = readonly_ok and live_ok

	# EN/DE parity for the section, including localized milestone names and
	# locale-formatted numbers.
	checks += 1
	world.i18n.set_locale("de")
	var de_partial: String = world._milestones_section(partial_state)
	var de_complete: String = world._milestones_section(_state(_six_entries(6), 300000))
	var de_ready: String = world._milestones_section(ready_flagged_state)
	i18n_ok = de_partial.contains("Nächster Meilenstein") \
		and de_partial.contains("750 Bewohner · 2 / 6 eingelöst") \
		and de_partial.contains("Kleinstadt (2.000)") \
		and de_partial.contains("2.000 Bewohner") \
		and de_partial.contains("noch 1.250") \
		and de_partial.contains("+10.000 Staatskasse") \
		and de_partial != partial_section \
		and de_complete.contains("Alle Meilensteine eingelöst.") \
		and de_ready.contains("Bereit") \
		and not de_partial.contains("!base.ui.") \
		and not de_complete.contains("!base.ui.") \
		and not de_ready.contains("!base.ui.")
	if not i18n_ok and failure.is_empty():
		failure = "i18n"
	world.i18n.set_locale(previous_locale)

	return {
		"ok": failure.is_empty(),
		"failure": failure,
		"checks": checks,
		"next_ok": next_ok,
		"ready_ok": ready_ok,
		"complete_ok": complete_ok,
		"empty_ok": empty_ok,
		"readonly_ok": readonly_ok,
		"pad_ok": pad_ok,
		"i18n_ok": i18n_ok,
	}


func run(world) -> void:
	var checks := 0
	var status := "ok"
	var failure := ""
	var previous_locale: String = world.i18n.locale()
	world.i18n.set_locale("en")
	world.campaign_toast.visible = false
	world.campaign_toast_remaining = 0.0
	world._milestones_announced.clear()

	# Empty state is silent.
	checks += 1
	var shown: int = world.apply_milestones_state(_state([]))
	if shown != 0 or world.campaign_toast.visible:
		status = "empty"
		failure = "empty state toasted"

	# An unmet or unclaimed threshold shows nothing.
	checks += 1
	shown = world.apply_milestones_state(_state([
		_entry("pop_100", 100, false, 500.0),
	]))
	if shown != 0 or world.campaign_toast.visible:
		status = "unclaimed"
		failure = "unclaimed milestone toasted"

	# First claimed milestone toasts exactly once with the EN copy.
	checks += 1
	shown = world.apply_milestones_state(_state([
		_entry("pop_100", 100, true, 500.0),
	]))
	var expected_en := "Milestone reached: First hundred residents — +500 funds"
	if shown != 1 or not world.campaign_toast.visible or world.campaign_toast.text != expected_en:
		status = "toast"
		failure = "en toast %s" % world.campaign_toast.text

	checks += 1
	shown = world.apply_milestones_state(_state([
		_entry("pop_100", 100, true, 500.0),
	]))
	if shown != 0 or world.campaign_toast.text != expected_en:
		status = "once"
		failure = "replayed pop_100"

	# A second newly claimed threshold toasts on its own id.
	checks += 1
	shown = world.apply_milestones_state(_state([
		_entry("pop_100", 100, true, 500.0),
		_entry("pop_500", 500, true, 2000.0),
	]))
	if shown != 1 or world.campaign_toast.text != "Milestone reached: Growing town (500) — +2000 funds":
		status = "second"
		failure = "second toast %s" % world.campaign_toast.text

	# DE copy and a new id.
	world.i18n.set_locale("de")
	checks += 1
	shown = world.apply_milestones_state(_state([
		_entry("pop_2000", 2000, true, 10000.0),
	]))
	if shown != 1 or world.campaign_toast.text != "Meilenstein erreicht: Kleinstadt (2.000) — +10000 Staatskasse":
		status = "de"
		failure = "de toast %s" % world.campaign_toast.text

	# The toast history records each shown milestone (paused overlay list).
	checks += 1
	if world.toast_center.entries().is_empty():
		status = "history"
		failure = "toast history empty"

	world.i18n.set_locale(previous_locale)
	world.campaign_toast.visible = false
	world.campaign_toast_remaining = 0.0
	world._milestones_announced.clear()

	var progress := _run_progress(world)
	if not bool(progress.get("ok", false)):
		status = str(progress.get("failure", "progress"))
		failure = "milestone progress %s" % status

	if status != "ok":
		push_error("Milestone smoke failed: " + failure)
		print("MILESTONES status=error checks=%d problem=%s" % [checks, status])
		print("MILESTONE_PROGRESS status=error checks=%d problem=%s" % [
			int(progress.get("checks", 0)), status,
		])
		world.get_tree().quit(1)
		return
	print("MILESTONES status=ok checks=%d once=1 empty=1 toast=1 i18n=1" % checks)
	print("MILESTONE_PROGRESS status=ok checks=%d next=1 ready=1 complete=1 empty=1 readonly=1 pad=1 i18n=1" % int(progress.get("checks", 0)))
	world.get_tree().quit(0)
