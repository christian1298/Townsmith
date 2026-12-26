extends Node

## Headless contract for the Ctrl+V land value and rent panel (docs/100 B-63).
##
## Boots the real `world_placement.tscn` with two settlements: a good one with
## park zoning and school/police coverage (high band) and a noisy one next to
## industry and a road (low band). It drives the real bridge and panel:
##   - fresh bridge and empty world stay closed and neutral;
##   - Ctrl+V opens the modal; one row per settlement with band, rent total,
##     averaged signals, and ranked driver signals;
##   - EN/DE labels and bounded (<=200) a11y names differ and never leak keys;
##   - keyboard and pad focus rings move, B/Esc close, and modal swallowing
##     blocks F1/P/Ctrl+E;
##   - save/load keeps the land value store and its checksum;
##   - the 1 Hz open-panel refresh re-reads the bridge and a band drop toasts
##     once (deduped on the next tick);
##   - photo mode hides the panel and refuses opening while active.
##
## Run with `--headless`; prints exactly:
##   LAND_VALUE_UI status=ok checks=<n> open=1 rows=1 signals=1 pad=1 persist=1 i18n=1

const SEED := 2026

const WorldScene = preload("res://world_placement.tscn")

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
	# 1. A fresh bridge is closed and neutral: no fabricated values.
	var neutral_core = TownsmithCore.new()
	var neutral: Dictionary = neutral_core.land_value_state()
	_check(bool(neutral.get("ok", false)), "neutral.ok")
	_check(not bool(neutral.get("open", true)), "neutral.open")
	_check(int(neutral.get("count", -1)) == 0, "neutral.count")
	_check(float(neutral.get("land_value_total", -1.0)) == 0.0, "neutral.value_total")
	_check(float(neutral.get("rent_total", -1.0)) == 0.0, "neutral.rent_total")
	var ticked_neutral: Dictionary = neutral_core.land_value_tick(SEED)
	_check(bool(ticked_neutral.get("ok", false)), "neutral.tick_ok")
	_check(not bool(ticked_neutral.get("open", true)), "neutral.tick_open")

	# 2. Empty world panel baseline: empty text, no rows, no fabricated zeros.
	var empty_world = WorldScene.instantiate()
	add_child(empty_world)
	await get_tree().process_frame
	empty_world.set_process(false)
	empty_world.i18n.set_locale("en")
	var empty_panel = empty_world.land_value_panel
	if not _check(empty_panel != null, "setup.panel"):
		return _report()
	if not _check(not empty_panel.is_open(), "setup.closed"):
		return _report()
	_empty_key(empty_world, KEY_V, true)
	_check(empty_panel.is_open(), "neutral.open_panel")
	_check(empty_panel.title_text() == "Land value & rent", "neutral.title")
	_check(empty_panel.row_count() == 0 and empty_panel.empty_visible(), "neutral.rows")
	_check(
		empty_panel.summary_text() == "No land values assessed yet.",
		"neutral.summary"
	)
	_check(
		empty_panel.empty_text() == "No completed buildings. Complete a building to assess its land value.",
		"neutral.empty_text"
	)
	_check(empty_panel.hint_text().contains("Esc/B closes"), "neutral.hint")
	_check(empty_world.land_value_hud_line() == "Land value: —", "neutral.hud")
	var empty_snap: Dictionary = empty_world.land_value_snapshot()
	_check(bool(empty_snap.get("panel_open", false)), "neutral.snapshot_open")
	_check(int((empty_snap.get("model", {}) as Dictionary).get("count", -1)) == 0, "neutral.snapshot_count")
	_empty_key(empty_world, KEY_ESCAPE)
	_check(not empty_panel.is_open(), "neutral.esc_close")
	empty_world.queue_free()

	# 3. Real fixture: five completed buildings in two settlements.
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	var panel = _world.land_value_panel
	if not _check(panel != null, "fixture.panel"):
		return _report()
	if not _ensure_fixture():
		return _report()

	# 3b. Read-only per-cell query contract (parity with cached rows/overlay).
	if not _check(_land_value_cell_contract(), "cells.contract"):
		return _report()

	# 4. Ctrl+V opens the panel with one row per settlement.
	_key(KEY_V, true)
	_check(panel.is_open(), "open.ctrl_v")
	_check(panel.title_text() == "Land value & rent", "open.title")
	_check(not panel.empty_visible(), "open.not_empty")
	_check(panel.row_count() == 3, "rows.count")
	if panel.row_count() < 3:
		return _report()
	var good_row: Dictionary = _row_named(panel, GOOD_NAME)
	var bad_row: Dictionary = _row_named(panel, BAD_NAME)
	var outside_row: Dictionary = _row_named(panel, "Outside settlements")
	_check(
		not good_row.is_empty() and not bad_row.is_empty()
			and not outside_row.is_empty(),
		"rows.names"
	)
	if good_row.is_empty() or bad_row.is_empty() or outside_row.is_empty():
		return _report()
	_check(int(outside_row.get("count", 0)) == 2, "rows.outside_count")
	_check(str(good_row.get("band", "")) == "high", "rows.good_high")
	_check(float(good_row.get("average", 0.0)) > 1.25, "rows.good_average")
	_check(float(good_row.get("rent_total", 0.0)) > 0.0, "rows.good_rent")
	_check(int(good_row.get("count", 0)) == 1, "rows.good_count")
	_check(str(bad_row.get("band", "")) == "low", "rows.bad_low")
	_check(float(bad_row.get("average", 0.0)) < 0.85, "rows.bad_average")
	_check(float(bad_row.get("rent_total", 0.0)) > 0.0, "rows.bad_rent")
	_check(int(bad_row.get("count", 0)) == 2, "rows.bad_count")
	var good_drivers: Array = good_row.get("drivers", [])
	var bad_drivers: Array = bad_row.get("drivers", [])
	_check(
		good_drivers.has("coverage") and good_drivers.has("parks")
			and good_drivers.has("crime_safety"),
		"signals.good_drivers"
	)
	_check(
		bad_drivers.has("industry_proximity") and bad_drivers.has("road_noise"),
		"signals.bad_drivers"
	)
	var good_signals: Dictionary = good_row.get("signals", {})
	var bad_signals: Dictionary = bad_row.get("signals", {})
	_check(float(good_signals.get("park_share", 0.0)) > 0.9, "signals.good_park")
	_check(float(good_signals.get("school_coverage", 0.0)) > 0.9, "signals.good_school")
	_check(float(good_signals.get("police_coverage", 0.0)) > 0.9, "signals.good_police")
	_check(float(good_signals.get("crime_safety", 0.0)) > 0.9, "signals.good_safety")
	_check(float(bad_signals.get("industry_proximity", 0.0)) > 0.3, "signals.bad_industry")
	_check(float(bad_signals.get("road_noise", 0.0)) > 0.5, "signals.bad_road")
	_check(
		good_signals.size() == 11 and bad_signals.size() == 11,
		"signals.all_keys"
	)
	var good_text := str(good_row.get("text", ""))
	var bad_text := str(bad_row.get("text", ""))
	_check(good_text.contains("Good Hamlet") and good_text.contains("High"), "rows.good_text")
	_check(good_text.contains("Top drivers:") and good_text.contains("Coverage"), "rows.good_drivers_text")
	_check(good_text.contains("Parks"), "rows.good_parks_text")
	_check(bad_text.contains("Bad Hollow") and bad_text.contains("Low"), "rows.bad_text")
	_check(
		bad_text.contains("Industry proximity") and bad_text.contains("Road noise"),
		"rows.bad_drivers_text"
	)
	_check(
		panel.summary_text().contains("5 buildings")
			and panel.summary_text().contains("rent"),
		"rows.summary"
	)
	_check(panel.focused_action_id() == str(good_row.get("key", "")), "open.focus_first")
	var live: Label = panel.live_region()
	_check(
		live != null and live.modulate.a == 0.0
			and live.custom_minimum_size == Vector2(1.0, 1.0)
			and live.focus_mode == Control.FOCUS_NONE
			and live.mouse_filter == Control.MOUSE_FILTER_IGNORE
			and live.accessibility_live == 1,
		"open.live"
	)
	_check(_a11y_bounded(panel), "open.a11y_bounded")
	var a11y: Dictionary = panel.accessibility_snapshot()
	_check(
		not str(a11y.get("title", "")).is_empty()
			and str(a11y.get("description", "")).length() <= 200,
		"open.a11y_title"
	)

	# 5. Pad ring moves through rows and close; B closes and returns focus.
	var good_key := str(good_row.get("key", ""))
	var bad_key := str(bad_row.get("key", ""))
	var outside_key := str(outside_row.get("key", ""))
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(panel.focused_action_id() == bad_key, "pad.focus_row")
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(panel.focused_action_id() == outside_key, "pad.focus_outside")
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(panel.focused_action_id() == "copy", "pad.focus_copy")
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(panel.focused_action_id() == "export", "pad.focus_export")
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	_check(panel.focused_action_id() == "close", "pad.focus_close")
	_pad(_world, JOY_BUTTON_DPAD_UP)
	_check(panel.focused_action_id() == "export", "pad.focus_export_up")
	_pad(_world, JOY_BUTTON_DPAD_UP)
	_check(panel.focused_action_id() == "copy", "pad.focus_copy_up")
	_pad(_world, JOY_BUTTON_DPAD_UP)
	_check(panel.focused_action_id() == outside_key, "pad.focus_up")
	_pad(_world, JOY_BUTTON_B)
	_check(not panel.is_open(), "pad.close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "pad.no_pause")
	var owner: Control = _world.get_viewport().gui_get_focus_owner()
	_check(owner == _world._build_pad, "pad.focus_return")

	# 6. Keyboard open, modal swallowing, and Esc close.
	_key(KEY_V, true)
	_check(panel.is_open(), "keyboard.open")
	var dashboard_before: bool = _world.dashboard_visible
	var photo_before: bool = _world.photo_mode.is_active()
	_key(KEY_F1)
	_key(KEY_P)
	_key(KEY_E, true)
	_check(_world.dashboard_visible == dashboard_before, "modal.swallow_f1")
	_check(_world.photo_mode.is_active() == photo_before, "modal.swallow_p")
	_check(not (_world.events_panel != null and _world.events_panel.is_open()), "modal.swallow_ctrl_e")
	_key(KEY_DOWN)
	_check(panel.focused_action_id() == bad_key, "keyboard.down")
	_key(KEY_HOME)
	_check(panel.focused_action_id() == good_key, "keyboard.home")
	_key(KEY_ESCAPE)
	_check(not panel.is_open(), "keyboard.esc_close")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "keyboard.no_pause")
	owner = _world.get_viewport().gui_get_focus_owner()
	_check(owner == _world._build_pad, "keyboard.focus_return")

	# 7. EN/DE labels: row, band, driver, summary, title, and a11y differ.
	_key(KEY_V, true)
	_check(panel.is_open(), "i18n.open")
	var en_title: String = panel.title_text()
	var en_good: Dictionary = _row_named(panel, GOOD_NAME)
	_check(en_good.get("band_text", "") == "High", "i18n.en_band")
	_world.i18n.set_locale("de")
	_world._refresh_land_value_state(false)
	_check(panel.title_text() == "Grundstückswert & Miete", "i18n.de_title")
	_check(panel.title_text() != en_title, "i18n.title_differs")
	var de_good: Dictionary = _row_named(panel, GOOD_NAME)
	var de_bad: Dictionary = _row_named(panel, BAD_NAME)
	_check(de_good.get("band_text", "") == "Hoch", "i18n.de_band")
	_check(de_bad.get("band_text", "") == "Niedrig", "i18n.de_bad_band")
	var de_good_text := str(de_good.get("text", ""))
	_check(de_good_text.contains("Hauptfaktoren") and de_good_text.contains("Versorgung"), "i18n.de_drivers")
	_check(de_good_text.contains("Grundstückswert") == false, "i18n.de_row_text")
	_check(de_good_text != str(en_good.get("text", "")), "i18n.row_differs")
	_check(str(de_bad.get("text", "")).contains("Industrienähe"), "i18n.de_bad_drivers")
	var i18n_ok: bool = not de_good_text.contains("!base.ui.") \
		and not str(de_bad.get("text", "")).contains("!base.ui.") \
		and not panel.summary_text().contains("!base.ui.") \
		and not panel.title_text().contains("!base.ui.") \
		and str(de_good.get("a11y_name", "")).length() > 0 \
		and not str(de_good.get("a11y_name", "")).contains("!base.ui.") \
		and _a11y_bounded(panel)
	_world.i18n.set_locale("en")
	_world._refresh_land_value_state(false)
	_check(panel.title_text() == en_title, "i18n.back_en")
	_check(i18n_ok, "i18n.keys_and_a11y")

	# 8. Snapshot helper carries the HUD line and current model.
	var snap: Dictionary = _world.land_value_snapshot()
	_check(bool(snap.get("panel_open", false)), "snapshot.panel_open")
	_check(str(snap.get("hud", "")).contains("Land value"), "snapshot.hud")
	_check(str(snap.get("hud", "")).contains("rent"), "snapshot.hud_rent")
	_check(int((snap.get("model", {}) as Dictionary).get("count", 0)) == 5, "snapshot.count")

	# 9. Save/load keeps the land value store, totals, and checksum.
	var saved_checksum := str(_world.land_value_state_cache.get("checksum", ""))
	var saved_value := float(_world.land_value_state_cache.get("land_value_total", 0.0))
	var saved_rent := float(_world.land_value_state_cache.get("rent_total", 0.0))
	_key(KEY_ESCAPE)
	_check(not panel.is_open(), "persist.closed")
	_check(_world._save_world(false), "persist.save")
	var save_text := FileAccess.get_file_as_string(_world.save_path)
	_check(save_text.contains("\"land_values\""), "persist.file")
	# Mutate after the save so the load must restore the persisted store.
	_world.core.zone_erase(SEED, _park_cells())
	_world.core.service_remove_site(SEED, _good_work_a_id())
	_world.core.service_remove_site(SEED, _good_work_b_id())
	_check(_world._load_world(), "persist.load")
	_world._update_hud()
	var loaded_state: Dictionary = _world.core.land_value_state()
	_check(bool(loaded_state.get("open", false)), "persist.open")
	_check(str(loaded_state.get("checksum", "")) == saved_checksum, "persist.checksum")
	_check(
		absf(float(loaded_state.get("land_value_total", 0.0)) - saved_value) < 0.0001,
		"persist.value_total"
	)
	_check(
		absf(float(loaded_state.get("rent_total", 0.0)) - saved_rent) < 0.0001,
		"persist.rent_total"
	)
	_key(KEY_V, true)
	_check(panel.is_open(), "persist.reopen")
	_check(str(_world.land_value_state_cache.get("checksum", "")) == saved_checksum, "persist.reopen_checksum")
	var reloaded_good: Dictionary = _row_named(panel, GOOD_NAME)
	_check(str(reloaded_good.get("band", "")) == "high", "persist.band")
	_check(int(reloaded_good.get("count", 0)) == 1, "persist.rows")

	# 10. 1 Hz open-panel refresh and deduped drop-band toast.
	_world.campaign_toast.visible = false
	_world.campaign_toast_remaining = 0.0
	_world.land_value_refresh_accum = 0.0
	# Pause the simulation clock for this UI refresh check so no crime state is
	# lazily advanced while the fixture removes services (the tracked-crime
	# contract below drives the real bridge/crime store explicitly).
	_world.time_paused = true
	_world._process(0.5)
	_check(is_equal_approx(_world.land_value_refresh_accum, 0.5), "refresh.accumulates")
	_world.core.zone_erase(SEED, _park_cells())
	_world.core.service_remove_site(SEED, _good_work_a_id())
	_world.core.service_remove_site(SEED, _good_work_b_id())
	_world._process(0.51)
	_check(is_zero_approx(_world.land_value_refresh_accum), "refresh.reset")
	var dropped_good: Dictionary = _row_named(panel, GOOD_NAME)
	_check(str(dropped_good.get("band", "")) == "fair", "refresh.band_dropped")
	_check(
		float(dropped_good.get("average", 9.0)) < 1.25
			and float(dropped_good.get("average", 0.0)) >= 0.85,
		"refresh.average_dropped"
	)
	_check(
		not (dropped_good.get("drivers", []) as Array).has("coverage")
			and not (dropped_good.get("drivers", []) as Array).has("parks"),
		"refresh.drivers_cleared"
	)
	_check(_world.campaign_toast.visible, "toast.visible")
	_check(
		_world.campaign_toast.text.contains("Land value dropped in Good Hamlet")
			and _world.campaign_toast.text.contains("Fair"),
		"toast.text"
	)
	_world.campaign_toast.visible = false
	_world.campaign_toast_remaining = 0.0
	_world._process(1.01)
	_check(not _world.campaign_toast.visible, "toast.dedupe")
	_check(str(_row_named(panel, GOOD_NAME).get("band", "")) == "fair", "toast.still_fair")
	_world.time_paused = false

	# 11. Photo mode hides the panel and refuses opening while active.
	_key(KEY_ESCAPE)
	_check(not panel.is_open(), "photo.closed")
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(not panel.visible, "photo.hidden")
	_check(not _world._open_land_value_panel(), "photo.refuses_open")
	_check(_world._exit_photo_mode(), "photo.exit")
	_check(panel.visible, "photo.restored")

	# 12. Tracked per-settlement crime safety and land-value penalty policy.
	if not _check(_tracked_crime_contract(), "crime.contract"):
		_world.queue_free()
		_report()
		return
	_world.queue_free()
	_report()


func _tracked_crime_contract() -> bool:
	var core = _world.core
	var good_work_a_id: int = _good_work_a_id()
	var good_work_b_id: int = _good_work_b_id()
	if not _check(good_work_a_id >= 0 and good_work_b_id >= 0, "crime.work_ids"):
		return false
	if not _check(
		bool(core.service_add_site(SEED, good_work_a_id, "school").get("ok", false)),
		"crime.school"
	):
		return false
	if not _check(
		bool(core.service_add_site(SEED, good_work_b_id, "police").get("ok", false)),
		"crime.police"
	):
		return false
	core.services_refresh(SEED)
	var untracked: Dictionary = core.crime_state()
	_check(not bool(untracked.get("open", true)), "crime.untracked_open")
	_check(not bool(untracked.get("covered", true)), "crime.untracked_covered")
	_check(
		is_equal_approx(float(untracked.get("land_value_penalty", 0.0)), 1.0),
		"crime.untracked_penalty"
	)
	var baseline: Dictionary = core.land_value_tick(SEED)
	if not _check(
		bool(baseline.get("ok", false)) and bool(baseline.get("open", false)),
		"crime.baseline_tick"
	):
		return false
	var good_home_id := _placement_id_at(GOOD_HOME)
	var bad_home_id := _placement_id_at(BAD_HOME)
	var good_center := _placement_center(good_home_id)
	var bad_center := _placement_center(bad_home_id)
	if not _check(
		good_home_id >= 0 and bad_home_id >= 0
			and is_finite(good_center.x) and is_finite(good_center.y)
			and is_finite(bad_center.x) and is_finite(bad_center.y),
		"crime.placement_centers"
	):
		return false
	var baseline_row := _land_value_row(baseline, good_home_id)
	var baseline_work_row := _land_value_row(baseline, good_work_a_id)
	if not _check(
		not baseline_row.is_empty() and not baseline_work_row.is_empty(),
		"crime.baseline_rows"
	):
		return false
	var good_cx := roundf(good_center.x)
	var good_cz := roundf(good_center.y)
	var baseline_cell: Dictionary = core.land_value_cell(SEED, good_cx, good_cz)
	if not _check(
		bool(baseline_cell.get("ok", false))
			and bool(baseline_cell.get("available", false)),
		"crime.baseline_cell"
	):
		return false
	var baseline_signals: Dictionary = baseline_cell.get("signals", {})
	_check(not bool(baseline_cell.get("crime_tracked", true)), "crime.baseline_not_tracked")
	_check(
		str(baseline_cell.get("crime_safety_source", "")) == "police_coverage",
		"crime.baseline_source"
	)
	_check(
		is_equal_approx(float(baseline_cell.get("crime_land_value_penalty", 0.0)), 1.0),
		"crime.baseline_penalty"
	)
	var baseline_coverage := float(baseline_signals.get("police_coverage", 0.0))
	_check(baseline_coverage > 0.0, "crime.baseline_coverage")
	_check(
		float(baseline_signals.get("crime_safety", -1.0)) == baseline_coverage,
		"crime.baseline_proxy"
	)

	for _day in 30:
		core.crime_tick(SEED)
	var crime: Dictionary = core.crime_state()
	if not _check(
		bool(crime.get("open", false)) and bool(crime.get("covered", false)),
		"crime.tracked_open"
	):
		return false
	var rate := float(crime.get("rate", 0.0))
	var safety := float(crime.get("safety", 1.0))
	var penalty := float(crime.get("land_value_penalty", 1.0))
	_check(rate > 0.0 and rate <= 1.0, "crime.rate")
	_check(safety >= 0.0 and safety < 1.0, "crime.safety")
	_check(penalty > 0.0 and penalty < 1.0, "crime.penalty")
	var breakdown: Dictionary = core.crime_settlements_state(SEED)
	var good_breakdown := {}
	for row in breakdown.get("settlements", []):
		if row is Dictionary and str((row as Dictionary).get("name", "")) == GOOD_NAME:
			good_breakdown = row
			break
	if not _check(not good_breakdown.is_empty(), "crime.breakdown_row"):
		return false
	_check(str(good_breakdown.get("status", "")) == "tracked", "crime.breakdown_tracked")
	_check(
		is_equal_approx(float(good_breakdown.get("crime_safety", -1.0)), safety),
		"crime.breakdown_safety"
	)
	_check(
		is_equal_approx(
			float(good_breakdown.get("crime_land_value_penalty", -1.0)), penalty
		),
		"crime.breakdown_penalty"
	)

	# Read-only state and cell queries never tick, mutate, or open a cache.
	var before_readonly := _land_value_crime_checksums()
	for _index in 4:
		var readonly_state: Dictionary = core.land_value_state()
		var readonly_cell: Dictionary = core.land_value_cell(SEED, good_cx, good_cz)
		_check(
			bool(readonly_state.get("open", false))
				and bool(readonly_cell.get("available", false)),
			"crime.readonly_available"
		)
	_check(_land_value_crime_checksums() == before_readonly, "crime.readonly_checksums")

	# Refresh through tick so cached rows use the tracked safety and penalty.
	var tracked: Dictionary = core.land_value_tick(SEED)
	if not _check(
		bool(tracked.get("ok", false)) and bool(tracked.get("open", false)),
		"crime.tracked_tick"
	):
		return false
	var tracked_row := _land_value_row(tracked, good_home_id)
	var tracked_work_row := _land_value_row(tracked, good_work_a_id)
	if not _check(
		not tracked_row.is_empty() and not tracked_work_row.is_empty(),
		"crime.tracked_rows"
	):
		return false
	var tracked_value := float(tracked_row.get("value", -1.0))
	var baseline_value := float(baseline_row.get("value", -2.0))
	_check(tracked_value < baseline_value, "crime.value_lowered")
	var tracked_signals: Dictionary = tracked_row.get("signals", {})
	_check(
		absf(float(tracked_signals.get("crime_safety", -1.0)) - safety) < 0.000001,
		"crime.cached_safety"
	)
	_check(
		absf(
			float(tracked_signals.get("crime_safety", -1.0))
				- float(tracked_signals.get("police_coverage", -2.0))
		) > 0.0001,
		"crime.cached_safety_not_proxy"
	)
	_check(
		float(tracked_signals.get("police_coverage", -1.0)) == baseline_coverage,
		"crime.cached_police_kept"
	)
	var expected_score := clampf(_score_from_signals(tracked_signals) * penalty, 0.0, 3.0)
	_check(absf(tracked_value - expected_score) < 0.001, "crime.policy_multiplier")
	_check(
		float(tracked_work_row.get("value", -1.0))
			== float(baseline_work_row.get("value", -2.0)),
		"crime.untracked_row_unchanged"
	)
	var work_signals: Dictionary = tracked_work_row.get("signals", {})
	_check(
		float(work_signals.get("crime_safety", -1.0))
			== float(work_signals.get("police_coverage", -2.0)),
		"crime.untracked_proxy"
	)

	# Cached row and per-cell query parity at the placement centre.
	var tracked_cell: Dictionary = core.land_value_cell(SEED, good_cx, good_cz)
	if not _check(
		bool(tracked_cell.get("ok", false))
			and bool(tracked_cell.get("available", false)),
		"crime.cell_available"
	):
		return false
	_check(bool(tracked_cell.get("crime_tracked", false)), "crime.cell_tracked")
	_check(
		str(tracked_cell.get("crime_safety_source", "")) == "tracked",
		"crime.cell_source"
	)
	_check(
		is_equal_approx(
			float(tracked_cell.get("crime_land_value_penalty", 0.0)), penalty
		),
		"crime.cell_penalty"
	)
	_check(int(tracked_cell.get("placement_id", -1)) == good_home_id, "crime.cell_placement")
	_check(
		float(tracked_cell.get("score", -1.0)) == tracked_value,
		"crime.cell_score_parity"
	)
	_check(
		float(tracked_cell.get("score", -1.0))
			< float(baseline_cell.get("score", 10.0)),
		"crime.cell_lowered"
	)
	var cell_signals: Dictionary = tracked_cell.get("signals", {})
	_check(
		absf(float(cell_signals.get("crime_safety", -1.0)) - safety) < 0.000001,
		"crime.cell_safety"
	)
	_check(
		is_equal_approx(
			float(tracked_cell.get("rent_residential_per_m2_month", 0.0)),
			tracked_value * 12.0
		)
			and is_equal_approx(
				float(tracked_cell.get("rent_business_per_m2_month", 0.0)),
				tracked_value * 20.0
			),
		"crime.cell_rent_parity"
	)

	# Another settlement / outside settlement keeps the police fallback.
	var bad_cell: Dictionary = core.land_value_cell(
		SEED, roundf(bad_center.x), roundf(bad_center.y)
	)
	_check(
		bool(bad_cell.get("available", false))
			and not bool(bad_cell.get("crime_tracked", true))
			and str(bad_cell.get("crime_safety_source", "")) == "police_coverage"
			and is_equal_approx(
				float(bad_cell.get("crime_land_value_penalty", 0.0)), 1.0
			),
		"crime.other_settlement_fallback"
	)
	var bad_signals: Dictionary = bad_cell.get("signals", {})
	_check(
		float(bad_signals.get("crime_safety", -1.0))
			== float(bad_signals.get("police_coverage", -2.0)),
		"crime.other_settlement_proxy"
	)

	# The real Ctrl+V panel displays the tracked derived row and signal.
	var lv_panel = _world.land_value_panel
	if not _check(lv_panel != null, "crime.panel_available"):
		return false
	_key(KEY_V, true)
	_check(lv_panel.is_open(), "crime.panel_open")
	var displayed := _row_named(lv_panel, GOOD_NAME)
	_check(
		not displayed.is_empty()
			and absf(float(displayed.get("average", -1.0)) - tracked_value) < 0.0001,
		"crime.panel_value"
	)
	var displayed_signals: Dictionary = displayed.get("signals", {})
	_check(
		absf(float(displayed_signals.get("crime_safety", -1.0)) - safety) < 0.000001,
		"crime.panel_safety"
	)
	_check(
		str(displayed.get("drivers", [])).contains("crime_safety"),
		"crime.panel_driver"
	)
	_check(str(displayed.get("text", "")).contains("Crime safety"), "crime.panel_text")
	_key(KEY_ESCAPE)
	_check(not lv_panel.is_open(), "crime.panel_closed")

	# Save/load preserves the derived value/rent and crime state without
	# changing the save schema or bytes during read-only queries.
	var saved_checksum := str(tracked.get("checksum", ""))
	var saved_rent_total := float(tracked.get("rent_total", 0.0))
	var saved_crime_checksum := str(crime.get("checksum", ""))
	if not _check(_world._save_world(false), "crime.save"):
		return false
	var save_text := FileAccess.get_file_as_string(_world.save_path)
	_check(
		save_text.contains("\"land_values\"") and save_text.contains("\"crime\""),
		"crime.save_keys"
	)
	var text_before_queries := save_text
	for _index in 3:
		var state_after: Dictionary = core.land_value_state()
		var cell_after: Dictionary = core.land_value_cell(SEED, good_cx, good_cz)
		_check(
			bool(state_after.get("ok", false)) and bool(cell_after.get("ok", false)),
			"crime.readonly_after_save"
		)
	_check(
		FileAccess.get_file_as_string(_world.save_path) == text_before_queries,
		"crime.save_bytes_unchanged"
	)
	_check(
		bool(core.service_remove_site(SEED, good_work_b_id).get("ok", false)),
		"crime.mutate_remove_police"
	)
	if not _check(_world._load_world(), "crime.load"):
		return false
	_world._update_hud()
	var loaded_state: Dictionary = core.land_value_state()
	var loaded_crime: Dictionary = core.crime_state()
	var loaded_row := _land_value_row(loaded_state, good_home_id)
	if not _check(not loaded_row.is_empty(), "crime.loaded_row"):
		return false
	_check(str(loaded_state.get("checksum", "")) == saved_checksum, "crime.loaded_checksum")
	_check(
		absf(float(loaded_state.get("rent_total", 0.0)) - saved_rent_total) < 0.0001,
		"crime.loaded_rent_total"
	)
	_check(
		absf(float(loaded_row.get("value", -1.0)) - tracked_value) < 0.000001,
		"crime.loaded_value"
	)
	_check(
		str(loaded_crime.get("checksum", "")) == saved_crime_checksum,
		"crime.loaded_crime_checksum"
	)
	var loaded_cell: Dictionary = core.land_value_cell(SEED, good_cx, good_cz)
	_check(
		bool(loaded_cell.get("crime_tracked", false))
			and absf(float(loaded_cell.get("score", -1.0)) - tracked_value) < 0.000001
			and is_equal_approx(
				float(loaded_cell.get("crime_land_value_penalty", 0.0)), penalty
			),
		"crime.loaded_cell_parity"
	)
	return true


func _placement_center(placement_id: int) -> Vector2:
	var state: Dictionary = _world.core.world_placements()
	for item in state.get("placements", []):
		if not (item is Dictionary):
			continue
		if int((item as Dictionary).get("id", -1)) != placement_id:
			continue
		var center = (item as Dictionary).get("center", PackedFloat32Array())
		if center is PackedFloat32Array and (center as PackedFloat32Array).size() >= 3:
			return Vector2(float(center[0]), float(center[2]))
	return Vector2(NAN, NAN)


func _land_value_row(state: Dictionary, placement_id: int) -> Dictionary:
	for item in state.get("placements", []):
		if item is Dictionary \
				and int((item as Dictionary).get("placement_id", -1)) == placement_id:
			return item
	return {}


func _score_from_signals(signals: Dictionary) -> float:
	var raw := 1.0 \
		+ 0.25 * clampf(float(signals.get("school_coverage", 0.0)), 0.0, 1.0) \
		+ 0.25 * clampf(float(signals.get("clinic_coverage", 0.0)), 0.0, 1.0) \
		+ 0.20 * clampf(float(signals.get("fire_coverage", 0.0)), 0.0, 1.0) \
		+ 0.20 * clampf(float(signals.get("police_coverage", 0.0)), 0.0, 1.0) \
		+ 0.20 * clampf(float(signals.get("water_coverage", 0.0)), 0.0, 1.0) \
		+ 0.20 * clampf(float(signals.get("power_coverage", 0.0)), 0.0, 1.0) \
		+ 0.30 * clampf(float(signals.get("park_share", 0.0)), 0.0, 1.0) \
		+ 0.40 * clampf(float(signals.get("crime_safety", 0.0)), 0.0, 1.0) \
		- 0.60 * clampf(float(signals.get("industry_proximity", 0.0)), 0.0, 1.0) \
		- 0.40 * clampf(float(signals.get("road_noise", 0.0)), 0.0, 1.0) \
		- 0.50 * (1.0 - clampf(float(signals.get("condition", 0.0)), 0.0, 1.0))
	return clampf(raw, 0.0, 3.0)


func _land_value_crime_checksums() -> Dictionary:
	var land_value: Dictionary = _world.core.land_value_state()
	var crime: Dictionary = _world.core.crime_state()
	return {
		"placements": str(_world.core.world_placement_checksum()),
		"construction": str(_world.core.construction_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"population": str(_world.core.population_checksum()),
		"services": str(_world.core.services_checksum()),
		"utilities": str(_world.core.utilities_checksum()),
		"settlements": str(_world.core.settlement_checksum()),
		"zones": str(_world.core.zone_state(SEED).get("checksum", "")),
		"crime": str(crime.get("checksum", "")),
		"land_value": str(land_value.get("checksum", "")),
	}


func _is_hex16(text: String) -> bool:
	if text.length() != 16:
		return false
	for index in text.length():
		if not "0123456789abcdef".contains(text[index]):
			return false
	return true


func _land_value_cell_checksums() -> Dictionary:
	var land_value: Dictionary = _world.core.land_value_state()
	return {
		"placements": str(_world.core.world_placement_checksum()),
		"roads": str(_world.core.road_checksum()),
		"construction": str(_world.core.construction_checksum()),
		"economy": str(_world.core.economy_checksum()),
		"population": str(_world.core.population_checksum()),
		"services": str(_world.core.services_checksum()),
		"utilities": str(_world.core.utilities_checksum()),
		"zones": str(_world.core.zone_state(SEED).get("checksum", "")),
		"settlements": str(_world.core.settlement_checksum()),
		"land_value": str(land_value.get("checksum", "")),
	}


func _land_value_cell_contract() -> bool:
	_world._refresh_land_value_state(true)
	var core = _world.core
	var land_state: Dictionary = core.land_value_state()
	if not _check(bool(land_state.get("open", false)), "cells.cache_open"):
		return false
	var placements: Dictionary = core.world_placements()
	var placement_by_id := {}
	for placement in placements.get("placements", []):
		if placement is Dictionary:
			placement_by_id[int((placement as Dictionary).get("id", -1))] = placement
	var checksums_before := _land_value_cell_checksums()
	var rows = land_state.get("placements", [])
	if not _check(rows is Array and (rows as Array).size() == 5, "cells.rows"):
		return false
	var good_id := _placement_id_at(GOOD_HOME)
	var bad_id := _placement_id_at(BAD_HOME)
	var good_score := -1.0
	var bad_score := -1.0
	for raw_row in rows:
		if not (raw_row is Dictionary):
			continue
		var row: Dictionary = raw_row
		var placement_id := int(row.get("placement_id", -1))
		var placement = placement_by_id.get(placement_id, null)
		if not _check(placement is Dictionary, "cells.placement.%d" % placement_id):
			return false
		var center = (placement as Dictionary).get("center", null)
		if not _check(center is PackedFloat32Array or center is Array, "cells.center.%d" % placement_id):
			return false
		var cx := roundf(float(center[0]))
		var cz := roundf(float(center[2]))
		var cell: Dictionary = core.land_value_cell(SEED, cx, cz)
		if not _check(
			bool(cell.get("ok", false))
				and bool(cell.get("available", false))
				and int(cell.get("seed", -1)) == SEED
				and int(cell.get("placement_id", -1)) == placement_id
				and int(cell.get("cell_x", 999999)) == int(cx)
				and int(cell.get("cell_z", 999999)) == int(cz)
				and is_equal_approx(float(cell.get("cell_m", 0.0)), 1.0)
				and str(cell.get("reason", "x")) == ""
				and bool(cell.get("land_values_open", false)),
			"cells.shape.%d" % placement_id
		):
			return false
		var row_value := float(row.get("value", -1.0))
		if not _check(
			float(cell.get("score", -2.0)) == row_value
				and float(cell.get("value", -2.0)) == row_value
				and float(cell.get("rent_factor", -2.0)) == row_value,
			"cells.score.%d" % placement_id
		):
			return false
		if not _check(
			is_equal_approx(float(cell.get("rent_residential_per_m2_month", 0.0)), row_value * 12.0)
				and is_equal_approx(float(cell.get("rent_business_per_m2_month", 0.0)), row_value * 20.0),
			"cells.rent.%d" % placement_id
		):
			return false
		var row_signals: Dictionary = row.get("signals", {})
		var cell_signals: Dictionary = cell.get("signals", {})
		if not _check(
			cell_signals.size() == 11 and cell_signals.size() == row_signals.size(),
			"cells.signal_count.%d" % placement_id
		):
			return false
		for key in row_signals.keys():
			if not _check(
				float(cell_signals.get(key, -1.0)) == float(row_signals.get(key, -2.0)),
				"cells.signal.%d.%s" % [placement_id, str(key)]
			):
				return false
		var cell_checksum := str(cell.get("checksum", ""))
		var repeat: Dictionary = core.land_value_cell(SEED, cx, cz)
		if not _check(
			_is_hex16(cell_checksum)
				and str(repeat.get("checksum", "")) == cell_checksum
				and float(repeat.get("score", -2.0)) == row_value,
			"cells.deterministic.%d" % placement_id
		):
			return false
		if placement_id == good_id:
			good_score = row_value
		if placement_id == bad_id:
			bad_score = row_value
	if not _check(good_score > bad_score and good_score > 1.25 and bad_score < 0.85, "cells.high_low"):
		return false

	var neutral: Dictionary = core.land_value_cell(SEED, 900.0, 900.0)
	if not _check(
		bool(neutral.get("ok", false))
			and bool(neutral.get("available", false))
			and int(neutral.get("placement_id", 0)) == -1
			and float(neutral.get("score", -1.0)) == 1.0
			and is_equal_approx(float(neutral.get("rent_residential_per_m2_month", 0.0)), 12.0)
			and is_equal_approx(float(neutral.get("rent_business_per_m2_month", 0.0)), 20.0),
		"cells.neutral"
	):
		return false
	var neutral_signals: Dictionary = neutral.get("signals", {})
	if not _check(
		is_equal_approx(float(neutral_signals.get("condition", 0.0)), 1.0)
			and float(neutral_signals.get("school_coverage", 1.0)) == 0.0
			and float(neutral_signals.get("road_noise", 1.0)) == 0.0
			and float(neutral_signals.get("industry_proximity", 1.0)) == 0.0,
		"cells.neutral_signals"
	):
		return false

	for entry in [
		[SEED, 1.5, 0.0, "invalid_coordinate"],
		[SEED, NAN, 0.0, "invalid_coordinate"],
		[SEED, INF, 0.0, "invalid_coordinate"],
		[SEED, 1000001.0, 0.0, "coordinate_out_of_range"],
		[-1, 0.0, 0.0, "invalid_seed"],
		[SEED + 1, 0.0, 0.0, "seed_mismatch"],
	]:
		var rejected: Dictionary = core.land_value_cell(int(entry[0]), float(entry[1]), float(entry[2]))
		if not _check(
			not bool(rejected.get("ok", true))
				and str(rejected.get("error_code", "")) == str(entry[3]),
			"cells.reject.%s" % str(entry[3])
		):
			return false
	var neutral_core = TownsmithCore.new()
	var unloaded: Dictionary = neutral_core.land_value_cell(SEED, 0.0, 0.0)
	if not _check(
		bool(unloaded.get("ok", false))
			and not bool(unloaded.get("available", true))
			and str(unloaded.get("reason", "")) == "no_world"
			and unloaded.get("score", 0.0) == null,
		"cells.unloaded"
	):
		return false

	if not _check(_land_value_cell_checksums() == checksums_before, "cells.readonly"):
		return false
	if not _check(
		str(core.land_value_state().get("checksum", "")) == str(land_state.get("checksum", "")),
		"cells.cache_checksum"
	):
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
	var good_home_id := _placement_id_at(GOOD_HOME)
	var good_work_a_id := _placement_id_at(GOOD_WORK_A)
	var good_work_b_id := _placement_id_at(GOOD_WORK_B)
	var bad_home_id := _placement_id_at(BAD_HOME)
	var bad_work_id := _placement_id_at(BAD_WORK)
	_check(
		good_home_id >= 0 and good_work_a_id >= 0 and good_work_b_id >= 0
			and bad_home_id >= 0 and bad_work_id >= 0,
		"fixture.ids"
	)
	if good_home_id < 0 or good_work_a_id < 0 or good_work_b_id < 0:
		return false
	_remember_ids(good_work_a_id, good_work_b_id)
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


var _saved_good_work_a_id := -1
var _saved_good_work_b_id := -1


func _remember_ids(good_work_a_id: int, good_work_b_id: int) -> void:
	_saved_good_work_a_id = good_work_a_id
	_saved_good_work_b_id = good_work_b_id


func _good_work_a_id() -> int:
	return _saved_good_work_a_id


func _good_work_b_id() -> int:
	return _saved_good_work_b_id


func _park_cells() -> PackedInt32Array:
	var cells := PackedInt32Array()
	for x in range(PARK_X_MIN, PARK_X_MAX + 1):
		for z in range(PARK_Z_MIN, PARK_Z_MAX + 1):
			cells.append(x)
			cells.append(z)
	return cells


func _row_named(panel, settlement_name: String) -> Dictionary:
	for index in panel.row_count():
		var row: Dictionary = panel.row_info(index)
		if str(row.get("name", "")) == settlement_name:
			return row
	return {}


func _a11y_bounded(panel) -> bool:
	var snapshot: Dictionary = panel.accessibility_snapshot()
	if str(snapshot.get("title", "")).is_empty() \
			or str(snapshot.get("title", "")).length() > 200 \
			or str(snapshot.get("description", "")).length() > 200:
		return false
	for key in ["summary", "summary_description", "hint", "live"]:
		var value := str(snapshot.get(key, ""))
		if value.length() > 200:
			return false
	for action in snapshot.get("actions", []):
		if not (action is Dictionary):
			continue
		var name := str((action as Dictionary).get("name", ""))
		var description := str((action as Dictionary).get("description", ""))
		if name.is_empty() or name.length() > 200:
			return false
		if description.is_empty() or description.length() > 200:
			return false
	for row in snapshot.get("rows", []):
		if not (row is Dictionary):
			continue
		var name := str((row as Dictionary).get("name", ""))
		var description := str((row as Dictionary).get("description", ""))
		if name.is_empty() or name.length() > 200:
			return false
		if description.is_empty() or description.length() > 200:
			return false
	return true


func _key(code: int, ctrl: bool = false) -> void:
	_empty_key(_world, code, ctrl)


func _empty_key(world, code: int, ctrl: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	world._unhandled_input(event)


func _pad(world, button: int) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	world._input(event)


func _report() -> void:
	if _failures.is_empty():
		print(
			"LAND_VALUE_UI status=ok checks=%d open=1 rows=1 signals=1 pad=1 persist=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Land value smoke failed: " + ", ".join(_failures))
	print("LAND_VALUE_UI status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
