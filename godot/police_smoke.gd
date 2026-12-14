extends Node

## Headless contract for crime, police coverage, and the Safety row.
##
## Boots the real `world_placement.tscn`, builds two distant homes and two job
## buildings in one large settlement, attaches one police station so only the
## first home is covered, ticks 30 days, then attaches a second station so both
## homes are covered and ticks 30 more. The aggregate crime rate must fall, the
## tax multiplier must be below 1 while crime is high, and a fresh bridge and a
## police-free world must stay neutral. The world save/load keeps the crime
## layer, and the demand panel row is checked in EN and DE.
##
## Prints exactly:
##   POLICE status=ok checks=<n> cover=1 crime=1 tax=1 neutral=1 persist=1 i18n=1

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
	# 1. A fresh bridge is closed and neutral, with exactly-1.0 penalties.
	var neutral_core = TownsmithCore.new()
	var neutral: Dictionary = neutral_core.crime_state()
	_check(bool(neutral.get("ok", false)), "neutral.ok")
	_check(not bool(neutral.get("open", true)), "neutral.open")
	_check(not bool(neutral.get("covered", true)), "neutral.covered")
	_check(float(neutral.get("tax_penalty", 0.0)) == 1.0, "neutral.tax")
	_check(float(neutral.get("land_value_penalty", 0.0)) == 1.0, "neutral.land")

	# 2. Fixture: a long road, two cottages far apart, two workshops.
	var world = WorldScene.instantiate()
	add_child(world)
	await get_tree().process_frame
	world.i18n.set_locale("en")
	var road_a: Dictionary = world._add_road(180, 125, 200, 125)
	if not _check(bool(road_a.get("ok", false)), "fixture.road_a"):
		return _report()
	var road_b: Dictionary = world._add_road(480, 125, 520, 125)
	if not _check(bool(road_b.get("ok", false)), "fixture.road_b"):
		return _report()
	world._refresh_starter_order()
	var home_index: int = world.starter_ids.find("base:cottage")
	var workshop_index: int = world.starter_ids.find("base:workshop")
	if not _check(home_index >= 0 and workshop_index >= 0, "fixture.starter_ids"):
		return _report()

	if not _check(_place(world, home_index, 169.0, 125.0), "fixture.home_a"):
		return _report()
	if not _check(_place_any(world, workshop_index, [Vector2i(181,139),Vector2i(155,125),Vector2i(183,153),Vector2i(205,139)]), "fixture.work_a"):
		return _report()
	if not _check(_place(world, home_index, 509.0, 125.0), "fixture.home_b"):
		return _report()
	if not _check(_place_any(world, workshop_index, [Vector2i(519,139),Vector2i(500,139),Vector2i(490,150),Vector2i(510,150)]), "fixture.work_b"):
		return _report()
	for _step in 7:
		world._advance_construction(1000.0)
	world._refresh_first_hour_guide()
	if not _check(int(world.core.city_summary().get("population", 0)) > 1, "fixture.population"):
		return _report()

	var job_ids: Array[int] = _job_ids(world)
	if not _check(job_ids.size() >= 2, "fixture.job_ids"):
		return _report()
	var founded: Dictionary = world.core.settlement_found(
		SEED, "Police Hamlet", "player", 300, 125, 500
	)
	if not _check(bool(founded.get("ok", false)), "fixture.settlement"):
		return _report()

	# 3. One station covers only the near home, so coverage is about 1/2.
	var first: Dictionary = world.core.service_add_site(SEED, job_ids[0], "police")
	if not _check(bool(first.get("ok", false)), "police.add_first"):
		return _report()
	for _day in 30:
		world.core.crime_tick(SEED)
	var partial: Dictionary = world.core.crime_state()
	_check(bool(partial.get("open", false)), "partial.open")
	_check(bool(partial.get("covered", false)), "partial.covered")
	_check(float(partial.get("rate", 0.0)) > 0.0, "partial.rate")
	_check(float(partial.get("rate", 0.0)) > 0.05, "partial.high")
	var high_rate := float(partial.get("rate", 0.0))
	var high_tax := float(partial.get("tax_penalty", 1.0))
	_check(high_tax < 1.0, "tax.high")
	_check(high_tax > 0.9, "tax.bounded")

	# 4. A second station covers the far home too: the rate falls.
	var second: Dictionary = world.core.service_add_site(SEED, job_ids[1], "police")
	if not _check(bool(second.get("ok", false)), "police.add_second"):
		return _report()
	for _day in 30:
		world.core.crime_tick(SEED)
	var full: Dictionary = world.core.crime_state()
	var low_rate := float(full.get("rate", 0.0))
	_check(low_rate < high_rate, "crime.falls")
	_check(float(full.get("safety", 0.0)) > float(partial.get("safety", 0.0)), "safety.rises")

	# 5. Warning predicate: high rate or low coverage while open; closed never.
	_check(world._crime_warning_wanted({"ok": true, "open": true, "rate": 0.2}), "warn.rate")
	_check(
		world._crime_warning_wanted({
			"ok": true, "open": true, "rate": 0.01, "covered": true, "police_coverage": 0.2
		}),
		"warn.coverage"
	)
	_check(
		not world._crime_warning_wanted({
			"ok": true, "open": true, "rate": 0.01, "covered": true, "police_coverage": 0.9
		}),
		"warn.quiet"
	)
	_check(not world._crime_warning_wanted({"ok": true, "open": false, "rate": 0.2}), "warn.closed")

	# 6. Save/load keeps the crime layer and its checksum, key and all.
	var base := OS.get_user_data_dir().path_join("world_police_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var save_path := base.path_join("world.json")
	var saved: Dictionary = world.core.world_save(save_path)
	if not _check(bool(saved.get("ok", false)), "save"):
		return _report()
	var raw := FileAccess.get_file_as_string(save_path)
	_check(raw.contains("\"crime\""), "save.crime_key")
	var loaded_core = TownsmithCore.new()
	var loaded: Dictionary = loaded_core.world_load(save_path, SEED)
	if not _check(bool(loaded.get("ok", false)), "load"):
		return _report()
	var persisted: Dictionary = loaded_core.crime_state()
	_check(bool(persisted.get("open", false)), "persist.open")
	_check(
		str(persisted.get("checksum", "")) == str(full.get("checksum", "")),
		"persist.checksum"
	)
	_check(
		absf(float(persisted.get("rate", 0.0)) - low_rate) < 0.000001,
		"persist.rate"
	)

	# 7. A police-free world stays neutral: no key and 1.0 penalties.
	var plain = WorldScene.instantiate()
	add_child(plain)
	await get_tree().process_frame
	plain.i18n.set_locale("en")
	plain._add_road(180, 125, 200, 125)
	plain._refresh_starter_order()
	var plain_home: int = plain.starter_ids.find("base:cottage")
	plain._select_starter(plain_home, false)
	plain.target_x = 169.0
	plain.target_z = 125.0
	plain.rotation_deg = 0
	plain._refresh_preview(true)
	plain._place_at_target()
	plain._advance_construction(1000.0)
	for _day in 5:
		plain.core.crime_tick(SEED)
	var plain_state: Dictionary = plain.core.crime_state()
	_check(not bool(plain_state.get("open", true)), "neutral.world_open")
	_check(not bool(plain_state.get("covered", true)), "neutral.world_covered")
	_check(float(plain_state.get("tax_penalty", 0.0)) == 1.0, "neutral.world_tax")
	plain.queue_free()

	# 8. Demand panel Safety row: closed `—`, high-crime values, EN/DE keys.
	var i18n = WorldI18n.new()
	var panel = DemandPanel.new()
	add_child(panel)
	panel.configure(i18n)
	panel.refresh({}, {}, {}, {})
	_check(panel.row_text("safety").contains("—"), "panel.closed_text")
	_check(panel.row_detail_text("safety") == "—", "panel.closed_detail")
	_check(panel.status_for("safety") == "unavailable", "panel.closed_state")
	i18n.set_locale("en")
	panel.refresh({}, {}, {}, partial)
	_check(str(panel.status_for("safety")) in ["watch", "at_risk"], "panel.en_state")
	_check(panel.row_text("safety").contains("Safety"), "panel.en_title")
	_check(panel.row_detail_text("safety").contains("crime"), "panel.en_detail")
	_check(panel.row_detail_text("safety").contains("tax"), "panel.en_tax")
	_check(
		panel.row_a11y_name("safety").length() <= 80
			and panel.row_a11y_description("safety").length() <= 240,
		"panel.a11y_bounds"
	)
	var i18n_ok := not panel.row_text("safety").contains("!base.ui.") \
		and not panel.row_detail_text("safety").contains("!base.ui.")
	i18n.set_locale("de")
	panel.refresh({}, {}, {}, partial)
	var de_text := panel.row_text("safety")
	var de_detail := panel.row_detail_text("safety")
	_check(de_text.contains("Sicherheit"), "panel.de_title")
	_check(not de_text.contains("!base.ui.") and not de_detail.contains("!base.ui."), "panel.de_keys")
	i18n_ok = i18n_ok and not de_detail.contains("!base.ui.")
	_check(i18n_ok, "panel.i18n")
	panel.queue_free()
	world.queue_free()

	_report()


func _place(world, index: int, x: float, z: float) -> bool:
	world._select_starter(index, false)
	world.target_x = x
	world.target_z = z
	world.rotation_deg = 0
	world._refresh_preview(true)
	return world.preview_valid and world._place_at_target()


func _place_any(world, index: int, cells: Array) -> bool:
	for cell in cells:
		if _place(world, index, float(cell.x), float(cell.y)):
			return true
	return false


func _job_ids(world) -> Array[int]:
	var ids: Array[int] = []
	var placements: Dictionary = world.core.world_placements()
	for placement in placements.get("placements", []):
		if int(placement.get("job_slots", 0)) > 0:
			ids.append(int(placement.get("id", -1)))
	return ids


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
			"POLICE status=ok checks=%d cover=1 crime=1 tax=1 neutral=1 persist=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	print("POLICE status=error checks=%d failed=%s" % [_checks, ",".join(_failures)])
	get_tree().quit(1)
