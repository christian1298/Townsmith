extends RefCounted

## Headless contract for the additive save-slot info metadata writer
## (`slots/slot-N.info.json`). Runs inside `world_placement.tscn` with
## `--slot-metadata-smoke` against an isolated campaign root and proves that
## every successful slot save path writes the same city age/tier/building
## fields from authoritative runtime values:
##
##   - manual save (`_save_world`)
##   - pause-menu Save to slot
##   - async autosave finish (`_save_world_async` + join)
##   - Save As (name sidecar + fallback thumbnail pose)
##
## It also seeds an unknown future key and a camera pose in slot 1's info
## file, then proves the atomic read-modify-write keeps both while updating the
## metadata, and that no `.tmp` sidecar is left behind. No save JSON format,
## schema, or checksum behavior changes.
##
## Prints exactly:
##   SLOT_METADATA_WRITE status=ok checks=<n> manual=1 pause=1 async=1 save_as=1 pose=1 atomic=1 fields=1

const SaveSlots = preload("res://save_slots.gd")

const POSE := {
	"mode": "mayor",
	"position": [169.0, 41.0, 125.0],
	"rotation": [0.0, 0.5, 0.0],
	"fov": 60.0,
}

var _checks := 0
var _failures: PackedStringArray = []


func run(world) -> void:
	var root: String = world.world_root
	world.i18n.set_locale("en")
	if not world._ensure_blueprint():
		_print_result("blueprint")
		return
	_remove_slot_artifacts(root)
	var placed: Dictionary = world.core.world_place_blueprint(
		world.SEED, world.blueprint_path, world.FIXTURE_X, world.FIXTURE_Z, 0.0
	)
	_check(bool(placed.get("ok", false)), "place")
	if not _failures.is_empty():
		_print_result("")
		return
	# Complete the fixture building so completed_buildings is non-zero and the
	# age is derived from real residents.
	world._advance_construction(1000.0)
	var expected := _expected_values(world)
	_check(str(expected.get("city_age", "")) == "wood", "age_runtime")
	_check(int(expected.get("city_tier", -1)) == 1, "tier_runtime")
	_check(int(expected.get("completed_buildings", -1)) >= 1, "buildings_runtime")
	_check(int(expected.get("placement_count", -1)) >= 1, "placements_runtime")

	# --- manual save: merge over seeded pose/unknown, preserve both ---------
	world._select_slot(1)
	SaveSlots.write_thumbnail(
		root, 1, _source_image(), POSE
	)
	var seeded := SaveSlots.read_info_raw(root, 1)
	seeded["future_field"] = {"kept": true}
	seeded["population"] = 999
	_write_json(SaveSlots.info_path(root, 1), seeded)
	var checksum_before := str(world.core.world_state_signature())
	world._touch_slot_info()
	_check(
		str(world.core.world_state_signature()) == checksum_before,
		"info_write_readonly_state",
	)
	var saved: bool = world._save_world(false)
	_check(saved and not world._save_failed, "manual_save")
	expected = _expected_values(world)
	_check(_info_matches(root, 1, expected), "manual_fields")
	var manual_info := SaveSlots.read_info(root, 1)
	var manual_raw := SaveSlots.read_info_raw(root, 1)
	_check(
		int(manual_info.get("population", -1)) == int(expected.get("population", -2)),
		"manual_population",
	)
	_check(
		manual_raw.get("future_field", {}) == {"kept": true}
		and typeof(manual_raw.get("thumbnail_pose", null)) == TYPE_DICTIONARY
		and manual_raw["thumbnail_pose"].get("position", []) == POSE["position"],
		"manual_pose_unknown",
	)
	_check(
		not FileAccess.file_exists(SaveSlots.info_path(root, 1) + ".tmp"),
		"manual_atomic",
	)

	# --- pause-menu Save to slot 2 -----------------------------------------
	var slot_ret: int = world._pause_save_to_slot(2)
	_check(slot_ret == 2 and world.selected_slot == 2, "pause_target")
	expected = _expected_values(world)
	_check(_info_matches(root, 2, expected), "pause_fields")
	_check(
		not FileAccess.file_exists(SaveSlots.info_path(root, 2) + ".tmp"),
		"pause_atomic",
	)

	# --- async autosave finish path ----------------------------------------
	var started: bool = world._save_world_async(false)
	_check(started, "async_started")
	world._join_async_save()
	_check(not world._save_failed and world._last_save_unix > 0, "async_finished")
	expected = _expected_values(world)
	_check(_info_matches(root, 2, expected), "async_fields")
	_check(
		not FileAccess.file_exists(SaveSlots.info_path(root, 2) + ".tmp"),
		"async_atomic",
	)

	# --- Save As path: metadata + name sidecar + thumbnail pose ------------
	var save_as_ret: int = world._pause_save_as(3, "Meta City")
	_check(save_as_ret == 3 and world.selected_slot == 3, "save_as_target")
	_check(
		str(SaveSlots.read_meta(root, 3).get("name", "")) == "Meta City",
		"save_as_name",
	)
	expected = _expected_values(world)
	_check(_info_matches(root, 3, expected), "save_as_fields")
	_check(FileAccess.file_exists(SaveSlots.thumb_path(root, 3)), "save_as_thumb")
	var save_as_info := SaveSlots.read_info(root, 3)
	_check(
		typeof(save_as_info.get("thumbnail_pose", null)) == TYPE_DICTIONARY,
		"save_as_pose",
	)
	_check(
		not FileAccess.file_exists(SaveSlots.info_path(root, 3) + ".tmp"),
		"save_as_atomic",
	)

	_print_result("")


func _expected_values(world) -> Dictionary:
	var city: Dictionary = world.core.city_summary()
	var progression: Dictionary = world.core.progression_state(world.SEED)
	var age_days := maxi(
		0, floori(world._game_seconds / world.LIFECYCLE_SECONDS_PER_DAY))
	var completed := int(city.get("completed_buildings", -1))
	var placements := int(world.core.world_placement_count())
	return {
		"population": int(city.get("population", -1)),
		"age_days": age_days,
		"city_age": str(progression.get("age", "")),
		"city_tier": int(progression.get("age_index", -1)) + 1,
		"completed_buildings": completed,
		"placement_count": placements,
	}


func _info_matches(root: String, slot: int, expected: Dictionary) -> bool:
	var raw := SaveSlots.read_info_raw(root, slot)
	var info := SaveSlots.read_info(root, slot)
	return (
		int(raw.get("version", -1)) == 1
		and int(raw.get("updated_unix", 0)) > 0
		and int(info.get("population", -1)) == int(expected.get("population", -2))
		and int(info.get("age_days", -1)) == int(expected.get("age_days", -2))
		and str(info.get("city_age", "")) == str(expected.get("city_age", "?"))
		and int(info.get("city_tier", -1)) == int(expected.get("city_tier", -2))
		and int(info.get("completed_buildings", -1))
			== int(expected.get("completed_buildings", -2))
		and int(info.get("placement_count", -1))
			== int(expected.get("placement_count", -2))
		and not raw.has(SaveSlots.INFO_CONTENT_PACK_ID_KEY)
		and not raw.has(SaveSlots.INFO_CONTENT_PACK_VERSION_KEY)
		and not raw.has(SaveSlots.INFO_CONTENT_PACK_CHECKSUM_KEY)
	)


func _source_image() -> Image:
	var image := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.2, 0.6, 0.9))
	return image


func _write_json(path: String, data: Dictionary) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(data))
	file.close()
	return true


func _remove_slot_artifacts(root: String) -> void:
	for slot in range(1, SaveSlots.SLOT_COUNT + 1):
		for path in SaveSlots.slot_artifact_paths(root, slot):
			if FileAccess.file_exists(path):
				DirAccess.remove_absolute(path)


func _check(condition: bool, name: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(name)


func _print_result(problem: String) -> void:
	if problem.is_empty() and _failures.is_empty():
		print((
			"SLOT_METADATA_WRITE status=ok checks=%d manual=1 pause=1 async=1 "
			+ "save_as=1 pose=1 atomic=1 fields=1"
		) % _checks)
		_quit(0)
		return
	var detail := problem if not problem.is_empty() else ",".join(_failures)
	printerr("SLOT_METADATA_WRITE_FAIL %s" % detail)
	print("SLOT_METADATA_WRITE status=error checks=%d problems=%s" % [_checks, detail])
	_quit(1)


func _quit(code: int) -> void:
	var tree := Engine.get_main_loop()
	if tree is SceneTree:
		(tree as SceneTree).quit(code)
