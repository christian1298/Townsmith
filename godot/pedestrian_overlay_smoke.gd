extends Node

## Headless contract for the read-only pedestrian shortcut usage overlay
## (docs/02, docs/100 B-63, docs/101).
##
## Boots the real `world_placement.tscn`, opens the coverage overlay with the
## real Shift+F chord, builds footpaths and a shortcut through the bridge, and
## checks the pooled overlay + legend:
##   - no paths -> legend reads `—`, counts are zero, no instances drawn;
##   - footpath + shortcut -> paths counted, shortcut highlighted/in-use while
##     footpaths stay plain, pooled layers and highlight states agree;
##   - legend values match `pedestrian_state()` walk time, shortcut share,
##     shortest walk, trips, and counts;
##   - open/refresh/photo changes no pedestrian, placement, or economy checksum;
##   - photo mode hides the layer and exiting restores it;
##   - Shift+F toggles and pad B dismisses;
##   - EN and DE legend copy differ and every new key resolves in both locales.
##
## Prints:
##   PEDESTRIAN_OVERLAY status=ok checks=<n> paths=1 shortcut=1 legend=1 readonly=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")

const SEED := 2026
const FIXTURE_X := 169
const FIXTURE_Z := 125
const PATH_LENGTH := 12
const SHORTCUT_LENGTH := 10
const WATER_FLOOR := 25.0
const MAX_FLAT_RANGE := 2.0
const I18N_KEYS := [
	"base.ui.pedestrian.overlay_title",
	"base.ui.pedestrian.overlay_stats",
	"base.ui.pedestrian.overlay_counts",
	"base.ui.pedestrian.overlay_empty",
	"base.ui.pedestrian.overlay_a11y",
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


func _checksums() -> Dictionary:
	return {
		"pedestrian": str(_world.core.pedestrian_state().get("checksum", "")),
		"placements": str(_world.core.world_placement_checksum()),
		"economy": str(_world.core.economy_checksum()),
	}


func _add_path(start: Vector2i, end: Vector2i, kind: String) -> Dictionary:
	return _world.core.pedestrian_add_path(
		SEED, start.x, start.y, end.x, end.y, kind, 2
	)


func _run() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	var overlay = _world.pedestrian_overlay
	if not _check(overlay != null, "overlay.node"):
		return _report()
	if not _check(overlay.has_overlay_nodes(), "overlay.nodes"):
		return _report()
	if not _check(not overlay.overlay_visible(), "overlay.off_start"):
		return _report()

	# --- no paths: Shift+F opens, legend reads em dash --------------------
	_world._unhandled_input(_key(KEY_F, true))
	if not _check(_world.service_coverage_visible, "toggle.open_world"):
		return _report()
	_check(overlay.overlay_visible(), "toggle.open_overlay")
	_check(overlay.path_count() == 0, "empty.paths")
	_check(overlay.footpath_count() == 0 and overlay.shortcut_count() == 0, "empty.kinds")
	_check(overlay.highlighted_shortcut_count() == 0, "empty.highlighted")
	_check(overlay.drawn_counts().get("footpaths", -1) == 0, "empty.drawn_foot")
	_check(overlay.drawn_counts().get("highlighted", -1) == 0, "empty.drawn_highlight")
	_check(overlay.legend_text().contains("—"), "empty.legend_dash")
	_check(overlay.stats_text().contains("—"), "empty.stats_dash")

	# Pad B dismisses the coverage overlay and the pedestrian layer with it.
	_check(bool(_world._dispatch_gamepad("ui_cancel")), "pad.close")
	_check(not _world.service_coverage_visible, "pad.closed_world")
	_check(not overlay.overlay_visible(), "pad.closed_overlay")
	_check(not overlay.visible, "pad.node_hidden")

	# --- fixture: two footpaths plus a vertical shortcut between them -----
	var origin := _find_flat_origin()
	if not _check(origin.x != -999999, "fixture.flat_origin"):
		return _report()
	var start1 := origin
	var end1 := origin + Vector2i(PATH_LENGTH, 0)
	var start2 := origin + Vector2i(0, SHORTCUT_LENGTH)
	var end2 := origin + Vector2i(PATH_LENGTH, SHORTCUT_LENGTH)
	var start3 := origin + Vector2i(PATH_LENGTH / 2, 0)
	var end3 := origin + Vector2i(PATH_LENGTH / 2, SHORTCUT_LENGTH)
	var p1 := _add_path(start1, end1, "footpath")
	var p2 := _add_path(start2, end2, "footpath")
	var p3 := _add_path(start3, end3, "shortcut")
	_check(bool(p1.get("ok", false)), "fixture.footpath_1")
	_check(bool(p2.get("ok", false)), "fixture.footpath_2")
	_check(bool(p3.get("ok", false)), "fixture.shortcut")
	if not bool(p1.get("ok", false)) or not bool(p2.get("ok", false)) \
			or not bool(p3.get("ok", false)):
		return _report()
	_world.pedestrian_tool.refresh_network()

	var state_before: Dictionary = _world.core.pedestrian_state()
	_check(int(state_before.get("count", -1)) == 3, "fixture.count")
	var before := _checksums()
	_check(str(before.get("pedestrian", "")) != "", "fixture.pedestrian_checksum")

	# --- Shift+F opens with paths: counts, highlight states, pool -------
	_world._unhandled_input(_key(KEY_F, true))
	_check(_world.service_coverage_visible, "toggle.reopen_world")
	_check(overlay.overlay_visible(), "toggle.reopen_overlay")
	_check(overlay.path_count() == 3, "paths.count")
	_check(overlay.footpath_count() == 2, "paths.footpaths")
	_check(overlay.shortcut_count() == 1, "paths.shortcuts")
	_check(overlay.highlighted_shortcut_count() == 1, "shortcut.highlighted_count")
	var states: Array = overlay.highlight_states()
	_check(states.size() == 3, "states.size")
	var shortcut_state_ok := false
	var footpath_state_ok := true
	for row in states:
		if str(row.get("kind", "")) == "shortcut":
			shortcut_state_ok = bool(row.get("highlighted", false)) \
				and bool(row.get("in_use", false)) \
				and str(row.get("state", "")) == "highlighted" \
				and (row.get("color", Color.BLACK) as Color).is_equal_approx(
					overlay.SHORTCUT_HIGHLIGHT_COLOR
				)
		else:
			if bool(row.get("highlighted", true)) \
					or not (row.get("color", Color.BLACK) as Color).is_equal_approx(
						overlay.FOOTPATH_COLOR
					):
				footpath_state_ok = false
	_check(shortcut_state_ok, "states.shortcut_highlighted")
	_check(footpath_state_ok, "states.footpath_plain")
	_check(
		not overlay.FOOTPATH_COLOR.is_equal_approx(overlay.SHORTCUT_COLOR)
			and not overlay.SHORTCUT_COLOR.is_equal_approx(
				overlay.SHORTCUT_HIGHLIGHT_COLOR
			),
		"states.colors_distinct"
	)
	var drawn: Dictionary = overlay.drawn_counts()
	_check(int(drawn.get("footpaths", 0)) == 2, "drawn.footpaths")
	_check(int(drawn.get("shortcuts", 0)) == 1, "drawn.shortcuts")
	_check(int(drawn.get("highlighted", 0)) == 1, "drawn.highlighted")
	_check(overlay._foot_instance.visible and overlay._shortcut_instance.visible \
		and overlay._highlight_instance.visible, "drawn.layers_visible")
	_check(overlay.legend_text().contains(str(3)), "legend.path_count")

	# --- legend matches the bridge report --------------------------------
	var state: Dictionary = _world.core.pedestrian_state()
	_check(int(state.get("count", -1)) == overlay.path_count(), "stats.count_match")
	var trips := int(state.get("trips", 0))
	var walk_s := float(state.get("walk_s", 0.0))
	var walk_m := float(state.get("walk_m", 0.0))
	var shortcut_share := float(state.get("shortcut_share", 0.0))
	var avg_s := walk_s / float(trips) if trips > 0 else 0.0
	var shortest_m := walk_m / float(trips) if trips > 0 else 0.0
	var i18n = _world.i18n
	var legend: String = overlay.legend_text()
	var stats_text: String = overlay.stats_text()
	_check(stats_text.contains(i18n.format_float(walk_s, 1)), "legend.walk_s")
	_check(stats_text.contains(i18n.format_float(avg_s, 1)), "legend.avg_walk_s")
	_check(stats_text.contains(i18n.format_float(shortcut_share * 100.0, 0)),
		"legend.shortcut_share")
	_check(stats_text.contains(i18n.format_float(shortest_m, 1)), "legend.shortest_walk")
	_check(stats_text.contains(i18n.format_int(trips)), "legend.trips")
	_check(legend.contains(i18n.t("base.ui.pedestrian.overlay_title")), "legend.title")
	_check(legend.contains(i18n.format_int(overlay.footpath_count())), "legend.footpaths")
	_check(legend.contains(i18n.format_int(overlay.shortcut_count())), "legend.shortcuts")
	var a11y_ok := true
	var snapshot: Dictionary = overlay.accessibility_snapshot()
	a11y_ok = a11y_ok and not str(snapshot.get("panel", "")).is_empty()
	for row in snapshot.get("rows", []):
		if str(row.get("name", "")).is_empty():
			a11y_ok = false
		if str(row.get("description", "")).length() > 160:
			a11y_ok = false
	_check(a11y_ok, "legend.a11y")

	# --- read-only: refresh and toggle leave every store untouched -------
	_world._refresh_service_coverage()
	var counts_again: Dictionary = overlay.counts()
	_check(int(counts_again.get("paths", -1)) == 3, "refresh.idempotent")
	var after_refresh := _checksums()
	_check(after_refresh == before, "readonly.refresh")

	# --- photo mode hides the layer, exit restores it --------------------
	_check(_world._toggle_photo_mode(), "photo.enter")
	_check(_world.photo_mode.is_active(), "photo.active")
	_check(not overlay.overlay_visible(), "photo.hidden")
	_check(not overlay.visible, "photo.node_hidden")
	_check(not overlay._legend_panel.visible, "photo.legend_hidden")
	var after_photo := _checksums()
	_check(after_photo == before, "readonly.photo")
	_check(_world._toggle_photo_mode(), "photo.exit")
	_check(not _world.photo_mode.is_active(), "photo.inactive")
	_check(overlay.overlay_visible(), "photo.restored")
	_check(overlay.legend_text().contains("Walking overlay"), "photo.restored_legend")

	# --- Shift+F closes, pad B closes, and the layer follows -------------
	_world._unhandled_input(_key(KEY_F, true))
	_check(not _world.service_coverage_visible, "toggle.shift_f_close")
	_check(not overlay.overlay_visible(), "toggle.shift_f_overlay_hidden")
	_world._unhandled_input(_key(KEY_F, true))
	_check(_world.service_coverage_visible and overlay.overlay_visible(), "toggle.reopen_pad")
	_check(bool(_world._dispatch_gamepad("ui_cancel")), "pad.close_with_paths")
	_check(not _world.service_coverage_visible, "pad.world_hidden")
	_check(not overlay.overlay_visible(), "pad.overlay_hidden")
	var after_all := _checksums()
	_check(after_all == before, "readonly.all")

	# --- EN/DE legend copy and key parity ---------------------------------
	_world._unhandled_input(_key(KEY_F, true))
	_check(overlay.overlay_visible(), "i18n.reopen")
	var en_legend: String = overlay.legend_text()
	_world.i18n.set_locale("de")
	overlay.configure(_world.i18n)
	var de_legend: String = overlay.legend_text()
	_check(de_legend != en_legend, "i18n.de_differs")
	_check(de_legend.contains("Gehweg-Overlay") and de_legend.contains("Fußwege"),
		"i18n.de_content")
	_check(not de_legend.contains("!base.ui."), "i18n.no_raw_key")
	var i18n_ok := true
	for key in I18N_KEYS:
		_world.i18n.set_locale("en")
		var en_text := str(_world.i18n.t(key, {
			"time": "1", "avg": "1", "share": "1", "distance": "1", "trips": "1",
			"paths": "1", "footpaths": "1", "shortcuts": "1", "highlighted": "1",
		}))
		_world.i18n.set_locale("de")
		var de_text := str(_world.i18n.t(key, {
			"time": "1", "avg": "1", "share": "1", "distance": "1", "trips": "1",
			"paths": "1", "footpaths": "1", "shortcuts": "1", "highlighted": "1",
		}))
		i18n_ok = i18n_ok and not en_text.is_empty() and not de_text.is_empty()
		i18n_ok = i18n_ok and not en_text.begins_with("!") and not de_text.begins_with("!")
		i18n_ok = i18n_ok and en_text != de_text
	_check(i18n_ok, "i18n.keys")
	_world.i18n.set_locale("en")
	overlay.configure(_world.i18n)
	_check(overlay.legend_text() == en_legend, "i18n.en_restored")
	_report()


func _report() -> void:
	if _failures.is_empty():
		print(
			"PEDESTRIAN_OVERLAY status=ok checks=%d paths=1 shortcut=1 legend=1 readonly=1 pad=1 i18n=1"
			% _checks
		)
		print("PEDESTRIAN_OVERLAY_SMOKE status=ok")
		get_tree().quit(0)
		return
	push_error("Pedestrian overlay smoke failed: " + ", ".join(_failures))
	print("PEDESTRIAN_OVERLAY status=failed checks=%d failed=%s" % [
		_checks, ",".join(_failures),
	])
	print("PEDESTRIAN_OVERLAY_SMOKE status=failed")
	get_tree().quit(1)
