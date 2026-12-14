extends Control

## Headless contract for waste, landfill, and home hygiene.
##
## Runs the real world scene and drives the committed bridge calls:
##   * a closed store renders `—` in the Waste rows;
##   * one completed starter cottage creates waste consumers;
##   * with no sites, six simulated days drop hygiene below 50% and raise the
##     warning line without any landfill fill;
##   * adding a landfill beside the home and a recycling site, then setting a
##     50% policy, fills the landfill and diverts part of the stream while
##     hygiene recovers;
##   * a save/load round-trip keeps the fill and policy;
##   * EN/DE row and warning text come from `world_i18n.gd`.
##
## Marker (printed once):
##   WASTE status=ok checks=<n> generate=1 landfill=1 recycle=1 hygiene=1 persist=1 i18n=1

const WorldI18n = preload("res://world_i18n.gd")

const SEED := 2026
const HOME_X := 169.0
const HOME_Z := 135.0
const HOURS_PER_DAY := 24
const DAY_SECONDS := 3600.0
const LOW_DAYS := 6
const RECOVERY_DAYS := 2
const SAVE_PATH := "user://waste_smoke.json"


var _checks := 0
var _failures: PackedStringArray = []
var _world


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await _run()
	if _failures.is_empty():
		print(
			"WASTE status=ok checks=%d generate=1 landfill=1 recycle=1 hygiene=1 persist=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("WASTE_FAIL %s" % failure)
		print("WASTE status=error checks=%d problem=%s" % [_checks, _failures[0]])
		get_tree().quit(1)


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _run() -> void:
	_world = load("res://world_placement.tscn").instantiate()
	add_child(_world)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	if not _check(_world != null and _world.has_method("_refresh_waste_state"), "world_script"):
		return
	if not _check(_world.core != null and _world.demand_panel != null, "world_core"):
		return

	_world.i18n.set_locale("en")
	_world.status_label.text = ""

	# 1. Closed store: every Waste row is `—`, no warning, and no number is
	# fabricated for a city that has not touched waste.
	_world._refresh_waste_state()
	var closed: Dictionary = _world.core.waste_state()
	_check(not bool(closed.get("open", false)), "closed_open")
	_check(not (float(closed.get("generated", 0.0)) > 0.0), "closed_generated")
	_check(_world.demand_panel.waste_warning_text().is_empty(), "closed_no_warning")
	for key in ["waste_fill", "waste_hygiene", "waste_blocked"]:
		_check(
			_world.demand_panel.row_text(key).contains("—")
			and _world.demand_panel.row_detail_text(key) == "—",
			"closed_dash_%s" % key
		)

	# 2. One completed home produces consumers. The bridge derives residents
	# from the population runtime, so construction and move-in run first.
	var home := _place_home()
	if not _check(not home.is_empty() and bool(home.get("ok", false)), "home_placed"):
		return
	for _step in 24:
		_world.core.construction_tick(3600.0)
	for _step in 12:
		_world.core.population_tick(SEED, 120.0)
	var summary: Dictionary = _world.core.city_summary()
	if not _check(int(summary.get("population", 0)) > 0, "population_moved_in"):
		return

	# 3. A store with a policy but no site collects nothing. Six days drop the
	# home's hygiene below the 50% threshold and the HUD warning names it.
	_world.core.waste_set_policy(SEED, 0.0)
	_advance_days(LOW_DAYS)
	_world._refresh_waste_state()
	_world._update_hud()
	var low: Dictionary = _world.core.waste_state()
	_check(bool(low.get("open", false)), "low_open")
	_check(float(low.get("generated", 0.0)) > 0.0, "low_generated")
	_check(int(low.get("homes", 0)) >= 1, "low_homes")
	_check(float(low.get("landfill_fill", 0.0)) == 0.0, "low_no_fill")
	_check(float(low.get("collected", 0.0)) == 0.0, "low_uncollected")
	_check(float(low.get("hygiene_average", 1.0)) < 0.5, "low_hygiene_drop")
	_check(int(low.get("low_hygiene_homes", 0)) >= 1, "low_hygiene_count")
	var warning: String = _world.demand_panel.waste_warning_text()
	_check(not warning.is_empty(), "low_warning")
	_check(_world.demand_panel.row_text("waste_hygiene").contains("Low"), "low_row_status")
	_check(_world.status_label.text.contains(warning), "low_hud_line")
	_check(
		_world.demand_panel.waste_warning_a11y().contains(warning)
		or _world.demand_panel.waste_warning_a11y().contains("Waste warning"),
		"low_a11y"
	)

	# 4. DE parity while the warning is live.
	_world.i18n.set_locale("de")
	_world._refresh_waste_state()
	var de_fill: String = _world.demand_panel.row_text("waste_fill")
	var de_hygiene: String = _world.demand_panel.row_text("waste_hygiene")
	var de_warning: String = _world.demand_panel.waste_warning_text()
	_check(de_fill.contains("Abfall"), "i18n_de_fill")
	_check(de_hygiene.contains("Niedrig") or de_hygiene.contains("Hygiene"), "i18n_de_hygiene")
	_check(de_warning.contains("Hygiene"), "i18n_de_warning")
	_check(
		not de_fill.contains("!base.ui.")
		and not de_hygiene.contains("!base.ui.")
		and not de_warning.contains("!base.ui."),
		"i18n_de_keys"
	)
	_world.i18n.set_locale("en")
	_world._refresh_waste_state()

	# 5. A landfill beside the home collects, and a recycling site with a 50%
	# policy diverts part of the stream. Two days recover hygiene above 50%.
	var landfill: Dictionary = _world.core.waste_add_site(SEED, "landfill", HOME_X, HOME_Z, 1)
	_check(
		bool(landfill.get("ok", false)),
		"landfill_added:" + str(landfill.get("error_code", ""))
	)
	var recycling: Dictionary = _world.core.waste_add_site(
		SEED, "recycling", HOME_X + 20.0, HOME_Z, 1
	)
	_check(
		bool(recycling.get("ok", false)),
		"recycling_added:" + str(recycling.get("error_code", ""))
	)
	_check(bool(_world.core.waste_set_policy(SEED, 0.5).get("ok", false)), "policy_set")
	_advance_days(RECOVERY_DAYS)
	_world._refresh_waste_state()
	_world._update_hud()
	var live: Dictionary = _world.core.waste_state()
	_check(bool(live.get("open", false)), "live_open")
	_check(int(live.get("landfill_sites", 0)) == 1, "live_landfills")
	_check(int(live.get("recycling_sites", 0)) == 1, "live_recycling")
	_check(float(live.get("landfill_fill", 0.0)) > 0.0, "live_fill")
	_check(float(live.get("landfill_fill_percent", 0.0)) > 0.0, "live_fill_percent")
	_check(float(live.get("diverted", 0.0)) > 0.0, "live_diverted")
	_check(float(live.get("recycling_share", 0.0)) > 0.49, "live_policy")
	_check(float(live.get("hygiene_average", 0.0)) > 0.5, "live_hygiene_recovered")
	_check(_world.demand_panel.row_text("waste_fill").contains("Filling"), "live_fill_status")
	_check(_world.demand_panel.row_text("waste_blocked").contains("Clear"), "live_blocked_status")

	# 6. Save/load keeps the fill and the policy.
	var removed := true
	if FileAccess.file_exists(SAVE_PATH):
		removed = DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE_PATH)) == OK
	_check(removed, "save_clean")
	var save_path := ProjectSettings.globalize_path(SAVE_PATH)
	var saved: Dictionary = _world.core.world_save(save_path)
	_check(bool(saved.get("ok", false)), "save_ok:" + str(saved.get("error_code", "")))
	var fill_before := float(live.get("landfill_fill", 0.0))
	var loaded: Dictionary = _world.core.world_load(save_path, SEED)
	_check(bool(loaded.get("ok", false)), "load_ok:" + str(loaded.get("error_code", "")))
	_world._refresh_waste_state()
	var restored: Dictionary = _world.core.waste_state()
	_check(bool(restored.get("open", false)), "persist_open")
	_check(absf(float(restored.get("landfill_fill", 0.0)) - fill_before) < 0.0001, "persist_fill")
	_check(absf(float(restored.get("recycling_share", 0.0)) - 0.5) < 0.0001, "persist_policy")
	_check(int(restored.get("landfill_sites", 0)) == 1, "persist_landfill")
	_check(int(restored.get("recycling_sites", 0)) == 1, "persist_recycling")
	if FileAccess.file_exists(save_path):
		DirAccess.remove_absolute(save_path)


func _place_home() -> Dictionary:
	var cottage: Dictionary = _world.core.starter_blueprint(SEED, "base:cottage")
	if not _check(bool(cottage.get("ok", false)), "cottage_blueprint"):
		return {}
	var path := str(cottage.get("path", ""))
	var attempts := [
		Vector2(HOME_X, HOME_Z),
		Vector2(HOME_X + 4.0, HOME_Z),
		Vector2(HOME_X, HOME_Z - 4.0),
	]
	for spot in attempts:
		var placed: Dictionary = _world.core.world_place_blueprint(
			SEED, path, spot.x, spot.y, 0.0
		)
		if bool(placed.get("ok", false)):
			# Materials are shared by every construction site.
			_world.core.construction_add_materials(100_000)
			return placed
	return {}


## Advance whole game days through the population tick, which is also the
## infrastructure tick that advances waste (3,600 s = 1/24 game day).
func _advance_days(days: int) -> void:
	for _day in days:
		for _hour in HOURS_PER_DAY:
			_world.core.population_tick(SEED, DAY_SECONDS)
