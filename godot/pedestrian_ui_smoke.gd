extends Node3D

## Headless contract for the in-world footpath/shortcut tool (docs/100, docs/101).
##
## Boots the real world scene and drives the real `PedestrianTool`, `Shift+P`
## chord, HUD chip, pad dispatcher, and authoritative bridge:
##   arm     - Shift+P arms in Mayor, chip shows EN/DE copy and bounded a11y
##   preview - click-drag start -> end previews length/cost with a translucent line
##   commit  - confirm adds the path, charges exactly the quoted cost, draws ribbon
##   shortcut- X and pad Y toggle kind; shortcut path is stored and drawn amber
##   remove  - Delete toggles remove mode; confirming refunds the 50% share
##   persist - save/load round-trips the path store, kinds, and ribbons
##   pad     - A starts/commits a run and B cancels the armed tool
##   i18n    - EN/DE chip copy and bounded a11y labels
##
## Prints one stable line:
##   PEDESTRIAN_UI status=ok checks=<n> arm=1 preview=1 commit=1 shortcut=1 charge=1 remove=1 persist=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")

const SEED := 2026
const FIXTURE_X := 169
const FIXTURE_Z := 125
const STARTING_BALANCE := 100000.0
const PATH_LENGTH := 12
const SHORTCUT_LENGTH := 10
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
	var economy: Dictionary = _world.core.economy_state()
	return float(economy.get("balance", 0.0))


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

	# --- neutral world: no store, no ribbons, no chip --------------------
	var neutral: Dictionary = _world.core.pedestrian_state()
	_check(not bool(neutral.get("open", true)), "neutral_closed")
	_check(int(neutral.get("count", -1)) == 0, "neutral_count")
	_check(tool.paths_count() == 0 and tool.ribbon_count() == 0, "neutral_ribbons")
	_check(not tool.is_armed() and not _world.pedestrian_chip.visible, "neutral_hud")
	_check(tool.has_ribbon_node(), "ribbon_nodes")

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

	# --- arm with Shift+P, chip, a11y ------------------------------------
	_set_target_cell(start1)
	_world._unhandled_input(_key(KEY_P, true))
	_check(tool.is_armed(), "arm")
	_check(_world.pedestrian_chip.visible, "chip_visible")
	var en_armed_chip := str(_world.pedestrian_chip_label.text)
	_check(en_armed_chip.contains("Footpath"), "chip_armed_en")
	_check(not en_armed_chip.contains("blocked"), "chip_armed_clean")
	_check(str(_world.pedestrian_chip_label.accessibility_name) != "", "a11y_name")
	_check(str(_world.pedestrian_chip_label.accessibility_name).length() <= 200, "a11y_bound")
	_check(
		_world.pedestrian_chip_label.accessibility_name
			== _world.pedestrian_chip_label.accessibility_description,
		"a11y_mirror"
	)

	# --- preview: click-drag start -> end --------------------------------
	_world._pedestrian_pointer_down_cell(start1)
	_check(tool.has_run(), "run_started")
	_world._pedestrian_pointer_move_cell(end1)
	var preview_state: Dictionary = tool.state()
	_check(tool.preview_visible(), "preview_visible")
	_check(bool(preview_state.get("valid", false)), "preview_valid")
	_check(str(preview_state.get("reason", "x")) == "", "preview_reason")
	_check(int(preview_state.get("length_m", 0)) == PATH_LENGTH, "preview_length")
	var preview_cost := float(preview_state.get("cost", 0.0))
	_check(absf(preview_cost - float(PATH_LENGTH) * 40.0) < 0.001, "preview_cost")
	var preview_color: Color = tool.preview_color()
	_check(preview_color.a > 0.0 and preview_color.a < 1.0, "preview_translucent")
	_check(preview_color.g > preview_color.r, "preview_green")
	_world._refresh_pedestrian()
	var en_chip := str(_world.pedestrian_chip_label.text)
	_check(en_chip.contains("Footpath") and en_chip.contains("12"), "chip_ready_en")
	# EN/DE chip copy while the same preview is live.
	_world.i18n.set_locale("de")
	_world._refresh_pedestrian()
	var de_chip := str(_world.pedestrian_chip_label.text)
	_check(de_chip != en_chip and de_chip.contains("Fußweg"), "chip_de")
	_world.i18n.set_locale("en")
	_world._refresh_pedestrian()
	_check(str(_world.pedestrian_chip_label.text) == en_chip, "chip_en_restore")

	# --- commit: exact charge, kind stored, ribbon drawn -----------------
	var charged: bool = _world._pedestrian_pointer_up_cell(end1)
	_check(charged, "commit_call")
	var after_first: Dictionary = _world.core.pedestrian_state()
	_check(bool(after_first.get("open", false)), "store_open")
	_check(int(after_first.get("count", -1)) == 1, "commit_count")
	var first_path: Dictionary = _path_for_id(tool.last_path_id())
	_check(not first_path.is_empty(), "commit_path")
	_check(str(first_path.get("kind", "")) == "footpath", "commit_kind")
	_check(int(first_path.get("length_m", 0)) == PATH_LENGTH, "commit_length")
	_check(int(first_path.get("width_m", 0)) == 2, "commit_width")
	_check(int(tool.state().get("committed", 0)) == 1, "commit_counter")
	_check(not tool.has_run(), "commit_run_cleared")
	_check(tool.ribbon_count() == 1, "commit_ribbon")
	_check(
		_world.pedestrian_tool._foot_multimesh.visible_instance_count == 1
			and _world.pedestrian_tool._short_multimesh.visible_instance_count == 0,
		"footpath_ribbon_kind"
	)
	var balance_after_first := _balance()
	_check(
		absf(balance_after_first - (STARTING_BALANCE - preview_cost)) < 0.001,
		"charge_balance",
		"%.2f/%.2f" % [balance_after_first, STARTING_BALANCE - preview_cost]
	)
	_check(
		absf(float(first_path.get("length_m", 0)) * 40.0 - preview_cost) < 0.001,
		"charge_exact_cost"
	)

	# --- pad path: A twice, then X/pad Y kind toggle ---------------------
	_set_target_cell(start2)
	_world.gamepad_action("ui_accept")
	_check(tool.has_run(), "pad_start")
	_set_target_cell(end2)
	_check(tool.preview_valid(), "pad_preview_valid")
	var pad_balance_before := _balance()
	var pad_cost := float(tool.state().get("cost", 0.0))
	_world.gamepad_action("ui_accept")
	var after_second: Dictionary = _world.core.pedestrian_state()
	_check(int(after_second.get("count", -1)) == 2, "pad_commit_count")
	_check(not tool.has_run(), "pad_run_cleared")
	_check(
		absf((_balance()) - (pad_balance_before - pad_cost)) < 0.001,
		"pad_charge"
	)
	# Keyboard X toggles kind; pad Y toggles back and forth.
	_world._unhandled_input(_key(KEY_X))
	_check(tool.kind() == "shortcut", "x_kind_shortcut")
	_world.gamepad_action("library")
	_check(tool.kind() == "footpath", "pad_y_kind_footpath")
	_world.gamepad_action("library")
	_check(tool.kind() == "shortcut", "pad_y_kind_shortcut")

	# --- shortcut stored and drawn amber ---------------------------------
	_set_target_cell(start3)
	_world.gamepad_action("ui_accept")
	_check(tool.has_run(), "shortcut_start")
	_set_target_cell(end3)
	var shortcut_preview: Dictionary = tool.state()
	_check(bool(shortcut_preview.get("valid", false)), "shortcut_preview_valid")
	_check(str(shortcut_preview.get("kind", "")) == "shortcut", "shortcut_kind_state")
	_check(
		int(shortcut_preview.get("length_m", 0)) == SHORTCUT_LENGTH,
		"shortcut_length"
	)
	var shortcut_cost := float(shortcut_preview.get("cost", 0.0))
	_check(absf(shortcut_cost - float(SHORTCUT_LENGTH) * 40.0) < 0.001, "shortcut_cost")
	var shortcut_balance_before := _balance()
	_world.gamepad_action("ui_accept")
	var after_shortcut: Dictionary = _world.core.pedestrian_state()
	_check(int(after_shortcut.get("count", -1)) == 3, "shortcut_commit_count")
	var shortcut_path: Dictionary = _path_for_id(tool.last_path_id())
	_check(not shortcut_path.is_empty(), "shortcut_path")
	_check(str(shortcut_path.get("kind", "")) == "shortcut", "shortcut_kind_stored")
	_check(bool(shortcut_path.get("is_shortcut", false)), "shortcut_flag")
	_check(int(tool.state().get("committed", 0)) == 3, "shortcut_counter")
	_check(tool.ribbon_count() == 3, "shortcut_ribbon_total")
	_check(
		_world.pedestrian_tool._foot_multimesh.visible_instance_count == 2
			and _world.pedestrian_tool._short_multimesh.visible_instance_count == 1,
		"shortcut_ribbon_kind"
	)
	_check(
		absf((_balance()) - (shortcut_balance_before - shortcut_cost)) < 0.001,
		"shortcut_charge"
	)

	# --- remove mode: focus an existing path, refund the 50% share -------
	var first_id := int(first_path.get("id", -1))
	var refund_expected := float(PATH_LENGTH) * 40.0 * 0.5
	_world._unhandled_input(_key(KEY_DELETE))
	_check(tool.remove_mode(), "remove_mode_armed")
	_set_target_cell(origin + Vector2i(3, 0))
	var remove_state: Dictionary = tool.state()
	_check(bool(remove_state.get("focus_valid", false)), "remove_focus_valid")
	_check(int(remove_state.get("focused_id", -1)) == first_id, "remove_focus_id")
	_check(
		absf(float(remove_state.get("focused_refund", 0.0)) - refund_expected) < 0.001,
		"remove_refund_preview"
	)
	var remove_chip := str(_world.pedestrian_chip_label.text)
	_check(remove_chip.contains("Remove") and remove_chip.contains("Footpath"), "remove_chip")
	var balance_before_remove := _balance()
	_world._unhandled_input(_key(KEY_ENTER))
	var after_remove: Dictionary = _world.core.pedestrian_state()
	_check(int(after_remove.get("count", -1)) == 2, "remove_count")
	_check(not _path_for_id(first_id).has("id"), "remove_path_gone")
	_check(int(tool.state().get("removed", 0)) == 1, "remove_counter")
	_check(
		absf((_balance()) - (balance_before_remove + refund_expected)) < 0.001,
		"remove_refund_balance"
	)
	_check(tool.ribbon_count() == 2, "remove_ribbon_count")
	_check(_path_for_id(int(shortcut_path.get("id", -1))).get("kind", "") == "shortcut",
		"shortcut_survives_remove")
	_world._unhandled_input(_key(KEY_DELETE))
	_check(not tool.remove_mode(), "remove_mode_off")

	# --- pad cancel disarms ----------------------------------------------
	_world.gamepad_action("ui_cancel")
	_check(not tool.is_armed(), "pad_cancel")
	_check(_world.pedestrian_chip.visible, "idle_chip_visible")
	_world.i18n.set_locale("de")
	_world._refresh_pedestrian()
	var idle_de := str(_world.pedestrian_chip_label.text)
	_world.i18n.set_locale("en")
	_world._refresh_pedestrian()
	var idle_en := str(_world.pedestrian_chip_label.text)
	_check(idle_de != idle_en and idle_en.contains("Walking paths"), "idle_chip_i18n")

	# --- save/load persists the store and kinds --------------------------
	var saved_checksum := str(after_remove.get("checksum", ""))
	var saved_ids: Array = []
	for path in after_remove.get("paths", []):
		if path is Dictionary:
			saved_ids.append(int((path as Dictionary).get("id", -1)))
	saved_ids.sort()
	_check(_world._save_world(false), "save_ok")
	_world.core.pedestrian_clear()
	tool.refresh_network()
	_world._refresh_pedestrian()
	var cleared: Dictionary = _world.core.pedestrian_state()
	_check(not bool(cleared.get("open", true)) and int(cleared.get("count", -1)) == 0,
		"cleared_before_load")
	_check(_world._load_world(), "load_ok")
	var loaded: Dictionary = _world.core.pedestrian_state()
	_check(int(loaded.get("count", -1)) == 2, "persist_count")
	_check(str(loaded.get("checksum", "")) == saved_checksum, "persist_checksum")
	var loaded_ids: Array = []
	var has_shortcut := false
	for path in loaded.get("paths", []):
		if path is Dictionary:
			loaded_ids.append(int((path as Dictionary).get("id", -1)))
			if str((path as Dictionary).get("kind", "")) == "shortcut":
				has_shortcut = true
	loaded_ids.sort()
	_check(loaded_ids == saved_ids, "persist_ids")
	_check(has_shortcut, "persist_shortcut")
	_check(tool.paths_count() == 2, "persist_tool_state")
	_check(tool.ribbon_count() == 2, "persist_ribbons")
	_check(not tool.is_armed(), "load_disarms")

	# --- EN/DE keys and pseudo bound -------------------------------------
	var i18n = _world.i18n
	var i18n_ok := true
	i18n.set_locale("en")
	for key in I18N_KEYS:
		var en_text := str(i18n.t(key, {
			"kind": "Footpath", "hint": "hint", "paths": "2", "time": "10",
			"share": "25", "length": "12", "cost": "480", "reason": "water",
			"refund": "240", "id": "1",
		}))
		i18n.set_locale("de")
		var de_text := str(i18n.t(key, {
			"kind": "Fußweg", "hint": "Hinweis", "paths": "2", "time": "10",
			"share": "25", "length": "12", "cost": "480", "reason": "Wasser",
			"refund": "240", "id": "1",
		}))
		i18n.set_locale("en")
		i18n_ok = i18n_ok and en_text != "" and not en_text.begins_with("!")
		i18n_ok = i18n_ok and de_text != "" and not de_text.begins_with("!")
		i18n_ok = i18n_ok and en_text != de_text
	_check(i18n_ok, "i18n_keys")

	_report()


func _report() -> void:
	if _failures.is_empty():
		print(
			"PEDESTRIAN_UI status=ok checks=%d arm=1 preview=1 commit=1 shortcut=1 charge=1 remove=1 persist=1 pad=1 i18n=1"
			% _checks
		)
		print("PEDESTRIAN_UI_SMOKE status=ok")
		get_tree().quit(0)
		return
	print("PEDESTRIAN_UI status=failed checks=%d failed=%s" % [_checks, ",".join(_failures)])
	print("PEDESTRIAN_UI_SMOKE status=failed")
	get_tree().quit(1)
