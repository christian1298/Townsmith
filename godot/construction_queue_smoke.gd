extends Node

## Headless contract for the F1 Construction queue section (docs/57 §5.14,
## docs/100 B-136, docs/101).
##
## Covers the read-only bridge payloads (`construction_sites()` +
## `world_placements()`), real in-progress/stalled/completed/empty sites,
## deterministic stalled-first then id-ascending ordering, the 32-row display
## cap with aggregated overflow and phase counts, honest `—`/reason fields,
## compact localized per-site ETA (bridge `eta_s` present only when staffed
## and unstalled; stalled/unknown/no-crew render `ETA —`), row focus/pad/
## keyboard camera jump through the world fly-to path without changing
## selection or pause mode, stale and photo-mode refusal, photo hide/restore,
## EN/DE + pseudo a11y bounds, and unchanged checksums.
##
## Prints exactly:
##   CONSTRUCTION_QUEUE status=ok checks=<n> rows=1 order=1 stalled=1 cap=1 jump=1 empty=1 photo=1 pad=1 readonly=1 i18n=1
##   CONSTRUCTION_ETA status=ok checks=<n> active=1 stalled=1 unknown=1 duration=1 i18n=1 readonly=1
##   CONSTRUCTION_FILTER status=ok checks=<n> all=1 active=1 stalled=1 empty=1 count=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")
const ConstructionQueuePanel = preload("res://construction_queue_panel.gd")

const SEED := 2026
const SPOT_STEP := 8.0
const SPOT_RINGS := 12
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const I18N_KEYS := [
	"base.ui.construction_queue.title",
	"base.ui.construction_queue.a11y.title",
	"base.ui.construction_queue.a11y.desc",
	"base.ui.construction_queue.a11y.live",
	"base.ui.construction_queue.a11y.row",
	"base.ui.construction_queue.hint",
	"base.ui.construction_queue.filter.label",
	"base.ui.construction_queue.filter.all",
	"base.ui.construction_queue.filter.active",
	"base.ui.construction_queue.filter.stalled",
	"base.ui.construction_queue.filter.a11y",
	"base.ui.construction_queue.sort.label",
	"base.ui.construction_queue.sort.default",
	"base.ui.construction_queue.sort.id",
	"base.ui.construction_queue.sort.eta",
	"base.ui.construction_queue.sort.phase",
	"base.ui.construction_queue.sort.a11y",
	"base.ui.construction_queue.live.sort",
	"base.ui.construction_queue.live.sort_no_match",
	"base.ui.construction_queue.summary",
	"base.ui.construction_queue.row",
	"base.ui.construction_queue.empty",
	"base.ui.construction_queue.no_match",
	"base.ui.construction_queue.unavailable",
	"base.ui.construction_queue.unavailable_code",
	"base.ui.construction_queue.overflow",
	"base.ui.construction_queue.phase_count",
	"base.ui.construction_queue.status.active",
	"base.ui.construction_queue.status.stalled",
	"base.ui.construction_queue.reason.funds",
	"base.ui.construction_queue.reason.trade",
	"base.ui.construction_queue.reason.materials",
	"base.ui.construction_queue.reason.other",
	"base.ui.construction_queue.crew",
	"base.ui.construction_queue.materials",
	"base.ui.construction_queue.materials_short",
	"base.ui.construction_queue.progress_eta",
	"base.ui.construction_queue.duration.seconds",
	"base.ui.construction_queue.duration.minutes_seconds",
	"base.ui.construction_queue.duration.hours_minutes",
	"base.ui.construction_queue.duration.days_hours",
	"base.ui.construction_queue.live.reveal",
	"base.ui.construction_queue.live.filter",
	"base.ui.construction_queue.live.filter_no_match",
	"base.ui.construction_queue.live.jump",
	"base.ui.construction_queue.live.jump_unavailable",
	"base.ui.construction_queue.missing.name",
	"base.ui.construction_queue.missing.phase",
	"base.ui.construction_queue.missing.progress",
	"base.ui.construction_queue.missing.crew",
	"base.ui.construction_queue.missing.materials",
	"base.ui.construction_queue.missing.eta",
]
const PSEUDO_ACCENTS := {
	"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
	"A": "Á", "E": "É", "I": "Í", "O": "Ó", "U": "Ú", "Y": "Ý",
}

var _checks := 0
var _eta_checks := 0
var _filter_checks := 0
var _failures: PackedStringArray = []
var _world
var _jump_calls: Array = []


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


func _eta_check(condition: bool, label: String) -> bool:
	_eta_checks += 1
	return _check(condition, "eta." + label)


func _filter_check(condition: bool, label: String) -> bool:
	_filter_checks += 1
	return _check(condition, "filter." + label)


func _ready() -> void:
	set_process(false)
	await get_tree().process_frame
	await _run()


func _on_panel_jump(placement_id: int) -> void:
	_jump_calls.append(placement_id)


func _placements_base() -> Array:
	return [
		{"id": 2, "blueprint_id": "base:cottage", "name": "Cottage"},
		{"id": 4, "blueprint_id": "base:workshop", "name": "Workshop"},
		{"id": 5, "blueprint_id": "base:cottage", "name": "Cottage"},
		{"id": 7, "blueprint_id": "base:workshop", "name": "Workshop"},
		{"id": 9, "blueprint_id": "base:cottage", "name": "Cottage"},
	]


func _base_payload() -> Array:
	var sites := [
		{
			"id": 9, "phase": "complete", "phase_progress": 1.0, "progress": 1.0,
			"complete": true, "materials_required": 100, "materials_delivered": 100,
			"crew_required": 0, "crew_assigned": 0, "trade": "engineer",
		},
		{
			"id": 7, "phase": "envelope", "phase_progress": 0.1, "progress": 0.1,
			"complete": false, "stall_reason": "materials", "eta_s": 99.0,
			"materials_required": 200, "materials_delivered": 0,
			"crew_required": 3, "crew_assigned": 0, "trade": "carpenter",
		},
		{
			"id": 4, "phase": "structure", "phase_progress": 0.75, "progress": 0.75,
			"complete": false, "materials_required": 100, "materials_delivered": 100,
			"crew_required": 4, "crew_assigned": 4, "trade": "carpenter",
		},
		{
			"id": 5, "phase": "foundation", "phase_progress": 0.25, "progress": 0.25,
			"complete": false, "stall_reason": "payment", "payment_stalled": true,
			"materials_required": 100, "materials_delivered": 20,
			"crew_required": 3, "crew_assigned": 2, "trade": "mason",
		},
		{
			"id": 2, "phase": "survey", "phase_progress": 0.5, "progress": 0.5,
			"complete": false, "eta_s": 65.0,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 1, "crew_assigned": 1, "trade": "laborer",
		},
	]
	return [
		{"ok": true, "count": sites.size(), "sites": sites, "checksum": "0000000000000000"},
		{"ok": true, "placements": _placements_base()},
	]


func _missing_payload() -> Array:
	var sites := [
		{"id": 30, "complete": false},
		{
			"id": 31, "complete": false, "stall_reason": "crew",
			"phase": "survey", "phase_progress": 0.0, "progress": 0.0,
			"materials_required": 100, "materials_delivered": 0,
			"crew_required": 2, "crew_assigned": 0, "trade": "laborer",
		},
		{
			"id": 32, "complete": false, "stall_reason": "mystery",
			"phase": "survey", "progress": 0.0,
			"materials_required": 0, "crew_required": 0,
		},
	]
	return [
		{"ok": true, "count": sites.size(), "sites": sites},
		{"ok": true, "placements": []},
	]


func _active_only_payload() -> Array:
	var sites := [
		{
			"id": 40, "phase": "survey", "phase_progress": 0.5,
			"progress": 0.5, "complete": false, "eta_s": 30.0,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 1, "crew_assigned": 1, "trade": "laborer",
		},
	]
	var placements: Array = [
		{"id": 40, "blueprint_id": "base:cottage", "name": "Cottage"},
	]
	return [
		{"ok": true, "count": 1, "sites": sites},
		{"ok": true, "placements": placements},
	]


func _cap_payload(reversed_sites: bool = false) -> Array:
	var sites: Array = []
	for id in range(1, 36):
		var site := {
			"id": id, "phase": "survey", "phase_progress": 0.5,
			"progress": 0.5, "complete": false,
			"materials_required": 100, "materials_delivered": 50,
			"crew_required": 1, "crew_assigned": 1, "trade": "laborer",
		}
		if id == 35:
			site["stall_reason"] = "crew"
			site["crew_assigned"] = 0
		sites.append(site)
	sites.append({"id": 36, "phase": "complete", "complete": true})
	sites.append({"id": 37, "phase": "complete", "complete": true})
	if reversed_sites:
		sites.reverse()
	var placements: Array = []
	for id in range(1, 36):
		placements.append({"id": id, "blueprint_id": "base:cottage", "name": "Cottage"})
	return [
		{"ok": true, "count": sites.size(), "sites": sites},
		{"ok": true, "placements": placements},
	]


func _row_ids(panel) -> Array:
	var ids: Array = []
	for index in panel.visible_count():
		ids.append(panel.row_id(index))
	return ids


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
		var character := text.substr(index, 1)
		out += str(PSEUDO_ACCENTS.get(character, character))
	return out


func _run() -> void:
	var rows_ok := true
	var order_ok := true
	var stalled_ok := true
	var cap_ok := true
	var jump_ok := true
	var empty_ok := true
	var photo_ok := true
	var pad_ok := true
	var readonly_ok := true
	var i18n_ok := true
	var eta_ok := true
	var filter_all_ok := true
	var filter_active_ok := true
	var filter_stalled_ok := true
	var filter_empty_ok := true
	var filter_count_ok := true
	var filter_focus_ok := true
	var filter_pad_ok := true
	var filter_i18n_ok := true
	var filter_readonly_ok := true

	# 1. Standalone panel: empty/unavailable states, real-shaped fixtures,
	# ordering, stalls, missing fields, cap/overflow, node reuse, and i18n.
	var i18n = WorldI18n.new("en")
	var panel = ConstructionQueuePanel.new()
	panel.name = "ConstructionQueuePanelSmoke"
	add_child(panel)
	panel.configure(i18n)
	panel.jump_requested.connect(_on_panel_jump)
	await get_tree().process_frame

	var empty_state: Dictionary = panel.refresh(
		{"ok": true, "sites": [{"id": 1, "complete": true}]},
		{"ok": true, "placements": [{"id": 1, "blueprint_id": "base:cottage", "name": "Cottage"}]}
	)
	empty_ok = _check(bool(empty_state.get("empty", false)), "panel.empty_flag") and empty_ok
	empty_ok = _check(int(empty_state.get("active", -1)) == 0, "panel.empty_active") and empty_ok
	empty_ok = _check(panel.summary_text() == "—", "panel.empty_summary") and empty_ok
	empty_ok = _check(panel.reason_text().contains("No active construction sites"), "panel.empty_reason") and empty_ok
	empty_ok = _check(panel.title_text() == "Construction queue", "panel.title") and empty_ok
	empty_ok = _check(panel.visible_count() == 0 and not panel.focus_first(), "panel.empty_no_rows") and empty_ok
	var before_reveal := panel.announce_count()
	panel.reveal()
	empty_ok = _check(
		panel.last_reveal_instant()
			and panel.announce_count() == before_reveal + 1
			and panel.last_announcement().contains("No active construction sites")
			and panel.live_region().accessibility_live == 1,
		"panel.empty_reveal"
	) and empty_ok

	filter_empty_ok = _filter_check(
		panel.filter_mode() == "all"
			and panel.filter_text().contains("Status: All")
			and panel.filter_text().contains("(0)")
			and not panel.focus_first()
			and panel.focus_filter()
			and panel.has_filter_focus()
			and panel.cycle_filter(1)
			and panel.filter_mode() == "active"
			and bool(panel.state().get("empty", false))
			and not bool(panel.state().get("no_match", true))
			and panel.filter_text().contains("Active")
			and panel.filter_text().contains("(0)")
			and panel.reason_text().contains("No active construction sites")
			and panel.select_filter("all")
			and panel.filter_mode() == "all",
		"empty.filter_focus_cycle_restore"
	) and filter_empty_ok

	var unavailable: Dictionary = panel.refresh({"ok": false, "error_code": "seed_mismatch"})
	empty_ok = _check(
		not bool(unavailable.get("ok", true))
			and panel.summary_text() == "—"
			and panel.reason_text().contains("Construction queue unavailable")
			and panel.reason_text().contains("seed_mismatch")
			and panel.visible_count() == 0,
		"panel.unavailable"
	) and empty_ok
	filter_empty_ok = _filter_check(
		panel.filter_text() == ""
			and not panel.focus_filter()
			and not panel.cycle_filter(1)
			and panel.filter_mode() == "all",
		"unavailable.filter_hidden_refused"
	) and filter_empty_ok

	var base := _base_payload()
	var state: Dictionary = panel.refresh(base[0], base[1])
	rows_ok = _check(bool(state.get("ok", false)) and bool(state.get("available", false)), "base.ok") and rows_ok
	rows_ok = _check(int(state.get("active", 0)) == 4, "base.active") and rows_ok
	rows_ok = _check(panel.visible_count() == 4 and panel.rows().size() == 4, "base.shown_rows") and rows_ok
	rows_ok = _check(panel.summary_text().contains("4 active") and panel.summary_text().contains("2 stalled"), "base.summary") and rows_ok
	rows_ok = _check(
		panel.phases_text().contains("Survey: 1")
			and panel.phases_text().contains("Foundation: 1")
			and panel.phases_text().contains("Structure: 1")
			and panel.phases_text().contains("Envelope: 1"),
		"base.phase_counts"
	) and rows_ok
	rows_ok = _check(panel.overflow_text() == "", "base.no_overflow") and rows_ok
	order_ok = _check(_row_ids(panel) == [5, 7, 2, 4], "order.stalled_then_id") and order_ok
	# Refreshing never reorders or allocates nodes.
	var children_before := panel.get_child_count()
	var state_text_before := JSON.stringify(panel.state())
	for _repeat in 6:
		panel.refresh(base[0], base[1])
	rows_ok = _check(panel.get_child_count() == children_before, "base.node_reuse") and rows_ok
	order_ok = _check(JSON.stringify(panel.state()) == state_text_before, "order.refresh_stable") and order_ok
	order_ok = _check(_row_ids(panel) == [5, 7, 2, 4], "order.refresh_ids") and order_ok

	var row0 := panel.row_text(0)
	order_ok = _check(
		row0.contains("#5") and row0.contains("Cottage")
			and row0.contains("Foundation") and row0.contains("25% · ETA —")
			and row0.contains("Mason 2/3") and row0.contains("20/100 L · 80 L short")
			and row0.contains("Stalled: Funds"),
		"rows.stalled_payment"
	) and order_ok
	var row1 := panel.row_text(1)
	stalled_ok = _check(
		row1.contains("#7") and row1.contains("Workshop")
			and row1.contains("Envelope") and row1.contains("10% · ETA —")
			and row1.contains("Carpenter 0/3")
			and row1.contains("0/200 L · 200 L short")
			and row1.contains("Stalled: Materials"),
		"rows.stalled_materials"
	) and stalled_ok
	var row2 := panel.row_text(2)
	rows_ok = _check(
		row2.contains("#2") and row2.contains("Survey")
			and row2.contains("50% · ETA 1m 5s")
			and row2.contains("Laborer 1/1")
			and row2.contains("100/100 L")
			and row2.contains("In progress"),
		"rows.active_eta"
	) and rows_ok
	var row3 := panel.row_text(3)
	rows_ok = _check(
		row3.contains("#4") and row3.contains("Structure")
			and row3.contains("75% · ETA —")
			and row3.contains("Carpenter 4/4")
			and row3.contains("In progress"),
		"rows.active_second"
	) and rows_ok
	eta_ok = _eta_check(row0.contains("25% · ETA —"), "stalled_payment_dash") and eta_ok
	eta_ok = _eta_check(
		row1.contains("10% · ETA —") and not row1.contains("ETA 99")
			and not row1.contains("eta_s"),
		"stalled_suppresses_eta"
	) and eta_ok
	eta_ok = _eta_check(
		row2.contains("50% · ETA 1m 5s") and str(panel.row_info(2).get("eta", "")) == "1m 5s",
		"active_compact_eta"
	) and eta_ok
	eta_ok = _eta_check(
		row3.contains("75% · ETA —")
			and panel.row_a11y_description(3).contains("ETA unavailable."),
		"unknown_no_eta"
	) and eta_ok
	var en_duration_minutes := panel.format_eta_duration(65.0)
	eta_ok = _eta_check(panel.format_eta_duration(0.2) == "1 s", "duration_ceil_seconds") and eta_ok
	eta_ok = _eta_check(panel.format_eta_duration(12.0) == "12 s", "duration_seconds") and eta_ok
	eta_ok = _eta_check(en_duration_minutes == "1m 5s", "duration_minutes_seconds") and eta_ok
	eta_ok = _eta_check(panel.format_eta_duration(3725.0) == "1h 2m", "duration_hours_minutes") and eta_ok
	eta_ok = _eta_check(panel.format_eta_duration(90000.0) == "1d 1h", "duration_days_hours") and eta_ok
	eta_ok = _eta_check(
		panel.format_eta_duration(NAN) == "—"
			and panel.format_eta_duration(INF) == "—"
			and panel.format_eta_duration(-1.0) == "—",
		"duration_invalid"
	) and eta_ok
	rows_ok = _check(
		not row0.contains("!base.ui.") and not row1.contains("!base.ui.")
			and not panel.phases_text().contains("!base.ui."),
		"rows.no_missing_keys"
	) and rows_ok
	for index in panel.visible_count():
		rows_ok = _check(
			panel.row_a11y_name(index) != ""
				and panel.row_a11y_name(index).length() <= A11Y_NAME_LIMIT
				and panel.row_a11y_description(index).length() <= A11Y_DESCRIPTION_LIMIT,
			"rows.a11y_bound_%d" % index
		) and rows_ok

	# --- Status filter: All default, Active, Stalled, wrap, focus, click ---
	var filter_all_text := panel.filter_text()
	var filter_all_state: Dictionary = panel.state()
	filter_all_ok = _filter_check(
		panel.filter_mode() == "all"
			and filter_all_text.contains("Status: All")
			and filter_all_text.contains("(4)")
			and str(filter_all_state.get("filter", "")) == "all"
			and not bool(filter_all_state.get("no_match", true))
			and int(filter_all_state.get("total", -1)) == 4
			and int(filter_all_state.get("matched", -1)) == 4
			and int(filter_all_state.get("matched_active", -1)) == 2
			and int(filter_all_state.get("matched_stalled", -1)) == 2
			and panel.filter_a11y_name() != ""
			and panel.filter_a11y_name().length() <= A11Y_NAME_LIMIT
			and panel.filter_a11y_description().contains("Left/Right")
			and panel.filter_a11y_description().length() <= A11Y_DESCRIPTION_LIMIT
			and _row_ids(panel) == [5, 7, 2, 4],
		"all_default_unchanged"
	) and filter_all_ok

	filter_focus_ok = _filter_check(
		panel.focus_filter()
			and panel.has_filter_focus()
			and not panel.has_row_focus()
			and panel.focused_index() == -1
			and panel.has_control_focus()
			and panel.can_focus_section(),
		"focus_filter_controls"
	) and filter_focus_ok

	var filter_live_before: int = panel.announce_count()
	var right_to_active: bool = panel.handle_pad("ui_right")
	var active_state: Dictionary = panel.state()
	filter_active_ok = _filter_check(
		right_to_active
			and panel.filter_mode() == "active"
			and int(active_state.get("active", -1)) == 4
			and int(active_state.get("stalled", -1)) == 2
			and int(active_state.get("total", -1)) == 4
			and int(active_state.get("matched", -1)) == 2
			and int(active_state.get("matched_active", -1)) == 2
			and int(active_state.get("matched_stalled", -1)) == 0
			and int(active_state.get("shown", -1)) == 2
			and int(active_state.get("overflow", -1)) == 0
			and not bool(active_state.get("empty", true))
			and not bool(active_state.get("no_match", true))
			and _row_ids(panel) == [2, 4]
			and panel.visible_count() == 2
			and panel.summary_text().contains("4 active")
			and panel.summary_text().contains("2 stalled")
			and panel.phases_text().contains("Survey: 1")
			and panel.phases_text().contains("Structure: 1")
			and not panel.phases_text().contains("Foundation")
			and not panel.phases_text().contains("Envelope")
			and panel.filter_text().contains("Active")
			and panel.filter_text().contains("(2)")
			and panel.row_text(0).contains("#2")
			and panel.row_text(0).contains("Cottage")
			and panel.row_text(0).contains("Survey")
			and panel.row_text(0).contains("50% · ETA 1m 5s")
			and panel.row_text(0).contains("Laborer 1/1")
			and panel.row_text(0).contains("100/100 L")
			and panel.row_text(0).contains("In progress")
			and panel.row_text(1).contains("#4")
			and panel.row_text(1).contains("Workshop")
			and panel.row_text(1).contains("Structure")
			and panel.row_text(1).contains("75% · ETA —")
			and panel.row_text(1).contains("Carpenter 4/4")
			and panel.row_text(1).contains("In progress")
			and panel.has_filter_focus()
			and panel.announce_count() == filter_live_before + 1
			and panel.last_announcement().contains("Active")
			and panel.last_announcement().contains("2")
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.live_region().accessibility_live == 1,
		"active_only_rows_eta_counts"
	) and filter_active_ok

	filter_live_before = panel.announce_count()
	var accept_to_stalled: bool = panel.handle_accept()
	var stalled_filter_state: Dictionary = panel.state()
	filter_stalled_ok = _filter_check(
		accept_to_stalled
			and panel.filter_mode() == "stalled"
			and int(stalled_filter_state.get("active", -1)) == 4
			and int(stalled_filter_state.get("stalled", -1)) == 2
			and int(stalled_filter_state.get("total", -1)) == 4
			and int(stalled_filter_state.get("matched", -1)) == 2
			and int(stalled_filter_state.get("matched_active", -1)) == 0
			and int(stalled_filter_state.get("matched_stalled", -1)) == 2
			and int(stalled_filter_state.get("shown", -1)) == 2
			and int(stalled_filter_state.get("overflow", -1)) == 0
			and _row_ids(panel) == [5, 7]
			and panel.phases_text().contains("Foundation: 1")
			and panel.phases_text().contains("Envelope: 1")
			and not panel.phases_text().contains("Survey")
			and not panel.phases_text().contains("Structure")
			and panel.filter_text().contains("Stalled")
			and panel.filter_text().contains("(2)")
			and panel.row_text(0).contains("#5")
			and panel.row_text(0).contains("Foundation")
			and panel.row_text(0).contains("25% · ETA —")
			and panel.row_text(0).contains("Mason 2/3")
			and panel.row_text(0).contains("20/100 L · 80 L short")
			and panel.row_text(0).contains("Stalled: Funds")
			and panel.row_text(1).contains("#7")
			and panel.row_text(1).contains("Envelope")
			and panel.row_text(1).contains("10% · ETA —")
			and panel.row_text(1).contains("Carpenter 0/3")
			and panel.row_text(1).contains("Stalled: Materials")
			and panel.has_filter_focus()
			and panel.announce_count() == filter_live_before + 1
			and panel.last_announcement().contains("Stalled")
			and panel.last_announcement().contains("2")
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT,
		"stalled_only_rows_no_eta_counts"
	) and filter_stalled_ok

	var children_during_filter := panel.get_child_count()
	filter_live_before = panel.announce_count()
	var accept_wrap_all: bool = panel.handle_pad("ui_accept")
	filter_all_ok = _filter_check(
		accept_wrap_all
			and panel.filter_mode() == "all"
			and panel.filter_text() == filter_all_text
			and _row_ids(panel) == [5, 7, 2, 4]
			and panel.phases_text().contains("Survey: 1")
			and panel.phases_text().contains("Foundation: 1")
			and panel.phases_text().contains("Structure: 1")
			and panel.phases_text().contains("Envelope: 1")
			and panel.has_filter_focus()
			and panel.announce_count() == filter_live_before + 1
			and panel.last_announcement().contains("All")
			and panel.last_announcement().contains("4")
			and panel.get_child_count() == children_during_filter,
		"wrap_all_restores_default_reuse"
	) and filter_all_ok

	filter_pad_ok = _filter_check(
		panel.handle_pad("ui_left")
			and panel.filter_mode() == "stalled"
			and _row_ids(panel) == [5, 7]
			and panel.handle_pad("ui_right")
			and panel.filter_mode() == "all"
			and _row_ids(panel) == [5, 7, 2, 4]
			and panel.filter_text() == filter_all_text,
		"pad_left_wrap_right_restore"
	) and filter_pad_ok

	filter_pad_ok = _filter_check(
		panel.handle_pad("ui_down")
			and panel.has_sort_focus()
			and not panel.has_filter_focus()
			and not panel.has_row_focus()
			and panel.handle_pad("ui_down")
			and panel.focused_index() == 0
			and panel.has_row_focus()
			and not panel.has_sort_focus()
			and panel.handle_pad("ui_up")
			and panel.has_sort_focus()
			and panel.handle_pad("ui_up")
			and panel.has_filter_focus(),
		"row_filter_focus_ring_wrap"
	) and filter_pad_ok
	filter_focus_ok = _filter_check(
		panel.focus_last()
			and panel.focused_index() == 3
			and panel.handle_pad("ui_down")
			and panel.has_filter_focus()
			and panel.handle_pad("ui_up")
			and panel.focused_index() == 3
			and panel.has_row_focus(),
		"focus_neighbor_ring_includes_filter"
	) and filter_focus_ok
	filter_focus_ok = _filter_check(
		panel.focus_neighbors_ok(),
		"focus_neighbors_ok_with_filter"
	) and filter_focus_ok

	# Button click cycles forward and keeps focus on the filter.
	panel.focus_filter()
	var filter_button := panel.get_node("ConstructionQueueFilter") as Button
	filter_live_before = panel.announce_count()
	filter_button.pressed.emit()
	filter_pad_ok = _filter_check(
		filter_button != null
			and panel.filter_mode() == "active"
			and _row_ids(panel) == [2, 4]
			and panel.has_filter_focus()
			and panel.announce_count() == filter_live_before + 1,
		"click_cycles_keeps_focus"
	) and filter_pad_ok
	panel.select_filter("all")
	filter_focus_ok = _filter_check(
		panel.filter_mode() == "all" and _row_ids(panel) == [5, 7, 2, 4],
		"select_filter_resets_all"
	) and filter_focus_ok

	# No-match state: filter focus remains and recovers when cycling back.
	var only_active := _active_only_payload()
	panel.refresh(only_active[0], only_active[1])
	panel.focus_filter()
	var to_active_only: bool = panel.handle_pad("ui_right")
	filter_empty_ok = _filter_check(
		to_active_only
			and panel.filter_mode() == "active"
			and panel.visible_count() == 1
			and _row_ids(panel) == [40]
			and panel.row_text(0).contains("30 s")
			and panel.filter_text().contains("Active")
			and panel.filter_text().contains("(1)"),
		"no_match_setup_active"
	) and filter_empty_ok
	var no_match_live_before: int = panel.announce_count()
	var to_stalled_only: bool = panel.handle_pad("ui_right")
	var no_match_state: Dictionary = panel.state()
	filter_empty_ok = _filter_check(
		to_stalled_only
			and panel.filter_mode() == "stalled"
			and bool(no_match_state.get("ok", false))
			and not bool(no_match_state.get("empty", true))
			and bool(no_match_state.get("no_match", false))
			and int(no_match_state.get("total", -1)) == 1
			and int(no_match_state.get("active", -1)) == 1
			and int(no_match_state.get("stalled", -1)) == 0
			and int(no_match_state.get("matched", -1)) == 0
			and int(no_match_state.get("matched_active", -1)) == 0
			and int(no_match_state.get("matched_stalled", -1)) == 0
			and int(no_match_state.get("shown", -1)) == 0
			and int(no_match_state.get("overflow", -1)) == 0
			and panel.visible_count() == 0
			and panel.rows().is_empty()
			and panel.reason_text().contains("No construction sites match this filter")
			and panel.summary_text().contains("1 active")
			and panel.phases_text() == ""
			and panel.overflow_text() == ""
			and panel.filter_text().contains("Stalled")
			and panel.filter_text().contains("(0)")
			and panel.has_filter_focus()
			and panel.has_control_focus()
			and panel.announce_count() == no_match_live_before + 1
			and panel.last_announcement().contains("Stalled")
			and panel.last_announcement().contains("no matching")
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.live_region().accessibility_live == 1
			and panel.focus_first()
			and panel.has_filter_focus(),
		"no_match_localized_status_focus_recovery"
	) and filter_empty_ok
	var restore_from_no_match: bool = panel.handle_pad("ui_right")
	filter_empty_ok = _filter_check(
		restore_from_no_match
			and panel.filter_mode() == "all"
			and panel.visible_count() == 1
			and _row_ids(panel) == [40]
			and not bool(panel.state().get("no_match", true))
			and panel.reason_text() == ""
			and panel.phases_text().contains("Survey: 1")
			and panel.filter_text().contains("All")
			and panel.filter_text().contains("(1)")
			and panel.row_text(0).contains("#40")
			and panel.row_text(0).contains("Cottage")
			and panel.row_text(0).contains("Survey")
			and panel.row_text(0).contains("30 s")
			and panel.row_text(0).contains("In progress"),
		"no_match_wrap_back_restores_rows"
	) and filter_empty_ok

	# Missing fields render — with localized reasons, never fabricated zeros.
	var missing := _missing_payload()
	var missing_state: Dictionary = panel.refresh(missing[0], missing[1])
	rows_ok = _check(int(missing_state.get("active", 0)) == 3, "missing.active") and rows_ok
	order_ok = _check(_row_ids(panel) == [31, 32, 30], "order.missing_fixture") and order_ok
	stalled_ok = _check(panel.row_text(0).contains("Stalled: Trade crew"), "stalled.crew_code") and stalled_ok
	stalled_ok = _check(panel.row_text(1).contains("Stalled: Other"), "stalled.other_code") and stalled_ok
	var missing_row := panel.row_text(2)
	rows_ok = _check(
		missing_row.contains("#30") and missing_row.contains("—")
			and not missing_row.contains("Stalled"),
		"missing.dashes"
	) and rows_ok
	var missing_desc := panel.row_a11y_description(2)
	rows_ok = _check(
		missing_desc.contains("Building name unavailable")
			and missing_desc.contains("Phase unavailable")
			and missing_desc.contains("Progress unavailable")
			and missing_desc.contains("Crew or trade unavailable")
			and missing_desc.contains("Material totals unavailable")
			and missing_desc.length() <= A11Y_DESCRIPTION_LIMIT,
		"missing.reasons"
	) and rows_ok

	# Cap/overflow: 35 active (1 stalled), completed excluded, 32 rows + overflow.
	var cap_data := _cap_payload(false)
	var cap_state: Dictionary = panel.refresh(cap_data[0], cap_data[1])
	cap_ok = _check(int(cap_state.get("active", 0)) == 35, "cap.active") and cap_ok
	cap_ok = _check(int(cap_state.get("stalled", 0)) == 1, "cap.stalled") and cap_ok
	cap_ok = _check(int(cap_state.get("shown", 0)) == 32, "cap.shown") and cap_ok
	cap_ok = _check(int(cap_state.get("overflow", 0)) == 3, "cap.overflow") and cap_ok
	cap_ok = _check(panel.visible_count() == 32 and panel.rows().size() == 32, "cap.rows") and cap_ok
	cap_ok = _check(panel.overflow_text() == "+3 more", "cap.overflow_text") and cap_ok
	cap_ok = _check(panel.phases_text().contains("Survey: 35"), "cap.phase_total") and cap_ok
	var cap_ids := _row_ids(panel)
	cap_ok = _check(
		cap_ids.size() == 32 and int(cap_ids[0]) == 35 and int(cap_ids[1]) == 1
			and int(cap_ids[31]) == 31 and not cap_ids.has(34) and not cap_ids.has(36),
		"cap.order"
	) and cap_ok
	var cap_reversed := _cap_payload(true)
	panel.refresh(cap_reversed[0], cap_reversed[1])
	cap_ok = _check(_row_ids(panel) == cap_ids, "cap.input_order_independent") and cap_ok
	rows_ok = _check(panel.focus_last() and panel.focused_index() == 31, "cap.last_focus") and rows_ok
	rows_ok = _check(panel.focus_neighbors_ok(), "cap.focus_neighbors") and rows_ok

	# Filter before the cap: filtered counts, phase counts, and overflow are
	# accurate while preserving order and input-order independence.
	panel.refresh(cap_data[0], cap_data[1])
	filter_count_ok = _filter_check(
		panel.filter_mode() == "all"
			and panel.filter_text().contains("All")
			and panel.filter_text().contains("(35)")
			and int(panel.state().get("matched", -1)) == 35
			and int(panel.state().get("shown", -1)) == 32
			and int(panel.state().get("overflow", -1)) == 3
			and panel.overflow_text() == "+3 more"
			and panel.phases_text().contains("Survey: 35"),
		"cap_all_count"
	) and filter_count_ok
	panel.focus_filter()
	var cap_to_active: bool = panel.handle_pad("ui_right")
	var cap_active_state: Dictionary = panel.state()
	var cap_active_ids := _row_ids(panel)
	filter_count_ok = _filter_check(
		cap_to_active
			and panel.filter_mode() == "active"
			and int(cap_active_state.get("active", -1)) == 35
			and int(cap_active_state.get("stalled", -1)) == 1
			and int(cap_active_state.get("total", -1)) == 35
			and int(cap_active_state.get("matched", -1)) == 34
			and int(cap_active_state.get("matched_active", -1)) == 34
			and int(cap_active_state.get("matched_stalled", -1)) == 0
			and int(cap_active_state.get("shown", -1)) == 32
			and int(cap_active_state.get("overflow", -1)) == 2
			and panel.visible_count() == 32
			and cap_active_ids.size() == 32
			and int(cap_active_ids[0]) == 1
			and int(cap_active_ids[31]) == 32
			and not cap_active_ids.has(35)
			and panel.overflow_text() == "+2 more"
			and panel.phases_text().contains("Survey: 34")
			and not panel.phases_text().contains("Survey: 35")
			and panel.filter_text().contains("Active")
			and panel.filter_text().contains("(34)")
			and panel.row_text(0).contains("#1")
			and panel.row_text(0).contains("Cottage")
			and panel.row_text(0).contains("In progress"),
		"cap_active_filter_before_cap_counts"
	) and filter_count_ok
	panel.refresh(cap_reversed[0], cap_reversed[1])
	filter_count_ok = _filter_check(
		panel.filter_mode() == "active"
			and _row_ids(panel) == cap_active_ids
			and panel.overflow_text() == "+2 more"
			and panel.phases_text().contains("Survey: 34"),
		"cap_active_order_independent"
	) and filter_count_ok
	panel.focus_filter()
	var cap_to_stalled: bool = panel.handle_accept()
	var cap_stalled_state: Dictionary = panel.state()
	filter_count_ok = _filter_check(
		cap_to_stalled
			and panel.filter_mode() == "stalled"
			and int(cap_stalled_state.get("active", -1)) == 35
			and int(cap_stalled_state.get("stalled", -1)) == 1
			and int(cap_stalled_state.get("matched", -1)) == 1
			and int(cap_stalled_state.get("matched_active", -1)) == 0
			and int(cap_stalled_state.get("matched_stalled", -1)) == 1
			and int(cap_stalled_state.get("shown", -1)) == 1
			and int(cap_stalled_state.get("overflow", -1)) == 0
			and _row_ids(panel) == [35]
			and panel.visible_count() == 1
			and panel.overflow_text() == ""
			and panel.phases_text().contains("Survey: 1")
			and panel.filter_text().contains("Stalled")
			and panel.filter_text().contains("(1)")
			and panel.row_text(0).contains("#35")
			and panel.row_text(0).contains("Stalled: Trade crew"),
		"cap_stalled_counts"
	) and filter_count_ok
	var cap_wrap_all: bool = panel.handle_pad("ui_right")
	filter_count_ok = _filter_check(
		cap_wrap_all
			and panel.filter_mode() == "all"
			and _row_ids(panel) == cap_ids
			and panel.overflow_text() == "+3 more"
			and panel.phases_text().contains("Survey: 35")
			and panel.filter_text().contains("All")
			and panel.filter_text().contains("(35)")
			and panel.get_child_count() == children_during_filter,
		"cap_wrap_all_restores"
	) and filter_count_ok

	# Callback and pad/keyboard activation emit the exact row placement id.
	panel.refresh(base[0], base[1])
	_jump_calls.clear()
	rows_ok = _check(panel.focus_first() and panel.focused_index() == 0, "panel.focus_first") and rows_ok
	rows_ok = _check(panel.handle_pad("ui_down") and panel.focused_index() == 1, "panel.pad_down") and rows_ok
	rows_ok = _check(panel.handle_pad("ui_up") and panel.focused_index() == 0, "panel.pad_up") and rows_ok
	rows_ok = _check(panel.handle_pad("ui_accept") and _jump_calls == [5], "panel.pad_accept_cb") and rows_ok
	(panel.rows()[2] as Button).pressed.emit()
	rows_ok = _check(panel.focused_index() == 2 and _jump_calls == [5, 2], "panel.click_cb") and rows_ok
	rows_ok = _check(panel.handle_accept() and _jump_calls == [5, 2, 2], "panel.handle_accept_cb") and rows_ok
	rows_ok = _check(panel.focus_style_present(), "panel.focus_style") and rows_ok
	rows_ok = _check(panel.focus_neighbors_ok(), "panel.focus_neighbors") and rows_ok

	# 2. EN/DE copy, pseudo-expanded a11y bounds, and live announcements.
	var de_base := _base_payload()
	panel.refresh(base[0], base[1])
	var en_title := panel.title_text()
	var en_summary := panel.summary_text()
	var en_row := panel.row_text(0)
	var en_filter_all := panel.filter_text()
	panel.select_filter("active")
	var en_filter_active := panel.filter_text()
	panel.select_filter("all")
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(de_base[0], de_base[1])
	i18n_ok = _check(panel.title_text() == "Bauwarteschlange", "i18n.de_title") and i18n_ok
	i18n_ok = _check(
		panel.summary_text().contains("4 aktiv") and panel.summary_text().contains("2 stockend"),
		"i18n.de_summary"
	) and i18n_ok
	var de_row := panel.row_text(0)
	i18n_ok = _check(
		de_row.contains("Fundament") and de_row.contains("Maurer 2/3")
			and de_row.contains("25% · ETA —")
			and de_row.contains("Stockt: Staatskasse")
			and not de_row.contains("!base.ui."),
		"i18n.de_row"
	) and i18n_ok
	var de_eta_row := panel.row_text(2)
	eta_ok = _eta_check(
		de_eta_row.contains("50% · ETA 1 Min. 5 Sek.")
			and panel.format_eta_duration(65.0) == "1 Min. 5 Sek."
			and "1 Min. 5 Sek." != en_duration_minutes
			and de_eta_row != row2,
		"i18n_de_compact_eta"
	) and eta_ok
	i18n_ok = _check(
		panel.title_text() != en_title and panel.summary_text() != en_summary
			and de_row != en_row,
		"i18n.de_differs"
	) and i18n_ok
	var de_filter_all := panel.filter_text()
	filter_i18n_ok = _filter_check(
		de_filter_all.contains("Alle")
			and de_filter_all.contains("(4)")
			and de_filter_all != en_filter_all
			and panel.filter_a11y_name() != ""
			and panel.filter_a11y_name().length() <= A11Y_NAME_LIMIT
			and panel.filter_a11y_description().contains("Statusfilter")
			and panel.filter_a11y_description().length() <= A11Y_DESCRIPTION_LIMIT,
		"i18n_de_all"
	) and filter_i18n_ok
	panel.focus_filter()
	filter_i18n_ok = _filter_check(
		panel.handle_pad("ui_right")
			and panel.filter_mode() == "active"
			and panel.filter_text().contains("Aktiv")
			and panel.filter_text().contains("(2)")
			and panel.filter_text() != en_filter_active
			and _row_ids(panel) == [2, 4]
			and panel.row_text(0) == de_eta_row
			and not panel.row_text(0).contains("!base.ui.")
			and panel.last_announcement().contains("Aktiv")
			and panel.last_announcement().contains("2"),
		"i18n_de_active"
	) and filter_i18n_ok
	filter_i18n_ok = _filter_check(
		panel.handle_pad("ui_right")
			and panel.filter_mode() == "stalled"
			and panel.filter_text().contains("Stockend")
			and panel.filter_text().contains("(2)")
			and _row_ids(panel) == [5, 7]
			and panel.row_text(0) == de_row
			and not panel.row_text(0).contains("!base.ui."),
		"i18n_de_stalled"
	) and filter_i18n_ok
	filter_i18n_ok = _filter_check(
		panel.handle_pad("ui_right")
			and panel.filter_mode() == "all"
			and panel.filter_text() == de_filter_all
			and _row_ids(panel) == [5, 7, 2, 4]
			and panel.row_text(0) == de_row
			and panel.row_text(2) == de_eta_row,
		"i18n_de_wrap_all"
	) and filter_i18n_ok
	var de_only_active := _active_only_payload()
	panel.refresh(de_only_active[0], de_only_active[1])
	panel.focus_filter()
	panel.handle_pad("ui_right")
	panel.handle_pad("ui_right")
	filter_i18n_ok = _filter_check(
		panel.filter_mode() == "stalled"
			and panel.visible_count() == 0
			and panel.reason_text().contains("Keine Baustellen passen zu diesem Filter")
			and panel.filter_text().contains("Stockend")
			and panel.filter_text().contains("(0)")
			and panel.last_announcement().contains("keine passenden Baustellen")
			and not panel.last_announcement().contains("!base.ui.")
			and panel.select_filter("all")
			and panel.filter_mode() == "all",
		"i18n_de_no_match"
	) and filter_i18n_ok
	var de_keys_ok := true
	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	for key in I18N_KEYS:
		var raw_en: String = str(en_table.raw(key, "en"))
		var raw_de: String = str(de_table.raw(key, "de"))
		de_keys_ok = _check(
			not raw_en.is_empty() and not raw_de.is_empty()
				and not raw_en.begins_with("!") and not raw_de.begins_with("!"),
			"i18n.key_%s" % key
		) and de_keys_ok
	i18n_ok = de_keys_ok and i18n_ok
	i18n.set_locale("en")
	var pseudo_table: Dictionary = {}
	for key in I18N_KEYS:
		pseudo_table[key] = _pseudo_text(str(en_table.raw(key, "en")))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(de_base[0], de_base[1])
	var snapshot: Dictionary = panel.a11y_snapshot()
	var title_snapshot: Dictionary = snapshot.get("title", {})
	var summary_snapshot: Dictionary = snapshot.get("summary", {})
	var filter_snapshot: Dictionary = snapshot.get("filter", {})
	var live_snapshot: Dictionary = snapshot.get("live", {})
	i18n_ok = _check(
		str(title_snapshot.get("name", "")).length() <= A11Y_NAME_LIMIT
			and str(title_snapshot.get("description", "")).length() <= A11Y_DESCRIPTION_LIMIT
			and str(summary_snapshot.get("name", "")).length() <= A11Y_NAME_LIMIT
			and str(summary_snapshot.get("description", "")).length() <= A11Y_DESCRIPTION_LIMIT
			and not str(filter_snapshot.get("name", "")).is_empty()
			and str(filter_snapshot.get("name", "")).length() <= A11Y_NAME_LIMIT
			and str(filter_snapshot.get("description", "")).length() <= A11Y_DESCRIPTION_LIMIT
			and not str(filter_snapshot.get("name", "")).contains("!base.ui.")
			and str(live_snapshot.get("name", "")).length() <= A11Y_NAME_LIMIT
			and str(live_snapshot.get("description", "")).length() <= A11Y_NAME_LIMIT
			and int(snapshot.get("live_level", 0)) == 1,
		"i18n.pseudo_chrome_bounds"
	) and i18n_ok
	var pseudo_rows: Dictionary = snapshot.get("rows", {})
	for row_key in pseudo_rows.keys():
		var entry: Dictionary = pseudo_rows[row_key]
		i18n_ok = _check(
			str(entry.get("name", "")).length() <= A11Y_NAME_LIMIT
				and str(entry.get("description", "")).length() <= A11Y_DESCRIPTION_LIMIT
				and not str(entry.get("name", "")).contains("!base.ui."),
			"i18n.pseudo_row_%s" % row_key
		) and i18n_ok
	var pseudo_live_before := panel.announce_count()
	panel.focus_first()
	panel.handle_pad("ui_accept")
	panel.announce_jump(panel.row_id(0), true)
	i18n_ok = _check(
		panel.announce_count() == pseudo_live_before + 1
			and panel.last_announcement().contains("Fócúsíng")
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.live_region().accessibility_live == 1,
		"i18n.pseudo_jump_live"
	) and i18n_ok
	# Stale reflected callback announcement is polite and bounded.
	panel.announce_jump(999999, false)
	i18n_ok = _check(
		panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.last_announcement() != "",
		"i18n.pseudo_refusal_live"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(base[0], base[1])
	panel.queue_free()
	await get_tree().process_frame

	# 3. Real bridge ETA projection: fresh core fixture verifies eta_s is
	# derived on the bridge payload, omitted for no-crew/stalled/complete
	# sites, deterministic across reads, and read-only for checksums.
	eta_ok = _run_bridge_eta_checks() and eta_ok

	# 4. Real world scene: empty city, real in-progress/stalled/completed sites,
	# deterministic rows, camera jumps, keyboard/pad, photo hide/restore, and
	# unchanged checksums.
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	MenuSettings.apply_notification_prefs(MenuSettings.DEFAULT_NOTIFICATION_PREFS)
	_world.reset_notification_history()
	var reduced_before: bool = MenuSettings.ensure_reduced_motion_loaded()
	MenuSettings.apply_reduced_motion(false)

	var panel_node = _world.construction_queue_panel
	rows_ok = _check(panel_node != null, "world.panel") and rows_ok
	rows_ok = _check(
		_world.service_staffing_panel != null and _world.demand_panel != null
			and _world.construction_queue_panel.get_parent() == _world.service_staffing_panel.get_parent(),
		"world.dashboard_wired"
	) and rows_ok
	if panel_node == null:
		_report(rows_ok, order_ok, stalled_ok, cap_ok, jump_ok, empty_ok, photo_ok, pad_ok, readonly_ok, i18n_ok, eta_ok, filter_all_ok and filter_active_ok and filter_stalled_ok and filter_empty_ok and filter_count_ok and filter_focus_ok and filter_pad_ok and filter_i18n_ok and filter_readonly_ok)
		return

	# Empty real world: fresh bridge has no construction site.
	var open_empty: bool = _world._toggle_dashboard()
	empty_ok = _check(open_empty and _world.dashboard_panel.visible, "world.empty_open") and empty_ok
	empty_ok = _check(panel_node.is_visible_in_tree(), "world.empty_visible") and empty_ok
	empty_ok = _check(panel_node.summary_text() == "—", "world.empty_summary") and empty_ok
	empty_ok = _check(
		panel_node.reason_text().contains("No active construction sites"),
		"world.empty_reason"
	) and empty_ok
	empty_ok = _check(panel_node.visible_count() == 0, "world.empty_rows") and empty_ok
	empty_ok = _check(
		panel_node.last_announcement().contains("No active construction sites"),
		"world.empty_reveal_live"
	) and empty_ok
	var empty_filter_button := panel_node.get_node("ConstructionQueueFilter") as Button
	filter_empty_ok = _filter_check(
		panel_node.filter_mode() == "all"
			and panel_node.filter_text().contains("Status: All")
			and panel_node.filter_text().contains("(0)")
			and panel_node.focus_filter()
			and panel_node.has_filter_focus()
			and not panel_node.focus_first()
			and panel_node.cycle_filter(1),
		"world_empty_filter_focusable"
	) and filter_empty_ok
	panel_node.select_filter("all")
	if empty_filter_button != null:
		empty_filter_button.release_focus()
	_world._toggle_dashboard()
	await get_tree().process_frame

	# Real fixture: one completed site, two stalled by a zero crew pool, then
	# two clean in-progress sites placed after restoring crew (no further tick,
	# so they stay active Survey sites).
	rows_ok = _check(_world._refresh_starter_order(), "world.starter_order") and rows_ok
	var completed_id := _place_starter("base:cottage", 169.0, 125.0)
	rows_ok = _check(completed_id >= 0, "world.place_completed") and rows_ok
	if completed_id < 0:
		_report(rows_ok, order_ok, stalled_ok, cap_ok, jump_ok, empty_ok, photo_ok, pad_ok, readonly_ok, i18n_ok, eta_ok, filter_all_ok and filter_active_ok and filter_stalled_ok and filter_empty_ok and filter_count_ok and filter_focus_ok and filter_pad_ok and filter_i18n_ok and filter_readonly_ok)
		return
	_world.core.construction_add_materials(1_000_000)
	rows_ok = _check(_complete_core([completed_id]), "world.complete_fixture") and rows_ok
	var stalled_a := _place_starter("base:workshop", 155.0, 125.0)
	var stalled_b := _place_starter("base:cottage", 183.0, 153.0)
	rows_ok = _check(stalled_a > 0 and stalled_b > 0, "world.place_stalled") and rows_ok
	_world.core.construction_set_crew(0)
	_world._advance_construction(0.001, true)
	_world.core.construction_set_crew(4)
	_world.core.construction_set_trades(SEED)
	var active_id := _place_starter("base:cottage", 181.0, 139.0)
	var active_b := _place_starter("base:workshop", 201.0, 139.0)
	rows_ok = _check(active_id > 0 and active_b > 0, "world.place_active") and rows_ok
	if active_id <= 0 or active_b <= 0:
		_report(rows_ok, order_ok, stalled_ok, cap_ok, jump_ok, empty_ok, photo_ok, pad_ok, readonly_ok, i18n_ok, eta_ok, filter_all_ok and filter_active_ok and filter_stalled_ok and filter_empty_ok and filter_count_ok and filter_focus_ok and filter_pad_ok and filter_i18n_ok and filter_readonly_ok)
		return
	var sites_now: Array = _world.core.construction_sites().get("sites", [])
	var active_complete := true
	var active_stall := ""
	var active_b_stall := ""
	var stalled_a_reason := ""
	var stalled_b_reason := ""
	var stalled_a_complete := true
	var stalled_b_complete := true
	for raw_site in sites_now:
		if not (raw_site is Dictionary):
			continue
		var site: Dictionary = raw_site
		var id := int(site.get("id", -1))
		if id == completed_id:
			active_complete = bool(site.get("complete", false))
		elif id == active_id:
			active_stall = str(site.get("stall_reason", ""))
		elif id == active_b:
			active_b_stall = str(site.get("stall_reason", ""))
		elif id == stalled_a:
			stalled_a_reason = str(site.get("stall_reason", ""))
			stalled_a_complete = bool(site.get("complete", false))
		elif id == stalled_b:
			stalled_b_reason = str(site.get("stall_reason", ""))
			stalled_b_complete = bool(site.get("complete", false))
	rows_ok = _check(active_complete, "world.fixture_completed") and rows_ok
	stalled_ok = _check(
		active_stall == "" and active_b_stall == "" and active_complete
			and not stalled_a_complete and not stalled_b_complete
			and stalled_a_reason == "crew" and stalled_b_reason == "crew",
		"world.fixture_stalled_state"
	) and stalled_ok

	# Selection and pause baseline: jumps must leave both unchanged.
	_world._select_placement(completed_id, false)
	var baseline := _checksums(_world.core)
	var selected_baseline: int = _world.selected_id
	var paused_baseline: bool = _world.time_paused
	var rate_baseline: int = _world.time_rate

	_key(_world, KEY_F1)
	rows_ok = _check(_world.dashboard_visible and panel_node.is_visible_in_tree(), "world.open") and rows_ok
	rows_ok = _check(int(panel_node.state().get("active", -1)) == 4, "world.active_count") and rows_ok
	stalled_ok = _check(int(panel_node.state().get("stalled", -1)) == 2, "world.stalled_count") and stalled_ok
	rows_ok = _check(
		panel_node.summary_text().contains("4 active")
			and panel_node.summary_text().contains("2 stalled"),
		"world.summary"
	) and rows_ok
	rows_ok = _check(panel_node.phases_text().contains("Survey: 4"), "world.phases") and rows_ok
	var expected_order := [stalled_a, stalled_b, active_id, active_b]
	order_ok = _check(_row_ids(panel_node) == expected_order, "world.order") and order_ok
	stalled_ok = _check(
		panel_node.row_text(0).contains("Stalled: Trade crew")
			and panel_node.row_text(1).contains("Stalled: Trade crew")
			and panel_node.row_text(2).contains("In progress")
			and not _row_ids(panel_node).has(completed_id),
		"world.stalled_rows"
	) and stalled_ok
	rows_ok = _check(
		panel_node.row_text(2).contains("Cottage")
			and panel_node.row_text(0).contains("Workshop")
			and panel_node.row_text(3).contains("Workshop")
			and panel_node.row_text(2).contains("Survey")
			and panel_node.row_text(2).contains("Laborer")
			and panel_node.row_text(2).contains("%"),
		"world.row_fields"
	) and rows_ok
	rows_ok = _check(
		panel_node.overflow_text() == "" and panel_node.visible_count() == 4
			and not _row_ids(panel_node).has(completed_id)
			and not panel_node.row_text(0).contains("!base.ui."),
		"world.no_overflow_no_missing"
	) and rows_ok
	var stable_text := JSON.stringify(panel_node.state())
	for _refresh in 3:
		_key(_world, KEY_F1)
		_key(_world, KEY_F1)
	order_ok = _check(
		JSON.stringify(panel_node.state()) == stable_text
			and _row_ids(panel_node) == expected_order,
		"world.refresh_order_stable"
	) and order_ok
	rows_ok = _check(_world.dashboard_visible, "world.reopened") and rows_ok

	# Status filter on the real world fixture: All default, keyboard
	# Left/Right, Enter/Space/A wrap, pad focus chain, live announcements, and
	# read-only checksums/view state.
	var world_filter_announce: int = panel_node.announce_count()
	filter_all_ok = _filter_check(
		panel_node.filter_mode() == "all"
			and panel_node.filter_text().contains("Status: All")
			and panel_node.filter_text().contains("(4)")
			and panel_node.focus_filter()
			and panel_node.has_filter_focus(),
		"world_all_default_focus"
	) and filter_all_ok
	_key(_world, KEY_RIGHT)
	filter_active_ok = _filter_check(
		panel_node.filter_mode() == "active"
			and _row_ids(panel_node) == [active_id, active_b]
			and panel_node.filter_text().contains("Active")
			and panel_node.filter_text().contains("(2)")
			and int(panel_node.state().get("matched", -1)) == 2
			and int(panel_node.state().get("matched_active", -1)) == 2
			and int(panel_node.state().get("matched_stalled", -1)) == 0
			and int(panel_node.state().get("active", -1)) == 4
			and int(panel_node.state().get("stalled", -1)) == 2
			and panel_node.phases_text().contains("Survey: 2")
			and not panel_node.phases_text().contains("Survey: 4")
			and panel_node.visible_count() == 2
			and panel_node.row_text(0).contains("#%d" % active_id)
			and panel_node.row_text(0).contains("Cottage")
			and panel_node.row_text(0).contains("Survey")
			and panel_node.row_text(0).contains("In progress")
			and panel_node.row_text(1).contains("#%d" % active_b)
			and panel_node.row_text(1).contains("Workshop")
			and panel_node.has_filter_focus()
			and panel_node.announce_count() == world_filter_announce + 1
			and panel_node.last_announcement().contains("Active")
			and panel_node.last_announcement().contains("2")
			and panel_node.live_region().accessibility_live == 1,
		"world_active_key_right"
	) and filter_active_ok
	world_filter_announce = panel_node.announce_count()
	_key(_world, KEY_ENTER)
	filter_stalled_ok = _filter_check(
		panel_node.filter_mode() == "stalled"
			and _row_ids(panel_node) == [stalled_a, stalled_b]
			and panel_node.filter_text().contains("Stalled")
			and panel_node.filter_text().contains("(2)")
			and int(panel_node.state().get("matched_stalled", -1)) == 2
			and int(panel_node.state().get("matched_active", -1)) == 0
			and panel_node.row_text(0).contains("#%d" % stalled_a)
			and panel_node.row_text(0).contains("Stalled: Trade crew")
			and panel_node.row_text(1).contains("#%d" % stalled_b)
			and panel_node.row_text(1).contains("Stalled: Trade crew")
			and panel_node.announce_count() == world_filter_announce + 1
			and panel_node.last_announcement().contains("Stalled")
			and panel_node.last_announcement().contains("2"),
		"world_stalled_key_enter"
	) and filter_stalled_ok
	world_filter_announce = panel_node.announce_count()
	_key(_world, KEY_SPACE)
	filter_all_ok = _filter_check(
		panel_node.filter_mode() == "all"
			and _row_ids(panel_node) == expected_order
			and panel_node.filter_text() == "Status: All (4)"
			and panel_node.phases_text().contains("Survey: 4")
			and panel_node.has_filter_focus()
			and panel_node.announce_count() == world_filter_announce + 1
			and panel_node.last_announcement().contains("All")
			and panel_node.last_announcement().contains("4"),
		"world_space_wrap_all"
	) and filter_all_ok
	var jump_before_filter_pad: Dictionary = _world.last_construction_queue_jump()
	filter_pad_ok = _filter_check(
		panel_node.focus_filter()
			and panel_node.has_filter_focus(),
		"world_pad_filter_focus"
	) and filter_pad_ok
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	filter_pad_ok = _filter_check(
		panel_node.filter_mode() == "active"
			and _row_ids(panel_node) == [active_id, active_b]
			and panel_node.has_filter_focus(),
		"world_pad_right_active"
	) and filter_pad_ok
	_pad(_world, JOY_BUTTON_A)
	filter_pad_ok = _filter_check(
		panel_node.filter_mode() == "stalled"
			and _row_ids(panel_node) == [stalled_a, stalled_b]
			and panel_node.has_filter_focus()
			and _world.last_construction_queue_jump() == jump_before_filter_pad
			and _world.selected_id == selected_baseline
			and _world.time_paused == paused_baseline,
		"world_pad_a_cycles_not_jump"
	) and filter_pad_ok
	_pad(_world, JOY_BUTTON_DPAD_LEFT)
	filter_pad_ok = _filter_check(
		panel_node.filter_mode() == "active"
			and _row_ids(panel_node) == [active_id, active_b]
			and panel_node.has_filter_focus(),
		"world_pad_left_active"
	) and filter_pad_ok
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	filter_focus_ok = _filter_check(
		panel_node.has_sort_focus()
			and not panel_node.has_filter_focus()
			and not panel_node.has_row_focus()
			and panel_node.focused_index() == -1,
		"world_pad_down_filter_to_sort"
	) and filter_focus_ok
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	filter_focus_ok = _filter_check(
		panel_node.has_row_focus()
			and panel_node.focused_index() == 0
			and not panel_node.has_sort_focus()
			and not panel_node.has_filter_focus(),
		"world_pad_down_enters_rows"
	) and filter_focus_ok
	panel_node.focus_filter()
	_pad(_world, JOY_BUTTON_DPAD_UP)
	filter_focus_ok = _filter_check(
		panel_node.has_row_focus()
			and panel_node.focused_index() == 1,
		"world_pad_up_filter_to_last_row"
	) and filter_focus_ok
	panel_node.focus_filter()
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	_pad(_world, JOY_BUTTON_DPAD_RIGHT)
	filter_pad_ok = _filter_check(
		panel_node.filter_mode() == "all"
			and _row_ids(panel_node) == expected_order
			and panel_node.filter_text() == "Status: All (4)",
		"world_pad_wrap_all"
	) and filter_pad_ok
	filter_readonly_ok = _filter_check(
		_checksums(_world.core) == baseline
			and _world.selected_id == selected_baseline
			and _world.time_paused == paused_baseline
			and _world.time_rate == rate_baseline,
		"world_filter_readonly"
	) and filter_readonly_ok

	# Reduced-motion keyboard jump: Enter on the active row lands camera exactly
	# on its anchor; selection, pause, and rate stay untouched.
	MenuSettings.apply_reduced_motion(true)
	panel_node.focus_filter()
	var reduced_camera_before: Vector3 = _world.mayor_camera.target
	var reduced_filter_live: int = panel_node.announce_count()
	_key(_world, KEY_RIGHT)
	filter_pad_ok = _filter_check(
		panel_node.filter_mode() == "active"
			and panel_node.has_filter_focus()
			and _world.mayor_camera.target.distance_to(reduced_camera_before) <= 0.001
			and panel_node.announce_count() == reduced_filter_live + 1
			and panel_node.last_announcement().length() <= A11Y_NAME_LIMIT
			and _world.selected_id == selected_baseline
			and _world.time_paused == paused_baseline,
		"world_reduced_motion_filter_instant"
	) and filter_pad_ok
	_key(_world, KEY_RIGHT)
	_key(_world, KEY_RIGHT)
	filter_pad_ok = _filter_check(
		panel_node.filter_mode() == "all" and _row_ids(panel_node) == expected_order,
		"world_reduced_filter_reset_all"
	) and filter_pad_ok
	rows_ok = _check(panel_node.focus_first() and panel_node.focused_index() == 0, "world.focus_row0") and rows_ok
	_key(_world, KEY_DOWN)
	rows_ok = _check(panel_node.focused_index() == 1, "world.key_down") and rows_ok
	_key(_world, KEY_DOWN)
	rows_ok = _check(panel_node.focused_index() == 2, "world.key_down_active") and rows_ok
	_key(_world, KEY_UP)
	rows_ok = _check(panel_node.focused_index() == 1, "world.key_up") and rows_ok
	panel_node.focus_index(2)
	var live_before: int = panel_node.announce_count()
	_key(_world, KEY_ENTER)
	var jump1: Dictionary = _world.last_construction_queue_jump()
	var active_center := _placement_center(active_id)
	jump_ok = _check(
		bool(jump1.get("ok", false))
			and int(jump1.get("placement_id", -1)) == active_id
			and bool(jump1.get("instant", false))
			and _camera_at(_world.mayor_camera.target, active_center),
		"jump.enter_reduced"
	) and jump_ok
	jump_ok = _check(
		_world.selected_id == selected_baseline
			and bool(_world.selection_box.visible)
			and _world.time_paused == paused_baseline
			and _world.time_rate == rate_baseline
			and panel_node.has_row_focus()
			and panel_node.announce_count() == live_before + 1
			and panel_node.last_announcement().contains("Focusing")
			and panel_node.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel_node.live_region().accessibility_live == 1,
		"jump.leaves_selection_pause_focus_live"
	) and jump_ok
	# Space also jumps, on the next stalled row.
	panel_node.focus_index(0)
	_key(_world, KEY_SPACE)
	var jump2: Dictionary = _world.last_construction_queue_jump()
	jump_ok = _check(
		bool(jump2.get("ok", false))
			and int(jump2.get("placement_id", -1)) == stalled_a
			and _camera_at(_world.mayor_camera.target, _placement_center(stalled_a))
			and _world.selected_id == selected_baseline
			and _world.time_paused == paused_baseline,
		"jump.space_reduced"
	) and jump_ok
	# Stale id refusal: no camera, selection, or live lie.
	var camera_before: Vector3 = _world.mayor_camera.target
	jump_ok = _check(
		not _world._on_construction_queue_jump_requested(999999)
			and not bool(_world.last_construction_queue_jump().get("ok", true))
			and _world.mayor_camera.target.distance_to(camera_before) <= 0.001
			and _world.selected_id == selected_baseline
			and panel_node.last_announcement().contains("unavailable"),
		"jump.stale_refused"
	) and jump_ok
	MenuSettings.apply_reduced_motion(false)

	# Pad: D-pad moves focus, A jumps the focused row, B closes the dashboard.
	pad_ok = _check(panel_node.focus_first() and panel_node.focused_index() == 0, "pad.focus_first") and pad_ok
	_pad(_world, JOY_BUTTON_DPAD_DOWN)
	pad_ok = _check(panel_node.focused_index() == 1, "pad.down") and pad_ok
	_pad(_world, JOY_BUTTON_DPAD_UP)
	pad_ok = _check(panel_node.focused_index() == 0, "pad.up") and pad_ok
	_pad(_world, JOY_BUTTON_A)
	var jump3: Dictionary = _world.last_construction_queue_jump()
	pad_ok = _check(
		bool(jump3.get("ok", false))
			and int(jump3.get("placement_id", -1)) == stalled_a
			and _world.selected_id == selected_baseline
			and panel_node.focused_index() == 0,
		"pad.a_jump"
	) and pad_ok
	_pad(_world, JOY_BUTTON_B)
	pad_ok = _check(
		not _world.dashboard_visible and not _world.dashboard_panel.visible
			and _world.get_viewport().gui_get_focus_owner() == _world._build_pad,
		"pad.b_close"
	) and pad_ok
	# Esc closes the dashboard unchanged from a focused queue row.
	_key(_world, KEY_F1)
	panel_node.focus_first()
	_key(_world, KEY_ESCAPE)
	pad_ok = _check(not _world.dashboard_visible, "key.esc_close") and pad_ok

	# Photo mode hides the dashboard section and refuses queue jumps.
	_key(_world, KEY_F1)
	panel_node.focus_first()
	var camera_photo_before: Vector3 = _world.mayor_camera.target
	var entered_photo: bool = _world._enter_photo_mode()
	photo_ok = _check(
		entered_photo and not _world.dashboard_panel.is_visible_in_tree()
			and not panel_node.is_visible_in_tree(),
		"photo.hides"
	) and photo_ok
	var photo_filter_mode: String = panel_node.filter_mode()
	photo_ok = _check(
		photo_filter_mode == "all"
			and not panel_node.cycle_filter(1)
			and not panel_node.select_filter("stalled")
			and not panel_node.focus_filter()
			and panel_node.filter_mode() == photo_filter_mode,
		"photo.filter_refused"
	) and photo_ok
	photo_ok = _check(
		not _world._on_construction_queue_jump_requested(active_id)
			and not bool(_world.last_construction_queue_jump().get("ok", true))
			and _world.mayor_camera.target.distance_to(camera_photo_before) <= 0.001
			and _world.selected_id == selected_baseline,
		"photo.refuses_jump"
	) and photo_ok
	photo_ok = _check(_world._exit_photo_mode(), "photo.exits") and photo_ok
	photo_ok = _check(
		panel_node.is_visible_in_tree() and _world.dashboard_visible
			and _world.dashboard_panel.is_visible_in_tree()
			and panel_node.filter_mode() == photo_filter_mode,
		"photo.restores"
	) and photo_ok
	_world._toggle_dashboard()

	# Deterministic standalone callback capture was already verified above; also
	# prove no queue query or dashboard rebuild wrote any store.
	for _repeat in 2:
		_world._update_dashboard()
		_world.core.construction_sites()
		_world.core.world_placements()
	readonly_ok = _check(
		_checksums(_world.core) == baseline
			and _world.selected_id == selected_baseline
			and _world.time_paused == paused_baseline
			and _world.time_rate == rate_baseline,
		"readonly.checksums_and_view_state"
	) and readonly_ok
	filter_readonly_ok = _filter_check(
		_checksums(_world.core) == baseline
			and _world.selected_id == selected_baseline
			and _world.time_paused == paused_baseline
			and _world.time_rate == rate_baseline
			and panel_node.filter_mode() == "all",
		"final_readonly_filter_all"
	) and filter_readonly_ok

	MenuSettings.apply_reduced_motion(reduced_before)
	_report(rows_ok, order_ok, stalled_ok, cap_ok, jump_ok, empty_ok, photo_ok, pad_ok, readonly_ok, i18n_ok, eta_ok, filter_all_ok and filter_active_ok and filter_stalled_ok and filter_empty_ok and filter_count_ok and filter_focus_ok and filter_pad_ok and filter_i18n_ok and filter_readonly_ok)


func _run_bridge_eta_checks() -> bool:
	var ok := true
	var core = TownsmithCore.new()
	var starter: Dictionary = core.starter_blueprint(SEED, "base:cottage")
	var path := str(starter.get("path", "")) if bool(starter.get("ok", false)) else ""
	ok = _eta_check(path != "", "bridge_blueprint") and ok
	if path == "":
		return false
	ok = _eta_check(bool(core.economy_borrow(SEED, 250000.0).get("ok", false)), "bridge_funds") and ok
	ok = _eta_check(core.construction_add_materials(1_000_000), "bridge_materials") and ok
	var spot := _find_spot_for(core, path, 169.0, 125.0)
	var placed: Dictionary = core.world_place_blueprint(SEED, path, spot.x, spot.y, 0)
	ok = _eta_check(bool(placed.get("ok", false)), "bridge_place") and ok
	if not bool(placed.get("ok", false)):
		return false
	ok = _eta_check(bool(core.construction_set_trades(SEED).get("ok", false)), "bridge_trades") and ok
	ok = _eta_check(core.construction_set_crew(4), "bridge_crew") and ok
	var world_before := str(core.world_placement_checksum())

	var pre_sites: Array = core.construction_sites().get("sites", [])
	var pre_site: Dictionary = pre_sites[0] if not pre_sites.is_empty() else {}
	ok = _eta_check(
		not pre_site.is_empty() and not pre_site.has("eta_s")
			and int(pre_site.get("crew_assigned", -1)) == 0,
		"bridge_no_crew_no_eta"
	) and ok

	var active: Dictionary = {}
	for _step in 80:
		core.construction_tick(0.25)
		var sites: Array = core.construction_sites().get("sites", [])
		if sites.is_empty():
			break
		var site: Dictionary = sites[0]
		if bool(site.get("complete", false)):
			break
		var required := int(site.get("crew_required", 0))
		if str(site.get("stall_reason", "")) == "" and required > 0 \
				and int(site.get("crew_assigned", 0)) >= required:
			active = site
			break
	ok = _eta_check(not active.is_empty(), "bridge_active_estimate") and ok
	var eta_before = _number_or_null(active.get("eta_s", null))
	ok = _eta_check(
		eta_before != null and float(eta_before) > 0.0
			and float(eta_before) <= float(active.get("total_s", 0.0)) + 0.01,
		"bridge_eta_value"
	) and ok
	if eta_before == null:
		return false

	var checksum_before := str(core.construction_checksum())
	var repeat_a: Array = core.construction_sites().get("sites", [])
	var repeat_b: Array = core.construction_sites().get("sites", [])
	var repeat_eta_a = _number_or_null(
		(repeat_a[0] as Dictionary).get("eta_s", null) if not repeat_a.is_empty() else null
	)
	var repeat_eta_b = _number_or_null(
		(repeat_b[0] as Dictionary).get("eta_s", null) if not repeat_b.is_empty() else null
	)
	ok = _eta_check(
		repeat_eta_a != null and repeat_eta_b != null
			and is_equal_approx(float(repeat_eta_a), float(eta_before))
			and is_equal_approx(float(repeat_eta_b), float(eta_before))
			and str(core.construction_checksum()) == checksum_before
			and str(core.world_placement_checksum()) == world_before,
		"bridge_eta_readonly_repeat"
	) and ok

	core.construction_tick(0.1)
	var after_sites: Array = core.construction_sites().get("sites", [])
	var after_site: Dictionary = after_sites[0] if not after_sites.is_empty() else {}
	var eta_after = _number_or_null(after_site.get("eta_s", null))
	ok = _eta_check(
		eta_after != null and float(eta_after) < float(eta_before),
		"bridge_eta_decreases"
	) and ok

	core.construction_set_crew(0)
	core.construction_tick(0.1)
	var stalled_sites: Array = core.construction_sites().get("sites", [])
	var stalled_site: Dictionary = stalled_sites[0] if not stalled_sites.is_empty() else {}
	ok = _eta_check(
		not stalled_site.is_empty()
			and str(stalled_site.get("stall_reason", "")) != ""
			and not stalled_site.has("eta_s"),
		"bridge_stalled_no_eta"
	) and ok

	core.construction_set_crew(4)
	core.construction_set_trades(SEED)
	core.construction_add_materials(1_000_000)
	for _step in 40:
		var tick_sites: Array = core.construction_sites().get("sites", [])
		if tick_sites.is_empty() or bool((tick_sites[0] as Dictionary).get("complete", false)):
			break
		core.construction_tick(3600.0)
	var final_sites: Array = core.construction_sites().get("sites", [])
	var final_site: Dictionary = final_sites[0] if not final_sites.is_empty() else {}
	ok = _eta_check(
		not final_site.is_empty() and bool(final_site.get("complete", false))
			and not final_site.has("eta_s"),
		"bridge_complete_no_eta"
	) and ok
	return ok


func _report(
	rows_ok: bool,
	order_ok: bool,
	stalled_ok: bool,
	cap_ok: bool,
	jump_ok: bool,
	empty_ok: bool,
	photo_ok: bool,
	pad_ok: bool,
	readonly_ok: bool,
	i18n_ok: bool,
	eta_ok: bool,
	filter_ok: bool
) -> void:
	if _failures.is_empty() and rows_ok and order_ok and stalled_ok and cap_ok \
			and jump_ok and empty_ok and photo_ok and pad_ok and readonly_ok \
			and i18n_ok and eta_ok and filter_ok:
		print(
			"CONSTRUCTION_QUEUE status=ok checks=%d rows=1 order=1 stalled=1 cap=1 jump=1 empty=1 photo=1 pad=1 readonly=1 i18n=1"
			% _checks
		)
		print(
			"CONSTRUCTION_ETA status=ok checks=%d active=1 stalled=1 unknown=1 duration=1 i18n=1 readonly=1"
			% _eta_checks
		)
		print(
			"CONSTRUCTION_FILTER status=ok checks=%d all=1 active=1 stalled=1 empty=1 count=1 focus=1 pad=1 i18n=1 readonly=1"
			% _filter_checks
		)
		print("CONSTRUCTION_FILTER_SMOKE OK")
		print("CONSTRUCTION_QUEUE_SMOKE OK")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("CONSTRUCTION_QUEUE_FAIL %s" % failure)
	print("CONSTRUCTION_QUEUE status=failed checks=%d failures=%s" % [_checks, ",".join(_failures)])
	print("CONSTRUCTION_ETA status=failed checks=%d failures=%s" % [_eta_checks, ",".join(_failures)])
	print("CONSTRUCTION_FILTER status=failed checks=%d failures=%s" % [_filter_checks, ",".join(_failures)])
	print("CONSTRUCTION_QUEUE_SMOKE FAILED")
	get_tree().quit(1)


func _key(world, code: int, shift: bool = false) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
	event.shift_pressed = shift
	world._unhandled_input(event)


func _pad(world, button: int) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = true
	world._input(event)


func _place_starter(kind: String, x: float, z: float) -> int:
	var index: int = _world.starter_ids.find(kind)
	if index < 0:
		return -1
	if not _world._select_starter(index, false):
		return -1
	var spot := _find_spot(x, z)
	_world.target_x = spot.x
	_world.target_z = spot.y
	_world.rotation_deg = 0
	_world._refresh_preview(true)
	if not _world.preview_valid:
		return -1
	if not _world._place_at_target():
		return -1
	return _newest_id()


func _number_or_null(value):
	if value == null:
		return null
	var value_type := typeof(value)
	if value_type != TYPE_INT and value_type != TYPE_FLOAT:
		return null
	var number := float(value)
	if not is_finite(number):
		return null
	return number


func _find_spot_for(core, path: String, x: float, z: float) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(
					x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP
				)
				var probe: Dictionary = core.world_validate_placement(
					SEED, path, candidate.x, candidate.y, 0
				)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(x, z)


func _find_spot(x: float, z: float) -> Vector2:
	for ring in range(0, SPOT_RINGS + 1):
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if ring > 0 and absi(dx) != ring and absi(dz) != ring:
					continue
				var candidate := Vector2(
					x + float(dx) * SPOT_STEP, z + float(dz) * SPOT_STEP
				)
				var probe: Dictionary = _world.core.world_validate_placement(
					SEED, _world.blueprint_path, candidate.x, candidate.y, 0
				)
				if bool(probe.get("ok", false)):
					return candidate
	return Vector2(x, z)


func _newest_id() -> int:
	var best := -1
	var state = _world.core.world_placements()
	if typeof(state) != TYPE_DICTIONARY:
		return best
	for placement in (state as Dictionary).get("placements", []):
		if placement is Dictionary:
			best = maxi(best, int(placement.get("id", -1)))
	return best


func _complete_core(ids: Array) -> bool:
	for _call in 40:
		var sites: Array = _world.core.construction_sites().get("sites", [])
		var all_done := true
		for raw_site in sites:
			if raw_site is Dictionary and ids.has(int((raw_site as Dictionary).get("id", -1))):
				if not bool((raw_site as Dictionary).get("complete", false)):
					all_done = false
		if all_done:
			return true
		_world.core.construction_set_trades(SEED)
		_world.core.construction_tick(100000.0)
	_world.core.construction_set_trades(SEED)
	_world.core.construction_tick(100000.0)
	var final_sites: Array = _world.core.construction_sites().get("sites", [])
	for raw_site in final_sites:
		if raw_site is Dictionary and ids.has(int((raw_site as Dictionary).get("id", -1))):
			if not bool((raw_site as Dictionary).get("complete", false)):
				return false
	return true


func _placement_center(id: int) -> PackedFloat32Array:
	var state = _world.core.world_placements()
	if typeof(state) != TYPE_DICTIONARY:
		return PackedFloat32Array()
	for placement in (state as Dictionary).get("placements", []):
		if placement is Dictionary and int((placement as Dictionary).get("id", -1)) == id:
			var center: PackedFloat32Array = (placement as Dictionary).get(
				"center", PackedFloat32Array()
			)
			return center
	return PackedFloat32Array()


func _camera_at(camera_target: Vector3, center: PackedFloat32Array) -> bool:
	if center.size() != 3:
		return false
	return camera_target.distance_to(Vector3(center[0], center[1], center[2])) <= 0.002


func _checksums(core) -> String:
	return "%s|%s|%s|%s|%s|%s|%s|%s" % [
		str(core.world_placement_checksum()),
		str(core.road_checksum()),
		str(core.construction_sites().get("checksum", "")),
		str(core.population_checksum()),
		str(core.services_checksum()),
		str(core.economy_checksum()),
		str(core.utilities_checksum()),
		str(core.industry_checksum()),
	]
