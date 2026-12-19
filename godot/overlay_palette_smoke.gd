extends SceneTree

## Headless contract for the mode-aware world overlay/marker palette helper.
##
## Verifies:
##   * `off` is the exact shipped baseline for the helper tables and the real
##     world overlays/materials/legends (exact color equality, not approx);
##   * each non-off mode visibly changes every palette category and the live
##     world nodes/materials;
##   * distinctness, contrast vs the dark HUD panel, and ramp luminance/alpha
##     invariants hold in all five modes;
##   * switching via `MenuSettings.apply_color_mode` + the world's paused
##     `_process` live sync path updates overlays without touching stores,
##     saves, or checksums;
##   * photo mode hide + mode switch + restore, then reset to off, reproduces
##     the exact baseline deterministically.
##
## Usage (wrapped by scripts/smoke_overlay_palette.sh):
##   godot --headless --path godot -s res://overlay_palette_smoke.gd

const ColorMode = preload("res://color_mode.gd")
const ContrastAudit = preload("res://contrast_audit.gd")
const MenuSettings = preload("res://menu_settings.gd")
const OverlayPalette = preload("res://overlay_palette.gd")
const DemandHints = preload("res://demand_hints.gd")
const LandValueOverlay = preload("res://land_value_overlay.gd")
const UtilityLines = preload("res://utility_lines.gd")
const BusLines = preload("res://bus_lines.gd")
const BusMarkers = preload("res://bus_markers.gd")
const PedestrianOverlay = preload("res://pedestrian_overlay.gd")

const SEED := 2026
const PANEL_BG := Color(0.05, 0.06, 0.08)
const CELLS := {
	"residential": Vector2i(45, 29),
	"commercial": Vector2i(46, 29),
	"industrial": Vector2i(47, 29),
	"park": Vector2i(48, 29),
}

var _checks := 0
var _failures: PackedStringArray = []
var _world
var _type_PackedInt32Array := 0


func _initialize() -> void:
	await _run()
	if _failures.is_empty():
		print(
			"OVERLAY_PALETTE status=ok checks=%d modes=5 off=1 live=1 invariants=1 photo=1 readonly=1 i18n=1"
			% _checks
		)
		quit(0)
		return
	for failure in _failures:
		printerr("OVERLAY_PALETTE_FAIL %s" % failure)
	print(
		"OVERLAY_PALETTE status=error checks=%d problem=%s"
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


func _dict_exact(actual: Dictionary, expected: Dictionary) -> bool:
	if actual.size() != expected.size():
		return false
	for key in expected.keys():
		if not actual.has(key):
			return false
		if not _color_exact(actual[key] as Color, expected[key] as Color):
			return false
	return true


func _array_exact(actual: Array, expected: Array) -> bool:
	if actual.size() != expected.size():
		return false
	for index in actual.size():
		if not _color_exact(actual[index] as Color, expected[index] as Color):
			return false
	return true


func _rgb_distance(a: Color, b: Color) -> float:
	var dr := a.r - b.r
	var dg := a.g - b.g
	var db := a.b - b.b
	return sqrt(dr * dr + dg * dg + db * db)


func _luminance(color: Color) -> float:
	return 0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b


func _colors_of(table: Dictionary) -> Array[Color]:
	var out: Array[Color] = []
	for key in table.keys():
		out.append(table[key] as Color)
	return out


func _min_pair_distance(colors: Array[Color]) -> float:
	var best := INF
	for i in colors.size():
		for j in range(i + 1, colors.size()):
			best = minf(best, _rgb_distance(colors[i], colors[j]))
	return best if colors.size() >= 2 else 0.0


func _min_contrast(colors: Array[Color]) -> float:
	var best := INF
	for color in colors:
		best = minf(best, ContrastAudit.ratio(color, PANEL_BG))
	return best if not colors.is_empty() else 0.0


func _cat_sig(value) -> String:
	if value is Dictionary:
		var keys: Array = value.keys()
		keys.sort()
		var parts: Array[String] = []
		for key in keys:
			parts.append("%s=%s" % [str(key), _color_sig(value[key] as Color)])
		return "{" + ",".join(parts) + "}"
	if value is Array:
		var parts: Array[String] = []
		for color in value:
			parts.append(_color_sig(color as Color))
		return "[" + ",".join(parts) + "]"
	return str(value)


func _color_sig(color: Color) -> String:
	return "%.6f,%.6f,%.6f,%.6f" % [color.r, color.g, color.b, color.a]


func _palette_categories(mode: String) -> Dictionary:
	return {
		"service_networks": OverlayPalette.service_networks(mode),
		"service_homes": OverlayPalette.service_homes(mode),
		"tourism": OverlayPalette.tourism_markers(mode),
		"zone": OverlayPalette.zone_colors(mode),
		"zone_heat": OverlayPalette.zone_heat(mode),
		"zone_preview": OverlayPalette.zone_preview(mode),
		"zone_lots": OverlayPalette.zone_lots(mode),
		"land_value": OverlayPalette.land_value_levels(mode),
		"road_tiers": OverlayPalette.road_tiers(mode),
		"road_access": OverlayPalette.road_access(mode),
		"utility_lines": OverlayPalette.utility_lines(mode),
		"pedestrian": OverlayPalette.pedestrian(mode),
		"bus_ghost": OverlayPalette.bus_ghost(mode),
		"demand_ramp": OverlayPalette.demand_ramp(mode),
		"heatmap_ramp": OverlayPalette.heatmap_ramp(mode),
		"transit_lines": OverlayPalette.transit_lines(mode),
		"bus_markers": OverlayPalette.bus_markers(mode),
		"traffic_materials": OverlayPalette.traffic_materials(mode),
	}


func _off_palette_exact() -> bool:
	var ok := true
	ok = _check(_dict_exact(OverlayPalette.service_networks("off"), {
		"water": Color(0.24, 0.60, 1.0, 0.30),
		"power": Color(1.0, 0.84, 0.28, 0.30),
		"school": Color(0.42, 0.90, 0.52, 0.30),
		"clinic": Color(0.95, 0.55, 0.85, 0.30),
		"fire": Color(1.0, 0.40, 0.30, 0.30),
		"police": Color(0.55, 0.60, 1.0, 0.30),
	}), "off.service_networks") and ok
	ok = _check(_dict_exact(OverlayPalette.service_homes("off"), {
		"served": Color(0.36, 0.88, 0.48, 0.85),
		"unserved": Color(0.95, 0.28, 0.28, 0.90),
		"no_coverage": Color(0.78, 0.78, 0.78, 0.55),
	}), "off.service_homes") and ok
	ok = _check(_dict_exact(OverlayPalette.tourism_markers("off"), {
		"landmark": Color(1.0, 0.84, 0.28, 0.85),
		"park": Color(0.36, 0.88, 0.48, 0.85),
		"civic": Color(0.72, 0.55, 1.0, 0.85),
		"lodging": Color(0.24, 0.60, 1.0, 0.85),
	}), "off.tourism") and ok
	ok = _check(_dict_exact(OverlayPalette.zone_colors("off"), {
		"residential": Color(0.35, 0.86, 0.45, 0.38),
		"commercial": Color(0.35, 0.62, 1.0, 0.38),
		"industrial": Color(1.0, 0.72, 0.30, 0.38),
		"park": Color(0.20, 0.85, 0.72, 0.38),
	}), "off.zone") and ok
	ok = _check(_dict_exact(OverlayPalette.zone_heat("off"), {
		"demand": Color(0.30, 0.90, 0.45, 0.26),
		"balanced": Color(1.0, 0.78, 0.25, 0.24),
		"over": Color(0.95, 0.28, 0.24, 0.26),
	}), "off.zone_heat") and ok
	ok = _check(_dict_exact(OverlayPalette.zone_preview("off"), {
		"erase": Color(0.92, 0.92, 0.92, 0.5),
		"invalid": Color(1.0, 0.22, 0.18, 0.72),
	}), "off.zone_preview") and ok
	ok = _check(_dict_exact(OverlayPalette.land_value_levels("off"), {
		"low": Color(0.62, 0.28, 0.78, 0.46),
		"fair": Color(0.22, 0.58, 0.88, 0.46),
		"high": Color(0.99, 0.82, 0.24, 0.52),
	}), "off.land_value") and ok
	ok = _check(_dict_exact(OverlayPalette.road_tiers("off"), {
		"dirt": Color(0.48, 0.36, 0.24),
		"paved": Color(0.42, 0.44, 0.47),
		"avenue": Color(0.12, 0.13, 0.15),
		"avenue_line": Color(0.92, 0.78, 0.22),
	}), "off.road_tiers") and ok
	ok = _check(_dict_exact(OverlayPalette.road_access("off"), {
		"connected": Color(0.32, 0.86, 0.46, 0.92),
		"no_road": Color(0.96, 0.27, 0.24, 0.95),
		"isolated_road": Color(0.93, 0.35, 0.95, 0.95),
		"road_main": Color(0.70, 0.76, 0.84, 0.42),
		"road_isolated": Color(1.0, 0.22, 0.16, 0.88),
	}), "off.road_access") and ok
	ok = _check(_dict_exact(OverlayPalette.utility_lines("off"), {
		"water": Color(0.25, 0.65, 0.95),
		"power": Color(0.95, 0.8, 0.25),
	}), "off.utility_lines") and ok
	ok = _check(_dict_exact(OverlayPalette.pedestrian("off"), {
		"footpath": Color(0.88, 0.82, 0.66, 0.55),
		"shortcut": Color(1.0, 0.68, 0.15, 0.72),
		"highlight": Color(1.0, 0.88, 0.30, 0.96),
	}), "off.pedestrian") and ok
	ok = _check(_dict_exact(OverlayPalette.zone_lots("off"), {
		"residential": Color(0.25, 0.75, 0.35, 0.30),
		"commercial": Color(0.25, 0.5, 0.95, 0.30),
		"industrial": Color(0.95, 0.55, 0.2, 0.30),
	}), "off.zone_lots") and ok
	ok = _check(_array_exact(OverlayPalette.demand_ramp("off"), DemandHints.RAMP_STOPS), "off.demand_ramp") and ok
	ok = _check(_array_exact(OverlayPalette.transit_lines("off"), BusLines.LINE_PALETTE), "off.transit_lines") and ok
	ok = _check(_array_exact(OverlayPalette.bus_markers("off"), BusMarkers.COLOR_LINES), "off.bus_markers") and ok
	ok = _check(_array_exact(OverlayPalette.traffic_materials("off"), [
		Color(0.85, 0.2, 0.2), Color(0.2, 0.5, 0.85),
		Color(0.95, 0.8, 0.2), Color(0.9, 0.9, 0.9),
	]), "off.traffic_materials") and ok
	ok = _check(_array_exact(OverlayPalette.heatmap_ramp("off"), [
		Color(0.267, 0.004, 0.329, 0.62),
		Color(0.255, 0.267, 0.529, 0.644),
		Color(0.165, 0.471, 0.557, 0.668),
		Color(0.133, 0.659, 0.518, 0.692),
		Color(0.478, 0.820, 0.318, 0.716),
		Color(0.992, 0.906, 0.145, 0.74),
	]), "off.heatmap_ramp") and ok
	return ok


func _ramp_ok(stops: Array, min_alpha: float, max_alpha: float, label: String) -> bool:
	var ok := true
	ok = _check(stops.size() >= 5, label + ".size") and ok
	if stops.size() < 2:
		return false
	var alpha_ok := true
	var finite_ok := true
	for stop in stops:
		var color: Color = stop as Color
		alpha_ok = alpha_ok and color.a >= min_alpha - 0.0005 and color.a <= max_alpha + 0.0005
		finite_ok = finite_ok and is_finite(color.r) and is_finite(color.g) \
			and is_finite(color.b) and is_finite(color.a)
	ok = _check(alpha_ok, label + ".alpha") and ok
	ok = _check(finite_ok, label + ".finite") and ok
	var adjacent_ok := true
	for index in range(stops.size() - 1):
		adjacent_ok = adjacent_ok \
			and not _color_exact(stops[index] as Color, stops[index + 1] as Color) \
			and _rgb_distance(stops[index] as Color, stops[index + 1] as Color) > 0.02
	ok = _check(adjacent_ok, label + ".adjacent") and ok
	ok = _check(
		not _color_exact(stops[0] as Color, stops[stops.size() - 1] as Color),
		label + ".endpoints_differ"
	) and ok
	var luminance_ok := true
	var previous := -1.0
	for sample in range(33):
		var color := OverlayPalette.sample_ramp(stops, float(sample) / 32.0)
		var value := _luminance(color)
		if value < previous - 0.0001:
			luminance_ok = false
		previous = value
	ok = _check(luminance_ok, label + ".monotonic_luminance") and ok
	var first_l := _luminance(stops[0] as Color)
	var last_l := _luminance(stops[stops.size() - 1] as Color)
	ok = _check(last_l - first_l >= 0.40, label + ".luminance_gap") and ok
	return ok


func _invariants_ok() -> bool:
	var ok := true
	var marker_keys := [
		"service_networks", "service_homes", "tourism", "zone", "zone_heat",
		"zone_preview", "zone_lots", "land_value", "road_tiers", "road_access",
		"utility_lines", "pedestrian", "bus_ghost",
	]
	for mode in ColorMode.MODES:
		var categories := _palette_categories(mode)
		var min_dist := INF
		var min_contrast := INF
		for key in marker_keys:
			var table: Dictionary = categories[key]
			var colors := _colors_of(table)
			var distance := _min_pair_distance(colors)
			if key != "bus_ghost":
				min_dist = minf(min_dist, distance)
			if key != "road_tiers":
				min_contrast = minf(min_contrast, _min_contrast(colors))
			var threshold := 0.08 if key == "bus_ghost" else 0.09
			ok = _check(distance >= threshold, "%s.%s.distinct" % [mode, key]) and ok
		for key in ["transit_lines", "bus_markers", "traffic_materials"]:
			var colors: Array[Color] = []
			for color in categories[key]:
				colors.append(color as Color)
			var distance := _min_pair_distance(colors)
			min_dist = minf(min_dist, distance)
			min_contrast = minf(min_contrast, _min_contrast(colors))
			ok = _check(distance >= 0.09, "%s.%s.distinct" % [mode, key]) and ok
		if mode != "off":
			ok = _check(min_dist >= 0.245, "%s.strong_distinct" % mode) and ok
			ok = _check(min_contrast >= 3.0, "%s.contrast_panel" % mode) and ok
		else:
			ok = _check(min_contrast >= 3.0, "off.contrast_panel") and ok
		ok = _check(
			_ramp_ok(categories["demand_ramp"], 0.66, 0.76, "%s.demand_ramp" % mode),
			"%s.demand_ramp.invariants" % mode
		) and ok
		ok = _check(
			_ramp_ok(categories["heatmap_ramp"], 0.62, 0.74, "%s.heatmap_ramp" % mode),
			"%s.heatmap_ramp.invariants" % mode
		) and ok
	# Every category changes in every non-off mode and across all mode pairs.
	var category_names: Array = _palette_categories("off").keys()
	for category in category_names:
		var signatures := {}
		for mode in ColorMode.MODES:
			signatures[_cat_sig(_palette_categories(mode)[category])] = true
		ok = _check(
			signatures.size() == ColorMode.MODES.size(),
			"category.%s.all_modes_unique" % str(category)
		) and ok
	return ok


func _packed(cells: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	for cell in cells:
		out.append(cell.x)
		out.append(cell.y)
	return out


func _find_job_id(world) -> int:
	var placements: Dictionary = world.core.world_placements()
	for placement in placements.get("placements", []):
		if int(placement.get("job_slots", 0)) > 0:
			return int(placement.get("id", -1))
	return -1


func _build_fixture() -> bool:
	if not _check(bool(_world._add_road(180, 125, 200, 125).get("ok", false)), "fixture.road"):
		return false
	_world._refresh_starter_order()
	var home_index: int = _world.starter_ids.find("base:cottage")
	if not _check(home_index >= 0, "fixture.cottage_id"):
		return false
	_world._select_starter(home_index, false)
	_world.target_x = 169.0
	_world.target_z = 125.0
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if not _check(_world.preview_valid and _world._place_at_target(), "fixture.cottage"):
		return false
	var workshop_index: int = _world.starter_ids.find("base:workshop")
	if not _check(workshop_index >= 0, "fixture.workshop_id"):
		return false
	_world._select_starter(workshop_index, false)
	var placed := false
	for cell in [Vector2i(181, 139), Vector2i(155, 125), Vector2i(183, 153)]:
		_world.target_x = float(cell.x)
		_world.target_z = float(cell.y)
		_world.rotation_deg = 0
		_world._refresh_preview(true)
		if _world.preview_valid and _world._place_at_target():
			placed = true
			break
	if not _check(placed, "fixture.workshop"):
		return false
	_world._advance_construction(1000.0)
	_world._advance_construction(1000.0)
	_world._refresh_starter_order()
	# Keep the selected starter usable and attach water, power, and a school.
	var workshop_id := _find_job_id(_world)
	if not _check(workshop_id >= 0, "fixture.workshop_found"):
		return false
	_check(_world._select_placement(workshop_id), "fixture.select_workshop")
	_world._cycle_utility()
	_world._cycle_utility()
	_world._cycle_service()
	# Paint deterministic zone cells for the colour/heat overlays.
	var painted := true
	for kind in CELLS.keys():
		painted = painted and bool(_world.core.zone_paint(
			SEED, _packed([CELLS[kind]]), str(kind)
		).get("ok", false))
	if not _check(painted, "fixture.zone_paint"):
		return false
	_world._refresh_zone_overlay()
	_world.zone_overlay.set_heat_active(true)
	var city_short := {
		"ok": true,
		"population": 40,
		"housing_capacity": 10,
		"jobs": 100,
		"employed": 5,
		"unemployed": 5,
	}
	_world.zone_overlay.refresh_heat(_world.core, SEED, city_short)
	# Demand hints use the same world projection path the HUD cadence uses so
	# the baseline and live mode refreshes agree exactly.
	_world.demand_hints.set_enabled(true)
	_world._refresh_demand_hints()
	_check(_world.demand_hints.ramp_stops().size() >= 5, "fixture.demand_ramp")
	return true


func _world_state_signature() -> String:
	var world = _world
	return "\n".join([
		"world=%s" % str(world.overlay_palette_mode()),
		"service_mode=%s" % str(world.service_coverage_overlay.palette_mode()),
		"zone_mode=%s" % str(world.zone_overlay.palette_mode()),
		"tourism_mode=%s" % str(world.tourism_markers.palette_mode()),
		"demand_mode=%s" % str(world.demand_hints.palette_mode()),
		"land_mode=%s" % str(world.land_value_overlay.palette_mode()),
		"utility_mode=%s" % str(world.utility_lines.palette_mode()),
		"ped_mode=%s" % str(world.pedestrian_overlay.palette_mode()),
		"bus_mode=%s" % str(world.bus_overlay.palette_mode()),
		"bus_markers_mode=%s" % str(world.bus_markers.palette_mode()),
		"service_legend=%s" % world.service_coverage_overlay.legend_text(),
		"service_colors=%s|%s|%s|%s" % [
			_color_sig(world.service_coverage_overlay._served_label.get_theme_color("font_color")),
			_color_sig(world.service_coverage_overlay._unserved_label.get_theme_color("font_color")),
			_color_sig(world.service_coverage_overlay._none_label.get_theme_color("font_color")),
			_color_sig(world.service_coverage_overlay._fire_label.get_theme_color("font_color")),
		],
		"zone_colors=%s|%s" % [
			_color_sig(world.zone_overlay.color_for("residential")),
			_color_sig(world.zone_overlay.heat_color("demand")),
		],
		"zone_legend=%s" % world.zone_overlay.heat_legend_text(),
		"zone_name=%s" % world.zone_overlay.color_name("residential"),
		"land_legend=%s" % world.land_value_overlay.legend_text(),
		"land_colors=%s|%s|%s" % [
			_color_sig(world.land_value_overlay._low_label.get_theme_color("font_color")),
			_color_sig(world.land_value_overlay._fair_label.get_theme_color("font_color")),
			_color_sig(world.land_value_overlay._high_label.get_theme_color("font_color")),
		],
		"ped_colors=%s|%s|%s|%s" % [
			_color_sig(world.pedestrian_overlay._layer_materials["PedestrianOverlayFootpaths"].albedo_color),
			_color_sig(world.pedestrian_overlay._layer_materials["PedestrianOverlayShortcuts"].albedo_color),
			_color_sig(world.pedestrian_overlay._layer_materials["PedestrianOverlayShortcutsInUse"].albedo_color),
			_color_sig(world.pedestrian_overlay._counts_label.get_theme_color("font_color")),
		],
		"tourism_colors=%s|%s|%s|%s" % [
			_color_sig(world.tourism_markers.kind_color("landmark")),
			_color_sig(world.tourism_markers.kind_color("park")),
			_color_sig(world.tourism_markers.kind_color("civic")),
			_color_sig(world.tourism_markers.kind_color("lodging")),
		],
		"utility_colors=%s|%s" % [
			_color_sig(world.utility_lines._color_for("water")),
			_color_sig(world.utility_lines._color_for("power")),
		],
		"demand_ramp=%s" % _cat_sig(world.demand_hints.ramp_stops()),
		"bus_lines=%s|%s|%s" % [
			_color_sig(world.bus_overlay.line_color(1)),
			_color_sig(world.bus_overlay.line_color(2)),
			_color_sig(world.bus_overlay.line_color(3)),
		],
		"bus_markers=%s|%s" % [
			_color_sig(world.bus_markers.line_color(1)),
			_color_sig(world.bus_markers.line_color(2)),
		],
		"road_tiers=%s|%s|%s|%s" % [
			_color_sig(world.road_tier_materials["dirt"].albedo_color),
			_color_sig(world.road_tier_materials["paved"].albedo_color),
			_color_sig(world.road_tier_materials["avenue"].albedo_color),
			_color_sig(world.road_avenue_line_material.albedo_color),
		],
		"lot_colors=%s|%s|%s" % [
			_color_sig(world.lot_materials["residential"].albedo_color),
			_color_sig(world.lot_materials["commercial"].albedo_color),
			_color_sig(world.lot_materials["industrial"].albedo_color),
		],
		"traffic=%s|%s|%s|%s" % [
			_color_sig(world.traffic_materials[0].albedo_color),
			_color_sig(world.traffic_materials[1].albedo_color),
			_color_sig(world.traffic_materials[2].albedo_color),
			_color_sig(world.traffic_materials[3].albedo_color),
		],
		"heatmap_colors=%s|%s|%s" % [
			_color_sig(world._heatmap_color(0.0)),
			_color_sig(world._heatmap_color(0.5)),
			_color_sig(world._heatmap_color(1.0)),
		],
		"road_access=%s|%s|%s" % [
			_color_sig(world._road_access_marker_color("connected")),
			_color_sig(world._road_access_marker_color("no_road")),
			_color_sig(world._road_access_marker_color("isolated_road")),
		],
		"hud=%s" % str(world.status_label.text),
		"land_visible=%s" % str(world.land_value_overlay.visible),
		"heatmap_visible=%s" % str(world.heatmap_root.visible),
	])


func _checksums() -> Dictionary:
	var core = _world.core
	return {
		"placements": str(core.world_placement_checksum()),
		"services": str(core.services_checksum()),
		"utilities": str(core.utilities_checksum()),
		"economy": str(core.economy_checksum()),
		"zones": str(core.zone_state(SEED).get("checksum", "")),
		"land_value": str(core.land_value_state().get("checksum", "")),
		"pedestrian": str(core.pedestrian_state().get("checksum", "")),
		"transit": str(core.transit_lines().get("checksum", "")),
	}


func _off_world_baseline() -> bool:
	var world = _world
	var ok := true
	ok = _check(world.overlay_palette_mode() == "off", "off.world_mode") and ok
	for overlay_name in [
		"service_coverage_overlay", "zone_overlay", "tourism_markers",
		"demand_hints", "land_value_overlay", "utility_lines",
		"pedestrian_overlay", "bus_overlay", "bus_markers",
	]:
		var node = world.get(overlay_name)
		ok = _check(node != null and str(node.palette_mode()) == "off", "off.%s_mode" % overlay_name) and ok
	ok = _check(_color_exact(
		world.service_coverage_overlay._served_label.get_theme_color("font_color"),
		Color(0.36, 0.88, 0.48, 0.85)
	), "off.service_served_label") and ok
	ok = _check(_color_exact(
		world.service_coverage_overlay._fire_label.get_theme_color("font_color"),
		Color(1.0, 0.40, 0.30, 0.30)
	), "off.service_fire_label") and ok
	ok = _check(_color_exact(
		world.zone_overlay.color_for("residential"),
		Color(0.35, 0.86, 0.45, 0.38)
	), "off.zone_color") and ok
	ok = _check(_color_exact(
		world.zone_overlay.heat_color("demand"),
		Color(0.30, 0.90, 0.45, 0.26)
	), "off.zone_heat_color") and ok
	ok = _check(world.zone_overlay.color_name("residential") == "green", "off.zone_color_name") and ok
	ok = _check(
		world.zone_overlay.heat_legend_text().contains("green in demand")
			and world.zone_overlay.heat_legend_text().contains("amber balanced")
			and world.zone_overlay.heat_legend_text().contains("red over-supplied"),
		"off.zone_heat_legend"
	) and ok
	ok = _check(_color_exact(
		world.land_value_overlay._low_label.get_theme_color("font_color"),
		Color(0.62, 0.28, 0.78, 0.46)
	), "off.land_low_label") and ok
	ok = _check(_color_exact(
		world.utility_lines._color_for("water"), UtilityLines.COLOR_WATER
	) and _color_exact(
		world.utility_lines._color_for("power"), UtilityLines.COLOR_POWER
	), "off.utility_colors") and ok
	ok = _check(_color_exact(
		world.pedestrian_overlay._layer_materials["PedestrianOverlayFootpaths"].albedo_color,
		PedestrianOverlay.FOOTPATH_COLOR
	) and _color_exact(
		world.pedestrian_overlay._layer_materials["PedestrianOverlayShortcuts"].albedo_color,
		PedestrianOverlay.SHORTCUT_COLOR
	) and _color_exact(
		world.pedestrian_overlay._layer_materials["PedestrianOverlayShortcutsInUse"].albedo_color,
		PedestrianOverlay.SHORTCUT_HIGHLIGHT_COLOR
	), "off.pedestrian_colors") and ok
	ok = _check(_color_exact(
		world.tourism_markers.kind_color("landmark"), Color(1.0, 0.84, 0.28, 0.85)
	), "off.tourism_color") and ok
	ok = _check(_array_exact(
		world.demand_hints.ramp_stops(), DemandHints.RAMP_STOPS
	), "off.demand_hint_ramp") and ok
	ok = _check(_color_exact(
		world.bus_overlay.line_color(1), BusLines.LINE_PALETTE[0]
	) and _color_exact(
		world.bus_markers.line_color(1), BusMarkers.COLOR_LINES[0]
	), "off.bus_colors") and ok
	ok = _check(_color_exact(
		world.road_tier_materials["dirt"].albedo_color, Color(0.48, 0.36, 0.24)
	) and _color_exact(
		world.road_avenue_line_material.albedo_color, Color(0.92, 0.78, 0.22)
	), "off.road_tiers_material") and ok
	ok = _check(_color_exact(
		world.lot_materials["residential"].albedo_color, Color(0.25, 0.75, 0.35, 0.30)
	), "off.lot_material") and ok
	ok = _check(_color_exact(
		world.traffic_materials[0].albedo_color, Color(0.85, 0.2, 0.2)
	), "off.traffic_material") and ok
	var heat_ramp := OverlayPalette.heatmap_ramp("off")
	ok = _check(_color_exact(world._heatmap_color(0.0), heat_ramp[0])
		and _color_exact(world._heatmap_color(1.0), heat_ramp[heat_ramp.size() - 1]),
		"off.heatmap_sample") and ok
	ok = _check(_color_exact(
		world._road_access_marker_color("connected"),
		Color(0.32, 0.86, 0.46, 0.92)
	) and _color_exact(
		world._road_access_marker_color("road_main"),
		Color(0.70, 0.76, 0.84, 0.42)
	), "off.road_access_marker") and ok
	ok = _check(
		world.status_label.text.contains(world.i18n.t("base.ui.heatmap.legend", {
			"metric": world.i18n.t("base.ui.heatmap.metric.population"),
		})),
		"off.heatmap_hud_legend"
	) and ok
	ok = _check(
		world.service_coverage_overlay.legend_text().contains("Service coverage")
			and world.service_coverage_overlay.legend_text().contains("Served:")
			and world.service_coverage_overlay.legend_text().contains("Unserved:"),
		"off.service_legend_text"
	) and ok
	return ok


func _live_mode_checks(mode: String) -> bool:
	var world = _world
	var categories := _palette_categories(mode)
	var ok := true
	ok = _check(world.overlay_palette_mode() == mode, "%s.world_sync" % mode) and ok
	for overlay_name in [
		"service_coverage_overlay", "zone_overlay", "tourism_markers",
		"demand_hints", "land_value_overlay", "utility_lines",
		"pedestrian_overlay", "bus_overlay", "bus_markers",
	]:
		var node = world.get(overlay_name)
		ok = _check(str(node.palette_mode()) == mode, "%s.%s_mode" % [mode, overlay_name]) and ok
	# Service labels and geometry palette.
	var service_homes: Dictionary = categories["service_homes"]
	var service_networks: Dictionary = categories["service_networks"]
	ok = _check(_color_exact(
		world.service_coverage_overlay._served_label.get_theme_color("font_color"),
		service_homes["served"]
	), "%s.service_served_color" % mode) and ok
	ok = _check(_color_exact(
		world.service_coverage_overlay._fire_label.get_theme_color("font_color"),
		service_networks["fire"]
	), "%s.service_fire_color" % mode) and ok
	# Zone layer + heat legend/labels.
	var zone_colors: Dictionary = categories["zone"]
	var zone_heat: Dictionary = categories["zone_heat"]
	ok = _check(_color_exact(
		world.zone_overlay.color_for("residential"), zone_colors["residential"]
	), "%s.zone_color" % mode) and ok
	ok = _check(_color_exact(
		world.zone_overlay.heat_color("demand"), zone_heat["demand"]
	), "%s.zone_heat_color" % mode) and ok
	ok = _check(
		world.zone_overlay.heat_legend_text().contains("demand")
			and world.zone_overlay.heat_legend_text().contains("over-supplied")
			and not world.zone_overlay.heat_legend_text().contains("green in demand"),
		"%s.zone_heat_legend" % mode
	) and ok
	var zone_color_name: String = str(world.zone_overlay.color_name("industrial"))
	ok = _check(
		not zone_color_name.is_empty()
			and not zone_color_name.begins_with("!")
			and zone_color_name == OverlayPalette.zone_color_name(mode, "industrial"),
		"%s.zone_color_name" % mode
	) and ok
	# Demand ramp, land labels, tourism, utility, pedestrian, bus, materials.
	ok = _check(_array_exact(
		world.demand_hints.ramp_stops(), categories["demand_ramp"]
	), "%s.demand_ramp" % mode) and ok
	var land_levels: Dictionary = categories["land_value"]
	ok = _check(_color_exact(
		world.land_value_overlay._low_label.get_theme_color("font_color"),
		land_levels["low"]
	) and _color_exact(
		world.land_value_overlay._high_label.get_theme_color("font_color"),
		land_levels["high"]
	), "%s.land_colors" % mode) and ok
	var tourism: Dictionary = categories["tourism"]
	ok = _check(_color_exact(
		world.tourism_markers.kind_color("landmark"), tourism["landmark"]
	) and _color_exact(
		world.tourism_markers._materials["lodging"].albedo_color, tourism["lodging"]
	), "%s.tourism_colors" % mode) and ok
	var utility: Dictionary = categories["utility_lines"]
	ok = _check(_color_exact(
		world.utility_lines._color_for("water"), utility["water"]
	) and _color_exact(
		world.utility_lines._color_for("power"), utility["power"]
	), "%s.utility_colors" % mode) and ok
	var pedestrian: Dictionary = categories["pedestrian"]
	ok = _check(_color_exact(
		world.pedestrian_overlay._layer_materials["PedestrianOverlayFootpaths"].albedo_color,
		pedestrian["footpath"]
	) and _color_exact(
		world.pedestrian_overlay._layer_materials["PedestrianOverlayShortcuts"].albedo_color,
		pedestrian["shortcut"]
	) and _color_exact(
		world.pedestrian_overlay._layer_materials["PedestrianOverlayShortcutsInUse"].albedo_color,
		pedestrian["highlight"]
	), "%s.pedestrian_colors" % mode) and ok
	var transit: Array = categories["transit_lines"]
	ok = _check(_color_exact(
		world.bus_overlay.line_color(1), transit[0]
	), "%s.bus_line_color" % mode) and ok
	var bus_markers: Array = categories["bus_markers"]
	ok = _check(_color_exact(
		world.bus_markers.line_color(1), bus_markers[0]
	) and _color_exact(
		world.bus_markers.line_color(2), bus_markers[1]
	), "%s.bus_marker_color" % mode) and ok
	var tiers: Dictionary = categories["road_tiers"]
	ok = _check(_color_exact(
		world.road_tier_materials["dirt"].albedo_color, tiers["dirt"]
	) and _color_exact(
		world.road_avenue_line_material.albedo_color, tiers["avenue_line"]
	), "%s.road_tiers" % mode) and ok
	var lots: Dictionary = categories["zone_lots"]
	ok = _check(_color_exact(
		world.lot_materials["residential"].albedo_color, lots["residential"]
	), "%s.lot_colors" % mode) and ok
	var traffic: Array = categories["traffic_materials"]
	ok = _check(_color_exact(
		world.traffic_materials[0].albedo_color, traffic[0]
	) and _color_exact(
		world.traffic_materials[3].albedo_color, traffic[3]
	), "%s.traffic_colors" % mode) and ok
	var heat_ramp: Array = categories["heatmap_ramp"]
	ok = _check(
		(world._heatmap_color(0.0) as Color).is_equal_approx(heat_ramp[0] as Color)
			and (world._heatmap_color(1.0) as Color).is_equal_approx(
				heat_ramp[heat_ramp.size() - 1] as Color
			),
		"%s.heatmap_ramp" % mode
	) and ok
	var access: Dictionary = categories["road_access"]
	ok = _check(_color_exact(
		world._road_access_marker_color("connected"), access["connected"]
	) and _color_exact(
		world._road_access_marker_color("road_main"), access["road_main"]
	), "%s.road_access_marker" % mode) and ok
	ok = _check(
		world.status_label.text.contains(world.i18n.t("base.ui.heatmap.legend_mode", {
			"metric": world.i18n.t("base.ui.heatmap.metric.population"),
		})),
		"%s.heatmap_hud_legend" % mode
	) and ok
	return ok


func _live_switch(mode: String) -> bool:
	MenuSettings.apply_color_mode(mode)
	# World `_process` syncs before the pause guard; paused tree keeps this
	# live-path assertion free of simulation/presentation side effects.
	paused = true
	_world._process(0.0)
	paused = false
	return _check(MenuSettings.color_mode == mode, "live.%s.setting" % mode)


func _i18n_ok() -> bool:
	var ok := true
	var keys := [
		"base.ui.world.zone_heat_legend_mode",
		"base.ui.heatmap.legend_mode",
		"base.ui.heatmap.road_access_legend_mode",
	]
	for key in keys:
		var en_text := str(_world.i18n.t(key, {
			"metric": "Population", "housing_gap": "30", "jobs_gap": "0",
		}))
		_check(not en_text.is_empty() and not en_text.begins_with("!"), "i18n.en.%s" % key)
		_world.i18n.set_locale("de")
		var de_text := str(_world.i18n.t(key, {
			"metric": "Bevölkerung", "housing_gap": "30", "jobs_gap": "0",
		}))
		_world.i18n.set_locale("en")
		ok = ok and not de_text.is_empty() and not de_text.begins_with("!")
		ok = ok and en_text != de_text
		ok = ok and en_text.length() <= 120 and de_text.length() <= 120
		ok = _check(ok, "i18n.%s" % key) and ok
	for mode in ColorMode.MODES:
		if mode == "off":
			continue
		for kind in ["residential", "commercial", "industrial", "park"]:
			var key_en: String = "base.ui.world.zone_color_%s_%s" % [kind, mode]
			_world.i18n.set_locale("en")
			var en_name := str(_world.i18n.t(key_en))
			_world.i18n.set_locale("de")
			var de_name := str(_world.i18n.t(key_en))
			_world.i18n.set_locale("en")
			ok = _check(
				not en_name.is_empty() and not en_name.begins_with("!")
					and not de_name.is_empty() and not de_name.begins_with("!")
					and en_name.length() <= 40 and de_name.length() <= 40,
				"i18n.%s" % key_en
			) and ok
	_world.i18n.set_locale("en")
	return ok


func _run() -> void:
	MenuSettings.apply_color_mode("off")
	MenuSettings.apply_reduced_motion(true)
	_world = load("res://world_placement.tscn").instantiate()
	root.add_child(_world)
	current_scene = _world
	await process_frame
	await process_frame
	await process_frame
	if not _check(_world != null and _world.core != null, "world.boot"):
		return
	_world.set_process(false)
	_world.time_paused = true
	_world._reset_wet_surface()
	_world._autosave_allowed = false
	_world._autosave_enabled = false
	_world._autosave_interval = 0.0
	_world.i18n.set_locale("en")
	if not _check(_build_fixture(), "fixture.complete"):
		return
	# Open representative layers/legends.
	_check(_world._toggle_service_coverage(), "open.service_overlay")
	_check(_world._toggle_utility_lines(), "open.utility_lines")
	_check(_world._toggle_land_value_overlay(), "open.land_value_overlay")
	_check(_world.demand_hints.is_enabled(), "open.demand_hints")
	_check(_world._toggle_heatmap(), "open.heatmap")
	_world._update_hud()
	# Exact off baseline + helper invariants before any mode switch.
	_check(_off_palette_exact(), "off.palette_exact")
	_check(_off_world_baseline(), "off.world_baseline")
	_check(_invariants_ok(), "invariants")
	_check(_i18n_ok(), "i18n")
	var baseline_signature := _world_state_signature()
	var baseline_checksums := _checksums()
	var save_path := str(_world.save_path)
	var save_existed_before := save_path != "" and FileAccess.file_exists(save_path)
	if not _check(save_path == "" or not save_existed_before, "baseline.no_save"):
		return

	# Each non-off mode must alter actual overlays/materials and be live.
	for mode in ColorMode.MODES:
		if mode == "off":
			continue
		MenuSettings.apply_color_mode(mode)
		paused = true
		_world._process(0.0)
		paused = false
		_check(MenuSettings.color_mode == mode, "%s.setting_applied" % mode)
		_check(_live_mode_checks(mode), "%s.live_palette" % mode)
		_check(_world_state_signature() != baseline_signature, "%s.changed_state" % mode)
		_check(_checksums() == baseline_checksums, "%s.readonly" % mode)
		# Same-mode poll is a no-op and must not rewrite anything.
		_check(not _world._sync_overlay_palette_mode(), "%s.noop_same_mode" % mode)
	# Reset to off restores the exact baseline.
	MenuSettings.apply_color_mode("off")
	paused = true
	_world._process(0.0)
	paused = false
	_check(_world.overlay_palette_mode() == "off", "reset.off_world")
	_check(_world_state_signature() == baseline_signature, "reset.baseline_signature")
	_check(_world.zone_overlay.color_name("residential") == "green", "reset.zone_name")
	_check(_checksums() == baseline_checksums, "reset.readonly")

	# Photo hide + mode switch during photo + exit restores current mode, then
	# reset/restore determinism holds and nothing persisted.
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(_world.photo_mode.is_active(), "photo.active")
	_check(not _world.land_value_overlay.visible, "photo.land_hidden")
	_check(not _world.land_value_overlay._legend_panel.visible, "photo.land_legend_hidden")
	_check(not _world.heatmap_root.visible, "photo.heatmap_hidden")
	MenuSettings.apply_color_mode("protanopia")
	_world._sync_overlay_palette_mode()
	_check(_world.overlay_palette_mode() == "protanopia", "photo.mode_switched")
	_check(_live_mode_checks("protanopia"), "photo.protanopia_palette")
	_check(not _world.land_value_overlay.visible, "photo.still_hidden")
	_check(_checksums() == baseline_checksums, "photo.readonly_hidden")
	_check(_world._exit_photo_mode(), "photo.exit")
	_check(not _world.photo_mode.is_active(), "photo.inactive")
	_check(_world.land_value_overlay.visible, "photo.land_restored")
	_check(_world.land_value_overlay._legend_panel.visible, "photo.legend_restored")
	_check(_world.heatmap_root.visible, "photo.heatmap_restored")
	_check(_world.overlay_palette_mode() == "protanopia", "photo.mode_kept")
	_check(_live_mode_checks("protanopia"), "photo.protanopia_restored")
	_check(_checksums() == baseline_checksums, "photo.readonly_restored")
	# Reset to off and verify exact baseline again.
	MenuSettings.apply_color_mode("off")
	_world._sync_overlay_palette_mode()
	_check(_world_state_signature() == baseline_signature, "photo.reset_baseline")
	# Second photo round-trip on off is deterministic.
	var off_photo_before := _world_state_signature()
	_check(_world._enter_photo_mode(), "photo2.enter")
	_check(_world._exit_photo_mode(), "photo2.exit")
	_check(_world_state_signature() == off_photo_before, "photo2.restore_deterministic")
	_check(_checksums() == baseline_checksums, "final.readonly")
	_check(
		save_path == "" or FileAccess.file_exists(save_path) == save_existed_before,
		"final.no_save_write"
	)
