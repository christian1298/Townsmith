extends Node3D

## Headless contract for the material upgrade tool (docs/100 B-54, docs/101).
##
## Boots the real world scene and drives Shift+G -> detail card Upgrade section
## -> inline confirm -> authoritative bridge `upgrade_apply`. Covered:
##   preview - Shift+G opens the card on the Upgrade section; rows show the
##             current tier, next tier, previewed cost, and predicted
##             max-story/height change; opening the card is read-only
##   apply   - confirm charges the previewed cost and raises the tier; id,
##             condition, condition stamp, and capacity are preserved
##   cost    - `charged` equals the previewed cost; only the treasury moves
##   funds   - an unaffordable upgrade is refused and the tier stays put
##   detail  - panel rows, bounded a11y snapshot, confirm copy names the cost
##             and "cannot be undone", focus defaults to Cancel and returns
##   pad     - card focus, pad B cancels the confirm (not the card), Esc/B
##             closes the card afterwards
##   persist - the tier survives save/load with the other fields intact
##   i18n    - EN/DE section, rows, tier labels, and button copy
##
## Prints one stable line:
##   UPGRADE status=ok checks=<n> preview=1 apply=1 cost=1 funds=1 detail=1 pad=1 persist=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")

const SEED := 2026
const FIXTURE_X := 169.0
const FIXTURE_Z := 125.0
const BUILDING_NAME := "Acceptance House"
const SPOT_STEP := 8.0
const SPOT_RINGS := 16
const A11Y_LIMIT := 200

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
	# Every tick is driven below, so no construction or economy progress can
	# land between an assertion and its observation.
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
	var panel = _world.building_detail
	if panel == null:
		_report("panel")
		return

	# --- pre-upgrade baseline and bridge preview --------------------------
	var before := _placement_for(id)
	var before_condition := float(before.get("condition", -1.0))
	var before_stamp: Variant = before.get("condition_at_s", null)
	var before_capacity := int(before.get("resident_capacity", -1))
	var before_checksum := str(_world.core.world_placement_checksum())
	var before_balance := float(_world.core.economy_state().get("balance", 0.0))
	var preview: Dictionary = _world.core.upgrade_preview(SEED, id, 1)
	_check(bool(preview.get("ok", false)), "bridge_preview")
	var expected_cost := float(preview.get("cost", 0.0))
	_check(expected_cost > 0.0, "preview_cost_positive")
	_check(str(preview.get("from_tier_name", "")) == "tent/shed", "preview_from_name")
	_check(str(preview.get("to_tier_name", "")) == "timber", "preview_to_name")
	_check(int(preview.get("from_max_stories", 0)) == 1 \
		and int(preview.get("to_max_stories", 0)) == 3, "preview_story_gain")
	_check(absf(float(preview.get("from_max_height_m", 0.0)) - 3.0) < 0.001 \
		and absf(float(preview.get("to_max_height_m", 0.0)) - 11.0) < 0.001,
		"preview_height_gain")

	# --- preview: Shift+G opens the card on the Upgrade section -----------
	_world.selected_id = id
	_world._close_building_detail()
	_check(not panel.is_open(), "detail_starts_closed")
	_world._unhandled_input(_key(KEY_G, true))
	_check(panel.is_open(), "shift_g_open")
	_check(panel.upgrade_section_visible(), "upgrade_section_visible")
	_check(panel.upgrade_focus_inside(), "shift_g_focus")
	_check(str(panel.focus_owner_path()) == str(panel._upgrade_button.get_path()),
		"shift_g_focus_button")
	# Opening the card only reads the preview: no checksum or treasury move.
	_check(str(_world.core.world_placement_checksum()) == before_checksum, "preview_readonly_world")
	_check(absf(float(_world.core.economy_state().get("balance", 0.0)) - before_balance) < 0.001,
		"preview_readonly_balance")
	# Plain G still toggles the road tool (Shift+G did not steal it).
	_world._unhandled_input(_key(KEY_G, false))
	_check(_world.road_mode, "plain_g_road_mode")
	_world._unhandled_input(_key(KEY_G, false))
	_check(not _world.road_mode, "plain_g_road_mode_off")

	# --- preview rows ------------------------------------------------------
	var cost_text: String = str(_world.i18n.format_float(expected_cost, 2))
	_check(panel.upgrade_row_value("tier") == "0 · tent/shed", "row_tier")
	_check(panel.upgrade_row_value("next") == "1 · timber", "row_next")
	_check(panel.upgrade_row_value("cost") == cost_text, "row_cost")
	var limits: String = str(panel.upgrade_row_value("limits"))
	_check(limits == "1 → 3 stories · 3.0 → 11.0 m", "row_limits")
	_check(panel.upgrade_button_visible(), "button_visible")
	_check(panel.upgrade_button_enabled(), "button_enabled")
	_check(panel.upgrade_button_text() == "Upgrade to timber · %s" % cost_text, "button_text")
	_check(not panel.upgrade_row_missing("tier") and not panel.upgrade_row_missing("limits"),
		"rows_present")

	# --- detail/a11y snapshot and confirm defaults -------------------------
	var snapshot: Dictionary = panel.accessibility_snapshot()
	var upgrade_a11y: Dictionary = snapshot.get("upgrade", {})
	_check(bool(upgrade_a11y.get("visible", false)), "a11y_visible")
	var upgrade_rows: Array = upgrade_a11y.get("rows", [])
	_check(upgrade_rows.size() == 4, "a11y_row_count")
	var a11y_ok := true
	for entry in upgrade_rows:
		var row_entry: Dictionary = entry
		if str(row_entry.get("name", "")).is_empty():
			a11y_ok = false
		if str(row_entry.get("description", "")).length() > A11Y_LIMIT:
			a11y_ok = false
		if str(row_entry.get("value", "")) == "—" or str(row_entry.get("value", "")).is_empty():
			a11y_ok = false
	if not a11y_ok:
		_check(false, "a11y_rows")
	_check(str((upgrade_a11y.get("title", {}) as Dictionary).get("name", "")) != "", "a11y_title")
	var button_a11y: Dictionary = upgrade_a11y.get("button", {})
	_check(not str(button_a11y.get("name", "")).is_empty(), "a11y_button_name")
	_check(str(button_a11y.get("description", "")).length() <= A11Y_LIMIT \
		and str(button_a11y.get("description", "")).contains("cannot be undone"),
		"a11y_button_description")
	var confirm_a11y: Dictionary = upgrade_a11y.get("confirm", {})
	_check(str(confirm_a11y.get("confirm_button", "")) != "" \
		and str(confirm_a11y.get("cancel_button", "")) != "", "a11y_confirm_buttons")

	# Confirm opens with cost + cannot-undo copy and defaults focus to Cancel.
	_check(panel.press_upgrade(), "confirm_opens")
	var confirm_text: String = str(panel.upgrade_confirm_text())
	_check(confirm_text == "Upgrade to timber for %s. This cannot be undone." % cost_text,
		"confirm_text")
	_check(panel.upgrade_confirm_button_text() != "", "confirm_button_text")
	_check(panel.upgrade_cancel_button_text() != "", "cancel_button_text")
	_check(str(panel.focus_owner_path()) == str(panel._upgrade_cancel_button.get_path()),
		"confirm_defaults_cancel")
	_check(panel.cancel_upgrade(), "confirm_cancel_closes")
	_check(not panel.upgrade_confirm_open(), "confirm_hidden")
	_check(str(panel.focus_owner_path()) == str(panel._upgrade_button.get_path()),
		"cancel_refocuses_upgrade")

	# --- pad: card focus, B cancels the confirm first, then closes ---------
	_check(_world._dispatch_gamepad("detail") and panel.focus_inside(), "pad_card_focus")
	_check(_world._trigger_selected_upgrade() and panel.upgrade_focus_inside(), "pad_upgrade_focus")
	_check(panel.press_upgrade() and panel.upgrade_confirm_open(), "pad_confirm_open")
	_world._dispatch_gamepad("ui_cancel")
	_check(panel.is_open(), "pad_cancel_keeps_card")
	_check(not panel.upgrade_confirm_open(), "pad_cancel_closes_confirm")
	_world._dispatch_gamepad("ui_cancel")
	_check(not panel.is_open(), "pad_b_closes_card")
	_check(not panel.upgrade_confirm_open(), "pad_b_no_dangling_confirm")
	_world._unhandled_input(_key(KEY_G, true))
	_check(panel.is_open() and panel.upgrade_section_visible(), "reopen_after_pad")

	# --- apply: confirm charges the previewed cost and raises the tier -----
	_check(panel.press_upgrade(), "apply_confirm_open")
	_check(panel.confirm_upgrade(), "apply_confirm_pressed")
	_check(not panel.upgrade_confirm_open(), "apply_confirm_resets")
	var after := _placement_for(id)
	_check(int(after.get("upgrade_tier", -1)) == 1, "apply_tier")
	_check(str(after.get("tier_name", "")) == "timber", "apply_tier_name")
	_check(int(after.get("id", -1)) == id, "apply_id_preserved")
	_check(absf(float(after.get("condition", -1.0)) - before_condition) < 0.0001,
		"apply_condition_preserved")
	_check(after.get("condition_at_s", null) == before_stamp, "apply_stamp_preserved")
	_check(int(after.get("resident_capacity", -1)) == before_capacity,
		"apply_capacity_preserved")
	var after_balance := float(_world.core.economy_state().get("balance", 0.0))
	_check(absf((before_balance - after_balance) - expected_cost) < 0.01, "apply_charge_exact")
	var after_checksum := str(_world.core.world_placement_checksum())
	_check(after_checksum != before_checksum, "apply_checksum_changed")
	# The render node was rebuilt with the new tier metadata.
	var pivot = _world.placed_nodes.get(id, null)
	_check(pivot != null and is_instance_valid(pivot) \
		and int(pivot.get_meta("upgrade_tier", -1)) == 1, "apply_render_refresh")
	# The card refreshed to the new current/next tier and limits.
	_check(panel.upgrade_row_value("tier") == "1 · timber", "detail_tier_refreshed")
	_check(panel.upgrade_row_value("next") == "2 · stone", "detail_next_refreshed")
	_check(panel.upgrade_button_text().contains("Upgrade to stone"), "detail_button_refreshed")
	_check(panel.upgrade_row_value("limits") == "3 → 3 stories · 11.0 → 11.0 m",
		"detail_limits_refreshed")

	# --- persist: the tier survives save/load ------------------------------
	_check(_load_with_balance(-1.0), "persist_load")
	_world.selected_id = id
	_check(_world._select_placement(id), "persist_select")
	var loaded := _placement_for(id)
	_check(int(loaded.get("upgrade_tier", -1)) == 1, "persist_tier")
	_check(int(loaded.get("id", -1)) == id, "persist_id")
	_check(absf(float(loaded.get("condition", -1.0)) - before_condition) < 0.0001,
		"persist_condition")
	_check(loaded.get("condition_at_s", null) == before_stamp, "persist_stamp")
	_check(int(loaded.get("resident_capacity", -1)) == before_capacity, "persist_capacity")
	_check(_world._building_detail_state().get("upgrade", {}) is Dictionary \
		and int((_world._building_detail_state().get("upgrade", {}) as Dictionary).get("tier", -1)) == 1,
		"persist_detail_state")

	# --- insufficient funds: refused, tier and checksum stay put -----------
	_check(_load_with_balance(0.0), "funds_load")
	_world.selected_id = id
	_check(_world._select_placement(id), "funds_select")
	_world._update_building_detail()
	var funds_checksum := str(_world.core.world_placement_checksum())
	_check(panel.upgrade_row_value("tier") == "1 · timber" \
		and panel.upgrade_row_value("next") == "2 · stone", "funds_rows")
	_check(panel.upgrade_button_enabled(), "funds_button_enabled")
	_check(panel.press_upgrade(), "funds_confirm_open")
	panel.confirm_upgrade()
	var refused := _placement_for(id)
	_check(int(refused.get("upgrade_tier", -1)) == 1, "funds_tier_kept")
	_check(str(_world.core.world_placement_checksum()) == funds_checksum, "funds_checksum_kept")
	_check(absf(float(_world.core.economy_state().get("balance", 0.0))) < 0.001,
		"funds_balance_kept")
	_check(panel.upgrade_row_value("tier") == "1 · timber", "funds_detail_kept")

	# --- i18n: EN/DE section, rows, tier labels, and button copy ------------
	_check(_load_with_balance(-1.0), "i18n_load")
	_world.selected_id = id
	_check(_world._select_placement(id), "i18n_select")
	_world._update_building_detail()
	var en_tier: String = panel.upgrade_row_value("tier")
	var en_next: String = panel.upgrade_row_value("next")
	var en_button: String = panel.upgrade_button_text()
	_world.i18n.set_locale("de")
	panel.configure(_world.i18n)
	_world._update_building_detail()
	_check(panel.upgrade_title_text() == "Aufrüsten", "i18n_de_title")
	_check(panel.upgrade_row_value("tier") != en_tier \
		and panel.upgrade_row_value("tier").contains("Holz"), "i18n_de_tier")
	_check(panel.upgrade_row_value("next") != en_next \
		and panel.upgrade_row_value("next").contains("Stein"), "i18n_de_next")
	_check(panel.upgrade_row_value("limits").contains("Geschosse"), "i18n_de_limits")
	_check(panel.upgrade_button_text() != en_button \
		and panel.upgrade_button_text().contains("Aufrüsten zu Stein"), "i18n_de_button")
	_check(panel.upgrade_confirm_text() == "" or not panel.upgrade_confirm_open(), "i18n_de_closed")
	_check(panel.press_upgrade(), "i18n_de_confirm_open")
	var de_confirm: String = str(panel.upgrade_confirm_text())
	_check(de_confirm.contains("nicht rückgängig") and de_confirm.contains("Stein"), "i18n_de_confirm")
	panel.cancel_upgrade()
	_check(panel.upgrade_cancel_button_text() == "Abbrechen", "i18n_de_cancel")
	_world.i18n.set_locale("en")
	panel.configure(_world.i18n)
	_world._update_building_detail()
	_check(panel.upgrade_title_text() == "Upgrade", "i18n_en_title")
	_check(panel.upgrade_row_value("tier") == en_tier, "i18n_en_tier_restored")
	_check(panel.upgrade_button_text() == en_button, "i18n_en_button_restored")

	_report("")


func _report(reason: String) -> void:
	if reason == "" and _failures.is_empty():
		print(
			"UPGRADE status=ok checks=%d preview=1 apply=1 cost=1 funds=1 detail=1 pad=1 persist=1 i18n=1"
			% _checks
		)
		print("UPGRADE_SMOKE status=ok")
		get_tree().quit(0)
		return
	var detail := reason if reason != "" else ",".join(_failures)
	print("UPGRADE status=failed checks=%d reason=%s" % [_checks, detail])
	print("UPGRADE_SMOKE status=failed")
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
	var root := OS.get_user_data_dir().path_join("upgrade_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	return root


## Deterministic acceptance-house fixture, written under the smoke's own user
## directory so it never touches a real library.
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


## Save the current world, optionally rewrite the economy balance (a negative
## value keeps the saved balance), and load it back. Matches repair_tool_smoke
## so the funds refusal is deterministic.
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
