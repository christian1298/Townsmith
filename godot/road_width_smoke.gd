extends Node

## Headless contract for the selectable road draw width (docs/46, docs/57).
##
## Boots the real world scene and drives the road tool + bridge:
##   default - 8 m default, row/status/a11y labels, focusable +/- controls
##   adjust  - keyboard `-`/`=` steps all integer widths 2..=24 and clamps
##   preview - live preview width/cost/geometry and width-sensitive cells rebuild
##   commit  - committed segment persists width, tier, direction, charge, undo refund
##   refuse  - out-of-range UI/bridge widths refuse without mutation
##   reset   - load/reload/New City reset tool width to 8 m; save bytes unchanged
##   pad     - pad RB/R3, focused buttons, focus restore, photo/pause refusal
##   i18n    - EN/DE keys differ, satisfy parity/bounds, and drive the HUD copy
##
## Prints one stable marker:
##   ROAD_WIDTH status=ok checks=<n> default=8 min=2 max=24 adjust=1 preview=1 commit=1 refuse=1 reset=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")

const SEED := 2026
const BASE_COST := 5000.0
const ROAD_DIRECTION_TWO_WAY := 0
const ROAD_DIRECTION_FORWARD := 1
const ROAD_WIDTH_KEYS := [
	"base.ui.modal.road_width_hint",
	"base.ui.modal.road_width_changed",
	"base.ui.modal.road_width_min",
	"base.ui.modal.road_width_max",
	"base.ui.modal.road_width_invalid",
	"base.ui.road.width_label",
	"base.ui.road.width_a11y",
	"base.ui.road.width_dec_a11y",
	"base.ui.road.width_inc_a11y",
	"base.ui.road.width_dec_desc",
	"base.ui.road.width_inc_desc",
]
const MODIFIED_ROAD_KEYS := [
	"base.ui.modal.road_mode_help",
	"base.ui.modal.road_run_preview",
	"base.ui.modal.road_run_added",
]
const I18N_PARAMS := {
	"width": "17",
	"min": "2",
	"max": "24",
	"length": "20",
	"cost": "5,000",
	"state": "valid",
	"tier": "Dirt",
	"multiplier": "1",
}

var _world
var _checks := 0
var _failures: PackedStringArray = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	# No process ticks run between assertions; the bridge is driven explicitly.
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.reset_notification_history()
	_world.core.road_clear()
	_world.core.economy_clear()
	_world.road_mode = false
	_world._toggle_road_mode()
	_check(_world.road_mode, "road_mode")

	# --- default: 8 m, visible/focusable controls, status + a11y ------------
	var initial: Dictionary = _world.road_width_state()
	_check(int(initial.get("width_m", -1)) == 8, "default_width")
	_check(int(initial.get("default_m", -1)) == 8, "default_constant")
	_check(int(initial.get("min_m", -1)) == 2 and int(initial.get("max_m", -1)) == 24, "bounds")
	_check(int(initial.get("step_m", -1)) == 1, "step_one")
	_check(bool(initial.get("row_visible", false)), "row_visible")
	_check(_world.road_width_dec_button.focus_mode == Control.FOCUS_ALL \
		and _world.road_width_inc_button.focus_mode == Control.FOCUS_ALL, "controls_focusable")
	_check(_world.road_width_dec_button.text == "-" and _world.road_width_inc_button.text == "+", "control_text")
	var default_label: String = str(_world.road_width_label.text)
	var default_hint: String = str(_world._road_tool_hint())
	var default_a11y: String = str(_world.modal_label.accessibility_name)
	_check(default_label.contains("8 m"), "label_default")
	_check(default_hint.contains("Width: 8 m") and default_hint.contains("- / ="), "hint_default")
	_check(default_a11y.contains("Road width: 8 m") and default_a11y.contains("2 to 24 m"), "a11y_default")
	var dec_a11y: String = str(_world.road_width_dec_button.accessibility_name)
	var inc_a11y: String = str(_world.road_width_inc_button.accessibility_name)
	_check(not dec_a11y.is_empty() and not inc_a11y.is_empty() and dec_a11y != inc_a11y, "button_a11y")
	_check(not str(_world.road_width_dec_button.accessibility_description).is_empty() \
		and not str(_world.road_width_inc_button.accessibility_description).is_empty(), "button_desc")

	# --- adjust: keyboard steps all integer widths and clamps at 2/24 --------
	var path := OS.get_user_data_dir().path_join("road_width_tool_state.json")
	_world.core.world_save(path)
	var bytes_default := FileAccess.get_file_as_string(path)
	var checksum_before_adjust: String = str(_world.core.road_checksum())
	_world._smoke_press_key(KEY_EQUAL)
	_check(_world.road_width_m == 9, "keyboard_inc")
	_check(str(_world.modal_label.text).contains("Road width 9 m") \
		and str(_world.modal_label.text).contains("2-24 m"), "changed_status")
	_world._smoke_press_key(KEY_MINUS)
	_check(_world.road_width_m == 8, "keyboard_dec")
	_world._smoke_press_key(KEY_KP_ADD)
	_check(_world.road_width_m == 9, "keypad_inc")
	_world._smoke_press_key(KEY_KP_SUBTRACT)
	_check(_world.road_width_m == 8, "keypad_dec")
	for _i in 16:
		_world._smoke_press_key(KEY_EQUAL)
	_check(_world.road_width_m == 24, "adjust_max")
	_world._smoke_press_key(KEY_EQUAL)
	var max_state: Dictionary = _world.road_width_state()
	_check(_world.road_width_m == 24 and str(max_state.get("refusal", "")) == "max", "clamp_max")
	_check(str(_world.modal_label.text).contains("maximum 24 m"), "max_refusal_text")
	for _i in 22:
		_world._smoke_press_key(KEY_MINUS)
	_check(_world.road_width_m == 2, "adjust_min")
	_world._smoke_press_key(KEY_MINUS)
	var min_state: Dictionary = _world.road_width_state()
	_check(_world.road_width_m == 2 and str(min_state.get("refusal", "")) == "min", "clamp_min")
	_check(str(_world.modal_label.text).contains("minimum 2 m"), "min_refusal_text")
	_check(_world._set_road_width(17), "set_valid")
	_world.core.world_save(path)
	var bytes_changed := FileAccess.get_file_as_string(path)
	_check(bytes_default == bytes_changed, "tool_width_not_saved")
	_check(str(_world.core.road_checksum()) == checksum_before_adjust, "tool_width_not_checksum")

	# --- preview: geometry/material/cost/width rebuild on cursor and width ---
	_world._set_road_width(8)
	_world.road_tier = "dirt"
	_world.road_direction = ROAD_DIRECTION_TWO_WAY
	_world._road_pointer_down_cell(Vector2i(180, 125))
	_world._road_pointer_move_cell(Vector2i(200, 125))
	var mesh_before: Mesh = _world.road_preview_multimesh.mesh
	_check(_world.road_drag_active and _world.road_preview_length == 20, "preview_length")
	_check(_world.road_preview_width_m == 8 and int(_world.road_width_state().get("preview_width_m", 0)) == 8,
		"preview_width_default")
	_check(absf(float(_world.road_preview_cost) - BASE_COST) < 0.01, "preview_cost")
	_check(_world.road_preview_valid and _world.road_preview_multimesh.visible_instance_count == 20, "preview_cells")
	_check(absf(_world.road_preview_mesh.size.x - 0.92) < 0.001 \
		and absf(_world.road_preview_mesh.size.z - 8.0) < 0.001, "preview_geometry_default")
	_check(str(_world.modal_label.text).contains("8 m wide") \
		and str(_world.modal_label.text).contains("cost 5,000") \
		and str(_world.modal_label.text).contains("valid"), "preview_status")
	_world._smoke_press_key(KEY_EQUAL)
	_check(_world.road_width_m == 9 and _world.road_preview_width_m == 9, "preview_width_adjust")
	_check(_world.road_preview_cost == BASE_COST and _world.road_preview_multimesh.mesh == mesh_before, "preview_fixed_pool")
	_check(absf(_world.road_preview_mesh.size.z - 9.0) < 0.001, "preview_geometry_adjust")
	_check(str(_world.modal_label.text).contains("9 m wide") \
		and str(_world.modal_label.text).contains("cost 5,000"), "preview_status_adjust")
	var balance_before_cancel := _balance()
	_world._cancel_road_run()
	_check(not _world.road_drag_active and _world.core.road_count() == 0, "cancel_no_road")
	_check(absf(_balance() - balance_before_cancel) < 0.001 and _world.road_width_m == 9, "cancel_keeps_tool_width")

	# Width-sensitive terrain: the same snapped run is valid at 2 m and blocked
	# at 24 m, and switching back reproduces the original per-cell flags.
	_world._set_road_width(2)
	var sensitive := _find_width_sensitive_run()
	if _check(not sensitive.is_empty(), "sensitive_run_found"):
		var sens_start: Vector2i = sensitive[0]
		var sens_end: Vector2i = sensitive[1]
		_world._road_pointer_down_cell(sens_start)
		_world._road_pointer_move_cell(sens_end)
		var flags_narrow: PackedByteArray = _world.road_preview_cells_valid.duplicate()
		_check(_world.road_preview_valid and _world.road_preview_width_m == 2, "preview_narrow_valid")
		_check(absf(_world.road_preview_mesh.size.z - 2.0) < 0.001, "preview_geometry_narrow")
		_check(_world._set_road_width(24), "preview_set_wide")
		_check(not _world.road_preview_valid and _world.road_preview_width_m == 24, "preview_wide_blocked")
		_check(absf(_world.road_preview_mesh.size.z - 24.0) < 0.001, "preview_geometry_wide")
		_check(_world.road_preview_multimesh.visible_instance_count \
			+ _world.road_preview_bad_multimesh.visible_instance_count == 16 \
			and _world.road_preview_bad_multimesh.visible_instance_count > 0, "preview_blocked_pool")
		_check(_world.road_preview_material.albedo_color.is_equal_approx(_world.ROAD_PREVIEW_GREY),
			"preview_material_invalid")
		_check(str(_world.modal_label.text).contains("24 m wide") \
			and str(_world.modal_label.text).contains("invalid"), "preview_wide_status")
		_world._set_road_width(2)
		_check(_world.road_preview_valid and _world.road_preview_width_m == 2, "preview_narrow_again")
		_check(_world.road_preview_cells_valid == flags_narrow, "preview_flags_deterministic")
		_check(_world.road_preview_material.albedo_color.is_equal_approx(_world.ROAD_PREVIEW_VALID),
			"preview_material_valid")
		_world._cancel_road_run()

	# --- commit: width persists on the segment; undo refunds exactly --------
	_world._set_road_width(17)
	_world.road_tier = "dirt"
	_world.road_direction = ROAD_DIRECTION_TWO_WAY
	var balance_before_commit := _balance()
	_world._road_pointer_down_cell(Vector2i(180, 125))
	_world._road_pointer_move_cell(Vector2i(200, 125))
	_check(_world._road_pointer_up_cell(Vector2i(200, 125)), "commit_ok")
	var roads_after: Array = _world.core.roads().get("roads", [])
	var committed_road: Dictionary = roads_after[-1] if roads_after.size() > 0 else {}
	_check(_world.core.road_count() == 1 and _world.road_last_run_ids.size() == 1, "commit_count")
	_check(int(committed_road.get("width_m", -1)) == 17, "commit_width")
	_check(_world._road_node_matches(committed_road), "commit_node_geometry")
	var node: MeshInstance3D = _world.road_nodes.get(int(committed_road.get("id", -1)))
	_check(node != null and node.mesh is BoxMesh \
		and absf((node.mesh as BoxMesh).size.x - 20.2) < 0.001 \
		and absf((node.mesh as BoxMesh).size.z - 17.0) < 0.001, "commit_box_width")
	_check(absf(balance_before_commit - _balance() - BASE_COST) < 0.01, "commit_charge")
	_check(absf(float(_world.road_last_run_cost) - BASE_COST) < 0.01, "commit_reported_cost")
	_check(str(_world.modal_label.text).contains("17 m wide") \
		and str(_world.modal_label.text).contains("5,000"), "commit_status")
	var balance_after_charge := _balance()
	_check(_world._undo_road_run(), "undo_ok")
	_check(_world.core.road_count() == 0 and _world.road_last_run_ids.is_empty(), "undo_count")
	_check(absf(_balance() - (balance_after_charge + BASE_COST)) < 0.01, "undo_refund")
	_check(_world.road_width_m == 17, "undo_keeps_tool_width")

	# One-way + paved path passes the selected width through both bridge adds.
	_world._set_road_width(5)
	_world.road_direction = ROAD_DIRECTION_FORWARD
	_world.road_tier = "paved"
	var balance_before_directed := _balance()
	_world._road_pointer_down_cell(Vector2i(150, 150))
	_world._road_pointer_move_cell(Vector2i(170, 150))
	_check(_world._road_pointer_up_cell(Vector2i(170, 150)), "commit_directed_ok")
	var directed_roads: Array = _world.core.roads().get("roads", [])
	var directed_road: Dictionary = directed_roads[-1] if directed_roads.size() > 0 else {}
	_check(int(directed_road.get("width_m", -1)) == 5 \
		and bool(directed_road.get("one_way", false)) \
		and str(directed_road.get("tier", "")) == "paved", "commit_directed_fields")
	_check(absf(balance_before_directed - _balance() - BASE_COST * 2.0) < 0.01, "commit_directed_charge")
	_check(_world._undo_road_run(), "commit_directed_undo")
	_check(absf(_balance() - balance_before_directed) < 0.01, "commit_directed_refund")
	_world.road_direction = ROAD_DIRECTION_TWO_WAY
	_world.road_tier = "dirt"

	# --- refuse: UI refusal and bridge invalid_width leave state untouched ---
	_world._set_road_width(17)
	var checksum_before_refuse: String = str(_world.core.road_checksum())
	var balance_before_refuse := _balance()
	var preview_low: Dictionary = _world.core.road_run_preview(SEED, 180, 125, 200, 125, 1)
	var preview_high: Dictionary = _world.core.road_run_preview(SEED, 180, 125, 200, 125, 25)
	_check(not bool(preview_low.get("ok", true)) \
		and str(preview_low.get("error_code", "")) == "invalid_width", "preview_refuse_low")
	_check(not bool(preview_high.get("ok", true)) \
		and str(preview_high.get("error_code", "")) == "invalid_width", "preview_refuse_high")
	var validate_low: Dictionary = _world.core.road_validate(SEED, 180, 125, 200, 125, 1)
	_check(not bool(validate_low.get("ok", true)) \
		and str(validate_low.get("error_code", "")) == "invalid_width", "validate_refuse")
	var add_low: Dictionary = _world._add_road(180, 125, 200, 125, false, "", 1)
	_check(not bool(add_low.get("ok", true)) \
		and str(add_low.get("error_code", "")) == "invalid_width", "add_refuse")
	_check(_world.core.road_count() == 0 \
		and str(_world.core.road_checksum()) == checksum_before_refuse \
		and absf(_balance() - balance_before_refuse) < 0.001, "bridge_refuse_unchanged")
	_check(not _world._set_road_width(1), "ui_refuse_low")
	_check(_world.road_width_m == 17 and _world.road_width_last_refusal == "invalid", "ui_refuse_state")
	_check(str(_world.modal_label.text).contains("outside 2-24 m") \
		and str(_world.modal_label.text).contains("1 m"), "ui_refuse_text")
	_check(str(_world.modal_label.accessibility_description).contains("outside 2-24 m"), "ui_refuse_a11y")
	_check(not _world._set_road_width(25), "ui_refuse_high")
	_check(_world.road_width_m == 17 and _world.road_width_last_refusal == "invalid", "ui_refuse_high_state")
	_check(_world._set_road_width(17) and _world.road_width_last_refusal == "", "ui_refuse_cleared")

	# --- pad/buttons/focus + photo and pause refusal -------------------------
	_world._set_road_width(10)
	_check(_world._dispatch_gamepad("detail") and _world.road_width_m == 11, "pad_inc")
	_check(_world._dispatch_gamepad("guide") and _world.road_width_m == 10, "pad_dec")
	_check(_world._focus_owner_ok(), "pad_focus_owner")
	_world.road_width_inc_button.grab_focus()
	_check(_world.road_width_inc_button.has_focus(), "button_focus")
	_world.road_width_inc_button.pressed.emit()
	_check(_world.road_width_m == 11, "button_inc")
	_world.road_width_dec_button.grab_focus()
	_world.road_width_dec_button.pressed.emit()
	_check(_world.road_width_m == 10, "button_dec")
	_check(_world._toggle_photo_mode(), "photo_enter")
	_world._smoke_press_key(KEY_EQUAL)
	_check(_world.road_width_m == 10 and not _world._set_road_width(12), "photo_refuse")
	_check(_world._toggle_photo_mode(), "photo_exit")
	_check(_world._open_pause_menu(), "pause_open")
	_world._smoke_press_key(KEY_EQUAL)
	_check(_world.road_width_m == 10 and not _world._set_road_width(12), "pause_refuse")
	_world.pause_menu.handle_key(KEY_ESCAPE)
	_check(not _world.pause_menu.is_open() and not get_tree().paused, "pause_closed")
	_world.road_width_inc_button.grab_focus()
	_world._smoke_press_key(KEY_ESCAPE)
	_check(not _world.road_mode and not _world.road_width_row.visible, "focus_exit_road_mode")
	_check(_world.get_viewport().gui_get_focus_owner() == _world._build_pad, "focus_restored")
	_world._toggle_road_mode()
	_check(_world.road_mode and _world.road_width_m == 10, "reenter_keeps_session_width")

	# --- reset: load/reload returns tool width to 8; road width persists -----
	_world._set_road_width(19)
	_world._road_pointer_down_cell(Vector2i(150, 150))
	_world._road_pointer_move_cell(Vector2i(170, 150))
	_check(_world._road_pointer_up_cell(Vector2i(170, 150)), "reset_save_commit")
	var saved_roads: Array = _world.core.roads().get("roads", [])
	var saved_road: Dictionary = saved_roads[-1] if saved_roads.size() > 0 else {}
	_check(int(saved_road.get("width_m", -1)) == 19, "reset_saved_road_width")
	var saved_id := int(saved_road.get("id", -1))
	_check(_world._save_world(false), "reset_save")
	_check(_world._set_road_width(11) and _world.road_width_m == 11, "reset_preload_width")
	_check(_world._load_world(), "reset_load")
	_check(_world.road_width_m == 8, "reset_load_default")
	_check(str(_world.road_width_state().get("refusal", "")) == "", "reset_refusal_clear")
	_check(str(_world.road_width_label.text).contains("8 m"), "reset_label")
	_check(not _world.road_drag_active, "reset_drag_clear")
	var loaded_road: Dictionary = _world._road_segment_by_id(saved_id)
	_check(int(loaded_road.get("width_m", -1)) == 19, "reset_road_data_kept")
	var second = WorldScene.instantiate()
	add_child(second)
	await get_tree().process_frame
	second.set_process(false)
	second.i18n.set_locale("en")
	_check(second.road_width_m == 8 and not second.road_mode, "new_city_default")
	_check(second.road_width_row != null and not second.road_width_row.visible, "new_city_row_hidden")
	second.queue_free()
	await get_tree().process_frame

	# --- i18n: EN/DE keys differ, satisfy parity/bounds; HUD copy switches ---
	var i18n_ok := true
	var en := WorldI18n.new("en")
	var de := WorldI18n.new("de")
	for key in ROAD_WIDTH_KEYS + MODIFIED_ROAD_KEYS:
		var en_text := str(en.t(key, I18N_PARAMS))
		var de_text := str(de.t(key, I18N_PARAMS))
		if en_text.is_empty() or de_text.is_empty():
			i18n_ok = false
		if en_text.begins_with("!") or de_text.begins_with("!"):
			i18n_ok = false
		if en_text == de_text:
			i18n_ok = false
		if en_text.contains("{") or de_text.contains("{"):
			i18n_ok = false
		var template_en := str(en.raw(key, "en"))
		var pseudo_len := maxi(template_en.length() + 2, ceili(float(template_en.length()) * 1.3))
		if pseudo_len > 120:
			i18n_ok = false
	_check(i18n_ok, "i18n_keys")
	_world._set_road_width(13)
	_world.i18n.set_locale("de")
	_world._update_hud()
	var de_label: String = str(_world.i18n.t("base.ui.road.width_label", {"width": "13"}))
	_check(str(_world.road_width_label.text) == de_label and de_label.contains("Straßenbreite"), "i18n_de_label")
	_check(str(_world.road_width_label.accessibility_name).contains("Straßenbreite"), "i18n_de_a11y")
	_world.i18n.set_locale("en")
	_world._update_hud()
	_check(str(_world.road_width_label.text) == "Road width: 13 m", "i18n_en_restored")

	_report()


func _find_width_sensitive_run() -> Array:
	# Prefer a horizontal run near the known seed-2026 water body, then scan a
	# small deterministic strip. The wide preview must mark a blocked cell that
	# the fixed 16-cell UI pool actually draws (indices 0..15).
	for z in range(100, 150):
		for x in [110, 120, 130]:
			var narrow: Dictionary = _world.core.road_run_preview(SEED, x, z, x + 16, z, 2)
			if not bool(narrow.get("ok", false)) or not bool(narrow.get("valid", false)):
				continue
			var wide: Dictionary = _world.core.road_run_preview(SEED, x, z, x + 16, z, 24)
			if bool(wide.get("ok", false)) and not bool(wide.get("valid", false)) \
					and _has_blocked_drawn_cell(wide, 16):
				return [Vector2i(x, z), Vector2i(x + 16, z)]
	for x in range(100, 150):
		for z in [110, 120, 130]:
			var narrow_v: Dictionary = _world.core.road_run_preview(SEED, x, z, x, z + 16, 2)
			if not bool(narrow_v.get("ok", false)) or not bool(narrow_v.get("valid", false)):
				continue
			var wide_v: Dictionary = _world.core.road_run_preview(SEED, x, z, x, z + 16, 24)
			if bool(wide_v.get("ok", false)) and not bool(wide_v.get("valid", false)) \
					and _has_blocked_drawn_cell(wide_v, 16):
				return [Vector2i(x, z), Vector2i(x, z + 16)]
	return []


func _has_blocked_drawn_cell(preview: Dictionary, limit: int) -> bool:
	for index in preview.get("blocked", PackedInt32Array()):
		if int(index) < limit:
			return true
	return false


func _balance() -> float:
	var state: Dictionary = _world.core.economy_state()
	if not bool(state.get("open", false)):
		return float(_world.STARTING_TREASURY)
	return float(state.get("balance", 0.0))


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok


func _report() -> void:
	if _failures.is_empty():
		print(
			"ROAD_WIDTH status=ok checks=%d default=8 min=2 max=24 adjust=1 preview=1 commit=1 refuse=1 reset=1 pad=1 i18n=1"
			% _checks
		)
		print("ROAD_WIDTH_SMOKE status=ok")
		get_tree().quit(0)
		return
	print("ROAD_WIDTH status=failed checks=%d reason=%s" % [_checks, ",".join(_failures)])
	print("ROAD_WIDTH_SMOKE status=failed")
	get_tree().quit(1)
