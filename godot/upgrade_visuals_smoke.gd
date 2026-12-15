extends Node3D

## Headless contract for upgraded-building world visuals (docs/100 B-63, docs/17).
##
## Boots the real world scene, places and completes the acceptance house, and
## drives the real upgrade path through Shift+G -> detail card confirm -> world
## `_on_building_upgrade_requested` -> `core.upgrade_apply` ->
## `_refresh_placement_node`. Covered:
##   base   - tier 0 stays untouched: no extra children, scale 1, no tint,
##            no storey band or corner marker
##   tier1  - tier 1 rebuilds the node with a tinted material, a raised body
##            scale, an extra storey band, and a corner marker
##   height - the upgraded visual profile is taller than the tier-0 base
##   persist - the tier-1 visual survives save/load; bulldoze batch undo also
##            rebuilds the tier-1 visual; reloading the tier-0 save restores
##            the original tier-0 visual signature
##   pad    - pad `detail` opens the card on the Upgrade section, B closes it
##   i18n   - EN/DE tier labels come from existing keys; no visual-only keys
##
## Prints:
##   UPGRADE_VISUALS status=ok checks=<n> base=1 tier1=1 height=1 persist=1 pad=1 i18n=1
##   UPGRADE_VISUALS_SMOKE status=ok

const WorldScene = preload("res://world_placement.tscn")

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const BUILDING_NAME := "Acceptance House"
const SPOT_STEP := 8.0
const SPOT_RINGS := 16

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
	_world.set_process(false)
	_world.i18n.set_locale("en")
	_world.reset_notification_history()
	_blueprint_path = _ensure_blueprint()
	if _blueprint_path.is_empty():
		_report("blueprint")
		return
	var id := _place_and_complete(_find_spot(FIXTURE_X, FIXTURE_Z))
	if id < 0:
		_report("place")
		return
	# A road keeps the road store open so the bulldoze-batch undo path works.
	var road: Dictionary = _world._add_road(180, 125, 200, 125)
	_check(bool(road.get("ok", false)), "road_fixture")
	var panel = _world.building_detail
	if panel == null:
		_report("panel")
		return

	# --- base: tier 0 keeps the original geometry/material ----------------
	var base_sig: Dictionary = _world.placement_visual_signature(id)
	_check(bool(base_sig.get("present", false)), "base_present")
	_check(int(base_sig.get("tier", -1)) == 0, "base_tier")
	_check(not bool(base_sig.get("storeys", true)) and not bool(base_sig.get("marker", true)),
		"base_no_upgrade_nodes")
	_check(absf(float(base_sig.get("mesh_scale_y", 0.0)) - 1.0) < 0.0001, "base_scale_one")
	_check(str(base_sig.get("tint", "")) == "ffffff", "base_untinted")
	var base_signature := str(base_sig.get("signature", ""))
	_check(base_signature != "", "base_signature")
	var base_children := int(base_sig.get("children", 0))
	var base_top := float(base_sig.get("top", 0.0))
	var base_save := _smoke_dir().path_join("base_tier0.json")
	_check(_save_world_to(base_save), "base_save")
	# Render-only signature must not touch the authoritative checksum.
	var base_checksum := str(_world.core.world_placement_checksum())
	_check(not base_checksum.is_empty(), "base_checksum")

	# --- keyboard Shift+G opens the detail card on Upgrade ----------------
	_world.selected_id = id
	_world._close_building_detail()
	_world._unhandled_input(_key(KEY_G, true))
	_check(panel.is_open() and panel.upgrade_section_visible(), "keyboard_open_upgrade")
	_check(panel.upgrade_focus_inside(), "keyboard_upgrade_focus")
	var en_tier_label := str(_world._localized_tier_name("timber"))
	_check(en_tier_label == "timber", "i18n_en_tier")
	_check(panel.upgrade_row_value("tier") == "0 · tent/shed", "base_detail_tier_row")

	# --- apply tier 1 through the real world handler ----------------------
	_check(panel.press_upgrade() and panel.upgrade_confirm_open(), "confirm_open")
	_check(panel.confirm_upgrade(), "confirm_pressed")
	_check(not panel.upgrade_confirm_open(), "confirm_closed")
	var after := _placement_for(id)
	_check(int(after.get("upgrade_tier", -1)) == 1, "placement_tier1")
	_check(str(after.get("tier_name", "")) == "timber", "placement_tier_name")
	var tier1_sig: Dictionary = _world.placement_visual_signature(id)
	_check(bool(tier1_sig.get("present", false)), "tier1_present")
	_check(int(tier1_sig.get("tier", -1)) == 1, "tier1_meta")
	_check(int(tier1_sig.get("children", 0)) == base_children + 2, "tier1_extra_nodes")
	_check(bool(tier1_sig.get("storeys", false)), "tier1_storeys")
	_check(bool(tier1_sig.get("marker", false)), "tier1_marker")
	var tier1_tint := str(tier1_sig.get("tint", ""))
	_check(tier1_tint != "ffffff" and tier1_tint != str(base_sig.get("tint", "")),
		"tier1_palette_shift")
	var tier1_signature := str(tier1_sig.get("signature", ""))
	_check(tier1_signature != "" and tier1_signature != base_signature,
		"tier1_signature_changed")
	# Height: body scale rises by 12% for tier 1 and the storey band adds more.
	var tier1_scale := float(tier1_sig.get("mesh_scale_y", 0.0))
	_check(tier1_scale > 1.05, "tier1_body_raised")
	_check(float(tier1_sig.get("top", 0.0)) > base_top + 0.5, "tier1_taller_top")
	_check(str(_world.core.world_placement_checksum()) != base_checksum,
		"upgrade_changed_checksum")
	# Detail card already showed the tier badge before this change; no duplicate
	# visual label was added, and the existing row still refreshes.
	_check(panel.upgrade_row_value("tier") == "1 · timber", "detail_tier_refreshed")

	# --- persist: tier-1 visual survives save/load ------------------------
	var tier1_save := _smoke_dir().path_join("tier1.json")
	_check(_save_world_to(tier1_save), "tier1_save")
	_check(_load_world_from(tier1_save), "tier1_load")
	var loaded_sig: Dictionary = _world.placement_visual_signature(id)
	_check(bool(loaded_sig.get("present", false)), "persist_node_present")
	_check(str(loaded_sig.get("signature", "")) == tier1_signature, "persist_visual_same")
	_check(int(loaded_sig.get("tier", -1)) == 1, "persist_visual_tier")
	_check(bool(loaded_sig.get("storeys", false)) and bool(loaded_sig.get("marker", false)),
		"persist_upgrade_nodes")

	# --- undo: bulldoze drag batch undo rebuilds the tier-1 visual --------
	var removed: Dictionary = _world.core.world_bulldoze_batch(
		SEED, PackedInt64Array([id]), PackedInt64Array()
	)
	_check(bool(removed.get("ok", false)) and int(removed.get("removed", 0)) == 1,
		"undo_bulldoze_removed")
	_check(_world._undo_bulldoze_drag(), "undo_bulldoze_drag")
	var undone_sig: Dictionary = _world.placement_visual_signature(id)
	_check(str(undone_sig.get("signature", "")) == tier1_signature, "undo_visual_restored")
	_check(int(undone_sig.get("tier", -1)) == 1, "undo_tier_preserved")

	# --- reload: the saved tier-0 world restores the base visual ----------
	_check(_load_world_from(base_save), "base_reload")
	var restored := _placement_for(id)
	_check(int(restored.get("upgrade_tier", -1)) == 0, "reload_tier0_data")
	var restored_sig: Dictionary = _world.placement_visual_signature(id)
	_check(str(restored_sig.get("signature", "")) == base_signature, "reload_base_visual")
	_check(int(restored_sig.get("children", 0)) == base_children, "reload_base_children")

	# --- pad: detail focuses the open card on Upgrade; B closes it ---------
	_world.selected_id = id
	_check(_world._select_placement(id), "pad_select")
	_check(panel.is_open() and panel.upgrade_section_visible(), "pad_detail_open")
	_check(_world._dispatch_gamepad("detail"), "pad_detail_dispatch")
	_check(panel.focus_inside(), "pad_detail_focus")
	_check(_world._trigger_selected_upgrade() and panel.upgrade_focus_inside(),
		"pad_upgrade_focus")
	_check(_world._dispatch_gamepad("ui_cancel"), "pad_cancel_dispatch")
	_check(not panel.is_open(), "pad_card_closed")

	# --- i18n: existing EN/DE tier labels only -----------------------------
	_world.i18n.set_locale("de")
	panel.configure(_world.i18n)
	var de_tier_label := str(_world._localized_tier_name("timber"))
	_check(de_tier_label == "Holz", "i18n_de_tier")
	_check(_world._localized_tier_name("stone") == "Stein", "i18n_de_stone")
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	_check(str(_world._localized_tier_name("timber")) == en_tier_label, "i18n_en_restored")

	_report("", tier1_signature, base_signature)


func _report(reason: String, tier1_sig := "", base_sig := "") -> void:
	if reason == "" and _failures.is_empty():
		print(
			"UPGRADE_VISUALS status=ok checks=%d base=1 tier1=1 height=1 persist=1 pad=1 i18n=1"
			% _checks
		)
		print("UPGRADE_VISUALS_SIG base=%s tier1=%s" % [base_sig, tier1_sig])
		print("UPGRADE_VISUALS_SMOKE status=ok")
		get_tree().quit(0)
		return
	var detail := reason if reason != "" else ",".join(_failures)
	print("UPGRADE_VISUALS status=failed checks=%d reason=%s" % [_checks, detail])
	print("UPGRADE_VISUALS_SMOKE status=failed")
	get_tree().quit(1)


func _check(ok: bool, label: String) -> bool:
	_checks += 1
	if not ok:
		_failures.append(label)
	return ok


func _key(code: Key, shift: bool) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.shift_pressed = shift
	return event


func _smoke_dir() -> String:
	var root := OS.get_user_data_dir().path_join("upgrade_visuals_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	return root


func _ensure_blueprint() -> String:
	var path := _smoke_dir().path_join("acceptance_house.tsbp")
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
	_world._add_placement_visual(placement)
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


func _save_world_to(path: String) -> bool:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	var saved: Dictionary = _world.core.world_save(path)
	return bool(saved.get("ok", false))


func _load_world_from(path: String) -> bool:
	_world.save_path = path
	_world.explicit_save = true
	_world.selected_id = -1
	return _world._load_world()
