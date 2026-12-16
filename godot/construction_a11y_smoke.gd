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
##   group  - a burst spanning named districts (and mixed named/outside)
##            groups deterministically by district, keeps a single-district
##            burst on `batch_place`, caps named groups with a tail, stays
##            EN/DE, and leaves every store checksum untouched
##
## Run with `--headless`; prints the stable contract line, the group contract
## line, and the smoke marker.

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
var _group_start := 0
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

	# --- burst grouping across named districts (real bridge state) ----------
	_group_start = _checks
	_run_district_group_contract()

	_world.i18n.set_locale("en")
	_report("")


## One stable marker line. `single`, `batch`, `pref`, and `i18n` are pinned to 1
## because the checks above fail the run otherwise; `dup` is the number of
## duplicate announcements actually observed.
func _report(reason: String) -> void:
	var group_checks := maxi(0, _checks - _group_start)
	if reason == "" and _failures.is_empty() and _duplicates == 0:
		print(
			"CONSTRUCTION_A11Y status=ok checks=%d single=1 batch=1 pref=1 dup=0 i18n=1"
			% _checks
		)
		print(
			"CONSTRUCTION_A11Y_GROUP status=ok checks=%d split=1 mixed=1 order=1 bounded=1 i18n=1"
			% group_checks
		)
		print("CONSTRUCTION_A11Y_SMOKE status=ok")
		get_tree().quit(0)
		return
	var detail := reason if reason != "" else ",".join(_failures)
	print(
		"CONSTRUCTION_A11Y status=failed checks=%d dup=%d reason=%s"
		% [_checks, _duplicates, detail]
	)
	print(
		"CONSTRUCTION_A11Y_GROUP status=failed checks=%d reason=%s"
		% [group_checks, detail]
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


## Real-bridge district grouping contract. Creates named district policies
## through `district_policy_create`, completes real placements through the
## authoritative construction tick, and flushes the existing coalescing path.
func _run_district_group_contract() -> void:
	var region: Label = _world.campaign_toast_a11y
	_world.i18n.set_locale("en")
	_world.reset_notification_history()
	region.text = ""
	var policy_ids: Array = []

	# Seven sites: Beta and Alpha each have two (placed Beta first to prove
	# ordering is count/name, not insertion order), Gamma has one hidden by
	# the cap, and two sit outside every district.
	var beta_ids: Array = [
		_place_one(361.0, 205.0), _place_one(385.0, 205.0),
	]
	var alpha_ids: Array = [
		_place_one(249.0, 205.0), _place_one(273.0, 205.0),
	]
	var gamma_id := _place_one(249.0, 285.0)
	var outside_ids: Array = [
		_place_one(361.0, 285.0), _place_one(385.0, 285.0),
	]
	var all_ids: Array = []
	for group_ids in [beta_ids, alpha_ids, [gamma_id], outside_ids]:
		for raw_id in group_ids:
			_check(int(raw_id) >= 0, "group.place")
			all_ids.append(int(raw_id))

	var beta_id := _create_named_policy(
		"Beta", _pair_center(beta_ids), _pair_radius(beta_ids)
	)
	var alpha_id := _create_named_policy(
		"Alpha", _pair_center(alpha_ids), _pair_radius(alpha_ids)
	)
	var gamma_id_policy := _create_named_policy(
		"Gamma", _center_of(_placement_by_id(gamma_id)), 16.0
	)
	for policy_id in [beta_id, alpha_id, gamma_id_policy]:
		if policy_id > 0:
			policy_ids.append(policy_id)

	var live_policies: Array = _world._district_policies()
	for group_name in ["Beta", "Alpha"]:
		var ids: Array = beta_ids if group_name == "Beta" else alpha_ids
		for raw_id in ids:
			_check(
				_world._district_name_for(
					_placement_by_id(int(raw_id)), live_policies
				) == group_name,
				"group.inside_%s" % group_name
			)
	_check(
		_world._district_name_for(
			_placement_by_id(gamma_id), live_policies
		) == "Gamma",
		"group.inside_gamma"
	)
	for raw_id in outside_ids:
		_check(
			_world._district_name_for(
				_placement_by_id(int(raw_id)), live_policies
			).is_empty(),
			"group.outside"
		)

	_world._advance_construction(BATCH_ADVANCE_SECONDS, true)
	_check(_all_complete(all_ids), "group.complete")
	var before_flush := _store_snapshot()
	var accepted_before: int = _world.toast_a11y.accepted_count()
	var history_before: int = _world.toast_center.entries().size()
	var burst: Dictionary = _world.flush_construction_announcements(true)
	var expected := "7 buildings completed: 2 in Alpha, 2 in Beta, 2 outside any district, and 1 more."
	_check(int(burst.get("count", 0)) == 7, "group.count")
	_check(str(burst.get("text", "")) == expected, "group.split_mixed_order")
	_check(
		str(burst.get("text", "")) == expected
		and str(burst.get("text", "")).contains("2 in Alpha")
		and str(burst.get("text", "")).contains("2 in Beta")
		and str(burst.get("text", "")).contains("2 outside any district")
		and str(burst.get("text", "")).contains("and 1 more"),
		"group.tokens"
	)
	_check(_world.toast_a11y.accepted_count() == accepted_before + 1, "group.once")
	_check(
		_world.toast_center.entries().size() == history_before + 1,
		"group.history_once"
	)
	var focus_value = burst.get("focus", {})
	_check(
		focus_value is Dictionary and (focus_value as Dictionary).is_empty(),
		"group.no_anchor"
	)
	_check(_store_snapshot() == before_flush, "group.readonly")
	_world._tick_toast_a11y(0.0)
	_check(region.text == expected, "group.live_region")
	_check(_world.flush_construction_announcements(true).is_empty(), "group.no_second")

	# EN/DE grouped text through the same completion path helper.
	var group_records: Dictionary = _world._placement_records(all_ids)
	_world.i18n.set_locale("de")
	_check(
		_world._construction_completion_text(all_ids, group_records)
		== "7 Gebäude fertiggestellt: 2 in Alpha, 2 in Beta, 2 außerhalb aller Bezirke, und 1 mehr.",
		"group.i18n_de"
	)
	_world.i18n.set_locale("en")

	# Bounded output: many named groups collapse to two named + outside + tail.
	var many_named: Array = []
	for index in 12:
		many_named.append({"name": "Ward %02d" % (index + 1), "count": 12 - index})
	var bounded: String = _world._construction_grouped_text(100, many_named, 5)
	_check(
		bounded == "100 buildings completed: 12 in Ward 01, 11 in Ward 02, 5 outside any district, and 72 more.",
		"group.bounded"
	)
	_check(not bounded.contains("Ward 03"), "group.bounded_cap")
	_check(bounded.length() <= 120, "group.bounded_length")
	_world.i18n.set_locale("de")
	var bounded_de: String = _world._construction_grouped_text(100, many_named, 5)
	_check(
		bounded_de == "100 Gebäude fertiggestellt: 12 in Ward 01, 11 in Ward 02, 5 außerhalb aller Bezirke, und 72 mehr.",
		"group.i18n_de_bounded"
	)
	_check(not bounded_de.contains("!base.ui."), "group.i18n_de_raw")
	_world.i18n.set_locale("en")

	# One named district keeps the existing batch_place line unchanged.
	_world.reset_notification_history()
	region.text = ""
	var funded: Dictionary = _world.core.economy_borrow(SEED, 250000.0)
	_check(bool(funded.get("ok", false)), "group.delta_funds")
	_check(_world.core.construction_add_materials(1000000), "group.delta_materials")
	var delta_a := _place_one(169.0, 285.0)
	var delta_b := _place_one(193.0, 285.0)
	_check(delta_a >= 0 and delta_b >= 0, "group.delta_place")
	var delta_id := _create_named_policy(
		"Delta", _pair_center([delta_a, delta_b]), _pair_radius([delta_a, delta_b])
	)
	if delta_id > 0:
		policy_ids.append(delta_id)
	var delta_live: Array = _world._district_policies()
	_check(
		_world._district_name_for(_placement_by_id(delta_a), delta_live)
		== "Delta"
		and _world._district_name_for(_placement_by_id(delta_b), delta_live)
		== "Delta",
		"group.delta_inside"
	)
	_check(_advance_until_complete([delta_a, delta_b]), "group.delta_complete")
	before_flush = _store_snapshot()
	var delta_line: Dictionary = _world.flush_construction_announcements(true)
	_check(
		str(delta_line.get("text", "")) == "2 buildings completed in Delta.",
		"group.single_district_unchanged"
	)
	_check(_store_snapshot() == before_flush, "group.delta_readonly")

	# Remove the smoke's policies so the registry is clean for later runs.
	for policy_id in policy_ids:
		var removed: Dictionary = _world.core.district_policy_remove(SEED, int(policy_id))
		_check(bool(removed.get("ok", false)), "group.cleanup")


func _create_named_policy(name: String, center: Vector2, radius: float) -> int:
	var result: Dictionary = _world.core.district_policy_create(
		SEED, name, center.x, center.y, radius, 1.0, 1.0, true, PackedStringArray()
	)
	_check(bool(result.get("ok", false)), "group.policy_%s" % name)
	var policy = result.get("policy", {})
	if not (policy is Dictionary):
		return -1
	return int((policy as Dictionary).get("id", -1))


func _placement_by_id(id: int) -> Dictionary:
	var state = _world.core.world_placements()
	if typeof(state) != TYPE_DICTIONARY:
		return {}
	for placement in (state as Dictionary).get("placements", []):
		if placement is Dictionary and int(placement.get("id", -1)) == id:
			return placement
	return {}


func _center_of(placement: Dictionary) -> Vector2:
	var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	if center.size() != 3:
		return Vector2.ZERO
	return Vector2(center[0], center[2])


func _pair_center(ids: Array) -> Vector2:
	var a := _center_of(_placement_by_id(int(ids[0])))
	var b := _center_of(_placement_by_id(int(ids[1])))
	return (a + b) * 0.5


func _pair_radius(ids: Array) -> float:
	var a := _center_of(_placement_by_id(int(ids[0])))
	var b := _center_of(_placement_by_id(int(ids[1])))
	return maxf(16.0, a.distance_to(b) * 0.5 + 0.5)


func _store_snapshot() -> Dictionary:
	var state = _world.core.district_policies_state(SEED)
	var policies_checksum := ""
	if typeof(state) == TYPE_DICTIONARY:
		policies_checksum = str((state as Dictionary).get("checksum", ""))
	return {
		"placement": str(_world.core.world_placement_checksum()),
		"construction": str(_world.core.construction_checksum()),
		"population": str(_world.core.population_checksum()),
		"policies": policies_checksum,
	}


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
