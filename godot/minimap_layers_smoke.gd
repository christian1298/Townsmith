extends Control

## Headless contract for the read-only minimap data layers (Base, Services,
## Traffic, Zones, Districts, Transit, Events) and their local cycle controls.
##
## The panel is fed fixed bridge-shaped dictionaries plus the real world scene
## in an isolated user dir, so no save is written and no server is loaded. It
## covers:
##   * Base counts/legend and the focusable on-panel Layer button;
##   * Services coverage sites + served/unserved home tint from the same
##     radius predicate as service_overlay.gd;
##   * Traffic road-edge colours, overload count, and load/capacity peak text;
##   * Zones painted cells (residential/commercial/industrial/park) and counts;
##   * cycle order, local `L`/pad-X input, button press, hide/show retention,
##     closed rejects, and the polite bounded live announcement;
##   * missing/empty store states showing `—` and a localized reason, never a
##     fabricated count;
##   * 0.5 s refresh reuse on the active layer, read-only source digests, and
##     real-world checksum preservation across every cycle plus photo-mode hide;
##   * EN/DE labels and pseudo-locale bounds.
##
## Marker (printed once):
##   MINIMAP_LAYERS status=ok checks=<n> base=1 services=1 traffic=1 zones=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1

const WorldI18n = preload("res://world_i18n.gd")
const Minimap = preload("res://minimap.gd")

const NEW_KEYS := [
	"base.ui.minimap.hint",
	"base.ui.minimap.hint_base",
	"base.ui.minimap.construction_count",
	"base.ui.minimap.construction_empty",
	"base.ui.minimap.legend.construction",
	"base.ui.minimap.layer_button",
	"base.ui.minimap.layer_button_a11y",
	"base.ui.minimap.live_a11y",
	"base.ui.minimap.layer_announce",
	"base.ui.minimap.layer.base",
	"base.ui.minimap.layer.services",
	"base.ui.minimap.layer.traffic",
	"base.ui.minimap.layer.zones",
	"base.ui.minimap.layer_services",
	"base.ui.minimap.layer_traffic",
	"base.ui.minimap.layer_zones",
	"base.ui.minimap.layer_more",
	"base.ui.minimap.layer.unavailable",
	"base.ui.minimap.reason.service_data",
	"base.ui.minimap.reason.traffic_data",
	"base.ui.minimap.reason.zone_data",
	"base.ui.minimap.reason.no_sites",
	"base.ui.minimap.reason.no_commutes",
	"base.ui.minimap.reason.no_routed",
	"base.ui.minimap.reason.no_roads",
	"base.ui.minimap.reason.no_loaded_edges",
	"base.ui.minimap.reason.no_zones",
]

var _checks := 0
var _failures: PackedStringArray = []
var _roads: Dictionary = {}
var _placements: Dictionary = {}
var _services: Dictionary = {}
var _utilities: Dictionary = {}
var _traffic: Dictionary = {}
var _zones: Dictionary = {}
var _camera_x := 180.0
var _camera_z := 130.0
var _camera_yaw := 0.0
var _service_calls := 0
var _utility_calls := 0
var _traffic_calls := 0
var _zone_calls := 0
var _placement_limit := 0
var _last_traffic_center := Vector2.ZERO
var _last_traffic_radius := 0.0
var _recentre_calls := 0
var _last_recentre := Vector2.ZERO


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
		Callable(self, "_zones_state")
	)

	var digest_before := _digest()
	panel.set_open(true)

	# --- Base -------------------------------------------------------------
	var base_ok := true
	base_ok = _expect(panel.layer() == "base", "base.layer") and base_ok
	base_ok = _expect(panel.layer_button() != null, "base.button") and base_ok
	base_ok = _expect(
		panel.layer_button().focus_mode == Control.FOCUS_ALL, "base.button_focusable"
	) and base_ok
	base_ok = _expect(panel.layer_button().text == "Layer: Base", "base.button_text") and base_ok
	var base_state: Dictionary = panel.layer_state()
	base_ok = _expect(bool(base_state.get("available", false)), "base.available") and base_ok
	base_ok = _expect(int(base_state.get("roads", 0)) == 2, "base.roads") and base_ok
	base_ok = _expect(int(base_state.get("placements", 0)) == 4, "base.placements") and base_ok
	base_ok = _expect(_placement_limit == Minimap.MAX_PLACEMENTS, "base.compact_limit") and base_ok
	base_ok = _expect(
		panel.layer_legend_text() == "2 roads · 4 buildings · no construction sites",
		"base.legend"
	) and base_ok
	base_ok = _expect(panel.hint_text().contains("L: layer"), "base.hint") and base_ok
	base_ok = _expect(_service_calls == 0 and _utility_calls == 0, "base.lazy_services") and base_ok
	base_ok = _expect(_traffic_calls == 0 and _zone_calls == 0, "base.lazy_layers") and base_ok

	# --- Services ---------------------------------------------------------
	var services_ok := true
	panel.set_layer("services")
	var sstate: Dictionary = panel.layer_state()
	services_ok = _expect(panel.layer() == "services", "services.layer") and services_ok
	services_ok = _expect(bool(sstate.get("available", false)), "services.available") and services_ok
	services_ok = _expect(int(sstate.get("sites", -1)) == 3, "services.sites") and services_ok
	services_ok = _expect(int(sstate.get("homes", -1)) == 2, "services.homes") and services_ok
	services_ok = _expect(int(sstate.get("served", -1)) == 1, "services.served") and services_ok
	services_ok = _expect(int(sstate.get("unserved", -1)) == 1, "services.unserved") and services_ok
	services_ok = _expect(int(sstate.get("none", -1)) == 0, "services.none") and services_ok
	services_ok = _expect(panel._service_sites.size() == 3, "services.sites_drawn") and services_ok
	services_ok = _expect(panel._service_homes.size() == 2, "services.homes_drawn") and services_ok
	var legend_s := panel.layer_legend_text()
	services_ok = _expect(
		legend_s.contains("Services:") and legend_s.contains("3 sites")
			and legend_s.contains("served 1") and legend_s.contains("unserved 1")
			and legend_s.contains("none 0"),
		"services.legend"
	) and services_ok
	services_ok = _expect(panel.layer_button().text == "Layer: Services", "services.button") and services_ok
	services_ok = _expect(_service_calls > 0 and _utility_calls > 0, "services.reads") and services_ok
	# Circle clipping never spills outside the map square.
	var map_rect: Rect2 = panel.map_area()
	var clipped: PackedVector2Array = panel._clip_polygon(
		panel._circle_points(map_rect.get_center(), 10000.0), map_rect
	)
	var inside := clipped.size() >= 3
	for point in clipped:
		inside = inside and point.x >= map_rect.position.x - 0.001 \
			and point.x <= map_rect.end.x + 0.001 \
			and point.y >= map_rect.position.y - 0.001 \
			and point.y <= map_rect.end.y + 0.001
	services_ok = _expect(inside, "services.circle_clip") and services_ok

	# --- Traffic ----------------------------------------------------------
	var traffic_ok := true
	panel.set_layer("traffic")
	var tstate: Dictionary = panel.layer_state()
	traffic_ok = _expect(panel.layer() == "traffic", "traffic.layer") and traffic_ok
	traffic_ok = _expect(bool(tstate.get("available", false)), "traffic.available") and traffic_ok
	traffic_ok = _expect(int(tstate.get("loaded", -1)) == 2, "traffic.loaded") and traffic_ok
	traffic_ok = _expect(int(tstate.get("edges", -1)) == 2, "traffic.edges") and traffic_ok
	traffic_ok = _expect(int(tstate.get("overloaded", -1)) == 1, "traffic.overloaded") and traffic_ok
	traffic_ok = _expect(is_equal_approx(float(tstate.get("peak", 0.0)), 1.5), "traffic.peak") and traffic_ok
	traffic_ok = _expect(str(tstate.get("peak_text", "")) == "150.0%", "traffic.peak_text") and traffic_ok
	var legend_t := panel.layer_legend_text()
	traffic_ok = _expect(
		legend_t.contains("Traffic:") and legend_t.contains("2 roads")
			and legend_t.contains("1 over") and legend_t.contains("150.0%"),
		"traffic.legend"
	) and traffic_ok
	traffic_ok = _expect(panel._traffic_edges.size() == 2, "traffic.drawn") and traffic_ok
	var fit_center: Vector2 = panel.fit_rect().get_center()
	traffic_ok = _expect(_last_traffic_center.is_equal_approx(fit_center), "traffic.center") and traffic_ok
	traffic_ok = _expect(
		_last_traffic_radius >= panel.fit_rect().size.x * 0.74, "traffic.radius"
	) and traffic_ok
	traffic_ok = _expect(
		panel._traffic_edges[0]["color"] != panel._traffic_edges[1]["color"], "traffic.colors"
	) and traffic_ok
	traffic_ok = _expect(
		panel._traffic_edges[1]["color"] == Minimap.TRAFFIC_OVER_COLOR, "traffic.over_color"
	) and traffic_ok
	traffic_ok = _expect(_traffic_calls > 0, "traffic.reads") and traffic_ok

	# 0.5 s static refresh reuse on a data layer.
	var calls_before := _traffic_calls
	panel._refresh_accum = 0.0
	panel._process(0.1)
	panel._process(0.2)
	traffic_ok = _expect(_traffic_calls == calls_before, "traffic.throttle_partial") and traffic_ok
	panel._process(0.4)
	traffic_ok = _expect(_traffic_calls == calls_before + 1, "traffic.throttle_refresh") and traffic_ok

	# --- Zones ------------------------------------------------------------
	var zones_ok := true
	panel.set_layer("zones")
	var zstate: Dictionary = panel.layer_state()
	zones_ok = _expect(panel.layer() == "zones", "zones.layer") and zones_ok
	zones_ok = _expect(bool(zstate.get("available", false)), "zones.available") and zones_ok
	zones_ok = _expect(int(zstate.get("cells", -1)) == 4, "zones.cells") and zones_ok
	zones_ok = _expect(panel._zone_cells.size() == 4, "zones.drawn") and zones_ok
	var zcounts: Dictionary = zstate.get("counts", {})
	zones_ok = _expect(
		int(zcounts.get("residential", -1)) == 1
			and int(zcounts.get("commercial", -1)) == 1
			and int(zcounts.get("industrial", -1)) == 1
			and int(zcounts.get("park", -1)) == 1,
		"zones.counts"
	) and zones_ok
	var legend_z := panel.layer_legend_text()
	zones_ok = _expect(
		legend_z.contains("Zones:") and legend_z.contains("1 res")
			and legend_z.contains("1 com") and legend_z.contains("1 ind")
			and legend_z.contains("1 park"),
		"zones.legend"
	) and zones_ok
	zones_ok = _expect(_zone_calls > 0, "zones.reads") and zones_ok

	# --- Cycle, local input, button, pad, retention, live region ----------
	var cycle_ok := true
	panel.set_layer("base")
	var seq: Array = []
	var live_texts: Array = []
	for i in 7:
		panel._refresh_accum = 0.0
		seq.append(panel.cycle_layer())
		live_texts.append(panel.live_region_text())
	cycle_ok = _expect(
		seq == ["services", "traffic", "zones", "districts", "transit", "events", "base"],
		"cycle.order"
	) and cycle_ok
	cycle_ok = _expect(panel.layer() == "base", "cycle.wrap") and cycle_ok
	cycle_ok = _expect(live_texts[0] != live_texts[1] and live_texts[1] != live_texts[2], "cycle.announce") and cycle_ok
	var live_ok := panel.live_region() != null \
		and panel.live_region().accessibility_live == Minimap.A11Y_LIVE_POLITE
	cycle_ok = _expect(live_ok, "cycle.live_polite") and cycle_ok
	for text in live_texts:
		cycle_ok = _expect(not str(text).is_empty() and _pseudo_len(str(text)) <= 120, "cycle.live_bound") and cycle_ok
	cycle_ok = _expect(not panel.set_layer("nope"), "cycle.invalid") and cycle_ok
	cycle_ok = _expect(panel.layer() == "base", "cycle.invalid_keeps") and cycle_ok

	# Focused keyboard L cycles and does not leak into the world handler path.
	panel.set_layer("base")
	cycle_ok = _expect(panel.handle_key(KEY_L), "cycle.key_l") and cycle_ok
	cycle_ok = _expect(panel.layer() == "services", "cycle.key_l_next") and cycle_ok
	# Focusable button activation cycles.
	panel.set_layer("base")
	panel.layer_button().pressed.emit()
	cycle_ok = _expect(panel.layer() == "services", "cycle.button") and cycle_ok

	# Hide / show keeps the session-only layer selection.
	panel.set_layer("traffic")
	panel.set_open(false)
	cycle_ok = _expect(panel.layer() == "traffic", "cycle.hide_keeps") and cycle_ok
	cycle_ok = _expect(panel.cycle_layer() == "", "cycle.closed_reject") and cycle_ok
	cycle_ok = _expect(not panel.set_layer("zones"), "cycle.closed_set_reject") and cycle_ok
	cycle_ok = _expect(not panel.handle_key(KEY_L), "cycle.closed_key_reject") and cycle_ok
	panel.set_open(true)
	cycle_ok = _expect(panel.layer() == "traffic", "cycle.open_keeps") and cycle_ok
	cycle_ok = _expect(int(panel.layer_state().get("loaded", 0)) == 2, "cycle.open_refresh") and cycle_ok
	panel.set_layer("base")

	# --- Pad --------------------------------------------------------------
	var pad_ok := true
	var pad_x := _pad_button(JOY_BUTTON_X)
	panel.release_focus()
	panel.layer_button().release_focus()
	pad_ok = _expect(not panel.handle_pad(pad_x), "pad.unfocused_x") and pad_ok
	pad_ok = _expect(panel.layer() == "base", "pad.unfocused_keeps") and pad_ok
	panel.grab_focus()
	pad_ok = _expect(panel.handle_pad(pad_x), "pad.focused_x") and pad_ok
	pad_ok = _expect(panel.layer() == "services", "pad.x_cycles") and pad_ok
	panel.set_layer("base")
	panel.release_focus()
	panel.layer_button().grab_focus()
	pad_ok = _expect(panel.handle_pad(_pad_button(JOY_BUTTON_A)), "pad.button_a") and pad_ok
	pad_ok = _expect(panel.layer() == "services", "pad.button_a_cycles") and pad_ok
	panel.layer_button().release_focus()
	panel.grab_focus()
	_recentre_calls = 0
	pad_ok = _expect(panel.handle_pad(_pad_button(JOY_BUTTON_A)), "pad.a_recentre") and pad_ok
	pad_ok = _expect(_recentre_calls == 1, "pad.a_recentre_cb") and pad_ok
	pad_ok = _expect(
		panel.handle_pad(_pad_motion(JOY_AXIS_TRIGGER_RIGHT, 1.0)), "pad.trigger_zoom"
	) and pad_ok
	panel.handle_pad(_pad_motion(JOY_AXIS_TRIGGER_RIGHT, 0.0))
	panel.handle_pad(_pad_motion(JOY_AXIS_TRIGGER_LEFT, 1.0))
	panel.handle_pad(_pad_motion(JOY_AXIS_TRIGGER_LEFT, 0.0))
	panel.reset_view()

	# --- Read-only fixture digest -----------------------------------------
	var readonly_ok := _expect(_digest() == digest_before, "readonly.digest")

	# --- EN/DE labels and bounds ------------------------------------------
	var i18n_ok := true
	panel.set_layer("base")
	panel.set_layer("services")
	var en_button: String = panel.layer_button().text
	var en_hint: String = panel.hint_text()
	var en_legend: String = panel.layer_legend_text()
	var en_live: String = panel.live_region_text()
	var en_button_a11y: String = panel.layer_button().accessibility_name
	var en_values := {}
	for key in NEW_KEYS:
		en_values[key] = str(i18n.t(key))
		i18n_ok = _expect(
			not str(en_values[key]).is_empty()
				and not str(en_values[key]).contains("!base.ui.")
				and _pseudo_len(str(en_values[key])) <= 120,
			"i18n.en_bound:" + str(key)
		) and i18n_ok
	i18n.set_locale("de")
	panel._apply_text()
	panel.set_layer("base")
	panel.set_layer("services")
	var de_button: String = panel.layer_button().text
	var de_hint: String = panel.hint_text()
	var de_legend: String = panel.layer_legend_text()
	var de_live: String = panel.live_region_text()
	var de_button_a11y: String = panel.layer_button().accessibility_name
	for key in NEW_KEYS:
		var de_value := str(i18n.t(key))
		i18n_ok = _expect(
			not de_value.is_empty() and not de_value.contains("!base.ui."),
			"i18n.de:" + str(key)
		) and i18n_ok
		if str(key) != "base.ui.minimap.layer.unavailable":
			i18n_ok = _expect(de_value != str(en_values[key]), "i18n.differs:" + str(key)) and i18n_ok
	i18n_ok = _expect(en_button != de_button and de_button.contains("Ebene"), "i18n.button") and i18n_ok
	i18n_ok = _expect(en_hint != de_hint and not de_hint.contains("!base.ui."), "i18n.hint") and i18n_ok
	i18n_ok = _expect(en_legend != de_legend and de_legend.contains("Dienste:"), "i18n.legend") and i18n_ok
	i18n_ok = _expect(en_live != de_live and not de_live.contains("!base.ui."), "i18n.live") and i18n_ok
	i18n_ok = _expect(
		_pseudo_len(en_button_a11y) <= 120 and _pseudo_len(de_button_a11y) <= 120,
		"i18n.button_a11y_bound"
	) and i18n_ok
	i18n_ok = _expect(
		not en_button_a11y.contains("!base.ui.") and not de_button_a11y.contains("!base.ui."),
		"i18n.button_a11y_keys"
	) and i18n_ok
	i18n.set_locale("en")
	panel._apply_text()

	# --- Empty / missing stores show — and reason, never fake counts ------
	var empty_ok := true
	_services = {}
	_utilities = {}
	_traffic = {}
	_zones = {}
	for layer_name in ["services", "traffic", "zones"]:
		panel.set_layer(layer_name)
		var estate: Dictionary = panel.layer_state()
		var elegend: String = panel.layer_legend_text()
		empty_ok = _expect(not bool(estate.get("available", true)), "empty.avail:" + layer_name) and empty_ok
		empty_ok = _expect(bool(estate.get("empty", false)), "empty.empty:" + layer_name) and empty_ok
		empty_ok = _expect(str(estate.get("reason", "")) != "", "empty.reason:" + layer_name) and empty_ok
		empty_ok = _expect(elegend.contains("—"), "empty.dash:" + layer_name) and empty_ok
		empty_ok = _expect(not elegend.contains("!base.ui."), "empty.keys:" + layer_name) and empty_ok
	# Traffic distinct reasons: no road store, no commutes, no loaded edges.
	_services = {"ok": true, "open": true, "sites": []}
	_utilities = {"ok": true, "open": true, "sites": []}
	_placements = {"open": true, "placements": []}
	panel.set_layer("services")
	empty_ok = _expect(
		panel.layer_legend_text().contains(i18n.t("base.ui.minimap.reason.no_sites"))
			and panel.layer_legend_text().contains("—"),
		"empty.services_no_sites"
	) and empty_ok
	_traffic = {"ok": false, "error_code": "no_roads"}
	panel.set_layer("traffic")
	empty_ok = _expect(
		panel.layer_state().get("reason", "") == "base.ui.minimap.reason.no_roads"
			and panel.layer_legend_text().contains(i18n.t("base.ui.minimap.reason.no_roads"))
			and panel.layer_legend_text().contains("—"),
		"empty.traffic_no_roads"
	) and empty_ok
	_traffic = {"ok": true, "flows": 0, "routed_flows": 0, "road_edges": []}
	panel.set_layer("traffic")
	empty_ok = _expect(
		panel.layer_state().get("reason", "") == "base.ui.minimap.reason.no_commutes"
			and panel.layer_legend_text().contains(i18n.t("base.ui.minimap.reason.no_commutes"))
			and str(panel.layer_state().get("peak_text", "")) == "—",
		"empty.traffic_no_commutes"
	) and empty_ok
	_traffic = {"ok": true, "flows": 2, "routed_flows": 2, "road_edges": []}
	panel.set_layer("traffic")
	empty_ok = _expect(
		panel.layer_state().get("reason", "") == "base.ui.minimap.reason.no_loaded_edges",
		"empty.traffic_no_loaded"
	) and empty_ok
	_zones = {"ok": true, "count": 0, "cells": [], "counts": {
		"residential": 0, "commercial": 0, "industrial": 0, "park": 0,
	}}
	panel.set_layer("zones")
	empty_ok = _expect(
		panel.layer_state().get("reason", "") == "base.ui.minimap.reason.no_zones"
			and panel.layer_legend_text().contains(i18n.t("base.ui.minimap.reason.no_zones"))
			and panel.layer_legend_text().contains("—"),
		"empty.zones_no_zones"
	) and empty_ok
	# Missing sources (old configure signature) also fail closed.
	var empty_digest := _digest()
	panel.configure(
		i18n,
		Callable(self, "_roads_state"),
		Callable(self, "_placements_state"),
		Callable(self, "_camera_state"),
		Callable(self, "_recentre_target")
	)
	panel.set_open(true)
	for layer_name in ["services", "traffic", "zones"]:
		panel.set_layer(layer_name)
		var mstate: Dictionary = panel.layer_state()
		empty_ok = _expect(not bool(mstate.get("available", true)), "missing.avail:" + layer_name) and empty_ok
		empty_ok = _expect(
			panel.layer_legend_text().contains("—")
				and not panel.layer_legend_text().contains("!base.ui."),
			"missing.legend:" + layer_name
		) and empty_ok
	empty_ok = _expect(_digest() == empty_digest, "missing.readonly") and empty_ok

	# --- Real world: configured sources, cycling, photo hide, checksums ---
	var world_ok := true
	panel.visible = false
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
		world_ok = _expect(
			w_minimap._services_source.is_valid() and w_minimap._utilities_source.is_valid()
				and w_minimap._traffic_source.is_valid() and w_minimap._zones_source.is_valid()
				and w_minimap._transit_source.is_valid()
				and w_minimap._construction_source.is_valid()
				and w_minimap._events_source.is_valid(),
			"world.sources"
		) and world_ok
		var before_placements := int(world.core.world_placement_count())
		var before_placement_checksum := str(world.core.world_placement_checksum())
		var before_road_checksum := str(world.core.road_checksum())
		var before_construction := str(world.core.construction_checksum())
		var before_population := str(world.core.population_checksum())
		var before_services := str(world.core.services_checksum())
		var before_utilities := str(world.core.utilities_checksum())
		var before_zones := str(world.core.zone_state(world.SEED).get("checksum", ""))
		var before_balance := float(world.core.economy_state().get("balance", 0.0))
		var save_path: String = world.save_path
		var save_before := FileAccess.file_exists(save_path)
		w_minimap.set_layer("base")
		for _i in 7:
			w_minimap.cycle_layer()
			await get_tree().process_frame
			world_ok = _expect(
				not w_minimap.layer_legend_text().contains("!base.ui.")
					and not w_minimap.layer_legend_text().is_empty(),
				"world.cycle_legend"
			) and world_ok
		# Photo mode hides and restores the minimap open state.
		w_minimap.set_layer("traffic")
		await get_tree().process_frame
		var was_visible: bool = w_minimap.visible
		world._toggle_photo_mode()
		await get_tree().process_frame
		world_ok = _expect(not w_minimap.visible, "world.photo_hidden") and world_ok
		world._toggle_photo_mode()
		await get_tree().process_frame
		world_ok = _expect(w_minimap.visible == was_visible, "world.photo_restored") and world_ok
		world_ok = _expect(
			int(world.core.world_placement_count()) == before_placements
				and str(world.core.world_placement_checksum()) == before_placement_checksum
				and str(world.core.road_checksum()) == before_road_checksum
				and str(world.core.construction_checksum()) == before_construction
				and str(world.core.population_checksum()) == before_population
				and str(world.core.services_checksum()) == before_services
				and str(world.core.utilities_checksum()) == before_utilities
				and str(world.core.zone_state(world.SEED).get("checksum", "")) == before_zones
				and is_equal_approx(
					float(world.core.economy_state().get("balance", 0.0)), before_balance
				)
				and FileAccess.file_exists(save_path) == save_before,
			"world.readonly"
		) and world_ok
		w_minimap.set_open(false)

	if _failures.is_empty():
		print(
			"MINIMAP_LAYERS status=ok checks=%d base=%d services=%d traffic=%d zones=%d cycle=%d empty=%d readonly=%d pad=%d i18n=%d"
			% [
				_checks,
				1 if base_ok else 0,
				1 if services_ok else 0,
				1 if traffic_ok else 0,
				1 if zones_ok else 0,
				1 if cycle_ok else 0,
				1 if empty_ok else 0,
				1 if (readonly_ok and world_ok) else 0,
				1 if pad_ok else 0,
				1 if i18n_ok else 0,
			]
		)
		get_tree().quit(0)
	else:
		printerr("MINIMAP_LAYERS_FAIL " + ", ".join(_failures))
		print("MINIMAP_LAYERS status=error checks=%d problem=%s" % [
			_checks, _failures[0],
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


func _roads_state() -> Dictionary:
	return _roads


func _placements_state(_limit: int = Minimap.MAX_PLACEMENTS) -> Dictionary:
	_placement_limit = _limit
	return _placements


func _services_state() -> Dictionary:
	_service_calls += 1
	return _services


func _utilities_state() -> Dictionary:
	_utility_calls += 1
	return _utilities


func _traffic_state(center_x: float, center_z: float, radius: float) -> Dictionary:
	_traffic_calls += 1
	_last_traffic_center = Vector2(center_x, center_z)
	_last_traffic_radius = radius
	return _traffic


func _zones_state() -> Dictionary:
	_zone_calls += 1
	return _zones


func _camera_state() -> Dictionary:
	return {"x": _camera_x, "z": _camera_z, "yaw_deg": _camera_yaw}


func _recentre_target(point: Vector2) -> void:
	_recentre_calls += 1
	_last_recentre = point


func _pseudo_len(text: String) -> int:
	return maxi(text.length() + 2, ceili(float(text.length()) * 1.3))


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


func _pad_motion(axis: int, value: float) -> InputEventJoypadMotion:
	var motion := InputEventJoypadMotion.new()
	motion.axis = axis
	motion.axis_value = value
	return motion


func _digest() -> String:
	return JSON.stringify([_roads, _placements, _services, _utilities, _traffic, _zones])


func _expect(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition
