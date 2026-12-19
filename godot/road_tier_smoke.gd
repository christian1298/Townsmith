extends Node

## Headless contract for road surface tiers (docs/100 B-58, docs/101).
##
## Boots the real world scene and drives the road tool + bridge:
##   cycle  - Alt+R and pad `library` cycle pending dirt -> paved -> avenue
##   charge - each committed tier persists on the payload and charges x1/x2/x4
##   upgrade - aiming a committed road and pressing Alt+R charges the delta
##   refund  - cycling avenue -> dirt refunds half the difference
##   funds   - unknown id and an unaffordable upgrade refuse with a toast and
##             leave the segment, checksum, and treasury unchanged
##   pad     - pad `library` cycles the pending tier without opening the picker
##   i18n    - EN/DE strings differ and stay within the pseudo-locale bound
##
## Prints one stable marker:
##   ROAD_TIER status=ok checks=<n> cycle=1 charge=1 upgrade=1 refund=1 funds=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")

const SEED := 2026
const BASE_LENGTH_M := 20
const BASE_COST := 5000.0
const ROAD_TIER_KEYS := [
	"base.ui.modal.road_tier_hint",
	"base.ui.modal.road_tier_edit_upgrade",
	"base.ui.modal.road_tier_edit_downgrade",
	"base.ui.modal.road_tier_rejected",
	"base.ui.road.tier.dirt",
	"base.ui.road.tier.paved",
	"base.ui.road.tier.avenue",
	"base.ui.road.tier_a11y",
	"base.ui.road.tier_failed",
	"base.ui.road.tier_upgraded",
	"base.ui.road.tier_downgraded",
	"base.ui.road.tier_unchanged",
]
const I18N_PARAMS := {
	"tier": "Paved",
	"multiplier": "2",
	"id": "1",
	"from": "Dirt",
	"to": "Paved",
	"cost": "5,000",
	"refund": "7,500",
	"code": "unaffordable",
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
	# Keep the material tier-color assertion deterministic even when the initial
	# simulated weather is wet: restore the dry wet-surface baseline and stop
	# further presentation updates.
	_world._reset_wet_surface()
	_world.i18n.set_locale("en")
	_world.reset_notification_history()
	_world.core.road_clear()
	_world.core.economy_clear()
	_world.road_mode = false
	_world._toggle_road_mode()
	_check(_world.road_mode, "road_mode")
	_check(_world.road_tier == "dirt", "initial_tier")
	# Aim at empty ground so the key cycles the pending tier rather than a road.
	_world.target_x = 20.0
	_world.target_z = 20.0

	# --- cycle: Alt+R cycles pending dirt -> paved -> avenue -> dirt --------
	var rotation_before: int = _world.rotation_deg
	_world._smoke_press_key(KEY_R, false, true)
	_check(true, "key_call")
	_check(_world.road_tier == "paved", "cycle_paved")
	_check(_world.rotation_deg == rotation_before, "cycle_not_rotate")
	var paved_hint: String = str(_world._road_tool_hint())
	_check(paved_hint.contains("Paved") and paved_hint.contains("×2"), "cycle_hint_paved")
	_world._smoke_press_key(KEY_R, false, true)
	_check(_world.road_tier == "avenue", "cycle_avenue")
	var avenue_hint: String = str(_world._road_tool_hint())
	_check(avenue_hint.contains("Avenue") and avenue_hint.contains("×4"), "cycle_hint_avenue")
	_world._smoke_press_key(KEY_R, false, true)
	_check(_world.road_tier == "dirt", "cycle_wrap_dirt")

	# --- pad library cycles pending tier and never opens the library --------
	var pad_ok: bool = _world._dispatch_gamepad("library")
	_check(pad_ok and _world.road_tier == "paved", "pad_cycle_paved")
	_check(not _world._library_picker_open, "pad_no_picker")
	_world._dispatch_gamepad("library")
	_check(_world.road_tier == "avenue", "pad_cycle_avenue")
	_world._smoke_press_key(KEY_R, false, true)
	_check(_world.road_tier == "dirt", "cycle_reset_dirt")

	# --- preview: cost scales x1/x2/x4 live while dragging ------------------
	_world._road_pointer_down_cell(Vector2i(180, 125))
	_world._road_pointer_move_cell(Vector2i(200, 125))
	_check(_world.road_drag_active and _world.road_preview_length == BASE_LENGTH_M, "preview_len")
	_check(absf(float(_world.road_preview_cost) - BASE_COST) < 0.01, "preview_cost_dirt")
	var preview_dirt_modal: String = str(_world.modal_label.text)
	_check(preview_dirt_modal.contains("Dirt") and preview_dirt_modal.contains("×1"), "preview_hint_dirt")
	var preview_a11y: String = str(_world.modal_label.accessibility_name)
	var preview_desc: String = str(_world.modal_label.accessibility_description)
	_check(not preview_a11y.is_empty() and preview_a11y.length() <= 160 \
		and not preview_desc.is_empty() and preview_desc.length() <= 160, "preview_a11y")
	_world._smoke_press_key(KEY_R, false, true)
	_check(_world.road_tier == "paved" and absf(float(_world.road_preview_cost) - BASE_COST * 2.0) < 0.01, "preview_cost_paved")
	_check(str(_world.modal_label.text).contains("Paved") and str(_world.modal_label.text).contains("×2"), "preview_hint_paved")
	_world._smoke_press_key(KEY_R, false, true)
	_check(_world.road_tier == "avenue" and absf(float(_world.road_preview_cost) - BASE_COST * 4.0) < 0.01, "preview_cost_avenue")
	_check(str(_world.modal_label.text).contains("Avenue") and str(_world.modal_label.text).contains("×4"), "preview_hint_avenue")
	_world._cancel_road_run()
	_check(not _world.road_drag_active, "preview_cancel")

	# --- commit each tier: payload tier matches and charge is x1/x2/x4 ------
	var tier_specs := [
		["dirt", Vector2i(150, 150), Vector2i(170, 150), 1.0, "dirt"],
		["paved", Vector2i(150, 160), Vector2i(170, 160), 2.0, "paved"],
		["avenue", Vector2i(150, 170), Vector2i(170, 170), 4.0, "avenue"],
	]
	var committed_ids: Array[int] = []
	for spec in tier_specs:
		var tier_name := str(spec[0])
		_world.road_tier = tier_name
		var before := _balance()
		var start_cell: Vector2i = spec[1]
		var end_cell: Vector2i = spec[2]
		_world._road_pointer_down_cell(start_cell)
		_world._road_pointer_move_cell(end_cell)
		var committed: bool = _world._road_pointer_up_cell(end_cell)
		var after := _balance()
		var roads: Array = _world.core.roads().get("roads", [])
		var road: Dictionary = roads[-1] if roads.size() > 0 else {}
		var id := int(road.get("id", -1))
		committed_ids.append(id)
		_check(committed and id >= 0, "commit_%s" % tier_name)
		_check(str(road.get("tier", "dirt")) == tier_name, "payload_tier_%s" % tier_name)
		if tier_name != "dirt":
			_check(str(road.get("tier_name", "")) == tier_name.capitalize(), "payload_tier_name_%s" % tier_name)
		var expected_charge := BASE_COST * float(spec[3])
		_check(absf(before - after - expected_charge) < 0.01, "charge_%s" % tier_name)
		# Visual tier: node carries the matching material and avenue has a centre line.
		var node: MeshInstance3D = _world.road_nodes.get(id)
		_check(node != null and is_instance_valid(node), "node_%s" % tier_name)
		if node != null and is_instance_valid(node):
			var material := node.material_override as StandardMaterial3D
			var expected_color: Color = _world.ROAD_TIER_COLORS[tier_name]
			_check(material != null and material.albedo_color.is_equal_approx(expected_color), "material_%s" % tier_name)
			var has_line := node.get_node_or_null("CentreLine") != null
			_check(has_line == (tier_name == "avenue"), "centre_line_%s" % tier_name)
	_check(committed_ids.size() == 3 and committed_ids[0] >= 0 \
		and committed_ids[1] != committed_ids[0] and committed_ids[2] != committed_ids[1], "commit_ids")

	# --- upgrade/refund: aim the dirt road and cycle through tiers ----------
	var dirt_id: int = committed_ids[0]
	var paved_id: int = committed_ids[1]
	_world.target_x = 160.0
	_world.target_z = 150.0
	_check(_world._aimed_road_id() == dirt_id, "aim_dirt_road")
	var edit_hint: String = str(_world._road_tool_hint())
	_check(edit_hint.contains("Dirt") and edit_hint.contains("Paved") \
		and edit_hint.contains("5,000") and edit_hint.contains("charge"), "edit_hint_delta")
	# Right-click selection also targets a road for Alt+R.
	_check(_world._select_road(paved_id), "select_road")
	_check(int(_world.road_selected_id) == paved_id and _world.selection_box.visible, "select_state")
	_world._clear_selection()
	_check(int(_world.road_selected_id) == -1, "select_clear")

	var before_upgrade := _balance()
	_world._smoke_press_key(KEY_R, false, true)
	var after_upgrade := _balance()
	var upgraded: Dictionary = _world._road_segment_by_id(dirt_id)
	var upgrade_result: Dictionary = _world.road_tier_last_result
	_check(str(upgraded.get("tier", "dirt")) == "paved", "upgrade_payload")
	_check(absf(before_upgrade - after_upgrade - BASE_COST) < 0.01, "upgrade_delta_charge")
	_check(bool(upgrade_result.get("ok", false)) \
		and absf(float(upgrade_result.get("charge", 0.0)) - BASE_COST) < 0.01 \
		and absf(float(upgrade_result.get("refund", 0.0))) < 0.01, "upgrade_result")
	var upgraded_node: MeshInstance3D = _world.road_nodes.get(dirt_id)
	_check(upgraded_node != null and str(upgraded_node.get_meta("tier", "")) == "paved", "upgrade_node")
	var toast_ok: bool = _world.campaign_toast != null and _world.campaign_toast.visible \
		and str(_world.campaign_toast.text).contains("Paved") \
		and str(_world.campaign_toast.text).contains("5,000")
	_check(toast_ok, "upgrade_toast")

	var before_avenue := _balance()
	_world._smoke_press_key(KEY_R, false, true)
	var after_avenue := _balance()
	var avenue_road: Dictionary = _world._road_segment_by_id(dirt_id)
	_check(str(avenue_road.get("tier", "dirt")) == "avenue", "upgrade_avenue_payload")
	_check(absf(before_avenue - after_avenue - BASE_COST * 2.0) < 0.01, "upgrade_avenue_delta")
	var avenue_node: MeshInstance3D = _world.road_nodes.get(dirt_id)
	_check(avenue_node != null and avenue_node.get_node_or_null("CentreLine") != null, "upgrade_avenue_line")

	var before_refund := _balance()
	_world._smoke_press_key(KEY_R, false, true)
	var after_refund := _balance()
	var refunded_road: Dictionary = _world._road_segment_by_id(dirt_id)
	var refund_result: Dictionary = _world.road_tier_last_result
	var expected_refund := (BASE_COST * 4.0 - BASE_COST) * 0.5
	_check(str(refunded_road.get("tier", "dirt")) == "dirt", "refund_payload_dirt")
	_check(absf(after_refund - before_refund - expected_refund) < 0.01, "refund_balance")
	_check(bool(refund_result.get("ok", false)) \
		and absf(float(refund_result.get("charge", 0.0))) < 0.01 \
		and absf(float(refund_result.get("refund", 0.0)) - expected_refund) < 0.01 \
		and absf(float(refund_result.get("benefit", 0.0)) + expected_refund) < 0.01, "refund_result")
	var dirt_node: MeshInstance3D = _world.road_nodes.get(dirt_id)
	_check(dirt_node != null and dirt_node.get_node_or_null("CentreLine") == null, "refund_removes_line")

	# --- funds: unknown id and unaffordable upgrade refuse unchanged --------
	var checksum_before := str(_world.core.road_checksum())
	var balance_before := _balance()
	var unknown: Dictionary = _world._change_road_tier(999999, "paved")
	var checksum_after_unknown := str(_world.core.road_checksum())
	var balance_after_unknown := _balance()
	_check(not bool(unknown.get("ok", true)) and str(unknown.get("error_code", "")) == "unknown_id", "unknown_refused")
	_check(checksum_after_unknown == checksum_before and absf(balance_after_unknown - balance_before) < 0.001, "unknown_unchanged")
	_check(_world.campaign_toast != null and _world.campaign_toast.visible \
		and str(_world.campaign_toast.text).contains("unknown_id"), "unknown_toast")
	_check(str(_world.modal_label.text).contains("unknown_id"), "unknown_modal")

	# Rewrite the saved treasury to 100 so the next upgrade cannot be paid.
	_check(_load_with_balance(100.0), "funds_load")
	var low_road: Dictionary = _world._road_segment_by_id(dirt_id)
	if low_road.is_empty():
		# The save preserves ids; fall back to the first road if the fixture moved.
		var roads_after_load: Array = _world.core.roads().get("roads", [])
		if roads_after_load.size() > 0:
			dirt_id = int(roads_after_load[0].get("id", -1))
			low_road = roads_after_load[0]
	var low_tier_before := str(low_road.get("tier", "dirt"))
	var low_checksum := str(_world.core.road_checksum())
	var low_balance := _balance()
	var unaffordable: Dictionary = _world._change_road_tier(dirt_id, "paved")
	var low_after: Dictionary = _world._road_segment_by_id(dirt_id)
	var code := str(unaffordable.get("error_code", ""))
	_check(not bool(unaffordable.get("ok", true)) and code in ["unaffordable", "insufficient_funds"], "funds_refused")
	_check(str(low_after.get("tier", "dirt")) == low_tier_before, "funds_tier_kept")
	_check(str(_world.core.road_checksum()) == low_checksum, "funds_checksum_kept")
	_check(absf(_balance() - low_balance) < 0.001, "funds_balance_kept")
	_check(_world.campaign_toast != null and _world.campaign_toast.visible \
		and str(_world.campaign_toast.text).contains(code), "funds_toast")

	# --- pad: road-mode `library` cycles the pending tier --------------------
	_world.road_mode = false
	_world._toggle_road_mode()
	_check(_world.road_mode, "pad_road_mode")
	_world.target_x = 20.0
	_world.target_z = 20.0
	_world.road_selected_id = -1
	_world.road_tier = "dirt"
	var pad_cycle: bool = _world._dispatch_gamepad("library")
	_check(pad_cycle and _world.road_tier == "paved", "pad_cycle_again")
	_check(not _world._library_picker_open, "pad_picker_closed")

	# --- i18n: EN/DE keys differ and satisfy the pseudo bound ----------------
	var i18n_ok := true
	var en := WorldI18n.new("en")
	var de := WorldI18n.new("de")
	for key in ROAD_TIER_KEYS:
		var en_text := str(en.t(key, I18N_PARAMS))
		var de_text := str(de.t(key, I18N_PARAMS))
		if en_text.is_empty() or de_text.is_empty():
			i18n_ok = false
		if en_text.begins_with("!") or de_text.begins_with("!"):
			i18n_ok = false
		if en_text == de_text:
			i18n_ok = false
		var template_en := str(en.raw(key, "en"))
		var pseudo_len := maxi(template_en.length() + 2, ceili(float(template_en.length()) * 1.3))
		if pseudo_len > 120:
			i18n_ok = false
	_check(i18n_ok, "i18n_keys")
	_world.i18n.set_locale("de")
	_world.road_tier = "paved"
	var de_hint: String = str(_world._road_tool_hint())
	_check(de_hint.contains("Pflaster") and de_hint.contains("×2"), "i18n_de_hint")
	_world.i18n.set_locale("en")
	_check(str(_world._road_tool_hint()).contains("Paved"), "i18n_en_restored")

	_report()


func _report() -> void:
	if _failures.is_empty():
		print(
			"ROAD_TIER status=ok checks=%d cycle=1 charge=1 upgrade=1 refund=1 funds=1 pad=1 i18n=1"
			% _checks
		)
		print("ROAD_TIER_SMOKE status=ok")
		get_tree().quit(0)
		return
	print("ROAD_TIER status=failed checks=%d reason=%s" % [_checks, ",".join(_failures)])
	print("ROAD_TIER_SMOKE status=failed")
	get_tree().quit(1)


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok


func _balance() -> float:
	var state: Dictionary = _world.core.economy_state()
	if not bool(state.get("open", false)):
		return float(_world.STARTING_TREASURY)
	return float(state.get("balance", 0.0))


func _smoke_dir() -> String:
	var root := OS.get_user_data_dir().path_join("road_tier_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	return root


## Save the current world, optionally rewrite the economy balance, and load it
## back. Matches upgrade_smoke so the funds refusal is deterministic.
func _load_with_balance(balance: float) -> bool:
	var save := _smoke_dir().path_join("world.json")
	if FileAccess.file_exists(save):
		DirAccess.remove_absolute(save)
	var saved: Dictionary = _world.core.world_save(save)
	if not bool(saved.get("ok", false)):
		return false
	if balance >= 0.0:
		var raw := FileAccess.get_file_as_string(save)
		var economy_at := raw.find('"economy"')
		var balance_at := raw.find('"balance"', economy_at)
		if economy_at < 0 or balance_at < 0:
			return false
		var colon := raw.find(':', balance_at)
		var comma := raw.find(',', colon)
		if colon < 0 or comma < 0:
			return false
		raw = raw.substr(0, colon + 1) + ' %.1f' % balance + raw.substr(comma)
		var file := FileAccess.open(save, FileAccess.WRITE)
		if file == null:
			return false
		file.store_string(raw)
		file.close()
	var loaded: Dictionary = _world.core.world_load(save, SEED)
	return bool(loaded.get("ok", false))
