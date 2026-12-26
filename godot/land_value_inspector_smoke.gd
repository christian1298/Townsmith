extends Node

## Headless contract for the read-only land-value cell hover/click inspector
## (docs/57 §5.1, docs/101).
##
## Covers:
##   - pure normalized builder missing/non-finite/malformed field markers
##     without fabricated zeros, honest unavailable/error states, and all 11
##     signal keys;
##   - real F7 Land value heatmap and standalone Shift+V overlay activation,
##     pointer hover resolving whole-metre cells (placement centres and open
##     ground), direct bridge parity for score/band/rent factor/rents/11
##     signals/placement id/checksum;
##   - click pin/unpin/close, focusable Pin/Close controls, Esc/B/pad cancel
##     closing a pinned inspector before the overlay, and unchanged placement
##     and mouse-tool behavior;
##   - throttle (at most one resolution per 0.15 s), duplicate-cell coalescing,
##     bounded LRU cache hits/cap, and no re-query of the same cell;
##   - ignoring hover over blocking HUD controls, pause menu, modals, and
##     active tools, plus unavailable/error/method-missing bridge paths;
##   - compact panel clamped inside the viewport at 100% and 200% logical
##     scale, theme token replay, photo-mode hide/restore, Reduced motion;
##   - EN/DE localization, RTL shell with LTR data rows, bounded <=120-char
##     polite live/accessibility text after pseudo expansion;
##   - unchanged land/placement/road/construction/economy/population/services/
##     utilities/settlement/traffic checksums and save bytes throughout.
##
## Run headless; prints exactly:
##   LAND_VALUE_INSPECTOR status=ok checks=<n> hover=1 click=1 pin=1 throttle=1 cache=1 bounds=1 missing=1 a11y=1 rtl=1 photo=1 readonly=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const LandValueInspector = preload("res://land_value_inspector.gd")
const LandValueHeatmap = preload("res://land_value_heatmap.gd")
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
const INVALID_CELL := Vector2i(-999999999, -999999999)

const NEW_KEYS := [
	"base.ui.land_value.inspector.title",
	"base.ui.land_value.inspector.pinned",
	"base.ui.land_value.inspector.hover",
	"base.ui.land_value.inspector.state_ok",
	"base.ui.land_value.inspector.state_unavailable",
	"base.ui.land_value.inspector.state_error",
	"base.ui.land_value.inspector.coord",
	"base.ui.land_value.inspector.placement",
	"base.ui.land_value.inspector.open_ground",
	"base.ui.land_value.inspector.building",
	"base.ui.land_value.inspector.score",
	"base.ui.land_value.inspector.rent_factor",
	"base.ui.land_value.inspector.rent_residential",
	"base.ui.land_value.inspector.rent_business",
	"base.ui.land_value.inspector.signals",
	"base.ui.land_value.inspector.missing_marker",
	"base.ui.land_value.inspector.reason_missing",
	"base.ui.land_value.inspector.reason_non_finite",
	"base.ui.land_value.inspector.reason_invalid",
	"base.ui.land_value.inspector.signal.school_coverage",
	"base.ui.land_value.inspector.signal.clinic_coverage",
	"base.ui.land_value.inspector.signal.fire_coverage",
	"base.ui.land_value.inspector.signal.police_coverage",
	"base.ui.land_value.inspector.signal.water_coverage",
	"base.ui.land_value.inspector.signal.power_coverage",
	"base.ui.land_value.inspector.signal.park_share",
	"base.ui.land_value.inspector.signal.crime_safety",
	"base.ui.land_value.inspector.signal.industry_proximity",
	"base.ui.land_value.inspector.signal.road_noise",
	"base.ui.land_value.inspector.signal.condition",
	"base.ui.land_value.inspector.band_low",
	"base.ui.land_value.inspector.band_fair",
	"base.ui.land_value.inspector.band_high",
	"base.ui.land_value.inspector.pin",
	"base.ui.land_value.inspector.unpin",
	"base.ui.land_value.inspector.close",
	"base.ui.land_value.inspector.pin_desc",
	"base.ui.land_value.inspector.close_desc",
	"base.ui.land_value.inspector.a11y_name",
	"base.ui.land_value.inspector.a11y_desc",
	"base.ui.land_value.inspector.live",
	"base.ui.land_value.inspector.announce_hover",
	"base.ui.land_value.inspector.announce_hover_unavailable",
	"base.ui.land_value.inspector.announce_pinned",
	"base.ui.land_value.inspector.announce_unpinned",
	"base.ui.land_value.inspector.announce_closed",
	"base.ui.land_value.inspector.hint",
]


class FakeErrorCore extends RefCounted:
	var code := "seed_mismatch"

	func land_value_cell(_seed: int, _cell_x: float, _cell_z: float) -> Dictionary:
		return {"ok": false, "error_code": code}

	func world_height_at(_seed: int, _x: float, _z: float) -> float:
		return 0.0


class FakeNoCellCore extends RefCounted:
	func world_height_at(_seed: int, _x: float, _z: float) -> float:
		return 0.0


var _checks := 0
var _failures: PackedStringArray = []
var _world
var _inspector


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	get_window().size = Vector2i(1920, 1080)
	await get_tree().process_frame
	await _run()
	_report()


func _run() -> void:
	_test_pure_builder()
	await _test_missing_markers_ui()

	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	await get_tree().process_frame
	if not _check(_world != null and _world.has_method("_land_value_inspector_pointer_motion"), "setup.world"):
		return
	if not _check(_world.core != null, "setup.core"):
		return
	_world.set_process(false)
	_world.time_paused = true
	_world._autosave_allowed = false
	_world._autosave_enabled = false
	_world.i18n.set_locale("en")
	_world._ensure_focus_owner()
	_inspector = _world.land_value_inspector
	if not _check(_inspector != null and _inspector is LandValueInspector, "setup.inspector"):
		return
	_check(_world._photo_hud_items().has(_inspector), "setup.photo_items")
	_check(not _inspector.is_active() and not _inspector.visible, "setup.inactive_start")
	_check(_inspector._pin_button.focus_mode == Control.FOCUS_ALL \
			and _inspector._pin_button.mouse_filter == Control.MOUSE_FILTER_STOP \
			and _inspector._close_button.focus_mode == Control.FOCUS_ALL \
			and _inspector._close_button.mouse_filter == Control.MOUSE_FILTER_STOP,
		"setup.focusable_controls")
	var off_motion := _motion_event(Vector2(400, 300))
	_world._input(off_motion)
	_world._step_land_value_inspector(0.0)
	_check(int(_inspector.counters().get("queries", -1)) == 0 \
			and not _inspector.panel_visible(), "setup.ignored_when_overlay_off")

	# --- fixture + baseline -------------------------------------------------
	if not _ensure_fixture():
		return
	_check(_world._refresh_land_value_state(true).size() > 0, "fixture.seed_state")
	var seeded: Dictionary = _world.core.land_value_state()
	_check(bool(seeded.get("open", false)) and int(seeded.get("count", 0)) == 5, "fixture.land_open")
	var baseline := _checksums()
	var save_base := OS.get_user_data_dir().path_join("world_land_value_inspector_smoke")
	DirAccess.make_dir_recursive_absolute(save_base)
	var save_before_path := save_base.path_join("before.json")
	var save_before: Dictionary = _world.core.world_save(save_before_path)
	_check(bool(save_before.get("ok", false)), "baseline.save_before")
	var baseline_save_bytes := FileAccess.get_file_as_string(save_before_path)
	var placements_before: int = _world.core.world_placement_count()

	# --- open F7 Land value through the real metric cycle --------------------
	if not _show_metric("land_value"):
		return
	_check(_world.heatmap_visible and _world.heatmap_metric == "land_value", "hover.heatmap_open")
	_check(_inspector.is_active() and _inspector.visible, "hover.inspector_active")

	var placement: Dictionary = _first_placement()
	if not _check(not placement.is_empty(), "fixture.placement"):
		return
	var center: PackedFloat32Array = placement.get("center", PackedFloat32Array())
	var home_cell := Vector2i(roundi(float(center[0])), roundi(float(center[2])))
	var open_cell := _find_open_cell(home_cell)
	if not _check(open_cell != INVALID_CELL, "fixture.open_cell"):
		return
	_check(_world._land_value_inspector_screen_cell(_screen_for_cell(home_cell, true)).get("cell", INVALID_CELL) == home_cell,
		"hover.placement_hit_cell")
	_check(_world._land_value_inspector_screen_cell(_screen_for_cell(open_cell, false)).get("cell", INVALID_CELL) == open_cell,
		"hover.open_hit_cell")

	# Hover resolves only on step, then parity with a direct bridge query.
	var c0: Dictionary = _inspector.counters()
	_world._input(_motion_event(_screen_for_cell(home_cell, true)))
	_check(int(_inspector.counters().get("queries", -1)) == int(c0.get("queries", 0)),
		"hover.request_does_not_query_sync")
	_check(_inspector.counters().get("pending", [0, 0]) == [home_cell.x, home_cell.y],
		"hover.pending_cell")
	_world._step_land_value_inspector(0.0)
	var after_home: Dictionary = _inspector.counters()
	_check(int(after_home.get("queries", -1)) == int(c0.get("queries", 0)) + 1,
		"hover.step_queries_once")
	_check(_inspector.panel_visible() and not _inspector.has_pin(), "hover.tooltip_visible")
	_check(_inspector.resolved_cell() == home_cell, "hover.resolved_home")
	_check(str(_inspector.last_announcement_kind()) == "hover", "hover.announce_kind")
	_check(_parity_with_direct(home_cell, true), "hover.parity_placement")
	var hover_text: String = _inspector.visible_text()
	_check(hover_text.contains("Land value cell") and hover_text.contains("Available"),
		"hover.text_title_state")
	_check(hover_text.contains("Building #%d" % int(_direct(home_cell).get("placement_id", -2))),
		"hover.text_placement")
	_check(hover_text.contains("1.") or hover_text.contains("0.") or hover_text.contains("2."),
		"hover.text_score_present")
	_check(_inspector.a11y_snapshot_ok(), "hover.a11y_bounded")
	_check(_inspector.panel_rect_inside_viewport(), "hover.bounds")
	var panel_center: Vector2 = _inspector.panel_rect().get_center()
	_world._input(_motion_event(panel_center))
	_world._step_land_value_inspector(0.0)
	_check(_inspector.panel_visible() and _inspector.resolved_cell() == home_cell,
		"hover.panel_self_ignored")

	# Same cell: no re-query, coalesced counter increments.
	_world._input(_motion_event(_screen_for_cell(home_cell, true)))
	_world._step_land_value_inspector(0.0)
	var after_same: Dictionary = _inspector.counters()
	_check(int(after_same.get("queries", -1)) == int(after_home.get("queries", 0)),
		"hover.same_cell_no_requery")
	_check(int(after_same.get("coalesced", -1)) >= 1, "hover.coalesced")

	# Throttle: next cell waits for the interval, then resolves; open ground.
	_world._input(_motion_event(_screen_for_cell(open_cell, false)))
	_world._step_land_value_inspector(0.01)
	var throttled: Dictionary = _inspector.counters()
	_check(int(throttled.get("queries", -1)) == int(after_home.get("queries", 0)),
		"throttle.no_query_inside_interval")
	_check(int(throttled.get("throttled", -1)) >= 1, "throttle.counter")
	_check(_inspector.resolved_cell() == home_cell, "throttle.keeps_previous")
	_world._step_land_value_inspector(0.15)
	var after_open: Dictionary = _inspector.counters()
	_check(int(after_open.get("queries", -1)) == int(after_home.get("queries", 0)) + 1,
		"throttle.resolves_after_interval")
	_check(_inspector.resolved_cell() == open_cell, "hover.resolved_open")
	_check(_parity_with_direct(open_cell, false), "hover.parity_open_ground")
	_check(_inspector.visible_text().contains("Open ground (-1)"), "hover.open_text")
	_check(int(after_open.get("cache_entries", 0)) == 2, "cache.entries_after_two")

	# Cache hit: returning to the first cell does not call the bridge.
	_world._input(_motion_event(_screen_for_cell(home_cell, true)))
	_world._step_land_value_inspector(0.15)
	var after_cache: Dictionary = _inspector.counters()
	_check(int(after_cache.get("queries", -1)) == int(after_open.get("queries", 0)),
		"cache.hit_no_bridge_query")
	_check(int(after_cache.get("cache_hits", -1)) == int(after_open.get("cache_hits", 0)) + 1,
		"cache.hit_counter")
	_check(_inspector.resolved_cell() == home_cell and _parity_with_direct(home_cell, true),
		"cache.same_payload")

	# --- click pin / toggle / close / focus --------------------------------
	var click = _click_event(_screen_for_cell(home_cell, true))
	_world._unhandled_input(click)
	_check(not _inspector.has_pin() and not _world.first_click_guard, "click.first_click_guard")
	click = _click_event(_screen_for_cell(home_cell, true))
	_world._unhandled_input(click)
	var after_pin: Dictionary = _inspector.counters()
	_check(_inspector.has_pin() and _inspector.pinned_cell() == home_cell, "click.pins_home")
	_check(int(after_pin.get("queries", -1)) == int(after_cache.get("queries", 0)),
		"click.same_cell_no_requery")
	_check(_world.core.world_placement_count() == placements_before, "click.no_placement_mutation")
	_check(str(_inspector.last_announcement_kind()) == "pinned" and not _inspector.last_announcement().is_empty(),
		"click.pin_announcement")
	_check(_inspector.visible_text().contains("Pinned") and _inspector._pin_button.text == "Unpin",
		"click.pin_ui")
	_check(_inspector.a11y_snapshot_ok(), "click.pin_a11y")

	# Hover elsewhere while pinned is ignored (no query, pin unchanged).
	_world._input(_motion_event(_screen_for_cell(open_cell, false)))
	_world._step_land_value_inspector(0.2)
	var while_pinned: Dictionary = _inspector.counters()
	_check(_inspector.pinned_cell() == home_cell and _inspector.resolved_cell() == home_cell,
		"pin.keeps_cell")
	_check(int(while_pinned.get("queries", -1)) == int(after_pin.get("queries", 0)),
		"pin.ignores_hover_queries")
	_check(int(while_pinned.get("pinned_ignored", 0)) >= 1, "pin.ignored_counter")

	# Focusable Pin/Close controls + Close announcement/focus restore.
	_inspector._pin_button.grab_focus()
	_check(_inspector._pin_button.has_focus(), "pin_button.focusable")
	_inspector._pin_button.pressed.emit()
	_check(not _inspector.has_pin(), "pin_button.unpins")
	_check(str(_inspector.last_announcement_kind()) == "unpinned", "pin_button.unpin_announcement")
	_check(_inspector.visible_text().contains("Hover") and _inspector._pin_button.text == "Pin",
		"pin_button.ui")
	_inspector._close_button.grab_focus()
	_check(_inspector._close_button.has_focus(), "close_button.focusable")
	_inspector._close_button.pressed.emit()
	_check(not _inspector.panel_visible() and not _inspector.has_pin(), "close_button.hides")
	_check(str(_inspector.last_announcement_kind()) == "closed", "close_button.announcement")
	_check(_world._focus_owner_ok(), "close_button.focus_restored")

	# Re-resolve from cache (no bridge call), pin, then Esc/B/pad cancel only
	# close the pinned inspector before the overlay/modal chain.
	_world._input(_motion_event(_screen_for_cell(home_cell, true)))
	_world._step_land_value_inspector(0.15)
	var after_rehover: Dictionary = _inspector.counters()
	_check(int(after_rehover.get("queries", -1)) == int(after_cache.get("queries", 0)),
		"close.rehover_cache_hit")
	_world._unhandled_input(_click_event(_screen_for_cell(home_cell, true)))
	_check(_inspector.has_pin(), "esc.pin_reopened")
	_world._smoke_press_key(KEY_ESCAPE)
	_check(not _inspector.has_pin() and _inspector.panel_visible() == false, "esc.closes_pinned")
	_check(_world.heatmap_visible and _world.heatmap_metric == "land_value", "esc.keeps_heatmap")
	_check(not (_world.pause_menu != null and _world.pause_menu.is_open()), "esc.no_pause")
	# Pin again and use plain B, then pin and use pad cancel.
	_world._input(_motion_event(_screen_for_cell(home_cell, true)))
	_world._step_land_value_inspector(0.15)
	_world._unhandled_input(_click_event(_screen_for_cell(home_cell, true)))
	_check(_inspector.has_pin(), "b.pin_reopened")
	_world._smoke_press_key(KEY_B)
	_check(not _inspector.has_pin() and _world.heatmap_visible, "b.closes_pinned_only")
	_world._input(_motion_event(_screen_for_cell(home_cell, true)))
	_world._step_land_value_inspector(0.15)
	_world._unhandled_input(_click_event(_screen_for_cell(home_cell, true)))
	_check(_inspector.has_pin(), "pad.pin_reopened")
	_check(_world._dispatch_gamepad("ui_cancel") and not _inspector.has_pin() \
			and _world.heatmap_visible, "pad.cancel_closes_pinned")

	# --- blocking UI / pause / modal / tool gating --------------------------
	_world._input(_motion_event(_screen_for_cell(home_cell, true)))
	_world._step_land_value_inspector(0.15)
	_check(_inspector.panel_visible(), "block.hover_visible_before")
	var before_block: Dictionary = _inspector.counters()
	var ui_screen: Vector2 = _world.heatmap_button.get_global_rect().get_center()
	_check(_world._land_value_inspector_pointer_over_ui(ui_screen), "block.ui_detect")
	_world._input(_motion_event(ui_screen))
	_world._step_land_value_inspector(0.2)
	_check(not _inspector.panel_visible(), "block.ui_clears_hover")
	_check(int(_inspector.counters().get("queries", -1)) == int(before_block.get("queries", 0)),
		"block.ui_no_queries")
	_check(not _world._land_value_inspector_pointer_click(ui_screen), "block.ui_no_click")

	# Pause menu blocks hover/click and query resolution.
	_world._input(_motion_event(_screen_for_cell(open_cell, false)))
	_check(_world._open_pause_menu() if _world.has_method("_open_pause_menu") else _world.pause_menu.open(),
		"block.pause_open")
	_check(_world._land_value_inspector_input_blocked(), "block.pause_blocked")
	var before_pause: Dictionary = _inspector.counters()
	_world._input(_motion_event(_screen_for_cell(open_cell, false)))
	_world._step_land_value_inspector(0.2)
	_world._unhandled_input(_click_event(_screen_for_cell(open_cell, false)))
	_check(int(_inspector.counters().get("queries", -1)) == int(before_pause.get("queries", 0)),
		"block.pause_no_queries")
	_check(not _inspector.has_pin(), "block.pause_no_pin")
	_world.pause_menu.resume()

	# Modal land-value panel blocks hover too.
	_world._open_land_value_panel(false)
	_check(_world.land_value_panel.is_open(), "block.modal_open")
	var before_modal: Dictionary = _inspector.counters()
	_world._input(_motion_event(_screen_for_cell(home_cell, true)))
	_world._step_land_value_inspector(0.2)
	_check(int(_inspector.counters().get("queries", -1)) == int(before_modal.get("queries", 0)),
		"block.modal_no_queries")
	_world._close_land_value_panel()
	_check(_world.heatmap_visible, "block.heatmap_still_open")

	# Active mouse tool (road) keeps its pointer behavior, no pin/query.
	_world._input(_motion_event(_screen_for_cell(home_cell, true)))
	_world._step_land_value_inspector(0.2)
	var before_tool: Dictionary = _inspector.counters()
	_world._toggle_road_mode()
	_check(_world.road_mode, "block.road_mode_on")
	_check(not _world._land_value_inspector_pointer_click(_screen_for_cell(home_cell, true)), "block.tool_no_click")
	_world._input(_motion_event(_screen_for_cell(open_cell, false)))
	_world._step_land_value_inspector(0.2)
	_check(int(_inspector.counters().get("queries", -1)) == int(before_tool.get("queries", 0)) \
			and not _inspector.has_pin(), "block.tool_no_query")
	_world._exit_road_mode()

	# --- bounded conversion cache cap ---------------------------------------
	_world._input(_motion_event(_screen_for_cell(open_cell, false)))
	_world._step_land_value_inspector(0.15)
	for index in LandValueInspector.CACHE_CAP + 3:
		var cell := Vector2i(300 + index, 300)
		_inspector.request_hover(cell, Vector2(200, 200))
		_world._step_land_value_inspector(0.16)
	var cache_counters: Dictionary = _inspector.counters()
	_check(int(cache_counters.get("cache_entries", -1)) == LandValueInspector.CACHE_CAP,
		"cache.bounded_cap")
	_check(int(cache_counters.get("cache_entries", 999)) <= LandValueInspector.CACHE_CAP,
		"cache.never_exceeds")
	_check(int(cache_counters.get("queries", 0)) >= LandValueInspector.CACHE_CAP,
		"cache.queries_counted")
	var budget_queries := int(cache_counters.get("queries", 0))
	_inspector._session_queries = LandValueInspector.SESSION_QUERY_CAP
	_inspector.request_hover(Vector2i(500, 500), Vector2(200, 200))
	_world._step_land_value_inspector(0.16)
	_check(int(_inspector.counters().get("queries", -1)) == budget_queries,
		"budget.no_extra_query")
	_check(str(_inspector.model().get("reason", "")) == "budget_exhausted" \
			and bool(_inspector.counters().get("budget_exhausted", false)),
		"budget.exhausted_honest")

	# --- standalone Shift+V overlay also drives the inspector ---------------
	_world._smoke_press_key(KEY_ESCAPE)
	_check(not _world.heatmap_visible and not _world.land_value_overlay_visible, "overlay.heatmap_closed")
	_check(not _inspector.is_active() and not _inspector.visible \
			and int(_inspector.counters().get("cache_entries", -1)) == 0,
		"hide.clears_inspector_cache")
	var hidden_queries: int = int(_inspector.counters().get("queries", 0))
	_world._input(_motion_event(_screen_for_cell(home_cell, true)))
	_world._step_land_value_inspector(0.2)
	_check(int(_inspector.counters().get("queries", 0)) == hidden_queries and not _inspector.visible,
		"hide.blocks_hover")
	_world._smoke_press_key(KEY_V, true)
	_check(_world.land_value_overlay_visible and _inspector.is_active(), "overlay.shift_v_active")
	var overlay_screen := _screen_for_cell(home_cell, true)
	_world._input(_motion_event(overlay_screen))
	_world._step_land_value_inspector(0.0)
	_check(_inspector.panel_visible() and _inspector.resolved_cell() == home_cell,
		"overlay.hover_resolves")
	_check(int(_inspector.counters().get("queries", -1)) == hidden_queries + 1,
		"overlay.fresh_query_after_session_reset")
	_world._smoke_press_key(KEY_V, true)
	_check(not _world.land_value_overlay_visible and not _inspector.is_active() \
			and int(_inspector.counters().get("cache_entries", -1)) == 0,
		"overlay.hide_clears")

	# Reopen heatmap Land value for the remaining checks.
	if not _show_metric("land_value"):
		return
	_check(_inspector.is_active(), "reopen.inspector_active")

	# --- 200% layout clamp (logical 960x540) --------------------------------
	var original_scale := float(get_window().content_scale_factor)
	var applied_scale := MenuSettings.apply_ui_scale(2.0)
	await get_tree().process_frame
	await get_tree().process_frame
	var logical := get_viewport().get_visible_rect().size
	_check(is_equal_approx(applied_scale, 2.0) and logical.is_equal_approx(Vector2(960.0, 540.0)),
		"bounds.scale_200")
	_world._input(_motion_event(Vector2(200, 300)))
	_inspector.request_hover(home_cell, Vector2(900, 500))
	_inspector.step(0.0)
	_world._step_land_value_inspector(0.0)
	_check(_inspector.panel_visible() and _inspector.panel_rect_inside_viewport(),
		"bounds.panel_clamped_200")
	MenuSettings.apply_ui_scale(original_scale)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(get_viewport().get_visible_rect().size.is_equal_approx(Vector2(1920.0, 1080.0)),
		"bounds.scale_restored")
	_inspector.request_hover(home_cell, Vector2(1900, 1000))
	_world._step_land_value_inspector(0.16)
	_check(_inspector.panel_rect_inside_viewport(), "bounds.panel_clamped_corner")

	# --- EN / DE / RTL / pseudo a11y ---------------------------------------
	var en_text: String = _inspector.visible_text()
	var en_announce: String = _inspector.last_announcement()
	_world.i18n.set_locale("de")
	_world._update_hud()
	_world._input(_motion_event(_screen_for_cell(open_cell, false)))
	_world._step_land_value_inspector(0.16)
	var de_text: String = _inspector.visible_text()
	_check(de_text != en_text and de_text.contains("Grundstückswert-Zelle") \
			and de_text.contains("Wert") and de_text.contains("Mietfaktor") \
			and de_text.contains("Wohnen") and de_text.contains("Gewerbe") \
			and de_text.contains("Signale") and de_text.contains("Schulabdeckung") \
			and de_text.contains("Zustand"), "i18n.de_labels")
	_check(de_text.contains("Freies Grundstück (-1)") and not de_text.contains("!base.ui."), "i18n.de_placement")
	_check(_inspector.last_announcement() != en_announce \
			and _inspector.last_announcement().contains("Zelle") \
			and not _inspector.last_announcement().contains("!base.ui."), "i18n.de_announce")
	_check(_inspector.a11y_snapshot_ok(), "i18n.de_a11y_bounded")
	_world._input(_motion_event(_screen_for_cell(home_cell, true)))
	_world._step_land_value_inspector(0.16)
	_world.i18n.set_locale("en")
	_world._update_hud()
	_world._input(_motion_event(_screen_for_cell(home_cell, true)))
	_world._step_land_value_inspector(0.16)
	_check(_inspector.visible_text() == en_text, "i18n.en_restored")

	# RTL shell with forced-LTR data rows.
	_inspector.apply_direction("rtl")
	var rtl_a11y: Dictionary = _inspector.accessibility_snapshot()
	_check(_inspector.layout_direction == Control.LAYOUT_DIRECTION_RTL, "rtl.root")
	_check(bool(rtl_a11y.get("rows_ltr", false)), "rtl.rows_ltr")
	_check(_inspector._rows_box.layout_direction == Control.LAYOUT_DIRECTION_LTR, "rtl.rows_box")
	_check(_inspector.visible_text().contains("Building #") \
			and _inspector.visible_text().contains("(%d, %d)" % [home_cell.x, home_cell.y]),
		"rtl.data_ltr_text")
	_check(_inspector.a11y_snapshot_ok(), "rtl.a11y_bounded")
	_inspector.apply_direction("ltr")
	_check(_inspector.layout_direction == Control.LAYOUT_DIRECTION_LTR, "rtl.restored")
	_world._apply_ui_direction()

	# Pseudo expansion stays <=120 chars for every a11y field and template.
	var pseudo_ok := true
	for key in NEW_KEYS:
		for locale in ["en", "de"]:
			var template := str(WorldI18n.TABLES[locale].get(key, ""))
			if template.is_empty() or _pseudo_len(template) > A11Y_LIMIT:
				pseudo_ok = false
	_check(pseudo_ok, "a11y.templates_pseudo_bound")
	var pseudo_table := {}
	for key in NEW_KEYS:
		pseudo_table[key] = "«" + "Pseudo expanded land value inspector text ".repeat(3) + "»"
	_world.i18n.set_override_table(pseudo_table)
	_world._update_hud()
	_world._apply_ui_direction()
	_world._input(_motion_event(_screen_for_cell(open_cell, false)))
	_world._step_land_value_inspector(0.16)
	_check(_inspector.a11y_snapshot_ok(), "a11y.pseudo_runtime_bound")
	_check(str(_inspector.accessibility_snapshot().get("panel_description", "")).contains("«"),
		"a11y.pseudo_expansion_seen")
	var pseudo_announce: String = _inspector.last_announcement()
	_check(not pseudo_announce.is_empty() and pseudo_announce.length() <= A11Y_LIMIT,
		"a11y.pseudo_announcement_bound")
	_check(_inspector.panel_rect_inside_viewport(), "bounds.pseudo_clamped")
	_world.i18n.set_override_table({})
	_world._update_hud()
	_world._apply_ui_direction()
	_world._input(_motion_event(_screen_for_cell(home_cell, true)))
	_world._step_land_value_inspector(0.16)
	_check(_inspector.visible_text() == en_text, "a11y.pseudo_restored")

	# --- theme tokens + Reduced motion + photo mode -------------------------
	var original_mode := Design.mode()
	var dark_panel_style: StyleBoxFlat = _inspector._panel.get_theme_stylebox("panel")
	var dark_bg: Color = dark_panel_style.bg_color
	Design.set_mode(Design.MODE_LIGHT)
	_world._update_hud()
	_inspector.apply_theme()
	var light_panel_style: StyleBoxFlat = _inspector._panel.get_theme_stylebox("panel")
	var light_bg: Color = light_panel_style.bg_color
	_check(light_bg != dark_bg and light_bg.is_equal_approx(Design.palette()["surface"]),
		"theme.light_tokens")
	Design.set_mode(original_mode)
	_world._update_hud()
	_inspector.apply_theme()
	var restored_bg: Color = _inspector._panel.get_theme_stylebox("panel").bg_color
	_check(restored_bg.is_equal_approx(dark_bg), "theme.restored")

	var reduced_before: bool = MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(true)
	_world._input(_motion_event(_screen_for_cell(open_cell, false)))
	_world._step_land_value_inspector(0.16)
	_check(_inspector.resolved_cell() == open_cell and _inspector.panel_rect_inside_viewport(),
		"reduced.instant_hover")
	_world._unhandled_input(_click_event(_screen_for_cell(open_cell, false)))
	_check(_inspector.has_pin() and _inspector.pinned_cell() == open_cell, "reduced.instant_pin")
	MenuSettings.apply_reduced_motion(reduced_before)

	# Photo mode hides the inspector and restores the pinned panel on exit.
	_world._input(_motion_event(_screen_for_cell(home_cell, true)))
	_world._step_land_value_inspector(0.16)
	_world._unhandled_input(_click_event(_screen_for_cell(home_cell, true)))
	_check(_inspector.has_pin(), "photo.pinned_before")
	var before_photo: Dictionary = _inspector.counters()
	_check(_world._enter_photo_mode(), "photo.enter")
	_check(not _inspector.visible and not _inspector.panel_visible(), "photo.hidden")
	_world._input(_motion_event(_screen_for_cell(open_cell, false)))
	_world._step_land_value_inspector(0.2)
	_world._unhandled_input(_click_event(_screen_for_cell(open_cell, false)))
	_check(int(_inspector.counters().get("queries", -1)) == int(before_photo.get("queries", 0)),
		"photo.no_queries")
	_check(_inspector.pinned_cell() == home_cell, "photo.pin_kept")
	_check(_world._exit_photo_mode(), "photo.exit")
	_check(_inspector.visible and _inspector.panel_visible() and _inspector.has_pin(),
		"photo.restored")
	_world._smoke_press_key(KEY_ESCAPE)
	_check(not _inspector.has_pin() and _world.heatmap_visible, "photo.esc_unpins")

	# --- unavailable / error / method-missing honesty -----------------------
	var live_core = _world.core
	_world.core = TownsmithCore.new()
	_world._sync_land_value_inspector()
	_inspector.request_hover(home_cell, Vector2(100, 100))
	_world._step_land_value_inspector(0.0)
	var unavailable_model: Dictionary = _inspector.model()
	var unavailable_text: String = _inspector.visible_text()
	_check(str(unavailable_model.get("state", "")) == "unavailable" \
			and str(unavailable_model.get("reason", "")) == "no_world" \
			and not bool(unavailable_model.get("available", true)), "missing.unavailable_state")
	_check(unavailable_text.contains("Unavailable: no_world") \
			and unavailable_text.contains("— (missing)"), "missing.unavailable_text")
	_check(not bool((unavailable_model.get("score", {}) as Dictionary).get("finite", true)) \
			and unavailable_model.get("score", {}).get("value", 0.0) == null,
		"missing.unavailable_no_fabricated_score")
	var unavailable_signal_ok := true
	for signal_key in LandValueInspector.SIGNAL_KEYS:
		var field: Dictionary = (unavailable_model.get("signals", {}) as Dictionary).get(signal_key, {})
		unavailable_signal_ok = unavailable_signal_ok \
			and not bool(field.get("finite", true)) and field.get("value", 0.0) == null
	_check(unavailable_signal_ok, "missing.unavailable_11_signals")
	_check(int(_inspector.counters().get("queries", -1)) == 1, "missing.unavailable_query_once")

	var error_core = FakeErrorCore.new()
	_world.core = error_core
	_world._sync_land_value_inspector()
	_inspector.request_hover(open_cell, Vector2(100, 100))
	_world._step_land_value_inspector(0.0)
	var error_model: Dictionary = _inspector.model()
	_check(str(error_model.get("state", "")) == "error" \
			and str(error_model.get("reason", "")) == "seed_mismatch" \
			and _inspector.visible_text().contains("Error: seed_mismatch"),
		"missing.error_state")
	_check(int(_inspector.counters().get("queries", -1)) == 1, "missing.error_query_once")

	var no_cell_core = FakeNoCellCore.new()
	_world.core = no_cell_core
	_world._sync_land_value_inspector()
	_inspector.request_hover(home_cell, Vector2(100, 100))
	_world._step_land_value_inspector(0.0)
	var no_cell_model: Dictionary = _inspector.model()
	_check(str(no_cell_model.get("state", "")) == "error" \
			and str(no_cell_model.get("reason", "")) == "method_missing" \
			and int(_inspector.counters().get("queries", -1)) == 0,
		"missing.method_missing_no_call")

	_world.core = live_core
	_world._sync_land_value_inspector()
	_world._update_hud()
	_inspector.request_hover(home_cell, Vector2(200, 200))
	_world._step_land_value_inspector(0.0)
	_check(_parity_with_direct(home_cell, true), "missing.restore_live_core")

	# --- read-only final ----------------------------------------------------
	var after := _checksums()
	var readonly_ok := _check(_checksums_equal(baseline, after), "readonly.checksums")
	var save_after_path := save_base.path_join("after.json")
	var after_save: Dictionary = _world.core.world_save(save_after_path)
	readonly_ok = _check(bool(after_save.get("ok", false)), "readonly.save_after") and readonly_ok
	readonly_ok = _check(
		FileAccess.get_file_as_string(save_after_path) == baseline_save_bytes,
		"readonly.save_bytes"
	) and readonly_ok
	readonly_ok = _check(
		str(_world.core.land_value_state().get("checksum", "")) == str(seeded.get("checksum", "")),
		"readonly.land_store"
	) and readonly_ok
	readonly_ok = _check(_world.core.world_placement_count() == placements_before,
		"readonly.placement_count") and readonly_ok
	_check(readonly_ok, "readonly.all")


func _test_pure_builder() -> void:
	var valid_payload := {
		"ok": true,
		"available": true,
		"reason": "",
		"seed": SEED,
		"cell_x": 12,
		"cell_z": -7,
		"cell_m": 1.0,
		"center": PackedFloat32Array([12.0, -7.0]),
		"placement_id": 4,
		"land_values_open": true,
		"checksum": "0123456789abcdef",
		"score": 1.5,
		"value": 1.5,
		"rent_factor": 1.5,
		"rent_residential_per_m2_month": 9.0,
		"rent_business_per_m2_month": 12.0,
		"signals": {
			"school_coverage": 0.5,
			"clinic_coverage": 0.25,
			"fire_coverage": 0.75,
			"police_coverage": 0.2,
			"water_coverage": 1.0,
			"power_coverage": 0.9,
			"park_share": 0.1,
			"crime_safety": 0.2,
			"industry_proximity": 0.3,
			"road_noise": 0.4,
			"condition": 1.0,
		},
	}
	var valid_model := LandValueInspector.build_model(valid_payload)
	_check(str(valid_model.get("state", "")) == "ok" \
			and bool(valid_model.get("available", false)) \
			and str(valid_model.get("band", "")) == "high" \
			and (valid_model.get("missing_fields", [1]) as Array).is_empty(),
		"pure.valid_model")
	_check(is_equal_approx(float((valid_model.get("score", {}) as Dictionary).get("value", 0.0)), 1.5) \
			and int((valid_model.get("cell_x", {}) as Dictionary).get("int_value", 0)) == 12 \
			and int((valid_model.get("cell_z", {}) as Dictionary).get("int_value", 0)) == -7 \
			and int((valid_model.get("placement_id", {}) as Dictionary).get("int_value", -2)) == 4 \
			and str(valid_model.get("checksum", "")) == "0123456789abcdef",
		"pure.valid_fields")
	_check((valid_model.get("signals", {}) as Dictionary).size() == 11, "pure.valid_signals_count")

	var malformed := {
		"ok": true,
		"available": true,
		"cell_x": 5,
		"cell_z": 6,
		"placement_id": -1,
		"score": NAN,
		"rent_factor": "bad",
		"rent_residential_per_m2_month": null,
		"rent_business_per_m2_month": INF,
		"signals": {
			"school_coverage": 0.5,
			"clinic_coverage": NAN,
			"fire_coverage": "x",
		},
	}
	var malformed_model := LandValueInspector.build_model(malformed)
	_check(str(malformed_model.get("state", "")) == "ok" \
			and str(malformed_model.get("band", "x")) == "missing", "pure.malformed_state")
	var score_field: Dictionary = malformed_model.get("score", {})
	_check(not bool(score_field.get("finite", true)) \
			and str(score_field.get("reason", "")) == "non_finite" \
			and score_field.get("value", 0.0) == null, "pure.score_non_finite")
	_check(str((malformed_model.get("rent_factor", {}) as Dictionary).get("reason", "")) == "invalid",
		"pure.rent_factor_invalid")
	_check(str((malformed_model.get("rent_residential_per_m2_month", {}) as Dictionary).get("reason", "")) == "missing",
		"pure.rent_res_missing")
	_check(str((malformed_model.get("rent_business_per_m2_month", {}) as Dictionary).get("reason", "")) == "non_finite",
		"pure.rent_bus_non_finite")
	var malformed_signals: Dictionary = malformed_model.get("signals", {})
	_check(bool((malformed_signals.get("school_coverage", {}) as Dictionary).get("finite", false)) \
			and str((malformed_signals.get("clinic_coverage", {}) as Dictionary).get("reason", "")) == "non_finite" \
			and str((malformed_signals.get("fire_coverage", {}) as Dictionary).get("reason", "")) == "invalid" \
			and str((malformed_signals.get("condition", {}) as Dictionary).get("reason", "")) == "missing",
		"pure.signals_missing_markers")
	_check(malformed_signals.size() == 11 \
			and (malformed_model.get("missing_fields", []) as Array).size() >= 14,
		"pure.malformed_missing_count")
	_check(malformed_model.get("score", {}).get("value", 0.0) == null \
			and (malformed_model.get("signals", {}) as Dictionary).get("condition", {}).get("value", 0.0) == null,
		"pure.no_fabricated_zeros")

	var unavailable := LandValueInspector.build_model({
		"ok": true,
		"available": false,
		"reason": "no_world",
		"cell_x": 1,
		"cell_z": 2,
		"placement_id": -1,
		"land_values_open": false,
		"checksum": "abc",
	})
	_check(str(unavailable.get("state", "")) == "unavailable" \
			and str(unavailable.get("reason", "")) == "no_world" \
			and not bool(unavailable.get("available", true)) \
			and str(unavailable.get("band", "x")) == "missing",
		"pure.unavailable")
	var error := LandValueInspector.build_model({"ok": false, "error_code": "coordinate_out_of_range"})
	_check(str(error.get("state", "")) == "error" \
			and str(error.get("reason", "")) == "coordinate_out_of_range" \
			and not bool(error.get("ok", true)), "pure.error")
	var bad_payload := LandValueInspector.build_model({"ok": false})
	_check(str(bad_payload.get("state", "")) == "error" \
			and str(bad_payload.get("reason", "")) == "query_error", "pure.error_default")
	# Band threshold parity with the heatmap helper.
	for pair in [[-2.0, "low"], [0.849, "low"], [0.85, "fair"], [1.249, "fair"], [1.25, "high"], [9.0, "high"]]:
		var m := LandValueInspector.build_model({
			"ok": true, "available": true, "cell_x": 0, "cell_z": 0,
			"placement_id": -1, "score": float(pair[0]),
		})
		_check(str(m.get("band", "")) == str(pair[1]), "pure.band_%s" % str(pair[0]))


func _test_missing_markers_ui() -> void:
	var i18n := WorldI18n.new()
	i18n.set_locale("en")
	var node = LandValueInspector.new()
	add_child(node)
	node.configure(i18n)
	node.set_active(true)
	var model := LandValueInspector.build_model({
		"ok": true,
		"available": true,
		"cell_x": 1,
		"cell_z": 2,
		"placement_id": -1,
		"score": NAN,
		"rent_factor": "bad",
		"rent_residential_per_m2_month": null,
		"rent_business_per_m2_month": INF,
		"signals": {
			"school_coverage": 0.5,
			"clinic_coverage": NAN,
			"fire_coverage": "x",
		},
	})
	node._render_model(model, false)
	var text: String = node.visible_text()
	_check(text.contains("— (non-finite)") and text.contains("— (invalid)") \
			and text.contains("— (missing)"), "missing.ui_markers")
	_check(text.contains("Open ground (-1)") and text.contains("School coverage") \
			and text.contains("Condition"), "missing.ui_rows")
	_check(node.accessibility_snapshot()["rows"] is Array \
			and (node.accessibility_snapshot()["rows"] as Array).size() >= 34,
		"missing.ui_a11y_rows")
	node._render_model(LandValueInspector.build_model({
		"ok": true, "available": false, "reason": "no_world",
		"cell_x": 1, "cell_z": 2, "placement_id": -1,
	}), false)
	_check(node.visible_text().contains("Unavailable: no_world"), "missing.ui_unavailable")
	node.free()


func _show_metric(target: String) -> bool:
	if not _world.heatmap_visible:
		if not _world._toggle_heatmap():
			return false
	for _index in _world.HEATMAP_METRICS.size() + 1:
		if _world.heatmap_metric == target:
			_world._refresh_heatmap()
			_world._sync_land_value_inspector()
			_world._update_hud()
			return _world.heatmap_metric == target
		_world._cycle_heatmap_metric()
	return false


func _first_placement() -> Dictionary:
	for raw in _world.core.world_placements().get("placements", []):
		if raw is Dictionary:
			var item: Dictionary = raw
			var center = item.get("center", PackedFloat32Array())
			if center is PackedFloat32Array and (center as PackedFloat32Array).size() >= 3:
				return item
	return {}


func _find_open_cell(near: Vector2i) -> Vector2i:
	for offset in [
		Vector2i(12, 12), Vector2i(-14, 12), Vector2i(14, -12),
		Vector2i(-12, -14), Vector2i(20, 8), Vector2i(8, 20),
		Vector2i(-22, 8), Vector2i(22, -8), Vector2i(30, 30),
	]:
		var cell: Vector2i = near + offset
		var ground := float(_world.core.world_height_at(SEED, float(cell.x), float(cell.y)))
		if ground < 0.0:
			continue
		var direct: Dictionary = _world.core.land_value_cell(SEED, float(cell.x), float(cell.y))
		var placement_id := int(direct.get("placement_id", 0))
		if bool(direct.get("ok", false)) and bool(direct.get("available", false)) \
				and placement_id == -1:
			return cell
	return INVALID_CELL


func _screen_for_cell(cell: Vector2i, for_placement: bool) -> Vector2:
	if for_placement:
		var pid := _placement_id_at(Vector2(float(cell.x), float(cell.y)))
		if pid >= 0:
			var placement: Dictionary = _world._placement_by_id(pid)
			var center = placement.get("center", PackedFloat32Array())
			if center is PackedFloat32Array and (center as PackedFloat32Array).size() >= 3:
				return _screen_for_point(Vector3(
					float(center[0]), float(center[1]) + 1.0, float(center[2])
				))
	var ground := float(_world.core.world_height_at(SEED, float(cell.x), float(cell.y)))
	if ground < 0.0:
		ground = 0.0
	return _screen_for_point(Vector3(float(cell.x), ground + 0.5, float(cell.y)))


func _screen_for_point(point: Vector3) -> Vector2:
	_world.mayor_camera.focus(point, 60.0)
	_world.mayor_camera.force_update_transform()
	if _world.camera == null:
		_world.camera = _world.mayor_camera
	return _world.camera.unproject_position(point)


func _motion_event(position: Vector2) -> InputEventMouseMotion:
	var event := InputEventMouseMotion.new()
	event.position = position
	event.global_position = position
	return event


func _click_event(position: Vector2) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	event.position = position
	event.global_position = position
	return event


func _direct(cell: Vector2i) -> Dictionary:
	return _world.core.land_value_cell(SEED, float(cell.x), float(cell.y))


func _parity_with_direct(cell: Vector2i, expect_placement: bool) -> bool:
	var direct: Dictionary = _direct(cell)
	var model: Dictionary = _inspector.model()
	var text: String = _inspector.visible_text()
	var ok := true
	ok = _check(bool(direct.get("ok", false)) and bool(direct.get("available", false)),
		"parity.%s.direct_available" % str(cell)) and ok
	ok = _check(str(model.get("state", "")) == "ok" and bool(model.get("available", false)),
		"parity.%s.state" % str(cell)) and ok
	ok = _check(int((model.get("cell_x", {}) as Dictionary).get("int_value", -999)) == cell.x \
			and int((model.get("cell_z", {}) as Dictionary).get("int_value", -999)) == cell.y,
		"parity.%s.coords" % str(cell)) and ok
	var placement_id := int(direct.get("placement_id", -2))
	ok = _check(int((model.get("placement_id", {}) as Dictionary).get("int_value", -3)) == placement_id \
			and (placement_id >= 0 if expect_placement else placement_id == -1),
		"parity.%s.placement_id" % str(cell)) and ok
	var score := float(direct.get("score", NAN))
	ok = _check(is_equal_approx(float((model.get("score", {}) as Dictionary).get("value", NAN)), score),
		"parity.%s.score" % str(cell)) and ok
	ok = _check(str(model.get("band", "")) == LandValueHeatmap.bucket_for(score),
		"parity.%s.band" % str(cell)) and ok
	for key in ["rent_factor", "rent_residential_per_m2_month", "rent_business_per_m2_month"]:
		ok = _check(is_equal_approx(float((model.get(key, {}) as Dictionary).get("value", NAN)),
				float(direct.get(key, NAN))), "parity.%s.%s" % [str(cell), key]) and ok
	var direct_signals = direct.get("signals", {})
	var model_signals: Dictionary = model.get("signals", {})
	ok = _check(direct_signals is Dictionary and (direct_signals as Dictionary).size() == 11 \
			and model_signals.size() == 11, "parity.%s.signals_size" % str(cell)) and ok
	for signal_key in LandValueInspector.SIGNAL_KEYS:
		var direct_value := float((direct_signals as Dictionary).get(signal_key, NAN))
		var model_field: Dictionary = model_signals.get(signal_key, {})
		ok = _check(bool(model_field.get("finite", false)) \
				and is_equal_approx(float(model_field.get("value", NAN)), direct_value),
			"parity.%s.signal.%s" % [str(cell), signal_key]) and ok
	ok = _check(str(_inspector.payload().get("checksum", "")) == str(direct.get("checksum", "x")),
		"parity.%s.checksum" % str(cell)) and ok
	# Displayed text carries the formatted direct values.
	ok = _check(text.contains(_inspector._format_float(score, 2)) \
			and text.contains(_inspector._format_float(float(direct.get("rent_factor", NAN)), 2)) \
			and text.contains(_inspector._format_float(float(direct.get("rent_residential_per_m2_month", NAN)), 2)) \
			and text.contains(_inspector._format_float(float(direct.get("rent_business_per_m2_month", NAN)), 2)),
		"parity.%s.display_values" % str(cell)) and ok
	for signal_key in LandValueInspector.SIGNAL_KEYS:
		ok = _check(text.contains(_inspector._format_float(
				float((direct_signals as Dictionary).get(signal_key, NAN)), 3)),
			"parity.%s.display_signal.%s" % [str(cell), signal_key]) and ok
	return ok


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


func _pseudo_len(text: String) -> int:
	if text.is_empty():
		return 0
	return maxi(text.length() + 2, int(ceil(float(text.length()) * 1.3)))


func _report() -> void:
	if _failures.is_empty():
		print(
			"LAND_VALUE_INSPECTOR status=ok checks=%d hover=1 click=1 pin=1 throttle=1 cache=1 bounds=1 missing=1 a11y=1 rtl=1 photo=1 readonly=1 i18n=1"
			% _checks
		)
		get_tree().quit(0)
		return
	push_error("Land value inspector smoke failed: " + ", ".join(_failures))
	print("LAND_VALUE_INSPECTOR status=error checks=%d failures=%s" % [
		_checks, ",".join(_failures),
	])
	get_tree().quit(1)
