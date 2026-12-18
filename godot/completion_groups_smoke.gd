extends Node3D

## Headless contract for construction completion bursts grouped by district
## (docs/100 B-131, docs/101, docs/102).
##
## Boots the real world scene so every assertion drives the real bridge
## construction tick, the real toast sink (`world._show_campaign_toast`), the
## real toast history, and the real zero-alpha screen-reader live region.
##
## Covered:
##   single  - one completion still names the building and its district
##   group   - a partial burst (some named, some outside) groups by district
##             as `2 buildings completed in Market District, 1 elsewhere.`
##   outside - a burst entirely outside named districts stays count-only
##   order   - named groups order by count descending then name ascending
##   cap     - at most three named groups are itemized, with `and N others`
##             and `N elsewhere`, inside the 120-character budget
##   pref    - construction Off / Banner / Banner+history are respected
##   baseline- a re-derived complete baseline and duplicate ids never replay
##   readonly- announcements change no placement/construction/population/policy
##             checksum and a batch carries no camera anchor
##   i18n    - EN/DE templates, singular/plural forms, bounded pseudo copy
##
## Run with `--headless`; prints one stable contract line plus the smoke mark.

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const ToastA11y = preload("res://toast_a11y.gd")

const SEED := 2026
const BUILDING_NAME := "Acceptance House"
const ADVANCE_STEP := 30.0
const MAX_ADVANCE_CALLS := 160
const BATCH_ADVANCE_SECONDS := 240.0
const SPOT_STEP := 8.0
const SPOT_RINGS := 12

var _world
var _checks := 0
var _failures: PackedStringArray = []
var _blueprint_path := ""
var _policy_ids: Array = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	MenuSettings.apply_weather_affects_sim(false)
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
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
	# Keep the fixture deterministic: enough treasury, materials, and crew that
	# every scheduled site reaches completion in the burst tick instead of
	# stalling on an installment.
	_world.core.economy_borrow(SEED, 250000.0)
	_world.core.economy_borrow(SEED, 250000.0)
	_world.core.construction_add_materials(10000000)
	_world.core.construction_set_crew(64)

	# --- single completion keeps the building + district --------------------
	_world.reset_notification_history()
	region.text = ""
	var single_id := _place_one(168.0, 128.0)
	_check(single_id >= 0, "single.place")
	_add_policy("Harbor", _center_of(_placement_by_id(single_id)), 20.0)
	_check(_district_for(single_id) == "Harbor", "single.district")
	_check(_advance_until_complete([single_id]), "single.complete")
	var before_single := _store_snapshot()
	var single_line: Dictionary = _world.flush_construction_announcements(true)
	_check(int(single_line.get("count", 0)) == 1, "single.count")
	_check(str(single_line.get("text", "")) == "%s completed in Harbor." % BUILDING_NAME,
		"single.text")
	_check(bool(single_line.get("shown", false)), "single.shown")
	_check(_world.toast_center.entries().size() == 1, "single.history_once")
	_check(str(_world.toast_center.entries()[0].get("text", ""))
		== str(single_line.get("text", "")), "single.history_text")
	_world._tick_toast_a11y(0.0)
	_check(region.text == str(single_line.get("text", "")), "single.live_region")
	_check(region.accessibility_live == ToastA11y.A11Y_LIVE_POLITE, "single.polite")
	var single_focus = single_line.get("focus", {})
	_check(single_focus is Dictionary and not (single_focus as Dictionary).is_empty(),
		"single.anchor")
	_check(_store_snapshot() == before_single, "readonly.single")
	_check(_world.flush_construction_announcements(true).is_empty(), "single.once")
	_check(int(_world._note_construction_completions([single_id])) == 0, "single.dup")

	# --- partial burst: two in a named district + one outside --------------
	_world.reset_notification_history()
	region.text = ""
	var market_a := _place_one(352.0, 96.0)
	var market_b := _place_one(368.0, 96.0)
	var mixed_outside := _place_one(224.0, 168.0)
	for raw_id in [market_a, market_b, mixed_outside]:
		_check(int(raw_id) >= 0, "group.place")
	var market_policy := _add_policy(
		"Market District", _pair_center([market_a, market_b]), _pair_radius([market_a, market_b])
	)
	_check(market_policy > 0, "group.policy")
	_check(_district_for(market_a) == "Market District"
		and _district_for(market_b) == "Market District", "group.inside")
	_check(_district_for(mixed_outside).is_empty(), "group.outside_site")
	var mixed_ids: Array = [market_a, market_b, mixed_outside]
	_world._advance_construction(BATCH_ADVANCE_SECONDS, true)
	_check(_all_complete(mixed_ids), "group.complete")
	var before_mixed := _store_snapshot()
	var mixed_line: Dictionary = _world.flush_construction_announcements(true)
	var mixed_text := "2 buildings completed in Market District, 1 elsewhere."
	_check(int(mixed_line.get("count", 0)) == 3, "group.count")
	_check(str(mixed_line.get("text", "")) == mixed_text, "group.text")
	_check(bool(mixed_line.get("shown", false)), "group.shown")
	_check(_world.toast_center.entries().size() == 1, "group.history_once")
	_check(_world.toast_center.entries().size() == 1
		and str(_world.toast_center.entries()[0].get("text", "")) == mixed_text,
		"group.history_text")
	_world._tick_toast_a11y(0.0)
	_check(region.text == mixed_text, "group.live_region")
	_check(region.text.length() <= 120, "group.live_bounds")
	var mixed_focus = mixed_line.get("focus", {})
	_check(mixed_focus is Dictionary and (mixed_focus as Dictionary).is_empty(),
		"group.no_anchor")
	_check(_store_snapshot() == before_mixed, "readonly.group")
	_check(_world.flush_construction_announcements(true).is_empty(), "group.once")
	_check(int(_world._note_construction_completions(mixed_ids)) == 0, "group.dup")

	# --- a burst entirely outside every named district ----------------------
	_world.reset_notification_history()
	region.text = ""
	var outside_a := _place_one(192.0, 216.0)
	var outside_b := _place_one(208.0, 192.0)
	_check(outside_a >= 0 and outside_b >= 0, "outside.place")
	_check(_district_for(outside_a).is_empty() and _district_for(outside_b).is_empty(),
		"outside.clear")
	_world._advance_construction(BATCH_ADVANCE_SECONDS, true)
	_check(_all_complete([outside_a, outside_b]), "outside.complete")
	var outside_line: Dictionary = _world.flush_construction_announcements(true)
	_check(str(outside_line.get("text", "")) == "2 buildings completed.", "outside.text")
	_check(_world.toast_center.entries().size() == 1, "outside.history")
	_world._tick_toast_a11y(0.0)
	_check(region.text == "2 buildings completed.", "outside.live_region")

	# --- deterministic order: count desc, then name ascending ---------------
	_world.reset_notification_history()
	region.text = ""
	var zeta_ids: Array = [_place_one(240.0, 336.0), _place_one(256.0, 352.0)]
	var beta_ids: Array = [_place_one(304.0, 400.0), _place_one(320.0, 400.0)]
	var alpha_id := _place_one(352.0, 376.0)
	var order_ids: Array = []
	for raw_id in zeta_ids + beta_ids + [alpha_id]:
		_check(int(raw_id) >= 0, "order.place")
		order_ids.append(int(raw_id))
	_add_policy("Zeta", _pair_center(zeta_ids), _pair_radius(zeta_ids))
	_add_policy("Beta", _pair_center(beta_ids), _pair_radius(beta_ids))
	_add_policy("Alpha", _center_of(_placement_by_id(alpha_id)), 16.0)
	_check(_district_for(zeta_ids[0]) == "Zeta"
		and _district_for(beta_ids[0]) == "Beta"
		and _district_for(alpha_id) == "Alpha", "order.inside")
	_world._advance_construction(BATCH_ADVANCE_SECONDS, true)
	_check(_all_complete(order_ids), "order.complete")
	var order_line: Dictionary = _world.flush_construction_announcements(true)
	_check(str(order_line.get("text", ""))
		== "2 buildings completed in Beta, 2 in Zeta, 1 in Alpha.",
		"order.text")

	# --- cap named groups at three with an outside count + tail ------------
	_world.reset_notification_history()
	region.text = ""
	var ward_a_ids: Array = [_place_one(368.0, 136.0), _place_one(384.0, 136.0)]
	var ward_b := _place_one(400.0, 248.0)
	var ward_c := _place_one(392.0, 160.0)
	var ward_d := _place_one(432.0, 288.0)
	var cap_outside := _place_one(400.0, 336.0)
	var cap_ids: Array = []
	for raw_id in ward_a_ids + [ward_b, ward_c, ward_d, cap_outside]:
		_check(int(raw_id) >= 0, "cap.place")
		cap_ids.append(int(raw_id))
	_add_policy("Ward A", _pair_center(ward_a_ids), _pair_radius(ward_a_ids))
	_add_policy("Ward B", _center_of(_placement_by_id(ward_b)), 16.0)
	_add_policy("Ward C", _center_of(_placement_by_id(ward_c)), 16.0)
	_add_policy("Ward D", _center_of(_placement_by_id(ward_d)), 16.0)
	for pair in [
		[ward_a_ids[0], "Ward A"], [ward_b, "Ward B"],
		[ward_c, "Ward C"], [ward_d, "Ward D"],
	]:
		_check(_district_for(pair[0]) == pair[1], "cap.inside_%s" % str(pair[1]).replace(" ", "_"))
	_check(_district_for(cap_outside).is_empty(), "cap.outside_site")
	_world._advance_construction(BATCH_ADVANCE_SECONDS, true)
	_check(_all_complete(cap_ids), "cap.complete")
	var before_cap := _store_snapshot()
	var cap_line: Dictionary = _world.flush_construction_announcements(true)
	var cap_text := "2 buildings completed in Ward A, 1 in Ward B, 1 in Ward C, 1 elsewhere, and 1 other."
	_check(str(cap_line.get("text", "")) == cap_text, "cap.text")
	_check(not str(cap_line.get("text", "")).contains("Ward D"), "cap.omitted")
	_check(str(cap_line.get("text", "")).length() <= 120, "cap.bounds")
	_check(_store_snapshot() == before_cap, "readonly.cap")
	_check(_world.toast_center.entries().size() == 1, "cap.history")
	_check(_world.flush_construction_announcements(true).is_empty(), "cap.once")

	# --- construction preference: Off silences, Banner thins ---------------
	MenuSettings.apply_notification_pref("construction", "off")
	_world.reset_notification_history()
	region.text = ""
	var off_a := _place_one(424.0, 408.0)
	var off_b := _place_one(416.0, 392.0)
	var off_out := _place_one(432.0, 360.0)
	_add_policy("Off District", _pair_center([off_a, off_b]), _pair_radius([off_a, off_b]))
	_check(off_a >= 0 and off_b >= 0 and off_out >= 0, "pref.off_place")
	_world._advance_construction(BATCH_ADVANCE_SECONDS, true)
	var off_line: Dictionary = _world.flush_construction_announcements(true)
	_check(int(off_line.get("count", 0)) == 3, "pref.off_count")
	_check(str(off_line.get("text", ""))
		== "2 buildings completed in Off District, 1 elsewhere.", "pref.off_text")
	_check(not bool(off_line.get("shown", true)), "pref.off_suppressed")
	_check(_world.toast_a11y.accepted_count() == 0, "pref.off_no_announce")
	_check(_world.toast_center.entries().is_empty(), "pref.off_no_history")
	_check(region.text.is_empty(), "pref.off_live_empty")

	MenuSettings.apply_notification_pref("construction", "banner")
	_world.reset_notification_history()
	region.text = ""
	var banner_a := _place_one(112.0, 368.0)
	var banner_b := _place_one(112.0, 384.0)
	var banner_out := _place_one(96.0, 320.0)
	_add_policy("Banner District", _pair_center([banner_a, banner_b]),
		_pair_radius([banner_a, banner_b]))
	_check(banner_a >= 0 and banner_b >= 0 and banner_out >= 0, "pref.banner_place")
	_world._advance_construction(BATCH_ADVANCE_SECONDS, true)
	var banner_line: Dictionary = _world.flush_construction_announcements(true)
	_check(str(banner_line.get("text", ""))
		== "2 buildings completed in Banner District, 1 elsewhere.", "pref.banner_text")
	_check(bool(banner_line.get("shown", false)), "pref.banner_shown")
	_check(_world.toast_a11y.accepted_count() == 1, "pref.banner_announce")
	_check(_world.toast_center.entries().is_empty(), "pref.banner_no_history")
	_world._tick_toast_a11y(0.0)
	_check(region.text == str(banner_line.get("text", "")), "pref.banner_live")
	MenuSettings.apply_notification_prefs(MenuSettings.DEFAULT_NOTIFICATION_PREFS)

	# --- baseline + duplicate suppression (no replay) -----------------------
	_world.reset_notification_history()
	region.text = ""
	_check(_world._seed_construction_announcements() == 0, "baseline.seed_no_new")
	var reseeded: int = _world._reset_construction_announcements()
	_check(reseeded >= cap_ids.size(), "baseline.reseeded")
	_check(int(_world._note_construction_completions(mixed_ids)) == 0, "baseline.dup_note")
	_check(_world.flush_construction_announcements(true).is_empty(), "baseline.no_flush")
	_check(_world.toast_a11y.accepted_count() == 0, "baseline.no_announce")
	_check(_world.toast_center.entries().is_empty(), "baseline.no_history")
	_check(region.text.is_empty(), "baseline.live_empty")

	# --- EN/DE templates, plural handling, bounded pseudo copy --------------
	_world.i18n.set_locale("en")
	var mixed_records: Dictionary = _world._placement_records(mixed_ids)
	_check(_world._construction_completion_text(mixed_ids, mixed_records) == mixed_text,
		"i18n.real_en")
	_world.i18n.set_locale("de")
	_check(_world._construction_completion_text(mixed_ids, mixed_records)
		== "2 Gebäude fertiggestellt in Market District, 1 anderswo.",
		"i18n.real_de")
	_check(not _world._construction_completion_text(mixed_ids, mixed_records)
		.contains("!base.ui."), "i18n.real_de_keys")
	_check(_world._construction_grouped_text(2, [{"name": "Market District", "count": 1}], 1)
		== "1 Gebäude fertiggestellt in Market District, 1 anderswo.",
		"i18n.de_plural_seed")
	_world.i18n.set_locale("en")
	_check(_world._construction_grouped_text(2, [{"name": "Market District", "count": 1}], 1)
		== "1 building completed in Market District, 1 elsewhere.",
		"i18n.en_plural")
	_check(_world._construction_grouped_text(2, [{"name": "Market District", "count": 1}], 1)
		.contains("1 building completed"), "i18n.en_singular")
	var many_named: Array = []
	for index in 12:
		many_named.append({"name": "Ward %02d" % (index + 1), "count": 12 - index})
	var bounded_en: String = _world._construction_grouped_text(100, many_named, 5)
	_check(bounded_en
		== "12 buildings completed in Ward 01, 11 in Ward 02, 10 in Ward 03, 5 elsewhere, and 62 others.",
		"i18n.bounded_en")
	_check(not bounded_en.contains("Ward 04"), "i18n.bounded_cap")
	_check(bounded_en.length() <= 120, "i18n.bounded_len")
	_world.i18n.set_locale("de")
	var bounded_de: String = _world._construction_grouped_text(100, many_named, 5)
	_check(bounded_de
		== "12 Gebäude fertiggestellt in Ward 01, 11 in Ward 02, 10 in Ward 03, 5 anderswo, und 62 weitere.",
		"i18n.bounded_de")
	_check(not bounded_de.contains("!base.ui."), "i18n.bounded_de_keys")
	_check(bounded_de != bounded_en, "i18n.de_differs")
	_check(bounded_de.length() <= 120, "i18n.bounded_de_len")
	_world.i18n.set_locale("en")
	var long_named: Array = [
		{"name": "Very Long District Name Alpha " + "A".repeat(40), "count": 2},
		{"name": "Very Long District Name Beta " + "B".repeat(40), "count": 2},
		{"name": "Very Long District Name Gamma " + "C".repeat(40), "count": 2},
	]
	var long_text: String = _world._construction_grouped_text(6, long_named, 0)
	_check(long_text.length() <= 120, "i18n.long_names_bounded")
	var pseudo_table := {}
	for key in _world.i18n.keys("en"):
		var raw_key := str(key)
		if raw_key.begins_with("base.ui.construction.announce.") \
				or raw_key.begins_with("base.ui.notifications."):
			pseudo_table[raw_key] = _pseudo_text(_world.i18n.raw(raw_key, "en"))
	if _world.i18n.has_key("base.ui.construction.announce.group_first_many"):
		pseudo_table["base.ui.construction.announce.group_first_many"] = _pseudo_text(
			_world.i18n.raw("base.ui.construction.announce.group_first_many", "en")
		)
	_world.i18n.set_override_table(pseudo_table)
	var pseudo_line: String = _world._construction_grouped_text(100, many_named, 5)
	_check(pseudo_line.length() <= 120, "i18n.pseudo_bounded")
	_check(pseudo_line.contains("«"), "i18n.pseudo_applied")
	var pseudo_entry: Dictionary = _world.toast_center.record(
		pseudo_line, "info", _world._game_seconds, {}
	)
	_check(str(pseudo_entry.get("text", "")).length() <= 240, "i18n.history_bounded")
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")

	# Remove the smoke's policies so the registry is clean for later runs.
	for policy_id in _policy_ids:
		var removed: Dictionary = _world.core.district_policy_remove(SEED, int(policy_id))
		_check(bool(removed.get("ok", false)), "cleanup")
	_report("")


func _report(reason: String) -> void:
	if reason == "" and _failures.is_empty():
		print(
			"COMPLETION_GROUPS status=ok checks=%d single=1 group=1 outside=1 order=1 cap=1 pref=1 baseline=1 readonly=1 i18n=1"
			% _checks
		)
		print("COMPLETION_GROUPS_SMOKE status=ok")
		get_tree().quit(0)
		return
	var detail := reason if reason != "" else ",".join(_failures)
	print("COMPLETION_GROUPS status=failed checks=%d reason=%s" % [_checks, detail])
	print("COMPLETION_GROUPS_SMOKE status=failed")
	get_tree().quit(1)


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok


func _ensure_blueprint() -> String:
	var root := OS.get_user_data_dir().path_join("completion_groups_smoke")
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


func _add_policy(policy_name: String, center: Vector2, radius: float) -> int:
	var result: Dictionary = _world.core.district_policy_create(
		SEED, policy_name, center.x, center.y, radius, 1.0, 1.0, true, PackedStringArray()
	)
	_check(bool(result.get("ok", false)), "policy_%s" % policy_name.replace(" ", "_"))
	var policy = result.get("policy", {})
	if not (policy is Dictionary):
		return -1
	var policy_id := int((policy as Dictionary).get("id", -1))
	if policy_id > 0:
		_policy_ids.append(policy_id)
	return policy_id


func _district_for(id: int) -> String:
	return _world._district_name_for(
		_placement_by_id(int(id)), _world._district_policies()
	)


func _placement_by_id(id: int) -> Dictionary:
	var state = _world.core.world_placements()
	if typeof(state) != TYPE_DICTIONARY:
		return {}
	for placement in (state as Dictionary).get("placements", []):
		if placement is Dictionary and int(placement.get("id", -1)) == int(id):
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


func _pseudo_text(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var body := ""
	var cursor := 0
	for match in re.search_all(text):
		body += _accent(text.substr(cursor, match.get_start() - cursor))
		body += match.get_string()
		cursor = match.get_end()
	body += _accent(text.substr(cursor))
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _accent(text: String) -> String:
	var accents := {
		"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
		"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
	}
	var out := ""
	for index in text.length():
		var ch := text.substr(index, 1)
		out += str(accents.get(ch, ch))
	return out
