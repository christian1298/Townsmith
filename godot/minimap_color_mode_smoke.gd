extends SceneTree

## Headless contract for the read-only minimap color modes (docs/102 §4).
##
## A fixture panel and the real world scene are driven in an isolated user dir
## so no save is fabricated and no server is loaded. It covers:
##   * `off` exact equality with the shipped minimap literals/alphas and exact
##     baseline restore after cycling every mode;
##   * all five modes across all seven layers (Base, Services, Traffic, Zones,
##     Districts, Transit, Events), including cached marker/site/home/zone/
##     district/settlement/transit/event colors and traffic ramp/overload;
##   * live switching through `MenuSettings.apply_color_mode` + the world's
##     existing sync path without source reads, reload, layer loss, or
##     save/checksum/simulation changes;
##   * distinctness, contrast, alpha, and traffic-ramp luminance invariants;
##   * zoom/pan/recentre layer cycling, hide/show, focus style, and photo-mode
##     hide/restore retention;
##   * EN/DE minimap copy remains intact (no new strings were added).
##
## Usage (wrapped by scripts/smoke_minimap_color_mode.sh):
##   godot --headless --path godot -s res://minimap_color_mode_smoke.gd

const ColorMode = preload("res://color_mode.gd")
const ContrastAudit = preload("res://contrast_audit.gd")
const Design = preload("res://ui_theme.gd")
const MenuSettings = preload("res://menu_settings.gd")
const OverlayPalette = preload("res://overlay_palette.gd")
const WorldI18n = preload("res://world_i18n.gd")
const Minimap = preload("res://minimap.gd")
const BusLines = preload("res://bus_lines.gd")

const SEED := 2026
const MAP_BG := Color(0.10, 0.13, 0.17)
const TEXT_MIN_CONTRAST := 3.0
const PAIR_MIN_DISTANCE := 0.10
const GROUP_THRESHOLDS := {
	"kinds": 0.18,
	"sites": 0.12,
	"home_states": 0.15,
	"zones": 0.15,
	"district_fills": 0.12,
	"district_outlines": 0.10,
	"traffic_stops": 0.15,
	"transit_lines": 0.12,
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
			"MINIMAP_COLOR_MODE status=ok checks=%d modes=5 off=1 live=1 layers=7 invariants=1 photo=1 readonly=1 i18n=1"
			% _checks
		)
		quit(0)
		return
	for failure in _failures:
		printerr("MINIMAP_COLOR_MODE_FAIL %s" % failure)
	print(
		"MINIMAP_COLOR_MODE status=error checks=%d problem=%s"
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


func _array_exact(actual: Array, expected: Array) -> bool:
	if actual.size() != expected.size():
		return false
	for index in actual.size():
		if not _color_exact(actual[index] as Color, expected[index] as Color):
			return false
	return true


func _dict_exact(actual: Dictionary, expected: Dictionary) -> bool:
	if actual.size() != expected.size():
		return false
	for key in expected.keys():
		if not actual.has(key):
			return false
		if not _color_exact(actual[key] as Color, expected[key] as Color):
			return false
	return true


func _color_sig(color: Color) -> String:
	return "%.6f,%.6f,%.6f,%.6f" % [color.r, color.g, color.b, color.a]


func _colors_sig(colors: Array) -> String:
	var parts: Array[String] = []
	for color in colors:
		parts.append(_color_sig(color as Color))
	return "[" + ",".join(parts) + "]"


func _dict_sig(table: Dictionary) -> String:
	var keys: Array = table.keys()
	keys.sort()
	var parts: Array[String] = []
	for key in keys:
		parts.append("%s=%s" % [str(key), _color_sig(table[key] as Color)])
	return "{" + ",".join(parts) + "}"


func _rgb_distance(a: Color, b: Color) -> float:
	var dr := a.r - b.r
	var dg := a.g - b.g
	var db := a.b - b.b
	return sqrt(dr * dr + dg * dg + db * db)


func _min_pair_distance(colors: Array) -> float:
	if colors.size() < 2:
		return 0.0
	var best := INF
	for i in colors.size():
		for j in range(i + 1, colors.size()):
			best = minf(best, _rgb_distance(colors[i] as Color, colors[j] as Color))
	return best


func _colors_of(table: Dictionary) -> Array:
	var out: Array = []
	for key in table.keys():
		out.append(table[key] as Color)
	return out


func _min_contrast(colors: Array) -> float:
	var best := INF
	for color in colors:
		best = minf(best, ContrastAudit.ratio(color as Color, MAP_BG))
	return best if not colors.is_empty() else 0.0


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
			{
				"placement_id": 13, "kind": "power", "center_x": 300.0,
				"center_z": 130.0, "radius_m": 40.0, "build_days_remaining": 5.0,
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
		"flows": 2,
		"routed_flows": 2,
		"edges": 2,
		"road_edges": [
			{
				"from": PackedInt32Array([170, 125]),
				"to": PackedInt32Array([210, 125]),
				"load": 200, "capacity": 1000, "factor": 1.2,
			},
			{
				"from": PackedInt32Array([180, 100]),
				"to": PackedInt32Array([180, 150]),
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
				"id": 2, "name": "North", "center": PackedFloat32Array([169.0, 125.0]),
				"radius_m": 48.0,
			},
			{
				"id": 1, "name": "Market", "center": PackedFloat32Array([185.0, 130.0]),
				"radius_m": 36.0,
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


func _traffic_state(_center_x: float, _center_z: float, _radius: float) -> Dictionary:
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
	return {"x": _camera_x, "z": _camera_z, "yaw_deg": _camera_yaw}


func _recentre_target(_point: Vector2) -> void:
	_recentre_calls += 1


func _digest() -> String:
	return JSON.stringify([
		_roads, _placements, _services, _utilities, _traffic, _zones,
		_districts, _transit, _events,
	])


func _calls_sig() -> String:
	var keys: Array = _calls.keys()
	keys.sort()
	return JSON.stringify(_calls) + "|" + ",".join(keys)


func _expected_off_palette() -> Dictionary:
	return {
		"off": true,
		"road": Minimap.ROAD_COLOR,
		"one_way": Minimap.ONE_WAY_COLOR,
		"road_context": Minimap.ROAD_CONTEXT_COLOR,
		"road_context_zones": Color(0.78, 0.78, 0.72, 0.85),
		"road_context_regions": Color(0.55, 0.60, 0.66, 0.38),
		"kinds": {
			"home": Minimap.HOME_COLOR,
			"work": Minimap.WORK_COLOR,
			"civic": Minimap.CIVIC_COLOR,
		},
		"construction": Minimap.CONSTRUCTION_COLOR,
		"event_active": Minimap.EVENT_ACTIVE_COLOR,
		"event_upcoming": Minimap.EVENT_UPCOMING_COLOR,
		"sites": Minimap.SITE_COLORS,
		"home_states": Minimap.HOME_STATE_COLORS,
		"zones": Minimap.ZONE_COLORS,
		"district_fills": Minimap.DISTRICT_FILLS,
		"district_outlines": Minimap.DISTRICT_OUTLINES,
		"settlement_fill": Minimap.SETTLEMENT_FILL,
		"settlement_outline": Minimap.SETTLEMENT_OUTLINE,
		"camera": Minimap.CAMERA_COLOR,
		"cone": Minimap.CONE_COLOR,
		"focus": Design.FOCUS,
		"traffic_stops": Minimap.TRAFFIC_STOPS,
		"traffic_over": Minimap.TRAFFIC_OVER_COLOR,
		"transit_casing": Minimap.TRANSIT_CASING_COLOR,
		"transit_stop_halo": Minimap.TRANSIT_STOP_HALO_COLOR,
		"transit_stop_outline": Minimap.TRANSIT_STOP_OUTLINE_COLOR,
		"transit_lines": BusLines.LINE_PALETTE,
	}


func _off_exact_checks() -> bool:
	var ok := true
	var expected := _expected_off_palette()
	ok = _check(
		_color_exact(Minimap.FOCUS_COLOR, Design.FOCUS), "off.focus_token"
	) and ok
	for mode in [null, "off", "OFF", " unknown ", 17, ""]:
		var palette := OverlayPalette.minimap(mode)
		ok = _check(bool(palette.get("off", false)), "off.sanitize:%s" % str(mode)) and ok
		ok = _check(_color_exact(palette["road"] as Color, expected["road"] as Color), "off.road") and ok
		ok = _check(_color_exact(palette["one_way"] as Color, expected["one_way"] as Color), "off.one_way") and ok
		ok = _check(_color_exact(palette["road_context"] as Color, expected["road_context"] as Color), "off.road_context") and ok
		ok = _check(_color_exact(palette["road_context_zones"] as Color, expected["road_context_zones"] as Color), "off.road_context_zones") and ok
		ok = _check(_color_exact(palette["road_context_regions"] as Color, expected["road_context_regions"] as Color), "off.road_context_regions") and ok
		ok = _check(_dict_exact(palette["kinds"], expected["kinds"]), "off.kinds") and ok
		ok = _check(_color_exact(palette["construction"] as Color, expected["construction"] as Color), "off.construction") and ok
		ok = _check(_color_exact(palette["event_active"] as Color, expected["event_active"] as Color), "off.event_active") and ok
		ok = _check(_color_exact(palette["event_upcoming"] as Color, expected["event_upcoming"] as Color), "off.event_upcoming") and ok
		ok = _check(_dict_exact(palette["sites"], expected["sites"]), "off.sites") and ok
		ok = _check(_dict_exact(palette["home_states"], expected["home_states"]), "off.home_states") and ok
		ok = _check(_dict_exact(palette["zones"], expected["zones"]), "off.zones") and ok
		ok = _check(_array_exact(palette["district_fills"], expected["district_fills"]), "off.district_fills") and ok
		ok = _check(_array_exact(palette["district_outlines"], expected["district_outlines"]), "off.district_outlines") and ok
		ok = _check(_color_exact(palette["settlement_fill"] as Color, expected["settlement_fill"] as Color), "off.settlement_fill") and ok
		ok = _check(_color_exact(palette["settlement_outline"] as Color, expected["settlement_outline"] as Color), "off.settlement_outline") and ok
		ok = _check(_color_exact(palette["camera"] as Color, expected["camera"] as Color), "off.camera") and ok
		ok = _check(_color_exact(palette["cone"] as Color, expected["cone"] as Color), "off.cone") and ok
		ok = _check(_color_exact(palette["focus"] as Color, expected["focus"] as Color), "off.focus") and ok
		ok = _check(_array_exact(palette["traffic_stops"], expected["traffic_stops"]), "off.traffic_stops") and ok
		ok = _check(_color_exact(palette["traffic_over"] as Color, expected["traffic_over"] as Color), "off.traffic_over") and ok
		ok = _check(_color_exact(palette["transit_casing"] as Color, expected["transit_casing"] as Color), "off.transit_casing") and ok
		ok = _check(_color_exact(palette["transit_stop_halo"] as Color, expected["transit_stop_halo"] as Color), "off.transit_halo") and ok
		ok = _check(_color_exact(palette["transit_stop_outline"] as Color, expected["transit_stop_outline"] as Color), "off.transit_outline") and ok
		ok = _check(_array_exact(palette["transit_lines"], expected["transit_lines"]), "off.transit_lines") and ok
		ok = _check(_dict_exact(palette["sites"], Minimap.SITE_COLORS), "off.site_literals") and ok
		ok = _check(_dict_exact(palette["home_states"], Minimap.HOME_STATE_COLORS), "off.home_literals") and ok
		ok = _check(_dict_exact(palette["zones"], Minimap.ZONE_COLORS), "off.zone_literals") and ok
	return ok


func _mode_categories(mode: String) -> Dictionary:
	var palette := OverlayPalette.minimap(mode)
	return {
		"road": [_color_sig(palette["road"] as Color)],
		"one_way": [_color_sig(palette["one_way"] as Color)],
		"road_context": [
			_color_sig(palette["road_context"] as Color),
			_color_sig(palette["road_context_zones"] as Color),
			_color_sig(palette["road_context_regions"] as Color),
		],
		"kinds": _dict_sig(palette["kinds"]),
		"construction": [_color_sig(palette["construction"] as Color)],
		"events": [
			_color_sig(palette["event_active"] as Color),
			_color_sig(palette["event_upcoming"] as Color),
		],
		"sites": _dict_sig(palette["sites"]),
		"home_states": _dict_sig(palette["home_states"]),
		"zones": _dict_sig(palette["zones"]),
		"district_fills": _colors_sig(palette["district_fills"]),
		"district_outlines": _colors_sig(palette["district_outlines"]),
		"settlement": [
			_color_sig(palette["settlement_fill"] as Color),
			_color_sig(palette["settlement_outline"] as Color),
		],
		"camera": [
			_color_sig(palette["camera"] as Color),
			_color_sig(palette["cone"] as Color),
			_color_sig(palette["focus"] as Color),
		],
		"traffic": [
			_colors_sig(palette["traffic_stops"]),
			_color_sig(palette["traffic_over"] as Color),
		],
		"transit_chrome": [
			_color_sig(palette["transit_casing"] as Color),
			_color_sig(palette["transit_stop_halo"] as Color),
			_color_sig(palette["transit_stop_outline"] as Color),
		],
		"transit_lines": _colors_sig(palette["transit_lines"]),
	}


func _invariants_ok() -> bool:
	var ok := true
	for mode in ColorMode.MODES:
		var palette := OverlayPalette.minimap(mode)
		for group in GROUP_THRESHOLDS.keys():
			var colors: Array = []
			var table = palette[group]
			if table is Dictionary:
				colors = _colors_of(table)
			else:
				colors = table
			var distance := _min_pair_distance(colors)
			ok = _check(
				distance >= float(GROUP_THRESHOLDS[group]) - 0.0001,
				"%s.%s.distinct:%.3f" % [mode, group, distance]
			) and ok
		# District fill/outline alpha and pair separation, settlement distinct.
		var fills: Array = palette["district_fills"]
		var outlines: Array = palette["district_outlines"]
		var styles_ok := fills.size() == 6 and outlines.size() == 6
		for index in 6:
			var fill: Color = fills[index]
			var outline: Color = outlines[index]
			styles_ok = styles_ok and is_equal_approx(fill.a, 0.30) \
				and is_equal_approx(outline.a, 0.96) and not _color_exact(fill, outline)
		ok = _check(styles_ok, "%s.district_styles" % mode) and ok
		var settlement_fill: Color = palette["settlement_fill"]
		var settlement_outline: Color = palette["settlement_outline"]
		ok = _check(
			is_equal_approx(settlement_fill.a, 0.14)
				and is_equal_approx(settlement_outline.a, 0.95)
				and not _color_exact(settlement_fill, settlement_outline),
			"%s.settlement_styles" % mode
		) and ok
		var settlement_distinct := true
		for color in fills + outlines:
			settlement_distinct = settlement_distinct \
				and _rgb_distance(settlement_outline, color as Color) >= 0.14
		ok = _check(settlement_distinct, "%s.settlement_distinct" % mode) and ok
		# Traffic ramp: distinct over tone, monotonic luminance, clear span.
		var stops: Array = palette["traffic_stops"]
		var over: Color = palette["traffic_over"]
		var ramp_ok := stops.size() == 3
		var previous := -1.0
		for stop in stops:
			var lum := ContrastAudit.relative_luminance(stop as Color)
			ramp_ok = ramp_ok and lum >= previous + 0.05 \
				and _rgb_distance(over, stop as Color) >= 0.15
			previous = lum
		ramp_ok = ramp_ok \
			and ContrastAudit.relative_luminance(stops[2] as Color) \
				- ContrastAudit.relative_luminance(stops[0] as Color) >= 0.30
		ok = _check(ramp_ok, "%s.traffic_ramp" % mode) and ok
		# Readable markers against the dark map square.
		var readable: Array = [palette["road"], palette["one_way"]]
		for key in ["kinds", "sites", "home_states", "zones"]:
			readable += _colors_of(palette[key])
		readable += fills + outlines
		readable.append(settlement_outline)
		readable.append(palette["camera"])
		readable.append(palette["focus"])
		readable += stops
		readable.append(over)
		readable += palette["transit_lines"]
		readable.append(palette["transit_stop_outline"])
		readable.append(palette["event_active"])
		readable.append(palette["event_upcoming"])
		var contrast := _min_contrast(readable)
		ok = _check(
			contrast >= TEXT_MIN_CONTRAST,
			"%s.map_contrast:%.2f" % [mode, contrast]
		) and ok
		var chrome_contrast := _min_contrast([
			palette["road_context"], palette["road_context_zones"],
			palette["road_context_regions"],
		])
		ok = _check(chrome_contrast >= 1.5, "%s.context_contrast" % mode) and ok
		ok = _check(
			_rgb_distance(palette["transit_stop_outline"] as Color,
				palette["transit_casing"] as Color) >= 0.40
				and ContrastAudit.relative_luminance(
					palette["transit_stop_outline"] as Color
				) > ContrastAudit.relative_luminance(
					palette["transit_casing"] as Color
				) + 0.30,
			"%s.transit_hierarchy" % mode
		) and ok
		ok = _check(
			_rgb_distance(palette["cone"] as Color, MAP_BG) >= 0.10
				and is_equal_approx((palette["cone"] as Color).a, 0.22),
			"%s.cone_alpha" % mode
		) and ok
		ok = _check(
			_rgb_distance(palette["one_way"] as Color, palette["road"] as Color) >= 0.20
				and is_equal_approx((palette["one_way"] as Color).a, 0.90),
			"%s.one_way_contrast" % mode
		) and ok
		ok = _check(
			_rgb_distance(palette["construction"] as Color, MAP_BG) >= 0.30
				and _rgb_distance(palette["construction"] as Color, palette["road"] as Color) >= 0.20
				and is_equal_approx((palette["construction"] as Color).a, 0.95),
			"%s.construction_contrast" % mode
		) and ok
		ok = _check(
			_rgb_distance(palette["event_active"] as Color, MAP_BG) >= 0.30
				and _rgb_distance(palette["event_upcoming"] as Color, MAP_BG) >= 0.30
				and _rgb_distance(palette["event_active"] as Color,
					palette["event_upcoming"] as Color) >= 0.30
				and _rgb_distance(palette["event_active"] as Color,
					palette["road"] as Color) >= 0.20
				and _rgb_distance(palette["event_upcoming"] as Color,
					palette["road"] as Color) >= 0.20
				and is_equal_approx((palette["event_active"] as Color).a, 0.98)
				and is_equal_approx((palette["event_upcoming"] as Color).a, 0.95),
			"%s.event_contrast" % mode
		) and ok
	# Every mode changes every minimap palette category.
	for category in _mode_categories("off").keys():
		var signatures := {}
		for mode in ColorMode.MODES:
			signatures[JSON.stringify(_mode_categories(mode)[category])] = true
		ok = _check(
			signatures.size() == ColorMode.MODES.size(),
			"category.%s.modes_unique" % str(category)
		) and ok
	return ok


func _expected_traffic_color(ratio: float, palette: Dictionary) -> Color:
	if ratio > 1.0:
		return palette["traffic_over"]
	var stops: Array = palette["traffic_stops"]
	var value := clampf(ratio, 0.0, 1.0)
	var last := stops.size() - 1
	var scaled := value * float(last)
	var index := clampi(floori(scaled), 0, maxi(last - 1, 0))
	if last == 0:
		return stops[0]
	return (stops[index] as Color).lerp(stops[index + 1] as Color, scaled - float(index))


func _layer_signature(panel, layer: String) -> String:
	var parts: Array[String] = ["layer=" + layer]
	parts.append("state=" + JSON.stringify(panel.layer_state()))
	parts.append("legend=" + panel.layer_legend_text())
	match layer:
		Minimap.LAYER_BASE:
			parts.append("road=" + _color_sig(panel._palette["road"]))
			parts.append("one_way=" + _color_sig(panel._palette["one_way"]))
			parts.append("construction=" + _color_sig(panel._palette["construction"]))
			parts.append("camera=" + _color_sig(panel._palette["camera"]))
			parts.append("cone=" + _color_sig(panel._palette["cone"]))
			parts.append("focus=" + _color_sig(panel._palette["focus"]))
			for kind in ["home", "work", "civic"]:
				parts.append("kind.%s=%s" % [kind, _color_sig(panel._kind_color(kind))])
		Minimap.LAYER_SERVICES:
			parts.append("context=" + _color_sig(panel._palette["road_context"]))
			for site in panel._service_sites:
				parts.append("site.%s=%s" % [
					str(site["kind"]), _color_sig(site["color"] as Color)
				])
			for home in panel._service_homes:
				parts.append("home.%s=%s" % [
					str(home["state"]), _color_sig(home["color"] as Color)
				])
		Minimap.LAYER_TRAFFIC:
			parts.append("context=" + _color_sig(panel._palette["road_context"]))
			parts.append("stops=" + _colors_sig(panel._palette["traffic_stops"]))
			parts.append("over=" + _color_sig(panel._palette["traffic_over"]))
			for edge in panel._traffic_edges:
				parts.append("edge=%.4f:%s" % [
					float(edge["ratio"]), _color_sig(edge["color"] as Color)
				])
		Minimap.LAYER_ZONES:
			parts.append("context=" + _color_sig(panel._palette["road_context_zones"]))
			for cell in panel._zone_cells:
				parts.append("zone.%s=%s" % [
					str(cell["kind"]), _color_sig(cell["color"] as Color)
				])
		Minimap.LAYER_DISTRICTS:
			parts.append("context=" + _color_sig(panel._palette["road_context_regions"]))
			for policy in panel._district_policies:
				parts.append("policy=%s/%s" % [
					_color_sig(policy["color"] as Color),
					_color_sig(policy["outline"] as Color),
				])
			for settlement in panel._settlement_regions:
				parts.append("settlement=%s/%s" % [
					_color_sig(settlement["color"] as Color),
					_color_sig(settlement["outline"] as Color),
				])
		Minimap.LAYER_TRANSIT:
			parts.append("context=" + _color_sig(panel._palette["road_context_regions"]))
			parts.append("chrome=%s/%s/%s" % [
				_color_sig(panel._palette["transit_casing"]),
				_color_sig(panel._palette["transit_stop_halo"]),
				_color_sig(panel._palette["transit_stop_outline"]),
			])
			for line in panel._transit_lines:
				parts.append("line.%d=%s" % [
					int(line["id"]), _color_sig(line["color"] as Color)
				])
			for stop in panel._transit_stops:
				parts.append("stop.%d=%s" % [
					int(stop["line_id"]), _color_sig(stop["color"] as Color)
				])
			for segment in panel._transit_segments:
				parts.append("segment.%d=%s" % [
					int(segment["line_id"]), _color_sig(segment["color"] as Color)
				])
		Minimap.LAYER_EVENTS:
			parts.append("context=" + _color_sig(panel._palette["road_context_regions"]))
			for marker in panel._event_markers:
				parts.append("event.%d=%s/%s/%s" % [
					int(marker["id"]), str(marker["status"]), str(marker["kind"]),
					_color_sig(marker["color"] as Color),
				])
	return "\n".join(parts)


func _state_only(panel) -> String:
	return JSON.stringify(panel.layer_state()) + "|" + panel.layer_legend_text()


func _check_layer_palette(panel, mode: String, layer: String) -> bool:
	var ok := true
	var palette := OverlayPalette.minimap(mode)
	match layer:
		Minimap.LAYER_BASE:
			ok = _check(
				_color_exact(panel._kind_color("home"), palette["kinds"]["home"])
					and _color_exact(panel._kind_color("work"), palette["kinds"]["work"])
					and _color_exact(panel._kind_color("civic"), palette["kinds"]["civic"])
					and _color_exact(panel._kind_color("other"), palette["kinds"]["civic"]),
				"%s.%s.kind_colors" % [mode, layer]) and ok
			ok = _check(_color_exact(panel._palette["road"], palette["road"])
				and _color_exact(panel._palette["one_way"], palette["one_way"])
				and _color_exact(panel._palette["construction"], palette["construction"])
				and _color_exact(panel._palette["camera"], palette["camera"])
				and _color_exact(panel._palette["cone"], palette["cone"])
				and _color_exact(panel._palette["focus"], palette["focus"])
				and _color_exact(panel._palette["road_context"], palette["road_context"])
				and _color_exact(panel._palette["road_context_zones"],
					palette["road_context_zones"])
				and _color_exact(panel._palette["road_context_regions"],
					palette["road_context_regions"]),
				"%s.%s.base_colors" % [mode, layer]) and ok
		Minimap.LAYER_SERVICES:
			var sites_ok: bool = panel._service_sites.size() == 3 \
				and panel._service_homes.size() == 2
			for site in panel._service_sites:
				sites_ok = sites_ok and _color_exact(
					site["color"], palette["sites"][str(site["kind"])]
				)
			for home in panel._service_homes:
				sites_ok = sites_ok and _color_exact(
					home["color"], palette["home_states"][str(home["state"])]
				)
			ok = _check(sites_ok, "%s.%s.site_home_colors" % [mode, layer]) and ok
		Minimap.LAYER_TRAFFIC:
			var traffic_ok: bool = panel._traffic_edges.size() == 2
			var saw_over := false
			var saw_ramp := false
			for edge in panel._traffic_edges:
				var expected := _expected_traffic_color(float(edge["ratio"]), palette)
				traffic_ok = traffic_ok and _color_exact(edge["color"], expected)
				saw_over = saw_over or _color_exact(
					edge["color"], palette["traffic_over"]
				)
				saw_ramp = saw_ramp or float(edge["ratio"]) <= 1.0
			ok = _check(traffic_ok and saw_over and saw_ramp,
				"%s.%s.traffic_colors" % [mode, layer]) and ok
		Minimap.LAYER_ZONES:
			var zones_ok: bool = panel._zone_cells.size() == 4
			for cell in panel._zone_cells:
				zones_ok = zones_ok and _color_exact(
					cell["color"], palette["zones"][str(cell["kind"])]
				)
			ok = _check(zones_ok, "%s.%s.zone_colors" % [mode, layer]) and ok
		Minimap.LAYER_DISTRICTS:
			var districts_ok: bool = panel._district_policies.size() == 2 \
				and panel._settlement_regions.size() == 2
			var fills: Array = palette["district_fills"]
			var outlines: Array = palette["district_outlines"]
			for index in panel._district_policies.size():
				var policy: Dictionary = panel._district_policies[index]
				districts_ok = districts_ok \
					and _color_exact(policy["color"], fills[index % fills.size()]) \
					and _color_exact(policy["outline"], outlines[index % outlines.size()])
			for settlement in panel._settlement_regions:
				districts_ok = districts_ok \
					and _color_exact(settlement["color"], palette["settlement_fill"]) \
					and _color_exact(settlement["outline"], palette["settlement_outline"])
			ok = _check(districts_ok, "%s.%s.district_colors" % [mode, layer]) and ok
		Minimap.LAYER_TRANSIT:
			var lines: Array = palette["transit_lines"]
			var transit_ok: bool = panel._transit_lines.size() == 2 \
				and panel._transit_stops.size() == 5 \
				and panel._transit_segments.size() == 3 \
				and not lines.is_empty()
			if not lines.is_empty():
				for line in panel._transit_lines:
					var line_id := int(line["id"])
					var expected: Color = lines[(maxi(line_id, 1) - 1) % lines.size()]
					transit_ok = transit_ok and _color_exact(line["color"], expected)
				for stop in panel._transit_stops:
					var stop_id := int(stop["line_id"])
					var stop_expected: Color = lines[
						(maxi(stop_id, 1) - 1) % lines.size()
					]
					transit_ok = transit_ok and _color_exact(
						stop["color"], stop_expected
					)
				for segment in panel._transit_segments:
					var segment_id := int(segment["line_id"])
					var segment_expected: Color = lines[
						(maxi(segment_id, 1) - 1) % lines.size()
					]
					transit_ok = transit_ok and _color_exact(
						segment["color"], segment_expected
					)
			ok = _check(transit_ok, "%s.%s.transit_colors" % [mode, layer]) and ok
			ok = _check(
				_color_exact(panel.transit_line_color(1), lines[0])
					and _color_exact(panel.transit_line_color(2), lines[1])
					and _color_exact(panel.transit_line_color(7), lines[0])
					and _color_exact(panel.transit_line_color(0), lines[0]),
				"%s.%s.transit_line_wrap" % [mode, layer]
			) and ok
		Minimap.LAYER_EVENTS:
			var event_ok: bool = panel._event_markers.size() == 2 \
				and panel._event_markers[0]["status"] == "active" \
				and panel._event_markers[1]["status"] == "upcoming"
			if event_ok:
				event_ok = _color_exact(
					panel._event_markers[0]["color"], palette["event_active"]
				) and _color_exact(
					panel._event_markers[1]["color"], palette["event_upcoming"]
				)
			ok = _check(
				event_ok
					and _color_exact(panel._palette["event_active"], palette["event_active"])
					and _color_exact(panel._palette["event_upcoming"], palette["event_upcoming"]),
				"%s.%s.event_colors" % [mode, layer]
			) and ok
	return ok


func _fixture_panel_checks() -> bool:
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
	ok = _check(panel.palette_mode() == "off", "panel.initial_off") and ok
	ok = _check(panel.set_palette_mode("bogus") == "off", "panel.sanitize_unknown") and ok
	ok = _check(panel.set_palette_mode(null) == "off", "panel.sanitize_null") and ok

	# Baseline snapshots for all seven layers in `off`.
	var baseline := {}
	var baseline_states := {}
	for layer in Minimap.LAYER_ORDER:
		panel.set_layer(layer)
		baseline[layer] = _layer_signature(panel, layer)
		baseline_states[layer] = _state_only(panel)
		ok = _check_layer_palette(panel, "off", layer) and ok
	panel.set_layer("base")
	ok = _check(_color_exact(panel._kind_color("home"), Minimap.HOME_COLOR)
		and _color_exact(panel._kind_color("work"), Minimap.WORK_COLOR)
		and _color_exact(panel._kind_color("civic"), Minimap.CIVIC_COLOR),
		"panel.off_kind_literals") and ok

	# The Events signature names status, kind, and color for every marker. A
	# dropped format argument used to leave the raw `%` template in the
	# signature while the engine logged "String formatting error".
	panel.set_layer(Minimap.LAYER_EVENTS)
	var event_lines := 0
	for line in _layer_signature(panel, Minimap.LAYER_EVENTS).split("\n"):
		if not line.begins_with("event."):
			continue
		event_lines += 1
		var parts := line.split("=", true, 1)
		ok = _check(
			parts.size() == 2
				and not line.contains("%")
				and str(parts[1]).split("/").size() == 3,
			"events.signature_fields"
		) and ok
	ok = _check(event_lines == panel._event_markers.size(), "events.signature_count") and ok
	panel.set_layer("base")

	# All five modes across all seven layers; non-off changes and preserves state.
	var layer_mode_sigs := {}
	for layer in Minimap.LAYER_ORDER:
		layer_mode_sigs[layer] = {}
	for mode in ColorMode.MODES:
		ok = _check(panel.set_palette_mode(mode) == mode, "%s.set" % mode) and ok
		ok = _check(panel.palette_mode() == mode, "%s.mode" % mode) and ok
		for layer in Minimap.LAYER_ORDER:
			panel.set_layer(layer)
			var sig := _layer_signature(panel, layer)
			layer_mode_sigs[layer][sig] = true
			ok = _check(_state_only(panel) == baseline_states[layer],
				"%s.%s.state_preserved" % [mode, layer]) and ok
			if mode == "off":
				ok = _check(sig == baseline[layer],
					"%s.%s.off_exact" % [mode, layer]) and ok
			else:
				ok = _check(sig != baseline[layer],
					"%s.%s.changed" % [mode, layer]) and ok
			ok = _check_layer_palette(panel, mode, layer) and ok
	for layer in Minimap.LAYER_ORDER:
		ok = _check(
			(layer_mode_sigs[layer] as Dictionary).size() == ColorMode.MODES.size(),
			"%s.all_modes_distinct" % layer
		) and ok

	# Focus style follows the mode and off restores the shipped focus color.
	for mode in ColorMode.MODES:
		panel.set_palette_mode(mode)
		var expected_focus: Color = OverlayPalette.minimap(mode)["focus"]
		ok = _check(_color_exact(
			panel._layer_button.get_theme_color("font_focus_color"), expected_focus
		), "%s.focus_button_color" % mode) and ok
	panel.set_palette_mode("off")

	# Live switching on each layer never calls a source or drops the layer.
	for layer in Minimap.LAYER_ORDER:
		panel.set_palette_mode("off")
		panel.set_layer(layer)
		var before_counts := _calls_sig()
		ok = _check(panel.set_palette_mode("protanopia") == "protanopia",
			"live.%s.set" % layer) and ok
		ok = _check(_calls_sig() == before_counts, "live.%s.no_reads" % layer) and ok
		ok = _check(panel.layer() == layer, "live.%s.layer_kept" % layer) and ok
		ok = _check_layer_palette(panel, "protanopia", layer) and ok
		ok = _check(panel.set_palette_mode("off") == "off",
			"live.%s.off" % layer) and ok
		ok = _check(_calls_sig() == before_counts, "live.%s.off_no_reads" % layer) and ok
		ok = _check(_layer_signature(panel, layer) == baseline[layer],
			"live.%s.off_restored" % layer) and ok
		# Same-mode switch is a no-op and unknown values sanitize to off.
		ok = _check(panel.set_palette_mode("off") == "off"
			and _calls_sig() == before_counts, "live.%s.off_noop" % layer) and ok

	# Off restores the exact full baseline after a mode cycle.
	for mode in ["high_contrast", "protanopia", "deuteranopia", "tritanopia", "off"]:
		panel.set_palette_mode(mode)
	for layer in Minimap.LAYER_ORDER:
		panel.set_layer(layer)
		ok = _check(_layer_signature(panel, layer) == baseline[layer],
			"restore.%s" % layer) and ok

	# Zoom/pan/view, layer cycling, toggle hide/show, and focus stay intact.
	panel.set_layer("base")
	panel.set_zoom(2.0)
	panel._pan = Vector2(12.0, -8.0)
	panel._apply_view()
	var zoom_before: float = panel.zoom()
	var pan_before: Vector2 = panel.pan_offset()
	var view_before: Rect2 = panel.view_rect()
	panel.set_palette_mode("deuteranopia")
	ok = _check(is_equal_approx(panel.zoom(), zoom_before)
		and panel.pan_offset().is_equal_approx(pan_before)
		and panel.view_rect() == view_before
		and panel.layer() == "base",
		"view.preserved_on_mode") and ok
	ok = _check(panel.cycle_layer() == "services", "view.cycle_layer") and ok
	ok = _check(panel.palette_mode() == "deuteranopia", "view.mode_after_cycle") and ok
	panel.set_open(false)
	ok = _check(not panel.is_open() and not panel.visible, "toggle.closed") and ok
	panel.set_palette_mode("tritanopia")
	panel.set_open(true)
	ok = _check(panel.is_open() and panel.visible
		and panel.palette_mode() == "tritanopia"
		and panel.layer() == "services", "toggle.restored_mode_layer") and ok
	panel.set_layer("transit")
	ok = _check_layer_palette(panel, "tritanopia", "transit") and ok
	ok = _check(panel.reset_view() and panel.is_default_view(), "view.reset") and ok

	ok = _check(_digest() == digest_before, "readonly.sources_digest") and ok
	ok = _check(_digest() == digest_before, "readonly.panel_sources") and ok

	# Missing/empty layers still sanitize mode changes without inventing data.
	_services = {}
	_utilities = {}
	panel.set_palette_mode("high_contrast")
	panel.set_layer("services")
	ok = _check(not bool(panel.layer_state().get("available", true))
		and panel.layer_legend_text().contains("—")
		and not panel.layer_legend_text().contains("!base.ui."),
		"empty.services_still_unavailable") and ok

	# EN/DE copy is unchanged by color mode and has no missing keys.
	panel.set_palette_mode("off")
	i18n.set_locale("de")
	panel._apply_text()
	panel.set_layer("transit")
	var de_legend: String = panel.layer_legend_text()
	ok = _check(not de_legend.is_empty()
		and not de_legend.contains("!base.ui.")
		and de_legend.contains("Nahverkehr:"),
		"i18n.de_transit") and ok
	i18n.set_locale("en")
	panel._apply_text()
	panel.set_layer("transit")
	var en_legend: String = panel.layer_legend_text()
	ok = _check(not en_legend.is_empty()
		and not en_legend.contains("!base.ui.")
		and en_legend.contains("Transit:"),
		"i18n.en_transit") and ok
	ok = _check(panel.hint_text().contains("L: layer")
		and panel.title_text() == i18n.t("base.ui.minimap.title"),
		"i18n.copy_intact") and ok

	panel.set_palette_mode("off")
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
	ok = _check(str(minimap.palette_mode()) == "off", "world.minimap_off") and ok
	minimap.set_open(true)
	minimap.set_layer("transit")
	minimap.refresh()
	var before_layer_state: Dictionary = minimap.layer_state()
	ok = _check(bool(before_layer_state.get("available", false)), "world.transit_available") and ok
	var baseline_sig := _layer_signature(minimap, "transit")
	var baseline_state := _state_only(minimap)
	var baseline_checksums := _checksums()
	var save_path := str(_world.save_path)
	var save_existed := save_path != "" and FileAccess.file_exists(save_path)
	var save_text := FileAccess.get_file_as_string(save_path) if save_existed else ""
	ok = _check(save_path == "" or not save_existed, "world.no_baseline_save") and ok

	# Live color-mode path: MenuSettings -> world `_process` sync -> minimap.
	for mode in ColorMode.MODES:
		if mode == "off":
			continue
		MenuSettings.apply_color_mode(mode)
		paused = true
		_world._process(0.0)
		paused = false
		ok = _check(MenuSettings.color_mode == mode
			and str(_world.overlay_palette_mode()) == mode
			and str(minimap.palette_mode()) == mode,
			"world.%s.live_mode" % mode) and ok
		ok = _check(minimap.layer() == "transit"
			and _state_only(minimap) == baseline_state,
			"world.%s.layer_state_kept" % mode) and ok
		ok = _check(_layer_signature(minimap, "transit") != baseline_sig,
			"world.%s.recolored" % mode) and ok
		ok = _check(_layer_signature(minimap, "transit").contains(
			_color_sig(OverlayPalette.minimap(mode)["transit_lines"][0] as Color)
		), "world.%s.line_color" % mode) and ok
		ok = _check(_checksums() == baseline_checksums,
			"world.%s.readonly" % mode) and ok
		ok = _check(not _world._sync_overlay_palette_mode(),
			"world.%s.same_mode_noop" % mode) and ok
		ok = _check(not FileAccess.file_exists(save_path) or
			FileAccess.get_file_as_string(save_path) == save_text,
			"world.%s.save_unchanged" % mode) and ok
	# Reset off restores exact baseline and all seven layers cycle with mode kept.
	MenuSettings.apply_color_mode("off")
	paused = true
	_world._process(0.0)
	paused = false
	ok = _check(str(minimap.palette_mode()) == "off"
		and _layer_signature(minimap, "transit") == baseline_sig,
		"world.reset_off_baseline") and ok
	ok = _check(_checksums() == baseline_checksums, "world.reset_readonly") and ok
	minimap.set_layer("base")
	var sequence: Array = []
	for _index in 7:
		sequence.append(minimap.cycle_layer())
	ok = _check(
		sequence == ["services", "traffic", "zones", "districts", "transit", "events", "base"],
		"world.cycle_layers"
	) and ok
	for mode in ["protanopia", "tritanopia"]:
		MenuSettings.apply_color_mode(mode)
		ok = _check(_world._sync_overlay_palette_mode()
			and str(minimap.palette_mode()) == mode,
			"world.%s.sync" % mode) and ok
		ok = _check(_checksums() == baseline_checksums,
			"world.%s.sync_readonly" % mode) and ok
	# Photo mode hides and restores the open minimap while retaining mode/layer.
	MenuSettings.apply_color_mode("off")
	_world._sync_overlay_palette_mode()
	minimap.set_open(true)
	minimap.set_layer("transit")
	_world._update_hud()
	var was_visible: bool = minimap.visible
	ok = _check(_world._enter_photo_mode(), "world.photo_enter") and ok
	ok = _check(_world.photo_mode.is_active(), "world.photo_active") and ok
	ok = _check(not minimap.visible, "world.photo_hidden") and ok
	MenuSettings.apply_color_mode("protanopia")
	_world._sync_overlay_palette_mode()
	ok = _check(str(minimap.palette_mode()) == "protanopia", "world.photo_mode_switched") and ok
	ok = _check(not minimap.visible and minimap.layer() == "transit", "world.photo_still_hidden") and ok
	ok = _check(_checksums() == baseline_checksums, "world.photo_readonly_hidden") and ok
	ok = _check(_world._exit_photo_mode(), "world.photo_exit") and ok
	ok = _check(not _world.photo_mode.is_active(), "world.photo_inactive") and ok
	ok = _check(minimap.visible == was_visible
		and minimap.layer() == "transit"
		and str(minimap.palette_mode()) == "protanopia",
		"world.photo_restored_state") and ok
	ok = _check(_layer_signature(minimap, "transit").contains(
		_color_sig(OverlayPalette.minimap("protanopia")["transit_lines"][0] as Color)
	), "world.photo_restored_palette") and ok
	ok = _check(_checksums() == baseline_checksums, "world.photo_readonly_restored") and ok
	ok = _check(_world._toggle_minimap() == false and not minimap.is_open(),
		"world.toggle_closed") and ok
	ok = _check(_world._toggle_minimap() == true and minimap.is_open()
		and minimap.layer() == "transit"
		and str(minimap.palette_mode()) == "protanopia",
		"world.toggle_restored") and ok
	MenuSettings.apply_color_mode("off")
	_world._sync_overlay_palette_mode()
	ok = _check(str(minimap.palette_mode()) == "off", "world.final_off") and ok
	ok = _check(_checksums() == baseline_checksums, "world.final_readonly") and ok
	ok = _check(save_path == "" or FileAccess.file_exists(save_path) == save_existed,
		"world.final_save_state") and ok
	ok = _check(save_path == "" or not save_existed
		or FileAccess.get_file_as_string(save_path) == save_text,
		"world.final_save_bytes") and ok
	minimap.set_open(false)
	_world.queue_free()
	await process_frame
	return ok


func _run() -> void:
	MenuSettings.apply_reduced_motion(true)
	_check(_off_exact_checks(), "off.palette_exact")
	_check(_invariants_ok(), "invariants")
	await _fixture_panel_checks()
	await _world_checks()
	MenuSettings.apply_color_mode("off")
