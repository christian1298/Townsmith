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
	var multi_baseline_checksum := str(_world.core.world_placement_checksum())
	var multi_baseline_balance := float(_world.core.economy_state().get("balance", 0.0))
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
	_check(str(_world.core.world_placement_checksum()) == multi_baseline_checksum, "overlap_checksum")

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
	_check(after_checksum != multi_baseline_checksum, "checksum_moved")
	_check(float(_world.core.economy_state().get("balance", 0.0)) == multi_baseline_balance, "cost_neutral")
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
	_check(str(_world.core.world_placement_checksum()) == multi_baseline_checksum, "undo_checksum")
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

	# --- multi-select Shift-click, batch preview/confirm, one Ctrl+Z undo ---
	_world.first_click_guard = false
	_world.i18n.set_locale("en")
	var incomplete_spot := _find_visible_spot(FIXTURE_X, FIXTURE_Z + SPOT_STEP * 3.0)
	_check(is_finite(incomplete_spot.x) and is_finite(incomplete_spot.y), "multi.incomplete_spot")
	if not is_finite(incomplete_spot.x) or not is_finite(incomplete_spot.y):
		_report("incomplete_spot")
		return
	var incomplete_id := _place_incomplete(incomplete_spot)
	_check(incomplete_id >= 0 and incomplete_id != id and incomplete_id != second_id, "multi.place_incomplete")
	if incomplete_id < 0:
		_report("place_incomplete")
		return
	var incomplete_before := _placement_for(incomplete_id)
	_world.selected_id = id
	_check(_world._toggle_building_move(), "multi.arm")
	_check(int(_world.building_move.move_state().get("count", 0)) == 1, "multi.arm_single")
	var second_screen := _placement_screen(second_id)
	var incomplete_screen := _placement_screen(incomplete_id)
	_check(_in_viewport(second_screen), "multi.second_visible")
	_check(_in_viewport(incomplete_screen), "multi.incomplete_visible")

	# Shift-click adds the completed second building; toggling removes/re-adds.
	_shift_click(second_screen)
	state = _world.building_move.move_state()
	_check(int(state.get("count", 0)) == 2, "multi.shift_added")
	var selection: Array = state.get("selection", [])
	_check(selection.size() == 2 and int(selection[0]) == id \
		and int(selection[1]) == second_id, "multi.selection_sorted")
	var en_multi_chip := str(_world.move_chip_label.text)
	var en_multi_tooltip := str(_world.move_chip.tooltip_text)
	var en_multi_a11y := str(_world.move_chip_label.accessibility_name)
	_check(en_multi_chip.contains("2") and en_multi_chip.contains("Acceptance House"), "multi.chip")
	_check(en_multi_chip.length() <= 120, "multi.chip_bound")
	_check(en_multi_tooltip.length() > 0 and en_multi_tooltip.length() <= 160, "multi.tooltip")
	_check(en_multi_a11y.length() > 0 and en_multi_a11y.length() <= 120, "multi.a11y_bound")
	_check(en_multi_a11y == str(_world.move_chip_label.accessibility_description), "multi.a11y_mirror")
	_shift_click(second_screen)
	_check(int(_world.building_move.move_state().get("count", 0)) == 1, "multi.shift_toggled_off")
	_shift_click(second_screen)
	_check(int(_world.building_move.move_state().get("count", 0)) == 2, "multi.shift_toggled_on")

	# Shift-click on the open construction site is refused with localized copy
	# and keeps the completed selection.
	_shift_click(incomplete_screen)
	state = _world.building_move.move_state()
	_check(int(state.get("count", 0)) == 2, "multi.incomplete_kept_selection")
	_check(_world.modal_label.visible \
		and str(_world.modal_label.text).contains("under construction"), "multi.incomplete_copy")

	# Batch preview rejects a destination overlapping the stationary open site
	# and mutates nothing.
	var batch_baseline_checksum := str(_world.core.world_placement_checksum())
	var batch_baseline_balance := float(_world.core.economy_state().get("balance", 0.0))
	var batch_baseline_construction := str(_world.core.construction_checksum())
	var id_before := _placement_for(id)
	var second_before := _placement_for(second_id)
	var incomplete_center: PackedFloat32Array = incomplete_before.get("center", PackedFloat32Array())
	var group_offset := Vector2i(
		floori(second_before.get("center", PackedFloat32Array())[0]) \
			- floori(id_before.get("center", PackedFloat32Array())[0]),
		floori(second_before.get("center", PackedFloat32Array())[2]) \
			- floori(id_before.get("center", PackedFloat32Array())[2])
	)
	_world.building_move.set_cell(
		Vector2i(floori(incomplete_center[0]), floori(incomplete_center[2])) - group_offset
	)
	state = _world.building_move.move_state()
	_check(not bool(state.get("valid", true)), "multi.overlap_invalid")
	_check(str(state.get("reason", "")) != "", "multi.invalid_reason")
	var refused_batch: Dictionary = _world.building_move.confirm()
	_check(not bool(refused_batch.get("ok", true)), "multi.overlap_refused")
	_check(str(_world.core.world_placement_checksum()) == batch_baseline_checksum, "multi.overlap_unchanged")

	# Find a valid group target preserving the relative offset.
	var primary_anchor := Vector2i(
		floori(id_before.get("center", PackedFloat32Array())[0]),
		floori(id_before.get("center", PackedFloat32Array())[2])
	)
	var chosen := Vector2i(-999999, -999999)
	for ring in range(1, 10):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := primary_anchor + Vector2i(dx, dz) * int(SPOT_STEP)
				_world.building_move.set_cell(candidate)
				if bool(_world.building_move.move_state().get("valid", false)):
					chosen = candidate
					break
			if chosen.x != -999999:
				break
		if chosen.x != -999999:
			break
	_check(chosen.x != -999999, "multi.valid_target")
	if chosen.x == -999999:
		_report("no_valid_target")
		return
	state = _world.building_move.move_state()
	var targets: Array = state.get("targets", [])
	_check(targets.size() == 2, "multi.preview_count")
	if targets.size() == 2:
		_check(int(targets[0].get("id", -1)) == id and int(targets[1].get("id", -1)) == second_id,
			"multi.preview_order")
		_check(Vector2i(targets[0].get("cell", [0, 0])[0], targets[0].get("cell", [0, 0])[1]) == chosen,
			"multi.preview_pivot")
		var second_target_cell := Vector2i(
			int(targets[1].get("cell", [0, 0])[0]),
			int(targets[1].get("cell", [0, 0])[1])
		)
		_check(second_target_cell == chosen + group_offset, "multi.preview_offset")

	# Rotating the ghost rotates every selected placement around the pivot.
	_world.building_move.rotate_ghost()
	state = _world.building_move.move_state()
	targets = state.get("targets", [])
	if targets.size() == 2:
		var rotated_offset_v := Vector3(float(group_offset.x), 0.0, float(group_offset.y)).rotated(
			Vector3.UP, deg_to_rad(90.0)
		)
		var rotated_offset := Vector2i(roundi(rotated_offset_v.x), roundi(rotated_offset_v.z))
		_check(int(targets[0].get("rotation", 0)) == 90 \
			and int(targets[1].get("rotation", 0)) == 90, "multi.rotate_both")
		var rotated_second_cell := Vector2i(
			int(targets[1].get("cell", [0, 0])[0]),
			int(targets[1].get("cell", [0, 0])[1])
		)
		_check(rotated_second_cell == chosen + rotated_offset, "multi.rotate_offset")
	for _turn in range(3):
		_world.building_move.rotate_ghost()
	_world.building_move.set_cell(chosen)
	state = _world.building_move.move_state()
	_check(bool(state.get("valid", false)) and int(state.get("rotation", -1)) == 0, "multi.rotate_restore")

	# Confirm the batch as one bridge transaction.
	_check(_world._confirm_building_move(), "multi.confirm")
	var moved_checksum := str(_world.core.world_placement_checksum())
	_check(moved_checksum != batch_baseline_checksum, "multi.checksum_moved")
	_check(float(_world.core.economy_state().get("balance", 0.0)) == batch_baseline_balance,
		"multi.cost_neutral")
	_check(str(_world.core.construction_checksum()) == batch_baseline_construction, "multi.construction")
	_check(_placement_for(incomplete_id) == incomplete_before, "multi.incomplete_untouched")
	var moved_id := _placement_for(id)
	var moved_second := _placement_for(second_id)
	_check(floori(moved_id.get("center", PackedFloat32Array())[0]) == chosen.x \
		and floori(moved_id.get("center", PackedFloat32Array())[2]) == chosen.y, "multi.id_moved")
	_check(floori(moved_second.get("center", PackedFloat32Array())[0]) == chosen.x + group_offset.x \
		and floori(moved_second.get("center", PackedFloat32Array())[2]) == chosen.y + group_offset.y,
		"multi.second_moved")
	for pair in [[id, id_before, moved_id], [second_id, second_before, moved_second]]:
		var before_rec: Dictionary = pair[1]
		var after_rec: Dictionary = pair[2]
		_check(str(after_rec.get("blueprint_hash", "")) == str(before_rec.get("blueprint_hash", "")),
			"multi.blueprint_preserved")
		_check(str(after_rec.get("name", "")) == BUILDING_NAME, "multi.name_preserved")
		_check(float(after_rec.get("material_cost", -1.0)) == float(before_rec.get("material_cost", -2.0)),
			"multi.cost_preserved")
		_check(after_rec.get("condition_at_s", null) == before_rec.get("condition_at_s", null),
			"multi.stamp_preserved")
		_check(bool(_world._construction_site_for(int(pair[0])).get("complete", false)),
			"multi.complete_preserved")
	_check(str(_world.modal_label.text).contains("2 buildings moved"), "multi.done_copy")

	# One Ctrl+Z restores both placements and the exact pre-move checksum; a
	# second Ctrl+Z does not undo the batch again.
	var undo_count_before := int(_world.building_move.move_state().get("undos", 0))
	_ctrl_z()
	state = _world.building_move.move_state()
	_check(bool(state.get("undo_checksum_ok", false)), "multi.undo_checksum_ok")
	_check(str(_world.core.world_placement_checksum()) == batch_baseline_checksum, "multi.undo_checksum")
	_check(_placement_for(id) == id_before, "multi.undo_id_restored")
	_check(_placement_for(second_id) == second_before, "multi.undo_second_restored")
	_check(int(state.get("undos", 0)) == undo_count_before + 1, "multi.undo_one_entry")
	_check(not bool(state.get("has_undo", true)), "multi.undo_single_level")
	_check(str(_world.modal_label.text).contains("Batch move undone"), "multi.undo_copy")
	_ctrl_z()
	_check(str(_world.core.world_placement_checksum()) == batch_baseline_checksum, "multi.undo_twice_unchanged")
	_check(int(_world.building_move.move_state().get("undos", 0)) == undo_count_before + 1,
		"multi.undo_no_repeat")

	# Drag box replaces the selection with every completed placement whose
	# projected centre lies inside the rectangle (ascending id) and reports an
	# incomplete placement inside the box as skipped.
	_shift_click(second_screen)
	_check(int(_world.building_move.move_state().get("count", 0)) == 1, "drag.start_single")
	var id_screen := _placement_screen(id)
	incomplete_screen = _placement_screen(incomplete_id)
	var points: Array[Vector2] = [id_screen, second_screen, incomplete_screen]
	var min_point: Vector2 = points[0]
	var max_point: Vector2 = points[0]
	for point in points:
		min_point = Vector2(minf(min_point.x, point.x), minf(min_point.y, point.y))
		max_point = Vector2(maxf(max_point.x, point.x), maxf(max_point.y, point.y))
	var drag_start := Vector2(maxf(min_point.x - 12.0, 0.0), maxf(min_point.y - 12.0, 0.0))
	var drag_end := Vector2(
		minf(max_point.x + 12.0, _world.get_viewport().get_visible_rect().size.x),
		minf(max_point.y + 12.0, _world.get_viewport().get_visible_rect().size.y)
	)
	_world._unhandled_input(_mouse_button_event(drag_start, true, false))
	_world._input(_mouse_motion_event(drag_end))
	_check(bool(_world.building_move.move_state().get("drag_active", false)), "drag.active")
	_check(_world.move_drag_box != null and _world.move_drag_box.visible, "drag.box_visible")
	_world._unhandled_input(_mouse_button_event(drag_end, false, false))
	state = _world.building_move.move_state()
	_check(not bool(state.get("drag_active", true)), "drag.ended")
	_check(_world.move_drag_box != null and not _world.move_drag_box.visible, "drag.box_hidden")
	selection = state.get("selection", [])
	_check(selection.size() == 2 and int(selection[0]) == id and int(selection[1]) == second_id,
		"drag.selection_replaced")
	_check(int(state.get("skipped_incomplete", 0)) >= 1, "drag.skipped_incomplete")
	_check(str(_world.modal_label.text).contains("Skipped"), "drag.skipped_copy")

	# Multi chip/tooltip/a11y EN/DE copy stays bounded and localized.
	_world.i18n.set_locale("de")
	_world._refresh_building_move()
	var de_multi_chip := str(_world.move_chip_label.text)
	var de_multi_tooltip := str(_world.move_chip.tooltip_text)
	var de_multi_a11y := str(_world.move_chip_label.accessibility_name)
	_check(de_multi_chip.contains("2") and de_multi_chip.contains("verschieben"), "multi.chip_de")
	_check(de_multi_chip != en_multi_chip, "multi.chip_locale_differs")
	_check(de_multi_tooltip != en_multi_tooltip and de_multi_tooltip.length() <= 160, "multi.tooltip_de")
	_check(de_multi_a11y != en_multi_a11y and de_multi_a11y.length() <= 120, "multi.a11y_de")
	_world.i18n.set_locale("en")
	_world._refresh_building_move()
	_world._cancel_building_move()

	_report("")


func _report(reason: String) -> void:
	if reason == "" and _failures.is_empty():
		print(
			"BUILDING_MOVE status=ok checks=%d move=1 id=1 overlap=1 undo=1 cost=0 pad=1 i18n=1 multi=1 select=1 drag=1 batch=1 undo_batch=1"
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


func _placement_screen(id: int) -> Vector2:
	var placement := _placement_for(id)
	var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	if center.size() != 3 or _world.camera == null:
		return Vector2(-999999, -999999)
	return _world.camera.unproject_position(Vector3(center[0], center[1], center[2]))


func _in_viewport(point: Vector2) -> bool:
	if not is_finite(point.x) or not is_finite(point.y):
		return false
	var size: Vector2 = _world.get_viewport().get_visible_rect().size
	return point.x >= 0.0 and point.y >= 0.0 and point.x <= size.x and point.y <= size.y


func _mouse_button_event(screen: Vector2, pressed: bool, shift: bool) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.shift_pressed = shift
	event.position = screen
	event.global_position = screen
	return event


func _mouse_motion_event(screen: Vector2) -> InputEventMouseMotion:
	var event := InputEventMouseMotion.new()
	event.position = screen
	event.global_position = screen
	return event


func _shift_click(screen: Vector2) -> void:
	_world._unhandled_input(_mouse_button_event(screen, true, true))


func _ctrl_z() -> void:
	var event := InputEventKey.new()
	event.physical_keycode = KEY_Z
	event.ctrl_pressed = true
	event.pressed = true
	_world._unhandled_input(event)


func _find_visible_spot(x: float, z: float) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var spot := Vector2(x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP)
				var ground: float = _world.core.world_height_at(SEED, spot.x, spot.y)
				if ground < 0.0:
					continue
				if not _in_viewport(_world.camera.unproject_position(
					Vector3(spot.x, ground + 3.0, spot.y)
				)):
					continue
				var result: Dictionary = _world.core.world_validate_placement(
					SEED, _blueprint_path, spot.x, spot.y, 0
				)
				if bool(result.get("ok", false)):
					return spot
	return Vector2(INF, INF)


func _place_incomplete(spot: Vector2) -> int:
	var result: Dictionary = _world.core.world_place_blueprint(
		SEED, _blueprint_path, spot.x, spot.y, 0
	)
	if not bool(result.get("ok", false)):
		_check(false, "place_incomplete:%s" % str(result.get("error_code", result.get("error", "?"))))
		return -1
	var placement = result.get("placement", {})
	if not (placement is Dictionary):
		return -1
	return int((placement as Dictionary).get("id", -1))


func _placement_for(id: int) -> Dictionary:
	var state = _world.core.world_placements()
	if typeof(state) != TYPE_DICTIONARY:
		return {}
	for placement in (state as Dictionary).get("placements", []):
		if placement is Dictionary and int(placement.get("id", -1)) == id:
			return placement
	return {}
