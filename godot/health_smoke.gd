extends Node

## Headless contract for the sickness / clinic recovery HUD slice.
##
## Boots the real `world_placement.tscn`, builds a road, a completed Cottage
## (homes), and a completed Workshop, then attaches a clinic through the real
## bridge. It ticks the health model ten game days with the clinic, removes the
## clinic and ticks ten more (the uncovered illness share rises and health
## decays), re-adds the clinic and ticks ten more (health recovers), then saves
## and loads the world and checks the health layer persisted. The demand panel
## is fed the same dictionary the world passes and is checked in EN and DE. A
## synthetic 0.12 sick share exercises the 10% warning predicate, which live
## state cannot reach because the uncovered illness cap is about 6%.
##
## Prints exactly:
##   HEALTH status=ok checks=<n> clinic=1 sick=1 recover=1 neutral=1 persist=1 i18n=1

const SEED := 2026

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const DemandPanel = preload("res://demand_panel.gd")

var _checks := 0
var _failures: PackedStringArray = []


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
	# 1. A fresh bridge is neutral and closed.
	var neutral_core = TownsmithCore.new()
	var neutral: Dictionary = neutral_core.health_state()
	_check(bool(neutral.get("ok", false)), "neutral.ok")
	_check(not bool(neutral.get("open", true)), "neutral.open")
	_check(float(neutral.get("sick", -1.0)) == 0.0, "neutral.sick")
	_check(float(neutral.get("sick_share", -1.0)) == 0.0, "neutral.sick_share")
	_check(float(neutral.get("health", 0.0)) == 1.0, "neutral.health")
	_check(int(neutral.get("absent_workers", -1)) == 0, "neutral.absent")

	# 2. Real fixture: road, home, job building, completed construction.
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.i18n.set_locale("en")
	if not _check(bool(world._add_road(180, 125, 200, 125).get("ok", false)), "fixture.road"):
		return _report()
	world._refresh_starter_order()
	var home_index: int = world.starter_ids.find("base:cottage")
	if not _check(home_index >= 0, "fixture.cottage_id"):
		return _report()
	world._select_starter(home_index, false)
	world.target_x = 169.0
	world.target_z = 125.0
	world.rotation_deg = 0
	world._refresh_preview(true)
	if not _check(world.preview_valid and world._place_at_target(), "fixture.cottage"):
		return _report()
	var workshop_index: int = world.starter_ids.find("base:workshop")
	if not _check(workshop_index >= 0, "fixture.workshop_id"):
		return _report()
	world._select_starter(workshop_index, false)
	var placed := false
	for cell in [Vector2i(181, 139), Vector2i(155, 125), Vector2i(183, 153)]:
		world.target_x = float(cell.x)
		world.target_z = float(cell.y)
		world.rotation_deg = 0
		world._refresh_preview(true)
		if world.preview_valid and world._place_at_target():
			placed = true
			break
	if not _check(placed, "fixture.workshop"):
		return _report()
	world._advance_construction(1000.0)
	world._advance_construction(1000.0)
	world._refresh_first_hour_guide()
	if not _check(int(world.core.city_summary().get("population", 0)) > 0, "fixture.population"):
		return _report()

	var workshop_id := _find_job_id(world)
	if not _check(workshop_id >= 0, "fixture.job_id"):
		return _report()

	# 3. One settlement owns the home and job building, so both are attributed.
	var founded: Dictionary = world.core.settlement_found(SEED, "Health Hamlet", "player", 169, 125, 60)
	_check(bool(founded.get("ok", false)), "fixture.settlement")

	# 4. Clinic for ten days: illness stays low and health stays full.
	var added: Dictionary = world.core.service_add_site(SEED, workshop_id, "clinic")
	if not _check(bool(added.get("ok", false)), "clinic.add"):
		return _report()
	for _day in 10:
		world.core.health_tick(SEED)
	var covered: Dictionary = world.core.health_state()
	_check(bool(covered.get("open", false)), "clinic.open")
	_check(float(covered.get("sick", 0.0)) > 0.0, "clinic.sick")
	_check(float(covered.get("sick_share", 1.0)) < 0.06, "clinic.low")
	_check(float(covered.get("health", 0.0)) > 0.99, "clinic.health")

	# 5. Clinic removed for ten days: the uncovered illness share rises toward
	# the ~6% cap and health decays.
	var removed: Dictionary = world.core.service_remove_site(SEED, workshop_id)
	if not _check(bool(removed.get("ok", false)), "clinic.remove"):
		return _report()
	for _day in 10:
		world.core.health_tick(SEED)
	var uncovered: Dictionary = world.core.health_state()
	_check(float(uncovered.get("sick_share", 0.0)) > float(covered.get("sick_share", 0.0)), "sick.rises")
	_check(float(uncovered.get("sick_share", 0.0)) <= 0.075, "sick.cap")
	_check(float(uncovered.get("health", 1.0)) < float(covered.get("health", 1.0)), "health.decays")

	# 6. Clinic re-added for ten days: health recovers and illness falls.
	var readded: Dictionary = world.core.service_add_site(SEED, workshop_id, "clinic")
	if not _check(bool(readded.get("ok", false)), "clinic.readd"):
		return _report()
	for _day in 10:
		world.core.health_tick(SEED)
	var recovered: Dictionary = world.core.health_state()
	_check(float(recovered.get("health", 0.0)) > float(uncovered.get("health", 0.0)), "recover.health")
	_check(float(recovered.get("sick_share", 1.0)) < float(uncovered.get("sick_share", 0.0)), "recover.sick")

	# 7. The one-shot warning predicate: above 10% only while open.
	_check(not world._health_warning_wanted({"ok": true, "open": true, "sick_share": 0.09}), "warn.below")
	_check(world._health_warning_wanted({"ok": true, "open": true, "sick_share": 0.12}), "warn.above")
	_check(not world._health_warning_wanted({"ok": true, "open": false, "sick_share": 0.12}), "warn.closed")
	_check(not world._health_warning_wanted({"ok": false, "open": true, "sick_share": 0.12}), "warn.not_ok")

	# 8. Save/load keeps the health layer and its checksum.
	var base := OS.get_user_data_dir().path_join("world_health_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var save_path := base.path_join("world.json")
	var saved: Dictionary = world.core.world_save(save_path)
	if not _check(bool(saved.get("ok", false)), "save"):
		return _report()
	var raw := FileAccess.get_file_as_string(save_path)
	_check(raw.contains("\"health\""), "save.health_key")
	var loaded_core = TownsmithCore.new()
	var loaded: Dictionary = loaded_core.world_load(save_path, SEED)
	if not _check(bool(loaded.get("ok", false)), "load"):
		return _report()
	var persisted: Dictionary = loaded_core.health_state()
	_check(bool(persisted.get("open", false)), "persist.open")
	_check(
		str(persisted.get("checksum", "")) == str(recovered.get("checksum", "")),
		"persist.checksum"
	)
	_check(
		absf(float(persisted.get("health", 0.0)) - float(recovered.get("health", 0.0))) < 0.000001,
		"persist.health"
	)
	_check(
		absf(float(persisted.get("sick", 0.0)) - float(recovered.get("sick", 0.0))) < 0.000001,
		"persist.sick"
	)

	# 9. Demand panel row: closed is `—`, EN/DE keys resolve, a11y is bounded.
	var i18n = WorldI18n.new()
	var panel = DemandPanel.new()
	add_child(panel)
	panel.configure(i18n)
	panel.refresh({}, {}, {})
	_check(panel.row_text("health").contains("—"), "panel.closed_text")
	_check(panel.row_detail_text("health") == "—", "panel.closed_detail")
	i18n.set_locale("en")
	panel.refresh({}, {}, recovered)
	_check(str(panel.status_for("health")) != "unavailable", "panel.open_state")
	_check(panel.row_text("health").contains("Health"), "panel.en_title")
	_check(panel.row_detail_text("health").contains("sick"), "panel.en_detail")
	_check(
		panel.row_a11y_name("health").length() <= 80
			and panel.row_a11y_description("health").length() <= 240,
		"panel.a11y_bounds"
	)
	var i18n_ok := not panel.row_text("health").contains("!base.ui.") \
		and not panel.row_detail_text("health").contains("!base.ui.")
	i18n.set_locale("de")
	panel.refresh({}, {}, recovered)
	var de_text := panel.row_text("health")
	var de_detail := panel.row_detail_text("health")
	_check(de_text.contains("Gesundheit"), "panel.de_title")
	_check(not de_text.contains("!base.ui.") and not de_detail.contains("!base.ui."), "panel.de_keys")
	i18n_ok = i18n_ok and not de_detail.contains("!base.ui.")
	_check(i18n_ok, "panel.i18n")
	panel.queue_free()
	world.queue_free()

	_report()


func _find_job_id(world) -> int:
	var placements: Dictionary = world.core.world_placements()
	for placement in placements.get("placements", []):
		if int(placement.get("job_slots", 0)) > 0:
			return int(placement.get("id", -1))
	return -1


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name != "." and name != "..":
			var child := path.path_join(name)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _report() -> void:
	if _failures.is_empty():
		print(
			"HEALTH status=ok checks=%d clinic=1 sick=1 recover=1 neutral=1 persist=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	print(
		"HEALTH status=error checks=%d failed=%s"
		% [_checks, ",".join(_failures)]
	)
	get_tree().quit(1)
