extends Node

## Headless contract for the focusable status filter in the F1 Service
## staffing section (All / Staffed / Short / Empty).
##
## Drives the real panel with normalized synthetic payloads plus the real
## bridge state in a fresh world:
##   - counts derive from displayed normalized kind rows (All 4, Staffed 1,
##     Short 1, Empty 1); incomplete, no-sites, and unavailable rows remain in
##     All only and uncounted, never fabricated
##   - each filter mode hides only non-matching kind rows, preserving the
##     school/clinic/fire/police order, row text, detail lines, and a11y copy;
##     returning to All restores the baseline byte-for-byte
##   - no-match is a separate filter note distinct from the true no-sites
##     reason and unavailable (closed store / missing workers) state
##   - refresh preserves the selected filter and focused control; reveal resets
##     to All; hidden focused rows move focus to the selected filter chip
##   - chips and rows participate in focus first/last/move, keyboard and pad
##     activation, wrapping chip cycling, read-only Enter/Space/A, and the
##     dashboard focus chain, photo hiding, and Reduced motion reveal
##   - EN/DE labels, bounded a11y names/descriptions, pseudo expansion, node
##     reuse, no bridge/store checksum or save-byte changes
##
## Prints exactly:
##   SERVICE_STAFFING_FILTER status=ok checks=<n> all=1 staffed=1 short=1 empty=1 counts=1 nomatch=1 focus=1 pad=1 i18n=1 readonly=1

const WorldScene = preload("res://world_placement.tscn")
const WorldI18n = preload("res://world_i18n.gd")
const MenuSettings = preload("res://menu_settings.gd")
const ServiceStaffingPanel = preload("res://service_staffing_panel.gd")

const SEED := 2026
const A11Y_NAME_LIMIT := 120
const A11Y_DESCRIPTION_LIMIT := 240
const FILTER_MODES := ["all", "staffed", "short", "empty"]
const SERVICE_KEYS := [
	"base.ui.service_staffing.title",
	"base.ui.service_staffing.a11y.title",
	"base.ui.service_staffing.summary",
	"base.ui.service_staffing.summary_unavailable",
	"base.ui.service_staffing.reason.no_service_store",
	"base.ui.service_staffing.reason.no_workers_state",
	"base.ui.service_staffing.reason.no_sites",
	"base.ui.service_staffing.reason.site_building",
	"base.ui.service_staffing.reason.understaffed",
	"base.ui.service_staffing.reason.no_workers",
	"base.ui.service_staffing.row",
	"base.ui.service_staffing.more",
	"base.ui.service_staffing.row_none",
	"base.ui.service_staffing.row_building",
	"base.ui.service_staffing.row_unavailable",
	"base.ui.service_staffing.site",
	"base.ui.service_staffing.site_building",
	"base.ui.service_staffing.site_unavailable",
	"base.ui.service_staffing.status.staffed",
	"base.ui.service_staffing.status.short",
	"base.ui.service_staffing.status.empty",
	"base.ui.service_staffing.status.incomplete",
	"base.ui.service_staffing.status.unavailable",
	"base.ui.service_staffing.status.none",
	"base.ui.service_staffing.kind.school",
	"base.ui.service_staffing.kind.clinic",
	"base.ui.service_staffing.kind.fire",
	"base.ui.service_staffing.kind.police",
	"base.ui.service_staffing.tier.basic",
	"base.ui.service_staffing.tier.improved",
	"base.ui.service_staffing.tier.advanced",
	"base.ui.service_staffing.warning",
	"base.ui.service_staffing.a11y.summary",
	"base.ui.service_staffing.a11y.row",
	"base.ui.service_staffing.a11y.row_none",
	"base.ui.service_staffing.a11y.row_building",
	"base.ui.service_staffing.a11y.row_unavailable",
	"base.ui.service_staffing.a11y.site",
	"base.ui.service_staffing.a11y.site_building",
	"base.ui.service_staffing.a11y.site_unavailable",
	"base.ui.service_staffing.a11y.unavailable",
	"base.ui.service_staffing.a11y.live",
	"base.ui.service_staffing.filter.label",
	"base.ui.service_staffing.filter.all",
	"base.ui.service_staffing.filter.chip",
	"base.ui.service_staffing.filter.a11y",
	"base.ui.service_staffing.filter.a11y_group",
	"base.ui.service_staffing.filter.a11y_group_desc",
	"base.ui.service_staffing.filter.desc.all",
	"base.ui.service_staffing.filter.desc.staffed",
	"base.ui.service_staffing.filter.desc.short",
	"base.ui.service_staffing.filter.desc.empty",
	"base.ui.service_staffing.filter.no_match",
	"base.ui.service_staffing.filter.summary",
	"base.ui.service_staffing.filter.a11y_summary",
	"base.ui.service_staffing.filter.a11y_summary_join",
	"base.ui.service_staffing.filter.announce",
	"base.ui.service_staffing.filter.announce_none",
]
const DIFFERING_KEYS := [
	"base.ui.service_staffing.filter.all",
	"base.ui.service_staffing.filter.a11y",
	"base.ui.service_staffing.filter.a11y_group",
	"base.ui.service_staffing.filter.desc.all",
	"base.ui.service_staffing.filter.desc.staffed",
	"base.ui.service_staffing.filter.desc.short",
	"base.ui.service_staffing.filter.desc.empty",
	"base.ui.service_staffing.filter.no_match",
	"base.ui.service_staffing.filter.summary",
	"base.ui.service_staffing.filter.a11y_summary",
	"base.ui.service_staffing.filter.announce",
	"base.ui.service_staffing.filter.announce_none",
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
	var all_ok := true
	var staffed_ok := true
	var short_ok := true
	var empty_ok := true
	var counts_ok := true
	var nomatch_ok := true
	var focus_ok := true
	var pad_ok := true
	var i18n_ok := true
	var readonly_ok := true

	var fixture_i18n = WorldI18n.new("en")
	var panel = ServiceStaffingPanel.new()
	panel.name = "ServiceStaffingFilterPanel"
	add_child(panel)
	panel.configure(fixture_i18n)
	await get_tree().process_frame

	# 1. Counts and filter chips on a normalized four-kind payload.
	var synthetic := _synthetic_payload(true, "ok", "full")
	panel.refresh(synthetic)
	counts_ok = _check(panel.filter_mode() == "all", "counts.default_all") and counts_ok
	counts_ok = _check(int(panel.filter_count("all")) == 4, "counts.all_4") and counts_ok
	counts_ok = _check(int(panel.filter_count("staffed")) == 1, "counts.staffed_1") and counts_ok
	counts_ok = _check(int(panel.filter_count("short")) == 1, "counts.short_1") and counts_ok
	counts_ok = _check(int(panel.filter_count("empty")) == 1, "counts.empty_1") and counts_ok
	counts_ok = _check(panel.filter_counts().size() == 4, "counts.snapshot") and counts_ok
	counts_ok = _check(panel.filter_text("all") == "All (4)", "chip.all") and counts_ok
	counts_ok = _check(panel.filter_text("staffed") == "Staffed (1)", "chip.staffed") and counts_ok
	counts_ok = _check(panel.filter_text("short") == "Short (1)", "chip.short") and counts_ok
	counts_ok = _check(panel.filter_text("empty") == "Empty (1)", "chip.empty") and counts_ok
	counts_ok = _check(panel.visible_kinds() == ["school", "clinic", "fire", "police"], "counts.all_order") and counts_ok
	counts_ok = _check(panel.rows().size() == 4, "counts.all_rows") and counts_ok
	var baseline_row_text := {}
	var baseline_detail_text := {}
	var baseline_a11y_name := {}
	var baseline_a11y_desc := {}
	for kind in ["school", "clinic", "fire", "police"]:
		baseline_row_text[kind] = panel.row_text(kind)
		baseline_detail_text[kind] = panel.row_detail_text(kind)
		baseline_a11y_name[kind] = panel.row_a11y_name(kind)
		baseline_a11y_desc[kind] = panel.row_a11y_description(kind)
	var baseline_summary := panel.summary_text()
	var baseline_reason := panel.reason_text()
	var baseline_state := JSON.stringify(panel.state())
	var child_count := panel.get_child_count()
	counts_ok = _check(panel.row_text("school").contains("Staffed"), "counts.school_staffed") and counts_ok
	counts_ok = _check(panel.row_text("clinic").contains("Short"), "counts.clinic_short") and counts_ok
	counts_ok = _check(panel.row_text("fire").contains("Empty"), "counts.fire_empty") and counts_ok
	counts_ok = _check(panel.row_text("police").contains("Building"), "counts.police_building") and counts_ok
	counts_ok = _check(not panel.no_match() and panel.no_match_text() == "", "counts.no_nomatch") and counts_ok
	for mode in FILTER_MODES:
		var chip = panel.find_child("ServiceStaffingFilter%s" % mode.capitalize(), true, false)
		staffed_ok = _check(
			chip != null
				and chip is Button
				and (chip as Button).focus_mode == Control.FOCUS_ALL
				and (chip as Button).toggle_mode
				and (chip as Button).has_theme_stylebox_override("focus")
				and (chip as Button).button_pressed == (mode == "all"),
			"chip.node_%s" % mode
		) and staffed_ok
	# Check `all` chip flag explicitly so it reports on the all flag too.
	all_ok = _check(
		panel.filter_mode() == "all" and panel.rows().size() == 4 and not panel.no_match(),
		"all.default"
	) and all_ok

	# 2. Each filter mode preserves order, row text, details, a11y, and state.
	panel.select_filter("staffed")
	staffed_ok = _check(panel.filter_mode() == "staffed", "staffed.mode") and staffed_ok
	staffed_ok = _check(panel.visible_kinds() == ["school"], "staffed.visible") and staffed_ok
	staffed_ok = _check(panel.rows().size() == 1, "staffed.rows") and staffed_ok
	staffed_ok = _check(panel.row_visible("school") and not panel.row_visible("clinic"), "staffed.row_flags") and staffed_ok
	staffed_ok = _check(panel.summary_text().contains("Staffed filter: 1 of 4 service kinds"), "staffed.summary") and staffed_ok
	staffed_ok = _check(panel.filter_text("staffed") == "Staffed (1)", "staffed.chip_keeps_count") and staffed_ok
	staffed_ok = _check(panel.last_announcement().contains("Staffed") and panel.last_announcement().contains("1 of 4"), "staffed.announce") and staffed_ok
	panel.select_filter("short")
	short_ok = _check(panel.filter_mode() == "short" and panel.visible_kinds() == ["clinic"], "short.visible") and short_ok
	short_ok = _check(panel.summary_text().contains("Short filter: 1 of 4 service kinds"), "short.summary") and short_ok
	short_ok = _check(panel.row_text("clinic").contains("Short") and panel.row_text("clinic").contains("1/3 staff"), "short.row_text") and short_ok
	panel.select_filter("empty")
	empty_ok = _check(panel.filter_mode() == "empty" and panel.visible_kinds() == ["fire"], "empty.visible") and empty_ok
	empty_ok = _check(panel.summary_text().contains("Empty filter: 1 of 4 service kinds"), "empty.summary") and empty_ok
	empty_ok = _check(panel.row_text("fire").contains("Empty") and panel.row_detail_text("fire").contains("Fire station"), "empty.row_text") and empty_ok
	panel.select_filter("all")
	all_ok = _check(panel.filter_mode() == "all" and panel.visible_kinds() == ["school", "clinic", "fire", "police"], "all.restored") and all_ok
	all_ok = _check(panel.summary_text() == baseline_summary, "all.summary_exact") and all_ok
	all_ok = _check(panel.reason_text() == baseline_reason, "all.reason_exact") and all_ok
	all_ok = _check(not panel.no_match() and panel.no_match_text() == "", "all.no_nomatch") and all_ok
	for kind in ["school", "clinic", "fire", "police"]:
		all_ok = _check(panel.row_text(kind) == baseline_row_text[kind], "all.row_text_%s" % kind) and all_ok
		all_ok = _check(panel.row_detail_text(kind) == baseline_detail_text[kind], "all.row_detail_%s" % kind) and all_ok
		all_ok = _check(panel.row_a11y_name(kind) == baseline_a11y_name[kind], "all.row_a11y_name_%s" % kind) and all_ok
		all_ok = _check(panel.row_a11y_description(kind) == baseline_a11y_desc[kind], "all.row_a11y_desc_%s" % kind) and all_ok
		all_ok = _check(panel.visible_kinds().find(kind) == ["school", "clinic", "fire", "police"].find(kind), "all.order_%s" % kind) and all_ok
	all_ok = _check(JSON.stringify(panel.state()) == baseline_state, "all.state_unchanged") and all_ok

	# 3. Unavailable/missing, true-empty, and populated no-match states.
	var closed_payload := _synthetic_payload(false, "no_service_store", "full")
	panel.refresh(closed_payload)
	nomatch_ok = _check(int(panel.filter_count("all")) == 4, "closed.all_count") and nomatch_ok
	nomatch_ok = _check(int(panel.filter_count("staffed")) == 0, "closed.staffed_zero") and nomatch_ok
	nomatch_ok = _check(int(panel.filter_count("short")) == 0, "closed.short_zero") and nomatch_ok
	nomatch_ok = _check(int(panel.filter_count("empty")) == 0, "closed.empty_zero") and nomatch_ok
	nomatch_ok = _check(panel.visible_kinds() == ["school", "clinic", "fire", "police"], "closed.rows_in_all") and nomatch_ok
	nomatch_ok = _check(panel.row_text("school").contains("—") and panel.row_text("school").contains("No civic service store"), "closed.row_dash_reason") and nomatch_ok
	nomatch_ok = _check(panel.summary_text() == "Service staffing unavailable", "closed.summary") and nomatch_ok
	nomatch_ok = _check(panel.reason_text().contains("No civic service store"), "closed.reason") and nomatch_ok
	nomatch_ok = _check(not panel.no_match() and panel.no_match_text() == "", "closed.no_nomatch_all") and nomatch_ok
	panel.select_filter("staffed")
	nomatch_ok = _check(panel.filter_mode() == "staffed" and panel.visible_count() == 0, "closed.staffed_hides_unavailable") and nomatch_ok
	nomatch_ok = _check(panel.rows().is_empty(), "closed.staffed_no_rows") and nomatch_ok
	nomatch_ok = _check(panel.no_match(), "closed.nomatch_true") and nomatch_ok
	nomatch_ok = _check(panel.no_match_text().contains("Staffed") and panel.no_match_text().contains("no service kinds match"), "closed.nomatch_text") and nomatch_ok
	nomatch_ok = _check(panel.no_match_text() != panel.reason_text(), "closed.nomatch_distinct_reason") and nomatch_ok
	nomatch_ok = _check(panel.summary_text().contains("Service staffing unavailable"), "closed.summary_stays_unavailable") and nomatch_ok
	nomatch_ok = _check(panel.reason_text().contains("No civic service store"), "closed.reason_stays_unavailable") and nomatch_ok
	nomatch_ok = _check(panel.last_announcement().contains("no service kinds match"), "closed.announce_none") and nomatch_ok
	nomatch_ok = _check(panel.focus_first() and panel.has_filter_focus() and panel.focused_filter_mode() == "staffed", "closed.focus_fallback_chip") and nomatch_ok
	nomatch_ok = _check(panel.refresh(closed_payload).get("available", true) == false, "closed.refresh_state") and nomatch_ok
	nomatch_ok = _check(panel.filter_mode() == "staffed" and panel.no_match(), "closed.refresh_preserves_filter") and nomatch_ok
	nomatch_ok = _check(panel.has_filter_focus() and panel.focused_filter_mode() == "staffed", "closed.refresh_preserves_focus") and nomatch_ok
	panel.select_filter("all")
	nomatch_ok = _check(panel.visible_count() == 4 and not panel.no_match(), "closed.all_restores_rows") and nomatch_ok
	nomatch_ok = _check(panel.row_text("clinic").contains("—") and panel.row_text("clinic").contains("No civic service store"), "closed.all_restored_row") and nomatch_ok

	var no_workers_payload := _synthetic_payload(false, "no_workers_state", "full")
	panel.refresh(no_workers_payload)
	nomatch_ok = _check(int(panel.filter_count("all")) == 4 and int(panel.filter_count("short")) == 0, "noworkers.counts") and nomatch_ok
	nomatch_ok = _check(panel.reason_text().contains("No household workers state"), "noworkers.reason") and nomatch_ok
	panel.select_filter("short")
	nomatch_ok = _check(panel.no_match() and panel.summary_text().contains("Service staffing unavailable"), "noworkers.nomatch_unavailable") and nomatch_ok
	nomatch_ok = _check(panel.reason_text().contains("No household workers state"), "noworkers.reason_stays") and nomatch_ok
	panel.select_filter("all")

	var empty_payload := _synthetic_payload(true, "ok", "true_empty")
	panel.refresh(empty_payload)
	nomatch_ok = _check(panel.is_available(), "empty.available") and nomatch_ok
	nomatch_ok = _check(int(panel.filter_count("all")) == 4, "empty.all_count") and nomatch_ok
	nomatch_ok = _check(int(panel.filter_count("staffed")) == 0, "empty.staffed_zero") and nomatch_ok
	nomatch_ok = _check(int(panel.filter_count("short")) == 0 and int(panel.filter_count("empty")) == 0, "empty.status_zero") and nomatch_ok
	nomatch_ok = _check(panel.reason_text() == "No civic service sites yet.", "empty.reason") and nomatch_ok
	nomatch_ok = _check(panel.visible_kinds() == ["school", "clinic", "fire", "police"], "empty.rows_all") and nomatch_ok
	nomatch_ok = _check(panel.row_text("school").contains("No sites"), "empty.row_none") and nomatch_ok
	nomatch_ok = _check(not panel.no_match() and panel.no_match_text() == "", "empty.not_nomatch_all") and nomatch_ok
	panel.select_filter("staffed")
	nomatch_ok = _check(panel.no_match() and panel.no_match_text().contains("Staffed"), "empty.nomatch_note") and nomatch_ok
	nomatch_ok = _check(panel.reason_text() == "No civic service sites yet.", "empty.reason_distinct") and nomatch_ok
	nomatch_ok = _check(not panel.summary_text().contains("unavailable"), "empty.summary_not_unavailable") and nomatch_ok
	panel.select_filter("empty")
	nomatch_ok = _check(panel.no_match() and panel.reason_text() == "No civic service sites yet.", "empty.empty_filter_nomatch") and nomatch_ok
	panel.select_filter("all")

	var only_staffed_payload := _synthetic_payload(true, "ok", "staffed_only")
	panel.refresh(only_staffed_payload)
	nomatch_ok = _check(panel.filter_count("staffed") == 1 and panel.filter_count("short") == 0, "onlystaffed.counts") and nomatch_ok
	nomatch_ok = _check(panel.filter_count("empty") == 0, "onlystaffed.empty_zero") and nomatch_ok
	nomatch_ok = _check(panel.reason_text() == "", "onlystaffed.reason_empty") and nomatch_ok
	nomatch_ok = _check(panel.summary_text().contains("1 operational"), "onlystaffed.summary") and nomatch_ok
	panel.select_filter("short")
	nomatch_ok = _check(panel.no_match() and panel.no_match_text() != "", "onlystaffed.nomatch") and nomatch_ok
	nomatch_ok = _check(panel.summary_text().contains("1 operational"), "onlystaffed.summary_stays") and nomatch_ok
	nomatch_ok = _check(panel.reason_text() == "", "onlystaffed.reason_stays_empty") and nomatch_ok
	nomatch_ok = _check(panel.focus_first() and panel.has_filter_focus() and panel.focused_filter_mode() == "short", "onlystaffed.focus_chip") and nomatch_ok
	panel.select_filter("all")
	nomatch_ok = _check(panel.visible_kinds() == ["school", "clinic", "fire", "police"], "onlystaffed.all_restored") and nomatch_ok

	# 4. Refresh preserves filter/focus; reveal resets to All.
	panel.refresh(synthetic)
	panel.select_filter("short")
	panel.focus_first()
	focus_ok = _check(panel.has_row_focus() and panel.focused_index() == 0, "refresh.row_focus") and focus_ok
	panel.refresh(synthetic)
	focus_ok = _check(panel.filter_mode() == "short" and panel.visible_kinds() == ["clinic"], "refresh.preserve_filter") and focus_ok
	focus_ok = _check(panel.has_row_focus() and panel.focused_index() == 0, "refresh.preserve_row_focus") and focus_ok
	panel.focus_filter()
	focus_ok = _check(panel.has_filter_focus() and panel.focused_filter_mode() == "short", "refresh.filter_focus") and focus_ok
	panel.refresh(synthetic)
	focus_ok = _check(panel.filter_mode() == "short" and panel.has_filter_focus() and panel.focused_filter_mode() == "short", "refresh.preserve_filter_focus") and focus_ok
	# Focused row hidden by a refresh falls back to the selected filter chip.
	panel.refresh(synthetic)
	panel.select_filter("all")
	panel.focus_first()
	var hidden_refresh := _synthetic_payload(true, "ok", "staffed_only")
	panel.select_filter("short")
	focus_ok = _check(panel.has_filter_focus() and panel.focused_filter_mode() == "short", "hidden_row_moves_to_chip") and focus_ok
	panel.refresh(hidden_refresh)
	focus_ok = _check(panel.filter_mode() == "short" and panel.no_match(), "hidden_refresh_nomatch") and focus_ok
	panel.refresh(synthetic)
	panel.select_filter("short")
	focus_ok = _check(panel.filter_mode() == "short", "reveal.pre_short") and focus_ok
	panel.reveal()
	focus_ok = _check(panel.filter_mode() == "all" and panel.visible_kinds() == ["school", "clinic", "fire", "police"], "reveal.resets_all") and focus_ok
	focus_ok = _check(panel.summary_text() == baseline_summary and panel.last_announcement().contains("All"), "reveal.summary_announce") and focus_ok
	panel.select_filter("empty")
	MenuSettings.apply_reduced_motion(true)
	panel.reveal()
	focus_ok = _check(panel.filter_mode() == "all" and panel.last_reveal_instant(), "reveal.reduced_resets_instant") and focus_ok
	MenuSettings.apply_reduced_motion(false)
	focus_ok = _check(panel.get_child_count() == child_count, "nodes.reused") and focus_ok

	# 5. Focus first/last/move, keyboard, pad activation, announcements, readonly.
	panel.select_filter("all")
	panel.focus_filter()
	focus_ok = _check(panel.has_filter_focus() and panel.focused_filter_mode() == "all", "focus.filter_default") and focus_ok
	focus_ok = _check(panel.move_focus(1) == 0 and panel.focused_index() == 0, "move.filter_to_first_row") and focus_ok
	focus_ok = _check(panel.focus_last() and panel.focused_index() == 3, "focus.last") and focus_ok
	var move_idx := panel.move_focus(1)
	focus_ok = _check(move_idx == -1 and panel.has_filter_focus() and panel.focused_filter_mode() == "all", "move.last_to_filter") and focus_ok
	focus_ok = _check(panel.move_focus(1) == 0 and panel.focused_index() == 0, "move.filter_to_row_zero") and focus_ok
	focus_ok = _check(panel.move_focus(-1) == -1 and panel.has_filter_focus(), "move.row_zero_to_filter") and focus_ok
	focus_ok = _check(panel.move_focus(-1) == 3 and panel.focused_index() == 3, "move.filter_to_last_row") and focus_ok
	focus_ok = _check(panel.focus_neighbors_ok(), "focus.neighbors") and focus_ok
	focus_ok = _check(panel.focus_style_present(), "focus.row_style") and focus_ok
	panel.select_filter("all")
	for row in panel.rows():
		focus_ok = _check(row.focus_mode == Control.FOCUS_ALL, "focus.row_mode") and focus_ok
	for mode in FILTER_MODES:
		var chip = panel.find_child("ServiceStaffingFilter%s" % mode.capitalize(), true, false)
		focus_ok = _check(
			chip != null and (chip as Button).has_theme_stylebox_override("focus"),
			"focus.chip_style_%s" % mode
		) and focus_ok
	# Left/Right cycle chips with wrap and announcements.
	panel.focus_filter()
	var before_announce := panel.announce_count()
	panel.handle_pad("ui_right")
	focus_ok = _check(panel.filter_mode() == "staffed" and panel.focused_filter_mode() == "staffed", "keys.right_staffed") and focus_ok
	panel.handle_key(KEY_RIGHT)
	focus_ok = _check(panel.filter_mode() == "short" and panel.focused_filter_mode() == "short", "keys.right_short") and focus_ok
	panel.handle_pad("ui_right")
	focus_ok = _check(panel.filter_mode() == "empty" and panel.focused_filter_mode() == "empty", "keys.right_empty") and focus_ok
	panel.handle_pad("ui_right")
	focus_ok = _check(panel.filter_mode() == "all" and panel.focused_filter_mode() == "all", "keys.right_wrap") and focus_ok
	panel.handle_pad("ui_left")
	focus_ok = _check(panel.filter_mode() == "empty" and panel.focused_filter_mode() == "empty", "keys.left_wrap") and focus_ok
	focus_ok = _check(panel.announce_count() >= before_announce + 5, "announce.count") and focus_ok
	focus_ok = _check(panel.live_region().accessibility_live == 1, "announce.live_polite") and focus_ok
	focus_ok = _check(not panel.live_region().text.is_empty(), "announce.live_text") and focus_ok
	# Activate a focused but not yet selected chip with Enter/Space/A.
	panel.select_filter("all")
	panel.focus_filter_mode("short")
	focus_ok = _check(panel.has_filter_focus() and panel.focused_filter_mode() == "short" and panel.filter_mode() == "all", "keys.focus_without_select") and focus_ok
	focus_ok = _check(panel.handle_pad("ui_accept"), "keys.accept_chip") and focus_ok
	focus_ok = _check(panel.filter_mode() == "short" and panel.visible_kinds() == ["clinic"], "keys.accept_applies") and focus_ok
	panel.select_filter("all")
	panel.focus_first()
	var state_before := JSON.stringify(panel.state())
	panel.handle_pad("ui_accept")
	panel.handle_key(KEY_ENTER)
	focus_ok = _check(JSON.stringify(panel.state()) == state_before, "readonly.panel_state") and focus_ok
	# Empty filtered row: focus_first/last fall back to the selected chip.
	panel.select_filter("short")
	panel.focus_first()
	focus_ok = _check(panel.has_row_focus() and panel.focused_index() == 0 and not panel.has_filter_focus(), "focus.short_row") and focus_ok
	panel.select_filter("all")

	# 6. EN/DE labels, pseudo expansion, bounded a11y.
	for key in SERVICE_KEYS:
		var en_text := str(fixture_i18n.raw(key, "en"))
		var de_text := str(fixture_i18n.raw(key, "de"))
		i18n_ok = _check(not en_text.is_empty() and not de_text.is_empty(), "i18n.nonempty_%s" % key) and i18n_ok
		var pseudo_len := maxi(en_text.length() + 2, ceili(float(en_text.length()) * 1.3))
		i18n_ok = _check(pseudo_len <= A11Y_NAME_LIMIT, "i18n.pseudo_bound_%s" % key) and i18n_ok
	for key in DIFFERING_KEYS:
		i18n_ok = _check(
			str(fixture_i18n.raw(key, "en")) != str(fixture_i18n.raw(key, "de")),
			"i18n.differs_%s" % key
		) and i18n_ok
	panel.refresh(synthetic)
	for mode in FILTER_MODES:
		var name_en := panel.filter_a11y_name(mode)
		var desc_en := panel.filter_a11y_description(mode)
		i18n_ok = _check(not name_en.is_empty() and name_en.length() <= A11Y_NAME_LIMIT, "i18n.en_filter_name_%s" % mode) and i18n_ok
		i18n_ok = _check(not desc_en.is_empty() and desc_en.length() <= A11Y_DESCRIPTION_LIMIT, "i18n.en_filter_desc_%s" % mode) and i18n_ok
		i18n_ok = _check(not desc_en.contains("!base.ui."), "i18n.en_filter_no_missing_%s" % mode) and i18n_ok
	for key in panel.a11y_names().keys():
		i18n_ok = _check(not str(panel.a11y_names()[key]).is_empty() and str(panel.a11y_names()[key]).length() <= A11Y_NAME_LIMIT, "i18n.en_a11y_name_%s" % key) and i18n_ok
	for key in panel.a11y_descriptions().keys():
		i18n_ok = _check(str(panel.a11y_descriptions()[key]).length() <= A11Y_DESCRIPTION_LIMIT, "i18n.en_a11y_desc_%s" % key) and i18n_ok
	fixture_i18n.set_locale("de")
	panel.configure(fixture_i18n)
	panel.refresh(synthetic)
	i18n_ok = _check(panel.title_text() == "Dienstpersonal", "i18n.de_title") and i18n_ok
	i18n_ok = _check(panel.filter_text("all") == "Alle (4)", "i18n.de_chip_all") and i18n_ok
	i18n_ok = _check(panel.filter_text("staffed") == "Besetzt (1)", "i18n.de_chip_staffed") and i18n_ok
	i18n_ok = _check(panel.filter_text("short") == "Knapp (1)", "i18n.de_chip_short") and i18n_ok
	i18n_ok = _check(panel.filter_text("empty") == "Leer (1)", "i18n.de_chip_empty") and i18n_ok
	i18n_ok = _check(panel.row_text("school").contains("Besetzt"), "i18n.de_school") and i18n_ok
	panel.select_filter("short")
	i18n_ok = _check(panel.visible_kinds() == ["clinic"] and panel.summary_text().contains("Filter Knapp: 1 von 4 Dienstarten"), "i18n.de_short_filter") and i18n_ok
	i18n_ok = _check(not panel.summary_text().contains("!base.ui."), "i18n.de_no_missing") and i18n_ok
	panel.refresh(only_staffed_payload)
	i18n_ok = _check(panel.no_match_text().contains("Knapp") and panel.no_match_text().contains("keine Dienstarten"), "i18n.de_nomatch") and i18n_ok
	panel.select_filter("all")
	fixture_i18n.set_locale("en")
	var pseudo_table := {}
	for key in SERVICE_KEYS:
		pseudo_table[key] = _pseudo(str(fixture_i18n.raw(key, "en")))
	fixture_i18n.set_override_table(pseudo_table)
	panel.configure(fixture_i18n)
	panel.refresh(synthetic)
	i18n_ok = _check(panel.filter_text("all").contains("«"), "i18n.pseudo_chip") and i18n_ok
	i18n_ok = _check(not panel.summary_text().contains("!base.ui."), "i18n.pseudo_no_missing") and i18n_ok
	var pseudo_names: Dictionary = panel.filter_a11y_names()
	for mode in pseudo_names.keys():
		i18n_ok = _check(
			not str(pseudo_names[mode]).is_empty()
				and str(pseudo_names[mode]).length() <= A11Y_NAME_LIMIT,
			"i18n.pseudo_filter_name_%s" % mode
		) and i18n_ok
	var pseudo_descs: Dictionary = panel.filter_a11y_descriptions()
	for mode in pseudo_descs.keys():
		i18n_ok = _check(str(pseudo_descs[mode]).length() <= A11Y_DESCRIPTION_LIMIT, "i18n.pseudo_filter_desc_%s" % mode) and i18n_ok
	for key in panel.a11y_names().keys():
		i18n_ok = _check(
			not str(panel.a11y_names()[key]).is_empty()
				and str(panel.a11y_names()[key]).length() <= A11Y_NAME_LIMIT,
			"i18n.pseudo_a11y_name_%s" % key
		) and i18n_ok
	for key in panel.a11y_descriptions().keys():
		i18n_ok = _check(str(panel.a11y_descriptions()[key]).length() <= A11Y_DESCRIPTION_LIMIT, "i18n.pseudo_a11y_desc_%s" % key) and i18n_ok
	panel.select_filter("staffed")
	i18n_ok = _check(panel.visible_kinds() == ["school"], "i18n.pseudo_filter_works") and i18n_ok
	i18n_ok = _check(not panel.last_announcement().contains("!base.ui."), "i18n.pseudo_announce") and i18n_ok
	panel.select_filter("all")
	fixture_i18n.set_override_table({})
	fixture_i18n.set_locale("en")
	panel.configure(fixture_i18n)

	# 7. Real world integration: focus chain, pad, photo, and no mutation.
	_world = WorldScene.instantiate()
	add_child(_world)
	await get_tree().process_frame
	_world.set_process(false)
	_world.i18n.set_locale("en")
	# One inert terrain edit initializes the fresh placement store so the
	# read-only save-byte check has a real world to serialize.
	var init_edit: Dictionary = _world.core.terrain_edit_height(SEED, 1000, 1000, 30)
	readonly_ok = _check(bool(init_edit.get("ok", false)), "world.init_store") and readonly_ok
	var fresh_state: Dictionary = _world.core.service_staffing_state(SEED)
	readonly_ok = _check(not bool(fresh_state.get("available", true)), "world.fresh_unavailable") and readonly_ok
	readonly_ok = _check(str(fresh_state.get("reason", "")) == "no_service_store", "world.fresh_reason") and readonly_ok
	var base_dir := OS.get_user_data_dir().path_join("service_staffing_filter_smoke")
	_remove_tree(base_dir)
	DirAccess.make_dir_recursive_absolute(base_dir)
	var save_path := base_dir.path_join("world.json")
	var checksums_before := _checksums(_world.core)
	var save_before: Dictionary = _world.core.world_save(save_path)
	readonly_ok = _check(
		bool(save_before.get("ok", false)),
		"readonly.save_before_%s" % str(save_before.get("error_code", ""))
	) and readonly_ok
	var save_bytes_before := FileAccess.get_file_as_string(save_path)
	readonly_ok = _check(not save_bytes_before.contains("\"service_staffing\""), "readonly.no_save_field") and readonly_ok

	readonly_ok = _check(_world._toggle_dashboard(), "world.dashboard_open") and readonly_ok
	var live_panel = _world.service_staffing_panel
	readonly_ok = _check(live_panel != null and live_panel.is_visible_in_tree(), "world.panel_visible") and readonly_ok
	if live_panel != null:
		readonly_ok = _check(live_panel.filter_mode() == "all", "world.open_resets_all") and readonly_ok
		readonly_ok = _check(live_panel.filter_count("all") == 4 and live_panel.filter_count("staffed") == 0, "world.real_unavailable_counts") and readonly_ok
		readonly_ok = _check(live_panel.visible_count() == 4 and live_panel.row_text("school").contains("—"), "world.real_unavailable_rows") and readonly_ok
		readonly_ok = _check(live_panel.summary_text() == "Service staffing unavailable", "world.real_unavailable_summary") and readonly_ok
		pad_ok = _check(live_panel.focus_first() and live_panel.focused_index() == 0, "world.focus_first_row") and pad_ok
		pad_ok = _check(_world._dispatch_gamepad("ui_down") and live_panel.focused_index() == 1, "world.pad_down") and pad_ok
		pad_ok = _check(_world._dispatch_gamepad("ui_up") and live_panel.focused_index() == 0, "world.pad_up") and pad_ok
		pad_ok = _check(_world._dispatch_gamepad("ui_up") and not live_panel.has_control_focus(), "world.pad_up_leaves") and pad_ok
		pad_ok = _check(live_panel.focus_last() and live_panel.focused_index() == 3, "world.focus_last_row") and pad_ok
		pad_ok = _check(_world._dispatch_gamepad("ui_down") and live_panel.has_filter_focus() and live_panel.focused_filter_mode() == "all", "world.pad_down_to_filter") and pad_ok
		pad_ok = _check(_world._dispatch_gamepad("ui_right") and live_panel.filter_mode() == "staffed" and live_panel.has_filter_focus(), "world.pad_filter_right") and pad_ok
		pad_ok = _check(live_panel.no_match() and live_panel.summary_text().contains("Service staffing unavailable"), "world.filter_nomatch_unavailable") and pad_ok
		pad_ok = _check(live_panel.rows().is_empty() and live_panel.no_match_text() != "", "world.filter_hides_rows_note") and pad_ok
		pad_ok = _check(_world._dispatch_gamepad("ui_left") and live_panel.filter_mode() == "all" and live_panel.visible_count() == 4, "world.pad_filter_left") and pad_ok
		pad_ok = _check(_world._dispatch_gamepad("ui_down") and not live_panel.has_control_focus(), "world.pad_down_leaves") and pad_ok
		pad_ok = _check(_world._dispatch_gamepad("ui_up") and live_panel.has_row_focus() and live_panel.focused_index() == 3, "world.pad_up_returns_last_row") and pad_ok
		pad_ok = _check(live_panel.focus_filter(), "world.focus_filter") and pad_ok
		var world_state_before := JSON.stringify(live_panel.state())
		pad_ok = _check(_world._dispatch_gamepad("ui_accept") and JSON.stringify(live_panel.state()) == world_state_before, "world.pad_accept_readonly") and pad_ok
		pad_ok = _check(_world._dispatch_gamepad("ui_right") and live_panel.filter_mode() == "staffed", "world.pad_accept_chip_nav") and pad_ok
		pad_ok = _check(_world._dispatch_gamepad("ui_left") and live_panel.filter_mode() == "all", "world.pad_filter_back_all") and pad_ok
		# Photo mode hides the panel and filter mutations refuse while hidden.
		pad_ok = _check(_world._toggle_photo_mode(), "world.photo_enter") and pad_ok
		pad_ok = _check(not _world.dashboard_panel.is_visible_in_tree() and not live_panel.is_visible_in_tree(), "world.photo_hides") and pad_ok
		pad_ok = _check(not live_panel.select_filter("short") and live_panel.filter_mode() == "all", "world.photo_refuses_filter") and pad_ok
		pad_ok = _check(not live_panel.cycle_filter(1) and live_panel.filter_mode() == "all", "world.photo_refuses_cycle") and pad_ok
		pad_ok = _check(_world._toggle_photo_mode(), "world.photo_exit") and pad_ok
		pad_ok = _check(live_panel.is_visible_in_tree() and live_panel.filter_mode() == "all", "world.photo_restores") and pad_ok
		pad_ok = _check(live_panel.focus_filter(), "world.photo_refocus") and pad_ok
		_world._dispatch_gamepad("ui_cancel")
		pad_ok = _check(not _world.dashboard_visible, "world.pad_cancel_closes") and pad_ok
		pad_ok = _check(not live_panel.select_filter("short"), "world.closed_refuses_filter") and pad_ok
	readonly_ok = _check(_checksums(_world.core) == checksums_before, "readonly.checksums") and readonly_ok
	var save_after: Dictionary = _world.core.world_save(save_path)
	readonly_ok = _check(
		bool(save_after.get("ok", false)),
		"readonly.save_after_%s" % str(save_after.get("error_code", ""))
	) and readonly_ok
	var save_bytes_after := FileAccess.get_file_as_string(save_path)
	readonly_ok = _check(save_bytes_after == save_bytes_before, "readonly.save_bytes") and readonly_ok
	_remove_tree(base_dir)

	panel.queue_free()
	_report(all_ok, staffed_ok, short_ok, empty_ok, counts_ok, nomatch_ok, focus_ok, pad_ok, i18n_ok, readonly_ok)


func _synthetic_payload(available: bool, reason: String, variant: String) -> Dictionary:
	var names := ["school", "clinic", "fire", "police"]
	var kinds: Array = []
	var sites: Array = []
	var statuses := ["staffed", "short", "empty", "incomplete"]
	var site_counts := [1, 1, 1, 1]
	var operational := [1, 1, 1, 0]
	var incomplete := [0, 0, 0, 1]
	var required := [2, 3, 4, 0]
	var assigned := [2, 1, 0, 0]
	var ratios := [1.0, 1.0 / 3.0, 0.0, 0.0]
	var supplies := [1.0, 0.5, 0.0, 0.0]
	var uncovered := [1, 2, 3, 0]
	var total_sites := 4
	if variant == "true_empty":
		site_counts = [0, 0, 0, 0]
		operational = [0, 0, 0, 0]
		incomplete = [0, 0, 0, 0]
		required = [0, 0, 0, 0]
		assigned = [0, 0, 0, 0]
		ratios = [0.0, 0.0, 0.0, 0.0]
		supplies = [0.0, 0.0, 0.0, 0.0]
		uncovered = [0, 0, 0, 0]
		statuses = ["empty", "empty", "empty", "empty"]
		total_sites = 0
	elif variant == "staffed_only":
		site_counts = [1, 1, 0, 0]
		operational = [1, 0, 0, 0]
		incomplete = [0, 1, 0, 0]
		required = [2, 0, 0, 0]
		assigned = [2, 0, 0, 0]
		ratios = [1.0, 0.0, 0.0, 0.0]
		supplies = [1.0, 0.0, 0.0, 0.0]
		uncovered = [0, 0, 0, 0]
		statuses = ["staffed", "incomplete", "empty", "empty"]
		total_sites = 2
	for index in 4:
		var status := "unavailable" if not available else str(statuses[index])
		var row_reason := reason if not available else ""
		if available and variant == "true_empty":
			row_reason = "no_sites"
		elif available and variant == "staffed_only":
			row_reason = "site_building" if index == 1 else ("no_sites" if index >= 2 else "")
		elif available and index == 3:
			row_reason = "site_building"
		kinds.append({
			"kind": names[index],
			"available": available,
			"sites": site_counts[index],
			"operational": operational[index],
			"incomplete": incomplete[index],
			"required_staff": required[index],
			"assigned_staff": assigned[index],
			"ratio": ratios[index],
			"status": status,
			"reason": row_reason,
			"supply": supplies[index],
			"coverage": supplies[index],
			"demand": 4.0,
			"capacity": 200.0,
			"covered_buildings": 1 if site_counts[index] > 0 else 0,
			"uncovered_buildings": uncovered[index],
		})
	var site_ids := [10, 20, 30, 40]
	for index in 4:
		if site_counts[index] <= 0:
			continue
		var site_status := "unavailable" if not available else str(statuses[index])
		var site_reason := reason if not available else ""
		if available and variant == "staffed_only":
			site_reason = "site_building" if index == 1 else ""
		elif available:
			site_reason = "understaffed" if site_status == "short" else ("no_workers" if site_status == "empty" else "")
		if operational[index] == 0 and available:
			sites.append({
				"placement_id": site_ids[index],
				"kind": names[index],
				"tier": "basic",
				"operational": false,
				"required_staff": 4,
				"assigned_staff": 0,
				"ratio": 0.0,
				"status": site_status,
				"reason": site_reason if not site_reason.is_empty() else "site_building",
				"build_days_remaining": 1.5,
			})
		else:
			sites.append({
				"placement_id": site_ids[index],
				"kind": names[index],
				"tier": "basic",
				"operational": true,
				"required_staff": required[index],
				"assigned_staff": assigned[index],
				"ratio": ratios[index],
				"status": site_status,
				"reason": site_reason,
				"build_days_remaining": 0.0,
			})
	var counts := {
		"sites": total_sites if available else 0,
		"operational": 0 if not available else (0 if variant == "true_empty" else (1 if variant == "staffed_only" else 3)),
		"incomplete": 0 if not available else (0 if variant == "true_empty" else (1 if variant == "staffed_only" else 1)),
		"required_staff": 0 if not available else (0 if variant == "true_empty" else (2 if variant == "staffed_only" else 9)),
		"assigned_staff": 0 if not available else (0 if variant == "true_empty" else (2 if variant == "staffed_only" else 3)),
		"staffed_kinds": 1 if available and variant != "true_empty" else 0,
		"short_kinds": 1 if available and variant == "full" else 0,
		"empty_kinds": 1 if available and variant == "full" else 0,
		"uncovered_buildings": 0 if not available else (0 if variant == "true_empty" else (0 if variant == "staffed_only" else 6)),
		"shortage_kinds": ["clinic", "fire"] if available and variant == "full" else [],
	}
	return {
		"ok": true,
		"seed": SEED,
		"open": available or reason != "no_service_store",
		"workers_available": available or reason != "no_workers_state",
		"available": available,
		"reason": reason,
		"population": 5,
		"city_workers": 0 if variant == "true_empty" else 5,
		"counts": counts,
		"kinds": kinds,
		"sites": sites,
		"checksum": "0000000000000000",
	}


func _checksums(core) -> String:
	return "%s|%s|%s|%s|%s|%s" % [
		str(core.world_placement_checksum()),
		str(core.road_checksum()),
		str(core.construction_sites().get("checksum", "")),
		str(core.population_checksum()),
		str(core.services_checksum()),
		str(core.economy_checksum()),
	]


func _pseudo(text: String) -> String:
	var body := ""
	var index := 0
	while index < text.length():
		var character := text.substr(index, 1)
		if character == "{":
			var close := text.find("}", index)
			if close >= 0:
				body += text.substr(index, close - index + 1)
				index = close + 1
				continue
		body += str(PSEUDO_ACCENTS.get(character, character))
		index += 1
	var target := maxi(text.length() + 2, ceili(float(text.length()) * 1.3))
	var padding := target - body.length() - 2
	if padding > 0:
		body += "·".repeat(padding)
	return "«" + body + "»"


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name != "." and name != "..":
			var child := path.path_join(name)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _report(
	all_ok: bool,
	staffed_ok: bool,
	short_ok: bool,
	empty_ok: bool,
	counts_ok: bool,
	nomatch_ok: bool,
	focus_ok: bool,
	pad_ok: bool,
	i18n_ok: bool,
	readonly_ok: bool
) -> void:
	var flags := {
		"all": 1 if all_ok else 0,
		"staffed": 1 if staffed_ok else 0,
		"short": 1 if short_ok else 0,
		"empty": 1 if empty_ok else 0,
		"counts": 1 if counts_ok else 0,
		"nomatch": 1 if nomatch_ok else 0,
		"focus": 1 if focus_ok else 0,
		"pad": 1 if pad_ok else 0,
		"i18n": 1 if i18n_ok else 0,
		"readonly": 1 if readonly_ok else 0,
	}
	if _failures.is_empty():
		print(
			"SERVICE_STAFFING_FILTER status=ok checks=%d all=%d staffed=%d short=%d empty=%d counts=%d nomatch=%d focus=%d pad=%d i18n=%d readonly=%d"
			% [
				_checks, flags["all"], flags["staffed"], flags["short"],
				flags["empty"], flags["counts"], flags["nomatch"], flags["focus"],
				flags["pad"], flags["i18n"], flags["readonly"],
			]
		)
		get_tree().quit(0)
	else:
		for failure in _failures:
			printerr("SERVICE_STAFFING_FILTER_FAIL %s" % failure)
		print("SERVICE_STAFFING_FILTER status=error checks=%d failed=%s" % [_checks, ",".join(_failures)])
		get_tree().quit(1)
