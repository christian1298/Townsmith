extends Node

## Headless contract for the F1 City events summary section (docs/100 B-130).
##
## Drives the real `world_placement.tscn`, real events bridge fixture, and the
## read-only dashboard section:
##   empty     - fresh world shows honest `—` / No scheduled events. placeholder
##   upcoming  - scheduled Market/Festival/Fair rows from the real bridge
##   active    - day ticks move rows to Active and show countdowns
##   order     - active first (soonest end), upcoming next (soonest start)
##   countdown - simulated day ticks advance the localized countdowns
##   effects   - per-event days/cost/attendance/happiness/countdown lines backed
##               by the read-only bridge payload, with `—` honest fallbacks
##   pad       - focus ring, D-pad/keyboard navigation, Enter/Space/A opens the
##               existing events calendar (focusing the matching cancel row),
##               150% layout keeps rows and effect lines wrapped and visible
##   readonly  - repeated refresh/view actions leave checksums/save bytes alone
##   i18n      - EN/DE labels differ, pseudo templates/a11y names stay <=120
##
## Prints exactly:
##   EVENTS_SUMMARY status=ok checks=<n> active=1 upcoming=1 order=1 empty=1 countdown=1 pad=1 readonly=1 i18n=1
##   EVENTS_SUMMARY_EFFECTS status=ok checks=<n> attendance=1 revenue=1 happiness=1 days=1 fallback=1 pad=1 i18n=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const EventsSummaryPanel = preload("res://events_summary_panel.gd")
const MenuSettings = preload("res://menu_settings.gd")

const SEED := 2026
const DAY_SECONDS := 60.0
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const NEW_I18N_KEYS := [
	"base.ui.events_summary.title",
	"base.ui.events_summary.a11y.title",
	"base.ui.events_summary.a11y.description",
	"base.ui.events_summary.a11y.live",
	"base.ui.events_summary.a11y.revealed",
	"base.ui.events_summary.summary",
	"base.ui.events_summary.empty",
	"base.ui.events_summary.empty_row",
	"base.ui.events_summary.unavailable",
	"base.ui.events_summary.row",
	"base.ui.events_summary.countdown_upcoming_one",
	"base.ui.events_summary.countdown_upcoming",
	"base.ui.events_summary.countdown_active_one",
	"base.ui.events_summary.countdown_active",
	"base.ui.events_summary.effect",
	"base.ui.events_summary.effects",
	"base.ui.events_summary.effects.days_active",
	"base.ui.events_summary.effects.days_upcoming",
	"base.ui.events_summary.effects.happiness_value",
	"base.ui.events_summary.a11y.row_hint",
	"base.ui.events_summary.a11y.empty_row",
	"base.ui.events_summary.a11y.unavailable_row",
	"base.ui.events_summary.more",
]
const REUSED_I18N_KEYS := [
	"base.ui.events.kind.festival",
	"base.ui.events.kind.market",
	"base.ui.events.kind.fair",
	"base.ui.events.status.active",
	"base.ui.events.status.upcoming",
	"base.ui.events.day_single",
	"base.ui.events.day_range",
]
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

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
	var active_ok := true
	var upcoming_ok := true
	var order_ok := true
	var empty_ok := true
	var countdown_ok := true
	var pad_ok := true
	var readonly_ok := true
	var i18n_ok := true
	var attendance_ok := true
	var revenue_ok := true
	var happiness_ok := true
	var days_ok := true
	var fallback_ok := true

	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	var panel = _world.events_summary_panel
	if not _check(panel != null, "setup.panel"):
		_report(active_ok, upcoming_ok, order_ok, empty_ok, countdown_ok, pad_ok, readonly_ok, i18n_ok)
		return
	if not _check(_world.events_panel != null, "setup.events_panel"):
		_report(active_ok, upcoming_ok, order_ok, empty_ok, countdown_ok, pad_ok, readonly_ok, i18n_ok)
		return

	# --- 1. Fresh world: honest empty state, focusable placeholder ----------
	empty_ok = _check(panel.title_text() == "City events", "empty.title") and empty_ok
	empty_ok = _check(
		panel.summary_text() == "No scheduled events."
			and panel.is_available()
			and panel.is_empty(),
		"empty.summary"
	) and empty_ok
	empty_ok = _check(
		panel.row_count() == 1
			and panel.row_text(0).contains("—")
			and panel.row_text(0).contains("No scheduled events.")
			and panel.row_event_id(0) == -1
			and panel.row_status(0) == "empty"
			and panel.row_detail_text(0) == ""
			and not panel.row_detail_visible(0),
		"empty.row"
	) and empty_ok
	var empty_live: Label = panel.live_region()
	empty_ok = _check(
		empty_live != null
			and empty_live.modulate.a == 0.0
			and empty_live.custom_minimum_size == Vector2(1.0, 1.0)
			and empty_live.focus_mode == Control.FOCUS_NONE
			and empty_live.mouse_filter == Control.MOUSE_FILTER_IGNORE
			and empty_live.accessibility_live == 1,
		"empty.live_region"
	) and empty_ok
	empty_ok = _check(_world._toggle_dashboard(), "empty.dashboard_open") and empty_ok
	empty_ok = _check(
		_world.dashboard_panel.visible and panel.is_visible_in_tree(),
		"empty.dashboard_visible"
	) and empty_ok
	empty_ok = _check(panel.focus_first() and panel.focused_index() == 0, "empty.focus") and empty_ok
	empty_ok = _check(
		panel.live_text().contains("City events: No scheduled events."),
		"empty.reveal_announce"
	) and empty_ok
	empty_ok = _check(
		_world._dispatch_gamepad("ui_accept")
			and not _world.events_panel.is_open()
			and panel.has_row_focus(),
		"empty.accept_noop"
	) and empty_ok
	_world._toggle_dashboard()
	empty_ok = _check(not _world.dashboard_visible, "empty.dashboard_close") and empty_ok

	# Invalid/missing payloads render `—` with a localized reason, never zeros.
	var bad_panel = EventsSummaryPanel.new()
	bad_panel.name = "EventsSummaryBadPanel"
	add_child(bad_panel)
	bad_panel.configure(_world.i18n)
	bad_panel.refresh({"ok": false, "error_code": "invalid"})
	empty_ok = _check(
		not bad_panel.is_available()
			and bad_panel.summary_text() == "—"
			and bad_panel.row_count() == 1
			and bad_panel.row_text(0).contains("—")
			and bad_panel.row_text(0).contains("Events unavailable.")
			and bad_panel.row_detail_text(0) == ""
			and not bad_panel.row_detail_visible(0)
			and bad_panel.focus_first()
			and bad_panel.handle_pad("ui_accept")
			and not bad_panel.live_text().contains("!base.ui."),
		"empty.unavailable"
	) and empty_ok
	bad_panel.queue_free()

	# Open a real world placement store (also a save fixture) so save bytes can
	# be checked without depending on the events store alone.
	if not _check(_world._ensure_blueprint(), "fixture.blueprint"):
		_report(active_ok, upcoming_ok, order_ok, empty_ok, countdown_ok, pad_ok, readonly_ok, i18n_ok)
		return
	var spot := _find_spot(_world, 169.0, 125.0)
	var placed_fixture: Dictionary = _world.core.world_place_blueprint(
		SEED, _world.blueprint_path, spot.x, spot.y, 0
	)
	if not _check(bool(placed_fixture.get("ok", false)), "fixture.place"):
		_report(active_ok, upcoming_ok, order_ok, empty_ok, countdown_ok, pad_ok, readonly_ok, i18n_ok)
		return

	# --- 2. Real bridge fixture: scheduled ordering and cancel --------------
	var market: Dictionary = _world.core.event_schedule_at(SEED, "market", 160.0, 125.0)
	var festival: Dictionary = _world.core.event_schedule_at(SEED, "festival", 180.0, 125.0)
	var fair: Dictionary = _world.core.event_schedule_at(SEED, "fair", 200.0, 125.0)
	if not _check(
		bool(market.get("ok", false))
			and bool(festival.get("ok", false))
			and bool(fair.get("ok", false)),
		"fixture.schedule"
	):
		_report(active_ok, upcoming_ok, order_ok, empty_ok, countdown_ok, pad_ok, readonly_ok, i18n_ok)
		return
	var market_id := int(market.get("scheduled", -1))
	var festival_id := int(festival.get("scheduled", -1))
	var fair_id := int(fair.get("scheduled", -1))
	_world._refresh_events_state()
	upcoming_ok = _check(
		panel.summary_text() == "Day 0 · 0 active · 3 upcoming"
			and panel.row_count() == 3
			and panel.row_event_id(0) == market_id
			and panel.row_event_id(1) == festival_id
			and panel.row_event_id(2) == fair_id
			and panel.row_kind(0) == "market"
			and panel.row_kind(1) == "festival"
			and panel.row_kind(2) == "fair"
			and panel.row_status(0) == "upcoming"
			and panel.row_status(1) == "upcoming"
			and panel.row_status(2) == "upcoming",
		"upcoming.order"
	) and upcoming_ok
	upcoming_ok = _check(
		panel.row_text(0).contains("Market")
			and panel.row_text(0).contains("Upcoming")
			and panel.row_text(0).contains("days 1–2")
			and panel.row_text(0).contains("in 1 day")
			and panel.row_text(0).contains("+0.08 happiness/day")
			and panel.row_text(1).contains("Festival")
			and panel.row_text(1).contains("days 2–4")
			and panel.row_text(1).contains("in 2 days")
			and panel.row_text(1).contains("+0.15 happiness/day")
			and panel.row_text(2).contains("Fair")
			and panel.row_text(2).contains("days 3–6")
			and panel.row_text(2).contains("in 3 days")
			and panel.row_text(2).contains("+0.12 happiness/day"),
		"upcoming.rows"
	) and upcoming_ok
	upcoming_ok = _check(
		panel.row_detail_visible(0)
			and panel.row_detail_visible(1)
			and panel.row_detail_visible(2)
			and panel.row_detail_text(0) == "total 2 days · Attendance: — · Cost: 800 · Happiness: +0.08/day · in 1 day"
			and panel.row_detail_text(1) == "total 3 days · Attendance: — · Cost: 2,500 · Happiness: +0.15/day · in 2 days"
			and panel.row_detail_text(2) == "total 4 days · Attendance: — · Cost: 1,500 · Happiness: +0.12/day · in 3 days",
		"upcoming.effects"
	) and upcoming_ok
	var bridge_upcoming: Array = _world.events_state_cache.get("upcoming", [])
	var bridge_row0: Dictionary = bridge_upcoming[0] if not bridge_upcoming.is_empty() else {}
	revenue_ok = _check(
		is_equal_approx(float(bridge_row0.get("cost", -1.0)), 800.0)
			and int(bridge_row0.get("duration_days", -1)) == 2
			and is_equal_approx(float(bridge_row0.get("happiness_total", -1.0)), 0.16)
			and str(panel.row_effects(0).get("cost", "")) == "800"
			and bool(panel.row_effects(0).get("cost_available", false))
			and is_equal_approx(float(panel.row_effects(0).get("cost_amount", -1.0)), 800.0)
			and str(panel.row_effects(1).get("cost", "")) == "2,500"
			and str(panel.row_effects(2).get("cost", "")) == "1,500"
			and str(panel.row_effects(0).get("countdown", "")) == "in 1 day",
		"upcoming.cost"
	) and revenue_ok
	attendance_ok = _check(
		str(panel.row_effects(0).get("attendance", "")) == "—"
			and not bool(panel.row_effects(0).get("attendance_available", true))
			and int(panel.row_effects(0).get("attendance_recorded", 0)) == -1,
		"upcoming.attendance_pending"
	) and attendance_ok
	fallback_ok = _check(
		not panel.row_detail_text(0).contains("Attendance: 0"),
		"upcoming.attendance_not_fabricated"
	) and fallback_ok
	happiness_ok = _check(
		str(panel.row_effects(0).get("happiness", "")) == "+0.08/day"
			and bool(panel.row_effects(0).get("happiness_available", false))
			and is_equal_approx(float(panel.row_effects(0).get("happiness_per_day", -1.0)), 0.08)
			and is_equal_approx(float(panel.row_effects(0).get("happiness_total", -1.0)), 0.16)
			and str(panel.row_effects(1).get("happiness", "")) == "+0.15/day"
			and str(panel.row_effects(2).get("happiness", "")) == "+0.12/day",
		"upcoming.happiness"
	) and happiness_ok
	days_ok = _check(
		str(panel.row_effects(0).get("days", "")) == "total 2 days"
			and int(panel.row_effects(0).get("total_days", 0)) == 2
			and int(panel.row_effects(0).get("current_day", -1)) == 0
			and int(panel.row_effects(0).get("remaining_days", 0)) == 2
			and str(panel.row_effects(1).get("days", "")) == "total 3 days"
			and str(panel.row_effects(2).get("days", "")) == "total 4 days",
		"upcoming.days"
	) and days_ok
	order_ok = _check(
		panel.row_event_id(0) == market_id
			and panel.row_event_id(1) == festival_id
			and panel.row_event_id(2) == fair_id,
		"order.scheduled_soonest_start"
	) and order_ok

	_world._on_events_cancel_requested(festival_id)
	order_ok = _check(
		panel.summary_text() == "Day 0 · 0 active · 2 upcoming"
			and panel.row_count() == 2
			and panel.row_event_id(0) == market_id
			and panel.row_event_id(1) == fair_id
			and not panel.row_text(1).contains("Festival"),
		"order.cancel_removed"
	) and order_ok

	# --- 3. Deterministic ordering with synthetic active/upcoming rows ------
	var order_panel = EventsSummaryPanel.new()
	order_panel.name = "EventsSummaryOrderPanel"
	add_child(order_panel)
	order_panel.configure(_world.i18n)
	var synthetic := {
		"ok": true,
		"open": true,
		"day": 4,
		"active": [
			{"id": 10, "kind": "festival", "start_day": 2, "end_day": 8, "happiness_per_day": 0.15},
			{"id": 3, "kind": "market", "start_day": 1, "end_day": 5, "happiness_per_day": 0.08},
			{"id": 4, "kind": "fair", "start_day": 2, "end_day": 5, "happiness_per_day": 0.12},
		],
		"upcoming": [
			{"id": 20, "kind": "fair", "start_day": 9, "end_day": 13, "happiness_per_day": 0.12},
			{"id": 2, "kind": "market", "start_day": 6, "end_day": 9, "happiness_per_day": 0.08},
			{"id": 1, "kind": "festival", "start_day": 6, "end_day": 8, "happiness_per_day": 0.15},
			{"id": 21, "kind": "festival", "start_day": 10, "end_day": 13, "happiness_per_day": 0.15},
		],
	}
	order_panel.refresh(synthetic)
	var expected_ids := [3, 4, 10, 1, 2, 20]
	var expected_statuses := ["active", "active", "active", "upcoming", "upcoming", "upcoming"]
	var ordered := true
	for index in expected_ids.size():
		if order_panel.row_event_id(index) != int(expected_ids[index]) \
				or order_panel.row_status(index) != str(expected_statuses[index]):
			ordered = false
	order_ok = _check(
		ordered
			and order_panel.row_count() == 6
			and order_panel.overflow_text().contains("+1 more events")
			and order_panel.summary_text() == "Day 4 · 3 active · 4 upcoming"
			and not order_panel.row_text(0).contains("!base.ui."),
		"order.deterministic"
	) and order_ok
	order_ok = _check(
		order_panel.row_text(0).contains("1 day left")
			and order_panel.row_text(2).contains("4 days left")
			and order_panel.row_text(3).contains("in 2 days")
			and order_panel.row_text(5).contains("in 5 days"),
		"order.countdowns"
	) and order_ok
	order_panel.queue_free()

	# --- 3b. Per-event effect summaries: fields and honest fallbacks --------
	var effects_panel = EventsSummaryPanel.new()
	effects_panel.name = "EventsSummaryEffectsPanel"
	add_child(effects_panel)
	effects_panel.configure(_world.i18n)
	var effects_state := {
		"ok": true,
		"open": true,
		"day": 4,
		"active": [
			{
				"id": 42, "kind": "fair", "start_day": 1, "end_day": 5,
				"duration_days": 4, "days_elapsed": 3, "remaining_days": 1,
				"attendance_total": 7, "cost": 1500,
				"happiness_per_day": 0.12, "happiness_total": 0.48,
			},
			{
				"id": 40, "kind": "festival", "start_day": 2, "end_day": 5,
				"duration_days": 3, "days_elapsed": 1, "remaining_days": 2,
				"attendance_total": 1234, "cost": 2500,
				"happiness_per_day": 0.15, "happiness_total": 0.45,
			},
			{
				"id": 41, "kind": "market", "start_day": 3, "end_day": 5,
				"duration_days": 2, "days_elapsed": 1, "remaining_days": 1,
				"attendance_total": 0, "cost": 800,
				"happiness_per_day": 0.08, "happiness_total": 0.16,
			},
		],
		"upcoming": [
			{
				"id": 50, "kind": "fair", "start_day": 6, "end_day": 10,
				"duration_days": 4, "days_elapsed": 0, "remaining_days": 4,
				"attendance_total": 0, "cost": 1500,
				"happiness_per_day": 0.12, "happiness_total": 0.48,
			},
			{
				"id": 51, "kind": "market", "start_day": 7, "end_day": 9,
				"duration_days": 2, "days_elapsed": 0, "remaining_days": 2,
				"cost": 800, "happiness_per_day": 0.08, "happiness_total": 0.16,
			},
			{
				"id": 52, "kind": "market", "start_day": 8, "end_day": 10,
				"duration_days": 2, "days_elapsed": 0, "remaining_days": 2,
				"attendance_total": -5, "cost": "bad",
				"happiness_per_day": "bad",
			},
		],
	}
	effects_panel.refresh(effects_state)
	upcoming_ok = _check(
		effects_panel.row_count() == 6
			and effects_panel.row_event_id(0) == 42
			and effects_panel.row_status(0) == "active"
			and effects_panel.row_event_id(1) == 40
			and effects_panel.row_event_id(2) == 41
			and effects_panel.row_event_id(3) == 50
			and effects_panel.row_event_id(4) == 51
			and effects_panel.row_event_id(5) == 52
			and effects_panel.row_detail_text(0) == "Day 4/4 · Attendance: 7 · Cost: 1,500 · Happiness: +0.12/day · 1 day left"
			and effects_panel.row_detail_text(1) == "Day 2/3 · Attendance: 1,234 · Cost: 2,500 · Happiness: +0.15/day · 1 day left"
			and effects_panel.row_detail_text(2) == "Day 2/2 · Attendance: 0 · Cost: 800 · Happiness: +0.08/day · 1 day left"
			and effects_panel.row_detail_text(3) == "total 4 days · Attendance: — · Cost: 1,500 · Happiness: +0.12/day · in 2 days"
			and effects_panel.row_detail_text(4) == "total 2 days · Attendance: — · Cost: 800 · Happiness: +0.08/day · in 3 days"
			and effects_panel.row_detail_text(5) == "total 2 days · Attendance: — · Cost: — · Happiness: — · in 4 days"
			and effects_panel.row_detail_visible(0)
			and effects_panel.row_detail_visible(5)
			and not effects_panel.row_detail_text(0).contains("!base.ui."),
		"effects.fields"
	) and upcoming_ok
	var fx0: Dictionary = effects_panel.row_effects(0)
	var fx1: Dictionary = effects_panel.row_effects(1)
	var fx3: Dictionary = effects_panel.row_effects(3)
	var fx5: Dictionary = effects_panel.row_effects(5)
	attendance_ok = _check(
		str(fx0.get("attendance", "")) == "7"
			and bool(fx0.get("attendance_available", false))
			and int(fx0.get("attendance_recorded", -1)) == 7
			and str(fx1.get("attendance", "")) == "1,234"
			and int(fx1.get("attendance_recorded", -1)) == 1234
			and str(effects_panel.row_effects(2).get("attendance", "")) == "0"
			and int(effects_panel.row_effects(2).get("attendance_recorded", -1)) == 0
			and str(fx3.get("attendance", "")) == "—"
			and not bool(fx3.get("attendance_available", true))
			and int(fx3.get("attendance_recorded", 0)) == -1,
		"effects.attendance"
	) and attendance_ok
	revenue_ok = _check(
		str(fx0.get("cost", "")) == "1,500"
			and bool(fx0.get("cost_available", false))
			and is_equal_approx(float(fx0.get("cost_amount", -1.0)), 1500.0)
			and str(fx1.get("cost", "")) == "2,500"
			and str(effects_panel.row_effects(2).get("cost", "")) == "800"
			and str(fx3.get("cost", "")) == "1,500"
			and is_equal_approx(float(fx3.get("cost_amount", -1.0)), 1500.0),
		"effects.cost"
	) and revenue_ok
	happiness_ok = _check(
		str(fx0.get("happiness", "")) == "+0.12/day"
			and bool(fx0.get("happiness_available", false))
			and is_equal_approx(float(fx0.get("happiness_per_day", -1.0)), 0.12)
			and is_equal_approx(float(fx0.get("happiness_total", -1.0)), 0.48)
			and str(fx1.get("happiness", "")) == "+0.15/day"
			and str(effects_panel.row_effects(2).get("happiness", "")) == "+0.08/day"
			and str(fx3.get("happiness", "")) == "+0.12/day"
			and is_equal_approx(float(fx3.get("happiness_total", -1.0)), 0.48),
		"effects.happiness"
	) and happiness_ok
	days_ok = _check(
		str(fx0.get("days", "")) == "Day 4/4"
			and int(fx0.get("total_days", 0)) == 4
			and int(fx0.get("current_day", 0)) == 4
			and int(fx0.get("remaining_days", 0)) == 1
			and str(fx0.get("countdown", "")) == "1 day left"
			and str(fx1.get("days", "")) == "Day 2/3"
			and int(fx1.get("current_day", 0)) == 2
			and int(fx1.get("total_days", 0)) == 3
			and str(fx3.get("days", "")) == "total 4 days"
			and int(fx3.get("total_days", 0)) == 4
			and int(fx3.get("remaining_days", 0)) == 4
			and str(fx3.get("countdown", "")) == "in 2 days",
		"effects.days"
	) and days_ok
	fallback_ok = _check(
		str(fx5.get("attendance", "")) == "—"
			and not bool(fx5.get("attendance_available", true))
			and int(fx5.get("attendance_recorded", 0)) == -1
			and str(fx5.get("cost", "")) == "—"
			and not bool(fx5.get("cost_available", true))
			and float(fx5.get("cost_amount", 0.0)) < 0.0
			and str(fx5.get("happiness", "")) == "—"
			and not bool(fx5.get("happiness_available", true))
			and float(fx5.get("happiness_total", 0.0)) < 0.0
			and int(fx5.get("total_days", 0)) == 2,
		"effects.invalid_fallback"
	) and fallback_ok
	order_ok = _check(
		effects_panel.row_text(0).contains("+0.12 happiness/day")
			and effects_panel.row_text(3).contains("in 2 days")
			and effects_panel.row_text(5).contains("—")
			and effects_panel.focus_first()
			and effects_panel.focused_index() == 0
			and effects_panel.move_focus(1) == 1
			and effects_panel.focused_index() == 1
			and effects_panel.rows().size() == 6,
		"effects.focus_compat"
	) and order_ok
	var announce_before: int = effects_panel.announce_count()
	var changed_effects := effects_state.duplicate(true)
	changed_effects["active"][0]["attendance_total"] = 8
	changed_effects["active"][0]["cost"] = 99.5
	effects_panel.refresh(changed_effects)
	order_ok = _check(
		effects_panel.announce_count() == announce_before + 1
			and effects_panel.row_detail_text(0).contains("Attendance: 8")
			and effects_panel.row_detail_text(0).contains("Cost: 99.50")
			and str(effects_panel.row_effects(0).get("cost", "")) == "99.50"
			and int(effects_panel.row_effects(0).get("attendance_recorded", -1)) == 8
			and effects_panel.live_text().contains("City events:"),
		"effects.live_announce"
	) and order_ok
	effects_panel.queue_free()

	# Missing fields on an otherwise valid row and malformed payloads stay safe.
	var missing_panel = EventsSummaryPanel.new()
	missing_panel.name = "EventsSummaryMissingPanel"
	add_child(missing_panel)
	missing_panel.configure(_world.i18n)
	missing_panel.refresh({
		"ok": true,
		"day": 3,
		"active": [{"id": 60, "kind": "market", "start_day": 1, "end_day": 3}],
		"upcoming": [],
	})
	fallback_ok = _check(
		missing_panel.row_count() == 1
			and missing_panel.row_detail_text(0) == "Day 2/2 · Attendance: — · Cost: — · Happiness: — · 1 day left"
			and str(missing_panel.row_effects(0).get("cost", "")) == "—"
			and not bool(missing_panel.row_effects(0).get("cost_available", true))
			and int(missing_panel.row_effects(0).get("total_days", 0)) == 2,
		"fallback.missing_fields"
	) and fallback_ok
	missing_panel.refresh({})
	fallback_ok = _check(
		not missing_panel.is_available()
			and missing_panel.summary_text() == "—"
			and missing_panel.row_detail_text(0) == ""
			and not missing_panel.row_detail_visible(0),
		"fallback.empty_payload"
	) and fallback_ok
	missing_panel.refresh({"ok": "yes", "day": 4})
	fallback_ok = _check(
		not missing_panel.is_available() and missing_panel.summary_text() == "—",
		"fallback.non_bool_ok"
	) and fallback_ok
	missing_panel.refresh({
		"ok": true,
		"day": "bad",
		"active": "bad",
		"upcoming": [
			{"id": "x", "kind": "market", "start_day": 1, "end_day": 2},
			{"id": -1, "kind": "market", "start_day": 1, "end_day": 2},
			{"id": 1, "kind": 5, "start_day": 1, "end_day": 2},
			{"id": 2, "kind": "market", "start_day": 2, "end_day": 2},
			{"id": 3, "kind": "market", "start_day": "2", "end_day": 4},
		],
	})
	fallback_ok = _check(
		missing_panel.is_available()
			and missing_panel.is_empty()
			and int(missing_panel.state().get("day", -1)) == 0
			and missing_panel.summary_text() == "No scheduled events."
			and missing_panel.row_count() == 1
			and missing_panel.row_detail_text(0) == ""
			and not missing_panel.row_detail_visible(0),
		"fallback.malformed_rows"
	) and fallback_ok
	missing_panel.queue_free()

	# --- 4. Simulated day ticks: active first, countdowns advance -----------
	_world._advance_construction(DAY_SECONDS)
	active_ok = _check(
		panel.summary_text() == "Day 1 · 1 active · 1 upcoming"
			and panel.row_count() == 2
			and panel.row_status(0) == "active"
			and panel.row_event_id(0) == market_id
			and panel.row_text(0).contains("Market")
			and panel.row_text(0).contains("Active")
			and panel.row_text(0).contains("2 days left")
			and panel.row_text(0).contains("+0.08 happiness/day")
			and panel.row_detail_text(0) == "Day 1/2 · Attendance: 0 · Cost: 800 · Happiness: +0.08/day · 2 days left"
			and panel.row_detail_visible(0)
			and panel.row_status(1) == "upcoming"
			and panel.row_event_id(1) == fair_id
			and panel.row_text(1).contains("Fair")
			and panel.row_text(1).contains("Upcoming")
			and panel.row_text(1).contains("in 2 days")
			and panel.row_detail_text(1) == "total 4 days · Attendance: — · Cost: 1,500 · Happiness: +0.12/day · in 2 days",
		"active.day1"
	) and active_ok
	attendance_ok = _check(
		str(panel.row_effects(0).get("attendance", "")) == "0"
			and bool(panel.row_effects(0).get("attendance_available", false))
			and int(panel.row_effects(0).get("attendance_recorded", -1)) == 0,
		"active.attendance"
	) and attendance_ok
	revenue_ok = _check(
		str(panel.row_effects(0).get("cost", "")) == "800"
			and bool(panel.row_effects(0).get("cost_available", false))
			and is_equal_approx(float(panel.row_effects(0).get("cost_amount", -1.0)), 800.0),
		"active.cost"
	) and revenue_ok
	happiness_ok = _check(
		str(panel.row_effects(0).get("happiness", "")) == "+0.08/day"
			and is_equal_approx(float(panel.row_effects(0).get("happiness_per_day", -1.0)), 0.08)
			and is_equal_approx(float(panel.row_effects(0).get("happiness_total", -1.0)), 0.16),
		"active.happiness"
	) and happiness_ok
	days_ok = _check(
		str(panel.row_effects(0).get("days", "")) == "Day 1/2"
			and int(panel.row_effects(0).get("total_days", 0)) == 2
			and int(panel.row_effects(0).get("current_day", 0)) == 1
			and int(panel.row_effects(0).get("remaining_days", 0)) == 2
			and str(panel.row_effects(1).get("days", "")) == "total 4 days",
		"active.days"
	) and days_ok
	fallback_ok = _check(
		str(panel.row_effects(1).get("attendance", "")) == "—"
			and not bool(panel.row_effects(1).get("attendance_available", true)),
		"active.upcoming_fallback"
	) and fallback_ok
	countdown_ok = _check(
		_world.events_countdown_line().contains("Active event: Market")
			and _world.status_label.text.contains("Active event: Market"),
		"countdown.hud_preserved"
	) and countdown_ok
	_world._advance_construction(DAY_SECONDS)
	countdown_ok = _check(
		panel.summary_text() == "Day 2 · 1 active · 1 upcoming"
			and panel.row_text(0).contains("1 day left")
			and panel.row_text(1).contains("in 1 day")
			and panel.row_detail_text(0) == "Day 2/2 · Attendance: 0 · Cost: 800 · Happiness: +0.08/day · 1 day left"
			and panel.row_detail_text(1).contains("in 1 day"),
		"countdown.day2"
	) and countdown_ok
	days_ok = _check(
		str(panel.row_effects(0).get("days", "")) == "Day 2/2"
			and int(panel.row_effects(0).get("current_day", 0)) == 2
			and int(panel.row_effects(0).get("remaining_days", 0)) == 1,
		"countdown.days_progress"
	) and days_ok

	# --- 5. Photo mode hides and restores the dashboard section -------------
	var dashboard_was_visible: bool = _world.dashboard_visible
	if not dashboard_was_visible:
		_world._toggle_dashboard()
	var photo_ok = _check(
		_world.dashboard_visible and panel.is_visible_in_tree(), "photo.before"
	)
	photo_ok = _check(_world._toggle_photo_mode(), "photo.enter") and photo_ok
	photo_ok = _check(
		_world.photo_mode.is_active()
			and not _world.dashboard_panel.is_visible_in_tree()
			and not panel.is_visible_in_tree(),
		"photo.hidden"
	) and photo_ok
	photo_ok = _check(_world._toggle_photo_mode(), "photo.exit") and photo_ok
	photo_ok = _check(
		not _world.photo_mode.is_active()
			and _world.dashboard_panel.is_visible_in_tree()
			and panel.is_visible_in_tree(),
		"photo.restored"
	) and photo_ok
	pad_ok = _check(photo_ok, "pad.photo") and pad_ok

	# Reduced motion: reveal snaps and announces politely.
	MenuSettings.apply_reduced_motion(true)
	if _world.dashboard_visible:
		_world._toggle_dashboard()
	_world._toggle_dashboard()
	pad_ok = _check(
		_world.dashboard_visible
			and panel.is_visible_in_tree()
			and panel.last_reveal_instant()
			and not panel.live_text().is_empty()
			and panel.live_text().length() <= A11Y_NAME_LIMIT
			and panel.live_text().contains("City events:")
			and panel.live_region().accessibility_live == 1,
		"pad.reduced_reveal"
	) and pad_ok
	MenuSettings.apply_reduced_motion(false)

	# --- 6. Time tick completes Market and makes Fair active ----------------
	_world._advance_construction(DAY_SECONDS)
	active_ok = _check(
		panel.summary_text() == "Day 3 · 1 active · 0 upcoming"
			and panel.row_count() == 1
			and panel.row_event_id(0) == fair_id
			and panel.row_status(0) == "active"
			and panel.row_text(0).contains("Fair")
			and panel.row_text(0).contains("4 days left")
			and panel.row_detail_text(0) == "Day 1/4 · Attendance: 0 · Cost: 1,500 · Happiness: +0.12/day · 4 days left",
		"active.day3_completed"
	) and active_ok
	days_ok = _check(
		str(panel.row_effects(0).get("days", "")) == "Day 1/4"
			and int(panel.row_effects(0).get("total_days", 0)) == 4
			and int(panel.row_effects(0).get("current_day", 0)) == 1
			and int(panel.row_effects(0).get("remaining_days", 0)) == 4,
		"active.day3_days"
	) and days_ok

	# --- 7. Pad/keyboard: focus ring, arrows, Enter/Space/A opens calendar --
	# Add one upcoming Market so the live fixture has active + upcoming rows.
	var market2: Dictionary = _world.core.event_schedule_at(SEED, "market", 160.0, 125.0)
	if not _check(bool(market2.get("ok", false)), "fixture.market2"):
		_report(active_ok, upcoming_ok, order_ok, empty_ok, countdown_ok, pad_ok, readonly_ok, i18n_ok)
		return
	var market2_id := int(market2.get("scheduled", -1))
	_world._refresh_events_state()
	upcoming_ok = _check(
		panel.row_count() == 2
			and panel.row_event_id(0) == fair_id
			and panel.row_status(0) == "active"
			and panel.row_event_id(1) == market2_id
			and panel.row_status(1) == "upcoming"
			and panel.row_text(1).contains("Market")
			and panel.row_text(1).contains("Upcoming")
			and panel.row_detail_text(1) == "total 2 days · Attendance: — · Cost: 800 · Happiness: +0.08/day · in 10 days",
		"upcoming.live_second"
	) and upcoming_ok

	pad_ok = _check(
		panel.focus_first()
			and panel.focused_index() == 0
			and panel.focus_style_present()
			and panel.focus_neighbors_ok()
			and panel.rows()[0].focus_mode == Control.FOCUS_ALL,
		"pad.focus_ring"
	) and pad_ok
	for index in panel.rows().size():
		panel.rows()[index].release_focus()
	pad_ok = _check(panel.focus_first(), "pad.refocus") and pad_ok
	pad_ok = _check(
		_world._dispatch_gamepad("ui_down") and panel.focused_index() == 1,
		"pad.down"
	) and pad_ok
	pad_ok = _check(
		_world._dispatch_gamepad("ui_up") and panel.focused_index() == 0,
		"pad.up"
	) and pad_ok
	_smoke_key(KEY_DOWN)
	pad_ok = _check(panel.focused_index() == 1 and panel.has_row_focus(), "pad.key_down") and pad_ok
	_smoke_key(KEY_UP)
	pad_ok = _check(panel.focused_index() == 0, "pad.key_up") and pad_ok

	# Pad A on the upcoming row opens Ctrl+E calendar focused on its Cancel.
	_world._dispatch_gamepad("ui_down")
	pad_ok = _check(panel.focused_index() == 1, "pad.activate_focus") and pad_ok
	pad_ok = _check(
		_world._dispatch_gamepad("ui_accept")
			and _world.events_panel.is_open()
			and _world.events_panel.focused_action_id() == "cancel:%d" % market2_id
			and _world.dashboard_visible,
		"pad.accept_opens_calendar"
	) and pad_ok
	_smoke_key(KEY_ESCAPE)
	pad_ok = _check(
		not _world.events_panel.is_open() and _world.dashboard_visible,
		"pad.calendar_esc_closes"
	) and pad_ok

	# Keyboard Space on the upcoming row likewise opens the calendar matching.
	panel.focus_first()
	_world._dispatch_gamepad("ui_down")
	_smoke_key(KEY_SPACE)
	pad_ok = _check(
		_world.events_panel.is_open()
			and _world.events_panel.focused_action_id() == "cancel:%d" % market2_id,
		"pad.space_opens_calendar"
	) and pad_ok
	_smoke_key(KEY_ESCAPE)
	pad_ok = _check(not _world.events_panel.is_open(), "pad.space_closed") and pad_ok

	# Keyboard Enter on the active row opens the calendar (no cancel action).
	panel.focus_first()
	_smoke_key(KEY_ENTER)
	pad_ok = _check(
		_world.events_panel.is_open() and _world.dashboard_visible,
		"pad.enter_active_opens_calendar"
	) and pad_ok
	_smoke_key(KEY_ESCAPE)
	pad_ok = _check(not _world.events_panel.is_open(), "pad.enter_closed") and pad_ok

	# Ctrl+E remains the calendar shortcut and returns focus safely.
	_smoke_key(KEY_E, true)
	pad_ok = _check(_world.events_panel.is_open(), "pad.ctrl_e_still_opens") and pad_ok
	_smoke_key(KEY_E, true)
	pad_ok = _check(not _world.events_panel.is_open(), "pad.ctrl_e_closes") and pad_ok

	# Cross-section chain: Service staffing -> Age roadmap -> City events -> Construction queue.
	_world.service_staffing_panel.focus_last()
	pad_ok = _check(
		_world._dispatch_gamepad("ui_down")
			and _world.service_staffing_panel.has_filter_focus(),
		"pad.chain_to_service_filter"
	) and pad_ok
	pad_ok = _check(
		_world._dispatch_gamepad("ui_down")
			and _world.age_roadmap_panel != null
			and _world.age_roadmap_panel.has_row_focus(),
		"pad.chain_to_age"
	) and pad_ok
	_world.age_roadmap_panel.focus_last()
	pad_ok = _check(
		_world._dispatch_gamepad("ui_down")
			and _world.age_roadmap_panel.has_action_focus()
			and _world.age_roadmap_panel.focused_action() == "copy",
		"pad.chain_age_actions"
	) and pad_ok
	pad_ok = _check(
		_world._dispatch_gamepad("ui_down")
			and panel.has_row_focus()
			and panel.focused_index() == 0,
		"pad.chain_enter"
	) and pad_ok
	pad_ok = _check(
		_world._dispatch_gamepad("ui_up")
			and _world.age_roadmap_panel.has_row_focus()
			and not panel.has_row_focus(),
		"pad.chain_leave"
	) and pad_ok
	panel.focus_first()
	pad_ok = _check(
		_world._dispatch_gamepad("ui_down")
			and panel.focused_index() == 1
			and not _world.service_staffing_panel.has_row_focus(),
		"pad.chain_internal_down"
	) and pad_ok
	if panel.rows().size() > 0:
		panel.focus_last()
		_world._dispatch_gamepad("ui_down")
		if _world.construction_queue_panel != null \
				and _world.construction_queue_panel.visible_count() > 0:
			pad_ok = _check(
				_world.construction_queue_panel.has_row_focus(),
				"pad.chain_to_queue"
			) and pad_ok
		else:
			pad_ok = _check(
				panel.has_row_focus(),
				"pad.chain_to_queue"
			) and pad_ok
	_world.service_staffing_panel.focus_first()

	# --- 8. EN/DE and pseudo accessibility bounds ---------------------------
	var en_title: String = panel.title_text()
	var en_summary: String = panel.summary_text()
	var en_row0: String = panel.row_text(0)
	var en_detail0: String = panel.row_detail_text(0)
	_world.i18n.set_locale("de")
	_world._update_dashboard()
	var de_title: String = panel.title_text()
	var de_summary: String = panel.summary_text()
	i18n_ok = _check(
		de_title == "Stadtveranstaltungen" and de_title != en_title,
		"i18n.de_title"
	) and i18n_ok
	i18n_ok = _check(
		de_summary != en_summary
			and de_summary.contains("Tag 3")
			and de_summary.contains("aktiv")
			and de_summary.contains("geplant"),
		"i18n.de_summary"
	) and i18n_ok
	i18n_ok = _check(
		panel.row_text(0) != en_row0
			and panel.row_text(0).contains("Jahrmarkt")
			and panel.row_text(0).contains("Aktiv")
			and panel.row_text(0).contains("noch 4 Tage")
			and panel.row_text(0).contains("Zufriedenheit/Tag")
			and panel.row_text(1).contains("Markt")
			and panel.row_text(1).contains("Geplant")
			and panel.row_text(1).contains("Zufriedenheit/Tag")
			and panel.row_detail_text(0) == "Tag 1/4 · Teilnahme: 0 · Kosten: 1.500 · Zufriedenheit: +0,12/Tag · noch 4 Tage"
			and panel.row_detail_text(1) == "insgesamt 2 Tage · Teilnahme: — · Kosten: 800 · Zufriedenheit: +0,08/Tag · in 10 Tagen"
			and panel.row_detail_text(0) != en_detail0
			and panel.live_text().length() <= A11Y_NAME_LIMIT
			and not panel.row_text(0).contains("!base.ui.")
			and not panel.row_text(1).contains("!base.ui.")
			and not panel.row_detail_text(0).contains("!base.ui.")
			and not panel.row_detail_text(1).contains("!base.ui."),
		"i18n.de_rows"
	) and i18n_ok

	_world.i18n.set_locale("en")
	_world._update_dashboard()
	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	var keys_ok := true
	var pseudo_table := {}
	for key in NEW_I18N_KEYS:
		var raw_en: String = str(en_table.raw(key, "en"))
		var raw_de: String = str(de_table.raw(key, "de"))
		var key_ok: bool = not raw_en.is_empty() and not raw_de.is_empty() \
			and not raw_en.begins_with("!") and not raw_de.begins_with("!") \
			and raw_en != raw_de
		key_ok = _check(key_ok, "i18n.key_%s" % key) and key_ok
		var pseudo_en := _pseudo_text(raw_en)
		key_ok = _check(
			pseudo_en.length() <= A11Y_NAME_LIMIT, "i18n.pseudo_%s" % key
		) and key_ok
		keys_ok = keys_ok and key_ok
		pseudo_table[key] = pseudo_en
	for key in REUSED_I18N_KEYS:
		var raw_en: String = str(en_table.raw(key, "en"))
		var raw_de: String = str(de_table.raw(key, "de"))
		var reused_ok: bool = not raw_en.is_empty() and not raw_de.is_empty() \
			and not raw_en.begins_with("!") and not raw_de.begins_with("!")
		keys_ok = _check(reused_ok, "i18n.reused_%s" % key) and keys_ok
		pseudo_table[key] = _pseudo_text(raw_en)
	i18n_ok = _check(keys_ok, "i18n.keys") and i18n_ok
	_world.i18n.set_override_table(pseudo_table)
	_world._update_dashboard()
	panel.reveal()
	var snapshot: Dictionary = panel.accessibility_snapshot()
	var pseudo_ok := true
	var title_entry: Dictionary = snapshot.get("title", {})
	pseudo_ok = _bounded_entry(title_entry, "title", pseudo_ok) and pseudo_ok
	var summary_entry: Dictionary = snapshot.get("summary", {})
	pseudo_ok = _bounded_entry(summary_entry, "summary", pseudo_ok) and pseudo_ok
	for entry in snapshot.get("rows", []):
		pseudo_ok = _bounded_entry(entry, "row", pseudo_ok) and pseudo_ok
	var live_entry: Dictionary = snapshot.get("live", {})
	pseudo_ok = _bounded_entry(live_entry, "live", pseudo_ok, true) and pseudo_ok
	pseudo_ok = _check(
		not str(live_entry.get("text", "")).is_empty()
			and str(live_entry.get("text", "")).length() <= A11Y_NAME_LIMIT
			and not panel.row_text(0).contains("!base.ui.")
			and not panel.title_text().contains("!base.ui."),
		"i18n.pseudo_live_bounds"
	) and pseudo_ok
	_world.i18n.set_override_table({})
	_world.i18n.set_locale("en")
	_world._update_dashboard()
	i18n_ok = _check(
		pseudo_ok
			and panel.title_text() == en_title
			and panel.summary_text() == en_summary
			and panel.row_detail_text(0) == en_detail0
			and panel.row_text(0) == en_row0,
		"i18n.pseudo_and_restore"
	) and i18n_ok

	# --- 8b. 150% UI scale layout sanity ------------------------------------
	var window := get_window()
	var original_size := window.size
	var original_scale := float(window.content_scale_factor)
	window.size = Vector2i(1280, 720)
	get_tree().root.content_scale_factor = 1.5
	if not _world.dashboard_visible:
		_world._toggle_dashboard()
	_world._update_dashboard()
	await get_tree().process_frame
	await get_tree().process_frame
	var scale_ok: bool = panel.is_visible_in_tree() \
		and panel.size.x > 0.0 \
		and panel.size.x <= panel.get_viewport_rect().size.x + 1.0 \
		and panel.get_combined_minimum_size().x <= panel.size.x + 1.0
	for index in panel.row_count():
		if not panel.row_detail_visible(index):
			scale_ok = false
		if panel.row_detail_text(index).contains("!base.ui."):
			scale_ok = false
	pad_ok = _check(scale_ok, "pad.scale_150_layout") and pad_ok
	get_tree().root.content_scale_factor = original_scale
	window.size = original_size
	await get_tree().process_frame
	await get_tree().process_frame

	# --- 9. Read-only checksums and save bytes ------------------------------
	var before_checks := _checksums(_world.core, _world)
	var save_root := OS.get_user_data_dir().path_join("events_summary_smoke")
	DirAccess.make_dir_recursive_absolute(save_root)
	var save_path := save_root.path_join("save.json")
	var saved_before: Dictionary = _world.core.world_save(save_path)
	readonly_ok = _check(bool(saved_before.get("ok", false)), "readonly.save_before") and readonly_ok
	var bytes_before: PackedByteArray = FileAccess.get_file_as_bytes(save_path)
	var saved_text := FileAccess.get_file_as_string(save_path)
	readonly_ok = _check(
		not saved_text.contains("events_summary"), "readonly.no_extra_save_field"
	) and readonly_ok

	for _refresh in range(3):
		_world._update_dashboard()
	if _world.events_panel.is_open():
		_world._close_events_panel()
	if _world.dashboard_visible:
		_world._toggle_dashboard()
	_world._toggle_dashboard()
	panel.focus_first()
	_world._dispatch_gamepad("ui_down")
	_world._dispatch_gamepad("ui_accept")
	if _world.events_panel.is_open() and _world.events_panel.action_ids().has(
		"cancel:%d" % market2_id
	):
		_world._close_events_panel()
	if _world.photo_mode.is_active():
		_world._toggle_photo_mode()
	_world._toggle_photo_mode()
	_world._toggle_photo_mode()
	readonly_ok = _check(not _world.photo_mode.is_active(), "readonly.photo_restored") and readonly_ok
	_world.i18n.set_locale("de")
	_world._update_dashboard()
	_world.i18n.set_locale("en")
	_world._update_dashboard()
	var after_checks := _checksums(_world.core, _world)
	var saved_after: Dictionary = _world.core.world_save(save_path)
	readonly_ok = _check(bool(saved_after.get("ok", false)), "readonly.save_after") and readonly_ok
	var bytes_after: PackedByteArray = FileAccess.get_file_as_bytes(save_path)
	readonly_ok = _check(before_checks == after_checks, "readonly.checksums") and readonly_ok
	readonly_ok = _check(bytes_before == bytes_after, "readonly.save_bytes") and readonly_ok
	DirAccess.remove_absolute(save_path)

	# --- cramped rows expose clipped text through the tooltip and a11y -----
	var tip_panel = EventsSummaryPanel.new()
	tip_panel.name = "EventsSummaryTooltipPanel"
	add_child(tip_panel)
	tip_panel.configure(_world.i18n)
	tip_panel.size = Vector2(470.0, 260.0)
	var long_kind := "very_long_event_kind_that_keeps_going_for_the_tooltip_probe"
	tip_panel.refresh({
		"ok": true,
		"day": 0,
		"active": [],
		"upcoming": [
			{"id": 1, "kind": "market", "start_day": 1, "end_day": 2},
			{"id": 2, "kind": long_kind, "start_day": 2, "end_day": 4},
		],
	})
	await get_tree().process_frame
	await get_tree().process_frame
	_check(
		tip_panel.row_count() == 2
			and tip_panel.row_event_id(0) == 1
			and tip_panel.row_event_id(1) == 2,
		"tooltip.row_order"
	)
	_check(
		not tip_panel.row_truncated(0)
			and tip_panel.row_tooltip(0).is_empty()
			and tip_panel.row_a11y_description(0).contains("Opens the events calendar."),
		"tooltip.short_keeps_hint"
	)
	_check(
		tip_panel.row_truncated(1)
			and tip_panel.row_tooltip(1) == tip_panel.row_text(1)
			and tip_panel.row_a11y_description(1).length() <= 240
			and tip_panel.row_text(1).begins_with(tip_panel.row_a11y_description(1)),
		"tooltip.long_full_text"
	)
	_check(
		tip_panel.focus_first()
			and tip_panel.focused_index() == 0
			and tip_panel.move_focus(1) == 1
			and tip_panel.focused_index() == 1
			and tip_panel.move_focus(-1) == 0,
		"tooltip.focus_order"
	)
	tip_panel.queue_free()

	_report(
		active_ok, upcoming_ok, order_ok, empty_ok, countdown_ok, pad_ok,
		readonly_ok, i18n_ok, attendance_ok, revenue_ok, happiness_ok,
		days_ok, fallback_ok
	)


func _find_spot(world, x: float, z: float) -> Vector2:
	for ring in range(0, 12):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(x + float(dx) * 8.0, z + float(dz) * 8.0)
				var probe: Dictionary = world.core.world_validate_placement(
					SEED, world.blueprint_path, candidate.x, candidate.y, 0
				)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(x, z)


func _checksums(core, world) -> String:
	return "%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s" % [
		str(core.world_placement_checksum()),
		str(core.construction_checksum()),
		str(core.population_checksum()),
		str(core.economy_checksum()),
		str(core.road_checksum()),
		str(core.settlement_checksum()),
		str(core.terrain_delta_checksum()),
		str(core.industry_checksum()),
		str(core.utilities_checksum()),
		str(core.services_checksum()),
		str(core.research_checksum()),
		str(world.events_state_cache.get("checksum", "")),
	]


func _bounded_entry(
	entry: Dictionary,
	label: String,
	current_ok: bool,
	allow_empty_name := false
) -> bool:
	var entry_name := str(entry.get("name", ""))
	var description := str(entry.get("description", ""))
	var ok := current_ok
	if not allow_empty_name:
		ok = _check(
			not entry_name.is_empty() and not entry_name.contains("!base.ui."),
			"pseudo.%s_name" % label
		) and ok
	ok = _check(entry_name.length() <= A11Y_NAME_LIMIT, "pseudo.%s_name_bound" % label) and ok
	ok = _check(
		description.length() <= A11Y_DESCRIPTION_LIMIT,
		"pseudo.%s_desc_bound" % label
	) and ok
	return ok


func _pseudo_text(text: String) -> String:
	var re := RegEx.new()
	re.compile("\\{[A-Za-z0-9_]+\\}")
	var body := ""
	var cursor := 0
	for match in re.search_all(text):
		body += _accent(text.substr(cursor, match.get_start() - cursor))
		body += match.get_string()
		cursor = match.get_end()
	body += _accent(text.substr(cursor))
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var pad := target - body.length() - 2
	if pad > 0:
		body += "·".repeat(pad)
	return "«" + body + "»"


func _accent(text: String) -> String:
	var out := ""
	for index in text.length():
		var ch := text.substr(index, 1)
		out += str(PSEUDO_ACCENTS.get(ch, ch))
	return out


func _smoke_key(code: int, ctrl: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.ctrl_pressed = ctrl
	_world._unhandled_input(event)


func _report(
	active_ok: bool,
	upcoming_ok: bool,
	order_ok: bool,
	empty_ok: bool,
	countdown_ok: bool,
	pad_ok: bool,
	readonly_ok: bool,
	i18n_ok: bool,
	attendance_ok := true,
	revenue_ok := true,
	happiness_ok := true,
	days_ok := true,
	fallback_ok := true
) -> void:
	var flags := [
		active_ok, upcoming_ok, order_ok, empty_ok,
		countdown_ok, pad_ok, readonly_ok, i18n_ok,
		attendance_ok, revenue_ok, happiness_ok, days_ok, fallback_ok,
	]
	var all_ok := _failures.is_empty() and flags.all(func(value): return value)
	if all_ok:
		print(
			(
				"EVENTS_SUMMARY status=ok checks=%d active=1 upcoming=1 order=1 "
				+ "empty=1 countdown=1 pad=1 readonly=1 i18n=1"
			) % _checks
		)
		print(
			(
				"EVENTS_SUMMARY_EFFECTS status=ok checks=%d attendance=1 revenue=1 "
				+ "happiness=1 days=1 fallback=1 pad=1 i18n=1"
			) % _checks
		)
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("EVENTS_SUMMARY_FAIL %s" % failure)
	print(
		(
			"EVENTS_SUMMARY status=failed checks=%d active=%d upcoming=%d "
			+ "order=%d empty=%d countdown=%d pad=%d readonly=%d i18n=%d"
		) % [
			_checks,
			1 if active_ok else 0,
			1 if upcoming_ok else 0,
			1 if order_ok else 0,
			1 if empty_ok else 0,
			1 if countdown_ok else 0,
			1 if pad_ok else 0,
			1 if readonly_ok else 0,
			1 if i18n_ok else 0,
		]
	)
	print(
		(
			"EVENTS_SUMMARY_EFFECTS status=failed checks=%d attendance=%d "
			+ "revenue=%d happiness=%d days=%d fallback=%d pad=%d i18n=%d"
		) % [
			_checks,
			1 if attendance_ok else 0,
			1 if revenue_ok else 0,
			1 if happiness_ok else 0,
			1 if days_ok else 0,
			1 if fallback_ok else 0,
			1 if pad_ok else 0,
			1 if i18n_ok else 0,
		]
	)
	get_tree().quit(1)
