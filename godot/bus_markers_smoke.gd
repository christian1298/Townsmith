extends Node

## Headless contract for the Ctrl+M bus stop posts and rider markers
## (docs/100 B-76, docs/101, docs/02).
##
## Boots the real `world_placement.tscn`, builds a road and one two-stop transit
## line through the bridge, and reads the overlay the world actually draws
## through `world.bus_markers`. Covered:
##   stops    - no line draws zero markers; a two-stop line draws two posts at
##              the snapped stop cells and one rider capsule, colored by line;
##   riders   - the rider position follows the polyline from sim time modulo
##              headway and is identical at the same tick;
##   stable   - repeated refreshes at one tick produce the same geometry;
##   reduced  - Reduced motion freezes every rider position across ticks;
##   readonly - transit, placement, and economy checksums never move;
##   pad      - pad `bus_markers`, the focusable HUD button, and the Ctrl+M
##              chord toggle the layer and chip;
##   load     - loading a world clears and hides every marker;
##   i18n     - EN/DE legends, chip copy, and bounded a11y names.
##
## Prints exactly:
##   BUS_MARKERS status=ok checks=<n> stops=1 riders=1 stable=1 reduced=1 readonly=1 pad=1 i18n=1
##   BUS_MARKERS_SMOKE status=ok

const WorldScene = preload("res://world_placement.tscn")
const MenuSettings = preload("res://menu_settings.gd")
const BusMarkers = preload("res://bus_markers.gd")
const Design = preload("res://ui_theme.gd")

const SEED := 2026
const STOP_A_M := Vector2i(184, 125)
const STOP_B_M := Vector2i(196, 125)
const HEADWAY_S := 600.0

var _checks := 0
var _failures: PackedStringArray = []
var _world


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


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
	var overlay = _world.bus_markers
	if not _check(overlay != null, "overlay.node"):
		return _report()
	if not _check(overlay is BusMarkers, "overlay.type"):
		return _report()
	if not _check(not overlay.is_enabled(), "overlay.off_start"):
		return _report()
	if not _check(
		_world.bus_markers_chip != null and not _world.bus_markers_chip.visible,
		"chip.hidden_start"
	):
		return _report()
	if not _check(
		_world.bus_markers_button != null
		and _world.bus_markers_button.focus_mode == Control.FOCUS_ALL
		and _world.bus_markers_button.is_visible_in_tree(),
		"chip.button_focusable"
	):
		return _report()

	# --- no line: zero markers ---------------------------------------------
	_check(_world._toggle_bus_markers(), "empty.toggle")
	var empty_state: Dictionary = overlay.state()
	_check(overlay.is_enabled(), "empty.enabled")
	_check(overlay.marker_count() == 0, "empty.zero_markers")
	_check(overlay.stop_count() == 0 and overlay.rider_count() == 0, "empty.zero_parts")
	_check(str(empty_state.get("state", "")) in ["unavailable", "empty"], "empty.state")
	_check(_world.bus_markers_chip.visible, "empty.chip_visible")
	# Also an explicit open/empty fixture: no fabricated stop or rider.
	var fixture_empty: Dictionary = overlay.refresh(
		{"ok": true, "open": true, "lines": 0, "stops": 0, "riders": 0},
		{"ok": true, "open": true, "lines": []},
		10.0,
		false
	)
	_check(str(fixture_empty.get("state", "")) == "empty", "empty.fixture_state")
	_check(overlay.marker_count() == 0, "empty.fixture_markers")
	_check(_world._refresh_bus_markers()["state"] != "ok", "empty.bridge_state")

	# --- fixture road + two-stop line --------------------------------------
	if not _check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "fixture.road"):
		return _report()
	var add: Dictionary = _world.core.transit_add_line(
		SEED, PackedFloat32Array([184.0, 125.0, 196.0, 125.0]), 40, int(HEADWAY_S), 2.0
	)
	if not _check(bool(add.get("ok", false)), "fixture.line"):
		return _report()
	var lines_payload: Dictionary = _world.core.transit_lines()
	if not _check(bool(lines_payload.get("open", false)), "fixture.lines_open"):
		return _report()
	var line_rows: Array = lines_payload.get("lines", [])
	if not _check(line_rows.size() == 1, "fixture.one_line"):
		return _report()
	var line: Dictionary = line_rows[0]
	var packed_stops: PackedInt32Array = line.get("stops", PackedInt32Array())
	if not _check(packed_stops.size() == 4, "fixture.two_stops"):
		return _report()
	var expected_cells: Array[Vector2i] = [
		Vector2i(packed_stops[0], packed_stops[1]),
		Vector2i(packed_stops[2], packed_stops[3]),
	]
	_check(expected_cells[0] == STOP_A_M and expected_cells[1] == STOP_B_M, "fixture.snapped_cells")

	# --- stop posts: one per stop cell, colored by line --------------------
	var state: Dictionary = _world._refresh_bus_markers()
	_check(str(state.get("state", "")) == "ok", "stops.state")
	_check(overlay.stop_count() == 2, "stops.count")
	_check(overlay.rider_count() == 1, "stops.rider_count")
	_check(overlay.marker_count() == 3, "stops.marker_count")
	var stops: Array = overlay.stop_markers()
	var stop_colors: Array = overlay.stop_colors()
	var stop_ok := true
	for index in expected_cells.size():
		var marker: Dictionary = stops[index] if index < stops.size() else {}
		var cell: Vector2i = marker.get("cell", Vector2i(-999999, -999999))
		var pos: Vector3 = marker.get("position", Vector3.ZERO)
		stop_ok = _check(cell == expected_cells[index], "stops.cell_%d" % index) and stop_ok
		stop_ok = _check(
			absf(pos.x - float(cell.x)) < 0.001 and absf(pos.z - float(cell.y)) < 0.001,
			"stops.position_%d" % index
		) and stop_ok
		stop_ok = _check(
			(marker.get("color", Color.BLACK) as Color).is_equal_approx(overlay.line_color(int(line.get("id", 1)))),
			"stops.color_%d" % index
		) and stop_ok
		stop_ok = _check(
			index < stop_colors.size() and (stop_colors[index] as Color).is_equal_approx(overlay.line_color(int(line.get("id", 1)))),
			"stops.color_mirror_%d" % index
		) and stop_ok
	_check(stop_ok, "stops.all")

	# --- riders: deterministic polyline position ---------------------------
	_world._game_seconds = 150.0
	_world._refresh_bus_markers()
	var riders: Array = overlay.rider_markers()
	var positions: Array = overlay.rider_positions()
	var first_pos := Vector3.ZERO
	var expected_x = 184.0 + (196.0 - 184.0) * 0.25
	var expected_y = 125.0
	if riders.size() == 1:
		var rider: Dictionary = riders[0]
		_check(int(rider.get("line_id", -1)) == int(line.get("id", -1)), "riders.line_id")
		_check(absf(float(rider.get("phase", -1.0)) - 0.25) < 0.0001, "riders.phase")
		first_pos = rider.get("position", Vector3.ZERO)
		_check(
			absf(first_pos.x - expected_x) < 0.001 and absf(first_pos.z - expected_y) < 0.001,
			"riders.polyline_position"
		)
		_check(
			(rider.get("color", Color.BLACK) as Color).is_equal_approx(overlay.line_color(int(line.get("id", 1)))),
			"riders.color"
		)
		_check(positions.size() == 1 and (positions[0] as Vector3).distance_to(first_pos) < 0.0001, "riders.positions")
		_check(absf(first_pos.y - overlay.STOP_POST_LIFT_M) < 0.001 or first_pos.y > 0.0, "riders.lifted")
	else:
		_check(false, "riders.present")
	# Same sim tick across a second refresh and a fresh overlay instance.
	var sig_a := _signature(overlay)
	_world._refresh_bus_markers()
	_check(_signature(overlay) == sig_a, "riders.same_tick_refresh")
	var other = BusMarkers.new()
	add_child(other)
	other.configure(_world.i18n)
	other.set_enabled(true)
	other.refresh(
		_world.core.transit_state(), _world.core.transit_lines(), 150.0, false,
		Callable(_world, "_bus_marker_height")
	)
	var other_pos: Array = other.rider_positions()
	_check(
		other_pos.size() == 1 and (other_pos[0] as Vector3).distance_to(first_pos) < 0.0001,
		"riders.same_tick_instance"
	)
	other.queue_free()
	# A different tick advances the rider along the polyline.
	_world._game_seconds = 300.0
	_world._refresh_bus_markers()
	var moved: Array = overlay.rider_positions()
	_check(
		moved.size() == 1 and (moved[0] as Vector3).distance_to(first_pos) > 0.5,
		"riders.moves_with_time"
	)
	var sig_stable := _signature(overlay)
	_world._refresh_bus_markers()
	_check(_signature(overlay) == sig_stable, "stable.geometry")

	# --- reduced motion freezes riders -------------------------------------
	var reduced_before: bool = MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	_world._game_seconds = 100.0
	_world._refresh_bus_markers()
	var reduced_sig := _signature(overlay)
	var reduced_pos: Array = overlay.rider_positions()
	_world._game_seconds = 430.0
	_world._refresh_bus_markers()
	var reduced_ok: bool = _signature(overlay) == reduced_sig \
		and overlay.rider_positions().size() == reduced_pos.size() \
		and (overlay.rider_positions()[0] as Vector3).distance_to(reduced_pos[0]) < 0.0001
	_check(reduced_ok, "reduced.frozen")
	MenuSettings.apply_reduced_motion(reduced_before)

	# --- readonly checksums ------------------------------------------------
	var before := _checksums()
	_world._game_seconds = 90.0
	_world._refresh_bus_markers()
	_world._game_seconds = 360.0
	_world._refresh_bus_markers()
	var after := _checksums()
	var readonly_ok: bool = (
		str(before.get("transit", "")) == str(after.get("transit", ""))
		and str(before.get("placements", "")) == str(after.get("placements", ""))
		and str(before.get("economy", "")) == str(after.get("economy", ""))
		and str(before.get("transit", "")) != ""
	)
	_check(readonly_ok, "readonly.checksums")

	# --- EN/DE legend and chip --------------------------------------------
	_world.i18n.set_locale("en")
	_world._refresh_bus_markers()
	var en_legend: String = overlay.legend_text()
	var en_chip: String = _world.bus_markers_chip_label.text
	var en_a11y: String = _world.bus_markers_chip_label.accessibility_name
	var i18n_ok := true
	i18n_ok = _check(
		en_legend.contains("lines") and en_legend.contains("stops") and en_legend.contains("riders"),
		"i18n.en_legend"
	) and i18n_ok
	i18n_ok = _check(en_chip == en_legend, "i18n.en_chip") and i18n_ok
	i18n_ok = _check(
		not en_a11y.is_empty() and en_a11y.length() <= 160 and not en_a11y.contains("!base.ui."),
		"i18n.en_a11y"
	) and i18n_ok
	_world.i18n.set_locale("de")
	_world._refresh_bus_markers()
	var de_legend: String = overlay.legend_text()
	var de_chip: String = _world.bus_markers_chip_label.text
	i18n_ok = _check(
		de_legend != en_legend and not de_legend.contains("!base.ui.")
		and de_legend.contains("Buslinien") and de_legend.contains("Haltestellen")
		and de_legend.contains("Fahrgäste"),
		"i18n.de_legend"
	) and i18n_ok
	i18n_ok = _check(de_chip == de_legend, "i18n.de_chip") and i18n_ok
	_world.i18n.set_locale("en")
	_world._refresh_bus_markers()
	_check(i18n_ok, "i18n.all")

	# --- pad toggle, focusable button, and Ctrl+M chord --------------------
	_world._ensure_focus_owner()
	var focus_before := get_viewport().gui_get_focus_owner()
	var pad_ok := true
	pad_ok = _check(_world._dispatch_gamepad("bus_markers"), "pad.toggle_off") and pad_ok
	pad_ok = _check(not overlay.is_enabled(), "pad.disabled") and pad_ok
	pad_ok = _check(not _world.bus_markers_chip.visible, "pad.chip_hidden") and pad_ok
	pad_ok = _check(overlay.marker_count() == 0, "pad.cleared") and pad_ok
	pad_ok = _check(_world._dispatch_gamepad("bus_markers"), "pad.toggle_on") and pad_ok
	pad_ok = _check(overlay.is_enabled() and overlay.marker_count() == 3, "pad.restored") and pad_ok
	pad_ok = _check(_world.bus_markers_chip.visible, "pad.chip_visible") and pad_ok
	pad_ok = _check(
		Design.button_label(_world.bus_markers_button) == _world.i18n.t("base.ui.bus_markers.active"),
		"pad.button_text"
	) and pad_ok
	# Focusable HUD button toggles the same read-only layer.
	_world.bus_markers_button.grab_focus()
	pad_ok = _check(
		get_viewport().gui_get_focus_owner() == _world.bus_markers_button,
		"pad.button_focus"
	) and pad_ok
	_world.bus_markers_button.pressed.emit()
	pad_ok = _check(
		not overlay.is_enabled()
		and Design.button_label(_world.bus_markers_button) == _world.i18n.t("base.ui.bus_markers.button"),
		"pad.button_toggle_off"
	) and pad_ok
	_world.bus_markers_button.pressed.emit()
	pad_ok = _check(overlay.is_enabled() and overlay.marker_count() == 3, "pad.button_toggle_on") and pad_ok
	_world._ensure_focus_owner()
	focus_before = get_viewport().gui_get_focus_owner()
	_world._smoke_press_key(KEY_M, false, false, true)
	pad_ok = _check(not overlay.is_enabled() and overlay.marker_count() == 0, "pad.chord_off") and pad_ok
	_world._smoke_press_key(KEY_M, false, false, true)
	pad_ok = _check(overlay.is_enabled() and overlay.marker_count() == 3, "pad.chord_on") and pad_ok
	pad_ok = _check(get_viewport().gui_get_focus_owner() == focus_before, "pad.focus_unchanged") and pad_ok
	_check(pad_ok, "pad.all")

	# --- photo mode hides the layer, chip, and button ----------------------
	_world._enter_photo_mode()
	_check(
		not overlay.visible
		and not _world.bus_markers_chip.visible
		and not _world.bus_markers_button.visible,
		"photo.hidden"
	)
	_world._exit_photo_mode()
	_check(
		overlay.visible
		and _world.bus_markers_chip.visible
		and _world.bus_markers_button.visible,
		"photo.restored"
	)

	# --- load clears and hides markers -------------------------------------
	var saved: Dictionary = _world.core.world_save(_world.save_path)
	if not _check(bool(saved.get("ok", false)), "load.save"):
		return _report()
	_check(overlay.marker_count() == 3, "load.before_markers")
	_check(_world._load_world(), "load.loaded")
	_check(not overlay.is_enabled(), "load.disabled")
	_check(overlay.marker_count() == 0, "load.cleared")
	_check(not _world.bus_markers_chip.visible, "load.chip_hidden")
	_check(str(overlay.state().get("state", "")) == "off", "load.state_off")
	# The transit store itself survives the round trip.
	var reloaded_lines: Dictionary = _world.core.transit_lines()
	_check(
		bool(reloaded_lines.get("open", false))
		and (reloaded_lines.get("lines", []) as Array).size() == 1,
		"load.transit_survives"
	)

	_report()


func _signature(overlay) -> String:
	var parts: PackedStringArray = []
	for stop in overlay.stop_markers():
		var pos: Vector3 = stop.get("position", Vector3.ZERO)
		parts.append("s:%d:%d:%.4f:%.4f" % [
			int((stop.get("cell", Vector2i.ZERO) as Vector2i).x),
			int((stop.get("cell", Vector2i.ZERO) as Vector2i).y),
			pos.x, pos.z,
		])
	for rider in overlay.rider_markers():
		var pos: Vector3 = rider.get("position", Vector3.ZERO)
		parts.append("r:%d:%.5f:%.5f:%.5f" % [
			int(rider.get("line_id", -1)), pos.x, pos.y, pos.z,
		])
	return ";".join(parts)


func _checksums() -> Dictionary:
	var transit_state: Dictionary = _world.core.transit_state()
	return {
		"transit": str(transit_state.get("checksum", "")),
		"placements": str(_world.core.world_placement_checksum()),
		"economy": str(_world.core.economy_checksum()),
	}


func _report() -> void:
	if _failures.is_empty():
		print(
			"BUS_MARKERS status=ok checks=%d stops=1 riders=1 stable=1 reduced=1 readonly=1 pad=1 i18n=1"
			% _checks
		)
		print("BUS_MARKERS_SMOKE status=ok")
		get_tree().quit(0)
		return
	push_error("Bus markers smoke failed: " + ", ".join(_failures))
	print("BUS_MARKERS status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	print("BUS_MARKERS_SMOKE status=error")
	get_tree().quit(1)
