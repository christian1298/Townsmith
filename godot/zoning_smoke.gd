extends SceneTree

## Headless zoning contract (docs/02, docs/100, D-050).
##
## Drives the real bridge: paint and erase batches, deterministic checksums,
## mix derivation, the optional world-save field, and the empty-world byte
## guarantee. The overlay and legend are checked through the same class the
## world scene uses, with no display.

const SEED := 2026

var checks := 0

func _fail(check: String, detail := "") -> void:
	print("ZONING status=error check=%s detail=%s" % [check, detail])
	quit(1)

func _ok(condition: bool, check: String, detail := "") -> void:
	if not condition:
		_fail(check, detail)
		return
	checks += 1

func _packed(cells: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	for cell in cells:
		out.append(int(cell[0]))
		out.append(int(cell[1]))
	return out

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

func _init() -> void:
	var base := OS.get_user_data_dir().path_join("world_zoning_smoke")
	_remove_tree(base)
	DirAccess.make_dir_recursive_absolute(base)
	var save_path := base.path_join("world.json")
	var empty_path := base.path_join("world_empty.json")

	var core = TownsmithCore.new()
	var homes := [[0, 0], [1, 0], [2, 0], [3, 0], [4, 0]]
	var work := [[10, 10], [11, 10]]
	var industry := [[20, 10]]
	var park := [[30, 10]]
	var painted: Dictionary = core.zone_paint(SEED, _packed(homes), "residential")
	_ok(painted.get("ok", false) and int(painted.get("painted", 0)) == 5, "paint")
	core.zone_paint(SEED, _packed(work), "commercial")
	core.zone_paint(SEED, _packed(industry), "industrial")
	core.zone_paint(SEED, _packed(park), "park")
	var state: Dictionary = core.zone_state(SEED)
	_ok(int(state.get("count", 0)) == 9, "count")
	var checksum := str(state.get("checksum", ""))
	# Re-painting the same cells is idempotent and deterministic.
	core.zone_paint(SEED, _packed(homes), "residential")
	_ok(
		str(core.zone_state(SEED).get("checksum", "")) == checksum,
		"deterministic",
	)

	# Erase one home and verify the count and checksum move.
	var erased: Dictionary = core.zone_erase(SEED, _packed([[4, 0]]))
	_ok(int(erased.get("erased", 0)) == 1, "erase")
	_ok(int(erased.get("count", 0)) == 8, "erase_count")
	var after_erase := str(erased.get("checksum", ""))
	_ok(after_erase != checksum, "erase_checksum")

	# Mix derivation: 4 homes, 3 work cells, 1 park.
	var mix: Dictionary = core.zone_state(SEED).get("mix", {})
	_ok(int(mix.get("home_cells", 0)) == 4, "mix_home")
	_ok(int(mix.get("work_cells", 0)) == 3, "mix_work")
	_ok(absf(float(mix.get("home_share", 0.0)) - 4.0 / 7.0) < 0.0001, "mix_home_share")
	_ok(absf(float(mix.get("work_share", 0.0)) - 3.0 / 7.0) < 0.0001, "mix_work_share")

	# The overlay renders from zone_state and the legend names every colour.
	var overlay = ZoneOverlay.new()
	overlay.configure(null)
	var shown: int = overlay.refresh(core, SEED)
	_ok(shown == 8, "overlay")
	overlay.set_overlay_visible(false)
	_ok(not overlay.overlay_visible(), "overlay_off")
	overlay.set_overlay_visible(true)
	_ok(overlay.overlay_visible(), "overlay_on")
	var legend := overlay.legend_text()
	var colors := {}
	for kind in ZoneOverlay.ZONE_ORDER:
		colors[ZoneOverlay.ZONE_COLORS[kind]] = true
	_ok(colors.size() == 4, "legend_colors")
	for needle in ["Residential", "Commercial", "Industrial", "Park", "green", "blue", "amber", "teal"]:
		_ok(legend.contains(needle), "legend_" + needle.to_lower())

	# Save/load roundtrip keeps cells, checksum, and the optional field.
	var saved: Dictionary = core.world_save(save_path)
	_ok(saved.get("ok", false), "save", str(saved.get("error_code", "")))
	var saved_text := FileAccess.get_file_as_string(save_path)
	_ok(saved_text.contains("\"zones\""), "save_field")
	var loaded_core = TownsmithCore.new()
	var loaded: Dictionary = loaded_core.world_load(save_path, SEED)
	_ok(loaded.get("ok", false), "load", str(loaded.get("error_code", "")))
	var reloaded: Dictionary = loaded_core.zone_state(SEED)
	_ok(int(reloaded.get("count", 0)) == 8, "persist_count")
	_ok(str(reloaded.get("checksum", "")) == after_erase, "persist")

	# An empty store keeps the save bytes identical and writes no field.
	var empty_core = TownsmithCore.new()
	empty_core.zone_paint(SEED, PackedInt32Array(), "park")
	var before: Dictionary = empty_core.world_save(empty_path)
	_ok(before.get("ok", false), "empty_save")
	var before_text := FileAccess.get_file_as_string(empty_path)
	_ok(not before_text.contains("\"zones\""), "empty_no_field")
	empty_core.zone_paint(SEED, _packed([[0, 0], [1, 0]]), "residential")
	empty_core.zone_erase(SEED, _packed([[0, 0], [1, 0]]))
	var after: Dictionary = empty_core.world_save(empty_path)
	_ok(after.get("ok", false), "empty_save_after")
	_ok(
		FileAccess.get_file_as_string(empty_path) == before_text,
		"empty_bytes",
	)

	print(
		"ZONING status=ok checks=%d paint=1 erase=1 overlay=1 legend=1 persist=1 mix=1 empty=1"
		% checks
	)
	quit(0)
