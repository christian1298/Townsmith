extends Node3D

## Headless contract for the bounded footpath/shortcut undo history
## (docs/02 footpath note; docs/100 B-58 follow-up).
##
## Boots the real world scene and drives the real `PedestrianTool`, Ctrl+Z
## handler, pad actions, HUD chip, coverage overlay, and authoritative bridge:
##   stack  - multiple adds/removes record exact path/checksum/amount entries
##   undo   - repeated Ctrl+Z / undo reverts LIFO to exact store checksums
##   refund - each undo refunds the full add charge or debits the 50% removal
##   cap    - depth 8 evicts the oldest entry safely
##   reset  - save/load, reload, and clear reset the stack; photo/pause gate
##   stale  - changed paths refuse undo without mutating store or treasury
##   pad    - pad adds/removes and undo preserve markers/focus controls
##   i18n   - EN/DE undo hints and bounded a11y copy
##
## Prints one stable line:
##   PEDESTRIAN_UNDO_STACK status=ok checks=<n> stack=1 undo=1 refund=1 cap=1 reset=1 stale=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")

const SEED := 2026
const FIXTURE_X := 169
const FIXTURE_Z := 125
const STARTING_BALANCE := 100000.0
const PATH_LENGTH := 12
const SHORTCUT_LENGTH := 10
const CAP_LENGTH := 4
const WATER_FLOOR := 25.0
const MAX_FLAT_RANGE := 2.0
const I18N_KEYS := [
	"base.ui.pedestrian.kind.footpath",
	"base.ui.pedestrian.kind.shortcut",
	"base.ui.pedestrian.enter",
	"base.ui.pedestrian.enter_remove",
	"base.ui.pedestrian.unavailable",
	"base.ui.pedestrian.cancelled",
	"base.ui.pedestrian.done",
	"base.ui.pedestrian.removed",
	"base.ui.pedestrian.remove_failed",
	"base.ui.pedestrian.failed",
	"base.ui.pedestrian.undo_added",
	"base.ui.pedestrian.undo_removed",
	"base.ui.pedestrian.undo_empty",
	"base.ui.pedestrian.undo_stale",
	"base.ui.pedestrian.undo_failed",
	"base.ui.pedestrian.chip_undo",
	"base.ui.pedestrian.chip_undo_none",
	"base.ui.pedestrian.chip_ready",
	"base.ui.pedestrian.chip_armed",
	"base.ui.pedestrian.chip_blocked",
	"base.ui.pedestrian.chip_remove_ready",
	"base.ui.pedestrian.chip_remove_none",
	"base.ui.pedestrian.chip_idle",
	"base.ui.pedestrian.overlay_line",
	"base.ui.pedestrian.a11y",
]

var _world
var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _key(code: int, shift := false, ctrl := false) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.shift_pressed = shift
	event.ctrl_pressed = ctrl
	event.pressed = true
	return event


func _check(ok: bool, label: String, detail := "") -> bool:
	_checks += 1
	if not ok:
		_failures.append(label if detail.is_empty() else "%s(%s)" % [label, detail])
	return ok


func _height(x: int, z: int) -> float:
	return float(_world.core.world_height_at(SEED, float(x), float(z)))


func _flat_rect(origin: Vector2i) -> bool:
	var min_height := 999.0
	var max_height := -1.0
	for x in range(origin.x - 1, origin.x + PATH_LENGTH + 2):
		for z in range(origin.y - 1, origin.y + SHORTCUT_LENGTH + 1):
			var height := _height(x, z)
			if height <= WATER_FLOOR:
				return false
			min_height = minf(min_height, height)
			max_height = maxf(max_height, height)
			if max_height - min_height > MAX_FLAT_RANGE:
				return false
	return true


func _find_flat_origin() -> Vector2i:
	for ring in range(0, 14):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var origin := Vector2i(FIXTURE_X + dx * 8, FIXTURE_Z + dz * 8)
				if _flat_rect(origin):
					return origin
	return Vector2i(-999999, -999999)


func _balance() -> float:
	return float(_world.core.economy_state().get("balance", 0.0))


func _economy_open() -> bool:
	return bool(_world.core.economy_state().get("open", false))


func _ped_checksum() -> String:
	return str(_world.core.pedestrian_state().get("checksum", ""))


func _ped_open() -> bool:
	return bool(_world.core.pedestrian_state().get("open", false))


func _path_count() -> int:
	return int(_world.core.pedestrian_state().get("count", 0))


func _path_for_id(id: int) -> Dictionary:
	var state: Dictionary = _world.core.pedestrian_state()
	for path in state.get("paths", []):
		if path is Dictionary and int((path as Dictionary).get("id", -1)) == id:
			return path
	return {}


func _set_target_cell(cell: Vector2i) -> void:
	_world.target_x = float(cell.x)
	_world.target_z = float(cell.y)
	_world._refresh_pedestrian_cell()


func _ensure_armed(origin: Vector2i) -> void:
	if not _world.pedestrian_tool.is_armed():
		_set_target_cell(origin)
		_world._unhandled_input(_key(KEY_P, true))
	_world.pedestrian_tool.set_kind("footpath")


func _add_path_click(start: Vector2i, end: Vector2i) -> bool:
	_world._pedestrian_pointer_down_cell(start)
	_world._pedestrian_pointer_move_cell(end)
	_world._pedestrian_pointer_up_cell(end)
	return _world.pedestrian_tool.state().get("last_error", "") == ""


func _add_path_pad(start: Vector2i, end: Vector2i) -> bool:
	_set_target_cell(start)
	var start_result: bool = _world.gamepad_action("ui_accept").size() > 0
	_set_target_cell(end)
	var before_count := _path_count()
	_world.gamepad_action("ui_accept")
	return start_result and _path_count() == before_count + 1


func _reset_pedestrian(origin: Vector2i) -> void:
	_world.core.pedestrian_clear()
	_world.core.economy_clear()
	_world.pedestrian_tool.clear()
	_world.pedestrian_tool.refresh_network()
	_ensure_armed(origin)


func _run() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.reset_notification_history()
	var tool = _world.pedestrian_tool
	_check(tool != null, "tool_exists")
	if tool == null:
		_report()
		return
	_check(tool.has_ribbon_node(), "ribbon_nodes")
	_check(tool.undo_depth() == 0 and not tool.has_undo(), "initial_stack_empty")
	_check(tool.undo_limit() == 8, "undo_limit")

	var origin := _find_flat_origin()
	_check(origin.x != -999999, "flat_origin")
	if origin.x == -999999:
		_report()
		return
	var start1 := origin
	var end1 := origin + Vector2i(PATH_LENGTH, 0)
	var start2 := origin + Vector2i(0, SHORTCUT_LENGTH)
	var end2 := origin + Vector2i(PATH_LENGTH, SHORTCUT_LENGTH)
	var start3 := origin + Vector2i(PATH_LENGTH / 2, 0)
	var end3 := origin + Vector2i(PATH_LENGTH / 2, SHORTCUT_LENGTH)
	var baseline_checksum := _ped_checksum()
	var baseline_open := _ped_open()
	_check(not baseline_open and baseline_checksum == "0000000000000000", "baseline_neutral")

	# --- arm and empty stack refuses cleanly -----------------------------
	_set_target_cell(start1)
	_world._unhandled_input(_key(KEY_P, true))
	_check(tool.is_armed(), "arm")
	_check(str(_world.pedestrian_chip_label.text).contains(
		str(_world.i18n.t("base.ui.pedestrian.chip_undo_none"))), "chip_undo_unavailable")
	_check(str(_world.pedestrian_chip_label.accessibility_name) != "", "a11y_name")
	_check(str(_world.pedestrian_chip_label.accessibility_name).length() <= 200, "a11y_bound")
	_check(
		_world.pedestrian_chip_label.accessibility_name
			== _world.pedestrian_chip_label.accessibility_description,
		"a11y_mirror"
	)
	var empty_direct: Dictionary = tool.undo()
	_check(
		not bool(empty_direct.get("ok", true))
			and str(empty_direct.get("error_code", "")) == "undo_empty",
		"empty_direct"
	)
	_world._unhandled_input(_key(KEY_Z, false, true))
	_check(tool.undo_depth() == 0 and _ped_checksum() == baseline_checksum, "empty_noop")
	_check(
		str(_world.modal_label.text) == str(_world.i18n.t("base.ui.pedestrian.undo_empty")),
		"empty_modal"
	)

	# --- add 1: click-drag footpath, exact charge + first stack entry ----
	var economy_open_before_add1: bool = _economy_open()
	var balance_before_add1 := _balance() if economy_open_before_add1 else STARTING_BALANCE
	var committed_before := _add_path_click(start1, end1)
	_check(committed_before, "add1_ok")
	_check(_path_count() == 1 and tool.undo_depth() == 1, "add1_count_depth")
	var path1 := _path_for_id(tool.last_path_id())
	var path1_id := int(path1.get("id", -1))
	var checksum_after_add1 := _ped_checksum()
	var balance_after_add1 := _balance()
	var cost1 := float(PATH_LENGTH) * 40.0
	_check(absf((balance_after_add1 - balance_before_add1) + cost1) < 0.001, "add1_charge")
	_check(not _ped_open() or checksum_after_add1 != baseline_checksum, "add1_checksum_changed")
	var entries: Array = tool.undo_entries()
	_check(entries.size() == 1, "entry1_count")
	var e1: Dictionary = entries[0] if entries.size() > 0 else {}
	_check(str(e1.get("action", "")) == "add" and int(e1.get("id", -1)) == path1_id, "entry1_action_id")
	_check(absf(float(e1.get("amount", 0.0)) - cost1) < 0.001, "entry1_amount")
	_check(str(e1.get("before_checksum", "")) == baseline_checksum, "entry1_before_checksum")
	_check(str(e1.get("after_checksum", "")) == checksum_after_add1, "entry1_after_checksum")
	_check(not bool(e1.get("before_open", true)), "entry1_before_open")
	_check(tool.ribbon_count() == 1, "add1_ribbon")
	_world._refresh_pedestrian()
	var depth_chip := str(_world.pedestrian_chip_label.text)
	_check(depth_chip.contains("Undo 1"), "chip_undo_depth")

	# --- add 2: pad A twice, footpath ----
	_ensure_armed(origin)
	var committed_pad: bool = _add_path_pad(start2, end2)
	_check(committed_pad, "add2_pad")
	_check(_path_count() == 2 and tool.undo_depth() == 2, "add2_count_depth")
	var path2 := _path_for_id(tool.last_path_id())
	var path2_id := int(path2.get("id", -1))
	var checksum_after_add2 := _ped_checksum()
	var cost2 := float(PATH_LENGTH) * 40.0
	entries = tool.undo_entries()
	var e2: Dictionary = entries[1] if entries.size() > 1 else {}
	_check(str(e2.get("action", "")) == "add" and int(e2.get("id", -1)) == path2_id, "entry2_action_id")
	_check(absf(float(e2.get("amount", 0.0)) - cost2) < 0.001, "entry2_amount")
	_check(str(e2.get("before_checksum", "")) == checksum_after_add1, "entry2_before_checksum")
	_check(str(e2.get("after_checksum", "")) == checksum_after_add2, "entry2_after_checksum")

	# --- add 3: shortcut via X kind toggle + pad ----
	_world._unhandled_input(_key(KEY_X))
	_check(tool.kind() == "shortcut", "kind_shortcut")
	var committed_shortcut: bool = _add_path_pad(start3, end3)
	_check(committed_shortcut, "add3_shortcut_pad")
	_check(_path_count() == 3 and tool.undo_depth() == 3, "add3_count_depth")
	var shortcut_path := _path_for_id(tool.last_path_id())
	var shortcut_id := int(shortcut_path.get("id", -1))
	var checksum_after_add3 := _ped_checksum()
	var cost3 := float(SHORTCUT_LENGTH) * 40.0
	_check(str(shortcut_path.get("kind", "")) == "shortcut", "shortcut_stored")
	_check(tool.ribbon_count() == 3, "add3_ribbons")
	_check(
		tool._foot_multimesh.visible_instance_count == 2
			and tool._short_multimesh.visible_instance_count == 1,
		"add3_ribbon_kinds"
	)
	entries = tool.undo_entries()
	var e3: Dictionary = entries[2] if entries.size() > 2 else {}
	_check(str(e3.get("action", "")) == "add" and int(e3.get("id", -1)) == shortcut_id, "entry3_action_id")
	_check(absf(float(e3.get("amount", 0.0)) - cost3) < 0.001, "entry3_amount")
	_check(str(e3.get("before_checksum", "")) == checksum_after_add2, "entry3_before_checksum")
	_check(str(e3.get("after_checksum", "")) == checksum_after_add3, "entry3_after_checksum")
	_check(str((e3.get("path", {}) as Dictionary).get("kind", "")) == "shortcut", "entry3_path_kind")

	# --- failed / cancelled / no-op operations never push -----------------
	var depth_before_fail: int = tool.undo_depth()
	var count_before_fail := _path_count()
	var checksum_before_fail := _ped_checksum()
	var balance_before_fail := _balance()
	tool.set_kind("footpath")
	_world._pedestrian_pointer_down_cell(origin + Vector2i(0, 4))
	_world._pedestrian_pointer_move_cell(origin + Vector2i(4, 4))
	_world._unhandled_input(_key(KEY_ESCAPE))
	_check(not tool.has_run() and tool.undo_depth() == depth_before_fail, "cancel_run_no_push")
	# Duplicate path attempt is rejected with no push.
	_world._pedestrian_pointer_down_cell(start1)
	_world._pedestrian_pointer_move_cell(end1)
	_check(not bool(tool.state().get("valid", true)), "duplicate_preview_invalid")
	_world._pedestrian_pointer_up_cell(end1)
	_world._unhandled_input(_key(KEY_ESCAPE))
	_check(not tool.has_run(), "duplicate_run_cleared")
	_check(tool.undo_depth() == depth_before_fail and _path_count() == count_before_fail, "duplicate_no_push")
	# Zero-length no-op run.
	_world._pedestrian_pointer_down_cell(origin + Vector2i(0, 4))
	_world._pedestrian_pointer_up_cell(origin + Vector2i(0, 4))
	_world._unhandled_input(_key(KEY_ESCAPE))
	_check(tool.undo_depth() == depth_before_fail and _path_count() == count_before_fail, "zero_no_push")
	# Remove mode with no path under the cursor.
	_world._unhandled_input(_key(KEY_DELETE))
	_check(tool.remove_mode(), "remove_mode_empty")
	_set_target_cell(origin + Vector2i(2, 5))
	_check(not bool(tool.state().get("focus_valid", true)), "remove_empty_focus")
	_world._unhandled_input(_key(KEY_ENTER))
	_check(tool.undo_depth() == depth_before_fail, "remove_empty_no_push")
	_world._unhandled_input(_key(KEY_DELETE))
	_check(not tool.remove_mode(), "remove_mode_off_empty")
	_check(_ped_checksum() == checksum_before_fail and absf(_balance() - balance_before_fail) < 0.001,
		"failed_no_mutation")

	# --- remove path 1 via Delete + keyboard Enter ------------------------
	_world._unhandled_input(_key(KEY_DELETE))
	_check(tool.remove_mode(), "remove_mode")
	_set_target_cell(origin + Vector2i(3, 0))
	_check(bool(tool.state().get("focus_valid", false)), "remove_focus")
	_check(int(tool.state().get("focused_id", -1)) == path1_id, "remove_focus_id")
	var checksum_before_remove1 := _ped_checksum()
	var balance_before_remove1 := _balance()
	var refund1 := float(PATH_LENGTH) * 40.0 * 0.5
	_world._unhandled_input(_key(KEY_ENTER))
	var checksum_after_remove1 := _ped_checksum()
	_check(tool.undo_depth() == 4, "remove_push_depth")
	_check(_path_count() == 2, "remove_count")
	_check(_path_for_id(path1_id).is_empty(), "remove_gone")
	_check(not _path_for_id(path2_id).is_empty() and not _path_for_id(shortcut_id).is_empty(),
		"remove_others_stay")
	_check(absf((_balance() - balance_before_remove1) - refund1) < 0.001, "remove_refund")
	entries = tool.undo_entries()
	var e4: Dictionary = entries[3] if entries.size() > 3 else {}
	_check(str(e4.get("action", "")) == "remove" and int(e4.get("id", -1)) == path1_id, "entry4_action_id")
	_check(absf(float(e4.get("amount", 0.0)) - refund1) < 0.001, "entry4_amount")
	_check(str(e4.get("before_checksum", "")) == checksum_before_remove1, "entry4_before_checksum")
	_check(str(e4.get("after_checksum", "")) == checksum_after_remove1, "entry4_after_checksum")
	var e4_path: Dictionary = e4.get("path", {})
	var e4_start: PackedInt32Array = e4_path.get("start", PackedInt32Array())
	var e4_end: PackedInt32Array = e4_path.get("end", PackedInt32Array())
	_check(
		e4_start.size() == 2 and e4_end.size() == 2
			and e4_start[0] == start1.x and e4_start[1] == start1.y
			and e4_end[0] == end1.x and e4_end[1] == end1.y
			and str(e4_path.get("kind", "")) == "footpath",
		"entry4_path_data"
	)
	_world._unhandled_input(_key(KEY_DELETE))
	_check(not tool.remove_mode(), "remove_mode_exit")

	# --- coverage overlay counts mirror store before/after undo -----------
	_world._unhandled_input(_key(KEY_F, true))
	_check(_world.service_coverage_visible, "overlay_open")
	var overlay = _world.pedestrian_overlay
	_check(int(overlay.path_count()) == 2 and int(overlay.footpath_count()) == 1
		and int(overlay.shortcut_count()) == 1, "overlay_counts_before_undo")

	# --- LIFO undo 1: keyboard Ctrl+Z restores removed path/refund --------
	var balance_before_undo1 := _balance()
	_world._unhandled_input(_key(KEY_Z, false, true))
	_check(tool.undo_depth() == 3, "undo1_depth")
	_check(_path_count() == 3, "undo1_count")
	_check(_ped_checksum() == checksum_before_remove1, "undo1_checksum_exact")
	_check(absf((balance_before_undo1 - _balance()) - refund1) < 0.001, "undo1_debit")
	_check(tool.ribbon_count() == 3, "undo1_ribbons")
	_check(
		tool._foot_multimesh.visible_instance_count == 2
			and tool._short_multimesh.visible_instance_count == 1,
		"undo1_ribbon_kinds"
	)
	var restored1 := _path_for_id(path1_id)
	_check(
		int(restored1.get("id", -1)) == path1_id
			and str(restored1.get("kind", "")) == "footpath"
			and int(restored1.get("length_m", 0)) == PATH_LENGTH,
		"undo1_path_exact"
	)
	_check(int(overlay.path_count()) == 3 and int(overlay.footpath_count()) == 2
		and int(overlay.shortcut_count()) == 1, "undo1_overlay_counts")
	_check(str(tool.last_undo().get("undone", "")) == "remove", "undo1_result_kind")
	_check(
		str(_world.modal_label.text) == str(_world.i18n.t("base.ui.pedestrian.undo_removed", {
			"kind": str(_world.i18n.t("base.ui.pedestrian.kind.footpath")),
			"amount": _world.i18n.format_float(refund1, 0),
			"depth": _world.i18n.format_int(3),
		})),
		"undo1_modal"
	)

	# --- LIFO undo 2: Ctrl+Z removes the shortcut add ---------------------
	var balance_before_undo2 := _balance()
	_world._unhandled_input(_key(KEY_Z, false, true))
	_check(tool.undo_depth() == 2, "undo2_depth")
	_check(_path_count() == 2 and _path_for_id(shortcut_id).is_empty(), "undo2_shortcut_gone")
	_check(_ped_checksum() == checksum_after_add2, "undo2_checksum_exact")
	_check(absf((_balance() - balance_before_undo2) - cost3) < 0.001, "undo2_refund")
	_check(tool.ribbon_count() == 2, "undo2_ribbons")
	_check(tool._short_multimesh.visible_instance_count == 0
		and tool._foot_multimesh.visible_instance_count == 2, "undo2_ribbon_kinds")
	_check(int(overlay.path_count()) == 2 and int(overlay.footpath_count()) == 2
		and int(overlay.shortcut_count()) == 0, "undo2_overlay_counts")
	_check(str(tool.last_undo().get("undone", "")) == "add", "undo2_result_kind")

	# --- LIFO undo 3: pad helper path undoes add 2 ------------------------
	var balance_before_undo3 := _balance()
	_check(_world._undo_pedestrian(), "undo3_pad_call")
	_check(tool.undo_depth() == 1, "undo3_depth")
	_check(_path_count() == 1 and _path_for_id(path2_id).is_empty(), "undo3_path_gone")
	_check(_ped_checksum() == checksum_after_add1, "undo3_checksum_exact")
	_check(absf((_balance() - balance_before_undo3) - cost2) < 0.001, "undo3_refund")
	_check(tool.ribbon_count() == 1, "undo3_ribbons")
	_check(int(overlay.path_count()) == 1 and int(overlay.footpath_count()) == 1
		and int(overlay.shortcut_count()) == 0, "undo3_overlay_counts")

	# --- LIFO undo 4: Ctrl+Z restores closed neutral path store -----------
	var balance_before_undo4 := _balance()
	_world._unhandled_input(_key(KEY_Z, false, true))
	_check(tool.undo_depth() == 0, "undo4_depth")
	_check(_path_count() == 0 and not _ped_open(), "undo4_store_closed")
	_check(_ped_checksum() == baseline_checksum, "undo4_checksum_baseline")
	_check(absf((_balance() - balance_before_undo4) - cost1) < 0.001, "undo4_refund")
	_check(_economy_open() and absf(_balance() - STARTING_BALANCE) < 0.001, "undo4_balance_start")
	_check(tool.ribbon_count() == 0, "undo4_ribbons")
	_check(int(overlay.path_count()) == 0, "undo4_overlay_counts")
	_check(str(tool.last_undo().get("undone", "")) == "add", "undo4_result_kind")
	_check(
		str(_world.pedestrian_chip_label.text).contains(
			str(_world.i18n.t("base.ui.pedestrian.chip_undo_none"))),
		"undo4_chip_unavailable"
	)
	var state_before_empty_undo := _ped_checksum()
	var balance_before_empty_undo := _balance()
	_world._unhandled_input(_key(KEY_Z, false, true))
	_check(tool.undo_depth() == 0 and _ped_checksum() == state_before_empty_undo
		and absf(_balance() - balance_before_empty_undo) < 0.001, "undo_empty_noop")
	_check(
		str(_world.modal_label.text) == str(_world.i18n.t("base.ui.pedestrian.undo_empty")),
		"undo_empty_modal"
	)
	_world._unhandled_input(_key(KEY_F, true))
	_check(not _world.service_coverage_visible, "overlay_closed")

	# --- photo mode blocks undo, preserves history, pause allows edit -----
	_ensure_armed(origin)
	var p_a_cost := float(CAP_LENGTH) * 40.0
	_check(_add_path_click(origin + Vector2i(0, 2), origin + Vector2i(CAP_LENGTH, 2)), "photo_add")
	var checksum_photo := _ped_checksum()
	var balance_photo := _balance()
	_check(_world._toggle_photo_mode() and _world.photo_mode.is_active(), "photo_enter")
	_check(not _world.pedestrian_chip.visible, "photo_chip_hidden")
	var photo_direct: Dictionary = tool.undo()
	_check(not bool(photo_direct.get("ok", true))
		and str(photo_direct.get("error_code", "")) == "unavailable", "photo_direct_refused")
	_world._unhandled_input(_key(KEY_Z, false, true))
	_check(tool.undo_depth() == 1 and _ped_checksum() == checksum_photo
		and absf(_balance() - balance_photo) < 0.001, "photo_ctrl_z_noop")
	_check(_world._toggle_photo_mode() and not _world.photo_mode.is_active(), "photo_exit")
	_check(tool.undo_depth() == 1, "photo_preserves_stack")
	_world._unhandled_input(_key(KEY_Z, false, true))
	_check(tool.undo_depth() == 0 and _ped_checksum() == baseline_checksum
		and absf((_balance() - balance_photo) - p_a_cost) < 0.001, "photo_exit_undo")
	_ensure_armed(origin)
	_check(_add_path_click(origin + Vector2i(0, 4), origin + Vector2i(CAP_LENGTH, 4)), "pause_add")
	var checksum_pause := _ped_checksum()
	_world.time_paused = true
	_world._unhandled_input(_key(KEY_Z, false, true))
	_check(tool.undo_depth() == 0 and _ped_checksum() == baseline_checksum
		and _ped_checksum() != checksum_pause, "pause_allows_undo")
	_world.time_paused = false

	# --- save/load resets the stack; reload restores saved paths ----------
	_ensure_armed(origin)
	var path_r1_start := origin + Vector2i(0, 6)
	var path_r1_end := origin + Vector2i(CAP_LENGTH, 6)
	_check(_add_path_click(path_r1_start, path_r1_end), "reset_save_add")
	var saved_checksum := _ped_checksum()
	var saved_count := _path_count()
	_check(_world._save_world(false), "reset_save_ok")
	_check(_add_path_click(origin + Vector2i(0, 8), origin + Vector2i(CAP_LENGTH, 8)), "reset_post_save_add")
	_check(tool.undo_depth() == 2, "reset_pre_load_depth")
	_check(_world._load_world(), "reset_load_ok")
	_check(_path_count() == saved_count and _ped_checksum() == saved_checksum, "reset_load_store_exact")
	_check(tool.undo_depth() == 0 and not tool.has_undo(), "reset_load_stack_empty")
	var loaded_checksum := _ped_checksum()
	var loaded_count := _path_count()
	var loaded_empty: Dictionary = tool.undo()
	_check(not bool(loaded_empty.get("ok", true))
		and str(loaded_empty.get("error_code", "")) == "undo_empty", "reset_load_undo_empty")
	_world._unhandled_input(_key(KEY_Z, false, true))
	_check(_ped_checksum() == loaded_checksum and _path_count() == loaded_count, "reset_load_ctrl_z_noop")
	# Clear (the load/new-city reset primitive) drops history without touching paths.
	_ensure_armed(origin)
	_check(_add_path_click(origin + Vector2i(0, 8), origin + Vector2i(CAP_LENGTH, 8)), "reset_clear_add")
	_check(tool.undo_depth() == 1, "reset_clear_pre_depth")
	var clear_checksum := _ped_checksum()
	var clear_count := _path_count()
	tool.clear()
	_check(tool.undo_depth() == 0 and not tool.has_undo(), "reset_clear_stack_empty")
	_check(_ped_checksum() == clear_checksum and _path_count() == clear_count, "reset_clear_no_mutation")
	_check(str(tool.undo().get("error_code", "")) == "undo_empty", "reset_clear_undo_empty")

	# --- stale history refuses without corrupting state -------------------
	_reset_pedestrian(origin)
	var stale_start := origin + Vector2i(0, 2)
	var stale_end := origin + Vector2i(CAP_LENGTH, 2)
	_check(_add_path_click(stale_start, stale_end), "stale_add")
	var stale_path_id: int = tool.last_path_id()
	_check(tool.undo_depth() == 1, "stale_pre_depth")
	var external_remove: Dictionary = _world.core.pedestrian_remove_path(SEED, stale_path_id)
	_check(bool(external_remove.get("ok", false)), "stale_external_mutation")
	var stale_checksum := _ped_checksum()
	var stale_count := _path_count()
	var stale_balance := _balance()
	_world._unhandled_input(_key(KEY_Z, false, true))
	_check(tool.undo_depth() == 1, "stale_stack_kept")
	_check(_ped_checksum() == stale_checksum and _path_count() == stale_count
		and absf(_balance() - stale_balance) < 0.001, "stale_no_mutation")
	_check(str(tool.last_undo_error()) == "stale_undo", "stale_error_code")
	_check(
		str(_world.modal_label.text) == str(_world.i18n.t("base.ui.pedestrian.undo_stale")),
		"stale_modal"
	)
	tool.clear()
	_check(tool.undo_depth() == 0, "stale_clear_resets")

	# --- economy clear invalidates bridge undo provenance ----------------
	_reset_pedestrian(origin)
	var econ_start := origin + Vector2i(0, 3)
	var econ_end := origin + Vector2i(CAP_LENGTH, 3)
	_check(_add_path_click(econ_start, econ_end), "econ_clear_add")
	_check(tool.undo_depth() == 1, "econ_clear_pre_depth")
	var econ_checksum := _ped_checksum()
	var econ_count := _path_count()
	_world.core.economy_clear()
	_world.core.economy_borrow(SEED, 1.0)
	var econ_balance := _balance()
	_world._unhandled_input(_key(KEY_Z, false, true))
	_check(tool.undo_depth() == 1, "econ_clear_stack_kept")
	_check(_ped_checksum() == econ_checksum and _path_count() == econ_count
		and absf(_balance() - econ_balance) < 0.001, "econ_clear_no_refund")
	_check(str(tool.last_undo_error()) == "stale_undo", "econ_clear_stale_error")
	tool.clear()
	_check(tool.undo_depth() == 0, "econ_clear_stack_cleared")

	# --- cap: depth 8 evicts the oldest add safely ------------------------
	_reset_pedestrian(origin)
	var cap_checksums: Array = []
	var cap_ids: Array = []
	var cap_ok := true
	for index in 9:
		var start := origin + Vector2i(0, index)
		var end := origin + Vector2i(CAP_LENGTH, index)
		var before_count := _path_count()
		_world._pedestrian_pointer_down_cell(start)
		_world._pedestrian_pointer_move_cell(end)
		_world._pedestrian_pointer_up_cell(end)
		if _path_count() != before_count + 1:
			cap_ok = false
			break
		cap_checksums.append(_ped_checksum())
		cap_ids.append(int(tool.last_path_id()))
		_ensure_armed(origin)
	_check(cap_ok and _path_count() == 9, "cap_nine_paths")
	_check(tool.undo_depth() == 8 and tool.undo_limit() == 8, "cap_depth")
	entries = tool.undo_entries()
	_check(entries.size() == 8, "cap_entries_size")
	var cap_first_entry_id := int((entries[0] as Dictionary).get("id", -1)) if entries.size() > 0 else -1
	var cap_last_entry_id := int((entries[7] as Dictionary).get("id", -1)) if entries.size() > 7 else -1
	_check(
		cap_first_entry_id == int(cap_ids[1]) and cap_last_entry_id == int(cap_ids[8]),
		"cap_evicted_oldest",
		"%d/%d" % [cap_first_entry_id, cap_last_entry_id]
	)
	_world._refresh_pedestrian()
	_check(str(_world.pedestrian_chip_label.text).contains("Undo 8"), "cap_chip_depth")
	var cap_balance_before := _balance()
	var cap_refund_total := 0.0
	var undo_count := 0
	for index in 8:
		var before_bal := _balance()
		if _world._undo_pedestrian():
			undo_count += 1
		cap_refund_total += _balance() - before_bal
	_check(undo_count == 8 and tool.undo_depth() == 0, "cap_undo_eight")
	_check(absf(cap_refund_total - 8.0 * float(CAP_LENGTH) * 40.0) < 0.001, "cap_refund_total")
	_check(_path_count() == 1 and int(cap_ids[0]) == int(_path_for_id(int(cap_ids[0])).get("id", -1)),
		"cap_oldest_remains")
	_check(_ped_checksum() == str(cap_checksums[0]), "cap_checksum_after_evicted_remain")
	_check(absf(_balance() - (cap_balance_before + cap_refund_total)) < 0.001, "cap_balance_consistent")
	_world._unhandled_input(_key(KEY_Z, false, true))
	_check(tool.undo_depth() == 0 and _path_count() == 1
		and _ped_checksum() == str(cap_checksums[0]), "cap_ninth_undo_refused")

	# --- EN/DE copy, undo hints, and bounded a11y -------------------------
	tool.cancel()
	_world._refresh_pedestrian()
	var en_chip := str(_world.pedestrian_chip_label.text)
	_check(en_chip.contains("Walking paths") and en_chip.contains(
		str(_world.i18n.t("base.ui.pedestrian.chip_undo_none"))), "i18n_en_chip")
	_check(not en_chip.contains("!base.ui."), "i18n_en_no_raw")
	_check(str(_world.pedestrian_chip_label.accessibility_name).length() <= 200, "i18n_a11y_bound")
	_world.i18n.set_locale("de")
	_world._refresh_pedestrian()
	var de_chip := str(_world.pedestrian_chip_label.text)
	_check(de_chip != en_chip and de_chip.contains("Fußwege") and de_chip.contains("Kein Rückgängig"),
		"i18n_de_chip")
	_check(not de_chip.contains("!base.ui."), "i18n_de_no_raw")
	_world.i18n.set_locale("en")
	_world._refresh_pedestrian()
	_check(str(_world.pedestrian_chip_label.text) == en_chip, "i18n_en_restore")
	var i18n = _world.i18n
	var i18n_ok := true
	var undo_keys_ok := true
	for key in I18N_KEYS:
		i18n.set_locale("en")
		var en_text := str(i18n.t(key, {
			"kind": "Footpath", "hint": "hint", "paths": "2", "time": "10",
			"share": "25", "length": "12", "cost": "480", "reason": "water",
			"refund": "240", "id": "1", "amount": "240", "depth": "3",
		}))
		i18n.set_locale("de")
		var de_text := str(i18n.t(key, {
			"kind": "Fußweg", "hint": "Hinweis", "paths": "2", "time": "10",
			"share": "25", "length": "12", "cost": "480", "reason": "Wasser",
			"refund": "240", "id": "1", "amount": "240", "depth": "3",
		}))
		i18n.set_locale("en")
		i18n_ok = i18n_ok and en_text != "" and not en_text.begins_with("!")
		i18n_ok = i18n_ok and de_text != "" and not de_text.begins_with("!")
		i18n_ok = i18n_ok and en_text != de_text
		if str(key).contains("undo"):
			if str(key).contains("undo_added") or str(key).contains("undo_removed"):
				undo_keys_ok = undo_keys_ok and en_text.contains("240")
			undo_keys_ok = undo_keys_ok and de_text != en_text and not de_text.begins_with("!")
	_check(i18n_ok, "i18n_keys")
	_check(undo_keys_ok, "i18n_undo_keys")
	var chip_undo_en := str(i18n.t("base.ui.pedestrian.chip_undo", {"depth": "3"}))
	i18n.set_locale("de")
	var chip_undo_de := str(i18n.t("base.ui.pedestrian.chip_undo", {"depth": "3"}))
	i18n.set_locale("en")
	_check(chip_undo_en.contains("3") and chip_undo_de.contains("3") and chip_undo_en != chip_undo_de,
		"i18n_chip_undo_placeholder")

	_report()


func _report() -> void:
	if _failures.is_empty():
		print(
			"PEDESTRIAN_UNDO_STACK status=ok checks=%d stack=1 undo=1 refund=1 cap=1 reset=1 stale=1 pad=1 i18n=1"
			% _checks
		)
		print("PEDESTRIAN_UNDO_STACK_SMOKE status=ok")
		get_tree().quit(0)
		return
	print("PEDESTRIAN_UNDO_STACK status=failed checks=%d failed=%s" % [_checks, ",".join(_failures)])
	print("PEDESTRIAN_UNDO_STACK_SMOKE status=failed")
	get_tree().quit(1)
