extends Node

## Headless contract for the F7 road-access diagnostics metric (docs/100 B-100).
##
## Boots the real world scene, opens F7 on Population, and cycles through the
## metric ring to Road access. Covers:
##   - empty city/empty road store -> honest empty legend (`—`/reason);
##   - a placed building before any road -> all no-road, never unavailable;
##   - a main connected network plus a detached segment with one connected,
##     one no-road, and one isolated-road building;
##   - pooled marker and road layers, color mirrors, caps, sorted rows;
##   - 0.5 s cadence, cycle + hide/reopen retention, LB/RB pad controls;
##   - photo-mode hiding/restoration, Reduced-motion static refresh;
##   - placement/road/construction/economy/population/traffic checksums
##     unchanged across open, refresh, cycle, and close;
##   - EN/DE labels, bounded <=120-char polite live legend under pseudo text.
##
## Prints exactly on success:
##   ROAD_ACCESS status=ok checks=<n> connected=1 no_road=1 isolated=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")
const SEED := 2026
const NEW_KEYS := [
	"base.ui.heatmap.metric.road_access",
	"base.ui.heatmap.status_road_access",
	"base.ui.heatmap.a11y_name",
	"base.ui.heatmap.road_access.connected",
	"base.ui.heatmap.road_access.no_road",
	"base.ui.heatmap.road_access.isolated",
	"base.ui.heatmap.road_access_counts",
	"base.ui.heatmap.road_access_roads",
	"base.ui.heatmap.road_access_legend",
	"base.ui.heatmap.road_access_hint",
	"base.ui.heatmap.road_access_empty",
	"base.ui.heatmap.road_access_no_roads",
]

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


func _metric() -> String:
	return str(_world.heatmap_metric)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()
	if _failures.is_empty():
		print(
			"ROAD_ACCESS status=ok checks=%d connected=1 no_road=1 isolated=1 cycle=1 empty=1 readonly=1 pad=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
	else:
		printerr("ROAD_ACCESS_FAIL " + ", ".join(_failures))
		print("ROAD_ACCESS status=error checks=%d problem=%s" % [
			_checks, _failures[0],
		])
		get_tree().quit(1)


func _run() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	await get_tree().process_frame
	if not _check(_world != null and _world.has_method("_refresh_heatmap"), "world_script"):
		return
	if not _check(_world.core != null, "world_core"):
		return
	_world.i18n.set_locale("en")
	_world.status_label.text = ""
	if not _check(_world.heatmap_a11y != null, "a11y_proxy_exists"):
		return
	if not _check(
		_world.heatmap_a11y.accessibility_live == 1,
		"a11y_live_polite"
	):
		return

	# 1. F7 opens on Population; cycle jobs -> happiness -> congestion ->
	# road_access. An empty city has no placements and no road store: the
	# overlay stays available and shows the honest empty reason.
	_check(_world._toggle_heatmap(), "heatmap_opens")
	_check(_metric() == "population", "opens_population")
	_check(_world._cycle_heatmap_metric() == "jobs", "cycle_jobs")
	_check(_world._cycle_heatmap_metric() == "happiness", "cycle_happiness")
	_check(_world._cycle_heatmap_metric() == "congestion", "cycle_congestion")
	_check(_world._cycle_heatmap_metric() == "road_access", "cycle_road_access")
	var empty_state: Dictionary = _world.heatmap_last_state
	_check(bool(empty_state.get("ok", false)), "empty_ok")
	_check(_world.heatmap_error == "", "empty_no_error")
	_check(int(empty_state.get("buildings", -1)) == 0, "empty_no_buildings")
	_check(not bool(empty_state.get("has_roads", true)), "empty_no_roads")
	_check(_world.heatmap_cells == 0, "empty_no_markers")
	_check(_world.road_access_roads == 0, "empty_no_road_markers")
	_check(
		_status().contains(_world.i18n.t("base.ui.heatmap.road_access_empty")),
		"empty_legend"
	)
	_check(
		_status().contains(_world.i18n.t("base.ui.heatmap.metric.road_access")),
		"empty_metric_name"
	)
	_check(
		not _status().contains(_world.i18n.t("base.ui.heatmap.unavailable")),
		"empty_not_unavailable"
	)
	_check(
		_world.heatmap_a11y.visible
		and _world.heatmap_a11y.accessibility_description.length() <= 120
		and _world.heatmap_a11y.accessibility_description.contains(
			_world.i18n.t("base.ui.heatmap.metric.road_access")
		),
		"empty_a11y"
	)

	# 2. A building placed before any road exists is honestly no-road, not an
	# unavailable error.
	var workshop_bp: Dictionary = _world.core.starter_blueprint(SEED, "base:workshop")
	var cottage_bp: Dictionary = _world.core.starter_blueprint(SEED, "base:cottage")
	if not _check(bool(workshop_bp.get("ok", false)), "workshop_blueprint"):
		return
	if not _check(bool(cottage_bp.get("ok", false)), "cottage_blueprint"):
		return
	var workshop_path := str(workshop_bp.get("path", ""))
	var cottage_path := str(cottage_bp.get("path", ""))
	var no_road_place: Dictionary = _world.core.world_place_blueprint(
		SEED, workshop_path, 160.0, 180.0, 0.0
	)
	if not _check(
		bool(no_road_place.get("ok", false)),
		"no_road_place:" + str(no_road_place.get("error_code", ""))
	):
		return
	_world._refresh_heatmap()
	_world._update_hud()
	var no_roads_state: Dictionary = _world.heatmap_last_state
	_check(bool(no_roads_state.get("ok", false)), "no_store_ok")
	_check(not bool(no_roads_state.get("open", true)), "no_store_closed")
	_check(not bool(no_roads_state.get("has_roads", true)), "no_store_no_roads")
	_check(int(no_roads_state.get("buildings", 0)) == 1, "no_store_building_count")
	_check(int(no_roads_state.get("no_road", 0)) == 1, "no_store_no_road")
	_check(int(no_roads_state.get("connected", 0)) == 0, "no_store_connected")
	_check(int(no_roads_state.get("isolated", 0)) == 0, "no_store_isolated")
	_check(_world.heatmap_cells == 1, "no_store_marker_rendered")
	_check(_world.road_access_roads == 0, "no_store_road_render")
	_check(
		_status().contains(_world.i18n.t("base.ui.heatmap.road_access_no_roads")),
		"no_roads_legend"
	)
	_check(
		_world.heatmap_colors.size() == 1
		and _world.heatmap_colors[0] == _world._road_access_marker_color("no_road"),
		"no_store_marker_color"
	)

	# 3. Build a main network (horizontal + connected vertical spur) and one
	# detached parallel segment, then one connected, one no-road (already placed),
	# and one isolated-road building.
	var main_road: Dictionary = _world._add_road(169, 125, 200, 125)
	if not _check(bool(main_road.get("ok", false)), "main_road"):
		return
	var spur_road: Dictionary = _world._add_road(180, 125, 180, 140)
	if not _check(bool(spur_road.get("ok", false)), "spur_road"):
		return
	var isolated_road: Dictionary = _world._add_road(183, 145, 195, 145)
	if not _check(bool(isolated_road.get("ok", false)), "isolated_road"):
		return
	var connected_place: Dictionary = _world.core.world_place_blueprint(
		SEED, cottage_path, 169.0, 135.0, 0.0
	)
	if not _check(
		bool(connected_place.get("ok", false)),
		"connected_place:" + str(connected_place.get("error_code", ""))
	):
		return
	var isolated_place: Dictionary = _world.core.world_place_blueprint(
		SEED, cottage_path, 183.0, 153.0, 0.0
	)
	if not _check(
		bool(isolated_place.get("ok", false)),
		"isolated_place:" + str(isolated_place.get("error_code", ""))
	):
		return
	_check(_world.core.construction_add_materials(100_000), "materials")
	for _step in range(4):
		_world.core.construction_tick(3600.0)
	_world._refresh_heatmap()
	_world._update_hud()
	var state: Dictionary = _world.heatmap_last_state
	_check(bool(state.get("ok", false)), "city_ok")
	_check(_world.heatmap_error == "", "city_no_error")
	_check(bool(state.get("open", false)), "city_store_open")
	_check(bool(state.get("has_roads", false)), "city_has_roads")
	_check(int(state.get("components", 0)) == 2, "city_components")
	_check(int(state.get("road_count", 0)) == 3, "city_road_count")
	_check(int(state.get("main_roads", 0)) == 2, "city_main_roads")
	_check(int(state.get("isolated_roads", 0)) == 1, "city_isolated_roads")
	_check(int(state.get("buildings", 0)) == 3, "city_building_count")
	_check(int(state.get("connected", 0)) == 1, "city_connected")
	_check(int(state.get("no_road", 0)) == 1, "city_no_road")
	_check(int(state.get("isolated", 0)) == 1, "city_isolated")
	var rows: Array = state.get("building_rows", [])
	_check(rows.size() == 3, "city_rows")
	var row_ids: Array[int] = []
	var classes_by_id := {}
	for row in rows:
		var row_id := int(row.get("id", -1))
		row_ids.append(row_id)
		classes_by_id[row_id] = str(row.get("class", ""))
	_check(row_ids == [1, 2, 3], "rows_sorted_by_id")
	_check(
		str(classes_by_id.get(1, "")) == "no_road"
		and str(classes_by_id.get(2, "")) == "connected"
		and str(classes_by_id.get(3, "")) == "isolated_road",
		"row_classes"
	)
	var road_rows: Array = state.get("road_segments", [])
	var road_ids: Array[int] = []
	var road_main_by_id := {}
	for road in road_rows:
		var road_id := int(road.get("id", -1))
		road_ids.append(road_id)
		road_main_by_id[road_id] = bool(road.get("main", false))
	_check(road_ids == [1, 2, 3], "roads_sorted_by_id")
	_check(
		bool(road_main_by_id.get(1, false))
		and bool(road_main_by_id.get(2, false))
		and not bool(road_main_by_id.get(3, true)),
		"road_classes"
	)
	var first_issue: Dictionary = state.get("first_issue", {})
	_check(
		not first_issue.is_empty()
		and int(first_issue.get("id", -1)) == 1
		and str(first_issue.get("class", "")) == "no_road",
		"first_issue"
	)

	# 4. Legend counts, representative hint, pools, colors, and bounds.
	var counts_text: String = _world.i18n.t(
		"base.ui.heatmap.road_access_counts",
		{"connected": "1", "no_road": "1", "isolated": "1", "total": "3"}
	)
	_check(_status().contains(counts_text), "legend_counts")
	var hint_text: String = _world.i18n.t(
		"base.ui.heatmap.road_access_hint",
		{
			"id": "1",
			"kind": _world.i18n.t("base.ui.heatmap.road_access.no_road"),
			"x": "160",
			"z": "180",
		}
	)
	_check(_status().contains(hint_text), "legend_hint")
	_check(
		_status().contains(_world.i18n.t("base.ui.heatmap.road_access_legend")),
		"legend_colors"
	)
	_check(
		_status().contains(_world.i18n.t("base.ui.heatmap.road_access_roads", {
			"main": "2", "isolated": "1",
		})),
		"legend_roads"
	)
	_check(_world.heatmap_cells == 3, "render_buildings")
	_check(_world.heatmap_colors.size() == 3, "render_building_colors")
	var seen_classes := {}
	for row in rows:
		var access_class := str(row.get("class", ""))
		seen_classes[access_class] = true
		var expected: Color = _world._road_access_marker_color(access_class)
		_check(_world.heatmap_colors.has(expected), "color_" + access_class)
	_check(seen_classes.size() == 3, "render_three_classes")
	_check(_world.road_access_roads == 3, "render_roads")
	_check(_world.road_access_road_colors.size() == 3, "render_road_colors")
	_check(
		_world.road_access_road_colors.has(_world.ROAD_ACCESS_ROAD_MAIN_COLOR)
		and _world.road_access_road_colors.has(_world.ROAD_ACCESS_ROAD_ISOLATED_COLOR),
		"road_colors"
	)
	if not _check(
		_world.heatmap_multimesh != null
		and _world.road_access_road_multimesh != null,
		"pools_exist"
	):
		return
	_check(
		_world.heatmap_root.get_child_count() == 2
		and _world.heatmap_multimesh_instance.get_parent() == _world.heatmap_root
		and _world.road_access_road_instance.get_parent() == _world.heatmap_root,
		"pools_under_root"
	)
	_check(
		_world.heatmap_multimesh.instance_count <= _world.HEATMAP_MAX_CELLS
		and _world.heatmap_multimesh.visible_instance_count == 3
		and _world.road_access_road_multimesh.instance_count <= _world.HEATMAP_MAX_CELLS
		and _world.road_access_road_multimesh.visible_instance_count == 3,
		"pool_caps"
	)
	_check(
		_world.heatmap_a11y.visible
		and _world.heatmap_a11y.accessibility_live == 1
		and _world.heatmap_a11y.accessibility_description.length() <= 120
		and _world.heatmap_a11y.accessibility_description.contains("Connected 1")
		and _world.heatmap_a11y.accessibility_description.contains("No road 1")
		and _world.heatmap_a11y.accessibility_description.contains("Isolated road 1"),
		"a11y_counts"
	)

	# 5. Read-only: no placement/road/construction/economy/population/traffic
	# checksum changes across refresh, cadence, cycle, hide/reopen, and pad.
	var before := _checksums()
	var state_checksum := str(state.get("checksum", ""))
	_check(state_checksum.length() == 16, "state_checksum")
	_check(
		str(_world.core.road_access_state(SEED).get("checksum", "")) == state_checksum,
		"state_repeatable"
	)
	_world._refresh_heatmap()
	_world._update_hud()
	_check(
		str(_world.heatmap_last_state.get("checksum", "")) == state_checksum,
		"refresh_same_checksum"
	)
	var paused_before: bool = _world.time_paused
	_world.time_paused = true
	_world.heatmap_refresh_accum = 0.0
	_world._process(_world.HEATMAP_REFRESH_SECONDS + 0.01)
	_world.time_paused = paused_before
	_check(is_equal_approx(_world.heatmap_refresh_accum, 0.0), "cadence_consumed")
	_check(
		str(_world.heatmap_last_state.get("checksum", "")) == state_checksum,
		"cadence_checksum"
	)
	_check(_checksums() == before, "readonly_refresh")

	# 6. Cycle wraps through land value to population and returns; hide/reopen
	# keeps road_access.
	_check(_world._cycle_heatmap_metric() == "land_value", "cycle_land_value")
	_check(_world._cycle_heatmap_metric() == "population", "cycle_wrap_population")
	_check(_world._cycle_heatmap_metric() == "jobs", "cycle_again_jobs")
	_check(_world._cycle_heatmap_metric() == "happiness", "cycle_again_happiness")
	_check(_world._cycle_heatmap_metric() == "congestion", "cycle_again_congestion")
	_check(_world._cycle_heatmap_metric() == "road_access", "cycle_again_road_access")
	_check(
		str(_world.heatmap_last_state.get("checksum", "")) == state_checksum,
		"cycle_same_state"
	)
	_check(not _world._toggle_heatmap(), "hide_overlay")
	_check(_metric() == "road_access", "hidden_keeps_metric")
	_check(
		_world.heatmap_root.get_child_count() == 0
		and _world.heatmap_multimesh_instance == null
		and _world.road_access_road_instance == null
		and not _world.heatmap_a11y.visible,
		"hidden_clears_pools"
	)
	_check(_world._toggle_heatmap(), "reopen_overlay")
	_check(_metric() == "road_access", "reopen_keeps_metric")
	_check(
		_status().contains(counts_text)
		and _world.heatmap_cells == 3
		and _world.road_access_roads == 3
		and str(_world.heatmap_last_state.get("checksum", "")) == state_checksum,
		"reopen_same_state"
	)

	# 7. Photo mode hides the layer/legend and restores them; Reduced motion is
	# static by construction (no animation/tween branch; refresh is identical).
	if _check(_world._enter_photo_mode(), "photo_enter"):
		_check(
			not _world.heatmap_root.visible and not _world.heatmap_a11y.visible,
			"photo_hidden"
		)
		_check(_world._exit_photo_mode(), "photo_exit")
		_check(
			_world.heatmap_root.visible and _world.heatmap_a11y.visible,
			"photo_restored"
		)
	var reduced_before: bool = MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	_world._refresh_heatmap()
	_world._update_hud()
	_check(
		_world.heatmap_cells == 3
		and _world.road_access_roads == 3
		and str(_world.heatmap_last_state.get("checksum", "")) == state_checksum,
		"reduced_static"
	)
	MenuSettings.apply_reduced_motion(reduced_before)

	# 8. Pad LB/RB: RB cycles the metric, LB toggles; metric survives.
	_check(
		_world._heatmap_pad_tap(_world.HEATMAP_PAD_CYCLE)
		and _metric() == "land_value",
		"pad_cycle_land_value"
	)
	_check(
		_world._heatmap_pad_tap(_world.HEATMAP_PAD_CYCLE)
		and _metric() == "population",
		"pad_cycle_population"
	)
	for _index in range(4):
		_check(
			_world._heatmap_pad_tap(_world.HEATMAP_PAD_CYCLE),
			"pad_cycle_step"
		)
	_check(_metric() == "road_access", "pad_cycle_returns")
	_check(
		_world._heatmap_pad_tap(_world.HEATMAP_PAD_TOGGLE)
		and not _world.heatmap_visible,
		"pad_toggle_off"
	)
	_check(
		_world._heatmap_pad_tap(_world.HEATMAP_PAD_TOGGLE)
		and _world.heatmap_visible
		and _metric() == "road_access",
		"pad_toggle_on"
	)
	_check(_checksums() == before, "readonly_cycle_pad")

	# 9. EN/DE labels and bounded pseudo-expanded a11y <=120 characters.
	_world.i18n.set_locale("de")
	_world._update_hud()
	_check(_status().contains("Straßenanschluss"), "de_metric")
	_check(_status().contains("Verbunden 1"), "de_connected")
	_check(_status().contains("Keine Straße 1"), "de_no_road")
	_check(_status().contains("Isoliert 1"), "de_isolated")
	_check(_status().contains("Erster Befund"), "de_hint")
	_check(not _status().contains("!base.ui."), "de_no_missing_key")
	_check(
		not _world.heatmap_a11y.accessibility_description.contains("!base.ui.")
		and _world.heatmap_a11y.accessibility_description.length() <= 120,
		"de_a11y"
	)
	_world.i18n.set_locale("en")
	_world._update_hud()
	_check(_status().contains("Road access"), "en_metric")
	_check(_status().contains("Connected 1"), "en_connected")
	_check(_status().contains("No road 1"), "en_no_road")
	_check(_status().contains("Isolated road 1"), "en_isolated")
	_check(_status().contains("First issue"), "en_hint")
	_check(not _status().contains("!base.ui."), "en_no_missing_key")
	_check(
		_world.heatmap_a11y.visible
		and _world.heatmap_a11y.accessibility_description.length() <= 120
		and _world.heatmap_a11y.accessibility_description.contains("Road access"),
		"en_a11y"
	)
	var pseudo_ok := true
	var pseudo_table := {}
	var long_text := "«" + "Pseudo expanded road access legend text ".repeat(5) + "»"
	for key in NEW_KEYS:
		for locale in ["en", "de"]:
			var template := str(WorldI18n.TABLES[locale].get(key, ""))
			var pseudo_len := maxi(
				template.length() + 2, ceili(float(template.length()) * 1.3)
			)
			if template.is_empty() or pseudo_len > 120:
				pseudo_ok = false
		pseudo_table[key] = long_text
	_check(pseudo_ok, "i18n_templates_pseudo_bound")
	_world.i18n.set_override_table(pseudo_table)
	_world._update_hud()
	_check(
		_world.heatmap_a11y.text.length() <= 120
		and _world.heatmap_a11y.accessibility_description.length() <= 120
		and _world.heatmap_a11y.accessibility_name.length() <= 120,
		"pseudo_a11y_bound"
	)
	_world.i18n.set_override_table({})
	_world._update_hud()
	_check(
		_status().contains(counts_text)
		and _world.heatmap_a11y.accessibility_description.length() <= 120,
		"pseudo_restore"
	)

	# Final read-only check after the full legend/i18n pass and close overlay.
	_check(_checksums() == before, "readonly_final")


func _checksums() -> String:
	return "|".join([
		str(_world.core.world_placement_checksum()),
		str(_world.core.road_checksum()),
		str(_world.core.construction_checksum()),
		str(_world.core.economy_checksum()),
		str(_world.core.population_checksum()),
		str(_world.core.traffic_state(SEED).get("checksum", "")),
	])
