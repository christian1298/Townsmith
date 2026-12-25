extends SceneTree

## Headless contract for active construction-site markers on the minimap Base
## layer (docs/100 B-? / docs/57 §5.14 / docs/102 minimap row).
##
## A fixture panel joins `construction_sites()` with `world_placements()` and
## boots the real world scene in an isolated user dir. It covers:
##   * active sites drawn on Base from placement geometry only, completed
##     sites excluded, malformed/missing rows counted as skipped;
##   * deterministic ascending placement-id ordering and bounded cap (`+N more`);
##   * distinct palette colour/marker style, all five color modes, live recolor
##     with no source reads, and exact Off restore;
##   * Base hit-test helper, legend entry/swatch, count summary, hint, named
##     empty state, and bounded EN/DE a11y copy;
##   * layer switch hides construction markers on every non-Base layer;
##   * focus, pad, 0.5 s static refresh cadence, photo mode, Reduced motion,
##     read-only fixture digest, and real-world checksum/save preservation.
##
## Prints once:
##   MINIMAP_CONSTRUCTION status=ok checks=<n> sites=1 completed=1 order=1 skip=1 cap=1 legend=1 hide=1 pad=1 photo=1 reduced=1 readonly=1 i18n=1
##   MINIMAP_CONSTRUCTION_SMOKE OK

const ColorMode = preload("res://color_mode.gd")
const MenuSettings = preload("res://menu_settings.gd")
const OverlayPalette = preload("res://overlay_palette.gd")
const WorldI18n = preload("res://world_i18n.gd")
const Minimap = preload("res://minimap.gd")

const SEED := 2026
const A11Y_MAX := 120
const NEW_KEYS := [
	"base.ui.minimap.hint_base",
	"base.ui.minimap.construction_count",
	"base.ui.minimap.construction_empty",
	"base.ui.minimap.legend.construction",
	"base.ui.minimap.empty",
]

var _checks := 0
var _failures: PackedStringArray = []
var _roads: Dictionary = {}
var _placements: Dictionary = {}
var _sites: Dictionary = {}
var _camera_x := 180.0
var _camera_z := 130.0
var _camera_yaw := 0.0
var _construction_calls := 0
var _placement_limit := 0
var _other_calls := 0
var _recentre_calls := 0
var _world
var _completed := false


func _initialize() -> void:
	await _run()
	if _failures.is_empty() and _completed:
		print(
			"MINIMAP_CONSTRUCTION status=ok checks=%d sites=1 completed=1 order=1 skip=1 cap=1 legend=1 hide=1 pad=1 photo=1 reduced=1 readonly=1 i18n=1"
			% _checks
		)
		print("MINIMAP_CONSTRUCTION_SMOKE status=ok")
		quit(0)
		return
	for failure in _failures:
		printerr("MINIMAP_CONSTRUCTION_FAIL %s" % failure)
	print(
		"MINIMAP_CONSTRUCTION status=error checks=%d problem=%s"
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


func _polygon_sig(points: PackedVector2Array) -> String:
	var parts: Array[String] = []
	for point in points:
		parts.append("%.4f,%.4f" % [point.x, point.y])
	return ";".join(parts)


func _marker_sig(markers: Array) -> String:
	var parts: Array[String] = []
	for item in markers:
		var center: Vector2 = item["center"]
		var size: Vector2 = item["size"]
		parts.append("%d|%.4f,%.4f|%.4f,%.4f|%.4f|%s" % [
			int(item.get("id", -1)),
			center.x, center.y, size.x, size.y,
			float(item.get("rotation", 0.0)),
			_color_sig(item.get("color", Color.BLACK) as Color),
		])
	return "\n".join(parts)


func _ids(markers: Array) -> Array:
	var out: Array = []
	for item in markers:
		out.append(int(item.get("id", -1)))
	return out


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
	return JSON.stringify([_roads, _placements, _sites, _camera_x, _camera_z, _camera_yaw])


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
	id: int, center: Vector3, width: float, depth: float, residents: int, jobs: int,
	rotation: float = 0.0
) -> Dictionary:
	return {
		"id": id,
		"center": PackedFloat32Array([center.x, center.y, center.z]),
		"footprint": PackedFloat32Array([width, depth]),
		"rotation_deg": rotation,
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
		"count": 6,
		"placements": [
			_placement(1, Vector3(170.0, 40.0, 130.0), 6.0, 5.0, 6, 0, 0),
			_placement(2, Vector3(190.0, 40.0, 120.0), 8.0, 6.0, 0, 12, 30),
			_placement(3, Vector3(200.0, 40.0, 140.0), 10.0, 8.0, 0, 0, 90),
			_placement(4, Vector3(180.0, 40.0, 145.0), 4.0, 4.0, 0, 0, 180),
			_placement(5, Vector3(160.0, 40.0, 120.0), 6.0, 4.0, 0, 0, 270),
			_placement(6, Vector3(210.0, 40.0, 130.0), 4.0, 6.0, 0, 0, 45),
		],
	}
	_sites = {
		"ok": true,
		"count": 9,
		"sites": [
			{"id": 5, "phase": "frame", "complete": false},
			{"id": 2, "phase": "complete", "complete": true},
			{"id": 99, "phase": "frame", "complete": false},
			{"id": 1, "phase": "foundation", "complete": false},
			"not-a-dictionary",
			{"id": "bad", "complete": false},
			{"id": 3, "complete": "yes"},
			{"id": 6, "phase": "frame", "complete": false},
			{"id": 4, "phase": "shell", "complete": false},
		],
	}


func _run() -> void:
	MenuSettings.apply_color_mode("off")
	_build_fixtures()

	var i18n = WorldI18n.new()
	i18n.set_locale("en")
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
		Callable(self, "_other_state"),
		Callable(self, "_other_state"),
		Callable(self, "_traffic_state"),
		Callable(self, "_other_state"),
		Callable(self, "_other_state"),
		Callable(self, "_other_state"),
		Callable(self, "_sites_state")
	)
	await process_frame
	var digest_before := _digest()
	panel.set_open(true)

	# --- Active sites shown on Base, completed excluded, skip counted ------
	var sites_ok := true
	var completed_ok := true
	sites_ok = _check(panel.layer() == "base", "base.layer") and sites_ok
	sites_ok = _check(_construction_calls == 1, "base.read_once") and sites_ok
	sites_ok = _check(_other_calls == 0, "base.lazy_other_layers") and sites_ok
	sites_ok = _check(_placement_limit == Minimap.MAX_PLACEMENTS, "base.compact_limit") and sites_ok
	var state: Dictionary = panel.layer_state()
	sites_ok = _check(bool(state.get("available", false)), "state.available") and sites_ok
	sites_ok = _check(int(state.get("construction", -1)) == 4, "state.construction") and sites_ok
	sites_ok = _check(int(state.get("construction_total", -1)) == 9, "state.total") and sites_ok
	sites_ok = _check(int(state.get("construction_active", -1)) == 4, "state.active") and sites_ok
	sites_ok = _check(int(state.get("construction_drawn", -1)) == 4, "state.drawn") and sites_ok
	sites_ok = _check(int(state.get("construction_skipped", -1)) == 4, "state.skipped") and sites_ok
	sites_ok = _check(int(state.get("construction_truncated", -1)) == 0, "state.truncated") and sites_ok
	sites_ok = _check(str(state.get("construction_state", "")) == "active", "state.active_name") and sites_ok
	sites_ok = _check(not bool(state.get("construction_empty", true)), "state.not_empty") and sites_ok
	var markers: Array = panel.construction_markers()
	var marker_ids := _ids(markers)
	completed_ok = _check(int(state.get("construction_completed", -1)) == 1, "completed.count") and completed_ok
	completed_ok = _check(marker_ids == [1, 4, 5, 6], "completed.excluded_order") and completed_ok
	completed_ok = _check(not marker_ids.has(2), "completed.id2_excluded") and completed_ok
	var stats: Dictionary = panel.construction_stats()
	sites_ok = _check(
		int(stats.get("total", -1)) == 9
			and int(stats.get("completed", -1)) == 1
			and int(stats.get("skipped", -1)) == 4
			and int(stats.get("active", -1)) == 4
			and int(stats.get("drawn", -1)) == 4
			and int(stats.get("truncated", -1)) == 0,
		"stats.parsed"
	) and sites_ok
	sites_ok = _check(int(panel.marker_counts().get("construction", -1)) == 4, "counts.marker") and sites_ok
	sites_ok = _check(panel._construction_sites.size() == 4, "cached.array") and sites_ok

	# Footprint/centre projection is exact placement geometry, clipped to map.
	var map_rect: Rect2 = panel.map_area()
	var placement_index := -1
	for i in panel._placements.size():
		if int(panel._placements[i].get("id", -1)) == 1:
			placement_index = i
			break
	sites_ok = _check(placement_index >= 0, "projection.placement") and sites_ok
	var construction_poly := panel.construction_marker_polygon(0)
	var building_poly := panel.footprint_polygon(placement_index)
	sites_ok = _check(
		construction_poly.size() >= 3
			and _polygon_sig(construction_poly) == _polygon_sig(building_poly),
		"projection.polygon_match"
	) and sites_ok
	var marker_center: Vector2 = panel.world_to_panel(markers[0]["center"])
	for point in construction_poly:
		sites_ok = _check(
			point.x >= map_rect.position.x - 0.001
				and point.x <= map_rect.end.x + 0.001
				and point.y >= map_rect.position.y - 0.001
				and point.y <= map_rect.end.y + 0.001,
			"projection.clipped"
		) and sites_ok
	sites_ok = _check(panel.construction_marker_polygon(-1).is_empty(), "polygon.invalid_neg") and sites_ok
	sites_ok = _check(panel.construction_marker_polygon(99).is_empty(), "polygon.invalid_high") and sites_ok

	# Hit-test helper and distinct palette/marker style.
	var legend_ok := true
	legend_ok = _check(panel.construction_marker_at(marker_center) == 0, "hit.inside") and legend_ok
	var outside_world: Vector2 = panel.fit_rect().end + Vector2(500.0, 500.0)
	legend_ok = _check(
		panel.construction_marker_at(panel.world_to_panel(outside_world)) == -1,
		"hit.outside"
	) and legend_ok
	var palette_off := OverlayPalette.minimap("off")
	legend_ok = _check(
		_color_exact(Minimap.CONSTRUCTION_COLOR, palette_off["construction"] as Color),
		"palette.off_constant"
	) and legend_ok
	legend_ok = _check(
		_color_exact(markers[0]["color"] as Color, palette_off["construction"] as Color)
			and _rgb_distance(markers[0]["color"] as Color, palette_off["road"] as Color) >= 0.25
			and _rgb_distance(markers[0]["color"] as Color, palette_off["kinds"]["home"] as Color) >= 0.25
			and _rgb_distance(markers[0]["color"] as Color, palette_off["kinds"]["work"] as Color) >= 0.25
			and _rgb_distance(markers[0]["color"] as Color, palette_off["kinds"]["civic"] as Color) >= 0.20,
		"palette.distinct"
	) and legend_ok
	# Marker style is hollow outline+centre pip vs solid building fills.
	var source_text := FileAccess.get_file_as_string("res://minimap.gd")
	legend_ok = _check(
		source_text.contains("func _draw_construction_marker")
			and source_text.contains("CONSTRUCTION_OUTLINE_WIDTH")
			and source_text.contains("draw_polyline"),
		"style.distinct_draw"
	) and legend_ok

	# Legend/count/hint EN and named empty state.
	var en_legend: String = panel.layer_legend_text()
	var en_hint: String = panel.hint_text()
	var en_entries: Array = panel.legend_entries()
	var en_entry := _entry_by_id(en_entries, "construction")
	legend_ok = _check(
		en_legend == "2 roads · 6 buildings · 4 construction"
			and panel.layer_state().get("legend", "") == en_legend
			and panel._counts_label.text == en_legend,
		"legend.en_counts"
	) and legend_ok
	legend_ok = _check(
		not en_entry.is_empty()
			and str(en_entry.get("label", "")) == "Construction"
			and str(en_entry.get("kind", "")) == "rect"
			and en_entry.get("palette_keys", []) == ["construction"]
			and _color_exact(en_entry["color"] as Color, palette_off["construction"] as Color)
			and _swatch_colors(panel, "construction").size() == 1
			and _color_exact(
				_swatch_colors(panel, "construction")[0] as Color,
				palette_off["construction"] as Color
			),
		"legend.en_entry"
	) and legend_ok
	legend_ok = _check(
		en_hint.contains("Construction") and en_hint.contains("L: layer"),
		"hint.en_base"
	) and legend_ok
	legend_ok = _check(
		_pseudo_len(panel._counts_label.accessibility_name) <= A11Y_MAX
			and _pseudo_len(panel._hint_label.accessibility_name) <= A11Y_MAX
			and _pseudo_len(panel._hint_label.accessibility_description) <= A11Y_MAX
			and _pseudo_len(panel.legend_a11y_text()) <= A11Y_MAX
			and _pseudo_len(panel._legend.accessibility_description) <= A11Y_MAX
			and _pseudo_len(panel.accessibility_name) <= A11Y_MAX
			and _pseudo_len(panel.accessibility_description) <= A11Y_MAX,
		"a11y.bounds_en"
	) and legend_ok
	# Named empty state when no active sites (zero rows and failed read).
	var saved_sites: Dictionary = _sites
	_sites = {"ok": true, "count": 0, "sites": []}
	panel.refresh()
	var empty_state: Dictionary = panel.layer_state()
	legend_ok = _check(
		int(empty_state.get("construction", -1)) == 0
			and str(empty_state.get("construction_state", "")) == "empty"
			and bool(empty_state.get("construction_empty", false))
			and panel.construction_markers().is_empty()
			and panel.marker_counts().get("construction", -1) == 0
			and panel.construction_marker_polygon(0).is_empty()
			and panel.construction_marker_at(marker_center) == -1
			and panel.layer_legend_text()
				== "2 roads · 6 buildings · no construction sites"
			and not _entry_by_id(panel.legend_entries(), "construction").is_empty(),
		"empty.named_state"
	) and legend_ok
	_sites = {"ok": false, "sites": []}
	panel.refresh()
	legend_ok = _check(
		str(panel.layer_state().get("construction_state", "")) == "empty"
			and panel.construction_markers().is_empty()
			and panel.layer_legend_text().contains("no construction sites"),
		"empty.failed_closed"
	) and legend_ok
	_sites = saved_sites
	panel.refresh()

	# --- Deterministic ordering and cap ------------------------------------
	var cap_ok := true
	var saved_roads: Dictionary = _roads
	var saved_placements: Dictionary = _placements
	var cap_placements: Array = []
	var cap_sites: Array = []
	var cap_count := Minimap.MAX_CONSTRUCTION_SITES + 4
	for id in range(1, cap_count + 1):
		var cx := 140.0 + float(id % 24) * 4.0
		var cz := 105.0 + float(int(id / 24)) * 4.0
		cap_placements.append(_placement(id, Vector3(cx, 40.0, cz), 3.0, 3.0, 0, 0, 0))
	for id in range(cap_count, 0, -1):
		cap_sites.append({"id": id, "complete": false, "phase": "frame"})
	_roads = {"open": true, "count": 0, "roads": []}
	_placements = {"open": true, "count": cap_count, "placements": cap_placements}
	_sites = {"ok": true, "count": cap_count, "sites": cap_sites}
	panel.refresh()
	var cap_markers: Array = panel.construction_markers()
	var cap_ids := _ids(cap_markers)
	var cap_state: Dictionary = panel.layer_state()
	cap_ok = _check(cap_markers.size() == Minimap.MAX_CONSTRUCTION_SITES, "cap.drawn") and cap_ok
	cap_ok = _check(
		cap_ids[0] == 1 and cap_ids[cap_ids.size() - 1] == Minimap.MAX_CONSTRUCTION_SITES,
		"cap.ascending_ids"
	) and cap_ok
	cap_ok = _check(
		int(cap_state.get("construction_active", -1)) == cap_count
			and int(cap_state.get("construction_drawn", -1)) == Minimap.MAX_CONSTRUCTION_SITES
			and int(cap_state.get("construction_truncated", -1)) == 4
			and int(cap_state.get("truncated", -1)) == 4,
		"cap.stats"
	) and cap_ok
	cap_ok = _check(
		panel.layer_legend_text().contains("%d construction" % Minimap.MAX_CONSTRUCTION_SITES)
			and panel.layer_legend_text().contains("+4 more"),
		"cap.legend"
	) and cap_ok
	var cap_sig := _marker_sig(cap_markers)
	# Reorder the payload deterministically and require identical cached markers.
	var reordered: Array = []
	for i in cap_count:
		reordered.append(cap_sites[cap_count - 1 - i])
	_sites = {"ok": true, "count": cap_count, "sites": reordered}
	panel.refresh()
	cap_ok = _check(_marker_sig(panel.construction_markers()) == cap_sig, "cap.order_stable") and cap_ok
	_sites = saved_sites
	_placements = saved_placements
	_roads = saved_roads
	panel.refresh()
	cap_ok = _check(
		_ids(panel.construction_markers()) == [1, 4, 5, 6]
			and panel.construction_markers().size() == 4,
		"cap.restored"
	) and cap_ok

	# --- Color modes: exact Off, distinct modes, live recolor no reads -----
	var palette_ok := true
	var palette_sigs := {}
	var modes: Array = ColorMode.MODES
	for mode in modes:
		var pal := OverlayPalette.minimap(mode)
		var expected: Color = pal["construction"] as Color
		palette_sigs[_color_sig(expected)] = true
		panel.set_palette_mode(mode)
		var current: Array = panel.construction_markers()
		var all_match := current.size() == 4
		for item in current:
			all_match = all_match and _color_exact(item["color"] as Color, expected)
		palette_ok = _check(
			all_match
				and _color_exact(panel._palette["construction"] as Color, expected)
				and _swatch_colors(panel, "construction").size() == 1
				and _color_exact(
					_swatch_colors(panel, "construction")[0] as Color, expected
				),
			"palette.mode:%s" % str(mode)
		) and palette_ok
		palette_ok = _check(
			_rgb_distance(expected, pal["road"] as Color) >= 0.20,
			"palette.mode_contrast:%s" % str(mode)
		) and palette_ok
	palette_ok = _check(palette_sigs.size() == modes.size(), "palette.modes_unique") and palette_ok
	var calls_before_recolor := _construction_calls
	panel.set_palette_mode("off")
	palette_ok = _check(
		_construction_calls == calls_before_recolor
			and _color_exact(
				panel.construction_markers()[0]["color"] as Color,
				Minimap.CONSTRUCTION_COLOR
			),
		"palette.off_restore_no_reads"
	) and palette_ok

	# --- Layer switch hides construction markers ---------------------------
	var hide_ok := true
	for layer_name in ["services", "traffic", "zones", "districts", "transit", "events"]:
		panel.set_layer(layer_name)
		var expected_hint := str(i18n.t("base.ui.minimap.hint"))
		if layer_name == "events":
			expected_hint = str(i18n.t("base.ui.minimap.hint_events"))
		hide_ok = _check(
			panel.layer() == layer_name
				and panel._construction_sites.is_empty()
				and panel.construction_markers().is_empty()
				and int(panel.marker_counts().get("construction", -1)) == 0
				and panel.construction_marker_polygon(0).is_empty()
				and panel.construction_marker_at(marker_center) == -1
				and _entry_by_id(panel.legend_entries(), "construction").is_empty()
				and not panel.layer_legend_text().contains("construction")
				and panel.hint_text() == expected_hint,
			"hide.%s" % layer_name
		) and hide_ok
	var calls_before_base := _construction_calls
	panel.set_layer("base")
	hide_ok = _check(
		_ids(panel.construction_markers()) == [1, 4, 5, 6]
			and panel.construction_marker_at(marker_center) == 0
			and _construction_calls == calls_before_base + 1
			and not _entry_by_id(panel.legend_entries(), "construction").is_empty()
			and panel.hint_text().contains("Construction"),
		"hide.base_restores"
	) and hide_ok

	# --- Focus, pad and 0.5 s static refresh cadence ------------------------
	var pad_ok := true
	pad_ok = _check(panel.focus_mode == Control.FOCUS_ALL, "focus.panel_mode") and pad_ok
	pad_ok = _check(
		panel.layer_button().focus_mode == Control.FOCUS_ALL, "focus.button_mode"
	) and pad_ok
	panel.grab_focus()
	pad_ok = _check(panel.has_focus(), "focus.grab") and pad_ok
	panel.release_focus()
	var pad_x := _pad_button(JOY_BUTTON_X)
	pad_ok = _check(not panel.handle_pad(pad_x), "pad.unfocused_x") and pad_ok
	pad_ok = _check(panel.layer() == "base", "pad.unfocused_keeps") and pad_ok
	panel.grab_focus()
	pad_ok = _check(panel.handle_pad(pad_x), "pad.focused_x") and pad_ok
	pad_ok = _check(
		panel.layer() == "services" and panel.construction_markers().is_empty(),
		"pad.x_hides_sites"
	) and pad_ok
	panel.set_layer("base")
	panel.release_focus()
	panel.layer_button().grab_focus()
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_A)), "pad.button_a") and pad_ok
	pad_ok = _check(panel.layer() == "services", "pad.button_a_cycles") and pad_ok
	panel.set_layer("base")
	panel.layer_button().release_focus()
	panel.grab_focus()
	_recentre_calls = 0
	pad_ok = _check(panel.handle_pad(_pad_button(JOY_BUTTON_A)), "pad.a_recentre") and pad_ok
	pad_ok = _check(_recentre_calls == 1, "pad.a_callback") and pad_ok
	pad_ok = _check(
		panel.handle_pad(_pad_motion(JOY_AXIS_TRIGGER_RIGHT, 1.0)), "pad.trigger_zoom"
	) and pad_ok
	panel.handle_pad(_pad_motion(JOY_AXIS_TRIGGER_RIGHT, 0.0))
	panel.reset_view()
	panel.release_focus()
	panel.grab_focus()
	pad_ok = _check(panel.handle_key(KEY_L), "focus.key_l") and pad_ok
	pad_ok = _check(
		panel.layer() == "services" and panel.construction_markers().is_empty(),
		"focus.key_l_hides_sites"
	) and pad_ok
	panel.set_layer("base")
	panel.release_focus()

	var calls_before_cadence := _construction_calls
	panel._refresh_accum = 0.0
	panel._process(0.1)
	panel._process(0.2)
	pad_ok = _check(_construction_calls == calls_before_cadence, "cadence.partial") and pad_ok
	panel._process(0.4)
	pad_ok = _check(_construction_calls == calls_before_cadence + 1, "cadence.refresh") and pad_ok

	# --- EN/DE copy and missing-key checks ---------------------------------
	var i18n_ok := true
	panel.set_layer("base")
	panel._apply_text()
	en_legend = panel.layer_legend_text()
	en_hint = panel.hint_text()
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
	var de_entry := _entry_by_id(panel.legend_entries(), "construction")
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
		de_legend.contains("Baustellen") and de_legend != en_legend
			and str(panel.layer_state().get("legend", "")) == de_legend,
		"i18n.de_legend"
	) and i18n_ok
	i18n_ok = _check(
		de_hint.contains("Baustellen") and de_hint.contains("Ebene")
			and de_hint != en_hint,
		"i18n.de_hint"
	) and i18n_ok
	i18n_ok = _check(
		str(de_entry.get("label", "")) == "Baustelle",
		"i18n.de_entry"
	) and i18n_ok
	i18n_ok = _check(
		_pseudo_len(panel._counts_label.accessibility_name) <= A11Y_MAX
			and _pseudo_len(panel._hint_label.accessibility_name) <= A11Y_MAX
			and _pseudo_len(panel._hint_label.accessibility_description) <= A11Y_MAX
			and _pseudo_len(panel.legend_a11y_text()) <= A11Y_MAX
			and _pseudo_len(panel._legend.accessibility_description) <= A11Y_MAX
			and _pseudo_len(panel.accessibility_description) <= A11Y_MAX,
		"a11y.bounds_de"
	) and i18n_ok
	_sites = {"ok": true, "count": 0, "sites": []}
	panel.refresh()
	i18n_ok = _check(
		panel.layer_legend_text().contains("keine Baustellen")
			and str(panel.layer_state().get("construction_state", "")) == "empty",
		"i18n.de_empty_state"
	) and i18n_ok
	_sites = saved_sites
	i18n.set_locale("en")
	panel._apply_text()
	panel.refresh()
	i18n_ok = _check(
		panel.layer_legend_text() == en_legend and panel.hint_text() == en_hint,
		"i18n.en_restore"
	) and i18n_ok

	# --- Read-only fixture digest ------------------------------------------
	var readonly_ok := _check(_digest() == digest_before, "readonly.fixture_digest")
	readonly_ok = _check(
		panel.construction_markers().size() == 4
			and _ids(panel.construction_markers()) == [1, 4, 5, 6]
			and _check_marker_order_stable(panel),
		"readonly.fixture_markers"
	) and readonly_ok
	panel.set_open(false)
	panel.queue_free()
	await process_frame

	# --- Real world: wiring, photo, Reduced motion, checksums/save ---------
	var world_ok := true
	_world = load("res://world_placement.tscn").instantiate()
	root.add_child(_world)
	current_scene = _world
	await process_frame
	await process_frame
	await process_frame
	if not _check(_world != null and _world.minimap != null and _world.core != null, "world.boot"):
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
		w_minimap.set_layer("base")
		w_minimap.refresh()
		await process_frame
		world_ok = _check(
			w_minimap._construction_source.is_valid(),
			"world.source_wired"
		) and world_ok
		world_ok = _check(
			w_minimap._placements_source.is_valid()
				and str(w_minimap._placements_source.get_method()) == "world_placements_compact",
			"world.compact_source"
		) and world_ok
		world_ok = _check(
			str(w_minimap.layer_state().get("construction_state", "")) == "empty"
				and w_minimap.construction_markers().is_empty()
				and w_minimap.layer_legend_text().contains("construction sites")
				and (w_minimap.layer_legend_text().contains("no construction sites")
					or w_minimap.layer_legend_text()
						== _world.i18n.t("base.ui.minimap.empty")),
			"world.empty_named"
		) and world_ok
		var baseline := _world_checksums()
		var save_path: String = str(_world.save_path)
		var save_before := save_path != "" and FileAccess.file_exists(save_path)
		var save_text := FileAccess.get_file_as_string(save_path) if save_before else ""

		# Cycling all layers hides construction outside Base and keeps checksums.
		w_minimap.set_layer("base")
		var cycle_ok := true
		for _i in 7:
			w_minimap.cycle_layer()
			await process_frame
			if w_minimap.layer() != "base":
				cycle_ok = cycle_ok and w_minimap.construction_markers().is_empty() \
					and _entry_by_id(w_minimap.legend_entries(), "construction").is_empty()
			cycle_ok = cycle_ok and not w_minimap.layer_legend_text().contains("!base.ui.")
		world_ok = _check(cycle_ok and w_minimap.layer() == "base", "world.cycle_hide") and world_ok
		world_ok = _check(_world_checksums() == baseline, "world.cycle_readonly") and world_ok

		# Photo mode hides and restores the panel and Base construction state.
		w_minimap.set_layer("base")
		w_minimap.refresh()
		var world_legend: String = w_minimap.layer_legend_text()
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
			w_minimap.visible and w_minimap.layer() == "base"
				and w_minimap.layer_legend_text() == world_legend
				and str(w_minimap.layer_state().get("construction_state", "")) == "empty",
			"world.photo_restored"
		) and world_photo_ok
		world_ok = world_photo_ok and world_ok

		# Reduced motion: static redraw/cached markers are identical in both modes.
		var before_reduced := _marker_sig(w_minimap.construction_markers())
		var before_reduced_legend: String = w_minimap.layer_legend_text()
		_world.mayor_camera.set_reduced_motion(true)
		w_minimap.set_zoom(2.0)
		w_minimap.pan_by_pixels(Vector2(18.0, -10.0))
		w_minimap.reset_view()
		w_minimap.refresh()
		await process_frame
		var reduced_on_ok := _check(
			_marker_sig(w_minimap.construction_markers()) == before_reduced
				and w_minimap.layer_legend_text() == before_reduced_legend
				and is_equal_approx(w_minimap.zoom(), 1.0),
			"world.reduced_static_on"
		)
		_world.mayor_camera.set_reduced_motion(false)
		w_minimap.refresh()
		await process_frame
		reduced_on_ok = reduced_on_ok and _check(
			_marker_sig(w_minimap.construction_markers()) == before_reduced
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
		await process_frame

	var ok := sites_ok and completed_ok and legend_ok and cap_ok and palette_ok \
		and hide_ok and pad_ok and i18n_ok and readonly_ok and world_ok
	if not ok:
		_failures.append("aggregate")
	_completed = true


func _check_marker_order_stable(panel) -> bool:
	var first := _ids(panel.construction_markers())
	panel.refresh()
	return _ids(panel.construction_markers()) == first


func _roads_state() -> Dictionary:
	return _roads


func _placements_state(_limit: int = Minimap.MAX_PLACEMENTS) -> Dictionary:
	_placement_limit = _limit
	return _placements


func _camera_state() -> Dictionary:
	return {"x": _camera_x, "z": _camera_z, "yaw_deg": _camera_yaw}


func _recentre_target(_point: Vector2) -> void:
	_recentre_calls += 1


func _other_state() -> Dictionary:
	_other_calls += 1
	return {"ok": false, "open": false}


func _traffic_state(_center_x: float, _center_z: float, _radius_m: float) -> Dictionary:
	_other_calls += 1
	return {"ok": false, "open": false}


func _sites_state() -> Dictionary:
	_construction_calls += 1
	return _sites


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
	}
