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
##   - populated cached land-value rows from the real bridge fixture, joined to
##     placements without ticking or writing the store;
##   - empty/closed no-land-value legend reason and bounded <=120-character
##     polite a11y description;
##   - EN/DE labels and buttons, pseudo-expansion a11y bounds, photo-mode
##     hide/restore, Reduced-motion static refresh, and unchanged placement,
##     road, construction, economy, population, services, utilities,
##     settlement, traffic, and land-value checksums plus save bytes.
##
## Run with `--headless`; prints exactly:
##   LAND_VALUE_HEATMAP status=ok checks=<n> ramp=1 legend=1 empty=1 outlier=1 pad=1 readonly=1 i18n=1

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
	var state: Dictionary = _world.land_value_heatmap_state()
	_check(str(state.get("metric", "")) == "land_value", "populated.metric")
	_check(str(state.get("source", "")) == "land_value_state", "populated.source")
	_check(bool(state.get("ok", false)) and bool(state.get("available", false)), "populated.available")
	_check(str(state.get("state", "")) == "ok", "populated.state")
	_check(int(state.get("total", 0)) == 5, "populated.total")
	_check(int(state.get("count", 0)) == 5, "populated.count")
	_check(int(state.get("skipped", -1)) == 0, "populated.skipped")
	_check(int(state.get("clamped", -1)) == 0, "populated.clamped")
	_check(
		int(state.get("low", 0)) + int(state.get("fair", 0)) + int(state.get("high", 0)) == 5,
		"populated.bucket_sum"
	)
	_check(int(state.get("high", 0)) >= 1 and int(state.get("low", 0)) >= 1, "populated.low_high")
	_check(is_equal_approx(float(state.get("scale_min", -1.0)), 0.0), "populated.scale_min")
	_check(is_equal_approx(float(state.get("scale_max", -1.0)), 3.0), "populated.scale_max")
	_check(is_equal_approx(float(state.get("low_below", -1.0)), 0.85), "populated.low_below")
	_check(is_equal_approx(float(state.get("high_from", -1.0)), 1.25), "populated.high_from")
	var markers: Array = state.get("markers", [])
	_check(markers.size() == 5, "populated.markers")
	_check(_world.heatmap_cells == 5, "populated.cells")
	_check(_world.heatmap_colors.size() == 5, "populated.colors")
	_check(is_equal_approx(_world.heatmap_peak, float(state.get("range_max", -1.0))), "populated.peak")
	_check(
		_world.heatmap_multimesh != null
			and _world.heatmap_multimesh.visible_instance_count == 5
			and _world.heatmap_multimesh.instance_count <= _world.HEATMAP_MAX_CELLS
			and _world.heatmap_multimesh.use_colors
			and _world.heatmap_root.get_child_count() == 1
			and _world.road_access_road_instance == null,
		"populated.pool"
	)
	var markers_ok := true
	var seen_ids := {}
	for marker in markers:
		if not (marker is Dictionary):
			markers_ok = false
			continue
		var item: Dictionary = marker
		var pid := int(item.get("placement_id", -1))
		var value := float(item.get("value", NAN))
		var normalized := float(item.get("normalized", NAN))
		var bucket := str(item.get("bucket", ""))
		markers_ok = markers_ok and pid >= 0 and not seen_ids.has(pid)
		seen_ids[pid] = true
		markers_ok = markers_ok and is_finite(value) and is_finite(normalized)
		markers_ok = markers_ok \
			and is_equal_approx(normalized, LandValueHeatmap.normalize(value))
		markers_ok = markers_ok and bucket == LandValueHeatmap.bucket_for(value)
		markers_ok = markers_ok and bucket in ["low", "fair", "high"]
		var expected_color: Color = _world._heatmap_color(normalized)
		markers_ok = markers_ok and _world.heatmap_colors.has(expected_color)
	_check(markers_ok, "populated.markers_valid")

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
		_status().contains(_world.i18n.t("base.ui.heatmap.status_land_value", {
			"state": _world.i18n.t("base.ui.heatmap.on"),
			"buildings": _world.i18n.format_int(5),
			"range": "%s–%s" % [
				_world.i18n.format_float(float(state.get("range_min", 0.0)), 2),
				_world.i18n.format_float(float(state.get("range_max", 0.0)), 2),
			],
		})),
		"legend.status_line"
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
	_check(int(snapshot.get("cells", -1)) == 5, "snapshot.cells")
	_check(
		(snapshot.get("colors", []) as Array).size() == 5
			and str(snapshot.get("rebuild_key", "")).begins_with("land_value|")
			and str(snapshot.get("error", "x")) == "",
		"snapshot.fields"
	)
	_check(
		(snapshot.get("state", {}) as Dictionary).get("count", -1) == 5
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
			and _world.heatmap_cells == 5,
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
			and _world.heatmap_cells == 5
			and _world.heatmap_colors.size() == 5,
		"photo.restored"
	)

	# --- Reduced motion: static layer, no animation branch -------------------
	var reduced_before: bool = MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	var colors_before: Array[Color] = _world.heatmap_colors.duplicate()
	_world._refresh_heatmap()
	_world._update_hud()
	_check(
		_world.heatmap_cells == 5
			and _world.heatmap_colors == colors_before
			and _world.heatmap_root.get_child_count() == 1,
		"reduced.static"
	)
	_check(not _world._toggle_heatmap(), "reduced.close_instant")
	_check(
		_world._toggle_heatmap()
			and _world.heatmap_visible
			and _world.heatmap_cells == 5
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

	# --- read-only final: every checksum and save bytes unchanged ------------
	_world._refresh_heatmap()
	_world._update_hud()
	var final_state: Dictionary = _world.land_value_heatmap_state()
	_check(
		_world.heatmap_cells == 5
			and int(final_state.get("count", 0)) == 5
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
			"LAND_VALUE_HEATMAP status=ok checks=%d ramp=1 legend=1 empty=1 outlier=1 pad=1 readonly=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Land value heatmap smoke failed: " + ", ".join(_failures))
	print("LAND_VALUE_HEATMAP status=error checks=%d problem=%s" % [
		_checks, _failures[0],
	])
	get_tree().quit(1)
