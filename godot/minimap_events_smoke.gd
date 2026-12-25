extends Node

## Headless contract for the read-only minimap Events layer (seventh session
## layer after Transit).
##
## A fixture panel is driven with fixed bridge-shaped sources, then the real
## world scene is booted in an isolated user dir. It covers:
##   * active/upcoming markers from authoritative `events_state()` rows only
##     (x/z or cell coordinates through the shared world-to-panel transform),
##     active first by soonest end, then upcoming by soonest start, stable
##     id/cell tie-break;
##   * malformed, non-finite, out-of-range, negative-id and missing-day rows
##     counted as skipped (never fabricated);
##   * deterministic cap at 256 with `+N more` overflow and payload-order
##     independence;
##   * distinct active (warm filled circle) vs upcoming (cool hollow diamond)
##     marker colors/shapes across all five color modes, Off exact, live recolor
##     with no source reads;
##   * legend entries/swatches, count summary, Events hint, named empty state
##     ("No active or upcoming events"), unavailable/missing-source fail-closed;
##   * lazy reads (only while Events is active), non-Events hiding/clearing,
##     0.5 s static refresh cadence;
##   * focus, local L/button/pad cycle/wrap, hide/show retention, photo mode,
##     Reduced motion, read-only fixture/world checksums and save bytes;
##   * EN/DE copy and bounded a11y names/descriptions after pseudo expansion.
##
## Prints once:
##   MINIMAP_EVENTS status=ok checks=<n> active=1 upcoming=1 order=1 skip=1 cap=1 legend=1 hide=1 pad=1 photo=1 reduced=1 readonly=1 i18n=1
##   MINIMAP_EVENTS_SMOKE status=ok

const MenuSettings = preload("res://menu_settings.gd")
const OverlayPalette = preload("res://overlay_palette.gd")
const WorldI18n = preload("res://world_i18n.gd")
const Minimap = preload("res://minimap.gd")

const SEED := 2026
const A11Y_MAX := 120
const DAY_SECONDS := 60.0
const MARKET_CELL := Vector2(160.0, 125.0)
const FESTIVAL_CELL := Vector2(180.0, 125.0)
const NEW_KEYS := [
	"base.ui.minimap.hint_events",
	"base.ui.minimap.events_empty",
	"base.ui.minimap.legend.event_active",
	"base.ui.minimap.legend.event_upcoming",
	"base.ui.minimap.layer.events",
	"base.ui.minimap.layer_events",
	"base.ui.minimap.reason.event_data",
	"base.ui.minimap.reason.no_events",
]

var _checks := 0
var _failures: PackedStringArray = []
var _roads: Dictionary = {}
var _placements: Dictionary = {}
var _events: Dictionary = {}
var _camera_x := 180.0
var _camera_z := 130.0
var _camera_yaw := 0.0
var _event_calls := 0
var _other_calls := 0
var _recentre_calls := 0
var _world
var _completed := false


func _ready() -> void:
	await _run()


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


func _ids(markers: Array) -> Array:
	var out: Array = []
	for item in markers:
		out.append(int(item.get("id", -1)))
	return out


func _statuses(markers: Array) -> Array:
	var out: Array = []
	for item in markers:
		out.append(str(item.get("status", "")))
	return out


func _marker_sig(markers: Array) -> String:
	var parts: Array[String] = []
	for item in markers:
		var center: Vector2 = item["center"]
		parts.append("%d|%s|%d|%d|%.4f,%.4f|%s" % [
			int(item.get("id", -1)),
			str(item.get("status", "")),
			int(item.get("start_day", -1)),
			int(item.get("end_day", -1)),
			center.x, center.y,
			_color_sig(item.get("color", Color.BLACK) as Color),
		])
	return "\n".join(parts)


func _entry_by_id(entries: Array, id: String) -> Dictionary:
	for entry in entries:
		if str(entry.get("id", "")) == id:
			return entry
	return {}


func _swatch_colors(panel, id: String) -> Array:
	var out: Array = []
	for swatch in panel.legend_swatches():
		if str(swatch.get("id", "")) == id:
			out.append(swatch["color"] as Color)
	return out


func _digest() -> String:
	return JSON.stringify([_roads, _placements, _events, _camera_x, _camera_z, _camera_yaw])


func _pad_button(button_index: int) -> InputEventJoypadButton:
	var button := InputEventJoypadButton.new()
	button.button_index = button_index
	button.pressed = true
	return button


func _pad_motion(axis: int, value: float) -> InputEventJoypadMotion:
	var motion := InputEventJoypadMotion.new()
	motion.axis = axis
	motion.axis_value = value
	return motion


func _placement(
	id: int, center: Vector3, width: float, depth: float, residents: int, jobs: int
) -> Dictionary:
	return {
		"id": id,
		"center": PackedFloat32Array([center.x, center.y, center.z]),
		"footprint": PackedFloat32Array([width, depth]),
		"rotation_deg": 0.0,
		"resident_capacity": residents,
		"job_slots": jobs,
	}


func _build_fixtures() -> void:
	_roads = {
		"open": true,
		"count": 2,
		"roads": [
			{
				"id": 1,
				"start": PackedInt32Array([150, 125]),
				"end": PackedInt32Array([220, 125]),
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
		"count": 2,
		"placements": [
			_placement(1, Vector3(170.0, 40.0, 130.0), 6.0, 5.0, 6, 0),
			_placement(2, Vector3(190.0, 40.0, 130.0), 8.0, 6.0, 0, 12),
		],
	}
	_events = {
		"ok": true,
		"open": true,
		"day": 5,
		"active": [
			{"id": 9, "kind": "festival", "x": 200.0, "z": 140.0, "start_day": 4, "end_day": 12},
			{"id": 3, "kind": "market", "x": 170.0, "z": 130.0, "start_day": 4, "end_day": 8},
			{"id": 7, "kind": "fair", "x": 180.0, "z": 120.0, "start_day": 4, "end_day": 8},
			{"id": 5, "kind": "market", "cell": Vector2(190.0, 125.0), "start_day": 4, "end_day": 9},
			"not-a-dictionary",
			{"id": -1, "kind": "market", "x": 170.0, "z": 130.0, "start_day": 4, "end_day": 8},
			{"id": 30, "kind": "market", "x": INF, "z": 130.0, "start_day": 4, "end_day": 8},
			{"id": 31, "kind": "market", "x": "bad", "z": 130.0, "start_day": 4, "end_day": 8},
			{"id": 32, "kind": "market", "x": 1000001.0, "z": 0.0, "start_day": 4, "end_day": 8},
			{"id": 33, "kind": "market", "x": 10.0, "z": 20.0, "start_day": 4},
			{"id": 34, "kind": "market", "x": 10.0, "z": 20.0, "start_day": 4, "end_day": "x"},
		],
		"upcoming": [
			{"id": 12, "kind": "fair", "x": 185.0, "z": 135.0, "start_day": 10, "end_day": 12},
			{"id": 10, "kind": "festival", "cell": [165.0, 135.0], "start_day": 7, "end_day": 9},
			{"id": 11, "kind": "market", "x": 160.0, "z": 115.0, "start_day": 10, "end_day": 11},
			{"id": 40, "kind": "market", "cell": Vector2(INF, 0.0), "start_day": 7, "end_day": 9},
			{"id": 41, "kind": "market", "cell": [1.0], "start_day": 7, "end_day": 9},
			{"id": 42, "kind": "market", "x": 0.0, "z": 0.0, "start_day": -1, "end_day": 2},
		],
	}


func _run() -> void:
	MenuSettings.apply_color_mode("off")
	_build_fixtures()

	var i18n = WorldI18n.new()
	i18n.set_locale("en")
	var panel = Minimap.new()
	panel.name = "Minimap"
	panel.size = Vector2(400.0, 400.0)
	add_child(panel)
	panel.configure(
		i18n,
		Callable(self, "_roads_state"),
		Callable(self, "_placements_state"),
		Callable(self, "_camera_state"),
		Callable(self, "_recentre_target"),
		Callable(self, "_other_state"),
		Callable(self, "_other_state"),
		Callable(self, "_traffic_other_state"),
		Callable(self, "_other_state"),
		Callable(self, "_other_state"),
		Callable(self, "_other_state"),
		Callable(self, "_other_state"),
		Callable(self, "_events_state")
	)
	await get_tree().process_frame
	var digest_before := _digest()
	panel.set_open(true)

	# --- Layer order, lazy reads, active/upcoming parsing ----------------
	var order_ok := true
	order_ok = _check(
		Minimap.LAYER_ORDER == [
			"base", "services", "traffic", "zones", "districts", "transit", "events",
		],
		"order.constant"
	) and order_ok
	order_ok = _check(
		panel.layer() == "base" and _event_calls == 0, "order.lazy_base"
	) and order_ok
	panel.set_layer("events")
	order_ok = _check(
		panel.layer() == "events" and _event_calls == 1, "order.events_once"
	) and order_ok

	var markers: Array = panel.event_markers()
	var stats: Dictionary = panel.event_stats()
	var state: Dictionary = panel.layer_state()
	order_ok = _check(
		_ids(markers) == [3, 7, 5, 9, 10, 11, 12],
		"order.marker_ids"
	) and order_ok
	order_ok = _check(
		_statuses(markers) == [
			"active", "active", "active", "active", "upcoming", "upcoming", "upcoming",
		],
		"order.statuses"
	) and order_ok
	order_ok = _check(
		int(stats.get("total", -1)) == 17
			and int(stats.get("active", -1)) == 4
			and int(stats.get("upcoming", -1)) == 3
			and int(stats.get("skipped", -1)) == 10
			and int(stats.get("drawn", -1)) == 7
			and int(stats.get("active_drawn", -1)) == 4
			and int(stats.get("upcoming_drawn", -1)) == 3
			and int(stats.get("truncated", -1)) == 0,
		"order.stats"
	) and order_ok
	order_ok = _check(
		bool(state.get("available", false))
			and not bool(state.get("empty", true))
			and str(state.get("reason", "x")) == ""
			and int(state.get("active", -1)) == 4
			and int(state.get("upcoming", -1)) == 3
			and int(state.get("skipped", -1)) == 10
			and str(state.get("event_state", "")) == "active"
			and int(panel.marker_counts().get("events", -1)) == 7,
		"state.summary"
	) and order_ok
	# Cell-only rows project through the same world->panel transform.
	order_ok = _check(
		(markers[2]["center"] as Vector2).is_equal_approx(Vector2(190.0, 125.0))
			and (markers[4]["center"] as Vector2).is_equal_approx(Vector2(165.0, 135.0))
			and panel.world_to_panel(Vector2(190.0, 125.0))
				.is_equal_approx(panel._to_panel(markers[2]["center"])),
		"order.cell_projection"
	) and order_ok
	var map_rect: Rect2 = panel.map_area()
	for i in markers.size():
		var polygon: PackedVector2Array = panel.event_marker_polygon(i)
		var inside := polygon.size() >= 3
		for point in polygon:
			inside = inside and point.x >= map_rect.position.x - 0.001 \
				and point.x <= map_rect.end.x + 0.001 \
				and point.y >= map_rect.position.y - 0.001 \
				and point.y <= map_rect.end.y + 0.001
		order_ok = _check(inside, "projection.clipped:%d" % i) and order_ok
	var hit0 := panel.event_marker_at(panel.world_to_panel(markers[0]["center"]))
	var hit4 := panel.event_marker_at(panel.world_to_panel(markers[4]["center"]))
	order_ok = _check(
		hit0 >= 0 and int(markers[hit0].get("id", -1)) == 3
			and hit4 >= 0 and int(markers[hit4].get("id", -1)) == 10
			and panel.event_marker_polygon(-1).is_empty()
			and panel.event_marker_polygon(99).is_empty(),
		"projection.hit_test"
	) and order_ok

	# --- Distinct active/upcoming style + palette ------------------------
	var style_ok := true
	var palette_off := OverlayPalette.minimap("off")
	var active_color: Color = markers[0]["color"]
	var upcoming_color: Color = markers[4]["color"]
	style_ok = _check(
		_color_exact(active_color, Minimap.EVENT_ACTIVE_COLOR as Color)
			and _color_exact(upcoming_color, Minimap.EVENT_UPCOMING_COLOR as Color)
			and _color_exact(active_color, palette_off["event_active"] as Color)
			and _color_exact(upcoming_color, palette_off["event_upcoming"] as Color)
			and _rgb_distance(active_color, upcoming_color) >= 0.30
			and _rgb_distance(active_color, palette_off["road"] as Color) >= 0.25
			and _rgb_distance(upcoming_color, palette_off["road"] as Color) >= 0.25,
		"palette.off_distinct"
	) and style_ok
	style_ok = _check(
		panel.event_marker_polygon(0).size() != panel.event_marker_polygon(4).size(),
		"style.shape_distinct"
	) and style_ok
	var source_text := FileAccess.get_file_as_string("res://minimap.gd")
	style_ok = _check(
		source_text.contains("func _draw_event_marker")
			and source_text.contains("EVENT_UPCOMING_FILL_ALPHA")
			and source_text.contains("_event_marker_panel_polygon"),
		"style.distinct_draw"
	) and style_ok
	var palette_sigs := {}
	for mode in ["off", "high_contrast", "protanopia", "deuteranopia", "tritanopia"]:
		var palette := OverlayPalette.minimap(mode)
		var expected_active: Color = palette["event_active"]
		var expected_upcoming: Color = palette["event_upcoming"]
		palette_sigs[_color_sig(expected_active) + "|" + _color_sig(expected_upcoming)] = true
		panel.set_palette_mode(mode)
		var current: Array = panel.event_markers()
		style_ok = _check(
			current.size() == 7
				and _color_exact(current[0]["color"] as Color, expected_active)
				and _color_exact(current[4]["color"] as Color, expected_upcoming)
				and _color_exact(panel._palette["event_active"] as Color, expected_active)
				and _color_exact(panel._palette["event_upcoming"] as Color, expected_upcoming)
				and _swatch_colors(panel, "event_active").size() == 1
				and _swatch_colors(panel, "event_upcoming").size() == 1
				and _rgb_distance(expected_active, expected_upcoming) >= 0.30
				and _rgb_distance(expected_active, palette["road"] as Color) >= 0.20
				and _rgb_distance(expected_upcoming, palette["road"] as Color) >= 0.20,
			"palette.mode:%s" % mode
		) and style_ok
	style_ok = _check(palette_sigs.size() == 5, "palette.modes_unique") and style_ok
	var calls_before_recolor := _event_calls
	panel.set_palette_mode("off")
	style_ok = _check(
		_event_calls == calls_before_recolor
			and _color_exact(
				panel.event_markers()[0]["color"] as Color,
				Minimap.EVENT_ACTIVE_COLOR as Color
			)
			and _color_exact(
				panel.event_markers()[4]["color"] as Color,
				Minimap.EVENT_UPCOMING_COLOR as Color
			),
		"palette.off_restore_no_reads"
	) and style_ok

	# --- Legend/count/hint/empty state -----------------------------------
	var legend_ok := true
	legend_ok = _check(
		panel.layer_legend_text() == "Events: 4 active · 3 upcoming"
			and str(panel.layer_state().get("legend", "")) == panel.layer_legend_text()
			and panel.legend_text() == "Active event · Upcoming event",
		"legend.text"
	) and legend_ok
	var entries: Array = panel.legend_entries()
	var active_entry := _entry_by_id(entries, "event_active")
	var upcoming_entry := _entry_by_id(entries, "event_upcoming")
	legend_ok = _check(
		entries.size() == 2
			and not active_entry.is_empty()
			and not upcoming_entry.is_empty()
			and str(active_entry.get("label", "")) == "Active event"
			and str(upcoming_entry.get("label", "")) == "Upcoming event"
			and str(active_entry.get("kind", "")) == "circle"
			and str(upcoming_entry.get("kind", "")) == "diamond"
			and active_entry.get("palette_keys", []) == ["event_active"]
			and upcoming_entry.get("palette_keys", []) == ["event_upcoming"]
			and _color_exact(active_entry["color"] as Color, Minimap.EVENT_ACTIVE_COLOR as Color)
			and _color_exact(
				upcoming_entry["color"] as Color, Minimap.EVENT_UPCOMING_COLOR as Color
			),
		"legend.entries"
	) and legend_ok
	legend_ok = _check(
		panel.layer_button().text == "Layer: Events"
			and panel.hint_text().contains("Events")
			and panel.hint_text().contains("L: layer")
			and panel.legend_status() == "ok",
		"legend.button_hint"
	) and legend_ok
	legend_ok = _check(
		_pseudo_len(panel._counts_label.accessibility_name) <= A11Y_MAX
			and _pseudo_len(panel._counts_label.accessibility_description) <= A11Y_MAX
			and _pseudo_len(panel._hint_label.accessibility_name) <= A11Y_MAX
			and _pseudo_len(panel._hint_label.accessibility_description) <= A11Y_MAX
			and _pseudo_len(panel.legend_a11y_text()) <= A11Y_MAX
			and _pseudo_len(panel._legend.accessibility_description) <= A11Y_MAX
			and _pseudo_len(panel.accessibility_name) <= A11Y_MAX
			and _pseudo_len(panel.accessibility_description) <= A11Y_MAX,
		"legend.a11y_bounds_en"
	) and legend_ok
	# Named empty state and fail-closed unavailable shapes.
	var saved_events: Dictionary = _events
	_events = {"ok": true, "open": true, "day": 0, "active": [], "upcoming": []}
	panel.refresh()
	var empty_state: Dictionary = panel.layer_state()
	legend_ok = _check(
		bool(empty_state.get("available", false))
			and bool(empty_state.get("empty", false))
			and str(empty_state.get("event_state", "")) == "empty"
			and str(empty_state.get("reason", "")) == "base.ui.minimap.reason.no_events"
			and panel.event_markers().is_empty()
			and panel.event_marker_polygon(0).is_empty()
			and panel.event_marker_at(panel.world_to_panel(Vector2(190.0, 125.0))) == -1
			and panel.layer_legend_text() == "No active or upcoming events"
			and panel.legend_status() == "empty"
			and panel.legend_text() == "No active or upcoming events"
			and panel.legend_entries().is_empty()
			and panel.legend_swatches().is_empty()
			and panel.legend_key_entries().size() == 2
			and panel.hint_text().contains("Events"),
		"empty.named_state"
	) and legend_ok
	_events = {
		"ok": true, "open": true, "day": 0, "active": [{"id": 1, "x": INF, "z": 0.0}],
		"upcoming": [],
	}
	panel.refresh()
	var skipped_state: Dictionary = panel.layer_state()
	legend_ok = _check(
		bool(skipped_state.get("empty", false))
			and int(skipped_state.get("skipped", -1)) == 1
			and panel.layer_legend_text() == "No active or upcoming events",
		"empty.all_skipped"
	) and legend_ok
	_events = {"ok": false, "active": [], "upcoming": []}
	panel.refresh()
	legend_ok = _check(
		not bool(panel.layer_state().get("available", true))
			and str(panel.layer_state().get("reason", ""))
				== "base.ui.minimap.reason.event_data"
			and panel.layer_legend_text().contains("—")
			and panel.layer_legend_text().contains("event data unavailable")
			and panel.event_markers().is_empty(),
		"empty.failed_closed"
	) and legend_ok
	_events = {"ok": true, "active": "bad", "upcoming": []}
	panel.refresh()
	legend_ok = _check(
		not bool(panel.layer_state().get("available", true))
			and str(panel.layer_state().get("reason", ""))
				== "base.ui.minimap.reason.event_data",
		"empty.malformed_lists"
	) and legend_ok
	_events = saved_events
	panel.refresh()

	# --- Deterministic cap and payload-order independence ----------------
	var cap_ok := true
	var saved_cap_events := _events
	var active_rows: Array = []
	var upcoming_rows: Array = []
	var cap_active := 130
	var cap_upcoming := 130
	for id in range(cap_active, 0, -1):
		active_rows.append({
			"id": id, "kind": "market",
			"x": 150.0 + float(id % 20) * 2.0,
			"z": 110.0 + float(int(id / 20)) * 2.0,
			"start_day": 1, "end_day": id + 10,
		})
	for offset in range(cap_upcoming, 0, -1):
		var id := 999 + offset
		upcoming_rows.append({
			"id": id, "kind": "festival",
			"x": 150.0 + float(id % 20) * 2.0,
			"z": 120.0 + float(int(id / 20)) * 2.0,
			"start_day": id - 999, "end_day": id - 990,
		})
	_events = {
		"ok": true, "open": true, "day": 1,
		"active": active_rows, "upcoming": upcoming_rows,
	}
	panel.refresh()
	var cap_markers: Array = panel.event_markers()
	var cap_ids := _ids(cap_markers)
	var cap_state: Dictionary = panel.layer_state()
	cap_ok = _check(
		cap_markers.size() == Minimap.MAX_EVENT_MARKERS, "cap.drawn"
	) and cap_ok
	cap_ok = _check(
		cap_ids[0] == 1, "cap.order_first"
	) and cap_ok
	cap_ok = _check(
		cap_ids[cap_active - 1] == cap_active, "cap.order_active_last"
	) and cap_ok
	cap_ok = _check(
		cap_ids[cap_active] == 1000, "cap.order_upcoming_first"
	) and cap_ok
	cap_ok = _check(
		cap_ids[cap_ids.size() - 1] == 1000 + 125, "cap.order_upcoming_last"
	) and cap_ok
	cap_ok = _check(
		int(cap_state.get("active", -1)) == cap_active
			and int(cap_state.get("upcoming", -1)) == cap_upcoming
			and int(cap_state.get("active_drawn", -1)) == cap_active
			and int(cap_state.get("upcoming_drawn", -1)) == 126
			and int(cap_state.get("drawn", -1)) == Minimap.MAX_EVENT_MARKERS
			and int(cap_state.get("truncated", -1)) == 4
			and panel.layer_legend_text()
				== "Events: 130 active · 130 upcoming · +4 more"
			and panel.legend_text() == "Active event · Upcoming event",
		"cap.stats_legend"
	) and cap_ok
	var cap_sig := _marker_sig(cap_markers)
	var reordered_active: Array = active_rows.duplicate(true)
	var reordered_upcoming: Array = upcoming_rows.duplicate(true)
	reordered_active.reverse()
	reordered_upcoming.reverse()
	_events = {
		"ok": true, "open": true, "day": 1,
		"active": reordered_active, "upcoming": reordered_upcoming,
	}
	panel.refresh()
	cap_ok = _check(
		_marker_sig(panel.event_markers()) == cap_sig
			and int(panel.layer_state().get("truncated", -1)) == 4,
		"cap.payload_order_independent"
	) and cap_ok
	_events = saved_cap_events
	panel.refresh()
	cap_ok = _check(
		_ids(panel.event_markers()) == [3, 7, 5, 9, 10, 11, 12],
		"cap.restored"
	) and cap_ok

	# --- Lazy hiding on non-Events layers --------------------------------
	var hide_ok := true
	var calls_before_hide := _event_calls
	for layer_name in ["base", "services", "traffic", "zones", "districts", "transit"]:
		panel.set_layer(layer_name)
		hide_ok = _check(
			panel.layer() == layer_name
				and _event_calls == calls_before_hide
				and panel.event_markers().is_empty()
				and panel.event_marker_polygon(0).is_empty()
				and panel.event_marker_at(panel.world_to_panel(Vector2(190.0, 125.0))) == -1
				and int(panel.marker_counts().get("events", -1)) == 0
				and _entry_by_id(panel.legend_entries(), "event_active").is_empty()
				and _entry_by_id(panel.legend_entries(), "event_upcoming").is_empty()
				and not panel.layer_legend_text().contains("Events:")
				and not panel.hint_text().contains("Events"),
			"hide.%s" % layer_name
		) and hide_ok
	var calls_before_show := _event_calls
	panel.set_layer("events")
	var restored_hit := panel.event_marker_at(panel.world_to_panel(Vector2(190.0, 125.0)))
	hide_ok = _check(
		_event_calls == calls_before_show + 1
			and _ids(panel.event_markers()) == [3, 7, 5, 9, 10, 11, 12]
			and restored_hit >= 0
			and int(panel.event_markers()[restored_hit].get("id", -1)) == 5
			and not _entry_by_id(panel.legend_entries(), "event_active").is_empty()
			and panel.hint_text().contains("Events"),
		"hide.events_restores"
	) and hide_ok

	# --- Focus, local L/button/pad cycle/wrap, cadence -------------------
	var pad_ok := true
	pad_ok = _check(
		panel.focus_mode == Control.FOCUS_ALL
			and panel.layer_button().focus_mode == Control.FOCUS_ALL,
		"pad.focus_modes"
	) and pad_ok
	panel.set_layer("base")
	var seq: Array = []
	var live_texts: Array = []
	var legends: Array = []
	for _i in 7:
		panel._refresh_accum = 0.0
		seq.append(panel.cycle_layer())
		live_texts.append(panel.live_region_text())
		legends.append(panel.layer_legend_text())
	pad_ok = _check(
		seq == [
			"services", "traffic", "zones", "districts", "transit", "events", "base",
		],
		"pad.cycle_order"
	) and pad_ok
	pad_ok = _check(
		panel.layer() == "base"
			and str(legends[5]) == "Events: 4 active · 3 upcoming"
			and str(live_texts[5]).contains("Events:")
			and str(live_texts[5]).contains("4 active")
			and str(live_texts[5]).contains("3 upcoming")
			and panel.live_region().accessibility_live == Minimap.A11Y_LIVE_POLITE,
		"pad.cycle_events_announce"
	) and pad_ok
	panel.set_layer("transit")
	panel.grab_focus()
	pad_ok = _check(panel.has_focus(), "pad.focus_grab") and pad_ok
	pad_ok = _check(panel.handle_key(KEY_L), "pad.key_l") and pad_ok
	pad_ok = _check(panel.layer() == "events", "pad.key_l_events") and pad_ok
	pad_ok = _check(panel.handle_key(KEY_L), "pad.key_l_wrap") and pad_ok
	pad_ok = _check(panel.layer() == "base", "pad.key_l_wrap_base") and pad_ok
	panel.set_layer("transit")
	panel.layer_button().pressed.emit()
	pad_ok = _check(panel.layer() == "events", "pad.button_events") and pad_ok
	panel.set_layer("transit")
	panel.grab_focus()
	var pad_x := _pad_button(JOY_BUTTON_X)
	pad_ok = _check(panel.handle_pad(pad_x), "pad.x") and pad_ok
	pad_ok = _check(panel.layer() == "events", "pad.x_events") and pad_ok
	pad_ok = _check(panel.handle_pad(pad_x), "pad.x_wrap") and pad_ok
	pad_ok = _check(panel.layer() == "base", "pad.x_wrap_base") and pad_ok
	panel.set_layer("events")
	panel.release_focus()
	pad_ok = _check(not panel.handle_pad(pad_x), "pad.unfocused_x") and pad_ok
	pad_ok = _check(panel.layer() == "events", "pad.unfocused_keeps") and pad_ok
	panel.set_layer("base")
	panel.layer_button().grab_focus()
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_A)), "pad.button_a") and pad_ok
	pad_ok = _check(panel.layer() == "services", "pad.button_a_cycles") and pad_ok
	panel.layer_button().release_focus()
	panel.set_layer("events")
	panel.grab_focus()
	_recentre_calls = 0
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_A)), "pad.a_recentre") and pad_ok
	pad_ok = _check(_recentre_calls == 1, "pad.a_recentre_cb") and pad_ok
	pad_ok = _check(
		panel.handle_pad(_pad_motion(JOY_AXIS_TRIGGER_RIGHT, 1.0)), "pad.trigger_zoom"
	) and pad_ok
	panel.handle_pad(_pad_motion(JOY_AXIS_TRIGGER_RIGHT, 0.0))
	panel.reset_view()
	panel.release_focus()
	panel.grab_focus()
	pad_ok = _check(panel.handle_key(KEY_L), "pad.key_l_from_events") and pad_ok
	pad_ok = _check(panel.layer() == "base", "pad.key_l_events_wrap") and pad_ok
	panel.set_layer("events")
	panel.set_open(false)
	pad_ok = _check(panel.layer() == "events", "pad.hide_keeps") and pad_ok
	pad_ok = _check(panel.cycle_layer() == "", "pad.closed_cycle_reject") and pad_ok
	pad_ok = _check(not panel.set_layer("base"), "pad.closed_set_reject") and pad_ok
	pad_ok = _check(not panel.handle_key(KEY_L), "pad.closed_key_reject") and pad_ok
	panel.set_open(true)
	pad_ok = _check(
		panel.layer() == "events"
			and _ids(panel.event_markers()) == [3, 7, 5, 9, 10, 11, 12],
		"pad.show_keeps_refresh"
	) and pad_ok
	panel.release_focus()

	var calls_before_cadence := _event_calls
	panel._refresh_accum = 0.0
	panel._process(0.1)
	panel._process(0.2)
	pad_ok = _check(_event_calls == calls_before_cadence, "cadence.partial") and pad_ok
	panel._process(0.2)
	pad_ok = _check(_event_calls == calls_before_cadence + 1, "cadence.refresh") and pad_ok

	# --- EN/DE copy and bounded a11y -------------------------------------
	var i18n_ok := true
	panel.set_layer("events")
	panel._apply_text()
	var en_legend: String = panel.layer_legend_text()
	var en_hint: String = panel.hint_text()
	var en_entry := _entry_by_id(panel.legend_entries(), "event_active")
	var en_up_entry := _entry_by_id(panel.legend_entries(), "event_upcoming")
	var en_values := {}
	for key in NEW_KEYS:
		en_values[key] = str(i18n.t(key))
		i18n_ok = _check(
			not str(en_values[key]).is_empty()
				and not str(en_values[key]).contains("!base.ui.")
				and _pseudo_len(str(en_values[key])) <= A11Y_MAX,
			"i18n.en:%s" % str(key)
		) and i18n_ok
	i18n.set_locale("de")
	panel._apply_text()
	var de_legend: String = panel.layer_legend_text()
	var de_hint: String = panel.hint_text()
	var de_entry := _entry_by_id(panel.legend_entries(), "event_active")
	var de_up_entry := _entry_by_id(panel.legend_entries(), "event_upcoming")
	for key in NEW_KEYS:
		var de_value := str(i18n.t(key))
		i18n_ok = _check(
			not de_value.is_empty()
				and not de_value.contains("!base.ui.")
				and de_value != str(en_values[key])
				and _pseudo_len(de_value) <= A11Y_MAX,
			"i18n.de:%s" % str(key)
		) and i18n_ok
	i18n_ok = _check(
		de_legend != en_legend
			and de_legend.contains("Ereignisse:")
			and de_legend.contains("4 aktiv")
			and de_legend.contains("3 bevorstehend")
			and de_hint.contains("Ereignisse") and de_hint.contains("Ebene")
			and de_hint != en_hint,
		"i18n.de_legend_hint"
	) and i18n_ok
	i18n_ok = _check(
		str(de_entry.get("label", "")) == "Aktives Ereignis"
			and str(de_up_entry.get("label", "")) == "Bevorstehendes Ereignis"
			and str(en_entry.get("label", "")) == "Active event"
			and str(en_up_entry.get("label", "")) == "Upcoming event",
		"i18n.de_entries"
	) and i18n_ok
	i18n_ok = _check(
		_pseudo_len(panel._counts_label.accessibility_name) <= A11Y_MAX
			and _pseudo_len(panel._counts_label.accessibility_description) <= A11Y_MAX
			and _pseudo_len(panel._hint_label.accessibility_name) <= A11Y_MAX
			and _pseudo_len(panel._hint_label.accessibility_description) <= A11Y_MAX
			and _pseudo_len(panel.legend_a11y_text()) <= A11Y_MAX
			and _pseudo_len(panel._legend.accessibility_description) <= A11Y_MAX
			and _pseudo_len(panel.accessibility_name) <= A11Y_MAX
			and _pseudo_len(panel.accessibility_description) <= A11Y_MAX
			and _pseudo_len(panel.live_region_text()) <= A11Y_MAX,
		"a11y.bounds_de"
	) and i18n_ok
	_events = {"ok": true, "open": true, "day": 0, "active": [], "upcoming": []}
	panel.refresh()
	i18n_ok = _check(
		panel.layer_legend_text() == "Keine aktiven oder bevorstehenden Ereignisse"
			and bool(panel.layer_state().get("empty", false)),
		"i18n.de_empty"
	) and i18n_ok
	_events = saved_events
	i18n.set_locale("en")
	panel._apply_text()
	panel.refresh()
	i18n_ok = _check(
		panel.layer_legend_text() == en_legend and panel.hint_text() == en_hint,
		"i18n.en_restore"
	) and i18n_ok

	# --- Read-only fixture digest ----------------------------------------
	var readonly_ok := _check(_digest() == digest_before, "readonly.fixture_digest")
	readonly_ok = _check(
		_ids(panel.event_markers()) == [3, 7, 5, 9, 10, 11, 12], "readonly.fixture_markers"
	) and readonly_ok
	panel.set_open(false)
	panel.queue_free()
	await get_tree().process_frame

	# --- Real world: events source, schedule, active/upcoming, photo ------
	var world_ok := true
	_world = load("res://world_placement.tscn").instantiate()
	add_child(_world)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	if not _check(
		_world != null and _world.minimap != null and _world.core != null, "world.boot"
	):
		world_ok = false
	else:
		_world.set_process(false)
		_world.time_paused = true
		_world._autosave_allowed = false
		_world._autosave_enabled = false
		_world._autosave_interval = 0.0
		_world.i18n.set_locale("en")
		var w_minimap = _world.minimap
		w_minimap.set_palette_mode("off")
		w_minimap.set_open(true)
		w_minimap.set_layer("events")
		w_minimap.refresh()
		await get_tree().process_frame
		world_ok = _check(w_minimap._events_source.is_valid(), "world.source_wired") and world_ok
		world_ok = _check(
			bool(w_minimap.layer_state().get("available", false))
				and bool(w_minimap.layer_state().get("empty", false))
				and str(w_minimap.layer_state().get("event_state", "")) == "empty"
				and w_minimap.event_markers().is_empty()
				and w_minimap.layer_legend_text() == "No active or upcoming events",
			"world.empty_named"
		) and world_ok

		var market: Dictionary = _world.core.event_schedule_at(
			_world.SEED, "market", MARKET_CELL.x, MARKET_CELL.y
		)
		var festival: Dictionary = _world.core.event_schedule_at(
			_world.SEED, "festival", FESTIVAL_CELL.x, FESTIVAL_CELL.y
		)
		world_ok = _check(
			bool(market.get("ok", false)) and bool(festival.get("ok", false)),
			"world.schedule"
		) and world_ok
		_world._refresh_events_state()
		w_minimap.set_layer("base")
		w_minimap.set_layer("events")
		await get_tree().process_frame
		var w_markers: Array = w_minimap.event_markers()
		var w_state: Dictionary = w_minimap.layer_state()
		world_ok = _check(
			w_markers.size() == 2
				and int(w_state.get("active", -1)) == 0
				and int(w_state.get("upcoming", -1)) == 2
				and int(w_state.get("drawn", -1)) == 2
				and w_minimap.layer_legend_text() == "Events: 0 active · 2 upcoming"
				and str(w_markers[0].get("status", "")) == "upcoming"
				and str(w_markers[1].get("status", "")) == "upcoming",
			"world.upcoming_markers"
		) and world_ok
		var centers: Array = []
		for item in w_markers:
			centers.append(item["center"])
		var has_market_cell := false
		var has_festival_cell := false
		for center in centers:
			has_market_cell = has_market_cell or (center as Vector2).is_equal_approx(MARKET_CELL)
			has_festival_cell = has_festival_cell or (center as Vector2).is_equal_approx(FESTIVAL_CELL)
		world_ok = _check(has_market_cell and has_festival_cell, "world.payload_cells") and world_ok

		_world._advance_construction(DAY_SECONDS)
		await get_tree().process_frame
		w_minimap.refresh()
		var active_markers: Array = w_minimap.event_markers()
		var active_state: Dictionary = w_minimap.layer_state()
		world_ok = _check(
			active_markers.size() == 2
				and int(active_state.get("active", -1)) == 1
				and int(active_state.get("upcoming", -1)) == 1
				and str(active_markers[0].get("status", "")) == "active"
				and str(active_markers[1].get("status", "")) == "upcoming"
				and _color_exact(
					active_markers[0]["color"] as Color, Minimap.EVENT_ACTIVE_COLOR as Color
				)
				and _color_exact(
					active_markers[1]["color"] as Color, Minimap.EVENT_UPCOMING_COLOR as Color
				)
				and w_minimap.layer_legend_text() == "Events: 1 active · 1 upcoming",
			"world.active_first"
		) and world_ok

		var baseline := _world_checksums()
		var save_path: String = str(_world.save_path)
		var save_before := save_path != "" and FileAccess.file_exists(save_path)
		var save_text := FileAccess.get_file_as_string(save_path) if save_before else ""

		# Cycle all layers (including Events) and hide/restore markers.
		w_minimap.set_layer("base")
		var cycle_ok := true
		for _i in 7:
			w_minimap.cycle_layer()
			await get_tree().process_frame
			if w_minimap.layer() != "events":
				cycle_ok = cycle_ok and w_minimap.event_markers().is_empty()
			cycle_ok = cycle_ok and not w_minimap.layer_legend_text().contains("!base.ui.")
		world_ok = _check(cycle_ok and w_minimap.layer() == "base", "world.cycle_hide") and world_ok
		w_minimap.set_layer("events")
		w_minimap.refresh()
		await get_tree().process_frame
		world_ok = _check(
			w_minimap.event_markers().size() == 2
				and w_minimap.layer_legend_text().contains("1 active")
				and w_minimap.layer_legend_text().contains("1 upcoming"),
			"world.events_restore"
		) and world_ok
		world_ok = _check(_world_checksums() == baseline, "world.cycle_readonly") and world_ok

		# Photo mode hides and restores panel, layer, markers and legend.
		var world_photo_ok := _check(
			_world._enter_photo_mode() and _world.photo_mode.is_active(),
			"world.photo_enter"
		)
		world_photo_ok = _check(not w_minimap.visible, "world.photo_hidden") and world_photo_ok
		world_photo_ok = _check(
			_world._exit_photo_mode() and not _world.photo_mode.is_active(),
			"world.photo_exit"
		) and world_photo_ok
		world_photo_ok = _check(
			w_minimap.visible and w_minimap.layer() == "events"
				and w_minimap.event_markers().size() == 2
				and w_minimap.layer_legend_text() == "Events: 1 active · 1 upcoming",
			"world.photo_restored"
		) and world_photo_ok
		world_ok = world_photo_ok and world_ok

		# Reduced motion: cached markers/legend identical across view changes.
		var before_reduced := _marker_sig(w_minimap.event_markers())
		var before_reduced_legend: String = w_minimap.layer_legend_text()
		_world.mayor_camera.set_reduced_motion(true)
		w_minimap.set_zoom(2.0)
		w_minimap.pan_by_pixels(Vector2(18.0, -10.0))
		w_minimap.reset_view()
		w_minimap.refresh()
		await get_tree().process_frame
		var reduced_on_ok := _check(
			_marker_sig(w_minimap.event_markers()) == before_reduced
				and w_minimap.layer_legend_text() == before_reduced_legend
				and is_equal_approx(w_minimap.zoom(), 1.0),
			"world.reduced_static_on"
		)
		_world.mayor_camera.set_reduced_motion(false)
		w_minimap.refresh()
		await get_tree().process_frame
		reduced_on_ok = reduced_on_ok and _check(
			_marker_sig(w_minimap.event_markers()) == before_reduced
				and w_minimap.layer_legend_text() == before_reduced_legend,
			"world.reduced_static_off"
		)
		world_ok = reduced_on_ok and world_ok

		world_ok = _check(
			_world_checksums() == baseline
				and not w_minimap.legend_text().contains("!base.ui.")
				and (save_path == "" or FileAccess.file_exists(save_path) == save_before)
				and (save_text == "" or FileAccess.get_file_as_string(save_path) == save_text),
			"world.readonly"
		) and world_ok
		w_minimap.set_open(false)
		_world.queue_free()
		await get_tree().process_frame

	var ok := order_ok and style_ok and legend_ok and cap_ok and hide_ok \
		and pad_ok and i18n_ok and readonly_ok and world_ok
	if not ok:
		_failures.append("aggregate")
	_completed = true
	if _failures.is_empty() and _completed:
		print(
			"MINIMAP_EVENTS status=ok checks=%d active=1 upcoming=1 order=1 skip=1 cap=1 legend=1 hide=1 pad=1 photo=1 reduced=1 readonly=1 i18n=1"
			% _checks
		)
		print("MINIMAP_EVENTS_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("MINIMAP_EVENTS_FAIL %s" % failure)
	print(
		"MINIMAP_EVENTS status=error checks=%d problem=%s"
		% [_checks, _failures[0]]
	)
	get_tree().quit(1)


func _roads_state() -> Dictionary:
	return _roads


func _placements_state(_limit: int = Minimap.MAX_PLACEMENTS) -> Dictionary:
	return _placements


func _camera_state() -> Dictionary:
	return {"x": _camera_x, "z": _camera_z, "yaw_deg": _camera_yaw}


func _recentre_target(_point: Vector2) -> void:
	_recentre_calls += 1


func _other_state() -> Dictionary:
	_other_calls += 1
	return {"ok": false, "open": false}


func _traffic_other_state(_cx: float, _cz: float, _radius: float) -> Dictionary:
	_other_calls += 1
	return {"ok": false, "open": false}


func _events_state() -> Dictionary:
	_event_calls += 1
	return _events


func _world_checksums() -> Dictionary:
	var core = _world.core
	return {
		"placement_count": int(core.world_placement_count()),
		"placement": str(core.world_placement_checksum()),
		"road": str(core.road_checksum()),
		"construction": str(core.construction_checksum()),
		"population": str(core.population_checksum()),
		"services": str(core.services_checksum()),
		"utilities": str(core.utilities_checksum()),
		"zones": str(core.zone_state(SEED).get("checksum", "")),
		"balance": float(core.economy_state().get("balance", 0.0)),
		"settlements": str(core.settlement_checksum()),
		"settlement_state": str(core.settlements().get("checksum", "")),
		"policies": str(core.district_policies_state(SEED).get("checksum", "")),
		"transit": str(core.transit_state().get("checksum", "")),
		"transit_lines": str(core.transit_lines().get("checksum", "")),
		"events": str(core.events_state().get("checksum", "")),
	}
