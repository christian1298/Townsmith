extends SceneTree

## Headless contract for deterministic one-way direction arrows on the minimap.
##
## A fixture panel is fed fixed bridge-shaped sources, then the real world scene
## is booted in an isolated user dir with committed one-way roads through the
## bridge. It covers:
##   * forward/reverse/vertical one-way segments vs two-way/legacy/dirt segments;
##   * arrow positions and directions (stored start -> end), stable id sort,
##     short-segment skipping, malformed/missing `one_way` values, dense-graph
##     deterministic sampling cap;
##   * exact Off amber plus all five color modes (contrast/distinctness, live
##     recolor with no source reads, exact Off restore);
##   * Base legend One-way entry/swatch, live layer cycling, zoom/pan and map
##     square clipping, hide/photo restore, RTL mirroring/restore;
##   * EN/DE label and bounded copy;
##   * read-only fixture digests and real-world save/checksum preservation.
##
## Prints:
##   MINIMAP_ONEWAY status=ok checks=<n> arrows=1 direction=1 cap=1 missing=1 modes=5 legend=1 photo=1 i18n=1 readonly=1
##   MINIMAP_ONEWAY_SMOKE status=ok

const ColorMode = preload("res://color_mode.gd")
const ContrastAudit = preload("res://contrast_audit.gd")
const MenuSettings = preload("res://menu_settings.gd")
const OverlayPalette = preload("res://overlay_palette.gd")
const WorldI18n = preload("res://world_i18n.gd")
const Minimap = preload("res://minimap.gd")

const SEED := 2026
const A11Y_MAX := 120
const MAP_BG := Color(0.10, 0.13, 0.17)
const DENSE_SEGMENTS := 160

var _checks := 0
var _failures: PackedStringArray = []
var _roads: Dictionary = {}
var _placements: Dictionary = {"open": true, "count": 0, "placements": []}
var _traffic: Dictionary = {}
var _zones: Dictionary = {}
var _calls := {}
var _camera_x := 180.0
var _camera_z := 125.0
var _camera_yaw := 0.0
var _recentre_calls := 0
var _world


func _initialize() -> void:
	await _run()
	if _failures.is_empty():
		print(
			"MINIMAP_ONEWAY status=ok checks=%d arrows=1 direction=1 cap=1 missing=1 modes=5 legend=1 photo=1 i18n=1 readonly=1"
			% _checks
		)
		print("MINIMAP_ONEWAY_SMOKE status=ok")
		quit(0)
		return
	for failure in _failures:
		printerr("MINIMAP_ONEWAY_FAIL %s" % failure)
	print(
		"MINIMAP_ONEWAY status=error checks=%d problem=%s"
		% [_checks, _failures[0]]
	)
	quit(1)


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _color_exact(a: Color, b: Color) -> bool:
	return a.r == b.r and a.g == b.g and a.b == b.b and a.a == b.a


func _color_sig(color: Color) -> String:
	return "%.6f,%.6f,%.6f,%.6f" % [color.r, color.g, color.b, color.a]


func _rgb_distance(a: Color, b: Color) -> float:
	var dr := a.r - b.r
	var dg := a.g - b.g
	var db := a.b - b.b
	return sqrt(dr * dr + dg * dg + db * db)


func _pseudo_len(text: String) -> int:
	return maxi(text.length() + 2, ceili(float(text.length()) * 1.3))


func _near_vec(a: Vector2, b: Vector2, epsilon := 0.001) -> bool:
	return absf(a.x - b.x) <= epsilon and absf(a.y - b.y) <= epsilon


func _point_inside_rect(point: Vector2, rect: Rect2) -> bool:
	return point.x >= rect.position.x - 0.001 \
		and point.x <= rect.end.x + 0.001 \
		and point.y >= rect.position.y - 0.001 \
		and point.y <= rect.end.y + 0.001


func _arrow_sig(arrow: Dictionary) -> String:
	return "%d|%.4f,%.4f|%.4f,%.4f|%s" % [
		int(arrow.get("id", -1)),
		(arrow["center"] as Vector2).x, (arrow["center"] as Vector2).y,
		(arrow["direction"] as Vector2).x, (arrow["direction"] as Vector2).y,
		_color_sig(arrow["color"] as Color),
	]


func _arrows_sig(arrows: Array) -> String:
	var parts: Array[String] = []
	for arrow in arrows:
		parts.append(_arrow_sig(arrow))
	return "\n".join(parts)


func _polygon_sig(points: PackedVector2Array) -> String:
	var parts: Array[String] = []
	for point in points:
		parts.append("%.4f,%.4f" % [point.x, point.y])
	return ";".join(parts)


func _road(id: int, start: Vector2i, end: Vector2i, extra: Dictionary = {}) -> Dictionary:
	var row := {
		"id": id,
		"start": PackedInt32Array([start.x, start.y]),
		"end": PackedInt32Array([end.x, end.y]),
		"width_m": 8,
	}
	for key in extra.keys():
		row[key] = extra[key]
	return row


func _build_fixtures() -> void:
	_roads = {
		"open": true,
		"count": 9,
		"roads": [
			# Forward one-way (dirt default; authoritative boolean drives arrows).
			_road(1, Vector2i(160, 125), Vector2i(210, 125), {"one_way": true}),
			# Reverse one-way: stored start is east, end is west.
			_road(2, Vector2i(200, 140), Vector2i(160, 140), {"one_way": true}),
			# Legacy two-way: missing one_way key.
			_road(3, Vector2i(180, 100), Vector2i(180, 150)),
			# Explicit two-way dirt segment.
			_road(4, Vector2i(150, 110), Vector2i(210, 110), {
				"one_way": false, "tier": "dirt",
			}),
			# Short one-way segment: skipped to avoid clutter.
			_road(5, Vector2i(170, 130), Vector2i(175, 130), {"one_way": true}),
			# Malformed/unknown one_way values: skipped, never invent direction.
			_road(6, Vector2i(150, 145), Vector2i(210, 145), {"one_way": "forward"}),
			_road(7, Vector2i(150, 120), Vector2i(210, 120), {"one_way": 1}),
			_road(8, Vector2i(150, 150), Vector2i(210, 150), {"one_way": null}),
			# Vertical one-way (start -> end is +Z, i.e. panel +Y).
			_road(9, Vector2i(190, 100), Vector2i(190, 150), {"one_way": true}),
		],
	}
	_placements = {"open": true, "count": 0, "placements": []}
	_traffic = {
		"ok": true,
		"flows": 1,
		"routed_flows": 1,
		"edges": 1,
		"road_edges": [{
			"from": PackedInt32Array([160, 125]),
			"to": PackedInt32Array([210, 125]),
			"load": 100, "capacity": 1000,
		}],
	}
	_zones = {
		"ok": true,
		"cell_m": 4.0,
		"count": 1,
		"cells": [{"x": 45, "z": 31, "kind": "residential"}],
		"counts": {"residential": 1, "commercial": 0, "industrial": 0, "park": 0},
	}
	_calls = {"roads": 0, "placements": 0, "traffic": 0, "zones": 0}


func _roads_state() -> Dictionary:
	_calls["roads"] = int(_calls.get("roads", 0)) + 1
	return _roads


func _placements_state(_limit: int = Minimap.MAX_PLACEMENTS) -> Dictionary:
	_calls["placements"] = int(_calls.get("placements", 0)) + 1
	return _placements


func _traffic_state(_cx: float, _cz: float, _radius: float) -> Dictionary:
	_calls["traffic"] = int(_calls.get("traffic", 0)) + 1
	return _traffic


func _zones_state() -> Dictionary:
	_calls["zones"] = int(_calls.get("zones", 0)) + 1
	return _zones


func _camera_state() -> Dictionary:
	return {"x": _camera_x, "z": _camera_z, "yaw_deg": _camera_yaw}


func _recentre_target(_point: Vector2) -> void:
	_recentre_calls += 1


func _digest() -> String:
	return JSON.stringify([_roads, _placements, _traffic, _zones])


func _legend_entry(layout: Dictionary, id: String) -> Dictionary:
	for item in layout.get("entries", []):
		if str(item.get("id", "")) == id:
			return item
	return {}


func _swatch_rect(layout: Dictionary, id: String) -> Rect2:
	for item in layout.get("swatches", []):
		if str(item.get("id", "")) == id:
			return item["rect"] as Rect2
	return Rect2()


func _entry_by_id(entries: Array, id: String) -> Dictionary:
	for entry in entries:
		if str(entry.get("id", "")) == id:
			return entry
	return {}


func _fixture_checks() -> bool:
	var ok := true
	var i18n = WorldI18n.new()
	i18n.set_locale("en")
	_build_fixtures()
	var digest_before := _digest()
	var panel = Minimap.new()
	panel.name = "Minimap"
	panel.size = Vector2(200.0, 200.0)
	root.add_child(panel)
	panel.configure(
		i18n,
		Callable(self, "_roads_state"),
		Callable(self, "_placements_state"),
		Callable(self, "_camera_state"),
		Callable(self, "_recentre_target"),
		Callable(),
		Callable(),
		Callable(self, "_traffic_state"),
		Callable(self, "_zones_state")
	)
	panel.set_open(true)
	await process_frame

	# --- Arrows: forward/reverse/vertical, short/missing/malformed ---------
	var arrows_ok := true
	arrows_ok = _check(panel.layer() == "base", "base.layer") and arrows_ok
	arrows_ok = _check(
		panel.layer_legend_text() == "9 roads · 0 buildings · no construction sites",
		"base.legend_text"
	) and arrows_ok
	var arrows: Array = panel.one_way_arrows()
	var stats: Dictionary = panel.one_way_stats()
	arrows_ok = _check(arrows.size() == 3, "arrows.count") and arrows_ok
	arrows_ok = _check(
		int(stats.get("segments", -1)) == 4
			and int(stats.get("eligible", -1)) == 3
			and int(stats.get("arrows", -1)) == 3
			and int(stats.get("short", -1)) == 1
			and int(stats.get("malformed", -1)) == 3
			and int(stats.get("truncated", -1)) == 0,
		"stats.exact"
	) and arrows_ok
	var base_state: Dictionary = panel.layer_state()
	arrows_ok = _check(
		int(base_state.get("one_way_segments", -1)) == 4
			and int(base_state.get("one_way_arrows", -1)) == 3
			and int(base_state.get("one_way_short", -1)) == 1
			and int(base_state.get("one_way_malformed", -1)) == 3
			and int(base_state.get("one_way_truncated", -1)) == 0,
		"stats.layer_state"
	) and arrows_ok
	var expected_ids: Array = [1, 2, 9]
	for index in expected_ids.size():
		if index >= arrows.size():
			arrows_ok = _check(false, "arrows.missing_%d" % index) and arrows_ok
			continue
		var arrow: Dictionary = arrows[index]
		arrows_ok = _check(
			int(arrow.get("id", -1)) == int(expected_ids[index]), "arrows.id_%d" % index
		) and arrows_ok
		var expected_center := Vector2(0.0, 0.0)
		var expected_dir := Vector2.ZERO
		match int(expected_ids[index]):
			1:
				expected_center = Vector2(185.0, 125.0)
				expected_dir = Vector2(1.0, 0.0)
			2:
				expected_center = Vector2(180.0, 140.0)
				expected_dir = Vector2(-1.0, 0.0)
			9:
				expected_center = Vector2(190.0, 125.0)
				expected_dir = Vector2(0.0, 1.0)
		arrows_ok = _check(
			_near_vec(arrow["center"], expected_center), "arrows.center_%d" % index
		) and arrows_ok
		arrows_ok = _check(
			_near_vec(arrow["direction"], expected_dir), "arrows.direction_%d" % index
		) and arrows_ok
		var panel_center: Vector2 = panel.world_to_panel(expected_center)
		arrows_ok = _check(
			_near_vec(panel.world_to_panel(arrow["center"]), panel_center),
			"arrows.transform_%d" % index
		) and arrows_ok
		var panel_polygon: PackedVector2Array = panel.one_way_arrow_polygon(index)
		arrows_ok = _check(panel_polygon.size() >= 3, "arrows.polygon_%d" % index) and arrows_ok
		var map_rect: Rect2 = panel.map_area()
		for point in panel_polygon:
			arrows_ok = _check(_point_inside_rect(point, map_rect), "arrows.inside_map") and arrows_ok
		var expected_panel_dir: Vector2 = (
			panel.world_to_panel(expected_center + expected_dir) - panel_center
		).normalized()
		var expected_tip: Vector2 = panel_center \
			+ expected_panel_dir * (Minimap.ONE_WAY_ARROW_LEN_PX * 0.5)
		var has_tip := false
		for point in panel_polygon:
			if _near_vec(point, expected_tip, 0.01):
				has_tip = true
		arrows_ok = _check(has_tip, "arrows.tip_direction_%d" % index) and arrows_ok
	arrows_ok = _check(
		panel.one_way_arrow_polygon(-1).is_empty()
			and panel.one_way_arrow_polygon(arrows.size()).is_empty(),
		"arrows.out_of_range"
	) and arrows_ok
	# Malformed/short/two-way ids never produce arrows.
	for arrow in arrows:
		arrows_ok = _check(
			not [3, 4, 5, 6, 7, 8].has(int(arrow["id"])), "arrows.no_skipped_ids"
		) and arrows_ok
	# Arrow layer membership: Base plus Traffic/Zones underlays only.
	arrows_ok = _check(
		panel.layer_has_one_way_arrows("base")
			and panel.layer_has_one_way_arrows("traffic")
			and panel.layer_has_one_way_arrows("zones")
			and not panel.layer_has_one_way_arrows("services")
			and not panel.layer_has_one_way_arrows("districts")
			and not panel.layer_has_one_way_arrows("transit"),
		"arrows.layers"
	) and arrows_ok

	# --- Legend: compact Base One-way entry --------------------------------
	var legend_ok := true
	var one_way_entry := _entry_by_id(panel.legend_entries(), "one_way")
	legend_ok = _check(
		not one_way_entry.is_empty()
			and str(one_way_entry.get("label", "")) == "One-way"
			and str(one_way_entry.get("kind", "")) == "arrow"
			and one_way_entry.get("palette_keys", []) == ["one_way"],
		"legend.entry"
	) and legend_ok
	legend_ok = _check(
		_color_exact(one_way_entry.get("color", Color.BLACK) as Color, Minimap.ONE_WAY_COLOR),
		"legend.color"
	) and legend_ok
	var legend_layout: Dictionary = panel.legend_layout()
	legend_ok = _check(
		int(legend_layout.get("rows", 0)) <= 2
			and int(legend_layout.get("font_size", 0)) >= 6,
		"legend.compact"
	) and legend_ok
	var legend_rect: Rect2 = panel.legend_rect()
	var one_way_swatch := _swatch_rect(legend_layout, "one_way")
	legend_ok = _check(
		one_way_swatch.size.x > 0.0 and one_way_swatch.size.y > 0.0
			and legend_rect.encloses(one_way_swatch),
		"legend.swatch_geometry"
	) and legend_ok
	legend_ok = _check(
		panel.legend_text().contains("One-way")
			and panel.legend_text().contains("Road")
			and panel.legend_text().contains("Home")
			and panel.legend_text().contains("Work")
			and panel.legend_text().contains("Civic"),
		"legend.text"
	) and legend_ok

	# --- Colors: exact Off amber + all five modes live ---------------------
	var modes_ok := true
	var off_palette := OverlayPalette.minimap("off")
	var off_color: Color = off_palette["one_way"] as Color
	modes_ok = _check(
		_color_exact(off_color, Minimap.ONE_WAY_COLOR)
			and _color_exact(off_color, Color(1.0, 0.78, 0.20, 0.90)),
		"modes.off_exact"
	) and modes_ok
	var baseline_arrows_sig := _arrows_sig(arrows)
	var baseline_legend_color: Color = one_way_entry.get("color", Color.BLACK) as Color
	var calls_before_modes := int(_calls.get("roads", 0))
	var mode_sigs := {}
	for mode in ColorMode.MODES:
		panel.set_palette_mode(mode)
		var palette := OverlayPalette.minimap(mode)
		var expected_color: Color = palette["one_way"] as Color
		var current_arrows: Array = panel.one_way_arrows()
		var arrows_exact := current_arrows.size() == 3
		for arrow in current_arrows:
			arrows_exact = arrows_exact and _color_exact(
				arrow["color"] as Color, expected_color
			)
		var current_entry := _entry_by_id(panel.legend_entries(), "one_way")
		var contrast := ContrastAudit.ratio(expected_color, MAP_BG)
		modes_ok = _check(
			panel.palette_mode() == mode, "modes.%s.active" % mode
		) and modes_ok
		modes_ok = _check(
			int(_calls.get("roads", 0)) == calls_before_modes, "modes.%s.no_reads" % mode
		) and modes_ok
		modes_ok = _check(
			arrows_exact and _color_exact(
				current_entry.get("color", Color.BLACK) as Color, expected_color
			),
			"modes.%s.exact" % mode
		) and modes_ok
		modes_ok = _check(
			_color_exact(
				_color_of_swatch(panel.legend_swatches(), "one_way"), expected_color
			),
			"modes.%s.swatch" % mode
		) and modes_ok
		modes_ok = _check(
			contrast >= 3.0
				and _rgb_distance(expected_color, palette["road"] as Color) >= 0.20
				and is_equal_approx(expected_color.a, 0.90),
			"modes.%s.readable" % mode
		) and modes_ok
		var sig := _color_sig(expected_color)
		mode_sigs[sig] = true
	modes_ok = _check(mode_sigs.size() == 5, "modes.five_distinct") and modes_ok
	panel.set_palette_mode("off")
	modes_ok = _check(
		int(_calls.get("roads", 0)) == calls_before_modes
			and _arrows_sig(panel.one_way_arrows()) == baseline_arrows_sig
			and _color_exact(
				_entry_by_id(panel.legend_entries(), "one_way").get("color", Color.BLACK) as Color,
				baseline_legend_color
			),
		"modes.off_restore"
	) and modes_ok

	# --- Dense graph: deterministic stable sort + sample cap ---------------
	var cap_ok := true
	var dense_rows: Array = []
	for id in range(DENSE_SEGMENTS, 0, -1):
		var row := int((id - 1) / 16)
		var col := (id - 1) % 16
		var sx := 100 + col * 14
		var sz := 100 + row * 14
		dense_rows.append(_road(
			id, Vector2i(sx, sz), Vector2i(sx + 12, sz), {"one_way": true}
		))
	_roads = {"open": true, "count": dense_rows.size(), "roads": dense_rows}
	panel.refresh()
	var dense_stats: Dictionary = panel.one_way_stats()
	var dense_arrows: Array = panel.one_way_arrows()
	cap_ok = _check(
		dense_arrows.size() == Minimap.MAX_ONEWAY_ARROWS, "cap.drawn"
	) and cap_ok
	cap_ok = _check(
		int(dense_stats.get("segments", -1)) == DENSE_SEGMENTS
			and int(dense_stats.get("eligible", -1)) == DENSE_SEGMENTS
			and int(dense_stats.get("arrows", -1)) == Minimap.MAX_ONEWAY_ARROWS
			and int(dense_stats.get("short", -1)) == 0
			and int(dense_stats.get("malformed", -1)) == 0
			and int(dense_stats.get("truncated", -1))
				== DENSE_SEGMENTS - Minimap.MAX_ONEWAY_ARROWS,
		"cap.stats"
	) and cap_ok
	var expected_sampled: Array = []
	for index in Minimap.MAX_ONEWAY_ARROWS:
		expected_sampled.append(
			int(floor(float(index) * float(DENSE_SEGMENTS) / float(Minimap.MAX_ONEWAY_ARROWS))) + 1
		)
	var sampled_ids: Array = []
	for arrow in dense_arrows:
		sampled_ids.append(int(arrow["id"]))
	cap_ok = _check(sampled_ids == expected_sampled, "cap.sample_rule") and cap_ok
	cap_ok = _check(
		int(panel.layer_state().get("one_way_arrows", -1)) == Minimap.MAX_ONEWAY_ARROWS
			and int(panel.layer_state().get("one_way_truncated", -1))
				== DENSE_SEGMENTS - Minimap.MAX_ONEWAY_ARROWS,
		"cap.state"
	) and cap_ok
	var dense_sig := _arrows_sig(dense_arrows)
	panel.refresh()
	cap_ok = _check(_arrows_sig(panel.one_way_arrows()) == dense_sig, "cap.deterministic") and cap_ok

	# Empty road payload: zero arrows, no crash, honest empty legend.
	_roads = {"open": true, "count": 0, "roads": []}
	panel.refresh()
	cap_ok = _check(
		panel.one_way_arrows().is_empty()
			and int(panel.one_way_stats().get("arrows", -1)) == 0
			and panel.legend_status() == "empty",
		"missing.empty_roads"
	) and cap_ok

	# Restore the fixed fixture before view/layer/RTL checks.
	_build_fixtures()
	panel.set_palette_mode("off")
	panel.set_layer("base")
	panel.reset_view()
	panel.refresh()

	# --- Zoom / pan / map-square clipping ----------------------------------
	var view_ok := true
	var map_rect: Rect2 = panel.map_area()
	var arrow0_center: Vector2 = panel.one_way_arrows()[0]["center"]
	var base_center_panel: Vector2 = panel.world_to_panel(arrow0_center)
	var base_polygon: PackedVector2Array = panel.one_way_arrow_polygon(0)
	view_ok = _check(base_polygon.size() >= 3, "view.base_polygon") and view_ok
	panel.set_zoom(2.0)
	var zoom_center_panel: Vector2 = panel.world_to_panel(arrow0_center)
	var zoom_polygon: PackedVector2Array = panel.one_way_arrow_polygon(0)
	view_ok = _check(
		not _near_vec(zoom_center_panel, base_center_panel)
			and zoom_polygon.size() >= 3
			and _polygon_sig(zoom_polygon) != _polygon_sig(base_polygon),
		"view.zoom"
	) and view_ok
	for point in zoom_polygon:
		view_ok = _check(_point_inside_rect(point, map_rect), "view.zoom_clip") and view_ok
	panel.pan_by_pixels(Vector2(24.0, -12.0))
	var pan_center_panel: Vector2 = panel.world_to_panel(arrow0_center)
	var pan_polygon: PackedVector2Array = panel.one_way_arrow_polygon(0)
	view_ok = _check(
		not _near_vec(pan_center_panel, zoom_center_panel)
			and pan_polygon.size() >= 3
			and _polygon_sig(pan_polygon) != _polygon_sig(zoom_polygon),
		"view.pan"
	) and view_ok
	for point in pan_polygon:
		view_ok = _check(_point_inside_rect(point, map_rect), "view.pan_clip") and view_ok
	panel.reset_view()
	panel.set_zoom(Minimap.MAX_ZOOM)
	panel.pan_by_pixels(Vector2(40000.0, 40000.0))
	view_ok = _check(panel.one_way_arrow_polygon(0).is_empty(), "view.pan_offscreen") and view_ok
	panel.reset_view()
	view_ok = _check(
		_polygon_sig(panel.one_way_arrow_polygon(0)) == _polygon_sig(base_polygon),
		"view.reset"
	) and view_ok

	# --- Layers, hide/photo, RTL -------------------------------------------
	var live_ok := true
	var arrows_before_hide: Array = panel.one_way_arrows()
	var stats_before_hide: Dictionary = panel.one_way_stats()
	panel.set_open(false)
	live_ok = _check(
		not panel.visible
			and panel.one_way_arrows() == arrows_before_hide
			and panel.one_way_stats() == stats_before_hide,
		"photo.hidden_cache"
	) and live_ok
	panel.set_open(true)
	live_ok = _check(
		panel.visible
			and panel.one_way_arrows() == arrows_before_hide
			and panel.one_way_stats() == stats_before_hide,
		"photo.shown_cache"
	) and live_ok
	panel.set_layer("base")
	var seq: Array = []
	for _i in 7:
		seq.append(panel.cycle_layer())
	live_ok = _check(
		seq == ["services", "traffic", "zones", "districts", "transit", "events", "base"],
		"layers.cycle"
	) and live_ok
	live_ok = _check(
		panel.layer() == "base"
			and panel.one_way_arrows() == arrows_before_hide
			and panel.one_way_stats() == stats_before_hide,
		"layers.arrows_preserved"
	) and live_ok
	panel.set_layer("traffic")
	live_ok = _check(
		panel.layer() == "traffic" and panel.layer_has_one_way_arrows()
			and panel.one_way_arrows().size() == 3,
		"layers.traffic_arrows"
	) and live_ok
	panel.set_layer("zones")
	live_ok = _check(
		panel.layer() == "zones" and panel.layer_has_one_way_arrows()
			and panel.one_way_arrows().size() == 3,
		"layers.zones_arrows"
	) and live_ok
	panel.set_layer("base")
	await process_frame
	var ltr_layout: Dictionary = panel.legend_layout()
	var ltr_swatch_rect := _swatch_rect(ltr_layout, "one_way")
	var ltr_arrow_poly := _polygon_sig(panel.one_way_arrow_polygon(0))
	var ltr_sig := JSON.stringify(ltr_layout)
	panel.layout_direction = Control.LAYOUT_DIRECTION_RTL
	await process_frame
	var rtl_layout: Dictionary = panel.legend_layout()
	var rtl_swatch_rect := _swatch_rect(rtl_layout, "one_way")
	var rtl_rect: Rect2 = panel.legend_rect()
	var expected_rtl_x := 2.0 * rtl_rect.position.x + rtl_rect.size.x \
		- ltr_swatch_rect.position.x - ltr_swatch_rect.size.x
	live_ok = _check(
		bool(rtl_layout.get("rtl", false))
			and rtl_swatch_rect.size == ltr_swatch_rect.size
			and absf(rtl_swatch_rect.position.x - expected_rtl_x) <= 0.01
			and _polygon_sig(panel.one_way_arrow_polygon(0)) == ltr_arrow_poly
			and _color_exact(
				_color_of_swatch(panel.legend_swatches(), "one_way"),
				Minimap.ONE_WAY_COLOR
			),
		"rtl.mirror_and_arrows"
	) and live_ok
	panel.layout_direction = Control.LAYOUT_DIRECTION_LTR
	await process_frame
	live_ok = _check(
		not bool(panel.legend_layout().get("rtl", false))
			and JSON.stringify(panel.legend_layout()) == ltr_sig,
		"rtl.restore"
	) and live_ok

	# --- EN/DE copy ---------------------------------------------------------
	var i18n_ok := true
	var en_label: String = i18n.t("base.ui.minimap.legend.one_way")
	var en_a11y: String = panel.legend_a11y_text()
	i18n.set_locale("de")
	var de_label: String = i18n.t("base.ui.minimap.legend.one_way")
	var de_a11y: String = panel.legend_a11y_text()
	var de_entry := _entry_by_id(panel.legend_entries(), "one_way")
	i18n_ok = _check(
		en_label == "One-way" and de_label != en_label and de_label != ""
			and not en_label.contains("!base.ui.") and not de_label.contains("!base.ui."),
		"i18n.label"
	) and i18n_ok
	i18n_ok = _check(
		str(de_entry.get("label", "")) == de_label,
		"i18n.live_legend"
	) and i18n_ok
	i18n_ok = _check(
		_pseudo_len(en_label) <= A11Y_MAX and _pseudo_len(de_label) <= A11Y_MAX
			and _pseudo_len(en_a11y) <= A11Y_MAX and _pseudo_len(de_a11y) <= A11Y_MAX
			and not de_a11y.contains("!base.ui."),
		"i18n.bounded"
	) and i18n_ok
	i18n_ok = _check(
		int(panel.legend_layout().get("rows", 0)) <= 2
			and int(panel.legend_layout().get("font_size", 0)) >= 6,
		"i18n.de_legend_compact"
	) and i18n_ok
	i18n.set_locale("en")
	i18n_ok = _check(
		str(_entry_by_id(panel.legend_entries(), "one_way").get("label", "")) == en_label,
		"i18n.restore_en"
	) and i18n_ok

	# Read-only fixture digest and no per-mode/view source reads.
	ok = ok and arrows_ok and legend_ok and modes_ok and cap_ok \
		and view_ok and live_ok and i18n_ok
	ok = _check(_digest() == digest_before, "readonly.fixture_digest") and ok
	panel.set_open(false)
	panel.queue_free()
	await process_frame
	return ok


func _color_of_swatch(swatches: Array, id: String) -> Color:
	for swatch in swatches:
		if str(swatch.get("id", "")) == id:
			return swatch["color"] as Color
	return Color.BLACK


func _checksums() -> Dictionary:
	var core = _world.core
	return {
		"placements": str(core.world_placement_checksum()),
		"roads": str(core.road_checksum()),
		"construction": str(core.construction_checksum()),
		"population": str(core.population_checksum()),
		"services": str(core.services_checksum()),
		"utilities": str(core.utilities_checksum()),
		"zones": str(core.zone_state(SEED).get("checksum", "")),
		"economy": str(core.economy_checksum()),
		"settlements": str(core.settlement_checksum()),
		"settlement_state": str(core.settlements().get("checksum", "")),
		"policies": str(core.district_policies_state(SEED).get("checksum", "")),
		"transit_state": str(core.transit_state().get("checksum", "")),
		"transit_lines": str(core.transit_lines().get("checksum", "")),
	}


func _world_checks() -> bool:
	var ok := true
	MenuSettings.apply_color_mode("off")
	_world = load("res://world_placement.tscn").instantiate()
	root.add_child(_world)
	current_scene = _world
	await process_frame
	await process_frame
	await process_frame
	if not _check(_world != null and _world.core != null, "world.boot"):
		return false
	_world.set_process(false)
	_world.time_paused = true
	_world._autosave_allowed = false
	_world._autosave_enabled = false
	_world._autosave_interval = 0.0
	_world.i18n.set_locale("en")
	var added: Dictionary = _world.core.road_add_one_way(SEED, 180, 125, 200, 125, 8)
	ok = _check(bool(added.get("ok", false)), "world.road_add_one_way") and ok
	var roads_state: Dictionary = _world.core.roads()
	var road_rows: Array = roads_state.get("roads", [])
	ok = _check(
		road_rows.size() == 1
			and bool(road_rows[0].get("one_way", false)),
		"world.one_way_payload"
	) and ok
	var start_cell: PackedInt32Array = road_rows[0].get("start", PackedInt32Array())
	var end_cell: PackedInt32Array = road_rows[0].get("end", PackedInt32Array())
	var minimap = _world.minimap
	ok = _check(minimap != null, "world.minimap") and ok
	if minimap == null:
		return false
	minimap.set_open(true)
	minimap.set_layer("base")
	minimap.set_palette_mode("off")
	minimap.refresh()
	await process_frame
	var world_arrows: Array = minimap.one_way_arrows()
	ok = _check(world_arrows.size() == 1, "world.arrow_count") and ok
	if world_arrows.size() == 1:
		var arrow: Dictionary = world_arrows[0]
		var expected_dir := Vector2(
			float(end_cell[0] - start_cell[0]), float(end_cell[1] - start_cell[1])
		).normalized()
		ok = _check(
			_near_vec(arrow["center"], Vector2(190.0, 125.0))
				and _near_vec(arrow["direction"], expected_dir)
				and _color_exact(arrow["color"] as Color, Minimap.ONE_WAY_COLOR),
			"world.arrow_direction_color"
		) and ok
	ok = _check(
		str(_entry_by_id(minimap.legend_entries(), "one_way").get("label", "")) == "One-way",
		"world.legend_one_way"
	) and ok
	var baseline_checksums := _checksums()
	var baseline_arrow_sig := _arrows_sig(world_arrows)
	var save_path := str(_world.save_path)
	var save_existed := save_path != "" and FileAccess.file_exists(save_path)
	var save_text := FileAccess.get_file_as_string(save_path) if save_existed else ""

	# Live mode sync recolors cached arrows with no checksum/save change.
	for mode in ColorMode.MODES:
		if mode == "off":
			continue
		MenuSettings.apply_color_mode(mode)
		ok = _check(
			_world._sync_overlay_palette_mode()
				and str(minimap.palette_mode()) == mode,
			"world.%s.sync" % mode
		) and ok
		var expected: Color = OverlayPalette.minimap(mode)["one_way"]
		var current: Array = minimap.one_way_arrows()
		ok = _check(
			current.size() == 1
				and _color_exact(current[0]["color"] as Color, expected)
				and minimap.layer() == "base",
			"world.%s.arrow_color" % mode
		) and ok
		ok = _check(_checksums() == baseline_checksums, "world.%s.readonly" % mode) and ok
		ok = _check(
			save_path == "" or not FileAccess.file_exists(save_path)
				or FileAccess.get_file_as_string(save_path) == save_text,
			"world.%s.save_unchanged" % mode
		) and ok
	MenuSettings.apply_color_mode("off")
	_world._sync_overlay_palette_mode()
	ok = _check(
		str(minimap.palette_mode()) == "off"
			and _arrows_sig(minimap.one_way_arrows()) == baseline_arrow_sig
			and _checksums() == baseline_checksums,
		"world.off_restore"
	) and ok

	# Zoom/pan, photo hide/restore, and RTL keep arrows and read-only state.
	minimap.set_zoom(2.0)
	minimap.pan_by_pixels(Vector2(18.0, -10.0))
	var polygon: PackedVector2Array = minimap.one_way_arrow_polygon(0)
	var map_rect: Rect2 = minimap.map_area()
	var inside := polygon.size() >= 3
	for point in polygon:
		inside = inside and _point_inside_rect(point, map_rect)
	ok = _check(inside, "world.zoom_pan_clip") and ok
	minimap.reset_view()
	var photo_sig := _arrows_sig(minimap.one_way_arrows())
	ok = _check(
		_world._enter_photo_mode() and _world.photo_mode.is_active()
			and not minimap.visible,
		"world.photo_enter"
	) and ok
	ok = _check(
		_arrows_sig(minimap.one_way_arrows()) == photo_sig
			and _checksums() == baseline_checksums,
		"world.photo_hidden_cache"
	) and ok
	MenuSettings.apply_color_mode("protanopia")
	_world._sync_overlay_palette_mode()
	ok = _check(
		not minimap.visible and str(minimap.palette_mode()) == "protanopia"
			and _checksums() == baseline_checksums,
		"world.photo_mode_switch"
	) and ok
	ok = _check(
		_world._exit_photo_mode() and not _world.photo_mode.is_active()
			and minimap.visible and minimap.layer() == "base"
			and str(minimap.palette_mode()) == "protanopia"
			and _arrows_sig(minimap.one_way_arrows()) != photo_sig,
		"world.photo_restored"
	) and ok
	ok = _check(_checksums() == baseline_checksums, "world.photo_readonly") and ok
	MenuSettings.apply_color_mode("off")
	_world._sync_overlay_palette_mode()
	ok = _check(
		_arrows_sig(minimap.one_way_arrows()) == baseline_arrow_sig
			and _checksums() == baseline_checksums,
		"world.photo_off_exact"
	) and ok
	minimap.layout_direction = Control.LAYOUT_DIRECTION_RTL
	await process_frame
	ok = _check(
		bool(minimap.legend_layout().get("rtl", false))
			and _arrows_sig(minimap.one_way_arrows()) == baseline_arrow_sig
			and _checksums() == baseline_checksums,
		"world.rtl_arrows_kept"
	) and ok
	minimap.layout_direction = Control.LAYOUT_DIRECTION_LTR
	await process_frame

	# Final bridge/save read-only proof.
	var final_roads: Dictionary = _world.core.roads()
	var final_rows: Array = final_roads.get("roads", [])
	ok = _check(
		final_rows.size() == 1
			and bool(final_rows[0].get("one_way", false))
			and final_rows[0].get("start", PackedInt32Array()) == start_cell
			and final_rows[0].get("end", PackedInt32Array()) == end_cell,
		"world.bridge_unchanged"
	) and ok
	ok = _check(_checksums() == baseline_checksums, "world.final_readonly") and ok
	ok = _check(
		save_path == "" or FileAccess.file_exists(save_path) == save_existed,
		"world.final_save_state"
	) and ok
	ok = _check(
		save_path == "" or not save_existed
			or FileAccess.get_file_as_string(save_path) == save_text,
		"world.final_save_bytes"
	) and ok
	minimap.set_open(false)
	_world.queue_free()
	await process_frame
	return ok


func _run() -> void:
	MenuSettings.apply_reduced_motion(true)
	var fixture_ok = await _fixture_checks()
	var world_ok = await _world_checks()
	MenuSettings.apply_color_mode("off")
	_check(fixture_ok, "fixture_aggregate")
	_check(world_ok, "world_aggregate")
