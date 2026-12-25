extends Node

## Headless contract for the Shift+V world land-value/rent overlay
## (docs/100 B-100, docs/101).
##
## Boots the real `world_placement.tscn` and drives the real world handler:
##   - a fresh world with no land-value cache opens empty, names the reason,
##     and closes with Esc/B without leaving the pause menu open;
##   - Ctrl+V keeps the existing modal panel and plain B still cycles the
##     starter when the overlay is closed;
##   - two settlements (good and noisy) produce band and rent pools with
##     deterministic colors, counts, legend, and bounded polite a11y;
##   - the 0.5 s refresh cadence consumes the accumulator, and opening,
##     refreshing, switching bands/rents, and closing leave every checksum
##     unchanged (including the land-value store checksum);
##   - HUD button, keyboard Shift+V, pad MISC4, and pad B toggle the overlay
##     and keep a valid focus owner; photo mode hides and restores the layer;
##   - EN/DE labels differ with no raw keys and stay inside the 120-character
##     pseudo-locale a11y bound.
##
## Run with `--headless`; prints exactly:
##   LAND_VALUE_OVERLAY status=ok checks=<n> bands=1 rent=1 legend=1 toggle=1 empty=1 readonly=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const LandValueOverlay = preload("res://land_value_overlay.gd")
const MenuSettings = preload("res://menu_settings.gd")
const Design = preload("res://ui_theme.gd")

const SEED := 2026
const A11Y_LIMIT := 120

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


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	await get_tree().process_frame
	await _run()


func _run() -> void:
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.time_paused = true
	_world._autosave_allowed = false
	_world._autosave_enabled = false
	_world.i18n.set_locale("en")
	_world._ensure_focus_owner()
	var overlay = _world.land_value_overlay
	if not _check(overlay != null, "setup.overlay"):
		return _report()
	if not _check(overlay is LandValueOverlay, "setup.type"):
		return _report()
	if not _check(_world.land_value_overlay_button != null, "setup.button"):
		return _report()
	if not _check(_world.land_value_overlay_mode_button != null, "setup.mode_button"):
		return _report()
	_check(not _world.land_value_overlay_visible, "setup.off_start")
	_check(not overlay.overlay_visible(), "setup.off_overlay")
	_check(not overlay.visible and not overlay._legend_panel.visible, "setup.hidden_nodes")
	_check(not _world.land_value_overlay_mode_button.visible, "setup.mode_button_hidden")
	_check(
		_world.land_value_overlay_button.focus_mode == Control.FOCUS_ALL
			and _world.land_value_overlay_button.is_visible_in_tree(),
		"setup.button_focusable"
	)

	# --- empty / no-land-value world: empty legend with a reason ------------
	_world._smoke_press_key(KEY_V, true)
	_check(_world.land_value_overlay_visible, "empty.chord_open")
	_check(overlay.overlay_visible() and overlay.visible, "empty.visible")
	_check(overlay._legend_panel.visible, "empty.legend_visible")
	var empty_state: Dictionary = overlay.state()
	_check(not bool(empty_state.get("available", true)), "empty.unavailable")
	_check(str(empty_state.get("state", "")) == "unavailable", "empty.state")
	_check(overlay.marker_count() == 0, "empty.no_markers")
	_check(overlay.empty_visible(), "empty.flag")
	_check(overlay.title_text() == "Land value overlay", "empty.title")
	_check(overlay.summary_text().contains("No land values yet"), "empty.summary_reason")
	_check(overlay.hint_text().contains("Shift+V") and overlay.hint_text().contains("Esc/B"), "empty.hint")
	_check(overlay.row_text("low") == "Low: —", "empty.low_dash")
	_check(overlay.row_text("fair") == "Fair: —", "empty.fair_dash")
	_check(overlay.row_text("high") == "High: —", "empty.high_dash")
	_check(_a11y_bounded(overlay.accessibility_snapshot()), "empty.a11y_bounded")
	var live: Label = overlay.live_region()
	_check(
		live != null and live.accessibility_live == 1
			and live.modulate.a == 0.0
			and live.focus_mode == Control.FOCUS_NONE
			and live.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"empty.live_region"
	)
	_check(overlay.last_announcement_kind() == "opened", "empty.announce_open")
	_check(overlay.legend_text().contains("Low: —"), "empty.legend_text")
	_check(not overlay.legend_text().contains("!base.ui."), "empty.no_raw_key")
	_check(Design.button_label(_world.land_value_overlay_button) == "Land values ON", "empty.button_text")
	_check(_world.land_value_overlay_mode_button.visible, "empty.mode_button_visible")
	_world._smoke_press_key(KEY_ESCAPE)
	_check(not _world.land_value_overlay_visible, "empty.esc_close")
	_check(not overlay.visible and not overlay._legend_panel.visible, "empty.esc_hidden")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "empty.esc_no_pause")
	_check(not _world.land_value_overlay_mode_button.visible, "empty.esc_mode_button_hidden")
	_check(_world._focus_owner_ok(), "empty.esc_focus_valid")
	_check(
		Design.button_label(_world.land_value_overlay_button) == "Land values",
		"empty.button_text_off"
	)

	# --- Ctrl+V still owns the modal panel; Shift+V never opens it ---------
	_world._smoke_press_key(KEY_V, false, false, true)
	_check(_world.land_value_panel.is_open(), "chords.ctrl_v_panel")
	_check(not _world.land_value_overlay_visible, "chords.ctrl_v_no_overlay")
	_world._smoke_press_key(KEY_ESCAPE)
	_check(not _world.land_value_panel.is_open(), "chords.panel_closed")
	_check(not _world.land_value_overlay_visible, "chords.still_overlay_closed")

	# --- real fixture: five completed buildings in two settlements ----------
	if not _ensure_fixture():
		return _report()
	_check(_world._refresh_land_value_state(true).size() > 0, "fixture.seed_state")
	var seeded: Dictionary = _world.core.land_value_state()
	_check(bool(seeded.get("open", false)) and int(seeded.get("count", 0)) == 5, "fixture.land_open")
	var baseline := _checksums()
	_check((baseline.get("placements", "") as String) != "", "baseline.checksums")

	# --- Shift+V opens the populated overlay in band mode -------------------
	_world._smoke_press_key(KEY_V, true)
	_check(_world.land_value_overlay_visible and overlay.visible, "bands.open")
	var band_state: Dictionary = overlay.state()
	_check(str(band_state.get("state", "")) == "ok", "bands.state")
	_check(overlay.marker_count() == 5, "bands.markers")
	_check(_world.land_value_overlay_mode_button.visible, "bands.mode_button")
	_check(
		overlay._mesh_instance.multimesh.instance_count == 5,
		"bands.pool_count"
	)
	var counts: Dictionary = overlay.counts()
	_check(
		int(counts.get("low", 0)) + int(counts.get("fair", 0)) + int(counts.get("high", 0)) == 5,
		"bands.count_sum"
	)
	_check(int(counts.get("high", 0)) >= 1, "bands.high_present")
	_check(int(counts.get("low", 0)) >= 1, "bands.low_present")
	var band_markers: Array = overlay.markers()
	var band_colors: Array = overlay.colors()
	var markers_ok := band_markers.size() == 5 and band_colors.size() == 5
	var seen_ids := {}
	for order in band_markers.size():
		var marker: Dictionary = band_markers[order]
		var pid := int(marker.get("placement_id", -1))
		var band := str(marker.get("band", ""))
		var level := str(marker.get("level", ""))
		var expected_color: Color = LandValueOverlay.LEVEL_COLORS.get(level, Color.BLACK)
		markers_ok = markers_ok and pid >= 0 and not seen_ids.has(pid)
		seen_ids[pid] = true
		markers_ok = markers_ok and band in ["low", "fair", "high"] and level == band
		markers_ok = markers_ok \
			and (marker.get("color", Color.BLACK) as Color).is_equal_approx(expected_color) \
			and (band_colors[order] as Color).is_equal_approx(expected_color)
		markers_ok = markers_ok \
			and float(marker.get("width", 0.0)) >= LandValueOverlay.MIN_MARKER_M \
			and float(marker.get("depth", 0.0)) >= LandValueOverlay.MIN_MARKER_M
	_check(markers_ok, "bands.markers_valid")
	# Legend names the title, count, three band rows with matching counts, hint.
	var legend: String = overlay.legend_text()
	_check(legend.contains("Land value overlay"), "legend.title")
	_check(legend.contains("5 buildings"), "legend.count")
	_check(legend.contains("average"), "legend.average")
	_check(legend.contains("Low: %d" % int(counts.get("low", -1))), "legend.low_row")
	_check(legend.contains("Fair: %d" % int(counts.get("fair", -1))), "legend.fair_row")
	_check(legend.contains("High: %d" % int(counts.get("high", -1))), "legend.high_row")
	_check(legend.contains("Shift+V or Esc/B to close"), "legend.hint")
	_check(overlay.row_text("low") == "Low: %d" % int(counts.get("low", -1)), "legend.row_low")
	_check(overlay.row_text("high") == "High: %d" % int(counts.get("high", -1)), "legend.row_high")
	_check(not legend.contains("!base.ui."), "legend.no_raw_key")
	_check(_a11y_bounded(overlay.accessibility_snapshot()), "legend.a11y_bounded")
	_check(overlay.last_announcement_kind() == "opened", "legend.announce_open")
	_check(not overlay.last_announcement().is_empty(), "legend.announce_text")
	_check(overlay.announce_count() >= 1, "legend.announce_count")

	# --- rent mode cycles by the focusable mode button ----------------------
	_check(LandValueOverlay.rent_level_for(10.0, 100.0) == "low", "rent.class_low")
	_check(LandValueOverlay.rent_level_for(100.0, 100.0) == "fair", "rent.class_fair")
	_check(LandValueOverlay.rent_level_for(200.0, 100.0) == "high", "rent.class_high")
	_check(LandValueOverlay.band_for_value(0.8) == "low", "band.class_low")
	_check(LandValueOverlay.band_for_value(1.0) == "fair", "band.class_fair")
	_check(LandValueOverlay.band_for_value(1.5) == "high", "band.class_high")
	_world.land_value_overlay_mode_button.pressed.emit()
	_check(overlay.mode() == LandValueOverlay.MODE_RENT, "rent.mode")
	_check(Design.button_label(_world.land_value_overlay_mode_button) == "Show land value", "rent.mode_button_text")
	var rent_state: Dictionary = overlay.state()
	_check(str(rent_state.get("mode", "")) == "rent", "rent.state_mode")
	_check(overlay.summary_text().contains("average rent"), "rent.summary")
	_check(overlay.row_text("low").contains("rent"), "rent.low_row")
	_check(overlay.row_text("high").contains("rent"), "rent.high_row")
	var rent_counts: Dictionary = overlay.counts()
	_check(
		int(rent_counts.get("low", 0)) + int(rent_counts.get("fair", 0)) + int(rent_counts.get("high", 0)) == 5,
		"rent.count_sum"
	)
	var rent_markers: Array = overlay.markers()
	var rent_colors: Array = overlay.colors()
	var rent_ok := rent_markers.size() == 5 and rent_colors.size() == 5
	for order in rent_markers.size():
		var marker: Dictionary = rent_markers[order]
		var rent_level := str(marker.get("rent_level", ""))
		var level := str(marker.get("level", ""))
		var expected_color: Color = LandValueOverlay.LEVEL_COLORS.get(level, Color.BLACK)
		rent_ok = rent_ok and rent_level in ["low", "fair", "high"] and level == rent_level
		rent_ok = rent_ok \
			and (marker.get("color", Color.BLACK) as Color).is_equal_approx(expected_color) \
			and (rent_colors[order] as Color).is_equal_approx(expected_color)
	_check(rent_ok, "rent.markers_valid")
	_check(overlay.last_announcement_kind() == "mode_rent", "rent.announce")
	_world.land_value_overlay_mode_button.pressed.emit()
	_check(overlay.mode() == LandValueOverlay.MODE_BAND, "bands.mode_back")
	_check(overlay.last_announcement_kind() == "mode_band", "bands.mode_announce")
	_check(Design.button_label(_world.land_value_overlay_mode_button) == "Show rent", "bands.mode_button_text")

	# --- 0.5 s refresh cadence and deterministic geometry -------------------
	_world.land_value_overlay_refresh_accum = 0.0
	var before_count: int = _world.refresh_count("land_value_overlay")
	_world._process(0.25)
	_check(is_equal_approx(_world.land_value_overlay_refresh_accum, 0.25), "cadence.accumulates")
	_check(_world.refresh_count("land_value_overlay") == before_count, "cadence.no_subsecond")
	_world._process(0.26)
	_check(is_zero_approx(_world.land_value_overlay_refresh_accum), "cadence.resets")
	_check(_world.refresh_count("land_value_overlay") == before_count + 1, "cadence.refreshes")
	var signature := _signature(overlay)
	_world._refresh_land_value_overlay()
	_check(_signature(overlay) == signature, "refresh.stable")

	# --- read-only: every checksum is unchanged across the whole flow -------
	var after_flow := _checksums()
	_check(_checksums_equal(baseline, after_flow), "readonly.checksums")
	_check(str(after_flow.get("land_value", "")) == str(baseline.get("land_value", "")), "readonly.land_checksum")

	# --- HUD button, chord, Esc/B, plain B, and focus return ----------------
	_world.land_value_overlay_button.grab_focus()
	_check(_world.land_value_overlay_button.has_focus(), "toggle.button_focus")
	_world.land_value_overlay_button.pressed.emit()
	_check(not _world.land_value_overlay_visible, "toggle.button_close")
	_check(overlay.last_announcement_kind() == "closed", "toggle.closed_announce")
	_check(not overlay.visible and not _world.land_value_overlay_mode_button.visible, "toggle.button_hidden")
	_check(_world._focus_owner_ok(), "toggle.focus_valid")
	_world.land_value_overlay_button.pressed.emit()
	_check(_world.land_value_overlay_visible and overlay.visible, "toggle.button_open")
	_check(overlay.marker_count() == 5, "toggle.button_restores")
	_world._smoke_press_key(KEY_V, true)
	_check(not _world.land_value_overlay_visible, "toggle.chord_close")
	_world._smoke_press_key(KEY_V, true)
	_check(_world.land_value_overlay_visible, "toggle.chord_open")
	_world._smoke_press_key(KEY_ESCAPE)
	_check(not _world.land_value_overlay_visible, "toggle.esc_close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "toggle.esc_no_pause")
	_check(_world._focus_owner_ok(), "toggle.esc_focus_valid")
	_world._smoke_press_key(KEY_V, true)
	_check(_world.land_value_overlay_visible, "toggle.b_reopen")
	var starter_before: int = _world.starter_index
	_world._smoke_press_key(KEY_B)
	_check(not _world.land_value_overlay_visible, "toggle.b_close")
	_check(_world.starter_index == starter_before, "toggle.b_no_cycle")
	_check(_world._focus_owner_ok(), "toggle.b_focus_valid")
	# With the overlay closed, plain B still cycles the starter slot.
	_world._smoke_press_key(KEY_B)
	_check(_world.starter_index != starter_before, "toggle.b_normal_cycle")

	# --- pad MISC4 / pad action / pad B -------------------------------------
	_world._ensure_focus_owner()
	_check(_world._dispatch_gamepad("land_value_overlay"), "pad.dispatch_open")
	_check(_world.land_value_overlay_visible, "pad.open")
	_check(_world._dispatch_gamepad("land_value_overlay"), "pad.dispatch_close")
	_check(not _world.land_value_overlay_visible, "pad.closed")
	var misc_event := InputEventJoypadButton.new()
	misc_event.button_index = JOY_BUTTON_MISC4
	misc_event.pressed = true
	_world._input(misc_event)
	_check(_world.land_value_overlay_visible, "pad.misc3_open")
	_check(_world._dispatch_gamepad("ui_cancel"), "pad.b_close")
	_check(not _world.land_value_overlay_visible, "pad.b_closed")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "pad.b_no_pause")
	_check(_world._focus_owner_ok(), "pad.focus_valid")

	# --- photo mode hides and restores the layer and HUD buttons ------------
	_world._smoke_press_key(KEY_V, true)
	_check(_world.land_value_overlay_visible, "photo.open")
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(
		not overlay.visible and not overlay._legend_panel.visible
			and not overlay._legend_layer.visible
			and not _world.land_value_overlay_button.visible
			and not _world.land_value_overlay_mode_button.visible,
		"photo.hidden"
	)
	_check(not _world._toggle_land_value_overlay(), "photo.toggle_refused")
	_check(not _world._dispatch_gamepad("land_value_overlay"), "photo.pad_refused")
	_check(_world.land_value_overlay_visible, "photo.logical_state_kept")
	_check(_world._exit_photo_mode(), "photo.exit")
	_check(
		overlay.visible and overlay._legend_panel.visible
			and _world.land_value_overlay_button.visible
			and _world.land_value_overlay_mode_button.visible
			and overlay.marker_count() == 5,
		"photo.restored"
	)
	_check(_checksums_equal(baseline, _checksums()), "photo.readonly")

	# --- EN/DE labels, bounded a11y, pseudo budget ---------------------------
	_world._refresh_land_value_overlay()
	var en_title: String = overlay.title_text()
	var en_summary: String = overlay.summary_text()
	var en_low: String = overlay.row_text("low")
	var en_hint: String = overlay.hint_text()
	var en_button: String = Design.button_label(_world.land_value_overlay_button)
	var en_mode_button: String = Design.button_label(_world.land_value_overlay_mode_button)
	var en_live: String = overlay.last_announcement()
	var i18n_ok := true
	_world.i18n.set_locale("de")
	_world._refresh_land_value_overlay()
	var de_title: String = overlay.title_text()
	var de_summary: String = overlay.summary_text()
	var de_low: String = overlay.row_text("low")
	var de_hint: String = overlay.hint_text()
	var de_button: String = Design.button_label(_world.land_value_overlay_button)
	var de_mode_button: String = Design.button_label(_world.land_value_overlay_mode_button)
	var de_legend: String = overlay.legend_text()
	i18n_ok = _check(de_title == "Grundstückswert-Overlay" and de_title != en_title, "i18n.de_title") and i18n_ok
	i18n_ok = _check(de_summary != en_summary and de_summary.contains("Gebäude") and de_summary.contains("Schnitt"), "i18n.de_summary") and i18n_ok
	i18n_ok = _check(de_low != en_low and de_low.contains("Niedrig"), "i18n.de_low") and i18n_ok
	i18n_ok = _check(de_hint != en_hint and de_hint.contains("Umschalt+V") and de_hint.contains("Esc/B"), "i18n.de_hint") and i18n_ok
	i18n_ok = _check(de_button != en_button and de_button.contains("Werte"), "i18n.de_button") and i18n_ok
	i18n_ok = _check(de_mode_button != en_mode_button and de_mode_button == "Miete zeigen", "i18n.de_mode_button") and i18n_ok
	i18n_ok = _check(not de_legend.contains("!base.ui."), "i18n.de_no_raw_key") and i18n_ok
	i18n_ok = _check(_a11y_bounded(overlay.accessibility_snapshot()), "i18n.de_a11y") and i18n_ok
	_world.i18n.set_locale("en")
	_world._refresh_land_value_overlay()
	i18n_ok = _check(overlay.title_text() == en_title and overlay.hint_text() == en_hint, "i18n.restore") and i18n_ok
	i18n_ok = _check(overlay.row_text("low") == en_low and overlay.legend_text().contains(en_summary), "i18n.restore_rows") and i18n_ok
	i18n_ok = _check(_pseudo_bounded([en_title, en_summary, en_low, en_hint, en_button, en_mode_button, en_live]), "i18n.pseudo_budget") and i18n_ok
	i18n_ok = _check(_pseudo_snapshot_bounded(overlay.accessibility_snapshot()), "i18n.pseudo_snapshot") and i18n_ok
	_check(i18n_ok, "i18n.all")

	# --- Reduced motion: static overlay toggles in the same call ------------
	var reduced_before: bool = MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	_world._smoke_press_key(KEY_V, true)
	_check(not _world.land_value_overlay_visible and not overlay.visible, "reduced.close_instant")
	_world._smoke_press_key(KEY_V, true)
	_check(_world.land_value_overlay_visible and overlay.visible and overlay.marker_count() == 5, "reduced.open_instant")
	MenuSettings.apply_reduced_motion(reduced_before)
	_world._smoke_press_key(KEY_V, true)
	_check(not _world.land_value_overlay_visible, "final.closed")
	_check(_checksums_equal(baseline, _checksums()), "final.readonly")
	_report()


func _checksums() -> Dictionary:
	var land_value: Dictionary = _world.core.land_value_state()
	return {
		"placements": str(_world.core.world_placement_checksum()),
		"construction": str(_world.core.construction_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"population": str(_world.core.population_checksum()),
		"services": str(_world.core.services_checksum()),
		"utilities": str(_world.core.utilities_checksum()),
		"settlements": str(_world.core.settlement_checksum()),
		"land_value": str(land_value.get("checksum", "")),
	}


func _checksums_equal(a: Dictionary, b: Dictionary) -> bool:
	if a.size() != b.size():
		return false
	for key in a.keys():
		if str(a.get(key, "")) != str(b.get(key, "")):
			return false
	return true


func _signature(overlay) -> String:
	var parts: PackedStringArray = PackedStringArray()
	for marker in overlay.markers():
		parts.append("%d:%s:%s:%.4f:%.4f" % [
			int(marker.get("placement_id", -1)),
			str(marker.get("band", "")),
			str(marker.get("rent_level", "")),
			float(marker.get("x", 0.0)),
			float(marker.get("z", 0.0)),
		])
	return ";".join(parts)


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


func _pseudo_bounded(values: Array) -> bool:
	for value in values:
		if _pseudo_len(str(value)) > A11Y_LIMIT:
			return false
	return true


func _pseudo_snapshot_bounded(snapshot: Dictionary) -> bool:
	for key in ["panel", "panel_description", "live", "live_description"]:
		if _pseudo_len(str(snapshot.get(key, ""))) > A11Y_LIMIT:
			return false
	for row in snapshot.get("rows", []):
		if not (row is Dictionary):
			return false
		if _pseudo_len(str((row as Dictionary).get("name", ""))) > A11Y_LIMIT:
			return false
		if _pseudo_len(str((row as Dictionary).get("description", ""))) > A11Y_LIMIT:
			return false
	return true


func _a11y_bounded(snapshot: Dictionary) -> bool:
	for key in ["panel", "panel_description", "live", "live_description"]:
		var value := str(snapshot.get(key, ""))
		if value.is_empty() or value.length() > A11Y_LIMIT:
			return false
		if value.contains("!base.ui."):
			return false
	var rows = snapshot.get("rows", [])
	if not (rows is Array) or (rows as Array).is_empty():
		return false
	for row in rows:
		if not (row is Dictionary):
			return false
		var name := str((row as Dictionary).get("name", ""))
		var description := str((row as Dictionary).get("description", ""))
		if name.is_empty() or name.length() > A11Y_LIMIT or name.contains("!base.ui."):
			return false
		if description.is_empty() or description.length() > A11Y_LIMIT \
				or description.contains("!base.ui."):
			return false
	return int(snapshot.get("live_level", 0)) == 1


func _report() -> void:
	if _failures.is_empty():
		print(
			"LAND_VALUE_OVERLAY status=ok checks=%d bands=1 rent=1 legend=1 toggle=1 empty=1 readonly=1 pad=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Land value overlay smoke failed: " + ", ".join(_failures))
	print("LAND_VALUE_OVERLAY status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
