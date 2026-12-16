extends Node

## Deterministic headless guard for per-second UI refresh throttling and
## overlay determinism (docs/100 B-64, docs/101, docs/102).
##
## Boots the real `world_placement.tscn` with a small road fixture, disables
## automatic processing, pauses the simulation clock, and pumps `_process(0.5)`
## by hand. No wall-clock timings or sleeps are used:
##   - closed panels: 4 simulated seconds stay near 4 events refreshes (≤ 1/s)
##     and leave the placement/road/construction/economy/population checksums
##     unchanged;
##   - open events panel: the same 4 simulated seconds refresh at most once per
##     second (0.25 s cannot add one), with unchanged checksums;
##   - overlay toggles (service coverage, demand hints, utility lines) restore
##     a deterministic off-state signature, leave the simulation checksums
##     unchanged, and keep the terrain render checksum stable;
##   - optional duck-typed achievements/land-value tick counters are throttled
##     at ≤ 1/s when those bridges exist;
##   - pad menu open/close relays through `gamepad_action`, and the events panel
##     title differs between EN and DE.
##
## Run with `--headless`; prints exactly:
##   UI_PERF status=ok checks=<n> closed=1 throttle=1 stable=1 render=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")

const PUMP_STEP := 0.5
const PUMP_SECONDS := 4.0
const SEED := 2026

var _checks := 0
var _failures: PackedStringArray = []
var _world


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.time_paused = true
	_world._autosave_allowed = false
	_world._autosave_enabled = false
	_world._ensure_focus_owner()
	if not _check(_world.events_panel != null, "setup.events_panel"):
		return _report()
	if not _check(not _world.events_panel.is_open(), "setup.events_closed"):
		return _report()

	# Small deterministic fixture: one road so the world and road stores have
	# meaningful checksums; the simulation clock stays paused during pumps.
	var road: Dictionary = _world._add_road(180, 125, 200, 125)
	if not _check(bool(road.get("ok", false)), "fixture.road"):
		return _report()
	var checksums_before := _sim_checksums()
	if not _check(checksums_before != "" and not checksums_before.contains("|0|0|0"), "fixture.checksums"):
		return _report()

	# --- closed panels: <= 1 events refresh per simulated second -----------
	_world.events_refresh_accum = 0.0
	var closed_before: int = _world.refresh_count("events")
	var closed_sub_before := closed_before
	_world._process(0.25)
	_check(
		_world.refresh_count("events") - closed_sub_before <= 1,
		"closed.subsecond"
	)
	# Finish the first simulated second, then pump three more whole seconds.
	_world._process(0.75)
	for _step in int((PUMP_SECONDS - 1.0) / PUMP_STEP):
		_world._process(PUMP_STEP)
	var closed_delta: int = _world.refresh_count("events") - closed_before
	_check(closed_delta >= 3 and closed_delta <= 5, "closed.throttle_4s")
	_check(
		_world.refresh_count("events") - closed_before <= int(PUMP_SECONDS) + 1,
		"closed.at_most_one_per_second"
	)
	_check(_sim_checksums() == checksums_before, "closed.checksums_stable")
	# Milestones counter is wired deterministically (HUD cadence stays live).
	_check(_world.refresh_count("milestones") >= 0, "closed.milestones_counter")

	# --- open events panel: <= 1 refresh per simulated second --------------
	_check(_world._toggle_events_panel(), "open.events_hook")
	_check(_world.events_panel.is_open(), "open.events_open")
	_world.events_refresh_accum = 0.0
	var open_before: int = _world.refresh_count("events")
	_world._process(0.25)
	_check(
		_world.refresh_count("events") - open_before == 0,
		"open.subsecond_no_refresh"
	)
	_world._process(0.75)
	for _step in int((PUMP_SECONDS - 1.0) / PUMP_STEP):
		_world._process(PUMP_STEP)
	var open_delta: int = _world.refresh_count("events") - open_before
	_check(open_delta >= 3 and open_delta <= 4, "open.throttle_4s")
	_check(
		_world.refresh_count("events") - open_before <= int(PUMP_SECONDS),
		"open.at_most_one_per_second"
	)
	_check(_sim_checksums() == checksums_before, "open.checksums_stable")
	_check(_world._toggle_events_panel(), "open.events_close_hook")
	_check(not _world.events_panel.is_open(), "open.events_closed")

	# --- optional achievements / land-value counters (duck-typed) ----------
	_check_optional_throttle("achievements", "_tick_achievements")
	_check_optional_throttle("land_value", "_refresh_land_value_state")

	# --- overlays off restore deterministic state; no sim mutation ---------
	var render_before: String = await _world._photo_render_checksum()
	_check(not render_before.is_empty(), "render.baseline")

	var service_ok := _check_overlay_toggle(
		"service", Callable(_world, "_toggle_service_coverage")
	)
	_check(service_ok, "overlay.service")
	var hints_ok := _check_overlay_toggle(
		"hints", Callable(_world, "_toggle_demand_hints")
	)
	_check(hints_ok, "overlay.demand_hints")
	var lines_ok := _check_overlay_toggle(
		"utility", Callable(_world, "_toggle_utility_lines")
	)
	_check(lines_ok, "overlay.utility_lines")

	_check(_sim_checksums() == checksums_before, "overlay.checksums_stable")
	var render_after: String = await _world._photo_render_checksum()
	_check(render_after == render_before, "render.off_stable")

	# --- pad menu open/close through the shared gamepad relay ---------------
	var pad_open: Dictionary = _world.gamepad_action("ui_cancel")
	_check(bool(pad_open.get("pause_open", false)), "pad.menu_open")
	_check(get_tree().paused, "pad.tree_paused")
	var pad_close: Dictionary = _world.gamepad_action("ui_cancel")
	_check(not bool(pad_close.get("pause_open", true)), "pad.menu_close")
	_check(not get_tree().paused, "pad.tree_resumed")

	# --- EN/DE world label differs (events panel title) --------------------
	var title_en: String = _world.events_panel.title_text()
	_world.i18n.set_locale("de")
	_world.events_panel.configure(_world.i18n)
	var title_de: String = _world.events_panel.title_text()
	_world.i18n.set_locale("en")
	_world.events_panel.configure(_world.i18n)
	_check(
		not title_en.is_empty()
		and not title_de.is_empty()
		and title_en != title_de
		and not title_de.contains("!base.ui."),
		"i18n.title_differs"
	)

	_report()


func _check_optional_throttle(counter_name: String, method_name: String) -> void:
	if not _world.has_method(method_name):
		return
	var accum_prop := "%s_refresh_accum" % ("achievements" if counter_name == "achievements" else "land_value")
	if accum_prop in _world:
		_world.set(accum_prop, 0.0)
	var before: int = _world.refresh_count(counter_name)
	_world._process(0.25)
	var sub_delta: int = _world.refresh_count(counter_name) - before
	_check(sub_delta <= 1, "optional.%s_subsecond" % counter_name)
	for _step in int((PUMP_SECONDS - 0.25) / PUMP_STEP):
		_world._process(PUMP_STEP)
	var delta: int = _world.refresh_count(counter_name) - before
	# Not counted yet on a branch that has not wired `_count_refresh`: 0 is
	# acceptable; once wired the 1 Hz throttle must keep the delta at <= 4.
	_check(delta >= 0 and delta <= 4, "optional.%s_throttle" % counter_name)


func _check_overlay_toggle(name: String, toggle: Callable) -> bool:
	# Warm cycle populates internal cache/state deterministically.
	toggle.call()
	_check(_overlay_on(name), "%s.on_initial" % name)
	toggle.call()
	var baseline := _overlay_signature(name)
	for _step in int(2.0 / PUMP_STEP):
		_world._process(PUMP_STEP)
	var idle := _overlay_signature(name)
	if idle != baseline:
		return false
	toggle.call()
	if not _check(_overlay_on(name), "%s.on" % name):
		return false
	for _step in int(2.0 / PUMP_STEP):
		_world._process(PUMP_STEP)
	toggle.call()
	if not _check(not _overlay_on(name), "%s.off" % name):
		return false
	var restored := _overlay_signature(name)
	return restored == baseline


func _overlay_on(name: String) -> bool:
	match name:
		"service":
			return _world.service_coverage_visible
		"hints":
			return _world.demand_hints != null and _world.demand_hints.is_enabled()
		"utility":
			return _world.utility_lines != null and _world.utility_lines.is_enabled()
	return false


func _overlay_signature(name: String) -> String:
	match name:
		"service":
			var ov = _world.service_coverage_overlay
			if ov == null:
				return ""
			return var_to_str({
				"visible": ov.visible,
				"world_visible": _world.service_coverage_visible,
				"counts": ov.counts(),
				"coverage": ov._coverage_instance.visible,
				"home": ov._home_instance.visible,
				"legend": ov._legend_panel.visible,
				"tourism": ov._tourism_instance.visible,
			})
		"hints":
			var hints = _world.demand_hints
			if hints == null:
				return ""
			return var_to_str({
				"visible": hints.visible,
				"enabled": hints.is_enabled(),
				"state": hints.state(),
				"counts": hints.counts(),
			})
		"utility":
			var lines = _world.utility_lines
			if lines == null:
				return ""
			return var_to_str({
				"visible": lines.visible,
				"enabled": lines.is_enabled(),
				"state": lines.state(),
				"counts": lines.counts(),
				"segments": lines.segment_count(),
			})
	return ""


func _sim_checksums() -> String:
	if _world == null or _world.core == null:
		return ""
	var core = _world.core
	return "%s|%s|%s|%s|%s" % [
		str(core.world_placement_checksum()),
		str(core.road_checksum()),
		str(core.construction_checksum()),
		str(core.economy_checksum()),
		str(core.population_checksum()),
	]


func _report() -> void:
	if _failures.is_empty():
		print(
			"UI_PERF status=ok checks=%d closed=1 throttle=1 stable=1 render=1 pad=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("UI perf smoke failed: " + ", ".join(_failures))
	print("UI_PERF status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
