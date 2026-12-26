extends Node

## Headless contract for the read-only F7 land-value heatmap metric (docs/57
## §5.1, docs/101 land-value follow-up).
##
## Covers:
##   - fixed 0..3 domain floor/ceiling, Low/Fair/High bucket thresholds,
##     clamp of negative/over-range finite values, missing/non-finite/unpaired
##     rejection without fabricated values or coordinates, zero-range data,
##     closed/unavailable cache states, and the cap/truncation count (pure
##     helper tests);
##   - deterministic colour ramp/legends encoded by the shared heatmap ramp;
##   - the real world F7 cycle Population -> Jobs -> Happiness -> Congestion ->
##     Road access -> Land value, Shift+F7 cycling, F7 reopen metric retention,
##     Esc/B and pad Back close with focus validity, LB/RB pad taps, and the
##     mouse/focus HUD buttons;
##   - populated per-cell `land_value_cell(seed, cell_x, cell_z)` aggregation
##     over the real bridge fixture: deterministic 16 x 16 whole-metre grid
##     (64 m spacing, row-major z then x, clamped/deduped, 256 samples), direct
##     value/score/checksum/color parity with direct bridge calls, cache reuse
##     on repeated refresh, cadence/centre/state invalidation, and read-only
##     behaviour without ticking or writing the store;
##   - honest fallback to cached `land_value_state()` rows + placements when
##     per-cell queries are unavailable (fresh unloaded core `no_world`, fake
##     missing bridge method, `seed_mismatch`/query errors, unavailable both
##     sides), with distinct reasons surfaced in state/HUD/a11y;
##   - empty/closed no-land-value legend reason and bounded <=120-character
##     polite a11y description;
##   - EN/DE labels and buttons, pseudo-expansion a11y bounds, photo-mode
##     hide/restore, Reduced-motion static refresh, and unchanged placement,
##     road, construction, economy, population, services, utilities,
##     settlement, traffic, and land-value checksums plus save bytes.
##
## Run with `--headless`; prints exactly:
##   LAND_VALUE_HEATMAP status=ok checks=<n> ramp=1 legend=1 empty=1 outlier=1 pad=1 readonly=1 i18n=1 cells=1 cache=1 fallback=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const LandValueHeatmap = preload("res://land_value_heatmap.gd")
const MenuSettings = preload("res://menu_settings.gd")
const Design = preload("res://ui_theme.gd")

const SEED := 2026
const A11Y_LIMIT := 120
const NEW_KEYS := [
	"base.ui.heatmap.metric.land_value",
	"base.ui.heatmap.status_land_value",
	"base.ui.heatmap.status_land_value_cells",
	"base.ui.heatmap.land_value_fallback",
	"base.ui.heatmap.land_value_legend",
	"base.ui.heatmap.land_value_counts",
	"base.ui.heatmap.land_value_range",
	"base.ui.heatmap.land_value_no_values",
	"base.ui.heatmap.land_value_skipped",
	"base.ui.heatmap.button",
	"base.ui.heatmap.button_active",
	"base.ui.heatmap.button_a11y",
	"base.ui.heatmap.button_desc",
	"base.ui.heatmap.metric_button_a11y",
	"base.ui.heatmap.metric_button_desc",
]

const GOOD_NAME := "Good Hamlet"
const BAD_NAME := "Bad Hollow"
const GOOD_HOME := Vector2(169.0, 125.0)
const GOOD_WORK_A := Vector2(32.0, 100.0)
const GOOD_WORK_B := Vector2(32.0, 140.0)
const BAD_HOME := Vector2(509.0, 125.0)
const BAD_WORK := Vector2(519.0, 139.0)
const PARK_X_MIN := 39
const PARK_X_MAX := 45
const PARK_Z_MIN := 29
const PARK_Z_MAX := 33


## Minimal read-only bridge double for fallback/error paths. It never touches
## the live world store; the smoke swaps it onto `_world.core` only for the
## duration of one refresh and restores the real core afterwards.
class FakeCore extends RefCounted:
	var cell_reply: Dictionary = {}
	var state_reply: Dictionary = {}
	var placements_reply: Dictionary = {}

	func land_value_state() -> Dictionary:
		return state_reply.duplicate(true)

	func world_placements() -> Dictionary:
		return placements_reply.duplicate(true)

	func land_value_cell(_seed: int, cell_x: float, cell_z: float) -> Dictionary:
		var reply := cell_reply.duplicate(true)
		if bool(reply.get("available", false)) and not reply.has("cell_x"):
			reply["cell_x"] = int(cell_x)
			reply["cell_z"] = int(cell_z)
		return reply

	func terrain_delta_checksum() -> String:
		return "fake-terrain"

	func world_placement_checksum() -> String:
		return "fake-placements"

	func road_checksum() -> String:
		return "fake-roads"

	func construction_checksum() -> String:
		return "fake-construction"

	func services_checksum() -> String:
		return "fake-services"

	func utilities_checksum() -> String:
		return "fake-utilities"

	func zone_state(_seed: int) -> Dictionary:
		return {"checksum": "fake-zones"}

	func world_height_at(_seed: int, _x: float, _z: float) -> float:
		return 0.0


## Same double without `land_value_cell`, proving the missing-method fallback.
class FakeNoCellCore extends RefCounted:
	var state_reply: Dictionary = {}
	var placements_reply: Dictionary = {}

	func land_value_state() -> Dictionary:
		return state_reply.duplicate(true)

	func world_placements() -> Dictionary:
		return placements_reply.duplicate(true)

	func terrain_delta_checksum() -> String:
		return "fake-terrain"

	func world_placement_checksum() -> String:
		return "fake-placements"

	func road_checksum() -> String:
		return "fake-roads"

	func construction_checksum() -> String:
		return "fake-construction"

	func services_checksum() -> String:
		return "fake-services"

	func utilities_checksum() -> String:
		return "fake-utilities"

	func zone_state(_seed: int) -> Dictionary:
		return {"checksum": "fake-zones"}

	func world_height_at(_seed: int, _x: float, _z: float) -> float:
		return 0.0


var _checks := 0
var _failures: PackedStringArray = []
var _world


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _status() -> String:
	return str(_world.status_label.text)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_window().size = Vector2i(1920, 1080)
	await get_tree().process_frame
	await _run()
	_report()


func _run() -> void:
	_test_pure_projection()
	_test_pure_cells()

	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	await get_tree().process_frame
	if not _check(_world != null and _world.has_method("_refresh_heatmap"), "setup.world"):
		return
	if not _check(_world.core != null, "setup.core"):
		return
	_world.set_process(false)
	_world.time_paused = true
	_world._autosave_allowed = false
	_world._autosave_enabled = false
	_world.i18n.set_locale("en")
	_world._ensure_focus_owner()
	_world.status_label.text = ""
	if not _check(_world.heatmap_root != null, "setup.root"):
		return
	if not _check(_world.heatmap_a11y != null, "setup.a11y"):
		return
	_check(_world.heatmap_a11y.accessibility_live == 1, "setup.a11y_live")
	if not _check(
		_world.heatmap_button != null and _world.heatmap_metric_button != null,
		"setup.buttons"
	):
		return
	_check(not _world.heatmap_visible, "setup.off_start")
	_check(_world.heatmap_root.get_child_count() == 0, "setup.root_empty")
	_check(not _world.heatmap_metric_button.visible, "setup.metric_button_hidden")
	_check(
		_world.heatmap_button.focus_mode == Control.FOCUS_ALL
			and _world.heatmap_button.mouse_filter == Control.MOUSE_FILTER_STOP
			and _world.heatmap_metric_button.focus_mode == Control.FOCUS_ALL
			and _world.heatmap_metric_button.mouse_filter == Control.MOUSE_FILTER_STOP,
		"setup.button_input"
	)
	_check(_world.HEATMAP_METRICS.has("land_value"), "setup.cycle_contains_land_value")
	_test_ramp()

	# --- empty / no-land-value world ---------------------------------------
	_world._smoke_press_key(KEY_F7)
	_check(_world.heatmap_visible, "empty.f7_open")
	_check(_world.heatmap_metric == "population", "empty.opens_population")
	_check(_world._cycle_heatmap_metric() == "jobs", "empty.cycle_jobs")
	_check(_world._cycle_heatmap_metric() == "happiness", "empty.cycle_happiness")
	_check(_world._cycle_heatmap_metric() == "congestion", "empty.cycle_congestion")
	_check(_world._cycle_heatmap_metric() == "road_access", "empty.cycle_road_access")
	_check(_world._cycle_heatmap_metric() == "land_value", "empty.cycle_land_value")
	var empty_state: Dictionary = _world.land_value_heatmap_state()
	_check(bool(empty_state.get("ok", false)), "empty.ok")
	_check(str(empty_state.get("state", "")) == "closed", "empty.closed")
	_check(not bool(empty_state.get("available", true)), "empty.unavailable")
	_check(int(empty_state.get("count", -1)) == 0, "empty.count")
	_check(int(empty_state.get("total", -1)) == 0, "empty.total")
	_check(_world.heatmap_error == "", "empty.no_error")
	_check(_world.heatmap_cells == 0, "empty.no_markers")
	_check(_world.heatmap_colors.is_empty(), "empty.no_colors")
	_check(
		_status().contains(_world.i18n.t("base.ui.heatmap.status_land_value", {
			"state": _world.i18n.t("base.ui.heatmap.on"),
			"buildings": _world.i18n.format_int(0),
			"range": _world.i18n.NOT_AVAILABLE,
		})),
		"empty.status_line"
	)
	_check(
		_status().contains(_world.i18n.t("base.ui.heatmap.metric.land_value")),
		"empty.metric_name"
	)
	_check(
		_status().contains(_world.i18n.t("base.ui.heatmap.land_value_no_values")),
		"empty.reason"
	)
	_check(
		not _status().contains(_world.i18n.t("base.ui.heatmap.unavailable")),
		"empty.not_unavailable"
	)
	_check(not _status().contains("!base.ui."), "empty.no_raw_key")
	_check(
		_world.heatmap_a11y.visible
			and _world.heatmap_a11y.accessibility_live == 1
			and _world.heatmap_a11y.accessibility_description.length() <= A11Y_LIMIT
			and _world.heatmap_a11y.text.length() <= A11Y_LIMIT
			and _world.heatmap_a11y.accessibility_description.contains(
				_world.i18n.t("base.ui.heatmap.metric.land_value")
			)
			and _world.heatmap_a11y.accessibility_description.contains(
				_world.i18n.t("base.ui.heatmap.land_value_no_values")
			),
		"empty.a11y"
	)
	# Unloaded world: the real bridge per-cell query returns available=false /
	# no_world, so the F7 layer falls back honestly to the closed cached
	# projection and names the reason instead of inventing cell values.
	_check(str(empty_state.get("source", "")) == "land_value_state", "empty.fallback_source")
	_check(bool(empty_state.get("fallback", false)), "empty.fallback")
	_check(str(empty_state.get("fallback_reason", "")) == "no_world", "empty.fallback_reason")
	_check(str(empty_state.get("per_cell_reason", "")) == "no_world", "empty.per_cell_reason")
	_check(not bool(empty_state.get("per_cell_available", true)), "empty.per_cell_unavailable")
	_check(int(empty_state.get("query_count", -1)) == 1, "empty.fallback_query_count")
	_check(str(empty_state.get("cells_checksum", "x")) == "", "empty.cells_checksum")
	_check(
		_world.land_value_cell_queries >= 1 and _world.land_value_cell_fallbacks >= 1,
		"empty.fallback_counters"
	)
	_check(
		_status().contains(_world.i18n.t("base.ui.heatmap.land_value_fallback", {
			"code": "no_world",
		})),
		"empty.fallback_hud"
	)
	_check(
		_world.heatmap_a11y.accessibility_description.contains("no_world")
			and _world.heatmap_a11y.accessibility_description.length() <= A11Y_LIMIT,
		"empty.fallback_a11y"
	)
	var empty_cached := func() -> void:
		var before_queries: int = _world.land_value_cell_queries
		var before_hits: int = _world.land_value_cell_cache_hits
		_world._refresh_heatmap()
		var cached_state: Dictionary = _world.land_value_heatmap_state()
		_check(
			bool(cached_state.get("cache_hit", false))
				and _world.land_value_cell_queries == before_queries
				and _world.land_value_cell_cache_hits == before_hits + 1
				and int(cached_state.get("query_count", -1)) == 0,
			"empty.cache_reuse"
		)
	empty_cached.call()

	# Keyboard Esc closes without opening the pause overlay; F7 reopens on the
	# selected metric; plain B closes the overlay without cycling the starter.
	_world._smoke_press_key(KEY_ESCAPE)
	_check(not _world.heatmap_visible, "empty.esc_close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "empty.esc_no_pause")
	_check(_world._focus_owner_ok(), "empty.esc_focus")
	_check(_world.heatmap_root.get_child_count() == 0, "empty.esc_clears_pool")
	_check(_world.heatmap_metric == "land_value", "empty.esc_keeps_metric")
	_world._smoke_press_key(KEY_F7)
	_check(_world.heatmap_visible and _world.heatmap_metric == "land_value", "empty.f7_reopen_keeps")
	var starter_before: int = _world.starter_index
	_world._smoke_press_key(KEY_B)
	_check(not _world.heatmap_visible, "empty.b_close")
	_check(_world.starter_index == starter_before, "empty.b_no_starter_cycle")
	_check(_world._focus_owner_ok(), "empty.b_focus")

	# Mouse/focus buttons mirror the same toggle and metric cycle.
	_world.heatmap_button.pressed.emit()
	_check(_world.heatmap_visible and _world.heatmap_metric == "land_value", "mouse.button_open")
	_check(_world.heatmap_metric_button.visible, "mouse.metric_button_visible")
	_check(
		Design.button_label(_world.heatmap_button) == _world.i18n.t("base.ui.heatmap.button_active"),
		"mouse.button_active_text"
	)
	_world.heatmap_metric_button.pressed.emit()
	_check(_world.heatmap_metric == "population", "mouse.metric_cycle")
	_check(
		Design.button_label(_world.heatmap_metric_button) == _world.i18n.t("base.ui.heatmap.metric.population"),
		"mouse.metric_button_text"
	)
	_world.heatmap_button.pressed.emit()
	_check(not _world.heatmap_visible, "mouse.button_close")
	_check(not _world.heatmap_metric_button.visible, "mouse.metric_button_hidden")
	_check(_world.heatmap_metric == "population", "mouse.hidden_keeps_metric")
	_check(not _world.heatmap_visible, "empty.closed_before_fixture")

	# --- real populated fixture ---------------------------------------------
	if not _ensure_fixture():
		return
	_check(_world._refresh_land_value_state(true).size() > 0, "fixture.seed_state")
	var seeded: Dictionary = _world.core.land_value_state()
	_check(bool(seeded.get("open", false)) and int(seeded.get("count", 0)) == 5, "fixture.land_open")
	var baseline := _checksums()
	_check(str(baseline.get("land_value", "")) != "0000000000000000", "baseline.land_checksum")
	_check(str(baseline.get("placements", "")) != "", "baseline.placement_checksum")
	var save_base := OS.get_user_data_dir().path_join("world_land_value_heatmap_smoke")
	DirAccess.make_dir_recursive_absolute(save_base)
	var save_before_path := save_base.path_join("before.json")
	var save_before: Dictionary = _world.core.world_save(save_before_path)
	_check(bool(save_before.get("ok", false)), "baseline.save_before")
	var baseline_save_bytes := FileAccess.get_file_as_string(save_before_path)

	if not _check(_show_metric("land_value"), "populated.show_land_value"):
		return
	# `_show_metric` refreshes once more after selecting the metric (a cache
	# hit); force a fresh sample so the populated contract checks the primary
	# query path and its counters.
	_world._invalidate_land_value_cell_cache()
	_world._refresh_heatmap()
	_world._update_hud()
	var state: Dictionary = _world.land_value_heatmap_state()
	var expected_sample_count: int = LandValueHeatmap.CELL_SAMPLE_CAP
	_check(expected_sample_count == 256, "cells.sample_cap_constant")
	_check(str(state.get("metric", "")) == "land_value", "populated.metric")
	_check(str(state.get("source", "")) == "land_value_cell", "populated.source")
	_check(not bool(state.get("fallback", true)), "populated.not_fallback")
	_check(str(state.get("fallback_reason", "x")) == "", "populated.no_fallback_reason")
	_check(bool(state.get("per_cell_available", false)), "populated.per_cell_available")
	_check(str(state.get("per_cell_reason", "x")) == "", "populated.per_cell_reason")
	_check(not bool(state.get("cache_hit", true)), "populated.fresh_query")
	_check(bool(state.get("ok", false)) and bool(state.get("available", false)), "populated.available")
	_check(str(state.get("state", "")) == "ok", "populated.state")
	_check(int(state.get("sampled", 0)) == expected_sample_count, "populated.sampled")
	_check(int(state.get("deduped", -1)) == 0, "populated.deduped")
	_check(int(state.get("query_count", 0)) == expected_sample_count, "populated.query_count")
	_check(int(state.get("total", 0)) == expected_sample_count, "populated.total")
	_check(int(state.get("count", 0)) == expected_sample_count, "populated.count")
	_check(int(state.get("skipped", -1)) == 0, "populated.skipped")
	_check(int(state.get("missing", -1)) == 0, "populated.missing")
	_check(int(state.get("unpaired", -1)) == 0, "populated.unpaired")
	_check(int(state.get("truncated", -1)) == 0, "populated.truncated")
	_check(int(state.get("clamped", -1)) == 0, "populated.clamped")
	_check(
		int(state.get("low", 0)) + int(state.get("fair", 0)) + int(state.get("high", 0))
			== expected_sample_count,
		"populated.bucket_sum"
	)
	_check(
		int(state.get("high", 0)) >= 1
			and int(state.get("low", 0)) >= 1
			and int(state.get("fair", 0)) >= 1,
		"populated.low_high"
	)
	_check(is_equal_approx(float(state.get("scale_min", -1.0)), 0.0), "populated.scale_min")
	_check(is_equal_approx(float(state.get("scale_max", -1.0)), 3.0), "populated.scale_max")
	_check(is_equal_approx(float(state.get("low_below", -1.0)), 0.85), "populated.low_below")
	_check(is_equal_approx(float(state.get("high_from", -1.0)), 1.25), "populated.high_from")
	_check(
		float(state.get("range_min", -1.0)) > -0.001
			and float(state.get("range_min", 99.0)) < 0.85
			and float(state.get("range_max", -1.0)) > 1.25
			and float(state.get("range_max", 99.0)) <= 3.0
			and not bool(state.get("zero_range", true)),
		"populated.range"
	)
	_check(
		str(state.get("land_checksum", "")) == str(seeded.get("checksum", "")),
		"populated.land_checksum"
	)
	_check(
		str(state.get("checksum", "")).length() == 16
			and str(state.get("checksum", "")) == str(state.get("cells_checksum", "x")),
		"populated.cells_checksum_shape"
	)
	var markers: Array = state.get("markers", [])
	_check(markers.size() == expected_sample_count, "populated.markers")
	_check(_world.heatmap_cells == expected_sample_count, "populated.cells")
	_check(_world.heatmap_colors.size() == expected_sample_count, "populated.colors")
	_check(is_equal_approx(_world.heatmap_peak, float(state.get("range_max", -1.0))), "populated.peak")
	_check(
		_world.heatmap_multimesh != null
			and _world.heatmap_multimesh.visible_instance_count == expected_sample_count
			and _world.heatmap_multimesh.instance_count <= _world.HEATMAP_MAX_CELLS
			and _world.heatmap_multimesh.use_colors
			and _world.heatmap_root.get_child_count() == 1
			and _world.road_access_road_instance == null
			and _world.heatmap_mesh != null
			and is_equal_approx(_world.heatmap_mesh.size.x, _world.LAND_VALUE_CELL_MARKER_M)
			and is_equal_approx(_world.heatmap_mesh.size.z, _world.LAND_VALUE_CELL_MARKER_M),
		"populated.pool"
	)
	# Deterministic row-major whole-metre grid (z then x), unique coords, and
	# every marker matches a direct read-only bridge query at its own cell.
	var center_xz: Vector2 = _world._heatmap_center_xz()
	var expected_coords: Array[Vector2i] = LandValueHeatmap.sample_cells(center_xz.x, center_xz.y)
	_check(expected_coords.size() == expected_sample_count, "populated.expected_coords")
	var expected_coord_set := {}
	for coord in expected_coords:
		expected_coord_set[coord] = true
	_check(expected_coord_set.size() == expected_sample_count, "populated.coords_unique")
	var markers_ok := true
	var markers_match_direct := true
	var markers_color_exact := true
	var order_ok := markers.size() == expected_coords.size()
	var seen_cells := {}
	var marker_checksum_rows: Array = []
	for index in markers.size():
		if not (markers[index] is Dictionary):
			markers_ok = false
			continue
		var item: Dictionary = markers[index]
		var cell_x := int(item.get("cell_x", -99999999))
		var cell_z := int(item.get("cell_z", -99999999))
		var cell_key := Vector2i(cell_x, cell_z)
		if order_ok and index < expected_coords.size():
			order_ok = expected_coords[index] == cell_key
		seen_cells[cell_key] = true
		var x := float(item.get("x", NAN))
		var z := float(item.get("z", NAN))
		var y := float(item.get("y", NAN))
		var value := float(item.get("value", NAN))
		var clamped_value := float(item.get("clamped_value", NAN))
		var normalized := float(item.get("normalized", NAN))
		var bucket := str(item.get("bucket", ""))
		markers_ok = markers_ok and str(item.get("kind", "")) == "cell"
		markers_ok = markers_ok and is_equal_approx(x, float(cell_x))
		markers_ok = markers_ok and is_equal_approx(z, float(cell_z))
		markers_ok = markers_ok and is_finite(y)
		markers_ok = markers_ok and is_finite(value) and is_finite(normalized)
		markers_ok = markers_ok and is_equal_approx(
			clamped_value, clampf(value, 0.0, 3.0)
		)
		markers_ok = markers_ok and is_equal_approx(normalized, LandValueHeatmap.normalize(value))
		markers_ok = markers_ok and bucket == LandValueHeatmap.bucket_for(value)
		markers_ok = markers_ok and bucket in ["low", "fair", "high"]
		var expected_color: Color = _world._heatmap_color(normalized)
		markers_color_exact = markers_color_exact \
			and index < _world.heatmap_colors.size() \
			and _world.heatmap_colors[index] == expected_color
		var direct: Dictionary = _world.core.land_value_cell(SEED, float(cell_x), float(cell_z))
		markers_match_direct = markers_match_direct \
			and bool(direct.get("ok", false)) \
			and bool(direct.get("available", false)) \
			and int(direct.get("cell_x", -99999999)) == cell_x \
			and int(direct.get("cell_z", -99999999)) == cell_z \
			and LandValueHeatmap.is_finite_number(direct.get("score", null)) \
			and is_equal_approx(float(direct.get("score", NAN)), value) \
			and is_equal_approx(float(direct.get("value", NAN)), value) \
			and int(item.get("placement_id", -999)) == int(direct.get("placement_id", -998)) \
			and str(item.get("checksum", "")) == str(direct.get("checksum", "x"))
		marker_checksum_rows.append({
			"cell_x": cell_x,
			"cell_z": cell_z,
			"checksum": str(item.get("checksum", "")),
		})
	_check(markers_ok and seen_cells.size() == expected_sample_count, "populated.markers_valid")
	_check(order_ok, "populated.markers_order")
	_check(markers_match_direct, "populated.markers_direct_parity")
	_check(markers_color_exact, "populated.colors_exact")
	_check(
		LandValueHeatmap.cell_results_checksum(marker_checksum_rows)
			== str(state.get("cells_checksum", "")),
		"populated.checksum_aggregate"
	)
	var counter_before_cache: Dictionary = _world.land_value_heatmap_counters()
	var colors_before_cache: Array[Color] = _world.heatmap_colors.duplicate()
	_world._refresh_heatmap()
	_world._update_hud()
	var cached_state: Dictionary = _world.land_value_heatmap_state()
	var counter_after_cache: Dictionary = _world.land_value_heatmap_counters()
	_check(
		bool(cached_state.get("cache_hit", false))
			and int(cached_state.get("query_count", -1)) == 0
			and str(cached_state.get("source", "")) == "land_value_cell"
			and int(cached_state.get("count", -1)) == expected_sample_count
			and str(cached_state.get("checksum", "")) == str(state.get("checksum", ""))
			and int(counter_after_cache.get("queries", -1))
				== int(counter_before_cache.get("queries", -2))
			and int(counter_after_cache.get("cache_hits", -1))
				== int(counter_before_cache.get("cache_hits", -2)) + 1
			and _world.heatmap_colors == colors_before_cache
			and _world.heatmap_cells == expected_sample_count,
		"populated.cache_reuse"
	)
	# Cadence refresh invalidates the per-cell cache (simulated timer hook).
	var counter_before_cadence: Dictionary = _world.land_value_heatmap_counters()
	_world._heatmap_cadence_refresh()
	_world._update_hud()
	var cadence_state: Dictionary = _world.land_value_heatmap_state()
	var counter_after_cadence: Dictionary = _world.land_value_heatmap_counters()
	_check(
		not bool(cadence_state.get("cache_hit", true))
			and int(cadence_state.get("query_count", -1)) == expected_sample_count
			and int(counter_after_cadence.get("queries", -1))
				== int(counter_before_cadence.get("queries", -2)) + expected_sample_count
			and int(counter_after_cadence.get("cache_hits", -1))
				== int(counter_before_cadence.get("cache_hits", -2))
			and str(cadence_state.get("checksum", "")) == str(state.get("checksum", "")),
		"populated.cadence_invalidates"
	)
	# Explicit settlement selection changes the F7 centre and must re-query;
	# clearing restores the original sampled grid and aggregate checksum.
	var bad_settlement_id := -1
	for item in _world.core.settlements().get("settlements", []):
		if item is Dictionary and str((item as Dictionary).get("name", "")) == BAD_NAME:
			bad_settlement_id = int((item as Dictionary).get("id", -1))
	_check(bad_settlement_id >= 0, "populated.bad_settlement_id")
	var counter_before_center: Dictionary = _world.land_value_heatmap_counters()
	_check(_world._select_settlement(bad_settlement_id), "populated.select_bad")
	var center_state: Dictionary = _world.land_value_heatmap_state()
	var counter_after_center: Dictionary = _world.land_value_heatmap_counters()
	_check(
		is_equal_approx(_world._heatmap_center_xz().x, BAD_HOME.x)
			and is_equal_approx(_world._heatmap_center_xz().y, BAD_HOME.y),
		"populated.center_moved"
	)
	_check(
		not bool(center_state.get("cache_hit", true))
			and int(center_state.get("query_count", -1)) == expected_sample_count
			and int(counter_after_center.get("queries", -1))
				== int(counter_before_center.get("queries", -2)) + expected_sample_count
			and int(center_state.get("count", -1)) == expected_sample_count,
		"populated.center_invalidates"
	)
	var moved_markers: Array = center_state.get("markers", [])
	var expected_moved := LandValueHeatmap.sample_cells(BAD_HOME.x, BAD_HOME.y)
	_check(
		moved_markers.size() == expected_sample_count
			and int((moved_markers[0] as Dictionary).get("cell_x", -99999999))
				== expected_moved[0].x
			and int((moved_markers[0] as Dictionary).get("cell_z", -99999999))
				== expected_moved[0].y,
		"populated.center_grid_moved"
	)
	_check(_world._select_settlement(-1), "populated.clear_settlement")
	var restored_state: Dictionary = _world.land_value_heatmap_state()
	var counter_after_restore: Dictionary = _world.land_value_heatmap_counters()
	_check(
		is_equal_approx(_world._heatmap_center_xz().x, center_xz.x)
			and is_equal_approx(_world._heatmap_center_xz().y, center_xz.y)
			and bool(restored_state.get("ok", false))
			and str(restored_state.get("source", "")) == "land_value_cell"
			and int(restored_state.get("count", -1)) == expected_sample_count
			and str(restored_state.get("checksum", "")) == str(state.get("checksum", ""))
			and int(counter_after_restore.get("queries", -1))
				== int(counter_after_center.get("queries", -2)) + expected_sample_count,
		"populated.center_restore"
	)
	# Re-render the restored primary state for the following HUD/legend checks.
	_world._update_hud()

	# Legend / range / counts / localized labels.
	var en_legend_ok := true
	en_legend_ok = _check(
		_status().contains(_world.i18n.t("base.ui.heatmap.land_value_legend", {
			"lo": _world.i18n.format_float(0.85, 2),
			"hi": _world.i18n.format_float(1.25, 2),
		})),
		"legend.thresholds"
	) and en_legend_ok
	en_legend_ok = _check(
		_status().contains(_world.i18n.t("base.ui.heatmap.land_value_counts", {
			"low": _world.i18n.format_int(int(state.get("low", 0))),
			"fair": _world.i18n.format_int(int(state.get("fair", 0))),
			"high": _world.i18n.format_int(int(state.get("high", 0))),
			"total": _world.i18n.format_int(int(state.get("count", 0))),
		})),
		"legend.counts"
	) and en_legend_ok
	en_legend_ok = _check(
		_status().contains(_world.i18n.t("base.ui.heatmap.land_value_range", {
			"min": _world.i18n.format_float(float(state.get("range_min", 0.0)), 2),
			"max": _world.i18n.format_float(float(state.get("range_max", 0.0)), 2),
			"clamped": _world.i18n.format_int(int(state.get("clamped", 0))),
		})),
		"legend.range"
	) and en_legend_ok
	en_legend_ok = _check(
		_status().contains(_world.i18n.t("base.ui.heatmap.metric_line", {
			"metric": _world.i18n.t("base.ui.heatmap.metric.land_value"),
			"peak": _world.i18n.format_float(float(state.get("range_max", 0.0)), 2),
		})),
		"legend.metric_line"
	) and en_legend_ok
	en_legend_ok = _check(not _status().contains("!base.ui."), "legend.no_raw_key") and en_legend_ok
	en_legend_ok = _check(
		_status().contains(_world.i18n.t("base.ui.heatmap.status_land_value_cells", {
			"state": _world.i18n.t("base.ui.heatmap.on"),
			"cells": _world.i18n.format_int(expected_sample_count),
			"range": "%s–%s" % [
				_world.i18n.format_float(float(state.get("range_min", 0.0)), 2),
				_world.i18n.format_float(float(state.get("range_max", 0.0)), 2),
			],
		})),
		"legend.status_line"
	) and en_legend_ok
	en_legend_ok = _check(
		not _status().contains(_world.i18n.t("base.ui.heatmap.land_value_fallback", {
			"code": "no_world",
		})),
		"legend.no_fallback_line"
	) and en_legend_ok
	_check(en_legend_ok, "legend.en")
	_check(
		_world.heatmap_a11y.visible
			and _world.heatmap_a11y.accessibility_live == 1
			and _world.heatmap_a11y.accessibility_description.length() <= A11Y_LIMIT
			and _world.heatmap_a11y.text.length() <= A11Y_LIMIT
			and _world.heatmap_a11y.accessibility_description.contains(
				_world.i18n.t("base.ui.heatmap.metric.land_value")
			),
		"legend.a11y"
	)
	# Stable read-only snapshot + 150% safe layout primitives.
	var snapshot: Dictionary = _world.land_value_heatmap_snapshot()
	_check(bool(snapshot.get("visible", false)) and bool(snapshot.get("active", false)), "snapshot.flags")
	_check(str(snapshot.get("metric", "")) == "land_value", "snapshot.metric")
	_check(int(snapshot.get("cells", -1)) == expected_sample_count, "snapshot.cells")
	_check(
		(snapshot.get("colors", []) as Array).size() == expected_sample_count
			and str(snapshot.get("rebuild_key", "")).begins_with("land_value|")
			and str(snapshot.get("error", "x")) == ""
			and str((snapshot.get("state", {}) as Dictionary).get("source", ""))
				== "land_value_cell"
			and int(snapshot.get("cell_queries", -1)) == _world.land_value_cell_queries
			and int(snapshot.get("cell_cache_hits", -1)) == _world.land_value_cell_cache_hits
			and int(snapshot.get("cell_fallbacks", -1)) == _world.land_value_cell_fallbacks,
		"snapshot.fields"
	)
	_check(
		(snapshot.get("state", {}) as Dictionary).get("count", -1) == expected_sample_count
			and str(snapshot.get("button", "")) == _world.i18n.t("base.ui.heatmap.button_active")
			and str(snapshot.get("metric_button", "")) == _world.i18n.t("base.ui.heatmap.metric.land_value"),
		"snapshot.buttons"
	)
	_check(
		_world.status_label.autowrap_mode == TextServer.AUTOWRAP_WORD_SMART,
		"layout.hud_wraps"
	)
	var viewport_rect := Rect2(Vector2.ZERO, Vector2(1920.0, 1080.0))
	var heatmap_rect: Rect2 = _world.heatmap_button.get_global_rect()
	var metric_rect: Rect2 = _world.heatmap_metric_button.get_global_rect()
	_check(
		viewport_rect.encloses(heatmap_rect) and viewport_rect.encloses(metric_rect)
			and heatmap_rect.size.x > 0.0 and metric_rect.size.x > 0.0,
		"layout.buttons_on_screen"
	)
	_check(
		not heatmap_rect.intersects(_world.land_value_overlay_button.get_global_rect())
			and not heatmap_rect.intersects(_world.land_value_overlay_mode_button.get_global_rect())
			and not heatmap_rect.intersects(_world.bulldoze_button.get_global_rect())
			and not heatmap_rect.intersects(_world.time_controls.get_global_rect())
			and not metric_rect.intersects(_world.land_value_overlay_button.get_global_rect())
			and not metric_rect.intersects(_world.time_controls.get_global_rect()),
		"layout.buttons_no_overlap"
	)

	# --- F7 cycle / select / back -------------------------------------------
	_world._smoke_press_key(KEY_F7, true)
	_check(_world.heatmap_metric == "population", "cycle.key_wrap_population")
	for _index in range(5):
		_world._smoke_press_key(KEY_F7, true)
	_check(_world.heatmap_metric == "land_value", "cycle.key_returns_land_value")
	_check(_show_metric("land_value"), "cycle.select_land_value")
	_world._smoke_press_key(KEY_ESCAPE)
	_check(not _world.heatmap_visible, "back.esc_close")
	_check(_world.heatmap_metric == "land_value", "back.esc_keeps_metric")
	_check(_world.heatmap_root.get_child_count() == 0, "back.esc_frees_pool")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "back.esc_no_pause")
	_check(_world._focus_owner_ok(), "back.esc_focus")
	_world._smoke_press_key(KEY_F7)
	_check(_world.heatmap_visible and _world.heatmap_metric == "land_value", "back.f7_reopen")
	var starter_after: int = _world.starter_index
	_world._smoke_press_key(KEY_B)
	_check(not _world.heatmap_visible, "back.b_close")
	_check(_world.starter_index == starter_after, "back.b_no_starter")
	_world.heatmap_button.pressed.emit()
	_check(_world.heatmap_visible and _world.heatmap_metric == "land_value", "back.button_reopen")

	# --- pad controls: RB cycles, LB toggles, pad B closes -------------------
	_check(
		_world._heatmap_pad_tap(_world.HEATMAP_PAD_CYCLE)
			and _world.heatmap_metric == "population",
		"pad.rb_wrap_population"
	)
	for _index in range(5):
		_check(
			_world._heatmap_pad_tap(_world.HEATMAP_PAD_CYCLE),
			"pad.rb_step"
		)
	_check(_world.heatmap_metric == "land_value", "pad.rb_returns_land_value")
	_check(
		_world._heatmap_pad_tap(_world.HEATMAP_PAD_TOGGLE)
			and not _world.heatmap_visible,
		"pad.lb_off"
	)
	_check(_world.heatmap_metric == "land_value", "pad.lb_keeps_metric")
	_check(
		_world._heatmap_pad_tap(_world.HEATMAP_PAD_TOGGLE)
			and _world.heatmap_visible
			and _world.heatmap_cells == expected_sample_count,
		"pad.lb_on"
	)
	_check(_world._dispatch_gamepad("ui_cancel"), "pad.back_close")
	_check(not _world.heatmap_visible, "pad.back_closed")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "pad.back_no_pause")
	_check(_world._focus_owner_ok(), "pad.back_focus")
	_check(_world._heatmap_pad_tap(_world.HEATMAP_PAD_TOGGLE), "pad.lb_reopen")
	_check(_world.heatmap_visible and _world.heatmap_metric == "land_value", "pad.lb_reopen_state")

	# --- photo mode hides and restores; toggle/cycle/pad refused ------------
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(
		not _world.heatmap_root.visible
			and not _world.heatmap_a11y.visible
			and not _world.heatmap_button.visible
			and not _world.heatmap_metric_button.visible,
		"photo.hidden"
	)
	_check(_world._toggle_heatmap() == _world.heatmap_visible, "photo.toggle_refused")
	_check(_world.heatmap_visible and _world.heatmap_metric == "land_value", "photo.state_kept")
	_check(_world._cycle_heatmap_metric() == "land_value", "photo.cycle_refused")
	_check(not _world._heatmap_pad_tap(_world.HEATMAP_PAD_TOGGLE), "photo.pad_refused")
	_check(_world._exit_photo_mode(), "photo.exit")
	_check(
		_world.heatmap_root.visible
			and _world.heatmap_a11y.visible
			and _world.heatmap_button.visible
			and _world.heatmap_metric_button.visible
			and _world.heatmap_cells == expected_sample_count
			and _world.heatmap_colors.size() == expected_sample_count,
		"photo.restored"
	)

	# --- Reduced motion: static layer, no animation branch -------------------
	var reduced_before: bool = MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	var colors_before: Array[Color] = _world.heatmap_colors.duplicate()
	_world._refresh_heatmap()
	_world._update_hud()
	_check(
		_world.heatmap_cells == expected_sample_count
			and _world.heatmap_colors == colors_before
			and _world.heatmap_root.get_child_count() == 1,
		"reduced.static"
	)
	_check(not _world._toggle_heatmap(), "reduced.close_instant")
	_check(
		_world._toggle_heatmap()
			and _world.heatmap_visible
			and _world.heatmap_cells == expected_sample_count
			and _world.heatmap_colors == colors_before,
		"reduced.open_instant"
	)
	MenuSettings.apply_reduced_motion(reduced_before)

	# --- EN/DE buttons/labels and bounded pseudo a11y ------------------------
	var i18n_ok := true
	_world.i18n.set_locale("en")
	_world._update_hud()
	var en_status := _status()
	var en_a11y: String = _world.heatmap_a11y.accessibility_description
	var en_button: String = Design.button_label(_world.heatmap_button)
	var en_button_desc: String = _world.heatmap_button.accessibility_description
	var en_metric_button: String = Design.button_label(_world.heatmap_metric_button)
	var en_metric_a11y: String = _world.heatmap_metric_button.accessibility_name
	var en_metric_desc: String = _world.heatmap_metric_button.accessibility_description
	_world.i18n.set_locale("de")
	_world._update_hud()
	var de_status := _status()
	i18n_ok = _check(de_status != en_status, "i18n.de_status_differs") and i18n_ok
	i18n_ok = _check(de_status.contains("Grundstückswert"), "i18n.de_metric") and i18n_ok
	i18n_ok = _check(de_status.contains("Niedrig") and de_status.contains("Mittel") and de_status.contains("Hoch"), "i18n.de_buckets") and i18n_ok
	i18n_ok = _check(de_status.contains("Skala 0–3") and de_status.contains("Spanne"), "i18n.de_legend_range") and i18n_ok
	i18n_ok = _check(not de_status.contains("!base.ui."), "i18n.de_no_raw_key") and i18n_ok
	i18n_ok = _check(
		_world.heatmap_a11y.visible
			and _world.heatmap_a11y.accessibility_description.length() <= A11Y_LIMIT
			and _world.heatmap_a11y.accessibility_description.contains("Grundstückswert")
			and not _world.heatmap_a11y.accessibility_description.contains("!base.ui."),
		"i18n.de_a11y"
	) and i18n_ok
	i18n_ok = _check(
		Design.button_label(_world.heatmap_button) == "Heatmap AN"
			and Design.button_label(_world.heatmap_button) != en_button
			and Design.button_label(_world.heatmap_metric_button) == "Grundstückswert"
			and Design.button_label(_world.heatmap_metric_button) != en_metric_button
			and _world.heatmap_metric_button.accessibility_name.contains("Heatmap-Kennzahl")
			and _world.heatmap_metric_button.accessibility_name != en_metric_a11y
			and _world.heatmap_button.accessibility_description != en_button_desc
			and _world.heatmap_metric_button.accessibility_description != en_metric_desc,
		"i18n.de_buttons"
	) and i18n_ok
	_world.i18n.set_locale("en")
	_world._update_hud()
	i18n_ok = _check(_status() == en_status, "i18n.en_status_restored") and i18n_ok
	i18n_ok = _check(
		_world.heatmap_a11y.accessibility_description == en_a11y
			and _world.heatmap_a11y.accessibility_description.length() <= A11Y_LIMIT,
		"i18n.en_a11y_restored"
	) and i18n_ok
	i18n_ok = _check(
		Design.button_label(_world.heatmap_button) == en_button
			and Design.button_label(_world.heatmap_metric_button) == en_metric_button,
		"i18n.en_buttons_restored"
	) and i18n_ok

	# Pseudo-expanded template budget for every new key, then live clipping.
	var pseudo_table := {}
	var pseudo_ok := true
	for key in NEW_KEYS:
		for locale in ["en", "de"]:
			var template := str(WorldI18n.TABLES[locale].get(key, ""))
			if template.is_empty() or _pseudo_len(template) > A11Y_LIMIT:
				pseudo_ok = false
		pseudo_table[key] = "«" + "Pseudo expanded land value heatmap text ".repeat(4) + "»"
	_check(pseudo_ok, "i18n.templates_pseudo_bound")
	_world.i18n.set_override_table(pseudo_table)
	_world._update_hud()
	_check(
		_world.heatmap_a11y.text.length() <= A11Y_LIMIT
			and _world.heatmap_a11y.accessibility_description.length() <= A11Y_LIMIT
			and _world.heatmap_a11y.accessibility_name.length() <= A11Y_LIMIT,
		"i18n.pseudo_a11y_bound"
	)
	_check(
		_world.heatmap_button.accessibility_name.length() <= A11Y_LIMIT
			and _world.heatmap_button.accessibility_description.length() <= A11Y_LIMIT
			and _world.heatmap_metric_button.accessibility_name.length() <= A11Y_LIMIT
			and _world.heatmap_metric_button.accessibility_description.length() <= A11Y_LIMIT,
		"i18n.pseudo_button_bound"
	)
	_world.i18n.set_override_table({})
	_world._update_hud()
	_check(_status() == en_status and _world.heatmap_a11y.accessibility_description == en_a11y, "i18n.pseudo_restore")

	# --- fallback paths: unloaded/error/missing method, never fabricated -----
	var live_core = _world.core
	var fallback_counters_before: Dictionary = _world.land_value_heatmap_counters()
	var fresh_core = TownsmithCore.new()
	_world.core = fresh_core
	_world._invalidate_land_value_cell_cache()
	_world._refresh_heatmap()
	_world._update_hud()
	var fresh_state: Dictionary = _world.land_value_heatmap_state()
	var fresh_counters: Dictionary = _world.land_value_heatmap_counters()
	_check(str(fresh_state.get("source", "")) == "land_value_state", "fallback.fresh.source")
	_check(bool(fresh_state.get("fallback", false)), "fallback.fresh.flag")
	_check(str(fresh_state.get("fallback_reason", "")) == "no_world", "fallback.fresh.reason")
	_check(str(fresh_state.get("per_cell_reason", "")) == "no_world", "fallback.fresh.per_cell_reason")
	_check(
		str(fresh_state.get("state", "")) == "closed"
			and not bool(fresh_state.get("available", true))
			and int(fresh_state.get("count", -1)) == 0
			and int(fresh_state.get("total", -1)) == 0
			and str(fresh_state.get("cells_checksum", "x")) == ""
			and str(fresh_state.get("land_checksum", "")) == "0000000000000000",
		"fallback.fresh.closed"
	)
	_check(
		_world.heatmap_cells == 0
			and _world.heatmap_error == ""
			and _world.heatmap_colors.is_empty()
			and int(fresh_state.get("query_count", -1)) == 1
			and int(fresh_state.get("sampled", -1)) == expected_sample_count
			and int(fresh_counters.get("queries", -1))
				== int(fallback_counters_before.get("queries", -2)) + 1
			and int(fresh_counters.get("fallbacks", -1))
				== int(fallback_counters_before.get("fallbacks", -2)) + 1,
		"fallback.fresh.render"
	)
	_check(
		_status().contains(_world.i18n.t("base.ui.heatmap.land_value_no_values"))
			and _status().contains(_world.i18n.t("base.ui.heatmap.land_value_fallback", {
				"code": "no_world",
			}))
			and not _status().contains(_world.i18n.t("base.ui.heatmap.unavailable", {
				"code": "no_world",
			})),
		"fallback.fresh.hud"
	)
	_check(
		_world.heatmap_a11y.accessibility_description.contains("no_world")
			and _world.heatmap_a11y.accessibility_description.length() <= A11Y_LIMIT
			and _world.heatmap_a11y.accessibility_description.contains(
				_world.i18n.t("base.ui.heatmap.land_value_no_values")
			),
		"fallback.fresh.a11y"
	)

	var fake_core = FakeCore.new()
	fake_core.cell_reply = {"ok": false, "error_code": "seed_mismatch"}
	fake_core.state_reply = {
		"ok": true,
		"open": true,
		"checksum": "feedfacecafebeef",
		"placements": [
			{"placement_id": 7, "value": 1.5, "kind": "residential"},
		],
	}
	fake_core.placements_reply = {
		"placements": [
			{"id": 7, "center": PackedFloat32Array([10.0, 0.0, 20.0])},
		],
	}
	_world.core = fake_core
	_world._invalidate_land_value_cell_cache()
	_world._refresh_heatmap()
	var error_state: Dictionary = _world.land_value_heatmap_state()
	_check(
		str(error_state.get("source", "")) == "land_value_state"
			and bool(error_state.get("fallback", false))
			and str(error_state.get("fallback_reason", "")) == "seed_mismatch"
			and str(error_state.get("per_cell_reason", "")) == "seed_mismatch"
			and bool(error_state.get("ok", false))
			and bool(error_state.get("available", false))
			and str(error_state.get("state", "")) == "ok"
			and int(error_state.get("count", -1)) == 1
			and int(error_state.get("query_count", -1)) == 1
			and str(error_state.get("cells_checksum", "x")) == ""
			and str(error_state.get("land_checksum", "")) == "feedfacecafebeef"
			and str(error_state.get("checksum", "")) == "feedfacecafebeef",
		"fallback.error.state"
	)
	var error_markers: Array = error_state.get("markers", [])
	_check(
		error_markers.size() == 1
			and int((error_markers[0] as Dictionary).get("placement_id", -1)) == 7
			and is_equal_approx(float((error_markers[0] as Dictionary).get("value", -1.0)), 1.5)
			and _world.heatmap_cells == 1
			and _world.heatmap_error == ""
			and _world.heatmap_mesh != null
			and is_equal_approx(_world.heatmap_mesh.size.x, _world.LAND_VALUE_MARKER_M),
		"fallback.error.cached_projection"
	)
	var error_a11y: String = _world._land_value_a11y_text()
	_check(
		error_a11y.length() <= A11Y_LIMIT
			and error_a11y.contains("seed_mismatch")
			and error_a11y.contains(_world.i18n.t("base.ui.heatmap.land_value_fallback", {
				"code": "seed_mismatch",
			})),
		"fallback.error.a11y"
	)

	fake_core.cell_reply = {"ok": true, "available": false, "reason": "no_world"}
	_world._invalidate_land_value_cell_cache()
	_world._refresh_heatmap()
	var unavailable_state: Dictionary = _world.land_value_heatmap_state()
	_check(
		bool(unavailable_state.get("fallback", false))
			and str(unavailable_state.get("fallback_reason", "")) == "no_world"
			and bool(unavailable_state.get("available", false))
			and int(unavailable_state.get("count", -1)) == 1
			and _world.heatmap_cells == 1,
		"fallback.unavailable_cached_rows"
	)

	fake_core.cell_reply = {"ok": false, "error_code": "seed_mismatch"}
	fake_core.state_reply = {"ok": false, "error_code": "seed_mismatch"}
	fake_core.placements_reply = {"placements": []}
	_world._invalidate_land_value_cell_cache()
	_world._refresh_heatmap()
	var both_state: Dictionary = _world.land_value_heatmap_state()
	_check(
		not bool(both_state.get("ok", true))
			and str(both_state.get("state", "")) == "unavailable"
			and str(both_state.get("error_code", "")) == "seed_mismatch"
			and bool(both_state.get("fallback", false))
			and str(both_state.get("fallback_reason", "")) == "seed_mismatch"
			and int(both_state.get("count", -1)) == 0
			and _world.heatmap_error == "seed_mismatch"
			and _world.heatmap_cells == 0
			and _world.heatmap_multimesh != null
			and _world.heatmap_multimesh.visible_instance_count == 0,
		"fallback.both_unavailable"
	)
	var both_a11y: String = _world._land_value_a11y_text()
	_check(
		both_a11y.length() <= A11Y_LIMIT
			and both_a11y.contains(_world.i18n.t("base.ui.heatmap.unavailable", {
				"code": "seed_mismatch",
			})),
		"fallback.both_a11y"
	)

	var no_cell_core = FakeNoCellCore.new()
	no_cell_core.state_reply = {
		"ok": true,
		"open": true,
		"checksum": "0123456789abcdef",
		"placements": [
			{"placement_id": 9, "value": 0.5, "kind": "residential"},
		],
	}
	no_cell_core.placements_reply = {
		"placements": [
			{"id": 9, "center": PackedFloat32Array([30.0, 0.0, 40.0])},
		],
	}
	var no_cell_queries_before: int = _world.land_value_cell_queries
	var no_cell_fallbacks_before: int = _world.land_value_cell_fallbacks
	_world.core = no_cell_core
	_world._invalidate_land_value_cell_cache()
	_world._refresh_heatmap()
	var no_cell_state: Dictionary = _world.land_value_heatmap_state()
	_check(
		str(no_cell_state.get("source", "")) == "land_value_state"
			and bool(no_cell_state.get("fallback", false))
			and str(no_cell_state.get("fallback_reason", "")) == "method_missing"
			and int(no_cell_state.get("query_count", -1)) == 0
			and int(no_cell_state.get("count", -1)) == 1
			and _world.land_value_cell_queries == no_cell_queries_before
			and _world.land_value_cell_fallbacks == no_cell_fallbacks_before + 1
			and _world.heatmap_cells == 1,
		"fallback.method_missing"
	)
	_check(
		_world._land_value_a11y_text().contains("method_missing")
			and _world._land_value_a11y_text().length() <= A11Y_LIMIT,
		"fallback.method_missing_a11y"
	)

	_world.core = live_core
	_world._invalidate_land_value_cell_cache()
	_world._refresh_heatmap()
	_world._update_hud()
	var restored_primary: Dictionary = _world.land_value_heatmap_state()
	_check(
		str(restored_primary.get("source", "")) == "land_value_cell"
			and not bool(restored_primary.get("fallback", true))
			and int(restored_primary.get("count", -1)) == expected_sample_count
			and str(restored_primary.get("checksum", "")) == str(state.get("checksum", ""))
			and _world.heatmap_cells == expected_sample_count
			and _world.heatmap_error == "",
		"fallback.restore_primary"
	)

	# --- read-only final: every checksum and save bytes unchanged ------------
	_world._refresh_heatmap()
	_world._update_hud()
	var final_state: Dictionary = _world.land_value_heatmap_state()
	_check(
		_world.heatmap_cells == expected_sample_count
			and int(final_state.get("count", 0)) == expected_sample_count
			and str(final_state.get("source", "")) == "land_value_cell"
			and str(final_state.get("checksum", "")) == str(state.get("checksum", "")),
		"readonly.refresh_same_state"
	)
	var after := _checksums()
	var readonly_ok := _check(_checksums_equal(baseline, after), "readonly.checksums")
	readonly_ok = _check(
		str(_world.core.land_value_state().get("checksum", "")) == str(seeded.get("checksum", "")),
		"readonly.land_store_checksum"
	) and readonly_ok
	var save_after_path := save_base.path_join("after.json")
	var after_save: Dictionary = _world.core.world_save(save_after_path)
	readonly_ok = _check(bool(after_save.get("ok", false)), "readonly.save_after") and readonly_ok
	var after_save_bytes := FileAccess.get_file_as_string(save_after_path)
	readonly_ok = _check(after_save_bytes == baseline_save_bytes, "readonly.save_bytes") and readonly_ok
	_check(_checksums_equal(baseline, _checksums()), "readonly.final")
	_check(readonly_ok, "readonly.all")


func _test_pure_projection() -> void:
	# Fixed domain floor/ceiling and bucket thresholds.
	_check(is_equal_approx(LandValueHeatmap.SCALE_MIN, 0.0), "pure.scale_min")
	_check(is_equal_approx(LandValueHeatmap.SCALE_MAX, 3.0), "pure.scale_max")
	_check(is_equal_approx(LandValueHeatmap.LOW_BELOW, 0.85), "pure.low_below")
	_check(is_equal_approx(LandValueHeatmap.HIGH_FROM, 1.25), "pure.high_from")
	var pairs := [
		[0.0, "low"], [0.849, "low"], [0.85, "fair"], [1.0, "fair"],
		[1.249, "fair"], [1.25, "high"], [3.0, "high"],
		[-2.0, "low"], [9.0, "high"],
	]
	var buckets_ok := true
	for pair in pairs:
		buckets_ok = buckets_ok \
			and LandValueHeatmap.bucket_for(float(pair[0])) == str(pair[1])
	_check(buckets_ok, "pure.buckets")
	_check(not is_finite(LandValueHeatmap.normalize(NAN)), "pure.nan_normalize")
	_check(LandValueHeatmap.bucket_for(NAN) == "missing", "pure.nan_bucket")
	_check(is_equal_approx(LandValueHeatmap.normalize(0.0), 0.0), "pure.norm_floor")
	_check(is_equal_approx(LandValueHeatmap.normalize(3.0), 1.0), "pure.norm_ceiling")
	_check(is_equal_approx(LandValueHeatmap.normalize(1.5), 0.5), "pure.norm_mid")
	_check(is_equal_approx(LandValueHeatmap.normalize(-2.0), 0.0), "pure.norm_negative")
	_check(is_equal_approx(LandValueHeatmap.normalize(9.0), 1.0), "pure.norm_outlier")

	# Floor/ceiling/bucket fixture across all six boundary rows.
	var rows: Array = []
	var placements: Array = []
	var values := [0.0, 0.849, 0.85, 1.249, 1.25, 3.0]
	for index in values.size():
		var pid := index + 1
		rows.append({"placement_id": pid, "value": values[index], "kind": "residential"})
		placements.append({
			"id": pid,
			"center": PackedFloat32Array([float(index * 4), 0.0, float(index * 4)]),
		})
	var state := LandValueHeatmap.build(
		{"ok": true, "open": true, "checksum": "abc123", "placements": rows},
		{"placements": placements},
		1024
	)
	_check(bool(state.get("ok", false)) and bool(state.get("available", false)), "pure.ok")
	_check(str(state.get("state", "")) == "ok", "pure.state_ok")
	_check(int(state.get("total", 0)) == 6 and int(state.get("count", 0)) == 6, "pure.count")
	_check(int(state.get("low", 0)) == 2, "pure.low_count")
	_check(int(state.get("fair", 0)) == 2, "pure.fair_count")
	_check(int(state.get("high", 0)) == 2, "pure.high_count")
	_check(str(state.get("checksum", "")) == "abc123", "pure.checksum")
	_check(is_equal_approx(float(state.get("range_min", -1.0)), 0.0), "pure.range_min")
	_check(is_equal_approx(float(state.get("range_max", -1.0)), 3.0), "pure.range_max")
	_check(is_equal_approx(float(state.get("raw_min", -1.0)), 0.0), "pure.raw_min")
	_check(is_equal_approx(float(state.get("raw_max", -1.0)), 3.0), "pure.raw_max")
	_check(int(state.get("clamped", -1)) == 0 and not bool(state.get("zero_range", true)), "pure.no_clamp")

	# Outlier/negative/missing/non-finite/unpaired rows: clamp the finite
	# values for the ramp, count them honestly, skip missing without inventing a
	# value or coordinate.
	var bad_rows: Array = [
		{"placement_id": 1, "value": -2.0},
		{"placement_id": 2, "value": 9.0},
		{"placement_id": 3},
		{"placement_id": 4, "value": "oops"},
		{"placement_id": 5, "value": NAN},
		{"placement_id": 6, "value": 1.0},
		{"placement_id": 7, "value": 1.0},
		# Malformed coordinate row: no fabricated marker.
		{"placement_id": 8, "value": 2.0},
	]
	var bad_placements: Array = []
	for pid in [1, 2, 3, 4, 5, 6]:
		bad_placements.append({
			"id": pid,
			"center": PackedFloat32Array([float(pid), 0.0, float(pid)]),
		})
	bad_placements.append({"id": 8, "center": PackedFloat32Array([1.0, 0.0])})
	var bad_state := LandValueHeatmap.build(
		{"ok": true, "open": true, "checksum": "bad123", "placements": bad_rows},
		{"placements": bad_placements},
		1024
	)
	_check(str(bad_state.get("state", "")) == "ok", "outlier.state_ok")
	_check(int(bad_state.get("total", 0)) == 8, "outlier.total")
	_check(int(bad_state.get("count", 0)) == 3, "outlier.count")
	_check(int(bad_state.get("missing", 0)) == 3, "outlier.missing")
	_check(int(bad_state.get("unpaired", 0)) == 2, "outlier.unpaired")
	_check(int(bad_state.get("clamped", 0)) == 2, "outlier.clamped")
	_check(int(bad_state.get("negative", 0)) == 1, "outlier.negative")
	_check(int(bad_state.get("over", 0)) == 1, "outlier.over")
	_check(int(bad_state.get("skipped", 0)) == 5, "outlier.skipped")
	_check(int(bad_state.get("low", 0)) == 1 and int(bad_state.get("fair", 0)) == 1 and int(bad_state.get("high", 0)) == 1, "outlier.buckets")
	_check(is_equal_approx(float(bad_state.get("range_min", -1.0)), 0.0), "outlier.range_min")
	_check(is_equal_approx(float(bad_state.get("range_max", -1.0)), 3.0), "outlier.range_max")
	_check(is_equal_approx(float(bad_state.get("raw_min", 0.0)), -2.0), "outlier.raw_min")
	_check(is_equal_approx(float(bad_state.get("raw_max", 0.0)), 9.0), "outlier.raw_max")
	var bad_markers: Array = bad_state.get("markers", [])
	_check(bad_markers.size() == 3, "outlier.markers")
	var ids_ok := true
	var seen := {}
	for marker in bad_markers:
		if not (marker is Dictionary):
			ids_ok = false
			continue
		var item: Dictionary = marker
		var pid := int(item.get("placement_id", -1))
		seen[pid] = true
		ids_ok = ids_ok and pid in [1, 2, 6]
		ids_ok = ids_ok and is_finite(float(item.get("x", NAN))) and is_finite(float(item.get("z", NAN)))
		var value := float(item.get("value", NAN))
		var normalized := float(item.get("normalized", NAN))
		ids_ok = ids_ok and is_equal_approx(normalized, LandValueHeatmap.normalize(value))
		if pid == 1:
			ids_ok = ids_ok and is_equal_approx(normalized, 0.0)
		if pid == 2:
			ids_ok = ids_ok and is_equal_approx(normalized, 1.0)
	_check(ids_ok and not seen.has(3) and not seen.has(4) and not seen.has(5) and not seen.has(7) and not seen.has(8), "outlier.markers_valid")

	# Uniform (zero-range) values still normalise on the fixed domain.
	var zero_markers: Array = []
	zero_markers.append({
		"placement_id": 9,
		"value": 1.5,
	})
	var zero_state := LandValueHeatmap.build(
		{"ok": true, "open": true, "checksum": "zero123", "placements": zero_markers},
		{"placements": [{"id": 9, "center": PackedFloat32Array([9.0, 0.0, 9.0])}]},
		1024
	)
	var zero_ok := _check(str(zero_state.get("state", "")) == "ok", "outlier.zero_state")
	zero_ok = _check(bool(zero_state.get("zero_range", false)), "outlier.zero_range") and zero_ok
	zero_ok = _check(
		is_equal_approx(float(zero_state.get("range_min", -1.0)), 1.5)
			and is_equal_approx(float(zero_state.get("range_max", -1.0)), 1.5),
		"outlier.zero_range_values"
	) and zero_ok
	var zero_marker_list: Array = zero_state.get("markers", [])
	zero_ok = _check(zero_marker_list.size() == 1, "outlier.zero_marker_count") and zero_ok
	if zero_marker_list.size() == 1:
		var zero_marker: Dictionary = zero_marker_list[0]
		zero_ok = _check(
			is_equal_approx(float(zero_marker.get("normalized", -1.0)), 0.5),
			"outlier.zero_normalized"
		) and zero_ok
	_check(zero_ok, "outlier.zero_all")

	# Marker cap is deterministic and reported; no silent extra markers.
	var cap_rows: Array = []
	var cap_placements: Array = []
	for index in 4:
		cap_rows.append({"placement_id": index + 20, "value": float(index) * 0.75})
		cap_placements.append({
			"id": index + 20,
			"center": PackedFloat32Array([float(index), 0.0, 0.0]),
		})
	var cap_state := LandValueHeatmap.build(
		{"ok": true, "open": true, "checksum": "cap123", "placements": cap_rows},
		{"placements": cap_placements},
		2
	)
	_check(
		int(cap_state.get("count", -1)) == 2
			and int(cap_state.get("truncated", -1)) == 2
			and (cap_state.get("markers", []) as Array).size() == 2,
		"outlier.cap"
	)

	# Open-but-empty / missing-only / closed / unavailable states never invent
	# a value or marker.
	var missing_state := LandValueHeatmap.build(
		{"ok": true, "open": true, "checksum": "empty123", "placements": [{"placement_id": 1}]},
		{"placements": [{"id": 1, "center": PackedFloat32Array([0.0, 0.0, 0.0])}]},
		1024
	)
	_check(
		str(missing_state.get("state", "")) == "empty"
			and int(missing_state.get("count", -1)) == 0
			and int(missing_state.get("missing", -1)) == 1
			and (missing_state.get("markers", []) as Array).is_empty(),
		"outlier.empty_missing"
	)
	var closed_state := LandValueHeatmap.build({"ok": true, "open": false}, {}, 10)
	_check(
		str(closed_state.get("state", "")) == "closed"
			and not bool(closed_state.get("available", true))
			and int(closed_state.get("count", -1)) == 0
			and (closed_state.get("markers", []) as Array).is_empty(),
		"outlier.closed"
	)
	var error_state := LandValueHeatmap.build(
		{"ok": false, "error_code": "seed_mismatch"}, {}, 10
	)
	_check(
		not bool(error_state.get("ok", true))
			and str(error_state.get("state", "")) == "unavailable"
			and str(error_state.get("error_code", "")) == "seed_mismatch"
			and int(error_state.get("count", -1)) == 0,
		"outlier.unavailable"
	)


func _test_pure_cells() -> void:
	_check(LandValueHeatmap.CELL_GRID_SIZE == 16, "pure_cells.grid_size")
	_check(is_equal_approx(LandValueHeatmap.CELL_STEP_M, 64.0), "pure_cells.step")
	_check(LandValueHeatmap.CELL_SAMPLE_CAP == 256, "pure_cells.cap")
	_check(is_equal_approx(LandValueHeatmap.CELL_M, 1.0), "pure_cells.cell_m")
	var coords: Array[Vector2i] = LandValueHeatmap.sample_cells(169.0, 125.0)
	_check(coords.size() == 256, "pure_cells.sample_count")
	_check(coords[0] == Vector2i(-311, -355), "pure_cells.first")
	_check(coords[15] == Vector2i(649, -355), "pure_cells.row0_last")
	_check(coords[16] == Vector2i(-311, -291), "pure_cells.row1_first")
	_check(coords[255] == Vector2i(649, 605), "pure_cells.last")
	var unique := {}
	var bounds_ok := true
	for coord in coords:
		unique[coord] = true
		bounds_ok = bounds_ok \
			and coord.x >= -LandValueHeatmap.WORLD_COORD_MAX \
			and coord.x <= LandValueHeatmap.WORLD_COORD_MAX \
			and coord.y >= -LandValueHeatmap.WORLD_COORD_MAX \
			and coord.y <= LandValueHeatmap.WORLD_COORD_MAX
	_check(unique.size() == 256 and bounds_ok, "pure_cells.unique_bounds")
	var nonfinite: Array[Vector2i] = LandValueHeatmap.sample_cells(NAN, INF)
	_check(
		nonfinite.size() == 256
			and nonfinite[0] == Vector2i(-480, -480)
			and nonfinite[255] == Vector2i(480, 480),
		"pure_cells.nonfinite_center"
	)
	var edge_max: Array[Vector2i] = LandValueHeatmap.sample_cells(1000000.0, 1000000.0)
	var edge_max_ok := edge_max.size() <= LandValueHeatmap.CELL_SAMPLE_CAP \
		and edge_max.size() < LandValueHeatmap.CELL_SAMPLE_CAP
	var edge_seen := {}
	for coord in edge_max:
		edge_seen[coord] = true
		edge_max_ok = edge_max_ok \
			and coord.x >= -LandValueHeatmap.WORLD_COORD_MAX \
			and coord.x <= LandValueHeatmap.WORLD_COORD_MAX \
			and coord.y >= -LandValueHeatmap.WORLD_COORD_MAX \
			and coord.y <= LandValueHeatmap.WORLD_COORD_MAX
	_check(
		edge_max_ok
			and edge_seen.size() == edge_max.size()
			and edge_max[0] == Vector2i(999520, 999520)
			and edge_max[edge_max.size() - 1] == Vector2i(1000000, 1000000),
		"pure_cells.edge_max_clamp_dedupe"
	)
	var edge_min: Array[Vector2i] = LandValueHeatmap.sample_cells(-1000000.0, -1000000.0)
	var edge_min_ok := edge_min.size() == edge_max.size()
	for coord in edge_min:
		edge_min_ok = edge_min_ok \
			and coord.x >= -LandValueHeatmap.WORLD_COORD_MAX \
			and coord.x <= LandValueHeatmap.WORLD_COORD_MAX \
			and coord.y >= -LandValueHeatmap.WORLD_COORD_MAX \
			and coord.y <= LandValueHeatmap.WORLD_COORD_MAX
	_check(
		edge_min_ok
			and edge_min[0] == Vector2i(-1000000, -1000000)
			and edge_min[edge_min.size() - 1] == Vector2i(-999520, -999520),
		"pure_cells.edge_min_clamp_dedupe"
	)
	var key_base := LandValueHeatmap.cell_cache_key(2026, 169.0, 125.0, "terrain", "land", "state")
	_check(
		key_base == LandValueHeatmap.cell_cache_key(2026, 169.0, 125.0, "terrain", "land", "state"),
		"pure_cells.cache_key_stable"
	)
	_check(
		key_base != LandValueHeatmap.cell_cache_key(2026, 170.0, 125.0, "terrain", "land", "state"),
		"pure_cells.cache_key_center"
	)
	_check(
		key_base != LandValueHeatmap.cell_cache_key(2026, 169.0, 125.0, "terrain2", "land", "state"),
		"pure_cells.cache_key_terrain"
	)
	_check(
		key_base != LandValueHeatmap.cell_cache_key(2026, 169.0, 125.0, "terrain", "land2", "state"),
		"pure_cells.cache_key_land"
	)
	_check(
		key_base != LandValueHeatmap.cell_cache_key(2026, 169.0, 125.0, "terrain", "land", "state2"),
		"pure_cells.cache_key_state"
	)
	var cells: Array = []
	var scores := [0.0, 0.849, 0.85, 1.249, 1.25, 3.0]
	for index in scores.size():
		cells.append({
			"ok": true,
			"available": true,
			"cell_x": index * 64,
			"cell_z": 64,
			"score": scores[index],
			"value": scores[index],
			"placement_id": -1,
			"checksum": "000000000000000%d" % (index + 1),
		})
	var state := LandValueHeatmap.build_from_cells(
		cells, {"open": true, "checksum": "landabc"}, 256
	)
	_check(str(state.get("source", "")) == "land_value_cell", "pure_cells.source")
	_check(
		bool(state.get("ok", false))
			and bool(state.get("available", false))
			and bool(state.get("per_cell_available", false)),
		"pure_cells.available"
	)
	_check(str(state.get("state", "")) == "ok", "pure_cells.state_ok")
	_check(
		int(state.get("total", 0)) == 6
			and int(state.get("count", 0)) == 6
			and int(state.get("sampled", 0)) == 6,
		"pure_cells.count"
	)
	_check(
		int(state.get("low", 0)) == 2
			and int(state.get("fair", 0)) == 2
			and int(state.get("high", 0)) == 2,
		"pure_cells.buckets"
	)
	_check(
		is_equal_approx(float(state.get("range_min", -1.0)), 0.0)
			and is_equal_approx(float(state.get("range_max", -1.0)), 3.0),
		"pure_cells.range"
	)
	_check(
		str(state.get("land_checksum", "")) == "landabc"
			and str(state.get("checksum", "")).length() == 16
			and str(state.get("checksum", "")) == LandValueHeatmap.cell_results_checksum(cells),
		"pure_cells.checksums"
	)
	var markers: Array = state.get("markers", [])
	var pure_markers_ok := markers.size() == 6
	for index in markers.size():
		var marker: Dictionary = markers[index]
		pure_markers_ok = pure_markers_ok \
			and int(marker.get("cell_x", -1)) == index * 64 \
			and int(marker.get("cell_z", -1)) == 64 \
			and str(marker.get("kind", "")) == "cell" \
			and is_equal_approx(
				float(marker.get("normalized", -1.0)),
				LandValueHeatmap.normalize(float(scores[index]))
			) \
			and str(marker.get("bucket", "")) == LandValueHeatmap.bucket_for(float(scores[index]))
	_check(pure_markers_ok, "pure_cells.markers_order")
	var bad_cells: Array = [
		{"cell_x": 0, "cell_z": 0, "score": -2.0, "placement_id": -1, "checksum": "a"},
		{"cell_x": 1, "cell_z": 0, "score": 9.0, "placement_id": -1, "checksum": "b"},
		{"cell_x": 2, "cell_z": 0},
		{"cell_x": 3, "cell_z": 0, "score": "oops"},
		{"cell_x": 4, "cell_z": 0, "score": NAN},
		"not a dict",
		{"cell_x": 5, "cell_z": 0, "score": 1.0, "placement_id": -1, "checksum": "c"},
		{"score": 1.0},
	]
	var bad_state := LandValueHeatmap.build_from_cells(
		bad_cells, {"open": true, "checksum": "bad"}, 256
	)
	_check(str(bad_state.get("state", "")) == "ok", "pure_cells.bad_state")
	_check(
		int(bad_state.get("total", 0)) == 8 and int(bad_state.get("count", 0)) == 3,
		"pure_cells.bad_count"
	)
	_check(
		int(bad_state.get("missing", 0)) == 3 and int(bad_state.get("unpaired", 0)) == 2,
		"pure_cells.bad_skips"
	)
	_check(
		int(bad_state.get("clamped", 0)) == 2
			and int(bad_state.get("negative", 0)) == 1
			and int(bad_state.get("over", 0)) == 1,
		"pure_cells.bad_clamps"
	)
	_check(int(bad_state.get("skipped", 0)) == 5, "pure_cells.bad_skipped_total")
	_check(
		is_equal_approx(float(bad_state.get("range_min", -1.0)), 0.0)
			and is_equal_approx(float(bad_state.get("range_max", -1.0)), 3.0)
			and is_equal_approx(float(bad_state.get("raw_min", 0.0)), -2.0)
			and is_equal_approx(float(bad_state.get("raw_max", 0.0)), 9.0),
		"pure_cells.bad_range"
	)
	_check(
		int(bad_state.get("low", 0)) == 1
			and int(bad_state.get("fair", 0)) == 1
			and int(bad_state.get("high", 0)) == 1,
		"pure_cells.bad_buckets"
	)
	var cap_cells: Array = []
	for index in 4:
		cap_cells.append({
			"cell_x": index,
			"cell_z": 0,
			"score": float(index) * 0.75,
			"placement_id": -1,
			"checksum": "d",
		})
	var cap_state := LandValueHeatmap.build_from_cells(cap_cells, {"open": true}, 2)
	_check(
		int(cap_state.get("count", -1)) == 2
			and int(cap_state.get("truncated", -1)) == 2
			and (cap_state.get("markers", []) as Array).size() == 2,
		"pure_cells.cap"
	)
	var empty_state := LandValueHeatmap.build_from_cells([], {"open": true}, 256)
	_check(
		str(empty_state.get("state", "")) == "empty"
			and int(empty_state.get("count", -1)) == 0
			and (empty_state.get("markers", []) as Array).is_empty()
			and str(empty_state.get("checksum", "x")) == "",
		"pure_cells.empty"
	)
	var projected := LandValueHeatmap.build(
		{
			"ok": true,
			"open": true,
			"checksum": "proj",
			"placements": [
				{"placement_id": 1, "value": 1.5, "kind": "residential"},
			],
		},
		{"placements": [{"id": 1, "center": PackedFloat32Array([1.0, 0.0, 2.0])}]},
		1024
	)
	var fallback := LandValueHeatmap.fallback_state(projected, "method_missing", 256, 0, 0)
	_check(
		str(fallback.get("source", "")) == "land_value_state"
			and bool(fallback.get("fallback", false))
			and str(fallback.get("fallback_reason", "")) == "method_missing"
			and str(fallback.get("per_cell_reason", "")) == "method_missing"
			and not bool(fallback.get("per_cell_available", true))
			and int(fallback.get("count", -1)) == 1
			and (fallback.get("markers", []) as Array).size() == 1
			and str(fallback.get("checksum", "")) == "proj"
			and str(fallback.get("cells_checksum", "x")) == "",
		"pure_cells.fallback_preserves"
	)
	var fallback_closed := LandValueHeatmap.fallback_state(
		LandValueHeatmap.build({"ok": true, "open": false}, {}, 10),
		"no_world", 256, 0, 1
	)
	_check(
		str(fallback_closed.get("state", "")) == "closed"
			and not bool(fallback_closed.get("available", true))
			and str(fallback_closed.get("fallback_reason", "")) == "no_world"
			and int(fallback_closed.get("query_count", -1)) == 1,
		"pure_cells.fallback_closed"
	)
	var fallback_error := LandValueHeatmap.fallback_state(
		LandValueHeatmap.build({"ok": false, "error_code": "seed_mismatch"}, {}, 10),
		"seed_mismatch", 256, 0, 1
	)
	_check(
		not bool(fallback_error.get("ok", true))
			and str(fallback_error.get("state", "")) == "unavailable"
			and str(fallback_error.get("error_code", "")) == "seed_mismatch"
			and str(fallback_error.get("fallback_reason", "")) == "seed_mismatch",
		"pure_cells.fallback_error"
	)


func _test_ramp() -> void:
	var floor_color: Color = _world._heatmap_color(LandValueHeatmap.normalize(0.0))
	var ceiling_color: Color = _world._heatmap_color(LandValueHeatmap.normalize(3.0))
	_check(floor_color != ceiling_color, "ramp.endpoints")
	_check(floor_color == _world._heatmap_color(LandValueHeatmap.normalize(-3.0)), "ramp.negative_clamps_floor")
	_check(ceiling_color == _world._heatmap_color(LandValueHeatmap.normalize(99.0)), "ramp.outlier_clamps_ceiling")
	_check(_world._heatmap_color(0.25) != _world._heatmap_color(0.75), "ramp.distinct")
	var luminance_ok := true
	var previous := -1.0
	for sample in range(17):
		var ratio := float(sample) / 16.0
		var color: Color = _world._heatmap_color(ratio)
		luminance_ok = luminance_ok and color.a >= 0.62 - 0.0005 and color.a <= 0.74 + 0.0005
		var luminance := 0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b
		if luminance < previous - 0.00001:
			luminance_ok = false
		previous = luminance
	_check(luminance_ok, "ramp.luminance_alpha")
	_check(LandValueHeatmap.bucket_for(0.0) == "low" and LandValueHeatmap.bucket_for(3.0) == "high", "ramp.bucket_floor_ceiling")


func _show_metric(target: String) -> bool:
	if not _world.heatmap_visible:
		if not _world._toggle_heatmap():
			return false
	for _index in _world.HEATMAP_METRICS.size() + 1:
		if _world.heatmap_metric == target:
			_world._refresh_heatmap()
			_world._update_hud()
			return _world.heatmap_metric == target
		_world._cycle_heatmap_metric()
	return false


func _checksums() -> Dictionary:
	var land_value: Dictionary = _world.core.land_value_state()
	return {
		"placements": str(_world.core.world_placement_checksum()),
		"roads": str(_world.core.road_checksum()),
		"construction": str(_world.core.construction_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"population": str(_world.core.population_checksum()),
		"services": str(_world.core.services_checksum()),
		"utilities": str(_world.core.utilities_checksum()),
		"settlements": str(_world.core.settlement_checksum()),
		"land_value": str(land_value.get("checksum", "")),
		"traffic": str(_world.core.traffic_state(SEED).get("checksum", "")),
	}


func _checksums_equal(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for key in a.keys():
		if str(a.get(key, "")) != str(b.get(key, "")):
			return false
	return true


func _ensure_fixture() -> bool:
	if not _check(bool(_world._add_road(480, 125, 520, 125).get("ok", false)), "fixture.bad_road"):
		return false
	if not _check(_world._refresh_starter_order(), "fixture.starter_order"):
		return false
	var home_index: int = _world.starter_ids.find("base:cottage")
	var work_index: int = _world.starter_ids.find("base:workshop")
	if not _check(home_index >= 0 and work_index >= 0, "fixture.starter_ids"):
		return false
	if not _check(_place(home_index, GOOD_HOME), "fixture.good_home"):
		return false
	if not _check(_place(work_index, GOOD_WORK_A), "fixture.good_work_a"):
		return false
	if not _check(_place(work_index, GOOD_WORK_B), "fixture.good_work_b"):
		return false
	if not _check(_place(home_index, BAD_HOME), "fixture.bad_home"):
		return false
	if not _check(_place(work_index, BAD_WORK), "fixture.bad_work"):
		return false
	for _step in 9:
		_world._advance_construction(1000.0)
	_world._refresh_first_hour_guide()
	if not _check(int(_world.core.city_summary().get("population", 0)) > 0, "fixture.population"):
		return false
	var good_work_a_id := _placement_id_at(GOOD_WORK_A)
	var good_work_b_id := _placement_id_at(GOOD_WORK_B)
	if not _check(good_work_a_id >= 0 and good_work_b_id >= 0, "fixture.ids"):
		return false
	if not _check(bool(_world.core.settlement_found(SEED, GOOD_NAME, "player", 169, 125, 40).get("ok", false)), "fixture.good_settlement"):
		return false
	if not _check(bool(_world.core.settlement_found(SEED, BAD_NAME, "player", 509, 125, 40).get("ok", false)), "fixture.bad_settlement"):
		return false
	if not _check(bool(_world.core.service_add_site(SEED, good_work_a_id, "school").get("ok", false)), "fixture.school"):
		return false
	if not _check(bool(_world.core.service_add_site(SEED, good_work_b_id, "police").get("ok", false)), "fixture.police"):
		return false
	if not _check(bool(_world.core.zone_paint(SEED, _park_cells(), "park").get("ok", false)), "fixture.park"):
		return false
	_world.core.services_refresh(SEED)
	return true


func _place(index: int, cell: Vector2) -> bool:
	_world._select_starter(index, false)
	_world.target_x = cell.x
	_world.target_z = cell.y
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	return _world.preview_valid and _world._place_at_target()


func _placement_id_at(cell: Vector2) -> int:
	var state: Dictionary = _world.core.world_placements()
	for item in state.get("placements", []):
		if not (item is Dictionary):
			continue
		var center = (item as Dictionary).get("center", PackedFloat32Array())
		if not (center is PackedFloat32Array) or (center as PackedFloat32Array).size() < 3:
			continue
		if absf(float(center[0]) - cell.x) <= 2.0 \
				and absf(float(center[2]) - cell.y) <= 2.0:
			return int((item as Dictionary).get("id", -1))
	return -1


func _park_cells() -> PackedInt32Array:
	var cells := PackedInt32Array()
	for x in range(PARK_X_MIN, PARK_X_MAX + 1):
		for z in range(PARK_Z_MIN, PARK_Z_MAX + 1):
			cells.append(x)
			cells.append(z)
	return cells


func _pseudo_len(text: String) -> int:
	if text.is_empty():
		return 0
	return maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))


func _report() -> void:
	if _failures.is_empty():
		print(
			"LAND_VALUE_HEATMAP status=ok checks=%d ramp=1 legend=1 empty=1 outlier=1 pad=1 readonly=1 i18n=1 cells=1 cache=1 fallback=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Land value heatmap smoke failed: " + ", ".join(_failures))
	print("LAND_VALUE_HEATMAP status=error checks=%d problem=%s" % [
		_checks, _failures[0],
	])
	get_tree().quit(1)
