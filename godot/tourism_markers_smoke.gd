extends Node

## Headless contract for read-only tourism attraction markers (docs/100 B-63).
##
## Boots the real `world_placement.tscn` and covers:
##   - a neutral city has no markers and a `—` legend, still hidden with the
##     overlay open;
##   - a completed hotel and park produce one marker per bridge
##     `attraction_rows` row, with matching x/z/kind and lodging/park shapes;
##   - counts match the bridge payload and the legend names the count and
##     visitor estimate;
##   - place/tourism/economy/construction checksums are unchanged across
##     refresh, overlay open, photo mode, pad dismissal, and close;
##   - photo mode hides both the 3D markers and the legend;
##   - Shift+F opens the overlay and pad B closes it;
##   - EN and DE legends differ with bounded a11y descriptions.
##
## Prints exactly:
##   TOURISM_MARKERS status=ok checks=<n> markers=1 empty=1 legend=1 readonly=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const SEED := 2026
const SPOT_RINGS := 10
const SPOT_STEP := 12.0

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _paths: Dictionary = {}


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()
	if _failures.is_empty():
		print(
			"TOURISM_MARKERS status=ok checks=%d markers=1 empty=1 legend=1 readonly=1 pad=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("TOURISM_MARKERS_FAIL %s" % failure)
		print(
			"TOURISM_MARKERS status=error checks=%d problem=%s"
			% [_checks, _failures[0]]
		)
		get_tree().quit(1)


func _run() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	if not _check(_world != null and _world.tourism_markers != null, "markers.node"):
		return
	_world.i18n.set_locale("en")
	var markers = _world.tourism_markers

	# 1. Neutral city: no markers, legend `—`, still hidden with overlay open.
	_world._refresh_tourism_state()
	_check(markers.marker_count() == 0, "empty.count")
	_check(markers.legend_text() == "—", "empty.legend")
	_check(not markers.markers_visible(), "empty.hidden")
	_check(_world._toggle_service_coverage(), "empty.overlay_open")
	_check(not markers.markers_visible(), "empty.overlay_hidden")
	_check(markers.legend_text() == "—", "empty.overlay_legend")
	_world._dismiss_service_coverage()

	# 2. Completed hotel + park.
	var root := OS.get_user_data_dir().path_join("tourism_markers_smoke")
	DirAccess.make_dir_recursive_absolute(root)
	if not _check(
		_make_blueprint(root.path_join("park.tsbp"), "local:tourism_markers_park", "Town Park"),
		"bp.park"
	):
		return
	if not _check(
		_make_blueprint(root.path_join("hotel.tsbp"), "local:tourism_markers_hotel", "Grand Hotel"),
		"bp.hotel"
	):
		return
	var ids: Array[int] = []
	for key in ["park", "hotel"]:
		var id := _place(_paths[key])
		if not _check(id >= 0, "place.%s" % key):
			return
		ids.append(id)
	_world.core.construction_set_trades(SEED)
	_world.core.construction_add_materials(1_000_000)
	if not _check(_complete_all(ids), "construction.complete"):
		return
	_world.core.tourism_tick(SEED)
	_world._refresh_tourism_state()

	var bridge: Dictionary = _world.core.tourism_state()
	var rows: Array = bridge.get("attraction_rows", [])
	_check(rows.size() >= 2, "bridge.rows")
	_check(markers.marker_count() == rows.size(), "bridge.count_match")
	var state: Array = markers.marker_state()
	var kinds := {}
	for marker in state:
		kinds[str(marker.get("kind", ""))] = true
	_check(kinds.has("park"), "markers.park_kind")
	_check(kinds.has("lodging"), "markers.lodging_kind")
	_check(not markers.markers_visible(), "markers.hidden_closed")
	# Every bridge row has a marker at the same x/z and kind.
	var matched := true
	for row in rows:
		if not (row is Dictionary):
			matched = false
			continue
		var found := false
		for marker in state:
			if str(marker.get("kind", "")) != str((row as Dictionary).get("kind", "")):
				continue
			if absf(float(marker.get("x", 0.0)) - float((row as Dictionary).get("x", 0.0))) > 0.01:
				continue
			if absf(float(marker.get("z", 0.0)) - float((row as Dictionary).get("z", 0.0))) > 0.01:
				continue
			if int(marker.get("id", -1)) != int((row as Dictionary).get("id", -2)):
				continue
			found = true
			break
		matched = matched and found
	_check(matched, "markers.match_rows")
	var before := _checksums()

	# 3. Overlay open shows markers and the localized legend line.
	_check(_world._toggle_service_coverage(), "overlay.open")
	_check(_world.service_coverage_visible, "overlay.visible")
	_check(markers.markers_visible(), "overlay.markers_visible")
	_check(markers.legend_visible(), "overlay.legend_visible")
	var legend: String = markers.legend_text()
	_check(legend.contains("Tourism markers:"), "legend.title")
	_check(legend.contains(str(rows.size())), "legend.count")
	_check(legend.contains("visitors/day"), "legend.visitors")
	_check(legend.contains("—") == false, "legend.no_dash")
	var a11y: String = markers.a11y_description()
	_check(not a11y.is_empty() and a11y.length() <= 120, "legend.a11y")
	_check(_checksums() == before, "overlay.readonly")

	# 4. EN/DE legend and a11y differ, no missing keys.
	_world.i18n.set_locale("de")
	_world._refresh_tourism_state()
	var de_legend: String = markers.legend_text()
	var de_a11y: String = markers.a11y_description()
	_check(de_legend != legend and de_legend.contains("Tourismusmarker"), "i18n.de")
	_check(not de_legend.contains("!base.ui.") and not de_a11y.contains("!base.ui."), "i18n.de_keys")
	_check(not de_a11y.is_empty() and de_a11y.length() <= 120, "i18n.de_a11y")
	_world.i18n.set_locale("en")
	_world._refresh_tourism_state()
	_check(markers.legend_text() == legend, "i18n.en_restore")

	# 5. Photo mode hides markers and legend, exit restores them.
	_check(_world._photo_world_items().has(markers), "photo.list")
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(not markers.visible, "photo.markers_hidden")
	_check(not markers.legend_visible(), "photo.legend_hidden")
	_check(not markers.markers_visible(), "photo.api_hidden")
	_check(_world._exit_photo_mode(), "photo.exit")
	_world._update_tourism_markers()
	_check(markers.markers_visible(), "photo.restore")
	_check(_checksums() == before, "photo.readonly")

	# 6. Pad B dismisses the overlay and hides markers; Shift+F reopens.
	_check(_world._dispatch_gamepad("ui_cancel"), "pad.cancel")
	_check(not _world.service_coverage_visible, "pad.overlay_hidden")
	_check(not markers.markers_visible(), "pad.markers_hidden")
	_check(not markers.legend_visible(), "pad.legend_hidden")
	_check(_world._toggle_service_coverage(), "pad.reopen")
	_check(markers.markers_visible(), "pad.markers_shown")
	_check(_world._dismiss_service_coverage(), "pad.close")
	_check(_checksums() == before, "pad.readonly")

	if FileAccess.file_exists(root.path_join("park.tsbp")):
		DirAccess.remove_absolute(root.path_join("park.tsbp"))
	if FileAccess.file_exists(root.path_join("hotel.tsbp")):
		DirAccess.remove_absolute(root.path_join("hotel.tsbp"))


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
	var key := "park" if id.contains("park") else "hotel"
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
			var site: Dictionary = _world._construction_site_for(id)
			if not site.is_empty() and not bool(site.get("complete", false)):
				done = false
				break
		if done:
			return true
		_world.core.construction_tick(3600.0)
	for id in ids:
		var site: Dictionary = _world._construction_site_for(id)
		if not site.is_empty() and not bool(site.get("complete", false)):
			return false
	return true


func _checksums() -> Dictionary:
	return {
		"placements": str(_world.core.world_placement_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"construction": str(_world.core.construction_checksum()),
		"tourism": int(_world.core.tourism_state().get("checksum", 0)),
	}
