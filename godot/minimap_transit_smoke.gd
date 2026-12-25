extends Control

## Headless contract for the read-only minimap Transit layer (sixth layer after
## Districts) and its place in the local Base -> Services -> Traffic -> Zones ->
## Districts -> Transit -> Events -> Base cycle.
##
## A fixture panel is fed fixed dictionary sources, then the real world scene
## is booted in an isolated user dir with a road plus one committed bus line
## through the bridge, so no save is fabricated and every store stays
## read-only. It covers:
##   * deterministic ascending line-id order, the shared `bus_lines.gd` colour
##     palette (including id wrap), capped lines/stops/segments with aggregated
##     `+N more` overflow;
##   * transit stop/segment geometry tight to world coordinates through the
##     shared world-to-panel transform at 1x, 2x, and after panning;
##   * existing Base/Services/Traffic/Zones/Districts layers unchanged and
##     transit reads lazy (only while active) on the 0.5 s static cadence;
##   * honest empty (`no bus lines yet`) and unavailable (`transit data
##     unavailable` / missing source) states with `—`, never invented counts;
##   * the seven-layer cycle via the focusable Layer button, focused `L`, and
##     focused pad `X`/`A`, hide/show retention, closed rejects, and the polite
##     bounded live announcement;
##   * EN/DE Transit title/legend/reason/a11y keys and bounded a11y copy;
##   * the real world minimap on a fresh empty world, after committing a line,
##     through all cycles and photo-mode hide/restore, with unchanged placement,
##     road, construction, population, service, utility, zone, economy,
##     settlement, policy, transit checksums and save bytes.
##
## Prints once:
##   MINIMAP_TRANSIT status=ok checks=<n> lines=<n> cycle=1 empty=1 color=1 coordinates=1 pad=1 readonly=1 i18n=1

const WorldI18n = preload("res://world_i18n.gd")
const Minimap = preload("res://minimap.gd")
const BusLines = preload("res://bus_lines.gd")

const SEED := 2026
const A11Y_MAX := 120
const FIXTURE_LINE_COUNT := 2
const NEW_KEYS := [
	"base.ui.minimap.layer.transit",
	"base.ui.minimap.layer_transit",
	"base.ui.minimap.reason.transit_data",
	"base.ui.minimap.reason.no_transit",
	"base.ui.minimap.transit_a11y",
]

var _checks := 0
var _failures: PackedStringArray = []
var _roads: Dictionary = {}
var _placements: Dictionary = {}
var _services: Dictionary = {}
var _utilities: Dictionary = {}
var _traffic: Dictionary = {}
var _zones: Dictionary = {}
var _districts: Dictionary = {}
var _transit: Dictionary = {}
var _transit_calls := 0
var _camera_x := 180.0
var _camera_z := 130.0
var _camera_yaw := 0.0


func _ready() -> void:
	await _run_all()


func _run_all() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	get_window().size = Vector2i(1920, 1080)
	await get_tree().process_frame
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var i18n = WorldI18n.new()
	i18n.set_locale("en")
	_build_fixtures()
	var palette: Array = BusLines.LINE_PALETTE

	var panel = Minimap.new()
	panel.name = "Minimap"
	panel.size = Vector2(200.0, 200.0)
	add_child(panel)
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
		Callable(self, "_transit_state")
	)
	var digest_before := _digest()
	panel.set_open(true)

	# --- Layer order, lazy transit reads, existing layers unchanged --------
	var order_ok := _expect(
		Minimap.LAYER_ORDER
			== ["base", "services", "traffic", "zones", "districts", "transit", "events"],
		"order.constant"
	)
	order_ok = _expect(_transit_calls == 0, "order.lazy_base") and order_ok
	var base_ok := _expect(
		panel.layer() == "base"
			and bool(panel.layer_state().get("available", false))
			and panel.layer_legend_text() == "2 roads · 4 buildings · no construction sites",
		"existing.base"
	)
	panel.set_layer("services")
	order_ok = _expect(_transit_calls == 0, "order.lazy_services") and order_ok
	var services_state: Dictionary = panel.layer_state()
	var services_ok := _expect(
		bool(services_state.get("available", false))
			and int(services_state.get("sites", -1)) == 3
			and int(services_state.get("homes", -1)) == 2
			and int(services_state.get("served", -1)) == 1
			and int(services_state.get("unserved", -1)) == 1
			and int(services_state.get("none", -1)) == 0
			and panel.layer_legend_text()
				== "Services: 3 sites · served 1 · unserved 1 · none 0",
		"existing.services"
	)
	panel.set_layer("traffic")
	order_ok = _expect(_transit_calls == 0, "order.lazy_traffic") and order_ok
	var traffic_state: Dictionary = panel.layer_state()
	var traffic_ok := _expect(
		bool(traffic_state.get("available", false)), "existing.traffic_available"
	)
	traffic_ok = _expect(int(traffic_state.get("loaded", -1)) == 2, "existing.traffic_loaded") and traffic_ok
	traffic_ok = _expect(int(traffic_state.get("overloaded", -1)) == 1, "existing.traffic_overloaded") and traffic_ok
	traffic_ok = _expect(str(traffic_state.get("peak_text", "")) == "150.0%", "existing.traffic_peak") and traffic_ok
	traffic_ok = _expect(
		panel.layer_legend_text() == "Traffic: 2 roads · 1 over · peak 150.0%",
		"existing.traffic_legend"
	) and traffic_ok
	panel.set_layer("zones")
	order_ok = _expect(_transit_calls == 0, "order.lazy_zones") and order_ok
	var zones_state: Dictionary = panel.layer_state()
	var zones_ok := _expect(
		bool(zones_state.get("available", false))
			and int(zones_state.get("cells", -1)) == 4
			and panel.layer_legend_text() == "Zones: 1 res · 1 com · 1 ind · 1 park",
		"existing.zones"
	)
	panel.set_layer("districts")
	order_ok = _expect(_transit_calls == 0, "order.lazy_districts") and order_ok
	var districts_state: Dictionary = panel.layer_state()
	var districts_ok := _expect(
		bool(districts_state.get("available", false))
			and int(districts_state.get("districts", -1)) == 2
			and int(districts_state.get("settlements", -1)) == 2
			and panel.layer_legend_text() == "Districts: 2 districts · 2 settlements",
		"existing.districts"
	)

	# --- Transit fixture: order, palette, coordinates, legend -------------
	var transit_ok := true
	panel.set_layer("transit")
	transit_ok = _expect(panel.layer() == "transit", "transit.layer") and transit_ok
	transit_ok = _expect(_transit_calls == 1, "transit.read_once") and transit_ok
	var state: Dictionary = panel.layer_state()
	transit_ok = _expect(bool(state.get("available", false)), "transit.available") and transit_ok
	transit_ok = _expect(not bool(state.get("empty", true)), "transit.not_empty") and transit_ok
	transit_ok = _expect(str(state.get("reason", "x")) == "", "transit.reason") and transit_ok
	transit_ok = _expect(int(state.get("lines", -1)) == 2, "transit.lines") and transit_ok
	transit_ok = _expect(int(state.get("lines_drawn", -1)) == 2, "transit.lines_drawn") and transit_ok
	transit_ok = _expect(int(state.get("stops", -1)) == 6, "transit.stops") and transit_ok
	transit_ok = _expect(int(state.get("stops_drawn", -1)) == 6, "transit.stops_drawn") and transit_ok
	transit_ok = _expect(int(state.get("segments", -1)) == 4, "transit.segments") and transit_ok
	transit_ok = _expect(int(state.get("segments_drawn", -1)) == 4, "transit.segments_drawn") and transit_ok
	transit_ok = _expect(int(state.get("riders", -1)) == 42, "transit.riders") and transit_ok
	transit_ok = _expect(int(state.get("truncated", -1)) == 0, "transit.not_truncated") and transit_ok
	transit_ok = _expect(
		panel._transit_lines.size() == 2
			and panel._transit_stops.size() == 6
			and panel._transit_segments.size() == 4,
		"transit.cached_arrays"
	) and transit_ok

	var color_ok := true
	color_ok = _expect(
		int(panel._transit_lines[0]["id"]) == 1
			and int(panel._transit_lines[1]["id"]) == 2,
		"color.order"
	) and color_ok
	var line1_color: Color = panel._transit_lines[0]["color"]
	var line2_color: Color = panel._transit_lines[1]["color"]
	color_ok = _expect(
		line1_color.is_equal_approx(palette[0])
			and line2_color.is_equal_approx(palette[1])
			and not line1_color.is_equal_approx(line2_color),
		"color.palette"
	) and color_ok
	color_ok = _expect(
		panel.transit_line_color(1).is_equal_approx(palette[0])
			and panel.transit_line_color(2).is_equal_approx(palette[1])
			and panel.transit_line_color(6).is_equal_approx(palette[5])
			and panel.transit_line_color(7).is_equal_approx(palette[0])
			and panel.transit_line_color(0).is_equal_approx(palette[0]),
		"color.wrap"
	) and color_ok

	var coords_ok := true
	var expected_stops: Array[Vector2] = [
		Vector2(180.0, 100.0), Vector2(180.0, 125.0), Vector2(180.0, 150.0),
		Vector2(200.0, 125.0), Vector2(180.0, 125.0), Vector2(160.0, 125.0),
	]
	var expected_line_ids: Array[int] = [1, 1, 1, 2, 2, 2]
	for index in expected_stops.size():
		if index >= panel._transit_stops.size():
			coords_ok = _expect(false, "coords.missing_%d" % index) and coords_ok
			continue
		var stop: Dictionary = panel._transit_stops[index]
		var center: Vector2 = stop["center"]
		var expected_color: Color = palette[0] if expected_line_ids[index] == 1 else palette[1]
		coords_ok = _expect(
			center.is_equal_approx(expected_stops[index])
				and int(stop["line_id"]) == expected_line_ids[index]
				and int(stop["index"]) == (index % 3) + 1
				and (stop["color"] as Color).is_equal_approx(expected_color),
			"coords.stop_%d" % index
		) and coords_ok
	var expected_segments: Array = [
		[Vector2(180.0, 100.0), Vector2(180.0, 125.0), 1],
		[Vector2(180.0, 125.0), Vector2(180.0, 150.0), 1],
		[Vector2(200.0, 125.0), Vector2(180.0, 125.0), 2],
		[Vector2(180.0, 125.0), Vector2(160.0, 125.0), 2],
	]
	for index in expected_segments.size():
		if index >= panel._transit_segments.size():
			coords_ok = _expect(false, "coords.segment_missing_%d" % index) and coords_ok
			continue
		var segment: Dictionary = panel._transit_segments[index]
		var expected: Array = expected_segments[index]
		var expected_color: Color = palette[0] if int(expected[2]) == 1 else palette[1]
		coords_ok = _expect(
			(segment["a"] as Vector2).is_equal_approx(expected[0])
				and (segment["b"] as Vector2).is_equal_approx(expected[1])
				and int(segment["line_id"]) == int(expected[2])
				and (segment["color"] as Color).is_equal_approx(expected_color),
			"coords.segment_%d" % index
		) and coords_ok
	var map: Rect2 = panel.map_area()
	var fit: Rect2 = panel.fit_rect()
	for stop in panel._transit_stops:
		var world: Vector2 = stop["center"]
		var panel_point: Vector2 = panel.world_to_panel(world)
		coords_ok = _expect(
			fit.has_point(world) and is_finite(panel_point.x) and is_finite(panel_point.y)
				and panel_point.is_equal_approx(panel._to_panel(world)),
			"coords.transform"
		) and coords_ok
	for segment in panel._transit_segments:
		var clipped: PackedVector2Array = panel._clip_segment(
			panel._to_panel(segment["a"]), panel._to_panel(segment["b"]), map
		)
		coords_ok = _expect(clipped.size() == 2, "coords.clip") and coords_ok
		for point in clipped:
			coords_ok = _expect(
				point.x >= map.position.x - 0.001 and point.x <= map.end.x + 0.001
					and point.y >= map.position.y - 0.001 and point.y <= map.end.y + 0.001,
				"coords.clip_bounds"
			) and coords_ok
	# The same geometry projects through the shared transform when zoomed/panned.
	panel.reset_view()
	var base_panel: Vector2 = panel.world_to_panel(expected_stops[0])
	panel.set_zoom(2.0)
	var zoom_panel: Vector2 = panel.world_to_panel(expected_stops[0])
	coords_ok = _expect(
		not zoom_panel.is_equal_approx(base_panel), "coords.zoom_transform"
	) and coords_ok
	panel.pan_by_pixels(Vector2(24.0, -12.0))
	var pan_panel: Vector2 = panel.world_to_panel(expected_stops[0])
	coords_ok = _expect(
		not pan_panel.is_equal_approx(zoom_panel), "coords.pan_transform"
	) and coords_ok
	coords_ok = _expect(
		(panel._transit_stops[0]["center"] as Vector2).is_equal_approx(expected_stops[0]),
		"coords.world_stable"
	) and coords_ok
	panel.reset_view()

	var legend_ok := true
	var legend: String = panel.layer_legend_text()
	legend_ok = _expect(
		legend == "Transit: 2 lines · 6 stops · 42 riders", "legend.exact"
	) and legend_ok
	legend_ok = _expect(panel.layer_button().text == "Layer: Transit", "legend.button") and legend_ok
	legend_ok = _expect(str(state.get("legend", "")) == legend, "legend.state") and legend_ok
	legend_ok = _expect(panel._counts_label.text == legend, "legend.readout") and legend_ok
	var calls_before := _transit_calls
	panel._refresh_accum = 0.0
	panel._process(0.1)
	panel._process(0.2)
	legend_ok = _expect(_transit_calls == calls_before, "cadence.partial") and legend_ok
	panel._process(0.4)
	legend_ok = _expect(_transit_calls == calls_before + 1, "cadence.refresh") and legend_ok
	var first_lines: Array = panel._transit_lines.duplicate(true)
	var first_stops: Array = panel._transit_stops.duplicate(true)
	var first_segments: Array = panel._transit_segments.duplicate(true)
	panel.refresh()
	transit_ok = _expect(
		panel._transit_lines == first_lines and panel._transit_stops == first_stops
			and panel._transit_segments == first_segments,
		"transit.deterministic"
	) and transit_ok

	# --- Cap lines / stops / segments honestly ----------------------------
	var caps_ok := true
	var many_lines: Array = []
	for id in range(Minimap.MAX_TRANSIT_LINES + 6, 0, -1):
		many_lines.append(_transit_line(id, [
			Vector2i(100 + id, 100), Vector2i(100 + id, 110), Vector2i(100 + id, 120),
		]))
	_transit = {
		"ok": true,
		"open": true,
		"count": many_lines.size(),
		"lines": many_lines,
		"riders": 99,
	}
	panel.refresh()
	var cap_state: Dictionary = panel.layer_state()
	caps_ok = _expect(
		panel._transit_lines.size() == Minimap.MAX_TRANSIT_LINES, "caps.lines_drawn"
	) and caps_ok
	caps_ok = _expect(int(cap_state.get("lines", 0)) == 70, "caps.lines_total") and caps_ok
	caps_ok = _expect(int(cap_state.get("lines_drawn", 0)) == 64, "caps.lines_state") and caps_ok
	caps_ok = _expect(
		int(cap_state.get("stops", 0)) == 210
			and int(cap_state.get("stops_drawn", 0)) == 192,
		"caps.stops_state"
	) and caps_ok
	caps_ok = _expect(
		int(cap_state.get("segments", 0)) == 140
			and int(cap_state.get("segments_drawn", 0)) == 128,
		"caps.segments_state"
	) and caps_ok
	caps_ok = _expect(int(cap_state.get("truncated", -1)) == 36, "caps.truncated") and caps_ok
	var cap_legend: String = panel.layer_legend_text()
	caps_ok = _expect(
		cap_legend.contains("70 lines") and cap_legend.contains("210 stops")
			and cap_legend.contains("99 riders") and cap_legend.contains("+36 more"),
		"caps.legend"
	) and caps_ok
	for index in panel._transit_lines.size():
		if int(panel._transit_lines[index]["id"]) != index + 1:
			caps_ok = _expect(false, "caps.sorted_%d" % index) and caps_ok
	caps_ok = _expect(
		(panel._transit_lines[6]["color"] as Color).is_equal_approx(palette[0])
			and (panel._transit_lines[5]["color"] as Color).is_equal_approx(palette[5]),
		"caps.palette_wrap"
	) and caps_ok
	# Stop cap: two 300-stop lines draw at most 512 stops / bounded segments.
	var long_lines: Array = []
	for id in [2, 1]:
		var cells: Array = []
		for index in 300:
			cells.append(Vector2i(100 + (index % 20), 100 + int(index / 20)))
		long_lines.append(_transit_line(id, cells))
	_transit = {
		"ok": true,
		"open": true,
		"count": 2,
		"lines": long_lines,
		"riders": 7,
	}
	panel.refresh()
	var stop_cap_state: Dictionary = panel.layer_state()
	caps_ok = _expect(
		panel._transit_lines.size() == 2
			and panel._transit_stops.size() == Minimap.MAX_TRANSIT_STOPS
			and panel._transit_segments.size() <= Minimap.MAX_TRANSIT_SEGMENTS,
		"caps.stops_drawn"
	) and caps_ok
	caps_ok = _expect(
		int(stop_cap_state.get("stops", 0)) == 600
			and int(stop_cap_state.get("stops_drawn", 0)) == 512
			and int(stop_cap_state.get("truncated", -1)) == 176
			and int(panel._transit_lines[1]["stops"].size()) == 212,
		"caps.stops_state_long"
	) and caps_ok
	var stop_cap_legend: String = panel.layer_legend_text()
	caps_ok = _expect(
		stop_cap_legend.contains("2 lines") and stop_cap_legend.contains("600 stops")
			and stop_cap_legend.contains("+176 more"),
		"caps.stops_legend"
	) and caps_ok

	# --- Empty / unavailable / missing-source states ----------------------
	var empty_ok := true
	_transit = {"ok": true, "open": false, "count": 0, "lines": [], "riders": 0}
	panel.refresh()
	var empty_state: Dictionary = panel.layer_state()
	empty_ok = _expect(
		not bool(empty_state.get("available", true)) and bool(empty_state.get("empty", false))
			and str(empty_state.get("reason", "")) == "base.ui.minimap.reason.no_transit"
			and int(empty_state.get("lines", -1)) == 0
			and int(empty_state.get("stops", -1)) == 0
			and int(empty_state.get("segments", -1)) == 0,
		"empty.closed_state"
	) and empty_ok
	var empty_legend: String = panel.layer_legend_text()
	empty_ok = _expect(
		empty_legend.contains("—")
			and empty_legend.contains("no bus lines yet")
			and not empty_legend.contains("!base.ui."),
		"empty.closed_legend"
	) and empty_ok
	empty_ok = _expect(
		panel._transit_lines.is_empty() and panel._transit_stops.is_empty()
			and panel._transit_segments.is_empty(),
		"empty.closed_no_draw"
	) and empty_ok
	_transit = {"ok": true, "open": true, "count": 0, "lines": [], "riders": 0}
	panel.refresh()
	empty_ok = _expect(
		str(panel.layer_state().get("reason", "")) == "base.ui.minimap.reason.no_transit"
			and panel.layer_legend_text().contains("no bus lines yet"),
		"empty.open_state"
	) and empty_ok
	_transit = {"ok": false, "error_code": "seed_mismatch"}
	panel.refresh()
	var failed_state: Dictionary = panel.layer_state()
	empty_ok = _expect(
		not bool(failed_state.get("available", true))
			and bool(failed_state.get("empty", false))
			and str(failed_state.get("reason", "")) == "base.ui.minimap.reason.transit_data"
			and panel.layer_legend_text().contains("—")
			and panel.layer_legend_text().contains("transit data unavailable")
			and not panel.layer_legend_text().contains("!base.ui."),
		"empty.failed_read"
	) and empty_ok
	_transit = {}
	panel.refresh()
	empty_ok = _expect(
		str(panel.layer_state().get("reason", "")) == "base.ui.minimap.reason.transit_data"
			and panel.layer_legend_text().contains("transit data unavailable"),
		"empty.malformed"
	) and empty_ok
	panel.configure(
		i18n,
		Callable(self, "_roads_state"),
		Callable(self, "_placements_state"),
		Callable(self, "_camera_state"),
		Callable(self, "_recentre_target")
	)
	panel.set_open(true)
	panel.set_layer("transit")
	var missing_state: Dictionary = panel.layer_state()
	empty_ok = _expect(
		not bool(missing_state.get("available", true))
			and bool(missing_state.get("empty", false))
			and str(missing_state.get("reason", "")) == "base.ui.minimap.reason.transit_data"
			and panel.layer_legend_text().contains("—")
			and not panel.layer_legend_text().contains("!base.ui."),
		"empty.missing_source"
	) and empty_ok
	empty_ok = _expect(
		panel._transit_lines.is_empty() and panel._transit_stops.is_empty()
			and panel._transit_segments.is_empty(),
		"empty.missing_no_draw"
	) and empty_ok

	# Restore the full fixture configuration and data.
	_transit = _fixture_transit()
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
		Callable(self, "_transit_state")
	)
	panel.set_open(true)
	panel.set_layer("base")

	# --- Six-layer cycle, live announcement, L/button/pad, hide/show ------
	var cycle_ok := true
	var seq: Array = []
	var live_texts: Array = []
	var legends: Array = []
	for _i in 7:
		panel._refresh_accum = 0.0
		seq.append(panel.cycle_layer())
		live_texts.append(panel.live_region_text())
		legends.append(panel.layer_legend_text())
	cycle_ok = _expect(
		seq == ["services", "traffic", "zones", "districts", "transit", "events", "base"],
		"cycle.order"
	) and cycle_ok
	cycle_ok = _expect(panel.layer() == "base", "cycle.wrap") and cycle_ok
	cycle_ok = _expect(
		legends[4] == "Transit: 2 lines · 6 stops · 42 riders", "cycle.transit_legend"
	) and cycle_ok
	cycle_ok = _expect(
		str(live_texts[4]).contains("Layer changed:") and str(live_texts[4]).contains("Transit:")
			and str(live_texts[4]).contains("2 lines") and str(live_texts[4]).contains("42 riders"),
		"cycle.transit_announce"
	) and cycle_ok
	cycle_ok = _expect(
		live_texts[4] != live_texts[3] and live_texts[4] != live_texts[5],
		"cycle.announce_changes"
	) and cycle_ok
	for text in live_texts:
		cycle_ok = _expect(
			not str(text).is_empty() and not str(text).contains("!base.ui.")
				and _pseudo_len(str(text)) <= A11Y_MAX,
			"cycle.live_bound"
		) and cycle_ok
	for legend_text in legends:
		cycle_ok = _expect(
			not str(legend_text).is_empty() and not str(legend_text).contains("!base.ui."),
			"cycle.legend_keys"
		) and cycle_ok
	var live_label: Label = panel.live_region()
	cycle_ok = _expect(
		live_label != null and live_label.accessibility_live == Minimap.A11Y_LIVE_POLITE,
		"cycle.live_polite"
	) and cycle_ok

	var pad_ok := true
	panel.set_layer("districts")
	panel.grab_focus()
	pad_ok = _expect(panel.has_focus(), "pad.focus") and pad_ok
	pad_ok = _expect(panel.handle_key(KEY_L), "pad.key_l") and pad_ok
	pad_ok = _expect(panel.layer() == "transit", "pad.key_l_transit") and pad_ok
	panel.set_layer("districts")
	panel.layer_button().pressed.emit()
	pad_ok = _expect(panel.layer() == "transit", "pad.button_transit") and pad_ok
	panel.set_layer("districts")
	panel.grab_focus()
	var pad_x := _pad_button(JOY_BUTTON_X)
	pad_ok = _expect(panel.handle_pad(pad_x), "pad.x_transit") and pad_ok
	pad_ok = _expect(panel.layer() == "transit", "pad.x_layer") and pad_ok
	pad_ok = _expect(panel.handle_pad(pad_x), "pad.x_wrap_events") and pad_ok
	pad_ok = _expect(panel.layer() == "events", "pad.x_events_layer") and pad_ok
	pad_ok = _expect(panel.handle_pad(pad_x), "pad.x_wrap") and pad_ok
	pad_ok = _expect(panel.layer() == "base", "pad.x_wrap_layer") and pad_ok
	panel.set_layer("districts")
	panel.release_focus()
	panel.layer_button().release_focus()
	pad_ok = _expect(not panel.handle_pad(pad_x), "pad.unfocused_x") and pad_ok
	pad_ok = _expect(panel.layer() == "districts", "pad.unfocused_keeps") and pad_ok
	panel.layer_button().grab_focus()
	pad_ok = _expect(panel.handle_pad(pad_x), "pad.button_x") and pad_ok
	pad_ok = _expect(panel.layer() == "transit", "pad.button_x_layer") and pad_ok
	pad_ok = _expect(panel.handle_pad(_pad_button(JOY_BUTTON_A)), "pad.button_a") and pad_ok
	pad_ok = _expect(panel.layer() == "events", "pad.button_a_events") and pad_ok
	pad_ok = _expect(panel.handle_pad(_pad_button(JOY_BUTTON_A)), "pad.button_a_wrap") and pad_ok
	pad_ok = _expect(panel.layer() == "base", "pad.button_a_cycles") and pad_ok
	panel.layer_button().release_focus()

	# Focused L goes Transit -> Events -> Base and hide/show retains Transit.
	panel.set_layer("transit")
	panel.grab_focus()
	pad_ok = _expect(panel.handle_key(KEY_L), "pad.key_l_events") and pad_ok
	pad_ok = _expect(panel.layer() == "events", "pad.key_l_events_layer") and pad_ok
	pad_ok = _expect(panel.handle_key(KEY_L), "pad.key_l_wrap") and pad_ok
	pad_ok = _expect(panel.layer() == "base", "pad.key_l_wrap_layer") and pad_ok
	panel.set_layer("transit")
	panel.set_open(false)
	cycle_ok = _expect(panel.layer() == "transit", "cycle.hide_keeps") and cycle_ok
	cycle_ok = _expect(panel.cycle_layer() == "", "cycle.closed_reject") and cycle_ok
	cycle_ok = _expect(not panel.set_layer("zones"), "cycle.closed_set_reject") and cycle_ok
	cycle_ok = _expect(not panel.handle_key(KEY_L), "cycle.closed_key_reject") and cycle_ok
	panel.set_open(true)
	cycle_ok = _expect(panel.layer() == "transit", "cycle.show_keeps") and cycle_ok
	cycle_ok = _expect(int(panel.layer_state().get("lines", -1)) == 2, "cycle.show_refresh") and cycle_ok
	cycle_ok = _expect(not panel.set_layer("nope"), "cycle.invalid") and cycle_ok
	cycle_ok = _expect(panel.layer() == "transit", "cycle.invalid_keeps") and cycle_ok
	var counts_label: Label = panel._counts_label
	cycle_ok = _expect(
		_pseudo_len(counts_label.accessibility_name) <= A11Y_MAX
			and _pseudo_len(counts_label.accessibility_description) <= A11Y_MAX
			and _pseudo_len(panel.layer_button().accessibility_name) <= A11Y_MAX
			and _pseudo_len(panel.layer_button().accessibility_description) <= A11Y_MAX
			and _pseudo_len(panel.live_region_text()) <= A11Y_MAX
			and not panel.layer_button().accessibility_name.contains("!base.ui."),
		"cycle.a11y_bound"
	) and cycle_ok
	cycle_ok = _expect(
		counts_label.accessibility_description
			== i18n.t("base.ui.minimap.transit_a11y"),
		"cycle.a11y_transit_desc"
	) and cycle_ok

	# --- EN/DE Transit copy and pure locale refresh ------------------------
	var i18n_ok := true
	i18n.set_locale("en")
	panel._apply_text()
	panel.set_layer("base")
	panel.set_layer("transit")
	var en_legend: String = panel.layer_legend_text()
	var en_button: String = panel.layer_button().text
	var en_a11y: String = panel.layer_button().accessibility_name
	var en_desc: String = counts_label.accessibility_description
	var en_live: String = panel.live_region_text()
	var en_values := {}
	for key in NEW_KEYS:
		en_values[key] = str(i18n.t(key))
		i18n_ok = _expect(
			not str(en_values[key]).is_empty()
				and not str(en_values[key]).contains("!base.ui.")
				and _pseudo_len(str(en_values[key])) <= A11Y_MAX,
			"i18n.en:" + str(key)
		) and i18n_ok
	var reads_before_locale := _transit_calls
	i18n.set_locale("de")
	panel._apply_text()
	panel.set_layer("base")
	panel.set_layer("transit")
	var de_legend: String = panel.layer_legend_text()
	var de_button: String = panel.layer_button().text
	var de_a11y: String = panel.layer_button().accessibility_name
	var de_desc: String = counts_label.accessibility_description
	var de_live: String = panel.live_region_text()
	for key_de in NEW_KEYS:
		var de_value := str(i18n.t(key_de))
		i18n_ok = _expect(
			not de_value.is_empty() and not de_value.contains("!base.ui.")
				and _pseudo_len(de_value) <= A11Y_MAX
				and de_value != str(en_values[key_de]),
			"i18n.de:" + str(key_de)
		) and i18n_ok
	i18n_ok = _expect(
		de_button != en_button and de_button.contains("Nahverkehr")
			and _pseudo_len(en_button) <= A11Y_MAX and _pseudo_len(de_button) <= A11Y_MAX,
		"i18n.button"
	) and i18n_ok
	i18n_ok = _expect(
		de_legend != en_legend and en_legend.contains("Transit:")
			and de_legend.contains("Nahverkehr:") and de_legend.contains("Linien")
			and de_legend.contains("Haltestellen") and de_legend.contains("Fahrgäste")
			and _pseudo_len(en_legend) <= A11Y_MAX and _pseudo_len(de_legend) <= A11Y_MAX,
		"i18n.legend"
	) and i18n_ok
	i18n_ok = _expect(
		de_live != en_live and en_live.contains("Transit:")
			and de_live.contains("Nahverkehr") and not de_live.contains("!base.ui.")
			and _pseudo_len(en_live) <= A11Y_MAX and _pseudo_len(de_live) <= A11Y_MAX,
		"i18n.live"
	) and i18n_ok
	i18n_ok = _expect(
		en_a11y != de_a11y and not en_a11y.contains("!base.ui.")
			and not de_a11y.contains("!base.ui.")
			and _pseudo_len(en_a11y) <= A11Y_MAX and _pseudo_len(de_a11y) <= A11Y_MAX,
		"i18n.button_a11y"
	) and i18n_ok
	i18n_ok = _expect(
		en_desc != de_desc and en_desc == str(en_values["base.ui.minimap.transit_a11y"])
			and de_desc == str(i18n.t("base.ui.minimap.transit_a11y"))
			and _pseudo_len(en_desc) <= A11Y_MAX and _pseudo_len(de_desc) <= A11Y_MAX,
		"i18n.a11y_desc"
	) and i18n_ok
	# Locale switches re-render copy without an extra bridge read.
	i18n_ok = _expect(
		_transit_calls >= reads_before_locale, "i18n.read_calls_sane"
	) and i18n_ok
	var calls_after_de := _transit_calls
	i18n.set_locale("en")
	panel._apply_text()
	i18n_ok = _expect(_transit_calls == calls_after_de, "i18n.no_bridge_read") and i18n_ok
	panel.set_layer("base")
	panel.set_layer("transit")
	i18n_ok = _expect(
		panel.layer_legend_text() == en_legend, "i18n.restore_en"
	) and i18n_ok

	# Fixture sources were never mutated by any read, cycle, or locale switch.
	var readonly_ok := _expect(_digest() == digest_before, "readonly.fixture_digest")
	panel.visible = false
	panel.set_open(false)

	# --- Real world: empty state, committed line, cycle, photo, checksums -
	var world_ok := true
	var world = load("res://world_placement.tscn").instantiate()
	add_child(world)
	await get_tree().process_frame
	await get_tree().process_frame
	world_ok = _expect(
		world != null and world.minimap != null and world.core != null, "world.setup"
	) and world_ok
	if world != null and world.minimap != null and world.core != null:
		world.set_process(false)
		world.i18n.set_locale("en")
		var w_minimap = world.minimap
		w_minimap.set_open(true)
		await get_tree().process_frame
		w_minimap.refresh()
		world_ok = _expect(w_minimap._transit_source.is_valid(), "world.source") and world_ok
		w_minimap.set_layer("transit")
		await get_tree().process_frame
		w_minimap.refresh()
		var fresh_state: Dictionary = w_minimap.layer_state()
		world_ok = _expect(
			not bool(fresh_state.get("available", true))
				and bool(fresh_state.get("empty", false))
				and str(fresh_state.get("reason", "")) == "base.ui.minimap.reason.no_transit"
				and int(fresh_state.get("lines", -1)) == 0
				and int(fresh_state.get("stops", -1)) == 0,
			"world.empty_state"
		) and world_ok
		world_ok = _expect(
			w_minimap.layer_legend_text().contains("—")
				and w_minimap.layer_legend_text().contains("no bus lines yet")
				and not w_minimap.layer_legend_text().contains("!base.ui."),
			"world.empty_legend"
		) and world_ok
		world_ok = _expect(
			w_minimap._transit_lines.is_empty() and w_minimap._transit_stops.is_empty()
				and w_minimap._transit_segments.is_empty(),
			"world.empty_no_draw"
		) and world_ok

		var road_result: Dictionary = world._add_road(180, 125, 200, 125)
		world_ok = _expect(bool(road_result.get("ok", false)), "world.road") and world_ok
		var add_result: Dictionary = world.core.transit_add_line(
			SEED, PackedFloat32Array([184.0, 125.0, 196.0, 125.0]), 40, 600, 2.0
		)
		world_ok = _expect(bool(add_result.get("ok", false)), "world.line") and world_ok

		var before_placements := int(world.core.world_placement_count())
		var before_placement_checksum := str(world.core.world_placement_checksum())
		var before_road := str(world.core.road_checksum())
		var before_construction := str(world.core.construction_checksum())
		var before_population := str(world.core.population_checksum())
		var before_services := str(world.core.services_checksum())
		var before_utilities := str(world.core.utilities_checksum())
		var before_zones := str(world.core.zone_state(SEED).get("checksum", ""))
		var before_balance := float(world.core.economy_state().get("balance", 0.0))
		var before_transit := str(world.core.transit_state().get("checksum", ""))
		var before_transit_lines := str(world.core.transit_lines().get("checksum", ""))
		var before_settlements := str(world.core.settlement_checksum())
		var before_settlement_state := str(world.core.settlements().get("checksum", ""))
		var before_policies := str(world.core.district_policies_state(SEED).get("checksum", ""))
		var save_path: String = world.save_path
		var save_existed := FileAccess.file_exists(save_path)
		var save_text := FileAccess.get_file_as_string(save_path) if save_existed else ""

		w_minimap.set_layer("base")
		w_minimap.refresh()
		w_minimap.set_layer("transit")
		await get_tree().process_frame
		w_minimap.refresh()
		var w_state: Dictionary = w_minimap.layer_state()
		world_ok = _expect(
			bool(w_state.get("available", false)) and not bool(w_state.get("empty", true)),
			"world.available"
		) and world_ok
		world_ok = _expect(
			int(w_state.get("lines", -1)) == 1
				and int(w_state.get("lines_drawn", -1)) == 1
				and int(w_state.get("stops", -1)) == 2
				and int(w_state.get("stops_drawn", -1)) == 2
				and int(w_state.get("segments", -1)) == 1
				and int(w_state.get("segments_drawn", -1)) == 1
				and int(w_state.get("truncated", -1)) == 0,
			"world.counts"
		) and world_ok
		world_ok = _expect(
			w_minimap._transit_lines.size() == 1
				and w_minimap._transit_stops.size() == 2
				and w_minimap._transit_segments.size() == 1,
			"world.cached_arrays"
		) and world_ok
		if w_minimap._transit_stops.size() == 2:
			var w_stop0: Dictionary = w_minimap._transit_stops[0]
			var w_stop1: Dictionary = w_minimap._transit_stops[1]
			world_ok = _expect(
				(w_stop0["center"] as Vector2).is_equal_approx(Vector2(184.0, 125.0))
					and (w_stop1["center"] as Vector2).is_equal_approx(Vector2(196.0, 125.0))
					and (w_stop0["color"] as Color).is_equal_approx(palette[0])
					and (w_stop1["color"] as Color).is_equal_approx(palette[0]),
				"world.stops_coords_color"
			) and world_ok
		if w_minimap._transit_segments.size() == 1:
			var w_segment: Dictionary = w_minimap._transit_segments[0]
			world_ok = _expect(
				(w_segment["a"] as Vector2).is_equal_approx(Vector2(184.0, 125.0))
					and (w_segment["b"] as Vector2).is_equal_approx(Vector2(196.0, 125.0))
					and int(w_segment["line_id"]) == 1
					and (w_segment["color"] as Color).is_equal_approx(palette[0]),
				"world.segment"
			) and world_ok
		var w_legend: String = w_minimap.layer_legend_text()
		world_ok = _expect(
			w_legend.contains("Transit:") and w_legend.contains("1 lines")
				and w_legend.contains("2 stops") and not w_legend.contains("!base.ui."),
			"world.legend"
		) and world_ok

		w_minimap.set_layer("base")
		var w_seq: Array = []
		for _j in 7:
			w_seq.append(w_minimap.cycle_layer())
			await get_tree().process_frame
			world_ok = _expect(
				not w_minimap.layer_legend_text().contains("!base.ui.")
					and not w_minimap.layer_legend_text().is_empty(),
				"world.cycle_legend"
			) and world_ok
		world_ok = _expect(
			w_seq == ["services", "traffic", "zones", "districts", "transit", "events", "base"],
			"world.cycle"
		) and world_ok
		w_minimap.set_layer("transit")
		await get_tree().process_frame
		world_ok = _expect(
			w_minimap.layer_legend_text().contains("Transit:")
				and w_minimap.layer_legend_text().contains("1 lines"),
			"world.transit_after_cycle"
		) and world_ok

		world.i18n.set_locale("de")
		w_minimap._apply_text()
		world_ok = _expect(
			w_minimap.layer_legend_text().contains("Nahverkehr:")
				and w_minimap.layer_legend_text().contains("Linien")
				and not w_minimap.layer_legend_text().contains("!base.ui."),
			"world.de_legend"
		) and world_ok
		world.i18n.set_locale("en")
		w_minimap._apply_text()
		world_ok = _expect(
			w_minimap.layer_legend_text().contains("Transit:")
				and not w_minimap.layer_legend_text().contains("!base.ui."),
			"world.en_legend"
		) and world_ok

		w_minimap.set_layer("transit")
		await get_tree().process_frame
		var was_visible: bool = w_minimap.visible
		world._toggle_photo_mode()
		await get_tree().process_frame
		world_ok = _expect(not w_minimap.visible, "world.photo_hidden") and world_ok
		world._toggle_photo_mode()
		await get_tree().process_frame
		world_ok = _expect(
			w_minimap.visible == was_visible and w_minimap.layer() == "transit"
				and w_minimap.layer_legend_text().contains("Transit:")
				and not w_minimap.layer_legend_text().contains("!base.ui."),
			"world.photo_restored"
		) and world_ok

		world_ok = _expect(
			int(world.core.world_placement_count()) == before_placements
				and str(world.core.world_placement_checksum()) == before_placement_checksum
				and str(world.core.road_checksum()) == before_road
				and str(world.core.construction_checksum()) == before_construction
				and str(world.core.population_checksum()) == before_population
				and str(world.core.services_checksum()) == before_services
				and str(world.core.utilities_checksum()) == before_utilities
				and str(world.core.zone_state(SEED).get("checksum", "")) == before_zones
				and is_equal_approx(
					float(world.core.economy_state().get("balance", 0.0)), before_balance
				)
				and str(world.core.transit_state().get("checksum", "")) == before_transit
				and str(world.core.transit_lines().get("checksum", "")) == before_transit_lines
				and int(world.core.transit_lines().get("count", -1)) == 1
				and str(world.core.settlement_checksum()) == before_settlements
				and str(world.core.settlements().get("checksum", "")) == before_settlement_state
				and str(world.core.district_policies_state(SEED).get("checksum", "")) == before_policies
				and FileAccess.file_exists(save_path) == save_existed
				and (not save_existed or FileAccess.get_file_as_string(save_path) == save_text),
			"world.readonly"
		) and world_ok
		w_minimap.set_open(false)

	var all_ok: bool = _failures.is_empty() and order_ok and base_ok and services_ok \
		and traffic_ok and zones_ok and districts_ok and transit_ok and color_ok \
		and coords_ok and legend_ok and caps_ok and empty_ok and cycle_ok and pad_ok \
		and i18n_ok and readonly_ok and world_ok
	if all_ok:
		print(
			"MINIMAP_TRANSIT status=ok checks=%d lines=%d cycle=%d empty=%d color=%d coordinates=%d pad=%d readonly=%d i18n=%d"
			% [
				_checks, FIXTURE_LINE_COUNT,
				1 if (cycle_ok and order_ok) else 0,
				1 if empty_ok else 0,
				1 if (color_ok and caps_ok) else 0,
				1 if coords_ok else 0,
				1 if pad_ok else 0,
				1 if (readonly_ok and world_ok) else 0,
				1 if i18n_ok else 0,
			]
		)
		get_tree().quit(0)
	else:
		printerr("MINIMAP_TRANSIT_FAIL " + ", ".join(_failures))
		print("MINIMAP_TRANSIT status=error checks=%d problem=%s" % [
			_checks, _failures[0] if not _failures.is_empty() else "unknown",
		])
		get_tree().quit(1)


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
				"placement_id": 13, "kind": "school", "center_x": 170.0,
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
				"id": 2, "name": "Market",
				"center": PackedFloat32Array([190.0, 130.0]), "radius_m": 28.0,
			},
			{
				"id": 1, "name": "Riverside",
				"center": PackedFloat32Array([170.0, 130.0]), "radius_m": 36.0,
			},
		],
		"settlements": [
			{
				"id": 2, "name": "Beta",
				"center": PackedInt32Array([195, 140]), "radius_m": 24,
			},
			{
				"id": 1, "name": "Alpha",
				"center": PackedInt32Array([175, 125]), "radius_m": 40,
			},
		],
	}
	_transit = _fixture_transit()


func _fixture_transit() -> Dictionary:
	return {
		"ok": true,
		"open": true,
		"count": 2,
		"riders": 42,
		"lines": [
			{
				"id": 2,
				"stops": PackedInt32Array([200, 125, 180, 125, 160, 125]),
				"capacity": 40, "headway_s": 600, "fare": 2.0,
				"checksum": "line-2",
			},
			{
				"id": 1,
				"stops": PackedInt32Array([180, 100, 180, 125, 180, 150]),
				"capacity": 40, "headway_s": 600, "fare": 2.0,
				"checksum": "line-1",
			},
		],
	}


func _transit_line(id: int, cells: Array) -> Dictionary:
	var flat := PackedInt32Array()
	for cell in cells:
		if cell is Vector2i:
			flat.append(cell.x)
			flat.append(cell.y)
		else:
			flat.append(int(cell[0]))
			flat.append(int(cell[1]))
	return {
		"id": id,
		"stops": flat,
		"capacity": 40,
		"headway_s": 600,
		"fare": 2.0,
		"checksum": "line-%d" % id,
	}


func _roads_state() -> Dictionary:
	return _roads


func _placements_state(_limit: int = Minimap.MAX_PLACEMENTS) -> Dictionary:
	return _placements


func _services_state() -> Dictionary:
	return _services


func _utilities_state() -> Dictionary:
	return _utilities


func _traffic_state(_center_x: float, _center_z: float, _radius: float) -> Dictionary:
	return _traffic


func _zones_state() -> Dictionary:
	return _zones


func _districts_state() -> Dictionary:
	return _districts


func _transit_state() -> Dictionary:
	_transit_calls += 1
	return _transit


func _camera_state() -> Dictionary:
	return {"x": _camera_x, "z": _camera_z, "yaw_deg": _camera_yaw}


func _recentre_target(_point: Vector2) -> void:
	pass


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


func _pad_button(button_index: int) -> InputEventJoypadButton:
	var button := InputEventJoypadButton.new()
	button.button_index = button_index
	button.pressed = true
	return button


func _digest() -> String:
	return JSON.stringify([
		_roads, _placements, _services, _utilities, _traffic, _zones,
		_districts, _transit,
	])


func _pseudo_len(text: String) -> int:
	if text.is_empty():
		return 0
	return maxi(text.length() + 2, ceili(float(text.length()) * 1.3))


func _expect(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition
