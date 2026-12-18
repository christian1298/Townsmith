extends SceneTree

## Headless contract for the F7 traffic congestion heatmap metric.
##
## Runs the real world scene in a private `user://world_traffic_overlay_smoke`
## directory and drives the existing overlay entry points:
##
##   * no road store -> `heatmap.unavailable` with code `no_roads`;
##   * a road with no assigned workers -> `heatmap.empty`;
##   * a completed home/workplace pair with a road commute -> nonzero cells,
##     legend, and a peak that equals the bridge's visible load/capacity ratio;
##   * the existing 0.5 s refresh cadence, metric switching, hide/reopen
##     selection retention, and the standalone LB/RB shoulder taps.
##
## Marker (printed once):
##   TRAFFIC_OVERLAY status=ok checks=<n> metric=1 peak=1 empty=1 unavailable=1 legend=1 pad=1
##
## Usage (wrapped by scripts/smoke_traffic_overlay.sh):
##   godot --headless --path godot -s res://traffic_overlay_smoke.gd \
##     -- --traffic-overlay-smoke

const SEED := 2026
const ROAD_START_X := 169
const ROAD_END_X := 200
const ROAD_Z := 125
const HOME_X := 169.0
const HOME_Z := 135.0
const WORKPLACE_X := 189.0
const WORKPLACE_Z := 135.0

var _checks := 0
var _failures: PackedStringArray = []
var _completed := false
var _world


func _initialize() -> void:
	await _run()
	if not _completed and _failures.is_empty():
		_failures.append("run_incomplete")
	if _failures.is_empty():
		print(
			"TRAFFIC_OVERLAY status=ok checks=%d metric=1 peak=1 empty=1 unavailable=1 legend=1 pad=1"
			% _checks
		)
		quit(0)
	else:
		printerr("TRAFFIC_OVERLAY_FAIL " + ", ".join(_failures))
		print("TRAFFIC_OVERLAY status=error checks=%d problem=%s" % [
			_checks, _failures[0],
		])
		quit(1)


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _status() -> String:
	return str(_world.status_label.text)


func _metric() -> String:
	return str(_world.heatmap_metric)


func _run() -> void:
	_world = load("res://world_placement.tscn").instantiate()
	root.add_child(_world)
	current_scene = _world
	await process_frame
	await process_frame
	await process_frame
	if not _check(_world != null and _world.has_method("_refresh_heatmap"), "world_script"):
		return
	if not _check(_world.core != null, "world_core"):
		return

	_world.i18n.set_locale("en")
	_world.status_label.text = ""

	# 1. Open on Population, then cycle through Jobs and Happiness to
	# Congestion. With no road store the bridge reports `no_roads`; the existing
	# unavailable line must name the code and the legend must still name the
	# active metric.
	_check(_world._toggle_heatmap(), "heatmap_opens")
	_check(_metric() == "population", "metric_opens_population")
	_check(_world._cycle_heatmap_metric() == "jobs", "cycle_jobs")
	_check(_world._cycle_heatmap_metric() == "happiness", "cycle_happiness")
	_check(_world._cycle_heatmap_metric() == "congestion", "cycle_congestion")
	_check(_world.heatmap_error == "no_roads", "unavailable_code")
	_check(_world.heatmap_cells == 0, "unavailable_no_cells")
	_check(
		_status().contains(
			_world.i18n.t("base.ui.heatmap.unavailable", {"code": "no_roads"})
		),
		"unavailable_text"
	)
	_check(
		_status().contains(
			_world.i18n.t("base.ui.heatmap.legend", {
				"metric": _world.i18n.t("base.ui.heatmap.metric.congestion"),
			})
		),
		"legend_en"
	)
	_check(not _status().contains(_world.i18n.t("base.ui.heatmap.empty")), "unavailable_not_empty")

	# 2. A road with no households is a real empty report, not an error.
	var road: Dictionary = _world.core.road_add(
		SEED, ROAD_START_X, ROAD_Z, ROAD_END_X, ROAD_Z, 8
	)
	_check(bool(road.get("ok", false)), "road_add")
	_world._refresh_heatmap()
	_world._update_hud()
	_check(_world.heatmap_error == "", "empty_no_error")
	_check(_world.heatmap_cells == 0, "empty_no_cells")
	_check(_world.heatmap_peak <= 0.0, "empty_zero_peak")
	_check(_status().contains(_world.i18n.t("base.ui.heatmap.empty")), "empty_text")
	_check(not _status().contains("base.ui.heatmap.unavailable"), "empty_not_unavailable")

	# 3. Complete one home and one workplace beside the road, then let the real
	# job assignment store the commute the congestion model consumes.
	var cottage: Dictionary = _world.core.starter_blueprint(SEED, "base:cottage")
	var workshop: Dictionary = _world.core.starter_blueprint(SEED, "base:workshop")
	if not _check(bool(cottage.get("ok", false)), "cottage_blueprint"):
		return
	if not _check(bool(workshop.get("ok", false)), "workshop_blueprint"):
		return
	var home: Dictionary = _world.core.world_place_blueprint(
		SEED, str(cottage.get("path", "")), HOME_X, HOME_Z, 0.0
	)
	if not _check(bool(home.get("ok", false)), "home_placed:" + str(home.get("error_code", ""))):
		return
	var workplace: Dictionary = _world.core.world_place_blueprint(
		SEED, str(workshop.get("path", "")), WORKPLACE_X, WORKPLACE_Z, 0.0
	)
	if not _check(
		bool(workplace.get("ok", false)),
		"workplace_placed:" + str(workplace.get("error_code", ""))
	):
		return
	_check(_world.core.construction_add_materials(100_000), "materials")
	for _step in range(4):
		_world.core.construction_tick(3600.0)
	for _step in range(5):
		_world.core.population_tick(SEED, 120.0)
		if int(_world.core.city_summary().get("population", 0)) > 0:
			break
	var summary: Dictionary = _world.core.city_summary()
	_check(int(summary.get("population", 0)) > 0, "population_moved_in")
	_check(int(summary.get("employed", 0)) > 0, "workers_assigned")

	_world._refresh_heatmap()
	_world._update_hud()
	var state: Dictionary = _world.heatmap_last_state
	_check(bool(state.get("ok", false)), "congestion_ok")
	_check(_world.heatmap_error == "", "congestion_no_error")
	var edges: Array = state.get("road_edges", [])
	_check(int(state.get("edges", 0)) > 0, "congestion_edges")
	_check(edges.size() == int(state.get("edges", -1)), "congestion_edge_list")
	_check(_world.heatmap_cells > 0, "congestion_cells")

	# metric=1: every rendered cell is the bridge's load/capacity ratio and the
	# peak is the maximum visible ratio, never a graph-wide or fabricated value.
	var cells: Array = _world._congestion_cells(state)
	var expected_peak := 0.0
	var capacity := 0.0
	if not edges.is_empty():
		capacity = float((edges[0] as Dictionary).get("capacity", 0))
	var cell_ok := true
	for cell in cells:
		var ratio := float(cell.get("congestion", -1.0))
		cell_ok = cell_ok and is_finite(ratio) and ratio > 0.0
		expected_peak = maxf(expected_peak, ratio)
	_check(cell_ok, "metric_cell_values")
	_check(expected_peak > 0.0, "metric_peak_positive")
	_check(capacity > 0.0, "metric_capacity")
	_check(
		is_equal_approx(float(state.get("peak_load", 0)) / capacity, expected_peak),
		"metric_peak_matches_load"
	)
	var peak_text := str(_world._heatmap_peak_text())
	_check(peak_text.ends_with("%"), "peak_percent")
	_check(
		_status().contains(
			_world.i18n.t("base.ui.heatmap.metric_line", {
				"metric": _world.i18n.t("base.ui.heatmap.metric.congestion"),
				"peak": peak_text,
			})
		),
		"metric_line"
	)
	_check(
		_status().contains(
			_world.i18n.t("base.ui.heatmap.legend", {
				"metric": _world.i18n.t("base.ui.heatmap.metric.congestion"),
			})
		),
		"legend_congestion"
	)
	_check(not _status().contains(_world.i18n.t("base.ui.heatmap.empty")), "metric_not_empty")
	_check(
		not _status().contains(_world.i18n.t("base.ui.heatmap.unavailable")),
		"metric_not_unavailable"
	)

	# 4. Values refresh on the existing 0.5 s dashboard cadence. Force one
	# accumulator step and compare the deterministic bridge result.
	var peak_before: float = _world.heatmap_peak
	_world.heatmap_refresh_accum = 0.0
	_world._process(_world.HEATMAP_REFRESH_SECONDS + 0.01)
	_check(is_equal_approx(_world.heatmap_refresh_accum, 0.0), "cadence_consumed")
	_check(is_equal_approx(_world.heatmap_peak, peak_before), "cadence_stable")
	_check(
		str(_world.heatmap_last_state.get("checksum", "")) == str(state.get("checksum", "")),
		"cadence_checksum"
	)

	# 5. Switching metrics and hiding/reopening keeps the same selected metric.
	_check(_world._cycle_heatmap_metric() == "road_access", "cycle_road_access")
	_check(_world._cycle_heatmap_metric() == "land_value", "cycle_land_value")
	_check(_world._cycle_heatmap_metric() == "population", "cycle_wraps_population")
	_check(_world._cycle_heatmap_metric() == "jobs", "cycle_restarts")
	_check(_world._cycle_heatmap_metric() == "happiness", "cycle_to_happiness")
	_check(_world._cycle_heatmap_metric() == "congestion", "cycle_back_congestion")
	var peak_again: float = _world.heatmap_peak
	_check(is_equal_approx(peak_again, peak_before), "cycle_same_peak")
	_check(not _world._toggle_heatmap(), "heatmap_hides")
	_check(_metric() == "congestion", "hidden_keeps_metric")
	_check(_world._toggle_heatmap(), "heatmap_reopens")
	_check(_metric() == "congestion", "reopen_keeps_metric")
	_check(is_equal_approx(_world.heatmap_peak, peak_before), "reopen_same_peak")

	# 6. Pad: a standalone LB tap toggles the overlay, RB cycles the metric.
	_check(_world._heatmap_pad_tap(_world.HEATMAP_PAD_CYCLE), "pad_cycle")
	_check(_metric() == "road_access", "pad_cycle_road_access")
	_check(_world._heatmap_pad_tap(_world.HEATMAP_PAD_CYCLE), "pad_cycle_land_value")
	_check(_metric() == "land_value", "pad_cycle_land_value_metric")
	_check(_world._heatmap_pad_tap(_world.HEATMAP_PAD_CYCLE), "pad_cycle_weight")
	_check(_metric() == "population", "pad_cycle_population")
	for _index in range(3):
		_check(_world._heatmap_pad_tap(_world.HEATMAP_PAD_CYCLE), "pad_cycle_step")
	_check(_metric() == "congestion", "pad_cycle_congestion")
	_check(_world._heatmap_pad_tap(_world.HEATMAP_PAD_TOGGLE), "pad_toggle")
	_check(not _world.heatmap_visible, "pad_toggle_off")
	_check(_world._heatmap_pad_tap(_world.HEATMAP_PAD_TOGGLE), "pad_toggle_on")
	_check(_world.heatmap_visible, "pad_toggle_visible")
	_check(_metric() == "congestion", "pad_keeps_metric")

	# 7. Localized EN + DE metric and legend names, no raw keys.
	_world.i18n.set_locale("de")
	_world._update_hud()
	_check(_status().contains("Stau"), "legend_de")
	_check(_status().contains("Umschalt+F7"), "hint_de")
	_check(not _status().contains("!base.ui."), "de_no_missing_key")
	_world.i18n.set_locale("en")
	_world._update_hud()
	_check(_status().contains("Congestion"), "legend_en_restored")
	_check(_status().contains("Shift+F7"), "hint_en")
	_check(not _status().contains("!base.ui."), "en_no_missing_key")

	_completed = true
