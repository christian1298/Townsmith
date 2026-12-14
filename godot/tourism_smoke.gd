extends Control

## Headless contract for tourism, attractions, and the F1/overlay surface.
##
## Runs the real world scene and drives the committed bridge calls:
##   * a closed city with no attractions renders `—` in the Tourism row and
##     never fabricates a zero;
##   * completed park, landmark, and lodging placements are classified;
##   * `tourism_tick()` opens the store and reports visitors, overnight beds
##     versus capacity, and daily spend, and the additive economy keys agree;
##   * the F1 Tourism row and summary render EN/DE text and a11y labels;
##   * the Shift+T tourism overlay mode highlights classified buildings with a
##     legend and leaves every store checksum unchanged;
##   * save/load keeps the attraction store and checksum.
##
## Marker (printed once):
##   TOURISM status=ok checks=<n> visitors=1 overnight=1 spend=1 empty=1 persist=1 i18n=1

const SEED := 2026
const SAVE_PATH := "user://tourism_smoke.json"
const SPOT_RINGS := 10
const SPOT_STEP := 12.0

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _paths: Dictionary = {}


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await _run()
	if _failures.is_empty():
		print(
			"TOURISM status=ok checks=%d visitors=1 overnight=1 spend=1 empty=1 persist=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("TOURISM_FAIL %s" % failure)
		print("TOURISM status=error checks=%d problem=%s" % [_checks, _failures[0]])
		get_tree().quit(1)


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _run() -> void:
	_world = load("res://world_placement.tscn").instantiate()
	add_child(_world)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	if not _check(_world != null and _world.has_method("_refresh_tourism_state"), "world_script"):
		return
	if not _check(_world.core != null and _world.demand_panel != null, "world_core"):
		return
	if not _check(_world.service_coverage_overlay != null, "overlay_node"):
		return

	_world.i18n.set_locale("en")
	_world._refresh_tourism_state()

	# 1. Closed and empty: the row is `—`, never a fabricated zero.
	var closed: Dictionary = _world.core.tourism_state()
	_check(bool(closed.get("ok", false)), "closed_ok")
	_check(not bool(closed.get("open", false)), "closed_open")
	_check(int(closed.get("attractions", -1)) == 0, "closed_attractions")
	_check(not (float(closed.get("visitors", 0.0)) > 0.0), "closed_visitors")
	_check(not (float(closed.get("spend_per_day", 0.0)) > 0.0), "closed_spend")
	_check(_world.demand_panel.row_text("tourism").contains("—"), "closed_row_dash")
	_check(_world.demand_panel.row_detail_text("tourism") == "—", "closed_detail_dash")
	_check(_world.demand_panel.status_for("tourism") == "unavailable", "closed_status")

	# 2. Build completed park, landmark, and lodging placements.
	var root := OS.get_user_data_dir().path_join("tourism_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	if not _check(
		_make_blueprint(root.path_join("park.tsbp"), "local:tourism_park", "Town Park"), "bp_park"
	):
		return
	if not _check(
		_make_blueprint(root.path_join("monument.tsbp"), "local:tourism_monument", "Monument"),
		"bp_landmark"
	):
		return
	if not _check(
		_make_blueprint(root.path_join("hotel.tsbp"), "local:tourism_hotel", "Grand Hotel"),
		"bp_lodging"
	):
		return
	var ids: Array[int] = []
	for key in ["park", "landmark", "hotel"]:
		var id := _place(_paths[key])
		if not _check(id >= 0, "place_%s" % key):
			return
		ids.append(id)
	_world.core.construction_set_trades(SEED)
	_world.core.construction_add_materials(1_000_000)
	if not _check(_complete_all(ids), "construction_complete"):
		return

	# 3. Tick derives visitors, overnight beds, and spend.
	var tick: Dictionary = _world.core.tourism_tick(SEED)
	_check(bool(tick.get("ok", false)), "tick_ok")
	_check(bool(tick.get("open", false)), "tick_open")
	_check(int(tick.get("attractions", 0)) >= 2, "tick_attractions")
	var visitors := float(tick.get("visitors", 0.0))
	var overnight := float(tick.get("overnight", 0.0))
	var capacity := int(tick.get("capacity", 0))
	var spend := float(tick.get("spend_per_day", 0.0))
	_check(visitors > 0.0, "tick_visitors")
	_check(overnight > 0.0, "tick_overnight")
	_check(capacity >= 20, "tick_capacity")
	_check(spend > 0.0, "tick_spend")
	var economy: Dictionary = _world.core.economy_state()
	_check(float(economy.get("tourists", 0.0)) > 0.0, "economy_tourists")
	_check(float(economy.get("overnight", 0.0)) > 0.0, "economy_overnight")
	_check(float(economy.get("tourism_spend", 0.0)) > 0.0, "economy_spend")

	# 4. EN/DE panel row, F1 summary, and bounded a11y text.
	_world.i18n.set_locale("en")
	_world._refresh_tourism_state()
	var en_row: String = _world.demand_panel.row_text("tourism")
	var en_detail: String = _world.demand_panel.row_detail_text("tourism")
	_check(en_row.contains("Tourism") and en_row.contains("Active"), "panel_en_row")
	_check(en_detail.contains("visitors/day") and en_detail.contains("beds"), "panel_en_detail")
	_check(en_detail.contains("/day"), "panel_en_spend")
	_check(
		not _world.demand_panel.row_a11y_name("tourism").is_empty()
		and _world.demand_panel.row_a11y_name("tourism").length() <= 80,
		"panel_a11y_name"
	)
	_check(
		_world.demand_panel.row_a11y_description("tourism").contains("Unit:")
		and _world.demand_panel.row_a11y_description("tourism").length() <= 240,
		"panel_a11y_desc"
	)
	_world.i18n.set_locale("de")
	_world._refresh_tourism_state()
	var de_row: String = _world.demand_panel.row_text("tourism")
	var de_detail: String = _world.demand_panel.row_detail_text("tourism")
	_check(de_row.contains("Tourismus") and de_row.contains("Aktiv"), "panel_de_row")
	_check(de_detail.contains("Besucher/Tag") and de_detail.contains("Betten"), "panel_de_detail")
	_check(
		not de_row.contains("!base.ui.") and not de_detail.contains("!base.ui."),
		"panel_de_keys"
	)
	_world.i18n.set_locale("en")
	_world._refresh_tourism_state()

	_world._toggle_dashboard()
	var summary: String = _world.dashboard_text.text
	_check(summary.contains("Tourism"), "summary_section")
	_check(summary.contains("visitors/day") and summary.contains("beds"), "summary_line")
	_world._toggle_dashboard()

	# 5. Tourism overlay mode: classified highlights, legend, a11y, read-only.
	var before := _overlay_checksums()
	_check(_world._toggle_tourism_overlay(), "overlay_open")
	_check(_world.service_coverage_visible, "overlay_visible")
	var overlay = _world.service_coverage_overlay
	_check(overlay.mode() == "tourism", "overlay_mode")
	_check(overlay.overlay_visible(), "overlay_shown")
	var counts: Dictionary = overlay.counts()
	_check(int(counts.get("attractions", 0)) >= 2, "overlay_attractions")
	_check(int(counts.get("landmarks", 0)) >= 1, "overlay_landmarks")
	_check(int(counts.get("parks", 0)) >= 1, "overlay_parks")
	_check(int(counts.get("lodging", 0)) >= 1, "overlay_lodging")
	_check(int(counts.get("markers", 0)) >= 3, "overlay_markers")
	_check(float(counts.get("visitors", 0.0)) > 0.0, "overlay_visitors")
	_check(int(counts.get("capacity", 0)) >= 20, "overlay_capacity")
	var legend: String = overlay.legend_text()
	for needle in [
		"Tourism overlay", "Attractions", "Landmarks:", "Parks:", "Civic:",
		"Beds", "Shift+T or Esc",
	]:
		_check(legend.contains(needle), "legend_%s" % needle.to_lower().replace(" ", "_"))
	var a11y_ok := true
	var snapshot: Dictionary = overlay.accessibility_snapshot()
	a11y_ok = a11y_ok and not str(snapshot.get("panel", "")).is_empty()
	for row in snapshot.get("rows", []):
		if str(row.get("name", "")).is_empty():
			a11y_ok = false
		if str(row.get("description", "")).length() > 160:
			a11y_ok = false
	_check(a11y_ok, "overlay_a11y")
	_world.i18n.set_locale("de")
	overlay.configure(_world.i18n)
	var de_legend: String = overlay.legend_text()
	_world.i18n.set_locale("en")
	overlay.configure(_world.i18n)
	_check(de_legend != legend and de_legend.contains("Tourismus-Overlay"), "overlay_de")
	_check(not de_legend.contains("!base.ui."), "overlay_de_keys")
	overlay.refresh(_world.core, _world.SEED, _world._construction_index())
	_check(overlay.counts() == counts, "overlay_refresh_idempotent")
	_check(_overlay_checksums() == before, "overlay_readonly")
	_check(_world._dismiss_service_coverage(), "overlay_dismiss")
	_check(not _world.service_coverage_visible, "overlay_hidden")

	# 6. Save/load persists the attraction store and checksum.
	var save_path := ProjectSettings.globalize_path(SAVE_PATH)
	if FileAccess.file_exists(save_path):
		DirAccess.remove_absolute(save_path)
	var saved: Dictionary = _world.core.world_save(save_path)
	_check(bool(saved.get("ok", false)), "save_ok:" + str(saved.get("error_code", "")))
	_check(FileAccess.file_exists(save_path), "save_file")
	var saved_value = JSON.parse_string(FileAccess.get_file_as_string(save_path))
	_check(
		typeof(saved_value) == TYPE_DICTIONARY and (saved_value as Dictionary).has("tourism"),
		"save_has_tourism"
	)
	_world.core.tourism_clear()
	var cleared: Dictionary = _world.core.tourism_state()
	_check(not bool(cleared.get("open", false)), "cleared_open")
	var loaded: Dictionary = _world.core.world_load(save_path, SEED)
	_check(bool(loaded.get("ok", false)), "load_ok:" + str(loaded.get("error_code", "")))
	_world._refresh_tourism_state()
	var restored: Dictionary = _world.core.tourism_state()
	_check(bool(restored.get("open", false)), "persist_open")
	_check(int(restored.get("attractions", 0)) >= 2, "persist_attractions")
	_check(
		int(restored.get("checksum", 0)) == int(tick.get("checksum", -1)),
		"persist_checksum"
	)
	_check(float(restored.get("visitors", 0.0)) > 0.0, "persist_visitors")
	_check(float(restored.get("overnight", 0.0)) > 0.0, "persist_overnight")
	_check(float(restored.get("spend_per_day", 0.0)) > 0.0, "persist_spend")
	_check(int(restored.get("capacity", 0)) >= 20, "persist_capacity")
	_check(
		_world.demand_panel.row_detail_text("tourism") != "—",
		"persist_panel"
	)
	if FileAccess.file_exists(save_path):
		DirAccess.remove_absolute(save_path)


func _make_blueprint(path: String, id: String, name: String) -> bool:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	if not _world.core.create_editor_volume(0, 0, 0):
		return false
	if not _world.core.editor_build_acceptance_house():
		return false
	var saved: Dictionary = _world.core.editor_save_blueprint(path, id, name)
	if not bool(saved.get("ok", false)):
		return false
	var key := name
	if id.contains("park"):
		key = "park"
	elif id.contains("monument"):
		key = "landmark"
	elif id.contains("hotel"):
		key = "hotel"
	_paths[key] = path
	return true


func _place(path: String) -> int:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var x := 160.0 + float(dx) * SPOT_STEP
				var z := 140.0 + float(dz) * SPOT_STEP
				var valid: Dictionary = _world.core.world_validate_placement(
					SEED, path, x, z, 0
				)
				if not bool(valid.get("ok", false)):
					continue
				var placed: Dictionary = _world.core.world_place_blueprint(
					SEED, path, x, z, 0
				)
				if not bool(placed.get("ok", false)):
					continue
				var placement = placed.get("placement", {})
				if placement is Dictionary:
					return int((placement as Dictionary).get("id", -1))
	return -1


func _complete_all(ids: Array[int]) -> bool:
	for _step in 48:
		var done := true
		for id in ids:
			if not bool(_world._construction_site_for(id).get("complete", false)):
				done = false
				break
		if done:
			return true
		_world.core.construction_tick(3600.0)
	for id in ids:
		if not bool(_world._construction_site_for(id).get("complete", false)):
			return false
	return true


func _overlay_checksums() -> Dictionary:
	return {
		"placements": str(_world.core.world_placement_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"construction": str(_world.core.construction_checksum()),
		"tourism": int(_world.core.tourism_state().get("checksum", 0)),
	}
