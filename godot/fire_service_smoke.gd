extends Node3D

## Headless contract for fire risk and response (docs/100 B-47).
##
## Boots the real world scene and drives the real bridge: three completed
## homes with residents, one completed Workshop carrying a fire station, then
## `fire_ignite` / `fire_tick` for a covered and an uncovered incident.
##
## Covered:
##   cover      - an operational ServiceKind::Fire site makes the store report a
##                station, and a fire at a covered home is extinguished for the
##                response fee with no condition loss
##   risk       - the same seed, day, density, and condition always report the
##                same risk; a repeated read and a save/load do not drift
##   extinguish - the covered tick names the placement, charges FIRE_RESPONSE_FEE
##                and leaves the structure pristine
##   uncovered  - without a station the fire counts down, then applies
##                FIRE_UNCOVERED_DAMAGE and stalls the occupants
##   persist    - incidents, counters, and stalls survive a world save/load with
##                the same fire checksum; a city with no incident writes no
##                `fire` object at all
##   i18n       - EN and DE name the HUD line and the incident banner
##   focus      - the incident toast carries the building anchor and the focus
##                action lands the camera on it; a second refresh is silent
##
## Run with `--headless`; prints one stable line plus the smoke marker.

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const ToastCenter = preload("res://toast_center.gd")

const SEED := 2026
const SPOT_STEP := 8.0
const SPOT_RINGS := 12
const ADVANCE_STEP := 60.0
const MAX_COMPLETE_CALLS := 200
const SAVE_PATH := "user://fire_service_smoke.json"
const BASE_PATH := "user://fire_service_smoke_base.json"

var _world
var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	_remove(SAVE_PATH)
	_remove(BASE_PATH)
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	# Every tick is driven below, so the 1 Hz projection cannot land between an
	# assertion and its observation.
	_world.set_process(false)
	_world.i18n.set_locale("en")
	MenuSettings.apply_notification_prefs(MenuSettings.DEFAULT_NOTIFICATION_PREFS)
	_world.reset_notification_history()

	# --- fixture: three homes and one workshop, all completed --------------
	_world._refresh_starter_order()
	var home_one := _place_starter("base:cottage", 169.0, 125.0)
	var home_two := _place_starter("base:cottage", 169.0, 141.0)
	var home_three := _place_starter("base:cottage", 169.0, 157.0)
	var workshop := _place_starter("base:workshop", 195.0, 139.0)
	_check(home_one >= 0 and home_two >= 0 and home_three >= 0 and workshop >= 0, "fixture.place")
	if home_one < 0 or home_two < 0 or home_three < 0 or workshop < 0:
		_report()
		return
	_check(_advance_until_complete([home_one, home_two, home_three, workshop]), "fixture.complete")
	# Move-in rides the same bridge population tick the builder calls, so the
	# homes are occupied and the store can count covered homes and stalls.
	_check(int(_world.core.city_summary().get("population", 0)) > 0, "fixture.residents")

	# --- a base save with no incident writes no fire object ----------------
	var base_saved: Dictionary = _world.core.world_save(ProjectSettings.globalize_path(BASE_PATH))
	var base_text := FileAccess.get_file_as_string(BASE_PATH)
	_check(bool(base_saved.get("ok", false)), "base.save")
	_check(not base_text.contains("\"fire\""), "base.identity")

	# --- attach a fire station to the workshop -----------------------------
	_world._select_placement(workshop)
	var added: Dictionary = _world.core.service_add_site(SEED, workshop, "fire")
	for _d in 10:
		_world.core.economy_tick(SEED, 86400.0)
	_check(bool(added.get("ok", false)), "cover.station")
	_world._refresh_service_visuals()
	var state: Dictionary = _world.core.fire_state()
	_check(int(state.get("stations", 0)) == 1, "cover.stations")
	_check(int(state.get("covered_homes", 0)) >= 1, "cover.homes")

	# --- a covered fire: fee, no damage ------------------------------------
	var condition_before := _condition(home_one)
	var covered_fire: Dictionary = _world.core.fire_ignite(SEED, home_one)
	_check(bool(covered_fire.get("ok", false)), "extinguish.ignite")
	_check(int(covered_fire.get("active", 0)) == 1, "extinguish.active")
	var covered_tick: Dictionary = _world.core.fire_tick(SEED)
	var covered_ids := _ids(covered_tick.get("tick_extinguished", PackedInt64Array()))
	_check(covered_ids.has(home_one), "extinguish.id")
	_check(int(covered_tick.get("tick_burned", PackedInt64Array()).size()) == 0, "extinguish.no_burn")
	_check(absf(float(covered_tick.get("fee", 0.0)) - 90.0) < 0.001, "extinguish.fee")
	_check(absf(float(covered_tick.get("fee_charged", 0.0)) - 90.0) < 0.001,
		"extinguish.charged")
	_check(absf(_condition(home_one) - condition_before) < 0.0001, "extinguish.condition")
	state = _world.core.fire_state()
	_check(int(state.get("extinguished", 0)) >= 1, "extinguish.count")
	_check(int(state.get("active", 0)) == 0, "extinguish.cleared")

	# --- remove the station: the same block is now uncovered ---------------
	_world.core.service_remove_site(SEED, workshop)
	_world._refresh_service_visuals()
	state = _world.core.fire_state()
	_check(int(state.get("stations", 0)) == 0, "uncovered.stations")

	# --- an uncovered fire: countdown, damage, stall -----------------------
	var before_uncovered := _condition(home_two)
	var uncovered_fire: Dictionary = _world.core.fire_ignite(SEED, home_two)
	_check(bool(uncovered_fire.get("ok", false)), "uncovered.ignite")
	_check(int(uncovered_fire.get("active", 0)) == 1, "uncovered.active")
	var first_tick: Dictionary = _world.core.fire_tick(SEED)
	_check(int(first_tick.get("tick_burned", PackedInt64Array()).size()) == 0,
		"uncovered.burning")
	var second_tick: Dictionary = _world.core.fire_tick(SEED)
	_check(int(second_tick.get("tick_burned", PackedInt64Array()).size()) == 0,
		"uncovered.still_burning")
	state = _world.core.fire_state()
	_check(int(state.get("active", 0)) == 1, "uncovered.ticking")
	_check(absf(_condition(home_two) - before_uncovered) < 0.0001, "uncovered.no_early_damage")
	# Finish the response window: the structure burns out.
	var burned := false
	var burned_tick := {}
	for _tick in 4:
		burned_tick = _world.core.fire_tick(SEED)
		if _ids(burned_tick.get("tick_burned", PackedInt64Array())).has(home_two):
			burned = true
	_check(burned, "uncovered.burned")
	_check(int(burned_tick.get("damage_applied", 0)) == 1, "uncovered.damage")
	var after_uncovered := _condition(home_two)
	_check(absf((before_uncovered - after_uncovered) - 0.08) < 0.001, "uncovered.condition")
	state = _world.core.fire_state()
	_check(int(state.get("burned", 0)) >= 1, "uncovered.burned_count")
	_check(int(state.get("stalled_homes", 0)) >= 1, "uncovered.stalled")
	_check(int(state.get("active", 0)) == 0, "uncovered.resolved")

	# --- the incident banner, once, with a camera anchor -------------------
	_world.core.fire_ignite(SEED, home_three)
	var history_before: int = _world.toast_center.entries().size()
	var refreshed: Dictionary = _world._refresh_fire_state()
	_check(int(_world.fire_last_toast_id) == home_three, "cover.toast_id")
	var announced: Array = _world.toast_center.entries()
	_check(announced.size() == history_before + 1, "cover.toast_once")
	var entries: Array = _world.toast_center.entries()
	var focus: Dictionary = entries[-1].get("focus", {}) if not entries.is_empty() else {}
	_check(not focus.is_empty(), "cover.toast_focus")
	var third_center: PackedFloat32Array = _placement_for(home_three).get(
		"center", PackedFloat32Array()
	)
	_check(third_center.size() == 3, "cover.toast_center")
	if third_center.size() == 3:
		_check(absf(float(focus.get("x", 0.0)) - float(third_center[0])) < 0.01,
			"cover.toast_x")
		_check(absf(float(focus.get("z", 0.0)) - float(third_center[2])) < 0.01,
			"cover.toast_z")
	_check(_world.focus_notification(focus), "cover.toast_fly")
	# A repeated read of the same burning id is silent.
	_world._refresh_fire_state()
	_check(_world.toast_center.entries().size() == history_before + 1, "cover.toast_dedupe")
	_check(int(refreshed.get("active", 0)) == 1, "cover.toast_active")
	# Put the third fire out so the saved state is stable.
	_world.core.service_add_site(SEED, workshop, "fire")
	for _d in 10:
		_world.core.economy_tick(SEED, 86400.0)
	_world._refresh_service_visuals()
	var put_out: Dictionary = _world.core.fire_tick(SEED)

	# The ten daily advances resolve the response window, so the fire is out
	# by the time this tick runs; an empty tick with no active fire is the win.
	_check(int(put_out.get("active", 1)) == 0
		and int(put_out.get("extinguished", 0)) >= 2,
		"cover.extinguish_after_return")

	# --- risk determinism ---------------------------------------------------
	var risk_a := float(_world.core.fire_state().get("risk", -1.0))
	var risk_b := float(_world.core.fire_state().get("risk", -2.0))
	_check(risk_a >= 0.0 and absf(risk_a - risk_b) < 0.0000001, "risk.repeat")
	var risk_c := float(_world._refresh_fire_state().get("risk", -3.0))
	_check(absf(risk_a - risk_c) < 0.0000001, "risk.projection")

	# --- save / load persistence ------------------------------------------
	state = _world.core.fire_state()
	var fire_checksum := str(state.get("checksum", ""))
	var saved_count := int(state.get("extinguished", 0))
	var saved_burned := int(state.get("burned", 0))
	var saved_stalled := int(state.get("stalled_homes", 0))
	var saved: Dictionary = _world.core.world_save(ProjectSettings.globalize_path(SAVE_PATH))
	_check(bool(saved.get("ok", false)), "persist.save")
	_check(FileAccess.get_file_as_string(SAVE_PATH).contains("\"fire\""), "persist.written")
	var loaded: Dictionary = _world.core.world_load(ProjectSettings.globalize_path(SAVE_PATH), SEED)
	_check(bool(loaded.get("ok", false)), "persist.load")
	var restored: Dictionary = _world.core.fire_state()
	_check(str(restored.get("checksum", "")) == fire_checksum, "persist.checksum")
	_check(int(restored.get("extinguished", -1)) == saved_count, "persist.extinguished")
	_check(int(restored.get("burned", -1)) == saved_burned, "persist.burned")
	_check(int(restored.get("stalled_homes", -1)) == saved_stalled, "persist.stalled")
	_check(absf(float(restored.get("risk", -1.0)) - risk_a) < 0.0000001, "persist.risk")

	# --- EN / DE ------------------------------------------------------------
	_world._refresh_fire_state()
	_world._update_hud()
	_check(_world.status_label.text.contains("Fire:"), "i18n.en_hud")
	_check(_world.i18n.t("base.ui.fire.incident", {"name": "Cottage"})
		== "Fire at Cottage — crews responding", "i18n.en_incident")
	_world.i18n.set_locale("de")
	_world._update_hud()
	_check(_world.status_label.text.contains("Feuerwehr:"), "i18n.de_hud")
	_check(_world.i18n.t("base.ui.fire.incident", {"name": "Cottage"})
		== "Brand bei Cottage — Einsatzkräfte unterwegs", "i18n.de_incident")
	_check(_world.i18n.t("base.ui.hud.fire_value", {
		"active": "0", "stalled": "0", "covered": "0", "stations": "0", "risk": "0,1",
	}) != _world.i18n.t("base.ui.hud.fire_value", {
		"active": "0", "stalled": "0", "covered": "0", "stations": "0", "risk": "0.1",
	}), "i18n.de_format")
	_world.i18n.set_locale("en")

	_remove(SAVE_PATH)
	_remove(BASE_PATH)
	_report()


## One stable marker line. Every flag is pinned to 1 because a false check
## fails the run instead of flipping it.
func _report() -> void:
	if _failures.is_empty():
		print(
			"FIRE_SERVICE status=ok checks=%d cover=1 risk=1 extinguish=1 uncovered=1 persist=1 i18n=1"
			% _checks
		)
		print("FIRE_SERVICE_SMOKE status=ok")
		get_tree().quit(0)
		return
	print("FIRE_SERVICE status=failed checks=%d reason=%s" % [_checks, ",".join(_failures)])
	print("FIRE_SERVICE_SMOKE status=failed")
	get_tree().quit(1)


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok


## Select one starter, find a validated free spot near `(x, z)`, and place it
## through the real preview/commit path. Returns the new placement id or -1.
func _place_starter(kind: String, x: float, z: float) -> int:
	var index: int = _world.starter_ids.find(kind)
	if index < 0:
		return -1
	if not _world._select_starter(index, false):
		return -1
	var spot := _find_spot(x, z)
	_world.target_x = spot.x
	_world.target_z = spot.y
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if not _world.preview_valid:
		return -1
	if not _world._place_at_target():
		return -1
	return _newest_id()


## First free, flat, dry spot near `(x, z)`; the bridge validation is the same
## one the player's placement path uses.
func _find_spot(x: float, z: float) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP)
				var probe: Dictionary = _world.core.world_validate_placement(
					SEED, _world.blueprint_path, candidate.x, candidate.y, 0
				)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(x, z)


func _newest_id() -> int:
	var best := -1
	var state = _world.core.world_placements()
	if typeof(state) != TYPE_DICTIONARY:
		return best
	for placement in (state as Dictionary).get("placements", []):
		if placement is Dictionary:
			best = maxi(best, int(placement.get("id", -1)))
	return best


func _placement_for(id: int) -> Dictionary:
	var state = _world.core.world_placements()
	if typeof(state) != TYPE_DICTIONARY:
		return {}
	for placement in (state as Dictionary).get("placements", []):
		if placement is Dictionary and int(placement.get("id", -1)) == id:
			return placement
	return {}


## Effective condition the placement card reports.
func _condition(id: int) -> float:
	return float(_placement_for(id).get("condition", -1.0))


func _ids(values) -> Array:
	var result: Array = []
	for value in values:
		result.append(int(value))
	return result


func _all_complete(ids: Array) -> bool:
	var sites := {}
	var state = _world.core.construction_sites()
	if typeof(state) == TYPE_DICTIONARY:
		for site in (state as Dictionary).get("sites", []):
			if site is Dictionary:
				sites[int(site.get("id", -1))] = site
	for raw_id in ids:
		var site: Dictionary = sites.get(int(raw_id), {})
		if site.is_empty() or not bool(site.get("complete", false)):
			return false
	return true


func _advance_until_complete(ids: Array) -> bool:
	for _call in MAX_COMPLETE_CALLS:
		if _all_complete(ids):
			return true
		_world._advance_construction(ADVANCE_STEP, true)
	return _all_complete(ids)


func _remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
