extends Control

## Headless contract for the read-only minimap Districts layer (docs/100
## B-129, docs/101, docs/57 §5.14).
##
## A fixture panel is fed fixed dictionary sources, then the real world scene
## is booted and given real district policy and settlement records through the
## bridge, so no save is fabricated and every store stays read-only. It covers:
##   * Base -> Services -> Traffic -> Zones -> Districts -> Base cycling via
##     the focusable Layer button, focused `L`, and focused pad `X`, plus the
##     closed-panel rejects and hide/show retention;
##   * colour-coded policy circles with distinguishable outlines and tinted
##     settlement boundaries parsed from the existing records only;
##   * deterministic draw data, clipped map polygons, and bounded counts with
##     aggregated overflow (+N more) and bounded segment totals;
##   * honest empty states for an absent source, a failed read, and zero
##     districts/settlements, with `—` and a localized reason;
##   * lazy district reads (never called on other layers) on the 0.5 s static
##     snapshot cadence;
##   * real fixture policies and settlements on the world minimap, photo-mode
##     hide/restore, and unchanged placement/road/construction/population/
##     service/utility/zone/economy/settlement/policy checksums and save bytes;
##   * EN/DE labels, legends, button, live announcement, and pseudo-locale
##     bounds within the 120-character a11y limit.
##
## Prints once:
##   MINIMAP_DISTRICTS status=ok checks=<n> districts=1 settlements=1 legend=1 cycle=1 empty=1 pad=1 readonly=1 i18n=1

const WorldI18n = preload("res://world_i18n.gd")
const Minimap = preload("res://minimap.gd")

const SEED := 2026
const A11Y_MAX := 120
const NEW_KEYS := [
	"base.ui.minimap.layer.districts",
	"base.ui.minimap.layer_districts",
	"base.ui.minimap.reason.district_data",
	"base.ui.minimap.reason.no_districts",
]

var _checks := 0
var _failures: PackedStringArray = []
var _roads: Dictionary = {}
var _placements: Dictionary = {}
var _districts: Dictionary = {}
var _district_calls := 0
var _placement_limit := 0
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
	_build_base_fixture()
	_build_districts_fixture()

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
		Callable(self, "_districts_state")
	)
	var digest_before := _digest()
	panel.set_open(true)

	# --- Lazy reads and layer order --------------------------------------
	var lazy_ok := _expect(
		Minimap.LAYER_ORDER == [
			"base", "services", "traffic", "zones", "districts", "transit", "events",
		],
		"layers.order"
	)
	lazy_ok = _expect(_district_calls == 0, "lazy.base_no_district_read") and lazy_ok
	lazy_ok = _expect(_placement_limit == Minimap.MAX_PLACEMENTS, "base.compact_limit") and lazy_ok
	for other_layer in ["services", "traffic", "zones"]:
		panel.set_layer(other_layer)
		lazy_ok = _expect(_district_calls == 0, "lazy.no_district_read:" + other_layer) and lazy_ok
	panel.set_layer("base")

	# --- Districts fixture: parsing, colours, geometry, legend -----------
	var districts_ok := true
	panel.set_layer("districts")
	districts_ok = _expect(panel.layer() == "districts", "districts.layer") and districts_ok
	districts_ok = _expect(_district_calls == 1, "districts.read_once") and districts_ok
	var state: Dictionary = panel.layer_state()
	districts_ok = _expect(bool(state.get("available", false)), "districts.available") and districts_ok
	districts_ok = _expect(not bool(state.get("empty", true)), "districts.not_empty") and districts_ok
	districts_ok = _expect(str(state.get("reason", "x")) == "", "districts.reason") and districts_ok
	districts_ok = _expect(int(state.get("districts", -1)) == 2, "districts.count") and districts_ok
	districts_ok = _expect(int(state.get("districts_drawn", -1)) == 2, "districts.drawn") and districts_ok
	districts_ok = _expect(int(state.get("settlements", -1)) == 2, "settlements.count") and districts_ok
	districts_ok = _expect(int(state.get("settlements_drawn", -1)) == 2, "settlements.drawn") and districts_ok
	districts_ok = _expect(int(state.get("truncated", -1)) == 0, "districts.not_truncated") and districts_ok
	districts_ok = _expect(
		int(state.get("segments", -1))
			== 4 * Minimap.DISTRICT_SEGMENTS,
		"districts.segments"
	) and districts_ok
	districts_ok = _expect(
		panel._district_policies.size() == 2 and panel._settlement_regions.size() == 2,
		"districts.cached_arrays"
	) and districts_ok
	# Deterministic ascending-id order and real stored geometry only.
	districts_ok = _expect(
		int(panel._district_policies[0]["id"]) == 1
			and str(panel._district_policies[0]["name"]) == "Riverside"
			and int(panel._district_policies[1]["id"]) == 2
			and str(panel._district_policies[1]["name"]) == "Market",
		"districts.order"
	) and districts_ok
	districts_ok = _expect(
		panel._district_policies[0]["center"].is_equal_approx(Vector2(170.0, 130.0))
			and is_equal_approx(float(panel._district_policies[0]["radius"]), 36.0)
			and panel._district_policies[1]["center"].is_equal_approx(Vector2(190.0, 130.0))
			and is_equal_approx(float(panel._district_policies[1]["radius"]), 28.0),
		"districts.geometry"
	) and districts_ok
	districts_ok = _expect(
		int(panel._settlement_regions[0]["id"]) == 1
			and str(panel._settlement_regions[0]["name"]) == "Alpha"
			and panel._settlement_regions[0]["center"].is_equal_approx(Vector2(175.0, 125.0))
			and is_equal_approx(float(panel._settlement_regions[0]["radius"]), 40.0)
			and int(panel._settlement_regions[1]["id"]) == 2
			and panel._settlement_regions[1]["center"].is_equal_approx(Vector2(195.0, 140.0))
			and is_equal_approx(float(panel._settlement_regions[1]["radius"]), 24.0),
		"settlements.geometry"
	) and districts_ok
	var p0: Dictionary = panel._district_policies[0]
	var p1: Dictionary = panel._district_policies[1]
	var s0: Dictionary = panel._settlement_regions[0]
	districts_ok = _expect(
		p0["color"] != p1["color"] and p0["outline"] != p1["outline"],
		"districts.colour_coded"
	) and districts_ok
	districts_ok = _expect(
		p0["outline"].a > p0["color"].a and p1["outline"].a > p1["color"].a
			and p0["outline"] != p0["color"],
		"districts.outline_distinct"
	) and districts_ok
	districts_ok = _expect(
		s0["color"] != p0["color"] and s0["color"] != p1["color"]
			and s0["outline"] != p0["outline"] and s0["outline"] != p1["outline"],
		"settlements.style_distinct"
	) and districts_ok
	var first_policies: Array = panel._district_policies.duplicate(true)
	var first_settlements: Array = panel._settlement_regions.duplicate(true)
	panel.refresh()
	districts_ok = _expect(
		panel._district_policies == first_policies
			and panel._settlement_regions == first_settlements,
		"districts.deterministic"
	) and districts_ok

	# Every circle polygon clips inside the map square.
	var map: Rect2 = panel.map_area()
	var scale: float = panel._px_per_m()
	for region in panel._district_policies + panel._settlement_regions:
		var center_px: Vector2 = panel._to_panel(region["center"])
		var radius_px := maxf(2.0, float(region["radius"]) * scale)
		var clipped: PackedVector2Array = panel._clip_polygon(
			panel._circle_points(center_px, radius_px, Minimap.DISTRICT_SEGMENTS),
			map
		)
		districts_ok = _expect(clipped.size() >= 3, "clip.polygon") and districts_ok
		for point in clipped:
			districts_ok = _expect(
				point.x >= map.position.x - 0.001
					and point.x <= map.end.x + 0.001
					and point.y >= map.position.y - 0.001
					and point.y <= map.end.y + 0.001,
				"clip.bounds"
			) and districts_ok

	var legend_ok := true
	var legend: String = panel.layer_legend_text()
	legend_ok = _expect(
		legend == "Districts: 2 districts · 2 settlements", "legend.fixture"
	) and legend_ok
	legend_ok = _expect(
		panel.layer_button().text == "Layer: Districts", "legend.button"
	) and legend_ok
	legend_ok = _expect(str(state.get("legend", "")) == legend, "legend.state") and legend_ok
	# 0.5 s static snapshot cadence: partial steps do not re-read.
	var calls_before := _district_calls
	panel._refresh_accum = 0.0
	panel._process(0.1)
	panel._process(0.2)
	legend_ok = _expect(_district_calls == calls_before, "cadence.partial") and legend_ok
	panel._process(0.4)
	legend_ok = _expect(_district_calls == calls_before + 1, "cadence.refresh") and legend_ok

	# --- Bounded reads and aggregated overflow ---------------------------
	var bounded_ok := true
	var many_policies: Array = []
	var many_settlements: Array = []
	for id in range(1, Minimap.MAX_DISTRICT_POLICIES + 7):
		many_policies.append({
			"id": id,
			"name": "Policy %d" % id,
			"center": PackedFloat32Array([170.0 + float(id % 9), 130.0]),
			"radius_m": 18.0 + float(id % 5),
		})
	for id in range(1, Minimap.MAX_SETTLEMENTS + 7):
		many_settlements.append({
			"id": id,
			"name": "Settlement %d" % id,
			"center": PackedInt32Array([175 + (id % 9), 125]),
			"radius_m": 20 + (id % 4),
		})
	_districts = {
		"ok": true,
		"policies": many_policies,
		"settlements": many_settlements,
	}
	panel.set_layer("districts")
	var bounded_state: Dictionary = panel.layer_state()
	bounded_ok = _expect(
		panel._district_policies.size() == Minimap.MAX_DISTRICT_POLICIES
			and panel._settlement_regions.size() == Minimap.MAX_SETTLEMENTS,
		"bounded.drawn_cap"
	) and bounded_ok
	bounded_ok = _expect(
		int(bounded_state.get("districts", 0)) == Minimap.MAX_DISTRICT_POLICIES + 6
			and int(bounded_state.get("settlements", 0)) == Minimap.MAX_SETTLEMENTS + 6,
		"bounded.total_counts"
	) and bounded_ok
	bounded_ok = _expect(int(bounded_state.get("truncated", 0)) == 12, "bounded.truncated") and bounded_ok
	bounded_ok = _expect(
		int(bounded_state.get("segments", 999999))
			<= (Minimap.MAX_DISTRICT_POLICIES + Minimap.MAX_SETTLEMENTS)
				* Minimap.DISTRICT_SEGMENTS,
		"bounded.segments"
	) and bounded_ok
	var bounded_legend: String = panel.layer_legend_text()
	bounded_ok = _expect(
		bounded_legend.contains("70 districts") and bounded_legend.contains("70 settlements")
			and bounded_legend.contains("+12 more"),
		"bounded.legend"
	) and bounded_ok

	# --- Settlement-only and honest empty/failed states ------------------
	var empty_ok := true
	_districts = {
		"ok": true,
		"policies": [],
		"settlements": [{
			"id": 7,
			"name": "Solo",
			"center": PackedInt32Array([180, 130]),
			"radius_m": 32,
		}],
		"districts_count": 0,
		"settlements_count": 1,
	}
	panel.set_layer("districts")
	var solo_state: Dictionary = panel.layer_state()
	empty_ok = _expect(
		bool(solo_state.get("available", false))
			and int(solo_state.get("districts", -1)) == 0
			and int(solo_state.get("settlements", -1)) == 1
			and panel._district_policies.is_empty()
			and panel._settlement_regions.size() == 1,
		"empty.settlement_only"
	) and empty_ok
	empty_ok = _expect(
		panel.layer_legend_text().contains("0 districts")
			and panel.layer_legend_text().contains("1 settlements"),
		"empty.settlement_only_legend"
	) and empty_ok

	_districts = {
		"ok": true,
		"districts_count": 0,
		"settlements_count": 0,
		"policies": [],
		"settlements": [],
	}
	panel.set_layer("districts")
	var empty_state: Dictionary = panel.layer_state()
	empty_ok = _expect(not bool(empty_state.get("available", true)), "empty.available_false") and empty_ok
	empty_ok = _expect(bool(empty_state.get("empty", false)), "empty.flag") and empty_ok
	empty_ok = _expect(
		str(empty_state.get("reason", "")) == "base.ui.minimap.reason.no_districts",
		"empty.reason"
	) and empty_ok
	empty_ok = _expect(
		int(empty_state.get("districts", -1)) == 0
			and int(empty_state.get("settlements", -1)) == 0
			and int(empty_state.get("districts_drawn", -1)) == 0
			and int(empty_state.get("settlements_drawn", -1)) == 0
			and int(empty_state.get("segments", -1)) == 0,
		"empty.zero_counts"
	) and empty_ok
	empty_ok = _expect(
		panel.layer_legend_text().contains("—")
			and panel.layer_legend_text().contains(i18n.t("base.ui.minimap.reason.no_districts"))
			and not panel.layer_legend_text().contains("!base.ui."),
		"empty.legend"
	) and empty_ok
	empty_ok = _expect(
		panel._district_policies.is_empty() and panel._settlement_regions.is_empty(),
		"empty.no_draw_data"
	) and empty_ok

	_districts = {"ok": false, "error_code": "seed_mismatch"}
	panel.set_layer("districts")
	empty_ok = _expect(
		not bool(panel.layer_state().get("available", true))
			and str(panel.layer_state().get("reason", "")) == "base.ui.minimap.reason.district_data"
			and panel.layer_legend_text().contains("—")
			and not panel.layer_legend_text().contains("!base.ui."),
		"empty.failed_read"
	) and empty_ok

	# A configure call without the optional source fails closed too.
	panel.configure(
		i18n,
		Callable(self, "_roads_state"),
		Callable(self, "_placements_state"),
		Callable(self, "_camera_state"),
		Callable(self, "_recentre_target")
	)
	panel.set_open(true)
	panel.set_layer("districts")
	empty_ok = _expect(
		not bool(panel.layer_state().get("available", true))
			and str(panel.layer_state().get("reason", "")) == "base.ui.minimap.reason.district_data"
			and panel.layer_legend_text().contains("—"),
		"empty.missing_source"
	) and empty_ok

	# Restore the full fixture configuration.
	_districts = _fixture_districts()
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
		Callable(self, "_districts_state")
	)
	panel.set_open(true)
	panel.set_layer("base")

	# --- Cycle, local input, pad, hide/show, live region -----------------
	var cycle_ok := true
	panel.set_layer("base")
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
		legends[3].contains("Districts:") and legends[3].contains("2 districts")
			and legends[3].contains("2 settlements"),
		"cycle.districts_legend"
	) and cycle_ok
	cycle_ok = _expect(
		live_texts[3].contains("Layer changed:") and live_texts[3].contains("Districts:"),
		"cycle.districts_announce"
	) and cycle_ok
	cycle_ok = _expect(
		live_texts[2] != live_texts[3] and live_texts[3] != live_texts[4],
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

	# Focused L, button activation, and focused pad X reach Districts.
	panel.set_layer("zones")
	panel.grab_focus()
	cycle_ok = _expect(panel.handle_key(KEY_L), "cycle.key_l") and cycle_ok
	cycle_ok = _expect(panel.layer() == "districts", "cycle.key_l_districts") and cycle_ok
	panel.set_layer("zones")
	panel.layer_button().pressed.emit()
	cycle_ok = _expect(panel.layer() == "districts", "cycle.button_districts") and cycle_ok
	panel.set_layer("districts")
	panel.set_open(false)
	cycle_ok = _expect(panel.layer() == "districts", "cycle.hide_keeps") and cycle_ok
	cycle_ok = _expect(panel.cycle_layer() == "", "cycle.closed_reject") and cycle_ok
	cycle_ok = _expect(not panel.set_layer("zones"), "cycle.closed_set_reject") and cycle_ok
	cycle_ok = _expect(not panel.handle_key(KEY_L), "cycle.closed_key_reject") and cycle_ok
	panel.set_open(true)
	cycle_ok = _expect(panel.layer() == "districts", "cycle.show_keeps") and cycle_ok
	cycle_ok = _expect(int(panel.layer_state().get("districts", -1)) == 2, "cycle.show_refresh") and cycle_ok
	cycle_ok = _expect(not panel.set_layer("nope"), "cycle.invalid") and cycle_ok
	cycle_ok = _expect(panel.layer() == "districts", "cycle.invalid_keeps") and cycle_ok

	var pad_ok := true
	var pad_x := _pad_button(JOY_BUTTON_X)
	panel.set_layer("zones")
	panel.release_focus()
	panel.layer_button().release_focus()
	pad_ok = _expect(not panel.handle_pad(pad_x), "pad.unfocused_x") and pad_ok
	pad_ok = _expect(panel.layer() == "zones", "pad.unfocused_keeps") and pad_ok
	panel.grab_focus()
	pad_ok = _expect(panel.handle_pad(pad_x), "pad.focused_x") and pad_ok
	pad_ok = _expect(panel.layer() == "districts", "pad.x_reaches_districts") and pad_ok
	pad_ok = _expect(panel.handle_pad(pad_x), "pad.x_to_transit") and pad_ok
	pad_ok = _expect(panel.layer() == "transit", "pad.x_transit_layer") and pad_ok
	pad_ok = _expect(panel.handle_pad(pad_x), "pad.x_to_events") and pad_ok
	pad_ok = _expect(panel.layer() == "events", "pad.x_events_layer") and pad_ok
	pad_ok = _expect(panel.handle_pad(pad_x), "pad.x_wraps") and pad_ok
	pad_ok = _expect(panel.layer() == "base", "pad.x_wrap_layer") and pad_ok
	panel.set_layer("zones")
	panel.release_focus()
	panel.layer_button().grab_focus()
	pad_ok = _expect(panel.handle_pad(pad_x), "pad.button_x") and pad_ok
	pad_ok = _expect(panel.layer() == "districts", "pad.button_x_districts") and pad_ok
	pad_ok = _expect(panel.handle_pad(_pad_button(JOY_BUTTON_A)), "pad.button_a") and pad_ok
	pad_ok = _expect(panel.layer() == "transit", "pad.button_a_cycles") and pad_ok
	pad_ok = _expect(panel.handle_pad(_pad_button(JOY_BUTTON_A)), "pad.button_a_to_events") and pad_ok
	pad_ok = _expect(panel.layer() == "events", "pad.button_a_events_layer") and pad_ok
	pad_ok = _expect(panel.handle_pad(_pad_button(JOY_BUTTON_A)), "pad.button_a_wraps") and pad_ok
	pad_ok = _expect(panel.layer() == "base", "pad.button_a_wrap_layer") and pad_ok
	panel.layer_button().release_focus()
	panel.grab_focus()
	pad_ok = _expect(panel.handle_pad(_pad_button(JOY_BUTTON_A)), "pad.a_panel") and pad_ok

	# --- EN/DE labels, legends, live announcement, pseudo bounds ---------
	var i18n_ok := true
	i18n.set_locale("en")
	panel._apply_text()
	panel.set_layer("base")
	panel.set_layer("districts")
	var en_legend: String = panel.layer_legend_text()
	var en_button: String = panel.layer_button().text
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
		en_values[key] = i18n.t(key)
	i18n.set_locale("de")
	panel._apply_text()
	panel.set_layer("base")
	panel.set_layer("districts")
	var de_legend: String = panel.layer_legend_text()
	var de_button: String = panel.layer_button().text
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
		en_button != de_button and de_button.contains("Stadtteile")
			and _pseudo_len(en_button) <= A11Y_MAX and _pseudo_len(de_button) <= A11Y_MAX,
		"i18n.button"
	) and i18n_ok
	i18n_ok = _expect(
		en_legend != de_legend and en_legend.contains("Districts:")
			and de_legend.contains("Stadtteile:") and de_legend.contains("Bezirke")
			and de_legend.contains("Siedlungen")
			and _pseudo_len(en_legend) <= A11Y_MAX and _pseudo_len(de_legend) <= A11Y_MAX,
		"i18n.legend"
	) and i18n_ok
	i18n_ok = _expect(
		en_live != de_live and en_live.contains("Districts:")
			and de_live.contains("Stadtteile")
			and _pseudo_len(en_live) <= A11Y_MAX and _pseudo_len(de_live) <= A11Y_MAX,
		"i18n.live"
	) and i18n_ok
	i18n_ok = _expect(
		_pseudo_len(panel.layer_button().accessibility_name) <= A11Y_MAX
			and _pseudo_len(panel.layer_button().accessibility_description) <= A11Y_MAX
			and _pseudo_len(panel._counts_label.accessibility_name) <= A11Y_MAX
			and _pseudo_len(panel.live_region_text()) <= A11Y_MAX
			and not panel.layer_button().accessibility_name.contains("!base.ui."),
		"i18n.a11y_bound"
	) and i18n_ok
	i18n.set_locale("en")
	panel._apply_text()
	panel.set_layer("districts")

	# Fixture sources were never mutated by any read or cycle.
	var readonly_ok := _expect(_digest() == digest_before, "readonly.fixture_digest")
	panel.visible = false
	panel.set_open(false)

	# --- Real world: policies + settlements, photo mode, checksums -------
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
		w_minimap.set_layer("districts")
		await get_tree().process_frame
		w_minimap.refresh()
		world_ok = _expect(w_minimap._districts_source.is_valid(), "world.source") and world_ok
		var fresh: Dictionary = w_minimap.layer_state()
		world_ok = _expect(
			not bool(fresh.get("available", true)) and bool(fresh.get("empty", false))
				and str(fresh.get("reason", "")) == "base.ui.minimap.reason.no_districts"
				and int(fresh.get("districts", -1)) == 0
				and int(fresh.get("settlements", -1)) == 0,
			"world.empty_state"
		) and world_ok
		world_ok = _expect(
			w_minimap.layer_legend_text().contains("—")
				and w_minimap.layer_legend_text().contains("no districts or settlements yet")
				and not w_minimap.layer_legend_text().contains("!base.ui."),
			"world.empty_legend"
		) and world_ok
		world_ok = _expect(
			not bool(world.core.settlements().get("open", true))
				and str(world.core.district_policies_state(SEED).get("checksum", "")) == "0000000000000000",
			"world.empty_readonly"
		) and world_ok

		var policy_a: Dictionary = world.core.district_policy_create(
			SEED, "Harbor District", 169.0, 125.0, 48.0, 1.0, 1.0, true, PackedStringArray()
		)
		var policy_b: Dictionary = world.core.district_policy_create(
			SEED, "Market District", 210.0, 130.0, 32.0, 1.0, 1.0, true, PackedStringArray()
		)
		var settle_a: Dictionary = world.core.settlement_found(
			SEED, "Harbor", "player", 169, 125, 64
		)
		var settle_b: Dictionary = world.core.settlement_found(
			SEED, "Market", "player", 240, 130, 40
		)
		world_ok = _expect(
			bool(policy_a.get("ok", false)) and bool(policy_b.get("ok", false))
				and bool(settle_a.get("ok", false)) and bool(settle_b.get("ok", false)),
			"world.fixture_create"
		) and world_ok

		var before_placements := int(world.core.world_placement_count())
		var before_placement_checksum := str(world.core.world_placement_checksum())
		var before_road := str(world.core.road_checksum())
		var before_construction := str(world.core.construction_checksum())
		var before_population := str(world.core.population_checksum())
		var before_services := str(world.core.services_checksum())
		var before_utilities := str(world.core.utilities_checksum())
		var before_zones := str(world.core.zone_state(SEED).get("checksum", ""))
		var before_economy := float(world.core.economy_state().get("balance", 0.0))
		var before_settlements := str(world.core.settlement_checksum())
		var before_settlement_state := str(world.core.settlements().get("checksum", ""))
		var before_policies := str(world.core.district_policies_state(SEED).get("checksum", ""))
		var save_path: String = world.save_path
		var save_existed := FileAccess.file_exists(save_path)
		var save_text := FileAccess.get_file_as_string(save_path) if save_existed else ""

		w_minimap.set_layer("base")
		w_minimap.refresh()
		w_minimap.set_layer("districts")
		await get_tree().process_frame
		w_minimap.refresh()
		var w_state: Dictionary = w_minimap.layer_state()
		world_ok = _expect(
			bool(w_state.get("available", false)) and not bool(w_state.get("empty", true)),
			"world.available"
		) and world_ok
		world_ok = _expect(
			int(w_state.get("districts", -1)) == 2
				and int(w_state.get("districts_drawn", -1)) == 2
				and int(w_state.get("settlements", -1)) == 2
				and int(w_state.get("settlements_drawn", -1)) == 2
				and int(w_state.get("truncated", -1)) == 0,
			"world.counts"
		) and world_ok
		world_ok = _expect(
			int(w_state.get("segments", 999999))
				<= (Minimap.MAX_DISTRICT_POLICIES + Minimap.MAX_SETTLEMENTS)
					* Minimap.DISTRICT_SEGMENTS,
			"world.bounded"
		) and world_ok
		world_ok = _expect(
			w_minimap._district_policies.size() == 2
				and w_minimap._settlement_regions.size() == 2,
			"world.drawn"
		) and world_ok
		var w_legend: String = w_minimap.layer_legend_text()
		world_ok = _expect(
			w_legend.contains("Districts:") and w_legend.contains("2 districts")
				and w_legend.contains("2 settlements")
				and not w_legend.contains("!base.ui."),
			"world.legend"
		) and world_ok
		var saw_policy := false
		var saw_settlement := false
		var saw_policy_styles := {}
		for policy in w_minimap._district_policies:
			world_ok = _expect(
				float(policy["radius"]) > 0.0 and policy["outline"] != policy["color"],
				"world.policy_style"
			) and world_ok
			saw_policy_styles[policy["color"]] = true
			if is_equal_approx(float(policy["radius"]), 48.0) \
					and policy["center"].distance_to(Vector2(169.0, 125.0)) < 0.01:
				saw_policy = true
		world_ok = _expect(saw_policy_styles.size() == 2, "world.policy_colours") and world_ok
		for settlement in w_minimap._settlement_regions:
			world_ok = _expect(
				float(settlement["radius"]) > 0.0
					and settlement["outline"] != settlement["color"]
					and not saw_policy_styles.has(settlement["color"]),
				"world.settlement_style"
			) and world_ok
			if is_equal_approx(float(settlement["radius"]), 64.0) \
					and settlement["center"].distance_to(Vector2(169.0, 125.0)) < 0.01:
				saw_settlement = true
		world_ok = _expect(saw_policy and saw_settlement, "world.geometry") and world_ok

		var map_w: Rect2 = w_minimap.map_area()
		var scale_w: float = w_minimap._px_per_m()
		for region_w in w_minimap._district_policies + w_minimap._settlement_regions:
			var clipped_w: PackedVector2Array = w_minimap._clip_polygon(
				w_minimap._circle_points(
					w_minimap._to_panel(region_w["center"]),
					maxf(2.0, float(region_w["radius"]) * scale_w),
					Minimap.DISTRICT_SEGMENTS
				),
				map_w
			)
			world_ok = _expect(clipped_w.size() >= 3, "world.clip_polygon") and world_ok
			for clipped_point in clipped_w:
				world_ok = _expect(
					clipped_point.x >= map_w.position.x - 0.001
						and clipped_point.x <= map_w.end.x + 0.001
						and clipped_point.y >= map_w.position.y - 0.001
						and clipped_point.y <= map_w.end.y + 0.001,
					"world.clip_bounds"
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

		w_minimap.set_layer("districts")
		await get_tree().process_frame
		var was_visible: bool = w_minimap.visible
		world._toggle_photo_mode()
		await get_tree().process_frame
		world_ok = _expect(not w_minimap.visible, "world.photo_hidden") and world_ok
		world._toggle_photo_mode()
		await get_tree().process_frame
		world_ok = _expect(
			w_minimap.visible == was_visible and w_minimap.layer() == "districts",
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
					float(world.core.economy_state().get("balance", 0.0)), before_economy
				)
				and str(world.core.settlement_checksum()) == before_settlements
				and str(world.core.settlements().get("checksum", "")) == before_settlement_state
				and str(world.core.district_policies_state(SEED).get("checksum", "")) == before_policies
				and FileAccess.file_exists(save_path) == save_existed
				and (not save_existed or FileAccess.get_file_as_string(save_path) == save_text),
			"world.readonly"
		) and world_ok
		w_minimap.set_open(false)

	if _failures.is_empty():
		print(
			"MINIMAP_DISTRICTS status=ok checks=%d districts=%d settlements=%d legend=%d cycle=%d empty=%d pad=%d readonly=%d i18n=%d"
			% [
				_checks,
				1 if (districts_ok and world_ok) else 0,
				1 if (districts_ok and world_ok) else 0,
				1 if (legend_ok and world_ok) else 0,
				1 if cycle_ok else 0,
				1 if empty_ok else 0,
				1 if pad_ok else 0,
				1 if (readonly_ok and world_ok) else 0,
				1 if i18n_ok else 0,
			]
		)
		get_tree().quit(0)
	else:
		printerr("MINIMAP_DISTRICTS_FAIL " + ", ".join(_failures))
		print("MINIMAP_DISTRICTS status=error checks=%d problem=%s" % [
			_checks, _failures[0],
		])
		get_tree().quit(1)


func _build_base_fixture() -> void:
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
			_placement(2, Vector3(210.0, 40.0, 130.0), 6.0, 5.0, 4, 0),
			_placement(3, Vector3(190.0, 40.0, 120.0), 8.0, 6.0, 0, 12),
			_placement(4, Vector3(200.0, 40.0, 140.0), 10.0, 8.0, 0, 0),
		],
	}


func _build_districts_fixture() -> void:
	_districts = _fixture_districts()


func _fixture_districts() -> Dictionary:
	return {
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


func _roads_state() -> Dictionary:
	return _roads


func _placements_state(_limit: int = Minimap.MAX_PLACEMENTS) -> Dictionary:
	_placement_limit = _limit
	return _placements


func _services_state() -> Dictionary:
	return {"ok": true, "open": true, "sites": []}


func _utilities_state() -> Dictionary:
	return {"ok": true, "open": true, "sites": []}


func _traffic_state(_center_x: float, _center_z: float, _radius: float) -> Dictionary:
	return {"ok": false, "error_code": "no_roads"}


func _zones_state() -> Dictionary:
	return {
		"ok": true, "count": 0, "cells": [],
		"counts": {
			"residential": 0, "commercial": 0, "industrial": 0, "park": 0,
		},
	}


func _districts_state() -> Dictionary:
	_district_calls += 1
	return _districts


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
	return JSON.stringify([_roads, _placements, _districts])


func _pseudo_len(text: String) -> int:
	if text.is_empty():
		return 0
	return maxi(text.length() + 2, ceili(float(text.length()) * 1.3))


func _expect(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition
