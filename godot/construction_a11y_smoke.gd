extends Node3D

## Headless contract for construction completion announcements (docs/100
## Route B, docs/101, docs/102).
##
## Boots the real world scene so every assertion drives the real bridge
## construction tick, the real toast sink (`world._show_campaign_toast`), the
## real toast history, and the real zero-alpha screen-reader live region.
##
## Covered:
##   single - one completion announces exactly once, politely, with the
##            building's own name, through the live region and the history
##   batch  - three completions inside the coalescing window become one
##            "3 buildings completed" line, not three lines
##   pref   - the construction notification preference is respected: `off`
##            silences the announcement and the history row, `banner` still
##            announces without a history row
##   dup    - a refresh and a load (announced baseline re-derived from the
##            bridge) never replay an old completion
##   i18n   - EN and DE text, including the building fallback name
##   motion - Reduced motion never gates the announcement (it is text only)
##   politeness - informational completions are polite, not assertive
##
## Run with `--headless`; prints one stable line plus the smoke marker.

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const ToastA11y = preload("res://toast_a11y.gd")

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const BATCH_X := 193.0
const BATCH_Z := 125.0
## Wide enough that three houses never overlap on the placement store.
const BATCH_STEP := 24.0
const BUILDING_NAME := "Acceptance House"
## One construction tick big enough to carry a house to completion. The
## fixture needs a few hundred simulated seconds in developer mode.
const ADVANCE_STEP := 30.0
const MAX_ADVANCE_CALLS := 160
const BATCH_ADVANCE_SECONDS := 7200.0
## Placement candidates are probed at this spacing; terrain is procedural, so
## the contract asks the bridge for a valid spot instead of hard-coding one.
const SPOT_STEP := 8.0
const SPOT_RINGS := 12

var _world
var _checks := 0
var _duplicates := 0
var _failures: PackedStringArray = []
var _blueprint_path := ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	# The announcement contract owns the clock below; weather must not slow the
	# construction ticks it drives, so it is disabled before the world boots.
	MenuSettings.apply_weather_affects_sim(false)
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	# Every tick is driven below, so no construction progress can land between
	# an assertion and its flush.
	_world.set_process(false)
	_world.i18n.set_locale("en")
	MenuSettings.apply_toast_announcements("polite")
	_world.set_toast_announcements("polite")
	MenuSettings.apply_notification_prefs(MenuSettings.DEFAULT_NOTIFICATION_PREFS)
	_world.reset_notification_history()
	_world._reset_construction_announcements()
	var region: Label = _world.campaign_toast_a11y
	_check(region != null, "setup.region")

	_blueprint_path = _ensure_blueprint()
	if _blueprint_path.is_empty():
		_report("blueprint")
		return

	# --- one completion: one polite line ----------------------------------
	# Reduced motion must never gate an announcement: it is text, not motion.
	MenuSettings.apply_reduced_motion(true)
	_check(MenuSettings.ensure_reduced_motion_loaded(), "single.reduced_motion")
	var single_id := _place_one(FIXTURE_X, FIXTURE_Z)
	_check(single_id >= 0, "single.place")
	_check(_advance_until_complete([single_id]), "single.complete")
	var accepted_before: int = _world.toast_a11y.accepted_count()
	var history_before: int = _world.toast_center.entries().size()
	var announced: Dictionary = _world.flush_construction_announcements(true)
	_check(bool(announced.get("ok", false)), "single.flush")
	_check(int(announced.get("count", 0)) == 1, "single.count")
	_check(
		str(announced.get("text", "")) == "%s completed." % BUILDING_NAME,
		"single.text"
	)
	_check(bool(announced.get("shown", false)), "single.shown")
	var single_text := str(announced.get("text", ""))
	_check(
		_world.toast_a11y.accepted_count() == accepted_before + 1,
		"single.accepted_once"
	)
	_check(
		_world.toast_center.entries().size() == history_before + 1,
		"single.history_once"
	)
	var entry: Dictionary = _world.toast_center.entries()[0]
	_check(str(entry.get("text", "")) == single_text, "single.history_text")
	_check(_world.toast_a11y.level_for("info") == ToastA11y.A11Y_LIVE_POLITE,
		"single.polite")
	_world._tick_toast_a11y(0.0)
	_check(region.text == single_text, "single.live_region")
	_check(
		region.accessibility_live == ToastA11y.A11Y_LIVE_POLITE,
		"single.live_polite"
	)
	# Nothing else is due: a second flush emits nothing and repeats nothing.
	_check(_world.flush_construction_announcements(true).is_empty(), "single.once")
	_check(
		_world.toast_a11y.accepted_count() == accepted_before + 1,
		"single.no_second_line"
	)
	MenuSettings.apply_reduced_motion(false)

	# --- three completions in one tick coalesce into one line -------------
	_world.reset_notification_history()
	region.text = ""
	var batch_ids: Array = []
	for index in 3:
		var batch_id := _place_one(BATCH_X + BATCH_STEP * float(index), BATCH_Z)
		_check(batch_id >= 0, "batch.place_%d" % index)
		batch_ids.append(batch_id)
	var accepted_batch: int = _world.toast_a11y.accepted_count()
	var history_batch: int = _world.toast_center.entries().size()
	_world._advance_construction(BATCH_ADVANCE_SECONDS, true)
	_check(_all_complete(batch_ids), "batch.complete")
	var burst: Dictionary = _world.flush_construction_announcements(true)
	_check(int(burst.get("count", 0)) == 3, "batch.count")
	_check(str(burst.get("text", "")) == "3 buildings completed.", "batch.text")
	_check(
		_world.toast_a11y.accepted_count() == accepted_batch + 1,
		"batch.once"
	)
	_check(
		_world.toast_center.entries().size() == history_batch + 1,
		"batch.history_once"
	)
	var burst_focus: Dictionary = burst.get("focus", {}) if burst.get("focus", {}) is Dictionary else {}
	_check(burst_focus.is_empty(), "batch.no_anchor")

	# --- the construction preference silences or thins the line -----------
	MenuSettings.apply_notification_pref("construction", "off")
	_world.reset_notification_history()
	region.text = ""
	var off_id := _place_one(FIXTURE_X, FIXTURE_Z + 40.0)
	_check(off_id >= 0, "pref.place")
	_check(_advance_until_complete([off_id]), "pref.complete")
	var silent: Dictionary = _world.flush_construction_announcements(true)
	_check(not bool(silent.get("shown", true)), "pref.suppressed")
	_check(_world.toast_a11y.accepted_count() == 0, "pref.no_announce")
	_check(_world.toast_center.entries().is_empty(), "pref.no_history")
	_check(region.text.is_empty(), "pref.live_region_empty")
	# `banner` still announces, but writes no history row.
	MenuSettings.apply_notification_pref("construction", "banner")
	_world.reset_notification_history()
	var banner_id := _place_one(FIXTURE_X + 40.0, FIXTURE_Z + 40.0)
	_check(banner_id >= 0, "pref.banner_place")
	_check(_advance_until_complete([banner_id]), "pref.banner_complete")
	var banner_line: Dictionary = _world.flush_construction_announcements(true)
	_check(bool(banner_line.get("shown", false)), "pref.banner_shown")
	_check(_world.toast_a11y.accepted_count() == 1, "pref.banner_announce")
	_check(_world.toast_center.entries().is_empty(), "pref.banner_no_history")
	MenuSettings.apply_notification_pref("construction", "banner_history")

	# --- a refresh or a load never replays an old completion --------------
	_world.reset_notification_history()
	region.text = ""
	var replay_id := _place_one(FIXTURE_X - 40.0, FIXTURE_Z)
	_check(replay_id >= 0, "dup.place")
	_check(_advance_until_complete([replay_id]), "dup.complete")
	_check(
		not _world.flush_construction_announcements(true).is_empty(),
		"dup.first"
	)
	var accepted_dup: int = _world.toast_a11y.accepted_count()
	_world._seed_construction_announcements()
	if int(_world._note_construction_completions([replay_id])) != 0:
		_duplicates += 1
	_world._reset_construction_announcements()
	if int(_world._note_construction_completions([replay_id])) != 0:
		_duplicates += 1
	if not _world.flush_construction_announcements(true).is_empty():
		_duplicates += 1
	_check(_duplicates == 0, "dup.no_replay")
	_check(
		_world.toast_a11y.accepted_count() == accepted_dup,
		"dup.no_announce"
	)

	# --- EN / DE text -----------------------------------------------------
	_world.reset_notification_history()
	region.text = ""
	_world.i18n.set_locale("de")
	_check(
		_world.i18n.t("base.ui.construction.announce.building") == "Gebäude",
		"i18n.de_building"
	)
	var de_id := _place_one(FIXTURE_X, FIXTURE_Z - 40.0)
	_check(de_id >= 0, "i18n.place")
	_check(_advance_until_complete([de_id]), "i18n.complete")
	var de_line: Dictionary = _world.flush_construction_announcements(true)
	_check(
		str(de_line.get("text", "")) == "%s fertiggestellt." % BUILDING_NAME,
		"i18n.de_single"
	)
	_world.i18n.set_locale("en")
	_check(
		_world.i18n.t("base.ui.construction.announce.batch_place", {
			"count": "2",
			"district": "Mitte",
		}) == "2 buildings completed in Mitte.",
		"i18n.en_batch_place"
	)
	# The district suffix only appears when the site sits inside a named
	# district; the lookup is read-only and bounded by the policy registry.
	var policies: Array = [{
		"name": "Mitte",
		"center": PackedFloat32Array([FIXTURE_X, FIXTURE_Z]),
		"radius_m": 60.0,
	}]
	var inside := {"center": PackedFloat32Array([FIXTURE_X, 0.0, FIXTURE_Z])}
	var outside := {"center": PackedFloat32Array([FIXTURE_X + 200.0, 0.0, FIXTURE_Z])}
	_check(_world._district_name_for(inside, policies) == "Mitte", "district.inside")
	_check(
		_world._district_name_for(outside, policies).is_empty(),
		"district.outside"
	)

	_world.i18n.set_locale("en")
	_report("")


## One stable marker line. `single`, `batch`, `pref`, and `i18n` are pinned to 1
## because the checks above fail the run otherwise; `dup` is the number of
## duplicate announcements actually observed.
func _report(reason: String) -> void:
	if reason == "" and _failures.is_empty() and _duplicates == 0:
		print(
			"CONSTRUCTION_A11Y status=ok checks=%d single=1 batch=1 pref=1 dup=0 i18n=1"
			% _checks
		)
		print("CONSTRUCTION_A11Y_SMOKE status=ok")
		get_tree().quit(0)
		return
	var detail := reason if reason != "" else ",".join(_failures)
	print(
		"CONSTRUCTION_A11Y status=failed checks=%d dup=%d reason=%s"
		% [_checks, _duplicates, detail]
	)
	print("CONSTRUCTION_A11Y_SMOKE status=failed")
	get_tree().quit(1)


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok


## Deterministic acceptance-house fixture, written under the smoke's own user
## directory so it never touches a real library.
func _ensure_blueprint() -> String:
	var root := OS.get_user_data_dir().path_join("construction_a11y_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	var path := root.path_join("acceptance_house.tsbp")
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	if not _world.core.create_editor_volume(0, 0, 0):
		return ""
	if not _world.core.editor_build_acceptance_house():
		return ""
	var saved: Dictionary = _world.core.editor_save_blueprint(
		path, "local:acceptance_house", BUILDING_NAME
	)
	if not bool(saved.get("ok", false)):
		return ""
	return path


## First free, flat, dry spot near `(x, z)`. The bridge validation is the same
## one the player's placement path uses, so a candidate here is a real spot.
func _find_spot(x: float, z: float) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(
					x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP
				)
				var probe: Dictionary = _world.core.world_validate_placement(
					SEED, _blueprint_path, candidate.x, candidate.y, 0
				)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(x, z)


## Place one fixture house near `(x, z)` and return its placement id, or -1.
func _place_one(x: float, z: float) -> int:
	var spot := _find_spot(x, z)
	var result: Dictionary = _world.core.world_place_blueprint(
		SEED, _blueprint_path, spot.x, spot.y, 0.0
	)
	if not bool(result.get("ok", false)):
		_check(
			false,
			"place:%s" % str(result.get("error_code", result.get("error", "unknown")))
		)
		return -1
	var placement = result.get("placement", {})
	if not (placement is Dictionary):
		return -1
	return int((placement as Dictionary).get("id", -1))


func _sites_by_id() -> Dictionary:
	var result := {}
	var state = _world.core.construction_sites()
	if typeof(state) != TYPE_DICTIONARY:
		return result
	for site in (state as Dictionary).get("sites", []):
		if site is Dictionary:
			result[int(site.get("id", -1))] = site
	return result


func _all_complete(ids: Array) -> bool:
	var sites := _sites_by_id()
	for raw_id in ids:
		var site: Dictionary = sites.get(int(raw_id), {})
		if site.is_empty() or not bool(site.get("complete", false)):
			return false
	return true


func _advance_until_complete(ids: Array) -> bool:
	for _call in MAX_ADVANCE_CALLS:
		if _all_complete(ids):
			return true
		_world._advance_construction(ADVANCE_STEP, true)
	return _all_complete(ids)
