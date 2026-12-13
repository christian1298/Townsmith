extends Node3D

## Headless contract for stalled-construction hints (docs/100 B-35).
##
## Boots the real world scene so every assertion drives the real bridge
## construction tick, the real stall tracker, the real toast sink, the real
## notification history, and the real Mayor-camera focus path.
##
## Covered:
##   detect  - a stall shorter than the threshold says nothing; crossing it
##             emits exactly one warning that names the site and the reason
##   dedupe  - the same stall never repeats, however long it lasts
##   resume  - restoring crew clears the episode; a later stall is a new
##             episode with its own single notice
##   clear   - completion, and a site that leaves the store, forget the episode
##   pref    - the construction preference `off` silences the toast and the
##             history row while the chip still counts the stall
##   focus   - the toast carries the site's own anchor and the focus action
##             flies the camera there
##   i18n    - EN and DE text
##
## Presentation only: the placement and construction checksums never move.
##
## Run with `--headless`; prints one stable line plus the smoke marker.

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const StalledSites = preload("res://stalled_sites.gd")

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const SECOND_X := 193.0
const SECOND_Z := 125.0
const BUILDING_NAME := "Acceptance House"
const SPOT_STEP := 8.0
const SPOT_RINGS := 12
const ADVANCE_STEP := 60.0
const MAX_COMPLETE_CALLS := 200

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
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	# Every tick is driven below, so no construction progress can land between
	# an assertion and its observation.
	_world.set_process(false)
	_world.i18n.set_locale("en")
	MenuSettings.apply_notification_prefs(MenuSettings.DEFAULT_NOTIFICATION_PREFS)
	_world.reset_notification_history()
	_world._reset_stalled_sites()
	_blueprint_path = _ensure_blueprint()
	if _blueprint_path.is_empty():
		_report("blueprint")
		return
	var placement_checksum := ""

	# --- tracker contract without the bridge ------------------------------
	var tracker = StalledSites.new()
	_check(tracker.count() == 0, "module.empty")
	var sweep: Array = tracker.observe(0.0, [{"id": 9, "stall_reason": "materials"}])
	_check(sweep.is_empty(), "module.first_sweep")
	_check(tracker.count() == 1, "module.tracked")
	_check(tracker.reason_for(9) == "materials", "module.reason")
	_check(tracker.observe(19.9, [{"id": 9, "stall_reason": "materials"}]).is_empty(),
		"module.below_threshold")
	var crossed: Array = tracker.observe(20.0, [{"id": 9, "stall_reason": "materials"}])
	_check(crossed.size() == 1, "module.threshold")
	_check(tracker.is_notified(9), "module.notified")
	_check(tracker.observe(40.0, [{"id": 9, "stall_reason": "materials"}]).is_empty(),
		"module.dedupe")
	_check(tracker.observe(40.0, []).is_empty() and tracker.count() == 0,
		"module.missing_clears")
	# A reason change inside one episode is still one notice; the episode ends
	# when the site resumes, not when the bridge picks a different reason.
	tracker.reset()
	tracker.observe(0.0, [{"id": 4, "stall_reason": "crew"}])
	var remapped: Array = tracker.observe(25.0, [{"id": 4, "stall_reason": "materials"}])
	_check(remapped.size() == 1 and str(remapped[0].get("code", "")) == "materials",
		"module.remap_once")
	_check(StalledSites.reason_code("payment") == "funds", "module.funds")
	_check(StalledSites.reason_code("crew") == "trade", "module.trade")
	_check(StalledSites.reason_code("materials") == "materials", "module.materials")
	_check(StalledSites.reason_code("unknown") == "other", "module.other")
	tracker.reset()

	# --- detect after the threshold ---------------------------------------
	var first_id := _place_one(FIXTURE_X, FIXTURE_Z)
	_check(first_id >= 0, "detect.place")
	_check(not _world.stalled_chip.visible, "detect.chip_hidden")
	_world.core.construction_add_materials(1000000)
	_world.core.construction_set_crew(0)
	_world._advance_construction(10.0, true)
	_check(_stall_reason(first_id) == "crew", "detect.stalled")
	_check(_world.stalled_sites.count() == 1, "detect.count")
	_check(_world.stalled_chip.visible, "detect.chip_visible")
	_check(_world.stalled_chip_label.text == "Stalled sites: 1", "detect.chip_text")
	_check(_world.last_stalled_notice().is_empty(), "detect.before_threshold")
	_check(_world.toast_center.entries().is_empty(), "detect.no_history")
	# 19 simulated seconds past the first stalled observation is still quiet.
	_world._advance_construction(19.0, true)
	_check(_world.last_stalled_notice().is_empty(), "detect.still_quiet")
	_world._advance_construction(2.0, true)
	var notice: Dictionary = _world.last_stalled_notice()
	_check(not notice.is_empty(), "detect.notice")
	_check(int(notice.get("id", -1)) == first_id, "detect.id")
	_check(str(notice.get("reason", "")) == "crew", "detect.reason")
	_check(str(notice.get("code", "")) == "trade", "detect.code")
	_check(bool(notice.get("shown", false)), "detect.shown")
	_check(
		str(notice.get("text", ""))
		== "%s is stalled: no free crew of the required trade." % BUILDING_NAME,
		"detect.text"
	)
	_check(_world.toast_center.entries().size() == 1, "detect.history_once")
	_check(_world.campaign_toast.visible, "detect.banner")

	# --- focus: the toast flies the camera to the site ---------------------
	var focus: Dictionary = notice.get("focus", {})
	_check(not focus.is_empty(), "focus.anchor")
	var placed := _placement_for(first_id)
	var center: PackedFloat32Array = placed.get("center", PackedFloat32Array())
	_check(center.size() == 3, "focus.center")
	_check(absf(float(focus.get("x", 0.0)) - float(center[0])) < 0.01, "focus.x")
	_check(absf(float(focus.get("z", 0.0)) - float(center[2])) < 0.01, "focus.z")
	_check(_world.focus_notification(focus), "focus.action")
	var landed: Dictionary = _world.last_toast_focus()
	_check(absf(float(landed.get("x", 0.0)) - float(center[0])) < 0.01, "focus.camera_x")
	_check(absf(float(landed.get("z", 0.0)) - float(center[2])) < 0.01, "focus.camera_z")

	# --- dedupe: the same stall never repeats -----------------------------
	var accepted := int(_world.toast_a11y.accepted_count())
	var history := int(_world.toast_center.entries().size())
	_world._advance_construction(120.0, true)
	_check(_world.stalled_sites.is_notified(first_id), "dedupe.flagged")
	if _world.toast_center.entries().size() != history \
			or _world.toast_a11y.accepted_count() != accepted:
		_duplicates += 1
	_check(_duplicates == 0, "dedupe.no_repeat")
	_check(str(_world.last_stalled_notice().get("id", -1)) == str(first_id),
		"dedupe.same_notice")

	# --- resume clears, and a later stall is a new episode -----------------
	_world.core.construction_set_crew(4)
	# A material gate only clears once enough stock is delivered, so the resume
	# advance covers most of the build but can never finish it.
	_check(_resume(first_id), "resume.cleared")
	_check(_world.stalled_sites.count() == 0, "resume.count")
	_check(not _world.stalled_chip.visible, "resume.chip_hidden")
	_check(not _world.stalled_sites.is_notified(first_id), "resume.forgot")
	history = _world.toast_center.entries().size()
	_world.core.construction_set_crew(0)
	_world._advance_construction(1.0, true)
	_world._advance_construction(25.0, true)
	_check(_world.toast_center.entries().size() == history + 1, "resume.new_episode")
	_check(str(_world.last_stalled_notice().get("code", "")) == "trade",
		"resume.new_notice")

	# --- completion clears the episode -------------------------------------
	_world.reset_notification_history()
	_world.core.construction_set_crew(4)
	_check(_advance_until_complete([first_id]), "clear.complete")
	_check(_world.stalled_sites.count() == 0, "clear.count")
	_check(not _world.stalled_chip.visible, "clear.chip_hidden")
	_check(not _world.stalled_sites.is_notified(first_id), "clear.forgot")

	# --- the construction preference owns the toast ------------------------
	MenuSettings.apply_notification_pref("construction", "off")
	_world.reset_notification_history()
	var second_id := _place_one(SECOND_X, SECOND_Z)
	_check(second_id >= 0, "pref.place")
	var accepted_off := int(_world.toast_a11y.accepted_count())
	_world.core.construction_set_crew(0)
	_world._advance_construction(1.0, true)
	_world._advance_construction(25.0, true)
	var suppressed: Dictionary = _world.last_stalled_notice()
	_check(int(suppressed.get("id", -1)) == second_id, "pref.notice")
	_check(not bool(suppressed.get("shown", true)), "pref.suppressed")
	_check(_world.toast_a11y.accepted_count() == accepted_off, "pref.no_announce")
	_check(_world.toast_center.entries().is_empty(), "pref.no_history")
	_check(_world.stalled_chip.visible, "pref.chip_counts")
	_check(_world.stalled_chip_label.text == "Stalled sites: 1", "pref.chip_text")
	MenuSettings.apply_notification_pref("construction", "banner_history")

	# --- EN / DE text ------------------------------------------------------
	_world.i18n.set_locale("de")
	_check(
		_world.i18n.t("base.ui.stalled.chip", {"count": "2"}) == "Stockende Baustellen: 2",
		"i18n.de_chip"
	)
	_check(
		_world.i18n.t("base.ui.stalled.toast.funds", {"name": BUILDING_NAME})
		== "%s steht still: Die Staatskasse kann die nächste Rate nicht zahlen."
		% BUILDING_NAME,
		"i18n.de_funds"
	)
	# Resume the still-stalled second site, then stall a fresh third site under
	# DE so the emitted toast is translated end to end.
	_world.core.construction_set_crew(4)
	_check(_resume(second_id), "i18n.resume")
	var third_id := _place_one(FIXTURE_X + 40.0, FIXTURE_Z + 40.0)
	_check(third_id >= 0, "i18n.place")
	_world.core.construction_set_crew(0)
	_world._advance_construction(1.0, true)
	_world._advance_construction(25.0, true)
	_check(int(_world.last_stalled_notice().get("id", -1)) == third_id, "i18n.de_site")
	_check(
		str(_world.last_stalled_notice().get("text", ""))
		== "%s steht still: Kein freier Bautrupp für das nötige Gewerk." % BUILDING_NAME,
		"i18n.de_toast"
	)
	_world.i18n.set_locale("en")
	_check(
		_world.i18n.t("base.ui.stalled.toast.materials", {"name": BUILDING_NAME})
		== "%s is stalled: the material stockpile is too low." % BUILDING_NAME,
		"i18n.en_materials"
	)
	_check(
		_world.i18n.t("base.ui.stalled.chip", {"count": "1"}) == "Stalled sites: 1",
		"i18n.en_chip"
	)

	# --- the notification path is read-only --------------------------------
	# Both checksums are captured after every legitimate mutation (placement,
	# tick, completion), so only the announcement itself can move them now.
	placement_checksum = str(_world.core.world_placement_checksum())
	var construction_checksum := str(_world.core.construction_checksum())
	_check(
		_world._announce_stalled_site({
			"id": third_id, "reason": "crew", "code": "trade", "seconds": 21.0,
		}),
		"readonly.announce"
	)
	_world._refresh_stalled_chip()
	_check(str(_world.core.construction_checksum()) == construction_checksum,
		"readonly.construction")
	_check(str(_world.core.world_placement_checksum()) == placement_checksum,
		"readonly.placement")

	_report("")


## One stable marker line. `detect`, `dedupe`, `resume`, `clear`, `pref`,
## `focus`, and `i18n` are pinned to 1 because the checks above fail the run
## otherwise.
func _report(reason: String) -> void:
	if reason == "" and _failures.is_empty() and _duplicates == 0:
		print(
			"STALLED_SITES status=ok checks=%d detect=1 dedupe=1 resume=1 clear=1 pref=1 focus=1 i18n=1"
			% _checks
		)
		print("STALLED_SITES_SMOKE status=ok")
		get_tree().quit(0)
		return
	var detail := reason if reason != "" else ",".join(_failures)
	print(
		"STALLED_SITES status=failed checks=%d dup=%d reason=%s"
		% [_checks, _duplicates, detail]
	)
	print("STALLED_SITES_SMOKE status=failed")
	get_tree().quit(1)


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok


## Deterministic acceptance-house fixture, written under the smoke's own user
## directory so it never touches a real library.
func _ensure_blueprint() -> String:
	var root := OS.get_user_data_dir().path_join("stalled_sites_smoke")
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


## First free, flat, dry spot near `(x, z)`; the bridge validation is the same
## one the player's placement path uses.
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


func _stall_reason(id: int) -> String:
	var site: Dictionary = _sites_by_id().get(id, {})
	return str(site.get("stall_reason", ""))


## The placement record for one id, read the same way the world reads it.
func _placement_for(id: int) -> Dictionary:
	var state = _world.core.world_placements()
	if typeof(state) != TYPE_DICTIONARY:
		return {}
	for placement in (state as Dictionary).get("placements", []):
		if placement is Dictionary and int(placement.get("id", -1)) == id:
			return placement
	return {}


## Advance enough simulated time to let delivered material catch up with the
## current phase target without completing the building: 0.8 of its developer
## duration always clears a material gate and can never finish it.
func _resume(id: int) -> bool:
	var site: Dictionary = _sites_by_id().get(id, {})
	var total := float(site.get("total_s", 0.0))
	var step := maxf(total / 10.0, 10.0)
	for _call in 14:
		if _stall_reason(id) == "":
			return true
		_world._advance_construction(step, true)
	return _stall_reason(id) == ""


func _all_complete(ids: Array) -> bool:
	var sites := _sites_by_id()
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
