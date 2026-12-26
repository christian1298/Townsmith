extends SceneTree

## Headless contract for the Q-129 bridge-wide read-only content freeze.
##
## Builds a real content-bound v2 save with the example pack, opens it through
## `world_load_content_checked(..., true)` with a missing pack and a mismatched
## pack, and drives the public `TownsmithCore` mutator table. Every mutator must
## return its native `content_read_only` refusal and leave placements, roads,
## settlement, terrain, construction, treasury, services, utilities, research,
## weather, undo stacks, checksums, and save bytes unchanged. Reads/previews
## stay available, saves refuse without writing, `world_clear_placements`
## cannot reset the guard, strict/reload paths keep their contract, and a
## normal base world still mutates and saves.
##
## Prints:
##   CONTENT_READ_ONLY_FREEZE status=ok checks=<n> mutators=<n> reads=1 save=1 clear=1 mismatch=1 base=1 checksum=<16 hex>
##   CONTENT_READ_ONLY_FREEZE_SMOKE OK

const SEED := 2026
const PACK_ID := "example:copper_age"

var checks := 0
var failures: PackedStringArray = []

func _ok(condition: bool, label: String, detail := "") -> void:
	if condition:
		checks += 1
	else:
		failures.append(label if detail.is_empty() else "%s(%s)" % [label, detail])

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

func _write_text(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_fail("write_file:" + path)
		return
	file.store_string(text)
	file.close()

func _write_example_pack(pack_dir: String, pack_id: String) -> void:
	var repo := ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	var manifest_path := repo.path_join("content/mods/example.mod.json")
	var manifest := FileAccess.get_file_as_string(manifest_path).replace(PACK_ID, pack_id)
	_write_text(pack_dir.path_join("mod.json"), manifest)
	for name in ["materials.json", "rooms.json", "props.json"]:
		var source := repo.path_join("content/mods/example").path_join(name)
		_write_text(pack_dir.path_join("content").path_join(name), FileAccess.get_file_as_string(source))

func _dict_refusal(result) -> bool:
	if typeof(result) != TYPE_DICTIONARY:
		return false
	if bool(result.get("ok", true)):
		return false
	if str(result.get("error_code", "")) != "content_read_only":
		return false
	return not str(result.get("error", "")).is_empty()

func _json_refusal(result) -> bool:
	if typeof(result) != TYPE_STRING:
		return false
	var value = JSON.parse_string(result)
	return typeof(value) == TYPE_DICTIONARY and not bool(value.get("ok", true)) and str(value.get("error_code", "")) == "content_read_only"

func _snapshot(core, save_path: String) -> Dictionary:
	var terraform: Dictionary = core.terraform_undo_state()
	var weather: Dictionary = core.weather_sim_state()
	return {
		"placement_count": core.world_placement_count(),
		"placement_checksum": str(core.world_placement_checksum()),
		"road_count": core.road_count(),
		"road_checksum": str(core.road_checksum()),
		"construction_checksum": str(core.construction_checksum()),
		"economy_checksum": str(core.economy_checksum()),
		"settlement_checksum": str(core.settlement_checksum()),
		"terrain_checksum": str(core.terrain_delta_checksum()),
		"services_checksum": str(core.services_checksum()),
		"utilities_checksum": str(core.utilities_checksum()),
		"industry_checksum": str(core.industry_checksum()),
		"research_checksum": str(core.research_checksum()),
		"fire_checksum": str(core.fire_checksum()),
		"state_signature": str(core.world_state_signature()),
		"terraform_depth": int(terraform.get("depth", -1)),
		"terraform_refund": float(terraform.get("last_refund", -1.0)),
		"weather_enabled": bool(weather.get("enabled", false)),
		"weather_day": int(weather.get("day", -1)),
		"save_bytes": FileAccess.get_file_as_string(save_path),
	}

func _fail(code: String) -> void:
	if not failures.is_empty():
		print("CONTENT_READ_ONLY_FREEZE_FAILURES %s" % " | ".join(failures))
	print("CONTENT_READ_ONLY_FREEZE status=fail code=%s" % code)
	quit(1)

func _expect_refusal(kind: String, label: String, result) -> void:
	match kind:
		"dict":
			_ok(_dict_refusal(result), "refuse." + label, str(result))
		"bool":
			_ok(typeof(result) == TYPE_BOOL and result == false, "refuse." + label)
		"json":
			_ok(_json_refusal(result), "refuse." + label, str(result))
		_:
			_ok(false, "bad_kind." + label)

func _mutator_cases(s: int, package: String) -> Array:
	return [
		["world_place_blueprint", "dict", "world_place_blueprint", [s, package, 169.0, 125.0, 0]],
		["world_move_placement", "dict", "world_move_placement", [s, 1, 150.0, 125.0, 0]],
		["world_move_placements_batch", "dict", "world_move_placements_batch", [s, PackedInt64Array([1]), PackedFloat64Array([150.0]), PackedFloat64Array([125.0]), PackedInt64Array([0])]],
		["world_remove_placement", "bool", "world_remove_placement", [1]],
		["world_clear_placements", "bool", "world_clear_placements", []],
		["edit_placement_voxels", "json", "edit_placement_voxels", ["1", "[]"]],
		["world_bulldoze", "dict", "world_bulldoze", [s, 1]],
		["world_bulldoze_batch", "dict", "world_bulldoze_batch", [s, PackedInt64Array([1]), PackedInt64Array([1])]],
		["world_bulldoze_undo", "dict", "world_bulldoze_undo", [s]],
		["world_repair", "dict", "world_repair", [s, 1]],
		["world_repair_all", "dict", "world_repair_all", [s]],
		["upgrade_apply", "dict", "upgrade_apply", [s, 1, 1]],
		["road_bulldoze", "dict", "road_bulldoze", [s, 1]],
		["pedestrian_add_path", "dict", "pedestrian_add_path", [s, 0, 0, 4, 0, "footpath", 2]],
		["pedestrian_remove_path", "dict", "pedestrian_remove_path", [s, 1]],
		["pedestrian_undo_add", "dict", "pedestrian_undo_add", [s, 1, "00", "00", false]],
		["pedestrian_undo_remove", "dict", "pedestrian_undo_remove", [s, 1, 0, 0, 4, 0, "footpath", 2, "00", "00", false]],
		["pedestrian_tick", "dict", "pedestrian_tick", [s]],
		["pedestrian_clear", "bool", "pedestrian_clear", []],
		["road_add", "dict", "road_add", [s, 0, 0, 8, 0, 8]],
		["road_add_tiered", "dict", "road_add_tiered", [s, 0, 0, 8, 0, 8, "dirt"]],
		["road_add_one_way", "dict", "road_add_one_way", [s, 0, 0, 8, 0, 8]],
		["road_clear", "bool", "road_clear", []],
		["road_remove", "bool", "road_remove", [1]],
		["road_set_one_way", "dict", "road_set_one_way", [s, 1, true]],
		["road_reverse_one_way", "dict", "road_reverse_one_way", [s, 1]],
		["road_set_tier", "dict", "road_set_tier", [s, 1, "dirt"]],
		["lot_add", "dict", "lot_add", [s, 0, 0, 4, 4, "residential"]],
		["lot_clear", "bool", "lot_clear", []],
		["lot_remove", "bool", "lot_remove", [1]],
		["settlement_found", "dict", "settlement_found", [s, "New", "mayor", 50, 50, 32]],
		["settlement_clear", "bool", "settlement_clear", []],
		["settlement_remove", "bool", "settlement_remove", [1]],
		["settlement_rename", "dict", "settlement_rename", [1, "X", 0]],
		["settlement_claim", "dict", "settlement_claim", [1, 1, 0]],
		["settlement_invite", "dict", "settlement_invite", [1, 1, "member", 0]],
		["settlement_set_role", "dict", "settlement_set_role", [1, 1, "member", 0]],
		["settlement_remove_member", "dict", "settlement_remove_member", [1, 1, 0]],
		["settlement_transfer", "dict", "settlement_transfer", [1, 1, 0]],
		["settlement_release", "dict", "settlement_release", [1, 0]],
		["settlement_set_tax", "dict", "settlement_set_tax", [1, 10]],
		["weather_sim_configure", "dict", "weather_sim_configure", [10.0, s, true]],
		["construction_tick", "dict", "construction_tick", [1.0]],
		["construction_set_trades", "dict", "construction_set_trades", [s]],
		["construction_set_crew", "bool", "construction_set_crew", [4]],
		["construction_add_materials", "bool", "construction_add_materials", [100]],
		["set_construction_time_scale", "dict", "set_construction_time_scale", ["developer", 1.0]],
		["construction_clear", "bool", "construction_clear", []],
		["population_tick", "dict", "population_tick", [s, 1.0]],
		["population_set_rate", "bool", "population_set_rate", [1.0]],
		["named_lifecycle_tick", "dict", "named_lifecycle_tick", [s, 1.0]],
		["materialization_step", "dict", "materialization_step", [s, 100.0, 100.0, 10.0, 20.0, 30.0, 0]],
		["population_clear", "bool", "population_clear", []],
		["economy_tick", "dict", "economy_tick", [s, 1.0]],
		["economy_set_taxes", "dict", "economy_set_taxes", [s, 10.0, 10.0]],
		["economy_borrow", "dict", "economy_borrow", [s, 100.0]],
		["economy_repay_loan", "dict", "economy_repay_loan", [s, 0, 10.0]],
		["economy_clear", "bool", "economy_clear", []],
		["industry_add_site", "dict", "industry_add_site", [s, 1, "lumberjack"]],
		["world_set_workshop_recipe", "dict", "world_set_workshop_recipe", [s, 1, "clothing"]],
		["industry_remove_site", "bool", "industry_remove_site", [1]],
		["industry_tick", "dict", "industry_tick", [s, 1.0]],
		["industry_clear", "bool", "industry_clear", []],
		["utility_add_site", "dict", "utility_add_site", [s, 1, "water"]],
		["utility_remove_site", "dict", "utility_remove_site", [s, 1, "water"]],
		["utilities_refresh", "dict", "utilities_refresh", [s]],
		["utilities_clear", "bool", "utilities_clear", []],
		["waste_set_policy", "dict", "waste_set_policy", [s, 0.5]],
		["waste_add_site", "dict", "waste_add_site", [s, "landfill", 0.0, 0.0, 1]],
		["tourism_tick", "dict", "tourism_tick", [s]],
		["tourism_clear", "bool", "tourism_clear", []],
		["service_add_site", "dict", "service_add_site", [s, 1, "school"]],
		["service_remove_site", "dict", "service_remove_site", [s, 1]],
		["services_refresh", "dict", "services_refresh", [s]],
		["services_clear", "bool", "services_clear", []],
		["land_value_tick", "dict", "land_value_tick", [s]],
		["fire_clear", "bool", "fire_clear", []],
		["fire_tick", "dict", "fire_tick", [s]],
		["fire_ignite", "dict", "fire_ignite", [s, 1]],
		["health_tick", "dict", "health_tick", [s]],
		["crime_tick", "dict", "crime_tick", [s]],
		["transit_add_line", "dict", "transit_add_line", [s, PackedFloat32Array([0.0, 0.0, 4.0, 0.0]), 10, 60, 1.0]],
		["transit_add_line_with_schedule", "dict", "transit_add_line_with_schedule", [s, PackedFloat32Array([0.0, 0.0, 4.0, 0.0]), 10, 60, 1.0, 360, 1080]],
		["transit_remove_line", "dict", "transit_remove_line", [s, 1]],
		["transit_rename_line", "dict", "transit_rename_line", [s, 1, "Line"]],
		["transit_update_line", "dict", "transit_update_line", [s, 1, "Line", 10, 60, 1.0]],
		["transit_update_line_with_schedule", "dict", "transit_update_line_with_schedule", [s, 1, "Line", 10, 60, 1.0, 360, 1080]],
		["transit_tick", "dict", "transit_tick", [s, 1.0]],
		["transit_clear", "bool", "transit_clear", []],
		["research_tick", "dict", "research_tick", [s, 10.0]],
		["research_unlock", "dict", "research_unlock", [s, "node"]],
		["research_clear", "bool", "research_clear", []],
		["event_schedule", "dict", "event_schedule", [s, "festival"]],
		["event_schedule_at", "dict", "event_schedule_at", [s, "festival", 0.0, 0.0]],
		["event_cancel", "dict", "event_cancel", [s, 1]],
		["events_tick", "dict", "events_tick", [s]],
		["achievement_claim", "dict", "achievement_claim", ["population_100"]],
		["district_policy_create", "dict", "district_policy_create", [s, "D", 100.0, 100.0, 50.0, 1.0, 1.0, true, PackedStringArray()]],
		["district_policy_update", "dict", "district_policy_update", [s, 1, "D", 100.0, 100.0, 50.0, 1.0, 1.0, true, PackedStringArray()]],
		["district_policy_set_zone_tax_rates", "dict", "district_policy_set_zone_tax_rates", [s, 1, 100, 100, 100]],
		["district_policy_set_service_funding", "dict", "district_policy_set_service_funding", [s, 1, 100]],
		["district_policy_remove", "dict", "district_policy_remove", [s, 1]],
		["zone_paint", "dict", "zone_paint", [s, PackedInt32Array([0, 0]), "residential"]],
		["zone_erase", "dict", "zone_erase", [s, PackedInt32Array([0, 0])]],
		["terrain_edit_height", "dict", "terrain_edit_height", [s, 10, 10, 20]],
		["terrain_clear_deltas", "bool", "terrain_clear_deltas", []],
		["terraform_apply", "dict", "terraform_apply", [s, 100.0, 100.0, 4.0, 20.0, "flatten"]],
		["terraform_undo", "dict", "terraform_undo", [1]],
	]

func _init() -> void:
	var base := OS.get_user_data_dir().path_join("content_read_only_freeze_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var pack_dir := base.path_join("pack")
	_write_example_pack(pack_dir, PACK_ID)
	var package := base.path_join("freeze_house.tsbp")
	var save_path := base.path_join("world.json")

	# Writer: content pack active, real package/world/road/settlement/terrain.
	var writer = TownsmithCore.new()
	var content_loaded: Dictionary = writer.content_load_dir(pack_dir)
	_ok(bool(content_loaded.get("ok", false)), "writer.content_load", str(content_loaded))
	if not writer.create_editor_volume(0, 0, 0) or not writer.editor_build_acceptance_house():
		_fail("writer.editor")
		return
	var saved_blueprint: Dictionary = writer.editor_save_blueprint(package, "local:freeze_house", "Freeze House")
	_ok(bool(saved_blueprint.get("ok", false)), "writer.blueprint", str(saved_blueprint))
	var placed: Dictionary = writer.world_place_blueprint(SEED, package, 169.0, 125.0, 0)
	_ok(bool(placed.get("ok", false)), "writer.place", str(placed))
	var road: Dictionary = writer.road_add(SEED, 180, 125, 200, 125, 8)
	_ok(bool(road.get("ok", false)), "writer.road", str(road))
	var settlement: Dictionary = writer.settlement_found(SEED, "Freeze", "mayor", 169, 125, 64)
	_ok(bool(settlement.get("ok", false)), "writer.settlement", str(settlement))
	var edited: Dictionary = writer.terrain_edit_height(SEED, 10, 10, 20)
	_ok(bool(edited.get("ok", false)), "writer.terrain", str(edited))
	var saved: Dictionary = writer.world_save(save_path)
	_ok(bool(saved.get("ok", false)), "writer.save", str(saved))
	_ok(bool(saved.get("content_bound", false)), "writer.content_bound")
	if not failures.is_empty():
		_fail("writer.setup")
		return
	var save_before := FileAccess.get_file_as_string(save_path)

	# Missing pack: read-only load retains identity and reports missing.
	var reader = TownsmithCore.new()
	var loaded: Dictionary = reader.world_load_content_checked(save_path, SEED, true)
	_ok(bool(loaded.get("ok", false)), "reader.load", str(loaded))
	_ok(bool(loaded.get("content_read_only", false)), "reader.read_only")
	_ok(str(loaded.get("content_identity_status", "")) == "missing", "reader.missing")
	if not failures.is_empty():
		_fail("reader.load")
		return
	var before := _snapshot(reader, save_path)

	# Every mutator refuses in its native shape and leaves state untouched.
	var cases := _mutator_cases(SEED, package)
	for entry in cases:
		var label: String = entry[0]
		var kind: String = entry[1]
		var result = reader.callv(entry[2], entry[3])
		_expect_refusal(kind, label, result)
		_ok(_snapshot(reader, save_path) == before, "unchanged." + label)

	# Saves refuse without touching the file or creating a new one.
	var blocked_path := base.path_join("blocked.json")
	_expect_refusal("dict", "world_save", reader.world_save(blocked_path))
	_expect_refusal("dict", "world_save_with_library", reader.world_save_with_library(blocked_path, "relative/not-a-library"))
	_expect_refusal("dict", "world_save_prepare", reader.world_save_prepare(blocked_path))
	_ok(not FileAccess.file_exists(blocked_path), "save.no_file")
	_ok(FileAccess.get_file_as_string(save_path) == save_before, "save.bytes")

	# Reads, previews, and local session metadata stay available.
	var reads: Array = [
		reader.world_placements(),
		reader.city_summary(),
		reader.utilities_state(),
		reader.services_state(),
		reader.service_staffing_state(SEED),
		reader.achievements_state(),
		reader.named_citizens_state(SEED),
		reader.fire_state(),
		reader.research_state(SEED),
		reader.events_state(),
		reader.economy_state(),
		reader.budget_breakdown(SEED),
		reader.district_policies_state(SEED),
		reader.zone_state(SEED),
		reader.land_value_cell(SEED, 169.0, 125.0),
		reader.terraform_undo_state(),
	]
	for result in reads:
		_ok(typeof(result) == TYPE_DICTIONARY and bool(result.get("ok", false)), "read.ok", str(result))
	var previews: Array = [
		reader.world_validate_placement(SEED, package, 169.0, 150.0, 0),
		reader.world_validate_moves_batch(SEED, PackedInt64Array([1]), PackedFloat64Array([169.0]), PackedFloat64Array([125.0]), PackedInt64Array([0])),
		reader.world_bulldoze_preview(SEED, 1),
		reader.repair_preview(SEED, 1),
		reader.world_repair_all_preview(SEED),
		reader.upgrade_preview(SEED, 1, 1),
		reader.road_bulldoze_preview(SEED, 1),
		reader.pedestrian_quote(SEED, 0, 0, 4, 0, "footpath", 2),
		reader.terraform_preview(SEED, 100.0, 100.0, 4.0, 20.0, "flatten"),
		reader.blueprint_effect_preview(SEED, "water", "Water", 100.0, 100.0),
	]
	for result in previews:
		_ok(str(result.get("error_code", "")) != "content_read_only", "preview.available", str(result))
	_ok(bool(reader.players_register("mayor").get("ok", false)), "players.register")
	_ok(reader.route_cache_clear(), "cache.route")
	_ok(reader.road_graph_cache_clear(), "cache.graph")
	_ok(reader.movement_cache_clear(), "cache.movement")
	_ok(reader.materialization_clear(), "cache.materialization")
	_ok(_snapshot(reader, save_path) == before, "reads.unchanged")

	# world_clear_placements cannot reset the guard or erase state.
	_ok(reader.world_clear_placements() == false, "clear.refused")
	_ok(int(reader.world_placement_count()) == 1, "clear.placement_kept")
	_expect_refusal("dict", "clear.save_still_blocked", reader.world_save(blocked_path))
	_ok(_snapshot(reader, save_path) == before, "clear.unchanged")

	# Mismatched pack is read-only mismatch; strict loads stay fail-closed.
	var mismatch_pack := base.path_join("mismatch_pack")
	_write_example_pack(mismatch_pack, "example:iron_age")
	var mismatch_reader = TownsmithCore.new()
	_ok(bool(mismatch_reader.content_load_dir(mismatch_pack).get("ok", false)), "mismatch.content_load")
	var mismatch_loaded: Dictionary = mismatch_reader.world_load_content_checked(save_path, SEED, true)
	_ok(bool(mismatch_loaded.get("ok", false)), "mismatch.load", str(mismatch_loaded))
	_ok(bool(mismatch_loaded.get("content_read_only", false)), "mismatch.read_only")
	_ok(str(mismatch_loaded.get("content_identity_status", "")) == "mismatch", "mismatch.status")
	var mismatch_before := _snapshot(mismatch_reader, save_path)
	_expect_refusal("dict", "mismatch.road_add", mismatch_reader.road_add(SEED, 0, 0, 8, 0, 8))
	_expect_refusal("dict", "mismatch.save", mismatch_reader.world_save(blocked_path))
	_ok(_snapshot(mismatch_reader, save_path) == mismatch_before, "mismatch.unchanged")

	var strict_base = TownsmithCore.new()
	var strict_missing: Dictionary = strict_base.world_load_content_checked(save_path, SEED, false)
	_ok(not bool(strict_missing.get("ok", true)), "strict.missing_refused")
	_ok(str(strict_missing.get("error_code", "")) == "content_pack_missing", "strict.missing_code", str(strict_missing))
	var strict_mismatch: Dictionary = mismatch_reader.world_load_content_checked(save_path, SEED, false)
	_ok(not bool(strict_mismatch.get("ok", true)), "strict.mismatch_refused")
	_ok(str(strict_mismatch.get("error_code", "")) == "content_pack_mismatch", "strict.mismatch_code", str(strict_mismatch))

	# Matching pack reload clears the guard; normal base world mutates and saves.
	var matching_reader = TownsmithCore.new()
	_ok(bool(matching_reader.content_load_dir(pack_dir).get("ok", false)), "matching.content_load")
	var reloaded: Dictionary = matching_reader.world_load(save_path, SEED)
	_ok(bool(reloaded.get("ok", false)), "matching.reload", str(reloaded))
	_ok(not bool(reloaded.get("content_read_only", true)), "matching.read_write")
	var mutated: Dictionary = matching_reader.road_add(SEED, 0, 10, 8, 10, 8)
	_ok(bool(mutated.get("ok", false)), "matching.road_add", str(mutated))
	var rewritten := base.path_join("rewritten.json")
	_ok(bool(matching_reader.world_save(rewritten).get("ok", false)), "matching.save")

	var base_core = TownsmithCore.new()
	var base_placed: Dictionary = base_core.world_place_blueprint(SEED, package, 169.0, 125.0, 0)
	_ok(bool(base_placed.get("ok", false)), "base.place", str(base_placed))
	_ok(bool(base_core.road_add(SEED, 180, 125, 200, 125, 8).get("ok", false)), "base.road")
	_ok(base_core.construction_add_materials(500), "base.materials")
	var base_save := base.path_join("base.json")
	var base_saved: Dictionary = base_core.world_save(base_save)
	_ok(bool(base_saved.get("ok", false)), "base.save", str(base_saved))
	var base_value = JSON.parse_string(FileAccess.get_file_as_string(base_save))
	_ok(typeof(base_value) == TYPE_DICTIONARY and int(base_value.get("format_version", 0)) == 1, "base.format_v1")
	_ok(base_core.world_clear_placements(), "base.clear")
	_ok(int(base_core.world_placement_count()) == 0, "base.cleared")

	_remove_tree(base)
	if not failures.is_empty():
		_fail("checks")
		return
	var checksum := str(before.get("placement_checksum", "")).left(16)
	print("CONTENT_READ_ONLY_FREEZE status=ok checks=%d mutators=%d reads=1 save=1 clear=1 mismatch=1 base=1 checksum=%s" % [checks, cases.size(), checksum])
	print("CONTENT_READ_ONLY_FREEZE_SMOKE OK")
	quit(0)
