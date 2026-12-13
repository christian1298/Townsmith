extends Node3D

## Headless contract for the completed-building move tool (docs/100 B-40,
## docs/101).
##
## Boots the real world scene and drives the real tool, the real bridge move, and
## the real HUD chip. Covered:
##   move    - a completed building relocates to a free cell and keeps its id,
##             blueprint, name, cost, condition, and repair stamp
##   cost    - `charge` is 0 and the treasury balance does not move
##   overlap - a target cell occupied by another placement is refused and the
##             placement checksum is unchanged
##   undo    - Ctrl+Z's handler restores the exact placement checksum
##   pad     - pad rotate, cancel, and accept all drive the armed tool
##   i18n    - the chip reads EN and DE
##
## Run with `--headless`; prints one stable line plus the smoke marker.

const WorldScene = preload("res://world_placement.tscn")

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const SECOND_X := 193.0
const BUILDING_NAME := "Acceptance House"
const SPOT_STEP := 8.0
const SPOT_RINGS := 16
const A11Y_LIMIT := 160

var _world
var _checks := 0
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
	_world.reset_notification_history()
	_blueprint_path = _ensure_blueprint()
	if _blueprint_path.is_empty():
		_report("blueprint")
		return

	# --- arm on a completed building -------------------------------------
	var id := _place_and_complete(_find_spot(FIXTURE_X, FIXTURE_Z))
	_check(id >= 0, "place")
	if id < 0:
		_report("place")
		return
	var before_record := _placement_for(id)
	var before_checksum := str(_world.core.world_placement_checksum())
	var before_balance := float(_world.core.economy_state().get("balance", 0.0))
	var before_condition := float(before_record.get("condition", -1.0))
	var before_stamp: Variant = before_record.get("condition_at_s", null)

	_world.selected_id = id
	_check(_world._toggle_building_move(), "arm")
	var state: Dictionary = _world.building_move.move_state()
	_check(bool(state.get("armed", false)), "armed")
	_check(int(state.get("id", -1)) == id, "armed_id")
	_check(_world.move_chip.visible, "chip_visible")
	var en_chip := str(_world.move_chip_label.text)
	_check(en_chip.contains("Move"), "chip_en")
	_check(en_chip.contains(BUILDING_NAME), "chip_name")
	_check(str(_world.move_chip_label.accessibility_name) != "", "a11y_name")
	_check(str(_world.move_chip_label.accessibility_name).length() <= A11Y_LIMIT, "a11y_bound")
	_check(_world.move_chip_label.accessibility_name == \
		_world.move_chip_label.accessibility_description, "a11y_mirror")

	# --- overlap is refused and the world is untouched --------------------
	var second_id := _place_and_complete(_find_spot(SECOND_X, FIXTURE_Z))
	_check(second_id >= 0 and second_id != id, "second_place")
	# Baseline after the second site exists: the overlap refusal and the move
	# undo are both measured against it, and the second placement is the only
	# thing that ever charged the treasury.
	var baseline_checksum := str(_world.core.world_placement_checksum())
	var baseline_balance := float(_world.core.economy_state().get("balance", 0.0))
	var second_record := _placement_for(second_id)
	var second_center: PackedFloat32Array = second_record.get("center", PackedFloat32Array())
	_check(second_center.size() == 3, "second_center")
	_world.building_move.set_cell(Vector2i(floori(second_center[0]), floori(second_center[2])))
	_world._refresh_building_move()
	state = _world.building_move.move_state()
	_check(not bool(state.get("valid", true)), "overlap_invalid")
	_check(str(state.get("reason", "")) == "overlap", "overlap_reason")
	_check(str(_world.move_chip_label.text).contains("blocked"), "chip_blocked")
	var refused: Dictionary = _world.building_move.confirm()
	_check(not bool(refused.get("ok", true)), "overlap_refused")
	_check(str(_world.core.world_placement_checksum()) == baseline_checksum, "overlap_checksum")

	# --- a successful move is free and identity-preserving ----------------
	var target := _find_spot(FIXTURE_X + SPOT_STEP * 4.0, FIXTURE_Z + SPOT_STEP * 2.0)
	_world.building_move.set_cell(Vector2i(floori(target.x), floori(target.y)))
	state = _world.building_move.move_state()
	_check(bool(state.get("valid", false)), "target_valid")
	var moved: Dictionary = _world.building_move.confirm()
	_check(bool(moved.get("ok", false)), "move_ok")
	_check(float(moved.get("charge", -1.0)) == 0.0, "move_charge")
	_check(float(state.get("charge", -1.0)) == 0.0, "state_charge")
	var after_checksum := str(_world.core.world_placement_checksum())
	_check(after_checksum != baseline_checksum, "checksum_moved")
	_check(float(_world.core.economy_state().get("balance", 0.0)) == baseline_balance, "cost_neutral")
	var after_record := _placement_for(id)
	_check(int(after_record.get("id", -1)) == id, "id_preserved")
	_check(str(after_record.get("blueprint_hash", "")) \
		== str(before_record.get("blueprint_hash", "")), "blueprint_preserved")
	_check(str(after_record.get("name", "")) == BUILDING_NAME, "name_preserved")
	_check(float(after_record.get("material_cost", -1.0)) \
		== float(before_record.get("material_cost", -2.0)), "cost_field_preserved")
	_check(absf(float(after_record.get("condition", -1.0)) - before_condition) < 0.001,
		"condition_preserved")
	_check(after_record.get("condition_at_s", null) == before_stamp, "stamp_preserved")
	_check(float((after_record.get("center", PackedFloat32Array()) as PackedFloat32Array)[0]) \
		== float(floori(target.x)), "center_moved")
	var site: Dictionary = _world._construction_site_for(id)
	_check(bool(site.get("complete", false)), "completion_preserved")

	# --- undo restores the exact placement checksum -----------------------
	_check(_world._undo_building_move(), "undo")
	state = _world.building_move.move_state()
	_check(bool(state.get("undo_checksum_ok", false)), "undo_checksum_ok")
	_check(str(_world.core.world_placement_checksum()) == baseline_checksum, "undo_checksum")
	var restored := _placement_for(id)
	var restored_center: PackedFloat32Array = restored.get("center", PackedFloat32Array())
	_check(restored_center.size() == 3, "restored_center")
	_check(restored_center[0] == float(before_record.get("center", PackedFloat32Array())[0]),
		"restored_anchor")
	_check(not bool(_world.building_move.move_state().get("has_undo", true)), "undo_single")

	# --- pad path: rotate, cancel, accept ---------------------------------
	_arm(id)
	var armed_rotation := int(_world.building_move.move_state().get("rotation", 0))
	_world.gamepad_action("rotate")
	_check(int(_world.building_move.move_state().get("rotation", 0)) \
		== (armed_rotation + 90) % 360, "pad_rotate")
	# A successful move re-selects the building, so B closes its detail card
	# first (the documented focus chain); the second B cancels the tool.
	_world._close_building_detail()
	_world.gamepad_action("ui_cancel")
	_check(not bool(_world.building_move.move_state().get("armed", true)), "pad_cancel")
	_check(not _world.move_chip.visible, "chip_hidden")
	_arm(id)
	_world.building_move.set_cell(Vector2i(floori(target.x), floori(target.y)))
	_world._refresh_building_move()
	_world.gamepad_action("ui_accept")
	_check(str(_world.core.world_placement_checksum()) != before_checksum, "pad_accept")
	_check(_world._undo_building_move(), "pad_undo")

	# --- EN/DE chip copy --------------------------------------------------
	_arm(id)
	_world.i18n.set_locale("de")
	_world.building_move.set_cell(Vector2i(floori(target.x), floori(target.y)))
	_world._refresh_building_move()
	var de_chip := str(_world.move_chip_label.text)
	_check(de_chip.contains("Verschieben"), "chip_de")
	_check(de_chip != en_chip, "chip_locale_differs")
	_world.i18n.set_locale("en")
	_world._refresh_building_move()
	_check(str(_world.move_chip_label.text).contains("Move"), "chip_en_restore")
	_world._cancel_building_move()

	_report("")


func _report(reason: String) -> void:
	if reason == "" and _failures.is_empty():
		print(
			"BUILDING_MOVE status=ok checks=%d move=1 id=1 overlap=1 undo=1 cost=0 pad=1 i18n=1"
			% _checks
		)
		print("BUILDING_MOVE_SMOKE status=ok")
		get_tree().quit(0)
		return
	var detail := reason if reason != "" else ",".join(_failures)
	print("BUILDING_MOVE status=failed checks=%d reason=%s" % [_checks, detail])
	print("BUILDING_MOVE_SMOKE status=failed")
	get_tree().quit(1)


## Arm the tool for `id` without cancelling an already-armed tool: undo keeps
## the tool armed, so a blind toggle would disarm it.
func _arm(id: int) -> bool:
	_world.selected_id = id
	if _world.building_move.is_armed():
		return true
	return _world._toggle_building_move()


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok


## Deterministic acceptance-house fixture, written under the smoke's own user
## directory so it never touches a real library.
func _ensure_blueprint() -> String:
	var root := OS.get_user_data_dir().path_join("building_move_smoke")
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
				var spot := Vector2(x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP)
				var result: Dictionary = _world.core.world_validate_placement(
					SEED, _blueprint_path, spot.x, spot.y, 0
				)
				if bool(result.get("ok", false)):
					return spot
	return Vector2(x, z)


func _place_and_complete(spot: Vector2) -> int:
	var result: Dictionary = _world.core.world_place_blueprint(
		SEED, _blueprint_path, spot.x, spot.y, 0
	)
	if not bool(result.get("ok", false)):
		_check(false, "place:%s" % str(result.get("error_code", result.get("error", "?"))))
		return -1
	var placement = result.get("placement", {})
	if not (placement is Dictionary):
		return -1
	var id := int((placement as Dictionary).get("id", -1))
	_world.core.construction_add_materials(1000000)
	for _step in range(6):
		if bool(_world._construction_site_for(id).get("complete", false)):
			break
		_world._advance_construction(1000.0)
	return id if bool(_world._construction_site_for(id).get("complete", false)) else -1


func _placement_for(id: int) -> Dictionary:
	var state = _world.core.world_placements()
	if typeof(state) != TYPE_DICTIONARY:
		return {}
	for placement in (state as Dictionary).get("placements", []):
		if placement is Dictionary and int(placement.get("id", -1)) == id:
			return placement
	return {}
