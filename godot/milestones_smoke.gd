extends RefCounted

## Headless contract for automatic population milestone rewards.
##
## Injects synthetic `milestones_state` payloads through the real world
## `apply_milestones_state` path, so the assertions cover the same toast,
## once-only guard, and EN/DE strings a live tick uses. It never tries to grow
## real population.
##
## Prints exactly:
##   MILESTONES status=ok checks=<n> once=1 empty=1 toast=1 i18n=1

const MenuSettings = preload("res://menu_settings.gd")


func _entry(id: String, threshold: int, claimed: bool, reward: float) -> Dictionary:
	return {
		"id": id,
		"threshold": threshold,
		"claimed": claimed,
		"available": claimed,
		"reward": reward,
		"name_key": "base.ui.milestone.%s" % id,
	}


func _state(entries: Array) -> Dictionary:
	return {"ok": true, "open": true, "population": 250000, "milestones": entries}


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

	if status != "ok":
		push_error("Milestone smoke failed: " + failure)
		print("MILESTONES status=error checks=%d problem=%s" % [checks, status])
		world.get_tree().quit(1)
		return
	print("MILESTONES status=ok checks=%d once=1 empty=1 toast=1 i18n=1" % checks)
	world.get_tree().quit(0)
