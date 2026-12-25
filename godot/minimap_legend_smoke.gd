extends SceneTree

## Headless contract for the compact per-layer minimap legend/key.
##
## A fixture panel is driven with fixed bridge-shaped sources, then the real
## world scene is booted in an isolated user dir. It covers:
##   * all seven layers (Base, Services, Traffic, Zones, Districts, Transit,
##     Events) and
##     all five color modes with exact legend palette equality (Off exact
##     literals/alpha restore included);
##   * live layer/mode/locale switches without source re-reads;
##   * mocked rendered markers compared against the legend swatches;
##   * honest empty/unavailable rows (`—` + localized reason, no swatch or
##     fabricated count);
##   * geometry/no-overlap, map interaction, zoom/pan, toggle, photo mode,
##     RTL mirroring/restore, bounded accessibility, and read-only checksums.

const ColorMode = preload("res://color_mode.gd")
const MenuSettings = preload("res://menu_settings.gd")
const OverlayPalette = preload("res://overlay_palette.gd")
const WorldI18n = preload("res://world_i18n.gd")
const Minimap = preload("res://minimap.gd")
const MinimapLegend = preload("res://minimap_legend.gd")
const BusLines = preload("res://bus_lines.gd")

const SEED := 2026
const A11Y_MAX := 120
const LAYER_IDS := {
	"base": ["road", "one_way", "home", "work", "civic", "construction"],
	"services": [
		"water", "power", "school", "clinic", "fire", "police",
		"served", "unserved", "none",
	],
	"traffic": ["network", "traffic_low", "traffic_mid", "traffic_high", "traffic_over"],
	"zones": ["residential", "commercial", "industrial", "park"],
	"districts": ["district", "settlement"],
	"transit": ["lines", "stops"],
	"events": ["event_active", "event_upcoming"],
}

var _checks := 0
var _failures: PackedStringArray = []
var _calls := {}
var _roads: Dictionary = {}
var _placements: Dictionary = {}
var _services: Dictionary = {}
var _utilities: Dictionary = {}
var _traffic: Dictionary = {}
var _zones: Dictionary = {}
var _districts: Dictionary = {}
var _transit: Dictionary = {}
var _events: Dictionary = {}
var _camera_x := 180.0
var _camera_z := 130.0
var _camera_yaw := 35.0
var _recentre_calls := 0
var _world


func _initialize() -> void:
	await _run()
	if _failures.is_empty():
		print(
			"MINIMAP_LEGEND status=ok checks=%d layers=7 modes=5 off=1 live=1 colors=1 empty=1 photo=1 i18n=1 readonly=1"
			% _checks
		)
		quit(0)
		return
	for failure in _failures:
		printerr("MINIMAP_LEGEND_FAIL %s" % failure)
	print(
		"MINIMAP_LEGEND status=error checks=%d problem=%s"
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


func _colors_exact(actual: Array, expected: Array) -> bool:
	if actual.size() != expected.size():
		return false
	for i in actual.size():
		if not _color_exact(actual[i] as Color, expected[i] as Color):
			return false
	return true


func _pseudo_len(text: String) -> int:
	return maxi(text.length() + 2, ceili(float(text.length()) * 1.3))


func _overlaps(a: Rect2, b: Rect2) -> bool:
	return a.intersection(b).get_area() > 0.0001


func _build_fixtures() -> void:
	_roads = {
		"open": true,
		"count": 2,
		"roads": [
			{
				"id": 1,
				"start": PackedInt32Array([160, 125]),
				"end": PackedInt32Array([210, 125]),
				"width_m": 8,
			},
			{
				"id": 2,
				"start": PackedInt32Array([180, 100]),
				"end": PackedInt32Array([180, 150]),
				"width_m": 8,
			},
		],
	}
	_placements = {
		"open": true,
		"count": 4,
		"placements": [
			_placement(1, Vector3(170.0, 40.0, 130.0), 6.0, 5.0, 6, 0),
			_placement(2, Vector3(300.0, 40.0, 130.0), 6.0, 5.0, 4, 0),
			_placement(3, Vector3(190.0, 40.0, 120.0), 8.0, 6.0, 0, 12),
			_placement(4, Vector3(200.0, 40.0, 140.0), 10.0, 8.0, 0, 0),
		],
	}
	_utilities = {
		"ok": true,
		"open": true,
		"sites": [
			{
				"placement_id": 11, "kind": "water", "center_x": 170.0,
				"center_z": 130.0, "radius_m": 40.0, "build_days_remaining": 0.0,
			},
			{
				"placement_id": 12, "kind": "power", "center_x": 170.0,
				"center_z": 130.0, "radius_m": 40.0, "build_days_remaining": 0.0,
			},
		],
	}
	_services = {
		"ok": true,
		"open": true,
		"sites": [
			{
				"placement_id": 14, "kind": "school", "center_x": 170.0,
				"center_z": 130.0, "radius_m": 40.0, "build_days_remaining": 0.0,
			},
		],
	}
	_traffic = {
		"ok": true,
		"flows": 3,
		"routed_flows": 3,
		"edges": 3,
		"road_edges": [
			{
				"from": PackedInt32Array([170, 125]),
				"to": PackedInt32Array([210, 125]),
				"load": 200, "capacity": 1000, "factor": 1.2,
			},
			{
				"from": PackedInt32Array([180, 100]),
				"to": PackedInt32Array([180, 150]),
				"load": 800, "capacity": 1000, "factor": 1.8,
			},
			{
				"from": PackedInt32Array([160, 140]),
				"to": PackedInt32Array([200, 140]),
				"load": 1500, "capacity": 1000, "factor": 2.5,
			},
		],
	}
	_zones = {
		"ok": true,
		"cell_m": 4.0,
		"count": 4,
		"cells": [
			{"x": 42, "z": 31, "kind": "residential"},
			{"x": 43, "z": 31, "kind": "commercial"},
			{"x": 42, "z": 32, "kind": "industrial"},
			{"x": 44, "z": 32, "kind": "park"},
		],
		"counts": {
			"residential": 1, "commercial": 1, "industrial": 1, "park": 1,
		},
	}
	_districts = {
		"ok": true,
		"districts_count": 2,
		"settlements_count": 2,
		"policies": [
			{
				"id": 1, "name": "Market", "center": PackedFloat32Array([185.0, 130.0]),
				"radius_m": 36.0,
			},
			{
				"id": 2, "name": "North", "center": PackedFloat32Array([169.0, 125.0]),
				"radius_m": 48.0,
			},
		],
		"settlements": [
			{
				"id": 1, "name": "Old Town",
				"center": PackedFloat32Array([169.0, 125.0]), "radius_m": 64.0,
			},
			{
				"id": 2, "name": "Harbour",
				"center": PackedFloat32Array([190.0, 135.0]), "radius_m": 58.0,
			},
		],
	}
	_transit = {
		"ok": true,
		"open": true,
		"count": 2,
		"riders": 14,
		"lines": [
			{
				"id": 2,
				"stops": PackedInt32Array([190, 125, 200, 125, 210, 130]),
				"capacity": 40, "headway_s": 600, "fare": 2.0, "checksum": "b",
			},
			{
				"id": 1,
				"stops": PackedInt32Array([170, 125, 180, 125]),
				"capacity": 40, "headway_s": 600, "fare": 2.0, "checksum": "a",
			},
		],
	}
	_events = {
		"ok": true,
		"open": true,
		"day": 3,
		"active": [
			{"id": 1, "kind": "market", "x": 170.0, "z": 125.0, "start_day": 1, "end_day": 4},
		],
		"upcoming": [
			{"id": 2, "kind": "festival", "cell": [190.0, 125.0], "start_day": 5, "end_day": 7},
		],
	}
	_calls = {
		"roads": 0, "placements": 0, "services": 0, "utilities": 0,
		"traffic": 0, "zones": 0, "districts": 0, "transit": 0, "events": 0,
		"camera": 0,
	}


func _placement(
	id: int, center: Vector3, width: float, depth: float, residents: int, jobs: int
) -> Dictionary:
	return {
		"id": id,
		"center": PackedFloat32Array([center.x, center.y, center.z]),
		"footprint": PackedFloat32Array([width, depth]),
		"resident_capacity": residents,
		"job_slots": jobs,
	}


func _roads_state() -> Dictionary:
	_calls["roads"] = int(_calls.get("roads", 0)) + 1
	return _roads


func _placements_state(_limit: int = Minimap.MAX_PLACEMENTS) -> Dictionary:
	_calls["placements"] = int(_calls.get("placements", 0)) + 1
	return _placements


func _services_state() -> Dictionary:
	_calls["services"] = int(_calls.get("services", 0)) + 1
	return _services


func _utilities_state() -> Dictionary:
	_calls["utilities"] = int(_calls.get("utilities", 0)) + 1
	return _utilities


func _traffic_state(_cx: float, _cz: float, _radius: float) -> Dictionary:
	_calls["traffic"] = int(_calls.get("traffic", 0)) + 1
	return _traffic


func _zones_state() -> Dictionary:
	_calls["zones"] = int(_calls.get("zones", 0)) + 1
	return _zones


func _districts_state() -> Dictionary:
	_calls["districts"] = int(_calls.get("districts", 0)) + 1
	return _districts


func _transit_state() -> Dictionary:
	_calls["transit"] = int(_calls.get("transit", 0)) + 1
	return _transit


func _events_state() -> Dictionary:
	_calls["events"] = int(_calls.get("events", 0)) + 1
	return _events


func _zero_state() -> Dictionary:
	return {"ok": false, "open": false}


func _camera_state() -> Dictionary:
	_calls["camera"] = int(_calls.get("camera", 0)) + 1
	return {"x": _camera_x, "z": _camera_z, "yaw_deg": _camera_yaw}


func _recentre_target(_point: Vector2) -> void:
	_recentre_calls += 1


func _calls_sig() -> String:
	var keys: Array = _calls.keys()
	keys.sort()
	return JSON.stringify(_calls)


func _digest() -> String:
	return JSON.stringify([
		_roads, _placements, _services, _utilities, _traffic, _zones,
		_districts, _transit, _events,
	])


func _entry(panel, id: String) -> Dictionary:
	for entry in panel.legend_entries():
		if str(entry.get("id", "")) == id:
			return entry
	return {}


func _entry_colors(panel, id: String) -> Array:
	var entry := _entry(panel, id)
	var out: Array = []
	for color in entry.get("colors", []):
		out.append(color as Color)
	return out


func _swatches_for(panel, id: String) -> Array:
	var out: Array = []
	for swatch in panel.legend_swatches():
		if str(swatch.get("id", "")) == id:
			out.append(swatch)
	return out


func _swatch_colors(panel, id: String) -> Array:
	var out: Array = []
	for swatch in _swatches_for(panel, id):
		out.append(swatch["color"] as Color)
	return out


func _legend_signature(panel) -> String:
	return JSON.stringify({
		"status": panel.legend_status(),
		"text": panel.legend_text(),
		"a11y": panel.legend_a11y_text(),
		"entries": panel.legend_entries(),
		"layout": panel.legend_layout(),
	})


func _color_signature(panel) -> String:
	var parts: Array[String] = []
	for swatch in panel.legend_swatches():
		parts.append("%s:%s:%s" % [
			str(swatch.get("id", "")),
			_color_sig(swatch["color"] as Color),
			_color_sig(swatch["outline"] as Color)
				if swatch.get("outline", null) != null else "-",
		])
	return "|".join(parts)


func _off_first_color(layer: String) -> Color:
	match layer:
		"base":
			return Minimap.ROAD_COLOR
		"services":
			return Minimap.SITE_COLORS["water"] as Color
		"traffic":
			return Minimap.ROAD_CONTEXT_COLOR
		"zones":
			return Minimap.ZONE_COLORS["residential"] as Color
		"districts":
			return Minimap.DISTRICT_FILLS[0] as Color
		"events":
			return Minimap.EVENT_ACTIVE_COLOR
		_:
			return BusLines.LINE_PALETTE[0] as Color


func _expected_traffic_color(ratio: float, palette: Dictionary) -> Color:
	if ratio > 1.0:
		return palette["traffic_over"]
	var stops: Array = palette["traffic_stops"]
	if stops.is_empty():
		return Color.WHITE
	var value := clampf(ratio, 0.0, 1.0)
	var last := stops.size() - 1
	var scaled := value * float(last)
	var index := clampi(floori(scaled), 0, maxi(last - 1, 0))
	if last == 0:
		return stops[0]
	return (stops[index] as Color).lerp(
		stops[index + 1] as Color, scaled - float(index)
	)


func _geometry_ok(panel, label: String) -> bool:
	var ok := true
	var legend_rect: Rect2 = panel.legend_rect()
	var map: Rect2 = panel.map_area()
	var bounds := Rect2(Vector2.ZERO, panel.size)
	ok = _check(bounds.encloses(legend_rect), label + ".inside_panel") and ok
	ok = _check(legend_rect.size.x > 0.0 and legend_rect.size.y > 0.0,
		label + ".nonempty_rect") and ok
	ok = _check(not _overlaps(legend_rect, map), label + ".clear_map") and ok
	var layer_button: Button = panel.layer_button()
	var button_rect := Rect2(layer_button.position, layer_button.size)
	ok = _check(not _overlaps(legend_rect, button_rect),
		label + ".clear_layer_button") and ok
	var hint_rect := Rect2(
		Vector2(panel.PADDING, panel.size.y - panel.FOOTER_H - panel.HINT_H - 2.0),
		Vector2(panel.size.x - panel.PADDING * 2.0, panel.HINT_H)
	)
	var counts_rect := Rect2(
		Vector2(panel.PADDING, panel.size.y - panel.FOOTER_H - 2.0),
		Vector2(panel.size.x - panel.PADDING * 2.0, panel.FOOTER_H)
	)
	ok = _check(not _overlaps(legend_rect, hint_rect), label + ".clear_hint") and ok
	ok = _check(not _overlaps(legend_rect, counts_rect), label + ".clear_counts") and ok
	var layout: Dictionary = panel.legend_layout()
	var swatches: Array = layout.get("swatches", [])
	var layout_entries: Array = layout.get("entries", [])
	ok = _check(int(layout.get("rows", 0)) <= MinimapLegend.MAX_ROWS,
		label + ".bounded_rows") and ok
	ok = _check(int(layout.get("font_size", 0)) >= MinimapLegend.MIN_FONT_SIZE,
		label + ".bounded_font") and ok
	for item in swatches:
		var rect: Rect2 = item["rect"]
		ok = _check(legend_rect.encloses(rect), label + ".swatch_inside") and ok
		ok = _check(rect.size.x > 0.0 and rect.size.y > 0.0,
			label + ".swatch_size") and ok
	for i in swatches.size():
		for j in range(i + 1, swatches.size()):
			if not _overlaps(swatches[i]["rect"], swatches[j]["rect"]):
				continue
			ok = _check(false, label + ".swatch_overlap") and ok
	for item in layout_entries:
		ok = _check(legend_rect.encloses(item["rect"]),
			label + ".entry_inside") and ok
		ok = _check(legend_rect.encloses(item["text_rect"]),
			label + ".text_inside") and ok
		ok = _check(not _overlaps(item["swatch_rects"][0], item["text_rect"]),
			label + ".swatch_text_gap") and ok
		# Every rendered swatch rect matches an exposed swatch record.
		var matched := false
		for swatch_item in swatches:
			if (swatch_item["rect"] as Rect2) == (item["swatch_rects"][0] as Rect2):
				matched = true
				break
		ok = _check(matched, label + ".entry_swatch_exposed") and ok
	return ok


func _check_legend_colors(panel, mode: String, layer: String) -> bool:
	var ok := true
	var palette := OverlayPalette.minimap(mode)
	var entries: Array = panel.legend_entries()
	var expected_ids: Array = LAYER_IDS[layer]
	var actual_ids: Array = []
	for entry in entries:
		actual_ids.append(str(entry.get("id", "")))
	ok = _check(actual_ids == expected_ids, "%s.%s.ids" % [mode, layer]) and ok
	var swatches: Array = panel.legend_swatches()
	ok = _check(not swatches.is_empty(), "%s.%s.swatches" % [mode, layer]) and ok
	for swatch in swatches:
		ok = _check(swatch.has("color") and swatch["color"] is Color,
			"%s.%s.swatch_color" % [mode, layer]) and ok
	match layer:
		"base":
			var kinds: Dictionary = palette["kinds"]
			ok = _check(
				_color_exact(_entry(panel, "road")["color"], palette["road"])
					and _color_exact(_entry(panel, "one_way")["color"], palette["one_way"])
					and _color_exact(_entry(panel, "home")["color"], kinds["home"])
					and _color_exact(_entry(panel, "work")["color"], kinds["work"])
					and _color_exact(_entry(panel, "civic")["color"], kinds["civic"])
					and _color_exact(_entry(panel, "construction")["color"], palette["construction"]),
				"%s.base.entries" % mode) and ok
			ok = _check(
				str(_entry(panel, "one_way").get("kind", "")) == "arrow"
					and _entry(panel, "one_way").get("palette_keys", []) == ["one_way"]
					and _entry(panel, "construction").get("palette_keys", []) == ["construction"],
				"%s.base.one_way_style" % mode) and ok
			ok = _check(
				_color_exact(panel._kind_color("home"), _entry(panel, "home")["color"])
					and _color_exact(panel._kind_color("work"), _entry(panel, "work")["color"])
					and _color_exact(panel._kind_color("civic"), _entry(panel, "civic")["color"])
					and _color_exact(panel._palette["road"], _entry(panel, "road")["color"])
					and _color_exact(panel._palette["one_way"], _entry(panel, "one_way")["color"])
					and _color_exact(panel._palette["construction"], _entry(panel, "construction")["color"]),
				"%s.base.markers" % mode) and ok
			ok = _check(
				_colors_exact(_swatch_colors(panel, "road"), [palette["road"]])
					and _colors_exact(_swatch_colors(panel, "one_way"), [palette["one_way"]])
					and _colors_exact(_swatch_colors(panel, "home"), [kinds["home"]])
					and _colors_exact(_swatch_colors(panel, "work"), [kinds["work"]])
					and _colors_exact(_swatch_colors(panel, "civic"), [kinds["civic"]])
					and _colors_exact(_swatch_colors(panel, "construction"), [palette["construction"]]),
				"%s.base.swatches" % mode) and ok
		"services":
			var sites: Dictionary = palette["sites"]
			var homes: Dictionary = palette["home_states"]
			for kind in ["water", "power", "school", "clinic", "fire", "police"]:
				ok = _check(
					_color_exact(_entry(panel, kind)["color"], sites[kind])
						and _colors_exact(_swatch_colors(panel, kind), [sites[kind]]),
					"%s.services.%s" % [mode, kind]
				) and ok
			ok = _check(
				_color_exact(_entry(panel, "served")["color"], homes["served"])
					and _color_exact(_entry(panel, "unserved")["color"], homes["unserved"])
					and _color_exact(_entry(panel, "none")["color"], homes["no_coverage"]),
				"%s.services.homes" % mode) and ok
			for site in panel._service_sites:
				ok = _check(
					_color_exact(site["color"], _entry(panel, str(site["kind"]))["color"]),
					"%s.services.rendered_site.%s" % [mode, str(site["kind"])]
				) and ok
			for home in panel._service_homes:
				var state_id: String = "none" if str(home["state"]) == "no_coverage" \
					else str(home["state"])
				ok = _check(
					_color_exact(home["color"], _entry(panel, state_id)["color"]),
					"%s.services.rendered_home.%s" % [mode, str(home["state"])]
				) and ok
			ok = _check(
				_colors_exact(_swatch_colors(panel, "served"), [homes["served"]])
					and _colors_exact(_swatch_colors(panel, "unserved"), [homes["unserved"]])
					and _colors_exact(_swatch_colors(panel, "none"), [homes["no_coverage"]]),
				"%s.services.home_swatches" % mode) and ok
		"traffic":
			var stops: Array = palette["traffic_stops"]
			ok = _check(
				_color_exact(_entry(panel, "network")["color"], palette["road_context"])
					and _color_exact(_entry(panel, "traffic_low")["color"], stops[0])
					and _color_exact(_entry(panel, "traffic_mid")["color"], stops[1])
					and _color_exact(_entry(panel, "traffic_high")["color"], stops[2])
					and _color_exact(_entry(panel, "traffic_over")["color"], palette["traffic_over"]),
				"%s.traffic.entries" % mode) and ok
			for edge in panel._traffic_edges:
				var expected := _expected_traffic_color(float(edge["ratio"]), palette)
				ok = _check(_color_exact(edge["color"], expected),
					"%s.traffic.edge_color" % mode) and ok
			ok = _check(
				_colors_exact(_swatch_colors(panel, "network"), [palette["road_context"]])
					and _colors_exact(_swatch_colors(panel, "traffic_low"), [stops[0]])
					and _colors_exact(_swatch_colors(panel, "traffic_mid"), [stops[1]])
					and _colors_exact(_swatch_colors(panel, "traffic_high"), [stops[2]])
					and _colors_exact(_swatch_colors(panel, "traffic_over"), [palette["traffic_over"]]),
				"%s.traffic.swatches" % mode) and ok
		"zones":
			var zones: Dictionary = palette["zones"]
			for kind in ["residential", "commercial", "industrial", "park"]:
				ok = _check(
					_color_exact(_entry(panel, kind)["color"], zones[kind])
						and _colors_exact(_swatch_colors(panel, kind), [zones[kind]]),
					"%s.zones.%s" % [mode, kind]
				) and ok
			for cell in panel._zone_cells:
				ok = _check(
					_color_exact(cell["color"], _entry(panel, str(cell["kind"]))["color"]),
					"%s.zones.rendered.%s" % [mode, str(cell["kind"])]
				) and ok
		"districts":
			var fills: Array = palette["district_fills"]
			var outlines: Array = palette["district_outlines"]
			var district_entry := _entry(panel, "district")
			var settlement_entry := _entry(panel, "settlement")
			ok = _check(
				_color_exact(district_entry["color"], fills[0])
					and _color_exact(district_entry["outline"], outlines[0])
					and _color_exact(settlement_entry["color"], palette["settlement_fill"])
					and _color_exact(settlement_entry["outline"], palette["settlement_outline"]),
				"%s.districts.entries" % mode) and ok
			var district_swatches := _swatches_for(panel, "district")
			var settlement_swatches := _swatches_for(panel, "settlement")
			ok = _check(
				district_swatches.size() == 1
					and _color_exact(district_swatches[0]["color"], fills[0])
					and _color_exact(district_swatches[0]["outline"], outlines[0])
					and settlement_swatches.size() == 1
					and _color_exact(settlement_swatches[0]["color"], palette["settlement_fill"])
					and _color_exact(settlement_swatches[0]["outline"], palette["settlement_outline"]),
				"%s.districts.swatches" % mode) and ok
			if not panel._district_policies.is_empty():
				var first_policy: Dictionary = panel._district_policies[0]
				ok = _check(
					_color_exact(first_policy["color"], district_entry["color"])
						and _color_exact(first_policy["outline"], district_entry["outline"]),
					"%s.districts.rendered_policy" % mode) and ok
			for index in panel._district_policies.size():
				var policy: Dictionary = panel._district_policies[index]
				ok = _check(
					_color_exact(policy["color"], fills[index % fills.size()])
						and _color_exact(policy["outline"], outlines[index % outlines.size()]),
					"%s.districts.rendered_fill" % mode) and ok
			for settlement in panel._settlement_regions:
				ok = _check(
					_color_exact(settlement["color"], settlement_entry["color"])
						and _color_exact(settlement["outline"], settlement_entry["outline"]),
					"%s.districts.rendered_settlement" % mode) and ok
		"transit":
			var lines: Array = palette["transit_lines"]
			var line_entry := _entry(panel, "lines")
			var stop_entry := _entry(panel, "stops")
			var stop_swatches := _swatches_for(panel, "stops")
			ok = _check(
				_colors_exact(_entry_colors(panel, "lines"), lines)
					and _colors_exact(_swatch_colors(panel, "lines"), lines),
				"%s.transit.lines" % mode) and ok
			ok = _check(
				stop_swatches.size() == 1
					and _color_exact(stop_entry["color"], palette["transit_stop_outline"])
					and _color_exact(stop_entry["outline"], palette["transit_casing"])
					and _color_exact(stop_swatches[0]["color"], palette["transit_stop_outline"])
					and _color_exact(stop_swatches[0]["outline"], palette["transit_casing"]),
				"%s.transit.stop_swatch" % mode) and ok
			ok = _check(
				_colors_exact(_entry_colors(panel, "stops"), [
					palette["transit_stop_outline"],
					palette["transit_stop_halo"],
					palette["transit_casing"],
				]),
				"%s.transit.stop_colors" % mode) and ok
			for line in panel._transit_lines:
				var line_id := int(line["id"])
				var expected_line: Color = lines[(maxi(line_id, 1) - 1) % lines.size()]
				ok = _check(_color_exact(line["color"], expected_line)
					and lines.has(line["color"]),
					"%s.transit.rendered_line" % mode) and ok
			for stop in panel._transit_stops:
				ok = _check(lines.has(stop["color"]),
					"%s.transit.rendered_stop" % mode) and ok
		"events":
			var active_entry := _entry(panel, "event_active")
			var upcoming_entry := _entry(panel, "event_upcoming")
			ok = _check(
				_color_exact(active_entry["color"], palette["event_active"])
					and _color_exact(upcoming_entry["color"], palette["event_upcoming"])
					and _colors_exact(_swatch_colors(panel, "event_active"),
						[palette["event_active"]])
					and _colors_exact(_swatch_colors(panel, "event_upcoming"),
						[palette["event_upcoming"]]),
				"%s.events.entries" % mode) and ok
			ok = _check(
				str(active_entry.get("kind", "")) == "circle"
					and str(upcoming_entry.get("kind", "")) == "diamond"
					and active_entry.get("palette_keys", []) == ["event_active"]
					and upcoming_entry.get("palette_keys", []) == ["event_upcoming"],
				"%s.events.styles" % mode) and ok
			ok = _check(
				panel._event_markers.size() == 2
					and _color_exact(panel._event_markers[0]["color"], active_entry["color"])
					and _color_exact(panel._event_markers[1]["color"], upcoming_entry["color"]),
				"%s.events.rendered" % mode) and ok
	return ok


func _layer_key_text_ok(panel, layer: String) -> bool:
	var ok := true
	var text: String = panel.legend_text()
	ok = _check(not text.is_empty() and not text.contains("!base.ui."),
		"%s.text" % layer) and ok
	ok = _check(panel.legend_status() == "ok" and panel.legend_status_text() == "",
		"%s.status_ok" % layer) and ok
	ok = _check(panel.legend_a11y_text().contains(text)
		or panel.legend_a11y_text().contains("—"),
		"%s.a11y_contains_text" % layer) and ok
	ok = _check(_pseudo_len(panel.legend_a11y_text()) <= A11Y_MAX,
		"%s.a11y_bound" % layer) and ok
	var control = panel.legend_control()
	ok = _check(control != null and control.focus_mode == Control.FOCUS_NONE
		and control.mouse_filter == Control.MOUSE_FILTER_IGNORE
		and not control.is_processing(), "%s.control_readonly" % layer) and ok
	return ok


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
		Callable(self, "_services_state"),
		Callable(self, "_utilities_state"),
		Callable(self, "_traffic_state"),
		Callable(self, "_zones_state"),
		Callable(self, "_districts_state"),
		Callable(self, "_transit_state"),
		Callable(self, "_zero_state"),
		Callable(self, "_events_state")
	)
	panel.set_open(true)
	await process_frame

	# Focus contract: the legend adds no focus stop or input path.
	var focusables := 0
	var stack: Array = [panel]
	while not stack.is_empty():
		var node = stack.pop_back()
		if node is Control and node != panel and (node as Control).focus_mode != Control.FOCUS_NONE:
			focusables += 1
		for child in node.get_children():
			stack.append(child)
	ok = _check(panel.focus_mode == Control.FOCUS_ALL, "focus.panel") and ok
	ok = _check(focusables == 8 and panel.layer_button().focus_mode == Control.FOCUS_ALL
		and panel.zoom_in_button().focus_mode == Control.FOCUS_ALL
		and panel.zoom_out_button().focus_mode == Control.FOCUS_ALL
		and panel.reset_button().focus_mode == Control.FOCUS_ALL
		and panel.copy_button().focus_mode == Control.FOCUS_ALL
		and panel.export_button().focus_mode == Control.FOCUS_ALL
		and panel.legend_copy_button().focus_mode == Control.FOCUS_ALL
		and panel.legend_export_button().focus_mode == Control.FOCUS_ALL,
		"focus.minimap_controls") and ok
	ok = _check(not panel.handle_key(KEY_F1) and not panel.handle_key(KEY_M),
		"focus.no_hotkey_leak") and ok
	_recentre_calls = 0
	var legend_center: Vector2 = panel.legend_rect().get_center()
	ok = _check(not panel.recentre_at(legend_center) and _recentre_calls == 0,
		"interaction.legend_not_map") and ok
	var map_center: Vector2 = panel.map_area().get_center()
	ok = _check(panel.recentre_at(map_center) and _recentre_calls == 1,
		"interaction.map_click_ok") and ok

	# Geometry holds for the initial layer and every mode/layer combination.
	ok = _geometry_ok(panel, "geometry.initial") and ok
	var legend_rect: Rect2 = panel.legend_rect()
	ok = _check(legend_rect.size.y == Minimap.LEGEND_H
		and is_equal_approx(legend_rect.size.x, panel.size.x - Minimap.PADDING * 2.0),
		"geometry.row_size") and ok

	# Baseline Off per layer, then full 6 x 5 matrix.
	var baseline := {}
	var off_sigs := {}
	for layer in Minimap.LAYER_ORDER:
		panel.set_layer(layer)
		ok = _check(panel.legend_status() == "ok", "off.%s.status" % layer) and ok
		ok = _geometry_ok(panel, "geometry.%s" % layer) and ok
		ok = _check_legend_colors(panel, "off", layer) and ok
		ok = _layer_key_text_ok(panel, layer) and ok
		baseline[layer] = _legend_signature(panel)
		off_sigs[layer] = _color_signature(panel)
		ok = _check(off_sigs[layer] != "", "off.%s.sig" % layer) and ok
		# Off duplicates the exact shipped minimap literals/alphas.
		var first_swatch: Dictionary = panel.legend_swatches()[0]
		ok = _check(
			_color_exact(first_swatch["color"], _off_first_color(layer)),
			"off.%s.literal" % layer) and ok

	var layer_mode_sigs := {}
	for layer in Minimap.LAYER_ORDER:
		layer_mode_sigs[layer] = {}
		panel.set_layer(layer)
		var calls_before := _calls_sig()
		for mode in ColorMode.MODES:
			panel.set_palette_mode(mode)
			ok = _check(panel.palette_mode() == mode, "%s.%s.mode" % [mode, layer]) and ok
			ok = _check(_calls_sig() == calls_before,
				"%s.%s.no_reads" % [mode, layer]) and ok
			ok = _check(panel.layer() == layer, "%s.%s.layer_kept" % [mode, layer]) and ok
			ok = _check(panel.legend_status() == "ok", "%s.%s.status" % [mode, layer]) and ok
			ok = _check_legend_colors(panel, mode, layer) and ok
			ok = _geometry_ok(panel, "geometry.%s.%s" % [mode, layer]) and ok
			ok = _layer_key_text_ok(panel, layer) and ok
			var sig := _color_signature(panel)
			layer_mode_sigs[layer][sig] = true
			if mode == "off":
				ok = _check(_legend_signature(panel) == baseline[layer],
					"%s.%s.off_exact" % [mode, layer]) and ok
			else:
				ok = _check(sig != off_sigs[layer],
					"%s.%s.recolored" % [mode, layer]) and ok
		ok = _check((layer_mode_sigs[layer] as Dictionary).size() == ColorMode.MODES.size(),
			"%s.all_modes_distinct" % layer) and ok
		panel.set_palette_mode("off")
		ok = _check(_calls_sig() == calls_before, "off.%s.no_reads" % layer) and ok
		ok = _check(_legend_signature(panel) == baseline[layer],
			"off.%s.restored" % layer) and ok

	# Live locale switches update labels via the i18n signal with no reads.
	panel.set_layer("services")
	var calls_before_locale := _calls_sig()
	var en_text: String = panel.legend_text()
	var en_a11y: String = panel.legend_a11y_text()
	var en_sig := _legend_signature(panel)
	ok = _check(en_text.contains("Water") and en_text.contains("Power")
		and en_text.contains("School") and en_text.contains("Served")
		and en_text.contains("Unserved") and en_text.contains("None"),
		"i18n.en_services") and ok
	i18n.set_locale("de")
	ok = _check(panel.legend_text() != en_text
		and panel.legend_text().contains("Wasser")
		and panel.legend_text().contains("Strom")
		and panel.legend_text().contains("Versorgt")
		and panel.legend_text().contains("Unversorgt")
		and panel.legend_text().contains("Keine"), "i18n.de_services") and ok
	ok = _check(not panel.legend_text().contains("!base.ui.")
		and _pseudo_len(panel.legend_text()) <= A11Y_MAX, "i18n.de_bound") and ok
	ok = _check(panel.legend_a11y_text() != en_a11y
		and panel.legend_a11y_text().contains("Dienste")
		and panel.legend_control().accessibility_name
			== i18n.t("base.ui.minimap.legend_a11y_name")
		and _pseudo_len(panel.legend_a11y_text()) <= A11Y_MAX, "i18n.de_a11y") and ok
	ok = _check(_calls_sig() == calls_before_locale, "i18n.no_reads") and ok
	ok = _check(panel.legend_control().accessibility_description == panel.legend_a11y_text(),
		"i18n.a11y_description") and ok
	# All seven layers have EN/DE labels without missing keys.
	for layer in Minimap.LAYER_ORDER:
		panel.set_layer(layer)
		ok = _check(not panel.legend_text().is_empty()
			and not panel.legend_text().contains("!base.ui.")
			and _pseudo_len(panel.legend_text()) <= A11Y_MAX,
			"i18n.de.%s" % layer) and ok
		ok = _geometry_ok(panel, "geometry.de.%s" % layer) and ok
	# Locale restore re-renders from cached text with no source reads; setting
	# the service layer afterwards refreshes its source snapshot as usual.
	var calls_before_restore := _calls_sig()
	i18n.set_locale("en")
	ok = _check(_calls_sig() == calls_before_restore, "i18n.restore_no_reads") and ok
	panel.set_layer("services")
	ok = _check(panel.legend_text() == en_text
		and panel.legend_a11y_text() == en_a11y
		and _legend_signature(panel) == en_sig, "i18n.en_restore") and ok

	# Zoom/pan/toggle preserve the legend and do not read sources.
	var sig_before_view := _legend_signature(panel)
	var calls_before_view := _calls_sig()
	panel.set_zoom(2.0)
	panel.pan_by_pixels(Vector2(24.0, -12.0))
	ok = _check(_legend_signature(panel) == sig_before_view
		and _calls_sig() == calls_before_view, "view.legend_kept") and ok
	ok = _check(panel.legend_rect() == legend_rect, "view.rect_kept") and ok
	ok = _geometry_ok(panel, "geometry.zoom") and ok
	ok = _check(panel.reset_view() and panel.is_default_view()
		and _legend_signature(panel) == sig_before_view, "view.reset") and ok
	panel.set_open(false)
	ok = _check(not panel.is_open()
		and not panel.legend_control().is_visible_in_tree()
		and _legend_signature(panel) == sig_before_view, "toggle.hidden") and ok
	panel.set_open(true)
	await process_frame
	ok = _check(panel.is_open() and panel.legend_control().is_visible_in_tree()
		and _legend_signature(panel) == sig_before_view, "toggle.shown") and ok
	ok = _geometry_ok(panel, "geometry.shown") and ok

	# RTL mirrors the row's swatches/entries and restores exact LTR geometry.
	panel.set_layer("services")
	var ltr_sig := _legend_signature(panel)
	var ltr_swatches: Array = panel.legend_swatches()
	panel.layout_direction = Control.LAYOUT_DIRECTION_RTL
	await process_frame
	var rtl_layout: Dictionary = panel.legend_layout()
	var rtl_swatches: Array = rtl_layout.get("swatches", [])
	ok = _check(bool(rtl_layout.get("rtl", false)), "rtl.layout_dir") and ok
	ok = _check(rtl_swatches.size() == ltr_swatches.size() and rtl_swatches.size() > 0,
		"rtl.swatch_count") and ok
	ok = _geometry_ok(panel, "geometry.rtl") and ok
	var rtl_first_x: float = (rtl_swatches[0]["rect"] as Rect2).position.x
	var ltr_first_x: float = (ltr_swatches[0]["rect"] as Rect2).position.x
	ok = _check(rtl_first_x > ltr_first_x, "rtl.mirrored") and ok
	for i in ltr_swatches.size():
		var rtl_rect: Rect2 = rtl_swatches[i]["rect"]
		var ltr_rect: Rect2 = ltr_swatches[i]["rect"]
		var expected_x: float = 2.0 * legend_rect.position.x + legend_rect.size.x \
			- ltr_rect.position.x - ltr_rect.size.x
		ok = _check(absf(rtl_rect.position.x - expected_x) <= 0.01,
			"rtl.swatch.%d" % i) and ok
		ok = _check(_color_exact(rtl_swatches[i]["color"], ltr_swatches[i]["color"]),
			"rtl.color.%d" % i) and ok
	panel.layout_direction = Control.LAYOUT_DIRECTION_LTR
	await process_frame
	ok = _check(not bool(panel.legend_layout().get("rtl", false)), "rtl.restored_ltr") and ok
	ok = _check(_legend_signature(panel) == ltr_sig, "rtl.restored_exact") and ok

	# Empty/unavailable layers show honest status rows, never swatches/counts.
	var empty_ok := true
	var base_saved_roads := _roads
	var base_saved_placements := _placements
	_roads = {"open": true, "count": 0, "roads": []}
	_placements = {"open": true, "count": 0, "placements": []}
	panel.set_layer("base")
	empty_ok = _check(panel.legend_status() == "empty"
		and panel.legend_entries().is_empty()
		and panel.legend_swatches().is_empty()
		and panel.legend_text() == i18n.t("base.ui.minimap.empty")
		and not panel.legend_text().contains("!base.ui."),
		"empty.base") and empty_ok
	empty_ok = _geometry_ok(panel, "geometry.empty.base") and empty_ok
	_roads = base_saved_roads
	_placements = base_saved_placements

	var saved_services := _services
	var saved_utilities := _utilities
	_services = {}
	_utilities = {}
	panel.set_layer("services")
	empty_ok = _check(panel.legend_status() == "unavailable"
		and panel.legend_entries().is_empty()
		and panel.legend_swatches().is_empty()
		and panel.legend_text().contains("—")
		and panel.legend_text().contains(i18n.t("base.ui.minimap.reason.service_data"))
		and not panel.legend_text().contains("!base.ui."),
		"empty.services") and empty_ok
	empty_ok = _geometry_ok(panel, "geometry.empty.services") and empty_ok
	_services = saved_services
	_utilities = saved_utilities

	var saved_traffic := _traffic
	_traffic = {"ok": true, "flows": 0, "routed_flows": 0, "road_edges": []}
	panel.set_layer("traffic")
	empty_ok = _check(panel.legend_status() == "unavailable"
		and panel.legend_entries().is_empty()
		and panel.legend_swatches().is_empty()
		and panel.legend_text().contains("—")
		and panel.legend_text().contains(i18n.t("base.ui.minimap.reason.no_commutes"))
		and not panel.legend_text().contains("!base.ui."),
		"empty.traffic") and empty_ok
	_traffic = saved_traffic

	var saved_zones := _zones
	_zones = {
		"ok": true, "cell_m": 4.0, "count": 0, "cells": [],
		"counts": {"residential": 0, "commercial": 0, "industrial": 0, "park": 0},
	}
	panel.set_layer("zones")
	empty_ok = _check(panel.legend_status() == "unavailable"
		and panel.legend_entries().is_empty()
		and panel.legend_swatches().is_empty()
		and panel.legend_text().contains("—")
		and panel.legend_text().contains(i18n.t("base.ui.minimap.reason.no_zones"))
		and not panel.legend_text().contains("!base.ui."),
		"empty.zones") and empty_ok
	_zones = saved_zones

	var saved_districts := _districts
	_districts = {
		"ok": true, "districts_count": 0, "settlements_count": 0,
		"policies": [], "settlements": [],
	}
	panel.set_layer("districts")
	empty_ok = _check(panel.legend_status() == "unavailable"
		and panel.legend_entries().is_empty()
		and panel.legend_swatches().is_empty()
		and panel.legend_text().contains("—")
		and panel.legend_text().contains(i18n.t("base.ui.minimap.reason.no_districts"))
		and not panel.legend_text().contains("!base.ui."),
		"empty.districts") and empty_ok
	_districts = saved_districts

	var saved_transit := _transit
	_transit = {"ok": true, "open": true, "count": 0, "lines": [], "riders": 0}
	panel.set_layer("transit")
	empty_ok = _check(panel.legend_status() == "unavailable"
		and panel.legend_entries().is_empty()
		and panel.legend_swatches().is_empty()
		and panel.legend_text().contains("—")
		and panel.legend_text().contains(i18n.t("base.ui.minimap.reason.no_transit"))
		and not panel.legend_text().contains("!base.ui."),
		"empty.transit") and empty_ok
	_transit = saved_transit
	# Missing sources fail closed through configure() without legend keys.
	panel.configure(
		i18n,
		Callable(self, "_roads_state"),
		Callable(self, "_placements_state"),
		Callable(self, "_camera_state"),
		Callable(self, "_recentre_target")
	)
	panel.set_layer("transit")
	empty_ok = _check(panel.legend_status() == "unavailable"
		and panel.legend_swatches().is_empty()
		and panel.legend_text().contains("—")
		and not panel.legend_text().contains("!base.ui."),
		"empty.missing_source") and empty_ok
	ok = ok and empty_ok

	# Restore full config + exact Off baseline and readonly fixture digest.
	panel.configure(
		i18n,
		Callable(self, "_roads_state"),
		Callable(self, "_placements_state"),
		Callable(self, "_camera_state"),
		Callable(self, "_recentre_target"),
		Callable(self, "_services_state"),
		Callable(self, "_utilities_state"),
		Callable(self, "_traffic_state"),
		Callable(self, "_zones_state"),
		Callable(self, "_districts_state"),
		Callable(self, "_transit_state"),
		Callable(self, "_zero_state"),
		Callable(self, "_events_state")
	)
	panel.set_open(true)
	panel.set_palette_mode("off")
	i18n.set_locale("en")
	for layer in Minimap.LAYER_ORDER:
		panel.set_layer(layer)
		ok = _check(_legend_signature(panel) == baseline[layer]
			and _geometry_ok(panel, "geometry.restored_%s" % layer),
			"off.final.%s" % layer) and ok
		ok = _check_legend_colors(panel, "off", layer) and ok
	ok = _check(_digest() == digest_before, "readonly.fixture_digest") and ok
	panel.set_open(false)
	panel.queue_free()
	await process_frame
	return ok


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
	var road_result: Dictionary = _world._add_road(180, 125, 200, 125)
	ok = _check(bool(road_result.get("ok", false)), "world.road") and ok
	var add_result: Dictionary = _world.core.transit_add_line(
		SEED, PackedFloat32Array([184.0, 125.0, 196.0, 125.0]), 40, 600, 2.0
	)
	ok = _check(bool(add_result.get("ok", false)), "world.line") and ok
	var minimap = _world.minimap
	ok = _check(minimap != null, "world.minimap") and ok
	if minimap == null:
		return false
	minimap.set_open(true)
	minimap.set_palette_mode("off")
	minimap.refresh()
	await process_frame
	ok = _check(minimap.legend_status() == "ok"
		and not minimap.legend_entries().is_empty()
		and not minimap.legend_text().contains("!base.ui."), "world.base_legend") and ok
	var baseline_checksums := _checksums()
	var save_path := str(_world.save_path)
	var save_existed := save_path != "" and FileAccess.file_exists(save_path)
	var save_text := FileAccess.get_file_as_string(save_path) if save_existed else ""

	# Cycling every layer keeps the legend complete and checksums unchanged.
	minimap.set_layer("base")
	for _i in 7:
		minimap.cycle_layer()
		await process_frame
		ok = _check(not minimap.legend_text().is_empty()
			and not minimap.legend_text().contains("!base.ui.")
			and _pseudo_len(minimap.legend_a11y_text()) <= A11Y_MAX,
			"world.cycle_legend") and ok
	ok = _check(_checksums() == baseline_checksums, "world.cycle_readonly") and ok

	# Live color mode recolors legend swatches with no checksum/source change.
	minimap.set_layer("transit")
	minimap.refresh()
	var transit_off_sig := _color_signature(minimap)
	var transit_layer_state: Dictionary = minimap.layer_state()
	for mode in ColorMode.MODES:
		if mode == "off":
			continue
		MenuSettings.apply_color_mode(mode)
		ok = _check(_world._sync_overlay_palette_mode()
			and str(minimap.palette_mode()) == mode, "world.%s.mode" % mode) and ok
		ok = _check(_color_signature(minimap) != transit_off_sig,
			"world.%s.recolored" % mode) and ok
		ok = _check(minimap.layer() == "transit"
			and minimap.layer_state() == transit_layer_state,
			"world.%s.state_kept" % mode) and ok
		ok = _check_legend_colors(minimap, mode, "transit") and ok
		ok = _check(_checksums() == baseline_checksums,
			"world.%s.readonly" % mode) and ok
		ok = _check(not FileAccess.file_exists(save_path) or
			FileAccess.get_file_as_string(save_path) == save_text,
			"world.%s.save_byte" % mode) and ok
	MenuSettings.apply_color_mode("off")
	_world._sync_overlay_palette_mode()
	ok = _check(str(minimap.palette_mode()) == "off"
		and _color_signature(minimap) == transit_off_sig
		and _checksums() == baseline_checksums, "world.off_restore") and ok

	# Locale switch on the real minimap updates the legend automatically.
	var world_en_text: String = minimap.legend_text()
	var world_en_desc: String = minimap.legend_a11y_text()
	_world.i18n.set_locale("de")
	await process_frame
	ok = _check(minimap.legend_text() != world_en_text
		and minimap.legend_text().contains("Linien")
		and minimap.legend_text().contains("Haltestellen")
		and minimap.legend_a11y_text().contains("Nahverkehr")
		and minimap.legend_control().accessibility_name
			== _world.i18n.t("base.ui.minimap.legend_a11y_name")
		and _pseudo_len(minimap.legend_a11y_text()) <= A11Y_MAX,
		"world.locale_de") and ok
	_world.i18n.set_locale("en")
	await process_frame
	ok = _check(minimap.legend_text() == world_en_text
		and minimap.legend_a11y_text() == world_en_desc, "world.locale_en_restore") and ok
	ok = _check(_checksums() == baseline_checksums, "world.locale_readonly") and ok

	# Photo mode hides and restores the minimap, legend, layer, and colors.
	minimap.set_layer("transit")
	minimap.refresh()
	var photo_sig := _legend_signature(minimap)
	MenuSettings.apply_color_mode("protanopia")
	_world._sync_overlay_palette_mode()
	ok = _check(_legend_signature(minimap) != photo_sig,
		"world.protanopia_changed") and ok
	ok = _check(_world._enter_photo_mode() and _world.photo_mode.is_active(),
		"world.photo_enter") and ok
	ok = _check(not minimap.visible
		and not minimap.legend_control().is_visible_in_tree(), "world.photo_hidden") and ok
	MenuSettings.apply_color_mode("deuteranopia")
	_world._sync_overlay_palette_mode()
	ok = _check(str(minimap.palette_mode()) == "deuteranopia"
		and not minimap.visible
		and _checksums() == baseline_checksums, "world.photo_mode_switch") and ok
	ok = _check(_world._exit_photo_mode() and not _world.photo_mode.is_active(),
		"world.photo_exit") and ok
	ok = _check(minimap.visible and minimap.layer() == "transit"
		and str(minimap.palette_mode()) == "deuteranopia"
		and minimap.legend_control().is_visible_in_tree()
		and minimap.legend_status() == "ok"
		and _legend_signature(minimap) != photo_sig,
		"world.photo_restored") and ok
	ok = _check_legend_colors(minimap, "deuteranopia", "transit") and ok
	ok = _check(_checksums() == baseline_checksums, "world.photo_readonly") and ok
	MenuSettings.apply_color_mode("off")
	_world._sync_overlay_palette_mode()
	ok = _check(str(minimap.palette_mode()) == "off"
		and _legend_signature(minimap) == photo_sig, "world.photo_off_exact") and ok
	ok = _check(_checksums() == baseline_checksums, "world.final_readonly") and ok
	ok = _check(save_path == "" or not save_existed
		or FileAccess.get_file_as_string(save_path) == save_text,
		"world.final_save_byte") and ok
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
