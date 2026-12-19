extends Node

## Headless contract for the F1 Construction queue deterministic sort selector
## (Default, ID, ETA, Phase) layered on the read-only status filter.
##
## Covers exact Default order, ID ascending, ETA valid-first with stalled/
## unknown/missing last and deterministic ties, panel PHASE_ORDER (unknown/
## empty last) with id ties, combinations with All/Active/Stalled filters,
## 32-row cap/overflow/filtered counts/phase counts, empty vs no-match copy,
## refresh preserving sort, reveal resetting sort to Default, keyboard/pad
## focus ring filter -> sort -> rows, row jump activation, EN/DE + pseudo
## bounds, reduced motion, photo-mode hide/refusal, and unchanged bridge/
## store/checksums.
##
## Prints exactly:
##   CONSTRUCTION_SORT status=ok checks=<n> default=1 id=1 eta=1 phase=1 filters=1 cap=1 focus=1 pad=1 empty=1 i18n=1 readonly=1
##   CONSTRUCTION_SORT_SMOKE status=ok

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
	"base.ui.construction_queue.live.sort",
	"base.ui.construction_queue.live.sort_no_match",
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
var _failures: PackedStringArray = []
var _world
var _jump_calls: Array = []


func _check(condition: bool, label: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(label)
	return condition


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
		{"id": 10, "blueprint_id": "base:cottage", "name": "Cottage"},
		{"id": 12, "blueprint_id": "base:workshop", "name": "Workshop"},
		{"id": 1, "blueprint_id": "base:cottage", "name": "Cottage"},
		{"id": 3, "blueprint_id": "base:cottage", "name": "Cottage"},
		{"id": 6, "blueprint_id": "base:workshop", "name": "Workshop"},
	]


func _sort_payload() -> Array:
	var sites := [
		{
			"id": 9, "phase": "inspection", "phase_progress": 0.8, "progress": 0.8,
			"complete": false, "stall_reason": "crew", "eta_s": 1.0,
			"materials_required": 100, "materials_delivered": 50,
			"crew_required": 3, "crew_assigned": 0, "trade": "mason",
		},
		{
			"id": 4, "phase": "structure", "phase_progress": 0.75, "progress": 0.75,
			"complete": false, "eta_s": 180.0,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 4, "crew_assigned": 4, "trade": "carpenter",
		},
		{
			"id": 12, "phase": "survey", "phase_progress": 0.25, "progress": 0.25,
			"complete": false,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 1, "crew_assigned": 1, "trade": "laborer",
		},
		{
			"id": 2, "phase": "foundation", "phase_progress": 0.5, "progress": 0.5,
			"complete": false, "eta_s": 60.0,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 2, "crew_assigned": 2, "trade": "mason",
		},
		{
			"id": 7, "phase": "envelope", "phase_progress": 0.1, "progress": 0.1,
			"complete": false, "stall_reason": "materials", "eta_s": 2.0,
			"materials_required": 200, "materials_delivered": 0,
			"crew_required": 3, "crew_assigned": 0, "trade": "carpenter",
		},
		{
			"id": 5, "phase": "survey", "phase_progress": 0.15, "progress": 0.15,
			"complete": false, "eta_s": 180.0,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 1, "crew_assigned": 1, "trade": "laborer",
		},
		{
			"id": 10, "phase": "zzz_unknown", "phase_progress": 0.3, "progress": 0.3,
			"complete": false, "eta_s": 30.0,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 2, "crew_assigned": 2, "trade": "electrician",
		},
		{
			"id": 1, "phase": "", "phase_progress": 0.05, "progress": 0.05,
			"complete": false, "eta_s": -5.0,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 1, "crew_assigned": 1, "trade": "laborer",
		},
		{
			"id": 3, "phase": "finish", "phase_progress": 0.4, "progress": 0.4,
			"complete": false, "eta_s": 0.0,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 3, "crew_assigned": 3, "trade": "electrician",
		},
		{
			"id": 6, "phase": "survey", "phase_progress": 0.35, "progress": 0.35,
			"complete": false, "eta_s": 30.0,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 3, "crew_assigned": 1, "trade": "laborer",
		},
	]
	return [
		{"ok": true, "count": sites.size(), "sites": sites},
		{"ok": true, "placements": _placements_base()},
	]


func _cap_payload(reverse_sites: bool = false) -> Array:
	var sites: Array = []
	for id in range(1, 36):
		var phase := "survey"
		if id <= 5:
			phase = "envelope"
		elif id <= 20:
			phase = "survey"
		elif id <= 30:
			phase = "structure"
		elif id <= 34:
			phase = "foundation"
		else:
			phase = "inspection"
		var site := {
			"id": id, "phase": phase, "phase_progress": 0.5,
			"progress": 0.5, "complete": false,
			"materials_required": 100, "materials_delivered": 50,
			"crew_required": 1, "crew_assigned": 1, "trade": "laborer",
		}
		if id == 35:
			site["stall_reason"] = "crew"
			site["crew_assigned"] = 0
		sites.append(site)
	if reverse_sites:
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
	var default_ok := true
	var id_ok := true
	var eta_ok := true
	var phase_ok := true
	var filters_ok := true
	var cap_ok := true
	var focus_ok := true
	var pad_ok := true
	var empty_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var i18n = WorldI18n.new("en")
	var panel = ConstructionQueuePanel.new()
	panel.name = "ConstructionQueueSortPanelSmoke"
	add_child(panel)
	panel.configure(i18n)
	panel.jump_requested.connect(_on_panel_jump)
	await get_tree().process_frame

	var base := _sort_payload()
	var state: Dictionary = panel.refresh(base[0], base[1])
	var base_children := panel.get_child_count()
	var sort_button := panel.get_node_or_null("ConstructionQueueSort") as Button
	default_ok = _check(
		sort_button != null and sort_button.has_theme_stylebox_override("focus")
			and panel.sort_mode() == "default"
			and str(state.get("sort", "")) == "default"
			and panel.sort_text() == "Sort: Default (10)"
			and panel.sort_a11y_name().length() <= A11Y_NAME_LIMIT
			and panel.sort_a11y_description().contains("Left/Right")
			and panel.sort_a11y_description().length() <= A11Y_DESCRIPTION_LIMIT,
		"default.control"
	) and default_ok
	default_ok = _check(
		_row_ids(panel) == [7, 9, 1, 2, 3, 4, 5, 6, 10, 12]
			and int(state.get("active", -1)) == 10
			and int(state.get("stalled", -1)) == 2
			and panel.row_text(0).contains("#7") and panel.row_text(0).contains("Stalled: Materials")
			and panel.row_text(1).contains("#9") and panel.row_text(1).contains("Stalled: Trade crew")
			and panel.row_text(2).contains("#1"),
		"default.exact_existing_order"
	) and default_ok
	# Reversed input must not change any deterministic sort order.
	var reversed_sites = (base[0] as Dictionary).get("sites", []).duplicate(true)
	reversed_sites.reverse()
	panel.refresh({"ok": true, "sites": reversed_sites}, base[1])
	default_ok = _check(
		_row_ids(panel) == [7, 9, 1, 2, 3, 4, 5, 6, 10, 12],
		"default.input_order_independent"
	) and default_ok
	panel.refresh(base[0], base[1])

	# ID: placement id ascending across stalled and active.
	id_ok = _check(
		panel.select_sort("id")
			and panel.sort_mode() == "id"
			and panel.sort_text() == "Sort: ID (10)"
			and _row_ids(panel) == [1, 2, 3, 4, 5, 6, 7, 9, 10, 12]
			and str(panel.state().get("sort", "")) == "id",
		"id.order"
	) and id_ok
	panel.refresh({"ok": true, "sites": reversed_sites}, base[1])
	id_ok = _check(
		_row_ids(panel) == [1, 2, 3, 4, 5, 6, 7, 9, 10, 12],
		"id.input_order_independent"
	) and id_ok
	panel.refresh(base[0], base[1])

	# ETA: staffed/unstalled valid eta_s ascending (including 0), missing/
	# stalled/understaffed/negative last by placement id; valid tie by id.
	eta_ok = _check(
		panel.select_sort("eta")
			and panel.sort_mode() == "eta"
			and panel.sort_text() == "Sort: ETA (10)"
			and _row_ids(panel) == [3, 10, 2, 4, 5, 1, 6, 7, 9, 12],
		"eta.order_and_ties"
	) and eta_ok
	eta_ok = _check(
		panel.row_text(0).contains("#3") and panel.row_text(0).contains("ETA 0 s")
			and panel.row_text(1).contains("#10") and panel.row_text(1).contains("ETA 30 s")
			and panel.row_text(2).contains("#2") and panel.row_text(2).contains("ETA 1m")
			and panel.row_text(3).contains("#4") and panel.row_text(3).contains("ETA 3m")
			and panel.row_text(4).contains("#5") and panel.row_text(4).contains("ETA 3m")
			and panel.row_text(5).contains("#1") and panel.row_text(5).contains("ETA —")
			and panel.row_text(8).contains("#9") and panel.row_text(8).contains("Stalled: Trade crew"),
		"eta.valid_rows_and_invalid_last"
	) and eta_ok
	panel.refresh({"ok": true, "sites": reversed_sites}, base[1])
	eta_ok = _check(
		_row_ids(panel) == [3, 10, 2, 4, 5, 1, 6, 7, 9, 12],
		"eta.input_order_independent"
	) and eta_ok
	panel.refresh(base[0], base[1])

	# Phase: PHASE_ORDER progression, unknown/empty last, id ascending in phase.
	phase_ok = _check(
		panel.select_sort("phase")
			and panel.sort_mode() == "phase"
			and panel.sort_text() == "Sort: Phase (10)"
			and _row_ids(panel) == [5, 6, 12, 2, 4, 7, 3, 9, 1, 10],
		"phase.order_progression"
	) and phase_ok
	phase_ok = _check(
		panel.row_text(0).contains("#5") and panel.row_text(2).contains("#12")
			and panel.row_text(3).contains("#2") and panel.row_text(4).contains("#4")
			and panel.row_text(5).contains("#7") and panel.row_text(6).contains("#3")
			and panel.row_text(7).contains("#9") and panel.row_text(8).contains("#1")
			and panel.row_text(8).contains("—")
			and panel.row_text(9).contains("#10")
			and panel.phases_text().contains("Survey: 3")
			and panel.phases_text().contains("Foundation: 1")
			and panel.phases_text().contains("Structure: 1")
			and panel.phases_text().contains("Envelope: 1")
			and panel.phases_text().contains("Finish: 1")
			and panel.phases_text().contains("Inspection: 1"),
		"phase.rows_and_phase_counts"
	) and phase_ok
	panel.refresh({"ok": true, "sites": reversed_sites}, base[1])
	phase_ok = _check(
		_row_ids(panel) == [5, 6, 12, 2, 4, 7, 3, 9, 1, 10],
		"phase.input_order_independent"
	) and phase_ok
	panel.refresh(base[0], base[1])

	# Sort applies after All/Active/Stalled, before cap; counts stay honest.
	panel.select_sort("id")
	filters_ok = _check(
		panel.select_filter("active")
			and _row_ids(panel) == [1, 2, 3, 4, 5, 6, 10, 12]
			and int(panel.state().get("active", -1)) == 10
			and int(panel.state().get("stalled", -1)) == 2
			and int(panel.state().get("total", -1)) == 10
			and int(panel.state().get("matched", -1)) == 8
			and int(panel.state().get("matched_active", -1)) == 8
			and int(panel.state().get("matched_stalled", -1)) == 0
			and panel.visible_count() == 8
			and panel.overflow_text() == ""
			and panel.phases_text().contains("Survey: 3")
			and panel.phases_text().contains("Foundation: 1")
			and panel.phases_text().contains("Structure: 1")
			and panel.phases_text().contains("Finish: 1")
			and not panel.phases_text().contains("Envelope")
			and not panel.phases_text().contains("Inspection")
			and panel.filter_text().contains("Active (8)")
			and panel.sort_text() == "Sort: ID (8)",
		"filters.active_after_filter"
	) and filters_ok
	filters_ok = _check(
		panel.select_filter("stalled")
			and _row_ids(panel) == [7, 9]
			and int(panel.state().get("matched", -1)) == 2
			and int(panel.state().get("matched_active", -1)) == 0
			and int(panel.state().get("matched_stalled", -1)) == 2
			and panel.phases_text().contains("Envelope: 1")
			and panel.phases_text().contains("Inspection: 1")
			and not panel.phases_text().contains("Survey")
			and panel.sort_text() == "Sort: ID (2)",
		"filters.stalled_after_filter"
	) and filters_ok
	panel.select_sort("eta")
	filters_ok = _check(
		_row_ids(panel) == [7, 9]
			and panel.row_text(0).contains("Stalled: Materials")
			and panel.row_text(1).contains("Stalled: Trade crew"),
		"filters.stalled_eta_ties"
	) and filters_ok
	panel.select_filter("active")
	filters_ok = _check(
		_row_ids(panel) == [3, 10, 2, 4, 5, 1, 6, 12]
			and int(panel.state().get("matched", -1)) == 8
			and panel.phases_text().contains("Survey: 3")
			and not panel.phases_text().contains("Inspection"),
		"filters.active_eta"
	) and filters_ok
	panel.select_filter("all")
	panel.select_sort("phase")
	filters_ok = _check(
		_row_ids(panel) == [5, 6, 12, 2, 4, 7, 3, 9, 1, 10]
			and int(panel.state().get("matched", -1)) == 10
			and panel.sort_text() == "Sort: Phase (10)",
		"filters.all_phase"
	) and filters_ok

	# Refresh/configure preserve selected sort; reveal resets it to Default.
	var preserve_before := JSON.stringify(panel.state())
	for _repeat in 4:
		panel.refresh(base[0], base[1])
	focus_ok = _check(
		panel.get_child_count() == base_children
			and panel.sort_mode() == "phase"
			and _row_ids(panel) == [5, 6, 12, 2, 4, 7, 3, 9, 1, 10]
			and JSON.stringify(panel.state()) == preserve_before,
		"focus.refresh_preserves_sort_and_nodes"
	) and focus_ok
	var reveal_announce: int = panel.announce_count()
	panel.reveal()
	focus_ok = _check(
		panel.sort_mode() == "default"
			and str(panel.state().get("sort", "")) == "default"
			and panel.sort_text() == "Sort: Default (10)"
			and _row_ids(panel) == [7, 9, 1, 2, 3, 4, 5, 6, 10, 12]
			and panel.last_reveal_instant()
			and panel.announce_count() == reveal_announce + 1,
		"focus.reveal_resets_default"
	) and focus_ok

	# Focus ring: filter <-> sort <-> rows, keyboard cycling, click, row jump.
	var sort_live: int = panel.announce_count()
	focus_ok = _check(
		panel.focus_sort()
			and panel.has_sort_focus()
			and panel.has_control_focus()
			and not panel.has_filter_focus()
			and not panel.has_row_focus()
			and panel.focused_index() == -1,
		"focus.sort_focusable"
	) and focus_ok
	focus_ok = _check(
		panel.handle_pad("ui_right")
			and panel.sort_mode() == "id"
			and panel.has_sort_focus()
			and panel.announce_count() == sort_live + 1
			and panel.last_announcement().contains("ID")
			and panel.last_announcement().contains("10")
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and panel.live_region().accessibility_live == 1,
		"focus.sort_right_cycle_live"
	) and focus_ok
	focus_ok = _check(
		panel.handle_pad("ui_left") and panel.sort_mode() == "default"
			and panel.has_sort_focus(),
		"focus.sort_left_cycle"
	) and focus_ok
	focus_ok = _check(
		panel.handle_pad("ui_accept") and panel.sort_mode() == "id"
			and panel.handle_accept() and panel.sort_mode() == "eta"
			and panel.sort_text() == "Sort: ETA (10)",
		"focus.accept_cycles"
	) and focus_ok
	sort_live = panel.announce_count()
	sort_button.pressed.emit()
	focus_ok = _check(
		panel.sort_mode() == "phase"
			and panel.has_sort_focus()
			and panel.announce_count() == sort_live + 1,
		"focus.click_cycles_keeps_focus"
	) and focus_ok
	focus_ok = _check(
		panel.handle_pad("ui_down") and panel.focused_index() == 0
			and panel.has_row_focus() and not panel.has_sort_focus()
			and panel.handle_pad("ui_up") and panel.has_sort_focus()
			and panel.handle_pad("ui_up") and panel.has_filter_focus()
			and panel.handle_pad("ui_down") and panel.has_sort_focus()
			and panel.handle_pad("ui_down") and panel.focused_index() == 0
			and panel.handle_pad("ui_down") and panel.focused_index() == 1
			and panel.handle_pad("ui_down") and panel.focused_index() == 2
			and panel.focus_first() and panel.focused_index() == 0
			and panel.focus_last() and panel.focused_index() == 9
			and panel.handle_pad("ui_down") and panel.has_filter_focus(),
		"focus.ring_filter_sort_rows"
	) and focus_ok
	focus_ok = _check(
		panel.focus_neighbors_ok()
			and panel.focus_style_present()
			and (panel.rows()[0] as Button).has_theme_stylebox_override("focus"),
		"focus.neighbors_and_style"
	) and focus_ok
	_jump_calls.clear()
	panel.select_sort("phase")
	panel.focus_first()
	var jump_ok: bool = panel.handle_pad("ui_accept")
	panel.focus_index(1)
	jump_ok = panel.handle_accept() and _jump_calls == [5, 6] and jump_ok
	focus_ok = _check(jump_ok, "focus.sorted_row_jump_ids") and focus_ok

	# Empty state and no-match: honest counts/copy, distinct messages, sort
	# remains usable/consistent and announcements report zero/missing.
	panel.select_filter("all")
	panel.refresh(
		{"ok": true, "sites": [{"id": 1, "phase": "complete", "complete": true}]},
		{"ok": true, "placements": []}
	)
	var empty_reason := panel.reason_text()
	empty_ok = _check(
		bool(panel.state().get("empty", false))
			and not bool(panel.state().get("no_match", true))
			and int(panel.state().get("active", -1)) == 0
			and int(panel.state().get("matched", -1)) == 0
			and panel.visible_count() == 0
			and panel.sort_mode() == "phase"
			and panel.sort_text() == "Sort: Phase (0)"
			and empty_reason.contains("No active construction sites"),
		"empty.state_and_copy"
	) and empty_ok
	var empty_live: int = panel.announce_count()
	empty_ok = _check(
		panel.cycle_sort(1)
			and panel.sort_mode() == "default"
			and panel.sort_text() == "Sort: Default (0)"
			and panel.announce_count() == empty_live + 1
			and panel.last_announcement().contains("0 construction sites")
			and panel.reason_text() == empty_reason,
		"empty.sort_cycle_announcement"
	) and empty_ok
	var only_active: Array = [
		{
			"id": 40, "phase": "survey", "phase_progress": 0.5, "progress": 0.5,
			"complete": false, "eta_s": 30.0,
			"materials_required": 100, "materials_delivered": 100,
			"crew_required": 1, "crew_assigned": 1, "trade": "laborer",
		},
	]
	panel.refresh(
		{"ok": true, "sites": only_active},
		{"ok": true, "placements": [
			{"id": 40, "blueprint_id": "base:cottage", "name": "Cottage"}
		]}
	)
	panel.select_filter("stalled")
	panel.select_sort("id")
	var no_match_reason := panel.reason_text()
	var no_match_live: int = panel.announce_count()
	empty_ok = _check(
		bool(panel.state().get("ok", false))
			and not bool(panel.state().get("empty", true))
			and bool(panel.state().get("no_match", false))
			and int(panel.state().get("total", -1)) == 1
			and int(panel.state().get("matched", -1)) == 0
			and panel.visible_count() == 0
			and panel.rows().is_empty()
			and panel.phases_text() == ""
			and panel.overflow_text() == ""
			and panel.filter_text().contains("Stalled (0)")
			and panel.sort_text() == "Sort: ID (0)"
			and no_match_reason.contains("No construction sites match this filter")
			and no_match_reason != empty_reason
			and panel.has_filter_focus() == false,
		"empty.no_match_distinct"
	) and empty_ok
	empty_ok = _check(
		panel.focus_sort()
			and panel.cycle_sort(1)
			and panel.sort_mode() == "eta"
			and panel.announce_count() == no_match_live + 1
			and panel.last_announcement().contains("no matching construction sites")
			and panel.reason_text() == no_match_reason,
		"empty.no_match_sort_live"
	) and empty_ok
	empty_ok = _check(
		panel.select_filter("all")
			and _row_ids(panel) == [40]
			and panel.sort_mode() == "eta"
			and panel.reason_text() == ""
			and panel.row_text(0).contains("#40")
			and panel.row_text(0).contains("30 s")
			and panel.sort_text() == "Sort: ETA (1)",
		"empty.recover_rows_preserves_sort"
	) and empty_ok

	# Cap/overflow after sort and filter: 35 entries, 32 shown, honest counts.
	var cap := _cap_payload(false)
	var cap_state: Dictionary = panel.refresh(cap[0], cap[1])
	panel.select_filter("all")
	panel.select_sort("phase")
	cap_state = panel.state()
	cap_ok = _check(
		int(cap_state.get("active", -1)) == 35
			and int(cap_state.get("stalled", -1)) == 1
			and int(cap_state.get("matched", -1)) == 35
			and int(cap_state.get("matched_active", -1)) == 34
			and int(cap_state.get("matched_stalled", -1)) == 1
			and int(cap_state.get("shown", -1)) == 32
			and int(cap_state.get("overflow", -1)) == 3
			and panel.visible_count() == 32
			and panel.overflow_text() == "+3 more"
			and panel.sort_text() == "Sort: Phase (35)"
			and panel.phases_text().contains("Survey: 15")
			and panel.phases_text().contains("Foundation: 4")
			and panel.phases_text().contains("Structure: 10")
			and panel.phases_text().contains("Envelope: 5")
			and panel.phases_text().contains("Inspection: 1"),
		"cap.counts_overflow_phase_counts"
	) and cap_ok
	var expected_cap_phase: Array = []
	for id in range(6, 21):
		expected_cap_phase.append(id)
	for id in range(31, 35):
		expected_cap_phase.append(id)
	for id in range(21, 31):
		expected_cap_phase.append(id)
	expected_cap_phase.append_array([1, 2, 3])
	cap_ok = _check(
		_row_ids(panel) == expected_cap_phase
			and not _row_ids(panel).has(4)
			and not _row_ids(panel).has(5)
			and not _row_ids(panel).has(35),
		"cap.phase_order_before_cap"
	) and cap_ok
	panel.select_filter("active")
	cap_state = panel.state()
	cap_ok = _check(
		int(cap_state.get("matched", -1)) == 34
			and int(cap_state.get("matched_active", -1)) == 34
			and int(cap_state.get("matched_stalled", -1)) == 0
			and int(cap_state.get("shown", -1)) == 32
			and int(cap_state.get("overflow", -1)) == 2
			and panel.overflow_text() == "+2 more"
			and _row_ids(panel) == expected_cap_phase
			and panel.phases_text().contains("Survey: 15")
			and panel.phases_text().contains("Envelope: 5")
			and not panel.phases_text().contains("Inspection")
			and panel.filter_text().contains("Active (34)")
			and panel.sort_text() == "Sort: Phase (34)",
		"cap.active_counts_filtered_overflow"
	) and cap_ok
	panel.refresh(cap[0], cap[1])
	cap_ok = _check(
		_row_ids(panel) == expected_cap_phase
			and int(panel.state().get("overflow", -1)) == 2
			and panel.sort_mode() == "phase",
		"cap.refresh_preserves_sort_cap"
	) and cap_ok
	panel.select_filter("stalled")
	cap_state = panel.state()
	cap_ok = _check(
		_row_ids(panel) == [35]
			and int(cap_state.get("matched", -1)) == 1
			and int(cap_state.get("shown", -1)) == 1
			and int(cap_state.get("overflow", -1)) == 0
			and panel.overflow_text() == ""
			and panel.phases_text().contains("Inspection: 1")
			and panel.sort_text() == "Sort: Phase (1)",
		"cap.stalled_counts_overflow"
	) and cap_ok
	panel.select_filter("all")
	panel.select_sort("id")
	cap_state = panel.state()
	cap_ok = _check(
		int(cap_state.get("matched", -1)) == 35
			and int(cap_state.get("shown", -1)) == 32
			and int(cap_state.get("overflow", -1)) == 3
			and _row_ids(panel) == range(1, 33)
			and panel.overflow_text() == "+3 more"
			and panel.sort_text() == "Sort: ID (35)",
		"cap.id_sorted_before_cap"
	) and cap_ok
	var cap_reversed := _cap_payload(true)
	panel.refresh(cap_reversed[0], cap_reversed[1])
	cap_ok = _check(
		_row_ids(panel) == range(1, 33)
			and int(panel.state().get("overflow", -1)) == 3
			and panel.sort_mode() == "id"
			and panel.get_child_count() == base_children,
		"cap.input_order_independent_and_reuse"
	) and cap_ok

	# EN/DE + pseudo bounds and live announcements.
	panel.refresh(base[0], base[1])
	panel.select_sort("default")
	var en_default := panel.sort_text()
	var en_desc := panel.sort_a11y_description()
	i18n.set_locale("de")
	panel.configure(i18n)
	panel.refresh(base[0], base[1])
	i18n_ok = _check(
		panel.sort_mode() == "default"
			and panel.sort_text() == "Sortierung: Standard (10)"
			and panel.sort_text() != en_default
			and panel.sort_a11y_name() != ""
			and panel.sort_a11y_name().length() <= A11Y_NAME_LIMIT
			and panel.sort_a11y_description().contains("Sortierung")
			and panel.sort_a11y_description().length() <= A11Y_DESCRIPTION_LIMIT
			and panel.sort_a11y_description() != en_desc,
		"i18n.de_default"
	) and i18n_ok
	panel.select_sort("id")
	var de_live: int = panel.announce_count()
	panel.focus_sort()
	i18n_ok = _check(
		panel.sort_text() == "Sortierung: ID (10)"
			and panel.handle_pad("ui_right")
			and panel.sort_mode() == "eta"
			and panel.sort_text() == "Sortierung: ETA (10)"
			and panel.announce_count() == de_live + 1
			and panel.last_announcement().contains("Sortierung ETA")
			and panel.last_announcement().contains("10 Baustellen")
			and not panel.last_announcement().contains("!base.ui."),
		"i18n.de_live_cycle"
	) and i18n_ok
	panel.select_sort("id")
	panel.refresh(
		{"ok": true, "sites": only_active},
		{"ok": true, "placements": [
			{"id": 40, "blueprint_id": "base:cottage", "name": "Cottage"}
		]}
	)
	panel.select_filter("stalled")
	i18n_ok = _check(
		panel.sort_text() == "Sortierung: ID (0)"
			and panel.reason_text().contains("Keine Baustellen passen zu diesem Filter")
			and panel.last_announcement().contains("keine passenden Baustellen")
			and not panel.last_announcement().contains("!base.ui."),
		"i18n.de_no_match"
	) and i18n_ok
	# Raw key parity and pseudo-expanded accessibility bounds.
	var en_table = WorldI18n.new("en")
	var de_table = WorldI18n.new("de")
	for key in I18N_KEYS:
		var raw_en: String = str(en_table.raw(key, "en"))
		var raw_de: String = str(de_table.raw(key, "de"))
		i18n_ok = _check(
			not raw_en.is_empty() and not raw_de.is_empty()
				and not raw_en.begins_with("!") and not raw_de.begins_with("!"),
			"i18n.key_%s" % key
		) and i18n_ok
	panel.select_filter("all")
	panel.refresh(base[0], base[1])
	panel.select_sort("eta")
	i18n.set_locale("en")
	var pseudo_table: Dictionary = {}
	for key in I18N_KEYS:
		pseudo_table[key] = _pseudo_text(str(en_table.raw(key, "en")))
	i18n.set_override_table(pseudo_table)
	panel.configure(i18n)
	panel.refresh(base[0], base[1])
	var snapshot: Dictionary = panel.a11y_snapshot()
	var sort_snapshot: Dictionary = snapshot.get("sort", {})
	var live_snapshot: Dictionary = snapshot.get("live", {})
	i18n_ok = _check(
		panel.sort_mode() == "eta"
			and _row_ids(panel) == [3, 10, 2, 4, 5, 1, 6, 7, 9, 12]
			and not str(sort_snapshot.get("name", "")).is_empty()
			and str(sort_snapshot.get("name", "")).length() <= A11Y_NAME_LIMIT
			and str(sort_snapshot.get("description", "")).length() <= A11Y_DESCRIPTION_LIMIT
			and not str(sort_snapshot.get("name", "")).contains("!base.ui.")
			and not str(sort_snapshot.get("description", "")).contains("!base.ui.")
			and str(live_snapshot.get("name", "")).length() <= A11Y_NAME_LIMIT
			and str(live_snapshot.get("description", "")).length() <= A11Y_NAME_LIMIT
			and int(snapshot.get("live_level", 0)) == 1,
		"i18n.pseudo_sort_bounds"
	) and i18n_ok
	var pseudo_live: int = panel.announce_count()
	panel.select_sort("phase")
	i18n_ok = _check(
		panel.announce_count() == pseudo_live + 1
			and panel.last_announcement().length() <= A11Y_NAME_LIMIT
			and not panel.last_announcement().contains("!base.ui."),
		"i18n.pseudo_live_bound"
	) and i18n_ok
	i18n.set_override_table({})
	i18n.set_locale("en")
	panel.configure(i18n)
	panel.refresh(base[0], base[1])
	panel.queue_free()
	await get_tree().process_frame

	# Real world scene: keyboard/pad sort focus, refresh preservation, reveal
	# reset, reduced motion, photo hide/refusal, row jump, unchanged checksums.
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
	readonly_ok = _check(panel_node != null, "world.panel") and readonly_ok
	if panel_node != null:
		_world._refresh_starter_order()
		_world.core.construction_add_materials(1_000_000)
		_world.core.construction_set_trades(SEED)
		_world.core.construction_set_crew(4)
		var id_a := _place_starter("base:cottage", 169.0, 125.0)
		var id_b := _place_starter("base:workshop", 181.0, 139.0)
		readonly_ok = _check(id_a > 0 and id_b > 0, "world.placed_sites") and readonly_ok
		if id_a > 0 and id_b > 0:
			var baseline := _checksums(_world.core)
			var selected_baseline: int = _world.selected_id
			var paused_baseline: bool = _world.time_paused
			var rate_baseline: int = _world.time_rate
			_key(_world, KEY_F1)
			pad_ok = _check(
				_world.dashboard_visible and panel_node.is_visible_in_tree()
					and panel_node.sort_mode() == "default"
					and panel_node.sort_text() == "Sort: Default (2)"
					and _row_ids(panel_node) == [id_a, id_b],
				"world.open_default_sort"
			) and pad_ok
			var world_live: int = panel_node.announce_count()
			pad_ok = _check(
				panel_node.focus_sort()
					and panel_node.has_sort_focus()
					and panel_node.has_control_focus(),
				"world.focus_sort"
			) and pad_ok
			_key(_world, KEY_RIGHT)
			pad_ok = _check(
				panel_node.sort_mode() == "id"
					and panel_node.sort_text() == "Sort: ID (2)"
					and panel_node.has_sort_focus()
					and panel_node.announce_count() == world_live + 1
					and panel_node.last_announcement().contains("ID")
					and panel_node.last_announcement().length() <= A11Y_NAME_LIMIT
					and _row_ids(panel_node) == [id_a, id_b],
				"world.key_right_cycles_sort"
			) and pad_ok
			# Refresh cadence preserves selected sort.
			for _repeat in 2:
				_world._update_dashboard()
			pad_ok = _check(
				panel_node.sort_mode() == "id"
					and panel_node.sort_text() == "Sort: ID (2)"
					and _row_ids(panel_node) == [id_a, id_b],
				"world.refresh_preserves_sort"
			) and pad_ok
			# Closing and reopening the dashboard reveals/reset sort to Default.
			_key(_world, KEY_F1)
			_key(_world, KEY_F1)
			pad_ok = _check(
				_world.dashboard_visible
					and panel_node.sort_mode() == "default"
					and panel_node.sort_text() == "Sort: Default (2)"
					and _row_ids(panel_node) == [id_a, id_b],
				"world.reopen_resets_default"
			) and pad_ok

			# Pad: D-pad right cycles sort, A cycles sort, down/up ring.
			panel_node.focus_sort()
			_pad(_world, JOY_BUTTON_DPAD_RIGHT)
			pad_ok = _check(
				panel_node.sort_mode() == "id" and panel_node.has_sort_focus(),
				"world.pad_right_sort"
			) and pad_ok
			_pad(_world, JOY_BUTTON_A)
			pad_ok = _check(
				panel_node.sort_mode() == "eta" and panel_node.has_sort_focus(),
				"world.pad_a_sort"
			) and pad_ok
			_pad(_world, JOY_BUTTON_DPAD_LEFT)
			pad_ok = _check(
				panel_node.sort_mode() == "id" and panel_node.has_sort_focus(),
				"world.pad_left_sort"
			) and pad_ok
			_pad(_world, JOY_BUTTON_DPAD_DOWN)
			pad_ok = _check(
				panel_node.has_row_focus() and panel_node.focused_index() == 0,
				"world.pad_down_sort_to_rows"
			) and pad_ok
			_pad(_world, JOY_BUTTON_DPAD_UP)
			pad_ok = _check(
				panel_node.has_sort_focus(), "world.pad_up_row_to_sort"
			) and pad_ok
			# Sorted row activation keeps the existing jump behavior.
			panel_node.select_sort("phase")
			panel_node.focus_first()
			_key(_world, KEY_ENTER)
			pad_ok = _check(
				int(_world.last_construction_queue_jump().get("placement_id", -1)) == id_a
					and bool(_world.last_construction_queue_jump().get("ok", false))
					and panel_node.has_row_focus()
					and _world.selected_id == selected_baseline,
				"world.sorted_row_jump"
			) and pad_ok
			# Reduced motion: sort cycling changes no camera/selection.
			panel_node.select_sort("id")
			MenuSettings.apply_reduced_motion(true)
			panel_node.focus_sort()
			var camera_before: Vector3 = _world.mayor_camera.target
			var reduced_live: int = panel_node.announce_count()
			_key(_world, KEY_RIGHT)
			pad_ok = _check(
				panel_node.sort_mode() == "eta"
					and panel_node.has_sort_focus()
					and _world.mayor_camera.target.distance_to(camera_before) <= 0.001
					and panel_node.announce_count() == reduced_live + 1
					and panel_node.last_announcement().length() <= A11Y_NAME_LIMIT
					and _world.selected_id == selected_baseline
					and _world.time_paused == paused_baseline
					and _world.time_rate == rate_baseline,
				"world.reduced_motion_sort"
			) and pad_ok
			MenuSettings.apply_reduced_motion(false)

			# Photo mode hides and refuses sort changes; restore keeps sort.
			panel_node.select_sort("eta")
			var photo_camera: Vector3 = _world.mayor_camera.target
			var photo_sort: String = panel_node.sort_mode()
			pad_ok = _check(
				_world._enter_photo_mode()
					and not _world.dashboard_panel.is_visible_in_tree()
					and not panel_node.is_visible_in_tree(),
				"world.photo_hides"
			) and pad_ok
			pad_ok = _check(
				not panel_node.cycle_sort(1)
					and not panel_node.select_sort("phase")
					and not panel_node.focus_sort()
					and panel_node.sort_mode() == photo_sort
					and _world.mayor_camera.target.distance_to(photo_camera) <= 0.001
					and _world.selected_id == selected_baseline,
				"world.photo_refuses_sort"
			) and pad_ok
			pad_ok = _check(
				_world._exit_photo_mode()
					and panel_node.is_visible_in_tree()
					and _world.dashboard_visible
					and panel_node.sort_mode() == photo_sort,
				"world.photo_restores_sort"
			) and pad_ok
			_world._toggle_dashboard()
			_world._toggle_dashboard()
			pad_ok = _check(
				panel_node.sort_mode() == "default"
					and panel_node.sort_text() == "Sort: Default (2)",
				"world.reopen_after_photo_resets"
			) and pad_ok
			_world._toggle_dashboard()
			for _repeat in 2:
				_world._update_dashboard()
				_world.core.construction_sites()
				_world.core.world_placements()
			readonly_ok = _check(
				_checksums(_world.core) == baseline
					and _world.selected_id == selected_baseline
					and _world.time_paused == paused_baseline
					and _world.time_rate == rate_baseline
					and panel_node.get_child_count() == base_children,
				"world.readonly_checksums_state"
			) and readonly_ok
		else:
			pad_ok = false
			readonly_ok = false
	else:
		pad_ok = false
		readonly_ok = false
	MenuSettings.apply_reduced_motion(reduced_before)
	_report(
		default_ok and id_ok and eta_ok and phase_ok and filters_ok and cap_ok
			and focus_ok and pad_ok and empty_ok and i18n_ok and readonly_ok
	)


func _report(ok: bool) -> void:
	if ok and _failures.is_empty():
		print(
			"CONSTRUCTION_SORT status=ok checks=%d default=1 id=1 eta=1 phase=1 filters=1 cap=1 focus=1 pad=1 empty=1 i18n=1 readonly=1"
			% _checks
		)
		print("CONSTRUCTION_SORT_SMOKE status=ok")
		get_tree().quit(0)
		return
	for failure in _failures:
		printerr("CONSTRUCTION_SORT_FAIL %s" % failure)
	print(
		"CONSTRUCTION_SORT status=failed checks=%d failures=%s"
		% [_checks, ",".join(_failures)]
	)
	print("CONSTRUCTION_SORT_SMOKE status=failed")
	get_tree().quit(1)


func _key(world, code: int) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.pressed = true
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
